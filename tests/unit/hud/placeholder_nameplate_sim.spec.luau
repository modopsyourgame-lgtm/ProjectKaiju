--!nonstrict
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	t.test("모바일은 태그 있는 이름표만 줄이고 스트리밍과 입력 전환을 처리한다", function()
		local world = ClientWorld.new({ monster = true, touchOnly = true })
		local input = world.newInstance("Folder")
		world.uis.GetPropertyChangedSignal = function(_, property)
			return input:GetPropertyChangedSignal(property)
		end
		local tag = world.loadShared("Names").Tag.PlaceholderNameplate
		local originalSize = world.runSource("return UDim2.fromOffset(220, 48)")
		local function newLabel(tagged, distance)
			local label = world.newInstance("BillboardGui")
			label.Size = originalSize
			label.MaxDistance = distance
			label.AlwaysOnTop = true
			if tagged then
				world.CollectionService:AddTag(label, tag)
			end
			label.Parent = world.workspace
			world.flush()
			return label
		end

		local existing = newLabel(true, 400)
		local unrelated = newLabel(false, 400)
		world.loadClient("Controllers/PlaceholderNameplateController").Start({ Config = world.config })
		local mobile = world.config.Platform.Mobile
		t.expect(existing.Size.XOffset).toBe(mobile.NameplateSize[1])
		t.expect(existing.Size.YOffset).toBe(mobile.NameplateSize[2])
		t.expect(existing.MaxDistance).toBe(mobile.NameplateMaxDistance)
		t.expect(existing.AlwaysOnTop).toBe(false)
		t.expect(unrelated.Size).toBe(originalSize)

		local streamed = newLabel(true, 30)
		t.expect(streamed.Size.XOffset).toBe(mobile.NameplateSize[1])
		t.expect(streamed.MaxDistance).toBe(30)
		world.uis.KeyboardEnabled = true
		world.uis.MouseEnabled = true
		input.MouseEnabled = true
		world.flush()
		t.expect(existing.Size).toBe(originalSize)
		t.expect(existing.MaxDistance).toBe(400)
		t.expect(existing.AlwaysOnTop).toBe(true)
		t.expect(streamed.Size).toBe(originalSize)
	end)
end
