--!nonstrict
-- 6b단계 projectile-logic: 중화기 밸런스 목표. 사양: "괴수는 체력이 매우 높고 재생도 있어서 인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는다."
-- 5a 소총 스펙(monsterstats_balance)은 그대로 통과하고(여기서는 건드리지 않는다), 이 스펙은 차량 중화기(전차 포·미사일)가 "더 적은 대수로 잡는다"를 못 박는다:
--   차량 Units 대가 계속 쏘면 가장 단단한 상태의 괴수 6종도 Config.Monster.BalanceTarget.MaxSeconds 안에 잡히고, FewUnits 대로는 가장 약한 상태도 MinSeconds 안에 못 잡으며, 중화기 한 대 > 소총 인간 한 명.
-- 지속 DPS 는 Config.VehicleWeapons·Config.Combat(진영 배율)·Config.Projectile.BalanceTarget(명중률·대수)·Config.Monster 로 계산한다(VehicleWeapon.cycleDps). 값이 어긋나면 이 스펙이 알려 준다(조정은 Config).
return function(t)
	local expect = t.expect
	local MonsterStats = t.load("shared/Logic/MonsterStats")
	local Habitat = t.load("shared/Logic/Habitat")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local Monster = t.load("shared/Config/Monster")
	local Weapons = t.load("shared/Config/Weapons")
	local Combat = t.load("shared/Config/Combat")
	local Shop = t.load("shared/Config/Shop")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local ProjectileConfig = t.load("shared/Config/Projectile")
	local Habitats = t.load("shared/Data/Habitats")
	local Monsters = t.load("shared/Data/Unlocks/Monsters")
	local WeaponData = t.load("shared/Data/VehicleWeapons")
	local heavyWeapons = {}
	for _, id in WeaponData.List do
		if WeaponData.Info[id].Kind == "Heavy" then
			table.insert(heavyWeapons, id)
		end
	end
	local TableUtil = t.load("shared/Util/TableUtil")

	local function sortedMonsterIds(): { string }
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

	-- 한 상태(업그레이드 레벨·환경)의 괴수 능력치(5a 스펙과 같은 계산)
	local function statsOf(monsterConfig, def, levelMode, env)
		local levels = {}
		for upgradeId, upgrade in Shop.Upgrades do
			levels[upgradeId] = if levelMode == "Max" then upgrade.MaxLevel else 0
		end
		local multiplier = Habitat.environmentMultiplier(monsterConfig, def.Habitat, env)
		local stats, code = MonsterStats.compute(
			{ Config = monsterConfig, Upgrades = Shop.Upgrades },
			{ Family = def.Family, Habitat = def.Habitat, Tier = def.Tier, Levels = levels, EnvMultiplier = multiplier }
		)
		assert(stats ~= nil, tostring(code))
		return stats
	end

	-- 차량 한 대의 지속 DPS(괴수 대상): 한 발 폭발 피해(전량 반경 안 직격 가정) × 진영 배율 × 명중률, 탄창 한 바퀴 기준(재장전 포함)
	local function vehicleDps(weaponsConfig, balance, combat, weaponId)
		local cfg = weaponsConfig[weaponId]
		local versus = combat.VersusMultiplier[balance.Faction].Monster
		return VehicleWeapon.cycleDps(cfg, cfg.Projectile.ExplosionDamage * versus, balance.HitRatio[weaponId])
	end

	local function killSeconds(monsterConfig, def, levelMode, env, dps)
		local stats = statsOf(monsterConfig, def, levelMode, env)
		return MonsterStats.timeToKill(stats.MaxHealth, stats.RegenPerSecond, dps)
	end

	-- 목표를 어긴 곳을 문자열 목록으로 돌려준다(비어 있으면 통과). 설정들은 인자로 받아서 변이 설정도 시험할 수 있다.
	local function violations(monsterConfig, weaponsConfig, balance, combat)
		local target = monsterConfig.BalanceTarget
		local problems = {}
		for _, weaponId in heavyWeapons do
			local perUnit = vehicleDps(weaponsConfig, balance, combat, weaponId)
			for _, id in sortedMonsterIds() do
				local def = Monsters[id]
				-- 가장 약한 상태(업그레이드 0): FewUnits 대로는 어떤 환경에서도 MinSeconds 안에 못 잡는다
				for _, env in envsOf(def) do
					local few = killSeconds(monsterConfig, def, "Zero", env, perUnit * balance.FewUnits)
					if few <= target.MinSeconds then
						table.insert(
							problems,
							weaponId
								.. " "
								.. id
								.. " "
								.. env
								.. " "
								.. balance.FewUnits
								.. "대가 너무 빨리 잡음: "
								.. few
						)
					end
				end
				-- 가장 단단한 상태(업그레이드 최대, 바다형은 물): Units 대가 MaxSeconds 안에 잡아야 한다
				local sturdiest = killSeconds(monsterConfig, def, "Max", envsOf(def)[1], perUnit * balance.Units)
				if not (sturdiest <= target.MaxSeconds) then
					table.insert(
						problems,
						weaponId .. " " .. id .. " 업그레이드 최대가 너무 단단함: " .. sturdiest
					)
				end
			end
		end
		return problems
	end

	t.describe("차량 중화기 지속 DPS(탄창 한 바퀴, 재장전 포함)", function()
		t.test(
			"목표 설정이 올바르다: 모든 무기에 명중률이 있고 진영 배율 행이 있으며 대수는 소총 인원보다 적다",
			function()
				local balance = ProjectileConfig.BalanceTarget
				expect(balance.Units).toBeLessThan(Monster.BalanceTarget.Humans)
				expect(balance.FewUnits).toBeLessThan(balance.Units)
				expect(Combat.VersusMultiplier[balance.Faction].Monster).toBeGreaterThan(0)
				for _, weaponId in heavyWeapons do
					expect(balance.HitRatio[weaponId]).toBeGreaterThan(0)
					expect(vehicleDps(VehicleWeapons, balance, Combat, weaponId)).toBeGreaterThan(0)
				end
			end
		)

		t.test("중화기 한 대의 지속 DPS 는 소총 인간 한 명보다 크다", function()
			local balance = ProjectileConfig.BalanceTarget
			local rifleDps = MonsterStats.humanDps(Weapons[Monster.BalanceTarget.Weapon], Combat, Monster.BalanceTarget)
			for _, weaponId in heavyWeapons do
				expect(vehicleDps(VehicleWeapons, balance, Combat, weaponId)).toBeGreaterThan(rifleDps)
			end
		end)
	end)

	t.describe(
		"밸런스 목표: 중화기 차량 Units 대가 계속 쏘면 잡고, FewUnits 대로는 못 잡는다",
		function()
			t.test(
				"6종 모두 Units 대가 쏘면 가장 단단한 상태(업그레이드 최대·바다형은 물)도 MaxSeconds 안에 잡힌다",
				function()
					expect(#sortedMonsterIds()).toBe(6)
					local target = Monster.BalanceTarget
					local balance = ProjectileConfig.BalanceTarget
					for _, weaponId in heavyWeapons do
						local perUnit = vehicleDps(VehicleWeapons, balance, Combat, weaponId)
						for _, id in sortedMonsterIds() do
							local def = Monsters[id]
							local seconds = killSeconds(Monster, def, "Max", envsOf(def)[1], perUnit * balance.Units)
							expect(seconds).toBeLessThanOrEqual(target.MaxSeconds)
						end
					end
				end
			)

			t.test(
				"FewUnits 대로는 6종 모두 가장 약한 상태(업그레이드 0)도 MinSeconds 안에 못 잡는다(환경 무관)",
				function()
					local target = Monster.BalanceTarget
					local balance = ProjectileConfig.BalanceTarget
					for _, weaponId in heavyWeapons do
						local perUnit = vehicleDps(VehicleWeapons, balance, Combat, weaponId)
						for _, id in sortedMonsterIds() do
							local def = Monsters[id]
							for _, env in envsOf(def) do
								expect(killSeconds(Monster, def, "Zero", env, perUnit * balance.FewUnits)).toBeGreaterThan(
									target.MinSeconds
								)
							end
						end
					end
				end
			)

			t.test(
				"위반 목록 전체가 비어 있다(어긋난 곳이 있으면 어디인지 문자열로 알려 준다)",
				function()
					expect(violations(Monster, VehicleWeapons, ProjectileConfig.BalanceTarget, Combat)).toEqual({})
				end
			)

			t.test("재생이 중화기 DPS 를 넘으면 아무도 못 잡는다(math.huge)", function()
				local perUnit = vehicleDps(VehicleWeapons, ProjectileConfig.BalanceTarget, Combat, "VWpn_Missile_T1")
				local config = TableUtil.deepCopy(Monster)
				config.Family.Bio.RegenPerSecond = perUnit * ProjectileConfig.BalanceTarget.Units * 2
				expect(
					killSeconds(
						config,
						Monsters.Bio_Land_T1,
						"Zero",
						Habitat.Env.Neutral,
						perUnit * ProjectileConfig.BalanceTarget.Units
					)
				).toBe(math.huge)
			end)
		end
	)

	t.describe(
		"설정을 망가뜨리면 스펙이 실패로 잡는다(밸런스 검사 자체가 살아 있다)",
		function()
			local function mutatedWeapons(change)
				local copy = TableUtil.deepCopy(VehicleWeapons)
				change(copy)
				return copy
			end

			t.test("폭발 피해가 너무 약하면(1/20) Units 대로도 못 잡는다", function()
				local weak = mutatedWeapons(function(weapons)
					for _, cfg in weapons do
						cfg.Projectile.ExplosionDamage = cfg.Projectile.ExplosionDamage / 20
					end
				end)
				expect(#violations(Monster, weak, ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(0)
			end)

			t.test("폭발 피해가 너무 세면(20배) FewUnits 대로 너무 빨리 잡는다", function()
				local strong = mutatedWeapons(function(weapons)
					for _, cfg in weapons do
						cfg.Projectile.ExplosionDamage = cfg.Projectile.ExplosionDamage * 20
					end
				end)
				expect(#violations(Monster, strong, ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(0)
			end)

			t.test("FewUnits 를 Units 와 같게 하면 소수 대수 규칙이 깨져 실패로 잡힌다", function()
				local balance = TableUtil.deepCopy(ProjectileConfig.BalanceTarget)
				balance.FewUnits = balance.Units
				expect(#violations(Monster, VehicleWeapons, balance, Combat)).toBeGreaterThan(0)
			end)

			t.test("괴수 체력이 너무 높거나 낮으면 실패로 잡힌다", function()
				local tough = TableUtil.deepCopy(Monster)
				tough.Family.Bio.MaxHealth = Monster.Family.Bio.MaxHealth * 50
				expect(#violations(tough, VehicleWeapons, ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(0)
				local weak = TableUtil.deepCopy(Monster)
				weak.Family.NonBio.MaxHealth = 1000
				expect(#violations(weak, VehicleWeapons, ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(0)
			end)

			t.test(
				"명중률을 0.01 로 낮추면(사실상 못 맞힘) 잡을 수 없어 실패로 잡힌다",
				function()
					local balance = TableUtil.deepCopy(ProjectileConfig.BalanceTarget)
					for weaponId in balance.HitRatio do
						balance.HitRatio[weaponId] = 0.01
					end
					expect(#violations(Monster, VehicleWeapons, balance, Combat)).toBeGreaterThan(0)
				end
			)

			t.test("진영 배율이 0 이면(피해 0) 실패로 잡힌다", function()
				local combat = TableUtil.deepCopy(Combat)
				combat.VersusMultiplier.Military.Monster = 0
				expect(#violations(Monster, VehicleWeapons, ProjectileConfig.BalanceTarget, combat)).toBeGreaterThan(0)
			end)
		end
	)
end
