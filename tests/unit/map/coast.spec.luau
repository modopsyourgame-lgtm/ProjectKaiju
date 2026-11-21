--!nonstrict
-- 3a단계 geo: Coast(해안선 꺾은선·바다 판정·부호 거리·바다 깊이). 계약: docs/stages/stage-3a.md §3.3, 결정 D-056, D-377(해안선 개편).
-- 사양(D-377): "바다는 동쪽 x ≥ 0.80 과 남쪽 z ≥ 0.88 이다. 해안선은 불규칙하다(육지 쪽으로 ≤ 130 studs). 가운데 내해(Bay, 머리 (0.52, 0.50),
--   x 0.42 ~ 0.62 로 남쪽 바다에 이어진다)가 있고, 동쪽·남쪽 바다 안에 섬 3개(IslandNE·IslandE·IslandSE)가 있다. 섬 안은 육지다."
-- 시험 방법: 흔들림(Jitter)이 있는 기본 설정은 성질(범위·끝점·결정성)로 검사하고, 흔들림을 0 으로 만든 사본(flat)·단순화한 사본(bent)은 정확한 값으로 검사한다.
return function(t)
	local Coast = t.load("shared/Logic/Coast")
	local TestConfig = require("../../support/MapTestConfig")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local expect = t.expect

	local SIZE = Map.Size
	local HALF = SIZE / 2
	local AMPLITUDE = Map.Coast.Jitter.Amplitude
	local RAMP, SEA_DEPTH = Map.Coast.ShoreRampWidth, Map.Coast.SeaDepth

	local data = Coast.build(Map)

	-- 정규화 → 월드
	local function wx(nx)
		return (nx - 0.5) * SIZE
	end
	local function wz(nz)
		return (nz - 0.5) * SIZE
	end

	local function copyConfig()
		return TestConfig.withSeed(Map, Map.Seed) -- 깊은 복사본
	end

	-- 흔들림을 0 으로 한 사본: 해안선이 제어점 꺾은선 그대로다(정확한 값 검사용). 만·섬은 그대로 둔다.
	local function flatConfig()
		local cfg = copyConfig()
		cfg.Coast.Jitter = { Amplitude = 0, Wavelength = 700, Step = 100, Taper = 300 }
		cfg.Coast.Bay.Jitter = { Amplitude = 0, Wavelength = 400, Step = 100, Taper = 250 }
		return cfg
	end

	-- 꺾인 단순 해안(흔들림 0, 만·섬 없음): 제어점 사이 보간·꺾임 부근 거리를 정확히 시험한다.
	--   동쪽 (3000,-5000) → (3000,0) → (4000,2000) → (2000,3800), 남쪽 (-5000,3800) → (-1000,3000) → (2000,3800). 모서리 (2000,3800).
	local function bentConfig()
		local cfg = flatConfig()
		cfg.Coast.Bay = nil
		cfg.Coast.Islands = {}
		cfg.Coast.Points = { { X = 0.8, Z = 0 }, { X = 0.8, Z = 0.5 }, { X = 0.9, Z = 0.7 }, { X = 0.7, Z = 0.88 } }
		cfg.Coast.South.Points = { { X = 0, Z = 0.88 }, { X = 0.4, Z = 0.8 }, { X = 0.7, Z = 0.88 } }
		return cfg
	end

	local flat = Coast.build(flatConfig())
	local bent = Coast.build(bentConfig())

	-- 점에서 선분까지 거리(시험용 사본)
	local function distToSegment(px, pz, a, b)
		local dx, dz = b.x - a.x, b.z - a.z
		local len2 = dx * dx + dz * dz
		local u = 0
		if len2 > 0 then
			u = math.clamp(((px - a.x) * dx + (pz - a.z) * dz) / len2, 0, 1)
		end
		local cx, cz = a.x + dx * u, a.z + dz * u
		return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
	end

	local function distToPolyline(px, pz, points)
		local best = math.huge
		for i = 1, #points - 1 do
			best = math.min(best, distToSegment(px, pz, points[i], points[i + 1]))
		end
		return best
	end

	t.describe("Coast.build: 설정의 정규화 제어점 → 월드 꺾은선(동쪽·남쪽·만·섬)", function()
		t.test(
			"제어점(Control)은 월드 좌표(round2)로 바뀌고, 끝점이 모서리(3000, 3800)로 같다",
			function()
				expect(data.Control.East).toEqual({ { x = 3000, z = -5000 }, { x = 3000, z = 3800 } })
				expect(data.Control.South).toEqual({ { x = -5000, z = 3800 }, { x = 3000, z = 3800 } })
				expect(data.SeaDepth).toBe(Map.Coast.SeaDepth)
				expect(data.ShoreRampWidth).toBe(Map.Coast.ShoreRampWidth)
				-- 동쪽 해안선은 맵 북쪽 끝에서 시작하고 남쪽 해안선은 서쪽 끝에서 시작한다
				expect(data.Points[1]).toEqual({ x = 3000, z = -HALF })
				expect(data.South[1]).toEqual({ x = -HALF, z = 3800 })
				-- 둘 다 모서리에서 끝난다
				expect(data.Points[#data.Points]).toEqual({ x = 3000, z = 3800 })
				expect(data.South[#data.South]).toEqual({ x = 3000, z = 3800 })
			end
		)

		t.test(
			"동쪽 해안: 제어점 사이를 Step 간격으로 쪼개 z 오름차순, 모든 점이 육지 쪽(서쪽)으로 0~Amplitude 만 옮겨진다",
			function()
				local step = Map.Coast.Jitter.Step
				expect(#data.Points).toBe(math.ceil((3800 + HALF) / step) + 1)
				local moved = 0
				for i, p in data.Points do
					expect(p.x).toBeLessThanOrEqual(3000)
					expect(p.x).toBeGreaterThanOrEqual(3000 - AMPLITUDE - 0.01)
					if i > 1 then
						expect(p.z).toBeGreaterThan(data.Points[i - 1].z)
					end
					if p.x < 3000 - 1 then
						moved += 1
					end
				end
				expect(moved).toBeGreaterThan(#data.Points / 2) -- 해안선이 실제로 불규칙하다
				-- 끝점 둘레(Taper)에서는 흔들림이 줄어든다: 끝에서 Step 만큼 떨어진 점은 Amplitude 의 ⅓ 이내
				expect(data.Points[2].x).toBeGreaterThanOrEqual(3000 - AMPLITUDE / 3)
				expect(data.Points[#data.Points - 1].x).toBeGreaterThanOrEqual(3000 - AMPLITUDE / 3)
			end
		)

		t.test(
			"남쪽 해안: x 오름차순, 모든 점이 육지 쪽(북쪽)으로 0~Amplitude 만 옮겨진다",
			function()
				local step = Map.Coast.Jitter.Step
				expect(#data.South).toBe(math.ceil((3000 + HALF) / step) + 1)
				local moved = 0
				for i, p in data.South do
					expect(p.z).toBeLessThanOrEqual(3800)
					expect(p.z).toBeGreaterThanOrEqual(3800 - AMPLITUDE - 0.01)
					if i > 1 then
						expect(p.x).toBeGreaterThan(data.South[i - 1].x)
					end
					if p.z < 3800 - 1 then
						moved += 1
					end
				end
				expect(moved).toBeGreaterThan(#data.South / 2)
			end
		)

		t.test(
			"내해(만): 입구 두 점은 남쪽 해안선 위(x -800, 1200), 머리 (200, 0) 는 흔들리지 않는다",
			function()
				local bay = data.Bay
				expect(#bay).toBeGreaterThan(13) -- 제어점 13개를 Step 간격으로 쪼갰다
				expect(bay[1].x).toBeNear(wx(0.42), 0.01)
				expect(bay[#bay].x).toBeNear(wx(0.62), 0.01)
				expect(bay[1].z).toBeNear(Coast.shoreZ(data, bay[1].x), 0.01)
				expect(bay[#bay].z).toBeNear(Coast.shoreZ(data, bay[#bay].x), 0.01)
				-- 제어점 목록의 입구 두 점도 같은 값으로 맞춰져 있다
				expect(data.Control.Bay[1].z).toBeNear(Coast.shoreZ(data, data.Control.Bay[1].x), 0.01)
				expect(#data.Control.Bay).toBe(#Map.Coast.Bay.Points)
				-- 머리(가장 북쪽 제어점 (0.52, 0.50))는 고정이라 꺾은선에 그대로 들어 있다
				local foundHead = false
				for _, p in bay do
					if p.x == 200 and p.z == 0 then
						foundHead = true
					end
				end
				expect(foundHead).toBe(true)
				-- 모든 점이 제어점 꺾은선에서 Amplitude(60) 이내
				for _, p in bay do
					expect(distToPolyline(p.x, p.z, data.Control.Bay)).toBeLessThanOrEqual(
						Map.Coast.Bay.Jitter.Amplitude + 0.01
					)
				end
			end
		)

		t.test(
			"섬 3개: Id·순서가 설정과 같고, 다각형은 중심 둘레 반지름 R × (1 ± Irregular) 안에 Vertices 개 점으로 있다",
			function()
				expect(#data.Islands).toBe(3)
				for i, def in Map.Coast.Islands do
					local island = data.Islands[i]
					expect(island.Id).toBe(def.Id)
					expect(#island.Points).toBe(def.Vertices)
					local cx, cz = wx(def.X), wz(def.Z)
					local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
					for _, p in island.Points do
						local r = math.sqrt((p.x - cx) ^ 2 + (p.z - cz) ^ 2)
						expect(r).toBeGreaterThanOrEqual(def.Radius * (1 - def.Irregular) - 0.05)
						expect(r).toBeLessThanOrEqual(def.Radius * (1 + def.Irregular) + 0.05)
						minX, maxX = math.min(minX, p.x), math.max(maxX, p.x)
						minZ, maxZ = math.min(minZ, p.z), math.max(maxZ, p.z)
					end
					expect(island.MinX).toBe(minX)
					expect(island.MaxX).toBe(maxX)
					expect(island.MinZ).toBe(minZ)
					expect(island.MaxZ).toBe(maxZ)
				end
				expect(data.Islands[1].Id).toBe("IslandNE")
				expect(data.Islands[2].Id).toBe("IslandE")
				expect(data.Islands[3].Id).toBe("IslandSE")
			end
		)

		t.test("섬은 모두 바다 안에 있다(둘레 점이 동쪽 또는 남쪽 해안선 바깥)", function()
			for _, island in data.Islands do
				for _, p in island.Points do
					expect(p.x > Coast.shoreX(data, p.z) or p.z > Coast.shoreZ(data, p.x)).toBe(true)
				end
			end
		end)

		t.test(
			"입력 설정을 고치지 않고, 같은 입력이면 같은 결과, 시드가 다르면 흔들림이 다르다",
			function()
				local cfg = copyConfig()
				local built = Coast.build(cfg)
				expect(cfg).toEqual(Map)
				expect(Coast.build(cfg)).toEqual(built)
				local other = Coast.build(TestConfig.withSeed(Map, Map.Seed + 1))
				expect(other.Control.East).toEqual(built.Control.East) -- 제어점은 시드와 무관
				expect(other.Control.South).toEqual(built.Control.South)
				local different = 0
				for i, p in built.Points do
					if other.Points[i].x ~= p.x then
						different += 1
					end
				end
				expect(different).toBeGreaterThan(10)
			end
		)

		t.test(
			"흔들림 0 이면 해안선이 제어점 꺾은선 그대로다(동쪽 x=3000, 남쪽 z=3800)",
			function()
				for _, p in flat.Points do
					expect(p.x).toBe(3000)
				end
				for _, p in flat.South do
					expect(p.z).toBe(3800)
				end
			end
		)

		t.test(
			"옛 설정(South·Bay·Islands 없음)도 만들어지고, 남쪽 바다·만·섬이 없다",
			function()
				local cfg = flatConfig() -- 흔들림 0: 옛 설정의 남쪽 해안 자리표시(맵 바로 밖)가 그대로 남는다
				cfg.Coast.South = nil
				cfg.Coast.Bay = nil
				cfg.Coast.Islands = nil
				cfg.Coast.Points = { { X = 0.8, Z = 0 }, { X = 0.8, Z = 1 } }
				local old = Coast.build(cfg)
				expect(old.Bay).toEqual({})
				expect(old.Islands).toEqual({})
				expect(Coast.isSea(old, 0, 4900)).toBe(false) -- 남쪽 바다 없음
				expect(Coast.shoreZ(old, 0)).toBeGreaterThan(HALF)
				expect(Coast.isSea(old, 3100, 0)).toBe(true) -- 동쪽 바다는 있다
				expect(Coast.islandAt(old, 4200, 1200)).toBeNil()
			end
		)

		t.test("만 제어점이 3개 미만이면 만이 없다, 섬 목록이 비면 섬이 없다", function()
			local cfg = copyConfig()
			cfg.Coast.Bay.Points = { cfg.Coast.Bay.Points[1], cfg.Coast.Bay.Points[2] }
			cfg.Coast.Islands = {}
			local built = Coast.build(cfg)
			expect(built.Bay).toEqual({})
			expect(#built.Islands).toBe(0)
			expect(Coast.isSea(built, 200, 2500)).toBe(false) -- 만이 없으면 그 자리는 육지
			expect(Coast.isSea(built, 4200, 1200)).toBe(true) -- 섬이 없으면 동쪽 바다
			expect(Coast.isSea(data, 4200, 1200)).toBe(false) -- 기본 설정에서는 섬(육지)
		end)

		t.test("오류: 동쪽 z 가 오름차순이 아니거나 같은 z 가 겹치면", function()
			local cfg = copyConfig()
			cfg.Coast.Points = { { X = 0.8, Z = 0 }, { X = 0.8, Z = 0.88 }, { X = 0.8, Z = 0.5 } }
			expect(function()
				Coast.build(cfg)
			end).toThrow("오름차순")
			cfg = copyConfig()
			cfg.Coast.Points = { { X = 0.8, Z = 0 }, { X = 0.8, Z = 0.5 }, { X = 0.8, Z = 0.5 }, { X = 0.8, Z = 0.88 } }
			expect(function()
				Coast.build(cfg)
			end).toThrow("오름차순")
		end)

		t.test("오류: 남쪽 x 가 오름차순이 아니거나 같은 x 가 겹치면", function()
			local cfg = copyConfig()
			cfg.Coast.South.Points =
				{ { X = 0, Z = 0.88 }, { X = 0.4, Z = 0.88 }, { X = 0.3, Z = 0.88 }, { X = 0.8, Z = 0.88 } }
			expect(function()
				Coast.build(cfg)
			end).toThrow("오름차순")
			cfg = copyConfig()
			cfg.Coast.South.Points =
				{ { X = 0, Z = 0.88 }, { X = 0.4, Z = 0.88 }, { X = 0.4, Z = 0.88 }, { X = 0.8, Z = 0.88 } }
			expect(function()
				Coast.build(cfg)
			end).toThrow("오름차순")
		end)

		t.test(
			"오류: 맵 끝에서 시작하지 않거나 두 해안선의 끝점(모서리)이 다르거나 점이 2개 미만이거나 깊이·램프가 0 이하면",
			function()
				local cfg = copyConfig()
				cfg.Coast.Points[1].Z = 0.1 -- 북쪽 끝에서 시작하지 않는다
				expect(function()
					Coast.build(cfg)
				end).toThrow("북쪽 끝")
				cfg = copyConfig()
				cfg.Coast.South.Points[1].X = 0.1 -- 서쪽 끝에서 시작하지 않는다
				expect(function()
					Coast.build(cfg)
				end).toThrow("서쪽 끝")
				cfg = copyConfig()
				cfg.Coast.Points[#cfg.Coast.Points].Z = 0.99 -- 모서리가 달라진다
				expect(function()
					Coast.build(cfg)
				end).toThrow("모서리")
				cfg = copyConfig()
				cfg.Coast.South.Points[#cfg.Coast.South.Points].X = 0.7
				expect(function()
					Coast.build(cfg)
				end).toThrow("모서리")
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

	t.describe("동쪽 해안선(x ≥ 0.80 은 바다) — shoreX", function()
		t.test(
			"기본 설정: 해안선은 0.80(월드 3000)에서 육지 쪽으로 0~Amplitude 만 흔들린다. 바다는 언제나 x ≥ 3000",
			function()
				local lowest = math.huge
				for z = -5000, 3800, 25 do
					local x = Coast.shoreX(data, z)
					expect(x).toBeLessThanOrEqual(3000)
					expect(x).toBeGreaterThanOrEqual(3000 - AMPLITUDE - 0.01)
					lowest = math.min(lowest, x)
				end
				expect(lowest).toBeLessThan(3000 - 30) -- 실제로 불규칙하다
				-- x ≥ 3000 은 (섬 안이 아니면) 언제나 바다다
				for z = -5000, 5000, 125 do
					if Coast.islandAt(data, 3000, z) == nil then
						expect(Coast.isSea(data, 3000.01, z)).toBe(true)
					end
				end
			end
		)

		t.test(
			"끝점: z = -5000 과 모서리 z = 3800 에서 x = 3000 이고, 범위 밖 z 는 끝값으로 제한된다",
			function()
				expect(Coast.shoreX(data, -5000)).toBe(3000)
				expect(Coast.shoreX(data, 3800)).toBe(3000)
				expect(Coast.shoreX(data, -99999)).toBe(3000)
				expect(Coast.shoreX(data, 99999)).toBe(3000)
			end
		)

		t.test("해안선 꺾은선 점 사이는 선형 보간(기본 설정 점들의 중점)", function()
			for i = 1, #data.Points - 1 do
				local a, b = data.Points[i], data.Points[i + 1]
				expect(Coast.shoreX(data, a.z)).toBeNear(a.x, 1e-9)
				expect(Coast.shoreX(data, (a.z + b.z) / 2)).toBeNear((a.x + b.x) / 2, 1e-9)
			end
		end)

		t.test("흔들림 0: 모든 z 에서 x = 3000 으로 곧다", function()
			for _, z in { -5000, -4000, -1234.5, 0, 2500, 3799, 3800 } do
				expect(Coast.shoreX(flat, z)).toBeNear(3000, 1e-9)
			end
		end)

		t.test("꺾인 해안(제어점 사이 선형 보간): 모든 꺾임 구간의 표본", function()
			-- 동쪽 (3000,-5000) → (3000,0) → (4000,2000) → (2000,3800)
			local samples = {
				{ -5000, 3000 },
				{ -2500, 3000 },
				{ 0, 3000 },
				{ 500, 3250 },
				{ 1000, 3500 },
				{ 2000, 4000 },
				{ 2900, 3000 },
				{ 3350, 2500 },
				{ 3800, 2000 },
			}
			for _, s in samples do
				expect(Coast.shoreX(bent, s[1])).toBeNear(s[2], 0.05) -- 쪼갠 점이 소수 2자리 반올림이라 0.01 안팎의 오차
			end
			expect(Coast.shoreX(bent, -99999)).toBe(3000)
			expect(Coast.shoreX(bent, 99999)).toBe(2000)
		end)
	end)

	t.describe("남쪽 해안선(z ≥ 0.88 은 바다) — shoreZ", function()
		t.test(
			"기본 설정: 해안선은 0.88(월드 3800)에서 육지 쪽(북쪽)으로 0~Amplitude 만 흔들린다",
			function()
				local lowest = math.huge
				for x = -5000, 3000, 25 do
					local z = Coast.shoreZ(data, x)
					expect(z).toBeLessThanOrEqual(3800)
					expect(z).toBeGreaterThanOrEqual(3800 - AMPLITUDE - 0.01)
					lowest = math.min(lowest, z)
				end
				expect(lowest).toBeLessThan(3800 - 30)
			end
		)

		t.test(
			"끝점 x = -5000 과 모서리 x = 3000 에서 z = 3800 이고, 범위 밖(모서리 동쪽·서쪽 끝 너머)은 끝값으로 이어진다",
			function()
				expect(Coast.shoreZ(data, -5000)).toBe(3800)
				expect(Coast.shoreZ(data, 3000)).toBe(3800)
				expect(Coast.shoreZ(data, -99999)).toBe(3800)
				expect(Coast.shoreZ(data, 4500)).toBe(3800) -- 모서리 동쪽도 남쪽 해안은 모서리 값으로 이어진다
				expect(Coast.shoreZ(data, 99999)).toBe(3800)
			end
		)

		t.test("꺾인 해안(제어점 사이 선형 보간)과 남쪽 바다가 없는 해안", function()
			-- 남쪽 (-5000,3800) → (-1000,3000) → (2000,3800)
			local samples =
				{ { -5000, 3800 }, { -3000, 3400 }, { -1000, 3000 }, { 500, 3400 }, { 2000, 3800 }, { 4000, 3800 } }
			for _, s in samples do
				expect(Coast.shoreZ(bent, s[1])).toBeNear(s[2], 0.05)
			end
			-- 옛 해안 데이터(South 없음)에서는 남쪽 해안이 없다
			expect(Coast.shoreZ({ Points = data.Points }, 0)).toBe(math.huge)
		end)
	end)

	t.describe("isSea / signedDistance: 바다 = 동쪽 ∪ 남쪽 ∪ 내해 − 섬", function()
		t.test(
			"동쪽 해안선 위는 바다가 아니고 0, 동쪽은 바다, 서쪽은 육지(흔들림 0)",
			function()
				expect(Coast.isSea(flat, 3000, 0)).toBe(false)
				expect(Coast.signedDistance(flat, 3000, 0)).toBe(0)
				expect(Coast.isSea(flat, 3000.01, 0)).toBe(true)
				expect(Coast.isSea(flat, 2999.99, 0)).toBe(false)
				expect(Coast.isSea(flat, 5000, -5000)).toBe(true)
				expect(Coast.isSea(flat, -5000, 0)).toBe(false)
			end
		)

		t.test(
			"남쪽 해안선 위는 바다가 아니고, 남쪽은 바다, 북쪽은 육지(흔들림 0, 만 입구 서쪽)",
			function()
				expect(Coast.isSea(flat, -3000, 3800)).toBe(false)
				expect(Coast.signedDistance(flat, -3000, 3800)).toBe(0)
				expect(Coast.isSea(flat, -3000, 3800.01)).toBe(true)
				expect(Coast.isSea(flat, -3000, 3799.99)).toBe(false)
				expect(Coast.isSea(flat, -5000, 5000)).toBe(true)
				-- 두 바다가 만나는 모서리 둘레
				expect(Coast.isSea(flat, 3100, 3700)).toBe(true) -- 동쪽 바다
				expect(Coast.isSea(flat, 2900, 3900)).toBe(true) -- 남쪽 바다
				expect(Coast.isSea(flat, 2900, 3700)).toBe(false) -- 두 해안선 안쪽 모서리 육지
			end
		)

		t.test(
			"부호 있는 거리: 바다 +, 육지 -, 수직 구간에서는 x(z) 차이와 같다(흔들림 0)",
			function()
				expect(Coast.signedDistance(flat, 3100, 0)).toBeNear(100, 1e-9)
				expect(Coast.signedDistance(flat, 2900, 0)).toBeNear(-100, 1e-9)
				expect(Coast.distanceToShore(flat, 2900, 0)).toBeNear(100, 1e-9)
				expect(Coast.signedDistance(flat, -3000, 3900)).toBeNear(100, 1e-9)
				expect(Coast.signedDistance(flat, -3000, 3700)).toBeNear(-100, 1e-9)
				-- 모서리 안쪽 육지: 두 해안선 중 가까운 쪽까지(동쪽 100, 남쪽 150)
				expect(Coast.signedDistance(flat, 2900, 3650)).toBeNear(-100, 1e-9)
			end
		)

		t.test("꺾임 부근은 꺾은선까지 수직 거리(수평 거리보다 짧다)", function()
			-- 동쪽 구간 (3000,0)→(4000,2000): 방향 (1000,2000), 길이 2236.07. z=500 에서 해안 x=3250, 동쪽 100 인 점의 수직 거리
			local expected = 100 * 2000 / math.sqrt(1000 * 1000 + 2000 * 2000)
			expect(Coast.signedDistance(bent, 3350, 500)).toBeNear(expected, 0.05)
			expect(Coast.signedDistance(bent, 3350, 500)).toBeLessThan(100)
			expect(Coast.signedDistance(bent, 3150, 500)).toBeNear(-expected, 0.05)
			-- 꼭짓점 바깥에서는 꼭짓점까지 거리
			expect(Coast.distanceToShore(bent, 3000, -5100)).toBeNear(100, 1e-9)
			-- 남쪽 구간 (-5000,3800)→(-1000,3000): 방향 (4000,-800), 길이 4079.2. 남쪽(바다) 100 인 점
			local expectedSouth = 100 * 4000 / math.sqrt(4000 * 4000 + 800 * 800)
			expect(Coast.signedDistance(bent, -3000, 3500)).toBeNear(expectedSouth, 0.05) -- 해안 z 3400 보다 남쪽 100
		end)

		t.test(
			"내해(만): 머리 위는 육지, 머리 아래 안쪽은 바다, 양옆은 육지, 입구(남쪽 바다)와 이어진다(흔들림 0)",
			function()
				expect(Coast.isSea(flat, 200, -10)).toBe(false) -- 만 머리(200, 0) 바로 북쪽
				expect(Coast.isSea(flat, 200, 10)).toBe(true) -- 바로 남쪽
				expect(Coast.isSea(flat, 200, 1000)).toBe(true)
				expect(Coast.isSea(flat, 200, 2500)).toBe(true)
				expect(Coast.isSea(flat, 200, 3790)).toBe(true) -- 입구 안쪽(남쪽 해안선 바로 북쪽)도 바다
				expect(Coast.isSea(flat, 200, 3810)).toBe(true) -- 남쪽 바다
				expect(Coast.isSea(flat, -1500, 2500)).toBe(false) -- 서쪽 둑
				expect(Coast.isSea(flat, 1800, 2500)).toBe(false) -- 동쪽 둑
				expect(Coast.isSea(flat, 200, -2000)).toBe(false) -- 머리 위쪽 멀리
				-- 입구 폭: z 3790 에서 x -800(서쪽 입구) 바깥은 육지, 안은 바다
				expect(Coast.isSea(flat, -900, 3790)).toBe(false)
				expect(Coast.isSea(flat, -700, 3790)).toBe(true)
				expect(Coast.isSea(flat, 1100, 3790)).toBe(true)
				expect(Coast.isSea(flat, 1300, 3790)).toBe(false)
				-- 기본(흔들림 있음) 설정에서도 만 한가운데는 바다, 둑 한가운데는 육지
				expect(Coast.isSea(data, 200, 2500)).toBe(true)
				expect(Coast.isSea(data, -1500, 2500)).toBe(false)
				expect(Coast.isSea(data, 1800, 2500)).toBe(false)
			end
		)

		t.test(
			"만 입구 아래(남쪽 해안선 중 입구 사이 구간)는 해안이 아니라 물 안쪽이다: 해안 거리 = 입구 끝까지",
			function()
				-- 입구 중앙 (200, 3850): 남쪽 해안선 구간은 해안이 아니므로 가장 가까운 해안은 만 입구 끝점 (-800,3800)·(1200,3800)
				local inlet = Coast.distanceToShore(flat, 200, 3850)
				expect(inlet).toBeGreaterThan(990) -- 남쪽 해안선이 해안이었다면 50
				expect(inlet).toBeLessThanOrEqual(math.sqrt(1000 * 1000 + 50 * 50) + 1e-6) -- 입구 끝점까지보다 멀지 않다(만 변이 그쪽으로 조금 기울어 있다)
				expect(Coast.depthAt(flat, 200, 3850)).toBe(SEA_DEPTH)
				expect(Coast.depthAt(flat, 200, 2500)).toBe(SEA_DEPTH)
			end
		)

		t.test(
			"섬: 안은 육지(동쪽 바다 안인데도)이고 해안 거리는 섬 둘레까지, 섬 밖은 바다",
			function()
				for _, def in Map.Coast.Islands do
					local cx, cz = wx(def.X), wz(def.Z)
					expect(Coast.isSea(data, cx, cz)).toBe(false)
					expect(Coast.islandAt(data, cx, cz)).toBe(def.Id)
					local signed = Coast.signedDistance(data, cx, cz)
					expect(signed).toBeLessThan(0)
					-- 중심에서 둘레까지: 반지름 × (1 ± Irregular) 범위(변이 짧아져도 cos(π/N) 이상)
					expect(-signed).toBeGreaterThanOrEqual(
						def.Radius * (1 - def.Irregular) * math.cos(math.pi / def.Vertices) - 0.1
					)
					expect(-signed).toBeLessThanOrEqual(def.Radius * (1 + def.Irregular) + 0.1)
					-- 섬 바깥(반지름 × (1 + Irregular) + 50): 바다이고 해안 거리가 양수
					local far = def.Radius * (1 + def.Irregular) + 50
					expect(Coast.isSea(data, cx, cz - far)).toBe(true)
					expect(Coast.islandAt(data, cx, cz - far)).toBeNil()
					expect(Coast.signedDistance(data, cx, cz - far)).toBeGreaterThan(0)
				end
				-- 섬이 없는 설정에서는 같은 점이 바다다(섬이 바다를 덮는다)
				local without = copyConfig()
				without.Coast.Islands = {}
				local noIslands = Coast.build(without)
				expect(Coast.isSea(noIslands, 4200, 1200)).toBe(true)
				expect(Coast.isSea(data, 4200, 1200)).toBe(false)
			end
		)

		t.test("islandAt: 섬 Id 를, 섬 밖(육지·바다 모두)이면 nil", function()
			expect(Coast.islandAt(data, wx(0.9), wz(0.2))).toBe("IslandNE")
			expect(Coast.islandAt(data, wx(0.92), wz(0.62))).toBe("IslandE")
			expect(Coast.islandAt(data, wx(0.85), wz(0.95))).toBe("IslandSE")
			expect(Coast.islandAt(data, wx(0.85), wz(0.5))).toBeNil() -- 동쪽 바다
			expect(Coast.islandAt(data, 0, 0)).toBeNil() -- 육지
			expect(Coast.islandAt(data, 200, 2500)).toBeNil() -- 내해
			expect(Coast.islandAt({ Points = data.Points, South = data.South }, wx(0.92), wz(0.62))).toBeNil() -- 섬 목록이 없는 데이터
		end)

		t.test("seaRegion: 바깥 바다 Outer(동쪽·남쪽), 내해 Bay, 육지·섬 안은 nil", function()
			expect(Coast.seaRegion(flat, 4000, 0)).toBe("Outer") -- 동쪽
			expect(Coast.seaRegion(flat, -3000, 4500)).toBe("Outer") -- 남쪽
			expect(Coast.seaRegion(flat, 4500, 4500)).toBe("Outer") -- 모서리 바깥
			expect(Coast.seaRegion(flat, 200, 2500)).toBe("Bay") -- 내해 한가운데
			expect(Coast.seaRegion(flat, 200, 3790)).toBe("Bay") -- 입구 안쪽(남쪽 해안선 위)
			expect(Coast.seaRegion(flat, 200, 3810)).toBe("Outer") -- 입구 바깥 남쪽 바다
			expect(Coast.seaRegion(flat, 0, 0)).toBeNil() -- 육지
			expect(Coast.seaRegion(flat, 3000, 0)).toBeNil() -- 해안선 위(바다 아님)
			expect(Coast.seaRegion(data, wx(0.92), wz(0.62))).toBeNil() -- 섬 안(동쪽 바다 안이어도 육지)
			-- 섬 바로 둘레 바다는 바깥 바다다
			expect(Coast.seaRegion(data, wx(0.92), wz(0.62) - 900)).toBe("Outer")
		end)

		t.test(
			"격자 표본 전체에서 isSea 와 부호 거리의 부호가 항상 일치한다(바다·내해·섬 포함)",
			function()
				for x = -4999, 5000, 193 do
					for z = -4999, 5000, 193 do
						local signed = Coast.signedDistance(data, x, z)
						expect(Coast.distanceToShore(data, x, z)).toBeNear(math.abs(signed), 1e-9)
						if Coast.isSea(data, x, z) then
							expect(signed).toBeGreaterThan(0)
						else
							expect(signed).toBeLessThanOrEqual(0)
						end
					end
				end
			end
		)
	end)

	t.describe("depthAt: 육지 0, 바다는 해안에서 ShoreRampWidth 만에 SeaDepth 까지 선형", function()
		t.test("육지(해안선 위 포함, 섬 안 포함)는 0", function()
			expect(Coast.depthAt(data, -3000, 100)).toBe(0)
			expect(Coast.depthAt(flat, 3000, 0)).toBe(0)
			expect(Coast.depthAt(flat, -3000, 3800)).toBe(0)
			expect(Coast.depthAt(data, wx(0.92), wz(0.62))).toBe(0) -- 섬 중심
			expect(Coast.depthAt(data, 200, -100)).toBe(0) -- 만 머리 위 육지
		end)

		t.test("동쪽 램프 구간은 선형, 램프 밖은 SeaDepth 로 고정(흔들림 0)", function()
			expect(Coast.depthAt(flat, 3000 + RAMP / 2, 0)).toBeNear(SEA_DEPTH / 2, 1e-9)
			expect(Coast.depthAt(flat, 3000 + RAMP / 4, 0)).toBeNear(SEA_DEPTH / 4, 1e-9)
			expect(Coast.depthAt(flat, 3000 + RAMP, 0)).toBeNear(SEA_DEPTH, 1e-9)
			expect(Coast.depthAt(flat, 3000 + RAMP * 3, 0)).toBe(SEA_DEPTH)
		end)

		t.test("남쪽 램프 구간도 같은 선형(흔들림 0)", function()
			expect(Coast.depthAt(flat, -3000, 3800 + RAMP / 2)).toBeNear(SEA_DEPTH / 2, 1e-9)
			expect(Coast.depthAt(flat, -3000, 3800 + RAMP / 4)).toBeNear(SEA_DEPTH / 4, 1e-9)
			expect(Coast.depthAt(flat, -3000, 3800 + RAMP * 3)).toBe(SEA_DEPTH)
		end)

		t.test("내해·섬 둘레의 바다도 해안(만 둑·섬 둘레)에서 램프로 깊어진다", function()
			-- 만 한가운데(양쪽 둑에서 램프보다 멀다)는 SeaDepth, 둑 바로 옆은 얕다
			expect(Coast.depthAt(data, 200, 2000)).toBe(SEA_DEPTH)
			local edge = data.Bay[1]
			expect(Coast.depthAt(data, edge.x + 30, edge.z - 1)).toBeLessThan(SEA_DEPTH / 2)
			-- 섬 둘레: 섬 둘레 점에서 바깥(중심 반대 방향)으로 램프의 절반
			local island = data.Islands[2]
			local p = island.Points[1]
			local cx, cz = wx(Map.Coast.Islands[2].X), wz(Map.Coast.Islands[2].Z)
			local dx, dz = p.x - cx, p.z - cz
			local len = math.sqrt(dx * dx + dz * dz)
			local depth = Coast.depthAt(data, p.x + dx / len * (RAMP / 2), p.z + dz / len * (RAMP / 2))
			expect(depth).toBeGreaterThan(0)
			expect(depth).toBeLessThan(SEA_DEPTH)
		end)

		t.test(
			"해안 바로 옆 바다도 0 보다 크고, 바다 표본은 모두 (0, SeaDepth] 이며 육지는 0",
			function()
				expect(Coast.depthAt(flat, 3000.01, 0)).toBeGreaterThan(0)
				for x = -4999, 5000, 193 do
					for z = -4999, 5000, 193 do
						local depth = Coast.depthAt(data, x, z)
						if Coast.isSea(data, x, z) then
							expect(depth).toBeGreaterThan(0)
							expect(depth).toBeLessThanOrEqual(SEA_DEPTH)
						else
							expect(depth).toBe(0)
						end
					end
				end
			end
		)

		t.test(
			"가속 격자(depthAt)가 정의(바다: min(SeaDepth, 해안 거리 / 램프 × SeaDepth), 육지: 0)와 모든 표본에서 같다",
			function()
				for x = -4999, 5000, 211 do
					for z = -4999, 5000, 211 do
						local expected = 0
						if Coast.isSea(data, x, z) then
							expected = math.min(SEA_DEPTH, Coast.distanceToShore(data, x, z) / RAMP * SEA_DEPTH)
						end
						expect(Coast.depthAt(data, x, z)).toBeNear(expected, 1e-9)
					end
				end
			end
		)
	end)
end
