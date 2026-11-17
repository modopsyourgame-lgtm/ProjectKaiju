--!strict
-- [순수] 항행 마스크와 물 격자(3a단계 geo). 계약: docs/stages/stage-3a.md §3.3, 결정 D-057.
--
-- 항행 마스크는 계획 생성 때 미리 계산한 래스터다(Terrain.Water). 셀 중심 표본 하나로 분류한다:
--   바다(Coast.isSea: 동·남쪽 바다·내해·섬 제외, D-377) → Sea(1). 아니면 강 안(River.query.Inside) → 폭 >= Config.Map.NavMinWidth 면 RiverNavigable(2), 아니면 RiverNarrow(3). 그 밖은 Land(0).
--   지류는 폭이 좁아 기본 불가. 하류(동쪽)가 상류보다 넓으므로 항행 가능 구간은 하류 쪽에 이어진다.
-- Bed = 셀의 물 바닥 깊이(바이트, 단위 BedStep studs). 물이면 >= 1, 육지면 0 (Coast.depthAt / River.depthAt 로 계산, 255 로 제한).
-- 문자열 = 셀 하나당 1바이트(string.byte). 인덱스 규칙은 MapSpace 머리말. O(1) 질의.
-- Reaches = 항행 가능한 강 구간 목록(강 중심선의 보간 폭 >= NavMinWidth 인 연속 구간, 경로 탐색·UI 용). 바다는 포함하지 않는다.
--   구간 시작·끝은 기준 폭을 가로지르는 지점에 새로 삽입한 점이라 마스크의 RiverNavigable 과 어긋나지 않는다.
--
-- 구현 메모(순수 모듈은 require 금지라 Coast·River 의 공식을 이 파일 안에 같은 식으로 둔다. 스펙이 둘의 일치를 셀마다 비교한다):
--   · 바다는 행마다 shoreX 를 한 번만 구하고 첫 바다 열을 계산한다(셀마다 해안 비교 금지).
--   · 강은 선분 AABB(강 최대 반폭만큼 키운) 안의 셀만 방문한다(셀 25만 개 × 선분 전부 비교 금지).
--   · 강 셀 순회에 pairs 를 쓰지만 셀마다 독립적으로 합치므로 결과는 순회 순서와 무관하다.

local NavMask = {}

export type WaterGrid = {
	OriginX: number,
	OriginZ: number,
	CellSize: number,
	Cols: number,
	Rows: number,
	Class: string, -- 바이트마다 Data/MapKinds.WaterClass 값
	Bed: string, -- 바이트마다 깊이(BedStep 단위)
	BedStep: number,
}
export type Reach = { RiverId: string, Points: { { x: number, z: number, w: number } } }

-- Data/MapKinds.WaterClass 와 같은 값(스펙이 일치를 검사한다)
local CLASS_LAND = 0
local CLASS_SEA = 1
local CLASS_NAVIGABLE = 2
local CLASS_NARROW = 3

local CHUNK = 4000 -- string.char 한 번에 넘기는 최대 바이트 수(스택 한계 안쪽)

local function packBytes(bytes: { number }, count: number): string
	local parts: { string } = {}
	local first = 1
	while first <= count do
		local last = math.min(count, first + CHUNK - 1)
		table.insert(parts, string.char(table.unpack(bytes, first, last)))
		first = last + 1
	end
	return table.concat(parts)
end

-- 점에서 선분 AB 까지 거리와 위치 t (River.nearest 와 같은 식)
local function distToSegment(px: number, pz: number, ax: number, az: number, bx: number, bz: number): (number, number)
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	local u = 0
	if len2 > 0 then
		u = math.clamp(((px - ax) * dx + (pz - az) * dz) / len2, 0, 1)
	end
	local cx, cz = ax + dx * u, az + dz * u
	return math.sqrt((px - cx) * (px - cx) + (pz - cz) * (pz - cz)), u
end

-- Coast.shoreX 와 같은 값(점 목록·월드 z)
local function shoreXAt(points: { { x: number, z: number } }, z: number): number
	local count = #points
	local zc = math.clamp(z, points[1].z, points[count].z)
	local i = count - 1
	for k = 1, count - 2 do
		if zc <= points[k + 1].z then
			i = k
			break
		end
	end
	local a, b = points[i], points[i + 1]
	return a.x + (b.x - a.x) * ((zc - a.z) / (b.z - a.z))
end

local function shoreDistance(points: { { x: number, z: number } }, x: number, z: number): number
	local best = math.huge
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		best = math.min(best, (distToSegment(x, z, a.x, a.z, b.x, b.z)))
	end
	return best
