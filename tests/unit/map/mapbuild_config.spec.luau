--!nonstrict
-- 3b단계 정합 스펙(설계자 스캐폴딩): Config.MapBuild 와 Debug/Ui/Strings/Game/Map 추가 키, Names, 스텁 모듈의 export 가 서로 맞물리는지 검사한다.
-- 구현이 없어도 통과해야 하는 "설정·계약" 검사다(docs/stages/stage-3b.md §4, §5). 값을 바꾸면 여기서 먼저 잡힌다.
return function(t)
	local MapBuild = t.load("shared/Config/MapBuild")
	local Map = t.load("shared/Config/Map")
	local Debug = t.load("shared/Config/Debug")
	local Ui = t.load("shared/Config/Ui")
	local Strings = t.load("shared/Config/Strings")
	local Game = t.load("shared/Config/Game")
	local Names = t.load("shared/Names")
	local MapProgress = t.load("shared/Logic/MapProgress")
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")

	local KNOWN_MATERIALS = {
		Grass = true,
		Sand = true,
		Mud = true,
		Ground = true,
		Rock = true,
		Slate = true,
		LeafyGrass = true,
		Basalt = true,
	}

	local function readProject()
		local serde = require("@lune/serde")
		return serde.decode("json", t.readFile("default.project.json"))
	end

	local function isMultiple(value, unit)
		return math.abs(value / unit - math.floor(value / unit + 0.5)) < 1e-9
	end

	local function maxRiverDepth()
		return Map.Rivers.MaxDepth
	end

	t.describe("Config.MapBuild", function()
		t.test("진행률 가중치는 단계 4개 전부를 갖고 합계가 1이다", function()
			local sum = 0
			for _, phase in MapProgress.Phases do
				local weight = MapBuild.Progress.Weights[phase]
				t.expect(type(weight)).toBe("number")
				t.expect(weight).toBeGreaterThanOrEqual(0)
				sum += weight
			end
			t.expect(math.abs(sum - 1) < 1e-6).toBe(true)
		end)

		t.test(
			"지면·수면·바다 깊이·타일 크기는 복셀 크기의 배수다(수면 부분 점유 처리를 피한다, D-071)",
			function()
				local voxel = MapBuild.Terrain.VoxelSize
				t.expect(voxel).toBe(4)
				t.expect(isMultiple(Map.GroundY, voxel)).toBe(true)
				t.expect(isMultiple(Map.GroundY - Map.WaterDrop, voxel)).toBe(true)
				t.expect(isMultiple(Map.Coast.SeaDepth, voxel)).toBe(true)
				t.expect(isMultiple(MapBuild.Terrain.BlockTile, voxel)).toBe(true)
				t.expect(isMultiple(MapBuild.Terrain.MaxBlockSize, voxel)).toBe(true)
				t.expect(isMultiple(Map.Size / 2, voxel)).toBe(true)
				t.expect(MapBuild.Terrain.MaxBlockSize).toBeLessThanOrEqual(MapBuild.Terrain.BlockTile)
				t.expect(MapBuild.Terrain.ChunkColumns * voxel).toBeLessThanOrEqual(MapBuild.Terrain.BlockTile)
			end
		)

		t.test("수면은 지면보다 낮고 지형 두께는 가장 깊은 바닥보다 충분히 깊다", function()
			t.expect(Map.WaterDrop).toBeGreaterThan(0)
			local deepest = math.max(Map.Coast.SeaDepth, maxRiverDepth())
			t.expect(MapBuild.Terrain.LandThickness).toBeGreaterThanOrEqual(deepest + 2 * MapBuild.Terrain.VoxelSize)
		end)

		t.test("재질 이름은 알려진 지형 재질이고 육지와 바닥이 다르다", function()
			t.expect(KNOWN_MATERIALS[MapBuild.Terrain.LandMaterial]).toBe(true)
			t.expect(KNOWN_MATERIALS[MapBuild.Terrain.BedMaterial]).toBe(true)
			t.expect(MapBuild.Terrain.LandMaterial).never.toBe(MapBuild.Terrain.BedMaterial)
		end)

		t.test(
			"심해 바닥(D-408): 어두운 암석 재질은 얕은 바다 바닥·육지와 다르고, 섞는 띠 폭은 양수 복셀 배수다",
			function()
				local terrain = MapBuild.Terrain
				t.expect(KNOWN_MATERIALS[terrain.DeepSeaBedMaterial]).toBe(true)
				t.expect(terrain.DeepSeaBedMaterial).never.toBe(terrain.BedMaterial)
				t.expect(terrain.DeepSeaBedMaterial).never.toBe(terrain.LandMaterial)
				t.expect(terrain.DeepSeaBlendWidth).toBeGreaterThan(0)
				t.expect(isMultiple(terrain.DeepSeaBlendWidth, terrain.VoxelSize)).toBe(true)
			end
		)

		t.test("상한·간격 수치가 양수다", function()
			for _, value in
				{
					MapBuild.Run.SliceBudgetSeconds,
					MapBuild.Run.ProgressPublishInterval,
					MapBuild.Run.TimeoutSeconds,
					MapBuild.Terrain.MaxOps,
					MapBuild.Terrain.MaxVoxelCells,
					MapBuild.Terrain.ChunkColumns,
					MapBuild.Terrain.VoxelCostCells,
					MapBuild.Parts.TreeGroupSize,
					MapBuild.Parts.MaxPartLength,
					MapBuild.Parts.MaxPartsPerSlice,
					MapBuild.Budget.MaxParts,
					MapBuild.Budget.MaxFolders,
					MapBuild.Budget.MaxRecordsPerFolder,
				}
			do
				t.expect(value).toBeGreaterThan(0)
			end
			t.expect(MapBuild.Parts.BridgeTopOffset).toBeGreaterThan(MapBuild.Parts.RoadTopOffset) -- 다리 끝이 도로 위에 겹쳐도 깜박이지 않는다
			t.expect(MapBuild.Parts.RoadTopOffset).toBeGreaterThan(0)
			t.expect(MapBuild.Parts.RoadEndExtend).toBeGreaterThanOrEqual(0)
			t.expect(MapBuild.Parts.MaxPartLength).toBeLessThanOrEqual(2048) -- Roblox Part.Size 축 상한
		end)

		t.test("파트 예산은 나무 상한보다 크다(기본 계획은 약 9.4천 개)", function()
			t.expect(MapBuild.Budget.MaxParts).toBeGreaterThan(Map.Forest.MaxTrees)
		end)

		t.test("폴백 위치는 맵 안이다", function()
			local half = Map.Size / 2
			t.expect(math.abs(MapBuild.Spawn.FallbackPosition.X)).toBeLessThanOrEqual(half)
			t.expect(math.abs(MapBuild.Spawn.FallbackPosition.Z)).toBeLessThanOrEqual(half)
		end)
	end)

	t.describe("3b 추가 이름·문구·디버그 키", function()
		t.test("Names 에 3b 이름이 있다", function()
			t.expect(Names.Attr.MapProgress).toBe("MapProgress")
			t.expect(Names.Attr.MapFailed).toBe("MapFailed")
			t.expect(Names.Attr.StructureId).toBe("StructureId")
			t.expect(Names.Tag.BasePad).toBe("BasePad")
		end)

		t.test("Debug 에 맵 진단 키 3개가 불리언으로 있다", function()
			for _, key in { "MapSkipTerrain", "MapSkipInstances", "MapLogVerbose" } do
				t.expect(type(Debug[key])).toBe("boolean")
			end
		end)

		t.test("Strings.MapLoading 과 Ui.MapLoading 키가 있다", function()
			t.expect(string.find(Strings.MapLoading.Loading, "%%d", 1) ~= nil).toBe(true)
			t.expect(type(Strings.MapLoading.Failed)).toBe("string")
			local ui = Ui.MapLoading
			for _, key in
				{
					"DisplayOrder",
					"AnchorY",
					"TouchSideFraction",
					"TextSize",
					"BackgroundTransparency",
					"CornerRadius",
					"FailedShowSeconds",
					"ReadyHideDelay",
					"WaitForChildTimeout",
				}
			do
				t.expect(type(ui[key])).toBe("number")
			end
			t.expect(#ui.PillSize).toBe(2)
			t.expect(ui.TouchSideFraction).toBeLessThan(0.5)
			t.expect(ui.DisplayOrder).toBeGreaterThan(Ui.FactionSelect.DisplayOrder)
		end)

		t.test("스트리밍 무결성 모드가 default.project.json 과 같다", function()
			local project = readProject()
			t.expect(project.tree.Workspace["$properties"].StreamingIntegrityMode).toBe(Game.Streaming.IntegrityMode)
		end)

		t.test(
			"TerrainPlan 역할 코드는 0~5(공기·육지·바닥·물·눈·심해 바닥)이고 서로 다르다(D-405: 눈 = 4, D-408: 심해 바닥 = 5)",
			function()
				local seen = {}
				local count = 0
				for _, code in TerrainPlan.Role do
					t.expect(seen[code]).toBeNil()
					seen[code] = true
					count += 1
					t.expect(code).toBeGreaterThanOrEqual(0)
					t.expect(code).toBeLessThanOrEqual(5)
				end
				t.expect(count).toBe(6)
				t.expect(TerrainPlan.Role.Snow).toBe(4)
				t.expect(TerrainPlan.Role.DeepBed).toBe(5)
			end
		)
	end)
end
