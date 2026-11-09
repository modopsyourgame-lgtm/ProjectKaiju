--!strict
-- [순수] 부활/전환 대기 타이머 계산. 현재 시각(now)은 항상 인자로 넣는다(서버: workspace:GetServerTimeNow()).
-- 시각 단위는 초. 계약: docs/stages/stage-1.md §3.3

local RespawnTimer = {}

-- 표시용 정수 초를 계산할 때 부동소수 오차를 흡수하는 허용오차(초). 게임플레이 수치가 아니라 수치 오차 처리용 상수다.
-- 서버 시각(GetServerTimeNow, 1.7e9 안팎)은 배정밀도로 약 2.4e-7 단위라서 그보다 큰 값으로 잡는다.
local DISPLAY_EPSILON = 1e-6

-- 기준 시각 + 대기 시간 = 준비 시각. duration 이 음수면 0 으로 본다.
function RespawnTimer.deadline(startedAt: number, duration: number): number
	return startedAt + math.max(0, duration)
end

-- 남은 시간(초, 소수 포함). 이미 지났으면 0
function RespawnTimer.remaining(deadline: number, now: number): number
	return math.max(0, deadline - now)
end

-- 준비되었는가: now >= deadline (경계값 포함)
function RespawnTimer.isReady(deadline: number, now: number): boolean
	return now >= deadline
end

-- 화면 표시용 남은 정수 초 = ceil(remaining). 부동소수 오차(예: 14.0000001)로 한 칸 튀지 않게 작은 허용오차를 둔다.
-- 최소 0 이다(남은 시간이 허용오차 이하이면 0).
function RespawnTimer.secondsLeft(deadline: number, now: number): number
	local left = RespawnTimer.remaining(deadline, now)
	-- math.max(0, …) 순서 주의: ceil(-1e-6) 은 -0 인데, 0 이 첫 인자라서 +0 이 반환된다
	return math.max(0, math.ceil(left - DISPLAY_EPSILON))
end

return RespawnTimer
