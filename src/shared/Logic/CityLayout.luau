--!strict
-- [순수] 도시 구역·격자 거리·건물 부지(3a단계 layout). 계약: docs/stages/stage-3a.md §3.4, 결정 D-058.
--
-- 도시 = Config.Map.Cities.Zones 의 사각형 4개(사양 좌표 그대로). 각 구역 안에 격자 거리(블록 = Cities.BlockSize)를 놓고, 블록 안에 부지(Lot)를 나눠
-- 직육면체 건물(CityLow/CityMid/CityHigh)을 짓는다. 크기·층수·종류는 Config 범위에서 이름 붙은 스트림(MapStreams.Names.CityLots + 구역 ID)으로 뽑는다.
-- 지켜야 할 것(스펙이 검사): ① 물(바다·강) 위 건물 없음(부지 전체가 Land 셀) ② 간선도로·다리와 RoadClearance 이상, 앞쪽 구역의 도시 거리와 LotMargin 이상 떨어짐(앞쪽 구역 가장자리 거리는 폭 절반이 사각형 밖으로 번진다)
--   ③ 건물끼리 겹치지 않음(구역이 겹치는 곳은 Zones 앞쪽 구역이 차지) ④ Yaw 는 90 의 배수 ⑤ 개수 <= Budget.MaxBuildings(넘으면 결정적으로 솎는다) ⑥ pairs 순회 순서에 결과가 의존하지 않는다.
-- 건물 Id = "<ZoneId>-<4자리 일련번호>"(구역 안 순서: 행 → 열 → 부지). 거리 선분 Id = "CS:<ZoneId>-<4자리>".
-- 모든 좌표 round2. 무거운 반복에서 ctx.Step() 을 호출한다(3b 시간 분할).
--
-- 구현 메모(순수 모듈은 require 금지):
--   · 거리 격자선 = 구역 북서 모서리에서 BlockSize 간격(x0 + i·B, z0 + j·B). 선 위를 물 격자 셀 크기 이하 간격으로 훑어서
--     "육지이고(도로 반폭 둘레도 육지) 이 구역이 차지한 점"의 연속 구간만 거리 선분으로 남긴다(물·다른 구역에서 끊긴다).
--   · 허브 = 가로·세로 거리 선분이 모두 지나는 격자 교차점 중 구역 중심에 가까운 것.
--   · 부지 판정에 쓰는 기하(겹침·선분-사각형)는 ctx.Kit.MapGeom 을 쓴다(layout·roads·스펙이 같은 함수라 판정이 어긋나지 않는다).
--   · 건물 종류 순서는 Data/MapKinds.UrbanKindOrder 와 같다(스펙이 일치를 검사).

local CityLayout = {}

export type Point = { x: number, z: number }
export type Rect = { x0: number, z0: number, x1: number, z1: number }
export type Zone = { Id: string, City: string, Rect: Rect } -- Rect = 월드 사각형(정규화 사양 좌표 × Size)
export type Hub = { ZoneId: string, x: number, z: number }
export type Building = {
	Id: string,
	Kind: string, -- "CityLow" | "CityMid" | "CityHigh" | "House"
	Center: Point,
	Yaw: number, -- 도, 90 의 배수
	Size: { w: number, d: number }, -- 회전 전 로컬 가로(w, 로컬 X)·세로(d, 로컬 Z). Yaw 가 90/270 이면 월드에서는 w/d 가 바뀐다
	Floors: number,
	FloorHeight: number,
	Height: number, -- Floors * FloorHeight
	Zone: string, -- 도시 구역 ID 또는 마을 ID
	EstParts: number, -- 예상 파트 수 = Floors * (ceil(2 * (w + d) / Budget.PieceWidth) + 1)
}
export type Segment = { Id: string, Kind: string, A: Point, B: Point, Width: number } -- Kind: "CityStreet"

