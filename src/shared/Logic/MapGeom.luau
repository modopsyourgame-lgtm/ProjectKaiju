--!strict
-- [순수] 맵 계획용 2D 기하 도우미(3a단계 geo). 계약: docs/stages/stage-3a.md §3.1. 모두 월드 좌표(studs), 순수 계산.
-- 사각형은 축 정렬(AABB)이다. 건물·구조물의 Yaw 는 90 의 배수만 쓰므로(D-058) 회전된 사각형도 w/d 를 바꿔서 AABB 가 된다.
-- 결정성: 질의 결과의 순서는 항상 정해져 있다(공간 색인은 id 오름차순).

local MapGeom = {}

export type Point = { x: number, z: number }
export type Rect = { x0: number, z0: number, x1: number, z1: number }

-- 점 (px,pz) 에서 선분 AB 까지 최단 거리와 선분 위 위치 t ∈ [0,1](A=0, B=1). A==B 면 t=0.
function MapGeom.distPointSegment(
	px: number,
	pz: number,
	ax: number,
	az: number,
	bx: number,
	bz: number
): (number, number)
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	local t = 0
	if len2 > 0 then
		t = math.clamp(((px - ax) * dx + (pz - az) * dz) / len2, 0, 1)
	end
	local cx, cz = ax + dx * t, az + dz * t
	return math.sqrt((px - cx) * (px - cx) + (pz - cz) * (pz - cz)), t
end

-- 중심·크기·yaw(도)로 만든 직사각형의 AABB. yaw 는 90 의 배수가 아니면 회전된 모서리 4개의 외접 AABB.
function MapGeom.rectFromCenter(cx: number, cz: number, w: number, d: number, yawDeg: number): Rect
	local yaw = yawDeg % 360
	if yaw % 90 == 0 then
		local halfW, halfD = w / 2, d / 2
		if yaw == 90 or yaw == 270 then
			halfW, halfD = halfD, halfW
		end
		return { x0 = cx - halfW, z0 = cz - halfD, x1 = cx + halfW, z1 = cz + halfD }
	end
	local rad = math.rad(yaw)
	local s, c = math.sin(rad), math.cos(rad)
	local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local lx, lz = sx * w / 2, sz * d / 2
			local x = cx + lx * c + lz * s
			local z = cz - lx * s + lz * c
			minX, maxX = math.min(minX, x), math.max(maxX, x)
			minZ, maxZ = math.min(minZ, z), math.max(maxZ, z)
		end
	end
	return { x0 = minX, z0 = minZ, x1 = maxX, z1 = maxZ }
end

-- 점이 사각형 안(경계 포함)인가. margin > 0 이면 사각형을 사방으로 그만큼 키워서 본다.
function MapGeom.pointInRect(rect: Rect, x: number, z: number, margin: number?): boolean
	local m = margin or 0
	return x >= rect.x0 - m and x <= rect.x1 + m and z >= rect.z0 - m and z <= rect.z1 + m
end

-- 두 사각형이 겹치는가. gap > 0 이면 서로 gap 이상 떨어져 있어야 "겹치지 않음"(경계가 맞닿는 것은 겹침 아님, gap=0 일 때).
function MapGeom.rectsOverlap(a: Rect, b: Rect, gap: number?): boolean
	local g = gap or 0
	return a.x0 < b.x1 + g and b.x0 < a.x1 + g and a.z0 < b.z1 + g and b.z0 < a.z1 + g
end

