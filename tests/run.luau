--!nonstrict
-- 단위 테스트 러너. 프로젝트 루트에서 실행한다:
--     lune run tests/run                 전체 실행(기본 = 병렬: 스펙 파일 하나당 자식 프로세스 하나)
--     lune run tests/run util/rng        경로에 "util/rng" 가 들어간 스펙만, 한 프로세스에서 순차 실행(빠른 부분 실행)
--     lune run tests/run -v              모든 테스트 이름까지 출력(--verbose)
--     lune run tests/run --serial        필터 없이도 한 프로세스에서 순차 실행(예전 방식)
--     lune run tests/run --parallel      필터가 있어도 병렬 실행(스펙이 2개 이상일 때). 동시 수 기본 = min(코어 수, 12)
--     lune run tests/run --parallel 8    동시에 8개
--     lune run tests/run --exact util/rng.spec   필터를 부분 일치가 아니라 스펙 경로 정확 일치로 해석("util/rng" 도 가능)
--     lune run tests/run --json          (조정자가 자식에게 쓰는 옵션) 사람용 출력 대신 결과 한 줄(JSON)만 낸다
-- 옵션 앞에 "--" 를 붙인 예전 형태(lune run tests/run -- -v)도 같은 뜻이다.
-- 실패가 하나라도 있으면 종료 코드 1, tests/unit 폴더가 없으면 2.
--
-- 병렬 모드: 조정자(이 프로세스)가 스펙 목록을 모아 알려진 느린 스펙부터 자식 프로세스(lune run tests/run --exact 스펙 --json)를
-- 최대 N 개 동시에 돌리고, 끝나는 대로 다음 스펙을 시작한다. 자식은 결과를 한 줄로 보고하고 조정자가 합산한다.
-- 자식이 크래시·로드 실패·시간 초과이면 그 스펙을 실패로 기록한다. 순수 부분(순서·합산·검증)은 tests/lib/ShardPlan.luau.
-- 스펙은 서로 독립이어야 한다(디스크에 쓰지 않고, 공용 임시 경로를 쓰지 않는다). 자식은 현재 폴더·환경변수를 그대로 물려받는다.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Framework = require("./framework")
local ShardPlan = require("./lib/ShardPlan")

-- 정적 비용 힌트(대략의 단독 실행 시간, 초). 병렬 모드에서 이 스펙들을 먼저 시작해 느린 스펙이 마지막에 꼬리를 늘리지 않게 한다.
-- 표에 없는 스펙은 그 뒤에 이름순. 실제 시간이 크게 바뀌면 여기만 고치면 된다(틀려도 결과는 같고 전체 시간만 달라진다).
local COST_HINTS = {
	-- 13-다 실측(12-13단계 통합 전, 단독 실행이 아니라 3개 동시 실행·다른 작업과 겹친 측정이라 실제 단독 시간보다 크다). 3초 이상인 스펙만 적는다.
	["aircraft/aircraft_client_mutation.spec"] = 49, -- 항공 클라이언트 변이 시험
	["shop/itemdetail_mutation.spec"] = 17, -- 상점 상세 정보 변이 시험(D-396)
	["shop/client_itemdetail_sim.spec"] = 5,
	["aircraft/client_aircraft_hud_sim.spec"] = 39,
	["ship/ship_client_mutation.spec"] = 38,
	["build/build_server_mutation.spec"] = 31,
	["farm/farm_client_mutation.spec"] = 28,
	["map/map_invariants.spec"] = 57, -- 맵 개편 불변식(시드 20개, D-377)
	["map/terrain_mutation.spec"] = 45, -- 지형 변이 시험(높이 지형 새 변이체 포함)
	["map/terrainplan_voxelsim.spec"] = 35,
	["map/terrain_bake.spec"] = 30, -- 구운 지형 manifest 비교(계획 + 연산 + chunkData 전체, D-407)
	["map/terrainplan.spec"] = 27,
	["map/plan_mutation.spec"] = 27, -- 맵 계획 변이 시험
	["radio/radio_client_mutation.spec"] = 22,
	["map/mapplan_determinism.spec"] = 18, -- 맵 계획 결정성
	["build/mod_server_mutation.spec"] = 17,
	["projectile/projectile_client_mutation.spec"] = 15,
	["farm/farm_server_mutation.spec"] = 14,
	["aircraft/client_aircraft_weapon_slot_sim.spec"] = 11,
	["ship/client_ship_hud_sim.spec"] = 8.5,
	["map/mapplan_towns.spec"] = 7.5,
	["farm/serviceworld_farm.spec"] = 6,
	["build/buildservice_place_sim.spec"] = 6,
	["base/antiairservice_sim.spec"] = 4.5,
	["destruction/serviceworld_destruction.spec"] = 4.5,
	["radio/client_radio_button_sim.spec"] = 4,
	["map/mapservice_sim.spec"] = 4,
	["build/serviceworld_build.spec"] = 4,
	["destruction/destruction_server_mutation.spec"] = 4,
	["build/buildservice_alarm_sim.spec"] = 3.5,
	["ship/serviceworld_ship.spec"] = 3.5,
	["projectile/vehicleweaponservice_fire_sim.spec"] = 3,
	["projectile/client_vehicleweapon_hud_sim.spec"] = 3,
	["vehicle/vehicle_server_mutation.spec"] = 3,
	["base/serviceworld_base.spec"] = 3,
}

