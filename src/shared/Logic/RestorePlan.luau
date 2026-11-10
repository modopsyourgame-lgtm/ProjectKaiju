--!strict
-- [순수] 복구 계획(9a destruct-logic): 건물별 첫 파괴 시각·30분 복구 타이머·분할 상한·가장 오래된 것 먼저 즉시 복구. 계약: docs/stages/stage-9a.md §3.5, 결정 D-219·D-223.
-- 사양: "파괴된 건물은 30분 뒤 원상 복구한다." 이 모듈은 Roblox 를 모른다(require 금지, 결정적). 상태 객체 Plan 하나(서버 DestructionService 가 보관)이고 아래 함수만 변경한다. 시각 now 는 서버 시계(workspace:GetServerTimeNow()).
-- cfg = { RestoreSeconds: number, MaxFractured: number, MaxWeight: number }(연결부가 Config.Destruction 에서 만든다. RestoreSeconds 는 Debug.Destruction.RestoreTimeScale 을 곱해 넘긴다). 설정 오류(비유한·<= 0)는 error. 외부 값(now)이 비유한이면 오류 대신 변화 없음.
--
-- ■ Entry = { Id, FirstDamageAt, Seq(등록 순번), Timed: boolean(true = 이 타이머가 복구 시각을 정한다. 기지 구조물은 false — BaseRebuilt 가 복구), Evictable: boolean(상한 초과 때 강제 복구 대상인가, 기지 구조물 false), Weight: number(조각 수) }.
-- ■ new() → Plan.
-- ■ markDamaged(plan, cfg, id, now, opts) → { IsNew: boolean, Evict: { string } }: opts = { Timed, Evictable, Weight }. 알려지지 않은 id 면 새 Entry(FirstDamageAt = now)를 만들고 IsNew = true. **이미 있으면 아무것도 바꾸지 않는다(IsNew = false, Evict = {}) — 추가 피해는 복구 시각을 늘리지 않는다.**
--     새로 등록한 뒤 Evictable 항목의 개수 > cfg.MaxFractured 이거나 Weight 합 > cfg.MaxWeight 인 동안, **방금 등록한 id 를 뺀** Evictable 항목 중 FirstDamageAt 이 가장 이른 것(같으면 Seq 가 작은 것)을 Evict 에 모으고 Plan 에서 지운다.
--     (모은 것은 연결부가 즉시 복구해야 할 id 목록이다. 방금 등록한 항목 하나만으로 한도를 넘어도 그 항목은 남긴다.)
-- ■ due(plan, cfg, now) → { string }: Timed 이고 now >= FirstDamageAt + cfg.RestoreSeconds(**경계 포함**)인 항목 id, FirstDamageAt 오름차순(같으면 Seq). Plan 에서 지우지 않는다(연결부가 복구를 끝내고 release).
--     시계 이상: FirstDamageAt > now(서버 시계가 뒤로 점프)이면 그 항목의 FirstDamageAt 을 now 로 낮춘다(복구 대기가 RestoreSeconds 를 넘지 않게 — BaseStatus 와 같은 원칙).
-- ■ release(plan, id) → boolean: 항목을 지운다(복구가 끝났거나 기지 재건으로 복원). 있었으면 true.
-- ■ restoreAt(plan, cfg, id) → number?: Timed 항목의 복구 시각(FirstDamageAt + RestoreSeconds), 없거나 Timed 가 아니면 nil. remaining(plan, cfg, id, now) → number?: max(0, restoreAt - now).
-- ■ has(plan, id) → boolean · count(plan) → number(전체) · evictableCount(plan) → number · evictableWeight(plan) → number · ids(plan) → { string }(FirstDamageAt 오름차순, 같으면 Seq).
-- ■ clear(plan): 전부 지운다(맵 재생성).

local RestorePlan = {}

export type Entry = {
	Id: string,
	FirstDamageAt: number,
	Seq: number,
	Timed: boolean,
	Evictable: boolean,
	Weight: number,
}
export type Plan = { Entries: { [string]: Entry }, NextSeq: number }
export type Cfg = { RestoreSeconds: number, MaxFractured: number, MaxWeight: number }
export type MarkOpts = { Timed: boolean, Evictable: boolean, Weight: number }
export type MarkResult = { IsNew: boolean, Evict: { string } }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function cfgPositive(cfg: any, key: string): number
	local value = if type(cfg) == "table" then cfg[key] else nil
	if not isFinite(value) or value <= 0 then
		error("RestorePlan: cfg." .. key .. " 는 0 보다 큰 유한한 수여야 한다")
	end
	return value
