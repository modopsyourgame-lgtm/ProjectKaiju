--!strict
-- [Roblox · 서버 도우미] TerrainPhase: 지형 단계(계획 → 지형 연산 목록 → Terrain 쓰기)와 "미리 구운 지형" 판정. 서비스가 아니라 도우미 모듈이다.
-- 같은 코드를 두 곳이 쓴다: ① MapService(서버 시작 때 구운 지형이 없을 때만 도는 대비 경로, D-406) ② 굽기 플러그인(tools/map/bake, Studio 편집 모드에서 한 번 만들어 장소 파일에 저장).
-- 규칙(어디를 어떤 재질로 채울지)은 Logic/TerrainPlan 이 정하고, 쓰기는 TerrainWriter 가 한다. 여기서는 둘을 잇고 시간을 나눠 재고 "구운 지형 열쇠"를 다룬다.
--
-- 구운 지형 열쇠(Attr.TerrainBakeKey) = PlanHash.of({ Plan = plan.Hash, Terrain = Config.MapBuild.Terrain }) — 계획이 같아도 지형 설정(눈선·재질·타일 크기 …)이 바뀌면 열쇠가 바뀐다.
-- 장소 파일에 든 열쇠와 이번 열쇠가 같고 Terrain 이 비어 있지 않을 때만 지형 쓰기를 건너뛴다(MapService).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapKit = require(Shared:WaitForChild("MapKit"))
local Logic = Shared:WaitForChild("Logic")
local TerrainPlan = require(Logic:WaitForChild("TerrainPlan"))
local TerrainBake = require(Logic:WaitForChild("TerrainBake"))
local MapHeight = require(Logic:WaitForChild("MapHeight"))

local TerrainWriter = require(script.Parent:WaitForChild("TerrainWriter"))

local TerrainPhase = {}

export type Stats = {
	Seconds: number, -- 연산 목록 만들기 + 쓰기 전체
	BuildSeconds: number, -- TerrainPlan.build(연산 목록)
	ApplySeconds: number, -- TerrainWriter.apply(Clear + 연산 적용)
	Ops: number,
	Blocks: number,
	VoxelChunks: number,
	VoxelCells: number,
	SlowestSeconds: number,
}

-- 이 계획·이 지형 설정의 구운 지형 열쇠(16자리 16진 문자열).
function TerrainPhase.bakeKey(config: any, plan: any): string
	return TerrainBake.key(MapKit.PlanHash, plan.Hash, config.MapBuild.Terrain, TerrainBake.deepSeaX(config.Map))
end

-- 구운 지형이 이번 계획·설정과 맞고 Terrain 이 비어 있지 않은가. env 는 { workspace, Names, Config, plan }.
function TerrainPhase.bakedMatches(env: any): boolean
	local workspace = env.workspace
	local expected = TerrainPhase.bakeKey(env.Config, env.plan)
	return workspace:GetAttribute(env.Names.Attr.TerrainBakeKey) == expected
		and workspace:GetAttribute(env.Names.Attr.MapPlanHash) == env.plan.Hash
		and not TerrainWriter.isEmpty({ workspace = workspace })
end

-- 지형을 만든다(Clear → 연산 적용). env = { workspace, Config, Names, Log, Slicer, Progress, Verbose, plan, Step }.
--   Step: 연산 목록을 만드는 동안 호출하는 양보 함수(시간 분할). Slicer·Progress 는 TerrainWriter 가 쓴다.
-- 끝나면 Workspace 에 Attr.MapPlanHash·Attr.TerrainBakeKey 를 쓴다(장소 파일에 저장하면 "구운 지형"이 된다).
function TerrainPhase.run(env: any): Stats
	local config = env.Config
	local buildConfig = config.MapBuild
	local plan = env.plan
	local workspace = env.workspace
	local names = env.Names
	local kit = TerrainBake.kit({ Coast = MapKit.Coast, River = MapKit.River, MapHeight = MapHeight }, config.Map)

	workspace:SetAttribute(names.Attr.MapPlanHash, nil) -- 도중에 실패한 지형을 "맞는 지형"으로 오인하지 않게 먼저 지운다
	workspace:SetAttribute(names.Attr.TerrainBakeKey, nil)

	local startedAt = os.clock()
	local terrainResult = TerrainPlan.build(buildConfig.Terrain, plan, kit, env.Step)
	local buildSeconds = os.clock() - startedAt

	local applyStartedAt = os.clock()
	local writerEnv = {
		workspace = workspace,
		Config = config,
		Log = env.Log,
		Slicer = env.Slicer,
		Verbose = env.Verbose,
		RoleMaterials = {
			[TerrainPlan.Role.Air] = "Air",
			[TerrainPlan.Role.Land] = buildConfig.Terrain.LandMaterial,
			[TerrainPlan.Role.Bed] = buildConfig.Terrain.BedMaterial,
			[TerrainPlan.Role.Water] = "Water",
			[TerrainPlan.Role.Snow] = buildConfig.Terrain.SnowMaterial or buildConfig.Terrain.LandMaterial, -- D-405: 눈선 위 육지
			[TerrainPlan.Role.DeepBed] = buildConfig.Terrain.DeepSeaBedMaterial or buildConfig.Terrain.BedMaterial, -- D-408: 심해 바닥
		},
		Progress = env.Progress,
		ChunkData = function(op: any)
			return TerrainPlan.chunkData(buildConfig.Terrain, plan, kit, op)
		end,
	}
	local written = TerrainWriter.apply(writerEnv, terrainResult)
	local applySeconds = os.clock() - applyStartedAt

	workspace:SetAttribute(names.Attr.TerrainBakeKey, TerrainPhase.bakeKey(config, plan))
	return {
		Seconds = os.clock() - startedAt,
		BuildSeconds = buildSeconds,
		ApplySeconds = applySeconds,
		Ops = written.Ops,
		Blocks = written.Blocks,
		VoxelChunks = written.VoxelChunks,
		VoxelCells = written.VoxelCells,
		SlowestSeconds = written.SlowestSeconds,
	}
end

return TerrainPhase
