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

	t.describe("Config.Map 사양 좌표(D-405 새 배치 v3)", function()
		local function riverEnds(id)
			local points = Map.Rivers[id].Points
			return points[1], points[#points]
		end

		t.test("맵 한 변은 15000 studs(임시, D-382: 10000 의 1.5배)이고 시드는 정수다", function()
			t.expect(Map.Size).toBe(15000)
			t.expect(math.floor(Map.Seed)).toBe(Map.Seed)
		end)

		t.test(
			"바다는 동쪽: 해안선은 x 0.62~0.72 사이에서 들쭉날쭉하고 북쪽 끝에서 남쪽 끝(z 1.0)까지 z 오름차순이다. 남쪽 해안·내해 키는 없다",
			function()
				local east = Map.Coast.Points
				t.expect(east[1].Z).toBe(0)
				t.expect(east[#east].Z).toBe(1)
				t.expect(Map.Coast.South).toBeNil()
				t.expect(Map.Coast.Bay).toBeNil()
				local lowest, highest = math.huge, -math.huge
				for i, p in east do
					if i > 1 then
						t.expect(p.Z).toBeGreaterThan(east[i - 1].Z)
					end
					-- 큰 강 A 의 동쪽 만(머리 0.598)·남쪽 만(머리 0.42)을 뺀 해안선은 x 0.56~0.72 안이다
					if p.Z < 0.65 then
						t.expect(p.X).toBeGreaterThanOrEqual(0.56)
					end
					lowest, highest = math.min(lowest, p.X), math.max(highest, p.X)
				end
				t.expect(highest).toBeLessThanOrEqual(0.72)
				t.expect(highest).toBeGreaterThanOrEqual(0.7)
				t.expect(lowest).toBe(0.42) -- 남쪽 만 머리
				t.expect(Map.Coast.Jitter.Amplitude).toBeGreaterThan(0)
				t.expect(Map.Coast.Jitter.Amplitude).toBeLessThan(0.05 * Map.Size) -- 흔들림은 해안 위치(±)가 아니라 굴곡일 뿐이다
				t.expect(Map.Coast.SeaDepth).toBeGreaterThan(0)
				t.expect(Map.Coast.ShoreRampWidth).toBeGreaterThan(0)
				t.expect(Map.Coast.DeepSea.X).toBe(0.88) -- 심해 x >= 0.88
			end
		)

		t.test(
			"좁은 피오르 2곳(z 0.29, z 0.61)·큰 강 A 동쪽 만(머리 x 0.598)·남쪽 만 머리 (0.42, 0.925) 가 해안선에 있다",
			function()
				local east = Map.Coast.Points
				-- 피오르 = 머리(좌우 두 칸 이웃보다 x 가 0.04 이상 작은 점)
				local fjords = {}
				for i = 3, #east - 2 do
					if east[i - 2].X - east[i].X >= 0.04 and east[i + 2].X - east[i].X >= 0.04 then
						table.insert(fjords, east[i])
					end
				end
				t.expect(#fjords).toBe(2)
				t.expect(math.floor(fjords[1].Z * 100 + 0.5)).toBe(29)
				t.expect(math.floor(fjords[2].Z * 100 + 0.5)).toBe(61)
				local hasBayHead, hasGulfHead = false, false
				for _, p in east do
					hasBayHead = hasBayHead or (p.X == 0.598 and p.Z == 0.465)
					hasGulfHead = hasGulfHead or (p.X == 0.42 and p.Z == 0.925)
				end
				t.expect(hasBayHead).toBe(true)
				t.expect(hasGulfHead).toBe(true)
			end
		)

		t.test(
			"섬 12개(10~14): 큰 섬 둘은 북동 (0.75, 0.17)·동쪽 중간 (0.74, 0.62), 나머지는 x 0.66~0.92 의 중소형이고 서로·본토와 항행 기준 폭 이상 떨어져 있다",
			function()
				local islands = Map.Coast.Islands
				t.expect(#islands >= 10 and #islands <= 14).toBe(true)
				local byId = {}
				for _, island in islands do
					byId[island.Id] = island
					t.expect(island.X).toBeGreaterThanOrEqual(0.64)
					t.expect(island.X).toBeLessThanOrEqual(0.92)
					t.expect(island.Radius).toBeGreaterThan(0)
					local reach = island.Radius * (1 + island.Irregular) / Map.Size
					t.expect(island.X + reach).toBeLessThanOrEqual(1)
					t.expect(island.Z + reach).toBeLessThanOrEqual(1)
				end
				t.expect({ byId.IslandNE.X, byId.IslandNE.Z }).toEqual({ 0.75, 0.17 })
				t.expect({ byId.IslandE.X, byId.IslandE.Z }).toEqual({ 0.74, 0.62 })
				for _, island in islands do
					if island.Id ~= "IslandNE" and island.Id ~= "IslandE" then
						t.expect(island.Radius).toBeLessThan(byId.IslandNE.Radius) -- 큰 섬 둘이 가장 크다
						t.expect(island.Radius).toBeLessThan(byId.IslandE.Radius)
					end
				end
				-- 섬 사이·섬과 본토 사이 물길 폭: 계획으로 지은 해안에서 잰다(tests/support/MapInvariants.islandGaps)
				local MapPlan = t.load("shared/Logic/MapPlan")
				local Kit = require("../../support/MapKit")
				local Inv = require("../../support/MapInvariants")
				local plan = MapPlan.build(Map, { Kit = Kit })
				t.expect(Inv.islandGaps(plan).Min).toBeGreaterThanOrEqual(Map.NavMinWidth)
			end
		)

		t.test(
			"큰 강 3개(A·B·C)는 전 구간 항행 가능이고 A 는 동쪽 만 하구 → 합류점 (0.38, 0.40) → 북쪽 호수, B 는 호수 → 북동 하구 (0.66, 0.21), C 는 합류점 → (0.30, 0.65) → 남쪽 만 하구 (0.46, 0.90)",
			function()
				for _, id in { "RiverA", "RiverB", "RiverC" } do
					t.expect(Map.Rivers[id].Kind).toBe("Main")
					for _, p in Map.Rivers[id].Points do
						t.expect(p.Width).toBeGreaterThanOrEqual(Map.NavMinWidth)
					end
				end
				-- A: 하구(동쪽 만, x 0.6~0.66) → (0.38, 0.40) 을 지나 → 호수 안에서 끝난다
				local aStart, aEnd = riverEnds("RiverA")
				t.expect(aStart.X >= 0.6 and aStart.X <= 0.66 and near(aStart.Z, 0.455, 0.01)).toBe(true)
				local passesConfluence = false
				for _, p in Map.Rivers.RiverA.Points do
					passesConfluence = passesConfluence or (p.X == 0.38 and p.Z == 0.4)
				end
				t.expect(passesConfluence).toBe(true)
				t.expect(insideLake(aEnd.X, aEnd.Z)).toBe(true)
				-- B: 호수 안에서 시작해 북동 해안(해안 x 약 0.64)을 지나 바다 안에서 끝난다
				local bStart, bEnd = riverEnds("RiverB")
				t.expect(insideLake(bStart.X, bStart.Z)).toBe(true)
				t.expect(near(bEnd.Z, 0.21, 0.01) and bEnd.X >= 0.66).toBe(true)
				-- C: 합류점에서 시작해 (0.30, 0.65) 를 지나 남쪽 만(하구 (0.46, 0.90) 근처)에서 끝난다
				local cStart, cEnd = riverEnds("RiverC")
				t.expect({ cStart.X, cStart.Z }).toEqual({ 0.38, 0.4 })
				local passesSouthwest = false
				for _, p in Map.Rivers.RiverC.Points do
					passesSouthwest = passesSouthwest or (p.X == 0.3 and p.Z == 0.65)
				end
				t.expect(passesSouthwest).toBe(true)
				t.expect(near(cEnd.X, 0.49, 0.04) and near(cEnd.Z, 0.92, 0.04)).toBe(true)
				-- 하류(바다 쪽)가 상류보다 넓거나 같다
				t.expect(Map.Rivers.RiverB.Points[#Map.Rivers.RiverB.Points].Width)
					.toBeGreaterThanOrEqual(Map.Rivers.RiverB.Points[1].Width)
				t.expect(Map.Rivers.RiverC.Points[#Map.Rivers.RiverC.Points].Width)
					.toBeGreaterThanOrEqual(Map.Rivers.RiverC.Points[1].Width)
			end
		)

		t.test(
			"호수·합류 못: 북쪽 호수 중심 (0.38, 0.15) 둘레 불규칙한 호안선(본체 + 북·서 만), 합류점 못은 지름 1000 이상이고 모두 Kind Lake",
			function()
				local lake = Map.Rivers.LakeNorth
				t.expect(lake.Kind).toBe("Lake")
				for _, p in lake.Points do
					t.expect(p.Width).toBeGreaterThanOrEqual(Map.Ships.TurnBasinDiameter) -- 본체는 모든 점의 폭이 회항 구역 지름 이상
					t.expect(math.sqrt((p.X - 0.38) ^ 2 + (p.Z - 0.15) ^ 2)).toBeLessThan(0.04)
				end
				for _, id in { "LakeNorthBay", "LakeNorthWest" } do
					t.expect(Map.Rivers[id].Kind).toBe("Lake")
					t.expect(#Map.Rivers[id].Points).toBe(2)
				end
				for _, p in Map.Rivers.Confluence.Points do
					t.expect(p.Width).toBeGreaterThanOrEqual(Map.Ships.TurnBasinDiameter)
				end
				t.expect(Map.Rivers.Confluence.Kind).toBe("Lake")
				t.expect(insideLake(0.38, 0.15)).toBe(true)
				t.expect(insideLake(0.38, 0.4)).toBe(true) -- 합류점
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
			"좁은 지류 8개(Stream, 항행 불가 폭 40~50): 서쪽 산맥에서 큰 강·호수로, 북쪽 구릉에서 큰 강으로 흘러들어 물 안에서 끝난다",
			function()
				local streams = {}
				for _, id in Map.Rivers.Order do
					if Map.Rivers[id].Kind == "Stream" then
						table.insert(streams, id)
					end
				end
				t.expect(#streams).toBe(8) -- 8~10개
				for _, id in streams do
					local points = Map.Rivers[id].Points
					for _, p in points do
						t.expect(p.Width).toBeGreaterThanOrEqual(40)
						t.expect(p.Width).toBeLessThanOrEqual(50)
						t.expect(p.Width).toBeLessThan(Map.NavMinWidth)
					end
					-- 끝점은 항행 가능한 물길(큰 강·호수) 안이다: 중심선까지 거리 <= 폭 / 2
					local last = points[#points]
					local inside = false
					for _, other in Map.Rivers.Order do
						local def = Map.Rivers[other]
						if def.Kind ~= "Stream" then
							for i = 1, #def.Points - 1 do
								local a, b = def.Points[i], def.Points[i + 1]
								local dx, dz = (b.X - a.X) * Map.Size, (b.Z - a.Z) * Map.Size
								local px, pz = (last.X - a.X) * Map.Size, (last.Z - a.Z) * Map.Size
								local u = math.clamp((px * dx + pz * dz) / (dx * dx + dz * dz), 0, 1)
								local dist = math.sqrt((px - dx * u) ^ 2 + (pz - dz * u) ^ 2)
								if dist <= (a.Width + (b.Width - a.Width) * u) / 2 then
									inside = true
								end
							end
						end
					end
					t.expect({ id, inside }).toEqual({ id, true })
					-- 서쪽 5개는 산맥(x <= 0.18)·산록에서, 북쪽 2개는 북쪽 구릉(z <= 0.06)에서 시작한다
					if string.sub(id, 1, 7) == "StreamW" then
						t.expect(points[1].X).toBeLessThanOrEqual(0.22)
					else
						t.expect(points[1].Z).toBeLessThanOrEqual(0.06)
					end
				end
			end
		)

		t.test(
			"물길 순서(Order)가 큰 강 3·호수 3·합류 못 1·지류 8 이고 모두 정의돼 있으며 항행 기준 폭은 가장 큰 함선이 지나는 값이다",
			function()
				t.expect(Map.Rivers.Order).toEqual({
					"RiverA",
					"RiverB",
					"RiverC",
					"LakeNorth",
					"LakeNorthBay",
					"LakeNorthWest",
					"Confluence",
					"StreamW1",
					"StreamW2",
					"StreamW3",
					"StreamW4",
					"StreamW5",
					"StreamN1",
					"StreamN2",
					"StreamN3",
				})
				for _, id in Map.Rivers.Order do
					t.expect(Map.Rivers[id]).never.toBeNil()
					t.expect(#Map.Rivers[id].Points).toBeGreaterThanOrEqual(2)
				end
				t.expect(Map.NavMinWidth).toBeGreaterThanOrEqual(Map.Ships.MaxWidth * Map.Ships.ClearanceFactor)
				t.expect(Map.Ships.MaxLength).toBeGreaterThan(Map.Ships.MaxWidth)
				t.expect(Map.BridgeClearance).toBeGreaterThan(0)
				t.expect(Map.Roads.NavBridgeCost).toBeGreaterThan(Map.Roads.RiverCost) -- 항행 물길 다리는 일반 다리보다 비싸다
				t.expect(Map.MaxBridgeLength).toBeGreaterThan(0)
			end
		)

		t.test(
			"항행 검증 지점(Config.Map.Nav): 하구 3·회항 구역 5·고리 2·물길 7 이고 가리키는 이름이 모두 있다",
			function()
				local nav = Map.Nav
				local mouths, basins = 0, 0
				for _ in nav.Mouths do
					mouths += 1
				end
				for _ in nav.Basins do
					basins += 1
				end
				t.expect(mouths).toBe(3)
				t.expect(basins).toBe(5)
				t.expect(#nav.Loops).toBe(2)
				for _, loop in nav.Loops do
					t.expect(nav.Mouths[loop.Mouths[1]]).never.toBeNil()
					t.expect(nav.Mouths[loop.Mouths[2]]).never.toBeNil()
					t.expect(nav.Basins[loop.Via]).never.toBeNil()
				end
				t.expect(#nav.Channels).toBeGreaterThanOrEqual(5)
				for _, channel in nav.Channels do
					t.expect(channel.From.X >= 0 and channel.To.X <= 1).toBe(true)
				end
			end
		)

		t.test(
			"지역: 서쪽 산맥 Mountain 원 10개(x 0.06, 남북으로 이어짐)·눈 덮인 Peak 5개·산록 Hills 원 12개(x 0.225)·북쪽 구릉 1개",
			function()
				local counts = { Mountain = 0, Peak = 0, Hills = 0 }
				local minZ, maxZ = math.huge, -math.huge
				for id, region in Map.Regions do
					counts[region.Kind] += 1
					t.expect(region.Radius).toBeGreaterThan(0)
					if region.Kind == "Mountain" then
						t.expect(string.sub(id, 1, 9)).toBe("WestRange")
						t.expect(region.X).toBe(0.06)
						t.expect(region.TownSites).toBe(false) -- 마을 자리가 아니다
						t.expect(region.MonsterLand).toBe("WestMountains") -- 육지형 괴수 스폰(서쪽 산맥 가장자리)
						minZ, maxZ = math.min(minZ, region.Z), math.max(maxZ, region.Z)
						-- 서쪽 벽: 원이 맵 서쪽 끝에서 x 0.18 까지 덮는다
						t.expect(region.X * Map.Size - region.Radius).toBeLessThanOrEqual(0)
						t.expect(region.X + region.Radius / Map.Size).toBeGreaterThanOrEqual(0.18)
					elseif region.Kind == "Peak" then
						t.expect(string.sub(id, 1, 10)).toBe("WestSummit") -- 이름이 WestRange 보다 알파벳 뒤라야 산맥 원 위에 얹힌다
						t.expect(region.X).toBeLessThan(0.18)
					elseif string.sub(id, 1, 8) == "Foothill" then
						t.expect(region.X).toBe(0.225)
						t.expect(region.MonsterLand).toBeNil()
					end
				end
				t.expect(counts).toEqual({ Mountain = 10, Peak = 5, Hills = 13 }) -- 산록 12 + 북쪽 구릉 1
				t.expect(minZ).toBeLessThanOrEqual(0.05)
				t.expect(maxZ).toBeGreaterThanOrEqual(0.95)
				-- 산맥 원 사이 간격은 반지름보다 작아서 끊김 없는 벽이다
				t.expect(Map.Regions.WestRange02.Z - Map.Regions.WestRange01.Z)
					.toBeLessThan(Map.Regions.WestRange01.Radius / Map.Size)
				t.expect(Map.Regions.NorthHills.Kind).toBe("Hills")
				t.expect(Map.Regions.WestSummit1.Kind).toBe("Peak")
			end
		)

		t.test(
			"도시: 대도시 3곳(항구·합류점·남쪽 만) + 중형 호숫가 1곳, 구역 8개가 새 배치의 정규화 좌표 그대로다",
			function()
				-- 사각형 = X0, X1, Z0, Z1 (정규화)
				local expected = {
					HarborNorth = { "Harbor", 0.52, 0.635, 0.335, 0.415 },
					HarborSouth = { "Harbor", 0.52, 0.6, 0.475, 0.52 },
					ConfluenceNE = { "Confluence", 0.43, 0.5, 0.29, 0.395 },
					ConfluenceSE = { "Confluence", 0.42, 0.5, 0.455, 0.545 },
					ConfluenceNW = { "Confluence", 0.27, 0.355, 0.29, 0.355 },
					SouthBayNorth = { "SouthBay", 0.36, 0.55, 0.66, 0.745 },
					SouthBayEast = { "SouthBay", 0.41, 0.5, 0.755, 0.845 },
					LakeCity = { "Lake", 0.3, 0.42, 0.02, 0.075 },
				}
				t.expect(#Map.Cities.Zones).toBe(8)
				for id, want in expected do
					local zone = zoneById(id)
					t.expect(zone.City).toBe(want[1])
					t.expect({ zone.X0, zone.X1, zone.Z0, zone.Z1 }).toEqual({ want[2], want[3], want[4], want[5] })
				end
				-- 도시 이름이 4개이고 높이 설정(Heights.Cities)이 모두 있다
				local cities = {}
				for _, zone in Map.Cities.Zones do
					cities[zone.City] = true
				end
				t.expect(cities).toEqual({ Harbor = true, Confluence = true, SouthBay = true, Lake = true })
				for city in cities do
					t.expect(Map.Heights.Cities[city]).never.toBeNil()
				end
				-- 호숫가 도시는 중형이라 대도시 셋보다 작다
				local function area(city)
					local sum = 0
					for _, zone in Map.Cities.Zones do
						if zone.City == city then
							sum += (zone.X1 - zone.X0) * (zone.Z1 - zone.Z0)
						end
					end
					return sum
				end
				for _, big in { "Harbor", "Confluence", "SouthBay" } do
					t.expect(area("Lake")).toBeLessThan(area(big))
				end
			end
		)

		t.test(
			"군사기지 5곳이 사양 좌표 그대로다(북부 육군/서부 산록 육군/공군/남쪽 만 해군/동쪽 만 해군)",
			function()
				t.expect(#Map.Bases).toBe(5)
				local expected = {
					BaseNorth = { 0.45, 0.06, "Ground" },
					BaseNorthwest = { 0.22, 0.45, "Ground" },
					BaseAir = { 0.25, 0.8, "Air" },
					BaseSouthwest = { 0.38, 0.9, "Naval" },
					BaseNaval = { 0.62, 0.52, "Naval" },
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
				for id in expected do
					t.expect(Map.Heights.Bases[id]).never.toBeNil()
				end
			end
		)

		t.test(
			"마을: 25곳 안팎(22~28 허용), 집 5~15채, 지역 몫(해안·강가 6 / 섬 3 / 산록 4)",
			function()
				local towns = Map.Towns
				t.expect(towns.Count).toBe(25)
				t.expect(towns.CountMin).toBe(22)
				t.expect(towns.CountMax).toBe(28)
				t.expect(towns.HousesMin).toBe(5)
				t.expect(towns.HousesMax).toBe(15)
				t.expect(towns.MinByRegion).toEqual({ Waterside = 6, Island = 3, Highland = 4 })
				-- 몫(Quotas)이 최소 몫(MinByRegion)을 채우고 합이 Count 를 넘지 않는다(나머지는 어디든)
				local sum = 0
				for _, quota in towns.Quotas do
					t.expect(quota.Count).toBeGreaterThanOrEqual(towns.MinByRegion[quota.Id])
					sum += quota.Count
				end
				t.expect(sum).toBeLessThanOrEqual(towns.Count)
				t.expect(towns.NoTownFraction).toBeGreaterThan(0) -- 서쪽 산맥 안에는 마을이 없다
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
