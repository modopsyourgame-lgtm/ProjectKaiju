--!strict
-- [순수] 맵 인스턴스 계획(3b단계 build-logic). 계약: docs/stages/stage-3b.md §3.2, 결정 D-072.
--
-- 3a 계획(Plan)의 건물·집·도로·다리·나무·기지 구조물·패드를 "파트 레코드" 목록으로 바꾼다. 서버 MapBuilder(Roblox 전용)는 이 목록만 읽어 인스턴스를 만든다
-- (사양 좌표·계획 규칙을 다시 계산하지 않는다). 순수 모듈이라 require 금지: 에셋 명세·종류 표·이름 상수는 deps 로 주입한다.
--   deps = { Kinds = Data/MapKinds, Assets = { [에셋ID] = Spec }(Assets/Map 섹션 표면 충분), Names = Names 표(Attr·Tag·Folder) }
--   cfg  = Config.MapBuild(전체 섹션: Parts·Budget 를 읽는다)
--
-- 레코드(PartRecord)는 Roblox 파트 하나를 뜻한다(Model 이 아니다, D-072: 수천 개 건물에 Model+Part 는 인스턴스가 2배이고 이점이 없다.
--   실제 모델 교체(D-006)는 MapBuilder 가 에셋 ID 별로 ModelFactory.hasReal(id) 를 보고 그 경우만 ModelFactory.create 를 쓴다).
-- 좌표: Pos = 파트 중심(월드 studs). Yaw(도) = CFrame.Angles(0, rad(Yaw), 0), 0 = 북(-Z) (Spawn·Base 와 같은 규약).
--   Size = 회전 전 로컬 크기 { x = 로컬 X, y = 높이, z = 로컬 Z }. 원기둥(Spec.Shape == "Cylinder")은 { x = 지름, y = 높이, z = 지름 }(세워서 만드는 것은 MapBuilder/Placeholder).
-- 높이 규칙(Y, 2단계 D-377): h(x, z) = 계획 높이 격자(deps.MapHeight.at(plan.Terrain.Height))의 지면 높이(격자가 없으면 0 = 평지).
--   건물·구조물·패드·나무 중심 y = GroundY + h(중심) + 높이 / 2. 도로 중심 y = GroundY + 단면 높이 + Parts.RoadTopOffset - 두께 / 2 (두께 = 에셋 Size[2]).
--   다리 중심 y = GroundY + 단면 높이 + Parts.BridgeTopOffset - 두께 / 2. 함선 표식(Ship) 중심 y = WaterY + Parts.ShipMarkerRaise + 높이 / 2.
--   도로·다리 단면: plan.Roads.Profiles[Id] = { { x, z, y } }(GroundY 기준). 단면 정점을 Parts.ProfileTolerance 안에서 직선으로 합친 뒤 정점 사이마다 기울어진 파트 하나(Pitch)를 만든다.
--   파트 길이 = 3차원 길이, 끝 연장은 단면 맨 끝 조각에만. 단면이 없는 선분(도시·마을 거리)은 중점 높이의 평평한 파트 하나다(평탄지 위라 수평).
-- 도로: 선분 Segment/Bridge(A → B)는 Pos = 중점, Yaw = 진행 방향 yaw(SpawnPlan.headingYaw 와 같은 식: atan2(-dx, -dz) 를 0~360 으로), Size = { Width, 두께, 길이 }.
--   도로 선분은 길이에 Width × Parts.RoadEndExtend × 2 를 더한다(양 끝). 다리는 늘리지 않는다. 길이 0 이하인 선분은 error(계획 불변식 위반).
--   긴 도로·다리: Roblox Part.Size 는 축마다 2048 로 잘리므로, 늘린 길이가 Parts.MaxPartLength 를 넘으면 같은 Yaw 의 N 조각(N = ceil(길이 / MaxPartLength))으로
--   균등하게 나눠 이어 붙인다. 조각 Id·Name = "<Id>#<n>"(n 은 1 부터, 진행 방향 순). 한 조각이면 Id 그대로. 끝 연장은 맨 끝 조각에만 들어가고, 조각 합 = 늘린 길이.
--   모든 레코드의 Size 축은 MaxPartLength 이하(도로·다리 외 개체는 계획 크기가 작아 분할하지 않는다. 스펙이 전체 레코드로 검사).
-- 이름·폴더: 이름은 계획 Id(트리는 "Tree%05d" = Plan.Trees 순서 번호). 기지 구조물·패드는 "<BaseId>/" 접두를 뗀 이름(폴더가 기지라서). 이름은 폴더 안에서 유일하다.
--   Folder = Workspace.Map 아래 경로("/" 구분). 루트 이름은 Names.Folder.MapBuildings/MapRoads/MapTrees/MapBases:
--     건물·집 "Buildings/<Zone>"(Zone = 도시 구역 ID 또는 마을 ID), 도로 "Roads/Arterial" "Roads/CityStreet" "Roads/TownStreet" "Roads/Bridges",
--     나무 "Trees/G<열>_<행>"(열 = floor((x + Size/2) / TreeGroupSize), 행도 같은 식 — 군집 계획 정보가 Plan 에 없어서 위치 격자로 묶는다), 기지 "Bases/<BaseId>".
-- 속성·태그: 건물·집 Attr BuildingId + Tag MapBuilding. 기지 구조물 Attr BaseId·StructureId + Tag BaseStructure. 패드·표식·방공 자리 Attr BaseId·PadId + Tag BasePad.
--   도로·다리·나무는 속성·태그 없음(수천 개라 비용만 든다).
-- 충돌·그림자: CanCollide = true, 예외 Ship 표식 = Parts.CollideShipMarkers, 패드류 = Parts.CollidePads. CastShadow = Parts.CastShadowBuildings/Roads/Trees(구조물·패드는 true).
-- 이름표: Label 필드는 에셋 Spec.ShowLabel ~= false 인 레코드(기지 구조물·패드)에만 둔다(건물·도로·나무는 nil). 글자 = 구조물은 Structure.Id, 패드는 Pad.Id.
-- 결정적 순서: Folders(부모 먼저, 같은 부모 안에서 이름 오름차순) 순서대로, 각 폴더 안에서 Id 오름차순. 입력 불변(plan 을 고치지 않는다).
-- 예산: build 는 Budget 을 넘으면 error 하지 않는다(스펙이 Stats 로 검사). 에셋 ID 가 Assets 에 없으면 error(메시지에 종류·Id).

