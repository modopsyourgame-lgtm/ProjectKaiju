--!nonstrict
return function(t)
	local World = require("../../support/ClientWorld")
	t.test(
		"포탑 좌우와 포신 상하를 분리하고 차체·파트 수·판정 설정은 유지한다",
		function()
			local world = World.new({
				controllers = {},
				overrides = function(w)
					return { Config = w.config }
				end,
			})
			local rigModule = world.loadShared("Util/EquipmentRig")
			local model, anchor, hull, turret, barrel = world.runSource([[
			local model=Instance.new("Model")
			local anchor=Instance.new("Part");anchor.CFrame=CFrame.new(100,20,50);anchor.Parent=model
			local function part(id,point)
				local p=Instance.new("Part");p:SetAttribute("EquipmentPartId",id);p.CFrame=anchor.CFrame*CFrame.new(point);p.CanCollide=false;p.CanQuery=false;p.Parent=model
				local weld=Instance.new("WeldConstraint");weld.Part0=anchor;weld.Part1=p;weld.Parent=p
				return p
			end
			return model,anchor,part("p001",Vector3.new(0,0,0)),part("p002",Vector3.new(0,.1,0)),part("p003",Vector3.new(0,.1,-.4))
		]])
			local def = {
				Groups = {
					{
						Turret = { "p002" },
						Barrel = { "p003" },
						YawPivot = { 0, 0.1, 0 },
						PitchPivot = {
							0,
							0.1,
							-0.2,
						},
					},
				},
			}
			local rig = rigModule.attach(model, anchor, "Eq_Tank_04", 1, 0, def)
			t.expect(rig ~= nil).toBe(true)
			local yawMotor = turret:FindFirstChild("EquipmentTurretMotor")
			local pitchMotor = barrel:FindFirstChild("EquipmentTurretMotor")
			t.expect(hull:FindFirstChild("EquipmentTurretMotor")).toBeNil()
			local function frame(m)
				return anchor.CFrame * m.C0 * m.C1:Inverse()
			end
			rig:Apply(45, 0)
			local flatYaw, flatPitch = frame(yawMotor), frame(pitchMotor)
			rig:Apply(45, 30)
			t.expect((frame(yawMotor).Position - flatYaw.Position).Magnitude).toBeNear(0, 1e-6)
			t.expect(frame(pitchMotor).Position.Y > flatPitch.Position.Y).toBe(true)
			t.expect(barrel.CanQuery).toBe(false)
			t.expect(barrel.CanCollide).toBe(false)
			rig:Destroy(true)
			t.expect(turret:FindFirstChild("EquipmentTurretMotor")).toBeNil()
			t.expect(turret:FindFirstChildOfClass("WeldConstraint") ~= nil).toBe(true)
			t.expect(world.errors[1]).toBeNil()
		end
	)
end
