--!nonstrict
return function(t)
	local World = require("../../support/ServiceWorld")
	local math3d = require("../../support/MapWorld")
	t.test(
		"외형 차체는 근사 상자만 충돌·피격에 사용하고 민간 차량은 기존 창문을 유지한다",
		function()
			local world = World.new({ services = {} })
			local helper = world.load("Server/Vehicle/CollisionBody")
			local model = world.newInstance("Model", "Equipment")
			local body = world.newInstance("Part", "Body")
			body.CFrame = math3d.CFrame.new()
			body.Parent = model
			model.PrimaryPart = body
			model:SetAttribute(t.load("shared/Names").Attr.EquipmentAppearance, "Eq_Helicopter_05")
			model:SetAttribute("EquipmentVisualLength", 30)
			helper.apply(model)
			t.expect(body.CanCollide).toBe(false)
			t.expect(body.CanQuery).toBe(false)
			local count = 0
			for _, p in model:GetChildren() do
				if p.Name:match("^CollisionBox") then
					t.expect(p.CanCollide).toBe(true)
					t.expect(p.CanQuery).toBe(true)
					t.expect(p.Transparency).toBe(1)
					count += 1
				end
			end
			t.expect(count > 0 and count <= world.Config.EquipmentCollision.MaxBoxes).toBe(true)
			local civilian = world.newInstance("Model", "Civilian")
			local civilBody = world.newInstance("Part", "Body")
			civilBody.Parent = civilian
			civilian.PrimaryPart = civilBody
			civilBody.CanCollide = true
			helper.apply(civilian)
			t.expect(civilBody.CanCollide).toBe(true)
			t.expect(helper.windowOffset(civilian, { 0, 2, -4 }, { 2, 2, 0.1 })).toEqual({ 0, 2, -4 })
		end
	)
end