local LAND = 0 -- Data/MapKinds.WaterClass.Land 와 같은 값
local KIND_ORDER = { "CityLow", "CityMid", "CityHigh" } -- Data/MapKinds.UrbanKindOrder 와 같다
local EPS = 1e-6

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

local function toWorld(size: number, n: number): number
	return round2((n - 0.5) * size)
end

-- 물 격자의 셀 분류(격자 밖은 육지 — NavMask.classAt 과 같은 규칙)
local function classAt(water: any, x: number, z: number): number
	local col = math.floor((x - water.OriginX) / water.CellSize)
	local row = math.floor((z - water.OriginZ) / water.CellSize)
	if not (col >= 0 and col < water.Cols and row >= 0 and row < water.Rows) then
		return LAND
	end
	return string.byte(water.Class, row * water.Cols + col + 1) or LAND
end

-- 사각형(pad 만큼 키움)이 걸치는 셀이 전부 육지인가
local function rectOnLand(water: any, rect: Rect, pad: number): boolean
	local cell = water.CellSize
	local c0 = math.floor((rect.x0 - pad - water.OriginX) / cell)
	local c1 = math.floor((rect.x1 + pad - water.OriginX) / cell)
	local r0 = math.floor((rect.z0 - pad - water.OriginZ) / cell)
	local r1 = math.floor((rect.z1 + pad - water.OriginZ) / cell)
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

local function inRect(rect: Rect, x: number, z: number): boolean
	return x >= rect.x0 and x <= rect.x1 and z >= rect.z0 and z <= rect.z1
end

-- 구역 목록(Config 순서)
function CityLayout.zones(cfg: any): { Zone }
	local zones: { Zone } = {}
	local size = cfg.Size
	for _, z in cfg.Cities.Zones do
		table.insert(zones, {
			Id = z.Id,
			City = z.City,
			Rect = {
				x0 = toWorld(size, z.X0),
				z0 = toWorld(size, z.Z0),
				x1 = toWorld(size, z.X1),
				z1 = toWorld(size, z.Z1),
			},
		})
	end
	return zones
end

-- k 번째 구역이 차지하는 점인가: 자기 사각형 안이고 앞쪽 구역 사각형 밖
local function owns(zones: { Zone }, k: number, x: number, z: number): boolean
	if not inRect(zones[k].Rect, x, z) then
		return false
	end
	for i = 1, k - 1 do
		if inRect(zones[i].Rect, x, z) then
			return false
		end
	end
	return true
end

type RawStreet = { A: Point, B: Point, Vertical: boolean }

-- k 번째 구역의 거리 선분(격자선을 훑어 만든 연속 구간). 반환은 격자선 순서: 세로선(x 증가) → 가로선(z 증가), 선마다 위치 순서.
local function zoneStreets(cfg: any, water: any, zones: { Zone }, k: number): { RawStreet }
	local rect = zones[k].Rect
	local block = cfg.Cities.BlockSize
	local halfRoad = cfg.Cities.RoadWidth / 2
	local sub = math.max(1, math.ceil(block / water.CellSize))
	local step = block / sub
	local result: { RawStreet } = {}

	local function sweep(vertical: boolean)
		local lineLo, lineHi = rect.x0, rect.x1 -- 격자선이 놓이는 축의 범위
		local runLo, runHi = rect.z0, rect.z1 -- 선을 따라 훑는 축의 범위
		if not vertical then
			lineLo, lineHi, runLo, runHi = rect.z0, rect.z1, rect.x0, rect.x1
		end
		local i = 0
		while lineLo + i * block <= lineHi + EPS do
			local fixed = lineLo + i * block
			local runStart: number? = nil
			local runEnd = 0
			local count = math.floor((runHi - runLo) / step + EPS)
			for s = 0, count + 1 do
				local t = runLo + s * step
				local ok = false
				if s <= count then
					local px, pz = fixed, t
					if not vertical then
						px, pz = t, fixed
					end
					ok = owns(zones, k, px, pz)
						and classAt(water, px, pz) == LAND
						and classAt(water, px + halfRoad, pz) == LAND
						and classAt(water, px - halfRoad, pz) == LAND
						and classAt(water, px, pz + halfRoad) == LAND
						and classAt(water, px, pz - halfRoad) == LAND
				end
				if ok then
					if runStart == nil then
						runStart = t
					end
					runEnd = t
				elseif runStart ~= nil then
					if runEnd > runStart then
						local a: Point = { x = round2(fixed), z = round2(runStart) }
						local b: Point = { x = round2(fixed), z = round2(runEnd) }
						if not vertical then
							a = { x = round2(runStart), z = round2(fixed) }
							b = { x = round2(runEnd), z = round2(fixed) }
						end
						table.insert(result, { A = a, B = b, Vertical = vertical })
					end
					runStart = nil
				end
			end
			i += 1
		end
	end

	sweep(true)
	sweep(false)
	return result
