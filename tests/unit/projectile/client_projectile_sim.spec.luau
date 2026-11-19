--!nonstrict
-- 6b단계 클라이언트 투사체·폭발 표시(Controllers/ProjectileController + Ui/ProjectileFx) 시뮬레이션 스펙. 계약: docs/stages/stage-6b.md §3.7·§9.2.
-- 사양: "서버 권한: 데미지는 서버에서만 확정" — 클라이언트는 서버가 보낸 투사체를 같은 해석식으로 그릴 뿐이다(피해·폭발 결정 없음).
-- 진짜 컨트롤러·Fx·순수 규칙(Logic/Projectile)을 ClientWorld(opts.projectile)의 가짜 Roblox 세계에서 실행한다.
-- 확인하는 것: Spawned 로 파트 생성·서버 시각 기준 궤적(음수 경과 0·비행이 끝나면 끝 위치)·Ended 로 삭제와 폭발 구·발사자 로컬 투사체의 FireSeq 짝·짝 없는 Ended·비정상 페이로드 무시·
--   상한(MaxLiveProjectiles·MaxLiveExplosions)·EndGraceSeconds·Heartbeat 연결은 표시가 있는 동안만·Fx 폴더는 workspace 소유(ResetOnSpawn 과 무관)·Init 재호출.
-- 확인하지 못하는 것: 실제 렌더링(색·모양·크기감)·실제 복제 타이밍 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Projectile = t.load("shared/Logic/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local ProjectileConfig = t.load("shared/Config/Projectile")
	local ProjectileLook = t.load("shared/Logic/ProjectileLook")
	local VehicleWeaponData = t.load("shared/Data/VehicleWeapons")

	-- 무기의 탄 모양 계획(D-382)
	local function planOf(weaponId)
		return ProjectileLook.forWeapon(
			ProjectileConfig.Look,
			VehicleWeaponData.Info[weaponId],
			VehicleWeapons[weaponId]
		)
	end

	local TANK = Names.VehicleWeapon.TankCannon
	local MISSILE = Names.VehicleWeapon.MissileLauncher
	local TANK_PROJECTILE = VehicleWeapons[TANK].Projectile
	local CLIENT = ProjectileConfig.Client
	local FOLDER = Names.Folder.ProjectileFx

	local function newWorld(config)
		local world = ClientWorld.new({ controllers = { "ProjectileController" }, projectile = true, config = config })
		world.boot()
		return world
	end

	local function fxFolder(world)
		return world.workspace:FindFirstChild(FOLDER)
	end

	-- 폴더 안의 파트 중 이름이 같은 것
	local function partsNamed(world, name)
		local list = {}
		for _, child in fxFolder(world):GetChildren() do
			if child.Name == name then
				table.insert(list, child)
			end
		end
		return list
	end

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-6)
		expect(vector.Y).toBeNear(y, epsilon or 1e-6)
		expect(vector.Z).toBeNear(z, epsilon or 1e-6)
	end

	-- 서버가 보낸 것과 같은 정의의 순수 궤적(시험의 기대값)
	local function specOf(payload, maxRange)
		return {
			Origin = { x = payload.Origin.X, y = payload.Origin.Y, z = payload.Origin.Z },
			Velocity = { x = payload.Velocity.X, y = payload.Velocity.Y, z = payload.Velocity.Z },
			Gravity = payload.Gravity,
			Lifetime = payload.Lifetime,
			MaxRange = maxRange or TANK_PROJECTILE.MaxRange,
			Explosion = { Radius = 0, FullRadius = 0, EdgeRatio = 0, Damage = 0 },
		}
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("Projectile.Spawned: 파트 생성과 서버 시각 기준 궤적", function()
		t.test(
			"Spawned 를 받으면 Workspace/ProjectileFx 폴더에 회색 단순 파트가 생긴다(조준 레이를 막지 않는다)",
			function()
				local world = newWorld()
				expect(fxFolder(world)).never.toBeNil()
				world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0), Direction = Vector3.new(0, 0, -1) })
				local parts = partsNamed(world, "Projectile")
				expect(#parts).toBe(1)
				local part = parts[1]
				expect(part.Anchored).toBe(true)
				expect(part.CanCollide).toBe(false)
				expect(part.CanQuery).toBe(false)
				expect(part.CanTouch).toBe(false)
				-- D-382: 뿌리 파트는 눈에 안 보이고, 전차포는 포탄 모양(몸통 + 쐐기 코 4 + 꼬리 빛)이 붙는다
				expect(part.Transparency).toBe(1)
				local plan = planOf(TANK)
				expect(#part:GetChildren()).toBe(#plan.Parts)
				local body = part:FindFirstChild("Body")
				expect(body).never.toBeNil()
				expect(body.Size.Y).toBeNear(plan.Diameter, 1e-9)
				expect(body.Color.R).toBe(ProjectileConfig.Look.Ammo.Shell.BodyColor[1]) -- 가짜 Color3 는 0~255 값 그대로
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(1)
				expect(world.controllers.ProjectileController.getFx():LiveProjectiles()).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"무기마다 그 무기의 탄 종류 모양을 쓰고, 모르는 무기는 섬광 크기로 대신한다",
			function()
				local world = newWorld()
				world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(0, 5, 0) })
				local missile = partsNamed(world, "Projectile")[1]
				expect(missile:FindFirstChild("Flame")).never.toBeNil() -- 유도 미사일: 꼬리 불꽃
				expect(missile:FindFirstChild("Fin1")).never.toBeNil() -- 십자 날개
				expect(missile:FindFirstChild("Body").Size.Y).toBeNear(planOf(MISSILE).Diameter, 1e-9)
				local payload = world.sendProjectileSpawned({ Id = 2, Origin = Vector3.new(0, 5, 0) })
				payload.WeaponId = "VWpn_Unknown"
				world.fire("Projectile.Spawned", payload)
				local unknown = partsNamed(world, "Projectile")[2] -- 같은 Id 로 다시 와서 앞의 것을 바꿨다
				near(unknown.Size, CLIENT.FlashSize, CLIENT.FlashSize, CLIENT.FlashSize)
				noProblems(world)
			end
		)

		t.test(
			"위치 = 해석식 Origin + V·t + ½g·t² (t = 지금 서버 시각 - ServerTime), 머리는 속도 방향을 본다",
			function()
				local world = newWorld()
				local payload = world.sendProjectileSpawned({
					Id = 1,
					Origin = Vector3.new(10, 20, 30),
					Direction = Vector3.new(0, 0.3, -1),
				})
				local spec = specOf(payload)
				local part = partsNamed(world, "Projectile")[1]
				near(part.CFrame.Position, 10, 20, 30) -- 방금 받았다: t = 0
				for _, elapsed in { 0.5, 1.2, 2.0 } do
					world.step(elapsed - (world.now - 0), 0.05)
					local expected = Projectile.positionAt(spec, world.serverTime() - payload.ServerTime)
					near(part.CFrame.Position, expected.x, expected.y, expected.z, 1e-6)
					local velocity = Projectile.velocityAt(spec, world.serverTime() - payload.ServerTime)
					local look = part.CFrame.LookVector
					local length = math.sqrt(velocity.x ^ 2 + velocity.y ^ 2 + velocity.z ^ 2)
					near(look, velocity.x / length, velocity.y / length, velocity.z / length, 1e-6)
				end
			end
		)

		t.test(
			"서버 시각이 이미 지났으면(네트워크 지연) 그만큼 앞선 자리에서 시작하고, 미래 시각이면 원점",
			function()
				local world = newWorld()
				local late = world.sendProjectileSpawned({
					Id = 1,
					Origin = Vector3.new(0, 5, 0),
					Direction = Vector3.new(0, 0, -1),
					ServerTime = world.serverTime() - 0.4,
				})
				local spec = specOf(late)
				local expected = Projectile.positionAt(spec, 0.4)
				near(partsNamed(world, "Projectile")[1].CFrame.Position, expected.x, expected.y, expected.z)
				world.sendProjectileSpawned({
					Id = 2,
					Origin = Vector3.new(7, 5, 0),
					Direction = Vector3.new(0, 0, -1),
					ServerTime = world.serverTime() + 5,
				})
				near(partsNamed(world, "Projectile")[2].CFrame.Position, 7, 5, 0)
				world.step(1, 0.1)
				near(partsNamed(world, "Projectile")[2].CFrame.Position, 7, 5, 0) -- 아직 음수 경과
			end
		)

		t.test(
			"사거리를 다 날면 끝 위치에 머문다(Ended 가 오기 전까지 더 나아가지 않는다)",
			function()
				local world = newWorld()
				local payload = world.sendProjectileSpawned({
					Id = 1,
					Origin = Vector3.new(0, 500, 0),
					Direction = Vector3.new(0, 0, -1),
					Gravity = 0,
				})
				local spec = specOf(payload)
				local flight = Projectile.flightTime(spec)
				expect(flight).toBeLessThan(TANK_PROJECTILE.Lifetime)
				world.step(flight + 1, 0.1)
				local part = partsNamed(world, "Projectile")[1]
				near(part.CFrame.Position, 0, 500, -TANK_PROJECTILE.MaxRange, 1e-6)
				world.step(0.5, 0.1)
				near(part.CFrame.Position, 0, 500, -TANK_PROJECTILE.MaxRange, 1e-6)
			end
		)
	end)

	t.describe("Projectile.Ended: 삭제와 폭발 구", function()
		t.test(
			"Id 가 같은 투사체를 지우고 서버 위치·반경으로 폭발 구를 낸다(시작 크기 = 반경 × 시작 배율)",
			function()
				local world = newWorld()
				world.sendProjectileSpawned({ Id = 4, Origin = Vector3.new(0, 5, 0) })
				world.step(0.3, 0.1)
				local part = partsNamed(world, "Projectile")[1]
				world.sendProjectileEnded({ Id = 4, Position = Vector3.new(1, 2, 3), Radius = 16 })
				expect(part.Parent).toBeNil() -- 풀에 되돌아갔다(눈에 보이는 곳에서 사라짐)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(0)
				local balls = partsNamed(world, "Explosion")
				expect(#balls).toBe(1)
				near(balls[1].CFrame.Position, 1, 2, 3)
				local diameter = 2 * 16 * CLIENT.ExplosionStartScale
				near(balls[1].Size, diameter, diameter, diameter, 1e-9)
				expect(balls[1].Transparency).toBeNear(CLIENT.ExplosionTransparency, 1e-9)
				expect(balls[1].CanQuery).toBe(false)
				expect(world.controllers.ProjectileController.getFx():LiveExplosions()).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"폭발 구는 ExplosionLifetime 동안 반경까지 커지며 투명해지고 그 뒤 사라진다",
			function()
				local world = newWorld()
				world.sendProjectileEnded({ Id = 1, Position = Vector3.new(0, 0, 0), Radius = 10 })
				local ball = partsNamed(world, "Explosion")[1]
				local fx = world.controllers.ProjectileController.getFx()
				world.stepFrames(1, CLIENT.ExplosionLifetime / 2)
				local scale, transparency = Projectile.explosionVisual({
					Lifetime = CLIENT.ExplosionLifetime,
					StartScale = CLIENT.ExplosionStartScale,
					Transparency = CLIENT.ExplosionTransparency,
				}, CLIENT.ExplosionLifetime / 2)
				near(ball.Size, 20 * scale, 20 * scale, 20 * scale, 1e-6)
				expect(ball.Transparency).toBeNear(transparency, 1e-9)
				expect(fx:LiveExplosions()).toBe(1)
				world.stepFrames(1, CLIENT.ExplosionLifetime / 2 + 0.01)
				expect(fx:LiveExplosions()).toBe(0)
				expect(world.isDestroyed(ball)).toBe(true)
			end
		)

		t.test("짝이 없는 Ended(스트리밍·늦은 도착)도 폭발은 낸다", function()
			local world = newWorld()
			world.sendProjectileEnded({ Id = 77, Position = Vector3.new(5, 0, 0), Radius = 8 })
			expect(#partsNamed(world, "Explosion")).toBe(1)
			expect(world.controllers.ProjectileController.getLiveCount()).toBe(0)
			noProblems(world)
		end)

		t.test("다른 투사체는 건드리지 않는다(Id 가 다르면 그대로 난다)", function()
			local world = newWorld()
			world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
			world.sendProjectileSpawned({ Id = 2, Origin = Vector3.new(0, 5, 0) })
			world.sendProjectileEnded({ Id = 1, Position = Vector3.new(0, 0, 0), Radius = 5 })
			expect(world.controllers.ProjectileController.getLiveCount()).toBe(1)
		end)
	end)

	t.describe("발사자 로컬 투사체: spawnLocal 과 FireSeq 짝", function()
		local function localInfo(seq, weaponId)
			local p = VehicleWeapons[weaponId or TANK].Projectile
			return {
				Seq = seq,
				WeaponId = weaponId or TANK,
				Origin = Vector3.new(0, 5, 0),
				Velocity = Vector3.new(0, 0, -p.Speed),
				Gravity = p.Gravity,
				Lifetime = p.Lifetime,
			}
		end

		t.test(
			"spawnLocal 은 곧바로 파트를 보이고, 발사 시각부터 같은 해석식으로 난다",
			function()
				local world = newWorld()
				local controller = world.controllers.ProjectileController
				expect(controller.spawnLocal(localInfo(1))).toBe(true)
				expect(controller.getLiveCount()).toBe(1)
				world.step(0.5, 0.05)
				local spec = specOf({
					Origin = Vector3.new(0, 5, 0),
					Velocity = Vector3.new(0, 0, -TANK_PROJECTILE.Speed),
					Gravity = TANK_PROJECTILE.Gravity,
					Lifetime = TANK_PROJECTILE.Lifetime,
				})
				local expected = Projectile.positionAt(spec, 0.5)
				near(partsNamed(world, "Projectile")[1].CFrame.Position, expected.x, expected.y, expected.z, 1e-6)
			end
		)

		t.test(
			"Ended 의 FireSeq 가 같고 무기도 같으면 그 로컬 투사체를 지우고 폭발을 낸다",
			function()
				local world = newWorld()
				local controller = world.controllers.ProjectileController
				controller.spawnLocal(localInfo(3))
				local part = partsNamed(world, "Projectile")[1]
				world.sendProjectileEnded({ Id = 90, Position = Vector3.new(0, 0, -50), Radius = 16, FireSeq = 3 })
				expect(part.Parent).toBeNil() -- 풀에 되돌아갔다(눈에 보이는 곳에서 사라짐)
				expect(controller.getLiveCount()).toBe(0)
				expect(#partsNamed(world, "Explosion")).toBe(1)
			end
		)

		t.test(
			"FireSeq 가 다르거나(남의 번호) 무기가 다르면 내 로컬 투사체는 그대로다",
			function()
				local world = newWorld()
				local controller = world.controllers.ProjectileController
				controller.spawnLocal(localInfo(3))
				world.sendProjectileEnded({ Id = 90, Position = Vector3.new(0, 0, 0), Radius = 5, FireSeq = 4 })
				world.sendProjectileEnded({
					Id = 91,
					WeaponId = MISSILE,
					Position = Vector3.new(0, 0, 0),
					Radius = 5,
					FireSeq = 3,
				})
				expect(controller.getLiveCount()).toBe(1)
				expect(#partsNamed(world, "Explosion")).toBe(2) -- 폭발 표시는 둘 다 난다
			end
		)

		t.test(
			"같은 Seq 를 다시 쓰면 앞의 것을 지우고 바꾼다. 비정상 정보는 표시하지 않는다",
			function()
				local world = newWorld()
				local controller = world.controllers.ProjectileController
				controller.spawnLocal(localInfo(1))
				local first = partsNamed(world, "Projectile")[1]
				controller.spawnLocal(localInfo(1))
				expect(partsNamed(world, "Projectile")[1]).toBe(first) -- 같은 Seq 를 다시 쓰면 앞의 것이 풀에 돌아갔다가 다시 나온다
				expect(controller.getLiveCount()).toBe(1)
				local bad = localInfo(2)
				bad.Velocity = Vector3.new(0, 0, 0 / 0)
				expect(controller.spawnLocal(bad)).toBe(false)
				bad = localInfo(0)
				expect(controller.spawnLocal(bad)).toBe(false) -- 발사 번호는 1 부터
				expect(controller.getLiveCount()).toBe(1)
			end
		)
	end)

	t.describe("비정상 페이로드는 버린다(오류 없이)", function()
		local function good(world)
			return world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
		end

		local BAD_SPAWNED = {
			{
				"표가 아니다",
				function()
					return "x"
				end,
			},
			{
				"Id 없음",
				function(p)
					p.Id = nil
				end,
			},
			{
				"Id 가 정수가 아니다",
				function(p)
					p.Id = 1.5
				end,
			},
			{
				"WeaponId 가 문자열이 아니다",
				function(p)
					p.WeaponId = 5
				end,
			},
			{
				"WeaponId 가 비었다",
				function(p)
					p.WeaponId = ""
				end,
			},
			{
				"Origin 이 NaN",
				function(p)
					p.Origin = Vector3.new(0 / 0, 0, 0)
				end,
			},
			{
				"Origin 이 Vector3 가 아니다",
				function(p)
					p.Origin = { 0, 0, 0 }
				end,
			},
			{
				"Velocity 가 0",
				function(p)
					p.Velocity = Vector3.new(0, 0, 0)
				end,
			},
			{
				"속도가 MaxSpeed 를 넘는다",
				function(p)
					p.Velocity = Vector3.new(0, 0, -(ProjectileConfig.Limits.MaxSpeed + 1))
				end,
			},
			{
				"Gravity 가 음수",
				function(p)
					p.Gravity = -1
				end,
			},
			{
				"Gravity 가 MaxGravity 초과",
				function(p)
					p.Gravity = ProjectileConfig.Limits.MaxGravity + 1
				end,
			},
			{
				"Lifetime 이 0",
				function(p)
					p.Lifetime = 0
				end,
			},
			{
				"Lifetime 이 MaxLifetime 초과",
				function(p)
					p.Lifetime = ProjectileConfig.Limits.MaxLifetime + 1
				end,
			},
			{
				"ServerTime 이 NaN",
				function(p)
					p.ServerTime = 0 / 0
				end,
			},
			{
				"좌표가 MaxCoordinate 초과",
				function(p)
					p.Origin = Vector3.new(ProjectileConfig.Limits.MaxCoordinate + 1, 0, 0)
				end,
			},
		}
		for _, case in BAD_SPAWNED do
			t.test("Spawned: " .. case[1], function()
				local world = newWorld()
				local payload = good(world)
				local count = world.controllers.ProjectileController.getLiveCount()
				local mutated = table.clone(payload)
				mutated.Id = 2
				local replaced = case[2](mutated)
				world.fire("Projectile.Spawned", replaced or mutated)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(count)
				expect(world.errors[1]).toBeNil()
			end)
		end

		local BAD_ENDED = {
			{
				"Id 없음",
				function(p)
					p.Id = nil
				end,
			},
			{
				"Position 이 NaN",
				function(p)
					p.Position = Vector3.new(0, 0 / 0, 0)
				end,
			},
			{
				"Radius 가 0",
				function(p)
					p.Radius = 0
				end,
			},
			{
				"Radius 가 MaxExplosionRadius 초과",
				function(p)
					p.Radius = ProjectileConfig.Limits.MaxExplosionRadius + 1
				end,
			},
			{
				"Radius 가 문자열",
				function(p)
					p.Radius = "16"
				end,
			},
			{
				"WeaponId 가 숫자",
				function(p)
					p.WeaponId = 1
				end,
			},
			{
				"FireSeq 가 문자열",
				function(p)
					p.FireSeq = "1"
				end,
			},
		}
		for _, case in BAD_ENDED do
			t.test("Ended: " .. case[1], function()
				local world = newWorld()
				good(world)
				local mutated = { Id = 1, WeaponId = TANK, Position = Vector3.new(0, 0, 0), Radius = 5 }
				case[2](mutated)
				world.fire("Projectile.Ended", mutated)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(1) -- 지우지 않았다
				expect(#partsNamed(world, "Explosion")).toBe(0) -- 폭발도 없다
				expect(world.errors[1]).toBeNil()
			end)
		end

		t.test("버린 것은 경고 로그로 남는다(오류 로그는 아니다)", function()
			local world = newWorld()
			world.fire("Projectile.Spawned", { Id = "x" })
			expect(world.logCount("Warn", "Projectile.Spawned")).toBe(1)
			expect(world.logCount("Error", "")).toBe(0)
		end)
	end)

	t.describe("실제 게임의 확장 무기 ID(D-387): 회색 상자가 하나도 나오지 않는다", function()
		-- Studio 증상: 게임의 무기 ID 는 장비별로 확장되는데(VWpn_TankCannon_T1_Tank_1) 기본 ID 표만 보던 탄 모양 코드가 모든 탄을 회색 상자(VisualSize)로 되돌렸다.
		-- 시험 세계의 Config.VehicleWeapons 는 기본 ID 만 가진다. 게임처럼 확장 ID 를 (기본 무기 복사본으로) 더해 준다.
		local function extendedWorld()
			return newWorld(function(config)
				for _, case in
					{
						{ "VWpn_TankCannon_T1_Tank_1", "VWpn_TankCannon_T1" },
						{ "VWpn_Artillery_T1_Artillery_1", "VWpn_Artillery_T1" },
						{ "VWpn_Missile_T1_Launcher_1", "VWpn_Missile_T1" },
						{ "VWpn_MachineGun_T1_Apc_1", "VWpn_MachineGun_T1" },
						{ "VWpn_RocketPod_T1_Helicopter_1", "VWpn_RocketPod_T1" },
						{ "VWpn_AutoCannon_T1_Fighter_1", "VWpn_AutoCannon_T1" },
					}
				do
					config.VehicleWeapons[case[1]] = config.VehicleWeapons[case[2]]
				end
			end)
		end

		local EXTENDED = {
			{ "VWpn_TankCannon_T1_Tank_1", "Shell" },
			{ "VWpn_Artillery_T1_Artillery_1", "Shell" },
			{ "VWpn_Missile_T1_Launcher_1", "GuidedMissile" },
			{ "VWpn_MachineGun_T1_Apc_1", "Tracer_Rifle" },
			{ "VWpn_RocketPod_T1_Helicopter_1", "Rocket" },
			{ "VWpn_AutoCannon_T1_Fighter_1", "Tracer_Cannon" },
		}

		t.test("확장 ID 로 Spawned 를 받아도 탄 종류 모양이 나오고 회색 상자는 없다", function()
			for index, case in EXTENDED do
				local world = extendedWorld()
				world.sendProjectileSpawned({ Id = index, WeaponId = case[1], Origin = Vector3.new(0, 5, 0) })
				local root = partsNamed(world, "Projectile")[1]
				expect(root).never.toBeNil()
				expect(root.Transparency).toBe(1) -- 뿌리는 눈에 안 보인다
				expect(#root:GetChildren() >= 1).toBe(true) -- 종류별 파트가 붙어 있다(예전 회색 상자는 자식이 없었다)
				local visible = 0
				for _, child in root:GetChildren() do
					if child:IsA("BasePart") then
						visible += 1
					end
				end
				expect(visible >= 1).toBe(true)
				local first = root:GetChildren()[1]
				if case[2] == "Shell" or case[2] == "GuidedMissile" or case[2] == "Rocket" then
					expect(root:FindFirstChild("Body")).never.toBeNil()
					expect(root:FindFirstChild("Nose1")).never.toBeNil()
				else
					expect(root:FindFirstChild("Tracer")).never.toBeNil()
				end
				expect(first).never.toBeNil()
			end
		end)

		t.test("확장 ID 미사일·로켓은 연기 장치를 단다", function()
			local world = extendedWorld()
			world.sendProjectileSpawned({
				Id = 1,
				WeaponId = "VWpn_Missile_T1_Launcher_1",
				Origin = Vector3.new(0, 5, 0),
			})
			world.sendProjectileSpawned({
				Id = 2,
				WeaponId = "VWpn_RocketPod_T1_Helicopter_1",
				Origin = Vector3.new(0, 5, 0),
			})
			for _, root in partsNamed(world, "Projectile") do
				expect(root:FindFirstChild("Smoke")).never.toBeNil()
			end
		end)

		t.test(
			"서버는 보이는 투사체 Instance 를 만들지 않는다(Fx 폴더의 클라이언트 표시만 보인다)",
			function()
				local world = extendedWorld()
				world.sendProjectileSpawned({
					Id = 1,
					WeaponId = "VWpn_TankCannon_T1_Tank_1",
					Origin = Vector3.new(0, 5, 0),
				})
				local outside = 0
				for _, child in world.workspace:GetChildren() do
					if child.Name == "Projectile" or child.Name == "Shell" then
						outside += 1
					end
				end
				expect(outside).toBe(0) -- 탄 파트는 Workspace/ProjectileFx 폴더 안에만 있다
			end
		)
	end)

	t.describe("탄 모양 풀(D-382): 발사마다 Instance 를 새로 만들지 않는다", function()
		t.test("Ended 로 거둔 탄 모양이 다음 Spawned 에 그대로 다시 나온다(같은 무기)", function()
			local world = newWorld()
			local fx = world.controllers.ProjectileController.getFx()
			world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
			local first = partsNamed(world, "Projectile")[1]
			local childCount = #first:GetChildren()
			world.sendProjectileEnded({ Id = 1, Position = Vector3.new(0, 5, 0), Radius = 5 })
			expect(#partsNamed(world, "Projectile")).toBe(0)
			expect(fx:Pooled()).toBe(1)
			world.sendProjectileSpawned({ Id = 2, Origin = Vector3.new(3, 5, 0) })
			expect(partsNamed(world, "Projectile")[1]).toBe(first)
			expect(#first:GetChildren()).toBe(childCount) -- 파트 수 그대로(새로 붙이지 않음)
			expect(fx:Pooled()).toBe(0)
			noProblems(world)
		end)

		t.test(
			"다른 무기의 풀과 섞이지 않는다(전차포 탄 모양에 미사일이 나오지 않는다)",
			function()
				local world = newWorld()
				world.sendProjectileSpawned({ Id = 1, WeaponId = TANK, Origin = Vector3.new(0, 5, 0) })
				world.sendProjectileEnded({ Id = 1, Position = Vector3.new(0, 5, 0), Radius = 5 })
				world.sendProjectileSpawned({ Id = 2, WeaponId = MISSILE, Origin = Vector3.new(0, 5, 0) })
				local missile = partsNamed(world, "Projectile")[1]
				expect(missile:FindFirstChild("Flame")).never.toBeNil()
				noProblems(world)
			end
		)

		t.test("보관함은 Look.PoolMax 까지만 쌓고 넘는 것은 지운다", function()
			local world = newWorld(function(config)
				config.Projectile.Look.PoolMax = 2
			end)
			local fx = world.controllers.ProjectileController.getFx()
			for id = 1, 4 do
				world.sendProjectileSpawned({ Id = id, Origin = Vector3.new(id, 5, 0) })
			end
			for id = 1, 4 do
				world.sendProjectileEnded({ Id = id, Position = Vector3.new(id, 5, 0), Radius = 5 })
			end
			expect(fx:Pooled()).toBe(2)
			expect(fx:LiveProjectiles()).toBe(0)
			noProblems(world)
		end)

		t.test("Fx 를 정리하면 보관함의 탄 모양도 함께 정리된다", function()
			local world = newWorld()
			local fx = world.controllers.ProjectileController.getFx()
			world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
			world.sendProjectileEnded({ Id = 1, Position = Vector3.new(0, 5, 0), Radius = 5 })
			local pooled = fx:Pooled()
			expect(pooled).toBe(1)
			fx:Destroy()
			expect(fx:Pooled()).toBe(0)
		end)
	end)

	t.describe("연기 궤적(D-383): 미사일·로켓만, 상한·거리·품질 단계", function()
		local ROCKET = "VWpn_RocketPod_T1"
		local SMOKE = ProjectileConfig.Smoke

		local function trailOf(part)
			return part:FindFirstChild("Smoke")
		end

		local function emitterOf(part)
			return part:FindFirstChild("SmokePuff", true)
		end

		t.test(
			"미사일·로켓은 연기 장치를 달고, 첫 Move 뒤에 켜진다(순간 이동 줄을 지운다). 포탄·총탄은 없다",
			function()
				local world = newWorld()
				world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(0, 5, 0) })
				world.sendProjectileSpawned({ Id = 2, WeaponId = ROCKET, Origin = Vector3.new(0, 5, 0) })
				world.sendProjectileSpawned({ Id = 3, WeaponId = TANK, Origin = Vector3.new(0, 5, 0) })
				local parts = partsNamed(world, "Projectile")
				local missile, rocket, shell = parts[1], parts[2], parts[3]
				expect(trailOf(missile)).never.toBeNil()
				expect(trailOf(rocket)).never.toBeNil()
				expect(trailOf(shell)).toBeNil()
				expect(emitterOf(shell)).toBeNil()
				expect(trailOf(missile).Enabled).toBe(true)
				expect(world.clearCount(trailOf(missile))).toBe(1)
				expect(emitterOf(missile).Enabled).toBe(true)
				-- 로켓 연기는 미사일보다 짧다(2~3초 vs 더 짧게)
				expect(trailOf(missile).Lifetime).toBe(ProjectileConfig.Look.Ammo.GuidedMissile.Smoke.Seconds)
				expect(trailOf(rocket).Lifetime < trailOf(missile).Lifetime).toBe(true)
				expect(trailOf(missile).Lifetime >= 2 and trailOf(missile).Lifetime <= 3).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"Ended 뒤에도 연기 흔적은 Seconds 동안 남았다가 풀로 돌아간다(새 연기는 멈춤)",
			function()
				local world = newWorld()
				local fx = world.controllers.ProjectileController.getFx()
				world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(0, 5, 0) })
				local missile = partsNamed(world, "Projectile")[1]
				world.sendProjectileEnded({ Id = 1, WeaponId = MISSILE, Position = Vector3.new(0, 5, 0), Radius = 5 })
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(0)
				expect(fx:LingeringSmoke()).toBe(1)
				expect(missile.Parent).never.toBeNil() -- 제자리에 남아 흔적이 사라지길 기다린다
				expect(trailOf(missile).Enabled).toBe(false)
				expect(emitterOf(missile).Enabled).toBe(false)
				world.step(ProjectileConfig.Look.Ammo.GuidedMissile.Smoke.Seconds - 0.5, 0.1)
				expect(fx:LingeringSmoke()).toBe(1)
				world.step(1, 0.1)
				expect(fx:LingeringSmoke()).toBe(0)
				expect(missile.Parent).toBeNil()
				expect(fx:Pooled()).toBe(1)
				noProblems(world)
			end
		)

		t.test("같은 풀의 탄을 다시 쓰면 연기도 새로 시작한다(Trail:Clear)", function()
			local world = newWorld()
			world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(0, 5, 0) })
			local first = partsNamed(world, "Projectile")[1]
			world.sendProjectileEnded({ Id = 1, WeaponId = MISSILE, Position = Vector3.new(0, 5, 0), Radius = 5 })
			world.step(4, 0.1)
			world.sendProjectileSpawned({ Id = 2, WeaponId = MISSILE, Origin = Vector3.new(50, 5, 0) })
			expect(partsNamed(world, "Projectile")[1]).toBe(first)
			expect(trailOf(first).Enabled).toBe(true)
			expect(world.clearCount(trailOf(first))).toBe(2)
		end)

		t.test(
			"동시 연기 상한(MaxActive): 미사일 40발을 동시에 쏴도 연기는 상한까지만, 나머지는 연기 없이 난다",
			function()
				local world = newWorld(function(config)
					config.Projectile.Client.MaxLiveProjectiles = 64
					config.Projectile.Smoke.MaxActive = 10
				end)
				local fx = world.controllers.ProjectileController.getFx()
				for id = 1, 40 do
					world.sendProjectileSpawned({ Id = id, WeaponId = MISSILE, Origin = Vector3.new(id, 5, 0) })
				end
				local enabled = 0
				for _, part in partsNamed(world, "Projectile") do
					if trailOf(part).Enabled then
						enabled += 1
					end
				end
				expect(enabled).toBe(10)
				expect(fx:SmokeEmitting()).toBe(10)
				noProblems(world)
			end
		)

		t.test("상한이 찼을 때 새 연기가 오면 가장 오래된 흔적부터 정리한다", function()
			local world = newWorld(function(config)
				config.Projectile.Smoke.MaxActive = 2
			end)
			local fx = world.controllers.ProjectileController.getFx()
			world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(1, 5, 0) })
			world.sendProjectileSpawned({ Id = 2, WeaponId = MISSILE, Origin = Vector3.new(2, 5, 0) })
			world.sendProjectileEnded({ Id = 1, WeaponId = MISSILE, Position = Vector3.new(1, 5, 0), Radius = 5 })
			expect(fx:LingeringSmoke()).toBe(1)
			world.sendProjectileSpawned({ Id = 3, WeaponId = MISSILE, Origin = Vector3.new(3, 5, 0) })
			expect(fx:LingeringSmoke()).toBe(0) -- 1번 흔적이 정리되고 3번이 연기를 낸다
			expect(fx:SmokeEmitting()).toBe(2)
		end)

		t.test("거리별 생략: 카메라에서 LodDistance 보다 멀면 연기를 끈다", function()
			local world = newWorld(function(config)
				config.Projectile.Smoke.LodDistance = 0.001
			end)
			world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(0, 500, 0) })
			local missile = partsNamed(world, "Projectile")[1]
			expect(trailOf(missile).Enabled).toBe(false)
			expect(emitterOf(missile).Enabled).toBe(false)
			noProblems(world)
		end)

		t.test(
			"품질 단계: EffectCapScale 이 ParticleMinScale 미만이면 입자는 끄고 Trail 만 켠다",
			function()
				local world = newWorld(function(config)
					config.Projectile.Smoke.ParticleMinScale = 1.5 -- 기본 품질(1.0)도 "낮은 품질"로 취급
				end)
				world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(0, 5, 0) })
				local missile = partsNamed(world, "Projectile")[1]
				expect(trailOf(missile).Enabled).toBe(true)
				expect(emitterOf(missile).Enabled).toBe(false)
			end
		)

		t.test("Enabled = false 면 연기 장치를 켜지 않는다", function()
			local world = newWorld(function(config)
				config.Projectile.Smoke.Enabled = false
			end)
			world.sendProjectileSpawned({ Id = 1, WeaponId = MISSILE, Origin = Vector3.new(0, 5, 0) })
			expect(trailOf(partsNamed(world, "Projectile")[1]).Enabled).toBe(false)
		end)

		t.test("연기 설정 기본값이 사양 범위다(상한 > 0, 연기 시간 2~3초 미사일)", function()
			expect(SMOKE.MaxActive > 0).toBe(true)
			expect(SMOKE.LodDistance > 0).toBe(true)
		end)
	end)

	t.describe("상한과 수명", function()
		t.test(
			"동시 투사체는 MaxLiveProjectiles 까지이고 넘으면 가장 오래된 것부터 지운다",
			function()
				local world = newWorld(function(config)
					config.Projectile.Client.MaxLiveProjectiles = 3
				end)
				for id = 1, 5 do
					world.sendProjectileSpawned({ Id = id, Origin = Vector3.new(id, 5, 0) })
				end
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(3)
				expect(#partsNamed(world, "Projectile")).toBe(3)
				-- 남은 것은 최근 셋(Id 3·4·5): 가장 오래된 Id 3 을 Ended 로 지우면 둘이 남는다
				world.sendProjectileEnded({ Id = 3, Position = Vector3.new(0, 0, 0), Radius = 5 })
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(2)
			end
		)

		t.test("동시 폭발 표시는 MaxLiveExplosions 까지(가장 오래된 폭발부터 거둔다)", function()
			local world = newWorld(function(config)
				config.Projectile.Client.MaxLiveExplosions = 2
			end)
			for id = 1, 4 do
				world.sendProjectileEnded({ Id = id, Position = Vector3.new(id * 10, 0, 0), Radius = 5 })
			end
			local balls = partsNamed(world, "Explosion")
			expect(#balls).toBe(2)
			expect(world.controllers.ProjectileController.getFx():LiveExplosions()).toBe(2)
			near(balls[1].CFrame.Position, 30, 0, 0) -- 최근 둘(3·4)만 남는다
			near(balls[2].CFrame.Position, 40, 0, 0)
		end)

		t.test(
			"Ended 를 못 받아도 Lifetime + EndGraceSeconds 가 지나면 지운다(그 전에는 남는다)",
			function()
				local world = newWorld()
				world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 500, 0), Gravity = 0 })
				local limit = TANK_PROJECTILE.Lifetime + CLIENT.EndGraceSeconds
				world.step(limit - 0.2, 0.1)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(1)
				world.step(0.4, 0.1)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(0)
				expect(#partsNamed(world, "Projectile")).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test("같은 Id 가 다시 오면(재전송) 앞의 것을 지우고 하나만 남긴다", function()
			local world = newWorld()
			world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
			world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(9, 5, 0) })
			expect(world.controllers.ProjectileController.getLiveCount()).toBe(1)
			expect(#partsNamed(world, "Projectile")).toBe(1)
			near(partsNamed(world, "Projectile")[1].CFrame.Position, 9, 5, 0)
		end)
	end)

	t.describe("Heartbeat 연결과 정리", function()
		t.test("투사체·폭발이 있는 동안에만 Heartbeat 하나, 없으면 0", function()
			local world = newWorld()
			expect(world.heartbeatCount()).toBe(0)
			world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
			world.sendProjectileSpawned({ Id = 2, Origin = Vector3.new(0, 5, 0) })
			expect(world.heartbeatCount()).toBe(1)
			world.sendProjectileEnded({ Id = 1, Position = Vector3.new(0, 0, 0), Radius = 5 })
			world.sendProjectileEnded({ Id = 2, Position = Vector3.new(0, 0, 0), Radius = 5 })
			expect(world.heartbeatCount()).toBe(1) -- 폭발 구가 아직 자란다
			world.step(CLIENT.ExplosionLifetime + 0.2, 0.1)
			expect(world.heartbeatCount()).toBe(0)
			world.sendProjectileEnded({ Id = 3, Position = Vector3.new(0, 0, 0), Radius = 5 }) -- 폭발만 와도 켜진다
			expect(world.heartbeatCount()).toBe(1)
		end)

		t.test("포구 섬광은 FlashLifetime 뒤에 사라지고 Heartbeat 는 필요 없다", function()
			local world = newWorld()
			local fx = world.controllers.ProjectileController.getFx()
			fx:Flash(Vector3.new(1, 2, 3))
			expect(#partsNamed(world, "Flash")).toBe(1)
			expect(world.heartbeatCount()).toBe(0)
			local flash = partsNamed(world, "Flash")[1]
			near(flash.Size, CLIENT.FlashSize, CLIENT.FlashSize, CLIENT.FlashSize)
			world.step(CLIENT.FlashLifetime + 0.1, 0.01)
			expect(#partsNamed(world, "Flash")).toBe(0)
			expect(world.isDestroyed(flash)).toBe(true)
			fx:Flash(Vector3.new(0 / 0, 0, 0)) -- 비정상 좌표는 무시
			expect(#partsNamed(world, "Flash")).toBe(0)
		end)

		t.test(
			"Fx 폴더는 Workspace 소유라서 PlayerGui(ResetOnSpawn)와 무관하게 캐릭터가 다시 태어나도 남는다",
			function()
				local world = newWorld()
				world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
				local folder = fxFolder(world)
				expect(folder.Parent).toBe(world.workspace)
				expect(world.playerGui:FindFirstChild(FOLDER)).toBeNil()
				world.addLocalHuman({})
				world.player.Character = nil
				world.addLocalHuman({})
				expect(fxFolder(world)).toBe(folder)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(1)
			end
		)

		t.test(
			"Init 을 다시 불러도 폴더·연결이 겹치지 않는다(낡은 표시는 정리된다)",
			function()
				local world = newWorld()
				world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
				local oldFolder = fxFolder(world)
				world.controllers.ProjectileController.Init(world.ctx)
				expect(world.heartbeatCount()).toBe(0)
				expect(world.isDestroyed(oldFolder)).toBe(true)
				local count = 0
				for _, child in world.workspace:GetChildren() do
					if child.Name == FOLDER then
						count += 1
					end
				end
				expect(count).toBe(1)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(0)
			end
		)

		t.test("Net 연결은 Start 에서만 한다(Init 만으로는 구독하지 않는다)", function()
			local world = ClientWorld.new({ controllers = { "ProjectileController" }, projectile = true })
			world.init()
			expect(world.clientEvents["Projectile.Spawned"]).toBeNil()
			world.start()
			expect(world.clientEvents["Projectile.Spawned"]).never.toBeNil()
			expect(world.clientEvents["Projectile.Ended"]).never.toBeNil()
		end)
	end)
end
