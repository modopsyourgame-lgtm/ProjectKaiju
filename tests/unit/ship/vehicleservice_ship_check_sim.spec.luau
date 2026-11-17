--!nonstrict
-- VehicleService 함선 서버 점검(공용 Heartbeat 누적기, Config.Aircraft.Check.CheckInterval)·빈 배 고정 시뮬레이션 스펙(실제 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-7a.md §3.6, D-174·D-176·D-177·D-180.
-- 사양 문장: "함선은 기준 미만 구간에 진입할 수 없다." / "서버 권한: 클라이언트 요청은 전부 서버에서 검증한다." 함선 조종은 클라이언트 물리(네트워크 소유권)라서 서버의 방어는 점검뿐이다 →
--   정상 항해는 건드리지 않고, 수평 속도 한도 연속 위반(Speed)·선체 중심이 항행 불가인 틱 연속(Nav)·수면 높이 대역 이탈(Water, 즉시)·비유한(Invalid)이면 6a 강제 정지(마지막 정상 위치로 되돌림·속도 0·운전자 내림·운전석 잠금·카운터)를 재사용한다.
--   빈 배(운전자 없음)는 Anchored = true 로 고정되고 운전석에 앉으면 풀리고 네트워크 소유권이 넘어간다(풀기 → 소유권 이전 순서).
-- 순수 점검 규칙(예산·경계)은 shipcheck.spec. 여기서는 "연결부가 서버가 본 위치로 규칙을 어떻게 부르고 결과를 적용하는가"를 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local SEA = Vector3.new(900, 0, 300) -- 항행 가능 바다(해안선 x = 500 동쪽). y 는 세계에서 hullCenterY 로 채운다
	local LAND_X = 300 -- 해안선 서쪽(항행 불가)

	local function newWorld(config, extra)
		local opts = { services = SERVICES, ship = true, config = config }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Ship
		return world
	end

	-- 어디든 항행 가능(속도 위반 시험이 항행 점검에 먼저 걸리지 않게 먼 순간 이동 좌표도 바다로 본다)
	local function newOpenWorld(config, extra)
		local world = newWorld(config, extra)
		world.setNavigable(true)
		return world
	end

	local function seaAt(world, vehicleId, x, z)
		return Vector3.new(x or SEA.X, world.hullCenterY(vehicleId or DESTROYER), z or SEA.Z)
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function forced(world)
		return world.Vehicle.getCounters().Forced
	end

	-- 강제 정지 사유 이름 목록(정렬)
	local function reasons(world)
		local out = {}
		for reason in forced(world) do
			table.insert(out, reason)
		end
		table.sort(out)
		return out
	end

	local function exitLog(world)
		local log = {}
		world.Vehicle.Exited:Connect(function(...)
			table.insert(log, { ... })
		end)
		return log
	end

	-- 한 점검 틱 직전에 위치(와 속도)를 정한다
	local function tick(world, ship, position, velocity)
		world.moveVehicle(ship.Vehicle, position)
		world.setVelocity(ship.Vehicle, velocity or Vector3.zero)
		world.stepShip()
	end

	t.describe("정상 항해는 건드리지 않는다", function()
		for _, vehicleId in { DESTROYER, BATTLESHIP, CARRIER } do
			t.test(
				vehicleId
					.. ": 최고 속도 근처로 오래 항해해도 운전자는 그대로 앉아 있고 점검만 쌓인다",
				function()
					local world = newWorld()
					local ship = world.addShip({ VehicleId = vehicleId, Position = seaAt(world, vehicleId, 700, 300) })
					local speed = world.cfg.Stats[vehicleId].MaxSpeed
					world.sailShip(ship.Vehicle, speed, 10)
					expect(world.seatOf(ship.Player)).never.toBeNil()
					local counters = world.Vehicle.getCounters()
					expect(counters.ShipChecks).toBe(40)
					expect(counters.Checks).toBe(0)
					expect(counters.AirChecks).toBe(0)
					expect(next(counters.Forced)).toBeNil()
					expect(world.networkOwnerOf(ship.Vehicle.PrimaryPart)).toBe(ship.Player)
				end
			)
		end

		t.test(
			"SpeedScale(속도 개조)가 점검 한도에 반영된다: 배율 2 면 한도 밖이던 속도가 정상이다",
			function()
				local fast = Vector3.new(120, 0, 0) -- 한도 = 55 × 1.5 = 82.5 보다 빠르고 배율 2 의 한도 165 보다 느리다
				local world = newWorld()
				local ship = world.addShip({ Position = seaAt(world, DESTROYER, 600, 300) })
				world.sailShip(ship.Vehicle, fast, 6)
				expect(world.seatOf(ship.Player)).toBeNil() -- 배율 1: 연속 위반 → 강제 정지
				expect(forced(world).Speed).toBe(1)

				local scaled = newWorld()
				local second = scaled.addShip({ Position = seaAt(scaled, DESTROYER, 600, 300) })
				scaled.Vehicle.setSpeedScale(second.Vehicle, 2)
				scaled.sailShip(second.Vehicle, fast, 6)
				expect(scaled.seatOf(second.Player)).never.toBeNil()
				expect(next(forced(scaled))).toBeNil()
			end
		)

		t.test("운전자가 없는 배(빈 배·승객만 탄 배)는 점검하지 않는다", function()
			local world = newWorld()
			local empty = world.addShip({ Driver = false })
			world.moveVehicle(empty.Model, Vector3.new(9000, 400, 0))
			world.stepShip()
			local second = world.addShip({ Driver = false, Position = seaAt(world, DESTROYER, 1000, 500) })
			local rider = world.addTarget({ Kind = "Seated", Vehicle = second, Seat = "SeatP1", Faction = "Military" })
			expect(rider.Seated).toBe(true)
			world.moveVehicle(second.Model, Vector3.new(LAND_X, 400, 0))
			world.stepShip(1)
			expect(world.Vehicle.getCounters().ShipChecks).toBe(0)
			expect(world.seatOf(rider.Player)).never.toBeNil()
			expect(next(forced(world))).toBeNil()
		end)

		t.test("지상 차량은 함선 점검(ShipChecks)을 타지 않는다", function()
			local world = newWorld()
			local tank = world.addDrivenVehicle({ VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, 22, 0) })
			world.stepShip(1)
			expect(world.Vehicle.getCounters().ShipChecks).toBe(0)
			expect(tank.Seated).toBe(true)
		end)
	end)

	t.describe("수평 속도 위반 → 강제 정지", function()
		t.test(
			"연속 ViolationTicks 번 한도를 넘으면 마지막 정상 위치로 되돌리고 속도 0, 운전자를 내리고 운전석을 잠근다",
			function()
				local world = newOpenWorld()
				local start = seaAt(world)
				local ship = world.addShip({ Position = start })
				local exits = exitLog(world)
				local ticks = world.cfg.Check.ViolationTicks
				local far = start + Vector3.new(3000, 0, 0) -- 한도 × StallAllowanceSeconds(165)보다 훨씬 멀다
				world.moveVehicle(ship.Vehicle, far)
				world.setVelocity(ship.Vehicle, Vector3.new(300, 0, 0))
				for _ = 1, ticks - 1 do
					world.stepShip()
					expect(world.seatOf(ship.Player)).never.toBeNil() -- 아직 연속 횟수 미달
				end
				expect(next(forced(world))).toBeNil()
				world.stepShip()
				expect(world.seatOf(ship.Player)).toBeNil()
				expect(forced(world).Speed).toBe(1)
				near(ship.Vehicle:GetPivot().Position, start.X, start.Y, start.Z)
				near(ship.Vehicle.PrimaryPart.AssemblyLinearVelocity, 0, 0, 0)
				expect(ship.Vehicle:GetAttribute("VehicleDriver")).toBeNil()
				expect(world.networkOwnerOf(ship.Vehicle.PrimaryPart)).toBeNil()
				expect(#exits).toBe(1)
				expect(exits[1][1]).toBe(ship.Player)
				expect(exits[1][3]).toBe("Driver")
				expect(exits[1][4]).toBe("Check")
				expect(world.Vehicle.getCounters().ShipChecks).toBe(ticks)
			end
		)

		t.test("위반이 연속되지 않으면(중간에 정상 위치) 강제 정지하지 않는다", function()
			local world = newOpenWorld()
			local start = seaAt(world)
			local ship = world.addShip({ Position = start })
			local ticks = world.cfg.Check.ViolationTicks
			local far = start + Vector3.new(3000, 0, 0)
			for _ = 1, ticks - 1 do
				tick(world, ship, far)
			end
			tick(world, ship, start) -- 정상 위치로 돌아오면 연속 횟수가 0 으로
			for _ = 1, ticks - 1 do
				tick(world, ship, far)
			end
			expect(world.seatOf(ship.Player)).never.toBeNil()
			expect(next(forced(world))).toBeNil()
		end)

		t.test(
			"잠금 시간(ForcedLockSeconds) 동안은 운전석에 다시 앉지 못하고, 그 뒤엔 앉아 점검이 새로 시작해 정상 항해가 위반이 아니다",
			function()
				local world = newOpenWorld()
				local start = seaAt(world, DESTROYER, 700, 300)
				local ship = world.addShip({ Position = start })
				local seat = ship.Vehicle:FindFirstChild("SeatDriver")
				world.moveVehicle(ship.Vehicle, start + Vector3.new(3000, 0, 0))
				for _ = 1, world.cfg.Check.ViolationTicks do
					world.stepShip()
				end
				expect(world.seatOf(ship.Player)).toBeNil()
				world.triggerSeat(ship.Player, seat)
				expect(world.seatOf(ship.Player)).toBeNil()
				expect(world.Vehicle.getCounters().BoardRejected.Locked).toBe(1)
				world.advance(world.cfg.Check.ForcedLockSeconds + 1)
				world.moveCharacter(ship.Model, seat.Position + Vector3.new(0, 3, 0))
				world.triggerSeat(ship.Player, seat)
				expect(world.seatOf(ship.Player)).never.toBeNil()
				local before = world.Vehicle.getCounters().ShipChecks
				world.sailShip(ship.Vehicle, 40, 2)
				expect(world.Vehicle.getCounters().ShipChecks).toBe(before + 8)
				expect(forced(world).Speed).toBe(1) -- 새 강제 정지 없음
				expect(world.seatOf(ship.Player)).never.toBeNil()
			end
		)

		t.test("StopOnViolation = false 면 되돌리지 않지만 운전자는 내린다", function()
			local world = newWorld({
				Ship = function(section)
					section.Check.StopOnViolation = false
				end,
			})
			local start = seaAt(world)
			local ship = world.addShip({ Position = start })
			local far = start + Vector3.new(3000, 0, 0)
			world.moveVehicle(ship.Vehicle, far)
			for _ = 1, world.cfg.Check.ViolationTicks do
				world.stepShip()
			end
			expect(world.seatOf(ship.Player)).toBeNil()
			near(ship.Vehicle:GetPivot().Position, far.X, far.Y, far.Z)
		end)
	end)

	t.describe(
		'항행 불가 구간 진입 → Nav 강제 정지("함선은 기준 미만 구간에 진입할 수 없다")',
		function()
			t.test(
				"선체 중심이 항행 불가인 점검 틱이 연속 NavViolationTicks 번이면 마지막 항행 가능 위치로 되돌린다",
				function()
					local world = newWorld()
					local start = seaAt(world, DESTROYER, 560, 300)
					local ship = world.addShip({ Position = start })
					local exits = exitLog(world)
					local land = Vector3.new(LAND_X, start.Y, 300)
					local ticks = world.cfg.Check.NavViolationTicks
					for _ = 1, ticks - 1 do
						tick(world, ship, land)
						expect(world.seatOf(ship.Player)).never.toBeNil()
					end
					tick(world, ship, land)
					expect(world.seatOf(ship.Player)).toBeNil()
					expect(forced(world).Nav).toBe(1)
					expect(reasons(world)).toEqual({ "Nav" }) -- 속도 위반으로 오인하지 않는다
					near(ship.Vehicle:GetPivot().Position, start.X, start.Y, start.Z) -- 항행 불가 위치는 정상으로 받지 않는다
					near(ship.Vehicle.PrimaryPart.AssemblyLinearVelocity, 0, 0, 0)
					expect(exits[1][4]).toBe("Check")
				end
			)

			t.test(
				"한 번의 지터(한 틱만 항행 불가)는 무시하고 연속 횟수는 항행 가능 틱에서 리셋된다",
				function()
					local world = newWorld()
					local start = seaAt(world, DESTROYER, 560, 300)
					local ship = world.addShip({ Position = start })
					local land = Vector3.new(LAND_X, start.Y, 300)
					local ticks = world.cfg.Check.NavViolationTicks
					for _ = 1, 3 do
						for _ = 1, ticks - 1 do
							tick(world, ship, land)
						end
						tick(world, ship, start) -- 항행 가능으로 돌아오면 연속 횟수가 0 으로
					end
					expect(world.seatOf(ship.Player)).never.toBeNil()
					expect(next(forced(world))).toBeNil()
				end
			)

			t.test(
				"강을 따라 항행 가능한 좁은 곳을 벗어난 위치도 같은 규칙이다(사각형 목록 주입)",
				function()
					local world = newWorld()
					world.setNavigable({ { minX = 500, maxX = 1000, minZ = 200, maxZ = 400 } })
					local start = seaAt(world, DESTROYER, 700, 300)
					local ship = world.addShip({ Position = start })
					for _ = 1, world.cfg.Check.NavViolationTicks do
						tick(world, ship, Vector3.new(700, start.Y, 600)) -- 사각형 밖(남쪽)
					end
					expect(forced(world).Nav).toBe(1)
					near(ship.Vehicle:GetPivot().Position, start.X, start.Y, start.Z)
				end
			)

			t.test("Debug.Ship.DisableNavCheck = true 면 항행 불가 점검을 하지 않는다", function()
				local world = newWorld({
					Debug = function(section)
						section.Ship.DisableNavCheck = true
					end,
				})
				local start = seaAt(world, DESTROYER, 560, 300)
				local ship = world.addShip({ Position = start })
				world.sailShip(ship.Vehicle, Vector3.new(-30, 0, 0), 4) -- 해안선(x = 500)을 지나 육지로(정상 속도)
				expect(ship.Vehicle:GetPivot().Position.X).toBeLessThan(500)
				expect(world.seatOf(ship.Player)).never.toBeNil()
				expect(next(forced(world))).toBeNil()
			end)

			t.test("맵 계획이 없으면 항행 점검을 건너뛴다(속도 점검은 그대로)", function()
				local world = newWorld()
				local start = seaAt(world, DESTROYER, 560, 300)
				local ship = world.addShip({ Position = start })
				world.fakes.MapService.plan = nil
				for _ = 1, world.cfg.Check.NavViolationTicks + 2 do
					tick(world, ship, Vector3.new(LAND_X, start.Y, 300))
				end
				expect(forced(world).Nav).toBeNil()
			end)
		end
	)

	t.describe("수면 높이 대역 이탈 → Water 즉시 강제 정지", function()
		local band = function(world)
			return world.cfg.Check.WaterBand
		end
		local cases = {
			{
				"대역 위(배가 날아오름)",
				function(world, base)
					return base + band(world).Above + 1
				end,
			},
			{
				"대역 아래(가라앉음)",
				function(world, base)
					return base - band(world).Below - 1
				end,
			},
		}
		for _, case in cases do
			t.test(case[1] .. ": 한 틱에 Water 로 되돌림·운전자 내림", function()
				local world = newWorld()
				local start = seaAt(world)
				local ship = world.addShip({ Position = start })
				tick(world, ship, Vector3.new(start.X, case[2](world, start.Y), start.Z))
				expect(world.seatOf(ship.Player)).toBeNil()
				expect(forced(world).Water).toBe(1)
				expect(reasons(world)).toEqual({ "Water" })
				near(ship.Vehicle:GetPivot().Position, start.X, start.Y, start.Z)
			end)
		end

		t.test("경계값(정확히 Above·Below)은 위반이 아니다", function()
			local world = newWorld()
			local start = seaAt(world)
			local ship = world.addShip({ Position = start })
			tick(world, ship, Vector3.new(start.X, start.Y + band(world).Above, start.Z))
			tick(world, ship, Vector3.new(start.X, start.Y - band(world).Below, start.Z))
			expect(world.seatOf(ship.Player)).never.toBeNil()
			expect(next(forced(world))).toBeNil()
		end)

		t.test(
			"수면 높이(맵 계획의 WaterY)를 기준으로 잰다: 수면이 높은 맵에서는 같은 y 도 낮은 높이다",
			function()
				local world = newWorld()
				local start = seaAt(world)
				local ship = world.addShip({ Position = start })
				world.setWaterY(world.waterY() + 40) -- 목표 높이가 40 올라간다
				tick(world, ship, start) -- 40 아래 = 대역(12) 밖
				expect(forced(world).Water).toBe(1)
			end
		)

		-- D-377 2단계 높이 지형: 높이는 육지 윗면만 올리고 수면은 어디서나 한 값(GroundY - WaterDrop)이라 함선 수면 대역은 지형 높이(getGroundYAt)의 영향을 받지 않는다.
		t.test(
			"높이 지형: 지형 높이(산·구릉 값)를 넣어도 수면 대역 점검은 WaterY 기준 그대로다",
			function()
				local world = newWorld()
				world.fakes.MapService.setHeightField(function()
					return 300
				end)
				local start = seaAt(world)
				local ship = world.addShip({ Position = start })
				tick(world, ship, Vector3.new(start.X, start.Y + band(world).Above, start.Z)) -- 대역 경계: 정상
				expect(world.seatOf(ship.Player)).never.toBeNil()
				expect(next(forced(world))).toBeNil()
				tick(world, ship, Vector3.new(start.X, start.Y + band(world).Above + 1, start.Z)) -- 대역 밖: 지형이 300 이어도 위반
				expect(forced(world).Water).toBe(1)
			end
		)

		t.test("비유한 위치(NaN)는 Invalid 로 즉시 강제 정지한다", function()
			local world = newWorld()
			local start = seaAt(world)
			local ship = world.addShip({ Position = start })
			tick(world, ship, Vector3.new(0 / 0, start.Y, start.Z))
			expect(world.seatOf(ship.Player)).toBeNil()
			expect(forced(world).Invalid).toBe(1)
			-- 되돌려도 위치가 유한하지 않은 배는 복구 불가라 제거하고 운전자는 마지막 정상 위치 위에 내려놓는다(6a 와 같다)
			expect(world.isDestroyed(ship.Vehicle)).toBe(true)
			local root = ship.Player.Character:FindFirstChild("HumanoidRootPart").Position
			expect(root.X).toBeNear(start.X, 1e-6)
			expect(root.Y).toBeGreaterThan(start.Y)
		end)
	end)

	t.describe("공용 점검 틱과 수명주기", function()
		t.test(
			"항공기와 함선이 같은 틱에서 점검된다(AirChecks 와 ShipChecks 가 함께 센다)",
			function()
				local world = newWorld(nil, { aircraft = true })
				world.addAircraft({ Position = Vector3.new(0, 120, 0) })
				world.addShip()
				world.stepShip()
				local counters = world.Vehicle.getCounters()
				expect(counters.AirChecks).toBe(1)
				expect(counters.ShipChecks).toBe(1)
				world.stepAircraft()
				expect(world.Vehicle.getCounters().AirChecks).toBe(2)
				expect(world.Vehicle.getCounters().ShipChecks).toBe(2)
			end
		)

		t.test(
			"Heartbeat 연결을 늘리지 않고 Init 을 다시 불러도 한 틱에 점검이 한 번이다",
			function()
				local world = newWorld()
				local before = world.RunService.Heartbeat:Count()
				world.Services.VehicleService.Init(world.ctx)
				expect(world.RunService.Heartbeat:Count()).toBe(before)
				local ship = world.addShip()
				world.stepShip()
				expect(world.Vehicle.getCounters().ShipChecks).toBe(1)
				expect(ship.Seated).toBe(true)
			end
		)

		t.test(
			"점검 간격보다 짧은 Heartbeat 는 점검하지 않고 간격이 차면 한 번 점검한다",
			function()
				local world = newWorld()
				world.addShip()
				local interval = world.Config.Aircraft.Check.CheckInterval
				world.step(interval * 0.4, interval * 0.4)
				expect(world.Vehicle.getCounters().ShipChecks).toBe(0)
				world.step(interval * 0.7, interval * 0.7)
				expect(world.Vehicle.getCounters().ShipChecks).toBe(1)
			end
		)

		t.test("운전자가 내리면 점검이 멈춘다", function()
			local world = newWorld()
			local ship = world.addShip()
			world.stepShip()
			expect(world.Vehicle.eject(ship.Player)).toBe(true)
			world.moveVehicle(ship.Vehicle, Vector3.new(9000, 400, 0)) -- 운전자 없는 배는 점검 밖
			world.stepShip(1)
			expect(world.Vehicle.getCounters().ShipChecks).toBe(1)
			expect(next(forced(world))).toBeNil()
		end)
	end)

	t.describe("빈 배 고정(Anchored)과 운전석 점유(D-177)", function()
		-- 그 차량의 Anchored·NetworkOwner 기록을 순서대로 { 종류, 값 } 로
		local function writes(world, vehicle)
			local out = {}
			for _, entry in world.vehicleLog do
				if entry.Kind == "Anchored" and entry.Model == vehicle then
					table.insert(out, { "Anchored", entry.Value })
				elseif entry.Kind == "NetworkOwner" and entry.Part == vehicle.PrimaryPart then
					table.insert(out, { "NetworkOwner", entry.Owner })
				end
			end
			return out
		end

		t.test("소환 직후 빈 배는 Anchored = true 다(세 척 모두)", function()
			local world = newWorld({
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
			})
			local captain = world.addShipCaptain("C")
			for _, vehicleId in { DESTROYER, BATTLESHIP, CARRIER } do
				expect(world.Vehicle.summon(captain, vehicleId)).toBe(true)
				local ship = world.Vehicle.getOwnedVehicles(captain)
				expect(world.isAnchored(ship[#ship])).toBe(true)
			end
		end)

		t.test(
			"운전석에 앉으면 먼저 Anchored 를 풀고 그 뒤에 네트워크 소유권을 운전자에게 넘긴다",
			function()
				local world = newWorld()
				local captain = world.addShipCaptain("C")
				expect(world.Vehicle.summon(captain, DESTROYER)).toBe(true)
				local ship = world.vehicles()[1]
				world.clearVehicleLog()
				expect(world.boardVehicle(captain, ship, "SeatDriver")).toBe(true)
				local log = writes(world, ship)
				expect(#log).toBe(2)
				expect(log[1]).toEqual({ "Anchored", false })
				expect(log[2][1]).toBe("NetworkOwner")
				expect(log[2][2]).toBe(captain)
				expect(world.isAnchored(ship)).toBe(false)
				expect(world.networkOwnerOf(ship.PrimaryPart)).toBe(captain)
			end
		)

		t.test("승객만 탄 배는 고정된 채이고 소유권도 넘어가지 않는다", function()
			local world = newWorld()
			local ship = world.addShip({ Driver = false })
			expect(world.isAnchored(ship.Model)).toBe(true)
			world.clearVehicleLog()
			local rider = world.addTarget({ Kind = "Seated", Vehicle = ship, Seat = "SeatP1", Faction = "Military" })
			expect(rider.Seated).toBe(true)
			expect(world.isAnchored(ship.Model)).toBe(true)
			expect(#writes(world, ship.Model)).toBe(0)
			expect(world.networkOwnerOf(ship.Model.PrimaryPart)).toBeNil()
		end)

		t.test(
			"운전자가 내리면(하차 요청) 소유권을 서버로 돌린 뒤 Anchored = true 로 고정한다",
			function()
				local world = newWorld()
				local ship = world.addShip()
				expect(world.isAnchored(ship.Vehicle)).toBe(false)
				world.clearVehicleLog()
				world.exitVehicle(ship.Player)
				expect(world.seatOf(ship.Player)).toBeNil()
				expect(world.isAnchored(ship.Vehicle)).toBe(true)
				local log = writes(world, ship.Vehicle)
				expect(log[#log]).toEqual({ "Anchored", true })
				expect(log[#log - 1][1]).toBe("NetworkOwner")
				expect(log[#log - 1][2]).toBeNil()
			end
		)

		t.test("강제 정지(점검)·사망으로 내려도 고정된다", function()
			local world = newWorld()
			local start = seaAt(world)
			local ship = world.addShip({ Position = start })
			world.moveVehicle(ship.Vehicle, start + Vector3.new(0, 100, 0)) -- Water 위반
			world.stepShip()
			expect(world.seatOf(ship.Player)).toBeNil()
			expect(world.isAnchored(ship.Vehicle)).toBe(true)

			local second = world.addShip({ Position = seaAt(world, DESTROYER, 1000, 500) })
			expect(world.isAnchored(second.Vehicle)).toBe(false)
			world.leaveSeat(second.Player)
			expect(world.isAnchored(second.Vehicle)).toBe(true)
		end)

		t.test("파괴된 함선도 고정된다(운전자가 있었든 없었든)", function()
			local world = newWorld()
			local driven = world.addShip()
			local empty = world.addShip({ Driver = false, Position = seaAt(world, DESTROYER, 1000, 500) })
			local info = { Kind = "Explosion", Source = "Test" }
			expect(world.Vehicle.damage(driven.Vehicle, 1e9, info).Destroyed).toBe(true)
			expect(world.Vehicle.damage(empty.Model, 1e9, info).Destroyed).toBe(true)
			expect(world.isAnchored(driven.Vehicle)).toBe(true)
			expect(world.isAnchored(empty.Model)).toBe(true)
			expect(world.seatOf(driven.Player)).toBeNil()
		end)

		t.test("디스폰되는 함선(소환 교체)은 운전자를 먼저 내려놓는다", function()
			local world = newWorld({
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
			})
			local captain = world.addShipCaptain("C")
			expect(world.Vehicle.summon(captain, DESTROYER)).toBe(true)
			local old = world.vehicles()[1]
			expect(world.boardVehicle(captain, old, "SeatDriver")).toBe(true)
			expect(world.Vehicle.summon(captain, BATTLESHIP)).toBe(true)
			expect(world.isDestroyed(old)).toBe(true)
			expect(world.seatOf(captain)).toBeNil()
		end)
	end)
end
