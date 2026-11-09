--!strict
-- [순수] 데미지 규칙: 적용 가능 판정(피아·자해·종류)·진영 상대 배율·유효 데미지·킬 크레딧 창·인간 자동 회복(4단계 combat-logic). 계약: docs/stages/stage-4.md §3.3.
-- 서비스(CombatService)가 Roblox 쪽 사실(Player/Humanoid/태그/RelationService 결과)을 아래 순수 값으로 바꿔 넘긴다. 설정(Config.Combat)·시각은 인자.
-- 사양 연결: "피아 판정: 괴수↔인간 적, 괴수↔괴수 항상 데미지 없음, 인간↔인간 공격 가능(같은 클랜이면 데미지 없음)"(표는 RelationService 가 이미 안다 → RelationAllows 로 받는다)
--   "서버 권한: 데미지는 서버에서만 확정" "인간 자동 회복(마지막 피격 후 RegenDelay 초 뒤 초당 RegenPerSecond)".
--
-- decide 순서(계약, 첫 실패에서 멈춘다) — 반환 (허용, 코드):
--   1) Kind 가 Config.Combat.SelfDamageKinds 의 키(= Names.DamageKind 전부)가 아니면 InvalidKind
--   2) VictimAlive 가 false 면 VictimDead
--   3) IsSelf(공격자 == 피해자 플레이어)이면 SelfDamageKinds[Kind] == true 일 때만 Ok, 아니면 SelfBlocked
--   4) 공격자 정보가 없으면(AttackerIsPlayer == false 이고 AttackerFaction == nil) AllowNoAttacker[Kind] == true 일 때만 Ok, 아니면 NoAttacker
--   5) VictimIsDummy 이면 Ok(더미는 모든 진영의 적 — 피아 판정 우회)
--   6) RelationAllows == true 이면 Ok, 아니면 NotAllowed
-- 킬 크레딧(CreditBook): 피해자 키(문자열) 하나당 "마지막으로 의미 있는 피해를 준 플레이어" 한 명만 기억한다. 유효 데미지 >= MeaningfulDamageMin 일 때만 갱신한다(자기 자신 제외는 호출자 몫).
--   resolve: 기록이 있고 now - At <= KillCreditWindow 이면 (AttackerId, Kind), 아니면 (nil, nil). 기록은 resolve 가 지우지 않는다(caller 가 clear).
-- 회복(RegenState): regenStep 은 호출마다 (새 상태, 회복량 >= 0)을 돌려준다. 체력이 지난번보다 줄었으면(applyDamage 가 아닌 경로의 피해 포함) 그 순간을 마지막 피격으로 본다.
--   회복량 = min(maxHealth - health, RegenPerSecond × (now - max(LastTickAt, LastHitAt + RegenDelay))), now - LastHitAt < RegenDelay 이면 0. health <= 0 이거나 이미 가득이면 0.
--   새 상태의 LastHealth = health + 회복량(서비스가 그만큼 Health 를 올리므로), LastTickAt = now.

local DamageRules = {}

export type CombatCfg = {
	MaxDamagePerRequest: number,
	VersusMultiplier: { [string]: { [string]: number } },
	DummyMultiplier: number,
	SelfDamageKinds: { [string]: boolean },
	AllowNoAttacker: { [string]: boolean },
	KillCreditWindow: number,
	MeaningfulDamageMin: number,
	RegenDelay: number,
	RegenPerSecond: number,
}

export type DecideContext = {
	Kind: string,
	AttackerIsPlayer: boolean,
	AttackerFaction: string?, -- 공격자 플레이어의 진영 또는 req.AttackerFaction
	VictimIsPlayer: boolean,
	VictimIsDummy: boolean,
	VictimAlive: boolean,
	IsSelf: boolean,
	RelationAllows: boolean, -- 둘 다 플레이어: RelationService.canDamage / 공격자가 진영만 있는 비플레이어: canDamageFaction(진영, 피해자 진영, false)
}

export type CreditEntry = { AttackerId: number, At: number, Kind: string }
export type CreditBook = { [string]: CreditEntry }

