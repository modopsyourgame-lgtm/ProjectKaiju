--!nonstrict
-- VehicleWeaponService 항공 무장(Vehicle.Fire) 시뮬레이션 스펙(실제 VehicleWeaponService·ProjectileService·VehicleService·CombatService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6c.md §3.7·§9.2, D-165.
-- 사양 문장: "건물 파괴: 중화기(전차/미사일/함포/항공 무장)" / "서버 권한: 데미지는 서버에서만 확정" — 클라이언트는 (슬롯, 조준 방향, 시각, 발사 번호)만 보내고 원점·퍼짐·탄속·피해·탄약은 서버가 정한다.
--   항공기는 고정 무장이라 6b 의 포탑 가동 범위 대신 기수 조준 원뿔(Mount.ConeHalfAngle·ConeAxisPitch)로 방향을 자른다(방위·고각을 따로 자르지 않는다). 운전자만 쏘고(승객 사격 없음) 슬롯 1·2 가 각자 탄창을 가진다.
--   Vehicle.Aim 은 포탑 무기만 다루므로 고정 무기에는 아무 일도 없다. 탄약은 차량에 귀속된다. 순수 원뿔 계산은 vehicleweapon_fixed.spec, 6b 전차 동작은 vehicleweaponservice_*_sim 이 그대로 지킨다.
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
	local START = Vector3.new(0, 120, 0)
	local FORWARD = Vector3.new(0, 0, -1)
	local FIGHTER = "Mil_Fighter_T1"
	local HELI = "Mil_Heli_T1"
	local AUTO_CANNON = "VWpn_AutoCannon_T1"
	local AIR_MISSILE = "VWpn_AirMissile_T1"
	local ROCKET_POD = "VWpn_RocketPod_T1"
	local CHAIN_GUN = "VWpn_ChainGun_T1"

	-- opts = { vehicle = 항공기 ID, yaw, position, config = { 섹션 이름 = 함수 } }. 퍼짐은 0 으로 둔다(방향 시험이 정확하도록).
	local function newScene(opts)
		opts = opts or {}
		local config = {
			VehicleDynamics = function(section)
				-- 각도 제한과 발사 검증은 포탑 가동 시간 없이 독립적으로 시험한다.
				if not opts.mass then
					section.BaseTurretDegrees = 0
				end
			end,
			VehicleWeapons = function(section)
				for _, cfg in section do
					cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
				end
			end,
		}
		for name, fn in opts.config or {} do
			config[name] = fn
		end
		local world = ServiceWorld.new({ services = SERVICES, aircraft = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.Weapon = world.Services.VehicleWeaponService
		world.Vehicles = world.Services.VehicleService
		-- ProjectileService.spawn 감시: 요청을 기록하고 그대로 진행한다
		world.spy = { calls = {} }
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.spy.calls, req)
			return original(req)
		end
		world.firedLog = {}
		world.Weapon.Fired:Connect(function(...)
			table.insert(world.firedLog, { ... })
		end)
		local driven = if opts.tank == true
			then world.addDrivenVehicle({ VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, 22, 0) })
			else world.addAircraft({
				VehicleId = opts.vehicle or FIGHTER,
				Position = opts.position or START,
				Yaw = opts.yaw or 0,
			})
		expect(driven.Seated).toBe(true)
		world.advance(1) -- 장착 대기(EquipTime) 지남
		return world, driven
	end

	local function passenger(world, driven)
		return world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
	end

	local function mag(world, driven, slot)
		return world.Weapon.getWeaponState(driven.Vehicle)[slot or 1].Mag
	end

	local function rejected(world, code)
		return world.Weapon.getCounters().Rejected[code] or 0
	end

	local function near(vector, x, y, z, tolerance)
		expect(vector.X).toBeNear(x, tolerance or 1e-6)
		expect(vector.Y).toBeNear(y, tolerance or 1e-6)
		expect(vector.Z).toBeNear(z, tolerance or 1e-6)
	end

	-- 두 방향 사이의 각(도)
	local function angleBetween(a, b)
		return math.deg(math.acos(math.clamp(a.Unit:Dot(b.Unit), -1, 1)))
	end

	-- 월드 방향에서 각도(yaw 오른쪽 +, pitch 위 +)로 만든 방향(차체가 yaw 0 일 때)
	local function direction(yawDegrees, pitchDegrees)
		local yaw, pitch = math.rad(yawDegrees), math.rad(pitchDegrees)
		return Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch))
	end

	t.test("폭격기는 조준 방향과 관계없이 아래로 투하하고 기체 속도를 물려준다", function()
		local world, driven = newScene({ vehicle = "Mil_Bomber_T1" })
		local flightVelocity = Vector3.new(10, 0, -80)
		driven.Vehicle.PrimaryPart.AssemblyLinearVelocity = flightVelocity
		world.fireVehicle(driven.Player, 1, FORWARD)
		local shot = world.spy.calls[1]
		local bomb = world.Config.VehicleWeapons.VWpn_Bomb_T1.Projectile
		expect(shot.WeaponId).toBe("VWpn_Bomb_T1")
		near(shot.Velocity, flightVelocity.X, -bomb.Speed, flightVelocity.Z)
		expect(shot.Origin.Y).toBeLessThan(driven.Vehicle.PrimaryPart.Position.Y)
		expect(shot.Gravity).toBe(bomb.Gravity)
	end)

	t.describe("항공기 운전자는 슬롯 1·2 를 각자의 탄창으로 쏜다", function()
		t.test(
			"전투기: 슬롯 1 = 기관포, 슬롯 2 = 공대공 미사일(서버 값으로 spawn, Fired 시그널)",
			function()
				local world, driven = newScene()
				local seq1 = world.fireVehicle(driven.Player, 1, FORWARD)
				local seq2 = world.fireVehicle(driven.Player, 2, FORWARD)
				expect(#world.spy.calls).toBe(2)
				local cannon, missile = world.spy.calls[1], world.spy.calls[2]
				expect(cannon.WeaponId).toBe(AUTO_CANNON)
				expect(cannon.Attacker).toBe(driven.Player)
				expect(cannon.Kind).toBe("Heavy")
				expect(cannon.FireSeq).toBe(seq1)
				expect(cannon.Velocity.Magnitude).toBeNear(
					world.Config.VehicleWeapons[AUTO_CANNON].Projectile.Speed,
					1e-6
				)
				expect(missile.WeaponId).toBe(AIR_MISSILE)
				expect(missile.FireSeq).toBe(seq2)
				expect(missile.Explosion.Damage).toBe(
					world.Config.VehicleWeapons[AIR_MISSILE].Projectile.ExplosionDamage
				)
				expect(missile.Velocity.Magnitude).toBeNear(
					world.Config.VehicleWeapons[AIR_MISSILE].Projectile.Speed,
					1e-6
				)
				expect(#world.firedLog).toBe(2)
				expect(world.firedLog[1][3]).toBe(AUTO_CANNON)
				expect(world.firedLog[2][3]).toBe(AIR_MISSILE)
				expect(world.firedLog[1][2]).toBe(driven.Vehicle)
				-- 각자의 탄창
				expect(mag(world, driven, 1)).toBe(world.Config.VehicleWeapons[AUTO_CANNON].MagazineSize - 1)
				expect(mag(world, driven, 2)).toBe(world.Config.VehicleWeapons[AIR_MISSILE].MagazineSize - 1)
				expect(world.Weapon.getCounters().Shots).toBe(2)
			end
		)

		t.test("헬리콥터: 슬롯 1 = 로켓 포드, 슬롯 2 = 기관포", function()
			local world, driven = newScene({ vehicle = HELI })
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.fireVehicle(driven.Player, 2, FORWARD)
			expect(world.spy.calls[1].WeaponId).toBe(ROCKET_POD)
			expect(world.spy.calls[2].WeaponId).toBe(CHAIN_GUN)
			expect(mag(world, driven, 1)).toBe(world.Config.VehicleWeapons[ROCKET_POD].MagazineSize - 1)
			expect(mag(world, driven, 2)).toBe(world.Config.VehicleWeapons[CHAIN_GUN].MagazineSize - 1)
		end)

		t.test("없는 슬롯(3)은 거절되고 투사체가 없다", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 3, FORWARD)
			expect(#world.spy.calls).toBe(0)
			expect(world.Weapon.getCounters().Shots).toBe(0)
			expect(mag(world, driven, 1)).toBe(world.Config.VehicleWeapons[AUTO_CANNON].MagazineSize)
		end)
	end)

	t.describe("운전자만 쏜다(승객 사격 없음)", function()
		t.test(
			"헬기 승객은 두 슬롯 모두 NotDriver 로 거절된다(투사체 없음·탄창 그대로)",
			function()
				local world, driven = newScene({ vehicle = HELI })
				local rider = passenger(world, driven)
				expect(rider.Seated).toBe(true)
				world.fireVehicle(rider.Player, 1, FORWARD)
				world.fireVehicle(rider.Player, 2, FORWARD)
				expect(#world.spy.calls).toBe(0)
				expect(rejected(world, "NotDriver")).toBe(2)
				expect(mag(world, driven, 1)).toBe(world.Config.VehicleWeapons[ROCKET_POD].MagazineSize)
				world.fireVehicle(driven.Player, 1, FORWARD) -- 운전자는 쏜다
				expect(#world.spy.calls).toBe(1)
			end
		)

		t.test("걸어 다니는 사람·내린 조종사는 NotInVehicle", function()
			local world, driven = newScene()
			world.Vehicles.eject(driven.Player)
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(rejected(world, "NotInVehicle")).toBe(1)
			expect(#world.spy.calls).toBe(0)
		end)
	end)

	t.describe("고정 무기 조준 원뿔로 방향을 자른다", function()
		local cases = {
			-- { 이름, 차량, 슬롯, 무기 ID, 방향(차체 로컬 각도 yaw·pitch), 원뿔 안인가 }
			{ "전투기 기관포: 축에서 3° 는 그대로", FIGHTER, 1, AUTO_CANNON, { 3, 0 }, true },
			{
				"전투기 기관포: 원뿔 경계(6°)는 그대로(잘림 거짓 양성 없음)",
				FIGHTER,
				1,
				AUTO_CANNON,
				{ 6, 0 },
				true,
			},
			{ "전투기 기관포: 방위 30° 는 원뿔 경계로", FIGHTER, 1, AUTO_CANNON, { 30, 0 }, false },
			{
				"전투기 기관포: 방위 30°·고각 30° 대각선도 원뿔 경계로(상자였다면 약 8.5°)",
				FIGHTER,
				1,
				AUTO_CANNON,
				{ 30, 30 },
				false,
			},
			{
				"전투기 미사일: 방위 6°·고각 -6°(축에서 약 8.5°)는 원뿔(10°) 안이라 그대로",
				FIGHTER,
				2,
				AIR_MISSILE,
				{ 6, -6 },
				true,
			},
			{ "전투기 미사일: 수직 아래는 원뿔 경계로", FIGHTER, 2, AIR_MISSILE, { 0, -90 }, false },
			{
				"헬기 로켓: 기수(고각 0)는 축(-12°)에서 12° 라 넓은 원뿔(20°) 안",
				HELI,
				1,
				ROCKET_POD,
				{ 0, 0 },
				true,
			},
			{ "헬기 로켓: 수직 위는 축에서 20° 로 잘린다", HELI, 1, ROCKET_POD, { 0, 90 }, false },
			{ "헬기 기관포: 뒤쪽은 원뿔 경계로", HELI, 2, CHAIN_GUN, { 180, 0 }, false },
		}
		for _, case in cases do
			local name, vehicleId, slot, weaponId, angles, inside = table.unpack(case, 1, 6)
			t.test(name, function()
				local world, driven = newScene({ vehicle = vehicleId })
				local mount = world.Config.VehicleWeapons[weaponId].Mount
				local wanted = direction(angles[1], angles[2])
				world.fireVehicle(driven.Player, slot, wanted)
				expect(#world.spy.calls).toBe(1) -- 원뿔 밖이어도 거절이 아니라 자른다
				local sent = world.spy.calls[1].Velocity.Unit
				local axis = direction(0, mount.ConeAxisPitch)
				if inside then
					near(sent, wanted.X, wanted.Y, wanted.Z, 1e-9)
				else
					expect(angleBetween(sent, axis)).toBeNear(mount.ConeHalfAngle, 1e-4)
				end
				expect(angleBetween(sent, axis)).toBeLessThan(mount.ConeHalfAngle + 1e-4)
			end)
		end

		t.test(
			"자른 방향은 조준 방향 쪽 경계다(같은 평면: 오른쪽으로 벗어나면 오른쪽 경계)",
			function()
				local world, driven = newScene()
				local half = world.Config.VehicleWeapons[AUTO_CANNON].Mount.ConeHalfAngle
				world.fireVehicle(driven.Player, 1, direction(40, 0))
				near(world.spy.calls[1].Velocity.Unit, math.sin(math.rad(half)), 0, -math.cos(math.rad(half)), 1e-6)
			end
		)

		t.test("차체가 돌아 있으면 로컬 방향 기준이다(yaw 90 의 앞 = 월드 -X)", function()
			local world, driven = newScene({ yaw = 90 })
			world.fireVehicle(driven.Player, 1, Vector3.new(-1, 0, 0)) -- 기수 방향: 그대로
			near(world.spy.calls[1].Velocity.Unit, -1, 0, 0, 1e-9)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, Vector3.new(0, 0, -1)) -- 차체 왼쪽 90°: 원뿔 경계(왼쪽)로
			local half = world.Config.VehicleWeapons[AUTO_CANNON].Mount.ConeHalfAngle
			expect(angleBetween(world.spy.calls[2].Velocity.Unit, Vector3.new(-1, 0, 0))).toBeNear(half, 1e-4)
			expect(world.spy.calls[2].Velocity.Unit.Z).toBeLessThan(0) -- 월드 -Z(차체 왼쪽) 쪽으로 기울었다
		end)

		t.test("6b 전차 포탑은 그대로 포탑 가동 범위로 자른다(고각 위 한계)", function()
			local world, tank = newScene({ tank = true })
			world.fireVehicle(tank.Player, 1, Vector3.new(1, 0, 0)) -- 오른쪽 90° 는 전방위라 그대로
			near(world.spy.calls[1].Velocity.Unit, 1, 0, 0, 1e-6)
			world.advance(4)
			world.fireVehicle(tank.Player, 1, Vector3.new(0, 1, 0)) -- 수직 위 → PitchMax
			local mount = world.Config.VehicleWeapons["VWpn_TankCannon_T1"].Mount
			expect(math.deg(math.asin(world.spy.calls[2].Velocity.Unit.Y))).toBeNear(mount.PitchMax, 1e-6)
		end)
	end)

	t.describe("원점은 서버가 정한다", function()
		t.test(
			"원점 = 차체 CFrame × (PivotOffset + 방향 × MuzzleLength), 발사자 캐릭터 위치는 쓰지 않는다",
			function()
				local world, driven = newScene()
				world.moveCharacter(driven.Model, Vector3.new(0, 30, 800)) -- 캐릭터만 멀리(차체는 그대로)
				world.fireVehicle(driven.Player, 1, FORWARD)
				local mount = world.Config.VehicleWeapons[AUTO_CANNON].Mount
				near(
					world.spy.calls[1].Origin,
					START.X + mount.PivotOffset[1],
					START.Y + mount.PivotOffset[2],
					START.Z + mount.PivotOffset[3] - mount.MuzzleLength
				)
			end
		)

		t.test("차체가 움직이면 원점이 서버가 본 차체 위치를 따라간다", function()
			local world, driven = newScene()
			world.setVehicleCFrame(driven.Vehicle, MapWorld.CFrame.new(300, 200, -50))
			world.fireVehicle(driven.Player, 2, FORWARD)
			local mount = world.Config.VehicleWeapons[AIR_MISSILE].Mount
			near(
				world.spy.calls[1].Origin,
				300 + mount.PivotOffset[1],
				200 + mount.PivotOffset[2],
				-50 + mount.PivotOffset[3] - mount.MuzzleLength
			)
		end)
	end)

	t.describe("Vehicle.Aim 은 고정 무기에 아무 일도 하지 않는다", function()
		t.test(
			"전투기·헬기가 Vehicle.Aim 을 보내도 포탑 Attribute 가 생기지 않고 갱신 카운터도 없다",
			function()
				for _, vehicleId in { FIGHTER, HELI } do
					local world, driven = newScene({ vehicle = vehicleId })
					world.aimVehicle(driven.Player, Vector3.new(1, 0, 0))
					world.advance(1)
					world.aimVehicle(driven.Player, Vector3.new(0, 1, 0))
					expect(driven.Vehicle:GetAttribute("TurretYaw")).toBeNil()
					expect(driven.Vehicle:GetAttribute("TurretPitch")).toBeNil()
					expect(world.Weapon.getCounters().AimUpdates).toBe(0)
					-- 발사도 포탑 Attribute 를 쓰지 않는다
					world.fireVehicle(driven.Player, 1, direction(20, 10))
					expect(driven.Vehicle:GetAttribute("TurretYaw")).toBeNil()
				end
			end
		)
	end)

	t.describe("재장전·탄약 귀속", function()
		t.test("슬롯 2 재장전은 그 슬롯만 채운다(예비 탄에서, 완료까지 ReloadTime)", function()
			local world, driven = newScene()
			local cfg = world.Config.VehicleWeapons[AIR_MISSILE]
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.fireVehicle(driven.Player, 2, FORWARD)
			world.reloadVehicle(driven.Player, 2)
			expect(world.Weapon.getCounters().Reloads).toBe(1)
			world.advance(cfg.ReloadTime + 0.3)
			local state = world.Weapon.getWeaponState(driven.Vehicle)
			expect(state[2].Mag).toBe(cfg.MagazineSize)
			expect(state[2].Reserve).toBe(cfg.ReserveAmmo - 1)
			expect(state[1].Mag).toBe(world.Config.VehicleWeapons[AUTO_CANNON].MagazineSize - 1) -- 슬롯 1 은 그대로
		end)

		t.test(
			"탄약은 차량에 귀속된다: 조종사가 바뀌어도 탄창이 이어지고 새 조종사도 쏜다",
			function()
				local world, driven = newScene()
				world.fireVehicle(driven.Player, 2, FORWARD)
				expect(mag(world, driven, 2)).toBe(world.Config.VehicleWeapons[AIR_MISSILE].MagazineSize - 1)
				world.Vehicles.eject(driven.Player)
				local other = world.addPlayer("Other")
				world.addHuman(other, { faction = "Military", position = START })
				expect(world.boardVehicle(other, driven.Vehicle, "SeatDriver")).toBe(true)
				world.advance(2)
				expect(mag(world, driven, 2)).toBe(world.Config.VehicleWeapons[AIR_MISSILE].MagazineSize - 1)
				world.fireVehicle(other, 2, FORWARD)
				expect(world.spy.calls[#world.spy.calls].Attacker).toBe(other)
				expect(mag(world, driven, 2)).toBe(world.Config.VehicleWeapons[AIR_MISSILE].MagazineSize - 2)
			end
		)

		t.test("두 항공기의 탄약은 따로다", function()
			local world, first = newScene()
			local second = world.addAircraft({ Position = Vector3.new(500, 150, 0) })
			world.advance(1)
			world.fireVehicle(first.Player, 1, FORWARD)
			expect(mag(world, first, 1)).toBe(world.Config.VehicleWeapons[AUTO_CANNON].MagazineSize - 1)
			expect(mag(world, second, 1)).toBe(world.Config.VehicleWeapons[AUTO_CANNON].MagazineSize)
		end)
	end)

	t.describe("폭발 피해(중화기: 항공 무장)", function()
		t.test(
			"공대공 미사일이 앞의 괴수에 명중하면 폭발해 피해를 준다(CombatService 경로)",
			function()
				local world, driven = newScene()
				local monster = world.addTarget({
					Kind = "Monster",
					Position = Vector3.new(0, 118.8, -90),
					Health = 20000,
					BodySize = { 6, 6, 6 },
				})
				local exploded = {}
				world.Projectile.Exploded:Connect(function(attacker, position, _radius, kind, weaponId)
					table.insert(
						exploded,
						{ attacker = attacker, position = position, kind = kind, weaponId = weaponId }
					)
				end)
				world.fireVehicle(driven.Player, 2, FORWARD)
				world.stepFrames(40, 0.05)
				expect(#exploded).toBe(1)
				expect(exploded[1].attacker).toBe(driven.Player)
				expect(exploded[1].weaponId).toBe(AIR_MISSILE)
				expect(exploded[1].kind).toBe("Heavy")
				expect(monster.lost()).toBeGreaterThan(0)
			end
		)

		t.test("자기 기체는 자기 폭발에 맞지 않는다(발사자 차량 무시)", function()
			local world, driven = newScene()
			local before = driven.vehicleHealth()
			world.fireVehicle(driven.Player, 2, FORWARD)
			world.stepFrames(40, 0.05)
			expect(driven.vehicleHealth()).toBe(before)
		end)
	end)
end
