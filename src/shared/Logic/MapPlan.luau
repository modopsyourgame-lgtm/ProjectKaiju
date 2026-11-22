--!strict
-- [순수] 맵 계획 조립·통계·불변식 검증(3a단계 plan). 계약: docs/stages/stage-3a.md §3.8~§3.10, 결정 D-054~D-064.
--
-- MapPlan.build(cfg, opts) 는 순수 함수다: 같은 cfg(시드 포함) → 같은 계획(해시 동일). 결과는 직렬화 가능한 순수 테이블(함수·메타테이블 없음).
-- 하위 모듈은 require 하지 않고 opts.Kit 으로 주입받는다(D-003). Kit 의 모양은 MapKit(src/shared/MapKit.luau = Roblox, tests/support/MapKit.luau = Lune).
-- opts.Yield: 무거운 반복 사이에 ctx.Step() 이 YieldEvery(Config.Map.Budget) 번마다 부르는 콜백(3b 가 task.wait 같은 시간 분할). 없으면 부르지 않는다.
-- 생성 순서(앞 단계 결과가 뒤 단계 입력, 각 단계는 자기 스트림만 쓴다):
--   ① Coast.build → River.build → NavMask.build → NavMask.reaches                  (geo)
--   ② CityLayout.zones → BaseLayout.build → TownLayout.sites → CityLayout.hubs       (layout)
--   ③ 노드(허브 "Hub:<ZoneId>", 마을 "Town:<TownId>"=Site.Entry, 정문 "Gate:<BaseId>")를 Id 순으로 정렬 → RoadNetwork.build   (roads)
--   ④ CityLayout.build(도로를 비켜서) → TownLayout.build(도로를 비켜서)               (layout)
--   ⑤ ForestLayout.build → SpawnPlan.build                                            (layout)
--   ⑥ 조립: 정렬·Id 확인 → Stats → Hash (PlanHash.of)                                 (plan)
-- 정렬 규칙: Buildings 는 Id 오름차순, Roads.Segments 는 Id 오름차순(간선 + 도시 거리 + 마을 거리), Bridges·Nodes·Edges 는 Id 오름차순, Bases 는 Config 순서, Towns 는 Id 순.
--
-- 계약 보충(3a 구현): computeStats 는 선택 인자 kit 을 받는다. ForestAreaFraction 이 ForestLayout.spotChecker(숲 규칙)를 쓰기 때문이다.
--   kit 이 없으면 plan.Stats 가 이미 있을 때 그 값을, 없으면 0 을 쓴다(build 와 validate 는 항상 kit 을 넘긴다).

local MapPlan = {}

export type Point = { x: number, z: number }
export type Rect = { x0: number, z0: number, x1: number, z1: number }

-- 계획 테이블(전부 월드 좌표 studs, round2. 자세한 필드 표: stage-3a §3.8)
export type Plan = {
	Version: number, -- Config.Map.Version
	Seed: number,
	Hash: string, -- PlanHash.of(plan)(Hash 키 제외)
	Size: number,
	GroundY: number,
	WaterY: number, -- GroundY - WaterDrop
	Terrain: {
		HeightFn: { Kind: string, Y: number }, -- 지금은 { Kind = "Flat", Y = GroundY }. 기복이 생기면 Kind 를 늘린다(자리만)
		Coast: any, -- Coast.CoastData
		Rivers: { any }, -- { River.RiverData }
		Water: any, -- NavMask.WaterGrid (항행 마스크 + 바닥 깊이)
		Height: any, -- MapHeight.Grid: 육지 윗면 높이 격자(GroundY 기준, D-377 2단계). 도시·기지·마을 평탄지와 도로 단면(깎기·쌓기)이 들어 있다
	},
	Nav: { MinWidth: number, Reaches: { any } }, -- Reaches = NavMask.reaches
	Zones: { { Id: string, City: string, Rect: Rect } },
	Bases: { any }, -- { BaseLayout.Base }
	Towns: { any }, -- { TownLayout.Town }
	Buildings: { any }, -- { CityLayout.Building } 도시 건물 + 집
	Roads: {
		Nodes: { any },
		Edges: { any },
		Segments: { any },
		Bridges: { any },
		Profiles: { [string]: any },
		Piers: { any },
	}, -- Profiles = 선분·다리 Id → 단면 { { x, z, y(GroundY 기준) } }(2단계)
	Trees: { any }, -- { ForestLayout.Tree }
	Spawn: any, -- SpawnPlan.Spawn
	Stats: any, -- MapPlan.Stats(아래)
	Warnings: { string }, -- 사람이 볼 경고(예: 마을 수가 Count 보다 적음). 결정적이어야 한다
}

-- 계획 통계(예산 보고용). 값은 전부 계획에서 계산한 결정적 숫자(시간·환경 값 금지).
export type Stats = {
	Buildings: { Total: number, ByKind: { [string]: number }, EstimatedParts: number },
	Towns: { Count: number, Houses: number },
	Trees: number,
	Roads: { Segments: number, LengthStuds: number, Bridges: number, LongestBridge: number, Piers: number }, -- LengthStuds = 선분 + 다리 길이 합, Piers = 교각 수(D-380)
	Bases: { Count: number, TotalMaxHp: number, ByBase: { [string]: number } },
	Water: { SeaCells: number, RiverNavigableCells: number, RiverNarrowCells: number, NavigableReachLength: number },
	ForestAreaFraction: number, -- 숲 규칙을 만족하는 육지 비율(0~1, 래스터 표본)
	Spawn: { Military: number, Civilian: number, Monster: number, Vehicles: number },
}

export type BuildOptions = {
	Kit: any, -- 필수: MapKit
	Yield: (() -> ())?,
	Validate: boolean?, -- true 면 build 끝에서 validate 를 돌려 위반이 있으면 error (기본 false)
	Progress: ((phase: string) -> ())?, -- 단계 시작마다 호출(로그용). 선택
}

-- BuildContext: 모든 단계 함수의 첫 인자. 읽기 전용으로 다룬다.
export type Ctx = {
	Cfg: any, -- Config.Map
	Kit: any,
	Streams: any, -- MapStreams.Streams
	Coast: any, -- CoastData
	Rivers: { any }, -- { RiverData }
	Water: any, -- WaterGrid
	HeightAt: ((number, number) -> number)?, -- 지면 높이(GroundY 기준) 질의(D-377 2단계). 도시·기지 평탄지가 만들어진 뒤 MapPlan 이 넣는다(RoadNetwork·ForestLayout 이 읽는다)
	Step: () -> (), -- 무거운 반복에서 호출
}

-- 표현·표본 추출 상수(게임플레이 수치가 아니라 검증·통계 방법의 상수)
local REQUIRED_KIT = {
	"Rng",
	"MapSpace",
	"MapGeom",
	"MapStreams",
	"Coast",
	"River",
	"NavMask",
	"MapHeight",
	"BridgePiers",
	"CityLayout",
	"TownLayout",
	"ForestLayout",
	"RoadNetwork",
	"BaseLayout",
	"SpawnPlan",
	"PlanHash",
}
local MAX_TOWN_ROAD_ROUNDS = 12 -- 집 부족·비탈 마을을 예비 후보로 바꾸고 도로를 다시 만드는 최대 반복 횟수(기술적 상한)
local FOREST_SAMPLE_CELLS = 5 -- 숲 비율 표본 간격 = Raster.CellSize × 이 값
local FOREST_FRACTION_DIGITS = 10000 -- 숲 비율을 소수 4자리로 반올림
local MAX_REPORTED_PER_CHECK = 5 -- 검사 항목마다 보고하는 위반 예시 개수 상한(나머지는 건수만)
local MAX_ERROR_LINES = 24 -- build 가 error 메시지에 싣는 위반 줄 수 상한
local GRID_CHECK_ROW_STRIDE = 37 -- 항행 마스크 일관성 표본: 행 간격(셀)
local GRID_CHECK_COL_STRIDE = 41 -- 열 간격(셀)
local SAMPLES_PER_CELL = 2 -- 선분을 따라 표본을 잡는 간격 = 래스터 셀 / 이 값
local GEOMETRY_EPSILON = 0.01 -- 경계가 맞닿는 것을 위반으로 보지 않는 여유(round2 단위)

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

local function byId(a: any, b: any): boolean
	return a.Id < b.Id
end

