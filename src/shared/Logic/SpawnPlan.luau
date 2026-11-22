--!strict
-- [순수] 스폰 계획과 선택 규칙(3a단계 layout). 계약: docs/stages/stage-3a.md §3.6, 결정 D-063.
--
-- 계획(build): 진영별 후보 점 목록. 3b 가 SpawnService.registerSpawnProvider 로 연결하고 점 선택은 pick(순수)이 한다.
--   Military = 기지 군인 스폰 패드(기지 Config 순서 → 패드 번호 순). 기지 선택 = 라운드로빈(요청마다 다음 기지), 기지 안 패드도 라운드로빈.
--   Civilian = 도시 구역·마을 안 "안전 지점"(거리 선분 위에서 건물과 겹치지 않는 점. 구역당 CivilianPointsPerZone, 마을당 CivilianPointsPerTown). 스트림 SpawnCivilian.
--   Monster = D-377: 육지형 = 서쪽 산지·북쪽 구릉 가장자리 띠, 항공형 = 맵 가장자리 육지, 바다형 = 바깥 바다(내해·섬 둘레 제외), 모두 기지 영역에서 MonsterBaseDistance 이상. (옛 설명) 5단계 전 임시: 육지 점(도시·마을·기지에서 MonsterMinHumanDistance 이상 떨어진 숲, MonsterLandPoints 개)과 바다 점(해안에서 MonsterSeaShoreDistance 이상,
--     항행 가능한 바다 셀, MonsterSeaPoints 개). 스트림 SpawnMonsterLand / SpawnMonsterSea.
--   Vehicles = 차량 기본 스폰 지점(6·10단계가 소환): 도시 거리(VehicleSpacing 간격)·마을 거리(VehiclesPerTown)의 가장자리(도로 반폭 + VehicleSideOffset). 총 MaxVehicleSpawns 이하. 스트림 SpawnVehicles.
-- 점은 x/z(월드)와 Yaw 만 가진다(높이는 3b 가 Surface 로 정한다: Land/Road = 지면, Sea = 수면).
--
-- 구현 메모(순수 모듈은 require 금지: 기하·난수·물 질의는 ctx.Kit 으로 주입받는다):
--   · 거리 선분의 구역은 Id 로 찾는다("CS:<구역ID>-<번호>", "TS:<마을ID>"). 계획에서 Roads.Segments 는 간선·도시 거리·마을 거리를 모두 담는다.
--   · Yaw: Roblox CFrame.Angles(0, rad(Yaw), 0) — 0 = 북(-Z), 90 = 서, 180 = 남, 270 = 동. 거리 위 점은 거리 진행 방향을 본다.
--   · 진영 문자열은 Names.Faction 값과 같다(스펙이 일치를 검사). 난수 시도 횟수 상수는 알고리즘 안전 상한이다(게임플레이 수치 아님).

local SpawnPlan = {}

export type SpawnPoint = {
	Id: string,
	Faction: string?, -- 군/민간/괴수 점이면 Names.Faction 값, 차량 지점이면 nil
	Zone: string?, -- 도시 구역·마을 ID(Civilian, Vehicles)
	BaseId: string?, -- Military
	PadId: string?, -- Military
	x: number,
	z: number,
	Yaw: number,
	Surface: string, -- "Land" | "Road" | "Sea"
	Region: string?, -- 괴수 점의 지역(D-377): "WestMountains" | "NorthHills" 등 Regions 이름(육지형) · "Edge"(맵 가장자리, 항공형) · "OuterSea"(바깥 바다)
}
export type Spawn = {
	Military: { SpawnPoint },
	Civilian: { SpawnPoint },
	Monster: { SpawnPoint },
	Vehicles: { SpawnPoint },
}
export type State = { MilitaryCursor: number, PadCursors: { [string]: number } }

type Point = { x: number, z: number }
type Rect = { x0: number, z0: number, x1: number, z1: number }
type Street = { Id: string, A: Point, B: Point, Width: number, Zone: string }

local FACTION_MILITARY = "Military" -- Names.Faction.Military
local FACTION_CIVILIAN = "Civilian"
local FACTION_MONSTER = "Monster"
local LAND = 0
local SEA = 1
local CIVILIAN_ATTEMPTS = 50 -- 점 하나를 찾는 시도 상한
local MONSTER_ATTEMPTS = 400 -- 점 하나를 찾는 시도 상한
local SAFE_GAP = 1 -- 안전 지점과 건물 사이 최소 간격(studs)

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

