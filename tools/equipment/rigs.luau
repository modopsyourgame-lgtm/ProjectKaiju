--!nonstrict
local fs = require("@lune/fs")
local rbx = require("@lune/roblox")
local process = require("@lune/process")
local Geometry = require("./lib/Geometry")
local Logic = require("../../src/shared/Logic/EquipmentRig")
local cfg = require("../../src/shared/Config/EquipmentRig")
local models = require("../../src/shared/Data/EquipmentModels")
local roster = require("../../src/shared/Data/EquipmentRoster")
local write = table.find(process.args, "--write") ~= nil
local function encode(value)
	if type(value) == "string" then
		return string.format("%q", value)
	end
	if type(value) == "number" then
		return string.format("%.7g", value)
	end
	local items = {}
	if #value > 0 then
		for _, v in value do
			table.insert(items, encode(v))
		end
	else
		local keys = {}
		for k in value do
			table.insert(keys, k)
		end
		table.sort(keys)
		for _, k in keys do
			table.insert(items, k .. " = " .. encode(value[k]))
		end
	end
	return "{ " .. table.concat(items, ", ") .. " }"
end
local lines = {
	"--!strict",
	"-- 보관 원본의 부품 식별자·정규화 회전 중심. tools/equipment/rigs --write",
	"return {",
}
local auto, pending = 0, 0
local Equipment = require("../../src/shared/Logic/Equipment")
local uses = {}
for _, entry in roster do
	local source = Equipment.appearance(roster, entry, function(candidate)
		return models[candidate.Id] == true
	end)
	if source then
		uses[source.Id] = uses[source.Id] or {}
		table.insert(uses[source.Id], entry.Name)
	end
end
local rows = {}

for _, entry in roster do
	if not models[entry.Id] then
		continue
	end
	local path = "assets/equipment/" .. entry.Group .. "/" .. entry.Id .. ".rbxm"
	local model = rbx.deserializeModel(fs.readFile(path))[1]
	local parts = Geometry.parts(model)
	local worldLo, worldHi = Geometry.bounds(parts, rbx.CFrame.identity)
	local origin = rbx.CFrame.new((worldLo + worldHi) / 2)
	local ok, pivot = pcall(function()
		return model.WorldPivot
	end)
	if ok and pivot then
		origin = pivot
	end
	if model.PrimaryPart then
		origin = model.PrimaryPart.CFrame * model.PrimaryPart.PivotOffset
	end
	local lo, hi = Geometry.bounds(parts, origin:Inverse())
	local size = hi - lo
	local unit = math.max(size.X, size.Z)
	local boxes = {}
	for i, part in parts do
		local id = part:GetAttribute(cfg.PartAttribute) or string.format("p%03d", i)
		part:SetAttribute(cfg.PartAttribute, id)
		local a, b = Geometry.bounds({ part }, origin:Inverse())
		table.insert(boxes, {
			Id = id,
			Name = part.Name,
			Lo = { a.X / unit, a.Y / unit, a.Z / unit },
			Hi = { b.X / unit, b.Y / unit, b.Z / unit },
		})
	end
	local data = { Size = { size.X / unit, size.Y / unit, size.Z / unit }, PartCount = #parts }
	if cfg.Groups[entry.Group] then
		local rig, reason = Logic.infer(
			boxes,
			{ Lo = { lo.X / unit, lo.Y / unit, lo.Z / unit }, Hi = { hi.X / unit, hi.Y / unit, hi.Z / unit } },
			cfg
		)
		data.Groups = if rig then rig.Groups else {}
		data.Reason = reason
		table.insert(
			rows,
			string.format(
				"| %s | %s | %s | %s | %s |",
				entry.Id,
				entry.Name,
				table.concat(uses[entry.Id] or {}, ", "),
				if rig then "자동 적용" else "포탑 지정 필요",
				reason
			)
		)
		if rig then
			auto += 1
		else
			pending += 1
		end
		print(entry.Id, entry.Name, if rig then "AUTO " .. #rig.Groups else "MANUAL", reason)
	end
	table.insert(lines, "\t" .. entry.Id .. " = " .. encode(data) .. ",")
	if write then
		fs.writeFile(path, rbx.serializeModel({ model }))
	end
end
table.insert(lines, "}")
if write then
	fs.writeFile("src/shared/Data/EquipmentRigs.luau", table.concat(lines, "\n") .. "\n")
end

if write then
	local heading = "## 포탑·포신 분리 검사"
	local docPath = "docs/EQUIPMENT_ROSTER.md"
	local old = fs.readFile(docPath)
	local start = old:find("\n" .. heading, 1, true)
	local suffix = ""
	if start then
		local following = old:find("\n## ", start + 2, true)
		suffix = if following then old:sub(following) else ""
		old = old:sub(1, start - 1)
	end
	local report = {
		heading,
		"",
		string.format(
			"포탑 종류의 고유 모델 %d개: 자동 적용 %d개, 직접 지정 필요 %d개. 같은 외형을 쓰는 장비는 이 설정을 공유한다.",
			auto + pending,
			auto,
			pending
		),
		"",
		"단일 메시 2개(LAV-25, Yamato)는 원본 부품 분리가 필요하다. 차량의 판정·체력·피해는 유지한다.",
		"",
		"| 모델 ID | 모델 | 사용 장비 | 결과 | 사유 |",
		"|---|---|---|---|---|",
	}
	for _, row in rows do
		table.insert(report, row)
	end
	fs.writeFile(docPath, old:gsub("%s+$", "") .. "\n\n" .. table.concat(report, "\n") .. "\n" .. suffix)
end
print("AUTO", auto, "MANUAL", pending)
