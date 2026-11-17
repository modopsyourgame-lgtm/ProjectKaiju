--!strict
-- [순수] 높이 지형(2단계, D-377). 지면 높이 격자와 도로 단면(경사 제한·절토·성토)을 계획 단계에서 정한다. Roblox 를 쓰지 않는다(Lune 시험 가능).
--
-- 높이 값 = 육지 윗면의 "GroundY 기준 높이"(studs, 0 이상). 물 칸은 0 으로 두고, 바닥 깊이는 Coast·River 가 정한다(TerrainPlan 이 합친다).
-- 격자 = 물 격자(NavMask)와 같은 칸(CellSize 20). 값은 칸 중심의 높이이고 질의는 칸 중심 사이 쌍선형 보간이다. 칸마다 uint16(작은 쪽 먼저) × Unit(0.25 studs).
--
-- 만드는 순서(결정적: 난수 상태 없이 seed·좌표 해시만 쓴다)
--   ① 자연 높이 = 평지 기복(느린 값 노이즈) + 지역 원(Config.Map.Regions: 구릉·산지·봉우리)의 종류별 범위(Heights.Ranges). 지역 중심 반경 RegionInner 안에서는 값이 [Min, Max] 안이다.
--   ② 물가 램프: 물까지 거리 D 가 CoastRamp 보다 가까우면 높이를 smoothstep(D / CoastRamp) 배한다(물가는 0, 해안 평야·강둑이 낮다).
--   ③ 평탄지(sites): 도시 구역·기지·마을을 지정 높이(Elevation, 복셀 배수)로 평평하게 하고 바깥은 Blend 거리 안에서 자연 높이로 이어 붙인다.
--   ④ 도로: 도로 정점(점 간격 ProfileStep)마다 높이를 정한다. 정점 높이 = clamp((L + U) / 2, lo, hi).
--        L(정점) = min over u (N_u + s × d(u, v)) = 자연 높이 N 아래에서 경사 s 이하인 가장 높은 함수, U = max over u (N_u - s × d) = 위에서 가장 낮은 함수(d = 도로망 위 거리).
--        lo·hi = 고정 정점(허브·정문 = 평탄지 높이)과 교량 상판 하한에서 오는 경사 s 이하 포락선. 포락선은 경사 s 이하라서 결과도 도로 어디서나 경사 s 이하다(교량 상판 하한 = 수면 + 함선 높이 + 여유).
--      도로 중심선의 단면 P 에서 지면은 원뿔로 눌린다: P - SideSlope × e <= 지면 <= P + SideSlope × e (e = 도로 가장자리 밖 거리, 도로 폭 안은 e = 0).
--      그래서 도로는 지면 위에 평평하게 얹히고 옆은 SideSlope 비탈이다(깎기·쌓기). 물 칸은 건드리지 않는다.
--   ⑤ 마을 평탄지는 도로 단면 뒤에 마을 입구 도로 높이로 맞춘다(마을은 도로를 따라간다).
--
-- 이 모듈은 어떤 모듈도 require 하지 않는다(의존성은 인자로 받는다).

local MapHeight = {}

export type Grid = {
	OriginX: number,
	OriginZ: number,
	CellSize: number,
	Cols: number,
	Rows: number,
	Unit: number, -- 값 단위(studs)
	Data: string, -- 칸마다 uint16(작은 쪽 먼저). 높이 = 값 × Unit
	Min: number, -- 육지 칸 최소 높이(studs)
	Max: number, -- 육지 칸 최대 높이(studs)
}

-- 평탄지: 사각형(X0..Z1) 또는 원(Cx·Cz·R). Elevation = 평탄지 높이(GroundY 기준), Pad = 도형을 이만큼 키워서 평평하게, Blend = 그 밖에서 자연 높이로 이어지는 거리.
export type Site = {
	Id: string,
	Shape: string, -- "Rect" | "Circle"
	X0: number?,
	Z0: number?,
	X1: number?,
	Z1: number?,
	Cx: number?,
	Cz: number?,
	R: number?,
	Elevation: number,
	Pad: number,
	Blend: number,
}

-- 도로 단면 한 개: 선분·다리 하나를 이은 정점 목록(월드 x, z, y = GroundY 기준 높이)
export type Profile = { { x: number, z: number, y: number } }

local TWO16 = 65536
local SQRT2 = math.sqrt(2)
local MASK32 = 4294967295
local INNER = 0.5 -- 지역 원에서 "범위 안" 반경 비율(Config 에 두지 않는 모양 상수)

----------------------------------------------------------------------
-- 노이즈
----------------------------------------------------------------------

