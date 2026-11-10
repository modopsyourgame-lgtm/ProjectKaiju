--!strict
-- [순수] 민간인 건설물 장부(10b단계 bm-logic): 건설물 등록·개수 상한·HP·소유자 조회·피해 허용 판정. 계약: docs/stages/stage-10b.md §3.1, 결정 D-268·D-269.
-- 사양: "건설(민간인만): 벽, 경보 장치 2종" — 이 모듈은 건설물의 개수·HP·소유자만 안다(위치 검증은 BuildPlacement, 경보 판정은 AlarmTrigger). 서버 BuildService 가 서버 메모리에 장부 하나를 두고 쓴다(영속 저장 없음).
-- 이 모듈은 Roblox 를 모른다(require 금지). Ledger 는 **제자리에서 바뀌는** 상태 객체다: add/remove/removeOwner/damage 만 그것을 바꾼다. 설정 오류(cfg 누락·비유한)는 error, 외부 값(Id·종류·피해량)이 이상하면 코드로 돌려준다.
-- cfg = Config.Build(Structures[종류].Hp, Limits). registry = Data/BuildKinds(List·Info[종류].Class).
--
-- ■ new() → Ledger. 소유자 키 ownerKey 는 문자열(서버는 tostring(UserId)). 건설물 Id 는 서버가 정하는 비어 있지 않은 문자열("B<번호>", 서버 전역 유일).
-- ■ canAdd(cfg, registry, ledger, ownerKey, kind) → Code: 순서(첫 실패에서 멈춘다) BadKind(kind 가 문자열이 아니거나 registry.Info 에 없다) →
--     BadOwner(ownerKey 가 비어 있지 않은 문자열이 아니다) → KindLimit(그 소유자의 그 종류 개수 >= cfg.Limits.PerPlayerKind[kind]) → AlarmLimit(그 종류의 Class 가 "Alarm" 이고 서버 전체 경보 장치 개수 >= cfg.Limits.MaxAlarmTotal) →
--     TotalLimit(서버 전체 건설물 개수 >= cfg.Limits.MaxTotal) → Ok. 이 함수는 장부를 바꾸지 않는다(BuildPlacement.precheck 의 LimitCode 입력으로 쓴다).
-- ■ add(cfg, registry, ledger, id, ownerKey, kind) → Code: canAdd 와 같은 검사 + id 가 비어 있지 않은 문자열이 아니면 BadId, 이미 있으면 Duplicate(BadId 다음, BadKind 앞). 성공하면 HP = cfg.Structures[kind].Hp 로 등록한다.
--     순서: BadId → Duplicate → canAdd 의 순서. Ok 가 아니면 장부는 그대로다.
-- ■ remove(ledger, id) → Entry?: 등록 해제하고 마지막 상태를 돌려준다(없으면 nil). removeOwner(ledger, ownerKey) → { Entry }: 그 소유자의 모든 건설물을 제거하고 Id 오름차순으로 돌려준다(없으면 빈 목록).
-- ■ damage(ledger, id, amount) → DamageResult: id 가 문자열이 아니거나 없으면 Unknown / amount 가 유한한 양수가 아니면 Invalid / HP 가 이미 0 이면 Dead(Applied 0) / 아니면 Ok.
--     Applied = min(amount, 현재 HP)(소수 가능, 0 아래로 안 내려간다), HpBefore·HpAfter, Destroyed = HpAfter <= 0, OwnerKey·Kind(Ok·Dead 일 때). **HP 0 이 되어도 항목은 장부에 남는다**(서비스가 Destroyed 를 보고 remove 한다 — 같은 틱의 중복 피해는 Dead 로 걸러진다).
-- ■ get(ledger, id) → Entry?(복사본) / ownerOf(ledger, id) → string? / kindOf(ledger, id) → string? / hp(ledger, id) → (현재, 최대)? / ratio(ledger, id) → number?(현재 / 최대, 0~1).
-- ■ count(ledger, ownerKey?, kind?) → number: 인자 없음 = 전체, ownerKey 만 = 그 소유자 전체, 둘 다 = 그 소유자의 그 종류. alarmCount(registry, ledger) → number: Class "Alarm" 인 종류의 서버 전체 개수.
-- ■ idsOf(ledger, ownerKey) → { string }: 그 소유자의 건설물 Id 오름차순 복사본. ids(ledger) → { string }: 전체 Id 오름차순. countsOf(registry, ledger, ownerKey) → { [kind]: number }: registry.List 의 모든 종류(0 포함).
-- ■ damageAllowed(cfg, kind, ally) → boolean: 건설물이 받는 피해 종류 규칙. cfg = Config.Build.DamageKinds. kind 가 문자열이고 cfg[kind] == true 이고 ally ~= true 일 때만 true(없는 종류·비문자열·아군은 false — 닫는 쪽으로 실패).
--     ally = 공격자가 설치자 본인이거나 같은 클랜원이다(서버가 RelationService 로 판정해 넘긴다). 사양 해석(D-269): 소총(Bullet)·방공 포탄(Explosion)·환경은 무피해, 아군 무피해.

