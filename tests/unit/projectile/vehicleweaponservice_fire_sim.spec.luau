--!nonstrict
-- VehicleWeaponService Vehicle.Fire 시뮬레이션 스펙(실제 VehicleWeaponService·ProjectileService·VehicleService·CombatService·WeaponRules 소스를 가짜 세계에서 실행, D-020).
-- 계약: docs/stages/stage-6b.md §3.5(검증 순서 ①~⑪), D-146·D-147·D-149. 사양 문장: "서버 권한: 데미지는 서버에서만 확정" — 클라이언트는 (슬롯, 조준 방향, 시각, 발사 번호)만 보내고
--   원점·퍼짐·탄속·피해·탄약은 서버가 정한다. 운전석 탑승자만 쏜다("승객 사격은 하지 않는다"). 탄약은 차량에 붙는다(운전자가 바뀌어도 유지). 발사 간격·탄창·재장전은 4단계 WeaponRules 를 그대로 쓴다.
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

	-- opts = { vehicle = "Mil_Tank_T1" | "Mil_MissileLauncher_T1", yaw, position, config = { 섹션 이름 = 함수 }, spread = true(퍼짐을 그대로 둔다), noWait = true(앉은 직후 그대로) }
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
				if opts.spread ~= true then
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end
			end,
		}
		for name, fn in opts.config or {} do
			config[name] = fn
		end
		local world = ServiceWorld.new({ services = SERVICES, projectile = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.Weapon = world.Services.VehicleWeaponService
		world.Vehicles = world.Services.VehicleService
		-- ProjectileService.spawn 감시: 요청을 기록하고 force 가 있으면 그 코드로 실패시킨다
		world.spy = { calls = {}, force = nil }
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.spy.calls, req)
			if world.spy.force ~= nil then
				return nil, world.spy.force
			end
			return original(req)
		end
		world.firedLog = {}
		world.Weapon.Fired:Connect(function(...)
			table.insert(world.firedLog, { ... })
		end)
		local driven = world.addDrivenVehicle({
			VehicleId = opts.vehicle,
			Position = opts.position or TANK_AT,
			Yaw = opts.yaw or 0,
		})
		expect(driven.Seated).toBe(true)
		if opts.noWait ~= true then
			world.advance(1) -- 장착 대기(EquipTime 0.5 초) 지남
		end
		return world, driven
	end

	local function passenger(world, driven, faction)
		return world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = faction or "Military" })
	end

	local function mag(world, driven, slot)
		return world.Weapon.getWeaponState(driven.Vehicle)[slot or 1].Mag
	end

	local function rejected(world, code)
		return world.Weapon.getCounters().Rejected[code] or 0
	end

	local function unit(vector)
		return vector.Unit
	end

	local function near(vector, x, y, z, tolerance)
		expect(vector.X).toBeNear(x, tolerance or 1e-6)
		expect(vector.Y).toBeNear(y, tolerance or 1e-6)
		expect(vector.Z).toBeNear(z, tolerance or 1e-6)
	end

	t.describe("운전자 발사 성공", function()
		t.test(
			"운전자가 쏘면 ProjectileService.spawn 이 서버 값으로 불리고 Fired·탄창·카운터가 갱신된다",
			function()
				local world, driven = newScene()
				local seq = world.fireVehicle(driven.Player, 1, FORWARD)
				expect(#world.spy.calls).toBe(1)
				local req = world.spy.calls[1]
				expect(req.Attacker).toBe(driven.Player)
				expect(req.WeaponId).toBe(CANNON)
				expect(req.Kind).toBe("Heavy")
				expect(req.FireSeq).toBe(seq)
				local cfg = world.Config.VehicleWeapons[CANNON].Projectile
				expect(req.Velocity.Magnitude).toBeNear(cfg.Speed, 1e-6)
				expect(req.Gravity).toBe(cfg.Gravity)
				expect(req.Lifetime).toBe(cfg.Lifetime)
				expect(req.MaxRange).toBe(cfg.MaxRange)
				expect(req.Explosion.Radius).toBe(cfg.ExplosionRadius)
				expect(req.Explosion.Damage).toBe(cfg.ExplosionDamage)
				expect(mag(world, driven)).toBe(world.Config.VehicleWeapons[CANNON].MagazineSize - 1)
				expect(world.Weapon.getCounters().Shots).toBe(1)
				expect(world.Projectile.getLiveCount(driven.Player)).toBe(1)
				expect(#world.firedLog).toBe(1)
				expect(world.firedLog[1][1]).toBe(driven.Player)
				expect(world.firedLog[1][2]).toBe(driven.Vehicle)
				expect(world.firedLog[1][3]).toBe(CANNON)
				expect(world.firedLog[1][4]).toBe(1) -- 투사체 Id
			end
		)

		t.test(
			"발사 무시 목록(IgnoreInstances)에 차량 Model 과 모든 탑승자 캐릭터가 들어간다",
			function()
				local world, driven = newScene()
				local rider = passenger(world, driven)
				world.fireVehicle(driven.Player, 1, FORWARD)
				local ignore = world.spy.calls[1].IgnoreInstances
				expect(table.find(ignore, driven.Vehicle) ~= nil).toBe(true)
				expect(table.find(ignore, driven.Model) ~= nil).toBe(true)
				expect(table.find(ignore, rider.Model) ~= nil).toBe(true)
				expect(#ignore).toBe(3)
			end
		)

		t.test("미사일 발사대도 같은 길을 탄다(연발: 간격 후 다시 쏜다)", function()
			local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(world.spy.calls[1].WeaponId).toBe(MISSILE)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(2)
			expect(mag(world, driven)).toBe(world.Config.VehicleWeapons[MISSILE].MagazineSize - 2)
		end)
	end)

	t.describe(
		"서버가 원점·방향을 정한다(클라이언트 원점은 받지도 쓰지도 않는다)",
		function()
			t.test("장갑차 탄은 회전한 실제 포구를 사용한다", function()
				local world, driven = newScene({ vehicle = "Mil_Apc_T1" })
				local vehicle = driven.Vehicle
				vehicle:SetAttribute("EquipmentMuzzle", Vector3.new(0, 4, -8))
				vehicle:SetAttribute("EquipmentMuzzleYaw", Vector3.new(0, 4, 0))
				vehicle:SetAttribute("EquipmentMuzzlePitch", Vector3.new(0, 4, -1))
				world.fireVehicle(driven.Player, 1, Vector3.new(1, 0, 0))
				near(world.spy.calls[1].Origin, 8, TANK_AT.Y + 4, 0)
			end)

			t.test(
				"분리 포신이 없는 장갑차는 내부에서 시작할 탄을 차체 경계에서 쏜다",
				function()
					local world, driven = newScene({ vehicle = "Mil_Apc_T1" })
					driven.Vehicle:SetAttribute("EquipmentMuzzleHull", Vector3.new(10, 8, 18))
					world.fireVehicle(driven.Player, 1, FORWARD)
					near(world.spy.calls[1].Origin, 0, TANK_AT.Y + 3, -9)
				end
			)

			t.test("원점 = 차체 CFrame × (PivotOffset + 방향 × MuzzleLength)", function()
				local world, driven = newScene()
				world.fireVehicle(driven.Player, 1, FORWARD)
				local mount = world.Config.VehicleWeapons[CANNON].Mount
				near(
					world.spy.calls[1].Origin,
					TANK_AT.X + mount.PivotOffset[1],
					TANK_AT.Y + mount.PivotOffset[2],
					TANK_AT.Z + mount.PivotOffset[3] - mount.MuzzleLength
				)
			end)

			t.test(
				"차체가 돌아 있으면 로컬 방향 기준으로 원점이 간다(방향 오른쪽 = 로컬 +X)",
				function()
					local world, driven = newScene({ yaw = 90 }) -- 차체 앞 = 월드 -X, 오른쪽 = 월드 -Z
					world.fireVehicle(driven.Player, 1, Vector3.new(-1, 0, 0)) -- 월드 -X = 차체 앞
					local mount = world.Config.VehicleWeapons[CANNON].Mount
					local origin = world.spy.calls[1].Origin
					-- 로컬 점 (PivotOffset + 앞 × MuzzleLength) = (0, 2.5, -8.5) 를 Y 로 90° 돌리면 월드 x = 로컬 z, z = -로컬 x
					near(
						origin,
						TANK_AT.X + mount.PivotOffset[3] - mount.MuzzleLength,
						TANK_AT.Y + mount.PivotOffset[2],
						TANK_AT.Z - mount.PivotOffset[1]
					)
					near(unit(world.spy.calls[1].Velocity), -1, 0, 0)
				end
			)

			t.test(
				"차체가 움직이면 원점이 서버가 보는 차체 위치를 따라간다(발사자 캐릭터 위치는 쓰지 않는다)",
				function()
					local world, driven = newScene()
					world.setVehicleCFrame(driven.Vehicle, MapWorld.CFrame.new(100, 30, 50))
					world.fireVehicle(driven.Player, 1, FORWARD)
					local mount = world.Config.VehicleWeapons[CANNON].Mount
					near(
						world.spy.calls[1].Origin,
						100 + mount.PivotOffset[1],
						30 + mount.PivotOffset[2],
						50 + mount.PivotOffset[3] - mount.MuzzleLength
					)
				end
			)

			t.test(
				"퍼짐: 고정 난수 수열로 정해진 원뿔 안 방향이고 난수는 서비스의 Random 하나에서만 뽑는다",
				function()
					local world, driven = newScene({ spread = true })
					world.setRandomSequence({ 0.5, 0.25 }, "VehicleWeaponService")
					world.fireVehicle(driven.Player, 1, FORWARD)
					local spreadDegrees = world.Config.VehicleWeapons[CANNON].Spread
					local velocity = unit(world.spy.calls[1].Velocity)
					local angle = math.deg(math.acos(math.clamp(velocity:Dot(FORWARD), -1, 1)))
					expect(angle).toBeNear(spreadDegrees * math.sqrt(0.5), 1e-4) -- sampleCone: 각 = 퍼짐 × √u1
					expect(#world.randomLog).toBe(2)
				end
			)

			t.test(
				"회전축 → 포구 사이에 얇은 벽이 있으면 원점이 회전축이 되어 벽 너머로 시작하지 않는다",
				function()
					local world, driven = newScene()
					local mount = world.Config.VehicleWeapons[CANNON].Mount
					-- 회전축(z = -0.5)과 포구(z = -8.5) 사이 z = -4 에 얇은 벽
					world.addPart(Vector3.new(0, 24.5, -4), Vector3.new(20, 20, 0.4), "ThinWall")
					world.fireVehicle(driven.Player, 1, FORWARD)
					expect(#world.spy.calls).toBe(1)
					near(
						world.spy.calls[1].Origin,
						TANK_AT.X + mount.PivotOffset[1],
						TANK_AT.Y + mount.PivotOffset[2],
						TANK_AT.Z + mount.PivotOffset[3]
					)
				end
			)

			t.test(
				"벽이 포구 너머(회전축 → 포구 선분 밖)에 있으면 원점은 포구 그대로다",
				function()
					local world, driven = newScene()
					world.addPart(Vector3.new(0, 24.5, -20), Vector3.new(20, 20, 0.4), "FarWall")
					world.fireVehicle(driven.Player, 1, FORWARD)
					local mount = world.Config.VehicleWeapons[CANNON].Mount
					near(
						world.spy.calls[1].Origin,
						TANK_AT.X + mount.PivotOffset[1],
						TANK_AT.Y + mount.PivotOffset[2],
						TANK_AT.Z + mount.PivotOffset[3] - mount.MuzzleLength
					)
				end
			)

			t.test("퍼짐 0 이면 조준 방향 그대로(난수 수열이 달라도 같다)", function()
				local world, driven = newScene()
				world.setRandomSequence({ 0.9, 0.1 }, "VehicleWeaponService")
				world.fireVehicle(driven.Player, 1, FORWARD)
				near(unit(world.spy.calls[1].Velocity), 0, 0, -1)
			end)
		end
	)

	t.test("직접 사격은 포신이 다 돌 때까지 기다린다", function()
		local world, driven = newScene({ mass = true })
		world.fireVehicle(driven.Player, 1, Vector3.new(1, 0, 0))
		expect(#world.spy.calls).toBe(0)
		world.stepFrames(15, 1 / 30)
		local angle = driven.Vehicle:GetAttribute("TurretYaw")
		expect(angle > 0 and angle < 90).toBe(true)
		expect(#world.spy.calls).toBe(0)
		world.stepFrames(100, 1 / 30)
		expect(#world.spy.calls).toBe(1)
		near(unit(world.spy.calls[1].Velocity), 1, 0, 0)
	end)

	t.describe("포탑 가동 범위로 자른다", function()
		t.test("전차: 방위는 전방위라 그대로, 고각은 위 한계(PitchMax)까지만", function()
			local world, driven = newScene()
			local mount = world.Config.VehicleWeapons[CANNON].Mount
			world.fireVehicle(driven.Player, 1, Vector3.new(1, 0, 0)) -- 오른쪽 90°(제한 없음)
			near(unit(world.spy.calls[1].Velocity), 1, 0, 0)
			world.advance(4)
			world.fireVehicle(driven.Player, 1, Vector3.new(0, 1, 0)) -- 수직 위 → PitchMax
			local velocity = unit(world.spy.calls[2].Velocity)
			expect(math.deg(math.asin(velocity.Y))).toBeNear(mount.PitchMax, 1e-6)
			world.advance(4)
			world.fireVehicle(driven.Player, 1, Vector3.new(0, -1, 0)) -- 수직 아래 → PitchMin
			velocity = unit(world.spy.calls[3].Velocity)
			expect(math.deg(math.asin(velocity.Y))).toBeNear(mount.PitchMin, 1e-6)
		end)

		t.test("발사대: 방위 ±60° 밖은 가까운 쪽 끝으로 잘린다", function()
			local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
			local mount = world.Config.VehicleWeapons[MISSILE].Mount
			world.fireVehicle(driven.Player, 1, Vector3.new(1, 0, 0)) -- 오른쪽 90° → +60°
			local velocity = unit(world.spy.calls[1].Velocity)
			near(velocity, math.sin(math.rad(mount.YawMax)), 0, -math.cos(math.rad(mount.YawMax)), 1e-6)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, Vector3.new(-1, 0, 0)) -- 왼쪽 90° → -60°
			velocity = unit(world.spy.calls[2].Velocity)
			near(velocity, math.sin(math.rad(mount.YawMin)), 0, -math.cos(math.rad(mount.YawMin)), 1e-6)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, Vector3.new(0, 0, 1)) -- 뒤(180°) → 가까운 쪽 끝(같으면 YawMax 쪽)
			velocity = unit(world.spy.calls[3].Velocity)
			expect(math.abs(velocity.X)).toBeNear(math.sin(math.rad(mount.YawMax)), 1e-6)
		end)

		t.test("범위 안 방향은 그대로다(잘림 거짓 양성 없음)", function()
			local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
			local direction = Vector3.new(0.3, 0.2, -1).Unit
			world.fireVehicle(driven.Player, 1, direction)
			near(unit(world.spy.calls[1].Velocity), direction.X, direction.Y, direction.Z, 1e-9)
		end)
	end)

	t.describe("운전자만 쏜다(DriverOnly)", function()
		t.test("승객은 NotDriver 로 거절된다(투사체 없음·탄창 그대로)", function()
			local world, driven = newScene()
			local rider = passenger(world, driven)
			expect(rider.Seated).toBe(true)
			world.fireVehicle(rider.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(0)
			expect(rejected(world, "NotDriver")).toBe(1)
			expect(mag(world, driven)).toBe(world.Config.VehicleWeapons[CANNON].MagazineSize)
		end)

		t.test("Config.Projectile.Vehicle.DriverOnly = false 면 승객도 쏜다(승객 허용 옵션)", function()
			local world, driven = newScene({
				config = {
					Projectile = function(section)
						section.Vehicle.DriverOnly = false
					end,
				},
			})
			local rider = passenger(world, driven)
			world.fireVehicle(rider.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(1)
			expect(world.spy.calls[1].Attacker).toBe(rider.Player)
		end)

		t.test("걸어 다니는 사람은 NotInVehicle", function()
			local world = newScene()
			local walker = world.addPlayer("Walker")
			world.addHuman(walker, { faction = "Military", position = Vector3.new(50, 5, 50) })
			world.fireVehicle(walker, 1, FORWARD)
			expect(#world.spy.calls).toBe(0)
			expect(rejected(world, "NotInVehicle")).toBe(1)
		end)

		t.test("죽은 운전자는 NotAlive", function()
			local world, driven = newScene()
			driven.Humanoid.Health = 0
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(0)
			expect(rejected(world, "NotAlive")).toBe(1)
		end)

		t.test("차량이 파괴된 뒤에는 쏘지 못한다(파괴 시 운전자 처리 포함)", function()
			local world, driven = newScene()
			world.Vehicles.damage(driven.Vehicle, 1e6, { Kind = "Heavy", AttackerFaction = "Monster" })
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(0)
			expect(world.Weapon.getCounters().Shots).toBe(0)
		end)

		t.test("차량 생존 검사는 VehicleDestroyed 로 거절한다", function()
			local world, driven = newScene()
			local realInfo = world.Vehicles.getVehicleInfo
			world.Vehicles.getVehicleInfo = function(vehicle)
				local info = realInfo(vehicle)
				info.Alive = false
				return info
			end
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(rejected(world, "VehicleDestroyed")).toBe(1)
			expect(#world.spy.calls).toBe(0)
		end)

		t.test(
			"슬롯 번호가 범위 밖이면(차량에 없는 슬롯) 리모트 검증에서 버려진다",
			function()
				local world, driven = newScene()
				world.fireVehicle(driven.Player, 2, FORWARD)
				world.fireVehicle(driven.Player, 0, FORWARD)
				world.fireVehicle(driven.Player, 1.5, FORWARD)
				expect(#world.spy.calls).toBe(0)
				expect(world.Weapon.getCounters().Shots).toBe(0)
			end
		)
	end)

	t.describe("발사 번호(seq)·시각·방향 검증", function()
		t.test(
			"seq 는 단조 증가여야 한다(같은 값·낮은 값은 BadSeq, 통과한 번호가 기준이 된다)",
			function()
				local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
				world.fireVehicle(driven.Player, 1, FORWARD, { seq = 5 })
				world.advance(1)
				world.fireVehicle(driven.Player, 1, FORWARD, { seq = 5 })
				world.fireVehicle(driven.Player, 1, FORWARD, { seq = 3 })
				expect(rejected(world, "BadSeq")).toBe(2)
				expect(#world.spy.calls).toBe(1)
				world.fireVehicle(driven.Player, 1, FORWARD, { seq = 6 })
				expect(#world.spy.calls).toBe(2)
			end
		)

		t.test("seq 가 직전보다 MaxFireSeqGap 넘게 뛰면 BadSeq", function()
			local world, driven = newScene()
			local gap = world.Config.Projectile.Vehicle.MaxFireSeqGap
			world.fireVehicle(driven.Player, 1, FORWARD, { seq = gap + 1 })
			expect(rejected(world, "BadSeq")).toBe(1)
			world.fireVehicle(driven.Player, 1, FORWARD, { seq = gap }) -- 경계(직전 0 + 간격 = 허용)
			expect(#world.spy.calls).toBe(1)
		end)

		t.test("시각 편차가 MaxClientTimeSkew 를 넘으면 BadTime(경계는 허용)", function()
			local world, driven = newScene()
			local skew = world.Config.Combat.MaxClientTimeSkew
			world.fireVehicle(driven.Player, 1, FORWARD, { time = world.serverTime + skew + 1 })
			world.fireVehicle(driven.Player, 1, FORWARD, { time = world.serverTime - skew - 1 })
			expect(rejected(world, "BadTime")).toBe(2)
			world.fireVehicle(driven.Player, 1, FORWARD, { time = world.serverTime + skew })
			expect(#world.spy.calls).toBe(1)
		end)

		t.test("방향 길이가 1 ± 허용 오차 밖이면 BadDirection", function()
			local world, driven = newScene()
			local tolerance = world.Config.Combat.DirectionLengthTolerance
			for _, bad in { Vector3.new(0, 0, -2), Vector3.zero, Vector3.new(0, 0, -(1 + tolerance + 0.01)) } do
				world.fireVehicle(driven.Player, 1, bad)
			end
			expect(rejected(world, "BadDirection")).toBe(3)
			expect(#world.spy.calls).toBe(0)
			world.fireVehicle(driven.Player, 1, Vector3.new(0, 0, -(1 + tolerance - 0.01))) -- 안이면 정규화해 받는다
			expect(#world.spy.calls).toBe(1)
			near(unit(world.spy.calls[1].Velocity), 0, 0, -1)
		end)

		t.test("리모트 인자가 비정상이면(타입·NaN) 핸들러까지 가지 않는다", function()
			local world, driven = newScene()
			world.fireEvent(driven.Player, "Vehicle.Fire", 1, "up", world.serverTime, 1)
			world.fireEvent(driven.Player, "Vehicle.Fire", 1, FORWARD, 0 / 0, 2)
			world.fireEvent(driven.Player, "Vehicle.Fire", 1, FORWARD, world.serverTime, 0)
			world.fireEvent(driven.Player, "Vehicle.Fire", 1, Vector3.new(0 / 0, 0, -1), world.serverTime, 3)
			expect(#world.spy.calls).toBe(0)
			expect(next(world.Weapon.getCounters().Rejected)).toBeNil()
		end)
	end)

	t.describe("탄창·재장전·간격(WeaponRules 그대로)", function()
		t.test("간격 안에 또 쏘면 TooSoon, 간격이 지나면 쏜다(허용 오차 반영)", function()
			local world, driven = newScene()
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(rejected(world, "TooSoon")).toBe(1)
			expect(mag(world, driven)).toBe(world.Config.VehicleWeapons[CANNON].MagazineSize - 1)
			local interval = 60 / world.Config.VehicleWeapons[CANNON].RoundsPerMinute
			world.advance(interval * (1 - world.Config.Combat.FireIntervalTolerance))
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(2)
		end)

		t.test("앉은 직후 EquipTime 동안은 NotReady, 지나면 쏜다", function()
			local world, driven = newScene({ noWait = true })
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(rejected(world, "NotReady")).toBe(1)
			expect(#world.spy.calls).toBe(0)
			world.advance(world.Config.VehicleWeapons[CANNON].EquipTime + 0.1)
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(1)
		end)

		t.test(
			"탄창이 비면 곧바로 자동 재장전하고(Reloading), 끝나면 예비 탄에서 채운다",
			function()
				local world, driven = newScene()
				local cfg = world.Config.VehicleWeapons[CANNON]
				local interval = 60 / cfg.RoundsPerMinute
				for index = 1, cfg.MagazineSize do
					world.fireVehicle(driven.Player, 1, FORWARD)
					if index < cfg.MagazineSize then
						world.advance(interval)
					end
				end
				expect(#world.spy.calls).toBe(cfg.MagazineSize)
				local view = world.Weapon.getWeaponState(driven.Vehicle)[1]
				expect(view.Mag).toBe(0)
				expect(view.ReloadEndsAt).never.toBeNil()
				world.fireVehicle(driven.Player, 1, FORWARD)
				expect(rejected(world, "Reloading")).toBe(1)
				world.advance(cfg.ReloadTime + 0.5)
				view = world.Weapon.getWeaponState(driven.Vehicle)[1]
				expect(view.Mag).toBe(cfg.MagazineSize)
				expect(view.Reserve).toBe(cfg.ReserveAmmo - cfg.MagazineSize)
				expect(view.ReloadEndsAt).toBeNil()
			end
		)

		t.test("AutoReloadWhenEmpty = false 면 빈 탄창은 NoAmmo, 수동 재장전으로 채운다", function()
			local world, driven = newScene({
				config = {
					Projectile = function(section)
						section.Vehicle.AutoReloadWhenEmpty = false
					end,
				},
			})
			local cfg = world.Config.VehicleWeapons[CANNON]
			local interval = 60 / cfg.RoundsPerMinute
			for index = 1, cfg.MagazineSize do
				world.fireVehicle(driven.Player, 1, FORWARD)
				if index < cfg.MagazineSize then
					world.advance(interval)
				end
			end
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(rejected(world, "NoAmmo")).toBe(1)
			world.reloadVehicle(driven.Player, 1)
			world.advance(cfg.ReloadTime + 0.5)
			expect(mag(world, driven)).toBe(cfg.MagazineSize)
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(#world.spy.calls).toBe(cfg.MagazineSize + 1)
		end)

		t.test(
			"Debug.Projectile.ForceUnlimitedAmmo 면 탄창이 줄지 않는다(간격 검사는 그대로)",
			function()
				local world, driven = newScene({
					config = {
						Debug = function(section)
							section.Projectile.ForceUnlimitedAmmo = true
						end,
					},
				})
				local cfg = world.Config.VehicleWeapons[CANNON]
				local interval = 60 / cfg.RoundsPerMinute
				for _ = 1, cfg.MagazineSize + 2 do
					world.fireVehicle(driven.Player, 1, FORWARD)
					world.advance(interval)
				end
				expect(#world.spy.calls).toBe(cfg.MagazineSize + 2)
				expect(mag(world, driven)).toBe(cfg.MagazineSize)
				world.fireVehicle(driven.Player, 1, FORWARD)
				world.fireVehicle(driven.Player, 1, FORWARD)
				expect(rejected(world, "TooSoon")).toBe(1)
			end
		)
	end)

	t.describe("spawn 실패 시 소비를 되돌린다", function()
		t.test(
			"spawn 이 코드를 돌려주면 그 코드로 거절되고 탄창·발사 간격이 소비되지 않는다",
			function()
				local world, driven = newScene()
				world.spy.force = "TotalCap"
				world.fireVehicle(driven.Player, 1, FORWARD)
				expect(rejected(world, "TotalCap")).toBe(1)
				expect(mag(world, driven)).toBe(world.Config.VehicleWeapons[CANNON].MagazineSize)
				expect(world.Weapon.getCounters().Shots).toBe(0)
				expect(#world.firedLog).toBe(0)
				world.spy.force = nil
				world.fireVehicle(driven.Player, 1, FORWARD) -- 간격도 소비되지 않았으므로 바로 쏜다
				expect(world.Weapon.getCounters().Shots).toBe(1)
			end
		)

		t.test(
			"실제 발사자별 상한(OwnerCap)에 걸리면 거절되고 탄은 한 발만 소비된다",
			function()
				local world, driven = newScene({
					vehicle = "Mil_MissileLauncher_T1",
					config = {
						Projectile = function(section)
							section.Limits.MaxPerOwner = 1
						end,
					},
				})
				world.fireVehicle(driven.Player, 1, FORWARD)
				world.advance(1)
				world.fireVehicle(driven.Player, 1, FORWARD)
				expect(rejected(world, "OwnerCap")).toBe(1)
				expect(mag(world, driven)).toBe(world.Config.VehicleWeapons[MISSILE].MagazineSize - 1)
			end
		)
	end)

	t.describe("탄약은 차량에 붙는다(운전자가 바뀌어도 유지)", function()
		t.test("운전자 A 가 쏜 뒤 내리고 B 가 앉아도 탄창이 이어지고 B 도 쏜다", function()
			local world, driven = newScene({ vehicle = "Mil_MissileLauncher_T1" })
			world.fireVehicle(driven.Player, 1, FORWARD)
			world.advance(1)
			world.fireVehicle(driven.Player, 1, FORWARD)
			local cfg = world.Config.VehicleWeapons[MISSILE]
			expect(mag(world, driven)).toBe(cfg.MagazineSize - 2)
			world.Vehicles.eject(driven.Player)
			local other = world.addPlayer("Other")
			world.addHuman(other, { faction = "Military", position = Vector3.new(0, 30, 0) })
			expect(world.boardVehicle(other, driven.Vehicle, "SeatDriver")).toBe(true)
			world.advance(1)
			expect(mag(world, driven)).toBe(cfg.MagazineSize - 2)
			world.fireVehicle(other, 1, FORWARD) -- B 의 seq 는 1 부터
			expect(world.spy.calls[#world.spy.calls].Attacker).toBe(other)
			expect(mag(world, driven)).toBe(cfg.MagazineSize - 3)
		end)

		t.test("내린 사람은 더 쏘지 못한다(NotInVehicle)", function()
			local world, driven = newScene()
			world.Vehicles.eject(driven.Player)
			world.fireVehicle(driven.Player, 1, FORWARD)
			expect(rejected(world, "NotInVehicle")).toBe(1)
		end)

		t.test("두 차량의 탄약은 따로다", function()
			local world, first = newScene()
			local second = world.addDrivenVehicle({ Position = Vector3.new(100, 22, 0) })
			world.advance(1)
			world.fireVehicle(first.Player, 1, FORWARD)
			expect(mag(world, first)).toBe(world.Config.VehicleWeapons[CANNON].MagazineSize - 1)
			expect(mag(world, second)).toBe(world.Config.VehicleWeapons[CANNON].MagazineSize)
		end)
	end)
end
