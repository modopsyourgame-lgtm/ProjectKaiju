--!nonstrict
-- 2단계(D-377) 높이 지형 모듈(Logic/MapHeight): 자연 높이 범위, 평탄지, 물가 램프, 도로 단면(경사 제한·고정 정점·교량 상판·지면 눌림), 격자 포장·질의.
-- 모든 수치는 Config.Map.Heights 에서 읽는다(시험이 숫자를 따로 적지 않는다). 실제 계획(Plan)에서의 불변식은 mapplan_invariants·map_heights 스펙이 본다.
return function(t)
	local MapHeight = t.load("shared/Logic/MapHeight")
	local Map = t.load("shared/Config/Map")
	local Aircraft = t.load("shared/Config/Aircraft")
	local expect = t.expect
	local heights = Map.Heights

	-- 시험용 물 격자(전부 육지, 가운데 세로 띠 하나가 바다). 모양은 Class 문자열 1바이트/칸.
	local CELL = heights.CellSize
	local function waterGrid(cols, rows, waterColumns)
		local rowBytes = {}
		for col = 0, cols - 1 do
			rowBytes[col + 1] = if waterColumns[col] then string.char(1) else string.char(0)
		end
		local row = table.concat(rowBytes)
		return {
			OriginX = -cols * CELL / 2,
			OriginZ = -rows * CELL / 2,
			CellSize = CELL,
			Cols = cols,
			Rows = rows,
			Class = string.rep(row, rows),
		}
	end

	local function distance(ax, az, bx, bz)
		return math.sqrt((ax - bx) ^ 2 + (az - bz) ^ 2)
	end

	t.describe("자연 높이", function()
		t.test("항상 0 이상이고, 같은 시드·좌표면 같은 값이다(난수 상태 없음)", function()
			for x = -4800, 4800, 1200 do
				for z = -4800, 4800, 1200 do
					local h = MapHeight.natural(Map, x, z)
					expect(h >= 0).toBe(true)
					expect(MapHeight.natural(Map, x, z)).toBe(h)
				end
			end
		end)

		t.test("시드가 다르면 값이 달라진다", function()
			local other = table.clone(Map)
			other.Seed = Map.Seed + 1
			local differs = false
			for x = -3000, 3000, 1500 do
				if MapHeight.natural(Map, x, 0) ~= MapHeight.natural(other, x, 0) then
					differs = true
				end
			end
			expect(differs).toBe(true)
		end)

		t.test(
			"지역 원 중심 반지름 절반 안은 종류별 [Min, Max] 범위 안이다(더 높은 종류의 지역 원이 덮은 점은 제외)",
			function()
				local inner = MapHeight.regionInnerFraction()
				-- D-405: 산맥 위에 얹은 눈 덮인 봉우리(Peak)가 산맥(Mountain)·구릉(Hills) 원의 일부를 덮는다. 더 높은 종류(Hills < Mountain < Peak)의 원 안에 든 점은 그 종류의 범위를 따른다.
				local rank = { Hills = 1, Mountain = 2, Peak = 3 }
				local function coveredByHigher(region, x, z)
					for _, other in Map.Regions do
						if rank[other.Kind] > rank[region.Kind] then
							local ox, oz = (other.X - 0.5) * Map.Size, (other.Z - 0.5) * Map.Size
							if distance(x, z, ox, oz) < other.Radius then
								return true
							end
						end
					end
					return false
				end
				for name, region in Map.Regions do
					local range = heights.Ranges[region.Kind]
					expect(range ~= nil).toBe(true)
					local cx, cz = (region.X - 0.5) * Map.Size, (region.Z - 0.5) * Map.Size
					local checked = 0
					for k = 0, 23 do
						local angle = k / 24 * 2 * math.pi
						for _, fraction in { 0, 0.3, inner } do
							local x = cx + math.cos(angle) * region.Radius * fraction
							local z = cz + math.sin(angle) * region.Radius * fraction
							local h = MapHeight.natural(Map, x, z)
							if coveredByHigher(region, x, z) then
								h = range.Min -- 건너뛴다(범위 안으로 취급)
							end
							if not (h >= range.Min - 1e-9 and h <= range.Max + 1e-9) then
								error(
									string.format(
										"%s(%s) (%.0f, %.0f): 높이 %.2f 가 범위 [%d, %d] 밖",
										name,
										region.Kind,
										x,
										z,
										h,
										range.Min,
										range.Max
									)
								)
							end
							checked += 1
						end
					end
					expect(checked > 0).toBe(true)
				end
			end
		)

		t.test("지역에서 먼 평지는 평지 기복(PlainAmplitude + DetailAmplitude) 이하다", function()
			local limit = heights.PlainAmplitude + heights.DetailAmplitude
			local count = 0
			for x = -4500, 4500, 750 do
				for z = -4500, 4500, 750 do
					local far = true
					for _, region in Map.Regions do
						local cx, cz = (region.X - 0.5) * Map.Size, (region.Z - 0.5) * Map.Size
						if distance(x, z, cx, cz) < region.Radius + 50 then
							far = false
						end
					end
					if far then
						count += 1
						expect(MapHeight.natural(Map, x, z) <= limit + 1e-9).toBe(true)
					end
				end
			end
			expect(count > 20).toBe(true)
		end)

		t.test(
			"종류 순서: 구릉 < 산지 < 봉우리(범위 최댓값)이고 최고 높이는 비행 최대 고도보다 PeakMargin 이상 낮다",
			function()
				expect(heights.Ranges.Hills.Max < heights.Ranges.Mountain.Max).toBe(true)
				expect(heights.Ranges.Mountain.Max < heights.Ranges.Peak.Max).toBe(true)
				local top = 0
				for _, range in heights.Ranges do
					expect(range.Min <= range.Max).toBe(true)
					top = math.max(top, range.Max)
				end
				expect(Aircraft.Altitude.MaxHeight - top >= heights.PeakMargin).toBe(true)
			end
		)
	end)

	t.describe("격자: 물 칸 0, 물가 램프, 평탄지", function()
		local cols, rows = 100, 100
		local water = waterGrid(cols, rows, { [49] = true, [50] = true })
		local raw = MapHeight.build(Map, water, {})

		t.test("물 칸은 0 이고, 물에서 CoastRamp 안의 육지는 자연 높이보다 낮다", function()
			local rampChecked = 0
			for row = 0, rows - 1 do
				for col = 0, cols - 1 do
					local i = row * cols + col + 1
					if col == 49 or col == 50 then
						expect(raw.H[i]).toBe(0)
					else
						expect(raw.Dist[i] >= 0).toBe(true)
						local x = raw.OriginX + (col + 0.5) * CELL
						local z = raw.OriginZ + (row + 0.5) * CELL
						local natural = MapHeight.natural(Map, x, z)
						expect(raw.H[i] <= natural + 1e-9).toBe(true)
						if raw.Dist[i] < heights.CoastRamp / 2 then
							rampChecked += 1
							expect(raw.H[i] <= natural * 0.5 + 1e-9).toBe(true)
						end
					end
				end
			end
			expect(rampChecked > 0).toBe(true)
		end)

		t.test(
			"물가 바로 옆 육지 칸의 높이는 물까지 거리에 비례해 올라간다(물가 0)",
			function()
				local row = 40
				local near = raw.H[row * cols + 48 + 1] -- 물 칸 바로 옆
				local far = raw.H[row * cols + 40 + 1]
				expect(near <= far + heights.PlainAmplitude).toBe(true)
				expect(near <= heights.PlainAmplitude * 0.2 + 1e-9).toBe(true)
			end
		)

		t.test(
			"평탄지: 안쪽은 Elevation 으로 평평하고 Blend 거리 밖은 원래 높이다. 물 칸은 건드리지 않는다",
			function()
				local site = {
					Id = "S",
					Shape = "Rect",
					X0 = -400,
					Z0 = -400,
					X1 = -200,
					Z1 = -200,
					Elevation = 48,
					Pad = 40,
					Blend = 160,
				}
				local flat = MapHeight.build(Map, water, { site })
				local plain = MapHeight.build(Map, water, {})
				for row = 0, rows - 1 do
					for col = 0, cols - 1 do
						local i = row * cols + col + 1
						local x = flat.OriginX + (col + 0.5) * CELL
						local z = flat.OriginZ + (row + 0.5) * CELL
						local dx = math.max(site.X0 - x, 0, x - site.X1)
						local dz = math.max(site.Z0 - z, 0, z - site.Z1)
						local outside = math.sqrt(dx * dx + dz * dz)
						if flat.Water[i] then
							expect(flat.H[i]).toBe(0)
						elseif outside <= site.Pad then
							expect(flat.H[i]).toBe(48)
						elseif outside >= site.Pad + site.Blend then
							expect(flat.H[i]).toBe(plain.H[i])
						else
							local lo, hi = math.min(48, plain.H[i]), math.max(48, plain.H[i])
							expect(flat.H[i] >= lo - 1e-9 and flat.H[i] <= hi + 1e-9).toBe(true)
						end
					end
				end
			end
		)

		t.test("원형 평탄지도 같은 규칙이다(안쪽 Elevation)", function()
			local site =
				{ Id = "C", Shape = "Circle", Cx = 300, Cz = 300, R = 80, Elevation = 20, Pad = 20, Blend = 100 }
			local flat = MapHeight.build(Map, water, { site })
			local checked = 0
			for row = 0, rows - 1 do
				for col = 0, cols - 1 do
					local i = row * cols + col + 1
					local x = flat.OriginX + (col + 0.5) * CELL
					local z = flat.OriginZ + (row + 0.5) * CELL
					if not flat.Water[i] and distance(x, z, 300, 300) <= site.R + site.Pad then
						expect(flat.H[i]).toBe(20)
						checked += 1
					end
				end
			end
			expect(checked > 10).toBe(true)
		end)
	end)

	t.describe("포장·질의", function()
		local water = waterGrid(40, 40, {})
		local raw = MapHeight.build(Map, water, {})
		local grid = MapHeight.pack(raw, heights.Unit)

		t.test("칸 중심에서는 Unit 반올림한 값 그대로이고, 사이는 쌍선형 보간이다", function()
			for _, cell in { { 5, 5 }, { 0, 0 }, { 39, 39 }, { 12, 30 } } do
				local col, row = cell[1], cell[2]
				local x = grid.OriginX + (col + 0.5) * grid.CellSize
				local z = grid.OriginZ + (row + 0.5) * grid.CellSize
				local stored = math.floor(raw.H[row * raw.Cols + col + 1] / heights.Unit + 0.5) * heights.Unit
				expect(MapHeight.cell(grid, col, row)).toBe(stored)
				expect(MapHeight.at(grid, x, z)).toBeNear(stored, 1e-9)
			end
			local x0 = grid.OriginX + 5.5 * CELL
			local z0 = grid.OriginZ + 5.5 * CELL
			local mid = MapHeight.at(grid, x0 + CELL / 2, z0 + CELL / 2)
			local avg = (
				MapHeight.cell(grid, 5, 5)
				+ MapHeight.cell(grid, 6, 5)
				+ MapHeight.cell(grid, 5, 6)
				+ MapHeight.cell(grid, 6, 6)
			) / 4
			expect(mid).toBeNear(avg, 1e-9)
		end)

		t.test(
			"격자 밖은 가장자리 값이고, Min·Max 는 육지 칸의 실제 최솟값·최댓값이다",
			function()
				expect(MapHeight.at(grid, grid.OriginX - 500, grid.OriginZ - 500)).toBe(MapHeight.cell(grid, 0, 0))
				local lo, hi = math.huge, -math.huge
				for row = 0, grid.Rows - 1 do
					for col = 0, grid.Cols - 1 do
						local v = MapHeight.cell(grid, col, row)
						lo, hi = math.min(lo, v), math.max(hi, v)
					end
				end
				expect(grid.Min).toBe(lo)
				expect(grid.Max).toBe(hi)
			end
		)

		t.test("range 는 사각형이 겹치는 칸(보간에 쓰이는 칸 포함)의 최소·최대다", function()
			local lo, hi = MapHeight.range(grid, -100, -100, 100, 100)
			for _, p in { { -100, -100 }, { 100, 100 }, { 0, 0 }, { -50, 90 } } do
				local h = MapHeight.at(grid, p[1], p[2])
				expect(h >= lo - 1e-9 and h <= hi + 1e-9).toBe(true)
			end
		end)

		t.test("slopeAt 은 평평한 곳 0, 기울어진 곳은 양수다", function()
			local flatRaw = MapHeight.build(Map, water, {
				{
					Id = "F",
					Shape = "Rect",
					X0 = -2000,
					Z0 = -2000,
					X1 = 2000,
					Z1 = 2000,
					Elevation = 32,
					Pad = 0,
					Blend = 10,
				},
			})
			local flatGrid = MapHeight.pack(flatRaw, heights.Unit)
			expect(MapHeight.slopeAt(flatGrid, 0, 0)).toBe(0)
			expect(MapHeight.slopeAt(grid, 0, 0) >= 0).toBe(true)
		end)
	end)

	t.describe("도로 단면(carveRoads)", function()
		local roads = Map.Heights.Roads
		local slope = roads.MaxSlope
		local COLS = 100
		local water = waterGrid(COLS, COLS, {})
		local function freshRaw(elevated)
			local sites = {}
			if elevated ~= nil then
				sites = elevated
			end
			return MapHeight.build(Map, water, sites)
		end
		local function straight(id, ax, az, bx, bz, width)
			return { Id = id, Kind = "Arterial", A = { x = ax, z = az }, B = { x = bx, z = bz }, Width = width or 20 }
		end

		t.test(
			"정점 높이는 고정 정점을 지나고 도로 어디서나 경사가 MaxSlope 이하다(고정 정점 높이차가 허용될 때)",
			function()
				local raw = freshRaw()
				local segment = straight("S1", -800, 0, 800, 0)
				local pins = { { x = -800, z = 0, y = 0 }, { x = 800, z = 0, y = 150 } } -- 1600 studs 에 150: 평균 경사 0.094 < 0.15
				local result = MapHeight.carveRoads(Map, raw, { Segments = { segment }, Bridges = {} }, pins, {})
				expect(#result.Violations).toBe(0)
				expect(result.MaxSlope <= slope + 1e-9).toBe(true)
				local profile = result.Profiles["S1"]
				expect(profile[1].y).toBeNear(0, 1e-9)
				expect(profile[#profile].y).toBeNear(150, 1e-9)
				for k = 2, #profile do
					local run = distance(profile[k - 1].x, profile[k - 1].z, profile[k].x, profile[k].z)
					expect(math.abs(profile[k].y - profile[k - 1].y) / run <= slope + 1e-9).toBe(true)
				end
			end
		)

		t.test("고정 정점 높이차가 거리에 비해 너무 크면 위반을 알린다", function()
			local raw = freshRaw()
			local segment = straight("S1", -200, 0, 200, 0)
			local pins = { { x = -200, z = 0, y = 0 }, { x = 200, z = 0, y = 150 } } -- 400 studs 에 150 = 0.375 > 0.15
			local result = MapHeight.carveRoads(Map, raw, { Segments = { segment }, Bridges = {} }, pins, {})
			expect(#result.Violations > 0).toBe(true)
			expect(string.find(result.Violations[1], "하한", 1, true) ~= nil).toBe(true)
		end)

		t.test(
			"교량 상판 하한: 다리 정점은 DeckMin 이상이고, 다리 밖은 경사 제한으로 올라간다",
			function()
				local raw = freshRaw()
				local approach = straight("A1", -1200, 0, -100, 0)
				local approach2 = straight("A2", 100, 0, 1200, 0)
				local bridge = { Id = "BR1", A = { x = -100, z = 0 }, B = { x = 100, z = 0 }, Width = 20 }
				local deckMin = 90
				local result = MapHeight.carveRoads(
					Map,
					raw,
					{ Segments = { approach, approach2 }, Bridges = { bridge } },
					{},
					{ BR1 = { DeckMin = deckMin } }
				)
				expect(#result.Violations).toBe(0)
				for _, v in result.Profiles["BR1"] do
					expect(v.y >= deckMin - 1e-9).toBe(true)
				end
				expect(result.MaxSlope <= slope + 1e-9).toBe(true)
				-- 접근로는 다리 쪽으로 갈수록 높다(경사 제한에 맞춰 오름)
				local a = result.Profiles["A1"]
				expect(a[#a].y >= deckMin - 1e-9).toBe(true)
				expect(a[#a].y - a[1].y > 0).toBe(true)
			end
		)

		t.test(
			"지면 눌림: 도로 중심선 칸은 단면 높이와 같고, 옆은 SideSlope 이내로 이어지며 물 칸은 건드리지 않는다",
			function()
				local waterWithStream = waterGrid(COLS, COLS, { [70] = true })
				local raw = MapHeight.build(Map, waterWithStream, {})
				local segment = straight("S1", -600, 0, 400, 0)
				local pins = { { x = -600, z = 0, y = 40 }, { x = 400, z = 0, y = 40 } }
				local before = MapHeight.copy(raw)
				local result = MapHeight.carveRoads(Map, raw, { Segments = { segment }, Bridges = {} }, pins, {})
				expect(#result.Violations).toBe(0)
				local profile = result.Profiles["S1"]
				local function profileAt(x)
					for k = 2, #profile do
						if x >= profile[k - 1].x - 1e-9 and x <= profile[k].x + 1e-9 then
							local u = (x - profile[k - 1].x) / (profile[k].x - profile[k - 1].x)
							return profile[k - 1].y + (profile[k].y - profile[k - 1].y) * u
						end
					end
					return nil
				end
				local flatHalf = segment.Width / 2 + roads.FlatMargin
				local rampChecked, sideChecked = 0, 0
				for row = 0, COLS - 1 do
					for col = 0, COLS - 1 do
						local i = row * COLS + col + 1
						local x = raw.OriginX + (col + 0.5) * CELL
						local z = raw.OriginZ + (row + 0.5) * CELL
						if raw.Water[i] then
							expect(raw.H[i]).toBe(before.H[i])
						elseif x >= -600 and x <= 400 then
							local p = profileAt(x)
							local e = math.max(0, math.abs(z) - flatHalf)
							if e == 0 then
								expect(raw.H[i]).toBeNear(p, 1e-6)
								rampChecked += 1
							else
								expect(
									raw.H[i] >= p - roads.SideSlope * e - 1e-6
										and raw.H[i] <= p + roads.SideSlope * e + 1e-6
								).toBe(true)
								sideChecked += 1
							end
						end
					end
				end
				expect(rampChecked > 50).toBe(true)
				expect(sideChecked > 100).toBe(true)
			end
		)

		t.test(
			"정점은 선분 끝에서 공유한다: 두 도로가 만나는 점의 단면 높이가 같다",
			function()
				local raw = freshRaw()
				local a = straight("S1", -400, 0, 0, 0)
				local b = straight("S2", 0, 0, 0, 400)
				local result = MapHeight.carveRoads(Map, raw, { Segments = { a, b }, Bridges = {} }, {}, {})
				local pa, pb = result.Profiles["S1"], result.Profiles["S2"]
				expect(pa[#pa].y).toBe(pb[1].y)
			end
		)

		t.test("같은 입력은 같은 결과다(결정성)", function()
			local segment = straight("S1", -800, 0, 800, 0)
			local pins = { { x = -800, z = 0, y = 10 }, { x = 800, z = 0, y = 60 } }
			local one = MapHeight.carveRoads(Map, freshRaw(), { Segments = { segment }, Bridges = {} }, pins, {})
			local two = MapHeight.carveRoads(Map, freshRaw(), { Segments = { segment }, Bridges = {} }, pins, {})
			expect(one.Profiles["S1"]).toEqual(two.Profiles["S1"])
			expect(one.MaxSlope).toBe(two.MaxSlope)
		end)
	end)
end
