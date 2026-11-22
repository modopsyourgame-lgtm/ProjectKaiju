--!strict
-- [순수] 해안선 기하 모델(3a단계 geo, D-377 으로 확장). 계약: docs/stages/stage-3a.md §3.3, 결정 D-056·D-377.
--
-- 바다 = 네 가지의 합집합에서 섬을 뺀 것이다(월드 좌표 studs, 모든 질의는 계획에 담긴 CoastData(순수 테이블)만 쓴다).
--   ① 동쪽 바다: 동쪽 해안선 East(z 오름차순 꺾은선, x 가 해안선보다 크면 바다). 끝점이 모서리 C.
--   ② 남쪽 바다: 남쪽 해안선 South(x 오름차순 꺾은선, 끝점이 모서리 C, z 가 해안선보다 크면 바다). 끝 너머(x > C.x)는 모서리 값으로 이어진다.
--   ③ 내해(만): 열린 꺾은선 Bay(서쪽 입구 → 머리 → 동쪽 입구)와 그 아래를 닫은 다각형 안쪽. 입구 두 점은 남쪽 해안선 위라서 만이 남쪽 바다와 이어진다.
--   ④ 섬(Islands): 다각형 안쪽은 육지(바다를 덮는다).
-- 해안선(= 육지와 바다의 경계)은 Boundaries: East · South(만 입구 구간을 뺀 두 조각) · Bay · 섬 둘레. 바다 깊이는 해안까지 거리로 정한다:
--   바다 안 깊이 = min(SeaDepth, 해안 거리 / ShoreRampWidth × SeaDepth), 육지 0.
-- 불규칙한 해안: 제어점(Config.Map.Coast.*.Points, 정규화)을 JitterStep 간격으로 쪼개 해안선 법선 방향으로 값 노이즈만큼 옮긴다(결정적: 시드·키에서 뽑는 정수 해시).
--   동쪽·남쪽 해안은 육지 쪽(서쪽·북쪽)으로만 옮겨 "바다는 x ≥ 0.80, z ≥ 0.88" 을 지킨다. 만·섬은 양쪽으로 옮긴다. 끝점·고정점 근처는 TaperLength 로 줄인다.
-- (순수 모듈은 require 금지라 반올림·선분 거리는 이 파일 안에 작은 사본을 둔다. 공식은 MapSpace·MapGeom 과 같다.)

local Coast = {}

