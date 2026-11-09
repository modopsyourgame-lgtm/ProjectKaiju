--!strict
-- [순수] 포인트 적립 규칙. 설정(Config.Points)·진영 목록(Data/Factions)·피아 판정 결과는 인자로 받는다. 프로필은 건드리지 않는다
-- (프로필 변경은 PointsService 가 DataService.mutate 안에서 ProfileSchema.creditPoints 로 한다). 계약: docs/stages/stage-2a.md §3.6.
--
-- 사양: "괴수: 인간을 처치하면 포인트. 군대와 민간인: 적에게 준 데미지에 비례해 포인트." + D-008: 인간↔인간은 Config 배율(기본 0).
-- isEnemy 는 호출자(PointsService)가 RelationService.isEnemy 로 얻어 넘긴다(자기 자신이면 false).
-- 이 모듈의 모든 보상은 "0 이상의 유한한 수"다: 설정이 망가져도(NaN·음수·무한대) 잔액이 줄거나 폭주하지 않게 0 으로 본다.

local Points = {}

export type Config = {
	MaxBalance: number,
	KillReward: { [string]: number },
	DamageRate: { [string]: number },
	NonEnemyMultiplier: number,
	MaxDamagePerAward: number,
}

export type Registry = { List: { string }, Info: { [string]: { Group: string } } } -- Data/Factions

-- Data/Factions.Info[진영].Group 의 "인간" 값(Logic/FactionRules.Group.Human 과 같은 문자열). 순수 모듈끼리는 require 할 수 없어서
-- 같은 문자열을 따로 두고, tests/unit/data/stage2a_consistency.spec 가 두 값이 같은지 검사한다.
local HUMAN_GROUP = "Human"

-- 소수 잔여분 누적에서 부동소수 오차를 흡수하는 허용치. 0.1 을 10번 더하면 0.9999999999999999 가 되는 것처럼 정수 경계 바로 아래로
-- 떨어진 값이 한 칸 늦게 지급되지 않게 한다(게임플레이 수치가 아니라 부동소수 보정이라 Config 에 두지 않는다).
local CARRY_EPSILON = 1e-9

-- NaN 이나 ±무한대가 아닌 숫자인가
local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 비정상 숫자(NaN·무한대·음수·숫자 아님)는 0, 정상이면 min(value, max). max 가 NaN 이면 value 만 0 이상으로 제한.
-- 결과는 항상 0 이상이다(max 가 음수여도 음수를 돌려주지 않는다 — 잔액을 줄이는 값이 지급 경로에 들어가면 안 된다).
function Points.sanitizeAmount(value: any, max: number): number
	if not isFiniteNumber(value) or value < 0 then
		return 0
	end
	local amount = value :: number
	if type(max) ~= "number" or max ~= max then
		return math.max(0, amount)
	end
	return math.max(0, math.min(amount, max))
end

-- 설정 표(진영 → 수치)에서 그 진영의 값을 0 이상의 유한한 수로 꺼낸다. 표가 없거나 진영이 nil/없음/비정상 값이면 0.
local function rateFor(map: any, faction: string?): number
	if faction == nil or type(map) ~= "table" then
		return 0
	end
	return Points.sanitizeAmount((map :: { [string]: any })[faction], math.huge)
end

-- 곱셈 결과가 넘쳐 무한대가 되면(설정 실수) 지급하지 않는다
local function finiteOrZero(value: number): number
	if value ~= value or value == math.huge then
		return 0
	end
	return value
end

-- 적립 배율: isEnemy 면 1. 아니고 공격자·피해자가 둘 다 Group == "Human" 이면 cfg.NonEnemyMultiplier(0 이상으로 제한, 비정상이면 0).
-- 그 밖(괴수↔괴수, 알 수 없는 진영, nil)은 0. 인간↔괴수인데 isEnemy 가 false 인 경우(표 오설정)도 0.
function Points.multiplier(
	cfg: Config,
	registry: Registry,
	attackerFaction: string?,
	victimFaction: string?,
	isEnemy: boolean
): number
	if isEnemy == true then
		return 1
	end
	if attackerFaction == nil or victimFaction == nil then
		return 0
	end
	local attackerInfo = registry.Info[attackerFaction]
	local victimInfo = registry.Info[victimFaction]
	if attackerInfo == nil or victimInfo == nil then
		return 0
	end
	if attackerInfo.Group == HUMAN_GROUP and victimInfo.Group == HUMAN_GROUP then
		return Points.sanitizeAmount(cfg.NonEnemyMultiplier, math.huge)
	end
	return 0
end

-- 처치 보상(소수 가능, 0 이상): cfg.KillReward[공격자 진영](없으면 0) × multiplier.
function Points.killReward(
	cfg: Config,
	registry: Registry,
	attackerFaction: string?,
	victimFaction: string?,
	isEnemy: boolean
): number
	local reward = rateFor(cfg.KillReward, attackerFaction)
	local multiplier = Points.multiplier(cfg, registry, attackerFaction, victimFaction, isEnemy)
	return finiteOrZero(reward * multiplier)
end

-- 데미지 보상(소수 가능, 0 이상): sanitizeAmount(effectiveDamage, cfg.MaxDamagePerAward) × cfg.DamageRate[공격자 진영](없으면 0) × multiplier.
-- effectiveDamage = "유효 데미지"(남은 체력을 넘는 과잉분 제외, 4·5단계가 계산해 넘긴다). 음수·NaN·무한대는 0.
function Points.damageReward(
	cfg: Config,
	registry: Registry,
	attackerFaction: string?,
	victimFaction: string?,
	isEnemy: boolean,
	effectiveDamage: any
): number
	local damage = Points.sanitizeAmount(effectiveDamage, cfg.MaxDamagePerAward)
	local rate = rateFor(cfg.DamageRate, attackerFaction)
	local multiplier = Points.multiplier(cfg, registry, attackerFaction, victimFaction, isEnemy)
	return finiteOrZero(damage * rate * multiplier)
end

-- 소수 잔여분을 누적해 정수 단위로 지급한다. carry 는 세션 메모리에만 두고 저장하지 않는다(D-027). 0 이상 1 미만이어야 한다(아니면 0 으로 본다).
-- 반환 (지급할 정수 포인트, 새 carry). 부동소수 오차(0.1 × 3 = 0.30000000000000004 등)로 한 칸 늦지 않게 1e-9 허용: whole = floor(carry + reward + 1e-9), 새 carry = max(0, carry + reward - whole).
-- reward 가 비정상이거나 음수면 (0, carry) 그대로.
function Points.accumulate(carry: number, reward: number): (number, number)
	local startCarry = carry
	if not isFiniteNumber(startCarry) or startCarry < 0 or startCarry >= 1 then
		startCarry = 0
	end
	if not isFiniteNumber(reward) or reward < 0 then
		return 0, startCarry
	end
	local total = startCarry + reward
	local whole = math.floor(total + CARRY_EPSILON)
	-- 허용치 때문에 whole 이 total 보다 아주 조금 클 수 있다(음수 잔여분은 버린다). 잔여분은 항상 0 이상 1 미만이다.
	return whole, math.max(0, total - whole)
end

return Points