local function hash01(seed: number, key: number, index: number): number
	local h = bit32.band(seed * 73856093 + key * 19349663 + index * 83492791, MASK32)
	h = bit32.band(bit32.bxor(h, bit32.rshift(h, 13)) * 1274126177, MASK32)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = bit32.band(bit32.bxor(h, bit32.lshift(h, 5)), MASK32)
	h = bit32.band(h * 2654435761, MASK32)
	h = bit32.bxor(h, bit32.rshift(h, 15))
	return h / 4294967296
end

local function keyOf(text: string): number
	local h = 5381
	for i = 1, #text do
		h = (h * 33 + string.byte(text, i)) % 2147483647
	end
	return h
end

-- 2차원 값 노이즈(0 이상 1 이하). (x, z) 는 격자 단위(= 월드 / 파장)
local function valueNoise2(seed: number, key: number, x: number, z: number): number
	local ix, iz = math.floor(x), math.floor(z)
	local fx, fz = x - ix, z - iz
	local sx, sz = fx * fx * (3 - 2 * fx), fz * fz * (3 - 2 * fz)
	local function lattice(i: number, j: number): number
		return hash01(seed, key, i * 7919 + j * 104729)
	end
	local a, b = lattice(ix, iz), lattice(ix + 1, iz)
	local c, d = lattice(ix, iz + 1), lattice(ix + 1, iz + 1)
	local top = a + (b - a) * sx
	local bottom = c + (d - c) * sx
	return top + (bottom - top) * sz
end

-- 3옥타브 합(0 이상 1 이하로 다시 맞춘다)
local function fbm(seed: number, key: number, x: number, z: number): number
	local sum = valueNoise2(seed, key, x, z) * 0.5
	sum += valueNoise2(seed, key + 1, x * 2.03 + 11.7, z * 2.03 - 5.3) * 0.3
	sum += valueNoise2(seed, key + 2, x * 4.11 - 3.1, z * 4.11 + 17.9) * 0.2
	return sum
end

local function smooth01(t: number): number
	local c = math.clamp(t, 0, 1)
	return c * c * (3 - 2 * c)
end

----------------------------------------------------------------------
-- 자연 높이
----------------------------------------------------------------------

type RegionInfo = {
	Name: string,
	Cx: number,
	Cz: number,
	Radius: number,
	Key: number,
	Min: number,
	Max: number,
	Wavelength: number,
	Cone: number,
}

local regionCache: { [any]: { RegionInfo } } = setmetatable({}, { __mode = "k" }) :: any

local function regionsOf(cfg: any): { RegionInfo }
	local cached = regionCache[cfg]
	if cached ~= nil then
		return cached
	end
	local list: { RegionInfo } = {}
	local names: { string } = {}
	for name in cfg.Regions or {} do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		local region = cfg.Regions[name]
		local range = cfg.Heights.Ranges[region.Kind]
		if range == nil then
			error(
				"MapHeight: Config.Map.Heights.Ranges." .. tostring(region.Kind) .. " 가 없다(지역 " .. name .. ")",
				0
			)
		end
		table.insert(list, {
			Name = name,
			Cx = (region.X - 0.5) * cfg.Size,
			Cz = (region.Z - 0.5) * cfg.Size,
			Radius = region.Radius,
			Key = keyOf(name),
			Min = range.Min,
			Max = range.Max,
			Wavelength = range.Wavelength,
			Cone = range.ConeWeight,
		})
	end
	regionCache[cfg] = list
	return list
end

local KEY_PLAIN = keyOf("Height.Plain")
local KEY_DETAIL = keyOf("Height.Detail")

-- 점 (x, z) 의 자연 높이(GroundY 기준, 물·물가 램프·평탄지·도로를 아직 보지 않는다). 항상 0 이상.
function MapHeight.natural(cfg: any, x: number, z: number): number
	local hc = cfg.Heights
	local seed = cfg.Seed
	local h = hc.PlainAmplitude * fbm(seed, KEY_PLAIN, x / hc.PlainWavelength, z / hc.PlainWavelength)
	h += hc.DetailAmplitude * fbm(seed, KEY_DETAIL, x / hc.DetailWavelength, z / hc.DetailWavelength)
	for _, region in regionsOf(cfg) do
		local dx, dz = x - region.Cx, z - region.Cz
		local t = math.sqrt(dx * dx + dz * dz) / region.Radius
		if t < 1 then
			local cone = 1 - math.min(1, t / INNER)
			local rough = fbm(seed, region.Key, x / region.Wavelength, z / region.Wavelength)
			local q = math.clamp(region.Cone * cone + (1 - region.Cone) * rough, 0, 1)
			local value = region.Min + (region.Max - region.Min) * q
			local weight = 1 - smooth01((t - INNER) / (1 - INNER))
			h += (value - h) * weight
		end
	end
	return math.max(0, h)
