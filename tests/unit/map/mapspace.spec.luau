--!nonstrict
-- 3a단계 geo: MapSpace(좌표 변환·Yaw·격자 인덱스). 계약: docs/stages/stage-3a.md §3.1, 결정 D-054.
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapSpace = t.load("shared/Logic/MapSpace")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local expect = t.expect

	t.describe("round2: 월드 좌표는 소수 2자리 반올림", function()
		t.test("0.5(소수 셋째 자리) 는 올림, 음수도 +방향으로 올린다", function()
			local cases = {
				{ 1.234, 1.23 },
				{ 1.236, 1.24 },
				{ 0.125, 0.13 }, -- 정확히 0.5 경계(이진 표현이 정확한 값)
				{ -0.125, -0.12 },
				{ -1.234, -1.23 },
				{ 0, 0 },
				{ 2700, 2700 },
			}
			for _, case in cases do
				expect(MapSpace.round2(case[1])).toBeNear(case[2], 1e-9)
			end
		end)

		t.test("-0 은 0 으로 만든다(해시·문자열 형식의 결정성)", function()
			expect(1 / MapSpace.round2(-0.001)).toBe(math.huge)
			expect(1 / MapSpace.round2(-0.0)).toBe(math.huge)
		end)
	end)

	t.describe("좌표 0~1 ↔ 월드(맵 중심이 원점, +X 동, +Z 남)", function()
		t.test(
			"정규화 (0.5, 0.5) 는 월드 원점, (0, 0) 은 북서 모서리, (1, 1) 은 남동 모서리",
			function()
				local x, z = MapSpace.toWorld(10000, 0.5, 0.5)
				expect(x).toBe(0)
				expect(z).toBe(0)
				x, z = MapSpace.toWorld(10000, 0, 0)
				expect(x).toBe(-5000)
				expect(z).toBe(-5000)
				x, z = MapSpace.toWorld(10000, 1, 1)
				expect(x).toBe(5000)
				expect(z).toBe(5000)
			end
		)

		t.test(
			"동쪽 바다 x ≥ 0.80 은 월드 x 3000, 사양 좌표 북부 기지 (0.50, 0.07) 는 (0, -4300)",
			function()
				local x, z = MapSpace.toWorld(Map.Size, 0.8, 0.5)
				expect(x).toBe(3000)
				expect(z).toBe(0)
				x, z = MapSpace.toWorld(Map.Size, 0.5, 0.07)
				expect(x).toBe(0)
				expect(z).toBe(-4300)
				-- 남쪽 바다 z ≥ 0.88 은 월드 z 3800
				x, z = MapSpace.toWorld(Map.Size, 0.42, 0.88)
				expect(x).toBe(-800)
				expect(z).toBe(3800)
			end
		)

		t.test("toWorld 는 소수 2자리로 반올림하고 toNorm 은 반올림하지 않는 역함수", function()
			local x, z = MapSpace.toWorld(10000, 0.123456, 0.987654)
			expect(x).toBe(-3765.44)
			expect(z).toBe(4876.54)
			local nx, nz = MapSpace.toNorm(10000, 3000, -4300)
			expect(nx).toBeNear(0.8, 1e-12)
			expect(nz).toBeNear(0.07, 1e-12)
			for _, nxz in { { 0.02, 0.08 }, { 0.37, 0.39 }, { 0.98, 1 } } do
				local wx, wz = MapSpace.toWorld(10000, nxz[1], nxz[2])
				local bx, bz = MapSpace.toNorm(10000, wx, wz)
				expect(bx).toBeNear(nxz[1], 1e-9)
				expect(bz).toBeNear(nxz[2], 1e-9)
			end
		end)

		t.test(
			"normRectToWorld 는 Config 사각형(정규화)을 월드 사각형으로 바꾼다 — 항구 대도시 북쪽 둑, 내해 대도시 서쪽 둑",
			function()
				local function zoneOf(id)
					for _, candidate in Map.Cities.Zones do
						if candidate.Id == id then
							return candidate
						end
					end
					error("구역이 없다: " .. id)
				end
				-- HarborNorth = (0.62, 0.16) ~ (0.80, 0.275), InnerWest = (0.38, 0.59) ~ (0.45, 0.66)
				expect(MapSpace.normRectToWorld(Map.Size, zoneOf("HarborNorth"))).toEqual({
					x0 = 1200,
					z0 = -3400,
					x1 = 3000,
					z1 = -2250,
				})
				expect(MapSpace.normRectToWorld(Map.Size, zoneOf("InnerWest"))).toEqual({
					x0 = -1200,
					z0 = 900,
					x1 = -500,
					z1 = 1600,
				})
			end
		)
	end)

	t.describe("Yaw: CFrame.Angles(0, rad(Yaw), 0) 와 같다(지도에서 반시계 +)", function()
		t.test("Yaw 0/90/180/270 은 정확한 값(부동소수점 오차 없음)", function()
			-- 로컬 +X(동)는 Yaw=90 이면 월드 -Z(북)로 간다
			local cases = {
				{ 0, 10, 0, 10, 0 },
				{ 90, 10, 0, 0, -10 },
				{ 180, 10, 0, -10, 0 },
				{ 270, 10, 0, 0, 10 },
				{ 90, 0, 10, 10, 0 }, -- 로컬 +Z(남)는 Yaw=90 에서 월드 +X(동)
				{ -90, 10, 0, 0, 10 }, -- 음수·360 초과 Yaw 도 같은 방향
				{ 450, 10, 0, 0, -10 },
			}
			for _, case in cases do
				local x, z = MapSpace.rotate(case[1], case[2], case[3])
				expect(x).toBe(case[4])
				expect(z).toBe(case[5] == 0 and 0 or case[5])
			end
		end)

		t.test("Yaw 45 는 길이를 보존하고 +X 를 북동쪽(−Z 쪽)으로 돌린다", function()
			local x, z = MapSpace.rotate(45, 10, 0)
			expect(x).toBeNear(10 * math.sqrt(0.5), 1e-9)
			expect(z).toBeNear(-10 * math.sqrt(0.5), 1e-9)
		end)

		t.test("localToWorld 는 기준점에 회전한 오프셋을 더해 round2 한다", function()
			local p = MapSpace.localToWorld({ x = 100, z = 200 }, 90, 10, 0)
			expect(p).toEqual({ x = 100, z = 190 })
			p = MapSpace.localToWorld({ x = 100.005, z = -0.001 }, 0, 0.123, 0)
			expect(p.x).toBe(100.13)
			expect(p.z).toBe(0)
			expect(1 / p.z).toBe(math.huge) -- -0 이 아니다
		end)
	end)

	t.describe(
		"래스터 격자 인덱스(행은 북→남, 열은 서→동, 문자열 인덱스 = row·Cols + col + 1)",
		function()
			local grid = MapSpace.newGrid(10000, 20)

			t.test("newGrid: 맵 전체를 cellSize 로 나눈다(Cols = Rows = ceil(size/cellSize))", function()
				expect(grid).toEqual({ OriginX = -5000, OriginZ = -5000, CellSize = 20, Cols = 500, Rows = 500 })
				expect(MapSpace.newGrid(1000, 300).Cols).toBe(4)
			end)

			t.test("newGrid: size·cellSize 가 0 이하면 오류", function()
				expect(function()
					MapSpace.newGrid(0, 20)
				end).toThrow("size")
				expect(function()
					MapSpace.newGrid(100, 0)
				end).toThrow("cellSize")
				expect(function()
					MapSpace.newGrid(100, -5)
				end).toThrow("cellSize")
			end)

			t.test(
				"cellIndex: 북서 모서리 = 1, 남동 끝 셀 = Cols·Rows, 같은 행은 +1 씩, 다음 행은 +Cols",
				function()
					expect(MapSpace.cellIndex(grid, -5000, -5000)).toBe(1)
					expect(MapSpace.cellIndex(grid, 4999.99, 4999.99)).toBe(250000)
					expect(MapSpace.cellIndex(grid, -4979, -5000)).toBe(2)
					expect(MapSpace.cellIndex(grid, -5000, -4979)).toBe(501)
					expect(MapSpace.cellIndex(grid, 0, 0)).toBe(250 * 500 + 250 + 1)
				end
			)

			t.test("cellIndex: 셀 경계는 오른쪽·아래 셀에 속하고, 격자 밖·NaN 은 nil", function()
				expect(MapSpace.cellIndex(grid, -4980, -5000)).toBe(2)
				expect(MapSpace.cellIndex(grid, -4980.0001, -5000)).toBe(1)
				expect(MapSpace.cellIndex(grid, 5000, 0)).toBeNil()
				expect(MapSpace.cellIndex(grid, 0, 5000)).toBeNil()
				expect(MapSpace.cellIndex(grid, -5000.01, 0)).toBeNil()
				expect(MapSpace.cellIndex(grid, 0, -5000.01)).toBeNil()
				expect(MapSpace.cellIndex(grid, 0 / 0, 0)).toBeNil()
			end)

			t.test(
				"cellCenter: 셀 중심(round2 하지 않음)이고 cellIndex 로 되돌리면 같은 셀",
				function()
					local x, z = MapSpace.cellCenter(grid, 0, 0)
					expect(x).toBe(-4990)
					expect(z).toBe(-4990)
					for _, cell in { { 0, 0 }, { 499, 499 }, { 37, 412 }, { 250, 3 } } do
						local cx, cz = MapSpace.cellCenter(grid, cell[1], cell[2])
						expect(MapSpace.cellIndex(grid, cx, cz)).toBe(cell[2] * 500 + cell[1] + 1)
					end
				end
			)
		end
	)
end