end

-- 구역마다 허브 하나: 구역 중심에서 HubSearchRadius 안의 "격자 교차점 중 Land 셀"을 중심에서 가까운 순(동률은 x, z 작은 쪽)으로 고른다.
-- 찾지 못하면 오류(설정 버그). 허브 위치는 그 구역의 격자 교차점이다(거리 위).
function CityLayout.hubs(cfg: any, water: any, zones: { Zone }): { Hub }
	local hubs: { Hub } = {}
	local block = cfg.Cities.BlockSize
	local radius = cfg.Cities.HubSearchRadius
	for k, zone in zones do
		local rect = zone.Rect
		local cx, cz = (rect.x0 + rect.x1) / 2, (rect.z0 + rect.z1) / 2
		local streets = zoneStreets(cfg, water, zones, k)
		local best: Point? = nil
		local bestDist = math.huge
		local i = 0
		while rect.x0 + i * block <= rect.x1 + EPS do
			local gx = round2(rect.x0 + i * block)
			local j = 0
			while rect.z0 + j * block <= rect.z1 + EPS do
				local gz = round2(rect.z0 + j * block)
				local dist = math.sqrt((gx - cx) * (gx - cx) + (gz - cz) * (gz - cz))
				if dist <= radius then
					local onVertical, onHorizontal = false, false
					for _, street in streets do
						if street.Vertical then
							if
								math.abs(street.A.x - gx) < EPS
								and street.A.z <= gz + EPS
								and gz <= street.B.z + EPS
							then
								onVertical = true
							end
						elseif
							math.abs(street.A.z - gz) < EPS
							and street.A.x <= gx + EPS
							and gx <= street.B.x + EPS
						then
							onHorizontal = true
						end
					end
					if onVertical and onHorizontal then
						local better = dist < bestDist - EPS
						if not better and best ~= nil and math.abs(dist - bestDist) <= EPS then
							better = gx < best.x or (gx == best.x and gz < best.z)
						end
						if better then
							best = { x = gx, z = gz }
							bestDist = dist
						end
					end
				end
				j += 1
			end
			i += 1
		end
		if best == nil then
			error(
				"CityLayout.hubs: 구역 "
					.. zone.Id
					.. " 에서 HubSearchRadius(Config.Map.Cities.HubSearchRadius) 안에 육지 격자 교차점이 없다"
			)
		end
		table.insert(hubs, { ZoneId = zone.Id, x = best.x, z = best.z })
	end
	return hubs
end

-- 가중치 표에서 하나 뽑는다(순서 고정). 합이 0 이면 오류.
local function pickKind(weights: { number }, roll: number): number
	local total = 0
	for _, w in weights do
		total += w
	end
	if not (total > 0) then
		error("CityLayout: Config.Map.Cities.Kinds 의 가중치 합이 0 이다")
	end
	local target = roll * total
	local acc = 0
	for i, w in weights do
		acc += w
		if target < acc then
			return i
		end
	end
	return #weights
end

