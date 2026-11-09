--!nonstrict
-- Logic/DataSession 의 순수 규칙 스펙: 오류 분류·재시도 대기·불러오기/저장/해제 변환(decideLoad/decideSave/decideUnlock)·세션 상태 규칙.
-- 저장소를 실제로 거치는 시나리오(잠금 대기·탈취·재시도·응답 유실 …)는 datasession_scenarios.spec. 계약: docs/stages/stage-2a.md §3.3, D-031.
return function(t)
	local expect = t.expect
	local DataSession = t.load("shared/Logic/DataSession")
	local Schema = t.load("shared/Logic/ProfileSchema")
	local Adapter = t.load("shared/Logic/DataStoreAdapter")
	local TableUtil = t.load("shared/Util/TableUtil")
	local cfg = t.load("shared/Config/Data")

	local NOW = 1700000000
	local MINE, OTHER = "SESSION-MINE", "SESSION-OTHER"

	----------------------------------------------------------------------
	t.describe("classifyError", function()
		local cases = {
			-- 스로틀: 문구(대소문자 무시)·301~306
			{ "304: Throttled: DataStore request was added to queue. Key = k", "Throttle" },
			{ "DatastoreThrottled", "Throttle" },
			{ "306: KeyThrottled", "Throttle" },
			{ "TransformThrottle", "Throttle" },
			{ "Request was added to the QUEUE", "Throttle" },
			{ "301: x", "Throttle" },
			{ "306: x", "Throttle" },
			{ "300: x", "Transient" },
			{ "307: x", "Transient" },
			-- 사용 불가: 재시도해도 소용없음
			{ "StudioAccessToApisNotAllowed", "ApiDisabled" },
			{ "403: Studio access to APIs is not allowed", "ApiDisabled" },
			{ "You must publish this place to the web to access DataStore", "ApiDisabled" },
			{ "403: forbidden", "ApiDisabled" },
			-- 치명: 입력 검증 101~107
			{ "101: Key name can't be empty", "Fatal" },
			{ "105: Serialized value exceeds the 4MB limit", "Fatal" },
			{ "107: x", "Fatal" },
			{ "100: x", "Transient" },
			{ "108: x", "Transient" },
			-- 일시 오류: 그 밖의 모든 것
			{ "502: API Services rejected request with error. Error code: 1", "Transient" },
			{ "503: Can't yield in UpdateAsync transform function", "Transient" },
			{ "HTTP 500", "Transient" },
			{ "timeout", "Transient" },
			{ "", "Transient" },
			-- 우선순위: ApiDisabled > Fatal > Throttle > Transient
			{ "403: x (added to queue)", "ApiDisabled" },
			{ "105: Throttled", "Fatal" },
			{ "StudioAccessToApisNotAllowed 105: x", "ApiDisabled" },
		}

		t.test(
			"문구·오류 코드로 Throttle / ApiDisabled / Fatal / Transient 를 가른다(경계값·우선순위)",
			function()
				for _, case in cases do
					local got = DataSession.classifyError(case[1])
					if got ~= case[2] then
						error(string.format("%q → %s 이어야 하는데 %s", case[1], case[2], got))
					end
				end
			end
		)

		t.test("문자열이 아닌 값·nil·tostring 이 터지는 값도 던지지 않고 Transient", function()
			local explosive = setmetatable({}, {
				__tostring = function()
					error("tostring 실패")
				end,
			})
			for _, odd in { 42, true, {}, explosive } do
				expect(DataSession.classifyError(odd)).toBe("Transient")
			end
			expect(DataSession.classifyError(nil)).toBe("Transient")
			expect(DataSession.classifyError(403)).toBe("ApiDisabled") -- 숫자만 있는 오류 코드
		end)
	end)

	----------------------------------------------------------------------
	t.describe("retryDelay", function()
		t.test("일시 오류: min(RetryMaxDelay, RetryBaseDelay × 2^(n-1)) — 설정 값을 쓴다", function()
			local own = {
				RetryBaseDelay = 3,
				RetryMaxDelay = 10,
				ThrottleBaseDelay = 5,
				ThrottleMaxDelay = 12,
				RetryJitter = 0.5,
			}
			expect(DataSession.retryDelay(own, "Transient", 1, 0.5)).toBe(3)
			expect(DataSession.retryDelay(own, "Transient", 2, 0.5)).toBe(6)
			expect(DataSession.retryDelay(own, "Transient", 3, 0.5)).toBe(10) -- 12 → 상한
			expect(DataSession.retryDelay(own, "Throttle", 1, 0.5)).toBe(5)
			expect(DataSession.retryDelay(own, "Throttle", 2, 0.5)).toBe(10)
			expect(DataSession.retryDelay(own, "Throttle", 3, 0.5)).toBe(12)
		end)

		t.test(
			"실제 Config: 공식 그대로(일시 오류·스로틀 각각 2배씩, 상한에서 멈춘다)",
			function()
				for attempt = 1, 8 do
					local transient = math.min(cfg.RetryMaxDelay, cfg.RetryBaseDelay * 2 ^ (attempt - 1))
					local throttle = math.min(cfg.ThrottleMaxDelay, cfg.ThrottleBaseDelay * 2 ^ (attempt - 1))
					expect(DataSession.retryDelay(cfg, "Transient", attempt, 0.5)).toBeNear(transient, 1e-9)
					expect(DataSession.retryDelay(cfg, "Throttle", attempt, 0.5)).toBeNear(throttle, 1e-9)
				end
				expect(DataSession.retryDelay(cfg, "Transient", 1000, 0.5)).toBe(cfg.RetryMaxDelay)
				expect(DataSession.retryDelay(cfg, "Throttle", 1000, 0.5)).toBe(cfg.ThrottleMaxDelay)
				expect(DataSession.retryDelay(cfg, "Throttle", 1, 0.5)).toBeGreaterThan(
					DataSession.retryDelay(cfg, "Transient", 1, 0.5)
				)
			end
		)

		t.test(
			"지터: 상한을 적용한 뒤 (1 + RetryJitter × (random × 2 - 1)) 를 곱하고 0 이상이다",
			function()
				expect(DataSession.retryDelay(cfg, "Transient", 1, 0)).toBeNear(
					cfg.RetryBaseDelay * (1 - cfg.RetryJitter),
					1e-9
				)
				expect(DataSession.retryDelay(cfg, "Transient", 1, 0.999999)).toBeNear(
					cfg.RetryBaseDelay * (1 + cfg.RetryJitter),
					1e-3
				)
				expect(DataSession.retryDelay(cfg, "Transient", 1000, 1)).toBeNear(
					cfg.RetryMaxDelay * (1 + cfg.RetryJitter),
					1e-9
				)
				expect(
					DataSession.retryDelay(
						{ RetryBaseDelay = 1, RetryMaxDelay = 1, RetryJitter = 3 },
						"Transient",
						1,
						0
					)
				).toBe(0)
				expect(DataSession.retryDelay(cfg, "Transient", 2, 0 / 0)).toBe(
					math.min(cfg.RetryMaxDelay, cfg.RetryBaseDelay * 2)
				) -- 이상한 난수는 지터 없음
			end
		)

		t.test("attempt 가 1 보다 작아도 첫 재시도 값(음수·0 대기 금지)", function()
			expect(DataSession.retryDelay(cfg, "Transient", 0, 0.5)).toBe(cfg.RetryBaseDelay)
			expect(DataSession.retryDelay(cfg, "Transient", -3, 0.5)).toBe(cfg.RetryBaseDelay)
		end)
	end)

	----------------------------------------------------------------------
	local function loadCtx(overrides)
		local ctx = {
			JobId = "JOB-A",
			SessionId = MINE,
			Now = NOW,
			LockTimeout = cfg.LockTimeout,
			Schema = Schema,
			SanitizeOptions = { Now = NOW, MaxBalance = 1000, MaxRecoveredEntries = 10, MaxRecoveredBytes = 256 },
		}
		for k, v in overrides or {} do
			ctx[k] = v
		end
		return ctx
	end

	local function envelope(overrides)
		local profile = Schema.new(NOW - 500)
		profile.Points = 40
		local record = { Format = 1, Rev = 7, Profile = profile, SavedAt = NOW - 100 }
		for k, v in overrides or {} do
			record[k] = v
		end
		return record
	end

	local function lockOf(session, refreshedAt)
		return { JobId = "JOB-X", SessionId = session, RefreshedAt = refreshedAt }
	end

	t.describe("decideLoad", function()
		t.test("저장된 값이 없으면 새 프로필·Rev 1·내 잠금(New)", function()
			local record, decision = DataSession.decideLoad(nil, loadCtx())
			expect(decision.Kind).toBe("New")
			expect(decision.Rev).toBe(1)
			expect(decision.Report.WasNew).toBe(true)
			expect(record.Format).toBe(DataSession.FORMAT)
			expect(record.Rev).toBe(1)
			expect(record.Lock).toEqual({ JobId = "JOB-A", SessionId = MINE, RefreshedAt = NOW })
			expect(record.SavedAt).toBe(NOW)
			expect(record.Profile).toEqual(Schema.new(NOW))
			expect(decision.Profile).toEqual(record.Profile)
			expect(decision.Profile).never.toBe(record.Profile) -- 호출자가 가져가는 사본
		end)

		t.test(
			"무잠금 또는 내 잠금이면 프로필을 sanitize 하고 Rev + 1, 내 잠금(Acquired)",
			function()
				for _, lock in { "none", "mine" } do
					local current = envelope({ Lock = lock == "mine" and lockOf(MINE, NOW - 5) or nil })
					current.Profile.Points = "abc" -- 손상된 프로필도 불러올 때 정리한다
					local record, decision = DataSession.decideLoad(current, loadCtx())
					expect(decision.Kind).toBe("Acquired")
					expect(record.Rev).toBe(8)
					expect(record.Profile.Points).toBe(0)
					expect(record.Profile.Recovered.Points).toBe("abc")
					expect(record.Lock.SessionId).toBe(MINE)
					expect(record.Lock.RefreshedAt).toBe(NOW)
					expect(decision.Report.Repaired).toEqual({ "Points" })
				end
			end
		)

		t.test(
			"다른 세션의 잠금: LockTimeout 경계 — 같거나 신선하면 Locked, 넘으면 Stole",
			function()
				local function kindAt(age)
					local current = envelope({ Lock = lockOf(OTHER, NOW - age) })
					local record, decision = DataSession.decideLoad(current, loadCtx())
					return decision.Kind, record, decision
				end
				expect((kindAt(0))).toBe("Locked")
				expect((kindAt(cfg.LockTimeout - 1))).toBe("Locked")
				expect((kindAt(cfg.LockTimeout))).toBe("Locked") -- Now - RefreshedAt <= LockTimeout 는 신선
				expect((kindAt(-1000))).toBe("Locked") -- 미래 시각도 신선
				local kind, record, decision = kindAt(cfg.LockTimeout + 0.001)
				expect(kind).toBe("Stole")
				expect(record.Rev).toBe(8)
				expect(record.Lock.SessionId).toBe(MINE)
				expect(decision.Profile.Points).toBe(40)
				local _, lockedRecord, lockedDecision = kindAt(10)
				expect(lockedRecord).toBeNil() -- 쓰지 않는다
				expect(lockedDecision.HeldBy.SessionId).toBe(OTHER)
				expect(lockedDecision.Profile).toBeNil()
				expect(lockedDecision.Rev).toBeNil()
			end
		)

		t.test("같은 서버(JobId)라도 세션이 다르면 다른 세션이다", function()
			local current = envelope({ Lock = { JobId = "JOB-A", SessionId = OTHER, RefreshedAt = NOW - 1 } })
			expect(select(2, DataSession.decideLoad(current, loadCtx())).Kind).toBe("Locked")
		end)

		t.test("옛 데이터(Format 없는 프로필)는 Profile 로 감싸고 Rev 1 로 시작한다", function()
			local record, decision = DataSession.decideLoad({ Points = 55, Mystery = "x" }, loadCtx())
			expect(decision.Kind).toBe("Acquired")
			expect(record.Rev).toBe(1)
			expect(record.Profile.Points).toBe(55)
			expect(record.Profile.Mystery).toBe("x")
			expect(record.Profile.Version).toBe(Schema.CURRENT_VERSION)
			expect(decision.Report.Migrated).toBe(true)
		end)

		t.test("테이블이 아닌 손상 값도 던지지 않고 Recovered._Root 에 보존한다", function()
			for _, bad in { 5, "text", true } do
				local record, decision = DataSession.decideLoad(bad, loadCtx())
				expect(decision.Kind).toBe("Acquired")
				expect(record.Rev).toBe(1)
				expect(record.Profile.Recovered._Root).toBe(bad)
			end
		end)

		t.test(
			"알 수 없는 봉투 필드는 복사해서 옮기고 더 새로운 Format 은 다운그레이드하지 않는다",
			function()
				local current = envelope({ Extra = { A = { 1 } }, Format = 2 })
				local record = DataSession.decideLoad(current, loadCtx())
				expect(record.Extra).toEqual({ A = { 1 } })
				expect(record.Extra).never.toBe(current.Extra)
				expect(record.Format).toBe(2)
				expect(DataSession.decideLoad(envelope({ Format = 0 }), loadCtx()).Format).toBe(DataSession.FORMAT)
			end
		)

		t.test(
			"이상한 Rev·잠금은 안전하게 처리한다(Rev 는 0 으로, 잠금 모양이 이상하면 없는 셈, 갱신 시각이 없으면 탈취)",
			function()
				for _, bad in { "x", -5, 0 / 0, math.huge } do
					expect(select(1, DataSession.decideLoad(envelope({ Rev = bad }), loadCtx())).Rev).toBe(1)
				end
				expect(select(2, DataSession.decideLoad(envelope({ Lock = "garbage" }), loadCtx())).Kind).toBe(
					"Acquired"
				)
				expect(select(2, DataSession.decideLoad(envelope({ Lock = { JobId = 1 } }), loadCtx())).Kind).toBe(
					"Acquired"
				)
				local noStamp = envelope({ Lock = { SessionId = OTHER } })
				expect(select(2, DataSession.decideLoad(noStamp, loadCtx())).Kind).toBe("Stole")
				local noProfile = envelope()
				noProfile.Profile = nil
				expect(select(2, DataSession.decideLoad(noProfile, loadCtx())).Report.WasNew).toBe(true)
			end
		)

		t.test(
			"순수 함수: 동결한 입력을 고치지 않고 여러 번 불러도 같은 결과(부작용 없음)",
			function()
				local current = TableUtil.deepFreeze(envelope({ Lock = lockOf(OTHER, NOW - 500), Extra = { 1 } }))
				local firstRecord, firstDecision = DataSession.decideLoad(current, loadCtx())
				local secondRecord, secondDecision = DataSession.decideLoad(current, loadCtx())
				expect(firstRecord).toEqual(secondRecord)
				expect(firstDecision).toEqual(secondDecision)
				expect(firstRecord).never.toBe(secondRecord)
				expect(current.Rev).toBe(7)
			end
		)
	end)

	----------------------------------------------------------------------
	local function saveCtx(overrides)
		local snapshot = Schema.new(NOW - 500)
		snapshot.Points = 99
		local ctx = {
			JobId = "JOB-A",
			SessionId = MINE,
			Now = NOW,
			ExpectedRev = 7,
			Snapshot = snapshot,
			Release = false,
		}
		for k, v in overrides or {} do
			ctx[k] = v
		end
		return ctx
	end

	t.describe("decideSave", function()
		t.test(
			"내 잠금(또는 잠금 없음)이고 Rev 가 같으면 Rev + 1, 잠금 갱신, 스냅샷 저장",
			function()
				for _, lock in { "mine", "none" } do
					local current = envelope({ Lock = lock == "mine" and lockOf(MINE, NOW - 30) or nil })
					local ctx = saveCtx()
					local record, code = DataSession.decideSave(current, ctx)
					expect(code).toBe("Ok")
					expect(record.Rev).toBe(8)
					expect(record.Profile).toEqual(ctx.Snapshot)
					expect(record.Profile).never.toBe(ctx.Snapshot)
					expect(record.Lock).toEqual({ JobId = "JOB-A", SessionId = MINE, RefreshedAt = NOW })
					expect(record.SavedAt).toBe(NOW)
					expect(record.Format).toBe(DataSession.FORMAT)
				end
			end
		)

		t.test("해제(Release)는 Lock = nil 로 쓴다", function()
			local record, code =
				DataSession.decideSave(envelope({ Lock = lockOf(MINE, NOW) }), saveCtx({ Release = true }))
			expect(code).toBe("Ok")
			expect(record.Lock).toBeNil()
			expect(record.Rev).toBe(8)
		end)

		t.test(
			"다른 세션의 잠금·Rev 불일치·값 없음·테이블 아님·이상한 잠금은 LockLost 이고 쓰지 않는다",
			function()
				local cases = {
					envelope({ Lock = lockOf(OTHER, NOW) }),
					envelope({ Lock = lockOf(OTHER, NOW - 100000) }), -- 오래된 다른 세션 잠금도 내 것이 아니다
					envelope({ Lock = lockOf(MINE, NOW), Rev = 8 }), -- 내 잠금이어도 Rev 가 다르면
					envelope({ Lock = lockOf(MINE, NOW), Rev = 6 }),
					envelope({ Lock = lockOf(MINE, NOW), Rev = "7" }),
					envelope({ Lock = "garbage" }),
					"text",
					5,
				}
				for index, current in cases do
					local record, code = DataSession.decideSave(current, saveCtx())
					if record ~= nil or code ~= "LockLost" then
						error("케이스 " .. index .. " 가 LockLost 가 아니다: " .. tostring(code))
					end
				end
				local record, code = DataSession.decideSave(nil, saveCtx())
				expect(record).toBeNil()
				expect(code).toBe("LockLost")
			end
		)

		t.test(
			"알 수 없는 봉투 필드와 더 새로운 Format 을 그대로 옮기고, 동결한 입력을 고치지 않는다",
			function()
				local current = TableUtil.deepFreeze(envelope({ Extra = "x", Format = 3, Lock = lockOf(MINE, NOW) }))
				local ctx = saveCtx()
				TableUtil.deepFreeze(ctx.Snapshot)
				local record = DataSession.decideSave(current, ctx)
				local again = DataSession.decideSave(current, ctx)
				expect(record.Extra).toBe("x")
				expect(record.Format).toBe(3)
				expect(record).toEqual(again) -- 여러 번 불려도 같은 결과
			end
		)
	end)

	t.describe("decideUnlock (abandon)", function()
		t.test(
			"내 잠금일 때만 Lock 을 지우고 Rev + 1 — 프로필·SavedAt·알 수 없는 필드는 그대로",
			function()
				local current = envelope({ Lock = lockOf(MINE, NOW - 3), Extra = { 1 } })
				local before = TableUtil.deepCopy(current)
				local record, code = DataSession.decideUnlock(current, { SessionId = MINE, Now = NOW })
				expect(code).toBe("Ok")
				expect(record.Lock).toBeNil()
				expect(record.Rev).toBe(8)
				expect(record.Profile).toEqual(before.Profile)
				expect(record.Profile).never.toBe(current.Profile)
				expect(record.SavedAt).toBe(before.SavedAt)
				expect(record.Extra).toEqual({ 1 })
				expect(current).toEqual(before) -- 입력은 그대로
			end
		)

		t.test("다른 세션의 잠금·잠금 없음·값 없음·테이블 아님은 (nil, NotOwner)", function()
			for _, current in { envelope({ Lock = lockOf(OTHER, NOW) }), envelope(), "text", 5 } do
				local record, code = DataSession.decideUnlock(current, { SessionId = MINE, Now = NOW })
				expect(record).toBeNil()
				expect(code).toBe("NotOwner")
			end
			expect(select(2, DataSession.decideUnlock(nil, { SessionId = MINE, Now = NOW }))).toBe("NotOwner")
		end)
	end)

	----------------------------------------------------------------------
	-- 세션 객체(저장소는 메모리, 대기는 하지 않는 경로만): 상태 규칙
	local function newSession(overrides)
		local counters = { updates = 0 }
		local store = Adapter.memory()
		local inner = Adapter.wrap(store)
		local adapter = {
			get = inner.get,
			update = function(key, transform, userIds)
				counters.updates += 1
				return inner.update(key, transform, userIds)
			end,
		}
		local deps = {
			Config = cfg,
			Adapter = adapter,
			Schema = Schema,
			Key = "User_1",
			UserIds = { 1 },
			JobId = "JOB-A",
			SessionId = MINE,
			MaxBalance = 1000,
			Now = function()
				return NOW
			end,
			Sleep = function()
				error("이 시험은 기다리지 않는다")
			end,
			Random = function()
				return 0.5
			end,
		}
		for k, v in overrides or {} do
			deps[k] = v
		end
		return DataSession.new(deps), counters, store
	end

	t.describe("세션 상태 규칙", function()
		t.test("Idle → Loaded → Released, Rev 는 쓰기마다 1 증가", function()
			local session = newSession()
			expect(session:getState()).toBe("Idle")
			expect(session:getRev()).toBe(0)
			expect(session:getLastWriteAt()).toBe(0)
			local loaded = session:load()
			expect(loaded.Ok).toBe(true)
			expect(loaded.Code).toBe("Ok")
			expect(loaded.WasNew).toBe(true)
			expect(loaded.Stole).toBe(false)
			expect(loaded.Attempts).toBe(1)
			expect(session:getState()).toBe("Loaded")
			expect(session:getRev()).toBe(1)
			expect(session:getLastWriteAt()).toBe(NOW)
			expect(session:save(loaded.Profile).Ok).toBe(true)
			expect(session:getRev()).toBe(2)
			expect(session:release(loaded.Profile).Ok).toBe(true)
			expect(session:getRev()).toBe(3)
			expect(session:getState()).toBe("Released")
		end)

		t.test("load 를 두 번 부르면 error(세션은 한 번만 불러온다)", function()
			local session = newSession()
			session:load()
			expect(function()
				session:load()
			end).toThrow("한 번만")
		end)

		t.test("불러오기 전에는 save 가 NotLoaded(Skipped), release·abandon 은 할 일 없음", function()
			local session, counters = newSession()
			local saved = session:save(Schema.new(NOW))
			expect(saved.Ok).toBe(false)
			expect(saved.Code).toBe("NotLoaded")
			expect(saved.Skipped).toBe(true)
			expect(session:release(Schema.new(NOW))).toEqual({
				Ok = true,
				Code = "Ok",
				Message = "상태: Idle",
				Attempts = 0,
				Skipped = true,
			})
			expect(session:abandon().Skipped).toBe(true)
			expect(counters.updates).toBe(0)
		end)

		t.test("불러온 세션을 abandon 하면 NotLoaded 로 거부(release 로 해제한다)", function()
			local session, counters = newSession()
			session:load()
			local before = counters.updates
			expect(session:abandon().Code).toBe("NotLoaded")
			expect(counters.updates).toBe(before)
			expect(session:getState()).toBe("Loaded")
		end)

		t.test(
			"직렬화 불가 스냅샷은 Invalid, 한도 초과는 TooLarge — 둘 다 쓰지 않고 상태는 Loaded",
			function()
				local session, counters =
					newSession({ Config = setmetatable({ MaxProfileBytes = 300 }, { __index = cfg }) })
				session:load()
				local before = counters.updates
				local invalid = Schema.new(NOW)
				invalid.Points = 0 / 0
				local result = session:save(invalid)
				expect(result.Code).toBe("Invalid")
				expect(result.Skipped).toBe(true)
				local big = Schema.new(NOW)
				big.Unlocked = { [string.rep("A", 400)] = true }
				result = session:save(big)
				expect(result.Code).toBe("TooLarge")
				expect(result.Skipped).toBe(true)
				expect(counters.updates).toBe(before)
				expect(session:getState()).toBe("Loaded")
				expect(session:save(Schema.new(NOW)).Ok).toBe(true) -- 이후 정상 저장은 가능
			end
		)

		t.test(
			"해제 스냅샷이 TooLarge·Invalid 여도 프로필은 쓰지 않고 잠금은 푼다(Released)",
			function()
				for _, bad in { "TooLarge", "Invalid" } do
					local session, _counters, store =
						newSession({ Config = setmetatable({ MaxProfileBytes = 300 }, { __index = cfg }) })
					local loaded = session:load()
					local saved = Schema.new(NOW)
					saved.Points = 77
					expect(session:save(saved).Ok).toBe(true)
					local snapshot = Schema.new(NOW)
					if bad == "TooLarge" then
						snapshot.Unlocked = { [string.rep("A", 400)] = true }
					else
						snapshot.Points = 0 / 0
					end
					local result = session:release(snapshot)
					expect(result.Ok).toBe(false)
					expect(result.Code).toBe(bad) -- 호출자에게는 거부 결과 그대로
					expect(session:getState()).toBe("Released")
					local raw = store:GetAsync("User_1")
					expect(raw.Lock).toBeNil() -- 잠금은 풀렸다(LockTimeout 까지 재접속이 막히지 않는다)
					expect(raw.Profile.Points).toBe(77) -- 마지막으로 저장된 프로필 그대로
					expect(session:release(snapshot).Skipped).toBe(true) -- 이중 해제 무해
					expect(loaded.Ok).toBe(true)
				end
			end
		)

		t.test("필수 의존성이 빠지면 error", function()
			expect(function()
				DataSession.new({ Config = cfg })
			end).toThrow("Adapter")
		end)
	end)

	t.describe("진행 중 저장(busy)", function()
		-- 저장소 호출이 한 번 멈췄다가 재개되는 어댑터(코루틴으로 진행 중인 저장을 흉내)
		local function pausingSession()
			local store = Adapter.memory()
			local inner = Adapter.wrap(store)
			local state = { paused = false, calls = 0 }
			local adapter = {
				get = inner.get,
				update = function(key, transform, userIds)
					state.calls += 1
					if state.pauseNext then
						state.pauseNext = false
						state.paused = true
						coroutine.yield()
					end
					return inner.update(key, transform, userIds)
				end,
			}
			local session = newSession({ Adapter = adapter })
			return session, state, store
		end

		t.test(
			"쓰는 동안 다른 save 는 Busy(Skipped)이고, 호출자가 스냅샷을 고쳐도 저장값은 호출 시점 값",
			function()
				local session, state, store = pausingSession()
				local loaded = session:load()
				local snapshot = loaded.Profile
				snapshot.Points = 10
				state.pauseNext = true
				local thread = coroutine.create(function()
					return session:save(snapshot)
				end)
				coroutine.resume(thread)
				expect(state.paused).toBe(true)
				expect(session:isBusy()).toBe(true)
				snapshot.Points = 999 -- 저장 중에 프로필이 바뀌어도
				local second = session:save(snapshot)
				expect(second.Code).toBe("Busy")
				expect(second.Skipped).toBe(true)
				local _, result = coroutine.resume(thread)
				expect(result.Ok).toBe(true)
				expect(session:isBusy()).toBe(false)
				expect(store:GetAsync("User_1").Profile.Points).toBe(10)
			end
		)
	end)
end
