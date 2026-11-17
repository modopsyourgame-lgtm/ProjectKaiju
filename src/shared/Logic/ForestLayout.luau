--!strict
-- [순수] 숲 = 나무 군집(3a단계 layout). 계약: docs/stages/stage-3a.md §3.4, 결정 D-060.
--
-- 숲 영역 = 도시 구역·마을·기지·도로(간선·거리·다리)·물이 아닌 육지(각 Forest.*Buffer 이상 떨어짐). 나무는 회색 원기둥 플레이스홀더이고
-- 서버 메모리 때문에 총수가 Forest.MaxTrees 를 넘으면 안 된다(반드시 지킨다).
-- 생성: 군집 중심 ClusterCount 개를 맵 전체에서 거부 샘플링(스트림 ForestClusters)하고, 군집마다 나무 TreesPerCluster 개를 반경 ClusterRadius 안에
-- 놓는다(스트림 ForestTrees + 군집 번호). 규칙에 맞지 않는 나무는 MaxAttemptsPerTree 번 다시 뽑고 안 되면 건너뛴다. 결과는 군집 번호 → 나무 순서.
-- 이 순서로 총수가 MaxTrees 에 닿으면 거기서 멈춘다(앞쪽 군집이 우선).
--
-- 구현 메모(순수 모듈은 require 금지: 기하는 ctx.Kit.MapGeom, 난수는 ctx.Kit.MapStreams 로 주입받는다):
--   · spotChecker 는 도로·건물 색인을 한 번만 만든다. 물은 물 격자(점 둘레 WaterBuffer + 셀 한 칸의 정사각 영역이 전부 육지).
--   · 모든 거리 판정은 나무 중심점 기준이다(나무 지름은 Buffer 에 포함해서 본다).
--   · 군집 중심은 "나무 규칙을 통과하는 점"만 받는다(자리가 없으면 군집 수가 ClusterCount 보다 줄 수 있다).

local ForestLayout = {}

export type Tree = { x: number, z: number, h: number, d: number } -- 위치, 높이, 지름(studs, round2)

type Rect = { x0: number, z0: number, x1: number, z1: number }

local LAND = 0 -- Data/MapKinds.WaterClass.Land 와 같은 값
-- 군집 중심 거부 샘플링 시도 총수 = ClusterCount × 이 값(알고리즘 안전 상한, 게임플레이 수치 아님)
local CENTER_ATTEMPT_FACTOR = 20

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

local function distToRect(rect: Rect, x: number, z: number): number
	local dx = math.max(rect.x0 - x, 0, x - rect.x1)
	local dz = math.max(rect.z0 - z, 0, z - rect.z1)
	return math.sqrt(dx * dx + dz * dz)
end

