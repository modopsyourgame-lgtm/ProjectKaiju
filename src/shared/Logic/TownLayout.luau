--!strict
-- [순수] 마을(3a단계 layout). 계약: docs/stages/stage-3a.md §3.4, 결정 D-059.
--
-- 마을 = 숲 영역에 포아송 원판 방식으로 15곳 안팎(Config.Map.Towns.Count, 허용 CountMin~CountMax). 집 5~15채(Kind = "House").
-- 2단계로 만든다: ① sites = 위치·방향·집 수·거리 길이만 정한다(도로망보다 먼저 — 도로 노드가 필요) ② build = 도로망이 정해진 뒤 집을 놓는다(도로를 비켜서).
-- 마을 모양: 거리(TownStreet) 한 줄(축 정렬: Yaw 0 = 동서, 90 = 남북)을 중심에 두고 양옆에 두 줄로 집이 선다(간격 HouseSpacing, 거리 중심선에서 HouseOffset).
-- 후보 중심의 조건(전부 Config): 맵 가장자리 EdgeMargin, 도시 구역·기지·물과 각 Buffer 이상(마을 반경 포함), 다른 마을과 MinSpacing 이상.
-- 스트림: MapStreams.Names.TownSites(위치 후보), TownHouses + 마을 ID(집 크기·층수). 마을 ID = "T01"…(Poisson 채택 순서), 집 Id = "<마을ID>-H<2자리>".
--
-- 구현 메모(순수 모듈은 require 금지: 기하는 ctx.Kit.MapGeom, 난수는 ctx.Kit.MapStreams 로 주입받는다):
--   · 후보마다 난수를 같은 개수·같은 순서로 뽑는다(집 수 → 방향 → x → z). 거부되어도 다음 후보는 같은 자리에서 이어진다(결정성).
--   · 물 거리 판정은 물 격자 셀 단위: 반경 + WaterBuffer + 셀 한 칸 둘레의 정사각 영역이 전부 육지여야 한다(셀 중심 표본 오차를 한 칸으로 덮는다).
--   · 시도 총수 = Count × PoissonTries(자리가 없으면 Count 보다 적게 놓인다).

local TownLayout = {}

export type Point = { x: number, z: number }
export type Site = {
	Id: string,
	Center: Point, -- 거리 중점
	Yaw: number, -- 0 | 90
	HouseCount: number, -- HousesMin ~ HousesMax
	Length: number, -- 거리 길이 = ceil(HouseCount / 2) * HouseSpacing + 2 * StreetPad
	Radius: number, -- 마을을 덮는 원 반경(집·거리 전체)
	Entry: Point, -- 도로 노드가 되는 거리 한쪽 끝(맵 중심에 가까운 쪽, 동률이면 x 가 작은 쪽)
}
export type Town = {
	Id: string,
	Center: Point,
	Yaw: number,
	Radius: number,
	HouseIds: { string },
	StreetId: string, -- "TS:<마을ID>"
	Entry: Point,
}

local LAND = 0 -- Data/MapKinds.WaterClass.Land 와 같은 값

type Rect = { x0: number, z0: number, x1: number, z1: number }

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

-- 정사각 영역(중심 ± half)이 걸치는 물 격자 셀이 전부 육지인가
local function squareOnLand(water: any, cx: number, cz: number, half: number): boolean
	local cell = water.CellSize
	local c0 = math.floor((cx - half - water.OriginX) / cell)
	local c1 = math.floor((cx + half - water.OriginX) / cell)
	local r0 = math.floor((cz - half - water.OriginZ) / cell)
	local r1 = math.floor((cz + half - water.OriginZ) / cell)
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
	return true
end

local function rectOnLand(water: any, rect: Rect, pad: number): boolean
	return squareOnLand(
		water,
		(rect.x0 + rect.x1) / 2,
		(rect.z0 + rect.z1) / 2,
		math.max(rect.x1 - rect.x0, rect.z1 - rect.z0) / 2 + pad
	)
end

-- 점에서 사각형까지 거리(안이면 0)
local function distToRect(rect: Rect, x: number, z: number): number
	local dx = math.max(rect.x0 - x, 0, x - rect.x1)
	local dz = math.max(rect.z0 - z, 0, z - rect.z1)
	return math.sqrt(dx * dx + dz * dz)
end

