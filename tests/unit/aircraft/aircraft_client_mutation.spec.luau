--!nonstrict
-- 6c단계 air-client 변이 시험(계약 §9.2): 컨트롤러의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   AircraftDriveController : 승객석에서 제약 생성 · 내려도 제약 유지 · 키 먹기 삭제(Space 하차 방지) · 내려도 키 바인딩 유지 · 입력(추력) 무시 · 사망해도 유지 · 괴수에게도 제약 ·
--                             실제 속도 다시 맞추기 삭제 · 상승 키 무시 · 지면 프로브 삭제 · 맵 가장자리 삭제
--   AircraftController      : 하차 키 무시 · 채팅 중에도 하차 · 슬롯 직접 선택 무시 · 순환 키 무시 · 승객도 슬롯 전환 · 터치 상승 버튼 무시
--   VehicleWeaponController : 고정 포 clamp 삭제(포탑 한계로 자름) · 발사에 슬롯 번호 고정 · 슬롯별 미확인 발사 기록 고정 · 재장전에 슬롯 번호 고정 · 내리면 슬롯 1 로 돌아가기 삭제
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다.
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local MapConfig = t.load("shared/Config/Map")

	local DRIVE_FILE = "src/client/Controllers/AircraftDriveController.luau"
	local AIRCRAFT_FILE = "src/client/Controllers/AircraftController.luau"
	local WEAPON_FILE = "src/client/Controllers/VehicleWeaponController.luau"
	local FIGHTER, HELI = "Mil_Fighter_T1", "Mil_Heli_T1"
	local CANNON = Names.VehicleWeapon.AutoCannon
	local FIRE, RELOAD = Names.Remote.VehicleFire, Names.Remote.VehicleReload
	local GROUND = MapConfig.GroundY
	local TICK = 0.1

	-- finds = { { 찾을 문자열, 바꿀 문자열 }, ... } (nil 이면 원본). 컨트롤러 모듈을 돌려준다.
	-- runSource 가 형제 모듈을 찾을 수 있게 View require 경로를 모듈 경로 표로 바꾼다(변이와 무관한 시험 장치)
	local function loadSource(world, file, finds, viewNames)
		local source = fs.readFile(file)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, viewName in viewNames or {} do
			source = Mutate.source(
				source,
				string.format('script.Parent.Parent:WaitForChild("Ui"):WaitForChild("%s")', viewName),
				string.format('{ __path = "Client/Ui/%s" }', viewName)
			)
		end
		return world.runSource(source)
	end

	local function startController(world, controller)
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
	end

	local function failed(checks, build, finds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function(...)
				return build(finds, ...)
			end)
			if not ok or result ~= true then
				table.insert(list, check[1])
			end
		end
		return list
	end

	local function expectCaught(checks, build, finds, name)
		local list = failed(checks, build, finds)
		expect(#list).toBeGreaterThan(0)
		expect(table.find(list, name) ~= nil).toBe(true)
	end

	local function expectOriginalPasses(checks, build)
		expect(failed(checks, build, nil)).toEqual({})
	end

	local function newWorld(controllers, o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = controllers,
			aircraft = true,
			touchOnly = o.touchOnly,
			config = function(config)
				config.DesktopControls.Enabled = false
				if o.config then
					o.config(config)
				end
			end,
		})
		world.player.UserId = 7
		world.init() -- 원본 컨트롤러가 있으면 Init, 컨트롤러 사이 표(world.ctx)를 만든다
		return world
	end

	local function constraintCount(world)
		return world.liveCount("LinearVelocity") + world.liveCount("AlignOrientation")
	end

	local function run(world, model, seconds)
		for _ = 1, math.floor(seconds / TICK + 0.5) do
			world.step(TICK)
			world.integrateAircraft(model, TICK)
		end
	end

	local function linearOf(world)
		return world.liveInstances("LinearVelocity")[1]
	end

	-- 기수 방향(-Z)과 보낸 방향 사이 각도(도)
	local function angleFromForward(direction)
		local unit = direction.Unit
		return math.deg(math.acos(math.clamp(-unit.Z, -1, 1)))
	end

	----------------------------------------------------------------------
	-- AircraftDriveController
	----------------------------------------------------------------------
	local function buildDrive(finds, faction, vehicleId)
		local world = newWorld({})
		local drive = loadSource(world, DRIVE_FILE, finds)
		world.controllers.AircraftDriveController = drive
		startController(world, drive)
		world.addLocalHuman({ faction = faction or "Military", position = Vector3.new(0, 50, 0) })
		local model, seats = world.addVehicleModel(vehicleId or HELI, { position = Vector3.new(0, GROUND + 100, 0) })
		return world, model, seats
	end

	local DRIVE_CHECKS = {
		{
			"운전석에서는 제약이 생기고 승객석에서는 생기지 않는다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				local driver = constraintCount(world)
				world.seatLocal(seats.SeatP1)
				return driver == 2 and constraintCount(world) == 0
			end,
		},
		{
			"내리면 제약이 파괴되고 Heartbeat 도 끝난다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.unseatLocal()
				return constraintCount(world) == 0 and world.heartbeatCount() == 0
			end,
		},
		{
			"헬기 운전 중 Space·W는 키 바인딩에 먹힌다(기본 점프 = 하차 방지)",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				return world.pressSunk("Space") == true and world.pressSunk("W") == true
			end,
		},
		{
			"내리면 키 바인딩이 풀려 Space 가 다시 먹히지 않는다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.unseatLocal()
				return world.pressSunk("Space") == false and #world.actionBindings() == 0
			end,
		},
		{
			"헬기 오른쪽 스틱 전진 입력이 속도가 된다",
			function(make)
				local world, model, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.controllers.AircraftDriveController.setTouchRotary("Right", 0, -1)
				run(world, model, 1)
				return linearOf(world).VectorVelocity.Z < 0
			end,
		},
		{
			"사망하면 제약이 파괴된다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.killHumanoid(world.localHumanoid())
				return constraintCount(world) == 0
			end,
		},
		{
			"괴수 진영은 운전석에 있어도 제약이 없다",
			function(make)
				local world, _, seats = make("Monster")
				world.seatLocal(seats.SeatDriver)
				return constraintCount(world) == 0
			end,
		},
		{
			"벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다",
			function(make)
				local world, model, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.controllers.AircraftDriveController.setTouchRotary("Right", 0, -1)
				run(world, model, 2)
				for _ = 1, 10 do
					world.setAssemblyVelocity(model, Vector3.zero)
					world.step(TICK)
				end
				return math.abs(linearOf(world).VectorVelocity.Z) < 5
			end,
		},
		{
			"헬기 상승 키(Shift)를 누르면 위로 오른다",
			function(make)
				local world, model, seats = make(nil, HELI)
				world.seatLocal(seats.SeatDriver)
				world.keyDown("LeftShift")
				run(world, model, TICK)
				return linearOf(world).VectorVelocity.Y > 0
			end,
		},
		{
			"지면이 가까우면 지상 모드(헬기는 하강 키에도 땅에 박지 않는다)",
			function(make)
				local world, model, seats = make()
				world.setGround(GROUND)
				world.setVehicleCFrame(model, MapWorld.CFrame.new(0, GROUND + 3, 0))
				world.seatLocal(seats.SeatDriver)
				world.keyDown("S")
				run(world, model, 1)
				return linearOf(world).VectorVelocity.Y >= 0
					and world.controllers.AircraftDriveController.getFlightInfo().Grounded == true
			end,
		},
		{
			"맵 가장자리에서는 바깥으로 향하는 속도가 0 이다",
			function(make)
				local world, model, seats = make()
				world.setVehicleCFrame(
					model,
					MapWorld.CFrame.new(MapConfig.Size / 2, GROUND + 100, 0) -- 가장자리 위(바깥 성분 상한 0)
						* MapWorld.CFrame.Angles(0, -math.pi / 2, 0)
				)
				world.seatLocal(seats.SeatDriver)
				world.controllers.AircraftDriveController.setTouchRotary("Right", 0, -1)
				run(world, model, TICK)
				return linearOf(world).VectorVelocity.X == 0
			end,
		},
	}

	t.describe("AircraftDriveController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(DRIVE_CHECKS, buildDrive)
		end)

		for _, case in
			{
				{
					"승객석에서도 제약 생성",
					{ { ' or readString(seat, Names.Attr.VehicleSeatRole) ~= "Driver" then', " then" } },
					"운전석에서는 제약이 생기고 승객석에서는 생기지 않는다",
				},
				{
					"내려도 제약 유지",
					{
						{
							"if rig ~= nil and (vehicle == nil or rig.Vehicle ~= vehicle",
							"if false and (vehicle == nil or rig.Vehicle ~= vehicle",
						},
					},
					"내리면 제약이 파괴되고 Heartbeat 도 끝난다",
				},
				{
					"키 먹기 삭제(Space 하차 방지)",
					{ { "if s.client.SinkJumpKeys ~= true or rig.SinkBound then", "if true then" } },
					"헬기 운전 중 Space·W는 키 바인딩에 먹힌다(기본 점프 = 하차 방지)",
				},
				{
					"내려도 키 바인딩 유지",
					{ { "if not rig.SinkBound then", "if true then" } },
					"내리면 키 바인딩이 풀려 Space 가 다시 먹히지 않는다",
				},
				{
					"추력 입력 무시",
					{
						{
							"local input = AircraftDrive.sanitizeInput(raw, s.deadzone)",
							"raw.Throttle = 0; local input = AircraftDrive.sanitizeInput(raw, s.deadzone)",
						},
					},
					"헬기 오른쪽 스틱 전진 입력이 속도가 된다",
				},
				{
					"사망해도 유지",
					{ { "if humanoid == nil or not isAlive(player, humanoid) then", "if humanoid == nil then" } },
					"사망하면 제약이 파괴된다",
				},
				{
					"괴수에게도 제약",
					{ { "if faction == nil or faction == Names.Faction.Monster then", "if faction == nil then" } },
					"괴수 진영은 운전석에 있어도 제약이 없다",
				},
				{
					"실제 속도 다시 맞추기 삭제",
					{ { "Speed = speed,", "Speed = previous.Speed," } },
					"벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다",
				},
				{
					"상승 키 무시",
					{ { "down[key] = UserInputService:IsKeyDown(Enum.KeyCode[key])", "down[key] = false" } },
					"헬기 상승 키(Shift)를 누르면 위로 오른다",
				},
				{
					"지면 프로브 삭제",
					{ { "Clearance = probeClearance(s, rig, halfHeight),", "Clearance = nil," } },
					"지면이 가까우면 지상 모드(헬기는 하강 키에도 땅에 박지 않는다)",
				},
				{
					"맵 가장자리 삭제",
					{ { "Half = s.half,", "Half = nil," } },
					"맵 가장자리에서는 바깥으로 향하는 속도가 0 이다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(DRIVE_CHECKS, buildDrive, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- AircraftController (슬롯 입력은 원본 VehicleWeaponController 를 부른다)
	----------------------------------------------------------------------
	local function buildAircraft(finds, touch)
		local world = newWorld({ "AircraftDriveController", "VehicleWeaponController" }, { touchOnly = touch })
		local controller = loadSource(world, AIRCRAFT_FILE, finds, { "AircraftHudView" })
		world.controllers.AircraftController = controller
		startController(world, controller)
		world.start()
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = FIGHTER })
		end)
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 104, 0) })
		return world
	end

	local function boardFighter(world, seat)
		local _, seats = world.addDrivenAircraft(FIGHTER, { position = Vector3.new(0, 100, 0), seat = seat })
		return seats
	end

	local AIRCRAFT_CHECKS = {
		{
			"항공기 운전석에서 X 를 누르면 인자 없는 Vehicle.Exit 를 보낸다",
			function(make)
				local world = make()
				boardFighter(world)
				world.input.tap("X")
				local list = world.firedServer(Names.Remote.VehicleExit)
				return #list == 1 and list[1].args.n == 0
			end,
		},
		{
			"채팅 중이거나 처리된 입력이면 X 를 눌러도 보내지 않는다",
			function(make)
				local world = make()
				boardFighter(world)
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.input.tap("X")
				world.input.focusTextBox(nil)
				world.input.tap("X", true)
				return #world.firedServer(Names.Remote.VehicleExit) == 0
			end,
		},
		{
			"1/2 키로 무기 슬롯을 직접 고른다",
			function(make)
				local world = make()
				boardFighter(world)
				world.input.tap("Two")
				local second = world.controllers.VehicleWeaponController.getActiveSlot() == 2
				world.input.tap("One")
				return second and world.controllers.VehicleWeaponController.getActiveSlot() == 1
			end,
		},
		{
			"Q 키는 다음 슬롯으로 돌린다",
			function(make)
				local world = make()
				boardFighter(world)
				world.input.tap("Q")
				return world.controllers.VehicleWeaponController.getActiveSlot() == 2
			end,
		},
		{
			"승객석에서는 슬롯 키가 아무것도 하지 않는다",
			function(make)
				local world = make()
				world.config.Projectile.Vehicle.DriverOnly = false -- 승객도 쏠 수 있어 무기 컨트롤러는 활성이다 — 키는 운전석만
				world.unseatLocal()
				local _, seats = world.addDrivenAircraft(HELI, { position = Vector3.new(0, 100, 0), seat = "SeatP1" })
				world.setWeaponSnapshot(function()
					return world.weaponSnapshot({ VehicleId = HELI })
				end)
				world.input.tap("Two")
				return seats ~= nil and world.controllers.VehicleWeaponController.getActiveSlot() == 1
			end,
		},
		{
			"터치 상승 버튼을 누르면 setTouchLift(+1)",
			function(make)
				local world = make(true)
				boardFighter(world)
				world.pressButton(world.get("AircraftHud", "UpButton"))
				return world.controllers.AircraftDriveController.getState().TouchLift == 1
			end,
		},
	}

	t.describe("AircraftController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(AIRCRAFT_CHECKS, buildAircraft)
		end)

		for _, case in
			{
				{
					"하차 키 무시",
					{ { "if code == s.exitKey then", "if false then" } },
					"항공기 운전석에서 X 를 누르면 인자 없는 Vehicle.Exit 를 보낸다",
				},
				{
					"채팅 중에도 하차",
					{ { "or UserInputService:GetFocusedTextBox() ~= nil", "" } },
					"채팅 중이거나 처리된 입력이면 X 를 눌러도 보내지 않는다",
				},
				{
					"슬롯 직접 선택 무시",
					{ { 'callController(s, "VehicleWeaponController", "setActiveSlot", index)', "local _ = index" } },
					"1/2 키로 무기 슬롯을 직접 고른다",
				},
				{
					"순환 키 무시",
					{ { "if code == s.cycleKey then", "if false then" } },
					"Q 키는 다음 슬롯으로 돌린다",
				},
				{
					"승객도 슬롯 전환",
					{ { 'if info.Role ~= "Driver" then', "if false then" } },
					"승객석에서는 슬롯 키가 아무것도 하지 않는다",
				},
				{
					"터치 상승 버튼 무시",
					{ { "s.upHeld = true", "s.upHeld = false" } },
					"터치 상승 버튼을 누르면 setTouchLift(+1)",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(AIRCRAFT_CHECKS, buildAircraft, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- VehicleWeaponController (고정 포 조준 원뿔·활성 슬롯)
	----------------------------------------------------------------------
	local function buildWeapon(finds, config)
		local world = newWorld({}, { config = config })
		local weapon =
			loadSource(world, WEAPON_FILE, finds, { "VehicleWeaponHudView", "VehicleTurretRig", "GunReticleView" })
		world.controllers.VehicleWeaponController = weapon
		startController(world, weapon)
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 104, 0) })
		world.addGround(0)
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = FIGHTER })
		end)
		world.aimCameraAt(Vector3.new(0, 100, -300), Vector3.new(0, 105, 30))
		world.addDrivenAircraft(FIGHTER, { position = Vector3.new(0, 100, 0) })
		return world
	end

	local function rapid(config)
		config.VehicleWeapons.VWpn_AutoCannon_T1.RoundsPerMinute = 6000
		config.VehicleWeapons.VWpn_AutoCannon_T1.EquipTime = 0
		config.VehicleWeapons.VWpn_AirMissile_T1.EquipTime = 0
	end

	local function api(world)
		return world.controllers.VehicleWeaponController
	end

	local function click(world)
		world.mouse1Down()
		world.mouse1Up()
	end

	local WEAPON_CHECKS = {
		{
			"고정 포는 조준 원뿔 안으로 잘라 보낸다(대각선 위·오른쪽을 겨눠도 원뿔 반각)",
			function(make)
				local world = make()
				world.aimCameraAt(Vector3.new(200, 250, -100), Vector3.new(0, 100, 30))
				world.step(1)
				click(world)
				local sent = world.firedServer(FIRE)[1].args[2]
				return math.abs(angleFromForward(sent) - VehicleWeapons[CANNON].Mount.ConeHalfAngle) < 1e-6
			end,
		},
		{
			"슬롯 2 를 고르고 쏘면 Vehicle.Fire 의 slot 인자는 2",
			function(make)
				local world = make()
				world.step(1)
				api(world).setActiveSlot(2)
				click(world)
				return world.firedServer(FIRE)[1].args[1] == 2
			end,
		},
		{
			"R 은 활성 슬롯의 재장전을 요청한다(Vehicle.Reload 의 slot 인자)",
			function(make)
				local world = make()
				world.step(1)
				api(world).setActiveSlot(2)
				click(world)
				world.input.tap("R")
				local list = world.firedServer(RELOAD)
				return #list == 1 and list[1].args[1] == 2
			end,
		},
		{
			"서버 스냅샷의 미확인 발사는 쏜 슬롯에만 반영된다",
			function(make)
				local world = make(rapid)
				world.mouse1Down()
				world.stepFrames(2, 0.1)
				world.mouse1Up()
				local shots = #world.firedServer(FIRE)
				api(world).setActiveSlot(2)
				click(world)
				local missileFull = VehicleWeapons[Names.VehicleWeapon.AirMissile].MagazineSize
				-- 서버가 슬롯 1 의 발사는 전부 확인했고 슬롯 2 의 발사 하나만 남았다
				world.sendWeaponState(world.weaponSnapshot({
					Seq = 100,
					VehicleId = FIGHTER,
					LastFireSeq = shots,
					Slots = { { Mag = VehicleWeapons[CANNON].MagazineSize - shots }, { Mag = missileFull } },
				}))
				local missileMag = api(world).getState().Mag
				api(world).setActiveSlot(1)
				return missileMag == missileFull - 1
					and api(world).getState().Mag == VehicleWeapons[CANNON].MagazineSize - shots
			end,
		},
		{
			"내리면 활성 슬롯은 1 로 돌아간다",
			function(make)
				local world = make()
				api(world).setActiveSlot(2)
				world.unseatLocal()
				return api(world).getActiveSlot() == 1
			end,
		},
	}

	t.describe("VehicleWeaponController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(WEAPON_CHECKS, buildWeapon)
		end)

		for _, case in
			{
				{
					"고정 포 clamp 삭제(포탑 한계로 자름)",
					{ { "VehicleWeapon.clamp(s.isTurret, mount, toVec(", "VehicleWeapon.clampAim(mount, toVec(" } },
					"고정 포는 조준 원뿔 안으로 잘라 보낸다(대각선 위·오른쪽을 겨눠도 원뿔 반각)",
				},
				{
					"발사에 슬롯 번호 고정",
					{
						{
							"Net.fireServer(Names.Remote.VehicleFire, s.activeSlot, aim.Dir, now, s.fireSeq)",
							"Net.fireServer(Names.Remote.VehicleFire, 1, aim.Dir, now, s.fireSeq)",
						},
					},
					"슬롯 2 를 고르고 쏘면 Vehicle.Fire 의 slot 인자는 2",
				},
				{
					"재장전에 슬롯 번호 고정",
					{
						{
							"Net.fireServer(Names.Remote.VehicleReload, s.activeSlot)",
							"Net.fireServer(Names.Remote.VehicleReload, 1)",
						},
					},
					"R 은 활성 슬롯의 재장전을 요청한다(Vehicle.Reload 의 slot 인자)",
				},
				{
					"미확인 발사 기록을 슬롯 1 로 고정",
					{ { "s.fireSlots[s.fireSeq] = s.activeSlot", "s.fireSlots[s.fireSeq] = 1" } },
					"서버 스냅샷의 미확인 발사는 쏜 슬롯에만 반영된다",
				},
				{
					"내려도 활성 슬롯 유지",
					{
						{
							"selectSlot(s, PRIMARY_SLOT) -- 활성 해제에서 슬롯은 1 로",
							"selectSlot(s, s.activeSlot) -- 활성 해제에서 슬롯은 1 로",
						},
					},
					"내리면 활성 슬롯은 1 로 돌아간다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(WEAPON_CHECKS, buildWeapon, case[2], case[3])
			end)
		end
	end)

	-- 원뿔 규칙 자체(순수)가 포탑 한계와 다르다는 전제: 대각선 겨눔에서 두 방식의 결과가 갈린다(위 변이 시험의 근거)
	t.test(
		"전제: 같은 대각선 방향을 포탑 한계(clampAim)로 자르면 원뿔 반각보다 더 벌어진다",
		function()
			local mount = VehicleWeapons[CANNON].Mount
			local diagonal = { x = 0.6, y = 0.6, z = -0.5 }
			local box = VehicleWeapon.clampAim(mount, diagonal)
			local cone = VehicleWeapon.clampFixed(mount, diagonal)
			expect(angleFromForward(Vector3.new(box.Dir.x, box.Dir.y, box.Dir.z)) > mount.ConeHalfAngle + 1).toBe(true)
			expect(angleFromForward(Vector3.new(cone.Dir.x, cone.Dir.y, cone.Dir.z))).toBeNear(
				mount.ConeHalfAngle,
				1e-6
			)
		end
	)
end
