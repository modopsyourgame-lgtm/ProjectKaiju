--!nonstrict
return function(t)
	local World = require("../../support/ClientWorld")
	t.test(
		"이전/다음은 공유 락온만 순환하며 로켓 포드의 직접 사격 규칙은 유지한다",
		function()
			local world = World.new({
				controllers = {},
				overrides = function(w)
					return { Config = w.config }
				end,
			})
			local names = world.loadShared("Names")
			world.player:SetAttribute(names.Attr.Faction, names.Faction.Military)
			local target = world.loadClient("Controllers/TargetingController")
			local contacts = {
				{ Id = 10, Name = "B", Locked = true },
				{ Id = 2, Name = "A", Locked = true },
				{ Id = 5, Name = "Unlocked", Locked = false },
			}
			target.Start({
				Controllers = {
					VehicleWeaponController = {
						getActiveWeaponId = function()
							return names.VehicleWeapon.RocketPod
						end,
					},
					RadarController = {
						getContacts = function()
							return contacts
						end,
					},
				},
			})
			world.step(0.1)
			target.cycleTarget(1)
			t.expect(target.selectedTarget()).toBe(2)
			target.cycleTarget(1)
			t.expect(target.selectedTarget()).toBe(10)
			target.cycleTarget(1)
			t.expect(target.selectedTarget()).toBe(2)
			target.cycleTarget(-1)
			t.expect(target.selectedTarget()).toBe(10)
			t.expect(target.getShot(names.VehicleWeapon.RocketPod)).toBe("Direct")
			contacts = {}
			target.cycleTarget(-1)
			t.expect(target.selectedTarget()).toBeNil()
			t.expect(world.errors[1]).toBeNil()
		end
	)
end