export type RegenState = { LastHealth: number, LastHitAt: number, LastTickAt: number }

DamageRules.Code = {
	Ok = "Ok",
	InvalidKind = "InvalidKind",
	VictimDead = "VictimDead",
	SelfBlocked = "SelfBlocked",
	NoAttacker = "NoAttacker",
	NotAllowed = "NotAllowed",
}

-- 숫자이고 NaN·±무한대가 아닌가
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 적용 가능 판정(위 순서). 반환 (허용 여부, DamageRules.Code 값).
function DamageRules.decide(cfg: CombatCfg, ctx: DecideContext): (boolean, string)
	local kind = ctx.Kind
	if type(kind) ~= "string" or cfg.SelfDamageKinds[kind] == nil then
		return false, DamageRules.Code.InvalidKind
	end
	if not ctx.VictimAlive then
		return false, DamageRules.Code.VictimDead
	end
	if ctx.IsSelf then
		if cfg.SelfDamageKinds[kind] == true then
			return true, DamageRules.Code.Ok
		end
		return false, DamageRules.Code.SelfBlocked
	end
	if not ctx.AttackerIsPlayer and ctx.AttackerFaction == nil then
		if cfg.AllowNoAttacker[kind] == true then
			return true, DamageRules.Code.Ok
		end
		return false, DamageRules.Code.NoAttacker
	end
	if ctx.VictimIsDummy then
		return true, DamageRules.Code.Ok
	end
	if ctx.RelationAllows then
		return true, DamageRules.Code.Ok
	end
	return false, DamageRules.Code.NotAllowed
end

-- 요청 피해량 정리: 숫자가 아니거나 NaN·무한대·0 이하이면 0, 아니면 min(amount, MaxDamagePerRequest).
function DamageRules.sanitizeAmount(cfg: CombatCfg, amount: any): number
	if not isFinite(amount) or amount <= 0 then
		return 0
	end
	return math.min(amount :: number, cfg.MaxDamagePerRequest)
end

-- 진영 상대 배율. victimIsDummy 이면 DummyMultiplier, 아니면 VersusMultiplier[공격자][피해자](공격자·피해자 진영이 nil 이거나 표에 없으면 1). 음수·NaN·무한대 설정은 0.
function DamageRules.versusMultiplier(
	cfg: CombatCfg,
	attackerFaction: string?,
	victimFaction: string?,
	victimIsDummy: boolean
): number
	local multiplier: any = 1
	if victimIsDummy then
		multiplier = cfg.DummyMultiplier
	elseif attackerFaction ~= nil and victimFaction ~= nil then
		local row = cfg.VersusMultiplier[attackerFaction]
		if row ~= nil and row[victimFaction] ~= nil then
			multiplier = row[victimFaction]
		end
	end
	if not isFinite(multiplier) or multiplier < 0 then
		return 0
	end
	return multiplier
end

-- 최종 피해량 = sanitizeAmount(amount) × versusMultiplier(...). 항상 0 이상 유한.
function DamageRules.finalAmount(
	cfg: CombatCfg,
	amount: any,
	attackerFaction: string?,
	victimFaction: string?,
	victimIsDummy: boolean
): number
	local result = DamageRules.sanitizeAmount(cfg, amount)
		* DamageRules.versusMultiplier(cfg, attackerFaction, victimFaction, victimIsDummy)
	if not isFinite(result) then
		return 0
	end
	return result
end

-- 유효 데미지 = max(0, healthBefore - healthAfter)(ForceField 등으로 실제로 깎이지 않으면 0). 비정상 값은 0.
function DamageRules.effective(healthBefore: number, healthAfter: number): number
	if not isFinite(healthBefore) or not isFinite(healthAfter) then
		return 0
	end
	return math.max(0, healthBefore - healthAfter)
end

-- 포인트 적립 호출 여부 = isEnemy 이거나 nonEnemyMultiplier(Config.Points.NonEnemyMultiplier) > 0. (지급 가능 여부·양은 PointsService 가 다시 판정한다.)
function DamageRules.shouldAwardPoints(isEnemy: boolean, nonEnemyMultiplier: number): boolean
	if isEnemy then
		return true
	end
	return isFinite(nonEnemyMultiplier) and nonEnemyMultiplier > 0
