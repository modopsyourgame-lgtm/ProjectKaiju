--!nonstrict
-- 5a단계 monster-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   MonsterStats : 업그레이드 효과 무시 / 최대 레벨로 자르기 삭제 / 환경 배율 무시
--   Habitat      : 물/육지 판정 반전 / 맵 모름 = 중립 삭제 / 드레인 삭제 / 드레인 따라잡기(폭주) / 재생 지연 무시 / 피격 감지 삭제 / 재생 MaxStep 무시 / 체력 비율 유지 삭제 / 살아 있으면 최소 1 삭제
--   MonsterMelee : 부채꼴 각도 무시 / CleaveCap 무시 / 쿨다운 허용 오차 방향 반전 / 수직 범위 무시 / 사거리에 대상 반경 더하기 삭제 / 겹침 통과 삭제 / Id 동률 정렬 반전
--   MonsterSelectState : 해금 검사 삭제 / 진영 검사 삭제 / 괴수 상품 검사 삭제 / Same 판정 삭제
--   MonsterHudState    : 전투 HUD 숨김 삭제 / 쿨다운 경계(>=) 변경
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Config = t.load("shared/Config/Monster")
	local Shop = t.load("shared/Config/Shop")
	local Registry = t.load("shared/Data/Habitats")
	local Catalog = t.load("shared/Logic/Catalog")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Factions = t.load("shared/Data/Factions")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local LOGIC = "src/shared/Logic/"
	local catalog = assert(Catalog.build({
		Monsters = TableUtil.deepCopy(MonstersData),
		Military = TableUtil.deepCopy(MilitaryData),
		Civilian = TableUtil.deepCopy(CivilianData),
	}, Factions, TableUtil.deepCopy(Shop.Prices)))

	local function near(a, b)
		return math.abs(a - b) < 1e-6
	end

	local function sameList(a, b)
		if #a ~= #b then
			return false
		end
		for index, value in a do
			if b[index] ~= value then
				return false
			end
		end
		return true
	end

	local function ids(list)
		local result = {}
		for _, entry in list do
			table.insert(result, entry.Id)
		end
		return result
	end

	----------------------------------------------------------------------
	-- 검사 모음 (이름 → 함수(모듈) → 규칙이 지켜지면 true)
	----------------------------------------------------------------------
	-- 튜닝 대상 값(Config)은 리터럴로 쓰지 않고 Config 에서 계산한다(값을 조정해도 시험이 깨지지 않게).
	-- 환경 배율(ENV_*)은 시험이 주입하는 입력값이라 Config 와 무관하다.
	local ctx = { Config = Config, Upgrades = Shop.Upgrades }
	local BIO_HEALTH = Config.Family.Bio.MaxHealth -- 생물형 육지 Tier 1 의 기본 체력(Tier·Habitat.Land 배율을 곱해서 쓴다)
	local function baseHealth(habitatId)
		return BIO_HEALTH * Config.Tier[1].MaxHealth * Config.Habitat[habitatId].MaxHealth
	end
	local LEVEL_MID = math.min(5, Shop.Upgrades.MaxHealth.MaxLevel) -- 최대 레벨 아래의 임의 레벨
	local ENV_HEALTH, ENV_ATTACK_RATE = 1.4, 2
	local statsChecks = {
		["업그레이드 레벨당 선형 효과"] = function(M)
			local stats =
				M.compute(ctx, { Family = "Bio", Habitat = "Land", Tier = 1, Levels = { MaxHealth = LEVEL_MID } })
			return near(stats.MaxHealth, baseHealth("Land") * (1 + Config.UpgradeEffect.MaxHealth.PerLevel * LEVEL_MID))
		end,
		["업그레이드 레벨은 최대 레벨로 자른다"] = function(M)
			local stats = M.compute(ctx, {
				Family = "Bio",
				Habitat = "Land",
				Tier = 1,
				Levels = { MaxHealth = Shop.Upgrades.MaxHealth.MaxLevel + 999 },
			})
			return near(
				stats.MaxHealth,
				baseHealth("Land") * (1 + Config.UpgradeEffect.MaxHealth.PerLevel * Shop.Upgrades.MaxHealth.MaxLevel)
			)
		end,
		["환경 배율이 곱해진다"] = function(M)
			local stats = M.compute(ctx, {
				Family = "Bio",
				Habitat = "Sea",
				Tier = 1,
				EnvMultiplier = { MaxHealth = ENV_HEALTH, AttackRate = ENV_ATTACK_RATE },
			})
			local baseRate = Config.Tier[1].AttackRate * Config.Habitat.Sea.AttackRate
			return near(stats.MaxHealth, baseHealth("Sea") * ENV_HEALTH)
				and near(stats.AttackCooldown, Config.Family.Bio.AttackCooldown / (baseRate * ENV_ATTACK_RATE))
		end,
	}

	local DRAIN_NOW = 100
	local habitatChecks = {
		["항행 가능 = Water, 아니면 Land"] = function(M)
			return M.environment(Registry, "Sea", true, true) == "Water"
				and M.environment(Registry, "Sea", true, false) == "Land"
		end,
		["맵 정보를 모르면 Neutral"] = function(M)
			return M.environment(Registry, "Sea", false, false) == "Neutral"
		end,
		["드레인: Interval 뒤 최대 체력 × Fraction"] = function(M)
			local rules = Config.Environment.Sea
			local state = M.drainStep(Config, M.newDrainState(), "Sea", "Land", BIO_HEALTH, DRAIN_NOW)
			local _, amount = M.drainStep(Config, state, "Sea", "Land", BIO_HEALTH, DRAIN_NOW + rules.DrainInterval)
			return near(amount, BIO_HEALTH * rules.DrainFraction)
		end,
		["드레인: 서버가 멈췄다 돌아와도 한 번에 한 번"] = function(M)
			local rules = Config.Environment.Sea
			local state = M.drainStep(Config, M.newDrainState(), "Sea", "Land", BIO_HEALTH, DRAIN_NOW)
			local later = DRAIN_NOW + 1000 * rules.DrainInterval
			local after, first = M.drainStep(Config, state, "Sea", "Land", BIO_HEALTH, later)
			local _, second = M.drainStep(Config, after, "Sea", "Land", BIO_HEALTH, later)
			return first > 0 and second == 0
		end,
		["재생: 피격 뒤 Delay 가 지나야 회복"] = function(M)
			local delayed = { Regen = { Delay = 3, TickInterval = 0.25, MaxStep = 1 } }
			local hit = M.regenStep(delayed, M.newRegenState(1000, 0), 800, 1000, 100, 10)
			local noted = M.noteHealth(hit, 800)
			local _, early = M.regenStep(delayed, noted, 800, 1000, 100, 11)
			local _, late = M.regenStep(delayed, M.noteHealth(noted, 800), 800, 1000, 100, 13)
			return early == 0 and late > 0
		end,
		["재생: 한 틱의 경과 시간은 MaxStep 이 상한"] = function(M)
			local config = { Regen = { Delay = 0, TickInterval = 0.25, MaxStep = 1 } }
			local _, amount = M.regenStep(config, M.newRegenState(500, 0), 500, 1000, 100, 500)
			return near(amount, 100)
		end,
		["체력 비율 유지"] = function(M)
			return near(M.rescaleHealth(1000, 1400, 500), 700) and near(M.rescaleHealth(1400, 1000, 700), 500)
		end,
		["살아 있으면 최소 1"] = function(M)
			return M.rescaleHealth(100000, 10, 1) == 1 and M.rescaleHealth(1000, 1400, 0) == 0
		end,
	}

	local ORIGIN = { x = 0, y = 0, z = 0 }
	local FORWARD = { x = 0, y = 0, z = -1 }
	local meleeCfg = {
		Range = 30,
		AngleDegrees = 90,
		CleaveCap = 3,
		VerticalReach = 10,
		TargetRadius = 2,
		CooldownTolerance = 0.2,
		DirectionLengthTolerance = 0.05,
		MinHorizontal = 0.01,
	}
	local function cand(id, x, y, z, radius)
		return { Id = id, Position = { x = x, y = y, z = z }, Radius = radius }
	end
	local function pick(M, candidates, cfg)
		return ids(M.selectTargets(cfg or meleeCfg, 30, ORIGIN, FORWARD, candidates))
	end
	local meleeChecks = {
		["부채꼴: 반각 밖은 맞지 않는다"] = function(M)
			return sameList(
				pick(M, { cand("in", 10, 0, -10), cand("out", 15, 0, -10), cand("side", 10, 0, 0) }),
				{ "in" }
			)
		end,
		["CleaveCap 개까지만"] = function(M)
			local many = {}
			for index = 1, 6 do
				table.insert(many, cand("t" .. index, 0, 0, -3 * index))
			end
			return sameList(pick(M, many), { "t1", "t2", "t3" })
		end,
		["쿨다운 허용 오차는 더 일찍 받는다(1 - 허용)"] = function(M)
			local early = M.tryAttack({ LastAttackAt = 100 }, 101.6, 2, 0.2)
			local tooEarly = M.tryAttack({ LastAttackAt = 100 }, 101.59, 2, 0.2)
			return early == "Ok" and tooEarly == "TooSoon"
		end,
		["수직 범위(VerticalReach) 밖은 맞지 않는다"] = function(M)
			return sameList(pick(M, { cand("high", 0, 10.5, -5), cand("ok", 0, 9, -5) }), { "ok" })
		end,
		["사거리에 대상 반경이 더해진다"] = function(M)
			return sameList(pick(M, { cand("big", 0, 0, -40, 10), cand("small", 0, 0, -40) }), { "big" })
		end,
		["몸이 겹치면 각도와 무관하게 맞는다"] = function(M)
			return sameList(pick(M, { cand("behindClose", 0, 0, 1.5) }), { "behindClose" })
		end,
		["거리가 같으면 Id 사전순"] = function(M)
			return sameList(pick(M, { cand("b", 0, 0, -10), cand("a", 0, 0, -10) }), { "a", "b" })
		end,
	}

	local function decide(M, overrides)
		local input = { Faction = "Monster", MonsterId = "Bio_Sea_T1", Unlocked = true, Current = "Bio_Land_T1" }
		for key, value in overrides do
			input[key] = value
		end
		return M.decide(catalog, "Monster", Catalog.MAX_ID_LENGTH, input)
	end
	local selectChecks = {
		["해금하지 않은 괴수는 NotUnlocked"] = function(M)
			return decide(M, { MonsterId = "NonBio_Sea_T1", Unlocked = false }) == "NotUnlocked"
		end,
		["괴수 진영이 아니면 WrongFaction"] = function(M)
			return decide(M, { Faction = "Military" }) == "WrongFaction"
		end,
		["괴수 상품이 아니면 NotFound"] = function(M)
			return decide(M, { MonsterId = "Mil_Tank_T1" }) == "NotFound"
		end,
		["이미 선택한 괴수는 Same"] = function(M)
			return decide(M, { MonsterId = "Bio_Land_T1" }) == "Same" and decide(M, {}) == "Ok"
		end,
	}

	local hudChecks = {
		["괴수 진영이면 전투 HUD 를 숨긴다"] = function(M)
			return M.shouldHideCombatHud("Monster", "Monster") == true
				and M.shouldHideCombatHud("Military", "Monster") == false
		end,
		["쿨다운은 경계(>=)부터 준비"] = function(M)
			return M.attackReady(11.5, 10, 1.5) == true and M.attackReady(11.49, 10, 1.5) == false
		end,
	}

	local GROUPS = {
		{ Module = "MonsterStats", Checks = statsChecks },
		{ Module = "Habitat", Checks = habitatChecks },
		{ Module = "MonsterMelee", Checks = meleeChecks },
		{ Module = "MonsterSelectState", Checks = selectChecks },
		{ Module = "MonsterHudState", Checks = hudChecks },
	}

	-- 변이 목록: 모듈, 바꿀 문자열(소스에 정확히 한 번), 바꾼 문자열, 이 변이가 잡혀야 하는 검사
	local MUTATIONS = {
		{
			"MonsterStats",
			"UNIT + perLevel * clampLevel(level, maxLevel)",
			"UNIT",
			"업그레이드 레벨당 선형 효과",
		},
		{
			"MonsterStats",
			"math.max(0, math.min(maxLevel, math.floor(level)))",
			"math.max(0, math.floor(level))",
			"업그레이드 레벨은 최대 레벨로 자른다",
		},
		{ "MonsterStats", '* factor(env, stat, "EnvMultiplier")', "* UNIT", "환경 배율이 곱해진다" },
		{ "Habitat", "	if navigable then", "	if not navigable then", "항행 가능 = Water, 아니면 Land" },
		{
			"Habitat",
			"if not info.WaterDependent or not mapKnown then",
			"if not info.WaterDependent then",
			"맵 정보를 모르면 Neutral",
		},
		{ "Habitat", "}, maxHealth * fraction", "}, 0", "드레인: Interval 뒤 최대 체력 × Fraction" },
		{
			"Habitat",
			"return { Since = since, Next = now + interval }, maxHealth",
			"return { Since = since, Next = nextAt + interval }, maxHealth",
			"드레인: 서버가 멈췄다 돌아와도 한 번에 한 번",
		},
		{
			"Habitat",
			"if now - lastHitAt < regen.Delay then",
			"if false then",
			"재생: 피격 뒤 Delay 가 지나야 회복",
		},
		{
			"Habitat",
			"if health < state.LastHealth then",
			"if false then",
			"재생: 피격 뒤 Delay 가 지나야 회복",
		},
		{
			"Habitat",
			"math.min(elapsed, regen.MaxStep)",
			"elapsed",
			"재생: 한 틱의 경과 시간은 MaxStep 이 상한",
		},
		{ "Habitat", "local scaled = health / oldMax * newMax", "local scaled = health", "체력 비율 유지" },
		{ "Habitat", "math.max(floorValue, scaled)", "scaled", "살아 있으면 최소 1" },
		{
			"MonsterMelee",
			"inside = math.deg(math.acos(cosine)) <= halfAngle + EPSILON",
			"inside = true",
			"부채꼴: 반각 밖은 맞지 않는다",
		},
		{
			"MonsterMelee",
			"math.min(#entries, math.max(0, math.floor(melee.CleaveCap)))",
			"#entries",
			"CleaveCap 개까지만",
		},
		{
			"MonsterMelee",
			"cooldown * (1 - allowed)",
			"cooldown * (1 + allowed)",
			"쿨다운 허용 오차는 더 일찍 받는다(1 - 허용)",
		},
		{
			"MonsterMelee",
			"and math.abs(dy) <= melee.VerticalReach",
			"",
			"수직 범위(VerticalReach) 밖은 맞지 않는다",
		},
		{
			"MonsterMelee",
			"distance <= range + (radius :: number)",
			"distance <= range",
			"사거리에 대상 반경이 더해진다",
		},
		{
			"MonsterMelee",
			"if inside and distance > (radius :: number) then",
			"if inside then",
			"몸이 겹치면 각도와 무관하게 맞는다",
		},
		{
			"MonsterMelee",
			"return a.Candidate.Id < b.Candidate.Id",
			"return a.Candidate.Id > b.Candidate.Id",
			"거리가 같으면 Id 사전순",
		},
		{
			"MonsterSelectState",
			"if input.Unlocked ~= true then",
			"if false then",
			"해금하지 않은 괴수는 NotUnlocked",
		},
		{
			"MonsterSelectState",
			"if input.Faction ~= monsterFaction then",
			"if false then",
			"괴수 진영이 아니면 WrongFaction",
		},
		{
			"MonsterSelectState",
			"item.Kind ~= MONSTER_KIND or item.Faction ~= monsterFaction then",
			"false then",
			"괴수 상품이 아니면 NotFound",
		},
		{ "MonsterSelectState", "if input.Current == id then", "if false then", "이미 선택한 괴수는 Same" },
		{
			"MonsterHudState",
			"return faction ~= nil and faction == monsterFaction",
			"return false",
			"괴수 진영이면 전투 HUD 를 숨긴다",
		},
		{
			"MonsterHudState",
			"return now - lastAttackAt >= cooldown",
			"return now - lastAttackAt > cooldown",
			"쿨다운은 경계(>=)부터 준비",
		},
	}

	local function checksOf(moduleName)
		for _, group in GROUPS do
			if group.Module == moduleName then
				return group.Checks
			end
		end
		error("모듈 없음: " .. moduleName)
	end

	-- 검사가 통과(true)하면 true, false 이거나 오류로 죽으면 false
	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	t.describe("변이 시험: 원본은 모든 검사를 통과한다", function()
		for _, group in GROUPS do
			t.test(group.Module .. " 원본이 자기 검사를 전부 통과", function()
				local original = Mutate.original(LOGIC .. group.Module .. ".luau")
				for name, check in group.Checks do
					expect(passes(check, original)).toBe(true)
					if not passes(check, original) then
						error("원본이 검사를 통과하지 못함: " .. name)
					end
				end
			end)
		end
	end)

	t.describe("변이 시험: 핵심 줄을 망가뜨리면 해당 규칙 검사가 실패한다", function()
		for _, mutation in MUTATIONS do
			local moduleName, find, replace, checkName = mutation[1], mutation[2], mutation[3], mutation[4]
			t.test(moduleName .. " 변이 [" .. checkName .. "]: " .. string.sub(find, 1, 40), function()
				local mutant = Mutate.load(LOGIC .. moduleName .. ".luau", find, replace)
				local check = checksOf(moduleName)[checkName]
				expect(check ~= nil).toBe(true)
				expect(passes(check, mutant)).toBe(false)
			end)
		end
	end)
end
