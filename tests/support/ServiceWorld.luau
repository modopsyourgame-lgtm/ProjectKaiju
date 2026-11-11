--!nonstrict
-- 서버 서비스 시험용 가짜 Roblox 세계(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
--
-- 실제 서비스/공용 모듈의 소스를 그대로 읽어서(luau.load) 가짜 Roblox 전역(game, workspace, script, require, task,
-- Instance, os.clock)이 주입된 환경에서 실행한다. 그래서 FactionService 같은 "Roblox 연결부"도 Lune 에서
-- 규칙 호출 순서·동기 구간·방송 합치기·이탈 처리를 시험할 수 있다. (Roblox 엔진 자체의 동작은 흉내 내지 않는다.)
--
-- 사용:
--     local ServiceWorld = require("../../support/ServiceWorld")     -- 스펙 파일 기준 상대 경로
--     local world = ServiceWorld.new({ patches = {...} })             -- 새 세계(서비스는 로드만, Init 전)
--     local err = world.init()                                        -- 부트스트랩과 같은 순서로 Init. 실패하면 오류 문자열
--     local player = world.addPlayer("이름")
--     local ok, code = world.select(player, "Military")               -- Faction.Select 호출
--
-- 프로젝트 루트에서 실행해야 한다(상대 경로 src/...). tests/run 이 그렇게 실행한다.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local FakeDataStore = require("./FakeDataStore")
local FakeMessagingService = require("./FakeMessagingService")
local FakeTextService = require("./FakeTextService")
local FakeTerrain = require("./FakeTerrain")
local MapWorld = require("./MapWorld")
local CombatWorld = require("./CombatWorld")
local MonsterWorld = require("./MonsterWorld")
local DetectFlightWorld = require("./DetectFlightWorld")
local VehicleWorld = require("./VehicleWorld")
local ProjectileWorld = require("./ProjectileWorld")
local AircraftWorld = require("./AircraftWorld")
local ShipWorld = require("./ShipWorld")
local CarrierWorld = require("./CarrierWorld")
local BaseWorld = require("./BaseWorld")
local DestructionWorld = require("./DestructionWorld")
local FarmWorld = require("./FarmWorld")
local BuildWorld = require("./BuildWorld")
local ModWorld = require("./ModWorld")
local RadioWorld = require("./RadioWorld")

local ServiceWorld = {}

local realOsTime = os.time
local DEFAULT_EPOCH = 1700000000 -- 시험용 시작 epoch 초(임의 값, 게임 수치 아님)
local DEFAULT_STEP = 0.25 -- 스케줄러가 시간을 흘리는 걸음(초)
local TIME_EPSILON = 1e-9
local DEFAULT_PRIORITY = 100 -- 서비스에 Priority 가 없을 때(부트스트랩 규칙)
local DEFAULT_SHUTDOWN_BUDGET = 30 -- 실제 Roblox 가 BindToClose 를 기다리는 최대 시간(초, 고정 한도)

local function joinArgs(...)
	local parts = {}
	for i = 1, select("#", ...) do
		table.insert(parts, tostring((select(i, ...))))
	end
	return table.concat(parts, " ")
end

----------------------------------------------------------------------
-- 가짜 시간선(os.clock · GetServerTimeNow · epoch 초 · 대기 스레드 목록)
-- 세계 하나가 하나씩 갖는다. 서버 여러 대를 같은 시간 위에서 돌리려면 하나를 만들어서 opts.sharedClock 으로 모두에게 넘긴다.
-- 이 시간선의 wait/now 를 FakeDataStore.newBackend({ now = timeline.now, sleep = timeline.wait }) 에 넘기면 저장소 지연이 같은 시계로 흐른다.
----------------------------------------------------------------------
function ServiceWorld.newClock(clockOpts)
	clockOpts = clockOpts or {}
	local timeline = {
		osClock = 1000, -- os.clock() 가짜
		serverTime = 5000, -- workspace:GetServerTimeNow() 가짜
		epoch = clockOpts.epoch or DEFAULT_EPOCH, -- os.time() 가짜(소수 가능)
		waiters = {}, -- 기다리는 스레드: { thread, due, seq, startedAt, args?, cancelled? }
		errors = {}, -- 주인을 알 수 없는 스레드의 오류
		owners = setmetatable({}, { __mode = "k" }), -- 스레드 → 오류를 모을 목록(세계의 taskErrors)
		seq = 0,
	}

	function timeline.now()
		return timeline.epoch
	end

	-- 시간만 흘린다(대기 스레드는 깨우지 않는다)
	function timeline.shift(seconds)
		timeline.osClock += seconds
		timeline.serverTime += seconds
		timeline.epoch += seconds
	end

	-- 스레드 하나를 seconds 뒤에 깨우도록 등록한다(args 가 있으면 처음 시작하는 스레드, 없으면 wait 중인 스레드)
	function timeline.schedule(thread, seconds, args)
		timeline.seq += 1
		table.insert(timeline.waiters, {
			thread = thread,
			due = timeline.epoch + math.max(seconds or 0, 0),
			seq = timeline.seq,
			startedAt = timeline.epoch,
			args = args,
		})
	end

	-- 호출한 스레드를 seconds 뒤(시간선 기준)에 깨운다. 돌려주는 값은 실제로 흐른 시간.
	-- 안전장치: Lune 의 메인 스레드도 yield 가 가능해서, 메인에서 기다리면 아무 출력 없이 프로세스가 끝나 버린다.
	-- 그래서 world.task.spawn / world.task.delay / timeline.spawn 으로 시작한(=등록된) 스레드에서만 기다릴 수 있게 한다.
	function timeline.wait(seconds)
		local thread = coroutine.running()
		if timeline.owners[thread] == nil then
			error(
				"timeline.wait: 기다릴 수 없는 스레드다(메인 스레드 등). world.task.spawn(fn) 또는 timeline.spawn(fn) 으로 시작한 스레드 안에서 불러야 한다",
				2
			)
		end
		timeline.schedule(thread, seconds, nil)
		return coroutine.yield()
	end

	-- 새 스레드로 fn 을 시작한다(첫 대기까지 즉시 실행). 오류는 timeline.errors 에 모은다(world.task.spawn 은 세계의 taskErrors 에 모은다).
	function timeline.spawn(fn, ...)
		local thread = coroutine.create(fn)
		timeline.owners[thread] = timeline.errors
		local ok, err = coroutine.resume(thread, ...)
		if not ok then
			table.insert(timeline.errors, tostring(err))
		end
		return thread
	end

	function timeline.pending()
		local count = 0
		for _, waiter in timeline.waiters do
			if not waiter.cancelled then
				count += 1
			end
		end
		return count
	end

	-- 도래한 대기 스레드를 (도래 시각, 등록 순서)대로 깨운다. 깨우는 도중 새로 등록된 대기는 다음 걸음에 처리한다(wait(0) 무한 루프 방지).
	function timeline.wake()
		local due, rest = {}, {}
		for _, waiter in timeline.waiters do
			if waiter.due <= timeline.epoch + TIME_EPSILON then
				table.insert(due, waiter)
			else
				table.insert(rest, waiter)
			end
		end
		timeline.waiters = rest
		table.sort(due, function(a, b)
			if a.due ~= b.due then
				return a.due < b.due
			end
			return a.seq < b.seq
		end)
		for _, waiter in due do
			if not waiter.cancelled then
				local ok, err
				if waiter.args ~= nil then
					ok, err = coroutine.resume(waiter.thread, table.unpack(waiter.args, 1, waiter.args.n))
				else
					ok, err = coroutine.resume(waiter.thread, timeline.epoch - waiter.startedAt)
				end
				if not ok then
					table.insert(timeline.owners[waiter.thread] or timeline.errors, tostring(err))
				end
			end
		end
	end

	return timeline
end

-- 시간선에 맞춰 fn 을 seconds 뒤 별도 스레드로 실행하는 함수(FakeMessagingService.newHub({ schedule = ... }) 용).
-- 서버 여러 대가 공유하는 허브는 공유 시간선으로 만든다:  newHub({ schedule = ServiceWorld.clockScheduler(clock) })
-- 도래한 스레드는 ServiceWorld.stepAll / world.advance(scheduler 모드)가 깨운다. 오류는 timeline.errors 에 모인다.
function ServiceWorld.clockScheduler(timeline)
	return function(seconds, fn)
		local thread = coroutine.create(fn)
		timeline.owners[thread] = timeline.errors
		timeline.schedule(thread, seconds, { n = 0 })
	end
end

-- 서버 여러 대(세계 여러 개)를 같은 걸음으로 흘린다. 시간선을 공유하면 한 번만 흐르고, 걸음마다 모든 시간선의 대기 스레드를
-- 깨운 뒤 모든 세계의 Heartbeat 를 발화한다. seconds 는 총 시간, step 은 걸음(기본 0.25).
function ServiceWorld.stepAll(worlds, seconds, step)
	step = step or DEFAULT_STEP
	local remaining = seconds
	while remaining > TIME_EPSILON do
		local dt = math.min(step, remaining)
		remaining -= dt
		local shifted = {}
		for _, world in worlds do
			if not shifted[world.timeline] then
				shifted[world.timeline] = true
				world.timeline.shift(dt)
			end
		end
		local woken = {}
		for _, world in worlds do
			if not woken[world.timeline] then
				woken[world.timeline] = true
				world.timeline.wake()
			end
		end
		for _, world in worlds do
			world.heartbeat(dt)
		end
	end
end

-- 시험용 가짜 Random(Roblox 의 Random.new). 같은 시드는 같은 수열.
local function newFakeRandom(seed)
	local state = (seed or 1) % 2147483647
	if state <= 0 then
		state += 2147483646
	end
	local random = {}
	function random.NextNumber(_self, minimum, maximum)
		state = (state * 48271) % 2147483647
		local unit = (state - 1) / 2147483646
		if minimum == nil then
			return unit
		end
		return minimum + (maximum - minimum) * unit
	end
	function random.NextInteger(self, minimum, maximum)
		return minimum + math.floor(random.NextNumber(self) * (maximum - minimum + 1))
	end
	return random
end

-- opts.config: { [섹션이름] = function(section) ... end }
--   설정을 바꿔서 경계값을 시험할 때(예: 최대 인원 4, 괴수 상한 1). 섹션 파일이 반환한 테이블을 Config 집계가 얼리기 직전에
--   함수가 직접 고친다(소스 문자열을 건드리지 않으므로 값이나 서식이 바뀌어도 깨지지 않는다). 없는 섹션 이름이면 오류.
-- opts.omitFactionServiceInCtx: true 면 ctx.Services 에서 FactionService 를 뺀다(RelationService.Init 실패 시험)
--
-- ■ 2a단계 확장(전부 추가 옵션이고 기본 동작은 1단계 그대로다)
-- opts.services = { "DataService", ... }  로드할 서비스 이름 목록(기본 { "FactionService", "RelationService" }). world.Services[이름] 으로 접근하고
--     world.ctx.Services 에 들어가며 world.init() 은 Priority(같으면 이름) 순서로 Init 한다. world.Faction / world.Relation 별칭은 로드했을 때만 있다.
--     world.start() 는 부트스트랩처럼 Init 에 성공한 서비스의 Start 를 각각 별도 스레드로 돌린다(실패 문자열 또는 nil).
-- opts.dataBackend = FakeDataStore.newBackend(...)   서버 여러 대가 공유하는 가짜 저장소(생략하면 이 세계 전용을 자동으로 만든다: world.dataBackend)
-- opts.serverName = "A", opts.jobId = "JOB-A"(기본 "JOB-" .. serverName, 빈 문자열도 가능), opts.isStudio = false, opts.epoch = 시작 epoch 초
--     → game:GetService("DataStoreService"):GetDataStore(이름) = backend:connect(serverName, 이름), HttpService:GenerateGUID(wrap)(결정적 "GUID-서버-n"),
--       RunService:IsStudio(), game.JobId, game:BindToClose(fn)(world.bindToCloseCallbacks, world.shutdown(예산초)),
--       Players:GetPlayerByUserId, Player:Kick(메시지)(world.kicks = { { player, message } }), os.time()(= floor(world.epoch)), Random.new(시드)
-- opts.scheduler = true   task.wait/delay 가 가짜 시계로 동작한다. world.advance(초) 가 시계를 걸음(opts.step, 기본 0.25초)마다 흘리며
--     도래한 대기 스레드를 깨우고 Heartbeat 를 발화한다. 대기는 world.task.spawn 으로 시작한 스레드 안에서만 가능하다.
--     생략하면 1단계 동작(task.wait 는 스레드를 영원히 멈추고, advance 는 시간만 더한다).
-- opts.sharedClock = ServiceWorld.newClock(...)   여러 세계가 같은 시간(os.clock · 서버 시간 · epoch)과 대기 목록을 공유한다.
--     ServiceWorld.stepAll({ worldA, worldB }, 초, 걸음) 으로 같은 걸음씩 흘린다.
-- 같은 세계에서 1단계 서비스(world.select)와 함께 돌릴 수 있다.
--
-- ■ 2b단계 확장(전부 추가 옵션, 기본 동작은 2a 그대로다. 계약: docs/stages/stage-2b.md §9.1)
-- opts.messagingHub = FakeMessagingService.newHub(...)   서버들이 공유하는 가짜 메시징 허브(생략하면 이 세계 전용 허브: 지연은 이 세계의 시간선, 자기 수신 켜짐).
--     game:GetService("MessagingService") = hub:connect(serverName) = world.messaging, 허브는 world.messagingHub.
-- opts.textService = FakeTextService.new(...)   가짜 TextService(생략하면 세계 전용 기본: 작성자 presence = 이 세계의 Players, 지연은 시간선). world.text.
--     game:GetService("TextService") = world.text. 전역 Enum.TextFilterContext = FakeTextService.TextFilterContext(PublicChat/PrivateChat, { Name, Value }).
-- world.clanCall(player, remoteName, ...) → 서버 콜백의 반환값들. remoteName 은 "Clan.Create" · "ClanCreate" · "Create" 모두 된다.
--     콜백이 도중에 멈추면(저장소·필터 대기) scheduler 모드에서 world.driveWorlds(기본 { world })를 걸음마다 흘려 끝낼 때까지 기다린다(world.callBudget 초, 기본 60 —
--     넘으면 오류). scheduler 가 아니면 멈춘 콜백은 오류. "Clan.GetState" 는 메모리만 읽는 동기 구간이라 멈추면 오류(world.invoke 와 같은 규약).
-- world.clanCallAsync(player, remoteName, ...) → { done, results(table.pack), error } 호출을 시작만 한다(경쟁 시험용, 시간은 시험이 흘린다).
-- world.clanState(player) = clanCall(player, "Clan.GetState") / world.clanStates(player) = Clan.StateChanged 로 본인에게 간 상태들(순서대로)
--
-- ■ 3b단계 확장(맵 생성 연결부 시험용. 전부 추가이고 기본 동작은 그대로다. 계약: docs/stages/stage-3b.md §12 test-support)
-- 가짜 Instance 가 넓어졌다: 클래스 계층 IsA(BasePart·Model·PVInstance), FindFirstChild(이름, 재귀)·FindFirstChildOfClass/WhichIsA·GetDescendants·ClearAllChildren·
--     Clone·IsDescendantOf·GetFullName·Destroy(자손까지, 파괴 표시)·GetAttributes·GetAttributeChangedSignal·GetPropertyChangedSignal·ChildAdded/ChildRemoved/Destroying,
--     태그(AddTag/RemoveTag/HasTag/GetTags), BasePart(CFrame·Size·Position·Anchored 기본값, GetPivot/PivotTo), Model(PrimaryPart, GetPivot/PivotTo),
--     WaitForChild(이름, 시간제한 — 시간제한이 있으면 없을 때 nil), 자식 이름으로 읽기(instance.Name 이 속성이 아니면 같은 이름의 자식).
-- 가짜 전역(스크립트 환경): Vector3·Vector3int16·Vector2·CFrame·Region3·Region3int16·Color3·UDim·UDim2·Enum(Material·PartType·SurfaceType 은 닫힌 목록, FromName)·typeof
--     (tests/support/MapWorld.luau). typeof(가짜 Instance) = "Instance".
-- world.workspace = 가짜 Workspace Instance(Name "Workspace"): GetServerTimeNow, 자식 Terrain(class "Terrain"), Attribute·시그널을 가진다. world.terrain = 가짜 Terrain
--     (FillBlock/WriteVoxels/Clear 호출 기록·지연·실패 주입 — tests/support/FakeTerrain.luau). opts.terrain = { FakeTerrain 옵션 } 으로 주입한다
--     (Shift = timeline.shift, Wait = task.wait 가 기본으로 연결된다. 지연: Delay·DelayMode, 실패: Fail, 최대 블록: MaxBlockSize 등).
-- world.CollectionService(AddTag/RemoveTag/HasTag/GetTags/GetTagged: DataModel 에 붙은 인스턴스만, 등록 순서), game:GetService("CollectionService"/"Workspace"/"ServerStorage"/"ServerScriptService").
-- world.serverFolder = ServerScriptService/Server 폴더: Services 와(src/server/Map 이 있으면) Map 이 들어 있다 → 서비스의 script.Parent.Parent:WaitForChild("Map") 이 풀린다.
--     opts.serverMapDir 로 Map 폴더의 디스크 경로를 바꾼다(기본 "src/server/Map"; 폴더가 없으면 마운트하지 않는다).
--     9a: src/server/Destruction(PieceFactory·SiteBuilder)도 같은 방식으로 world.serverDestructionFolder 에 마운트된다(DestructionService 가 script.Parent.Parent:WaitForChild("Destruction") 로 찾는다).
-- world.addRealModel(id, partCount?) = ServerStorage/Models/<id> 실제 모델 흉내(ModelFactory.hasReal 이 참이 된다). world.load("Shared/Logic/X") · world.load("Server/Map/MapBuilder") =
--     트리에서 ModuleScript 를 찾아 같은 가짜 환경에서 require 한다(world.require 와 같은 캐시). world.moduleAt(경로) = 인스턴스. world.isDestroyed(instance).
-- world.defineGetter(instance, 이름, fn): 그 이름의 속성을 읽을 때마다 fn() 을 부른다(Terrain.MaxExtents 처럼 살아 있는 값).
-- world.runSource(source, parent?) 는 parent 가 있으면 그 아래에 둔 ModuleScript 로 실행한다(script.Parent 경로 시험).
-- 시간: opts.scheduler = true 일 때만 task.delay/wait 가 시계를 따른다(워치독·시간 분할 시험은 scheduler 모드가 필요). task.cancel 은 대기 목록에서도 뺀다.
--
-- ■ 4단계 확장(전부 추가 옵션, 기본 동작은 그대로다. 계약: docs/stages/stage-4.md §9.1·§12. 자세한 사용법·규칙은 tests/support/CombatWorld.luau 머리말)
-- opts.overrides = { [서비스이름] = 표 } 또는 function(world) → 표   파일 대신 주입하는 서비스(이름이 opts.services 에 있으면 그 파일을 읽지 않고, 없으면 추가한다).
--     값 false 는 "그 서비스는 없다"(opts.services 에 있어도 읽지 않고 ctx.Services 에도 넣지 않는다). world.Services·ctx.Services 에 들어가고 Priority 순서로 Init/Start 된다.
-- opts.combat = true | { fakes = { "SpawnService", ... } | "all", diedMode = "immediate"|"deferred"|"manual" }   전투 시험 부품 설치:
--     가짜 workspace:Raycast·RaycastParams·Enum.RaycastFilterType, 가짜 캐릭터·Humanoid·더미(world.addCharacter/addDummy/addPart/spawnCharacter),
--     world.fireEvent(player, 리모트이름, ...), 진짜 같은 지연 큐(world.task.defer → world.flush), 가짜 서비스(world.fakes). fakes 는 overrides 보다 약하다.
-- world.defineSetter(instance, 이름, fn): 그 이름의 속성에 값을 쓸 때마다 fn(값) 을 부른다(Humanoid.Health 처럼 쓰기에 규칙이 있는 속성).
--
-- ■ 5a단계 확장(괴수 시험 부품. 전부 추가 옵션이고 opts.monster 를 켤 때만 동작한다. 계약: docs/stages/stage-5a.md §9.1. 자세한 사용법은 tests/support/MonsterWorld.luau 머리말)
-- opts.monster = true | { fakes = { "SpawnService", ... } | "all", diedMode = ..., spawnPoints = { 점... } | "default" }
--     opts.combat 를 안 주면 { fakes = monster.fakes, diedMode = monster.diedMode } 로 전투 부품을 같이 켠다(opts.combat = false 와는 함께 못 쓴다).
--     더해지는 것: 가짜 workspace:GetPartBoundsInRadius + OverlapParams, 모델 GetBoundingBox/GetExtentsSize, CollectionService:GetInstanceAddedSignal/RemovedSignal,
--     Instance.new("Humanoid") 가 체력 규칙을 가진 가짜 Humanoid(속성 쓰기 기록), world.addMonster/spawnMonster, 가짜 서비스 확장(ShopService 업그레이드 레벨·
--     MapService isNavigable 주입·괴수 스폰 점·SpawnService 게이트 기록).
--
-- ■ 5b단계 확장(감지 공유·비행 시험 부품. 전부 추가 옵션이고 opts.detectflight 를 켤 때만 동작한다. 계약: docs/stages/stage-5b.md §9.1. 자세한 사용법은 tests/support/DetectFlightWorld.luau 머리말)
-- opts.detectflight = true | { fakes = { ... } | "all", diedMode = ..., spawnPoints = ..., fakeRelation = true }
--     opts.monster 를 안 주면 { fakes = detectflight.fakes(기본 SpawnService·ShopService·PointsService·MapService), spawnPoints = "default" } 로 괴수 부품을 같이 켠다(opts.monster = false 와는 함께 못 쓴다).
--     더해지는 것: world.addHuman/addVehicle/addSeat/seat/unseat/destroyVehicle, world.setDetectionScale/setDetectionRange/setPhase/setSpawnHeld/toggleFlight,
--     world.fired(리모트)(보낸 번호별 수신자·진영·페이로드), world.rootWrites(모델)(루트 CFrame·속도 쓰기 기록), world.step(초)(서버 시계 + Heartbeat; 걸음 크기는 world.stepSize).
--     world.step 은 이 옵션이 없으면 원래대로 걸음 크기 숫자다.
-- ■ 6a단계 확장(차량 시험 부품. 전부 추가 옵션이고 opts.vehicle 을 켤 때만 동작한다. 계약: docs/stages/stage-6a.md §9.1. 자세한 사용법은 tests/support/VehicleWorld.luau 머리말)
-- opts.vehicle = true | { fakes, fakeRelation, plan = false, bases, vehicles, fakeModelFactory, strictNetworkOwner, sitIgnoresDisabled, sitMovesCharacter, unseatOnDeath, trackRoots, registerRaycastTargets }
--     opts.detectflight 를 안 주면 vehicle 옵션에서 5b 부품을 같이 켠다(opts.detectflight = false 와는 함께 못 쓴다). opts.scheduler 를 안 주면 true 로 켠다.
--     더해지는 것: Seat/VehicleSeat·ProximityPrompt·Explosion 가짜, BasePart:SetNetworkOwner/GetNetworkOwner, workspace:GetPartBoundsInBox, 회전을 아는 Model:GetBoundingBox, PivotTo 기록,
--     가짜 MapService 의 SummonPads·Spawn.Vehicles 계획, world.unlock/lock·trigger·leaveSeat·touchSit·vehicles·summonVehicle·exitVehicle·vehicleState·vehicleLog·explosions·failVehicleCreate 등.
-- ■ 6b단계 확장(투사체·차량 무기 시험 부품. 전부 추가 옵션이고 opts.projectile 을 켤 때만 동작한다. 계약: docs/stages/stage-6b.md §9.1. 자세한 사용법은 tests/support/ProjectileWorld.luau 머리말)
-- opts.projectile = true | { vehicle = { 6a 차량 옵션 }, fakes, fakeRelation, diedMode, skipDefaultVehicles = true(기본), randomSequence = { 0 이상 1 미만 수... } }
--     opts.vehicle 을 안 주면 projectile 옵션에서 6a 부품을 같이 켠다(opts.vehicle = false 와는 함께 못 쓴다). 기본으로 맵 기본 차량 스폰은 건너뛴다(skipDefaultVehicles = false 로 끈다).
--     더해지는 것: 회전을 아는 선분 Raycast·GetPartBoundsInRadius, world.addTarget(표)(폭발 대상: 캐릭터·더미·괴수·차량·좌석 탑승자)·addDrivenVehicle·boardVehicle·setVehicleCFrame·addGround,
--     world.stepFrames, world.fireClientLog·spawnedSends·endedSends, 고정 수열 Random(world.setRandomSequence), 차량 무기 리모트 도우미(fireVehicle·aimVehicle·reloadVehicle·weaponState).
-- ■ 6c단계 확장(항공 차량 시험 부품. 전부 추가 옵션이고 opts.aircraft 를 켤 때만 동작한다. 계약: docs/stages/stage-6c.md §9.1. 자세한 사용법은 tests/support/AircraftWorld.luau 머리말)
-- opts.aircraft = true | { vehicle = { 6a 차량 옵션 }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence }
--     opts.projectile 을 안 주면 aircraft 옵션에서 6b 부품을 같이 켠다(opts.projectile = false 와는 함께 못 쓴다). 기지(bases)를 안 주면 AircraftWorld.defaultBases()(지상 기지 + Air 패드 4곳 공군기지).
--     더해지는 것: world.addAirPilot·addAircraft·setAircraftGroundY·moveVehicle·stepAircraft·crashAircraft·flyAircraft.
-- ■ 7a단계 확장(함선 시험 부품. 전부 추가 옵션이고 opts.ship 을 켤 때만 동작한다. 계약: docs/stages/stage-7a.md §9.1. 자세한 사용법은 tests/support/ShipWorld.luau 머리말)
-- opts.ship = true | { vehicle = { 6a 차량 옵션 }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence }
--     opts.projectile 을 안 주면 ship 옵션에서 6b 부품을 같이 켠다(opts.projectile = false 와는 함께 못 쓴다). opts.aircraft 와 함께 켤 수도 있다. 기지(bases)를 안 주면 ShipWorld.defaultBases()(지상 기지 + 함선 지점 3곳 해군기지).
--     더해지는 것: world.addShipCaptain·addShip·setNavigable·setWaterY·waterY·hullCenterY·setShipSpawns·moveVehicle·stepShip·sailShip·anchoredWrites·isAnchored, 가짜 MapService 의 getPlan().Terrain.Water.
-- ■ 7b단계 확장(항공모함 갑판 시험 부품. 전부 추가 옵션이고 opts.carrier 를 켤 때만 동작한다. 계약: docs/stages/stage-7b.md §9.1. 자세한 사용법은 tests/support/CarrierWorld.luau 머리말)
-- opts.carrier = true | { vehicle = { 6a 차량 옵션 }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence }
--     opts.ship 과 opts.aircraft 를 (안 줬으면) 같은 옵션으로 같이 켠다(기본 기지 = 지상 기지 + 공군기지 + 해군기지). opts.ship = false 와는 함께 못 쓴다.
--     더해지는 것: world.addCarrier·carrierId·deckPadWorld·deckSpawnWorld·standOnDeck·setCarrierSpeed·stepRepair·oversizedAircraft·spawnOverride·spawnPlayer·respawn·spawnChoiceCalls,
--     가짜 SpawnService 의 registerSpawnOverride(없을 때만), 진짜 SpawnService 가 있으면 world.addPlayer 가 스폰용 플레이어(LoadCharacterAsync 등)를 만든다.
-- ■ 8단계 확장(기지 방공·구조물 HP 시험 부품. 전부 추가 옵션이고 opts.base 를 켤 때만 동작한다. 계약: docs/stages/stage-8.md §9.1. 자세한 사용법은 tests/support/BaseWorld.luau 머리말)
-- opts.base = true | { bases = { 기지... }, vehicle = { 6a 차량 옵션 }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence, queryable = false, fakeMonster = false }
--     opts.projectile 을 안 주면 base 옵션에서 6b 부품을 같이 켠다(opts.projectile = false 와는 함께 못 쓴다). 기지(bases)를 안 주면 BaseWorld.defaultBases()(지상·공군·해군 기지 셋).
--     더해지는 것: 구조물·방공 패드가 있는 가짜 기지와 인스턴스(Workspace.Map.Bases)·가짜 MapService 계획(Hash)·가짜 MonsterService(Attacked·isMonster·getStats)·world.addMonster({ ... })·monsterAttack·setMonsterStats·
--     stepBase·stepAntiAir·fastForward·installBases·regenerateMap·structureHp·baseFolderAttrs·structureAttr·statusEvents·shots·damageLog 등.
-- ■ 9a단계 확장(건물 파괴 시험 부품. 전부 추가 옵션이고 opts.destruction 을 켤 때만 동작한다. 계약: docs/stages/stage-9a.md §9.1. 자세한 사용법은 tests/support/DestructionWorld.luau 머리말)
-- opts.destruction = true | { buildings = { 건물 레코드... }, base = { 8단계 옵션 }, models = { [건물 종류] = 모델 이름 } }
--     opts.base 를 안 주면 destruction 옵션에서 base = true 를 같이 켠다(opts.base = false 와는 함께 못 쓴다).
--     더해지는 것: 가짜 plan.Buildings 4채와 프록시 파트(Tag.MapBuilding·Attr.BuildingId)·world.proxy/pieces/pieceCount/siteInfo/explode(Exploded 발화, 진짜 ProjectileService 가 없으면 가짜 신호)/
--     moveMonster/stepDestruction/fastForward(복구 1800초용)/debrisSent/removedSignals/installBuildingModel(가짜 ServerStorage.Models.Buildings·StringValue·HttpService:JSONDecode) 등.
-- ■ 10a단계 확장(민간인 파밍·민간 차량 소환 시험 부품. 전부 추가 옵션이고 opts.farm 을 켤 때만 동작한다. 계약: docs/stages/stage-10a.md §9. 자세한 사용법은 tests/support/FarmWorld.luau 머리말)
-- opts.farm = true | { buildings = { 건물 레코드... }, fakeDestruction = false, ground = false | 윗면 y | 표 | 함수 }
--     opts.destruction 을 안 주면 farm 옵션에서 destruction = true 를 같이 켠다(opts.destruction = false 와는 함께 못 쓴다).
--     더해지는 것: 집 셋 + CityMid 의 가짜 plan.Buildings 와 프록시 파트·가짜 DestructionService(getSite·PiecesRemoved·SiteRestored, 진짜가 목록에 없을 때만)·지면 Raycast 주입(world.setFarmGround)·
--     FarmService.setRandom 주입 도우미(world.setFarmRandom·farmRandomFor)·world.triggerFarm/farmPrompt/addCivilianAt/nearHouse/farmBreak/farmRestore/farmResultsTo/farmStatesTo/stepFarm 등. src/server/Farm 도 world.serverFarmFolder 로 마운트된다.
-- ■ 10b단계 확장(민간인 건설·경보·차량 개조 시험 부품. 전부 추가 옵션이고 opts.build / opts.mod 를 켤 때만 동작한다. 계약: docs/stages/stage-10b.md §9. 자세한 사용법은 tests/support/BuildWorld.luau·ModWorld.luau 머리말)
-- opts.build = true | { ground = false | 윗면 y | 표 | 함수, fakeClan = false }   opts.mod = true | { camoGround = nil | 표 | 함수 | false }
--     opts.farm 을 안 주면 build·mod 옵션에서 farm = true 를 같이 켠다(opts.farm = false 와는 함께 못 쓴다). 둘은 따로도, 함께도 켤 수 있다.
--     build: 건설 시험 자리·world.addBuilder/addSoldier/standAt/crossPath/addBuildMonster·world.buildPlace/buildRemove/buildGetState(호출 기록 world.buildCalls)·world.baseEdge/spawnXZ·world.buildAlarmsTo/buildSends·
--            world.stepBuild(경보 점검 시계)·가짜 ClanService(진짜 ClanService 가 목록에 없을 때만, 진짜 RelationService.areSameClan 에 훅 — world.setClan)·world.buildModels/buildModel. src/server/Build 도 world.serverBuildFolder 로 마운트된다.
--     mod:   개조 시험 자리·world.addModder/addModVehicle/addDefaultVehicle/boardDriver/moveVehicleTo·world.grantMod/unlockMod/giveLoadoutWeapon·world.modInstall/modGetState(호출 기록 world.modCalls)·
--            world.modsOf/mountedWeapon/camoOf/mountVisuals·world.fireMounted·world.setCamoSurface/setTerrainColor(위장막 지면 Raycast 주입)·world.stepCamo(샘플링 시계).
-- ■ 11단계 확장(무전 시험 부품. 추가 옵션이고 opts.radio 를 켤 때만 동작한다. 계약: docs/stages/stage-11.md §9.1. 자세한 사용법은 tests/support/RadioWorld.luau 머리말)
-- opts.radio = true | { voiceDefault = true, addDelay = 0, voiceDelay = 0 }   opts.scheduler 를 안 주면 true 로 켠다(AddUserAsync·음성 조회가 yield 한다. opts.scheduler = false 와는 함께 못 쓴다).
--     가짜 game:GetService("TextChatService"/"VoiceChatService")·Instance.new("TextChannel")·world.text.channels/membersOf/failAddFor·world.voice.setEnabled/addMic·world.audio.wires/audibleTo·
--     world.radioCall/radioFire/radioState/radioStates/stepRadio. src/server/Radio 도 world.serverRadioFolder 로 마운트된다. 다른 부품(진영·단계·클랜)은 시험이 opts.services·opts.combat 로 고른다.
-- opts.patches = { ["Shared/Data/Vehicles"] = function(module) ... end }   모듈 경로(Shared/... 또는 Server/...)별로, 그 모듈을 읽은 직후(Config 섹션 변경과 같은 시점) 반환 표를 고치는 함수.
--     ServiceWorld.oversizedAircraft(ID 또는 목록) 가 항공기 Size = "Oversized" 주입 값을 만든다(= CarrierWorld.oversizedAircraft).
-- opts.patches 용: 항공기 ID(목록)의 Data/Vehicles Size 를 "Oversized" 로 바꾸는 값(CarrierWorld.oversizedAircraft)
ServiceWorld.oversizedAircraft = CarrierWorld.oversizedAircraft

function ServiceWorld.new(opts)
	opts = opts or {}
	local buildOpts = nil
	if opts.build ~= nil and opts.build ~= false then
		buildOpts = type(opts.build) == "table" and opts.build or {}
	end
	local modOpts = nil
	if opts.mod ~= nil and opts.mod ~= false then
		modOpts = type(opts.mod) == "table" and opts.mod or {}
	end
	if buildOpts ~= nil or modOpts ~= nil then
		if opts.farm == false then
			error(
				"opts.build·opts.mod 는 10a 파밍 부품(opts.farm)이 필요하다: opts.farm = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.farm == nil then
			opts = table.clone(opts)
			opts.farm = true
		end
	end
	local farmOpts = nil
	if opts.farm ~= nil and opts.farm ~= false then
		farmOpts = type(opts.farm) == "table" and opts.farm or {}
		if opts.destruction == false then
			error(
				"opts.farm 은 9a 건물 부품(opts.destruction)이 필요하다: opts.destruction = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.destruction == nil then
			opts = table.clone(opts)
			opts.destruction = true
		end
	end
	local destructionOpts = nil
	if opts.destruction ~= nil and opts.destruction ~= false then
		destructionOpts = type(opts.destruction) == "table" and opts.destruction or {}
		if opts.base == false then
			error(
				"opts.destruction 은 8단계 기지 부품(opts.base)이 필요하다: opts.base = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.base == nil then
			opts = table.clone(opts)
			opts.base = DestructionWorld.baseOptions(destructionOpts)
		end
	end
	local baseOpts = nil
	if opts.base ~= nil and opts.base ~= false then
		baseOpts = type(opts.base) == "table" and opts.base or {}
		if opts.projectile == false then
			error(
				"opts.base 는 6b 부품(opts.projectile)이 필요하다: opts.projectile = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.projectile == nil then
			opts = table.clone(opts)
			opts.projectile = BaseWorld.projectileOptions(baseOpts)
		end
	end
	local carrierOpts = nil
	if opts.carrier ~= nil and opts.carrier ~= false then
		carrierOpts = type(opts.carrier) == "table" and opts.carrier or {}
		if opts.ship == false or opts.aircraft == false then
			error(
				"opts.carrier 는 7a 함선(opts.ship)·6c 항공(opts.aircraft) 부품이 필요하다: false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.projectile == false then
			error(
				"opts.carrier 는 6b 부품(opts.projectile)이 필요하다: opts.projectile = false 와 함께 쓸 수 없다",
				2
			)
		end
		opts = table.clone(opts)
		if opts.ship == nil then
			opts.ship = CarrierWorld.commonOptions(carrierOpts)
		end
		if opts.aircraft == nil then
			opts.aircraft = CarrierWorld.commonOptions(carrierOpts)
		end
	end
	local shipOpts = nil
	if opts.ship ~= nil and opts.ship ~= false then
		shipOpts = type(opts.ship) == "table" and opts.ship or {}
		if opts.projectile == false then
			error(
				"opts.ship 는 6b 부품(opts.projectile)이 필요하다: opts.projectile = false 와 함께 쓸 수 없다",
				2
			)
		end
	end
	local aircraftOpts = nil
	if opts.aircraft ~= nil and opts.aircraft ~= false then
		aircraftOpts = type(opts.aircraft) == "table" and opts.aircraft or {}
		if opts.projectile == false then
			error(
				"opts.aircraft 는 6b 부품(opts.projectile)이 필요하다: opts.projectile = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.projectile == nil and shipOpts == nil then
			opts = table.clone(opts)
			opts.projectile = AircraftWorld.projectileOptions(aircraftOpts)
		end
	end
	if shipOpts ~= nil and opts.projectile == nil then
		opts = table.clone(opts)
		opts.projectile = ShipWorld.projectileOptions(shipOpts, aircraftOpts)
	end
	local projectileOpts = nil
	if opts.projectile ~= nil and opts.projectile ~= false then
		projectileOpts = type(opts.projectile) == "table" and opts.projectile or {}
		if opts.vehicle == false then
			error(
				"opts.projectile 는 6a 부품(opts.vehicle)이 필요하다: opts.vehicle = false 와 함께 쓸 수 없다",
				2
			)
		end
		opts = table.clone(opts)
		if opts.vehicle == nil then
			opts.vehicle = ProjectileWorld.vehicleOptions(projectileOpts)
		end
		if projectileOpts.skipDefaultVehicles ~= false then
			opts.config = ProjectileWorld.withSkipDefaultVehicles(opts.config)
		end
	end
	local vehicleOpts = nil
	if opts.vehicle ~= nil and opts.vehicle ~= false then
		vehicleOpts = type(opts.vehicle) == "table" and opts.vehicle or {}
		if opts.detectflight == false then
			error(
				"opts.vehicle 는 5b 부품(opts.detectflight)이 필요하다: opts.detectflight = false 와 함께 쓸 수 없다",
				2
			)
		end
		opts = table.clone(opts)
		if opts.detectflight == nil then
			opts.detectflight = VehicleWorld.detectflightOptions(vehicleOpts)
		end
		if opts.scheduler == nil then
			opts.scheduler = true
		end
	end
	local detectOpts = nil
	if opts.detectflight ~= nil and opts.detectflight ~= false then
		detectOpts = type(opts.detectflight) == "table" and opts.detectflight or {}
		if opts.monster == false then
			error(
				"opts.detectflight 는 괴수 부품(opts.monster)이 필요하다: opts.monster = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.monster == nil then
			opts = table.clone(opts)
			opts.monster = DetectFlightWorld.monsterOptions(detectOpts)
		end
	end
	local monsterOpts = nil
	if opts.monster ~= nil and opts.monster ~= false then
		monsterOpts = type(opts.monster) == "table" and opts.monster or {}
		if opts.combat == false then
			error(
				"opts.monster 는 전투 부품(opts.combat)이 필요하다: opts.combat = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.combat == nil then
			opts = table.clone(opts)
			opts.combat = { fakes = monsterOpts.fakes, diedMode = monsterOpts.diedMode }
		end
	end
	local radioOpts = nil
	if opts.radio ~= nil and opts.radio ~= false then
		radioOpts = type(opts.radio) == "table" and opts.radio or {}
		if opts.scheduler == false then
			error(
				"opts.radio 는 가짜 시계(opts.scheduler)가 필요하다: opts.scheduler = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.scheduler == nil then
			opts = table.clone(opts)
			opts.scheduler = true
		end
	end
	local world = {}

	-- 시간은 시간선(timeline)이 갖고, world.clock / world.serverTime / world.epoch 는 그 값을 읽고 쓴다(시간선을 공유하는 세계들이 같은 값을 본다)
	local timeline = opts.sharedClock or ServiceWorld.newClock({ epoch = opts.epoch })
	world.timeline = timeline
	local timeFields = { clock = "osClock", serverTime = "serverTime", epoch = "epoch" }
	setmetatable(world, {
		__index = function(_, key)
			local field = timeFields[key]
			if field ~= nil then
				return timeline[field]
			end
			return nil
		end,
		__newindex = function(self, key, value)
			local field = timeFields[key]
			if field ~= nil then
				timeline[field] = value
			else
				rawset(self, key, value)
			end
		end,
	})

	world.logs = {} -- print 출력(Log.info/debug)
	world.warnings = {} -- warn 출력(Log.warn/error)
	world.taskErrors = {} -- task.spawn 으로 실행된 함수의 오류(실제 Roblox 에서는 출력창에만 찍힌다)
	world.fired = {} -- RemoteEvent:FireAllClients / FireClient 기록
	world.yieldAttempts = 0 -- 가짜 task.wait 가 불린 횟수
	world.nextUserId = 100
	world.kicks = {} -- Player:Kick 기록: { { player = Player, message = 문자열 }, ... }
	world.bindToCloseCallbacks = {} -- game:BindToClose 로 등록된 함수들
	world.scheduler = opts.scheduler == true
	world.stepSize = opts.step or DEFAULT_STEP -- 스케줄러가 시간을 흘리는 걸음(초)
	world.step = world.stepSize -- 5b: opts.detectflight 를 켜면 world.step(초) 함수가 된다(걸음 크기는 world.stepSize)
	world.serverName = opts.serverName or "A"
	world.jobId = opts.jobId or ("JOB-" .. world.serverName)
	world.isStudio = opts.isStudio == true -- 시험이 도중에 바꿔도 된다(RunService:IsStudio 가 읽는다)
	world.dataBackend = opts.dataBackend -- nil 이면 처음 쓸 때 만든다
	world.guidCount = 0

	local instanceData = setmetatable({}, { __mode = "k" })

	----------------------------------------------------------------
	-- 가짜 task: spawn 은 첫 yield 까지 즉시 실행하고 오류는 격리한다(Roblox 와 같다)
	----------------------------------------------------------------
	world.task = {}

	function world.task.spawn(fnOrThread, ...)
		local thread = fnOrThread
		if type(fnOrThread) == "function" then
			thread = coroutine.create(fnOrThread)
		end
		if timeline.owners[thread] == nil then
			timeline.owners[thread] = world.taskErrors
		end
		local ok, err = coroutine.resume(thread, ...)
		if not ok then
			table.insert(world.taskErrors, tostring(err))
		end
		return thread
	end

	function world.task.defer(fn, ...)
		return world.task.spawn(fn, ...)
	end

	-- 스레드를 멈추고 대기 목록에서도 뺀다(scheduler 모드에서 의미가 있다)
	function world.task.cancel(thread)
		for _, waiter in timeline.waiters do
			if waiter.thread == thread then
				waiter.cancelled = true
			end
		end
		if coroutine.status(thread) == "suspended" then
			coroutine.close(thread)
		end
	end

	if world.scheduler then
		-- 시간선 기반: 대기한 스레드는 world.advance 가 흘린 시간이 지나면 깨어난다
		function world.task.delay(seconds, fn, ...)
			local thread = coroutine.create(fn)
			timeline.owners[thread] = world.taskErrors
			timeline.schedule(thread, seconds, table.pack(...))
			return thread
		end

		function world.task.wait(seconds)
			world.yieldAttempts += 1
			return timeline.wait(seconds)
		end
	else
		function world.task.delay(_seconds, fn, ...)
			return world.task.spawn(fn, ...)
		end

		-- 호출한 스레드를 멈춘다(재개하지 않는다). 동기 구간 안에서 불리면 world.invoke 가 잡아낸다.
		function world.task.wait(_seconds)
			world.yieldAttempts += 1
			coroutine.yield()
			return 0
		end
	end

	----------------------------------------------------------------
	-- 가짜 RBXScriptSignal
	----------------------------------------------------------------
	function world.newSignal()
		local signal = { handlers = {} }

		function signal.Connect(self, fn)
			local connection = { Connected = true, fn = fn }
			function connection.Disconnect(conn)
				conn.Connected = false
			end
			table.insert(self.handlers, connection)
			return connection
		end

		-- 시험 쪽에서 이벤트를 일으키는 용도(실제 Roblox 의 RBXScriptSignal 에는 없다)
		function signal.Fire(self, ...)
			for _, connection in table.clone(self.handlers) do
				if connection.Connected then
					world.task.spawn(connection.fn, ...)
				end
			end
		end

		function signal.Count(self)
			local count = 0
			for _, connection in self.handlers do
				if connection.Connected then
					count += 1
				end
			end
			return count
		end

		return signal
	end

	----------------------------------------------------------------
	-- 가짜 Instance(이름·부모·자식·Attribute·태그·임의 속성·BasePart/Model 기본)
	-- 3b 확장: 클래스 계층 IsA, 재귀 FindFirstChild, Clone, 시그널(ChildAdded/ChildRemoved/Destroying/속성/Attribute), 피벗. 설명은 파일 머리말.
	----------------------------------------------------------------
	local instanceMeta = { __rbxtype = "Instance" }
	local methods = {}

	-- 이벤트처럼 읽히는 이름(처음 읽을 때 가짜 시그널을 만든다)
	local EVENT_NAMES = { ChildAdded = true, ChildRemoved = true, Destroying = true }
	local BASE_PART_CLASSES = {
		Part = true,
		MeshPart = true,
		WedgePart = true,
		CornerWedgePart = true,
		TrussPart = true,
		Seat = true,
		VehicleSeat = true,
		SpawnLocation = true,
		Terrain = true,
	}

	local function lazySignal(map, key)
		local signal = map[key]
		if signal == nil then
			signal = world.newSignal()
			map[key] = signal
		end
		return signal
	end

	-- 클래스별 기본 속성(엔진이 채워 주는 값). 시험이 읽는 것만 둔다.
	local function defaultProps(className)
		if BASE_PART_CLASSES[className] then
			local props = {
				CFrame = MapWorld.CFrame.identity,
				PivotOffset = MapWorld.CFrame.identity,
				Size = MapWorld.Vector3.new(4, 1, 2),
				Anchored = false,
				CanCollide = true,
				CastShadow = true,
				Transparency = 0,
			}
			if className == "Part" then
				props.Shape = MapWorld.Enum.PartType.Block
			end
			return props
		end
		return {}
	end

	function methods.FindFirstChild(self, name, recursive)
		for _, child in instanceData[self].children do
			if instanceData[child].Name == name then
				return child
			end
		end
		if recursive then
			for _, child in instanceData[self].children do
				local found = methods.FindFirstChild(child, name, true)
				if found ~= nil then
					return found
				end
			end
		end
		return nil
	end

	-- 실제 Roblox 에서는 영원히 기다린다. 시험에서는 즉시 오류로 드러낸다. 시간제한이 있으면(실제 엔진처럼) 없을 때 nil 을 돌려준다.
	function methods.WaitForChild(self, name, timeout)
		local child = methods.FindFirstChild(self, name)
		if child == nil then
			if timeout ~= nil then
				return nil
			end
			error("WaitForChild 가 영원히 기다릴 것이다: " .. instanceData[self].Name .. "." .. name, 2)
		end
		return child
	end

	function methods.FindFirstChildOfClass(self, className)
		for _, child in instanceData[self].children do
			if instanceData[child].ClassName == className then
				return child
			end
		end
		return nil
	end

	function methods.FindFirstChildWhichIsA(self, className)
		for _, child in instanceData[self].children do
			if methods.IsA(child, className) then
				return child
			end
		end
		return nil
	end

	function methods.GetChildren(self)
		return table.clone(instanceData[self].children)
	end

	function methods.GetDescendants(self)
		local out = {}
		local function walk(instance)
			for _, child in instanceData[instance].children do
				table.insert(out, child)
				walk(child)
			end
		end
		walk(self)
		return out
	end

	function methods.IsA(self, className)
		local class = instanceData[self].ClassName
		if class == className or className == "Instance" then
			return true
		end
		if className == "BasePart" then
			return BASE_PART_CLASSES[class] == true
		elseif className == "PVInstance" then
			return BASE_PART_CLASSES[class] == true or class == "Model" or class == "Workspace"
		elseif className == "Model" then
			return class == "Workspace"
		elseif className == "GuiObject" then
			return class == "Frame" or class == "TextLabel" or class == "TextButton" or class == "ScrollingFrame"
		end
		return false
	end

	function methods.IsDescendantOf(self, ancestor)
		local current = instanceData[self].parent
		while current ~= nil do
			if current == ancestor then
				return true
			end
			current = instanceData[current].parent
		end
		return false
	end

	function methods.GetFullName(self)
		local parts = {}
		local current = self
		while current ~= nil do
			table.insert(parts, 1, instanceData[current].Name)
			current = instanceData[current].parent
		end
		return table.concat(parts, ".")
	end

	function methods.SetAttribute(self, name, value)
		if type(name) ~= "string" then
			error("SetAttribute: 이름은 문자열이어야 한다", 2)
		end
		local data = instanceData[self]
		local old = data.attrs[name]
		data.attrs[name] = value
		table.insert(data.attrLog, { name, value })
		if old ~= value and data.attrSignals[name] ~= nil then
			data.attrSignals[name]:Fire()
		end
	end

	function methods.GetAttribute(self, name)
		return instanceData[self].attrs[name]
	end

	function methods.GetAttributes(self)
		return table.clone(instanceData[self].attrs)
	end

	function methods.GetAttributeChangedSignal(self, name)
		return lazySignal(instanceData[self].attrSignals, name)
	end

	function methods.GetPropertyChangedSignal(self, name)
		return lazySignal(instanceData[self].propSignals, name)
	end

	function methods.AddTag(self, tag)
		world.CollectionService:AddTag(self, tag)
	end

	function methods.RemoveTag(self, tag)
		world.CollectionService:RemoveTag(self, tag)
	end

	function methods.HasTag(self, tag)
		return world.CollectionService:HasTag(self, tag)
	end

	function methods.GetTags(self)
		return world.CollectionService:GetTags(self)
	end

	-- 부모를 바꾼다(주인 쪽 목록 갱신 + ChildRemoved/ChildAdded 발화). 자기 자신·자손을 부모로 삼는 순환은 거절한다.
	local function setParent(instance, value)
		local data = instanceData[instance]
		if data.parent == value then
			return
		end
		if value ~= nil then
			local current = value
			while current ~= nil do
				if current == instance then
					error(
						"가짜 Instance: "
							.. data.Name
							.. " 을(를) 자기 자신 또는 자손의 자식으로 만들 수 없다(순환)",
						3
					)
				end
				current = instanceData[current].parent
			end
		end
		local old = data.parent
		if old ~= nil then
			local oldData = instanceData[old]
			local index = table.find(oldData.children, instance)
			if index ~= nil then
				table.remove(oldData.children, index)
			end
			if oldData.signals.ChildRemoved ~= nil then
				oldData.signals.ChildRemoved:Fire(instance)
			end
		end
		data.parent = value
		if value ~= nil then
			local newData = instanceData[value]
			table.insert(newData.children, instance)
			if newData.signals.ChildAdded ~= nil then
				newData.signals.ChildAdded:Fire(instance)
			end
		end
		if world.parentHook ~= nil then
			world.parentHook(instance) -- 5a: 태그 시그널(GetInstanceAddedSignal)이 세계에 들어오고 나감을 알아챈다(opts.monster 일 때만 있다)
		end
	end

	-- 자손까지 파괴 표시(Destroying 발화 → 자식 → 부모 끊기). 파괴된 인스턴스도 다시 Parent 를 줄 수 있다(기존 시험을 깨지 않으려는 관대함).
	function methods.Destroy(self)
		local data = instanceData[self]
		if data.destroyed then
			return
		end
		data.destroyed = true
		if data.signals.Destroying ~= nil then
			data.signals.Destroying:Fire()
		end
		for _, child in table.clone(data.children) do
			methods.Destroy(child)
		end
		setParent(self, nil)
	end

	function methods.ClearAllChildren(self)
		for _, child in table.clone(instanceData[self].children) do
			methods.Destroy(child)
		end
	end

	-- Player:Kick(메시지): 실제로 내보내지는 않고 기록만 한다(내보내는 것까지 보려면 시험이 world.removePlayer 를 부른다)
	function methods.Kick(self, message)
		table.insert(world.kicks, { player = self, message = message })
	end

	-- 깊은 복사(부모는 비어 있다). 속성·Attribute·자식을 복사한다. 태그·시그널 연결은 복사하지 않는다.
	function methods.Clone(self)
		local data = instanceData[self]
		local copy = world.newInstance(data.ClassName, data.Name)
		local copyData = instanceData[copy]
		for key, value in data.props do
			copyData.props[key] = value
		end
		for key, value in data.attrs do
			copyData.attrs[key] = value
		end
		for _, child in data.children do
			local childCopy = methods.Clone(child)
			setParent(childCopy, copy)
		end
		return copy
	end

	-- 피벗: BasePart = CFrame × PivotOffset. Model = PrimaryPart 의 피벗(없으면 항등). 이동하면 모든 BasePart 자손이 같은 변환을 받는다.
	function methods.GetPivot(self)
		local data = instanceData[self]
		if BASE_PART_CLASSES[data.ClassName] then
			return data.props.CFrame * data.props.PivotOffset
		end
		local primary = data.props.PrimaryPart
		if primary ~= nil then
			return methods.GetPivot(primary)
		end
		return MapWorld.CFrame.identity
	end

	function methods.PivotTo(self, target)
		local data = instanceData[self]
		if BASE_PART_CLASSES[data.ClassName] then
			data.props.CFrame = target * data.props.PivotOffset:Inverse()
			return
		end
		local delta = target * methods.GetPivot(self):Inverse()
		for _, descendant in methods.GetDescendants(self) do
			local descendantData = instanceData[descendant]
			if BASE_PART_CLASSES[descendantData.ClassName] then
				descendantData.props.CFrame = delta * descendantData.props.CFrame
			end
		end
	end

	function world.isDestroyed(instance)
		return instanceData[instance].destroyed == true
	end

	-- name 속성을 읽을 때마다 fn() 의 값을 돌려준다(Terrain.MaxExtents 같은 살아 있는 값)
	function world.defineGetter(instance, name, fn)
		instanceData[instance].getters[name] = fn
	end

	-- name 속성에 값을 쓸 때마다 fn(값) 을 부른다(값은 props 에 저장하지 않는다. 읽기는 defineGetter 가 맡는다)
	function world.defineSetter(instance, name, fn)
		instanceData[instance].setters[name] = fn
	end

	function instanceMeta.__index(self, key)
		local data = instanceData[self]
		if key == "Parent" then
			return data.parent
		elseif key == "Name" then
			return data.Name
		elseif key == "ClassName" then
			return data.ClassName
		end
		local getter = data.getters[key]
		if getter ~= nil then
			return getter()
		end
		local prop = data.props[key]
		if prop ~= nil then
			return prop
		end
		if key == "Position" and BASE_PART_CLASSES[data.ClassName] then
			return data.props.CFrame.Position
		elseif EVENT_NAMES[key] then
			return lazySignal(data.signals, key)
		end
		local method = methods[key]
		if method ~= nil then
			return method
		end
		-- 실제 엔진처럼 속성이 아니면 같은 이름의 자식을 돌려준다(workspace.Terrain)
		return methods.FindFirstChild(self, key)
	end

	function instanceMeta.__newindex(self, key, value)
		local data = instanceData[self]
		if key == "Parent" then
			setParent(self, value)
			return
		end
		local setter = data.setters[key]
		if setter ~= nil then
			setter(value)
			return
		end
		local old
		if key == "Name" then
			old = data.Name
			data.Name = value
		elseif key == "Position" and BASE_PART_CLASSES[data.ClassName] then
			old = data.props.CFrame
			data.props.CFrame = (old - old.Position) + value
			key = "CFrame"
		else
			old = data.props[key]
			data.props[key] = value
		end
		if old ~= value and data.propSignals[key] ~= nil then
			data.propSignals[key]:Fire()
		end
	end

	function world.newInstance(className, name)
		local instance = {}
		instanceData[instance] = {
			ClassName = className,
			Name = name or className,
			children = {},
			attrs = {},
			attrLog = {},
			parent = nil,
			props = defaultProps(className),
			getters = {},
			setters = {},
			signals = {}, -- 이벤트 이름 → 시그널
			propSignals = {}, -- 속성 이름 → 시그널
			attrSignals = {}, -- Attribute 이름 → 시그널
		}
		return setmetatable(instance, instanceMeta)
	end

	world.InstanceLib = {}

	function world.InstanceLib.new(className, parent)
		if parent ~= nil then
			error("Instance.new 의 두 번째 인자는 금지다(프로젝트 규칙)", 2)
		end
		local instance = world.newInstance(className)
		if className == "RemoteEvent" then
			instance.OnServerEvent = world.newSignal()
			instance.FireAllClients = function(_self, ...)
				table.insert(world.fired, { remote = instanceData[instance].Name, all = true, args = table.pack(...) })
			end
			instance.FireClient = function(_self, player, ...)
				table.insert(
					world.fired,
					{ remote = instanceData[instance].Name, player = player, args = table.pack(...) }
				)
			end
		end
		return instance
	end

	----------------------------------------------------------------
	-- 가짜 서비스(Players / RunService / ReplicatedStorage)
	----------------------------------------------------------------
	world.Players = world.newInstance("Players")
	world.Players.PlayerAdded = world.newSignal()
	world.Players.PlayerRemoving = world.newSignal()
	world.Players.GetPlayers = function(self)
		local list = {}
		for _, child in instanceData[self].children do
			if instanceData[child].ClassName == "Player" then
				table.insert(list, child)
			end
		end
		return list
	end

	world.RunService = world.newInstance("RunService")
	world.RunService.Heartbeat = world.newSignal()
	world.RunService.IsServer = function()
		return true
	end
	world.RunService.IsClient = function()
		return false
	end
	world.RunService.IsStudio = function()
		return world.isStudio
	end

	world.Players.GetPlayerByUserId = function(self, userId)
		for _, player in world.Players.GetPlayers(self) do
			if player.UserId == userId then
				return player
			end
		end
		return nil
	end

	world.ReplicatedStorage = world.newInstance("ReplicatedStorage")

	-- 가짜 HttpService: 결정적 GUID("GUID-서버-n", wrap 이 false 가 아니면 중괄호로 감싼다)
	world.HttpService = world.newInstance("HttpService")
	world.HttpService.GenerateGUID = function(_self, wrap)
		world.guidCount += 1
		local guid = string.format("GUID-%s-%d", world.serverName, world.guidCount)
		if wrap ~= false then
			return "{" .. guid .. "}"
		end
		return guid
	end

	-- 가짜 DataStoreService: 이 서버(serverName)가 보는 저장소. 저장소 본체(backend)는 서버끼리 공유할 수 있다.
	local function getBackend()
		if world.dataBackend == nil then
			world.dataBackend = FakeDataStore.newBackend({ now = timeline.now, sleep = timeline.wait })
		end
		return world.dataBackend
	end
	world.DataStoreService = world.newInstance("DataStoreService")
	world.DataStoreService.GetDataStore = function(_self, name, _scope)
		if type(name) ~= "string" or name == "" then
			error("GetDataStore: 이름은 비어 있지 않은 문자열이어야 한다", 2)
		end
		return getBackend():connect(world.serverName, name)
	end

	-- 가짜 MessagingService / TextService(2b). 지정하지 않으면 이 세계 전용을 만든다.
	world.messagingHub = opts.messagingHub
		or FakeMessagingService.newHub({
			schedule = ServiceWorld.clockScheduler(timeline),
			now = timeline.now,
			spawn = function(fn, ...)
				return world.task.spawn(fn, ...)
			end,
		})
	world.messaging = world.messagingHub:connect(world.serverName)
	world.text = opts.textService
		or FakeTextService.new({
			presence = function(userId)
				return world.Players:GetPlayerByUserId(userId) ~= nil
			end,
			sleep = function(seconds)
				return timeline.wait(seconds)
			end,
		})
	-- 열거형: TextFilterContext 는 FakeTextService 것, 나머지(Material·PartType·SurfaceType 등)는 MapWorld.Enum 이 돌려준다
	world.Enum = setmetatable({ TextFilterContext = FakeTextService.TextFilterContext }, { __index = MapWorld.Enum })

	-- 3b: 가짜 Workspace(Instance) + Terrain + 서비스 인스턴스 + CollectionService
	world.ServerStorage = world.newInstance("ServerStorage")
	world.ServerScriptService = world.newInstance("ServerScriptService")
	world.workspace = world.newInstance("Workspace", "Workspace")
	world.workspace.GetServerTimeNow = function(_self)
		return world.serverTime
	end
	local dataModelRoots = {
		[world.workspace] = true,
		[world.ReplicatedStorage] = true,
		[world.ServerStorage] = true,
		[world.ServerScriptService] = true,
		[world.Players] = true,
	}
	local function isLiveInstance(instance)
		if instanceData[instance].destroyed then
			return false
		end
		local current = instance
		while instanceData[current].parent ~= nil do
			current = instanceData[current].parent
		end
		return dataModelRoots[current] == true
	end
	world.CollectionService = MapWorld.newCollectionService({ isLive = isLiveInstance })

	local terrainOptions = table.clone(opts.terrain or {})
	if terrainOptions.Shift == nil then
		terrainOptions.Shift = timeline.shift
	end
	if terrainOptions.Wait == nil then
		terrainOptions.Wait = function(seconds)
			return world.task.wait(seconds)
		end
	end
	if terrainOptions.Clock == nil then
		terrainOptions.Clock = function()
			return world.clock
		end
	end
	world.terrain = FakeTerrain.new(terrainOptions)
	local terrainInstance = world.newInstance("Terrain", "Terrain")
	FakeTerrain.bind(terrainInstance, world.terrain, world.defineGetter)
	terrainInstance.Parent = world.workspace

	local services = {
		PhysicsService = {
			IsCollisionGroupRegistered = function()
				return true
			end,
			CollisionGroupSetCollidable = function() end,
		},
		Players = world.Players,
		RunService = world.RunService,
		ReplicatedStorage = world.ReplicatedStorage,
		HttpService = world.HttpService,
		DataStoreService = world.DataStoreService,
		MessagingService = world.messaging,
		TextService = world.text,
		CollectionService = world.CollectionService,
		Workspace = world.workspace,
		ServerStorage = world.ServerStorage,
		ServerScriptService = world.ServerScriptService,
	}
	world.game = {
		Workspace = world.workspace,
		JobId = world.jobId,
		GetService = function(_self, name)
			local service = services[name]
			if service == nil then
				error("가짜 game:GetService 에 없는 서비스: " .. tostring(name), 2)
			end
			return service
		end,
		BindToClose = function(_self, fn)
			table.insert(world.bindToCloseCallbacks, fn)
		end,
	}
	----------------------------------------------------------------
	-- 디스크의 폴더를 Rojo 규칙으로 가짜 인스턴스 트리로 올린다(init.luau 가 있으면 폴더 자체가 ModuleScript)
	----------------------------------------------------------------
	local function mountDir(dirPath, name)
		local entries = fs.readDir(dirPath)
		table.sort(entries)
		local initSource = nil
		for _, entry in entries do
			if entry == "init.luau" then
				initSource = dirPath .. "/" .. entry
			end
		end
		local instance
		if initSource ~= nil then
			instance = world.newInstance("ModuleScript", name)
			instanceData[instance].source = initSource
		else
			instance = world.newInstance("Folder", name)
		end
		for _, entry in entries do
			local path = dirPath .. "/" .. entry
			if fs.isDir(path) then
				mountDir(path, entry).Parent = instance
			elseif string.sub(entry, -5) == ".luau" and string.sub(entry, 1, 5) ~= "init." then
				local child = world.newInstance("ModuleScript", string.sub(entry, 1, -6))
				instanceData[child].source = path
				child.Parent = instance
			end
		end
		return instance
	end

	----------------------------------------------------------------
	-- 가짜 require: ModuleScript 인스턴스의 소스를 가짜 환경으로 로드해서 한 번만 실행한다
	----------------------------------------------------------------
	local cache = {}
	local configOverrides = opts.config or {}
	local patches = opts.patches
	local appliedOverrides = {}

	local mapGlobals = MapWorld.globals() -- Vector3·CFrame·Region3·Color3·UDim2·typeof 등(상태 없는 값이라 모듈이 공유한다)

	local function makeEnvironment(scriptInstance)
		return {
			Vector3 = mapGlobals.Vector3,
			Vector3int16 = mapGlobals.Vector3int16,
			Vector2 = mapGlobals.Vector2,
			CFrame = mapGlobals.CFrame,
			Region3 = mapGlobals.Region3,
			Region3int16 = mapGlobals.Region3int16,
			Color3 = mapGlobals.Color3,
			UDim = mapGlobals.UDim,
			UDim2 = mapGlobals.UDim2,
			typeof = mapGlobals.typeof,
			game = world.game,
			workspace = world.workspace,
			script = scriptInstance,
			require = function(target)
				return world.require(target)
			end,
			task = world.task,
			Instance = world.InstanceLib,
			Enum = world.Enum,
			os = setmetatable({
				clock = function()
					return world.clock
				end,
				time = function(dateTable)
					if dateTable ~= nil then
						return realOsTime(dateTable)
					end
					return math.floor(world.epoch)
				end,
			}, { __index = os }),
			Random = {
				new = function(seed)
					if world.randomHook ~= nil then
						return world.randomHook(seed, scriptInstance) -- 6b: 고정 수열(opts.projectile 일 때만 있다)
					end
					return newFakeRandom(seed)
				end,
			},
			RaycastParams = world.RaycastParams, -- opts.combat 일 때만 있다(CombatWorld.installServer)
			OverlapParams = world.OverlapParams, -- opts.monster 일 때만 있다(MonsterWorld.installServer)
			print = function(...)
				table.insert(world.logs, joinArgs(...))
			end,
			warn = function(...)
				table.insert(world.warnings, joinArgs(...))
			end,
		}
	end

	-- 소스 문자열을 서비스와 같은 가짜 환경에서 실행해 반환값을 돌려준다(환경 주입 확인용, 2b)
	-- parent 가 있으면 ModuleScript 를 그 아래에 둔다(script.Parent.Parent 같은 경로를 시험할 때).
	function world.runSource(source, parent)
		local scriptInstance = world.newInstance("ModuleScript", "RunSource")
		if parent ~= nil then
			scriptInstance.Parent = parent
		end
		local chunk = luau.load(source, { environment = makeEnvironment(scriptInstance), debugName = "runSource" })
		return chunk()
	end

	function world.require(target)
		local data = instanceData[target]
		if data == nil or data.source == nil then
			error("가짜 require: ModuleScript 가 아니다: " .. tostring(target), 2)
		end
		local hit = cache[target]
		if hit ~= nil then
			return hit.value
		end
		local chunk =
			luau.load(fs.readFile(data.source), { environment = makeEnvironment(target), debugName = data.source })
		local entry = {}
		cache[target] = entry
		entry.value = chunk()

		-- opts.patches: 모듈 경로(Shared/... · Server/...)로 지정한 시험용 수정(Config 섹션 변경과 같은 시점, 반환 표가 얼기 전)
		if patches ~= nil then
			local names = {}
			local current = target
			while current ~= nil do
				table.insert(names, 1, instanceData[current].Name)
				current = instanceData[current].parent
			end
			local from = table.find(names, "Shared") or table.find(names, "Server")
			if from ~= nil then
				local patch = patches[table.concat(names, "/", from)]
				if patch ~= nil then
					patch(entry.value)
				end
			end
		end

		-- Config 섹션이면 집계가 얼리기 전에 시험용 설정 변경을 적용한다
		local parent = target.Parent
		if parent ~= nil and instanceData[parent].source == "src/shared/Config/init.luau" then
			local override = configOverrides[target.Name]
			if override ~= nil then
				override(entry.value)
				appliedOverrides[target.Name] = true
			end
		end
		return entry.value
	end

	----------------------------------------------------------------
	-- 트리 구성 + 서비스 로드(Init 은 world.init 으로 따로)
	----------------------------------------------------------------
	local shared = mountDir("src/shared", "Shared")
	shared.Parent = world.ReplicatedStorage
	-- 서버 폴더(= Rojo 의 ServerScriptService/Server): Services 와 Map. 서비스는 script.Parent.Parent:WaitForChild("Map") 으로 도우미 모듈 폴더를 찾는다.
	world.serverFolder = world.newInstance("Folder", "Server")
	world.serverFolder.Parent = world.ServerScriptService
	world.servicesFolder = mountDir("src/server/Services", "Services")
	world.servicesFolder.Parent = world.serverFolder
	local serverMapDir = opts.serverMapDir or "src/server/Map"
	if fs.isDir(serverMapDir) then
		world.serverMapFolder = mountDir(serverMapDir, "Map")
		world.serverMapFolder.Parent = world.serverFolder
	end
	-- 5a: 괴수 몸 도우미(src/server/Monster). 서비스 폴더 밖이라 자동 로드되지 않고 MonsterService 가 script.Parent.Parent:WaitForChild("Monster") 로 찾는다
	if fs.isDir("src/server/Monster") then
		world.serverMonsterFolder = mountDir("src/server/Monster", "Monster")
		world.serverMonsterFolder.Parent = world.serverFolder
	end
	-- 6a: 차량 몸·기본 차량 도우미(src/server/Vehicle). VehicleService 가 script.Parent.Parent:WaitForChild("Vehicle") 로 찾는다
	if fs.isDir("src/server/Vehicle") then
		world.serverVehicleFolder = mountDir("src/server/Vehicle", "Vehicle")
		world.serverVehicleFolder.Parent = world.serverFolder
	end
	-- 9a: 건물 파괴 도우미(src/server/Destruction). DestructionService 가 script.Parent.Parent:WaitForChild("Destruction") 로 찾는다
	if fs.isDir("src/server/Destruction") then
		world.serverDestructionFolder = mountDir("src/server/Destruction", "Destruction")
		world.serverDestructionFolder.Parent = world.serverFolder
	end
	-- 10a: 파밍 지점·민간 소환 배치 도우미(src/server/Farm). FarmService·VehicleService 가 script.Parent.Parent:WaitForChild("Farm") 로 찾는다
	if fs.isDir("src/server/Farm") then
		world.serverFarmFolder = mountDir("src/server/Farm", "Farm")
		world.serverFarmFolder.Parent = world.serverFolder
	end
	-- 10b: 건설 지면·경보 도우미(src/server/Build). BuildService 가 script.Parent.Parent:WaitForChild("Build") 로 찾는다(폴더가 없으면 마운트하지 않는다)
	if fs.isDir("src/server/Build") then
		world.serverBuildFolder = mountDir("src/server/Build", "Build")
		world.serverBuildFolder.Parent = world.serverFolder
	end
	-- 11: 무전 텍스트 채널·음성 연결 도우미(src/server/Radio). RadioService 가 script.Parent.Parent:WaitForChild("Radio") 로 찾는다(폴더가 없으면 마운트하지 않는다)
	if fs.isDir("src/server/Radio") then
		world.serverRadioFolder = mountDir("src/server/Radio", "Radio")
		world.serverRadioFolder.Parent = world.serverFolder
	end

	-- 트리에서 "Shared/Logic/X" · "Server/Map/MapBuilder" · "Server/Services/X" 경로의 인스턴스를 찾는다(없으면 오류)
	function world.moduleAt(path)
		local current
		for index, part in string.split(path, "/") do
			if index == 1 then
				if part == "Shared" then
					current = shared
				elseif part == "Server" then
					current = world.serverFolder
				else
					error("world.moduleAt: 경로는 Shared/ 또는 Server/ 로 시작해야 한다: " .. path, 2)
				end
			else
				current = current:FindFirstChild(part)
				if current == nil then
					error("world.moduleAt: 경로에 없다: " .. path .. " (" .. part .. ")", 2)
				end
			end
		end
		return current
	end

	-- moduleAt 의 ModuleScript 를 서비스와 같은 가짜 환경에서 require 한다
	function world.load(path)
		return world.require(world.moduleAt(path))
	end

	-- ServerStorage/Models/<id> 에 실제 모델 흉내를 둔다(ModelFactory.hasReal·create 의 실제 모델 경로 시험). partCount 개의 BasePart 자식을 가진다(기본 1).
	function world.addRealModel(id, partCount)
		local models = world.ServerStorage:FindFirstChild("Models")
		if models == nil then
			models = world.newInstance("Folder", "Models")
			models.Parent = world.ServerStorage
		end
		local model = world.newInstance("Model", id)
		for index = 1, partCount or 1 do
			local part = world.newInstance("Part", "RealPart" .. index)
			part.Parent = model
		end
		model.PrimaryPart = model:FindFirstChildOfClass("Part")
		model.Parent = models
		return model
	end

	-- 4단계: 전투 시험 부품(가짜 Raycast·캐릭터·지연 큐 등). 모듈을 읽기 전에 설치한다(스크립트 환경의 RaycastParams 전역 때문).
	if opts.combat ~= nil and opts.combat ~= false then
		CombatWorld.installServer(world, opts.combat)
	end
	-- 5a: 괴수 시험 부품(전투 부품 뒤, 모듈을 읽기 전)
	if monsterOpts ~= nil then
		MonsterWorld.installServer(world, monsterOpts, { methods = methods, isLive = isLiveInstance })
	end
	-- 5b: 감지 공유·비행 시험 부품(괴수 부품 위에)
	if detectOpts ~= nil then
		DetectFlightWorld.installServer(world, detectOpts, { stepAll = ServiceWorld.stepAll })
	end
	-- 6a: 차량 시험 부품(5b 부품 위에)
	if vehicleOpts ~= nil then
		VehicleWorld.installServer(world, vehicleOpts, { methods = methods, isLive = isLiveInstance })
	end
	-- 6b: 투사체 시험 부품(6a 부품 위에)
	if projectileOpts ~= nil then
		ProjectileWorld.installServer(world, projectileOpts, { newFakeRandom = newFakeRandom })
	end
	-- 6c: 항공 시험 부품(6b 부품 위에)
	if aircraftOpts ~= nil then
		AircraftWorld.installServer(world, aircraftOpts)
	end
	-- 7a: 함선 시험 부품(6b 부품 위에, 6c 와 함께 켜면 그 뒤)
	if shipOpts ~= nil then
		ShipWorld.installServer(world, shipOpts)
	end
	-- 7b: 항모 갑판 시험 부품(7a 함선·6c 항공 부품 위에)
	if carrierOpts ~= nil then
		CarrierWorld.installServer(world, carrierOpts)
	end
	-- 8: 기지 방공·구조물 시험 부품(6b 투사체 부품 위에)
	if baseOpts ~= nil then
		BaseWorld.installServer(world, baseOpts)
	end
	-- 9a: 건물 파괴 시험 부품(8단계 기지 부품 위에)
	if destructionOpts ~= nil then
		DestructionWorld.installServer(world, destructionOpts)
	end
	-- 10a: 파밍 시험 부품(9a 건물 파괴 부품 위에)
	if farmOpts ~= nil then
		FarmWorld.installServer(world, farmOpts)
	end
	-- 10b: 건설·개조 시험 부품(10a 파밍 부품 위에)
	if buildOpts ~= nil then
		BuildWorld.installServer(world, buildOpts)
	end
	if modOpts ~= nil then
		ModWorld.installServer(world, modOpts)
	end

	-- 11: 무전 시험 부품(가짜 TextChatService·VoiceChatService·오디오 객체). 모듈을 읽기 전에 서비스 표에 넣는다
	if radioOpts ~= nil then
		RadioWorld.installServer(world, radioOpts, services)
	end

	world.Config = world.require(shared:FindFirstChild("Config"))
	for sectionName in configOverrides do
		if not appliedOverrides[sectionName] then
			error("opts.config 에 없는 Config 섹션: " .. sectionName, 2)
		end
	end

	-- 서비스 로드(opts.services 순서대로 require). 부트스트랩처럼 서비스 이름 = 모듈의 Name 또는 파일 이름.
	world.Services = {}
	local serviceEntries = {} -- { name, service }

	-- 4단계: 주입 서비스(opts.overrides 표 또는 함수) + 가짜 서비스(opts.combat.fakes, overrides 보다 약하다)
	local overrideTable = {}
	if opts.combat ~= nil and opts.combat ~= false then
		world.fakes = CombatWorld.makeFakes(world, opts.combat)
		if monsterOpts ~= nil then
			MonsterWorld.extendFakes(world, world.fakes, monsterOpts) -- 5a: 업그레이드 레벨·isNavigable 주입·게이트 기록 등
		end
		if detectOpts ~= nil then
			DetectFlightWorld.extendFakes(world, world.fakes, detectOpts) -- 5b: 가짜 RelationService(옵션)
		end
		if vehicleOpts ~= nil then
			VehicleWorld.extendFakes(world, world.fakes, vehicleOpts) -- 6a: 기지 SummonPads·Spawn.Vehicles 계획·ModelFactory 감싸기
		end
		if shipOpts ~= nil then
			ShipWorld.extendFakes(world, world.fakes, shipOpts) -- 7a: 기본 항행 판정·계획 Terrain.Water
		end
		if carrierOpts ~= nil then
			CarrierWorld.extendFakes(world, world.fakes, carrierOpts) -- 7b: 가짜 SpawnService 의 registerSpawnOverride
		end
		if baseOpts ~= nil then
			BaseWorld.extendFakes(world, world.fakes, baseOpts) -- 8: 가짜 MapService 계획 Hash·가짜 MonsterService
		end
		if destructionOpts ~= nil then
			local listed = {}
			for _, listedName in opts.services or { "FactionService", "RelationService" } do
				listed[listedName] = true
			end
			DestructionWorld.extendFakes(world, world.fakes, destructionOpts, listed) -- 9a: 가짜 plan.Buildings·(진짜가 없으면) 가짜 ProjectileService.Exploded
			if farmOpts ~= nil then
				FarmWorld.extendFakes(world, world.fakes, farmOpts, listed) -- 10a: 파밍 집 건물·(진짜가 없으면) 가짜 DestructionService
			end
		end
		if buildOpts ~= nil then
			local listed = {}
			for _, listedName in opts.services or { "FactionService", "RelationService" } do
				listed[listedName] = true
			end
			BuildWorld.extendFakes(world, world.fakes, buildOpts, listed) -- 10b: (진짜가 없으면) 가짜 ClanService
		end
		for name, fake in world.fakes do
			overrideTable[name] = fake
		end
	end
	if opts.overrides ~= nil then
		local given = opts.overrides
		if type(given) == "function" then
			given = given(world)
		end
		for name, value in given or {} do
			overrideTable[name] = value
		end
	end

	local function addService(moduleName, service)
		local name = service.Name or moduleName
		world.Services[name] = service
		table.insert(serviceEntries, { name = name, service = service })
	end

	local listedModules = {}
	for _, moduleName in opts.services or { "FactionService", "RelationService" } do
		listedModules[moduleName] = true
		local override = overrideTable[moduleName]
		if override == false then
			continue -- 이 서비스는 없다
		elseif override ~= nil then
			addService(moduleName, override)
		else
			local module = world.servicesFolder:FindFirstChild(moduleName)
			if module == nil then
				error("opts.services 에 있는 서비스 파일이 없다: " .. tostring(moduleName), 2)
			end
			addService(moduleName, world.require(module))
		end
	end
	local extraNames = {}
	for name, override in overrideTable do
		if not listedModules[name] and override ~= false then
			table.insert(extraNames, name)
		end
	end
	table.sort(extraNames)
	for _, name in extraNames do
		addService(name, overrideTable[name])
	end
	world.Faction = world.Services.FactionService -- 1단계 별칭(로드했을 때만)
	world.Relation = world.Services.RelationService
	if carrierOpts ~= nil then
		CarrierWorld.attachServices(world, carrierOpts) -- 7b: SpawnService.registerSpawnOverride 호출 기록
	end
	if baseOpts ~= nil then
		BaseWorld.attachServices(world, baseOpts) -- 8: ProjectileService.spawn 호출 기록·CombatService.Damaged 기록
	end
	if destructionOpts ~= nil then
		DestructionWorld.attachServices(world, destructionOpts) -- 9a: DestructionService.PiecesRemoved·SiteRestored 기록
	end

	world.ctx = {
		Config = world.Config,
		Services = table.clone(world.Services),
	}
	if opts.omitFactionServiceInCtx then
		world.ctx.Services.FactionService = nil
	end

	-- Priority 오름차순(같으면 이름순)
	table.sort(serviceEntries, function(a, b)
		local pa, pb = a.service.Priority or DEFAULT_PRIORITY, b.service.Priority or DEFAULT_PRIORITY
		if pa ~= pb then
			return pa < pb
		end
		return a.name < b.name
	end)

	-- 부트스트랩(init.server.luau)과 같은 순서(Priority 오름차순)로 Init. 실패하면 오류 문자열을, 성공이면 nil 을 돌려준다.
	local initialized = {}
	function world.init()
		local failures = {}
		initialized = {}
		for _, entry in serviceEntries do
			local init = entry.service.Init
			if init == nil then
				table.insert(initialized, entry)
			else
				local ok, err = xpcall(init, debug.traceback, world.ctx)
				if ok then
					table.insert(initialized, entry)
				else
					table.insert(failures, entry.name .. ": " .. tostring(err))
				end
			end
		end
		if #failures > 0 then
			return table.concat(failures, "\n")
		end
		return nil
	end

	-- Init 에 성공한 서비스의 Start 를 Priority 순서로, 서비스마다 별도 스레드로 시작한다(부트스트랩과 같다).
	-- Start 가 중간에 대기하면 scheduler 모드에서 world.advance 로 시간을 흘려 진행시킨다. 첫 대기 전에 실패한 Start 의 오류 문자열(없으면 nil)을 돌려준다.
	world.startFailures = {}
	function world.start()
		for _, entry in initialized do
			local start = entry.service.Start
			if start ~= nil then
				world.task.spawn(function()
					local ok, err = xpcall(start, debug.traceback, world.ctx)
					if not ok then
						table.insert(world.startFailures, entry.name .. ": " .. tostring(err))
					end
				end)
			end
		end
		if #world.startFailures > 0 then
			return table.concat(world.startFailures, "\n")
		end
		return nil
	end

	----------------------------------------------------------------
	-- 조작 도우미
	----------------------------------------------------------------
	-- userId 를 생략하면 새 번호를 준다(같은 사용자의 재접속 시험은 같은 userId 를 넘긴다)
	function world.addPlayer(name, userId)
		local player = world.newInstance("Player", name)
		if userId == nil then
			world.nextUserId += 1
			userId = world.nextUserId
		end
		player.UserId = userId
		player.Parent = world.Players
		world.Players.PlayerAdded:Fire(player)
		return player
	end

	-- 실제 Roblox 순서: PlayerRemoving 발화 → 이후 Parent 가 nil
	function world.removePlayer(player)
		world.Players.PlayerRemoving:Fire(player)
		player.Parent = nil
	end

	function world.remote(name)
		local folder = world.ReplicatedStorage:FindFirstChild("Remotes")
		if folder == nil then
			return nil
		end
		return folder:FindFirstChild(name)
	end

	-- 클라이언트가 RemoteFunction 을 호출한 것처럼 서버 콜백을 부른다. 코루틴 안에서 돌려서 yield 를 검사한다:
	-- 서버 콜백이 중간에 멈추면(동기 구간 위반) 오류를 던진다. 돌려주는 값은 서버의 반환값들이다.
	function world.invoke(player, remoteName, ...)
		local remote = world.remote(remoteName)
		if remote == nil then
			error("원격 호출 대상 없음: " .. remoteName, 2)
		end
		local callback = remote.OnServerInvoke
		if callback == nil then
			error("OnServerInvoke 가 설정되지 않았다: " .. remoteName, 2)
		end
		local thread = coroutine.create(callback)
		local packed = table.pack(coroutine.resume(thread, player, ...))
		if not packed[1] then
			error("서버 콜백 오류: " .. tostring(packed[2]), 2)
		end
		if coroutine.status(thread) ~= "dead" then
			error("서버 콜백이 yield 했다(동기 구간 위반): " .. remoteName, 2)
		end
		return table.unpack(packed, 2, packed.n)
	end

	-- 2b단계 클랜 리모트. 이름은 "Clan.Create" · "ClanCreate" · "Create" 모두 받는다.
	local function clanRemoteName(name)
		local candidates = { name, "Clan." .. name }
		if string.sub(name, 1, 4) == "Clan" then
			table.insert(candidates, "Clan." .. string.sub(name, 5))
		end
		for _, candidate in candidates do
			if world.remote(candidate) ~= nil then
				return candidate
			end
		end
		error("원격 호출 대상 없음: " .. name, 3)
	end

	world.driveWorlds = { world } -- clanCall 이 기다릴 때 함께 흘릴 세계들(서버 여러 대면 시험이 바꾼다)
	world.callBudget = 60 -- clanCall 이 기다리는 최대 시간(초, 시험 안전장치)

	function world.clanCallAsync(player, remoteName, ...)
		local name = clanRemoteName(remoteName)
		local callback = world.remote(name).OnServerInvoke
		if callback == nil then
			error("OnServerInvoke 가 설정되지 않았다: " .. name, 2)
		end
		local call = { done = false, name = name }
		world.task.spawn(function(...)
			local packed = table.pack(pcall(callback, player, ...))
			if packed[1] then
				call.results = table.pack(table.unpack(packed, 2, packed.n))
			else
				call.error = tostring(packed[2])
				call.results = { n = 0 }
			end
			call.done = true
		end, ...)
		return call
	end

	function world.clanCall(player, remoteName, ...)
		local call = world.clanCallAsync(player, remoteName, ...)
		if not call.done then
			if call.name == "Clan.GetState" then
				error("서버 콜백이 yield 했다(동기 구간 위반): " .. call.name, 2)
			end
			if not world.scheduler then
				error(
					"서버 콜백이 멈췄다: scheduler 모드(opts.scheduler = true)가 아니면 기다릴 수 없다: "
						.. call.name,
					2
				)
			end
			local waited = 0
			while not call.done and waited < world.callBudget - TIME_EPSILON do
				ServiceWorld.stepAll(world.driveWorlds, world.stepSize, world.stepSize)
				waited += world.stepSize
			end
			if not call.done then
				error(
					string.format("서버 콜백이 %d초 안에 끝나지 않았다: %s", world.callBudget, call.name),
					2
				)
			end
		end
		if call.error ~= nil then
			error("서버 콜백 오류: " .. call.error, 2)
		end
		return table.unpack(call.results, 1, call.results.n)
	end

	function world.clanState(player)
		return world.clanCall(player, "Clan.GetState")
	end

	-- Clan.StateChanged 로 그 플레이어에게 간 상태 테이블들(보낸 순서)
	function world.clanStates(player)
		local list = {}
		for _, record in world.firedTo(player, "Clan.StateChanged") do
			table.insert(list, record.args[1])
		end
		return list
	end

	function world.select(player, faction)
		return world.invoke(player, "Faction.Select", faction)
	end

	-- 2a단계 리모트(전부 world.invoke 라서 서버 콜백이 yield 하면 오류로 드러난다)
	function world.shopPurchase(player, itemId)
		return world.invoke(player, "Shop.Purchase", itemId)
	end

	function world.shopUpgrade(player, monsterId, upgradeId)
		return world.invoke(player, "Shop.Upgrade", monsterId, upgradeId)
	end

	function world.getProfile(player)
		return world.invoke(player, "Data.GetProfile")
	end

	-- 그 플레이어 본인에게(FireClient) 간 이벤트 기록: { { remote, player, args }, ... }. remoteName 을 생략하면 모든 리모트.
	function world.firedTo(player, remoteName)
		if remoteName ~= nil and world.resolveRemoteName ~= nil then
			remoteName = world.resolveRemoteName(remoteName) -- 4단계: Names.Remote 의 키("CombatHit")도 받는다
		end
		local list = {}
		for _, record in world.fired do
			if record.player == player and (remoteName == nil or record.remote == remoteName) then
				table.insert(list, record)
			end
		end
		return list
	end

	-- Heartbeat 한 번. deltaTime 을 생략하면 직전 Heartbeat 이후 advance 로 흐른 시간을 넣는다(프레임 사이에 흐른 시간).
	world.lastHeartbeatClock = world.clock
	function world.heartbeat(deltaTime)
		local elapsed = deltaTime or (world.clock - world.lastHeartbeatClock)
		world.lastHeartbeatClock = world.clock
		world.RunService.Heartbeat:Fire(elapsed)
		if world.flush ~= nil then
			world.flush() -- 4단계: 지연 큐(task.defer)
		end
	end

	-- 시간을 흘린다(os.clock · 서버 시간 · epoch 모두).
	-- scheduler 모드: 걸음(world.stepSize)마다 시간을 흘리고 도래한 대기 스레드를 깨운 뒤 Heartbeat 를 발화한다. 그 외: 시간만 더한다(1단계 동작).
	function world.advance(seconds)
		if not world.scheduler then
			timeline.shift(seconds)
			if world.flush ~= nil then
				world.flush()
			end
			return
		end
		ServiceWorld.stepAll({ world }, seconds, world.stepSize)
	end

	-- 기다리고 있는 스레드 수(scheduler 모드)
	function world.waiting()
		return timeline.pending()
	end

	-- 서버 종료: 등록된 BindToClose 함수를 전부 별도 스레드로 동시에 시작하고, scheduler 모드에서는 budgetSeconds(기본 30, 실제 Roblox 한도)
	-- 안에서 시간을 흘려 끝나길 기다린다. 돌려주는 값: { finished = 모두 끝났는가, pending = 안 끝난 함수 수, elapsed = 흐른 시간(초) }
	function world.shutdown(budgetSeconds)
		local budget = budgetSeconds or DEFAULT_SHUTDOWN_BUDGET
		local threads = {}
		for _, callback in world.bindToCloseCallbacks do
			table.insert(threads, world.task.spawn(callback))
		end
		local function pending()
			local count = 0
			for _, thread in threads do
				if coroutine.status(thread) ~= "dead" then
					count += 1
				end
			end
			return count
		end
		local startedAt = timeline.epoch
		if world.scheduler then
			while pending() > 0 and timeline.epoch - startedAt < budget - TIME_EPSILON do
				ServiceWorld.stepAll(
					{ world },
					math.min(world.stepSize, budget - (timeline.epoch - startedAt)),
					world.stepSize
				)
			end
		end
		local left = pending()
		return { finished = left == 0, pending = left, elapsed = timeline.epoch - startedAt }
	end

	-- Attribute 를 쓴 순서 기록: { { 이름, 값 }, ... }
	function world.attrLog(instance)
		return instanceData[instance].attrLog
	end

	-- Faction.CountsChanged 로 나간 방송들
	function world.broadcasts()
		local list = {}
		for _, record in world.fired do
			if record.remote == "Faction.CountsChanged" then
				table.insert(list, record)
			end
		end
		return list
	end

	function world.warned(substring)
		for _, text in world.warnings do
			if string.find(text, substring, 1, true) ~= nil then
				return true
			end
		end
		return false
	end

	if carrierOpts ~= nil then
		CarrierWorld.finish(world, carrierOpts) -- 7b: 진짜 SpawnService 세계의 addPlayer
	end
	if baseOpts ~= nil then
		BaseWorld.finish(world, baseOpts) -- 8: 가짜 기지 인스턴스(Workspace.Map.Bases)
	end
	if destructionOpts ~= nil then
		DestructionWorld.finish(world, destructionOpts) -- 9a: 가짜 건물 프록시(Workspace.Map.Buildings)
	end

	return world
end

return ServiceWorld
