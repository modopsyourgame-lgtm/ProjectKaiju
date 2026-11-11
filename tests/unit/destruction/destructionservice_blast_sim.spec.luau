--!nonstrict
-- DestructionService 피해 입력 (다) 중화기 폭발 시뮬레이션 스펙(실제 DestructionService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §3.7(다)·§9.2, 결정 D-221·D-227.
-- 사양 문장: "중화기(전차/미사일/함포/항공 무장) 피격 시 조각이 떨어져 나간다. 소총은 파괴하지 못한다."
--   Heavy 폭발 반경 안 조각 제거(경계 포함)·반경 밖 무피해 · Explosion(방공 포탄)·Bullet 등 Heavy 가 아닌 종류는 무시 · 소총을 쏴도 건물이 막고 Exploded 도 없다(4단계 BulletBlocked) ·
--   MaxSitesPerBlast/MaxPiecesPerBlast · 군인(공격자 진영)이 쏴도 조각이 떨어진다(D-227) · 진짜 ProjectileService 로 쏜 포탄이 건물을 뚫는다 · 비정상 폭발 값 무시.
-- 건물: Low(24x24, 3층 × 12, 중심 (-300, -300), Yaw 90, 지면 y = 20) · 쌍둥이 Low1·Low2(x 488~512, z 488~512 / 528~552).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local DestructionWorld = require("../../support/DestructionWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local Cfg = t.load("shared/Config/Destruction")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")
	local PieceSelect = t.load("shared/Logic/PieceSelect")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"DestructionService",
	}
	local GROUND = 20
	local FLOOR = 12
	local CANNON = VehicleWeapons.VWpn_TankCannon_T1.Projectile
	local NO_SPREAD = function(section)
		for _, cfg in section do
			cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
		end
	end

	local function newWorld(destructionConfig, destruction)
		local config = { Weapons = NO_SPREAD }
		if destructionConfig ~= nil then
			config.Destruction = destructionConfig
		end
		local world = ServiceWorld.new({ services = SERVICES, destruction = destruction or true, config = config })
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		return world
	end

	local function twinWorld(destructionConfig)
		local list = {
			DestructionWorld.building({
				Id = "Low1",
				Kind = "CityLow",
				X = 500,
				Z = 500,
				Yaw = 0,
				W = 24,
				D = 24,
				Floors = 3,
				FloorHeight = FLOOR,
			}, 8),
			DestructionWorld.building({
				Id = "Low2",
				Kind = "CityLow",
				X = 500,
				Z = 540,
				Yaw = 0,
				W = 24,
				D = 24,
				Floors = 3,
				FloorHeight = FLOOR,
			}, 8),
		}
		return newWorld(destructionConfig, { buildings = list })
	end

	local function manifestOf(world, id)
		return BuildingManifest.generateBox(Cfg.Grid, BuildingManifest.specOfBuilding(world.buildingRecord(id)))
	end

	local function poseOf(world, id)
		local record = world.buildingRecord(id)
		return { X = record.Center.x, Y = GROUND, Z = record.Center.z, Yaw = record.Yaw }
	end

	local function absentCount(world, id)
		local manifest = manifestOf(world, id)
		local present, absent = world.representedPieces(id, manifest), 0
		for _, piece in manifest.Pieces do
			if present[piece.Name] == nil then
				absent += 1
			end
		end
		return absent
	end

	-- 폭발 반경 안(경계 포함)에 드는 조각 수(순수 규칙, 로컬 좌표). 다 서 있는 건물 기준
	local function expectedHits(world, id, position, radius)
		local manifest = manifestOf(world, id)
		local index = BuildingManifest.index(manifest)
		local localPoint =
			BuildingManifest.toLocal(poseOf(world, id), { x = position.X, y = position.Y, z = position.Z })
		return PieceSelect.byBlast(index, nil, localPoint, radius, 100000)
	end

	t.describe("Heavy 폭발: 반경 안 조각이 떨어지고(cause Blast) 반경 밖은 그대로다", function()
		t.test(
			"건물 한가운데 폭발: 순수 규칙(byBlast)이 고른 조각이 모두 사라지고 PiecesRemoved 가 한 번 난다",
			function()
				local world = newWorld()
				local id = world.buildingId("Low") -- Yaw 90
				local at = world.buildingCenter(id)
				local expected = expectedHits(world, id, at, 16)
				expect(#expected).toBeGreaterThan(5)
				world.explode({ Position = at, Radius = 16 })
				local manifest = manifestOf(world, id)
				local present = world.representedPieces(id, manifest)
				for _, hit in expected do
					expect(present[manifest.Pieces[hit.Index].Name]).toBeNil()
				end
				local signals = world.removedSignals()
				expect(#signals).toBe(1)
				expect(signals[1].SiteId).toBe(id)
				expect(signals[1].Removed).toBe(#expected)
				expect(signals[1].Cause).toBe("Blast")
				expect(world.D.getCounters().BlastEvents).toBe(1)
			end
		)

		t.test(
			"반경 안 경계는 포함이다: 동쪽 면에서 정확히 반경만큼 떨어진 폭발은 닿고 0.01 더 멀면 안 닿는다",
			function()
				local world = newWorld()
				local id = world.buildingId("Low")
				-- 동쪽(world +x) 면 x = -288. 같은 높이(2층 한가운데 y = 38)·z = -300 에서 면까지 10
				local reach = Vector3.new(-278, 38, -300)
				local touching = expectedHits(world, id, reach, 10)
				expect(#touching).toBeGreaterThan(0)
				expect(#expectedHits(world, id, reach, 9.99)).toBe(0)
				world.explode({ Position = reach, Radius = 9.99 })
				expect(world.siteInfo(id).State).toBe("Intact")
				world.explode({ Position = reach, Radius = 10 })
				expect(world.removedSignals()[1].Removed).toBe(#touching)
				expect(absentCount(world, id)).toBeGreaterThanOrEqual(#touching)
			end
		)

		t.test(
			"반경 밖(수평으로 멀거나 건물 위 높은 곳)에서 터지면 아무 조각도 안 떨어진다",
			function()
				local world = newWorld()
				local id = world.buildingId("Low")
				world.explode({ Position = Vector3.new(-300 + 60, 38, -300), Radius = 16 }) -- 서쪽으로 60
				world.explode({ Position = Vector3.new(-300, GROUND + 3 * FLOOR + 40, -300), Radius = 16 }) -- 꼭대기(56) 위 40
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(#world.removedSignals()).toBe(0)
				expect(world.D.getCounters().BlastEvents).toBe(2) -- 폭발은 셌다
			end
		)

		t.test(
			"진짜 ProjectileService 가 쏜 중화기 포탄이 터지면 건물이 뚫린다(Exploded 인자 순서 확인)",
			function()
				local world = newWorld()
				local id = world.buildingId("Low")
				local center = world.buildingCenter(id)
				local id1, code = world.Services.ProjectileService.spawn({
					AttackerFaction = "Military",
					WeaponId = "VWpn_TankCannon_T1",
					Kind = "Heavy",
					Origin = center + Vector3.new(0, 0, 0.02),
					Velocity = Vector3.new(0, 0, -1),
					Gravity = 0,
					Lifetime = 0.02,
					MaxRange = 900,
					Explosion = {
						Radius = CANNON.ExplosionRadius,
						FullRadius = CANNON.ExplosionFullRadius,
						EdgeRatio = CANNON.ExplosionEdgeRatio,
						Damage = CANNON.ExplosionDamage,
					},
				})
				expect(code).toBe("Ok")
				expect(id1).never.toBeNil()
				world.stepFrames(1, 0.05)
				expect(world.Services.ProjectileService.getCounters().Exploded).toBe(1)
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.removedSignals()[1].Cause).toBe("Blast")
				expect(absentCount(world, id)).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("소총(Bullet)·방공 포탄(Explosion)·그 밖의 종류는 조각을 떼지 못한다", function()
		t.test("Heavy 가 아닌 종류의 폭발 신호는 무시하고 종류별로 센다(BlastIgnored)", function()
			local world = newWorld()
			local id = world.buildingId("Low")
			local at = world.buildingCenter(id)
			for _, kind in { "Bullet", "Explosion", "Melee", "Environment", "Nothing" } do
				world.explode({ Position = at, Radius = 16, Kind = kind })
				expect(world.D.getCounters().BlastIgnored[kind]).toBe(1)
			end
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(world.pieceCount(id)).toBe(0)
			expect(world.D.getCounters().BlastEvents).toBe(0)
			expect(#world.removedSignals()).toBe(0)
			world.explode({ Position = at, Radius = 16 }) -- 중화기는 된다
			expect(world.siteInfo(id).State).toBe("Fractured")
		end)

		t.test(
			"소총을 건물에 쏘면 4단계가 BulletBlocked 로 막고 폭발 신호(Exploded)도 없다: 건물은 그대로",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid")
				local proxy = world.proxy(id)
				world.addTarget(proxy) -- 레이캐스트가 건물 프록시에 맞는다
				local blocked = {}
				world.Services.CombatService.BulletBlocked:Connect(function(_, hit, _, _, weaponId)
					table.insert(blocked, { hit = hit, weaponId = weaponId })
				end)
				local shooter = world.addPlayer("Shooter")
				world.spawnCharacter(shooter, "Military", { position = Vector3.new(-300, 26, 250) })
				world.advance(3)
				world.fireEvent(shooter, "Combat.Fire", 1, Vector3.new(0, 0, 1), world.serverTime, 1)
				expect(#blocked).toBe(1)
				expect(blocked[1].hit).toBe(proxy)
				expect(blocked[1].weaponId).toBe("Wpn_Rifle_T1")
				expect(world.Services.ProjectileService.getCounters().Exploded).toBe(0)
				expect(world.siteInfo(id).State).toBe("Intact")
				expect(world.pieceCount(id)).toBe(0)
				expect(world.D.getCounters().BlastEvents).toBe(0)
				expect(Cfg.Blast.Kinds.Bullet).toBe(false) -- 방어 장치: 표에서도 거짓
			end
		)
	end)

	t.describe("폭발 한 번이 건드리는 양에는 상한이 있다", function()
		t.test("MaxSitesPerBlast: 사이트 경계에 가까운 건물부터 상한까지만", function()
			for _, case in { { limit = 6, damaged = { "Low1", "Low2" } }, { limit = 1, damaged = { "Low1" } } } do
				local world = twinWorld(function(section)
					section.Blast.MaxSitesPerBlast = case.limit
				end)
				world.explode({ Position = Vector3.new(500, 38, 518), Radius = 16 }) -- Low1(6)·Low2(10) 모두 반경 안
				for _, id in { "Low1", "Low2" } do
					expect(world.siteInfo(id).State == "Fractured").toBe(table.find(case.damaged, id) ~= nil)
				end
			end
		end)

		t.test(
			"MaxPiecesPerBlast: 직접 떼는 조각 합계가 상한 이하이고 가까운 건물에 먼저 쓴다",
			function()
				local world = twinWorld(function(section)
					section.Blast.MaxPiecesPerBlast = 5
				end)
				world.explode({ Position = Vector3.new(500, 38, 518), Radius = 16 })
				local total = 0
				for _, record in world.removedSignals() do
					total += record.Removed
				end
				expect(total).toBe(5)
				expect(world.removedSignals()[1].SiteId).toBe("Low1") -- 가까운 건물이 먼저
				expect(world.siteInfo("Low2").State).toBe("Intact") -- 상한을 다 썼다
			end
		)
	end)

	t.describe("공격자 진영은 보지 않는다(D-227)", function()
		t.test(
			"군인이 쏴도(공격자·진영 지정) 건물 조각이 떨어지고 괴수가 쏴도 같다",
			function()
				local world = newWorld()
				local soldier = world.addPlayer("Soldier")
				expect(world.select(soldier, "Military")).toBe(true)
				local low, house = world.buildingId("Low"), world.buildingId("House")
				world.explode({ Position = world.buildingCenter(low), Radius = 16, Attacker = soldier })
				expect(world.siteInfo(low).State).toBe("Fractured")
				local monster =
					world.addMonster({ Position = Vector3.new(0, 50, 0), MonsterId = "Bio_Land_T1", Health = 60000 })
				world.explode({
					Position = world.buildingCenter(house),
					Radius = 16,
					Attacker = world.monsterPlayer(monster),
					AttackerFaction = "Monster",
				})
				expect(world.siteInfo(house).State).toBe("Fractured")
				world.explode({
					Position = world.buildingCenter(world.buildingId("Mid")),
					Radius = 16,
					AttackerFaction = "Civilian",
				})
				expect(world.siteInfo(world.buildingId("Mid")).State).toBe("Fractured")
			end
		)
	end)

	t.describe("비정상 폭발 값은 오류 없이 무시한다", function()
		t.test("비유한 위치·비유한 반경·음수 반경", function()
			local world = newWorld()
			local id = world.buildingId("Low")
			local at = world.buildingCenter(id)
			world.explode({ Position = at, Radius = 0 / 0 })
			world.explode({ Position = at, Radius = math.huge })
			world.explode({ Position = at, Radius = -5 })
			world.explode({ Position = Vector3.new(0 / 0, 30, 0), Radius = 16 })
			expect(world.D.getCounters().BlastIgnored.Invalid).toBe(4)
			expect(world.siteInfo(id).State).toBe("Intact")
			expect(#world.taskErrors).toBe(0)
		end)

		t.test("Exploded 의 종류·무기가 문자열이 아니어도 던지지 않는다", function()
			local world = newWorld()
			world.Services.ProjectileService.Exploded:Fire(nil, Vector3.new(0, 0, 0), 16, nil, nil, nil, nil)
			world.Services.ProjectileService.Exploded:Fire(nil, Vector3.new(0, 0, 0), 16, 5, {}, nil, nil)
			expect(#world.taskErrors).toBe(0)
			expect(world.D.getCounters().BlastEvents).toBe(0)
			expect(Names.DamageKind.Heavy).toBe("Heavy")
		end)
	end)
end