-- 자식 한 개가 이 시간(초) 안에 끝나지 않으면 강제 종료하고 실패로 기록한다.
local CHILD_TIMEOUT_SECONDS = math.max(300, tonumber(process.env.PROJECTKAIJU_TEST_TIMEOUT_SECONDS) or 300)

local filter = nil
local verbose = false
local serial = false
local parallel = false
local parallelCount = tonumber(process.env.PROJECTKAIJU_TEST_WORKERS) -- 노트북에서 검사 동시 수만 낮출 수 있다. --parallel 인자가 우선한다.
local exact = false
local jsonOutput = false

do
	local args = process.args
	local index = 1
	while index <= #args do
		local arg = args[index]
		if arg == "-v" or arg == "--verbose" then
			verbose = true
		elseif arg == "--serial" then
			serial = true
		elseif arg == "--exact" then
			exact = true
		elseif arg == "--json" then
			jsonOutput = true
		elseif arg == "--parallel" then
			parallel = true
			local nextArg = args[index + 1]
			if nextArg ~= nil and string.match(nextArg, "^%d+$") ~= nil then
				parallelCount = tonumber(nextArg)
				index += 1
			end
		elseif string.match(arg, "^%-%-parallel=%d+$") ~= nil then
			parallel = true
			parallelCount = tonumber(string.match(arg, "%d+$"))
		elseif arg ~= "--" then -- 예전 형태의 구분자 "--" 는 무시한다
			filter = arg
		end
		index += 1
	end
end

if serial and parallel then
	print("--serial 과 --parallel 은 함께 쓸 수 없다")
	process.exit(2)
end

local UNIT_DIR = "tests/unit"
if not fs.isDir(UNIT_DIR) then
	print(
		"tests/unit 폴더를 찾을 수 없다. 프로젝트 루트(ProjectKaiju)에서 실행하세요:  lune run tests/run"
	)
	process.exit(2)
end

local hasDevTools = fs.isDir("src/server/DevTools")
	or fs.isDir("src/client/DevTools")
	or fs.isDir("src/shared/DevTools")

-- tests/unit 아래의 *.spec.luau 를 재귀적으로 모은다("util/rng.spec" 형태, 확장자 .luau 제외).
local function collectSpecs(dir, prefix, out)
	for _, entry in fs.readDir(dir) do
		local path = dir .. "/" .. entry
		if fs.isDir(path) then
			if prefix ~= "" or entry ~= "devtools" or hasDevTools then
				collectSpecs(path, prefix .. entry .. "/", out)
			end
		elseif string.sub(entry, -10) == ".spec.luau" then
			table.insert(out, prefix .. string.sub(entry, 1, -6))
		end
	end
end

local allSpecs = {}
collectSpecs(UNIT_DIR, "", allSpecs)
table.sort(allSpecs)

-- 필터에 맞는 스펙을 고른다. --exact: 스펙 경로("util/rng.spec" 또는 확장자 없는 "util/rng") 정확 일치. 아니면 부분 일치.
local specs = {}
for _, rel in allSpecs do
	local selected
	if filter == nil then
		selected = true
	elseif exact then
		selected = rel == filter or rel == filter .. ".spec"
	else
		selected = string.find(rel, filter, 1, true) ~= nil
	end
	if selected then
		table.insert(specs, rel)
	end
end

-- 문자열을 JSON 으로 안전하게 인코딩할 수 있게 한다(올바른 한글은 그대로, 깨진 UTF-8 바이트만 \xNN 으로)
local safeText = ShardPlan.sanitizeText