end

-- 깊이(studs) → 바닥 바이트(1 ~ 255). 물이면 최소 1.
local function bedByte(depth: number, bedStep: number): number
	return math.clamp(math.floor(depth / bedStep + 0.5), 1, 255)
end

-- 강 래스터화: 셀 인덱스 → 선택된 강의 폭·중심선 거리·중심 깊이(강 안인 셀만 들어간다)
local function rasterRivers(
	rivers: { any },
	originX: number,
	originZ: number,
	cellSize: number,
	cols: number,
	rows: number
): ({ [number]: number }, { [number]: number }, { [number]: number })
	local chosenWidth: { [number]: number } = {}
	local chosenDist: { [number]: number } = {}
	local chosenDepth: { [number]: number } = {} -- 겹친 물길 중 가장 깊은 바닥 깊이(studs, D-377: River.depthAt 와 같은 규칙). 폭·거리와 달리 "가장 넓은 쪽"을 따르지 않는다
	for _, river in rivers do
		local points = river.Points
		local maxWidth = 0
		for _, p in points do
			maxWidth = math.max(maxWidth, p.w)
		end
		local pad = maxWidth / 2 -- 중심선에서 이 거리 밖은 어떤 점도 강 안이 될 수 없다
		local bestDist: { [number]: number } = {}
		local bestWidth: { [number]: number } = {}
		local bestDepth: { [number]: number } = {}
		for i = 1, #points - 1 do
			local a, b = points[i], points[i + 1]
			-- 셀 중심 = origin + (c + 0.5) * cell 이 [min - pad, max + pad] 에 드는 열·행 범위
			local c0 = math.max(0, math.floor((math.min(a.x, b.x) - pad - originX) / cellSize - 0.5))
			local c1 = math.min(cols - 1, math.ceil((math.max(a.x, b.x) + pad - originX) / cellSize - 0.5))
			local r0 = math.max(0, math.floor((math.min(a.z, b.z) - pad - originZ) / cellSize - 0.5))
			local r1 = math.min(rows - 1, math.ceil((math.max(a.z, b.z) + pad - originZ) / cellSize - 0.5))
			for row = r0, r1 do
				local cz = originZ + (row + 0.5) * cellSize
				for col = c0, c1 do
					local cx = originX + (col + 0.5) * cellSize
					local dist, u = distToSegment(cx, cz, a.x, a.z, b.x, b.z)
					local index = row * cols + col + 1
					local previous = bestDist[index]
					if previous == nil or dist < previous then
						bestDist[index] = dist
						bestWidth[index] = a.w + (b.w - a.w) * u
						bestDepth[index] = a.depth + (b.depth - a.depth) * u
					end
				end
			end
		end
		-- 강마다 가장 가까운 지점을 정했으니, 강 안인 셀만 "폭이 가장 넓은 쪽(동률이면 앞쪽 강)"으로 합친다
		for index, dist in bestDist do
			local width = bestWidth[index]
			if dist <= width / 2 then
				local current = chosenWidth[index]
				if current == nil or width > current then
					chosenWidth[index] = width
					chosenDist[index] = dist
				end
				local ratio = dist / (width / 2)
				local depth = bestDepth[index] * (1 - ratio * ratio)
				local deepest = chosenDepth[index]
				if deepest == nil or depth > deepest then
					chosenDepth[index] = depth
				end
			end
		end
	end
	return chosenWidth, chosenDist, chosenDepth
end

