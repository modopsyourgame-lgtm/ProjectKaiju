--!nonstrict
-- 7a단계 ship-logic: 함포 밸런스. 사양: "괴수는 체력이 매우 높고 재생도 있어서 인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는다."
-- 이 사양을 깨지 않고 함선 무장이 기여한다: 함포 3종 각각은 소총 1명보다 강하고, 구축함 + 전함 편대(각 FLEET_DESTROYERS·FLEET_BATTLESHIPS 척)의 지속 DPS 합이 가장 단단한 괴수를
-- Config.Monster.BalanceTarget.MaxSeconds 안에 잡으며, 함선 Config.Projectile.BalanceTarget.FewUnits 척으로는 가장 약한 괴수도 MinSeconds 안에 못 잡는다.
-- 지속 DPS 는 Config.VehicleWeapons·Config.Combat·Config.Projectile.BalanceTarget·Config.Monster 로 계산한다(VehicleWeapon.cycleDps). 5a 소총(monsterstats_balance)·6b 중화기(heavy_balance)·6c 항공(air_balance) 스펙은 그대로 통과해야 한다(여기서 건드리지 않는다).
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
	local VehicleData = t.load("shared/Data/Vehicles")
	local Names = t.load("shared/Names")
	local TableUtil = t.load("shared/Util/TableUtil")

	-- 편대 구성(이 스펙의 시나리오 값 — 게임플레이 설정이 아니다)
	local FLEET_DESTROYERS, FLEET_BATTLESHIPS = 3, 3

	local DESTROYER_WEAPONS = { Names.VehicleWeapon.NavalGun, Names.VehicleWeapon.ShipMissile }
	local BATTLESHIP_WEAPONS = { Names.VehicleWeapon.HeavyNavalGun, Names.VehicleWeapon.NavalGun }
	local SHIP_WEAPONS =
		{ Names.VehicleWeapon.NavalGun, Names.VehicleWeapon.HeavyNavalGun, Names.VehicleWeapon.ShipMissile }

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

	-- 무기 하나의 지속 DPS(괴수 대상): 한 발 폭발 피해(전량 반경 안 직격 가정) × 진영 배율 × 명중률, 탄창 한 바퀴 기준(재장전 포함)
	local function weaponDps(weaponsConfig, balance, combat, weaponId)
		local cfg = weaponsConfig[weaponId]
		local versus = combat.VersusMultiplier[balance.Faction].Monster
		return VehicleWeapon.cycleDps(cfg, cfg.Projectile.ExplosionDamage * versus, balance.HitRatio[weaponId])
	end

	local function weakest(weaponsConfig, balance, combat, weaponIds)
		local result = math.huge
		for _, id in weaponIds do
			result = math.min(result, weaponDps(weaponsConfig, balance, combat, id))
		end
		return result
	end

	local function strongest(weaponsConfig, balance, combat, weaponIds)
		local result = 0
		for _, id in weaponIds do
			result = math.max(result, weaponDps(weaponsConfig, balance, combat, id))
		end
		return result
	end

	local function killSeconds(monsterConfig, def, levelMode, env, dps)
		local stats = statsOf(monsterConfig, def, levelMode, env)
		return MonsterStats.timeToKill(stats.MaxHealth, stats.RegenPerSecond, dps)
	end

	-- 편대의 합산 DPS. 보수적(편대원이 약한 쪽 무기를 쓴다) = 잡을 수 있는가 / 낙관적(강한 쪽을 쓴다) = 가장 단단한 상태를 너무 빨리(MinSeconds 이하) 잡지 않는가
	local function fleetDps(weaponsConfig, balance, combat, pick)
		return FLEET_DESTROYERS * pick(weaponsConfig, balance, combat, DESTROYER_WEAPONS)
			+ FLEET_BATTLESHIPS * pick(weaponsConfig, balance, combat, BATTLESHIP_WEAPONS)
	end

	-- 목표를 어긴 곳의 목록(비어 있으면 통과). 설정은 인자로 받아 변이 설정도 시험할 수 있다.
	local function violations(monsterConfig, weaponsConfig, balance, combat)
		local target = monsterConfig.BalanceTarget
		local problems = {}
		local fleetWorst = fleetDps(weaponsConfig, balance, combat, weakest)
		local fewBest = strongest(weaponsConfig, balance, combat, SHIP_WEAPONS) * balance.FewUnits
		for _, id in sortedMonsterIds() do
			local def = Monsters[id]
			local sturdiest = killSeconds(monsterConfig, def, "Max", envsOf(def)[1], fleetWorst)
			if not (sturdiest <= target.MaxSeconds) then
				table.insert(problems, id .. " 함선 편대가 가장 단단한 상태를 못 잡음: " .. sturdiest)
			end
			for _, env in envsOf(def) do
				local few = killSeconds(monsterConfig, def, "Zero", env, fewBest)
				if few <= target.MinSeconds then
					table.insert(
						problems,
						id .. " " .. env .. " 함선 " .. balance.FewUnits .. "척이 너무 빨리 잡음: " .. few
					)
				end
			end
		end
		return problems
	end

	t.describe("함포 3종의 지속 DPS(탄창 한 바퀴, 재장전 포함)", function()
		t.test(
			"함선 무기 3종은 구축함·전함 슬롯 구성과 일치하고 모두 명중률이 있다(항모는 무기 없음)",
			function()
				local balance = ProjectileConfig.BalanceTarget
				for _, id in SHIP_WEAPONS do
					expect(balance.HitRatio[id]).toBeGreaterThan(0)
					expect(weaponDps(VehicleWeapons, balance, Combat, id)).toBeGreaterThan(0)
				end
				local function slots(vehicleId)
					local list = {}
					for _, slot in VehicleData.Info[vehicleId].Weapons do
						table.insert(list, slot.WeaponId)
					end
					return list
				end
				expect(slots(Names.Item.Mil_Destroyer_T1)).toEqual(DESTROYER_WEAPONS)
				expect(slots(Names.Item.Mil_Battleship_T1)).toEqual(BATTLESHIP_WEAPONS)
				expect(VehicleData.Info[Names.Item.Mil_Carrier_T1].Weapons).toBeNil()
			end
		)

		t.test("함포 하나하나가 소총 인간 한 명보다 강하다(지속 DPS)", function()
			local balance = ProjectileConfig.BalanceTarget
			local rifleDps = MonsterStats.humanDps(Weapons[Monster.BalanceTarget.Weapon], Combat, Monster.BalanceTarget)
			for _, id in SHIP_WEAPONS do
				expect(weaponDps(VehicleWeapons, balance, Combat, id)).toBeGreaterThan(rifleDps)
			end
		end)

		t.test(
			"함선 한 척(두 슬롯 중 약한 쪽)도 소총 인원(Humans)보다 훨씬 적은 인원으로 환산된다(1명보다 강하고 수십 명 몫은 아니다)",
			function()
				local balance = ProjectileConfig.BalanceTarget
				local rifleDps =
					MonsterStats.humanDps(Weapons[Monster.BalanceTarget.Weapon], Combat, Monster.BalanceTarget)
				for _, group in { DESTROYER_WEAPONS, BATTLESHIP_WEAPONS } do
					local equivalentHumans = weakest(VehicleWeapons, balance, Combat, group) / rifleDps
					expect(equivalentHumans).toBeGreaterThan(1)
					expect(equivalentHumans).toBeLessThan(Monster.BalanceTarget.Humans)
				end
			end
		)
	end)

	t.describe("함선 편대 밸런스: 잡을 수 있고, 함선 소수로는 못 잡는다", function()
		t.test(
			"구축함·전함 각 3척(모두 약한 무기)이 6종 모두 가장 단단한 상태를 MaxSeconds 안에 잡는다",
			function()
				local balance = ProjectileConfig.BalanceTarget
				local dps = fleetDps(VehicleWeapons, balance, Combat, weakest)
				local target = Monster.BalanceTarget
				expect(#sortedMonsterIds()).toBe(6)
				for _, id in sortedMonsterIds() do
					local def = Monsters[id]
					expect(killSeconds(Monster, def, "Max", envsOf(def)[1], dps)).toBeLessThanOrEqual(target.MaxSeconds)
				end
			end
		)

		t.test(
			"함선 FewUnits 척(가장 강한 함포)으로는 6종 모두 가장 약한 상태도 MinSeconds 안에 못 잡는다(환경 무관)",
			function()
				local balance = ProjectileConfig.BalanceTarget
				local perUnit = strongest(VehicleWeapons, balance, Combat, SHIP_WEAPONS)
				local target = Monster.BalanceTarget
				for _, id in sortedMonsterIds() do
					local def = Monsters[id]
					for _, env in envsOf(def) do
						expect(killSeconds(Monster, def, "Zero", env, perUnit * balance.FewUnits)).toBeGreaterThan(
							target.MinSeconds
						)
					end
				end
			end
		)

		t.test(
			"편대(각 3척, 가장 강한 무기)는 Units 척 이내이고, 가장 단단한 상태를 MinSeconds 보다 오래 MaxSeconds 안에 잡는다",
			function()
				local balance = ProjectileConfig.BalanceTarget
				local dps = fleetDps(VehicleWeapons, balance, Combat, strongest)
				local target = Monster.BalanceTarget
				expect(FLEET_DESTROYERS + FLEET_BATTLESHIPS).toBeLessThanOrEqual(balance.Units)
				for _, id in sortedMonsterIds() do
					local def = Monsters[id]
					for _, env in envsOf(def) do
						local seconds = killSeconds(Monster, def, "Max", env, dps)
						expect(seconds).toBeGreaterThan(target.MinSeconds)
						expect(seconds).toBeLessThanOrEqual(target.MaxSeconds)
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

		t.test("재생이 편대 DPS 를 넘으면 아무도 못 잡는다(math.huge)", function()
			local balance = ProjectileConfig.BalanceTarget
			local dps = fleetDps(VehicleWeapons, balance, Combat, weakest)
			local config = TableUtil.deepCopy(Monster)
			config.Family.Bio.RegenPerSecond = dps * 2
			expect(killSeconds(config, Monsters.Bio_Land_T1, "Zero", Habitat.Env.Neutral, dps)).toBe(math.huge)
		end)
	end)

	t.describe(
		"설정을 망가뜨리면 스펙이 실패로 잡는다(밸런스 검사 자체가 살아 있다)",
		function()
			local function mutatedWeapons(factor)
				local copy = TableUtil.deepCopy(VehicleWeapons)
				for _, id in SHIP_WEAPONS do
					copy[id].Projectile.ExplosionDamage = copy[id].Projectile.ExplosionDamage * factor
				end
				return copy
			end

			t.test(
				"함포 폭발 피해가 너무 약하면(1/20) 편대가 가장 단단한 상태를 못 잡는다",
				function()
					expect(#violations(Monster, mutatedWeapons(1 / 20), ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(
						0
					)
				end
			)

			t.test(
				"함포 폭발 피해가 너무 세면(20배) 함선 FewUnits 척이 너무 빨리 잡는다",
				function()
					expect(#violations(Monster, mutatedWeapons(20), ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(
						0
					)
				end
			)

			t.test("함포 명중률이 0.01 이면 못 잡고, 진영 배율이 0 이면 못 잡는다", function()
				local balance = TableUtil.deepCopy(ProjectileConfig.BalanceTarget)
				for _, id in SHIP_WEAPONS do
					balance.HitRatio[id] = 0.01
				end
				expect(#violations(Monster, VehicleWeapons, balance, Combat)).toBeGreaterThan(0)
				local combat = TableUtil.deepCopy(Combat)
				combat.VersusMultiplier.Military.Monster = 0
				expect(#violations(Monster, VehicleWeapons, ProjectileConfig.BalanceTarget, combat)).toBeGreaterThan(0)
			end)

			t.test(
				"함포 발사 속도·재장전을 부풀려 DPS 가 뻥튀기되면(재장전 0·30배 연사) 너무 빨리 잡는다",
				function()
					local copy = TableUtil.deepCopy(VehicleWeapons)
					for _, id in SHIP_WEAPONS do
						copy[id].ReloadTime = 0
						copy[id].RoundsPerMinute = copy[id].RoundsPerMinute * 30
					end
					expect(#violations(Monster, copy, ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(0)
				end
			)

			t.test("괴수 체력이 너무 높거나 낮으면 실패로 잡힌다", function()
				local tough = TableUtil.deepCopy(Monster)
				tough.Family.Bio.MaxHealth = Monster.Family.Bio.MaxHealth * 50
				expect(#violations(tough, VehicleWeapons, ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(0)
				local weak = TableUtil.deepCopy(Monster)
				weak.Family.NonBio.MaxHealth = 1000
				expect(#violations(weak, VehicleWeapons, ProjectileConfig.BalanceTarget, Combat)).toBeGreaterThan(0)
			end)
		end
	)
end
