--!nonstrict
-- [도구 A] require 정적 점검. 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run tools/check/requires              저장소 점검(문제가 있으면 종료 코드 1)
--     lune run tools/check/requires -v           통과해도 해석된 의존 관계(파일 → 파일)를 모두 출력
--     lune run tools/check/requires <폴더>       다른 프로젝트 폴더를 점검(default.project.json 이 있는 폴더. 점검 도구 시험용)
--
-- 하는 일(자세한 규칙·지원하는 require 표현은 lib/RequireGraph.luau 머리말):
--   1) default.project.json 의 $path 매핑으로 Rojo 규칙의 가상 인스턴스 트리를 만든다.
--   2) 트리에 매핑된 모든 Luau 의 require(...) 인자를 해석해서 해석 불가·존재하지 않는 경로를 찾는다.
--   3) 순환 require, Services↔Services / Controllers↔Controllers 직접 require, 서버 전용 모듈 참조를 찾는다.
--   4) 순수 파일(Logic·Data·Config·Assets, [순수] Util)에서 require 와 Roblox 전역 사용을 찾는다.
-- 의도적 예외는 해당 줄 끝에 `-- requires:ignore` 주석.
-- 출력은 "경로:줄 메시지" 한 줄씩 + 마지막에 한 줄 요약. 문제가 하나라도 있으면 종료 코드 1, 없으면 0, 도구를 쓸 수 없으면 2.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local RequireGraph = require("./lib/RequireGraph")

local PROJECT_FILE = "default.project.json"

local function fatal(message: string)
	print("requires: " .. message)
	process.exit(2)
end

local verbose = false
local root = "."
for _, argument in process.args do
	if argument == "-v" or argument == "--verbose" then
		verbose = true
	else
		root = argument
	end
end

-- 프로젝트 루트 기준 상대 경로를 실제 디스크 경로로
local function diskPath(relative: string): string
	if root == "." then
		return relative
	end
	return root .. "/" .. relative
end

local projectPath = diskPath(PROJECT_FILE)
if not fs.isFile(projectPath) then
	fatal(projectPath .. " 을 찾을 수 없다. 프로젝트 루트(ProjectKaiju)에서 실행하세요")
end

local decoded, project = pcall(function()
	return serde.decode("json", fs.readFile(projectPath))
end)
if not decoded then
	fatal(projectPath .. " 을 JSON 으로 읽지 못했다: " .. string.match(tostring(project), "^[^\r\n]*"))
end

-- 프로젝트 파일이 가리키는 $path 들(트리 전체에서)
local function collectProjectPaths(definition: any, out: { string })
	if type(definition) ~= "table" then
		return
	end
	if type(definition["$path"]) == "string" then
		table.insert(out, definition["$path"])
	end
	for key, child in definition do
		if string.sub(key, 1, 1) ~= "$" then
			collectProjectPaths(child, out)
		end
	end
end

local files: { [string]: string } = {}
local dirs: { string } = {}

local function isLuauSource(name: string): boolean
	return string.match(name, "%.luau?$") ~= nil
end

-- relative(프로젝트 루트 기준) 아래의 모든 파일과 폴더를 모은다. 소스(.luau/.lua)만 내용을 읽는다.
local function walk(relative: string)
	local path = diskPath(relative)
	if fs.isDir(path) then
		table.insert(dirs, relative)
		local entries = fs.readDir(path)
		table.sort(entries)
		for _, entry in entries do
			walk(relative .. "/" .. entry)
		end
	elseif fs.isFile(path) then
		files[relative] = isLuauSource(relative) and fs.readFile(path) or ""
	end
end

local mappedPaths: { string } = {}
collectProjectPaths(project.tree, mappedPaths)
for _, mapped in mappedPaths do
	walk((string.gsub(string.gsub(mapped, "\\", "/"), "/+$", "")))
end

local startedAt = os.clock()
local result = RequireGraph.analyze({
	Project = project,
	Files = files,
	Dirs = dirs,
	Options = { ProjectFile = PROJECT_FILE },
})
local elapsed = os.clock() - startedAt

for _, diagnostic in result.Diagnostics do
	print(RequireGraph.formatDiagnostic(diagnostic))
end

if verbose then
	local fromFiles = {}
	for fromFile in result.Edges do
		table.insert(fromFiles, fromFile)
	end
	table.sort(fromFiles)
	for _, fromFile in fromFiles do
		local targets = {}
		for toFile in result.Edges[fromFile] do
			table.insert(targets, toFile)
		end
		table.sort(targets)
		for _, toFile in targets do
			print(string.format("  %s:%d → %s", fromFile, result.Edges[fromFile][toFile], toFile))
		end
	end
end

local stats = result.Stats
local summary = string.format(
	"스크립트 %d개, require %d건, 의존 관계 %d개 (%.2f초)",
	stats.Scripts,
	stats.Requires,
	stats.Edges,
	elapsed
)
if #result.Diagnostics == 0 then
	print("requires 점검 통과: " .. summary)
	process.exit(0)
end
print(string.format("requires 점검 실패: 문제 %d건 (%s)", #result.Diagnostics, summary))
process.exit(1)
