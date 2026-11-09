--!nonstrict
-- Logic/DataStoreAdapter 의 스펙(wrap · limit · memory). 계약: docs/stages/stage-2a.md §3.4, §9.2 (어댑터), D-039.
-- 가짜 저장소(tests/support/FakeDataStore)를 진짜 GlobalDataStore 로 보고 시험한다.
local FakeDataStore = require("../../support/FakeDataStore")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local Adapter = t.load("shared/Logic/DataStoreAdapter")

	local START = 1000000

	local function newEnv(mode, extra)
		local env = { clock = ServiceWorld.newClock({ epoch = START }) }
		local options = { now = env.clock.now, sleep = env.clock.wait, cancelReturns = mode or "nil" }
		for k, v in extra or {} do
			options[k] = v
		end
		env.backend = FakeDataStore.newBackend(options)
		env.A = env.backend:connect("A", "S")
		env.B = env.backend:connect("B", "S")
		env.adapter = Adapter.wrap(env.A)
		return env
	end

	-- 시간을 걸음 단위로 흘리며 대기 스레드를 깨운다
	local function advance(env, seconds, step)
		step = step or 0.25
		local elapsed = 0
		while elapsed < seconds - 1e-9 do
			env.clock.shift(step)
			env.clock.wake()
			elapsed += step
		end
	end

	for _, mode in { "nil", "current" } do
		t.describe("wrap: update (취소 반환값 " .. mode .. ")", function()
			t.test("쓰면 (true, {Written, Value}) 이고 저장소에 UserIds 가 붙는다", function()
				local env = newEnv(mode)
				local ok, result = env.adapter.update("k", function(current)
					expect(current).toBeNil()
					return { N = 1 }
				end, { 7 })
				expect(ok).toBe(true)
				expect(result).toEqual({ Written = true, Value = { N = 1 } })
				expect(env.backend:raw("S", "k")).toEqual({ N = 1 })
				expect(env.backend:keyInfo("S", "k"):GetUserIds()).toEqual({ 7 })
			end)

			t.test(
				"변환 함수가 nil 을 돌려주면 쓰지 않고 Written=false (UpdateAsync 의 취소 반환값에 의존하지 않음)",
				function()
					local env = newEnv(mode)
					env.A:SetAsync("k", { N = 5 })
					local ok, result = env.adapter.update("k", function(current)
						expect(current).toEqual({ N = 5 })
						return nil
					end, { 7 })
					expect(ok).toBe(true)
					expect(result.Written).toBe(false)
					expect(result.Value).toBeNil()
					expect(env.backend:raw("S", "k")).toEqual({ N = 5 })
					expect(#env.backend:writes("S", "k")).toBe(1) -- 처음 SetAsync 뿐
				end
			)

			t.test(
				"경쟁으로 변환 함수가 여러 번 불리면 마지막 호출의 결과만 기록한다",
				function()
					local env = newEnv(mode)
					local calls = 0
					local raced = false
					env.backend:onRead(function()
						if not raced then
							raced = true
							env.B:SetAsync("k", "from B") -- 읽은 뒤 쓰기 전에 다른 서버가 쓴다 → 변환 함수를 다시 부른다
						end
					end)
					-- 첫 호출은 값을 돌려주고 두 번째 호출은 취소한다: 마지막 호출이 취소이므로 Written=false
					local ok, result = env.adapter.update("k", function(current)
						calls += 1
						return current == nil and "first" or nil
					end, {})
					expect(ok).toBe(true)
					expect(calls).toBe(2)
					expect(result.Written).toBe(false)
					expect(result.Value).toBeNil()
					expect(env.backend:raw("S", "k")).toBe("from B")

					-- 반대로 첫 호출이 값, 두 번째도 값이면 두 번째 값이 기록되고 저장된다
					local env2 = newEnv(mode)
					local raced2 = false
					env2.backend:onRead(function()
						if not raced2 then
							raced2 = true
							env2.B:SetAsync("k", 100)
						end
					end)
					local ok2, result2 = env2.adapter.update("k", function(current)
						return (current or 0) + 1
					end, {})
					expect(ok2).toBe(true)
					expect(result2).toEqual({ Written = true, Value = 101 })
					expect(env2.backend:raw("S", "k")).toBe(101)
				end
			)

			t.test("기존 UserIds·메타데이터를 합쳐서 돌려준다(지워지지 않는다)", function()
				local env = newEnv(mode)
				env.A:SetAsync("k", 1, { 1, 2 }, { Metadata = { Tag = "keep" } })
				local ok = env.adapter.update("k", function(current)
					return current + 1
				end, { 2, 3 })
				expect(ok).toBe(true)
				local info = env.backend:keyInfo("S", "k")
				expect(info:GetUserIds()).toEqual({ 1, 2, 3 }) -- 기존 ∪ 인자, 중복 제거
				expect(info:GetMetadata()).toEqual({ Tag = "keep" })
			end)

			t.test(
				"새 키는 인자 UserIds 와 빈 메타데이터, 숫자가 아닌 UserIds 는 걸러낸다",
				function()
					local env = newEnv(mode)
					env.adapter.update("k", function()
						return "v"
					end, { 5, "x", 0 / 0, 5, 6 })
					local info = env.backend:keyInfo("S", "k")
					expect(info:GetUserIds()).toEqual({ 5, 6 })
					expect(info:GetMetadata()).toEqual({})
				end
			)
		end)
	end

	t.describe("wrap: 오류와 get", function()
		t.test("저장소 오류는 던지지 않고 (false, 오류)로 바뀐다", function()
			local env = newEnv()
			env.backend:failNext("UpdateAsync", 1, "503: 일시 오류")
			local ok, err = env.adapter.update("k", function()
				return 1
			end, {})
			expect(ok).toBe(false)
			expect(err).toContain("503")
			expect(env.backend:raw("S", "k")).toBeNil()
		end)

		t.test("변환 함수가 오류를 던지거나 yield 하면(규칙 위반) (false, 오류)", function()
			local env = newEnv()
			local ok, err = env.adapter.update("k", function()
				error("규칙 위반")
			end, {})
			expect(ok).toBe(false)
			expect(err).toContain("규칙 위반")
			local thread = env.clock.spawn(function()
				ok, err = env.adapter.update("k2", function()
					coroutine.yield()
					return 1
				end, {})
			end)
			expect(coroutine.status(thread)).toBe("dead")
			expect(ok).toBe(false)
			expect(err).toContain("yield")
			expect(env.backend:raw("S", "k2")).toBeNil()
		end)

		t.test("get: (true, 값) 또는 (true, nil), 오류는 (false, 오류)", function()
			local env = newEnv()
			env.A:SetAsync("k", { N = 1 })
			local ok, value = env.adapter.get("k")
			expect(ok).toBe(true)
			expect(value).toEqual({ N = 1 })
			local missingOk, missing = env.adapter.get("none")
			expect(missingOk).toBe(true)
			expect(missing).toBeNil()
			env.backend:blockApi("A")
			local blockedOk, err = env.adapter.get("k")
			expect(blockedOk).toBe(false)
			expect(err).toContain("403")
		end)
	end)

	----------------------------------------------------------------------
	t.describe("limit: 동시 호출 제한", function()
		-- 호출마다 1초 걸리는 저장소에서 n 개의 update 를 동시에 시작한다
		-- mixed == true 면 짝수 번째는 get 으로 부른다(update 와 get 이 같은 한도를 나눠 쓰는지 보려고)
		local function startCalls(env, limited, count, mixed)
			local done = {}
			for i = 1, count do
				env.clock.spawn(function()
					local ok, result
					if mixed and i % 2 == 0 then
						ok, result = limited.get("k" .. i)
					else
						ok, result = limited.update("k" .. i, function()
							return i
						end, {})
					end
					done[i] = { ok = ok, result = result, at = env.clock.now() }
				end)
			end
			return done
		end

		t.test("limit 은 동시 호출을 maxConcurrent 로 제한하고 자리를 반납한다", function()
			local env = newEnv(nil, {})
			env.backend:setLatency(1)
			local limited, limiter = Adapter.limit(env.adapter, 2, env.clock.wait, 0.25)
			local done = startCalls(env, limited, 5, true)
			expect(limiter.inFlight()).toBe(2) -- 3개는 자리를 기다린다(get 도 같은 한도)
			expect(#env.backend.calls).toBe(2)
			local peak = 0
			for _ = 1, 24 do
				advance(env, 0.25)
				peak = math.max(peak, limiter.inFlight())
				expect(limiter.inFlight()).toBeLessThanOrEqual(2)
			end
			expect(peak).toBe(2)
			for i = 1, 5 do
				expect(done[i].ok).toBe(true)
				expect(i % 2 == 0 or done[i].result.Written).toBe(true)
			end
			expect(limiter.inFlight()).toBe(0)
			expect(#env.clock.errors).toBe(0)
			-- 동시에 시작한 호출 수를 기록에서 직접 센다: 겹치는 구간이 2 를 넘지 않는다
			for _, call in env.backend.calls do
				local overlap = 0
				for _, other in env.backend.calls do
					if other.time <= call.time and call.time < other.finishedAt then
						overlap += 1
					end
				end
				expect(overlap).toBeLessThanOrEqual(2)
			end
		end)

		t.test("오류로 끝나도 자리를 반납하고 래퍼는 오류를 던지지 않는다", function()
			local env = newEnv()
			env.backend:failNext("UpdateAsync", 3, "503: 실패")
			local limited, limiter = Adapter.limit(env.adapter, 1, env.clock.wait, 0.25)
			local done = startCalls(env, limited, 5)
			expect(limiter.inFlight()).toBe(0) -- 지연이 없으니 모두 끝났다
			for i = 1, 3 do
				expect(done[i].ok).toBe(false)
			end
			expect(done[4].ok).toBe(true)
			expect(done[5].ok).toBe(true)
			expect(env.backend:raw("S", "k5")).toBe(5)
		end)

		t.test("안쪽 어댑터가 던져도 (false, 오류)로 돌려주고 자리를 반납한다", function()
			local throwing = {
				update = function()
					error("안쪽 오류")
				end,
				get = function()
					return true, "값"
				end,
			}
			local limited, limiter = Adapter.limit(throwing, 1, function() end, 0.25)
			local ok, err = limited.update("k", function() end, {})
			expect(ok).toBe(false)
			expect(err).toContain("안쪽 오류")
			expect(limiter.inFlight()).toBe(0)
			local getOk, value = limited.get("k") -- get 도 같은 한도를 쓰고 (ok, 값) 규약 그대로
			expect(getOk).toBe(true)
			expect(value).toBe("값")
		end)

		t.test("maxConcurrent 가 1 보다 작으면 error(영원히 기다리는 것을 막는다)", function()
			local env = newEnv()
			expect(function()
				Adapter.limit(env.adapter, 0, function() end, 0.25)
			end).toThrow("maxConcurrent")
		end)
	end)

	----------------------------------------------------------------------
	t.describe("memory: 메모리 저장소 (GlobalDataStore 와 같은 의미)", function()
		t.test(
			"UpdateAsync: 새 키는 (nil, nil) 로 부르고, 저장하고 (새 값, keyInfo) 를 돌려준다",
			function()
				local store = Adapter.memory()
				local seenValue, seenInfo = "unset", "unset"
				local value, info = store:UpdateAsync("k", function(current, keyInfo)
					seenValue, seenInfo = current, keyInfo
					return { N = 1 }, { 9 }, { Tag = "t" }
				end)
				expect(seenValue).toBeNil()
				expect(seenInfo).toBeNil()
				expect(value).toEqual({ N = 1 })
				expect(info:GetUserIds()).toEqual({ 9 })
				expect(info:GetMetadata()).toEqual({ Tag = "t" })
				local read, readInfo = store:GetAsync("k")
				expect(read).toEqual({ N = 1 })
				expect(readInfo:GetUserIds()).toEqual({ 9 })
			end
		)

		t.test(
			"nil 반환은 취소(저장소 그대로, 반환 nil)이고 userIds 를 안 돌려주면 지워진다",
			function()
				local store = Adapter.memory()
				store:SetAsync("k", 1, { 1 })
				local value, info = store:UpdateAsync("k", function()
					return nil
				end)
				expect(value).toBeNil()
				expect(info).toBeNil()
				expect(store:GetAsync("k")).toBe(1)
				store:UpdateAsync("k", function(current)
					return current + 1 -- userIds·metadata 를 돌려주지 않았다
				end)
				local _, readInfo = store:GetAsync("k")
				expect(readInfo:GetUserIds()).toEqual({})
			end
		)

		t.test("값은 저장·조회 때 깊은 복사한다(참조 공유 금지)", function()
			local store = Adapter.memory()
			local original = { Inner = { N = 1 } }
			store:SetAsync("k", original)
			original.Inner.N = 99
			local read = store:GetAsync("k")
			expect(read.Inner.N).toBe(1)
			read.Inner.N = 50
			expect(store:GetAsync("k").Inner.N).toBe(1)
			store:UpdateAsync("k", function(current)
				current.Inner.N = 7 -- 변환 함수가 받은 값을 고쳐도(그리고 취소해도) 저장소는 그대로
				return nil
			end)
			expect(store:GetAsync("k").Inner.N).toBe(1)
		end)

		t.test(
			"RemoveAsync 는 옛 값을 돌려주고 지운다, 변환 함수 오류는 그대로 전파하고 저장소는 그대로",
			function()
				local store = Adapter.memory()
				store:SetAsync("k", "v")
				local old = store:RemoveAsync("k")
				expect(old).toBe("v")
				expect(store:GetAsync("k")).toBeNil()
				expect(store:RemoveAsync("k")).toBeNil()
				store:SetAsync("k", "keep")
				expect(function()
					store:UpdateAsync("k", function()
						error("변환 오류")
					end)
				end).toThrow("변환 오류")
				expect(store:GetAsync("k")).toBe("keep")
				expect(function()
					store:GetAsync("")
				end).toThrow("키")
				expect(function()
					store:SetAsync("k", nil)
				end).toThrow("nil")
			end
		)

		t.test("wrap(memory()) 가 FakeDataStore 와 같은 결과를 낸다(같은 연산 순서)", function()
			local env = newEnv()
			local memoryStore = Adapter.memory()
			local memoryAdapter = Adapter.wrap(memoryStore)
			local function run(adapter)
				local results = {}
				local function step(transform, ids)
					local ok, result = adapter.update("k", transform, ids)
					table.insert(results, { ok, result.Written, result.Value })
				end
				step(function()
					return { N = 1 }
				end, { 5 })
				step(function(current)
					return { N = current.N + 1 }
				end, { 6 })
				step(function()
					return nil
				end, { 7 })
				step(function(current)
					return { N = current.N * 10 }
				end, { 5 })
				local _, value = adapter.get("k")
				table.insert(results, value)
				return results
			end
			expect(run(memoryAdapter)).toEqual(run(env.adapter))
			local _, memoryInfo = memoryStore:GetAsync("k")
			expect(memoryInfo:GetUserIds()).toEqual({ 5, 6 })
			expect(env.backend:keyInfo("S", "k"):GetUserIds()).toEqual({ 5, 6 })
		end)
	end)
end
