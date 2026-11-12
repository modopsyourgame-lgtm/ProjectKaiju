--!strict
-- [서버 서비스 · Priority 200] PerfService: 서버 성능 측정(13-가). 계약: docs/stages/stage-12-13.md §3.5·§6·§7, 결정 D-303~D-312.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고" / "서버 권한"(이 서비스는 서버 상태를 바꾸지 않고 읽기만 한다).
-- Config.Debug.Perf.ServerLog 가 켜지면 Heartbeat 연결 하나로 [PERF]를 집계한다. [UPTIME]은 별도 토글과 연결을 쓰며 둘 다 기본은 꺼짐이다.
--   dt(고정 길이 배열에 기록) → LogIntervalSeconds 마다 한 번 집계해서 [PERF] 한 줄(PerfReport.formatLine)과, 예산을 넘은 항목의 Log.warn 줄(PerfReport.warnings)을 남긴다.
-- 측정 자체의 부하를 줄이려고: 파트 수는 정적 범주(맵·건물)를 맵 준비 때 한 번만 세고, 동적 범주(조각·차량·건설물)는 CollectionService:GetTagged 로 PartCountIntervalSeconds 마다 센다.
--   workspace 전체 GetDescendants 는 쓰지 않는다(차량·건설물 모델 하나의 후손만 센다). Heartbeat 시간은 자체 dt 로 잰다(Stats.HeartbeatTimeMs 는 deprecated).
-- 서비스 카운터: Config.Perf.Sources 의 { 서비스 이름 = 함수 이름 } 을 ctx.Services 에서 pcall 로 불러 PerfReport.flatten 으로 펼친다(서비스끼리 require 하지 않는다. 없는 서비스·함수·실패는 건너뛴다).
-- 예산 비교(PerfReport.rank): ServerHeartbeatAvgMs 는 '평균 Heartbeat 간격 - Server.NominalHeartbeatMs'(정상보다 늘어난 시간)로 잰다. 예산 8ms 는 스크립트 시간 근사라서 정상 간격(16.7ms) 자체를 넣으면 항상 초과가 되기 때문이다.
--
-- 공개: getReport() → Report (Enabled 와 무관하게 호출 즉시 집계. Studio 명령줄·스펙·PERF_REPORT 갱신용) · isEnabled().

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local PerfReport = require(Shared:WaitForChild("Logic"):WaitForChild("PerfReport"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

export type Report = {
	Enabled: boolean,
	Heartbeat: PerfReport.Samples, -- 창 안 Heartbeat 간격(ms) 요약
	Stats: { Primitives: number, Instances: number, MemoryMb: number }, -- Stats 를 못 읽으면 0
	Parts: {
		Map: number,
		Buildings: number,
		Pieces: number,
		Vehicles: number,
		Builds: number,
		Other: number,
		Total: number,
	},
	Remote: { CallsPerSecond: number, ByRemote: { [string]: { Calls: number, Limited: number, Invalid: number } } },
	Counters: { [string]: number }, -- 서비스 카운터의 초당 증가량(GaugeKeys 는 지금 값)
	Ranked: { PerfReport.Entry }, -- 예산이 있는 측정값의 순위
}

local PerfService = {}
PerfService.Name = "PerfService"
PerfService.Priority = 200

local LOG_TAG: string = Config.Perf.LogTag
local MS_PER_SECOND = 1000 -- 단위 변환(고정값)

local janitor = Janitor.new()
local services: { [string]: any } = {}
local enabled = false
local uptimeElapsed = 0
local uptimeLastSample = 0
local statsService: any = nil
local statsResolved = false

-- Heartbeat 간격(ms)을 담는 고정 길이 원형 배열
local ring: { number } = {}
local ringCapacity = 1
local ringHead = 0
local ringCount = 0

local windowStart = 0 -- 현재 집계 창이 시작한 os.clock()
local baselineCounters: { [string]: number }? = nil
local baselineRemote: { [string]: { Calls: number, Limited: number, Invalid: number } }? = nil
local lastPartCountAt = 0
local staticParts = { Map = 0, Buildings = 0 }
local dynamicParts = { Pieces = 0, Vehicles = 0, Builds = 0 }

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function readStats(): (number, number, number)
	if not statsResolved then
		statsResolved = true
		local found, service = pcall(function()
			return game:GetService("Stats")
		end)
		statsService = if found then service else nil
	end
	local stats = statsService
	if stats == nil then
		return 0, 0, 0
	end
	local ok, primitives, instances, memory = pcall(function()
		return stats.PrimitivesCount, stats.InstanceCount, stats:GetTotalMemoryUsageMb()
	end)
	if not ok then
		return 0, 0, 0
	end
	local function number(value: any): number
		if type(value) == "number" and value == value then
			return value
		end
		return 0
	end
	return number(primitives), number(instances), number(memory)
end

function PerfService.getUptimeSample(): { Parts: number, Instances: number, MemoryMb: number, Connections: number? }
	local parts, instances, memory = readStats()
	return { Parts = parts, Instances = instances, MemoryMb = memory, Connections = Janitor.getTrackedConnectionCount() }
end

local function recordUptime(dt: number)
	uptimeElapsed += dt
	if uptimeElapsed - uptimeLastSample < Config.Debug.Uptime.IntervalSeconds then
		return
	end
	uptimeLastSample = uptimeElapsed
	local sample = PerfService.getUptimeSample()
	local line = string.format(
		"[UPTIME] seconds=%.0f memoryMb=%.2f instances=%d parts=%d",
		uptimeElapsed,
		sample.MemoryMb,
		sample.Instances,
		sample.Parts
	)
	if sample.Connections ~= nil then
		line ..= " connections=" .. tostring(sample.Connections)
	end
	print(line)
end

local function collectCounters(): { [string]: number }
	local flat: { [string]: number } = {}
	for serviceName, functionName in Config.Perf.Sources do
		local service: any = services[serviceName]
		local fn: any = if type(service) == "table" then service[functionName] else nil
		if type(fn) == "function" then
			local ok, result = pcall(fn)
			if ok and type(result) == "table" then
				for key, value in PerfReport.flatten(result, serviceName .. ".") do
					flat[key] = value
				end
			end
		end
	end
	return flat
end

local function remoteTotals(counts: { [string]: { Calls: number, Limited: number, Invalid: number } }): number
	local total = 0
	for _, counter in counts do
		total += counter.Calls
	end
	return total
end

local function partsOfModel(instance: Instance): number
	if instance:IsA("BasePart") then
		return 1
	end
	local count = 0
	for _, descendant in instance:GetDescendants() do
		if descendant:IsA("BasePart") then
			count += 1
		end
	end
	return count
end

local function countModels(tag: string): number
	local total = 0
	for _, instance in CollectionService:GetTagged(tag) do
		total += partsOfModel(instance)
	end
	return total
end

-- 정적 범주(맵·건물): 맵이 준비될 때 한 번. 건물 = Tag.MapBuilding 파트 수, 맵 = MapService 보고의 전체 파트 수 - 건물(보고가 없으면 0).
local function countStatic()
	local buildings = #CollectionService:GetTagged(Names.Tag.MapBuilding)
	local mapParts = 0
	local mapService: any = services.MapService
	if type(mapService) == "table" and type(mapService.getReport) == "function" then
		local ok, report = pcall(mapService.getReport)
		if ok and type(report) == "table" and type(report.Phases) == "table" then
			local instances: any = report.Phases.Instances
			if type(instances) == "table" and type(instances.Parts) == "number" then
				mapParts = math.max(0, instances.Parts - buildings)
			end
		end
	end
	staticParts.Map = mapParts
	staticParts.Buildings = buildings
end

-- 동적 범주(조각·차량·건설물): 태그 목록 기반
local function countDynamic()
	dynamicParts.Pieces = #CollectionService:GetTagged(Names.Tag.BuildingPiece)
	dynamicParts.Vehicles = countModels(Names.Tag.Vehicle)
	dynamicParts.Builds = countModels(Names.Tag.PlayerBuild)
	lastPartCountAt = os.clock()
end

----------------------------------------------------------------------
-- 집계
----------------------------------------------------------------------

local function heartbeatSamples(): { number }
	local values = table.create(ringCount, 0)
	for index = 1, ringCount do
		values[index] = ring[index]
	end
	return values
end

local function currentParts(primitives: number)
	local sum = staticParts.Map
		+ staticParts.Buildings
		+ dynamicParts.Pieces
		+ dynamicParts.Vehicles
		+ dynamicParts.Builds
	return {
		Map = staticParts.Map,
		Buildings = staticParts.Buildings,
		Pieces = dynamicParts.Pieces,
		Vehicles = dynamicParts.Vehicles,
		Builds = dynamicParts.Builds,
		Other = math.max(0, primitives - sum),
		Total = primitives,
	}
end

local function buildReport(): Report
	local perfServer: any = Config.Perf.Server
	local samples = PerfReport.summarize(heartbeatSamples(), perfServer.SlowHeartbeatMs)
	local primitives, instances, memory = readStats()
	local parts = currentParts(primitives)
	local seconds = os.clock() - windowStart

	local counters: { [string]: number } = {}
	if baselineCounters ~= nil then
		counters = PerfReport.rates(baselineCounters, collectCounters(), seconds, Config.Perf.GaugeKeys)
	end
	local remoteCounts = Net.getCallCounts()
	local remoteRate = 0
	if baselineRemote ~= nil and seconds > 0 then
		remoteRate = math.max(0, remoteTotals(remoteCounts) - remoteTotals(baselineRemote)) / seconds
	end

	local measured: { [string]: number } = {
		MemoryMb = memory,
		RemoteCallsPerSecond = remoteRate,
		PartsMap = parts.Map,
		PartsBuildings = parts.Buildings,
		PartsPieces = parts.Pieces,
		PartsVehicles = parts.Vehicles,
		PartsBuilds = parts.Builds,
		PartsOther = parts.Other,
		PartsTotal = parts.Total,
	}
	if samples.Count > 0 then
		measured.ServerHeartbeatAvgMs = math.max(0, samples.Avg - perfServer.NominalHeartbeatMs)
		measured.ServerHeartbeatMaxMs = samples.Max
	end

	return {
		Enabled = enabled,
		Heartbeat = samples,
		Stats = { Primitives = primitives, Instances = instances, MemoryMb = memory },
		Parts = parts,
		Remote = { CallsPerSecond = remoteRate, ByRemote = remoteCounts },
		Counters = counters,
		Ranked = PerfReport.rank(measured, Config.Perf.Budgets, Config.Perf.Levels),
	}
end

-- 초당 증가량이 큰 카운터 상위 N 개를 "c.<키>" 필드로
local function counterFields(counters: { [string]: number }, limit: number): { { Key: string, Value: any } }
	local keys: { string } = {}
	for key, value in counters do
		if value > 0 then
			table.insert(keys, key)
		end
	end
	table.sort(keys, function(a: string, b: string)
		if counters[a] ~= counters[b] then
			return counters[a] > counters[b]
		end
		return a < b
	end)
	local fields: { { Key: string, Value: any } } = {}
	for index = 1, math.min(limit, #keys) do
		table.insert(fields, { Key = "c." .. keys[index], Value = counters[keys[index]] })
	end
	return fields
end

local function emit()
	local report = buildReport()
	local perfServer: any = Config.Perf.Server
	local heartbeat = report.Heartbeat
	local parts = report.Parts
	local fields: { { Key: string, Value: any } } = {
		{ Key = "t", Value = workspace:GetServerTimeNow() },
		{ Key = "players", Value = #Players:GetPlayers() },
		{ Key = "hbAvgMs", Value = heartbeat.Avg },
		{ Key = "hbMaxMs", Value = heartbeat.Max },
		{ Key = "hbSlow", Value = heartbeat.Slow },
		{ Key = "primitives", Value = report.Stats.Primitives },
		{ Key = "instances", Value = report.Stats.Instances },
		{ Key = "memMb", Value = report.Stats.MemoryMb },
		{ Key = "partsMap", Value = parts.Map },
		{ Key = "partsBuildings", Value = parts.Buildings },
		{ Key = "partsPieces", Value = parts.Pieces },
		{ Key = "partsVehicles", Value = parts.Vehicles },
		{ Key = "partsBuilds", Value = parts.Builds },
		{ Key = "partsOther", Value = parts.Other },
		{ Key = "remotePerSec", Value = report.Remote.CallsPerSecond },
	}
	for _, field in counterFields(report.Counters, perfServer.TopCounters) do
		table.insert(fields, field)
	end
	Log.info(LOG_TAG, "%s", PerfReport.formatLine(Config.Perf.LogPrefix, "server", fields))
	for _, line in PerfReport.warnings(report.Ranked, Config.Strings.Perf) do
		Log.warn(LOG_TAG, "%s", line)
	end

	-- 다음 창
	windowStart = os.clock()
	ringCount = 0
	ringHead = 0
	baselineCounters = collectCounters()
	baselineRemote = Net.getCallCounts()
end

local function onHeartbeat(dt: number)
	ringHead = ringHead % ringCapacity + 1
	ring[ringHead] = dt * MS_PER_SECOND
	ringCount = math.min(ringCapacity, ringCount + 1)

	local now = os.clock()
	local perfServer: any = Config.Perf.Server
	if now - lastPartCountAt >= perfServer.PartCountIntervalSeconds then
		countDynamic()
	end
	if now - windowStart >= perfServer.LogIntervalSeconds then
		emit()
	end
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function PerfService.getReport(): Report
	if enabled == false then
		-- 꺼져 있어도 부르는 즉시 집계한다(파트 수는 이 호출에서 센다)
		countStatic()
		countDynamic()
	end
	return buildReport()
end

function PerfService.isEnabled(): boolean
	return enabled
end

function PerfService.Init(ctx: Context)
	janitor:Cleanup()
	services = ctx.Services
	enabled = Config.Debug.Perf.ServerLog == true
	ring = {}
	ringHead = 0
	ringCount = 0
	baselineCounters = nil
	baselineRemote = nil
	statsResolved = false
	statsService = nil
	uptimeElapsed, uptimeLastSample = 0, 0
	if Config.Debug.Uptime.Enabled then
		janitor:Add(RunService.Heartbeat:Connect(recordUptime))
	end
	if not enabled then
		return -- [PERF] 연결 생략
	end

	local perfServer: any = Config.Perf.Server
	assert(
		type(perfServer.MaxHeartbeatSamples) == "number" and perfServer.MaxHeartbeatSamples >= 1,
		"PerfService: Config.Perf.Server.MaxHeartbeatSamples 는 1 이상이어야 한다"
	)
	ringCapacity = math.floor(perfServer.MaxHeartbeatSamples)
	ring = table.create(ringCapacity, 0)
	windowStart = os.clock()
	lastPartCountAt = windowStart

	local mapService: any = services.MapService
	if perfServer.MapPartRecountOnReady and type(mapService) == "table" and mapService.Ready ~= nil then
		janitor:Add(mapService.Ready:Connect(function(ready: any)
			if ready == true then
				countStatic()
			end
		end))
	end
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
end

function PerfService.Start(_ctx: Context?)
	if not enabled then
		return
	end
	baselineCounters = collectCounters()
	baselineRemote = Net.getCallCounts()
	windowStart = os.clock()
	local perfServer: any = Config.Perf.Server
	local mapService: any = services.MapService
	if
		perfServer.MapPartRecountOnReady
		and type(mapService) == "table"
		and type(mapService.isReady) == "function"
		and mapService.isReady() == true
	then
		countStatic()
	end
	countDynamic()
end

return PerfService
