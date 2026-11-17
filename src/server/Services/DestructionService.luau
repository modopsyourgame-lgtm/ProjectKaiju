--!strict
-- [서버 서비스 · Priority 85] DestructionService: 건물·기지 구조물 조각 분할(지연)·피해 입력 3종(괴수 근접·접촉·중화기 폭발)·지지 붕괴·30분 복구·기지 구조물 HP 연동·잔해 연출 전송.
-- 계약: docs/stages/stage-9a.md §3.7~§3.10·§6·§7, 결정 D-218~D-228. 사양: "괴수 접촉과 중화기(전차/미사일/함포/항공 무장) 피격 시 조각이 떨어져 나간다. 소총은 파괴하지 못한다.
--   아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다. 파괴된 건물은 30분 뒤 원상 복구한다. 잔해는 일정 시간 뒤 제거한다."
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈이 한다: Logic/BuildingManifest(좌표 변환)·Support(지지 붕괴)·SpatialGrid(공간 색인)·PieceSelect(조각 선택)·RestorePlan(복구 계획)·DebrisPlan(연출 묶음)·
-- Projectile(폭발 감쇠)·TimeSlicer(시간 분할). 파트 생성·프록시 숨김은 server/Destruction/{PieceFactory, SiteBuilder}. 여기서는 Roblox 사실(신호·괴수 상자·접속자·서버 시각)을 순수 규칙의 입력으로 바꾸고
-- 결과(조각 파트 삭제·복구·리모트)를 적용한다.
--
-- [핵심 불변식]
--   - 건물 하나 = 사이트 하나. 건물은 평소 3b 단일 프록시이고 처음 피해를 받을 때 조각으로 바뀐다(Intact → Fracturing → Fractured). 논리 상태(Alive 마스크)는 즉시, 파트 생성은 따라온다.
--   - 모든 일반 건물 피해는 damagePieces 한 곳으로 들어온다(Support.remove → 파트 삭제 → 복구 등록 → 분할 → 연출 → PiecesRemoved). 기지 구조물은 BaseService HP 가 정본이고(damageStructure 만 부른다),
--     StructureDamaged 의 HP 비율을 따라 같은 경로로 조각을 뗀다. 괴수 근접은 기지 구조물을 건드리지 않는다(BaseService 가 같은 신호로 처리 — 이중 피해 금지).
--   - 소총(Bullet)·방공 포탄(Explosion)·환경 피해는 조각을 떼지 못한다(Config.Destruction.Blast.Kinds). 복구는 첫 파괴 시각 + 1800초이고 추가 피해가 늘리지 않는다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). 없는 서비스는 그 입력만 건너뛴다. Heartbeat 연결은 하나(누적기 3개: 복구·접촉·연출), 연결은 Janitor, 작업 스레드(분할·삭제)는 하나. Init 은 대기하지 않는다.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Logic = Shared:WaitForChild("Logic")
local BuildingManifest = require(Logic:WaitForChild("BuildingManifest"))
local DebrisPlan = require(Logic:WaitForChild("DebrisPlan"))
local PieceSelect = require(Logic:WaitForChild("PieceSelect"))
local Projectile = require(Logic:WaitForChild("Projectile"))
local RestorePlan = require(Logic:WaitForChild("RestorePlan"))
local SpatialGrid = require(Logic:WaitForChild("SpatialGrid"))
local Support = require(Logic:WaitForChild("Support"))
local TimeSlicer = require(Logic:WaitForChild("TimeSlicer"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

-- 서비스가 아닌 도우미 모듈(src/server/Destruction). 서버 폴더(Services 의 부모) 아래에 있다.
local DestructionFolder = script.Parent.Parent:WaitForChild("Destruction")
local PieceFactory = require(DestructionFolder:WaitForChild("PieceFactory"))
local SiteBuilder = require(DestructionFolder:WaitForChild("SiteBuilder"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Site = SiteBuilder.Site

type Job = {
	Kind: string, -- JOB_FRACTURE | JOB_DESTROY
	Site: Site?,
	Epoch: number,
	Folder: Instance,
	Cursor: number,
}

type ContactMemory = { Center: Vector3, Size: Vector3, Capped: boolean }

type Counters = {
	Sites: number,
	Fractured: number,
	Fractures: number,
	Restores: number,
	Evictions: number,
	PiecesRemoved: number,
	PiecesCollapsed: number,
	MeleeAttacks: number,
	ContactTicks: number,
	ContactSkipped: number,
	BlastEvents: number,
	BlastIgnored: { [string]: number },
	DebrisEvents: number,
	DebrisDropped: number,
	JobsQueued: number,
	JobsDropped: number,
	ManifestFallbacks: number,
	Ticks: number,
}

local LOG_TAG = "Destruction"
local STATE_INTACT: SiteBuilder.State = "Intact"
local STATE_FRACTURING: SiteBuilder.State = "Fracturing"
local STATE_FRACTURED: SiteBuilder.State = "Fractured"
local JOB_FRACTURE = "Fracture"
local JOB_DESTROY = "Destroy"
local CAUSE_MELEE = "Melee"
local CAUSE_CONTACT = "Contact"
local CAUSE_BLAST = "Blast"
local CAUSE_BASE_HP = "BaseHp"
local KIND_HEAVY: string = Names.DamageKind.Heavy
local IGNORED_DISABLED = "Disabled"
local IGNORED_INVALID = "Invalid"
local ROOT_PART = "HumanoidRootPart"
local ERROR_LOG_INTERVAL = 5 -- 초(진단 로그 간격, 게임플레이 수치 아님)

local DestructionService = {}
DestructionService.Name = "DestructionService"
DestructionService.Priority = 85

-- 모듈 로드 시점에 만들어 두므로 다른 서비스·시험이 Init 에서 바로 :Connect 해도 된다.
--   PiecesRemoved: :Connect(function(siteId: string, removed: number, collapsed: number, cause: string) end)   cause = "Melee" | "Contact" | "Blast" | "BaseHp". 조각이 실제로 줄 때마다(직접 + 붕괴 개수)
--   SiteRestored: :Connect(function(siteId: string) end)   원상 복구가 끝날 때(논리 상태 복구 시점, 조각 파트 삭제는 뒤에 이어질 수 있다)
DestructionService.PiecesRemoved = Signal.new()
DestructionService.SiteRestored = Signal.new()

local janitor = Janitor.new()
local services: { [string]: any } = {}

local sites: { [string]: Site } = {}
local siteOrder: { Site } = {}
local baseSites: { [string]: { Site } } = {} -- 기지 Id → 그 기지의 구조물 사이트
local grid: SpatialGrid.Grid? = nil
local built = false -- 사이트를 만들었는가(맵 준비 뒤)
local builtPlan: any = nil -- 사이트를 만든 계획(Start 의 중복 build 를 건너뛰는 데 쓴다)
local restorePlan = RestorePlan.new()
local debrisQueue = DebrisPlan.newQueue()
local debrisSeq = 0
local activeSites: { [Site]: boolean } = {} -- 분할 중·분할된 사이트
local pendingBase: { [Site]: boolean } = {} -- 기지 구조물: 이어서 HP 비율에 맞춰 떼어낼 사이트(TargetRatio)
local pendingImpact: { [string]: Vector3 } = {} -- 구조물 Id → 지금 처리 중인 폭발 위치(StructureDamaged 가 읽는다)
local contactMemory: { [Instance]: ContactMemory } = {}
local jobs: { Job } = {}
local workerToken = 0 -- Init 마다 올라간다(낡은 작업 스레드가 스스로 끝나게 한다)
local workerRunning = false
local accumulators = { Restore = 0, Contact = 0, Debris = 0 }
local counters: Counters = {
	Sites = 0,
	Fractured = 0,
	Fractures = 0,
	Restores = 0,
	Evictions = 0,
	PiecesRemoved = 0,
	PiecesCollapsed = 0,
	MeleeAttacks = 0,
	ContactTicks = 0,
	ContactSkipped = 0,
	BlastEvents = 0,
	BlastIgnored = {},
	DebrisEvents = 0,
	DebrisDropped = 0,
	JobsQueued = 0,
	JobsDropped = 0,
	ManifestFallbacks = 0,
	Ticks = 0,
}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Destruction.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function toVec(point: Vector3): BuildingManifest.Vec3
	return { x = point.X, y = point.Y, z = point.Z }
end

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isFiniteVector(value: any): boolean
	return typeof(value) == "Vector3"
		and isFiniteNumber(value.X)
		and isFiniteNumber(value.Y)
		and isFiniteNumber(value.Z)
end

local function ignoreBlast(reason: string)
	counters.BlastIgnored[reason] = (counters.BlastIgnored[reason] or 0) + 1
end

-- RestorePlan 설정(Config.Destruction + Debug.Destruction.RestoreTimeScale). 배율은 Studio 에서 30분을 줄여 보려는 진단 값이다(비정상 값은 1 로 본다).
local function restoreConfig(): RestorePlan.Cfg
	local scale: any = Config.Debug.Destruction.RestoreTimeScale
	local tools = services.DevTools

	if not isFiniteNumber(scale) or scale <= 0 then
		scale = 1
	end
	return {
		RestoreSeconds = Config.Destruction.RestoreSeconds * scale * (if tools ~= nil then tools.timeScale() else 1),
		MaxFractured = Config.Destruction.Fracture.MaxFracturedBuildings,
		MaxWeight = Config.Destruction.Fracture.MaxLivePieces,
	}
end

local function isDisabled(): boolean
	return Config.Debug.Destruction.Disabled == true
end

----------------------------------------------------------------------
-- 작업 큐(분할·삭제): 작업 스레드 하나가 TimeSlicer 로 나눠 처리한다
----------------------------------------------------------------------

-- 같은 종류의 오류가 계속 나도 로그가 넘치지 않게 ERROR_LOG_INTERVAL 초에 한 번만 남긴다(진단용 상수).
local lastErrorLog: { [string]: number } = {}
local function logErrorThrottled(key: string, fmt: string, ...: any)
	local now = os.clock()
	local last = lastErrorLog[key]
	if last ~= nil and now - last < ERROR_LOG_INTERVAL then
		return
	end
	lastErrorLog[key] = now
	Log.error(LOG_TAG, fmt, ...)
end

-- 조각 파트 하나를 만든다(실패해도 던지지 않는다: 그 조각만 비고 나머지는 계속).
local function makePieceSafe(
	site: Site,
	pieceIndex: number,
	folder: Instance,
	above: BuildingManifest.Piece?
): BasePart?
	local ok, part = pcall(PieceFactory.makePiece, site, site.Manifest, pieceIndex, folder, above)
	if not ok then
		logErrorThrottled("makePiece", "조각 %s/%d 를 만들지 못했다: %s", site.Id, pieceIndex, tostring(part))
		return nil
	end
	return part
end

-- 생성된 격자는 층마다 같은 순서다. 짝의 아래 번호를 파트 키로 쓰고, 실제 모델과 마지막 홀수 층은 조각 번호를 쓴다.
local function partSlot(site: Site, index: number): (number, number?)
	if index > site.PairedPieces then
		return index, nil
	end
	local perFloor = site.Index.Count / site.Manifest.Floors
	local floor = math.floor((index - 1) / perFloor)
	local lower = if floor % 2 == 0 then index else index - perFloor
	return lower, lower + perFloor
end

local function buildStandingPart(site: Site, index: number, alive: Support.Alive, folder: Instance)
	local lower, upper = partSlot(site, index)
	if site.Parts[lower] ~= nil then
		return
	end
	local first = if alive[lower] then lower else index
	local above = if upper ~= nil and first == lower and alive[upper] then site.Manifest.Pieces[upper] else nil
	site.Parts[lower] = makePieceSafe(site, first, folder, above)
end

local function runFracture(job: Job, slicer: any, token: number)
	local site = job.Site :: Site
	local count = site.Index.Count
	while job.Cursor <= count do
		if token ~= workerToken or site.Epoch ~= job.Epoch then
			return -- 복구·재시작으로 낡은 작업이다
		end
		local index = job.Cursor
		job.Cursor += 1
		local alive = site.Alive
		if alive ~= nil and alive[index] == true then
			buildStandingPart(site, index, alive, job.Folder)
		end
		slicer:step(1) -- 일정 개수·시간을 일했으면 양보한다
	end
	if token ~= workerToken or site.Epoch ~= job.Epoch then
		return
	end
	PieceFactory.hideProxy(site) -- 마지막 조각을 만든 뒤에 프록시를 숨긴다
	site.State = STATE_FRACTURED
	verbose("분할 끝: %s (조각 %d)", site.Id, count)
end

local function runDestroy(job: Job, slicer: any, token: number)
	for _, child in job.Folder:GetChildren() do
		if token ~= workerToken then
			break
		end
		child:Destroy()
		slicer:step(1)
	end
	job.Folder:Destroy() -- 토큰이 바뀌었어도(Init 재호출) 폴더는 남기지 않는다
end

local function workerLoop(token: number)
	local slicer = TimeSlicer.new({
		Budget = Config.Destruction.Fracture.SliceBudgetSeconds,
		Clock = os.clock,
		Yield = function()
			task.wait()
		end,
		MaxStepsPerSlice = Config.Destruction.Fracture.PiecesPerSlice,
	})
	while token == workerToken do
		local job = table.remove(jobs, 1)
		if job == nil then
			break
		end
		local ok, err = pcall(function()
			if job.Kind == JOB_FRACTURE then
				runFracture(job, slicer, token)
			else
				runDestroy(job, slicer, token)
			end
		end)
		if not ok then
			Log.error(LOG_TAG, "작업(%s)이 실패했다: %s", job.Kind, tostring(err))
		end
	end
	if token == workerToken then
		workerRunning = false
	end
end

-- 작업을 큐에 넣는다. 큐가 가득 차면 넣지 않고 false(JobsDropped).
local function enqueue(job: Job): boolean
	if #jobs >= Config.Destruction.Fracture.MaxQueuedJobs then
		counters.JobsDropped += 1
		return false
	end
	table.insert(jobs, job)
	counters.JobsQueued += 1
	if not workerRunning then
		workerRunning = true
		task.spawn(workerLoop, workerToken)
	end
	return true
end

local function ensureRoot(): Instance
	local root = workspace:FindFirstChild(Names.Folder.BuildingPieces)
	if root == nil then
		root = Instance.new("Folder")
		root.Name = Names.Folder.BuildingPieces
		root.Parent = workspace
	end
	return root
end

-- 옛 조각 폴더를 없앤다. 조각이 많으면 삭제 작업(PiecesPerSlice 씩)으로 나누고, 큐가 가득 차면 그 자리에서 지운다.
local function discardFolder(folder: Instance)
	folder.Parent = nil -- 복구된 프록시와 옛 조각이 같은 공간에 남지 않도록 삭제 작업 전에 월드에서 뺀다
	if #folder:GetChildren() > Config.Destruction.Fracture.ImmediateMaxPieces then
		if enqueue({ Kind = JOB_DESTROY, Site = nil, Epoch = 0, Folder = folder, Cursor = 1 }) then
			return
		end
	end
	folder:Destroy()
end

----------------------------------------------------------------------
-- 분할·복구
----------------------------------------------------------------------

-- 이 사이트를 조각으로 바꾸기 시작한다(Intact 일 때만). 논리 상태(Alive)는 이미 반영돼 있고, 서 있는 조각만 만든다.
local function startFracture(site: Site)
	if site.State ~= STATE_INTACT then
		return
	end
	local count = site.Index.Count
	local folder = Instance.new("Folder")
	folder.Name = site.Id
	if count <= Config.Destruction.Fracture.ImmediateMaxPieces then
		local alive = site.Alive :: Support.Alive
		for index = 1, count do
			if alive[index] == true then
				buildStandingPart(site, index, alive, folder)
			end
		end
		folder.Parent = ensureRoot()
		PieceFactory.hideProxy(site)
		site.Folder = folder
		site.State = STATE_FRACTURED
	else
		folder.Parent = ensureRoot()
		site.Folder = folder
		site.State = STATE_FRACTURING
		local queued = enqueue({ Kind = JOB_FRACTURE, Site = site, Epoch = site.Epoch, Folder = folder, Cursor = 1 })
		if not queued then
			-- 큐가 가득 찼다: 논리 상태만 반영하고 파트는 만들지 않는다(프록시가 남아 있다가 다음 피해 때 다시 시도한다)
			site.Folder = nil
			site.State = STATE_INTACT
			folder:Destroy()
			return
		end
	end
	activeSites[site] = true
	counters.Fractures += 1
	verbose("분할 시작: %s (조각 %d, %s)", site.Id, count, site.State)
end

-- 즉시 복구(Epoch 를 올려 진행 중인 분할 작업을 무효화): 프록시 복원 → Alive 초기화 → 복구 계획에서 빼기 → 조각 폴더 삭제 → SiteRestored.
-- 반환: 복구할 것이 있었으면 true(알 수 없는 Id·손상 없는 사이트는 false).
local function restoreSite(siteId: string): boolean
	local site = sites[siteId]
	if site == nil then
		return false
	end
	local planned = RestorePlan.release(restorePlan, siteId)
	if not planned and site.State == STATE_INTACT and site.Alive == nil then
		return false
	end
	site.Epoch += 1
	PieceFactory.showProxy(site)
	site.Alive = nil
	site.TargetRatio = nil
	site.TargetImpact = nil
	site.State = STATE_INTACT
	site.Parts = {}
	activeSites[site] = nil
	pendingBase[site] = nil
	pendingImpact[siteId] = nil
	local folder = site.Folder
	site.Folder = nil
	if folder ~= nil then
		discardFolder(folder)
	end
	table.clear(contactMemory) -- 괴수가 서 있던 자리에 건물이 되살아났을 수 있으니 접촉을 다시 본다
	counters.Restores += 1
	verbose("복구: %s", siteId)
	DestructionService.SiteRestored:Fire(siteId)
	return true
end

----------------------------------------------------------------------
-- 잔해 연출(서버는 물리 잔해를 만들지 않는다 — 제거한 조각은 즉시 삭제하고 근처 클라이언트에 위치만 알린다)
----------------------------------------------------------------------

local function pushDebris(site: Site, direct: { number }, collapsed: { number }, impact: Vector3?)
	local total = #direct + #collapsed
	local cfg = Config.Destruction.Debris
	local room = math.max(0, cfg.MaxPendingPieces - debrisQueue.PendingPieces)
	local take = math.min(total, room)
	local accepted = 0
	if take > 0 then
		local pieces: { DebrisPlan.PiecePose } = {}
		local sumX, sumZ = 0, 0
		-- 활주로·부두 같은 아주 긴 코어 조각은 한 변이 클라이언트 상한을 넘는다 → 연출 크기만 상한으로 누른다(안 누르면 클라이언트가 이벤트 전체를 버린다)
		local maxSize: number = cfg.Client.MaxPieceSize
		for k = 1, take do
			local index = if k <= #direct then direct[k] else collapsed[k - #direct]
			local piece = site.Manifest.Pieces[index]
			local position = BuildingManifest.toWorld(site.Pose, piece.Center)
			sumX += position.x
			sumZ += position.z
			table.insert(pieces, {
				Pos = position,
				Size = {
					x = math.min(piece.Size.x, maxSize),
					y = math.min(piece.Size.y, maxSize),
					z = math.min(piece.Size.z, maxSize),
				},
			})
		end
		-- 수평 충격 방향: 충격 위치에서 떨어져 나간 조각들의 중심으로(충격 위치가 없거나 겹치면 길이 0)
		local dir = { x = 0, y = 0, z = 0 }
		if impact ~= nil then
			local dx, dz = sumX / take - impact.X, sumZ / take - impact.Z
			local length = math.sqrt(dx * dx + dz * dz)
			if length > 0 then
				dir = { x = dx / length, y = 0, z = dz / length }
			end
		end
		accepted = DebrisPlan.push(debrisQueue, cfg, {
			SiteId = site.Id,
			Yaw = site.Pose.Yaw,
			Color = PieceFactory.colorRgb(site),
			Dir = dir,
			Pieces = pieces,
		})
	end
	counters.DebrisDropped += total - accepted
end

local function characterPosition(player: Player): Vector3?
	local character = player.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild(ROOT_PART) or character.PrimaryPart
	if root == nil or not root:IsA("BasePart") then
		return nil
	end
	return (root :: BasePart).Position
end

-- 묶어 둔 연출을 보낸다(FlushInterval 마다). 조각 중심 RecipientRadius 안 플레이어에게만.
local function flushDebris()
	local now = serverNow()
	local events = DebrisPlan.flush(debrisQueue, Config.Destruction.Debris, now)
	if #events == 0 then
		return
	end
	local mapService = services.MapService
	local candidates: { DebrisPlan.Player } = {}
	for _, player in Players:GetPlayers() do
		local position = characterPosition(player)
		if position ~= nil then
			table.insert(candidates, { Key = player, Position = toVec(position) })
		end
	end
	for _, event in events do
		debrisSeq += 1
		local keys = DebrisPlan.recipients(Config.Destruction.Debris, event, candidates)
		if #keys > 0 then
			counters.DebrisEvents += 1
			-- 잔해가 떨어져 닿는 지면 = 그 건물이 선 자리의 지면(D-377 2단계: 지면은 평평하지 않다). 사이트를 모르면(복구·재생성 사이) 조각 중심 자리의 지면.
			local site = sites[event.SiteId]
			local groundY: number
			if site ~= nil then
				groundY = site.Pose.Y
			elseif mapService ~= nil then
				groundY = mapService.getGroundYAt(event.Center.x, event.Center.z)
			else
				groundY = Config.Map.GroundY
			end
			Net.fireClients(Names.Remote.DestructionDebris, keys, DebrisPlan.payload(event, groundY, debrisSeq))
		end
	end
end

----------------------------------------------------------------------
-- 피해(유일한 입구): 일반 건물·기지 구조물 모두 이 함수로 조각을 뗀다
----------------------------------------------------------------------

-- hit = 조각 번호 목록(이미 죽은 번호·중복은 무시), impact = 월드 충격 위치(연출 방향용, nil 가능). 반환: (직접 제거 수, 붕괴 수).
-- 순서: Support.remove → 파트 축소·제거 → RestorePlan.markDamaged → (Evict 목록 즉시 복구) → 새 건물이면 분할 시작 → 연출 push → PiecesRemoved.
local function damagePieces(site: Site, hit: { number }, cause: string, impact: Vector3?): (number, number)
	if #hit == 0 then
		return 0, 0
	end
	local index = site.Index
	local alive = site.Alive
	if alive == nil then
		alive = Support.newAlive(index)
	end
	local direct: { number } = {}
	local seen: { [number]: boolean } = {}
	for _, pieceIndex in hit do
		if alive[pieceIndex] == true and not seen[pieceIndex] then
			seen[pieceIndex] = true
			table.insert(direct, pieceIndex)
		end
	end
	if #direct == 0 then
		return 0, 0
	end
	site.Alive = alive
	local collapsed = Support.remove(index, alive, direct)

	for _, list in { direct, collapsed } do
		for _, pieceIndex in list do
			local lower, upper = partSlot(site, pieceIndex)
			local part = site.Parts[lower]
			if part ~= nil then
				local partner = if pieceIndex == lower then upper else lower
				if partner ~= nil and alive[partner] then
					PieceFactory.setBoxGeometry(site, part, site.Manifest.Pieces[partner])
				else
					site.Parts[lower] = nil
					part:Destroy()
				end
			end
		end
	end

	local wasIntact = site.State == STATE_INTACT
	local mark = RestorePlan.markDamaged(restorePlan, restoreConfig(), site.Id, serverNow(), {
		Timed = not site.IsBase,
		Evictable = not site.IsBase,
		Weight = if site.IsBase then 0 else index.Count,
	})
	for _, evictedId in mark.Evict do
		counters.Evictions += 1
		verbose("분할 상한 초과: 가장 오래된 %s 를 즉시 복구", evictedId)
		restoreSite(evictedId)
	end
	if wasIntact then
		startFracture(site)
	end

	pushDebris(site, direct, collapsed, impact)
	counters.PiecesRemoved += #direct
	counters.PiecesCollapsed += #collapsed
	verbose("%s: %s 조각 %d 제거 + 붕괴 %d", site.Id, cause, #direct, #collapsed)
	DestructionService.PiecesRemoved:Fire(site.Id, #direct, #collapsed, cause)
	return #direct, #collapsed
end

-- 월드 점 → 사이트 로컬 점
local function localPoint(site: Site, point: Vector3): BuildingManifest.Vec3
	return BuildingManifest.toLocal(site.Pose, toVec(point))
end

-- 사이트 목록을 로컬 점까지의 경계 거리 오름차순(같으면 Id)으로 정렬한 { Site, Distance } 목록
local function sortByDistance(
	candidates: { string },
	point: Vector3,
	includeBase: boolean
): { { Site: Site, Distance: number } }
	local list: { { Site: Site, Distance: number } } = {}
	for _, id in candidates do
		local site = sites[id]
		if site ~= nil and (includeBase or not site.IsBase) then
			local distance = BuildingManifest.boundsDistance(site.Manifest.Size, localPoint(site, point))
			table.insert(list, { Site = site, Distance = distance })
		end
	end
	table.sort(list, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return a.Site.Id < b.Site.Id
	end)
	return list
end

----------------------------------------------------------------------
-- (가) 괴수 근접: MonsterService.Attacked 부채꼴 안 조각(기지 구조물은 BaseService 가 같은 신호로 처리하므로 건너뛴다)
----------------------------------------------------------------------

local function onMonsterAttacked(player: Player, origin: Vector3, direction: Vector3, range: number, info: any)
	if not built or grid == nil or type(info) ~= "table" then
		return
	end
	if isDisabled() then
		return
	end
	local monsterService = services.MonsterService
	if monsterService == nil or monsterService.getStats(player) == nil then
		return
	end
	if
		not isFiniteVector(origin)
		or not isFiniteVector(direction)
		or not isFiniteNumber(range)
		or not isFiniteNumber(info.AngleDegrees)
		or not isFiniteNumber(info.VerticalReach)
	then
		return
	end
	counters.MeleeAttacks += 1

	local cfg = Config.Destruction.Melee
	local candidates = SpatialGrid.queryCircle(grid, origin.X, origin.Z, range + cfg.RangePadding)
	local ordered = sortByDistance(candidates, origin, false)
	local remaining = math.min(info.Pieces or cfg.MaxPiecesPerAttack, cfg.MaxPiecesPerAttack)
	local touched = 0
	for _, entry in ordered do
		if touched >= cfg.MaxSitesPerAttack or remaining <= 0 then
			break
		end
		touched += 1
		local site = entry.Site
		local pose = site.Pose
		local hits = PieceSelect.byFan(site.Index, site.Alive, {
			Origin = localPoint(site, origin),
			Direction = BuildingManifest.toLocalDir(pose, { x = direction.X, y = 0, z = direction.Z }),
			Range = range,
			AngleDegrees = info.AngleDegrees,
			VerticalReach = info.VerticalReach,
		}, cfg, remaining)
		if #hits > 0 then
			local indices: { number } = {}
			for _, hitInfo in hits do
				table.insert(indices, hitInfo.Index)
			end
			local removed = damagePieces(site, indices, CAUSE_MELEE, origin)
			remaining -= removed
		end
	end
end

----------------------------------------------------------------------
-- (나) 접촉: 괴수 몸체 경계 상자와 겹치는 조각(낮은 빈도 점검)
----------------------------------------------------------------------

-- 괴수 몸 상자(Model:GetBoundingBox)의 월드 축 정렬 외접 상자(중심, 크기). BoxPadding 만큼 키운다.
DestructionService.damageKaijuPath = onMonsterAttacked

local function monsterBox(model: Model): (Vector3, Vector3)
	local frame, size = model:GetBoundingBox()
	-- 상자의 세 축이 월드를 향하는 방향(길이만 쓴다: 부호는 상관없다). VectorToWorldSpace 로 회전을 읽는다.
	local right = frame:VectorToWorldSpace(Vector3.new(1, 0, 0))
	local up = frame:VectorToWorldSpace(Vector3.new(0, 1, 0))
	local look = frame:VectorToWorldSpace(Vector3.new(0, 0, 1))
	local hx, hy, hz = size.X / 2, size.Y / 2, size.Z / 2
	local padding = Config.Destruction.Contact.BoxPadding
	local extentX = math.abs(right.X) * hx + math.abs(up.X) * hy + math.abs(look.X) * hz + padding
	local extentY = math.abs(right.Y) * hx + math.abs(up.Y) * hy + math.abs(look.Y) * hz + padding
	local extentZ = math.abs(right.Z) * hx + math.abs(up.Z) * hy + math.abs(look.Z) * hz + padding
	return frame.Position, Vector3.new(extentX * 2, extentY * 2, extentZ * 2)
end

-- 직전 점검과 중심·크기가 거의 같고 직전에 상한에 안 걸렸으면 true
local function isStill(memory: ContactMemory?, center: Vector3, size: Vector3): boolean
	if memory == nil or memory.Capped or not Config.Destruction.Contact.SkipIfStill then
		return false
	end
	local epsilon = Config.Destruction.Contact.StillMoveEpsilon
	return (center - memory.Center).Magnitude < epsilon
		and math.abs(size.X - memory.Size.X) < epsilon
		and math.abs(size.Y - memory.Size.Y) < epsilon
		and math.abs(size.Z - memory.Size.Z) < epsilon
end

local function isLiveMonster(model: Instance): boolean
	if model:GetAttribute(Names.Attr.KaijuPhased) then
		return false
	end
	local monsterService = services.MonsterService
	if monsterService ~= nil and monsterService.isMonster(model) ~= true then
		return false
	end
	if not model:IsA("Model") then
		return false
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function contactTick()
	for model in contactMemory do
		if not CollectionService:HasTag(model, Names.Tag.Monster) or not isLiveMonster(model) then
			contactMemory[model] = nil
		end
	end
	local siteGrid = grid
	if not built or siteGrid == nil or not Config.Destruction.Contact.Enabled or isDisabled() then
		return
	end
	counters.ContactTicks += 1
	local cfg = Config.Destruction.Contact
	local budget = cfg.MaxPiecesPerTick
	local checked = 0
	for _, instance in CollectionService:GetTagged(Names.Tag.Monster) do
		if checked >= cfg.MaxMonsters or budget <= 0 then
			break
		end
		if not isLiveMonster(instance) then
			continue
		end
		checked += 1
		local model = instance :: Model
		local center, size = monsterBox(model)
		if isStill(contactMemory[model], center, size) then
			counters.ContactSkipped += 1
			continue
		end

		local capped = false
		local half = size / 2
		local boxHits =
			SpatialGrid.queryBox(siteGrid, center.X - half.X, center.Z - half.Z, center.X + half.X, center.Z + half.Z)
		local ordered = sortByDistance(boxHits, center, false)
		if #ordered > cfg.MaxSitesPerMonster then
			capped = true
		end
		for k = 1, math.min(#ordered, cfg.MaxSitesPerMonster) do
			if budget <= 0 then
				capped = true
				break
			end
			local site = ordered[k].Site
			local localBox = BuildingManifest.toLocalBox(site.Pose, { Center = toVec(center), Size = toVec(size) })
			-- 사이트 경계 상자와 안 겹치면 조각까지 볼 필요가 없다(수직 포함)
			local bounds = site.Manifest.Size
			local c, s = localBox.Center, localBox.Size
			local overlaps = c.x - s.x / 2 <= bounds.x / 2
				and c.x + s.x / 2 >= -bounds.x / 2
				and c.y - s.y / 2 <= bounds.y
				and c.y + s.y / 2 >= 0
				and c.z - s.z / 2 <= bounds.z / 2
				and c.z + s.z / 2 >= -bounds.z / 2
			if not overlaps then
				continue
			end
			local hits = PieceSelect.byBox(site.Index, site.Alive, localBox, 0, budget)
			if #hits > 0 then
				local indices: { number } = {}
				for _, hitInfo in hits do
					table.insert(indices, hitInfo.Index)
				end
				budget -= damagePieces(site, indices, CAUSE_CONTACT, center)
				if budget <= 0 then
					capped = true
				end
			end
		end
		contactMemory[model] = { Center = center, Size = size, Capped = capped }
	end
end

----------------------------------------------------------------------
-- (다) 중화기 폭발: ProjectileService.Exploded(Kind 가 Blast.Kinds 에서 참인 것만)
----------------------------------------------------------------------

-- 기지 구조물: 조각을 직접 떼지 않고 BaseService.damageStructure 만 부른다(HP 정본). 조각은 StructureDamaged 가 HP 비율을 따라 뗀다.
local function blastStructure(
	site: Site,
	position: Vector3,
	radius: number,
	distance: number,
	weaponId: string,
	attacker: Player?
)
	local baseService = services.BaseService
	if baseService == nil then
		return
	end
	local cfg = Config.Destruction.Base
	local weapon: any = Config.VehicleWeapons[weaponId]
	local projectile: any = if type(weapon) == "table" then weapon.Projectile else nil
	local weaponDamage: number = cfg.FallbackExplosionDamage
	local fullRadius: number = radius * cfg.FallbackFullRadiusRatio
	local edgeRatio: number = cfg.FallbackEdgeRatio
	if
		type(projectile) == "table"
		and isFiniteNumber(projectile.ExplosionDamage)
		and isFiniteNumber(projectile.ExplosionFullRadius)
		and isFiniteNumber(projectile.ExplosionEdgeRatio)
	then
		weaponDamage = projectile.ExplosionDamage
		fullRadius = projectile.ExplosionFullRadius
		edgeRatio = projectile.ExplosionEdgeRatio
	end
	-- 폭발 이벤트의 반경이 무기 기준보다 작아도 설정 오류(FullRadius > Radius)로 터지지 않게 맞춘다
	fullRadius = math.clamp(fullRadius, 0, radius)
	edgeRatio = math.clamp(edgeRatio, 0, 1)
	local damage = Projectile.explosionDamage(
		{ Radius = radius, FullRadius = fullRadius, EdgeRatio = edgeRatio },
		weaponDamage,
		distance
	) * cfg.HeavyDamageMultiplier
	if damage <= 0 then
		return
	end
	pendingImpact[site.Id] = position
	local ok, err = pcall(baseService.damageStructure, site.Id, damage, {
		Kind = KIND_HEAVY,
		Attacker = attacker,
		Detail = weaponId,
	})
	pendingImpact[site.Id] = nil
	if not ok then
		logErrorThrottled("damageStructure", "구조물 %s 피해 처리가 실패했다: %s", site.Id, tostring(err))
	end
end

local function onExploded(
	attacker: Player?,
	position: Vector3,
	radius: number,
	kind: string,
	weaponId: string,
	_hitInstance: Instance?,
	_attackerFaction: string?
)
	if not built or grid == nil then
		return
	end
	if Config.Destruction.Blast.Kinds[kind] ~= true then
		ignoreBlast(tostring(kind)) -- 소총(Bullet)·방공 포탄(Explosion)·환경 피해는 조각을 못 뗀다
		return
	end
	if isDisabled() then
		ignoreBlast(IGNORED_DISABLED)
		return
	end
	if not isFiniteVector(position) or not isFiniteNumber(radius) or radius < 0 then
		ignoreBlast(IGNORED_INVALID)
		return
	end
	counters.BlastEvents += 1

	local cfg = Config.Destruction.Blast
	local candidates = SpatialGrid.queryCircle(grid, position.X, position.Z, radius)
	local ordered = sortByDistance(candidates, position, true)
	local remaining = cfg.MaxPiecesPerBlast
	local touched = 0
	for _, entry in ordered do
		if touched >= cfg.MaxSitesPerBlast then
			break
		end
		if entry.Distance > radius then
			continue -- 수평으로는 반경 안이어도 높이까지 보면 닿지 않는 건물
		end
		touched += 1
		local site = entry.Site
		if site.IsBase then
			blastStructure(site, position, radius, entry.Distance, weaponId, attacker)
		elseif remaining > 0 then
			local hits = PieceSelect.byBlast(site.Index, site.Alive, localPoint(site, position), radius, remaining)
			if #hits > 0 then
				local indices: { number } = {}
				for _, hitInfo in hits do
					table.insert(indices, hitInfo.Index)
				end
				remaining -= damagePieces(site, indices, CAUSE_BLAST, position)
			end
		end
	end
end

----------------------------------------------------------------------
-- 기지 구조물 연동(D-224): HP 정본 = BaseService. 조각은 HP 비율을 따라간다
----------------------------------------------------------------------

-- 구조물 HP 비율에 맞춰 조각을 뗀다(forHpRatio). 한 번에 MaxRemovePerEvent 를 넘으면 사이트에 목표 비율을 적어 두고 연출 틱마다 이어서 처리한다.
local function applyBaseRatio(site: Site, ratio: number, impact: Vector3?)
	local alive = site.Alive or Support.newAlive(site.Index)
	local selection = PieceSelect.forHpRatio(
		site.Index,
		alive,
		ratio,
		if impact ~= nil then localPoint(site, impact) else nil,
		{ remove = Support.remove },
		Config.Destruction.Base.MaxRemovePerEvent
	)
	if selection.More then
		site.TargetRatio = ratio
		site.TargetImpact = impact
		pendingBase[site] = true
	else
		site.TargetRatio = nil
		site.TargetImpact = nil
		pendingBase[site] = nil
	end
	if #selection.Removed > 0 then
		damagePieces(site, selection.Removed, CAUSE_BASE_HP, impact)
	end
end

local function onStructureDamaged(structureId: string, _hpBefore: number, hpAfter: number, source: any)
	local site = sites[structureId]
	if not built or site == nil or not site.IsBase or isDisabled() then
		return
	end
	local baseService = services.BaseService
	if baseService == nil then
		return
	end
	local _hp, maxHp = baseService.getStructureHp(structureId)
	if not isFiniteNumber(maxHp) or maxHp <= 0 or not isFiniteNumber(hpAfter) then
		return
	end
	-- 충격 위치: 중화기 폭발(pendingImpact) → 근접 공격자 캐릭터 위치 → 없으면 위층부터
	local impact: Vector3? = pendingImpact[structureId]
	if impact == nil and type(source) == "table" and typeof(source.Attacker) == "Instance" then
		impact = characterPosition(source.Attacker)
	end
	applyBaseRatio(site, hpAfter / maxHp, impact)
end

local function onBaseRebuilt(baseId: string)
	local list = baseSites[baseId]
	if list == nil then
		return
	end
	for _, site in list do
		restoreSite(site.Id) -- 별도 30분 타이머는 없다: 기지 재건 신호가 복구 시각이다
	end
end

----------------------------------------------------------------------
-- 사이트 장부(맵 준비 때)
----------------------------------------------------------------------

-- 이전 사이트·조각을 전부 비운다(맵 재생성·Init 재호출). SiteRestored 는 내지 않는다(복구가 아니라 폐기다).
local function clearSites()
	for _, site in siteOrder do
		site.Epoch += 1
		if site.State ~= STATE_INTACT or site.Alive ~= nil then
			if site.Proxy ~= nil and site.Proxy.Parent ~= nil then
				PieceFactory.showProxy(site)
			end
		end
		local folder = site.Folder
		site.Folder = nil
		site.Parts = {}
		if folder ~= nil then
			folder:Destroy()
		end
	end
	sites = {}
	siteOrder = {}
	baseSites = {}
	grid = nil
	built = false
	builtPlan = nil
	activeSites = {}
	pendingBase = {}
	pendingImpact = {}
	table.clear(contactMemory)
	RestorePlan.clear(restorePlan)
	debrisQueue = DebrisPlan.newQueue()
end

-- force = false(Start)면 같은 계획으로 이미 만들었을 때 건너뛴다(멱등). force = true(MapService.Ready)면 맵이 다시 만들어진 것이므로 새로 만든다.
local function buildSites(force: boolean)
	local mapService = services.MapService
	if mapService == nil then
		return
	end
	local plan: any = mapService.getPlan()
	if plan == nil then
		return
	end
	if not force and built and builtPlan == plan then
		return
	end
	clearSites()
	local result = SiteBuilder.build(plan, mapService.getGroundYAt, PieceFactory)
	sites = result.Sites
	siteOrder = result.Order
	grid = result.Grid
	built = true
	builtPlan = plan
	counters.Sites = #siteOrder
	counters.ManifestFallbacks += result.Fallbacks
	for _, site in siteOrder do
		if site.BaseId ~= nil then
			local list = baseSites[site.BaseId]
			if list == nil then
				list = {}
				baseSites[site.BaseId] = list
			end
			table.insert(list, site)
		end
	end
	verbose(
		"사이트 생성: %d 개(프록시 없음 %d, 폴백 %d, 건너뜀 %d)",
		#siteOrder,
		result.Missing,
		result.Fallbacks,
		result.Skipped
	)
end

----------------------------------------------------------------------
-- 공개 조회
----------------------------------------------------------------------

function DestructionService.isReady(): boolean
	return built
end

-- 사이트 상태 복사본. 모르는 사이트·준비 전이면 nil. 분할 전(Intact)이어도 PieceCount 와 AliveCount 는 전체 조각 수다. RestoreAt 은 복구 시각이 있는 일반 건물만.
function DestructionService.getSite(siteId: string): {
	Id: string,
	Kind: string,
	IsBase: boolean,
	BaseId: string?,
	State: string,
	PieceCount: number,
	AliveCount: number,
	StandingRatio: number,
	RestoreAt: number?,
}?
	local site = sites[siteId]
	if site == nil then
		return nil
	end
	local alive = site.Alive
	return {
		Id = site.Id,
		Kind = site.Kind,
		IsBase = site.IsBase,
		BaseId = site.BaseId,
		State = site.State,
		PieceCount = site.Index.Count,
		AliveCount = if alive ~= nil then Support.aliveCount(alive) else site.Index.Count,
		StandingRatio = if alive ~= nil then Support.standingRatio(site.Index, alive) else 1,
		RestoreAt = RestorePlan.restoreAt(restorePlan, restoreConfig(), siteId),
	}
end

-- 분할 중·분할된 일반 건물 수(기지 구조물 제외)
function DestructionService.getFracturedCount(): number
	local total = 0
	for site in activeSites do
		if not site.IsBase then
			total += 1
		end
	end
	return total
end

function DestructionService.rescaleRestores(previousScale: number, newScale: number)
	local now = serverNow()
	local newDuration = restoreConfig().RestoreSeconds
	local oldDuration = newDuration * previousScale / newScale
	for _, entry in restorePlan.Entries do
		if entry.Timed then
			local remaining = math.clamp(entry.FirstDamageAt + oldDuration - now, 0, oldDuration)
			entry.FirstDamageAt = now + remaining * newScale / oldDuration - newDuration
		end
	end
end

function DestructionService.getPendingCounts(): { ContactCache: number, Jobs: number, Debris: number }
	local contacts = 0
	for _ in contactMemory do
		contacts += 1
	end
	return {
		ContactCache = contacts,
		Jobs = #jobs + (if workerRunning then 1 else 0),
		Debris = debrisQueue.PendingPieces,
	}
end

-- 즉시 복구(시험·진단용). 복구할 것이 있었으면 true.
function DestructionService.restoreSite(siteId: string): boolean
	return restoreSite(siteId)
end

function DestructionService.getCounters(): Counters
	local snapshot = table.clone(counters)
	snapshot.BlastIgnored = table.clone(counters.BlastIgnored)
	local fractured = 0
	for _ in activeSites do
		fractured += 1
	end
	snapshot.Fractured = fractured
	return snapshot
end

----------------------------------------------------------------------
-- 틱(Heartbeat 연결 하나 + 누적기 3개)
----------------------------------------------------------------------

local function restoreTick()
	counters.Ticks += 1
	for _, siteId in RestorePlan.due(restorePlan, restoreConfig(), serverNow()) do
		restoreSite(siteId)
	end
end

-- 연출 틱: 묶어 둔 잔해 전송 + 기지 구조물 이어 떼기
local function debrisTick()
	for site in table.clone(pendingBase) do
		local ratio = site.TargetRatio
		if ratio == nil or isDisabled() then
			pendingBase[site] = nil
		else
			applyBaseRatio(site, ratio, site.TargetImpact)
		end
	end
	flushDebris()
end

-- 한 틱이 오류를 내도 다른 틱(특히 복구)은 계속 돈다.
local function runTick(name: string, tick: () -> ())
	local ok, err = pcall(tick)
	if not ok then
		logErrorThrottled(name, "%s 틱이 실패했다: %s", name, tostring(err))
	end
end

local function onHeartbeat(deltaTime: number)
	accumulators.Restore += deltaTime
	accumulators.Contact += deltaTime
	accumulators.Debris += deltaTime
	local checkInterval = Config.Destruction.CheckInterval
	if accumulators.Restore >= checkInterval then
		accumulators.Restore = accumulators.Restore % checkInterval
		runTick("restore", restoreTick)
	end
	local contactInterval = Config.Destruction.Contact.TickInterval
	if accumulators.Contact >= contactInterval then
		accumulators.Contact = accumulators.Contact % contactInterval
		runTick("contact", contactTick)
	end
	local flushInterval = Config.Destruction.Debris.FlushInterval
	if accumulators.Debris >= flushInterval then
		accumulators.Debris = accumulators.Debris % flushInterval
		runTick("debris", debrisTick)
	end
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function DestructionService.Init(ctx: Context)
	services = ctx.Services
	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.DestructionDebris)

	-- 재호출 안전: 연결을 정리하고 낡은 작업 스레드를 끝내며 사이트·큐를 비운다
	janitor:Cleanup()
	workerToken += 1
	workerRunning = false
	for _, job in jobs do
		if job.Kind == JOB_DESTROY then
			job.Folder:Destroy() -- 삭제를 기다리던 옛 조각 폴더는 남기지 않는다
		end
	end
	jobs = {}
	clearSites()
	accumulators.Restore = 0
	accumulators.Contact = 0
	accumulators.Debris = 0

	local mapService = services.MapService
	if mapService ~= nil and mapService.Ready ~= nil then
		janitor:Add(mapService.Ready:Connect(function(ok: any)
			if ok == true then
				buildSites(true) -- 맵이 (다시) 만들어졌다: 새 사이트
			else
				clearSites()
			end
		end))
	end
	local monsterService = services.MonsterService
	if monsterService ~= nil and monsterService.Attacked ~= nil then
		janitor:Add(monsterService.Attacked:Connect(onMonsterAttacked))
	end
	local projectileService = services.ProjectileService
	if projectileService ~= nil and projectileService.Exploded ~= nil then
		janitor:Add(projectileService.Exploded:Connect(onExploded))
	end
	local baseService = services.BaseService
	if baseService ~= nil then
		if baseService.StructureDamaged ~= nil then
			janitor:Add(baseService.StructureDamaged:Connect(onStructureDamaged))
		end
		if baseService.BaseRebuilt ~= nil then
			janitor:Add(baseService.BaseRebuilt:Connect(onBaseRebuilt))
		end
	end
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
end

function DestructionService.Start(_ctx: Context?)
	local mapService = services.MapService
	if mapService ~= nil and mapService.isReady() then
		buildSites(false)
	end
end

return DestructionService
