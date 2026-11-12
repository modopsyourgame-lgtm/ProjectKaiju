--!nonstrict
-- VehicleWeaponService 포탑 Attribute 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6b.md §3.5(Vehicle.Aim), §5, D-149.
-- 규칙: 운전석 탑승자가 보낸 조준 방향(시각용)을 서버가 포탑 가동 범위 안으로 잘라 차량 Model 의 Attribute TurretYaw/TurretPitch(차체 기준 도)에 쓴다.
--   변화량이 TurretAttrEpsilon 이하면 다시 쓰지 않고(복제 부담), AimSendIntervalMin 보다 잦은 요청은 버린다. 운전자가 아니거나 포탑 무기가 없는 차량이면 무시한다. 발사도 같은 Attribute 를 갱신한다.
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
	local YAW, PITCH = "TurretYaw", "TurretPitch"

	local function newScene(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = SERVICES,
			projectile = true,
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
		world.Weapon = world.Services.VehicleWeaponService
		local driven = world.addDrivenVehicle({
			VehicleId = opts.vehicle,
			Position = TANK_AT,
			Yaw = opts.yaw or 0,
			Faction = opts.faction,
		})
		expect(driven.Seated).toBe(true)
		world.advance(1)
		return world, driven
	end

	local function aim(world, player, direction)
		world.aimVehicle(player, direction)
		world.advance(0.1) -- AimSendIntervalMin(0.05 초)보다 길게
	end

	-- 그 차량 Attribute 쓰기 횟수(이름별)
	local function writes(world, vehicle, name)
		local count = 0
		for _, entry in world.attrLog(vehicle) do
			if entry[1] == name then
				count += 1
			end
		end
		return count
	end

	t.describe("Vehicle.Aim 이 한계 안으로 잘라 Attribute 에 쓴다", function()
		t.test("차량 생성(처음 운전자가 앉을 때) Attribute 는 0/0 이다", function()
			local _, driven = newScene()
			expect(driven.Vehicle:GetAttribute(YAW)).toBe(0)
			expect(driven.Vehicle:GetAttribute(PITCH)).toBe(0)
		end)

		t.test("전차: 방위는 전방위라 그대로, 고각은 한계까지만 쓴다", function()
			local world, driven = newScene()
			local mount = world.Config.VehicleWeapons.VWpn_TankCannon_T1.Mount
			aim(world, driven.Player, Vector3.new(1, 0, 0)) -- 오른쪽 90°
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, 1e-6)
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(0, 1e-6)
			aim(world, driven.Player, Vector3.new(0, 1, 0)) -- 수직 위 → PitchMax
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(mount.PitchMax, 1e-6)
			aim(world, driven.Player, Vector3.new(-1, -1, 0).Unit) -- 왼쪽 -90°, 아래 45° → PitchMin
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(-90, 1e-6)
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(mount.PitchMin, 1e-6)
			expect(world.Weapon.getCounters().AimUpdates).toBe(3)
		end)

		t.test("발사대: 방위 ±60° 밖은 가까운 쪽 끝, 고각은 70° 까지", function()
			local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
			local mount = world.Config.VehicleWeapons.VWpn_Missile_T1.Mount
			aim(world, driven.Player, Vector3.new(1, 0, 0))
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(mount.YawMax, 1e-6)
			aim(world, driven.Player, Vector3.new(-1, 0, 0))
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(mount.YawMin, 1e-6)
			aim(world, driven.Player, Vector3.new(0, 1, -0.0001).Unit)
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(mount.PitchMax, 1e-6)
		end)

		t.test(
			"각도는 차체 기준이다(차체가 돌아 있으면 월드 방향을 로컬로 바꿔 쓴다)",
			function()
				local world, driven = newScene({ yaw = 90 }) -- 차체 앞 = 월드 -X
				aim(world, driven.Player, Vector3.new(-1, 0, 0))
				expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(0, 1e-6)
				aim(world, driven.Player, FORWARD) -- 월드 -Z = 차체 기준 오른쪽 +90°
				expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, 1e-6)
			end
		)

		t.test("방향 길이가 비정상이면 무시한다", function()
			local world, driven = newScene()
			aim(world, driven.Player, Vector3.new(3, 0, 0))
			aim(world, driven.Player, Vector3.zero)
			expect(driven.Vehicle:GetAttribute(YAW)).toBe(0)
			expect(world.Weapon.getCounters().AimUpdates).toBe(0)
		end)
	end)

	t.test("서버가 질량에 따른 회전 속도로 연속 조준을 제한한다", function()
		local world, driven = newScene({ mass = true })
		local cfg = world.Config.VehicleDynamics
		local rate = cfg.BaseTurretDegrees * cfg.Mass[cfg.ClassById.Mil_Tank_T1].Turret
		aim(world, driven.Player, Vector3.new(1, 0, 0))
		local first = driven.Vehicle:GetAttribute(YAW)
		expect(first).toBeNear(rate * cfg.MaxTurretStep, 1e-6)
		aim(world, driven.Player, Vector3.new(1, 0, 0))
		expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(first + rate * 0.1, 1e-6)
		for _ = 1, 20 do
			aim(world, driven.Player, Vector3.new(1, 0, 0))
		end
		expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, world.Config.Projectile.Vehicle.TurretAttrEpsilon)
	end)

	t.describe("재쓰기 억제·요청 간격", function()
		t.test(
			"변화량이 TurretAttrEpsilon 이하면 다시 쓰지 않는다(경계 포함), 넘으면 쓴다",
			function()
				local world, driven = newScene()
				local epsilon = world.Config.Projectile.Vehicle.TurretAttrEpsilon
				local function direction(yawDegrees)
					local rad = math.rad(yawDegrees)
					return Vector3.new(math.sin(rad), 0, -math.cos(rad))
				end
				aim(world, driven.Player, direction(90))
				local before = writes(world, driven.Vehicle, YAW)
				aim(world, driven.Player, direction(90 + epsilon * 0.9))
				expect(writes(world, driven.Vehicle, YAW)).toBe(before)
				expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, 1e-6)
				aim(world, driven.Player, direction(90 + epsilon + 0.2))
				expect(writes(world, driven.Vehicle, YAW)).toBe(before + 1)
				expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90 + epsilon + 0.2, 1e-6)
				expect(world.Weapon.getCounters().AimUpdates).toBe(2)
			end
		)

		t.test("방위 랩(±180 경계)을 가로질러도 최단 호로 변화를 센다", function()
			local world, driven = newScene()
			aim(world, driven.Player, Vector3.new(0, 0, 1)) -- 180°
			local before = writes(world, driven.Vehicle, YAW)
			aim(world, driven.Player, Vector3.new(-math.sin(math.rad(0.1)), 0, math.cos(math.rad(0.1)))) -- -179.9° (호 거리 0.2)
			expect(writes(world, driven.Vehicle, YAW)).toBe(before)
		end)

		t.test("AimSendIntervalMin 보다 잦은 요청은 버린다", function()
			local world, driven = newScene()
			world.aimVehicle(driven.Player, Vector3.new(1, 0, 0))
			world.aimVehicle(driven.Player, Vector3.new(-1, 0, 0)) -- 같은 순간: 버림
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, 1e-6)
			world.advance(world.Config.Projectile.Vehicle.AimSendIntervalMin - 0.01)
			world.aimVehicle(driven.Player, Vector3.new(-1, 0, 0)) -- 아직 짧다
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, 1e-6)
			world.advance(0.02)
			world.aimVehicle(driven.Player, Vector3.new(-1, 0, 0))
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(-90, 1e-6)
		end)
	end)

	t.describe("운전자·포탑 무기가 아니면 무시", function()
		t.test("승객·걷는 사람은 포탑을 돌리지 못한다", function()
			local world, driven = newScene()
			local rider = world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
			expect(rider.Seated).toBe(true)
			local walker = world.addPlayer("Walker")
			world.addHuman(walker, { faction = "Military", position = Vector3.new(50, 5, 50) })
			aim(world, rider.Player, Vector3.new(1, 0, 0))
			aim(world, walker, Vector3.new(1, 0, 0))
			expect(driven.Vehicle:GetAttribute(YAW)).toBe(0)
			expect(world.Weapon.getCounters().AimUpdates).toBe(0)
		end)

		t.test("무기가 없는 차량은 Attribute 가 없고 Aim 도 무시된다", function()
			local world, driven = newScene({ vehicle = "Civ_Vehicle_1", faction = "Civilian" })
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNil()
			aim(world, driven.Player, Vector3.new(1, 0, 0))
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNil()
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNil()
			expect(world.Weapon.getCounters().AimUpdates).toBe(0)
		end)

		t.test("리모트 인자가 Vector3 가 아니면 버려진다", function()
			local world, driven = newScene()
			world.fireEvent(driven.Player, "Vehicle.Aim", "right")
			world.fireEvent(driven.Player, "Vehicle.Aim", Vector3.new(0 / 0, 0, 1))
			expect(world.Weapon.getCounters().AimUpdates).toBe(0)
		end)
	end)

	t.describe("발사도 같은 Attribute 를 갱신한다", function()
		t.test("쏜 방향(한계 안으로 자른 값)이 TurretYaw/TurretPitch 에 쓰인다", function()
			local world, driven = newScene()
			local mount = world.Config.VehicleWeapons.VWpn_TankCannon_T1.Mount
			local direction = Vector3.new(1, 1, 0).Unit -- 오른쪽 90°, 고각 45° → 35° 로 잘림
			world.fireVehicle(driven.Player, 1, direction)
			expect(driven.Vehicle:GetAttribute(YAW)).toBeNear(90, 1e-6)
			expect(driven.Vehicle:GetAttribute(PITCH)).toBeNear(mount.PitchMax, 1e-6)
		end)

		t.test("거절된 발사는 포탑을 돌리지 않는다", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 1, Vector3.new(1, 0, 0), { time = world.serverTime + 1000 }) -- BadTime
			expect(driven.Vehicle:GetAttribute(YAW)).toBe(0)
		end)
	end)
end