-- 스펙 하나를 이 프로세스에서 실행한다. 돌려주는 표: { name, tests, passed, failed, failures, passedNames }
local function runSpec(rel)
	local specName = UNIT_DIR .. "/" .. rel
	local report = { name = specName, tests = 0, passed = 0, failed = 0, failures = {}, passedNames = {} }
	local loaded, specFn = pcall(function()
		return require("./unit/" .. rel)
	end)
	if not loaded or type(specFn) ~= "function" then
		report.failed += 1
		table.insert(report.failures, {
			name = specName .. " (스펙 로드)",
			message = loaded and "스펙 파일은 function(t) ... end 를 반환해야 한다" or tostring(specFn),
		})
		return report
	end
	local t, tests = Framework.newContext()
	local registered, registerErr = pcall(specFn, t)
	if not registered then
		report.failed += 1
		table.insert(report.failures, { name = specName .. " (테스트 등록)", message = tostring(registerErr) })
		return report
	end
	report.tests = #tests
	for _, test in tests do
		local ok, failure = Framework.runTest(test)
		if ok then
			report.passed += 1
			table.insert(report.passedNames, specName .. " › " .. test.name)
		else
			report.failed += 1
			table.insert(report.failures, {
				name = specName .. " › " .. test.name,
				message = failure.message,
				trace = failure.trace,
			})
		end
	end
	return report
end

-- 사람이 읽는 출력: 스펙 한 줄 요약(--verbose 이거나 실패가 있을 때)과, 통과한 테스트 이름(--verbose)
local function printSpecReport(report)
	if verbose then
		for _, name in report.passedNames do
			print("  PASS  " .. name)
		end
	end
	-- 로드·등록 실패는 tests = 0 이다. 예전과 같이 등록에 성공한 스펙만 한 줄 요약을 낸다.
	local registeredOk = report.tests > 0 or report.failed == 0
	if registeredOk and (verbose or report.failed > 0) then
		print(string.format("  %s  %s (%d개)", report.failed == 0 and "ok  " or "FAIL", report.name, report.tests))
	end
end

local function printFailures(failures)
	for _, failure in failures do
		print("")
		print("FAIL  " .. failure.name)
		print("      " .. string.gsub(failure.message, "\n", "\n      "))
		if verbose and failure.trace then
			print(failure.trace)
		end
	end
end

