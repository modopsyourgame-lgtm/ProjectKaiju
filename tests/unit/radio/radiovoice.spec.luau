--!nonstrict
-- 11단계 RadioVoice 스펙: 음성 자격 캐시(TTL·실패 재시도·조회 중은 Unknown)·청취자 고르기(본인 제외·자격 있는 사람만·오름차순·상한)·Wire 차이·이퀄라이저 값 검증·
-- 송신 시간 초과·객체 이름. 사양: "송신 키를 누르는 동안만 같은 주파수 전원에게 거리 무관하게 전달한다(무전 느낌의 이퀄라이저)" / "음성 자격이 없는 유저는 텍스트 무전만 쓴다".
-- 계약: docs/stages/stage-11.md §3.4, 결정 D-297·D-298.
return function(t)
	local expect = t.expect
	local RadioVoice = t.load("shared/Logic/RadioVoice")
	local Radio = t.load("shared/Config/Radio")

	-- 경계를 시험하기 쉬운 고정 설정(Config 를 조정해도 깨지지 않는다)
	local CFG = {
		Enabled = true,
		Equalizer = { LowGain = -30, MidGain = 3, HighGain = -30, MidRangeMin = 400, MidRangeMax = 3000 },
		MaxListeners = 3,
		MaxTransmitSeconds = 120,
		EligibilityCacheSeconds = 600,
		EligibilityRetrySeconds = 30,
	}

	local function withEqualizer(extra)
		local eq = table.clone(CFG.Equalizer)
		for key, value in extra do
			eq[key] = value
		end
		local cfg = table.clone(CFG)
		cfg.Equalizer = eq
		return cfg
	end

	t.describe("음성 자격 캐시", function()
		t.test("기록이 없으면 Unknown 이고 needsCheck 가 true", function()
			local cache = RadioVoice.newCache()
			expect(RadioVoice.status(cache, 1, 0, CFG)).toBe("Unknown")
			expect(RadioVoice.needsCheck(cache, 1, 0, CFG)).toBe(true)
			expect(RadioVoice.pendingCount(cache)).toBe(0)
		end)

		t.test(
			"조회 중(Pending)은 Unknown 이고 다시 조회하지 않는다 · 결과가 오면 Pending 이 풀린다",
			function()
				local cache = RadioVoice.newCache()
				RadioVoice.markPending(cache, 1)
				RadioVoice.markPending(cache, 2)
				expect(RadioVoice.pendingCount(cache)).toBe(2)
				expect(RadioVoice.status(cache, 1, 0, CFG)).toBe("Unknown")
				expect(RadioVoice.needsCheck(cache, 1, 1000, CFG)).toBe(false)
				RadioVoice.record(cache, 1, true, true, 5)
				expect(RadioVoice.pendingCount(cache)).toBe(1)
				expect(RadioVoice.status(cache, 1, 5, CFG)).toBe("Yes")
			end
		)

		t.test(
			"성공 결과: 가능 = Yes, 불가 = No, 캐시 시간 직전까지 믿고 정확히 그 시간부터 Unknown",
			function()
				local cache = RadioVoice.newCache()
				RadioVoice.record(cache, 1, true, true, 100)
				RadioVoice.record(cache, 2, true, false, 100)
				expect(RadioVoice.status(cache, 1, 100, CFG)).toBe("Yes")
				expect(RadioVoice.status(cache, 2, 100, CFG)).toBe("No")
				expect(RadioVoice.status(cache, 1, 100 + CFG.EligibilityCacheSeconds - 0.001, CFG)).toBe("Yes")
				expect(RadioVoice.status(cache, 2, 100 + CFG.EligibilityCacheSeconds - 0.001, CFG)).toBe("No")
				expect(RadioVoice.status(cache, 1, 100 + CFG.EligibilityCacheSeconds, CFG)).toBe("Unknown")
				expect(RadioVoice.status(cache, 2, 100 + CFG.EligibilityCacheSeconds, CFG)).toBe("Unknown")
			end
		)

		t.test("needsCheck: 성공 결과는 캐시 시간이 지나야 다시 조회(경계 포함)", function()
			local cache = RadioVoice.newCache()
			RadioVoice.record(cache, 1, true, true, 100)
			expect(RadioVoice.needsCheck(cache, 1, 100, CFG)).toBe(false)
			expect(RadioVoice.needsCheck(cache, 1, 100 + CFG.EligibilityCacheSeconds - 0.001, CFG)).toBe(false)
			expect(RadioVoice.needsCheck(cache, 1, 100 + CFG.EligibilityCacheSeconds, CFG)).toBe(true)
		end)

		t.test(
			"실패(예외): 재시도 간격 전에는 다시 묻지 않고, 그동안 Unknown(송신 거절)",
			function()
				local cache = RadioVoice.newCache()
				RadioVoice.markPending(cache, 1)
				RadioVoice.record(cache, 1, false, nil, 50)
				expect(RadioVoice.pendingCount(cache)).toBe(0)
				expect(RadioVoice.status(cache, 1, 50, CFG)).toBe("Unknown")
				expect(RadioVoice.needsCheck(cache, 1, 50, CFG)).toBe(false)
				expect(RadioVoice.needsCheck(cache, 1, 50 + CFG.EligibilityRetrySeconds - 0.001, CFG)).toBe(false)
				expect(RadioVoice.needsCheck(cache, 1, 50 + CFG.EligibilityRetrySeconds, CFG)).toBe(true)
			end
		)

		t.test(
			"실패해도 이전 성공 값은 만료 전까지 유지되고, 재조회 시점은 실패 시각 기준",
			function()
				local cache = RadioVoice.newCache()
				RadioVoice.record(cache, 1, true, true, 100)
				RadioVoice.record(cache, 1, false, nil, 400)
				expect(RadioVoice.status(cache, 1, 410, CFG)).toBe("Yes")
				expect(RadioVoice.needsCheck(cache, 1, 410, CFG)).toBe(false)
				expect(RadioVoice.needsCheck(cache, 1, 430, CFG)).toBe(true)
				expect(RadioVoice.status(cache, 1, 100 + CFG.EligibilityCacheSeconds, CFG)).toBe("Unknown") -- 만료되면 그 값은 못 믿는다
			end
		)

		t.test("성공하면 실패 기록이 지워진다(그 뒤로는 캐시 시간 기준)", function()
			local cache = RadioVoice.newCache()
			RadioVoice.record(cache, 1, false, nil, 10)
			RadioVoice.record(cache, 1, true, false, 20)
			expect(RadioVoice.status(cache, 1, 20, CFG)).toBe("No")
			expect(RadioVoice.needsCheck(cache, 1, 60, CFG)).toBe(false)
			expect(RadioVoice.needsCheck(cache, 1, 20 + CFG.EligibilityCacheSeconds, CFG)).toBe(true)
		end)

		t.describe("stale-while-revalidate (EligibilityStaleSeconds)", function()
			local STALE = table.clone(CFG)
			STALE.EligibilityStaleSeconds = 300

			t.test(
				"TTL 이 지나면 재조회가 필요하지만, 유예 안에서는 조회 중에도 마지막 값(Yes/No)을 그대로 쓴다",
				function()
					local cache = RadioVoice.newCache()
					RadioVoice.record(cache, 1, true, true, 100)
					RadioVoice.record(cache, 2, true, false, 100)
					local expiredAt = 100 + STALE.EligibilityCacheSeconds
					expect(RadioVoice.needsCheck(cache, 1, expiredAt, STALE)).toBe(true)
					expect(RadioVoice.status(cache, 1, expiredAt, STALE)).toBe("Yes")
					RadioVoice.markPending(cache, 1)
					RadioVoice.markPending(cache, 2)
					expect(RadioVoice.needsCheck(cache, 1, expiredAt, STALE)).toBe(false) -- 조회 중엔 다시 묻지 않음
					expect(RadioVoice.status(cache, 1, expiredAt, STALE)).toBe("Yes") -- 조회 중에도 끊기지 않는다
					expect(RadioVoice.status(cache, 2, expiredAt, STALE)).toBe("No")
					expect(RadioVoice.status(cache, 1, expiredAt + STALE.EligibilityStaleSeconds - 0.001, STALE)).toBe(
						"Yes"
					)
				end
			)

			t.test("유예까지 넘기면(조회가 계속 안 됨) 그때서야 Unknown", function()
				local cache = RadioVoice.newCache()
				RadioVoice.record(cache, 1, true, true, 100)
				local limit = 100 + STALE.EligibilityCacheSeconds + STALE.EligibilityStaleSeconds
				expect(RadioVoice.status(cache, 1, limit - 0.001, STALE)).toBe("Yes")
				expect(RadioVoice.status(cache, 1, limit, STALE)).toBe("Unknown")
			end)

			t.test(
				"만료 뒤 조회가 실패해도 유예 안이면 마지막 값 유지, 재시도 간격은 그대로",
				function()
					local cache = RadioVoice.newCache()
					RadioVoice.record(cache, 1, true, true, 100)
					local expiredAt = 100 + STALE.EligibilityCacheSeconds
					RadioVoice.markPending(cache, 1)
					RadioVoice.record(cache, 1, false, nil, expiredAt + 1)
					expect(RadioVoice.status(cache, 1, expiredAt + 2, STALE)).toBe("Yes")
					expect(
						RadioVoice.needsCheck(cache, 1, expiredAt + 1 + STALE.EligibilityRetrySeconds - 0.001, STALE)
					).toBe(false)
					expect(RadioVoice.needsCheck(cache, 1, expiredAt + 1 + STALE.EligibilityRetrySeconds, STALE)).toBe(
						true
					)
				end
			)

			t.test("새 결과가 오면 값이 교체된다(Yes → No)", function()
				local cache = RadioVoice.newCache()
				RadioVoice.record(cache, 1, true, true, 100)
				local expiredAt = 100 + STALE.EligibilityCacheSeconds
				RadioVoice.markPending(cache, 1)
				RadioVoice.record(cache, 1, true, false, expiredAt + 5)
				expect(RadioVoice.status(cache, 1, expiredAt + 5, STALE)).toBe("No")
				expect(RadioVoice.needsCheck(cache, 1, expiredAt + 6, STALE)).toBe(false)
			end)

			t.test("값을 한 번도 못 받았으면 유예가 있어도 Unknown", function()
				local cache = RadioVoice.newCache()
				RadioVoice.markPending(cache, 1)
				expect(RadioVoice.status(cache, 1, 0, STALE)).toBe("Unknown")
				RadioVoice.record(cache, 1, false, nil, 0)
				expect(RadioVoice.status(cache, 1, 1, STALE)).toBe("Unknown")
			end)

			t.test("EligibilityStaleSeconds 가 없으면 만료 즉시 Unknown(기존 동작)", function()
				local cache = RadioVoice.newCache()
				RadioVoice.record(cache, 1, true, true, 100)
				expect(RadioVoice.status(cache, 1, 100 + CFG.EligibilityCacheSeconds, CFG)).toBe("Unknown")
			end)
		end)

		t.test("forget: 이탈하면 기록이 사라진다(다시 들어오면 처음부터)", function()
			local cache = RadioVoice.newCache()
			RadioVoice.markPending(cache, 1)
			RadioVoice.record(cache, 2, true, true, 0)
			RadioVoice.forget(cache, 1)
			RadioVoice.forget(cache, 2)
			RadioVoice.forget(cache, 99) -- 없어도 안전
			expect(RadioVoice.pendingCount(cache)).toBe(0)
			expect(RadioVoice.status(cache, 2, 0, CFG)).toBe("Unknown")
			expect(RadioVoice.needsCheck(cache, 2, 0, CFG)).toBe(true)
		end)

		t.test("사용자마다 독립", function()
			local cache = RadioVoice.newCache()
			RadioVoice.record(cache, 1, true, true, 0)
			expect(RadioVoice.status(cache, 2, 0, CFG)).toBe("Unknown")
			expect(RadioVoice.needsCheck(cache, 2, 0, CFG)).toBe(true)
		end)
	end)

	t.describe("plan (청취자 고르기)", function()
		local function plan(members, hearable, extra)
			local set = {}
			for _, id in hearable do
				set[id] = true
			end
			local input = { TalkerId = 5, MemberIds = members, Hearable = set, MaxListeners = 10 }
			for key, value in extra or {} do
				input[key] = value
			end
			return RadioVoice.plan(input)
		end

		t.test("본인 제외·음성 자격이 있는 사람만·UserId 오름차순", function()
			local result = plan({ 9, 5, 2, 7, 4 }, { 2, 5, 7, 9 })
			expect(result.Listeners).toEqual({ 2, 7, 9 })
			expect(result.Dropped).toBe(0)
		end)

		t.test("중복 멤버는 한 번만 센다", function()
			expect(plan({ 3, 3, 4, 3 }, { 3, 4 }).Listeners).toEqual({ 3, 4 })
		end)

		t.test(
			"상한(MaxListeners)을 넘으면 UserId 가 큰 쪽부터 잘라 Dropped 로 센다 · 상한과 같으면 Dropped 0",
			function()
				local result = plan({ 1, 2, 3, 4, 5, 6 }, { 1, 2, 3, 4, 6 }, { MaxListeners = 3 })
				expect(result.Listeners).toEqual({ 1, 2, 3 })
				expect(result.Dropped).toBe(2)
				local exact = plan({ 1, 2, 3 }, { 1, 2, 3 }, { MaxListeners = 3 })
				expect(exact.Listeners).toEqual({ 1, 2, 3 })
				expect(exact.Dropped).toBe(0)
				local zero = plan({ 1, 2 }, { 1, 2 }, { MaxListeners = 0 })
				expect(zero.Listeners).toEqual({})
				expect(zero.Dropped).toBe(2)
			end
		)

		t.test("자격 없는 사람은 상한 계산에도 Dropped 에도 들지 않는다", function()
			local result = plan({ 1, 2, 3, 4 }, { 1 }, { MaxListeners = 1 })
			expect(result.Listeners).toEqual({ 1 })
			expect(result.Dropped).toBe(0)
		end)

		t.test("멤버가 없거나 본인뿐이면 빈 목록", function()
			expect(plan({}, {}).Listeners).toEqual({})
			expect(plan({ 5 }, { 5 }).Listeners).toEqual({})
		end)

		t.test("입력을 바꾸지 않는다", function()
			local members = { 9, 2 }
			local hearable = { [9] = true, [2] = true }
			RadioVoice.plan({ TalkerId = 5, MemberIds = members, Hearable = hearable, MaxListeners = 1 })
			expect(members).toEqual({ 9, 2 })
			expect(hearable).toEqual({ [9] = true, [2] = true })
		end)
	end)

	t.describe("diff (Wire 차이)", function()
		t.test("지금 있는 청취자와 원하는 목록의 차이(각 오름차순)", function()
			local result = RadioVoice.diff({ [1] = true, [5] = true, [3] = true }, { 5, 2, 4, 3 })
			expect(result.Add).toEqual({ 2, 4 })
			expect(result.Remove).toEqual({ 1 })
		end)

		t.test(
			"같으면 둘 다 비고, 현재가 비면 전부 추가, 원하는 목록이 비면 전부 제거",
			function()
				local same = RadioVoice.diff({ [1] = true }, { 1 })
				expect(same.Add).toEqual({})
				expect(same.Remove).toEqual({})
				expect(RadioVoice.diff({}, { 3, 1 }).Add).toEqual({ 1, 3 })
				expect(RadioVoice.diff({ [3] = true, [1] = true }, {}).Remove).toEqual({ 1, 3 })
			end
		)

		t.test(
			"현재 표에서 false 인 항목은 Wire 가 없는 것으로 보고, 원하는 목록의 중복은 한 번만",
			function()
				local result = RadioVoice.diff({ [1] = false, [2] = true }, { 1, 1, 2 })
				expect(result.Add).toEqual({ 1 })
				expect(result.Remove).toEqual({})
			end
		)
	end)

	t.describe("equalizer", function()
		t.test("설정 값을 그대로 담은 새 표", function()
			local values = RadioVoice.equalizer(CFG)
			expect(values).toEqual(CFG.Equalizer)
			expect(values).never.toBe(CFG.Equalizer)
			expect(RadioVoice.equalizer(Radio.Voice).LowGain).toBe(Radio.Voice.Equalizer.LowGain) -- 실제 설정도 통과
		end)

		t.test("게인 범위 -80~10 dB: 끝 값은 통과, 한 칸 밖은 오류", function()
			for _, key in { "LowGain", "MidGain", "HighGain" } do
				RadioVoice.equalizer(withEqualizer({ [key] = -80 }))
				RadioVoice.equalizer(withEqualizer({ [key] = 10 }))
				for _, bad in { -80.01, 10.01, 0 / 0, math.huge } do
					expect(function()
						RadioVoice.equalizer(withEqualizer({ [key] = bad }))
					end).toThrow(key)
				end
			end
		end)

		t.test("MidRange 200~20000 Hz: 끝 값은 통과, 밖은 오류 · Min >= Max 도 오류", function()
			RadioVoice.equalizer(withEqualizer({ MidRangeMin = 200, MidRangeMax = 20000 }))
			for _, key in { "MidRangeMin", "MidRangeMax" } do
				for _, bad in { 199, 20001, 0 / 0 } do
					expect(function()
						RadioVoice.equalizer(withEqualizer({ [key] = bad }))
					end).toThrow(key)
				end
			end
			expect(function()
				RadioVoice.equalizer(withEqualizer({ MidRangeMin = 3000, MidRangeMax = 3000 }))
			end).toThrow("MidRangeMin")
			expect(function()
				RadioVoice.equalizer(withEqualizer({ MidRangeMin = 5000, MidRangeMax = 3000 }))
			end).toThrow("MidRangeMin")
		end)

		t.test("값이 빠졌으면 오류", function()
			expect(function()
				RadioVoice.equalizer(withEqualizer({ MidGain = "nil-marker" }))
			end).toThrow("MidGain")
		end)
	end)

	t.describe("isExpired", function()
		t.test("MaxTransmitSeconds 가 정확히 지나면 만료(직전은 아니다)", function()
			expect(RadioVoice.isExpired(10, 10, CFG)).toBe(false)
			expect(RadioVoice.isExpired(10, 10 + CFG.MaxTransmitSeconds - 0.001, CFG)).toBe(false)
			expect(RadioVoice.isExpired(10, 10 + CFG.MaxTransmitSeconds, CFG)).toBe(true)
			expect(RadioVoice.isExpired(10, 10 + CFG.MaxTransmitSeconds + 50, CFG)).toBe(true)
		end)
	end)

	t.describe("객체 이름", function()
		t.test("RadioAudio 폴더 안 객체 이름 규칙", function()
			expect(RadioVoice.outputName(12)).toBe("RadioOut_12")
			expect(RadioVoice.equalizerName(12)).toBe("RadioEq_12")
			expect(RadioVoice.inputWireName(12)).toBe("RadioIn_12")
			expect(RadioVoice.legWireName(12, 34)).toBe("RadioLeg_12_34")
			expect(RadioVoice.legWireName(34, 12)).never.toBe(RadioVoice.legWireName(12, 34))
		end)
	end)
end
