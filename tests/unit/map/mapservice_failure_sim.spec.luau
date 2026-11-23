--!nonstrict
-- MapService 실패·워치독·멱등 시뮬레이션 스펙(3b, D-070, 계약 stage-3b §3.6 "실행 토큰"·§9). 정상 흐름은 mapservice_sim.spec 이 본다.
-- 실제 MapService·MapBuilder·TerrainWriter·SpawnService 를 ServiceWorld 의 가짜 세계에서 그대로 돌리고, 단계마다 오류를 주입한다
-- (순수 모듈 함수 교체 / FakeTerrain 의 Fail·Delay 주입 / 공급자 등록 함수 교체). 속도를 위해 TerrainPlan 은 작은 가짜 연산 목록, 계획은 Lune 에서 한 번 만든
-- 진짜 계획의 복사본을 쓴다(mapservice_sim.spec 머리말 참고). 이 파일의 도우미는 그 스펙과 같은 모양이다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local FACTIONS = { "Monster", "Military", "Civilian" }

	----------------------------------------------------------------------
	-- 도우미(mapservice_sim.spec 과 같은 모양)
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
	local function stubPlan(world)
		if cachedPlan == nil then -- Lune 의 require 는 스레드를 양보할 수 있어서 가짜 세계의 스레드 밖(시험 본문)에서 만든다
			local Kit = require("../../support/MapKit")
			local TestConfig = require("../../support/MapTestConfig")
			cachedPlan = require("../../../src/shared/Logic/MapPlan").build(TestConfig.fast(), { Kit = Kit })
		end
		world.load("Shared/Logic/MapPlan").build = function(_cfg, opts)
			opts.Progress("가짜 단계")
			opts.Yield()
			return deepCopy(cachedPlan)
		end
	end

	local function stubTerrain(world)
		local TerrainPlan = world.load("Shared/Logic/TerrainPlan")
		local Role, Phase = TerrainPlan.Role, TerrainPlan.Phase
		local ops = {}
		for index = 1, 4 do
			local x = (index - 1) * 16
			table.insert(ops, {
				Kind = "Block",
				Phase = Phase.Base,
				Role = Role.Land,
				Min = { x = x, y = -60, z = 0 },
				Max = { x = x + 16, y = -20, z = 16 },
			})
		end
		table.insert(ops, {
			Kind = "Voxels",
			Phase = Phase.Edge,
			Min = { x = 0, y = -20, z = 32 },
			Dims = { nx = 2, ny = 2, nz = 2 },
		})
		TerrainPlan.build = function(_tcfg, plan, _kit, step)
			if step ~= nil then
				step()
			end
			return { PlanHash = plan.Hash, VoxelSize = 4, Bottom = -60, SurfaceBottom = -20, Ops = ops, Stats = {} }
		end
		TerrainPlan.chunkData = function(_tcfg, _plan, _kit, op)
			local count = op.Dims.nx * op.Dims.ny * op.Dims.nz
			return { Mat = string.rep(string.char(Role.Land), count), Occ = string.rep("\255", count) }
		end
		world.stubOps = ops
	end

	local function hookEvents(world)
		local spawn = world.spawn
		world.events = {}
		local function record(name)
			table.insert(world.events, name)
		end
		local register, remove, release = spawn.registerSpawnProvider, spawn.removeTempPads, spawn.releaseSpawns
		spawn.registerSpawnProvider = function(faction, fn)
			record("provider:" .. faction)
			local unregister = register(faction, fn)
			return function()
				record("unregister:" .. faction)
				unregister()
			end
		end
		spawn.removeTempPads = function()
			record("removeTempPads")
			remove()
		end
		spawn.releaseSpawns = function(key)
			record("release:" .. key)
			release(key)
		end
		local setAttribute = world.workspace.SetAttribute
		world.workspace.SetAttribute = function(self, name, value)
			if name == "MapPlanHash" and value ~= nil then
				record("attr:MapPlanHash")
			elseif name == "MapReady" and value == true then
				record("attr:MapReady")
			end
			setAttribute(self, name, value)
		end
		world.fired = {}
		world.map.Ready:Connect(function(ok)
			table.insert(world.fired, ok)
		end)
	end

	-- opts: config = { [섹션] = function(section) }, terrain = FakeTerrain 옵션, instances = true 면 인스턴스 단계도 돌린다(기본은 건너뛴다)
	local function newMapWorld(opts)
		opts = opts or {}
		local config = {
			Map = function(map)
				map.Raster.CellSize = 100 -- 임시값(시험용: MapTestConfig.fast 와 같다)
				map.Roads.CellSize = 200
				map.Cities.BlockSize = 400
				map.Forest.ClusterCount = 40
			end,
		}
		for section, mutate in opts.config or {} do
			config[section] = mutate
		end
		-- D-407: 배포 기본은 "구운 지형이 맞으면 건너뛴다"(true)지만, 이 스펙의 기본은 "항상 다시 만든다"다(멱등·재시작 시험이 그렇게 센다). 켜는 시험은 skipWorld 가 직접 켠다.
		local userMapBuild = config.MapBuild
		config.MapBuild = function(section)
			section.Run.SkipTerrainIfHashMatches = false
			if userMapBuild ~= nil then
				userMapBuild(section)
			end
		end
		local userDebug = config.Debug
		config.Debug = function(section)
			section.MapSkipInstances = opts.instances ~= true
			if userDebug ~= nil then
				userDebug(section)
			end
		end
		local world = ServiceWorld.new({
			services = { "FactionService", "SpawnService", "MapService" },
			scheduler = true,
			config = config,
			terrain = opts.terrain,
		})
		world.spawn, world.map = world.Services.SpawnService, world.Services.MapService
		local Log = world.load("Shared/Util/Log")
		world.logLines = {}
		Log.setSink(function(level, message)
			table.insert(world.logLines, { level = level, message = message })
		end)
		stubTerrain(world)
		stubPlan(world)
		hookEvents(world)
		return world
	end

	-- 시간을 흘려 Ready 가 count 번 나올 때까지(또는 limit 초) 기다린다
	local function advanceUntilFired(world, count, limit)
		local waited = 0
		while #world.fired < count and waited < (limit or 900) do
			world.advance(0.25)
			waited += 0.25
		end
	end

	local function run(world)
		expect(world.init()).toBeNil()
		world.start()
		advanceUntilFired(world, 1)
	end

	-- 다시 Start 한다(멱등 재실행)
	local function startAgain(world)
		world.task.spawn(function()
			world.map.Start(world.ctx)
		end)
	end

	local function eventCount(world, name)
		local count = 0
		for _, event in world.events do
			if event == name then
				count += 1
			end
		end
		return count
	end

	local function activeProviders(world)
		local active = 0
		for _, faction in FACTIONS do
			active += eventCount(world, "provider:" .. faction) - eventCount(world, "unregister:" .. faction)
		end
		return active
	end

	local function errorLine(world, substring)
		for _, line in world.logLines do
			if line.level == "Error" and string.find(line.message, substring, 1, true) ~= nil then
				return line.message
			end
		end
		return nil
	end

	local function folderPaths(root)
		local paths = {}
		local function walk(instance, prefix)
			for _, child in instance:GetChildren() do
				local path = prefix .. "/" .. child.Name
				table.insert(paths, path)
				walk(child, path)
			end
		end
		if root ~= nil then
			walk(root, root.Name)
		end
		table.sort(paths)
		return paths
	end

	-- 실패 종료의 공통 계약: MapFailed·임시 패드 유지·공급자 미등록·게이트 열림·Ready(false)
	local function expectFailed(world, phase)
		expect(world.fired).toEqual({ false })
		expect(world.workspace:GetAttribute("MapFailed")).toBe(phase)
		expect(world.workspace:GetAttribute("MapReady")).toBe(false)
		expect(world.workspace:GetAttribute("MapProgress")).toBe(1)
		expect(world.map.isReady()).toBe(false)
		expect(world.map.hasFailed()).toBe(true)
		expect(world.spawn.isSpawnHeld()).toBe(false) -- 게임이 멈추지 않게 게이트를 연다
		expect(world.workspace:FindFirstChild("SpawnPads")).never.toBeNil() -- 임시 패드 유지
		expect(eventCount(world, "removeTempPads")).toBe(0)
		expect(activeProviders(world)).toBe(0) -- 공급자는 등록하지 않았거나 해제했다
		expect(eventCount(world, "attr:MapReady")).toBe(0)
		expect(world.workspace:GetAttribute("MapPlanHash")).toBeNil()
		expect(errorLine(world, phase)).never.toBeNil()
		expect(world.taskErrors).toEqual({})
	end

	----------------------------------------------------------------------
	-- 단계별 오류 주입
	----------------------------------------------------------------------
	t.describe(
		"실패: 어느 단계든 MapFailed·패드 유지·공급자 미등록·게이트 열림·Ready(false)",
		function()
			t.test(
				"Plan: 계획 생성이 오류면 계획도 없고 지형·인스턴스는 시작하지 않는다",
				function()
					local world = newMapWorld()
					world.load("Shared/Logic/MapPlan").build = function()
						error("주입된 계획 오류")
					end
					run(world)
					expectFailed(world, "Plan")
					expect(world.map.getPlan()).toBeNil()
					expect(#world.terrain.Calls).toBe(0)
					expect(errorLine(world, "주입된 계획 오류")).never.toBeNil()
				end
			)

			t.test(
				"Terrain: 연산 하나가 실패하면 어느 연산인지 로그에 남고 인스턴스는 만들지 않는다(계획은 남는다)",
				function()
					local world =
						newMapWorld({ instances = true, terrain = { Fail = { [3] = "주입된 지형 오류" } } }) -- 호출 3 = 두 번째 연산
					run(world)
					expectFailed(world, "Terrain")
					expect(world.map.getPlan()).never.toBeNil()
					local message = errorLine(world, "주입된 지형 오류")
					expect(message).never.toBeNil()
					expect(string.find(message, "연산 2/5", 1, true) ~= nil).toBe(true)
					expect(world.workspace:FindFirstChild("Map")).toBeNil()
					expect(world.terrain:Count("FillBlock")).toBe(1) -- 첫 연산은 이미 적용됐다: 지우지 않는다
				end
			)

			t.test("Terrain: Clear 가 실패해도 Terrain 단계 실패다", function()
				local world = newMapWorld({ terrain = { Fail = { [1] = "주입된 Clear 오류" } } })
				run(world)
				expectFailed(world, "Terrain")
				expect(errorLine(world, "Terrain:Clear")).never.toBeNil()
			end)

			t.test(
				"Terrain: 지형 연산 계획(TerrainPlan.build)이 오류여도 Terrain 단계 실패다",
				function()
					local world = newMapWorld()
					world.load("Shared/Logic/TerrainPlan").build = function()
						error("주입된 지형 계획 오류")
					end
					run(world)
					expectFailed(world, "Terrain")
					expect(#world.terrain.Calls).toBe(0)
				end
			)

			t.test(
				"Instances: 도중에 파트 생성이 실패하면 이미 만든 지형·인스턴스는 지우지 않는다",
				function()
					local world = newMapWorld({ instances = true })
					local Placeholder = world.load("Shared/Util/Placeholder")
					local buildPart = Placeholder.buildPart
					local calls = 0
					Placeholder.buildPart = function(...)
						calls += 1
						if calls == 50 then
							error("주입된 파트 오류")
						end
						return buildPart(...)
					end
					run(world)
					expectFailed(world, "Instances")
					expect(world.terrain.ClearCount).toBe(1)
					expect(world.terrain:Count("FillBlock")).toBe(4) -- 지형은 그대로
					local parts = 0
					for _, descendant in world.workspace:FindFirstChild("Map"):GetDescendants() do
						if descendant.ClassName == "Part" then
							parts += 1
						end
					end
					expect(parts).toBe(49) -- 실패 전까지 만든 것은 남는다
					expect(errorLine(world, "주입된 파트 오류")).never.toBeNil()
				end
			)

			t.test(
				"Instances: 인스턴스 계획(MapBuildPlan.build)이 오류여도 Instances 단계 실패다",
				function()
					local world = newMapWorld({ instances = true })
					world.load("Shared/Logic/MapBuildPlan").build = function()
						error("주입된 인스턴스 계획 오류")
					end
					run(world)
					expectFailed(world, "Instances")
					expect(world.terrain:Count("FillBlock")).toBe(4)
				end
			)

			t.test(
				"Finish: 공급자 등록이 도중에 실패하면 이미 등록한 공급자를 해제하고 패드는 지우지 않는다",
				function()
					local world = newMapWorld()
					local register = world.spawn.registerSpawnProvider
					world.spawn.registerSpawnProvider = function(faction, fn)
						if faction == "Civilian" then
							error("주입된 등록 오류")
						end
						return register(faction, fn)
					end
					run(world)
					expectFailed(world, "Finish")
					expect(eventCount(world, "provider:Monster")).toBe(1)
					expect(eventCount(world, "unregister:Monster")).toBe(1)
					expect(eventCount(world, "unregister:Military")).toBe(1)
				end
			)

			t.test("실패 뒤에 다시 Start 하면 MapFailed 가 지워지고 정상 완료된다", function()
				local world = newMapWorld()
				local MapPlan = world.load("Shared/Logic/MapPlan")
				local build = MapPlan.build
				local broken = true
				MapPlan.build = function(...)
					if broken then
						error("주입된 계획 오류")
					end
					return build(...)
				end
				run(world)
				expectFailed(world, "Plan")
				broken = false
				startAgain(world)
				expect(world.spawn.isSpawnHeld()).toBe(true) -- 다시 시작하면 게이트를 다시 닫는다
				expect(world.workspace:GetAttribute("MapFailed")).toBeNil()
				advanceUntilFired(world, 2)
				expect(world.fired).toEqual({ false, true })
				expect(world.map.isReady()).toBe(true)
				expect(world.map.hasFailed()).toBe(false)
				expect(world.workspace:GetAttribute("MapFailed")).toBeNil()
				expect(activeProviders(world)).toBe(3)
				expect(world.workspace:FindFirstChild("SpawnPads")).toBeNil()
				expect(world.spawn.isSpawnHeld()).toBe(false)
			end)
		end
	)

	t.test("SpawnService 없이 Init 하면 무엇이 필요한지 알려 주며 실패한다", function()
		local world = ServiceWorld.new({ services = { "FactionService", "MapService" }, scheduler = true })
		local err = world.init()
		expect(err ~= nil and string.find(err, "SpawnService", 1, true) ~= nil).toBe(true)
	end)

	----------------------------------------------------------------------
	-- 실패 뒤 스폰: 지형이 이미 있어도 임시 패드 위로 스폰해 지형 속에 끼지 않는다(3b 리뷰 지적)
	----------------------------------------------------------------------
	-- 스폰할 수 있는 가짜 플레이어(spawngate_sim 의 가짜와 같은 가정: LoadCharacterAsync 가 0.5초 뒤 Humanoid 가 있는 Model 을 붙인다)
	local function addSpawnablePlayer(world, name)
		local player = world.newInstance("Player", name)
		world.nextUserId += 1
		player.UserId = world.nextUserId
		player.CharacterAdded = world.newSignal()
		player.RequestStreamAroundAsync = function()
			world.task.wait(0.2)
		end
		player.LoadCharacterAsync = function(self)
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

	-- 실패한 세계에서 세 진영이 모두 스폰해 본 캐릭터 루트의 y 가 지면 윗면 이상인지(= 지형 속이 아닌지) 확인한다
	local function expectSpawnsAboveGround(world)
		local groundY = world.Config.Map.GroundY
		for _, faction in FACTIONS do
			local player = addSpawnablePlayer(world, "P_" .. faction)
			world.select(player, faction)
			world.advance(3)
			expect(player:GetAttribute("SpawnPhase")).toBe("Alive")
			expect(player.Character.PrimaryPart.Position.Y >= groundY).toBe(true)
		end
		expect(world.taskErrors).toEqual({})
	end

	t.describe("실패 뒤 스폰: 지형이 이미 만들어졌어도 임시 패드 위에서 스폰한다", function()
		t.test("Terrain 성공 후 Instances 실패: 스폰 y 가 지면 윗면(GroundY) 이상이다", function()
			local world = newMapWorld({ instances = true })
			world.load("Shared/Logic/MapBuildPlan").build = function()
				error("주입된 인스턴스 계획 오류")
			end
			run(world)
			expectFailed(world, "Instances")
			expect(world.terrain:Count("FillBlock")).toBe(4) -- 지형은 이미 있다
			expectSpawnsAboveGround(world)
		end)

		t.test("Terrain 성공 후 Finish 실패: 스폰 y 가 지면 윗면(GroundY) 이상이다", function()
			local world = newMapWorld()
			local register = world.spawn.registerSpawnProvider
			world.spawn.registerSpawnProvider = function(faction, fn)
				if faction == "Civilian" then
					error("주입된 등록 오류")
				end
				return register(faction, fn)
			end
			run(world)
			expectFailed(world, "Finish")
			expectSpawnsAboveGround(world)
		end)
	end)

	----------------------------------------------------------------------
	-- 워치독
	----------------------------------------------------------------------
	t.describe(
		"워치독: 제한 시간을 넘기면 실패 처리하고, 늦게 끝나는 낡은 파이프라인은 아무것도 하지 않는다",
		function()
			local function hungWorld()
				-- 두 번째 호출(첫 FillBlock)이 5000 초 걸리는 Terrain(DelayMode Yield = 호출 스레드를 멈춘다) + 제한 시간 30초
				return newMapWorld({
					terrain = {
						Delay = function(_kind, index)
							return if index == 2 then 5000 else 0
						end,
						DelayMode = "Yield",
					},
					config = {
						MapBuild = function(section)
							section.Run.TimeoutSeconds = 30 -- 임시값(시험용)
						end,
					},
				})
			end

			t.test(
				"제한 시간 뒤 Timeout 으로 실패한다(패드 유지·공급자 없음·게이트 열림·Ready(false) 한 번)",
				function()
					local world = hungWorld()
					run(world)
					expectFailed(world, "Timeout")
					expect(world.map.getPlan()).never.toBeNil()
				end
			)

			t.test("제한 시간 전에는 실패 처리하지 않는다", function()
				local world = hungWorld()
				expect(world.init()).toBeNil()
				world.start()
				world.advance(29)
				expect(world.fired).toEqual({})
				expect(world.workspace:GetAttribute("MapFailed")).toBeNil()
				expect(world.spawn.isSpawnHeld()).toBe(true)
				world.advance(2)
				expect(world.fired).toEqual({ false })
			end)

			t.test(
				"실패 뒤 멈췄던 호출이 끝나도 Attribute·공급자·패드·게이트·Ready 에 아무것도 하지 않는다",
				function()
					local world = hungWorld()
					run(world)
					local events, firedCount, callCount = #world.events, #world.fired, #world.terrain.Calls
					world.advance(6000) -- 멈췄던 Terrain 호출(5000초)이 끝나고 낡은 파이프라인이 깨어난다
					expect(#world.events).toBe(events) -- 공급자 등록·패드 제거·MapReady·게이트 열기 사건이 더 없다
					expect(#world.fired).toBe(firedCount)
					expect(world.workspace:GetAttribute("MapFailed")).toBe("Timeout")
					expect(world.workspace:GetAttribute("MapReady")).toBe(false)
					expect(world.map.isReady()).toBe(false)
					expect(world.workspace:FindFirstChild("SpawnPads")).never.toBeNil()
					expect(#world.terrain.Calls).toBe(callCount) -- 깨어나서 다음 연산을 시작하지 않고 끝난다
					expect(world.taskErrors).toEqual({}) -- 조용히 끝난다(오류가 아니다)
					expect(world.waiting()).toBe(0)
				end
			)

			t.test(
				"실패 뒤 다시 Start 하면 정상 완료되고, 그 뒤 낡은 파이프라인이 깨어나도 영향이 없다",
				function()
					local world = hungWorld()
					run(world)
					world.terrain.Options.Delay = nil -- 이제 빠르다
					startAgain(world)
					advanceUntilFired(world, 2, 60)
					expect(world.fired).toEqual({ false, true })
					expect(world.map.isReady()).toBe(true)
					expect(activeProviders(world)).toBe(3)
					local events = #world.events
					world.advance(6000) -- 낡은 호출이 끝난다
					expect(#world.events).toBe(events)
					expect(world.fired).toEqual({ false, true })
					expect(world.workspace:GetAttribute("MapReady")).toBe(true)
					expect(world.workspace:GetAttribute("MapFailed")).toBeNil()
					expect(activeProviders(world)).toBe(3)
					expect(world.taskErrors).toEqual({})
				end
			)
		end
	)

	----------------------------------------------------------------------
	-- 멱등 재실행·중복 실행
	----------------------------------------------------------------------
	t.describe("멱등: 두 번 돌려도 같은 호출 목록·같은 폴더 구조", function()
		local function callSignature(calls, first, last)
			local list = {}
			for index = first, last do
				local call = calls[index]
				table.insert(list, { call.Kind, call.Min, call.Max, call.Dims })
			end
			return list
		end

		t.test(
			"Terrain 호출 목록과 Workspace.Map 폴더 구조가 같고 이전 결과(폴더·공급자)는 정리된다",
			function()
				local world = newMapWorld({ instances = true })
				run(world)
				local firstFolders = folderPaths(world.workspace:FindFirstChild("Map"))
				local oldRoot = world.workspace:FindFirstChild("Map")
				local perRun = #world.terrain.Calls
				expect(#firstFolders).toBeGreaterThan(100)

				startAgain(world)
				expect(world.spawn.isSpawnHeld()).toBe(true) -- 다시 만드는 동안 게이트가 닫힌다
				expect(world.workspace:GetAttribute("MapReady")).toBe(false)
				advanceUntilFired(world, 2)

				expect(world.fired).toEqual({ true, true })
				expect(#world.terrain.Calls).toBe(perRun * 2)
				expect(callSignature(world.terrain.Calls, 1, perRun)).toEqual(
					callSignature(world.terrain.Calls, perRun + 1, perRun * 2)
				)
				expect(world.terrain.ClearCount).toBe(2)
				expect(world.isDestroyed(oldRoot)).toBe(true) -- 이전 Workspace.Map 은 지워졌다
				expect(folderPaths(world.workspace:FindFirstChild("Map"))).toEqual(firstFolders)
				expect(activeProviders(world)).toBe(3) -- 이전 공급자 3개는 해제되고 새로 3개
				expect(eventCount(world, "provider:Military")).toBe(2)
				expect(world.spawn.isSpawnHeld()).toBe(false)
				expect(world.workspace:GetAttribute("MapReady")).toBe(true)
			end
		)

		t.test(
			"이미 실행 중일 때 Start 를 또 부르면 경고만 하고 파이프라인을 겹쳐 돌리지 않는다",
			function()
				local world = newMapWorld({ terrain = { Delay = 0.05 } })
				expect(world.init()).toBeNil()
				world.start()
				startAgain(world) -- 첫 실행이 아직 도는 중
				local warned = false
				for _, line in world.logLines do
					if line.level == "Warn" and string.find(line.message, "이미 실행 중", 1, true) ~= nil then
						warned = true
					end
				end
				expect(warned).toBe(true)
				advanceUntilFired(world, 1)
				world.advance(5)
				expect(world.fired).toEqual({ true })
				expect(world.terrain.ClearCount).toBe(1)
				expect(activeProviders(world)).toBe(3)
			end
		)
	end)

	----------------------------------------------------------------------
	-- SkipTerrainIfHashMatches
	----------------------------------------------------------------------
	t.describe("SkipTerrainIfHashMatches(미리 구운 장소 파일 대비)", function()
		local function skipWorld(enabled)
			return newMapWorld({
				config = {
					MapBuild = function(section)
						section.Run.SkipTerrainIfHashMatches = enabled
					end,
				},
			})
		end

		local function logHas(world, substring)
			for _, line in world.logLines do
				if string.find(line.message, substring, 1, true) ~= nil then
					return true
				end
			end
			return false
		end

		t.test(
			"켜 두고 해시가 같고 Terrain 이 비어 있지 않으면 지형 단계를 건너뛴다(Clear 도 하지 않는다)",
			function()
				local world = skipWorld(true)
				run(world)
				local callCount = #world.terrain.Calls
				expect(callCount).toBeGreaterThan(0)
				startAgain(world)
				advanceUntilFired(world, 2)
				expect(world.fired).toEqual({ true, true })
				expect(#world.terrain.Calls).toBe(callCount) -- 새 호출이 없다
				expect(world.terrain.ClearCount).toBe(1)
				expect(logHas(world, "지형 단계 건너뜀")).toBe(true)
				expect(world.map.getReport().Phases.Terrain.Ops).toBe(0)
				expect(world.workspace:GetAttribute("MapPlanHash")).toBe(world.map.getPlan().Hash)
			end
		)

		t.test("해시가 다르면 다시 만든다", function()
			local world = skipWorld(true)
			run(world)
			world.workspace:SetAttribute("MapPlanHash", "다른 계획의 해시")
			startAgain(world)
			advanceUntilFired(world, 2)
			expect(world.terrain.ClearCount).toBe(2)
			expect(world.map.getReport().Phases.Terrain.Ops).toBe(#world.stubOps)
		end)

		t.test(
			"지형 만들기가 끝나면 구운 지형 열쇠(TerrainBakeKey)가 속성으로 남는다",
			function()
				local world = skipWorld(true)
				run(world)
				local key = world.workspace:GetAttribute("TerrainBakeKey")
				expect(type(key)).toBe("string")
				expect(#key).toBe(16)
			end
		)

		t.test(
			"계획 해시가 같아도 구운 지형 열쇠(지형 설정 몫)가 다르면 다시 만든다",
			function()
				local world = skipWorld(true)
				run(world)
				world.workspace:SetAttribute("TerrainBakeKey", "다른 지형 설정의 열쇠")
				startAgain(world)
				advanceUntilFired(world, 2)
				expect(world.terrain.ClearCount).toBe(2)
				expect(world.map.getReport().Phases.Terrain.Ops).toBe(#world.stubOps)
				expect(logHas(world, "구운 지형이 없거나")).toBe(true)
			end
		)

		t.test("열쇠가 비어 있어도(구운 적 없는 장소 파일) 다시 만든다", function()
			local world = skipWorld(true)
			run(world)
			world.workspace:SetAttribute("TerrainBakeKey", nil)
			startAgain(world)
			advanceUntilFired(world, 2)
			expect(world.terrain.ClearCount).toBe(2)
		end)

		t.test("Terrain 이 비어 있으면 해시가 같아도 다시 만든다", function()
			local world = skipWorld(true)
			run(world)
			world.workspace.Terrain:Clear() -- 지형이 사라졌다
			startAgain(world)
			advanceUntilFired(world, 2)
			expect(world.terrain.ClearCount).toBe(3) -- 시험의 Clear + 다시 만들 때의 Clear
			expect(world.terrain.HasContent).toBe(true)
		end)

		t.test("끄면(기본) 해시가 같아도 항상 다시 만든다", function()
			local world = skipWorld(false)
			run(world)
			startAgain(world)
			advanceUntilFired(world, 2)
			expect(world.terrain.ClearCount).toBe(2)
			expect(logHas(world, "지형 단계 건너뜀")).toBe(false)
		end)

		t.test(
			"Init 은 낡은 MapPlanHash·TerrainBakeKey 를 지우되, 이 옵션을 켠 경우만 장소 파일의 값을 남겨 둔다",
			function()
				for _, enabled in { false, true } do
					local world = skipWorld(enabled)
					world.workspace:SetAttribute("MapPlanHash", "구워 둔 해시")
					world.workspace:SetAttribute("TerrainBakeKey", "구워 둔 열쇠")
					expect(world.init()).toBeNil()
					expect(world.workspace:GetAttribute("MapPlanHash")).toBe(
						if enabled then "구워 둔 해시" else nil
					)
					expect(world.workspace:GetAttribute("TerrainBakeKey")).toBe(
						if enabled then "구워 둔 열쇠" else nil
					)
				end
			end
		)
	end)
end
