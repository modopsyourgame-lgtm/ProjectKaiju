--!nonstrict
local World = require("../../support/ClientWorld")
return function(t)
	t.test("양손 IK는 현재 총에만 붙고 교체·사망에서 연결 부품을 정리한다", function()
		local w = World.new({ controllers = { "WeaponPoseController" } })
		w.boot()
		local c = w.addLocalCharacter({ rig = "R15" })
		local h = c:FindFirstChildOfClass("Humanoid")
		local function count()
			local n = 0
			for _, v in c:GetDescendants() do
				if v:IsA("IKControl") then
					n += 1
				end
			end
			return n
		end
		local model = w.newInstance("Model", w.loadShared("Names").Child.HeldWeapon)
		model.Name = w.loadShared("Names").Child.HeldWeapon
		model:SetAttribute("WeaponPoseClass", "Rifle")
		model:SetAttribute("EquipmentVisualLength", 3)
		model.Parent = c
		w.renderStep(0.1)
		t.expect(count()).toBe(2)
		local left = c.UpperTorso:FindFirstChild("WeaponGripLeft")
		local right = c.UpperTorso:FindFirstChild("WeaponGripRight")
		t.expect(left.Position.Z < right.Position.Z).toBe(true)
		model:Destroy()
		w.renderStep(0.1)
		t.expect(count()).toBe(0)
		t.expect(c.UpperTorso:FindFirstChild("WeaponGripLeft")).toBeNil()
		local nextHeld = w.newInstance("Model")
		nextHeld.Name = w.loadShared("Names").Child.HeldWeapon
		nextHeld:SetAttribute("WeaponPoseClass", "Pistol")
		nextHeld.Parent = c
		w.renderStep(0.1)
		t.expect(count()).toBe(2)
		h.Health = 0
		w.renderStep(0.1)
		t.expect(count()).toBe(0)
		t.expect(w.errors).toEqual({})
	end)
end