end

-- FirstDamageAt 오름차순(같으면 Seq)으로 정렬한 항목 목록
local function sortedEntries(plan: Plan): { Entry }
	local list: { Entry } = {}
	for _, entry in plan.Entries do
		table.insert(list, entry)
	end
	table.sort(list, function(a, b)
		if a.FirstDamageAt ~= b.FirstDamageAt then
			return a.FirstDamageAt < b.FirstDamageAt
		end
		return a.Seq < b.Seq
	end)
	return list
end

function RestorePlan.new(): Plan
	return { Entries = {}, NextSeq = 1 }
end

function RestorePlan.evictableCount(plan: Plan): number
	local total = 0
	for _, entry in plan.Entries do
		if entry.Evictable then
			total += 1
		end
	end
	return total
end

function RestorePlan.evictableWeight(plan: Plan): number
	local total = 0
	for _, entry in plan.Entries do
		if entry.Evictable then
			total += entry.Weight
		end
	end
	return total
end

function RestorePlan.markDamaged(plan: Plan, cfg: Cfg, id: string, now: number, opts: MarkOpts): MarkResult
	local maxFractured = cfgPositive(cfg, "MaxFractured")
	local maxWeight = cfgPositive(cfg, "MaxWeight")
	local evict: { string } = {}
	if plan.Entries[id] ~= nil or not isFinite(now) then
		return { IsNew = false, Evict = evict }
	end
	local weight = if type(opts) == "table" and isFinite(opts.Weight) and opts.Weight > 0 then opts.Weight else 0
	plan.Entries[id] = {
		Id = id,
		FirstDamageAt = now,
		Seq = plan.NextSeq,
		Timed = type(opts) == "table" and opts.Timed == true,
		Evictable = type(opts) == "table" and opts.Evictable == true,
		Weight = weight,
	}
	plan.NextSeq += 1
	while RestorePlan.evictableCount(plan) > maxFractured or RestorePlan.evictableWeight(plan) > maxWeight do
		local oldest: Entry? = nil
		for _, entry in sortedEntries(plan) do
			if entry.Evictable and entry.Id ~= id then
				oldest = entry
				break
			end
		end
		if oldest == nil then
			break -- 방금 등록한 항목 하나만 남았다: 한도를 넘어도 남긴다
		end
		table.insert(evict, oldest.Id)
		plan.Entries[oldest.Id] = nil
	end
	return { IsNew = true, Evict = evict }
end

function RestorePlan.due(plan: Plan, cfg: Cfg, now: number): { string }
	local seconds = cfgPositive(cfg, "RestoreSeconds")
	local result: { string } = {}
	if not isFinite(now) then
		return result
	end
	for _, entry in plan.Entries do
		if entry.FirstDamageAt > now then
			entry.FirstDamageAt = now -- 서버 시계가 뒤로 점프: 대기가 RestoreSeconds 를 넘지 않게
		end
	end
	for _, entry in sortedEntries(plan) do
		if entry.Timed and now >= entry.FirstDamageAt + seconds then
			table.insert(result, entry.Id)
		end
	end
	return result
end

function RestorePlan.release(plan: Plan, id: string): boolean
	if plan.Entries[id] == nil then
		return false
	end
	plan.Entries[id] = nil
	return true
end

function RestorePlan.restoreAt(plan: Plan, cfg: Cfg, id: string): number?
	local seconds = cfgPositive(cfg, "RestoreSeconds")
	local entry = plan.Entries[id]
	if entry == nil or not entry.Timed then
		return nil
	end
	return entry.FirstDamageAt + seconds
end

function RestorePlan.remaining(plan: Plan, cfg: Cfg, id: string, now: number): number?
	local at = RestorePlan.restoreAt(plan, cfg, id)
	if at == nil or not isFinite(now) then
		return nil
	end
	return math.max(0, at - now)
end

function RestorePlan.has(plan: Plan, id: string): boolean
	return plan.Entries[id] ~= nil
end

function RestorePlan.count(plan: Plan): number
	local total = 0
	for _ in plan.Entries do
		total += 1
	end
	return total
end

function RestorePlan.ids(plan: Plan): { string }
	local list: { string } = {}
	for _, entry in sortedEntries(plan) do
		table.insert(list, entry.Id)
	end
	return list
end

function RestorePlan.clear(plan: Plan)
	plan.Entries = {}
	plan.NextSeq = 1
end

return RestorePlan
