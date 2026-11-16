--!nonstrict
return function(t)
	local World = require("../../support/ClientWorld")
	local V = require("../../support/MapWorld").Vector3
	t.test(
		"헬기 Space는 발사 시작/종료를 전달하고 Shift·방향키는 조종하며 하차하면 바인딩이 풀린다",
		function()
			local world = World.new({ controllers = { "AircraftDriveController" }, aircraft = true })
			world.boot()
			local firing = {}
			world.controllers.VehicleWeaponController = {
				setFiring = function(value)
					table.insert(firing, value)
				end,
			}
			world.addLocalHuman({ faction = "Military", position = V.new(0, 100, 0) })
			local _, seats = world.addVehicleModel("Mil_Heli_T1", { position = V.new(0, 100, 0) })
			world.seatLocal(seats.SeatDriver)
			t.expect(world.pressSunk("Space")).toBe(true)
			t.expect(world.pressSunk("Space", { state = "End" })).toBe(true)
			t.expect(firing).toEqual({ true, false })
			world.runSource("game:GetService('GuiService').MenuIsOpen = true")
			world.pressSunk("Space")
			t.expect(firing[#firing]).toBe(false)
			world.runSource("game:GetService('GuiService').MenuIsOpen = false")
			world.keyDown("LeftShift")
			world.keyDown("Up")
			world.step(0.1)
			local velocity = world.liveInstances("LinearVelocity")[1].VectorVelocity
			t.expect(velocity.Y > 0 and velocity.Z < 0).toBe(true)
			world.unseatLocal()
			t.expect(world.pressSunk("Space")).toBe(false)
			t.expect(firing[#firing]).toBe(false)
			t.expect(world.errors[1]).toBeNil()
		end
	)
end
