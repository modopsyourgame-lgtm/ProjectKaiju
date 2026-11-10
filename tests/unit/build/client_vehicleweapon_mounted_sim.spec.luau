--!nonstrict
-- 10b단계 거치 무기(Controllers/VehicleWeaponController 의 weaponsOfMounted·weaponAtMounted 호출 지점) 시뮬레이션 스펙. 계약: docs/stages/stage-10b.md §3.5·§3.9·§9, 결정 D-274.
-- 사양: "차량 위 무기 거치(민간인이 얻을 수 있는 무기만)" "서버 권한: 데미지는 서버에서만 확정" "PC 와 모바일 모두 지원". 6b 차량 무기 체계를 그대로 쓴다(새 입력·새 리모트 없음).
-- 확인하는 것: 정적 무기가 없는 민간 차량은 차량 Model 의 Attr MountedWeapon 이 슬롯 1 이 되어 운전석에서만 HUD·발사 입력이 켜진다(거치가 없으면 6b 와 똑같이 꺼짐)·앉은 채 속성이 바뀌어도 따라감·
--   승객석·Config 에 없는 무기 ID 는 무시·정적 무기가 있는 차량은 거치 속성이 있어도 정적 무기가 이긴다(6b 동작 그대로)·발사 = 기존 Vehicle.Fire(슬롯 1 …) 하나뿐(새 리모트 없음).
-- 확인하지 못하는 것: 실제 투사체 비행·피해(서버 시험이 본다)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")

	local GUI = "VehicleWeaponHud"
	local FIRE = Names.Remote.VehicleFire
	local CIVILIAN_ID, TANK_ID = "Civ_Vehicle_1", "Mil_Tank_T1"
	local MOUNT_SMG, MOUNT_RIFLE = Names.VehicleWeapon.MountSmg, Names.VehicleWeapon.MountRifle
	local TANK_CANNON = Names.VehicleWeapon.TankCannon
	local S = Strings.VehicleWeapon

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "ProjectileController", "VehicleController", "VehicleWeaponController" },
			projectile = true,
			mod = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Civilian", position = Vector3.new(0, 4, 0) })
		world.addGround(0)
		world.aimCameraAt(Vector3.new(0, 0, -80), Vector3.new(0, 10, 0))
		world.boot()
		return world
	end

	-- 거치 무기 한 개짜리 서버 스냅샷(정적 무기가 없어 ProjectileWorld.weaponSnapshot 을 못 쓴다)
	local function mountedSnapshot(world, vehicleId, weaponId)
		local cfg = VehicleWeapons[weaponId]
		return {
			Seq = world.weaponSeq(),
			VehicleId = vehicleId,
			LastFireSeq = 0,
			Slots = { { WeaponId = weaponId, Mag = cfg.MagazineSize, Reserve = cfg.ReserveAmmo } },
			ServerTime = world.serverTime(),
		}
	end

	-- 차량에 앉는다. o = { vehicleId, mounted = 거치 무기 ID, seat }
	local function board(world, o)
		o = o or {}
		local vehicleId = o.vehicleId or CIVILIAN_ID
		local seq = 0
		world.weaponSeq = function()
			seq += 1
			return seq
		end
		if o.mounted ~= nil then
			world.setWeaponSnapshot(function()
				return mountedSnapshot(world, vehicleId, o.mounted)
			end)
		end
		local model, seats = world.addVehicleModel(vehicleId, {
			position = Vector3.new(0, 3, 0),
			attrs = if o.mounted ~= nil then { [Names.Attr.MountedWeapon] = o.mounted } else nil,
		})
		world.seatLocal(seats[o.seat or "SeatDriver"])
		return model
	end

	local function visible(world)
		return world.get(GUI, "Hud").Visible == true
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
	end

	t.describe("거치 무기가 슬롯 1 이 된다", function()
		t.test(
			"거치 속성이 없는 민간 차량 운전석에서는 HUD 도 발사도 없다(6b 와 같다)",
			function()
				local world = newWorld()
				board(world)
				expect(visible(world)).toBe(false)
				world.mouse1Click()
				expect(#world.firedServer(FIRE)).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"거치 속성이 있는 차량 운전석에 앉으면 HUD 가 보이고 무기 이름·탄약이 나온다",
			function()
				local world = newWorld()
				board(world, { mounted = MOUNT_SMG })
				expect(visible(world)).toBe(true)
				expect(world.get(GUI, "Name").Text).toBe(S.Names[MOUNT_SMG])
				expect(world.get(GUI, "Count").Text).toBe(
					string.format(S.Ammo, VehicleWeapons[MOUNT_SMG].MagazineSize, VehicleWeapons[MOUNT_SMG].ReserveAmmo)
				)
				noProblems(world)
			end
		)

		t.test("좌클릭 = 기존 Vehicle.Fire(슬롯 1, …) 한 종류뿐이다(새 리모트 없음)", function()
			local world = newWorld()
			board(world, { mounted = MOUNT_RIFLE })
			world.step(1) -- 장착 대기(EquipSeconds) 뒤에 쏠 수 있다
			world.mouse1Click()
			local fired = world.firedServer(FIRE)
			expect(#fired >= 1).toBe(true)
			expect(fired[1].args[1]).toBe(1)
			noProblems(world)
		end)

		t.test(
			"앉은 채 거치 속성이 지워지면 꺼지고 다시 생기면 켜진다(무기 ID 가 바뀌면 이름도 바뀐다)",
			function()
				local world = newWorld()
				local car = board(world, { mounted = MOUNT_SMG })
				expect(visible(world)).toBe(true)
				world.setMountedWeapon(car, nil)
				expect(visible(world)).toBe(false)
				world.setWeaponSnapshot(function()
					return mountedSnapshot(world, CIVILIAN_ID, MOUNT_RIFLE) -- 서버가 새 거치 무기 상태를 준다
				end)
				world.setMountedWeapon(car, MOUNT_RIFLE)
				expect(visible(world)).toBe(true)
				expect(world.get(GUI, "Name").Text).toBe(S.Names[MOUNT_RIFLE])
			end
		)

		t.test("승객석에서는 보이지 않는다(운전자만 쏜다)", function()
			local world = newWorld()
			board(world, { mounted = MOUNT_SMG, seat = "SeatP1" })
			expect(visible(world)).toBe(false)
		end)

		t.test("내리면 HUD 가 꺼진다", function()
			local world = newWorld()
			board(world, { mounted = MOUNT_SMG })
			world.unseatLocal()
			expect(visible(world)).toBe(false)
		end)
	end)

	t.describe("정적 무기·모르는 무기", function()
		t.test(
			"정적 무기가 있는 차량은 거치 속성이 있어도 정적 무기가 슬롯 1 이다(6b 동작 그대로)",
			function()
				local world = newWorld()
				world.setWeaponSnapshot(function()
					return world.weaponSnapshot({ VehicleId = TANK_ID })
				end)
				local model, seats = world.addVehicleModel(TANK_ID, {
					position = Vector3.new(0, 3, 0),
					attrs = { [Names.Attr.MountedWeapon] = MOUNT_SMG },
				})
				world.seatLocal(seats.SeatDriver)
				expect(model:GetAttribute(Names.Attr.MountedWeapon)).toBe(MOUNT_SMG)
				expect(visible(world)).toBe(true)
				expect(world.get(GUI, "Name").Text).toBe(S.Names[TANK_CANNON])
			end
		)

		t.test("Config 에 없는 거치 무기 ID 는 무시하고(HUD 꺼짐) 오류를 기록한다", function()
			local world = newWorld()
			local model, seats = world.addVehicleModel(CIVILIAN_ID, {
				position = Vector3.new(0, 3, 0),
				attrs = { [Names.Attr.MountedWeapon] = "VWpn_Nope" },
			})
			world.seatLocal(seats.SeatDriver)
			expect(model).never.toBeNil()
			expect(visible(world)).toBe(false)
			expect(world.logCount("Error", "VWpn_Nope")).toBeGreaterThan(0)
			world.mouse1Click()
			expect(#world.firedServer(FIRE)).toBe(0)
		end)
	end)
end
