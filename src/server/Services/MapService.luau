--!strict
-- [Roblox · 서버] MapService: 3a 계획(순수)을 Roblox 세계로 옮기는 수명주기. 계약: docs/stages/stage-3b.md §3.6, 결정 D-070·D-073·D-076.
--
-- 이 파일은 얇은 연결부다. 무엇을 어디에 만들지는 순수 모듈(MapPlan · TerrainPlan · MapBuildPlan · SpawnRules · MapProgress · TimeSlicer)이 정하고,
-- 실제 Terrain·인스턴스 호출은 src/server/Map/{TerrainWriter, MapBuilder} 가 한다. 여기서는 순서·게이트·공급자·Attribute·로그·실패 처리만 맡는다.
--
-- 흐름(Start 의 별도 스레드, 단계마다 시간 분할 + 진행률 게시)
--   Plan      MapPlan.build(Config.Map, MapKit)                        → plan(깊게 얼림)
--   Terrain   TerrainPlan.build → TerrainWriter.apply                  (Debug.MapSkipTerrain / SkipTerrainIfHashMatches 면 건너뜀)
--   Instances MapBuildPlan.build → MapBuilder.build                    (Debug.MapSkipInstances 면 건너뜀)
--   Finish    스폰 공급자 등록 → SpawnService.removeTempPads → Attr MapPlanHash → MapReady → MapProgress 1 → 게이트 열기 → Ready:Fire(true)
--             ↑ 이 순서는 계약이다: 공급자가 있기 전에 패드를 지우면 허공 스폰이 된다(D-025).
--
-- 준비 완료 게이트: Init 에서 SpawnService.holdSpawns(열쇠)로 닫고(대기 금지) 성공·실패 어느 쪽이든 끝나면 연다. 실패하면 Attr.MapFailed(단계 이름),
--   임시 패드 유지(공급자는 등록하지 않는다), 게이트 열림, Ready(false) 로 게임이 멈추지 않게 한다.
--
-- 실행 토큰(runId): Start 마다 증가한다. 모든 단계 경계와 시간 분할 양보 직후에 같은 값인지 확인해서, 워치독이 실패 처리한 뒤나 다시 Start 한 뒤에
--   늦게 깨어나는 낡은 파이프라인이 Attribute·공급자·게이트·패드·Ready 에 아무것도 하지 않고 조용히 끝나게 한다(STALE 표식을 error 로 던져 빠져나온다).
--
-- Priority 35: SpawnService(30) 뒤. SpawnService.Start 는 yield 없이 끝나므로 임시 패드가 먼저 만들어져 있다. 서비스끼리 require 하지 않는다(ctx.Services).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Assets = require(Shared:WaitForChild("Assets"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local MapKit = require(Shared:WaitForChild("MapKit"))
local FactionsData = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local MapKinds = require(Shared:WaitForChild("Data"):WaitForChild("MapKinds"))
local MapAssets = require(Shared:WaitForChild("Assets"):WaitForChild("Map"))
local Logic = Shared:WaitForChild("Logic")
local MapPlan = require(Logic:WaitForChild("MapPlan"))
local TerrainPlan = require(Logic:WaitForChild("TerrainPlan"))
local MapBuildPlan = require(Logic:WaitForChild("MapBuildPlan"))
local SpawnRules = require(Logic:WaitForChild("SpawnRules"))
local SpawnPlan = require(Logic:WaitForChild("SpawnPlan"))
local NavMask = require(Logic:WaitForChild("NavMask"))
local MapHeight = require(Logic:WaitForChild("MapHeight"))
local MapProgress = require(Logic:WaitForChild("MapProgress"))
local TimeSlicer = require(Logic:WaitForChild("TimeSlicer"))
local Util = Shared:WaitForChild("Util")
local Log = require(Util:WaitForChild("Log"))
local Placeholder = require(Util:WaitForChild("Placeholder"))
local Rng = require(Util:WaitForChild("Rng"))
local Signal = require(Util:WaitForChild("Signal"))
local TableUtil = require(Util:WaitForChild("TableUtil"))

-- 서비스가 아닌 도우미 모듈(src/server/Map). 서버 폴더(Services 의 부모) 아래에 있다.
local MapFolder = script.Parent.Parent:WaitForChild("Map")
local MapBuilder = require(MapFolder:WaitForChild("MapBuilder"))
local TerrainWriter = require(MapFolder:WaitForChild("TerrainWriter"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

export type Report = {
	Phases: {
		Plan: { Seconds: number },
		Terrain: {
			Seconds: number,
			Ops: number,
			Blocks: number,
			VoxelChunks: number,
			VoxelCells: number,
			SlowestSeconds: number,
		},
		Instances: { Seconds: number, Parts: number, Folders: number },
		Finish: { Seconds: number },
	},
	TotalSeconds: number,
	PlanHash: string,
}

local LOG_TAG = "Map"
local STALE = {} -- 낡은 실행이 스스로 빠져나오려고 던지는 표식(오류가 아니다)

local MapService = {}
MapService.Name = "MapService"
MapService.Priority = 35

-- :Connect(function(ok: boolean) end) — 맵 생성이 성공·실패로 끝날 때마다 한 번(다시 만들면 또). 모듈 로드 시점에 만들어 두므로 Init 에서 바로 연결해도 된다.
MapService.Ready = Signal.new()

-- 상태. 한 번에 하나의 실행만 유효하다(runId).
local spawnService: any = nil
local runId = 0
local running = false
local ready = false
local failedPhase: string? = nil
local currentPlan: any = nil
local spawnState: any = nil
local spawnRng: any = nil
local report: Report? = nil
local providerRemovers: { () -> () } = {}
local watchdog: thread? = nil

----------------------------------------------------------------------
-- 공개 조회
----------------------------------------------------------------------

function MapService.isReady(): boolean
	return ready
end

function MapService.hasFailed(): boolean
	return failedPhase ~= nil
end

-- 읽기 전용(깊게 얼림). 계획 생성 전이거나 계획 단계가 실패했으면 nil.
function MapService.getPlan(): any
	return currentPlan
end

function MapService.getBase(baseId: string): any
	if currentPlan == nil then
		return nil
	end
	for _, base in currentPlan.Bases do
		if base.Id == baseId then
			return base
		end
	end
	return nil
end

function MapService.getGroundY(): number
	if currentPlan ~= nil then
		return currentPlan.GroundY
	end
	return Config.Map.GroundY
end

-- 높이 격자(Plan.Terrain.Height, D-377 2단계). 계획이 없거나 격자가 없으면 nil.
function MapService.getHeightGrid(): any
	if currentPlan ~= nil and currentPlan.Terrain ~= nil then
		return currentPlan.Terrain.Height
	end
	return nil
end

-- (x, z) 의 육지 지면 월드 Y(= GroundY + 높이 격자 값). 계획이 없으면 Config.Map.GroundY. 물 위에서는 "그 자리가 육지였다면"의 값이라 수면은 getWaterY 를 쓴다.
function MapService.getGroundYAt(x: number, z: number): number
	if currentPlan == nil then
		return Config.Map.GroundY
	end
	local grid = if currentPlan.Terrain ~= nil then currentPlan.Terrain.Height else nil
	if grid == nil then
		return currentPlan.GroundY
	end
	return currentPlan.GroundY + MapHeight.at(grid, x, z)
end

function MapService.getWaterY(): number
	if currentPlan ~= nil then
		return currentPlan.WaterY
	end
	return Config.Map.GroundY - Config.Map.WaterDrop
end

-- (x, z) 의 물 격자 클래스(0 육지, 1 바다, 2 항행 가능 강, 3 항행 불가 강). 계획이 없으면 nil.
function MapService.waterClassAt(x: number, z: number): number?
	if currentPlan == nil then
		return nil
	end
	return NavMask.classAt(currentPlan.Terrain.Water, x, z)
end

-- (x, z) 에서 해안선까지 거리(바다 칸에서 의미가 있다). 계획이 없으면 nil.
function MapService.shoreDistanceAt(x: number, z: number): number?
	if currentPlan == nil then
		return nil
	end
	return MapKit.Coast.distanceToShore(currentPlan.Terrain.Coast, x, z)
end

-- 계획이 없으면 false.
function MapService.isNavigable(x: number, z: number): boolean
	if currentPlan == nil then
		return false
	end
	return NavMask.isNavigable(currentPlan, x, z)
end

-- 진영의 스폰 위치(Pose). 계획이 없으면 nil. 계획이 있으면 항상 유한한 Pose(후보가 없으면 SpawnRules 가 폴백 위치를 돌려준다).
function MapService.pickSpawn(faction: string): any
	if currentPlan == nil or spawnState == nil or spawnRng == nil then
		return nil
	end
	-- 지면 높이 = 그 점의 높이 격자 값(D-377 2단계): 기지(평탄지 8~176)·산지 가장자리 괴수 점도 땅에 묻히지 않게 점마다 높이를 읽는다
	local pose, source = SpawnRules.pick(
		{ SpawnPlan = SpawnPlan, GroundYAt = MapService.getGroundYAt },
		Config.MapBuild.Spawn,
		Config.Spawn.SpawnHeightOffset,
		currentPlan,
		faction,
		spawnState,
		spawnRng
	)
	if source ~= "Plan" then
		Log.warn(
			LOG_TAG,
			"%s 스폰 위치가 계획 점이 아니라 %s 로 정해졌다(후보 점이 없거나 값이 유효하지 않다)",
			faction,
			source
		)
	end
	return pose
end

-- 단계별 소요 시간·연산·파트 수(13단계 성능 보고의 입력). 아직 끝나지 않았으면 nil.
function MapService.getReport(): Report?
	return report
end

----------------------------------------------------------------------
-- 실행 보조
----------------------------------------------------------------------

local function checkRun(run: number)
	if run ~= runId then
		error(STALE, 0)
	end
end

local function removeProviders()
	local removers = providerRemovers
	providerRemovers = {}
	for _, remove in removers do
		remove()
	end
end

local function cancelWatchdog()
	local thread = watchdog
	watchdog = nil
	if thread ~= nil and thread ~= coroutine.running() then
		task.cancel(thread)
	end
end

-- 스폰 공급자: 그 진영이 스폰할 때마다 계획에서 위치를 골라 CFrame 으로 돌려준다. pickSpawn 이 계획이 있을 때 항상 Pose 를 주므로 nil 을 돌려주지 않는다.
local function makeProvider(faction: string): (player: Player) -> CFrame?
	return function(_player: Player): CFrame?
		local pose = MapService.pickSpawn(faction)
		if pose == nil then
			return nil
		end
		return CFrame.new(pose.x, pose.y, pose.z) * CFrame.Angles(0, math.rad(pose.Yaw), 0)
	end
end

-- 실패 종료. 이미 낡은 실행이면 아무것도 하지 않는다. invalidate = true(워치독)면 먼저 runId 를 올려 진행 중인 파이프라인이 다음 확인 시점에 조용히 끝나게 한다.
local function failRun(run: number, phase: string, err: any, invalidate: boolean)
	if run ~= runId then
		return
	end
	if invalidate then
		runId += 1
	end
	running = false
	ready = false
	failedPhase = phase
	cancelWatchdog()
	Log.error(LOG_TAG, "맵 생성 실패(단계 %s): %s", phase, tostring(err))
	removeProviders() -- 이미 등록했다면 해제한다(공급자 없이 임시 패드로 돌아간다)
	workspace:SetAttribute(Names.Attr.MapReady, false)
	workspace:SetAttribute(Names.Attr.MapFailed, phase)
	workspace:SetAttribute(Names.Attr.MapProgress, 1)
	spawnService.releaseSpawns(Config.MapBuild.Run.SpawnGateKey) -- 게임이 멈추지 않게 연다(임시 패드가 남아 있다)
	MapService.Ready:Fire(false)
end

----------------------------------------------------------------------
-- 파이프라인
----------------------------------------------------------------------

local function newSlicer(run: number): any
	return TimeSlicer.new({
		Budget = Config.MapBuild.Run.SliceBudgetSeconds,
		Clock = os.clock,
		Yield = function()
			task.wait()
			checkRun(run) -- 양보 직후: 그 사이 실패 처리·재시작이 있었다면 조용히 끝낸다
		end,
		MaxStepsPerSlice = Config.MapBuild.Parts.MaxPartsPerSlice,
	})
end

local function runPipeline(run: number, setPhase: (string) -> ())
	local buildConfig = Config.MapBuild
	local runConfig = buildConfig.Run
	local debugConfig = Config.Debug
	local verbose = debugConfig.MapLogVerbose
	local logTimes = runConfig.LogPhaseTimes
	local slicer = newSlicer(run)
	local tracker = MapProgress.new(buildConfig.Progress.Weights)
	local startedAt = os.clock()

	local function publishProgress()
		if run ~= runId then
			return
		end
		local now = os.clock()
		if MapProgress.shouldPublish(tracker, now, runConfig.ProgressPublishInterval) then
			workspace:SetAttribute(Names.Attr.MapProgress, MapProgress.value(tracker))
			MapProgress.markPublished(tracker, now)
		end
	end
	local function setProgress(phase: string, done: number, total: number)
		MapProgress.set(tracker, phase, done, total)
		publishProgress()
	end
	local function finishPhase(phase: string)
		MapProgress.finish(tracker, phase)
		publishProgress()
	end
	local function step()
		slicer:step()
	end

	local phaseReport: any = {
		Plan = { Seconds = 0 },
		Terrain = { Seconds = 0, Ops = 0, Blocks = 0, VoxelChunks = 0, VoxelCells = 0, SlowestSeconds = 0 },
		Instances = { Seconds = 0, Parts = 0, Folders = 0 },
		Finish = { Seconds = 0 },
	}

	----- Plan -----
	setPhase("Plan")
	local phaseStart = os.clock()
	local planSteps = 0
	local built = MapPlan.build(Config.Map, {
		Kit = MapKit,
		Yield = step,
		Validate = runConfig.ValidatePlan,
		Progress = function(label: string)
			planSteps += 1
			setProgress("Plan", planSteps, planSteps + 1) -- 단계 수를 모르므로 시작한 단계 수 / (시작한 단계 수 + 1) 로 0 에 가깝게 점근한다(단조)
			if verbose then
				Log.debug(LOG_TAG, "계획: %s", label)
			end
		end,
	})
	checkRun(run)
	local plan = TableUtil.deepFreeze(built)
	currentPlan = plan
	spawnState = SpawnPlan.newState()
	spawnRng = Rng.new(math.floor(Random.new():NextNumber() * 4294967296)) -- 런타임 전용 난수(계획 결정성과 무관)
	finishPhase("Plan")
	phaseReport.Plan.Seconds = os.clock() - phaseStart
	if logTimes then
		Log.info(LOG_TAG, "계획 완료: %.2f초 (해시 %s)", phaseReport.Plan.Seconds, plan.Hash)
	end
	slicer:yieldNow()

	----- Terrain -----
	setPhase("Terrain")
	phaseStart = os.clock()
	local terrainEnv = {
		workspace = workspace,
		Config = Config,
		Log = Log,
		Slicer = slicer,
		Verbose = verbose,
		RoleMaterials = {
			[TerrainPlan.Role.Air] = "Air",
			[TerrainPlan.Role.Land] = buildConfig.Terrain.LandMaterial,
			[TerrainPlan.Role.Bed] = buildConfig.Terrain.BedMaterial,
			[TerrainPlan.Role.Water] = "Water",
			[TerrainPlan.Role.Snow] = buildConfig.Terrain.SnowMaterial or buildConfig.Terrain.LandMaterial, -- D-405: 눈선 위 육지
		},
		Progress = function(done: number, total: number)
			setProgress("Terrain", done, total)
		end,
		ChunkData = function(op: any)
			return TerrainPlan.chunkData(
				buildConfig.Terrain,
				plan,
				{ Coast = MapKit.Coast, River = MapKit.River, MapHeight = MapHeight },
				op
			)
		end,
	}
	if debugConfig.MapSkipTerrain then
		Log.info(LOG_TAG, "지형 단계 건너뜀(Config.Debug.MapSkipTerrain)")
	elseif
		runConfig.SkipTerrainIfHashMatches
		and workspace:GetAttribute(Names.Attr.MapPlanHash) == plan.Hash
		and not TerrainWriter.isEmpty(terrainEnv)
	then
		Log.info(
			LOG_TAG,
			"지형 단계 건너뜀(계획 해시 %s 가 같고 Terrain 이 비어 있지 않다)",
			plan.Hash
		)
	else
		workspace:SetAttribute(Names.Attr.MapPlanHash, nil) -- 도중에 실패한 지형을 "맞는 지형"으로 오인하지 않게 먼저 지운다
		local terrainResult = TerrainPlan.build(
			buildConfig.Terrain,
			plan,
			{ Coast = MapKit.Coast, River = MapKit.River, MapHeight = MapHeight },
			step
		)
		checkRun(run)
		local stats = TerrainWriter.apply(terrainEnv, terrainResult)
		checkRun(run)
		local terrainReport = phaseReport.Terrain
		terrainReport.Ops = stats.Ops
		terrainReport.Blocks = stats.Blocks
		terrainReport.VoxelChunks = stats.VoxelChunks
		terrainReport.VoxelCells = stats.VoxelCells
		terrainReport.SlowestSeconds = stats.SlowestSeconds
	end
	finishPhase("Terrain")
	phaseReport.Terrain.Seconds = os.clock() - phaseStart
	if logTimes then
		local terrainReport = phaseReport.Terrain
		Log.info(
			LOG_TAG,
			"지형 완료: %.2f초 (연산 %d개: Block %d, Voxels %d·칸 %d, 가장 느린 연산 %.2f초)",
			terrainReport.Seconds,
			terrainReport.Ops,
			terrainReport.Blocks,
			terrainReport.VoxelChunks,
			terrainReport.VoxelCells,
			terrainReport.SlowestSeconds
		)
	end
	slicer:yieldNow()

	----- Instances -----
	setPhase("Instances")
	phaseStart = os.clock()
	if debugConfig.MapSkipInstances then
		Log.info(LOG_TAG, "인스턴스 단계 건너뜀(Config.Debug.MapSkipInstances)")
	else
		local buildResult = MapBuildPlan.build(
			buildConfig,
			plan,
			{ Kinds = MapKinds, Assets = MapAssets, Names = Names, MapHeight = MapHeight },
			step
		)
		checkRun(run)
		local stats = MapBuilder.build({
			workspace = workspace,
			Config = Config,
			Names = Names,
			Assets = Assets,
			ModelFactory = ModelFactory,
			Placeholder = Placeholder,
			CollectionService = CollectionService,
			Slicer = slicer,
			Verbose = verbose,
			Log = Log,
			Progress = function(done: number, total: number)
				setProgress("Instances", done, total)
			end,
		}, buildResult)
		checkRun(run)
		phaseReport.Instances.Parts = stats.Parts
		phaseReport.Instances.Folders = stats.Folders
	end
	finishPhase("Instances")
	phaseReport.Instances.Seconds = os.clock() - phaseStart
	if logTimes then
		Log.info(
			LOG_TAG,
			"인스턴스 완료: %.2f초 (파트 %d개, 폴더 %d개)",
			phaseReport.Instances.Seconds,
			phaseReport.Instances.Parts,
			phaseReport.Instances.Folders
		)
	end
	slicer:yieldNow()

	----- Finish -----
	-- 이 줄들의 순서는 계약이다: 공급자 등록 → 임시 패드 제거 → 속성 → 게이트 열기 → Ready.
	setPhase("Finish")
	phaseStart = os.clock()
	for _, faction in FactionsData.List do
		table.insert(providerRemovers, spawnService.registerSpawnProvider(faction, makeProvider(faction)))
	end
	spawnService.removeTempPads()
	workspace:SetAttribute(Names.Attr.MapPlanHash, plan.Hash)
	workspace:SetAttribute(Names.Attr.MapReady, true)
	workspace:SetAttribute(Names.Attr.MapProgress, 1)
	MapProgress.finish(tracker, "Finish")
	phaseReport.Finish.Seconds = os.clock() - phaseStart

	local total = os.clock() - startedAt
	report = TableUtil.deepFreeze({
		Phases = phaseReport,
		TotalSeconds = total,
		PlanHash = plan.Hash,
	}) :: Report
	running = false
	ready = true
	failedPhase = nil
	cancelWatchdog()
	if logTimes then
		Log.info(LOG_TAG, "맵 준비 완료: 총 %.2f초 (계획 해시 %s)", total, plan.Hash)
	end
	spawnService.releaseSpawns(runConfig.SpawnGateKey)
	MapService.Ready:Fire(true)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function MapService.Init(ctx: Context)
	local service = ctx.Services.SpawnService
	assert(
		service ~= nil and service.holdSpawns ~= nil and service.releaseSpawns ~= nil,
		"MapService: SpawnService(Priority 30)의 holdSpawns/releaseSpawns 가 필요하다"
	)
	spawnService = service
	spawnService.holdSpawns(Config.MapBuild.Run.SpawnGateKey) -- 게이트 닫기(대기 금지)
	workspace:SetAttribute(Names.Attr.MapReady, false)
	workspace:SetAttribute(Names.Attr.MapProgress, 0)
	workspace:SetAttribute(Names.Attr.MapFailed, nil)
	if not Config.MapBuild.Run.SkipTerrainIfHashMatches then
		-- 지우지 않으면 낡은 해시가 남는다. 굽기 대비(SkipTerrainIfHashMatches)일 때만 장소 파일에 들어 있는 해시를 Start 가 비교하도록 남겨 둔다.
		workspace:SetAttribute(Names.Attr.MapPlanHash, nil)
	end
end

-- 다시 불러도 안전하다(멱등): 이전 결과를 정리하고 처음부터 만든다. 이미 실행 중이면 경고만 하고 돌아간다.
function MapService.Start(_ctx: Context?)
	if running then
		Log.warn(LOG_TAG, "맵 생성이 이미 실행 중이다. Start 를 무시한다")
		return
	end
	assert(spawnService ~= nil, "MapService.Start: Init 이 먼저 불려야 한다")
	runId += 1
	local run = runId
	running = true
	ready = false
	failedPhase = nil
	currentPlan = nil
	spawnState = nil
	spawnRng = nil
	report = nil

	-- 이전 결과 정리: 게이트 다시 닫기, 공급자 해제, Workspace.Map 삭제, 속성 초기화
	spawnService.holdSpawns(Config.MapBuild.Run.SpawnGateKey)
	cancelWatchdog()
	removeProviders()
	MapBuilder.clear({ workspace = workspace, Names = Names })
	workspace:SetAttribute(Names.Attr.MapReady, false)
	workspace:SetAttribute(Names.Attr.MapProgress, 0)
	workspace:SetAttribute(Names.Attr.MapFailed, nil)

	-- 워치독: Terrain 호출이 멈추는 경우의 안전장치. 만료되면 실행을 무효화하고 실패 처리한다.
	watchdog = task.delay(Config.MapBuild.Run.TimeoutSeconds, function()
		failRun(run, "Timeout", "제한 시간 " .. tostring(Config.MapBuild.Run.TimeoutSeconds) .. "초 초과", true)
	end)

	local phase = "Plan"
	local ok, err = xpcall(
		runPipeline,
		function(message: any): any
			if message == STALE then
				return message
			end
			return debug.traceback(tostring(message), 2)
		end,
		run,
		function(name: string)
			phase = name
		end
	)
	if ok or err == STALE then
		return -- 성공했거나(이미 끝 처리함) 낡은 실행이 조용히 빠져나왔다
	end
	failRun(run, phase, err, false)
end

return MapService
