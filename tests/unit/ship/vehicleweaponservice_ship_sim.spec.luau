--!nonstrict
-- VehicleWeaponService 함포(Vehicle.Fire·Vehicle.Aim) 시뮬레이션 스펙(실제 VehicleWeaponService·ProjectileService·VehicleService·CombatService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-7a.md §3.7·§9.2, D-181·D-182.
-- 사양 문장: "건물 파괴: 중화기(전차/미사일/함포/항공 무장)" / "서버 권한: 데미지는 서버에서만 확정" — 클라이언트는 (슬롯, 조준 방향, 시각, 발사 번호)만 보내고 원점·퍼짐·탄속·피해·탄약은 서버가 정한다.
--   함포 3종은 포탑 무기(6b 경로 그대로): 원점 = 차체 CFrame × (포탑 PivotOffset + 방향 × MuzzleLength), 방위 전방위·고각 한계, 운전자만 쏜다(승객 사격 없음), 슬롯 1·2 가 각자 탄창,
--   Vehicle.Aim 이 슬롯 1 무기 한계로 TurretYaw/TurretPitch 를 쓰고, 무기가 없는 항모는 NoWeapon, 탄약은 차량에 귀속된다. 코드 변경 없이 7a 설정만으로 도는지 본다(VehicleWeaponService 변경 없음).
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
	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local NAVAL_GUN, HEAVY_GUN, SHIP_MISSILE = "VWpn_NavalGun_T1", "VWpn_HeavyNavalGun_T1", "VWpn_ShipMissile_T1"
	local FORWARD = Vector3.new(0, 0, -1) -- Yaw 0 인 배의 앞
	local YAW, PITCH = "TurretYaw", "TurretPitch"

	-- opts = { vehicle = 함선 ID, yaw(기본 0: 앞 = -Z) }. 퍼짐은 0 으로 둔다(방향 시험이 정확하도록).
	local function newScene(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = SERVICES,
			ship = true,
			config = {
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
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.Weapon = world.Services.VehicleWeaponService
		world.Vehicles = world.Services.VehicleService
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
		local driven = world.addShip({ VehicleId = opts.vehicle or DESTROYER, Yaw = opts.yaw or 0 })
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

	-- 로컬 각도(yaw 오른쪽 +, pitch 위 +)로 만든 방향(차체가 yaw 0 일 때)
	local function direction(yawDegrees, pitchDegrees)
		local yaw, pitch = math.rad(yawDegrees), math.rad(pitchDegrees)
		return Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch))
	end

	local function aim(world, player, vector)
		world.aimVehicle(player, vector)
		world.advance(0.1) -- AimSendIntervalMin 보다 길게
	end

	t.describe("운전자는 슬롯 1·2 를 각자의 탄창으로 쏜다", function()
		local cases = {
			-- { 함선, 슬롯 1 무기, 슬롯 2 무기 }
			{ DESTROYER, NAVAL_GUN, SHIP_MISSILE },
			{ BATTLESHIP, HEAVY_GUN, NAVAL_GUN },
		}
		for _, case in cases do
			local vehicleId, first, second = table.unpack(case, 1, 3)
			t.test(
				vehicleId
					.. ": 슬롯 1 = "
					.. first
					.. ", 슬롯 2 = "
					.. second
					.. "(서버 값으로 spawn, Fired 시그널)",
				function()
					local world, driven = newScene({ vehicle = vehicleId })
					local seq1 = world.fireVehicle(driven.Player, 1, FORWARD)
					world.advance(world.Config.VehicleWeapons[first].FireMode == "Semi" and 3.5 or 0.5)
					local seq2 = world.fireVehicle(driven.Player, 2, FORWARD)
					expect(#world.spy.calls).toBe(2)
					local one, two = world.spy.calls[1], world.spy.calls[2]
					expect(one.WeaponId).toBe(first)
					expect(one.Attacker).toBe(driven.Player)
					expect(one.Kind).toBe("Heavy")
					expect(one.FireSeq).toBe(seq1)
					expect(one.Velocity.Magnitude).toBeNear(world.Config.VehicleWeapons[first].Projectile.Speed, 1e-6)
					expect(one.Explosion.Damage).toBe(world.Config.VehicleWeapons[first].Projectile.ExplosionDamage)
					expect(two.WeaponId).toBe(second)
					expect(two.FireSeq).toBe(seq2)
					expect(two.Velocity.Magnitude).toBeNear(world.Config.VehicleWeapons[second].Projectile.Speed, 1e-6)
					expect(#world.firedLog).toBe(2)
					expect(world.firedLog[1][3]).toBe(first)
					expect(world.firedLog[2][3]).toBe(second)
					expect(world.firedLog[1][2]).toBe(driven.Vehicle)
					-- 각자의 탄창
					expect(mag(world, driven, 1)).toBe(world.Config.VehicleWeapons[first].MagazineSize - 1)
					expect(mag(world, driven, 2)).toBe(world.Config.VehicleWeapons[second].MagazineSize - 1)
					expect(world.Weapon.getCounters().Shots).toBe(2)
				end
			)
		end

		t.test("없는 슬롯(3)은 거절되고 투사체가 없다", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 3, FORWARD)
			expect(#world.spy.calls).toBe(0)
			expect(mag(world, driven, 1)).toBe(world.Config.VehicleWeapons[NAVAL_GUN].MagazineSize)
		end)
	end)

	t.describe("운전자만 쏜다(승객 사격 없음)", function()
		t.test(
			"승객은 두 슬롯 모두 NotDriver 로 거절된다(투사체 없음·탄창 그대로), 운전자는 쏜다",
			function()
				local world, driven = newScene()
				local rider = passenger(world, driven)
				expect(rider.Seated).toBe(true)
				world.fireVehicle(rider.Player, 1, FORWARD)
				world.fireVehicle(rider.Player, 2, FORWARD)
				expect(#world.spy.calls).toBe(0)
				expect(rejected(world, "NotDriver")).toBe(2)
				expect(mag(world, driven, 1)).toBe(world.Config.VehicleWeapons[NAVAL_GUN].MagazineSize)
				world.fireVehicle(driven.Player, 1, FORWARD)
				expect(#world.spy.calls).toBe(1)
			end
		)

		t.test("걸어 다니는 사람·내린 선장은 NotInVehicle", function()
			local world, driven = newScene()
			world.Vehicles.eject(driven.Player)
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(rejected(world, "NotInVehicle")).toBe(1)
			expect(#world.spy.calls).toBe(0)
		end)

		t.test(
			"항모는 무기가 없다: 운전자가 쏴도 NoWeapon 으로 거절되고 투사체가 없다",
			function()
				local world, driven = newScene({ vehicle = CARRIER })
				world.fireVehicle(driven.Player, 1, FORWARD)
				world.fireVehicle(driven.Player, 2, FORWARD)
				expect(#world.spy.calls).toBe(0)
				expect(rejected(world, "NoWeapon")).toBe(2)
				expect(world.Weapon.getCounters().Shots).toBe(0)
			end
		)
	end)

	t.describe("방위는 전방위, 고각은 한계까지(포탑 가동 범위)", function()
		t.test("뒤쪽(차체 기준 180°)으로 쏴도 그대로 나간다(방위 한계 없음)", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 1, Vector3.new(0, 0, 1))
			near(world.spy.calls[1].Velocity.Unit, 0, 0, 1, 1e-9)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, direction(-90, 0))
			near(world.spy.calls[2].Velocity.Unit, -1, 0, 0, 1e-9)
		end)

		t.test("고각은 PitchMin·PitchMax 로 자른다(함포 40°, 아래 -5°)", function()
			local world, driven = newScene()
			local mount = world.Config.VehicleWeapons[NAVAL_GUN].Mount
			world.fireVehicle(driven.Player, 1, Vector3.new(0, 1, 0)) -- 수직 위
			expect(math.deg(math.asin(world.spy.calls[1].Velocity.Unit.Y))).toBeNear(mount.PitchMax, 1e-6)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, direction(0, -60))
			expect(math.deg(math.asin(world.spy.calls[2].Velocity.Unit.Y))).toBeNear(mount.PitchMin, 1e-6)
		end)

		t.test("차체가 돌아 있으면 로컬 방향 기준이다(Yaw 90 의 앞 = 월드 -X)", function()
			local world, driven = newScene({ yaw = 90 })
			world.fireVehicle(driven.Player, 1, Vector3.new(-1, 0, 0))
			near(world.spy.calls[1].Velocity.Unit, -1, 0, 0, 1e-9)
		end)
	end)

	t.describe("원점은 서버가 정한다", function()
		t.test(
			"원점 = 차체 CFrame × (포탑 PivotOffset + 방향 × MuzzleLength), 선장 캐릭터 위치는 쓰지 않는다",
			function()
				local world, driven = newScene()
				world.moveCharacter(driven.Model, Vector3.new(0, 30, 800)) -- 캐릭터만 멀리(차체는 그대로)
				world.fireVehicle(driven.Player, 1, FORWARD)
				local mount = world.Config.VehicleWeapons[NAVAL_GUN].Mount
				local body = driven.Vehicle.PrimaryPart.CFrame
				local expected = body:PointToWorldSpace(
					Vector3.new(mount.PivotOffset[1], mount.PivotOffset[2], mount.PivotOffset[3] - mount.MuzzleLength)
				)
				near(world.spy.calls[1].Origin, expected.X, expected.Y, expected.Z)
			end
		)

		t.test(
			"차체가 돌아 있어도 로컬 포탑 위치를 따른다(Yaw 270 = 동쪽을 보는 배)",
			function()
				local world, driven = newScene({ yaw = 270 })
				world.fireVehicle(driven.Player, 2, Vector3.new(1, 0, 0))
				local mount = world.Config.VehicleWeapons[SHIP_MISSILE].Mount
				local body = driven.Vehicle.PrimaryPart.CFrame
				local expected = body:PointToWorldSpace(
					Vector3.new(mount.PivotOffset[1], mount.PivotOffset[2], mount.PivotOffset[3] - mount.MuzzleLength)
				)
				near(world.spy.calls[1].Origin, expected.X, expected.Y, expected.Z)
				expect(expected.X - body.Position.X).toBeNear(-(mount.PivotOffset[3] - mount.MuzzleLength), 1e-6) -- 앞 = +X
			end
		)

		t.test("배가 움직이면 원점이 서버가 본 차체 위치를 따라간다", function()
			local world, driven = newScene()
			local first = driven.Vehicle.PrimaryPart.Position
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.moveVehicle(driven.Vehicle, first + Vector3.new(50, 0, 30))
			world.advance(1)
			world.fireVehicle(driven.Player, 1, FORWARD)
			local delta = world.spy.calls[2].Origin - world.spy.calls[1].Origin
			near(delta, 50, 0, 30, 1e-6)
		end)
	end)

	t.describe("Vehicle.Aim 은 슬롯 1 무기 한계로 포탑 Attribute 를 쓴다", function()
		t.test("구축함(함포): 방위는 전방위라 그대로, 고각은 한계까지만", function()
			local world, driven = newScene()
			local mount = world.Config.VehicleWeapons[NAVAL_GUN].Mount
			expect(driven.Vehicle:GetAttribute(YAW)).toBe(0)
			aim(world, driven.Player, Vector3.new(1, 0, 0)) -- 오른쪽 90°
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, 1e-6)
			aim(world, driven.Player, Vector3.new(0, 1, 0)) -- 수직 위 → PitchMax
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(mount.PitchMax, 1e-6)
			aim(world, driven.Player, Vector3.new(-1, -1, 0).Unit) -- 왼쪽 -90°, 아래 → PitchMin
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(-90, 1e-6)
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(mount.PitchMin, 1e-6)
			expect(world.Weapon.getCounters().AimUpdates).toBe(3)
		end)

		t.test(
			"전함(주포 + 함포)도 슬롯 1 의 한계를 쓴다: 두 무기의 방위·고각 한계·포탑 위치가 같아 모순이 없다",
			function()
				local world, driven = newScene({ vehicle = BATTLESHIP })
				local heavy = world.Config.VehicleWeapons[HEAVY_GUN].Mount
				local gun = world.Config.VehicleWeapons[NAVAL_GUN].Mount
				expect(heavy.YawMin).toBe(gun.YawMin)
				expect(heavy.YawMax).toBe(gun.YawMax)
				expect(heavy.PivotOffset).toEqual(gun.PivotOffset)
				expect(heavy.PitchMin).toBe(gun.PitchMin)
				expect(heavy.PitchMax).toBe(gun.PitchMax)
				aim(world, driven.Player, Vector3.new(0, 1, 0))
				expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(heavy.PitchMax, 1e-6)
			end
		)

		t.test(
			"항모(무기 없음)에는 아무 일도 없다: 포탑 Attribute·갱신 카운터가 없다",
			function()
				local world, driven = newScene({ vehicle = CARRIER })
				aim(world, driven.Player, Vector3.new(1, 0, 0))
				aim(world, driven.Player, Vector3.new(0, 1, 0))
				expect(driven.Vehicle:GetAttribute(YAW)).toBeNil()
				expect(driven.Vehicle:GetAttribute(PITCH)).toBeNil()
				expect(world.Weapon.getCounters().AimUpdates).toBe(0)
			end
		)

		t.test("승객의 조준은 무시한다", function()
			local world, driven = newScene()
			local rider = passenger(world, driven)
			aim(world, rider.Player, Vector3.new(1, 0, 0))
			expect(driven.Vehicle:GetAttribute(YAW)).toBe(0)
			expect(world.Weapon.getCounters().AimUpdates).toBe(0)
		end)
	end)

	t.describe("재장전·탄약 귀속", function()
		t.test("슬롯 2 재장전은 그 슬롯만 채운다(예비 탄에서, 완료까지 ReloadTime)", function()
			local world, driven = newScene()
			local cfg = world.Config.VehicleWeapons[SHIP_MISSILE]
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.fireVehicle(driven.Player, 2, FORWARD)
			world.reloadVehicle(driven.Player, 2)
			expect(world.Weapon.getCounters().Reloads).toBe(1)
			world.advance(cfg.ReloadTime + 0.3)
			local state = world.Weapon.getWeaponState(driven.Vehicle)
			expect(state[2].Mag).toBe(cfg.MagazineSize)
			expect(state[2].Reserve).toBe(cfg.ReserveAmmo - 1)
			expect(state[1].Mag).toBe(world.Config.VehicleWeapons[NAVAL_GUN].MagazineSize - 1) -- 슬롯 1 은 그대로
		end)

		t.test(
			"탄약은 차량에 귀속된다: 선장이 바뀌어도 탄창이 이어지고 새 선장도 쏜다",
			function()
				local world, driven = newScene()
				world.fireVehicle(driven.Player, 2, FORWARD)
				local after = world.Config.VehicleWeapons[SHIP_MISSILE].MagazineSize - 1
				expect(mag(world, driven, 2)).toBe(after)
				world.Vehicles.eject(driven.Player)
				local other = world.addPlayer("Other")
				world.addHuman(other, { faction = "Military", position = driven.Vehicle.PrimaryPart.Position })
				expect(world.boardVehicle(other, driven.Vehicle, "SeatDriver")).toBe(true)
				world.advance(2)
				expect(mag(world, driven, 2)).toBe(after)
				world.fireVehicle(other, 2, FORWARD)
				expect(world.spy.calls[#world.spy.calls].Attacker).toBe(other)
				expect(mag(world, driven, 2)).toBe(after - 1)
			end
		)

		t.test("두 함선의 탄약은 따로다", function()
			local world, first = newScene()
			local second = world.addShip({ Position = Vector3.new(1100, world.hullCenterY(DESTROYER), 500) })
			world.advance(1)
			world.fireVehicle(first.Player, 1, FORWARD)
			expect(mag(world, first, 1)).toBe(world.Config.VehicleWeapons[NAVAL_GUN].MagazineSize - 1)
			expect(mag(world, second, 1)).toBe(world.Config.VehicleWeapons[NAVAL_GUN].MagazineSize)
		end)
	end)

	t.describe("폭발 피해(중화기: 함포)", function()
		t.test(
			"함대지 미사일이 앞의 괴수에 명중하면 폭발해 피해를 준다(CombatService 경로, Kind = Heavy)",
			function()
				local world, driven = newScene()
				local origin = driven.Vehicle.PrimaryPart.CFrame:PointToWorldSpace(Vector3.new(0, 7.5, -34))
				local monster = world.addTarget({
					Kind = "Monster",
					Position = origin + Vector3.new(0, -0.3, -120),
					Health = 20000,
					BodySize = { 8, 8, 8 },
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
				expect(exploded[1].weaponId).toBe(SHIP_MISSILE)
				expect(exploded[1].kind).toBe("Heavy")
				expect(monster.lost()).toBeGreaterThan(0)
			end
		)

		t.test("자기 배는 자기 폭발에 맞지 않는다(발사자 차량 무시)", function()
			local world, driven = newScene()
			local before = driven.vehicleHealth()
			world.fireVehicle(driven.Player, 2, FORWARD)
			world.stepFrames(40, 0.05)
			expect(driven.vehicleHealth()).toBe(before)
		end)
	end)
end
