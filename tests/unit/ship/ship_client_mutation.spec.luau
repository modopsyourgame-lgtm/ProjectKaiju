--!nonstrict
-- 7a단계 ship-client 변이 시험(계약 §9.2): 컨트롤러의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   ShipDriveController : 승객석에서 제약 생성 · 내려도 제약 유지 · 괴수에게도 제약 · 사망해도 유지 · 파괴돼도 유지 · 추력 입력 무시 · 실제 속도 다시 맞추기 삭제 · 수면 유지 삭제 ·
--                         탐침 삭제 · 막힘 문구 유지 삭제 · 마스크 형식 검사 삭제 · 재시도 삭제 · 재시도 상한 삭제 · MapReady 기다림 삭제
--   ShipController      : 슬롯 직접 선택 무시 · 순환 키 무시 · 승객도 슬롯 전환 · 채팅 중에도 전환 · 함선이 아닌 차량에서도 동작 · 터치 전환 버튼 무시
--   VehicleController   : NavBlocked 전달 삭제('항행 불가 구간' 문구가 6a 운전 HUD 에 안 나옴)
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다.
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local ShipWorld = require("../../support/ShipWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect
	local ShipConfig = t.load("shared/Config/Ship")
	local MapConfig = t.load("shared/Config/Map")
	local Strings = t.load("shared/Config/Strings")
	local AssetVehicles = t.load("shared/Assets/Vehicles")

	local DRIVE_FILE = "src/client/Controllers/ShipDriveController.luau"
	local SHIP_FILE = "src/client/Controllers/ShipController.luau"
	local VEHICLE_FILE = "src/client/Controllers/VehicleController.luau"
	local DESTROYER = "Mil_Destroyer_T1"
	local STAND = ShipWorld.SEA_STAND
	local SEA_MIN_X = ShipWorld.SEA_MIN_X
	local WATER_Y = MapConfig.GroundY - MapConfig.WaterDrop
	local HULL_Y = WATER_Y - ShipConfig.Stats[DESTROYER].Draft + AssetVehicles[DESTROYER].Size[2] / 2
	local REACH = AssetVehicles[DESTROYER].Size[3] / 2 + ShipConfig.Nav.ProbeMargin
	local RETRY = ShipConfig.Client.NavFetchRetrySeconds
	local MAX_ATTEMPTS = ShipConfig.Client.NavFetchMaxAttempts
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
			ship = true,
			touchOnly = o.touchOnly,
			aircraft = o.aircraft,
			config = o.config,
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
			world.integrateShip(model, TICK)
		end
	end

	local function linearOf(world)
		return world.liveInstances("LinearVelocity")[1]
	end

	local function westwardFrame(centerX, yOffset)
		return CFrame.new(centerX, HULL_Y + (yOffset or 0), STAND.z) * CFrame.Angles(0, math.rad(90), 0)
	end

	----------------------------------------------------------------------
	-- ShipDriveController
	----------------------------------------------------------------------
	local function buildDrive(finds, faction)
		local world = newWorld({})
		local drive = loadSource(world, DRIVE_FILE, finds)
		world.controllers.ShipDriveController = drive
		startController(world, drive)
		world.addLocalHuman({ faction = faction or "Military", position = Vector3.new(0, 50, 0) })
		local model, seats = world.addVehicleModel(
			DESTROYER,
			{ position = Vector3.new(STAND.x, HULL_Y, STAND.z), yaw = ShipWorld.SHIP_SPAWN_YAW }
		)
		return world, model, seats
	end

	-- 해안 앞(탐침점이 해안선 바깥)에서 서쪽을 보고 앉은 함선. mapReady = MapReady 를 켠다(기본 켬)
	local function atShore(make, mapReady)
		local world, model, seats = make()
		if mapReady ~= false then
			world.setMapReady(true)
		end
		world.setVehicleCFrame(model, westwardFrame(SEA_MIN_X + REACH - 5))
		world.seatLocal(seats.SeatDriver)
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
			"좌석 입력(Throttle)이 속도가 된다",
			function(make)
				local world, model, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 1)
				return linearOf(world).VectorVelocity.X > 0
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
			"선체가 파괴되면(VehicleHealth 0) 제약이 파괴된다",
			function(make)
				local world, model, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.setVehicleAttr(model, "VehicleHealth", 0)
				return constraintCount(world) == 0
			end,
		},
		{
			"해안·벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다",
			function(make)
				local world, model, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 2)
				for _ = 1, 10 do
					world.setAssemblyVelocity(model, Vector3.zero)
					world.step(TICK)
				end
				return math.abs(linearOf(world).VectorVelocity.X) < 5
			end,
		},
		{
			"목표 높이보다 높이 떠 있으면 수직 속도가 아래로 향한다(수면 유지)",
			function(make)
				local world, model, seats = make()
				world.setVehicleCFrame(
					model,
					CFrame.new(STAND.x, HULL_Y + 3, STAND.z) * CFrame.Angles(0, math.rad(270), 0)
				)
				world.seatLocal(seats.SeatDriver)
				world.step(TICK)
				return linearOf(world).VectorVelocity.Y < -1
			end,
		},
		{
			"해안 앞에서 전진 속도가 0 이고 막힘이 보고된다(탐침)",
			function(make)
				local world, model, seats = atShore(make)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, 1)
				return linearOf(world).VectorVelocity.X == 0
					and world.controllers.ShipDriveController.getShipInfo().Blocked == true
			end,
		},
		{
			"막힘 문구는 풀린 뒤에도 BlockedClearSeconds 동안 유지된다",
			function(make)
				local world, model, seats = atShore(make)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				world.setVehicleCFrame(model, westwardFrame(SEA_MIN_X + REACH + 200))
				world.setThrottle(seats.SeatDriver, 0)
				world.step(TICK)
				return world.controllers.ShipDriveController.getShipInfo().Blocked == true
			end,
		},
		{
			"형식 불량 응답은 마스크로 채택하지 않는다",
			function(make)
				local world = make()
				world.setNavMaskResponse({ Version = 2, Data = 5 })
				world.setMapReady(true)
				return world.controllers.ShipDriveController.isNavMaskReady() == false
			end,
		},
		{
			"MapReady 전에는 항행 마스크를 부르지 않는다",
			function(make)
				local world = make()
				world.step(RETRY)
				return world.navMaskCalls() == 0
			end,
		},
		{
			"실패한 조회는 NavFetchRetrySeconds 뒤 다시 부른다",
			function(make)
				local world = make()
				world.setNavMaskResponse(false)
				world.setMapReady(true)
				world.step(RETRY + TICK)
				return world.navMaskCalls() == 2
			end,
		},
		{
			"계속 실패해도 NavFetchMaxAttempts 번에서 포기한다",
			function(make)
				local world = make()
				world.setNavMaskResponse(false)
				world.setMapReady(true)
				world.step(RETRY * (MAX_ATTEMPTS + 5))
				return world.navMaskCalls() == MAX_ATTEMPTS
			end,
		},
	}

	t.describe("ShipDriveController 변이", function()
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
					"괴수에게도 제약",
					{ { "if faction == nil or faction == Names.Faction.Monster then", "if faction == nil then" } },
					"괴수 진영은 운전석에 있어도 제약이 없다",
				},
				{
					"사망해도 유지",
					{ { "if humanoid == nil or not isAlive(player, humanoid) then", "if humanoid == nil then" } },
					"사망하면 제약이 파괴된다",
				},
				{
					"파괴돼도 유지",
					{ { "if health ~= nil and health <= 0 then", "if false then" } },
					"선체가 파괴되면(VehicleHealth 0) 제약이 파괴된다",
				},
				{
					"추력 입력 무시",
					{ { "{ Throttle = throttle, Steer = steer },", "{ Throttle = 0, Steer = steer }," } },
					"좌석 입력(Throttle)이 속도가 된다",
				},
				{
					"실제 속도 다시 맞추기 삭제",
					{ { "Speed = ShipDrive.measuredSpeed(previous, actual.X, actual.Z),", "Speed = previous.Speed," } },
					"해안·벽에 막혀 실제 속도가 0 이면 가속이 이어지지 않는다",
				},
				{
					"수면 유지 삭제",
					{ { "Y = position.Y,", "Y = nil," } },
					"목표 높이보다 높이 떠 있으면 수직 속도가 아래로 향한다(수면 유지)",
				},
				{
					"탐침 삭제",
					{ { "Navigable = navigable,", "Navigable = nil," } },
					"해안 앞에서 전진 속도가 0 이고 막힘이 보고된다(탐침)",
				},
				{
					"막힘 문구 유지 삭제",
					{ { "rig.BlockedHold = s.ship.Nav.BlockedClearSeconds", "rig.BlockedHold = 0" } },
					"막힘 문구는 풀린 뒤에도 BlockedClearSeconds 동안 유지된다",
				},
				{
					"마스크 형식 검사 삭제",
					{
						{
							"pcall(NavPack.decode, packed, s.ship.NavMaskNet.MaxPayloadChars)",
							"pcall(function() return packed end)",
						},
					},
					"형식 불량 응답은 마스크로 채택하지 않는다",
				},
				{
					"MapReady 기다림 삭제",
					{ { "return workspace:GetAttribute(Names.Attr.MapReady) == true", "return true" } },
					"MapReady 전에는 항행 마스크를 부르지 않는다",
				},
				{
					"재시도 삭제",
					{ { "if s.fetchAttempts < s.client.NavFetchMaxAttempts then", "if false then" } },
					"실패한 조회는 NavFetchRetrySeconds 뒤 다시 부른다",
				},
				{
					"재시도 상한 삭제",
					{ { "if s.fetchAttempts < s.client.NavFetchMaxAttempts then", "if true then" } },
					"계속 실패해도 NavFetchMaxAttempts 번에서 포기한다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(DRIVE_CHECKS, buildDrive, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- ShipController (슬롯 입력은 원본 VehicleWeaponController 를 부른다)
	----------------------------------------------------------------------
	local function buildShip(finds, touch)
		local world = newWorld(
			{ "ShipDriveController", "VehicleWeaponController" },
			{ touchOnly = touch, aircraft = true }
		)
		local controller = loadSource(world, SHIP_FILE, finds, { "ShipHudView" })
		world.controllers.ShipController = controller
		startController(world, controller)
		world.start()
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = DESTROYER })
		end)
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 104, 0) })
		return world
	end

	local function boardShip(world, seat)
		return world.addDrivenShip(DESTROYER, { seat = seat })
	end

	local SHIP_CHECKS = {
		{
			"1/2 키로 무기 슬롯을 직접 고른다",
			function(make)
				local world = make()
				boardShip(world)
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
				boardShip(world)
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
				boardShip(world, "SeatP1")
				world.input.tap("Two")
				return world.controllers.VehicleWeaponController.getActiveSlot() == 1
			end,
		},
		{
			"채팅 중이거나 처리된 입력이면 슬롯 키를 무시한다",
			function(make)
				local world = make()
				boardShip(world)
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.input.tap("Two")
				world.input.focusTextBox(nil)
				world.input.tap("Two", true)
				return world.controllers.VehicleWeaponController.getActiveSlot() == 1
			end,
		},
		{
			"함선이 아닌 차량(항공기) 운전석에서는 함선 슬롯 키가 아무것도 하지 않는다",
			function(make)
				local world = make()
				world.setWeaponSnapshot(function()
					return world.weaponSnapshot({ VehicleId = "Mil_Fighter_T1" })
				end)
				-- 슬롯이 둘인 비함선 차량이 필요해 항공기를 쓴다(이 세계에는 AircraftController 가 없어 항공기 키 입력은 없다)
				local _, seats = world.addVehicleModel("Mil_Fighter_T1", { position = Vector3.new(0, 120, 0) })
				world.seatLocal(seats.SeatDriver)
				world.input.tap("Two")
				return world.controllers.VehicleWeaponController.getActiveSlot() == 1
			end,
		},
		{
			"터치 전환 버튼은 다음 슬롯으로 돌린다",
			function(make)
				local world = make(true)
				boardShip(world)
				world.tapButton(world.get("ShipHud", "SwitchButton"))
				return world.controllers.VehicleWeaponController.getActiveSlot() == 2
			end,
		},
	}

	t.describe("ShipController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(SHIP_CHECKS, buildShip)
		end)

		for _, case in
			{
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
					{
						{
							'if info == nil or info.Role ~= "Driver" then\n\t\treturn -- 무기',
							"if info == nil then\n\t\treturn -- 무기",
						},
					},
					"승객석에서는 슬롯 키가 아무것도 하지 않는다",
				},
				{
					"채팅 중에도 전환",
					{ { "if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then", "if false then" } },
					"채팅 중이거나 처리된 입력이면 슬롯 키를 무시한다",
				},
				{
					"함선이 아닌 차량에서도 동작",
					{ { ' or info.Class ~= "Ship" then', " then" } },
					"함선이 아닌 차량(항공기) 운전석에서는 함선 슬롯 키가 아무것도 하지 않는다",
				},
				{
					"터치 전환 버튼 무시",
					{ { "if not s.destroyed and s.driving then", "if false then" } },
					"터치 전환 버튼은 다음 슬롯으로 돌린다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(SHIP_CHECKS, buildShip, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- VehicleController (6a 운전 HUD 로 NavBlocked 전달)
	----------------------------------------------------------------------
	local function buildVehicle(finds)
		local world = newWorld({ "ShipDriveController" })
		local controller = loadSource(world, VEHICLE_FILE, finds, { "VehicleHudView", "VehicleSummonView" })
		world.controllers.VehicleController = controller
		startController(world, controller)
		world.start()
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 50, 0) })
		local model, seats =
			world.addVehicleModel(DESTROYER, { position = Vector3.new(STAND.x, HULL_Y, STAND.z), yaw = 90 })
		return world, model, seats
	end

	local VEHICLE_CHECKS = {
		{
			"해안 앞에서 막히면 6a 운전 HUD 속도 문구 뒤에 '항행 불가 구간' 이 붙는다",
			function(make)
				local world, model, seats = atShore(make)
				world.setThrottle(seats.SeatDriver, 1)
				run(world, model, TICK)
				world.step(0.5)
				return string.find(world.get("VehicleHud", "Speed").Text, Strings.Vehicle.ShipNavBlocked, 1, true)
					~= nil
			end,
		},
		{
			"막히지 않았으면 6a 운전 HUD 문구에 경고가 없다",
			function(make)
				local world, _, seats = make()
				world.seatLocal(seats.SeatDriver)
				world.step(0.5)
				return string.find(world.get("VehicleHud", "Speed").Text, Strings.Vehicle.ShipNavBlocked, 1, true)
					== nil
			end,
		},
	}

	t.describe("VehicleController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(VEHICLE_CHECKS, buildVehicle)
		end)

		t.test("변이: NavBlocked 전달 삭제 → 잡힌다", function()
			expectCaught(
				VEHICLE_CHECKS,
				buildVehicle,
				{ { "NavBlocked = shipNavBlocked(s),", "NavBlocked = false," } },
				"해안 앞에서 막히면 6a 운전 HUD 속도 문구 뒤에 '항행 불가 구간' 이 붙는다"
			)
		end)
	end)
end