local function distToRect(rect: Rect, x: number, z: number): number
	local dx = math.max(rect.x0 - x, 0, x - rect.x1)
	local dz = math.max(rect.z0 - z, 0, z - rect.z1)
	return math.sqrt(dx * dx + dz * dz)
end

-- 진행 방향(dx, dz) → Yaw(도, 0 ~ 360 미만)
local function headingYaw(dx: number, dz: number): number
	if dx == 0 and dz == 0 then
		return 0
	end
	return round2(math.deg(math.atan2(-dx, -dz)) % 360) % 360
end

-- 거리 선분을 구역·마을별로 묶는다(입력 순서를 Id 로 정렬해 결정성을 보장)
local function streetsByZone(segments: { any }): { [string]: { Street } }
	local sorted: { any } = {}
	for _, seg in segments do
		table.insert(sorted, seg)
	end
	table.sort(sorted, function(a, b)
		return a.Id < b.Id
	end)
	local result: { [string]: { Street } } = {}
	for _, seg in sorted do
		local zone: string? = nil
		if seg.Kind == "CityStreet" then
			zone = string.match(seg.Id, "^CS:(.+)%-%d+$")
		elseif seg.Kind == "TownStreet" then
			zone = string.match(seg.Id, "^TS:(.+)$")
		end
		if zone ~= nil then
			local list = result[zone]
			if list == nil then
				list = {}
				result[zone] = list
			end
			table.insert(list, { Id = seg.Id, A = seg.A, B = seg.B, Width = seg.Width, Zone = zone })
		end
	end
	return result
end

