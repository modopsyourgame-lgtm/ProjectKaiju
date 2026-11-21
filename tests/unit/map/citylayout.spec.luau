--!nonstrict
-- 3a단계 layout: CityLayout(도시 구역·허브·격자 거리·건물). 계약: docs/stages/stage-3a.md §3.4, 결정 D-058.
-- 사양: "대도시1(강을 둘러쌈): 강 북쪽 x 0.23~0.77, z 0.21~0.39 / 강 남쪽 x 0.37~0.77, z 0.50~0.63 / 지류 서쪽 x 0.18~0.27, z 0.33~0.60. 대도시2: x 0.04~0.32, z 0.73~0.97."
--       "건물 데이터에 크기·층수"(9단계 조각 격자의 입력). 물·간선도로 위 건물 없음, 건물끼리 겹침 없음, Yaw 90 배수, 건물 수·예상 파트 수 ≤ 예산.
-- 도로는 작은 고정 입력(roads)으로 시험한다. 지형은 기본 래스터(20 studs) geo 를 쓴다.
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local Kit = require("../../support/MapKit")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local MapKinds = t.load("shared/Data/MapKinds")
	local expect = t.expect
	local Geom = Kit.MapGeom
	local CityLayout = Kit.CityLayout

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
	local stepCalls = 0

	-- 같은 지형(geo)을 쓰고 설정·시드만 다른 ctx
	local function ctxFor(cfg, step)
		return {
			Cfg = cfg,
			Kit = Kit,
			Streams = Kit.MapStreams.new(Kit.Rng, cfg.Seed),
			Coast = coast,
			Rivers = rivers,
			Water = water,
			Step = step or function() end,
		}
	end
	local function variant(edit)
		local cfg = deepCopy(Map)
		edit(cfg)
		return cfg
	end

	local ctx = ctxFor(Map, function()
		stepCalls += 1
	end)
	local zones = CityLayout.zones(Map)
	-- 작은 고정 간선: 항구 북쪽 구역을 가로지르는 도로와, 호수 도시를 가로지르는 다리
	local roads = {
		Segments = {
			{ Id = "RA00001", Kind = "Arterial", A = { x = 1300, z = -3000 }, B = { x = 2800, z = -3000 }, Width = 20 },
		},
		Bridges = {
			{
				Id = "BR001",
				A = { x = -1500, z = -3000 },
				B = { x = -1500, z = -2000 },
				Width = 20,
				Length = 1000,
				RiverId = "Main",
				EdgeId = "RE001",
			},
		},
	}
	local roadsBefore = deepCopy(roads)
	local zonesBefore = deepCopy(zones)
	local built = CityLayout.build(ctx, zones, roads)
	local buildings = built.Buildings
	local clearance = Map.Cities.RoadClearance
	local MIN_BUILDINGS_PER_ZONE = 15 -- 가장 작은 구역(내해 서쪽 둑 700x700 에서 물을 뺀 곳)도 이 정도는 짓는다

	local function rectOf(b)
		return Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw)
	end

	local function isWaterExact(x, z)
		return Kit.Coast.isSea(coast, x, z) or Kit.River.isRiver(rivers, x, z) or Kit.NavMask.classAt(water, x, z) ~= 0
	end

	t.describe("도시 구역: 대도시 3곳(D-377, 물길이 가르는 도시는 둑마다 구역)", function()
		local expected = {
			{ "HarborNorth", "Harbor", 1200, -3400, 3000, -2250 },
			{ "HarborSouth", "Harbor", 1200, -1550, 3000, -1000 },
			{ "InnerNorth", "Inner", -1200, -600, 1600, -50 },
			{ "InnerEast", "Inner", 1050, 50, 1600, 1600 },
			{ "InnerWest", "Inner", -1200, 900, -500, 1600 },
			{ "LakeCity", "Lake", -2200, -3500, -1000, -1800 },
		}
		t.test("항구·내해·호수 도시의 월드 사각형이 사양 좌표 × Size 와 같다", function()
			expect(#zones).toBe(6)
			for i, e in expected do
				expect(zones[i].Id).toBe(e[1])
				expect(zones[i].City).toBe(e[2])
				expect(zones[i].Rect).toEqual({ x0 = e[3], z0 = e[4], x1 = e[5], z1 = e[6] })
			end
		end)

		t.test("입력(roads·zones)을 고치지 않는다", function()
			expect(roads).toEqual(roadsBefore)
			expect(zones).toEqual(zonesBefore)
		end)
	end)

	t.describe("허브: 구역마다 하나, 격자 교차점·육지", function()
		local hubs = CityLayout.hubs(Map, water, zones)
		local streets = built.Streets

		t.test("구역 수만큼, 구역 순서대로 하나씩 나온다", function()
			expect(#hubs).toBe(#zones)
			for i, hub in hubs do
				expect(hub.ZoneId).toBe(zones[i].Id)
			end
		end)

		t.test(
			"허브는 육지이고 그 구역이 차지한 격자 교차점이며 가로·세로 거리가 모두 지난다",
			function()
				for i, hub in hubs do
					local rect = zones[i].Rect
					expect(isWaterExact(hub.x, hub.z)).toBe(false)
					expect(Geom.pointInRect(rect, hub.x, hub.z)).toBe(true)
					expect((hub.x - rect.x0) % Map.Cities.BlockSize).toBe(0)
					expect((hub.z - rect.z0) % Map.Cities.BlockSize).toBe(0)
					for e = 1, i - 1 do
						expect(Geom.pointInRect(zones[e].Rect, hub.x, hub.z)).toBe(false)
					end
					local onVertical, onHorizontal = false, false
					for _, s in streets do
						if string.find(s.Id, "CS:" .. zones[i].Id .. "-", 1, true) == 1 then
							if s.A.x == s.B.x and s.A.x == hub.x and s.A.z <= hub.z and hub.z <= s.B.z then
								onVertical = true
							elseif s.A.z == s.B.z and s.A.z == hub.z and s.A.x <= hub.x and hub.x <= s.B.x then
								onHorizontal = true
							end
						end
					end
					expect(onVertical and onHorizontal).toBe(true)
				end
			end
		)

		t.test(
			"허브는 구역 중심에서 가장 가까운 교차점이다(그 구역의 가로·세로 거리가 모두 지나는 점 중에서 다시 찾아 비교)",
			function()
				for i, hub in hubs do
					local rect = zones[i].Rect
					local cx, cz = (rect.x0 + rect.x1) / 2, (rect.z0 + rect.z1) / 2
					local mine = {}
					for _, s in streets do
						if string.find(s.Id, "CS:" .. zones[i].Id .. "-", 1, true) == 1 then
							table.insert(mine, s)
						end
					end
					local best = math.huge
					for _, v in mine do
						if v.A.x == v.B.x then
							for _, h in mine do
								if
									h.A.z == h.B.z
									and v.A.x >= h.A.x
									and v.A.x <= h.B.x
									and h.A.z >= v.A.z
									and h.A.z <= v.B.z
								then
									best = math.min(best, math.sqrt((v.A.x - cx) ^ 2 + (h.A.z - cz) ^ 2))
								end
							end
						end
					end
					expect(math.sqrt((hub.x - cx) ^ 2 + (hub.z - cz) ^ 2)).toBeNear(best, 1e-6)
				end
			end
		)

		t.test("HubSearchRadius 안에 교차점이 없으면 설정 오류로 중단한다", function()
			local cfg = variant(function(c)
				c.Cities.HubSearchRadius = -1
			end)
			expect(function()
				CityLayout.hubs(cfg, water, zones)
			end).toThrow("HubSearchRadius")
		end)
	end)

	t.describe("격자 거리", function()
		t.test(
			"거리 선분은 축 정렬이고 길이가 있으며 Id·종류·폭이 규칙을 따른다",
			function()
				expect(#built.Streets).toBeGreaterThan(50)
				local seen = {}
				for _, s in built.Streets do
					expect(s.Kind).toBe("CityStreet")
					expect(s.Width).toBe(Map.Cities.RoadWidth)
					expect(string.match(s.Id, "^CS:%w+%-%d%d%d%d$") ~= nil).toBe(true)
					expect(seen[s.Id]).toBeNil()
					seen[s.Id] = true
					expect(s.A.x == s.B.x or s.A.z == s.B.z).toBe(true)
					expect(math.abs(s.B.x - s.A.x) + math.abs(s.B.z - s.A.z)).toBeGreaterThan(0)
				end
			end
		)

		t.test("거리는 물·다른 구역(앞쪽 구역이 차지한 곳) 위에서 끊긴다", function()
			for _, s in built.Streets do
				local zoneId = string.match(s.Id, "^CS:(%w+)%-")
				local zoneIndex
				for i, z in zones do
					if z.Id == zoneId then
						zoneIndex = i
					end
				end
				local length = math.abs(s.B.x - s.A.x) + math.abs(s.B.z - s.A.z)
				local steps = math.ceil(length / 10)
				for k = 0, steps do
					local u = k / steps
					local x = s.A.x + (s.B.x - s.A.x) * u
					local z = s.A.z + (s.B.z - s.A.z) * u
					expect(isWaterExact(x, z)).toBe(false)
					expect(Geom.pointInRect(zones[zoneIndex].Rect, x, z)).toBe(true)
					for e = 1, zoneIndex - 1 do
						expect(Geom.pointInRect(zones[e].Rect, x, z)).toBe(false)
					end
				end
			end
		end)
	end)

	t.describe("건물", function()
		t.test(
			'구역마다 건물이 있고(항구 북·남, 내해 북·동·서, 호수 도시) Id 는 "<구역ID>-<4자리>" 이며 유일하다',
			function()
				local seen, perZone = {}, {}
				for _, b in buildings do
					expect(string.match(b.Id, "^%w+%-%d%d%d%d$") ~= nil).toBe(true)
					expect(seen[b.Id]).toBeNil()
					seen[b.Id] = true
					perZone[b.Zone] = (perZone[b.Zone] or 0) + 1
					expect(string.sub(b.Id, 1, #b.Zone + 1)).toBe(b.Zone .. "-")
				end
				for _, z in zones do
					expect(perZone[z.Id] or 0).toBeGreaterThan(MIN_BUILDINGS_PER_ZONE)
				end
			end
		)

		t.test(
			"건물 데이터에 크기·층수: 종류·층수·크기가 Config 범위 안이고 Height·EstParts 가 공식과 같다",
			function()
				for _, b in buildings do
					local kind = Map.Cities.Kinds[b.Kind]
					expect(kind ~= nil).toBe(true)
					expect(MapKinds.BuildingKinds[b.Kind].Urban).toBe(true)
					expect(b.Floors).toBeGreaterThanOrEqual(kind.FloorsMin)
					expect(b.Floors).toBeLessThanOrEqual(kind.FloorsMax)
					expect(b.Size.w).toBeGreaterThan(0)
					expect(b.Size.d).toBeGreaterThan(0)
					expect(b.Size.w).toBeLessThanOrEqual(kind.SideMax)
					expect(b.Size.d).toBeLessThanOrEqual(kind.SideMax)
					expect(b.FloorHeight).toBe(Map.Cities.FloorHeight)
					expect(b.Height).toBe(b.Floors * Map.Cities.FloorHeight)
					local parts = b.Floors * (math.ceil(2 * (b.Size.w + b.Size.d) / Map.Budget.PieceWidth) + 1)
					expect(b.EstParts).toBe(parts)
				end
			end
		)

		t.test("건물 Yaw 는 90 의 배수다", function()
			local yaws = {}
			for _, b in buildings do
				expect(b.Yaw % 90).toBe(0)
				yaws[b.Yaw] = true
			end
			expect(yaws[0] and yaws[90] and yaws[180] and yaws[270]).toBe(true)
		end)

		t.test("물(바다·강) 위에 건물이 없다: 사각형 안 표본점이 모두 육지", function()
			for _, b in buildings do
				local r = rectOf(b)
				for i = 0, 4 do
					for j = 0, 4 do
						local x = r.x0 + (r.x1 - r.x0) * i / 4
						local z = r.z0 + (r.z1 - r.z0) * j / 4
						expect(isWaterExact(x, z)).toBe(false)
					end
				end
			end
		end)

		t.test(
			"간선도로·다리와 RoadClearance 이상 떨어져 있다(그리고 도로가 실제로 건물을 막았다)",
			function()
				for _, b in buildings do
					local r = rectOf(b)
					for _, list in { roads.Segments, roads.Bridges } do
						for _, road in list do
							expect(
								Geom.segmentTouchesRect(
									road.A.x,
									road.A.z,
									road.B.x,
									road.B.z,
									r,
									road.Width / 2 + clearance - 0.05
								)
							).toBe(false)
						end
					end
				end
				-- 도로가 없으면 같은 자리에 건물이 들어선다 = 위 검사가 헛돌지 않는다
				local free = CityLayout.build(ctx, zones, { Segments = {}, Bridges = {} })
				local blocked = 0
				for _, b in free.Buildings do
					local r = rectOf(b)
					for _, list in { roads.Segments, roads.Bridges } do
						for _, road in list do
							if
								Geom.segmentTouchesRect(
									road.A.x,
									road.A.z,
									road.B.x,
									road.B.z,
									r,
									road.Width / 2 + clearance
								)
							then
								blocked += 1
							end
						end
					end
				end
				expect(blocked).toBeGreaterThan(5)
				expect(#free.Buildings).toBeGreaterThan(#buildings)
			end
		)

		t.test("건물끼리 겹치지 않는다(경계만 맞닿는 것은 겹침이 아니다)", function()
			local index = Geom.newIndex(200)
			for i, b in buildings do
				Geom.indexInsert(index, i, rectOf(b))
			end
			for i, b in buildings do
				local hits = Geom.indexQuery(index, rectOf(b), 0)
				expect(#hits).toBe(1)
				expect(hits[1]).toBe(i)
			end
		end)

		t.test(
			"구역이 겹치는 곳은 Zones 앞쪽 구역이 차지한다(지류 서쪽 건물이 강 북쪽 구역 안에 없다)",
			function()
				for _, b in buildings do
					if b.Zone == "City1West" then
						expect(Geom.rectsOverlap(rectOf(b), zones[1].Rect)).toBe(false)
					end
					for e, z in zones do
						if z.Id == b.Zone then
							expect(Geom.rectsOverlap(rectOf(b), z.Rect)).toBe(true)
							expect(Geom.pointInRect(z.Rect, b.Center.x, b.Center.z)).toBe(true)
							-- 자기 구역 사각형 밖으로 삐져나가지 않는다
							local r = rectOf(b)
							expect(r.x0 >= z.Rect.x0 and r.x1 <= z.Rect.x1 and r.z0 >= z.Rect.z0 and r.z1 <= z.Rect.z1).toBe(
								true
							)
							expect(e >= 1).toBe(true)
						end
					end
				end
			end
		)

		t.test("코어에는 고층이 많고 가장자리에는 저층이 많다(고리별 가중치)", function()
			local function share(kind, minRing, maxRing)
				local hit, total = 0, 0
				for _, b in buildings do
					for _, z in zones do
						if z.Id == b.Zone then
							local r = z.Rect
							local ring = math.max(
								math.abs(b.Center.x - (r.x0 + r.x1) / 2) / ((r.x1 - r.x0) / 2),
								math.abs(b.Center.z - (r.z0 + r.z1) / 2) / ((r.z1 - r.z0) / 2)
							)
							if ring >= minRing and ring < maxRing then
								total += 1
								if b.Kind == kind then
									hit += 1
								end
							end
						end
					end
				end
				return hit / math.max(total, 1)
			end
			expect(share("CityHigh", 0, Map.Cities.CoreRing)).toBeGreaterThan(
				share("CityHigh", Map.Cities.MidRing, 2) * 4
			)
			expect(share("CityLow", Map.Cities.MidRing, 2)).toBeGreaterThan(
				share("CityLow", 0, Map.Cities.CoreRing) * 2
			)
		end)
	end)

	-- 앞쪽 구역(City1North)의 가장자리 거리는 구역 사각형 경계선 위라 폭 절반이 사각형 밖으로 번진다.
	-- 뒤쪽 구역(City1West) 건물이 사각형만 비키면 그 띠에 걸칠 수 있었다(시드 3·8·9·42 … 에서 MapPlan.validate 위반).
	t.describe("도시 거리와 건물(시드를 바꿔도 유지)", function()
		t.test(
			"모든 건물은 모든 도시 거리(앞쪽 구역 가장자리 거리 포함)와 겹치지 않는다: 시드 여러 개",
			function()
				local seeds = { Map.Seed, 3, 8, 9, 16, 18, 19, 42, 12345, 1000, 1001, 1002, 1003, 1004 }
				local half = Map.Cities.RoadWidth / 2
				for _, seed in seeds do
					local cfg = variant(function(c)
						c.Seed = seed
					end)
					local result = CityLayout.build(ctxFor(cfg), zones, roads)
					expect(#result.Buildings).toBeGreaterThan(1000)
					local bad = {}
					for _, b in result.Buildings do
						local r = rectOf(b)
						for _, s in result.Streets do
							-- MapPlan.validate 와 같은 판정(폭 절반, 오차 0.01)
							if Geom.segmentTouchesRect(s.A.x, s.A.z, s.B.x, s.B.z, r, half - 0.01) then
								table.insert(bad, seed .. ":" .. b.Id .. "↔" .. s.Id)
							end
						end
					end
					expect(bad).toEqual({})
				end
			end
		)
	end)

	t.describe("예산과 결정성", function()
		t.test(
			"건물 수·예상 파트 수가 Budget 이하이고(마을 집 몫을 남긴다) 무거운 반복에서 ctx.Step 이 불린다",
			function()
				local towns = Map.Towns
				local parts = 0
				for _, b in buildings do
					parts += b.EstParts
				end
				expect(#buildings).toBeLessThanOrEqual(Map.Budget.MaxBuildings - towns.CountMax * towns.HousesMax)
				expect(parts).toBeLessThanOrEqual(Map.Budget.MaxEstimatedParts)
				expect(stepCalls).toBeGreaterThan(100)
			end
		)

		t.test("상한을 넘으면 결정적으로 솎는다: 개수 상한", function()
			local towns = Map.Towns
			local cfg = variant(function(c)
				c.Budget.MaxBuildings = towns.CountMax * towns.HousesMax + 500
			end)
			local a = CityLayout.build(ctxFor(cfg), zones, roads).Buildings
			local b = CityLayout.build(ctxFor(cfg), zones, roads).Buildings
			expect(#a).toBeLessThanOrEqual(500)
			expect(#a).toBeGreaterThan(450)
			expect(a).toEqual(b)
		end)

		t.test("상한을 넘으면 결정적으로 솎는다: 예상 파트 수 상한", function()
			local towns = Map.Towns
			local reserve = towns.CountMax
				* towns.HousesMax
				* towns.HouseFloorsMax
				* (math.ceil(4 * towns.HouseSideMax / Map.Budget.PieceWidth) + 1)
			local cfg = variant(function(c)
				c.Budget.MaxEstimatedParts = reserve + 100000
			end)
			local result = CityLayout.build(ctxFor(cfg), zones, roads).Buildings
			local parts = 0
			for _, b in result do
				parts += b.EstParts
			end
			expect(parts).toBeLessThanOrEqual(100000)
			expect(parts).toBeGreaterThan(80000)
		end)

		t.test("같은 시드 → 같은 결과, 다른 시드 → 다른 건물", function()
			local again = CityLayout.build(ctxFor(Map), zones, roads)
			expect(again).toEqual(built)
			local other = CityLayout.build(
				ctxFor(variant(function(c)
					c.Seed = Map.Seed + 1
				end)),
				zones,
				roads
			)
			expect(other.Buildings).never.toEqual(built.Buildings)
			expect(other.Streets).toEqual(built.Streets) -- 거리는 난수와 무관
		end)

		t.test("종류 가중치가 전부 0 이면 설정 오류로 중단한다", function()
			local cfg = variant(function(c)
				for _, kind in c.Cities.Kinds do
					kind.CoreWeight, kind.MidWeight, kind.EdgeWeight = 0, 0, 0
				end
			end)
			expect(function()
				CityLayout.build(ctxFor(cfg), zones, roads)
			end).toThrow("가중치")
		end)

		t.test("LotFillChance 0 이면 건물이 없고 거리만 남는다(경계값)", function()
			local cfg = variant(function(c)
				c.Cities.LotFillChance = 0
			end)
			local result = CityLayout.build(ctxFor(cfg), zones, roads)
			expect(#result.Buildings).toBe(0)
			expect(#result.Streets).toBe(#built.Streets)
		end)
	end)
end