-- coast: Coast.CoastData, rivers: { River.RiverData }. step: 셀 행마다 호출하는 선택 콜백(시간 분할용, 아무 일도 안 해도 된다).
-- coastApi: 바다 판정·깊이를 계산하는 Coast 모듈(isSea·depthAt). 순수 모듈은 require 금지라 호출하는 쪽이 넘긴다(MapPlan 은 kit.Coast, D-377: 동·남쪽 바다·내해·섬).
--   nil 이면 동쪽 해안선(coast.Points)만으로 판정한다(옛 호출·단순 시험용 — 남쪽 바다·만·섬이 없는 해안).
function NavMask.build(cfg: any, coast: any, rivers: any, step: (() -> ())?, coastApi: any?): WaterGrid
	local size = cfg.Size
	local cellSize = cfg.Raster.CellSize
	local bedStep = cfg.Raster.BedStep
	local navMin = cfg.NavMinWidth
	if not (size > 0 and cellSize > 0) then
		error("NavMask.build: Config.Map.Size 와 Raster.CellSize 는 0 보다 커야 한다")
	end
	if not (bedStep > 0) then
		error("NavMask.build: Config.Map.Raster.BedStep 은 0 보다 커야 한다")
	end
	local cols = math.ceil(size / cellSize)
	local rows = cols
	local originX, originZ = -size / 2, -size / 2
	local shore = coast.Points
	local seaDepth, rampWidth = coast.SeaDepth, coast.ShoreRampWidth

	local chosenWidth, _chosenDist, chosenDepth = rasterRivers(rivers, originX, originZ, cellSize, cols, rows)

	local classRows: { string } = {}
	local bedRows: { string } = {}
	local classBytes: { number } = table.create(cols, CLASS_LAND)
	local bedBytes: { number } = table.create(cols, 0)
	for row = 0, rows - 1 do
		local cz = originZ + (row + 0.5) * cellSize
		-- 이 행의 첫 바다 열: 중심 x > shoreX 인 가장 왼쪽 열(비교는 Coast.isSea 와 같은 식으로 확정). coastApi 가 있으면 셀마다 isSea 로 정한다.
		local firstSea = cols
		if coastApi == nil then
			local sx = shoreXAt(shore, cz)
			firstSea = math.clamp(math.floor((sx - originX) / cellSize - 0.5) + 1, 0, cols)
			while firstSea > 0 and originX + (firstSea - 0.5) * cellSize > sx do
				firstSea -= 1
			end
			while firstSea < cols and not (originX + (firstSea + 0.5) * cellSize > sx) do
				firstSea += 1
			end
		end
		for col = 0, cols - 1 do
			local index = row * cols + col + 1
			local class, bed = CLASS_LAND, 0
			local cx = originX + (col + 0.5) * cellSize
			local sea = if coastApi ~= nil then coastApi.isSea(coast, cx, cz) else col >= firstSea
			if sea then
				class = CLASS_SEA
				local depth = if coastApi ~= nil
					then coastApi.depthAt(coast, cx, cz)
					else math.min(seaDepth, shoreDistance(shore, cx, cz) / rampWidth * seaDepth)
				bed = bedByte(depth, bedStep)
			else
				local width = chosenWidth[index]
				if width ~= nil then
					local navigable = width >= navMin
					class = if navigable then CLASS_NAVIGABLE else CLASS_NARROW
					bed = bedByte(chosenDepth[index], bedStep)
				end
			end
			classBytes[col + 1] = class
			bedBytes[col + 1] = bed
		end
		classRows[row + 1] = packBytes(classBytes, cols)
		bedRows[row + 1] = packBytes(bedBytes, cols)
		if step ~= nil then
			step()
		end
	end
	return {
		OriginX = originX,
		OriginZ = originZ,
		CellSize = cellSize,
		Cols = cols,
		Rows = rows,
		Class = table.concat(classRows),
		Bed = table.concat(bedRows),
		BedStep = bedStep,
	}
end

-- 항행 가능한 강 구간 목록. 순서는 강 Order → 상류→하류.
-- 폭은 제어점 사이를 선형 보간한다(rasterRivers 가 셀 폭을 같은 식으로 구한다). 그래서 폭이 NavMinWidth 를 넘는 지점은
-- 제어점이 아니라 두 제어점 사이일 수 있다: 이 경우 보간으로 구한 교차점(폭 == NavMinWidth)을 구간의 시작/끝 점으로 새로 넣는다.
-- (이렇게 해야 "마스크에서 RiverNavigable 인 강 셀 = 어떤 구간에 속한 셀"이 된다.) 점 하나만 기준을 넘는 경우(길이 0)는 구간이 아니다.
-- 마스크는 셀 중심 표본이라 교차점이 든 셀의 중심 폭이 기준 바로 아래일 수 있다. 그래서 새로 넣는 시작·끝 점은
-- 셀 대각선 절반(CellSize * 0.7072 > sqrt(2) / 2) 이상 안쪽으로 들여, 구간의 점이 항상 마스크에서도 항행 가능하게 한다(폭 w 는 그 점의 보간 폭).
local INSET_PER_CELL = 0.75 -- 셀 크기 대비 들이는 비율(셀 대각선 절반 0.7072 보다 크면 된다. 게임 수치 아님)

-- 선분 AB 위 u(0 ~ 1) 지점의 점(x, z, 보간 폭)
local function pointOn(a: any, b: any, u: number): { x: number, z: number, w: number }
	return { x = a.x + (b.x - a.x) * u, z = a.z + (b.z - a.z) * u, w = a.w + (b.w - a.w) * u }