export type Point = { x: number, z: number }
export type Polygon = { Id: string, Points: { Point }, MinX: number, MaxX: number, MinZ: number, MaxZ: number }
export type CoastData = {
	Points: { Point }, -- 동쪽 해안선(월드, z 오름차순, 처음 z = -Size/2, 마지막 = 모서리 C)
	South: { Point }, -- 남쪽 해안선(월드, x 오름차순, 처음 x = -Size/2, 마지막 = 모서리 C)
	Bay: { Point }, -- 내해 꺾은선(서쪽 입구 → 머리 → 동쪽 입구). 입구 두 점은 남쪽 해안선 위
	Islands: { Polygon }, -- 섬 다각형(바다 안의 육지)
	Control: { East: { Point }, South: { Point }, Bay: { Point } }, -- 제어점 월드 좌표(지터 전, 사양 좌표 검사용)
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

-- 정수 해시(0 이상 1 미만). seed·키 숫자·격자 번호에서 결정적으로 뽑는다(난수 상태 없음).
local MASK32 = 4294967295
local function hash01(seed: number, key: number, index: number): number
	local h = bit32.band(seed * 73856093 + key * 19349663 + index * 83492791, MASK32)
	h = bit32.band(bit32.bxor(h, bit32.rshift(h, 13)) * 1274126177, MASK32)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = bit32.band(bit32.bxor(h, bit32.lshift(h, 5)), MASK32)
	h = bit32.band(h * 2654435761, MASK32)
	h = bit32.bxor(h, bit32.rshift(h, 15))
	return h / 4294967296
end

-- 부드러운 값 노이즈(0 이상 1 이하): 격자점 값을 smoothstep 으로 잇는다
local function valueNoise(seed: number, key: number, t: number): number
	local i = math.floor(t)
	local f = t - i
	local s = f * f * (3 - 2 * f)
	local a, b = hash01(seed, key, i), hash01(seed, key, i + 1)
	return a + (b - a) * s
end

-- 문자열 키 → 정수(해시 키)
local function keyOf(text: string): number
	local h = 5381
	for i = 1, #text do
		h = bit32.band(h * 33 + string.byte(text, i), MASK32)
	end
	return h
end

local function worldPoint(size: number, p: any): Point
	return { x = round2((p.X - 0.5) * size), z = round2((p.Z - 0.5) * size) }
end

-- 꺾은선을 step 간격으로 쪼개고(제어점은 그대로 둔다) 법선 방향으로 노이즈만큼 옮긴다.
--   normalOf(tx, tz) → (nx, nz): 접선(단위)에서 옮기는 방향(단위). oneSided 면 0 ~ +amplitude, 아니면 -amplitude ~ +amplitude.
--   fixed[i] = true 인 제어점은 옮기지 않고, 그 둘레 taper 안에서는 옮김을 줄인다. 처음·끝 제어점도 고정이다.
local function jitterLine(
	control: { Point },
	fixed: { [number]: boolean },
	seed: number,
	key: number,
	amplitude: number,
	wavelength: number,
	step: number,
	taper: number,
	oneSided: boolean,
	normalOf: (number, number) -> (number, number)
): { Point }
	local result: { Point } = {}
	local arc = 0
	local fixedArcs: { number } = {}
	local walked = 0
	for i = 1, #control do
		if i > 1 then
			walked += math.sqrt((control[i].x - control[i - 1].x) ^ 2 + (control[i].z - control[i - 1].z) ^ 2)
		end
		if i == 1 or i == #control or fixed[i] then
			table.insert(fixedArcs, walked)
		end
	end
	local function offsetAt(s: number): number
		local nearest = math.huge
		for _, f in fixedArcs do
			nearest = math.min(nearest, math.abs(s - f))
		end
		local weight = if taper > 0 then math.clamp(nearest / taper, 0, 1) else 1
		weight = weight * weight * (3 - 2 * weight)
		local n = valueNoise(seed, key, s / wavelength)
		local signed = if oneSided then n else n * 2 - 1
		return amplitude * signed * weight
	end
	for i = 1, #control - 1 do
		local a, b = control[i], control[i + 1]
		local dx, dz = b.x - a.x, b.z - a.z
		local length = math.sqrt(dx * dx + dz * dz)
		local pieces = math.max(1, math.ceil(length / step))
		local tx, tz = dx / length, dz / length
		local nx, nz = normalOf(tx, tz)
		for k = 0, pieces - 1 do
			local u = k / pieces
			local s = arc + length * u
			local o = if k == 0 and (i == 1 or fixed[i]) then 0 else offsetAt(s)
			table.insert(result, { x = round2(a.x + dx * u + nx * o), z = round2(a.z + dz * u + nz * o) })
		end
		arc += length
	end
	table.insert(result, { x = control[#control].x, z = control[#control].z })
	return result
end

-- z 가 속한 구간 번호 i (points[i].z <= z <= points[i+1].z, 마지막 구간까지): 이분 탐색
local function segmentIndexZ(points: { Point }, z: number): number
	local lo, hi = 1, #points - 1
	while lo < hi do
		local mid = (lo + hi) // 2
		if z <= points[mid + 1].z then
			hi = mid
		else
			lo = mid + 1
		end
	end
	return lo
end

local function segmentIndexX(points: { Point }, x: number): number
	local lo, hi = 1, #points - 1
	while lo < hi do
		local mid = (lo + hi) // 2
		if x <= points[mid + 1].x then
			hi = mid
		else
			lo = mid + 1
		end
	end
	return lo
end

local function polygonOf(id: string, points: { Point }): Polygon
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, p in points do
		minX, maxX = math.min(minX, p.x), math.max(maxX, p.x)
		minZ, maxZ = math.min(minZ, p.z), math.max(maxZ, p.z)
	end
	return { Id = id, Points = points, MinX = minX, MaxX = maxX, MinZ = minZ, MaxZ = maxZ }
end

-- 점이 다각형 안인가(홀짝 규칙). 다각형은 닫혀 있다고 본다(마지막 점 → 처음 점).
local function inPolygon(points: { Point }, x: number, z: number): boolean
	local inside = false
	local count = #points
	local j = count
	for i = 1, count do
		local a, b = points[i], points[j]
		if (a.z > z) ~= (b.z > z) and x < (b.x - a.x) * (z - a.z) / (b.z - a.z) + a.x then
			inside = not inside
		end
		j = i
	end
	return inside
end

-- 설정(Config.Map)에서 CoastData 를 만든다. 설정이 맞지 않으면 오류(설정 버그는 빨리 드러낸다).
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
	local half = size / 2
	local jitter = coastCfg.Jitter or { Amplitude = 0, Wavelength = 1, Step = size, Taper = 0 }
	local seed = cfg.Seed or 0

	-- ① 동쪽 해안선(제어점은 z 엄격 오름차순)
	local eastControl: { Point } = {}
	for i, p in coastCfg.Points do
		local point = worldPoint(size, p)
		if i > 1 and not (point.z > eastControl[i - 1].z) then
			error(
				"Coast.build: Config.Map.Coast.Points 의 Z 는 엄격히 오름차순이어야 한다("
					.. i
					.. "번째 점)"
			)
		end
		table.insert(eastControl, point)
	end
	if eastControl[1].z > -half then
		error("Coast.build: Config.Map.Coast.Points 가 맵 북쪽 끝(Z 0)에서 시작해야 한다")
	end
	local corner = eastControl[#eastControl]

	-- ② 남쪽 해안선(제어점은 x 엄격 오름차순, 끝점 = 모서리)
	local southControl: { Point } = {}
	local southCfg = coastCfg.South
	local hasSouth = type(southCfg) == "table" and type(southCfg.Points) == "table" and #southCfg.Points >= 2
	if type(southCfg) == "table" and type(southCfg.Points) == "table" and #southCfg.Points >= 2 then
		for i, p in southCfg.Points do
			local point = worldPoint(size, p)
			if i > 1 and not (point.x > southControl[i - 1].x) then
				error(
					"Coast.build: Config.Map.Coast.South.Points 의 X 는 엄격히 오름차순이어야 한다("
						.. i
						.. "번째 점)"
				)
			end
			table.insert(southControl, point)
		end
		if southControl[1].x > -half then
			error("Coast.build: Config.Map.Coast.South.Points 가 맵 서쪽 끝(X 0)에서 시작해야 한다")
		end
		local last = southControl[#southControl]
		if math.abs(last.x - corner.x) > 0.01 or math.abs(last.z - corner.z) > 0.01 then
			error(
				"Coast.build: 남쪽 해안선의 끝점이 동쪽 해안선의 끝점(모서리)과 같아야 한다"
			)
		end
	else
		-- 남쪽 바다가 없다(옛 설정): 모서리 아래를 향하는 한 점짜리 해안선으로 본다
		southControl = { { x = -half, z = half + 1 }, { x = corner.x, z = half + 1 } }
	end

	local function westNormal(_tx: number, _tz: number): (number, number)
		return -1, 0
	end
	local function northNormal(_tx: number, _tz: number): (number, number)
		return 0, -1
	end
	local east = jitterLine(
		eastControl,
		{},
		seed,
		keyOf("East"),
		jitter.Amplitude,
		jitter.Wavelength,
		jitter.Step,
		jitter.Taper,
		true,
		westNormal
	)
	-- D-405: 남쪽 해안이 없는 배치(옛 설정 폴백)는 맵 밖의 직선이라 흔들지 않는다(흔들면 맵 남쪽 가장자리에 얇은 바다 띠가 생긴다)
	local south = if not hasSouth
		then southControl
		else jitterLine(
			southControl,
			{},
			seed,
			keyOf("South"),
			jitter.Amplitude,
			jitter.Wavelength,
			jitter.Step,
			jitter.Taper,
			true,
			northNormal
		)

	-- ③ 내해(만): 입구 두 점은 남쪽 해안선 위로 맞춘다. 머리(가장 북쪽 점)는 고정한다.
	local bayControl: { Point } = {}
	local bay: { Point } = {}
	local data: CoastData = {
		Points = east,
		South = south,
		Bay = bay,
		Islands = {},
		Control = { East = eastControl, South = southControl, Bay = bayControl },
		SeaDepth = coastCfg.SeaDepth,
		ShoreRampWidth = coastCfg.ShoreRampWidth,
	}
	local bayCfg = coastCfg.Bay
	if type(bayCfg) == "table" and type(bayCfg.Points) == "table" and #bayCfg.Points >= 3 then
		for _, p in bayCfg.Points do
			table.insert(bayControl, worldPoint(size, p))
		end
		-- 입구 두 점의 z 를 그 x 에서의 남쪽 해안선 값으로
		local function southZ(x: number): number
			local zc = math.clamp(x, south[1].x, south[#south].x)
			local i = segmentIndexX(south, zc)
			local a, b = south[i], south[i + 1]
			return a.z + (b.z - a.z) * ((zc - a.x) / (b.x - a.x))
		end
		bayControl[1] = { x = bayControl[1].x, z = round2(southZ(bayControl[1].x)) }
		bayControl[#bayControl] = { x = bayControl[#bayControl].x, z = round2(southZ(bayControl[#bayControl].x)) }
		local headIndex, headZ = 1, math.huge
		for i, p in bayControl do
			if p.z < headZ then
				headIndex, headZ = i, p.z
			end
		end
		local bayJitter = bayCfg.Jitter or jitter
		local function leftNormal(tx: number, tz: number): (number, number)
			return tz, -tx
		end
		local jittered = jitterLine(
			bayControl,
			{ [headIndex] = true },
			seed,
			keyOf("Bay"),
			bayJitter.Amplitude,
			bayJitter.Wavelength,
			bayJitter.Step,
			bayJitter.Taper,
			false,
			leftNormal
		)
		for _, p in jittered do
			table.insert(bay, p)
		end
	end

	-- ④ 섬: 중심·반지름에서 만든 다각형(반지름을 꼭짓점마다 노이즈로 흔든다)
	for _, def in (coastCfg.Islands or {}) do
		local center = worldPoint(size, def)
		local count = def.Vertices or 20
		local points: { Point } = {}
		local key = keyOf(def.Id)
		for i = 0, count - 1 do
			local angle = i / count * 2 * math.pi
			local n = valueNoise(seed, key, i * (def.Wavelength or 0.5)) -- 값 노이즈는 이어진 두 점이 비슷해야 하므로 i 에 곱한다
			if i == count - 1 then
				n = (n + valueNoise(seed, key, 0)) / 2
			end
			local r = def.Radius * (1 + (def.Irregular or 0) * (n * 2 - 1))
			table.insert(
				points,
				{ x = round2(center.x + math.cos(angle) * r), z = round2(center.z + math.sin(angle) * r) }
			)
		end
		table.insert(data.Islands, polygonOf(def.Id, points))
	end
	return data
end

-- 월드 z 에서의 동쪽 해안선 x(제어점 사이는 선형 보간, 범위 밖 z 는 끝값으로 제한)
function Coast.shoreX(data: CoastData, z: number): number
	local points = data.Points
	local zc = math.clamp(z, points[1].z, points[#points].z)
	local i = segmentIndexZ(points, zc)
	local a, b = points[i], points[i + 1]
	local t = (zc - a.z) / (b.z - a.z)
	return a.x + (b.x - a.x) * t
end

-- 월드 x 에서의 남쪽 해안선 z(범위 밖 x 는 끝값으로 제한)
function Coast.shoreZ(data: CoastData, x: number): number
	local points = data.South
	if points == nil or #points < 2 then
		return math.huge -- 남쪽 바다가 없는 해안(옛 호출·단순 시험용 데이터)
	end
	local xc = math.clamp(x, points[1].x, points[#points].x)
	local i = segmentIndexX(points, xc)
	local a, b = points[i], points[i + 1]
	return a.z + (b.z - a.z) * ((xc - a.x) / (b.x - a.x))
end

-- 만 꺾은선의 경계 상자(x0, x1, z0): 한 번만 계산해 둔다
local bayBoundsCache: { [any]: { number } } = setmetatable({}, { __mode = "k" }) :: any

-- 만 다각형(Bay 꺾은선 + 아래를 닫는 두 점) 안인가
local function inBay(data: CoastData, x: number, z: number): boolean
	local bay = data.Bay
	if bay == nil then
		return false
	end
	local count = #bay
	if count < 3 then
		return false
	end
	local bounds = bayBoundsCache[data]
	if bounds == nil then
		local bx0, bx1, bz0 = math.huge, -math.huge, math.huge
		for _, p in bay do
			bx0, bx1, bz0 = math.min(bx0, p.x), math.max(bx1, p.x), math.min(bz0, p.z)
		end
		bounds = { bx0, bx1, bz0 }
		bayBoundsCache[data] = bounds
	end
	-- 빠른 거름: 꺾은선의 경계 상자 밖이면 만이 아니다(입구 아래는 어차피 남쪽 바다)
	if x < bounds[1] or x > bounds[2] or z < bounds[3] then
		return false
	end
	-- 홀짝 규칙: 꺾은선의 각 선분 + 아래 닫는 선분(입구 끝 → 같은 x 의 맵 아래 → 반대쪽 → 처음 입구)
	local first, last = bay[1], bay[count]
	local inside = false
	local function cross(a: Point, b: Point)
		if (a.z > z) ~= (b.z > z) and x < (b.x - a.x) * (z - a.z) / (b.z - a.z) + a.x then
			inside = not inside
		end
	end
	for i = 1, count - 1 do
		cross(bay[i], bay[i + 1])
	end
	local floorZ = math.max(first.z, last.z) + 100000
	cross(last, { x = last.x, z = floorZ })
	cross({ x = last.x, z = floorZ }, { x = first.x, z = floorZ })
	cross({ x = first.x, z = floorZ }, first)
	return inside
end

-- (x, z) 가 섬 안(육지)인가
local function inIsland(data: CoastData, x: number, z: number): boolean
	for _, island in data.Islands or {} do
		if x >= island.MinX and x <= island.MaxX and z >= island.MinZ and z <= island.MaxZ then
			if inPolygon(island.Points, x, z) then
				return true
			end
		end
	end
	return false
end

-- (x, z) 가 바다인가(내해 포함, 섬 안은 육지)
function Coast.isSea(data: CoastData, x: number, z: number): boolean
	local sea = x > Coast.shoreX(data, z) or z > Coast.shoreZ(data, x) or inBay(data, x, z)
	if sea and data.Islands ~= nil and #data.Islands > 0 and inIsland(data, x, z) then
		return false
	end
	return sea
end

-- (x, z) 가 있는 섬의 Id(섬 밖이면 nil). 섬은 바다 안의 육지다.
function Coast.islandAt(data: CoastData, x: number, z: number): string?
	for _, island in data.Islands or {} do
		if x >= island.MinX and x <= island.MaxX and z >= island.MinZ and z <= island.MaxZ then
			if inPolygon(island.Points, x, z) then
				return island.Id
			end
		end
	end
	return nil
end

-- 바다의 어느 부분인가: "Outer"(동쪽·남쪽 바깥 바다, 섬 밖) | "Bay"(내해: 만 입구 위쪽 안, 남쪽 해안선 위) | nil(바다가 아니다).
function Coast.seaRegion(data: CoastData, x: number, z: number): string?
	if not Coast.isSea(data, x, z) then
		return nil
	end
	if x > Coast.shoreX(data, z) or z > Coast.shoreZ(data, x) then
		return "Outer"
	end
	return "Bay"
end

-- 해안선(육지와 바다의 경계)을 이루는 꺾은선·다각형 변 목록: { a: Point, b: Point } 의 평평한 배열. 한 번 만들어 둔다.
local boundaryCache: { [any]: { any } } = setmetatable({}, { __mode = "k" }) :: any

local function boundaries(data: CoastData): { any }
	local cached = boundaryCache[data]
	if cached ~= nil then
		return cached
	end
	local list: { any } = {}
	local function addLine(points: { Point }, skip: ((Point, Point) -> boolean)?)
		for i = 1, #points - 1 do
			if skip == nil or not skip(points[i], points[i + 1]) then
				table.insert(list, { points[i], points[i + 1] })
			end
		end
	end
	addLine(data.Points, nil)
	-- 남쪽 해안선: 만 입구 사이 구간은 물 안쪽이라 해안이 아니다
	local bay = data.Bay or {}
	if #bay >= 3 then
		local x0 = math.min(bay[1].x, bay[#bay].x)
		local x1 = math.max(bay[1].x, bay[#bay].x)
		addLine(data.South or {}, function(a: Point, b: Point): boolean
			return (a.x + b.x) / 2 > x0 and (a.x + b.x) / 2 < x1
		end)
		addLine(bay, nil)
	else
		addLine(data.South or {}, nil)
	end
	for _, island in data.Islands or {} do
		local points = island.Points
		for i = 1, #points do
			table.insert(list, { points[i], points[i % #points + 1] })
		end
	end
	boundaryCache[data] = list
	return list
end

-- 해안선까지의 최단 거리(항상 >= 0)
function Coast.distanceToShore(data: CoastData, x: number, z: number): number
	local best = math.huge
	for _, edge in boundaries(data) do
		best = math.min(best, distToSegment(x, z, edge[1], edge[2]))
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

-- 해안 거리 격자(depthAt 가속): 해안 변을 BUCKET 정사각 칸에 넣어 두고, 한 점에서는 둘레 칸만 본다(ShoreRampWidth 안쪽만 의미가 있다).
local BUCKET = 400
local bucketCache: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

local function buckets(data: CoastData): any
	local cached = bucketCache[data]
	if cached ~= nil then
		return cached
	end
	local grid: { [number]: { any } } = {}
	local function key(ci: number, cj: number): number
		return ci * 100003 + cj
	end
	for _, edge in boundaries(data) do
		local a, b = edge[1], edge[2]
		-- 변이 걸치는 칸(경계 상자 + ShoreRampWidth 만큼 키운 범위)에 넣는다
		local pad = data.ShoreRampWidth
		local c0 = math.floor((math.min(a.x, b.x) - pad) / BUCKET)
		local c1 = math.floor((math.max(a.x, b.x) + pad) / BUCKET)
		local r0 = math.floor((math.min(a.z, b.z) - pad) / BUCKET)
		local r1 = math.floor((math.max(a.z, b.z) + pad) / BUCKET)
		for ci = c0, c1 do
			for cj = r0, r1 do
				local k = key(ci, cj)
				local cell = grid[k]
				if cell == nil then
					cell = {}
					grid[k] = cell
				end
				table.insert(cell, edge)
			end
		end
	end
	local result = { Grid = grid, Key = key }
	bucketCache[data] = result
	return result
end

-- 해안까지 거리, 단 ShoreRampWidth 이상이면 그 값(깊이 계산에는 이것이면 충분하다. 해안 변 목록 전체를 훑지 않는다)
local function cappedShoreDistance(data: CoastData, x: number, z: number): number
	local index = buckets(data)
	local cell = index.Grid[index.Key(math.floor(x / BUCKET), math.floor(z / BUCKET))]
	local best = data.ShoreRampWidth
	if cell ~= nil then
		for _, edge in cell do
			best = math.min(best, distToSegment(x, z, edge[1], edge[2]))
		end
	end
	return best
end

-- 바다 바닥 깊이(studs, 0 이상). 육지면 0, 바다면 min(SeaDepth, 해안 거리 / ShoreRampWidth * SeaDepth) 이고 해안 바로 옆도 0 보다 커야 한다.
function Coast.depthAt(data: CoastData, x: number, z: number): number
	if not Coast.isSea(data, x, z) then
		return 0
	end
	local distance = cappedShoreDistance(data, x, z)
	return math.min(data.SeaDepth, distance / data.ShoreRampWidth * data.SeaDepth)
end

return Coast
