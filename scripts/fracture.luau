--!nonstrict
-- [도구 진입점] 건물 조각 분할 도구(9b단계). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run scripts/fracture run [--only 이름[,이름…]] [--input 폴더]   assets_raw/buildings 의 GLB 를 조각으로 분할(실제 건물)
--     lune run scripts/fracture selftest [--update-samples]                 샘플 건물 생성 → 파이프라인 → 모든 자체 시험(Blender 필요)
--     lune run scripts/fracture check                                       환경 점검(설치하지 않음): Blender·입력 폴더·샘플·Python
--     lune run scripts/fracture install                                     Blender 설치만(winget)
--
-- 하는 일: Blender 를 찾고(없으면 run/selftest/install 이 winget 으로 설치) → Config.Fracture 를 JSON 으로 써서 → `blender -b -P tools/fracture/blender_main.py -- …` 를
-- 시간 제한을 걸고 실행 → 결과 JSON 을 읽어 한국어로 요약한다. 종료 코드: 0 성공(건너뜀·입력 없음 포함) / 1 실패·오류 / 2 사용법·환경 오류(Blender 못 찾음·설치 실패).
-- 순수 규칙(명령 해석·후보 경로·인자·요약)은 tools/fracture/lib/FractureCli(스펙: tests/unit/tools/fracture_cli.spec). 계약: docs/stages/stage-9b.md §3.1. 사용 안내: docs/FRACTURE.md.
-- 게이트(scripts/check)에는 넣지 않는다(Blender 가 필요하다, D-232).

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local stdio = require("@lune/stdio")
local task = require("@lune/task")

local Config = require("../src/shared/Config/Fracture")
local FractureCli = require("../tools/fracture/lib/FractureCli")

-- 도구 규약 상수(수치 설정이 아니라 이름·약속이다): winget 패키지 ID, blender_main.py 가 처리 못 한 예외에 쓰는 종료 코드(계약 §3.2), 결과 파일 이름
local WINGET_PACKAGE_ID = "BlenderFoundation.Blender"
local PYTHON_EXIT_CODE = 3
local MAIN_SCRIPT = "tools/fracture/blender_main.py"
local CORE_TESTS_SCRIPT = "tools/fracture/core_tests/run_core_tests.py"

----------------------------------------------------------------------
-- 경로·출력 도우미
----------------------------------------------------------------------

local function normalizePath(path)
	local text = string.gsub(path, "\\", "/")
	text = string.gsub(text, "/+$", "")
	return text
end

local function isAbsolute(path)
	return string.match(path, "^%a:[/\\]") ~= nil or string.sub(path, 1, 1) == "/"
end

-- 프로젝트 루트(= 현재 폴더). Rokit 도구와 같은 규칙: 항상 프로젝트 루트에서 실행한다.
local ROOT = normalizePath(process.cwd)

local function absolute(path)
	if isAbsolute(path) then
		return normalizePath(path)
	end
	return ROOT .. "/" .. normalizePath(path)
end

local function say(text)
	print(text)
end

local function printLines(lines)
	for _, line in lines do
		say(line)
	end
end

local function fatal(message, code)
	say(message)
	process.exit(code or 1)
end

local function listDir(path)
	local ok, entries = pcall(fs.readDir, path)
	if ok then
		return entries
	end
	return {}
end

----------------------------------------------------------------------
-- 프로세스 실행(시간 제한)
----------------------------------------------------------------------

-- 자식 프로세스의 출력 스트림을 끝까지 읽어 write 로 흘린다. 끝나면 done() 을 부른다(파이프가 꽉 차서 자식이 멈추는 일을 막는다).
local function pump(stream, write, done)
	task.spawn(function()
		while true do
			local ok, chunk = pcall(function()
				return stream:read(4096)
			end)
			if not ok or chunk == nil or #chunk == 0 then
				break
			end
			write(chunk)
		end
		done()
	end)
end