-- 숲 규칙(육지·모든 버퍼 밖) 판정 함수를 만든다(공간 색인을 한 번만 만든다). build 와 스펙이 같은 판정을 쓴다. 반환: (x, z) → boolean
function ForestLayout.spotChecker(ctx: any, obstacles: any): (number, number) -> boolean
	local cfg = ctx.Cfg
	local forest = cfg.Forest
	local Geom = ctx.Kit.MapGeom
	local water = ctx.Water
	local half = cfg.Size / 2

	local zoneRects: { Rect } = {}
	for _, zone in obstacles.Zones or {} do
		table.insert(zoneRects, zone.Rect)
	end
	local towns: { any } = obstacles.Towns or {}
	local baseRects: { Rect } = {}
	for _, base in obstacles.Bases or {} do
		table.insert(
			baseRects,
			Geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		)
	end

	-- 건물 색인
	local buildings: { any } = obstacles.Buildings or {}
	local buildingIndex = Geom.newIndex(math.max(forest.ClusterRadius, 1))
	for i, building in buildings do
		Geom.indexInsert(
			buildingIndex,
			i,
			Geom.rectFromCenter(building.Center.x, building.Center.z, building.Size.w, building.Size.d, building.Yaw)
		)
	end

	-- 도로 색인(간선·거리·다리)
	local roads: { { A: { x: number, z: number }, B: { x: number, z: number }, Width: number } } = {}
	local roadParts = obstacles.Roads or {}
	for _, seg in roadParts.Segments or {} do
		table.insert(roads, seg)
	end
	for _, bridge in roadParts.Bridges or {} do
		table.insert(roads, bridge)
	end
	local roadIndex = Geom.newIndex(math.max(forest.ClusterRadius, 1))
	local maxRoadHalf = 0
	for i, road in roads do
		maxRoadHalf = math.max(maxRoadHalf, road.Width / 2)
		Geom.indexInsert(roadIndex, i, {
			x0 = math.min(road.A.x, road.B.x),
			z0 = math.min(road.A.z, road.B.z),
			x1 = math.max(road.A.x, road.B.x),
			z1 = math.max(road.A.z, road.B.z),
		})
	end

	local cell = water.CellSize
	local waterHalf = forest.WaterBuffer + cell

	return function(x: number, z: number): boolean
		if not (x >= -half and x <= half and z >= -half and z <= half) then
			return false
		end
		-- 물: 점 둘레 정사각 영역의 셀이 전부 육지
		local c0 = math.floor((x - waterHalf - water.OriginX) / cell)
		local c1 = math.floor((x + waterHalf - water.OriginX) / cell)
		local r0 = math.floor((z - waterHalf - water.OriginZ) / cell)
		local r1 = math.floor((z + waterHalf - water.OriginZ) / cell)
		for row = r0, r1 do
			for col = c0, c1 do
				if
					col >= 0
					and col < water.Cols
					and row >= 0
					and row < water.Rows
					and (string.byte(water.Class, row * water.Cols + col + 1) or LAND) ~= LAND
				then
					return false
				end
			end
		end
		-- 높이(D-377 2단계): 수목한계선(MaxHeight) 위나 가파른 비탈(MaxSlope)에는 나무가 없다
		local heightAt = ctx.HeightAt
		if heightAt ~= nil and forest.MaxHeight ~= nil then
			if heightAt(x, z) > forest.MaxHeight then
				return false
			end
			local probe = forest.SlopeProbe
			local gx = (heightAt(x + probe, z) - heightAt(x - probe, z)) / (2 * probe)
			local gz = (heightAt(x, z + probe) - heightAt(x, z - probe)) / (2 * probe)
			if math.sqrt(gx * gx + gz * gz) > forest.MaxSlope then
				return false
			end
		end
		for _, rect in zoneRects do
			if distToRect(rect, x, z) < forest.CityBuffer then
				return false
			end
		end
		for _, town in towns do
			local dx, dz = town.Center.x - x, town.Center.z - z
			if math.sqrt(dx * dx + dz * dz) < town.Radius + forest.TownBuffer then
				return false
			end
		end
		for _, rect in baseRects do
			if distToRect(rect, x, z) < forest.BaseBuffer then
				return false
			end
		end
		local point: Rect = { x0 = x, z0 = z, x1 = x, z1 = z }
		for _, id in Geom.indexQuery(buildingIndex, point, forest.CityBuffer) do
			local b = buildingIndex.Rects[id]
			if distToRect(b, x, z) < forest.CityBuffer then
				return false
			end
		end
		for _, id in Geom.indexQuery(roadIndex, point, maxRoadHalf + forest.RoadBuffer) do
			local road = roads[id]
			local dist = Geom.distPointSegment(x, z, road.A.x, road.A.z, road.B.x, road.B.z)
			if dist < road.Width / 2 + forest.RoadBuffer then
				return false
			end
		end
		return true
	end
end

-- obstacles = { Zones, Towns, Bases, Buildings, Roads = { Segments, Bridges } } (각각 계획의 해당 표 모양)
function ForestLayout.build(ctx: any, obstacles: any): { Trees: { Tree }, Clusters: number }
	local cfg = ctx.Cfg
	local forest = cfg.Forest
	local Streams = ctx.Kit.MapStreams
	local half = cfg.Size / 2
	local check = ForestLayout.spotChecker(ctx, obstacles)

	-- 군집 중심: 맵 전체 거부 샘플링
	local centers: { { x: number, z: number } } = {}
	local centerRng = Streams.get(ctx.Streams, Streams.Names.ForestClusters)
	local attempts = forest.ClusterCount * CENTER_ATTEMPT_FACTOR
	for _ = 1, attempts do
		if #centers >= forest.ClusterCount then
			break
		end
		ctx.Step()
		local x = round2(-half + centerRng:float() * cfg.Size)
		local z = round2(-half + centerRng:float() * cfg.Size)
		if check(x, z) then
			table.insert(centers, { x = x, z = z })
		end
	end

	local trees: { Tree } = {}
	local used = 0
	for index, center in centers do
		if #trees >= forest.MaxTrees then
			break
		end
		used = index
		ctx.Step()
		local rng = Streams.get(ctx.Streams, Streams.key(Streams.Names.ForestTrees, index))
		local count = rng:int(forest.TreesPerClusterMin, forest.TreesPerClusterMax)
		for _ = 1, count do
			if #trees >= forest.MaxTrees then
				break
			end
			-- 시도마다 난수 4개(반경·각도·높이·지름)를 같은 순서로 뽑는다
			for _ = 1, forest.MaxAttemptsPerTree do
				local radius = forest.ClusterRadius * math.sqrt(rng:float())
				local angle = rng:float() * 2 * math.pi
				local height = rng:range(forest.HeightMin, forest.HeightMax)
				local diameter = rng:range(forest.DiameterMin, forest.DiameterMax)
				local x = round2(center.x + radius * math.cos(angle))
				local z = round2(center.z + radius * math.sin(angle))
				if check(x, z) then
					table.insert(trees, {
						x = x,
						z = z,
						h = math.min(round2(height), forest.HeightMax),
						d = math.min(round2(diameter), forest.DiameterMax),
					})
					break
				end
			end
		end
	end
	return { Trees = trees, Clusters = used }
end

return ForestLayout
