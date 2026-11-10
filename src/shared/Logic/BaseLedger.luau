--!strict
-- [순수] 기지 구조물 HP 장부(8단계 base-logic). 계약: docs/stages/stage-8.md §3.1, 결정 D-202·D-203·D-206. 서버 BaseService 가 서버 메모리에 장부 하나를 두고 쓴다.
-- 사양: "기지 구조물 HP 합계가 50% 이하가 되면 반파" — 이 모듈은 구조물별 현재 HP(최대 = 계획의 MaxHp)와 기지 합계 비율만 안다. 반파 판정은 BaseStatus, 누가 얼마를 때리는가는 StructureMelee·BaseService.
-- 이 모듈은 Roblox 를 모른다(require 금지, 결정적). Ledger 는 **바뀌는 상태 객체**다: new 가 만들고 damage·restoreBase 만 그것을 바꾼다(다른 입력 표는 바꾸지 않는다). 설정 오류(중복 Id·비양수 MaxHp·빈 기지)는 error, 외부 값(Id·피해량)이 이상하면 코드로 돌려준다(오류 없음).
--
-- ■ 입력 모양: BaseDef = { Id: string, Structures: { { Id: string, MaxHp: number } } }. 3a 의 BaseLayout.Base(Structures[].MaxHp·TotalMaxHp)를 그대로 넘겨도 된다(남는 필드는 무시, TotalMaxHp 는 보지 않는다 — 합계는 Structures 에서 다시 센다).
--   구조물 Id 는 계획 전체에서 유일("<BaseId>/<이름>", 3a). 기지 순서·구조물 순서는 입력 순서(결정적).
-- ■ damage(ledger, structureId, amount) → DamageResult: 구조물 하나에 피해. 순서(첫 실패에서 멈춘다): structureId 가 문자열이 아니거나 장부에 없으면 Code.Unknown / amount 가 유한한 양수가 아니면 Code.Invalid /
--   그 구조물 HP 가 이미 0 이면 Code.Dead(Applied 0) / 아니면 Code.Ok, Applied = min(amount, 현재 HP)(클램프 — HP 는 0 아래로 내려가지 않는다), HpBefore·HpAfter, BaseId, BaseRatio(피해 뒤 기지 합계 비율).
--   Unknown·Invalid 는 HpBefore = HpAfter = 0, BaseId = nil. 피해량은 소수 가능(올림·내림 없음).
-- ■ restoreBase(ledger, baseId) → boolean: 그 기지의 모든 구조물 HP 를 최대로(원상 재건). 모르는 기지면 false(장부 불변). 재건은 항상 전부다 — 일부 구조물만 되살리는 API 는 없다(사양: 기지 전체 재건).
-- ■ 조회(상태를 바꾸지 않는다): hp(ledger, structureId) → (현재, 최대)? 없으면 nil / baseOf(ledger, structureId) → string? / ratio(ledger, baseId) → number?(Σ현재HP / Σ최대HP, 0~1, 모르는 기지 nil) /
--   totals(ledger, baseId) → (현재 합, 최대 합)? / structureIds(ledger, baseId) → { string }?(입력 순서 복사본) / baseIds(ledger) → { string }(입력 순서 복사본).
-- ■ kindAllowed(kinds, kind) → boolean: 사양 "소총은 파괴하지 못한다". kinds = Config.Base.DamageKinds. kind 가 문자열이고 kinds[kind] == true 일 때만 true(없는 종류·비문자열은 false — 닫는 쪽으로 실패).
-- ■ quantize(ratio, step) → number: 복제용 비율. ratio 를 [0, 1] 로 자르고 step 의 배수로 반올림(0.5 는 위로). 단 0 < ratio 인데 결과가 0 이면 step, ratio < 1 인데 결과가 1 이면 1 - step(0 과 1 은 정말 0·1 일 때만 나온다).
--   ratio 가 비유한이면 1(표시를 안 깨뜨린다), step 이 유한한 0 < step <= 1 이 아니면 error(설정 오류).
-- ■ publishDecision(cfg, last, ratio, now, force) → (publish: boolean, next: PublishState, value: number): 복제 Attribute 스로틀(Config.Base.Publish = cfg: RatioStep·MinInterval).
--   value = quantize(ratio, RatioStep). last == nil(한 번도 안 씀) 또는 force == true 면 publish = true. 아니면 value == last.Value 면 false(상태 그대로, 시각도 그대로),
--   value 가 다르면 now - last.At >= MinInterval 일 때만 true(아니면 false 이고 상태 그대로 — 호출자가 틱에서 다시 부른다). publish 이면 next = { Value = value, At = now }, 아니면 next = last.
--   now 가 비유한이면 last == nil 일 때만 publish = true(next = { Value = value, At = 0 } — 처음 값은 시계와 무관하게 쓴다), 그 밖에는 publish = false(last 그대로).

