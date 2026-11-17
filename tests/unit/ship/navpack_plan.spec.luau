--!nonstrict
-- 7a단계 ship-logic: NavPack 이 실제 3a 항행 마스크(NavMask.build 가 만든 물 격자)와 모든 셀에서 서버 판정 NavMask.isNavigableIn 과 일치하는가. 계약: docs/stages/stage-7a.md §3.3·§9.2, 결정 D-175.
-- 사양: "함선과 바다형 괴수는 바다와, 폭이 기준값 이상인 강 구간만 항행할 수 있다. 함선은 기준 미만 구간에 진입할 수 없다" — 클라이언트 탐침(NavPack)과 서버 점검(NavMask)이 어긋나면 한쪽만 막는다.
-- 작은 실제 계획: tests/support/MapTestConfig.fast() 에 굵기를 두 가지(셀 100·50)로 바꾼 실제 설정으로 Coast·River·NavMask 를 만든다(기본 20 studs 래스터 전체는 마지막 시험 한 개만).
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local expect = t.expect
	local NavPack = t.load("shared/Logic/NavPack")
	local MapKinds = t.load("shared/Data/MapKinds")
	local Ship = t.load("shared/Config/Ship")

	local NAV_CLASSES = { MapKinds.WaterClass.Sea, MapKinds.WaterClass.RiverNavigable }
	local EPS = 1e-6

	-- 같은 설정에서 한 번만 만든다(스펙 안 캐시)
	local cache = {}
	local function gridFor(name, cellSize)
		if cache[name] == nil then
			local cfg = TestConfig.fast()
			if cellSize ~= nil then
				cfg.Raster.CellSize = cellSize
			end
			local grid = Kit.NavMask.build(cfg, Kit.Coast.build(cfg), Kit.River.build(cfg), nil, Kit.Coast)
			local mask = NavPack.decode(NavPack.encode(grid, NAV_CLASSES), Ship.NavMaskNet.MaxPayloadChars)
			cache[name] = { Grid = grid, Mask = mask }
		end
		return cache[name].Grid, cache[name].Mask
	end

	-- 서버 판정과 클라이언트 질의를 한 점에서 비교(다르면 오류 메시지에 점을 적는다)
	local function agree(grid, mask, x, z)
		local server = Kit.NavMask.isNavigableIn(grid, x, z)
		local client = NavPack.isNavigable(mask, x, z)
		if server ~= client then
			error(
				string.format(
					"(%s, %s): 서버 %s, 클라이언트 %s",
					tostring(x),
					tostring(z),
					tostring(server),
					tostring(client)
				),
				0
			)
		end
		return server
	end

	local function compareAll(grid, mask)
		local navigableCells, totalCells = 0, grid.Cols * grid.Rows
		local offsets = { 0, EPS, -EPS }
		for row = 0, grid.Rows - 1 do
			for col = 0, grid.Cols - 1 do
				local left = grid.OriginX + col * grid.CellSize
				local top = grid.OriginZ + row * grid.CellSize
				-- 셀 중심
				if agree(grid, mask, left + grid.CellSize / 2, top + grid.CellSize / 2) then
					navigableCells += 1
				end
				-- 셀 경계(왼쪽 위·오른쪽 아래 모서리)와 그 ±ε
				for _, dx in offsets do
					for _, dz in offsets do
						agree(grid, mask, left + dx, top + dz)
						agree(grid, mask, left + grid.CellSize + dx, top + grid.CellSize + dz)
					end
				end
			end
		end
		return navigableCells, totalCells
	end

	local function compareOutside(grid, mask)
		local width = grid.Cols * grid.CellSize
		local height = grid.Rows * grid.CellSize
		local far = 1e7
		for _, point in
			{
				{ grid.OriginX - 1, grid.OriginZ + height / 2 },
				{ grid.OriginX + width + 1, grid.OriginZ + height / 2 },
				{ grid.OriginX + width / 2, grid.OriginZ - 1 },
				{ grid.OriginX + width / 2, grid.OriginZ + height + 1 },
				{ -far, -far },
				{ far, far },
				{ 0 / 0, 0 },
				{ 0, 0 / 0 },
				{ math.huge, 0 },
				{ 0, -math.huge },
			}
		do
			if agree(grid, mask, point[1], point[2]) then
				error("격자 밖·비유한 점이 항행 가능으로 나왔다", 0)
			end
		end
	end

	t.describe(
		"실제 3a 마스크(셀 100 studs)와 서버 NavMask.isNavigableIn 이 모든 셀에서 일치",
		function()
			t.test("모든 셀 중심·셀 경계(±ε)·맵 밖·NaN/inf 에서 같은 결과", function()
				local grid, mask = gridFor("coarse")
				expect(mask).never.toBeNil()
				local navigableCells, totalCells = compareAll(grid, mask)
				compareOutside(grid, mask)
				expect(navigableCells).toBeGreaterThan(0) -- 바다가 있다
				expect(navigableCells).toBeLessThan(totalCells) -- 육지도 있다(시험이 한쪽만 보지 않게)
			end)

			t.test(
				"새 맵(D-377): 남쪽 바다·내해·호수·수로는 항행 가능, 세 섬 안·서쪽 육지는 불가 — 클라이언트 탐침(NavPack)이 서버 판정과 같다",
				function()
					local grid, mask = gridFor("coarse")
					-- 월드 좌표 = (정규화 - 0.5) × 10000. 셀 100 래스터의 셀 중심에 놓이는 점을 고른다
					local cases = {
						{ "남쪽 바다 (0.30, 0.95)", -2000, 4500, true },
						{ "내해(만) 한가운데 (0.52, 0.65)", 200, 1500, true },
						{ "북서 호수 중심 (0.22, 0.25)", -2800, -2500, true },
						{ "수로 중심선 (0.30, 0.55)", -2000, 500, true },
						{ "동쪽 바다 (0.90, 0.40)", 4000, -1000, true },
						{ "소형 섬 IslandNE 안 (0.90, 0.20)", 4000, -3000, false },
						{ "중형 섬 IslandE 안 (0.92, 0.62)", 4200, 1200, false },
						{ "소형 섬 IslandSE 안 (0.85, 0.95)", 3500, 4500, false },
						{ "서쪽 육지 (0.10, 0.70)", -4000, 2000, false },
					}
					for _, case in cases do
						expect({ case[1], agree(grid, mask, case[2], case[3]) }).toEqual({ case[1], case[4] })
					end
				end
			)

			t.test(
				"항행 가능 비트 수 = 격자에서 Sea·RiverNavigable 인 셀 수, 격자 크기·원점·셀 크기도 그대로",
				function()
					local grid, mask = gridFor("coarse")
					local expected = 0
					for index = 1, #grid.Class do
						local class = string.byte(grid.Class, index)
						if class == NAV_CLASSES[1] or class == NAV_CLASSES[2] then
							expected += 1
						end
					end
					local count = 0
					for index = 1, #mask.Bits do
						local byte = string.byte(mask.Bits, index)
						while byte > 0 do
							count += byte % 2
							byte = byte // 2
						end
					end
					expect(count).toBe(expected)
					expect(mask.Cols).toBe(grid.Cols)
					expect(mask.Rows).toBe(grid.Rows)
					expect(mask.OriginX).toBe(grid.OriginX)
					expect(mask.OriginZ).toBe(grid.OriginZ)
					expect(mask.CellSize).toBe(grid.CellSize)
				end
			)
		end
	)

	t.describe("더 촘촘한 실제 격자(셀 50 studs: 좁은 지류가 나타남)에서도 일치", function()
		t.test(
			"모든 셀 중심·셀 경계(±ε)·맵 밖에서 같은 결과, 항행 불가 강(RiverNarrow)도 불가로 일치",
			function()
				local grid, mask = gridFor("medium", 50)
				local narrow = 0
				for index = 1, #grid.Class do
					if string.byte(grid.Class, index) == MapKinds.WaterClass.RiverNarrow then
						narrow += 1
					end
				end
				local navigableCells, totalCells = compareAll(grid, mask)
				compareOutside(grid, mask)
				expect(navigableCells).toBeGreaterThan(0)
				expect(navigableCells).toBeLessThan(totalCells)
				expect(narrow).toBeGreaterThan(0) -- 기준 폭 미만 강이 시험에 들어 있다
			end
		)

		t.test("RiverNarrow·Land 셀의 중심은 모두 항행 불가", function()
			local grid, mask = gridFor("medium", 50)
			local checked = 0
			for row = 0, grid.Rows - 1 do
				for col = 0, grid.Cols - 1 do
					local class = string.byte(grid.Class, row * grid.Cols + col + 1)
					if class == MapKinds.WaterClass.RiverNarrow or class == MapKinds.WaterClass.Land then
						local x = grid.OriginX + (col + 0.5) * grid.CellSize
						local z = grid.OriginZ + (row + 0.5) * grid.CellSize
						expect(NavPack.isNavigable(mask, x, z)).toBe(false)
						checked += 1
					end
				end
			end
			expect(checked).toBeGreaterThan(0)
		end)
	end)

	t.describe(
		"기준 폭 경계(직선 시험 강): 폭 = NavMinWidth 는 항행 가능, 바로 미만은 불가 — 압축해도 같다",
		function()
			local function miniGrid(width, navMin)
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
				return Kit.NavMask.build(cfg, Kit.Coast.build(cfg), Kit.River.build(cfg), nil, Kit.Coast)
			end

			t.test(
				"강 폭 40(기준 40): 항행 가능, 폭 39.9: 불가 — 서버와 클라이언트 질의가 같다",
				function()
					for _, case in { { width = 40, navigable = true }, { width = 39.9, navigable = false } } do
						local grid = miniGrid(case.width, 40)
						local mask = NavPack.decode(NavPack.encode(grid, NAV_CLASSES))
						local riverX, riverZ = -200 + 0.4 * 400, 0 -- 강 중심선 위(z = 0.5 → 0)
						expect(agree(grid, mask, riverX, riverZ)).toBe(case.navigable)
						compareAll(grid, mask)
					end
				end
			)
		end
	)

	t.describe("기본 설정 전체 래스터(셀 20 studs, 500 × 500)", function()
		t.test("압축 크기는 전송 상한 안이고 모든 셀 중심에서 서버 판정과 일치", function()
			local cfg = TestConfig.default()
			local grid = Kit.NavMask.build(cfg, Kit.Coast.build(cfg), Kit.River.build(cfg), nil, Kit.Coast)
			local packed = NavPack.encode(grid, NAV_CLASSES)
			expect(#packed.Data).toBe(math.ceil(NavPack.byteCount(grid.Cols, grid.Rows) / 3) * 4)
			expect(#packed.Data).toBeLessThan(Ship.NavMaskNet.MaxPayloadChars)
			local mask = NavPack.decode(packed, Ship.NavMaskNet.MaxPayloadChars)
			for row = 0, grid.Rows - 1 do
				for col = 0, grid.Cols - 1 do
					agree(
						grid,
						mask,
						grid.OriginX + (col + 0.5) * grid.CellSize,
						grid.OriginZ + (row + 0.5) * grid.CellSize
					)
				end
			end
		end)
	end)
end
