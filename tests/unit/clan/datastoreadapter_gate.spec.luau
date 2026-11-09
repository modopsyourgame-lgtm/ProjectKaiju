--!nonstrict
-- DataStoreAdapter.newGate / gated 의 스펙: 프로필 저장소와 클랜 저장소가 DataStore 동시 요청 한도를 **공유**한다. 계약: docs/stages/stage-2b.md §3.6, §9.2 (공유 요청 제한), D-048.
-- limit() 자체(2a)는 datastoreadapter.spec 이 시험한다. 여기서는 카운터를 gate 로 분리해 여러 어댑터가 나눠 쓰는 점을 본다.
local FakeDataStore = require("../../support/FakeDataStore")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local Adapter = t.load("shared/Logic/DataStoreAdapter")
	local DataConfig = t.load("shared/Config/Data")

	local POLL = DataConfig.BusyPollInterval
	local LIMIT = 3

	-- 서버 하나가 저장소 "P"(프로필), "C"(클랜) 두 개를 같은 백엔드에서 연다. 호출마다 1초 걸린다.
	local function newEnv()
		local env = { clock = ServiceWorld.newClock({}) }
		env.backend = FakeDataStore.newBackend({ now = env.clock.now, sleep = env.clock.wait })
		env.backend:setLatency(1)
		env.profileStore = Adapter.wrap(env.backend:connect("A", "P"))
		env.clanStore = Adapter.wrap(env.backend:connect("A", "C"))
		env.sleeps = {}
		function env.sleep(seconds)
			table.insert(env.sleeps, seconds)
			return env.clock.wait(seconds)
		end
		return env
	end

	local function advance(env, seconds, step)
		step = step or POLL
		local elapsed = 0
		while elapsed < seconds - 1e-9 do
			env.clock.shift(step)
			env.clock.wake()
			elapsed += step
		end
	end

	-- adapters 에 번갈아 호출 count 개를 동시에 시작한다(update 와 get 을 섞는다). 반환: 완료 기록
	local function startCalls(env, adapters, count)
		local done = {}
		for i = 1, count do
			local adapter = adapters[(i - 1) % #adapters + 1]
			env.clock.spawn(function()
				local ok, result
				if i % 3 == 0 then
					ok, result = adapter.get("k" .. i)
				else
					ok, result = adapter.update("k" .. i, function()
						return i
					end, {})
				end
				done[i] = { ok = ok, result = result }
			end)
		end
		return done
	end

	-- 기록된 호출 중 시간이 겹치는 최대 개수(저장소 구분 없이 전부)
	local function peakOverlap(backend)
		local peak = 0
		for _, call in backend.calls do
			local overlap = 0
			for _, other in backend.calls do
				if other.time <= call.time and call.time < other.finishedAt then
					overlap += 1
				end
			end
			peak = math.max(peak, overlap)
		end
		return peak
	end

	t.describe("newGate", function()
		t.test("acquire/release 로 사용 중인 개수를 센다(inFlight)", function()
			local gate = Adapter.newGate(2, function() end, POLL)
			expect(gate.inFlight()).toBe(0)
			gate.acquire()
			gate.acquire()
			expect(gate.inFlight()).toBe(2)
			gate.release()
			expect(gate.inFlight()).toBe(1)
			gate.release()
			expect(gate.inFlight()).toBe(0)
		end)

		t.test("자리가 없으면 sleep(pollInterval)을 반복하며 기다렸다가 자리를 얻는다", function()
			local env = newEnv()
			local gate = Adapter.newGate(1, env.sleep, POLL)
			gate.acquire() -- 메인에서 한 자리 차지
			local acquired = false
			env.clock.spawn(function()
				gate.acquire()
				acquired = true
			end)
			expect(acquired).toBe(false)
			advance(env, POLL * 3)
			expect(acquired).toBe(false) -- 자리가 날 때까지 계속 기다린다
			expect(#env.sleeps).toBeGreaterThanOrEqual(2)
			for _, seconds in env.sleeps do
				expect(seconds).toBe(POLL)
			end
			gate.release()
			advance(env, POLL * 2)
			expect(acquired).toBe(true)
			expect(gate.inFlight()).toBe(1)
		end)

		t.test(
			"maxConcurrent 가 1 보다 작거나 숫자가 아니면 error(영원히 기다리는 것을 막는다)",
			function()
				for _, bad in { 0, -1, "3" } do
					expect(function()
						Adapter.newGate(bad, function() end, POLL)
					end).toThrow("maxConcurrent")
				end
			end
		)

		t.test(
			"acquire 하지 않은 자리를 반납하면 내부 오류(카운터가 음수가 되지 않게)",
			function()
				local gate = Adapter.newGate(1, function() end, POLL)
				expect(function()
					gate.release()
				end).toThrow("반납")
				expect(gate.inFlight()).toBe(0)
			end
		)

		t.test("게이트마다 카운터가 독립이다", function()
			local one = Adapter.newGate(1, function() end, POLL)
			local two = Adapter.newGate(1, function() end, POLL)
			one.acquire()
			expect(two.inFlight()).toBe(0)
			two.acquire() -- 기다리지 않는다
			expect(two.inFlight()).toBe(1)
		end)
	end)

	t.describe("gated: 같은 gate 를 씌운 어댑터들의 동시 호출 합 ≤ 최대", function()
		t.test("프로필·클랜 어댑터가 gate 를 공유하면 합쳐서 한도를 넘지 않는다", function()
			local env = newEnv()
			local gate = Adapter.newGate(LIMIT, env.sleep, POLL)
			local profile = Adapter.gated(env.profileStore, gate)
			local clan = Adapter.gated(env.clanStore, gate)
			local done = startCalls(env, { profile, clan }, 12)
			expect(gate.inFlight()).toBe(LIMIT) -- 한도만큼만 시작한다
			expect(#env.backend.calls).toBe(LIMIT)
			local peak = 0
			for _ = 1, 80 do
				advance(env, POLL)
				peak = math.max(peak, gate.inFlight())
				expect(gate.inFlight()).toBeLessThanOrEqual(LIMIT)
			end
			expect(peak).toBe(LIMIT)
			for i = 1, 12 do
				expect({ i, done[i] ~= nil and done[i].ok }).toEqual({ i, true })
			end
			expect(gate.inFlight()).toBe(0)
			expect(#env.clock.errors).toBe(0)
			expect(#env.backend.calls).toBe(12)
			expect(peakOverlap(env.backend)).toBeLessThanOrEqual(LIMIT) -- 저장소 구분 없이 실제 겹침으로도 확인
		end)

		t.test(
			"(대조) gate 를 나누면 합이 한도를 넘는다 — 공유가 실제로 필요한 이유",
			function()
				local env = newEnv()
				local profile = Adapter.gated(env.profileStore, Adapter.newGate(LIMIT, env.sleep, POLL))
				local clan = Adapter.gated(env.clanStore, Adapter.newGate(LIMIT, env.sleep, POLL))
				startCalls(env, { profile, clan }, 12)
				expect(#env.backend.calls).toBe(LIMIT * 2) -- 각자 한도만큼 → 합 2 배
			end
		)

		t.test("update 와 get 이 같은 한도를 나눠 쓴다", function()
			local env = newEnv()
			local gate = Adapter.newGate(1, env.sleep, POLL)
			local adapter = Adapter.gated(env.profileStore, gate)
			local done = {}
			env.clock.spawn(function()
				done.update = adapter.update("a", function()
					return 1
				end, {})
			end)
			env.clock.spawn(function()
				done.get = adapter.get("a")
			end)
			expect(#env.backend.calls).toBe(1) -- 하나가 끝나야 다른 것이 시작
			for _ = 1, 20 do
				advance(env, POLL)
			end
			expect(done.update).toBe(true)
			expect(done.get).toBe(true)
			expect(peakOverlap(env.backend)).toBe(1)
		end)

		t.test("성공·저장소 오류·변환 함수 오류 모두 자리를 반납한다", function()
			local env = newEnv()
			env.backend:setLatency(nil)
			local gate = Adapter.newGate(1, env.sleep, POLL)
			local adapter = Adapter.gated(env.profileStore, gate)
			env.backend:failNext("UpdateAsync", 1, "503: 실패")
			local ok1 = adapter.update("a", function()
				return 1
			end, {})
			expect(ok1).toBe(false)
			expect(gate.inFlight()).toBe(0)
			local ok2 = adapter.update("a", function()
				error("규칙 위반")
			end, {})
			expect(ok2).toBe(false)
			expect(gate.inFlight()).toBe(0)
			local ok3, result3 = adapter.update("a", function()
				return 5
			end, {})
			expect({ ok3, result3.Written }).toEqual({ true, true })
			expect(gate.inFlight()).toBe(0)
		end)

		t.test("안쪽 어댑터가 던져도 (false, 오류)로 바꾸고 자리를 반납한다", function()
			local throwing = {
				update = function()
					error("안쪽 오류")
				end,
				get = function()
					error("안쪽 get 오류")
				end,
			}
			local gate = Adapter.newGate(1, function() end, POLL)
			local adapter = Adapter.gated(throwing, gate)
			local ok, err = adapter.update("k", function() end, {})
			expect(ok).toBe(false)
			expect(err).toContain("안쪽 오류")
			expect(gate.inFlight()).toBe(0)
			local getOk, getErr = adapter.get("k")
			expect(getOk).toBe(false)
			expect(getErr).toContain("안쪽 get 오류")
			expect(gate.inFlight()).toBe(0)
		end)

		t.test(
			"안쪽 어댑터의 (ok, 값) 규약을 그대로 돌려준다(update 의 Written/Value, get 의 값, 실패 오류)",
			function()
				local env = newEnv()
				env.backend:setLatency(nil)
				local adapter = Adapter.gated(env.clanStore, Adapter.newGate(2, env.sleep, POLL))
				local ok, result = adapter.update("k", function(current)
					expect(current).toBeNil()
					return { N = 1 }
				end, { 7 })
				expect({ ok, result }).toEqual({ true, { Written = true, Value = { N = 1 } } })
				local cancelOk, cancelResult = adapter.update("k", function()
					return nil
				end, {})
				expect({ cancelOk, cancelResult.Written }).toEqual({ true, false })
				expect({ adapter.get("k") }).toEqual({ true, { N = 1 } })
				env.backend:failNext("GetAsync", 1, "503: 실패")
				local getOk, getErr = adapter.get("k")
				expect(getOk).toBe(false)
				expect(getErr).toContain("503")
			end
		)

		t.test("한 gate 를 여러 번 감싸도(프로필·클랜·후속 저장소) 카운터는 하나", function()
			local env = newEnv()
			local gate = Adapter.newGate(2, env.sleep, POLL)
			local stores = {
				Adapter.gated(env.profileStore, gate),
				Adapter.gated(env.clanStore, gate),
				Adapter.gated(Adapter.wrap(env.backend:connect("A", "X")), gate),
			}
			startCalls(env, stores, 9)
			expect(gate.inFlight()).toBe(2)
			expect(#env.backend.calls).toBe(2)
		end)
	end)
end
