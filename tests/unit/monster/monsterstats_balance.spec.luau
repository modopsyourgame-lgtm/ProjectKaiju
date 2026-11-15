--!nonstrict
-- 5a단계 monster-logic: 밸런스 목표 스펙. 사양: "체력이 매우 높고 재생도 있어서 인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는 수준".
-- Config.Weapons·Config.Combat 으로 소총 N 명의 지속 DPS 를 계산해 6종 처치 시간이 Config.Monster.BalanceTarget [MinSeconds, MaxSeconds] 안에 드는지,
-- 소수 인원(FewHumans)은 못 잡는지, 재생을 지나치게 올린 설정은 실패로 잡히는지 본다. 값이 어긋나면 이 스펙이 알려 준다(조정은 Config.Monster).
return function(t)
	local expect = t.expect
	local MonsterStats = t.load("shared/Logic/MonsterStats")
	local Habitat = t.load("shared/Logic/Habitat")
	local Monster = t.load("shared/Config/Monster")
	local Weapons = t.load("shared/Config/Weapons")
	local Combat = t.load("shared/Config/Combat")
	local Shop = t.load("shared/Config/Shop")
	local Habitats = t.load("shared/Data/Habitats")
	local Monsters = t.load("shared/Data/Unlocks/Monsters")

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for key, inner in value do
			copy[key] = deepCopy(inner)
		end
		return copy
	end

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

	-- 한 상태(업그레이드 레벨·환경)의 능력치
	local function statsOf(config, def, levelMode, env)
		local levels = {}
		for upgradeId, upgrade in Shop.Upgrades do
			levels[upgradeId] = if levelMode == "Max" then upgrade.MaxLevel else 0
		end
		local multiplier = Habitat.environmentMultiplier(config, def.Habitat, env)
		local stats, code = MonsterStats.compute(
			{ Config = config, Upgrades = Shop.Upgrades },
			{ Family = def.Family, Habitat = def.Habitat, Tier = def.Tier, Levels = levels, EnvMultiplier = multiplier }
		)
		assert(stats ~= nil, tostring(code))
		return stats
	end

	-- 바다형 아닌 괴수는 물 의존이 없어 Neutral, 바다형은 상태를 따로 본다
	local function envsOf(def)
		if Habitats.Info[def.Habitat].WaterDependent then
			return { Habitat.Env.Water, Habitat.Env.Land }
		end
		return { Habitat.Env.Neutral }
	end

	-- N 명이 쏠 때 처치 시간(초)
	local function killSeconds(config, def, levelMode, env, humans)
		local target = config.BalanceTarget
		local dps = MonsterStats.humanDps(Weapons[target.Weapon], Combat, target) * humans
		local stats = statsOf(config, def, levelMode, env)
		return MonsterStats.timeToKill(stats.MaxHealth, stats.RegenPerSecond, dps)
	end

	-- 목표를 어긴 곳을 문자열 목록으로 돌려준다(비어 있으면 통과)
	local function violations(config)
		local target = config.BalanceTarget
		local problems = {}
		for _, id in sortedMonsterIds() do
			local def = Monsters[id]
			-- 가장 약한 상태(업그레이드 0): 어떤 환경에서도 MinSeconds 보다 오래 걸려야 한다
			for _, env in envsOf(def) do
				local weakest = killSeconds(config, def, "Zero", env, target.Humans)
				if weakest < target.MinSeconds then
					table.insert(problems, id .. " " .. env .. " 업그레이드 0 이 너무 약함: " .. weakest)
				end
				-- 소수 인원(FewHumans)은 어떤 환경·상태에서도 MaxSeconds 안에 못 잡는다
				local few = killSeconds(config, def, "Zero", env, target.FewHumans)
				if few <= target.MaxSeconds then
					table.insert(
						problems,
						id .. " " .. env .. " " .. target.FewHumans .. "명이 잡을 수 있음: " .. few
					)
				end
			end
			-- 가장 단단한 상태(업그레이드 최대, 바다형은 물): MaxSeconds 안에 잡혀야 한다
			local sturdiestEnv = envsOf(def)[1]
			local sturdiest = killSeconds(config, def, "Max", sturdiestEnv, target.Humans)
			if not (sturdiest <= target.MaxSeconds) then
				table.insert(problems, id .. " 업그레이드 최대가 너무 단단함: " .. sturdiest)
			end
		end
		return problems
	end

	-- 바다형이 육지에서 업그레이드 0·최대 모두 "드레인(초당) > 재생(초당)" 이 아닌 곳을 문자열 목록으로 돌려준다(비어 있으면 통과)
	local function landDrainViolations(config)
		local problems = {}
		for _, id in sortedMonsterIds() do
			local def = Monsters[id]
			local rules = config.Environment[def.Habitat]
			if Habitats.Info[def.Habitat].WaterDependent and rules ~= nil then
				for _, levelMode in { "Zero", "Max" } do
					local stats = statsOf(config, def, levelMode, Habitat.Env.Land)
					local drainPerSecond = stats.MaxHealth * rules.DrainFraction / rules.DrainInterval
					if not (drainPerSecond > stats.RegenPerSecond) then
						table.insert(
							problems,
							id
								.. " 육지 "
								.. levelMode
								.. " 드레인 "
								.. drainPerSecond
								.. " <= 재생 "
								.. stats.RegenPerSecond
						)
					end
				end
			end
		end
		return problems
	end

	t.describe(
		"바다형 육지 드레인: 재생이 드레인을 이기지 못해 오래 있으면 죽는다",
		function()
			t.test(
				"바다형 2종(생물형·비생물형) 모두 육지에서 업그레이드 0·최대 모두 초당 드레인 > 초당 재생",
				function()
					local seaIds = {}
					for _, id in sortedMonsterIds() do
						if Habitats.Info[Monsters[id].Habitat].WaterDependent then
							table.insert(seaIds, id)
						end
					end
					expect(#seaIds).toBe(2)
					expect(landDrainViolations(Monster)).toEqual({})
				end
			)

			t.test(
				"육지 재생 배율을 없애면(비생물형 재생 360/초가 드레인을 이김) 스펙이 실패로 잡는다",
				function()
					local config = deepCopy(Monster)
					config.Environment.Sea.Land.RegenPerSecond = nil
					expect(#landDrainViolations(config)).toBeGreaterThan(0)
				end
			)
		end
	)

	t.describe("밸런스 목표: 인간 수십 명이 소총으로 계속 쏴야 1마리를 잡는다", function()
		t.test("목표 무기·진영·부위가 Config 에 실제로 있다", function()
			local target = Monster.BalanceTarget
			expect(Weapons[target.Weapon]).toBeTruthy()
			expect(Combat.VersusMultiplier[target.Faction]).toBeTruthy()
			expect(target.Humans).toBeGreaterThanOrEqual(20)
			expect(target.FewHumans).toBeLessThan(target.Humans)
			expect(target.MinSeconds).toBeLessThan(target.MaxSeconds)
		end)

		t.test("소총 1명의 지속 DPS 는 양수이고 Humans 명이면 체력을 감당할 만하다", function()
			local dps = MonsterStats.humanDps(Weapons[Monster.BalanceTarget.Weapon], Combat, Monster.BalanceTarget)
			expect(dps).toBeGreaterThan(0)
			expect(dps * Monster.BalanceTarget.Humans).toBeGreaterThan(Monster.Family.Bio.RegenPerSecond)
		end)

		t.test(
			"6종 모두 Humans 명이 쏘면 [MinSeconds, MaxSeconds] 안에 처치된다(업그레이드 0 → 최소, 최대·물 → 최대)",
			function()
				expect(#sortedMonsterIds()).toBe(6)
				expect(violations(Monster)).toEqual({})
			end
		)

		t.test(
			"업그레이드 0 의 6종 처치 시간이 모두 MinSeconds 이상 MaxSeconds 이하(환경 중립)",
			function()
				local target = Monster.BalanceTarget
				for _, id in sortedMonsterIds() do
					local seconds = killSeconds(Monster, Monsters[id], "Zero", envsOf(Monsters[id])[1], target.Humans)
					expect(seconds).toBeGreaterThanOrEqual(target.MinSeconds)
					expect(seconds).toBeLessThanOrEqual(target.MaxSeconds)
				end
			end
		)

		t.test(
			"FewHumans 는 6종 모두 MaxSeconds 안에 못 잡는다(재생을 못 이기거나 너무 오래 걸림)",
			function()
				local target = Monster.BalanceTarget
				for _, id in sortedMonsterIds() do
					local seconds =
						killSeconds(Monster, Monsters[id], "Zero", envsOf(Monsters[id])[1], target.FewHumans)
					expect(seconds).toBeGreaterThan(target.MaxSeconds)
				end
			end
		)

		t.test(
			"재생 과다: 재생이 인간 DPS 를 넘으면 아무도 못 잡고(math.huge) 스펙이 실패로 잡는다",
			function()
				local config = deepCopy(Monster)
				config.Family.Bio.RegenPerSecond = 100000
				expect(
					killSeconds(config, Monsters.Bio_Land_T1, "Zero", Habitat.Env.Neutral, config.BalanceTarget.Humans)
				).toBe(math.huge)
				expect(#violations(config)).toBeGreaterThan(0)
			end
		)

		t.test("체력 과다·과소 설정도 실패로 잡힌다", function()
			local tough = deepCopy(Monster)
			tough.Family.Bio.MaxHealth = Monster.Family.Bio.MaxHealth * 50
			expect(#violations(tough)).toBeGreaterThan(0)
			local weak = deepCopy(Monster)
			weak.Family.NonBio.MaxHealth = 1000
			expect(#violations(weak)).toBeGreaterThan(0)
		end)

		t.test("소수 인원이 혼자 잡을 만큼 약한 설정은 실패로 잡힌다", function()
			local config = deepCopy(Monster)
			config.BalanceTarget.FewHumans = config.BalanceTarget.Humans
			expect(#violations(config)).toBeGreaterThan(0)
		end)
	end)
end
