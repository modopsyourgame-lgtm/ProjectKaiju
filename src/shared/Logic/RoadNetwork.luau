--!strict
-- [순수] 도로망(3a단계 roads). 계약: docs/stages/stage-3a.md §3.7, 결정 D-061.
--
-- 입력 노드(도시 허브·마을 입구·기지 정문)를 잇는 연결 그래프를 만든다. 건물보다 "먼저" 만든다(건물이 도로를 비켜서 선다).
-- 알고리즘(결과는 결정적이다: 정렬·고정 순회만 쓰고 pairs 순서에 기대지 않는다):
--   1. Config.Map.Roads.CellSize 격자 위 4방향 A*(셀 중심 사이를 잇는 이동). 비용: 육지 LandCost, 강 위 RiverCost 배율(다리는 되도록 짧게).
--      이미 깔린 도로를 다시 쓰는 이동은 값이 싸다(길이 한 줄로 합쳐진다). 방향을 바꾸는 이동에 아주 작은 벌점을 줘서 계단 대신 직선을 고른다.
--   2. 물 판정 = 한 점이 "물 위"인가: 바다(Coast.isSea 또는 물 격자 Sea) 이거나 강 중심선까지 거리 <= 폭/2 + 여유(표본 간격의 절반).
--      이동 한 칸을 표본 격자(셀 길이를 정수로 나눈 간격, 기본 설정에서 10 studs)로 훑어 물 위 표본을 센다. 격자 표본의 간격이 강 폭보다 훨씬 좁아서 좁은 지류도 놓치지 않고,
--      "여유"가 있어 표본 사이에서 강 가장자리를 스치는 경우도 다리 안에 들어온다.
--   3. 바다·맵 밖은 지나갈 수 없다. 강은 다리로만: 폭 >= WideRiverWidth 인 강 위 표본이 있는 이동은 막는다(하류 회피).
--      다리 한 구간 = 한 직선 위에서 이어진 물 위 표본 + 양쪽 육지 표본 1개씩 → 길이 <= Map.MaxBridgeLength.
--      물 위에서는 방향을 바꾸거나 다른 도로가 교차·합류할 수 없으므로(A* 규칙) 다리는 항상 한 직선이고, 그 직선 위의 물 구간 길이는 이동마다 미리 계산해서
--      기준을 넘는 이동은 처음부터 막는다(재탐색이 필요 없다. 그래서 Roads.MaxRetries 는 쓰지 않는다).
--   4. 연결: 후보쌍 = 노드마다 가까운 NeighborLinks 개(거리 오름차순, 동률은 Id 순). 쌍을 유클리드 거리 오름차순으로 A* 시도 → 합집합(union-find)에 새로 이어지는 쌍만 채택(MST 성격).
--      후보쌍만으로 한 덩어리가 안 되면 서로 다른 덩어리 사이의 모든 쌍을 거리순으로 시도한다. 그래도 안 되면 error(고립된 노드 Id 를 메시지에 담는다).
--   5. 연결된 뒤 ExtraLinks 개까지 순환 도로: 아직 안 이은 후보쌍 중 지금 도로망으로 돌아가는 길이(우회)가 가장 긴 쌍부터, 새 도로 칸이 생기는 경우만.
--   6. 합쳐진 도로 칸 집합에서 직선 선분을 뽑는다: 갈림길·꺾임·노드 연결점에서만 끊고, 그 사이 같은 방향 구간은 한 선분이다.
--      강 위 구간은 Segment 가 아니라 Bridge 로 분리한다(Bridge 의 두 끝은 육지 표본 점).
--   7. 장애물(기지 영역·구조물 사각형): build 의 세 번째 인자. 도로(폭/2)가 사각형에 닿는 이동은 처음부터 막고(표본 격자 점이 키운 사각형 안이면 막힘),
--      노드 연결점도 "키운 사각형 밖 + 노드→연결점 직선이 키운 사각형에 닿지 않는" 셀만 고른다. 정문 노드는 영역 바깥(GateOutset)에 있어서 예외가 필요 없다.
--      그래서 간선도로·다리는 기지 영역과 구조물 위를 지나지 않는다(MapPlan.validate 가 같은 규칙을 다시 검사한다).
-- 노드 좌표 자체는 격자 중심으로 맞추지 않는다: 노드마다 가까운 "육지이고 직선 연결이 물에 닿지 않는" 셀 중심(연결점)을 찾아 노드에서 연결점까지 짧은 연결 선분(Arterial)을 더한다.
-- 스트림 RoadTiebreak 는 쓰지 않는다(동률은 정렬로 풀린다). 무거운 반복에서 ctx.Step().
--
-- 장애물(obstacles, 선택): { Id, x0, z0, x1, z1 } 목록(축 정렬 사각형, 월드 좌표). 없으면 장애물 없음.
-- ctx 에서 읽는 것: Cfg(= Config.Map 섹션), Kit(Coast·River·NavMask 가 있는 모듈 묶음), Coast, Rivers, Water(WaterGrid, 없어도 된다), Step(선택).

local RoadNetwork = {}

export type Point = { x: number, z: number }
export type NodeInput = { Id: string, Kind: string, x: number, z: number } -- Id: "Hub:<ZoneId>" | "Town:<TownId>" | "Gate:<BaseId>", Kind: Data/MapKinds.NodeKinds
export type Node = { Id: string, Kind: string, x: number, z: number }
export type Segment = { Id: string, Kind: string, A: Point, B: Point, Width: number } -- Kind "Arterial", Id "RA<5자리>"
export type Bridge = {
	Id: string, -- "BR<3자리>"
	A: Point, -- 육지 쪽 끝
	B: Point,
	Width: number, -- Roads.BridgeWidth
	Length: number, -- |AB| (<= Map.MaxBridgeLength)
	RiverId: string, -- 건너는 강
	EdgeId: string,
}
export type Edge = { Id: string, A: string, B: string, SegmentIds: { string }, BridgeIds: { string }, Length: number } -- "RE<3자리>"
export type Obstacle = { Id: string, x0: number, z0: number, x1: number, z1: number } -- 도로가 지나면 안 되는 사각형(기지 영역·구조물)
export type Roads = { Nodes: { Node }, Edges: { Edge }, Segments: { Segment }, Bridges: { Bridge } }

