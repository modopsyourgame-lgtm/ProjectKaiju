--!nonstrict
-- 3a단계 layout: SpawnPlan(스폰 점 목록·차량 지점·pick 규칙). 계약: docs/stages/stage-3a.md §3.6, 결정 D-063.
-- 사양: "군대는 기지에서 스폰한다." "차량은 도시와 마을에 기본 스폰된다." + D-063(군대 기지 라운드로빈, 민간 안전 지점, 괴수 임시 육지·바다 점).
-- 스폰: 군대 라운드로빈·민간 안전 지점(건물과 겹침 없음·거리 위)·괴수 육지(사람에서 멀리)·바다(항행 가능)·차량 상한.
return function(t)
	local Kit = require("../../support/MapKit")
	local Map = require("../../support/MapTestConfig").default() -- D-405: 옛 배치(v2) 기준 설정(손으로 적은 지역 이름·좌표 시험). v3 스폰 규칙(심해·산맥 가장자리)은 map_v3_layout.spec 이 본다
	local Names = t.load("shared/Names")
	local expect = t.expect
	local Geom = Kit.MapGeom
	local SpawnPlan = Kit.SpawnPlan

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for k, v in value do
			copy[k] = deepCopy(v)
		end
		return copy
	end

	local coast = Kit.Coast.build(Map)
	local rivers = Kit.River.build(Map)
	local water = Kit.NavMask.build(Map, coast, rivers, nil, Kit.Coast)

	local function ctxFor(cfg)
		return {
			Cfg = cfg,
			Kit = Kit,
			Streams = Kit.MapStreams.new(Kit.Rng, cfg.Seed),
			Coast = coast,
			Rivers = rivers,
			Water = water,
			Step = function() end,
		}
	end
	local function variant(edit)
		local cfg = deepCopy(Map)
		edit(cfg)
		return cfg
	end

	-- 도시·마을·기지·도로(작은 고정 간선 + 도시·마을 거리)가 갖춰진 입력
	local ctx = ctxFor(Map)
	local zones = Kit.CityLayout.zones(Map)
	local bases = Kit.BaseLayout.build(ctx)
	local sites = Kit.TownLayout.sites(ctx, zones, bases)
	local arterial =
		{ Id = "RA00001", Kind = "Arterial", A = { x = -2000, z = -3500 }, B = { x = 3000, z = -3500 }, Width = 20 }
	local roads0 = { Segments = { arterial }, Bridges = {} }
	local city = Kit.CityLayout.build(ctx, zones, roads0)
	local townResult = Kit.TownLayout.build(ctx, sites, roads0)
	local buildings, segments = {}, { arterial }
	for _, b in city.Buildings do
		table.insert(buildings, b)
	end
	for _, b in townResult.Buildings do
		table.insert(buildings, b)
	end
	for _, s in city.Streets do
		table.insert(segments, s)
	end
	for _, s in townResult.Streets do
		table.insert(segments, s)
	end
	local parts = {
		Zones = zones,
		Bases = bases,
		Towns = townResult.Towns,
		Buildings = buildings,
		Roads = { Segments = segments, Bridges = {} },
	}
	local partsBefore = deepCopy(parts)
	local spawn = SpawnPlan.build(ctx, parts)
	local sp = Map.Spawn

	local function distToRect(r, x, z)
		local dx = math.max(r.x0 - x, 0, x - r.x1)
		local dz = math.max(r.z0 - z, 0, z - r.z1)
		return math.sqrt(dx * dx + dz * dz)
	end

	local function streetsOf(zoneId)
		local list = {}
		for _, s in segments do
			if s.Id == "TS:" .. zoneId or string.find(s.Id, "CS:" .. zoneId .. "-", 1, true) == 1 then
				table.insert(list, s)
			end
		end
		return list
	end

	local buildingIndex = Geom.newIndex(200)
	for i, b in buildings do
		Geom.indexInsert(buildingIndex, i, Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw))
	end
	local function insideBuilding(x, z)
		return #Geom.indexQuery(buildingIndex, { x0 = x, z0 = z, x1 = x, z1 = z }, 0) > 0
	end

	t.describe("군대: 기지 스폰 패드 + 라운드로빈", function()
		t.test("진영 문자열이 Names.Faction 값과 같다", function()
			for _, p in spawn.Military do
				expect(p.Faction).toBe(Names.Faction.Military)
			end
			for _, p in spawn.Civilian do
				expect(p.Faction).toBe(Names.Faction.Civilian)
			end
			for _, p in spawn.Monster do
				expect(p.Faction).toBe(Names.Faction.Monster)
			end
		end)

		t.test(
			'Military 점 = 기지 Config 순서 → 패드 번호 순의 군인 스폰 패드, Id "M:<패드Id>"',
			function()
				local expected = {}
				for _, b in bases do
					for _, pad in b.SpawnPads do
						table.insert(expected, { "M:" .. pad.Id, b.Id, pad.Id, pad.Center.x, pad.Center.z })
					end
				end
				expect(#spawn.Military).toBe(#expected)
				for i, e in expected do
					local p = spawn.Military[i]
					expect({ p.Id, p.BaseId, p.PadId, p.x, p.z }).toEqual(e)
					expect(p.Surface).toBe("Land")
				end
			end
		)

		t.test("pick: 요청마다 다음 기지(5곳을 한 바퀴), 기지 안 패드도 라운드로빈", function()
			local state = SpawnPlan.newState()
			local order = {}
			for _ = 1, 5 do
				table.insert(order, SpawnPlan.pick(spawn, "Military", state, nil).BaseId)
			end
			-- Config 의 기지 순서(D-377): 북부, 북서, 공군, 내해 해군(BaseSouthwest), 동해안 해군
			expect(order).toEqual({ "BaseNorth", "BaseNorthwest", "BaseAir", "BaseSouthwest", "BaseNaval" })
			-- 두 번째 바퀴: 같은 순서, 각 기지의 다음 패드
			for i = 1, 5 do
				local p = SpawnPlan.pick(spawn, "Military", state, nil)
				expect(p.BaseId).toBe(order[i])
				expect(p.PadId).toBe(bases[i].SpawnPads[2].Id)
			end
			-- 패드 수만큼 돌면 다시 첫 패드
			for _ = 1, 2 * 5 do
				SpawnPlan.pick(spawn, "Military", state, nil)
			end
			local again = SpawnPlan.pick(spawn, "Military", state, nil)
			expect(again.PadId).toBe(bases[1].SpawnPads[(4 % #bases[1].SpawnPads) + 1].Id)
		end)

		t.test("pick 은 rng 없이도 동작하고 후보가 없으면 nil 이다", function()
			expect(
				SpawnPlan.pick(
					{ Military = {}, Civilian = {}, Monster = {}, Vehicles = {} },
					"Military",
					SpawnPlan.newState(),
					nil
				)
			).toBeNil()
			expect(
				SpawnPlan.pick(
					{ Military = {}, Civilian = {}, Monster = {}, Vehicles = {} },
					"Civilian",
					SpawnPlan.newState(),
					Kit.Rng.new(1)
				)
			).toBeNil()
			expect(
				SpawnPlan.pick(
					{ Military = {}, Civilian = {}, Monster = {}, Vehicles = {} },
					"Monster",
					SpawnPlan.newState(),
					Kit.Rng.new(1)
				)
			).toBeNil()
		end)

		t.test("알 수 없는 진영은 오류", function()
			expect(function()
				SpawnPlan.pick(spawn, "Alien", SpawnPlan.newState(), Kit.Rng.new(1))
			end).toThrow("Alien")
		end)
	end)

	t.describe("민간인: 거리 위 안전 지점", function()
		t.test('구역당 CivilianPointsPerZone, 마을당 CivilianPointsPerTown 개(Id "C:<일련>")', function()
			local perZone = {}
			for _, p in spawn.Civilian do
				perZone[p.Zone] = (perZone[p.Zone] or 0) + 1
			end
			for _, z in zones do
				expect(perZone[z.Id]).toBe(sp.CivilianPointsPerZone)
			end
			for _, town in townResult.Towns do
				expect(perZone[town.Id]).toBe(sp.CivilianPointsPerTown)
			end
			local seen = {}
			for i, p in spawn.Civilian do
				expect(p.Id).toBe(string.format("C:%04d", i))
				expect(seen[p.Id]).toBeNil()
				seen[p.Id] = true
			end
		end)

		t.test(
			"점은 자기 구역·마을의 거리 선분 위이고 건물과 겹치지 않으며 육지다",
			function()
				for _, p in spawn.Civilian do
					expect(p.Surface).toBe("Road")
					local onStreet = false
					for _, s in streetsOf(p.Zone) do
						if Geom.distPointSegment(p.x, p.z, s.A.x, s.A.z, s.B.x, s.B.z) < 0.02 then
							onStreet = true
						end
					end
					expect(onStreet).toBe(true)
					expect(insideBuilding(p.x, p.z)).toBe(false)
					expect(Kit.NavMask.classAt(water, p.x, p.z)).toBe(0)
					expect(p.Yaw % 90).toBe(0)
				end
			end
		)

		t.test("거리가 없으면(roads 비어 있음) 민간·차량 지점이 없다", function()
			local none = SpawnPlan.build(ctx, {
				Zones = zones,
				Bases = bases,
				Towns = townResult.Towns,
				Buildings = buildings,
				Roads = { Segments = {}, Bridges = {} },
			})
			expect(#none.Civilian).toBe(0)
			expect(#none.Vehicles).toBe(0)
			expect(#none.Military).toBe(#spawn.Military)
		end)

		t.test("pick: 균등 선택(rng:int(1, 개수))이고 같은 rng 시드 → 같은 점", function()
			local fake = {
				int = function(_, a, b)
					expect(a).toBe(1)
					expect(b).toBe(#spawn.Civilian)
					return 7
				end,
			}
			expect(SpawnPlan.pick(spawn, "Civilian", SpawnPlan.newState(), fake)).toBe(spawn.Civilian[7])
			local seenIds = {}
			local rng = Kit.Rng.new(5)
			for _ = 1, 600 do
				seenIds[SpawnPlan.pick(spawn, "Civilian", SpawnPlan.newState(), rng).Id] = true
			end
			local count = 0
			for _ in seenIds do
				count += 1
			end
			expect(count).toBeGreaterThan(#spawn.Civilian * 0.9)
		end)
	end)

	t.describe(
		"괴수(D-377): 육지형(산지·구릉 가장자리)·항공형(맵 가장자리)·바다형(바깥 바다)",
		function()
			-- 육지형 = Surface Land 이고 Region 이 산지·구릉 이름, 항공형 = Surface Land 이고 Region "Edge", 바다형 = Surface Sea
			local land, air, sea = {}, {}, {}
			for _, p in spawn.Monster do
				if p.Surface == "Sea" then
					table.insert(sea, p)
				elseif p.Region == "Edge" then
					table.insert(air, p)
				else
					table.insert(land, p)
				end
			end
			local landish = {} -- 육지 위 점 전체(육지형 + 항공형)
			for _, p in land do
				table.insert(landish, p)
			end
			for _, p in air do
				table.insert(landish, p)
			end
			local HALF = Map.Size / 2

			t.test(
				'육지형 MonsterLandPoints + 항공형 MonsterAirPoints + 바다형 MonsterSeaPoints 개(Id "K:<일련>", 그 순서)',
				function()
					expect(#land).toBe(sp.MonsterLandPoints)
					expect(#air).toBe(sp.MonsterAirPoints)
					expect(#sea).toBe(sp.MonsterSeaPoints)
					expect(#spawn.Monster).toBe(sp.MonsterLandPoints + sp.MonsterAirPoints + sp.MonsterSeaPoints)
					for i, p in spawn.Monster do
						expect(p.Id).toBe(string.format("K:%04d", i))
						expect(p.Region ~= nil).toBe(true) -- 모든 괴수 점에 지역 이름표가 있다
					end
					-- 만든 순서: 육지형 → 항공형 → 바다형
					for i, p in spawn.Monster do
						local kind = if p.Surface == "Sea" then "Sea" elseif p.Region == "Edge" then "Air" else "Land"
						local want = if i <= #land then "Land" elseif i <= #land + #air then "Air" else "Sea"
						expect(kind).toBe(want)
					end
				end
			)

			t.test(
				"육지형은 서쪽 산지·북쪽 구릉 원의 가장자리 띠에 있고 두 지역을 번갈아 쓴다",
				function()
					local byRegion = {}
					for _, p in land do
						expect(p.Surface).toBe("Land")
						local region = Map.Regions[p.Region]
						expect(region ~= nil).toBe(true)
						expect(region.Kind == "Mountain" or region.Kind == "Hills").toBe(true) -- 봉우리(북서)는 쓰지 않는다
						byRegion[p.Region] = (byRegion[p.Region] or 0) + 1
						local cx, cz = (region.X - 0.5) * Map.Size, (region.Z - 0.5) * Map.Size
						local d = math.sqrt((p.x - cx) ^ 2 + (p.z - cz) ^ 2)
						expect(d).toBeGreaterThanOrEqual(sp.MonsterRegionInner * region.Radius - 0.1) -- 띠 안쪽 경계
						expect(d).toBeLessThanOrEqual(region.Radius + 0.1) -- 원 바깥으로 나가지 않는다
					end
					expect(byRegion).toEqual({
						WestMountains = sp.MonsterLandPoints / 2,
						NorthHills = sp.MonsterLandPoints / 2,
					})
				end
			)

			t.test("항공형은 서·북쪽 맵 가장자리(MonsterEdgeBand 안)의 육지다", function()
				local west, north = 0, 0
				for _, p in air do
					expect(p.Surface).toBe("Land")
					expect(p.Region).toBe("Edge")
					local onWest = p.x <= -HALF + sp.MonsterEdgeBand + 0.1
					local onNorth = p.z <= -HALF + sp.MonsterEdgeBand + 0.1
					expect(onWest or onNorth).toBe(true) -- 동쪽·남쪽 가장자리는 바다라 쓰지 않는다
					west += if onWest then 1 else 0
					north += if onNorth then 1 else 0
					expect(Kit.NavMask.classAt(water, p.x, p.z)).toBe(0)
				end
				expect(west).toBeGreaterThan(0)
				expect(north).toBeGreaterThan(0)
			end)

			t.test(
				"모든 괴수 점(육지·항공·바다)은 군사기지 영역에서 MonsterBaseDistance 이상이다",
				function()
					for _, p in spawn.Monster do
						for _, b in bases do
							local r = Geom.rectFromCenter(b.Center.x, b.Center.z, b.Footprint.w, b.Footprint.d, b.Yaw)
							expect(distToRect(r, p.x, p.z)).toBeGreaterThanOrEqual(sp.MonsterBaseDistance)
						end
					end
				end
			)

			t.test(
				"육지·항공 점은 숲: 육지이고 도시·마을·기지에서 MonsterMinHumanDistance 이상, 도로에서 떨어졌다",
				function()
					for _, p in landish do
						expect(Kit.NavMask.classAt(water, p.x, p.z)).toBe(0)
						for _, z in zones do
							expect(distToRect(z.Rect, p.x, p.z)).toBeGreaterThanOrEqual(sp.MonsterMinHumanDistance)
						end
						for _, town in townResult.Towns do
							local dx, dz = town.Center.x - p.x, town.Center.z - p.z
							expect(math.sqrt(dx * dx + dz * dz) - town.Radius).toBeGreaterThanOrEqual(
								sp.MonsterMinHumanDistance
							)
						end
						for _, b in bases do
							local r = Geom.rectFromCenter(b.Center.x, b.Center.z, b.Footprint.w, b.Footprint.d, b.Yaw)
							expect(distToRect(r, p.x, p.z)).toBeGreaterThanOrEqual(sp.MonsterMinHumanDistance)
						end
						for _, s in segments do
							expect(Geom.distPointSegment(p.x, p.z, s.A.x, s.A.z, s.B.x, s.B.z)).toBeGreaterThan(
								s.Width / 2 + Map.Forest.RoadBuffer
							)
						end
					end
				end
			)

			t.test(
				"바다 점은 바깥 바다(내해·섬 둘레 아님)의 항행 가능한 바다이고 해안에서 MonsterSeaShoreDistance 이상이다",
				function()
					for _, p in sea do
						expect(p.Region).toBe("OuterSea")
						expect(Kit.Coast.seaRegion(coast, p.x, p.z)).toBe("Outer") -- 내해("Bay")가 아니다
						expect(Kit.Coast.islandAt(coast, p.x, p.z)).toBeNil()
						expect(Kit.NavMask.isNavigableIn(water, p.x, p.z)).toBe(true)
						expect(Kit.Coast.isSea(coast, p.x, p.z)).toBe(true)
						expect(Kit.Coast.distanceToShore(coast, p.x, p.z)).toBeGreaterThanOrEqual(
							sp.MonsterSeaShoreDistance
						)
					end
				end
			)

			t.test("pick(Monster) 도 균등 선택이다", function()
				local fake = {
					int = function(_, _, b)
						return b
					end,
				}
				expect(SpawnPlan.pick(spawn, "Monster", SpawnPlan.newState(), fake)).toBe(spawn.Monster[#spawn.Monster])
			end)
		end
	)

	t.describe("차량 기본 스폰 지점", function()
		t.test('총수 ≤ MaxVehicleSpawns 이고 Id "V:<일련>"·진영 없음·Road 표면', function()
			expect(#spawn.Vehicles).toBeGreaterThan(50)
			expect(#spawn.Vehicles).toBeLessThanOrEqual(sp.MaxVehicleSpawns)
			for i, v in spawn.Vehicles do
				expect(v.Id).toBe(string.format("V:%04d", i))
				expect(v.Faction).toBeNil()
				expect(v.Surface).toBe("Road")
				expect(v.Zone ~= nil).toBe(true)
			end
		end)

		t.test(
			"도로 가장자리(거리 반폭 + VehicleSideOffset)에 서고 건물·물과 겹치지 않는다",
			function()
				for _, v in spawn.Vehicles do
					local best = math.huge
					for _, s in streetsOf(v.Zone) do
						best = math.min(best, (Geom.distPointSegment(v.x, v.z, s.A.x, s.A.z, s.B.x, s.B.z)))
					end
					-- 자기 거리에서 반폭 + 오프셋(교차로 근처는 다른 거리가 더 가까울 수 있어 이하로 본다)
					local isTown = string.sub(v.Zone, 1, 1) == "T" and #v.Zone == 3
					local halfWidth = if isTown then Map.Towns.StreetWidth / 2 else Map.Cities.RoadWidth / 2
					expect(best).toBeLessThanOrEqual(halfWidth + sp.VehicleSideOffset + 0.5)
					if isTown then
						expect(math.abs(best - (halfWidth + sp.VehicleSideOffset))).toBeLessThan(0.5)
					end
					expect(insideBuilding(v.x, v.z)).toBe(false)
					expect(Kit.NavMask.classAt(water, v.x, v.z)).toBe(0)
				end
			end
		)

		t.test(
			"도시 거리 지점끼리는 VehicleSpacing 이상 떨어지고 마을마다 VehiclesPerTown 대가 있다",
			function()
				local cityPoints, perTown = {}, {}
				for _, v in spawn.Vehicles do
					local isTown = false
					for _, town in townResult.Towns do
						if town.Id == v.Zone then
							isTown = true
							perTown[v.Zone] = (perTown[v.Zone] or 0) + 1
						end
					end
					if not isTown then
						table.insert(cityPoints, v)
					end
				end
				for i = 1, #cityPoints do
					for j = i + 1, #cityPoints do
						local dx, dz = cityPoints[i].x - cityPoints[j].x, cityPoints[i].z - cityPoints[j].z
						expect(math.sqrt(dx * dx + dz * dz)).toBeGreaterThanOrEqual(sp.VehicleSpacing)
					end
				end
				for _, town in townResult.Towns do
					expect(perTown[town.Id]).toBe(sp.VehiclesPerTown)
				end
			end
		)

		t.test(
			"상한이 작으면 그만큼만(MaxVehicleSpawns=10 → 10, 마을 몫이 상한보다 크면 상한)",
			function()
				local small = SpawnPlan.build(
					ctxFor(variant(function(c)
						c.Spawn.MaxVehicleSpawns = 10
					end)),
					parts
				)
				expect(#small.Vehicles).toBe(10)
				local tiny = SpawnPlan.build(
					ctxFor(variant(function(c)
						c.Spawn.MaxVehicleSpawns = 5
					end)),
					parts
				)
				expect(#tiny.Vehicles).toBe(5)
				local zero = SpawnPlan.build(
					ctxFor(variant(function(c)
						c.Spawn.MaxVehicleSpawns = 0
					end)),
					parts
				)
				expect(#zero.Vehicles).toBe(0)
			end
		)
	end)

	t.describe("결정성·입력 불변", function()
		t.test(
			"같은 시드 → 같은 스폰 계획, 다른 시드 → 다른 민간·괴수·차량 점(군대는 같다)",
			function()
				expect(SpawnPlan.build(ctx, parts)).toEqual(spawn)
				local other = SpawnPlan.build(
					ctxFor(variant(function(c)
						c.Seed = Map.Seed + 1
					end)),
					parts
				)
				expect(other.Military).toEqual(spawn.Military)
				expect(other.Civilian).never.toEqual(spawn.Civilian)
				expect(other.Monster).never.toEqual(spawn.Monster)
				expect(other.Vehicles).never.toEqual(spawn.Vehicles)
			end
		)

		t.test("입력 parts 를 고치지 않는다", function()
			expect(parts).toEqual(partsBefore)
		end)

		t.test("newState 는 새 상태를 돌려준다(서로 독립)", function()
			local a, b = SpawnPlan.newState(), SpawnPlan.newState()
			SpawnPlan.pick(spawn, "Military", a, nil)
			expect(b).toEqual({ MilitaryCursor = 0, PadCursors = {} })
			expect(a.MilitaryCursor).toBe(1)
		end)
	end)
end
