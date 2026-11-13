--!nonstrict
-- Studio에서 얻은 충돌 표면 표본과 보관 파트 경계로 최대 상한 개의 상자를 만든다.
local fs = require("@lune/fs")
local rbx = require("@lune/roblox")
local serde = require("@lune/serde")
local process = require("@lune/process")
local Geometry = require("./lib/Geometry")
local Collision = require("../../src/shared/Logic/EquipmentCollision")
local config = require("../../src/shared/Config/EquipmentCollision")
local roster = require("../../src/shared/Data/EquipmentRoster")
local sourcePath = process.args[1] or "assets/equipment-analysis/collision-surfaces.json.gz"
local sourceData = fs.readFile(sourcePath)
if sourcePath:sub(-3) == ".gz" then
	sourceData = serde.decompress("gzip", sourceData)
end
local surfaces = serde.decode("json", sourceData)
local lines = {
	"--!strict",
	"-- 임시값: 보관 외형의 파트 경계 / Studio 표면 측정에서 생성. tools/equipment/collision",
	"return {",
}
local count = 0
for _, entry in roster do
	local sample = surfaces[entry.Id]
	if not sample then
		local path = "assets/equipment/" .. entry.Group .. "/" .. entry.Id .. ".rbxm"
		if entry.Group == "Rifle" or not fs.isFile(path) then
			continue
		end
		local model = rbx.deserializeModel(fs.readFile(path))[1]
		local lo, hi = Geometry.bounds(Geometry.parts(model), rbx.CFrame.identity)
		local size = hi - lo
		sample = { Points = {}, Size = { size.X, size.Y, size.Z } }
	end
	local atoms = {}
	for _, p in sample.Points do
		table.insert(atoms, { Lo = p, Hi = p })
	end
	local bounds = Collision.bounds(atoms)
	local useSurface = true
	for axis = 1, 3 do
		if
			math.abs((bounds.Hi[axis] - bounds.Lo[axis]) / sample.Size[axis] - 1)
			> config.MaxAxisError + config.MeasurementEpsilon
		then
			useSurface = false
		end
	end
	if not useSurface then
		atoms = {}
		local model =
			rbx.deserializeModel(fs.readFile("assets/equipment/" .. entry.Group .. "/" .. entry.Id .. ".rbxm"))[1]
		local parts = Geometry.parts(model)
		local modelLo, modelHi = Geometry.bounds(parts, rbx.CFrame.identity)
		local origin = rbx.CFrame.new((modelLo + modelHi) * 0.5)
		local ok, pivot = pcall(function()
			return model.WorldPivot
		end)
		if ok and pivot then
			origin = pivot
		end
		if model.PrimaryPart then
			origin = model.PrimaryPart.CFrame * model.PrimaryPart.PivotOffset
		end
		for _, part in parts do
			if part.Transparency >= 1 then
				continue
			end
			local lo, hi = Geometry.bounds({ part }, origin:Inverse())
			table.insert(atoms, { Lo = { lo.X, lo.Y, lo.Z }, Hi = { hi.X, hi.Y, hi.Z } })
		end
	end
	local boxes = Collision.partition(atoms, config)
	local function vector(v)
		return string.format("{ %.6f, %.6f, %.6f }", table.unpack(v))
	end
	table.insert(
		lines,
		"\t" .. entry.Id .. " = { -- 임시값: " .. (useSurface and "Studio 충돌 표면" or "원본 파트 경계")
	)
	table.insert(lines, "\t\tSourceSize = " .. vector(sample.Size) .. ",")
	table.insert(lines, '\t\tSource = "' .. (useSurface and "Surface" or "PartBounds") .. '",')
	table.insert(lines, "\t\tBoxes = {")
	for _, box in boxes do
		for axis = 1, 3 do
			if box.Hi[axis] - box.Lo[axis] < config.MinThickness then
				local center = (box.Hi[axis] + box.Lo[axis]) / 2
				box.Lo[axis] = center - config.MinThickness / 2
				box.Hi[axis] = center + config.MinThickness / 2
			end
		end
		table.insert(lines, "\t\t\t{ Lo = " .. vector(box.Lo) .. ", Hi = " .. vector(box.Hi) .. " },")
	end
	table.insert(lines, "\t\t},\n\t},")
	count += 1
end
table.insert(lines, "}")
fs.writeFile("src/shared/Config/EquipmentCollisionModels.luau", table.concat(lines, "\n") .. "\n")
print("collision models", count)
