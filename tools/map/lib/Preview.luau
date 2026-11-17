--!strict
-- [도구 라이브러리 · 순수] 맵 계획 → 픽셀 래스터라이즈(3a단계 plan). 계약: docs/stages/stage-3a.md §3.11.
-- 1픽셀 = Config.Map.Preview.StudsPerPixel studs(기본 10 → 1000x1000). 색은 Config.Map.Preview.Colors.
-- 그리는 순서(아래가 위에 덮인다): 육지 → 숲(나무 점이 아니라 숲 규칙을 만족하는 육지 영역 연하게) → 바다·강(Terrain.Water 클래스: 항행 가능/불가 구분)
--   → 도시 구역(연한 사각형 윤곽 또는 채움) → 건물 점(Building 색, 도시 건물·집) → 마을(Town 색 원) → 도로(Arterial·거리) → 다리 → 기지(종류별 색: 기지 영역 사각형 + 구조물).
-- 좌표: 픽셀 (px, py) 의 월드 = ((px + 0.5) * StudsPerPixel - Size/2, (py + 0.5) * StudsPerPixel - Size/2). 북쪽이 위, 동쪽이 오른쪽(사양 스케치와 같은 방향).
--
-- 높이 표현(2단계, D-377): options.Relief = true 이고 options.MapHeight(Logic/MapHeight)가 있으면 육지에 음영(북서쪽 빛)·높이 색조·등고선을, 바다·강에 깊이 음영을 더한다.
--   등고선 = Config.Map.Preview.Relief.ContourInterval studs 마다 가는 선, IndexEvery 번째는 굵게(진하게). 끄면 옛 그림 그대로다(스펙이 색 위치를 본다).
--
-- 구현 메모: 이 파일은 Roblox 도 Lune 도 모른다(순수 계산). 숲 영역은 "나무가 서 있는 육지"를 나무 둘레 반경만큼 칠해서 보여 준다
-- (숲 규칙 판정은 ForestLayout 이 이미 끝낸 결과가 나무 목록이므로, 그림은 그 결과를 그대로 따른다).
-- 도시 구역·기지 영역은 물 위(강·바다)를 덮지 않는다(강이 도시 안을 지나는 모습이 보여야 한다).

local Preview = {}

export type Image = { Width: number, Height: number, Pixels: buffer } -- Pixels = 픽셀당 RGB 3바이트

type Color = { number }

-- 클래스 바이트(Data/MapKinds.WaterClass 와 같은 값. 저장 형식의 일부라 바꾸면 Config.Map.Version 이 오른다)
local CLASS_LAND = 0
local CLASS_SEA = 1
local CLASS_RIVER_NAVIGABLE = 2
local CLASS_RIVER_NARROW = 3

-- 그림 모양 상수(게임플레이 수치가 아니라 미리보기 표현용)
local FOREST_STAMP_DIVISOR = 4 -- 나무 하나가 칠하는 원 반경 = ClusterRadius / StudsPerPixel / 이 값 (군집이 이어진 덩어리로 보이게)
local ZONE_FILL_BLEND = 0.55 -- 도시 구역 채움을 아래 색과 섞는 비율(연하게)
local BASE_FILL_BLEND = 0.35 -- 기지 영역 채움 비율
local TOWN_DOT_RADIUS_PX = 2.5 -- 마을 중심점 반경(픽셀)
local TOWN_RING_MIN_RADIUS_PX = 3 -- 마을 원 최소 반경(픽셀)
local ROAD_MIN_WIDTH_PX = 1 -- 도로 최소 굵기(픽셀)
local STAMP_STEP_PX = 0.5 -- 선분을 따라 도장 찍는 간격(픽셀)
local SHIP_SPAWN_RADIUS_PX = 2 -- 함선 소환 표식 반경(픽셀)