local MapBuildPlan = {}

export type Vec3 = { x: number, y: number, z: number }
export type PartRecord = {
	Id: string, -- 계획 전체에서 유일(Instance.Name 과는 다를 수 있다: Name 참고)
	Name: string, -- Instance.Name. 폴더 안에서 유일
	Folder: string, -- Workspace.Map 아래 경로
	Asset: string, -- Assets ID(Data/MapKinds 의 에셋)
	Pos: Vec3,
	Yaw: number,
	Pitch: number?, -- 진행 방향 기울기(도, 오르막 +). 높이 지형(2단계)의 도로·다리 조각만 가진다. CFrame = Angles(0, rad(Yaw), 0) * Angles(rad(Pitch), 0, 0)
	Size: Vec3,
	Label: string?, -- 이름표 글자(ShowLabel 켜진 에셋만)
	Attrs: { [string]: string | number | boolean }?,
	Tags: { string }?,
	CanCollide: boolean,
	CastShadow: boolean,
}
export type Stats = {
	Parts: number,
	Folders: number,
	MaxPerFolder: number,
	ByGroup: {
		Buildings: number,
		Roads: number,
		Bridges: number,
		Piers: number,
		Trees: number,
		Structures: number,
		Pads: number,
	},
}
export type Result = {
	PlanHash: string,
	Folders: { string }, -- 만들어야 할 폴더 경로(루트 "Buildings" 같은 1단계 포함, 부모가 항상 먼저)
	Records: { PartRecord }, -- 폴더 순서 → Id 순서
	Stats: Stats,
}

