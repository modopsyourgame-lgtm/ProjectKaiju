--!strict
-- [순수] 강 기하 모델(3a단계 geo). 계약: docs/stages/stage-3a.md §3.3, 결정 D-056.
--
-- 강 = 중심선 꺾은선 + 점마다 폭. 폭은 점 사이를 호 길이로 선형 보간한다(하류 넓고 상류 좁음). 물길마다 별개의 강이다(Kind = "Main" 큰 강 · "Canal" 수로 · "Lake" 호수(폭이 큰 물길 4개를 겹친 불규칙한 호안선, D-380) · "Stream" 개울).
-- 한 점이 강 안인가 = 어떤 강의 중심선까지 거리 <= 그 지점 폭 / 2. 여러 강이 겹치면 폭이 가장 넓은 쪽을 쓴다(동률이면 Id 앞쪽).
-- 깊이 = clamp(폭 * DepthPerWidth, MinDepth, MaxDepth) × (1 - (거리 / 반폭)^2) 의 포물선(둑 쪽으로 얕아짐). 단 강 안이면 최소 BedStep(Config.Map.Raster) 이상.
-- 계획에 담기는 RiverData 는 순수 테이블이다(직렬화 가능). 질의는 이 테이블만 쓴다.
--
-- 계약 보충: RiverData 에는 BedStep 이 없으므로 depthAt 은 선택 인자 minDepth(= Config.Map.Raster.BedStep)를 받는다.
--   minDepth 를 주면 강 안의 깊이는 그 값 이상이고, 안 주면 둑(거리 = 반폭)에서 0 까지 내려간다.
-- NavMask.build 의 래스터화는 이 파일의 최근접 계산(nearest)과 같은 식을 쓴다(같은 셀 중심이면 같은 결과).

local River = {}

export type RiverPoint = { x: number, z: number, w: number, depth: number } -- 월드 좌표(round2), 폭(studs), 중심선 최대 깊이(studs)
export type RiverData = {
	Id: string, -- Config.Map.Rivers 의 키("Main", "Canal", "Lake", "LakeNorth", "LakeSouth", "LakeWest", "StreamWest", "StreamNorth")
	Kind: string, -- "Main" | "Canal" | "Lake" | "Stream"
	Points: { RiverPoint },
	Length: number, -- 중심선 길이(studs, round2)
}
export type Hit = {
	RiverId: string,
	Distance: number, -- 중심선까지 거리
	Width: number, -- 가장 가까운 중심선 지점의 폭
	T: number, -- 그 강의 중심선 위 위치(0=상류 시작, 1=끝)
	Inside: boolean, -- Distance <= Width / 2
}

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

-- 중심선에서 (x, z) 에 가장 가까운 지점: 거리, 그 지점의 폭, 중심 깊이, 시작점부터의 호 길이, 중심선 전체 길이.
-- 거리가 같으면 앞쪽 선분을 쓴다.
local function nearest(points: { RiverPoint }, x: number, z: number): (number, number, number, number, number)
	local bestDist, bestWidth, bestDepth, bestArc = math.huge, 0, 0, 0
	local walked = 0
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local dx, dz = b.x - a.x, b.z - a.z
		local len2 = dx * dx + dz * dz
		local u = 0
		if len2 > 0 then
			u = math.clamp(((x - a.x) * dx + (z - a.z) * dz) / len2, 0, 1)
		end
		local px, pz = a.x + dx * u, a.z + dz * u
		local dist = math.sqrt((x - px) * (x - px) + (z - pz) * (z - pz))
		local len = math.sqrt(len2)
		if dist < bestDist then
			bestDist = dist
			bestWidth = a.w + (b.w - a.w) * u
			bestDepth = a.depth + (b.depth - a.depth) * u
			bestArc = walked + len * u
		end
		walked += len
	end
	return bestDist, bestWidth, bestDepth, bestArc, walked
end

