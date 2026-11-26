--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local rbx = require("@lune/roblox")
local Geometry = require("../../../tools/equipment/lib/Geometry")

return function(t)
	t.test("Rojo 빌드는 보관 외형의 모든 직렬화 속성과 메시 데이터를 보존한다", function()
		fs.writeDir("build")
		local result = process.exec("rojo", { "build", "default.project.json", "-o", "build/AssetRoundTrip.rbxl" })
		assert(result.ok, result.stderr)
		local place = rbx.deserializePlace(fs.readFile("build/AssetRoundTrip.rbxl"))
		local root = place:GetService("ReplicatedStorage").EquipmentVisuals
		local expectedBounds = t.load("shared/Config/EquipmentCollisionModels")
		-- 이 두 함선의 주요 메시에는 선체를 정렬하는 자체 회전이 있다. 모델의 기준축을 명시해
		-- 폭·길이 계산이 부품의 축이 아닌 보정용 축을 따르게 한다.
		for _, id in { "Eq_Ship_05", "Eq_Ship_15" } do
			local model = root.Ship[id]
			local pivot = model.WorldPivotData
			assert(pivot == rbx.CFrame.identity, id .. ": 보정용 기준축이 빌드에 없음")
			local low, high = Geometry.bounds(Geometry.parts(model), pivot:Inverse())
			local size = high - low
			local expected = expectedBounds[id].SourceSize
			t.expect(size.X).toBeNear(expected[1], 1e-3)
			t.expect(size.Y).toBeNear(expected[2], 1e-3)
			t.expect(size.Z).toBeNear(expected[3], 1e-3)
		end
		local count = 0
		for _, entry in t.load("shared/Data/EquipmentRoster") do
			local path = "assets/equipment/" .. entry.Group .. "/" .. entry.Id .. ".rbxm"
			if fs.isFile(path) then
				local source = rbx.deserializeModel(fs.readFile(path))
				local built = root[entry.Group][entry.Id]
				assert(source[1].Name == built.Name, entry.Id)
				for key, value in source[1]:GetAttributes() do
					assert(built:GetAttribute(key) == value, entry.Id .. ": " .. key)
				end
				local hasPivot, pivot = pcall(function()
					return source[1].WorldPivotData
				end)
				if hasPivot and pivot then
					assert(built.WorldPivotData == pivot, entry.Id .. ": pivot")
				end
				-- Rojo may materialize default properties on the top-level Model. Compare the complete part trees.
				assert(
					rbx.serializeModel(source[1]:GetChildren(), true) == rbx.serializeModel(built:GetChildren(), true),
					entry.Id
				)
				count += 1
			end
		end
		t.expect(count > 0).toBe(true)
		fs.removeFile("build/AssetRoundTrip.rbxl")
	end)
end
