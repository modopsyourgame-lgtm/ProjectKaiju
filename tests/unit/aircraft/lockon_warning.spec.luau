--!nonstrict
-- D-400 락온 경고(Logic/AircraftWarning 의 LockOn 종류 · Config.AircraftWarning.Kinds.LockOn/Lock) 순수 규칙 스펙 + 변이 시험.
-- 사용자 요청(2026-11-21 3단계): "표적이 된 조종사에게 새 '락온 경고'(이어지는 소리 + 문구)를 띄운다. 발사된 뒤에는 기존 '미사일 접근' 경고가 이어받는다."
-- 확인하는 것: 켜짐 조건(수 ≥ 1 · 만료 시간 안)·모든 항공기에 해당·연속음(Looped) 규칙(소리를 맡을 때마다 Play, 미사일 접근이 가져갔다 돌려주면 다시 이어짐, 한 번만 내는 종류와 다름)·
--   서버 보고(수 → 보낼지 → 값 검증)·설정 구조. 실제 소리·화면은 PROGRESS.md 의 사용자 직접 확인 목록.
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local W = t.load("shared/Logic/AircraftWarning")
	local CONFIG = t.load("shared/Config/AircraftWarning")
	local Strings = t.load("shared/Config/Strings")

	local PATH = "src/shared/Logic/AircraftWarning.luau"

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for key, child in value do
			copy[key] = deepCopy(child)
		end
		return copy
	end

	-- 모든 종류에 올바른 SoundId 를 넣은 설정 사본
	local function soundConfig(patch)
		local cfg = deepCopy(CONFIG)
		for _, entry in cfg.Kinds do
			entry.SoundId = "100" .. tostring(entry.Order)
		end
		if patch ~= nil then
			patch(cfg)
		end
		return cfg
	end

	local function input(now, add)
		local base = { Now = now, FlightModel = "FixedWing", FlareSupported = false, Health = 1000, MaxHealth = 1000 }
		for key, value in add or {} do
			base[key] = value
		end
		return base
	end

	t.describe("설정: LockOn 종류와 Lock 구간", function()
		t.test("LockOn 은 켜져 있고 연속음(Looped, 반복 간격 0)이며 문구가 있다", function()
			local entry = CONFIG.Kinds.LockOn
			expect(entry.Enabled).toBe(true)
			expect(entry.Looped).toBe(true)
			expect(entry.RepeatSeconds).toBe(0)
			expect(entry.SoundId).toBe("") -- 사용자가 올린 ID 를 넣기 전까지 비어 있다(문구만)
			expect(entry.Volume > 0 and entry.Volume <= 1).toBe(true)
			expect(type(Strings.AircraftWarning[entry.TextId])).toBe("string")
			expect(Strings.AircraftWarning[entry.TextId]).toBe(Strings.AircraftWarning.LockOn)
		end)

		t.test("락온(2)은 미사일 접근(1)보다 낮고 지형·손상·플레어보다 높다", function()
			expect(CONFIG.Kinds.MissileApproach.Order < CONFIG.Kinds.LockOn.Order).toBe(true)
			expect(CONFIG.Kinds.LockOn.Order < CONFIG.Kinds.TerrainPullUp.Order).toBe(true)
			expect(CONFIG.Kinds.LockOn.Order < CONFIG.Kinds.HullDamage.Order).toBe(true)
			expect(CONFIG.Kinds.LockOn.Order < CONFIG.Kinds.FlareEmpty.Order).toBe(true)
		end)

		t.test("Lock 구간: 만료가 다시 알림 간격보다 길고 상한이 양수다", function()
			expect(CONFIG.Lock.ExpireSeconds > CONFIG.Lock.ResendSeconds).toBe(true)
			expect(CONFIG.Lock.ResendSeconds > 0).toBe(true)
			expect(CONFIG.Lock.MaxCount >= 1).toBe(true)
		end)

		t.test("Looped 는 LockOn 만 쓴다(다른 종류는 한 번씩 낸다)", function()
			for kind, entry in CONFIG.Kinds do
				expect({ kind, entry.Looped == true }).toEqual({ kind, kind == "LockOn" })
			end
		end)
	end)

	t.describe("step: 락온 경고가 켜지는 조건", function()
		t.test("수가 1 이상이고 만료 시간 안이면 켜진다(경계 포함)", function()
			local fresh = select(2, W.step(CONFIG, W.newState(), input(10, { LockCount = 1, LockAt = 10 })))
			expect(fresh.Active.LockOn).toBe(true)
			expect(fresh.Lines).toEqual({ { Kind = "LockOn", TextId = "LockOn" } })
			local edge = select(
				2,
				W.step(CONFIG, W.newState(), input(10 + CONFIG.Lock.ExpireSeconds, { LockCount = 1, LockAt = 10 }))
			)
			expect(edge.Active.LockOn).toBe(true)
			local stale = select(
				2,
				W.step(
					CONFIG,
					W.newState(),
					input(10 + CONFIG.Lock.ExpireSeconds + 0.01, { LockCount = 1, LockAt = 10 })
				)
			)
			expect(stale.Active.LockOn).toBeNil()
		end)

		t.test("수가 0·없음·이상한 값이면 꺼진다", function()
			for _, add in
				{
					{ LockCount = 0, LockAt = 10 },
					{ LockCount = nil, LockAt = 10 },
					{ LockCount = 1, LockAt = nil },
					{ LockCount = 0 / 0, LockAt = 10 },
					{ LockCount = -3, LockAt = 10 },
					{},
				}
			do
				local result = select(2, W.step(CONFIG, W.newState(), input(10, add)))
				expect(result.Active.LockOn).toBeNil()
			end
		end)

		t.test("모든 항공기(전투기·폭격기·헬기)에 해당한다", function()
			for _, model in { "FixedWing", "Rotary" } do
				local result = select(
					2,
					W.step(CONFIG, W.newState(), input(10, { FlightModel = model, LockCount = 2, LockAt = 10 }))
				)
				expect({ model, result.Active.LockOn }).toEqual({ model, true })
			end
		end)

		t.test("Enabled = false 이거나 종류를 끄면 나오지 않는다", function()
			local all = deepCopy(CONFIG)
			all.Enabled = false
			expect(select(2, W.step(all, W.newState(), input(10, { LockCount = 1, LockAt = 10 }))).Active.LockOn).toBeNil()
			local off = deepCopy(CONFIG)
			off.Kinds.LockOn.Enabled = false
			expect(select(2, W.step(off, W.newState(), input(10, { LockCount = 1, LockAt = 10 }))).Active.LockOn).toBeNil()
			expect(W.appliesTo(off, "LockOn", { FlightModel = "FixedWing" })).toBe(false)
		end)

		t.test("SoundId 가 비어 있으면 문구만 나오고 소리 신호가 없다(오류 없음)", function()
			local state, result = W.step(CONFIG, W.newState(), input(10, { LockCount = 1, LockAt = 10 }))
			expect(result.Lines[1].Kind).toBe("LockOn")
			expect(result.Owner).toBeNil()
			expect(result.Play).toBeNil()
			expect(state.SoundKind).toBeNil()
		end)
	end)

	t.describe("step: 연속음(Looped) 소리 규칙", function()
		local cfg = soundConfig()

		t.test(
			"켜질 때 한 번 Play, 이어지는 동안은 다시 부르지 않고(반복 간격 0), 꺼지면 Stop",
			function()
				local state, first = W.step(cfg, W.newState(), input(10, { LockCount = 1, LockAt = 10 }))
				expect(first.Owner).toBe("LockOn")
				expect(first.Play).toBe("LockOn")
				local again, second = W.step(cfg, state, input(11, { LockCount = 1, LockAt = 11 }))
				expect(second.Play).toBeNil()
				expect(second.Owner).toBe("LockOn")
				local _, off = W.step(cfg, again, input(12, { LockCount = 0, LockAt = 12 }))
				expect(off.Stop).toBe("LockOn")
				expect(off.Owner).toBeNil()
			end
		)

		t.test(
			"미사일 접근이 소리를 가져가면 Stop(락온)·Play(미사일), 미사일이 사라지면 락온 연속음이 다시 Play 된다",
			function()
				local state = select(2, W.step(cfg, W.newState(), input(10, { LockCount = 1, LockAt = 10 })))
				local s1 = select(1, W.step(cfg, W.newState(), input(10, { LockCount = 1, LockAt = 10 })))
				local s2, missile =
					W.step(cfg, s1, input(10.5, { LockCount = 1, LockAt = 10.5, MissileCount = 1, MissileAt = 10.5 }))
				expect(state.Owner).toBe("LockOn")
				expect(missile.Owner).toBe("MissileApproach")
				expect(missile.Stop).toBe("LockOn")
				expect(missile.Play).toBe("MissileApproach")
				expect(#missile.Lines).toBe(2) -- 문구는 둘 다
				local _, back = W.step(cfg, s2, input(11, { LockCount = 1, LockAt = 11 }))
				expect(back.Owner).toBe("LockOn")
				expect(back.Stop).toBe("MissileApproach")
				expect(back.Play).toBe("LockOn") -- 연속음은 다시 맡을 때마다 이어 낸다
			end
		)

		t.test(
			"대조: 한 번만 내는 종류(플레어 소진)는 소리를 되돌려 받아도 다시 내지 않는다",
			function()
				local once = soundConfig(function(c)
					c.FlareEmpty.Mode = nil
				end)
				-- FlareEmpty 는 Looped 가 아니고 RepeatSeconds 0: 한 번 낸 뒤 소리를 빼앗겼다 돌려받아도 Play 가 없다
				local base = { FlareSupported = true, FlareCount = 0 }
				local state = W.newState()
				state.FlareLast = 3
				local s1, r1 = W.step(once, state, input(10, base))
				expect(r1.Play).toBe("FlareEmpty")
				local s2, r2 = W.step(
					once,
					s1,
					input(10.5, { FlareSupported = true, FlareCount = 0, MissileCount = 1, MissileAt = 10.5 })
				)
				expect(r2.Owner).toBe("MissileApproach")
				local _, r3 = W.step(once, s2, input(11, base))
				expect(r3.Owner).toBe("FlareEmpty")
				expect(r3.Play).toBeNil() -- 이미 냈다(락온 연속음과 다르다)
			end
		)

		t.test("꺼졌다 다시 켜지면 다시 Play 한다", function()
			local s1 = select(1, W.step(cfg, W.newState(), input(10, { LockCount = 1, LockAt = 10 })))
			local s2 = select(1, W.step(cfg, s1, input(11, { LockCount = 0, LockAt = 11 })))
			local _, again = W.step(cfg, s2, input(12, { LockCount = 1, LockAt = 12 }))
			expect(again.Play).toBe("LockOn")
		end)

		t.test("입력 상태를 바꾸지 않는다", function()
			local state = W.newState()
			local before = deepCopy(state)
			W.step(cfg, state, input(10, { LockCount = 1, LockAt = 10 }))
			expect(state).toEqual(before)
		end)
	end)

	t.describe("서버 보고: lockReport·shouldSendLock·lockPayload·parseLock", function()
		t.test("lockReport: 수 → 켜짐/수(정수), 이상한 값은 0", function()
			expect(W.lockReport(0)).toEqual({ Active = false, Count = 0, Nearest = nil })
			expect(W.lockReport(1)).toEqual({ Active = true, Count = 1, Nearest = nil })
			expect(W.lockReport(2.9).Count).toBe(2)
			for _, bad in { -1, 0 / 0, math.huge, -math.huge } do
				expect({ tostring(bad), W.lockReport(bad).Count }).toEqual({ tostring(bad), 0 })
			end
		end)

		t.test(
			"shouldSendLock: 처음은 켜졌을 때만, 변화는 바로, 같은 상태는 ResendSeconds 마다",
			function()
				local resend = CONFIG.Lock.ResendSeconds
				local on = W.lockReport(1)
				local off = W.lockReport(0)
				expect(W.shouldSendLock(CONFIG, nil, off, 0)).toBe(false)
				expect(W.shouldSendLock(CONFIG, nil, on, 0)).toBe(true)
				local last = { Active = true, Count = 1, SentAt = 0 }
				expect(W.shouldSendLock(CONFIG, last, on, resend - 0.01)).toBe(false)
				expect(W.shouldSendLock(CONFIG, last, on, resend)).toBe(true)
				expect(W.shouldSendLock(CONFIG, last, W.lockReport(2), 0.1)).toBe(true) -- 수가 바뀜
				expect(W.shouldSendLock(CONFIG, last, off, 0.1)).toBe(true) -- 해제는 바로
				expect(W.shouldSendLock(CONFIG, { Active = false, Count = 0, SentAt = 0 }, off, 100)).toBe(false)
			end
		)

		t.test("lockPayload: Count·ServerTime 뿐이다(표적·위치를 싣지 않는다)", function()
			local payload = W.lockPayload(W.lockReport(3), 42.5)
			expect(payload).toEqual({ Count = 3, ServerTime = 42.5 })
		end)

		t.test("parseLock: 올바른 표만 받고 MaxCount 로 자르고 정수로 내린다", function()
			expect(W.parseLock(CONFIG, { Count = 2 })).toBe(2)
			expect(W.parseLock(CONFIG, { Count = 0 })).toBe(0)
			expect(W.parseLock(CONFIG, { Count = 2.8 })).toBe(2)
			expect(W.parseLock(CONFIG, { Count = CONFIG.Lock.MaxCount + 50 })).toBe(CONFIG.Lock.MaxCount)
			for _, bad in
				{ "x", 5, true, {}, { Count = -1 }, { Count = "1" }, { Count = 0 / 0 }, { Count = math.huge } }
			do
				expect(W.parseLock(CONFIG, bad)).toBeNil()
			end
		end)
	end)

	----------------------------------------------------------------------
	-- 변이 시험: 락온 규칙을 망가뜨린 사본을 이 점검 묶음이 잡아낸다.
	----------------------------------------------------------------------
	local function battery(module)
		local failures = {}
		local function check(name, ok)
			if not ok then
				table.insert(failures, name)
			end
		end
		local cfg = soundConfig()
		local ok, err = pcall(function()
			local function step(state, now, add)
				return module.step(cfg, state, input(now, add))
			end
			local s1, r1 = step(module.newState(), 10, { LockCount = 1, LockAt = 10 })
			check("켜짐", r1.Active.LockOn == true and r1.Play == "LockOn")
			local _, stale = step(module.newState(), 10 + cfg.Lock.ExpireSeconds + 0.01, { LockCount = 1, LockAt = 10 })
			check("만료", stale.Active.LockOn == nil)
			local _, edge = step(module.newState(), 10 + cfg.Lock.ExpireSeconds, { LockCount = 1, LockAt = 10 })
			check("만료 경계", edge.Active.LockOn == true)
			local _, zero = step(module.newState(), 10, { LockCount = 0, LockAt = 10 })
			check("수 0", zero.Active.LockOn == nil)
			local _, rotary = step(module.newState(), 10, { FlightModel = "Rotary", LockCount = 1, LockAt = 10 })
			check("헬기 해당", rotary.Active.LockOn == true)
			local s2, missile = step(s1, 10.5, { LockCount = 1, LockAt = 10.5, MissileCount = 1, MissileAt = 10.5 })
			check("미사일이 소리 가져감", missile.Owner == "MissileApproach" and missile.Stop == "LockOn")
			local _, back = step(s2, 11, { LockCount = 1, LockAt = 11 })
			check("연속음이 다시 이어짐", back.Play == "LockOn")
			local _, hold = step(s1, 11, { LockCount = 1, LockAt = 11 })
			check("이어지는 동안 반복 없음", hold.Play == nil)
			check("보고 수", module.lockReport(2).Count == 2 and module.lockReport(-1).Count == 0)
			check("보고 이상한 값", module.lockReport(0 / 0).Count == 0)
			check("보고 정수", module.lockReport(2.9).Count == 2)
			check("전송 처음 꺼짐", module.shouldSendLock(cfg, nil, module.lockReport(0), 0) == false)
			check("전송 처음 켜짐", module.shouldSendLock(cfg, nil, module.lockReport(1), 0) == true)
			local last = { Active = true, Count = 1, SentAt = 0 }
			check(
				"전송 간격 안",
				module.shouldSendLock(cfg, last, module.lockReport(1), cfg.Lock.ResendSeconds - 0.01) == false
			)
			check(
				"전송 간격 경계",
				module.shouldSendLock(cfg, last, module.lockReport(1), cfg.Lock.ResendSeconds) == true
			)
			check("전송 수 변화", module.shouldSendLock(cfg, last, module.lockReport(2), 0.1) == true)
			check("전송 해제", module.shouldSendLock(cfg, last, module.lockReport(0), 0.1) == true)
			check("해석 상한", module.parseLock(cfg, { Count = cfg.Lock.MaxCount + 5 }) == cfg.Lock.MaxCount)
			check("해석 음수", module.parseLock(cfg, { Count = -1 }) == nil)
			check("해석 정수", module.parseLock(cfg, { Count = 2.8 }) == 2)
			check("페이로드", module.lockPayload(module.lockReport(3), 5).Count == 3)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	t.describe("변이 시험(락온 경고 규칙)", function()
		t.test("원본은 모든 점검을 통과한다", function()
			expect(battery(W)).toEqual({})
		end)

		local SEND = "function AircraftWarning.shouldSendLock(cfg: any, last: LastSent?, report: Report, now: number): boolean\n"
			.. "\tlocal resend =\n"
			.. '\t\tnumberOf(tableOf(cfg, "Lock", "Config.AircraftWarning"), "ResendSeconds", "Config.AircraftWarning.Lock")\n'
			.. "\tif last == nil then\n"
			.. "\t\treturn report.Active\n"
			.. "\tend\n"

		for _, case in
			{
				{
					"락온 켜짐 조건이 수를 무시",
					"if isFinite(count) and isFinite(at) and (count :: number) >= 1 and now - (at :: number) <= expire then\n\t\t\t\tactive[kind] = true\n\t\t\tend\n\t\telseif kind == AircraftWarning.Kind.TerrainPullUp then",
					"if isFinite(count) and isFinite(at) and now - (at :: number) <= expire then\n\t\t\t\tactive[kind] = true\n\t\t\tend\n\t\telseif kind == AircraftWarning.Kind.TerrainPullUp then",
				},
				{
					"락온 만료 검사 삭제",
					"if isFinite(count) and isFinite(at) and (count :: number) >= 1 and now - (at :: number) <= expire then\n\t\t\t\tactive[kind] = true\n\t\t\tend\n\t\telseif kind == AircraftWarning.Kind.TerrainPullUp then",
					"if isFinite(count) and isFinite(at) and (count :: number) >= 1 then\n\t\t\t\tactive[kind] = true\n\t\t\tend\n\t\telseif kind == AircraftWarning.Kind.TerrainPullUp then",
				},
				{
					"락온을 모든 항공기에 적용하지 않음",
					"\t\tor kind == AircraftWarning.Kind.LockOn\n",
					"",
				},
				{
					"연속음도 한 번만 낸다(Looped 무시)",
					" and entries[owner].Looped ~= true then",
					" then",
				},
				{
					"보고가 이상한 수를 그대로",
					"local safe = if isFinite(count) and count > 0 then math.floor(count) else 0",
					"local safe = if isFinite(count) then math.floor(count) else 0",
				},
				{
					"보고가 정수로 내리지 않음",
					"local safe = if isFinite(count) and count > 0 then math.floor(count) else 0",
					"local safe = if isFinite(count) and count > 0 then count else 0",
				},
				{
					"해석이 상한 무시",
					"return math.min(math.floor(payload.Count), maxCount)",
					"return math.floor(payload.Count)",
				},
				{
					"해석이 음수 허용",
					'if type(payload) ~= "table" or not isFinite(payload.Count) or payload.Count < 0 then\n\t\treturn nil\n\tend\n\tlocal maxCount = numberOf(tableOf(cfg, "Lock"',
					'if type(payload) ~= "table" or not isFinite(payload.Count) then\n\t\treturn nil\n\tend\n\tlocal maxCount = numberOf(tableOf(cfg, "Lock"',
				},
				{
					"락온 전송: 켜짐/꺼짐 변화를 알리지 않음",
					SEND .. "\tif report.Active ~= last.Active then",
					SEND .. "\tif false then",
				},
				{
					"락온 전송: 수 변화를 알리지 않음",
					SEND
						.. "\tif report.Active ~= last.Active then\n\t\treturn true\n\tend\n\tif not report.Active then\n\t\treturn false\n\tend\n\tif report.Count ~= last.Count then",
					SEND
						.. "\tif report.Active ~= last.Active then\n\t\treturn true\n\tend\n\tif not report.Active then\n\t\treturn false\n\tend\n\tif false then",
				},
				{
					"락온 전송: 다시 알림 간격 무시",
					"return now - last.SentAt >= resend\nend\n\n-- 서버가 보내는 값. Count 0 = 해제.\nfunction AircraftWarning.lockPayload",
					"return false\nend\n\n-- 서버가 보내는 값. Count 0 = 해제.\nfunction AircraftWarning.lockPayload",
				},
			}
		do
			t.test("변이를 잡는다: " .. case[1], function()
				local module = Mutate.load(PATH, case[2], case[3])
				expect(#battery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
