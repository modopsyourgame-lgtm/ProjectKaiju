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

local ServiceWorld = {}

local function joinArgs(...)
	local parts = {}
	for i = 1, select("#", ...) do
		table.insert(parts, tostring((select(i, ...))))
	end
	return table.concat(parts, " ")
end

-- opts.config: { [섹션이름] = function(section) ... end }
--   설정을 바꿔서 경계값을 시험할 때(예: 최대 인원 4, 괴수 상한 1). 섹션 파일이 반환한 테이블을 Config 집계가 얼리기 직전에
--   함수가 직접 고친다(소스 문자열을 건드리지 않으므로 값이나 서식이 바뀌어도 깨지지 않는다). 없는 섹션 이름이면 오류.
-- opts.omitFactionServiceInCtx: true 면 ctx.Services 에서 FactionService 를 뺀다(RelationService.Init 실패 시험)
function ServiceWorld.new(opts)
	opts = opts or {}
	local world = {}

	world.clock = 1000 -- os.clock() 가짜
	world.serverTime = 5000 -- workspace:GetServerTimeNow() 가짜(레이트 리미터가 쓴다)
	world.logs = {} -- print 출력(Log.info/debug)
	world.warnings = {} -- warn 출력(Log.warn/error)
	world.taskErrors = {} -- task.spawn 으로 실행된 함수의 오류(실제 Roblox 에서는 출력창에만 찍힌다)
	world.fired = {} -- RemoteEvent:FireAllClients / FireClient 기록
	world.yieldAttempts = 0 -- 가짜 task.wait 가 불린 횟수
	world.nextUserId = 100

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
		local ok, err = coroutine.resume(thread, ...)
		if not ok then
			table.insert(world.taskErrors, tostring(err))
		end
		return thread
	end

	function world.task.defer(fn, ...)
		return world.task.spawn(fn, ...)
	end

	function world.task.delay(_seconds, fn, ...)
		return world.task.spawn(fn, ...)
	end

	-- 호출한 스레드를 멈춘다(재개하지 않는다). 동기 구간 안에서 불리면 world.invoke 가 잡아낸다.
	function world.task.wait(_seconds)
		world.yieldAttempts += 1
		coroutine.yield()
		return 0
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

	world.ReplicatedStorage = world.newInstance("ReplicatedStorage")

	local services = {
		Players = world.Players,
		RunService = world.RunService,
		ReplicatedStorage = world.ReplicatedStorage,
	}
	world.game = {
		GetService = function(_self, name)
			local service = services[name]
			if service == nil then
				error("가짜 game:GetService 에 없는 서비스: " .. tostring(name), 2)
			end
			return service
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
			os = setmetatable({
				clock = function()
					return world.clock
				end,
			}, { __index = os }),
			print = function(...)
				table.insert(world.logs, joinArgs(...))
			end,
			warn = function(...)
				table.insert(world.warnings, joinArgs(...))
			end,
		}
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
	world.Faction = world.require(world.servicesFolder:FindFirstChild("FactionService"))
	world.Relation = world.require(world.servicesFolder:FindFirstChild("RelationService"))

	world.ctx = {
		Config = world.Config,
		Services = { FactionService = world.Faction, RelationService = world.Relation },
	}
	if opts.omitFactionServiceInCtx then
		world.ctx.Services.FactionService = nil
	end

	-- 부트스트랩(init.server.luau)과 같은 순서(Priority 오름차순)로 Init. 실패하면 오류 문자열을, 성공이면 nil 을 돌려준다.
	function world.init()
		local order = { world.Faction, world.Relation }
		table.sort(order, function(a, b)
			return a.Priority < b.Priority
		end)
		local failures = {}
		for _, service in order do
			local ok, err = xpcall(service.Init, debug.traceback, world.ctx)
			if not ok then
				table.insert(failures, service.Name .. ": " .. tostring(err))
			end
		end
		if #failures > 0 then
			return table.concat(failures, "\n")
		end
		return nil
	end

	----------------------------------------------------------------
	-- 조작 도우미
	----------------------------------------------------------------
	function world.addPlayer(name)
		world.nextUserId += 1
		local player = world.newInstance("Player", name)
		player.UserId = world.nextUserId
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

	function world.select(player, faction)
		return world.invoke(player, "Faction.Select", faction)
	end

	-- Heartbeat 한 번. deltaTime 을 생략하면 직전 Heartbeat 이후 advance 로 흐른 시간을 넣는다(프레임 사이에 흐른 시간).
	world.lastHeartbeatClock = world.clock
	function world.heartbeat(deltaTime)
		local elapsed = deltaTime or (world.clock - world.lastHeartbeatClock)
		world.lastHeartbeatClock = world.clock
		world.RunService.Heartbeat:Fire(elapsed)
	end

	-- 시간을 흘린다(os.clock 과 서버 시간 모두)
	function world.advance(seconds)
		world.clock += seconds
		world.serverTime += seconds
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