local BaseLedger = {}

export type StructureDef = { Id: string, MaxHp: number }
export type BaseDef = { Id: string, Structures: { StructureDef } }

-- 불투명 상태 객체(내부 구조는 구현자가 정한다 — 서비스·스펙은 위 함수로만 읽는다)
export type Ledger = { [string]: any }

export type DamageResult = {
	Code: string,
	Applied: number, -- 실제로 깎은 HP(0 이상)
	HpBefore: number,
	HpAfter: number,
	BaseId: string?,
	BaseRatio: number?, -- 피해 뒤 기지 합계 비율(Ok·Dead 일 때)
}

export type PublishState = { Value: number, At: number }

BaseLedger.Code = {
	Ok = "Ok",
	Unknown = "Unknown", -- 장부에 없는 구조물(비문자열 포함)
	Invalid = "Invalid", -- 피해량이 유한한 양수가 아니다
	Dead = "Dead", -- 이미 HP 0
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

type StructureRecord = { Id: string, BaseId: string, Hp: number, MaxHp: number }
type BaseRecord = { Id: string, StructureIds: { string }, MaxTotal: number }

-- 내부 구조: Bases[baseId] = BaseRecord, BaseOrder = 입력 순서, Structures[structureId] = StructureRecord
local function internals(ledger: Ledger): ({ [string]: BaseRecord }, { string }, { [string]: StructureRecord })
	return ledger.Bases, ledger.BaseOrder, ledger.Structures
end

function BaseLedger.new(bases: { BaseDef }): Ledger
	if type(bases) ~= "table" then
		error("BaseLedger.new: bases 는 표여야 한다")
	end
	local baseMap: { [string]: BaseRecord } = {}
	local baseOrder: { string } = {}
	local structures: { [string]: StructureRecord } = {}
	for _, base in bases do
		if type(base) ~= "table" or type(base.Id) ~= "string" or base.Id == "" then
			error("BaseLedger.new: 기지 Id 는 비어 있지 않은 문자열이어야 한다")
		end
		if baseMap[base.Id] ~= nil then
			error("BaseLedger.new: 기지 Id 중복: " .. base.Id)
		end
		if type(base.Structures) ~= "table" or #base.Structures == 0 then
			error("BaseLedger.new: 구조물이 없는 기지: " .. base.Id)
		end
		local ids: { string } = {}
		local maxTotal = 0
		for _, def in base.Structures do
			if type(def) ~= "table" or type(def.Id) ~= "string" or def.Id == "" then
				error(
					"BaseLedger.new: 구조물 Id 는 비어 있지 않은 문자열이어야 한다(" .. base.Id .. ")"
				)
			end
			if structures[def.Id] ~= nil then
				error("BaseLedger.new: 구조물 Id 중복: " .. def.Id)
			end
			if not isFinite(def.MaxHp) or def.MaxHp <= 0 then
				error("BaseLedger.new: MaxHp 는 유한한 양수여야 한다: " .. def.Id)
			end
			structures[def.Id] = { Id = def.Id, BaseId = base.Id, Hp = def.MaxHp, MaxHp = def.MaxHp }
			table.insert(ids, def.Id)
			maxTotal += def.MaxHp
		end
		baseMap[base.Id] = { Id = base.Id, StructureIds = ids, MaxTotal = maxTotal }
		table.insert(baseOrder, base.Id)
	end
	return { Bases = baseMap, BaseOrder = baseOrder, Structures = structures }
end

local function totalOf(ledger: Ledger, base: BaseRecord): number
	local _, _, structures = internals(ledger)
	local sum = 0
	for _, id in base.StructureIds do
		sum += structures[id].Hp
	end
	return sum
end

local function ratioOf(ledger: Ledger, base: BaseRecord): number
	return totalOf(ledger, base) / base.MaxTotal
end

local function baseRecordOf(ledger: Ledger, baseId: any): BaseRecord?
	local bases = internals(ledger)
	if type(baseId) ~= "string" then
		return nil
	end
	return bases[baseId]
end

local function structureRecordOf(ledger: Ledger, structureId: any): StructureRecord?
	local _, _, structures = internals(ledger)
	if type(structureId) ~= "string" then
		return nil
	end
	return structures[structureId]
end

function BaseLedger.damage(ledger: Ledger, structureId: any, amount: any): DamageResult
	local record = structureRecordOf(ledger, structureId)
	if record == nil then
		return { Code = BaseLedger.Code.Unknown, Applied = 0, HpBefore = 0, HpAfter = 0 }
	end
	if not isFinite(amount) or amount <= 0 then
		return { Code = BaseLedger.Code.Invalid, Applied = 0, HpBefore = 0, HpAfter = 0 }
	end
	local base = baseRecordOf(ledger, record.BaseId) :: BaseRecord
	if record.Hp <= 0 then
		return {
			Code = BaseLedger.Code.Dead,
			Applied = 0,
			HpBefore = 0,
			HpAfter = 0,
			BaseId = record.BaseId,
			BaseRatio = ratioOf(ledger, base),
		}
	end
	local before = record.Hp
	local applied = math.min(amount, before) -- 클램프: HP 는 0 아래로 내려가지 않는다
	record.Hp = before - applied
	return {
		Code = BaseLedger.Code.Ok,
		Applied = applied,
		HpBefore = before,
		HpAfter = record.Hp,
		BaseId = record.BaseId,
		BaseRatio = ratioOf(ledger, base),
	}
end

function BaseLedger.restoreBase(ledger: Ledger, baseId: string): boolean
	local base = baseRecordOf(ledger, baseId)
	if base == nil then
		return false
	end
	local _, _, structures = internals(ledger)
	for _, id in base.StructureIds do
		local record = structures[id]
		record.Hp = record.MaxHp
	end
	return true
end

function BaseLedger.hp(ledger: Ledger, structureId: string): (number?, number?)
	local record = structureRecordOf(ledger, structureId)
	if record == nil then
		return nil, nil
	end
	return record.Hp, record.MaxHp
end

function BaseLedger.baseOf(ledger: Ledger, structureId: string): string?
	local record = structureRecordOf(ledger, structureId)
	if record == nil then
		return nil
	end
	return record.BaseId
end

function BaseLedger.ratio(ledger: Ledger, baseId: string): number?
	local base = baseRecordOf(ledger, baseId)
	if base == nil then
		return nil
	end
	return ratioOf(ledger, base)
end

function BaseLedger.totals(ledger: Ledger, baseId: string): (number?, number?)
	local base = baseRecordOf(ledger, baseId)
	if base == nil then
		return nil, nil
	end
	return totalOf(ledger, base), base.MaxTotal
end

function BaseLedger.structureIds(ledger: Ledger, baseId: string): { string }?
	local base = baseRecordOf(ledger, baseId)
	if base == nil then
		return nil
	end
	return table.clone(base.StructureIds)
end

function BaseLedger.baseIds(ledger: Ledger): { string }
	local _, order = internals(ledger)
	return table.clone(order)
end

function BaseLedger.kindAllowed(kinds: { [string]: boolean }, kind: any): boolean
	if type(kinds) ~= "table" or type(kind) ~= "string" then
		return false
	end
	return kinds[kind] == true
end

function BaseLedger.quantize(ratio: number, step: number): number
	if not isFinite(step) or step <= 0 or step > 1 then
		error("BaseLedger.quantize: step 은 0 < step <= 1 인 유한한 수여야 한다")
	end
	if not isFinite(ratio) then
		return 1
	end
	if ratio <= 0 then
		return 0
	end
	if ratio >= 1 then
		return 1
	end
	-- 칸 번호(정수)로 계산한다: 같은 칸이 부동소수 오차로 다른 값(0.9500000000000001 vs 0.95)이 되지 않게 한다.
	local perUnit = 1 / step
	local buckets = math.floor(perUnit + 0.5)
	local index = math.floor(ratio / step + 0.5) -- 0.5 는 위로
	local function valueOf(n: number): number
		if math.abs(perUnit - buckets) < 1e-9 then
			return n / buckets -- step 이 1 의 약수면 칸 번호 / 칸 수(19 / 20 = 0.95 정확)
		end
		return n * step
	end
	if index <= 0 then
		return step -- 0 < ratio 인데 0 으로 반올림되면 아직 0 이 아님을 보인다
	end
	if index * step >= 1 - 1e-9 then
		return valueOf(math.max(buckets - 1, 0)) -- ratio < 1 인데 1 로 반올림되면 아직 온전하지 않음을 보인다(1 - step)
	end
	return valueOf(index)
end

function BaseLedger.publishDecision(
	cfg: { RatioStep: number, MinInterval: number },
	last: PublishState?,
	ratio: number,
	now: number,
	force: boolean
): (boolean, PublishState, number)
	local value = BaseLedger.quantize(ratio, cfg.RatioStep)
	if not isFinite(cfg.MinInterval) or cfg.MinInterval < 0 then
		error("BaseLedger.publishDecision: MinInterval 은 0 이상의 유한한 수여야 한다")
	end
	if not isFinite(now) then
		if last == nil then
			return true, { Value = value, At = 0 }, value
		end
		return false, last, value
	end
	if last == nil or force == true then
		return true, { Value = value, At = now }, value
	end
	if value == last.Value then
		return false, last, value
	end
	if now - last.At >= cfg.MinInterval then
		return true, { Value = value, At = now }, value
	end
	return false, last, value
end

return BaseLedger
