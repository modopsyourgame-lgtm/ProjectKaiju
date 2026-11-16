--!nonstrict
-- 6c단계 항공 무기 슬롯(Controllers/VehicleWeaponController 의 활성 슬롯·고정 무기 조준 + AircraftController 의 슬롯 입력) 시뮬레이션 스펙. 계약: docs/stages/stage-6c.md §3.8·§9.2, 결정 D-165.
-- 사양: "서버 권한: 데미지는 서버에서만 확정"(클라이언트는 슬롯 번호·방향·시각·번호만 보낸다) · "PC·모바일 모두 지원". 진짜 컨트롤러·순수 규칙(VehicleWeapon·WeaponRules)을 ClientWorld(opts.aircraft)의 가짜 세계에서 실행한다.
-- 확인하는 것: 1/2 키·휠·전환 버튼 → 활성 슬롯(채팅·처리된 입력·승객석은 무시)·발사 Vehicle.Fire 의 slot 인자·발사 번호는 슬롯과 무관하게 단조·슬롯별 예측 탄창과 서버 스냅샷 정정(슬롯별 미확인 발사 수)·
--   재장전은 활성 슬롯(Vehicle.Reload 의 slot 인자)·고정 무기 조준 원뿔(경계 안은 그대로, 밖은 원뿔 가장자리로 자름, 헬기 원뿔 축 기울임)·Vehicle.Aim 미전송·내리면/갈아타면 슬롯 1·API 검증·
--   슬롯이 하나인 차량(전차)은 6b 와 같음(기존 6b 시험이 그 동작 보존을 지킨다).
-- 확인하지 못하는 것: 실제 마우스·터치·카메라 감각·실제 서버 거절 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")

	local FIGHTER, HELI, TANK = "Mil_Fighter_T1", "Mil_Heli_T1", "Mil_Tank_T1"
	local CANNON, MISSILE = Names.VehicleWeapon.AutoCannon, Names.VehicleWeapon.AirMissile
	local ROCKETS, CHAINGUN = Names.VehicleWeapon.RocketPod, Names.VehicleWeapon.ChainGun
	local FIRE, RELOAD, AIM = Names.Remote.VehicleFire, Names.Remote.VehicleReload, Names.Remote.VehicleAim
	local WEAPON_STR = Strings.VehicleWeapon
	local EQUIP_WAIT = 1 -- 두 무기 모두 장착 대기(0.4·0.8 초)가 끝난 뒤

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "ProjectileController", "VehicleWeaponController", "AircraftController" },
			aircraft = true,
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 104, 0) })
		world.addGround(0)
		world.boot()
		return world
	end

	-- 항공기에 앉는다(운전석). 화면 가운데가 기수 방향 멀리를 본다. 돌려주는 값: 모델, 좌석 표
	local function board(world, vehicleId, o)
		o = o or {}
		local id = vehicleId or FIGHTER
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = id })
		end)
		world.aimCameraAt(Vector3.new(0, 100, -300), Vector3.new(0, 105, 30))
		return world.addDrivenAircraft(id, { position = Vector3.new(0, 100, 0), seat = o.seat })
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

	-- 기수 방향 기준 각도(도): 보낸 방향과 원뿔 축(방위 0·고각 pitch) 사이
	local function angleToAxis(direction, axisPitch)
		local axis = VehicleWeapon.dirOf(0, axisPitch)
		local unit = direction.Unit
		return math.deg(math.acos(math.clamp(unit.X * axis.x + unit.Y * axis.y + unit.Z * axis.z, -1, 1)))
	end

	t.describe("활성 슬롯 키·버튼", function()
		t.test(
			"처음은 슬롯 1. 1/2 키로 직접 고르고 휠은 한 바퀴 돈다. 내리면 다시 1",
			function()
				local world = newWorld()
				expect(weapon(world).getActiveSlot()).toBe(1)
				board(world)
				expect(weapon(world).getActiveSlot()).toBe(1)
				world.input.tap("Two")
				expect(weapon(world).getActiveSlot()).toBe(2)
				world.input.tap("One")
				expect(weapon(world).getActiveSlot()).toBe(1)
				world.input.scroll(1)
				expect(weapon(world).getActiveSlot()).toBe(2)
				world.input.scroll(-1)
				expect(weapon(world).getActiveSlot()).toBe(1)
				world.input.tap("Two")
				world.unseatLocal()
				expect(weapon(world).getActiveSlot()).toBe(1) -- 활성 해제에서 1 로
				noProblems(world)
			end
		)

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
			"승객석에서는 슬롯 키가 아무것도 하지 않는다. 앉지 않았을 때도 오류가 없다",
			function()
				local world = newWorld()
				world.input.tap("Two")
				expect(weapon(world).getActiveSlot()).toBe(1)
				board(world, HELI, { seat = "SeatP1" })
				world.input.tap("Two")
				world.input.tap("Q")
				expect(weapon(world).getActiveSlot()).toBe(1)
				noProblems(world)
			end
		)

		t.test("터치 전환 버튼은 다음 슬롯으로 돌린다", function()
			local world = newWorld({ touchOnly = true })
			board(world)
			world.tapButton(world.get("AircraftHud", "SwitchButton"))
			expect(weapon(world).getActiveSlot()).toBe(2)
			world.tapButton(world.get("AircraftHud", "SwitchButton"))
			expect(weapon(world).getActiveSlot()).toBe(1)
		end)

		t.test(
			"차량을 갈아타면 활성 슬롯은 1 에서 다시 시작하고 슬롯 수는 그 차량의 것이다",
			function()
				local world = newWorld()
				board(world)
				world.input.tap("Two")
				expect(weapon(world).getState().ActiveSlot).toBe(2)
				world.unseatLocal()
				board(world, HELI)
				expect(weapon(world).getActiveSlot()).toBe(1)
				expect(weapon(world).getState().SlotCount).toBe(2)
				world.unseatLocal()
				local _, seats = world.addVehicleModel(TANK, { position = Vector3.new(80, 3, 0) })
				world.seatLocal(seats.SeatDriver)
				expect(weapon(world).getState().SlotCount).toBe(1)
			end
		)

		t.test(
			"setActiveSlot: 없는 번호·정수가 아닌 값·활성이 아닐 때는 false 이고 아무것도 바꾸지 않는다",
			function()
				local world = newWorld()
				expect(weapon(world).setActiveSlot(2)).toBe(false) -- 아직 타지 않았다
				expect(weapon(world).cycleSlot(1)).toBe(1)
				board(world)
				for _, bad in { 0, 3, -1, 1.5, 0 / 0, math.huge, "2", false } do
					expect(weapon(world).setActiveSlot(bad)).toBe(false)
				end
				expect(weapon(world).getActiveSlot()).toBe(1)
				expect(weapon(world).setActiveSlot(1)).toBe(true) -- 이미 그 슬롯
				expect(weapon(world).setActiveSlot(2)).toBe(true)
				expect(weapon(world).cycleSlot(-1)).toBe(1) -- 이전 슬롯
				expect(weapon(world).cycleSlot(1)).toBe(2)
				expect(weapon(world).cycleSlot(1)).toBe(1) -- 한 바퀴
			end
		)

		t.test("무기 HUD 의 이름·탄약은 활성 슬롯의 무기를 보인다", function()
			local world = newWorld()
			board(world)
			world.step(0.1)
			local function shown()
				return world.get("VehicleWeaponHud", "Name").Text, world.get("VehicleWeaponHud", "Count").Text
			end
			local name, count = shown()
			expect(name).toBe(WEAPON_STR.Names[CANNON])
			expect(count).toBe(
				string.format(WEAPON_STR.Ammo, VehicleWeapons[CANNON].MagazineSize, VehicleWeapons[CANNON].ReserveAmmo)
			)
			world.input.tap("Two")
			name, count = shown()
			expect(name).toBe(WEAPON_STR.Names[MISSILE])
			expect(count).toBe(
				string.format(
					WEAPON_STR.Ammo,
					VehicleWeapons[MISSILE].MagazineSize,
					VehicleWeapons[MISSILE].ReserveAmmo
				)
			)
		end)
	end)

	t.describe("발사·재장전은 활성 슬롯 번호로 보낸다", function()
		t.test(
			"Vehicle.Fire 의 slot 인자 = 활성 슬롯, 발사 번호는 슬롯과 무관하게 1 부터 단조",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				click(world) -- Auto 무기: 누르는 순간 한 발
				world.input.tap("Two")
				click(world) -- Semi 미사일
				world.input.tap("One")
				world.step(0.2) -- 기관포 발사 간격(슬롯마다 따로 센다)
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

		t.test(
			"연사 중 슬롯을 바꾸면 연사가 멈춘다(누르고 있던 입력으로 다른 무기가 나가지 않는다)",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				world.mouse1Down()
				world.stepFrames(2, 0.1)
				expect(weapon(world).getState().Firing).toBe(true)
				local before = #fires(world)
				expect(before).toBeGreaterThan(1)
				world.input.tap("Two")
				expect(weapon(world).getState().Firing).toBe(false)
				world.stepFrames(5, 0.1)
				expect(#fires(world)).toBe(before)
				world.mouse1Up()
			end
		)

		t.test(
			"R 은 활성 슬롯만 재장전한다(Vehicle.Reload 의 slot 인자). 다른 슬롯의 재장전도 계속 흐른다",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				world.input.tap("Two")
				click(world) -- 미사일 한 발
				world.input.tap("R")
				world.stepFrames(1, 0.05)
				expect(#world.firedServer(RELOAD)).toBe(1)
				expect(world.firedServer(RELOAD)[1].args[1]).toBe(2)
				expect(world.get("VehicleWeaponHud", "Status").Text).toBe(WEAPON_STR.Reloading)
				world.input.tap("One") -- 슬롯 1 은 가득이라 재장전할 것이 없다
				expect(world.get("VehicleWeaponHud", "Status").Text).toBe("")
				world.input.tap("R")
				expect(#world.firedServer(RELOAD)).toBe(1)
				world.step(VehicleWeapons[MISSILE].ReloadTime + 0.5) -- 활성이 아닌 슬롯의 재장전도 끝난다
				world.input.tap("Two")
				expect(weapon(world).getState().Mag).toBe(VehicleWeapons[MISSILE].MagazineSize)
				expect(world.get("VehicleWeaponHud", "Status").Text).toBe("")
			end
		)
	end)

	t.describe("슬롯별 예측 탄창과 서버 스냅샷 정정", function()
		-- 슬롯 1 을 shots 발, 슬롯 2 를 1 발 쏜 세계(발사 번호 1..shots = 슬롯 1, shots + 1 = 슬롯 2)
		local function firedWorld()
			local world = newWorld({
				config = function(config)
					config.VehicleWeapons.VWpn_AutoCannon_T1.RoundsPerMinute = 6000
					config.VehicleWeapons.VWpn_AutoCannon_T1.EquipTime = 0
					config.VehicleWeapons.VWpn_AirMissile_T1.EquipTime = 0
				end,
			})
			board(world)
			world.mouse1Down()
			world.stepFrames(2, 0.1)
			world.mouse1Up()
			local shots = #fires(world)
			world.input.tap("Two")
			click(world)
			expect(#fires(world)).toBe(shots + 1)
			return world, shots
		end

		local function snapshot(world, seq, lastFireSeq, cannonMag, missileMag)
			world.sendWeaponState(world.weaponSnapshot({
				Seq = seq,
				VehicleId = FIGHTER,
				LastFireSeq = lastFireSeq,
				Slots = { { Mag = cannonMag }, { Mag = missileMag } },
			}))
		end

		t.test(
			"쏜 슬롯의 탄창만 줄어든다. 슬롯을 바꿔도 각 슬롯의 예측이 그대로다",
			function()
				local world, shots = firedWorld()
				expect(weapon(world).getState().Mag).toBe(VehicleWeapons[MISSILE].MagazineSize - 1)
				world.input.tap("One")
				expect(weapon(world).getState().Mag).toBe(VehicleWeapons[CANNON].MagazineSize - shots)
				world.input.tap("Two")
				expect(weapon(world).getState().Mag).toBe(VehicleWeapons[MISSILE].MagazineSize - 1)
			end
		)

		t.test(
			"표시 탄창 = 서버 탄창 - 그 슬롯의 미확인 발사 수(서버가 확인한 번호까지는 빼지 않는다)",
			function()
				local world, shots = firedWorld()
				local cannonFull, missileFull =
					VehicleWeapons[CANNON].MagazineSize, VehicleWeapons[MISSILE].MagazineSize
				-- 서버가 아직 아무것도 확인하지 않았다: 슬롯 1 은 shots 발, 슬롯 2 는 1 발 미확인
				snapshot(world, 100, 0, cannonFull, missileFull)
				expect(weapon(world).getState().Mag).toBe(missileFull - 1)
				world.input.tap("One")
				expect(weapon(world).getState().Mag).toBe(cannonFull - shots)
				-- 슬롯 1 의 발사는 전부 확인, 슬롯 2 의 발사(번호 shots + 1)는 아직: 서버 탄창이 그만큼 줄었다
				snapshot(world, 101, shots, cannonFull - shots, missileFull)
				expect(weapon(world).getState().Mag).toBe(cannonFull - shots)
				world.input.tap("Two")
				expect(weapon(world).getState().Mag).toBe(missileFull - 1)
				-- 전부 확인
				snapshot(world, 102, shots + 1, cannonFull - shots, missileFull - 1)
				expect(weapon(world).getState().Mag).toBe(missileFull - 1)
				-- 서버가 슬롯 2 의 발사를 거절(번호는 소비): 정정되어 다시 찬다
				snapshot(world, 103, shots + 1, cannonFull - shots, missileFull)
				expect(weapon(world).getState().Mag).toBe(missileFull)
				world.input.tap("One")
				expect(weapon(world).getState().Mag).toBe(cannonFull - shots)
			end
		)

		t.test(
			"스냅샷의 슬롯 무기가 지금 차량과 다르면 채택하지 않는다(다른 차량·Seq 낡음도)",
			function()
				local world = newWorld()
				board(world)
				local before = weapon(world).getState().SnapshotSeq
				world.sendWeaponState(world.weaponSnapshot({ VehicleId = HELI, Seq = 500 })) -- 다른 차량
				expect(weapon(world).getState().SnapshotSeq).toBe(before)
				local snap = world.weaponSnapshot({ VehicleId = FIGHTER, Seq = 501 })
				snap.Slots[2].WeaponId = ROCKETS -- 슬롯 2 의 무기가 다르다
				world.fire(Names.Remote.VehicleWeaponState, snap)
				expect(weapon(world).getState().SnapshotSeq).toBe(before)
				world.sendWeaponState(world.weaponSnapshot({ VehicleId = FIGHTER, Seq = 502 }))
				expect(weapon(world).getState().SnapshotSeq).toBe(502)
			end
		)
	end)

	t.describe("고정 무기 조준 원뿔(VehicleWeapon.clamp)", function()
		local function aimOutside(world, target)
			world.aimCameraAt(target, Vector3.new(0, 100, 30))
			world.step(EQUIP_WAIT)
		end

		t.test(
			"원뿔 안으로 겨누면 방향 그대로(한계 표시 없음), 밖이면 원뿔 가장자리로 잘라 보낸다(한계 표시)",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				click(world)
				local inside = fires(world)[1].args[2]
				expect(
					angleToAxis(inside, VehicleWeapons[CANNON].Mount.ConeAxisPitch)
						< VehicleWeapons[CANNON].Mount.ConeHalfAngle
				).toBe(true)
				expect(weapon(world).getState().AimLimited).toBe(false)
				world.step(0.3)
				-- 오른쪽 옆을 겨눈다(약 57° 벗어남)
				aimOutside(world, Vector3.new(200, 100, -100))
				expect(weapon(world).getState().AimLimited).toBe(true)
				click(world)
				local sent = fires(world)[2].args[2]
				expect(sent.Magnitude).toBeNear(1, 1e-9)
				expect(angleToAxis(sent, VehicleWeapons[CANNON].Mount.ConeAxisPitch)).toBeNear(
					VehicleWeapons[CANNON].Mount.ConeHalfAngle,
					1e-6
				)
				expect(sent.X > 0).toBe(true) -- 겨눈 쪽(오른쪽)으로 치우친 가장자리
			end
		)

		t.test("슬롯마다 자기 원뿔로 자른다(미사일 원뿔 ≠ 기관포 원뿔)", function()
			local world = newWorld()
			board(world)
			aimOutside(world, Vector3.new(200, 100, -100))
			world.input.tap("Two")
			click(world)
			local sent = fires(world)[1].args[2]
			expect(fires(world)[1].args[1]).toBe(2)
			expect(angleToAxis(sent, VehicleWeapons[MISSILE].Mount.ConeAxisPitch)).toBeNear(
				VehicleWeapons[MISSILE].Mount.ConeHalfAngle,
				1e-6
			)
		end)

		t.test(
			"헬기 기관포는 아래로 기울어진 축을 기준으로 자른다(위를 겨누면 축에서 원뿔 반각만큼)",
			function()
				local world = newWorld()
				board(world, HELI)
				world.step(EQUIP_WAIT)
				world.input.tap("Two") -- 슬롯 2 = 기관포
				aimOutside(world, Vector3.new(0, 400, -100)) -- 위쪽을 겨눈다
				click(world)
				local record = fires(world)[1]
				expect(record.args[1]).toBe(2)
				local mount = VehicleWeapons[CHAINGUN].Mount
				expect(angleToAxis(record.args[2], mount.ConeAxisPitch)).toBeNear(mount.ConeHalfAngle, 1e-6)
				expect(record.args[2].Y < 0.2).toBe(true) -- 축이 아래로 기울어 있어 위로 잘 못 든다
			end
		)

		t.test("고정 무기는 Vehicle.Aim 을 보내지 않는다(포탑 무기만)", function()
			local world = newWorld()
			board(world)
			world.step(EQUIP_WAIT)
			aimOutside(world, Vector3.new(200, 100, -100))
			world.stepFrames(10, 0.1)
			click(world)
			expect(#world.firedServer(AIM)).toBe(0)
		end)

		t.test(
			"슬롯이 하나인 차량(전차 포탑)은 6b 와 같다: 슬롯 키·순환이 아무것도 안 바꾸고 Vehicle.Aim 은 보낸다",
			function()
				local world = newWorld()
				world.setWeaponSnapshot(function()
					return world.weaponSnapshot({ VehicleId = TANK })
				end)
				world.addDrivenVehicle(TANK, { position = Vector3.new(0, 3, 0) })
				world.aimCameraAt(Vector3.new(30, 0, -80), Vector3.new(0, 10, 0))
				world.step(0.6)
				expect(weapon(world).getState().SlotCount).toBe(1)
				world.input.tap("Two")
				world.input.tap("Q")
				expect(weapon(world).getActiveSlot()).toBe(1)
				click(world)
				expect(fires(world)[1].args[1]).toBe(1)
				world.stepFrames(5, 0.1)
				expect(#world.firedServer(AIM)).toBeGreaterThan(0)
			end
		)
	end)
end
