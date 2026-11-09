--!nonstrict
return function(t)
	local Rng = t.load("shared/Util/Rng")

	-- 기준값은 JavaScript 참조 구현(mulberry32)으로 계산했다. Roblox 와 Lune 어디서나 같아야 한다.
	t.describe("Rng.float", function()
		t.test("시드 12345 의 처음 5개가 참조 구현과 같다", function()
			local rng = Rng.new(12345)
			local expected = { 0.979728267761, 0.306752264500, 0.484205421526, 0.817934412509, 0.509428369347 }
			for _, value in expected do
				t.expect(rng:float()).toBeNear(value, 1e-11)
			end
		end)

		t.test("시드 0 도 참조 구현과 같다", function()
			local rng = Rng.new(0)
			t.expect(rng:float()).toBeNear(0.266429208685, 1e-11)
			t.expect(rng:float()).toBeNear(0.000329745701, 1e-11)
		end)

		t.test("음수 시드는 2^32 를 더한 값과 같다", function()
			local a = Rng.new(-1)
			local b = Rng.new(4294967295)
			t.expect(a:float()).toBeNear(0.896422614111, 1e-11)
			t.expect(b:float()).toBeNear(0.896422614111, 1e-11)
		end)

		t.test("항상 [0, 1) 범위", function()
			local rng = Rng.new(7)
			for _ = 1, 2000 do
				local v = rng:float()
				t.expect(v).toBeGreaterThanOrEqual(0)
				t.expect(v).toBeLessThan(1)
			end
		end)
	end)

	t.describe("Rng.int / range / chance", function()
		t.test("int 는 양 끝을 포함한 범위 안의 정수", function()
			local rng = Rng.new(99)
			local seenMin, seenMax = false, false
			for _ = 1, 2000 do
				local v = rng:int(3, 6)
				t.expect(v >= 3 and v <= 6).toBe(true)
				t.expect(math.floor(v)).toBe(v)
				seenMin = seenMin or v == 3
				seenMax = seenMax or v == 6
			end
			t.expect(seenMin).toBe(true)
			t.expect(seenMax).toBe(true)
		end)

		t.test("range 는 [min, max) 범위", function()
			local rng = Rng.new(5)
			for _ = 1, 500 do
				local v = rng:range(-10, 10)
				t.expect(v >= -10 and v < 10).toBe(true)
			end
		end)

		t.test("chance(0) 은 항상 false, chance(1) 은 항상 true", function()
			local rng = Rng.new(5)
			for _ = 1, 200 do
				t.expect(rng:chance(0)).toBe(false)
				t.expect(rng:chance(1)).toBe(true)
			end
		end)
	end)

	t.describe("Rng.pick / shuffle / fork", function()
		t.test("pick 은 배열 안의 값을 고른다", function()
			local rng = Rng.new(1)
			local list = { "a", "b", "c" }
			for _ = 1, 100 do
				t.expect(table.find(list, rng:pick(list)) ~= nil).toBe(true)
			end
		end)

		t.test("빈 배열 pick 은 오류", function()
			t.expect(function()
				Rng.new(1):pick({})
			end).toThrow("빈 배열")
		end)

		t.test("shuffle 은 같은 원소를 유지하고 같은 시드에서 같은 순서", function()
			local a = Rng.new(42):shuffle({ 1, 2, 3, 4, 5, 6, 7, 8 })
			local b = Rng.new(42):shuffle({ 1, 2, 3, 4, 5, 6, 7, 8 })
			t.expect(a).toEqual(b)
			local sorted = table.clone(a)
			table.sort(sorted)
			t.expect(sorted).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8 })
		end)

		t.test("fork 는 같은 salt 면 같고 다른 salt 면 다른 흐름", function()
			local base1, base2 = Rng.new(10), Rng.new(10)
			t.expect(base1:fork(1):float()).toBe(base2:fork(1):float())
			t.expect(Rng.new(10):fork(1):float()).never.toBe(Rng.new(10):fork(2):float())
		end)
	end)
end
