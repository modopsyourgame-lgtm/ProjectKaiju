--!nonstrict
-- 건물 파괴 종단 흐름 시뮬레이션 스펙(실제 DestructionService·BaseService·ProjectileService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-9a.md §9.2 "종단 흐름".
-- 사양 문장: "괴수 … 지나가는 건물을 파괴한다." / "괴수 접촉과 중화기 피격 시 조각이 떨어져 나간다. … 아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다. 파괴된 건물은 30분 뒤 원상 복구한다. 잔해는 일정 시간 뒤 제거한다."
--   도시: 괴수가 건물을 지나감 → 접촉으로 조각 파괴·붕괴 → 중화기 폭발(진짜 ProjectileService 포탄) → 첫 피해 30분 뒤 전체 복구(프록시 복원·다시 부술 수 있다).
--   기지: 구조물 HP 감소(괴수 근접·포탄) → 조각 감소 → 반파 → BaseRebuilt → 기지 구조물 전부 복원.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Cfg = t.load("shared/Config/Destruction")
	local BaseCfg = t.load("shared/Config/Base")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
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

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, destruction = true })
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		world.Base = world.Services.BaseService
		return world
	end

	-- 실제 ProjectileService 로 포탄 한 발을 position 에서 터뜨린다(수명 0.02 초)
	local function fireShell(world, position, attacker)
		local id, code = world.Services.ProjectileService.spawn({
			Attacker = attacker,
			AttackerFaction = "Military",
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = position + Vector3.new(0, 0, 0.02),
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
		expect(id).never.toBeNil()
		world.stepFrames(1, 0.05)
	end

	local function causeSet(world, siteId)
		local set = {}
		for _, record in world.removedSignals() do
			if record.SiteId == siteId then
				set[record.Cause] = true
			end
		end
		return set
	end

	t.describe("도시: 괴수가 건물을 지나가고 포탄을 맞고 30분 뒤 복구된다", function()
		t.test(
			"접촉으로 뚫고 지나간 자리·포탄 구멍이 생기고, 첫 피해 30분 뒤 건물이 통째로 원상이 된다",
			function()
				local world = newWorld()
				local id = world.buildingId("Mid") -- 중심 (-300, 300), 40x40, 6층
				local viewer = world.addPlayerAt("Viewer", Vector3.new(-300, 25, 150)) -- 근처에서 구경하는 사람
				local proxy = world.proxy(id)
				local monster = world.addMonster({
					Position = Vector3.new(-300, 50, 240),
					MonsterId = "Bio_Land_T1",
					Health = 60000,
				})
				world.setMonsterBox(monster, Vector3.new(10, 40, 10))
				world.stepDestruction(0.3)
				expect(world.siteInfo(id).State).toBe("Intact") -- 아직 멀다
				local firstDamageAt = nil
				local alive = world.siteInfo(id).PieceCount
				for z = 250, 350, 5 do -- 북쪽에서 남쪽으로 건물을 관통
					world.moveMonster(monster, Vector3.new(-300, 50, z))
					world.stepDestruction(0.3)
					local now = world.siteInfo(id).AliveCount
					expect(now).toBeLessThanOrEqual(alive)
					alive = now
					if firstDamageAt == nil and now < world.siteInfo(id).PieceCount then
						firstDamageAt = world.serverTime
					end
				end
				expect(firstDamageAt).never.toBeNil()
				local afterWalk = world.siteInfo(id)
				expect(afterWalk.State).toBe("Fractured")
				expect(afterWalk.AliveCount).toBeLessThan(afterWalk.PieceCount - 15) -- 지나간 길이 뚫렸다
				expect(world.representedPieceCount(id)).toBe(afterWalk.AliveCount)
				expect(world.D.getCounters().PiecesCollapsed).toBeGreaterThan(0) -- 아래가 뚫려 위층이 무너졌다
				expect(causeSet(world, id).Contact).toBe(true)
				expect(proxy.Transparency).toBe(Cfg.Fracture.ProxyHiddenTransparency)

				world.advance(30) -- 괴수가 지나간 뒤 잠시 후 전차가 쏜다
				local before = afterWalk.AliveCount
				fireShell(world, Vector3.new(-300 + 18, 40, 300), nil)
				local afterShell = world.siteInfo(id)
				expect(afterShell.AliveCount).toBeLessThan(before)
				expect(causeSet(world, id).Blast).toBe(true)
				world.stepDestruction(0.3)
				expect(#world.debrisSent()).toBeGreaterThan(0) -- 구경꾼에게 잔해 연출이 갔다
				expect(table.find(world.debrisSent()[1].Players, viewer)).never.toBeNil()

				-- 복구는 첫 피해 + 1800 초(포탄이 늘리지 않는다)
				local restoreAt = world.siteInfo(id).RestoreAt
				expect(restoreAt).toBeNear(firstDamageAt + Cfg.RestoreSeconds, 0.5)
				world.moveMonster(monster, Vector3.new(-300, 50, 1000)) -- 괴수가 떠난다
				world.fastForward(math.ceil(restoreAt - world.serverTime) - 1)
				expect(world.siteInfo(id).State).toBe("Fractured")
				world.fastForward(1)
				local restored = world.siteInfo(id)
				expect(restored.State).toBe("Intact")
				expect(restored.AliveCount).toBe(restored.PieceCount)
				expect(world.pieceCount(id)).toBe(0)
				expect(proxy.Transparency).toBe(0)
				expect(proxy.CanCollide).toBe(true)
				expect(#world.restoredSignals()).toBe(1)
				expect(#world.taskErrors).toBe(0)

				fireShell(world, Vector3.new(-300, 40, 300), nil) -- 복구된 건물도 다시 부술 수 있다
				expect(world.siteInfo(id).State).toBe("Fractured")
				expect(world.D.getCounters().Fractures).toBe(2)
			end
		)

		t.test("여러 건물이 따로 부서지고 따로 복구된다(각자 첫 피해 시각)", function()
			local world = newWorld()
			local order = { "House", "Low", "Mid", "High" }
			for _, key in order do
				local id = world.buildingId(key)
				world.explode({ Position = world.buildingCenter(id), Radius = 3 })
				world.advance(60)
			end
			world.stepDestruction(2) -- High 의 시간 분할을 마친다
			expect(world.D.getFracturedCount()).toBe(4)
			local startedAt = world.serverTime
			local restoreAt = {}
			for _, key in order do
				restoreAt[key] = world.siteInfo(world.buildingId(key)).RestoreAt
				expect(restoreAt[key]).never.toBeNil()
			end
			for _, key in order do
				if world.serverTime < restoreAt[key] then
					world.fastForward(math.ceil(restoreAt[key] - world.serverTime))
				end
				expect(world.siteInfo(world.buildingId(key)).State).toBe("Intact")
			end
			expect(#world.restoredSignals()).toBe(4)
			expect(world.D.getFracturedCount()).toBe(0)
			expect(world.serverTime - startedAt).toBeLessThan(Cfg.RestoreSeconds)
			world.stepDestruction(1) -- 큰 건물의 조각 삭제 작업을 마친다
			expect(#world.workspace:FindFirstChild("BuildingPieces"):GetChildren()).toBe(0)
		end)
	end)

	t.describe(
		"기지: 구조물 HP 가 줄면 조각이 줄고, 반파 30분 뒤 기지 전체가 원상이 된다",
		function()
			t.test(
				"근접·포탄으로 HP 를 깎고 반파가 되면 BaseRebuilt 때 기지 A 의 구조물이 모두 복원된다",
				function()
					local world = newWorld()
					local hq = "BaseA/Hq"
					local halves, rebuilds = 0, 0
					world.Base.BaseHalfDestroyed:Connect(function(baseId)
						if baseId == "BaseA" then
							halves += 1
						end
					end)
					world.Base.BaseRebuilt:Connect(function(baseId)
						if baseId == "BaseA" then
							rebuilds += 1
						end
					end)

					-- 1) 괴수가 Hq 를 때린다: 한 번마다 HP 와 조각이 함께 줄어든다
					local monster = world.addMonster({
						Position = Vector3.new(1000, 40, 1045),
						MonsterId = "Bio_Land_T1",
						Health = 60000,
					})
					local previous = 1
					for _ = 1, 12 do
						world.monsterAttack(
							monster,
							{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = 30 }
						)
						local hp, maxHp = world.structureHp(hq)
						local standing = world.siteInfo(hq).StandingRatio
						expect(standing).toBeLessThanOrEqual(previous + 1e-9)
						expect(standing - hp / maxHp).toBeLessThanOrEqual(8192 / 2 / 25600 + 1e-9)
						previous = standing
					end
					expect(previous).toBeLessThan(0.7) -- HP 약 60%
					expect(world.siteInfo(hq).State).toBe("Fractured")

					-- 2) 전차 포탄: Hq 를 마저 부수고 병영 A·차고를 깎아 기지 합계를 절반 이하로
					local soldier = world.addPlayer("Gunner")
					world.select(soldier, "Military")
					fireShell(world, world.structureCenter(hq), soldier)
					fireShell(world, world.structureCenter(hq), soldier)
					for _ = 1, 3 do
						fireShell(world, world.structureCenter("BaseA/BarracksA"), soldier)
					end
					for _ = 1, 2 do
						fireShell(world, world.structureCenter("BaseA/Garage"), soldier)
					end
					expect(select(1, world.structureHp(hq))).toBe(0)
					expect(world.siteInfo(hq).AliveCount).toBe(0) -- HP 0 이면 조각이 모두 사라졌다
					expect(world.Base.getBaseStatus("BaseA").State).toBe("HalfDestroyed")
					expect(halves).toBe(1)
					expect(world.siteInfo("BaseA/BarracksA").StandingRatio).toBeLessThan(0.5)
					local untouched = world.siteInfo("BaseA/Depot")
					expect(untouched.State).toBe("Intact") -- 닿지 않은 구조물은 그대로
					expect(causeSet(world, hq).BaseHp).toBe(true)
					expect(causeSet(world, hq).Melee).toBeNil()
					expect(causeSet(world, hq).Blast).toBeNil() -- 구조물 조각은 폭발이 직접 떼지 않는다

					-- 3) 30분 뒤 재건: 기지의 구조물 사이트가 전부 복원된다
					world.fastForward(BaseCfg.RebuildSeconds)
					expect(rebuilds).toBe(1)
					expect(world.Base.getBaseStatus("BaseA").State).toBe("Intact")
					for _, id in { hq, "BaseA/BarracksA", "BaseA/BarracksB", "BaseA/Garage", "BaseA/Depot" } do
						local info = world.siteInfo(id)
						expect(info.State).toBe("Intact")
						expect(info.AliveCount).toBe(info.PieceCount)
						expect(world.pieceCount(id)).toBe(0)
						expect(world.structurePart(id).Transparency).toBe(0)
						expect(select(1, world.structureHp(id))).toBe(select(2, world.structureHp(id)))
					end
					expect(#world.taskErrors).toBe(0)
				end
			)
		end
	)
end
