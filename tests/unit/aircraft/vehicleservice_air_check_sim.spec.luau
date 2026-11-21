--!nonstrict
-- VehicleService 서버 항공 점검(Heartbeat 누적기, Config.Aircraft.Check.CheckInterval) 시뮬레이션 스펙(실제 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6c.md §3.6 항공 점검 틱, D-162·D-163.
-- 사양 문장: "서버 권한 ... 클라이언트 요청은 전부 서버에서 검증한다." 항공기 조종은 클라이언트 물리(네트워크 소유권)라서 서버의 방어는 3차원 점검(AircraftCheck)과 충돌 추정(AircraftCrash)뿐이다 →
--   정상 비행·급강하·자유낙하는 건드리지 않고, 3차원 속도 한도를 연속 ViolationTicks 번 넘기거나 고도 상·하한·맵 경계를 넘으면 6a 강제 정지(마지막 정상 위치로 되돌림·속도 0·운전자 내림·운전석 잠금·카운터·로그)를 재사용한다.
-- 순수 점검 규칙(예산·경계·낙하 예외)은 aircraftcheck.spec. 여기서는 "연결부가 서버가 본 위치·속도로 규칙을 어떻게 부르고 결과를 적용하는가"를 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local START = Vector3.new(0, 120, 0)
	local GROUND_Y = 20 -- Config.Map.GroundY(가짜 MapService 계획과 같다)
	local HALF = 7500 -- Config.Map.Size / 2(아래 시험이 실제 설정과 같은지 확인한다. D-382: 맵 15000)

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
			aircraft = true,
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Aircraft
		return world
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function forced(world)
		return world.Vehicle.getCounters().Forced
	end

	local function exitLog(world)
		local log = {}
		world.Vehicle.Exited:Connect(function(...)
			table.insert(log, { ... })
		end)
		return log
	end

	-- 한 점검 틱 직전에 위치(와 속도)를 정한다
	local function tick(world, jet, position, velocity)
		world.moveVehicle(jet.Vehicle, position)
		world.setVelocity(jet.Vehicle, velocity or Vector3.zero)
		world.stepAircraft()
	end

	t.describe("정상 비행은 건드리지 않는다", function()
		t.test(
			"한도 안의 속도로 오래 날아도 운전자는 그대로 앉아 있고 점검만 쌓인다(충돌 오탐도 없다)",
			function()
				local world = newWorld()
				local jet = world.addAircraft({ Position = START })
				local before = jet.vehicleHealth()
				world.flyAircraft(jet.Vehicle, Vector3.new(0, 0, -150), 10)
				expect(world.seatOf(jet.Player)).never.toBeNil()
				local counters = world.Vehicle.getCounters()
				expect(counters.AirChecks).toBe(40)
				expect(counters.Checks).toBe(0)
				expect(counters.Crashes).toBe(0)
				expect(next(counters.Forced)).toBeNil()
				expect(jet.vehicleHealth()).toBe(before)
				expect(world.networkOwnerOf(jet.Vehicle.PrimaryPart)).toBe(jet.Player)
			end
		)

		t.test(
			"낙하는 오탐이 아니다: 급강하(최고 속도 안)·자유낙하(FallSpeed 안)로 높이가 크게 줄어도 위반이 아니다",
			function()
				local world = newWorld()
				local jet = world.addAircraft({ Position = Vector3.new(0, 600, 0) })
				world.flyAircraft(jet.Vehicle, Vector3.new(0, -150, -150), 1.5) -- 3차원 속력 212 < 최고 속도 220
				world.flyAircraft(jet.Vehicle, Vector3.new(0, -200, -80), 1.5) -- 거의 수직으로 200 studs/초(< FallSpeed 260)
				expect(jet.Vehicle.PrimaryPart.Position.Y).toBeLessThan(GROUND_Y + 100)
				expect(world.seatOf(jet.Player)).never.toBeNil()
				expect(next(forced(world))).toBeNil()
				expect(world.Vehicle.getCounters().Crashes).toBe(0)
			end
		)

		t.test(
			"SpeedScale(속도 개조)가 점검 한도에 반영된다: 배율 2 면 한도 밖이던 속도가 정상이다",
			function()
				local fast = Vector3.new(0, 0, -450) -- 한도 = 220 × 1.5 = 330 보다 빠르고 배율 2 의 한도 660 보다 느리다
				local world = newWorld()
				local jet = world.addAircraft({ Position = START })
				world.flyAircraft(jet.Vehicle, fast, 6)
				expect(world.seatOf(jet.Player)).toBeNil() -- 배율 1: 연속 위반 → 강제 정지
				expect(forced(world).Speed).toBe(1)

				local scaled = newWorld()
				local jet2 = scaled.addAircraft({ Position = START })
				scaled.Vehicle.setSpeedScale(jet2.Vehicle, 2)
				scaled.flyAircraft(jet2.Vehicle, fast, 6)
				expect(scaled.seatOf(jet2.Player)).never.toBeNil()
				expect(next(forced(scaled))).toBeNil()
			end
		)

		t.test("운전자가 없는 기체(빈 기체·승객만 탄 헬기)는 점검하지 않는다", function()
			local world = newWorld()
			local empty = world.addAircraft({ Driver = false, Position = START })
			world.moveVehicle(empty.Model, Vector3.new(9000, 120, 0))
			world.stepAircraft()
			local heli = world.addAircraft({ VehicleId = "Mil_Heli_T1", Driver = false, Position = START })
			local rider = world.addTarget({ Kind = "Seated", Vehicle = heli, Seat = "SeatP1", Faction = "Military" })
			expect(rider.Seated).toBe(true)
			world.moveVehicle(heli.Model, Vector3.new(0, 9000, 0))
			world.stepAircraft()
			expect(world.Vehicle.getCounters().AirChecks).toBe(0)
			expect(world.seatOf(rider.Player)).never.toBeNil()
		end)

		t.test("지상 차량은 항공 점검(AirChecks)을 타지 않는다", function()
			local world = newWorld()
			local tank = world.addDrivenVehicle({ VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, 22, 0) })
			world.stepAircraft(1)
			expect(world.Vehicle.getCounters().AirChecks).toBe(0)
			expect(tank.Seated).toBe(true)
		end)
	end)

	t.describe("3차원 속도 위반 → 강제 정지", function()
		t.test(
			"연속 ViolationTicks 번 한도를 넘으면 마지막 정상 위치로 되돌리고 속도 0, 운전자를 내리고 운전석을 잠근다",
			function()
				local world = newWorld()
				local jet = world.addAircraft({ Position = START })
				local exits = exitLog(world)
				local ticks = world.cfg.Check.ViolationTicks
				local far = START + Vector3.new(0, 0, -3000) -- 한도 × StallAllowanceSeconds(660)보다 훨씬 멀다
				world.moveVehicle(jet.Vehicle, far)
				world.setVelocity(jet.Vehicle, Vector3.new(0, 0, -300))
				for _ = 1, ticks - 1 do
					world.stepAircraft()
					expect(world.seatOf(jet.Player)).never.toBeNil() -- 아직 연속 횟수 미달
				end
				expect(next(forced(world))).toBeNil()
				world.stepAircraft()
				expect(world.seatOf(jet.Player)).toBeNil()
				expect(forced(world).Speed).toBe(1)
				near(jet.Vehicle:GetPivot().Position, START.X, START.Y, START.Z)
				near(jet.Vehicle.PrimaryPart.AssemblyLinearVelocity, 0, 0, 0)
				expect(jet.Vehicle:GetAttribute("VehicleDriver")).toBeNil()
				expect(world.networkOwnerOf(jet.Vehicle.PrimaryPart)).toBeNil()
				expect(#exits).toBe(1)
				expect(exits[1][1]).toBe(jet.Player)
				expect(exits[1][3]).toBe("Driver")
				expect(exits[1][4]).toBe("Check")
				expect(world.Vehicle.getCounters().AirChecks).toBe(ticks)
			end
		)

		t.test(
			"잠금 시간(ForcedLockSeconds) 동안은 운전석에 다시 앉지 못하고 그 뒤엔 앉는다",
			function()
				local world = newWorld()
				local jet = world.addAircraft({ Position = START })
				local seat = jet.Vehicle:FindFirstChild("SeatDriver")
				world.moveVehicle(jet.Vehicle, START + Vector3.new(0, 0, -3000))
				for _ = 1, world.cfg.Check.ViolationTicks do
					world.stepAircraft()
				end
				expect(world.seatOf(jet.Player)).toBeNil()
				world.triggerSeat(jet.Player, seat)
				expect(world.seatOf(jet.Player)).toBeNil()
				expect(world.Vehicle.getCounters().BoardRejected.Locked).toBe(1)
				world.advance(world.cfg.Check.ForcedLockSeconds + 1)
				world.moveCharacter(jet.Model, seat.Position + Vector3.new(0, 3, 0))
				world.triggerSeat(jet.Player, seat)
				expect(world.seatOf(jet.Player)).never.toBeNil()
			end
		)

		t.test(
			"강제 정지 뒤 다시 앉으면 점검·충돌 표본이 새로 시작한다(정지 직전 속도 때문에 거짓 충돌이 나지 않는다)",
			function()
				local world = newWorld()
				local jet = world.addAircraft({ Position = START })
				local seat = jet.Vehicle:FindFirstChild("SeatDriver")
				world.moveVehicle(jet.Vehicle, START + Vector3.new(0, 0, -3000))
				world.setVelocity(jet.Vehicle, Vector3.new(0, 0, -300)) -- 정지 직전의 빠른 속도
				for _ = 1, world.cfg.Check.ViolationTicks do
					world.stepAircraft()
				end
				world.advance(world.cfg.Check.ForcedLockSeconds + 1)
				world.moveCharacter(jet.Model, seat.Position + Vector3.new(0, 3, 0))
				world.triggerSeat(jet.Player, seat)
				expect(world.seatOf(jet.Player)).never.toBeNil()
				local checksBefore = world.Vehicle.getCounters().AirChecks
				local health = jet.vehicleHealth()
				world.flyAircraft(jet.Vehicle, Vector3.new(0, 0, -100), 2)
				local counters = world.Vehicle.getCounters()
				expect(counters.AirChecks).toBe(checksBefore + 8)
				expect(counters.Crashes).toBe(0)
				expect(jet.vehicleHealth()).toBe(health)
				expect(forced(world).Speed).toBe(1) -- 새 강제 정지 없음
				expect(world.seatOf(jet.Player)).never.toBeNil()
			end
		)

		t.test("위반이 연속되지 않으면(중간에 정상 위치) 강제 정지하지 않는다", function()
			local world = newWorld()
			local jet = world.addAircraft({ Position = START })
			local ticks = world.cfg.Check.ViolationTicks
			local far = START + Vector3.new(0, 0, -3000)
			for _ = 1, ticks - 1 do
				tick(world, jet, far)
			end
			tick(world, jet, START) -- 정상 위치로 돌아오면 연속 횟수가 0 으로
			for _ = 1, ticks - 1 do
				tick(world, jet, far)
			end
			expect(world.seatOf(jet.Player)).never.toBeNil()
			expect(next(forced(world))).toBeNil()
		end)

		t.test("StopOnViolation = false 면 되돌리지 않지만 운전자는 내린다", function()
			local world = newWorld({
				Aircraft = function(section)
					section.Check.StopOnViolation = false
				end,
			})
			local jet = world.addAircraft({ Position = START })
			local far = START + Vector3.new(0, 0, -3000)
			world.moveVehicle(jet.Vehicle, far)
			for _ = 1, world.cfg.Check.ViolationTicks do
				world.stepAircraft()
			end
			expect(world.seatOf(jet.Player)).toBeNil()
			near(jet.Vehicle:GetPivot().Position, far.X, far.Y, far.Z)
		end)
	end)

	t.describe("고도·맵 경계는 즉시 위반이다", function()
		local cases = {
			{
				"최고 고도 + 여유 초과",
				function(cfg)
					return Vector3.new(0, GROUND_Y + cfg.Altitude.MaxHeight + cfg.Altitude.MaxMargin + 10, 0)
				end,
				"Altitude",
			},
			{
				"지면 아래(MinHeight 미만)",
				function(cfg)
					return Vector3.new(0, GROUND_Y + cfg.Altitude.MinHeight - 5, 0)
				end,
				"Altitude",
			},
			{
				"맵 경계를 ServerMargin 넘게 벗어남",
				function(cfg)
					return Vector3.new(HALF + cfg.Bounds.ServerMargin + 50, 120, 0)
				end,
				"Bounds",
			},
		}

		for _, case in cases do
			local name, place, reason = table.unpack(case, 1, 3)
			t.test(name .. ": 한 틱에 " .. reason .. " 로 강제 정지·되돌림", function()
				local world = newWorld()
				expect(world.Config.Map.Size / 2).toBe(HALF)
				local jet = world.addAircraft({ Position = START })
				local exits = exitLog(world)
				tick(world, jet, place(world.cfg), Vector3.new(0, 0, -100))
				expect(world.seatOf(jet.Player)).toBeNil()
				expect(forced(world)[reason]).toBe(1)
				expect(next(forced(world), reason)).toBeNil() -- 다른 사유는 없다
				near(jet.Vehicle:GetPivot().Position, START.X, START.Y, START.Z)
				expect(exits[1][4]).toBe("Check")
			end)
		end

		t.test(
			"지면 높이(맵 계획의 GroundY)를 기준으로 잰다: 지면이 높은 맵에서는 같은 y 도 낮은 고도다",
			function()
				local world = newWorld()
				world.setAircraftGroundY(300)
				local jet = world.addAircraft({ Position = Vector3.new(0, 400, 0) })
				-- y = 800 은 지면(20) 기준이면 한계(640) 밖이지만 지면 300 기준 고도 500 이라 정상
				tick(world, jet, Vector3.new(0, 800, 0))
				expect(forced(world).Altitude).toBeNil()
				tick(world, jet, Vector3.new(0, 300 + 700, 0))
				expect(forced(world).Altitude).toBe(1)
			end
		)
	end)

	-- D-377 2단계 높이 지형: 항공 고도 한계는 지형 높이가 아니라 GroundY 고정 기준면에서 잰다(MapService.getGroundY). 산·고지 기지 위를 나는 것은 정상(최고봉 약 375 위 PeakMargin 여유가
	-- MaxHeight 안에 있다)이고, 지형은 점검의 입력이 아니다 — 산 속은 물리 충돌이 막는다. 이 시험은 점검이 위치별 지형 높이를 쓰지 않는다는 연결부 계약을 고정한다.
	t.describe("높이 지형: 고도는 GroundY 고정 기준면에서 잰다", function()
		t.test(
			"산(GroundY 위 375) 위를 나는 정상 비행(고도 475·고지 기지 이륙 고도 179)은 위반이 아니고, 한계를 넘는 고도는 산 위에서도 위반이다",
			function()
				local world = newWorld()
				world.fakes.MapService.setHeightField(function()
					return 375 -- 지형 전체가 최고봉 높이라고 해도 고도 점검의 입력이 아니다
				end)
				local jet = world.addAircraft({ Position = START })
				tick(world, jet, Vector3.new(0, GROUND_Y + 179, 0)) -- 서북 고지 기지(176) 이륙 직후
				tick(world, jet, Vector3.new(0, GROUND_Y + 375 + world.Config.Map.Heights.PeakMargin, 0)) -- 봉우리 위 여유만큼
				expect(forced(world).Altitude).toBeNil()
				expect(world.seatOf(jet.Player)).never.toBeNil()
				tick(
					world,
					jet,
					Vector3.new(0, GROUND_Y + world.cfg.Altitude.MaxHeight + world.cfg.Altitude.MaxMargin + 10, 0)
				)
				expect(forced(world).Altitude).toBe(1)
			end
		)

		t.test(
			"산 속(지형 아래, 기준면 위)은 점검이 보지 않는다 — 물리 충돌이 막는 영역이라 하한 점검은 기준면만 지킨다",
			function()
				local world = newWorld()
				world.fakes.MapService.setHeightField(function()
					return 375
				end)
				local jet = world.addAircraft({ Position = START })
				tick(world, jet, Vector3.new(0, GROUND_Y + 10, 0)) -- 지형 높이가 375 인 곳의 산 속(기준면 위 10)
				expect(forced(world).Altitude).toBeNil()
				tick(world, jet, Vector3.new(0, GROUND_Y + world.cfg.Altitude.MinHeight - 1, 0)) -- 기준면 아래(월드 밑)는 위반
				expect(forced(world).Altitude).toBe(1)
			end
		)
	end)

	t.describe("수명주기", function()
		t.test(
			"항공 점검은 Heartbeat 연결을 늘리지 않고 Init 을 다시 불러도 한 틱에 점검이 한 번이다",
			function()
				local world = newWorld()
				local before = world.RunService.Heartbeat:Count()
				world.Services.VehicleService.Init(world.ctx)
				expect(world.RunService.Heartbeat:Count()).toBe(before)
				local jet = world.addAircraft({ Position = START })
				world.stepAircraft()
				expect(world.Vehicle.getCounters().AirChecks).toBe(1)
				expect(jet.Seated).toBe(true)
			end
		)

		t.test(
			"점검 간격보다 짧은 Heartbeat 는 점검하지 않고 간격이 차면 한 번 점검한다",
			function()
				local world = newWorld()
				world.addAircraft({ Position = START })
				local interval = world.cfg.Check.CheckInterval
				world.step(interval * 0.4, interval * 0.4)
				expect(world.Vehicle.getCounters().AirChecks).toBe(0)
				world.step(interval * 0.7, interval * 0.7)
				expect(world.Vehicle.getCounters().AirChecks).toBe(1)
			end
		)

		t.test("운전자가 내리면 점검이 멈춘다", function()
			local world = newWorld()
			local jet = world.addAircraft({ Position = START })
			world.stepAircraft()
			expect(world.Vehicle.eject(jet.Player)).toBe(true)
			world.moveVehicle(jet.Vehicle, Vector3.new(9000, 120, 0)) -- 운전자 없는 기체는 점검 밖
			world.stepAircraft(1)
			expect(world.Vehicle.getCounters().AirChecks).toBe(1)
			expect(next(forced(world))).toBeNil()
		end)
	end)
end