-- 설정(Config.Map.Rivers, Order 순서)에서 RiverData 목록(Order 순서)을 만든다.
function River.build(cfg: any): { RiverData }
	local riversCfg = cfg.Rivers
	if type(riversCfg) ~= "table" or type(riversCfg.Order) ~= "table" then
		error("River.build: Config.Map.Rivers.Order 가 없다")
	end
	local size = cfg.Size
	local result: { RiverData } = {}
	for _, id in riversCfg.Order do
		local def = riversCfg[id]
		if type(def) ~= "table" or type(def.Points) ~= "table" then
			error('River.build: Config.Map.Rivers.Order 의 "' .. tostring(id) .. '" 정의(Points)가 없다')
		end
		if #def.Points < 2 then
			error("River.build: Config.Map.Rivers." .. id .. ".Points 는 2개 이상이어야 한다")
		end
		local points: { RiverPoint } = {}
		for i, p in def.Points do
			if not (p.Width > 0) then
				error(
					"River.build: Config.Map.Rivers." .. id .. ".Points[" .. i .. "].Width 는 0 보다 커야 한다"
				)
			end
			local depth = math.clamp(p.Width * riversCfg.DepthPerWidth, riversCfg.MinDepth, riversCfg.MaxDepth)
			table.insert(points, {
				x = round2((p.X - 0.5) * size),
				z = round2((p.Z - 0.5) * size),
				w = p.Width,
				depth = round2(depth),
			})
		end
		local _, _, _, _, length = nearest(points, 0, 0)
		if not (length > 0) then
			error("River.build: Config.Map.Rivers." .. id .. " 의 중심선 길이가 0 이다")
		end
		table.insert(result, { Id = id, Kind = def.Kind, Points = points, Length = round2(length) })
	end
	return result
end

-- 모든 강에서 찾는다: Inside 인 후보가 있으면 그중 폭이 가장 넓은 것(동률이면 앞쪽 강), 없으면 중심선까지 가장 가까운 것.
-- 두 번째 값은 선택된 후보 지점의 중심 깊이.
local function search(rivers: { RiverData }, x: number, z: number): (Hit?, number)
	local inside: Hit? = nil
	local insideDepth = 0
	local near: Hit? = nil
	local nearDepth = 0
	for _, river in rivers do
		local dist, width, depth, arc, total = nearest(river.Points, x, z)
		local isInside = dist <= width / 2
		local better = false
		if isInside then
			better = inside == nil or width > inside.Width
		elseif inside == nil then
			better = near == nil or dist < near.Distance
		end
		if better then
			local hit: Hit = {
				RiverId = river.Id,
				Distance = dist,
				Width = width,
				T = if total > 0 then math.clamp(arc / total, 0, 1) else 0,
				Inside = isInside,
			}
			if isInside then
				inside, insideDepth = hit, depth
			else
				near, nearDepth = hit, depth
			end
		end
	end
	if inside ~= nil then
		return inside, insideDepth
	end
	return near, nearDepth
end

-- 가장 가까운 "폭이 가장 넓은 후보"를 돌려준다. Inside 인 후보가 있으면 그중 폭이 가장 넓은 것, 없으면 중심선까지 가장 가까운 것. 강이 없으면 nil.
function River.query(rivers: { RiverData }, x: number, z: number): Hit?
	local hit = search(rivers, x, z)
	return hit
end

-- 강 위(Inside)인가
function River.isRiver(rivers: { RiverData }, x: number, z: number): boolean
	local hit = search(rivers, x, z)
	return hit ~= nil and hit.Inside
end

-- 호 길이 비율 t(0~1)에서 보간한 점 값(field = "w" 또는 "depth")
local function interpolate(river: RiverData, t: number, field: string): number
	local points = river.Points
	local _, _, _, _, total = nearest(points, 0, 0)
	local target = math.clamp(t, 0, 1) * total
	local walked = 0
	local last = #points - 1
	for i = 1, last do
		local a, b = points[i], points[i + 1]
		local len = math.sqrt((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z))
		if target <= walked + len or i == last then
			local u = 0
			if len > 0 then
				u = math.clamp((target - walked) / len, 0, 1)
			end
			local va = (a :: any)[field] :: number
			local vb = (b :: any)[field] :: number
			return va + (vb - va) * u
		end
		walked += len
	end
	return (points[1] :: any)[field] :: number
end

-- 호 길이 비율 t(0~1)에서 보간한 폭
function River.widthAt(river: RiverData, t: number): number
	return interpolate(river, t, "w")
end

-- 강 바닥 깊이(studs). 강 밖이면 0, 안이면 minDepth(주어졌다면) 이상.
-- 물길이 겹치는 곳(호수로 들어가는 큰 강·수로 입구)은 겹친 물길의 깊이 중 가장 깊은 값이다(폭이 가장 넓은 물길의 얕은 가장자리가 입구를 막아 마른 띠가 생기지 않게, D-377).
function River.depthAt(rivers: { RiverData }, x: number, z: number, minDepth: number?): number
	local best: number? = nil
	for _, river in rivers do
		local dist, width, centerDepth = nearest(river.Points, x, z)
		local half = width / 2
		if dist <= half then
			local ratio = dist / half
			local depth = centerDepth * (1 - ratio * ratio)
			if best == nil or depth > best then
				best = depth
			end
		end
	end
	if best == nil then
		return 0
	end
	if minDepth ~= nil then
		best = math.max(best, minDepth)
	end
	return best
end

return River
