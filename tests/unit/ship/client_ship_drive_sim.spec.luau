--!nonstrict
-- 7a단계 함선 조종(Controllers/ShipDriveController) 시뮬레이션 스펙. 계약: docs/stages/stage-7a.md §3.1·§3.8·§9.2, 결정 D-173~D-177.
-- 사양: "함선과 바다형 괴수는 바다와, 폭이 기준값 이상인 강 구간만 항행할 수 있다. 함선은 기준 미만 구간에 진입할 수 없다." · "PC 와 모바일 모두 지원." · "서버 권한"(이동은 클라이언트 물리 — 서버가 따로 점검한다).
-- 진짜 컨트롤러·순수 규칙(ShipDrive·NavPack)을 ClientWorld(opts.ship)의 가짜 Roblox 세계에서 실행한다. 물리는 world.integrateShip(제약 속도 × 시간의 단순 적분)으로 흉내 낸다.
-- 확인하는 것: 함선 운전석에서만 제약 생성(승객석·지상 차량·항공기·괴수·태그 없음·능력치 없음·파괴된 차량은 없음)·제약 속성·입력(VehicleSeat / MoveDirection / 데드존) → 속도·방위(ShipDrive.step 그대로)·
--   정지 중 선회·후진·실제 속도로 상태 다시 맞추기·VehicleSpeedScale·수면 유지(수직 속도)·해안 앞에서 전진 속도 0(후진·선회 허용)·막힘 문구 유지·마스크 없으면 막지 않음·
--   키 바인딩 없음(ContextActionService 호출 0)·내리면/사망/파괴/진영 변경/Destroy/캐릭터 교체 시 정리·멱등·Heartbeat 연결 수.
-- 확인하지 못하는 것: 실제 물리(부력·해저·충돌)·실제 VehicleSeat 입력 채움·AlignOrientation 이 따라가는 빠르기·네트워크 소유권 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local ShipWorld = require("../../support/ShipWorld")

