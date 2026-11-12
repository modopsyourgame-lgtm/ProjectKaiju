--!nonstrict
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	t.test("이름표는 기본 숨김이며 내 토글과 스트리밍을 따라간다", function()
		local world = ClientWorld.new({ monster = true, touchOnly = true })
		local tag = world.loadShared("Names").Tag.PlaceholderNameplate
		local function newLabel(tagged)
			local label = world.newInstance("BillboardGui")
			label.Enabled = false
			label.Parent = world.workspace
			if tagged then
				world.CollectionService:AddTag(label, tag)
			end
			world.flush()
			return label
		end
		local existing, unrelated = newLabel(true), newLabel(false)
		local toggle = world.loadClient("DevTools/Ui/Nameplates").new()
		t.expect(existing.Enabled).toBe(false)
		toggle(true)
		t.expect(existing.Enabled).toBe(true)
		t.expect(unrelated.Enabled).toBe(false)
		local streamed = newLabel(true)
		t.expect(streamed.Enabled).toBe(true)
		toggle(false)
		t.expect(existing.Enabled).toBe(false)
		t.expect(streamed.Enabled).toBe(false)
	end)
end