-- 프로그램을 실행하고 seconds 초가 지나면 강제 종료한다. capture 가 true 면 stdout 을 문자열로 모은다(작은 출력용), 아니면 stdout/stderr 를 이 터미널에 그대로 흘린다.
-- 반환: { Started, Ok, Code, TimedOut, Output }. 프로그램을 시작하지 못하면 Started = false, Error = 사유.
local function runProcess(program, args, seconds, capture)
	local created, child = pcall(process.create, program, args)
	if not created then
		return { Started = false, Ok = false, Code = -1, TimedOut = false, Output = "", Error = tostring(child) }
	end
	local timedOut = false
	local timer = task.delay(seconds, function()
		timedOut = true
		child:kill()
	end)
	local pending = 2
	local collected = {}
	local function finished()
		pending -= 1
	end
	if capture then
		pump(child.stdout, function(chunk)
			table.insert(collected, chunk)
		end, finished)
	else
		pump(child.stdout, stdio.write, finished)
	end
	pump(child.stderr, if capture then function() end else stdio.ewrite, finished)
	local status = child:status()
	task.cancel(timer)
	while pending > 0 do -- 남은 출력을 모두 비운다(강제 종료돼도 스트림은 닫힌다)
		task.wait(0.01)
	end
	return { Started = true, Ok = status.ok, Code = status.code, TimedOut = timedOut, Output = table.concat(collected) }
end

----------------------------------------------------------------------
-- Blender 찾기·설치
----------------------------------------------------------------------

-- 후보 경로를 순서대로 확인해 처음으로 `--version` 이 읽히는 Blender 를 돌려준다. 없으면 nil.
local function findBlender()
	local candidates = FractureCli.candidatePaths(process.env, process.os, listDir)
	for _, path in candidates do
		if fs.isFile(path) then
			local result = runProcess(path, { "--version" }, Config.Timeouts.VersionSeconds, true)
			if result.Started and result.Ok then
				local version = FractureCli.parseBlenderVersion(result.Output)
				if version ~= nil then
					return { Path = path, Version = version }
				end
			end
		end
	end
	return nil
end

local function versionText(version)
	return string.format("%d.%d.%d", version.Major, version.Minor, version.Patch)
end

local PORTABLE_HELP = {
	"winget 으로 설치하지 못했다. 직접 설치하는 방법:",
	"  1) https://www.blender.org/download/ 에서 Windows 의 'Portable (.zip)' 을 받는다.",
	"  2) %LOCALAPPDATA%\\Programs\\BlenderPortable\\ 폴더(없으면 만든다)에 풀어서 blender.exe 가 그 아래 폴더에 있게 한다.",
	"  3) lune run scripts/fracture check 로 Blender 가 찾아지는지 확인한다.",
	"(포터블로 설치했다면 docs/DECISIONS.md 에 결정으로 기록한다 — D-239)",
}

-- winget 으로 설치한다. 성공하면 다시 찾은 Blender, 실패하면 nil 과 사유.
local function installBlender()
	say(
		"Blender 를 설치한다(winget, 최대 "
			.. Config.Timeouts.InstallSeconds
			.. "초). Windows 권한 확인 창이 뜰 수 있다."
	)
	local args = FractureCli.wingetArgs(WINGET_PACKAGE_ID)
	local result = runProcess("winget", args, Config.Timeouts.InstallSeconds, false)
	if not result.Started then
		return nil, "winget 을 실행하지 못했다: " .. tostring(result.Error)
	end
	if result.TimedOut then
		return nil, "winget 설치가 시간 제한(" .. Config.Timeouts.InstallSeconds .. "초)을 넘어 중단됐다"
	end
	local found = findBlender()
	if found ~= nil then
		return found, nil
	end
	if not result.Ok then
		return nil, "winget 이 실패했다(종료 코드 " .. tostring(result.Code) .. ")"
	end
	return nil,
		"winget 은 끝났지만 Blender 를 찾지 못했다(설치 경로가 다른지 lune run scripts/fracture check 로 확인)"
end

-- Blender 가 있으면 그것, 없으면 설치를 시도한다. 끝내 못 구하면 환경 오류(종료 코드 2)로 종료한다.
local function ensureBlender()
	local found = findBlender()
	if found ~= nil then
		return found
	end
	say("Blender 를 찾지 못했다.")
	local installed, problem = installBlender()
	if installed == nil then
		say(problem)
		printLines(PORTABLE_HELP)
		process.exit(2)
	end
	return installed
end

----------------------------------------------------------------------
-- run / selftest
----------------------------------------------------------------------

local function writeJson(path, value)
	fs.writeFile(path, serde.encode("json", value, true))
end

