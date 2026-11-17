--!strict
-- [서버 서비스 · Priority 65] CombatDummyService: Studio 확인용 더미 표적(혼자 접속해도 사격감·히트 마커를 볼 수 있게).
-- 계약: docs/stages/stage-4.md §3.8 (D-086, D-095).
--
-- 더미는 모든 진영의 적이고 포인트를 주지 않는다(CombatService.applyDamage 의 더미 경로: Tag.CombatDummy + Humanoid 가진 Model).
-- 켜짐 조건 = Config.Debug.CombatDummies.Enabled 이고 (StudioOnly 가 아니거나 RunService:IsStudio()). 꺼져 있으면 Init·Start 가 아무것도 하지 않는다.
-- Start(대기 가능): 맵이 준비될 때까지 MapWaitTimeout 초 기다린 뒤 위치를 정한다.
--   · 맵 계획이 있으면: 군 = 기지마다 첫 점부터 PerMilitaryBase 개(그 점들의 부채꼴), 민간 = 앞에서부터 PerCivilianSpawns 개 점.
--     각 점의 Yaw 방향 앞 DistanceFromSpawn 에 하나씩 둔다. 높이 = 그 자리의 지면 높이(MapService.getGroundYAt(x, z), 높이 지형 D-377) + HeightOffset(몸통 아랫면 기준).
--   · 맵이 없거나 실패(시간 초과)면: Config.Spawn.Pads 의 군·민간 패드 근처(패드 윗면 위, 정북 방향 부채꼴).
-- 죽으면 RespawnSeconds 뒤 Destroy 하고 같은 CFrame 에 새로 만든다(Humanoid 는 죽으면 되살릴 수 없다). 대기는 task.delay + 서비스 Janitor 로 취소된다.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Assets = require(Shared:WaitForChild("Assets"))
local Names = require(Shared:WaitForChild("Names"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local FactionsData = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Placement = {
	Position: Vector3, -- 몸통 중심(월드)
	Yaw: number, -- 도(이 방향 앞에서 스폰 지점을 바라보게 돌린다)
}

local CombatDummyService = {}
CombatDummyService.Name = "CombatDummyService"
CombatDummyService.Priority = 65

local DUMMY_ASSET_ID = "Combat_Dummy" -- Assets/Combat 의 더미 에셋 ID
local HALF = 2 -- 높이의 절반을 구하는 나눗셈(기하 상수, 게임플레이 수치 아님)
local FAN_CENTER = 0.5 -- 부채꼴의 가운데(0~1 위치, 기하 상수)
local TURN_AROUND_DEGREES = 180 -- 스폰 지점을 바라보게 돌리는 각(기하 상수)

local serviceJanitor = Janitor.new()
local services: { [string]: any } = {}
local enabled = false
local started = false
local pendingRespawns: { [thread]: boolean } = {}

local function dummyConfig(): any
	return Config.Debug.CombatDummies
end

-- 켜짐 조건(머리말)
local function isEnabled(): boolean
	local cfg = dummyConfig()
	return cfg.Enabled == true and (cfg.StudioOnly ~= true or RunService:IsStudio())
end

-- 더미 폴더(Workspace/<Folder.CombatDummies>). 없으면 만든다.
local function dummyFolder(): Instance
	local existing = workspace:FindFirstChild(Names.Folder.CombatDummies)
	if existing ~= nil then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = Names.Folder.CombatDummies
	folder.Parent = workspace
	serviceJanitor:Add(folder)
	return folder
end

-- 더미 하나를 만든다(Parent 는 마지막). 죽으면 RespawnSeconds 뒤 새로 만든다.
local function spawnDummy(cframe: CFrame)
	local cfg = dummyConfig()
	local model = ModelFactory.create(DUMMY_ASSET_ID)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			(descendant :: BasePart).Anchored = true
		end
	end
	model:PivotTo(cframe)

	local humanoid = Instance.new("Humanoid")
	humanoid.MaxHealth = cfg.Health
	humanoid.Health = cfg.Health
	humanoid.Parent = model

	CollectionService:AddTag(model, Names.Tag.CombatDummy)
	model.Parent = dummyFolder()

	humanoid.Died:Connect(function()
		local thread: thread? = nil
		thread = task.delay(cfg.RespawnSeconds, function()
			if thread ~= nil then
				pendingRespawns[thread] = nil
			end
			model:Destroy()
			spawnDummy(cframe)
		end)
		if thread ~= nil then
			pendingRespawns[thread] = true
		end
	end)
end

-- 지점에서 yaw(도, 0 = 북(-Z)) 방향으로 distance 앞의 위치(수평)
local function pointAhead(x: number, z: number, yawDegrees: number, distance: number): (number, number)
	local radians = math.rad(yawDegrees)
	return x - math.sin(radians) * distance, z - math.cos(radians) * distance
end

-- count 개를 FanDegrees 부채꼴로 펼칠 때 index 번째의 각도 오프셋(도). 하나뿐이면 0.
local function fanOffset(index: number, count: number): number
	if count <= 1 then
		return 0
	end
	return dummyConfig().FanDegrees * ((index - 1) / (count - 1) - FAN_CENTER)
end

-- 더미 몸통 중심의 y: 바닥 윗면 + HeightOffset + 몸통 높이의 절반
local function centerY(surfaceY: number): number
	local bodySize: { number } = Assets.get(DUMMY_ASSET_ID).Size
	return surfaceY + dummyConfig().HeightOffset + bodySize[2] / HALF
end

local function placementCFrame(x: number, y: number, z: number, yawDegrees: number): CFrame
	return CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(yawDegrees + TURN_AROUND_DEGREES), 0)
end

-- 맵 계획의 스폰 점 주변 위치 목록. 더미 높이는 더미가 서는 자리(x, z)마다 그 자리의 지면 높이(MapService.getGroundYAt, D-377 2단계 높이 지형)로 정한다:
-- 기지 평탄지(8~176)·도시 단지(40~88)·언덕에서 모두 지면 위에 선다(평지 GroundY 로 재면 고지대 기지 앞 더미가 땅에 묻힌다).
local function mapPlacements(map: any): { CFrame }
	local cfg = dummyConfig()
	local plan = map.getPlan()
	local function standY(x: number, z: number): number
		return centerY(map.getGroundYAt(x, z))
	end
	local cframes: { CFrame } = {}

	-- 군: 기지(첫 등장 순서)마다 첫 점부터 PerMilitaryBase 개 점, 그 점들의 부채꼴
	local order: { string } = {}
	local byBase: { [string]: { any } } = {}
	for _, point in plan.Spawn.Military do
		local baseId = point.BaseId or point.Id
		if byBase[baseId] == nil then
			byBase[baseId] = {}
			table.insert(order, baseId)
		end
		table.insert(byBase[baseId], point)
	end
	for _, baseId in order do
		local points = byBase[baseId]
		local count = math.min(cfg.PerMilitaryBase, #points)
		for index = 1, count do
			local point = points[index]
			local yaw = point.Yaw + fanOffset(index, count)
			local x, z = pointAhead(point.x, point.z, yaw, cfg.DistanceFromSpawn)
			table.insert(cframes, placementCFrame(x, standY(x, z), z, yaw))
		end
	end

	-- 민간: 앞에서부터 총 PerCivilianSpawns 개 점(점마다 하나, 정면)
	for index = 1, math.min(cfg.PerCivilianSpawns, #plan.Spawn.Civilian) do
		local point = plan.Spawn.Civilian[index]
		local x, z = pointAhead(point.x, point.z, point.Yaw, cfg.DistanceFromSpawn)
		table.insert(cframes, placementCFrame(x, standY(x, z), z, point.Yaw))
	end
	return cframes
end

-- 맵이 없을 때: Config.Spawn.Pads 의 군·민간 패드 근처(정북 방향 부채꼴). 높이는 패드 윗면 기준.
local function padPlacements(): { CFrame }
	local cfg = dummyConfig()
	local cframes: { CFrame } = {}
	local groups = {
		{ Faction = Names.Faction.Military, Count = cfg.PerMilitaryBase },
		{ Faction = Names.Faction.Civilian, Count = cfg.PerCivilianSpawns },
	}
	for _, group in groups do
		local pad: { number }? = Config.Spawn.Pads[group.Faction]
		local padInfo = FactionsData.Info[group.Faction]
		if pad ~= nil and padInfo ~= nil then
			local padThickness: number = Assets.get(padInfo.SpawnPadAssetId).Size[2]
			local y = centerY(pad[2] + padThickness / HALF)
			for index = 1, group.Count do
				local yaw = fanOffset(index, group.Count)
				local x, z = pointAhead(pad[1], pad[3], yaw, cfg.DistanceFromSpawn)
				table.insert(cframes, placementCFrame(x, y, z, yaw))
			end
		end
	end
	return cframes
end

-- 맵이 준비될 때까지 MapWaitTimeout 초 기다린다(Ready 신호나 실패 신호가 먼저 오면 그때까지). 준비됐고 계획이 있으면 true.
local function waitForMap(map: any): boolean
	if map == nil then
		return false
	end
	if not map.isReady() then
		local finished = false
		local connection = map.Ready:Connect(function()
			finished = true
		end)
		local waited = 0
		local pollInterval: number = Config.Spawn.PollInterval
		while not finished and not map.isReady() and waited < dummyConfig().MapWaitTimeout do
			waited += task.wait(pollInterval) or pollInterval
		end
		connection:Disconnect()
	end
	return map.isReady() and not map.hasFailed() and map.getPlan() ~= nil
end

function CombatDummyService.Init(ctx: Context)
	serviceJanitor:Cleanup()
	table.clear(pendingRespawns)
	services = ctx.Services
	enabled = isEnabled()
	started = false
end

function CombatDummyService.Start()
	if not enabled or started then
		return
	end
	started = true
	serviceJanitor:Add(function()
		for thread in pendingRespawns do
			task.cancel(thread)
		end
		table.clear(pendingRespawns)
	end)
	local usedMap = waitForMap(services.MapService)
	local cframes = if usedMap then mapPlacements(services.MapService) else padPlacements()
	for _, cframe in cframes do
		spawnDummy(cframe)
	end
	Log.info(
		"Combat",
		"더미 표적 %d 개를 세웠다(%s)",
		#cframes,
		if usedMap then "맵 스폰 점 근처" else "임시 패드 근처"
	)
end

return CombatDummyService