end

-- 지역 원 안쪽(반경 RegionInner)의 자연 높이 범위가 Config 범위 안인지 시험하려고 노출한다.
function MapHeight.regionInnerFraction(): number
	return INNER
end

----------------------------------------------------------------------
-- 격자
----------------------------------------------------------------------

export type Raw = {
	OriginX: number,
	OriginZ: number,
	CellSize: number,
	Cols: number,
	Rows: number,
	H: { number }, -- 1-기반 [row * Cols + col + 1], 높이(studs)
	Water: { boolean }, -- 물 칸
	Dist: { number }, -- 물까지 거리(studs, 육지 칸. 물 칸은 0)
}

-- 물 칸까지 거리(studs) 변환(체임퍼 2패스). 물 칸 중심까지 거리에서 반 칸을 뺀다(물가 가장자리 기준).
local function distanceField(cols: number, rows: number, cell: number, isWater: { boolean }): { number }
	local INF = 1e9
	local d: { number } = table.create(cols * rows, INF)
	for i = 1, cols * rows do
		if isWater[i] then
			d[i] = 0
		end
	end
	for row = 0, rows - 1 do
		for col = 0, cols - 1 do
			local i = row * cols + col + 1
			local best = d[i]
			if best > 0 then
				if col > 0 then
					best = math.min(best, d[i - 1] + 1)
				end
				if row > 0 then
					best = math.min(best, d[i - cols] + 1)
					if col > 0 then
						best = math.min(best, d[i - cols - 1] + SQRT2)
					end
					if col < cols - 1 then
						best = math.min(best, d[i - cols + 1] + SQRT2)
					end
				end
				d[i] = best
			end
		end
	end
	for row = rows - 1, 0, -1 do
		for col = cols - 1, 0, -1 do
			local i = row * cols + col + 1
			local best = d[i]
			if best > 0 then
				if col < cols - 1 then
					best = math.min(best, d[i + 1] + 1)
				end
				if row < rows - 1 then
					best = math.min(best, d[i + cols] + 1)
					if col < cols - 1 then
						best = math.min(best, d[i + cols + 1] + SQRT2)
					end
					if col > 0 then
						best = math.min(best, d[i + cols - 1] + SQRT2)
					end
				end
				d[i] = best
			end
		end
	end
	for i = 1, cols * rows do
		if d[i] >= INF then
			d[i] = INF
		elseif d[i] > 0 then
			d[i] = math.max(0, d[i] * cell - cell / 2)
		end
	end
	return d
end

local function cellCenter(raw: Raw, col: number, row: number): (number, number)
	return raw.OriginX + (col + 0.5) * raw.CellSize, raw.OriginZ + (row + 0.5) * raw.CellSize
end

-- 평탄지 한 곳을 격자에 적용한다. Elevation 이 안쪽, Blend 바깥에서 자연 높이로 이어진다. 물 칸은 건드리지 않는다.
local function applySite(raw: Raw, site: Site)
	local pad, blend = site.Pad, math.max(site.Blend, 1)
	local reach = pad + blend
	local minX, maxX, minZ, maxZ
	if site.Shape == "Circle" then
		local cx, cz, r = site.Cx :: number, site.Cz :: number, site.R :: number
		minX, maxX, minZ, maxZ = cx - r - reach, cx + r + reach, cz - r - reach, cz + r + reach
	else
		minX, maxX = (site.X0 :: number) - reach, (site.X1 :: number) + reach
		minZ, maxZ = (site.Z0 :: number) - reach, (site.Z1 :: number) + reach
	end
	local c0 = math.max(0, math.floor((minX - raw.OriginX) / raw.CellSize))
	local c1 = math.min(raw.Cols - 1, math.ceil((maxX - raw.OriginX) / raw.CellSize))
	local r0 = math.max(0, math.floor((minZ - raw.OriginZ) / raw.CellSize))
	local r1 = math.min(raw.Rows - 1, math.ceil((maxZ - raw.OriginZ) / raw.CellSize))
	for row = r0, r1 do
		for col = c0, c1 do
			local i = row * raw.Cols + col + 1
			if not raw.Water[i] then
				local x, z = cellCenter(raw, col, row)
				local outside: number
				if site.Shape == "Circle" then
					local dx, dz = x - (site.Cx :: number), z - (site.Cz :: number)
					outside = math.max(0, math.sqrt(dx * dx + dz * dz) - (site.R :: number))
				else
					local dx = math.max((site.X0 :: number) - x, 0, x - (site.X1 :: number))
					local dz = math.max((site.Z0 :: number) - z, 0, z - (site.Z1 :: number))
					outside = math.sqrt(dx * dx + dz * dz)
				end
				local d = outside - pad
				if d <= 0 then
					raw.H[i] = site.Elevation
				elseif d < blend then
					local w = 1 - smooth01(d / blend)
					raw.H[i] += (site.Elevation - raw.H[i]) * w
				end
			end
		end
	end
