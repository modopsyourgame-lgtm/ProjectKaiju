--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local rbx = require("@lune/roblox")

return function(t)
	t.test("Rojo 빌드는 보관 외형의 모든 직렬화 속성과 메시 데이터를 보존한다", function()
		fs.writeDir("build")
		local result = process.exec("rojo", { "build", "default.project.json", "-o", "build/AssetRoundTrip.rbxl" })
		assert(result.ok, result.stderr)
		local place = rbx.deserializePlace(fs.readFile("build/AssetRoundTrip.rbxl"))
		local root = place:GetService("ReplicatedStorage").EquipmentVisuals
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
