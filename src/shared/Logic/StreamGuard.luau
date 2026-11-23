--!strict
-- [순수] 스트리밍 지형 보호 규칙(D-411). 설명: docs/map/README.md "스트리밍 순서와 지형 보호".
-- 클라이언트 컨트롤러(TerrainGuardController)가 파트 아래에 지형이 있는지 레이로 확인한 결과를 넘기면, 보일지·기다릴지·포기하고 보일지를 정한다.
-- 이 모듈은 Roblox 를 모르고 require 도 없다(설정 표는 인자로 받는다).

local StreamGuard = {}

export type Decision = "Show" | "Wait" | "GiveUp"

-- 보호할 폴더(Workspace.Map 의 바로 아래 자식) 이름인가
function StreamGuard.isGuarded(folders: { string }, name: string): boolean
	return table.find(folders, name) ~= nil
end

-- 레이 결과로 정한다.
--   grounded = 아래에 지형이 있다 → "Show"(보인다)
--   없고 대기한 시간(now - since)이 giveUpSeconds 미만 → "Wait"(숨긴 채 다시 확인)
--   없고 그 이상 → "GiveUp"(지형이 끝내 안 오므로 그냥 보인다)
-- 시각이 거꾸로 가거나(since > now) 숫자가 이상하면 대기한 시간을 0 으로 본다.
function StreamGuard.decide(grounded: boolean, since: number, now: number, giveUpSeconds: number): Decision
	if grounded then
		return "Show"
	end
	local waited = now - since
	if waited ~= waited or waited < 0 then
		waited = 0
	end
	if waited >= giveUpSeconds then
		return "GiveUp"
	end
	return "Wait"
end

-- 다음에 다시 확인할 시각
function StreamGuard.nextCheck(now: number, retrySeconds: number): number
	return now + math.max(retrySeconds, 0)
end

return StreamGuard
