--!nonstrict
-- 3a단계 geo: Coast(해안선 꺾은선·바다 판정·부호 거리·바다 깊이). 계약: docs/stages/stage-3a.md §3.3, 결정 D-056.
-- 사양: "동쪽 바다: 해안선 x≈0.77, 남쪽(z>0.85)에서 해안이 동쪽으로 휘어 x≈0.98까지."
return function(t)
	local Coast = t.load("shared/Logic/Coast")
	local Map = t.load("shared/Config/Map")
	local TestConfig = require("../../support/MapTestConfig")
	local expect = t.expect

	local data = Coast.build(Map)
	local SIZE = Map.Size

	-- 정규화 z → 월드 z
	local function wz(nz)
		return (nz - 0.5) * SIZE
	end

	local function copyConfig()
		return TestConfig.withSeed(Map, Map.Seed) -- 깊은 복사본
	end

	t.describe("Coast.build: 설정의 정규화 제어점 → 월드 꺾은선", function()
		t.test(
			"제어점이 월드 좌표(round2)로 바뀌고 z 오름차순, 맵을 남북으로 가로지른다",
			function()
				expect(data.Points).toEqual({
					{ x = 2700, z = -5000 },
					{ x = 2700, z = 3500 },
					{ x = 3000, z = 3700 },
					{ x = 3600, z = 3900 },
					{ x = 4300, z = 4100 },
					{ x = 4800, z = 4300 },
					{ x = 4800, z = 5000 },
				})
				expect(data.SeaDepth).toBe(Map.Coast.SeaDepth)
				expect(data.ShoreRampWidth).toBe(Map.Coast.ShoreRampWidth)
				expect(data.Points[1].z).toBe(-SIZE / 2)
				expect(data.Points[#data.Points].z).toBe(SIZE / 2)
			end
		)

		t.test("입력 설정을 고치지 않고, 같은 입력이면 같은 결과", function()
			local cfg = copyConfig()
			local built = Coast.build(cfg)
			expect(cfg).toEqual(Map)
			expect(Coast.build(cfg)).toEqual(built)
		end)

		t.test("오류: z 가 오름차순이 아니거나 같은 z 가 겹치면", function()
			local cfg = copyConfig()
			cfg.Coast.Points[3], cfg.Coast.Points[4] = cfg.Coast.Points[4], cfg.Coast.Points[3]
			expect(function()
				Coast.build(cfg)
			end).toThrow("오름차순")
			cfg = copyConfig()
			cfg.Coast.Points[3].Z = cfg.Coast.Points[2].Z
			expect(function()
				Coast.build(cfg)
			end).toThrow("오름차순")
		end)

		t.test(
			"오류: 맵을 가로지르지 않거나 점이 2개 미만이거나 깊이·램프가 0 이하면",
			function()
				local cfg = copyConfig()
				cfg.Coast.Points[#cfg.Coast.Points].Z = 0.99
				expect(function()
					Coast.build(cfg)
				end).toThrow("가로질러")
				cfg = copyConfig()
				cfg.Coast.Points[1].Z = 0.1
				expect(function()
					Coast.build(cfg)
				end).toThrow("가로질러")
				cfg = copyConfig()
				cfg.Coast.Points = { { X = 0.5, Z = 0 } }
				expect(function()
					Coast.build(cfg)
				end).toThrow("2개 이상")
				cfg = copyConfig()
				cfg.Coast.SeaDepth = 0
				expect(function()
					Coast.build(cfg)
				end).toThrow("SeaDepth")
				cfg = copyConfig()
				cfg.Coast.ShoreRampWidth = 0
				expect(function()
					Coast.build(cfg)
				end).toThrow("ShoreRampWidth")
				cfg = copyConfig()
				cfg.Coast = nil
				expect(function()
					Coast.build(cfg)
				end).toThrow("Coast")
			end
		)
	end)

	t.describe("해안선 x≈0.77, 남쪽(z>0.85)에서 동쪽으로 휘어 x≈0.98 까지 — shoreX", function()
		t.test("z ≤ 0.85 구간은 x = 0.77(월드 2700) 로 곧게 내려온다", function()
			for _, nz in { 0, 0.1, 0.39, 0.445, 0.5, 0.77, 0.85 } do
				expect(Coast.shoreX(data, wz(nz))).toBeNear(0.27 * SIZE, 1e-6)
			end
		end)

		t.test("z > 0.85 에서 동쪽으로 휘어 z=1 에서 x = 0.98(월드 4800)", function()
			expect(Coast.shoreX(data, wz(0.86))).toBeGreaterThan(2700)
			expect(Coast.shoreX(data, wz(1))).toBeNear(0.48 * SIZE, 1e-6)
			expect(Coast.shoreX(data, wz(0.93))).toBeNear(0.48 * SIZE, 1e-6)
			expect(Coast.shoreX(data, wz(0.97))).toBeNear(0.48 * SIZE, 1e-6)
		end)

		t.test("제어점 사이는 선형 보간(모든 꺾임 구간의 표본)", function()
			local samples = {
				{ 3500, 2700 },
				{ 3600, 2850 },
				{ 3700, 3000 },
				{ 3800, 3300 },
				{ 3900, 3600 },
				{ 4000, 3950 },
				{ 4100, 4300 },
				{ 4200, 4550 },
				{ 4300, 4800 },
			}
			for _, s in samples do
				expect(Coast.shoreX(data, s[1])).toBeNear(s[2], 1e-9)
			end
		end)

		t.test(
			"범위 밖 z 는 끝값으로 제한되고, 남쪽으로 갈수록 해안은 줄지 않는다",
			function()
				expect(Coast.shoreX(data, -99999)).toBe(2700)
				expect(Coast.shoreX(data, 99999)).toBe(4800)
				local previous = -math.huge
				for z = -5000, 5000, 50 do
					local x = Coast.shoreX(data, z)
					expect(x).toBeGreaterThanOrEqual(previous)
					previous = x
				end
			end
		)
	end)

	t.describe("isSea / signedDistance: 바다는 해안선의 동쪽(x > shoreX)", function()
		t.test("해안선 위는 바다가 아니고 0, 동쪽은 바다, 서쪽은 육지", function()
			expect(Coast.isSea(data, 2700, 0)).toBe(false)
			expect(Coast.signedDistance(data, 2700, 0)).toBe(0)
			expect(Coast.isSea(data, 2700.01, 0)).toBe(true)
			expect(Coast.isSea(data, 2699.99, 0)).toBe(false)
			expect(Coast.isSea(data, 5000, -5000)).toBe(true)
			expect(Coast.isSea(data, -5000, 0)).toBe(false)
		end)

		t.test("남쪽에서 휜 해안: 같은 x 라도 z 에 따라 육지·바다가 갈린다", function()
			expect(Coast.isSea(data, 3500, 0)).toBe(true) -- 북쪽에서는 이미 바다
			expect(Coast.isSea(data, 3500, 4000)).toBe(false) -- 남쪽 휜 구간에서는 아직 육지(해안 3950)
			expect(Coast.isSea(data, 3960, 4000)).toBe(true)
			expect(Coast.isSea(data, 4700, 4800)).toBe(false) -- 남동 끝 육지(해안 4800)
			expect(Coast.isSea(data, 4801, 4800)).toBe(true)
		end)

		t.test("부호 있는 거리: 바다 +, 육지 -, 수직 구간에서는 x 차이와 같다", function()
			expect(Coast.signedDistance(data, 2800, 0)).toBeNear(100, 1e-9)
			expect(Coast.signedDistance(data, 2600, 0)).toBeNear(-100, 1e-9)
			expect(Coast.distanceToShore(data, 2600, 0)).toBeNear(100, 1e-9)
			expect(Coast.signedDistance(data, 4900, 4700)).toBeNear(100, 1e-9)
		end)

		t.test("꺾임 부근은 꺾은선까지 수직 거리(수평 거리보다 짧다)", function()
			-- 구간 (2700,3500)→(3000,3700): 방향 (300,200), 길이 360.555
			local expected = 100 * 200 / math.sqrt(300 * 300 + 200 * 200)
			expect(Coast.signedDistance(data, 2800, 3500)).toBeNear(expected, 1e-6)
			expect(Coast.signedDistance(data, 2800, 3500)).toBeLessThan(100)
			-- 꼭짓점 바깥에서는 꼭짓점까지 거리
			expect(Coast.distanceToShore(data, 2700, -5100)).toBeNear(100, 1e-9)
		end)

		t.test("격자 표본 전체에서 isSea 와 부호 거리의 부호가 항상 일치한다", function()
			for x = -4999, 5000, 400 do
				for z = -4999, 5000, 400 do
					local signed = Coast.signedDistance(data, x, z)
					expect(Coast.distanceToShore(data, x, z)).toBeNear(math.abs(signed), 1e-9)
					if Coast.isSea(data, x, z) then
						expect(signed).toBeGreaterThan(0)
					else
						expect(signed).toBeLessThanOrEqual(0)
					end
				end
			end
		end)
	end)

	t.describe("depthAt: 육지 0, 바다는 해안에서 ShoreRampWidth 만에 SeaDepth 까지 선형", function()
		t.test("육지(해안선 위 포함)는 0", function()
			expect(Coast.depthAt(data, -3000, 100)).toBe(0)
			expect(Coast.depthAt(data, 2700, 0)).toBe(0)
		end)

		t.test("램프 구간은 선형, 램프 밖은 SeaDepth 로 고정", function()
			local ramp, depth = Map.Coast.ShoreRampWidth, Map.Coast.SeaDepth
			expect(Coast.depthAt(data, 2700 + ramp / 2, 0)).toBeNear(depth / 2, 1e-9)
			expect(Coast.depthAt(data, 2700 + ramp / 4, 0)).toBeNear(depth / 4, 1e-9)
			expect(Coast.depthAt(data, 2700 + ramp, 0)).toBeNear(depth, 1e-9)
			expect(Coast.depthAt(data, 2700 + ramp * 3, 0)).toBe(depth)
		end)

		t.test(
			"해안 바로 옆 바다도 0 보다 크고, 바다 표본은 모두 (0, SeaDepth] 이며 육지는 0",
			function()
				expect(Coast.depthAt(data, 2700.01, 0)).toBeGreaterThan(0)
				for x = -4999, 5000, 400 do
					for z = -4999, 5000, 400 do
						local depth = Coast.depthAt(data, x, z)
						if Coast.isSea(data, x, z) then
							expect(depth).toBeGreaterThan(0)
							expect(depth).toBeLessThanOrEqual(Map.Coast.SeaDepth)
						else
							expect(depth).toBe(0)
						end
					end
				end
			end
		)
	end)
end
