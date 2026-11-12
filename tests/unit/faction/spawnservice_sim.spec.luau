--!nonstrict
-- SpawnService 시뮬레이션 스펙.
-- SpawnService 는 Roblox 연결부라서 Lune 에서 그대로는 돌릴 수 없다. 그래서 Roblox API(Instance, Player, 시그널, task, 시계)를 가짜로 만들고
-- 진짜 SpawnService 와 진짜 순수 모듈(SpawnFlow, SpawnPlacement, Signal, Janitor, Log, Validate)을 같은 가짜 환경에서 실행한다.
-- 시간은 가짜 시계(world.advance)로 흘리므로 결정적이다. 계약: docs/stages/stage-1.md §3.9 (내부 구현 규칙 1~7).
return function(t)
	local luau = require("@lune/luau")

	local EPS = 1e-6
	local SERVICE_PATH = "src/server/Services/SpawnService.luau"

	----------------------------------------------------------------------
	-- 가짜 Roblox 세계
	----------------------------------------------------------------------
	local function loadChunk(path, env)
		local chunk = luau.load(t.readFile(path), { debugName = "@" .. path, environment = env })
		return chunk()
	end

	local function deepFreeze(value)
		if type(value) == "table" and not table.isfrozen(value) then
			for _, child in value do
				deepFreeze(child)
			end
			table.freeze(value)
		end
		return value
	end

	-- buildWorld 옵션(모두 선택): loadDelay / streamDelay(가짜 대기 시간), config(Config 덮어쓰기), characterAutoLoads,
	-- deferredEvents(CharacterAdded 등을 Deferred 로 전달), realFaction(진짜 FactionService 와 함께),
	-- loadErrors / loadErrorsAfterAttach / loadNoop({ [n 번째 호출] = ... }), deadOnArrival, streamError.
	-- 엔진 동작 가정(공식 문서가 적지 않은 부분이다. 서비스는 어느 쪽이어도 안전해야 하고, 실제 엔진 동작은 Studio 에서 확인한다):
	--   loadNoYield                LoadCharacterAsync 가 양보 없이 바로 돌아온다
	--   loadOnCancel               생성 도중 캐릭터가 파괴되거나 플레이어가 나가면: "silent"(기본, 조용히 끝남) /
	--                              "error"(오류를 냄) / "deliver"(취소를 모르고 새 캐릭터를 붙여 끝까지 진행)
	--   leaveKeepsInflight         플레이어가 나가도 아직 부모가 없는 생성 중 모델은 엔진이 치워 주지 않는다
	--   keepQueuedAfterDisconnect  Disconnect 한 뒤에도 이미 대기열에 들어간 Deferred 호출이 실행된다(문서와 다른 가정 — 문서는
	--                              Disconnect() 가 대기 중인 호출을 버리고 Destroy() 로 끊긴 연결만 실행한다고 한다)
	local function buildWorld(opts)
		opts = opts or {}
		local loadDelay = opts.loadDelay or 0.5
		local streamDelay = opts.streamDelay or 0.2

		local world = {
			opts = opts,
			loadDelay = loadDelay,
			streamDelay = streamDelay,
			errors = {}, -- 가짜 스레드에서 난 처리되지 않은 오류
			warns = {}, -- 전역 warn 호출
			logs = {},
			events = {},
			loadCalls = 0,
			streamCalls = 0,
			attrWrites = {},
			attrHooks = {}, -- SetAttribute 직후에 부르는 함수 fn(instance, name, value): 기록 순서·시점을 검사하는 시험이 넣는다
			madeCharacters = {}, -- makeCharacter 가 만든 모든 캐릭터(낡은 캐릭터가 새어 나갔는지 파괴 여부로 확인한다)
			factions = {},
			remoteHandlers = {}, -- (opts.realFaction) Net.onServerInvoke 로 등록된 핸들러: 리모트 이름 → 함수
			broadcasts = {}, -- (opts.realFaction) Net.fireAllClients 호출 기록 { name, args }
		}
		local sched = { now = 1000, sleepers = {}, deferred = {}, depth = 0, flushing = false }
		world.sched = sched

		----- 스케줄러(코루틴 + 가짜 시계) -----
		local function flushDeferred()
			if sched.flushing then
				return
			end
			sched.flushing = true
			while #sched.deferred > 0 do
				local item = table.remove(sched.deferred, 1)
				-- opts.keepQueuedAfterDisconnect: 엔진이 문서와 달리 Disconnect 뒤에도 대기열의 호출을 실행한다고 가정(심층 방어 시험용)
				if item.conn.Connected or not item.conn.dropped or opts.keepQueuedAfterDisconnect then
					world.runCo(coroutine.create(item.conn.fn), table.unpack(item.args, 1, item.args.n))
				end
			end
			sched.flushing = false
		end

		function world.runCo(co, ...)
			sched.depth += 1
			local ok, result = coroutine.resume(co, ...)
			sched.depth -= 1
			if not ok then
				table.insert(world.errors, debug.traceback(co, tostring(result)))
			elseif coroutine.status(co) == "suspended" then
				table.insert(sched.sleepers, { co = co, wake = sched.now + (tonumber(result) or 0) })
			end
			if sched.depth == 0 then
				flushDeferred()
			end
		end

		local fakeTask = {
			spawn = function(fn, ...)
				local co = coroutine.create(fn)
				world.runCo(co, ...)
				return co
			end,
		}

		----- 시그널 -----
		local connMeta = { __rbxtype = "RBXScriptConnection" }
		connMeta.__index = connMeta
		local sigMeta = {}
		sigMeta.__index = sigMeta
		local function newSignal(immediate)
			return setmetatable({ handlers = {}, immediate = immediate }, sigMeta)
		end
		function sigMeta.Connect(self, fn)
			local conn = setmetatable({ Connected = true, fn = fn, owner = self }, connMeta)
			table.insert(self.handlers, conn)
			return conn
		end
		function connMeta.Disconnect(self)
			self.Connected = false
			self.dropped = true -- 명시적 Disconnect 는 대기 중인 지연 호출도 취소한다(Destroy 로 끊어진 연결은 아님)
			local list = self.owner.handlers
			local index = table.find(list, self)
			if index then
				table.remove(list, index)
			end
		end
		function sigMeta.Fire(self, ...)
			local args = table.pack(...)
			for _, conn in table.clone(self.handlers) do
				if conn.Connected then
					if opts.deferredEvents and not self.immediate then
						-- Workspace.SignalBehavior = Deferred 흉내: 현재 스레드가 끝난 뒤에 핸들러가 돈다
						table.insert(sched.deferred, { conn = conn, args = args })
					else
						world.runCo(coroutine.create(conn.fn), table.unpack(args, 1, args.n))
					end
				end
			end
		end
		function sigMeta.DisconnectAll(self)
			for _, conn in table.clone(self.handlers) do
				conn.Connected = false
			end
			self.handlers = {}
		end

		----- Vector3 / CFrame / Random -----
		local v3Meta = { __rbxtype = "Vector3" }
		v3Meta.__index = v3Meta
		local fakeVector3 = {
			new = function(x, y, z)
				return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, v3Meta)
			end,
		}
		local cfMeta = { __rbxtype = "CFrame" }
		cfMeta.__index = cfMeta
		local fakeCFrame = {
			new = function(x, y, z)
				return setmetatable({ Position = fakeVector3.new(x, y, z) }, cfMeta)
			end,
		}
		world.cframe = fakeCFrame
		local seed = 12345
		local fakeRandom = {
			new = function()
				return {
					NextNumber = function()
						seed = (seed * 1103515245 + 12345) % 2147483648
						return seed / 2147483648
					end,
				}
			end,
		}

		local function fakeTypeof(value)
			if type(value) == "table" then
				local meta = getmetatable(value)
				if meta and meta.__rbxtype then
					return meta.__rbxtype
				end
			end
			return type(value)
		end

		----- Instance -----
		local methods = {}
		local instMeta = { __rbxtype = "Instance" }
		local setParent

		local function fireAncestry(inst, changed, newParent)
			rawget(inst, "AncestryChanged"):Fire(changed, newParent)
			for _, child in table.clone(rawget(inst, "_children")) do
				fireAncestry(child, changed, newParent)
			end
		end

		function setParent(inst, newParent)
			local old = rawget(inst, "_parent")
			if old == newParent then
				return
			end
			if old then
				local siblings = rawget(old, "_children")
				table.remove(siblings, table.find(siblings, inst))
			end
			rawset(inst, "_parent", newParent)
			if newParent then
				table.insert(rawget(newParent, "_children"), inst)
			end
			fireAncestry(inst, inst, newParent)
		end

		local function setCharacter(player, value)
			local old = rawget(player, "_character")
			if old == value then
				return
			end
			rawset(player, "_character", value)
			if value ~= nil then
				player.CharacterAdded:Fire(value)
			end
		end

		function instMeta.__index(self, key)
			if key == "Parent" then
				return rawget(self, "_parent")
			end
			if key == "Character" and rawget(self, "ClassName") == "Player" then
				return rawget(self, "_character")
			end
			return methods[key]
		end
		function instMeta.__newindex(self, key, value)
			if key == "Parent" then
				setParent(self, value)
			elseif key == "Character" and rawget(self, "ClassName") == "Player" then
				setCharacter(self, value)
			else
				rawset(self, key, value)
			end
		end

		local function newInstance(className, name)
			local inst = setmetatable({}, instMeta)
			rawset(inst, "ClassName", className)
			rawset(inst, "Name", name or className)
			rawset(inst, "_children", {})
			rawset(inst, "_attrs", {})
			rawset(inst, "_signals", {})
			rawset(inst, "_destroyed", false)
			local ancestry = newSignal(false)
			rawset(inst, "AncestryChanged", ancestry)
			table.insert(rawget(inst, "_signals"), ancestry)
			return inst
		end
		world.newInstance = newInstance

		local function addSignal(inst, key, immediate)
			local sig = newSignal(immediate)
			rawset(inst, key, sig)
			table.insert(rawget(inst, "_signals"), sig)
			return sig
		end

		function methods.Destroy(self)
			if rawget(self, "_destroyed") then
				return
			end
			rawset(self, "_destroyed", true)
			setParent(self, nil)
			for _, child in table.clone(rawget(self, "_children")) do
				child:Destroy()
			end
			for _, sig in rawget(self, "_signals") do
				sig:DisconnectAll()
			end
		end
		function methods.FindFirstChild(self, name)
			for _, child in rawget(self, "_children") do
				if child.Name == name then
					return child
				end
			end
			return nil
		end
		function methods.FindFirstChildOfClass(self, className)
			for _, child in rawget(self, "_children") do
				if rawget(child, "ClassName") == className then
					return child
				end
			end
			return nil
		end
		function methods.IsA(self, className)
			local own = rawget(self, "ClassName")
			return own == className or className == "Instance" or (className == "BasePart" and own == "Part")
		end
		function methods.GetChildren(self)
			return table.clone(rawget(self, "_children"))
		end
		function methods.GetDescendants(self)
			local out = {}
			local function walk(inst)
				for _, child in rawget(inst, "_children") do
					table.insert(out, child)
					walk(child)
				end
			end
			walk(self)
			return out
		end
		function methods.SetAttribute(self, name, value)
			world.attrWrites[self] = world.attrWrites[self] or {}
			world.attrWrites[self][name] = (world.attrWrites[self][name] or 0) + 1
			rawget(self, "_attrs")[name] = value
			for _, hook in world.attrHooks do
				hook(self, name, value) -- 값을 저장한 직후(클라이언트가 변경 신호를 받는 순간에 해당)
			end
		end
		function methods.GetAttribute(self, name)
			return rawget(self, "_attrs")[name]
		end
		function methods.PivotTo(self, cframe)
			rawset(self, "_pivot", cframe)
		end
		function methods.GetPivot(self)
			return rawget(self, "_pivot")
		end
		function methods.GetExtentsSize(self)
			local primary = rawget(self, "PrimaryPart")
			return primary and primary.Size or fakeVector3.new(1, 1, 1)
		end

		local fakeInstance = {
			new = function(className)
				return newInstance(className)
			end,
		}

		----- 서비스 -----
		local fakeWorkspace = newInstance("Workspace", "Workspace")
		function fakeWorkspace.GetServerTimeNow()
			return sched.now
		end
		world.workspace = fakeWorkspace

		local fakePlayers = newInstance("Players", "Players")
		fakePlayers.CharacterAutoLoads = opts.characterAutoLoads or false
		world.players = fakePlayers
		addSignal(fakePlayers, "PlayerAdded", true)
		addSignal(fakePlayers, "PlayerRemoving", true)
		function fakePlayers.GetPlayers()
			local list = {}
			for _, child in rawget(fakePlayers, "_children") do
				if rawget(child, "ClassName") == "Player" then
					table.insert(list, child)
				end
			end
			return list
		end

		local fakeRunService = newInstance("RunService", "RunService")
		addSignal(fakeRunService, "Heartbeat", true)

		local function node(path)
			return {
				__path = path,
				WaitForChild = function(_self, name)
					return node(path .. "/" .. name)
				end,
			}
		end
		local services = { Players = fakePlayers, ReplicatedStorage = node("RS"), RunService = fakeRunService }
		local fakeGame = {
			GetService = function(_self, name)
				return services[name]
			end,
		}

		----- 진짜 모듈 로딩 -----
		local registry = {}
		local env = {
			typeof = fakeTypeof,
			task = fakeTask,
			game = fakeGame,
			workspace = fakeWorkspace,
			Instance = fakeInstance,
			CFrame = fakeCFrame,
			Vector3 = fakeVector3,
			Random = fakeRandom,
			warn = function(...)
				table.insert(world.warns, table.concat({ ... }, " "))
			end,
			require = function(requested)
				local found = registry[requested.__path]
				if found == nil then
					error("알 수 없는 모듈: " .. tostring(requested.__path))
				end
				return found
			end,
		}

		local config = {
			Faction = loadChunk("src/shared/Config/Faction.luau", env),
			Spawn = loadChunk("src/shared/Config/Spawn.luau", env),
			Game = loadChunk("src/shared/Config/Game.luau", env),
			Debug = loadChunk("src/shared/Config/Debug.luau", env),
		}
		if opts.config then
			opts.config(config)
		end
		deepFreeze(config)
		world.config = config

		local log = loadChunk("src/shared/Util/Log.luau", env)
		log.setLevel("Debug")
		log.setSink(function(level, message)
			table.insert(world.logs, { level = level, message = message })
		end)

		local signalModule = loadChunk("src/shared/Util/Signal.luau", env)
		world.spawnPlacement = loadChunk("src/shared/Logic/SpawnPlacement.luau", env)
		registry["RS/Shared/Config"] = config
		registry["RS/Shared/Names"] = loadChunk("src/shared/Names.luau", env)
		registry["RS/Shared/Data/Factions"] = loadChunk("src/shared/Data/Factions.luau", env)
		world.spawnFlow = loadChunk("src/shared/Logic/SpawnFlow.luau", env) -- 시험이 함수를 감쌀 수 있게 노출한다
		registry["RS/Shared/Logic/SpawnFlow"] = world.spawnFlow
		registry["RS/Shared/Logic/SpawnPlacement"] = world.spawnPlacement
		registry["RS/Shared/Util/Janitor"] = loadChunk("src/shared/Util/Janitor.luau", env)
		registry["RS/Shared/Util/Log"] = log
		registry["RS/Shared/Util/Signal"] = signalModule
		registry["RS/Shared/Util/Validate"] = loadChunk("src/shared/Util/Validate.luau", env)
		world.names = registry["RS/Shared/Names"]

		-- 진짜 FactionService 와 함께 돌릴 때(opts.realFaction)만 쓰이는 부품: 진짜 규칙 + 가짜 Net.
		-- 가짜 Net 은 요청 핸들러를 모아 두고(world.remoteHandlers) 방송을 기록한다(레이트 리밋·pcall 은 services.spec 이 진짜 Net 으로 본다).
		registry["RS/Shared/Logic/FactionRules"] = loadChunk("src/shared/Logic/FactionRules.luau", env)
		registry["RS/Shared/Net"] = {
			event = function(_name)
				return {}
			end,
			onServerInvoke = function(name, handler)
				world.remoteHandlers[name] = handler
			end,
			fireAllClients = function(name, ...)
				table.insert(world.broadcasts, { name = name, args = table.pack(...) })
			end,
		}

		-- ModelFactory 가짜: 진짜 Assets/Spawn 명세의 크기로 회색 박스 한 개짜리 모델을 만든다.
		local padSpecs = loadChunk("src/shared/Assets/Spawn.luau", env)
		world.padSpecs = padSpecs
		registry["RS/Shared/ModelFactory"] = {
			create = function(id)
				local spec = padSpecs[id]
				assert(spec ~= nil, "등록되지 않은 에셋 ID " .. tostring(id))
				local model = newInstance("Model", id)
				local body = newInstance("Part", "Body")
				body.Size = fakeVector3.new(spec.Size[1], spec.Size[2], spec.Size[3])
				body.Anchored = false
				body.Parent = model
				model.PrimaryPart = body
				return model
			end,
		}

		world.service = loadChunk(SERVICE_PATH, env)

		if opts.realFaction then
			----- 진짜 FactionService: 진영 선택은 Faction.Select 리모트 핸들러를 부른다(레이트 리밋 제외) -----
			world.factionService = loadChunk("src/server/Services/FactionService.luau", env)
			function world.select(player, faction)
				local handler = world.remoteHandlers[world.names.Remote.FactionSelect]
				assert(handler ~= nil, "FactionService.Init 전이라 Faction.Select 핸들러가 없다")
				return handler(player, faction)
			end
		else
			----- FactionService 가짜(진짜 Signal 사용) -----
			world.factionService = { FactionChanged = signalModule.new() }
			function world.select(player, faction)
				local old = world.factions[player]
				world.factions[player] = faction
				player:SetAttribute("Faction", faction)
				local reason = "Switch"
				if faction == nil then
					reason = "Left"
				elseif old == nil then
					reason = "Initial"
				end
				world.factionService.FactionChanged:Fire(player, faction, old, reason)
			end
		end

		----- 캐릭터·플레이어 -----
		function world.makeCharacter(player, model)
			local character = model or newInstance("Model", player.Name)
			local humanoid = newInstance("Humanoid", "Humanoid")
			humanoid.Health = 100
			addSignal(humanoid, "Died", false)
			humanoid.Parent = character
			local root = newInstance("Part", "HumanoidRootPart")
			root.Parent = character
			character.PrimaryPart = root
			table.insert(world.madeCharacters, character)
			return character
		end

		function world.kill(character)
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			humanoid.Health = 0
			humanoid.Died:Fire()
		end

		function world.newPlayer(name)
			local player = newInstance("Player", name)
			addSignal(player, "CharacterAdded", false)
			player.LoadCharacterAsync = function(self)
				world.loadCalls += 1
				local index = world.loadCalls
				if opts.loadErrors and opts.loadErrors[index] then
					error(opts.loadErrors[index])
				end
				if opts.loadNoop and opts.loadNoop[index] then
					return -- 오류 없이 돌아왔지만 캐릭터를 교체하지 않았다
				end
				local old = rawget(self, "_character")
				local new = world.makeCharacter(self)
				if old then
					old:Destroy() -- (1) 이전 캐릭터 제거
				end
				self.Character = new -- (1) Character 설정, (2) CharacterAdded
				if not opts.loadNoYield then
					coroutine.yield(loadDelay) -- 외형 로딩 등을 기다린다
				end
				-- 기다리는 동안 생성 중이던 캐릭터가 파괴됐거나(진영 전환 등) 플레이어가 나갔다. 공식 문서(Player:LoadCharacterAsync)는 이때의
				-- 동작을 적지 않았다. 그래서 기본은 '조용히 끝난다'이고, 서비스가 어느 쪽이어도 안전한지 보려고 두 가지를 더 가정해 본다.
				if rawget(new, "_destroyed") or rawget(self, "_destroyed") then
					local onCancel = opts.loadOnCancel or "silent"
					if onCancel == "error" then
						error("LoadCharacter: Failed to apply character appearance, player not in world")
					elseif onCancel == "silent" then
						return
					end
					-- "deliver": 취소를 눈치채지 못하고 새 캐릭터를 붙여 끝까지 진행한다(나간 플레이어에게도)
					new = world.makeCharacter(self)
					self.Character = new
					if rawget(new, "_destroyed") then
						return -- 붙이는 순간 CharacterAdded 핸들러가 지웠다면 엔진도 파괴된 모델에는 더 할 수 없다
					end
				end
				new.Parent = fakeWorkspace -- (6)
				new:PivotTo(fakeCFrame.new(0, 5, 0)) -- (8) 기본 스폰 위치(원점)로 이동
				if opts.deadOnArrival then
					new:FindFirstChildOfClass("Humanoid").Health = 0
				end
				if opts.loadErrorsAfterAttach and opts.loadErrorsAfterAttach[index] then
					error(opts.loadErrorsAfterAttach[index]) -- 캐릭터를 workspace 에 올린 뒤에 실패한다(외형 적용 실패 등)
				end
			end
			player.RequestStreamAroundAsync = function(_self, _position, _timeout)
				world.streamCalls += 1
				if opts.streamError then
					error(opts.streamError)
				end
				coroutine.yield(streamDelay)
			end
			return player
		end

		function world.join(name)
			local player = world.newPlayer(name)
			player.Parent = fakePlayers
			fakePlayers.PlayerAdded:Fire(player)
			return player
		end

		-- 이탈. factionFirst 이면 FactionService 의 Left 가 SpawnService 의 PlayerRemoving 보다 먼저 온다. skipLeft 이면 Left 가 아예 없다.
		function world.leave(player, factionFirst, skipLeft)
			local function factionLeft()
				if not skipLeft and world.factions[player] ~= nil then
					world.select(player, nil)
				end
			end
			if factionFirst then
				factionLeft()
			end
			fakePlayers.PlayerRemoving:Fire(player)
			if not factionFirst then
				factionLeft()
			end
			local character = rawget(player, "_character")
			-- 엔진은 workspace 에 올라간 캐릭터를 치워 준다. 아직 부모가 없는 생성 중 모델까지 치워 주는지는 알 수 없어서
			-- opts.leaveKeepsInflight 이면 치우지 않는 쪽을 가정한다.
			if character and (not opts.leaveKeepsInflight or character.Parent ~= nil) then
				character:Destroy()
			end
			player:Destroy()
		end

		-- 가짜 시계를 total 초 흘린다. 틱마다 잠든 스레드를 깨우고 Heartbeat 를 쏜다.
		function world.advance(total, step)
			step = step or 0.05
			local elapsed = 0
			while elapsed < total - 1e-9 do
				local dt = math.min(step, total - elapsed)
				sched.now += dt
				elapsed += dt
				local due, keep = {}, {}
				for _, sleeper in sched.sleepers do
					if sleeper.wake <= sched.now + 1e-9 then
						table.insert(due, sleeper)
					else
						table.insert(keep, sleeper)
					end
				end
				sched.sleepers = keep
				for _, sleeper in due do
					world.runCo(sleeper.co)
				end
				fakeRunService.Heartbeat:Fire(dt)
			end
		end

		function world.start()
			local ctx = { Config = config, Services = { FactionService = world.factionService, MapService = opts.map } }
			if opts.realFaction then
				world.factionService.Init(ctx) -- 부트스트랩과 같은 순서: FactionService(20) → SpawnService(30)
			end
			world.service.Init(ctx)
			world.service.Start()
			world.service.CharacterSpawned:Connect(function(player, character, faction)
				table.insert(
					world.events,
					{ kind = "Spawned", player = player, character = character, faction = faction, t = sched.now }
				)
			end)
			world.service.CharacterDied:Connect(function(player, character, faction)
				table.insert(
					world.events,
					{ kind = "Died", player = player, character = character, faction = faction, t = sched.now }
				)
			end)
		end

		function world.count(kind)
			local n = 0
			for _, event in world.events do
				if event.kind == kind then
					n += 1
				end
			end
			return n
		end

		function world.logCount(level, text)
			local n = 0
			for _, entry in world.logs do
				if (level == nil or entry.level == level) and string.find(entry.message, text, 1, true) then
					n += 1
				end
			end
			return n
		end

		function world.destroyed(instance)
			return rawget(instance, "_destroyed") == true
		end

		return world
	end

	----------------------------------------------------------------------
	-- 검사 도구
	----------------------------------------------------------------------
	local function check(cond, label, detail)
		if not cond then
			error(label .. (detail ~= nil and (" — 실제값: " .. tostring(detail)) or ""), 2)
		end
	end

	local function near(a, b)
		return math.abs(a - b) < EPS
	end

	local function pos(model)
		return model:GetPivot().Position
	end

	-- 가짜 스레드에서 처리되지 않은 오류나 전역 warn 이 없어야 한다.
	local function noErrors(world)
		check(#world.errors == 0, "가짜 스레드에서 처리되지 않은 오류", world.errors[1])
		check(#world.warns == 0, "전역 warn 호출", world.warns[1])
	end

	local function withinPad(world, character, faction)
		local center = world.config.Spawn.Pads[faction]
		local p = pos(character)
		local dx, dz = p.X - center[1], p.Z - center[3]
		return math.sqrt(dx * dx + dz * dz) <= world.config.Spawn.ScatterRadius + EPS
	end

	-- 선택 직후 이벤트가 모두 처리될 만큼 시계를 흘린다(스트리밍 + 생성 + 여유).
	local function settle(world)
		world.advance(world.streamDelay + world.loadDelay + 0.3)
	end

	-- 사망 쿨타임이 끝나고 다시 스폰될 때까지.
	local function waitRespawn(world)
		world.advance(
			world.config.Faction.RespawnCooldown
				+ world.config.Spawn.PollInterval
				+ world.streamDelay
				+ world.loadDelay
				+ 0.5
		)
	end

	-- workspace 에 올라가 있는 캐릭터(Humanoid 가 있는 모델)
	local function liveCharacters(world)
		local out = {}
		for _, child in world.workspace:GetChildren() do
			if child:FindFirstChildOfClass("Humanoid") ~= nil then
				table.insert(out, child)
			end
		end
		return out
	end

	-- 아직 파괴되지 않은 캐릭터 중 keep 에 없는 것 = 새어 나온 낡은 캐릭터. workspace 에 올랐든 아직 부모가 없든 센다.
	local function leaked(world, keep)
		local out = {}
		for _, character in world.madeCharacters do
			if not world.destroyed(character) and (keep == nil or table.find(keep, character) == nil) then
				table.insert(out, character)
			end
		end
		return out
	end

	----------------------------------------------------------------------
	-- 시나리오
	----------------------------------------------------------------------
	t.describe("SpawnService 시뮬레이션: 초기화", function()
		t.test(
			"Init 은 이미 접속한 플레이어와 나중 접속자의 SpawnPhase/SpawnAt 을 초기화한다",
			function()
				local w = buildWorld()
				local early = w.join("Early") -- Init 전에 이미 접속
				w.start()
				local late = w.join("Late")
				for _, player in { early, late } do
					check(player:GetAttribute(w.names.Attr.SpawnPhase) == "Unselected", "SpawnPhase 초기값")
					check(player:GetAttribute(w.names.Attr.SpawnAt) == 0, "SpawnAt 초기값")
					check(
						w.service.getPhase(player) == "Unselected" and w.service.getSpawnAt(player) == 0,
						"조회 API 초기값"
					)
				end
				check(w.service.getPhase({}) == "Unselected", "알 수 없는 플레이어는 Unselected")
				noErrors(w)
			end
		)

		t.test(
			"Start 는 Workspace/SpawnPads 에 진영별 패드를 Config 좌표에 Anchored 로 만든다",
			function()
				local w = buildWorld()
				w.start()
				local folder = w.workspace:FindFirstChild(w.names.Folder.SpawnPads)
				check(folder ~= nil and #folder:GetChildren() == 3, "패드 3개")
				for faction, center in w.config.Spawn.Pads do
					local pad = folder:FindFirstChild("SpawnPad_" .. faction)
					check(pad ~= nil, faction .. " 패드 존재")
					local p = pos(pad)
					check(p.X == center[1] and p.Y == center[2] and p.Z == center[3], faction .. " 패드 위치", p.X)
					for _, descendant in pad:GetDescendants() do
						if descendant:IsA("BasePart") then
							check(descendant.Anchored == true, faction .. " 패드 파트 Anchored")
						end
					end
				end
				noErrors(w)
			end
		)

		t.test("이미 SpawnPads 폴더가 있으면 재사용하지 않고 오류 로그만 남긴다", function()
			local w = buildWorld()
			w.start()
			w.service.Start() -- 두 번째 호출
			check(#w.workspace:GetChildren() == 1, "폴더를 중복 생성하지 않는다")
			check(w.logCount("Error", "이미 있어서") == 1, "오류 로그")
			noErrors(w)
		end)

		t.test(
			"Players.CharacterAutoLoads 가 true 면 경고하고 코드가 false 로 바꾸며, 이미 붙어 있는 캐릭터는 제거한다",
			function()
				local w = buildWorld({ characterAutoLoads = true })
				local player = w.join("Pre")
				local pre = w.makeCharacter(player)
				player.Character = pre
				w.start()
				check(w.logCount("Warn", "CharacterAutoLoads") == 1, "AutoLoads 경고")
				check(
					w.players.CharacterAutoLoads == false,
					"Rojo 설정이 적용되지 않았어도 코드가 자동 스폰을 끈다"
				)
				check(w.destroyed(pre) and player.Character == nil, "접속 전에 붙어 있던 캐릭터 제거")
				-- 끈 뒤에는 이 서비스의 규칙대로 스폰된다
				w.select(player, "Military")
				settle(w)
				check(w.service.getPhase(player) == "Alive" and w.loadCalls == 1, "정상 스폰", w.loadCalls)
				noErrors(w)
			end
		)

		t.test("Players.CharacterAutoLoads 가 이미 false 면 경고도 변경도 없다", function()
			local w = buildWorld()
			w.start()
			check(w.logCount("Warn", "CharacterAutoLoads") == 0, "경고 없음")
			check(w.players.CharacterAutoLoads == false, "그대로 false")
			noErrors(w)
		end)

		t.test("Init 을 다시 불러도 연결이 겹치지 않는다(서비스 Janitor)", function()
			local w = buildWorld()
			w.start()
			w.start() -- 두 번째 Init
			local player = w.join("A")
			w.select(player, "Military")
			settle(w)
			check(w.loadCalls == 1, "스폰은 한 번만 일어난다", w.loadCalls)
			noErrors(w)
		end)
	end)

	t.describe("SpawnService 시뮬레이션: 최초 선택과 스폰", function()
		t.test(
			"공용 테스트 스폰은 진영·오버라이드보다 먼저 적용되고 부활·전환과 퇴장 때 슬롯을 관리한다",
			function()
				local world = buildWorld({
					map = {
						isReady = function()
							return true
						end,
						getGroundY = function()
							return 20
						end,
					},
				})
				local cfg = world.config.Debug.TestSpawn
				world.start()
				world.service.registerSpawnOverride("Military", function()
					error("공용 스폰 중에는 기존 오버라이드를 호출하지 않는다")
				end)
				local first = world.join("One")
				local second = world.join("Two")
				world.select(first, "Military")
				world.select(second, "Civilian")
				world.advance(5)
				local function expectSlot(player, x)
					local position = player.Character:GetPivot().Position
					t.expect(position.X).toBe(x)
					t.expect(position.Z).toBe(cfg.Z)
				end
				expectSlot(first, cfg.X)
				expectSlot(second, cfg.X + cfg.Spacing)
				world.kill(first.Character)
				world.advance(world.config.Faction.RespawnCooldown + 5)
				expectSlot(first, cfg.X)
				world.select(second, "Monster")
				world.advance(world.config.Faction.SwitchDelay + 5)
				expectSlot(second, cfg.X + cfg.Spacing)
				world.leave(first)
				local third = world.join("Three")
				world.select(third, "Military")
				world.advance(5)
				expectSlot(third, cfg.X)
			end
		)

		t.test("공용 테스트 스폰을 끄면 기존 진영 오버라이드를 따른다", function()
			local world = buildWorld({
				map = {
					isReady = function()
						return true
					end,
				},
				config = function(config)
					config.Debug.TestSpawn.Enabled = false
				end,
			})
			world.start()
			world.service.registerSpawnOverride("Military", function()
				return world.cframe.new(222, 33, 444)
			end)
			local player = world.join("One")
			world.select(player, "Military")
			world.advance(5)
			t.expect(player.Character:GetPivot().Position.X).toBe(222)
		end)

		t.test(
			"최초 선택은 대기 없이 즉시 스폰한다(Spawning → Alive), 위치는 패드 위 반경 안",
			function()
				local w = buildWorld()
				w.start()
				local cfg = w.config
				local player = w.join("A")
				w.select(player, "Military")
				check(
					w.service.getPhase(player) == "Spawning",
					"선택 직후 Spawning(FirstSpawnDelay 0)",
					w.service.getPhase(player)
				)
				check(player:GetAttribute("SpawnPhase") == "Spawning", "Attribute 복제")
				check(w.streamCalls == 1, "RequestStreamAroundAsync 호출")
				settle(w)
				check(w.service.getPhase(player) == "Alive", "Alive 도달", w.service.getPhase(player))
				check(player:GetAttribute("SpawnAt") == 0, "Alive 에서 SpawnAt = 0")
				local character = player.Character
				check(character ~= nil and character.Parent == w.workspace, "캐릭터가 workspace 에 있다")
				check(character:GetAttribute("Faction") == "Military", "캐릭터 Faction Attribute")
				local padHeight = w.padSpecs.SpawnPad_Military.Size[2]
				check(
					near(pos(character).Y, cfg.Spawn.Pads.Military[2] + padHeight / 2 + cfg.Spawn.SpawnHeightOffset),
					"높이 = 패드 윗면 + 오프셋",
					pos(character).Y
				)
				check(withinPad(w, character, "Military"), "패드 중심에서 ScatterRadius 이내")
				check(w.count("Spawned") == 1, "CharacterSpawned 1회")
				local event = w.events[1]
				check(
					event.player == player and event.character == character and event.faction == "Military",
					"CharacterSpawned 인자"
				)
				noErrors(w)
			end
		)

		t.test(
			"Attribute 는 값이 바뀔 때만 쓴다(Unselected 대기 중에는 쓰기 없음, 최초 선택 후 SpawnPhase 4회)",
			function()
				local w = buildWorld()
				w.start()
				local player = w.join("A")
				local before = w.attrWrites[player].SpawnAt
				w.advance(5)
				check(
					w.attrWrites[player].SpawnAt == before and w.attrWrites[player].SpawnPhase == 1,
					"폴링만 도는 동안 쓰기 없음"
				)
				w.select(player, "Military")
				settle(w)
				check(
					w.attrWrites[player].SpawnPhase == 4,
					"Unselected, Joining, Spawning, Alive",
					w.attrWrites[player].SpawnPhase
				)
				local writes = w.attrWrites[player].SpawnPhase
				w.factionService.FactionChanged:Fire(player, "Military", "Military", "Switch")
				check(w.attrWrites[player].SpawnPhase == writes, "같은 진영 알림은 무시")
				noErrors(w)
			end
		)

		t.test("부활 시각 전에는 시작하지 않고, 지연 오차는 PollInterval 이내", function()
			local w = buildWorld({ streamDelay = 0, loadDelay = 0 })
			w.start()
			local cfg = w.config
			local player = w.join("A")
			w.select(player, "Military")
			w.advance(0.1)
			local deadAt = w.sched.now
			w.kill(player.Character)
			local calls = w.loadCalls
			w.advance(cfg.Faction.RespawnCooldown - 0.2)
			check(w.loadCalls == calls, "쿨타임 전에는 시작하지 않는다")
			w.advance(0.2 + cfg.Spawn.PollInterval + 0.1)
			check(w.loadCalls == calls + 1, "쿨타임 후 한 번만 시작", w.loadCalls - calls)
			local spawned = w.events[#w.events]
			check(spawned.kind == "Spawned", "새 캐릭터 확정")
			local lateness = spawned.t - (deadAt + cfg.Faction.RespawnCooldown)
			check(
				lateness >= -EPS and lateness <= cfg.Spawn.PollInterval + 0.2,
				"지연 오차는 PollInterval 이내",
				lateness
			)
			noErrors(w)
		end)
	end)

	t.describe(
		"SpawnService 시뮬레이션: 사망과 부활(사망 페널티 없음, 쿨타임 15초 = Config)",
		function()
			t.test(
				"사망하면 Dead, SpawnAt = 사망 시각 + RespawnCooldown, CharacterDied 1회, 진영 유지, 쿨타임 후 새 캐릭터",
				function()
					local w = buildWorld()
					w.start()
					local cfg = w.config.Faction
					local player = w.join("A")
					w.select(player, "Civilian")
					w.advance(1)
					local first = player.Character
					check(w.service.getPhase(player) == "Alive", "Alive")
					local deathAt = w.sched.now
					w.kill(first)
					check(w.service.getPhase(player) == "Dead", "사망 후 Dead")
					check(
						near(player:GetAttribute("SpawnAt"), deathAt + cfg.RespawnCooldown),
						"SpawnAt",
						player:GetAttribute("SpawnAt")
					)
					check(near(w.service.getSpawnAt(player), deathAt + cfg.RespawnCooldown), "getSpawnAt")
					check(
						w.count("Died") == 1 and w.events[2].faction == "Civilian" and w.events[2].character == first,
						"CharacterDied 1회"
					)
					check(player:GetAttribute("Faction") == "Civilian", "사망해도 진영 유지")
					first:Destroy() -- 캐릭터 제거(AncestryChanged)도 중복 사건을 만들지 않는다
					check(w.count("Died") == 1, "Died 중복 없음")
					check(player.Character == first, "시체는 다음 스폰까지 그대로")
					w.advance(cfg.RespawnCooldown - 0.3)
					check(w.service.getPhase(player) == "Dead", "쿨타임 전에는 Dead")
					w.advance(0.3 + w.config.Spawn.PollInterval + w.streamDelay + w.loadDelay + 0.3)
					check(
						w.service.getPhase(player) == "Alive" and player.Character ~= first,
						"쿨타임 후 새 캐릭터로 Alive"
					)
					check(w.count("Spawned") == 2 and player:GetAttribute("SpawnAt") == 0, "Spawned 2회, SpawnAt = 0")
					noErrors(w)
				end
			)

			t.test("캐릭터가 사라지기만 해도(AncestryChanged) 사망으로 처리한다", function()
				local w = buildWorld()
				w.start()
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(1)
				player.Character:Destroy()
				check(w.service.getPhase(player) == "Dead" and w.count("Died") == 1, "사망 처리")
				noErrors(w)
			end)

			t.test(
				"생성 중에 이미 죽어 있으면 CharacterSpawned 다음에 CharacterDied 가 나간다",
				function()
					local w = buildWorld({ deadOnArrival = true })
					w.start()
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(2)
					check(w.events[1] ~= nil and w.events[1].kind == "Spawned", "첫 이벤트는 Spawned")
					check(w.events[2] ~= nil and w.events[2].kind == "Died", "둘째 이벤트는 Died")
					check(w.service.getPhase(player) == "Dead", "Dead")
					noErrors(w)
				end
			)
		end
	)

	t.describe(
		"SpawnService 시뮬레이션: 진영 전환(파밍 아이템 정리는 10단계, 캐릭터는 즉시 제거)",
		function()
			t.test(
				"Alive 에서 전환하면 캐릭터를 즉시 Destroy 하고 SwitchDelay 뒤 새 진영 패드에서 스폰한다(사망 아님)",
				function()
					local w = buildWorld()
					w.start()
					local cfg = w.config
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(1)
					local first = player.Character
					local t0 = w.sched.now
					w.select(player, "Civilian")
					check(w.destroyed(first) and player.Character == nil, "현재 캐릭터 Destroy + Character = nil")
					check(w.service.getPhase(player) == "Switching", "Switching")
					check(
						near(player:GetAttribute("SpawnAt"), t0 + cfg.Faction.SwitchDelay),
						"SpawnAt = now + SwitchDelay"
					)
					check(w.count("Died") == 0, "전환은 사망이 아니다")
					w.advance(cfg.Faction.SwitchDelay - 1)
					check(w.service.getPhase(player) == "Switching", "대기 중")
					w.advance(1 + cfg.Spawn.PollInterval + 1)
					check(w.service.getPhase(player) == "Alive", "새 진영으로 Alive")
					check(
						withinPad(w, player.Character, "Civilian"),
						"민간인 패드에서 스폰",
						pos(player.Character).X
					)
					check(player.Character:GetAttribute("Faction") == "Civilian", "새 캐릭터 Faction")
					check(w.count("Spawned") == 2 and w.events[#w.events].faction == "Civilian", "Spawned 진영")
					noErrors(w)
				end
			)

			t.test(
				"사망 중 전환하면 둘 중 늦은 시각(남은 부활 시각 vs now + SwitchDelay)에 스폰한다",
				function()
					local w = buildWorld({
						config = function(cfg)
							cfg.Faction = table.clone(cfg.Faction)
							cfg.Faction.SwitchDelay = 2 -- 사망 쿨타임보다 짧게
						end,
					})
					w.start()
					local cfg = w.config
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(1)
					local deathAt = w.sched.now
					local corpse = player.Character
					w.kill(corpse)
					w.advance(5)
					w.select(player, "Civilian")
					check(player.Character == nil and w.destroyed(corpse), "사망 중 전환해도 시체 제거")
					check(
						near(player:GetAttribute("SpawnAt"), deathAt + cfg.Faction.RespawnCooldown),
						"SpawnAt = 남은 부활 시각",
						player:GetAttribute("SpawnAt")
					)
					check(w.count("Died") == 1, "전환으로 Died 가 더 나가지 않는다")
					noErrors(w)
				end
			)

			-- 사망 → 전환 → (그 대기 중) 재전환: 사망 중 첫 전환의 결과는 Switching 이라서, 재전환이 남은 부활 시각을 버리면
			-- 전환 대기(SwitchDelay)가 부활 쿨타임보다 짧거나 0 일 때 전환 두 번으로 쿨타임이 사라진다(D-012).
			for _, switchDelay in { 2, 0 } do
				t.test(
					"사망 중 전환한 뒤 그 대기 중에 다시 전환해도 부활 쿨타임이 끝나기 전에는 스폰하지 않는다(SwitchDelay "
						.. switchDelay
						.. ")",
					function()
						local w = buildWorld({
							config = function(cfg)
								cfg.Faction = table.clone(cfg.Faction)
								cfg.Faction.SwitchDelay = switchDelay -- 사망 쿨타임보다 짧게
							end,
						})
						w.start()
						local cfg = w.config
						local player = w.join("A")
						w.select(player, "Military")
						w.advance(1)
						local deathAt = w.sched.now
						local deadline = deathAt + cfg.Faction.RespawnCooldown
						w.kill(player.Character)
						w.advance(2)
						w.select(player, "Civilian") -- 사망 중 첫 전환
						check(
							w.service.getPhase(player) == "Switching" and near(player:GetAttribute("SpawnAt"), deadline),
							"첫 전환: 남은 부활 시각 유지",
							player:GetAttribute("SpawnAt")
						)
						w.advance(1)
						w.select(player, "Military") -- 대기 중 재전환(하한이 버려지면 지금 + SwitchDelay 로 앞당겨진다)
						check(
							w.service.getPhase(player) == "Switching" and player.Character == nil,
							"재전환 직후에도 Switching(곧바로 스폰하지 않는다)",
							w.service.getPhase(player)
						)
						check(
							near(player:GetAttribute("SpawnAt"), deadline),
							"재전환해도 SpawnAt Attribute 는 남은 부활 시각 그대로",
							player:GetAttribute("SpawnAt")
						)
						-- 하한이 버려졌다면 부활했을 시각(재전환 + SwitchDelay + 폴링·스트리밍·생성 시간)을 넘겨도 스폰하지 않는다
						w.advance(switchDelay + cfg.Spawn.PollInterval + w.streamDelay + w.loadDelay + 1)
						check(w.sched.now < deadline - 1, "(시험 전제) 아직 쿨타임 안", w.sched.now)
						check(w.loadCalls == 1, "LoadCharacterAsync 는 처음 한 번뿐", w.loadCalls)
						check(
							w.service.getPhase(player) == "Switching",
							"여전히 Switching",
							w.service.getPhase(player)
						)
						-- 쿨타임이 끝나면 마지막으로 고른 진영으로 스폰한다
						w.advance(deadline - w.sched.now + cfg.Spawn.PollInterval + w.streamDelay + w.loadDelay + 0.5)
						check(
							w.service.getPhase(player) == "Alive"
								and player.Character:GetAttribute("Faction") == "Military",
							"쿨타임 뒤 마지막 진영으로 스폰",
							w.service.getPhase(player)
						)
						check(
							w.loadCalls == 2 and w.count("Died") == 1,
							"스폰은 처음 한 번 + 부활 한 번",
							w.loadCalls
						)
						noErrors(w)
					end
				)
			end

			t.test(
				"스트리밍 대기 중 전환하면 낡은 스폰은 LoadCharacterAsync 를 부르지 않는다",
				function()
					local w = buildWorld({ streamDelay = 1.0 })
					w.start()
					local cfg = w.config
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(0.3)
					w.select(player, "Civilian")
					check(w.service.getPhase(player) == "Switching", "Switching")
					w.advance(1.0)
					check(w.loadCalls == 0, "LoadCharacterAsync 호출 없음", w.loadCalls)
					check(w.count("Spawned") == 0 and player.Character == nil, "아무것도 만들어지지 않았다")
					w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + 3)
					check(w.service.getPhase(player) == "Alive" and w.loadCalls == 1, "대기 후 정상 스폰")
					check(player.Character:GetAttribute("Faction") == "Civilian", "새 진영 캐릭터")
					noErrors(w)
				end
			)

			t.test(
				"생성(LoadCharacterAsync) 중 전환하면 진행 중이던 캐릭터도 제거하고 낡은 결과는 확정하지 않는다",
				function()
					local w = buildWorld({ loadDelay = 2.0 })
					w.start()
					local cfg = w.config
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(w.streamDelay + 0.5)
					check(w.loadCalls == 1 and player.Character ~= nil, "LoadCharacterAsync 진행 중")
					local inflight = player.Character
					w.select(player, "Civilian")
					check(w.destroyed(inflight) and player.Character == nil, "진행 중이던 캐릭터 제거")
					w.advance(2.5)
					check(w.count("Spawned") == 0, "낡은 결과로 Spawned 가 나가지 않는다")
					check(w.service.getPhase(player) == "Switching" and player.Character == nil, "여전히 Switching")
					w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + 3)
					check(
						w.service.getPhase(player) == "Alive" and w.count("Spawned") == 1,
						"새 진영으로 한 번만 Spawned"
					)
					noErrors(w)
				end
			)

			t.test("생성이 겹쳐도 낡은 쪽이 새 스폰의 캐릭터를 건드리지 않는다", function()
				local w = buildWorld({
					loadDelay = 3.0,
					config = function(cfg)
						cfg.Faction = table.clone(cfg.Faction)
						cfg.Faction.SwitchDelay = 0.5
					end,
				})
				w.start()
				local cfg = w.config
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(w.streamDelay + 0.3) -- 첫 번째가 LoadCharacterAsync 안에서 대기
				w.select(player, "Civilian")
				w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + 0.3 + w.streamDelay)
				check(w.loadCalls == 2, "두 번째 생성이 시작됨", w.loadCalls)
				w.advance(7) -- 두 번째가 끝나기 전에 첫 번째가 먼저 돌아온다
				check(
					w.service.getPhase(player) == "Alive" and w.count("Spawned") == 1,
					"새 스폰만 확정",
					w.service.getPhase(player)
				)
				local character = player.Character
				check(
					character ~= nil and not w.destroyed(character) and character:GetAttribute("Faction") == "Civilian",
					"새 캐릭터가 살아 있다"
				)
				check(
					w.loadCalls == 2,
					"낡은 쪽이 새 캐릭터를 지워서 재시도하는 일이 없다",
					w.loadCalls
				)
				noErrors(w)
			end)
		end
	)

	t.describe("SpawnService 시뮬레이션: 이탈", function()
		for _, factionFirst in { false, true } do
			local label = factionFirst and "FactionService 의 Left 가 먼저"
				or "SpawnService 의 PlayerRemoving 이 먼저"
			t.test("스폰 중 이탈(" .. label .. "): 시그널 없이 조용히 끝난다", function()
				local w = buildWorld({ loadDelay = 1.0 })
				w.start()
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(0.5)
				w.leave(player, factionFirst)
				w.advance(3)
				check(
					w.count("Spawned") == 0 and w.count("Died") == 0,
					"이탈한 플레이어에 대한 시그널 없음"
				)
				check(w.service.getPhase(player) == "Unselected", "record 삭제")
				noErrors(w)
			end)
		end

		t.test("Alive 에서 이탈해도 CharacterDied 는 나가지 않는다(사망이 아님)", function()
			local w = buildWorld()
			w.start()
			local player = w.join("A")
			w.select(player, "Military")
			w.advance(1)
			w.leave(player, false)
			check(w.count("Died") == 0, "이탈은 사망이 아니다")
			check(w.service.getPhase(player) == "Unselected", "record 삭제")
			noErrors(w)
		end)

		t.test("FactionChanged(Left) 가 없어도 PlayerRemoving 만으로 record 가 지워진다", function()
			local w = buildWorld()
			w.start()
			local player = w.join("A")
			w.select(player, "Military")
			w.advance(1)
			check(w.service.getPhase(player) == "Alive", "Alive")
			w.leave(player, false, true)
			check(w.service.getPhase(player) == "Unselected" and w.service.getSpawnAt(player) == 0, "record 삭제")
			noErrors(w)
		end)
	end)

	t.describe("SpawnService 시뮬레이션: 무단 캐릭터 제거(캐릭터 생성은 SpawnService 만)", function()
		t.test(
			"진영 선택 전, 또는 다른 코드가 LoadCharacterAsync 를 부르면 그 캐릭터를 제거하고 이후 정상 부활한다",
			function()
				local w = buildWorld()
				w.start()
				local player = w.join("A")
				local rogue = w.makeCharacter(player)
				player.Character = rogue
				check(w.destroyed(rogue) and player.Character == nil, "미선택 단계의 캐릭터 제거")
				check(w.logCount("Warn", "허가되지 않은 캐릭터") == 1, "경고 로그")
				w.select(player, "Military")
				w.advance(1)
				local own = player.Character
				w.runCo(coroutine.create(function()
					player:LoadCharacterAsync() -- 규칙을 어기는 다른 코드
				end))
				w.advance(1)
				check(w.destroyed(own), "엔진이 우리 캐릭터를 교체함")
				check(
					w.count("Died") == 1 and w.service.getPhase(player) == "Dead",
					"교체된 캐릭터는 사망 처리 → Dead"
				)
				check(player.Character == nil, "무단 새 캐릭터도 제거됨", player.Character)
				check(w.logCount("Debug", "낡은 캐릭터") >= 1, "대기 단계의 도착은 debug 로그")
				waitRespawn(w)
				check(
					w.service.getPhase(player) == "Alive" and not w.destroyed(player.Character),
					"이후 정상 부활"
				)
				noErrors(w)
			end
		)
	end)

	t.describe("SpawnService 시뮬레이션: 생성 실패와 안전장치", function()
		t.test(
			"생성에 실패하면 Dead(SpawnRetryDelay)로 재시도하고 사망으로 취급하지 않는다",
			function()
				local w = buildWorld({ loadErrors = { [1] = "첫 시도 실패" } })
				w.start()
				local cfg = w.config
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(w.streamDelay + 0.1)
				check(w.service.getPhase(player) == "Dead", "실패 후 Dead", w.service.getPhase(player))
				local remaining = player:GetAttribute("SpawnAt") - w.sched.now
				check(
					remaining > 0 and remaining <= cfg.Faction.SpawnRetryDelay + EPS,
					"SpawnAt = 실패 시각 + SpawnRetryDelay",
					remaining
				)
				check(w.logCount("Warn", "스폰 실패") == 1, "실패 경고 로그")
				check(w.count("Died") == 0, "실패는 사망이 아니다")
				w.advance(cfg.Faction.SpawnRetryDelay + cfg.Spawn.PollInterval + w.streamDelay + w.loadDelay + 0.3)
				check(
					w.service.getPhase(player) == "Alive" and w.loadCalls == 2,
					"재시도로 성공",
					w.service.getPhase(player)
				)
				noErrors(w)
			end
		)

		t.test(
			"LoadCharacterAsync 가 캐릭터를 교체하지 못하면 이전 시체를 새 캐릭터로 확정하지 않는다",
			function()
				local w = buildWorld({ loadNoop = { [2] = true } })
				w.start()
				local cfg = w.config
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(1)
				local first = player.Character
				w.kill(first)
				w.advance(cfg.Faction.RespawnCooldown + cfg.Spawn.PollInterval + 0.5)
				check(
					w.loadCalls >= 2 and w.count("Spawned") == 1,
					"시체를 새 캐릭터로 확정하지 않는다",
					w.count("Spawned")
				)
				check(w.logCount("Warn", "스폰 실패") >= 1, "실패 경고")
				w.advance(cfg.Faction.SpawnRetryDelay + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(player) == "Alive" and player.Character ~= first and w.count("Spawned") == 2,
					"재시도에서 성공"
				)
				noErrors(w)
			end
		)

		t.test(
			"스폰 중 예기치 않은 오류가 나도 Spawning 에 갇히지 않고 재시도 대기로 간다",
			function()
				local w = buildWorld()
				w.start()
				local cfg = w.config
				local original = w.spawnPlacement.padSpawnPosition
				w.spawnPlacement.padSpawnPosition = function()
					error("예기치 않은 폭발")
				end
				local player = w.join("A")
				w.select(player, "Military")
				check(w.service.getPhase(player) == "Dead", "오류 후 Dead", w.service.getPhase(player))
				check(w.logCount("Error", "예기치 않은 오류") == 1, "오류 로그")
				w.spawnPlacement.padSpawnPosition = original
				w.advance(cfg.Faction.SpawnRetryDelay + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(player) == "Alive",
					"오류가 사라지면 정상 스폰",
					w.service.getPhase(player)
				)
				check(#w.errors == 0, "처리되지 않은 오류 없음", w.errors[1])
			end
		)

		t.test("RequestStreamAroundAsync 가 실패해도 스폰은 진행한다", function()
			local w = buildWorld({ streamError = "스트리밍 불가" })
			w.start()
			local player = w.join("A")
			w.select(player, "Military")
			w.advance(1)
			check(w.service.getPhase(player) == "Alive", "Alive")
			noErrors(w)
		end)
	end)

	t.describe("SpawnService 시뮬레이션: 스폰 공급자(registerSpawnProvider)", function()
		t.test(
			"공급자가 준 CFrame 에서 스폰하고, 해제하면 임시 패드로 돌아가며, 교체 시 이전 해제 함수는 새 공급자를 지우지 않는다",
			function()
				local w = buildWorld()
				w.start()
				local target = w.cframe.new(500, 50, 500)
				local calls = {}
				local unregister = w.service.registerSpawnProvider("Military", function(player)
					table.insert(calls, player)
					return target
				end)
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(1)
				local p = pos(player.Character)
				check(p.X == 500 and p.Y == 50 and p.Z == 500, "공급자 CFrame 에서 스폰", p.X)
				check(calls[1] == player, "공급자가 player 를 받는다")
				local other = w.join("B")
				w.select(other, "Civilian")
				w.advance(1)
				check(withinPad(w, other.Character, "Civilian"), "공급자 없는 진영은 패드")
				-- 해제
				unregister()
				unregister() -- 두 번 불러도 안전
				w.kill(player.Character)
				waitRespawn(w)
				check(withinPad(w, player.Character, "Military"), "해제 후 패드 위치")
				-- 교체
				local oldUnregister = w.service.registerSpawnProvider("Military", function()
					return w.cframe.new(1, 2, 3)
				end)
				w.service.registerSpawnProvider("Military", function()
					return w.cframe.new(7, 8, 9)
				end)
				check(w.logCount("Info", "교체했다") == 1, "교체 시 info 로그")
				oldUnregister()
				w.kill(player.Character)
				waitRespawn(w)
				check(
					pos(player.Character).X == 7,
					"이전 해제 함수는 새 공급자를 지우지 않는다",
					pos(player.Character).X
				)
				noErrors(w)
			end
		)

		t.test("공급자가 nil·오류·잘못된 값·NaN 을 돌려주면 임시 패드로 대체한다", function()
			local w = buildWorld()
			w.start()
			local cases = {
				{
					name = "nil",
					fn = function()
						return nil
					end,
					warns = false,
				},
				{
					name = "오류",
					fn = function()
						error("공급자 폭발")
					end,
					warns = true,
				},
				{
					name = "문자열",
					fn = function()
						return "x"
					end,
					warns = true,
				},
				{
					name = "NaN",
					fn = function()
						return w.cframe.new(0 / 0, 1, 1)
					end,
					warns = false,
				},
			}
			for _, case in cases do
				local unregister = w.service.registerSpawnProvider("Military", case.fn)
				local player = w.join("P_" .. case.name)
				w.select(player, "Military")
				w.advance(1)
				check(
					player.Character ~= nil and w.service.getPhase(player) == "Alive",
					case.name .. ": 스폰은 성공"
				)
				check(
					withinPad(w, player.Character, "Military"),
					case.name .. ": 패드 위치로 대체",
					pos(player.Character).X
				)
				if case.warns then
					check(w.logCount("Warn", "스폰 공급자") >= 1, case.name .. ": 경고 로그")
				end
				unregister()
			end
			noErrors(w)
		end)

		t.test("알 수 없는 진영이나 함수가 아닌 인자로 등록하면 오류", function()
			local w = buildWorld()
			w.start()
			check(not pcall(w.service.registerSpawnProvider, "Nope", function() end), "알 수 없는 진영")
			check(not pcall(w.service.registerSpawnProvider, "Military", 5), "함수가 아님")
			check(
				not pcall(w.service.registerCharacterProvider, "Nope", function() end),
				"캐릭터 공급자도 같은 검증"
			)
			noErrors(w)
		end)
	end)

	t.describe("SpawnService 시뮬레이션: 캐릭터 공급자(registerCharacterProvider)", function()
		t.test(
			"공급자 모델을 투입하고(이름·위치·Parent), 부활 때 이전 시체를 치운다",
			function()
				local w = buildWorld()
				w.start()
				local cfg = w.config
				local made = {}
				w.service.registerCharacterProvider("Monster", function(player)
					local model = w.makeCharacter(player)
					model.Name = "Custom"
					table.insert(made, model)
					return model
				end)
				local player = w.join("Mon")
				w.select(player, "Monster")
				w.advance(1)
				local character = player.Character
				check(
					character == made[1] and character.Parent == w.workspace and character.Name == "Mon",
					"공급자 모델 투입(이름 = 플레이어)",
					character and character.Name
				)
				check(w.loadCalls == 0, "기본 LoadCharacterAsync 는 부르지 않는다")
				local p = pos(character)
				local padHeight = w.padSpecs.SpawnPad_Monster.Size[2]
				check(
					near(p.Y, cfg.Spawn.Pads.Monster[2] + padHeight / 2 + cfg.Spawn.SpawnHeightOffset)
						and withinPad(w, character, "Monster"),
					"스폰 CFrame 으로 PivotTo",
					p.Y
				)
				check(
					w.service.getPhase(player) == "Alive" and character:GetAttribute("Faction") == "Monster",
					"Alive + Faction Attribute"
				)
				check(
					not w.destroyed(character) and w.logCount("Warn", "허가되지 않은") == 0,
					"자기 모델을 무단 캐릭터로 지우지 않는다"
				)
				w.kill(character)
				check(w.count("Died") == 1, "공급자 모델도 사망 감지")
				waitRespawn(w)
				check(
					w.destroyed(character) and player.Character == made[2] and w.service.getPhase(player) == "Alive",
					"시체를 치우고 새 공급자 모델 투입"
				)
				noErrors(w)
			end
		)

		t.test(
			"공급자가 nil·오류·Model 아님·부모 있음·Humanoid 없음이면 경고하고 기본 휴머노이드로 대체한다",
			function()
				local w = buildWorld()
				w.start()
				local parented = w.newInstance("Model", "Parented")
				parented.Parent = w.workspace
				local cases = {
					{
						name = "nil",
						fn = function()
							return nil
						end,
					},
					{
						name = "오류",
						fn = function()
							error("모델 폭발")
						end,
					},
					{
						name = "Model 아님",
						fn = function()
							return 5
						end,
					},
					{
						name = "부모 있음",
						fn = function()
							return parented
						end,
					},
					{
						name = "Humanoid 없음",
						fn = function()
							return w.newInstance("Model", "NoHumanoid")
						end,
					},
				}
				for _, case in cases do
					local before = w.logCount("Warn", "캐릭터 공급자")
					w.service.registerCharacterProvider("Monster", case.fn)
					local player = w.join("Q_" .. case.name)
					w.select(player, "Monster")
					w.advance(1)
					check(
						player.Character ~= nil and w.service.getPhase(player) == "Alive",
						case.name .. ": 기본 휴머노이드로 스폰"
					)
					check(w.logCount("Warn", "캐릭터 공급자") == before + 1, case.name .. ": 경고 로그 1회")
				end
				check(not w.destroyed(parented), "부모가 있는 인스턴스는 파괴하지 않고 거부")
				noErrors(w)
			end
		)

		t.test(
			"공급자가 yield 하는 동안 전환하면 만든 모델은 폐기하고 투입하지 않는다",
			function()
				local w = buildWorld()
				w.start()
				local cfg = w.config
				local created = nil
				w.service.registerCharacterProvider("Monster", function(player)
					coroutine.yield(1.0) -- 모델을 만드는 데 시간이 걸린다
					created = w.makeCharacter(player)
					return created
				end)
				local player = w.join("Mon")
				w.select(player, "Monster")
				w.advance(0.5)
				w.select(player, "Civilian")
				w.advance(1.5)
				check(created ~= nil and w.destroyed(created), "낡은 공급자 모델은 Destroy")
				check(player.Character == nil and w.count("Spawned") == 0, "투입되지 않았다")
				w.advance(cfg.Faction.SwitchDelay + 2)
				check(
					w.service.getPhase(player) == "Alive" and player.Character:GetAttribute("Faction") == "Civilian",
					"새 진영은 정상 스폰"
				)
				noErrors(w)
			end
		)
	end)

	t.describe("SpawnService 시뮬레이션: 이벤트 전달 방식(즉시 / 지연)", function()
		for _, deferred in { false, true } do
			t.test(
				"기본·공급자 경로 모두 자기 캐릭터를 무단 캐릭터로 지우지 않는다("
					.. (deferred and "Deferred" or "Immediate")
					.. ")",
				function()
					local w = buildWorld({ deferredEvents = deferred })
					w.start()
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(1)
					check(w.service.getPhase(player) == "Alive" and not w.destroyed(player.Character), "기본 경로")
					-- 공급자 경로: 투입 직후 같은 스레드에서 확정까지 끝나서 Deferred 에서 가장 위험하다
					w.service.registerCharacterProvider("Monster", function(owner)
						return w.makeCharacter(owner)
					end)
					local monster = w.join("B")
					w.select(monster, "Monster")
					w.advance(1)
					check(
						w.service.getPhase(monster) == "Alive" and not w.destroyed(monster.Character),
						"공급자 경로"
					)
					local first = monster.Character
					w.kill(first)
					waitRespawn(w)
					check(
						w.service.getPhase(monster) == "Alive"
							and monster.Character ~= first
							and not w.destroyed(monster.Character),
						"부활 후에도 정상"
					)
					check(w.logCount("Warn", "허가되지 않은") == 0, "무단 캐릭터 경고가 없다")
					noErrors(w)
				end
			)
		end
	end)

	t.describe("SpawnService 시뮬레이션: 중복 사망 사건", function()
		t.test(
			"지연 전달에서 Died 와 Destroy(AncestryChanged)가 한 스레드에서 연달아 와도 CharacterDied 는 한 번만 나간다",
			function()
				local w = buildWorld({ deferredEvents = true })
				w.start()
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(1)
				local character = player.Character
				w.runCo(coroutine.create(function()
					w.kill(character) -- Died 호출이 대기열에 들어간다
					character:Destroy() -- 연결은 끊기지만 대기 중인 호출은 그대로 실행된다
				end))
				check(w.service.getPhase(player) == "Dead", "Dead", w.service.getPhase(player))
				check(w.count("Died") == 1, "CharacterDied 1회", w.count("Died"))
				noErrors(w)
			end
		)
	end)

	t.describe(
		"SpawnService 시뮬레이션: 낡은 생성 결과 폐기(엔진이 취소를 어떻게 다루든 낡은 캐릭터가 남지 않는다)",
		function()
			-- 공식 문서(Player:LoadCharacterAsync)는 생성 도중 캐릭터가 파괴되거나 플레이어가 나갔을 때의 동작을 적지 않았다.
			-- 기본 가짜 엔진은 '조용히 끝난다'이고, 그러면 서비스의 폐기 분기(discardStaleCharacter, 무단 캐릭터 표시 등)는 한 번도 실행되지 않는다.
			-- 그래서 엔진이 취소를 오류로 알리거나, 눈치채지 못하고 새 캐릭터를 붙이거나, 아무것도 정리하지 않고 끝내는 경우를 가정해 본다.
			-- 어느 경우에도 낡은 캐릭터가 남거나 나간 사람·전환한 사람에게 Spawned/Died 가 나가면 안 된다(stage-1 §3.9 규칙 4).
			-- 이 방어 줄들을 지우면 아래 시험이 실패해야 한다: discardStaleCharacter 의 made:Destroy(), loadDefaultCharacter 의
			-- claimCharacter(made), handleDeath 의 records 검사, onCharacterAdded 의 records 검사(심층 방어 시험).
			-- 실제 엔진이 어느 쪽인지는 Studio 에서 확인한다(PROGRESS.md 의 사용자 직접 확인 목록).

			local leaveCases = {
				{
					label = "취소를 모르고 나간 플레이어에게 새 캐릭터를 붙여 workspace 에 올린다",
					opts = { loadOnCancel = "deliver" },
				},
				{
					label = "player not in world 오류를 내고 생성 중이던 모델을 치우지 않는다",
					opts = { loadOnCancel = "error", leaveKeepsInflight = true },
				},
				{
					label = "조용히 끝나지만 생성 중이던 모델을 치우지 않는다",
					opts = { loadOnCancel = "silent", leaveKeepsInflight = true },
				},
			}
			for _, case in leaveCases do
				for _, factionFirst in { false, true } do
					local order = factionFirst and "FactionService 의 Left 가 먼저"
						or "SpawnService 의 PlayerRemoving 이 먼저"
					t.test(
						"생성 중 이탈, 엔진이 "
							.. case.label
							.. "("
							.. order
							.. "): 낡은 캐릭터가 남지 않고 시그널도 없다",
						function()
							local options = table.clone(case.opts)
							options.loadDelay = 1.0
							local w = buildWorld(options)
							w.start()
							local player = w.join("A")
							w.select(player, "Military")
							w.advance(0.5)
							local inflight = player.Character
							check(
								inflight ~= nil and not w.destroyed(inflight),
								"생성 중인 캐릭터가 있다(시험 전제)"
							)
							w.leave(player, factionFirst)
							w.advance(3)
							check(#leaked(w) == 0, "낡은 캐릭터가 파괴되지 않고 남았다", #leaked(w))
							check(#liveCharacters(w) == 0, "workspace 에 캐릭터가 남았다", #liveCharacters(w))
							check(
								w.count("Spawned") == 0 and w.count("Died") == 0,
								"이탈한 플레이어에 대한 시그널 없음"
							)
							check(
								w.logCount("Warn", "스폰 실패") == 0,
								"낡은 결과는 재시도 대기로 보내지 않는다"
							)
							check(w.service.getPhase(player) == "Unselected", "record 삭제")
							noErrors(w)
						end
					)
				end
			end

			for _, deferred in { false, true } do
				t.test(
					"생성 중 전환, 엔진이 취소를 모르고 새 캐릭터를 끝까지 붙여도("
						.. (deferred and "Deferred" or "Immediate")
						.. ") 낡은 캐릭터가 남지 않고, 이후 새 진영으로 한 번만 스폰한다",
					function()
						local w = buildWorld({ loadDelay = 2.0, loadOnCancel = "deliver", deferredEvents = deferred })
						w.start()
						local cfg = w.config
						local player = w.join("A")
						w.select(player, "Military")
						w.advance(w.streamDelay + 0.5)
						check(
							w.loadCalls == 1 and player.Character ~= nil,
							"LoadCharacterAsync 진행 중(시험 전제)"
						)
						w.select(player, "Civilian")
						w.advance(2.5)
						check(#leaked(w) == 0, "낡은 캐릭터가 파괴되지 않고 남았다", #leaked(w))
						check(#liveCharacters(w) == 0, "workspace 에 캐릭터가 남았다", #liveCharacters(w))
						check(player.Character == nil, "Player.Character 도 비어 있다", player.Character)
						check(
							w.count("Spawned") == 0 and w.count("Died") == 0,
							"낡은 결과로 시그널이 나가지 않는다"
						)
						check(
							w.service.getPhase(player) == "Switching",
							"여전히 Switching",
							w.service.getPhase(player)
						)
						w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + w.streamDelay + w.loadDelay + 1)
						check(
							w.service.getPhase(player) == "Alive" and w.count("Spawned") == 1,
							"새 진영으로 한 번만 Spawned",
							w.count("Spawned")
						)
						check(
							#leaked(w, { player.Character }) == 0 and #liveCharacters(w) == 1,
							"살아 있는 캐릭터는 새 것 하나뿐"
						)
						check(player.Character:GetAttribute("Faction") == "Civilian", "새 진영 캐릭터")
						noErrors(w)
					end
				)
			end

			t.test(
				"생성 중 전환, 엔진이 오류를 내도 낡은 결과는 재시도 대기로 보내지 않고 전환 대기를 그대로 이어 간다",
				function()
					local w = buildWorld({ loadDelay = 2.0, loadOnCancel = "error" })
					w.start()
					local cfg = w.config
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(w.streamDelay + 0.5)
					local switchedAt = w.sched.now
					w.select(player, "Civilian")
					w.advance(2.5)
					check(
						w.logCount("Warn", "스폰 실패") == 0,
						"낡아진 생성의 오류는 실패로 세지 않는다"
					)
					check(w.service.getPhase(player) == "Switching", "여전히 Switching", w.service.getPhase(player))
					check(
						near(player:GetAttribute("SpawnAt"), switchedAt + cfg.Faction.SwitchDelay),
						"SpawnAt 은 전환 시각 + SwitchDelay 그대로",
						player:GetAttribute("SpawnAt")
					)
					check(
						#leaked(w) == 0 and player.Character == nil,
						"낡은 캐릭터가 남지 않았다",
						#leaked(w)
					)
					w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + w.streamDelay + w.loadDelay + 1)
					check(
						w.service.getPhase(player) == "Alive" and w.count("Spawned") == 1,
						"새 진영으로 한 번만 Spawned",
						w.count("Spawned")
					)
					noErrors(w)
				end
			)

			t.test(
				"생성이 캐릭터를 workspace 에 올린 뒤 오류로 끝나면 그 캐릭터를 남기지 않고 재시도 대기로 보낸다",
				function()
					local w = buildWorld({ loadErrorsAfterAttach = { [1] = "외형 적용 실패" } })
					w.start()
					local cfg = w.config
					local player = w.join("A")
					w.select(player, "Military")
					w.advance(w.streamDelay + w.loadDelay + 0.1)
					check(
						w.loadCalls == 1 and w.service.getPhase(player) == "Dead",
						"오류로 재시도 대기",
						w.service.getPhase(player)
					)
					check(
						w.logCount("Warn", "스폰 실패") == 1,
						"실패 경고 1회",
						w.logCount("Warn", "스폰 실패")
					)
					check(
						#leaked(w) == 0 and #liveCharacters(w) == 0,
						"반쯤 만들어진 캐릭터가 재시도 대기 동안 남아 있다",
						#leaked(w)
					)
					check(w.count("Spawned") == 0 and w.count("Died") == 0, "시그널 없음")
					w.advance(cfg.Faction.SpawnRetryDelay + cfg.Spawn.PollInterval + w.streamDelay + w.loadDelay + 0.5)
					check(
						w.service.getPhase(player) == "Alive" and w.loadCalls == 2,
						"재시도로 성공",
						w.loadCalls
					)
					check(
						#leaked(w, { player.Character }) == 0 and #liveCharacters(w) == 1,
						"살아 있는 캐릭터는 하나뿐"
					)
					noErrors(w)
				end
			)

			-- LoadCharacterAsync 가 양보 없이 돌아오면 CharacterAdded 가 Deferred 로 늦게 도착한다. 그때는 이미 Alive 라서
			-- (loadDefaultCharacter 가 미리 표시해 두지 않으면) 자기 캐릭터가 무단 캐릭터로 오인되어 지워진다.
			for _, deferred in { false, true } do
				t.test(
					"LoadCharacterAsync 가 양보 없이 돌아와도("
						.. (deferred and "Deferred" or "Immediate")
						.. ") 자기 캐릭터를 무단 캐릭터로 지우지 않고 부활도 정상이다",
					function()
						local w = buildWorld({ loadNoYield = true, deferredEvents = deferred })
						w.start()
						local player = w.join("A")
						w.select(player, "Military")
						w.advance(1)
						check(w.service.getPhase(player) == "Alive", "Alive", w.service.getPhase(player))
						check(
							player.Character ~= nil and not w.destroyed(player.Character),
							"자기 캐릭터가 지워지지 않았다"
						)
						check(w.logCount("Warn", "허가되지 않은") == 0, "무단 캐릭터 경고가 없다")
						check(w.count("Died") == 0, "사망으로 오인되지 않는다", w.count("Died"))
						local first = player.Character
						w.kill(first)
						waitRespawn(w)
						check(
							w.service.getPhase(player) == "Alive"
								and player.Character ~= first
								and not w.destroyed(player.Character),
							"부활 후에도 정상"
						)
						check(w.count("Spawned") == 2 and w.count("Died") == 1, "Spawned 2회, Died 1회")
						noErrors(w)
					end
				)
			end

			for _, action in { "전환", "이탈" } do
				t.test(
					"스폰 위치 공급자가 yield 하는 동안 "
						.. action
						.. "하면 스트리밍도 캐릭터 생성도 시작하지 않는다",
					function()
						local w = buildWorld()
						w.start()
						w.service.registerSpawnProvider("Military", function()
							coroutine.yield(1.0) -- 위치를 정하는 데 시간이 걸린다
							return w.cframe.new(500, 50, 500)
						end)
						local player = w.join("A")
						w.select(player, "Military")
						w.advance(0.5)
						check(
							w.service.getPhase(player) == "Spawning" and w.streamCalls == 0,
							"공급자 대기 중(시험 전제)"
						)
						if action == "전환" then
							w.select(player, "Civilian")
						else
							w.leave(player, false)
						end
						w.advance(1.5)
						check(
							w.streamCalls == 0 and w.loadCalls == 0,
							"낡은 스폰은 스트리밍도 생성도 하지 않는다",
							w.streamCalls
						)
						check(w.count("Spawned") == 0 and #leaked(w) == 0, "아무것도 만들어지지 않았다")
						noErrors(w)
					end
				)
			end

			for _, action in { "전환", "이탈" } do
				t.test(
					"스트리밍 대기 중 "
						.. action
						.. "하면 캐릭터 공급자도 LoadCharacterAsync 도 부르지 않는다",
					function()
						local w = buildWorld({ streamDelay = 1.0 })
						w.start()
						local providerCalls = 0
						w.service.registerCharacterProvider("Military", function(owner)
							providerCalls += 1
							return w.makeCharacter(owner)
						end)
						local player = w.join("A")
						w.select(player, "Military")
						w.advance(0.3)
						check(
							w.service.getPhase(player) == "Spawning" and w.streamCalls == 1,
							"스트리밍 대기 중(시험 전제)"
						)
						if action == "전환" then
							w.select(player, "Civilian")
						else
							w.leave(player, false)
						end
						w.advance(1.0)
						check(
							providerCalls == 0 and w.loadCalls == 0,
							"낡은 스폰은 공급자도 LoadCharacterAsync 도 부르지 않는다",
							providerCalls
						)
						check(w.count("Spawned") == 0 and #leaked(w) == 0, "아무것도 만들어지지 않았다")
						noErrors(w)
					end
				)
			end

			t.test(
				"CharacterSpawned 핸들러 안에서 이탈하고 캐릭터가 이미 죽어 있어도 나간 플레이어에게 CharacterDied 는 나가지 않는다",
				function()
					local w = buildWorld({ deadOnArrival = true })
					w.start()
					local player = w.join("A")
					w.service.CharacterSpawned:Connect(function(who)
						w.leave(who, false) -- 확정 직후(사망 확인 직전)에 이탈한다
					end)
					w.select(player, "Military")
					w.advance(2)
					check(w.count("Spawned") == 1, "Spawned 는 나갔다(시험 전제)", w.count("Spawned"))
					check(
						w.count("Died") == 0,
						"나간 플레이어에게 CharacterDied 가 나갔다",
						w.count("Died")
					)
					check(w.service.getPhase(player) == "Unselected", "record 삭제")
					noErrors(w)
				end
			)

			-- Roblox 문서(Events → Deferred events)는 Disconnect() 가 대기 중인 핸들러 호출을 버린다고 하므로(Destroy() 로 끊긴 연결은
			-- 대기 중인 호출을 그대로 실행한다. 가짜 엔진의 기본 동작이 이와 같다) 이 경우는 실제로는 일어나지 않을 것이다.
			-- onCharacterAdded 의 records 검사는 문서가 어긋날 때를 대비한 심층 방어라서, 그 가정(keepQueuedAfterDisconnect)으로 고정해 둔다.
			t.test(
				"심층 방어: 엔진이 Disconnect 뒤에도 대기 중이던 CharacterAdded 를 전달해도 나간 플레이어의 낡은 사건은 무시한다",
				function()
					local w = buildWorld({ deferredEvents = true, keepQueuedAfterDisconnect = true })
					w.start()
					local player = w.join("A")
					local stray = w.makeCharacter(player)
					w.runCo(coroutine.create(function()
						player.Character = stray -- CharacterAdded 가 Deferred 대기열에 들어간다
						w.leave(player, false) -- 같은 스레드에서 이탈해서 연결이 끊긴다
					end))
					check(
						w.logCount("Warn", "허가되지 않은") == 0,
						"나간 플레이어의 낡은 사건으로 경고·제거를 하지 않는다"
					)
					check(w.service.getPhase(player) == "Unselected", "record 삭제")
					noErrors(w)
				end
			)
		end
	)

	t.describe("SpawnService 시뮬레이션: 복제 계약(Attribute 기록 순서, 폴링 간격)", function()
		t.test(
			"SpawnPhase 가 바뀌는 순간 SpawnAt 은 이미 새 값이다(SpawnAt → SpawnPhase 순서로 쓴다, 접속 직후 초기화 포함)",
			function()
				local w = buildWorld({ loadErrors = { [2] = "재시도 경로도 지난다" } })
				local phaseWrites, mismatches = {}, {}
				table.insert(w.attrHooks, function(instance, name, value)
					if name ~= w.names.Attr.SpawnPhase then
						return
					end
					table.insert(phaseWrites, value)
					-- 서비스 상태는 속성을 쓰기 전에 이미 새 값이다(대기 중이면 스폰 가능 시각, 아니면 0)
					local expected = w.service.getSpawnAt(instance)
					local actual = instance:GetAttribute(w.names.Attr.SpawnAt)
					if actual ~= expected then
						table.insert(
							mismatches,
							string.format(
								"SpawnPhase=%s 를 쓰는 순간 SpawnAt 속성은 %s, 새 상태의 SpawnAt 은 %s",
								tostring(value),
								tostring(actual),
								tostring(expected)
							)
						)
					end
				end)
				w.start()
				local cfg = w.config
				local rebirth = cfg.Faction.SpawnRetryDelay + cfg.Spawn.PollInterval + w.streamDelay + w.loadDelay + 1
				local player = w.join("A") -- Unselected 초기화
				w.select(player, "Military") -- Joining → Spawning → Alive
				settle(w)
				w.kill(player.Character) -- Dead
				waitRespawn(w) -- Spawning → (생성 실패) Dead → Spawning
				w.advance(rebirth) -- → Alive
				w.select(player, "Civilian") -- Switching
				w.advance(cfg.Faction.SwitchDelay + rebirth) -- Spawning → Alive
				w.kill(player.Character)
				w.select(player, "Military") -- 사망 중 전환(Dead → Switching)
				w.advance(cfg.Faction.RespawnCooldown + rebirth) -- Spawning → Alive
				check(
					w.service.getPhase(player) == "Alive",
					"생명주기를 끝까지 지났다(시험 전제)",
					w.service.getPhase(player)
				)
				check(#mismatches == 0, "SpawnPhase 가 SpawnAt 보다 먼저 복제됐다", mismatches[1])
				local seen = {}
				for _, phase in phaseWrites do
					seen[phase] = true
				end
				for _, phase in { "Unselected", "Joining", "Spawning", "Alive", "Dead", "Switching" } do
					check(seen[phase] == true, phase .. " 단계를 거치지 않았다(시험이 비어 있다)")
				end
				noErrors(w)
			end
		)

		t.test(
			"대기자 확인(폴링)은 PollInterval 마다만 한다: Heartbeat 를 잘게 쪼개도 records 를 도는 횟수가 제한된다",
			function()
				local w = buildWorld()
				w.start()
				local players = { w.join("A"), w.join("B"), w.join("C") }
				local checks = 0
				local isReady = w.spawnFlow.isReady
				w.spawnFlow.isReady = function(...)
					checks += 1 -- onHeartbeat 가 records 를 돌 때 플레이어마다 한 번씩 부른다
					return isReady(...)
				end
				local interval = w.config.Spawn.PollInterval
				local duration, step = 10, interval / 25
				w.advance(duration, step) -- Heartbeat 를 PollInterval 보다 25배 잘게 1000번 쏜다
				local polls = checks / #players
				check(polls <= math.ceil(duration / interval) + 1, "PollInterval 보다 자주 돈다", polls)
				check(
					polls >= math.floor(duration / (interval + step)) - 1,
					"PollInterval 보다 드물게 돈다",
					polls
				)
				noErrors(w)
			end
		)
	end)

	t.describe("SpawnService 시뮬레이션: 여러 플레이어와 연속 전환", function()
		t.test(
			"연속으로 진영을 바꾸면 마지막 진영 기준으로 한 번만 스폰한다(전환마다 SwitchDelay 가 다시 시작)",
			function()
				local w = buildWorld()
				w.start()
				local cfg = w.config
				local player = w.join("A")
				w.select(player, "Military")
				w.advance(1)
				w.select(player, "Civilian")
				w.advance(5)
				local secondSwitchAt = w.sched.now
				w.select(player, "Monster")
				check(
					near(player:GetAttribute("SpawnAt"), secondSwitchAt + cfg.Faction.SwitchDelay),
					"두 번째 전환이 대기를 다시 시작"
				)
				w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(player) == "Alive" and player.Character:GetAttribute("Faction") == "Monster",
					"마지막 진영으로 스폰"
				)
				check(
					w.count("Spawned") == 2 and w.loadCalls == 2,
					"스폰은 처음 한 번 + 마지막 한 번",
					w.loadCalls
				)
				noErrors(w)
			end
		)

		t.test(
			"여러 플레이어가 동시에 스폰·사망·이탈해도 서로의 상태를 건드리지 않는다",
			function()
				local w = buildWorld()
				w.start()
				local cfg = w.config
				local a, b, c = w.join("A"), w.join("B"), w.join("C")
				w.select(a, "Military")
				w.select(b, "Civilian")
				w.select(c, "Monster")
				w.advance(1)
				for _, player in { a, b, c } do
					check(w.service.getPhase(player) == "Alive", player.Name .. " Alive")
				end
				w.kill(a.Character)
				w.leave(b, false)
				check(
					w.service.getPhase(a) == "Dead" and w.service.getPhase(c) == "Alive",
					"A 만 Dead, C 는 그대로"
				)
				check(w.service.getPhase(b) == "Unselected", "B 는 이탈")
				w.advance(cfg.Faction.RespawnCooldown + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(a) == "Alive" and w.count("Died") == 1 and w.count("Spawned") == 4,
					"A 만 부활",
					w.count("Spawned")
				)
				noErrors(w)
			end
		)

		t.test(
			"임시 패드를 못 만든 진영은 스폰 위치를 정하지 못해 재시도하고, 공급자가 등록되면 패드 없이 스폰한다",
			function()
				local w = buildWorld({
					config = function(cfg)
						cfg.Spawn = table.clone(cfg.Spawn)
						cfg.Spawn.Pads = { Military = { 0, 10, 0 }, Civilian = { 100, 10, 0 } } -- Monster 패드 없음
					end,
				})
				w.start()
				local cfg = w.config
				check(
					w.logCount("Error", "임시 스폰 패드 생성 실패") == 1,
					"패드 생성 실패 오류 로그"
				)
				local player = w.join("Mon")
				w.select(player, "Monster")
				w.advance(0.5)
				check(
					w.service.getPhase(player) == "Dead",
					"스폰 위치를 정하지 못해 재시도 대기",
					w.service.getPhase(player)
				)
				check(w.logCount("Warn", "스폰 위치를 정하지 못했다") >= 1, "경고 로그")
				w.service.registerSpawnProvider("Monster", function()
					return w.cframe.new(9, 9, 9)
				end)
				w.advance(cfg.Faction.SpawnRetryDelay + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(player) == "Alive" and pos(player.Character).X == 9,
					"공급자 위치로 스폰"
				)
				noErrors(w)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 통합: 진짜 FactionService + 진짜 SpawnService(opts.realFaction)
	-- 위의 시나리오는 FactionService 를 가짜로 두고 SpawnService 만 본다. 여기서는 두 서비스를 부트스트랩과 같은 순서로
	-- 함께 돌려서, 진영 선택 리모트 → 확정(Attribute·집계·FactionChanged) → 스폰 → 사망·부활·전환·이탈이
	-- 서로의 시그널 인자·Attribute 이름·Init 순서로 실제로 맞물리는지 본다(docs/stages/stage-1.md §3.7, §3.9, §7).
	----------------------------------------------------------------------
	t.describe("1단계 통합: 진짜 FactionService 와 SpawnService", function()
		-- 최대 4명·괴수 상한 1 이면 상한은 괴수 1 / 군대 1 / 민간인 1 이다(D-010: floor((4 - 1) / 2) = 1). 자리 이동을 보기 쉽다.
		local function smallWorld()
			return buildWorld({
				realFaction = true,
				config = function(cfg)
					cfg.Game.MaxPlayers = 4
					cfg.Faction.MonsterCap = 1
				end,
			})
		end

		t.test(
			"Faction.Select 한 번으로 진영이 확정되고 곧바로 패드에서 스폰한다(Initial, 인자·Attribute·집계가 맞는다)",
			function()
				local w = buildWorld({ realFaction = true })
				w.start()
				local factionService = w.factionService
				local changes = {}
				factionService.FactionChanged:Connect(function(...)
					table.insert(changes, table.pack(...))
				end)
				local player = w.join("A")
				local ok, code = w.select(player, "Military")
				check(ok == true and code == "Ok", "응답은 (true, Ok)", tostring(code))
				check(player:GetAttribute("Faction") == "Military", "Player 의 Faction Attribute")
				check(factionService.getFaction(player) == "Military", "getFaction")
				check(factionService.getCounts().Military == 1, "집계")
				check(factionService.getSnapshot().Seq == 1, "집계 Seq")
				check(#changes == 1, "FactionChanged 1회", #changes)
				check(
					changes[1][1] == player
						and changes[1][2] == "Military"
						and changes[1][3] == nil
						and changes[1][4] == "Initial",
					"FactionChanged(player, 새 진영, 옛 진영 nil, Initial)"
				)
				check(
					w.service.getPhase(player) == "Spawning",
					"선택 직후 곧바로 스폰 시작(FirstSpawnDelay 0)",
					w.service.getPhase(player)
				)
				settle(w)
				check(w.service.getPhase(player) == "Alive", "Alive", w.service.getPhase(player))
				check(player.Character:GetAttribute("Faction") == "Military", "캐릭터 Faction Attribute")
				check(withinPad(w, player.Character, "Military"), "군대 패드 위")
				check(w.count("Spawned") == 1 and w.loadCalls == 1, "스폰은 한 번")
				noErrors(w)
			end
		)

		t.test(
			"진영 요청의 거절(Same·Invalid)은 상태를 바꾸지 않고 스폰도 일으키지 않는다",
			function()
				local w = buildWorld({ realFaction = true })
				w.start()
				local factionService = w.factionService
				local player = w.join("A")
				w.select(player, "Military")
				settle(w)
				local seq = factionService.getSnapshot().Seq
				local character = player.Character
				local ok, code = w.select(player, "Military")
				check(ok == false and code == "Same", "같은 진영은 Same", tostring(code))
				for _, bad in { 5, "monster", "", string.rep("M", 50), {} } do
					local badOk, badCode = w.select(player, bad)
					check(badOk == false and badCode == "Invalid", "잘못된 값은 Invalid", tostring(badCode))
				end
				check(factionService.getSnapshot().Seq == seq, "Seq 는 그대로")
				check(
					w.service.getPhase(player) == "Alive" and player.Character == character,
					"스폰 상태·캐릭터는 그대로"
				)
				check(w.loadCalls == 1 and w.count("Spawned") == 1, "스폰은 더 일어나지 않는다")
				noErrors(w)
			end
		)

		t.test(
			"상한이 차면 다음 요청은 Full 이고 스폰도 일어나지 않으며, 한 명이 이탈하면 그 자리로 들어갈 수 있다",
			function()
				local w = smallWorld()
				w.start()
				local factionService = w.factionService
				local a, b = w.join("A"), w.join("B")
				local okA = w.select(a, "Military")
				check(okA == true, "첫 번째는 성공")
				local okB, codeB = w.select(b, "Military")
				check(okB == false and codeB == "Full", "자리가 없으면 Full", tostring(codeB))
				check(
					w.service.getPhase(b) == "Unselected" and b:GetAttribute("Faction") == nil,
					"거절된 사람은 진영도 스폰 상태도 없다"
				)
				settle(w)
				check(w.loadCalls == 1, "스폰은 성공한 한 명뿐", w.loadCalls)
				w.leave(a)
				check(
					factionService.getCounts().Military == 0,
					"이탈하면 자리가 반납된다",
					factionService.getCounts().Military
				)
				local okAgain, codeAgain = w.select(b, "Military")
				check(okAgain == true and codeAgain == "Ok", "반납된 자리로 들어간다", tostring(codeAgain))
				settle(w)
				check(w.service.getPhase(b) == "Alive", "B 스폰")
				noErrors(w)
			end
		)

		t.test(
			"전환: 자리는 즉시 옮겨지고 현재 캐릭터는 즉시 제거되며 SwitchDelay 뒤 새 진영 패드에서 스폰한다(Switch)",
			function()
				local w = smallWorld()
				w.start()
				local cfg = w.config
				local factionService = w.factionService
				local seen = {}
				factionService.FactionChanged:Connect(function(player, newFaction, oldFaction, reason)
					-- 발화 시점에는 자리·집계·Attribute 가 이미 갱신되어 있어야 한다(10단계가 이 시점에 읽는다)
					table.insert(seen, {
						reason = reason,
						newFaction = newFaction,
						oldFaction = oldFaction,
						current = factionService.getFaction(player),
						attribute = player:GetAttribute("Faction"),
						civilians = factionService.getCounts().Civilian,
					})
				end)
				local a = w.join("A")
				w.select(a, "Military")
				settle(w)
				local first = a.Character
				local switchedAt = w.sched.now
				local ok, code = w.select(a, "Civilian")
				check(ok == true and code == "Ok", "전환 응답", tostring(code))
				check(
					seen[2] ~= nil
						and seen[2].reason == "Switch"
						and seen[2].newFaction == "Civilian"
						and seen[2].oldFaction == "Military"
						and seen[2].current == "Civilian"
						and seen[2].attribute == "Civilian"
						and seen[2].civilians == 1,
					"FactionChanged(Switch) 는 확정이 끝난 뒤에 발화한다"
				)
				local counts = factionService.getCounts()
				check(counts.Military == 0 and counts.Civilian == 1, "자리는 즉시 옮겨진다(D-011)")
				check(w.destroyed(first) and a.Character == nil, "현재 캐릭터 즉시 제거(D-013)")
				check(w.service.getPhase(a) == "Switching", "Switching", w.service.getPhase(a))
				check(
					near(a:GetAttribute("SpawnAt"), switchedAt + cfg.Faction.SwitchDelay),
					"SpawnAt = 지금 + SwitchDelay"
				)
				check(w.count("Died") == 0, "전환은 사망이 아니다")
				-- 전환 대기 중에도 새 자리를 점유한다: 다른 사람이 그 자리를 가로채지 못한다
				local b = w.join("B")
				local okB, codeB = w.select(b, "Civilian")
				check(okB == false and codeB == "Full", "대기 중인 사람의 자리", tostring(codeB))
				-- 옛 자리(군대)는 곧바로 비어서 다른 사람이 쓸 수 있다
				check(w.select(b, "Military") == true, "비워진 옛 자리")
				w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(a) == "Alive" and a.Character:GetAttribute("Faction") == "Civilian",
					"새 진영으로 스폰"
				)
				check(withinPad(w, a.Character, "Civilian"), "민간인 패드 위")
				noErrors(w)
			end
		)

		-- 사양: "사망 페널티 없음. 괴수와 인간 모두 부활 쿨타임 15초." 세 진영 모두 같은 쿨타임·같은 흐름이다.
		for _, faction in { "Monster", "Military", "Civilian" } do
			t.test(
				"사망해도 진영·자리는 그대로(페널티 없음)이고 RespawnCooldown 뒤 같은 진영으로 부활한다("
					.. faction
					.. ")",
				function()
					local w = buildWorld({ realFaction = true })
					w.start()
					local cfg = w.config
					local factionService = w.factionService
					local player = w.join("A")
					w.select(player, faction)
					settle(w)
					local seq = factionService.getSnapshot().Seq
					local diedAt = w.sched.now
					w.kill(player.Character)
					check(w.service.getPhase(player) == "Dead", "Dead")
					check(
						near(player:GetAttribute("SpawnAt"), diedAt + cfg.Faction.RespawnCooldown),
						"SpawnAt = 사망 시각 + RespawnCooldown(진영과 무관)"
					)
					check(
						factionService.getFaction(player) == faction
							and player:GetAttribute("Faction") == faction
							and factionService.getCounts()[faction] == 1
							and factionService.getSnapshot().Seq == seq,
						"진영·자리·집계는 그대로"
					)
					w.advance(cfg.Faction.RespawnCooldown - 1)
					check(w.service.getPhase(player) == "Dead", "쿨타임 전에는 부활하지 않는다")
					waitRespawn(w)
					check(
						w.service.getPhase(player) == "Alive"
							and player.Character:GetAttribute("Faction") == faction
							and withinPad(w, player.Character, faction),
						"같은 진영 패드에서 부활"
					)
					check(w.count("Died") == 1 and w.count("Spawned") == 2, "사망 1회, 스폰 2회")
					noErrors(w)
				end
			)
		end

		t.test(
			"사망 중에 진영을 바꿔도 남은 부활 시간보다 일찍 스폰하지 못한다(D-012)",
			function()
				local w = buildWorld({ realFaction = true })
				w.start()
				local cfg = w.config
				local player = w.join("A")
				w.select(player, "Military")
				settle(w)
				w.kill(player.Character)
				local deadline = player:GetAttribute("SpawnAt")
				w.advance(1)
				w.select(player, "Civilian")
				check(w.service.getPhase(player) == "Switching", "Switching")
				check(
					near(player:GetAttribute("SpawnAt"), math.max(deadline, w.sched.now + cfg.Faction.SwitchDelay)),
					"둘 중 늦은 시각",
					player:GetAttribute("SpawnAt")
				)
				w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(player) == "Alive" and withinPad(w, player.Character, "Civilian"),
					"새 진영으로 스폰"
				)
				noErrors(w)
			end
		)

		t.test(
			"사망 중에 진영을 두 번 바꿔도(전환 → 대기 중 재전환) 남은 부활 시각이 유지되고 자리·집계는 마지막 선택을 따른다(D-012)",
			function()
				local w = buildWorld({
					realFaction = true,
					config = function(cfg)
						cfg.Faction = table.clone(cfg.Faction)
						cfg.Faction.SwitchDelay = 6 -- 사망 쿨타임(15)보다 짧게
					end,
				})
				w.start()
				local cfg = w.config
				local factionService = w.factionService
				local player = w.join("A")
				w.select(player, "Military")
				settle(w)
				w.kill(player.Character)
				local deadline = player:GetAttribute("SpawnAt")
				w.advance(2)
				check(w.select(player, "Civilian") == true, "첫 전환")
				w.advance(1)
				check(w.select(player, "Monster") == true, "대기 중 재전환")
				check(
					w.service.getPhase(player) == "Switching" and player.Character == nil,
					"Switching",
					w.service.getPhase(player)
				)
				check(
					near(player:GetAttribute("SpawnAt"), deadline),
					"SpawnAt Attribute(클라이언트 카운트다운이 읽는 값)도 남은 부활 시각 그대로",
					player:GetAttribute("SpawnAt")
				)
				local counts = factionService.getCounts()
				check(
					counts.Monster == 1 and counts.Military == 0 and counts.Civilian == 0,
					"자리는 마지막 선택(Monster)만 차지한다",
					counts.Monster
				)
				-- 하한이 버려졌다면 부활했을 시각(재전환 + SwitchDelay + 폴링 + 생성)을 넘겨도 쿨타임이 끝나기 전에는 스폰하지 않는다
				w.advance(cfg.Faction.SwitchDelay + cfg.Spawn.PollInterval + 2)
				check(w.sched.now < deadline - 1, "(시험 전제) 아직 쿨타임 안", w.sched.now)
				check(
					w.service.getPhase(player) == "Switching" and w.loadCalls == 1,
					"쿨타임이 끝나기 전에는 스폰하지 않는다",
					w.loadCalls
				)
				w.advance(deadline - w.sched.now + cfg.Spawn.PollInterval + 2)
				check(
					w.service.getPhase(player) == "Alive" and withinPad(w, player.Character, "Monster"),
					"쿨타임 뒤 마지막으로 고른 진영 패드에서 스폰"
				)
				noErrors(w)
			end
		)

		t.test(
			"이탈하면 자리가 반납되고(Left, 방송 Seq 증가) 캐릭터가 제거되며 SpawnService 기록도 정리된다",
			function()
				local w = buildWorld({ realFaction = true })
				w.start()
				local factionService = w.factionService
				local reasons = {}
				factionService.FactionChanged:Connect(function(_player, newFaction, oldFaction, reason)
					table.insert(reasons, { newFaction = newFaction, oldFaction = oldFaction, reason = reason })
				end)
				local player = w.join("A")
				w.select(player, "Monster")
				settle(w)
				local character = player.Character
				local seq = factionService.getSnapshot().Seq
				w.leave(player)
				check(factionService.getCounts().Monster == 0, "자리 반납")
				check(factionService.getSnapshot().Seq == seq + 1, "Seq 증가")
				check(w.destroyed(character), "캐릭터 제거")
				check(w.service.getPhase(player) == "Unselected", "SpawnService 기록 정리")
				check(
					#reasons == 2
						and reasons[2].reason == "Left"
						and reasons[2].oldFaction == "Monster"
						and reasons[2].newFaction == nil,
					"FactionChanged(Left): 새 진영 nil, 옛 진영 Monster"
				)
				w.advance(w.config.Faction.RespawnCooldown + 5)
				check(w.loadCalls == 1, "나간 사람은 다시 스폰되지 않는다", w.loadCalls)
				noErrors(w)
			end
		)

		t.test(
			"집계 방송: 한 프레임의 변경은 한 번으로 합쳐 최신 Seq 로 보내고, 이후 변경은 CountsBroadcastInterval 뒤에 보낸다",
			function()
				local w = buildWorld({ realFaction = true })
				w.start()
				local interval = w.config.Faction.CountsBroadcastInterval
				local a, b, c = w.join("A"), w.join("B"), w.join("C")
				w.select(a, "Military")
				w.select(b, "Civilian")
				w.select(c, "Military")
				w.advance(0.1)
				check(#w.broadcasts == 1, "합쳐서 한 번", #w.broadcasts)
				local first = w.broadcasts[1]
				check(first.name == w.names.Remote.FactionCountsChanged, "리모트 이름", first.name)
				local snapshot = first.args[1]
				check(
					snapshot.Seq == 3
						and snapshot.Counts.Military == 2
						and snapshot.Counts.Civilian == 1
						and snapshot.Counts.Monster == 0
						and snapshot.Caps.Monster == 10
						and snapshot.Caps.Military == 45,
					"최신 집계와 상한",
					snapshot.Seq
				)
				-- 방송 직후의 변경은 간격이 지나야 나간다
				w.leave(b)
				w.advance(interval / 2)
				check(#w.broadcasts == 1, "간격 안에는 보내지 않는다", #w.broadcasts)
				w.advance(interval)
				check(#w.broadcasts == 2 and w.broadcasts[2].args[1].Seq == 4, "간격 뒤에 한 번", #w.broadcasts)
				w.advance(5)
				check(#w.broadcasts == 2, "변경이 없으면 보내지 않는다", #w.broadcasts)
				noErrors(w)
			end
		)

		t.test(
			"여러 명이 진영을 오가도 모든 진영이 상한을 넘지 않고, 집계는 실제 소속과 항상 같다",
			function()
				local w = smallWorld()
				w.start()
				local factionService = w.factionService
				local players = {}
				for index = 1, 6 do
					players[index] = w.join("P" .. index)
				end
				local order = { "Monster", "Military", "Civilian" }
				for round = 1, 12 do
					for index, player in players do
						w.select(player, order[(index + round) % 3 + 1])
					end
					w.advance(0.2)
					local counts = factionService.getCounts()
					local caps = factionService.getCaps()
					local actual = { Monster = 0, Military = 0, Civilian = 0 }
					for _, player in players do
						local faction = factionService.getFaction(player)
						if faction ~= nil then
							actual[faction] += 1
						end
					end
					for faction, cap in caps do
						check(counts[faction] <= cap, faction .. " 상한 초과", counts[faction])
						check(counts[faction] == actual[faction], faction .. " 집계가 실제 소속과 다르다")
					end
				end
				w.advance(w.config.Faction.SwitchDelay + w.config.Spawn.PollInterval + 2)
				for _, player in players do
					local faction = factionService.getFaction(player)
					if faction ~= nil then
						check(
							w.service.getPhase(player) == "Alive",
							player.Name .. " 최종 스폰",
							w.service.getPhase(player)
						)
						check(player.Character:GetAttribute("Faction") == faction, player.Name .. " 캐릭터 진영")
					end
				end
				noErrors(w)
			end
		)
	end)
end
