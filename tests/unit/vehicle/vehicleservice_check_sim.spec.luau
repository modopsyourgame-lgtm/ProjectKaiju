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