local function readJson(path)
	local ok, value = pcall(function()
		return serde.decode("json", fs.readFile(path))
	end)
	if not ok then
		return nil, tostring(value)
	end
	return value, nil
end

local function runBlenderCommand(parsed)
	local command = parsed.Command -- "run" | "selftest"
	local mainScript = ROOT .. "/" .. MAIN_SCRIPT
	if not fs.isFile(mainScript) then
		fatal("Blender 진입 스크립트가 없다: " .. mainScript, 2)
	end
	local blender = ensureBlender()
	say("Blender " .. versionText(blender.Version) .. " (" .. blender.Path .. ")")

	-- ① Config.Fracture 를 JSON 으로(절대 경로) — Python 쪽에 숫자를 복제하지 않는다(D-233)
	local outDir = absolute(Config.Output.Directory)
	local runDir = outDir .. "/_run"
	fs.writeDir(runDir)
	local configPath = runDir .. "/config.json"
	writeJson(configPath, Config)

	local resultPath = runDir .. (if command == "run" then "/run_result.json" else "/selftest_result.json")
	if fs.isFile(resultPath) then
		fs.removeFile(resultPath) -- 지난 결과를 이번 결과로 착각하지 않게
	end

	local inputDir = if parsed.InputDir ~= nil then absolute(parsed.InputDir) else absolute(Config.Input.Directory)
	local spec = {
		ScriptPath = mainScript,
		ConfigPath = configPath,
		Command = command,
		ResultPath = resultPath,
		InputDir = inputDir,
		OutDir = outDir,
		PreviewDir = absolute(Config.Preview.Directory),
		SamplesDir = absolute(Config.Samples.Directory),
		WorkDir = outDir .. "/_selftest",
		Only = parsed.Only,
		UpdateSamples = parsed.UpdateSamples,
	}
	if command == "selftest" then
		fs.writeDir(spec.WorkDir)
	end

	-- ② Blender 실행(시간 제한)
	local limit = if command == "run" then Config.Timeouts.BlenderSeconds else Config.Timeouts.SelftestSeconds
	say(string.format("실행: %s 명령, 시간 제한 %d초", command, limit))
	local result = runProcess(blender.Path, FractureCli.buildBlenderArgs(spec, PYTHON_EXIT_CODE), limit, false)
	if not result.Started then
		fatal("Blender 를 시작하지 못했다: " .. tostring(result.Error), 2)
	end
	if result.TimedOut then
		fatal(
			string.format(
				"실패: 시간 제한(%d초)을 넘어 Blender 를 강제 종료했다. 결과를 신뢰할 수 없다.",
				limit
			),
			1
		)
	end

	-- ③ 결과 읽기 → 모양 확인 → 요약
	if not fs.isFile(resultPath) then
		fatal(
			string.format(
				"실패: Blender 가 결과 파일을 쓰지 않고 끝났다(종료 코드 %s). 위 Blender 출력의 오류를 확인한다. 기대 위치: %s",
				tostring(result.Code),
				resultPath
			),
			1
		)
	end
	local value, readProblem = readJson(resultPath)
	if value == nil then
		fatal("실패: 결과 파일을 읽지 못했다(" .. tostring(readProblem) .. "): " .. resultPath, 1)
	end
	local shapeProblem = FractureCli.checkResultShape(value, command)
	if shapeProblem ~= nil then
		fatal("실패: 결과 파일 형식이 계약과 다르다 - " .. shapeProblem .. " (" .. resultPath .. ")", 1)
	end

	local lines, code
	if command == "run" then
		lines, code = FractureCli.summarizeRun(value)
	else
		lines, code = FractureCli.summarizeSelftest(value)
	end
	say("")
	printLines(lines)
	if code == 0 and not result.Ok then
		say(string.format("경고: 결과는 통과인데 Blender 종료 코드가 %s 이다.", tostring(result.Code)))
		code = 1
	end
	process.exit(code)
end

----------------------------------------------------------------------
-- check / install
----------------------------------------------------------------------

local function endsWithGlb(name)
	return string.lower(string.sub(name, -4)) == ".glb"
end

local function hasFile(entries, wanted)
	for _, name in entries do
		if string.lower(name) == string.lower(wanted) then
			return true
		end
	end
	return false
end

