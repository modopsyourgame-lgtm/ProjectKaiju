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

	-- 정규화 좌표 (X, Z) 가 Kind = "Lake" 인 물길(호수 본체 + 만, D-380) 어딘가의 안(중심선까지 거리 <= 보간 폭 / 2)인가. 거리·폭은 studs.
	local function insideLake(X, Z)
		local size = Map.Size
		for _, id in Map.Rivers.Order do
			local def = Map.Rivers[id]
			if def.Kind == "Lake" then
				for i = 1, #def.Points - 1 do
					local a, b = def.Points[i], def.Points[i + 1]
					local dx, dz = (b.X - a.X) * size, (b.Z - a.Z) * size
					local px, pz = (X - a.X) * size, (Z - a.Z) * size
					local u = math.clamp((px * dx + pz * dz) / (dx * dx + dz * dz), 0, 1)
					local dist = math.sqrt((px - dx * u) ^ 2 + (pz - dz * u) ^ 2)
					if dist <= (a.Width + (b.Width - a.Width) * u) / 2 then
						return true
					end
				end
			end
		end
		return false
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
		t.test("맵 한 변은 15000 studs(임시, D-382: 10000 의 1.5배)이고 시드는 정수다", function()
			t.expect(Map.Size).toBe(15000)
			t.expect(math.floor(Map.Seed)).toBe(Map.Seed)
		end)

		t.test(
			"바다: 동쪽 x ≥ 0.80, 남쪽 z ≥ 0.88 이고 두 해안선은 모서리 (0.80, 0.88) 에서 만난다",
			function()
				local east = Map.Coast.Points
				t.expect(east[1].X).toBe(0.8)
				t.expect(east[#east].X).toBe(0.8) -- 동쪽 해안은 곧게 내려가는 x 0.80 (불규칙은 Jitter 가 육지 쪽으로만 흔든다)
				t.expect(east[1].Z).toBe(0)
				t.expect(east[#east].Z).toBe(0.88) -- 남쪽 바다 시작 z 0.88 에서 끝난다
				for i = 2, #east do
					t.expect(east[i].Z).toBeGreaterThan(east[i - 1].Z) -- z 오름차순(북 → 남)
				end
				local south = Map.Coast.South.Points
				t.expect(south[1].X).toBe(0)
				t.expect(south[#south].X).toBe(0.8)
				for i, p in south do
					t.expect(p.Z).toBe(0.88)
					if i > 1 then
						t.expect(p.X).toBeGreaterThan(south[i - 1].X) -- x 오름차순(서 → 동)
					end
				end
				t.expect({ east[#east].X, east[#east].Z }).toEqual({ south[#south].X, south[#south].Z }) -- 모서리가 같다
				t.expect(Map.Coast.Jitter.Amplitude).toBeGreaterThan(0)
				t.expect(Map.Coast.Jitter.Amplitude).toBeLessThan(0.05 * Map.Size) -- 흔들림은 해안 위치(±)가 아니라 굴곡일 뿐이다
				t.expect(Map.Coast.SeaDepth).toBeGreaterThan(0)
				t.expect(Map.Coast.ShoreRampWidth).toBeGreaterThan(0)
			end
		)

		t.test(
			"내해(만): 남쪽 바다에서 x 0.42~0.62 로 들어와 머리 (0.52, 0.50) 까지 뻗는다",
			function()
				local bay = Map.Coast.Bay.Points
				t.expect({ bay[1].X, bay[1].Z }).toEqual({ 0.42, 0.88 }) -- 서쪽 입구(남쪽 해안선 위)
				t.expect({ bay[#bay].X, bay[#bay].Z }).toEqual({ 0.62, 0.88 }) -- 동쪽 입구
				local head = nil
				for _, p in bay do
					t.expect(p.X).toBeGreaterThanOrEqual(0.42)
					t.expect(p.X).toBeLessThanOrEqual(0.62)
					t.expect(p.Z).toBeGreaterThanOrEqual(0.5) -- 머리가 가장 북쪽이다
					if p.X == 0.52 and p.Z == 0.5 then
						head = p
					end
				end
				t.expect(head ~= nil).toBe(true)
				-- D-380: 머리는 둥글다 — 머리 둘레 반지름 0.04 안(머리 중심 (0.52, 0.54))의 반원 위에 점이 7개 이상 있다(뾰족한 삼각형이 아니다)
				local onArc = 0
				for _, p in bay do
					if p.Z <= 0.54 and near(math.sqrt((p.X - 0.52) ^ 2 + (p.Z - 0.54) ^ 2), 0.04, 1e-3) then
						onArc += 1
					end
				end
				t.expect(onArc).toBeGreaterThanOrEqual(7)
			end
		)

		t.test("섬 3개: 소형 (0.90, 0.20)·중형 (0.92, 0.62)·소형 (0.85, 0.95), 모두 바다 안", function()
			local expected = {
				IslandNE = { 0.9, 0.2 },
				IslandE = { 0.92, 0.62 },
				IslandSE = { 0.85, 0.95 },
			}
			t.expect(#Map.Coast.Islands).toBe(3)
			for _, island in Map.Coast.Islands do
				local want = expected[island.Id]
				t.expect(want ~= nil).toBe(true)
				t.expect({ island.X, island.Z }).toEqual(want)
				t.expect(island.Radius).toBeGreaterThan(0)
				-- 섬 전체(반지름 흔들림 포함)가 동쪽 x ≥ 0.80 또는 남쪽 z ≥ 0.88 바다 안에 있고 맵 안에 있다
				local reach = island.Radius * (1 + island.Irregular) / Map.Size
				local inEast = island.X - reach > 0.8
				local inSouth = island.Z - reach > 0.88
				t.expect(inEast or inSouth).toBe(true)
				t.expect(island.X + reach).toBeLessThanOrEqual(1)
				t.expect(island.Z + reach).toBeLessThanOrEqual(1)
			end
			-- 소형 < 중형
			local radius = {}
			for _, island in Map.Coast.Islands do
				radius[island.Id] = island.Radius
			end
			t.expect(radius.IslandNE).toBeLessThan(radius.IslandE)
			t.expect(radius.IslandSE).toBeLessThan(radius.IslandE)
		end)

		t.test(
			"큰 강: 북서 호수 쪽에서 (0.45, 0.30) 을 지나 동쪽 바다 하구(0.80, z 0.28~0.34)로 흐른다",
			function()
				local points = Map.Rivers.Main.Points
				t.expect(Map.Rivers.Main.Kind).toBe("Main")
				local passes = false
				local estuary = nil
				for _, p in points do
					passes = passes or (p.X == 0.45 and p.Z == 0.3)
					if p.X == 0.78 then
						estuary = p
					end
				end
				t.expect(passes).toBe(true)
				-- 하구: 중심 z 0.31(해안 x 0.80 바로 안쪽 제어점). 폭은 실제 크기 600 studs 다(10000 맵에서는 0.06 × Size = z 0.28 ~ 0.34 전체였다).
				-- D-382: 맵을 1.5배로 키울 때 강 폭은 늘리지 않기로 했으므로 600 그대로이고 정규화로는 z 0.29 ~ 0.33(0.04 × Size)이다.
				t.expect(estuary ~= nil).toBe(true)
				t.expect(near(estuary.Z, 0.31, 1e-9)).toBe(true)
				t.expect(estuary.Width).toBe(600)
				t.expect(near(estuary.Width, 0.04 * Map.Size, 1e-6)).toBe(true)
				-- 끝 제어점은 바다 안(해안 x 0.80 너머)이라 하구가 바다와 끊김 없이 이어진다
				t.expect(points[#points].X).toBeGreaterThan(Map.Coast.Points[1].X)
				-- 시작은 북서 호수 안(D-380: 본체 + 만 물길 안)
				t.expect(insideLake(points[1].X, points[1].Z)).toBe(true)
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
				t.expect(points[#points].Width).toBeGreaterThanOrEqual(points[1].Width * 2) -- 하구는 상류의 2배 이상
			end
		)

		t.test(
			"호수(D-380): 북서 사양 중심 (0.22, 0.25) 둘레의 불규칙한 호안선 — 본체 4점(폭 1100~1300) + 북·남·서 만 각 2점(폭 400~700), 모두 Kind Lake",
			function()
				local lake = Map.Rivers.Lake
				t.expect(lake.Kind).toBe("Lake")
				t.expect(#lake.Points).toBe(4)
				for _, p in lake.Points do
					t.expect(p.Width).toBeGreaterThanOrEqual(1100)
					t.expect(p.Width).toBeLessThanOrEqual(1300)
					-- 본체 점은 사양 호수 중심 (0.22, 0.25) 둘레(0.06 이내)에 있다
					t.expect(math.sqrt((p.X - 0.22) ^ 2 + (p.Z - 0.25) ^ 2)).toBeLessThan(0.06)
				end
				for _, id in { "LakeNorth", "LakeSouth", "LakeWest" } do
					local lobe = Map.Rivers[id]
					t.expect(lobe.Kind).toBe("Lake")
					t.expect(#lobe.Points).toBe(2)
					for _, p in lobe.Points do
						t.expect(p.Width).toBeGreaterThanOrEqual(400)
						t.expect(p.Width).toBeLessThanOrEqual(700)
					end
				end
				-- 사양 호수 중심은 호수 안이고, 호수 물길(본체·만)은 모든 점이 항행 기준 폭 이상이다
				t.expect(insideLake(0.22, 0.25)).toBe(true)
				for _, id in Map.Rivers.Order do
					if Map.Rivers[id].Kind == "Lake" then
						for _, p in Map.Rivers[id].Points do
							t.expect(p.Width).toBeGreaterThanOrEqual(Map.NavMinWidth)
						end
					end
				end
			end
		)

		t.test(
			"운하: 호수 남쪽 끝 (0.22, 0.33) 에서 (0.30, 0.55) 를 지나 내해 만 머리 (0.52, 0.50) 에 합류, 전 구간 항행 가능",
			function()
				local canal = Map.Rivers.Canal
				t.expect(canal.Kind).toBe("Canal")
				local points = canal.Points
				local south, passes = false, false
				for _, p in points do
					south = south or (p.X == 0.22 and p.Z == 0.33)
					passes = passes or (p.X == 0.3 and p.Z == 0.55)
					t.expect(p.Width).toBeGreaterThanOrEqual(Map.NavMinWidth) -- 큰 배가 지나다닌다
				end
				t.expect(south).toBe(true)
				t.expect(passes).toBe(true)
				local last = points[#points]
				t.expect({ last.X, last.Z }).toEqual({ 0.52, 0.5 }) -- 만 머리
				t.expect(near(last.Width, 260, 1e-9)).toBe(true)
			end
		)

		t.test(
			"좁은 지류 둘(StreamWest 서쪽 산지 → 호수, StreamNorth 북쪽 구릉 → 큰 강)은 항행 기준 미만이다",
			function()
				local west, north = Map.Rivers.StreamWest, Map.Rivers.StreamNorth
				t.expect(west.Kind).toBe("Stream")
				t.expect(north.Kind).toBe("Stream")
				for _, stream in { west, north } do
					for _, p in stream.Points do
						t.expect(p.Width).toBeLessThan(Map.NavMinWidth)
					end
				end
				-- 서쪽 지류는 호수 안에서 끝난다(끝점이 호수 물길(본체·서쪽 만 등) 안)
				local westEnd = west.Points[#west.Points]
				t.expect(insideLake(westEnd.X, westEnd.Z)).toBe(true)
				-- 북쪽 지류는 큰 강 안에서 끝난다(끝점이 본류 중심선에서 본류 반폭 이내)
				local northEnd = north.Points[#north.Points]
				local closest = math.huge
				local halfWidth = 0
				for i = 1, #Map.Rivers.Main.Points - 1 do
					local a, b = Map.Rivers.Main.Points[i], Map.Rivers.Main.Points[i + 1]
					if northEnd.X >= a.X and northEnd.X <= b.X then
						local u = (northEnd.X - a.X) / (b.X - a.X)
						closest = math.abs(northEnd.Z - (a.Z + (b.Z - a.Z) * u))
						halfWidth = (a.Width + (b.Width - a.Width) * u) / 2 / Map.Size
					end
				end
				t.expect(closest).toBeLessThan(halfWidth)
			end
		)

		t.test(
			"물길 순서(Order)가 Main·Canal·Lake·LakeNorth·LakeSouth·LakeWest·StreamWest·StreamNorth 이고 모두 정의돼 있다",
			function()
				t.expect(Map.Rivers.Order).toEqual({
					"Main",
					"Canal",
					"Lake",
					"LakeNorth",
					"LakeSouth",
					"LakeWest",
					"StreamWest",
					"StreamNorth",
				})
				for _, id in Map.Rivers.Order do
					t.expect(Map.Rivers[id]).never.toBeNil()
					t.expect(#Map.Rivers[id].Points).toBeGreaterThanOrEqual(2)
				end
			end
		)

		t.test(
			"항행 기준 폭: 큰 강·운하·호수는 기준 이상, 지류는 기준 미만, 가장 큰 함선이 지난다",
			function()
				for _, id in { "Main", "Canal", "Lake", "LakeNorth", "LakeSouth", "LakeWest" } do
					for _, p in Map.Rivers[id].Points do
						t.expect(p.Width).toBeGreaterThanOrEqual(Map.NavMinWidth)
					end
				end
				for _, id in { "StreamWest", "StreamNorth" } do
					for _, p in Map.Rivers[id].Points do
						t.expect(p.Width).toBeLessThan(Map.NavMinWidth)
					end
				end
				-- 가장 큰 함선(폭)이 양옆 여유를 두고 지난다 + 회항 구역(원)이 들어가는 넓은 물(호수·하구·내해)
				t.expect(Map.NavMinWidth).toBeGreaterThanOrEqual(Map.Ships.MaxWidth * Map.Ships.ClearanceFactor)
				for _, p in Map.Rivers.Lake.Points do -- 호수 본체는 모든 점의 폭이 회항 구역 지름 이상이다
					t.expect(p.Width).toBeGreaterThanOrEqual(Map.Ships.TurnBasinDiameter)
				end
				t.expect(Map.Ships.MaxLength).toBeGreaterThan(Map.Ships.MaxWidth)
				t.expect(Map.BridgeClearance).toBeGreaterThan(0)
				t.expect(Map.Roads.NavBridgeCost).toBeGreaterThan(Map.Roads.RiverCost) -- 항행 물길 다리는 일반 다리보다 비싸다
				t.expect(Map.MaxBridgeLength).toBeGreaterThan(0)
			end
		)

		t.test("세 지역(북서 봉우리·서쪽 산지·북쪽 구릉)이 사양 위치에 있다", function()
			local expected = {
				NorthwestPeak = { 0.05, 0.1, "Peak" },
				WestMountains = { 0.07, 0.45, "Mountain" },
				NorthHills = { 0.55, 0.09, "Hills" },
			}
			for id, want in expected do
				local region = Map.Regions[id]
				t.expect(region).never.toBeNil()
				t.expect({ region.X, region.Z, region.Kind }).toEqual(want)
				t.expect(region.Radius).toBeGreaterThan(0)
			end
		end)

		t.test(
			"대도시 3곳(항구 2구역·내해 3구역·호수 1구역) 구역 6개가 사양 좌표 그대로다",
			function()
				-- 사각형 = X0, X1, Z0, Z1 (정규화)
				local expected = {
					HarborNorth = { "Harbor", 0.62, 0.8, 0.16, 0.275 },
					HarborSouth = { "Harbor", 0.62, 0.8, 0.345, 0.4 },
					InnerNorth = { "Inner", 0.38, 0.66, 0.44, 0.495 },
					InnerEast = { "Inner", 0.605, 0.66, 0.505, 0.66 },
					InnerWest = { "Inner", 0.38, 0.45, 0.59, 0.66 },
					LakeCity = { "Lake", 0.28, 0.4, 0.15, 0.32 },
				}
				t.expect(#Map.Cities.Zones).toBe(6)
				for id, want in expected do
					local zone = zoneById(id)
					t.expect(zone.City).toBe(want[1])
					t.expect({ zone.X0, zone.X1, zone.Z0, zone.Z1 }).toEqual({ want[2], want[3], want[4], want[5] })
				end
				-- 항구 대도시는 하구 양안(바다 x 0.80 에 닿고 강 z 0.28~0.34 를 사이에 둔다)
				t.expect(zoneById("HarborNorth").Z1).toBeLessThanOrEqual(0.28)
				t.expect(zoneById("HarborSouth").Z0).toBeGreaterThanOrEqual(0.34)
				t.expect(zoneById("HarborNorth").X1).toBe(Map.Coast.Points[1].X)
			end
		)

		t.test(
			"군사기지 5곳이 사양 좌표 그대로다(북부/북서/공군/내해 해군/동해안 해군)",
			function()
				t.expect(#Map.Bases).toBe(5)
				local expected = {
					BaseNorth = { 0.5, 0.07, "Ground" },
					BaseNorthwest = { 0.1, 0.5, "Ground" },
					BaseAir = { 0.2, 0.78, "Air" },
					BaseSouthwest = { 0.36, 0.78, "Naval" },
					BaseNaval = { 0.76, 0.62, "Naval" },
				}
				for id, want in expected do
					local base = baseById(id)
					t.expect(base.X).toBe(want[1])
					t.expect(base.Z).toBe(want[2])
					t.expect(base.Kind).toBe(want[3])
				end
				-- 계획이 기지를 Config 순서대로 담는다(스폰 라운드로빈도 이 순서)
				local order = {}
				for _, base in Map.Bases do
					table.insert(order, base.Id)
				end
				t.expect(order).toEqual({ "BaseNorth", "BaseNorthwest", "BaseAir", "BaseSouthwest", "BaseNaval" })
			end
		)

		t.test(
			"마을: 15곳 안팎(13~17 허용), 집 5~15채, 지역 몫(해안·강가 4 / 섬 2 / 산지·구릉 3)",
			function()
				local towns = Map.Towns
				t.expect(towns.Count).toBe(15)
				t.expect(towns.CountMin).toBe(13)
				t.expect(towns.CountMax).toBe(17)
				t.expect(towns.HousesMin).toBe(5)
				t.expect(towns.HousesMax).toBe(15)
				t.expect(towns.MinByRegion).toEqual({ Waterside = 4, Island = 2, Highland = 3 })
				-- 몫(Quotas)이 최소 몫(MinByRegion)을 채우고 합이 Count 를 넘지 않는다(나머지는 어디든)
				local sum = 0
				for _, quota in towns.Quotas do
					t.expect(quota.Count).toBeGreaterThanOrEqual(towns.MinByRegion[quota.Id])
					sum += quota.Count
				end
				t.expect(sum).toBeLessThanOrEqual(towns.Count)
			end
		)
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
			local narrowest = math.huge
			for _, id in Map.Rivers.Order do
				for _, p in Map.Rivers[id].Points do
					narrowest = math.min(narrowest, p.Width)
				end
			end
			t.expect(Map.Raster.CellSize).toBeLessThan(narrowest) -- 가장 좁은 강(개울)보다 셀이 작아야 지류가 격자에서 끊기지 않는다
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
