--!nonstrict
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local serde = require("@lune/serde")
local geometry = require("../../../tools/equipment/lib/Geometry")

return function(t)
	t.test("Meshy 20종의 업로드 텍스처·차체 치수·포탑 연결이 Rojo 외형에 남는다", function()
		local targets = t.load("shared/Data/EquipmentMeshyTargets")
		local applied = t.load("shared/Data/EquipmentModels")
		local rigs = t.load("shared/Data/EquipmentRigs")
		local rigSettings = t.load("shared/Config/EquipmentRig")
		local settings = t.load("shared/Config/EquipmentMeshyPreparation")
		local hulls = t.load("shared/Config/EquipmentHulls")
		local collision = t.load("shared/Config/EquipmentCollisionModels")
		local triangles = serde.decode("json", fs.readFile("tools/equipment/triangle-reference.json"))
		local count = 0
		for _, entry in t.load("shared/Data/EquipmentRoster") do
			local id = entry.Id
			if not targets[id] then
				continue
			end
			count += 1
			assert(applied[id] and hulls.Shapes[id] and collision[id], id)
			local root = rb.deserializeModel(fs.readFile("assets/equipment/" .. entry.Group .. "/" .. id .. ".rbxm"))[1]
			assert(root.WorldPivotData == rb.CFrame.identity, id .. " pivot")
			local parts = geometry.parts(root)
			local lo, hi = geometry.bounds(parts, rb.CFrame.identity)
			assert(math.abs((hi.Z - lo.Z) - hulls.Shapes[id].Size[3]) < 0.001, id .. " length")
			assert(#parts == root:GetAttribute("EquipmentPartCount"), id .. " parts")
			assert(
				triangles[id].Count <= settings.MaxTriangles[if entry.Group == "Ship" then "Ship" else "Vehicle"],
				id
			)
			local names = {}
			for _, part in parts do
				assert(part:IsA("MeshPart") and part.MeshContent.Uri and part.TextureContent.Uri, id .. " content")
				assert(not part.CanCollide and not part.CanQuery and not part.CanTouch, id .. " collision")
				names[part:GetAttribute(rigSettings.PartAttribute)] = part.Name
			end
			if settings.Turrets[id] then
				local group = assert(rigs[id] and rigs[id].Groups[1], id .. " rig")
				assert(
					names[group.Turret[1]] == "Turret_1" and names[group.Barrel[1]] == "Barrel_1",
					id .. " rig parts"
				)
			end
		end
		t.expect(count).toBe(20)
	end)
end