local function commandCheck()
	say("조각 분할 도구 환경 점검(아무것도 설치하거나 바꾸지 않는다)")
	local problems = 0

	local blender = findBlender()
	if blender ~= nil then
		say(string.format("[ OK ] Blender %s - %s", versionText(blender.Version), blender.Path))
	else
		problems += 1
		say("[없음] Blender 를 찾지 못했다. lune run scripts/fracture install 로 설치한다.")
	end

	for _, rel in { MAIN_SCRIPT, "tools/fracture/fracture_core/__init__.py", CORE_TESTS_SCRIPT } do
		if fs.isFile(ROOT .. "/" .. rel) then
			say("[ OK ] " .. rel)
		else
			say("[없음] " .. rel .. " (아직 만들어지지 않았다)")
		end
	end

	local inputDir = absolute(Config.Input.Directory)
	if not fs.isDir(inputDir) then
		say(
			string.format(
				"[안내] 입력 폴더가 없다: %s (run 하면 '입력 없음'으로 정상 종료)",
				Config.Input.Directory
			)
		)
	else
		local entries = listDir(inputDir)
		table.sort(entries)
		local total, ready, missing = 0, 0, {}
		for _, name in entries do
			if endsWithGlb(name) then
				total += 1
				local stem = string.sub(name, 1, -5)
				if hasFile(entries, stem .. ".json") then
					ready += 1
				else
					table.insert(missing, stem)
				end
			end
		end
		say(
			string.format(
				"[ OK ] 입력 폴더 %s: GLB %d개 (처리 가능 %d개)",
				Config.Input.Directory,
				total,
				ready
			)
		)
		if #missing > 0 then
			say("[안내] .json 이 없어 건너뛸 건물: " .. table.concat(missing, ", "))
		end
	end

	local samplesDir = absolute(Config.Samples.Directory)
	local sampleNames = { Config.Samples.Box.Name, Config.Samples.LTower.Name }
	local sampleEntries = listDir(samplesDir)
	local missingSamples = {}
	for _, name in sampleNames do
		if not hasFile(sampleEntries, name .. ".manifest.json") then
			table.insert(missingSamples, name)
		end
	end
	if #missingSamples == 0 then
		say("[ OK ] 샘플 manifest 있음: " .. table.concat(sampleNames, ", "))
	else
		say(
			"[없음] 샘플 manifest: "
				.. table.concat(missingSamples, ", ")
				.. " (lune run scripts/fracture selftest --update-samples 로 만든다)"
		)
	end

	local python = runProcess(
		"python",
		{ "-I", "-c", "import sys; print(sys.version.split()[0])" },
		Config.Timeouts.VersionSeconds,
		true
	)
	if python.Started and python.Ok then
		say(
			"[ OK ] 일반 Python "
				.. string.gsub(python.Output, "%s+$", "")
				.. " (python -I "
				.. CORE_TESTS_SCRIPT
				.. " 로 순수 Python 시험 가능)"
		)
	else
		say(
			"[안내] 일반 Python 이 없다. 순수 Python 시험은 Blender 의 Python 으로: blender -b -P "
				.. CORE_TESTS_SCRIPT
		)
	end

	process.exit(if problems > 0 then 2 else 0)
end

local function commandInstall()
	local found = findBlender()
	if found ~= nil then
		say(
			string.format(
				"이미 설치돼 있다: Blender %s - %s (설치하지 않는다)",
				versionText(found.Version),
				found.Path
			)
		)
		process.exit(0)
	end
	local installed, problem = installBlender()
	if installed == nil then
		say(problem)
		printLines(PORTABLE_HELP)
		process.exit(2)
	end
	say(string.format("설치 완료: Blender %s - %s", versionText(installed.Version), installed.Path))
	process.exit(0)
end

----------------------------------------------------------------------
-- 시작
----------------------------------------------------------------------

if not fs.isFile(ROOT .. "/src/shared/Config/Fracture.luau") then
	fatal("프로젝트 루트(ProjectKaiju)에서 실행해야 한다. 현재 폴더: " .. ROOT, 2)
end

local parsed, problem = FractureCli.parseCommand(process.args)
if parsed == nil then
	fatal(problem, 2)
end

if parsed.Command == "check" then
	commandCheck()
elseif parsed.Command == "install" then
	commandInstall()
else
	runBlenderCommand(parsed)
end
