--!nonstrict
-- 9a destruct-logic: Logic/RestorePlan — 첫 파괴 시각·30분 복구·분할 상한·가장 오래된 것 먼저 즉시 복구. 계약: docs/stages/stage-9a.md §3.5·§9.2, 결정 D-219·D-223.
-- 사양 문장: "파괴된 건물은 30분 뒤 원상 복구한다." 시험이 쓰는 설정은 이 파일 안의 고정값이다.
return function(t)
	local expect = t.expect
	local R = t.load("shared/Logic/RestorePlan")

	local CFG = { RestoreSeconds = 1800, MaxFractured = 3, MaxWeight = 1000 }
	local TIMED = { Timed = true, Evictable = true, Weight = 100 }
	local BASE = { Timed = false, Evictable = false, Weight = 0 }

	local function with(base, extra)
		local value = table.clone(base)
		for key, v in extra do
			value[key] = v
		end
		return value
	end

	t.describe("첫 파괴 시각과 30분 복구", function()
		t.test("새 건물은 IsNew, 복구 시각 = 첫 파괴 + RestoreSeconds", function()
			local plan = R.new()
			local result = R.markDamaged(plan, CFG, "b1", 100, TIMED)
			expect(result).toEqual({ IsNew = true, Evict = {} })
			expect(R.has(plan, "b1")).toBe(true)
			expect(R.restoreAt(plan, CFG, "b1")).toBe(1900)
			expect(R.remaining(plan, CFG, "b1", 400)).toBe(1500)
			expect(R.remaining(plan, CFG, "b1", 5000)).toBe(0)
			expect(R.restoreAt(plan, CFG, "nope")).toBeNil()
			expect(R.remaining(plan, CFG, "nope", 0)).toBeNil()
		end)

		t.test("추가 피해는 복구를 늘리지 않는다(이미 있으면 변화 없음)", function()
			local plan = R.new()
			R.markDamaged(plan, CFG, "b1", 100, TIMED)
			local again = R.markDamaged(plan, CFG, "b1", 1500, with(TIMED, { Weight = 5000 }))
			expect(again).toEqual({ IsNew = false, Evict = {} })
			expect(R.restoreAt(plan, CFG, "b1")).toBe(1900)
			expect(R.evictableWeight(plan)).toBe(100) -- Weight 도 처음 값 그대로
			expect(R.count(plan)).toBe(1)
		end)

		t.test("복구 경계 포함: 1799.999 초엔 유지, 정확히 1800 초에 복구 대상", function()
			local plan = R.new()
			R.markDamaged(plan, CFG, "b1", 100, TIMED)
			expect(R.due(plan, CFG, 1899.999)).toEqual({})
			expect(R.due(plan, CFG, 1900)).toEqual({ "b1" })
			expect(R.due(plan, CFG, 99999)).toEqual({ "b1" })
			expect(R.has(plan, "b1")).toBe(true) -- due 는 지우지 않는다
		end)

		t.test(
			"release 후에는 같은 건물이 다시 새 건물로 등록되고 시각도 새로 시작",
			function()
				local plan = R.new()
				R.markDamaged(plan, CFG, "b1", 100, TIMED)
				expect(R.release(plan, "b1")).toBe(true)
				expect(R.release(plan, "b1")).toBe(false)
				expect(R.markDamaged(plan, CFG, "b1", 2000, TIMED).IsNew).toBe(true)
				expect(R.restoreAt(plan, CFG, "b1")).toBe(3800)
			end
		)

		t.test("due 는 먼저 파괴된 순(같으면 등록 순)", function()
			local plan = R.new()
			local roomy = with(CFG, { MaxFractured = 10 })
			R.markDamaged(plan, roomy, "late", 500, TIMED)
			R.markDamaged(plan, roomy, "early", 100, TIMED)
			R.markDamaged(plan, roomy, "tie1", 300, with(TIMED, { Weight = 1 }))
			R.markDamaged(plan, roomy, "tie2", 300, with(TIMED, { Weight = 1 }))
			expect(R.due(plan, roomy, 10000)).toEqual({ "early", "tie1", "tie2", "late" })
			expect(R.ids(plan)).toEqual({ "early", "tie1", "tie2", "late" })
		end)

		t.test(
			"Timed = false(기지 구조물)는 due·restoreAt 에 나오지 않고 상한도 세지 않는다",
			function()
				local plan = R.new()
				R.markDamaged(plan, CFG, "hq", 0, BASE)
				expect(R.due(plan, CFG, 1e9)).toEqual({})
				expect(R.restoreAt(plan, CFG, "hq")).toBeNil()
				expect(R.remaining(plan, CFG, "hq", 0)).toBeNil()
				expect({ R.has(plan, "hq"), R.count(plan), R.evictableCount(plan), R.evictableWeight(plan) }).toEqual({
					true,
					1,
					0,
					0,
				})
				for k = 1, 5 do
					expect(R.markDamaged(plan, CFG, "s" .. k, 0, BASE).Evict).toEqual({})
				end
			end
		)

		t.test(
			"서버 시계가 뒤로 점프하면 복구 대기가 RestoreSeconds 를 넘지 않게 낮춘다",
			function()
				local plan = R.new()
				R.markDamaged(plan, CFG, "b1", 1000, TIMED)
				expect(R.due(plan, CFG, 200)).toEqual({}) -- 시각이 1000 → 200 으로 낮아진다
				expect(R.restoreAt(plan, CFG, "b1")).toBe(2000)
				expect(R.due(plan, CFG, 2000)).toEqual({ "b1" })
			end
		)

		t.test("clear: 전부 지운다", function()
			local plan = R.new()
			R.markDamaged(plan, CFG, "a", 0, TIMED)
			R.markDamaged(plan, CFG, "hq", 0, BASE)
			R.clear(plan)
			expect({ R.count(plan), R.has(plan, "a"), R.ids(plan) }).toEqual({ 0, false, {} })
		end)

		t.test("잘못된 설정은 error, 비유한 now 는 변화 없음", function()
			local plan = R.new()
			expect(function()
				R.markDamaged(plan, { RestoreSeconds = 0, MaxFractured = 3, MaxWeight = 10 }, "a", 0, TIMED)
				R.due(plan, { RestoreSeconds = 0, MaxFractured = 3, MaxWeight = 10 }, 5)
			end).toThrow("RestoreSeconds")
			expect(function()
				R.markDamaged(plan, { RestoreSeconds = 1, MaxFractured = 0 / 0, MaxWeight = 10 }, "a", 0, TIMED)
			end).toThrow("MaxFractured")
			local fresh = R.new()
			expect(R.markDamaged(fresh, CFG, "a", 0 / 0, TIMED)).toEqual({ IsNew = false, Evict = {} })
			expect(R.count(fresh)).toBe(0)
			R.markDamaged(fresh, CFG, "a", 0, TIMED)
			expect(R.due(fresh, CFG, math.huge)).toEqual({})
		end)
	end)

	t.describe("분할 상한: 초과하면 방금 등록한 것을 뺀 가장 오래된 것부터 Evict", function()
		t.test(
			"개수 상한(MaxFractured 3): 4번째 등록 → 가장 오래된 1개 Evict, 방금 것은 유지",
			function()
				local plan = R.new()
				local small = with(TIMED, { Weight = 1 })
				R.markDamaged(plan, CFG, "a", 30, small)
				R.markDamaged(plan, CFG, "b", 10, small)
				R.markDamaged(plan, CFG, "c", 20, small)
				local result = R.markDamaged(plan, CFG, "d", 40, small)
				expect(result).toEqual({ IsNew = true, Evict = { "b" } })
				expect(R.ids(plan)).toEqual({ "c", "a", "d" })
				expect(R.has(plan, "b")).toBe(false) -- Plan 에서도 지워진다
			end
		)

		t.test("가장 오래된 것이 같으면 Seq(등록 순)가 작은 것", function()
			local plan = R.new()
			local small = with(TIMED, { Weight = 1 })
			R.markDamaged(plan, CFG, "x", 10, small)
			R.markDamaged(plan, CFG, "y", 10, small)
			R.markDamaged(plan, CFG, "z", 10, small)
			expect(R.markDamaged(plan, CFG, "w", 10, small).Evict).toEqual({ "x" })
		end)

		t.test(
			"Weight 상한(MaxWeight 1000): 합이 넘으면 오래된 것부터 필요한 만큼 여럿 Evict",
			function()
				local plan = R.new()
				R.markDamaged(plan, CFG, "a", 1, with(TIMED, { Weight = 400 }))
				R.markDamaged(plan, CFG, "b", 2, with(TIMED, { Weight = 400 }))
				local result = R.markDamaged(plan, CFG, "big", 3, with(TIMED, { Weight = 900 }))
				expect(result.Evict).toEqual({ "a", "b" }) -- 400 + 400 + 900 → a 빼도 1300 → b 도 뺀다
				expect(R.ids(plan)).toEqual({ "big" })
				expect(R.evictableWeight(plan)).toBe(900)
			end
		)

		t.test("방금 등록한 항목 하나만으로 한도를 넘어도 그 항목은 남긴다", function()
			local plan = R.new()
			local result = R.markDamaged(plan, CFG, "huge", 1, with(TIMED, { Weight = 5000 }))
			expect(result).toEqual({ IsNew = true, Evict = {} })
			expect(R.has(plan, "huge")).toBe(true)
		end)

		t.test("Evictable = false 는 강제 복구 대상이 아니다(Timed 여도)", function()
			local plan = R.new()
			local pinned = { Timed = true, Evictable = false, Weight = 900 }
			R.markDamaged(plan, CFG, "pin", 1, pinned)
			R.markDamaged(plan, CFG, "a", 2, with(TIMED, { Weight = 200 }))
			local result = R.markDamaged(plan, CFG, "b", 3, with(TIMED, { Weight = 900 }))
			expect(result.Evict).toEqual({ "a" }) -- pin 은 세지도 뽑히지도 않는다: a(200) + b(900) > 1000 이라 a 만
			expect(R.has(plan, "pin")).toBe(true)
			expect(R.evictableCount(plan)).toBe(1)
		end)

		t.test(
			"Evict 된 id 를 연결부가 복구한 뒤 다시 피해를 받으면 새 건물로 등록된다",
			function()
				local plan = R.new()
				local small = with(TIMED, { Weight = 1 })
				for k = 1, 4 do
					R.markDamaged(plan, CFG, "s" .. k, k, small)
				end
				expect(R.has(plan, "s1")).toBe(false)
				expect(R.markDamaged(plan, CFG, "s1", 100, small).IsNew).toBe(true)
			end
		)
	end)
end
