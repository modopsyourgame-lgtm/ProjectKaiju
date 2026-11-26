--!nonstrict
-- Studio에서 업로드한 외형이 Blender 절단 목록과 일치하는지 확인한다.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

return function(t)
	local pieces = t.load("shared/Data/KaijuPieces")
	local designs = t.load("shared/Data/KaijuDesign")
	local expect = t.expect
	local assets = {}
	for _, design in designs do
		assets[design.Texture or design.Asset] = design
	end

	for id, definition in pieces do
		t.test(id .. " 업로드 조각·텍스처·안전 설정이 절단 결과와 일치한다", function()
			local design = assets[id]
			expect(design ~= nil).toBe(true)
			local model = roblox.deserializeModel(fs.readFile("models/" .. id .. ".rbxm"))[1]
			local expected, found = {}, {}
			for _, name in definition.Pieces do
				if design.Ability == "Emp" then
					local renamed = { Body = "Ring_1", Unassigned_4 = "Body" }
					name = renamed[name] or (if name:match("^Wing_") then "Unassigned_" .. name else name)
				end
				expected[name] = true
			end
			local count = 0
			for _, part in model:GetDescendants() do
				expect(part:IsA("LuaSourceContainer")).toBe(false)
				if part:IsA("BasePart") then
					expect(part.ClassName).toBe("MeshPart")
					expect(expected[part.Name]).toBe(true)
					expect(found[part.Name]).toBeNil()
					found[part.Name] = true
					expect(part.MeshContent.Uri:match("^rbxassetid://%d+$") ~= nil).toBe(true)
					local surface = part:FindFirstChildOfClass("SurfaceAppearance")
					local color = if surface then surface.ColorMapContent.Uri else part.TextureContent.Uri
					expect(color ~= nil and color:match("^rbxassetid://%d+$") ~= nil).toBe(true)
					expect(part.CanCollide or part.CanTouch or part.CanQuery or part.Anchored).toBe(false)
					expect(part.Massless).toBe(true)
					expect(part.RenderFidelity.Name).toBe("Automatic")
					count += 1
				end
			end
			expect(count).toBe(#definition.Pieces)
			for name in expected do
				expect(found[name]).toBe(true)
			end
			expect(model.PrimaryPart.Name).toBe("Body")
			if design.Texture then
				expect(model:GetAttribute("KaijuVariantGeometry")).toBe(true)
			end
		end)
	end
end
