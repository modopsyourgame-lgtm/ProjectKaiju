--!nonstrict
-- 3a단계 roads: 실제 지형(Config.Map 의 해안·강, 기본 래스터 20 studs)에서 RoadNetwork 시나리오. 계약: docs/stages/stage-3a.md §3.7, §9.
-- 사양: "도로가 도시·마을·기지를 잇는다." + 큰 강(하류 넓음·지류 좁음)·동쪽 바다 → 다리 위치와 길이, 바다 위 도로 없음, 결정성.
-- 노드는 사양 좌표를 바탕으로 고정한 목록이다(실제 허브·마을 위치는 layout 패키지가 정한다. 여기서는 도로망만 시험한다).
return function(t)
	local RoadNetwork = t.load("shared/Logic/RoadNetwork")
	local Coast = t.load("shared/Logic/Coast")
	local River = t.load("shared/Logic/River")
	local NavMask = t.load("shared/Logic/NavMask")
	local Map = t.load("shared/Config/Map")
	local TestConfig = require("../../support/MapTestConfig")
	local expect = t.expect

	local Kit = { Coast = Coast, River = River, NavMask = NavMask }
	local SIZE = Map.Size

	-- 노드 목록(정규화 좌표): 도시 허브 4(구역 중심), 기지 정문 5(기지 가까이), 마을 13
	local NODE_DEFS = {
		{ "Hub:City1North", 0.5, 0.3 },
		{ "Hub:City1South", 0.57, 0.565 },
		{ "Hub:City1West", 0.225, 0.465 },
		{ "Hub:City2", 0.18, 0.85 },
		{ "Gate:BaseNorth", 0.55, 0.12 },
		{ "Gate:BaseNorthwest", 0.13, 0.45 },
		{ "Gate:BaseSouthwest", 0.42, 0.76 },
		{ "Gate:BaseAir", 0.6, 0.87 },
		{ "Gate:BaseNaval", 0.74, 0.68 },
		{ "Town:T01", 0.1, 0.15 },
		{ "Town:T02", 0.3, 0.1 },
		{ "Town:T03", 0.7, 0.12 },
		{ "Town:T04", 0.05, 0.3 },
		{ "Town:T05", 0.15, 0.62 },
		{ "Town:T06", 0.5, 0.7 },
		{ "Town:T07", 0.6, 0.78 },
		{ "Town:T08", 0.3, 0.9 },
		{ "Town:T09", 0.45, 0.95 },
		{ "Town:T10", 0.9, 0.97 },
		{ "Town:T11", 0.2, 0.2 },
		{ "Town:T12", 0.1, 0.55 },
		{ "Town:T13", 0.7, 0.58 },
	}

	local function makeNodes()
		local nodes = {}
		for _, def in NODE_DEFS do
			table.insert(nodes, {
				Id = def[1],
				Kind = string.match(def[1], "^(%a+):"),
				x = (def[2] - 0.5) * SIZE,
				z = (def[3] - 0.5) * SIZE,
			})
		end
		table.sort(nodes, function(a, b)
			return a.Id < b.Id
		end)
		return nodes
	end

	-- 지형 + 도로를 만든다(configuration 마다 한 번)
	local function setup(cfg)
		local coast, rivers = Coast.build(cfg), River.build(cfg)
		local water = NavMask.build(cfg, coast, rivers)
		local ctx = { Cfg = cfg, Kit = Kit, Coast = coast, Rivers = rivers, Water = water, Step = function() end }
		local nodes = makeNodes()
		local startedAt = os.clock()
		local roads = RoadNetwork.build(ctx, nodes)
		return {
			Cfg = cfg,
			Coast = coast,
			Rivers = rivers,
			Water = water,
			Ctx = ctx,
			Nodes = nodes,
			Roads = roads,
			Seconds = os.clock() - startedAt,
		}
	end

	local function samplesOf(a, b, step, fn)
		local dx, dz = b.x - a.x, b.z - a.z
		local m = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz) / step))
		for k = 0, m do
			fn(a.x + dx * k / m, a.z + dz * k / m)
		end
	end

	local function isWet(w, x, z)
		return Coast.isSea(w.Coast, x, z) or River.isRiver(w.Rivers, x, z) or NavMask.classAt(w.Water, x, z) ~= 0
	end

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

	-- 같은 검사를 기본 설정(래스터 20·도로 격자 100)과 빠른 설정에 모두 적용한다
	local variants = {
		{ Name = "기본 설정", World = setup(Map) },
		{ Name = "빠른 설정", World = setup(TestConfig.fast()) },
	}

	for _, variant in variants do
		local w = variant.World
		local roads = w.Roads
		local cfg = w.Cfg

		t.describe("실제 지형 · " .. variant.Name, function()
			t.test(
				"도로가 도시 허브·마을 입구·기지 정문 노드를 모두 잇는다(연결 그래프이고 기하학적으로도 이어진다)",
				function()
					expect(#roads.Nodes).toBe(#NODE_DEFS)
					expect(RoadNetwork.isConnected(roads)).toBe(true)
					expect(geometricallyConnected(roads)).toBe(true)
					expect(#roads.Edges).toBeGreaterThanOrEqual(#NODE_DEFS - 1)
					-- 순환 도로는 ExtraLinks 이하
					expect(#roads.Edges).toBeLessThanOrEqual(#NODE_DEFS - 1 + cfg.Roads.ExtraLinks)
					for _, n in roads.Nodes do
						local endpoint = false
						for _, s in roads.Segments do
							if (s.A.x == n.x and s.A.z == n.z) or (s.B.x == n.x and s.B.z == n.z) then
								endpoint = true
								break
							end
						end
						expect(endpoint).toBe(true)
					end
				end
			)

			t.test(
				"바다 위 도로 없음: 선분 위 어떤 표본도 바다·강·물 격자 셀이 아니다",
				function()
					local bad = 0
					for _, s in roads.Segments do
						samplesOf(s.A, s.B, 3, function(x, z)
							if isWet(w, x, z) then
								bad += 1
							end
						end)
						expect(math.abs(s.A.x)).toBeLessThanOrEqual(SIZE / 2)
						expect(math.abs(s.B.z)).toBeLessThanOrEqual(SIZE / 2)
					end
					expect(bad).toBe(0)
					for _, b in roads.Bridges do
						expect(Coast.isSea(w.Coast, b.A.x, b.A.z)).toBe(false)
						expect(Coast.isSea(w.Coast, b.B.x, b.B.z)).toBe(false)
						samplesOf(b.A, b.B, 3, function(x, z)
							expect(Coast.isSea(w.Coast, x, z)).toBe(false)
						end)
					end
				end
			)

			t.test(
				"다리는 강 위에서만: 양 끝은 육지, 가운데는 강 위, 길이 ≤ MaxBridgeLength, 폭이 넓은 하류는 건너지 않는다",
				function()
					expect(#roads.Bridges).toBeGreaterThan(0) -- 북쪽·남쪽을 잇는 도로는 강을 건넌다
					expect(#roads.Bridges).toBeLessThanOrEqual(cfg.Budget.MaxBridges)
					for _, b in roads.Bridges do
						expect(isWet(w, b.A.x, b.A.z)).toBe(false)
						expect(isWet(w, b.B.x, b.B.z)).toBe(false)
						expect(b.Length).toBeLessThanOrEqual(cfg.MaxBridgeLength)
						expect(b.Width).toBe(cfg.Roads.BridgeWidth)
						expect(b.A.x == b.B.x or b.A.z == b.B.z).toBe(true)
						expect(math.abs(b.Length - (math.abs(b.B.x - b.A.x) + math.abs(b.B.z - b.A.z)))).toBeLessThan(
							0.02
						)
						local middle = { x = (b.A.x + b.B.x) / 2, z = (b.A.z + b.B.z) / 2 }
						expect(River.isRiver(w.Rivers, middle.x, middle.z)).toBe(true)
						local widest = 0
						samplesOf(b.A, b.B, 4, function(x, z)
							local hit = River.query(w.Rivers, x, z)
							if hit ~= nil and hit.Inside and hit.Width > widest then
								widest = hit.Width
							end
						end)
						expect(widest).toBeLessThan(cfg.Roads.WideRiverWidth)
						expect(b.RiverId == "Main" or b.RiverId == "Tributary").toBe(true)
					end
				end
			)

			t.test(
				"개수 상한: 선분 수 ≤ Budget.MaxRoadSegments, 선분·다리 Id 는 겹치지 않고 오름차순",
				function()
					expect(#roads.Segments).toBeLessThanOrEqual(cfg.Budget.MaxRoadSegments)
					local seen = {}
					local last = ""
					for _, s in roads.Segments do
						expect(seen[s.Id]).toBeNil()
						seen[s.Id] = true
						expect(s.Id > last).toBe(true)
						last = s.Id
					end
					last = ""
					for _, b in roads.Bridges do
						expect(seen[b.Id]).toBeNil()
						seen[b.Id] = true
						expect(b.Id > last).toBe(true)
						last = b.Id
					end
				end
			)
		end)
	end

	t.describe("실제 지형 · 결정성과 시간", function()
		t.test("같은 입력이면 같은 도로망이다(빠른 설정으로 두 번 만들어 비교)", function()
			local fast = TestConfig.fast()
			local a = setup(fast)
			local b = setup(fast)
			expect(a.Roads).toEqual(b.Roads)
			expect(a.Roads).toEqual(variants[2].World.Roads)
		end)

		t.test("입력 노드 순서가 달라도(Id 정렬을 따르지 않아도) 같은 도로망이다", function()
			local w = variants[2].World
			local shuffled = {}
			for i = #w.Nodes, 1, -1 do
				table.insert(shuffled, w.Nodes[i])
			end
			expect(RoadNetwork.build(w.Ctx, shuffled)).toEqual(w.Roads)
		end)

		t.test("기본 설정의 도로망 생성이 4초 이내(계약의 roads 시간 목표)", function()
			expect(variants[1].World.Seconds).toBeLessThan(4)
		end)

		t.test("ctx.Step 으로 시간 분할이 가능하다(무거운 반복 안에서 호출)", function()
			local w = variants[2].World
			local calls = 0
			local ctx = { Cfg = w.Cfg, Kit = Kit, Coast = w.Coast, Rivers = w.Rivers, Water = w.Water }
			ctx.Step = function()
				calls += 1
			end
			RoadNetwork.build(ctx, w.Nodes)
			expect(calls).toBeGreaterThan(0)
		end)
	end)
end
