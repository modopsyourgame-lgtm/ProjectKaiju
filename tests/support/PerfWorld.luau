--!nonstrict
-- 13단계 성능 측정(PerfService·PerfController) 시험용 가짜 세계(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-12-13.md §9.
-- 이 모듈은 PerfService·PerfController 구현에 기대지 않는다(가짜 Stats·가짜 서비스 카운터·가짜 폴더만 만든다).
--
-- ■ 서버: PerfWorld.newServer(opts) → ServiceWorld 세계(서비스 = PerfService + opts.services)
--     opts.serverLog = true        Config.Debug.Perf.ServerLog 를 켠다(기본 꺼짐 = 라이브 기본)
--     opts.config = { 섹션 = fn }   ServiceWorld 의 opts.config 와 같다(Perf·Debug 등. serverLog 와 합쳐진다)
--     opts.services = { ... }      PerfService 말고 로드할 서비스(기본 없음)
--     opts.overrides = { 이름 = 표 }  가짜 서비스(예: { CombatService = { getStats = function() return {...} end } }) — ServiceWorld 의 opts.overrides
--     opts.step = 1/60             가짜 시계 걸음(= Heartbeat dt, 초)
--     opts.stats = { PrimitivesCount, InstanceCount, MemoryMb, DataReceiveKbps }   가짜 Stats 초기값. world.stats 표를 직접 고쳐도 된다
--     opts.noStats = true          game:GetService("Stats") 가 없는 환경(실패 경로)
--   world.stats                    가짜 Stats(필드를 바꾸면 다음 읽기에 반영)
--   world.perf                     world.Services.PerfService
--   world.perfLines()              로그에서 "[PERF]" 줄만(print 출력, 순서대로)
--   world.perfWarnings()           경고 출력(warn)
--   world.heartbeatConnections()   RunService.Heartbeat 의 살아 있는 연결 수
--   world.boot()                   init + start (실패하면 error), 돌려주는 값 없음
--
-- ■ 클라이언트: PerfWorld.newClient(opts) → 컨트롤러 하나를 가짜 환경에서 돌리는 세계
--     opts.clientLog = true        Config.Debug.Perf.ClientLog 를 켠다(기본 꺼짐)
--     opts.touchOnly = true        모바일(TouchEnabled, 키보드·마우스 없음)
--     opts.config = fn(configTable)  Config 섹션 표(얼리지 않은 새 사본)를 고친다
--     opts.quality = "Low"         ctx.Controllers.QualityController 가짜(getLevel 만). 생략하면 컨트롤러 없음. opts.qualityFails = true 면 getLevel 이 error
--     opts.stats / opts.noStats    서버와 같다
--     opts.debris = { DebrisFx = 개수, ... }   Workspace 폴더와 그 자식 수
--   world.controller               PerfController 모듈
--   world.ctx                      { Config, Controllers }
--   world.step(초, 걸음?)           가짜 시계(os.clock)와 Heartbeat 를 걸음(기본 1/60초)마다 흘린다
--   world.logs                     { { level, message } } (Util/Log 가로채기)
--   world.perfLines()              "[PERF]" 줄만
--   world.heartbeatConnections()   Heartbeat 연결 수
--   world.boot()                   Init + Start

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local ServiceWorld = require("./ServiceWorld")

local PerfWorld = {}

local CONFIG_DIR = "src/shared/Config"
local DEFAULT_STEP = 1 / 60 -- 시험용 프레임 길이(게임 수치 아님)
local PERF_MARK = "[PERF]"

local function newStats(initial)
	local stats = {
		PrimitivesCount = 0,
		InstanceCount = 0,
		MemoryMb = 0,
		DataReceiveKbps = 0,
	}
	for key, value in initial or {} do
		stats[key] = value
	end
	function stats.GetTotalMemoryUsageMb(self)
		return self.MemoryMb
	end
	return stats
end

local function mergeConfigPatch(opts, section, patch)
	local patches = table.clone(opts.config or {})
	local previous = patches[section]
	patches[section] = function(value)
		if previous ~= nil then
			previous(value)
		end
		patch(value)
	end
	return patches
end

local function onlyPerfLines(lines)
	local out = {}
	for _, line in lines do
		if string.find(line, PERF_MARK, 1, true) ~= nil then
			table.insert(out, line)
		end
	end
	return out
end

----------------------------------------------------------------------
-- 서버
----------------------------------------------------------------------
function PerfWorld.newServer(opts)
	opts = opts or {}
	local config = opts.config
	if opts.serverLog then
		config = mergeConfigPatch(opts, "Debug", function(section)
			section.Perf.ServerLog = true
		end)
	end
	local services = { "PerfService" }
	for _, name in opts.services or {} do
		table.insert(services, name)
	end
	local world = ServiceWorld.new({
		services = services,
		scheduler = true,
		step = opts.step or DEFAULT_STEP,
		config = config,
		overrides = opts.overrides,
	})
	world.stats = newStats(opts.stats)
	if not opts.noStats then
		local original = world.game.GetService
		world.game.GetService = function(self, name)
			if name == "Stats" then
				return world.stats
			end
			return original(self, name)
		end
	end
	world.perf = world.Services.PerfService
	function world.perfLines()
		return onlyPerfLines(world.logs)
	end
	function world.perfWarnings()
		return world.warnings
	end
	function world.heartbeatConnections()
		return world.RunService.Heartbeat:Count()
	end
	function world.boot()
		local err = world.init()
		if err ~= nil then
			error(err, 2)
		end
		local startErr = world.start()
		if startErr ~= nil then
			error(startErr, 2)
		end
	end
	return world
end

----------------------------------------------------------------------
-- 클라이언트
----------------------------------------------------------------------
local function newSignal()
	local signal = { handlers = {} }
	function signal.Connect(self, fn)
		local connection = { Connected = true, fn = fn }
		function connection.Disconnect(conn)
			conn.Connected = false
		end
		table.insert(self.handlers, connection)
		return connection
	end
	function signal.Fire(self, ...)
		for _, connection in table.clone(self.handlers) do
			if connection.Connected then
				connection.fn(...)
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

local function loadConfig(patch)
	local config = {}
	for _, fileName in fs.readDir(CONFIG_DIR) do
		local section = string.match(fileName, "^(.+)%.luau$")
		if section ~= nil and section ~= "init" then
			local chunk = luau.load(fs.readFile(CONFIG_DIR .. "/" .. fileName), { environment = {} })
			config[section] = chunk()
		end
	end
	if patch ~= nil then
		patch(config)
	end
	return config
end

function PerfWorld.newClient(opts)
	opts = opts or {}
	local world = { logs = {} }
	local clock = 1000 -- 가짜 os.clock 시작점(임의)
	local heartbeat = newSignal()
	world.stats = newStats(opts.stats)

	world.config = loadConfig(function(config)
		if opts.clientLog then
			config.Debug.Perf.ClientLog = true
		end
		if opts.config ~= nil then
			opts.config(config)
		end
	end)

	-- Workspace: 잔해 폴더(자식 수만 있으면 된다)
	local folders = {}
	for name, count in opts.debris or {} do
		local children = {}
		for index = 1, count do
			children[index] = { Name = "Fx" .. index }
		end
		folders[name] = {
			Name = name,
			GetChildren = function()
				return children
			end,
		}
	end
	world.folders = folders
	local fakeWorkspace = {
		FindFirstChild = function(_self, name)
			return folders[name]
		end,
		GetServerTimeNow = function()
			return 5000 + (clock - 1000)
		end,
	}

	local uis = {
		TouchEnabled = opts.touchOnly == true,
		KeyboardEnabled = opts.touchOnly ~= true,
		MouseEnabled = opts.touchOnly ~= true,
	}
	local services = {
		RunService = { Heartbeat = heartbeat },
		UserInputService = uis,
		ReplicatedStorage = { __path = "RS" },
	}
	if not opts.noStats then
		services.Stats = world.stats
	end
	local fakeGame = {
		GetService = function(_self, name)
			local service = services[name]
			if service == nil then
				error("가짜 game:GetService 에 없는 서비스: " .. tostring(name), 2)
			end
			return service
		end,
	}

	local function node(path)
		return setmetatable({ __path = path }, {
			__index = function(_, key)
				if key == "WaitForChild" or key == "FindFirstChild" then
					return function(_self, name)
						return node(path .. "/" .. name)
					end
				end
				return nil
			end,
		})
	end
	services.ReplicatedStorage = node("RS")

	local registry = {}
	local makeEnv
	local function requireNode(requested)
		local path = requested.__path
		if registry[path] ~= nil then
			return registry[path]
		end
		local relative = string.match(path, "^RS/Shared/(.+)$")
		if relative == nil then
			error("알 수 없는 모듈: " .. tostring(path), 3)
		end
		local filePath = "src/shared/" .. relative .. ".luau"
		local chunk = luau.load(fs.readFile(filePath), { debugName = "@" .. filePath, environment = makeEnv(path) })
		registry[path] = chunk()
		return registry[path]
	end

	local fakeOs = setmetatable({
		clock = function()
			return clock
		end,
	}, { __index = os })

	function makeEnv(path)
		return {
			game = fakeGame,
			workspace = fakeWorkspace,
			script = node(path),
			require = requireNode,
			os = fakeOs,
			typeof = type,
			warn = function(...)
				table.insert(world.logs, { level = "Warn", message = table.concat({ ... }, " ") })
			end,
		}
	end

	local Log = requireNode(node("RS/Shared/Util/Log"))
	Log.setLevel("Debug")
	Log.setSink(function(level, message)
		table.insert(world.logs, { level = level, message = message })
	end)

	local controllerSource = "src/client/Controllers/PerfController.luau"
	world.controller = luau.load(
		fs.readFile(controllerSource),
		{ debugName = "@" .. controllerSource, environment = makeEnv("Client/PerfController") }
	)()

	local controllers = {}
	if opts.quality ~= nil or opts.qualityFails then
		controllers.QualityController = {
			getLevel = function()
				if opts.qualityFails then
					error("getLevel 실패")
				end
				return opts.quality
			end,
		}
	end
	world.ctx = { Config = world.config, Controllers = controllers }

	function world.step(seconds, frame)
		local dt = frame or DEFAULT_STEP
		local remaining = seconds
		while remaining > 1e-9 do
			local slice = math.min(dt, remaining)
			remaining -= slice
			clock += slice
			heartbeat:Fire(slice)
		end
	end
	function world.perfLines()
		local messages = {}
		for _, entry in world.logs do
			table.insert(messages, entry.message)
		end
		return onlyPerfLines(messages)
	end
	function world.messages(level)
		local out = {}
		for _, entry in world.logs do
			if level == nil or entry.level == level then
				table.insert(out, entry.message)
			end
		end
		return out
	end
	function world.heartbeatConnections()
		return heartbeat:Count()
	end
	function world.boot()
		world.controller.Init(world.ctx)
		world.controller.Start(world.ctx)
	end
	return world
end

return PerfWorld