end

function NavMask.reaches(cfg: any, rivers: any): { Reach }
	local navMin = cfg.NavMinWidth
	local margin = if cfg.Raster ~= nil then cfg.Raster.CellSize * INSET_PER_CELL else 0 -- Raster 가 없으면(단순 시험 설정) 교차점 그대로
	local result: { Reach } = {}
	for _, river in rivers do
		local run: { { x: number, z: number, w: number } } = {}
		local function flush()
			if #run >= 2 then
				table.insert(result, { RiverId = river.Id, Points = run })
			end
			run = {}
		end
		local previous = nil
		for _, b in river.Points do
			local bOk = b.w >= navMin
			if previous == nil then
				if bOk then
					table.insert(run, { x = b.x, z = b.z, w = b.w })
				end
			else
				local a = previous
				local aOk = a.w >= navMin
				if aOk and bOk then
					table.insert(run, { x = b.x, z = b.z, w = b.w })
				elseif aOk or bOk then
					-- 이 선분에서 폭이 기준을 가로지른다(a.w ~= b.w 가 보장된다). u: 선분 위 교차 위치(0 ~ 1)
					local u = (navMin - a.w) / (b.w - a.w)
					local length = math.sqrt((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z))
					local inset = if length > 0 then margin / length else 0 -- 안쪽(항행 가능 쪽)으로 들이는 선분 위 거리(0 ~ 1)
					if aOk then
						-- 구간이 선분 중간에서 끝난다: 교차점에서 inset 만큼 안쪽(a 쪽). a 와 같아지면 점을 중복해 넣지 않는다.
						local ue = math.max(0, u - inset)
						if ue > 0 then
							table.insert(run, pointOn(a, b, ue))
						end
						flush()
					else
						-- 구간이 선분 중간에서 시작한다: 교차점에서 inset 만큼 안쪽(b 쪽). b 와 같아지면 점을 중복해 넣지 않는다.
						local us = math.min(1, u + inset)
						run = {}
						if us < 1 then
							table.insert(run, pointOn(a, b, us))
						end
						table.insert(run, { x = b.x, z = b.z, w = b.w })
					end
				end
			end
			previous = b
		end
		flush()
	end
	return result
end

-- 월드 좌표의 셀 1-기반 문자열 인덱스(MapSpace.cellIndex 와 같은 규칙). 격자 밖·NaN 이면 nil
local function cellOf(grid: WaterGrid, x: number, z: number): number?
	local col = math.floor((x - grid.OriginX) / grid.CellSize)
	local row = math.floor((z - grid.OriginZ) / grid.CellSize)
	if not (col >= 0 and col < grid.Cols and row >= 0 and row < grid.Rows) then
		return nil
	end
	return row * grid.Cols + col + 1
end

-- 셀의 WaterClass 값. 격자 밖은 Land(0)
function NavMask.classAt(grid: WaterGrid, x: number, z: number): number
	local index = cellOf(grid, x, z)
	if index == nil then
		return CLASS_LAND
	end
	return string.byte(grid.Class, index) or CLASS_LAND
end

-- 바닥 깊이(studs = 바이트 * BedStep). 격자 밖·육지는 0
function NavMask.bedDepthAt(grid: WaterGrid, x: number, z: number): number
	local index = cellOf(grid, x, z)
	if index == nil then
		return 0
	end
	return (string.byte(grid.Bed, index) or 0) * grid.BedStep
end

-- 바다 또는 강(Sea/RiverNavigable/RiverNarrow)
function NavMask.isWater(grid: WaterGrid, x: number, z: number): boolean
	return NavMask.classAt(grid, x, z) ~= CLASS_LAND
end

-- 함선·바다형 괴수가 갈 수 있는가: Sea 또는 RiverNavigable. 5·7단계가 쓰는 공개 질의(O(1)).
function NavMask.isNavigableIn(grid: WaterGrid, x: number, z: number): boolean
	local class = NavMask.classAt(grid, x, z)
	return class == CLASS_SEA or class == CLASS_NAVIGABLE
end

-- 계획 테이블(plan.Terrain.Water 를 가진 것)에 대한 같은 질의. 인자 모양: isNavigable(plan, worldX, worldZ)
function NavMask.isNavigable(plan: { Terrain: { Water: WaterGrid } }, x: number, z: number): boolean
	return NavMask.isNavigableIn(plan.Terrain.Water, x, z)
end

return NavMask
