--!strict
-- [순수] 기지 반파·재건 상태 기계(8단계 base-logic). 계약: docs/stages/stage-8.md §3.2, 결정 D-203·D-205.
-- 사양: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다."
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 기지마다 Status 하나(서버 BaseService 가 보관). 시각 now 는 서버 시계(workspace:GetServerTimeNow())를 연결부가 넘긴다.
-- cfg = { HalfDestroyedRatio: number, RebuildSeconds: number } (Config.Base 에서 연결부가 뽑는다. Debug.Base.RebuildTimeScale 은 연결부가 RebuildSeconds 에 곱해 넘긴다). 설정 오류(비유한·HalfDestroyedRatio 가 0 초과 1 이하가 아님·RebuildSeconds <= 0)는 error.
-- 함수는 입력 Status 를 바꾸지 않고 새 Status 를 돌려준다(상태가 안 바뀌면 같은 표를 그대로 돌려줘도 된다). 외부 값(ratio·now)이 비정상이면 오류 대신 "상태 그대로".
--
-- ■ State = { Intact, HalfDestroyed }(문자열 = Names.BaseState 와 같다). Status = { State, RebuildAt?, EnteredAt? } — HalfDestroyed 일 때만 RebuildAt(재건 시각)·EnteredAt(진입 시각)이 있다.
-- ■ new() → Intact Status.
-- ■ onRatio(cfg, status, ratio, now) → (Status, event: string?): 구조물 HP 합계 비율이 바뀐 뒤 부른다.
--     · Intact 이고 ratio 가 유한하며 ratio <= cfg.HalfDestroyedRatio(**경계 포함** — 정확히 50% 도 반파)이고 now 가 유한하면 → HalfDestroyed 로 진입: RebuildAt = now + cfg.RebuildSeconds, EnteredAt = now, event = Event.HalfDestroyed.
--       now 가 비유한이면 진입하지 않는다(시각 없이 재건 시각을 정할 수 없다 — 다음 호출이 다시 판정한다).
--     · **진입은 한 번뿐이다**: 이미 HalfDestroyed 이면 ratio 가 더 내려가도(0 까지) 상태·RebuildAt 은 그대로이고 event = nil(반파 중 추가 피해는 타이머를 늘리지 않는다). ratio 가 다시 올라가도(복구 없음) 그대로.
--     · ratio 가 비유한이면(NaN 등) 항상 그대로.
-- ■ check(cfg, status, now) → (Status, event: string?): 낮은 빈도(Config.Base.CheckInterval) 틱마다 부른다.
--     · HalfDestroyed 이고 now 가 유한하며 now >= RebuildAt(경계 포함)이면 → Intact 로 돌아가고 event = Event.Rebuilt(그 순간 연결부가 장부를 전부 복구한다). 한 번만 나온다(Intact 에서는 event 없음).
--     · 시계 비정상: now 가 비유한이면 그대로. 서버 시계가 뒤로 가서 RebuildAt - now > cfg.RebuildSeconds 이면(30분보다 오래 기다리게 되는 상태) RebuildAt = now + cfg.RebuildSeconds, EnteredAt = now 로 줄인다(event 없음) —
--       어떤 시계 이상에도 재건 대기는 RebuildSeconds 를 넘지 않는다. 그 밖(정상 대기)은 그대로.
-- ■ remaining(status, now) → number: HalfDestroyed 이고 now 가 유한하면 max(0, RebuildAt - now), 그 밖(Intact·now 비유한)은 0. 알림 문구의 '남은 분'과 기지 폴더 표시에 쓴다.
-- ■ isHalfDestroyed(status) → boolean.

local BaseStatus = {}

export type Status = { State: string, RebuildAt: number?, EnteredAt: number? }
export type Cfg = { HalfDestroyedRatio: number, RebuildSeconds: number }

BaseStatus.State = { Intact = "Intact", HalfDestroyed = "HalfDestroyed" }
BaseStatus.Event = { HalfDestroyed = "HalfDestroyed", Rebuilt = "Rebuilt" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function checkCfg(cfg: Cfg)
	if
		type(cfg) ~= "table"
		or not isFinite(cfg.HalfDestroyedRatio)
		or cfg.HalfDestroyedRatio <= 0
		or cfg.HalfDestroyedRatio > 1
	then
		error("BaseStatus: HalfDestroyedRatio 는 0 초과 1 이하의 유한한 수여야 한다")
	end
	if not isFinite(cfg.RebuildSeconds) or cfg.RebuildSeconds <= 0 then
		error("BaseStatus: RebuildSeconds 는 유한한 양수여야 한다")
	end
end

function BaseStatus.new(): Status
	return { State = BaseStatus.State.Intact }
end

function BaseStatus.onRatio(cfg: Cfg, status: Status, ratio: number, now: number): (Status, string?)
	checkCfg(cfg)
	if status.State ~= BaseStatus.State.Intact then
		return status, nil -- 이미 반파: 진입은 한 번뿐(타이머 불연장)
	end
	if not isFinite(ratio) or not isFinite(now) then
		return status, nil
	end
	if ratio <= cfg.HalfDestroyedRatio then -- 경계 포함
		return {
			State = BaseStatus.State.HalfDestroyed,
			RebuildAt = now + cfg.RebuildSeconds,
			EnteredAt = now,
		},
			BaseStatus.Event.HalfDestroyed
	end
	return status, nil
end

function BaseStatus.check(cfg: Cfg, status: Status, now: number): (Status, string?)
	checkCfg(cfg)
	if status.State ~= BaseStatus.State.HalfDestroyed or not isFinite(now) then
		return status, nil
	end
	local rebuildAt = status.RebuildAt
	if rebuildAt == nil or not isFinite(rebuildAt) then
		return status, nil
	end
	if now >= rebuildAt then -- 경계 포함
		return { State = BaseStatus.State.Intact }, BaseStatus.Event.Rebuilt
	end
	if rebuildAt - now > cfg.RebuildSeconds then -- 시계가 뒤로 가도 대기는 RebuildSeconds 를 넘지 않는다
		return {
			State = BaseStatus.State.HalfDestroyed,
			RebuildAt = now + cfg.RebuildSeconds,
			EnteredAt = now,
		},
			nil
	end
	return status, nil
end

function BaseStatus.remaining(status: Status, now: number): number
	if status.State ~= BaseStatus.State.HalfDestroyed or not isFinite(now) then
		return 0
	end
	local rebuildAt = status.RebuildAt
	if rebuildAt == nil or not isFinite(rebuildAt) then
		return 0
	end
	return math.max(0, rebuildAt - now)
end

function BaseStatus.isHalfDestroyed(status: Status): boolean
	return status.State == BaseStatus.State.HalfDestroyed
end

return BaseStatus