end

function DamageRules.newCreditBook(): CreditBook
	return {}
end

-- 유효 데미지가 MeaningfulDamageMin 이상이면 기록(덮어씀)하고 true. 아니면 false(기존 기록 유지). book 을 제자리에서 바꾼다.
-- (피해가 아예 0 이하이거나 비정상 값이면 MeaningfulDamageMin 설정과 상관없이 기록하지 않는다.)
function DamageRules.creditRecord(
	cfg: CombatCfg,
	book: CreditBook,
	victimKey: string,
	attackerId: number,
	effective: number,
	now: number,
	kind: string
): boolean
	if not isFinite(effective) or effective <= 0 or not isFinite(now) or not isFinite(attackerId) then
		return false
	end
	if effective < cfg.MeaningfulDamageMin then
		return false
	end
	book[victimKey] = { AttackerId = attackerId, At = now, Kind = kind }
	return true
end

-- 킬 귀속 대상(위 머리말). 반환 (AttackerId, Kind) 또는 (nil, nil).
function DamageRules.creditResolve(cfg: CombatCfg, book: CreditBook, victimKey: string, now: number): (number?, string?)
	local entry = book[victimKey]
	if entry == nil or not isFinite(now) then
		return nil, nil
	end
	if now - entry.At <= cfg.KillCreditWindow then
		return entry.AttackerId, entry.Kind
	end
	return nil, nil
end

function DamageRules.creditClear(book: CreditBook, victimKey: string)
	book[victimKey] = nil
end

-- 창을 넘긴 기록을 지운다(메모리 누수 방지). 지운 개수.
function DamageRules.creditPrune(cfg: CombatCfg, book: CreditBook, now: number): number
	if not isFinite(now) then
		return 0
	end
	local removed = 0
	for key, entry in book do
		if now - entry.At > cfg.KillCreditWindow then
			book[key] = nil
			removed += 1
		end
	end
	return removed
end

-- 회복 상태 시작: LastHealth = health, LastHitAt = -math.huge, LastTickAt = now.
function DamageRules.newRegenState(health: number, now: number): RegenState
	return { LastHealth = health, LastHitAt = -math.huge, LastTickAt = now }
end

-- applyDamage 가 유효 데미지를 입힌 순간 호출: LastHitAt = now 인 새 상태.
function DamageRules.regenNoteHit(state: RegenState, now: number): RegenState
	local hit = table.clone(state)
	hit.LastHitAt = now
	return hit
end

-- 회복 한 걸음(위 머리말). 반환 (새 상태, 회복량).
function DamageRules.regenStep(
	cfg: CombatCfg,
	state: RegenState,
	health: number,
	maxHealth: number,
	now: number
): (RegenState, number)
	if not isFinite(health) or not isFinite(maxHealth) or not isFinite(now) then
		return state, 0
	end
	local lastHitAt = state.LastHitAt
	-- applyDamage 를 거치지 않은 피해(낙하·환경·다른 스크립트)도 마지막 피격으로 본다. 단 지난 걸음 이후에 regenNoteHit 로 이미 기록된 피격이
	-- 있으면(LastHitAt >= LastTickAt) 그 체력 감소는 같은 피격이므로 더 정확한 기록 시각을 그대로 둔다(걸음 간격만큼 회복이 늦어지지 않게).
	if health < state.LastHealth and state.LastHitAt < state.LastTickAt then
		lastHitAt = now
	end
	local amount = 0
	if health > 0 and health < maxHealth and now - lastHitAt >= cfg.RegenDelay then
		local from = math.max(state.LastTickAt, lastHitAt + cfg.RegenDelay)
		amount = math.max(0, math.min(maxHealth - health, cfg.RegenPerSecond * (now - from)))
	end
	return { LastHealth = health + amount, LastHitAt = lastHitAt, LastTickAt = now }, amount
end

return DamageRules
