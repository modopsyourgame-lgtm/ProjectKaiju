-- [Studio 플러그인 — 굽기 전용] 맵 지형을 Studio 편집 모드에서 한 번 만들어 장소 파일에 저장할 수 있게 한다(D-406).
-- `lune run scripts/bake_map` 이 이 파일을 Studio 플러그인 폴더에 임시로 복사하고, 굽기용 장소 파일(Workspace 속성 KaijuBakeRequest = true)을 연다.
-- 이 플러그인은 그 속성이 있을 때만 동작한다(속성이 없으면 아무것도 하지 않는다). 게임 코드(서버 MapService)가 쓰는 같은 모듈(TerrainPhase)로 지형을 만들기 때문에
-- 구운 지형과 서버가 실시간으로 만드는 지형은 같다. 끝나면 Workspace 에 MapPlanHash·TerrainBakeKey 속성이 남고 Studio 출력에 `[BAKE] DONE ...` 한 줄이 찍힌다.
-- 저장(Ctrl+S)은 scripts/bake_map 이 한다. 게임에는 들어가지 않는다(rojo 프로젝트에 없다).

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Stats = game:GetService("Stats")
local Workspace = game:GetService("Workspace")

if not RunService:IsEdit() then
	return
end
local SLICE_SECONDS = 1 -- 굽기는 화면이 잠깐 멈춰도 되므로 한 번에 길게 일한다(런타임 서버는 Config.MapBuild.Run.SliceBudgetSeconds 를 쓴다)
local WAIT_SECONDS = 180 -- 장소 파일이 다 열릴 때까지 굽기 요청 속성을 기다리는 시간(플러그인은 장소 파일보다 먼저 시작할 수 있다)

local function log(text)
	print("[BAKE] " .. text)
end

local function bake()
	local startedAt = os.clock()
	local Shared = ReplicatedStorage:WaitForChild("Shared")
	local Config = require(Shared:WaitForChild("Config"))
	local Names = require(Shared:WaitForChild("Names"))
	local MapKit = require(Shared:WaitForChild("MapKit"))
	local Logic = Shared:WaitForChild("Logic")
	local MapPlan = require(Logic:WaitForChild("MapPlan"))
	local TimeSlicer = require(Logic:WaitForChild("TimeSlicer"))
	local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
	local TerrainPhase =
		require(ServerScriptService:WaitForChild("Server"):WaitForChild("Map"):WaitForChild("TerrainPhase"))

	local slicer = TimeSlicer.new({
		Budget = SLICE_SECONDS,
		Clock = os.clock,
		Yield = function()
			task.wait()
		end,
		MaxStepsPerSlice = Config.MapBuild.Parts.MaxPartsPerSlice,
	})
	local function step()
		slicer:step()
	end

	log("계획 생성 시작")
	local planStartedAt = os.clock()
	local plan = MapPlan.build(Config.Map, { Kit = MapKit, Yield = step, Validate = false })
	local planSeconds = os.clock() - planStartedAt
	log(string.format("계획 완료: %.2f초 (해시 %s)", planSeconds, plan.Hash))

	local lastPercent = -1
	local stats = TerrainPhase.run({
		workspace = Workspace,
		Config = Config,
		Names = Names,
		Log = Log,
		Slicer = slicer,
		Verbose = false,
		plan = plan,
		Step = step,
		Progress = function(done, total)
			local percent = math.floor(done / total * 10) * 10
			if percent ~= lastPercent then
				lastPercent = percent
				log(string.format("지형 진행 %d%%", percent))
			end
		end,
	})
	Workspace:SetAttribute(Names.Attr.MapPlanHash, plan.Hash)
	log(
		string.format(
			"지형 완료: %.2f초 (연산 목록 %.2f초 + 쓰기 %.2f초, 연산 %d개: Block %d, Voxels %d·칸 %d, 가장 느린 연산 %.2f초)",
			stats.Seconds,
			stats.BuildSeconds,
			stats.ApplySeconds,
			stats.Ops,
			stats.Blocks,
			stats.VoxelChunks,
			stats.VoxelCells,
			stats.SlowestSeconds
		)
	)
	log(
		string.format(
			"DONE total=%.2f plan=%s key=%s memMb=%.0f",
			os.clock() - startedAt,
			plan.Hash,
			tostring(Workspace:GetAttribute(Names.Attr.TerrainBakeKey)),
			Stats:GetTotalMemoryUsageMb()
		)
	)
end

task.spawn(function()
	local waitedAt = os.clock()
	while Workspace:GetAttribute("KaijuBakeRequest") ~= true do
		if os.clock() - waitedAt > WAIT_SECONDS then
			return -- 굽기 요청이 없는 일반 Studio 세션: 아무것도 하지 않는다
		end
		task.wait(1)
	end
	Workspace:SetAttribute("KaijuBakeRequest", nil) -- 한 번만(저장된 장소 파일에 요청이 남지 않게)
	log("굽기 요청을 받았다")
	local ok, err = xpcall(bake, debug.traceback)
	if not ok then
		warn("[BAKE] FAILED " .. tostring(err))
	end
end)
