--!nonstrict
-- 3a단계 정합 스펙(설계자 스캐폴딩): Config.Map 이 사양 좌표를 담고 있고, Data/Assets/Names/MapKit 이 서로 맞물리는지 검사한다.
-- 구현이 없어도 통과해야 하는 "설정·계약" 검사다(docs/stages/stage-3a.md §4, §9). 사양 좌표를 바꾸면 여기서 먼저 잡힌다.
return function(t)
	local Map = t.load("shared/Config/Map")
	local MapKinds = t.load("shared/Data/MapKinds")
	local MapAssets = t.load("shared/Assets/Map")
	local MapStreams = t.load("shared/Logic/MapStreams")

	local function near(a, b, eps)
		return math.abs(a - b) <= (eps or 1e-9)
	end

	local function zoneById(id)
		for _, zone in Map.Cities.Zones do
			if zone.Id == id then
				return zone
			end
		end
		error("구역 없음: " .. id, 0)
	end

	local function baseById(id)
		for _, base in Map.Bases do
			if base.Id == id then
				return base
			end
		end
		error("기지 없음: " .. id, 0)
	end

	t.describe("Config.Map 사양 좌표", function()
		t.test("맵 한 변은 10000 studs(임시)이고 시드는 정수다", function()
			t.expect(Map.Size).toBe(10000)
			t.expect(math.floor(Map.Seed)).toBe(Map.Seed)
		end)

		t.test("동쪽 바다: 해안선 x≈0.77, 남쪽(z>0.85)에서 동쪽 x≈0.98 까지 휜다", function()
			local points = Map.Coast.Points
			t.expect(points[1].X).toBe(0.77)
			t.expect(points[#points].X).toBe(0.98)
			local zOfBend = nil
			for _, p in points do
				if p.X == 0.77 then
					zOfBend = p.Z
				end
			end
			t.expect(zOfBend).toBe(0.85)
			for i = 2, #points do
				t.expect(points[i].Z).toBeGreaterThan(points[i - 1].Z - 1e-12)
				t.expect(points[i].X).toBeGreaterThanOrEqual(points[i - 1].X) -- 동쪽으로만 휜다(해안이 서쪽으로 되돌지 않는다)
			end
			t.expect(points[1].Z).toBe(0)
			t.expect(points[#points].Z).toBe(1)
		end)

		t.test(
			"큰 강: 북서 (0.02,0.08) 에서 남동 (0.37,0.39) 를 지나 동쪽 바다(0.77, z 0.39~0.50)로 흐른다",
			function()
				local points = Map.Rivers.Main.Points
				t.expect(points[1].X).toBe(0.02)
				t.expect(points[1].Z).toBe(0.08)
				local passes = false
				for _, p in points do
					passes = passes or (p.X == 0.37 and p.Z == 0.39)
				end
				t.expect(passes).toBe(true)
				local mouth = points[#points]
				t.expect(mouth.X).toBe(Map.Coast.Points[1].X) -- 하구는 해안선 x 에 닿는다
				t.expect(near(mouth.Z - mouth.Width / 2 / Map.Size, 0.39, 1e-9)).toBe(true)
				t.expect(near(mouth.Z + mouth.Width / 2 / Map.Size, 0.5, 1e-9)).toBe(true)
				t.expect(near(mouth.Width, 0.11 * Map.Size, 1e-6)).toBe(true) -- 하구 폭 = z 0.39~0.50 전체
			end
		)

		t.test(
			"하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다(본류 폭은 하류로 갈수록 줄지 않는다)",
			function()
				local points = Map.Rivers.Main.Points
				for i = 2, #points do
					t.expect(points[i].Width).toBeGreaterThanOrEqual(points[i - 1].Width)
					t.expect(points[i].X).toBeGreaterThanOrEqual(points[i - 1].X)
				end
				t.expect(points[#points].Width).toBeGreaterThan(points[1].Width * 10)
			end
		)

		t.test(
			"(0.35,0.45) 근처에서 남쪽 지류가 (0.38,0.70)까지 이어지고, 지류는 좁다(항행 기준 미만)",
			function()
				local points = Map.Rivers.Tributary.Points
				local passes = false
				for _, p in points do
					passes = passes or (p.X == 0.35 and p.Z == 0.45)
					t.expect(p.Width).toBeLessThan(Map.NavMinWidth)
				end
				t.expect(passes).toBe(true)
				t.expect(points[#points].X).toBe(0.38)
				t.expect(points[#points].Z).toBe(0.7)
				-- 합류점은 본류 중심선 근처(지류 첫 점이 본류 점 중 하나에서 0.05 이내)
				local first = points[1]
				local closest = math.huge
				for _, p in Map.Rivers.Main.Points do
					closest = math.min(closest, math.sqrt((p.X - first.X) ^ 2 + (p.Z - first.Z) ^ 2))
				end
				t.expect(closest).toBeLessThan(0.05)
			end
		)

		t.test("항행 기준 폭: 본류 상류는 기준 미만, 하구는 기준 이상", function()
			local points = Map.Rivers.Main.Points
			t.expect(points[1].Width).toBeLessThan(Map.NavMinWidth)
			t.expect(points[#points].Width).toBeGreaterThan(Map.NavMinWidth)
			t.expect(Map.MaxBridgeLength).toBeGreaterThan(0)
		end)

		t.test("대도시1 세 구역과 대도시2 사각형이 사양 좌표 그대로다", function()
			local north, south, west, city2 =
				zoneById("City1North"), zoneById("City1South"), zoneById("City1West"), zoneById("City2")
			t.expect({ north.X0, north.X1, north.Z0, north.Z1 }).toEqual({ 0.23, 0.77, 0.21, 0.39 })
			t.expect({ south.X0, south.X1, south.Z0, south.Z1 }).toEqual({ 0.37, 0.77, 0.5, 0.63 })
			t.expect({ west.X0, west.X1, west.Z0, west.Z1 }).toEqual({ 0.18, 0.27, 0.33, 0.6 })
			t.expect({ city2.X0, city2.X1, city2.Z0, city2.Z1 }).toEqual({ 0.04, 0.32, 0.73, 0.97 })
			t.expect(north.City).toBe("City1")
			t.expect(city2.City).toBe("City2")
			t.expect(#Map.Cities.Zones).toBe(4)
		end)

		t.test("군사기지 5곳이 사양 좌표 그대로다(북부/북서/남서/남부 공군/해군)", function()
			t.expect(#Map.Bases).toBe(5)
			local expected = {
				BaseNorth = { 0.55, 0.07, "Ground" },
				BaseNorthwest = { 0.08, 0.45, "Ground" },
				BaseSouthwest = { 0.42, 0.8, "Ground" },
				BaseAir = { 0.6, 0.93, "Air" },
				BaseNaval = { 0.74, 0.72, "Naval" },
			}
			for id, want in expected do
				local base = baseById(id)
				t.expect(base.X).toBe(want[1])
				t.expect(base.Z).toBe(want[2])
				t.expect(base.Kind).toBe(want[3])
			end
		end)

		t.test("마을: 15곳 안팎(13~17 허용), 집 5~15채", function()
			local towns = Map.Towns
			t.expect(towns.Count).toBe(15)
			t.expect(towns.CountMin).toBe(13)
			t.expect(towns.CountMax).toBe(17)
			t.expect(towns.HousesMin).toBe(5)
			t.expect(towns.HousesMax).toBe(15)
		end)
	end)

	t.describe("Config.Map 내부 정합", function()
		t.test(
			"기지 종류 템플릿이 모든 기지 종류에 있고 구조물 ID 가 유일하며 종류가 등록되어 있다",
			function()
				for _, kind in MapKinds.BaseKinds do
					local template = Map.BaseKinds[kind]
					t.expect(template).never.toBeNil()
					local seen = {}
					for _, structure in template.Structures do
						t.expect(seen[structure.Id]).toBeNil()
						seen[structure.Id] = true
						t.expect(MapKinds.StructureKinds[structure.Kind]).never.toBeNil()
						t.expect(structure.Hp).toBeGreaterThan(0)
					end
					t.expect(#template.SoldierPads).toBeGreaterThan(0)
					t.expect(#template.AntiAirSlots).toBeGreaterThan(0)
					t.expect(#template.SummonPads).toBeGreaterThan(0)
				end
				for _, base in Map.Bases do
					t.expect(Map.BaseKinds[base.Kind]).never.toBeNil()
					t.expect(({ N = true, S = true, E = true, W = true })[base.GateSide]).toBe(true)
				end
				-- 공군기지는 활주로, 해군기지는 부두 설정이 있다
				local hasRunway = false
				for _, structure in Map.BaseKinds.Air.Structures do
					hasRunway = hasRunway or structure.Kind == "Runway"
				end
				t.expect(hasRunway).toBe(true)
				t.expect(Map.BaseKinds.Naval.Pier.Width).toBeGreaterThan(0)
				t.expect(#Map.BaseKinds.Naval.ShipSpawnOffsets).toBeGreaterThan(0)
			end
		)

		t.test(
			"도시 건물 종류 3종의 범위가 올바르고 한 변 최대가 부지(블록)에 들어간다",
			function()
				local cities = Map.Cities
				for _, kind in MapKinds.UrbanKindOrder do
					local k = cities.Kinds[kind]
					t.expect(k).never.toBeNil()
					t.expect(k.FloorsMin).toBeLessThanOrEqual(k.FloorsMax)
					t.expect(k.SideMin).toBeLessThanOrEqual(k.SideMax)
					-- 블록 안 최소 부지 한 변 = (BlockSize - RoadWidth) / LotsPerAxisMax. 건물은 여백을 두고 거기에 들어가야 한다(크기는 부지에 맞춰 줄이므로 SideMin 만 보장)
					local lot = (cities.BlockSize - cities.RoadWidth) / cities.LotsPerAxisMax - 2 * cities.LotMargin
					t.expect(k.SideMin).toBeLessThanOrEqual(lot)
				end
				t.expect(cities.CoreRing).toBeLessThan(cities.MidRing)
				t.expect(cities.LotsPerAxisMin).toBeLessThanOrEqual(cities.LotsPerAxisMax)
			end
		)

		t.test("종류별 범위 키(최소 <= 최대)와 예산 상한이 정합한다", function()
			t.expect(Map.Towns.HouseSideMin).toBeLessThanOrEqual(Map.Towns.HouseSideMax)
			t.expect(Map.Towns.HouseFloorsMin).toBeLessThanOrEqual(Map.Towns.HouseFloorsMax)
			t.expect(Map.Forest.TreesPerClusterMin).toBeLessThanOrEqual(Map.Forest.TreesPerClusterMax)
			t.expect(Map.Forest.HeightMin).toBeLessThanOrEqual(Map.Forest.HeightMax)
			t.expect(Map.Forest.DiameterMin).toBeLessThanOrEqual(Map.Forest.DiameterMax)
			-- 설정대로 만들면 나무 최대 수가 상한 안에 들어온다(상한은 안전망이지 평소에 닿는 값이 아니다)
			t.expect(Map.Forest.ClusterCount * Map.Forest.TreesPerClusterMax).toBeLessThanOrEqual(Map.Forest.MaxTrees)
			t.expect(Map.Forest.MaxTrees).toBeLessThanOrEqual(Map.Budget.MaxEstimatedParts)
			t.expect(Map.Spawn.MaxVehicleSpawns).toBeGreaterThan(0)
			t.expect(Map.Roads.WideRiverWidth).toBeGreaterThan(Map.NavMinWidth)
			t.expect(Map.Raster.CellSize).toBeLessThan(Map.Rivers.Tributary.Points[1].Width) -- 가장 좁은 강보다 셀이 작아야 지류가 격자에서 끊기지 않는다
			t.expect(Map.Raster.BedStep * 255).toBeGreaterThan(math.max(Map.Coast.SeaDepth, Map.Rivers.MaxDepth)) -- 바닥 깊이 바이트 범위
		end)

		t.test("Data 의 에셋 ID 가 전부 Assets/Map 에 등록되어 있다", function()
			local function expectAsset(id)
				t.expect(MapAssets[id]).never.toBeNil()
			end
			for _, info in MapKinds.BuildingKinds do
				expectAsset(info.Asset)
			end
			for _, info in MapKinds.RoadKinds do
				expectAsset(info.Asset)
			end
			for _, info in MapKinds.StructureKinds do
				expectAsset(info.Asset)
			end
			for _, info in MapKinds.PadKinds do
				expectAsset(info.Asset)
			end
			expectAsset(MapKinds.BridgeAsset)
			expectAsset(MapKinds.TreeAsset)
		end)

		t.test("수가 많은 에셋(건물·집·나무·도로·다리)은 이름표를 끈다", function()
			for _, id in
				{
					"MapBuilding_CityLow",
					"MapBuilding_CityMid",
					"MapBuilding_CityHigh",
					"MapBuilding_House",
					"MapTree",
					"MapRoad_Segment",
					"MapRoad_Bridge",
				}
			do
				t.expect(MapAssets[id].ShowLabel).toBe(false)
			end
		end)

		t.test("항행 마스크 클래스 바이트 값은 0~3 이고 서로 다르다", function()
			local seen = {}
			for _, value in MapKinds.WaterClass do
				t.expect(seen[value]).toBeNil()
				seen[value] = true
				t.expect(value >= 0 and value <= 3).toBe(true)
			end
			t.expect(MapKinds.WaterClass.Land).toBe(0)
		end)

		t.test("스트림 이름 상수는 서로 달라서 같은 난수 수열을 공유하지 않는다", function()
			local seen = {}
			for key, name in MapStreams.Names do
				t.expect(seen[name]).toBeNil()
				seen[name] = key
			end
		end)
	end)

	t.describe("MapKit(Roblox 용·Lune 용)", function()
		local function kitKeys(path)
			local keys = {}
			for line in string.gmatch(t.readFile(path), "[^\r\n]+") do
				local key = string.match(line, "^%s*([%w_]+)%s*=%s*[%w_]*%(?")
				if key ~= nil and (string.find(line, "require(", 1, true) or string.find(line, "load(", 1, true)) then
					table.insert(keys, key)
				end
			end
			table.sort(keys)
			return keys
		end

		t.test("두 MapKit 의 키가 같다", function()
			local roblox = kitKeys("src/shared/MapKit.luau")
			local lune = kitKeys("tests/support/MapKit.luau")
			t.expect(#roblox).toBeGreaterThan(10)
			t.expect(roblox).toEqual(lune)
		end)
	end)
end
