--!nonstrict
-- 7a단계 함선 무기 슬롯(Controllers/ShipController 의 슬롯 입력 → VehicleWeaponController 의 활성 슬롯) 시뮬레이션 스펙. 계약: docs/stages/stage-7a.md §3.8·§9.2, 결정 D-184.
-- 사양: "서버 권한: 데미지는 서버에서만 확정"(클라이언트는 슬롯 번호·방향·시각·번호만 보낸다) · "PC·모바일 모두 지원" · "승객은 사격하지 않는다". 진짜 컨트롤러·순수 규칙을 ClientWorld(opts.ship)의 가짜 세계에서 실행한다.
-- 확인하는 것: 1/2/Q 키·전환 버튼 → 활성 슬롯(채팅·처리된 입력·승객석·지상 차량·항공기는 무시)·무기 HUD 의 이름이 활성 슬롯 무기(구축함 함포/미사일·전함 주포/함포)·발사 Vehicle.Fire 의 slot 인자·
--   포탑 무기라 Vehicle.Aim 이 나감·내리면/갈아타면 슬롯 1·항모(무기 없음)는 슬롯 키가 아무것도 안 함.
-- 확인하지 못하는 것: 실제 마우스·터치·카메라 감각·포탑이 도는 모습·실제 서버 거절 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local ShipWorld = require("../../support/ShipWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local ShipConfig = t.load("shared/Config/Ship")
	local MapConfig = t.load("shared/Config/Map")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local AssetVehicles = t.load("shared/Assets/Vehicles")

	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local TANK, FIGHTER = "Mil_Tank_T1", "Mil_Fighter_T1"
	local NAVAL_GUN = Names.VehicleWeapon.NavalGun
	local HEAVY_GUN = Names.VehicleWeapon.HeavyNavalGun
	local MISSILE = Names.VehicleWeapon.ShipMissile
	local FIRE, RELOAD, AIM = Names.Remote.VehicleFire, Names.Remote.VehicleReload, Names.Remote.VehicleAim
	local WEAPON_STR = Strings.VehicleWeapon
	local STAND = ShipWorld.SEA_STAND
	local WATER_Y = MapConfig.GroundY - MapConfig.WaterDrop
	local EQUIP_WAIT = 2 -- 모든 함선 무기의 장착 대기가 끝난 뒤(초)

	local function hullY(id)
		return WATER_Y - ShipConfig.Stats[id].Draft + AssetVehicles[id].Size[2] / 2
	end

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "ProjectileController", "VehicleWeaponController", "ShipController" },
			ship = true,
			aircraft = o.aircraft,
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 104, 0) })
		world.addGround(WATER_Y)
		world.boot()
		return world
	end

	-- 함선에 앉는다(운전석). 화면 가운데가 선체 앞(동쪽) 멀리를 본다. 돌려주는 값: 모델, 좌석 표
	local function board(world, vehicleId, o)
		o = o or {}
		local id = vehicleId or DESTROYER
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = id })
		end)
		world.aimCameraAt(
			Vector3.new(STAND.x + 400, WATER_Y + 5, STAND.z),
			Vector3.new(STAND.x - 60, WATER_Y + 40, STAND.z)
		)
		return world.addDrivenShip(id, { position = Vector3.new(STAND.x, hullY(id), STAND.z), seat = o.seat })
	end

	local function weapon(world)
		return world.controllers.VehicleWeaponController
	end

	local function fires(world)
		return world.firedServer(FIRE)
	end

	local function click(world)
		world.mouse1Down()
		world.mouse1Up()
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("활성 슬롯 키·버튼", function()
		t.test("처음은 슬롯 1. 1/2 키로 직접 고르고 Q 는 한 바퀴 돈다. 내리면 다시 1", function()
			local world = newWorld()
			expect(weapon(world).getActiveSlot()).toBe(1)
			board(world)
			expect(weapon(world).getActiveSlot()).toBe(1)
			world.input.tap("Two")
			expect(weapon(world).getActiveSlot()).toBe(2)
			world.input.tap("One")
			expect(weapon(world).getActiveSlot()).toBe(1)
			world.input.tap("Q")
			expect(weapon(world).getActiveSlot()).toBe(2)
			world.input.tap("Q")
			expect(weapon(world).getActiveSlot()).toBe(1)
			world.input.tap("Two")
			world.unseatLocal()
			expect(weapon(world).getActiveSlot()).toBe(1) -- 활성 해제에서 1 로
			noProblems(world)
		end)

		t.test("처리된 입력(gameProcessed)·채팅 중이면 슬롯 키를 무시한다", function()
			local world = newWorld()
			board(world)
			world.input.tap("Two", true)
			expect(weapon(world).getActiveSlot()).toBe(1)
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.input.tap("Two")
			world.input.tap("Q")
			expect(weapon(world).getActiveSlot()).toBe(1)
		end)

		t.test(
			"승객석에서는 슬롯 키가 아무것도 하지 않는다(승객도 쏠 수 있게 풀어도 키는 운전석만). 앉지 않았을 때도 오류가 없다",
			function()
				local world = newWorld({
					config = function(config)
						config.Projectile.Vehicle.DriverOnly = false -- 승객도 쏠 수 있어 무기 컨트롤러는 활성이다 — 키는 운전석만
					end,
				})
				world.input.tap("Two")
				expect(weapon(world).getActiveSlot()).toBe(1)
				board(world, DESTROYER, { seat = "SeatP1" })
				world.input.tap("Two")
				world.input.tap("Q")
				expect(weapon(world).getActiveSlot()).toBe(1)
				noProblems(world)
			end
		)

		t.test("지상 차량·항공기 운전석에서는 함선 키가 아무것도 하지 않는다", function()
			local world = newWorld({ aircraft = true })
			world.setWeaponSnapshot(function()
				return world.weaponSnapshot({ VehicleId = FIGHTER })
			end)
			world.addDrivenAircraft(FIGHTER, { position = Vector3.new(0, 100, 0) })
			world.input.tap("Two") -- 항공기 입력은 AircraftController 의 몫(이 세계에는 없다)
			world.input.tap("Q")
			expect(weapon(world).getActiveSlot()).toBe(1)
			world.unseatLocal()
			world.setWeaponSnapshot(function()
				return world.weaponSnapshot({ VehicleId = TANK })
			end)
			world.addDrivenVehicle(TANK, { position = Vector3.new(80, 3, 0) })
			world.input.tap("Two")
			world.input.tap("Q")
			expect(weapon(world).getActiveSlot()).toBe(1)
		end)

		t.test("터치 전환 버튼은 다음 슬롯으로 돌린다", function()
			local world = newWorld({ touchOnly = true })
			board(world)
			world.tapButton(world.get("ShipHud", "SwitchButton"))
			expect(weapon(world).getActiveSlot()).toBe(2)
			world.tapButton(world.get("ShipHud", "SwitchButton"))
			expect(weapon(world).getActiveSlot()).toBe(1)
		end)

		t.test("항모(무기 없음)는 슬롯 키·순환 키가 아무것도 바꾸지 않는다", function()
			local world = newWorld()
			world.setWeaponSnapshot(false) -- 항모는 무기가 없어 서버도 상태를 주지 않는다
			world.addDrivenShip(CARRIER, { position = Vector3.new(STAND.x, hullY(CARRIER), STAND.z) })
			world.input.tap("Two")
			world.input.tap("Q")
			expect(weapon(world).getActiveSlot()).toBe(1)
			noProblems(world)
		end)

		t.test(
			"함선을 갈아타면 활성 슬롯은 1 에서 다시 시작하고 슬롯 수는 그 함선의 것이다",
			function()
				local world = newWorld()
				board(world)
				world.input.tap("Two")
				expect(weapon(world).getState().ActiveSlot).toBe(2)
				world.unseatLocal()
				board(world, BATTLESHIP)
				expect(weapon(world).getActiveSlot()).toBe(1)
				expect(weapon(world).getState().SlotCount).toBe(2)
			end
		)

		t.test(
			"무기 HUD 의 이름은 활성 슬롯의 무기다: 구축함 = 함포 → 미사일, 전함 = 주포 → 함포",
			function()
				for _, case in { { DESTROYER, NAVAL_GUN, MISSILE }, { BATTLESHIP, HEAVY_GUN, NAVAL_GUN } } do
					local world = newWorld()
					board(world, case[1])
					world.step(0.1)
					expect(world.get("VehicleWeaponHud", "Name").Text).toBe(WEAPON_STR.Names[case[2]])
					world.input.tap("Two")
					expect(world.get("VehicleWeaponHud", "Name").Text).toBe(WEAPON_STR.Names[case[3]])
					world.input.tap("Q")
					expect(world.get("VehicleWeaponHud", "Name").Text).toBe(WEAPON_STR.Names[case[2]])
				end
			end
		)
	end)

	t.describe("발사·재장전은 활성 슬롯 번호로 보낸다", function()
		t.test(
			"Vehicle.Fire 의 slot 인자 = 활성 슬롯, 발사 번호는 슬롯과 무관하게 1 부터 단조",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				click(world) -- 슬롯 1 함포
				world.input.tap("Two")
				click(world) -- 슬롯 2 미사일
				world.input.tap("One")
				world.step(1 / VehicleWeapons[NAVAL_GUN].RoundsPerMinute * 60 + 0.1) -- 함포 발사 간격
				click(world)
				local list = fires(world)
				expect(#list).toBe(3)
				local slots, seqs = {}, {}
				for index, record in list do
					expect(record.args.n).toBe(4)
					slots[index], seqs[index] = record.args[1], record.args[4]
					expect(record.args[2].Magnitude).toBeNear(1, 1e-9)
					expect(record.args[3] <= world.serverTime()).toBe(true) -- 서버 시각(미래가 아니다)
				end
				expect(slots).toEqual({ 1, 2, 1 })
				expect(seqs).toEqual({ 1, 2, 3 })
				noProblems(world)
			end
		)

		t.test("전함: 슬롯 1 = 주포, 슬롯 2 = 함포로 각각의 슬롯 번호를 보낸다", function()
			local world = newWorld()
			board(world, BATTLESHIP)
			world.step(EQUIP_WAIT)
			click(world)
			world.input.tap("Two")
			click(world)
			local list = fires(world)
			expect(#list).toBe(2)
			expect(list[1].args[1]).toBe(1)
			expect(list[2].args[1]).toBe(2)
		end)

		t.test("R 은 활성 슬롯만 재장전한다(Vehicle.Reload 의 slot 인자)", function()
			local world = newWorld()
			board(world)
			world.step(EQUIP_WAIT)
			world.input.tap("Two")
			click(world) -- 미사일 한 발
			world.input.tap("R")
			world.stepFrames(1, 0.05)
			expect(#world.firedServer(RELOAD)).toBe(1)
			expect(world.firedServer(RELOAD)[1].args[1]).toBe(2)
			world.input.tap("One") -- 슬롯 1 은 가득이라 재장전할 것이 없다
			world.input.tap("R")
			expect(#world.firedServer(RELOAD)).toBe(1)
		end)

		t.test("포탑 무기라 조준하면 Vehicle.Aim 이 나간다(고정 무기와 다르다)", function()
			local world = newWorld()
			board(world)
			world.step(EQUIP_WAIT)
			world.stepFrames(10, 0.1)
			expect(#world.firedServer(AIM) > 0).toBe(true)
		end)
	end)
end
