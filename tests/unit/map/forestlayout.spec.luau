--!nonstrict
-- 3a단계 layout: ForestLayout(나무 군집·spotChecker). 계약: docs/stages/stage-3a.md §3.4, 결정 D-060.
-- 사양: "나머지는 숲이고" — 숲 = 도시·마을·기지·도로·물 밖, 총수 ≤ Forest.MaxTrees(서버 메모리 상한, 반드시).
-- 도로는 작은 고정 입력(roads)에 도시·마을 거리를 더해 시험한다. 지형은 기본 래스터(20 studs) geo 를 쓴다.
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local Kit = require("../../support/MapKit")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local expect = t.expect
	local Geom = Kit.MapGeom
	local ForestLayout = Kit.ForestLayout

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

	-- 도시·마을·기지·도로가 갖춰진 장애물 묶음
	local ctx = ctxFor(Map)
	local zones = Kit.CityLayout.zones(Map)
	local bases = Kit.BaseLayout.build(ctx)
	local sites = Kit.TownLayout.sites(ctx, zones, bases)
	local arterial =
		{ Id = "RA00001", Kind = "Arterial", A = { x = -2000, z = -3500 }, B = { x = 3000, z = -3500 }, Width = 20 }
	local roads0 = { Segments = { arterial }, Bridges = {} }
	local city = Kit.CityLayout.build(ctx, zones, roads0)
	local townResult = Kit.TownLayout.build(ctx, sites, roads0)
	local buildings = {}
	for _, b in city.Buildings do
		table.insert(buildings, b)
	end
	for _, b in townResult.Buildings do
		table.insert(buildings, b)
	end
	local segments = { arterial }
	for _, s in city.Streets do
		table.insert(segments, s)
	end
	for _, s in townResult.Streets do
		table.insert(segments, s)
	end
	local obstacles = {
		Zones = zones,
		Towns = townResult.Towns,
		Bases = bases,
		Buildings = buildings,
		Roads = { Segments = segments, Bridges = {} },
	}
	local obstaclesBefore = deepCopy(obstacles)
	local result = ForestLayout.build(ctx, obstacles)
	local trees = result.Trees
	local forest = Map.Forest

	local function distToRect(r, x, z)
		local dx = math.max(r.x0 - x, 0, x - r.x1)
		local dz = math.max(r.z0 - z, 0, z - r.z1)
		return math.sqrt(dx * dx + dz * dz)
	end

	t.describe("숲 = 도시·마을·기지·도로·물 밖의 육지", function()
		t.test("나무가 충분히 생기고(수천 그루) 군집 수는 ClusterCount 이하다", function()
			expect(#trees).toBeGreaterThan(3000)
			expect(result.Clusters).toBeGreaterThan(0)
			expect(result.Clusters).toBeLessThanOrEqual(forest.ClusterCount)
		end)

		t.test("총수 ≤ MaxTrees(서버 메모리 상한)", function()
			expect(#trees).toBeLessThanOrEqual(forest.MaxTrees)
		end)

		t.test("나무 높이·지름이 Config 범위 안이다", function()
			for _, tree in trees do
				expect(tree.h).toBeGreaterThanOrEqual(forest.HeightMin)
				expect(tree.h).toBeLessThanOrEqual(forest.HeightMax)
				expect(tree.d).toBeGreaterThanOrEqual(forest.DiameterMin)
				expect(tree.d).toBeLessThanOrEqual(forest.DiameterMax)
			end
		end)

		t.test(
			"나무는 도시 구역 밖(CityBuffer)·마을 반경 밖(TownBuffer)·기지 밖(BaseBuffer)이다",
			function()
				for _, tree in trees do
					for _, z in zones do
						expect(distToRect(z.Rect, tree.x, tree.z)).toBeGreaterThanOrEqual(forest.CityBuffer)
					end
					for _, town in townResult.Towns do
						local dx, dz = town.Center.x - tree.x, town.Center.z - tree.z
						expect(math.sqrt(dx * dx + dz * dz)).toBeGreaterThanOrEqual(town.Radius + forest.TownBuffer)
					end
					for _, b in bases do
						local r = Geom.rectFromCenter(b.Center.x, b.Center.z, b.Footprint.w, b.Footprint.d, b.Yaw)
						expect(distToRect(r, tree.x, tree.z)).toBeGreaterThanOrEqual(forest.BaseBuffer)
					end
				end
			end
		)

		t.test(
			"나무는 건물에서 CityBuffer, 도로(간선·거리)에서 반폭 + RoadBuffer 이상 떨어진다",
			function()
				local index = Geom.newIndex(200)
				for i, b in buildings do
					Geom.indexInsert(index, i, Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw))
				end
				for _, tree in trees do
					local near = Geom.indexQuery(
						index,
						{ x0 = tree.x, z0 = tree.z, x1 = tree.x, z1 = tree.z },
						forest.CityBuffer - 0.01
					)
					expect(#near).toBe(0)
					for _, s in segments do
						local dist = Geom.distPointSegment(tree.x, tree.z, s.A.x, s.A.z, s.B.x, s.B.z)
						expect(dist).toBeGreaterThanOrEqual(s.Width / 2 + forest.RoadBuffer)
					end
				end
			end
		)

		t.test(
			"나무는 육지에만 선다: 바다·강 위에 없고 해안·강 둑에서 WaterBuffer 이상",
			function()
				for _, tree in trees do
					expect(Kit.NavMask.classAt(water, tree.x, tree.z)).toBe(0)
					expect(Kit.Coast.isSea(coast, tree.x, tree.z)).toBe(false)
					expect(Kit.Coast.distanceToShore(coast, tree.x, tree.z)).toBeGreaterThanOrEqual(forest.WaterBuffer)
					local hit = Kit.River.query(rivers, tree.x, tree.z)
					if hit ~= nil then
						expect(hit.Distance - hit.Width / 2).toBeGreaterThanOrEqual(forest.WaterBuffer - water.CellSize)
					end
					expect(math.abs(tree.x)).toBeLessThanOrEqual(Map.Size / 2)
					expect(math.abs(tree.z)).toBeLessThanOrEqual(Map.Size / 2)
				end
			end
		)

		t.test("모든 나무가 spotChecker 를 통과한다(build 와 스펙이 같은 판정)", function()
			local check = ForestLayout.spotChecker(ctx, obstacles)
			for _, tree in trees do
				expect(check(tree.x, tree.z)).toBe(true)
			end
		end)
	end)

	t.describe("MaxTrees 상한(반드시)", function()
		t.test("자리가 충분해도 MaxTrees 에서 멈춘다: MaxTrees=100 → 정확히 100그루", function()
			local cfg = variant(function(c)
				c.Forest.MaxTrees = 100
			end)
			local capped = ForestLayout.build(ctxFor(cfg), obstacles)
			expect(#capped.Trees).toBe(100)
			-- 앞쪽 군집이 우선: 상한 없는 결과의 앞부분과 같다
			for i = 1, 100 do
				expect(capped.Trees[i]).toEqual(trees[i])
			end
		end)

		t.test("MaxTrees=0 이면 나무가 없다(경계값)", function()
			local cfg = variant(function(c)
				c.Forest.MaxTrees = 0
			end)
			expect(#ForestLayout.build(ctxFor(cfg), obstacles).Trees).toBe(0)
		end)

		t.test("기본 Config 는 군집 수 × 군집당 최대 나무 ≤ MaxTrees", function()
			expect(forest.ClusterCount * forest.TreesPerClusterMax).toBeLessThanOrEqual(forest.MaxTrees)
		end)
	end)

	t.describe("spotChecker: 규칙별 경계", function()
		local empty = ForestLayout.spotChecker(ctx, {})
		local FREE_X, FREE_Z = -4500, 2300 -- 서쪽 가장자리의 육지(남쪽 해안 z 0.88 위, 서쪽 산지 남쪽)

		t.test("장애물이 없으면 육지 점은 통과하고 맵 밖은 거부한다", function()
			expect(Kit.NavMask.classAt(water, FREE_X, FREE_Z)).toBe(0)
			expect(empty(FREE_X, FREE_Z)).toBe(true)
			expect(empty(-Map.Size / 2 - 1, 0)).toBe(false)
			expect(empty(0, Map.Size / 2 + 1)).toBe(false)
		end)

		t.test("바다 위·해안 WaterBuffer 안은 거부, 충분히 안쪽 육지는 통과", function()
			local shore = Kit.Coast.shoreX(coast, 2000) -- 해안선은 불규칙해서 그 z 의 값을 읽는다
			expect(empty(3050, 2000)).toBe(false)
			expect(empty(shore - forest.WaterBuffer + 5, 2000)).toBe(false)
			expect(empty(shore - forest.WaterBuffer - water.CellSize - 5, 2000)).toBe(true)
		end)

		t.test("도시 구역: 안은 거부, CityBuffer 직전은 거부, 직후는 통과", function()
			local check = ForestLayout.spotChecker(
				ctx,
				{ Zones = { { Id = "Z", City = "C", Rect = { x0 = -4000, z0 = 500, x1 = -3000, z1 = 1000 } } } }
			)
			expect(check(-3500, 700)).toBe(false)
			expect(check(-3000 + forest.CityBuffer - 1, 700)).toBe(false)
			expect(check(-3000 + forest.CityBuffer + 1, 700)).toBe(true)
		end)

		t.test("마을: 반경 + TownBuffer 직전은 거부, 직후는 통과", function()
			local check = ForestLayout.spotChecker(
				ctx,
				{ Towns = { { Id = "T01", Center = { x = FREE_X + 300, z = FREE_Z - 300 }, Radius = 100 } } }
			)
			local edge = 100 + forest.TownBuffer
			expect(check(FREE_X + 300 - edge + 1, FREE_Z - 300)).toBe(false)
			expect(check(FREE_X + 300 - edge - 1, FREE_Z - 300)).toBe(true)
		end)

		t.test("기지: 사각형 안은 거부, BaseBuffer 직전은 거부, 직후는 통과", function()
			local base = { Center = { x = -3500, z = 1500 }, Yaw = 0, Footprint = { w = 200, d = 200 } }
			local check = ForestLayout.spotChecker(ctx, { Bases = { base } })
			expect(check(-3500, 1500)).toBe(false)
			expect(check(-3400 + forest.BaseBuffer - 1, 1500)).toBe(false)
			expect(check(-3400 + forest.BaseBuffer + 1, 1500)).toBe(true)
		end)

		t.test("건물: CityBuffer 직전은 거부, 직후는 통과", function()
			local building = { Center = { x = -3500, z = 1500 }, Yaw = 90, Size = { w = 40, d = 20 } } -- 90도 → 월드 20 × 40
			local check = ForestLayout.spotChecker(ctx, { Buildings = { building } })
			expect(check(-3500 + 10 + forest.CityBuffer - 1, 1500)).toBe(false)
			expect(check(-3500 + 10 + forest.CityBuffer + 1, 1500)).toBe(true)
			expect(check(-3500, 1500 + 20 + forest.CityBuffer - 1)).toBe(false)
			expect(check(-3500, 1500 + 20 + forest.CityBuffer + 1)).toBe(true)
		end)

		t.test("도로·다리: 반폭 + RoadBuffer 직전은 거부, 직후는 통과", function()
			local road = { A = { x = -4000, z = 1500 }, B = { x = -3000, z = 1500 }, Width = 20 }
			local bridge = { A = { x = -4000, z = 1000 }, B = { x = -3000, z = 1000 }, Width = 30 }
			local check = ForestLayout.spotChecker(ctx, { Roads = { Segments = { road }, Bridges = { bridge } } })
			expect(check(-3500, 1500 + 10 + forest.RoadBuffer - 1)).toBe(false)
			expect(check(-3500, 1500 + 10 + forest.RoadBuffer + 1)).toBe(true)
			expect(check(-3500, 1000 + 15 + forest.RoadBuffer - 1)).toBe(false)
			expect(check(-3500, 1000 + 15 + forest.RoadBuffer + 1)).toBe(true)
			expect(check(-3500, 1000)).toBe(false)
		end)
	end)

	t.describe("결정성·입력 불변", function()
		t.test("같은 시드 → 같은 숲, 다른 시드 → 다른 숲", function()
			expect(ForestLayout.build(ctx, obstacles)).toEqual(result)
			local other = ForestLayout.build(
				ctxFor(variant(function(c)
					c.Seed = Map.Seed + 1
				end)),
				obstacles
			)
			expect(other.Trees).never.toEqual(trees)
		end)

		t.test("장애물 입력을 고치지 않는다", function()
			expect(obstacles).toEqual(obstaclesBefore)
		end)
	end)
end
