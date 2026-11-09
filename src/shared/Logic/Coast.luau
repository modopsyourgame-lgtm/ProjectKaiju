--!strict
-- [순수] 해안선 기하 모델(3a단계 geo). 계약: docs/stages/stage-3a.md §3.3, 결정 D-056.
--
-- 해안선 = Config.Map.Coast.Points(정규화, z 오름차순)를 월드로 바꾼 꺾은선. 바다는 해안선의 "동쪽"(x 가 큰 쪽)이다.
-- 모든 질의는 계획에 담긴 CoastData(순수 테이블)만 쓴다 → 3b·5·7단계도 설정을 다시 읽지 않고 같은 답을 얻는다.
-- 바다 안의 깊이(Terrain.Water.Bed)는 NavMask.build 가 이 모듈로 계산한다: 해안에서 ShoreRampWidth 만에 SeaDepth 까지 선형으로 깊어진다.
-- (순수 모듈은 require 금지라 반올림·선분 거리는 이 파일 안에 작은 사본을 둔다. 공식은 MapSpace·MapGeom 과 같다.)

local Coast = {}

export type Point = { x: number, z: number }
export type CoastData = {
	Points: { Point }, -- 월드 좌표(round2), z 오름차순. 처음 z = -Size/2, 마지막 z = +Size/2
	SeaDepth: number, -- 바다 최대 깊이(studs)
	ShoreRampWidth: number, -- 해안에서 최대 깊이까지 거리(studs)
}

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

-- 점에서 선분까지 최단 거리
local function distToSegment(px: number, pz: number, a: Point, b: Point): number
	local dx, dz = b.x - a.x, b.z - a.z
	local len2 = dx * dx + dz * dz
	local t = 0
	if len2 > 0 then
		t = math.clamp(((px - a.x) * dx + (pz - a.z) * dz) / len2, 0, 1)
	end
	local cx, cz = a.x + dx * t, a.z + dz * t
	return math.sqrt((px - cx) * (px - cx) + (pz - cz) * (pz - cz))
end

-- z 가 속한 구간 번호 i (points[i].z <= z <= points[i+1].z, 마지막 구간까지)
local function segmentIndex(points: { Point }, z: number): number
	local count = #points
	for i = 1, count - 2 do
		if z <= points[i + 1].z then
			return i
		end
	end
	return count - 1
end

-- 설정(Config.Map)에서 CoastData 를 만든다. 제어점이 z 오름차순·맵을 가로지르지 않으면 오류(설정 버그는 빨리 드러낸다).
function Coast.build(cfg: any): CoastData
	local size = cfg.Size
	local coastCfg = cfg.Coast
	if type(coastCfg) ~= "table" or type(coastCfg.Points) ~= "table" then
		error("Coast.build: Config.Map.Coast.Points 가 없다")
	end
	if #coastCfg.Points < 2 then
		error("Coast.build: Config.Map.Coast.Points 는 2개 이상이어야 한다")
	end
	if not (coastCfg.SeaDepth > 0) then
		error("Coast.build: Config.Map.Coast.SeaDepth 는 0 보다 커야 한다")
	end
	if not (coastCfg.ShoreRampWidth > 0) then
		error("Coast.build: Config.Map.Coast.ShoreRampWidth 는 0 보다 커야 한다")
	end
	local points: { Point } = {}
	for i, p in coastCfg.Points do
		local x = round2((p.X - 0.5) * size)
		local z = round2((p.Z - 0.5) * size)
		if i > 1 and not (z > points[i - 1].z) then
			error(
				"Coast.build: Config.Map.Coast.Points 의 Z 는 엄격히 오름차순이어야 한다("
					.. i
					.. "번째 점)"
			)
		end
		table.insert(points, { x = x, z = z })
	end
	local half = size / 2
	if points[1].z > -half or points[#points].z < half then
		error("Coast.build: Config.Map.Coast.Points 가 맵을 남북으로 가로질러야 한다(Z 0 ~ 1)")
	end
	return { Points = points, SeaDepth = coastCfg.SeaDepth, ShoreRampWidth = coastCfg.ShoreRampWidth }
end

-- 월드 z 에서의 해안선 x(제어점 사이는 선형 보간, 범위 밖 z 는 끝값으로 제한)
function Coast.shoreX(data: CoastData, z: number): number
	local points = data.Points
	local zc = math.clamp(z, points[1].z, points[#points].z)
	local i = segmentIndex(points, zc)
	local a, b = points[i], points[i + 1]
	local t = (zc - a.z) / (b.z - a.z)
	return a.x + (b.x - a.x) * t
end

-- (x, z) 가 바다인가: x > shoreX(z)
function Coast.isSea(data: CoastData, x: number, z: number): boolean
	return x > Coast.shoreX(data, z)
end

-- 해안선까지의 최단 거리(꺾은선 위 점까지, 항상 >= 0)
function Coast.distanceToShore(data: CoastData, x: number, z: number): number
	local points = data.Points
	local best = math.huge
	for i = 1, #points - 1 do
		best = math.min(best, distToSegment(x, z, points[i], points[i + 1]))
	end
	return best
end

-- 부호 있는 거리: 바다 쪽이 +, 육지 쪽이 -. 해안선 위는 0.
function Coast.signedDistance(data: CoastData, x: number, z: number): number
	local distance = Coast.distanceToShore(data, x, z)
	if distance == 0 then
		return 0
	end
	if Coast.isSea(data, x, z) then
		return distance
	end
	return -distance
end

-- 바다 바닥 깊이(studs, 0 이상). 육지면 0, 바다면 min(SeaDepth, 해안 거리 / ShoreRampWidth * SeaDepth) 이고 해안 바로 옆도 0 보다 커야 한다.
function Coast.depthAt(data: CoastData, x: number, z: number): number
	if not Coast.isSea(data, x, z) then
		return 0
	end
	local distance = Coast.distanceToShore(data, x, z)
	return math.min(data.SeaDepth, distance / data.ShoreRampWidth * data.SeaDepth)
end

return Coast