end

-- 자연 높이 + 물가 램프 + 평탄지로 원시 격자를 만든다. water = NavMask 물 격자(Class 문자열), sites = 평탄지 목록(앞쪽이 먼저 적용, 뒤쪽이 이긴다).
function MapHeight.build(cfg: any, water: any, sites: { Site }): Raw
	local hc = cfg.Heights
	local cols, rows, cell = water.Cols, water.Rows, water.CellSize
	local isWater: { boolean } = table.create(cols * rows, false)
	local class = water.Class
	for i = 1, cols * rows do
		if string.byte(class, i) ~= 0 then
			isWater[i] = true
		end
	end
	local dist = distanceField(cols, rows, cell, isWater)
	local raw: Raw = {
		OriginX = water.OriginX,
		OriginZ = water.OriginZ,
		CellSize = cell,
		Cols = cols,
		Rows = rows,
		H = table.create(cols * rows, 0),
		Water = isWater,
		Dist = dist,
	}
	for row = 0, rows - 1 do
		for col = 0, cols - 1 do
			local i = row * cols + col + 1
			if not isWater[i] then
				local x, z = cellCenter(raw, col, row)
				local h = MapHeight.natural(cfg, x, z)
				h *= smooth01(dist[i] / hc.CoastRamp)
				raw.H[i] = h
			end
		end
	end
	for _, site in sites do
		applySite(raw, site)
	end
	return raw
end