type Candidate = { Zone: number, Kind: string, Center: Point, Yaw: number, W: number, D: number, Floors: number }

local function estParts(pieceWidth: number, floors: number, w: number, d: number): number
	return floors * (math.ceil(2 * (w + d) / pieceWidth) + 1)
end

-- 개수·예상 파트 수 상한에 맞게 앞에서부터 균등하게 솎는다(결정적). 집(마을) 몫은 따로 남겨 둔다.
local function thin(list: { Candidate }, maxCount: number, maxParts: number, pieceWidth: number): { Candidate }
	local current = list
	if #current > maxCount then
		local kept: { Candidate } = {}
		local fraction = maxCount / #current
		local acc = 0
		for _, item in current do
			acc += fraction
			if acc >= 1 - EPS then
				acc -= 1
				table.insert(kept, item)
			end
		end
		current = kept
	end
	local total = 0
	for _, item in current do
		total += estParts(pieceWidth, item.Floors, item.W, item.D)
	end
	if total > maxParts then
		local kept: { Candidate } = {}
		local cumulative, used = 0, 0
		for _, item in current do
			local parts = estParts(pieceWidth, item.Floors, item.W, item.D)
			cumulative += parts
			if used + parts <= maxParts * cumulative / total then
				used += parts
				table.insert(kept, item)
			end
		end
		current = kept
	end
	return current
end

