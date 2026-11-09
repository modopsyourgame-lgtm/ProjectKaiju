--!nonstrict
-- Logic/DataSession 시나리오 스펙: 가짜 DataStore(서버 여러 대·가짜 시계)를 진짜 저장소로 보고 잠금·재시도·해제·응답 유실을 시험한다.
-- 사양: "포인트는 계정에 영구 저장(DataStore + 세션 잠금 + 저장 재시도)", "서버를 나가도 유지된다". 계약: docs/stages/stage-2a.md §3.3, §9.2, D-031·D-039.
local FakeDataStore = require("../../support/FakeDataStore")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local DataSession = t.load("shared/Logic/DataSession")
	local Schema = t.load("shared/Logic/ProfileSchema")
	local Adapter = t.load("shared/Logic/DataStoreAdapter")
	local cfg = t.load("shared/Config/Data")

	local START = 1700000000
	-- 일시 오류 재시도 대기(Random = 0.5 라서 지터 없음): min(RetryMaxDelay, RetryBaseDelay × 2^(n-1))
	local function backoff(attempt)
		return math.min(cfg.RetryMaxDelay, cfg.RetryBaseDelay * 2 ^ (attempt - 1))
	end
	local STORE, KEY, USER = "PlayerData", "User_1", 1

	-- 서버 여러 대가 공유하는 가짜 저장소와 시계. 세션은 각자 스레드에서 돌고, advance 가 시간을 흘려 대기 스레드를 깨운다.
	local function newEnv(cancelReturns)
		local clock = ServiceWorld.newClock({ epoch = START })
		local backend =
			FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait, cancelReturns = cancelReturns or "nil" })
		local env = { clock = clock, backend = backend, sleeps = {}, inTransform = 0 }

		function env.session(server, name, extra)
			local inner = Adapter.wrap(backend:connect(server, STORE))
			local adapter = {
				get = inner.get,
				update = function(key, transform, userIds)
					return inner.update(key, function(current)
						env.inTransform += 1
						local result = transform(current)
						env.inTransform -= 1
						return result
					end, userIds)
				end,
			}
			local deps = {
				Config = cfg,
				Adapter = adapter,
				Schema = Schema,
				Key = KEY,
				UserIds = { USER },
				JobId = "JOB-" .. server,
				SessionId = "S-" .. name,
				MaxBalance = 1000000,
				Now = clock.now,
				Sleep = function(seconds)
					expect(env.inTransform).toBe(0) -- 변환 함수 안에서는 기다리지 않는다
					table.insert(env.sleeps, { name = name, seconds = seconds, at = clock.now() })
					clock.wait(seconds)
				end,
				Random = function()
					return 0.5 -- 지터 없음 → 대기 시간이 정확히 계산된다
				end,
			}
			for k, v in extra or {} do
				deps[k] = v
			end
			return DataSession.new(deps)
		end

		function env.go(fn)
			local job = { done = false }
			clock.spawn(function()
				job.result = table.pack(fn())
				job.done = true
			end)
			return job
		end

		function env.advance(seconds)
			for _ = 1, math.floor(seconds / 0.25 + 0.5) do
				clock.shift(0.25)
				clock.wake()
			end
		end

		function env.finish(job, maxSeconds)
			local waited = 0
			while not job.done and waited < maxSeconds and #clock.errors == 0 do
				env.advance(0.25)
				waited += 0.25
			end
			if #clock.errors > 0 then
				error(clock.errors[1], 0)
			end
			if not job.done then
				error("작업이 " .. maxSeconds .. "초 안에 끝나지 않았다", 0)
			end
			return table.unpack(job.result, 1, job.result.n)
		end

		function env.run(fn, maxSeconds)
			return env.finish(env.go(fn), maxSeconds or 300)
		end

		-- 세션 메서드를 새 스레드에서 시작만 한다(작업 핸들을 돌려준다)
		function env.start(session, method, ...)
			local args = table.pack(...)
			return env.go(function()
				return session[method](session, table.unpack(args, 1, args.n))
			end)
		end

		-- 세션 메서드를 스레드에서 실행하고 끝날 때까지 시간을 흘려 결과를 돌려준다
		function env.call(session, method, ...)
			return env.finish(env.start(session, method, ...), 300)
		end

		function env.raw()
			return backend:raw(STORE, KEY)
		end

		-- 저장소에 직접 봉투를 심는다(검사·기록 없음). overrides 로 필드를 바꾼다.
		function env.seed(overrides)
			local profile = Schema.new(START - 1000)
			profile.Points = 500
			local record = { Format = 1, Rev = 4, Profile = profile, SavedAt = START - 10 }
			for k, v in overrides or {} do
				record[k] = v
			end
			backend:poke(STORE, KEY, record, { USER })
			backend:clearHistory()
			return record
		end

		function env.writesBy(server)
			local count = 0
			for _, write in backend:writes(STORE, KEY) do
				if write.server == server then
					count += 1
				end
			end
			return count
		end

		return env
	end

	local function loadOk(env, session)
		local result = env.call(session, "load")
		expect(result.Ok).toBe(true)
		return result
	end

	local function foreignLock(session, refreshedAt)
		return { JobId = "JOB-X", SessionId = session, RefreshedAt = refreshedAt }
	end

	----------------------------------------------------------------------
	-- 저장소가 취소 시 무엇을 돌려주든(문서에 없음, D-039) 같게 동작해야 하는 핵심 시나리오는 두 모드로 돌린다
	for _, mode in { "nil", "current" } do
		t.describe("핵심 시나리오 (UpdateAsync 취소 반환값 " .. mode .. ")", function()
			t.test("새 플레이어는 기본 프로필로 시작하고 잠금을 얻는다", function()
				local env = newEnv(mode)
				local a = env.session("A", "a")
				local result = loadOk(env, a)
				expect(result.Code).toBe("Ok")
				expect(result.WasNew).toBe(true)
				expect(result.Stole).toBe(false)
				expect(result.Attempts).toBe(1)
				expect(result.Profile).toEqual(Schema.new(START))
				local raw = env.raw()
				expect(raw.Format).toBe(1)
				expect(raw.Rev).toBe(1)
				expect(raw.Lock).toEqual({ JobId = "JOB-A", SessionId = "S-a", RefreshedAt = START })
				expect(env.backend:keyInfo(STORE, KEY):GetUserIds()).toEqual({ USER })
				expect(env.backend:countCalls("GetAsync")).toBe(0) -- 잠금 판정에 GetAsync(4초 캐시)를 쓰지 않는다
				expect(a:getState()).toBe("Loaded")
			end)

			t.test("다른 서버의 신선한 잠금이면 기다렸다가 해제 뒤 불러온다", function()
				local env = newEnv(mode)
				local a, b = env.session("A", "a"), env.session("B", "b")
				local profile = loadOk(env, a).Profile
				profile.Points = 321
				local bJob = env.start(b, "load")
				env.advance(10)
				expect(bJob.done).toBe(false)
				expect(b:getState()).toBe("Loading")
				expect(env.writesBy("B")).toBe(0) -- 기다리는 동안 쓰지 않는다
				for _, sleep in env.sleeps do
					expect(sleep.seconds).toBe(cfg.LockRetryInterval)
				end
				expect(env.call(a, "release", profile).Ok).toBe(true)
				local result = env.finish(bJob, 30)
				expect(result.Ok).toBe(true)
				expect(result.Attempts).toBeGreaterThan(2)
				expect(result.WaitedSeconds).toBeGreaterThanOrEqual(10)
				expect(result.WaitedSeconds).toBeLessThanOrEqual(10 + cfg.LockRetryInterval)
				expect(result.Profile.Points).toBe(321)
				expect(env.raw().Lock.SessionId).toBe("S-b")
			end)

			t.test(
				"경쟁: 쓰기 전에 다른 서버가 잠금을 잡으면 마지막 호출(Locked)을 따른다",
				function()
					local env = newEnv(mode)
					local a = env.session("A", "a")
					local other = env.backend:connect("B", STORE)
					local raced = false
					env.backend:onRead(function()
						if not raced then
							raced = true -- A 는 "저장된 값 없음"으로 읽고 쓰려는 순간, B 가 먼저 프로필을 만들고 잠금을 쥔다
							local profile = Schema.new(START)
							profile.Points = 500
							other:SetAsync(KEY, {
								Format = 1,
								Rev = 3,
								Profile = profile,
								Lock = foreignLock("S-b", START),
								SavedAt = START,
							})
						end
					end)
					local job = env.start(a, "load")
					env.advance(5)
					expect(job.done).toBe(false) -- Locked 로 기다린다
					expect(env.writesBy("A")).toBe(0) -- 첫 호출의 결과(New)는 쓰이지 않았다
					expect(env.raw().Profile.Points).toBe(500)
					expect(env.backend.calls[1].transformCalls).toBe(2) -- 변환 함수가 두 번 불렸다
					other:SetAsync(KEY, { Format = 1, Rev = 4, Profile = env.raw().Profile, SavedAt = START }) -- B 가 해제
					local result = env.finish(job, 30)
					expect(result.Ok).toBe(true)
					expect(result.Profile.Points).toBe(500)
					expect(result.Attempts).toBe(math.floor(5 / cfg.LockRetryInterval) + 2) -- 5초까지 Locked, 그 뒤 성공(첫 시도에서 변환 함수가 두 번 불려도 한 번으로 센다)
					expect(env.raw().Rev).toBe(5)
				end
			)

			t.test("저장 중 잠금을 잃은 것을 감지하면 더 쓰지 않는다(경쟁 중에도)", function()
				local env = newEnv(mode)
				local a = env.session("A", "a")
				local profile = loadOk(env, a).Profile
				local other = env.backend:connect("B", STORE)
				env.backend:onRead(function()
					env.backend:onRead(nil)
					other:SetAsync(KEY, {
						Format = 1,
						Rev = 9,
						Profile = Schema.new(START),
						Lock = foreignLock("S-b", START),
						SavedAt = START,
					})
				end)
				profile.Points = 999
				env.backend:clearHistory()
				local result = env.call(a, "save", profile)
				expect(result.Ok).toBe(false)
				expect(result.Code).toBe("LockLost")
				expect(a:getState()).toBe("LockLost")
				expect(env.writesBy("A")).toBe(0)
				expect(env.raw().Rev).toBe(9)
				expect(env.raw().Profile.Points).toBe(0) -- B 의 데이터가 그대로
			end)
		end)
	end

	----------------------------------------------------------------------
	t.describe("서버를 나가도 유지된다", function()
		t.test(
			"저장 값은 A 에서 쓰고 B 에서 그대로 읽힌다(구매·포인트·업그레이드)",
			function()
				local env = newEnv()
				local a, b = env.session("A", "a"), env.session("B", "b")
				local profile = loadOk(env, a).Profile
				profile.Points = 777
				profile.Unlocked.NonBio_Land_T1 = true
				profile.MonsterUpgrades.Bio_Land_T1 = { MaxHealth = 2 }
				profile.ClanIds.Military = "clan-1"
				profile.Stats.PointsSpent = 150
				expect(env.call(a, "save", profile).Ok).toBe(true)
				expect(env.call(a, "release", profile).Ok).toBe(true)
				expect(env.raw().Lock).toBeNil()
				local result = loadOk(env, b)
				expect(result.Stole).toBe(false)
				expect(result.Attempts).toBe(1)
				expect(result.Profile).toEqual(profile)
			end
		)

		t.test("해제 저장이 잠금을 지우고 이중 해제는 무해하다(추가 쓰기 없음)", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			profile.Points = 5
			local released = env.call(a, "release", profile)
			expect(released.Ok).toBe(true)
			expect(released.Skipped).toBe(false)
			expect(a:getState()).toBe("Released")
			expect(env.raw().Lock).toBeNil()
			expect(env.raw().Profile.Points).toBe(5)
			local writes = #env.backend:writes(STORE, KEY)
			local again = env.call(a, "release", profile)
			expect(again.Ok).toBe(true)
			expect(again.Skipped).toBe(true)
			expect(#env.backend:writes(STORE, KEY)).toBe(writes)
			local late = env.run(function()
				return a:save(profile) -- 해제된 세션은 더 쓰지 않는다
			end)
			expect(late.Code).toBe("NotLoaded")
			expect(#env.backend:writes(STORE, KEY)).toBe(writes)
		end)

		t.test(
			"변환 함수는 yield 하지 않는다(가짜 저장소는 변환 함수 안의 yield 를 오류로 처리한다)",
			function()
				local env = newEnv()
				env.backend:setLatency(1)
				local a, b = env.session("A", "a"), env.session("B", "b")
				local profile = loadOk(env, a).Profile
				local job = env.start(b, "load")
				env.advance(5)
				env.call(a, "save", profile)
				env.call(a, "release", profile)
				expect(env.finish(job, 90).Ok).toBe(true)
				for _, call in env.backend.calls do
					expect(call.error == nil or string.find(call.error, "yield", 1, true) == nil).toBe(true)
				end
				expect(env.inTransform).toBe(0)
			end
		)

		t.test("같은 서버에서 같은 플레이어가 재접속해도 세션이 구분된다", function()
			local env = newEnv()
			local first, second = env.session("A", "first"), env.session("A", "second")
			local profile = loadOk(env, first).Profile
			local job = env.start(second, "load")
			env.advance(8)
			expect(job.done).toBe(false) -- 같은 서버·같은 플레이어라도 세션이 다르면 잠금 대기
			env.call(first, "release", profile)
			expect(env.finish(job, 10).Ok).toBe(true)
			expect(env.raw().Lock.SessionId).toBe("S-second")
			expect(env.call(first, "save", profile).Code).toBe("NotLoaded")
		end)
	end)

	----------------------------------------------------------------------
	t.describe("잠금 탈취와 만료", function()
		t.test("오래된 잠금은 탈취한다(LockTimeout): 경계에서는 기다린다", function()
			local env = newEnv()
			local a, b = env.session("A", "a"), env.session("B", "b")
			local profile = loadOk(env, a).Profile
			profile.Points = 42
			env.call(a, "save", profile)
			env.advance(cfg.LockTimeout - 1) -- A 가 마지막으로 쓴 지 정확히 LockTimeout (저장 시각 기준)
			local result = env.call(b, "load")
			expect(result.Stole).toBe(true) -- 대기 중 3초 안에 만료된다
			expect(result.Attempts).toBe(2)
			expect(result.Profile.Points).toBe(42) -- A 가 마지막으로 저장한 데이터는 보존
			expect(env.raw().Rev).toBe(3)
			expect(env.raw().Lock.SessionId).toBe("S-b")
		end)

		t.test(
			"해제 없이 죽어도 LockTimeout 뒤 접속할 수 있고 낡은 서버의 저장은 막힌다",
			function()
				local env = newEnv()
				local a, b = env.session("A", "a"), env.session("B", "b")
				local profile = loadOk(env, a).Profile
				profile.Points = 10
				env.call(a, "save", profile)
				env.advance(cfg.LockTimeout + 1) -- A 는 응답이 없다(살아 있지만 멈춤 또는 죽음)
				local result = env.call(b, "load")
				expect(result.Stole).toBe(true)
				expect(result.Attempts).toBe(1)
				local mine = result.Profile
				mine.Points = 20
				expect(env.call(b, "save", mine).Ok).toBe(true)
				env.backend:clearHistory()
				profile.Points = 999 -- 늦게 깨어난 A 의 저장
				local stale = env.call(a, "save", profile)
				expect(stale.Ok).toBe(false)
				expect(stale.Code).toBe("LockLost")
				expect(a:getState()).toBe("LockLost")
				expect(env.writesBy("A")).toBe(0)
				expect(env.raw().Profile.Points).toBe(20)
				expect(env.raw().Lock.SessionId).toBe("S-b")
				-- 이후 A 는 아무것도 쓰지 않는다
				expect(env.call(a, "save", profile).Code).toBe("NotLoaded")
				expect(env.call(a, "release", profile).Skipped).toBe(true)
				expect(env.writesBy("A")).toBe(0)
			end
		)

		t.test("잠금은 내 것인데 Rev 가 다르면(백업 복원 등) LockLost 로 쓰지 않는다", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			local record = env.raw()
			record.Rev = record.Rev + 5
			env.backend:poke(STORE, KEY, record)
			env.backend:clearHistory()
			expect(env.call(a, "save", profile).Code).toBe("LockLost")
			expect(env.writesBy("A")).toBe(0)
		end)

		t.test("잠금 대기가 LoadMaxWait 를 넘으면 Locked 로 실패하고 쓰지 않는다", function()
			local env = newEnv()
			local a, b = env.session("A", "a"), env.session("B", "b")
			loadOk(env, a)
			env.backend:clearHistory()
			local result = env.call(b, "load")
			expect(result.Ok).toBe(false)
			expect(result.Code).toBe("Locked")
			expect(result.WaitedSeconds).toBeGreaterThanOrEqual(cfg.LoadMaxWait)
			expect(result.WaitedSeconds).toBeLessThan(cfg.LoadMaxWait + cfg.LockRetryInterval)
			expect(b:getState()).toBe("Failed")
			expect(#env.backend:writes(STORE, KEY)).toBe(0)
			expect(env.raw().Lock.SessionId).toBe("S-a")
			expect(env.run(function()
				return b:abandon() -- 남의 잠금이라 아무것도 하지 않는다
			end).Skipped).toBe(true)
			expect(#env.backend:writes(STORE, KEY)).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("재시도", function()
		t.test("일시 오류는 백오프(1·2 초) 뒤 재시도해서 성공한다", function()
			local env = newEnv()
			env.backend:failNext("UpdateAsync", 2, "502: API Services rejected request with error")
			local result = loadOk(env, env.session("A", "a"))
			expect(result.Attempts).toBe(3)
			expect(env.sleeps[1].seconds).toBe(backoff(1))
			expect(env.sleeps[2].seconds).toBe(backoff(2))
			expect(env.backend.calls[1].time).toBe(START)
			expect(env.backend.calls[2].time).toBe(START + backoff(1))
			expect(env.backend.calls[3].time).toBe(START + backoff(1) + backoff(2))
			expect(result.WaitedSeconds).toBe(backoff(1) + backoff(2))
		end)

		t.test("스로틀 오류는 더 오래 기다린다(7초부터)", function()
			local env = newEnv()
			env.backend:throttleNext("UpdateAsync", 1)
			env.backend:failNext("UpdateAsync", 1, "503: 일시") -- 스로틀 1회차 7초, 일시 오류 2회차 2초
			local result = loadOk(env, env.session("A", "a"))
			expect(result.Attempts).toBe(3)
			expect(env.sleeps[1].seconds).toBe(cfg.ThrottleBaseDelay)
			expect(env.sleeps[2].seconds).toBe(backoff(2))
		end)

		t.test("최대 재시도를 넘으면 StoreError 이고 저장소에 한 번도 쓰지 않는다", function()
			local env = newEnv()
			local a = env.session("A", "a")
			env.backend:failNext("UpdateAsync", 99, "503: 계속 실패")
			local result = env.call(a, "load")
			expect(result.Ok).toBe(false)
			expect(result.Code).toBe("StoreError")
			expect(result.Attempts).toBe(cfg.MaxRetries + 1)
			expect(result.Message).toContain("503")
			local delays = {}
			for _, sleep in env.sleeps do
				table.insert(delays, sleep.seconds)
			end
			for index, seconds in delays do
				expect(seconds).toBe(backoff(index))
			end
			expect(#delays).toBe(cfg.MaxRetries)
			expect(a:getState()).toBe("Failed")
			expect(#env.backend:writes(STORE, KEY)).toBe(0)
		end)

		t.test(
			"잠금 대기는 재시도 횟수에 세지 않는다(대기 뒤에도 MaxRetries 번 재시도할 수 있다)",
			function()
				local env = newEnv()
				local a, b = env.session("A", "a"), env.session("B", "b")
				local profile = loadOk(env, a).Profile
				local job = env.start(b, "load")
				env.advance(4) -- Locked 로 두 번 기다렸다
				env.call(a, "release", profile)
				env.backend:failNext("UpdateAsync", cfg.MaxRetries, "503: x") -- 대기가 끝난 뒤 연속 실패
				local result = env.finish(job, 120)
				expect(result.Ok).toBe(true)
				expect(result.Attempts).toBe(2 + cfg.MaxRetries + 1)
			end
		)

		t.test("ApiDisabled·Fatal 은 재시도 없이 즉시 중단한다", function()
			local env = newEnv()
			env.backend:blockApi("A")
			local blocked = env.run(function()
				return env.session("A", "a"):load()
			end)
			expect(blocked.Code).toBe("ApiDisabled")
			expect(blocked.Attempts).toBe(1)
			local env2 = newEnv()
			env2.backend:failNext("UpdateAsync", 1, "105: Serialized value exceeds the 4MB limit")
			local fatal = env2.run(function()
				return env2.session("A", "a"):load()
			end)
			expect(fatal.Code).toBe("Fatal")
			expect(fatal.Attempts).toBe(1)
			expect(#env.sleeps + #env2.sleeps).toBe(0)
		end)

		t.test(
			"save 의 ApiDisabled·Fatal 도 재시도 없이 중단하고 상태는 Loaded 로 남는다",
			function()
				local env = newEnv()
				local a = env.session("A", "a")
				local profile = loadOk(env, a).Profile
				env.backend:blockApi("A")
				local blocked = env.call(a, "save", profile)
				expect(blocked.Code).toBe("ApiDisabled")
				expect(blocked.Attempts).toBe(1)
				env.backend:blockApi("A", false)
				env.backend:failNext("UpdateAsync", 1, "105: Serialized value exceeds the 4MB limit")
				local fatal = env.call(a, "save", profile)
				expect(fatal.Code).toBe("Fatal")
				expect(fatal.Attempts).toBe(1)
				expect(#env.sleeps).toBe(0)
				expect(a:getState()).toBe("Loaded")
			end
		)

		t.test("save 의 일시 오류는 재시도하고, 소진돼도 상태는 Loaded 로 남는다", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			profile.Points = 11
			env.backend:failNext("UpdateAsync", 1, "503: x")
			local retried = env.call(a, "save", profile)
			expect(retried.Ok).toBe(true)
			expect(retried.Attempts).toBe(2)
			env.backend:failNext("UpdateAsync", 99, "503: x")
			profile.Points = 12
			local failed = env.call(a, "save", profile)
			expect(failed.Ok).toBe(false)
			expect(failed.Code).toBe("StoreError")
			expect(failed.Attempts).toBe(cfg.MaxRetries + 1)
			expect(a:getState()).toBe("Loaded")
			expect(env.raw().Profile.Points).toBe(11)
			env.backend:clearInjections()
			expect(env.call(a, "save", profile).Ok).toBe(true)
			expect(env.raw().Profile.Points).toBe(12)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("실패하면 덮어쓰지 않는다 (D-031)", function()
		t.test("불러오기에 실패하면 저장소를 한 번도 쓰지 않는다(덮어쓰기 금지)", function()
			for _, failure in { "store", "locked", "api" } do
				local env = newEnv()
				local original = env.seed({ Lock = failure == "locked" and foreignLock("S-x", START) or nil })
				local a = env.session("A", "a")
				if failure == "store" then
					env.backend:failNext("UpdateAsync", 99, "503: x")
				elseif failure == "api" then
					env.backend:blockApi("A")
				end
				local result = env.call(a, "load")
				expect(result.Ok).toBe(false)
				expect(a:getState()).toBe("Failed")
				expect(env.run(function()
					return a:save(Schema.new(START)) -- 실패한 세션이 기본 프로필을 저장하려 해도
				end).Code).toBe("NotLoaded")
				expect(env.call(a, "release", Schema.new(START)).Skipped).toBe(true)
				expect(#env.backend:writes(STORE, KEY)).toBe(0)
				expect(env.raw()).toEqual(original)
			end
		end)

		t.test("응답 유실 뒤 재시도는 내 잠금을 알아본다(불러오기)", function()
			local env = newEnv()
			local a = env.session("A", "a")
			env.backend:failAfterWriteNext("UpdateAsync", 1, "503: 응답 유실")
			local result = loadOk(env, a)
			expect(result.Attempts).toBe(2)
			expect(result.WasNew).toBe(true) -- 첫 시도가 새 프로필을 써 버렸지만 새 플레이어였다는 사실은 유지
			expect(a:getRev()).toBe(2)
			expect(env.raw().Rev).toBe(2)
			expect(env.raw().Lock.SessionId).toBe("S-a")
			expect(#env.backend:writes(STORE, KEY)).toBe(2)
		end)

		t.test("응답 유실 뒤 재시도는 내 쓰기를 알아본다(save·release)", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			profile.Points = 31
			env.backend:clearHistory()
			env.backend:failAfterWriteNext("UpdateAsync", 1, "503: 응답 유실")
			local saved = env.call(a, "save", profile)
			expect(saved.Ok).toBe(true)
			expect(saved.Attempts).toBe(2)
			expect(a:getState()).toBe("Loaded")
			expect(#env.backend:writes(STORE, KEY)).toBe(1) -- 재시도가 다시 쓰지 않았다
			expect(a:getRev()).toBe(env.raw().Rev)
			profile.Points = 32
			expect(env.run(function()
				return a:save(profile) -- Rev 를 제대로 이어받았으니 다음 저장도 정상
			end).Ok).toBe(true)
			env.backend:failAfterWriteNext("UpdateAsync", 1, "503: 응답 유실")
			local released = env.call(a, "release", profile)
			expect(released.Ok).toBe(true)
			expect(a:getState()).toBe("Released")
			expect(env.raw().Lock).toBeNil()
			expect(env.raw().Profile.Points).toBe(32)
		end)

		t.test("abandon 은 내 잠금일 때만 Lock 을 지우고 프로필은 그대로", function()
			local env = newEnv()
			env.seed()
			local a = env.session("A", "a")
			env.backend:failAfterWriteNext("UpdateAsync", 99, "503: 응답은 늘 유실") -- 매번 써졌지만 실패로 보인다
			local result = env.call(a, "load")
			expect(result.Code).toBe("StoreError")
			expect(env.raw().Lock.SessionId).toBe("S-a") -- 사실은 잠금을 쥐고 있다
			env.backend:clearInjections()
			local before = env.raw()
			local abandoned = env.call(a, "abandon")
			expect(abandoned.Ok).toBe(true)
			expect(abandoned.Skipped).toBe(false)
			expect(env.raw().Lock).toBeNil()
			expect(env.raw().Profile).toEqual(before.Profile)
			expect(env.raw().Rev).toBe(before.Rev + 1)
			expect(a:getRev()).toBe(env.raw().Rev)
			local writes = #env.backend:writes(STORE, KEY)
			expect(env.run(function()
				return a:abandon() -- 두 번째는 내 잠금이 아니므로(이미 없다) 아무것도 하지 않는다
			end).Skipped).toBe(true)
			expect(#env.backend:writes(STORE, KEY)).toBe(writes)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("취소(ShouldCancel)", function()
		-- flag.left 가 true 가 되면 플레이어가 나간 것으로 본다
		local function leaving(flag)
			return {
				ShouldCancel = function()
					return flag.left
				end,
			}
		end

		t.test("잠금을 기다리다 플레이어가 나가면 Cancelled, 아무것도 쓰지 않는다", function()
			local env = newEnv()
			local flag = { left = false }
			local a, b = env.session("A", "a"), env.session("B", "b", leaving(flag))
			loadOk(env, a)
			env.backend:clearHistory()
			local job = env.start(b, "load")
			env.advance(4)
			expect(job.done).toBe(false)
			flag.left = true
			local result = env.finish(job, 10)
			expect(result.Code).toBe("Cancelled")
			expect(b:getState()).toBe("Failed")
			expect(#env.backend:writes(STORE, KEY)).toBe(0)
			local calls = #env.backend.calls
			local gone = env.session("C", "c", leaving({ left = true }))
			expect(env.call(gone, "load").Code).toBe("Cancelled") -- 처음부터 나간 상태
			expect(#env.backend.calls).toBe(calls) -- 저장소를 부르지 않는다
		end)

		t.test("잠금을 얻는 도중 나가면 방금 얻은 잠금을 바로 푼다", function()
			local env = newEnv()
			local original = env.seed()
			local flag = { left = false }
			local a = env.session("A", "a", leaving(flag))
			env.backend:setLatency(2)
			local job = env.start(a, "load")
			env.advance(1)
			flag.left = true -- 쓰기가 끝나기 전에 나간다
			local result = env.finish(job, 20)
			expect(result.Code).toBe("Cancelled")
			expect(a:getState()).toBe("Failed")
			expect(env.raw().Lock).toBeNil()
			expect(env.raw().Profile).toEqual(original.Profile)
			expect(env.writesBy("A")).toBe(2) -- 잠금 획득 + 잠금 해제
		end)
	end)

	----------------------------------------------------------------------
	t.describe("해제와 기한", function()
		t.test("해제는 진행 중인 저장이 끝나길 기다린 뒤 쓴다(저장 → 해제 순서)", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			env.backend:clearHistory()
			env.backend:setLatency(2)
			profile.Points = 8
			local saveJob = env.start(a, "save", profile)
			local releaseJob = env.start(a, "release", profile)
			expect(a:isBusy()).toBe(true)
			env.advance(1)
			expect(releaseJob.done).toBe(false)
			expect(env.finish(saveJob, 10).Ok).toBe(true)
			expect(env.finish(releaseJob, 20).Ok).toBe(true)
			local writes = env.backend:writes(STORE, KEY)
			expect(#writes).toBe(2)
			expect(writes[1].value.Lock).never.toBeNil() -- 먼저 저장(잠금 유지)
			expect(writes[2].value.Lock).toBeNil() -- 그 뒤 해제
			expect(a:getState()).toBe("Released")
		end)

		t.test("진행 중인 저장이 ReleaseBusyWait 를 넘기면 Busy 로 포기한다", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			env.backend:setLatency(cfg.ReleaseBusyWait + 20)
			env.start(a, "save", profile)
			local result = env.run(function()
				return a:release(profile)
			end, cfg.ReleaseBusyWait + 5)
			expect(result.Code).toBe("Busy")
			expect(result.Skipped).toBe(true)
		end)

		t.test("release 는 Deadline 을 넘기게 되면 Timeout, 이후 다시 시도할 수 있다", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			env.backend:failNext("UpdateAsync", 99, "503: x")
			local result = env.call(a, "release", profile, { Deadline = env.clock.now() + backoff(1) + backoff(2) })
			expect(result.Ok).toBe(false)
			expect(result.Code).toBe("Timeout")
			expect(result.Attempts).toBe(3) -- 대기 backoff(1)·backoff(2) 뒤까지 재시도, 다음 대기는 기한을 넘긴다
			expect(a:getState()).toBe("Releasing") -- Released 도 Loaded 도 아니다
			expect(env.raw().Lock.SessionId).toBe("S-a") -- 잠금은 LockTimeout 뒤 만료된다
			env.backend:clearInjections()
			expect(env.call(a, "save", profile).Code).toBe("NotLoaded") -- 해제 중에는 저장하지 않는다
			expect(env.call(a, "release", profile).Ok).toBe(true)
			expect(env.raw().Lock).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("마이그레이션과 손상 데이터", function()
		t.test("옛 프로필(Format 없음)은 봉투로 감싸고 Version 을 붙인다", function()
			local env = newEnv()
			env.backend:poke(STORE, KEY, { Points = 55, Unlocked = { Mil_Tank_T1 = true } })
			local result = loadOk(env, env.session("A", "a"))
			expect(result.Profile.Points).toBe(55)
			expect(result.Report.Migrated).toBe(true)
			expect(result.WasNew).toBe(false)
			local raw = env.raw()
			expect(raw.Format).toBe(1)
			expect(raw.Rev).toBe(1)
			expect(raw.Profile.Version).toBe(Schema.CURRENT_VERSION)
			expect(raw.Profile.Unlocked.Mil_Tank_T1).toBe(true)
		end)

		t.test("손상된 값은 던지지 않고 불러오며 원본을 Recovered 에 보존한다", function()
			local env = newEnv()
			env.backend:poke(STORE, KEY, "garbage")
			local result = loadOk(env, env.session("A", "a"))
			expect(result.Profile.Points).toBe(0)
			expect(env.raw().Profile.Recovered._Root).toBe("garbage")
			local env2 = newEnv()
			env2.seed()
			local record = env2.raw()
			record.Profile.Points = "abc"
			env2.backend:poke(STORE, KEY, record)
			expect(loadOk(env2, env2.session("A", "a")).Profile.Recovered.Points).toBe("abc")
		end)

		t.test("알 수 없는 봉투·미래 버전 필드는 저장해도 지워지지 않는다", function()
			local env = newEnv()
			local record = env.seed({ Extra = { Note = "keep" } })
			record.Profile.Version = 99
			record.Profile.NewSystem = { Level = 3 }
			env.backend:poke(STORE, KEY, record)
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			profile.Points = 1
			env.call(a, "save", profile)
			env.call(a, "release", profile)
			local raw = env.raw()
			expect(raw.Extra).toEqual({ Note = "keep" })
			expect(raw.Profile.Version).toBe(99)
			expect(raw.Profile.NewSystem).toEqual({ Level = 3 })
			expect(raw.Profile.Points).toBe(1)
		end)

		t.test("한도 초과·직렬화 불가 저장은 쓰지 않고 상태는 Loaded 로 남는다", function()
			local env = newEnv()
			local a = env.session("A", "a", { Config = setmetatable({ MaxProfileBytes = 400 }, { __index = cfg }) })
			local profile = loadOk(env, a).Profile
			env.backend:clearHistory()
			profile.Unlocked = { [string.rep("A", 500)] = true }
			local big = env.call(a, "save", profile)
			expect(big.Code).toBe("TooLarge")
			profile.Unlocked = { Bad = 0 / 0 }
			local invalid = env.call(a, "save", profile)
			expect(invalid.Code).toBe("Invalid")
			expect(#env.backend:writes(STORE, KEY)).toBe(0)
			expect(a:getState()).toBe("Loaded")
		end)
	end)

	----------------------------------------------------------------------
	-- 응답 유실과 해제 경합(데이터 손실 시나리오). 세션 단위.
	t.describe("응답 유실의 지속과 저장·해제 경합", function()
		t.test("응답 유실로 save 가 실패해도 다음 save·release 는 LockLost 가 아니다", function()
			local env = newEnv()
			local a = env.session("A", "a")
			local profile = loadOk(env, a).Profile
			profile.Points = 31
			env.backend:clearHistory()
			-- 쓰기는 일어나는데 호출자는 오류만 받는다(첫 시도 + MaxRetries 번 모두): 한 호출 안에서는 끝내 성공을 확인하지 못한다
			env.backend:failAfterWriteNext("UpdateAsync", cfg.MaxRetries + 1, "503: 응답 유실")
			local lost = env.call(a, "save", profile)
			expect(lost.Ok).toBe(false)
			expect(lost.Code).toBe("StoreError")
			expect(a:getState()).toBe("Loaded") -- 잠금을 잃은 것이 아니다
			expect(env.raw().Profile.Points).toBe(31) -- 그 사이 저장소에는 실제로 써졌다
			expect(env.raw().Lock.SessionId).toBe("S-a")
			env.backend:clearInjections()
			profile.Points = 32
			local again = env.call(a, "save", profile) -- 이 저장이 내 이전 쓰기를 알아보지 못하면 LockLost 로 오판한다
			expect(again.Code).toBe("Ok")
			expect(a:getState()).toBe("Loaded")
			expect(env.raw().Profile.Points).toBe(32)
			expect(a:getRev()).toBe(env.raw().Rev)
			-- 해제 저장도 마찬가지다
			env.backend:failAfterWriteNext("UpdateAsync", cfg.MaxRetries + 1, "503: 응답 유실")
			profile.Points = 33
			expect(env.call(a, "save", profile).Code).toBe("StoreError")
			env.backend:clearInjections()
			profile.Points = 34
			local released = env.call(a, "release", profile)
			expect(released.Ok).toBe(true)
			expect(a:getState()).toBe("Released")
			expect(env.raw().Lock).toBeNil() -- 잠금이 풀렸다(다른 서버가 LockTimeout 을 기다리지 않는다)
			expect(env.raw().Profile.Points).toBe(34)
		end)

		t.test(
			"마지막 시도의 응답이 유실된 해제도 다시 부르면 최신 스냅샷으로 풀린다",
			function()
				local env = newEnv()
				local a = env.session("A", "a")
				local profile = loadOk(env, a).Profile
				profile.Points = 41
				env.backend:failNext("UpdateAsync", cfg.MaxRetries, "503: 일시 장애") -- 앞선 시도는 쓰기 전에 실패
				env.backend:failAfterWriteNext("UpdateAsync", 1, "503: 응답 유실") -- 마지막 시도는 써졌지만 응답이 유실
				local lost = env.call(a, "release", profile)
				expect(lost.Ok).toBe(false)
				expect(lost.Code).toBe("StoreError")
				expect(a:getState()).toBe("Releasing")
				expect(env.raw().Lock).toBeNil() -- 사실은 풀렸다
				expect(env.raw().Profile.Points).toBe(41)
				env.backend:clearInjections()
				profile.Points = 42
				local again = env.call(a, "release", profile) -- 내 이전 해제를 알아보고 LockLost 로 오판하지 않는다
				expect(again.Ok).toBe(true)
				expect(a:getState()).toBe("Released")
				expect(env.raw().Lock).toBeNil()
				expect(env.raw().Profile.Points).toBe(42)
			end
		)

		t.test(
			"마지막 시도의 응답이 유실된 저장 뒤 해제는 LockLost 가 아니다(save 에서 release 로)",
			function()
				local env = newEnv()
				local a = env.session("A", "a")
				local profile = loadOk(env, a).Profile
				profile.Points = 51
				env.backend:failNext("UpdateAsync", cfg.MaxRetries, "503: 일시 장애")
				env.backend:failAfterWriteNext("UpdateAsync", 1, "503: 응답 유실")
				expect(env.call(a, "save", profile).Code).toBe("StoreError")
				expect(env.raw().Profile.Points).toBe(51)
				env.backend:clearInjections()
				profile.Points = 52
				local released = env.call(a, "release", profile)
				expect(released.Ok).toBe(true)
				expect(a:getState()).toBe("Released")
				expect(env.raw().Lock).toBeNil()
				expect(env.raw().Profile.Points).toBe(52)
			end
		)

		t.test(
			"저장이 재시도 중일 때 해제가 오면 저장은 Superseded 로 멈추고 해제가 마지막 값을 쓴다",
			function()
				local env = newEnv()
				local a = env.session("A", "a")
				local profile = loadOk(env, a).Profile
				env.backend:clearHistory()
				env.backend:failNext("UpdateAsync", 2, "503: 일시 장애")
				profile.Points = 8
				local saveJob = env.start(a, "save", profile)
				env.advance(backoff(1) / 2) -- 첫 실패 뒤 재시도 대기 중
				expect(a:isBusy()).toBe(true)
				expect(env.writesBy("A")).toBe(0)
				profile.Points = 9
				local releaseJob = env.start(a, "release", profile)
				local saved = env.finish(saveJob, 5) -- 백오프(1·2초)를 다 기다리지 않고 BusyPollInterval 안에 멈춘다
				expect(saved.Ok).toBe(false)
				expect(saved.Code).toBe("Superseded")
				expect(env.finish(releaseJob, 20).Ok).toBe(true)
				local writes = env.backend:writes(STORE, KEY)
				expect(#writes).toBe(1) -- 저장(8)은 쓰이지 않았고
				expect(writes[1].value.Lock).toBeNil() -- 해제가 마지막 값(9)을 잠금 없이 썼다
				expect(writes[1].value.Profile.Points).toBe(9)
				expect(a:getState()).toBe("Released")
				expect(env.raw().Profile.Points).toBe(9)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 실제 DataService 소스를 ServiceWorld 에서 실행하는 시나리오: 저장소를 얻지 못할 때 · 서버 종료 · 틱 간격 · 이전 세션 대기
	t.describe("DataService 시나리오", function()
		local STEP = 0.25
		local Strings = t.load("shared/Config/Strings")
		local STORE_NAME = cfg.StoreName
		local STUDIO_STORE_NAME = cfg.StoreName .. cfg.StudioStoreSuffix
		local NO_JITTER = {
			Data = function(section)
				section.RetryJitter = 0 -- 재시도 대기를 정확히 계산할 수 있게
			end,
		}

		local function newService(opts)
			opts = opts or {}
			local clock = opts.clock or ServiceWorld.newClock({ epoch = START })
			local backend = opts.backend or FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
			local world = ServiceWorld.new({
				services = { "DataService" },
				serverName = opts.name or "A",
				isStudio = opts.isStudio,
				scheduler = true,
				sharedClock = clock,
				dataBackend = backend,
				config = opts.config,
			})
			return { world = world, backend = backend, clock = clock, data = world.Services.DataService }
		end

		local function startService(server)
			expect(server.world.init()).toBeNil()
			expect(server.world.start()).toBeNil()
		end

		local function run(servers, seconds)
			local worlds = {}
			for _, server in servers do
				table.insert(worlds, server.world)
			end
			ServiceWorld.stepAll(worlds, seconds, STEP)
		end

		local function settle(server, player, servers) -- 불러오기(Loading)가 끝날 때까지 시간을 흘린다
			for _ = 1, 600 do
				if server.data.getState(player) ~= "Loading" then
					return
				end
				run(servers or { server }, STEP)
			end
			error("불러오기가 끝나지 않았다: " .. player.Name, 2)
		end

		local function join(server, name, userId)
			local player = server.world.addPlayer(name, userId)
			settle(server, player)
			return player
		end

		local function keyOf(userId)
			return cfg.KeyPrefix .. tostring(userId)
		end

		local function updateCallsOf(backend, userId)
			local list = {}
			for _, call in backend.calls do
				if call.op == "UpdateAsync" and call.key == keyOf(userId) then
					table.insert(list, call)
				end
			end
			return list
		end

		local function givePoints(server, player, amount, opts)
			return server.data.mutate(player, function(profile)
				profile.Points += amount
				return true
			end, opts)
		end

		t.test(
			"GetDataStore 가 오류를 던져도 메모리로 대체하지 않고 Kick, 어떤 저장도 없다",
			function()
				-- 라이브는 어떤 경우에도 대체하지 않는다. Studio(대체 켬)도 대체하는 것은 API 차단 프로브뿐이고 GetDataStore 실패는 아니다.
				for _, studio in { false, true } do
					local server = newService({ isStudio = studio })
					server.world.DataStoreService.GetDataStore = function()
						error("GetDataStore 시험용 오류: 서비스를 쓸 수 없다", 0)
					end
					local failures = {}
					server.data.LoadFailed:Connect(function(_, code)
						table.insert(failures, code)
					end)
					startService(server)
					expect(server.data.getStoreMode()).toBe("DataStore") -- "Memory" 가 아니다
					local player = join(server, "p", USER)
					expect(server.data.getState(player)).toBe("Failed")
					expect(failures).toEqual({ "StoreError" })
					expect(#server.world.kicks).toBe(1)
					expect(server.world.kicks[1].message).toBe(Strings.Data.KickStoreError)
					expect(server.data.mutate(player, function()
						return false
					end)).toBe(false)
					run({ server }, cfg.LockTimeout) -- 잠금 정리(abandon)까지 끝난 뒤에도
					expect(server.data.getStoreMode()).toBe("DataStore")
					expect(#server.backend.calls).toBe(0) -- 저장소에는 한 번도 닿지 않았다
					expect(server.backend:keys(STORE_NAME)).toEqual({})
					expect(server.backend:keys(STUDIO_STORE_NAME)).toEqual({})
					expect(server.world.warned("메모리 저장소")).toBe(false)
					expect(server.world.taskErrors).toEqual({})
				end
			end
		)

		t.test(
			"BindToClose 해제 저장은 Deadline 을 받아 예산 안에서 재시도를 멈춘다(Timeout)",
			function()
				local server = newService({ config = NO_JITTER })
				startService(server)
				local player = join(server, "p", USER)
				givePoints(server, player, 5)
				server.backend:failNext("UpdateAsync", 99, "503: 저장소 장애")
				local result = server.world.shutdown()
				expect(result.finished).toBe(true)
				-- 대기 backoff(1)~backoff(4) 뒤에 다음 대기(backoff(5))가 예산을 넘기므로 그 자리에서 멈춘다(Deadline 이 없으면 예산 끝까지 간다)
				local stopAt = backoff(1) + backoff(2) + backoff(3) + backoff(4)
				expect(result.elapsed >= stopAt - STEP).toBe(true)
				expect(result.elapsed <= stopAt + 2 * STEP).toBe(true)
				expect(result.elapsed < cfg.BindToCloseBudget - 1).toBe(true)
				expect(server.world.warned("해제 저장 실패(Timeout)")).toBe(true)
				expect(server.world.warned("예산")).toBe(false) -- 바깥 루프가 끊은 것이 아니라 해제 쪽이 스스로 멈췄다
				expect(#updateCallsOf(server.backend, USER)).toBe(1 + 5) -- 불러오기 1 + 해제 5 번 시도
				expect(server.backend:raw(STORE_NAME, keyOf(USER)).Lock).never.toBeNil() -- 못 푼 잠금은 LockTimeout 뒤 만료된다
			end
		)

		t.test(
			"종료 때 잠금을 기다리며 불러오는 중인 플레이어는 취소되고 아무것도 쓰지 않는다",
			function()
				local clock = ServiceWorld.newClock({ epoch = START })
				local backend = FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })
				local a = newService({ name = "A", clock = clock, backend = backend })
				local b = newService({ name = "B", clock = clock, backend = backend })
				startService(a)
				startService(b)
				join(a, "원래 서버", USER) -- A 가 신선한 잠금을 쥔다
				backend:clearHistory()
				local waiting = b.world.addPlayer("대기", USER)
				run({ b }, 5)
				expect(b.data.getState(waiting)).toBe("Loading") -- 잠금을 기다리는 중
				local callsBefore = backend:countCalls(nil, "B")
				local result = b.world.shutdown()
				expect(result.finished).toBe(true)
				expect(result.elapsed <= cfg.LockRetryInterval + 2 * STEP).toBe(true) -- 다음 점검에서 바로 멈춘다(LoadMaxWait 까지 가지 않는다)
				expect(b.world.warned("예산")).toBe(false)
				expect(b.data.getState(waiting)).toBe("None") -- 정리됐다
				expect(#b.world.kicks).toBe(0)
				expect(backend:countCalls(nil, "B")).toBe(callsBefore) -- 종료 뒤에는 B 가 저장소를 부르지 않는다
				expect(backend:raw(STORE_NAME, keyOf(USER)).Lock.JobId).toBe("JOB-A") -- A 의 잠금은 그대로
				expect(b.world.taskErrors).toEqual({})
			end
		)

		t.test(
			"종료 때 잠금을 얻는 중이던 플레이어는 얻은 잠금을 풀고 ProfileLoaded 도 없다",
			function()
				local server = newService()
				startService(server)
				local loaded = 0
				server.data.ProfileLoaded:Connect(function()
					loaded += 1
				end)
				server.backend:setLatency(5)
				local player = server.world.addPlayer("p", USER)
				run({ server }, 1)
				expect(server.data.getState(player)).toBe("Loading") -- 쓰기 요청이 진행 중
				local result = server.world.shutdown()
				expect(result.finished).toBe(true)
				expect(result.elapsed < cfg.BindToCloseBudget - 1).toBe(true) -- 잠금 획득 + 해제만큼만 걸린다
				expect(loaded).toBe(0)
				expect(server.data.getState(player)).toBe("None")
				local record = server.backend:raw(STORE_NAME, keyOf(USER))
				expect(record == nil or record.Lock == nil).toBe(true) -- 얻었다면 반드시 풀렸다
				expect(server.world.warned("예산")).toBe(false)
			end
		)

		t.test(
			"이전 세션 정리가 끝나지 않아도 LoadMaxWait 뒤에는 불러오기를 이어 간다",
			function()
				local server = newService()
				startService(server)
				local first = join(server, "p", USER)
				givePoints(server, first, 3)
				server.backend:clearHistory()
				local slowed = false
				server.backend:setLatency(function()
					if not slowed then
						slowed = true
						return 100000 -- 해제 저장 하나가 사실상 끝나지 않는다
					end
					return nil
				end)
				server.world.removePlayer(first)
				local second = server.world.addPlayer("p 재접속", USER) -- 이전 세션의 해제가 진행 중인 채로 재접속
				run({ server }, cfg.LoadMaxWait - 5)
				expect(server.data.getState(second)).toBe("Loading")
				expect(#updateCallsOf(server.backend, USER)).toBe(1) -- 아직 이전 세션을 기다리는 중(해제 저장 호출 하나뿐)
				run({ server }, 10)
				expect(#updateCallsOf(server.backend, USER) >= 2).toBe(true) -- 한도를 넘기자 기다리지 않고 자기 불러오기를 시작했다
				expect(server.world.warned("이전 세션의 정리가 끝나지 않았지만")).toBe(true)
				expect(server.world.taskErrors).toEqual({})
			end
		)

		t.test("스케줄러 결정은 SchedulerTick 간격 사이에는 불리지 않는다", function()
			local tick = 10
			local server = newService({
				config = {
					Data = function(section)
						section.SchedulerTick = tick
					end,
				},
			})
			startService(server)
			local player = join(server, "p", USER)
			-- 틱은 서버가 시작된 뒤 tick 초마다 온다. 틱 직후 2.5 초 지점(다음 틱까지 7.5 초)에 맞춘다. 로드 직후의 쓰기 간격(MinWriteInterval)은
			-- 지나 있고 첫 주기 저장(AutoSaveInterval × 0.5 이상)은 아직 아니다.
			for _ = 1, 400 do
				local phase = (server.clock.epoch - START) % tick
				if phase == 2.5 and server.clock.epoch - START > cfg.MinWriteInterval then
					break
				end
				run({ server }, STEP)
			end
			expect((server.clock.epoch - START) % tick).toBe(2.5)
			expect(server.clock.epoch - START < cfg.AutoSaveInterval * 0.5 - tick).toBe(true)
			server.backend:clearHistory()
			givePoints(server, player, 7, { Priority = true, Reason = "Purchase" })
			run({ server }, tick / 2) -- 합치기 지연(PriorityCoalesceDelay)은 지났지만 아직 틱 전이다
			expect(#updateCallsOf(server.backend, USER)).toBe(0)
			run({ server }, tick / 2) -- 다음 틱을 지났다 → 저장한다
			local calls = updateCallsOf(server.backend, USER)
			expect(#calls).toBe(1)
			expect((calls[1].time - START) % tick).toBe(0) -- 틱 경계에서만 저장을 시작한다
			expect(server.backend:raw(STORE_NAME, keyOf(USER)).Profile.Points).toBe(7)
		end)

		t.test(
			"저장이 재시도 중일 때 플레이어가 나가도 마지막 값이 저장되고 잠금이 풀린다",
			function()
				local server = newService({ config = NO_JITTER })
				startService(server)
				local player = join(server, "p", USER)
				run({ server }, cfg.MinWriteInterval + 2)
				server.backend:clearHistory()
				server.backend:failNext("UpdateAsync", 2, "503: 일시 장애")
				givePoints(server, player, 10, { Priority = true, Reason = "Purchase" })
				run({ server }, cfg.PriorityCoalesceDelay + cfg.SchedulerTick + 1) -- 저장이 시작돼 실패한 뒤 재시도 대기 중
				local before = #updateCallsOf(server.backend, USER)
				expect(before >= 1 and before < 3).toBe(true) -- 아직 성공하지 못했다
				expect(server.backend:raw(STORE_NAME, keyOf(USER)).Profile.Points).toBe(0)
				givePoints(server, player, 5) -- 저장 중의 변경(그 저장의 스냅샷에는 없다)
				server.world.removePlayer(player)
				run({ server }, 60)
				-- 재시도 중이던 저장은 해제에 밀려 멈추고(Superseded) 해제가 마지막 값을 쓴다: 실패 호출 + 해제 호출 하나씩
				expect(#updateCallsOf(server.backend, USER)).toBe(before + 1)
				expect(server.world.warned("저장 실패(Superseded)")).toBe(false) -- 정상 경로라 경고가 아니다
				local record = server.backend:raw(STORE_NAME, keyOf(USER))
				expect(record.Lock).toBeNil() -- 저장이 끝난 뒤 해제까지 됐다
				expect(record.Profile.Points).toBe(15) -- 나가기 직전의 마지막 값
				expect(server.data.getState(player)).toBe("None")
				expect(server.world.warned("해제 저장 실패")).toBe(false)
				expect(server.world.taskErrors).toEqual({})
			end
		)
	end)
end
