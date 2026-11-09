--!strict
-- [순수] 저장 스케줄러: 언제 저장할지(주기 저장, 우선 저장 합치기, 같은 키 쓰기 간격)를 시각만 보고 정한다. DataService 의 Heartbeat 루프가 매 SchedulerTick 마다 부른다.
-- 계약: docs/stages/stage-2a.md §3.5. 상태 테이블은 제자리에서 바뀐다(가변).
--
-- 규칙(Config.Data 키 이름 그대로):
--   · 주기 저장: now >= NextAutoSaveAt 이면 (변경이 없어도) 저장한다 — 잠금 갱신을 겸하기 때문이다. 다음 주기 = 쓰기 시작 시각 + AutoSaveInterval.
--   · 우선 저장: requestPriority 를 부르면(구매·업그레이드 등 귀중한 변경) 첫 요청 시각 + PriorityCoalesceDelay 가 지난 뒤에 저장한다(그 사이 들어온 요청은 같은 쓰기에 합쳐진다).
--     단 Dirty 가 아니면(변경이 없으면) 우선 저장은 필요 없다.
--   · 같은 키 쓰기 간격: 어떤 저장이든 LastWriteAt + MinWriteInterval 보다 일찍 시작하지 않는다(그때까지 WaitUntil 로 알려 준다). 첫 저장은 LastWriteAt = -무한대(제한 없음)로 시작.
--   · 쓰는 중(Writing == true)에는 새 저장을 시작하지 않는다. 쓰는 동안 들어온 우선 요청·변경은 쓰기가 끝난 뒤 다음 결정에 반영된다
--     (onWriteStarted 가 PriorityRequestedAt 과 Dirty 를 비우고, 그 뒤 들어온 것은 남는다).
--   · 쓰기가 실패하면(onWriteFinished(ok=false)) Dirty 를 되돌리고 LastWriteAt 은 바꾸지 않으며, 다음 시도는 RetryAfter(= 지금 + RetryBaseDelay) 이후.
--     실패 뒤에는 RetryAfter 가 0 보다 큰 동안(= 아직 성공한 쓰기가 없는 동안) RetryAfter 시각에 다시 저장을 시작한다(주기를 기다리지 않는다).
--     이 재시도의 Reason 은 "Auto" 다(우선 요청 여부는 실패하면서 사라진다).
--   · 해제(release)·BindToClose 저장은 이 스케줄러를 거치지 않는다(DataSession 이 바로 쓴다).

local SaveScheduler = {}

-- 첫 주기 저장 시각을 흩뜨리는 비율 범위: AutoSaveInterval × (JITTER_MIN + JITTER_SPAN × random). 규칙 상수라서 코드에 둔다(게임플레이 수치 아님).
local JITTER_MIN = 0.5
local JITTER_SPAN = 0.5

export type State = {
	Dirty: boolean, -- 마지막 쓰기 시작 이후 프로필이 바뀌었는가
	PriorityRequestedAt: number?, -- 아직 처리하지 않은 우선 저장의 첫 요청 시각(없으면 nil)
	LastWriteAt: number, -- 마지막으로 쓰기를 시작한 시각(없으면 -math.huge)
	NextAutoSaveAt: number,
	Writing: boolean,
	RetryAfter: number, -- 실패 뒤 이 시각 전에는 다시 시작하지 않는다(0 = 제한 없음)
}

export type Decision = {
	Action: string, -- "Save" | "None"
	Reason: string?, -- "Auto" | "Priority" (Action == "Save" 일 때. 둘 다 해당하면 "Priority")
	WaitUntil: number?, -- Action == "None" 이고 저장이 예정돼 있을 때 그 시각(스케줄러 틱 계산·시험용). 예정이 없으면 nil
}

-- 새 상태. 첫 주기 저장 시각은 now + AutoSaveInterval × (0.5 + 0.5 × random) (플레이어들이 같은 순간에 몰려 저장하지 않게 흩뜨린다). random ∈ [0, 1)
function SaveScheduler.new(cfg: any, now: number, random: number): State
	return {
		Dirty = false,
		PriorityRequestedAt = nil,
		LastWriteAt = -math.huge,
		NextAutoSaveAt = now + cfg.AutoSaveInterval * (JITTER_MIN + JITTER_SPAN * random),
		Writing = false,
		RetryAfter = 0,
	}
end

-- 프로필이 바뀌었다(Dirty = true).
function SaveScheduler.markDirty(state: State)
	state.Dirty = true
end

-- 우선 저장을 요청한다(Dirty = true 도 함께). 이미 대기 중인 요청이 있으면 첫 요청 시각을 유지한다(합치기).
function SaveScheduler.requestPriority(state: State, now: number)
	state.Dirty = true
	if state.PriorityRequestedAt == nil then
		state.PriorityRequestedAt = now
	end
end

-- 지금 저장을 시작해야 하는가. 상태를 바꾸지 않는다(결정만).
function SaveScheduler.decide(cfg: any, state: State, now: number): Decision
	if state.Writing then
		return { Action = "None" }
	end
	-- 어떤 저장이든 이 시각 전에는 시작하지 않는다
	local earliest = math.max(state.LastWriteAt + cfg.MinWriteInterval, state.RetryAfter)

	local priorityAt: number? = nil
	if state.Dirty and state.PriorityRequestedAt ~= nil then
		priorityAt = math.max(state.PriorityRequestedAt + cfg.PriorityCoalesceDelay, earliest)
	end
	local autoAt = math.max(state.NextAutoSaveAt, earliest)
	if state.Dirty and state.RetryAfter > 0 then
		autoAt = math.min(autoAt, math.max(state.RetryAfter, earliest)) -- 실패한 쓰기의 재시도
	end

	if priorityAt ~= nil and now >= priorityAt then
		return { Action = "Save", Reason = "Priority" }
	end
	if now >= autoAt then
		return { Action = "Save", Reason = "Auto" }
	end
	local waitUntil = autoAt
	if priorityAt ~= nil then
		waitUntil = math.min(waitUntil, priorityAt)
	end
	return { Action = "None", WaitUntil = waitUntil }
end

-- 저장을 시작했다: Writing = true, LastWriteAt = now, NextAutoSaveAt = now + AutoSaveInterval, Dirty = false, PriorityRequestedAt = nil.
function SaveScheduler.onWriteStarted(cfg: any, state: State, now: number)
	state.Writing = true
	state.LastWriteAt = now
	state.NextAutoSaveAt = now + cfg.AutoSaveInterval
	state.Dirty = false
	state.PriorityRequestedAt = nil
end

-- 저장이 끝났다. ok == false 면 Dirty = true 로 되돌리고(데이터가 아직 저장되지 않았다), RetryAfter = now + cfg.RetryBaseDelay, 성공하면 RetryAfter = 0. Writing = false.
function SaveScheduler.onWriteFinished(cfg: any, state: State, now: number, ok: boolean)
	state.Writing = false
	if ok then
		state.RetryAfter = 0
	else
		state.Dirty = true
		state.RetryAfter = now + cfg.RetryBaseDelay
	end
end

return SaveScheduler
