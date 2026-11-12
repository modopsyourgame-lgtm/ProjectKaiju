--!nonstrict
-- Lune에서 현재 Rojo 외형을 정리하고 외형별 전후 파트 수를 기록한다.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local config = require("../../src/shared/Config/Equipment")
local roster = require("../../src/shared/Data/EquipmentRoster")
local Geometry = require("./lib/Geometry")

local results = {}
for _, entry in roster do
	local path = `assets/equipment/{entry.Group}/{entry.Id}.rbxm`
	if fs.isFile(path) then
		local model = roblox.deserializeModel(fs.readFile(path))[1]
		local parts = Geometry.parts(model)
		local cap = config.MaxParts[entry.Group] or config.MaxParts.Vehicle
		local removed, possible = Geometry.prune(parts, cap, config.Decoration)
		if removed == nil then
			fs.removeFile(path)
			results[entry.Id] = { Before = #parts, Minimum = possible, Cap = cap, Status = "Parts" }
		else
			local kept = #parts - removed
			model:SetAttribute("EquipmentPartCount", kept)
			fs.writeFile(path, roblox.serializeModel({ model }))
			results[entry.Id] = { Before = #parts, Parts = kept, Removed = removed, Cap = cap, Status = "Applied" }
		end
	end
end
fs.writeFile("build/equipment-part-limits.json", serde.encode("json", results, true))