-- 선분 AB 와 사각형(inflate 만큼 키움) 사이의 최단 거리가 0 이하인가(교차하거나 안에 있음).
-- 닫힌 사각형과의 슬랩(slab) 교차: 매개변수 t ∈ [0,1] 구간을 축마다 잘라 나간다. 경계에 닿기만 해도 true.
function MapGeom.segmentTouchesRect(
	ax: number,
	az: number,
	bx: number,
	bz: number,
	rect: Rect,
	inflate: number?
): boolean
	local m = inflate or 0
	local t0, t1 = 0, 1
	local axes = {
		{ ax, bx - ax, rect.x0 - m, rect.x1 + m },
		{ az, bz - az, rect.z0 - m, rect.z1 + m },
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

-- 꺾은선(점 배열)의 총 길이
function MapGeom.polylineLength(points: { Point }): number
	local total = 0
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		total += math.sqrt((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z))
	end
	return total
end

-- 꺾은선 시작점에서 dist 만큼 간 곳의 좌표와 그 선분의 진행 방향(단위벡터). dist 는 [0, 길이] 로 제한.
-- 길이가 0 인 선분은 건너뛴다. 길이 0 인 꺾은선(점 하나 포함)은 첫 점과 방향 (0, 0).
function MapGeom.polylineAt(points: { Point }, dist: number): (Point, number, number)
	if #points == 0 then
		error("MapGeom.polylineAt: 점이 없다")
	end
	local target = math.clamp(dist, 0, MapGeom.polylineLength(points))
	local walked = 0
	local lastDirX, lastDirZ = 0, 0
	local lastEnd = points[1]
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local dx, dz = b.x - a.x, b.z - a.z
		local len = math.sqrt(dx * dx + dz * dz)
		if len > 0 then
			lastDirX, lastDirZ = dx / len, dz / len
			lastEnd = b
			if target <= walked + len then
				local u = (target - walked) / len
				return { x = a.x + dx * u, z = a.z + dz * u }, lastDirX, lastDirZ
			end
			walked += len
		end
	end
	return { x = lastEnd.x, z = lastEnd.z }, lastDirX, lastDirZ
end

-- 균일 격자 공간 색인(사각형 등록 → 사각형 질의). 같은 id 를 두 번 넣으면 오류. id 는 양의 정수.
export type SpatialIndex = {
	CellSize: number,
	Cells: { [string]: { number } }, -- "col,row" → id 목록
	Rects: { [number]: Rect },
}

function MapGeom.newIndex(cellSize: number): SpatialIndex
	if not (cellSize > 0) then
		error("MapGeom.newIndex: cellSize 는 0 보다 커야 한다: " .. tostring(cellSize))
	end
	return { CellSize = cellSize, Cells = {}, Rects = {} }
end

-- 사각형이 걸치는 셀 범위(닫힌 구간)
local function cellRange(index: SpatialIndex, rect: Rect, margin: number): (number, number, number, number)
	local size = index.CellSize
	return math.floor((rect.x0 - margin) / size),
		math.floor((rect.z0 - margin) / size),
		math.floor((rect.x1 + margin) / size),
		math.floor((rect.z1 + margin) / size)
end

function MapGeom.indexInsert(index: SpatialIndex, id: number, rect: Rect)
	if type(id) ~= "number" or id < 1 or id ~= math.floor(id) then
		error("MapGeom.indexInsert: id 는 양의 정수여야 한다: " .. tostring(id))
	end
	if index.Rects[id] ~= nil then
		error("MapGeom.indexInsert: id 가 이미 있다: " .. tostring(id))
	end
	index.Rects[id] = { x0 = rect.x0, z0 = rect.z0, x1 = rect.x1, z1 = rect.z1 }
	local c0, r0, c1, r1 = cellRange(index, rect, 0)
	for row = r0, r1 do
		for col = c0, c1 do
			local key = col .. "," .. row
			local list = index.Cells[key]
			if list == nil then
				list = {}
				index.Cells[key] = list
			end
			table.insert(list, id)
		end
	end
end

-- rect(를 inflate 만큼 키운 영역)와 겹치는 id 목록(오름차순, 중복 없음). 후보를 AABB 겹침으로 걸러서 돌려준다.
function MapGeom.indexQuery(index: SpatialIndex, rect: Rect, inflate: number?): { number }
	local margin = inflate or 0
	local c0, r0, c1, r1 = cellRange(index, rect, margin)
	local seen: { [number]: boolean } = {}
	local result = {}
	for row = r0, r1 do
		for col = c0, c1 do
			local list = index.Cells[col .. "," .. row]
			if list ~= nil then
				for _, id in list do
					if not seen[id] then
						seen[id] = true
						if MapGeom.rectsOverlap(rect, index.Rects[id], margin) then
							table.insert(result, id)
						end
					end
				end
			end
		end
	end
	table.sort(result)
	return result
end

return MapGeom