-- zones = CityLayout.zones 결과, bases = BaseLayout.build 결과(Footprint 사용). Count 에 못 미치면 가능한 만큼만(스펙이 CountMin 이상을 요구하므로 Config 로 조정).
function TownLayout.sites(ctx: any, zones: { any }, bases: { any }): { Site }
	local cfg = ctx.Cfg
	local towns = cfg.Towns
	local Geom = ctx.Kit.MapGeom
	local Streams = ctx.Kit.MapStreams
	local water = ctx.Water
	local rng = Streams.get(ctx.Streams, Streams.Names.TownSites)
	local half = cfg.Size / 2

	local baseRects: { Rect } = {}
	for _, base in bases do
		table.insert(
			baseRects,
			Geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		)
	end

	local sites: { Site } = {}
	local attempts = towns.Count * towns.PoissonTries
	for _ = 1, attempts do
		if #sites >= towns.Count then
			break
		end
		ctx.Step()
		local houseCount = rng:int(towns.HousesMin, towns.HousesMax)
		local yaw = rng:int(0, 1) * 90
		local xRoll, zRoll = rng:float(), rng:float()

		local length = math.ceil(houseCount / 2) * towns.HouseSpacing + 2 * towns.StreetPad
		local across = towns.HouseOffset + towns.HouseSideMax / 2
		local radius = math.ceil(math.sqrt((length / 2) * (length / 2) + across * across) * 100) / 100
		local lo = -half + towns.EdgeMargin + radius
		local hi = half - towns.EdgeMargin - radius
		if hi > lo then
			local cx = round2(lo + (hi - lo) * xRoll)
			local cz = round2(lo + (hi - lo) * zRoll)

			local ok = true
			for _, other in sites do
				local dx, dz = other.Center.x - cx, other.Center.z - cz
				if math.sqrt(dx * dx + dz * dz) < towns.MinSpacing then
					ok = false
					break
				end
			end
			if ok then
				for _, zone in zones do
					if distToRect(zone.Rect, cx, cz) - radius < towns.CityBuffer then
						ok = false
						break
					end
				end
			end
			if ok then
				for _, rect in baseRects do
					if distToRect(rect, cx, cz) - radius < towns.BaseBuffer then
						ok = false
						break
					end
				end
			end
			if ok and not squareOnLand(water, cx, cz, radius + towns.WaterBuffer + water.CellSize) then
				ok = false
			end

			if ok then
				local a: Point = { x = cx - length / 2, z = cz }
				local b: Point = { x = cx + length / 2, z = cz }
				if yaw == 90 then
					a = { x = cx, z = cz - length / 2 }
					b = { x = cx, z = cz + length / 2 }
				end
				a = { x = round2(a.x), z = round2(a.z) }
				b = { x = round2(b.x), z = round2(b.z) }
				local distA = math.sqrt(a.x * a.x + a.z * a.z)
				local distB = math.sqrt(b.x * b.x + b.z * b.z)
				local entry = b
				if distA < distB or (distA == distB and (a.x < b.x or (a.x == b.x and a.z <= b.z))) then
					entry = a
				end
				table.insert(sites, {
					Id = string.format("T%02d", #sites + 1),
					Center = { x = cx, z = cz },
					Yaw = yaw,
					HouseCount = houseCount,
					Length = length,
					Radius = radius,
					Entry = entry,
				})
			end
		end
	end
	return sites
end

-- roads = { Segments, Bridges }(간선도로, 집이 비켜야 할 것). 집이 물·도로·다른 건물에 걸리면 그 집만 건너뛴다(집 수 < HousesMin 이 되면 그 마을은 계획에서 뺀다).
function TownLayout.build(
	ctx: any,
	sites: { Site },
	roads: { Segments: { any }, Bridges: { any } }
): { Towns: { Town }, Buildings: { any }, Streets: { any } }
	local cfg = ctx.Cfg
	local towns = cfg.Towns
	local Geom = ctx.Kit.MapGeom
	local Streams = ctx.Kit.MapStreams
	local water = ctx.Water
	local pieceWidth = cfg.Budget.PieceWidth

	-- 도로 색인(AABB). 집 사각형을 도로 반폭만큼 키워서 닿는지 본다.
	local roadItems: { { A: Point, B: Point, Width: number } } = {}
	for _, seg in roads.Segments do
		table.insert(roadItems, seg)
	end
	for _, bridge in roads.Bridges do
		table.insert(roadItems, bridge)
	end
	local roadIndex = Geom.newIndex(math.max(towns.MinSpacing, 1))
	local maxHalf = 0
	for i, item in roadItems do
		maxHalf = math.max(maxHalf, item.Width / 2)
		Geom.indexInsert(roadIndex, i, {
			x0 = math.min(item.A.x, item.B.x),
			z0 = math.min(item.A.z, item.B.z),
			x1 = math.max(item.A.x, item.B.x),
			z1 = math.max(item.A.z, item.B.z),
		})
	end
	local function touchesRoad(rect: Rect): boolean
		for _, id in Geom.indexQuery(roadIndex, rect, maxHalf) do
			local item = roadItems[id]
			if Geom.segmentTouchesRect(item.A.x, item.A.z, item.B.x, item.B.z, rect, item.Width / 2) then
				return true
			end
		end
		return false
	end

	local resultTowns: { Town } = {}
	local houses: { any } = {}
	local streets: { any } = {}
	for _, site in sites do
		ctx.Step()
		local rng = Streams.get(ctx.Streams, Streams.key(Streams.Names.TownHouses, site.Id))
		local cx, cz = site.Center.x, site.Center.z
		local ownRects: { Rect } = {}
		local placed: { any } = {}
		for i = 0, site.HouseCount - 1 do
			-- 집마다 난수 3개(가로·세로·층수). 건너뛰어도 뒤 집이 변하지 않게 먼저 뽑는다.
			local wRoll, dRoll, floorRoll = rng:float(), rng:float(), rng:float()
			local side = i % 2
			local slot = math.floor(i / 2)
			local along = -site.Length / 2 + towns.StreetPad + (slot + 0.5) * towns.HouseSpacing
			local across = towns.HouseOffset
			if side == 0 then
				across = -across
			end
			local hx, hz = cx + along, cz + across
			if site.Yaw == 90 then
				hx, hz = cx + across, cz + along
			end
			hx, hz = round2(hx), round2(hz)
			local yaw = (site.Yaw + side * 180) % 360
			local w = math.min(
				round2(towns.HouseSideMin + (towns.HouseSideMax - towns.HouseSideMin) * wRoll),
				towns.HouseSideMax
			)
			local d = math.min(
				round2(towns.HouseSideMin + (towns.HouseSideMax - towns.HouseSideMin) * dRoll),
				towns.HouseSideMax
			)
			local floors = towns.HouseFloorsMin
				+ math.floor(floorRoll * (towns.HouseFloorsMax - towns.HouseFloorsMin + 1))
			floors = math.min(floors, towns.HouseFloorsMax)

			local rect = Geom.rectFromCenter(hx, hz, w, d, yaw)
			local blocked = not rectOnLand(water, rect, water.CellSize) or touchesRoad(rect)
			if not blocked then
				for _, other in ownRects do
					if Geom.rectsOverlap(rect, other) then
						blocked = true
						break
					end
				end
			end
			if not blocked then
				table.insert(ownRects, rect)
				table.insert(placed, { x = hx, z = hz, Yaw = yaw, w = w, d = d, Floors = floors })
			end
		end

		if #placed >= towns.HousesMin then
			local ids: { string } = {}
			for n, house in placed do
				local id = string.format("%s-H%02d", site.Id, n)
				table.insert(ids, id)
				table.insert(houses, {
					Id = id,
					Kind = "House",
					Center = { x = house.x, z = house.z },
					Yaw = house.Yaw,
					Size = { w = house.w, d = house.d },
					Floors = house.Floors,
					FloorHeight = towns.HouseFloorHeight,
					Height = house.Floors * towns.HouseFloorHeight,
					Zone = site.Id,
					EstParts = house.Floors * (math.ceil(2 * (house.w + house.d) / pieceWidth) + 1),
				})
			end
			local a: Point = { x = round2(cx - site.Length / 2), z = cz }
			local b: Point = { x = round2(cx + site.Length / 2), z = cz }
			if site.Yaw == 90 then
				a = { x = cx, z = round2(cz - site.Length / 2) }
				b = { x = cx, z = round2(cz + site.Length / 2) }
			end
			local streetId = "TS:" .. site.Id
			table.insert(streets, { Id = streetId, Kind = "TownStreet", A = a, B = b, Width = towns.StreetWidth })
			table.insert(resultTowns, {
				Id = site.Id,
				Center = { x = cx, z = cz },
				Yaw = site.Yaw,
				Radius = site.Radius,
				HouseIds = ids,
				StreetId = streetId,
				Entry = site.Entry,
			})
		end
	end
	return { Towns = resultTowns, Buildings = houses, Streets = streets }
end

return TownLayout
