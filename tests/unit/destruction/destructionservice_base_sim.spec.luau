--!nonstrict
-- DestructionService 기지 구조물 연동 시뮬레이션 스펙(실제 DestructionService·BaseService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §3.8·§9.2, 결정 D-224·D-227.
-- 사양 문장: "모든 건물과 기지 구조물은 조각 단위로 구성된다." / "기지 구조물 HP 합계가 50% 이하가 되면 반파 … 30분 뒤 기지 전체를 원상 재건한다." (HP 정본 = BaseService)
--   중화기 폭발 → BaseService.damageStructure 만 호출(조각을 직접 떼지 않음)·피해 = 무기 폭발 피해 × 거리 감쇠 · StructureDamaged → 남은 조각 부피 비율 ≈ HP 비율(여러 단계·충격에 가까운 조각 우선·HP 0 이면 전부) ·
--   MaxRemovePerEvent 에 걸리면 연출 틱마다 이어서(More) · 근접은 BaseService 경로 하나(이중 피해 없음) · BaseRebuilt 에서 그 기지 구조물 전부 복원(다른 기지 무영향·별도 타이머 없음) ·
--   RestorePlan 상한에 안 걸림 · 방공 포탑은 대상 아님 · Debug.Disabled.
-- 기지 A(Ground, 중심 (1000, 1000), Yaw 0): Hq 40x40x16(조각 38, 층 2 × 8) · Depot 44x36x12(조각 21) · …, 기지 B 활주로 1200x60x2(조각 315), 기지 C 부두 등. 가짜 지면 윗면 y = 20.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local Cfg = t.load("shared/Config/Destruction")
	local BaseCfg = t.load("shared/Config/Base")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")
	local PieceSelect = t.load("shared/Logic/PieceSelect")
	local Projectile = t.load("shared/Logic/Projectile")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"DestructionService",
	}
	local GROUND = 20
	local CANNON = VehicleWeapons.VWpn_TankCannon_T1.Projectile
	local HEAVY = { Kind = "Heavy" }

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, destruction = true, config = config })
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		world.Base = world.Services.BaseService
		return world
	end

	-- 가짜 계획의 구조물 레코드와 manifest·색인
	local function structureOf(world, id)
		for _, base in world.fakes.MapService.getPlan().Bases do
			for _, structure in base.Structures do
				if structure.Id == id then
					return structure
				end
			end
		end
		error("계획에 없는 구조물: " .. id)
	end

	local function indexOf(world, id)
		local structure = structureOf(world, id)
		local spec = BuildingManifest.specOfStructure(Cfg.Grid, structure)
		return BuildingManifest.index(BuildingManifest.generateBox(Cfg.Grid, spec))
	end

	local function poseOf(world, id)
		local structure = structureOf(world, id)
		return { X = structure.Center.x, Y = GROUND, Z = structure.Center.z, Yaw = structure.Yaw }
	end

	local function localOf(world, id, point)
		return BuildingManifest.toLocal(poseOf(world, id), { x = point.X, y = point.Y, z = point.Z })
	end

	-- 구조물 한 개의 (HP 비율, 남은 부피 비율)
	local function ratios(world, id)
		local hp, maxHp = world.structureHp(id)
		return hp / maxHp, world.siteInfo(id).StandingRatio
	end

	-- damageStructure 호출 기록(BaseService 의 호출·DestructionService 의 호출 모두 이 표를 거친다)
	local function spyDamage(world)
		local original = world.Base.damageStructure
		local calls = {}
		world.Base.damageStructure = function(id, amount, source)
			table.insert(calls, { id = id, amount = amount, source = source })
			return original(id, amount, source)
		end
		return calls
	end

	local function causes(world, siteId)
		local list = {}
		for _, record in world.removedSignals() do
			if record.SiteId == siteId then
				table.insert(list, record.Cause)
			end
		end
		return list
	end

	local function presentIndexSet(world, id)
		local index = indexOf(world, id)
		local present, set = world.representedPieces(id, index.Manifest), {}
		for i, piece in index.Manifest.Pieces do
			set[i] = present[piece.Name] == true
		end
		return index, set
	end

	-- 폭발 반경 안 구조물 피해(Projectile.explosionDamage): 거리 d
	local function cannonDamage(distance)
		return Projectile.explosionDamage({
			Radius = CANNON.ExplosionRadius,
			FullRadius = CANNON.ExplosionFullRadius,
			EdgeRatio = CANNON.ExplosionEdgeRatio,
		}, CANNON.ExplosionDamage, distance) * Cfg.Base.HeavyDamageMultiplier
	end

	t.describe(
		"중화기 폭발은 BaseService.damageStructure 만 부른다(조각을 직접 떼지 않는다)",
		function()
			-- Depot: 중심 (1110, 1070), 44x36x12, 동쪽 면 x = 1132. 면에서 10.5 떨어진 폭발(같은 높이)
			local DEPOT = "BaseA/Depot"
			local IMPACT = Vector3.new(1132 + 10.5, 26, 1070)

			t.test(
				"피해 = 무기 폭발 피해 × 거리 감쇠, 호출은 구조물당 한 번, 출처는 Heavy·공격자·무기 ID",
				function()
					local world = newWorld()
					local calls = spyDamage(world)
					local attacker = world.addPlayer("Gunner")
					world.explode({ Position = IMPACT, Radius = CANNON.ExplosionRadius, Attacker = attacker })
					expect(#calls).toBe(1)
					expect(calls[1].id).toBe(DEPOT)
					local expected = cannonDamage(10.5)
					expect(expected).toBeNear(1500, 1e-6) -- 2400 × (1 - 0.75 × 5.5 / 11)
					expect(calls[1].amount).toBeNear(expected, 1e-6)
					expect(calls[1].source.Kind).toBe("Heavy")
					expect(calls[1].source.Attacker).toBe(attacker)
					expect(calls[1].source.Detail).toBe("VWpn_TankCannon_T1")
					expect(world.structureHp(DEPOT)).toBeNear(1800 - expected, 1e-6)
					expect(world.D.getCounters().BlastEvents).toBe(1)
				end
			)

			t.test(
				"반경 밖 구조물은 호출하지 않고, 같은 폭발에 닿은 구조물은 각각 한 번씩 부른다",
				function()
					local world = newWorld()
					local calls = spyDamage(world)
					world.explode({ Position = Vector3.new(1132 + 17, 26, 1070), Radius = CANNON.ExplosionRadius }) -- 17 > 16
					expect(#calls).toBe(0)
					-- BaseA Hq(1000, 1000)와 Depot(1110, 1070)에 모두 닿는 큰 폭발
					world.explode({ Position = Vector3.new(1050, 26, 1040), Radius = 40 })
					local ids = {}
					for _, call in calls do
						ids[call.id] = (ids[call.id] or 0) + 1
					end
					expect(ids["BaseA/Hq"]).toBe(1)
					expect(ids[DEPOT]).toBe(1)
					for _, count in ids do
						expect(count).toBe(1)
					end
				end
			)

			t.test(
				"피해 감쇠는 폭발 반경을 따른다: Config.VehicleWeapons 에 없는 무기는 Base.Fallback* 로 계산한다",
				function()
					local world = newWorld()
					local calls = spyDamage(world)
					world.explode({ Position = IMPACT, Radius = 16, WeaponId = "VWpn_Unknown" })
					local fallback = Projectile.explosionDamage({
						Radius = 16,
						FullRadius = 16 * Cfg.Base.FallbackFullRadiusRatio,
						EdgeRatio = Cfg.Base.FallbackEdgeRatio,
					}, Cfg.Base.FallbackExplosionDamage, 10.5)
					expect(calls[1].amount).toBeNear(fallback, 1e-6)
					expect(calls[1].source.Detail).toBe("VWpn_Unknown")
				end
			)

			t.test("폭발 반경이 무기 전량 반경보다 작아도 설정 오류 없이 계산한다", function()
				local world = newWorld()
				local calls = spyDamage(world)
				world.explode({ Position = Vector3.new(1132 + 2, 26, 1070), Radius = 3 }) -- 반경 3 < FullRadius 5
				expect(#calls).toBe(1)
				expect(calls[1].amount).toBeNear(CANNON.ExplosionDamage, 1e-6) -- 거리 2 <= 반경 → 전량
				expect(#world.taskErrors).toBe(0)
			end)

			t.test(
				"충격에 가까운 조각부터 떨어진다: 맞은 쪽 면의 조각은 사라지고 반대쪽 면의 조각은 남는다",
				function()
					local world = newWorld()
					world.explode({ Position = IMPACT, Radius = CANNON.ExplosionRadius })
					local index, standing = presentIndexSet(world, DEPOT)
					local impact = localOf(world, DEPOT, IMPACT)
					local nearest, farthest = 1, 1
					for i = 1, index.Count do
						if
							PieceSelect.boxDistance(index, i, impact) < PieceSelect.boxDistance(index, nearest, impact)
						then
							nearest = i
						end
						if
							PieceSelect.boxDistance(index, i, impact)
							> PieceSelect.boxDistance(index, farthest, impact)
						then
							farthest = i
						end
					end
					expect(standing[nearest]).toBe(false)
					expect(standing[farthest]).toBe(true)
					expect(causes(world, DEPOT)).toEqual({ "BaseHp" })
				end
			)

			t.test("소총·환경 피해는 BaseService 입구에서 막혀 HP 도 조각도 그대로다", function()
				local world = newWorld()
				expect(world.Base.damageStructure("BaseA/Hq", 500, { Kind = "Bullet" })).toBe(0)
				expect(world.Base.damageStructure("BaseA/Hq", 500, { Kind = "Environment" })).toBe(0)
				expect(world.siteInfo("BaseA/Hq").State).toBe("Intact")
				expect(#world.removedSignals()).toBe(0)
			end)

			t.test(
				"군인이 자기 기지를 쏴도 조각이 떨어진다(D-227: 공격자 진영을 보지 않는다)",
				function()
					local world = newWorld()
					local soldier = world.addPlayer("Soldier")
					expect(world.select(soldier, "Military")).toBe(true)
					world.explode({ Position = IMPACT, Radius = 16, Attacker = soldier })
					expect(world.siteInfo(DEPOT).State).toBe("Fractured")
					expect(world.structureHp(DEPOT)).toBeLessThan(1800)
				end
			)
		end
	)

	t.describe("StructureDamaged: 남은 조각 부피 비율 ≈ HP 비율", function()
		local HQ = "BaseA/Hq" -- 조각 38 = 층마다 (둘레 18 × 256 + 코어 8192), 전체 부피 25600

		t.test(
			"여러 단계로 깎으면 남은 부피가 HP 비율에 가장 가깝게 줄고(높은 쪽 오차는 조각 하나의 절반 이내) 늘지 않는다",
			function()
				local world = newWorld()
				local index = indexOf(world, HQ)
				local halfBiggest = 8192 / 2 / index.TotalVolume -- 가장 큰 조각(코어)의 절반
				expect(index.TotalVolume).toBe(25600)
				local previous = 1
				for _, amount in { 1, 999, 1000, 1000, 800, 200 } do -- HP 4000 → 3999 → 3000 → 2000 → 1000 → 200 → 0
					world.Base.damageStructure(HQ, amount, HEAVY)
					local hpRatio, standing = ratios(world, HQ)
					expect(standing - hpRatio).toBeLessThanOrEqual(halfBiggest + 1e-9)
					expect(standing).toBeLessThanOrEqual(previous + 1e-9)
					previous = standing
				end
				local hpRatio, standing = ratios(world, HQ)
				expect(hpRatio).toBe(0)
				expect(standing).toBe(0) -- HP 0 이면 모든 조각이 사라진다
				expect(world.siteInfo(HQ).AliveCount).toBe(0)
				expect(world.pieceCount(HQ)).toBe(0)
			end
		)

		t.test("HP 가 거의 안 줄었으면(99.9%) 조각을 하나도 안 떼고 신호도 없다", function()
			local world = newWorld()
			world.Base.damageStructure(HQ, 1, HEAVY) -- 99.975%
			expect(world.siteInfo(HQ).State).toBe("Intact")
			expect(world.siteInfo(HQ).AliveCount).toBe(38)
			expect(#world.removedSignals()).toBe(0)
		end)

		t.test("충격이 없으면(HP 만 줄면) 위층 조각부터 떨어진다", function()
			local world = newWorld()
			world.Base.damageStructure(HQ, 600, HEAVY) -- 85%: 위층 둘레 몇 개
			local index, standing = presentIndexSet(world, HQ)
			local removed = 0
			for i = 1, index.Count do
				if not standing[i] then
					removed += 1
					expect(index.Floors[i]).toBe(1) -- 1(위)층 조각만
				end
			end
			expect(removed).toBeGreaterThan(0)
		end)

		t.test(
			"파트가 나타내는 조각 수 = 서 있는 조각 수이고, 신호의 cause 는 BaseHp 다",
			function()
				local world = newWorld()
				world.Base.damageStructure(HQ, 2000, HEAVY)
				expect(world.representedPieceCount(HQ, indexOf(world, HQ).Manifest)).toBe(world.siteInfo(HQ).AliveCount)
				for _, cause in causes(world, HQ) do
					expect(cause).toBe("BaseHp")
				end
				expect(world.siteInfo(HQ).State).toBe("Fractured")
				expect(world.siteInfo(HQ).RestoreAt).toBeNil() -- 복구 타이머가 없다
			end
		)

		t.test(
			"Debug.Destruction.Disabled 면 HP 는 BaseService 가 깎아도 조각은 건드리지 않는다",
			function()
				local world = newWorld({
					Debug = function(section)
						section.Destruction.Disabled = true
					end,
				})
				world.Base.damageStructure(HQ, 3000, HEAVY)
				expect(select(1, world.structureHp(HQ))).toBe(1000)
				expect(world.siteInfo(HQ).State).toBe("Intact")
				world.explode({ Position = world.structureCenter(HQ), Radius = 16 }) -- 폭발 입력도 무시(HP 도 그대로)
				expect(select(1, world.structureHp(HQ))).toBe(1000)
			end
		)
	end)

	t.describe("큰 구조물은 MaxRemovePerEvent 씩 연출 틱마다 이어서 뗀다(More)", function()
		local RUNWAY = "BaseB/Runway" -- 1200x60x2, 조각 315(1층)

		t.test(
			"HP 0: 첫 이벤트는 상한만큼, 이어서 틱마다 같은 비율로 계속해 결국 모두 사라진다",
			function()
				local world = newWorld()
				expect(world.siteInfo(RUNWAY).PieceCount).toBe(315)
				world.Base.damageStructure(RUNWAY, 3000, HEAVY)
				local first = world.removedSignals()[1]
				expect(first.Removed).toBe(Cfg.Base.MaxRemovePerEvent)
				expect(world.siteInfo(RUNWAY).AliveCount).toBeGreaterThan(0) -- 아직 남았다
				world.stepDestruction(1)
				expect(world.siteInfo(RUNWAY).AliveCount).toBe(0)
				local total = 0
				for _, record in world.removedSignals() do
					total += record.Removed + record.Collapsed
					expect(record.Cause).toBe("BaseHp")
				end
				expect(total).toBe(315)
				expect(world.pieceCount(RUNWAY)).toBe(0)
				expect(#world.removedSignals()).toBeGreaterThan(1)
			end
		)

		t.test(
			"이어 처리하는 도중 기지가 재건되면 낡은 목표는 버려지고 구조물이 복원된다",
			function()
				local world = newWorld()
				world.Base.damageStructure(RUNWAY, 3000, HEAVY)
				local removed = #world.removedSignals()
				world.Base.BaseRebuilt:Fire("BaseB")
				expect(world.siteInfo(RUNWAY).State).toBe("Intact")
				world.stepDestruction(1)
				expect(#world.removedSignals()).toBe(removed) -- 더 떼지 않는다
				expect(world.siteInfo(RUNWAY).AliveCount).toBe(315)
				expect(world.pieceCount(RUNWAY)).toBe(0)
			end
		)
	end)

	t.describe("근접은 BaseService 경로 하나뿐이다(이중 피해 없음)", function()
		t.test(
			"괴수 한 번 공격 = damageStructure 한 번(BaseService 가 호출)이고 HP 는 한 번만 깎인다",
			function()
				local world = newWorld()
				local calls = spyDamage(world)
				local monster = world.addMonster({
					Position = Vector3.new(1000, 40, 1045),
					MonsterId = "Bio_Land_T1",
					Health = 60000,
				})
				world.monsterAttack(
					monster,
					{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = 30 }
				)
				expect(#calls).toBe(1)
				expect(calls[1].source.Kind).toBe("Melee")
				local attack = t.load("shared/Config/Monster").Family.Bio.AttackDamage
				expect(select(1, world.structureHp("BaseA/Hq"))).toBe(4000 - attack * BaseCfg.Melee.DamageMultiplier)
				expect(causes(world, "BaseA/Hq")).toEqual({ "BaseHp" })
			end
		)

		t.test("근접 충격은 공격자(괴수) 위치다: 괴수 쪽 조각이 먼저 떨어진다", function()
			local world = newWorld()
			local hq = "BaseA/Hq"
			local spot = Vector3.new(1000, 40, 1045) -- Hq 남쪽
			local monster = world.addMonster({ Position = spot, MonsterId = "Bio_Land_T1", Health = 60000 })
			world.monsterAttack(
				monster,
				{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = 30 }
			)
			local index, standing = presentIndexSet(world, hq)
			local impact = localOf(world, hq, spot)
			local nearest = 1
			for i = 1, index.Count do
				if PieceSelect.boxDistance(index, i, impact) < PieceSelect.boxDistance(index, nearest, impact) then
					nearest = i
				end
			end
			expect(standing[nearest]).toBe(false)
		end)
	end)

	-- 높이 지형(D-377 2단계): 기지는 고지대 평탄지에 서므로 구조물 사이트(조각의 기준 지면)는 그 자리의 지면에서 시작한다.
	-- 가짜 지형: 기지 A(중심 (1000, 1000) ±400) = 지면 + 150, 나머지(기지 B·C)는 평지.
	t.describe(
		"고지대 기지: 구조물 사이트는 구조물이 선 자리의 지면에서 시작한다",
		function()
			local ELEVATION = 150
			local DEPOT = "BaseA/Depot" -- 중심 (1110, 1070), 44x36x12, 동쪽 면 x = 1132
			local function highlands(x, z)
				if math.abs(x - 1000) <= 400 and math.abs(z - 1000) <= 400 then
					return ELEVATION
				end
				return 0
			end
			local function newHighWorld()
				local world = ServiceWorld.new({
					services = SERVICES,
					destruction = { base = { relief = highlands } },
				})
				expect(world.init()).toBeNil()
				expect(world.start()).toBeNil()
				world.D = world.Services.DestructionService
				world.Base = world.Services.BaseService
				return world
			end

			t.test(
				"고지대 구조물은 같은 높이의 폭발에 평지와 똑같이 맞는다(피해 = 무기 폭발 피해 × 거리 감쇠)",
				function()
					local world = newHighWorld()
					local calls = spyDamage(world)
					local impact = Vector3.new(1132 + 10.5, GROUND + ELEVATION + 6, 1070)
					world.explode({ Position = impact, Radius = CANNON.ExplosionRadius })
					expect(#calls).toBe(1)
					expect(calls[1].id).toBe(DEPOT)
					expect(calls[1].amount).toBeNear(cannonDamage(10.5), 1e-6)
					expect(world.structureHp(DEPOT)).toBeNear(1800 - cannonDamage(10.5), 1e-6)
					expect(world.siteInfo(DEPOT).State).toBe("Fractured")
				end
			)

			t.test(
				"평지 높이(구조물 아래 150)에서 터뜨리면 닿지 않는다 — 사이트 높이가 평지로 잘못 잡히지 않았다",
				function()
					local world = newHighWorld()
					local calls = spyDamage(world)
					world.explode({
						Position = Vector3.new(1132 + 10.5, GROUND + 6, 1070),
						Radius = CANNON.ExplosionRadius,
					})
					expect(#calls).toBe(0)
					expect(world.structureHp(DEPOT)).toBe(1800)
					expect(world.siteInfo(DEPOT).State).toBe("Intact")
				end
			)

			t.test(
				"떨어져 나간 조각이 고지대 지면에서 구조물 높이 사이에 있다(땅속·공중이 아니다)",
				function()
					local world = newHighWorld()
					world.Base.damageStructure(DEPOT, 900, HEAVY) -- 절반을 깎는다
					local folder = world.workspace:FindFirstChild(Names.Folder.BuildingPieces):FindFirstChild(DEPOT)
					expect(folder).never.toBeNil()
					local ground = GROUND + ELEVATION
					local height = structureOf(world, DEPOT).Size.h
					local lowest, highest = math.huge, -math.huge
					for _, part in folder:GetChildren() do
						lowest = math.min(lowest, part.CFrame.Position.Y - part.Size.Y / 2)
						highest = math.max(highest, part.CFrame.Position.Y + part.Size.Y / 2)
					end
					expect(lowest).toBeNear(ground, 1e-6)
					expect(highest).toBeLessThanOrEqual(ground + height + 1e-6)
					expect(world.pieceCount(DEPOT)).toBeGreaterThan(0)
				end
			)

			t.test(
				"같은 맵의 낮은 기지(B)는 평지 높이에서 맞는다 — 기지마다 자기 지면",
				function()
					local world = newHighWorld()
					local calls = spyDamage(world)
					-- 기지 B 의 Hq(중심 (-3520, 900), 40x40x16): 같은 높이(GROUND + 8)에서 면 곁 폭발
					world.explode({
						Position = Vector3.new(-3520, GROUND + 8, 900 + 20 + 4),
						Radius = CANNON.ExplosionRadius,
					})
					expect(#calls).toBeGreaterThan(0)
					expect(calls[1].id).toBe("BaseB/Hq")
					expect(world.siteInfo("BaseB/Hq").State).toBe("Fractured")
					expect(world.siteInfo("BaseA/Hq").State).toBe("Intact")
				end
			)
		end
	)

	t.describe("BaseRebuilt: 그 기지의 구조물 사이트를 전부 복원한다", function()
		-- 기지 A 합계 12300 의 절반(6150)까지 깎아 반파로 만든다(BaseService 의 30분 재건 타이머)
		local function halfDestroyA(world)
			world.Base.damageStructure("BaseA/Hq", 4000, HEAVY)
			world.Base.damageStructure("BaseA/BarracksA", 2000, HEAVY)
			world.Base.damageStructure("BaseA/Garage", 150, HEAVY)
		end

		t.test(
			"재건 때 기지 A 의 구조물 조각·프록시가 원상이 되고 다른 기지·건물은 영향이 없다",
			function()
				local world = newWorld()
				halfDestroyA(world)
				world.Base.damageStructure("BaseC/Hq", 4000, HEAVY) -- 다른 기지(반파 아님)
				world.fastForward(100)
				world.explode({ Position = world.buildingCenter(world.buildingId("Low")), Radius = 16 }) -- 일반 건물(100 초 늦게)
				expect(world.Base.getBaseStatus("BaseA").State).toBe("HalfDestroyed")
				for _, id in { "BaseA/Hq", "BaseA/BarracksA", "BaseA/Garage", "BaseC/Hq" } do
					expect(world.siteInfo(id).State).toBe("Fractured")
				end
				world.fastForward(BaseCfg.RebuildSeconds - 100 - 1)
				expect(world.siteInfo("BaseA/Hq").State).toBe("Fractured")
				world.fastForward(1) -- 30분: BaseService 가 장부를 복구하고 BaseRebuilt 를 낸다
				expect(world.Base.getBaseStatus("BaseA").State).toBe("Intact")
				for _, id in { "BaseA/Hq", "BaseA/BarracksA", "BaseA/BarracksB", "BaseA/Garage", "BaseA/Depot" } do
					local info = world.siteInfo(id)
					expect(info.State).toBe("Intact")
					expect(info.AliveCount).toBe(info.PieceCount)
					expect(world.pieceCount(id)).toBe(0)
					expect(world.structurePart(id).Transparency).toBe(0)
					expect(world.structurePart(id).CanCollide).toBe(true)
				end
				expect(world.siteInfo("BaseC/Hq").State).toBe("Fractured") -- 다른 기지는 그대로
				expect(world.siteInfo(world.buildingId("Low")).State).toBe("Fractured") -- 일반 건물은 자기 타이머(첫 피해 + 1800)
				local restored = {}
				for _, record in world.restoredSignals() do
					restored[record.SiteId] = true
				end
				expect(restored["BaseA/Hq"]).toBe(true)
				expect(restored["BaseC/Hq"]).toBeNil()
			end
		)

		t.test("복원 뒤 구조물을 다시 맞으면 새로 분할된다", function()
			local world = newWorld()
			halfDestroyA(world)
			world.fastForward(BaseCfg.RebuildSeconds)
			expect(world.siteInfo("BaseA/Hq").State).toBe("Intact")
			world.Base.damageStructure("BaseA/Hq", 2000, HEAVY)
			expect(world.siteInfo("BaseA/Hq").State).toBe("Fractured")
			expect(world.structurePart("BaseA/Hq").Transparency).toBe(Cfg.Fracture.ProxyHiddenTransparency)
		end)

		t.test(
			"기지 구조물에는 별도 30분 타이머가 없다: 반파가 아닌 기지의 부서진 구조물은 오래 지나도 그대로다",
			function()
				local world = newWorld()
				world.Base.damageStructure("BaseC/Hq", 4000, HEAVY) -- 합계 12800 중 4000: 반파 아님
				expect(world.siteInfo("BaseC/Hq").RestoreAt).toBeNil()
				world.fastForward(Cfg.RestoreSeconds * 2)
				expect(world.siteInfo("BaseC/Hq").State).toBe("Fractured")
				expect(world.Base.getBaseStatus("BaseC").State).toBe("Intact")
				expect(#world.restoredSignals()).toBe(0)
			end
		)
	end)

	t.describe("RestorePlan 상한은 일반 건물만 센다", function()
		t.test(
			"MaxFracturedBuildings 에 걸려도 기지 구조물은 복구당하지 않고 건물 수에도 안 든다",
			function()
				local world = newWorld({
					Destruction = function(section)
						section.Fracture.MaxFracturedBuildings = 1
					end,
				})
				local a, b = world.buildingId("House"), world.buildingId("Low")
				world.explode({ Position = world.buildingCenter(a), Radius = 2 })
				world.advance(1)
				world.Base.damageStructure("BaseA/Hq", 2000, HEAVY)
				expect(world.D.getFracturedCount()).toBe(1) -- 건물만 센다
				world.advance(1)
				world.explode({ Position = world.buildingCenter(b), Radius = 2 })
				expect(world.siteInfo(a).State).toBe("Intact") -- 가장 오래된 건물이 즉시 복구된다
				expect(world.siteInfo(b).State).toBe("Fractured")
				expect(world.siteInfo("BaseA/Hq").State).toBe("Fractured") -- 기지 구조물은 그대로
				expect(world.D.getCounters().Evictions).toBe(1)
				expect(world.D.getFracturedCount()).toBe(1)
				expect(world.D.getCounters().Fractured).toBe(2) -- 구조물 포함
			end
		)
	end)

	t.describe("방공 포탑은 건물 파괴 대상이 아니다", function()
		t.test(
			"방공 자리(Id AA<n>)에는 사이트가 없고 그 위치의 폭발은 조각을 만들지 않는다",
			function()
				local world = newWorld()
				expect(world.siteInfo("BaseA/AA1")).toBeNil()
				for _, base in world.fakes.MapService.getPlan().Bases do
					for _, slot in base.AntiAirSlots do
						expect(world.siteInfo(slot.Id)).toBeNil()
					end
				end
				local slot = world.fakes.MapService.getPlan().Bases[1].AntiAirSlots[1]
				world.explode({ Position = Vector3.new(slot.Center.x, 26, slot.Center.z), Radius = 16 })
				expect(#world.removedSignals()).toBe(0)
				expect(world.D.getCounters().Sites).toBe(4 + 16) -- 일반 건물 4 + 구조물 16
			end
		)
	end)
end
