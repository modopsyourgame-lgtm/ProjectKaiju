--!strict
-- [순수] 2D(XZ) 공간 격자 색인(9a destruct-logic). 계약: docs/stages/stage-9a.md §3.3, 결정 D-220. 건물·기지 구조물 수천 개 중 반경 안 후보를 빠르게 찾는다(플레이스홀더 건물 약 3.5천 + 구조물).
-- 이 모듈은 Roblox 를 모른다(require 금지, 결정적). 항목 = 문자열 Id 와 XZ 축 정렬 경계 상자 { MinX, MinZ, MaxX, MaxZ }(월드 studs). 상태 객체는 Grid 하나이며 insert/remove 만 변경한다.
--
-- ■ new(cellSize) → Grid: cellSize 는 유한한 양수(아니면 error). 칸 키는 정수 격자 좌표(floor(좌표 / cellSize)) 한 쌍을 하나의 숫자 키로 합친 것(음수 좌표 지원, 좌표 절댓값 1e6 studs 이하 가정).
-- ■ insert(grid, id, minX, minZ, maxX, maxZ): 경계가 유한하고 Min <= Max 여야 한다(아니면 error). 같은 id 가 이미 있으면 먼저 지우고 다시 넣는다. 항목이 걸치는 모든 칸에 등록한다.
-- ■ remove(grid, id) → boolean: 있었으면 true. 없으면 아무 일도 없다.
-- ■ queryCircle(grid, x, z, radius) → { string }: 경계 상자가 중심 (x, z) 반경 radius 인 원과 겹치거나 닿는(상자까지 최단 거리 <= radius) 항목 Id 목록, **Id 오름차순**(결정적). 같은 Id 는 한 번. 비정상 입력(비유한·음수 반경)이면 빈 목록.
-- ■ queryBox(grid, minX, minZ, maxX, maxZ) → { string }: 경계 상자가 이 상자와 겹치거나 닿는 항목, Id 오름차순. 비정상 입력이면 빈 목록.
-- ■ count(grid) → number: 항목 수. has(grid, id) → boolean. boundsOf(grid, id) → { MinX, MinZ, MaxX, MaxZ }?.
-- ■ clear(grid): 전부 지운다(맵 재생성 때).

local SpatialGrid = {}

export type Bounds = { MinX: number, MinZ: number, MaxX: number, MaxZ: number }
export type Grid = {
	CellSize: number,
	Count: number,
	Items: { [string]: Bounds },
	Cells: { [number]: { [string]: boolean } },
}

-- 칸 키: 정수 격자 좌표 한 쌍 → 숫자 하나(|칸 좌표| < CELL_OFFSET 이면 서로 겹치지 않는다. 경계 밖 좌표는 가장자리 칸으로 눌러 담는다)
local CELL_OFFSET = 1048576 -- 2^20 (구조 상수)
local CELL_STRIDE = 2097152 -- 2^21 (구조 상수)

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function cellOf(grid: Grid, coordinate: number): number
	return math.clamp(math.floor(coordinate / grid.CellSize), -CELL_OFFSET + 1, CELL_OFFSET - 1)
end

local function keyOf(cx: number, cz: number): number
	return (cx + CELL_OFFSET) * CELL_STRIDE + (cz + CELL_OFFSET)
end

function SpatialGrid.new(cellSize: number): Grid
	if not isFinite(cellSize) or cellSize <= 0 then
		error("SpatialGrid: cellSize 는 유한한 양수여야 한다")
	end
	return { CellSize = cellSize, Count = 0, Items = {}, Cells = {} }
end

function SpatialGrid.remove(grid: Grid, id: string): boolean
	local bounds = grid.Items[id]
	if bounds == nil then
		return false
	end
	for cx = cellOf(grid, bounds.MinX), cellOf(grid, bounds.MaxX) do
		for cz = cellOf(grid, bounds.MinZ), cellOf(grid, bounds.MaxZ) do
			local key = keyOf(cx, cz)
			local cell = grid.Cells[key]
			if cell ~= nil then
				cell[id] = nil
				if next(cell) == nil then
					grid.Cells[key] = nil
				end
			end
		end
	end
	grid.Items[id] = nil
	grid.Count -= 1
	return true
