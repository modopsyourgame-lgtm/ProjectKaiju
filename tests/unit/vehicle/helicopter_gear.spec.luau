--!nonstrict
return function(t)
	local World = require("../../support/ServiceWorld")
	local math3d = require("../../support/MapWorld")
	local V, C = math3d.Vector3, math3d.CFrame
	t.test(
		"헬기·전투기 운전자는 착륙장치를 바꾸고 승객·비탑승자·지상 차량은 거부된다",
		function()
			local world = World.new({
				services = { "FactionService", "RelationService", "VehicleService" },
				vehicle = true,
				config = {
					Debug = function(c)
						c.Vehicle.SkipDefaultVehicles = true
					end,
				},
			})
			t.expect(world.init()).toBeNil()
			world.start()
			local service = world.Services.VehicleService
			local vehicle = service.summonForTest("Mil_Heli_T1", C.new(0, 20, 0))
			local a, b = world.addPlayer("A"), world.addPlayer("B")
			for _, p in { a, b } do
				world.addHuman(p, { faction = "Military", position = V.new(0, 20, 0) })
			end
			t.expect(service.toggleGear(a)).toBe(false)
			t.expect(service.boardSeat(a, vehicle, "SeatDriver")).toBe(true)
			t.expect(service.boardSeat(b, vehicle, "SeatP1")).toBe(true)
			t.expect(service.toggleGear(b)).toBe(false)
			t.expect(service.toggleGear(a)).toBe(true)
			t.expect(vehicle:GetAttribute("LandingGearDown")).toBe(false)
			t.expect(service.toggleGear(a)).toBe(true)
			t.expect(vehicle:GetAttribute("LandingGearDown")).toBe(true)
			service.eject(a)
			world.advance(3)
			local tank = service.summonForTest("Mil_Tank_T1", C.new(0, 20, 0))
			world.moveCharacter(a.Character, V.new(0, 20, 0))
			t.expect(service.boardSeat(a, tank, "SeatDriver")).toBe(true)
			t.expect(service.toggleGear(a)).toBe(false)
			service.eject(a)
			world.advance(3)
			local jet = service.summonForTest("Eq_Fighter_17", C.new(0, 20, 0))
			world.moveCharacter(a.Character, V.new(0, 20, 0))
			t.expect(service.boardSeat(a, jet, "SeatDriver")).toBe(true)
			t.expect(service.toggleGear(a)).toBe(true)
			t.expect(jet:GetAttribute("LandingGearDown")).toBe(false)
			service.eject(a)
			world.advance(3)
			local bomber = service.summonForTest("Mil_Bomber_T1", C.new(0, 20, 0))
			world.moveCharacter(a.Character, V.new(0, 20, 0))
			t.expect(service.boardSeat(a, bomber, "SeatDriver")).toBe(true)
			t.expect(service.toggleGear(a)).toBe(true)
			t.expect(bomber:GetAttribute("LandingGearDown")).toBe(false)
		end
	)
end
