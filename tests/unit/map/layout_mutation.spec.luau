--!nonstrict
-- 3a단계 layout 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 각 변이체마다 같은 검사 묶음을 원본과 변이체에 적용해, 원본은 전부 통과하고 변이체는 지정한 검사 이름에서 실패해야 한다.
-- 검사 이름은 해당 스펙(citylayout / townlayout / baselayout / forestlayout / spawnplan)의 테스트 이름과 같고, 본문은 그 규칙을 모듈 인자로 다시 쓴 것이다.
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local Mutate = require("../../support/Mutate")
	local Kit = require("../../support/MapKit")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local expect = t.expect
	local Geom = Kit.MapGeom

	local LOGIC = "src/shared/Logic/"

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

	-- 검사 묶음 { {이름, function(모듈) → boolean} } 을 모듈에 적용해 실패한 검사 이름 목록을 돌려준다(오류도 실패)
	local function failedChecks(module, checks)
		local failed = {}
		for _, check in checks do
			local ok, result = pcall(check[2], module)
			if not ok or result ~= true then
				table.insert(failed, check[1])
			end
		end
		return failed
	end

	-- 원본은 모두 통과, 변이체는 expectedName 검사에서 실패(그 밖의 검사에서도 실패할 수 있다)
	local function expectCaught(file, find, replace, checks, expectedName)
		local original = Mutate.original(LOGIC .. file)
		expect(failedChecks(original, checks)).toEqual({})
		local mutant = Mutate.load(LOGIC .. file, find, replace)
		local failed = failedChecks(mutant, checks)
		expect(#failed).toBeGreaterThan(0)
		expect(table.find(failed, expectedName) ~= nil).toBe(true)
	end

	-- 공통 입력
	local ctx = ctxFor(Map)
	local zones = Kit.CityLayout.zones(Map)
	local bases = Kit.BaseLayout.build(ctx)
	-- 간선도로 하나가 항구 대도시 북쪽 둑(HarborNorth: 월드 x 1200~3000, z -3400~-2250)을 가로지른다. 가로선 z=-2850 은 구역 격자(z0=-3400 에서 BlockSize 200 간격)에서
	-- 블록 한가운데(-3400 + 550)라서 도시 거리와 겹치지 않고 건물 부지를 실제로 지나간다(거리와 겹치는 선이면 건물이 원래 비켜서 변이체가 안 잡힌다).
	local roads = {
		Segments = {
			{ Id = "RA00001", Kind = "Arterial", A = { x = 1000, z = -2850 }, B = { x = 2900, z = -2850 }, Width = 20 },
		},
		Bridges = {},
	}

	local function isWaterExact(x, z)
		return Kit.Coast.isSea(coast, x, z) or Kit.River.isRiver(rivers, x, z) or Kit.NavMask.classAt(water, x, z) ~= 0
	end

	local function rectOf(b)
		return Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw)
	end

	t.describe("변이: 도시 건물-물 겹침 검사 삭제", function()
		local checks = {
			{
				"물(바다·강) 위에 건물이 없다: 사각형 안 표본점이 모두 육지",
				function(M)
					for _, b in M.build(ctx, zones, roads).Buildings do
						local r = rectOf(b)
						for i = 0, 4 do
							for j = 0, 4 do
								if isWaterExact(r.x0 + (r.x1 - r.x0) * i / 4, r.z0 + (r.z1 - r.z0) * j / 4) then
									return false
								end
							end
						end
					end
					return true
				end,
			},
		}
		t.test(
			"물 겹침 검사를 지운 변이체는 '물(바다·강) 위에 건물이 없다' 검사에서 잡힌다",
			function()
				expectCaught(
					"CityLayout.luau",
					"if not blocked and not rectOnLand(water, footprint, water.CellSize) then",
					"if false then",
					checks,
					checks[1][1]
				)
			end
		)
	end)

	t.describe("변이: 도시 건물-간선도로 간격 검사 삭제", function()
		local checks = {
			{
				"간선도로·다리와 RoadClearance 이상 떨어져 있다",
				function(M)
					for _, b in M.build(ctx, zones, roads).Buildings do
						for _, road in roads.Segments do
							if
								Geom.segmentTouchesRect(
									road.A.x,
									road.A.z,
									road.B.x,
									road.B.z,
									rectOf(b),
									road.Width / 2 + Map.Cities.RoadClearance - 0.05
								)
							then
								return false
							end
						end
					end
					return true
				end,
			},
		}
		t.test(
			"도로 검사를 지운 변이체는 '간선도로·다리와 RoadClearance 이상 떨어져 있다' 검사에서 잡힌다",
			function()
				expectCaught(
					"CityLayout.luau",
					"if not blocked and touchesRoad(footprint) then",
					"if false then",
					checks,
					checks[1][1]
				)
			end
		)
	end)

	t.describe("변이: 마을 간격 검사 삭제", function()
		local checks = {
			{
				"마을 중심 사이 간격 ≥ MinSpacing",
				function(M)
					local sites = M.sites(ctx, zones, bases)
					for i = 1, #sites do
						for j = i + 1, #sites do
							local dx = sites[i].Center.x - sites[j].Center.x
							local dz = sites[i].Center.z - sites[j].Center.z
							if math.sqrt(dx * dx + dz * dz) < Map.Towns.MinSpacing then
								return false
							end
						end
					end
					return true
				end,
			},
		}
		t.test(
			"간격 검사를 지운 변이체는 '마을 중심 사이 간격 ≥ MinSpacing' 검사에서 잡힌다",
			function()
				expectCaught(
					"TownLayout.luau",
					"if math.sqrt(dx * dx + dz * dz) < towns.MinSpacing then",
					"if false then",
					checks,
					checks[1][1]
				)
			end
		)
	end)

	t.describe("변이: 집 간격(겹침) 검사 삭제", function()
		local narrow = variant(function(c)
			c.Towns.HouseSpacing = 8
			c.Towns.HousesMin = 2
		end)
		local checks = {
			{
				"집 간격: HouseSpacing 이 집보다 좁으면 겹치는 집은 건너뛰고 남은 집은 겹치지 않는다",
				function(M)
					local narrowCtx = ctxFor(narrow)
					local sites = Kit.TownLayout.sites(narrowCtx, zones, bases)
					local result = M.build(narrowCtx, sites, { Segments = {}, Bridges = {} })
					local index = Geom.newIndex(100)
					for i, b in result.Buildings do
						Geom.indexInsert(index, i, rectOf(b))
					end
					for _, b in result.Buildings do
						if #Geom.indexQuery(index, rectOf(b), 0) ~= 1 then
							return false
						end
					end
					return #result.Buildings > 0
				end,
			},
		}
		t.test("집 겹침 검사를 지운 변이체는 '집 간격 …' 검사에서 잡힌다", function()
			expectCaught(
				"TownLayout.luau",
				"if Geom.rectsOverlap(rect, other) then",
				"if false then",
				checks,
				checks[1][1]
			)
		end)
	end)

	t.describe("변이: 부두 길이가 해안 거리를 무시", function()
		local function pierOf(base)
			for _, s in base.Structures do
				if s.Kind == "Pier" then
					return s
				end
			end
			return nil
		end
		local function lengthWith(M, dx)
			local cfg = variant(function(c)
				c.Bases[5].X = Map.Bases[5].X + dx / Map.Size
			end)
			return pierOf(M.build(ctxFor(cfg))[5]).Size.w
		end
		local checks = {
			{
				"부두 길이 = (기지 중심에서 해안까지 거리 + Overshoot) - StartX",
				function(M)
					local base = M.build(ctx)[5]
					local pier = pierOf(base)
					local cfgPier = Map.BaseKinds.Naval.Pier
					local shore = Kit.Coast.shoreX(coast, base.Center.z) - base.Center.x
					return math.abs(pier.Size.w - (shore + cfgPier.Overshoot - cfgPier.StartX)) < 0.01
				end,
			},
			{
				"부두 사각형은 육지와 바다를 모두 덮는다(끝은 바다)",
				function(M)
					local pier = pierOf(M.build(ctx)[5])
					local r = Geom.rectFromCenter(pier.Center.x, pier.Center.z, pier.Size.w, pier.Size.d, pier.Yaw)
					return not Kit.Coast.isSea(coast, r.x0, pier.Center.z)
						and r.x1 - Kit.Coast.shoreX(coast, pier.Center.z)
							>= Map.BaseKinds.Naval.Pier.Overshoot - 0.01
				end,
			},
			{
				"부두 길이는 해안 거리를 따른다: 기지를 서쪽으로 400 studs 옮기면 400 늘어난다",
				function(M)
					return math.abs(lengthWith(M, -400) - lengthWith(M, 0) - 400) < 0.05
				end,
			},
		}
		t.test("해안 거리를 무시한 변이체는 '부두 길이 = (…)' 검사에서 잡힌다", function()
			expectCaught(
				"BaseLayout.luau",
				"local endX = shore + pier.Overshoot",
				"local endX = pier.StartX + pier.Overshoot",
				checks,
				checks[1][1]
			)
		end)

		t.test("같은 변이체는 '해안 거리를 따른다' 검사에서도 잡힌다", function()
			expectCaught(
				"BaseLayout.luau",
				"local endX = shore + pier.Overshoot",
				"local endX = pier.StartX + pier.Overshoot",
				checks,
				checks[3][1]
			)
		end)
	end)

	t.describe("변이: 숲 MaxTrees 상한 삭제(군집 안쪽 검사)", function()
		local cfg = variant(function(c)
			c.Forest.MaxTrees = 100
		end)
		local roadsEmpty = { Segments = {}, Bridges = {} }
		local checks = {
			{
				"자리가 충분해도 MaxTrees 에서 멈춘다: MaxTrees=100 → 정확히 100그루",
				function(M)
					return #M.build(ctxFor(cfg), { Zones = zones, Bases = bases, Roads = roadsEmpty }).Trees == 100
				end,
			},
		}
		t.test("상한 검사를 지운 변이체는 'MaxTrees 에서 멈춘다' 검사에서 잡힌다", function()
			expectCaught(
				"ForestLayout.luau",
				"\n\t\t\tif #trees >= forest.MaxTrees then",
				"\n\t\t\tif false then",
				checks,
				checks[1][1]
			)
		end)
	end)

	t.describe("변이: 군대 스폰 라운드로빈 커서가 움직이지 않음", function()
		local spawn =
			Kit.SpawnPlan.build(ctx, { Zones = zones, Bases = bases, Towns = {}, Buildings = {}, Roads = roads })
		local checks = {
			{
				"pick: 요청마다 다음 기지(5곳을 한 바퀴), 기지 안 패드도 라운드로빈",
				function(M)
					local state = M.newState()
					local seen = {}
					for _ = 1, 5 do
						seen[M.pick(spawn, "Military", state, nil).BaseId] = true
					end
					local count = 0
					for _ in seen do
						count += 1
					end
					return count == 5
				end,
			},
		}
		t.test("커서를 멈춘 변이체는 'pick: 요청마다 다음 기지' 검사에서 잡힌다", function()
			expectCaught(
				"SpawnPlan.luau",
				"state.MilitaryCursor = (state.MilitaryCursor + 1) % #order",
				"state.MilitaryCursor = state.MilitaryCursor % #order",
				checks,
				checks[1][1]
			)
		end)
	end)
end