-- 알고리즘 상수(게임플레이 수치가 아니라 경로 탐색의 모양을 정하는 값이다. 바꿔도 도로망의 "규칙"은 그대로다)
local SEA_CLASS = 1 -- Data/MapKinds.WaterClass.Sea 와 같은 값(NavMask 와 같은 방식으로 순수 모듈에 사본을 둔다)
local ANCHOR_RING = 3 -- 노드의 연결점 후보로 보는 셀 반경
local TURN_COST = 0.1 -- 방향을 바꿀 때 더하는 비용(셀 한 칸 비용 대비)
local REUSE_FACTOR = 0.5 -- 이미 깔린 도로 칸을 다시 쓸 때의 비용 배율(트리 도로에만)
local MIN_DETOUR = 1.25 -- 순환 도로는 현재 우회가 직선거리의 이 배수보다 클 때만
local STEP_EVERY = 256 -- A* 확장 몇 번마다 ctx.Step() 을 부르는가

-- 방향 1=동(+x) 2=남(+z) 3=서 4=북. 비트 = 2^(d-1)
local DIR_DC = { 1, 0, -1, 0 }
local DIR_DR = { 0, 1, 0, -1 }

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

local function opposite(d: number): number
	return (d + 1) % 4 + 1
end

local function bitOf(d: number): number
	return bit32.lshift(1, d - 1)
end

-- 최소 힙(f, 순번 오름차순). 순번이 같은 f 를 FIFO 로 풀어서 결과가 결정적이다.
local function makeHeap()
	local fk: { number } = {}
	local sk: { number } = {}
	local vk: { number } = {}
	local count = 0
	local function less(a: number, b: number): boolean
		return fk[a] < fk[b] or (fk[a] == fk[b] and sk[a] < sk[b])
	end
	local function swap(a: number, b: number)
		fk[a], fk[b] = fk[b], fk[a]
		sk[a], sk[b] = sk[b], sk[a]
		vk[a], vk[b] = vk[b], vk[a]
	end
	local function push(f: number, seq: number, value: number)
		count += 1
		fk[count], sk[count], vk[count] = f, seq, value
		local i = count
		while i > 1 do
			local parent = i // 2
			if less(i, parent) then
				swap(i, parent)
				i = parent
			else
				break
			end
		end
	end
	local function pop(): number
		local top = vk[1]
		fk[1], sk[1], vk[1] = fk[count], sk[count], vk[count]
		fk[count], sk[count], vk[count] = nil, nil, nil
		count -= 1
		local i = 1
		while true do
			local left = i * 2
			local right = left + 1
			local smallest = i
			if left <= count and less(left, smallest) then
				smallest = left
			end
			if right <= count and less(right, smallest) then
				smallest = right
			end
			if smallest == i then
				break
			end
			swap(i, smallest)
			i = smallest
		end
		return top
	end
	local function size(): number
		return count
	end
	return { push = push, pop = pop, size = size }
end

-- 한 점의 "물" 기록: Kind = "Sea" | "Out"(맵 밖) | "River"
type Wet = { Kind: string, RiverId: string?, Width: number }
local SEA_WET: Wet = { Kind = "Sea", Width = 0 }
local OUT_WET: Wet = { Kind = "Out", Width = 0 }

-- 다리 길이가 상한을 넘는가: 물 위 표본 count 개 + 양쪽 육지 표본 1개씩 = (count + 1) 간격
local function bridgeTooLong(count: number, step: number, maxLength: number): boolean
	return (count + 1) * step > maxLength + 1e-6
end

local function checkConfig(ctx: any, cfg: any)
	if type(cfg) ~= "table" or type(cfg.Roads) ~= "table" then
		error("RoadNetwork.build: ctx.Cfg(Config.Map)와 Roads 섹션이 필요하다")
	end
	local kit = ctx.Kit
	if
		type(kit) ~= "table"
		or type(kit.Coast) ~= "table"
		or type(kit.River) ~= "table"
		or (ctx.Water ~= nil and type(kit.NavMask) ~= "table")
	then
		error("RoadNetwork.build: ctx.Kit 에 Coast·River(·NavMask) 모듈이 필요하다")
	end
	if type(ctx.Coast) ~= "table" or type(ctx.Rivers) ~= "table" then
		error("RoadNetwork.build: ctx.Coast 와 ctx.Rivers 가 필요하다")
	end
	local rc = cfg.Roads
	if not (type(cfg.Size) == "number" and cfg.Size > 0) then
		error("RoadNetwork.build: Config.Map.Size 는 0 보다 커야 한다")
	end
	if not (type(rc.CellSize) == "number" and rc.CellSize > 0 and cfg.Size / rc.CellSize >= 2) then
		error("RoadNetwork.build: Config.Map.Roads.CellSize 는 0 보다 크고 Size 의 절반 이하여야 한다")
	end
	for _, key in { "LandCost", "RiverCost", "ArterialWidth", "BridgeWidth", "WideRiverWidth" } do
		if not (type(rc[key]) == "number" and rc[key] > 0) then
			error("RoadNetwork.build: Config.Map.Roads." .. key .. " 는 0 보다 커야 한다")
		end
	end
	if not (type(rc.NeighborLinks) == "number" and rc.NeighborLinks >= 1) then
		error("RoadNetwork.build: Config.Map.Roads.NeighborLinks 는 1 이상이어야 한다")
	end
	if not (type(rc.ExtraLinks) == "number" and rc.ExtraLinks >= 0) then
		error("RoadNetwork.build: Config.Map.Roads.ExtraLinks 는 0 이상이어야 한다")
	end
	if not (type(cfg.MaxBridgeLength) == "number" and cfg.MaxBridgeLength > 0) then
		error("RoadNetwork.build: Config.Map.MaxBridgeLength 는 0 보다 커야 한다")
	end
	if not (type(cfg.Raster) == "table" and type(cfg.Raster.CellSize) == "number" and cfg.Raster.CellSize > 0) then
		error("RoadNetwork.build: Config.Map.Raster.CellSize 는 0 보다 커야 한다")
	end
end