-- 범례(그리는 순서). Key 는 Config.Map.Preview.Colors 의 키.
local LEGEND: { { Key: string, Meaning: string } } = {
	{ Key = "Land", Meaning = "육지(숲도 도시도 아닌 곳)" },
	{ Key = "Forest", Meaning = "숲(나무가 서 있는 육지)" },
	{ Key = "Sea", Meaning = "바다(항상 항행 가능)" },
	{ Key = "RiverNavigable", Meaning = "강 - 항행 가능(폭 >= 항행 기준 폭)" },
	{ Key = "RiverNarrow", Meaning = "강 - 항행 불가(폭 < 항행 기준 폭, 지류 포함)" },
	{ Key = "CityZone", Meaning = "도시 구역(사양 사각형, 물 위는 덮지 않음)" },
	{ Key = "Building", Meaning = "건물(도시 건물과 마을 집, 위에서 본 바닥 면)" },
	{ Key = "Town", Meaning = "마을(중심점과 마을을 덮는 원)" },
	{ Key = "Road", Meaning = "도로(간선·도시 거리·마을 거리)" },
	{ Key = "Bridge", Meaning = "다리(강 위 도로 구간)" },
	{ Key = "BaseGround", Meaning = "육군 기지(영역은 연하게, 구조물은 진하게)" },
	{ Key = "BaseAir", Meaning = "공군 기지(활주로 포함)" },
	{ Key = "BaseNaval", Meaning = "해군 기지(해안 부두 포함, 함선 소환 지점 점)" },
}

local function colorOf(cfg: any, key: string): Color
	local color = cfg.Preview.Colors[key]
	if type(color) ~= "table" or #color ~= 3 then
		error("Preview: Config.Map.Preview.Colors." .. key .. " 는 {r, g, b} 여야 한다")
	end
	return color
end

-- 래스터 도구 ---------------------------------------------------------------------------------

type Canvas = { Width: number, Height: number, Pixels: buffer, Scale: number, Origin: number }

local function setPixel(canvas: Canvas, px: number, py: number, color: Color)
	if px < 0 or py < 0 or px >= canvas.Width or py >= canvas.Height then
		return
	end
	local offset = (py * canvas.Width + px) * 3
	local pixels = canvas.Pixels
	buffer.writeu8(pixels, offset, color[1])
	buffer.writeu8(pixels, offset + 1, color[2])
	buffer.writeu8(pixels, offset + 2, color[3])
end

-- 아래 색과 blend(0~1) 비율로 섞어 칠한다(0 = 아래 색 그대로)
local function blendPixel(canvas: Canvas, px: number, py: number, color: Color, blend: number)
	if px < 0 or py < 0 or px >= canvas.Width or py >= canvas.Height then
		return
	end
	local offset = (py * canvas.Width + px) * 3
	local pixels = canvas.Pixels
	for channel = 0, 2 do
		local under = buffer.readu8(pixels, offset + channel)
		buffer.writeu8(pixels, offset + channel, math.floor(under + (color[channel + 1] - under) * blend + 0.5))
	end
end

-- 월드 좌표 → 픽셀 좌표(소수. 픽셀 (px, py) 의 중심이 정수 + 0.5)
local function toPixelX(canvas: Canvas, x: number): number
	return (x + canvas.Origin) / canvas.Scale
end

-- 월드 사각형이 덮는 픽셀 범위(경계 안쪽에 중심이 든 픽셀). 최소 1 픽셀은 칠한다.
local function pixelRange(canvas: Canvas, lo: number, hi: number): (number, number)
	local first = math.ceil(toPixelX(canvas, lo) - 0.5)
	local last = math.floor(toPixelX(canvas, hi) - 0.5)
	if last < first then
		local middle = math.floor(toPixelX(canvas, (lo + hi) / 2))
		return middle, middle
	end
	return first, last
end

-- plot(px, py) 를 사각형 안 픽셀마다 부른다(캔버스 밖은 건너뜀)
local function eachRectPixel(
	canvas: Canvas,
	x0: number,
	z0: number,
	x1: number,
	z1: number,
	plot: (number, number) -> ()
)
	local c0, c1 = pixelRange(canvas, x0, x1)
	local r0, r1 = pixelRange(canvas, z0, z1)
	c0, c1 = math.max(c0, 0), math.min(c1, canvas.Width - 1)
	r0, r1 = math.max(r0, 0), math.min(r1, canvas.Height - 1)
	for py = r0, r1 do
		for px = c0, c1 do
			plot(px, py)
		end
	end
end

-- 중심 (cx, cz) 월드, 반경 radiusPx(픽셀) 원 안 픽셀마다 plot
local function eachDiscPixel(canvas: Canvas, cx: number, cz: number, radiusPx: number, plot: (number, number) -> ())
	local fx, fz = toPixelX(canvas, cx), toPixelX(canvas, cz)
	local c0, c1 = math.max(math.floor(fx - radiusPx), 0), math.min(math.ceil(fx + radiusPx), canvas.Width - 1)
	local r0, r1 = math.max(math.floor(fz - radiusPx), 0), math.min(math.ceil(fz + radiusPx), canvas.Height - 1)
	local limit = radiusPx * radiusPx
	for py = r0, r1 do
		for px = c0, c1 do
			local dx, dz = px + 0.5 - fx, py + 0.5 - fz
			if dx * dx + dz * dz <= limit then
				plot(px, py)
			end
		end
	end
