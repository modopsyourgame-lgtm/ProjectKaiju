--!nonstrict
-- 8단계 base-logic: Logic/BaseStatus 반파·재건 상태 기계. 계약: docs/stages/stage-8.md §3.2·§9.2, 결정 D-203·D-205.
-- 사양 문장: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다."
-- 시험이 쓰는 설정은 이 파일 안의 고정값이다(사양 값 0.5·1800 과 같게 둔다).
return function(t)
	local expect = t.expect
	local Status = t.load("shared/Logic/BaseStatus")

	local CFG = { HalfDestroyedRatio = 0.5, RebuildSeconds = 1800 }

	t.describe("반파 진입: HP 합계 50% 이하", function()
		t.test("처음은 Intact 이고 50% 초과면 반파가 아니다", function()
			local status = Status.new()
			expect(status).toEqual({ State = "Intact" })
			expect(Status.isHalfDestroyed(status)).toBe(false)
			local after, event = Status.onRatio(CFG, status, 0.5000001, 100)
			expect(event).toBeNil()
			expect(after).toBe(status)
		end)

		t.test("정확히 50% 도 반파(경계 포함): RebuildAt = now + 1800, EnteredAt = now", function()
			local after, event = Status.onRatio(CFG, Status.new(), 0.5, 100)
			expect(event).toBe("HalfDestroyed")
			expect(after).toEqual({ State = "HalfDestroyed", RebuildAt = 1900, EnteredAt = 100 })
			expect(Status.isHalfDestroyed(after)).toBe(true)
		end)

		t.test("50% 미만·0 이하(음수)도 반파", function()
			for _, ratio in { 0.49, 0, -1 } do
				local _, event = Status.onRatio(CFG, Status.new(), ratio, 5)
				expect({ ratio, event }).toEqual({ ratio, "HalfDestroyed" })
			end
		end)

		t.test(
			"진입은 한 번뿐: 반파 중 추가 피해(ratio 0 까지)·ratio 회복도 상태·타이머가 그대로, event 없음",
			function()
				local half = Status.onRatio(CFG, Status.new(), 0.5, 100)
				for _, ratio in { 0.3, 0, 0.9, 1 } do
					local after, event = Status.onRatio(CFG, half, ratio, 700)
					expect({ ratio, event, after.RebuildAt, after.EnteredAt }).toEqual({ ratio, nil, 1900, 100 })
					expect(after).toBe(half)
				end
			end
		)

		t.test("비정상 ratio(NaN·무한)·비유한 now 는 진입하지 않는다(상태 그대로)", function()
			local fresh = Status.new()
			for _, ratio in { 0 / 0, math.huge, -math.huge } do
				local after, event = Status.onRatio(CFG, fresh, ratio, 10)
				expect({ event, after }).toEqual({ nil, fresh })
			end
			for _, now in { 0 / 0, math.huge, -math.huge } do
				local after, event = Status.onRatio(CFG, fresh, 0.1, now)
				expect({ event, after }).toEqual({ nil, fresh })
			end
		end)

		t.test("입력 Status 를 바꾸지 않는다", function()
			local fresh = Status.new()
			Status.onRatio(CFG, fresh, 0.1, 10)
			expect(fresh).toEqual({ State = "Intact" })
		end)
	end)

	t.describe("30분 뒤 재건", function()
		local half = Status.onRatio(CFG, Status.new(), 0.4, 1000)

		t.test("RebuildAt 직전(29분 59초)에는 반파 유지, event 없음", function()
			local after, event = Status.check(CFG, half, 1000 + 1799)
			expect(event).toBeNil()
			expect(after).toBe(half)
		end)

		t.test("정확히 RebuildAt 에 재건(경계 포함): Intact + Rebuilt, 한 번만", function()
			local after, event = Status.check(CFG, half, 2800)
			expect(event).toBe("Rebuilt")
			expect(after).toEqual({ State = "Intact" })
			local again, againEvent = Status.check(CFG, after, 99999)
			expect(againEvent).toBeNil()
			expect(again).toBe(after)
		end)

		t.test("한참 지난 뒤에 확인해도 Rebuilt 한 번", function()
			local after, event = Status.check(CFG, half, 1e6)
			expect({ after.State, event }).toEqual({ "Intact", "Rebuilt" })
		end)

		t.test("재건 뒤 다시 반파가 될 수 있다(새 RebuildAt)", function()
			local rebuilt = Status.check(CFG, half, 2800)
			local second, event = Status.onRatio(CFG, rebuilt, 0.5, 3000)
			expect(event).toBe("HalfDestroyed")
			expect(second.RebuildAt).toBe(4800)
		end)

		t.test("Intact 에서 check 는 아무 일도 없다", function()
			local fresh = Status.new()
			local after, event = Status.check(CFG, fresh, 123)
			expect({ after, event }).toEqual({ fresh, nil })
		end)

		t.test("비유한 now 는 그대로", function()
			for _, now in { 0 / 0, math.huge, -math.huge } do
				local after, event = Status.check(CFG, half, now)
				expect({ event, after }).toEqual({ nil, half })
			end
		end)

		t.test(
			"시계가 뒤로 가서 대기가 RebuildSeconds 를 넘으면 now + RebuildSeconds 로 줄인다(event 없음)",
			function()
				local after, event = Status.check(CFG, half, 100)
				expect(event).toBeNil()
				expect(after).toEqual({ State = "HalfDestroyed", RebuildAt = 1900, EnteredAt = 100 })
				-- 정확히 RebuildSeconds 만큼 남은 것은 정상 대기라 그대로
				local exact = Status.check(CFG, half, 1000)
				expect(exact).toBe(half)
			end
		)
	end)

	t.describe("remaining", function()
		local half = Status.onRatio(CFG, Status.new(), 0.1, 1000)

		t.test("반파 중에는 max(0, RebuildAt - now)", function()
			expect(Status.remaining(half, 1000)).toBe(1800)
			expect(Status.remaining(half, 2500)).toBe(300)
			expect(Status.remaining(half, 2800)).toBe(0)
			expect(Status.remaining(half, 5000)).toBe(0)
		end)

		t.test("Intact·비유한 now 는 0", function()
			expect(Status.remaining(Status.new(), 10)).toBe(0)
			expect(Status.remaining(half, 0 / 0)).toBe(0)
			expect(Status.remaining(half, math.huge)).toBe(0)
		end)
	end)

	t.describe("설정 오류는 error", function()
		t.test("비유한·범위 밖 HalfDestroyedRatio, 비양수 RebuildSeconds", function()
			local bad = {
				{ HalfDestroyedRatio = 0, RebuildSeconds = 1800 },
				{ HalfDestroyedRatio = 1.1, RebuildSeconds = 1800 },
				{ HalfDestroyedRatio = 0 / 0, RebuildSeconds = 1800 },
				{ HalfDestroyedRatio = 0.5, RebuildSeconds = 0 },
				{ HalfDestroyedRatio = 0.5, RebuildSeconds = -1 },
				{ HalfDestroyedRatio = 0.5, RebuildSeconds = math.huge },
			}
			for index, cfg in bad do
				expect({ index, (pcall(Status.onRatio, cfg, Status.new(), 0.1, 1)) }).toEqual({ index, false })
				expect({ index, (pcall(Status.check, cfg, Status.new(), 1)) }).toEqual({ index, false })
			end
		end)
	end)
end
