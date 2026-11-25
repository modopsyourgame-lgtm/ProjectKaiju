--!strict
-- [순수] 스트리밍 지형 보호 규칙(D-411). 설명: docs/map/README.md "스트리밍 순서와 지형 보호".
-- 클라이언트 컨트롤러(TerrainGuardController)의 지형 검사 결과로 표시 여부와 대기 간격을 정한다.
-- 이 모듈은 Roblox 를 모르고 require 도 없다(설정 표는 인자로 받는다).

local StreamGuard = {}

export type Decision = "Show" | "Wait" | "WaitSlow"

-- 보호할 폴더(Workspace.Map 의 바로 아래 자식) 이름인가
function StreamGuard.isGuarded(folders: { string }, name: string): boolean
	return table.find(folders, name) ~= nil
end

export type Footprint = "Tree" | "Road" | "Center"

-- Tree 오프셋은 월드 X·Z, Road의 두 번째 오프셋은 도로 진행축 거리다.
-- 예산 소진(nil) 시 검사 위치를 유지하고, 지형 누락(false) 시 다음 시도는 중심부터 시작한다.
function StreamGuard.checkFootprint(
	kind: Footprint,
	length: number,
	cfg: any,
	first: number,
	budget: number,
	probe: (number, number, boolean) -> boolean
): (boolean?, number, number)
	local extent = if kind == "Road" then length * cfg.RoadEndFraction else 0
	local steps = math.ceil(extent / cfg.RoadSampleSpacing)
	local count = if kind == "Tree" then 5 else 1 + 2 * steps
	local index = first
	local used = 0
	while index <= count and used < budget do
		local x, z = 0, 0
		if index > 1 then
			local sign = if index % 2 == 0 then 1 else -1
			if kind == "Road" then
				z = sign * (steps - math.floor((index - 2) / 2)) * extent / steps
			elseif index <= 3 then
				x = sign * cfg.TreeProbeRadius
			else
				z = sign * cfg.TreeProbeRadius
			end
		end
		used += 1
		if not probe(x, z, index == 1) then
			return false, 1, used
		end
		index += 1
	end
	return if index > count then true else nil, index, used
end

function StreamGuard.hasGround(groundY: number?, minimumY: number?): boolean
	return groundY ~= nil and (minimumY == nil or groundY >= minimumY)
end

-- 맵 밖에는 받을 지형이 없다. 그 방향은 줄기 위치에서 확인한다.
function StreamGuard.treeProbeAxis(center: number, offset: number, mapHalf: number): number
	local target = center + offset
	return if math.abs(target) >= mapHalf then center else target
end

-- 레이 결과로 정한다.
--   grounded = 아래에 지형이 있다 → "Show"(보인다)
--   없고 대기한 시간(now - since)이 slowAfterSeconds 미만 → "Wait"(숨긴 채 다시 확인)
--   없고 그 이상 → "WaitSlow"(숨긴 채 더 드물게 확인)
-- 시각이 거꾸로 가거나(since > now) 숫자가 이상하면 대기한 시간을 0 으로 본다.
function StreamGuard.decide(grounded: boolean, since: number, now: number, slowAfterSeconds: number): Decision
	if grounded then
		return "Show"
	end
	local waited = now - since
	if waited ~= waited or waited < 0 then
		waited = 0
	end
	if waited >= slowAfterSeconds then
		return "WaitSlow"
	end
	return "Wait"
end

-- 다음에 다시 확인할 시각
function StreamGuard.nextCheck(now: number, retrySeconds: number): number
	return now + math.max(retrySeconds, 0)
end

return StreamGuard
