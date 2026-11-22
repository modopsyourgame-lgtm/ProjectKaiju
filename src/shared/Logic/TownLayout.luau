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
	Region: string, -- "Waterside" | "Island" | "Highland" | "Free" (D-377 지역별 몫)
	Island: boolean, -- 섬 마을(도로로 잇지 않는다)
	Spare: boolean, -- 예비 후보(몫 밖). 앞선 마을이 빠졌을 때만 쓴다(TownLayout.active)
}
export type Town = {
	Id: string,
	Center: Point,
	Yaw: number,
	Radius: number,
	HouseIds: { string },
	StreetId: string, -- "TS:<마을ID>"
	Entry: Point,
	Region: string,
	Island: boolean,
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

-- 점이 지역 원(Config.Map.Regions, 정규화 중심·studs 반지름) 안쪽(반지름 × fraction 이내)인가. 있으면 그 지역 이름.
local function highlandAt(cfg: any, x: number, z: number): string?
	local regions = cfg.Regions
	if type(regions) ~= "table" then
		return nil
	end
	local names: { string } = {}
	for name in regions do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		local region = regions[name]
		local rx, rz = (region.X - 0.5) * cfg.Size, (region.Z - 0.5) * cfg.Size
		-- D-405: TownSites = false 인 지역(너무 높고 가파른 산맥)은 산지·구릉 마을 자리가 아니다
		if
			region.TownSites ~= false
			and math.sqrt((x - rx) * (x - rx) + (z - rz) * (z - rz)) <= region.Radius * cfg.Towns.HighlandFraction
		then
			return name
		end
	end
	return nil
end

-- zones = CityLayout.zones 결과, bases = BaseLayout.build 결과(Footprint 사용). Count 에 못 미치면 가능한 만큼만(스펙이 CountMin 이상을 요구하므로 Config 로 조정).
-- 마을 위치(D-377): Config.Map.Towns.Quotas 의 지역별 몫(해안·강가 / 섬 / 산지·구릉)을 순서대로 먼저 채우고, 나머지는 어디든(포아송 원판, 기존 방식)이다.
--   몫마다 그 지역 안에서 뽑은 후보(섬 = 섬의 경계 상자, 산지·구릉 = 지역 원의 경계 상자, 해안·강가 = 맵 전체)가 기존 조건(맵 가장자리·도시·기지·물·다른 마을 간격)과
--   지역 조건을 모두 만족할 때 채택한다. 후보마다 난수를 같은 개수·같은 순서로 뽑는다(집 수 → 방향 → x → z).
--   Site.Region = 채운 몫의 Kind("Waterside" | "Island" | "Highland") 또는 "Free". 섬 마을은 섬 밖과 길로 이어지지 않으므로(섬은 다리로 잇지 않는다) 도로 노드를 만들지 않는다(MapPlan).
function TownLayout.sites(ctx: any, zones: { any }, bases: { any }): { Site }
	local cfg = ctx.Cfg
	local towns = cfg.Towns
	local Geom = ctx.Kit.MapGeom
	local Streams = ctx.Kit.MapStreams
	local CoastModule = ctx.Kit.Coast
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

	-- 후보 하나를 만든다(난수 4개). bounds 가 있으면 x·z 를 그 상자 안에서 뽑는다.
	local function candidate(bounds: Rect?): (number, number, number, number, number)
		local houseCount = rng:int(towns.HousesMin, towns.HousesMax)
		local yaw = rng:int(0, 1) * 90
		local xRoll, zRoll = rng:float(), rng:float()
		local length = math.ceil(houseCount / 2) * towns.HouseSpacing + 2 * towns.StreetPad
		local across = towns.HouseOffset + towns.HouseSideMax / 2
		local radius = math.ceil(math.sqrt((length / 2) * (length / 2) + across * across) * 100) / 100
		local x0, x1 = -half + towns.EdgeMargin + radius, half - towns.EdgeMargin - radius
		local z0, z1 = x0, x1
		if bounds ~= nil then
			x0, x1 = math.max(x0, bounds.x0), math.min(x1, bounds.x1)
			z0, z1 = math.max(z0, bounds.z0), math.min(z1, bounds.z1)
		end
		if not (x1 > x0 and z1 > z0) then
			return houseCount, yaw, math.huge, math.huge, radius
		end
		return houseCount, yaw, round2(x0 + (x1 - x0) * xRoll), round2(z0 + (z1 - z0) * zRoll), radius
	end

	-- D-405: TownSites = false 인 지역(서쪽 산맥)의 원 안쪽(반지름 × Towns.NoTownFraction)에는 마을을 두지 않는다. NoTownFraction 이 없으면 검사하지 않는다(옛 설정).
	local function inNoTownRegion(cx: number, cz: number): boolean
		local fraction: any = towns.NoTownFraction
		if type(fraction) ~= "number" then
			return false
		end
		for _, region in cfg.Regions or {} do
			if region.TownSites == false then
				local rx, rz = (region.X - 0.5) * cfg.Size, (region.Z - 0.5) * cfg.Size
				local dx, dz = cx - rx, cz - rz
				if math.sqrt(dx * dx + dz * dz) <= region.Radius * fraction then
					return true
				end
			end
		end
		return false
	end

	-- 기존 조건(가장자리·도시·기지·다른 마을). 물 조건은 지역마다 달라서 호출하는 쪽이 본다.
	local function baseOk(cx: number, cz: number, radius: number): boolean
		if inNoTownRegion(cx, cz) then
			return false
		end
		for _, other in sites do
			local dx, dz = other.Center.x - cx, other.Center.z - cz
			if math.sqrt(dx * dx + dz * dz) < towns.MinSpacing then
				return false
			end
		end
		for _, zone in zones do
			if distToRect(zone.Rect, cx, cz) - radius < towns.CityBuffer then
				return false
			end
		end
		for _, rect in baseRects do
			if distToRect(rect, cx, cz) - radius < towns.BaseBuffer then
				return false
			end
		end
		return true
	end

	local function addSite(
		cx: number,
		cz: number,
		yaw: number,
		houseCount: number,
		radius: number,
		region: string,
		spare: boolean
	)
		local length = math.ceil(houseCount / 2) * towns.HouseSpacing + 2 * towns.StreetPad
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
			Region = region,
			Island = region == "Island",
			Spare = spare,
		})
	end

	-- ① 지역별 몫
	local islands = (ctx.Coast :: any).Islands or {}
	local regionNames: { string } = {}
	if type(cfg.Regions) == "table" then
		for name, region in cfg.Regions do
			if region.TownSites ~= false then -- D-405: TownSites = false 인 지역은 산지·구릉 몫의 자리로 쓰지 않는다
				table.insert(regionNames, name)
			end
		end
		table.sort(regionNames)
	end
	local quotaRound = 0
	local quotaSum = 0
	-- 몫 하나의 후보 n 번째(firstN ~ lastN)를 만든다. 자리를 못 찾으면 건너뛴다(모자란 만큼은 스펙의 마을 지역 몫 검사가 알려 준다).
	local function addQuotaCandidates(quota: any, firstN: number, lastN: number)
		for n = firstN, lastN do
			ctx.Step()
			quotaRound += 1
			local placed = false
			for _ = 1, towns.QuotaTries do
				local bounds: Rect? = nil
				if quota.Kind == "Island" and #islands > 0 then
					local island = islands[(quotaRound - 1) % #islands + 1]
					bounds = { x0 = island.MinX, z0 = island.MinZ, x1 = island.MaxX, z1 = island.MaxZ }
				elseif quota.Kind == "Highland" and #regionNames > 0 then
					local region = cfg.Regions[regionNames[(quotaRound - 1) % #regionNames + 1]]
					local rx, rz = (region.X - 0.5) * cfg.Size, (region.Z - 0.5) * cfg.Size
					local reach = region.Radius * towns.HighlandFraction
					bounds = { x0 = rx - reach, z0 = rz - reach, x1 = rx + reach, z1 = rz + reach }
				end
				local houseCount, yaw, cx, cz, radius = candidate(bounds)
				if cx ~= math.huge and baseOk(cx, cz, radius) then
					local ok = false
					if quota.Kind == "Island" then
						ok = CoastModule.islandAt(ctx.Coast, cx, cz) ~= nil
							and squareOnLand(water, cx, cz, radius + towns.IslandWaterBuffer + water.CellSize)
					elseif quota.Kind == "Highland" then
						ok = highlandAt(cfg, cx, cz) ~= nil
							and squareOnLand(water, cx, cz, radius + towns.WaterBuffer + water.CellSize)
					elseif quota.Kind == "Waterside" then
						local near = radius + towns.WaterBuffer + water.CellSize
						ok = squareOnLand(water, cx, cz, near)
							and not squareOnLand(water, cx, cz, radius + quota.Band + water.CellSize)
							and CoastModule.islandAt(ctx.Coast, cx, cz) == nil
					end
					if ok then
						addSite(cx, cz, yaw, houseCount, radius, quota.Kind, n > quota.Count)
						placed = true
						break
					end
				end
			end
			if not placed then
				-- 몫을 못 채워도 계속한다: 모자란 만큼은 스펙(마을 지역 몫 검사)이 알려 준다
				ctx.Step()
			end
		end
	end
	for _, quota in towns.Quotas or {} do
		quotaSum += quota.Count
		-- 몫 + 예비(QuotaSpare): 집이 막혀 빠지는 마을을 같은 지역 예비로 채운다(TownLayout.active)
		addQuotaCandidates(quota, 1, quota.Count + towns.QuotaSpare)
	end

	-- ② 나머지: 어디든(기존 포아송 방식). 몫을 뺀 마을 수 + 예비(SpareCandidates)
	local freeNeeded = math.max(0, towns.Count - quotaSum)
	local freeTarget = freeNeeded + towns.SpareCandidates
	local freeCount = 0
	local attempts = freeTarget * towns.PoissonTries
	for _ = 1, attempts do
		if freeCount >= freeTarget then
			break
		end
		ctx.Step()
		local houseCount, yaw, cx, cz, radius = candidate(nil)
		if cx ~= math.huge and baseOk(cx, cz, radius) then
			if
				squareOnLand(water, cx, cz, radius + towns.WaterBuffer + water.CellSize)
				and CoastModule.islandAt(ctx.Coast, cx, cz) == nil
			then
				addSite(cx, cz, yaw, houseCount, radius, "Free", freeCount >= freeNeeded)
				freeCount += 1
			end
		end
	end
	-- ③ 몫 추가 예비(QuotaExtra, D-405): 앞의 후보가 비탈 때문에 빠져도(MapPlan 의 HouseTolerance 검사) 지역 몫이 채워지게, 지역마다 후보를 뒤에 더 덧붙인다.
	-- 뒤에 덧붙이는 후보라 앞의 마을 자리·난수는 그대로다(옛 설정은 QuotaExtra 가 없어 0개).
	local extra: number = towns.QuotaExtra or 0
	if extra > 0 then
		for _, quota in towns.Quotas or {} do
			addQuotaCandidates(quota, quota.Count + towns.QuotaSpare + 1, quota.Count + towns.QuotaSpare + extra)
		end
	end
	return sites
end

-- 실제로 쓸 마을 자리(Count 곳): 지역 몫마다 그 지역 후보를 앞에서부터(빠진 것 failed 를 건너뛰고) 몫만큼, 나머지는 Free 후보를 앞에서부터 채운다.
-- 예비 후보는 같은 지역 후보 목록의 뒤쪽이라 앞이 빠질 때만 쓰인다. failed = { [사이트 Id]: true }.
function TownLayout.active(cfg: any, candidates: { Site }, failed: { [string]: boolean }): { Site }
	local towns = cfg.Towns
	local result: { Site } = {}
	local used = 0
	for _, quota in towns.Quotas or {} do
		local taken = 0
		for _, site in candidates do
			if taken >= quota.Count then
				break
			end
			if site.Region == quota.Kind and not failed[site.Id] then
				table.insert(result, site)
				taken += 1
			end
		end
		used += quota.Count
	end
	local freeTaken = 0
	for _, site in candidates do
		if freeTaken >= math.max(0, towns.Count - used) then
			break
		end
		if site.Region == "Free" and not failed[site.Id] then
			table.insert(result, site)
			freeTaken += 1
		end
	end
	table.sort(result, function(a: Site, b: Site): boolean
		return a.Id < b.Id
	end)
	return result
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
				Region = site.Region,
				Island = site.Island,
			})
		end
	end
	return { Towns = resultTowns, Buildings = houses, Streets = streets }
end

return TownLayout
