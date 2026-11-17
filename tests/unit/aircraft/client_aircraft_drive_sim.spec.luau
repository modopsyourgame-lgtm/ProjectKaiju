--!nonstrict
-- 6c단계 항공기 조종(Controllers/AircraftDriveController) 시뮬레이션 스펙. 계약: docs/stages/stage-6c.md §3.1·§3.8·§9.2, 결정 D-158~D-161.
-- 사양: "PC 와 모바일 모두 지원." "서버 권한"(이동은 클라이언트 물리 — 서버가 위치·속도를 따로 점검한다). 진짜 컨트롤러·순수 규칙(AircraftDrive)을 ClientWorld(opts.aircraft)의 가짜 Roblox 세계에서 실행한다.
--   물리는 world.integrateAircraft(제약 속도 × 시간의 단순 적분)로 흉내 낸다.
-- 확인하는 것: 항공기 운전석에서만 제약 생성(승객석·지상 차량·괴수·태그 없음·파괴된 차량은 없음)·제약 속성·입력(VehicleSeat / MoveDirection / 키 / 터치) → 속도·자세(AircraftDrive.step 그대로)·
--   실제 속도로 상태 다시 맞추기·지면 프로브 Raycast(지상 모드·제외 목록)·맵 가장자리·최고 고도·Space·LeftControl 키 먹기(바인딩·해제)·내리면/사망/파괴/진영 변경/Destroy/캐릭터 교체 시 정리·멱등·Heartbeat 연결 수.
-- 확인하지 못하는 것: 실제 물리(중력·양력·충돌)·실제 VehicleSeat 입력 채움·ContextActionService 가 실제 엔진에서 기본 점프를 막는지·네트워크 소유권 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local AircraftConfig = t.load("shared/Config/Aircraft")
	local MapConfig = t.load("shared/Config/Map")

	local FIGHTER, HELI, TANK = "Mil_Fighter_T1", "Mil_Heli_T1", "Mil_Tank_T1"
	local CLIENT = AircraftConfig.Client
	local FIGHTER_STATS, HELI_STATS = AircraftConfig.Stats[FIGHTER], AircraftConfig.Stats[HELI]
	local TICK = 0.1
	local GROUND = MapConfig.GroundY
	local SINK = CLIENT.SinkActionName

	-- 항공 조종 컨트롤러가 든 세계 + 내 캐릭터(군인) + 항공기 하나(앉지는 않았다). o.vehicleId·o.faction·o.config·o.model(addVehicleModel 옵션)
	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "AircraftDriveController" },
			aircraft = true,
			config = function(config)
				config.DesktopControls.Enabled = false
				if o.config then
					o.config(config)
				end
			end,
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = o.faction or "Military", position = Vector3.new(0, 50, 0) })
		local model, seats =
			world.addVehicleModel(o.vehicleId or FIGHTER, o.model or { position = Vector3.new(0, GROUND + 100, 0) })
		return world, model, seats
	end

	local function sit(world, seats, name)
		world.seatLocal(seats[name or "SeatDriver"])
	end

	local function linearOf(world)
		return world.liveInstances("LinearVelocity")[1]
	end

	local function alignOf(world)
		return world.liveInstances("AlignOrientation")[1]
	end

	local function constraintCount(world)
		local attachments = 0
		for _, instance in world.liveInstances("Attachment") do
			if instance.Name == "AircraftAttachment" then -- 차량 모델의 Muzzle 같은 다른 Attachment 는 세지 않는다
				attachments += 1
			end
		end
		return world.liveCount("LinearVelocity") + world.liveCount("AlignOrientation") + attachments
	end

	local function controller(world)
		return world.controllers.AircraftDriveController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-6)
		expect(vector.Y).toBeNear(y, epsilon or 1e-6)
		expect(vector.Z).toBeNear(z, epsilon or 1e-6)
	end

	-- 흐르는 시간 동안 매 틱 컨트롤러가 제약을 쓰고(step) 단순 물리가 그대로 따라간다(integrateAircraft)
	local function run(world, model, seconds)
		for _ = 1, math.floor(seconds / TICK + 0.5) do
			world.step(TICK)
			world.integrateAircraft(model, TICK)
		end
	end

	-- 같은 입력으로 순수 규칙을 한 걸음 돌린 기대값(제약 초깃값이 아니라 컨트롤러가 첫 프레임에 쓰는 값)
	local function expected(flightModel, stats, state, input, ctx, scale)
		local _, output = AircraftDrive.step(AircraftConfig, flightModel, stats, scale, state, input, ctx, TICK)
		return output
	end

	t.describe("제약을 만드는 조건: 항공기 운전석에서만", function()
		t.test(
			"앉기 전에는 제약도 Heartbeat 도 키 바인딩도 없다. 서버에 요청도 보내지 않는다",
			function()
				local world = buildWorld()
				expect(constraintCount(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				expect(#world.actionBindings()).toBe(0)
				expect(#world.requests).toBe(0)
				expect(controller(world).getFlightInfo()).toBeNil()
			end
		)

		for _, case in { { FIGHTER, "FixedWing" }, { HELI, "Rotary" } } do
			t.test(
				case[1]
					.. " 운전석에 앉으면 로컬 Attachment·LinearVelocity(Vector)·AlignOrientation 이 붙는다",
				function()
					local world, model, seats = buildWorld({ vehicleId = case[1] })
					sit(world, seats)
					local linear, align = linearOf(world), alignOf(world)
					local attachment = model.PrimaryPart:FindFirstChild("AircraftAttachment")
					expect(attachment).never.toBeNil()
					expect(world.liveCount("LinearVelocity")).toBe(1)
					expect(world.liveCount("AlignOrientation")).toBe(1)
					expect(linear.Parent).toBe(model.PrimaryPart)
					expect(align.Parent).toBe(model.PrimaryPart)
					expect(linear.Attachment0).toBe(attachment)
					expect(align.Attachment0).toBe(attachment)
					expect(linear.RelativeTo).toBe("ActuatorRelativeTo.World")
					expect(linear.VelocityConstraintMode).toBe("VelocityConstraintMode.Vector")
					expect(linear.ForceLimitMode).toBe("ForceLimitMode.Magnitude")
					expect(linear.MaxForce).toBe(CLIENT.VelocityMaxForce)
					expect(align.Mode).toBe("OrientationAlignmentMode.OneAttachment")
					expect(align.RigidityEnabled).toBe(false)
					expect(align.MaxTorque).toBe(CLIENT.AlignMaxTorque)
					expect(align.Responsiveness).toBe(CLIENT.AlignResponsiveness)
					expect(controller(world).getState().FlightModel).toBe(case[2])
					expect(world.heartbeatCount()).toBe(1)
					noProblems(world)
				end
			)
		end

		t.test(
			"같은 좌석에 다시 앉아도(같은 상태 알림 반복) 제약·바인딩은 한 벌뿐이다(멱등)",
			function()
				local world, _, seats = buildWorld()
				sit(world, seats)
				sit(world, seats)
				world.setAttr("Faction", "Military")
				world.setAttr("SpawnPhase", "Alive")
				expect(constraintCount(world)).toBe(3)
				expect(#world.actionBindings()).toBe(1)
				expect(world.heartbeatCount()).toBe(1)
			end
		)

		t.test(
			"승객석·지상 차량·괴수 진영·Tag.Vehicle 없는 좌석·Stats 없는 항공기·파괴된 차량은 제약이 없다",
			function()
				local world, _, seats = buildWorld({ vehicleId = HELI })
				sit(world, seats, "SeatP1")
				expect(constraintCount(world)).toBe(0)
				expect(#world.actionBindings()).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				local _, tankSeats = world.addVehicleModel(TANK, { position = Vector3.new(50, 10, 0) })
				sit(world, tankSeats)
				expect(constraintCount(world)).toBe(0)
				local _, untagged =
					world.addVehicleModel(FIGHTER, { position = Vector3.new(90, 10, 0), tagged = false })
				sit(world, untagged)
				expect(constraintCount(world)).toBe(0)
				local _, dead = world.addVehicleModel(FIGHTER, { position = Vector3.new(130, 10, 0), health = 0 })
				sit(world, dead)
				expect(constraintCount(world)).toBe(0)
				local monsterWorld, _, monsterSeats = buildWorld({ faction = "Monster" })
				sit(monsterWorld, monsterSeats)
				expect(constraintCount(monsterWorld)).toBe(0)
				expect(#monsterWorld.actionBindings()).toBe(0)

				local noStats = ClientWorld.new({
					controllers = { "AircraftDriveController" },
					aircraft = true,
					config = function(config)
						config.Aircraft.Stats[FIGHTER] = nil
					end,
				})
				noStats.boot()
				noStats.addLocalHuman({ faction = "Military", position = Vector3.new(0, 50, 0) })
				local _, noStatsSeats = noStats.addVehicleModel(FIGHTER, { position = Vector3.new(0, 120, 0) })
				sit(noStats, noStatsSeats)
				expect(constraintCount(noStats)).toBe(0)
			end
		)

		t.test(
			"앉는 순간 목표 자세·속도는 기체의 실제 자세·속도다(방위·기수·기울임을 뒤틀지 않는다)",
			function()
				local world, model, seats = buildWorld()
				local CFrame = MapWorld.CFrame
				local frame = CFrame.new(0, GROUND + 100, 0)
					* CFrame.Angles(0, math.rad(30), 0)
					* CFrame.Angles(math.rad(20), 0, 0)
					* CFrame.Angles(0, 0, math.rad(-15)) -- 방위 30°·기수 20° 위·오른쪽 날개 15° 아래
				world.setVehicleCFrame(model, frame)
				world.setAssemblyVelocity(model, Vector3.new(0, 5, -80))
				sit(world, seats)
				local target = alignOf(world).CFrame
				near(target.LookVector, frame.LookVector.X, frame.LookVector.Y, frame.LookVector.Z, 1e-9)
				near(target.RightVector, frame.RightVector.X, frame.RightVector.Y, frame.RightVector.Z, 1e-9)
				near(target.UpVector, frame.UpVector.X, frame.UpVector.Y, frame.UpVector.Z, 1e-9)
				near(linearOf(world).VectorVelocity, 0, 5, -80) -- 앉은 순간 속도를 멈춰 세우지 않는다
			end
		)

		t.test(
			"다른 항공기로 갈아타면 제약이 새 기체로 옮겨지고 바인딩은 한 벌이다",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				local other, otherSeats = world.addVehicleModel(HELI, { position = Vector3.new(60, GROUND + 100, 0) })
				sit(world, otherSeats)
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(linearOf(world).Parent).toBe(other.PrimaryPart)
				expect(model.PrimaryPart:FindFirstChild("AircraftAttachment")).toBeNil()
				expect(#world.actionBindings()).toBe(1)
				expect(controller(world).getState().FlightModel).toBe("Rotary")
			end
		)
	end)

	t.describe("입력 → 속도·자세(AircraftDrive.step 을 그대로 따른다)", function()
		t.test(
			"전투기 지상 활주: 첫 틱 속도 = Acceleration × dt, 앞(-Z)으로 가고 기수는 안 든다",
			function()
				local world, model, seats = buildWorld({ model = { position = Vector3.new(0, GROUND + 2.5, 0) } })
				world.setGround(GROUND)
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				local halfHeight = model.PrimaryPart.Size.Y / 2
				local want = expected(
					"FixedWing",
					FIGHTER_STATS,
					AircraftDrive.newState("FixedWing", 0, 0, 0, 0),
					{ Throttle = 1, Steer = 0, Lift = 0 },
					{ Clearance = 1, Altitude = 2.5 - halfHeight, X = 0, Z = 0, Half = MapConfig.Size / 2 }
				)
				expect(want.Grounded).toBe(true)
				expect(want.Speed).toBeNear(FIGHTER_STATS.Acceleration * TICK, 1e-9)
				near(linearOf(world).VectorVelocity, 0, 0, -want.Speed, 1e-9)
				local info = controller(world).getFlightInfo()
				expect(info.Grounded).toBe(true)
				expect(info.FlightModel).toBe("FixedWing")
				expect(info.Speed).toBeNear(want.Speed, 1e-9)
				expect(info.Altitude).toBeNear(1, 1e-6) -- 몸체 바닥이 지면 위 1
			end
		)

		t.test(
			"전투기 공중: 입력이 없으면 속도 유지, 오른쪽 입력은 방위를 줄이고(오른쪽 = +X 로 돈다) 기울인다",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				world.step(TICK)
				near(linearOf(world).VectorVelocity, 0, 0, -150, 1e-6)
				expect(controller(world).getFlightInfo().Grounded).toBe(false)
				world.setSteer(seats.SeatDriver, 1)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				world.step(TICK)
				local look = alignOf(world).CFrame.LookVector
				expect(look.X > 0).toBe(true) -- 오른쪽으로 돌았다
				expect(look.Z < 0).toBe(true)
				expect(alignOf(world).CFrame.RightVector.Y < 0).toBe(true) -- 오른쪽 날개가 내려간다(roll 양수 = -Z 회전)
				expect(linearOf(world).VectorVelocity.X > 0).toBe(true)
			end
		)

		t.test(
			"상승 키(Space)는 기수를 올리고 하강 키(LeftControl)는 내린다. 터치 버튼도 같다",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				world.keyDown("Space")
				world.step(TICK)
				expect(linearOf(world).VectorVelocity.Y > 0).toBe(true)
				expect(alignOf(world).CFrame.LookVector.Y > 0).toBe(true)
				world.keyUp("Space")
				world.keyDown("LeftControl")
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				world.step(TICK * 3)
				expect(linearOf(world).VectorVelocity.Y < 0).toBe(true)
				world.keyUp("LeftControl")
				-- 터치 버튼: setTouchLift(+1) = 키와 같다
				local touchWorld, touchModel, touchSeats = buildWorld()
				sit(touchWorld, touchSeats)
				touchWorld.setAssemblyVelocity(touchModel, Vector3.new(0, 0, -150))
				controller(touchWorld).setTouchLift(1)
				touchWorld.step(TICK)
				expect(touchWorld.liveInstances("LinearVelocity")[1].VectorVelocity.Y > 0).toBe(true)
				controller(touchWorld).setTouchLift(0 / 0) -- 비정상 값은 0
				expect(controller(touchWorld).getState().TouchLift).toBe(0)
			end
		)

		t.test("글자 입력(채팅) 중에는 상승·하강 키를 읽지 않는다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
			world.keyDown("Space")
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.step(TICK)
			near(linearOf(world).VectorVelocity, 0, 0, -150, 1e-6)
		end)

		t.test(
			"헬기: 전진 가속·상승 키 수직 가속·입력을 놓으면 수평으로 감속하며 서서히 침하",
			function()
				local world, model, seats = buildWorld({ vehicleId = HELI })
				sit(world, seats)
				controller(world).setTouchRotary("Right", 0, -1)
				world.keyDown("LeftShift")
				run(world, model, TICK)
				near(
					linearOf(world).VectorVelocity,
					0,
					HELI_STATS.VerticalAcceleration * TICK,
					-HELI_STATS.Acceleration * TICK,
					1e-9
				)
				controller(world).setTouchRotary("Right", 0, 0)
				world.keyUp("LeftShift")
				run(world, model, 5)
				near(linearOf(world).VectorVelocity, 0, -world.config.Helicopter.IdleSinkSpeed, 0, 1e-9)
				expect(controller(world).getFlightInfo().Speed).toBeNear(world.config.Helicopter.IdleSinkSpeed, 1e-9)
			end
		)

		t.test(
			"헬기 방위 회전: 오른쪽 입력은 방위를 줄인다. 데드존 아래의 입력은 0 이다",
			function()
				local world, model, seats = buildWorld({ vehicleId = HELI })
				sit(world, seats)
				controller(world).setTouchRotary("Left", CLIENT.InputDeadzone / 2, 0)
				controller(world).setTouchRotary("Right", 0, -CLIENT.InputDeadzone / 2)
				run(world, model, TICK)
				near(linearOf(world).VectorVelocity, 0, -world.config.Helicopter.IdleSinkSpeed, 0, 1e-9)
				near(alignOf(world).CFrame.LookVector, 0, 0, -1, 1e-9)
				controller(world).setTouchRotary("Left", 1, 0)
				run(world, model, TICK)
				expect(alignOf(world).CFrame.LookVector.X > 0).toBe(true)
			end
		)

		t.test("돌아선 기체는 돌아선 앞쪽으로 난다(매 프레임 PrimaryPart 의 앞 방향)", function()
			local world, model, seats =
				buildWorld({ vehicleId = HELI, model = { position = Vector3.new(0, 120, 0), yaw = 90 } })
			sit(world, seats)
			controller(world).setTouchRotary("Right", 0, -1)
			run(world, model, TICK)
			near(
				linearOf(world).VectorVelocity,
				-HELI_STATS.Acceleration * TICK,
				-world.config.Helicopter.IdleSinkSpeed,
				0,
				1e-9
			) -- yaw 90 = 서쪽(-X)을 본다
		end)

		t.test(
			"헬기 조작은 MoveDirection·카메라에 영향받지 않고 두 스틱 축을 따른다",
			function()
				local useMoveDirection = function(config)
					config.Vehicle.Client.InputSource = "MoveDirection"
				end
				local world, model, seats = buildWorld({ vehicleId = HELI, config = useMoveDirection })
				sit(world, seats)
				controller(world).setTouchRotary("Right", 0, -1)
				world.setMoveDirection(Vector3.new(0, 0, -1))
				run(world, model, TICK)
				near(
					linearOf(world).VectorVelocity,
					0,
					-world.config.Helicopter.IdleSinkSpeed,
					-HELI_STATS.Acceleration * TICK,
					1e-9
				)
				world.setMoveDirection(Vector3.new(1, 0, 0))
				controller(world).setTouchRotary("Left", 1, 0)
				run(world, model, TICK)
				expect(alignOf(world).CFrame.LookVector.X > 0).toBe(true)
			end
		)

		t.test(
			"벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다(매 프레임 실제 속도에서 다시 시작)",
			function()
				local world, model, seats = buildWorld({ vehicleId = HELI })
				sit(world, seats)
				controller(world).setTouchRotary("Right", 0, -1)
				run(world, model, 2)
				expect(-linearOf(world).VectorVelocity.Z > HELI_STATS.Acceleration * TICK * 2).toBe(true)
				for _ = 1, 10 do
					world.setAssemblyVelocity(model, Vector3.zero) -- 막혔다
					world.step(TICK)
				end
				near(
					linearOf(world).VectorVelocity,
					0,
					-world.config.Helicopter.IdleSinkSpeed,
					-HELI_STATS.Acceleration * TICK,
					1e-9
				)
			end
		)

		t.test("차량 Attribute VehicleSpeedScale 을 곱한다: 헬기 최고 속도 = MaxSpeed × 배율", function()
			local world, model, seats =
				buildWorld({ vehicleId = HELI, model = { position = Vector3.new(0, 120, 0), speedScale = 0.5 } })
			sit(world, seats)
			controller(world).setTouchRotary("Right", 0, -1)
			run(world, model, 4) -- 정지에서 최고 속도(MaxSpeed × 0.5 = 47.5)까지 약 1.4 초
			expect(-linearOf(world).VectorVelocity.Z).toBeNear(HELI_STATS.MaxSpeed * 0.5, 1e-6)
		end)
	end)

	t.describe("지면 프로브 · 맵 가장자리 · 최고 고도", function()
		t.test(
			"지면이 가까우면 지상 모드, 프로브 거리 밖이면 공중. 레이는 프레임마다 한 번이고 차량과 내 캐릭터를 뺀다",
			function()
				local world, model, seats = buildWorld({ model = { position = Vector3.new(0, GROUND + 2.5, 0) } })
				world.setGround(GROUND)
				sit(world, seats)
				world.step(TICK)
				expect(#world.raycastCalls).toBe(1)
				local call = world.raycastCalls[1]
				local halfHeight = model.PrimaryPart.Size.Y / 2
				near(call.Direction, 0, -(halfHeight + CLIENT.GroundProbeDistance), 0)
				near(call.Origin, 0, GROUND + 2.5, 0)
				expect(controller(world).getFlightInfo().Grounded).toBe(true)
				local filter = world.raycastCalls[1].Filter
				expect(table.find(filter, model) ~= nil).toBe(true)
				expect(table.find(filter, world.player.Character) ~= nil).toBe(true)
				world.step(TICK)
				expect(#world.raycastCalls).toBe(2)
				-- 프로브 거리 밖(지면 아래로 멀다): 못 맞으면 공중
				world.setVehicleCFrame(model, MapWorld.CFrame.new(0, GROUND + 2.5 + CLIENT.GroundProbeDistance + 20, 0))
				world.step(TICK)
				expect(controller(world).getFlightInfo().Grounded).toBe(false)
			end
		)

		t.test(
			"승객 캐릭터도 프로브에서 빠진다(차량 Model 의 자식이 아니라 따로 있다)",
			function()
				local world, model, seats = buildWorld({ vehicleId = HELI })
				world.setGround(GROUND)
				sit(world, seats)
				local passenger = world.newInstance("Model")
				local humanoid = world.newInstance("Humanoid")
				humanoid.Parent = passenger
				passenger.Parent = world.workspace
				seats.SeatP1.Occupant = humanoid
				world.step(TICK)
				local filter = world.raycastCalls[1].Filter
				expect(table.find(filter, passenger) ~= nil).toBe(true)
				expect(table.find(filter, model) ~= nil).toBe(true)
			end
		)

		t.test("지상 모드에서 헬기는 하강 키를 눌러도 땅에 박지 않는다", function()
			local world, model, seats =
				buildWorld({ vehicleId = HELI, model = { position = Vector3.new(0, GROUND + 3, 0) } })
			world.setGround(GROUND)
			sit(world, seats)
			world.keyDown("LeftControl")
			run(world, model, 1)
			expect(linearOf(world).VectorVelocity.Y >= 0).toBe(true)
			expect(controller(world).getFlightInfo().Grounded).toBe(true)
		end)

		-- D-377 2단계 높이 지형: 지면 접촉·이착륙 판정은 아래로 쏘는 지면 프로브(Raycast)가 정하고, 고도는 GroundY 고정 기준면에서 잰다.
		-- 공군기지 활주로는 GroundY 위 8, 서북 고지 기지는 176이라 평지 GroundY 를 가정하면 안 된다.
		for _, elevation in { 8, 176 } do
			t.test(
				"높이 지형: 활주로 윗면이 GroundY 위 "
					.. elevation
					.. " 이어도 지면 프로브로 지상 판정하고(하강 키로 박지 않는다) 고도는 GroundY 기준면 대비다",
				function()
					local top = GROUND + elevation
					local world, model, seats =
						buildWorld({ vehicleId = HELI, model = { position = Vector3.new(0, top + 3, 0) } })
					world.setGround(top)
					sit(world, seats)
					world.keyDown("LeftControl")
					run(world, model, 1)
					expect(linearOf(world).VectorVelocity.Y >= 0).toBe(true)
					local info = controller(world).getFlightInfo()
					expect(info.Grounded).toBe(true)
					local halfHeight = model.PrimaryPart.Size.Y / 2
					expect(info.Altitude).toBeNear(elevation + 3 - halfHeight, 1e-6) -- 기체 바닥 - GroundY(지형 위 높이가 아니다)
				end
			)
		end

		t.test(
			"높이 지형: 고지(지면 GroundY 위 176) 위에서도 최고 고도는 GroundY 기준면이라 거기서 멈춘다(지면 위 높이가 아니다)",
			function()
				local halfHeight = 2
				local world, model, seats = buildWorld({
					vehicleId = HELI,
					model = { position = Vector3.new(0, GROUND + AircraftConfig.Altitude.MaxHeight + halfHeight, 0) },
				})
				world.setGround(GROUND + 176)
				sit(world, seats)
				world.keyDown("LeftShift")
				run(world, model, 1)
				expect(linearOf(world).VectorVelocity.Y <= 0).toBe(true)
				expect(controller(world).getFlightInfo().Altitude).toBeNear(AircraftConfig.Altitude.MaxHeight, 1e-6)
			end
		)

		t.test(
			"맵 가장자리(EdgeMargin 안)에서는 바깥으로 향하는 수평 속도가 가장자리에서 0 으로 줄어든다. 안쪽·평행 성분은 그대로",
			function()
				local half = MapConfig.Size / 2
				local world, model, seats = buildWorld({
					vehicleId = HELI,
					model = { position = Vector3.new(half, 120, 0), yaw = -90 }, -- 가장자리(바깥 상한 0) 위에서 동쪽(+X)을 본다
				})
				sit(world, seats)
				controller(world).setTouchRotary("Right", 0, -1)
				run(world, model, TICK)
				near(linearOf(world).VectorVelocity, 0, -world.config.Helicopter.IdleSinkSpeed, 0, 1e-9) -- 바깥(+X)으로 가는 속도는 0
				controller(world).setTouchRotary("Right", 0, 1)
				run(world, model, TICK * 3)
				expect(linearOf(world).VectorVelocity.X < 0).toBe(true) -- 안쪽(후진 = -X)은 그대로
			end
		)

		t.test(
			"최고 고도(MaxHeight)에서 헬기는 더 오르지 못한다(지면 GroundY 대비 몸체 바닥 높이)",
			function()
				local halfHeight = 2
				local world, model, seats = buildWorld({
					vehicleId = HELI,
					model = { position = Vector3.new(0, GROUND + AircraftConfig.Altitude.MaxHeight + halfHeight, 0) },
				})
				sit(world, seats)
				world.keyDown("LeftShift")
				run(world, model, 1)
				expect(linearOf(world).VectorVelocity.Y <= 0).toBe(true)
				expect(controller(world).getFlightInfo().Altitude).toBeNear(AircraftConfig.Altitude.MaxHeight, 1e-6)
			end
		)
	end)

	t.describe("Space·LeftControl 키 먹기(기본 점프 = 좌석 하차 방지)", function()
		t.test(
			"운전 중 상승·하강 키가 ContextActionService 에 먹힌다(Sink). 다른 키는 아니다",
			function()
				local world, _, seats = buildWorld()
				sit(world, seats)
				local binding = world.actionBinding(SINK)
				expect(binding).never.toBeNil()
				expect(binding.Priority).toBe(CLIENT.SinkPriority)
				expect(binding.CreateTouchButton).toBe(false)
				expect(binding.Keys).toEqual({ "KeyCode.Space", "KeyCode.LeftControl" })
				expect(controller(world).getState().Sinking).toBe(true)
				local sunk, info = world.pressSunk("Space")
				expect(sunk).toBe(true)
				expect(info.Returned).toBe("ContextActionResult.Sink")
				expect(world.pressSunk("LeftControl")).toBe(true)
				expect(world.pressSunk("W")).toBe(false)
			end
		)

		t.test(
			"내리면 UnbindAction 으로 풀려 Space 는 다시 먹히지 않는다. 앉기 전에도 안 먹힌다",
			function()
				local world, _, seats = buildWorld()
				expect(world.pressSunk("Space")).toBe(false)
				sit(world, seats)
				world.unseatLocal()
				expect(#world.actionBindings()).toBe(0)
				expect(world.pressSunk("Space")).toBe(false)
				expect(world.actionUnbindCalls[1]).toEqual({ Name = SINK, Found = true })
				expect(controller(world).getState().Sinking).toBe(false)
			end
		)

		t.test("SinkJumpKeys = false 이면 키를 먹지 않는다(Studio 에서 Ascend 키를 바꿀 때)", function()
			local world, _, seats = buildWorld({
				config = function(config)
					config.Aircraft.Client.SinkJumpKeys = false
				end,
			})
			sit(world, seats)
			expect(#world.actionBindings()).toBe(0)
			expect(constraintCount(world)).toBe(3)
		end)
	end)

	t.describe("제약과 바인딩을 정리하는 순간", function()
		local function driving()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
			run(world, model, 1)
			expect(constraintCount(world)).toBe(3)
			expect(#world.actionBindings()).toBe(1)
			return world, model, seats
		end

		local function gone(world)
			expect(constraintCount(world)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			expect(#world.actionBindings()).toBe(0)
			expect(world.pressSunk("Space")).toBe(false)
			expect(controller(world).getFlightInfo()).toBeNil()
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

		t.test("기체가 파괴되면(VehicleHealth <= 0)", function()
			local world, model = driving()
			world.setVehicleAttr(model, "VehicleHealth", 0)
			gone(world)
		end)

		t.test("기체가 사라지면(Destroy) 다음 프레임에 Heartbeat 도 끝난다", function()
			local world, model = driving()
			model:Destroy()
			world.step(TICK)
			gone(world)
		end)

		t.test("캐릭터가 바뀌면(리스폰)·플레이어가 사라지면(Destroying)", function()
			local world = driving()
			world.addLocalHuman({ faction = "Military" })
			gone(world)
			local second = driving()
			second.player:Destroy()
			gone(second)
		end)

		t.test(
			"내렸다 다시 앉으면 새로 만들어지고 상태는 실제 자세·속도에서 다시 시작한다",
			function()
				local world, model, seats = driving()
				world.unseatLocal()
				gone(world)
				sit(world, seats)
				expect(constraintCount(world)).toBe(3)
				expect(world.heartbeatCount()).toBe(1)
				expect(#world.actionBindings()).toBe(1)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				world.step(TICK)
				near(linearOf(world).VectorVelocity, 0, 0, -150, 1e-6)
				controller(world).setTouchLift(1)
				world.unseatLocal()
				expect(controller(world).getState().TouchLift).toBe(0) -- 내리면 눌림도 풀린다
			end
		)
	end)
end
