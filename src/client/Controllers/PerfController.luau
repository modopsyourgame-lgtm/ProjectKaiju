--!strict
-- [Roblox · 클라이언트 컨트롤러 · Priority 200] PerfController: 클라이언트 성능 측정(13-가). 계약: docs/stages/stage-12-13.md §3.5·§6·§7, 결정 D-303~D-312.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고". 서버와 통신하지 않고 서버 상태를 바꾸지 않는다(리모트 없음).
-- ctx.Config.Debug.Perf.ClientLog 가 false(라이브 기본)면 Init·Start 가 연결을 하나도 만들지 않고 끝난다. 켜지면 Heartbeat 연결 하나로 프레임 시간(ms)을 고정 길이 배열에 담고,
-- Config.Perf.Client.LogIntervalSeconds 마다 [PERF] 한 줄(PerfReport.formatLine)과 예산을 넘은 항목의 Log.warn 줄(PerfReport.warnings)을 남긴다.
-- 한 줄 필드: t quality frameAvgMs frameMaxMs frameP95Ms slow primitives instances memMb recvKbps debrisParts (계약 §6).
-- 예산 비교: 모바일 판정(다른 View 와 같은 식)이면 ClientFrameMobileAvgMs, 아니면 ClientFrameAvgMs 를 평균 프레임 예산으로 쓴다.
-- Config 는 ctx.Config 로 받는다(컨트롤러끼리·Config 를 직접 require 하지 않아 시험에서 설정을 바꿀 수 있다). QualityController 가 없으면 quality = "None".
-- 공개: getReport() → Report · isEnabled().

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PerfReport = require(Shared:WaitForChild("Logic"):WaitForChild("PerfReport"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

export type Report = {
	Enabled: boolean,
	Quality: string,
	Frame: PerfReport.Samples, -- 창 안 프레임 시간(ms) 요약
	Stats: { Primitives: number, Instances: number, MemoryMb: number, RecvKbps: number },
	DebrisParts: number,
	Ranked: { PerfReport.Entry },
}

local PerfController = {}
PerfController.Name = "PerfController"
PerfController.Priority = 200

local LOG_TAG_FALLBACK = "Perf" -- Config.Perf.LogTag 가 없을 때(방어)
local MS_PER_SECOND = 1000 -- 단위 변환(고정값)
local NO_QUALITY = "None" -- QualityController 가 없을 때의 표시(구조적 문자열)

local janitor = Janitor.new()
local context: Context? = nil
local enabled = false
local statsService: any = nil
local statsResolved = false

local ring: { number } = {}
local ringCapacity = 1
local ringHead = 0
local ringCount = 0
local windowStart = 0

local function isMobile(): boolean
	return UserInputService.TouchEnabled and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
end

local function number(value: any): number
	if type(value) == "number" and value == value then
		return value
	end
	return 0
end

local function readStats(): (number, number, number, number)
	if not statsResolved then
		statsResolved = true
		local found, service = pcall(function()
			return game:GetService("Stats")
		end)
		statsService = if found then service else nil
	end
	local stats = statsService
	if stats == nil then
		return 0, 0, 0, 0
	end
	local ok, primitives, instances, memory, recv = pcall(function()
		return stats.PrimitivesCount, stats.InstanceCount, stats:GetTotalMemoryUsageMb(), stats.DataReceiveKbps
	end)
	if not ok then
		return 0, 0, 0, 0
	end
	return number(primitives), number(instances), number(memory), number(recv)
end

local function qualityLevel(ctx: Context): string
	local controller: any = ctx.Controllers.QualityController
	if type(controller) == "table" and type(controller.getLevel) == "function" then
		local ok, level = pcall(controller.getLevel)
		if ok and type(level) == "string" then
			return level
		end
	end
	return NO_QUALITY
end

-- Config.Perf.Client.DebrisFolders 폴더들의 자식 수 합(폴더가 없으면 0)
local function debrisParts(ctx: Context): number
	local total = 0
	for _, folderName in ctx.Config.Perf.Client.DebrisFolders do
		local folder = workspace:FindFirstChild(folderName)
		if folder ~= nil then
			total += #folder:GetChildren()
		end
	end
	return total
end

local function frameSamples(): { number }
	local values = table.create(ringCount, 0)
	for index = 1, ringCount do
		values[index] = ring[index]
	end
	return values
end

local function buildReport(ctx: Context): Report
	local perfClient: any = ctx.Config.Perf.Client
	local frame = PerfReport.summarize(frameSamples(), perfClient.SlowFrameMs)
	local primitives, instances, memory, recv = readStats()
	local debris = debrisParts(ctx)
	local measured: { [string]: number } = {
		ClientMemoryMb = memory,
		ClientDebrisParts = debris,
	}
	if frame.Count > 0 then
		measured[if isMobile() then "ClientFrameMobileAvgMs" else "ClientFrameAvgMs"] = frame.Avg
		measured.ClientFrameMaxMs = frame.Max
	end
	return {
		Enabled = enabled,
		Quality = qualityLevel(ctx),
		Frame = frame,
		Stats = { Primitives = primitives, Instances = instances, MemoryMb = memory, RecvKbps = recv },
		DebrisParts = debris,
		Ranked = PerfReport.rank(measured, ctx.Config.Perf.Budgets, ctx.Config.Perf.Levels),
	}
end

local function emit(ctx: Context)
	local report = buildReport(ctx)
	local tag: string = ctx.Config.Perf.LogTag or LOG_TAG_FALLBACK
	local frame = report.Frame
	local fields: { { Key: string, Value: any } } = {
		{ Key = "t", Value = workspace:GetServerTimeNow() },
		{ Key = "quality", Value = report.Quality },
		{ Key = "frameAvgMs", Value = frame.Avg },
		{ Key = "frameMaxMs", Value = frame.Max },
		{ Key = "frameP95Ms", Value = frame.P95 },
		{ Key = "slow", Value = frame.Slow },
		{ Key = "primitives", Value = report.Stats.Primitives },
		{ Key = "instances", Value = report.Stats.Instances },
		{ Key = "memMb", Value = report.Stats.MemoryMb },
		{ Key = "recvKbps", Value = report.Stats.RecvKbps },
		{ Key = "debrisParts", Value = report.DebrisParts },
	}
	Log.info(tag, "%s", PerfReport.formatLine(ctx.Config.Perf.LogPrefix, "client", fields))
	for _, line in PerfReport.warnings(report.Ranked, ctx.Config.Strings.Perf) do
		Log.warn(tag, "%s", line)
	end
	windowStart = os.clock()
	ringHead = 0
	ringCount = 0
end

function PerfController.getReport(): Report
	local ctx = context
	assert(ctx ~= nil, "PerfController.getReport: Init 전이다")
	return buildReport(ctx)
end

function PerfController.isEnabled(): boolean
	return enabled
end

function PerfController.Init(ctx: Context)
	janitor:Cleanup()
	context = ctx
	enabled = ctx.Config.Debug.Perf.ClientLog == true
	statsResolved = false
	statsService = nil
	ring = {}
	ringHead = 0
	ringCount = 0
	if not enabled then
		return -- 연결을 하나도 만들지 않는다
	end
	local perfClient: any = ctx.Config.Perf.Client
	assert(
		type(perfClient.MaxFrameSamples) == "number" and perfClient.MaxFrameSamples >= 1,
		"PerfController: Config.Perf.Client.MaxFrameSamples 는 1 이상이어야 한다"
	)
	ringCapacity = math.floor(perfClient.MaxFrameSamples)
	ring = table.create(ringCapacity, 0)
	windowStart = os.clock()
	janitor:Add(RunService.Heartbeat:Connect(function(dt: number)
		ringHead = ringHead % ringCapacity + 1
		ring[ringHead] = dt * MS_PER_SECOND
		ringCount = math.min(ringCapacity, ringCount + 1)
		if os.clock() - windowStart >= perfClient.LogIntervalSeconds then
			emit(ctx)
		end
	end))
end

function PerfController.Start(_ctx: Context?)
	-- 연결은 Init 에서 만들었다(여기서 할 일 없음: 서버 통신이 없어 리모트를 기다리지 않는다)
	if enabled then
		windowStart = os.clock()
	end
end

return PerfController
