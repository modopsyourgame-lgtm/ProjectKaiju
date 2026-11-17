--!nonstrict
-- D-371 서버(Vehicle/VehicleBody.setupSeats): 항공기 운전석 VehicleSeat 는 MaxSpeed·Torque·TurnSpeed = 0 으로 만들어 좌석 기본 입력(Throttle/Steer)이 바퀴·모터를 아무것도
-- 구동하지 못하게 한다(항공기는 클라이언트 항공 제약으로만 움직인다). 지상 차량 운전석은 그대로 둔다. 진짜 VehicleService 를 ServiceWorld 가짜 세계에서 실행한다.
return function(t)
	local World = require("../../support/ServiceWorld")
	local C = require("../../support/MapWorld").CFrame

	local function newWorld()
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
		return world, world.Services.VehicleService
	end

	t.test(
		"항공기(전투기·헬기·폭격기·초계기·장비 폭격기) 운전석은 구동이 꺼지고 HUD 도 꺼진다",
		function()
			local _, service = newWorld()
			for index, id in { "Mil_Fighter_T1", "Mil_Heli_T1", "Mil_Bomber_T1", "Mil_PatrolPlane_T1", "Eq_Bomber_15" } do
				local vehicle = service.summonForTest(id, C.new(index * 300, 60, 0))
				t.expect(vehicle).never.toBeNil()
				local seat = vehicle:FindFirstChild("SeatDriver")
				t.expect(seat:IsA("VehicleSeat")).toBe(true)
				t.expect(seat:GetAttribute("VehicleSeatRole")).toBe("Driver")
				t.expect(seat.MaxSpeed).toBe(0)
				t.expect(seat.Torque).toBe(0)
				t.expect(seat.TurnSpeed).toBe(0)
				t.expect(seat.HeadsUpDisplay).toBe(false)
			end
		end
	)

	t.test("지상 차량 운전석은 구동 값을 건드리지 않는다(HUD 만 끈다)", function()
		local _, service = newWorld()
		local tank = service.summonForTest("Mil_Tank_T1", C.new(0, 20, 0))
		local seat = tank:FindFirstChild("SeatDriver")
		t.expect(seat:GetAttribute("VehicleSeatRole")).toBe("Driver")
		t.expect(seat.MaxSpeed).toBeNil()
		t.expect(seat.Torque).toBeNil()
		t.expect(seat.TurnSpeed).toBeNil()
		t.expect(seat.HeadsUpDisplay).toBe(false)
	end)
end