end

-- 원 둘레(두께 1 픽셀)
local function eachRingPixel(canvas: Canvas, cx: number, cz: number, radiusPx: number, plot: (number, number) -> ())
	local fx, fz = toPixelX(canvas, cx), toPixelX(canvas, cz)
	local c0, c1 = math.max(math.floor(fx - radiusPx - 1), 0), math.min(math.ceil(fx + radiusPx + 1), canvas.Width - 1)
	local r0, r1 = math.max(math.floor(fz - radiusPx - 1), 0), math.min(math.ceil(fz + radiusPx + 1), canvas.Height - 1)
	local inner, outer = math.max(radiusPx - 0.5, 0), radiusPx + 0.5
	for py = r0, r1 do
		for px = c0, c1 do
			local dx, dz = px + 0.5 - fx, py + 0.5 - fz
			local d2 = dx * dx + dz * dz
			if d2 >= inner * inner and d2 <= outer * outer then
				plot(px, py)
			end
		end
	end
end

-- 선분 A→B 를 widthStuds 굵기로 칠한다(선분을 따라 작은 사각 도장을 찍는다)
local function strokeSegment(
	canvas: Canvas,
	a: { x: number, z: number },
	b: { x: number, z: number },
	widthStuds: number,
	color: Color
)
	local widthPx = math.max(widthStuds / canvas.Scale, ROAD_MIN_WIDTH_PX)
	local half = widthPx / 2
	local ax, az = toPixelX(canvas, a.x), toPixelX(canvas, a.z)
	local bx, bz = toPixelX(canvas, b.x), toPixelX(canvas, b.z)
	local length = math.sqrt((bx - ax) * (bx - ax) + (bz - az) * (bz - az))
	local steps = math.max(1, math.ceil(length / STAMP_STEP_PX))
	for i = 0, steps do
		local u = i / steps
		local fx, fz = ax + (bx - ax) * u, az + (bz - az) * u
		-- 중심이 (fx, fz) 에서 half 이내(축 방향)인 픽셀을 칠한다
		for py = math.ceil(fz - half - 0.5), math.floor(fz + half - 0.5) do
			for px = math.ceil(fx - half - 0.5), math.floor(fx + half - 0.5) do
				setPixel(canvas, px, py, color)
			end
		end
	end
end

-- 90 의 배수 Yaw 로 돌린 w × d 사각형의 월드 AABB(건물·구조물). 90 의 배수가 아니면 바깥 상자.
local function footprintRect(
	cx: number,
	cz: number,
	w: number,
	d: number,
	yaw: number
): (number, number, number, number)
	local turned = yaw % 180 == 90
	local hw, hd = w / 2, d / 2
	if turned then
		hw, hd = hd, hw
	elseif yaw % 180 ~= 0 then
		local reach = math.sqrt(w * w + d * d) / 2
		hw, hd = reach, reach
	end
	return cx - hw, cz - hd, cx + hw, cz + hd
end

-- 렌더 -----------------------------------------------------------------------------------------

