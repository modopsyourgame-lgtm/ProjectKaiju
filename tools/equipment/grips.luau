--!nonstrict
local fs = require("@lune/fs")
local rbx = require("@lune/roblox")
local Geometry = require("./lib/Geometry")
local Grip = require("../../src/shared/Logic/EquipmentGrip")
local cfg = require("../../src/shared/Config/EquipmentGrip")
local roster = require("../../src/shared/Data/EquipmentRoster")
local models = require("../../src/shared/Data/EquipmentModels")
local Equipment = require("../../src/shared/Logic/Equipment")
local lines = { "--!strict", "-- 보관 소총 분석. tools/equipment/grips", "return {" }
local rows = {
	"## 소총 방향·손잡이 보정",
	"",
	"| 모델 | 사용 장비 | 방향 | 손잡이 | 사유 |",
	"|---|---|---|---|---|",
}
for _, entry in roster do
	if entry.Group ~= "Rifle" or not models[entry.Id] then
		continue
	end
	local m = rbx.deserializeModel(fs.readFile("assets/equipment/Rifle/" .. entry.Id .. ".rbxm"))[1]
	local parts = Geometry.parts(m)
	local lo, hi = Geometry.bounds(parts, rbx.CFrame.identity)
	local origin = rbx.CFrame.new((lo + hi) / 2)
	local ok, pivot = pcall(function()
		return m.WorldPivot
	end)
	if ok and pivot then
		origin = pivot
	end
	if m.PrimaryPart then
		origin = m.PrimaryPart.CFrame * m.PrimaryPart.PivotOffset
	end
	local boxes = {}
	for _, p in parts do
		local a, b = Geometry.bounds({ p }, origin:Inverse())
		table.insert(boxes, { Name = p.Name, Lo = { a.X, a.Y, a.Z }, Hi = { b.X, b.Y, b.Z } })
	end
	local result, reason = Grip.infer(boxes, cfg)
	local uses = {}
	for _, candidate in roster do
		if candidate.Group == "Rifle" then
			local source = Equipment.appearance(roster, candidate, function(e)
				return models[e.Id] == true
			end)
			if source and source.Id == entry.Id then
				table.insert(uses, candidate.Name)
			end
		end
	end
	local value = "{ Reason = " .. string.format("%q", reason)
	if result then
		value ..= ", Yaw = " .. result.Yaw
		if result.Point then
			value ..= string.format(", Point = { %.7g, %.7g, %.7g }", table.unpack(result.Point))
		end
	end
	table.insert(lines, "\t" .. entry.Id .. " = " .. value .. " },")
	table.insert(
		rows,
		string.format(
			"| %s (%s) | %s | %s | %s | %s |",
			entry.Name,
			entry.Id,
			table.concat(uses, ", "),
			if result then result.Yaw .. "° 자동" else "직접 보정",
			if result and result.Point then "자동" else "직접 보정",
			reason
		)
	)
end
table.insert(lines, "}")
fs.writeFile("src/shared/Data/EquipmentGrips.luau", table.concat(lines, "\n") .. "\n")
local path = "docs/EQUIPMENT_ROSTER.md"
local text = fs.readFile(path)
local start = text:find("## 소총 방향·손잡이 보정", 1, true)
if start then
	local ending = text:find("\n## ", start + 1)
	text = text:sub(1, start - 1) .. table.concat(rows, "\n") .. "\n" .. (ending and text:sub(ending) or "")
else
	text ..= "\n" .. table.concat(rows, "\n") .. "\n"
end
fs.writeFile(path, text)
