--!nonstrict
-- 6a단계 지상 차량 주행(Controllers/VehicleDriveController) 시뮬레이션 스펙. 계약: docs/stages/stage-6a.md §3.9·§9.2, 결정 D-131·D-132.
-- 사양: "PC 와 모바일 모두 지원." 진짜 컨트롤러·순수 규칙(VehicleDrive)을 ClientWorld(opts.vehicle)의 가짜 Roblox 세계에서 실행한다.
--   물리는 world.integrateVehicle(제약 속도 × 시간의 단순 적분)로 흉내 낸다. 서버는 이 값을 믿지 않고 점검한다(서버 스펙의 몫).
-- 확인하는 것: 운전석에서만 제약 생성(승객석·괴수·태그 없음·Drive 표 없는 차량은 없음)·제약 속성(Plane 접선 축·MaxForce)·입력 → 속도·각속도(VehicleSeat 입력 / MoveDirection)·조향 부호·
--   가속 한도·벽에 막히면 가속이 이어지지 않음·Vector 모드·SpeedScale·내리면/사망/파괴/진영·단계 변경/차량 사라짐/캐릭터 교체 시 제약 파괴·멱등(중복 생성 없음)·Heartbeat 는 제약이 있는 동안만 하나.
-- 확인하지 못하는 것: 실제 물리(중력·마찰·충돌)·실제 VehicleSeat 입력 채움·네트워크 소유권 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local VehicleDrive = t.load("shared/Logic/VehicleDrive")

	local TANK, CIV, FIGHTER = Names.Item.Mil_Tank_T1, Names.Item.Civ_Vehicle_1, Names.Item.Mil_Fighter_T1
	local TANK_DRIVE = VehicleConfig.Stats[TANK].Drive
	local CLIENT = VehicleConfig.Client
	local TICK = 0.1

	-- 주행 컨트롤러가 든 세계 + 내 캐릭터(군인) + 차량(전차) 하나. 앉지는 않았다. o.faction·o.config·o.vehicleId·o.model
	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "VehicleDriveController" },
			vehicle = true,
			config = o.config,
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = o.faction or "Military", position = Vector3.new(0, 11, 0) })
		local model, seats = world.addVehicleModel(o.vehicleId or TANK, o.model or { position = Vector3.new(0, 10, 0) })
		return world, model, seats
	end

	local function sit(world, seats, name)
		world.seatLocal(seats[name or "SeatDriver"])
	end

	local function linearOf(world)
		return world.liveInstances("LinearVelocity")[1]
	end

	local function angularOf(world)
		return world.liveInstances("AngularVelocity")[1]
	end

	local function constraintCount(world)
		local attachments = 0
		for _, instance in world.liveInstances("Attachment") do
			if instance.Name == "DriveAttachment" then -- 차량 모델의 Muzzle 같은 다른 Attachment 는 세지 않는다
				attachments += 1
			end
		end
		return world.liveCount("LinearVelocity") + world.liveCount("AngularVelocity") + attachments
	end

	-- 흐르는 시간 동안 매 틱 컨트롤러가 제약을 쓰고(step) 단순 물리가 그대로 따라간다(integrateVehicle)
	local function run(world, model, seconds, o)
		for _ = 1, math.floor(seconds / TICK + 0.5) do
			world.step(TICK)
			world.integrateVehicle(model, TICK, o)
		end
	end

	-- 한 틱 뒤 평면 속도(월드 접선 축 X·Z)
	local function plane(world)
		local v = world.lastWrite(linearOf(world), "PlaneVelocity")
		return v.X, v.Y
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("제약을 만드는 조건: 운전석에서만", function()
		t.test("앉기 전에는 제약도 Heartbeat 도 없다. 요청(Net)도 보내지 않는다", function()
			local world = buildWorld()
			expect(constraintCount(world)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			expect(#world.requests).toBe(0)
		end)

		t.test(
			"운전석에 앉으면 PrimaryPart 에 DriveAttachment·LinearVelocity(Plane)·AngularVelocity 가 붙는다",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				local linear, angular = linearOf(world), angularOf(world)
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(world.liveCount("AngularVelocity")).toBe(1)
				local attachment = model.PrimaryPart:FindFirstChild("DriveAttachment")
				expect(attachment).never.toBeNil()
				expect(linear.Parent).toBe(model.PrimaryPart)
				expect(angular.Parent).toBe(model.PrimaryPart)
				expect(linear.Attachment0).toBe(attachment)
				expect(angular.Attachment0).toBe(attachment)
				expect(linear.RelativeTo).toBe("ActuatorRelativeTo.World")
				expect(linear.VelocityConstraintMode).toBe("VelocityConstraintMode.Plane")
				expect(linear.PrimaryTangentAxis).toBe(Vector3.xAxis)
				expect(linear.SecondaryTangentAxis).toBe(Vector3.zAxis)
				expect(linear.ForceLimitMode).toBe("ForceLimitMode.Magnitude")
				expect(linear.MaxForce).toBe(CLIENT.VelocityMaxForce)
				expect(angular.MaxTorque).toBe(CLIENT.AngularMaxTorque)
				expect(angular.RelativeTo).toBe("ActuatorRelativeTo.World")
				expect(world.heartbeatCount()).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"같은 좌석에 다시 앉아도(같은 상태 알림 반복) 제약은 한 벌뿐이다(멱등)",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				sit(world, seats)
				world.setAttr("Faction", "Military")
				world.setAttr("SpawnPhase", "Alive")
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(world.liveCount("AngularVelocity")).toBe(1)
				expect(model.PrimaryPart:FindFirstChild("DriveAttachment")).never.toBeNil()
				expect(constraintCount(world)).toBe(3)
				expect(world.heartbeatCount()).toBe(1)
			end
		)

		t.test("승객석에서는 제약이 없다(운전석에서 옮겨 앉으면 파괴된다)", function()
			local world, _, seats = buildWorld()
			sit(world, seats, "SeatP1")
			expect(constraintCount(world)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			sit(world, seats, "SeatDriver")
			expect(constraintCount(world)).toBe(3)
			sit(world, seats, "SeatP1")
			expect(constraintCount(world)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test("민간 차량·민간인도 운전할 수 있다(교차 탑승)", function()
			local world, _, seats = buildWorld({ faction = "Civilian", vehicleId = CIV })
			sit(world, seats)
			expect(world.liveCount("LinearVelocity")).toBe(1)
		end)

		t.test("괴수 진영이면 운전석에 있어도 제약이 없다", function()
			local world, _, seats = buildWorld({ faction = "Monster" })
			sit(world, seats)
			expect(constraintCount(world)).toBe(0)
		end)

		t.test(
			"Tag.Vehicle 이 없는 좌석·Drive 표가 없는 차량(항공·함선)·모르는 차량은 제약이 없다",
			function()
				local world, _, seats = buildWorld({ model = { tagged = false, position = Vector3.new(0, 10, 0) } })
				sit(world, seats)
				expect(constraintCount(world)).toBe(0)
				expect(VehicleConfig.Stats[FIGHTER].Drive).toBeNil() -- 전제: 6c 가 표를 더하기 전까지 항공기는 Drive 가 없다
				local air, airSeats = world.addVehicleModel(FIGHTER, { position = Vector3.new(50, 10, 0) })
				expect(air).never.toBeNil()
				sit(world, airSeats)
				expect(constraintCount(world)).toBe(0)
				local unknown, unknownSeats =
					world.addVehicleModel(TANK, { position = Vector3.new(90, 10, 0), attrs = { VehicleId = "Nope" } })
				expect(unknown).never.toBeNil()
				sit(world, unknownSeats)
				expect(constraintCount(world)).toBe(0)
			end
		)

		t.test("이미 부서진 차량(VehicleHealth 0)의 운전석에는 제약을 만들지 않는다", function()
			local world, _, seats = buildWorld({ model = { health = 0, position = Vector3.new(0, 10, 0) } })
			sit(world, seats)
			expect(constraintCount(world)).toBe(0)
		end)

		t.test("다른 차량으로 갈아타면 제약이 새 차량 PrimaryPart 로 옮겨진다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			local other, otherSeats = world.addVehicleModel(CIV, { position = Vector3.new(50, 10, 0) })
			sit(world, otherSeats)
			expect(world.liveCount("LinearVelocity")).toBe(1)
			expect(linearOf(world).Parent).toBe(other.PrimaryPart)
			expect(model.PrimaryPart:FindFirstChild("DriveAttachment")).toBeNil()
		end)
	end)

	t.describe("입력 → 속도·각속도(VehicleDrive.step 을 그대로 따른다)", function()
		t.test(
			"전진: 첫 틱 속도 = Acceleration × dt, 방향은 차량 앞(-Z), 수직 접선 성분은 쓰지 않는다",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				local expected = VehicleDrive.step(TANK_DRIVE, nil, { Speed = 0 }, { Throttle = 1, Steer = 0 }, TICK)
				local x, z = plane(world)
				expect(expected.Speed).toBeNear(TANK_DRIVE.Acceleration * TICK, 1e-9)
				expect(x).toBeNear(0, 1e-9)
				expect(z).toBeNear(-expected.Speed, 1e-9)
			end
		)

		t.test("계속 밀면 최고 속도(MaxSpeed)까지만 오르고 차량이 앞으로 나아간다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, 1)
			run(world, model, TANK_DRIVE.MaxSpeed / TANK_DRIVE.Acceleration + 2)
			local _, z = plane(world)
			expect(z).toBeNear(-TANK_DRIVE.MaxSpeed, 1e-6)
			expect(model.PrimaryPart.Position.Z < -50).toBe(true)
		end)

		t.test("후진 입력은 ReverseRatio 만큼의 최고 속도로 뒤(+Z)로 간다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, -1)
			run(world, model, 10)
			local _, z = plane(world)
			expect(z).toBeNear(TANK_DRIVE.MaxSpeed * TANK_DRIVE.ReverseRatio, 1e-6)
		end)

		t.test(
			"조향: 제자리 회전(전차 PivotTurn). 오른쪽 입력 = 음수 각속도(위에서 보아 시계 방향), 왼쪽 = 양수",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setSteer(seats.SeatDriver, 1)
				run(world, model, TICK)
				expect(world.lastWrite(angularOf(world), "AngularVelocity").Y).toBeNear(
					-math.rad(TANK_DRIVE.TurnRate),
					1e-9
				)
				world.setSteer(seats.SeatDriver, -0.5)
				run(world, model, TICK)
				expect(world.lastWrite(angularOf(world), "AngularVelocity").Y).toBeNear(
					math.rad(TANK_DRIVE.TurnRate) * 0.5,
					1e-9
				)
				world.setSteer(seats.SeatDriver, 0)
				run(world, model, TICK)
				expect(world.lastWrite(angularOf(world), "AngularVelocity").Y).toBe(0)
			end
		)

		t.test(
			"돌아선 차량은 돌아선 앞쪽으로 달린다(속도 방향은 매 프레임 PrimaryPart 의 LookVector)",
			function()
				local world, model, seats = buildWorld({ model = { position = Vector3.new(0, 10, 0), yaw = 90 } }) -- 서쪽(-X)을 본다
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				local x, z = plane(world)
				expect(x).toBeNear(-TANK_DRIVE.Acceleration * TICK, 1e-9)
				expect(z).toBeNear(0, 1e-9)
			end
		)

		t.test("데드존: 작은 입력(아날로그 잡음)은 0 으로 본다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, CLIENT.InputDeadzone / 2)
			world.setSteer(seats.SeatDriver, -CLIENT.InputDeadzone / 2)
			run(world, model, 1)
			local x, z = plane(world)
			expect(x).toBe(0)
			expect(z).toBe(0)
			expect(world.lastWrite(angularOf(world), "AngularVelocity").Y).toBe(0)
		end)

		t.test("입력을 놓으면 Deceleration 으로 서서히 서고 0 아래로 내려가지 않는다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, 1)
			run(world, model, 3)
			local _, before = plane(world)
			world.setThrottle(seats.SeatDriver, 0)
			run(world, model, TICK)
			local _, after = plane(world)
			expect(after).toBeNear(before + TANK_DRIVE.Deceleration * TICK, 1e-9)
			run(world, model, 10)
			local _, stopped = plane(world)
			expect(math.abs(stopped)).toBeNear(0, 1e-9)
		end)

		t.test(
			"벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다(매 프레임 실제 속도에서 다시 시작)",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 3)
				local _, free = plane(world)
				expect(-free > TANK_DRIVE.Acceleration * TICK * 3).toBe(true)
				run(world, model, 2, { blocked = true })
				local _, blocked = plane(world)
				expect(blocked).toBeNear(-TANK_DRIVE.Acceleration * TICK, 1e-9) -- 막힌 동안은 첫 틱 수준에 머문다
				run(world, model, 1)
				local _, freed = plane(world)
				expect(-freed > -blocked).toBe(true) -- 길이 열리면 다시 가속
			end
		)

		t.test(
			"차량 Attribute VehicleSpeedScale 을 곱한다(10단계 속도 개조): 최고 속도 = MaxSpeed × 배율",
			function()
				local world, model, seats =
					buildWorld({ model = { position = Vector3.new(0, 10, 0), speedScale = 0.5 } })
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 10)
				local _, z = plane(world)
				expect(z).toBeNear(-TANK_DRIVE.MaxSpeed * 0.5, 1e-6)
				world.setVehicleAttr(model, "VehicleSpeedScale", 2)
				run(world, model, 10)
				_, z = plane(world)
				expect(z).toBeNear(-TANK_DRIVE.MaxSpeed * 2, 1e-6)
			end
		)
	end)

	t.describe("입력 출처 · 제약 모드(Config.Vehicle.Client)", function()
		local function moveWorld()
			return buildWorld({
				config = function(config)
					config.Vehicle.Client.InputSource = "MoveDirection"
				end,
			})
		end

		t.test(
			"MoveDirection: 차량 앞(-Z)으로 밀면 전진, 오른쪽(+X)으로 밀면 오른쪽 조향, 좌석 입력은 무시한다",
			function()
				local world, model, seats = moveWorld()
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, -1) -- 좌석 입력은 이 모드에서 쓰지 않는다
				world.setMoveDirection(Vector3.new(0, 0, -1))
				run(world, model, TICK)
				local _, z = plane(world)
				expect(z).toBeNear(-TANK_DRIVE.Acceleration * TICK, 1e-9)
				world.setMoveDirection(Vector3.new(1, 0, 0))
				run(world, model, TICK)
				expect(world.lastWrite(angularOf(world), "AngularVelocity").Y < 0).toBe(true)
			end
		)

		t.test(
			"MoveDirection 은 차량 방향 기준으로 분해된다(차량이 돌아서 있으면 같은 밀기가 조향이 된다)",
			function()
				local world, model, seats = buildWorld({
					config = function(config)
						config.Vehicle.Client.InputSource = "MoveDirection"
					end,
					model = { position = Vector3.new(0, 10, 0), yaw = 90 }, -- 서쪽을 본다
				})
				sit(world, seats)
				world.setMoveDirection(Vector3.new(0, 0, -1)) -- 월드 북쪽 = 차량 기준 오른쪽
				run(world, model, TICK)
				expect(world.lastWrite(angularOf(world), "AngularVelocity").Y < 0).toBe(true)
			end
		)

		t.test(
			"ConstraintMode = Vector: VectorVelocity 에 수평 속도를 쓰고 수직은 실제 속도를 유지한다",
			function()
				local world, model, seats = buildWorld({
					config = function(config)
						config.Vehicle.Client.ConstraintMode = "Vector"
					end,
				})
				sit(world, seats)
				local linear = linearOf(world)
				expect(linear.VelocityConstraintMode).toBe("VelocityConstraintMode.Vector")
				expect(linear.VectorVelocity).toBe(Vector3.zero)
				world.setThrottle(seats.SeatDriver, 1)
				world.setAssemblyVelocity(model, Vector3.new(0, -7, 0))
				world.step(TICK)
				local v = world.lastWrite(linear, "VectorVelocity")
				expect(v.X).toBeNear(0, 1e-9)
				expect(v.Y).toBeNear(-7, 1e-9)
				expect(v.Z).toBeNear(-TANK_DRIVE.Acceleration * TICK, 1e-9)
			end
		)
	end)

	t.describe("제약을 파괴하는 순간", function()
		local function driving()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, 1)
			run(world, model, 1)
			expect(constraintCount(world)).toBe(3)
			return world, model, seats
		end

		local function gone(world)
			expect(constraintCount(world)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			noProblems(world)
		end

		t.test("내리면(SeatPart 변경)", function()
			local world = driving()
			world.unseatLocal()
			gone(world)
		end)

		t.test("사망(Humanoid 체력 0)", function()
			local world = driving()
			world.killHumanoid(world.localHumanoid())
			gone(world)
		end)

		t.test("스폰 단계가 Alive 가 아니게 되면", function()
			local world = driving()
			world.setPhase("Dead")
			gone(world)
		end)

		t.test("진영이 바뀌면(괴수 등)", function()
			local world = driving()
			world.setFaction("Monster")
			gone(world)
		end)

		t.test("차량이 파괴되면(VehicleHealth <= 0)", function()
			local world, model = driving()
			world.setVehicleAttr(model, "VehicleHealth", 0)
			gone(world)
		end)

		t.test("차량이 사라지면(Destroy) 다음 프레임에 Heartbeat 도 끝난다", function()
			local world, model = driving()
			model:Destroy()
			world.step(TICK)
			gone(world)
		end)

		t.test("캐릭터가 바뀌면(리스폰) 이전 캐릭터의 제약은 남지 않는다", function()
			local world = driving()
			world.addLocalHuman({ faction = "Military" })
			gone(world)
		end)

		t.test("플레이어가 사라지면(Destroying)", function()
			local world = driving()
			world.player:Destroy()
			gone(world)
		end)

		t.test(
			"내렸다 다시 앉으면 제약이 새로 만들어진다(상태는 0 속도에서 다시 시작)",
			function()
				local world, model, seats = driving()
				world.unseatLocal()
				gone(world)
				sit(world, seats)
				expect(constraintCount(world)).toBe(3)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				local _, z = plane(world)
				expect(z <= 0).toBe(true)
				expect(world.heartbeatCount()).toBe(1)
			end
		)
	end)
end
