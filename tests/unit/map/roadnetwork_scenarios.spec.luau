--!nonstrict
-- 3a단계 roads: 실제 지형(Config.Map 의 해안·강, 기본 래스터 20 studs)에서 RoadNetwork 시나리오. 계약: docs/stages/stage-3a.md §3.7, §9.
-- 사양: "도로가 도시·마을·기지를 잇는다." + 물길(Main 큰 강·Lake 호수 본체와 LakeNorth·LakeSouth·LakeWest 만(D-380)·Canal 수로·StreamWest/StreamNorth 지류)·동쪽·남쪽 바다·내해 → 다리 위치와 길이, 바다 위 도로 없음, 결정성.
-- D-377 새 규칙: 다리는 항행 가능한 물길(폭 ≥ NavMinWidth) 위를 지나면 Roads.NavBridgeCost 만큼 비싸서 되도록 피하고, MaxBridgeLength(420) 보다 긴 다리·폭 WideRiverWidth 이상인 물길(호수·큰 강 하류)을 건너는 다리는 없다.
-- 노드는 새 맵의 육지 위 고정 목록이다(실제 허브·마을 위치는 layout 패키지가 정한다. 여기서는 도로망만 시험한다). 도시 허브 6(구역마다), 기지 정문 5, 마을 13.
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

	-- 노드 목록(정규화 좌표). 새 맵(D-377)의 육지 위에서 정한다:
	--   허브 = Config.Map.Cities.Zones 여섯 구역의 중심 근처(구역마다 하나. 항구 도시 둑 둘은 큰 강 하구 양안, 내해 도시는 만 머리 북쪽·동쪽·서쪽 둑, 호수 도시는 호수 동쪽)
	--   정문 = Config.Map.Bases 다섯 기지의 정문 쪽(GateSide, 기지 사각형 바깥)
	--   마을 13곳 = 서쪽 산지·북쪽 구릉·큰 강 남북·수로 양쪽·내해 서쪽·동쪽 둑·남해안 등 아무 육지 점. 섬 마을(Island)은 도로 노드가 없다(섬은 다리로 잇지 않는다)
	local NODE_DEFS = {
		{ "Hub:HarborNorth", 0.7, 0.22 },
		{ "Hub:HarborSouth", 0.7, 0.37 },
		{ "Hub:InnerEast", 0.63, 0.585 },
		{ "Hub:InnerNorth", 0.52, 0.46 },
		{ "Hub:InnerWest", 0.42, 0.63 },
		{ "Hub:LakeCity", 0.34, 0.23 },
		{ "Gate:BaseNorth", 0.5, 0.09 },
		{ "Gate:BaseNorthwest", 0.123, 0.5 },
		{ "Gate:BaseAir", 0.2, 0.757 },
		{ "Gate:BaseSouthwest", 0.36, 0.76 },
		{ "Gate:BaseNaval", 0.76, 0.6 },
		{ "Town:T01", 0.1, 0.12 },
		{ "Town:T02", 0.3, 0.08 },
		{ "Town:T03", 0.7, 0.08 },
		{ "Town:T04", 0.05, 0.28 },
		{ "Town:T05", 0.16, 0.62 },
		{ "Town:T06", 0.5, 0.38 },
		{ "Town:T07", 0.34, 0.42 },
		{ "Town:T08", 0.28, 0.65 },
		{ "Town:T09", 0.3, 0.84 },
		{ "Town:T10", 0.7, 0.78 },
		{ "Town:T11", 0.72, 0.5 },
		{ "Town:T12", 0.05, 0.55 },
		{ "Town:T13", 0.1, 0.82 },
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
		-- 5번째 인자 = Coast 모듈: 새 래스터 규칙(동·남쪽 바다·내해, 섬 제외)
		local water = NavMask.build(cfg, coast, rivers, nil, Coast)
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

	-- 다리 선분 위 표본(4 studs 간격)에서 만나는 가장 넓은 물길의 폭과 그 물길 Id
	local function widestUnder(w, bridge)
		local widest, riverId = 0, nil
		samplesOf(bridge.A, bridge.B, 4, function(x, z)
			local hit = River.query(w.Rivers, x, z)
			if hit ~= nil and hit.Inside and hit.Width > widest then
				widest, riverId = hit.Width, hit.RiverId
			end
		end)
		return widest, riverId
	end

	-- 항행 가능한 물길(폭 >= NavMinWidth)을 건너는 다리 수와 그 다리 길이 합
	local function navigableBridges(w)
		local count, length = 0, 0
		for _, b in w.Roads.Bridges do
			if widestUnder(w, b) >= w.Cfg.NavMinWidth then
				count += 1
				length += b.Length
			end
		end
		return count, length
	end

	-- 큰 강(Main)의 폭이 WideRiverWidth 에 처음 이르는 월드 x(제어점 사이 선형 보간). 이 동쪽(하구 쪽)은 다리를 놓을 수 없다.
	local function mainWideX(cfg)
		local points = cfg.Rivers.Main.Points
		for i = 1, #points - 1 do
			local a, b = points[i], points[i + 1]
			if a.Width < cfg.Roads.WideRiverWidth and b.Width >= cfg.Roads.WideRiverWidth then
				local u = (cfg.Roads.WideRiverWidth - a.Width) / (b.Width - a.Width)
				return ((a.X + (b.X - a.X) * u) - 0.5) * cfg.Size
			end
		end
		error("Main 의 폭이 WideRiverWidth 에 이르는 구간이 없다")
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
							if isWet(w, x, z) or Coast.islandAt(w.Coast, x, z) ~= nil then
								bad += 1 -- 물 위이거나 섬 위(섬은 다리로 잇지 않는다: 노드가 모두 본토에 있으니 도로도 본토에만 있다)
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
							expect(Coast.islandAt(w.Coast, x, z)).toBeNil()
						end)
					end
				end
			)

			t.test(
				"다리는 물길 위에서만: 양 끝은 육지, 가운데는 물길 위(또는 가장자리 래스터 한 칸 안), 길이 <= MaxBridgeLength, 폭이 넓은 호수·하류는 건너지 않는다",
				function()
					expect(#roads.Bridges).toBeGreaterThan(0) -- 큰 강·수로 양쪽을 잇는 도로는 물길을 건넌다
					expect(#roads.Bridges).toBeLessThanOrEqual(cfg.Budget.MaxBridges)
					local known = {}
					for _, id in cfg.Rivers.Order do
						known[id] = true
					end
					for _, b in roads.Bridges do
						expect(isWet(w, b.A.x, b.A.z)).toBe(false)
						expect(isWet(w, b.B.x, b.B.z)).toBe(false)
						expect(b.Length).toBeLessThanOrEqual(cfg.MaxBridgeLength) -- 420
						expect(b.Width).toBe(cfg.Roads.BridgeWidth)
						expect(b.A.x == b.B.x or b.A.z == b.B.z).toBe(true)
						expect(math.abs(b.Length - (math.abs(b.B.x - b.A.x) + math.abs(b.B.z - b.A.z)))).toBeLessThan(
							0.02
						)
						local middle = { x = (b.A.x + b.B.x) / 2, z = (b.A.z + b.B.z) / 2 }
						-- 다리 가운데는 물길 위(또는 그 가장자리 래스터 한 칸 안). 도로망은 래스터 셀 중심 표본으로 물을 읽어 굵은 래스터(빠른 설정: 셀 100)에서는
						-- 좁은 개울(폭 40)을 건너는 다리가 물 셀 전체를 덮고, 개울 한 점 위로 놓인 다리의 가운데가 개울에서 셀 크기 안쪽으로 비껴날 수 있다.
						local midHit = River.query(w.Rivers, middle.x, middle.z)
						expect(midHit.Distance).toBeLessThanOrEqual(midHit.Width / 2 + cfg.Raster.CellSize)
						-- 다리 선분은 실제로 물길 안(해석식 Inside)을 지난다
						local widest, widestId = widestUnder(w, b)
						expect(widest).toBeGreaterThan(0)
						expect(widest).toBeLessThan(cfg.Roads.WideRiverWidth)
						-- 다리가 건너는 물길 Id 는 실제 물길 이름이고 호수(본체·만, Kind "Lake")는 아니다
						expect(known[b.RiverId]).toBe(true)
						expect(cfg.Rivers[b.RiverId].Kind ~= "Lake").toBe(true)
						expect(b.RiverId).toBe(widestId)
					end
				end
			)

			t.test(
				"큰 강 하구(폭 >= WideRiverWidth)는 건너지 않는다: Main 다리는 전부 그보다 상류이고, 그래도 하구 양안 허브는 도로로 이어진다",
				function()
					local wideX = mainWideX(cfg)
					local mainBridges = 0
					for _, b in roads.Bridges do
						if b.RiverId == "Main" then
							mainBridges += 1
							expect(math.max(b.A.x, b.B.x)).toBeLessThan(wideX)
						end
					end
					expect(mainBridges).toBeGreaterThan(0)
					-- 항구 도시 북쪽·남쪽 둑 허브는 하구(폭 500 쯤)를 사이에 둔 노드이고, 둘 다 연결 그래프 안에 있다
					local north, south
					for _, n in roads.Nodes do
						if n.Id == "Hub:HarborNorth" then
							north = n
						elseif n.Id == "Hub:HarborSouth" then
							south = n
						end
					end
					expect(north).never.toBeNil()
					expect(south).never.toBeNil()
					expect(north.x).toBeGreaterThan(wideX)
					expect(south.x).toBeGreaterThan(wideX)
					local between = River.query(w.Rivers, (north.x + south.x) / 2, (north.z + south.z) / 2)
					expect(between).never.toBeNil()
					expect(between.Inside).toBe(true)
					expect(between.Width).toBeGreaterThanOrEqual(cfg.Roads.WideRiverWidth)
					expect(RoadNetwork.isConnected(roads)).toBe(true)
				end
			)

			t.test(
				"항행 물길 위 다리는 비싸서 되도록 적다: 항행 다리 >= 1(큰 강·수로가 땅을 가른다)이고, NavBridgeCost 를 0 으로 하면 더 많고 더 길다",
				function()
					local count, length = navigableBridges(w)
					expect(count).toBeGreaterThanOrEqual(1)
					local free = TestConfig.withSeed(cfg, cfg.Seed) -- 깊은 복사본
					free.Roads.NavBridgeCost = 0
					local freeCount, freeLength = navigableBridges(setup(free))
					expect(count).toBeLessThan(freeCount)
					expect(length).toBeLessThan(freeLength)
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