-- 선분이 사각형(inflate 만큼 키움, 경계 포함)에 닿는가(축 정렬 사각형, 슬랩 방식)
local function segmentHitsRect(ax: number, az: number, bx: number, bz: number, o: Obstacle, inflate: number): boolean
	local t0, t1 = 0, 1
	local axes = {
		{ ax, bx - ax, o.x0 - inflate, o.x1 + inflate },
		{ az, bz - az, o.z0 - inflate, o.z1 + inflate },
	}
	for _, axis in axes do
		local origin, delta, lo, hi = axis[1], axis[2], axis[3], axis[4]
		if delta == 0 then
			if origin < lo or origin > hi then
				return false
			end
		else
			local ta, tb = (lo - origin) / delta, (hi - origin) / delta
			if ta > tb then
				ta, tb = tb, ta
			end
			t0, t1 = math.max(t0, ta), math.min(t1, tb)
			if t0 > t1 then
				return false
			end
		end
	end
	return true
end

local function checkObstacles(obstacles: { Obstacle }?)
	if obstacles == nil then
		return
	end
	if type(obstacles) ~= "table" then
		error("RoadNetwork.build: obstacles 는 사각형 목록이어야 한다")
	end
	for index, o in obstacles do
		if
			type(o) ~= "table"
			or type(o.Id) ~= "string"
			or type(o.x0) ~= "number"
			or type(o.z0) ~= "number"
			or type(o.x1) ~= "number"
			or type(o.z1) ~= "number"
			or not (o.x0 <= o.x1 and o.z0 <= o.z1)
		then
			error(
				"RoadNetwork.build: " .. index .. "번째 장애물이 올바르지 않다(Id, x0<=x1, z0<=z1 필요)"
			)
		end
	end
end

