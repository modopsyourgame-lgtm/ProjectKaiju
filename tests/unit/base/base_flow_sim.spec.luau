--!nonstrict
-- 8단계 종단 흐름 시뮬레이션 스펙(실제 BaseService·AntiAirService·ProjectileService·CombatService·FactionService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §9.2(종단 흐름).
-- 사양 문장: "군대는 기지에서 스폰한다. 기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다. 기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다."
--   괴수가 기지를 근접 공격 → 구조물 HP 감소 → 반파(군인에게 알림) → 포탑 꺼짐 → 30분 경과 → 재건(알림)·포탑 재가동 → 괴수 접근 시 포탑 사격(괴수만 맞고 아군은 안 맞는다).
-- 기지 A(지상, 중심 (1000, 1000)): Hq 4000·BarracksA 2000·BarracksB 2000·Garage 2500·Depot 1800 = 12300, 방공 4자리. 구조물·패드는 CanQuery = false(가시선을 가리지 않는다).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BaseCfg = t.load("shared/Config/Base")
	local AntiAirCfg = t.load("shared/Config/AntiAir")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"AntiAirService",
	}
	local MONSTER_HEALTH = 60000
	local FAR = Vector3.new(1000, 40, 150) -- 기지 A 포탑 어느 것에서도 사거리(500) 밖
	local NEAR = Vector3.new(1000, 40, 800) -- 기지 A 포탑 4대 모두의 사거리 안

	local function newWorld()
		local world = ServiceWorld.new({
			services = SERVICES,
			base = { bases = BaseWorld.defaultBases(), queryable = false },
		})
		expect(world.init()).toBeNil()
		world.start()
		world.addGround(20)
		world.AntiAir = world.Services.AntiAirService
		world.Base = world.Services.BaseService
		world.Projectile = world.Services.ProjectileService
		world.halves, world.rebuilds = 0, 0
		world.Base.BaseHalfDestroyed:Connect(function()
			world.halves += 1
		end)
		world.Base.BaseRebuilt:Connect(function()
			world.rebuilds += 1
		end)
		return world
	end

	-- 군인 한 명(알림 대상)과 같이 서 있는 괴수 근처 군인(아군 오사 확인용)
	local function join(world, name, faction, position)
		local player = world.addPlayer(name)
		if position ~= nil then
			local model, humanoid = world.addHuman(player, { faction = faction, position = position })
			return player, model, humanoid
		end
		expect(world.select(player, faction)).toBe(true)
		return player
	end

	-- 기지 A 북쪽에서 구조물 셋(Hq·BarracksA·BarracksB)이 부채꼴 안에 드는 자리에서의 근접 공격(구조물 피해 1500)
	local function strike(world, monster)
		return world.monsterAttack(monster, {
			Origin = Vector3.new(1000, 30, 995),
			Direction = Vector3.new(0, 0, -1),
			Range = 150,
			AttackDamage = 1000,
		})
	end

	local function shooters(world)
		local ids = {}
		for _, shot in world.shots() do
			table.insert(ids, string.sub(shot.OwnerKey, #"AntiAir:" + 1))
		end
		table.sort(ids)
		return ids
	end

	t.describe("괴수 근접 → 반파 → 포탑 꺼짐 → 30분 → 재건 → 포탑 재가동", function()
		t.test("한 판 전체 흐름", function()
			local world = newWorld()
			local soldier = join(world, "Soldier", "Military")
			local monster, humanoid =
				world.addMonster({ Position = FAR, MonsterId = "Bio_Land_T1", Health = MONSTER_HEALTH })

			-- ① 괴수가 멀리 있는 동안 포탑은 쏘지 않는다
			world.stepAntiAir(4)
			expect(#world.shots()).toBe(0)
			expect(world.AntiAir.getCounters().Targeted).toBe(0)

			-- ② 근접 공격 → 구조물 HP 감소(소총이 아니라 근접만 구조물에 닿는다)
			strike(world, monster)
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(2500)
			expect(world.Base.getStructureHp("BaseA/BarracksA")).toBe(500)
			expect(world.Base.getStructureHp("BaseA/BarracksB")).toBe(500)
			expect(world.Base.getStructureHp("BaseA/Garage")).toBe(2500) -- 부채꼴 밖
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
			expect(#world.statusEvents()).toBe(0)

			-- ③ 두 번째 공격으로 합계가 절반 이하 → 반파(군인에게 알림 한 번)
			strike(world, monster)
			local status = world.Base.getBaseStatus("BaseA")
			expect(status.State).toBe(Names.BaseState.HalfDestroyed)
			expect(status.Ratio).toBeLessThan(BaseCfg.HalfDestroyedRatio + 1e-12)
			expect(world.halves).toBe(1)
			local events = world.statusEvents()
			expect(#events).toBe(1)
			expect(events[1].Players[1]).toBe(soldier)
			expect(events[1].Payload.Event).toBe(Names.BaseEvent.HalfDestroyed)
			expect(events[1].Payload.BaseId).toBe("BaseA")
			local rebuildAt = status.RebuildAt
			expect(rebuildAt).toBe(world.serverTime + BaseCfg.RebuildSeconds)

			-- ④ 괴수가 기지에 접근해도 반파 중이라 포탑은 꺼져 있다
			monster.PrimaryPart.CFrame = MapWorld.CFrame.new(NEAR)
			world.stepAntiAir(8)
			expect(#world.shots()).toBe(0)
			expect(world.AntiAir.getCounters().DisabledTicks).toBe(4 * 8)

			-- 추가 공격(HP 0 까지)은 재건 시각을 늘리지 않는다
			strike(world, monster)
			strike(world, monster)
			expect(world.Base.getBaseStatus("BaseA").RebuildAt).toBe(rebuildAt)
			expect(world.halves).toBe(1)

			-- ⑤ 30분(RebuildAt)에 전부 원상 재건 + 군인에게 재건 알림
			world.clearShots()
			world.fastForward(rebuildAt - world.serverTime - 1)
			expect(#world.shots()).toBe(0)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
			expect(world.rebuilds).toBe(0)
			world.stepBase()
			expect(world.rebuilds).toBe(1)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
			for _, structure in world.Base.getStructures("BaseA") do
				expect(structure.Hp).toBe(structure.MaxHp)
			end
			events = world.statusEvents()
			expect(#events).toBe(2)
			expect(events[2].Payload.Event).toBe(Names.BaseEvent.Rebuilt)
			expect(events[2].Payload.RebuildAt).toBe(0)
			expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseState]).toBe(Names.BaseState.Intact)

			-- ⑥ 재가동: 재건된 바로 그 틱부터 같은 자리의 괴수에게 포탑 4대가 쏜다(괴수 진영만 표적)
			world.stepAntiAir()
			expect(shooters(world)).toEqual({ "BaseA/AA1", "BaseA/AA2", "BaseA/AA3", "BaseA/AA4" })
			for _, shot in world.shots() do
				expect(shot.AttackerFaction).toBe(Names.Faction.Military)
				expect(shot.TargetFactions).toEqual({ Names.Faction.Monster })
				expect(shot.WeaponId).toBe(AntiAirCfg.Weapon.Id)
			end

			-- 포탄이 괴수에게 닿아 피해를 준다(포인트 크레딧은 없다 — 공격자 플레이어가 없다)
			world.stepFrames(60, 0.05)
			expect(humanoid.Health).toBeLessThan(MONSTER_HEALTH)
			for _, entry in world.damageLog() do
				expect(entry.Attacker).toBeNil()
				expect(entry.Kind).toBe(AntiAirCfg.Weapon.Kind)
			end
		end)

		t.test("재건 뒤 괴수 곁의 군인은 포탑 폭발에 맞지 않는다(괴수만 피해)", function()
			local world = newWorld()
			join(world, "Observer", "Military")
			local _, _, buddy = join(world, "Buddy", "Military", Vector3.new(995, 24, 802))
			local monster, humanoid =
				world.addMonster({ Position = NEAR, MonsterId = "Bio_Land_T1", Health = MONSTER_HEALTH })
			-- 반파 → 재건을 한 바퀴
			strike(world, monster)
			strike(world, monster)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
			world.stepAntiAir(4)
			expect(#world.shots()).toBe(0)
			world.clearShots()
			world.fastForward(BaseCfg.RebuildSeconds)
			world.stepAntiAir(1)
			expect(#world.shots()).toBeGreaterThan(0)
			world.stepFrames(80, 0.05)
			expect(humanoid.Health).toBeLessThan(MONSTER_HEALTH)
			expect(buddy.Health).toBe(buddy.MaxHealth)
		end)

		t.test(
			"반파는 한 번, 재건 뒤 다시 반파가 되면 포탑은 다시 꺼진다(두 번째 사이클)",
			function()
				local world = newWorld()
				join(world, "Soldier", "Military")
				local monster =
					world.addMonster({ Position = NEAR, MonsterId = "Bio_Land_T1", Health = MONSTER_HEALTH })
				for _ = 1, 2 do
					strike(world, monster)
					strike(world, monster)
					expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
					world.clearShots()
					world.stepAntiAir(4)
					expect(#world.shots()).toBe(0)
					world.fastForward(BaseCfg.RebuildSeconds)
					expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
				end
				expect(world.halves).toBe(2)
				expect(world.rebuilds).toBe(2)
				expect(#world.statusEvents()).toBe(4)
			end
		)
	end)
end