-- ctx = MapPlan 의 BuildContext(stage-3a §3.10). roads = { Segments: { Segment }, Bridges: { Bridge } } (간선도로 결과, 건물이 비켜야 할 것).
function CityLayout.build(
	ctx: any,
	zones: { Zone },
	roads: { Segments: { any }, Bridges: { any } }
): { Streets: { Segment }, Buildings: { Building } }
	local cfg = ctx.Cfg
	local Geom = ctx.Kit.MapGeom
	local Streams = ctx.Kit.MapStreams
	local water = ctx.Water
	local cities = cfg.Cities
	local block = cities.BlockSize
	local halfRoad = cities.RoadWidth / 2
	local margin = cities.LotMargin
	local clearance = cities.RoadClearance
	local heightAt: ((number, number) -> number)? = ctx.HeightAt
	local buildTolerance: number = if cfg.Heights ~= nil then cfg.Heights.BuildTolerance else math.huge
	local pieceWidth = cfg.Budget.PieceWidth

	-- 도로 색인(각 선분의 AABB): 간선도로·다리(RoadClearance 만큼 비킨다) + 앞쪽 구역이 만든 도시 거리(LotMargin 만큼 비킨다).
	-- 앞쪽 구역의 가장자리 거리는 구역 사각형 경계선 위에 놓여 폭 절반이 사각형 밖으로 번지므로, 뒤쪽 구역 건물이 사각형만 비켜서는 거리를 피하지 못한다.
	-- 질의는 건물 사각형을 (도달 거리 최대)만큼 키워서 하고 선분별로 정확히 다시 본다.
	local roadItems: { { A: Point, B: Point, Reach: number } } = {}
	local roadIndex = Geom.newIndex(block)
	local maxReach = 0
	local function addRoad(item: { A: Point, B: Point, Width: number }, gap: number)
		local reach = item.Width / 2 + gap -- 건물 사각형이 이 안으로 들어오면 도로에 걸친 것
		table.insert(roadItems, { A = item.A, B = item.B, Reach = reach })
		maxReach = math.max(maxReach, reach)
		Geom.indexInsert(roadIndex, #roadItems, {
			x0 = math.min(item.A.x, item.B.x),
			z0 = math.min(item.A.z, item.B.z),
			x1 = math.max(item.A.x, item.B.x),
			z1 = math.max(item.A.z, item.B.z),
		})
	end
	for _, seg in roads.Segments do
		addRoad(seg, clearance)
	end
	for _, bridge in roads.Bridges do
		addRoad(bridge, clearance)
	end

	local function touchesRoad(rect: Rect): boolean
		for _, id in Geom.indexQuery(roadIndex, rect, maxReach) do
			local item = roadItems[id]
			if Geom.segmentTouchesRect(item.A.x, item.A.z, item.B.x, item.B.z, rect, item.Reach) then
				return true
			end
		end
		return false
	end

	-- 종류별 가중치(KIND_ORDER 순서)
	local coreWeights, midWeights, edgeWeights = {}, {}, {}
	for _, kind in KIND_ORDER do
		local kc = cities.Kinds[kind]
		table.insert(coreWeights, kc.CoreWeight)
		table.insert(midWeights, kc.MidWeight)
		table.insert(edgeWeights, kc.EdgeWeight)
	end

	local streets: { Segment } = {}
	local candidates: { Candidate } = {}
	for k, zone in zones do
		local rect = zone.Rect
		local rng = Streams.get(ctx.Streams, Streams.key(Streams.Names.CityLots, zone.Id))
		local zcx, zcz = (rect.x0 + rect.x1) / 2, (rect.z0 + rect.z1) / 2
		local halfW, halfD = (rect.x1 - rect.x0) / 2, (rect.z1 - rect.z0) / 2

		local zoneStreetList: { Segment } = {}
		for index, street in zoneStreets(cfg, water, zones, k) do
			local segment: Segment = {
				Id = string.format("CS:%s-%04d", zone.Id, index),
				Kind = "CityStreet",
				A = street.A,
				B = street.B,
				Width = cities.RoadWidth,
			}
			table.insert(streets, segment)
			table.insert(zoneStreetList, segment)
		end

		local i = 0
		while rect.x0 + i * block < rect.x1 - EPS do
			local bx0 = rect.x0 + i * block
			local bx1 = math.min(bx0 + block, rect.x1)
			local j = 0
			while rect.z0 + j * block < rect.z1 - EPS do
				ctx.Step()
				local bz0 = rect.z0 + j * block
				local bz1 = math.min(bz0 + block, rect.z1)
				-- 블록 안쪽(도로 가장자리) 영역을 축마다 n 개 부지로 나눈다
				local innerX0, innerX1 = bx0 + halfRoad, bx1 - halfRoad
				local innerZ0, innerZ1 = bz0 + halfRoad, bz1 - halfRoad
				local nx = rng:int(cities.LotsPerAxisMin, cities.LotsPerAxisMax)
				local nz = rng:int(cities.LotsPerAxisMin, cities.LotsPerAxisMax)
				local lotW, lotD = (innerX1 - innerX0) / nx, (innerZ1 - innerZ0) / nz
				local usableX, usableZ = lotW - 2 * margin, lotD - 2 * margin
				for row = 0, nz - 1 do
					for col = 0, nx - 1 do
						-- 부지마다 난수를 같은 개수만 뽑는다(건너뛰어도 뒤 부지가 변하지 않게)
						local fillRoll = rng:float()
						local kindRoll = rng:float()
						local floorRoll = rng:float()
						local sideXRoll = rng:float()
						local sideZRoll = rng:float()
						local jitterXRoll = rng:float()
						local jitterZRoll = rng:float()
						local yaw = rng:int(0, 3) * 90
						if fillRoll < cities.LotFillChance and usableX > 0 and usableZ > 0 then
							local cx = innerX0 + (col + 0.5) * lotW
							local cz = innerZ0 + (row + 0.5) * lotD
							local ring = math.max(math.abs(cx - zcx) / halfW, math.abs(cz - zcz) / halfD)
							local weights = edgeWeights
							if ring < cities.CoreRing then
								weights = coreWeights
							elseif ring < cities.MidRing then
								weights = midWeights
							end
							local kind = KIND_ORDER[pickKind(weights, kindRoll)]
							local kc = cities.Kinds[kind]
							local floors = kc.FloorsMin + math.floor(floorRoll * (kc.FloorsMax - kc.FloorsMin + 1))
							floors = math.min(floors, kc.FloorsMax)
							local worldW = math.min(kc.SideMin + (kc.SideMax - kc.SideMin) * sideXRoll, usableX)
							local worldD = math.min(kc.SideMin + (kc.SideMax - kc.SideMin) * sideZRoll, usableZ)
							worldW, worldD = round2(worldW - 0.005), round2(worldD - 0.005) -- 반올림으로 부지 밖으로 나가지 않게
							local w, d = worldW, worldD
							if yaw == 90 or yaw == 270 then
								w, d = worldD, worldW
							end
							local slackX, slackZ = usableX - worldW, usableZ - worldD
							local px = round2(cx + (jitterXRoll - 0.5) * slackX * 0.98)
							local pz = round2(cz + (jitterZRoll - 0.5) * slackZ * 0.98)
							local footprint = Geom.rectFromCenter(px, pz, w, d, yaw)
							local blocked = false
							for e = 1, k - 1 do
								if Geom.rectsOverlap(footprint, zones[e].Rect) then
									blocked = true
									break
								end
							end
							if not blocked and not rectOnLand(water, footprint, water.CellSize) then
								blocked = true
							end
							if not blocked and touchesRoad(footprint) then
								blocked = true
							end
							if not blocked and heightAt ~= nil then
								-- 높이 지형(D-377 2단계): 부지 아래 지면이 평평해야 한다(모서리·변 가운데·중심 9점의 높이 차 <= BuildTolerance)
								local lo, hi = math.huge, -math.huge
								for _, fx in { footprint.x0, (footprint.x0 + footprint.x1) / 2, footprint.x1 } do
									for _, fz in { footprint.z0, (footprint.z0 + footprint.z1) / 2, footprint.z1 } do
										local h = heightAt(fx, fz)
										lo, hi = math.min(lo, h), math.max(hi, h)
									end
								end
								if hi - lo > buildTolerance then
									blocked = true
								end
							end
							if not blocked and w > 0 and d > 0 then
								table.insert(candidates, {
									Zone = k,
									Kind = kind,
									Center = { x = px, z = pz },
									Yaw = yaw,
									W = w,
									D = d,
									Floors = floors,
								})
							end
						end
					end
				end
				j += 1
			end
			i += 1
		end
		-- 이 구역의 거리는 뒤쪽 구역 건물이 비켜야 한다(자기 구역 건물은 블록 안쪽 여백으로 이미 비킨다)
		for _, segment in zoneStreetList do
			addRoad(segment, margin)
		end
	end

	-- 예산: 마을 집 몫(최대 마을 수 × 최대 집 수)을 남기고 솎는다
	local towns = cfg.Towns
	local houseReserve = towns.CountMax * towns.HousesMax
	local houseSideMax = towns.HouseSideMax
	local reserveParts = houseReserve * estParts(pieceWidth, towns.HouseFloorsMax, houseSideMax, houseSideMax)
	local kept = thin(
		candidates,
		math.max(0, cfg.Budget.MaxBuildings - houseReserve),
		math.max(0, cfg.Budget.MaxEstimatedParts - reserveParts),
		pieceWidth
	)

	local buildings: { Building } = {}
	local counters: { number } = {}
	for _, c in kept do
		counters[c.Zone] = (counters[c.Zone] or 0) + 1
		local zoneId = zones[c.Zone].Id
		table.insert(buildings, {
			Id = string.format("%s-%04d", zoneId, counters[c.Zone]),
			Kind = c.Kind,
			Center = c.Center,
			Yaw = c.Yaw,
			Size = { w = c.W, d = c.D },
			Floors = c.Floors,
			FloorHeight = cities.FloorHeight,
			Height = c.Floors * cities.FloorHeight,
			Zone = zoneId,
			EstParts = estParts(pieceWidth, c.Floors, c.W, c.D),
		})
	end
	return { Streets = streets, Buildings = buildings }
end

return CityLayout
