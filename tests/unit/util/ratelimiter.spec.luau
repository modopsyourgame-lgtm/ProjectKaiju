--!nonstrict
return function(t)
	local RateLimiter = t.load("shared/Util/RateLimiter")

	t.describe("RateLimiter", function()
		t.test("버스트만큼 허용하고 그 다음은 거부한다", function()
			local limiter = RateLimiter.new(2, 3)
			t.expect(limiter:allow("p", 0)).toBe(true)
			t.expect(limiter:allow("p", 0)).toBe(true)
			t.expect(limiter:allow("p", 0)).toBe(true)
			t.expect(limiter:allow("p", 0)).toBe(false)
		end)

		t.test("시간이 지나면 초당 허용량만큼 회복한다", function()
			local limiter = RateLimiter.new(2, 3)
			for _ = 1, 3 do
				limiter:allow("p", 0)
			end
			t.expect(limiter:allow("p", 0.4)).toBe(false) -- 0.8개 회복: 아직 부족
			t.expect(limiter:allow("p", 0.5)).toBe(true) -- 1.0개 회복
			t.expect(limiter:allow("p", 0.5)).toBe(false)
		end)

		t.test("회복량은 버스트를 넘지 않는다", function()
			local limiter = RateLimiter.new(2, 3)
			limiter:allow("p", 0)
			for _ = 1, 3 do
				t.expect(limiter:allow("p", 1000)).toBe(true)
			end
			t.expect(limiter:allow("p", 1000)).toBe(false)
		end)

		t.test("key 마다 독립적이고 forget 하면 초기화된다", function()
			local limiter = RateLimiter.new(1, 1)
			t.expect(limiter:allow("a", 0)).toBe(true)
			t.expect(limiter:allow("a", 0)).toBe(false)
			t.expect(limiter:allow("b", 0)).toBe(true)
			limiter:forget("a")
			t.expect(limiter:allow("a", 0)).toBe(true)
		end)

		t.test("cost 를 지정할 수 있다", function()
			local limiter = RateLimiter.new(1, 5)
			t.expect(limiter:allow("p", 0, 5)).toBe(true)
			t.expect(limiter:allow("p", 0, 1)).toBe(false)
		end)

		t.test("시간이 거꾸로 가도 토큰이 늘지 않는다", function()
			local limiter = RateLimiter.new(1, 1)
			t.expect(limiter:allow("p", 10)).toBe(true)
			t.expect(limiter:allow("p", 5)).toBe(false)
		end)
	end)
end
