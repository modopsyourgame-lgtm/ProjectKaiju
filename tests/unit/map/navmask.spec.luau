--!nonstrict
-- 3a단계 geo: NavMask(항행 마스크·물 격자·구간 목록). 계약: docs/stages/stage-3a.md §3.3, 결정 D-057. 기본 래스터(20 studs)로 시험한다.
-- 사양: "강 폭 분포와 항행 기준 폭은 Config이며, 항행 가능 구간을 데이터 마스크로 미리 계산한다."
--       "하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다 … 지류는 좁다." 바다는 항상 항행 가능, 육지는 불가.
return function(t)
	local NavMask = t.load("shared/Logic/NavMask")
	local Coast = t.load("shared/Logic/Coast")
	local River = t.load("shared/Logic/River")
	local MapSpace = t.load("shared/Logic/MapSpace")
	local MapKinds = t.load("shared/Data/MapKinds")
	local Map = t.load("shared/Config/Map")
	local TestConfig = require("../../support/MapTestConfig")
	local expect = t.expect

	local SIZE = Map.Size
	local LAND, SEA, NAVIGABLE, NARROW = 0, 1, 2, 3

	local coast = Coast.build(Map)
	local rivers = River.build(Map)
	local stepCalls = 0
	local startedAt = os.clock()
	local grid = NavMask.build(Map, coast, rivers, function()
		stepCalls += 1
	end)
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
			local x, z = world(0.8, 0.445) -- 바다 한가운데
			local index = MapSpace.cellIndex(spaceGrid, x, z)
			expect(string.byte(grid.Class, index)).toBe(SEA)
			expect(NavMask.classAt(grid, x, z)).toBe(SEA)
		end)

		t.test("같은 입력이면 같은 결과이고, 행마다 step 콜백을 한 번씩 부른다", function()
			expect(stepCalls).toBe(grid.Rows)
			local again = NavMask.build(Map, coast, rivers)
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
			NavMask.build(cfg, c, r)
			expect(cfg).toEqual(Map)
			expect(c).toEqual(c0)
			expect(r).toEqual(r0)
		end)
	end)

	t.describe("항행 가능: 바다는 가능, 육지는 불가", function()
		t.test("바다(해안선 동쪽)는 Sea 이고 항행 가능한 물이다", function()
			for _, nxz in { { 0.8, 0.1 }, { 0.78, 0.6 }, { 0.99, 0.99 }, { 0.9, 0.5 }, { 0.99, 0.95 } } do
				local x, z = world(nxz[1], nxz[2])
				expect(NavMask.classAt(grid, x, z)).toBe(SEA)
				expect(NavMask.isWater(grid, x, z)).toBe(true)
				expect(NavMask.isNavigableIn(grid, x, z)).toBe(true)
				expect(NavMask.isNavigable(plan, x, z)).toBe(true)
			end
		end)

		t.test(
			"남쪽에서 휜 해안: 같은 x 라도 z 에 따라 육지·바다가 갈린다(해안은 z 0.85 이후 동쪽으로)",
			function()
				-- 해안선: z 0.86 에서 x≈0.785, z 0.9 에서 x≈0.895, z 0.95 에서 x=0.98
				expect(classOf(0.8, 0.86)).toBe(SEA)
				expect(classOf(0.85, 0.9)).toBe(LAND)
				expect(classOf(0.85, 0.5)).toBe(SEA)
				expect(classOf(0.97, 0.95)).toBe(LAND)
				expect(classOf(0.99, 0.95)).toBe(SEA)
			end
		)

		t.test("육지(해안 서쪽·강 밖)는 Land 이고 항행 불가, 물도 아니다", function()
			for _, nxz in { { 0.1, 0.9 }, { 0.5, 0.2 }, { 0.6, 0.8 }, { 0.05, 0.5 }, { 0.5, 0.7 } } do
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

	t.describe("항행 가능 구간: 하류(폭 ≥ 기준) ≥ 상류, 지류는 기본 불가", function()
		t.test(
			"본류 상류(폭 40~160)는 항행 불가인 좁은 강, 하류(폭 330 이상)는 항행 가능한 강",
			function()
				for _, p in Map.Rivers.Main.Points do
					local x, z = world(p.X, p.Z)
					local expected = p.Width >= Map.NavMinWidth and NAVIGABLE or NARROW
					if p.X < 0.77 then -- 하구 점은 바다와 맞닿은 경계 셀이라 제외
						expect(NavMask.classAt(grid, x, z)).toBe(expected)
					end
				end
				expect(classOf(0.02, 0.08)).toBe(NARROW)
				expect(classOf(0.37, 0.39)).toBe(NARROW) -- 폭 220 < 250: 사양의 남동 끝 좌표 (0.37, 0.39) 는 아직 불가
				expect(classOf(0.45, 0.41)).toBe(NAVIGABLE)
				expect(classOf(0.66, 0.445)).toBe(NAVIGABLE)
			end
		)

		t.test("남쪽 지류는 전 구간 항행 불가(좁은 강)이고, 육지가 아니라 물이다", function()
			for _, p in Map.Rivers.Tributary.Points do
				if p.Z > 0.41 then -- 합류점 부근은 본류 폭이 넓은 쪽이 이긴다
					local x, z = world(p.X, p.Z)
					expect(NavMask.classAt(grid, x, z)).toBe(NARROW)
					expect(NavMask.isNavigable(plan, x, z)).toBe(false)
					expect(NavMask.isWater(grid, x, z)).toBe(true)
					expect(NavMask.bedDepthAt(grid, x, z)).toBeGreaterThan(0)
				end
			end
		end)

		t.test(
			"항행 가능한 강 셀은 모두 본류 중심선 위치 t 가 하류 쪽(폭 ≥ 기준인 곳)에 있고, 상류 쪽에는 하나도 없다",
			function()
				local riverNavigable = 0
				local upstreamLimit = nil
				for _, p in rivers[1].Points do
					if p.w >= Map.NavMinWidth then
						upstreamLimit = upstreamLimit or p.x
					end
				end
				for row = 0, grid.Rows - 1, 2 do
					for col = 0, grid.Cols - 1, 2 do
						local x, z = MapSpace.cellCenter(grid, col, row)
						if NavMask.classAt(grid, x, z) == NAVIGABLE then
							riverNavigable += 1
							-- 항행 가능한 강 셀의 폭은 기준 이상 → 폭 250 에 이르는 위치(점 5 와 6 사이)보다 서쪽에는 없다
							expect(x).toBeGreaterThan(rivers[1].Points[5].x)
						end
					end
				end
				expect(riverNavigable).toBeGreaterThan(1000)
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
							edge = math.abs(x - Coast.shoreX(coast, z)) < 1e-6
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
			"강 단면 폭: 본류 x=500(폭 500) 세로줄의 강 셀 수 ≈ 폭 / 셀 크기, 하류와 상류의 비율도 폭 비율",
			function()
				local function riverCellsInColumn(worldX)
					local col = math.floor((worldX - grid.OriginX) / grid.CellSize)
					local count = 0
					for row = 0, grid.Rows - 1 do
						local class = string.byte(grid.Class, row * grid.Cols + col + 1)
						if class == NAVIGABLE or class == NARROW then
							count += 1
						end
					end
					return count
				end
				local cell = Map.Raster.CellSize
				-- x=500 근처 폭 500: 진행 방향 기울기 (0.02/0.1) 때문에 세로 단면은 폭의 약 1.02 배
				expect(math.abs(riverCellsInColumn(505) - 500 * 1.02 / cell)).toBeLessThanOrEqual(2)
				-- 상류 x=-3300(폭 90 → 지류 합류점 앞쪽 본류, 대각선 45°): 세로 단면은 폭 × √2
				expect(math.abs(riverCellsInColumn(-3295) - 90 * math.sqrt(2) / cell)).toBeLessThanOrEqual(2)
				expect(riverCellsInColumn(505)).toBeGreaterThan(riverCellsInColumn(-3295) * 3)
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
	end)

	t.describe("reaches: 항행 가능한 강 구간 목록", function()
		-- 본류 중심선(전체 제어점)에서 점 (px, pz) 에 가장 가까운 점의 x 좌표
		local function nearestMainX(px, pz)
			local points = rivers[1].Points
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

		t.test(
			"기본 설정: 본류의 하류 점들(폭 ≥ 250)이 한 구간으로, 상류와 지류는 없다. 구간 시작은 보간 폭이 250 이 되는 교차점이다",
			function()
				local reaches = NavMask.reaches(Map, rivers)
				expect(#reaches).toBe(1)
				expect(reaches[1].RiverId).toBe("Main")
				local count = 0
				for _, p in Map.Rivers.Main.Points do
					if p.Width >= Map.NavMinWidth then
						count += 1
					end
				end
				-- 폭이 250 을 넘는 지점은 제어점 사이라서, 구간 시작 점이 하나 더 들어간다(제어점 폭이 정확히 250 이면 중복 없음)
				local first = reaches[1].Points[1]
				expect(first.w).toBeGreaterThanOrEqual(Map.NavMinWidth) -- 셀 표본 오차 여유로 교차점에서 조금 안쪽이라 폭이 기준보다 약간 크다
				expect(first.w).toBeLessThan(Map.NavMinWidth + 10)
				expect(#reaches[1].Points).toBe(count + 1)
				for i, p in reaches[1].Points do
					expect(p.w).toBeGreaterThanOrEqual(Map.NavMinWidth)
					if i > 1 then
						expect(p.x).toBeGreaterThan(reaches[1].Points[i - 1].x) -- 상류 → 하류
					end
				end
				local last = reaches[1].Points[#reaches[1].Points]
				expect(last.w).toBe(0.11 * SIZE) -- 하구에서 끝난다
			end
		)

		t.test("구간 점(교차 시작점 포함)은 항행 마스크에서도 항행 가능하다", function()
			for _, p in NavMask.reaches(Map, rivers)[1].Points do
				expect(NavMask.isNavigableIn(grid, p.x, p.z)).toBe(true)
			end
		end)

		t.test(
			"마스크의 항행 가능 강 셀은 모두 구간(Reach)이 덮는 범위 안에 있다(상류 누락 없음)",
			function()
				local reach = NavMask.reaches(Map, rivers)[1]
				local startX, endX = reach.Points[1].x, reach.Points[#reach.Points].x
				local cell = grid.CellSize
				local navigableCells, firstX = 0, math.huge
				for row = 0, grid.Rows - 1 do
					for col = 0, grid.Cols - 1 do
						if string.byte(grid.Class, row * grid.Cols + col + 1) == NAVIGABLE then
							navigableCells += 1
							local cx = grid.OriginX + (col + 0.5) * cell
							local cz = grid.OriginZ + (row + 0.5) * cell
							local x = nearestMainX(cx, cz)
							firstX = math.min(firstX, x)
							expect(x).toBeGreaterThanOrEqual(startX - 2 * cell)
							expect(x).toBeLessThanOrEqual(endX + 2 * cell)
						end
					end
				end
				expect(navigableCells).toBeGreaterThan(0)
				-- 반대 방향: 구간 시작 점 근처부터 실제로 항행 가능 셀이 시작한다(구간이 마스크보다 짧지 않고 길지도 않다)
				expect(firstX).toBeLessThanOrEqual(startX + 2 * cell)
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

		t.test(
			"폭 == 기준인 점은 구간에 든다(>=): 기준을 지류 폭 50 으로 낮추면 지류 앞 두 점(60, 50)이 구간",
			function()
				local cfg = TestConfig.withSeed(Map, Map.Seed)
				cfg.NavMinWidth = 50
				local reaches = NavMask.reaches(cfg, rivers)
				local tributaryReach
				for _, reach in reaches do
					if reach.RiverId == "Tributary" then
						tributaryReach = reach
					end
				end
				expect(tributaryReach ~= nil).toBe(true)
				expect(#tributaryReach.Points).toBe(2)
				expect(tributaryReach.Points[2].w).toBe(50)
				cfg.NavMinWidth = 60 -- 점 하나(60)만 넘는 것은 길이 0 이라 구간이 아니다
				for _, reach in NavMask.reaches(cfg, rivers) do
					expect(reach.RiverId).never.toBe("Tributary")
				end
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
				expect(#all).toBe(2)
				expect(all[1].RiverId).toBe("Main")
				expect(all[2].RiverId).toBe("Tributary")
				expect(#all[1].Points).toBe(#rivers[1].Points)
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
			local g = NavMask.build(cfg, coast, {})
			expect(NavMask.classAt(g, 3000, 0)).toBe(SEA)
			expect(NavMask.classAt(g, -3000, -1000)).toBe(LAND)
			expect(NavMask.reaches(cfg, {})).toEqual({})
		end)
	end)
end
