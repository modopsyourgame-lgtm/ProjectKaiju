--!strict
-- [Roblox · 서버 도우미] SiteBuilder: 맵 계획(plan.Buildings·plan.Bases[].Structures)에서 파괴 사이트 장부를 만든다. 계약: docs/stages/stage-9a.md §3.7(사이트)·§3.10, 결정 D-219·D-220·D-225.
-- 서비스가 아니라 DestructionService 가 require 하는 도우미 모듈이다. 10단계(건설·민간)가 사이트를 더 등록하려면 이 모듈을 확장한다(§8).
--
-- 하는 일
--   · 사이트 = 건물 하나(일반, Id = Building.Id, 프록시 = Tag.MapBuilding + Attr.BuildingId 파트) 또는 기지 구조물 하나(Id = Structure.Id, 프록시 = Tag.BaseStructure + Attr.StructureId 파트).
--   · manifest 출처는 Data/BuildingModels 가 정한다. Generated 면 specOfBuilding/specOfStructure → generateBox(크기별로 BuildingManifest.signature 로 한 번만 만들어 index 와 함께 캐시),
--     Model 이면 PieceFactory.loadManifest(실패하면 Generated 로 폴백, 모델당 한 번만 읽는다 — 실패도 캐시). 폴백한 사이트 수를 Fallbacks 로 돌려준다.
--   · 사이트 경계(SpatialGrid 등록) = worldBoundsXZ(pose, manifest.Size). Pose = { X = Center.x, Y = 그 건물 중심 자리의 지면 윗면(groundYAt(Center)), Z = Center.z, Yaw }.
--   · 프록시가 없는 사이트가 있으면 경고를 한 번만 남긴다(사이트는 만든다 — 숨길 프록시가 없을 뿐이다).
--   · 레코드가 이상해서 만들지 못한 사이트는 경고 후 건너뛴다(나머지는 계속).
-- 캐시는 build 한 번 동안만 산다(모델·설정이 바뀐 뒤 다시 만들면 새로 읽는다).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local BuildingModels = require(Shared:WaitForChild("Data"):WaitForChild("BuildingModels"))
local Logic = Shared:WaitForChild("Logic")
local BuildingManifest = require(Logic:WaitForChild("BuildingManifest"))
local Support = require(Logic:WaitForChild("Support"))
local SpatialGrid = require(Logic:WaitForChild("SpatialGrid"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

local SiteBuilder = {}

export type State = "Intact" | "Fracturing" | "Fractured"

export type Site = {
	Id: string,
	Kind: string,
	IsBase: boolean,
	BaseId: string?,
	Proxy: BasePart?,
	Pose: BuildingManifest.Pose,
	Manifest: BuildingManifest.Manifest,
	Index: BuildingManifest.Index,
	Source: string, -- "Generated" | "Model"
	ModelName: string?,
	Template: Instance?, -- Source = "Model" 일 때 조각 파트가 들어 있는 모델
	Bounds: SpatialGrid.Bounds,
	-- 아래는 서비스가 바꾸는 동적 상태
	State: State,
	Alive: Support.Alive?, -- nil = 분할 전(전부 서 있음)
	Epoch: number, -- 복구할 때마다 올라간다(진행 중인 분할·삭제 작업이 낡았는지 보는 토큰)
	PairedPieces: number, -- 생성된 격자의 앞쪽 조각을 위아래로 짝지은 범위(실제 모델은 0)
	Parts: { [number]: BasePart }, -- 조각 하나 또는 위아래 쌍의 아래 번호 → 파트
	Folder: Instance?, -- Workspace.BuildingPieces/<Id>
	TargetRatio: number?, -- 기지 구조물: 이어서 처리할 HP 비율(forHpRatio 의 More)
	TargetImpact: Vector3?,
	ProxyState: { [string]: any }?, -- PieceFactory.hideProxy 가 보관한 프록시 원래 값
}

export type Result = {
	Sites: { [string]: Site },
	Order: { Site }, -- 계획 순서(건물 → 기지 구조물)
	Grid: SpatialGrid.Grid,
	Missing: number, -- 프록시를 찾지 못한 사이트 수
	Fallbacks: number, -- 실제 모델을 쓰려다 플레이스홀더로 폴백한 사이트 수
	Skipped: number, -- 레코드가 이상해서 만들지 못한 사이트 수
}

type Cached = { Manifest: BuildingManifest.Manifest, Index: BuildingManifest.Index }

local LOG_TAG = "Destruction"
local STATE_INTACT: State = "Intact"
local SOURCE_GENERATED: string = BuildingModels.Sources.Generated
local SOURCE_MODEL: string = BuildingModels.Sources.Model

-- 태그가 붙은 BasePart 를 속성 값(Id)으로 모은다. 같은 Id 가 둘이면 먼저 찾은 것.
local function collectProxies(tag: string, attribute: string): { [string]: BasePart }
	local byId: { [string]: BasePart } = {}
	for _, instance in CollectionService:GetTagged(tag) do
		if instance:IsA("BasePart") then
			local id = instance:GetAttribute(attribute)
			if type(id) == "string" and byId[id] == nil then
				byId[id] = instance
			end
		end
	end
	return byId
end

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- groundYAt(x, z) = 그 자리의 지면 월드 Y(MapService.getGroundYAt). 건물·구조물마다 자기 중심의 지면에서 조각을 만든다(D-377 2단계: 지면은 평평하지 않다).
function SiteBuilder.build(plan: any, groundYAt: (x: number, z: number) -> number, factory: any): Result
	local result: Result = {
		Sites = {},
		Order = {},
		Grid = SpatialGrid.new(Config.Destruction.Index.CellSize),
		Missing = 0,
		Fallbacks = 0,
		Skipped = 0,
	}
	local generated: { [string]: Cached } = {} -- signature → manifest·index
	local models: { [string]: Cached | false } = {} -- 모델 이름 → manifest·index(실패 = false)

	local function cacheGenerated(spec: BuildingManifest.GridSpec): Cached
		local key = BuildingManifest.signature(spec)
		local cached = generated[key]
		if cached == nil then
			local manifest = BuildingManifest.generateBox(Config.Destruction.Grid, spec)
			cached = { Manifest = manifest, Index = BuildingManifest.index(manifest) }
			generated[key] = cached
		end
		return cached
	end

	local function cacheModel(modelName: string): Cached?
		local cached = models[modelName]
		if cached == nil then
			local manifest = factory.loadManifest(modelName)
			if manifest == nil then
				cached = false
			else
				cached = { Manifest = manifest, Index = BuildingManifest.index(manifest) }
			end
			models[modelName] = cached
		end
		if cached == false then
			return nil
		end
		return cached
	end

	-- 종류가 가리키는 출처(Data/BuildingModels)에서 manifest 를 얻는다. 반환: (캐시, 출처, 모델 이름?)
	local function manifestFor(registry: any, kind: string, spec: BuildingManifest.GridSpec): (Cached, string, string?)
		local entry = if type(registry) == "table" then registry[kind] else nil
		if type(entry) == "table" and entry.Source == SOURCE_MODEL and type(entry.ModelName) == "string" then
			local cached = cacheModel(entry.ModelName)
			if cached ~= nil then
				return cached, SOURCE_MODEL, entry.ModelName
			end
			result.Fallbacks += 1
		end
		return cacheGenerated(spec), SOURCE_GENERATED, nil
	end

	local function addSite(
		id: string,
		kind: string,
		baseId: string?,
		center: { x: number, z: number },
		yaw: number,
		proxy: BasePart?,
		cached: Cached,
		source: string,
		modelName: string?
	)
		if result.Sites[id] ~= nil then
			Log.warn(LOG_TAG, "사이트 Id '%s' 가 겹친다: 뒤의 것을 건너뛴다", id)
			result.Skipped += 1
			return
		end
		if not (isFinite(center.x) and isFinite(center.z) and isFinite(yaw)) then
			Log.warn(LOG_TAG, "사이트 '%s' 의 위치가 유한하지 않다: 건너뛴다", id)
			result.Skipped += 1
			return
		end
		local groundY = groundYAt(center.x, center.z)
		if not isFinite(groundY) then
			Log.warn(LOG_TAG, "사이트 '%s' 자리의 지면 높이가 유한하지 않다: 건너뛴다", id)
			result.Skipped += 1
			return
		end
		local pose: BuildingManifest.Pose = { X = center.x, Y = groundY, Z = center.z, Yaw = yaw }
		local bounds = BuildingManifest.worldBoundsXZ(pose, cached.Manifest.Size)
		SpatialGrid.insert(result.Grid, id, bounds.MinX, bounds.MinZ, bounds.MaxX, bounds.MaxZ)
		if proxy == nil then
			result.Missing += 1
		end
		local site: Site = {
			Id = id,
			Kind = kind,
			IsBase = baseId ~= nil,
			BaseId = baseId,
			Proxy = proxy,
			Pose = pose,
			Manifest = cached.Manifest,
			Index = cached.Index,
			Source = source,
			ModelName = modelName,
			Template = if modelName ~= nil then factory.findModel(modelName) else nil,
			Bounds = SpatialGrid.boundsOf(result.Grid, id) :: SpatialGrid.Bounds,
			State = STATE_INTACT,
			Alive = nil,
			Epoch = 0,
			PairedPieces = if source == SOURCE_GENERATED
				then BuildingManifest.pairedPieceCount(
					Config.Destruction.Fracture.MaxMergedPartHeight,
					cached.Index.Count,
					cached.Manifest.Floors,
					cached.Manifest.FloorHeight
				)
				else 0,
			Parts = {},
			Folder = nil,
			TargetRatio = nil,
			TargetImpact = nil,
			ProxyState = nil,
		}
		result.Sites[id] = site
		table.insert(result.Order, site)
	end

	local buildingProxies = collectProxies(Names.Tag.MapBuilding, Names.Attr.BuildingId)
	local structureProxies = collectProxies(Names.Tag.BaseStructure, Names.Attr.StructureId)

	if type(plan) == "table" and type(plan.Buildings) == "table" then
		for _, building in plan.Buildings do
			local ok, err = pcall(function()
				local cached, source, modelName =
					manifestFor(BuildingModels.Buildings, building.Kind, BuildingManifest.specOfBuilding(building))
				addSite(
					building.Id,
					building.Kind,
					nil,
					building.Center,
					building.Yaw,
					buildingProxies[building.Id],
					cached,
					source,
					modelName
				)
			end)
			if not ok then
				Log.warn(
					LOG_TAG,
					"건물 '%s' 사이트를 만들지 못했다: %s",
					tostring(building.Id),
					tostring(err)
				)
				result.Skipped += 1
			end
		end
	end
	if type(plan) == "table" and type(plan.Bases) == "table" then
		for _, base in plan.Bases do
			for _, structure in base.Structures do
				local ok, err = pcall(function()
					local cached, source, modelName = manifestFor(
						BuildingModels.Structures,
						structure.Kind,
						BuildingManifest.specOfStructure(Config.Destruction.Grid, structure)
					)
					addSite(
						structure.Id,
						structure.Kind,
						base.Id,
						structure.Center,
						structure.Yaw,
						structureProxies[structure.Id],
						cached,
						source,
						modelName
					)
				end)
				if not ok then
					Log.warn(
						LOG_TAG,
						"구조물 '%s' 사이트를 만들지 못했다: %s",
						tostring(structure.Id),
						tostring(err)
					)
					result.Skipped += 1
				end
			end
		end
	end

	if result.Missing > 0 then
		Log.warn(
			LOG_TAG,
			"프록시 파트를 찾지 못한 사이트가 %d 개 있다(조각은 만들지만 숨길 프록시가 없다)",
			result.Missing
		)
	end
	return result
end

return SiteBuilder