end

function SpatialGrid.insert(grid: Grid, id: string, minX: number, minZ: number, maxX: number, maxZ: number)
	if not (isFinite(minX) and isFinite(minZ) and isFinite(maxX) and isFinite(maxZ)) then
		error("SpatialGrid: 경계가 유한하지 않다: " .. tostring(id))
	end
	if minX > maxX or minZ > maxZ then
		error("SpatialGrid: Min 이 Max 보다 크다: " .. tostring(id))
	end
	SpatialGrid.remove(grid, id)
	grid.Items[id] = { MinX = minX, MinZ = minZ, MaxX = maxX, MaxZ = maxZ }
	grid.Count += 1
	for cx = cellOf(grid, minX), cellOf(grid, maxX) do
		for cz = cellOf(grid, minZ), cellOf(grid, maxZ) do
			local key = keyOf(cx, cz)
			local cell = grid.Cells[key]
			if cell == nil then
				cell = {}
				grid.Cells[key] = cell
			end
			cell[id] = true
		end
	end
end

-- 질의 상자 [minX..maxX] × [minZ..maxZ] 가 걸치는 칸의 후보 Id 집합(칸이 항목 수보다 많으면 항목 전체)
local function candidates(grid: Grid, minX: number, minZ: number, maxX: number, maxZ: number): { [string]: boolean }
	local found: { [string]: boolean } = {}
	local x0, x1 = cellOf(grid, minX), cellOf(grid, maxX)
	local z0, z1 = cellOf(grid, minZ), cellOf(grid, maxZ)
	local cellCount = (x1 - x0 + 1) * (z1 - z0 + 1)
	if cellCount > grid.Count then
		for id in grid.Items do
			found[id] = true
		end
		return found
	end
	for cx = x0, x1 do
		for cz = z0, z1 do
			local cell = grid.Cells[keyOf(cx, cz)]
			if cell ~= nil then
				for id in cell do
					found[id] = true
				end
			end
		end
	end
	return found
end

local function sortedIds(set: { [string]: boolean }): { string }
	local list = {}
	for id in set do
		table.insert(list, id)
	end
	table.sort(list)
	return list
end

function SpatialGrid.queryCircle(grid: Grid, x: number, z: number, radius: number): { string }
	if not (isFinite(x) and isFinite(z) and isFinite(radius)) or radius < 0 then
		return {}
	end
	local hits: { [string]: boolean } = {}
	for id in candidates(grid, x - radius, z - radius, x + radius, z + radius) do
		local b = grid.Items[id]
		local dx = math.max(b.MinX - x, 0, x - b.MaxX)
		local dz = math.max(b.MinZ - z, 0, z - b.MaxZ)
		if dx * dx + dz * dz <= radius * radius then
			hits[id] = true
		end
	end
	return sortedIds(hits)
end

function SpatialGrid.queryBox(grid: Grid, minX: number, minZ: number, maxX: number, maxZ: number): { string }
	if not (isFinite(minX) and isFinite(minZ) and isFinite(maxX) and isFinite(maxZ)) or minX > maxX or minZ > maxZ then
		return {}
	end
	local hits: { [string]: boolean } = {}
	for id in candidates(grid, minX, minZ, maxX, maxZ) do
		local b = grid.Items[id]
		if b.MinX <= maxX and b.MaxX >= minX and b.MinZ <= maxZ and b.MaxZ >= minZ then
			hits[id] = true
		end
	end
	return sortedIds(hits)
end

function SpatialGrid.count(grid: Grid): number
	return grid.Count
end

function SpatialGrid.has(grid: Grid, id: string): boolean
	return grid.Items[id] ~= nil
end

function SpatialGrid.boundsOf(grid: Grid, id: string): Bounds?
	local bounds = grid.Items[id]
	if bounds == nil then
		return nil
	end
	return { MinX = bounds.MinX, MinZ = bounds.MinZ, MaxX = bounds.MaxX, MaxZ = bounds.MaxZ }
end

function SpatialGrid.clear(grid: Grid)
	grid.Items = {}
	grid.Count = 0
	grid.Cells = {}
end

return SpatialGrid
