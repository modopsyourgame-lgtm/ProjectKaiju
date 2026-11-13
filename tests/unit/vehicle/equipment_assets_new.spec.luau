--!nonstrict
local fs = require("@lune/fs")
local r = require("@lune/roblox")
local serde = require("@lune/serde")
return function(t)
	t.test("새 외형은 성능 상한과 시각 전용 설정을 지키며 스크립트·표식이 없다", function()
		local manifest = serde.decode("json", fs.readFile("assets/equipment-analysis/alternatives.json"))
		local cfg = t.load("shared/Config/Equipment")
		for id, info in manifest do
			local group = id:match("Eq_(%w+)_")
			local model = r.deserializeModel(fs.readFile("assets/equipment/" .. group .. "/" .. id .. ".rbxm"))[1]
			local count = 0
			for _, p in model:GetDescendants() do
				assert(not p:IsA("LuaSourceContainer") and not p:IsA("Seat") and not p:IsA("VehicleSeat"), id)
				assert(
					not p:IsA("Decal")
						and not p:IsA("Texture")
						and not p:IsA("SurfaceGui")
						and not p:IsA("SurfaceAppearance"),
					id
				)
				if p:IsA("BasePart") then
					count += 1
					assert(not p.Anchored and not p.CanCollide and not p.CanQuery and not p.CanTouch and p.Massless, id)
					if p:IsA("MeshPart") then
						t.expect(p.RenderFidelity.Name).toBe("Automatic")
					end
				end
			end
			t.expect(count).toBe(info.Parts)
			assert(count <= (cfg.MaxParts[group] or cfg.MaxParts.Vehicle), id .. " part cap")
			assert(
				info.TriangleUpperBound <= (cfg.MaxTriangles[group] or cfg.MaxTriangles.Vehicle),
				id .. " triangle cap"
			)
		end
	end)
	t.test("차량 외형 전체는 최대 8개 판정 상자를 갖는다", function()
		local models = t.load("shared/Data/EquipmentModels")
		local collision = t.load("shared/Config/EquipmentCollisionModels")
		local cfg = t.load("shared/Config/EquipmentCollision")
		for _, entry in t.load("shared/Data/EquipmentRoster") do
			if models[entry.Id] and entry.Group ~= "Rifle" then
				local shape = assert(collision[entry.Id], entry.Id)
				assert(#shape.Boxes > 0 and #shape.Boxes <= cfg.MaxBoxes, entry.Id)
			end
		end
	end)
	t.test("옆으로 누운 M113은 원본 메시의 위쪽 축과 다시 일치한다", function()
		local src = serde.decode(
			"json",
			serde.decompress("gzip", fs.readFile("assets/equipment-analysis/source-frames.json.gz"))
		).Eq_Apc_04
		local m = r.deserializeModel(fs.readFile("assets/equipment/Apc/Eq_Apc_04.rbxm"))[1]
		local checked = 0
		for _, p in m:GetDescendants() do
			if p:IsA("MeshPart") then
				local ok, id = pcall(function()
					return p.MeshId
				end)
				if not ok then
					id = tostring(p.MeshContent):match("Uri=([^%)]+)")
				end
				for _, raw in src do
					if raw.Mesh == id then
						local up = (p.CFrame.Rotation * r.CFrame.new(table.unpack(raw.Frame)).Rotation:Inverse()).UpVector
						assert(up.Y > 0.999, "M113 source up")
						checked += 1
						break
					end
				end
			end
		end
		t.expect(checked).toBe(4)
	end)
	t.test("외형 경계를 파트 크기와 다르게 만드는 FileMesh는 보관하지 않는다", function()
		for _, entry in t.load("shared/Data/EquipmentRoster") do
			local path = "assets/equipment/" .. entry.Group .. "/" .. entry.Id .. ".rbxm"
			if fs.isFile(path) then
				local model = r.deserializeModel(fs.readFile(path))[1]
				for _, p in model:GetDescendants() do
					assert(
						not p:IsA("SpecialMesh") or p.MeshType ~= r.Enum.MeshType.FileMesh,
						entry.Id .. " unmeasured FileMesh"
					)
				end
			end
		end
	end)
end