-- 원시 격자를 복사한다(도로 단면 반복 시험·평탄지 재적용용)
function MapHeight.copy(raw: Raw): Raw
	local h: { number } = table.create(#raw.H, 0)
	for i = 1, #raw.H do
		h[i] = raw.H[i]
	end
	return {
		OriginX = raw.OriginX,
		OriginZ = raw.OriginZ,
		CellSize = raw.CellSize,
		Cols = raw.Cols,
		Rows = raw.Rows,
		H = h,
		Water = raw.Water,
		Dist = raw.Dist,
	}
end

function MapHeight.applySites(raw: Raw, sites: { Site })
	for _, site in sites do
		applySite(raw, site)
	end
end

----------------------------------------------------------------------
-- 질의(원시 격자)
----------------------------------------------------------------------

function MapHeight.rawAt(raw: Raw, x: number, z: number): number
	local fx = (x - raw.OriginX) / raw.CellSize - 0.5
	local fz = (z - raw.OriginZ) / raw.CellSize - 0.5
	local c0, r0 = math.floor(fx), math.floor(fz)
	local tx, tz = fx - c0, fz - r0
	local c1, r1 = c0 + 1, r0 + 1
	c0, c1 = math.clamp(c0, 0, raw.Cols - 1), math.clamp(c1, 0, raw.Cols - 1)
	r0, r1 = math.clamp(r0, 0, raw.Rows - 1), math.clamp(r1, 0, raw.Rows - 1)
	local h = raw.H
	local a, b = h[r0 * raw.Cols + c0 + 1], h[r0 * raw.Cols + c1 + 1]
	local c, d = h[r1 * raw.Cols + c0 + 1], h[r1 * raw.Cols + c1 + 1]
	local top = a + (b - a) * tx
	local bottom = c + (d - c) * tx
	return top + (bottom - top) * tz
end

----------------------------------------------------------------------
-- 도로 단면
----------------------------------------------------------------------

type Vertex = { X: number, Z: number, N: number, Pin: number?, DeckMin: number? }
type Edge = { To: number, Length: number }

-- 이진 힙(거리 오름차순)
local function heapPush(heap: { { number } }, entry: { number })
	table.insert(heap, entry)
	local i = #heap
	while i > 1 do
		local parent = i // 2
		if heap[parent][1] <= heap[i][1] then
			break
		end
		heap[parent], heap[i] = heap[i], heap[parent]
		i = parent
	end
end

local function heapPop(heap: { { number } }): { number }
	local top = heap[1]
	local last = table.remove(heap) :: { number }
	if #heap > 0 then
		heap[1] = last
		local i = 1
		local n = #heap
		while true do
			local left, right = i * 2, i * 2 + 1
			local smallest = i
			if left <= n and heap[left][1] < heap[smallest][1] then
				smallest = left
			end
			if right <= n and heap[right][1] < heap[smallest][1] then
				smallest = right
			end
			if smallest == i then
				break
			end
			heap[smallest], heap[i] = heap[i], heap[smallest]
			i = smallest
		end
	end
	return top
end

-- 다중 출발 최단 경로: labels[i] = 정점 i 의 시작값(nil = 없음). 간선 비용 = slope × 길이. 결과 = min over u (label_u + slope × d(u, v)); 도달 못 하면 math.huge.
local function envelope(adj: { { Edge } }, labels: { number? }, slope: number): { number }
	local count = #adj
	local dist: { number } = table.create(count, math.huge)
	local heap: { { number } } = {}
	for i = 1, count do
		local label = labels[i]
		if label ~= nil then
			dist[i] = label
			heapPush(heap, { label, i })
		end
	end
	while #heap > 0 do
		local top = heapPop(heap)
		local d, u = top[1], top[2]
		if d <= dist[u] then
			for _, edge in adj[u] do
				local candidate = d + slope * edge.Length
				if candidate < dist[edge.To] then
					dist[edge.To] = candidate
					heapPush(heap, { candidate, edge.To })
				end
			end
		end
	end
	return dist
end

local function pointKey(x: number, z: number): string
	return string.format("%.2f,%.2f", x, z)
end
MapHeight.pointKey = pointKey -- 도로 정점 키(VertexHeight 의 키)

-- 점 (px, pz) 에서 선분 a → b 까지: 거리, 선분 위 위치(0~1)
local function nearestOnSegment(
	px: number,
	pz: number,
	ax: number,
	az: number,
	bx: number,
	bz: number
): (number, number, number)
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	local t, over = 0, 0
	if len2 > 0 then
		local u = ((px - ax) * dx + (pz - az) * dz) / len2
		t = math.clamp(u, 0, 1)
		over = (u - t) * math.sqrt(len2) -- 조각 끝을 넘은 거리(축 방향). 끝 안쪽이면 0
	end
	local qx, qz = ax + dx * t, az + dz * t
	return math.sqrt((px - qx) * (px - qx) + (pz - qz) * (pz - qz)), t, math.abs(over)
end

export type CarveResult = {
	Profiles: { [string]: Profile }, -- 선분·다리 Id → 단면
	Violations: { string }, -- 경사·하한 위반(비어 있어야 한다)
	MaxSlope: number, -- 도로 단면의 실제 최대 경사
	Vertices: number,
	VertexHeight: { [string]: number }, -- 도로 정점 높이(키 = MapHeight.pointKey(x, z))
}

-- 도로 단면을 정하고 지면을 눌러 맞춘다(raw 를 직접 고친다).
--   roads = { Nodes, Segments, Bridges }(Plan.Roads), pins = 고정 정점 { { x, z, y } }(허브·정문 위치와 높이),
--   bridgeInfo[bridgeId] = { DeckMin = 상판 하한(GroundY 기준) } (교량마다), 위반은 결과에 모은다.
function MapHeight.carveRoads(
	cfg: any,
	raw: Raw,
	roads: { Segments: { any }, Bridges: { any } },
	pins: { { x: number, z: number, y: number } },
	bridgeInfo: { [string]: { DeckMin: number } },
	pinAt: ((number, number) -> number?)?,
	softPinAt: ((number, number) -> number?)?
): CarveResult
	local rc = cfg.Heights.Roads
	local slope: number = rc.MaxSlope
	local step: number = rc.ProfileStep
	local verts: { Vertex } = {}
	local adj: { { Edge } } = {}
	local keyIndex: { [string]: number } = {}

	local function vertexAt(x: number, z: number): number
		local key = pointKey(x, z)
		local index = keyIndex[key]
		if index == nil then
			index = #verts + 1
			keyIndex[key] = index
			verts[index] = { X = x, Z = z, N = MapHeight.rawAt(raw, x, z) }
			adj[index] = {}
		end
		return index
	end

	-- 선분·다리를 ProfileStep 이하 조각으로 나눈 정점 목록(양 끝은 원래 점)
	type Chain = { Id: string, Kind: string, Width: number, Indices: { number }, DeckMin: number? }
	local chains: { Chain } = {}
	local function addChain(id: string, kind: string, width: number, a: any, b: any, deckMin: number?)
		local dx, dz = b.x - a.x, b.z - a.z
		local length = math.sqrt(dx * dx + dz * dz)
		local pieces = math.max(1, math.ceil(length / step))
		local indices: { number } = {}
		for k = 0, pieces do
			local x, z = a.x + dx * k / pieces, a.z + dz * k / pieces
			if k == 0 then
				x, z = a.x, a.z
			elseif k == pieces then
				x, z = b.x, b.z
			end
			local index = vertexAt(x, z)
			table.insert(indices, index)
			if deckMin ~= nil then
				local v = verts[index]
				v.DeckMin = math.max(v.DeckMin or -math.huge, deckMin)
			end
			if k > 0 then
				local prev = indices[#indices - 1]
				if prev ~= index then
					local pv = verts[prev]
					local l = math.sqrt((pv.X - x) * (pv.X - x) + (pv.Z - z) * (pv.Z - z))
					table.insert(adj[prev], { To = index, Length = l })
					table.insert(adj[index], { To = prev, Length = l })
				end
			end
		end
		table.insert(chains, { Id = id, Kind = kind, Width = width, Indices = indices, DeckMin = deckMin })
	end

	for _, segment in roads.Segments do
		addChain(segment.Id, "Road", segment.Width, segment.A, segment.B, nil)
	end
	for _, bridge in roads.Bridges do
		local info = bridgeInfo[bridge.Id]
		addChain(bridge.Id, "Bridge", bridge.Width, bridge.A, bridge.B, if info ~= nil then info.DeckMin else nil)
	end

	local count = #verts
	local violations: { string } = {}

	-- 평탄지 안의 도로 정점은 평탄지 높이로 고정한다(pinAt(x, z) = 그 점이 든 평탄지 코어의 높이, 없으면 nil). 교량 상판 하한에서 오는 포락선이
	-- 그 높이보다 높은 곳(= 교량 진입 경사 구간)은 고정하지 않는다(경사 제한 안에서 상판까지 올라가야 하므로).
	if pinAt ~= nil then
		local deckLabels: { number? } = table.create(count)
		for i = 1, count do
			local deck = verts[i].DeckMin
			if deck ~= nil then
				deckLabels[i] = -deck
			end
		end
		local deckLoNeg = envelope(adj, deckLabels, slope) -- -(상판 하한 포락선)
		for i = 1, count do
			local v = verts[i]
			if v.DeckMin == nil then
				local e = pinAt(v.X, v.Z)
				if e ~= nil and e >= -deckLoNeg[i] - 1e-6 then
					v.Pin = e
				end
			end
		end
	end

	-- 고정 정점
	for _, pin in pins do
		local index = keyIndex[pointKey(pin.x, pin.z)]
		if index ~= nil then
			local v = verts[index]
			v.Pin = pin.y
		end
	end

	-- 포락선
	local lowerLabels: { number? } = table.create(count)
	local upperLabels: { number? } = table.create(count)
	local pinLo: { number? } = table.create(count)
	local pinHi: { number? } = table.create(count)
	for i = 1, count do
		local v = verts[i]
		lowerLabels[i] = v.N
		upperLabels[i] = -v.N
		if v.Pin ~= nil then
			pinLo[i] = -(v.Pin :: number)
			pinHi[i] = v.Pin
		end
		if v.DeckMin ~= nil then
			local deck = v.DeckMin :: number
			if pinLo[i] == nil or -deck < (pinLo[i] :: number) then
				pinLo[i] = -deck
			end
		end
	end
	local lowEnv = envelope(adj, lowerLabels, slope) -- L
	local highEnvNeg = envelope(adj, upperLabels, slope) -- -U
	local loNeg = envelope(adj, pinLo, slope) -- -lo
	local hiEnv = envelope(adj, pinHi, slope) -- hi

	-- 약한 고정(softPinAt, 마을 평탄지): 앞의 고정·교량 상판과 경사 제한이 허락하는 정점만 평탄지 높이로 고정한다(허락하지 않으면 그대로 둔다)
	if softPinAt ~= nil then
		local softIndices: { number } = {}
		for i = 1, count do
			local v = verts[i]
			if v.Pin == nil and v.DeckMin == nil then
				local e = softPinAt(v.X, v.Z)
				if e ~= nil and e >= -loNeg[i] - 1e-6 and e <= hiEnv[i] + 1e-6 then
					v.Pin = e
					pinLo[i] = -e
					pinHi[i] = e
					table.insert(softIndices, i)
				end
			end
		end
		if #softIndices > 0 then
			local newLoNeg = envelope(adj, pinLo, slope)
			local newHiEnv = envelope(adj, pinHi, slope)
			local conflict = false
			for i = 1, count do
				if -newLoNeg[i] > newHiEnv[i] + 1e-6 then
					conflict = true
					break
				end
			end
			if conflict then
				-- 마을 평탄지 고정끼리 부딪쳤다(가까운 두 마을의 높이 차가 경사 제한보다 크다): 약한 고정을 모두 거둔다
				for _, i in softIndices do
					verts[i].Pin = nil
					pinLo[i] = nil
					pinHi[i] = nil
				end
			else
				loNeg, hiEnv = newLoNeg, newHiEnv
			end
		end
	end

	local height: { number } = table.create(count, 0)
	for i = 1, count do
		local l, u = lowEnv[i], -highEnvNeg[i]
		local lo, hi = -loNeg[i], hiEnv[i]
		local h = (l + u) / 2
		if lo > hi + 1e-6 then
			table.insert(
				violations,
				string.format(
					"정점 (%.0f, %.0f): 하한 %.1f > 상한 %.1f (고정 정점·교량 상판 사이 거리가 경사 %.2f 로 모자란다)",
					verts[i].X,
					verts[i].Z,
					lo,
					hi,
					slope
				)
			)
			h = (lo + hi) / 2
		else
			if lo > -math.huge then
				h = math.max(h, lo)
			end
			if hi < math.huge then
				h = math.min(h, hi)
			end
		end
		height[i] = math.max(h, -math.huge)
	end

	-- 단면 목록 + 최대 경사
	local profiles: { [string]: Profile } = {}
	local maxSlope = 0
	for _, chain in chains do
		local profile: Profile = {}
		for k, index in chain.Indices do
			local v = verts[index]
			table.insert(profile, { x = v.X, z = v.Z, y = height[index] })
			if k > 1 then
				local prev = verts[chain.Indices[k - 1]]
				local l = math.sqrt((prev.X - v.X) * (prev.X - v.X) + (prev.Z - v.Z) * (prev.Z - v.Z))
				if l > 0 then
					maxSlope = math.max(maxSlope, math.abs(height[index] - height[chain.Indices[k - 1]]) / l)
				end
			end
		end
		profiles[chain.Id] = profile
	end

	-- 지면 원뿔 눌림: 도로 조각마다 격자 칸의 하한·상한을 모은 뒤 한꺼번에 적용
	local side: number = rc.SideSlope
	local flat: number = rc.FlatMargin
	local reach: number = rc.CutFillMax / side
	local lowBound: { [number]: number } = {}
	local highBound: { [number]: number } = {}
	for _, chain in chains do
		local halfWidth = chain.Width / 2 + flat
		for k = 2, #chain.Indices do
			local va, vb = verts[chain.Indices[k - 1]], verts[chain.Indices[k]]
			local ha, hb = height[chain.Indices[k - 1]], height[chain.Indices[k]]
			local minX, maxX = math.min(va.X, vb.X) - halfWidth - reach, math.max(va.X, vb.X) + halfWidth + reach
			local minZ, maxZ = math.min(va.Z, vb.Z) - halfWidth - reach, math.max(va.Z, vb.Z) + halfWidth + reach
			local c0 = math.max(0, math.floor((minX - raw.OriginX) / raw.CellSize))
			local c1 = math.min(raw.Cols - 1, math.ceil((maxX - raw.OriginX) / raw.CellSize))
			local r0 = math.max(0, math.floor((minZ - raw.OriginZ) / raw.CellSize))
			local r1 = math.min(raw.Rows - 1, math.ceil((maxZ - raw.OriginZ) / raw.CellSize))
			for row = r0, r1 do
				for col = c0, c1 do
					local i = row * raw.Cols + col + 1
					if not raw.Water[i] then
						local x, z = cellCenter(raw, col, row)
						local d, t, over = nearestOnSegment(x, z, va.X, va.Z, vb.X, vb.Z)
						local e = math.max(0, d - halfWidth)
						if e <= reach then
							local p = ha + (hb - ha) * t
							local allow = slope * over -- 조각 끝 바깥 칸은 끝 정점 높이에서 경사 제한만큼 벗어날 수 있다(이웃 조각의 높이와 부딪치지 않게)
							local lo, hi = p - side * e - allow, p + side * e + allow
							local currentLo = lowBound[i]
							if currentLo == nil or lo > currentLo then
								lowBound[i] = lo
							end
							local currentHi = highBound[i]
							if currentHi == nil or hi < currentHi then
								highBound[i] = hi
							end
						end
					end
				end
			end
		end
	end
	for i, lo in lowBound do
		local hi = highBound[i] :: number
		local h = raw.H[i]
		if lo > hi then
			h = (lo + hi) / 2
		else
			h = math.clamp(h, lo, hi)
		end
		raw.H[i] = math.max(0, h)
	end

	local byKey: { [string]: number } = {}
	for key, index in keyIndex do
		byKey[key] = height[index]
	end
	return { Profiles = profiles, Violations = violations, MaxSlope = maxSlope, Vertices = count, VertexHeight = byKey }
end

----------------------------------------------------------------------
-- 포장·질의(계획에 담는 격자)
----------------------------------------------------------------------

-- 원시 격자 → 계획 격자(문자열). 높이는 Unit 의 배수로 반올림한다.
function MapHeight.pack(raw: Raw, unit: number): Grid
	local count = raw.Cols * raw.Rows
	local data = buffer.create(count * 2)
	local minH, maxH = math.huge, 0
	for i = 1, count do
		local h = raw.H[i]
		local value = math.clamp(math.floor(h / unit + 0.5), 0, TWO16 - 1)
		buffer.writeu16(data, (i - 1) * 2, value)
		if not raw.Water[i] then
			local q = value * unit
			minH = math.min(minH, q)
			maxH = math.max(maxH, q)
		end
	end
	if minH == math.huge then
		minH = 0
	end
	return {
		OriginX = raw.OriginX,
		OriginZ = raw.OriginZ,
		CellSize = raw.CellSize,
		Cols = raw.Cols,
		Rows = raw.Rows,
		Unit = unit,
		Data = buffer.tostring(data),
		Min = minH,
		Max = maxH,
	}
end

local bufferCache: { [any]: buffer } = setmetatable({}, { __mode = "k" }) :: any

local function dataBuffer(grid: Grid): buffer
	local cached = bufferCache[grid]
	if cached == nil then
		cached = buffer.fromstring(grid.Data)
		bufferCache[grid] = cached
	end
	return cached
end

-- 칸 (col, row)(0-기반) 높이. 격자 밖은 가장자리 값.
function MapHeight.cell(grid: Grid, col: number, row: number): number
	local c = math.clamp(col, 0, grid.Cols - 1)
	local r = math.clamp(row, 0, grid.Rows - 1)
	return buffer.readu16(dataBuffer(grid), (r * grid.Cols + c) * 2) * grid.Unit
end

-- 점 (x, z) 의 지면 높이(GroundY 기준, 쌍선형). 격자 밖은 가장자리 값.
function MapHeight.at(grid: Grid, x: number, z: number): number
	local fx = (x - grid.OriginX) / grid.CellSize - 0.5
	local fz = (z - grid.OriginZ) / grid.CellSize - 0.5
	local c0, r0 = math.floor(fx), math.floor(fz)
	local tx, tz = fx - c0, fz - r0
	local a, b = MapHeight.cell(grid, c0, r0), MapHeight.cell(grid, c0 + 1, r0)
	local c, d = MapHeight.cell(grid, c0, r0 + 1), MapHeight.cell(grid, c0 + 1, r0 + 1)
	local top = a + (b - a) * tx
	local bottom = c + (d - c) * tx
	return top + (bottom - top) * tz
end

-- 사각형 영역 [x0, x1] × [z0, z1] 안 칸들의 (최소, 최대) 높이. 가장자리 칸은 쌍선형 보간이 겹치는 만큼 한 칸 더 본다.
function MapHeight.range(grid: Grid, x0: number, z0: number, x1: number, z1: number): (number, number)
	local c0 = math.floor((x0 - grid.OriginX) / grid.CellSize - 0.5)
	local c1 = math.floor((x1 - grid.OriginX) / grid.CellSize - 0.5) + 1
	local r0 = math.floor((z0 - grid.OriginZ) / grid.CellSize - 0.5)
	local r1 = math.floor((z1 - grid.OriginZ) / grid.CellSize - 0.5) + 1
	c0, c1 = math.clamp(c0, 0, grid.Cols - 1), math.clamp(c1, 0, grid.Cols - 1)
	r0, r1 = math.clamp(r0, 0, grid.Rows - 1), math.clamp(r1, 0, grid.Rows - 1)
	local lo, hi = math.huge, -math.huge
	local data = dataBuffer(grid)
	for row = r0, r1 do
		for col = c0, c1 do
			local v = buffer.readu16(data, (row * grid.Cols + col) * 2)
			if v < lo then
				lo = v
			end
			if v > hi then
				hi = v
			end
		end
	end
	return lo * grid.Unit, hi * grid.Unit
end

-- 점의 경사(rise / run): 중심 차분(±CellSize/2)에서 구한 기울기 크기
function MapHeight.slopeAt(grid: Grid, x: number, z: number): number
	local half = grid.CellSize / 2
	local dx = (MapHeight.at(grid, x + half, z) - MapHeight.at(grid, x - half, z)) / grid.CellSize
	local dz = (MapHeight.at(grid, x, z + half) - MapHeight.at(grid, x, z - half)) / grid.CellSize
	return math.sqrt(dx * dx + dz * dz)
end

return MapHeight
