--!nonstrict
-- 3a단계 plan: 같은 시드 → 같은 계획 해시, 다른 시드 → 다른 해시(D-055). 계약: docs/stages/stage-3a.md §9.
-- "지형과 물은 … 시드를 고정해 다시 실행해도 같은 결과가 나오게 한다."
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local PlanHash = t.load("shared/Logic/PlanHash")
	local expect = t.expect

	local function build(cfg, extra)
		local opts = { Kit = Kit }
		for key, value in extra or {} do
			opts[key] = value
		end
		return MapPlan.build(cfg, opts)
	end

	-- 스펙 파일 사이에서 같은 계획을 다시 만들지 않도록 한 번만 만든다
	-- selene: allow(global_usage)
	local function cached(name, make)
		local store = _G.__ProjectKaijuMapPlanSpecCache
		if store == nil then
			store = {}
			_G.__ProjectKaijuMapPlanSpecCache = store
		end
		if store[name] == nil then
			store[name] = make()
		end
		return store[name]
	end

	local fastCfg = TestConfig.fast()

	t.describe("같은 시드로 다시 실행해도 같은 결과가 나온다", function()
		t.test("빠른 설정: 두 번 만든 계획의 해시·통계·건물·나무가 모두 같다", function()
			local a = build(fastCfg)
			local b = build(fastCfg)
			expect(a.Hash).toBe(b.Hash)
			expect(a.Stats).toEqual(b.Stats)
			expect(a.Buildings).toEqual(b.Buildings)
			expect(a.Trees).toEqual(b.Trees)
			expect(a.Roads).toEqual(b.Roads)
			expect(a.Spawn).toEqual(b.Spawn)
		end)

		t.test("기본 설정 전체: 두 번 만들어도 해시가 같다", function()
			local first = cached("full", function()
				local startedAt = os.clock()
				local plan = build(TestConfig.default())
				return { Plan = plan, Seconds = os.clock() - startedAt }
			end).Plan
			expect(build(TestConfig.default()).Hash).toBe(first.Hash)
		end)

		t.test("사이에 다른 시드를 만들어도 영향이 없다(전역 상태 없음: A, B, A)", function()
			local a1 = build(fastCfg).Hash
			local b = build(TestConfig.withSeed(fastCfg, 99)).Hash
			local a2 = build(fastCfg).Hash
			expect(a1).toBe(a2)
			expect(b).never.toBe(a1)
		end)

		t.test(
			"Hash 는 PlanHash.of(plan)(Hash 키 제외) 16자리 16진이고 계획을 고치면 달라진다",
			function()
				local plan = build(fastCfg)
				expect(#plan.Hash).toBe(16)
				expect(PlanHash.of(plan)).toBe(plan.Hash)
				local before = plan.Hash
				plan.Trees[1].x += 0.01
				expect(PlanHash.of(plan)).never.toBe(before)
				plan.Trees[1].x -= 0.01
				expect(PlanHash.of(plan)).toBe(before)
			end
		)

		t.test("cfg(Config.Map)를 고치지 않는다", function()
			local pristine = TestConfig.fast()
			local used = TestConfig.fast()
			build(used)
			expect(used).toEqual(pristine)
		end)
	end)

	t.describe("다른 시드 → 다른 계획 해시", function()
		t.test("시드 7340517 / +1 / +2 / 0 의 해시가 서로 다르다", function()
			local seen = {}
			local count = 0
			for _, seed in { fastCfg.Seed, fastCfg.Seed + 1, fastCfg.Seed + 2, 0 } do
				local plan = build(TestConfig.withSeed(fastCfg, seed))
				expect(plan.Seed).toBe(seed)
				expect(seen[plan.Hash]).toBeNil()
				seen[plan.Hash] = seed
				count += 1
			end
			expect(count).toBe(4)
		end)

		t.test(
			"시드가 다르면 마을 위치와 나무가 실제로 달라진다(해시만 바뀌는 것이 아니다)",
			function()
				local a = build(fastCfg)
				local b = build(TestConfig.withSeed(fastCfg, fastCfg.Seed + 1))
				expect(a.Towns[1].Center).never.toEqual(b.Towns[1].Center)
				expect(a.Trees[1]).never.toEqual(b.Trees[1])
			end
		)

		t.test(
			"시드와 무관한 것(해안·강·도시 구역·기지 위치)은 시드가 달라도 같다(사양 좌표)",
			function()
				local a = build(fastCfg)
				local b = build(TestConfig.withSeed(fastCfg, fastCfg.Seed + 1))
				expect(a.Terrain.Coast).toEqual(b.Terrain.Coast)
				expect(a.Terrain.Rivers).toEqual(b.Terrain.Rivers)
				expect(a.Terrain.Water).toEqual(b.Terrain.Water)
				expect(a.Zones).toEqual(b.Zones)
				for i, base in a.Bases do
					expect(base.Center).toEqual(b.Bases[i].Center)
				end
			end
		)
	end)

	t.describe("opts: 시간 분할(Yield)·진행 보고(Progress)는 결과를 바꾸지 않는다", function()
		t.test("Yield 는 YieldEvery 번 Step 마다 불리고 해시는 그대로다", function()
			local cfg = TestConfig.fast()
			cfg.Budget.YieldEvery = 5
			local yields = 0
			local plan = build(cfg, {
				Yield = function()
					yields += 1
				end,
			})
			expect(yields).toBeGreaterThan(0)
			expect(plan.Hash).toBe(build(fastCfg).Hash) -- YieldEvery 는 해시에 영향을 주지 않는다
		end)

		t.test("Progress 는 ① ~ ⑥ 단계 순서대로 한 번씩 불린다", function()
			local phases = {}
			build(fastCfg, {
				Progress = function(phase)
					table.insert(phases, phase)
				end,
			})
			expect(#phases).toBe(6)
			local circled = { "①", "②", "③", "④", "⑤", "⑥" }
			for i, mark in circled do
				expect(string.sub(phases[i], 1, #mark)).toBe(mark)
			end
		end)
	end)

	t.describe("오류 경로", function()
		t.test("Kit 이 없거나 모듈이 빠지면 어느 것이 없는지 알려 준다", function()
			expect(function()
				MapPlan.build(fastCfg, {} :: any)
			end).toThrow("Kit")
			local partial = {}
			for key, value in Kit do
				if key ~= "RoadNetwork" then
					partial[key] = value
				end
			end
			expect(function()
				MapPlan.build(fastCfg, { Kit = partial })
			end).toThrow("RoadNetwork")
		end)

		t.test(
			"opts.Validate 이면 불변식 위반을 error 로 알리고, 아니면 계획을 그대로 돌려준다",
			function()
				local strict = TestConfig.withSeed(TestConfig.default(), TestConfig.default().Seed) -- 깊은 복사본
				strict.Budget.MaxRoadSegments = 1 -- 도로 선분이 1개를 넘으면 예산 위반
				expect(function()
					build(strict, { Validate = true })
				end).toThrow("Budget.MaxRoadSegments")
				expect(#build(strict).Roads.Segments).toBeGreaterThan(1)
				expect(#build(TestConfig.default(), { Validate = true }).Hash).toBe(16)
			end
		)

		t.test("cfg 가 테이블이 아니면 오류", function()
			expect(function()
				MapPlan.build(nil :: any, { Kit = Kit })
			end).toThrow("cfg")
		end)
	end)
end
