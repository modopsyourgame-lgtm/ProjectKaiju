--!nonstrict
-- 3b단계 서버 연결부 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 MapService·SpawnService 사본이 "잡히는지" 확인한다.
-- 순수 모듈은 tests/support/Mutate 로 바로 불러지지만 서비스는 Roblox 연결부라서, 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다
-- (나머지 서비스·순수 모듈은 원본). 각 변이체마다 같은 검사 묶음을 원본과 변이체에 적용해 원본은 전부 통과하고, 변이체는 지정한 검사 이름에서 실패해야 한다.
--   변이 1  공급자를 등록하기 전에 임시 패드를 지운다(허공 스폰, D-025)          → "임시 패드는 공급자를 다 등록한 뒤에 지운다"
--   변이 2  게이트를 속성·공급자가 정해지기 전(Finish 시작)에 연다               → "게이트는 MapReady 가 정해진 뒤 마지막에 열린다"
--   변이 3  tryBegin 의 게이트 검사를 지운다                                      → "게이트가 닫혀 있으면 진영을 골라도 스폰하지 않는다"
--   변이 4  실패 경로가 게이트를 열지 않는다(게임이 영원히 멈춘다)                → "실패하면 게이트가 열린다"
--   변이 5  releaseSpawns 가 다음 Heartbeat 에 곧바로 처리하게 하는 줄을 지운다    → "열리면 다음 Heartbeat 에 곧바로 처리한다"
--   변이 6  양보 직후 실행 토큰 확인을 지운다(워치독 뒤 낡은 파이프라인이 계속 일한다) → "워치독 뒤 낡은 파이프라인은 다음 연산을 시작하지 않는다"
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local expect = t.expect

	local MAP_SERVICE = "src/server/Services/MapService.luau"
	local SPAWN_SERVICE = "src/server/Services/SpawnService.luau"

	----------------------------------------------------------------------
	-- 변이 가능한 가짜 세계(mapservice_failure_sim.spec 과 같은 가정: 작은 가짜 지형 연산 + Lune 에서 한 번 만든 진짜 계획의 복사본)
	----------------------------------------------------------------------
	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for key, child in value do
			copy[key] = deepCopy(child)
		end
		return copy
	end

	local cachedPlan = nil
	local function sourceOf(path, edits)
		local source = t.readFile(path)
		for _, edit in edits or {} do
			source = Mutate.source(source, edit[1], edit[2])
		end
		return source
	end

	-- variant = { MapService = { {찾을 문자열, 바꿀 문자열}, ... }, SpawnService = { ... } } (없으면 원본). opts.terrain = FakeTerrain 옵션, opts.timeout = 워치독 초
	local function newWorld(variant, opts)
		variant, opts = variant or {}, opts or {}
		if cachedPlan == nil then
			local Kit = require("../../support/MapKit")
			local TestConfig = require("../../support/MapTestConfig")
			cachedPlan = require("../../../src/shared/Logic/MapPlan").build(TestConfig.fast(), { Kit = Kit })
		end
		local world = ServiceWorld.new({
			services = { "FactionService" },
			scheduler = true,
			terrain = opts.terrain,
			config = {
				Debug = function(section)
					section.MapSkipInstances = true -- 시간을 아끼려고 인스턴스 단계는 건너뛴다(이 스펙의 변이와 상관없다)
				end,
				MapBuild = function(section)
					if opts.timeout ~= nil then
						section.Run.TimeoutSeconds = opts.timeout
					end
				end,
			},
		})
		local spawn = world.runSource(sourceOf(SPAWN_SERVICE, variant.SpawnService), world.servicesFolder)
		local map = world.runSource(sourceOf(MAP_SERVICE, variant.MapService), world.servicesFolder)
		world.spawn, world.map = spawn, map
		world.Services.SpawnService, world.Services.MapService = spawn, map
		world.ctx.Services.SpawnService, world.ctx.Services.MapService = spawn, map

		local Log = world.load("Shared/Util/Log")
		Log.setSink(function() end)
		local TerrainPlan = world.load("Shared/Logic/TerrainPlan")
		TerrainPlan.build = function(_tcfg, plan, _kit, step)
			step()
			local ops = {
				{
					Kind = "Block",
					Phase = "Base",
					Role = TerrainPlan.Role.Land,
					Min = { x = 0, y = -60, z = 0 },
					Max = { x = 16, y = -20, z = 16 },
				},
				{
					Kind = "Block",
					Phase = "Base",
					Role = TerrainPlan.Role.Land,
					Min = { x = 16, y = -60, z = 0 },
					Max = { x = 32, y = -20, z = 16 },
				},
			}
			return { PlanHash = plan.Hash, VoxelSize = 4, Bottom = -60, SurfaceBottom = -20, Ops = ops, Stats = {} }
		end
		world.load("Shared/Logic/MapPlan").build = function(_cfg, planOpts)
			planOpts.Progress("가짜 단계")
			planOpts.Yield()
			return deepCopy(cachedPlan)
		end

		-- 사건 기록(공급자 등록·패드 제거·게이트 열기·MapReady)
		world.events = {}
		local function record(name)
			table.insert(world.events, { name = name, held = spawn.isSpawnHeld() })
		end
		local register, remove, release = spawn.registerSpawnProvider, spawn.removeTempPads, spawn.releaseSpawns
		spawn.registerSpawnProvider = function(faction, fn)
			record("provider:" .. faction)
			return register(faction, fn)
		end
		spawn.removeTempPads = function()
			record("removeTempPads")
			remove()
		end
		spawn.releaseSpawns = function(key)
			record("release")
			release(key)
		end
		local setAttribute = world.workspace.SetAttribute
		world.workspace.SetAttribute = function(self, name, value)
			if name == "MapReady" and value == true then
				record("attr:MapReady")
			end
			setAttribute(self, name, value)
		end
		world.fired = {}
		map.Ready:Connect(function(ok)
			table.insert(world.fired, ok)
		end)

		-- 부트스트랩과 같은 순서: FactionService → SpawnService → MapService 의 Init, 그리고 Start 는 서비스마다 별도 스레드
		function world.boot(startMap)
			expect(world.init()).toBeNil()
			spawn.Init(world.ctx)
			if startMap ~= false then
				map.Init(world.ctx) -- 맵 서비스 없이 스폰 게이트만 시험할 때(false)는 MapService 를 쓰지 않는다
			end
			world.task.spawn(function()
				spawn.Start(world.ctx)
			end)
			if startMap ~= false then
				world.task.spawn(function()
					map.Start(world.ctx)
				end)
			end
		end
		return world
	end

	local function runUntilFired(world, limit)
		local waited = 0
		while #world.fired < 1 and waited < (limit or 900) do
			world.advance(0.25)
			waited += 0.25
		end
	end

	local function indexOf(world, name)
		for index, event in world.events do
			if event.name == name then
				return index
			end
		end
		return nil
	end

	-- 가짜 플레이어(spawngate_sim.spec 과 같다)
	local function addPlayer(world, name)
		local player = world.newInstance("Player", name)
		world.nextUserId += 1
		player.UserId = world.nextUserId
		player.CharacterAdded = world.newSignal()
		player.loadCalls = 0
		player.RequestStreamAroundAsync = function()
			world.task.wait(0.2)
		end
		player.LoadCharacterAsync = function(self)
			self.loadCalls += 1
			world.task.wait(0.5)
			local character = world.newInstance("Model", self.Name)
			local humanoid = world.newInstance("Humanoid", "Humanoid")
			humanoid.Died = world.newSignal()
			humanoid.Health = 100
			humanoid.Parent = character
			local root = world.newInstance("Part", "HumanoidRootPart")
			root.Parent = character
			character.PrimaryPart = root
			character.AncestryChanged = world.newSignal()
			character.Parent = world.workspace
			self.Character = character
			self.CharacterAdded:Fire(character)
		end
		player.Parent = world.Players
		world.Players.PlayerAdded:Fire(player)
		return player
	end

	----------------------------------------------------------------------
	-- 검사 묶음: { 이름, function(variant) → boolean }
	----------------------------------------------------------------------
	local NAME_PADS = "임시 패드는 공급자를 다 등록한 뒤에 지운다"
	local NAME_GATE_LAST = "게이트는 MapReady 가 정해진 뒤 마지막에 열린다"
	local NAME_TRYBEGIN = "게이트가 닫혀 있으면 진영을 골라도 스폰하지 않는다"
	local NAME_FAIL_OPENS = "실패하면 게이트가 열린다"
	local NAME_NEXT_HEARTBEAT = "열리면 다음 Heartbeat 에 곧바로 처리한다"
	local NAME_STALE = "워치독 뒤 낡은 파이프라인은 다음 연산을 시작하지 않는다"

	local checks = {
		{
			NAME_PADS,
			function(variant)
				local world = newWorld(variant)
				world.boot()
				runUntilFired(world)
				local lastProvider = 0
				local providers = 0
				for index, event in world.events do
					if string.sub(event.name, 1, 9) == "provider:" then
						lastProvider = index
						providers += 1
					end
				end
				local pads = indexOf(world, "removeTempPads")
				return world.fired[1] == true and providers == 3 and pads ~= nil and pads > lastProvider
			end,
		},
		{
			NAME_GATE_LAST,
			function(variant)
				local world = newWorld(variant)
				world.boot()
				runUntilFired(world)
				local release, ready = indexOf(world, "release"), indexOf(world, "attr:MapReady")
				if world.fired[1] ~= true or release == nil or ready == nil or release < ready then
					return false
				end
				for index = 1, release - 1 do
					if not world.events[index].held then
						return false -- 열기 전에는 계속 닫혀 있어야 한다
					end
				end
				return true
			end,
		},
		{
			NAME_TRYBEGIN,
			function(variant)
				local world = newWorld(variant)
				world.boot(false) -- 맵 파이프라인 없이 게이트만 닫는다
				world.spawn.holdSpawns("시험")
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				world.advance(3)
				return player:GetAttribute("SpawnPhase") == "Joining"
					and player.loadCalls == 0
					and player.Character == nil
			end,
		},
		{
			NAME_FAIL_OPENS,
			function(variant)
				local world = newWorld(variant)
				world.load("Shared/Logic/MapPlan").build = function()
					error("주입된 계획 오류")
				end
				world.boot()
				runUntilFired(world)
				return world.fired[1] == false
					and world.spawn.isSpawnHeld() == false
					and world.workspace:GetAttribute("MapFailed") == "Plan"
			end,
		},
		{
			NAME_NEXT_HEARTBEAT,
			function(variant)
				local world = newWorld(variant)
				world.boot(false)
				world.spawn.holdSpawns("시험")
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				world.advance(2)
				world.spawn.releaseSpawns("시험")
				world.heartbeat(0.01) -- 폴링 간격(0.25초)보다 훨씬 짧다
				return player:GetAttribute("SpawnPhase") == "Spawning"
			end,
		},
		{
			NAME_STALE,
			function(variant)
				-- 첫 FillBlock(호출 2)이 5000초 걸리는 Terrain + 제한 시간 30초
				local world = newWorld(variant, {
					timeout = 30,
					terrain = {
						Delay = function(_kind, index)
							return if index == 2 then 5000 else 0
						end,
						DelayMode = "Yield",
					},
				})
				world.boot()
				runUntilFired(world)
				local events, calls = #world.events, #world.terrain.Calls
				world.advance(6000)
				return world.fired[1] == false
					and #world.fired == 1
					and #world.events == events -- 공급자 등록·패드 제거·MapReady 가 없다
					and #world.terrain.Calls == calls -- 다음 연산을 시작하지 않았다
					and world.workspace:GetAttribute("MapReady") == false
			end,
		},
	}

	-- 원본은 전부 통과(이 검사들이 옳다는 보증)
	t.describe("원본: 검사 묶음이 모두 통과한다", function()
		for _, check in checks do
			t.test(check[1], function()
				expect(check[2](nil)).toBe(true)
			end)
		end
	end)

	-- 변이체는 지정한 검사에서 실패한다(오류도 실패)
	local function expectCaught(variant, checkName)
		-- 바꿀 문자열이 소스에 정확히 한 번 있는지 먼저 확인한다(없으면 pcall 안의 오류가 "잡혔다"로 오인되는 것을 막는다)
		sourceOf(MAP_SERVICE, variant.MapService)
		sourceOf(SPAWN_SERVICE, variant.SpawnService)
		for _, check in checks do
			if check[1] == checkName then
				local ok, result = pcall(check[2], variant)
				expect(ok and result == true).toBe(false)
				return
			end
		end
		error("검사 이름을 찾지 못했다: " .. checkName)
	end

	t.describe("변이 1: 공급자를 등록하기 전에 임시 패드를 지운다", function()
		t.test("'" .. NAME_PADS .. "' 검사에서 잡힌다", function()
			expectCaught({
				MapService = {
					{
						"	for _, faction in FactionsData.List do\n		table.insert(providerRemovers, spawnService.registerSpawnProvider(faction, makeProvider(faction)))\n	end\n	spawnService.removeTempPads()\n",
						"	spawnService.removeTempPads()\n	for _, faction in FactionsData.List do\n		table.insert(providerRemovers, spawnService.registerSpawnProvider(faction, makeProvider(faction)))\n	end\n",
					},
				},
			}, NAME_PADS)
		end)
	end)

	t.describe("변이 2: 게이트를 Finish 시작에 연다(속성·공급자 전)", function()
		t.test("'" .. NAME_GATE_LAST .. "' 검사에서 잡힌다", function()
			expectCaught({
				MapService = {
					{
						'	setPhase("Finish")\n',
						'	setPhase("Finish")\n	spawnService.releaseSpawns(runConfig.SpawnGateKey)\n',
					},
				},
			}, NAME_GATE_LAST)
		end)
	end)

	t.describe("변이 3: tryBegin 의 게이트 검사를 지운다", function()
		t.test("'" .. NAME_TRYBEGIN .. "' 검사에서 잡힌다", function()
			expectCaught({
				SpawnService = {
					{
						"	if next(spawnHolds) ~= nil then\n		return\n	end\n	local faction = record.State.Faction",
						"	local faction = record.State.Faction",
					},
				},
			}, NAME_TRYBEGIN)
		end)
	end)

	t.describe("변이 4: 실패 경로가 게이트를 열지 않는다", function()
		t.test("'" .. NAME_FAIL_OPENS .. "' 검사에서 잡힌다", function()
			expectCaught({
				MapService = {
					{
						"	spawnService.releaseSpawns(Config.MapBuild.Run.SpawnGateKey) -- 게임이 멈추지 않게 연다(임시 패드가 남아 있다)\n",
						"",
					},
				},
			}, NAME_FAIL_OPENS)
		end)
	end)

	t.describe("변이 5: releaseSpawns 가 폴링 간격을 건너뛰지 않는다", function()
		t.test("'" .. NAME_NEXT_HEARTBEAT .. "' 검사에서 잡힌다", function()
			expectCaught({
				SpawnService = {
					{ "		pollElapsed = Config.Spawn.PollInterval\n", "" },
				},
			}, NAME_NEXT_HEARTBEAT)
		end)
	end)

	t.describe("변이 6: 양보 직후 실행 토큰 확인을 지운다", function()
		t.test("'" .. NAME_STALE .. "' 검사에서 잡힌다", function()
			expectCaught({
				MapService = {
					{
						"checkRun(run) -- 양보 직후: 그 사이 실패 처리·재시작이 있었다면 조용히 끝낸다",
						"",
					},
				},
			}, NAME_STALE)
		end)
	end)
end
