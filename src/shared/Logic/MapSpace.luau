--!strict
-- [순수] 맵 좌표 변환(3a단계 geo). 계약: docs/stages/stage-3a.md §3.1, 결정 D-054.
--
-- 좌표계: 정규화 (nx, nz) ∈ [0, 1] 는 X=서→동, Z=북→남. 월드 (x, z) 의 원점은 맵 중심이고 +X=동, +Z=남.
--   월드 x = (nx - 0.5) * size, 월드 z = (nz - 0.5) * size. 지면 높이 Y 는 Config.Map.GroundY(여기서 다루지 않는다).
-- 저장하는 모든 월드 좌표는 round2(소수 2자리 반올림)한다. -0 은 0 으로 만든다(해시·문자열 형식의 결정성).
-- Yaw(도): Roblox CFrame.Angles(0, math.rad(Yaw), 0) 와 같다. 지도 위에서 반시계 방향이 +.
--   로컬 (lx, lz) → 월드 오프셋: x' = lx*cos + lz*sin, z' = -lx*sin + lz*cos  (Yaw=90 이면 로컬 +X(동)가 월드 -Z(북)로 간다)
-- 래스터 격자(Grid): { OriginX, OriginZ, CellSize, Cols, Rows }. Origin = 격자 북서 모서리의 월드 좌표.
--   셀 (col, row) 은 0 부터, 1-기반 문자열 인덱스 = row * Cols + col + 1 (행은 북→남, 열은 서→동).

local MapSpace = {}

export type Point = { x: number, z: number }
export type Rect = { x0: number, z0: number, x1: number, z1: number } -- x0<x1, z0<z1 (월드)
export type NormRect = { X0: number, Z0: number, X1: number, Z1: number } -- Config 형식(정규화)
export type Grid = { OriginX: number, OriginZ: number, CellSize: number, Cols: number, Rows: number }

-- 소수 2자리 반올림(0.5 는 올림), -0 → 0
function MapSpace.round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

local round2 = MapSpace.round2

-- 정규화 → 월드(round2 적용)
function MapSpace.toWorld(size: number, nx: number, nz: number): (number, number)
	return round2((nx - 0.5) * size), round2((nz - 0.5) * size)
end

-- 월드 → 정규화(반올림하지 않는다. toWorld 의 역함수)
function MapSpace.toNorm(size: number, x: number, z: number): (number, number)
	return x / size + 0.5, z / size + 0.5
end

-- Config 형식 사각형(정규화) → 월드 사각형
function MapSpace.normRectToWorld(size: number, rect: NormRect): Rect
	local x0, z0 = MapSpace.toWorld(size, rect.X0, rect.Z0)
	local x1, z1 = MapSpace.toWorld(size, rect.X1, rect.Z1)
	return { x0 = x0, z0 = z0, x1 = x1, z1 = z1 }
end

-- yaw(도)의 (sin, cos). 90 의 배수는 정확한 값(0, ±1)을 돌려줘서 부동소수점 오차가 round2 경계를 흔들지 않게 한다.
local function sinCos(yawDeg: number): (number, number)
	local yaw = yawDeg % 360
	if yaw == 0 then
		return 0, 1
	elseif yaw == 90 then
		return 1, 0
	elseif yaw == 180 then
		return 0, -1
	elseif yaw == 270 then
		return -1, 0
	end
	local rad = math.rad(yaw)
	return math.sin(rad), math.cos(rad)
end

-- 로컬 오프셋 (lx, lz) 를 yaw(도) 만큼 돌린 월드 오프셋(round2 하지 않음)
function MapSpace.rotate(yawDeg: number, lx: number, lz: number): (number, number)
	local s, c = sinCos(yawDeg)
	return lx * c + lz * s, -lx * s + lz * c
end

-- 기준점 center 와 yaw 에서 본 로컬 (lx, lz) 의 월드 좌표(round2 적용)
function MapSpace.localToWorld(center: Point, yawDeg: number, lx: number, lz: number): Point
	local dx, dz = MapSpace.rotate(yawDeg, lx, lz)
	return { x = round2(center.x + dx), z = round2(center.z + dz) }
end

-- 정사각형 래스터 격자 명세를 만든다: 맵 전체(-size/2 ~ size/2)를 cellSize 로 나눈다(Cols = Rows = ceil(size / cellSize))
function MapSpace.newGrid(size: number, cellSize: number): Grid
	if not (size > 0) then
		error("MapSpace.newGrid: size 는 0 보다 커야 한다: " .. tostring(size))
	end
	if not (cellSize > 0) then
		error("MapSpace.newGrid: cellSize 는 0 보다 커야 한다: " .. tostring(cellSize))
	end
	local count = math.ceil(size / cellSize)
	return { OriginX = -size / 2, OriginZ = -size / 2, CellSize = cellSize, Cols = count, Rows = count }
end

-- 월드 좌표가 속한 셀의 1-기반 문자열 인덱스. 격자 밖이면 nil
function MapSpace.cellIndex(grid: Grid, x: number, z: number): number?
	local col = math.floor((x - grid.OriginX) / grid.CellSize)
	local row = math.floor((z - grid.OriginZ) / grid.CellSize)
	-- NaN 도 걸러지도록 "안쪽이면" 형태로 비교한다
	if not (col >= 0 and col < grid.Cols and row >= 0 and row < grid.Rows) then
		return nil
	end
	return row * grid.Cols + col + 1
end

-- 셀 (col, row) 중심의 월드 좌표(round2 하지 않음)
function MapSpace.cellCenter(grid: Grid, col: number, row: number): (number, number)
	return grid.OriginX + (col + 0.5) * grid.CellSize, grid.OriginZ + (row + 0.5) * grid.CellSize
end

return MapSpace
