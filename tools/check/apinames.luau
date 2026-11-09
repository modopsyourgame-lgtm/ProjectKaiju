--!nonstrict
-- [도구 B] 존재하지 않는 Roblox API 이름 의심 탐지. 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run tools/check/apinames
--
-- 하는 일(자세한 규칙은 lib/ApiNames.luau 머리말):
--   1) roblox.yml(Selene 이 만든 Roblox API 목록)과 Luau 표준 라이브러리에서 "알려진 멤버 이름"을 모은다.
--   2) src/ 의 모든 Luau 에서 주석·문자열을 지운 뒤 .이름 접근과 :이름( 호출을 모은다.
--   3) (알려진 이름 ∪ 저장소가 정의한 이름 ∪ tools/check/apinames_allow.txt) 에 없는 이름을 "파일:줄" 로 보고한다.
-- 출력은 "경로:줄 메시지" 한 줄씩 + 마지막에 한 줄 요약. 의심이 하나라도 있으면 종료 코드 1, 없으면 0.
--
-- roblox.yml 의 structs 는 일부 클래스(BasePart, Instance, RunService 등)의 메서드만 담고 있어서
-- Players:GetPlayers, RemoteEvent:FireClient 같은 정당한 메서드는 apinames_allow.txt 에 이유와 함께 등록해야 한다.
--
-- 성능(roblox.yml 약 780KB, 이 개발 PC): serde.decode("yaml") 약 0.07초, src 전체 점검까지 합쳐도 1초 미만.
-- 충분히 빨라서 줄 단위 스캐너 같은 우회는 만들지 않았다. 느려지면 아래 "읽기" 시간이 요약 줄에 나오니 확인할 것.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local ApiNames = require("./lib/ApiNames")

local STD_PATH = "roblox.yml"
local ALLOW_PATH = "tools/check/apinames_allow.txt"
local SOURCE_DIR = "src"

-- 실행 환경 점검: 하나라도 빠지면 오탐이 쏟아지므로 이유를 알려 주고 바로 끝낸다.
local function fatal(message: string)
	print("apinames: " .. message)
	process.exit(1)
end

local function countKeys(set: { [string]: boolean }): number
	local count = 0
	for _ in set do
		count += 1
	end
	return count
end

-- dir 아래의 .luau/.lua 파일을 재귀적으로 모은다(이름순). Path 는 프로젝트 루트 기준 "/" 경로.
local function collectSources(dir: string, out: { ApiNames.SourceFile })
	local entries = fs.readDir(dir)
	table.sort(entries)
	for _, entry in entries do
		local path = dir .. "/" .. entry
		if fs.isDir(path) then
			collectSources(path, out)
		elseif string.match(entry, "%.luau?$") ~= nil then
			table.insert(out, { Path = path, Source = fs.readFile(path) })
		end
	end
end

local startedAt = os.clock()

if not fs.isFile(STD_PATH) then
	fatal(
		STD_PATH
			.. " 이 없다. selene generate-roblox-std 를 먼저 실행하세요 (scripts/check 의 selene 단계가 자동으로 만든다)"
	)
end
if not fs.isDir(SOURCE_DIR) then
	fatal(SOURCE_DIR .. " 폴더를 찾을 수 없다. 프로젝트 루트(ProjectKaiju)에서 실행하세요")
end
if not fs.isFile(ALLOW_PATH) then
	fatal(ALLOW_PATH .. " 가 없다(허용 목록은 도구의 일부다). 빈 파일이라도 있어야 한다")
end

-- 1) roblox.yml → 알려진 이름
local decodeStartedAt = os.clock()
local decodedOk, std = pcall(function()
	return serde.decode("yaml", fs.readFile(STD_PATH))
end)
if not decodedOk then
	-- 오류 문자열 뒤에 스택 추적이 붙어 있어서 첫 줄만 보여 준다
	local reason = string.match(tostring(std), "^[^\r\n]*")
	fatal(
		STD_PATH
			.. " 을 YAML 로 읽지 못했다: "
			.. tostring(reason)
			.. " (selene generate-roblox-std 로 다시 만드세요)"
	)
end
local decodeSeconds = os.clock() - decodeStartedAt

local known, knownError = ApiNames.buildKnownNames(std)
if known == nil then
	fatal(tostring(knownError))
end

-- 2) 허용 목록
local allow = ApiNames.parseAllowList(fs.readFile(ALLOW_PATH))
local failures = 0
for _, problem in allow.Problems do
	print(string.format("%s:%d %s", ALLOW_PATH, problem.Line, problem.Message))
	failures += 1
end

-- 3) 점검
local files = {}
collectSources(SOURCE_DIR, files)
local report = ApiNames.check(files, known, allow.Names)
for _, problem in report.Problems do
	print(ApiNames.formatProblem(problem))
	failures += 1
end

-- 참고(실패 사유 아님): 허용 목록 정리 안내
local audit = ApiNames.auditAllowList(allow.Entries, known, report.Used)
if #audit.Unused > 0 then
	print(
		"참고: 코드가 더 이상 쓰지 않는 허용 이름(지워도 된다): "
			.. table.concat(audit.Unused, ", ")
	)
end
if #audit.Redundant > 0 then
	print(
		"참고: roblox.yml/표준 라이브러리가 이미 아는 허용 이름(지워도 된다): "
			.. table.concat(audit.Redundant, ", ")
	)
end
for _, entry in allow.Duplicates do
	print(string.format("참고: %s:%d 허용 이름 '%s' 이 중복이다", ALLOW_PATH, entry.Line, entry.Name))
end

-- 실패 안내는 요약 줄 앞에 둔다(출력의 마지막 줄은 항상 요약)
if #report.Problems > 0 then
	print(
		"  → 정당한 Roblox API 라면 "
			.. ALLOW_PATH
			.. " 에 '이름  # 어느 클래스의 실제 API, 출처' 로 추가하고, 오타·환각이면 코드를 고치세요."
	)
	print(
		"  → 실재 여부는 https://create.roblox.com/docs/reference/engine 에서 확인한다(추측으로 허용 목록을 늘리지 않는다)."
	)
end
if #allow.Problems > 0 then
	print(
		"  → 허용 파일은 줄마다 '이름  # 이유' 형식이다(이름은 영문·숫자·_ 한 단어, 이유 주석 필수)."
	)
end

local summary = string.format(
	"파일 %d개 점검, 알려진 이름 %d개·저장소 정의 %d개·허용 %d개 (roblox.yml 읽기 %.2f초, 전체 %.2f초)",
	#files,
	countKeys(known),
	countKeys(report.Defined),
	#allow.Entries,
	decodeSeconds,
	os.clock() - startedAt
)
if failures > 0 then
	print(string.format("apinames: 실패 %d건. %s", failures, summary))
	process.exit(1)
end
print("apinames: 의심 0건. " .. summary)
