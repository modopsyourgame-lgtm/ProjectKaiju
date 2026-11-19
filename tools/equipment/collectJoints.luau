--!nonstrict
-- [도구] F8 DevTools "관절 보정"이 Studio Output 에 남긴 [JOINT] 로그를 모아 괴수 관절 위치·절단 비율 데이터에 반영한다(D-384).
--
--     lune run tools/equipment/collectJoints [로그 폴더]            # 어떤 보정이 있는지 보기만 한다
--     lune run tools/equipment/collectJoints --apply [로그 폴더]    # Data/KaijuJoints · Data/KaijuCutOverrides 를 쓴다("관절 반영해")
--
-- 로그 폴더를 주지 않으면 %LOCALAPPDATA%/Roblox/logs 의 Studio 로그를 읽는다. 같은 괴수의 [JOINT] 가 여러 번 있으면 가장 나중 것이 이긴다(파일 이름 순, 파일 안 순서).
-- 절단 비율은 Blender 를 다시 돌려야(lune run scripts/prepare_meshy --kaiju) 모양에 반영된다.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local KaijuJoints = require("../../src/shared/Logic/KaijuJoints")
local Rig = require("../../src/shared/Logic/KaijuRig")
local Design = require("../../src/shared/Data/KaijuDesign")
local currentJoints = require("../../src/shared/Data/KaijuJoints")
local currentCuts = require("../../src/shared/Data/KaijuCutOverrides")

local apply = process.args[1] == "--apply"
local source = process.args[if apply then 2 else 1]
local directory = source or (assert(process.env.LOCALAPPDATA, "LOCALAPPDATA 없음") .. "/Roblox/logs")
assert(fs.isDir(directory), "Studio 로그 폴더를 찾을 수 없습니다: " .. directory)

local models = {}
for id in Design do
	models[id] = true
end
local function validName(name)
	return name == "Body" or (Rig.segment(name)) ~= nil
end
local function decode(raw)
	return serde.decode("json", raw)
end

local files = {}
for _, file in fs.readDir(directory) do
	if file:match("_Studio_.+%.log$") or file:match("%.log$") and source ~= nil then
		table.insert(files, file)
	end
end
table.sort(files)

local latest = {} -- 괴수 ID → 기록(관절이 있는 가장 나중 것, 절단은 따로 모은다)
local cutRecords = {}
local seen = 0
for _, file in files do
	local readable, contents = pcall(fs.readFile, directory .. "/" .. file)
	if not readable then
		warn("읽지 못한 로그 " .. file)
		continue
	end
	for line in contents:gmatch("[^\r\n]+") do
		if line:find("[JOINT]", 1, true) then
			local record = KaijuJoints.parse(line, models, decode, validName)
			if record ~= nil then
				seen += 1
				if next(record.Joints) ~= nil then
					latest[record.Model] = record
				end
				if #record.Cuts > 0 then
					cutRecords[record.Model] = record
				end
			end
		end
	end
end

local data = currentJoints
local cuts = currentCuts
local changed = {}
for id, record in latest do
	data = KaijuJoints.merge(data, record)
	table.insert(changed, id)
end
for id, record in cutRecords do
	local row = Design[id]
	local glbId = row.Texture or row.Asset
	cuts = KaijuJoints.mergeCuts(cuts, glbId, record.Cuts)
	table.insert(changed, id .. "(절단 비율)")
end
table.sort(changed)
print(string.format("[JOINT] 기록 %d개 · 반영할 괴수 %d", seen, #changed))
for _, id in changed do
	print("  " .. id)
end
if not apply then
	return
end
assert(#changed > 0, "반영할 [JOINT] 기록이 없습니다")
fs.writeFile("src/shared/Data/KaijuJoints.luau", KaijuJoints.render(data))
fs.writeFile("src/shared/Data/KaijuCutOverrides.luau", KaijuJoints.renderCuts(cuts))
print(
	"Data/KaijuJoints.luau · Data/KaijuCutOverrides.luau 를 갱신했습니다. 절단 비율을 바꿨다면 lune run scripts/prepare_meshy --kaiju 를 다시 실행하세요."
)
