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
function ServiceWorld.new(opts)
	opts = opts or {}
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
	world.step = opts.step or DEFAULT_STEP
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
	-- 가짜 Instance(이름·부모·자식·Attribute·임의 속성)
	----------------------------------------------------------------
	local methods = {}

	function methods.FindFirstChild(self, name)
		for _, child in instanceData[self].children do
			if instanceData[child].Name == name then
				return child
			end
		end
		return nil
	end

	function methods.WaitForChild(self, name)
		local child = methods.FindFirstChild(self, name)
		if child == nil then
			-- 실제 Roblox 에서는 영원히 기다린다. 시험에서는 즉시 오류로 드러낸다.
			error("WaitForChild 가 영원히 기다릴 것이다: " .. instanceData[self].Name .. "." .. name, 2)
		end
		return child
	end

	function methods.GetChildren(self)
		return table.clone(instanceData[self].children)
	end

	function methods.IsA(self, className)
		return instanceData[self].ClassName == className or className == "Instance"
	end

	function methods.SetAttribute(self, name, value)
		local data = instanceData[self]
		data.attrs[name] = value
		table.insert(data.attrLog, { name, value })
	end

	function methods.GetAttribute(self, name)
		return instanceData[self].attrs[name]
	end

	function methods.Destroy(self)
		self.Parent = nil
	end

	-- Player:Kick(메시지): 실제로 내보내지는 않고 기록만 한다(내보내는 것까지 보려면 시험이 world.removePlayer 를 부른다)
	function methods.Kick(self, message)
		table.insert(world.kicks, { player = self, message = message })
	end

	function world.newInstance(className, name)
		local instance = {}
		local data = {
			ClassName = className,
			Name = name or className,
			children = {},
			attrs = {},
			attrLog = {},
			parent = nil,
			props = {},
		}
		instanceData[instance] = data
		return setmetatable(instance, {
			__index = function(_, key)
				if key == "Parent" then
					return data.parent
				elseif key == "Name" then
					return data.Name
				elseif key == "ClassName" then
					return data.ClassName
				end
				local prop = data.props[key]
				if prop ~= nil then
					return prop
				end
				return methods[key]
			end,
			__newindex = function(_, key, value)
				if key == "Parent" then
					if data.parent ~= nil then
						local siblings = instanceData[data.parent].children
						local index = table.find(siblings, instance)
						if index ~= nil then
							table.remove(siblings, index)
						end
					end
					data.parent = value
					if value ~= nil then
						table.insert(instanceData[value].children, instance)
					end
				elseif key == "Name" then
					data.Name = value
				else
					data.props[key] = value
				end
			end,
		})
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
	world.Enum = { TextFilterContext = FakeTextService.TextFilterContext }

	local services = {
		Players = world.Players,
		RunService = world.RunService,
		ReplicatedStorage = world.ReplicatedStorage,
		HttpService = world.HttpService,
		DataStoreService = world.DataStoreService,
		MessagingService = world.messaging,
		TextService = world.text,
	}
	world.game = {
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
	world.workspace = {
		GetServerTimeNow = function(_self)
			return world.serverTime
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
	local appliedOverrides = {}

	local function makeEnvironment(scriptInstance)
		return {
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
			Random = { new = newFakeRandom },
			print = function(...)
				table.insert(world.logs, joinArgs(...))
			end,
			warn = function(...)
				table.insert(world.warnings, joinArgs(...))
			end,
		}
	end

	-- 소스 문자열을 서비스와 같은 가짜 환경에서 실행해 반환값을 돌려준다(환경 주입 확인용, 2b)
	function world.runSource(source)
		local scriptInstance = world.newInstance("ModuleScript", "RunSource")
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
	world.servicesFolder = mountDir("src/server/Services", "Services")

	world.Config = world.require(shared:FindFirstChild("Config"))
	for sectionName in configOverrides do
		if not appliedOverrides[sectionName] then
			error("opts.config 에 없는 Config 섹션: " .. sectionName, 2)
		end
	end

	-- 서비스 로드(opts.services 순서대로 require). 부트스트랩처럼 서비스 이름 = 모듈의 Name 또는 파일 이름.
	world.Services = {}
	local serviceEntries = {} -- { name, service }
	for _, moduleName in opts.services or { "FactionService", "RelationService" } do
		local module = world.servicesFolder:FindFirstChild(moduleName)
		if module == nil then
			error("opts.services 에 있는 서비스 파일이 없다: " .. tostring(moduleName), 2)
		end
		local service = world.require(module)
		local name = service.Name or moduleName
		world.Services[name] = service
		table.insert(serviceEntries, { name = name, service = service })
	end
	world.Faction = world.Services.FactionService -- 1단계 별칭(로드했을 때만)
	world.Relation = world.Services.RelationService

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
				ServiceWorld.stepAll(world.driveWorlds, world.step, world.step)
				waited += world.step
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
	end

	-- 시간을 흘린다(os.clock · 서버 시간 · epoch 모두).
	-- scheduler 모드: 걸음(world.step)마다 시간을 흘리고 도래한 대기 스레드를 깨운 뒤 Heartbeat 를 발화한다. 그 외: 시간만 더한다(1단계 동작).
	function world.advance(seconds)
		if not world.scheduler then
			timeline.shift(seconds)
			return
		end
		ServiceWorld.stepAll({ world }, seconds, world.step)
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
				ServiceWorld.stepAll({ world }, math.min(world.step, budget - (timeline.epoch - startedAt)), world.step)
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

	return world
end

return ServiceWorld
