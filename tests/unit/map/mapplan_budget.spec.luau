--!nonstrict
-- 3a단계 plan: 개체 수 상한·생성 시간 상한·Stats 일관성(예산). 계약: docs/stages/stage-3a.md §3.8(Stats)·§3.10(시간)·§9.
-- "기본 설정 전체 생성은 plan 스펙에서 한 번만(캐시)": 다른 plan 스펙과 같은 계획을 공유한다.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local expect = t.expect
	local cfg = TestConfig.default()

	-- Config 모듈은 require 캐시를 공유하므로, 값을 바꾸는 시험은 항상 깊은 복사본으로 한다
	local function copyOf(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for k, v in value do
			copy[k] = copyOf(v)
		end
		return copy
	end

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

	-- 단계 시작 시각을 기록하며 만든다(단계별 시간 목표 확인용)
	local function getFull()
		return cached("full", function()
			local startedAt = os.clock()
			local marks = {}
			local plan = MapPlan.build(cfg, {
				Kit = Kit,
				Progress = function(phase)
					table.insert(marks, { Phase = phase, At = os.clock() })
				end,
			})
			local finishedAt = os.clock()
			return { Plan = plan, Seconds = finishedAt - startedAt, Marks = marks, FinishedAt = finishedAt }
		end)
	end

	local function countBytes(text, byte)
		local _, count = string.gsub(text, string.char(byte), "")
		return count
	end

	t.describe("생성 시간 상한", function()
		t.test("Lune 에서 기본 설정 전체 생성이 Budget.MaxBuildSeconds 이하다", function()
			local entry = getFull()
			expect(entry.Seconds).toBeLessThanOrEqual(cfg.Budget.MaxBuildSeconds)
		end)

		t.test("단계별 목표: geo ≤ 3초 · height ≤ 3초 · roads ≤ 4초 · layout ≤ 8초", function()
			local entry = getFull()
			if entry.Marks == nil then
				return -- 다른 스펙이 먼저 만든 캐시(단계 시각 없음)
			end
			local at = {}
			for _, mark in entry.Marks do
				table.insert(at, mark.At)
			end
			table.insert(at, entry.FinishedAt)
			-- 단계 시작 시각 8개(D-377 2단계: 높이 단계 ②b·③b 추가) + 끝: 1 ① geo, 2 ② layout, 3 ②b height, 4 ③ roads, 5 ③b height, 6 ④ layout, 7 ⑤ layout, 8 ⑥ plan, 9 끝
			expect(#at).toBe(9)
			local names = { "① ", "② ", "②b ", "③ ", "③b ", "④ ", "⑤ ", "⑥ " }
			for i, name in names do
				-- 번호 위치가 어긋나면(단계가 더 생기거나 순서가 바뀌면) 아래 구간 계산이 엉뚱한 단계를 재지 않게 여기서 알린다
				expect(string.sub(entry.Marks[i].Phase, 1, #name)).toBe(name)
			end
			expect(at[2] - at[1]).toBeLessThanOrEqual(3) -- ① geo
			expect((at[4] - at[3]) + (at[6] - at[5])).toBeLessThanOrEqual(3) -- ②b + ③b height(자연 높이·평탄지·도로 단면)
			expect(at[5] - at[4]).toBeLessThanOrEqual(4) -- ③ roads
			expect((at[3] - at[2]) + (at[8] - at[6])).toBeLessThanOrEqual(8) -- ② + ④ + ⑤ layout
		end)

		t.test(
			"기본 설정 계획에 Yield 를 주면 시간 분할 지점(ctx.Step)이 YieldEvery 마다 한 번 이상 불린다",
			function()
				local yields = 0
				local plan = MapPlan.build(cfg, {
					Kit = Kit,
					Yield = function()
						yields += 1
					end,
				})
				expect(yields).toBeGreaterThan(0)
				expect(plan.Hash).toBe(getFull().Plan.Hash)
			end
		)
	end)

	t.describe("개체 수 상한(Budget)", function()
		t.test("건물 ≤ MaxBuildings, 예상 파트 수 ≤ MaxEstimatedParts", function()
			local plan = getFull().Plan
			expect(#plan.Buildings).toBeLessThanOrEqual(cfg.Budget.MaxBuildings)
			expect(plan.Stats.Buildings.EstimatedParts).toBeLessThanOrEqual(cfg.Budget.MaxEstimatedParts)
		end)

		t.test(
			"도로 선분 ≤ MaxRoadSegments, 다리 ≤ MaxBridges, 나무 ≤ MaxTrees, 차량 지점 ≤ MaxVehicleSpawns",
			function()
				local plan = getFull().Plan
				expect(#plan.Roads.Segments).toBeLessThanOrEqual(cfg.Budget.MaxRoadSegments)
				expect(#plan.Roads.Bridges).toBeLessThanOrEqual(cfg.Budget.MaxBridges)
				expect(#plan.Trees).toBeLessThanOrEqual(cfg.Forest.MaxTrees)
				expect(#plan.Spawn.Vehicles).toBeLessThanOrEqual(cfg.Spawn.MaxVehicleSpawns)
			end
		)

		t.test(
			"예산을 줄이면 validate 가 위반으로 보고한다(경계: 상한과 같으면 통과, 하나 줄이면 위반)",
			function()
				local plan = getFull().Plan
				local at = copyOf(cfg)
				at.Budget.MaxBuildings = #plan.Buildings
				at.Budget.MaxEstimatedParts = plan.Stats.Buildings.EstimatedParts
				at.Budget.MaxRoadSegments = #plan.Roads.Segments
				at.Budget.MaxBridges = #plan.Roads.Bridges
				expect(MapPlan.validate(plan, at, Kit)).toEqual({})
				local over = copyOf(cfg)
				over.Budget.MaxBuildings = #plan.Buildings - 1
				over.Budget.MaxEstimatedParts = plan.Stats.Buildings.EstimatedParts - 1
				over.Budget.MaxRoadSegments = #plan.Roads.Segments - 1
				over.Budget.MaxBridges = #plan.Roads.Bridges - 1
				local problems = table.concat(MapPlan.validate(plan, over, Kit), "\n")
				for _, key in
					{ "Budget.MaxBuildings", "Budget.MaxEstimatedParts", "Budget.MaxRoadSegments", "Budget.MaxBridges" }
				do
					expect(string.find(problems, key, 1, true) ~= nil).toBe(true)
				end
			end
		)
	end)

	t.describe("Stats 일관성", function()
		t.test("건물: 합계 = 종류별 합 = Buildings 길이, 예상 파트 = Σ EstParts", function()
			local plan = getFull().Plan
			local stats = plan.Stats.Buildings
			expect(stats.Total).toBe(#plan.Buildings)
			local sum, parts = 0, 0
			for _, count in stats.ByKind do
				sum += count
			end
			for _, b in plan.Buildings do
				parts += b.EstParts
			end
			expect(sum).toBe(stats.Total)
			expect(stats.EstimatedParts).toBe(parts)
		end)

		t.test("마을·집·나무·스폰 개수가 계획 표의 길이와 같다", function()
			local plan = getFull().Plan
			local stats = plan.Stats
			local houses = 0
			for _, b in plan.Buildings do
				if b.Kind == "House" then
					houses += 1
				end
			end
			expect(stats.Towns).toEqual({ Count = #plan.Towns, Houses = houses })
			expect(stats.Trees).toBe(#plan.Trees)
			expect(stats.Spawn).toEqual({
				Military = #plan.Spawn.Military,
				Civilian = #plan.Spawn.Civilian,
				Monster = #plan.Spawn.Monster,
				Vehicles = #plan.Spawn.Vehicles,
			})
		end)

		t.test("도로: 선분·다리 수, 최장 다리 = 다리 Length 의 최댓값, 길이 > 0", function()
			local plan = getFull().Plan
			local roads = plan.Stats.Roads
			local longest = 0
			for _, bridge in plan.Roads.Bridges do
				longest = math.max(longest, bridge.Length)
			end
			expect(roads.Segments).toBe(#plan.Roads.Segments)
			expect(roads.Bridges).toBe(#plan.Roads.Bridges)
			expect(roads.LongestBridge).toBeNear(longest, 0.01)
			expect(roads.LongestBridge).toBeLessThanOrEqual(cfg.MaxBridgeLength)
			expect(roads.LengthStuds).toBeGreaterThan(0)
		end)

		t.test("기지: 수·기지별 HP 합계 = Config 구조물 Hp 의 합(부두 포함)", function()
			local plan = getFull().Plan
			local stats = plan.Stats.Bases
			expect(stats.Count).toBe(5)
			local total = 0
			for _, def in cfg.Bases do
				local kind = cfg.BaseKinds[def.Kind]
				local hp = 0
				for _, structure in kind.Structures do
					hp += structure.Hp
				end
				if kind.Pier ~= nil then
					hp += kind.Pier.Hp
				end
				expect(stats.ByBase[def.Id]).toBe(hp)
				total += hp
			end
			expect(stats.TotalMaxHp).toBe(total)
		end)

		t.test("물: 셀 수는 Class 문자열을 직접 센 값, 항행 구간 길이 > 0", function()
			local plan = getFull().Plan
			local water = plan.Terrain.Water
			local stats = plan.Stats.Water
			expect(stats.SeaCells).toBe(countBytes(water.Class, 1))
			expect(stats.RiverNavigableCells).toBe(countBytes(water.Class, 2))
			expect(stats.RiverNarrowCells).toBe(countBytes(water.Class, 3))
			expect(stats.SeaCells).toBeGreaterThan(0)
			expect(stats.RiverNavigableCells).toBeGreaterThan(0)
			expect(stats.RiverNarrowCells).toBeGreaterThan(0)
			expect(stats.NavigableReachLength).toBeGreaterThan(0)
		end)

		t.test("숲 비율은 0 < 비율 < 1 이다(숲 규칙을 만족하는 육지 비율)", function()
			local fraction = getFull().Plan.Stats.ForestAreaFraction
			expect(fraction).toBeGreaterThan(0)
			expect(fraction).toBeLessThan(1)
		end)

		t.test(
			"Stats 에는 시간·환경 값이 없다(숫자·표만, 해시가 환경에 흔들리지 않는다)",
			function()
				local function check(value, path)
					if type(value) == "table" then
						for key, child in value do
							expect(type(key) == "string").toBe(true)
							check(child, path .. "." .. key)
						end
					else
						expect(type(value)).toBe("number")
					end
				end
				check(getFull().Plan.Stats, "Stats")
			end
		)

		t.test(
			"kit 없이 computeStats 를 부르면 기존 plan.Stats 의 숲 비율을 쓴다(나머지는 같다)",
			function()
				local plan = getFull().Plan
				expect(MapPlan.computeStats(plan, cfg)).toEqual(plan.Stats)
			end
		)
	end)
end