-- plan = MapPlan.Plan, cfg = Config.Map. options(선택) = { Relief: boolean?, MapHeight: any? }. 순수 계산(파일·시계 없음).
function Preview.render(plan: any, cfg: any, options: any?): Image
	local studsPerPixel = cfg.Preview.StudsPerPixel
	if not (type(studsPerPixel) == "number" and studsPerPixel > 0) then
		error("Preview.render: Config.Map.Preview.StudsPerPixel 는 0 보다 커야 한다")
	end
	local size = plan.Size
	local dimension = math.ceil(size / studsPerPixel)
	local canvas: Canvas = {
		Width = dimension,
		Height = dimension,
		Pixels = buffer.create(dimension * dimension * 3),
		Scale = studsPerPixel,
		Origin = size / 2,
	}

	local colors = {}
	for _, entry in LEGEND do
		colors[entry.Key] = colorOf(cfg, entry.Key)
	end

	-- 1) 육지·바다·강: 픽셀 중심의 물 격자 클래스
	local water = plan.Terrain.Water
	local classByClass: { [number]: Color } = {
		[CLASS_LAND] = colors.Land,
		[CLASS_SEA] = colors.Sea,
		[CLASS_RIVER_NAVIGABLE] = colors.RiverNavigable,
		[CLASS_RIVER_NARROW] = colors.RiverNarrow,
	}
	local isLand: { boolean } = table.create(dimension * dimension, false) -- 숲·도시 칠하기가 "육지만" 칠하도록 기억
	for py = 0, dimension - 1 do
		local worldZ = (py + 0.5) * studsPerPixel - canvas.Origin
		local row = math.floor((worldZ - water.OriginZ) / water.CellSize)
		for px = 0, dimension - 1 do
			local class = CLASS_LAND
			if row >= 0 and row < water.Rows then
				local worldX = (px + 0.5) * studsPerPixel - canvas.Origin
				local col = math.floor((worldX - water.OriginX) / water.CellSize)
				if col >= 0 and col < water.Cols then
					class = string.byte(water.Class, row * water.Cols + col + 1) or CLASS_LAND
				end
			end
			isLand[py * dimension + px + 1] = class == CLASS_LAND
			setPixel(canvas, px, py, classByClass[class] or colors.Land)
		end
	end
	local function onLand(px: number, py: number): boolean
		return px >= 0 and py >= 0 and px < dimension and py < dimension and isLand[py * dimension + px + 1]
	end

	-- 1b) 높이 표현(선택): 육지 음영·높이 색조·등고선, 물 깊이 음영
	local relief = options ~= nil and options.Relief == true and options.MapHeight ~= nil and plan.Terrain.Height ~= nil
	if relief then
		local MapHeight = options.MapHeight
		local grid = plan.Terrain.Height
		local rc = cfg.Preview.Relief
		local top = grid.Max
		local function heightAtPx(px: number, py: number): number
			return MapHeight.at(
				grid,
				(px + 0.5) * studsPerPixel - canvas.Origin,
				(py + 0.5) * studsPerPixel - canvas.Origin
			)
		end
		for py = 0, dimension - 1 do
			for px = 0, dimension - 1 do
				local offset = (py * dimension + px) * 3
				local r, g, b =
					buffer.readu8(canvas.Pixels, offset),
					buffer.readu8(canvas.Pixels, offset + 1),
					buffer.readu8(canvas.Pixels, offset + 2)
				if isLand[py * dimension + px + 1] then
					local h = heightAtPx(px, py)
					-- 음영: 북서쪽(왼쪽 위)에서 오는 빛. 기울기(rise/run)를 ShadeScale 배로 키운다
					local gx = (heightAtPx(px + 1, py) - heightAtPx(px - 1, py)) / (2 * studsPerPixel)
					local gz = (heightAtPx(px, py + 1) - heightAtPx(px, py - 1)) / (2 * studsPerPixel)
					local shade =
						math.clamp(1 + rc.ShadeScale * (gx + gz) * -0.7071, 1 - rc.ShadeStrength, 1 + rc.ShadeStrength)
					-- 높이 색조: 낮은 곳은 육지 색 그대로, 높을수록 회갈색→흰색 쪽으로
					local t = math.clamp(h / math.max(top, 1), 0, 1)
					local tint = rc.HighColor
					r = r + (tint[1] - r) * t * rc.TintStrength
					g = g + (tint[2] - g) * t * rc.TintStrength
					b = b + (tint[3] - b) * t * rc.TintStrength
					r, g, b = r * shade, g * shade, b * shade
					-- 등고선
					local interval = rc.ContourInterval
					local level = math.floor(h / interval)
					local right, down =
						math.floor(heightAtPx(px + 1, py) / interval), math.floor(heightAtPx(px, py + 1) / interval)
					if level ~= right or level ~= down then
						local index = math.max(level, if level ~= right then right else down)
						local k = if index % rc.IndexEvery == 0 then rc.IndexDarken else rc.ContourDarken
						r, g, b = r * (1 - k), g * (1 - k), b * (1 - k)
					end
				else
					local wx = (px + 0.5) * studsPerPixel - canvas.Origin
					local wz = (py + 0.5) * studsPerPixel - canvas.Origin
					local col = math.floor((wx - water.OriginX) / water.CellSize)
					local row = math.floor((wz - water.OriginZ) / water.CellSize)
					if col >= 0 and col < water.Cols and row >= 0 and row < water.Rows then
						local bed = string.byte(water.Bed, row * water.Cols + col + 1) or 0
						local depth = bed * (water.BedStep or 1)
						local k = math.clamp(depth / rc.DepthScale, 0, 1) * rc.DepthDarken
						r, g, b = r * (1 - k), g * (1 - k), b * (1 - k)
					end
				end
				buffer.writeu8(canvas.Pixels, offset, math.clamp(math.floor(r + 0.5), 0, 255))
				buffer.writeu8(canvas.Pixels, offset + 1, math.clamp(math.floor(g + 0.5), 0, 255))
				buffer.writeu8(canvas.Pixels, offset + 2, math.clamp(math.floor(b + 0.5), 0, 255))
			end
		end
	end

	-- 2) 숲: 나무 둘레를 육지에만 칠한다
	local stamp = math.max(1, cfg.Forest.ClusterRadius / studsPerPixel / FOREST_STAMP_DIVISOR)
	for _, tree in plan.Trees do
		eachDiscPixel(canvas, tree.x, tree.z, stamp, function(px, py)
			if onLand(px, py) then
				if relief then
					blendPixel(canvas, px, py, colors.Forest, cfg.Preview.Relief.ForestBlend) -- 음영이 비치게 섞는다
				else
					setPixel(canvas, px, py, colors.Forest)
				end
			end
		end)
	end

	-- 3) 도시 구역: 육지 위만 연하게 채운다
	for _, zone in plan.Zones do
		local rect = zone.Rect
		eachRectPixel(canvas, rect.x0, rect.z0, rect.x1, rect.z1, function(px, py)
			if onLand(px, py) then
				blendPixel(canvas, px, py, colors.CityZone, ZONE_FILL_BLEND)
			end
		end)
	end

	-- 4) 건물(도시 건물·집): 바닥 면 사각형
	for _, building in plan.Buildings do
		local x0, z0, x1, z1 =
			footprintRect(building.Center.x, building.Center.z, building.Size.w, building.Size.d, building.Yaw)
		eachRectPixel(canvas, x0, z0, x1, z1, function(px, py)
			setPixel(canvas, px, py, colors.Building)
		end)
	end

	-- 5) 마을: 둘레 원 + 중심점
	for _, town in plan.Towns do
		local radiusPx = math.max(town.Radius / studsPerPixel, TOWN_RING_MIN_RADIUS_PX)
		eachRingPixel(canvas, town.Center.x, town.Center.z, radiusPx, function(px, py)
			setPixel(canvas, px, py, colors.Town)
		end)
		eachDiscPixel(canvas, town.Center.x, town.Center.z, TOWN_DOT_RADIUS_PX, function(px, py)
			setPixel(canvas, px, py, colors.Town)
		end)
	end

	-- 6) 도로 → 다리
	for _, segment in plan.Roads.Segments do
		strokeSegment(canvas, segment.A, segment.B, segment.Width, colors.Road)
	end
	for _, bridge in plan.Roads.Bridges do
		strokeSegment(canvas, bridge.A, bridge.B, bridge.Width, colors.Bridge)
	end

	-- 7) 기지: 영역(연하게) → 구조물(진하게) → 함선 소환 지점
	local baseColorKey: { [string]: string } = { Ground = "BaseGround", Air = "BaseAir", Naval = "BaseNaval" }
	for _, base in plan.Bases do
		local color = colors[baseColorKey[base.Kind] or "BaseGround"]
		local x0, z0, x1, z1 = footprintRect(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		eachRectPixel(canvas, x0, z0, x1, z1, function(px, py)
			blendPixel(canvas, px, py, color, BASE_FILL_BLEND)
		end)
		for _, structure in base.Structures do
			local sx0, sz0, sx1, sz1 =
				footprintRect(structure.Center.x, structure.Center.z, structure.Size.w, structure.Size.d, structure.Yaw)
			eachRectPixel(canvas, sx0, sz0, sx1, sz1, function(px, py)
				setPixel(canvas, px, py, color)
			end)
		end
		for _, ship in base.ShipSpawns do
			eachDiscPixel(canvas, ship.Center.x, ship.Center.z, SHIP_SPAWN_RADIUS_PX, function(px, py)
				setPixel(canvas, px, py, color)
			end)
		end
	end

	return { Width = dimension, Height = dimension, Pixels = canvas.Pixels }
end

-- 범례 표(문서용): { { Key = "Sea", Color = {r,g,b}, Meaning = "바다" }, ... } 그리는 순서대로
function Preview.legend(cfg: any): { { Key: string, Color: { number }, Meaning: string } }
	local result: { { Key: string, Color: { number }, Meaning: string } } = {}
	for _, entry in LEGEND do
		local color = colorOf(cfg, entry.Key)
		table.insert(result, { Key = entry.Key, Color = { color[1], color[2], color[3] }, Meaning = entry.Meaning })
	end
	return result
end

return Preview
