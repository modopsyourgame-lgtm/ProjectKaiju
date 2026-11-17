--!nonstrict
-- 3a단계 roads: RoadNetwork 를 작은 고정 입력(손으로 만든 해안·강)으로 시험한다. 계약: docs/stages/stage-3a.md §3.7, 결정 D-061.
-- 사양: "도로가 도시·마을·기지를 잇는다." → 모든 노드가 한 그래프로 연결, 바다 위 도로 없음, 다리는 강 위에서만(MaxBridgeLength 이하),
--       폭이 WideRiverWidth 이상인 하류는 건너지 않는다, 끝까지 못 잇으면 error(고립 노드 이름 포함), 결정적.
-- 실제 지형 시나리오는 roadnetwork_scenarios.spec, 변이 시험은 roads_mutation.spec.
return function(t)
	local RoadNetwork = t.load("shared/Logic/RoadNetwork")
	local Coast = t.load("shared/Logic/Coast")
	local River = t.load("shared/Logic/River")
	local NavMask = t.load("shared/Logic/NavMask")
	local expect = t.expect

	local Kit = { Coast = Coast, River = River, NavMask = NavMask }

	-- ===== 작은 세계: 한 변 2000 studs(월드 -1000 ~ 1000), 도로 격자 50 studs(셀 중심 = -975 + 50k), 표본 간격 5 studs =====
	-- opts: Coast(정규화 점 목록), River({ {X,Z,Width}... } 한 줄기 강 "A"), MaxBridge, Wide, ExtraLinks, NavBridgeCost(D-377: 항행 가능 물길 위 이동의 추가 비용 배, 없으면 0)
	local function world(opts)
		opts = opts or {}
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
				ExtraLinks = opts.ExtraLinks or 0,
				LandCost = 1,
				RiverCost = 8,
				WideRiverWidth = opts.Wide or 400,
				NavBridgeCost = opts.NavBridgeCost,
				MaxRetries = 4,
			},
		}
		local coast, riverData = Coast.build(cfg), River.build(cfg)
		local w = {
			Cfg = cfg,
			Coast = coast,
			Rivers = riverData,
			Water = NavMask.build(cfg, coast, riverData),
		}
		w.Ctx = { Cfg = cfg, Kit = Kit, Coast = coast, Rivers = riverData, Water = w.Water, Step = function() end }
		return w
	end

	local function node(id, x, z)
		return { Id = id, Kind = string.match(id, "^(%a+):"), x = x, z = z }
	end

	local function build(w, nodes, obstacles)
		return RoadNetwork.build(w.Ctx, nodes, obstacles)
	end

	local function samplesOf(a, b, step, fn)
		local dx, dz = b.x - a.x, b.z - a.z
		local m = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz) / step))
		for k = 0, m do
			fn(a.x + dx * k / m, a.z + dz * k / m)
		end
	end

	-- 물(바다 또는 강 안)인 점: 해석적 판정과 물 격자 판정 어느 쪽이든
	local function isWet(w, x, z)
		return Coast.isSea(w.Coast, x, z) or River.isRiver(w.Rivers, x, z) or NavMask.classAt(w.Water, x, z) ~= 0
	end

	-- 모든 Segment 위의 물 위 표본(없으면 nil)
	local function wetPointOnSegments(w, roads)
		local found = nil
		for _, segment in roads.Segments do
			samplesOf(segment.A, segment.B, 2, function(x, z)
				if found == nil and isWet(w, x, z) then
					found = { Segment = segment.Id, x = x, z = z }
				end
			end)
		end
		return found
	end

	-- 도로가 기하학적으로 이어져 있는가: 선분·다리의 끝점을 점 키로 이어서 모든 노드 좌표가 한 덩어리
	local function geometricallyConnected(roads)
		local parent = {}
		local function key(p)
			return string.format("%.2f,%.2f", p.x, p.z)
		end
		local function find(k)
			if parent[k] == nil then
				parent[k] = k
			end
			while parent[k] ~= k do
				parent[k] = parent[parent[k]]
				k = parent[k]
			end
			return k
		end
		local function link(a, b)
			parent[find(key(a))] = find(key(b))
		end
		for _, s in roads.Segments do
			link(s.A, s.B)
		end
		for _, b in roads.Bridges do
			link(b.A, b.B)
		end
		local root = nil
		for _, n in roads.Nodes do
			local r = find(key(n))
			if root == nil then
				root = r
			elseif r ~= root then
				return false
			end
		end
		return true
	end

	-- 두 축 정렬 선분이 길이 > 0 으로 겹치는가(같은 줄 위)
	local function overlapsCollinear(a, b)
		local function bounds(s)
			return math.min(s.A.x, s.B.x), math.max(s.A.x, s.B.x), math.min(s.A.z, s.B.z), math.max(s.A.z, s.B.z)
		end
		local ax0, ax1, az0, az1 = bounds(a)
		local bx0, bx1, bz0, bz1 = bounds(b)
		local aHorizontal, bHorizontal = az0 == az1, bz0 == bz1
		local aVertical, bVertical = ax0 == ax1, bx0 == bx1
		if aHorizontal and bHorizontal and az0 == bz0 then
			return math.min(ax1, bx1) - math.max(ax0, bx0) > 1e-6
		end
		if aVertical and bVertical and ax0 == bx0 then
			return math.min(az1, bz1) - math.max(az0, bz0) > 1e-6
		end
		return false
	end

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

	local RIVER_100 = { { X = 0.5, Z = 0, Width = 100 }, { X = 0.5, Z = 1, Width = 100 } } -- 세로 강 폭 100(x -50 ~ 50)

	t.describe("노드를 잇는 연결 그래프", function()
		t.test("두 노드 = 간선 하나, 선분이 두 노드를 잇고 연결 그래프다", function()
			local w = world()
			local roads = build(w, { node("Hub:A", -575, 25), node("Town:B", 625, 25) })
			expect(#roads.Nodes).toBe(2)
			expect(#roads.Edges).toBe(1)
			expect(roads.Edges[1].A).toBe("Hub:A")
			expect(roads.Edges[1].B).toBe("Town:B")
			expect(roads.Edges[1].Length).toBe(1200)
			expect(RoadNetwork.isConnected(roads)).toBe(true)
			expect(geometricallyConnected(roads)).toBe(true)
			expect(#roads.Bridges).toBe(0)
			-- 같은 방향 연속 구간은 직선 한 개로 합쳐진다
			expect(#roads.Segments).toBe(1)
			expect(roads.Segments[1].Kind).toBe("Arterial")
			expect(roads.Segments[1].Width).toBe(w.Cfg.Roads.ArterialWidth)
		end)

		t.test("노드가 없거나 하나면 간선이 없고 연결 상태다", function()
			local w = world()
			local none = build(w, {})
			expect(#none.Nodes).toBe(0)
			expect(#none.Edges).toBe(0)
			expect(RoadNetwork.isConnected(none)).toBe(true)
			local one = build(w, { node("Gate:Only", 25, 25) })
			expect(#one.Nodes).toBe(1)
			expect(#one.Edges).toBe(0)
			expect(#one.Segments).toBe(0)
			expect(RoadNetwork.isConnected(one)).toBe(true)
		end)

		t.test(
			"노드 여러 개: 모든 노드가 한 덩어리이고 도로도 기하학적으로 이어져 있다",
			function()
				local w = world()
				local nodes = {
					node("Gate:G1", -825, -775),
					node("Hub:H1", -125, -225),
					node("Hub:H2", 475, 275),
					node("Town:T1", -725, 625),
					node("Town:T2", 625, -675),
					node("Town:T3", 25, 825),
				}
				local roads = build(w, nodes)
				expect(#roads.Nodes).toBe(6)
				expect(RoadNetwork.isConnected(roads)).toBe(true)
				expect(geometricallyConnected(roads)).toBe(true)
				expect(#roads.Edges).toBeGreaterThanOrEqual(5)
				for _, n in roads.Nodes do
					local touched = false
					for _, e in roads.Edges do
						if e.A == n.Id or e.B == n.Id then
							touched = true
						end
					end
					expect(touched).toBe(true)
				end
			end
		)

		t.test(
			"Id 규칙: 노드 Id 정렬, 선분 RA#####·다리 BR###·간선 RE### 오름차순, 간선의 선분·다리 Id 가 실재한다",
			function()
				local w = world({ River = RIVER_100 })
				local roads = build(w, {
					node("Town:Z", 625, 25),
					node("Gate:A", -575, 25),
					node("Hub:M", -575, 725),
				})
				expect(roads.Nodes[1].Id).toBe("Gate:A")
				expect(roads.Nodes[2].Id).toBe("Hub:M")
				expect(roads.Nodes[3].Id).toBe("Town:Z")
				local known = {}
				local lastId = ""
				for _, s in roads.Segments do
					expect(string.match(s.Id, "^RA%d%d%d%d%d$") ~= nil).toBe(true)
					expect(s.Id > lastId).toBe(true)
					lastId = s.Id
					known[s.Id] = true
				end
				lastId = ""
				for _, b in roads.Bridges do
					expect(string.match(b.Id, "^BR%d%d%d$") ~= nil).toBe(true)
					expect(b.Id > lastId).toBe(true)
					lastId = b.Id
					known[b.Id] = true
				end
				lastId = ""
				local edgeIds = {}
				for _, e in roads.Edges do
					expect(string.match(e.Id, "^RE%d%d%d$") ~= nil).toBe(true)
					expect(e.Id > lastId).toBe(true)
					lastId = e.Id
					edgeIds[e.Id] = e
					local sum = 0
					for _, id in e.SegmentIds do
						expect(known[id]).toBe(true)
						for _, s in roads.Segments do
							if s.Id == id then
								sum += math.sqrt((s.B.x - s.A.x) ^ 2 + (s.B.z - s.A.z) ^ 2)
							end
						end
					end
					for _, id in e.BridgeIds do
						expect(known[id]).toBe(true)
						for _, b in roads.Bridges do
							if b.Id == id then
								sum += b.Length
							end
						end
					end
					expect(math.abs(sum - e.Length)).toBeLessThan(0.05)
				end
				for _, b in roads.Bridges do
					local edge = edgeIds[b.EdgeId]
					expect(edge ~= nil).toBe(true)
					expect(table.find(edge.BridgeIds, b.Id) ~= nil).toBe(true)
				end
			end
		)

		t.test(
			"같은 입력이면 같은 결과이고, 입력 순서가 달라도 같으며, 입력을 고치지 않는다",
			function()
				local w = world({ River = RIVER_100, ExtraLinks = 2 })
				local nodes = {
					node("Gate:G1", -825, -775),
					node("Hub:H1", -125, -225),
					node("Hub:H2", 475, 275),
					node("Town:T1", -725, 625),
					node("Town:T2", 625, -675),
				}
				local before = deepCopy(nodes)
				local first = build(w, nodes)
				expect(nodes).toEqual(before)
				expect(build(w, nodes)).toEqual(first)
				local reversed = {}
				for i = #nodes, 1, -1 do
					table.insert(reversed, nodes[i])
				end
				expect(build(w, reversed)).toEqual(first)
			end
		)

		t.test(
			"노드가 격자 중심에 있지 않으면 노드에서 연결점까지 짧은 선분이 더해진다",
			function()
				local w = world()
				local a, b = node("Hub:A", -570, 33), node("Town:B", 612, 41)
				local roads = build(w, { a, b })
				expect(geometricallyConnected(roads)).toBe(true)
				expect(wetPointOnSegments(w, roads)).toBeNil()
				for _, n in { a, b } do
					local endpoint = false
					for _, s in roads.Segments do
						if (s.A.x == n.x and s.A.z == n.z) or (s.B.x == n.x and s.B.z == n.z) then
							endpoint = true
						end
					end
					expect(endpoint).toBe(true)
				end
			end
		)

		t.test("선분은 서로 겹치지 않는다(도로가 만나는 곳에서만 끊어 합친다)", function()
			local w = world({ ExtraLinks = 3 })
			local roads = build(w, {
				node("Town:A", -475, -475),
				node("Town:B", -75, -475),
				node("Town:C", -75, -75),
				node("Town:D", -475, -75),
				node("Town:E", 325, -275),
			})
			for i = 1, #roads.Segments do
				for j = i + 1, #roads.Segments do
					expect(overlapsCollinear(roads.Segments[i], roads.Segments[j])).toBe(false)
				end
			end
			expect(geometricallyConnected(roads)).toBe(true)
		end)
	end)

	t.describe("순환 도로(ExtraLinks)", function()
		local square = {
			node("Town:A", -475, -475),
			node("Town:B", -75, -475),
			node("Town:C", -75, -75),
			node("Town:D", -475, -75),
		}

		t.test(
			"ExtraLinks = 0 이면 나무(노드 수 - 1 개 간선), 1 이면 돌아가는 길이 긴 쌍을 하나 더 잇는다",
			function()
				local tree = build(world({ ExtraLinks = 0 }), square)
				expect(#tree.Edges).toBe(3)
				local withCycle = build(world({ ExtraLinks = 1 }), square)
				expect(#withCycle.Edges).toBe(4)
				expect(RoadNetwork.isConnected(withCycle)).toBe(true)
				-- 순환: 네 변이 모두 있다(선분 4개)
				expect(#withCycle.Segments).toBe(4)
			end
		)
	end)

	t.describe("바다 위 도로 없음", function()
		-- 만이 있는 해안: z=0 에서 x=700 이던 해안이 z=0.5 에서 x=100 까지 서쪽으로 파고든다. 두 노드(x=725)를 직선으로 이으면 만(바다)을 지난다.
		local bay = {
			{ X = 0.9, Z = 0 },
			{ X = 0.9, Z = 0.3 },
			{ X = 0.55, Z = 0.5 },
			{ X = 0.9, Z = 0.7 },
			{ X = 0.9, Z = 1 },
		}

		t.test(
			"바다를 돌아서 간다: 어느 선분·표본도 바다가 아니고 물 격자 Sea 셀도 아니다",
			function()
				local w = world({ Coast = bay })
				local north, south = node("Town:N", 725, -675), node("Town:S", 725, 725)
				expect(Coast.isSea(w.Coast, 725, 0)).toBe(true) -- 직선 경로는 바다를 지난다
				local roads = build(w, { north, south })
				expect(wetPointOnSegments(w, roads)).toBeNil()
				expect(#roads.Bridges).toBe(0)
				expect(geometricallyConnected(roads)).toBe(true)
				expect(roads.Edges[1].Length).toBeGreaterThan(1400 + 600) -- 직선(1400)보다 크게 돌아간다
				for _, s in roads.Segments do
					samplesOf(s.A, s.B, 5, function(x, z)
						expect(x).toBeLessThan(Coast.shoreX(w.Coast, z))
					end)
				end
			end
		)

		t.test("바다 위나 맵 밖에 놓인 노드는 오류(노드 Id 가 메시지에 들어 있다)", function()
			local w = world()
			local ok, message = pcall(build, w, { node("Town:Ok", 25, 25), node("Town:Sea", 1000, 25) })
			expect(ok).toBe(false)
			expect(string.find(message, "Town:Sea", 1, true) ~= nil).toBe(true)
			local okOut, messageOut = pcall(build, w, { node("Town:Ok", 25, 25), node("Town:Out", 3000, 25) })
			expect(okOut).toBe(false)
			expect(string.find(messageOut, "Town:Out", 1, true) ~= nil).toBe(true)
		end)
	end)

	t.describe("다리는 강 위에서만", function()
		local west, east = node("Hub:West", -575, 25), node("Town:East", 625, 25)

		t.test(
			"강을 건너면 다리 하나: 양 끝은 육지, 가운데는 강 위, 선분은 물 위에 없다",
			function()
				local w = world({ River = RIVER_100 })
				local roads = build(w, { west, east })
				expect(#roads.Bridges).toBe(1)
				local bridge = roads.Bridges[1]
				expect(bridge.RiverId).toBe("A")
				expect(bridge.Width).toBe(w.Cfg.Roads.BridgeWidth)
				expect(bridge.EdgeId).toBe(roads.Edges[1].Id)
				expect(roads.Edges[1].BridgeIds).toEqual({ bridge.Id })
				expect(isWet(w, bridge.A.x, bridge.A.z)).toBe(false)
				expect(isWet(w, bridge.B.x, bridge.B.z)).toBe(false)
				expect(River.isRiver(w.Rivers, (bridge.A.x + bridge.B.x) / 2, (bridge.A.z + bridge.B.z) / 2)).toBe(true)
				-- 한 직선: 가로 다리
				expect(bridge.A.z).toBe(bridge.B.z)
				expect(bridge.Length).toBeGreaterThanOrEqual(100)
				expect(bridge.Length).toBeLessThanOrEqual(w.Cfg.MaxBridgeLength)
				expect(math.abs(bridge.Length - math.abs(bridge.B.x - bridge.A.x))).toBeLessThan(0.01)
				expect(wetPointOnSegments(w, roads)).toBeNil()
				expect(geometricallyConnected(roads)).toBe(true)
				-- 다리의 모든 점은 강 안이거나 양 끝(육지) 근처의 강 밖이다: 다리 밖(x<-50 또는 x>50)에 강 위 점은 없다
				samplesOf(bridge.A, bridge.B, 1, function(x, z)
					if River.isRiver(w.Rivers, x, z) then
						expect(math.abs(x)).toBeLessThanOrEqual(50.01)
					end
				end)
			end
		)

		t.test(
			"다리 길이 상한(MaxBridgeLength): 길이와 같으면 놓고, 조금이라도 짧으면 놓을 수 없다",
			function()
				local length = build(world({ River = RIVER_100, MaxBridge = 1000 }), { west, east }).Bridges[1].Length
				local exact = build(world({ River = RIVER_100, MaxBridge = length }), { west, east })
				expect(exact.Bridges[1].Length).toBeLessThanOrEqual(length)
				local ok, message = pcall(build, world({ River = RIVER_100, MaxBridge = length - 1 }), { west, east })
				expect(ok).toBe(false)
				-- 오류 메시지에 고립된 노드 이름(큰 덩어리 밖)이 들어 있다
				expect(
					string.find(message, "Town:East", 1, true) ~= nil
						or string.find(message, "Hub:West", 1, true) ~= nil
				).toBe(true)
			end
		)

		t.test(
			"폭 >= WideRiverWidth 인 강은 건너지 않는다(경계값: 같으면 불가, 1 더 크면 가능)",
			function()
				local wide = { { X = 0.5, Z = 0, Width = 300 }, { X = 0.5, Z = 1, Width = 300 } }
				local blocked, message =
					pcall(build, world({ River = wide, MaxBridge = 1000, Wide = 300 }), { west, east })
				expect(blocked).toBe(false)
				expect(string.find(message, "고립", 1, true) ~= nil).toBe(true)
				local roads = build(world({ River = wide, MaxBridge = 1000, Wide = 301 }), { west, east })
				expect(#roads.Bridges).toBe(1)
				expect(roads.Bridges[1].Length).toBeGreaterThanOrEqual(300)
			end
		)

		t.test(
			"하류가 넓어지는 강: 폭이 넓은 쪽(남쪽)을 피하고 좁은 상류에서 건넌다",
			function()
				-- 폭 60(북) → 500(남). 폭 400 은 z ≈ +546 에서 시작한다. 두 노드는 z = 875 의 서·동쪽.
				local taper = { { X = 0.5, Z = 0, Width = 60 }, { X = 0.5, Z = 1, Width = 500 } }
				local w = world({ River = taper, MaxBridge = 500 })
				local roads = build(w, { node("Town:W", -575, 875), node("Town:E", 625, 875) })
				expect(#roads.Bridges).toBeGreaterThanOrEqual(1)
				for _, bridge in roads.Bridges do
					samplesOf(bridge.A, bridge.B, 5, function(x, z)
						local hit = River.query(w.Rivers, x, z)
						expect(hit.Width).toBeLessThan(w.Cfg.Roads.WideRiverWidth)
					end)
					expect(bridge.Length).toBeLessThanOrEqual(500)
				end
				expect(wetPointOnSegments(w, roads)).toBeNil()
			end
		)

		t.test(
			"비스듬한 강: 다리는 모두 가로·세로 한 직선이고 물 위에서 꺾이거나 다른 도로와 만나지 않는다",
			function()
				local diagonal = { { X = -0.1, Z = -0.1, Width = 100 }, { X = 1.1, Z = 1.1, Width = 100 } } -- 맵 양 끝 밖까지 이어진 강
				local w = world({ River = diagonal, MaxBridge = 400, ExtraLinks = 2 })
				local roads = build(w, {
					node("Town:A", -475, 425), -- 강(z = x) 남서쪽
					node("Town:B", 475, -425), -- 북동쪽
					node("Town:C", -375, 825),
					node("Town:D", 375, -775),
				})
				expect(#roads.Bridges).toBeGreaterThanOrEqual(1)
				for _, bridge in roads.Bridges do
					expect(bridge.A.x == bridge.B.x or bridge.A.z == bridge.B.z).toBe(true)
					expect(bridge.Length).toBeLessThanOrEqual(w.Cfg.MaxBridgeLength)
					expect(isWet(w, bridge.A.x, bridge.A.z)).toBe(false)
					expect(isWet(w, bridge.B.x, bridge.B.z)).toBe(false)
					-- 어떤 선분의 끝점도 다리의 안쪽(양 끝 제외)에 있지 않다
					for _, s in roads.Segments do
						for _, p in { s.A, s.B } do
							local onBridgeInterior = (
								bridge.A.x == bridge.B.x
								and p.x == bridge.A.x
								and p.z > math.min(bridge.A.z, bridge.B.z)
								and p.z < math.max(bridge.A.z, bridge.B.z)
							)
								or (
									bridge.A.z == bridge.B.z
									and p.z == bridge.A.z
									and p.x > math.min(bridge.A.x, bridge.B.x)
									and p.x < math.max(bridge.A.x, bridge.B.x)
								)
							expect(onBridgeInterior).toBe(false)
						end
					end
				end
				expect(wetPointOnSegments(w, roads)).toBeNil()
				expect(RoadNetwork.isConnected(roads)).toBe(true)
				expect(geometricallyConnected(roads)).toBe(true)
			end
		)
	end)

	-- D-377: 항행 가능한 물길(폭 >= NavMinWidth = 250) 위를 지나는 다리는 상판이 함선 높이 위라서 비싸다 → Roads.NavBridgeCost 만큼 비용을 더해 되도록 피한다.
	t.describe("항행 물길 위 다리는 비싸다(NavBridgeCost)", function()
		-- 폭 100(북) → 300(남)으로 벌어지는 세로 강: 폭 250 이 되는 곳은 z = 500. 그 북쪽은 항행 불가(폭 < 250), 남쪽은 항행 가능. 폭 400 은 넘지 않는다.
		local FUNNEL = { { X = 0.5, Z = 0, Width = 100 }, { X = 0.5, Z = 1, Width = 300 } }
		-- 두 노드는 z = 775(강 폭 277.5 = 항행 가능)의 서·동쪽: 곧장 건너면 항행 물길 위 다리, 북쪽(z <= 475, 폭 <= 247.5)으로 돌면 일반 다리
		local west, east = node("Hub:West", -575, 775), node("Town:East", 625, 775)

		local function widestUnder(w, bridge)
			local widest = 0
			samplesOf(bridge.A, bridge.B, 2, function(x, z)
				local hit = River.query(w.Rivers, x, z)
				if hit ~= nil and hit.Inside and hit.Width > widest then
					widest = hit.Width
				end
			end)
			return widest
		end

		t.test(
			"비용이 없으면(0) 곧장 항행 물길을 건너고, 비용이 크면 좁은 상류(항행 불가)로 돌아가 건넌다",
			function()
				local freeWorld = world({ River = FUNNEL, MaxBridge = 400 })
				local free = build(freeWorld, { west, east })
				expect(#free.Bridges).toBe(1)
				expect(widestUnder(freeWorld, free.Bridges[1])).toBeGreaterThanOrEqual(freeWorld.Cfg.NavMinWidth)
				expect(math.abs(free.Bridges[1].A.z - 775)).toBeLessThan(60) -- 두 노드 높이에서 곧장

				local costlyWorld = world({ River = FUNNEL, MaxBridge = 400, NavBridgeCost = 40 })
				local costly = build(costlyWorld, { west, east })
				expect(#costly.Bridges).toBe(1)
				local bridge = costly.Bridges[1]
				expect(widestUnder(costlyWorld, bridge)).toBeLessThan(costlyWorld.Cfg.NavMinWidth)
				expect(bridge.A.z).toBeLessThan(500) -- 폭 250 이 되는 z = 500 보다 북쪽
				expect(costly.Edges[1].Length).toBeGreaterThan(free.Edges[1].Length) -- 돌아가니 도로가 더 길다
				expect(wetPointOnSegments(costlyWorld, costly)).toBeNil()
				expect(RoadNetwork.isConnected(costly)).toBe(true)
				expect(geometricallyConnected(costly)).toBe(true)
			end
		)

		t.test(
			"비용이 비싸도 다른 길이 없으면 항행 물길 위 다리를 놓는다(비용은 금지가 아니라 회피다)",
			function()
				local wide = { { X = 0.5, Z = 0, Width = 300 }, { X = 0.5, Z = 1, Width = 300 } } -- 전 구간 항행 가능
				local w = world({ River = wide, MaxBridge = 400, NavBridgeCost = 40 })
				local roads = build(w, { node("Hub:West", -575, 25), node("Town:East", 625, 25) })
				expect(#roads.Bridges).toBe(1)
				expect(widestUnder(w, roads.Bridges[1])).toBeGreaterThanOrEqual(w.Cfg.NavMinWidth)
				expect(roads.Bridges[1].Length).toBeLessThanOrEqual(w.Cfg.MaxBridgeLength)
			end
		)

		t.test("비용은 결정적이다: 같은 입력이면 같은 도로망", function()
			local a = build(world({ River = FUNNEL, MaxBridge = 400, NavBridgeCost = 40 }), { west, east })
			local b = build(world({ River = FUNNEL, MaxBridge = 400, NavBridgeCost = 40 }), { east, west })
			expect(a).toEqual(b)
		end)
	end)

	t.describe("끝까지 못 잇는 경우와 설정 오류", function()
		t.test(
			"도로로 이을 수 없는 노드가 있으면 error 이고 고립 노드 Id 가 메시지에 있다",
			function()
				-- 폭 300 강이 맵을 가로지르고 Wide = 300 이라 동쪽 노드는 고립된다
				local wide = { { X = 0.5, Z = 0, Width = 300 }, { X = 0.5, Z = 1, Width = 300 } }
				local w = world({ River = wide, MaxBridge = 1000, Wide = 300 })
				local ok, message = pcall(build, w, {
					node("Hub:A", -575, 25),
					node("Hub:B", -575, 425),
					node("Town:Island", 625, 25),
				})
				expect(ok).toBe(false)
				expect(string.find(message, "Town:Island", 1, true) ~= nil).toBe(true)
				expect(string.find(message, "Hub:A", 1, true) == nil).toBe(true)
			end
		)

		t.test("입력 오류: Id 중복, Id 없음, 좌표가 숫자가 아님, Kit 없음, 셀 크기 0", function()
			local w = world()
			expect(function()
				build(w, { node("Hub:A", 25, 25), node("Hub:A", 75, 25) })
			end).toThrow()
			expect(function()
				build(w, { { Kind = "Hub", x = 25, z = 25 } })
			end).toThrow()
			expect(function()
				build(w, { { Id = "Hub:N", Kind = "Hub", x = 0 / 0, z = 25 } })
			end).toThrow()
			expect(function()
				RoadNetwork.build({ Cfg = w.Cfg, Coast = w.Coast, Rivers = w.Rivers }, {})
			end).toThrow()
			local broken = world()
			broken.Cfg.Roads.CellSize = 0
			expect(function()
				build(broken, {})
			end).toThrow()
		end)

		t.test(
			"isConnected: 간선이 이어지지 않은 노드가 있거나 간선이 모르는 노드를 가리키면 거짓",
			function()
				local nodes = { { Id = "Hub:A" }, { Id = "Hub:B" }, { Id = "Hub:C" } }
				local function edge(a, b)
					return { Id = "RE" .. a .. b, A = a, B = b, SegmentIds = {}, BridgeIds = {}, Length = 1 }
				end
				expect(RoadNetwork.isConnected({
					Nodes = nodes,
					Edges = { edge("Hub:A", "Hub:B"), edge("Hub:B", "Hub:C") },
					Segments = {},
					Bridges = {},
				})).toBe(true)
				expect(RoadNetwork.isConnected({
					Nodes = nodes,
					Edges = { edge("Hub:A", "Hub:B") },
					Segments = {},
					Bridges = {},
				})).toBe(false)
				expect(RoadNetwork.isConnected({
					Nodes = nodes,
					Edges = { edge("Hub:A", "Hub:B"), edge("Hub:B", "Hub:Z") },
					Segments = {},
					Bridges = {},
				})).toBe(false)
				expect(RoadNetwork.isConnected({ Nodes = {}, Edges = {}, Segments = {}, Bridges = {} })).toBe(true)
			end
		)
	end)

	-- ===== 장애물(기지 영역·구조물): 도로가 비켜 간다 =====
	t.describe("장애물(기지 영역·구조물) 회피", function()
		local function rect(id, x0, z0, x1, z1)
			return { Id = id, x0 = x0, z0 = z0, x1 = x1, z1 = z1 }
		end

		-- 선분·다리 중심선 표본이 (도로 폭/2 - 0.5)만큼 키운 사각형 안에 들어오는 첫 항목(없으면 nil)
		local function touching(roads, o)
			local found = nil
			local function visit(id, a, b, width)
				samplesOf(a, b, 1, function(x, z)
					local m = width / 2 - 0.5
					if found == nil and x >= o.x0 - m and x <= o.x1 + m and z >= o.z0 - m and z <= o.z1 + m then
						found = id
					end
				end)
			end
			for _, s in roads.Segments do
				visit(s.Id, s.A, s.B, s.Width)
			end
			for _, b in roads.Bridges do
				visit(b.Id, b.A, b.B, b.Width)
			end
			return found
		end

		local NODES = { node("Hub:A", -575, 25), node("Town:B", 625, 25) }
		local WALL = rect("Wall", -100, -300, 100, 300)

		t.test(
			"장애물이 없으면 두 노드 사이 직선 도로가 사각형 위를 지난다(비교용)",
			function()
				local w = world()
				local roads = build(w, NODES)
				expect(touching(roads, WALL)).toBe("RA00001")
			end
		)

		t.test(
			"장애물이 길을 막으면 돌아간다: 도로가 사각형에 닿지 않고 여전히 연결된다",
			function()
				local w = world()
				local roads = build(w, NODES, { WALL })
				expect(touching(roads, WALL)).toBe(nil)
				expect(RoadNetwork.isConnected(roads)).toBe(true)
				expect(geometricallyConnected(roads)).toBe(true)
				expect(roads.Edges[1].Length).toBeGreaterThan(1200 + 400)
			end
		)

		t.test(
			"노드 연결 선분도 장애물을 지나지 않는다(연결점을 장애물 밖 셀로 고른다)",
			function()
				local w = world()
				-- 노드 (0, 110)는 장애물(z >= 130, 도로 폭/2 만큼 키우면 z >= 120) 바로 위에 있고, 가장 가까운 셀 중심 (±25, 125)(거리 29)는 키운 장애물 안이다 → 건너뛴다
				local block = rect("Block", -60, 130, 60, 300)
				local roads = build(w, { node("Hub:A", 0, 110), node("Town:B", 0, -475) }, { block })
				expect(touching(roads, block)).toBe(nil)
				expect(RoadNetwork.isConnected(roads)).toBe(true)
				expect(geometricallyConnected(roads)).toBe(true)
			end
		)

		t.test("노드가 장애물 안에 갇혀 연결점이 없으면 error", function()
			local w = world()
			local big = rect("Big", -400, -400, 400, 400)
			local ok, message = pcall(build, w, { node("Hub:A", 25, 25), node("Town:B", 775, 775) }, { big })
			expect(ok).toBe(false)
			expect(string.find(message, "Hub:A", 1, true) ~= nil).toBe(true)
		end)

		t.test("장애물이 비어 있거나 nil 이면 장애물 없이 만든 것과 같다", function()
			local w = world()
			local plain = build(w, NODES)
			expect(build(w, NODES, {})).toEqual(plain)
			expect(build(w, NODES, nil)).toEqual(plain)
		end)

		t.test("장애물 입력이 올바르지 않으면 error(Id·좌표 순서)", function()
			local w = world()
			expect(pcall(build, w, NODES, { { Id = "X", x0 = 5, z0 = 0, x1 = 0, z1 = 1 } })).toBe(false)
			expect(pcall(build, w, NODES, { { x0 = 0, z0 = 0, x1 = 1, z1 = 1 } })).toBe(false)
		end)

		t.test("결정적이다: 같은 입력(노드·장애물)이면 같은 도로망", function()
			local w = world()
			local a = build(w, NODES, { WALL })
			local b = build(w, NODES, { WALL })
			expect(a).toEqual(b)
		end)
	end)

	t.describe("ctx.Step", function()
		t.test("무거운 반복 안에서 ctx.Step 을 부른다(시간 분할용, 없어도 동작)", function()
			local w = world()
			local calls = 0
			w.Ctx.Step = function()
				calls += 1
			end
			build(w, { node("Hub:A", -975, -975), node("Town:B", 875, 875) })
			expect(calls).toBeGreaterThan(0)
			w.Ctx.Step = nil
			expect(#build(w, { node("Hub:A", -975, -975), node("Town:B", 875, 875) }).Edges).toBe(1)
		end)
	end)
end