-- 알고리즘 상수(게임플레이 수치가 아님)
local HALF = 2 -- 중심 = 절반 지점
local FULL_TURN = 360 -- Yaw 한 바퀴(도)
local PATH_SEPARATOR = "/"

local function round2(value: number): number
	local rounded = math.floor(value * 100 + 0.5) / 100
	if rounded == 0 then
		return 0
	end
	return rounded
end

-- 진행 방향(dx, dz) → Yaw(도, 0 ~ 360 미만). SpawnPlan.headingYaw 와 같은 식.
local function headingYaw(dx: number, dz: number): number
	if dx == 0 and dz == 0 then
		return 0
	end
	return round2(math.deg(math.atan2(-dx, -dz)) % FULL_TURN) % FULL_TURN
end

local function assetOf(assets: any, assetId: string, kind: string, id: string): any
	local spec = assets[assetId]
	if spec == nil then
		error(
			string.format("MapBuildPlan: 에셋 ID '%s' 가 Assets 에 없다(%s '%s')", tostring(assetId), kind, id),
			0
		)
	end
	return spec
end

-- Data/MapKinds 의 종류 표(group)에서 종류의 에셋 ID 를 찾는다. 없으면 error(종류·Id).
local function kindAsset(kindTable: any, kindKey: string, group: string, id: string): string
	local entry = if kindTable ~= nil then kindTable[kindKey] else nil
	if entry == nil or entry.Asset == nil then
		error(
			string.format(
				"MapBuildPlan: Data/MapKinds.%s 에 종류 '%s' 가 없다(Id '%s')",
				group,
				tostring(kindKey),
				id
			),
			0
		)
	end
	return entry.Asset
end

