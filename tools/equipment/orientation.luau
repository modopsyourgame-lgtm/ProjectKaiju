--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local Geometry = require("./lib/Geometry")
local Equipment = require("../../src/shared/Logic/Equipment")
local Orientation = require("../../src/shared/Logic/EquipmentOrientation")
local cfg = require("../../src/shared/Config/EquipmentOrientation")
local manual = require("../../src/shared/Config/EquipmentCorrections")
local roster = require("../../src/shared/Data/EquipmentRoster")
local models = require("../../src/shared/Data/EquipmentModels")

local byId, uses = {}, {}
for _, entry in roster do
	byId[entry.Id] = entry
	local source = Equipment.appearance(roster, entry, function(candidate)
		return models[candidate.Id] == true
	end)
	if source then
		uses[source.Id] = uses[source.Id] or {}
		table.insert(uses[source.Id], entry.Name)
	end
end

local ids = {}
for id in models do
	table.insert(ids, id)
end
table.sort(ids)
local config = {
	"--!strict",
	"-- 보관 외형 기준 자동 회전. lune run tools/equipment/orientation --write",
	"return {",
}
local auto, pending, corrections = {}, {}, 0
for _, id in ids do
	local entry = assert(byId[id], "편성에 없는 모델 " .. id)
	local path = "assets/equipment/" .. entry.Group .. "/" .. id .. ".rbxm"
	local model = roblox.deserializeModel(fs.readFile(path))[1]
	local boxes = {}
	local root = model.PrimaryPart
	local origin = roblox.CFrame.identity
	if root then
		origin = root.CFrame * root.PivotOffset
	else
		local ok, pivot = pcall(function()
			return model.WorldPivot
		end)
		if ok and pivot then
			origin = pivot
		end
	end
	for _, part in Geometry.parts(model) do
		local lo, hi = Geometry.bounds({ part }, origin:Inverse())
		local name = part.Name:lower()
		local function has(word)
			return name:find(word, 1, true) ~= nil
		end
		table.insert(boxes, {
			Lo = { lo.X, lo.Y, lo.Z },
			Hi = { hi.X, hi.Y, hi.Z },
			Glass = part.Material == roblox.Enum.Material.Glass or (part.Transparency > 0 and part.Transparency < 1),
			Barrel = has("barrel") or has("muzzle") or has("gun tube"),
			Nose = has("nose") or has("radome"),
			Driver = has("driver") or has("windshield") or has("windscreen"),
		})
	end
	local yaw, reason = Orientation.infer(entry.Group, boxes, cfg)
	if yaw then
		table.insert(config, string.format("\t%s = %d, -- 고정값(모델 분석 결과)", id, yaw))
	end
	local row = { id, entry.Name, table.concat(uses[id], ", "), reason }
	if manual[id] and manual[id].Yaw ~= nil then
		corrections += 1
	elseif yaw then
		table.insert(auto, row)
	else
		table.insert(pending, row)
	end
end
table.insert(config, "}")
local heading = "## 모델 단위 방향 보정"
local docs = {
	heading,
	"",
	string.format(
		"실제 외형 %d개 중 **직접 보정 %d개**, 자동 방향 적용 %d개, 수동 저장 완료 %d개다.",
		#ids,
		#pending,
		#auto,
		corrections
	),
	"같은 외형을 사용하는 편성 장비는 보정값을 공유한다. 회색 외형은 집계에서 제외한다.",
	"",
	"위의 142종 표는 외형 표시 점검 당시 기록이다. 밀폐 장비의 현재 보정 대상은 아래 목록을 따른다.",
	"",
	"모델을 구성하는 파트의 경계와 재질로 방향을 판단한다. 한 덩어리로 합쳐진 메시는 내부 형상을 구분할 수 없으므로 검토 목록에 남길 수 있다.",
	"",
	"| 모델 ID | 모델 이름 | 이 외형을 쓰는 장비 | 직접 보정 사유 |",
	"|---|---|---|---|",
}
for _, row in pending do
	table.insert(docs, "| " .. table.concat(row, " | ") .. " |")
end
if table.find(process.args, "--write") then
	fs.writeFile("src/shared/Data/EquipmentAutoYaw.luau", table.concat(config, "\n") .. "\n")
	local path = "docs/EQUIPMENT_ROSTER.md"
	local old = fs.readFile(path)
	local start = string.find(old, "\n" .. heading, 1, true)
	local suffix = ""
	if start then
		local nextSection = string.find(old, "\n## ", start + 2, true)
		if nextSection then
			suffix = old:sub(nextSection)
		end
		old = old:sub(1, start - 1)
	end
	fs.writeFile(path, old:gsub("%s+$", "") .. "\n\n" .. table.concat(docs, "\n") .. "\n" .. suffix)
end
print(
	string.format(
		"모델 %d / 직접 보정 %d / 자동 적용 %d / 수동 완료 %d",
		#ids,
		#pending,
		#auto,
		corrections
	)
)
