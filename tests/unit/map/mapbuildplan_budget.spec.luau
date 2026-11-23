--!nonstrict
-- 3b단계 build-logic: MapBuildPlan 의 파트·폴더 예산과 Stats 일관성. 계약: docs/stages/stage-3b.md §3.2·§4(Budget)·§9.
-- 사양 연결: "큰 맵 + 100명" 이라 맵 파트 수를 예산으로 묶는다. build 는 예산을 넘겨도 error 하지 않고 Stats 로 보고한다(스펙이 검사).
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapBuildPlan = t.load("shared/Logic/MapBuildPlan")
	local MapPlan = t.load("shared/Logic/MapPlan")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Kinds = t.load("shared/Data/MapKinds")
	local MapHeight = t.load("shared/Logic/MapHeight")
	local Assets = t.load("shared/Assets/Map")
	local Names = t.load("shared/Names")
	local expect = t.expect

	-- 높이 격자(D-377 2단계)가 있는 계획은 MapHeight 가 필요하다
	local DEPS = { Kinds = Kinds, Assets = Assets, Names = Names, MapHeight = MapHeight }

	-- 기본 설정 전체 계획(다른 plan 스펙과 공유: Plan, Seconds, Marks, FinishedAt)
	-- selene: allow(global_usage)
	local function getPlan()
		local store = _G.__ProjectKaijuMapPlanSpecCache
		if store == nil then
			store = {}
			_G.__ProjectKaijuMapPlanSpecCache = store
		end
		if store.full_shipped == nil then -- 배포 설정(15000) 계획: 기준(10000) 설정의 full 과 섞이지 않게 키를 따로 둔다
			local startedAt = os.clock()
			local marks = {}
			local plan = MapPlan.build(TestConfig.shipped(), {
				Kit = Kit,
				Progress = function(phase)
					table.insert(marks, { Phase = phase, At = os.clock() })
				end,
			})
			local finishedAt = os.clock()
			store.full_shipped =
				{ Plan = plan, Seconds = finishedAt - startedAt, Marks = marks, FinishedAt = finishedAt }
		end
		return store.full_shipped.Plan
	end

	local plan = getPlan()
	local steps = 0
	local result = MapBuildPlan.build(MapBuild, plan, DEPS, function()
		steps += 1
	end)

	t.describe("예산(Config.MapBuild.Budget)", function()
		local budget = MapBuild.Budget

		t.test("총 파트 수가 Budget.MaxParts 이하다", function()
			expect(result.Stats.Parts).toBeLessThanOrEqual(budget.MaxParts)
			expect(result.Stats.Parts).toBeGreaterThan(0)
		end)

		t.test("폴더 수가 Budget.MaxFolders 이하다", function()
			expect(result.Stats.Folders).toBeLessThanOrEqual(budget.MaxFolders)
		end)

		t.test("폴더 하나의 레코드 수가 Budget.MaxRecordsPerFolder 이하다", function()
			expect(result.Stats.MaxPerFolder).toBeLessThanOrEqual(budget.MaxRecordsPerFolder)
		end)

		t.test("예산을 넘겨도 build 는 error 하지 않고 Stats 로 보고한다", function()
			local cfg = { Parts = MapBuild.Parts, Budget = { MaxParts = 10, MaxFolders = 2, MaxRecordsPerFolder = 3 } }
			local over = MapBuildPlan.build(cfg, plan, DEPS)
			expect(over.Stats.Parts).toBeGreaterThan(10)
			expect(over.Stats.Folders).toBeGreaterThan(2)
			expect(over.Stats.MaxPerFolder).toBeGreaterThan(3)
		end)
	end)

	-- D-405: 배포 계획의 지형 연산은 MapService 가 쓰는 한도(Config.MapBuild.Terrain.MaxOps·MaxVoxelCells)를 실제로 지킨다 — 어기면 TerrainPlan.build 가 error 라 맵이 안 만들어진다.
	t.describe("지형 연산 예산(배포 계획, Config.MapBuild.Terrain 한도 그대로)", function()
		local TerrainPlan = t.load("shared/Logic/TerrainPlan")
		local terrainKit = t.load("shared/Logic/TerrainBake").kit(
			{ Coast = Kit.Coast, River = Kit.River, MapHeight = Kit.MapHeight },
			TestConfig.shipped() -- D-408: 심해 바닥(섞는 띠 Voxels)까지 포함한 배포 연산으로 한도를 본다
		)
		local terrain = nil
		local function getTerrain()
			if terrain == nil then
				terrain = TerrainPlan.build(MapBuild.Terrain, plan, terrainKit) -- 한도를 넘으면 여기서 error
			end
			return terrain
		end

		t.test(
			"연산 수 <= MaxOps, Voxels 칸 수 <= MaxVoxelCells (한도 그대로 error 없이 계획이 만들어진다)",
			function()
				local stats = getTerrain().Stats
				expect(stats.Ops).toBeLessThanOrEqual(MapBuild.Terrain.MaxOps)
				expect(stats.VoxelCells).toBeLessThanOrEqual(MapBuild.Terrain.MaxVoxelCells)
				expect(stats.Ops).toBe(stats.Blocks + stats.VoxelChunks)
			end
		)

		t.test(
			"한도에 여유가 있다: 연산·칸 수가 한도의 90% 이하(맵을 조금 고쳐도 바로 한도에 걸리지 않는다)",
			function()
				local stats = getTerrain().Stats
				expect(stats.Ops <= MapBuild.Terrain.MaxOps * 0.9).toBe(true)
				expect(stats.VoxelCells <= MapBuild.Terrain.MaxVoxelCells * 0.9).toBe(true)
			end
		)

		t.test(
			"눈선이 있어도 Voxels 칸 수는 같고 Block 만 늘어난다(눈은 칸을 더하지 않는다)",
			function()
				local noSnow = table.clone(MapBuild.Terrain)
				noSnow.SnowLine = nil
				local plain = TerrainPlan.build(noSnow, plan, terrainKit).Stats
				local snowy = getTerrain().Stats
				expect(snowy.VoxelCells).toBe(plain.VoxelCells)
				expect(snowy.VoxelChunks).toBe(plain.VoxelChunks)
				expect(snowy.Blocks).toBeGreaterThanOrEqual(plain.Blocks)
			end
		)
	end)

	t.describe("Stats 일관성", function()
		t.test("Parts = 레코드 수 = 그룹별 합계", function()
			local by = result.Stats.ByGroup
			expect(result.Stats.Parts).toBe(#result.Records)
			expect(by.Buildings + by.Roads + by.Bridges + by.Piers + by.Trees + by.Structures + by.Pads).toBe(
				result.Stats.Parts
			)
		end)

		t.test(
			"그룹별 수 = 계획 Stats 의 수(건물·도로·다리·교각·나무·기지 구조물)",
			function()
				local by = result.Stats.ByGroup
				expect(by.Buildings).toBe(plan.Stats.Buildings.Total)
				-- 도로·다리는 단면(높이 지형, D-377)을 직선으로 합친 정점 사이마다 한 조각이고, 긴 조각은 MaxPartLength 로 다시 나뉘어 레코드가 늘어난다
				-- (정확한 조각 수·배치는 mapbuildplan.spec 이 정답 계산으로 본다). 여기서는 그룹 수가 폴더별 레코드 수와 같고 계획의 모든 선분·다리가 하나 이상 있는지 본다.
				local roadRecords, bridgeRecords = 0, 0
				local baseIds = {}
				for _, r in result.Records do
					local baseId = string.match(r.Id, "^([^#]*)")
					if r.Folder == "Roads/Bridges" then
						bridgeRecords += 1
						baseIds[baseId] = "Bridges"
					elseif r.Folder ~= "Roads/Piers" and string.sub(r.Folder, 1, 6) == "Roads/" then
						roadRecords += 1
						baseIds[baseId] = "Roads"
					end
				end
				expect(#plan.Roads.Segments).toBe(plan.Stats.Roads.Segments)
				expect(by.Roads).toBe(roadRecords)
				expect(by.Roads).toBeGreaterThanOrEqual(plan.Stats.Roads.Segments)
				expect(by.Bridges).toBe(bridgeRecords)
				expect(by.Bridges).toBeGreaterThanOrEqual(plan.Stats.Roads.Bridges)
				for _, seg in plan.Roads.Segments do
					expect(baseIds[seg.Id]).toBe("Roads")
				end
				for _, bridge in plan.Roads.Bridges do
					expect(baseIds[bridge.Id]).toBe("Bridges")
				end
				-- 교각(D-380)은 교각 하나가 파트 하나다(분할 없음): 그룹 수 = 계획 Stats.Roads.Piers = 교각 폴더의 레코드 수
				local pierRecords = 0
				for _, r in result.Records do
					if r.Folder == "Roads/Piers" then
						pierRecords += 1
					end
				end
				expect(by.Piers).toBe(plan.Stats.Roads.Piers)
				expect(by.Piers).toBe(#plan.Roads.Piers)
				expect(by.Piers).toBe(pierRecords)
				expect(by.Piers).toBeGreaterThan(0)
				expect(by.Trees).toBe(plan.Stats.Trees)
				local structures, pads = 0, 0
				for _, base in plan.Bases do
					structures += #base.Structures
					pads += #base.SpawnPads + #base.SummonPads + #base.AntiAirSlots + #base.ShipSpawns
				end
				expect(by.Structures).toBe(structures)
				expect(by.Pads).toBe(pads)
			end
		)

		t.test(
			"Folders 는 목록 길이, MaxPerFolder 는 실제 폴더별 레코드 수의 최대값이다",
			function()
				expect(result.Stats.Folders).toBe(#result.Folders)
				local counts, maxCount = {}, 0
				for _, r in result.Records do
					counts[r.Folder] = (counts[r.Folder] or 0) + 1
					maxCount = math.max(maxCount, counts[r.Folder])
				end
				expect(result.Stats.MaxPerFolder).toBe(maxCount)
			end
		)

		t.test("모든 레코드의 폴더가 Folders 에 있고, 부모 폴더가 항상 먼저 나온다", function()
			local seen = {}
			for _, folder in result.Folders do
				local parent = string.match(folder, "^(.*)/[^/]+$")
				if parent ~= nil then
					expect(seen[parent]).toBe(true)
				end
				expect(seen[folder]).toBeNil() -- 중복 없음
				seen[folder] = true
			end
			for _, r in result.Records do
				expect(seen[r.Folder]).toBe(true)
			end
		end)

		t.test("루트 폴더 이름은 Names.Folder 의 맵 폴더 4개다", function()
			local roots = {}
			for _, folder in result.Folders do
				if string.find(folder, "/", 1, true) == nil then
					table.insert(roots, folder)
				end
			end
			table.sort(roots)
			local want =
				{ Names.Folder.MapBuildings, Names.Folder.MapRoads, Names.Folder.MapTrees, Names.Folder.MapBases }
			table.sort(want)
			expect(roots).toEqual(want)
		end)

		t.test("step 은 레코드마다 정확히 한 번 불린다", function()
			expect(steps).toBe(#result.Records)
		end)
	end)
end
