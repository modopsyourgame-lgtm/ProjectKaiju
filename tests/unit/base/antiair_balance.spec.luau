--!nonstrict
-- 8단계 base-logic: 방공 밸런스 목표. 사양: "괴수는 체력이 매우 높고 재생도 있어서 인간 수십 명이 중후반 무기로 계속 공격해야 잡는 수준".
-- 한 기지 방공 합계 DPS(AntiAir.sustainedDps × 기지 최대 포탑 수 × 진영 배율)로는 가장 약한 괴수(6종·모든 환경·업그레이드 0)도
-- Config.Monster.BalanceTarget.MinSeconds 안에 못 잡는다(방공은 압박용이지 처치용이 아니다). 값이 어긋나면 이 스펙이 알려 준다(조정은 Config.AntiAir).
-- 포탄은 Config.Projectile.Limits 안이어야 하고, 한 기지 방공은 소총 인간 BalanceTarget.Humans 명보다 약해야 한다(5a 소총 목표 입력은 건드리지 않는다).
return function(t)
	local expect = t.expect
	local AntiAir = t.load("shared/Logic/AntiAir")
	local MonsterStats = t.load("shared/Logic/MonsterStats")
	local Habitat = t.load("shared/Logic/Habitat")
	local AntiAirCfg = t.load("shared/Config/AntiAir")
	local Monster = t.load("shared/Config/Monster")
	local Weapons = t.load("shared/Config/Weapons")
	local Combat = t.load("shared/Config/Combat")
	local Shop = t.load("shared/Config/Shop")
	local MapCfg = t.load("shared/Config/Map")
	local ProjectileCfg = t.load("shared/Config/Projectile")
	local Habitats = t.load("shared/Data/Habitats")
	local Monsters = t.load("shared/Data/Unlocks/Monsters")
	local TableUtil = t.load("shared/Util/TableUtil")

	local function sortedMonsterIds()
		local ids = {}
		for id, def in Monsters do
			if def.Kind == "Monster" and def.Tier == 1 and id ~= "Mech_Veil_T1" and id ~= "Bio_Mimic_T1" then
				table.insert(ids, id)
			end
		end
		table.sort(ids)
		return ids
	end

	local function envsOf(def)
		if Habitats.Info[def.Habitat].WaterDependent then
			return { Habitat.Env.Water, Habitat.Env.Land }
		end
		return { Habitat.Env.Neutral }
	end

	-- 업그레이드 0 상태의 괴수 능력치
	local function weakestStats(def, env)
		local levels = {}
		for upgradeId in Shop.Upgrades do
			levels[upgradeId] = 0
		end
		local multiplier = Habitat.environmentMultiplier(Monster, def.Habitat, env)
		local stats, code = MonsterStats.compute(
			{ Config = Monster, Upgrades = Shop.Upgrades },
			{ Family = def.Family, Habitat = def.Habitat, Tier = def.Tier, Levels = levels, EnvMultiplier = multiplier }
		)
		assert(stats ~= nil, tostring(code))
		return stats
	end

	-- 한 기지가 가질 수 있는 최대 포탑 수(기지 종류별 AntiAirSlots 의 최댓값)
	local function maxTurretsPerBase(mapConfig)
		local most = 0
		for _, kind in mapConfig.BaseKinds do
			most = math.max(most, #kind.AntiAirSlots)
		end
		return most
	end

	-- 한 기지 방공이 괴수에게 주는 지속 DPS
	local function baseDps(antiAirConfig, mapConfig, combat)
		local versus = combat.VersusMultiplier.Military.Monster
		return AntiAir.sustainedDps(antiAirConfig.Weapon, antiAirConfig.Balance.HitRatio, maxTurretsPerBase(mapConfig))
			* versus
	end

	-- 목표를 어긴 곳(가장 약한 괴수가 MinSeconds 안에 잡힘)을 문자열로
	local function violations(antiAirConfig, mapConfig, combat, monsterConfig)
		local minSeconds = monsterConfig.BalanceTarget.MinSeconds
		local dps = baseDps(antiAirConfig, mapConfig, combat)
		local problems = {}
		for _, id in sortedMonsterIds() do
			local def = Monsters[id]
			for _, env in envsOf(def) do
				local stats = weakestStats(def, env)
				local seconds = MonsterStats.timeToKill(stats.MaxHealth, stats.RegenPerSecond, dps)
				if seconds <= minSeconds then
					table.insert(problems, id .. " " .. env .. " 방공만으로 " .. seconds .. "초에 잡힘")
				end
			end
		end
		return problems
	end

	t.describe("한 기지 방공 합계 DPS 로는 가장 약한 괴수를 MinSeconds 안에 못 잡는다", function()
		t.test("괴수 6종이 있고 모든 기지 종류에 방공 자리가 있다", function()
			expect(#sortedMonsterIds()).toBe(6)
			expect(maxTurretsPerBase(MapCfg)).toBeGreaterThan(0)
			expect(baseDps(AntiAirCfg, MapCfg, Combat)).toBeGreaterThan(0)
		end)

		t.test(
			"6종 모두(바다형은 물·땅 둘 다) 업그레이드 0 상태도 방공만으로는 MinSeconds 보다 오래 걸린다",
			function()
				local minSeconds = Monster.BalanceTarget.MinSeconds
				local dps = baseDps(AntiAirCfg, MapCfg, Combat)
				for _, id in sortedMonsterIds() do
					local def = Monsters[id]
					for _, env in envsOf(def) do
						local stats = weakestStats(def, env)
						local seconds = MonsterStats.timeToKill(stats.MaxHealth, stats.RegenPerSecond, dps)
						expect({ id, env, seconds > minSeconds }).toEqual({ id, env, true })
					end
				end
			end
		)

		t.test(
			"위반 목록 전체가 비어 있다(어긋난 곳이 있으면 어디인지 문자열로 알려 준다)",
			function()
				expect(violations(AntiAirCfg, MapCfg, Combat, Monster)).toEqual({})
			end
		)

		t.test(
			"한 기지 방공은 소총 인간 BalanceTarget.Humans 명보다 약하다(인간이 계속 공격해야 잡는 수준)",
			function()
				local target = Monster.BalanceTarget
				local humansDps = MonsterStats.humanDps(Weapons[target.Weapon], Combat, target) * target.Humans
				expect(baseDps(AntiAirCfg, MapCfg, Combat)).toBeLessThan(humansDps)
			end
		)
	end)

	t.describe("포탄은 Config.Projectile.Limits 안이다", function()
		t.test(
			"속도·중력·수명·사거리·폭발 반경·피해가 한도 이하이고 포탑·전체 상한이 투사체 상한 안이다",
			function()
				local weapon = AntiAirCfg.Weapon
				local limits = ProjectileCfg.Limits
				expect(weapon.Speed).toBeLessThanOrEqual(limits.MaxSpeed)
				expect(weapon.Gravity).toBeLessThanOrEqual(limits.MaxGravity)
				expect(weapon.Lifetime).toBeLessThanOrEqual(limits.MaxLifetime)
				expect(weapon.MaxRange).toBeLessThanOrEqual(limits.MaxRange)
				expect(weapon.Explosion.Radius).toBeLessThanOrEqual(limits.MaxExplosionRadius)
				expect(weapon.Explosion.Damage).toBeLessThanOrEqual(limits.MaxExplosionDamage)
				expect(weapon.MaxLivePerTurret).toBeLessThanOrEqual(limits.MaxPerOwner)
				expect(weapon.MaxLiveTotal).toBeLessThan(limits.MaxTotal)
			end
		)
	end)

	t.describe(
		"설정을 망가뜨리면 스펙이 실패로 잡는다(밸런스 검사 자체가 살아 있다)",
		function()
			t.test("폭발 피해를 크게 올리면 위반이 나온다", function()
				local strong = TableUtil.deepCopy(AntiAirCfg)
				strong.Weapon.Explosion.Damage = AntiAirCfg.Weapon.Explosion.Damage * 1000
				expect(#violations(strong, MapCfg, Combat, Monster)).toBeGreaterThan(0)
			end)

			t.test(
				"발사 간격을 극단적으로 줄이거나 진영 배율을 올려도 위반이 나온다",
				function()
					local fast = TableUtil.deepCopy(AntiAirCfg)
					fast.Weapon.FireInterval = 0.001
					expect(#violations(fast, MapCfg, Combat, Monster)).toBeGreaterThan(0)
					local boosted = TableUtil.deepCopy(Combat)
					boosted.VersusMultiplier.Military.Monster = 1000
					expect(#violations(AntiAirCfg, MapCfg, boosted, Monster)).toBeGreaterThan(0)
				end
			)

			t.test("포탑을 많이 늘려도 위반이 나온다", function()
				local crowded = TableUtil.deepCopy(MapCfg)
				local slots = {}
				for index = 1, 5000 do
					table.insert(slots, { X = index, Z = 0 })
				end
				crowded.BaseKinds.Ground.AntiAirSlots = slots
				expect(#violations(AntiAirCfg, crowded, Combat, Monster)).toBeGreaterThan(0)
			end)
		end
	)
end
