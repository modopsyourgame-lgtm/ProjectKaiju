--!nonstrict
return function(t)
	local World = require("../../support/ClientWorld")
	t.test("확인된 발사관만 전개하고 차체·판정·파트 수는 그대로 유지한다", function()
		local w = World.new({
			controllers = {},
			overrides = function(world)
				return { Config = world.config }
			end,
		})
		local deployment = w.loadShared("Util/EquipmentDeployment")
		local skin, anchor, hull, launcher = w.runSource([[
			local skin=Instance.new("Model")
			local anchor=Instance.new("Part");anchor.CFrame=CFrame.new(100,20,50);anchor.Parent=skin
			local function part(id,point)
				local p=Instance.new("Part");p.Size=Vector3.new(2,2,8);p:SetAttribute("EquipmentPartId",id)
				p.CFrame=anchor.CFrame*CFrame.new(point);p.CanCollide=false;p.CanQuery=false;p.Parent=skin
				local weld=Instance.new("WeldConstraint");weld.Part0=anchor;weld.Part1=p;weld.Parent=p
				return p
			end
			return skin,anchor,part("p001",Vector3.zero),part("p006",Vector3.new(0,3,0))
		]])
		local original = launcher.CFrame
		t.expect(deployment.attach(skin, anchor, "Eq_Launcher_06")).toBeNil()
		local rig = deployment.attach(skin, anchor, "Eq_Launcher_10")
		local motor = launcher:FindFirstChild("LauncherDeployment")
		t.expect(hull:FindFirstChildOfClass("WeldConstraint") ~= nil).toBe(true)
		t.expect(hull:FindFirstChild("LauncherDeployment")).toBeNil()
		local function frame()
			return anchor.CFrame * motor.C0 * motor.C1:Inverse()
		end
		rig:Apply(1)
		t.expect(frame().Position.Y > original.Position.Y).toBe(true)
		t.expect(frame().LookVector.Y).toBeNear(1, 1e-6)
		rig:Apply(0)
		t.expect((frame().Position - original.Position).Magnitude).toBeNear(0, 1e-6)
		t.expect(launcher.CanCollide).toBe(false)
		t.expect(launcher.CanQuery).toBe(false)
		rig:Destroy()
		t.expect(launcher:FindFirstChild("LauncherDeployment")).toBeNil()
		t.expect(#skin:GetChildren()).toBe(3)
	end)
end
