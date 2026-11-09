--!nonstrict
-- 3a단계 geo: River(중심선·폭 보간·질의·깊이). 계약: docs/stages/stage-3a.md §3.3, 결정 D-056.
-- 사양: "큰 강: 북서 (0.02,0.08)에서 남동쪽 (0.37,0.39)까지, 거기서 동쪽으로 바다(0.77, z 0.39~0.50)로 흐른다.
--        하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다. (0.35,0.45) 근처에서 남쪽 지류가 (0.38,0.70)까지 이어지고, 지류는 좁다."
return function(t)
	local River = t.load("shared/Logic/River")
	local Map = t.load("shared/Config/Map")
	local TestConfig = require("../../support/MapTestConfig")
	local expect = t.expect

	local SIZE = Map.Size
	local rivers = River.build(Map)
	local main, tributary = rivers[1], rivers[2]

	local function world(nx, nz)
		return (nx - 0.5) * SIZE, (nz - 0.5) * SIZE
	end

	local function copyConfig()
		return TestConfig.withSeed(Map, Map.Seed)
	end

	-- 직선 시험 강: 가로(z=0)로 x -400 → 400, 폭 10 → 50. 깊이 = clamp(폭*0.1, 2, 10) → 2, 5
	local function miniConfig(order)
		return {
			Size = 1000,
			Rivers = {
				Order = order or { "A" },
				DepthPerWidth = 0.1,
				MinDepth = 2,
				MaxDepth = 10,
				A = { Kind = "Main", Points = { { X = 0.1, Z = 0.5, Width = 10 }, { X = 0.9, Z = 0.5, Width = 50 } } },
				-- B: 세로(x=0)로 z -400 → 400, 폭 20 고정. A 와 (0,0) 에서 교차하고 그 지점 폭은 A 가 30 이라 A 가 넓다
				B = {
					Kind = "Tributary",
					Points = { { X = 0.5, Z = 0.1, Width = 20 }, { X = 0.5, Z = 0.9, Width = 20 } },
				},
				-- C: A 와 같은 폭을 가진 세로 강(폭 30 고정) — 교차점에서 폭이 같아 동률이 된다
				C = {
					Kind = "Tributary",
					Points = { { X = 0.5, Z = 0.1, Width = 30 }, { X = 0.5, Z = 0.9, Width = 30 } },
				},
			},
		}
	end

	t.describe("River.build: 설정 → RiverData 목록(Order 순서)", function()
		t.test("본류·지류가 Order 순서로 만들어지고 Id·Kind 가 설정과 같다", function()
			expect(#rivers).toBe(2)
			expect(main.Id).toBe("Main")
			expect(main.Kind).toBe("Main")
			expect(tributary.Id).toBe("Tributary")
			expect(tributary.Kind).toBe("Tributary")
		end)

		t.test("Order 를 바꾸면 출력 순서도 따라간다(키 이름순이 아니다)", function()
			local cfg = copyConfig()
			cfg.Rivers.Order = { "Tributary", "Main" }
			local built = River.build(cfg)
			expect(built[1].Id).toBe("Tributary")
			expect(built[2].Id).toBe("Main")
		end)

		t.test(
			"큰 강은 북서 (0.02,0.08) 에서 시작해 남동쪽 (0.37,0.39) 를 지나 동쪽으로 흐른다",
			function()
				local sx, sz = world(0.02, 0.08)
				expect(main.Points[1].x).toBeNear(sx, 0.005)
				expect(main.Points[1].z).toBeNear(sz, 0.005)
				local found = false
				local tx, tz = world(0.37, 0.39)
				for _, p in main.Points do
					if math.abs(p.x - tx) < 0.01 and math.abs(p.z - tz) < 0.01 then
						found = true
					end
				end
				expect(found).toBe(true)
				-- 모든 점이 서→동으로 진행(동쪽으로 흐른다)
				for i = 2, #main.Points do
					expect(main.Points[i].x).toBeGreaterThan(main.Points[i - 1].x)
				end
			end
		)

		t.test("하구는 바다(x 0.77)에 닿고, 하구 폭이 z 0.39~0.50 을 덮는다", function()
			local last = main.Points[#main.Points]
			local mouthX = world(0.77, 0)
			expect(last.x).toBeNear(mouthX, 0.005)
			local _, z039 = world(0, 0.39)
			local _, z050 = world(0, 0.5)
			expect(last.z - last.w / 2).toBeNear(z039, 0.5)
			expect(last.z + last.w / 2).toBeNear(z050, 0.5)
			expect(last.w).toBeNear(0.11 * SIZE, 1e-9)
		end)

		t.test(
			"하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다(폭이 하류로 줄지 않는다)",
			function()
				for i = 2, #main.Points do
					expect(main.Points[i].w).toBeGreaterThanOrEqual(main.Points[i - 1].w)
				end
				expect(main.Points[1].w).toBeLessThan(main.Points[#main.Points].w)
				local widest = 0
				for _, river in rivers do
					for _, p in river.Points do
						widest = math.max(widest, p.w)
					end
				end
				expect(main.Points[#main.Points].w).toBe(widest)
			end
		)

		t.test(
			"남쪽 지류는 (0.35,0.45) 근처를 지나 (0.38,0.70) 에서 끝나고, 본류에서 시작한다",
			function()
				local nearX, nearZ = world(0.35, 0.45)
				local closest = math.huge
				for _, p in tributary.Points do
					closest = math.min(closest, math.sqrt((p.x - nearX) ^ 2 + (p.z - nearZ) ^ 2))
				end
				expect(closest).toBeLessThan(0.02 * SIZE) -- "근처"
				local ex, ez = world(0.38, 0.7)
				local last = tributary.Points[#tributary.Points]
				expect(last.x).toBeNear(ex, 0.005)
				expect(last.z).toBeNear(ez, 0.005)
				local first = tributary.Points[1]
				local hit = River.query({ main }, first.x, first.z)
				expect(hit.Inside).toBe(true) -- 합류점은 본류 안
				expect(last.z).toBeGreaterThan(first.z) -- 남쪽으로
			end
		)

		t.test(
			"지류는 좁다: 모든 점의 폭이 항행 기준 폭 미만이고 본류 하류보다 훨씬 좁다",
			function()
				for _, p in tributary.Points do
					expect(p.w).toBeLessThan(Map.NavMinWidth)
					expect(p.w).toBeLessThan(main.Points[#main.Points].w / 10)
				end
			end
		)

		t.test("Length 는 중심선 길이(round2), 점 깊이는 clamp(폭·DepthPerWidth, Min, Max)", function()
			for _, river in rivers do
				local total = 0
				for i = 1, #river.Points - 1 do
					local a, b = river.Points[i], river.Points[i + 1]
					total += math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
				end
				expect(river.Length).toBeNear(total, 0.005)
				for _, p in river.Points do
					local expected =
						math.clamp(p.w * Map.Rivers.DepthPerWidth, Map.Rivers.MinDepth, Map.Rivers.MaxDepth)
					expect(p.depth).toBeNear(expected, 0.005)
				end
			end
		end)

		t.test("입력 설정을 고치지 않는다", function()
			local cfg = copyConfig()
			River.build(cfg)
			expect(cfg).toEqual(Map)
		end)

		t.test("오류: Order 에 정의가 없는 강·점 2개 미만·폭 0 이하·길이 0", function()
			local cfg = copyConfig()
			cfg.Rivers.Order = { "Main", "Ghost" }
			expect(function()
				River.build(cfg)
			end).toThrow("Ghost")
			cfg = copyConfig()
			cfg.Rivers.Tributary.Points = { cfg.Rivers.Tributary.Points[1] }
			expect(function()
				River.build(cfg)
			end).toThrow("2개 이상")
			cfg = copyConfig()
			cfg.Rivers.Main.Points[2].Width = 0
			expect(function()
				River.build(cfg)
			end).toThrow("Width")
			cfg = copyConfig()
			cfg.Rivers.Tributary.Points = { { X = 0.3, Z = 0.3, Width = 10 }, { X = 0.3, Z = 0.3, Width = 10 } }
			expect(function()
				River.build(cfg)
			end).toThrow("길이가 0")
			cfg = copyConfig()
			cfg.Rivers = nil
			expect(function()
				River.build(cfg)
			end).toThrow("Rivers")
		end)
	end)

	t.describe("widthAt: 호 길이 선형 보간", function()
		local mini = River.build(miniConfig())[1]

		t.test("t=0 은 시작 폭, t=1 은 끝 폭, 범위 밖 t 는 제한, 가운데는 평균", function()
			expect(River.widthAt(mini, 0)).toBeNear(10, 1e-9)
			expect(River.widthAt(mini, 0.5)).toBeNear(30, 1e-9)
			expect(River.widthAt(mini, 1)).toBeNear(50, 1e-9)
			expect(River.widthAt(mini, -1)).toBeNear(10, 1e-9)
			expect(River.widthAt(mini, 7)).toBeNear(50, 1e-9)
		end)

		t.test(
			"꺾인 강: 각 꼭짓점의 호 길이 비율에서 그 점의 폭이 나오고 본류는 단조 증가, 지류는 단조 감소",
			function()
				local cum = 0
				local points = main.Points
				local lengths = {}
				local total = 0
				for i = 1, #points - 1 do
					lengths[i] = math.sqrt((points[i + 1].x - points[i].x) ^ 2 + (points[i + 1].z - points[i].z) ^ 2)
					total += lengths[i]
				end
				for i = 1, #points do
					expect(River.widthAt(main, cum / total)).toBeNear(points[i].w, 1e-6)
					cum += lengths[i] or 0
				end
				local previous = -math.huge
				local previousTrib = math.huge
				for i = 0, 200 do
					local w = River.widthAt(main, i / 200)
					expect(w).toBeGreaterThanOrEqual(previous - 1e-9)
					previous = w
					local wt = River.widthAt(tributary, i / 200)
					expect(wt).toBeLessThanOrEqual(previousTrib + 1e-9)
					previousTrib = wt
				end
			end
		)
	end)

	t.describe("query: 중심선까지 거리·폭·위치·Inside", function()
		t.test("중심선 위의 점은 Inside, 거리 0, 폭은 그 지점의 폭", function()
			local p = main.Points[3]
			local hit = River.query(rivers, p.x, p.z)
			expect(hit.RiverId).toBe("Main")
			expect(hit.Inside).toBe(true)
			expect(hit.Distance).toBeNear(0, 1e-9)
			expect(hit.Width).toBeNear(p.w, 1e-9)
			expect(River.isRiver(rivers, p.x, p.z)).toBe(true)
		end)

		t.test("강 폭의 절반(반폭)까지는 안, 그 밖은 밖 — 경계는 안에 포함", function()
			-- 선분 2 (-3800,-3200)→(-2800,-2200) 의 한가운데: 폭 (70+110)/2 = 90, 반폭 45. 진행 방향 (1,1)/√2 에 수직인 쪽으로 이동
			local mx, mz = -3300, -2700
			local s = math.sqrt(0.5)
			local inside = River.query(rivers, mx + 44.9 * s, mz - 44.9 * s)
			expect(inside.Inside).toBe(true)
			expect(inside.Width).toBeNear(90, 1e-6)
			expect(inside.Distance).toBeNear(44.9, 1e-6)
			local outside = River.query(rivers, mx + 45.1 * s, mz - 45.1 * s)
			expect(outside.Inside).toBe(false)
			expect(outside.Distance).toBeNear(45.1, 1e-6)
			expect(River.isRiver(rivers, mx + 45.1 * s, mz - 45.1 * s)).toBe(false)
			-- 정확히 반폭(직선 시험 강: 폭 30, 거리 15)
			local mini = River.build(miniConfig())
			expect(River.query(mini, 0, 15).Inside).toBe(true)
			expect(River.query(mini, 0, 15.001).Inside).toBe(false)
		end)

		t.test(
			"강에서 먼 점도 Hit(가장 가까운 강, Inside=false)을 돌려주고, 강이 없으면 nil",
			function()
				local hit = River.query(rivers, 4000, 4000)
				expect(hit.Inside).toBe(false)
				expect(hit.Distance).toBeGreaterThan(1000)
				expect(River.query({}, 0, 0)).toBeNil()
				expect(River.isRiver({}, 0, 0)).toBe(false)
			end
		)

		t.test("T: 시작점 0, 끝점 1, 가운데 점은 0~1 사이에서 상류→하류로 증가", function()
			local first, last = main.Points[1], main.Points[#main.Points]
			expect(River.query({ main }, first.x, first.z).T).toBeNear(0, 1e-9)
			expect(River.query({ main }, last.x, last.z).T).toBeNear(1, 1e-9)
			expect(River.query({ main }, last.x + 500, last.z).T).toBeNear(1, 1e-9) -- 끝 너머는 1 로 제한
			local previous = -1
			for i = 1, #main.Points do
				local p = main.Points[i]
				local tt = River.query({ main }, p.x, p.z).T
				expect(tt).toBeGreaterThan(previous)
				previous = tt
			end
		end)

		t.test(
			"강이 겹치면 폭이 가장 넓은 쪽: 합류점 부근은 본류, 지류 한가운데는 지류",
			function()
				local first = tributary.Points[1] -- 합류점: 본류 안이기도 하고 지류 안이기도 하다
				expect(River.query(rivers, first.x, first.z).RiverId).toBe("Main")
				expect(River.query({ tributary, main }, first.x, first.z).RiverId).toBe("Main") -- 목록 순서와 무관
				local mid = tributary.Points[3]
				local hit = River.query(rivers, mid.x, mid.z)
				expect(hit.RiverId).toBe("Tributary")
				expect(hit.Inside).toBe(true)
			end
		)

		t.test("폭이 같으면 목록(Order)에서 앞쪽 강", function()
			local ab = River.build(miniConfig({ "A", "C" }))
			expect(River.query(ab, 0, 0).RiverId).toBe("A") -- A 폭 30, C 폭 30(동률)
			local ba = River.build(miniConfig({ "C", "A" }))
			expect(River.query(ba, 0, 0).RiverId).toBe("C")
			local widerFirst = River.build(miniConfig({ "B", "A" })) -- B 폭 20 < A 폭 30: 순서가 앞서도 넓은 쪽(A)
			expect(River.query(widerFirst, 0, 0).RiverId).toBe("A")
		end)
	end)

	t.describe("depthAt: 포물선(가운데가 깊고 둑 쪽으로 얕아짐), 강 밖 0", function()
		local mini = River.build(miniConfig())

		t.test(
			"가운데 깊이 = 그 지점 보간 깊이, 반폭의 절반에서 75%, 둑에서 0(minDepth 를 주면 그 값)",
			function()
				-- x=0: 폭 30, 점 깊이 2 → 5 의 보간 3.5
				expect(River.depthAt(mini, 0, 0)).toBeNear(3.5, 1e-9)
				expect(River.depthAt(mini, 0, 7.5)).toBeNear(3.5 * 0.75, 1e-9)
				expect(River.depthAt(mini, 0, -7.5)).toBeNear(3.5 * 0.75, 1e-9)
				expect(River.depthAt(mini, 0, 15)).toBeNear(0, 1e-9)
				expect(River.depthAt(mini, 0, 15, 0.5)).toBe(0.5)
				expect(River.depthAt(mini, 0, 0, 0.5)).toBeNear(3.5, 1e-9)
			end
		)

		t.test("강 밖은 minDepth 가 있어도 0", function()
			expect(River.depthAt(mini, 0, 15.01, 0.5)).toBe(0)
			expect(River.depthAt(mini, 999, 999, 0.5)).toBe(0)
			expect(River.depthAt({}, 0, 0, 0.5)).toBe(0)
		end)

		t.test(
			"실제 강: 하류 중심이 상류 중심보다 깊고 모두 Min~Max 안, 강 안 모든 표본이 minDepth 이상",
			function()
				local upstream = main.Points[1]
				local downstream = main.Points[#main.Points]
				local dUp = River.depthAt(rivers, upstream.x, upstream.z)
				local dDown = River.depthAt(rivers, downstream.x - 1, downstream.z)
				expect(dUp).toBeGreaterThanOrEqual(Map.Rivers.MinDepth - 0.01)
				expect(dDown).toBeGreaterThan(dUp)
				expect(dDown).toBeLessThanOrEqual(Map.Rivers.MaxDepth)
				local bed = Map.Raster.BedStep
				for x = -4800, 2700, 150 do
					for z = -4200, 2000, 150 do
						local depth = River.depthAt(rivers, x, z, bed)
						if River.isRiver(rivers, x, z) then
							expect(depth).toBeGreaterThanOrEqual(bed)
							expect(depth).toBeLessThanOrEqual(Map.Rivers.MaxDepth)
						else
							expect(depth).toBe(0)
						end
					end
				end
			end
		)
	end)
end
