--!nonstrict
-- 항공기 경고음 WAV 생성기(D-395). 단순한 사인파·사각파 비프만 만든다(사람 목소리 없음). 프로젝트 루트에서 실행한다:
--     lune run tools/sounds/generateWarnings            assets_raw/sounds/warnings/<이름>.wav 를 (다시) 만든다
--     lune run tools/sounds/generateWarnings --check    파일을 쓰지 않고 저장소의 파일이 이 도구가 만드는 바이트와 같은지만 본다(다르면 종료 코드 1)
-- 같은 입력 = 같은 파일이다(난수·시간 없음). 합성 규칙은 tools/sounds/lib/WarningTones.luau, 이름은 Config.AircraftWarning.Kinds 의 종류 이름과 같다.
-- 만든 파일을 Roblox 에 올리는 일은 사람이 한다(docs/AIRCRAFT_WARNINGS.md): 올린 뒤 받은 숫자 ID 를 Config.AircraftWarning.Kinds.<이름>.SoundId 에 붙여 넣는다.
local fs = require("@lune/fs")
local process = require("@lune/process")
local WarningTones = require("./lib/WarningTones")

local OUTPUT_DIR = "assets_raw/sounds/warnings"

local checkOnly = false
for _, argument in process.args do
	if argument == "--check" then
		checkOnly = true
	else
		print("알 수 없는 인자: " .. argument)
		process.exit(2)
	end
end

if not fs.isFile("default.project.json") then
	print("프로젝트 루트(ProjectKaiju)에서 실행하세요")
	process.exit(2)
end

if not checkOnly and not fs.isDir(OUTPUT_DIR) then
	fs.writeDir(OUTPUT_DIR)
end

local different = 0
for _, name in WarningTones.names() do
	local path = OUTPUT_DIR .. "/" .. name .. ".wav"
	local bytes = WarningTones.generate(name)
	local header = WarningTones.parse(bytes)
	if checkOnly then
		local existing = if fs.isFile(path) then fs.readFile(path) else nil
		local same = existing == bytes
		if not same then
			different += 1
		end
		print(string.format("%-8s %s", if same then "같음" else "다름", path))
	else
		fs.writeFile(path, bytes)
		print(
			string.format(
				"%s  %.2f초  %d바이트  최대 진폭 %d",
				path,
				header.Seconds,
				header.TotalBytes,
				header.Peak
			)
		)
	end
end

if checkOnly and different > 0 then
	print(different .. "개가 다르다. lune run tools/sounds/generateWarnings 로 다시 만드세요")
	process.exit(1)
end