return function(t)
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect
	local ShipDrive = t.load("shared/Logic/ShipDrive")
	local ShipConfig = t.load("shared/Config/Ship")
	local MapConfig = t.load("shared/Config/Map")
	local AssetVehicles = t.load("shared/Assets/Vehicles")

	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local TANK, FIGHTER = "Mil_Tank_T1", "Mil_Fighter_T1"
	local CLIENT = ShipConfig.Client
	local STATS = ShipConfig.Stats
	local TICK = 0.1
	local WATER_Y = MapConfig.GroundY - MapConfig.WaterDrop
	local STAND = ShipWorld.SEA_STAND
	local SEA_MIN_X = ShipWorld.SEA_MIN_X

	local function hullY(id, offset)
		return WATER_Y - STATS[id].Draft + AssetVehicles[id].Size[2] / 2 + (offset or 0)
	end

	local function halfLength(id)
		return AssetVehicles[id].Size[3] / 2
	end

	-- 함선 조종 컨트롤러가 든 세계 + 내 캐릭터(군인) + 함선 하나(앉지는 않았다). o.vehicleId·o.faction·o.config·o.model(addVehicleModel 옵션)·o.mapReady(기본 false)·o.aircraft
	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "ShipDriveController" },
			ship = true,
			aircraft = o.aircraft,
			config = o.config,
		})
		world.player.UserId = 7
		world.boot()
		if o.mapReady then
			world.setMapReady(true)
		end
		world.addLocalHuman({ faction = o.faction or "Military", position = Vector3.new(0, 50, 0) })
		local id = o.vehicleId or DESTROYER
		local model, seats = world.addVehicleModel(
			id,
			o.model or { position = Vector3.new(STAND.x, hullY(id), STAND.z), yaw = ShipWorld.SHIP_SPAWN_YAW }
		)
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
			if instance.Name == "ShipAttachment" then -- 차량 모델의 Muzzle 같은 다른 Attachment 는 세지 않는다
				attachments += 1
			end
		end
		return world.liveCount("LinearVelocity") + world.liveCount("AlignOrientation") + attachments
	end

	local function controller(world)
		return world.controllers.ShipDriveController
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

	-- 흐르는 시간 동안 매 틱 컨트롤러가 제약을 쓰고(step) 단순 물리가 그대로 따라간다(integrateShip)
	local function run(world, model, seconds)
		for _ = 1, math.floor(seconds / TICK + 0.5) do
			world.step(TICK)
			world.integrateShip(model, TICK)
		end
	end

	-- 같은 입력으로 순수 규칙을 한 걸음 돌린 기대값(컨트롤러가 첫 프레임에 쓰는 값). 항행 판정 없음(Navigable = nil)
	local function expected(id, yawDegrees, input, position, scale)
		local state = ShipDrive.newState(math.rad(yawDegrees), 0)
		local _, output = ShipDrive.step(ShipConfig, STATS[id], scale, state, input, {
			X = position.X,
			Z = position.Z,
			Y = position.Y,
			SurfaceY = hullY(id),
			HalfLength = halfLength(id),
		}, TICK)
		return output
	end

	t.describe("제약을 만드는 조건: 함선 운전석에서만", function()
		t.test(
			"앉기 전에는 제약도 Heartbeat 도 키 바인딩도 없다. 서버에 요청도 보내지 않는다",
			function()
				local world = buildWorld()
				expect(constraintCount(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				expect(#world.actionBindCalls).toBe(0)
				expect(#world.requests).toBe(0)
				expect(controller(world).getShipInfo()).toBeNil()
			end
		)

		for _, id in { DESTROYER, BATTLESHIP, CARRIER } do
			t.test(
				id
					.. " 운전석에 앉으면 로컬 Attachment·LinearVelocity(Vector)·AlignOrientation 이 붙는다",
				function()
					local world, model, seats = buildWorld({ vehicleId = id })
					sit(world, seats)
					local linear, align = linearOf(world), alignOf(world)
					local attachment = model.PrimaryPart:FindFirstChild("ShipAttachment")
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
					expect(world.heartbeatCount()).toBe(1)
					noProblems(world)
				end
			)
		end

		t.test(
			"키를 먹지 않는다: 앉아 있는 동안에도 ContextActionService 호출이 0 이고 Space 는 먹히지 않는다",
			function()
				local world, _, seats = buildWorld()
				sit(world, seats)
				world.step(TICK)
				expect(#world.actionBindCalls).toBe(0)
				expect(#world.actionBindings()).toBe(0)
				expect(world.pressSunk("Space")).toBe(false) -- 하차 = 기본 점프
				world.unseatLocal()
				expect(#world.actionBindCalls).toBe(0)
				expect(#world.actionUnbindCalls).toBe(0)
			end
		)

		t.test(
			"같은 좌석에 다시 앉아도(같은 상태 알림 반복) 제약은 한 벌뿐이다(멱등)",
			function()
				local world, _, seats = buildWorld()
				sit(world, seats)
				sit(world, seats)
				world.setAttr("Faction", "Military")
				world.setAttr("SpawnPhase", "Alive")
				expect(constraintCount(world)).toBe(3)
				expect(world.heartbeatCount()).toBe(1)
			end
		)

		t.test(
			"승객석·지상 차량·항공기·Tag.Vehicle 없는 좌석·능력치 없는 함선·파괴된 차량은 제약이 없다",
			function()
				local world, _, seats = buildWorld({ aircraft = true })
				sit(world, seats, "SeatP1")
				expect(constraintCount(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				local _, tankSeats = world.addVehicleModel(TANK, { position = Vector3.new(50, 10, 0) })
				sit(world, tankSeats)
				expect(constraintCount(world)).toBe(0)
				local _, jetSeats = world.addVehicleModel(FIGHTER, { position = Vector3.new(90, 120, 0) })
				sit(world, jetSeats)
				expect(constraintCount(world)).toBe(0)
				local _, untagged =
					world.addVehicleModel(DESTROYER, { position = Vector3.new(130, 10, 0), tagged = false })
				sit(world, untagged)
				expect(constraintCount(world)).toBe(0)
				local _, dead = world.addVehicleModel(DESTROYER, { position = Vector3.new(170, 10, 0), health = 0 })
				sit(world, dead)
				expect(constraintCount(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)

				local monsterWorld, _, monsterSeats = buildWorld({ faction = "Monster" })
				sit(monsterWorld, monsterSeats)
				expect(constraintCount(monsterWorld)).toBe(0)

				local noStats = buildWorld({
					config = function(config)
						config.Ship.Stats[DESTROYER] = nil
					end,
				})
				local _, noStatsSeats = noStats.addVehicleModel(DESTROYER, { position = Vector3.new(0, 10, 0) })
				sit(noStats, noStatsSeats)
				expect(constraintCount(noStats)).toBe(0)
			end
		)

		t.test(
			"앉는 순간 목표 방위·속도는 선체의 실제 방위·속도다(뒤틀거나 멈춰 세우지 않는다)",
			function()
				local world, model, seats = buildWorld()
				world.setVehicleCFrame(
					model,
					CFrame.new(STAND.x, hullY(DESTROYER), STAND.z) * CFrame.Angles(0, math.rad(30), 0)
				)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -20))
				sit(world, seats)
				local target = alignOf(world).CFrame
				near(target.LookVector, -math.sin(math.rad(30)), 0, -math.cos(math.rad(30)), 1e-9)
				near(linearOf(world).VectorVelocity, 0, 0, -20) -- 앉은 순간 속도를 멈춰 세우지 않는다
			end
		)

		t.test(
			"다른 함선으로 갈아타면 제약이 새 선체로 옮겨지고 Heartbeat 는 하나다",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				local other, otherSeats =
					world.addVehicleModel(BATTLESHIP, { position = Vector3.new(700, hullY(BATTLESHIP), 100) })
				sit(world, otherSeats)
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(linearOf(world).Parent).toBe(other.PrimaryPart)
				expect(model.PrimaryPart:FindFirstChild("ShipAttachment")).toBeNil()
				expect(world.heartbeatCount()).toBe(1)
			end
		)
	end)

	t.describe("입력 → 속도·방위(ShipDrive.step 을 그대로 따른다)", function()
		t.test(
			"전진: 첫 틱 속도 = Acceleration × dt, 앞(+X)으로 가고 수직 속도는 0(흘수선 위)",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				local want = expected(
					DESTROYER,
					270,
					{ Throttle = 1, Steer = 0 },
					Vector3.new(STAND.x, hullY(DESTROYER), STAND.z)
				)
				expect(want.Speed).toBeNear(STATS[DESTROYER].Acceleration * TICK, 1e-9)
				near(linearOf(world).VectorVelocity, want.Velocity.x, want.Velocity.y, want.Velocity.z, 1e-9)
				expect(linearOf(world).VectorVelocity.X > 0).toBe(true)
				expect(controller(world).getShipInfo().Speed).toBeNear(want.Speed, 1e-9)
				expect(controller(world).getShipInfo().Blocked).toBe(false)
			end
		)

		t.test("계속 밀면 최고 속도(MaxSpeed)까지 올라 그 이상은 안 간다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, 1)
			run(world, model, STATS[DESTROYER].MaxSpeed / STATS[DESTROYER].Acceleration + 2)
			expect(linearOf(world).VectorVelocity.X).toBeNear(STATS[DESTROYER].MaxSpeed, 1e-6)
			expect(model.PrimaryPart.Position.X > STAND.x + 100).toBe(true)
		end)

		t.test("후진은 ReverseRatio 만큼 느리게 뒤(-X)로 간다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, -1)
			run(world, model, 12)
			expect(linearOf(world).VectorVelocity.X).toBeNear(
				-STATS[DESTROYER].MaxSpeed * STATS[DESTROYER].ReverseRatio,
				1e-6
			)
		end)

		t.test(
			"오른쪽 입력은 방위를 줄인다(+X 를 보던 선체가 오른쪽 = +Z 로 돈다). 정지 중에도 느리게 돈다",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setSteer(seats.SeatDriver, 1)
				run(world, model, 1)
				local want = expected(DESTROYER, 270, { Throttle = 0, Steer = 1 }, model.PrimaryPart.Position)
				expect(want.YawRate < 0).toBe(true)
				local look = alignOf(world).CFrame.LookVector
				expect(look.X > 0 and look.Z > 0).toBe(true) -- +X 에서 +Z 쪽으로
				-- 정지 중 선회 각속도 = rad(TurnRate × StillTurnRatio)
				local stats = STATS[DESTROYER]
				local turned = math.atan2(look.Z, look.X)
				expect(turned).toBeNear(math.rad(stats.TurnRate * stats.StillTurnRatio) * 1, 1e-6)
				near(linearOf(world).VectorVelocity, 0, 0, 0, 1e-9) -- 속도는 그대로 0
			end
		)

		t.test("달리는 중 선회는 정지 중보다 빠르다(속력에 비례)", function()
			local still, stillModel, stillSeats = buildWorld()
			sit(still, stillSeats)
			still.setSteer(stillSeats.SeatDriver, 1)
			run(still, stillModel, 1)
			local moving, movingModel, movingSeats = buildWorld()
			sit(moving, movingSeats)
			moving.setThrottle(movingSeats.SeatDriver, 1)
			run(moving, movingModel, 8)
			moving.setSteer(movingSeats.SeatDriver, 1)
			run(moving, movingModel, 1)
			local function angle(world)
				local look = alignOf(world).CFrame.LookVector
				return math.abs(math.atan2(look.Z, look.X))
			end
			expect(angle(moving) > angle(still) * 1.5).toBe(true)
		end)

		t.test("데드존(InputDeadzone) 아래의 입력은 0 이다", function()
			local world, model, seats = buildWorld()
			sit(world, seats)
			world.setSteer(seats.SeatDriver, CLIENT.InputDeadzone / 2)
			world.setThrottle(seats.SeatDriver, CLIENT.InputDeadzone / 2)
			run(world, model, TICK)
			near(linearOf(world).VectorVelocity, 0, 0, 0, 1e-9)
			near(alignOf(world).CFrame.LookVector, 1, 0, 0, 1e-9)
		end)

		t.test(
			"MoveDirection 입력 모드: 선체 앞으로 밀면 전진, 오른쪽으로 밀면 오른쪽 선회(좌석 입력은 무시)",
			function()
				local world, model, seats = buildWorld({
					config = function(config)
						config.Vehicle.Client.InputSource = "MoveDirection"
					end,
				})
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, -1)
				world.setMoveDirection(Vector3.new(1, 0, 0)) -- 선체가 +X 를 본다
				run(world, model, TICK)
				near(linearOf(world).VectorVelocity, STATS[DESTROYER].Acceleration * TICK, 0, 0, 1e-9)
				world.setMoveDirection(Vector3.new(0, 0, 1)) -- 오른쪽(+Z)
				run(world, model, TICK)
				expect(alignOf(world).CFrame.LookVector.Z > 0).toBe(true)
			end
		)

		t.test(
			"해안·벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다(매 프레임 실제 속도에서 다시 시작)",
			function()
				local world, model, seats = buildWorld()
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 4)
				expect(linearOf(world).VectorVelocity.X > STATS[DESTROYER].Acceleration * TICK * 2).toBe(true)
				for _ = 1, 10 do
					world.setAssemblyVelocity(model, Vector3.zero) -- 막혔다
					world.step(TICK)
				end
				near(linearOf(world).VectorVelocity, STATS[DESTROYER].Acceleration * TICK, 0, 0, 1e-9)
			end
		)

		t.test("차량 Attribute VehicleSpeedScale 을 곱한다: 최고 속도 = MaxSpeed × 배율", function()
			local world, model, seats = buildWorld({
				model = { position = Vector3.new(STAND.x, hullY(DESTROYER), STAND.z), yaw = 270, speedScale = 0.5 },
			})
			sit(world, seats)
			world.setThrottle(seats.SeatDriver, 1)
			run(world, model, 12)
			expect(linearOf(world).VectorVelocity.X).toBeNear(STATS[DESTROYER].MaxSpeed * 0.5, 1e-6)
		end)
	end)

	t.describe("수면 유지(선체 중심을 수면 - 흘수 + 반높이에 붙잡는다)", function()
		local function verticalAfterOneTick(offset)
			local world, model, seats = buildWorld({
				model = { position = Vector3.new(STAND.x, hullY(DESTROYER, offset), STAND.z), yaw = 270 },
			})
			sit(world, seats)
			world.step(TICK)
			return linearOf(world).VectorVelocity.Y, world, model
		end

		t.test(
			"목표 높이에서는 수직 속도 0, 높으면 내려가고 낮으면 올라간다(오차 × HoldGain)",
			function()
				expect((verticalAfterOneTick(0))).toBeNear(0, 1e-9)
				expect((verticalAfterOneTick(1))).toBeNear(-ShipConfig.Surface.HoldGain, 1e-9)
				expect((verticalAfterOneTick(-1))).toBeNear(ShipConfig.Surface.HoldGain, 1e-9)
			end
		)

		t.test("수직 속도는 MaxVerticalSpeed 로 자른다", function()
			expect((verticalAfterOneTick(50))).toBeNear(-ShipConfig.Surface.MaxVerticalSpeed, 1e-9)
			expect((verticalAfterOneTick(-50))).toBeNear(ShipConfig.Surface.MaxVerticalSpeed, 1e-9)
		end)

		t.test("떠 있거나 가라앉은 선체는 몇 초 안에 목표 높이로 돌아온다", function()
			for _, offset in { 6, -6 } do
				local _, world, model = verticalAfterOneTick(offset)
				run(world, model, 4)
				expect(model.PrimaryPart.Position.Y).toBeNear(hullY(DESTROYER), 0.05)
			end
		end)
	end)

	t.describe(
		"항행 제한: 해안 앞에서 전진 속도 0 (사양 '기준 미만 구간에 진입할 수 없다')",
		function()
			-- 해안선(x = SEA_MIN_X) 앞을 서쪽(-X)으로 향하는 선체. 탐침점 = 중심 + 앞 × (반길이 + ProbeMargin)
			local REACH = halfLength(DESTROYER) + ShipConfig.Nav.ProbeMargin

			local function westward(mapReady, centerX)
				local world, model, seats = buildWorld({
					mapReady = mapReady,
					model = { position = Vector3.new(centerX, hullY(DESTROYER), STAND.z), yaw = 90 },
				})
				sit(world, seats)
				return world, model, seats
			end

			t.test(
				"탐침점이 바다 안이면 간다. 해안(탐침점이 육지)이면 전진 속도 0 이고 막힘이 보고된다",
				function()
					local open, openModel, openSeats = westward(true, SEA_MIN_X + REACH + 5)
					open.setThrottle(openSeats.SeatDriver, 1)
					run(open, openModel, TICK)
					expect(linearOf(open).VectorVelocity.X < 0).toBe(true) -- 서쪽으로 간다
					expect(controller(open).getShipInfo().Blocked).toBe(false)
					expect(controller(open).getShipInfo().NavReady).toBe(true)

					local shore, shoreModel, shoreSeats = westward(true, SEA_MIN_X + REACH - 5)
					shore.setThrottle(shoreSeats.SeatDriver, 1)
					run(shore, shoreModel, 2)
					near(linearOf(shore).VectorVelocity, 0, 0, 0, 1e-9)
					expect(controller(shore).getShipInfo().Blocked).toBe(true)
					expect(controller(shore).getShipInfo().Speed).toBe(0)
					expect(shoreModel.PrimaryPart.Position.X).toBeNear(SEA_MIN_X + REACH - 5, 1e-9) -- 한 걸음도 못 간다
				end
			)

			t.test(
				"탐침점 경계: 탐침점이 해안선(x = SEA_MIN_X) 바로 안쪽이면 가고 바로 바깥쪽이면 멈춘다",
				function()
					local inside, insideModel, insideSeats = westward(true, SEA_MIN_X + REACH + 0.01)
					inside.setThrottle(insideSeats.SeatDriver, 1)
					run(inside, insideModel, TICK)
					expect(linearOf(inside).VectorVelocity.X < 0).toBe(true)
					local outside, outsideModel, outsideSeats = westward(true, SEA_MIN_X + REACH - 0.01)
					outside.setThrottle(outsideSeats.SeatDriver, 1)
					run(outside, outsideModel, TICK)
					near(linearOf(outside).VectorVelocity, 0, 0, 0, 1e-9)
				end
			)

			t.test("막혀도 후진·선회는 된다(반대 방향·제자리 방위는 막지 않는다)", function()
				local world, model, seats = westward(true, SEA_MIN_X + REACH - 5)
				world.setThrottle(seats.SeatDriver, -1)
				run(world, model, 1)
				expect(linearOf(world).VectorVelocity.X > 0).toBe(true) -- 뒤(+X)로 물러난다
				world.setThrottle(seats.SeatDriver, 0)
				world.setSteer(seats.SeatDriver, 1)
				run(world, model, 1)
				expect(math.abs(alignOf(world).CFrame.LookVector.Z) > 0.01).toBe(true) -- 돈다
			end)

			t.test(
				"막힘 문구는 풀린 뒤에도 BlockedClearSeconds 동안 유지된 다음 사라진다",
				function()
					local world, model, seats = westward(true, SEA_MIN_X + REACH - 5)
					world.setThrottle(seats.SeatDriver, 1)
					run(world, model, TICK)
					expect(controller(world).getShipInfo().Blocked).toBe(true)
					world.setVehicleCFrame(
						model,
						CFrame.new(SEA_MIN_X + REACH + 200, hullY(DESTROYER), STAND.z)
							* CFrame.Angles(0, math.rad(90), 0)
					)
					world.setThrottle(seats.SeatDriver, 0)
					world.step(TICK) -- 이번 프레임은 안 막혔지만 문구는 남는다
					expect(controller(world).getShipInfo().Blocked).toBe(true)
					world.step(ShipConfig.Nav.BlockedClearSeconds + TICK)
					expect(controller(world).getShipInfo().Blocked).toBe(false)
				end
			)

			t.test("항행 마스크를 못 받았으면 막지 않는다(서버 ShipCheck 가 막는다)", function()
				local world, model, seats = buildWorld({
					mapReady = false,
					model = { position = Vector3.new(SEA_MIN_X + REACH - 5, hullY(DESTROYER), STAND.z), yaw = 90 },
				})
				sit(world, seats)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				expect(linearOf(world).VectorVelocity.X < 0).toBe(true)
				expect(controller(world).getShipInfo().Blocked).toBe(false)
				expect(controller(world).getShipInfo().NavReady).toBe(false)
			end)

			t.test("정지 중 막힌 쪽으로 가속할 수 없다(입력 부호가 진행 방향)", function()
				local world, model, seats = westward(true, SEA_MIN_X + REACH - 5)
				world.setThrottle(seats.SeatDriver, 1)
				for _ = 1, 5 do
					world.step(TICK)
					world.integrateShip(model, TICK)
					near(linearOf(world).VectorVelocity, 0, 0, 0, 1e-9)
				end
			end)
		end
	)

	t.describe("제약을 정리하는 순간", function()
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
			expect(controller(world).getShipInfo()).toBeNil()
			expect(#world.actionBindCalls).toBe(0)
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

		t.test("선체가 파괴되면(VehicleHealth <= 0)", function()
			local world, model = driving()
			world.setVehicleAttr(model, "VehicleHealth", 0)
			gone(world)
		end)

		t.test("선체가 사라지면(Destroy) 다음 프레임에 Heartbeat 도 끝난다", function()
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
			"내렸다 다시 앉으면 새로 만들어지고 상태는 실제 방위·속도에서 다시 시작한다",
			function()
				local world, model, seats = driving()
				world.unseatLocal()
				gone(world)
				sit(world, seats)
				expect(constraintCount(world)).toBe(3)
				expect(world.heartbeatCount()).toBe(1)
				world.setThrottle(seats.SeatDriver, 0)
				world.setAssemblyVelocity(model, Vector3.new(30, 0, 0))
				world.step(TICK)
				near(linearOf(world).VectorVelocity, 30 - STATS[DESTROYER].Deceleration * TICK, 0, 0, 1e-6) -- 입력이 없으면 물 저항만큼만 줄어든다
			end
		)
	end)
end