-- 마지막 요약과 종료 코드(예전 형식 그대로)
local function finish(passed, failed, specCount, elapsed, extraErrors)
	print("")
	print(
		string.format(
			"테스트 결과: 통과 %d, 실패 %d (스펙 %d개, %.2f초)",
			passed,
			failed,
			specCount,
			elapsed
		)
	)
	for _, message in extraErrors or {} do
		print("러너 오류: " .. message)
	end

	-- 실행된 스펙/테스트가 하나도 없으면 실패로 본다(경로 오류로 "아무것도 안 돌았는데 통과"가 되는 것을 막는다).
	if specCount == 0 then
		print("실행된 스펙이 없다. 필터(" .. tostring(filter) .. ")나 tests/unit 폴더를 확인하세요.")
		process.exit(1)
	end
	if passed + failed == 0 then
		print("실행된 테스트가 하나도 없다.")
		process.exit(1)
	end

	-- 병렬 모드에서는 자식 프로세스 핸들이 남아 프로세스가 늦게 끝나는 일이 없도록 항상 명시적으로 종료한다.
	if failed > 0 or (extraErrors ~= nil and #extraErrors > 0) then
		process.exit(1)
	end
	process.exit(0)
end

local startedAt = os.clock()

-- ── 자식 프로세스 모드(--json): 사람용 출력 없이 결과 한 줄만 ──────────────────────────────
if jsonOutput then
	local passed, failed = 0, 0
	local failures, passedNames, names = {}, {}, {}
	for _, rel in specs do
		local report = runSpec(rel)
		passed += report.passed
		failed += report.failed
		table.insert(names, report.name)
		for _, failure in report.failures do
			table.insert(failures, {
				name = safeText(failure.name),
				message = safeText(failure.message),
				trace = failure.trace and safeText(failure.trace) or nil,
			})
		end
		if verbose then
			for _, name in report.passedNames do
				table.insert(passedNames, safeText(name))
			end
		end
	end
	print(ShardPlan.reportLine({
		specs = #specs,
		specNames = names,
		passed = passed,
		failed = failed,
		failures = failures,
		passedNames = passedNames,
	}, function(value)
		return serde.encode("json", value)
	end))
	if failed > 0 then
		process.exit(1)
	end
	return
end

-- ── 순차 모드 ─────────────────────────────────────────────────────────────────────────
local useParallel = false
if not serial then
	if parallel then
		useParallel = #specs > 1
	else
		useParallel = filter == nil and #specs > 1
	end
end

if not useParallel then
	local passed, failed = 0, 0
	local failures = {}
	for _, rel in specs do
		local report = runSpec(rel)
		passed += report.passed
		failed += report.failed
		for _, failure in report.failures do
			table.insert(failures, failure)
		end
		printSpecReport(report)
	end
	printFailures(failures)
	finish(passed, failed, #specs, os.clock() - startedAt)
	return
end

-- ── 병렬 모드 ─────────────────────────────────────────────────────────────────────────
local IS_WINDOWS = process.os == "windows"
local HOME = process.env.USERPROFILE or process.env.HOME or ""

-- lune 실행 파일: Rokit 설치 위치에 있으면 그것, 아니면 PATH 의 lune (scripts/check 와 같은 규칙)
local function luneProgram()
	local exe = HOME .. "/.rokit/bin/lune" .. (IS_WINDOWS and ".exe" or "")
	if HOME ~= "" and fs.isFile(exe) then
		return exe
	end
	return "lune"
end

-- 자식 하나를 실행하고 { ok, code, stdout, stderr, timedOut, spawnError } 를 돌려준다(끝날 때까지 이 스레드만 기다린다).
local function runChild(program, params)
	local created, child = pcall(process.create, program, params)
	if not created then
		return { spawnError = tostring(child) }
	end
	local outChunks, errChunks = {}, {}
	local pending = 3
	local outcome = { timedOut = false }

	local function drain(reader, into)
		while true do
			local ok, chunk = pcall(function()
				return reader:read(65536)
			end)
			if not ok or chunk == nil or chunk == "" then
				break
			end
			table.insert(into, chunk)
		end
		pending -= 1
	end
	task.spawn(drain, child.stdout, outChunks)
	task.spawn(drain, child.stderr, errChunks)
	task.spawn(function()
		local ok, status = pcall(function()
			return child:status()
		end)
		if ok then
			outcome.ok = status.ok
			outcome.code = status.code
		else
			outcome.ok = false
			outcome.spawnError = "종료 상태를 읽지 못했다: " .. tostring(status)
		end
		pending -= 1
	end)
	local killer = task.delay(CHILD_TIMEOUT_SECONDS, function()
		outcome.timedOut = true
		pcall(function()
			child:kill()
		end)
	end)
	while pending > 0 do
		task.wait(0.02)
	end
	task.cancel(killer)
	outcome.stdout = table.concat(outChunks)
	outcome.stderr = table.concat(errChunks)
	return outcome
end

local ordered = ShardPlan.order(specs, COST_HINTS)
local workers = ShardPlan.workerCount(parallelCount, ShardPlan.parseCores(process.env.NUMBER_OF_PROCESSORS), #ordered)
local program = luneProgram()

-- 동시 수를 코어 수보다 크게 강제하면 시간 상한을 단언하는 성능 시험(map/mapplan_budget 등)이 흔들릴 수 있다고 알린다.
do
	local cores = ShardPlan.parseCores(process.env.NUMBER_OF_PROCESSORS)
	local warning = ShardPlan.oversubscribeWarning(parallelCount, cores)
	if warning ~= nil then
		print(warning)
	end
end

local function decodeJson(text)
	return serde.decode("json", text)
end

local results = {}
local nextIndex = 1
local activeWorkers = workers

local function worker()
	while true do
		local index = nextIndex
		if index > #ordered then
			break
		end
		nextIndex += 1
		local spec = ordered[index]
		local params = { "run", "tests/run", "--exact", spec, "--json" }
		if verbose then
			table.insert(params, "-v")
		end
		local outcome = runChild(program, params)
		table.insert(results, ShardPlan.interpretChild(spec, outcome, decodeJson))
	end
	activeWorkers -= 1
end

for _ = 1, workers do
	task.spawn(worker)
end
while activeWorkers > 0 do
	task.wait(0.02)
end

local merged = ShardPlan.merge(specs, results)
if verbose then
	for _, result in merged.ordered do
		for _, name in result.passedNames do
			print("  PASS  " .. name)
		end
		print(
			string.format(
				"  %s  %s (%d개)",
				result.failed == 0 and "ok  " or "FAIL",
				UNIT_DIR .. "/" .. result.spec,
				result.passed + result.failed
			)
		)
	end
else
	for _, result in merged.ordered do
		if result.failed > 0 then
			print(string.format("  FAIL  %s/%s", UNIT_DIR, result.spec))
		end
	end
end
printFailures(merged.failures)
finish(merged.passed, merged.failed, merged.specCount, os.clock() - startedAt, merged.errors)
