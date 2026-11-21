--!nonstrict
-- 3a단계 geo: River(중심선·폭 보간·질의·깊이). 계약: docs/stages/stage-3a.md §3.3, 결정 D-056.
-- 사양(D-377, D-380): 물길 8개(Config.Map.Rivers.Order = Main, Canal, Lake, LakeNorth, LakeSouth, LakeWest, StreamWest, StreamNorth).
--   큰 강 Main: 북서 호수에서 (0.45, 0.30) 을 지나 동쪽 바다 하구(0.80, z 0.28~0.34, 폭 600)까지. 하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다.
--   호수(D-380): 완전한 원 대신 불규칙한 호안선. 본체 Lake(4점, 폭 1100~1300)에 작은 만 LakeNorth·LakeSouth·LakeWest(각 2점, 폭 400~700)를 겹친 것이다. 모두 Kind = "Lake".
--   수로 Canal: 호수 → (0.30, 0.55) → 내해 머리 (0.52, 0.50), 폭 260.
--   개울 StreamWest(서쪽 산지 → 호수)·StreamNorth(북쪽 구릉 → 큰 강): 폭 40~50 의 좁은 지류.
return function(t)
	local River = t.load("shared/Logic/River")
	local TestConfig = require("../../support/MapTestConfig")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local expect = t.expect

	local SIZE = Map.Size
	local rivers = River.build(Map)
	-- 물길은 Id 로 찾는다(Order 위치에 기대지 않는다)
	local byId = {}
	for _, river in rivers do
		byId[river.Id] = river
	end
	local main, canal, lake, streamWest, streamNorth =
		byId.Main, byId.Canal, byId.Lake, byId.StreamWest, byId.StreamNorth
	-- 호수 전체 = Kind 가 "Lake" 인 물길 모두(본체 + 만 셋)
	local lakes = {}
	for _, river in rivers do
		if river.Kind == "Lake" then
			table.insert(lakes, river)
		end
	end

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
					Kind = "Stream",
					Points = { { X = 0.5, Z = 0.1, Width = 20 }, { X = 0.5, Z = 0.9, Width = 20 } },
				},
				-- C: A 와 같은 폭을 가진 세로 강(폭 30 고정) — 교차점에서 폭이 같아 동률이 된다
				C = {
					Kind = "Stream",
					Points = { { X = 0.5, Z = 0.1, Width = 30 }, { X = 0.5, Z = 0.9, Width = 30 } },
				},
			},
		}
	end

	t.describe("River.build: 설정 → RiverData 목록(Order 순서)", function()
		t.test(
			"물길 8개가 Order 순서(Main, Canal, Lake, LakeNorth, LakeSouth, LakeWest, StreamWest, StreamNorth)로 만들어지고 Id·Kind 가 설정과 같다",
			function()
				expect(#rivers).toBe(8)
				local ids = {}
				for i, river in rivers do
					ids[i] = river.Id
					expect(river.Id).toBe(Map.Rivers.Order[i])
					expect(river.Kind).toBe(Map.Rivers[river.Id].Kind)
				end
				expect(ids).toEqual({
					"Main",
					"Canal",
					"Lake",
					"LakeNorth",
					"LakeSouth",
					"LakeWest",
					"StreamWest",
					"StreamNorth",
				})
				expect(main.Kind).toBe("Main")
				expect(canal.Kind).toBe("Canal")
				expect(lake.Kind).toBe("Lake")
				expect(#lakes).toBe(4) -- 본체 + 북·남·서 만
				expect(streamWest.Kind).toBe("Stream")
				expect(streamNorth.Kind).toBe("Stream")
			end
		)

		t.test("Order 를 바꾸면 출력 순서도 따라간다(키 이름순이 아니다)", function()
			local cfg = copyConfig()
			cfg.Rivers.Order = { "StreamNorth", "Main", "Lake" }
			local built = River.build(cfg)
			expect(#built).toBe(3)
			expect(built[1].Id).toBe("StreamNorth")
			expect(built[2].Id).toBe("Main")
			expect(built[3].Id).toBe("Lake")
		end)

		t.test(
			"큰 강은 북서 호수 안 (0.27,0.26) 에서 시작해 (0.45,0.30) 을 지나 동쪽으로 흐른다",
			function()
				local sx, sz = world(0.27, 0.26)
				expect(main.Points[1].x).toBeNear(sx, 0.005)
				expect(main.Points[1].z).toBeNear(sz, 0.005)
				-- 시작점은 호수 안이다(호수 본체 폭 1100~1300 의 물길 안)
				expect(River.query(lakes, main.Points[1].x, main.Points[1].z).Inside).toBe(true)
				local found = false
				local tx, tz = world(0.45, 0.3)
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

		t.test("하구는 동쪽 바다(x 0.80)에 닿고, 하구 폭이 z 0.28~0.34(폭 600)를 덮는다", function()
			local mouthX = world(0.8, 0)
			-- 끝점은 바다 안(x 0.84)이고 (0.78, 0.31) 점에서 폭 600 이다: 하구선 x = 0.80 을 가로지른다
			local last = main.Points[#main.Points]
			expect(last.x).toBeGreaterThan(mouthX)
			expect(last.w).toBeNear(0.06 * SIZE, 1e-6)
			-- x = 0.80 에서 중심선 z 와 폭을 직접 구한다(마지막 두 점 사이 보간)
			local before = main.Points[#main.Points - 1]
			expect(before.x).toBeLessThan(mouthX)
			local u = (mouthX - before.x) / (last.x - before.x)
			local mouthZ = before.z + (last.z - before.z) * u
			local mouthW = before.w + (last.w - before.w) * u
			local _, z028 = world(0, 0.28)
			local _, z034 = world(0, 0.34)
			expect(mouthZ - mouthW / 2).toBeNear(z028, 0.5)
			expect(mouthZ + mouthW / 2).toBeNear(z034, 0.5)
			expect(mouthW).toBeNear(600, 1e-6)
			-- 하구 중심은 물길 질의(River.query)로도 강 안이다
			local hit = River.query({ main }, mouthX, mouthZ)
			expect(hit.Inside).toBe(true)
			expect(hit.Width).toBeNear(600, 1e-6)
		end)

		t.test(
			"하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다(폭이 하류로 줄지 않는다)",
			function()
				for i = 2, #main.Points do
					expect(main.Points[i].w).toBeGreaterThanOrEqual(main.Points[i - 1].w)
				end
				expect(main.Points[1].w).toBeLessThan(main.Points[#main.Points].w)
				-- 호수(폭 1100~1300 의 물길들)를 빼면 큰 강 하구가 모든 물길 중 가장 넓다
				local widest = 0
				for _, river in rivers do
					if river.Kind ~= "Lake" then
						for _, p in river.Points do
							widest = math.max(widest, p.w)
						end
					end
				end
				expect(main.Points[#main.Points].w).toBe(widest)
			end
		)

		t.test(
			"호수(D-380): 본체 Lake 는 4점·폭 1100~1300, 북·남·서 만은 2점·폭 400~700 이다. 사양 중심 (0.22,0.25) 은 호수 안이고 호안선은 원이 아니다",
			function()
				-- 본체: 점 4개, 폭 1100~1300. 중심선이 길이를 가진다(옛 설계는 1 stud 짜리 거의 점 두 개 = 원)
				expect(#lake.Points).toBe(4)
				for _, p in lake.Points do
					expect(p.w).toBeGreaterThanOrEqual(1100)
					expect(p.w).toBeLessThanOrEqual(1300)
				end
				expect(lake.Length).toBeGreaterThan(300)
				-- 만 셋: Kind = "Lake", 각 2점, 폭 400~700
				for _, id in { "LakeNorth", "LakeSouth", "LakeWest" } do
					local lobe = byId[id]
					expect(lobe.Kind).toBe("Lake")
					expect(#lobe.Points).toBe(2)
					for _, p in lobe.Points do
						expect(p.w).toBeGreaterThanOrEqual(400)
						expect(p.w).toBeLessThanOrEqual(700)
					end
				end
				-- 사양 호수 중심 (0.22, 0.25) 은 호수 안이다(본체만으로도)
				local cx, cz = world(0.22, 0.25)
				expect(River.query(lakes, cx, cz).Inside).toBe(true)
				expect(River.query({ lake }, cx, cz).Inside).toBe(true)
				-- 호안선은 원이 아니다: 본체 중심선 점들의 평균에서 16방향으로 호수(만 포함) 가장자리까지 거리를 재면 최대 / 최소 > 1.15
				local sumX, sumZ = 0, 0
				for _, p in lake.Points do
					sumX += p.x
					sumZ += p.z
				end
				local ox, oz = sumX / #lake.Points, sumZ / #lake.Points
				expect(River.query(lakes, ox, oz).Inside).toBe(true)
				local nearestShore, farthestShore = math.huge, 0
				for k = 0, 15 do
					local angle = math.rad(k * 22.5)
					local dx, dz = math.cos(angle), math.sin(angle)
					local reach = 0 -- 안쪽에서 2 studs 씩 나가다 처음 호수 밖이 되기 직전 거리
					while reach < 4000 and River.query(lakes, ox + dx * (reach + 2), oz + dz * (reach + 2)).Inside do
						reach += 2
					end
					nearestShore = math.min(nearestShore, reach)
					farthestShore = math.max(farthestShore, reach)
				end
				expect(farthestShore / nearestShore).toBeGreaterThan(1.15)
			end
		)

		t.test(
			"수로는 호수 안에서 시작해 (0.30,0.55) 를 지나 내해 머리 (0.52,0.50) 에서 끝난다(폭 260)",
			function()
				-- 시작점은 호수 안, 끝점은 (0.52, 0.50) = Config 의 내해(Coast.Bay) 머리(가장 북쪽 점)와 같다
				expect(River.query(lakes, canal.Points[1].x, canal.Points[1].z).Inside).toBe(true)
				local headX, headZ = world(0.52, 0.5)
				local last = canal.Points[#canal.Points]
				expect(last.x).toBeNear(headX, 0.005)
				expect(last.z).toBeNear(headZ, 0.005)
				local head
				for _, p in Map.Coast.Bay.Points do
					if head == nil or p.Z < head.Z then
						head = p
					end
				end
				local bayX, bayZ = world(head.X, head.Z)
				expect(last.x).toBeNear(bayX, 0.005)
				expect(last.z).toBeNear(bayZ, 0.005)
				-- (0.30, 0.55) 를 지난다
				local found = false
				local tx, tz = world(0.3, 0.55)
				for _, p in canal.Points do
					if math.abs(p.x - tx) < 0.01 and math.abs(p.z - tz) < 0.01 then
						found = true
					end
				end
				expect(found).toBe(true)
				for _, p in canal.Points do
					expect(p.w).toBe(260)
				end
				-- 호수 남쪽 끝(0.22,0.33) 다음부터는 동쪽으로 이어진다(x 가 늘어난다)
				for i = 3, #canal.Points do
					expect(canal.Points[i].x).toBeGreaterThan(canal.Points[i - 1].x)
				end
			end
		)

		t.test(
			"개울 둘은 좁다: 모든 점의 폭이 항행 기준 폭 미만이고 큰 강 하구보다 훨씬 좁다. 호수·큰 강 안에서 끝난다",
			function()
				for _, stream in { streamWest, streamNorth } do
					expect(stream.Kind).toBe("Stream")
					for _, p in stream.Points do
						expect(p.w).toBeLessThan(Map.NavMinWidth)
						expect(p.w).toBeLessThanOrEqual(main.Points[#main.Points].w / 10)
					end
				end
				-- StreamWest: 서쪽 산지 (0.03,0.40) 에서 시작해 호수 안(0.16,0.26)에서 끝난다
				local wx, wz = world(0.03, 0.4)
				expect(streamWest.Points[1].x).toBeNear(wx, 0.005)
				expect(streamWest.Points[1].z).toBeNear(wz, 0.005)
				local westLast = streamWest.Points[#streamWest.Points]
				expect(River.query(lakes, westLast.x, westLast.z).Inside).toBe(true)
				-- StreamNorth: 북쪽 구릉 (0.60,0.10) 에서 시작해 남쪽으로 흘러 큰 강 안(0.57,0.30)에서 끝난다
				local nx, nz = world(0.6, 0.1)
				expect(streamNorth.Points[1].x).toBeNear(nx, 0.005)
				expect(streamNorth.Points[1].z).toBeNear(nz, 0.005)
				local northLast = streamNorth.Points[#streamNorth.Points]
				expect(northLast.z).toBeGreaterThan(streamNorth.Points[1].z)
				expect(River.query({ main }, northLast.x, northLast.z).Inside).toBe(true)
			end
		)

		t.test(
			"항행 가능한 물길(큰 강·수로·호수)은 모든 점의 폭이 NavMinWidth 이상이고, 개울은 모두 미만이다",
			function()
				for _, river in rivers do
					for _, p in river.Points do
						if river.Kind == "Stream" then
							expect(p.w).toBeLessThan(Map.NavMinWidth)
						else
							expect(p.w).toBeGreaterThanOrEqual(Map.NavMinWidth)
						end
					end
				end
				-- 항행 기준은 가장 큰 함선의 폭 × 여유 이상이다
				expect(Map.NavMinWidth).toBeGreaterThanOrEqual(Map.Ships.MaxWidth * Map.Ships.ClearanceFactor)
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
			cfg.Rivers.StreamWest.Points = { cfg.Rivers.StreamWest.Points[1] }
			expect(function()
				River.build(cfg)
			end).toThrow("2개 이상")
			cfg = copyConfig()
			cfg.Rivers.Main.Points[2].Width = 0
			expect(function()
				River.build(cfg)
			end).toThrow("Width")
			cfg = copyConfig()
			cfg.Rivers.StreamWest.Points = { { X = 0.3, Z = 0.3, Width = 10 }, { X = 0.3, Z = 0.3, Width = 10 } }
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
			"꺾인 강: 각 꼭짓점의 호 길이 비율에서 그 점의 폭이 나오고 큰 강은 단조 증가, 개울·수로는 폭이 일정",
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
				for i = 0, 200 do
					local w = River.widthAt(main, i / 200)
					expect(w).toBeGreaterThanOrEqual(previous - 1e-9)
					previous = w
					expect(River.widthAt(canal, i / 200)).toBeNear(260, 1e-9) -- 수로·개울은 폭이 일정
					expect(River.widthAt(streamWest, i / 200)).toBeNear(40, 1e-9)
					expect(River.widthAt(streamNorth, i / 200)).toBeNear(50, 1e-9)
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
			-- 큰 강 선분 (0.55, 0.31, 폭 390)→(0.60, 0.31, 폭 430) 의 한가운데 (750, -1900): 폭 410, 반폭 205. 진행 방향(동)에 수직인 남쪽으로 이동
			local mx, mz = 750, -1900
			local inside = River.query({ main }, mx, mz + 204.9)
			expect(inside.Inside).toBe(true)
			expect(inside.Width).toBeNear(410, 1e-6)
			expect(inside.Distance).toBeNear(204.9, 1e-6)
			local outside = River.query({ main }, mx, mz + 205.1)
			expect(outside.Inside).toBe(false)
			expect(outside.Distance).toBeNear(205.1, 1e-6)
			expect(River.isRiver({ main }, mx, mz + 205.1)).toBe(false)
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
			"강이 겹치면 폭이 가장 넓은 쪽: 호수 안의 큰 강·수로·개울 끝은 호수 본체, 큰 강 안의 개울 끝은 큰 강, 개울 한가운데는 개울",
			function()
				-- 큰 강 시작점·수로 시작점·서쪽 개울 끝점은 모두 호수 본체(폭 1100~1300) 안이다: 폭이 가장 넓은 본체가 이긴다
				-- (북·남·서 만의 폭 400~700 보다 넓다. 서쪽 개울 끝점은 서쪽 만 안이기도 하다)
				for _, p in { main.Points[1], canal.Points[1], streamWest.Points[#streamWest.Points] } do
					expect(River.query(rivers, p.x, p.z).RiverId).toBe("Lake")
					expect(River.query({ main, canal, streamWest, byId.LakeWest, lake }, p.x, p.z).RiverId).toBe("Lake") -- 목록 순서와 무관
				end
				-- 북쪽 개울 끝점(합류점): 큰 강 안이기도 하고 개울 안이기도 하다 → 큰 강(폭 약 410 > 50)
				local confluence = streamNorth.Points[#streamNorth.Points]
				expect(River.query(rivers, confluence.x, confluence.z).RiverId).toBe("Main")
				expect(River.query({ streamNorth, main }, confluence.x, confluence.z).RiverId).toBe("Main")
				-- 개울 한가운데는 개울
				for _, stream in { streamWest, streamNorth } do
					local mid = stream.Points[2]
					local hit = River.query(rivers, mid.x, mid.z)
					expect(hit.RiverId).toBe(stream.Id)
					expect(hit.Inside).toBe(true)
				end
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
			"실제 큰 강: 하류 중심이 상류 중심보다 깊고 모두 Min~Max 안. 호수 본체는 중심선이 MaxDepth, 반폭의 절반에서 75%",
			function()
				local upstream = main.Points[1]
				local downstream = main.Points[#main.Points]
				local dUp = River.depthAt({ main }, upstream.x, upstream.z)
				local dDown = River.depthAt({ main }, downstream.x - 1, downstream.z)
				expect(dUp).toBeGreaterThanOrEqual(Map.Rivers.MinDepth - 0.01)
				expect(dDown).toBeGreaterThan(dUp)
				expect(dDown).toBeLessThanOrEqual(Map.Rivers.MaxDepth)
				-- 호수 본체(폭 1100~1300 → 폭 × DepthPerWidth 가 MaxDepth 를 넘어 MaxDepth 로 제한): 중심선 점은 MaxDepth
				for _, p in lake.Points do
					expect(River.depthAt({ lake }, p.x, p.z)).toBeNear(Map.Rivers.MaxDepth, 0.01)
				end
				-- 가운데 선분(점 2 → 3)의 한가운데에서 선분에 수직으로 반폭의 절반 나가면 75%, 반폭만큼 나가면 둑(0)
				local a, b = lake.Points[2], lake.Points[3]
				local mx, mz, mw = (a.x + b.x) / 2, (a.z + b.z) / 2, (a.w + b.w) / 2
				local len = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
				local nx, nz = -(b.z - a.z) / len, (b.x - a.x) / len
				expect(River.depthAt({ lake }, mx, mz)).toBeNear(Map.Rivers.MaxDepth, 0.01)
				expect(River.depthAt({ lake }, mx + nx * mw / 4, mz + nz * mw / 4)).toBeNear(
					Map.Rivers.MaxDepth * 0.75,
					0.01
				)
				expect(River.depthAt({ lake }, mx - nx * mw / 4, mz - nz * mw / 4)).toBeNear(
					Map.Rivers.MaxDepth * 0.75,
					0.01
				)
				expect(River.depthAt({ lake }, mx + nx * mw / 2, mz + nz * mw / 2)).toBeNear(0, 0.01)
			end
		)

		t.test("모든 물길 위의 표본: 강 안이면 minDepth 이상 MaxDepth 이하, 강 밖이면 0", function()
			local bed = Map.Raster.BedStep
			local insideCount = 0
			for x = -5000, 5000, 150 do
				for z = -5000, 5000, 150 do
					local depth = River.depthAt(rivers, x, z, bed)
					if River.isRiver(rivers, x, z) then
						insideCount += 1
						expect(depth).toBeGreaterThanOrEqual(bed)
						expect(depth).toBeLessThanOrEqual(Map.Rivers.MaxDepth)
					else
						expect(depth).toBe(0)
					end
				end
			end
			expect(insideCount).toBeGreaterThan(100) -- 표본이 물길을 실제로 지났다
		end)
	end)
end
