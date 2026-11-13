--!nonstrict
-- 진영 선택 클라이언트(Controllers/FactionSelectController + Ui/FactionSelectView) 시뮬레이션 스펙.
-- 이 두 파일은 Roblox GUI 를 직접 만지는 연결부라서 Lune 에서 그대로는 돌릴 수 없다. 그래서 Roblox 의 필요한 일부(Instance 와 GUI 속성·이벤트,
-- Enum, UDim2/Color3/Vector2, UserInputService, RunService.Heartbeat, task, Players.LocalPlayer, Net)를 가짜로 만들고
-- 진짜 컨트롤러·View·순수 모듈(FactionUiState 등)을 같은 가짜 환경에서 실행한다. 시간은 가짜 시계(world.step)로 흘리므로 결정적이다.
--
-- 확인하는 것: 화면 구성과 초기 상태, 서버 값(Attribute·집계)이 화면에 반영되는 흐름, 버튼 요청과 응답 코드 처리,
--             카운트다운 갱신과 Heartbeat 연결 정리, PC/모바일 배율, 화면 크기에 맞춘 패널, 정리(teardown).
-- 확인하지 못하는 것: 실제 렌더링(글자 모양·겹침·색), 실제 터치 입력, 실제 복제 타이밍 → PROGRESS.md 의 "사용자 직접 확인 목록".
-- 계약: docs/stages/stage-1.md §3.10
return function(t)
	local luau = require("@lune/luau")
	local expect = t.expect
	local TableUtil = t.load("shared/Util/TableUtil")

	local CONTROLLER_PATH = "src/client/Controllers/FactionSelectController.luau"
	local VIEW_PATH = "src/client/Ui/FactionSelectView.luau"
	local SERVER_TIME_BASE = 5000 -- workspace:GetServerTimeNow() 의 기준점(가짜 시계 0 일 때의 값)
	local PENDING = {} -- 서버 응답을 기다리는 중임을 나타내는 yield 표식(시험이 world.respond 로 깨운다)

	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local SELECT = Names.Remote.FactionSelect
	local GET_STATE = Names.Remote.FactionGetState
	local COUNTS_CHANGED = Names.Remote.FactionCountsChanged

	-- 서버 인원 집계 기본값: 괴수 가득(10/10), 군대 2/45, 민간인 0/45
	local function defaultSnapshot(seq)
		return {
			Seq = seq or 1,
			Counts = { Monster = 10, Military = 2, Civilian = 0 },
			Caps = { Monster = 10, Military = 45, Civilian = 45 },
		}
	end

	----------------------------------------------------------------------
	-- 가짜 Roblox 세계
	----------------------------------------------------------------------
	local function loadChunk(path, env)
		local chunk = luau.load(t.readFile(path), { debugName = "@" .. path, environment = env })
		return chunk()
	end

	local function buildWorld(opts)
		opts = opts or {}
		local world = {
			now = 0, -- 가짜 시계(초)
			errors = {}, -- 가짜 스레드에서 난 처리되지 않은 오류
			warns = {}, -- 전역 warn 호출
			logs = {}, -- Util/Log 출력 { level, message }
			requests = {}, -- Net.invokeServer 호출 기록 { name, args }
			pending = {}, -- 서버 응답을 기다리며 멈춘 스레드
			deferCalls = 0, -- task.defer 호출 횟수(같은 프레임의 갱신이 합쳐지는지 본다)
			server = {}, -- 서버 흉내: 리모트 이름 → 함수(인자 → 반환값들)
			clientEvents = {}, -- 서버→클라이언트 이벤트: 리모트 이름 → 가짜 시그널
			screen = opts.screen or { 1280, 720 }, -- ScreenGui.AbsoluteSize 기본값
		}
		local sleepers = {} -- { co, wake, args }
		local deferred = {} -- task.defer 로 예약된 함수(프레임 끝에 실행)

		----- 스케줄러(코루틴 + 가짜 시계) -----
		local function runCo(co, ...)
			local ok, result = coroutine.resume(co, ...)
			if not ok then
				table.insert(world.errors, debug.traceback(co, tostring(result)))
			elseif coroutine.status(co) == "suspended" then
				if result == PENDING then
					table.insert(world.pending, co)
				else
					-- task.wait(초) 가 yield 한 값 = 대기 시간. 깨울 때 넘길 인자는 없다.
					table.insert(sleepers, { co = co, wake = world.now + (tonumber(result) or 0), args = { n = 0 } })
				end
			end
		end

		local fakeTask = {
			spawn = function(fn, ...)
				local co = coroutine.create(fn)
				runCo(co, ...)
				return co
			end,
			defer = function(fn, ...)
				world.deferCalls += 1
				table.insert(deferred, { fn = fn, args = table.pack(...) })
			end,
			delay = function(seconds, fn, ...)
				table.insert(
					sleepers,
					{ co = coroutine.create(fn), wake = world.now + seconds, args = table.pack(...) }
				)
			end,
			wait = function(seconds)
				coroutine.yield(seconds or 0)
				return seconds or 0
			end,
		}

		-- 예약된 task.defer 함수를 모두 실행한다(같은 프레임에 모아 둔 갱신)
		function world.flush()
			while #deferred > 0 do
				local item = table.remove(deferred, 1)
				runCo(coroutine.create(item.fn), table.unpack(item.args, 1, item.args.n))
			end
		end

		----- 시그널(RBXScriptSignal 흉내: 핸들러는 새 스레드에서 즉시 실행) -----
		local connMeta = { __rbxtype = "RBXScriptConnection" }
		connMeta.__index = connMeta
		local sigMeta = {}
		sigMeta.__index = sigMeta

		local function newSignal()
			return setmetatable({ handlers = {} }, sigMeta)
		end

		function sigMeta.Connect(self, fn)
			local connection = setmetatable({ Connected = true, fn = fn, owner = self }, connMeta)
			table.insert(self.handlers, connection)
			return connection
		end

		function connMeta.Disconnect(self)
			self.Connected = false
			local index = table.find(self.owner.handlers, self)
			if index ~= nil then
				table.remove(self.owner.handlers, index)
			end
		end

		function sigMeta.Fire(self, ...)
			local args = table.pack(...)
			for _, connection in table.clone(self.handlers) do
				if connection.Connected then
					runCo(coroutine.create(connection.fn), table.unpack(args, 1, args.n))
				end
			end
		end

		function sigMeta.DisconnectAll(self)
			for _, connection in table.clone(self.handlers) do
				connection.Connected = false
			end
			self.handlers = {}
		end

		function sigMeta.Count(self)
			return #self.handlers
		end

		world.heartbeat = newSignal()

		-- 가짜 시계를 total 초 흘린다. 틱마다 잠든 스레드를 깨우고 지연 호출을 처리하고 Heartbeat 를 쏜다.
		function world.step(total, tick)
			tick = tick or 0.1
			local elapsed = 0
			while elapsed < total - 1e-9 do
				local dt = math.min(tick, total - elapsed)
				world.now += dt
				elapsed += dt
				local due, keep = {}, {}
				for _, sleeper in sleepers do
					if sleeper.wake <= world.now + 1e-9 then
						table.insert(due, sleeper)
					else
						table.insert(keep, sleeper)
					end
				end
				sleepers = keep
				table.sort(due, function(a, b)
					return a.wake < b.wake
				end)
				for _, sleeper in due do
					runCo(sleeper.co, table.unpack(sleeper.args, 1, sleeper.args.n))
				end
				world.flush()
				world.heartbeat:Fire(dt)
				world.flush()
			end
		end

		function world.serverTime()
			return SERVER_TIME_BASE + world.now
		end

		----- 자료형(비교는 값으로) -----
		local dataMeta = {
			__eq = function(a, b)
				for key, value in a do
					if b[key] ~= value then
						return false
					end
				end
				for key in b do
					if a[key] == nil then
						return false
					end
				end
				return true
			end,
		}

		local function data(fields)
			return setmetatable(fields, dataMeta)
		end

		local fakeVector2 = {
			new = function(x, y)
				return data({ X = x or 0, Y = y or 0 })
			end,
		}
		world.Vector2 = fakeVector2
		local fakeUDim = {
			new = function(scale, offset)
				return data({ Scale = scale or 0, Offset = offset or 0 })
			end,
		}
		local fakeUDim2 = {
			new = function(xScale, xOffset, yScale, yOffset)
				return data({ XScale = xScale, XOffset = xOffset, YScale = yScale, YOffset = yOffset })
			end,
			fromOffset = function(x, y)
				return data({ XScale = 0, XOffset = x, YScale = 0, YOffset = y })
			end,
			fromScale = function(x, y)
				return data({ XScale = x, XOffset = 0, YScale = y, YOffset = 0 })
			end,
		}
		local fakeColor3 = {
			fromRGB = function(r, g, b)
				return data({ R = r, G = g, B = b })
			end,
			new = function(r, g, b)
				return data({ R = r, G = g, B = b })
			end,
		}

		-- Enum.Font.GothamBold 처럼 어떤 이름이든 "Font.GothamBold" 문자열로 돌려준다(값의 종류만 구별하면 된다)
		local fakeEnum = setmetatable({}, {
			__index = function(_, enumName)
				return setmetatable({}, {
					__index = function(_, itemName)
						return enumName .. "." .. itemName
					end,
				})
			end,
		})

		local function fakeTypeof(value)
			if type(value) == "table" then
				local meta = getmetatable(value)
				if meta ~= nil and meta.__rbxtype ~= nil then
					return meta.__rbxtype
				end
			end
			return type(value)
		end

		----- Instance (이름·부모·자식·속성·이벤트·Attribute) -----
		local instanceData = setmetatable({}, { __mode = "k" })
		local instanceMethods = {}
		local instanceMeta = { __rbxtype = "Instance" }
		-- 이벤트처럼 읽히는 이름(처음 읽을 때 가짜 시그널을 만든다)
		local EVENT_NAMES = { Activated = true, Destroying = true, AncestryChanged = true }
		-- 클래스별 읽기 전용 기본값(엔진이 계산해 주는 값을 시험이 정한다)
		local classDefaults = {
			ScreenGui = function()
				return { AbsoluteSize = fakeVector2.new(world.screen[1], world.screen[2]) }
			end,
			UIListLayout = function()
				return { AbsoluteContentSize = fakeVector2.new(0, 0) }
			end,
		}

		local function setParent(instance, newParent)
			local info = instanceData[instance]
			if info.parent == newParent then
				return
			end
			if info.parent ~= nil then
				local siblings = instanceData[info.parent].children
				table.remove(siblings, table.find(siblings, instance))
			end
			info.parent = newParent
			if newParent ~= nil then
				table.insert(instanceData[newParent].children, instance)
			end
		end

		local function newInstance(className)
			local instance = {}
			local info = {
				ClassName = className,
				parent = nil,
				children = {},
				props = { Name = className },
				signals = {}, -- 이벤트 이름 → 시그널
				propSignals = {}, -- 속성 이름 → 시그널
				attrs = {},
				attrSignals = {},
				destroyed = false,
			}
			local defaults = classDefaults[className]
			if defaults ~= nil then
				for key, value in defaults() do
					info.props[key] = value
				end
			end
			instanceData[instance] = info
			return setmetatable(instance, instanceMeta)
		end
		world.newInstance = newInstance

		local function lazySignal(map, key)
			local signal = map[key]
			if signal == nil then
				signal = newSignal()
				map[key] = signal
			end
			return signal
		end

		function instanceMeta.__index(self, key)
			local info = instanceData[self]
			if key == "ClassName" then
				return info.ClassName
			elseif key == "Parent" then
				return info.parent
			elseif EVENT_NAMES[key] then
				return lazySignal(info.signals, key)
			end
			local method = instanceMethods[key]
			if method ~= nil then
				return method
			end
			local value = info.props[key]
			if value ~= nil then
				return value
			end
			-- 실제 엔진처럼 속성이 아니면 같은 이름의 자식을 돌려준다(button.Count)
			return instanceMethods.FindFirstChild(self, key)
		end

		function instanceMeta.__newindex(self, key, value)
			local info = instanceData[self]
			if key == "Parent" then
				setParent(self, value)
				return
			end
			local old = info.props[key]
			info.props[key] = value
			if old ~= value and info.propSignals[key] ~= nil then
				info.propSignals[key]:Fire()
			end
		end

		function instanceMethods.Destroy(self)
			local info = instanceData[self]
			if info.destroyed then
				return
			end
			info.destroyed = true
			if info.signals.Destroying ~= nil then
				info.signals.Destroying:Fire()
			end
			setParent(self, nil)
			for _, child in table.clone(info.children) do
				child:Destroy()
			end
			for _, signal in info.signals do
				signal:DisconnectAll()
			end
			for _, signal in info.propSignals do
				signal:DisconnectAll()
			end
		end

		function instanceMethods.FindFirstChild(self, name)
			for _, child in instanceData[self].children do
				if child.Name == name then
					return child
				end
			end
			return nil
		end

		function instanceMethods.FindFirstChildOfClass(self, className)
			for _, child in instanceData[self].children do
				if child.ClassName == className then
					return child
				end
			end
			return nil
		end

		-- 실제 엔진처럼 시간이 지나도 없으면 nil(timeout 이 있을 때). 시험에서는 가짜 시계로 기다린다.
		function instanceMethods.WaitForChild(self, name, timeout)
			local waited = 0
			while true do
				local found = instanceMethods.FindFirstChild(self, name)
				if found ~= nil then
					return found
				end
				if timeout == nil then
					error("무한히 기다릴 WaitForChild: " .. name, 2)
				end
				if waited >= timeout - 1e-9 then
					return nil
				end
				coroutine.yield(0.1)
				waited += 0.1
			end
		end

		function instanceMethods.GetChildren(self)
			return table.clone(instanceData[self].children)
		end

		function instanceMethods.GetDescendants(self)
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

		function instanceMethods.IsA(self, className)
			return instanceData[self].ClassName == className or className == "Instance"
		end

		function instanceMethods.GetPropertyChangedSignal(self, property)
			return lazySignal(instanceData[self].propSignals, property)
		end

		function instanceMethods.SetAttribute(self, name, value)
			local info = instanceData[self]
			local old = info.attrs[name]
			info.attrs[name] = value
			if old ~= value and info.attrSignals[name] ~= nil then
				info.attrSignals[name]:Fire()
			end
		end

		function instanceMethods.GetAttribute(self, name)
			return instanceData[self].attrs[name]
		end

		function instanceMethods.GetAttributeChangedSignal(self, name)
			return lazySignal(instanceData[self].attrSignals, name)
		end

		local fakeInstance = {
			new = function(className, parent)
				if parent ~= nil then
					error("Instance.new 의 두 번째 인자는 금지다(프로젝트 규칙)", 2)
				end
				return newInstance(className)
			end,
		}

		function world.isDestroyed(instance)
			return instanceData[instance].destroyed
		end

		----- 서비스 -----
		world.player = newInstance("Player")
		world.player.Name = "Me"
		world.playerGui = newInstance("PlayerGui")
		if not opts.noPlayerGui then
			world.playerGui.Parent = world.player
		end

		world.uis = { TouchEnabled = opts.touchOnly == true, KeyboardEnabled = opts.touchOnly ~= true }
		local fakeWorkspace = {
			GetServerTimeNow = function()
				return world.serverTime()
			end,
		}

		-- script.Parent.Parent:WaitForChild("Ui") 같은 경로 표현을 따라가는 가짜 노드(경로 문자열이 곧 모듈 식별자)
		local function node(path)
			return setmetatable({ __path = path }, {
				__index = function(_, key)
					if key == "Parent" then
						local parentPath = string.match(path, "^(.*)/[^/]+$")
						if parentPath == nil then
							return nil
						end
						return node(parentPath)
					elseif key == "WaitForChild" or key == "FindFirstChild" then
						return function(_self, name)
							return node(path .. "/" .. name)
						end
					end
					return nil
				end,
			})
		end

		local services = {
			Players = { LocalPlayer = world.player },
			ReplicatedStorage = node("RS"),
			RunService = { Heartbeat = world.heartbeat },
			UserInputService = world.uis,
		}
		local fakeGame = {
			GetService = function(_self, name)
				local service = services[name]
				if service == nil then
					error("가짜 game:GetService 에 없는 서비스: " .. tostring(name), 2)
				end
				return service
			end,
		}

		----- Net 가짜: 서버 흉내는 world.server[리모트 이름] 에 함수를 넣어서 정한다 -----
		world.net = {
			invokeServer = function(name, ...)
				local args = table.pack(...)
				table.insert(world.requests, { name = name, args = args })
				local handler = world.server[name]
				if handler == nil then
					error("서버 핸들러가 없다: " .. tostring(name))
				end
				return handler(table.unpack(args, 1, args.n))
			end,
			onClientEvent = function(name, handler)
				return lazySignal(world.clientEvents, name):Connect(handler)
			end,
		}

		-- 서버가 FactionCountsChanged 를 방송한다
		function world.broadcast(snapshot)
			local signal = world.clientEvents[COUNTS_CHANGED]
			if signal == nil then
				error("아직 방송을 구독하지 않았다")
			end
			signal:Fire(snapshot)
			world.flush()
		end

		-- 대기 중인(world.server 핸들러가 PENDING 으로 멈춘) 요청에 응답한다
		function world.respond(...)
			local co = table.remove(world.pending, 1)
			assert(co ~= nil, "응답을 기다리는 요청이 없다")
			runCo(co, ...)
			world.flush()
		end

		-- 기본 서버: 집계 조회는 world.snapshot 의 복사본, 진영 선택은 항상 성공
		world.snapshot = defaultSnapshot(1)
		world.server[GET_STATE] = function()
			return TableUtil.deepCopy(world.snapshot)
		end
		world.server[SELECT] = function(_faction)
			return true, "Ok"
		end

		----- 진짜 모듈 로딩 -----
		world.config = {
			Ui = TableUtil.deepCopy(t.load("shared/Config/Ui")),
			Platform = TableUtil.deepCopy(t.load("shared/Config/Platform")),
			Strings = TableUtil.deepCopy(Strings),
			Faction = TableUtil.deepCopy(t.load("shared/Config/Faction")),
			Game = TableUtil.deepCopy(t.load("shared/Config/Game")),
		}
		if opts.config ~= nil then
			opts.config(world.config)
		end

		local registry = {}
		local function makeEnv(scriptPath)
			return {
				typeof = fakeTypeof,
				task = fakeTask,
				game = fakeGame,
				workspace = fakeWorkspace,
				script = node(scriptPath),
				Instance = fakeInstance,
				Enum = fakeEnum,
				UDim = fakeUDim,
				UDim2 = fakeUDim2,
				Vector2 = fakeVector2,
				Color3 = fakeColor3,
				warn = function(...)
					local parts = {}
					for index = 1, select("#", ...) do
						table.insert(parts, tostring((select(index, ...))))
					end
					table.insert(world.warns, table.concat(parts, " "))
				end,
				require = function(requested)
					local found = registry[requested.__path]
					if found == nil then
						error("알 수 없는 모듈: " .. tostring(requested.__path), 2)
					end
					return found
				end,
			}
		end

		local function loadShared(name, path)
			registry["RS/Shared/" .. name] = loadChunk(path, makeEnv("RS/Shared/" .. name))
			return registry["RS/Shared/" .. name]
		end

		loadShared("Names", "src/shared/Names.luau")
		loadShared("Data/Factions", "src/shared/Data/Factions.luau")
		loadShared("Logic/FactionRules", "src/shared/Logic/FactionRules.luau")
		loadShared("Logic/FactionUiState", "src/shared/Logic/FactionUiState.luau")
		loadShared("Logic/MapLoadingState", "src/shared/Logic/MapLoadingState.luau")
		loadShared("Util/Janitor", "src/shared/Util/Janitor.luau")
		loadShared("Util/Signal", "src/shared/Util/Signal.luau")
		loadShared("Util/Validate", "src/shared/Util/Validate.luau")
		local log = loadShared("Util/Log", "src/shared/Util/Log.luau")
		log.setLevel("Debug")
		log.setSink(function(level, message)
			table.insert(world.logs, { level = level, message = message })
		end)
		registry["RS/Shared/Net"] = world.net
		registry["Client/Ui/FactionSelectView"] = loadChunk(VIEW_PATH, makeEnv("Client/Ui/FactionSelectView"))
		world.controller = loadChunk(CONTROLLER_PATH, makeEnv("Client/Controllers/FactionSelectController"))

		----- 수명주기와 조회 도우미 -----
		-- 부트스트랩(init.client.luau)과 같다: Init 은 그 자리에서, Start 는 별도 스레드에서
		function world.init()
			world.ctx = { Config = world.config, Controllers = {} }
			world.controller.Init(world.ctx)
			world.flush()
		end

		function world.start()
			fakeTask.spawn(world.controller.Start, world.ctx)
			world.flush()
		end

		-- Init + Start 를 한 번에(그리고 응답이 즉시 오는 서버)
		function world.boot()
			world.init()
			world.start()
		end

		function world.gui()
			return world.playerGui:FindFirstChild("FactionSelect")
		end

		-- 화면 안의 요소를 "Backdrop.Panel.Scroll.Faction_Military.Count" 처럼 이름 경로로 찾는다.
		-- 직계 자식에 없으면 후손에서 이름으로 찾는다(예: "ChangeButton" · "Countdown" 은 Hud 틀 안에 있어도 그 이름만으로 찾는다).
		function world.get(path)
			local current = world.gui()
			if current == nil then
				error("화면(ScreenGui)이 없다", 2)
			end
			for part in string.gmatch(path, "[^%.]+") do
				local found = current:FindFirstChild(part)
				if found == nil then
					for _, descendant in current:GetDescendants() do
						if descendant.Name == part then
							found = descendant
							break
						end
					end
				end
				current = found
				if current == nil then
					error("화면에 없는 요소: " .. path, 2)
				end
			end
			return current
		end

		function world.button(faction)
			return world.get("Backdrop.Panel.Scroll.Faction_" .. faction)
		end

		-- 내 Player Attribute 를 서버가 바꾼 것처럼 설정하고 같은 프레임의 갱신까지 처리한다
		function world.setAttr(name, value)
			world.player:SetAttribute(name, value)
			world.flush()
		end

		-- 버튼을 누른다(Activated). 같은 프레임의 갱신까지 처리한다.
		function world.click(instance)
			instance.Activated:Fire()
			world.flush()
		end

		function world.heartbeatCount()
			return world.heartbeat:Count()
		end

		function world.logCount(level, text)
			local count = 0
			for _, entry in world.logs do
				if (level == nil or entry.level == level) and string.find(entry.message, text, 1, true) ~= nil then
					count += 1
				end
			end
			return count
		end

		return world
	end

	-- 가짜 스레드에서 처리되지 않은 오류나 전역 warn 이 없어야 한다.
	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	-- 진영 선택을 마친 것처럼 서버 Attribute 를 맞춘다(살아 있는 상태)
	local function joinAs(world, faction)
		world.player:SetAttribute(Names.Attr.Faction, faction)
		world.player:SetAttribute(Names.Attr.SpawnAt, 0)
		world.player:SetAttribute(Names.Attr.SpawnPhase, "Alive")
		world.flush()
	end

	local function visible(instance)
		return instance.Visible == true
	end

	----------------------------------------------------------------------
	-- 화면 구성
	----------------------------------------------------------------------
	t.describe("진영 선택 클라이언트: 화면 구성", function()
		t.test(
			"Init 은 PlayerGui 아래에 FactionSelect 화면을 만든다(ResetOnSpawn=false, DisplayOrder, 안전 영역)",
			function()
				local world = buildWorld()
				world.init()
				local gui = world.gui()
				expect(gui).never.toBeNil()
				expect(gui.ClassName).toBe("ScreenGui")
				-- 캐릭터가 다시 태어나도(LoadCharacterAsync 가 PlayerGui 를 초기화) 남아 있어야 한다
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(world.config.Ui.FactionSelect.DisplayOrder)
				expect(gui.ScreenInsets).toBe("ScreenInsets.CoreUISafeInsets")
				expect(world.controller.Name).toBe("FactionSelectController")
				expect(world.controller.Priority).toBe(50)
				noProblems(world)
			end
		)

		t.test(
			"진영 선택 전에는 선택 패널이 열려 있고, 닫기·진영 변경 버튼과 전환 경고는 숨겨져 있다",
			function()
				local world = buildWorld()
				world.init()
				expect(visible(world.get("Backdrop"))).toBe(true)
				expect(world.get("Backdrop.Panel.Scroll.Title").Text).toBe(Strings.FactionSelect.Title)
				expect(visible(world.get("Backdrop.Panel.Scroll.CloseButton"))).toBe(false)
				expect(visible(world.get("Backdrop.Panel.Scroll.Warning"))).toBe(false)
				expect(visible(world.get("ChangeButton"))).toBe(false)
				expect(visible(world.get("Countdown"))).toBe(false)
				noProblems(world)
			end
		)

		t.test(
			"진영 버튼은 Data.Factions 순서로 세 개이고 이름·설명은 Config.Strings 의 문자열이다",
			function()
				local world = buildWorld()
				world.init()
				local factions = { "Monster", "Military", "Civilian" }
				for index, faction in factions do
					local button = world.button(faction)
					expect(button.ClassName).toBe("TextButton")
					expect(button.LayoutOrder).toBe(10 + index)
					expect(button.Label.Text).toBe(Strings.Faction[faction])
					expect(button.Desc.Text).toBe(Strings.FactionDesc[faction])
				end
				-- 진영 버튼은 정확히 세 개(중복 생성 없음)
				local buttons = 0
				for _, child in world.get("Backdrop.Panel.Scroll"):GetChildren() do
					if string.sub(child.Name, 1, 8) == "Faction_" then
						buttons += 1
					end
				end
				expect(buttons).toBe(#factions)
				noProblems(world)
			end
		)

		t.test("진영 버튼 높이는 Config 값 이상이다(터치 친화적)", function()
			local world = buildWorld()
			world.init()
			local minimum = world.config.Ui.FactionSelect.ButtonHeight
			for _, faction in { "Monster", "Military", "Civilian" } do
				expect(world.button(faction).Size.YOffset).toBeGreaterThanOrEqual(minimum)
			end
			expect(minimum).toBeGreaterThanOrEqual(100)
			noProblems(world)
		end)

		t.test(
			"집계를 받기 전에는 모든 버튼의 인원이 '-' 이고 불러오는 중 문구가 보인다",
			function()
				local world = buildWorld()
				world.init()
				for _, faction in { "Monster", "Military", "Civilian" } do
					expect(world.button(faction).Count.Text).toBe("-")
				end
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe(Strings.FactionSelect.Loading)
				noProblems(world)
			end
		)

		t.test(
			"집계를 받기 전에는 어떤 버튼을 눌러도 서버에 요청하지 않는다(편의일 뿐, 서버가 다시 검증한다)",
			function()
				local world = buildWorld()
				world.init()
				for _, faction in { "Monster", "Military", "Civilian" } do
					world.click(world.button(faction))
				end
				expect(#world.requests).toBe(0)
				noProblems(world)
			end
		)

		t.test("같은 이름의 낡은 화면이 남아 있으면 지우고 새로 만든다", function()
			local world = buildWorld()
			local stale = world.newInstance("ScreenGui")
			stale.Name = "FactionSelect"
			stale.Parent = world.playerGui
			world.init()
			expect(world.isDestroyed(stale)).toBe(true)
			local count = 0
			for _, child in world.playerGui:GetChildren() do
				if child.Name == "FactionSelect" then
					count += 1
				end
			end
			expect(count).toBe(1)
			expect(world.gui()).never.toBe(stale)
			noProblems(world)
		end)
	end)

	t.describe("진영 선택 클라이언트: PlayerGui 대기", function()
		t.test(
			"PlayerGui 가 아직 없으면 Init 은 기다리지 않고, Start 가 나타날 때까지 기다렸다가 화면을 만든다",
			function()
				local world = buildWorld({ noPlayerGui = true })
				world.init() -- 대기 금지: 화면이 아직 없어도 오류 없이 끝난다
				expect(world.errors[1]).toBeNil()
				world.start()
				expect(#world.requests).toBe(0) -- 화면이 만들어지기 전에는 서버와 동기화하지 않는다
				world.step(1)
				world.playerGui.Parent = world.player
				world.step(0.5)
				expect(world.gui()).never.toBeNil()
				expect(visible(world.get("Backdrop"))).toBe(true)
				expect(world.requests[1].name).toBe(GET_STATE)
				noProblems(world)
			end
		)

		t.test(
			"PlayerGui 가 끝내 나타나지 않으면 오류 로그만 남기고 멈춘다(예외 없음)",
			function()
				local world = buildWorld({
					noPlayerGui = true,
					config = function(config)
						config.Ui.FactionSelect.WaitForChildTimeout = 2
					end,
				})
				world.init()
				world.start()
				world.step(5)
				expect(world.errors[1]).toBeNil()
				expect(world.gui()).toBeNil()
				expect(world.logCount("Error", "PlayerGui")).toBe(1)
				expect(#world.requests).toBe(0)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 서버 값 반영
	----------------------------------------------------------------------
	t.describe("진영 선택 클라이언트: 서버 값 반영", function()
		t.test(
			"Start 는 GetState 로 집계를 받아 'n/상한' 을 표시하고 꽉 찬 진영 버튼에 가득 참을 표시한다",
			function()
				local world = buildWorld()
				world.boot()
				expect(world.requests[1].name).toBe(GET_STATE)
				expect(world.button("Monster").Count.Text).toBe("10/10")
				expect(world.button("Monster").Hint.Text).toBe(Strings.FactionSelect.FullMarker)
				expect(world.button("Military").Count.Text).toBe("2/45")
				expect(world.button("Military").Hint.Text).toBe("")
				expect(world.button("Civilian").Count.Text).toBe("0/45")
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe("") -- 불러오는 중 문구가 사라진다
				noProblems(world)
			end
		)

		t.test(
			"방송(CountsChanged)이 오면 갱신하고, 같거나 낡은 Seq 와 형식이 틀린 값은 무시한다",
			function()
				local world = buildWorld()
				world.boot()
				world.broadcast({
					Seq = 5,
					Counts = { Monster = 3, Military = 45, Civilian = 7 },
					Caps = { Monster = 10, Military = 45, Civilian = 45 },
				})
				expect(world.button("Monster").Count.Text).toBe("3/10")
				expect(world.button("Monster").Hint.Text).toBe("")
				expect(world.button("Military").Count.Text).toBe("45/45")
				expect(world.button("Military").Hint.Text).toBe(Strings.FactionSelect.FullMarker)
				-- 낡은 Seq(4), 같은 Seq(5), 형식 불량은 화면을 바꾸지 않는다
				world.broadcast({
					Seq = 4,
					Counts = { Monster = 0, Military = 0, Civilian = 0 },
					Caps = world.snapshot.Caps,
				})
				world.broadcast({
					Seq = 5,
					Counts = { Monster = 1, Military = 1, Civilian = 1 },
					Caps = world.snapshot.Caps,
				})
				world.broadcast({ Seq = 9, Counts = "엉터리", Caps = {} })
				world.broadcast("엉터리")
				expect(world.button("Monster").Count.Text).toBe("3/10")
				expect(world.button("Civilian").Count.Text).toBe("7/45")
				noProblems(world)
			end
		)

		t.test(
			"먼저 온 방송이 나중에 도착한 낡은 GetState 응답으로 덮어써지지 않는다(Seq 로 순서 보장)",
			function()
				local world = buildWorld()
				-- GetState 응답이 느리다: 응답이 오기 전에 방송(Seq 7)이 먼저 도착한다
				world.server[GET_STATE] = function()
					return coroutine.yield(PENDING)
				end
				world.init()
				world.start()
				expect(#world.pending).toBe(1)
				world.broadcast({
					Seq = 7,
					Counts = { Monster = 1, Military = 2, Civilian = 3 },
					Caps = { Monster = 10, Military = 45, Civilian = 45 },
				})
				expect(world.button("Civilian").Count.Text).toBe("3/45")
				world.respond(defaultSnapshot(2)) -- 낡은 응답(Seq 2)
				expect(world.button("Civilian").Count.Text).toBe("3/45")
				expect(world.button("Military").Count.Text).toBe("2/45")
				noProblems(world)
			end
		)

		t.test(
			"GetState 가 응답하지 않으면(호출 제한) 경고를 한 번 남기고 재시도 간격 뒤에 다시 조회한다",
			function()
				local world = buildWorld()
				local calls = 0
				world.server[GET_STATE] = function()
					calls += 1
					if calls < 3 then
						return nil -- 서버가 호출 제한으로 응답하지 않는다
					end
					return defaultSnapshot(1)
				end
				world.boot()
				expect(calls).toBe(1)
				expect(world.button("Military").Count.Text).toBe("-")
				expect(world.logCount("Warn", "인원 집계를 받지 못했다")).toBe(1)
				-- 서버 호출 제한(초당 1회)보다 긴 간격으로 재시도한다
				local retry = world.config.Ui.FactionSelect.StateRetrySeconds
				expect(retry).toBeGreaterThan(1)
				world.step(retry - 0.5)
				expect(calls).toBe(1)
				world.step(0.6)
				expect(calls).toBe(2)
				world.step(retry + 0.1)
				expect(calls).toBe(3)
				expect(world.button("Military").Count.Text).toBe("2/45")
				expect(world.logCount("Warn", "인원 집계를 받지 못했다")).toBe(1) -- 반복 경고 없음
				world.step(retry * 3)
				expect(calls).toBe(3) -- 성공하면 더는 조회하지 않는다
				noProblems(world)
			end
		)

		t.test("GetState 호출이 오류를 던져도 컨트롤러는 죽지 않고 재시도한다", function()
			local world = buildWorld()
			local calls = 0
			world.server[GET_STATE] = function()
				calls += 1
				if calls == 1 then
					error("통신 오류")
				end
				return defaultSnapshot(1)
			end
			world.boot()
			expect(world.errors[1]).toBeNil()
			world.step(world.config.Ui.FactionSelect.StateRetrySeconds + 0.1)
			expect(calls).toBe(2)
			expect(world.button("Military").Count.Text).toBe("2/45")
		end)

		t.test(
			"서버가 내 진영(Attribute)을 정해 주면 선택 패널이 닫히고 진영 변경 버튼이 나타난다",
			function()
				local world = buildWorld()
				world.boot()
				expect(visible(world.get("Backdrop"))).toBe(true)
				joinAs(world, "Military")
				expect(visible(world.get("Backdrop"))).toBe(false)
				expect(visible(world.get("ChangeButton"))).toBe(true)
				expect(world.get("ChangeButton").Text).toBe(Strings.FactionSelect.ChangeButton)
				noProblems(world)
			end
		)

		t.test("같은 프레임의 여러 Attribute·집계 변경은 한 번의 갱신으로 합쳐진다", function()
			local world = buildWorld()
			world.boot()
			local before = world.deferCalls
			-- flush 없이 연달아 바꾼다(서버가 한 프레임에 복제한 세 Attribute)
			world.player:SetAttribute(Names.Attr.Faction, "Military")
			world.player:SetAttribute(Names.Attr.SpawnAt, 0)
			world.player:SetAttribute(Names.Attr.SpawnPhase, "Alive")
			world.flush()
			expect(world.deferCalls - before).toBe(1)
			expect(visible(world.get("Backdrop"))).toBe(false)
			noProblems(world)
		end)

		-- 내 진영·스폰 단계·스폰 시각은 각각 따로 구독해야 한다(서버가 하나만 바꿀 수도 있고, 같은 값은 복제되지 않는다).
		-- 위의 시험은 세 Attribute 를 한꺼번에 바꾸므로 하나가 빠져도 통과한다. 여기서는 하나씩만 바꿔서 갱신이 예약되는지 본다.
		local subscribed = {
			{ attribute = Names.Attr.Faction, first = "Military", second = "Civilian" },
			{ attribute = Names.Attr.SpawnPhase, first = "Alive", second = "Dead" },
			{ attribute = Names.Attr.SpawnAt, first = 0, second = 5 },
		}
		for _, case in subscribed do
			t.test(
				case.attribute
					.. " Attribute 하나만 바뀌어도 화면 갱신이 예약된다(속성마다 따로 구독)",
				function()
					local world = buildWorld()
					world.boot()
					world.setAttr(case.attribute, case.first) -- 처음 값(이것도 구독이 있어야 반영된다)
					local before = world.deferCalls
					world.player:SetAttribute(case.attribute, case.second) -- 다른 Attribute 는 그대로 두고 이것만 바꾼다
					expect(world.deferCalls - before).toBe(1) -- requestRefresh 가 갱신(task.defer)을 예약했다
					world.flush()
					noProblems(world)
				end
			)
		end

		t.test("진영이 있으면 현재 진영 버튼은 '현재 진영' 표시이고 누를 수 없다", function()
			local world = buildWorld()
			world.boot()
			joinAs(world, "Military")
			world.click(world.get("ChangeButton")) -- 패널을 다시 연다
			expect(visible(world.get("Backdrop"))).toBe(true)
			expect(world.button("Military").Hint.Text).toBe(Strings.FactionSelect.CurrentMarker)
			world.click(world.button("Military"))
			expect(#world.requests).toBe(1) -- GetState 한 번뿐. 현재 진영 버튼은 요청을 보내지 않는다
			noProblems(world)
		end)
	end)

	----------------------------------------------------------------------
	-- 버튼 입력
	----------------------------------------------------------------------
	t.describe("진영 선택 클라이언트: 버튼 입력", function()
		t.test("활성 진영 버튼을 누르면 Faction.Select 로 진영 이름 하나만 보낸다", function()
			local world = buildWorld()
			world.boot()
			world.click(world.button("Military"))
			local request = world.requests[#world.requests]
			expect(request.name).toBe(SELECT)
			expect(request.args.n).toBe(1)
			expect(request.args[1]).toBe("Military")
			noProblems(world)
		end)

		t.test(
			"성공 응답이면 패널을 닫고(서버 Attribute 가 오기 전에도) 메시지는 비어 있다",
			function()
				local world = buildWorld()
				world.boot()
				world.click(world.button("Civilian"))
				-- 진영 Attribute 는 아직 오지 않았다. 패널은 진영이 생길 때까지 열려 있다.
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe(Strings.SelectResult.Ok)
				joinAs(world, "Civilian")
				expect(visible(world.get("Backdrop"))).toBe(false)
				expect(visible(world.get("ChangeButton"))).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"Full / Same / Invalid 응답은 한국어 메시지를 보여 주고 MessageClearSeconds 뒤에 지운다",
			function()
				local world = buildWorld()
				world.boot()
				local messageLabel = world.get("Backdrop.Panel.Scroll.Message")
				local clearAfter = world.config.Ui.FactionSelect.MessageClearSeconds
				for _, code in { "Full", "Same", "Invalid" } do
					world.server[SELECT] = function()
						return false, code
					end
					world.click(world.button("Military"))
					expect(messageLabel.Text).toBe(Strings.SelectResult[code])
					expect(messageLabel.Text).never.toBe("")
					world.step(clearAfter - 0.5)
					expect(messageLabel.Text).toBe(Strings.SelectResult[code]) -- 아직 남아 있다
					world.step(0.6)
					expect(messageLabel.Text).toBe("")
				end
				noProblems(world)
			end
		)

		t.test("낡은 '메시지 지우기' 예약이 새 메시지를 일찍 지우지 않는다", function()
			local world = buildWorld()
			world.boot()
			local messageLabel = world.get("Backdrop.Panel.Scroll.Message")
			local clearAfter = world.config.Ui.FactionSelect.MessageClearSeconds
			world.server[SELECT] = function()
				return false, "Full"
			end
			world.click(world.button("Military"))
			world.step(clearAfter - 1) -- 첫 메시지가 지워지기 직전
			world.server[SELECT] = function()
				return false, "Invalid"
			end
			world.click(world.button("Military"))
			world.step(2) -- 첫 예약 시각이 지났지만 두 번째 메시지는 아직 남아 있어야 한다
			expect(messageLabel.Text).toBe(Strings.SelectResult.Invalid)
			world.step(clearAfter)
			expect(messageLabel.Text).toBe("")
			noProblems(world)
		end)

		t.test(
			"응답이 nil(서버 호출 제한)이면 잠시 후 다시 시도하라는 메시지를 보여 준다",
			function()
				local world = buildWorld()
				world.boot()
				world.server[SELECT] = function()
					return nil
				end
				world.click(world.button("Military"))
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe(Strings.SelectResult.Throttled)
				expect(visible(world.get("Backdrop"))).toBe(true) -- 패널은 열린 채
				noProblems(world)
			end
		)

		t.test(
			"통신 오류(요청이 오류를 던짐)도 같은 메시지로 처리하고 버튼 잠금이 풀린다",
			function()
				local world = buildWorld()
				world.boot()
				local calls = 0
				world.server[SELECT] = function()
					calls += 1
					if calls == 1 then
						error("통신 오류")
					end
					return true, "Ok"
				end
				world.click(world.button("Military"))
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe(Strings.SelectResult.Throttled)
				expect(world.errors[1]).toBeNil()
				world.click(world.button("Military")) -- 잠겨 있지 않다
				expect(calls).toBe(2)
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe(Strings.SelectResult.Ok)
			end
		)

		t.test(
			"서버가 이상한 응답(코드가 문자열이 아님)을 줘도 Invalid 메시지로 처리한다",
			function()
				local world = buildWorld()
				world.boot()
				world.server[SELECT] = function()
					return false, 42
				end
				world.click(world.button("Military"))
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe(Strings.SelectResult.Invalid)
				world.server[SELECT] = function()
					return false, "처음 보는 코드"
				end
				world.click(world.button("Military"))
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe("") -- 모르는 코드는 빈 메시지
				noProblems(world)
			end
		)

		t.test("가득 찬 진영 버튼은 눌러도 요청하지 않는다", function()
			local world = buildWorld()
			world.boot()
			local before = #world.requests
			world.click(world.button("Monster")) -- 10/10
			expect(#world.requests).toBe(before)
			noProblems(world)
		end)

		t.test(
			"응답을 기다리는 동안 모든 진영 버튼이 잠겨 중복 요청이 없고, 응답이 오면 풀린다",
			function()
				local world = buildWorld()
				world.boot()
				world.server[SELECT] = function()
					return coroutine.yield(PENDING)
				end
				local before = #world.requests
				world.click(world.button("Military"))
				expect(#world.requests).toBe(before + 1)
				world.click(world.button("Military")) -- 연타
				world.click(world.button("Civilian"))
				expect(#world.requests).toBe(before + 1)
				world.respond(false, "Full")
				expect(world.get("Backdrop.Panel.Scroll.Message").Text).toBe(Strings.SelectResult.Full)
				world.server[SELECT] = function()
					return true, "Ok"
				end
				world.click(world.button("Civilian")) -- 잠금이 풀렸다
				expect(#world.requests).toBe(before + 2)
				noProblems(world)
			end
		)

		t.test(
			"진영 변경 버튼 → 패널이 열리고(전환 경고·닫기 버튼) 닫기 버튼으로 닫는다",
			function()
				local world = buildWorld()
				world.boot()
				joinAs(world, "Military")
				world.click(world.get("ChangeButton"))
				expect(visible(world.get("Backdrop"))).toBe(true)
				expect(visible(world.get("ChangeButton"))).toBe(false)
				expect(visible(world.get("Backdrop.Panel.Scroll.Warning"))).toBe(true)
				expect(world.get("Backdrop.Panel.Scroll.Warning").Text).toBe(Strings.FactionSelect.SwitchWarning)
				expect(visible(world.get("Backdrop.Panel.Scroll.CloseButton"))).toBe(true)
				expect(world.get("Backdrop.Panel.Scroll.CloseButton").Text).toBe(Strings.FactionSelect.Close)
				world.click(world.get("Backdrop.Panel.Scroll.CloseButton"))
				expect(visible(world.get("Backdrop"))).toBe(false)
				expect(visible(world.get("ChangeButton"))).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"진영을 바꾸는 요청이 성공하면 패널이 닫힌다(진영 변경 → 다른 진영 선택)",
			function()
				local world = buildWorld()
				world.boot()
				joinAs(world, "Military")
				world.click(world.get("ChangeButton"))
				world.click(world.button("Civilian"))
				expect(world.requests[#world.requests].args[1]).toBe("Civilian")
				expect(visible(world.get("Backdrop"))).toBe(false) -- 메뉴 열림 상태를 닫았다
				-- 서버가 진영을 바꿔 준다
				world.player:SetAttribute(Names.Attr.Faction, "Civilian")
				world.player:SetAttribute(Names.Attr.SpawnAt, world.serverTime() + 15)
				world.player:SetAttribute(Names.Attr.SpawnPhase, "Switching")
				world.flush()
				expect(visible(world.get("Backdrop"))).toBe(false)
				expect(world.get("Countdown").Text).toBe(string.format(Strings.Countdown.Switching, 15))
				noProblems(world)
			end
		)

		t.test(
			"패널 바깥(막)을 누르면 닫히지만, 진영을 고르기 전에는 닫히지 않는다",
			function()
				local world = buildWorld()
				world.boot()
				world.click(world.get("Backdrop")) -- 아직 진영이 없다
				expect(visible(world.get("Backdrop"))).toBe(true)
				joinAs(world, "Military")
				world.click(world.get("ChangeButton"))
				expect(visible(world.get("Backdrop"))).toBe(true)
				world.click(world.get("Backdrop"))
				expect(visible(world.get("Backdrop"))).toBe(false)
				noProblems(world)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 카운트다운
	----------------------------------------------------------------------
	t.describe("진영 선택 클라이언트: 카운트다운(부활·전환)", function()
		local function startWaiting(world, phase, seconds)
			joinAs(world, "Military")
			world.player:SetAttribute(Names.Attr.SpawnAt, world.serverTime() + seconds)
			world.player:SetAttribute(Names.Attr.SpawnPhase, phase)
			world.flush()
		end

		t.test(
			"Dead + 미래 SpawnAt 이면 '부활까지 n초' 가 뜨고 시간이 흐르면 줄어든다",
			function()
				local world = buildWorld()
				world.boot()
				startWaiting(world, "Dead", 15)
				local countdown = world.get("Countdown")
				expect(visible(countdown)).toBe(true)
				expect(countdown.Text).toBe(string.format(Strings.Countdown.Respawn, 15))
				world.step(1)
				expect(countdown.Text).toBe(string.format(Strings.Countdown.Respawn, 14))
				world.step(9.5)
				expect(countdown.Text).toBe(string.format(Strings.Countdown.Respawn, 5))
				world.step(4.4)
				expect(countdown.Text).toBe(string.format(Strings.Countdown.Respawn, 1))
				noProblems(world)
			end
		)

		t.test("Switching 은 '진영 전환 중... n초', Joining 은 '투입 준비 중... n초'", function()
			local world = buildWorld()
			world.boot()
			startWaiting(world, "Switching", 15)
			expect(world.get("Countdown").Text).toBe(string.format(Strings.Countdown.Switching, 15))
			startWaiting(world, "Joining", 3)
			expect(world.get("Countdown").Text).toBe(string.format(Strings.Countdown.Joining, 3))
			noProblems(world)
		end)

		t.test(
			"대기 시간이 끝나거나 살아나면 카운트다운이 숨겨지고 Heartbeat 연결이 끊긴다",
			function()
				local world = buildWorld()
				world.boot()
				expect(world.heartbeatCount()).toBe(0) -- 카운트다운이 없는 동안은 매 프레임 갱신하지 않는다
				startWaiting(world, "Dead", 2)
				expect(world.heartbeatCount()).toBe(1)
				world.step(2.5) -- SpawnAt 이 지났다(서버가 아직 Phase 를 바꾸기 전)
				expect(visible(world.get("Countdown"))).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
				-- 서버가 부활시켰다
				world.player:SetAttribute(Names.Attr.SpawnAt, 0)
				world.player:SetAttribute(Names.Attr.SpawnPhase, "Alive")
				world.flush()
				expect(visible(world.get("Countdown"))).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"카운트다운 중에는 Heartbeat 연결이 하나뿐이다(값이 바뀌어도 중복 연결 없음)",
			function()
				local world = buildWorld()
				world.boot()
				startWaiting(world, "Dead", 10)
				expect(world.heartbeatCount()).toBe(1)
				world.step(0.5)
				-- 대기 시각이 늘어나거나(전환으로 연장) 줄어도 같은 연결을 쓴다
				world.setAttr(Names.Attr.SpawnAt, world.serverTime() + 12)
				world.step(0.5)
				world.setAttr(Names.Attr.SpawnAt, world.serverTime() + 11)
				expect(world.heartbeatCount()).toBe(1)
				noProblems(world)
			end
		)

		t.test("카운트다운 중에도 선택 패널이 열려 있을 수 있고 둘 다 보인다", function()
			local world = buildWorld()
			world.boot()
			startWaiting(world, "Dead", 10)
			world.click(world.get("ChangeButton"))
			expect(visible(world.get("Backdrop"))).toBe(true)
			expect(visible(world.get("Countdown"))).toBe(true)
			noProblems(world)
		end)

		t.test(
			"SpawnAt Attribute 가 비정상(문자열)이어도 오류 없이 카운트다운만 숨긴다",
			function()
				local world = buildWorld()
				world.boot()
				joinAs(world, "Military")
				world.player:SetAttribute(Names.Attr.SpawnPhase, "Dead")
				world.player:SetAttribute(Names.Attr.SpawnAt, "엉터리")
				world.flush()
				expect(visible(world.get("Countdown"))).toBe(false)
				expect(world.errors[1]).toBeNil()
			end
		)
	end)

	----------------------------------------------------------------------
	-- PC / 모바일 / 화면 크기
	----------------------------------------------------------------------
	t.describe("진영 선택 클라이언트: PC·모바일과 화면 크기", function()
		t.test(
			"키보드가 있으면 Pc.UiScale, 터치만 있는 기기는 Mobile.UiScale 을 UIScale 에 적용한다",
			function()
				local pc = buildWorld()
				pc.init()
				expect(pc.gui():FindFirstChild("UIScale").Scale).toBe(pc.config.Platform.Pc.UiScale)

				local mobile = buildWorld({ touchOnly = true })
				mobile.init()
				expect(mobile.gui():FindFirstChild("UIScale").Scale).toBe(mobile.config.Platform.Mobile.UiScale)
				expect(mobile.config.Platform.Mobile.UiScale).toBeLessThanOrEqual(1)
			end
		)

		t.test("터치와 키보드·마우스가 모두 있어도 모바일 화면 크기를 유지한다", function()
			local world = buildWorld()
			world.uis.TouchEnabled = true
			world.uis.MouseEnabled = true
			world.init()
			expect(world.gui():FindFirstChild("UIScale").Scale).toBe(world.config.Platform.Mobile.UiScale)
		end)

		t.test(
			"터치 + 키보드만 있고 마우스가 없으면(키보드 태블릿) 모바일 배율이다(D-097, 다른 View·컨트롤러와 같은 식)",
			function()
				local world = buildWorld()
				world.uis.TouchEnabled = true
				world.uis.MouseEnabled = false
				world.init()
				expect(world.gui():FindFirstChild("UIScale").Scale).toBe(world.config.Platform.Mobile.UiScale)
			end
		)

		t.test(
			"키보드 연결은 터치 배율을 유지하고 터치가 없어지면 PC 배율로 돌아간다",
			function()
				local world = buildWorld({ touchOnly = true })
				world.config.Platform.Mobile.UiScale = 1.2
				world.boot()
				local scale = world.gui():FindFirstChild("UIScale")
				expect(scale.Scale).toBe(world.config.Platform.Mobile.UiScale)
				world.uis.KeyboardEnabled = true
				world.uis.MouseEnabled = true
				world.setAttr(Names.Attr.SpawnPhase, "Alive")
				expect(scale.Scale).toBe(world.config.Platform.Mobile.UiScale)
				world.uis.TouchEnabled = false
				world.setAttr(Names.Attr.SpawnPhase, "Switching") -- 실제 값이 달라져야 변경 신호가 난다
				expect(scale.Scale).toBe(world.config.Platform.Pc.UiScale)
			end
		)

		t.test("넓은 화면에서는 패널 너비가 Config.PanelWidth 이다", function()
			local world = buildWorld()
			world.boot()
			expect(world.get("Backdrop.Panel").Size.XOffset).toBe(world.config.Ui.FactionSelect.PanelWidth)
		end)

		t.test(
			"좁은 화면(모바일 세로)에서는 패널 너비가 화면 너비 - 양쪽 여백으로 줄어든다",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 360, 780 } })
				world.boot()
				local ui = world.config.Ui.FactionSelect
				local scale = world.config.Platform.Mobile.UiScale
				local expected = math.floor(360 / scale - 2 * ui.ChangeButtonMargin)
				expect(expected).toBeLessThan(ui.PanelWidth)
				expect(world.get("Backdrop.Panel").Size.XOffset).toBe(expected)
			end
		)

		t.test("화면 크기가 바뀌면(AbsoluteSize 신호) 패널 크기를 다시 맞춘다", function()
			local world = buildWorld()
			world.boot()
			local ui = world.config.Ui.FactionSelect
			world.gui().AbsoluteSize = world.Vector2.new(400, 700)
			expect(world.get("Backdrop.Panel").Size.XOffset).toBe(400 - 2 * ui.ChangeButtonMargin)
			world.gui().AbsoluteSize = world.Vector2.new(1920, 1080)
			expect(world.get("Backdrop.Panel").Size.XOffset).toBe(ui.PanelWidth)
		end)

		t.test("낮은 가로 안전 영역 안에 진영 버튼 세 개가 모두 들어간다", function()
			local safeHeight = 240
			local world = buildWorld({ touchOnly = true, screen = { 580, safeHeight } })
			world.boot()
			local ui = world.config.Ui.FactionSelect
			local scroll = world.get("Backdrop.Panel.Scroll")
			local list = scroll:FindFirstChild("UIListLayout")
			local gap = list.Padding.Offset
			local content = world.get("Title").Size.YOffset
			for _, id in { "Monster", "Military", "Civilian" } do
				local button = world.button(id)
				expect(button.Size.YOffset).toBe(ui.Compact.ButtonHeight)
				content += gap + button.Size.YOffset
			end
			expect(visible(world.get("Message"))).toBe(false)
			expect(world.gui().SafeAreaCompatibility).toBe("SafeAreaCompatibility.None")
			list.AbsoluteContentSize = world.Vector2.new(0, content)
			local panelHeight = world.get("Backdrop.Panel").Size.YOffset
			expect(panelHeight).toBe(content + 2 * gap)
			expect(panelHeight + 2 * ui.ChangeButtonMargin).toBeLessThanOrEqual(safeHeight)

			world.gui().AbsoluteSize = world.Vector2.new(580, 680)
			expect(world.get("Faction_Civilian").Size.YOffset).toBe(ui.ButtonHeight)
			expect(visible(world.get("Message"))).toBe(true)
			noProblems(world)
		end)

		t.test(
			"막(Backdrop)은 UIScale 로 같이 커지므로 1/배율 로 줄여서 화면을 정확히 덮는다",
			function()
				local world = buildWorld({ touchOnly = true })
				world.boot()
				local scale = world.config.Platform.Mobile.UiScale
				local size = world.get("Backdrop").Size
				expect(size.XScale * scale).toBeNear(1, 1e-9)
				expect(size.YScale * scale).toBeNear(1, 1e-9)
			end
		)

		t.test(
			"내용이 화면보다 짧으면 패널 높이는 내용에 맞고, 길면 화면에 맞춰 스크롤한다",
			function()
				local world = buildWorld()
				world.boot()
				local ui = world.config.Ui.FactionSelect
				local list = world.get("Backdrop.Panel.Scroll"):FindFirstChild("UIListLayout")
				local padding = 2 * ui.ButtonSpacing
				list.AbsoluteContentSize = world.Vector2.new(0, 300)
				expect(world.get("Backdrop.Panel").Size.YOffset).toBe(300 + padding)
				list.AbsoluteContentSize = world.Vector2.new(0, 5000)
				expect(world.get("Backdrop.Panel").Size.YOffset).toBe(720 - 2 * ui.ChangeButtonMargin)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 위쪽 가운데 배치: '진영 변경' 버튼 · 카운트다운
	-- (리뷰 지적 ① 좁은 모바일 화면에서 카운트다운 알약이 버튼을 가린다 ② 우상단 버튼이 Roblox 기본 플레이어 목록(CoreGui)에 가린다)
	-- 가짜 환경은 실제 렌더링을 하지 못하므로 "겹칠 수 없는 구조인가"(위치 관계·폭 제한)를 본다. 실제 모양은 PROGRESS.md 의 사람 확인 목록.
	----------------------------------------------------------------------
	t.describe(
		"진영 선택 클라이언트: 위쪽 가운데 배치('진영 변경' 버튼·카운트다운)",
		function()
			-- 시험할 화면: 휴대폰 세로·가로(터치만 있는 기기 = 모바일 배율)와 PC
			local PHONE_SMALL = { name = "휴대폰 세로 360x640", touch = true, size = { 360, 640 } }
			local PHONE_PORTRAIT = { name = "휴대폰 세로 390x844", touch = true, size = { 390, 844 } }
			local PHONE_LANDSCAPE = { name = "휴대폰 가로 667x375", touch = true, size = { 667, 375 } }
			local PHONE_WIDE = { name = "휴대폰 가로 800x360", touch = true, size = { 800, 360 } }
			local PC_720 = { name = "PC 1280x720", touch = false, size = { 1280, 720 } }
			local PC_1080 = { name = "PC 1920x1080", touch = false, size = { 1920, 1080 } }
			local SCREENS = { PHONE_SMALL, PHONE_PORTRAIT, PHONE_LANDSCAPE, PHONE_WIDE, PC_720, PC_1080 }

			-- 진영을 고른 뒤 phase(Dead/Switching/Joining)로 15초 대기 중인 세계
			local function waitingWorld(screen, phase)
				local world = buildWorld({ touchOnly = screen.touch, screen = screen.size })
				world.boot()
				joinAs(world, "Military")
				world.player:SetAttribute(Names.Attr.SpawnAt, world.serverTime() + 15)
				world.player:SetAttribute(Names.Attr.SpawnPhase, phase)
				world.flush()
				return world
			end

			local function uiScaleOf(world)
				return world.gui():FindFirstChild("UIScale").Scale
			end

			-- 카운트다운의 세로 위치(버튼이 보일 때, Hud 틀 안 좌표): 버튼 위쪽 여백 + 버튼 높이 + 간격, 정수로 올림.
			-- 틀 안에서는 버튼과 알약이 같은 배율로 함께 커지므로 위치 계산에 배율이 들어가지 않는다.
			-- 12단계: 카운트다운은 위쪽 가운데 열기 버튼 줄 바로 아래(MapLoadingState.countdownTop). 진영 변경 버튼은 왼쪽 아래 열로 옮겼다.
			local function expectedTopBelowButton(uiAll)
				return math.ceil(MapLoadingState.countdownTop(uiAll))
			end
			local function expectedMaxWidth(ui, screenWidth, scale)
				return math.floor(
					math.max(0, math.min(screenWidth / scale - 2 * ui.ChangeButtonMargin, ui.CountdownMaxWidth))
				)
			end

			t.test(
				"'진영 변경' 버튼은 왼쪽 아래 열의 첫 칸에 있다(우상단은 Roblox 기본 플레이어 목록이 가리고, 위쪽 가운데는 열기 버튼 줄이다)",
				function()
					local world = buildWorld()
					world.boot()
					joinAs(world, "Military")
					local ui = world.config.Ui.FactionSelect
					local stack = MapLoadingState.coreStack(world.config.Ui)
					local button = world.get("ChangeButton")
					expect(visible(button)).toBe(true)
					expect(button.AnchorPoint.X).toBe(0)
					expect(button.Position.XScale).toBe(0)
					expect(button.Position.XOffset).toBe(stack.Margin)
					expect(button.Position.YScale).toBe(stack.AnchorY)
					expect(button.Position.YOffset).toBeNear(
						stack.Change - stack.AnchorY * (stack.Height + stack.Margin),
						1e-9
					)
					expect(button.Size.XOffset).toBe(ui.ChangeButtonSize[1])
					expect(button.Size.YOffset).toBe(ui.ChangeButtonSize[2])
					noProblems(world)
				end
			)

			t.test(
				"카운트다운 알약도 가운데 정렬이고, 글자 폭만큼 자라되 줄바꿈(TextWrapped)과 최대 폭(UISizeConstraint)이 있다",
				function()
					local world = buildWorld()
					world.boot()
					local countdown = world.get("Countdown")
					expect(countdown.AnchorPoint.X).toBe(0.5)
					expect(countdown.Position.XScale).toBe(0.5)
					expect(countdown.Position.XOffset).toBe(0)
					expect(countdown.AutomaticSize).toBe("AutomaticSize.XY")
					expect(countdown.TextWrapped).toBe(true)
					expect(countdown:FindFirstChild("UISizeConstraint")).never.toBeNil()
					noProblems(world)
				end
			)

			t.test(
				"카운트다운은 위쪽 가운데 열기 버튼 줄 아래 줄이고 진영 변경 버튼(왼쪽 아래 열)과 떨어져 있어 어느 화면 폭에서도 겹치지 않는다",
				function()
					for _, screen in SCREENS do
						for _, phase in { "Dead", "Switching", "Joining" } do
							local world = waitingWorld(screen, phase)
							local button = world.get("ChangeButton")
							local countdown = world.get("Countdown")
							local where = screen.name .. " / " .. phase
							-- 둘 다 보이는 상태(리뷰가 재현한 시나리오: 부활·전환 대기 중 패널이 닫혀 있다)
							expect(visible(button)).toBe(true)
							expect(visible(countdown)).toBe(true)
							-- 같은 Hud 틀 안에 있어서 같은 배율로 함께 커지므로, 틀 안 좌표만 비교하면 된다
							expect(button.Parent).toBe(countdown.Parent)
							expect(button.Parent.Name).toBe("Hud")
							-- 12단계: 카운트다운은 위쪽 가운데 열기 버튼 줄(괴수 선택·차량 소환·스폰 위치·건설) 바로 아래 줄이고, 진영 변경 버튼은 왼쪽 아래 열이라 서로 겹치지 않는다.
							local others = MapLoadingState.otherHudRects(world.config.Ui, { w = 10000, h = 10000 }, 1)
							if countdown.Position.YOffset < MapLoadingState.countdownTop(world.config.Ui) then
								error(
									string.format(
										"%s: 카운트다운 위쪽 끝(%s)이 열기 버튼 줄 아래(%s)보다 위에 있다",
										where,
										tostring(countdown.Position.YOffset),
										tostring(MapLoadingState.countdownTop(world.config.Ui))
									),
									0
								)
							end
							expect(others.Countdown.y).toBe(MapLoadingState.countdownTop(world.config.Ui))
							expect(countdown.Position.YOffset).toBe(expectedTopBelowButton(world.config.Ui))
							noProblems(world)
						end
					end
				end
			)

			t.test(
				"카운트다운 알약의 최대 폭은 화면 너비 - 양쪽 여백이다(좁은 화면에서 양옆으로 잘리지 않고 줄바꿈된다)",
				function()
					for _, screen in SCREENS do
						local world = waitingWorld(screen, "Switching")
						local ui = world.config.Ui.FactionSelect
						local scale = uiScaleOf(world)
						local limit = world.get("Countdown"):FindFirstChild("UISizeConstraint")
						local expected = expectedMaxWidth(ui, screen.size[1], scale)
						if limit.MaxSize.X ~= expected then
							error(
								string.format(
									"%s: 최대 폭이 %s (기대 %s)",
									screen.name,
									tostring(limit.MaxSize.X),
									tostring(expected)
								),
								0
							)
						end
						expect(limit.MaxSize.Y).toBe(math.huge) -- 높이는 제한하지 않는다(줄바꿈하면 늘어난다)
						-- 배율을 곱한 화면상 폭도 화면 너비 안이다
						expect(limit.MaxSize.X * scale).toBeLessThanOrEqual(
							screen.size[1] - 2 * ui.ChangeButtonMargin + 1e-6
						)
						-- '진영 변경' 버튼 자체도 화면 안에 들어간다
						expect(ui.ChangeButtonSize[1] * scale).toBeLessThanOrEqual(screen.size[1])
						noProblems(world)
					end
				end
			)

			t.test(
				"화면이 회전하면(AbsoluteSize 신호) 카운트다운 최대 폭을 다시 맞춘다",
				function()
					local world = waitingWorld(PHONE_LANDSCAPE, "Dead")
					local ui = world.config.Ui.FactionSelect
					local scale = uiScaleOf(world)
					local limit = world.get("Countdown"):FindFirstChild("UISizeConstraint")
					expect(limit.MaxSize.X).toBe(expectedMaxWidth(ui, 667, scale))
					world.gui().AbsoluteSize = world.Vector2.new(375, 667) -- 세로로 돌렸다
					expect(limit.MaxSize.X).toBe(expectedMaxWidth(ui, 375, scale))
					world.gui().AbsoluteSize = world.Vector2.new(667, 375) -- 다시 가로
					expect(limit.MaxSize.X).toBe(expectedMaxWidth(ui, 667, scale))
					noProblems(world)
				end
			)

			t.test(
				"버튼이 숨겨지는 동안(선택 패널이 열려 있을 때) 카운트다운은 맨 위로 올라가고, 패널을 닫으면 버튼 아래로 돌아간다",
				function()
					local world = waitingWorld(PC_720, "Dead")
					local ui = world.config.Ui.FactionSelect
					local countdown = world.get("Countdown")
					local below = expectedTopBelowButton(world.config.Ui)
					expect(countdown.Position.YOffset).toBe(below)
					expect(below).toBeGreaterThan(ui.ChangeButtonMargin)

					world.click(world.get("ChangeButton")) -- 패널이 열리고 버튼이 숨겨진다
					expect(visible(world.get("ChangeButton"))).toBe(false)
					expect(visible(countdown)).toBe(true) -- 카운트다운은 패널이 열려 있어도 보인다
					expect(countdown.Position.YOffset).toBe(ui.ChangeButtonMargin)

					world.click(world.get("Backdrop.Panel.Scroll.CloseButton"))
					expect(visible(world.get("ChangeButton"))).toBe(true)
					expect(countdown.Position.YOffset).toBe(below)
					noProblems(world)
				end
			)

			t.test(
				"Hud 틀은 화면 크기에 정확히 맞추고(1/배율) 입력을 막지 않으며, 막(Backdrop)보다 위에 그려진다",
				function()
					for _, screen in { PHONE_PORTRAIT, PC_720 } do
						local world = waitingWorld(screen, "Dead")
						local scale = uiScaleOf(world)
						local hud = world.get("Hud")
						-- UIScale 로 같이 커지므로 1/배율 로 줄이면 화면을 정확히 덮는다(막과 같은 방식)
						expect(hud.Size.XScale * scale).toBeNear(1, 1e-9)
						expect(hud.Size.YScale * scale).toBeNear(1, 1e-9)
						-- 틀 자체는 투명하고 입력을 막지 않는다(안의 버튼만 입력을 받는다)
						expect(hud.ClassName).toBe("Frame")
						expect(hud.Active).toBe(false)
						expect(hud.BackgroundTransparency).toBe(1)
						expect(hud.Visible).never.toBe(false)
						-- 막 다음에 만들어져서(같은 ZIndex 의 나중 형제) 패널이 열려 있어도 카운트다운이 막 위에 보인다
						local order = {}
						for index, child in world.gui():GetChildren() do
							order[child.Name] = index
						end
						expect(order.Hud).toBeGreaterThan(order.Backdrop)
						noProblems(world)
					end
				end
			)

			t.test(
				"배율이 바뀌면(블루투스 키보드 연결 등) Hud 틀도 새 배율로 다시 맞추고, 틀 안의 위치는 그대로다",
				function()
					local world = waitingWorld(PHONE_PORTRAIT, "Dead") -- 터치만 있는 기기: 모바일 배율
					local ui = world.config.Ui.FactionSelect
					local mobile = world.config.Platform.Mobile.UiScale
					local pc = world.config.Platform.Pc.UiScale
					local hud = world.get("Hud")
					local countdown = world.get("Countdown")
					expect(uiScaleOf(world)).toBe(mobile)
					expect(hud.Size.XScale * mobile).toBeNear(1, 1e-9)

					world.uis.KeyboardEnabled = true
					world.uis.MouseEnabled = true
					world.uis.TouchEnabled = false
					world.setAttr(Names.Attr.SpawnPhase, "Switching") -- 갱신을 일으킨다
					expect(uiScaleOf(world)).toBe(pc)
					expect(hud.Size.XScale * pc).toBeNear(1, 1e-9)
					expect(hud.Size.YScale * pc).toBeNear(1, 1e-9)
					-- 위치·최대 폭은 틀 안 좌표(배율 적용 전 px)라서 배율이 바뀌어도 위치는 같고, 최대 폭만 새 배율에 맞게 다시 정해진다
					expect(countdown.Position.YOffset).toBe(expectedTopBelowButton(world.config.Ui))
					local limit = countdown:FindFirstChild("UISizeConstraint")
					expect(limit.MaxSize.X).toBe(expectedMaxWidth(ui, 390, pc))
					noProblems(world)
				end
			)

			t.test(
				"카운트다운이 없을 때(살아 있음) 버튼만 위쪽 가운데에 보이고 알약은 숨겨져 있다",
				function()
					local world = buildWorld({ touchOnly = true, screen = PHONE_PORTRAIT.size })
					world.boot()
					joinAs(world, "Military")
					expect(visible(world.get("ChangeButton"))).toBe(true)
					expect(visible(world.get("Countdown"))).toBe(false)
					noProblems(world)
				end
			)
		end
	)

	----------------------------------------------------------------------
	-- 정리
	----------------------------------------------------------------------
	t.describe("진영 선택 클라이언트: 정리", function()
		t.test(
			"플레이어가 사라지면(Destroying) 화면과 모든 연결을 정리하고 이후 갱신이 오류를 내지 않는다",
			function()
				local world = buildWorld()
				world.boot()
				joinAs(world, "Military")
				world.player:SetAttribute(Names.Attr.SpawnAt, world.serverTime() + 10)
				world.player:SetAttribute(Names.Attr.SpawnPhase, "Dead")
				world.flush()
				expect(world.heartbeatCount()).toBe(1)
				local gui = world.gui()
				-- Destroying 신호만 보낸다(실제 Player:Destroy 는 PlayerGui 도 지우지만, 여기서는 컨트롤러가 직접 정리하는지 본다)
				world.player.Destroying:Fire()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.heartbeatCount()).toBe(0)
				-- 정리된 뒤에는 방송 구독도 Attribute 구독도 남지 않는다
				expect(world.clientEvents[COUNTS_CHANGED]:Count()).toBe(0)
				world.player:SetAttribute(Names.Attr.SpawnPhase, "Alive")
				world.flush()
				world.step(1)
				noProblems(world)
			end
		)

		t.test("응답을 기다리던 요청이 정리 뒤에 돌아와도 오류 없이 끝난다", function()
			local world = buildWorld()
			world.boot()
			world.server[SELECT] = function()
				return coroutine.yield(PENDING)
			end
			world.click(world.button("Military"))
			world.player:Destroy()
			world.respond(true, "Ok")
			expect(world.errors[1]).toBeNil()
			world.step(5) -- 지연된 '메시지 지우기' 예약도 정리 뒤에는 무시된다
			noProblems(world)
		end)
	end)
end