local BuildLedger = {}

export type Entry = { Id: string, OwnerKey: string, Kind: string, Hp: number, MaxHp: number }
export type Ledger = { [string]: any } -- 불투명 상태 객체(내부 구조는 구현자가 정한다 — 서비스·스펙은 위 함수로만 읽는다)
export type DamageResult = {
	Code: string,
	Applied: number,
	HpBefore: number,
	HpAfter: number,
	Destroyed: boolean,
	OwnerKey: string?,
	Kind: string?,
}

BuildLedger.Code = {
	Ok = "Ok",
	BadId = "BadId",
	Duplicate = "Duplicate",
	BadKind = "BadKind",
	BadOwner = "BadOwner",
	KindLimit = "KindLimit",
	AlarmLimit = "AlarmLimit",
	TotalLimit = "TotalLimit",
}
-- damage 결과 코드(Ok 는 위와 같은 문자열)
BuildLedger.DamageCode = { Ok = "Ok", Unknown = "Unknown", Invalid = "Invalid", Dead = "Dead" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isKey(value: any): boolean
	return type(value) == "string" and #value >= 1
end

local function entriesOf(ledger: Ledger): { [string]: Entry }
	return (ledger :: any).Entries
end

local function copyEntry(entry: Entry): Entry
	return { Id = entry.Id, OwnerKey = entry.OwnerKey, Kind = entry.Kind, Hp = entry.Hp, MaxHp = entry.MaxHp }
end

local function sortedIds(list: { string }): { string }
	table.sort(list)
	return list
end

-- cfg.Limits[name][kind] 또는 cfg.Limits[name] (설정 오류는 error)
local function limitOf(cfg: any, name: string, kind: string?): number
	local limits = if type(cfg) == "table" then cfg.Limits else nil
	local value = nil
	if type(limits) == "table" then
		if kind ~= nil then
			local perKind = limits[name]
			value = if type(perKind) == "table" then perKind[kind] else nil
		else
			value = limits[name]
		end
	end
	if not isFinite(value) then
		error("BuildLedger: cfg.Limits." .. name .. " 는 유한한 수여야 한다", 3)
	end
	return value
end

function BuildLedger.new(): Ledger
	return { Entries = {} }
end

function BuildLedger.count(ledger: Ledger, ownerKey: any?, kind: any?): number
	local total = 0
	for _, entry in entriesOf(ledger) do
		if (ownerKey == nil or entry.OwnerKey == ownerKey) and (kind == nil or entry.Kind == kind) then
			total += 1
		end
	end
	return total
end

function BuildLedger.alarmCount(registry: any, ledger: Ledger): number
	local total = 0
	for _, entry in entriesOf(ledger) do
		local info = registry.Info[entry.Kind]
		if type(info) == "table" and info.Class == "Alarm" then
			total += 1
		end
	end
	return total
end

function BuildLedger.canAdd(cfg: any, registry: any, ledger: Ledger, ownerKey: any, kind: any): string
	local code = BuildLedger.Code
	if type(kind) ~= "string" or type(registry.Info[kind]) ~= "table" then
		return code.BadKind
	end
	if not isKey(ownerKey) then
		return code.BadOwner
	end
	if BuildLedger.count(ledger, ownerKey, kind) >= limitOf(cfg, "PerPlayerKind", kind) then
		return code.KindLimit
	end
	if
		registry.Info[kind].Class == "Alarm"
		and BuildLedger.alarmCount(registry, ledger) >= limitOf(cfg, "MaxAlarmTotal", nil)
	then
		return code.AlarmLimit
	end
	if BuildLedger.count(ledger) >= limitOf(cfg, "MaxTotal", nil) then
		return code.TotalLimit
	end
	return code.Ok
end

function BuildLedger.add(cfg: any, registry: any, ledger: Ledger, id: any, ownerKey: any, kind: any): string
	local code = BuildLedger.Code
	if not isKey(id) then
		return code.BadId
	end
	if entriesOf(ledger)[id] ~= nil then
		return code.Duplicate
	end
	local result = BuildLedger.canAdd(cfg, registry, ledger, ownerKey, kind)
	if result ~= code.Ok then
		return result
	end
	local structure = cfg.Structures[kind]
	local hp = if type(structure) == "table" then structure.Hp else nil
	if not isFinite(hp) or hp <= 0 then
		error("BuildLedger: cfg.Structures." .. kind .. ".Hp 는 양수여야 한다", 2)
	end
	entriesOf(ledger)[id] = { Id = id, OwnerKey = ownerKey, Kind = kind, Hp = hp, MaxHp = hp }
	return code.Ok
end

function BuildLedger.remove(ledger: Ledger, id: any): Entry?
	if type(id) ~= "string" then
		return nil
	end
	local entries = entriesOf(ledger)
	local entry = entries[id]
	if entry == nil then
		return nil
	end
	entries[id] = nil
	return copyEntry(entry)
end

function BuildLedger.removeOwner(ledger: Ledger, ownerKey: any): { Entry }
	local removed: { Entry } = {}
	if not isKey(ownerKey) then
		return removed
	end
	for _, id in BuildLedger.idsOf(ledger, ownerKey) do
		local entry = BuildLedger.remove(ledger, id)
		if entry ~= nil then
			table.insert(removed, entry)
		end
	end
	return removed
end

function BuildLedger.damage(ledger: Ledger, id: any, amount: any): DamageResult
	local none: DamageResult = {
		Code = BuildLedger.DamageCode.Unknown,
		Applied = 0,
		HpBefore = 0,
		HpAfter = 0,
		Destroyed = false,
		OwnerKey = nil,
		Kind = nil,
	}
	local entry = if type(id) == "string" then entriesOf(ledger)[id] else nil
	if entry == nil then
		return none
	end
	if not isFinite(amount) or amount <= 0 then
		none.Code = BuildLedger.DamageCode.Invalid
		return none
	end
	local before = entry.Hp
	if before <= 0 then
		return {
			Code = BuildLedger.DamageCode.Dead,
			Applied = 0,
			HpBefore = 0,
			HpAfter = 0,
			Destroyed = true,
			OwnerKey = entry.OwnerKey,
			Kind = entry.Kind,
		}
	end
	local applied = math.min(amount, before)
	entry.Hp = before - applied
	return {
		Code = BuildLedger.DamageCode.Ok,
		Applied = applied,
		HpBefore = before,
		HpAfter = entry.Hp,
		Destroyed = entry.Hp <= 0,
		OwnerKey = entry.OwnerKey,
		Kind = entry.Kind,
	}
end

function BuildLedger.get(ledger: Ledger, id: any): Entry?
	local entry = if type(id) == "string" then entriesOf(ledger)[id] else nil
	if entry == nil then
		return nil
	end
	return copyEntry(entry)
end

function BuildLedger.ownerOf(ledger: Ledger, id: any): string?
	local entry = if type(id) == "string" then entriesOf(ledger)[id] else nil
	return if entry ~= nil then entry.OwnerKey else nil
end

function BuildLedger.kindOf(ledger: Ledger, id: any): string?
	local entry = if type(id) == "string" then entriesOf(ledger)[id] else nil
	return if entry ~= nil then entry.Kind else nil
end

function BuildLedger.hp(ledger: Ledger, id: any): (number?, number?)
	local entry = if type(id) == "string" then entriesOf(ledger)[id] else nil
	if entry == nil then
		return nil, nil
	end
	return entry.Hp, entry.MaxHp
end

function BuildLedger.ratio(ledger: Ledger, id: any): number?
	local entry = if type(id) == "string" then entriesOf(ledger)[id] else nil
	if entry == nil then
		return nil
	end
	return math.clamp(entry.Hp / entry.MaxHp, 0, 1)
end

function BuildLedger.idsOf(ledger: Ledger, ownerKey: any): { string }
	local list: { string } = {}
	for id, entry in entriesOf(ledger) do
		if entry.OwnerKey == ownerKey then
			table.insert(list, id)
		end
	end
	return sortedIds(list)
end

function BuildLedger.ids(ledger: Ledger): { string }
	local list: { string } = {}
	for id in entriesOf(ledger) do
		table.insert(list, id)
	end
	return sortedIds(list)
end

function BuildLedger.countsOf(registry: any, ledger: Ledger, ownerKey: any): { [string]: number }
	local counts: { [string]: number } = {}
	for _, kind in registry.List do
		counts[kind] = 0
	end
	for _, entry in entriesOf(ledger) do
		if entry.OwnerKey == ownerKey and counts[entry.Kind] ~= nil then
			counts[entry.Kind] += 1
		end
	end
	return counts
end

function BuildLedger.damageAllowed(cfg: any, kind: any, ally: any): boolean
	if type(cfg) ~= "table" or type(kind) ~= "string" or ally == true then
		return false
	end
	return cfg[kind] == true
end

return BuildLedger