-- parts = { Zones, Bases, Towns, Buildings, Roads = { Segments, Bridges } } (각각 계획의 해당 표). 점 Id: "M:<패드Id>", "C:<일련>", "K:<일련>", "V:<일련>".
function SpawnPlan.build(ctx: any, parts: any): Spawn
	local cfg = ctx.Cfg
	local spawnCfg = cfg.Spawn
	local Geom = ctx.Kit.MapGeom
	local Streams = ctx.Kit.MapStreams
	local NavMask = ctx.Kit.NavMask
	local CoastModule = ctx.Kit.Coast
	local water = ctx.Water
	local half = cfg.Size / 2
	local roadSegments: { any } = {}
	local roadParts = parts.Roads or {}
	for _, seg in roadParts.Segments or {} do
		table.insert(roadSegments, seg)
	end
	for _, bridge in roadParts.Bridges or {} do
		table.insert(roadSegments, bridge)
	end

	-- 건물 색인
	local buildingIndex = Geom.newIndex(math.max(cfg.Cities.BlockSize, 1))
	for i, b in parts.Buildings or {} do
		Geom.indexInsert(buildingIndex, i, Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw))
	end
	local function safeAt(x: number, z: number): boolean
		if NavMask.classAt(water, x, z) ~= LAND then
			return false
		end
		return #Geom.indexQuery(buildingIndex, { x0 = x, z0 = z, x1 = x, z1 = z }, SAFE_GAP) == 0
	end

	local spawn: Spawn = { Military = {}, Civilian = {}, Monster = {}, Vehicles = {} }

	-- ① 군대: 기지 패드
	for _, base in parts.Bases or {} do
		for _, pad in base.SpawnPads do
			table.insert(spawn.Military, {
				Id = "M:" .. pad.Id,
				Faction = FACTION_MILITARY,
				BaseId = base.Id,
				PadId = pad.Id,
				x = pad.Center.x,
				z = pad.Center.z,
				Yaw = pad.Yaw,
				Surface = "Land",
			})
		end
	end

	-- ② 민간인: 도시 구역·마을 거리 위 안전 지점
	local streets = streetsByZone(roadParts.Segments or {})
	local civilianRng = Streams.get(ctx.Streams, Streams.Names.SpawnCivilian)
	local function addCivilians(zoneId: string, count: number)
		local list = streets[zoneId]
		if list == nil or #list == 0 then
			return
		end
		for _ = 1, count do
			for _ = 1, CIVILIAN_ATTEMPTS do
				local street = list[civilianRng:int(1, #list)]
				local t = civilianRng:float()
				local x = round2(street.A.x + (street.B.x - street.A.x) * t)
				local z = round2(street.A.z + (street.B.z - street.A.z) * t)
				if safeAt(x, z) then
					table.insert(spawn.Civilian, {
						Id = string.format("C:%04d", #spawn.Civilian + 1),
						Faction = FACTION_CIVILIAN,
						Zone = zoneId,
						x = x,
						z = z,
						Yaw = headingYaw(street.B.x - street.A.x, street.B.z - street.A.z),
						Surface = "Road",
					})
					break
				end
			end
		end
	end
	for _, zone in parts.Zones or {} do
		ctx.Step()
		addCivilians(zone.Id, spawnCfg.CivilianPointsPerZone)
	end
	for _, town in parts.Towns or {} do
		ctx.Step()
		addCivilians(town.Id, spawnCfg.CivilianPointsPerTown)
	end

	-- ③ 괴수(임시): 육지 = 사람이 사는 곳에서 먼 숲, 바다 = 해안에서 먼 항행 가능 바다
	local landRng = Streams.get(ctx.Streams, Streams.Names.SpawnMonsterLand)
	local zoneRects: { Rect } = {}
	for _, zone in parts.Zones or {} do
		table.insert(zoneRects, zone.Rect)
	end
	local baseRects: { Rect } = {}
	for _, base in parts.Bases or {} do
		table.insert(
			baseRects,
			Geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
		)
	end
	local minHuman = spawnCfg.MonsterMinHumanDistance
	local forest = cfg.Forest
	local function landMonsterOk(x: number, z: number): boolean
		if NavMask.classAt(water, x, z) ~= LAND then
			return false
		end
		local cell = water.CellSize
		local reach = forest.WaterBuffer + cell
		for _, probe in
			{
				{ reach, 0 },
				{ -reach, 0 },
				{ 0, reach },
				{ 0, -reach },
				{ reach, reach },
				{ -reach, -reach },
				{ reach, -reach },
				{ -reach, reach },
			}
		do
			if NavMask.classAt(water, x + probe[1], z + probe[2]) ~= LAND then
				return false
			end
		end
		for _, rect in zoneRects do
			if distToRect(rect, x, z) < minHuman then
				return false
			end
		end
		for _, town in parts.Towns or {} do
			local dx, dz = town.Center.x - x, town.Center.z - z
			if math.sqrt(dx * dx + dz * dz) - town.Radius < minHuman then
				return false
			end
		end
		for _, rect in baseRects do
			if distToRect(rect, x, z) < minHuman then
				return false
			end
		end
		for _, road in roadSegments do
			local dist = Geom.distPointSegment(x, z, road.A.x, road.A.z, road.B.x, road.B.z)
			if dist < road.Width / 2 + forest.RoadBuffer then
				return false
			end
		end
		return true
	end
	-- 기지 영역에서 MonsterBaseDistance 이상 떨어졌는가(모든 괴수 지점, D-377)
	local function farFromBases(x: number, z: number): boolean
		for _, rect in baseRects do
			if distToRect(rect, x, z) < spawnCfg.MonsterBaseDistance then
				return false
			end
		end
		return true
	end
	local function addMonster(x: number, z: number, yaw: number, surface: string, region: string)
		table.insert(spawn.Monster, {
			Id = string.format("K:%04d", #spawn.Monster + 1),
			Faction = FACTION_MONSTER,
			x = x,
			z = z,
			Yaw = yaw,
			Surface = surface,
			Region = region,
		})
	end

	-- 육지형: 서쪽 산지와 북쪽 구릉(Regions 의 Mountain·Hills)의 가장자리 띠. 지역을 번갈아 돈다(이름 순).
	-- D-405: Regions 에 MonsterLand = "이름" 인 지역이 하나라도 있으면 그 지역들만 쓰고 점의 Region 이름은 그 "이름"이다(서쪽 산맥 가장자리 = "WestMountains"). 없으면 예전처럼 산지·구릉 전부.
	local landRegions: { string } = {}
	local anyLabelled = false
	for _, region in cfg.Regions or {} do
		if region.MonsterLand ~= nil then
			anyLabelled = true
		end
	end
	for name, region in cfg.Regions or {} do
		if anyLabelled then
			if region.MonsterLand ~= nil then
				table.insert(landRegions, name)
			end
		elseif region.Kind == "Mountain" or region.Kind == "Hills" then
			table.insert(landRegions, name)
		end
	end
	table.sort(landRegions)
	for n = 1, spawnCfg.MonsterLandPoints do
		ctx.Step()
		local name = landRegions[(n - 1) % math.max(1, #landRegions) + 1]
		local region = if name ~= nil then cfg.Regions[name] else nil
		for _ = 1, MONSTER_ATTEMPTS do
			local angle = landRng:float() * 2 * math.pi
			local fraction = spawnCfg.MonsterRegionInner + (1 - spawnCfg.MonsterRegionInner) * landRng:float()
			local yaw = round2(landRng:float() * 360) % 360
			local cx, cz = 0, 0
			local radius = 0
			if region ~= nil then
				cx, cz = round2((region.X - 0.5) * cfg.Size), round2((region.Z - 0.5) * cfg.Size)
				radius = region.Radius * fraction
			end
			local x = round2(cx + math.cos(angle) * radius)
			local z = round2(cz + math.sin(angle) * radius)
			if math.abs(x) <= half and math.abs(z) <= half and landMonsterOk(x, z) and farFromBases(x, z) then
				local label = if region ~= nil and type(region.MonsterLand) == "string"
					then region.MonsterLand
					else name
				addMonster(x, z, yaw, "Land", label or "Free")
				break
			end
		end
	end

	-- 항공형: 맵 가장자리(MonsterEdgeBand 안)의 육지. 서쪽·북쪽 가장자리를 번갈아 쓴다(동쪽·남쪽은 바다).
	local airRng = Streams.get(ctx.Streams, Streams.Names.SpawnMonsterAir)
	for n = 1, spawnCfg.MonsterAirPoints do
		ctx.Step()
		for _ = 1, MONSTER_ATTEMPTS do
			local along = round2(-half + airRng:float() * cfg.Size)
			local depth = round2(airRng:float() * spawnCfg.MonsterEdgeBand)
			local yaw = round2(airRng:float() * 360) % 360
			local x, z = round2(-half + depth), along
			if n % 2 == 0 then
				x, z = along, round2(-half + depth)
			end
			if landMonsterOk(x, z) and farFromBases(x, z) then
				addMonster(x, z, yaw, "Land", "Edge")
				break
			end
		end
	end

	-- 바다형: 바깥 바다(동쪽·남쪽 바다, 내해와 섬 둘레 제외)에서 해안과 MonsterSeaShoreDistance 이상.
	-- D-405: Coast.DeepSea 가 있으면 심해(x >= DeepSea.X)에서만 뽑는다.
	local deepSea: any = if type(cfg.Coast) == "table" then cfg.Coast.DeepSea else nil
	local deepMinX: number? = if type(deepSea) == "table" then (deepSea.X - 0.5) * cfg.Size else nil
	local seaRng = Streams.get(ctx.Streams, Streams.Names.SpawnMonsterSea)
	for _ = 1, spawnCfg.MonsterSeaPoints do
		ctx.Step()
		for _ = 1, MONSTER_ATTEMPTS do
			local x = round2(-half + seaRng:float() * cfg.Size)
			local z = round2(-half + seaRng:float() * cfg.Size)
			local yaw = round2(seaRng:float() * 360) % 360
			if
				NavMask.classAt(water, x, z) == SEA
				and NavMask.isNavigableIn(water, x, z)
				and (deepMinX == nil or x >= deepMinX)
				and CoastModule.seaRegion(ctx.Coast, x, z) == "Outer"
				and CoastModule.distanceToShore(ctx.Coast, x, z) >= spawnCfg.MonsterSeaShoreDistance
				and farFromBases(x, z)
			then
				addMonster(x, z, yaw, "Sea", "OuterSea")
				break
			end
		end
	end

	-- ④ 차량 기본 스폰 지점: 마을 먼저(몫을 확보), 남는 몫을 도시 거리에 후보 → 무작위 순서 → 간격 규칙으로 채택
	local vehicleRng = Streams.get(ctx.Streams, Streams.Names.SpawnVehicles)
	local function edgePoint(street: Street, t: number, sideSign: number): (number, number, number)
		local dx, dz = street.B.x - street.A.x, street.B.z - street.A.z
		local len = math.sqrt(dx * dx + dz * dz)
		local nx, nz = 0, 0
		if len > 0 then
			nx, nz = -dz / len, dx / len
		end
		local offset = street.Width / 2 + spawnCfg.VehicleSideOffset
		local x = round2(street.A.x + dx * t + nx * offset * sideSign)
		local z = round2(street.A.z + dz * t + nz * offset * sideSign)
		local yaw = headingYaw(dx, dz)
		if sideSign < 0 then
			yaw = (yaw + 180) % 360
		end
		return x, z, yaw
	end

	local townVehicles: { SpawnPoint } = {}
	local maxVehicles = spawnCfg.MaxVehicleSpawns
	for _, town in parts.Towns or {} do
		local list = streets[town.Id]
		if list ~= nil and #list > 0 then
			local street = list[1]
			for i = 1, spawnCfg.VehiclesPerTown do
				if #townVehicles < maxVehicles then
					local sideSign = if i % 2 == 1 then 1 else -1
					local x, z, yaw = edgePoint(street, i / (spawnCfg.VehiclesPerTown + 1), sideSign)
					if safeAt(x, z) then
						table.insert(townVehicles, {
							Id = "",
							Zone = town.Id,
							x = x,
							z = z,
							Yaw = yaw,
							Surface = "Road",
						})
					end
				end
			end
		end
	end

	local cityCandidates: { SpawnPoint } = {}
	local zoneIds: { string } = {}
	for _, zone in parts.Zones or {} do
		table.insert(zoneIds, zone.Id)
	end
	for _, zoneId in zoneIds do
		for _, street in streets[zoneId] or {} do
			ctx.Step()
			local len = math.sqrt(
				(street.B.x - street.A.x) * (street.B.x - street.A.x)
					+ (street.B.z - street.A.z) * (street.B.z - street.A.z)
			)
			local count = math.max(1, math.floor(len / spawnCfg.VehicleSpacing))
			for k = 1, count do
				local sideSign = if vehicleRng:chance(0.5) then 1 else -1
				local x, z, yaw = edgePoint(street, (k - 0.5) / count, sideSign)
				if safeAt(x, z) then
					table.insert(cityCandidates, {
						Id = "",
						Zone = zoneId,
						x = x,
						z = z,
						Yaw = yaw,
						Surface = "Road",
					})
				end
			end
		end
	end
	vehicleRng:shuffle(cityCandidates)
	local cityVehicles: { SpawnPoint } = {}
	local cityQuota = maxVehicles - #townVehicles
	for _, candidate in cityCandidates do
		if #cityVehicles >= cityQuota then
			break
		end
		local ok = true
		for _, chosen in cityVehicles do
			local dx, dz = chosen.x - candidate.x, chosen.z - candidate.z
			if math.sqrt(dx * dx + dz * dz) < spawnCfg.VehicleSpacing then
				ok = false
				break
			end
		end
		if ok then
			table.insert(cityVehicles, candidate)
		end
	end
	for _, list in { cityVehicles, townVehicles } do
		for _, point in list do
			point.Id = string.format("V:%04d", #spawn.Vehicles + 1)
			table.insert(spawn.Vehicles, point)
		end
	end
	return spawn
end

function SpawnPlan.newState(): State
	return { MilitaryCursor = 0, PadCursors = {} }
end

-- 진영("Military" | "Civilian" | "Monster", Names.Faction 값)의 다음 스폰 점. 후보가 없으면 nil.
--   Military: 라운드로빈(상태 변경). Civilian/Monster: rng(Util/Rng 객체)로 균등 선택(rng 는 호출자가 주입: 서버 런타임용이라 계획 결정성과 무관).
function SpawnPlan.pick(spawn: Spawn, faction: string, state: State, rng: any): SpawnPoint?
	if faction == FACTION_MILITARY then
		local order: { string } = {}
		local byBase: { [string]: { SpawnPoint } } = {}
		for _, point in spawn.Military do
			local baseId = point.BaseId or ""
			local list = byBase[baseId]
			if list == nil then
				list = {}
				byBase[baseId] = list
				table.insert(order, baseId)
			end
			table.insert(list, point)
		end
		if #order == 0 then
			return nil
		end
		local baseId = order[state.MilitaryCursor % #order + 1]
		local pads = byBase[baseId]
		local padCursor = state.PadCursors[baseId] or 0
		local point = pads[padCursor % #pads + 1]
		state.MilitaryCursor = (state.MilitaryCursor + 1) % #order
		state.PadCursors[baseId] = (padCursor + 1) % #pads
		return point
	elseif faction == FACTION_CIVILIAN or faction == FACTION_MONSTER then
		local list = if faction == FACTION_CIVILIAN then spawn.Civilian else spawn.Monster
		if #list == 0 then
			return nil
		end
		return list[rng:int(1, #list)]
	end
	error("SpawnPlan.pick: 알 수 없는 진영: " .. tostring(faction))
end

return SpawnPlan
