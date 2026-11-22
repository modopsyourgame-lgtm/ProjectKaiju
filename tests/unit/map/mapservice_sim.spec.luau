--!nonstrict
-- MapService 연결부 시뮬레이션 스펙(3b, D-020·D-070·D-073·D-076, 계약 stage-3b §3.6·§3.8·§9). 실제 MapService·MapBuilder·TerrainWriter·SpawnService 소스와
-- 실제 순수 모듈(MapPlan·MapBuildPlan·SpawnRules·MapProgress·TimeSlicer)을 ServiceWorld 의 가짜 Roblox 세계에서 그대로 돌린다(가짜 Terrain·가짜 워크스페이스).
-- 시간은 가짜 시계(world.advance)로 흐르고 Terrain 호출 지연은 FakeTerrain 이 시계를 흘려서 만든다.
-- 속도: 실제 TerrainPlan 은 칸이 천만 개라 가짜 세계에서 30초, MapPlan 은 1~4초(luau.load 한 코드는 느리다)라서 대부분의 시험은 TerrainPlan 을 작은 가짜 연산 목록으로
-- (stubTerrain), MapPlan 을 Lune 에서 한 번 만든 진짜 계획(MapTestConfig.fast)의 복사본으로(stubPlan) 바꾼다. 공유 월드(sharedWorld)만 진짜 MapPlan 을 쓰고,
-- "실제 지형 계획으로 끝까지" 시험 하나만 진짜 TerrainPlan 을 쓴다. 인스턴스 계획·스폰 규칙·진행률·시간 분할은 항상 진짜다.
-- 변이 시험은 server_map_mutation.spec, 실패·워치독·멱등은 mapservice_failure_sim.spec.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Enum = MapWorld.Enum
	local expect = t.expect

	local FACTIONS = { "Monster", "Military", "Civilian" } -- Data/Factions.List 순서

	-- D-405: 이 시험의 가짜 계획은 기준 설정(MapTestConfig.fast = 옛 배치 v2, 10000)으로 만든다. 가짜 세계의 Config.Map 도 같은 기준 설정이어야 계획·기지·좌표가 맞는다(배포 배치(v3)와 섞이지 않게 통째로 바꾼다).
	local function fastMap(map)
		local reference = require("../../support/MapTestConfig").fast()
		for key in map do
			map[key] = nil
		end
		for key, value in reference do
			map[key] = value
		end
	end

	-- 작은 가짜 지형 연산(Block 4개 + Voxels 2개). 역할 코드·점유는 칸마다 달라서 펼치기 순서를 검증할 수 있다.
	local function cellCode(index)
		return (index - 1) % 4
	end
	local function cellOcc(index)
		return (index * 37) % 256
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
				Role = if index == 4 then Role.Bed else Role.Land,
				Min = { x = x, y = -60, z = 0 },
				Max = { x = x + 16, y = -20, z = 16 },
			})
		end
		for _, voxels in { { x = 0, nx = 2, ny = 3, nz = 4 }, { x = 16, nx = 1, ny = 2, nz = 2 } } do
			local dims = { nx = voxels.nx, ny = voxels.ny, nz = voxels.nz }
			table.insert(
				ops,
				{ Kind = "Voxels", Phase = Phase.Edge, Min = { x = voxels.x, y = -20, z = 32 }, Dims = dims }
			)
		end
		TerrainPlan.build = function(_tcfg, plan, _kit, step)
			if step ~= nil then
				step()
			end
			return { PlanHash = plan.Hash, VoxelSize = 4, Bottom = -60, SurfaceBottom = -20, Ops = ops, Stats = {} }
		end
		TerrainPlan.chunkData = function(_tcfg, _plan, _kit, op)
			local count = op.Dims.nx * op.Dims.ny * op.Dims.nz
			local mats, occs = table.create(count), table.create(count)
			for index = 1, count do
				mats[index] = string.char(cellCode(index))
				occs[index] = string.char(cellOcc(index))
			end
			return { Mat = table.concat(mats), Occ = table.concat(occs) }
		end
		world.stubOps = ops
	end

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
		if cachedPlan == nil then -- 가짜 세계의 스레드 안이 아니라 시험 본문(메인 스레드)에서 만든다: Lune 의 require 는 스레드를 양보할 수 있다
			local Kit = require("../../support/MapKit")
			local TestConfig = require("../../support/MapTestConfig")
			cachedPlan = require("../../../src/shared/Logic/MapPlan").build(TestConfig.fast(), { Kit = Kit })
		end
		local MapPlan = world.load("Shared/Logic/MapPlan")
		MapPlan.build = function(_cfg, opts)
			for index = 1, 3 do -- 진짜 MapPlan.build 처럼 단계 시작을 알리고 시간 분할 콜백을 부른다
				opts.Progress("가짜 단계 " .. index)
				opts.Yield()
			end
			return deepCopy(cachedPlan)
		end
	end

	-- 사건 기록: 공급자 등록·패드 제거·게이트 열기·속성·Ready 의 순서와 그 순간의 게이트·패드 상태
	local function hookEvents(world)
		local spawn = world.spawn
		world.events, world.providers, world.progressWrites = {}, {}, {}
		local function record(name)
			table.insert(world.events, {
				name = name,
				held = spawn.isSpawnHeld(),
				pads = world.workspace:FindFirstChild("SpawnPads") ~= nil,
			})
		end
		local register, remove, release = spawn.registerSpawnProvider, spawn.removeTempPads, spawn.releaseSpawns
		spawn.registerSpawnProvider = function(faction, fn)
			record("provider:" .. faction)
			world.providers[faction] = fn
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
			elseif name == "MapFailed" and value ~= nil then
				record("attr:MapFailed=" .. tostring(value))
			elseif name == "MapProgress" then
				table.insert(world.progressWrites, { value = value, clock = world.clock })
				if value == 1 then
					record("attr:MapProgress=1")
				end
			end
			setAttribute(self, name, value)
		end
		world.map.Ready:Connect(function(ok)
			record("Ready:" .. tostring(ok))
		end)
	end

	-- opts: config = { [섹션] = function(section) }, terrain = FakeTerrain 옵션, realTerrain = true 면 진짜 TerrainPlan(느림),
	--       realPlan = true 면 진짜 MapPlan.build(느림), instances = true 면 인스턴스 단계도 돌린다(기본은 건너뛴다: 파트 1700 개를 가짜 세계에서 만드는 데 3초 걸려서 필요한 시험만 켠다), logLevel
	local function newMapWorld(opts)
		opts = opts or {}
		local config = { Map = fastMap }
		for section, mutate in opts.config or {} do
			config[section] = mutate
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
		Log.setLevel(opts.logLevel or "Info")
		world.logLines = {}
		Log.setSink(function(level, message)
			table.insert(
				world.logLines,
				{ level = level, message = message, yields = world.yieldAttempts, clock = world.clock }
			)
		end)
		if not opts.realTerrain then
			stubTerrain(world)
		end
		if not opts.realPlan then
			stubPlan(world)
		end
		hookEvents(world)
		return world
	end

	-- Init → Start 후 Ready 가 나올 때까지 시간을 흘린다. 돌려주는 값: Ready 로 나온 ok 목록
	local function runToCompletion(world)
		local fired = {}
		world.map.Ready:Connect(function(ok)
			table.insert(fired, ok)
		end)
		expect(world.init()).toBeNil()
		world.start()
		local waited = 0
		while #fired == 0 and waited < 900 do
			world.advance(0.25)
			waited += 0.25
		end
		return fired
	end

	-- 읽기만 하는 시험이 함께 쓰는 "전부 진짜"(인스턴스 포함) 월드. 처음 필요할 때 한 번 만든다.
	local shared = nil
	local function sharedWorld()
		if shared == nil then
			shared = newMapWorld({ terrain = { KeepVoxelData = true }, instances = true, realPlan = true })
			shared.fired = runToCompletion(shared)
		end
		return shared
	end

	local function logLine(world, substring)
		for _, line in world.logLines do
			if string.find(line.message, substring, 1, true) ~= nil then
				return line
			end
		end
		return nil
	end

	local function countFolders(root)
		local folders = {}
		local function walk(instance, path)
			for _, child in instance:GetChildren() do
				if child.ClassName == "Folder" then
					local childPath = if path == "" then child.Name else path .. "/" .. child.Name
					folders[childPath] = child
					walk(child, childPath)
				end
			end
		end
		walk(root, "")
		return folders
	end

	t.describe("Init: 게이트 닫기·초기 속성(대기 금지)", function()
		t.test(
			"Init 은 스폰 게이트를 닫고 속성을 초기화하며 어디서도 기다리지 않는다",
			function()
				local world = newMapWorld()
				expect(world.init()).toBeNil()
				expect(world.spawn.isSpawnHeld()).toBe(true)
				expect(world.yieldAttempts).toBe(0)
				expect(world.waiting()).toBe(0)
				expect(world.workspace:GetAttribute("MapReady")).toBe(false)
				expect(world.workspace:GetAttribute("MapProgress")).toBe(0)
				expect(world.workspace:GetAttribute("MapFailed")).toBeNil()
				expect(world.workspace:GetAttribute("MapPlanHash")).toBeNil()
				expect(world.map.Priority).toBe(35)
				expect(type(world.map.Ready.Connect)).toBe("function")
			end
		)

		t.test("계획이 생기기 전에는 읽기 API 가 안전한 기본값을 준다", function()
			local world = newMapWorld()
			expect(world.init()).toBeNil()
			expect(world.map.isReady()).toBe(false)
			expect(world.map.hasFailed()).toBe(false)
			expect(world.map.getPlan()).toBeNil()
			expect(world.map.getBase("BaseA")).toBeNil()
			expect(world.map.getReport()).toBeNil()
			expect(world.map.pickSpawn("Military")).toBeNil()
			expect(world.map.isNavigable(4800, 0)).toBe(false)
			expect(world.map.getGroundY()).toBe(world.Config.Map.GroundY)
			expect(world.map.getWaterY()).toBe(world.Config.Map.GroundY - world.Config.Map.WaterDrop)
		end)
	end)

	t.describe("순서: 공급자 → 패드 제거 → 속성 → 게이트 열기 → Ready (D-025)", function()
		t.test("끝나면 Ready(true) 가 한 번 나가고 준비·실패 상태가 맞다", function()
			local world = sharedWorld()
			expect(world.fired).toEqual({ true })
			expect(world.map.isReady()).toBe(true)
			expect(world.map.hasFailed()).toBe(false)
			expect(world.taskErrors).toEqual({})
			expect(world.spawn.isSpawnHeld()).toBe(false)
		end)

		t.test(
			"공급자 3개 등록 → 임시 패드 제거 → MapPlanHash → MapReady → MapProgress 1 → 게이트 열기 → Ready",
			function()
				local world = sharedWorld()
				local names = {}
				for _, event in world.events do
					table.insert(names, event.name)
				end
				expect(names).toEqual({
					"provider:Monster",
					"provider:Military",
					"provider:Civilian",
					"removeTempPads",
					"attr:MapPlanHash",
					"attr:MapReady",
					"attr:MapProgress=1",
					"release:Map",
					"Ready:true",
				})
			end
		)

		t.test(
			"패드는 공급자가 다 등록될 때까지 남아 있고, 게이트는 마지막 release 까지 닫혀 있다",
			function()
				local world = sharedWorld()
				for _, event in world.events do
					if string.sub(event.name, 1, 9) == "provider:" then
						expect(event.pads).toBe(true)
					end
					if event.name ~= "release:Map" and event.name ~= "Ready:true" then
						expect(event.held).toBe(true) -- release 직전까지 닫혀 있다
					end
				end
				expect(world.workspace:FindFirstChild("SpawnPads")).toBeNil()
			end
		)

		t.test("속성: MapReady true, MapFailed 없음, MapPlanHash = 계획 해시, MapProgress 1", function()
			local world = sharedWorld()
			local hash = world.map.getPlan().Hash
			expect(world.workspace:GetAttribute("MapReady")).toBe(true)
			expect(world.workspace:GetAttribute("MapFailed")).toBeNil()
			expect(world.workspace:GetAttribute("MapProgress")).toBe(1)
			expect(world.workspace:GetAttribute("MapPlanHash")).toBe(hash)
		end)
	end)

	t.describe("공개 API(D-076)", function()
		t.test("getPlan 은 깊게 얼린 읽기 전용이고 getBase 는 Id 로 기지를 찾는다", function()
			local world = sharedWorld()
			local plan = world.map.getPlan()
			expect(table.isfrozen(plan)).toBe(true)
			expect(table.isfrozen(plan.Bases[1])).toBe(true)
			expect(table.isfrozen(plan.Spawn.Military)).toBe(true)
			expect(world.map.getBase(plan.Bases[1].Id)).toBe(plan.Bases[1])
			expect(world.map.getBase("없는 기지")).toBeNil()
		end)

		t.test(
			"getGroundY / getWaterY 는 계획 값, isNavigable 은 동쪽 바다·남쪽 바다·내해·호수·큰 강 true · 서쪽 육지·섬 안 false (D-377)",
			function()
				local world = sharedWorld()
				local plan = world.map.getPlan()
				expect(world.map.getGroundY()).toBe(plan.GroundY)
				expect(world.map.getWaterY()).toBe(plan.WaterY)
				expect(world.map.isNavigable(4800, 0)).toBe(true) -- 동쪽 바다
				expect(world.map.isNavigable(-4000, 0)).toBe(false) -- 서쪽 육지
				expect(world.map.isNavigable(-2000, 4500)).toBe(true) -- 남쪽 바다(정규화 (0.30, 0.95))
				expect(world.map.isNavigable(200, 1500)).toBe(true) -- 내해(만) 한가운데(정규화 (0.52, 0.65))
				expect(world.map.isNavigable(-2800, -2500)).toBe(true) -- 북서 호수 중심(정규화 (0.22, 0.25))
				expect(world.map.isNavigable(0, -1950)).toBe(true) -- 큰 강 중간(정규화 (0.50, 0.305))
				expect(world.map.isNavigable(4200, 1200)).toBe(false) -- 중형 섬 IslandE 안(섬은 육지)
				expect(world.map.isNavigable(-4000, -3500)).toBe(false) -- 호수 북서쪽 육지(정규화 (0.10, 0.15))
			end
		)

		t.test(
			"getReport: 단계별 소요·연산·파트 수가 계획·지형·인스턴스 결과와 맞다",
			function()
				local world = sharedWorld()
				local report = world.map.getReport()
				expect(report.PlanHash).toBe(world.map.getPlan().Hash)
				expect(report.Phases.Terrain.Ops).toBe(#world.stubOps)
				expect(report.Phases.Terrain.Blocks).toBe(4)
				expect(report.Phases.Terrain.VoxelChunks).toBe(2)
				expect(report.Phases.Terrain.VoxelCells).toBe(2 * 3 * 4 + 1 * 2 * 2)
				expect(report.Phases.Instances.Parts).toBeGreaterThan(1000)
				expect(report.Phases.Instances.Folders).toBeGreaterThan(10)
				for _, phase in { "Plan", "Terrain", "Instances", "Finish" } do
					expect(report.Phases[phase].Seconds >= 0).toBe(true)
				end
				expect(report.TotalSeconds >= report.Phases.Terrain.Seconds).toBe(true)
			end
		)

		t.test(
			"pickSpawn 은 알 수 없는 진영을 거절하고 진영마다 유한한 위치를 준다(Military 는 기지를 돌아가며)",
			function()
				local world = sharedWorld()
				expect(function()
					world.map.pickSpawn("Dragon")
				end).toThrow("Dragon")
				local plan = world.map.getPlan()
				local MapHeight = world.load("Shared/Logic/MapHeight")
				local offset = world.Config.Spawn.SpawnHeightOffset
				-- D-377 2단계(높이 지형): 높이 = 그 점의 지면 높이(높이 격자) + 오프셋. 기지는 평탄지 높이가 기지마다 다르다(8~176)
				local function landY(pose)
					return plan.GroundY + MapHeight.at(plan.Terrain.Height, pose.x, pose.z) + offset
				end
				local first = world.map.pickSpawn("Military")
				local moved = false
				local heights = {}
				for _ = 1, 20 do
					local pose = world.map.pickSpawn("Military")
					expect(pose.y).toBe(landY(pose))
					heights[pose.y] = true
					moved = moved or pose.x ~= first.x or pose.z ~= first.z
				end
				expect(moved).toBe(true) -- 같은 패드만 반복하지 않는다(라운드로빈)
				local distinct = 0
				for _ in heights do
					distinct += 1
				end
				expect(distinct).toBeGreaterThan(1) -- 기지마다 높이가 다르다(평지 가정이면 모두 같다)
				for _, faction in { "Civilian", "Monster" } do
					for _ = 1, 30 do
						local pose = world.map.pickSpawn(faction)
						expect(pose.y).toBe(
							if pose.Surface == "Sea"
								then plan.WaterY + world.Config.MapBuild.Spawn.SeaHeightOffset
								else landY(pose)
						)
					end
				end
			end
		)
	end)

	t.describe("스폰 공급자는 nil·NaN 을 돌려주지 않는다(D-025)", function()
		local function isFinitePosition(cframe)
			local position = cframe.Position
			for _, value in { position.X, position.Y, position.Z } do
				if value ~= value or value == math.huge or value == -math.huge then
					return false
				end
			end
			return true
		end

		t.test(
			"세 진영 공급자가 매번 유한한 위치의 CFrame 을 돌려준다(Yaw 회전 포함)",
			function()
				local world = sharedWorld()
				local plan = world.map.getPlan()
				local MapHeight = world.load("Shared/Logic/MapHeight")
				-- 높이 = 그 점의 지면 높이 + SpawnHeightOffset(육지·도로, D-377 높이 지형) 또는 수면 + SeaHeightOffset(바다)
				local function allowedY(position)
					local groundY = plan.GroundY + MapHeight.at(plan.Terrain.Height, position.X, position.Z)
					return {
						[groundY + world.Config.Spawn.SpawnHeightOffset] = true,
						[plan.WaterY + world.Config.MapBuild.Spawn.SeaHeightOffset] = true,
					}
				end
				for _, faction in FACTIONS do
					local provider = world.providers[faction]
					expect(type(provider)).toBe("function")
					for _ = 1, 30 do
						local cframe = provider({})
						expect(MapWorld.typeof(cframe)).toBe("CFrame")
						expect(isFinitePosition(cframe)).toBe(true)
						expect(allowedY(cframe.Position)[cframe.Position.Y]).toBe(true)
						local lookLength = cframe.LookVector.Magnitude
						expect(lookLength).toBeNear(1, 1e-6)
					end
				end
			end
		)

		t.test(
			"후보 점이 하나도 없는 계획이어도 폴백 위치(Config.MapBuild.Spawn)를 돌려주고 경고를 남긴다",
			function()
				local world = newMapWorld()
				local MapPlan = world.load("Shared/Logic/MapPlan")
				local build = MapPlan.build
				MapPlan.build = function(cfg, opts)
					local plan = build(cfg, opts)
					plan.Spawn = { Military = {}, Civilian = {}, Monster = {}, Vehicles = {} }
					return plan
				end
				runToCompletion(world)
				local spawnConfig = world.Config.MapBuild.Spawn
				local MapHeight = world.load("Shared/Logic/MapHeight")
				local plan = world.map.getPlan()
				-- 마지막 위치도 그 자리의 지면 높이(높이 격자)를 쓴다(D-377 2단계)
				local expectedY = plan.GroundY
					+ MapHeight.at(plan.Terrain.Height, spawnConfig.FallbackPosition.X, spawnConfig.FallbackPosition.Z)
					+ world.Config.Spawn.SpawnHeightOffset
					+ spawnConfig.FallbackExtraHeight
				for _, faction in FACTIONS do
					local cframe = world.providers[faction]({})
					expect(cframe.Position.X).toBe(spawnConfig.FallbackPosition.X)
					expect(cframe.Position.Y).toBe(expectedY)
					expect(cframe.Position.Z).toBe(spawnConfig.FallbackPosition.Z)
				end
				local warning = logLine(world, "Fallback")
				expect(warning ~= nil and warning.level == "Warn").toBe(true)
			end
		)
	end)

	t.describe("지형: 가짜 Terrain 호출이 연산 목록과 일치한다", function()
		t.test(
			"Clear 한 번 → 연산 순서대로 FillBlock·WriteVoxels(영역·재질이 연산과 같다), 실패·거절 없음",
			function()
				local world = sharedWorld()
				local calls = world.terrain.Calls
				local config = world.Config.MapBuild.Terrain
				expect(calls[1].Kind).toBe("Clear")
				expect(world.terrain.ClearCount).toBe(1)
				expect(#calls).toBe(1 + #world.stubOps)
				for index, op in world.stubOps do
					local call = calls[index + 1]
					expect(call.Kind).toBe(if op.Kind == "Block" then "FillBlock" else "WriteVoxels")
					expect(call.Status).toBe("Ok")
					if op.Kind == "Block" then
						expect(call.Min).toEqual(op.Min)
						expect(call.Max).toEqual(op.Max)
						expect(call.Material.Name).toBe(
							if op.Role == 2 then config.BedMaterial else config.LandMaterial
						)
					else
						expect(call.Min).toEqual(op.Min)
						expect(call.Max).toEqual({
							x = op.Min.x + op.Dims.nx * 4,
							y = op.Min.y + op.Dims.ny * 4,
							z = op.Min.z + op.Dims.nz * 4,
						})
						expect(call.Dims).toEqual(op.Dims)
						expect(call.Resolution).toBe(config.VoxelSize)
					end
				end
			end
		)

		t.test(
			"chunkData 의 바이트가 [x][y][z] 순서로 재질·점유(바이트/255)로 펼쳐진다",
			function()
				local world = sharedWorld()
				local calls = world.terrain.Calls
				local names = {
					[0] = "Air",
					[1] = world.Config.MapBuild.Terrain.LandMaterial,
					[2] = world.Config.MapBuild.Terrain.BedMaterial,
					[3] = "Water",
				}
				local call = calls[6] -- 첫 Voxels
				local dims = call.Dims
				for ix = 1, dims.nx do
					for iy = 1, dims.ny do
						for iz = 1, dims.nz do
							local index = ((ix - 1) * dims.ny + (iy - 1)) * dims.nz + iz
							expect(call.Materials[ix][iy][iz].Name).toBe(names[cellCode(index)])
							expect(call.Occupancy[ix][iy][iz]).toBeNear(cellOcc(index) / 255, 1e-9)
						end
					end
				end
			end
		)
	end)

	t.describe("인스턴스: 만든 파트·폴더가 계획과 일치한다", function()
		-- 같은 계획에서 MapBuildPlan 을 다시 돌려 기대값을 얻는다(순수·결정적). 높이 격자(D-377 2단계)가 있는 계획이라 MapHeight 를 함께 준다.
		local function expectedResult(world)
			return world.load("Shared/Logic/MapBuildPlan").build(world.Config.MapBuild, world.map.getPlan(), {
				Kinds = world.load("Shared/Data/MapKinds"),
				Assets = world.load("Shared/Assets/Map"),
				Names = world.load("Shared/Names"),
				MapHeight = world.load("Shared/Logic/MapHeight"),
			})
		end

		t.test("Workspace.Map 폴더 구조가 레코드 폴더 목록과 같다", function()
			local world = sharedWorld()
			local result = expectedResult(world)
			local root = world.workspace:FindFirstChild("Map")
			expect(root).never.toBeNil()
			local folders = countFolders(root)
			local count = 0
			for _ in folders do
				count += 1
			end
			expect(count).toBe(#result.Folders)
			for _, path in result.Folders do
				expect(folders[path]).never.toBeNil()
			end
			local parts = 0
			for _, descendant in root:GetDescendants() do
				if descendant.ClassName == "Part" then
					parts += 1
				end
			end
			expect(parts).toBe(#result.Records)
		end)

		t.test(
			"레코드마다 파트가 제 폴더에 있다: 이름·크기·위치·Anchored·충돌·그림자·속성·태그",
			function()
				local world = sharedWorld()
				local result = expectedResult(world)
				local plan = world.map.getPlan()
				local folders = countFolders(world.workspace:FindFirstChild("Map"))
				local tagged = 0
				for _, record in result.Records do
					local part = folders[record.Folder]:FindFirstChild(record.Name)
					expect(part).never.toBeNil()
					expect(part.ClassName).toBe("Part")
					expect(part.Anchored).toBe(true)
					expect(part.CanCollide).toBe(record.CanCollide)
					expect(part.CastShadow).toBe(record.CastShadow)
					local position = part.Position
					expect(position.X).toBeNear(record.Pos.x, 1e-6)
					expect(position.Y).toBeNear(record.Pos.y, 1e-6)
					expect(position.Z).toBeNear(record.Pos.z, 1e-6)
					if part.Shape == Enum.PartType.Cylinder then
						expect(part.Size.X).toBeNear(record.Size.y, 1e-9) -- 원기둥 길이 축 X = 높이
						expect(part.Size.Y).toBeNear(record.Size.x, 1e-9)
						expect(part.CFrame.RightVector.Y).toBeNear(1, 1e-9) -- 세워져 있다
					else
						expect(part.Size.X).toBeNear(record.Size.x, 1e-9)
						expect(part.Size.Y).toBeNear(record.Size.y, 1e-9)
						expect(part.Size.Z).toBeNear(record.Size.z, 1e-9)
					end
					for name, value in record.Attrs or {} do
						expect(part:GetAttribute(name)).toBe(value)
					end
					for _, tag in record.Tags or {} do
						expect(world.CollectionService:HasTag(part, tag)).toBe(true)
						tagged += 1
					end
					expect((part:FindFirstChild("Nameplate") ~= nil)).toBe(record.Label ~= nil) -- 이름표는 ShowLabel 켜진 에셋만
				end
				expect(world.CollectionService:tagCount("MapBuilding")).toBe(#plan.Buildings)
				expect(tagged).toBeGreaterThan(#plan.Buildings)
			end
		)

		t.test(
			"기울어진 도로·다리 파트(Pitch)는 CFrame 이 Yaw 와 Pitch 를 반영한다: 앞 방향(LookVector)이 오르막 방향이고 위치는 레코드 중심이다",
			function()
				local world = sharedWorld()
				local result = expectedResult(world)
				local folders = countFolders(world.workspace:FindFirstChild("Map"))
				local tilted, uphill, downhill = 0, 0, 0
				for _, record in result.Records do
					if record.Pitch ~= nil then
						tilted += 1
						local part = folders[record.Folder]:FindFirstChild(record.Name)
						expect(part).never.toBeNil()
						local yaw, pitch = math.rad(record.Yaw), math.rad(record.Pitch)
						-- CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) 의 앞(-Z) 방향
						local look = part.CFrame.LookVector
						expect(look.X).toBeNear(-math.cos(pitch) * math.sin(yaw), 1e-6)
						expect(look.Y).toBeNear(math.sin(pitch), 1e-6)
						expect(look.Z).toBeNear(-math.cos(pitch) * math.cos(yaw), 1e-6)
						expect(part.Position.Y).toBeNear(record.Pos.y, 1e-6)
						if record.Pitch > 0 then
							uphill += 1
							expect(look.Y).toBeGreaterThan(0)
						elseif record.Pitch < 0 then
							downhill += 1
							expect(look.Y).toBeLessThan(0)
						end -- Pitch 0(0.005° 미만 기울기가 반올림된 조각)은 부호를 보지 않는다
					else
						-- Pitch 가 없는 파트는 수평(앞 방향의 Y = 0)이다
						local part = folders[record.Folder]:FindFirstChild(record.Name)
						expect(part.CFrame.LookVector.Y).toBeNear(0, 1e-9)
					end
				end
				expect(tilted).toBeGreaterThan(0)
				expect(uphill).toBeGreaterThan(0)
				expect(downhill).toBeGreaterThan(0)
			end
		)

		t.test(
			"교각(D-380): 계획의 교각마다 Workspace.Map/Roads/Piers 에 같은 이름의 파트가 있고 개수가 같다",
			function()
				local world = sharedWorld()
				local plan = world.map.getPlan()
				local piers = plan.Roads.Piers
				expect(#piers).toBeGreaterThan(0) -- 이 시험이 보려는 전제: 계획에 교각이 있다
				local root = world.workspace:FindFirstChild("Map")
				local roads = root:FindFirstChild("Roads")
				expect(roads).never.toBeNil()
				local folder = roads:FindFirstChild("Piers")
				expect(folder).never.toBeNil()
				expect(folder.ClassName).toBe("Folder")
				expect(#folder:GetChildren()).toBe(#piers) -- 개수
				local deck = world.load("Shared/Assets/Map")[world.load("Shared/Data/MapKinds").BridgeAsset].Size[2]
				local parts = world.Config.MapBuild.Parts
				for _, pier in piers do
					local part = folder:FindFirstChild(pier.Id) -- 이름 = 교각 Id
					expect(part).never.toBeNil()
					expect(part.ClassName).toBe("Part")
					expect(part.Anchored).toBe(true)
					expect(part.Size.X).toBeNear(pier.Width, 1e-9)
					expect(part.Size.Z).toBeNear(pier.Thickness, 1e-9)
					expect(part.Position.X).toBeNear(pier.x, 1e-6)
					expect(part.Position.Z).toBeNear(pier.z, 1e-6)
					-- 윗면 = 상판 밑면, 바닥 = 물 바닥 - PierEmbed
					expect(part.Position.Y + part.Size.Y / 2).toBeNear(
						plan.GroundY + pier.Top + parts.BridgeTopOffset - deck,
						1e-6
					)
					expect(part.Position.Y - part.Size.Y / 2).toBeNear(
						plan.GroundY + pier.Bottom - parts.PierEmbed,
						1e-6
					)
				end
				local walked = 0
				for _, descendant in root:GetDescendants() do
					if descendant.ClassName == "Part" and descendant.Parent == folder then
						walked += 1
					end
				end
				expect(walked).toBe(#piers)
			end
		)

		t.test("보고서의 파트·폴더 수 = 레코드 수", function()
			local world = sharedWorld()
			local result = expectedResult(world)
			expect(world.map.getReport().Phases.Instances.Parts).toBe(#result.Records)
			expect(world.map.getReport().Phases.Instances.Folders).toBe(#result.Folders)
		end)
	end)

	t.describe("시간 분할: 양보 횟수는 Config 가 정한다", function()
		-- 두 로그 줄 사이에 가짜 task.wait 가 불린 횟수
		local function yieldsBetween(world, first, second)
			return logLine(world, second).yields - logLine(world, first).yields
		end

		t.test(
			"Terrain 호출이 한 조각 예산(SliceBudgetSeconds)보다 오래 걸리면 연산마다 양보한다",
			function()
				local fast = newMapWorld()
				runToCompletion(fast)
				local slow = newMapWorld({ terrain = { Delay = 0.02 } }) -- 0.008 초 예산보다 길다(시계가 흐른다)
				runToCompletion(slow)
				expect(slow.terrain.DelayTotal).toBeGreaterThan(0.1)
				local extra = yieldsBetween(slow, "계획 완료", "지형 완료")
					- yieldsBetween(fast, "계획 완료", "지형 완료")
				expect(extra).toBeGreaterThanOrEqual(#slow.stubOps - 1)
			end
		)

		t.test(
			"인스턴스는 MaxPartsPerSlice 개마다 한 번 양보한다(파트 하나마다가 아니다)",
			function()
				local world = newMapWorld({
					instances = true,
					config = {
						MapBuild = function(section)
							section.Parts.MaxPartsPerSlice = 100 -- 임시값(시험용)
						end,
					},
				})
				runToCompletion(world)
				local parts = world.map.getReport().Phases.Instances.Parts
				local yields = yieldsBetween(world, "지형 완료", "인스턴스 완료")
				expect(yields).toBeGreaterThanOrEqual(math.floor(parts / 100))
				expect(yields).toBeLessThan(parts / 10)
			end
		)
	end)

	t.describe("진행률(MapProgress)", function()
		t.test(
			"0~1 범위에서 줄지 않고 1 로 끝나며, 중간 값은 게시 간격(ProgressPublishInterval)보다 자주 쓰지 않는다",
			function()
				local world = newMapWorld({ terrain = { Delay = 0.1 } })
				runToCompletion(world)
				local interval = world.Config.MapBuild.Run.ProgressPublishInterval
				local last, previousClock, intermediate = 0, nil, 0
				for _, write in world.progressWrites do
					expect(write.value >= last and write.value <= 1).toBe(true)
					last = write.value
					if write.value > 0 and write.value < 1 then
						intermediate += 1
						expect(previousClock == nil or write.clock - previousClock >= interval - 1e-9).toBe(true)
						previousClock = write.clock
					end
				end
				expect(last).toBe(1) -- 완료 1 은 간격과 무관하게 한 번
				expect(intermediate).toBeGreaterThan(2)
			end
		)
	end)

	t.describe("로그([Kaiju][Map])와 디버그 토글", function()
		t.test(
			"단계마다 한 줄(소요 초·연산/파트 수)과 마지막에 총 소요 시간이 남는다",
			function()
				local world = sharedWorld()
				local plan, terrain, instances, finish =
					logLine(world, "계획 완료"),
					logLine(world, "지형 완료"),
					logLine(world, "인스턴스 완료"),
					logLine(world, "맵 준비 완료")
				for _, line in { plan, terrain, instances, finish } do
					expect(line).never.toBeNil()
					expect(string.find(line.message, "[Kaiju]", 1, true)).toBe(1)
					expect(string.find(line.message, "[Map]", 1, true) ~= nil).toBe(true)
				end
				expect(string.find(terrain.message, "연산 6개", 1, true) ~= nil).toBe(true)
				expect(
					string.find(
						instances.message,
						"파트 " .. world.map.getReport().Phases.Instances.Parts .. "개",
						1,
						true
					) ~= nil
				).toBe(true)
				expect(string.find(finish.message, world.map.getPlan().Hash, 1, true) ~= nil).toBe(true)
			end
		)

		t.test("LogPhaseTimes 를 끄면 단계 소요 줄이 없다", function()
			local world = newMapWorld({
				config = {
					MapBuild = function(section)
						section.Run.LogPhaseTimes = false
					end,
				},
			})
			runToCompletion(world)
			expect(logLine(world, "지형 완료")).toBeNil()
			expect(logLine(world, "맵 준비 완료")).toBeNil()
			expect(world.map.isReady()).toBe(true)
		end)

		t.test("MapLogVerbose 는 연산·배치 단위 Debug 로그를 켠다", function()
			local quiet = newMapWorld({ logLevel = "Debug" })
			runToCompletion(quiet)
			local verbose = newMapWorld({
				logLevel = "Debug",
				config = {
					Debug = function(section)
						section.MapLogVerbose = true
					end,
				},
			})
			runToCompletion(verbose)
			expect(#verbose.logLines).toBeGreaterThan(#quiet.logLines + #verbose.stubOps) -- 연산마다 Debug 한 줄이 더 생긴다
		end)

		t.test("MapSkipTerrain: Terrain 을 건드리지 않고(Clear 도) 나머지는 끝까지 간다", function()
			local world = newMapWorld({
				instances = true,
				config = {
					Debug = function(section)
						section.MapSkipTerrain = true
					end,
				},
			})
			expect(runToCompletion(world)).toEqual({ true })
			expect(#world.terrain.Calls).toBe(0)
			expect(world.workspace:FindFirstChild("Map")).never.toBeNil()
			expect(world.map.getReport().Phases.Terrain.Ops).toBe(0)
		end)

		t.test("MapSkipInstances: Workspace.Map 을 만들지 않고 지형·공급자는 끝까지 간다", function()
			local world = newMapWorld({
				config = {
					Debug = function(section)
						section.MapSkipInstances = true
					end,
				},
			})
			expect(runToCompletion(world)).toEqual({ true })
			expect(world.workspace:FindFirstChild("Map")).toBeNil()
			expect(world.terrain:Count("WriteVoxels")).toBe(2)
			expect(world.workspace:GetAttribute("MapReady")).toBe(true)
			expect(world.map.getReport().Phases.Instances.Parts).toBe(0)
		end)
	end)

	t.describe("실제 지형 계획(TerrainPlan)으로 끝까지", function()
		-- 칸이 천만 개(가짜 Terrain 이 영역·배열 크기를 전부 검사하면 30초)라서, Block 은 전부·Voxels 는 VOXEL_STRIDE 개 중 하나만 적용한다.
		-- 진짜 연산 목록과 진짜 chunkData 바이트가 TerrainWriter 와 가짜 Terrain 의 검증(4 studs 정렬·배열 크기)을 통과하는지가 이 시험의 목적이다.
		-- 전체 연산의 정확성(바다·강·육지 분류)은 terrainplan_voxelsim.spec 이 증명한다.
		local VOXEL_STRIDE = 12

		t.test(
			"진짜 연산 목록과 chunkData 바이트를 가짜 Terrain 이 어떤 호출도 거절하지 않고 받는다",
			function()
				local world = newMapWorld({ realTerrain = true })
				local TerrainPlan = world.load("Shared/Logic/TerrainPlan")
				local build = TerrainPlan.build
				local kept = nil
				TerrainPlan.build = function(...)
					local result = build(...)
					local ops, voxels = {}, 0
					for _, op in result.Ops do
						if op.Kind == "Block" then
							table.insert(ops, op)
						else
							voxels += 1
							if voxels % VOXEL_STRIDE == 1 then
								table.insert(ops, op)
							end
						end
					end
					result.Ops = ops
					kept = { Total = #result.Ops, Blocks = result.Stats.Blocks }
					return result
				end
				expect(runToCompletion(world)).toEqual({ true })
				local report = world.map.getReport()
				expect(report.Phases.Terrain.Ops).toBe(kept.Total)
				expect(world.terrain:Count("FillBlock")).toBe(kept.Blocks)
				expect(world.terrain:Count("WriteVoxels")).toBe(kept.Total - kept.Blocks)
				expect(report.Phases.Terrain.VoxelChunks).toBeGreaterThan(20)
				expect(world.terrain:Count(nil, "Rejected")).toBe(0)
				expect(world.terrain:Count(nil, "Failed")).toBe(0)
				local extents = world.workspace.Terrain.MaxExtents
				local half = world.Config.Map.Size / 2 / world.Config.MapBuild.Terrain.VoxelSize
				expect(extents.Min.X).toBe(-half) -- 바닥 슬래브(Base)가 지도 전체를 덮는다
				expect(extents.Max.X).toBe(half)
				expect(extents.Min.Z).toBe(-half)
				expect(extents.Max.Z).toBe(half)
			end
		)
	end)
end
