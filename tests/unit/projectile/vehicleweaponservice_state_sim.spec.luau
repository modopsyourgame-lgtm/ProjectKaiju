--!nonstrict
-- VehicleWeaponService 상태 스냅샷·재장전 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6b.md §3.5(스냅샷·Vehicle.Reload·WeaponGetState), §6, D-147.
-- 규칙: 스냅샷 Vehicle.WeaponState 는 운전석에 앉을 때·재장전 시작/완료·발사 뒤(최소 간격 StateSendInterval)에 현재 운전자에게만 보낸다(Seq 는 플레이어별 단조).
--   운전자가 내리면 더 이상 보내지 않지만 차량 탄약 상태·재장전은 유지된다. 차량이 사라지면 함께 정리된다. 호출 제한·인자 검증은 Net 이 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}
	local TANK_AT = Vector3.new(0, 22, 0)
	local FORWARD = Vector3.new(0, 0, -1)
	local CANNON = "VWpn_TankCannon_T1"
	local MISSILE = "VWpn_Missile_T1"

	local function newScene(opts)
		opts = opts or {}
		local config = {
			VehicleWeapons = function(section)
				for _, cfg in section do
					cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
				end
			end,
		}
		for name, fn in opts.config or {} do
			config[name] = fn
		end
		local world = ServiceWorld.new({ services = SERVICES, projectile = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Weapon = world.Services.VehicleWeaponService
		world.Vehicles = world.Services.VehicleService
		local driven = world.addDrivenVehicle({
			VehicleId = opts.vehicle,
			Position = TANK_AT,
			Faction = opts.faction,
		})
		expect(driven.Seated).toBe(true)
		world.advance(1)
		return world, driven
	end

	local function sends(world, player)
		return world.weaponStateSends(player)
	end

	local function lastSnapshot(world, player)
		local list = sends(world, player)
		return list[#list].Payload
	end

	t.describe("앉을 때·조회", function()
		t.test(
			"운전석에 앉으면 그 사람에게만 스냅샷이 간다(슬롯 상태·번호·서버 시각)",
			function()
				local world, driven = newScene()
				local rider =
					world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
				expect(rider.Seated).toBe(true)
				expect(#sends(world, driven.Player)).toBe(1)
				expect(#sends(world, rider.Player)).toBe(0) -- 승객에게는 보내지 않는다
				local snapshot = sends(world, driven.Player)[1].Payload
				local cfg = world.Config.VehicleWeapons[CANNON]
				expect(snapshot.Seq).toBe(1)
				expect(snapshot.VehicleId).toBe("Mil_Tank_T1")
				expect(snapshot.LastFireSeq).toBe(0)
				expect(#snapshot.Slots).toBe(1)
				expect(snapshot.Slots[1].WeaponId).toBe(CANNON)
				expect(snapshot.Slots[1].Mag).toBe(cfg.MagazineSize)
				expect(snapshot.Slots[1].Reserve).toBe(cfg.ReserveAmmo)
				expect(snapshot.Slots[1].ReloadEndsAt).toBeNil()
				expect(snapshot.ServerTime).toBeLessThanOrEqual(world.serverTime)
			end
		)

		t.test(
			"Vehicle.WeaponGetState: 운전 중이면 스냅샷(번호는 계속 늘어난다), 승객·걷는 사람·무기 없는 차량은 nil",
			function()
				local world, driven = newScene()
				local first = world.weaponState(driven.Player)
				local second = world.weaponState(driven.Player)
				expect(first.VehicleId).toBe("Mil_Tank_T1")
				expect(first.Seq).toBeGreaterThan(sends(world, driven.Player)[1].Payload.Seq)
				expect(second.Seq).toBeGreaterThan(first.Seq)
				expect(world.Weapon.getSnapshot(driven.Player).Seq).toBeGreaterThan(second.Seq)
				local rider =
					world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
				expect(world.weaponState(rider.Player)).toBeNil()
				local walker = world.addPlayer("Walker")
				world.addHuman(walker, { faction = "Military", position = Vector3.new(50, 5, 50) })
				expect(world.weaponState(walker)).toBeNil()
				local civil = ServiceWorld.new({ services = SERVICES, projectile = true })
				expect(civil.init()).toBeNil()
				civil.start()
				local car =
					civil.addDrivenVehicle({ VehicleId = "Civ_Vehicle_1", Faction = "Civilian", Position = TANK_AT })
				expect(car.Seated).toBe(true)
				expect(civil.weaponState(car.Player)).toBeNil()
				expect(#civil.weaponStateSends()).toBe(0)
			end
		)

		t.test("getWeaponState: 복사본이고 모르는 차량·nil 은 nil", function()
			local world, driven = newScene()
			local view = world.Weapon.getWeaponState(driven.Vehicle)
			expect(#view).toBe(1)
			view[1].Mag = 0
			expect(world.Weapon.getWeaponState(driven.Vehicle)[1].Mag).toBe(
				world.Config.VehicleWeapons[CANNON].MagazineSize
			)
			expect(world.Weapon.getWeaponState(nil)).toBeNil()
			expect(world.Weapon.getWeaponState(world.workspace)).toBeNil()
		end)

		t.test("스냅샷 번호는 플레이어별로 1 부터 단조 증가한다", function()
			local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
			for _ = 1, 3 do
				world.fireVehicle(driven.Player, 1, FORWARD)
				world.advance(1)
			end
			local list = sends(world, driven.Player)
			expect(#list).toBeGreaterThanOrEqual(3)
			for index, send in list do
				expect(send.Payload.Seq).toBe(index)
			end
		end)
	end)

	t.describe("재장전 시작·완료 반영", function()
		t.test(
			"Vehicle.Reload: 쏜 뒤에 재장전이 시작되고 완료되면 예비 탄에서 채워 스냅샷으로 알린다",
			function()
				local world, driven = newScene()
				local cfg = world.Config.VehicleWeapons[CANNON]
				world.fireVehicle(driven.Player, 1, FORWARD)
				world.advance(0.3)
				expect(lastSnapshot(world, driven.Player).Slots[1].Mag).toBe(cfg.MagazineSize - 1)
				world.reloadVehicle(driven.Player, 1)
				expect(world.Weapon.getCounters().Reloads).toBe(1)
				world.advance(0.3)
				local started = lastSnapshot(world, driven.Player)
				expect(started.Slots[1].ReloadEndsAt).never.toBeNil()
				expect(started.Slots[1].ReloadEndsAt - world.serverTime).toBeGreaterThan(cfg.ReloadTime - 1)
				world.advance(cfg.ReloadTime + 0.3)
				local done = lastSnapshot(world, driven.Player)
				expect(done.Slots[1].ReloadEndsAt).toBeNil()
				expect(done.Slots[1].Mag).toBe(cfg.MagazineSize)
				expect(done.Slots[1].Reserve).toBe(cfg.ReserveAmmo - 1)
			end
		)

		t.test("가득 찼거나·재장전 중이거나·예비 탄이 없으면 조용히 무시한다", function()
			local world, driven = newScene({
				config = {
					VehicleWeapons = function(section)
						section[CANNON].ReserveAmmo = 0
					end,
				},
			})
			world.reloadVehicle(driven.Player, 1) -- 가득(Full)
			expect(world.Weapon.getCounters().Reloads).toBe(0)
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.reloadVehicle(driven.Player, 1) -- 예비 탄 없음(NoReserve)
			expect(world.Weapon.getCounters().Reloads).toBe(0)
			expect(world.Weapon.getWeaponState(driven.Vehicle)[1].ReloadEndsAt).toBeNil()
			expect(next(world.Weapon.getCounters().Rejected)).toBeNil() -- 거절 카운터에도 안 센다

			local world2, driven2 = newScene()
			world2.fireVehicle(driven2.Player, 1, FORWARD)
			world2.reloadVehicle(driven2.Player, 1)
			world2.reloadVehicle(driven2.Player, 1) -- 이미 재장전 중
			expect(world2.Weapon.getCounters().Reloads).toBe(1)
		end)

		t.test("운전자가 아닌 사람·없는 슬롯의 재장전 요청은 무시한다", function()
			local world, driven = newScene()
			local rider = world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.reloadVehicle(rider.Player, 1)
			world.reloadVehicle(driven.Player, 2)
			expect(world.Weapon.getCounters().Reloads).toBe(0)
			world.reloadVehicle(driven.Player, 1)
			expect(world.Weapon.getCounters().Reloads).toBe(1)
		end)
	end)

	t.describe("발사 뒤 전송(최소 간격)", function()
		t.test("쏜 뒤 스냅샷에 LastFireSeq 와 줄어든 탄창이 담겨 간다", function()
			local world, driven = newScene()
			local before = #sends(world, driven.Player)
			local seq = world.fireVehicle(driven.Player, 1, FORWARD)
			world.advance(0.3)
			expect(#sends(world, driven.Player)).toBe(before + 1)
			local snapshot = lastSnapshot(world, driven.Player)
			expect(snapshot.LastFireSeq).toBe(seq)
			expect(snapshot.Slots[1].Mag).toBe(world.Config.VehicleWeapons[CANNON].MagazineSize - 1)
		end)

		t.test("거절된 발사(TooSoon)도 클라이언트가 정정할 수 있게 스냅샷이 간다", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.advance(0.3)
			local before = #sends(world, driven.Player)
			local seq = world.fireVehicle(driven.Player, 1, FORWARD) -- TooSoon
			world.advance(0.3)
			expect(#sends(world, driven.Player)).toBe(before + 1)
			expect(lastSnapshot(world, driven.Player).LastFireSeq).toBe(seq)
		end)

		t.test("StateSendInterval 보다 잦게는 보내지 않고 모아서 한 번 보낸다", function()
			local world, driven = newScene({
				config = {
					Projectile = function(section)
						section.Vehicle.StateSendInterval = 3
					end,
				},
				vehicle = "Mil_MissileLauncher_T1",
			})
			local before = #sends(world, driven.Player) -- 앉을 때 한 번(1 초 전, 간격 3 초)
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.advance(0.9)
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.advance(0.3)
			expect(#sends(world, driven.Player)).toBe(before) -- 아직 간격 안
			world.advance(1)
			expect(#sends(world, driven.Player)).toBe(before + 1) -- 두 발이 한 스냅샷
			expect(lastSnapshot(world, driven.Player).Slots[1].Mag).toBe(
				world.Config.VehicleWeapons[MISSILE].MagazineSize - 2
			)
		end)

		t.test("바뀐 것이 없으면 보내지 않는다", function()
			local world, driven = newScene()
			local before = #sends(world, driven.Player)
			world.advance(3)
			expect(#sends(world, driven.Player)).toBe(before)
		end)
	end)

	t.describe("운전자 교체·내림·정리", function()
		t.test(
			"내리면 더 보내지 않지만 재장전은 계속되고 새 운전자는 이어진 탄약으로 스냅샷을 받는다",
			function()
				local world, driven = newScene()
				local cfg = world.Config.VehicleWeapons[CANNON]
				world.fireVehicle(driven.Player, 1, FORWARD)
				world.reloadVehicle(driven.Player, 1)
				world.advance(0.3)
				world.Vehicles.eject(driven.Player)
				local afterExit = #sends(world, driven.Player)
				world.advance(cfg.ReloadTime + 1) -- 재장전 완료
				expect(#sends(world, driven.Player)).toBe(afterExit) -- 내린 사람에게는 더 안 간다
				local other = world.addPlayer("Other")
				world.addHuman(other, { faction = "Military", position = Vector3.new(0, 30, 0) })
				expect(world.boardVehicle(other, driven.Vehicle, "SeatDriver")).toBe(true)
				expect(#sends(world, other)).toBe(1)
				local snapshot = sends(world, other)[1].Payload
				expect(snapshot.Seq).toBe(1) -- 번호는 플레이어별
				expect(snapshot.Slots[1].Mag).toBe(cfg.MagazineSize) -- 재장전이 끝난 상태
				expect(snapshot.Slots[1].Reserve).toBe(cfg.ReserveAmmo - 1)
				expect(snapshot.LastFireSeq).toBe(0) -- 새 운전자의 발사 번호는 새로 시작
			end
		)

		t.test("옛 운전자는 새 운전자가 앉은 뒤에도 스냅샷을 받지 않는다", function()
			local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
			world.Vehicles.eject(driven.Player)
			local other = world.addPlayer("Other")
			world.addHuman(other, { faction = "Military", position = Vector3.new(0, 30, 0) })
			expect(world.boardVehicle(other, driven.Vehicle, "SeatDriver")).toBe(true)
			world.advance(1)
			local oldCount = #sends(world, driven.Player)
			world.fireVehicle(other, 1, FORWARD)
			world.advance(0.5)
			expect(#sends(world, driven.Player)).toBe(oldCount)
			expect(lastSnapshot(world, other).LastFireSeq).toBe(1)
		end)

		t.test("차량이 사라지면 기록이 정리되고 더 보내지 않는다", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 1, FORWARD)
			local vehicle = driven.Vehicle
			world.Vehicles.despawn(vehicle)
			expect(world.Weapon.getWeaponState(vehicle)).toBeNil()
			local count = #world.weaponStateSends()
			world.advance(2)
			expect(#world.weaponStateSends()).toBe(count)
		end)

		t.test("파괴된 차량은 더 보내지 않는다", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.Vehicles.damage(driven.Vehicle, 1e6, { Kind = "Heavy", AttackerFaction = "Monster" })
			local count = #world.weaponStateSends()
			world.advance(2)
			expect(#world.weaponStateSends()).toBe(count)
		end)

		t.test("카운터: 보낸 스냅샷 수가 States 로 센다", function()
			local world, driven = newScene()
			expect(world.Weapon.getCounters().States).toBe(1)
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.advance(0.3)
			expect(world.Weapon.getCounters().States).toBe(2)
		end)
	end)

	t.describe("수명주기", function()
		t.test("Heartbeat 연결은 하나이고 Init 을 다시 불러도 겹치지 않는다", function()
			local world = newScene()
			local before = world.RunService.Heartbeat:Count()
			world.Weapon.Init(world.ctx)
			world.Weapon.Init(world.ctx)
			expect(world.RunService.Heartbeat:Count()).toBe(before)
			local without = ServiceWorld.new({
				services = {
					"FactionService",
					"RelationService",
					"WeaponService",
					"CombatService",
					"VehicleService",
					"ProjectileService",
				},
				projectile = true,
			})
			expect(without.init()).toBeNil()
			expect(before - without.RunService.Heartbeat:Count()).toBe(1)
		end)

		t.test(
			"Init 을 다시 불러도 핸들러가 겹치지 않는다(발사 한 번 = 한 발, 앉을 때 스냅샷 한 번)",
			function()
				local world, driven = newScene()
				world.Weapon.Init(world.ctx)
				world.Weapon.Init(world.ctx)
				world.fireVehicle(driven.Player, 1, FORWARD)
				expect(world.Weapon.getCounters().Shots).toBe(1)
				world.Vehicles.eject(driven.Player)
				local other = world.addPlayer("Other")
				world.addHuman(other, { faction = "Military", position = Vector3.new(0, 30, 0) })
				world.boardVehicle(other, driven.Vehicle, "SeatDriver")
				expect(#sends(world, other)).toBe(1)
			end
		)

		t.test("VehicleService 가 없으면 Init 이 분명한 오류를 낸다", function()
			local world = ServiceWorld.new({
				services = { "FactionService", "RelationService", "VehicleWeaponService" },
				projectile = true,
			})
			local err = world.init()
			expect(err ~= nil).toBe(true)
			expect(string.find(err, "VehicleService", 1, true) ~= nil).toBe(true)
		end)

		t.test("Fired 시그널은 모듈 로드 시점에 있다", function()
			local world = ServiceWorld.new({ services = SERVICES, projectile = true })
			expect(world.Services.VehicleWeaponService.Fired:Connect(function() end).Connected).toBe(true)
		end)
	end)
end