-- 기지 구조물·패드의 Id 에서 "<BaseId>/" 접두를 뗀 이름
local function stripBasePrefix(baseId: string, id: string): string
	local prefix = baseId .. PATH_SEPARATOR
	if string.sub(id, 1, #prefix) == prefix and #id > #prefix then
		return string.sub(id, #prefix + 1)
	end
	return id
end

-- 단면 정점 목록을 높이 허용오차(tolerance, studs) 안에서 직선으로 합친다(Douglas-Peucker. 도로는 수평으로 곧은 선분이라 높이 오차만 본다). 양 끝 정점은 남긴다.
local function simplifyProfile(
	points: { { x: number, z: number, y: number } },
	tolerance: number
): { { x: number, z: number, y: number } }
	local n = #points
	if n <= 2 then
		return points
	end
	local keep: { boolean } = table.create(n, false)
	keep[1], keep[n] = true, true
	local stack: { { number } } = { { 1, n } }
	while #stack > 0 do
		local top = table.remove(stack) :: { number }
		local a, b = top[1], top[2]
		local pa, pb = points[a], points[b]
		local dx, dz = pb.x - pa.x, pb.z - pa.z
		local len2 = dx * dx + dz * dz
		local worst, worstIndex = 0, 0
		for i = a + 1, b - 1 do
			local p = points[i]
			local t = if len2 > 0 then ((p.x - pa.x) * dx + (p.z - pa.z) * dz) / len2 else 0
			local err = math.abs(p.y - (pa.y + (pb.y - pa.y) * t))
			if err > worst then
				worst, worstIndex = err, i
			end
		end
		if worstIndex > 0 and worst > tolerance then
			keep[worstIndex] = true
			table.insert(stack, { a, worstIndex })
			table.insert(stack, { worstIndex, b })
		end
	end
	local result: { { x: number, z: number, y: number } } = {}
	for i = 1, n do
		if keep[i] then
			table.insert(result, points[i])
		end
	end
	return result
end

function MapBuildPlan.build(cfg: any, plan: any, deps: any, step: (() -> ())?): Result
	local Kinds, Assets, Names = deps.Kinds, deps.Assets, deps.Names
	local parts = cfg.Parts
	local groundY, waterY = plan.GroundY, plan.WaterY
	local folderNames = Names.Folder
	local attrNames, tagNames = Names.Attr, Names.Tag

	-- 지면 높이 질의(2단계). 격자가 없으면 평지(0). 격자가 있는데 deps.MapHeight 가 없으면 error.
	local heightGrid = if plan.Terrain ~= nil then plan.Terrain.Height else nil
	local MapHeight = deps.MapHeight
	if heightGrid ~= nil and MapHeight == nil then
		error("MapBuildPlan: Plan.Terrain.Height 가 있으면 deps.MapHeight 가 필요하다", 0)
	end
	local function heightAt(x: number, z: number): number
		if heightGrid == nil then
			return 0
		end
		return MapHeight.at(heightGrid, x, z)
	end
	-- 건물 밑면 높이: 부지 다섯 점(중심·네 모서리)의 지면 높이 중 가장 낮은 값(경사 위에서 모서리가 뜨지 않고 묻히게 한다. 평평하면 중심 높이와 같다).
	local function footprintHeight(cx: number, cz: number, w: number, d: number, yaw: number): number
		if heightGrid == nil then
			return 0
		end
		local hw, hd = w / HALF, d / HALF
		if yaw % 180 == 90 then
			hw, hd = hd, hw
		end
		local low = heightAt(cx, cz)
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				low = math.min(low, heightAt(cx + sx * hw, cz + sz * hd))
			end
		end
		return low
	end
	local profiles: { [string]: any } = if plan.Roads ~= nil and plan.Roads.Profiles ~= nil
		then plan.Roads.Profiles
		else {}

	local records: { PartRecord } = {}
	local byFolder: { [string]: { PartRecord } } = {}
	local seenIds: { [string]: boolean } = {}
	local seenNames: { [string]: { [string]: boolean } } = {}
	local groupCounts = { Buildings = 0, Roads = 0, Bridges = 0, Piers = 0, Trees = 0, Structures = 0, Pads = 0 }

	local function add(record: PartRecord, group: string)
		if seenIds[record.Id] then
			error(
				string.format("MapBuildPlan: 계획 Id 가 중복되었다(계획 불변식 위반): '%s'", record.Id),
				0
			)
		end
		seenIds[record.Id] = true
		local names = seenNames[record.Folder]
		if names == nil then
			names = {}
			seenNames[record.Folder] = names
			byFolder[record.Folder] = {}
		end
		if names[record.Name] then
			error(
				string.format(
					"MapBuildPlan: 폴더 '%s' 안에 이름이 중복되었다: '%s'(Id '%s')",
					record.Folder,
					record.Name,
					record.Id
				),
				0
			)
		end
		names[record.Name] = true
		table.insert(byFolder[record.Folder], record)
		table.insert(records, record)
		groupCounts[group] += 1
		if step ~= nil then
			step()
		end
	end

	-- 긴 파트(도로 선분·다리) 추가: Size.z 가 Parts.MaxPartLength 를 넘으면 같은 Yaw·같은 x 크기의 N 조각으로 균등 분할한다
	--   (Roblox Part.Size 는 축마다 2048 로 조용히 잘린다). 조각은 record.Pos 를 중심으로 방향 (ux, uz) 을 따라 이어 붙이므로
	--   양 끝 연장(RoadEndExtend)은 자연히 맨 끝 조각에만 들어간다. 조각 Id = "<Id>#<n>"(n 은 1 부터), 한 조각이면 Id 그대로.
	local maxPartLength = parts.MaxPartLength
	local function addLong(record: PartRecord, ux: number, uz: number, group: string, uy: number?)
		local total = record.Size.z
		local count = math.max(1, math.ceil(total / maxPartLength))
		if count == 1 then
			add(record, group)
			return
		end
		local pieceLength = total / count
		for n = 1, count do
			local offset = -total / HALF + (n - 0.5) * pieceLength -- 중점에서 조각 중심까지(진행 방향 +)
			add({
				Id = string.format("%s#%d", record.Id, n),
				Name = string.format("%s#%d", record.Name, n),
				Folder = record.Folder,
				Asset = record.Asset,
				Pos = {
					x = record.Pos.x + ux * offset,
					y = record.Pos.y + (uy or 0) * offset,
					z = record.Pos.z + uz * offset,
				},
				Yaw = record.Yaw,
				Pitch = record.Pitch,
				Size = { x = record.Size.x, y = record.Size.y, z = pieceLength },
				Label = record.Label,
				Attrs = record.Attrs,
				Tags = record.Tags,
				CanCollide = record.CanCollide,
				CastShadow = record.CastShadow,
			}, group)
		end
	end

	-- ① 건물·집
	local buildingRoot = folderNames.MapBuildings
	for _, b in plan.Buildings do
		local assetId = kindAsset(Kinds.BuildingKinds, b.Kind, "BuildingKinds", b.Id)
		assetOf(Assets, assetId, "건물", b.Id)
		add({
			Id = b.Id,
			Name = b.Id,
			Folder = buildingRoot .. PATH_SEPARATOR .. b.Zone,
			Asset = assetId,
			Pos = {
				x = b.Center.x,
				y = groundY + footprintHeight(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw) + b.Height / HALF,
				z = b.Center.z,
			},
			Yaw = b.Yaw,
			Size = { x = b.Size.w, y = b.Height, z = b.Size.d },
			Label = nil,
			Attrs = { [attrNames.BuildingId] = b.Id },
			Tags = { tagNames.MapBuilding },
			CanCollide = true,
			CastShadow = parts.CastShadowBuildings,
		}, "Buildings")
	end

	-- ② 도로 선분·다리. 단면(plan.Roads.Profiles)이 있으면 정점 사이마다 기울어진 파트, 없으면 중점 높이의 수평 파트 하나.
	local roadRoot = folderNames.MapRoads
	-- 파트 하나(a → b, 3차원). 끝 연장(startExtend·endExtend)은 진행 방향으로 파트 길이를 늘린다.
	local function addPiece(
		id: string,
		folder: string,
		assetId: string,
		width: number,
		thickness: number,
		topOffset: number,
		a: { x: number, z: number, y: number },
		b: { x: number, z: number, y: number },
		startExtend: number,
		endExtend: number,
		castShadow: boolean,
		group: string,
		lengthOverride: number?
	)
		local dx, dz, dy = b.x - a.x, b.z - a.z, b.y - a.y
		local run = math.sqrt(dx * dx + dz * dz)
		local length3 = math.sqrt(run * run + dy * dy)
		if not (length3 > 0) then
			error(
				string.format("MapBuildPlan: 도로 파트 '%s' 의 길이가 0 이하다(계획 불변식 위반)", id),
				0
			)
		end
		local ux, uz, uy = dx / length3, dz / length3, dy / length3
		local base = if lengthOverride ~= nil and dy == 0 then lengthOverride else length3
		local total = base + startExtend + endExtend
		local shift = (endExtend - startExtend) / HALF -- 늘린 만큼 중심이 이동한 거리(진행 방향 +)
		local midY = (a.y + b.y) / HALF
		addLong({
			Id = id,
			Name = id,
			Folder = folder,
			Asset = assetId,
			Pos = {
				x = (a.x + b.x) / HALF + ux * shift,
				y = groundY + midY + topOffset - thickness / HALF + uy * shift,
				z = (a.z + b.z) / HALF + uz * shift,
			},
			Yaw = headingYaw(dx, dz),
			Pitch = if math.abs(dy) > 0 then round2(math.deg(math.atan2(dy, run))) else nil,
			Size = { x = width, y = thickness, z = total },
			Label = nil,
			Attrs = nil,
			Tags = nil,
			CanCollide = true,
			CastShadow = castShadow,
		}, ux, uz, group, uy)
	end

	-- 한 선분·다리의 파트들. profile = 단면(없으면 nil)
	local function addProfiled(
		id: string,
		folder: string,
		assetId: string,
		width: number,
		thickness: number,
		topOffset: number,
		profile: any,
		a: { x: number, z: number },
		b: { x: number, z: number },
		extend: number,
		castShadow: boolean,
		group: string,
		lengthOverride: number?
	)
		local points: { { x: number, z: number, y: number } }
		if profile ~= nil and #profile >= 2 then
			points = simplifyProfile(profile, parts.ProfileTolerance)
		else
			local y = heightAt((a.x + b.x) / HALF, (a.z + b.z) / HALF)
			points = { { x = a.x, z = a.z, y = y }, { x = b.x, z = b.z, y = y } }
		end
		local count = #points - 1
		for k = 1, count do
			local pieceId = if count == 1 then id else string.format("%s#%d", id, k)
			addPiece(
				pieceId,
				folder,
				assetId,
				width,
				thickness,
				topOffset,
				points[k],
				points[k + 1],
				if k == 1 then extend else 0,
				if k == count then extend else 0,
				castShadow,
				group,
				if count == 1 then lengthOverride else nil
			)
		end
	end

	for _, seg in plan.Roads.Segments do
		local assetId = kindAsset(Kinds.RoadKinds, seg.Kind, "RoadKinds", seg.Id)
		local thickness = assetOf(Assets, assetId, "도로", seg.Id).Size[2]
		local dx, dz = seg.B.x - seg.A.x, seg.B.z - seg.A.z
		if not (math.sqrt(dx * dx + dz * dz) > 0) then
			error(
				string.format(
					"MapBuildPlan: 도로 선분 '%s' 의 길이가 0 이하다(계획 불변식 위반)",
					seg.Id
				),
				0
			)
		end
		addProfiled(
			seg.Id,
			roadRoot .. PATH_SEPARATOR .. seg.Kind,
			assetId,
			seg.Width,
			thickness,
			parts.RoadTopOffset,
			profiles[seg.Id],
			seg.A,
			seg.B,
			seg.Width * parts.RoadEndExtend,
			parts.CastShadowRoads,
			"Roads",
			nil
		)
	end
	local bridgeAsset = Kinds.BridgeAsset
	for _, bridge in plan.Roads.Bridges do
		local thickness = assetOf(Assets, bridgeAsset, "다리", bridge.Id).Size[2]
		local dx, dz = bridge.B.x - bridge.A.x, bridge.B.z - bridge.A.z
		local chord = math.sqrt(dx * dx + dz * dz)
		local length = bridge.Length or chord
		if not (length > 0) then
			error(
				string.format("MapBuildPlan: 다리 '%s' 의 길이가 0 이하다(계획 불변식 위반)", bridge.Id),
				0
			)
		end
		addProfiled(
			bridge.Id,
			roadRoot .. PATH_SEPARATOR .. "Bridges",
			bridgeAsset,
			bridge.Width,
			thickness,
			parts.BridgeTopOffset,
			profiles[bridge.Id],
			bridge.A,
			bridge.B,
			0,
			parts.CastShadowRoads,
			"Bridges",
			length
		)
	end

	-- ②b 교각(D-380): 항행 물길 위 다리의 사각 콘크리트 기둥. 윗면 = 상판 밑면, 바닥 = 물 바닥 - Embed. 레코드 Id·이름 = 교각 Id, 폴더 "Roads/Piers".
	local pierAsset = Kinds.PierAsset
	local deckThickness = if plan.Roads.Piers ~= nil and #plan.Roads.Piers > 0
		then assetOf(Assets, Kinds.BridgeAsset, "다리", "Pier").Size[2]
		else 0
	for _, pier in plan.Roads.Piers or {} do
		assetOf(Assets, pierAsset, "교각", pier.Id)
		local top = groundY + pier.Top + parts.BridgeTopOffset - deckThickness
		local bottom = groundY + pier.Bottom - parts.PierEmbed
		if not (top > bottom) then
			error(
				string.format("MapBuildPlan: 교각 '%s' 의 높이가 0 이하다(계획 불변식 위반)", pier.Id),
				0
			)
		end
		add({
			Id = pier.Id,
			Name = pier.Id,
			Folder = roadRoot .. PATH_SEPARATOR .. "Piers",
			Asset = pierAsset,
			Pos = { x = pier.x, y = (top + bottom) / HALF, z = pier.z },
			Yaw = pier.Yaw,
			Size = { x = pier.Width, y = top - bottom, z = pier.Thickness },
			Label = nil,
			Attrs = nil,
			Tags = nil,
			CanCollide = true,
			CastShadow = parts.CastShadowRoads,
		}, "Piers")
	end

	-- ③ 나무: 위치 격자(TreeGroupSize)로 묶은 폴더, 이름 "Tree%05d"(Plan.Trees 순서 번호)
	local treeRoot = folderNames.MapTrees
	local treeAsset = Kinds.TreeAsset
	assetOf(Assets, treeAsset, "나무", "Tree")
	local groupSize = parts.TreeGroupSize
	for index, tree in plan.Trees do
		local name = string.format("Tree%05d", index)
		local column = math.floor((tree.x + plan.Size / HALF) / groupSize)
		local row = math.floor((tree.z + plan.Size / HALF) / groupSize)
		add({
			Id = name,
			Name = name,
			Folder = string.format("%s%sG%d_%d", treeRoot, PATH_SEPARATOR, column, row),
			Asset = treeAsset,
			Pos = { x = tree.x, y = groundY + heightAt(tree.x, tree.z) + tree.h / HALF, z = tree.z },
			Yaw = 0,
			Size = { x = tree.d, y = tree.h, z = tree.d },
			Label = nil,
			Attrs = nil,
			Tags = nil,
			CanCollide = true,
			CastShadow = parts.CastShadowTrees,
		}, "Trees")
	end

	-- ④ 기지 구조물·패드·방공 자리·함선 소환 표식
	local baseRoot = folderNames.MapBases
	for _, base in plan.Bases do
		local folder = baseRoot .. PATH_SEPARATOR .. base.Id

		local function labelFor(spec: any, text: string): string?
			if spec.ShowLabel ~= false then
				return text
			end
			return nil
		end

		for _, structure in base.Structures do
			local assetId = kindAsset(Kinds.StructureKinds, structure.Kind, "StructureKinds", structure.Id)
			local spec = assetOf(Assets, assetId, "기지 구조물", structure.Id)
			add({
				Id = structure.Id,
				Name = stripBasePrefix(base.Id, structure.Id),
				Folder = folder,
				Asset = assetId,
				Pos = {
					x = structure.Center.x,
					y = groundY + heightAt(structure.Center.x, structure.Center.z) + structure.Size.h / HALF,
					z = structure.Center.z,
				},
				Yaw = structure.Yaw,
				Size = { x = structure.Size.w, y = structure.Size.h, z = structure.Size.d },
				Label = labelFor(spec, structure.Id),
				Attrs = { [attrNames.BaseId] = base.Id, [attrNames.StructureId] = structure.Id },
				Tags = { tagNames.BaseStructure },
				CanCollide = true,
				CastShadow = true,
			}, "Structures")
		end

		-- 패드: pad.Size(w, d) 가 있으면 가로·세로는 그것, 높이는 에셋. 없으면(방공 자리·함선 표식) 에셋 크기 그대로
		local function addPad(pad: any, assetId: string, centerY: (number, any) -> number, collide: boolean)
			local spec = assetOf(Assets, assetId, "패드", pad.Id)
			local assetSize = spec.Size
			local height = assetSize[2]
			local sizeX, sizeZ = assetSize[1], assetSize[3]
			if pad.Size ~= nil then
				sizeX, sizeZ = pad.Size.w, pad.Size.d
			end
			add({
				Id = pad.Id,
				Name = stripBasePrefix(base.Id, pad.Id),
				Folder = folder,
				Asset = assetId,
				Pos = { x = pad.Center.x, y = centerY(height, pad), z = pad.Center.z },
				Yaw = pad.Yaw,
				Size = { x = sizeX, y = height, z = sizeZ },
				Label = labelFor(spec, pad.Id),
				Attrs = { [attrNames.BaseId] = base.Id, [attrNames.PadId] = pad.Id },
				Tags = { tagNames.BasePad },
				CanCollide = collide,
				CastShadow = true,
			}, "Pads")
		end
		local function onGround(height: number, pad: any): number
			return groundY + heightAt(pad.Center.x, pad.Center.z) + height / HALF
		end
		local function onWater(height: number, _pad: any): number
			return waterY + parts.ShipMarkerRaise + height / HALF
		end
		for _, pad in base.SpawnPads do
			addPad(pad, kindAsset(Kinds.PadKinds, pad.Kind, "PadKinds", pad.Id), onGround, parts.CollidePads)
		end
		for _, pad in base.SummonPads do
			addPad(pad, kindAsset(Kinds.PadKinds, pad.Kind, "PadKinds", pad.Id), onGround, parts.CollidePads)
		end
		for _, slot in base.AntiAirSlots do
			addPad(slot, kindAsset(Kinds.PadKinds, "AntiAir", "PadKinds", slot.Id), onGround, parts.CollidePads)
		end
		for _, marker in base.ShipSpawns do
			addPad(marker, kindAsset(Kinds.PadKinds, "Ship", "PadKinds", marker.Id), onWater, parts.CollideShipMarkers)
		end
	end

	-- ⑤ 폴더: 루트 4개는 항상, 그 아래는 레코드가 있는 폴더만. 부모 먼저, 같은 부모 안에서 이름 오름차순(깊이 우선)
	local ROOT = "" -- 가상 최상위(Workspace.Map)
	local children: { [string]: { string } } = { [ROOT] = {} }
	local known: { [string]: boolean } = {}
	local function declare(path: string)
		if known[path] then
			return
		end
		known[path] = true
		children[path] = {}
		local parent = string.match(path, "^(.*)" .. PATH_SEPARATOR .. "[^" .. PATH_SEPARATOR .. "]+$")
		if parent == nil then
			parent = ROOT
		else
			declare(parent)
		end
		table.insert(children[parent], path)
	end
	for _, rootName in { folderNames.MapBuildings, folderNames.MapRoads, folderNames.MapTrees, folderNames.MapBases } do
		declare(rootName)
	end
	for path in byFolder do
		declare(path)
	end

	local folders: { string } = {}
	local ordered: { PartRecord } = table.create(#records)
	local maxPerFolder = 0
	local function visit(path: string)
		table.insert(folders, path)
		local list = byFolder[path]
		if list ~= nil then
			table.sort(list, function(a, b)
				return a.Id < b.Id
			end)
			table.move(list, 1, #list, #ordered + 1, ordered)
			maxPerFolder = math.max(maxPerFolder, #list)
		end
		local subs = children[path]
		table.sort(subs)
		for _, sub in subs do
			visit(sub)
		end
	end
	local roots = children[ROOT]
	table.sort(roots)
	for _, root in roots do
		visit(root)
	end

	return {
		PlanHash = plan.Hash,
		Folders = folders,
		Records = ordered,
		Stats = {
			Parts = #ordered,
			Folders = #folders,
			MaxPerFolder = maxPerFolder,
			ByGroup = groupCounts,
		},
	}
end

return MapBuildPlan