-- ctx = BuildContext(Water, Rivers, Coast, Cfg, Streams, Step). nodes 순서는 호출자가 정렬해서 준다(Id 오름차순).
-- obstacles = 도로가 비켜 가야 하는 사각형(기지 영역·구조물). 없어도 된다.
function RoadNetwork.build(ctx: any, nodes: { NodeInput }, obstacles: { Obstacle }?): Roads
	local cfg = ctx.Cfg
	checkConfig(ctx, cfg)
	checkObstacles(obstacles)
	local rc = cfg.Roads
	local Kit = ctx.Kit
	local coast, rivers, water = ctx.Coast, ctx.Rivers, ctx.Water
	local step: () -> () = ctx.Step or function() end

	-- ===== 노드 검사·정렬 =====
	local nodeList: { Node } = {}
	local seenIds: { [string]: boolean } = {}
	for index, input in nodes do
		if type(input) ~= "table" or type(input.Id) ~= "string" or input.Id == "" then
			error("RoadNetwork.build: " .. index .. "번째 노드에 Id 가 없다")
		end
		if seenIds[input.Id] then
			error("RoadNetwork.build: 노드 Id 가 겹친다: " .. input.Id)
		end
		seenIds[input.Id] = true
		if type(input.Kind) ~= "string" then
			error("RoadNetwork.build: 노드 " .. input.Id .. " 에 Kind 가 없다")
		end
		local x, z = input.x, input.z
		if
			not (
				type(x) == "number"
				and type(z) == "number"
				and x == x
				and z == z
				and math.abs(x) < 1e9
				and math.abs(z) < 1e9
			)
		then
			error("RoadNetwork.build: 노드 " .. input.Id .. " 의 좌표가 올바르지 않다")
		end
		table.insert(nodeList, { Id = input.Id, Kind = input.Kind, x = round2(x), z = round2(z) })
	end
	table.sort(nodeList, function(a, b)
		return a.Id < b.Id
	end)
	local nodeCount = #nodeList

	-- ===== 격자·표본 격자 =====
	local size = cfg.Size
	local half = size / 2
	local cell = rc.CellSize
	local cols = math.ceil(size / cell)
	local rows = cols
	local origin = -half
	local landCost, riverCost = rc.LandCost, rc.RiverCost
	local navMinWidth = cfg.NavMinWidth or math.huge
	local navBridgeCost = rc.NavBridgeCost or 0
	-- 경사 비용(D-377 2단계): ctx.HeightAt(도시·기지 평탄지까지 반영한 높이)이 있으면 한 칸 이동의 높이 차 1 stud 마다 landCost × SlopeCost 를 더한다(등고선을 따라가고 가파른 곳을 피한다)
	local heightAt: ((number, number) -> number)? = ctx.HeightAt
	local slopeCost = if heightAt ~= nil and cfg.Heights ~= nil then cfg.Heights.Roads.SlopeCost or 0 else 0
	local cellHeights: { [number]: number } = {}
	local wideWidth = rc.WideRiverWidth
	local maxBridge = cfg.MaxBridgeLength
	-- 표본 간격: 셀 길이를 정수 n 으로 나눈다(셀 중심이 표본 격자 위에 놓이게). 간격 <= min(Raster.CellSize, 셀/4)/2
	local n = math.max(1, math.ceil(cell / (math.min(cfg.Raster.CellSize, cell / 4) / 2)))
	local sampleStep = cell / n
	local margin = sampleStep / 2
	local centerX0 = origin + cell / 2 -- 열 0 의 셀 중심 x (z 도 같은 식)
	local OFF = n
	local SPAN = cols * n + 2 * n + 2

	-- 물 격자(Terrain.Water)의 셀 종류. 격자가 없으면 육지(0)
	local function gridClass(x: number, z: number): number
		if water == nil then
			return 0
		end
		return Kit.NavMask.classAt(water, x, z)
	end

	-- 점 (x, z) 의 물 기록(마진 포함). 물이 아니면 nil. 해석적 판정(Coast.isSea·강 중심선 거리 <= 폭/2 + 여유)과
	-- 물 격자 판정(셀 중심 표본)을 모두 물로 친다 → 어느 쪽 기준으로 검사해도 도로는 물 위에 없다.
	local function wetAtPoint(x: number, z: number): Wet?
		if x < -half or x > half or z < -half or z > half then
			return OUT_WET
		end
		local class = gridClass(x, z)
		if class == SEA_CLASS or Kit.Coast.isSea(coast, x, z) then
			return SEA_WET
		end
		local hit = Kit.River.query(rivers, x, z)
		if hit ~= nil and (class ~= 0 or hit.Distance <= hit.Width / 2 + margin) then
			return { Kind = "River", RiverId = hit.RiverId, Width = hit.Width }
		end
		return nil
	end

	-- 마진 없는 판정(노드 자체용): 바다·강 안이 아니면 육지
	local function exactDry(x: number, z: number): boolean
		if x < -half or x > half or z < -half or z > half then
			return false
		end
		if Kit.Coast.isSea(coast, x, z) or gridClass(x, z) == SEA_CLASS then
			return false
		end
		local hit = Kit.River.query(rivers, x, z)
		return not (hit ~= nil and hit.Inside)
	end

	-- 표본 격자 (i, j) 의 물 기록(캐시). false = 육지
	local wetCache: { [number]: Wet | boolean } = {}
	local function wetAtLattice(i: number, j: number): Wet?
		local x = centerX0 + i * sampleStep
		local z = centerX0 + j * sampleStep
		if x < -half or x > half or z < -half or z > half then
			return OUT_WET
		end
		local key = (i + OFF) * SPAN + (j + OFF)
		local cached = wetCache[key]
		if cached == nil then
			local wet = wetAtPoint(x, z)
			if wet == nil then
				wetCache[key] = false
				return nil
			end
			wetCache[key] = wet
			return wet
		end
		if cached == false then
			return nil
		end
		return cached :: Wet
	end

	-- 건널 수 없는 물인가: 바다·맵 밖·폭이 넓은 강
	local function impassable(wet: Wet): boolean
		return wet.Kind ~= "River" or wet.Width >= wideWidth
	end

	-- 표본 (i, j) 가 속한 물 구간(축 방향 (di, dj)): 이어진 물 위 표본 수. 건널 수 없는 물이 섞이거나 상한을 넘으면 math.huge.
	local function runCount(i: number, j: number, di: number, dj: number): number
		local first = wetAtLattice(i, j)
		if first == nil or impassable(first) then
			return math.huge
		end
		local count = 1
		for _, sign in { 1, -1 } do
			local p = 1
			while true do
				local wet = wetAtLattice(i + sign * p * di, j + sign * p * dj)
				if wet == nil then
					break
				end
				if impassable(wet) then
					return math.huge
				end
				count += 1
				p += 1
				if bridgeTooLong(count, sampleStep, maxBridge) then
					return math.huge
				end
			end
		end
		return count
	end

	-- ===== 장애물(기지 영역·구조물) =====
	-- 도로 중심선이 장애물 사각형을 (도로 폭/2)만큼 키운 것 안에 들어오면 도로가 장애물에 닿는다.
	-- 표본 격자 점마다 "막힘"을 미리 칠해 둔다(축 정렬 이동은 표본 간격보다 사각형이 훨씬 커서 놓치지 않는다).
	local obstacleList: { Obstacle } = obstacles or {}
	local obstacleReach = math.max(rc.ArterialWidth, rc.BridgeWidth) / 2
	local blockedLattice: { [number]: boolean } = {}
	local latticeMax = (cols - 1) * n -- 셀 중심이 놓이는 표본 번호의 상한(0 이 첫 셀 중심)
	for _, o in obstacleList do
		local i0 = math.max(0, math.ceil((o.x0 - obstacleReach - centerX0) / sampleStep - 1e-9))
		local i1 = math.min(latticeMax, math.floor((o.x1 + obstacleReach - centerX0) / sampleStep + 1e-9))
		local j0 = math.max(0, math.ceil((o.z0 - obstacleReach - centerX0) / sampleStep - 1e-9))
		local j1 = math.min(latticeMax, math.floor((o.z1 + obstacleReach - centerX0) / sampleStep + 1e-9))
		for i = i0, i1 do
			for j = j0, j1 do
				blockedLattice[(i + OFF) * SPAN + (j + OFF)] = true
			end
		end
		step()
	end
	local function latticeBlocked(i: number, j: number): boolean
		return blockedLattice[(i + OFF) * SPAN + (j + OFF)] == true
	end
	-- 선분이 (키운) 장애물 중 하나에 닿는가(노드 → 연결점 직선용)
	local function segmentBlocked(ax: number, az: number, bx: number, bz: number): boolean
		for _, o in obstacleList do
			if segmentHitsRect(ax, az, bx, bz, o, obstacleReach) then
				return true
			end
		end
		return false
	end

	-- ===== 이동(셀 중심 → 이웃 셀 중심) 정보 =====
	-- 이동 키: 동쪽 이동 = 셀 * 2, 남쪽 이동 = 셀 * 2 + 1(서·북 이동은 반대편 셀의 동·남 이동과 같은 키)
	local function moveKey(a: number, d: number): number
		if d == 1 then
			return a * 2
		elseif d == 2 then
			return a * 2 + 1
		elseif d == 3 then
			return (a - 1) * 2
		end
		return (a - cols) * 2 + 1
	end

	local function neighbor(a: number, d: number): number?
		local col, row = a % cols, a // cols
		local nc, nr = col + DIR_DC[d], row + DIR_DR[d]
		if nc < 0 or nc >= cols or nr < 0 or nr >= rows then
			return nil
		end
		return nr * cols + nc
	end

	local function dirBetween(a: number, b: number): number
		local d = b - a
		if d == 1 then
			return 1
		elseif d == cols then
			return 2
		elseif d == -1 then
			return 3
		elseif d == -cols then
			return 4
		end
		error("RoadNetwork.build: 내부 오류: 이웃이 아닌 셀 " .. a .. " → " .. b)
	end

	type MoveInfo = { Blocked: boolean, Wet: number, Navigable: boolean }
	local moveCache: { [number]: MoveInfo } = {}
	local function moveInfo(key: number): MoveInfo
		local cached = moveCache[key]
		if cached ~= nil then
			return cached
		end
		local from = key // 2
		local vertical = key % 2 == 1
		local i0, j0 = (from % cols) * n, (from // cols) * n
		local di, dj = 1, 0
		if vertical then
			di, dj = 0, 1
		end
		local blocked, wetCount, navigable = false, 0, false
		for k = 0, n do
			local wet = wetAtLattice(i0 + di * k, j0 + dj * k)
			if wet ~= nil then
				wetCount += 1
				if wet.Kind == "River" and wet.Width >= navMinWidth then
					navigable = true
				end
				if impassable(wet) then
					blocked = true
				end
			end
			if latticeBlocked(i0 + di * k, j0 + dj * k) then
				blocked = true -- 기지 영역·구조물에 닿는 이동
			end
		end
		if not blocked and wetCount > 0 then
			for k = 0, n do
				if wetAtLattice(i0 + di * k, j0 + dj * k) ~= nil then
					local count = runCount(i0 + di * k, j0 + dj * k, di, dj)
					if bridgeTooLong(count, sampleStep, maxBridge) then
						blocked = true
						break
					end
				end
			end
		end
		local info: MoveInfo = { Blocked = blocked, Wet = wetCount, Navigable = navigable }
		moveCache[key] = info
		return info
	end

	local function vertexWet(a: number): boolean
		return wetAtLattice((a % cols) * n, (a // cols) * n) ~= nil
	end

	-- ===== 노드 연결점(Anchor) =====
	type Anchor = { Cell: number, X: number, Z: number }
	local anchors: { Anchor } = {}
	for index, node in nodeList do
		if not exactDry(node.x, node.z) then
			error("RoadNetwork.build: 노드 " .. node.Id .. " 가 물 위(바다·강 안·맵 밖)에 있다")
		end
		local col0 = math.floor((node.x - origin) / cell)
		local row0 = math.floor((node.z - origin) / cell)
		local candidates: { { Dist: number, Cell: number, X: number, Z: number } } = {}
		for dr = -ANCHOR_RING, ANCHOR_RING do
			for dc = -ANCHOR_RING, ANCHOR_RING do
				local col, row = col0 + dc, row0 + dr
				if col >= 0 and col < cols and row >= 0 and row < rows then
					local cx = centerX0 + col * cell
					local cz = centerX0 + row * cell
					local dist = math.sqrt((cx - node.x) * (cx - node.x) + (cz - node.z) * (cz - node.z))
					table.insert(candidates, { Dist = dist, Cell = row * cols + col, X = cx, Z = cz })
				end
			end
		end
		table.sort(candidates, function(a, b)
			if a.Dist ~= b.Dist then
				return a.Dist < b.Dist
			end
			return a.Cell < b.Cell
		end)
		local chosen: Anchor? = nil
		for _, candidate in candidates do
			if not vertexWet(candidate.Cell) then
				-- 노드 → 연결점 직선이 물·장애물(기지 영역·구조물)에 닿지 않아야 한다(물은 표본 간격으로 훑는다). 연결점 셀 중심이 키운 장애물 안이면 선분 끝점이 닿으므로 같이 걸러진다
				local steps = math.ceil(candidate.Dist / sampleStep)
				local clear = not segmentBlocked(node.x, node.z, candidate.X, candidate.Z)
				for k = 1, if clear then steps else 0 do
					local px = node.x + (candidate.X - node.x) * k / steps
					local pz = node.z + (candidate.Z - node.z) * k / steps
					if wetAtPoint(px, pz) ~= nil then
						clear = false
						break
					end
				end
				if clear then
					chosen = { Cell = candidate.Cell, X = candidate.X, Z = candidate.Z }
					break
				end
			end
		end
		if chosen == nil then
			error(
				"RoadNetwork.build: 노드 "
					.. node.Id
					.. " 근처에 도로를 연결할 육지 셀이 없다(물·기지 영역에 막혔다: Roads.CellSize·기지 정문 위치 확인)"
			)
		end
		anchors[index] = chosen
	end

	-- ===== 정적 도달 영역(막히지 않은 이동으로 이어진 셀 덩어리) =====
	local regionOf: { [number]: number } = {}
	local regionCount = 0
	local function labelRegion(startCell: number)
		regionCount += 1
		local queue: { number } = { startCell }
		regionOf[startCell] = regionCount
		local head = 1
		while head <= #queue do
			local a = queue[head]
			head += 1
			for d = 1, 4 do
				local b = neighbor(a, d)
				if b ~= nil and regionOf[b] == nil and not moveInfo(moveKey(a, d)).Blocked then
					regionOf[b] = regionCount
					table.insert(queue, b)
				end
			end
			if head % STEP_EVERY == 0 then
				step()
			end
		end
	end
	local function regionIdOf(cellIndex: number): number
		if regionOf[cellIndex] == nil then
			labelRegion(cellIndex)
		end
		return regionOf[cellIndex]
	end

	-- ===== 도로 칸 집합(합쳐진 도로망) =====
	local inUnion: { [number]: boolean } = {} -- 이동 키 → 이미 깔림
	local unionKeys: { number } = {}
	local axisMask: { [number]: number } = {} -- 셀 → 그 셀을 지나는 도로 축(1 = 가로, 2 = 세로)

	local function axisOf(d: number): number
		if d == 1 or d == 3 then
			return 1
		end
		return 2
	end

	-- ===== A* =====
	local function search(startCell: number, goalCell: number, discount: number): { number }?
		local goalCol, goalRow = goalCell % cols, goalCell // cols
		local minFactor = math.min(1, discount)
		local function heuristic(a: number): number
			return (math.abs(a % cols - goalCol) + math.abs(a // cols - goalRow)) * cell * landCost * minFactor
		end
		local gScore: { [number]: number } = {}
		local parent: { [number]: number } = {}
		local closed: { [number]: boolean } = {}
		local heap = makeHeap()
		local seq = 0
		local startState = startCell * 5
		gScore[startState] = 0
		heap.push(heuristic(startCell), 0, startState)
		local expansions = 0
		while heap.size() > 0 do
			local state = heap.pop()
			if not closed[state] then
				closed[state] = true
				local a = state // 5
				local dirIn = state % 5
				if a == goalCell then
					local cells: { number } = {}
					local cursor: number? = state
					while cursor ~= nil do
						table.insert(cells, 1, cursor // 5)
						cursor = parent[cursor]
					end
					return cells
				end
				expansions += 1
				if expansions % STEP_EVERY == 0 then
					step()
				end
				local g = gScore[state]
				local wetHere = dirIn ~= 0 and vertexWet(a)
				for d = 1, 4 do
					-- 되돌아가기 금지, 물 위(꺾이는 곳이 물 위인 점)에서는 방향을 바꿀 수 없다
					if dirIn ~= 0 and (d == opposite(dirIn) or (d ~= dirIn and wetHere)) then
						continue
					end
					local b = neighbor(a, d)
					if b == nil then
						continue
					end
					local key = moveKey(a, d)
					local info = moveInfo(key)
					if info.Blocked then
						continue
					end
					-- 물 위의 점에서 다른 축의 도로와 만나면 안 된다(교차·합류는 육지에서만)
					if vertexWet(b) and bit32.band(axisMask[b] or 0, bit32.bnot(axisOf(d))) ~= 0 then
						continue
					end
					local cost = cell * landCost * (1 + (riverCost - 1) * info.Wet / (n + 1))
					if info.Navigable then
						cost += cell * landCost * navBridgeCost -- 항행 물길 위 다리는 상판이 높아(D-377) 되도록 적게 놓는다
					end
					if slopeCost > 0 and heightAt ~= nil then
						local ha, hb = cellHeights[a], cellHeights[b]
						if ha == nil then
							ha = heightAt(centerX0 + (a % cols) * cell, centerX0 + (a // cols) * cell)
							cellHeights[a] = ha
						end
						if hb == nil then
							hb = heightAt(centerX0 + (b % cols) * cell, centerX0 + (b // cols) * cell)
							cellHeights[b] = hb
						end
						cost += landCost * slopeCost * math.abs(hb - ha)
					end
					if inUnion[key] then
						cost *= discount
					end
					if dirIn ~= 0 and d ~= dirIn then
						cost += TURN_COST * cell * landCost
					end
					local nextState = b * 5 + d
					local ng = g + cost
					local old = gScore[nextState]
					if old == nil or ng < old - 1e-9 then
						gScore[nextState] = ng
						parent[nextState] = state
						seq += 1
						heap.push(ng + heuristic(b), seq, nextState)
					end
				end
			end
		end
		return nil
	end

	-- 경로(셀 목록)를 도로 칸 집합에 올린다. 새로 생긴 칸 수를 돌려준다.
	local function commit(path: { number }): number
		local added = 0
		for k = 1, #path - 1 do
			local a, b = path[k], path[k + 1]
			local d = dirBetween(a, b)
			local key = moveKey(a, d)
			if not inUnion[key] then
				inUnion[key] = true
				table.insert(unionKeys, key)
				added += 1
			end
			axisMask[a] = bit32.bor(axisMask[a] or 0, axisOf(d))
			axisMask[b] = bit32.bor(axisMask[b] or 0, axisOf(d))
		end
		return added
	end

	local function countNew(path: { number }): number
		local fresh = 0
		for k = 1, #path - 1 do
			if not inUnion[moveKey(path[k], dirBetween(path[k], path[k + 1]))] then
				fresh += 1
			end
		end
		return fresh
	end

	-- ===== 연결: 후보쌍 → 합집합 =====
	local parentOf: { number } = {}
	for i = 1, nodeCount do
		parentOf[i] = i
	end
	local function find(i: number): number
		while parentOf[i] ~= i do
			parentOf[i] = parentOf[parentOf[i]]
			i = parentOf[i]
		end
		return i
	end
	local components = nodeCount

	type EdgeRecord = { A: number, B: number, Path: { number } }
	local edgeRecords: { EdgeRecord } = {}
	local adopted: { [number]: boolean } = {} -- 쌍 키 a * (nodeCount + 1) + b (a < b)
	local function pairKey(a: number, b: number): number
		return a * (nodeCount + 1) + b
	end

	local function euclid(a: number, b: number): number
		local na, nb = nodeList[a], nodeList[b]
		return math.sqrt((na.x - nb.x) * (na.x - nb.x) + (na.z - nb.z) * (na.z - nb.z))
	end

	-- 쌍 (a < b) 를 A* 로 잇는다. requireNew 면 새 도로 칸이 생길 때만 채택.
	local function tryLink(a: number, b: number, discount: number, requireNew: boolean): boolean
		local ca, cb = anchors[a].Cell, anchors[b].Cell
		if regionIdOf(ca) ~= regionIdOf(cb) then
			return false
		end
		local path: { number }? = { ca }
		if ca ~= cb then
			path = search(ca, cb, discount)
		end
		if path == nil then
			return false
		end
		if requireNew and countNew(path) == 0 then
			return false
		end
		commit(path)
		table.insert(edgeRecords, { A = a, B = b, Path = path })
		adopted[pairKey(a, b)] = true
		return true
	end

	type Pair = { A: number, B: number, Dist: number }
	local function comparePairs(p: Pair, q: Pair): boolean
		if p.Dist ~= q.Dist then
			return p.Dist < q.Dist
		end
		if p.A ~= q.A then
			return p.A < q.A
		end
		return p.B < q.B
	end

	local candidatePairs: { Pair } = {}
	do
		local seen: { [number]: boolean } = {}
		for a = 1, nodeCount do
			local others: { Pair } = {}
			for b = 1, nodeCount do
				if b ~= a then
					table.insert(others, { A = math.min(a, b), B = math.max(a, b), Dist = euclid(a, b) })
				end
			end
			-- 거리 오름차순, 동률은 Id 순(노드 번호 = Id 순)
			table.sort(others, function(p, q)
				if p.Dist ~= q.Dist then
					return p.Dist < q.Dist
				end
				return (if p.A == a then p.B else p.A) < (if q.A == a then q.B else q.A)
			end)
			for k = 1, math.min(rc.NeighborLinks, #others) do
				local pair = others[k]
				local key = pairKey(pair.A, pair.B)
				if not seen[key] then
					seen[key] = true
					table.insert(candidatePairs, pair)
				end
			end
		end
		table.sort(candidatePairs, comparePairs)
	end

	for _, pair in candidatePairs do
		if components > 1 and find(pair.A) ~= find(pair.B) then
			if tryLink(pair.A, pair.B, REUSE_FACTOR, false) then
				parentOf[find(pair.A)] = find(pair.B)
				components -= 1
			end
		end
	end

	-- 후보쌍으로 모자라면: 서로 다른 덩어리 사이의 모든 쌍을 거리순으로
	if components > 1 then
		local allPairs: { Pair } = {}
		for a = 1, nodeCount do
			for b = a + 1, nodeCount do
				table.insert(allPairs, { A = a, B = b, Dist = euclid(a, b) })
			end
		end
		table.sort(allPairs, comparePairs)
		for _, pair in allPairs do
			if components > 1 and find(pair.A) ~= find(pair.B) then
				if tryLink(pair.A, pair.B, REUSE_FACTOR, false) then
					parentOf[find(pair.A)] = find(pair.B)
					components -= 1
				end
			end
		end
	end

	-- 끝까지 한 덩어리가 아니면 오류: 가장 큰 덩어리(동률은 Id 가 앞선 노드가 있는 쪽) 밖의 노드를 모두 말한다
	if components > 1 then
		local sizes: { [number]: number } = {}
		for i = 1, nodeCount do
			local root = find(i)
			sizes[root] = (sizes[root] or 0) + 1
		end
		local mainRoot, mainSize = 0, 0
		for i = 1, nodeCount do
			local root = find(i)
			if sizes[root] > mainSize then
				mainRoot, mainSize = root, sizes[root]
			end
		end
		local isolated: { string } = {}
		for i = 1, nodeCount do
			if find(i) ~= mainRoot then
				table.insert(isolated, nodeList[i].Id)
			end
		end
		error(
			"RoadNetwork.build: 도로로 이을 수 없는 노드가 있다(강 폭·MaxBridgeLength·바다 때문에 고립): "
				.. table.concat(isolated, ", ")
		)
	end

	-- ===== 순환 도로(ExtraLinks) =====
	if rc.ExtraLinks > 0 and nodeCount >= 3 then
		-- 현재 도로망에서의 노드 사이 거리(Floyd–Warshall, 간선 길이 ≈ 경로 칸 수 * 셀)
		local dist: { { number } } = {}
		for a = 1, nodeCount do
			dist[a] = table.create(nodeCount, math.huge)
			dist[a][a] = 0
		end
		for _, record in edgeRecords do
			local length = math.max(#record.Path - 1, 1) * cell
			dist[record.A][record.B] = math.min(dist[record.A][record.B], length)
			dist[record.B][record.A] = dist[record.A][record.B]
		end
		for k = 1, nodeCount do
			for a = 1, nodeCount do
				for b = 1, nodeCount do
					local through = dist[a][k] + dist[k][b]
					if through < dist[a][b] then
						dist[a][b] = through
					end
				end
			end
		end
		type Extra = { A: number, B: number, Dist: number, Ratio: number }
		local extras: { Extra } = {}
		for _, pair in candidatePairs do
			if not adopted[pairKey(pair.A, pair.B)] and pair.Dist > 0 then
				local ratio = dist[pair.A][pair.B] / pair.Dist
				if ratio > MIN_DETOUR then
					table.insert(extras, { A = pair.A, B = pair.B, Dist = pair.Dist, Ratio = ratio })
				end
			end
		end
		table.sort(extras, function(p, q)
			if p.Ratio ~= q.Ratio then
				return p.Ratio > q.Ratio
			end
			return comparePairs(p, q)
		end)
		local added = 0
		for _, extra in extras do
			if added >= rc.ExtraLinks then
				break
			end
			if tryLink(extra.A, extra.B, 1, true) then
				added += 1
			end
		end
	end

	-- ===== 직선 선분·다리 뽑기 =====
	local segments: { Segment } = {}
	local bridges: { Bridge } = {}
	local segmentLength: { [string]: number } = {}
	local bridgeLength: { [string]: number } = {}
	local function newSegment(ax: number, az: number, bx: number, bz: number): string
		local id = string.format("RA%05d", #segments + 1)
		local a: Point = { x = round2(ax), z = round2(az) }
		local b: Point = { x = round2(bx), z = round2(bz) }
		table.insert(segments, { Id = id, Kind = "Arterial", A = a, B = b, Width = rc.ArterialWidth })
		segmentLength[id] = math.sqrt((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z))
		return id
	end

	table.sort(unionKeys)
	local masks: { [number]: number } = {}
	for _, key in unionKeys do
		local from = key // 2
		local d = if key % 2 == 1 then 2 else 1
		local to = neighbor(from, d) :: number
		masks[from] = bit32.bor(masks[from] or 0, bitOf(d))
		masks[to] = bit32.bor(masks[to] or 0, bitOf(opposite(d)))
	end
	local anchorCells: { [number]: boolean } = {}
	for _, edge in edgeRecords do
		anchorCells[anchors[edge.A].Cell] = true
		anchorCells[anchors[edge.B].Cell] = true
	end
	local vertices: { number } = {}
	for vertex in masks do
		table.insert(vertices, vertex)
	end
	table.sort(vertices)
	local function isBreak(v: number): boolean
		local mask = masks[v]
		return anchorCells[v] == true or not (mask == 5 or mask == 10)
	end

	type Piece = { Id: string, IsBridge: boolean }
	type Chain = { Verts: { number }, MoveKeys: { number }, Pieces: { Piece } }
	local chains: { Chain } = {}
	local chainOfMove: { [number]: number } = {}
	for _, v in vertices do
		if isBreak(v) then
			for d = 1, 4 do
				if bit32.band(masks[v], bitOf(d)) ~= 0 then
					local verts: { number } = { v }
					local moveKeys: { number } = { moveKey(v, d) }
					local current = neighbor(v, d) :: number
					table.insert(verts, current)
					local dir = d
					while not isBreak(current) do
						moveKeys[#moveKeys + 1] = moveKey(current, dir)
						current = neighbor(current, dir) :: number
						table.insert(verts, current)
					end
					-- 같은 선분을 양 끝에서 두 번 찾는다 → 끝 번호가 큰 쪽(같은 끝이면 방향 번호가 작은 쪽)에서만 기록
					if current > v or (current == v and d < opposite(dir)) then
						local chain: Chain = { Verts = verts, MoveKeys = moveKeys, Pieces = {} }
						table.insert(chains, chain)
						for _, key in moveKeys do
							chainOfMove[key] = #chains
						end
					end
				end
			end
		end
	end

	for _, chain in chains do
		local first = chain.Verts[1]
		local d = dirBetween(first, chain.Verts[2])
		local i0, j0 = (first % cols) * n, (first // cols) * n
		local di, dj = DIR_DC[d], DIR_DR[d]
		local total = #chain.MoveKeys * n
		local function wetAt(t: number): Wet?
			return wetAtLattice(i0 + di * t, j0 + dj * t)
		end
		local function pointAt(t: number): (number, number)
			return centerX0 + (i0 + di * t) * sampleStep, centerX0 + (j0 + dj * t) * sampleStep
		end
		if wetAt(0) ~= nil or wetAt(total) ~= nil then
			error("RoadNetwork.build: 내부 오류: 도로 선분의 끝이 물 위에 있다(셀 " .. first .. ")")
		end
		local t = 0
		while t < total do
			-- 육지 표본이 이어지는 구간 [t, e]
			local e = t
			while e < total and wetAt(e + 1) == nil do
				e += 1
			end
			if e > t then
				local ax, az = pointAt(t)
				local bx, bz = pointAt(e)
				table.insert(chain.Pieces, { Id = newSegment(ax, az, bx, bz), IsBridge = false })
			end
			if e >= total then
				break
			end
			-- 물 위 표본 e+1 .. f-1, 다음 육지 표본 f
			local f = e + 1
			local bestWidth, riverId = -1, ""
			while wetAt(f) ~= nil do
				local wet = wetAt(f) :: Wet
				if wet.Kind ~= "River" or wet.Width >= wideWidth then
					error(
						"RoadNetwork.build: 내부 오류: 다리가 건널 수 없는 물 위를 지난다(셀 "
							.. first
							.. ")"
					)
				end
				if wet.Width > bestWidth then
					bestWidth, riverId = wet.Width, wet.RiverId :: string
				end
				f += 1
			end
			local length = (f - e) * sampleStep
			if bridgeTooLong(f - e - 1, sampleStep, maxBridge) then
				error(
					"RoadNetwork.build: 내부 오류: 다리 길이 " .. length .. " 가 MaxBridgeLength 를 넘는다"
				)
			end
			local ax, az = pointAt(e)
			local bx, bz = pointAt(f)
			local id = string.format("BR%03d", #bridges + 1)
			table.insert(bridges, {
				Id = id,
				A = { x = round2(ax), z = round2(az) },
				B = { x = round2(bx), z = round2(bz) },
				Width = rc.BridgeWidth,
				Length = round2(length),
				RiverId = riverId,
				EdgeId = "",
			})
			bridgeLength[id] = round2(length)
			table.insert(chain.Pieces, { Id = id, IsBridge = true })
			t = f
		end
	end

	-- 노드 연결 선분(노드 → 연결점): 도로에 쓰인 노드마다 하나
	local connectorOf: { [number]: string } = {}
	local usedNodes: { [number]: boolean } = {}
	for _, record in edgeRecords do
		usedNodes[record.A] = true
		usedNodes[record.B] = true
	end
	for index = 1, nodeCount do
		if usedNodes[index] then
			local node, anchor = nodeList[index], anchors[index]
			if node.x ~= round2(anchor.X) or node.z ~= round2(anchor.Z) then
				connectorOf[index] = newSegment(node.x, node.z, anchor.X, anchor.Z)
			end
		end
	end

	-- ===== 간선 조립 =====
	local edges: { Edge } = {}
	local bridgeEdge: { [string]: string } = {}
	for index, record in edgeRecords do
		local edgeId = string.format("RE%03d", index)
		local segmentIds: { string } = {}
		local bridgeIds: { string } = {}
		local length = 0
		local function add(piece: Piece)
			if piece.IsBridge then
				table.insert(bridgeIds, piece.Id)
				length += bridgeLength[piece.Id]
				if bridgeEdge[piece.Id] == nil then
					bridgeEdge[piece.Id] = edgeId
				end
			else
				table.insert(segmentIds, piece.Id)
				length += segmentLength[piece.Id]
			end
		end
		if connectorOf[record.A] ~= nil then
			add({ Id = connectorOf[record.A], IsBridge = false })
		end
		local lastChain = 0
		for k = 1, #record.Path - 1 do
			local a, b = record.Path[k], record.Path[k + 1]
			local key = moveKey(a, dirBetween(a, b))
			local chainIndex = chainOfMove[key]
			if chainIndex ~= lastChain then
				lastChain = chainIndex
				local chain = chains[chainIndex]
				local forward = chain.MoveKeys[1] == key and chain.Verts[1] == a
				if forward then
					for _, piece in chain.Pieces do
						add(piece)
					end
				else
					for p = #chain.Pieces, 1, -1 do
						add(chain.Pieces[p])
					end
				end
			end
		end
		if connectorOf[record.B] ~= nil then
			add({ Id = connectorOf[record.B], IsBridge = false })
		end
		table.insert(edges, {
			Id = edgeId,
			A = nodeList[record.A].Id,
			B = nodeList[record.B].Id,
			SegmentIds = segmentIds,
			BridgeIds = bridgeIds,
			Length = round2(length),
		})
	end
	for _, bridge in bridges do
		bridge.EdgeId = bridgeEdge[bridge.Id] or ""
	end

	local roads: Roads = { Nodes = nodeList, Edges = edges, Segments = segments, Bridges = bridges }
	if not RoadNetwork.isConnected(roads) then
		error("RoadNetwork.build: 내부 오류: 만들어진 도로망이 연결되어 있지 않다")
	end
	return roads
end

-- 노드·간선으로 본 연결성: 모든 노드가 한 덩어리인가(스펙·MapPlan.validate 가 쓴다). 노드가 없으면 참, 간선이 모르는 노드를 가리키면 거짓.
function RoadNetwork.isConnected(roads: Roads): boolean
	local indexOf: { [string]: number } = {}
	local count = 0
	for _, node in roads.Nodes do
		if indexOf[node.Id] == nil then
			count += 1
			indexOf[node.Id] = count
		end
	end
	local parentOf: { number } = {}
	for i = 1, count do
		parentOf[i] = i
	end
	local function find(i: number): number
		while parentOf[i] ~= i do
			parentOf[i] = parentOf[parentOf[i]]
			i = parentOf[i]
		end
		return i
	end
	local components = count
	for _, edge in roads.Edges do
		local a, b = indexOf[edge.A], indexOf[edge.B]
		if a == nil or b == nil then
			return false
		end
		local ra, rb = find(a), find(b)
		if ra ~= rb then
			parentOf[ra] = rb
			components -= 1
		end
	end
	return components <= 1
end

return RoadNetwork
