--!strict
-- [순수 Luau · 도구] scripts/fracture.luau 의 순수 부분(Blender 찾기·인자 만들기·결과 요약). Lune 내장(@lune/*)을 쓰지 않고 입력은 전부 인자로 받는다(시험 가능).
-- 계약: docs/stages/stage-9b.md §3.1. 스펙: tests/unit/tools/fracture_cli.spec.luau. 구현 = fracture-lune 패키지.
-- 이 모듈은 Config 를 모른다 — 수치·이름은 호출하는 쪽(scripts/fracture.luau)이 인자로 넘긴다.

local FractureCli = {}

export type Command = "run" | "selftest" | "check" | "install"

-- 명령줄 인자: lune run scripts/fracture <명령> [--only 이름[,이름…]] [--input 폴더] [--update-samples]
export type Parsed = {
	Command: Command,
	Only: { string }?, -- run: 이 건물만(파일 이름, 확장자 제외)
	InputDir: string?, -- run: 입력 폴더 덮어쓰기
	UpdateSamples: boolean, -- selftest: 샘플 manifest·미리보기를 tools/fracture/samples·preview 에 갱신
}

export type Version = { Major: number, Minor: number, Patch: number }

-- blender_main.py 에 넘기는 값(전부 프로젝트 루트 기준이 아니라 **절대 경로**로 넘긴다 — Blender 의 현재 폴더가 다르다)
export type LaunchSpec = {
	ScriptPath: string, -- tools/fracture/blender_main.py 절대 경로
	ConfigPath: string, -- Config.Fracture JSON 파일(scripts/fracture 가 out/_run/config.json 으로 씀)
	Command: "run" | "selftest",
	ResultPath: string, -- 결과 JSON 을 쓸 경로(§3.3)
	InputDir: string?,
	OutDir: string?,
	PreviewDir: string?,
	SamplesDir: string?,
	WorkDir: string?, -- selftest 작업 폴더(tools/fracture/out/_selftest)
	Only: { string }?,
	UpdateSamples: boolean?,
}

-- 결과 JSON(blender_main.py 가 씀, §3.3). 필요한 필드만 타입으로 적는다.
export type BuildingResult = {
	Name: string,
	Status: string, -- "Passed" | "Failed" | "Error"
	Pieces: number?,
	TotalTriangles: number?,
	Errors: { string }?,
	Checks: { { Id: string, Ok: boolean, Detail: string? } }?,
	OutDir: string?,
}
export type RunResult = {
	Schema: number,
	Command: string,
	Ok: boolean,
	NoInput: boolean?,
	BlenderVersion: string?,
	Buildings: { BuildingResult },
	Skipped: { { Name: string, Reason: string } },
	Elapsed: number?,
}
export type SelftestResult = {
	Schema: number,
	Command: string,
	Ok: boolean,
	BlenderVersion: string?,
	Cases: { { Id: string, Ok: boolean, Detail: string? } },
	Elapsed: number?,
}

local USAGE = table.concat({
	"사용법: lune run scripts/fracture <명령> [옵션]",
	"  run [--only 이름[,이름…]] [--input 폴더]   assets_raw/buildings 의 GLB 를 조각으로 분할(.json 이 없는 GLB 는 건너뛰고 목록으로 보고)",
	"  selftest [--update-samples]               샘플 건물로 파이프라인과 모든 자체 시험 실행(Blender 필요)",
	"  check                                     환경 점검(설치하지 않음)",
	"  install                                   Blender 설치만(winget)",
}, "\n")

local COMMANDS: { [string]: boolean } = { run = true, selftest = true, check = true, install = true }

-- 쉼표로 나눈 이름 목록(앞뒤 공백 제거, 빈 항목·중복 제거, 순서 유지)
local function splitNames(text: string): { string }
	local names: { string } = {}
	local seen: { [string]: boolean } = {}
	for piece in string.gmatch(text, "[^,]+") do
		local name = string.match(piece, "^%s*(.-)%s*$") :: string
		if name ~= "" and not seen[name] then
			seen[name] = true
			table.insert(names, name)
		end
	end
	return names
end

-- 명령줄 → Parsed. 알 수 없는 명령·옵션이면 (nil, 한국어 오류 문구). 명령이 없으면 사용법 문구.
function FractureCli.parseCommand(args: { string }): (Parsed?, string?)
	-- `lune run 스크립트 -- 인자` 형태의 구분자 "--" 는 건너뛴다
	local list: { string } = {}
	for _, arg in args do
		if arg ~= "--" then
			table.insert(list, arg)
		end
	end
	local command = list[1]
	if command == nil then
		return nil, USAGE
	end
	if not COMMANDS[command] then
		return nil, "알 수 없는 명령: " .. command .. "\n" .. USAGE
	end

	local parsed: Parsed = { Command = command :: Command, UpdateSamples = false }
	local index = 2
	while index <= #list do
		local arg = list[index]
		local name, inline = string.match(arg, "^(%-%-[%w%-]+)=(.*)$")
		local option = name or arg
		-- 값이 필요한 옵션의 값: --옵션=값 또는 다음 인자(다음 인자가 --로 시작하면 값이 아니다)
		local function takeValue(): (string?, string?)
			local value: string? = inline
			if value == nil then
				value = list[index + 1]
				if value ~= nil and string.sub(value, 1, 2) == "--" then
					value = nil
				end
				if value ~= nil then
					index += 1
				end
			end
			if value == nil or value == "" then
				return nil, option .. " 뒤에 값이 필요하다"
			end
			return value, nil
		end

		if option == "--only" then
			if parsed.Command ~= "run" then
				return nil, "--only 는 run 명령에서만 쓸 수 있다"
			end
			local value, problem = takeValue()
			if value == nil then
				return nil, problem
			end
			local names = splitNames(value)
			if #names == 0 then
				return nil, "--only 뒤에 건물 이름이 필요하다"
			end
			parsed.Only = names
		elseif option == "--input" then
			if parsed.Command ~= "run" then
				return nil, "--input 은 run 명령에서만 쓸 수 있다"
			end
			local value, problem = takeValue()
			if value == nil then
				return nil, problem
			end
			parsed.InputDir = value
		elseif option == "--update-samples" then
			if parsed.Command ~= "selftest" then
				return nil, "--update-samples 는 selftest 명령에서만 쓸 수 있다"
			end
			if inline ~= nil then
				return nil, "--update-samples 는 값을 받지 않는다"
			end
			parsed.UpdateSamples = true
		else
			return nil, "알 수 없는 옵션: " .. arg
		end
		index += 1
	end
	return parsed, nil
end

-- "Blender 4.2.3 LTS" / "Blender 5.0.1" 같은 `blender --version` 출력 첫 줄들에서 버전을 읽는다. 못 읽으면 nil.
function FractureCli.parseBlenderVersion(text: string): Version?
	if type(text) ~= "string" then
		return nil
	end
	local major, minor, patch = string.match(text, "[Bb]lender%s+(%d+)%.(%d+)%.?(%d*)")
	if major == nil or minor == nil then
		return nil
	end
	return { Major = tonumber(major) :: number, Minor = tonumber(minor) :: number, Patch = tonumber(patch) or 0 }
end

-- a > b 이면 양수, 같으면 0, a < b 이면 음수.
function FractureCli.compareVersions(a: Version, b: Version): number
	if a.Major ~= b.Major then
		return if a.Major > b.Major then 1 else -1
	end
	if a.Minor ~= b.Minor then
		return if a.Minor > b.Minor then 1 else -1
	end
	if a.Patch ~= b.Patch then
		return if a.Patch > b.Patch then 1 else -1
	end
	return 0
end

-- 경로 구분자를 / 로 통일하고 끝의 / 를 없앤다(따옴표 제거)
local function normalize(path: string): string
	local text = string.gsub(path, '"', "")
	text = string.gsub(text, "\\", "/")
	text = string.gsub(text, "/+$", "")
	return text
end

-- 대소문자를 가리지 않고 환경 변수를 찾는다(Windows 는 PATH·Path·ProgramFiles·PROGRAMFILES 처럼 철자가 섞인다).
local function getEnv(env: { [string]: string? }, name: string): string?
	local exact = env[name]
	if exact ~= nil and exact ~= "" then
		return exact
	end
	local lowered = string.lower(name)
	for key, value in env do
		if string.lower(key) == lowered and value ~= nil and value ~= "" then
			return value
		end
	end
	return nil
end

-- 폴더 이름에서 첫 버전(`X.Y` 또는 `X.Y.Z`)을 읽는다("Blender 4.2", "blender-4.2.3-windows-x64").
local function versionOfFolder(name: string): Version?
	local major, minor, patch = string.match(name, "(%d+)%.(%d+)%.?(%d*)")
	if major == nil or minor == nil then
		return nil
	end
	return { Major = tonumber(major) :: number, Minor = tonumber(minor) :: number, Patch = tonumber(patch) or 0 }
end

-- 이름 목록을 버전 높은 순으로(같으면 이름순). 버전을 못 읽는 이름은 맨 뒤(이름순). keep 이 false 인 이름은 버린다.
local function sortByVersion(names: { string }, keep: (string) -> boolean): { string }
	local entries: { { Name: string, Version: Version? } } = {}
	for _, name in names do
		if keep(name) then
			table.insert(entries, { Name = name, Version = versionOfFolder(name) })
		end
	end
	table.sort(entries, function(a, b)
		local versionA, versionB = a.Version, b.Version
		if versionA ~= nil and versionB ~= nil then
			local diff = FractureCli.compareVersions(versionA, versionB)
			if diff ~= 0 then
				return diff > 0
			end
		elseif versionA ~= nil then
			return true
		elseif versionB ~= nil then
			return false
		end
		return a.Name < b.Name
	end)
	local result: { string } = {}
	for _, entry in entries do
		table.insert(result, entry.Name)
	end
	return result
end

-- Blender 실행 파일 후보 경로(존재 확인은 호출자). env = process.env(USERPROFILE·LOCALAPPDATA·ProgramFiles·PATH 등, 없을 수 있음), osName = "windows"|"macos"|"linux",
-- listDir(경로) = 하위 항목 이름 목록(없으면 빈 표). 규칙·순서: ① PATH 의 `blender`(그 폴더에 blender 실행 파일이 실제로 있을 때만) ② C:/Program Files/Blender Foundation/Blender X.Y/blender.exe(버전 높은 순)
-- ③ %LOCALAPPDATA%/Programs/Blender Foundation/Blender X.Y/ ④ %LOCALAPPDATA%/Programs/BlenderPortable/**/blender.exe(폴더 이름의 버전 높은 순). 같은 경로 중복 없음(Windows 는 대소문자 무시).
function FractureCli.candidatePaths(
	env: { [string]: string? },
	osName: string,
	listDir: (string) -> { string }
): { string }
	local isWindows = osName == "windows"
	local exeName = if isWindows then "blender.exe" else "blender"
	local result: { string } = {}
	local seen: { [string]: boolean } = {}
	local function add(path: string)
		local key = if isWindows then string.lower(path) else path
		if not seen[key] then
			seen[key] = true
			table.insert(result, path)
		end
	end
	local function hasFile(dir: string, fileName: string): boolean
		for _, name in listDir(dir) do
			local same = if isWindows then string.lower(name) == string.lower(fileName) else name == fileName
			if same then
				return true
			end
		end
		return false
	end

	-- ① PATH
	local pathText = getEnv(env, "PATH")
	if pathText ~= nil then
		local separator = if isWindows then ";" else ":"
		for piece in string.gmatch(pathText, "[^" .. separator .. "]+") do
			local dir = normalize(piece)
			if dir ~= "" and hasFile(dir, exeName) then
				add(dir .. "/" .. exeName)
			end
		end
	end

	if isWindows then
		local programFiles = normalize(getEnv(env, "ProgramFiles") or "C:/Program Files")
		local localAppData = getEnv(env, "LOCALAPPDATA")
		if localAppData == nil then
			local profile = getEnv(env, "USERPROFILE")
			if profile ~= nil then
				localAppData = normalize(profile) .. "/AppData/Local"
			end
		end
		-- <base>/Blender Foundation/Blender X.Y/blender.exe (버전 높은 순)
		local function addInstalls(base: string)
			local root = base .. "/Blender Foundation"
			local folders = sortByVersion(listDir(root), function(name)
				return versionOfFolder(name) ~= nil and string.find(string.lower(name), "blender", 1, true) ~= nil
			end)
			for _, folder in folders do
				add(root .. "/" .. folder .. "/" .. exeName)
			end
		end
		addInstalls(programFiles) -- ②
		if localAppData ~= nil then
			local programs = normalize(localAppData) .. "/Programs"
			addInstalls(programs) -- ③
			-- ④ 포터블: 폴더 이름의 버전 높은 순, 마지막에 포터블 폴더 바로 아래의 blender.exe
			local portable = programs .. "/BlenderPortable"
			local folders = sortByVersion(listDir(portable), function(name)
				local lowered = string.lower(name)
				if string.match(lowered, "%.exe$") ~= nil or string.match(lowered, "%.zip$") ~= nil then
					return false -- 파일
				end
				return versionOfFolder(name) ~= nil or string.find(lowered, "blender", 1, true) ~= nil
			end)
			for _, folder in folders do
				add(portable .. "/" .. folder .. "/" .. exeName)
			end
			add(portable .. "/" .. exeName)
		end
	elseif osName == "macos" then
		add("/Applications/Blender.app/Contents/MacOS/Blender")
	else
		add("/usr/bin/blender")
		add("/usr/local/bin/blender")
		add("/snap/bin/blender")
	end
	return result
end

-- blender -b --factory-startup --python-exit-code <코드> -P <ScriptPath> -- --command … 의 **인자 목록**(프로그램 이름 제외). §3.2 의 형식 그대로.
function FractureCli.buildBlenderArgs(spec: LaunchSpec, pythonExitCode: number): { string }
	local args: { string } = {
		"-b",
		"--factory-startup",
		"--python-exit-code",
		tostring(pythonExitCode),
		"-P",
		spec.ScriptPath,
		"--",
		"--command",
		spec.Command,
		"--config",
		spec.ConfigPath,
		"--result",
		spec.ResultPath,
	}
	local function addOption(flag: string, value: string?)
		if value ~= nil then
			table.insert(args, flag)
			table.insert(args, value)
		end
	end
	addOption("--input-dir", spec.InputDir)
	addOption("--out-dir", spec.OutDir)
	addOption("--preview-dir", spec.PreviewDir)
	addOption("--samples-dir", spec.SamplesDir)
	addOption("--work-dir", spec.WorkDir)
	if spec.Only ~= nil and #spec.Only > 0 then
		addOption("--only", table.concat(spec.Only, ","))
	end
	if spec.UpdateSamples == true then
		table.insert(args, "--update-samples")
	end
	return args
end

-- winget 설치 인자: { "install", "--id", "BlenderFoundation.Blender", "-e", "--accept-package-agreements", "--accept-source-agreements", "--silent" }(id 는 인자로 받는다)
function FractureCli.wingetArgs(packageId: string): { string }
	return {
		"install",
		"--id",
		packageId,
		"-e",
		"--accept-package-agreements",
		"--accept-source-agreements",
		"--silent",
	}
end

local SKIP_REASONS: { [string]: string } = {
	NoJson = ".json 파일이 없어 처리하지 않음",
}

local function formatSeconds(value: number?): string
	if type(value) ~= "number" then
		return ""
	end
	return string.format("%.1f초", value)
end

-- run 결과 → 사용자에게 보일 한국어 줄들 + 종료 코드. 건물마다 한 줄(통과/실패/오류, 조각 수, 삼각형), 실패한 검사 상세, '건너뜀 목록'(json 없음 등), NoInput 이면 '입력 없음'.
-- 종료 코드: 0 = Ok(건너뜀만 있어도 0), 1 = 실패·오류 있음(Ok 가 false 이거나 통과하지 못한 건물이 있으면).
function FractureCli.summarizeRun(result: RunResult): ({ string }, number)
	local lines: { string } = {}
	local buildings = result.Buildings or {}
	local skipped = result.Skipped or {}
	local header = "건물 분할 결과"
	if result.BlenderVersion ~= nil then
		header ..= " (Blender " .. result.BlenderVersion .. ")"
	end
	local elapsed = formatSeconds(result.Elapsed)
	if elapsed ~= "" then
		header ..= ", 경과 " .. elapsed
	end
	table.insert(lines, header)

	local badCount = 0
	for _, building in buildings do
		local label = if building.Status == "Passed"
			then "통과"
			elseif building.Status == "Failed" then "실패"
			elseif building.Status == "Error" then "오류"
			else "알 수 없음(" .. tostring(building.Status) .. ")"
		if building.Status ~= "Passed" then
			badCount += 1
		end
		local line = string.format("[%s] %s", label, building.Name)
		if building.Pieces ~= nil then
			line ..= string.format(" - 조각 %d개", building.Pieces)
		end
		if building.TotalTriangles ~= nil then
			line ..= string.format(", 삼각형 %d개", building.TotalTriangles)
		end
		table.insert(lines, line)
		for _, message in building.Errors or {} do
			table.insert(lines, "    오류: " .. message)
		end
		for _, check in building.Checks or {} do
			if not check.Ok then
				local detail = if check.Detail ~= nil and check.Detail ~= "" then ": " .. check.Detail else ""
				table.insert(lines, "    실패한 검사 " .. check.Id .. detail)
			end
		end
		if building.OutDir ~= nil and building.Status == "Passed" then
			table.insert(lines, "    출력: " .. building.OutDir)
		end
	end

	if #skipped > 0 then
		table.insert(lines, string.format("건너뜀 %d개:", #skipped))
		for _, entry in skipped do
			table.insert(lines, "    - " .. entry.Name .. ": " .. (SKIP_REASONS[entry.Reason] or entry.Reason))
		end
	end
	if result.NoInput == true then
		table.insert(lines, "입력 없음: 처리할 건물 GLB 가 없다(입력 폴더가 없거나 비어 있다).")
	end

	if result.Ok == true and badCount == 0 then
		table.insert(lines, string.format("결과: 통과 (처리 %d개, 건너뜀 %d개)", #buildings, #skipped))
		return lines, 0
	end
	table.insert(lines, string.format("결과: 실패 (통과하지 못한 건물 %d개)", badCount))
	return lines, 1
end

-- selftest 결과 → 한국어 줄들 + 종료 코드(0 = 모든 케이스 통과, 케이스가 하나도 없으면 실패).
function FractureCli.summarizeSelftest(result: SelftestResult): ({ string }, number)
	local lines: { string } = {}
	local cases = result.Cases or {}
	local header = "selftest 결과"
	if result.BlenderVersion ~= nil then
		header ..= " (Blender " .. result.BlenderVersion .. ")"
	end
	local elapsed = formatSeconds(result.Elapsed)
	if elapsed ~= "" then
		header ..= ", 경과 " .. elapsed
	end
	table.insert(lines, header)
	local passed = 0
	for _, case in cases do
		if case.Ok then
			passed += 1
		end
		local detail = if case.Detail ~= nil and case.Detail ~= "" then " - " .. case.Detail else ""
		table.insert(lines, string.format("[%s] %s%s", if case.Ok then "통과" else "실패", case.Id, detail))
	end
	if #cases == 0 then
		table.insert(lines, "결과: 실패 (실행된 시험 케이스가 없다)")
		return lines, 1
	end
	if result.Ok == true and passed == #cases then
		table.insert(lines, string.format("결과: 통과 (%d/%d)", passed, #cases))
		return lines, 0
	end
	table.insert(lines, string.format("결과: 실패 (통과 %d/%d)", passed, #cases))
	return lines, 1
end

-- 연속 배열(키가 1..#t 뿐)인가
local function isArray(value: any): boolean
	if type(value) ~= "table" then
		return false
	end
	local count = 0
	for _ in value do
		count += 1
	end
	return count == #value
end

-- 값이 nil 이거나 지정한 타입이어야 한다. 어긋나면 오류 문구
local function checkOptional(owner: string, tbl: any, field: string, expected: string): string?
	local value = tbl[field]
	if value ~= nil and type(value) ~= expected then
		return string.format("%s.%s 는 %s 여야 한다(실제 %s)", owner, field, expected, type(value))
	end
	return nil
end

local STATUSES: { [string]: boolean } = { Passed = true, Failed = true, Error = true }

-- 건물 하나(Buildings[i])의 모양 점검. 맞으면 nil
local function checkBuildingShape(i: number, building: any): string?
	local owner = string.format("Buildings[%d]", i)
	if type(building) ~= "table" or type(building.Name) ~= "string" then
		return owner .. " 는 Name 문자열이 있는 표여야 한다"
	end
	if type(building.Status) ~= "string" or not STATUSES[building.Status] then
		return owner
			.. ".Status 는 Passed·Failed·Error 중 하나여야 한다(실제 "
			.. tostring(building.Status)
			.. ")"
	end
	for _, field in { "Pieces", "TotalTriangles" } do
		local problem = checkOptional(owner, building, field, "number")
		if problem ~= nil then
			return problem
		end
	end
	local dirProblem = checkOptional(owner, building, "OutDir", "string")
	if dirProblem ~= nil then
		return dirProblem
	end
	if building.Errors ~= nil then
		if not isArray(building.Errors) then
			return owner .. ".Errors 는 배열이어야 한다"
		end
		for _, message in building.Errors do
			if type(message) ~= "string" then
				return owner .. ".Errors 의 항목은 문자열이어야 한다"
			end
		end
	end
	if building.Checks ~= nil then
		if not isArray(building.Checks) then
			return owner .. ".Checks 는 배열이어야 한다"
		end
		for _, check in building.Checks do
			if type(check) ~= "table" or type(check.Id) ~= "string" or type(check.Ok) ~= "boolean" then
				return owner .. ".Checks 의 항목은 { Id: 문자열, Ok: 불리언 } 이어야 한다"
			end
			local detail = checkOptional(owner .. ".Checks", check, "Detail", "string")
			if detail ~= nil then
				return detail
			end
		end
	end
	return nil
end

-- 결과 JSON 을 읽은 값이 계약(§3.3)과 맞는지 확인한다. 맞으면 nil, 아니면 한국어 오류 문구(Blender 가 비정상 종료해 결과 파일이 없거나 깨진 경우를 알리는 데 쓴다).
function FractureCli.checkResultShape(value: any, command: string): string?
	if command ~= "run" and command ~= "selftest" then
		return "알 수 없는 결과 종류: " .. tostring(command)
	end
	if type(value) ~= "table" then
		return "결과가 표(JSON 객체)가 아니다"
	end
	if value.Schema ~= 1 then
		return "결과 Schema 가 1 이 아니다(실제 " .. tostring(value.Schema) .. ")"
	end
	if value.Command ~= command then
		return string.format("결과 Command 가 %s 여야 한다(실제 %s)", command, tostring(value.Command))
	end
	if type(value.Ok) ~= "boolean" then
		return "결과 Ok 는 불리언이어야 한다"
	end
	local elapsedProblem = checkOptional("결과", value, "Elapsed", "number")
	if elapsedProblem ~= nil then
		return elapsedProblem
	end
	local versionProblem = checkOptional("결과", value, "BlenderVersion", "string")
	if versionProblem ~= nil then
		return versionProblem
	end

	if command == "selftest" then
		if not isArray(value.Cases) then
			return "결과 Cases 는 배열이어야 한다"
		end
		for i, case in value.Cases do
			if type(case) ~= "table" or type(case.Id) ~= "string" or type(case.Ok) ~= "boolean" then
				return string.format("결과 Cases[%d] 는 { Id: 문자열, Ok: 불리언 } 이어야 한다", i)
			end
			local detail = checkOptional(string.format("Cases[%d]", i), case, "Detail", "string")
			if detail ~= nil then
				return detail
			end
		end
		return nil
	end

	local noInputProblem = checkOptional("결과", value, "NoInput", "boolean")
	if noInputProblem ~= nil then
		return noInputProblem
	end
	if not isArray(value.Buildings) then
		return "결과 Buildings 는 배열이어야 한다"
	end
	for i, building in value.Buildings do
		local problem = checkBuildingShape(i, building)
		if problem ~= nil then
			return problem
		end
	end
	if not isArray(value.Skipped) then
		return "결과 Skipped 는 배열이어야 한다"
	end
	for i, entry in value.Skipped do
		if type(entry) ~= "table" or type(entry.Name) ~= "string" or type(entry.Reason) ~= "string" then
			return string.format("결과 Skipped[%d] 는 { Name: 문자열, Reason: 문자열 } 이어야 한다", i)
		end
	end
	return nil
end

return FractureCli