-- 얕은 복사 후 Id 순 정렬(입력 불변)
local function sortedById(list: { any }): { any }
	local copy = table.move(list, 1, #list, 1, table.create(#list))
	table.sort(copy, byId)
	return copy
end

local function concatLists(a: { any }, b: { any }): { any }
	local result = table.create(#a + #b)
	table.move(a, 1, #a, 1, result)
	table.move(b, 1, #b, #a + 1, result)
	return result
end

local function pointDistance(a: Point, b: Point): number
	return math.sqrt((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z))
end

local function countByte(text: string, byte: number): number
	local _, count = string.gsub(text, string.char(byte), "")
	return count
end

local function checkKit(kit: any)
	if type(kit) ~= "table" then
		error("MapPlan: opts.Kit(MapKit)가 필요하다")
	end
	for _, name in REQUIRED_KIT do
		if kit[name] == nil then
			error("MapPlan: opts.Kit 에 " .. name .. " 가 없다(MapKit 두 파일에 같이 추가해야 한다)")
		end
	end
end

-- 도로가 지나면 안 되는 사각형: 기지 영역(Footprint) + 모든 구조물(Id 순서는 Bases·Structures 의 계획 순서).
-- RoadNetwork.build 의 장애물 입력이자 validate 의 "도로-기지 겹침" 검사 기준이다(둘이 같은 목록을 쓴다).
local function baseObstacles(bases: { any }, geom: any): { any }
	local list: { any } = {}
	for _, base in bases do
		local area = geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		table.insert(list, { Id = base.Id, x0 = area.x0, z0 = area.z0, x1 = area.x1, z1 = area.z1 })
		for _, structure in base.Structures do
			local rect = geom.rectFromCenter(
				structure.Center.x,
				structure.Center.z,
				structure.Size.w,
				structure.Size.d,
				structure.Yaw
			)
			table.insert(list, { Id = structure.Id, x0 = rect.x0, z0 = rect.z0, x1 = rect.x1, z1 = rect.z1 })
		end
	end
	return list
end

-- ctx(하위 모듈 인자). step 이 nil 이면 아무 일도 안 한다.
local function makeCtx(cfg: any, kit: any, coast: any, rivers: any, water: any, step: (() -> ())?): Ctx
	return {
		Cfg = cfg,
		Kit = kit,
		Streams = kit.MapStreams.new(kit.Rng, cfg.Seed),
		Coast = coast,
		Rivers = rivers,
		Water = water,
		Step = step or function() end,
	}
end

-- 통계 -------------------------------------------------------------------------------------------

local function polylineLength(points: { Point }): number
	local total = 0
	for i = 1, #points - 1 do
		total += pointDistance(points[i], points[i + 1])
	end
	return total
end

-- 숲 규칙을 만족하는 육지 비율(래스터 표본). 같은 판정 함수(ForestLayout.spotChecker)를 쓴다.
local function forestFraction(plan: any, cfg: any, kit: any): number
	local water = plan.Terrain.Water
	local ctx = makeCtx(cfg, kit, plan.Terrain.Coast, plan.Terrain.Rivers, water, nil)
	local ok = kit.ForestLayout.spotChecker(ctx, {
		Zones = plan.Zones,
		Towns = plan.Towns,
		Bases = plan.Bases,
		Buildings = plan.Buildings,
		Roads = { Segments = plan.Roads.Segments, Bridges = plan.Roads.Bridges },
	})
	local step = water.CellSize * FOREST_SAMPLE_CELLS
	local land, forest = 0, 0
	local half = plan.Size / 2
	local z = -half + step / 2
	while z < half do
		local x = -half + step / 2
		while x < half do
			if kit.NavMask.classAt(water, x, z) == 0 then
				land += 1
				if ok(x, z) then
					forest += 1
				end
			end
			x += step
		end
		z += step
	end
	if land == 0 then
		return 0
	end
	return math.floor(forest / land * FOREST_FRACTION_DIGITS + 0.5) / FOREST_FRACTION_DIGITS
end

-- 통계 계산(build 가 쓰고 스펙·도구도 쓴다). kit 은 선택(머리말 참고).
function MapPlan.computeStats(plan: Plan, cfg: any, kit: any?): Stats
	local byKind: { [string]: number } = {}
	local parts = 0
	local houses = 0
	for _, building in plan.Buildings do
		byKind[building.Kind] = (byKind[building.Kind] or 0) + 1
		parts += building.EstParts
		if building.Kind == "House" then
			houses += 1
		end
	end

	local roadLength, longestBridge = 0, 0
	for _, segment in plan.Roads.Segments do
		roadLength += pointDistance(segment.A, segment.B)
	end
	for _, bridge in plan.Roads.Bridges do
		roadLength += pointDistance(bridge.A, bridge.B)
		longestBridge = math.max(longestBridge, bridge.Length)
	end

	local baseHp: { [string]: number } = {}
	local totalHp = 0
	for _, base in plan.Bases do
		baseHp[base.Id] = base.TotalMaxHp
		totalHp += base.TotalMaxHp
	end

	local water = plan.Terrain.Water
	local reachLength = 0
	for _, reach in plan.Nav.Reaches do
		reachLength += polylineLength(reach.Points)
	end

	local fraction = 0
	if kit ~= nil then
		fraction = forestFraction(plan, cfg, kit)
	elseif plan.Stats ~= nil and type(plan.Stats.ForestAreaFraction) == "number" then
		fraction = plan.Stats.ForestAreaFraction
	end

	return {
		Buildings = { Total = #plan.Buildings, ByKind = byKind, EstimatedParts = parts },
		Towns = { Count = #plan.Towns, Houses = houses },
		Trees = #plan.Trees,
		Roads = {
			Segments = #plan.Roads.Segments,
			LengthStuds = round2(roadLength),
			Bridges = #plan.Roads.Bridges,
			LongestBridge = round2(longestBridge),
			Piers = if plan.Roads.Piers ~= nil then #plan.Roads.Piers else 0,
		},
		Bases = { Count = #plan.Bases, TotalMaxHp = totalHp, ByBase = baseHp },
		Water = {
			SeaCells = countByte(water.Class, 1),
			RiverNavigableCells = countByte(water.Class, 2),
			RiverNarrowCells = countByte(water.Class, 3),
			NavigableReachLength = round2(reachLength),
		},
		ForestAreaFraction = fraction,
		Spawn = {
			Military = #plan.Spawn.Military,
			Civilian = #plan.Spawn.Civilian,
			Monster = #plan.Spawn.Monster,
			Vehicles = #plan.Spawn.Vehicles,
		},
	}
end

-- 높이(D-377 2단계) --------------------------------------------------------------------------------

-- 도시 구역·기지 평탄지 목록. 높이는 Config.Map.Heights(Cities[도시 이름], Bases[기지 Id]).
local function heightSitesFor(cfg: any, kit: any, zones: { any }, bases: { any }): { any }
	local hc = cfg.Heights
	local sites: { any } = {}
	for _, zone in zones do
		local elevation = hc.Cities[zone.City]
		if elevation == nil then
			error(
				"MapPlan: Config.Map.Heights.Cities."
					.. tostring(zone.City)
					.. " 가 없다(도시 구역 "
					.. zone.Id
					.. ")"
			)
		end
		table.insert(sites, {
			Id = zone.Id,
			Shape = "Rect",
			X0 = zone.Rect.x0,
			Z0 = zone.Rect.z0,
			X1 = zone.Rect.x1,
			Z1 = zone.Rect.z1,
			Elevation = elevation,
			Pad = hc.CityPad,
			Blend = hc.CityBlend,
		})
	end
	for _, base in bases do
		local elevation = hc.Bases[base.Id]
		if elevation == nil then
			error("MapPlan: Config.Map.Heights.Bases." .. tostring(base.Id) .. " 가 없다")
		end
		local rect =
			kit.MapGeom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		table.insert(sites, {
			Id = base.Id,
			Shape = "Rect",
			X0 = rect.x0,
			Z0 = rect.z0,
			X1 = rect.x1,
			Z1 = rect.z1,
			Elevation = elevation,
			Pad = hc.BasePad,
			Blend = hc.BaseBlend,
		})
	end
	return sites
end

-- 도로 단면과 마을 평탄지까지 끝낸 최종 높이 격자. 두 번 돈다: ① 마을 없이 도로 단면을 구해 마을 입구의 도로 높이를 알아내고,
-- ② 그 높이(4 의 배수, 0~TownMax)로 마을 평탄지를 깐 뒤 도로 단면을 다시 구한다(도로가 마을 평탄지에 정확히 닿는다).
local function finalHeights(
	cfg: any,
	kit: any,
	water: any,
	baseRaw: any,
	landmarkSites: { any },
	roads: any,
	towns: { any }
): (any, any)
	local MH = kit.MapHeight
	local hc = cfg.Heights

	local function pinsOf(raw: any): { any }
		local pins: { any } = {}
		for _, node in roads.Nodes do
			if node.Kind == "Hub" or node.Kind == "Gate" then
				table.insert(pins, { x = node.x, z = node.z, y = MH.rawAt(raw, node.x, node.z) })
			end
		end
		return pins
	end

	-- 교량 상판 하한: 항행 가능한 물 위는 수면 + 가장 큰 함선 높이 + 여유, 개울은 수면 + SmallBridgeClearance (GroundY 기준)
	local info: { [string]: { DeckMin: number } } = {}
	local deckNavigable = -cfg.WaterDrop + cfg.Ships.MaxHeight + cfg.BridgeClearance
	local deckSmall = -cfg.WaterDrop + hc.Roads.SmallBridgeClearance
	for _, bridge in roads.Bridges do
		local dx, dz = bridge.B.x - bridge.A.x, bridge.B.z - bridge.A.z
		local samples = math.max(2, math.ceil(math.sqrt(dx * dx + dz * dz) / water.CellSize))
		local navigable = false
		for k = 0, samples do
			local x, z = bridge.A.x + dx * k / samples, bridge.A.z + dz * k / samples
			if kit.NavMask.classAt(water, x, z) == 2 then
				navigable = true
				break
			end
		end
		info[bridge.Id] = { DeckMin = if navigable then deckNavigable else deckSmall }
	end

	-- 평탄지 코어(도형 + Pad) 안의 한 점이 든 평탄지의 높이(없으면 nil). 앞쪽 평탄지가 이긴다.
	local function coreAt(sites: { any }): (number, number) -> number?
		return function(x: number, z: number): number?
			for _, site in sites do
				if site.Shape == "Circle" then
					local dx, dz = x - site.Cx, z - site.Cz
					if math.sqrt(dx * dx + dz * dz) <= site.R + site.Pad then
						return site.Elevation
					end
				elseif
					x >= site.X0 - site.Pad
					and x <= site.X1 + site.Pad
					and z >= site.Z0 - site.Pad
					and z <= site.Z1 + site.Pad
				then
					return site.Elevation
				end
			end
			return nil
		end
	end

	local raw1 = MH.copy(baseRaw)
	local carve1 = MH.carveRoads(cfg, raw1, roads, pinsOf(raw1), info, coreAt(landmarkSites))
	local townSites: { any } = {}
	for _, town in towns do
		local y = carve1.VertexHeight[MH.pointKey(town.Entry.x, town.Entry.z)]
		if y == nil then
			y = MH.rawAt(raw1, town.Center.x, town.Center.z)
		end
		table.insert(townSites, {
			Id = town.Id,
			Shape = "Circle",
			Cx = town.Center.x,
			Cz = town.Center.z,
			R = town.Radius,
			Elevation = math.clamp(math.floor(y / 4 + 0.5) * 4, 0, hc.TownMax),
			Pad = hc.TownPad,
			Blend = hc.TownBlend,
		})
	end
	local raw2 = MH.copy(baseRaw)
	MH.applySites(raw2, townSites)
	-- 마을 평탄지의 도로 정점은 약하게 고정한다(도시·기지 고정과 경사 제한이 허락하는 정점만)
	local carve2 = MH.carveRoads(cfg, raw2, roads, pinsOf(raw2), info, coreAt(landmarkSites), coreAt(townSites))
	return raw2, carve2
end

-- 집 부지 아래 지면(모서리·변 가운데·중심 9점)의 높이 차. 격자는 계획에 담기는 Unit 반올림 격자(MapHeight.Grid).
local function houseSpan(kit: any, grid: any, house: any): number
	local hw, hd = house.Size.w / 2, house.Size.d / 2
	if house.Yaw % 180 == 90 then
		hw, hd = hd, hw
	end
	local lo, hi = math.huge, -math.huge
	for _, sx in { -1, 0, 1 } do
		for _, sz in { -1, 0, 1 } do
			local h = kit.MapHeight.at(grid, house.Center.x + sx * hw, house.Center.z + sz * hd)
			lo, hi = math.min(lo, h), math.max(hi, h)
		end
	end
	return hi - lo
end

-- 마지막 높이에서 비탈진 집(Config.Map.Heights.HouseTolerance 초과)이 하나라도 있는 마을 Id 집합. 허용치가 없으면(옛 배치 설정) 비어 있다.
-- 마을 평탄지는 간선도로 단면이 눌러 놓은 곳(간선도로가 마을 한가운데를 지나는데 양 끝 높이가 고정돼 있는 곳)에서는 평평하지 못하다.
local function steepTowns(cfg: any, kit: any, grid: any, houses: { any }): { [string]: boolean }
	local result: { [string]: boolean } = {}
	local tolerance = cfg.Heights.HouseTolerance
	if tolerance == nil then
		return result
	end
	for _, house in houses do
		if houseSpan(kit, grid, house) > tolerance + 1e-6 then
			result[house.Zone] = true
		end
	end
	return result
end

-- 조립 -------------------------------------------------------------------------------------------

function MapPlan.build(cfg: any, opts: BuildOptions): Plan
	if type(cfg) ~= "table" then
		error("MapPlan.build: cfg(Config.Map)가 필요하다")
	end
	if type(opts) ~= "table" then
		error("MapPlan.build: opts 가 필요하다")
	end
	local kit = opts.Kit
	checkKit(kit)

	local yieldFn = opts.Yield
	local yieldEvery = cfg.Budget.YieldEvery
	local stepCount = 0
	local function step()
		stepCount += 1
		if yieldFn ~= nil and stepCount % yieldEvery == 0 then
			yieldFn()
		end
	end
	local function progress(phase: string)
		if opts.Progress ~= nil then
			opts.Progress(phase)
		end
	end

	-- ① geo
	progress("① geo: 해안·강·항행 마스크")
	local coast = kit.Coast.build(cfg)
	local rivers = kit.River.build(cfg)
	local water = kit.NavMask.build(cfg, coast, rivers, step, kit.Coast)
	local reaches = kit.NavMask.reaches(cfg, rivers)
	local ctx = makeCtx(cfg, kit, coast, rivers, water, step)

	-- ② 기지·마을 위치·허브
	progress("② layout: 도시 구역·기지·마을 위치·허브")
	local zones = kit.CityLayout.zones(cfg)
	local bases = kit.BaseLayout.build(ctx)
	-- 마을 후보: 지역 몫(해안·강가/섬/산지·구릉)마다 몫 + QuotaSpare 곳, 나머지는 어디든 + SpareCandidates 곳(TownLayout.sites). 쓸 자리는 TownLayout.active 가 고른다.
	local candidates = kit.TownLayout.sites(ctx, zones, bases)
	local hubs = kit.CityLayout.hubs(cfg, water, zones)
	-- ②b 높이 지형(D-377 2단계): 자연 높이 + 도시·기지 평탄지. 도로 경로 탐색이 경사를 보도록 도로보다 먼저 만든다.
	progress("②b height: 자연 높이·도시·기지 평탄지")
	local landmarkSites = heightSitesFor(cfg, kit, zones, bases)
	local baseRaw = kit.MapHeight.build(cfg, water, landmarkSites)
	ctx.HeightAt = function(x: number, z: number): number
		return kit.MapHeight.rawAt(baseRaw, x, z)
	end

	-- ③ 도로(노드 = 허브·마을 입구·기지 정문, Id 순) + 마을 집 배치.
	-- 도로를 먼저 깔고 집이 비키므로 집이 막혀 계획에서 빠지는 마을이 생긴다. 빠진 마을은 도로 노드에서도 빼고(막다른 길 방지)
	-- 다음 예비 후보로 자리를 채운 뒤 도로를 다시 만든다. 빠진 후보는 다시 쓰지 않는다(수렴 보장).
	progress("③ roads: 도로망")
	local roadObstacles = baseObstacles(bases, kit.MapGeom) -- 간선도로는 기지 영역·구조물을 비켜 간다(정문은 영역 바깥에 있다)
	local failedSites: { [string]: boolean } = {}
	local activeSites: { any } = {}
	local roads: any
	local arterial: any
	local townResult: any
	-- ③b 도로 단면(경사 제한·교량 상판)과 마을 평탄지까지 반영한 최종 높이. 숲·스폰이 이 높이를 본다.
	-- 집이 모두 놓인 반복에서는 이 높이로 비탈진 집(HouseTolerance 초과)이 있는 마을도 가려 예비 후보로 바꾼다(D-405).
	local finalRaw: any, carve: any, heightGrid: any
	local heightsFresh = false
	for _ = 1, MAX_TOWN_ROAD_ROUNDS do
		heightsFresh = false
		activeSites = kit.TownLayout.active(cfg, candidates, failedSites)

		local nodes: { any } = {}
		for _, hub in hubs do
			table.insert(nodes, { Id = "Hub:" .. hub.ZoneId, Kind = "Hub", x = hub.x, z = hub.z })
		end
		for _, site in activeSites do
			-- 섬 마을은 도로로 잇지 않는다(섬은 다리로 잇지 않는다, D-377): 도로 노드가 없다
			if not site.Island then
				table.insert(nodes, { Id = "Town:" .. site.Id, Kind = "Town", x = site.Entry.x, z = site.Entry.z })
			end
		end
		for _, base in bases do
			table.insert(nodes, { Id = "Gate:" .. base.Id, Kind = "Gate", x = base.Gate.x, z = base.Gate.z })
		end
		table.sort(nodes, byId)
		roads = kit.RoadNetwork.build(ctx, nodes, roadObstacles)
		arterial = { Segments = roads.Segments, Bridges = roads.Bridges }

		townResult = kit.TownLayout.build(ctx, activeSites, arterial)
		local alive: { [string]: boolean } = {}
		for _, town in townResult.Towns do
			alive[town.Id] = true
		end
		local anyFailed = false
		for _, site in activeSites do
			if not alive[site.Id] then
				failedSites[site.Id] = true
				anyFailed = true
			end
		end
		if not anyFailed then
			progress("③b height: 도로 단면·마을 평탄지")
			finalRaw, carve = finalHeights(cfg, kit, water, baseRaw, landmarkSites, roads, townResult.Towns)
			heightGrid = kit.MapHeight.pack(finalRaw, cfg.Heights.Unit)
			heightsFresh = true
			for townId in steepTowns(cfg, kit, heightGrid, townResult.Buildings) do
				failedSites[townId] = true
				anyFailed = true
			end
		end
		if not anyFailed then
			break -- 안정됐다
		end
		-- 반복 상한에서 끝나면 남은 막다른 길은 아래 Warnings 가 알리고, 비탈 마을은 검증(validate)이 알린다
	end

	-- 집이 막힌 마을 때문에 반복이 끝난 경우(상한)에는 최종 높이가 아직 없다(마지막 반복의 마을·도로로 구한다)
	if not heightsFresh then
		progress("③b height: 도로 단면·마을 평탄지")
		finalRaw, carve = finalHeights(cfg, kit, water, baseRaw, landmarkSites, roads, townResult.Towns)
		heightGrid = kit.MapHeight.pack(finalRaw, cfg.Heights.Unit)
	end
	-- 교각(D-380): 항행 물길 위 다리의 항행 통로 바깥
	local piers =
		kit.BridgePiers.build(cfg, roads.Bridges, carve.Profiles, water, kit.NavMask.classAt, kit.NavMask.bedDepthAt)
	ctx.HeightAt = function(x: number, z: number): number
		return kit.MapHeight.at(heightGrid, x, z) -- 계획에 담기는 격자(Unit 반올림)와 같은 값(검증과 숲이 같은 높이를 본다)
	end

	-- ④ 도시 건물(도로를 비켜서)
	progress("④ layout: 도시 건물·마을 집")
	local city = kit.CityLayout.build(ctx, zones, arterial)

	local buildings = sortedById(concatLists(city.Buildings, townResult.Buildings))
	local segments = sortedById(concatLists(concatLists(roads.Segments, city.Streets), townResult.Streets))
	local towns = sortedById(townResult.Towns)

	-- ⑤ 숲·스폰
	progress("⑤ layout: 숲·스폰")
	local allRoads = { Segments = segments, Bridges = roads.Bridges }
	local forest = kit.ForestLayout.build(ctx, {
		Zones = zones,
		Towns = towns,
		Bases = bases,
		Buildings = buildings,
		Roads = allRoads,
	})
	local spawn = kit.SpawnPlan.build(ctx, {
		Zones = zones,
		Bases = bases,
		Towns = towns,
		Buildings = buildings,
		Roads = allRoads,
	})

	-- ⑥ 조립
	progress("⑥ plan: 조립·통계·해시")
	local plan: Plan = {
		Version = cfg.Version,
		Seed = cfg.Seed,
		Hash = "",
		Size = cfg.Size,
		GroundY = cfg.GroundY,
		WaterY = cfg.GroundY - cfg.WaterDrop,
		Terrain = {
			HeightFn = { Kind = "Flat", Y = cfg.GroundY },
			Coast = coast,
			Rivers = rivers,
			Water = water,
			Height = heightGrid,
		},
		Nav = { MinWidth = cfg.NavMinWidth, Reaches = reaches },
		Zones = zones,
		Bases = bases,
		Towns = towns,
		Buildings = buildings,
		Roads = {
			Nodes = sortedById(roads.Nodes),
			Edges = sortedById(roads.Edges),
			Segments = segments,
			Bridges = sortedById(roads.Bridges),
			Profiles = carve.Profiles,
			Piers = piers,
		},
		Trees = forest.Trees,
		Spawn = spawn,
		Stats = {} :: any,
		Warnings = {},
	}

	-- 경고(결정적: 계획에서만 계산하고 정렬된 순서로 만든다)
	local warnings: { string } = {}
	for i = 1, math.min(#carve.Violations, 5) do
		table.insert(warnings, "도로 높이: " .. carve.Violations[i])
	end
	if #towns < cfg.Towns.Count then
		table.insert(
			warnings,
			"마을이 " .. #towns .. "곳이다(Config.Map.Towns.Count = " .. cfg.Towns.Count .. " 에 못 미친다)"
		)
	end
	local townIds: { [string]: boolean } = {}
	for _, town in towns do
		townIds[town.Id] = true
	end
	for _, node in plan.Roads.Nodes do
		if node.Kind == "Town" and not townIds[string.sub(node.Id, #"Town:" + 1)] then
			table.insert(
				warnings,
				"도로 노드 "
					.. node.Id
					.. " 에 해당하는 마을이 계획에 없다(집이 모자라 제외됨)"
			)
		end
	end
	if #plan.Trees >= cfg.Forest.MaxTrees then
		table.insert(warnings, "나무 수가 상한 Forest.MaxTrees(" .. cfg.Forest.MaxTrees .. ")에 닿았다")
	end
	if #plan.Buildings >= cfg.Budget.MaxBuildings then
		table.insert(
			warnings,
			"건물 수가 상한 Budget.MaxBuildings(" .. cfg.Budget.MaxBuildings .. ")에 닿았다"
		)
	end
	table.sort(warnings)
	plan.Warnings = warnings

	plan.Stats = MapPlan.computeStats(plan, cfg, kit)
	plan.Hash = kit.PlanHash.of(plan)

	if opts.Validate then
		local problems = MapPlan.validate(plan, cfg, kit)
		if #problems > 0 then
			local shown = {}
			for i = 1, math.min(#problems, MAX_ERROR_LINES) do
				table.insert(shown, problems[i])
			end
			error(
				"MapPlan.build: 불변식 위반 "
					.. #problems
					.. "건(시드 "
					.. tostring(cfg.Seed)
					.. ")\n"
					.. table.concat(shown, "\n")
			)
		end
	end
	return plan
end

-- 불변식 검사 -------------------------------------------------------------------------------------

type Report = { Order: { string }, Lines: { [string]: { string } }, Counts: { [string]: number } }

type State = {
	Plan: any,
	Cfg: any,
	Kit: any,
	Report: Report,
	Grid: any,
	BuildingRects: { Rect },
	BuildingIndex: any,
}

local function fail(state: State, check: string, message: string)
	local report = state.Report
	local count = (report.Counts[check] or 0) + 1
	report.Counts[check] = count
	if count == 1 then
		table.insert(report.Order, check)
		report.Lines[check] = {}
	end
	if count <= MAX_REPORTED_PER_CHECK then
		table.insert(report.Lines[check], message)
	end
end

local function finishReport(report: Report): { string }
	local result: { string } = {}
	for _, check in report.Order do
		for _, message in report.Lines[check] do
			table.insert(result, check .. ": " .. message)
		end
		local extra = report.Counts[check] - #report.Lines[check]
		if extra > 0 then
			table.insert(result, check .. ": 그 밖에 " .. extra .. "건 더 있다")
		end
	end
	return result
end

local function near(a: number, b: number): boolean
	return math.abs(a - b) <= GEOMETRY_EPSILON
end

local function classAt(state: State, x: number, z: number): number
	return state.Kit.NavMask.classAt(state.Grid, x, z)
end

local function inMap(state: State, x: number, z: number): boolean
	local half = state.Plan.Size / 2
	return x >= -half and x <= half and z >= -half and z <= half
end

local function rectInMap(state: State, rect: Rect): boolean
	return inMap(state, rect.x0, rect.z0) and inMap(state, rect.x1, rect.z1)
end

-- 사각형이 걸친 래스터 셀 중 육지가 아닌 첫 셀의 (x, z, class). 모두 육지면 nil. 맞닿기만 한 셀은 세지 않는다.
local function firstWaterCell(state: State, rect: Rect): (number?, number?, number?)
	local grid = state.Grid
	local size = grid.CellSize
	local c0 = math.max(0, math.floor((rect.x0 - grid.OriginX) / size))
	local c1 = math.min(grid.Cols - 1, math.ceil((rect.x1 - grid.OriginX) / size) - 1)
	local r0 = math.max(0, math.floor((rect.z0 - grid.OriginZ) / size))
	local r1 = math.min(grid.Rows - 1, math.ceil((rect.z1 - grid.OriginZ) / size) - 1)
	for row = r0, r1 do
		for col = c0, c1 do
			local cx = grid.OriginX + (col + 0.5) * size
			local cz = grid.OriginZ + (row + 0.5) * size
			local class = classAt(state, cx, cz)
			if class ~= 0 then
				return cx, cz, class
			end
		end
	end
	return nil, nil, nil
end

-- 선분 A→B 를 따라 간격 step 으로 표본(양 끝 포함)을 돌며 fn(x, z, 시작부터의 거리, 전체 길이)를 부른다
local function walkSegment(a: Point, b: Point, stepSize: number, fn: (number, number, number, number) -> ())
	local length = pointDistance(a, b)
	local count = math.max(1, math.ceil(length / stepSize))
	for i = 0, count do
		local u = i / count
		fn(a.x + (b.x - a.x) * u, a.z + (b.z - a.z) * u, length * u, length)
	end
end

local function ptText(x: number, z: number): string
	return "(" .. round2(x) .. ", " .. round2(z) .. ")"
end

-- 키 경로(keys[1..depth])를 "plan.A.B" 형태의 글자로(위반을 알릴 때만 만든다: 모든 노드에서 문자열을 만들면 느려진다)
local function describePath(keys: { any }, depth: number): string
	local parts = { "plan" }
	for i = 1, depth do
		table.insert(parts, tostring(keys[i]))
	end
	return table.concat(parts, ".")
end

-- 값 하나가 직렬화 가능한 순수 데이터인지(함수·스레드·메타테이블·순환·NaN 없음) 첫 위반 경로를 돌려준다
local function findUnserializable(value: any, keys: { any }, depth: number, active: { [any]: boolean }): string?
	local kind = type(value)
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return describePath(keys, depth) .. " (NaN 또는 무한대)"
		end
		return nil
	elseif kind == "string" or kind == "boolean" then
		return nil
	elseif kind == "table" then
		if active[value] then
			return describePath(keys, depth) .. " (순환 참조)"
		end
		if getmetatable(value) ~= nil then
			return describePath(keys, depth) .. " (메타테이블)"
		end
		active[value] = true
		for key, child in value do
			local keyKind = type(key)
			if keyKind ~= "string" and keyKind ~= "number" then
				active[value] = nil
				return describePath(keys, depth) .. " (키 종류 " .. keyKind .. ")"
			end
			keys[depth + 1] = key
			local found = findUnserializable(child, keys, depth + 1, active)
			if found ~= nil then
				active[value] = nil
				return found
			end
		end
		active[value] = nil
		return nil
	end
	return describePath(keys, depth) .. " (" .. kind .. ")"
end

local function checkHeader(state: State)
	local plan, cfg = state.Plan, state.Cfg
	local check = "계획 머리말"
	if plan.Version ~= cfg.Version then
		fail(state, check, "Version " .. tostring(plan.Version) .. " ≠ Config " .. tostring(cfg.Version))
	end
	if plan.Seed ~= cfg.Seed then
		fail(state, check, "Seed " .. tostring(plan.Seed) .. " ≠ Config " .. tostring(cfg.Seed))
	end
	if plan.Size ~= cfg.Size then
		fail(state, check, "Size " .. tostring(plan.Size) .. " ≠ Config " .. tostring(cfg.Size))
	end
	if plan.GroundY ~= cfg.GroundY or plan.WaterY ~= cfg.GroundY - cfg.WaterDrop then
		fail(state, check, "GroundY/WaterY 가 Config 와 맞지 않는다")
	end
	local heightFn = plan.Terrain.HeightFn
	if type(heightFn) ~= "table" or heightFn.Kind ~= "Flat" or heightFn.Y ~= plan.GroundY then
		fail(state, check, 'Terrain.HeightFn 은 { Kind = "Flat", Y = GroundY } 여야 한다')
	end
	if type(plan.Hash) ~= "string" or #plan.Hash ~= 16 or string.find(plan.Hash, "^%x+$") == nil then
		fail(state, check, "Hash 는 16자리 16진 문자열이어야 한다: " .. tostring(plan.Hash))
	elseif plan.Hash ~= state.Kit.PlanHash.of(plan) then
		fail(state, check, "Hash 가 계획 내용과 맞지 않는다(계획을 만든 뒤 고쳤다)")
	end
	if type(plan.Warnings) ~= "table" then
		fail(state, check, "Warnings 는 문자열 배열이어야 한다")
	end
end

local function checkSerializable(state: State)
	local found = findUnserializable(state.Plan, {}, 0, {})
	if found ~= nil then
		fail(state, "직렬화 가능(함수·메타테이블·순환 없음)", found)
	end
end

-- 사양 좌표: 해안선·강 제어점·도시 구역·기지 위치가 Config(사양)의 월드 변환과 같다
local function checkSpecCoordinates(state: State)
	local plan, cfg, space = state.Plan, state.Cfg, state.Kit.MapSpace
	local check = "사양 좌표(해안·강·도시 구역·기지)"
	local size = cfg.Size

	-- 해안선: 제어점(지터 전)이 Config 의 월드 변환과 같다. 동쪽·남쪽 해안선의 끝점(모서리)은 같다.
	local coast = plan.Terrain.Coast
	local function matchControl(name: string, control: { any }, def: { any })
		if #control ~= #def then
			fail(state, check, name .. " 제어점 수 " .. #control .. " ≠ Config " .. #def)
			return
		end
		for i, point in def do
			local x, z = space.toWorld(size, point.X, point.Z)
			-- 만 입구 두 점의 z 는 남쪽 해안선 위로 맞춘 값이라 x 만 비교한다
			if not near(control[i].x, x) or (name ~= "만" and not near(control[i].z, z)) then
				fail(
					state,
					check,
					name
						.. " 제어점 "
						.. i
						.. " 이 "
						.. ptText(control[i].x, control[i].z)
						.. " (기대 "
						.. ptText(x, z)
						.. ")"
				)
			end
		end
	end
	matchControl("동쪽 해안선", coast.Control.East, cfg.Coast.Points)
	if cfg.Coast.South ~= nil then
		matchControl("남쪽 해안선", coast.Control.South, cfg.Coast.South.Points)
	end
	if cfg.Coast.Bay ~= nil then
		matchControl("만", coast.Control.Bay, cfg.Coast.Bay.Points)
	end
	if #coast.Islands ~= #(cfg.Coast.Islands or {}) then
		fail(state, check, "섬 수 " .. #coast.Islands .. " ≠ Config " .. #(cfg.Coast.Islands or {}))
	end

	if #plan.Terrain.Rivers ~= #cfg.Rivers.Order then
		fail(state, check, "강 개수 " .. #plan.Terrain.Rivers .. " ≠ Config.Rivers.Order " .. #cfg.Rivers.Order)
	else
		for index, riverId in cfg.Rivers.Order do
			local river = plan.Terrain.Rivers[index]
			local def = cfg.Rivers[riverId]
			if river.Id ~= riverId or #river.Points ~= #def.Points then
				fail(state, check, "강 " .. riverId .. " 의 Id·점 수가 Config 와 다르다")
			else
				for i, point in def.Points do
					local x, z = space.toWorld(size, point.X, point.Z)
					local rp = river.Points[i]
					if not near(rp.x, x) or not near(rp.z, z) or rp.w ~= point.Width then
						fail(
							state,
							check,
							"강 " .. riverId .. " 점 " .. i .. " 이 Config 와 다르다 " .. ptText(rp.x, rp.z)
						)
					end
				end
			end
		end
	end

	if #plan.Zones ~= #cfg.Cities.Zones then
		fail(state, check, "도시 구역 수 " .. #plan.Zones .. " ≠ Config " .. #cfg.Cities.Zones)
	else
		for i, def in cfg.Cities.Zones do
			local zone = plan.Zones[i]
			local rect = space.normRectToWorld(size, def)
			if
				zone.Id ~= def.Id
				or not near(zone.Rect.x0, rect.x0)
				or not near(zone.Rect.z0, rect.z0)
				or not near(zone.Rect.x1, rect.x1)
				or not near(zone.Rect.z1, rect.z1)
			then
				fail(state, check, "도시 구역 " .. def.Id .. " 사각형이 사양 좌표와 다르다")
			end
		end
	end

	if #plan.Bases ~= #cfg.Bases then
		fail(state, check, "기지 수 " .. #plan.Bases .. " ≠ Config " .. #cfg.Bases)
	else
		for i, def in cfg.Bases do
			local base = plan.Bases[i]
			local x, z = space.toWorld(size, def.X, def.Z)
			if
				base.Id ~= def.Id
				or base.Kind ~= def.Kind
				or not near(base.Center.x, x)
				or not near(base.Center.z, z)
			then
				fail(
					state,
					check,
					"기지 "
						.. def.Id
						.. " 위치·종류가 사양과 다르다 "
						.. ptText(base.Center.x, base.Center.z)
				)
			end
		end
	end
end

local function checkSorting(state: State)
	local plan = state.Plan
	local check = "정렬(Id 오름차순·유일)"
	local function ascending(name: string, list: { any })
		for i = 2, #list do
			if not (list[i - 1].Id < list[i].Id) then
				fail(
					state,
					check,
					name
						.. " 의 "
						.. tostring(list[i].Id)
						.. " 가 앞 항목 "
						.. tostring(list[i - 1].Id)
						.. " 뒤에 올 수 없다(중복 또는 정렬 어긋남)"
				)
			end
		end
	end
	ascending("Buildings", plan.Buildings)
	ascending("Roads.Segments", plan.Roads.Segments)
	ascending("Roads.Bridges", plan.Roads.Bridges)
	ascending("Roads.Nodes", plan.Roads.Nodes)
	ascending("Roads.Edges", plan.Roads.Edges)
	ascending("Towns", plan.Towns)
end

-- 건물 ------------------------------------------------------------------------------------------

local function prepareBuildings(state: State)
	local geom = state.Kit.MapGeom
	local plan = state.Plan
	local index = geom.newIndex(state.Cfg.Cities.BlockSize)
	local rects: { Rect } = {}
	for i, building in plan.Buildings do
		local rect =
			geom.rectFromCenter(building.Center.x, building.Center.z, building.Size.w, building.Size.d, building.Yaw)
		rects[i] = rect
		geom.indexInsert(index, i, rect)
	end
	state.BuildingRects = rects
	state.BuildingIndex = index
end

local function checkBuildingFields(state: State)
	local plan, cfg = state.Plan, state.Cfg
	local check = "건물 필드(Yaw 90 배수·층수·크기)"
	for _, building in plan.Buildings do
		if type(building.Yaw) ~= "number" or building.Yaw % 90 ~= 0 then
			fail(
				state,
				check,
				building.Id .. " 의 Yaw " .. tostring(building.Yaw) .. " 는 90 의 배수가 아니다"
			)
		end
		if not (building.Size.w > 0 and building.Size.d > 0 and building.Floors >= 1 and building.FloorHeight > 0) then
			fail(state, check, building.Id .. " 의 크기·층수가 양수가 아니다")
		end
		if not near(building.Height, building.Floors * building.FloorHeight) then
			fail(state, check, building.Id .. " 의 Height 가 Floors × FloorHeight 와 다르다")
		end
		local expected = building.Floors
			* (math.ceil(2 * (building.Size.w + building.Size.d) / cfg.Budget.PieceWidth) + 1)
		if building.EstParts ~= expected then
			fail(
				state,
				check,
				building.Id .. " 의 EstParts " .. tostring(building.EstParts) .. " ≠ 공식 " .. expected
			)
		end
	end
end

local function checkBuildingsOnLand(state: State)
	local check = "물 위 건물 없음(맵 안·육지 셀)"
	for i, building in state.Plan.Buildings do
		local rect = state.BuildingRects[i]
		if not rectInMap(state, rect) then
			fail(state, check, building.Id .. " 가 맵 밖으로 나간다")
		else
			local x, z, class = firstWaterCell(state, rect)
			if x ~= nil and z ~= nil then
				fail(
					state,
					check,
					building.Id
						.. " 가 물 셀(class "
						.. tostring(class)
						.. ") "
						.. ptText(x, z)
						.. " 위에 걸친다"
				)
			end
		end
	end
end

local function checkBuildingOverlap(state: State)
	local geom = state.Kit.MapGeom
	local check = "건물끼리 겹침 없음"
	for i, rect in state.BuildingRects do
		for _, other in geom.indexQuery(state.BuildingIndex, rect, 0) do
			if other > i then
				fail(
					state,
					check,
					state.Plan.Buildings[i].Id .. " 와 " .. state.Plan.Buildings[other].Id .. " 가 겹친다"
				)
			end
		end
	end
end

local function checkBuildingsVsRoads(state: State)
	local geom = state.Kit.MapGeom
	local plan, cfg = state.Plan, state.Cfg
	local check = "도로 위 건물 없음(간선·다리는 RoadClearance 이상 비킴)"
	local clearance = cfg.Cities.RoadClearance
	-- 도로(선분 + 다리) 공간 색인: 건물 질의 한 번으로 후보를 좁힌다
	local roadIndex = geom.newIndex(cfg.Cities.BlockSize)
	local roads: { any } = {}
	for _, segment in plan.Roads.Segments do
		table.insert(roads, {
			A = segment.A,
			B = segment.B,
			Width = segment.Width,
			Margin = if segment.Kind == "Arterial" then clearance else 0,
			Id = segment.Id,
		})
	end
	for _, bridge in plan.Roads.Bridges do
		table.insert(roads, { A = bridge.A, B = bridge.B, Width = bridge.Width, Margin = clearance, Id = bridge.Id })
	end
	for i, road in roads do
		local reach = road.Width / 2 + road.Margin
		geom.indexInsert(roadIndex, i, {
			x0 = math.min(road.A.x, road.B.x) - reach,
			z0 = math.min(road.A.z, road.B.z) - reach,
			x1 = math.max(road.A.x, road.B.x) + reach,
			z1 = math.max(road.A.z, road.B.z) + reach,
		})
	end
	for i, rect in state.BuildingRects do
		for _, roadIdx in geom.indexQuery(roadIndex, rect, 0) do
			local road = roads[roadIdx]
			local margin = if plan.Buildings[i].Kind == "House" then 0 else road.Margin -- 집은 겹침만 본다(TownLayout 규칙)
			local reach = road.Width / 2 + margin - GEOMETRY_EPSILON
			if geom.segmentTouchesRect(road.A.x, road.A.z, road.B.x, road.B.z, rect, reach) then
				fail(
					state,
					check,
					plan.Buildings[i].Id
						.. " 가 도로 "
						.. road.Id
						.. " 에 걸친다(간격 "
						.. margin
						.. " 필요)"
				)
			end
		end
	end
end

local function checkBuildingsVsBases(state: State)
	local geom = state.Kit.MapGeom
	local check = "건물과 기지 영역은 겹치지 않는다"
	for _, base in state.Plan.Bases do
		local rect = geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		for _, index in geom.indexQuery(state.BuildingIndex, rect, 0) do
			fail(state, check, state.Plan.Buildings[index].Id .. " 가 기지 " .. base.Id .. " 영역 안에 있다")
		end
	end
end

-- 마을 ------------------------------------------------------------------------------------------

local function rectDistance(rect: Rect, x: number, z: number): number
	local dx = math.max(rect.x0 - x, 0, x - rect.x1)
	local dz = math.max(rect.z0 - z, 0, z - rect.z1)
	return math.sqrt(dx * dx + dz * dz)
end

local function checkTowns(state: State)
	local geom = state.Kit.MapGeom
	local plan, cfg = state.Plan, state.Cfg
	local towns = cfg.Towns
	local check = "마을 13~17곳·집 5~15채·간격"
	if #plan.Towns < towns.CountMin or #plan.Towns > towns.CountMax then
		fail(state, check, "마을 " .. #plan.Towns .. "곳(허용 " .. towns.CountMin .. "~" .. towns.CountMax .. ")")
	end
	local houseOwner: { [string]: string } = {}
	for _, building in plan.Buildings do
		if building.Kind == "House" then
			houseOwner[building.Id] = building.Zone
		end
	end
	local claimed: { [string]: boolean } = {}
	for _, town in plan.Towns do
		local count = #town.HouseIds
		if count < towns.HousesMin or count > towns.HousesMax then
			fail(
				state,
				check,
				"마을 "
					.. town.Id
					.. " 의 집 "
					.. count
					.. "채(허용 "
					.. towns.HousesMin
					.. "~"
					.. towns.HousesMax
					.. ")"
			)
		end
		for _, houseId in town.HouseIds do
			if houseOwner[houseId] ~= town.Id then
				fail(
					state,
					check,
					"마을 " .. town.Id .. " 의 집 " .. houseId .. " 가 Buildings 에 없거나 Zone 이 다르다"
				)
			end
			claimed[houseId] = true
		end
		for _, zone in plan.Zones do
			if
				rectDistance(zone.Rect, town.Center.x, town.Center.z)
				< town.Radius + towns.CityBuffer - GEOMETRY_EPSILON
			then
				fail(
					state,
					check,
					"마을 " .. town.Id .. " 가 도시 구역 " .. zone.Id .. " 와 CityBuffer 이내다"
				)
			end
		end
		for _, base in plan.Bases do
			local rect = geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
			if rectDistance(rect, town.Center.x, town.Center.z) < town.Radius + towns.BaseBuffer - GEOMETRY_EPSILON then
				fail(state, check, "마을 " .. town.Id .. " 가 기지 " .. base.Id .. " 와 BaseBuffer 이내다")
			end
		end
		-- 물: 마을 중심 둘레(반경 + WaterBuffer) 정사각 범위에 물 셀이 없다
		local reach = town.Radius + (if town.Island then towns.IslandWaterBuffer else towns.WaterBuffer)
		local x, z, class = firstWaterCell(state, {
			x0 = town.Center.x - reach,
			z0 = town.Center.z - reach,
			x1 = town.Center.x + reach,
			z1 = town.Center.z + reach,
		})
		if x ~= nil and z ~= nil then
			fail(
				state,
				check,
				"마을 "
					.. town.Id
					.. " 가 물(class "
					.. tostring(class)
					.. ") "
					.. ptText(x, z)
					.. " 와 WaterBuffer 이내다"
			)
		end
	end
	-- 지역별 최소 마을 수(사양: 해안·강가 4곳 이상, 섬 2곳 이상, 산지·구릉 3곳 이상)
	local byRegion: { [string]: number } = {}
	for _, town in plan.Towns do
		byRegion[town.Region] = (byRegion[town.Region] or 0) + 1
		if town.Island and state.Kit.Coast.islandAt(plan.Terrain.Coast, town.Center.x, town.Center.z) == nil then
			fail(state, check, "섬 마을 " .. town.Id .. " 이 섬 위에 있지 않다")
		end
	end
	for region, minimum in towns.MinByRegion do
		if (byRegion[region] or 0) < minimum then
			fail(
				state,
				check,
				"지역 " .. region .. " 마을 " .. (byRegion[region] or 0) .. "곳(최소 " .. minimum .. ")"
			)
		end
	end
	for i = 1, #plan.Towns do
		for j = i + 1, #plan.Towns do
			local a, b = plan.Towns[i], plan.Towns[j]
			if pointDistance(a.Center, b.Center) < towns.MinSpacing - GEOMETRY_EPSILON then
				fail(
					state,
					check,
					"마을 "
						.. a.Id
						.. " 와 "
						.. b.Id
						.. " 의 간격이 MinSpacing "
						.. towns.MinSpacing
						.. " 보다 작다"
				)
			end
		end
	end
	for houseId, owner in houseOwner do
		if not claimed[houseId] then
			fail(
				state,
				check,
				"집 " .. houseId .. "(마을 " .. owner .. ")가 어느 마을의 HouseIds 에도 없다"
			)
		end
	end
end

-- 도로 ------------------------------------------------------------------------------------------

local function checkRoads(state: State)
	local plan, cfg, kit = state.Plan, state.Cfg, state.Kit
	local roads = plan.Roads
	local check = "도로 연결·물 위 도로 없음"
	local stepSize = state.Grid.CellSize / SAMPLES_PER_CELL

	-- 노드: 허브(구역마다)·마을 입구·기지 정문이 모두 있고 좌표가 계획과 맞다
	local nodeById: { [string]: any } = {}
	for _, node in roads.Nodes do
		nodeById[node.Id] = node
	end
	for _, zone in plan.Zones do
		local node = nodeById["Hub:" .. zone.Id]
		if node == nil then
			fail(state, check, "도시 구역 " .. zone.Id .. " 의 허브 노드가 없다")
		elseif classAt(state, node.x, node.z) ~= 0 then
			fail(state, check, "허브 " .. node.Id .. " 가 육지가 아니다")
		end
	end
	for _, base in plan.Bases do
		local node = nodeById["Gate:" .. base.Id]
		if node == nil then
			fail(state, check, "기지 " .. base.Id .. " 의 정문 노드가 없다")
		elseif not near(node.x, base.Gate.x) or not near(node.z, base.Gate.z) then
			fail(state, check, "정문 노드 " .. node.Id .. " 가 Base.Gate 와 다르다")
		end
	end
	for _, town in plan.Towns do
		local node = nodeById["Town:" .. town.Id]
		if town.Island then
			if node ~= nil then
				fail(
					state,
					check,
					"섬 마을 " .. town.Id .. " 에 도로 노드가 있다(섬은 도로로 잇지 않는다)"
				)
			end
		elseif node == nil then
			fail(state, check, "마을 " .. town.Id .. " 의 입구 노드가 없다")
		elseif not near(node.x, town.Entry.x) or not near(node.z, town.Entry.z) then
			fail(state, check, "마을 노드 " .. node.Id .. " 가 Town.Entry 와 다르다")
		end
	end

	-- 간선: 노드·선분·다리 참조가 서로 맞는다
	local segmentById: { [string]: boolean } = {}
	for _, segment in roads.Segments do
		segmentById[segment.Id] = true
	end
	local bridgeById: { [string]: any } = {}
	for _, bridge in roads.Bridges do
		bridgeById[bridge.Id] = bridge
	end
	local edgeById: { [string]: boolean } = {}
	for _, edge in roads.Edges do
		edgeById[edge.Id] = true
		if nodeById[edge.A] == nil or nodeById[edge.B] == nil then
			fail(
				state,
				check,
				"간선 "
					.. edge.Id
					.. " 의 끝 노드("
					.. tostring(edge.A)
					.. ", "
					.. tostring(edge.B)
					.. ")가 Nodes 에 없다"
			)
		end
		for _, id in edge.SegmentIds do
			if not segmentById[id] then
				fail(state, check, "간선 " .. edge.Id .. " 의 선분 " .. id .. " 가 Segments 에 없다")
			end
		end
		for _, id in edge.BridgeIds do
			if bridgeById[id] == nil then
				fail(state, check, "간선 " .. edge.Id .. " 의 다리 " .. id .. " 가 Bridges 에 없다")
			end
		end
	end

	if not kit.RoadNetwork.isConnected(roads) then
		fail(
			state,
			check,
			"도로 그래프가 한 덩어리로 이어져 있지 않다(모든 노드가 연결되어야 한다)"
		)
	end

	-- 선분: 물 위에 없다(중심선 표본), 폭이 양수
	for _, segment in roads.Segments do
		if not (segment.Width > 0) then
			fail(state, check, "선분 " .. segment.Id .. " 의 폭이 0 이하다")
		end
		walkSegment(segment.A, segment.B, stepSize, function(x, z)
			local class = classAt(state, x, z)
			if class ~= 0 then
				fail(
					state,
					check,
					"선분 " .. segment.Id .. " 가 물(class " .. class .. ") " .. ptText(x, z) .. " 위를 지난다"
				)
			end
		end)
	end

	-- 선분·다리: 기지 영역·구조물(Footprint 와 모든 Structure 사각형)에 닿지 않는다(도로 폭/2 만큼 키워서 본다)
	local geom = kit.MapGeom
	local obstacles = baseObstacles(plan.Bases, geom)
	local function checkAgainstBases(id: string, a: Point, b: Point, width: number)
		for _, o in obstacles do
			if geom.segmentTouchesRect(a.x, a.z, b.x, b.z, o, width / 2 - GEOMETRY_EPSILON) then
				fail(state, check, "도로 " .. id .. " 가 기지 영역·구조물 " .. o.Id .. " 에 걸친다")
			end
		end
	end
	for _, segment in roads.Segments do
		if segment.Kind == "Arterial" then
			checkAgainstBases(segment.Id, segment.A, segment.B, segment.Width)
		end
	end
	for _, bridge in roads.Bridges do
		checkAgainstBases(bridge.Id, bridge.A, bridge.B, bridge.Width)
	end

	-- 다리: 강 위에서만, 길이 상한, 육지 쪽 끝, 폭 큰 하류 회피
	for _, bridge in roads.Bridges do
		local length = pointDistance(bridge.A, bridge.B)
		if length > cfg.MaxBridgeLength + GEOMETRY_EPSILON then
			fail(
				state,
				check,
				"다리 "
					.. bridge.Id
					.. " 길이 "
					.. round2(length)
					.. " 가 MaxBridgeLength "
					.. cfg.MaxBridgeLength
					.. " 보다 길다"
			)
		end
		if not near(bridge.Length, length) then
			fail(
				state,
				check,
				"다리 "
					.. bridge.Id
					.. " 의 Length "
					.. tostring(bridge.Length)
					.. " 가 A–B 거리 "
					.. round2(length)
					.. " 와 다르다"
			)
		end
		if not edgeById[bridge.EdgeId] then
			fail(
				state,
				check,
				"다리 " .. bridge.Id .. " 의 EdgeId " .. tostring(bridge.EdgeId) .. " 가 Edges 에 없다"
			)
		end
		local riverFound = false
		for _, river in plan.Terrain.Rivers do
			if river.Id == bridge.RiverId then
				riverFound = true
			end
		end
		if not riverFound then
			fail(
				state,
				check,
				"다리 " .. bridge.Id .. " 의 RiverId " .. tostring(bridge.RiverId) .. " 가 강 목록에 없다"
			)
		end
		if classAt(state, bridge.A.x, bridge.A.z) ~= 0 or classAt(state, bridge.B.x, bridge.B.z) ~= 0 then
			fail(state, check, "다리 " .. bridge.Id .. " 의 끝점이 육지가 아니다")
		end
		local slack = cfg.Roads.CellSize -- 끝점 육지 셀(도로 격자) 안쪽은 육지여도 된다
		local crossesRiver = false
		walkSegment(bridge.A, bridge.B, stepSize, function(x, z, walked, total)
			local class = classAt(state, x, z)
			if class == 1 then
				fail(
					state,
					check,
					"다리 "
						.. bridge.Id
						.. " 가 바다 "
						.. ptText(x, z)
						.. " 위를 지난다(강 위에서만 건널 수 있다)"
				)
			elseif class == 2 or class == 3 then
				crossesRiver = true
				local hit = kit.River.query(plan.Terrain.Rivers, x, z)
				if hit ~= nil and hit.Width >= cfg.Roads.WideRiverWidth then
					fail(
						state,
						check,
						"다리 "
							.. bridge.Id
							.. " 가 폭 "
							.. round2(hit.Width)
							.. " 인 하류 강(WideRiverWidth "
							.. cfg.Roads.WideRiverWidth
							.. ")을 건넌다"
					)
				end
			elseif walked > slack and total - walked > slack then
				fail(
					state,
					check,
					"다리 " .. bridge.Id .. " 의 중간 " .. ptText(x, z) .. " 이 물 위가 아니다"
				)
			end
		end)
		if not crossesRiver then
			fail(state, check, "다리 " .. bridge.Id .. " 가 강 위를 지나지 않는다")
		end
	end
end

-- 항행 마스크 -----------------------------------------------------------------------------------

local function checkNavMask(state: State)
	local plan, cfg, kit = state.Plan, state.Cfg, state.Kit
	local grid = state.Grid
	local check = "항행 마스크 일관성(마스크 = 해안·강 폭)"
	local expectedLength = grid.Cols * grid.Rows
	if #grid.Class ~= expectedLength or #grid.Bed ~= expectedLength then
		fail(
			state,
			check,
			"Class·Bed 문자열 길이("
				.. #grid.Class
				.. ", "
				.. #grid.Bed
				.. ")가 Cols × Rows "
				.. expectedLength
				.. " 와 다르다"
		)
		return
	end
	if grid.CellSize ~= cfg.Raster.CellSize or grid.BedStep ~= cfg.Raster.BedStep then
		fail(state, check, "격자 CellSize·BedStep 이 Config.Raster 와 다르다")
	end
	if plan.Nav.MinWidth ~= cfg.NavMinWidth then
		fail(state, check, "Nav.MinWidth " .. tostring(plan.Nav.MinWidth) .. " ≠ NavMinWidth " .. cfg.NavMinWidth)
	end

	-- 표본 셀: 마스크 클래스 = 해안·강 질의로 다시 계산한 클래스, 깊이 바이트(물 ≥ 1, 육지 0)
	for row = 0, grid.Rows - 1, GRID_CHECK_ROW_STRIDE do
		for col = 0, grid.Cols - 1, GRID_CHECK_COL_STRIDE do
			local x = grid.OriginX + (col + 0.5) * grid.CellSize
			local z = grid.OriginZ + (row + 0.5) * grid.CellSize
			local expected = 0
			if kit.Coast.isSea(plan.Terrain.Coast, x, z) then
				expected = 1
			else
				local hit = kit.River.query(plan.Terrain.Rivers, x, z)
				if hit ~= nil and hit.Inside then
					expected = if hit.Width >= cfg.NavMinWidth then 2 else 3
				end
			end
			local actual = classAt(state, x, z)
			if actual ~= expected then
				fail(
					state,
					check,
					"셀 " .. ptText(x, z) .. " 의 마스크 class " .. actual .. " ≠ 기하 계산 " .. expected
				)
			end
			local depth = kit.NavMask.bedDepthAt(grid, x, z)
			if (actual == 0) ~= (depth == 0) then
				fail(
					state,
					check,
					"셀 "
						.. ptText(x, z)
						.. " 의 바닥 깊이 "
						.. depth
						.. " 가 class "
						.. actual
						.. " 와 맞지 않는다(물 ≥ 1 BedStep, 육지 0)"
				)
			end
		end
	end

	-- 항행 가능 구간: 폭 ≥ 기준, 마스크에서 항행 가능
	for _, reach in plan.Nav.Reaches do
		for _, point in reach.Points do
			if point.w < cfg.NavMinWidth then
				fail(
					state,
					check,
					"항행 구간 "
						.. reach.RiverId
						.. " 의 점 "
						.. ptText(point.x, point.z)
						.. " 폭 "
						.. point.w
						.. " 이 NavMinWidth 미만이다"
				)
			end
			if not kit.NavMask.isNavigableIn(grid, point.x, point.z) then
				fail(
					state,
					check,
					"항행 구간 "
						.. reach.RiverId
						.. " 의 점 "
						.. ptText(point.x, point.z)
						.. " 이 마스크에서 항행 불가다"
				)
			end
		end
	end
	-- 강 중심선 점: 물이어야 하고, 폭 ≥ 기준이면 항행 가능
	for _, river in plan.Terrain.Rivers do
		for _, point in river.Points do
			local class = classAt(state, point.x, point.z)
			if class == 0 then
				fail(
					state,
					check,
					"강 "
						.. river.Id
						.. " 의 중심선 점 "
						.. ptText(point.x, point.z)
						.. " 이 마스크에서 육지다"
				)
			elseif point.w >= cfg.NavMinWidth and not kit.NavMask.isNavigableIn(grid, point.x, point.z) then
				fail(
					state,
					check,
					"강 "
						.. river.Id
						.. " 의 폭 "
						.. point.w
						.. " 점 "
						.. ptText(point.x, point.z)
						.. " 이 항행 불가다"
				)
			end
		end
	end
	-- 해안: 동쪽 제어점의 가장 동쪽 x(옛 배치 0.80, D-405 배치 0.715) 바깥과 남쪽 해안선(있으면, 옛 배치 z ≥ 0.88) 바깥은 (섬을 빼고) 바다다. 심해(Coast.DeepSea, 있으면)도 바다다.
	local coast = plan.Terrain.Coast
	local shoreMargin = grid.CellSize * 2
	local half = plan.Size / 2
	local eastNorm = -math.huge
	for _, point in cfg.Coast.Points do
		eastNorm = math.max(eastNorm, point.X)
	end
	local eastEdge = eastNorm * plan.Size - half -- 동쪽 바다의 사양 경계 x(제어점은 육지 쪽으로만 흔들리므로 이 바깥은 언제나 바다)
	for row = 0, grid.Rows - 1, GRID_CHECK_ROW_STRIDE do
		local z = grid.OriginZ + (row + 0.5) * grid.CellSize
		local x = eastEdge + shoreMargin
		-- 섬 가장자리 한 칸(CellSize) 안은 칸 중심 표본 오차라 건너뛴다
		if
			x < half
			and kit.Coast.islandAt(coast, x, z) == nil
			and kit.Coast.distanceToShore(coast, x, z) > grid.CellSize
			and not kit.NavMask.isNavigableIn(grid, x, z)
		then
			fail(state, check, "사양상 바다(동쪽 해안 바깥) " .. ptText(x, z) .. " 이 바다가 아니다")
		end
		if cfg.Coast.DeepSea ~= nil then
			local deepX = cfg.Coast.DeepSea.X * plan.Size - half + shoreMargin
			if
				deepX < half
				and kit.Coast.islandAt(coast, deepX, z) == nil
				and kit.Coast.distanceToShore(coast, deepX, z) > grid.CellSize
				and not kit.NavMask.isNavigableIn(grid, deepX, z)
			then
				fail(
					state,
					check,
					"사양상 심해(x ≥ DeepSea.X) " .. ptText(deepX, z) .. " 이 바다가 아니다"
				)
			end
		end
	end
	if cfg.Coast.South ~= nil then
		for col = 0, grid.Cols - 1, GRID_CHECK_COL_STRIDE do
			local x = grid.OriginX + (col + 0.5) * grid.CellSize
			local southEdge = cfg.Coast.South.Points[1].Z * plan.Size - half
			local z = southEdge + shoreMargin
			if z < half and kit.Coast.islandAt(coast, x, z) == nil and not kit.NavMask.isNavigableIn(grid, x, z) then
				fail(state, check, "사양상 바다(z ≥ 0.88) " .. ptText(x, z) .. " 이 바다가 아니다")
			end
		end
	end
	-- 섬 안은 육지(바다 클래스가 아니다), 만 머리 바로 안쪽은 바다다
	for _, island in coast.Islands do
		local cx, cz = (island.MinX + island.MaxX) / 2, (island.MinZ + island.MaxZ) / 2
		if classAt(state, cx, cz) == 1 then
			fail(state, check, "섬 " .. island.Id .. " 중심 " .. ptText(cx, cz) .. " 이 바다다")
		end
	end
	local bay = coast.Bay
	if #bay >= 3 then
		local head = bay[1]
		for _, p in bay do
			if p.z < head.z then
				head = p
			end
		end
		if classAt(state, head.x, head.z + grid.CellSize * 3) ~= 1 then
			fail(state, check, "만 머리 " .. ptText(head.x, head.z) .. " 안쪽이 바다가 아니다")
		end
	end
end

-- 기지 ------------------------------------------------------------------------------------------

local function checkBases(state: State)
	local geom = state.Kit.MapGeom
	local plan = state.Plan
	local check = "기지(육지 위·구조물·부두 해안·함선 소환 바다)"
	local usedIds: { [string]: boolean } = {}
	local function claim(id: string)
		if usedIds[id] then
			fail(state, check, "Id " .. id .. " 가 중복된다")
		end
		usedIds[id] = true
	end
	for _, base in plan.Bases do
		if classAt(state, base.Center.x, base.Center.z) ~= 0 then
			fail(state, check, "기지 " .. base.Id .. " 중심이 육지가 아니다")
		end
		if classAt(state, base.Gate.x, base.Gate.z) ~= 0 then
			fail(state, check, "기지 " .. base.Id .. " 정문이 육지가 아니다")
		end
		local footprint =
			geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		local fx, fz, fclass = firstWaterCell(state, footprint)
		if fx ~= nil and fz ~= nil then
			fail(
				state,
				check,
				"기지 "
					.. base.Id
					.. " 영역이 물(class "
					.. tostring(fclass)
					.. ") "
					.. ptText(fx, fz)
					.. " 에 걸친다"
			)
		end
		local hp = 0
		local hasRunway, hasPier = false, false
		for _, structure in base.Structures do
			claim(structure.Id)
			hp += structure.MaxHp
			local rect = geom.rectFromCenter(
				structure.Center.x,
				structure.Center.z,
				structure.Size.w,
				structure.Size.d,
				structure.Yaw
			)
			if structure.Kind == "Pier" then
				hasPier = true
				-- 부두는 육지와 바다를 모두 덮는다(해안에 닿는다)
				local covers: { [number]: boolean } = {}
				local grid = state.Grid
				local c0 = math.max(0, math.floor((rect.x0 - grid.OriginX) / grid.CellSize))
				local c1 = math.min(grid.Cols - 1, math.ceil((rect.x1 - grid.OriginX) / grid.CellSize) - 1)
				local r0 = math.max(0, math.floor((rect.z0 - grid.OriginZ) / grid.CellSize))
				local r1 = math.min(grid.Rows - 1, math.ceil((rect.z1 - grid.OriginZ) / grid.CellSize) - 1)
				for row = r0, r1 do
					for col = c0, c1 do
						covers[classAt(
							state,
							grid.OriginX + (col + 0.5) * grid.CellSize,
							grid.OriginZ + (row + 0.5) * grid.CellSize
						)] =
							true
					end
				end
				if not covers[0] or not covers[1] then
					fail(
						state,
						check,
						"부두 "
							.. structure.Id
							.. " 가 육지와 바다를 모두 덮지 않는다(해안에 닿아야 한다)"
					)
				end
			else
				if structure.Kind == "Runway" then
					hasRunway = true
				end
				local x, z, class = firstWaterCell(state, rect)
				if x ~= nil and z ~= nil then
					fail(
						state,
						check,
						"구조물 "
							.. structure.Id
							.. " 가 물(class "
							.. tostring(class)
							.. ") "
							.. ptText(x, z)
							.. " 위에 걸친다"
					)
				end
			end
			if not rectInMap(state, rect) then
				fail(state, check, "구조물 " .. structure.Id .. " 가 맵 밖으로 나간다")
			end
		end
		if hp ~= base.TotalMaxHp then
			fail(
				state,
				check,
				"기지 " .. base.Id .. " TotalMaxHp " .. tostring(base.TotalMaxHp) .. " ≠ 구조물 MaxHp 합 " .. hp
			)
		end
		if base.Kind == "Air" and not hasRunway then
			fail(state, check, "공군기지 " .. base.Id .. " 에 활주로(Runway)가 없다")
		end
		if base.Kind == "Naval" and not hasPier then
			fail(state, check, "해군기지 " .. base.Id .. " 에 부두(Pier)가 없다")
		end
		if base.Kind == "Naval" and #base.ShipSpawns == 0 then
			fail(state, check, "해군기지 " .. base.Id .. " 에 함선 소환 지점이 없다")
		end
		for _, pad in concatLists(base.SpawnPads, base.SummonPads) do
			claim(pad.Id)
			if classAt(state, pad.Center.x, pad.Center.z) ~= 0 then
				fail(state, check, "패드 " .. pad.Id .. " 가 육지가 아니다")
			end
		end
		for _, slot in base.AntiAirSlots do
			claim(slot.Id)
			if classAt(state, slot.Center.x, slot.Center.z) ~= 0 then
				fail(state, check, "방공 자리 " .. slot.Id .. " 가 육지가 아니다")
			end
		end
		for _, ship in base.ShipSpawns do
			claim(ship.Id)
			if not state.Kit.NavMask.isNavigableIn(state.Grid, ship.Center.x, ship.Center.z) then
				fail(state, check, "함선 소환 지점 " .. ship.Id .. " 이 항행 가능한 물이 아니다")
			end
		end
	end
end

-- 숲·스폰 ---------------------------------------------------------------------------------------

local function checkForest(state: State)
	local plan, cfg, kit = state.Plan, state.Cfg, state.Kit
	local check = "숲(도시·마을·기지·도로·물 밖, 총수 ≤ MaxTrees)"
	if #plan.Trees > cfg.Forest.MaxTrees then
		fail(state, check, "나무 " .. #plan.Trees .. "그루가 MaxTrees " .. cfg.Forest.MaxTrees .. " 를 넘는다")
	end
	local ctx = makeCtx(cfg, kit, plan.Terrain.Coast, plan.Terrain.Rivers, plan.Terrain.Water, nil)
	local heightGrid = plan.Terrain.Height
	if heightGrid ~= nil then
		ctx.HeightAt = function(x: number, z: number): number
			return kit.MapHeight.at(heightGrid, x, z) -- 나무 규칙의 수목한계선·비탈 검사가 같은 높이를 본다
		end
	end
	local ok = kit.ForestLayout.spotChecker(ctx, {
		Zones = plan.Zones,
		Towns = plan.Towns,
		Bases = plan.Bases,
		Buildings = plan.Buildings,
		Roads = { Segments = plan.Roads.Segments, Bridges = plan.Roads.Bridges },
	})
	for i, tree in plan.Trees do
		if not inMap(state, tree.x, tree.z) then
			fail(state, check, "나무 " .. i .. " 가 맵 밖 " .. ptText(tree.x, tree.z) .. " 에 있다")
		elseif not ok(tree.x, tree.z) then
			fail(
				state,
				check,
				"나무 "
					.. i
					.. " "
					.. ptText(tree.x, tree.z)
					.. " 가 숲 규칙(도시·마을·기지·도로·물 버퍼 밖)을 어긴다"
			)
		end
	end
end

-- 높이 지형(D-377 2단계): 격자 모양, 물 칸 0, 최고 높이, 도로·다리 단면(경사 제한·교량 상판), 모든 선분·다리의 단면.
local function checkHeights(state: State)
	local plan, cfg, kit = state.Plan, state.Cfg, state.Kit
	local check = "높이 지형(격자·최고 높이·도로 단면 경사·교량 상판)"
	local grid = plan.Terrain.Height
	local water = plan.Terrain.Water
	local hc = cfg.Heights
	if grid == nil then
		fail(state, check, "Plan.Terrain.Height 가 없다")
		return
	end
	if grid.Cols ~= water.Cols or grid.Rows ~= water.Rows or grid.CellSize ~= water.CellSize then
		fail(state, check, "높이 격자 모양이 물 격자와 다르다")
		return
	end
	if #grid.Data ~= grid.Cols * grid.Rows * 2 then
		fail(state, check, "높이 격자 바이트 수 " .. #grid.Data .. " 가 칸 수 × 2 와 다르다")
		return
	end
	-- 물 칸은 0
	for row = 0, water.Rows - 1 do
		for col = 0, water.Cols - 1 do
			if
				string.byte(water.Class, row * water.Cols + col + 1) ~= 0
				and kit.MapHeight.cell(grid, col, row) ~= 0
			then
				fail(state, check, "물 칸 (" .. col .. ", " .. row .. ") 의 높이가 0 이 아니다")
				break
			end
		end
	end
	-- 최고 높이 <= 설정이 허용하는 가장 높은 값(지역 범위 · 평탄지 높이 · 마을 상한)
	local ceiling = 0
	for _, range in hc.Ranges do
		ceiling = math.max(ceiling, range.Max)
	end
	for _, value in hc.Cities do
		ceiling = math.max(ceiling, value)
	end
	for _, value in hc.Bases do
		ceiling = math.max(ceiling, value)
	end
	ceiling = math.max(ceiling, hc.TownMax)
	if grid.Max > ceiling + 1e-6 then
		fail(
			state,
			check,
			"최고 높이 " .. grid.Max .. " 가 설정의 허용 최고 " .. ceiling .. " 를 넘는다"
		)
	end
	-- 마을 집 부지 평탄(D-405): 허용치(HouseTolerance)가 있으면 마지막 높이에서 집 부지 아래 높이 차가 허용치 이하여야 한다
	if hc.HouseTolerance ~= nil then
		for _, building in plan.Buildings do
			if building.Kind == "House" then
				local span = houseSpan(kit, grid, building)
				if span > hc.HouseTolerance + 1e-6 then
					fail(
						state,
						"마을 집 부지 평탄(부지 9점 높이 차)",
						"집 "
							.. building.Id
							.. " 부지 높이 차 "
							.. span
							.. " 가 허용 "
							.. hc.HouseTolerance
							.. " 를 넘는다"
					)
				end
			end
		end
	end
	-- 도로 단면: 모든 간선도로·다리에 있고 경사 제한을 지킨다
	local profiles = plan.Roads.Profiles
	local slope = hc.Roads.MaxSlope
	local required = -cfg.WaterDrop + cfg.Ships.MaxHeight + cfg.BridgeClearance
	for _, segment in plan.Roads.Segments do
		if segment.Kind == "Arterial" and profiles[segment.Id] == nil then
			fail(state, check, "간선도로 " .. segment.Id .. " 의 단면이 없다")
		end
	end
	for _, bridge in plan.Roads.Bridges do
		local profile = profiles[bridge.Id]
		if profile == nil then
			fail(state, check, "다리 " .. bridge.Id .. " 의 단면이 없다")
		else
			local navigable = false
			local samples = math.max(2, math.ceil(bridge.Length / water.CellSize))
			for k = 0, samples do
				local x = bridge.A.x + (bridge.B.x - bridge.A.x) * k / samples
				local z = bridge.A.z + (bridge.B.z - bridge.A.z) * k / samples
				if kit.NavMask.classAt(water, x, z) == 2 then
					navigable = true
					break
				end
			end
			if navigable then
				for _, v in profile do
					if v.y < required - 1e-6 then
						fail(
							state,
							check,
							"항행 물길 다리 "
								.. bridge.Id
								.. " 의 상판 높이 "
								.. v.y
								.. " 가 필요한 "
								.. required
								.. " 보다 낮다"
						)
						break
					end
				end
			end
		end
	end
	-- 교각(D-380): 항행 물 위, 항행 통로 바깥, 서로 겹치지 않음, 윗면(상판 밑면)이 물 바닥 위
	local pc = cfg.Piers
	local channelHalf = (cfg.Ships.MaxWidth + pc.ChannelMargin) / 2
	local bridgeById: { [string]: any } = {}
	for _, bridge in plan.Roads.Bridges do
		bridgeById[bridge.Id] = bridge
	end
	local seenPiers: { { x: number, z: number } } = {}
	for _, pier in plan.Roads.Piers do
		local bridge = bridgeById[pier.BridgeId]
		if bridge == nil then
			fail(state, check, "교각 " .. pier.Id .. " 의 다리 " .. pier.BridgeId .. " 가 없다")
		else
			if kit.NavMask.classAt(water, pier.x, pier.z) == 0 then
				fail(state, check, "교각 " .. pier.Id .. " 가 물 위가 아니다")
			end
			-- 통로 중심 = 항행 물 위 구간의 한가운데(교각 자신과 같은 규칙으로 다리 직선을 훑어 다시 구한다)
			local dx, dz = bridge.B.x - bridge.A.x, bridge.B.z - bridge.A.z
			local length = math.sqrt(dx * dx + dz * dz)
			local ux, uz = dx / length, dz / length
			local s0, s1 = math.huge, -math.huge
			for k = 0, math.ceil(length / 5) do
				local s = math.min(length, k * 5)
				if kit.NavMask.classAt(water, bridge.A.x + ux * s, bridge.A.z + uz * s) == 2 then
					s0, s1 = math.min(s0, s), math.max(s1, s)
				end
			end
			local along = (pier.x - bridge.A.x) * ux + (pier.z - bridge.A.z) * uz
			if math.abs(along - (s0 + s1) / 2) < channelHalf + pc.Thickness / 2 - 1e-6 then
				fail(state, check, "교각 " .. pier.Id .. " 가 항행 통로 안에 있다")
			end
		end
		if not (pier.Top > pier.Bottom) then
			fail(state, check, "교각 " .. pier.Id .. " 의 윗면이 물 바닥보다 낮다")
		end
		for _, other in seenPiers do
			if math.abs(other.x - pier.x) < pc.Width and math.abs(other.z - pier.z) < pc.Width then
				fail(state, check, "교각 " .. pier.Id .. " 가 다른 교각과 겹친다")
			end
		end
		table.insert(seenPiers, pier)
	end
	for id, profile in profiles do
		for k = 2, #profile do
			local a, b = profile[k - 1], profile[k]
			local run = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
			if run > 0 and math.abs(a.y - b.y) / run > slope + 1e-6 then
				fail(
					state,
					check,
					"도로 단면 "
						.. id
						.. " 의 경사 "
						.. math.abs(a.y - b.y) / run
						.. " 가 MaxSlope "
						.. slope
						.. " 를 넘는다"
				)
				break
			end
		end
	end
end

local function checkSpawn(state: State)
	local plan, cfg, kit = state.Plan, state.Cfg, state.Kit
	local geom = kit.MapGeom
	local check = "스폰 점(육지·바다 표면·건물 밖·상한)"
	local spawn = plan.Spawn
	local surfaces = { Land = true, Road = true, Sea = true }

	local function inBuilding(x: number, z: number): string?
		local probe = { x0 = x, z0 = z, x1 = x, z1 = z }
		for _, index in geom.indexQuery(state.BuildingIndex, probe, -GEOMETRY_EPSILON) do
			return plan.Buildings[index].Id
		end
		return nil
	end

	local ids: { [string]: boolean } = {}
	local function checkPoint(group: string, point: any)
		if ids[point.Id] then
			fail(state, check, group .. " 점 Id " .. tostring(point.Id) .. " 가 중복된다")
		end
		ids[point.Id] = true
		if not inMap(state, point.x, point.z) then
			fail(state, check, group .. " 점 " .. point.Id .. " 가 맵 밖이다")
			return
		end
		if not surfaces[point.Surface] then
			fail(
				state,
				check,
				group
					.. " 점 "
					.. point.Id
					.. " 의 Surface "
					.. tostring(point.Surface)
					.. " 가 알 수 없는 값이다"
			)
		end
		if point.Surface == "Sea" then
			if not kit.NavMask.isNavigableIn(state.Grid, point.x, point.z) then
				fail(state, check, group .. " 점 " .. point.Id .. " (Sea) 가 항행 가능한 물이 아니다")
			end
		else
			if classAt(state, point.x, point.z) ~= 0 then
				fail(
					state,
					check,
					group .. " 점 " .. point.Id .. " (" .. tostring(point.Surface) .. ") 가 육지가 아니다"
				)
			end
			local building = inBuilding(point.x, point.z)
			if building ~= nil then
				fail(state, check, group .. " 점 " .. point.Id .. " 가 건물 " .. building .. " 안에 있다")
			end
		end
	end

	-- 군대 점은 기지 패드와 같은 위치다
	local pads: { [string]: any } = {}
	for _, base in plan.Bases do
		for _, pad in base.SpawnPads do
			pads[pad.Id] = pad
		end
	end
	for _, point in spawn.Military do
		if pads[point.PadId] == nil then
			fail(
				state,
				check,
				"군대 점 " .. point.Id .. " 의 PadId " .. tostring(point.PadId) .. " 가 기지 패드에 없다"
			)
		elseif not near(pads[point.PadId].Center.x, point.x) or not near(pads[point.PadId].Center.z, point.z) then
			fail(state, check, "군대 점 " .. point.Id .. " 위치가 패드 " .. point.PadId .. " 와 다르다")
		end
		if not ids[point.Id] then
			ids[point.Id] = true
		else
			fail(state, check, "군대 점 Id " .. tostring(point.Id) .. " 가 중복된다")
		end
	end
	for _, group in { "Civilian", "Monster", "Vehicles" } do
		for _, point in spawn[group] do
			checkPoint(group, point)
		end
	end
	if #spawn.Vehicles > cfg.Spawn.MaxVehicleSpawns then
		fail(
			state,
			check,
			"차량 스폰 지점 "
				.. #spawn.Vehicles
				.. " 개가 MaxVehicleSpawns "
				.. cfg.Spawn.MaxVehicleSpawns
				.. " 를 넘는다"
		)
	end
	if #spawn.Military == 0 or #spawn.Civilian == 0 then
		fail(state, check, "군대·민간 스폰 점이 하나도 없다")
	end
end

-- 예산·통계 -------------------------------------------------------------------------------------

local function checkBudget(state: State)
	local plan, cfg = state.Plan, state.Cfg
	local check = "예산(건물·예상 파트·도로·다리·나무 상한)"
	local budget = cfg.Budget
	local stats = plan.Stats
	if #plan.Buildings > budget.MaxBuildings then
		fail(
			state,
			check,
			"건물 " .. #plan.Buildings .. "채가 Budget.MaxBuildings " .. budget.MaxBuildings .. " 를 넘는다"
		)
	end
	if stats.Buildings.EstimatedParts > budget.MaxEstimatedParts then
		fail(
			state,
			check,
			"예상 파트 수 "
				.. stats.Buildings.EstimatedParts
				.. " 가 Budget.MaxEstimatedParts "
				.. budget.MaxEstimatedParts
				.. " 를 넘는다"
		)
	end
	if #plan.Roads.Segments > budget.MaxRoadSegments then
		fail(
			state,
			check,
			"도로 선분 "
				.. #plan.Roads.Segments
				.. " 개가 Budget.MaxRoadSegments "
				.. budget.MaxRoadSegments
				.. " 를 넘는다"
		)
	end
	if #plan.Roads.Bridges > budget.MaxBridges then
		fail(
			state,
			check,
			"다리 " .. #plan.Roads.Bridges .. " 개가 Budget.MaxBridges " .. budget.MaxBridges .. " 를 넘는다"
		)
	end
end

local function checkStats(state: State)
	local plan, cfg, kit = state.Plan, state.Cfg, state.Kit
	local check = "Stats 일관성(계획에서 다시 계산한 값과 같다)"
	local recomputed = MapPlan.computeStats(plan, cfg, kit)
	if kit.PlanHash.of(recomputed) ~= kit.PlanHash.of(plan.Stats) then
		fail(state, check, "plan.Stats 가 계획 내용에서 다시 계산한 통계와 다르다")
	end
end

-- 위반 설명 문자열 목록(빈 배열 = 모두 통과). stage-3a §9 의 "불변식" 항목 전부를 검사한다.
function MapPlan.validate(plan: Plan, cfg: any, kit: any): { string }
	checkKit(kit)
	local state: State = {
		Plan = plan,
		Cfg = cfg,
		Kit = kit,
		Report = { Order = {}, Lines = {}, Counts = {} },
		Grid = plan.Terrain.Water,
		BuildingRects = {},
		BuildingIndex = nil,
	}

	checkSerializable(state)
	if #state.Report.Order > 0 then
		return finishReport(state.Report) -- 직렬화가 안 되면 아래 검사(해시 등)가 오류를 내므로 여기서 끝낸다
	end
	prepareBuildings(state)

	checkHeader(state)
	checkSpecCoordinates(state)
	checkSorting(state)
	checkNavMask(state)
	checkBuildingFields(state)
	checkBuildingsOnLand(state)
	checkBuildingOverlap(state)
	checkBuildingsVsRoads(state)
	checkBuildingsVsBases(state)
	checkTowns(state)
	checkRoads(state)
	checkBases(state)
	checkForest(state)
	checkHeights(state)
	checkSpawn(state)
	checkBudget(state)
	checkStats(state)
	return finishReport(state.Report)
end

return MapPlan
