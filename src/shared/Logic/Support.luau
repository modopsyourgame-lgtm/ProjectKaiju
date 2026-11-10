--!strict
-- [순수] 지지 붕괴(9a destruct-logic). 계약: docs/stages/stage-9a.md §3.2, 결정 D-221. 사양: "아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다."
-- 이 모듈은 Roblox 를 모른다(require 금지). 조각은 BuildingManifest.index 의 번호(1..Count)로 다룬다. 시간은 조각 수 + 간선 수에 선형(대형 건물도 한 번의 너비 우선 탐색).
--
-- ■ Alive = { [number]: boolean } — 번호 → 서 있는가(true). 건물 하나의 상태 객체이며 **이 모듈의 remove 만 변경한다**(나머지 함수는 입력 불변). nil 인 번호는 없는 조각(서 있지 않음).
-- ■ 접지 규칙(OR): 조각이 **서 있으려면** (a) SupportedBy 가 빈 조각(Grounded = 접지)이거나 (b) SupportedBy 중 **서 있는** 조각이 하나라도 있어야 한다(그 조각 자신도 같은 규칙으로 서 있다).
--   서 있는 접지 조각에서 시작해 Supports(역방향 간선)를 따라 퍼지는 너비 우선 탐색으로 한 번에 판정한다. 아래층 한 칸이 사라져도 좌우 칸이 받치면 위는 무너지지 않는다.
-- ■ newAlive(index) → Alive: 모든 조각 true.
-- ■ unsupported(index, alive) → { number }: alive 가 true 인데 접지와 끊긴 조각 번호(오름차순). 입력 불변.
-- ■ remove(index, alive, removed) → collapsed: **alive 를 변경한다**. removed 의 (서 있는) 조각을 죽이고, 그 결과 접지와 끊긴 조각들도 죽인다(연쇄 붕괴는 한 번의 탐색으로 끝난다).
--     반환 = 이번에 추가로 무너진 조각 번호(오름차순, removed 에 든 번호는 제외). 범위 밖·이미 죽은 번호는 무시. 같은 조각을 두 번 센 일 없음.
-- ■ aliveCount(alive) → number, aliveVolume(index, alive) → number: 서 있는 조각 수·부피 합(Volumes 합).
-- ■ standingRatio(index, alive) → number: aliveVolume / TotalVolume(0~1).

local Support = {}

export type Alive = { [number]: boolean }

function Support.newAlive(index: any): Alive
	local alive: Alive = {}
	for i = 1, index.Count do
		alive[i] = true
	end
	return alive
end

-- 서 있는 접지 조각에서 Supports(역방향 간선)를 따라 퍼지는 너비 우선 탐색. visited[i] = 접지와 이어져 서 있는 조각. 조각 수 + 간선 수에 선형.
local function reach(index: any, alive: Alive): { [number]: boolean }
	local visited: { [number]: boolean } = {}
	local queue: { number } = {}
	local tail = 0
	for _, i in index.Grounded do
		if alive[i] == true and not visited[i] then
			visited[i] = true
			tail += 1
			queue[tail] = i
		end
	end
	local head = 1
	local supports = index.Supports
	while head <= tail do
		local piece = queue[head]
		head += 1
		for _, above in supports[piece] do
			if alive[above] == true and not visited[above] then
				visited[above] = true
				tail += 1
				queue[tail] = above
			end
		end
	end
	return visited
end

function Support.unsupported(index: any, alive: Alive): { number }
	local visited = reach(index, alive)
	local result = {}
	for i = 1, index.Count do
		if alive[i] == true and not visited[i] then
			table.insert(result, i)
		end
	end
	return result
end

function Support.remove(index: any, alive: Alive, removed: { number }): { number }
	local count = index.Count
	local changed = false
	for _, i in removed do
		if type(i) == "number" and i >= 1 and i <= count and i == math.floor(i) and alive[i] == true then
			alive[i] = false
			changed = true
		end
	end
	if not changed then
		return {}
	end
	local visited = reach(index, alive)
	local collapsed = {}
	for i = 1, count do
		if alive[i] == true and not visited[i] then
			alive[i] = false
			table.insert(collapsed, i)
		end
	end
	return collapsed
end

function Support.aliveCount(alive: Alive): number
	local total = 0
	for _, standing in alive do
		if standing == true then
			total += 1
		end
	end
	return total
end

function Support.aliveVolume(index: any, alive: Alive): number
	local total = 0
	local volumes = index.Volumes
	for i = 1, index.Count do
		if alive[i] == true then
			total += volumes[i]
		end
	end
	return total
end

function Support.standingRatio(index: any, alive: Alive): number
	local total = index.TotalVolume
	if total <= 0 then
		return 0
	end
	return Support.aliveVolume(index, alive) / total
end

return Support
