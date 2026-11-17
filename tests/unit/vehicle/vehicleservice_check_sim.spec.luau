--!nonstrict
-- VehicleService 서버 속도·높이 점검(Heartbeat 한 곳, Check.CheckInterval) 시뮬레이션 스펙(실제 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6a.md §3.6 속도 점검, D-133.
-- 사양 문장: "서버 권한 ... 클라이언트 요청은 전부 서버에서 검증한다." 주행은 클라이언트 물리(네트워크 소유권)라서 서버의 유일한 방어가 속도·높이 점검이다 →
--   정상 주행은 건드리지 않고, 속도 한도를 연속 ViolationTicks 번 넘기거나 지면 위 높이가 한도를 넘기거나 위치가 유한하지 않으면 강제 정지
--   (마지막 정상 위치로 되돌림·속도 0·운전자 내림·운전석 잠금·카운터·로그). 순수 점검 규칙(예산·경계)은 vehiclecheck.spec.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local START = Vector3.new(50, 22, 0)

	local function newWorld(vehicleMutate)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
			vehicle = true,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = true
				end,
				Vehicle = vehicleMutate,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		return world
	end

	-- 전차 한 대와 운전자(운전석에 앉은 상태). 돌려주는 값: player, vehicle, 점검 한도(studs/초, 최고 속도 × 허용 오차)
	local function driving(world, vehicleId)
		local player = world.addPlayer("D")
		world.addHuman(player, { faction = "Military", position = START + Vector3.new(0, 2.5, 0) })
		local vehicle = world.Vehicle.summonForTest(vehicleId or "Mil_Tank_T1", CFrame.new(START))
		world.triggerSeat(player, vehicle:FindFirstChild("SeatDriver"))
		expect(world.seatOf(player)).never.toBeNil()
		local drive = world.cfg.Stats[vehicleId or "Mil_Tank_T1"].Drive
		local limit = math.max(drive.MaxSpeed, drive.MaxSpeed * drive.ReverseRatio) * world.cfg.Check.SpeedTolerance
		return player, vehicle, limit
	end

	-- 한 점검 구간(CheckInterval)만큼 시간을 흘리고 직전에 차량 위치를 정한다
	local function checkAt(world, vehicle, position)
		vehicle:PivotTo(CFrame.new(position))
		world.step(world.cfg.Check.CheckInterval)
	end

	local function forced(world)
		return world.Vehicle.getCounters().Forced
	end

	t.describe("정상 주행은 건드리지 않는다", function()
		t.test(
			"한도 안의 속도로 오래 달려도 운전자는 그대로 앉아 있고 점검만 쌓인다",
			function()
				local world = newWorld()
				local player, vehicle, limit = driving(world)
				local perCheck = limit * 0.5 * world.cfg.Check.CheckInterval
				for index = 1, 20 do
					checkAt(world, vehicle, START + Vector3.new(perCheck * index, 0, 0))
				end
				expect(world.seatOf(player)).never.toBeNil()
				expect(world.Vehicle.getCounters().Checks).toBe(20)
				expect(next(forced(world))).toBeNil()
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBe(player)
			end
		)

		t.test("낙하(수직 이동)만으로는 속도 위반이 아니다", function()
			local world = newWorld()
			local player, vehicle = driving(world)
			checkAt(world, vehicle, START + Vector3.new(0, -200, 0))
			checkAt(world, vehicle, START + Vector3.new(0, -400, 0))
			expect(world.seatOf(player)).never.toBeNil()
			expect(next(forced(world))).toBeNil()
		end)

		t.test(
			"SpeedScale(속도 개조)가 점검 한도에 반영된다: 배율을 올리면 같은 속도가 정상, 아니면 위반",
			function()
				local world = newWorld()
				local player, vehicle, limit = driving(world)
				local fast = limit * 2 * world.cfg.Check.CheckInterval -- 한도의 2 배 속도
				-- 배율 1: 점검 3 번 연속 한도 초과 → 정지
				for index = 1, world.cfg.Check.ViolationTicks + 1 do
					checkAt(world, vehicle, START + Vector3.new(fast * index * 3, 0, 0))
				end
				expect(world.seatOf(player)).toBeNil()

				local world2 = newWorld()
				local player2, vehicle2, limit2 = driving(world2)
				world2.Vehicle.setSpeedScale(vehicle2, 3)
				local speed = limit2 * 2 * world2.cfg.Check.CheckInterval
				for index = 1, 10 do
					checkAt(world2, vehicle2, START + Vector3.new(speed * index, 0, 0))
				end
				expect(world2.seatOf(player2)).never.toBeNil()
				expect(next(forced(world2))).toBeNil()
			end
		)

		t.test("운전자가 없는 차량(빈 차·승객만 탄 차)은 점검하지 않는다", function()
			local world = newWorld()
			local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(START))
			checkAt(world, vehicle, START + Vector3.new(5000, 0, 0))
			local passenger = world.addPlayer("P")
			world.addHuman(passenger, { faction = "Military", position = START + Vector3.new(5000, 2.5, 0) })
			world.triggerSeat(passenger, vehicle:FindFirstChild("SeatP1"))
			checkAt(world, vehicle, START + Vector3.new(10000, 0, 0))
			expect(world.Vehicle.getCounters().Checks).toBe(0)
			expect(world.seatOf(passenger)).never.toBeNil()
		end)

		t.test("주행 표가 없는 차량(항공·함선)은 점검하지 않는다(6c·7 이 추가)", function()
			local world = newWorld()
			local player = world.addPlayer("D")
			world.addHuman(player, { faction = "Military", position = START })
			local jet = world.Vehicle.summonForTest("Mil_Fighter_T1", CFrame.new(START))
			world.triggerSeat(player, jet:FindFirstChild("SeatDriver"))
			expect(world.seatOf(player)).never.toBeNil()
			checkAt(world, jet, START) -- 움직이지 않은 채 점검 구간만 흘린다(항공 점검은 6c 가 따로 한다)
			expect(world.Vehicle.getCounters().Checks).toBe(0) -- 6a 지상 점검은 적용되지 않는다
			expect(world.Vehicle.getCounters().AirChecks).toBeGreaterThan(0)
			expect(world.seatOf(player)).never.toBeNil()
		end)
	end)

	-- D-377 2단계 높이 지형: 지면이 평평하지 않다(구릉 40~96·산지 150~270·봉우리 최대 약 375, 고지 기지 176, 큰 강 다리 상판 GroundY 위 약 127). 서버 점검의 "지면 위 높이"는
	-- 차량 자리의 지면(MapService.getGroundYAt, 다리 위는 상판)을 기준으로 재야 한다. 평지 GroundY 로 재면 산·언덕·다리 위의 정상 주행이 '공중에 뜸' 위반으로 강제 하차된다.
	t.describe("높이 지형: 지면 위 높이는 그 자리의 지면 기준이다", function()
		local MAP_Z = 0

		-- 가짜 MapService 의 높이 함수(x, z) → GroundY 위 높이. 위치별 지면 = GroundY + 높이
		local function withField(world, field)
			world.fakes.MapService.setHeightField(field)
			return function(x, z)
				return world.fakes.MapService.getGroundYAt(x, z)
			end
		end

		t.test(
			"구릉·산비탈·봉우리를 한도 속도로 올라가도(지면 위 2 studs) 강제 정지가 없다",
			function()
				local world = newWorld()
				local player, vehicle, limit = driving(world)
				-- 오르막: 높이 = (x - 50) × 0.5, x = 50 + 750 → 375(최고봉 규모)
				local groundAt = withField(world, function(x)
					return math.max(0, x - START.X) * 0.5
				end)
				local perCheck = limit * 0.5 * world.cfg.Check.CheckInterval
				local top = 0
				for index = 1, 50 do
					local x = START.X + perCheck * index
					local y = groundAt(x, MAP_Z) + 2
					top = math.max(top, y - world.fakes.MapService.getGroundY())
					checkAt(world, vehicle, Vector3.new(x, y, MAP_Z))
				end
				expect(top).toBeGreaterThan(world.cfg.Check.MaxHeightAboveGround * 2) -- 평지 기준이었다면 한참 전에 Height 로 멈췄을 높이까지 올랐다
				expect(world.seatOf(player)).never.toBeNil()
				expect(next(forced(world))).toBeNil()
				expect(world.Vehicle.getCounters().Checks).toBe(50)
			end
		)

		t.test(
			"고지 기지(평탄지 176) 위에서 정상 주행하면 위반이 없고, 거기서 한도를 넘는 높이로 뜨면 위반이다",
			function()
				local world = newWorld()
				local player, vehicle = driving(world)
				local groundAt = withField(world, function()
					return 176 -- 서북 기지 평탄지
				end)
				local groundY = groundAt(START.X, MAP_Z)
				expect(groundY).toBe(world.fakes.MapService.getGroundY() + 176)
				checkAt(world, vehicle, Vector3.new(START.X, groundY + 2.5, MAP_Z)) -- 평지 기준 높이 178.5 지만 지면 위 2.5
				checkAt(world, vehicle, Vector3.new(START.X, groundY + world.cfg.Check.MaxHeightAboveGround - 1, MAP_Z))
				expect(world.seatOf(player)).never.toBeNil()
				expect(next(forced(world))).toBeNil()
				checkAt(world, vehicle, Vector3.new(START.X, groundY + world.cfg.Check.MaxHeightAboveGround + 1, MAP_Z))
				expect(forced(world).Height).toBe(1) -- 실제로 공중에 뜬 차량은 고지에서도 잡힌다
				expect(world.seatOf(player)).toBeNil()
			end
		)

		t.test(
			"낮은 평야 위 공중(평지 지면 + 한도 초과)은 높이가 있는 다른 곳이 있어도 잡힌다 — 자리마다 지면이 다르다",
			function()
				local world = newWorld()
				local player, vehicle = driving(world)
				withField(world, function(x)
					return if x > 1000 then 300 else 0 -- 동쪽은 산, 여기는 평야
				end)
				local groundY = world.fakes.MapService.getGroundY()
				checkAt(
					world,
					vehicle,
					Vector3.new(START.X, groundY + world.cfg.Check.MaxHeightAboveGround + 20, MAP_Z)
				)
				expect(forced(world).Height).toBe(1)
				expect(world.seatOf(player)).toBeNil()
			end
		)

		t.test(
			"큰 강을 건너는 다리 위(상판 GroundY + 127, 아래 격자 높이 0)를 달려도 위반이 아니고, 다리 밖 같은 높이는 위반이다",
			function()
				local world = newWorld()
				local player, vehicle, limit = driving(world)
				local map = world.fakes.MapService
				local groundY = map.getGroundY()
				-- 남북 다리: x = 50, z 0 ~ 400, 폭 20, 상판 높이 127(GroundY 기준). 아래는 물이라 높이 격자는 0 이다.
				map.setRoads({
					Bridges = { { Id = "BR_T", Width = 20 } },
					Profiles = { BR_T = { { x = START.X, z = 0, y = 127 }, { x = START.X, z = 400, y = 127 } } },
				})
				local perCheck = limit * 0.5 * world.cfg.Check.CheckInterval
				for index = 1, 12 do
					checkAt(world, vehicle, Vector3.new(START.X, groundY + 127 + 2.5, perCheck * index))
				end
				expect(world.seatOf(player)).never.toBeNil()
				expect(next(forced(world))).toBeNil()
				-- 같은 높이로 다리 옆(폭 / 2 + DeckMargin 바깥) 공중에 있으면 위반
				local offX = START.X + 10 + world.cfg.Check.DeckMargin + 1
				checkAt(world, vehicle, Vector3.new(offX, groundY + 127 + 2.5, perCheck * 12))
				expect(forced(world).Height).toBe(1)
				expect(world.seatOf(player)).toBeNil()
			end
		)

		t.test(
			"다리 색인은 계획이 바뀌면 새 계획의 다리를 쓴다(다리가 사라지면 다시 위반)",
			function()
				local world = newWorld()
				local player, vehicle = driving(world)
				local map = world.fakes.MapService
				local groundY = map.getGroundY()
				local roads = {
					Bridges = { { Id = "BR_T", Width = 20 } },
					Profiles = { BR_T = { { x = START.X, z = -50, y = 127 }, { x = START.X, z = 50, y = 127 } } },
				}
				map.setRoads(roads)
				checkAt(world, vehicle, Vector3.new(START.X, groundY + 129.5, 0))
				expect(world.seatOf(player)).never.toBeNil()
				map.setRoads({ Bridges = {}, Profiles = {} }) -- 새 계획: 다리 없음
				checkAt(world, vehicle, Vector3.new(START.X, groundY + 129.5, 0))
				expect(forced(world).Height).toBe(1)
				expect(world.seatOf(player)).toBeNil()
			end
		)
	end)

	t.describe("위반 → 강제 정지", function()
		t.test(
			"연속 ViolationTicks 번 속도 한도를 넘으면 되돌리고(마지막 정상 위치) 속도 0, 운전자를 내리고 운전석을 잠근다",
			function()
				local world = newWorld()
				local player, vehicle, limit = driving(world)
				local exits = {}
				world.Vehicle.Exited:Connect(function(...)
					table.insert(exits, { ... })
				end)
				local jump = START + Vector3.new(limit * world.cfg.Check.StallAllowanceSeconds * 4, 0, 0)
				vehicle.PrimaryPart.AssemblyLinearVelocity = Vector3.new(200, 0, 0)
				for tick = 1, world.cfg.Check.ViolationTicks - 1 do
					checkAt(world, vehicle, jump)
					expect(world.seatOf(player)).never.toBeNil() -- 아직 연속 횟수 미만
					expect(forced(world).Speed).toBeNil()
					expect(tick).toBeGreaterThan(0)
				end
				checkAt(world, vehicle, jump)
				expect(forced(world).Speed).toBe(1)
				local position = vehicle:GetPivot().Position
				expect(position.X).toBeNear(START.X, 1e-6) -- 마지막 정상 위치(앉은 순간)로 되돌림
				expect(vehicle.PrimaryPart.AssemblyLinearVelocity.Magnitude).toBe(0)
				expect(world.seatOf(player)).toBeNil()
				expect(exits[1][4]).toBe("Check")
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil()
				expect(vehicle:GetAttribute("VehicleDriver")).toBeNil()
				expect(world.warned("강제 정지")).toBe(true)
			end
		)

		t.test(
			"강제 정지된 운전자는 ForcedLockSeconds 동안 운전석에 못 앉고(승객석은 재탑승 잠금만), 지나면 다시 앉는다",
			function()
				local world = newWorld()
				local player, vehicle = driving(world)
				vehicle:PivotTo(CFrame.new(START + Vector3.new(1e5, 0, 0)))
				for _ = 1, world.cfg.Check.ViolationTicks do
					world.step(world.cfg.Check.CheckInterval)
				end
				expect(forced(world).Speed).toBe(1)
				world.moveCharacter(player.Character, START + Vector3.new(0, 2.5, 0))
				world.step(world.cfg.Board.ReseatLockSeconds + 0.5) -- 재탑승 잠금은 풀렸지만 운전 잠금은 남아 있다
				world.triggerSeat(player, vehicle:FindFirstChild("SeatDriver"))
				expect(world.seatOf(player)).toBeNil()
				expect(world.Vehicle.getCounters().BoardRejected.Locked).toBe(1)
				world.triggerSeat(player, vehicle:FindFirstChild("SeatP1"))
				expect(world.seatOf(player)).never.toBeNil()
				world.leaveSeat(player)
				world.step(world.cfg.Check.ForcedLockSeconds)
				world.triggerSeat(player, vehicle:FindFirstChild("SeatDriver"))
				expect(world.seatOf(player)).toBe(vehicle:FindFirstChild("SeatDriver"))
			end
		)

		t.test("지면 위 높이 한도를 넘으면 즉시(한 번의 점검) 정지한다", function()
			local world = newWorld()
			local player, vehicle = driving(world)
			local groundY = world.fakes.MapService.getGroundY()
			checkAt(world, vehicle, Vector3.new(START.X, groundY + world.cfg.Check.MaxHeightAboveGround - 1, START.Z))
			expect(world.seatOf(player)).never.toBeNil()
			checkAt(world, vehicle, Vector3.new(START.X, groundY + world.cfg.Check.MaxHeightAboveGround + 1, START.Z))
			expect(forced(world).Height).toBe(1)
			expect(world.seatOf(player)).toBeNil()
			expect(vehicle:GetPivot().Position.Y).toBeLessThan(groundY + world.cfg.Check.MaxHeightAboveGround - 0.5)
		end)

		t.test(
			"위치가 유한하지 않으면(Invalid) 즉시 정지한다: 되돌릴 수 없는 차량은 제거하고 운전자는 마지막 정상 위치 위에 내려놓는다",
			function()
				local world = newWorld()
				local player, vehicle = driving(world)
				local despawned = {}
				world.Vehicle.Despawned:Connect(function(...)
					table.insert(despawned, { ... })
				end)
				checkAt(world, vehicle, Vector3.new(0 / 0, 22, 0))
				expect(forced(world).Invalid).toBe(1)
				expect(world.seatOf(player)).toBeNil()
				local root = player.Character:FindFirstChild("HumanoidRootPart").Position
				expect(root.X).toBeNear(START.X, 1e-6)
				expect(root.Y).toBeGreaterThan(START.Y)
				expect(world.isDestroyed(vehicle)).toBe(true)
				expect(despawned[1][3]).toBe("Server")
				expect(world.Vehicle.getCounters().Live).toBe(0)
			end
		)

		t.test("StopOnViolation = false 이면 되돌림·속도 0 은 하지 않고 운전자만 내린다", function()
			local world = newWorld(function(section)
				section.Check.StopOnViolation = false
			end)
			local player, vehicle = driving(world)
			local far = Vector3.new(
				START.X,
				world.fakes.MapService.getGroundY() + world.cfg.Check.MaxHeightAboveGround + 50,
				START.Z
			)
			vehicle.PrimaryPart.AssemblyLinearVelocity = Vector3.new(0, 0, 40)
			checkAt(world, vehicle, far)
			expect(forced(world).Height).toBe(1)
			expect(world.seatOf(player)).toBeNil()
			expect(vehicle:GetPivot().Position.Y).toBeNear(far.Y, 1e-6)
			expect(vehicle.PrimaryPart.AssemblyLinearVelocity.Z).toBe(40)
		end)

		t.test(
			"정지 뒤 다시 앉으면 점검은 새 위치에서 새로 시작한다(예전 위반이 남지 않는다)",
			function()
				local world = newWorld()
				local player, vehicle, limit = driving(world)
				vehicle:PivotTo(CFrame.new(START + Vector3.new(1e5, 0, 0)))
				for _ = 1, world.cfg.Check.ViolationTicks do
					world.step(world.cfg.Check.CheckInterval)
				end
				expect(world.seatOf(player)).toBeNil()
				world.step(world.cfg.Check.ForcedLockSeconds + 1)
				world.moveCharacter(player.Character, START + Vector3.new(0, 2.5, 0))
				world.triggerSeat(player, vehicle:FindFirstChild("SeatDriver"))
				expect(world.seatOf(player)).never.toBeNil()
				local perCheck = limit * 0.5 * world.cfg.Check.CheckInterval
				for index = 1, 6 do
					checkAt(world, vehicle, START + Vector3.new(perCheck * index, 0, 0))
				end
				expect(world.seatOf(player)).never.toBeNil()
				expect(forced(world).Speed).toBe(1)
			end
		)
	end)
end
