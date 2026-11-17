--!nonstrict
-- D-371 항공기 조종 컨트롤러(Controllers/AircraftDriveController) 시뮬레이션: 폭격기 키보드 규칙 연결 · 터치 폭격기 스틱 연결(D-372, StickBank) · 좌석 기본 입력 무시 · 질량·관성 비례 제약 한도와 질량 중심 Attachment ·
-- 스트리밍(운전석이 PrimaryPart 보다 먼저 들어올 때) 재시도. 진짜 컨트롤러·순수 규칙을 ClientWorld(opts.aircraft)의 가짜 세계에서 실행하고 물리는 world.integrateAircraft(단순 적분)로 흉내 낸다.
-- 확인하지 못하는 것: 실제 엔진의 AssemblyMass·관성 값, AlignOrientation 이 실제로 따라가는 빠르기, 실제 스트리밍 순서 → Studio 확인 항목.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local AircraftConfig = t.load("shared/Config/Aircraft")
	local MapConfig = t.load("shared/Config/Map")

	local FIGHTER, BOMBER, EQUIPMENT_BOMBER = "Mil_Fighter_T1", "Mil_Bomber_T1", "Eq_Bomber_15"
	local CLIENT = AircraftConfig.Client
	local PROFILE = AircraftConfig.Bomber
	local TICK = 0.1
	local HEIGHT = MapConfig.GroundY + 200

	-- 항공 조종 컨트롤러가 든 세계 + 내 캐릭터(군인) + 항공기 하나(앉지는 않았다). o.vehicleId·o.model(addVehicleModel 옵션)·o.config·o.touchOnly
	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "AircraftDriveController" },
			aircraft = true,
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.boot()
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 50, 0) })
		local model, seats =
			world.addVehicleModel(o.vehicleId or BOMBER, o.model or { position = Vector3.new(0, HEIGHT, 0) })
		return world, model, seats
	end

	local function controller(world)
		return world.controllers.AircraftDriveController
	end

	local function linearOf(world)
		return world.liveInstances("LinearVelocity")[1]
	end

	local function alignOf(world)
		return world.liveInstances("AlignOrientation")[1]
	end

	local function attachmentOf(model)
		return model.PrimaryPart:FindFirstChild("AircraftAttachment")
	end

	-- 목표 자세의 기울임(도, 오른쪽 날개 아래 = 양수)과 기수(도)
	local function rollOf(world)
		local frame = alignOf(world).CFrame
		return math.deg(math.atan2(-frame.RightVector.Y, frame.UpVector.Y))
	end
	local function pitchOf(world)
		return math.deg(math.asin(math.clamp(alignOf(world).CFrame.LookVector.Y, -1, 1)))
	end

	local function run(world, model, seconds, onTick)
		for _ = 1, math.floor(seconds / TICK + 0.5) do
			world.step(TICK)
			world.integrateAircraft(model, TICK)
			if onTick then
				onTick()
			end
		end
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
	end

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-9)
		expect(vector.Y).toBeNear(y, epsilon or 1e-9)
		expect(vector.Z).toBeNear(z, epsilon or 1e-9)
	end

	t.describe("폭격기 키보드 규칙(문맥 Bomber)", function()
		t.test(
			"폭격기 운전석은 Bomber 로 표시되고(장비 기체는 EquipmentBase 로 찾는다) 전투기는 아니다",
			function()
				local world, _, seats = buildWorld()
				world.seatLocal(seats.SeatDriver)
				expect(controller(world).getState().Bomber).toBe(true)
				local fighterWorld, _, fighterSeats = buildWorld({ vehicleId = FIGHTER })
				fighterWorld.seatLocal(fighterSeats.SeatDriver)
				expect(controller(fighterWorld).getState().Driving).toBe(true)
				expect(controller(fighterWorld).getState().Bomber).toBe(false)
				-- 장비 기체: Config.Aircraft.Stats 는 기본 기체에서 복제되고(Equipment.extendConfig) 차량 ID 만 다르다
				local equipment, model, equipmentSeats = buildWorld({
					config = function(config)
						config.Aircraft.Stats[EQUIPMENT_BOMBER] = table.clone(config.Aircraft.Stats[BOMBER])
					end,
				})
				model:SetAttribute("VehicleId", EQUIPMENT_BOMBER)
				equipment.seatLocal(equipmentSeats.SeatDriver)
				expect(controller(equipment).getState().Driving).toBe(true)
				expect(controller(equipment).getState().Bomber).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"D 를 3초 눌러도 MaxBank 까지만 기울고 높이를 잃지 않으며, 놓으면 3초 안에 수평으로 돌아온다",
			function()
				local world, model, seats = buildWorld()
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.seatLocal(seats.SeatDriver)
				local startY = model.PrimaryPart.Position.Y
				world.keyDown("D")
				run(world, model, 3, function()
					expect(rollOf(world)).toBeLessThanOrEqual(PROFILE.MaxBank + 1e-6)
					expect(linearOf(world).VectorVelocity.Y).toBeNear(0, 1e-9)
				end)
				expect(rollOf(world)).toBeNear(PROFILE.MaxBank, 1e-6)
				expect(alignOf(world).CFrame.LookVector.X > 0).toBe(true) -- 오른쪽으로 돌았다
				expect(model.PrimaryPart.Position.Y).toBeNear(startY, 1e-6)
				world.keyUp("D")
				run(world, model, 3)
				expect(math.abs(rollOf(world))).toBeLessThan(1)
				world.keyDown("A")
				run(world, model, 3)
				expect(rollOf(world)).toBeNear(-PROFILE.MaxBank, 1e-6)
				expect(model.PrimaryPart.Position.Y).toBeNear(startY, 1e-6)
				noProblems(world)
			end
		)

		t.test(
			"기운 채 S 는 기수를 올리고(급선회·강하가 아니다) W/S 를 놓으면 기수가 수평으로 돌아온다",
			function()
				local world, model, seats = buildWorld()
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.seatLocal(seats.SeatDriver)
				world.keyDown("D")
				run(world, model, 2)
				world.keyDown("S")
				run(world, model, 1)
				expect(pitchOf(world)).toBeNear(PROFILE.PitchRate, 1e-6) -- 기울임으로 나누지 않는다
				expect(linearOf(world).VectorVelocity.Y > 0).toBe(true)
				world.keyUp("S")
				world.keyUp("D")
				run(world, model, 3)
				expect(math.abs(pitchOf(world))).toBeLessThan(1)
				expect(math.abs(rollOf(world))).toBeLessThan(1)
				noProblems(world)
			end
		)
	end)

	t.describe("좌석 기본 입력(VehicleSeat Throttle/Steer)", function()
		-- 같은 키보드 입력을 두 세계에 주고, 한 세계에서만 좌석 입력을 최대로 넣는다
		local function flyBoth(vehicleId, seatThrottle, seatSteer)
			local results = {}
			for index = 1, 2 do
				local world, model, seats = buildWorld({ vehicleId = vehicleId })
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.seatLocal(seats.SeatDriver)
				if index == 2 then
					world.setThrottle(seats.SeatDriver, seatThrottle)
					world.setSteer(seats.SeatDriver, seatSteer)
				end
				world.keyDown("D")
				world.keyDown("LeftShift")
				run(world, model, 1)
				world.keyUp("D")
				world.keyDown("S")
				run(world, model, 0.5)
				noProblems(world)
				results[index] = { Velocity = linearOf(world).VectorVelocity, Frame = alignOf(world).CFrame }
			end
			return results[1], results[2]
		end

		for _, vehicleId in { FIGHTER, BOMBER } do
			t.test(vehicleId .. " 키보드 조종은 좌석 Throttle/Steer 에 영향받지 않는다", function()
				for _, seatInput in { { 1, 1 }, { -1, -1 } } do
					local plain, pushed = flyBoth(vehicleId, seatInput[1], seatInput[2])
					near(pushed.Velocity, plain.Velocity.X, plain.Velocity.Y, plain.Velocity.Z, 1e-9)
					for _, axis in { "LookVector", "RightVector", "UpVector" } do
						local a, b = plain.Frame[axis], pushed.Frame[axis]
						near(b, a.X, a.Y, a.Z, 1e-12)
					end
				end
			end)
		end

		t.test(
			"PC 에서 전투기 키를 끈 대체 경로(좌석 입력)의 폭격기는 예전 규칙(Stats.BankAngle)이고 반응 속도도 Client 값이다",
			function()
				local world, model, seats = buildWorld({
					config = function(config)
						config.DesktopControls.FighterKeys = false
						config.DesktopControls.MouseFlight = false
					end,
				})
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.seatLocal(seats.SeatDriver)
				expect(alignOf(world).Responsiveness).toBe(CLIENT.AlignResponsiveness)
				world.setSteer(seats.SeatDriver, 1)
				run(world, model, 1)
				expect(rollOf(world)).toBeNear(AircraftConfig.Stats[BOMBER].BankAngle, 1e-6)
				expect(rollOf(world) > PROFILE.MaxBank).toBe(true)
				noProblems(world)
			end
		)
	end)

	t.describe("터치 폭격기(스틱 좌우 = 기울임, 기수 버튼 = 기수)", function()
		-- 목표 자세의 방위(도, + = 왼쪽 = 컨트롤러 yaw 와 같은 부호)
		local function headingOf(world)
			local look = alignOf(world).CFrame.LookVector
			return math.deg(math.atan2(-look.X, -look.Z))
		end

		t.test(
			"스틱 오른쪽을 3초 밀어도 MaxBank 까지만 기울어 오른쪽으로 돌고 높이를 잃지 않으며, 놓으면 3초 안에 수평이다(왼쪽은 반대)",
			function()
				local world, model, seats = buildWorld({ touchOnly = true })
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.seatLocal(seats.SeatDriver)
				local startY = model.PrimaryPart.Position.Y
				for _, steer in { 1, -1 } do
					local before = headingOf(world)
					world.setSteer(seats.SeatDriver, steer)
					run(world, model, 3, function()
						expect(math.abs(rollOf(world))).toBeLessThanOrEqual(PROFILE.MaxBank + 1e-6)
						expect(linearOf(world).VectorVelocity.Y).toBeNear(0, 1e-9)
					end)
					expect(rollOf(world)).toBeNear(steer * PROFILE.MaxBank, 1e-6)
					expect(math.sign(headingOf(world) - before)).toBe(-steer) -- 오른쪽(+1) = 방위 감소 = 오른쪽 선회
					world.setSteer(seats.SeatDriver, 0)
					run(world, model, 3)
					expect(math.abs(rollOf(world))).toBeLessThan(1)
				end
				expect(model.PrimaryPart.Position.Y).toBeNear(startY, 1e-6)
				noProblems(world)
			end
		)

		t.test(
			"기수 올림 버튼은 기울인 채로도 기수만 올리고(Bomber.PitchRate) 떼면 날개·기수가 수평으로 돌아온다",
			function()
				local world, model, seats = buildWorld({ touchOnly = true })
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.seatLocal(seats.SeatDriver)
				world.setSteer(seats.SeatDriver, 1)
				run(world, model, 2)
				controller(world).setTouchLift(1)
				run(world, model, 1)
				expect(pitchOf(world)).toBeNear(PROFILE.PitchRate, 1e-6) -- 기울임으로 나누지 않는다
				expect(linearOf(world).VectorVelocity.Y > 0).toBe(true)
				controller(world).setTouchLift(0)
				world.setSteer(seats.SeatDriver, 0)
				run(world, model, 3)
				expect(math.abs(pitchOf(world))).toBeLessThan(1)
				expect(math.abs(rollOf(world))).toBeLessThan(1)
				noProblems(world)
			end
		)

		t.test(
			"터치 전투기는 예전 규칙 그대로다: 스틱이 Stats.BankAngle 까지 기울이고 TurnRate 로 돌며 반응 속도도 Client 값이다",
			function()
				local world, model, seats = buildWorld({ touchOnly = true, vehicleId = FIGHTER })
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.seatLocal(seats.SeatDriver)
				expect(controller(world).getState().Bomber).toBe(false)
				expect(alignOf(world).Responsiveness).toBe(CLIENT.AlignResponsiveness)
				local before = headingOf(world)
				world.setSteer(seats.SeatDriver, 1)
				run(world, model, 1)
				local stats = AircraftConfig.Stats[FIGHTER]
				expect(rollOf(world)).toBeNear(stats.BankAngle, 1e-6)
				expect(headingOf(world) - before).toBeNear(-stats.TurnRate, 1e-6)
				noProblems(world)
			end
		)
	end)

	t.describe("질량·관성 비례 제약 한도와 질량 중심", function()
		local BODY = { 28, 6, 36 } -- Config/MilitaryVehiclePlaceholders 의 Mil_Bomber_T1 몸체
		local SEAT_OFFSET = { 0, 3.5, -7 } -- 같은 표의 운전석 위치(차체 기준)
		local function entries(bodyMass, seatMass)
			local list = {
				{
					Mass = bodyMass,
					Size = { x = BODY[1], y = BODY[2], z = BODY[3] },
					Offset = { x = 0, y = 0, z = 0 },
				},
			}
			if seatMass ~= nil then
				table.insert(list, {
					Mass = seatMass,
					Size = { x = 2, y = 1, z = 2 },
					Offset = { x = SEAT_OFFSET[1], y = SEAT_OFFSET[2], z = SEAT_OFFSET[3] },
				})
			end
			return list
		end

		t.test(
			"AssemblyMass·파트 질량으로 MaxForce·MaxTorque 를 정하고 Attachment 를 질량 중심(차체 기준)에 둔다",
			function()
				local frame = CFrame.new(10, HEIGHT, 5) * CFrame.Angles(0, math.rad(30), 0)
				local world, model, seats = buildWorld({ model = { position = Vector3.new(10, HEIGHT, 5), yaw = 30 } })
				expect(model.PrimaryPart.CFrame.LookVector.X).toBeNear(frame.LookVector.X, 1e-9)
				local mass = world.setAssemblyMass(model, { masses = { Body = 2e5, SeatDriver = 5e4 } })
				expect(mass).toBe(2.5e5)
				world.seatLocal(seats.SeatDriver)
				local linear, align = linearOf(world), alignOf(world)
				expect(linear.MaxForce).toBe(2.5e5 * CLIENT.ForcePerMass)
				expect(linear.MaxForce > CLIENT.VelocityMaxForce).toBe(true)
				local inertia = AircraftDrive.massProperties(entries(2e5, 5e4)).Max -- 루트도 들어간다(가짜 GetConnectedParts 는 자기 자신을 돌려주지 않는다)
				expect(align.MaxTorque).toBeNear(
					inertia * CLIENT.TorquePerInertia,
					inertia * CLIENT.TorquePerInertia * 1e-9
				)
				expect(align.MaxTorque > CLIENT.AlignMaxTorque).toBe(true)
				-- 질량 중심 = (2e5 × 0 + 5e4 × 운전석) / 2.5e5, 차체 로컬 좌표(요 30도로 돌아간 기체에서도 같다)
				near(attachmentOf(model).Position, 0, SEAT_OFFSET[2] * 0.2, SEAT_OFFSET[3] * 0.2, 1e-9)
				noProblems(world)
			end
		)

		t.test("Massless 파트는 질량·관성에서 빠진다", function()
			local world, model, seats = buildWorld()
			local mass = world.setAssemblyMass(model, {
				masses = { Body = 2e5, SeatDriver = 5e4 },
				massless = { SeatDriver = true },
			})
			expect(mass).toBe(2e5)
			world.seatLocal(seats.SeatDriver)
			expect(linearOf(world).MaxForce).toBe(2e5 * CLIENT.ForcePerMass)
			local inertia = AircraftDrive.massProperties(entries(2e5)).Max
			expect(alignOf(world).MaxTorque).toBeNear(inertia * CLIENT.TorquePerInertia, inertia * 1e-6)
			near(attachmentOf(model).Position, 0, 0, 0, 1e-12)
		end)

		t.test("가벼운 기체(질량 값이 하한보다 작다)는 예전과 같은 하한 한도다", function()
			local world, model, seats = buildWorld({ vehicleId = FIGHTER })
			world.setAssemblyMass(model) -- 부피 × 기본 밀도(가벼운 회색 박스)
			world.seatLocal(seats.SeatDriver)
			expect(linearOf(world).MaxForce).toBe(CLIENT.VelocityMaxForce)
			expect(alignOf(world).MaxTorque).toBe(CLIENT.AlignMaxTorque)
		end)
	end)

	t.describe("스트리밍: 운전석이 차량 PrimaryPart 보다 먼저 들어올 때", function()
		t.test(
			"PrimaryPart 가 없으면 제약 없이 기다리고, 들어오면 그 차체에 제약을 만든다",
			function()
				local world, model, seats = buildWorld()
				local body = model.PrimaryPart
				model.PrimaryPart = nil
				world.seatLocal(seats.SeatDriver)
				expect(world.liveCount("LinearVelocity")).toBe(0)
				expect(world.liveCount("AlignOrientation")).toBe(0)
				expect(world.heartbeatCount()).toBe(1) -- 기다리는 동안만 차체 확인용 Heartbeat 하나(구동 Heartbeat 는 없다)
				expect(controller(world).getState().Driving).toBe(false)
				expect(controller(world).getState().WaitingForRoot).toBe(true)
				world.step(TICK) -- 시간이 흘러도 차체가 없으면 만들지 않는다
				expect(world.liveCount("LinearVelocity")).toBe(0)
				model.PrimaryPart = body
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(linearOf(world).Parent).toBe(body)
				expect(alignOf(world).Parent).toBe(body)
				expect(controller(world).getState().Driving).toBe(true)
				expect(controller(world).getState().WaitingForRoot).toBe(false)
				expect(world.heartbeatCount()).toBe(1)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.keyDown("D")
				run(world, model, 1)
				expect(rollOf(world)).toBeNear(PROFILE.RollRate, 1e-6)
				noProblems(world)
			end
		)

		t.test(
			"기다리는 중에 내리거나 다른 기체로 옮기면 연결을 정리해 나중에 PrimaryPart 가 와도 그 기체에 제약을 만들지 않는다",
			function()
				local world, model, seats = buildWorld()
				local body = model.PrimaryPart
				model.PrimaryPart = nil
				world.seatLocal(seats.SeatDriver)
				expect(controller(world).getState().WaitingForRoot).toBe(true)
				world.unseatLocal()
				expect(controller(world).getState().WaitingForRoot).toBe(false)
				expect(world.heartbeatCount()).toBe(0) -- 기다리던 Heartbeat 도 끊었다
				model.PrimaryPart = body
				expect(world.liveCount("LinearVelocity")).toBe(0)
				-- 기다리다가 다른(차체가 있는) 기체에 앉았다
				model.PrimaryPart = nil
				world.seatLocal(seats.SeatDriver)
				local other, otherSeats = world.addVehicleModel(FIGHTER, { position = Vector3.new(80, HEIGHT, 0) })
				world.seatLocal(otherSeats.SeatDriver)
				expect(controller(world).getState().WaitingForRoot).toBe(false)
				expect(linearOf(world).Parent).toBe(other.PrimaryPart)
				model.PrimaryPart = body
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(linearOf(world).Parent).toBe(other.PrimaryPart)
				noProblems(world)
			end
		)

		t.test(
			"운전 중 PrimaryPart 가 빠지면(스트리밍 아웃) 제약을 놓고 기다렸다가 돌아오면 다시 만든다",
			function()
				local world, model, seats = buildWorld()
				world.seatLocal(seats.SeatDriver)
				local body = model.PrimaryPart
				expect(world.liveCount("LinearVelocity")).toBe(1)
				model.PrimaryPart = nil
				world.step(TICK)
				expect(world.liveCount("LinearVelocity")).toBe(0)
				expect(world.heartbeatCount()).toBe(1) -- 구동은 멈추고 차체 확인용 Heartbeat 하나만 남는다
				expect(controller(world).getState().WaitingForRoot).toBe(true)
				model.PrimaryPart = body
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(world.heartbeatCount()).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"운전 중 차체 파트만 스트리밍으로 빠졌다가(Parent = nil) 같은 파트로 돌아와도(PrimaryPart 속성 변화 없음) 다시 만든다",
			function()
				-- 2026-11-17 Studio 실측: 탑승 직후 B-2 차체가 잠깐 빠졌다 돌아왔고 PrimaryPart 신호가 없어 구동이 끝내 붙지 않았다
				local world, model, seats = buildWorld()
				world.seatLocal(seats.SeatDriver)
				local body = model.PrimaryPart
				expect(world.liveCount("LinearVelocity")).toBe(1)
				body.Parent = nil
				world.step(TICK)
				expect(world.liveCount("LinearVelocity")).toBe(0)
				expect(controller(world).getState().Driving).toBe(false)
				expect(controller(world).getState().WaitingForRoot).toBe(true)
				world.step(TICK) -- 빠져 있는 동안에는 만들지 않는다
				expect(world.liveCount("LinearVelocity")).toBe(0)
				body.Parent = model
				world.step(TICK)
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(linearOf(world).Parent).toBe(body)
				expect(controller(world).getState().Driving).toBe(true)
				expect(controller(world).getState().WaitingForRoot).toBe(false)
				expect(world.heartbeatCount()).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"차체만 빠졌다 돌아오면 눌러 둔 터치 상승과 엔진 회전(Spool)을 이어 쓴다(버튼은 바뀔 때만 알려 준다)",
			function()
				-- 시험 세계의 Stats 는 집계 전 값이라 시동 시간이 없다: 실제 설정(Config.VehicleDynamics.EngineSpoolSeconds)을 넣는다
				local spoolSeconds = t.load("shared/Config/VehicleDynamics").EngineSpoolSeconds[BOMBER]
				local world, model, seats = buildWorld({
					touchOnly = true,
					config = function(config)
						config.Aircraft.Stats[BOMBER].EngineSpoolSeconds = spoolSeconds
					end,
				})
				world.seatLocal(seats.SeatDriver)
				local body = model.PrimaryPart
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -120))
				world.setThrottle(seats.SeatDriver, 1) -- 추력(터치 = 좌석 입력): 엔진 회전이 오른다
				run(world, model, 1)
				local spool = controller(world).getState().Spool
				expect(spool).toBeNear(1 / spoolSeconds, 0.05) -- 1초 동안 오른 만큼(아직 다 안 올랐다)
				controller(world).setTouchLift(1)
				body.Parent = nil
				world.step(TICK)
				expect(controller(world).getState().Driving).toBe(false)
				expect(controller(world).getState().TouchLift).toBe(1) -- 앉아 있는 동안은 눌림을 지우지 않는다
				body.Parent = model
				world.step(TICK)
				expect(controller(world).getState().Driving).toBe(true)
				expect(controller(world).getState().TouchLift).toBe(1)
				expect(controller(world).getState().Spool).toBeGreaterThanOrEqual(spool) -- 0 부터 다시 오르지 않는다
				noProblems(world)
			end
		)

		t.test(
			"차체를 기다리는 사이 내리면 남겨 둔 터치 눌림을 푼다(보통 하차와 같다)",
			function()
				local world, model, seats = buildWorld({ touchOnly = true })
				world.seatLocal(seats.SeatDriver)
				controller(world).setTouchLift(1)
				model.PrimaryPart.Parent = nil
				world.step(TICK)
				expect(controller(world).getState().TouchLift).toBe(1)
				world.unseatLocal()
				expect(controller(world).getState().TouchLift).toBe(0)
				expect(controller(world).getState().WaitingForRoot).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"운전 중 차량이 모델째 스트리밍으로 빠지면(모델 Parent = nil) 제약을 놓고 기다렸다가 돌아오면 다시 붙인다",
			function()
				-- 2026-11-17 Studio 최종 측정: 모델째 빠진 차량을 '파괴'로 보고 기다리지 않자 전투기 구동이 끝내 붙지 않았다
				local world, model, seats = buildWorld()
				world.seatLocal(seats.SeatDriver)
				local folder = model.Parent
				expect(world.liveCount("LinearVelocity")).toBe(1)
				model.Parent = nil
				world.step(TICK)
				expect(world.liveCount("LinearVelocity")).toBe(0)
				expect(world.liveCount("AlignOrientation")).toBe(0)
				expect(controller(world).getState().Driving).toBe(false)
				expect(controller(world).getState().WaitingForRoot).toBe(true)
				world.step(TICK) -- 빠져 있는 동안에는 떨어진 모델에 제약을 달지 않는다
				expect(world.liveCount("LinearVelocity")).toBe(0)
				model.Parent = folder
				world.step(TICK)
				expect(world.liveCount("LinearVelocity")).toBe(1)
				expect(linearOf(world).Parent).toBe(model.PrimaryPart)
				expect(controller(world).getState().Driving).toBe(true)
				expect(controller(world).getState().WaitingForRoot).toBe(false)
				expect(world.heartbeatCount()).toBe(1)
				noProblems(world)
			end
		)

		t.test("모델째 빠져 기다리는 사이 내리면(좌석이 비면) 기다림을 그만둔다", function()
			local world, model, seats = buildWorld()
			world.seatLocal(seats.SeatDriver)
			model.Parent = nil
			world.step(TICK)
			expect(controller(world).getState().WaitingForRoot).toBe(true)
			world.unseatLocal()
			expect(controller(world).getState().WaitingForRoot).toBe(false)
			expect(controller(world).getState().Driving).toBe(false)
			expect(world.heartbeatCount()).toBe(0)
			noProblems(world)
		end)
	end)

	t.describe("폭격기 자세 반응", function()
		t.test(
			"폭격기는 AlignOrientation.Responsiveness 를 Bomber.AlignResponsiveness 로, 전투기는 Client 값으로 둔다",
			function()
				local world, _, seats = buildWorld()
				world.seatLocal(seats.SeatDriver)
				expect(alignOf(world).Responsiveness).toBe(PROFILE.AlignResponsiveness)
				expect(PROFILE.AlignResponsiveness).toBeGreaterThan(CLIENT.AlignResponsiveness)
				local fighterWorld, _, fighterSeats = buildWorld({ vehicleId = FIGHTER })
				fighterWorld.seatLocal(fighterSeats.SeatDriver)
				expect(alignOf(fighterWorld).Responsiveness).toBe(CLIENT.AlignResponsiveness)
				noProblems(world)
				noProblems(fighterWorld)
			end
		)

		t.test(
			"터치 폭격기도 폭격기 규칙이라 반응 속도가 Bomber.AlignResponsiveness 다(2026-11-18 Studio 실측: 예전 터치 규칙은 자세가 약 31도 늦었다)",
			function()
				local world, _, seats = buildWorld({ touchOnly = true })
				world.seatLocal(seats.SeatDriver)
				expect(controller(world).getState().Bomber).toBe(true)
				expect(alignOf(world).Responsiveness).toBe(PROFILE.AlignResponsiveness)
				noProblems(world)
			end
		)
	end)
end
