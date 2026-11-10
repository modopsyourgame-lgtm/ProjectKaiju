--!nonstrict
-- 6a단계 vehicle-client 변이 시험(계약 §9.2): 컨트롤러의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   VehicleDriveController: 승객석에서 제약 생성 · 내려도 제약 유지 · 입력 무시 · 사망해도 유지 · 괴수에게도 제약 · 실제 속도 다시 맞추기 삭제(벽에 막혀도 가속)
--   VehicleController     : 낡은 스냅샷 채택 · 처리된 입력(gameProcessed)에도 V 키 · 응답 대기 중 중복 요청 · 창을 닫아도 폴링 계속 · 하차 요청에 인자 첨부
--   CombatController      : 탑승 중 전투 HUD 숨김 삭제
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
	local VehicleConfig = t.load("shared/Config/Vehicle")

	local DRIVE_FILE = "src/client/Controllers/VehicleDriveController.luau"
	local VEHICLE_FILE = "src/client/Controllers/VehicleController.luau"
	local COMBAT_FILE = "src/client/Controllers/CombatController.luau"
	local TANK = Names.Item.Mil_Tank_T1
	local POLL = VehicleConfig.Client.SnapshotPollSeconds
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

	local function start(world, controller)
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
	end

	local function baseWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = {},
			vehicle = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
		})
		world.player.UserId = 7
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		local Signal = world.loadShared("Util/Signal")
		world.profileChanged = Signal.new()
		world.controllers.DataController = {
			getProfile = function()
				return { Unlocked = { [TANK] = true } }
			end,
			ProfileChanged = world.profileChanged,
		}
		return world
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

	----------------------------------------------------------------------
	-- VehicleDriveController
	----------------------------------------------------------------------
	local function buildDrive(finds, faction)
		local world = baseWorld()
		start(world, loadSource(world, DRIVE_FILE, finds, nil))
		world.addLocalHuman({ faction = faction or "Military", position = Vector3.new(0, 11, 0) })
		local model, seats = world.addVehicleModel(TANK, { position = Vector3.new(0, 10, 0) })
		return world, model, seats
	end

	local function driveCount(world)
		return world.liveCount("LinearVelocity") + world.liveCount("AngularVelocity")
	end

	local function run(world, model, seconds, o)
		for _ = 1, math.floor(seconds / TICK + 0.5) do
			world.step(TICK)
			world.integrateVehicle(model, TICK, o)
		end
	end

	local DRIVE_CHECKS = {
		{
			"운전석에서는 제약이 생기고 승객석에서는 생기지 않는다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				local driver = driveCount(world)
				world.seatLocal(seats.SeatP1)
				return driver == 2 and driveCount(world) == 0
			end,
		},
		{
			"내리면 제약이 파괴된다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.unseatLocal()
				return driveCount(world) == 0 and world.heartbeatCount() == 0
			end,
		},
		{
			"좌석 입력(Throttle)이 속도가 된다",
			function(make)
				local world, model, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 1)
				local v = world.lastWrite(world.liveInstances("LinearVelocity")[1], "PlaneVelocity")
				return v.Y < 0
			end,
		},
		{
			"사망하면 제약이 파괴된다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.killHumanoid(world.localHumanoid())
				return driveCount(world) == 0
			end,
		},
		{
			"괴수 진영은 운전석에 앉아도 제약이 없다",
			function(make)
				local world, _, seats = make("Monster")
				world.seatLocal(seats.SeatDriver)
				return driveCount(world) == 0
			end,
		},
		{
			"벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다",
			function(make)
				local world, model, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 3)
				run(world, model, 2, { blocked = true })
				local v = world.lastWrite(world.liveInstances("LinearVelocity")[1], "PlaneVelocity")
				local first = VehicleConfig.Stats[TANK].Drive.Acceleration * TICK
				return math.abs(v.Y + first) < 1e-6
			end,
		},
	}

	t.describe("VehicleDriveController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(DRIVE_CHECKS, buildDrive)
		end)

		for _, case in
			{
				{
					"승객석에서 제약 생성",
					{ { 'readString(seat, Names.Attr.VehicleSeatRole) ~= "Driver"', "false" } },
					"운전석에서는 제약이 생기고 승객석에서는 생기지 않는다",
				},
				{
					"내려도 제약 유지",
					{ { "if rig ~= nil and (vehicle == nil or", "if false and (vehicle == nil or" } },
					"내리면 제약이 파괴된다",
				},
				{
					"입력 무시",
					{ { "Throttle = throttle,", "Throttle = 0," } },
					"좌석 입력(Throttle)이 속도가 된다",
				},
				{
					"사망해도 제약 유지",
					{ { "if humanoid == nil or not isAlive(player, humanoid) then", "if humanoid == nil then" } },
					"사망하면 제약이 파괴된다",
				},
				{
					"괴수에게도 제약",
					{ { "if faction == nil or faction == Names.Faction.Monster then", "if faction == nil then" } },
					"괴수 진영은 운전석에 앉아도 제약이 없다",
				},
				{
					"실제 속도 다시 맞추기 삭제",
					{ { "rig.State = { Speed = VehicleDrive.forwardSpeed(actual.X, actual.Z, look.X, look.Z) }", "" } },
					"벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(DRIVE_CHECKS, buildDrive, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- VehicleController
	----------------------------------------------------------------------
	local VIEWS = { "VehicleHudView", "VehicleSummonView" }

	local function buildVehicle(finds, touch)
		local world = baseWorld({ touchOnly = touch })
		start(world, loadSource(world, VEHICLE_FILE, finds, VIEWS))
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 11, 0) })
		return world
	end

	local function getStateCount(world)
		return #world.requestsTo(Names.Remote.VehicleGetState)
	end

	local function backdropVisible(world)
		return world.get("VehicleSummon", "Backdrop").Visible == true
	end

	local VEHICLE_CHECKS = {
		{
			"낡은 스냅샷(Seq 가 작음)은 채택하지 않는다",
			function(make)
				local world = make()
				world.setSnapshot(world.vehicleSnapshot({ Seq = 10, Pads = { Ground = "Busy" } }))
				world.click(world.get("VehicleSummonOpen", "OpenButton"))
				world.setSnapshot(world.vehicleSnapshot({ Seq = 3, Pads = { Ground = "Ready" } }))
				world.step(POLL)
				return string.find(world.get("VehicleSummon", "Row_" .. TANK .. ".Status").Text, "사용 중", 1, true)
					~= nil
			end,
		},
		{
			"처리된 입력(gameProcessed)의 V 키는 창을 열지 않는다",
			function(make)
				local world = make()
				world.key("V", true)
				return not backdropVisible(world)
			end,
		},
		{
			"응답을 기다리는 동안 다시 눌러도 소환 요청은 하나뿐이다",
			function(make)
				local world = make()
				world.click(world.get("VehicleSummonOpen", "OpenButton"))
				world.server[Names.Remote.VehicleSummon] = function()
					return coroutine.yield(ClientWorld.PENDING)
				end
				local button = world.get("VehicleSummon", "Row_" .. TANK .. ".Summon")
				world.click(button)
				world.click(button)
				return #world.requestsTo(Names.Remote.VehicleSummon) == 1
			end,
		},
		{
			"창을 닫으면 조회를 멈춘다",
			function(make)
				local world = make()
				world.click(world.get("VehicleSummonOpen", "OpenButton"))
				world.click(world.get("VehicleSummon", "Close"))
				local count = getStateCount(world)
				world.step(POLL * 3)
				return getStateCount(world) == count
			end,
		},
		{
			"하차 요청(Vehicle.Exit)은 인자가 없다",
			function(make)
				local world = make(true)
				local _, seats = world.addVehicleModel(TANK, { position = Vector3.new(0, 10, 0) })
				world.seatLocal(seats.SeatDriver)
				world.click(world.get("VehicleHud", "ExitButton"))
				local calls = world.firedServer(Names.Remote.VehicleExit)
				return #calls == 1 and calls[1].args.n == 0
			end,
		},
	}

	t.describe("VehicleController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(VEHICLE_CHECKS, buildVehicle)
		end)

		for _, case in
			{
				{
					"낡은 스냅샷 채택",
					{ { "if not VehicleUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then", "if false then" } },
					"낡은 스냅샷(Seq 가 작음)은 채택하지 않는다",
				},
				{
					"처리된 입력에도 V 키",
					{
						{
							"if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then",
							"if s.destroyed then",
						},
					},
					"처리된 입력(gameProcessed)의 V 키는 창을 열지 않는다",
				},
				{
					"응답 대기 중 중복 요청",
					{
						{
							'if s.destroyed or s.busy or not s.open or type(vehicleId) ~= "string" then',
							'if s.destroyed or not s.open or type(vehicleId) ~= "string" then',
						},
					},
					"응답을 기다리는 동안 다시 눌러도 소환 요청은 하나뿐이다",
				},
				{
					"창을 닫아도 폴링 계속",
					{
						{ "while not s.destroyed and s.open and s.pollToken == token do", "while not s.destroyed do" },
						{ "if s.destroyed or not s.open or s.pollToken ~= token then", "if s.destroyed then" },
					},
					"창을 닫으면 조회를 멈춘다",
				},
				{
					"하차 요청에 인자 첨부",
					{ { "Net.fireServer(Names.Remote.VehicleExit)", "Net.fireServer(Names.Remote.VehicleExit, 1)" } },
					"하차 요청(Vehicle.Exit)은 인자가 없다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(VEHICLE_CHECKS, buildVehicle, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- CombatController (탑승 중 전투 HUD 숨김 한 줄)
	----------------------------------------------------------------------
	local COMBAT_VIEWS = { "CombatHudView", "CombatFx" }

	local function buildCombat(finds)
		local world = baseWorld()
		world.server[Names.Remote.CombatGetState] = function()
			return nil
		end
		-- 좌석 변화를 전투 컨트롤러에 알리는 쪽(VehicleController)도 같이 돌린다(원본)
		local combat = loadSource(world, COMBAT_FILE, finds, COMBAT_VIEWS)
		local vehicle = loadSource(world, VEHICLE_FILE, nil, VIEWS)
		world.controllers.CombatController = combat
		world.controllers.VehicleController = vehicle
		start(world, combat)
		start(world, vehicle)
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 11, 0) })
		world.fire(Names.Remote.CombatState, {
			Seq = 1,
			LastFireSeq = 0,
			Equipped = 1,
			Slots = { { WeaponId = "Wpn_Rifle_T1", Source = "Default", Mag = 30, Reserve = 120 } },
			ServerTime = world.serverTime(),
		})
		world.step(0.5)
		return world
	end

	local COMBAT_CHECKS = {
		{
			"차량 좌석에 앉으면 전투 HUD 가 숨고 내리면 다시 보인다",
			function(make)
				local world = make()
				local shownBefore = world.get("Combat", "Hud").Visible == true
				local _, seats = world.addVehicleModel(TANK, { position = Vector3.new(0, 10, 0) })
				world.seatLocal(seats.SeatDriver)
				world.step(TICK)
				local hiddenSeated = world.get("Combat", "Hud").Visible == false
				world.unseatLocal()
				world.step(TICK)
				return shownBefore and hiddenSeated and world.get("Combat", "Hud").Visible == true
			end,
		},
	}

	t.describe("CombatController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(COMBAT_CHECKS, buildCombat)
		end)

		t.test("변이: 전투 HUD 숨김 삭제 → 잡힌다", function()
			expectCaught(
				COMBAT_CHECKS,
				buildCombat,
				{ { "and not VehicleUiState.shouldHideCombatHud(isSeated(player))", "" } },
				"차량 좌석에 앉으면 전투 HUD 가 숨고 내리면 다시 보인다"
			)
		end)
	end)
end
