--!nonstrict
-- 3a단계 roads 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 각 변이체마다 같은 검사 묶음을 원본과 변이체에 적용해, 원본은 전부 통과하고 변이체는 지정한 검사 이름에서 실패해야 한다.
-- 변이: ① 연결 검사 삭제(isConnected, 고립 노드 오류) ② 다리 길이 상한 무시 ③ 바다 셀 허용 ④(덤) 폭 넓은 강 건너기 허용 ⑤ 장애물 무시 ⑥ 항행 물길 다리 비용(D-377 NavBridgeCost) 무시.
-- 검사 묶음은 roadnetwork.spec 의 핵심 규칙을 모듈 인자로 다시 쓴 것이다(작은 고정 입력).
return function(t)
	local Mutate = require("../../support/Mutate")
	local Coast = t.load("shared/Logic/Coast")
	local River = t.load("shared/Logic/River")
	local NavMask = t.load("shared/Logic/NavMask")
	local expect = t.expect

	local Kit = { Coast = Coast, River = River, NavMask = NavMask }
	local FILE = "src/shared/Logic/RoadNetwork.luau"

	local function world(opts)
		local rivers = { Order = {}, DepthPerWidth = 0.1, MinDepth = 2, MaxDepth = 10 }
		if opts.River ~= nil then
			rivers.Order = { "A" }
			rivers.A = { Kind = "Main", Points = opts.River }
		end
		local cfg = {
			Size = 2000,
			NavMinWidth = 250,
			MaxBridgeLength = opts.MaxBridge or 300,
			Raster = { CellSize = 10, BedStep = 0.5 },
			Coast = {
				Points = opts.Coast or { { X = 0.95, Z = 0 }, { X = 0.95, Z = 1 } },
				SeaDepth = 20,
				ShoreRampWidth = 40,
			},
			Rivers = rivers,
			Roads = {
				CellSize = 50,
				ArterialWidth = 20,
				BridgeWidth = 18,
				NeighborLinks = 3,
				ExtraLinks = 0,
				LandCost = 1,
				RiverCost = 8,
				WideRiverWidth = opts.Wide or 400,
				NavBridgeCost = opts.NavBridgeCost,
				MaxRetries = 4,
			},
		}
		local coast, riverData = Coast.build(cfg), River.build(cfg)
		local water = NavMask.build(cfg, coast, riverData)
		return {
			Cfg = cfg,
			Coast = coast,
			Rivers = riverData,
			Water = water,
			Ctx = { Cfg = cfg, Kit = Kit, Coast = coast, Rivers = riverData, Water = water, Step = function() end },
		}
	end

	local function node(id, x, z)
		return { Id = id, Kind = string.match(id, "^(%a+):"), x = x, z = z }
	end

	local RIVER_100 = { { X = 0.5, Z = 0, Width = 100 }, { X = 0.5, Z = 1, Width = 100 } }
	local RIVER_300 = { { X = 0.5, Z = 0, Width = 300 }, { X = 0.5, Z = 1, Width = 300 } }
	local BAY = {
		{ X = 0.9, Z = 0 },
		{ X = 0.9, Z = 0.3 },
		{ X = 0.55, Z = 0.5 },
		{ X = 0.9, Z = 0.7 },
		{ X = 0.9, Z = 1 },
	}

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
	local function expectCaught(find, replace, checks, expectedName)
		local original = Mutate.original(FILE)
		expect(failedChecks(original, checks)).toEqual({})
		local mutant = Mutate.load(FILE, find, replace)
		local failed = failedChecks(mutant, checks)
		expect(#failed).toBeGreaterThan(0)
		expect(table.find(failed, expectedName) ~= nil).toBe(true)
	end

	-- 한 모듈로 도로를 만들어 보고, 오류면 (false, 메시지), 성공이면 (true, roads)
	local function try(module, w, nodes, obstacles)
		return pcall(module.build, w.Ctx, nodes, obstacles)
	end

	local function wetPoint(w, roads)
		for _, s in roads.Segments do
			local dx, dz = s.B.x - s.A.x, s.B.z - s.A.z
			local m = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz) / 2))
			for k = 0, m do
				local x, z = s.A.x + dx * k / m, s.A.z + dz * k / m
				if Coast.isSea(w.Coast, x, z) or River.isRiver(w.Rivers, x, z) then
					return true
				end
			end
		end
		return false
	end

	-- ===== ① 연결 검사 삭제 =====
	t.describe("변이: 연결 검사 삭제", function()
		local NAME_GRAPH = "isConnected 는 이어지지 않은 노드가 있으면 거짓"
		local NAME_ISOLATED = "끝까지 못 잇으면 error 이고 고립 노드 Id 가 메시지에 있다"
		local checks = {
			{
				NAME_GRAPH,
				function(M)
					local nodes = { { Id = "Hub:A" }, { Id = "Hub:B" }, { Id = "Hub:C" } }
					local roads = {
						Nodes = nodes,
						Edges = {
							{ Id = "RE001", A = "Hub:A", B = "Hub:B", SegmentIds = {}, BridgeIds = {}, Length = 1 },
						},
						Segments = {},
						Bridges = {},
					}
					return M.isConnected(roads) == false
				end,
			},
			{
				NAME_ISOLATED,
				function(M)
					local w = world({ River = RIVER_300, MaxBridge = 1000, Wide = 300 })
					local ok, message = try(M, w, {
						node("Hub:A", -575, 25),
						node("Hub:B", -575, 425),
						node("Town:Island", 625, 25),
					})
					return not ok and string.find(message, "Town:Island", 1, true) ~= nil
				end,
			},
		}

		t.test(
			"isConnected 가 항상 참인 변이체는 '이어지지 않은 노드가 있으면 거짓' 검사에서 잡힌다",
			function()
				expectCaught("return components <= 1", "return true", checks, NAME_GRAPH)
			end
		)

		t.test(
			"고립 노드 오류를 지운 변이체는 '고립 노드 Id 가 메시지에 있다' 검사에서 잡힌다",
			function()
				expectCaught(
					"if components > 1 then\n\t\tlocal sizes",
					"if false then\n\t\tlocal sizes",
					checks,
					NAME_ISOLATED
				)
			end
		)
	end)

	-- ===== ② 다리 길이 상한 무시 =====
	t.describe("변이: 다리 길이 상한 무시", function()
		local NAME_LIMIT = "다리가 MaxBridgeLength 보다 길어지면 놓지 않고 고립 오류"
		local NAME_LENGTH = "다리 Length 는 MaxBridgeLength 이하"
		local checks = {
			{
				NAME_LIMIT,
				function(M)
					local w = world({ River = RIVER_100, MaxBridge = 60 })
					local ok = try(M, w, { node("Hub:West", -575, 25), node("Town:East", 625, 25) })
					return ok == false
				end,
			},
			{
				NAME_LENGTH,
				function(M)
					local w = world({ River = RIVER_100, MaxBridge = 300 })
					local ok, roads = try(M, w, { node("Hub:West", -575, 25), node("Town:East", 625, 25) })
					if not ok or #roads.Bridges == 0 then
						return false
					end
					for _, b in roads.Bridges do
						if b.Length > 300 then
							return false
						end
					end
					return true
				end,
			},
		}

		t.test(
			"상한 비교를 지운 변이체는 '상한을 넘으면 놓지 않는다' 검사에서 잡힌다",
			function()
				expectCaught("return (count + 1) * step > maxLength + 1e-6", "return false", checks, NAME_LIMIT)
			end
		)
	end)

	-- ===== ③ 바다 셀 허용 =====
	t.describe("변이: 바다 셀 허용", function()
		local NAME_SEA = "바다를 돌아서 간다: 도로 표본이 바다에 닿지 않는다"
		local checks = {
			{
				NAME_SEA,
				function(M)
					local w = world({ Coast = BAY })
					local ok, roads = try(M, w, { node("Town:N", 725, -675), node("Town:S", 725, 725) })
					return ok and not wetPoint(w, roads)
				end,
			},
		}

		t.test("바다 판정을 지운 변이체는 '바다를 돌아서 간다' 검사에서 잡힌다", function()
			expectCaught("return SEA_WET", "return nil", checks, NAME_SEA)
		end)
	end)

	-- ===== ④ 폭이 넓은 강 건너기 허용 =====
	t.describe("변이: 넓은 강도 건넌다", function()
		local NAME_WIDE = "폭 >= WideRiverWidth 인 강은 건너지 않는다"
		local checks = {
			{
				NAME_WIDE,
				function(M)
					local w = world({ River = RIVER_300, MaxBridge = 1000, Wide = 300 })
					local ok, message = try(M, w, { node("Hub:West", -575, 25), node("Town:East", 625, 25) })
					return not ok and string.find(message, "고립", 1, true) ~= nil
				end,
			},
		}

		t.test(
			"폭 비교를 지운 변이체는 '넓은 강은 건너지 않는다' 검사에서 잡힌다",
			function()
				expectCaught(
					'return wet.Kind ~= "River" or wet.Width >= wideWidth',
					'return wet.Kind ~= "River"',
					checks,
					NAME_WIDE
				)
			end
		)
	end)

	-- ===== ⑤ 장애물(기지 영역·구조물) 무시 =====
	t.describe("변이: 장애물 무시", function()
		local NAME_OBSTACLE = "장애물을 비켜 간다: 도로 표본이 사각형 안에 들어오지 않는다"
		local NAME_ANCHOR = "연결점 후보가 장애물 안이면 건너뛴다"
		local WALL = { Id = "Wall", x0 = -100, z0 = -300, x1 = 100, z1 = 300 }
		local BLOCK = { Id = "Block", x0 = -60, z0 = 130, x1 = 60, z1 = 300 }
		local function insideRect(roads, o)
			for _, s in roads.Segments do
				local dx, dz = s.B.x - s.A.x, s.B.z - s.A.z
				local m = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz)))
				for k = 0, m do
					local x, z = s.A.x + dx * k / m, s.A.z + dz * k / m
					if x >= o.x0 - 9.5 and x <= o.x1 + 9.5 and z >= o.z0 - 9.5 and z <= o.z1 + 9.5 then
						return true
					end
				end
			end
			return false
		end
		local checks = {
			{
				NAME_OBSTACLE,
				function(M)
					local w = world({})
					local ok, roads = try(M, w, { node("Hub:A", -575, 25), node("Town:B", 625, 25) }, { WALL })
					return ok and not insideRect(roads, WALL)
				end,
			},
			{
				NAME_ANCHOR,
				function(M)
					local w = world({})
					local ok, roads = try(M, w, { node("Hub:A", 0, 110), node("Town:B", 0, -475) }, { BLOCK })
					return ok and not insideRect(roads, BLOCK)
				end,
			},
		}

		t.test(
			"이동 막힘 판정을 지운 변이체는 '장애물을 비켜 간다' 검사에서 잡힌다",
			function()
				expectCaught("if latticeBlocked(i0 + di * k, j0 + dj * k) then", "if false then", checks, NAME_OBSTACLE)
			end
		)

		t.test(
			"연결점 후보의 장애물 검사를 지운 변이체는 '연결점 후보가 장애물 안이면 건너뛴다' 검사에서 잡힌다",
			function()
				expectCaught(
					"local clear = not segmentBlocked(node.x, node.z, candidate.X, candidate.Z)",
					"local clear = true",
					checks,
					NAME_ANCHOR
				)
			end
		)
	end)

	-- ===== ⑥ 항행 물길 다리 비용 무시(D-377) =====
	t.describe("변이: 항행 물길 위 다리 비용 무시", function()
		local NAME_NAV =
			"항행 물길(폭 >= NavMinWidth) 위 다리는 비싸서 폭이 좁은 상류(항행 불가)로 돌아 건넌다"
		-- 폭 100(북) → 300(남)으로 벌어지는 세로 강(폭 250 = z 500). 두 노드는 z = 775(폭 277.5, 항행 가능)의 서·동쪽
		local FUNNEL = { { X = 0.5, Z = 0, Width = 100 }, { X = 0.5, Z = 1, Width = 300 } }
		local checks = {
			{
				NAME_NAV,
				function(M)
					local w = world({ River = FUNNEL, MaxBridge = 400, NavBridgeCost = 40 })
					local ok, roads = try(M, w, { node("Hub:West", -575, 775), node("Town:East", 625, 775) })
					if not ok or #roads.Bridges ~= 1 then
						return false
					end
					local bridge = roads.Bridges[1]
					return bridge.A.z < 500 and bridge.B.z < 500 -- 폭 250 이 되는 z = 500 보다 북쪽에서 건넌다
				end,
			},
		}

		t.test(
			"비용 항을 지운 변이체는 '항행 물길 위 다리는 비싸서 돌아 건넌다' 검사에서 잡힌다",
			function()
				expectCaught("cost += cell * landCost * navBridgeCost", "cost += 0", checks, NAME_NAV)
			end
		)
	end)
end
