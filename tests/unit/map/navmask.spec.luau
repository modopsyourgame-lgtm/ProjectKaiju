--!nonstrict
-- 3a단계 geo: NavMask(항행 마스크·물 격자·구간 목록). 계약: docs/stages/stage-3a.md §3.3, 결정 D-057. 기본 래스터(20 studs)로 시험한다.
-- 사양: "강 폭 분포와 항행 기준 폭은 Config이며, 항행 가능 구간을 데이터 마스크로 미리 계산한다."
--       D-377: 항행 가능한 물길은 큰 강(Main)·수로(Canal)·호수(Lake) 전 구간이고, 개울(StreamWest·StreamNorth, 폭 40~50)은 항행 불가.
--       D-380: 호수는 불규칙한 호안선 — 본체 Lake(4점)와 만 LakeNorth·LakeSouth·LakeWest(각 2점)가 모두 Kind = "Lake"·폭 ≥ 기준이라 전부 항행 가능(물길 8개, 항행 가능 구간 6개).
--       내해 만 머리는 반원으로 둥글다(Coast.Bay).
--       바다(동쪽 x ≥ 0.80 + 남쪽 z ≥ 0.88 + 내해, 섬 제외)는 항상 항행 가능, 육지는 불가.
--       새 맵을 시험하는 곳은 NavMask.build 5번째 인자로 Coast 모듈을 넘긴다(MapPlan 의 kit.Coast 와 같다). 안 넘기면 동쪽 해안선만 쓰는 옛 규칙이다.
return function(t)
	local NavMask = t.load("shared/Logic/NavMask")
	local Coast = t.load("shared/Logic/Coast")
	local River = t.load("shared/Logic/River")
	local MapSpace = t.load("shared/Logic/MapSpace")
	local MapKinds = t.load("shared/Data/MapKinds")
	local Map = t.load("shared/Config/Map")
	local TestConfig = require("../../support/MapTestConfig")
	local Inv = require("../../support/MapInvariants")
	local expect = t.expect

	local SIZE = Map.Size
	local LAND, SEA, NAVIGABLE, NARROW = 0, 1, 2, 3

	local coast = Coast.build(Map)
	local rivers = River.build(Map)
	-- 큰 강(Order 첫째)과 호수 전체(Kind 가 "Lake" 인 본체 + 만 셋). 물길 위치(Order 번호)에 기대지 않는다
	local mainRiver, lakeBody
	local lakes = {}
	for _, river in rivers do
		if river.Id == "Main" then
			mainRiver = river
		elseif river.Id == "Lake" then
			lakeBody = river
		end
		if river.Kind == "Lake" then
			table.insert(lakes, river)
		end
	end
	local stepCalls = 0
	local startedAt = os.clock()
	local grid = NavMask.build(Map, coast, rivers, function()
		stepCalls += 1
	end, Coast)
	local buildSeconds = os.clock() - startedAt
	local plan = { Terrain = { Water = grid } }

	local function world(nx, nz)
		return (nx - 0.5) * SIZE, (nz - 0.5) * SIZE
	end

	local function classOf(nx, nz)
		local x, z = world(nx, nz)
		return NavMask.classAt(grid, x, z)
	end

	-- 직선 시험 강(가로, 폭 width 고정) + 바다 해안 x=0.9: 항행 기준 폭 비교(>=)를 정확히 시험한다
	local function miniCase(width, navMin)
		local cfg = {
			Size = 400,
			NavMinWidth = navMin,
			Raster = { CellSize = 10, BedStep = 0.5 },
			Coast = { Points = { { X = 0.9, Z = 0 }, { X = 0.9, Z = 1 } }, SeaDepth = 20, ShoreRampWidth = 40 },
			Rivers = {
				Order = { "A" },
				DepthPerWidth = 0.1,
				MinDepth = 2,
				MaxDepth = 10,
				A = {
					Kind = "Main",
					Points = { { X = 0.1, Z = 0.5, Width = width }, { X = 0.7, Z = 0.5, Width = width } },
				},
			},
		}
		local miniCoast, miniRivers = Coast.build(cfg), River.build(cfg)
		return cfg, miniCoast, miniRivers, NavMask.build(cfg, miniCoast, miniRivers)
	end

	t.describe("격자 형식(Terrain.Water)", function()
		t.test(
			"셀 20 studs 의 500×500, Class·Bed 문자열은 셀당 1바이트이고 BedStep 이 들어 있다",
			function()
				expect(grid.CellSize).toBe(Map.Raster.CellSize)
				expect(grid.Cols).toBe(500)
				expect(grid.Rows).toBe(500)
				expect(grid.OriginX).toBe(-SIZE / 2)
				expect(grid.OriginZ).toBe(-SIZE / 2)
				expect(#grid.Class).toBe(500 * 500)
				expect(#grid.Bed).toBe(500 * 500)
				expect(grid.BedStep).toBe(Map.Raster.BedStep)
			end
		)

		t.test("Class 바이트 값은 Data/MapKinds.WaterClass 와 같다", function()
			expect(MapKinds.WaterClass.Land).toBe(LAND)
			expect(MapKinds.WaterClass.Sea).toBe(SEA)
			expect(MapKinds.WaterClass.RiverNavigable).toBe(NAVIGABLE)
			expect(MapKinds.WaterClass.RiverNarrow).toBe(NARROW)
			for i = 1, #grid.Class, 997 do
				expect(string.byte(grid.Class, i)).toBeLessThanOrEqual(3)
			end
		end)

		t.test("문자열 인덱스는 MapSpace.cellIndex 규칙(row·Cols + col + 1)과 같다", function()
			local spaceGrid = MapSpace.newGrid(SIZE, Map.Raster.CellSize)
			local x, z = world(0.85, 0.445) -- 바다 한가운데
			local index = MapSpace.cellIndex(spaceGrid, x, z)
			expect(string.byte(grid.Class, index)).toBe(SEA)
			expect(NavMask.classAt(grid, x, z)).toBe(SEA)
		end)

		t.test("같은 입력이면 같은 결과이고, 행마다 step 콜백을 한 번씩 부른다", function()
			expect(stepCalls).toBe(grid.Rows)
			local again = NavMask.build(Map, coast, rivers, nil, Coast)
			expect(again.Class == grid.Class).toBe(true)
			expect(again.Bed == grid.Bed).toBe(true)
		end)

		t.test("기본 설정의 격자 생성이 3초 이내(계약의 geo 시간 목표)", function()
			expect(buildSeconds).toBeLessThan(3)
		end)

		t.test("입력(설정·해안·강)을 고치지 않는다", function()
			local cfg = TestConfig.withSeed(Map, Map.Seed)
			local c, r = Coast.build(cfg), River.build(cfg)
			local c0, r0 = TestConfig.withSeed(c, nil), TestConfig.withSeed(r, nil)
			NavMask.build(cfg, c, r, nil, Coast)
			expect(cfg).toEqual(Map)
			expect(c).toEqual(c0)
			expect(r).toEqual(r0)
		end)
	end)

	t.describe("항행 가능: 바다는 가능, 육지는 불가", function()
		t.test("바다(동쪽 x ≥ 0.80, 남쪽 z ≥ 0.88)는 Sea 이고 항행 가능한 물이다", function()
			-- 동쪽 바다 · 남쪽 바다 · 동남 모서리 · 섬 밖 바다
			for _, nxz in
				{
					{ 0.82, 0.1 },
					{ 0.9, 0.5 },
					{ 0.85, 0.445 },
					{ 0.99, 0.99 },
					{ 0.3, 0.93 },
					{ 0.1, 0.95 },
					{ 0.7, 0.92 },
				}
			do
				local x, z = world(nxz[1], nxz[2])
				expect(NavMask.classAt(grid, x, z)).toBe(SEA)
				expect(NavMask.isWater(grid, x, z)).toBe(true)
				expect(NavMask.isNavigableIn(grid, x, z)).toBe(true)
				expect(NavMask.isNavigable(plan, x, z)).toBe(true)
			end
		end)

		t.test(
			"해안이 불규칙해도(흔들림 ≤ 130 studs) x ≥ 0.80, z ≥ 0.88 은 언제나 바다이고 그 바로 안쪽(x 0.75, z 0.855)은 육지",
			function()
				for step = 0, 49 do
					-- 동쪽: 큰 강 하구(z 0.28~0.34) 아래 z 0.35~0.55 구간
					local z = 0.35 + step * 0.004
					expect(classOf(0.805, z)).toBe(SEA)
					expect(classOf(0.75, z)).toBe(LAND)
					-- 남쪽: 서쪽 땅 x 0.02~0.39(만 입구 0.42 의 서쪽)
					local x = 0.02 + step * 0.0076
					expect(classOf(x, 0.885)).toBe(SEA)
					expect(classOf(x, 0.855)).toBe(LAND)
				end
			end
		)

		t.test("내해(만) 안은 Sea 이고 항행 가능, 만 양옆·머리 위는 육지", function()
			expect(classOf(0.52, 0.75)).toBe(SEA) -- 만 한가운데
			expect(classOf(0.5, 0.7)).toBe(SEA)
			expect(classOf(0.6, 0.8)).toBe(SEA)
			expect(classOf(0.38, 0.75)).toBe(LAND) -- 서쪽 둑
			expect(classOf(0.66, 0.75)).toBe(LAND) -- 동쪽 둑
			expect(classOf(0.52, 0.45)).toBe(LAND) -- 만 머리 위
			local x, z = world(0.52, 0.75)
			expect(NavMask.isNavigableIn(grid, x, z)).toBe(true)
			expect(NavMask.bedDepthAt(grid, x, z)).toBeGreaterThan(0)
		end)

		t.test("섬 안은 Land(바다 한가운데 육지), 섬 둘레는 Sea", function()
			for _, def in Map.Coast.Islands do
				expect(classOf(def.X, def.Z)).toBe(LAND) -- 섬 중심
				local x, z = world(def.X, def.Z)
				expect(NavMask.isNavigableIn(grid, x, z)).toBe(false)
				expect(NavMask.bedDepthAt(grid, x, z)).toBe(0)
				-- 섬 반지름 + 여유(Irregular 25% + 셀)보다 먼 곳은 바다
				local far = def.Radius * (1 + (def.Irregular or 0)) + 60
				expect(NavMask.classAt(grid, x, z - far)).toBe(SEA)
			end
		end)

		t.test(
			"5번째 인자(Coast 모듈)가 없으면 동쪽 해안선만 쓴다: 남쪽 바다·내해·섬이 없다",
			function()
				local old = NavMask.build(Map, coast, rivers)
				local x, z = world(0.3, 0.93) -- 남쪽 바다
				expect(NavMask.classAt(grid, x, z)).toBe(SEA)
				expect(NavMask.classAt(old, x, z)).toBe(LAND)
				x, z = world(0.52, 0.75) -- 내해
				expect(NavMask.classAt(old, x, z)).toBe(LAND)
				x, z = world(0.92, 0.62) -- 섬 중심: 동쪽 바다 안이므로 옛 규칙에서는 바다
				expect(NavMask.classAt(old, x, z)).toBe(SEA)
				-- 동쪽 바다는 두 규칙이 같다
				x, z = world(0.9, 0.5)
				expect(NavMask.classAt(old, x, z)).toBe(SEA)
			end
		)

		t.test("육지(해안 서쪽·강 밖)는 Land 이고 항행 불가, 물도 아니다", function()
			for _, nxz in { { 0.1, 0.7 }, { 0.5, 0.2 }, { 0.7, 0.8 }, { 0.05, 0.5 }, { 0.3, 0.7 }, { 0.4, 0.45 } } do
				local x, z = world(nxz[1], nxz[2])
				expect(NavMask.classAt(grid, x, z)).toBe(LAND)
				expect(NavMask.isWater(grid, x, z)).toBe(false)
				expect(NavMask.isNavigableIn(grid, x, z)).toBe(false)
				expect(NavMask.isNavigable(plan, x, z)).toBe(false)
				expect(NavMask.bedDepthAt(grid, x, z)).toBe(0)
			end
		end)

		t.test("격자 밖은 육지(항행 불가·깊이 0)", function()
			for _, xz in { { -5000.5, 0 }, { 5000, 0 }, { 0, 5000 }, { 0, -6000 }, { 99999, 99999 } } do
				expect(NavMask.classAt(grid, xz[1], xz[2])).toBe(LAND)
				expect(NavMask.isNavigable(plan, xz[1], xz[2])).toBe(false)
				expect(NavMask.bedDepthAt(grid, xz[1], xz[2])).toBe(0)
			end
		end)
	end)

	t.describe("항행 가능 구간: 큰 강·수로·호수는 항행 가능, 개울은 기본 불가", function()
		t.test("큰 강은 호수에서 하구까지 전 구간 항행 가능한 강(폭 ≥ 기준)이다", function()
			for _, p in Map.Rivers.Main.Points do
				expect(p.Width).toBeGreaterThanOrEqual(Map.NavMinWidth)
				local x, z = world(p.X, p.Z)
				if p.X < 0.78 then -- 하구 바깥(바다 안) 점은 바다라서 제외: 모두 육지 안 강 셀
					expect(NavMask.classAt(grid, x, z)).toBe(NAVIGABLE)
				end
			end
			expect(classOf(0.45, 0.3)).toBe(NAVIGABLE) -- 큰 강이 (0.45, 0.30) 을 지난다
			expect(classOf(0.66, 0.31)).toBe(NAVIGABLE)
			-- 하구(x 0.80, z 0.28~0.34 = 폭 600)는 바다와 끊김 없이 이어진다
			expect(classOf(0.78, 0.31)).toBe(NAVIGABLE)
			expect(classOf(0.82, 0.31)).toBe(SEA)
			for step = 0, 12 do
				local x, z = world(0.7 + step * 0.01, 0.31)
				expect(NavMask.isNavigableIn(grid, x, z)).toBe(true)
			end
		end)

		t.test(
			"호수(본체 + 북·남·서 만, 폭 400~1300)와 수로(폭 260 ≥ 250)는 항행 가능한 강이다",
			function()
				-- 호수 안: 사양 중심 (0.22, 0.25), 호수 물길(본체·만)의 모든 중심선 점, 본체 점들의 평균 둘레 반지름 400 의 8방향
				local cx, cz = world(0.22, 0.25)
				expect(NavMask.classAt(grid, cx, cz)).toBe(NAVIGABLE)
				for _, lake in lakes do
					expect(lake.Kind).toBe("Lake")
					for _, p in lake.Points do
						expect(p.w).toBeGreaterThanOrEqual(Map.NavMinWidth)
						expect(NavMask.classAt(grid, p.x, p.z)).toBe(NAVIGABLE)
					end
				end
				local ox, oz = 0, 0
				for _, p in lakeBody.Points do
					ox += p.x / #lakeBody.Points
					oz += p.z / #lakeBody.Points
				end
				for deg = 0, 315, 45 do
					local dx, dz = math.cos(math.rad(deg)), math.sin(math.rad(deg))
					expect(NavMask.classAt(grid, ox + dx * 400, oz + dz * 400)).toBe(NAVIGABLE)
				end
				-- 수로: 호수 남쪽 끝 → (0.30, 0.55) → 내해 머리 (0.52, 0.50). 머리 쪽 점은 만 가장자리라 셀이 바다일 수 있다
				for _, p in Map.Rivers.Canal.Points do
					local x, z = world(p.X, p.Z)
					expect(p.Width).toBeGreaterThanOrEqual(Map.NavMinWidth)
					expect(NavMask.isNavigableIn(grid, x, z)).toBe(true)
					if Coast.signedDistance(coast, x, z) < -100 then -- 만 가장자리(바다와 100 studs 이내)가 아닌 점은 항행 가능한 강 셀
						expect(NavMask.classAt(grid, x, z)).toBe(NAVIGABLE)
					end
				end
				expect(classOf(0.3, 0.55)).toBe(NAVIGABLE) -- 수로가 (0.30, 0.55) 를 지난다
			end
		)

		t.test("개울 둘은 전 구간 항행 불가(좁은 강)이고, 육지가 아니라 물이다", function()
			-- 호수·큰 강 안에서 끝나는 점(합류점)은 폭이 넓은 쪽이 이기므로 제외한다
			local checked = 0
			for _, id in { "StreamWest", "StreamNorth" } do
				for _, p in Map.Rivers[id].Points do
					local x, z = world(p.X, p.Z)
					local bigWaters = { mainRiver }
					for _, lake in lakes do
						table.insert(bigWaters, lake)
					end
					local merged = River.query(bigWaters, x, z)
					if merged == nil or not merged.Inside then
						checked += 1
						expect(NavMask.classAt(grid, x, z)).toBe(NARROW)
						expect(NavMask.isNavigable(plan, x, z)).toBe(false)
						expect(NavMask.isNavigableIn(grid, x, z)).toBe(false)
						expect(NavMask.isWater(grid, x, z)).toBe(true)
						expect(NavMask.bedDepthAt(grid, x, z)).toBeGreaterThan(0)
					end
				end
			end
			expect(checked).toBe(5) -- StreamWest 앞 3점, StreamNorth 앞 2점
			-- 합류점은 호수·큰 강(폭이 넓은 쪽)이 이겨 항행 가능한 강 셀이다
			expect(classOf(0.16, 0.26)).toBe(NAVIGABLE)
			expect(classOf(0.57, 0.3)).toBe(NAVIGABLE)
		end)

		t.test(
			"항행 가능한 강 셀은 큰 강·수로·호수 중 하나 안에 있고(폭 ≥ 기준), 좁은 강 셀은 개울 안에만 있다",
			function()
				local riverNavigable, narrow = 0, 0
				local byKind = { Main = 0, Canal = 0, Lake = 0, Stream = 0 }
				for row = 0, grid.Rows - 1, 2 do
					for col = 0, grid.Cols - 1, 2 do
						local x, z = MapSpace.cellCenter(grid, col, row)
						local class = NavMask.classAt(grid, x, z)
						if class == NAVIGABLE or class == NARROW then
							local hit = River.query(rivers, x, z)
							expect(hit ~= nil and hit.Inside).toBe(true)
							local kind
							for _, river in rivers do
								if river.Id == hit.RiverId then
									kind = river.Kind
								end
							end
							byKind[kind] += 1
							if class == NAVIGABLE then
								riverNavigable += 1
								expect(kind).never.toBe("Stream")
								expect(hit.Width).toBeGreaterThanOrEqual(Map.NavMinWidth)
							else
								narrow += 1
								expect(kind).toBe("Stream")
								expect(hit.Width).toBeLessThan(Map.NavMinWidth)
							end
						end
					end
				end
				expect(riverNavigable).toBeGreaterThan(1000)
				expect(narrow).toBeGreaterThan(20)
				-- 세 종류의 항행 가능 물길과 개울이 모두 마스크에 나타난다
				expect(byKind.Main).toBeGreaterThan(100)
				expect(byKind.Canal).toBeGreaterThan(100)
				expect(byKind.Lake).toBeGreaterThan(100)
				expect(byKind.Stream).toBeGreaterThan(20)
			end
		)
	end)

	t.describe("새 물 모양(D-380): 호수 본체 회항 구역·둥근 만 머리", function()
		-- 항행 가능한 칸(바다·항행 가능한 강) 표와 "비항행 칸까지 거리"(체임퍼 거리, studs)
		local open = table.create(grid.Cols * grid.Rows, false)
		for i = 1, grid.Cols * grid.Rows do
			local class = string.byte(grid.Class, i)
			open[i] = class == SEA or class == NAVIGABLE
		end
		local clear = Inv.clearance(grid, open)
		local function clearanceAt(x, z)
			local col = math.floor((x - grid.OriginX) / grid.CellSize)
			local row = math.floor((z - grid.OriginZ) / grid.CellSize)
			return clear[row * grid.Cols + col + 1]
		end

		t.test(
			"호수 본체 한가운데에서 가장 가까운 비항행 칸까지가 TurnBasinDiameter / 2 이상이다(회항 원이 들어간다)",
			function()
				local radius = Map.Ships.TurnBasinDiameter / 2
				-- 본체 중심선 위 25 studs 간격 표본 중 가장 넉넉한 곳
				local best, bestX, bestZ = 0, 0, 0
				for i = 1, #lakeBody.Points - 1 do
					local a, b = lakeBody.Points[i], lakeBody.Points[i + 1]
					local length = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
					local steps = math.ceil(length / 25)
					for k = 0, steps do
						local x = a.x + (b.x - a.x) * k / steps
						local z = a.z + (b.z - a.z) * k / steps
						local c = clearanceAt(x, z)
						if c > best then
							best, bestX, bestZ = c, x, z
						end
					end
				end
				expect(best).toBeGreaterThanOrEqual(radius)
				-- 그 지점은 호수 본체 둘레 안쪽이다(본체 폭 1100~1300 의 반폭 이내)
				local hit = River.query({ lakeBody }, bestX, bestZ)
				expect(hit.Inside).toBe(true)
				expect(NavMask.classAt(grid, bestX, bestZ)).toBe(NAVIGABLE)
				-- 사양 호수 중심 (0.22, 0.25) 둘레에도 회항 원이 들어간다
				local cx, cz = world(0.22, 0.25)
				expect(clearanceAt(cx, cz)).toBeGreaterThanOrEqual(radius)
			end
		)

		t.test(
			"내해 만 머리가 둥글다: 머리 (0.52, 0.50) 에서 남쪽으로 200 studs 지점의 만 폭이 이미 200 이상이다(뾰족한 삼각형이 아니다)",
			function()
				-- 만 머리: Config 에서 가장 북쪽(Z 가 가장 작은) 만 점
				local head
				for _, p in Map.Coast.Bay.Points do
					if head == nil or p.Z < head.Z then
						head = p
					end
				end
				expect(head.X).toBe(0.52)
				expect(head.Z).toBe(0.5)
				local hx, hz = world(head.X, head.Z)
				-- 한 가로줄(z)에서 머리 x 를 지나는 연속된 바다 칸의 폭(studs, 칸 수 × 칸 크기)
				local function bayWidthAt(z)
					local row = math.floor((z - grid.OriginZ) / grid.CellSize)
					local col = math.floor((hx - grid.OriginX) / grid.CellSize)
					local function isSea(c)
						return string.byte(grid.Class, row * grid.Cols + c + 1) == SEA
					end
					if not isSea(col) then
						return 0
					end
					local left, right = col, col
					while left > 0 and isSea(left - 1) do
						left -= 1
					end
					while right < grid.Cols - 1 and isSea(right + 1) do
						right += 1
					end
					return (right - left + 1) * grid.CellSize
				end
				-- 머리 위(300 studs 북쪽)는 육지, 아래로 내려갈수록 빨리 넓어진다: 200 에서 200 이상, 100 에서도 100 이상
				expect(classOf(head.X, head.Z - 0.03)).toBe(LAND)
				expect(bayWidthAt(hz + 200)).toBeGreaterThanOrEqual(200)
				expect(bayWidthAt(hz + 100)).toBeGreaterThanOrEqual(100)
				expect(bayWidthAt(hz + 200)).toBeGreaterThanOrEqual(bayWidthAt(hz + 100))
			end
		)
	end)

	t.describe("마스크 = 강 폭 일치 (River·Coast 질의와 셀마다 같다)", function()
		t.test(
			"모든 셀 중심에서 Coast.isSea / River.query 로 다시 분류한 값과 같다(경계 1e-6 이내 제외)",
			function()
				local mismatches, checked = {}, 0
				for row = 0, grid.Rows - 1, 2 do
					for col = 0, grid.Cols - 1, 3 do
						local x, z = MapSpace.cellCenter(grid, col, row)
						local expected
						local edge = false
						if Coast.isSea(coast, x, z) then
							expected = SEA
							edge = math.abs(Coast.signedDistance(coast, x, z)) < 1e-6
						else
							local hit = River.query(rivers, x, z)
							if hit ~= nil and hit.Inside then
								expected = hit.Width >= Map.NavMinWidth and NAVIGABLE or NARROW
								edge = math.abs(hit.Distance - hit.Width / 2) < 1e-6
									or math.abs(hit.Width - Map.NavMinWidth) < 1e-6
							else
								expected = LAND
								edge = hit ~= nil and math.abs(hit.Distance - hit.Width / 2) < 1e-6
							end
						end
						if not edge then
							checked += 1
							local actual = string.byte(grid.Class, row * grid.Cols + col + 1)
							if actual ~= expected and #mismatches < 5 then
								table.insert(
									mismatches,
									string.format("(%d,%d) 기대 %d 실제 %d", col, row, expected, actual)
								)
							end
						end
					end
				end
				expect(checked).toBeGreaterThan(30000)
				expect(mismatches).toEqual({})
			end
		)

		t.test(
			"바닥 깊이: 물이면 1바이트 이상, 육지면 0, 값은 Coast/River 깊이와 BedStep 이내로 같다",
			function()
				local bedStep = Map.Raster.BedStep
				local waterCells = 0
				for row = 0, grid.Rows - 1, 3 do
					for col = 0, grid.Cols - 1, 3 do
						local x, z = MapSpace.cellCenter(grid, col, row)
						local index = row * grid.Cols + col + 1
						local class = string.byte(grid.Class, index)
						local bed = string.byte(grid.Bed, index)
						if class == LAND then
							expect(bed).toBe(0)
						else
							waterCells += 1
							expect(bed).toBeGreaterThanOrEqual(1)
							expect(bed).toBeLessThanOrEqual(255)
							local depth = if class == SEA
								then Coast.depthAt(coast, x, z)
								else River.depthAt(rivers, x, z, bedStep)
							-- 최소 1바이트(BedStep) 로 올라가는 경우를 빼면 반올림 오차 이내
							expect(math.abs(bed * bedStep - math.max(depth, bedStep))).toBeLessThanOrEqual(
								bedStep / 2 + 1e-6
							)
							expect(NavMask.bedDepthAt(grid, x, z)).toBe(bed * bedStep)
						end
					end
				end
				expect(waterCells).toBeGreaterThan(5000)
			end
		)

		t.test(
			"강 단면 폭: 큰 강 x=505(폭 390)·x=-1895(폭 300)·x=2505(폭 570) 세로줄의 강 셀 수 ≈ 폭 × 기울기 보정 / 셀 크기, 하류가 상류보다 넓다",
			function()
				-- 세로줄(x)에서 z 범위 안의 강 셀(항행 가능·불가) 수. 수로·호수 등 다른 물길이 같은 열을 지나므로 큰 강 근처 z 만 센다
				local function riverCellsInColumn(worldX, z0, z1)
					local col = math.floor((worldX - grid.OriginX) / grid.CellSize)
					local count = 0
					for row = 0, grid.Rows - 1 do
						local z = grid.OriginZ + (row + 0.5) * grid.CellSize
						if z >= z0 and z <= z1 then
							local class = string.byte(grid.Class, row * grid.Cols + col + 1)
							if class == NAVIGABLE or class == NARROW then
								count += 1
							end
						end
					end
					return count
				end
				local cell = Map.Raster.CellSize
				-- x=505: 큰 강 (0.55, 폭 390)→(0.60, 폭 430) 구간은 z 가 같은 가로 직선(z 0.31): 세로 단면 = 폭 그대로(보간 폭 ≈ 390)
				local down = riverCellsInColumn(505, -2500, -1300)
				expect(math.abs(down - 390 / cell)).toBeLessThanOrEqual(2)
				-- x=-1895: (0.31, 300)→(0.36, 300) 구간은 z 가 0.015 / 0.05 = 0.3 기울어 세로 단면은 폭 × √(1+0.3²)
				local up = riverCellsInColumn(-1895, -2600, -1500)
				expect(math.abs(up - 300 * math.sqrt(1 + 0.3 * 0.3) / cell)).toBeLessThanOrEqual(2)
				-- x=2505: (0.72, 540)→(0.78, 600) 가로 직선, 폭 ≈ 570 (하구 바로 앞)
				local mouth = riverCellsInColumn(2505, -2500, -1300)
				expect(math.abs(mouth - 570 / cell)).toBeLessThanOrEqual(2)
				-- 하류가 상류보다 넓다(폭 비율 570/300 ≈ 1.9)
				expect(mouth).toBeGreaterThan(up)
				expect(down).toBeGreaterThan(up * 1.1)
			end
		)
	end)

	t.describe("항행 기준 폭 비교(>=): 폭이 기준과 같으면 가능, 모자라면 불가", function()
		t.test("폭 100 인 직선 강: 기준 100 → 항행 가능, 기준 101 → 협소", function()
			local _, _, _, atLimit = miniCase(100, 100)
			local _, _, _, below = miniCase(100, 101)
			-- 강 중심 z=0, x=-100: 셀 중심 (-95, -5) 는 강 안
			expect(NavMask.classAt(atLimit, -100, 0)).toBe(NAVIGABLE)
			expect(NavMask.isNavigableIn(atLimit, -100, 0)).toBe(true)
			expect(NavMask.classAt(below, -100, 0)).toBe(NARROW)
			expect(NavMask.isNavigableIn(below, -100, 0)).toBe(false)
			expect(NavMask.isWater(below, -100, 0)).toBe(true)
		end)

		t.test(
			"강 폭이 그대로 셀 수로 나타난다: 폭 100 → 셀 10 칸(셀 10 studs), 강 밖은 육지",
			function()
				local _, _, _, mini = miniCase(100, 50)
				local count = 0
				for row = 0, mini.Rows - 1 do
					local class = string.byte(mini.Class, row * mini.Cols + 5 + 1) -- 열 5: x ≈ -145 (강 구간 안)
					if class == NAVIGABLE then
						count += 1
					else
						expect(class == LAND).toBe(true)
					end
				end
				expect(count).toBe(10)
			end
		)

		t.test("바다 쪽 경계: 해안 동쪽은 바다, 강이 끝난 뒤 해안 앞은 육지", function()
			local _, _, _, mini = miniCase(100, 50)
			expect(NavMask.classAt(mini, 190, 0)).toBe(SEA) -- 해안 x = 160
			expect(NavMask.classAt(mini, 150, 0)).toBe(LAND) -- 강 끝(x=80)에서 반폭(50)보다 멀고 해안 앞
			expect(NavMask.classAt(mini, 120, 0)).toBe(NAVIGABLE) -- 강 끝은 반폭 반지름으로 둥글게 끝난다(River.query 와 같다)
		end)

		t.test(
			"동쪽 해안만 있는 단순 해안에서는 Coast 모듈을 넘겨도(5번째 인자) 격자가 같다",
			function()
				local cfg, miniCoast, miniRivers, plain = miniCase(100, 50)
				local withApi = NavMask.build(cfg, miniCoast, miniRivers, nil, Coast)
				expect(withApi.Class == plain.Class).toBe(true)
				expect(withApi.Bed == plain.Bed).toBe(true)
			end
		)
	end)

	t.describe("reaches: 항행 가능한 강 구간 목록", function()
		-- 큰 강 중심선(전체 제어점)에서 점 (px, pz) 에 가장 가까운 점의 x 좌표
		local function nearestMainX(px, pz)
			local points = mainRiver.Points
			local bestDist, bestX = math.huge, 0
			for i = 1, #points - 1 do
				local a, b = points[i], points[i + 1]
				local dx, dz = b.x - a.x, b.z - a.z
				local u = math.clamp(((px - a.x) * dx + (pz - a.z) * dz) / (dx * dx + dz * dz), 0, 1)
				local cx, cz = a.x + dx * u, a.z + dz * u
				local dist = (px - cx) * (px - cx) + (pz - cz) * (pz - cz)
				if dist < bestDist then
					bestDist, bestX = dist, cx
				end
			end
			return bestX
		end

		local function reachOf(reaches, riverId)
			for _, reach in reaches do
				if reach.RiverId == riverId then
					return reach
				end
			end
			return nil
		end

		t.test(
			"기본 설정: 큰 강·수로·호수(본체 + 만 셋)가 각각 전 구간 한 구간이고(제어점 그대로), 개울은 없다",
			function()
				local reaches = NavMask.reaches(Map, rivers)
				expect(#reaches).toBe(6)
				-- 순서는 강 Order 에서 개울을 뺀 것(Main, Canal, Lake, LakeNorth, LakeSouth, LakeWest)
				local ids = {}
				for i, reach in reaches do
					ids[i] = reach.RiverId
				end
				expect(ids).toEqual({ "Main", "Canal", "Lake", "LakeNorth", "LakeSouth", "LakeWest" })
				for _, reach in reaches do
					local river
					for _, candidate in rivers do
						if candidate.Id == reach.RiverId then
							river = candidate
						end
					end
					-- 전 점 폭이 기준 이상이라 교차점이 새로 들어가지 않는다: 구간 점 = 강 점 그대로
					expect(#reach.Points).toBe(#river.Points)
					for i, p in reach.Points do
						expect(p.x).toBe(river.Points[i].x)
						expect(p.z).toBe(river.Points[i].z)
						expect(p.w).toBe(river.Points[i].w)
						expect(p.w).toBeGreaterThanOrEqual(Map.NavMinWidth)
					end
				end
				-- 큰 강 구간은 상류 → 하류(서 → 동)이고 하구에서 끝난다
				local main = reaches[1].Points
				for i = 2, #main do
					expect(main[i].x).toBeGreaterThan(main[i - 1].x)
				end
				expect(main[#main].w).toBeNear(0.06 * SIZE, 1e-6)
				expect(reachOf(reaches, "StreamWest")).toBeNil()
				expect(reachOf(reaches, "StreamNorth")).toBeNil()
			end
		)

		t.test(
			"기준을 350 으로 올리면 큰 강 구간은 보간 폭이 350 이 되는 교차점 근처에서 시작하고, 폭 260 수로는 빠진다(호수 본체·만 셋은 폭 400 이상이라 그대로)",
			function()
				local cfg = TestConfig.withSeed(Map, Map.Seed)
				cfg.NavMinWidth = 350
				local reaches = NavMask.reaches(cfg, rivers)
				local ids = {}
				for i, reach in reaches do
					ids[i] = reach.RiverId
				end
				expect(ids).toEqual({ "Main", "Lake", "LakeNorth", "LakeSouth", "LakeWest" })
				local count = 0
				for _, p in Map.Rivers.Main.Points do
					if p.Width >= 350 then
						count += 1
					end
				end
				-- 폭 350 은 (0.45, 폭 320)~(0.50, 폭 360) 제어점 사이라서 구간 시작 점이 하나 더 들어간다
				local points = reaches[1].Points
				expect(#points).toBe(count + 1)
				local first = points[1]
				local x045 = world(0.45, 0.3)
				local x050 = world(0.5, 0.305)
				expect(first.x).toBeGreaterThan(x045)
				expect(first.x).toBeLessThan(x050)
				expect(first.w).toBeGreaterThanOrEqual(350) -- 셀 표본 오차 여유로 교차점에서 조금 안쪽이라 폭이 기준보다 약간 크다
				expect(first.w).toBeLessThan(360)
				for i, p in points do
					expect(p.w).toBeGreaterThanOrEqual(350)
					if i > 1 then
						expect(p.x).toBeGreaterThan(points[i - 1].x) -- 상류 → 하류
					end
				end
			end
		)

		t.test(
			"구간 점(교차 시작점 포함)은 같은 기준으로 만든 항행 마스크에서도 항행 가능하다",
			function()
				for _, reach in NavMask.reaches(Map, rivers) do
					for _, p in reach.Points do
						expect(NavMask.isNavigableIn(grid, p.x, p.z)).toBe(true)
					end
				end
				-- 교차점이 새로 들어가는 기준(350)에서도 마스크와 어긋나지 않는다
				local cfg = TestConfig.withSeed(Map, Map.Seed)
				cfg.NavMinWidth = 350
				local grid350 = NavMask.build(cfg, coast, rivers, nil, Coast)
				local reaches = NavMask.reaches(cfg, rivers)
				expect(#reaches).toBe(5) -- 큰 강 + 호수 본체 + 만 셋(수로 260 은 빠진다)
				for _, reach in reaches do
					for _, p in reach.Points do
						expect(NavMask.isNavigableIn(grid350, p.x, p.z)).toBe(true)
					end
				end
			end
		)

		t.test(
			"마스크의 항행 가능 큰 강 셀은 모두 구간(Reach)이 덮는 범위 안에 있고, 구간 시작 점 근처부터 실제로 시작한다",
			function()
				-- 기본 기준(250): 큰 강 전 구간이 항행 가능(구간 = 호수 안 시작점 ~ 하구)
				local cell = grid.CellSize
				local reach = reachOf(NavMask.reaches(Map, rivers), "Main")
				local startX, endX = reach.Points[1].x, reach.Points[#reach.Points].x
				local navigableCells, firstX = 0, math.huge
				for row = 0, grid.Rows - 1 do
					for col = 0, grid.Cols - 1 do
						if string.byte(grid.Class, row * grid.Cols + col + 1) == NAVIGABLE then
							local cx = grid.OriginX + (col + 0.5) * cell
							local cz = grid.OriginZ + (row + 0.5) * cell
							local hit = River.query(rivers, cx, cz)
							if hit.RiverId == "Main" then
								navigableCells += 1
								local x = nearestMainX(cx, cz)
								firstX = math.min(firstX, x)
								expect(x).toBeGreaterThanOrEqual(startX - 2 * cell)
								expect(x).toBeLessThanOrEqual(endX + 2 * cell)
							end
						end
					end
				end
				expect(navigableCells).toBeGreaterThan(0)
				-- 반대 방향: 시작 점은 호수 안이라 호수(폭이 더 넓다)가 그 셀들을 차지한다. 큰 강 소유 셀은 호수 가장자리 바로 바깥부터 시작한다
				-- (호수 물길들이 동쪽으로 가장 멀리 닿는 곳 = 각 중심선 점 x + 반폭의 최댓값)
				local lakeRight = -math.huge
				for _, lake in lakes do
					for _, p in lake.Points do
						lakeRight = math.max(lakeRight, p.x + p.w / 2)
					end
				end
				expect(firstX).toBeLessThanOrEqual(lakeRight + 2 * cell)
				expect(firstX).toBeGreaterThanOrEqual(startX)

				-- 기준 350: 시작은 상류 쪽이 아니라 교차점 근처로 옮겨진다(호수 안 셀은 호수 소유라 제외)
				local cfg = TestConfig.withSeed(Map, Map.Seed)
				cfg.NavMinWidth = 350
				local grid350 = NavMask.build(cfg, coast, rivers, nil, Coast)
				local reach350 = reachOf(NavMask.reaches(cfg, rivers), "Main")
				local start350 = reach350.Points[1].x
				local first350, cells350 = math.huge, 0
				for row = 0, grid350.Rows - 1 do
					for col = 0, grid350.Cols - 1 do
						if string.byte(grid350.Class, row * grid350.Cols + col + 1) == NAVIGABLE then
							local cx = grid350.OriginX + (col + 0.5) * cell
							local cz = grid350.OriginZ + (row + 0.5) * cell
							local hit = River.query(rivers, cx, cz)
							if hit.RiverId == "Main" then
								cells350 += 1
								local x = nearestMainX(cx, cz)
								first350 = math.min(first350, x)
								expect(x).toBeGreaterThanOrEqual(start350 - 2 * cell)
							end
						end
					end
				end
				expect(cells350).toBeGreaterThan(0)
				expect(start350).toBeGreaterThan(startX + 1000) -- 교차점은 호수 안 시작점보다 훨씬 하류
				expect(first350).toBeLessThanOrEqual(start350 + 2 * cell)
			end
		)

		t.test(
			"폭이 제어점 사이에서 기준을 넘어도 구간 시작·끝이 교차점으로 정확히 잡힌다",
			function()
				local cfg = { NavMinWidth = 100 }
				local fake = {
					{
						Id = "R",
						Points = {
							{ x = 0, z = 0, w = 50 },
							{ x = 100, z = 0, w = 150 }, -- 폭 100 은 x = 50
							{ x = 200, z = 40, w = 150 },
							{ x = 300, z = 40, w = 50 }, -- 폭 100 은 x = 250
							{ x = 400, z = 40, w = 100 }, -- 제어점 폭이 정확히 기준
							{ x = 500, z = 40, w = 100 },
						},
					},
				}
				local reaches = NavMask.reaches(cfg, fake)
				expect(#reaches).toBe(2)
				local first = reaches[1].Points
				expect(#first).toBe(4)
				expect(first[1]).toEqual({ x = 50, z = 0, w = 100 })
				expect(first[2].x).toBe(100)
				expect(first[3].x).toBe(200)
				expect(first[4]).toEqual({ x = 250, z = 40, w = 100 })
				local second = reaches[2].Points -- 점 중복 없이 제어점에서 바로 시작(교차점 == 제어점)
				expect(#second).toBe(2)
				expect(second[1]).toEqual({ x = 400, z = 40, w = 100 })
				expect(second[2].x).toBe(500)

				-- Raster 가 있으면 새로 넣는 시작·끝 점이 셀 표본 오차 여유(셀 20 → 15 studs)만큼 안쪽으로 들어간다
				local inset = NavMask.reaches({ NavMinWidth = 100, Raster = { CellSize = 20 } }, fake)
				expect(#inset).toBe(2)
				expect(math.abs(inset[1].Points[1].x - 65) < 1e-9).toBe(true)
				expect(math.abs(inset[1].Points[1].w - 115) < 1e-9).toBe(true)
				expect(math.abs(inset[1].Points[4].x - 235) < 1e-9).toBe(true)
				expect(math.abs(inset[1].Points[4].w - 115) < 1e-9).toBe(true)
				expect(inset[2].Points[1]).toEqual({ x = 400, z = 40, w = 100 }) -- 제어점에서 시작하면 그대로
			end
		)

		t.test("점 하나만 기준을 넘는 것(길이 0)은 구간이 아니다", function()
			local cfg = { NavMinWidth = 100, Raster = { CellSize = 20 } }
			local single = {
				{
					Id = "S",
					Points = { { x = 0, z = 0, w = 100 }, { x = 100, z = 0, w = 50 }, { x = 200, z = 0, w = 40 } },
				},
			}
			expect(NavMask.reaches(cfg, single)).toEqual({})
			-- 큰 강 하구 쪽: 기준을 600 으로 올리면 하구 두 점(0.78, 0.84 의 폭 600)이 한 구간
			local real = TestConfig.withSeed(Map, Map.Seed)
			real.NavMinWidth = 600
			local reaches = NavMask.reaches(real, rivers)
			local main = reachOf(reaches, "Main")
			expect(#main.Points).toBe(2)
			expect(main.Points[1].w).toBe(600)
			expect(main.Points[2].w).toBe(600)
			-- 601 이면 큰 강은 전혀 없다. 호수 본체(폭 1100~1300)와, 폭 700 → 500 으로 좁아지는 남쪽 만의 폭 601 이상인 앞부분(선분 일부)만 남는다
			real.NavMinWidth = 601
			reaches = NavMask.reaches(real, rivers)
			local ids = {}
			for i, reach in reaches do
				ids[i] = reach.RiverId
			end
			expect(ids).toEqual({ "Lake", "LakeSouth" })
			local south = reachOf(reaches, "LakeSouth")
			expect(#south.Points).toBe(2) -- 제어점(폭 700) + 보간 폭이 기준이 되는 지점
			expect(south.Points[1].w).toBe(700)
			expect(south.Points[2].w).toBeGreaterThanOrEqual(601)
			expect(south.Points[2].w).toBeLessThan(700)
			-- 700 이면 남쪽 만의 폭 700 인 점이 점 하나뿐(길이 0)이라 구간이 아니고 호수 본체만 남는다
			real.NavMinWidth = 700
			reaches = NavMask.reaches(real, rivers)
			expect(#reaches).toBe(1)
			expect(reaches[1].RiverId).toBe("Lake")
		end)

		t.test(
			"폭 == 기준인 점은 구간에 든다(>=): 기준 260 이면 수로(폭 260) 전체가 구간, 261 이면 빠진다. 기준 50 이면 북쪽 개울(폭 50)이 구간",
			function()
				local cfg = TestConfig.withSeed(Map, Map.Seed)
				cfg.NavMinWidth = 260
				local canal = reachOf(NavMask.reaches(cfg, rivers), "Canal")
				expect(canal ~= nil).toBe(true)
				expect(#canal.Points).toBe(#Map.Rivers.Canal.Points)
				for _, p in canal.Points do
					expect(p.w).toBe(260)
				end
				cfg.NavMinWidth = 261
				expect(reachOf(NavMask.reaches(cfg, rivers), "Canal")).toBeNil()
				cfg.NavMinWidth = 50
				local reaches = NavMask.reaches(cfg, rivers)
				local north = reachOf(reaches, "StreamNorth")
				expect(north ~= nil).toBe(true)
				expect(#north.Points).toBe(3)
				expect(north.Points[2].w).toBe(50)
				expect(reachOf(reaches, "StreamWest")).toBeNil() -- 폭 40 < 50
				cfg.NavMinWidth = 51
				expect(reachOf(NavMask.reaches(cfg, rivers), "StreamNorth")).toBeNil()
			end
		)

		t.test(
			"기준이 모든 폭보다 크면 구간이 없고, 모든 폭 이하이면 강마다 한 구간",
			function()
				local cfg = TestConfig.withSeed(Map, Map.Seed)
				cfg.NavMinWidth = 5000
				expect(NavMask.reaches(cfg, rivers)).toEqual({})
				cfg.NavMinWidth = 1
				local all = NavMask.reaches(cfg, rivers)
				expect(#all).toBe(#Map.Rivers.Order) -- 8
				for i, id in Map.Rivers.Order do
					expect(all[i].RiverId).toBe(id)
				end
				for i, reach in all do
					expect(#reach.Points).toBe(#rivers[i].Points)
				end
			end
		)
	end)

	t.describe("오류 경로", function()
		t.test("셀 크기·BedStep·맵 크기가 0 이하면 오류", function()
			local cfg = TestConfig.withSeed(Map, Map.Seed)
			cfg.Raster.CellSize = 0
			expect(function()
				NavMask.build(cfg, coast, rivers)
			end).toThrow("CellSize")
			cfg = TestConfig.withSeed(Map, Map.Seed)
			cfg.Raster.BedStep = 0
			expect(function()
				NavMask.build(cfg, coast, rivers)
			end).toThrow("BedStep")
		end)

		t.test("강이 없어도 바다만 있는 격자가 만들어진다", function()
			local cfg = TestConfig.fast()
			local g = NavMask.build(cfg, coast, {}, nil, Coast)
			expect(NavMask.classAt(g, 3000, 0)).toBe(SEA) -- 동쪽 바다
			expect(NavMask.classAt(g, 0, 4500)).toBe(SEA) -- 남쪽 바다
			expect(NavMask.classAt(g, 200, 2500)).toBe(SEA) -- 내해
			expect(NavMask.classAt(g, 4200, 1200)).toBe(LAND) -- 섬 IslandE 중심
			expect(NavMask.classAt(g, -3000, -1000)).toBe(LAND)
			expect(NavMask.reaches(cfg, {})).toEqual({})
		end)
	end)
end
