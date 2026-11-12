--!nonstrict
-- 전체 검증 게이트. 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run scripts/check                 포맷 검사 → 린트 → 단위 테스트 → 정적 점검 → rojo build
--     lune run scripts/check fix             먼저 StyLua 로 자동 정리한 뒤 위 검사를 모두 실행
--     lune run scripts/check fast            rojo build와 출시 복사본 검사를 생략(빠른 점검)
--     lune run scripts/check only selene     한 단계만(이름: stylua selene tests requires apinames build no-devtools)
--
-- 도구(rojo/selene/stylua/lune)는 Rokit 이 ~/.rokit/bin 에 설치한다. PATH 에 없어도 이 스크립트가 직접 찾는다.
-- 실패한 단계는 출력의 마지막 부분을 보여 준다. 하나라도 실패하면 종료 코드 1.

local fs = require("@lune/fs")
local process = require("@lune/process")

local IS_WINDOWS = process.os == "windows"
local HOME = process.env.USERPROFILE or process.env.HOME or ""
local ROKIT_BIN = HOME .. "/.rokit/bin"

local function tool(name)
	local exe = ROKIT_BIN .. "/" .. name .. (IS_WINDOWS and ".exe" or "")
	if fs.isFile(exe) then
		return exe
	end
	return name
end

-- 존재하는 소스 폴더만 모은다(tools 에 아직 Luau 가 없을 수 있다)
local function sourceDirs()
	local dirs = {}
	for _, dir in { "src", "tests", "scripts", "tools" } do
		if fs.isDir(dir) then
			table.insert(dirs, dir)
		end
	end
	return dirs
end

local function lastLines(text, count)
	local lines = {}
	for line in string.gmatch(text .. "\n", "(.-)\r?\n") do
		table.insert(lines, line)
	end
	while #lines > 0 and lines[#lines] == "" do
		table.remove(lines)
	end
	local first = math.max(1, #lines - count + 1)
	return table.concat(lines, "\n", first, #lines)
end

local args = process.args
local mode = args[1]
local fixFirst = mode == "fix"
local fast = mode == "fast"
local onlyStep = nil
if mode == "only" then
	onlyStep = args[2]
	if onlyStep == nil then
		print("사용법: lune run scripts/check only <단계이름>")
		process.exit(2)
	end
end

local steps = {}

local function addStep(name, run)
	table.insert(steps, { name = name, run = run })
end

-- 외부 프로그램을 실행하고 { ok, output } 형태로 돌려준다.
local function exec(program, params)
	local result = process.exec(tool(program), params)
	return { ok = result.ok, output = result.stdout .. result.stderr }
end

if fixFirst then
	addStep("stylua-fix", function()
		local params = sourceDirs()
		return exec("stylua", params)
	end)
end

addStep("stylua", function()
	local params = { "--check" }
	for _, dir in sourceDirs() do
		table.insert(params, dir)
	end
	return exec("stylua", params)
end)

addStep("selene", function()
	if not fs.isFile("roblox.yml") then
		local generated = exec("selene", { "generate-roblox-std" })
		if not generated.ok then
			return generated
		end
	end
	local params = {}
	for _, dir in sourceDirs() do
		table.insert(params, dir)
	end
	return exec("selene", params)
end)

addStep("tests", function()
	-- 필터 없는 tests/run 은 기본이 병렬 실행(스펙 파일마다 자식 프로세스). 출력 형식·종료 코드는 순차 실행과 같다.
	return exec("lune", { "run", "tests/run" })
end)

-- 선택 단계: 도구 파일이 있으면 실행한다(1단계에서 추가됨)
if fs.isFile("tools/check/requires.luau") then
	addStep("requires", function()
		return exec("lune", { "run", "tools/check/requires" })
	end)
end

if fs.isFile("tools/check/apinames.luau") then
	addStep("apinames", function()
		return exec("lune", { "run", "tools/check/apinames" })
	end)
end

if not fast then
	addStep("no-devtools", function()
		return exec("lune", { "run", "scripts/check_without_devtools" })
	end)
	addStep("build", function()
		if not fs.isDir("build") then
			fs.writeDir("build")
		end
		return exec("rojo", { "build", "default.project.json", "-o", "build/ProjectKaiju.rbxl" })
	end)
end

local failed = 0
local ran = 0
local startedAt = os.clock()

for _, step in steps do
	if onlyStep == nil or onlyStep == step.name then
		ran += 1
		local stepStart = os.clock()
		local ok, result = pcall(step.run)
		local elapsed = os.clock() - stepStart
		if not ok then
			result = { ok = false, output = "점검 스크립트 오류: " .. tostring(result) }
		end
		if result.ok then
			print(string.format("[ OK ] %-10s (%.1fs)", step.name, elapsed))
		else
			failed += 1
			print(string.format("[FAIL] %-10s (%.1fs)", step.name, elapsed))
			print(lastLines(result.output, 60))
			print("")
		end
	end
end

if ran == 0 then
	print("실행할 단계가 없다. 이름을 확인하세요: " .. tostring(onlyStep))
	process.exit(2)
end

print(
	string.format(
		"\n검증 결과: %s (%d단계, %.1f초)",
		failed == 0 and "모두 통과" or (failed .. "단계 실패"),
		ran,
		os.clock() - startedAt
	)
)

if failed > 0 then
	process.exit(1)
end
