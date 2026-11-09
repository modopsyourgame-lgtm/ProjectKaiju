--!nonstrict
-- 3b단계 build-logic: TimeSlicer(시간 분할기). 계약: docs/stages/stage-3b.md §3.5.
-- 사양: "무거운 반복이 서버를 멈추지 않도록 일정 시간·일정 작업 수마다 양보한다 / 시계·양보는 주입한다 / 배치로 나눈다".
return function(t)
	local TimeSlicer = t.load("shared/Logic/TimeSlicer")
	local expect = t.expect

	-- 가짜 시계(수동으로 흘려보냄)와 양보 기록. 양보 중에 시계를 흘려보내는 옵션(yieldCost)도 있다.
	local function newWorld(overrides)
		local world = { Now = 0, Yields = 0, YieldCost = 0 }
		local opts = {
			Budget = 0.008,
			Clock = function()
				return world.Now
			end,
			Yield = function()
				world.Yields += 1
				world.Now += world.YieldCost
			end,
		}
		for key, value in overrides or {} do
			opts[key] = value
		end
		world.Slicer = TimeSlicer.new(opts)
		return world
	end

	t.describe("시간 기준 양보", function()
		t.test("예산 시간보다 적게 일하면 양보하지 않는다", function()
			local world = newWorld()
			world.Now = 0.007
			expect(world.Slicer:step()).toBe(false)
			expect(world.Yields).toBe(0)
			expect(world.Slicer.Yields).toBe(0)
		end)

		t.test("누적 시간이 예산에 닿으면(>=) 양보하고 true 를 돌려준다", function()
			local world = newWorld()
			world.Now = 0.008
			expect(world.Slicer:step()).toBe(true)
			expect(world.Yields).toBe(1)
			expect(world.Slicer.Yields).toBe(1)
		end)

		t.test("양보하면 새 조각이 시작되어 다시 예산만큼 일해야 양보한다", function()
			local world = newWorld()
			world.Now = 0.010
			expect(world.Slicer:step()).toBe(true)
			world.Now = 0.017 -- 새 조각 시작(0.010)으로부터 0.007
			expect(world.Slicer:step()).toBe(false)
			world.Now = 0.02
			expect(world.Slicer:step()).toBe(true)
			expect(world.Yields).toBe(2)
		end)

		t.test(
			"새 조각의 시작 시각은 양보에서 돌아온 뒤의 시계다(양보 시간은 일한 시간이 아니다)",
			function()
				local world = newWorld()
				world.YieldCost = 1 -- 양보 한 번이 1초 걸린다
				world.Now = 0.008
				expect(world.Slicer:step()).toBe(true)
				expect(world.Now).toBe(1.008)
				expect(world.Slicer:step()).toBe(false) -- 새 조각은 1.008 에서 시작했다
			end
		)

		t.test("새 조각은 생성 시점에 시작한다(생성 전 시각은 무관)", function()
			local clock = 100
			local yields = 0
			local slicer = TimeSlicer.new({
				Budget = 1,
				Clock = function()
					return clock
				end,
				Yield = function()
					yields += 1
				end,
			})
			clock = 100.5
			expect(slicer:step()).toBe(false)
			clock = 101
			expect(slicer:step()).toBe(true)
			expect(yields).toBe(1)
		end)
	end)

	t.describe("작업 수 기준 양보", function()
		t.test("시계가 멈춰도 MaxStepsPerSlice 번째 step 에서 양보한다", function()
			local world = newWorld({ MaxStepsPerSlice = 3 })
			expect(world.Slicer:step()).toBe(false)
			expect(world.Slicer:step()).toBe(false)
			expect(world.Slicer:step()).toBe(true)
			expect(world.Yields).toBe(1)
		end)

		t.test("step(n) 은 n 개를 한꺼번에 센다", function()
			local world = newWorld({ MaxStepsPerSlice = 10 })
			expect(world.Slicer:step(9)).toBe(false)
			expect(world.Slicer:step(2)).toBe(true) -- 합계 11 >= 10
			expect(world.Slicer.Steps).toBe(11)
		end)

		t.test("MaxStepsPerSlice 가 없으면 시계만 본다", function()
			local world = newWorld()
			for _ = 1, 1000 do
				expect(world.Slicer:step()).toBe(false)
			end
			expect(world.Yields).toBe(0)
			expect(world.Slicer.Steps).toBe(1000)
		end)

		t.test("양보하면 조각의 작업 수가 0 부터 다시 센다", function()
			local world = newWorld({ MaxStepsPerSlice = 2 })
			local yielded = {}
			for i = 1, 6 do
				yielded[i] = world.Slicer:step()
			end
			expect(yielded).toEqual({ false, true, false, true, false, true })
			expect(world.Yields).toBe(3)
		end)
	end)

	t.describe("무조건 양보", function()
		t.test("yieldNow 는 예산과 무관하게 양보하고 새 조각을 시작한다", function()
			local world = newWorld({ MaxStepsPerSlice = 2 })
			expect(world.Slicer:step()).toBe(false)
			world.Slicer:yieldNow()
			expect(world.Yields).toBe(1)
			expect(world.Slicer.Yields).toBe(1)
			expect(world.Slicer:step()).toBe(false) -- 조각의 작업 수가 0 부터 다시
		end)
	end)

	t.describe("오류 경로", function()
		local function opts(change)
			local base = {
				Budget = 0.008,
				Clock = function()
					return 0
				end,
				Yield = function() end,
			}
			for key, value in change do
				base[key] = value
			end
			return base
		end

		t.test("Budget 이 0 이하이거나 숫자가 아니면 error", function()
			expect(function()
				TimeSlicer.new(opts({ Budget = 0 }))
			end).toThrow("Budget")
			expect(function()
				TimeSlicer.new(opts({ Budget = -1 }))
			end).toThrow("Budget")
			expect(function()
				TimeSlicer.new(opts({ Budget = "a" }))
			end).toThrow("Budget")
			expect(function()
				TimeSlicer.new(opts({ Budget = 0 / 0 }))
			end).toThrow("Budget")
		end)

		t.test("Clock / Yield 가 함수가 아니면 error", function()
			expect(function()
				TimeSlicer.new(opts({ Clock = 1 }))
			end).toThrow("Clock")
			expect(function()
				TimeSlicer.new(opts({ Yield = false }))
			end).toThrow("Yield")
		end)

		t.test("MaxStepsPerSlice 가 1 미만이면 error", function()
			expect(function()
				TimeSlicer.new(opts({ MaxStepsPerSlice = 0 }))
			end).toThrow("MaxStepsPerSlice")
		end)

		t.test("step 의 작업 수가 양수가 아니면 error", function()
			local slicer = TimeSlicer.new(opts({}))
			expect(function()
				slicer:step(0)
			end).toThrow("양수")
			expect(function()
				slicer:step(-1)
			end).toThrow("양수")
		end)
	end)

	t.describe("배치 나누기", function()
		local cases = {
			{ total = 0, size = 5, want = {} },
			{ total = 1, size = 5, want = { { 1, 1 } } },
			{ total = 5, size = 5, want = { { 1, 5 } } },
			{ total = 6, size = 5, want = { { 1, 5 }, { 6, 6 } } },
			{ total = 10, size = 5, want = { { 1, 5 }, { 6, 10 } } },
			{ total = 7, size = 1, want = { { 1, 1 }, { 2, 2 }, { 3, 3 }, { 4, 4 }, { 5, 5 }, { 6, 6 }, { 7, 7 } } },
			{ total = 3, size = 100, want = { { 1, 3 } } },
		}
		for _, case in cases do
			t.test(
				string.format(
					"batches(%d, %d) 는 1-기반 [first, last] 구간으로 나눈다",
					case.total,
					case.size
				),
				function()
					expect(TimeSlicer.batches(case.total, case.size)).toEqual(case.want)
				end
			)
		end

		t.test("구간은 빈틈·겹침 없이 1..total 을 덮는다(큰 수)", function()
			local ranges = TimeSlicer.batches(9437, 400)
			local nextFirst = 1
			for _, range in ranges do
				expect(range[1]).toBe(nextFirst)
				expect(range[2] - range[1] + 1).toBeLessThanOrEqual(400)
				nextFirst = range[2] + 1
			end
			expect(nextFirst).toBe(9438)
			expect(#ranges).toBe(24)
		end)

		t.test("batchSize 가 1 미만이면 error", function()
			expect(function()
				TimeSlicer.batches(10, 0)
			end).toThrow("batchSize")
			expect(function()
				TimeSlicer.batches(10, -3)
			end).toThrow("batchSize")
		end)
	end)
end
