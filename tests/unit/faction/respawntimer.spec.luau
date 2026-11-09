--!nonstrict
-- RespawnTimer 스펙(순수 로직: 부활/전환 대기 타이머 계산). 시각은 전부 숫자로 주입한다(가짜 시계).
--   사양: "사망 페널티 없음. 괴수와 인간 모두 부활 쿨타임 15초."
--         "바꾸면 파밍 아이템은 사라지고 새 진영으로 리스폰한다(전환 대기 시간은 Config, 임시 15초)."
-- 숫자(100, 15 등)는 이 스펙의 입력값(fixture)이다. 실제 쿨타임은 Config.Faction.RespawnCooldown / SwitchDelay 에 있다.
return function(t)
	local RespawnTimer = t.load("shared/Logic/RespawnTimer")

	-- 반복문 안에서 어떤 입력이 틀렸는지 알 수 있게 라벨을 붙여 비교한다
	local function expectNumber(actual, expected, label)
		if actual ~= expected then
			error(string.format("%s: 기대 %s, 실제 %s", label, tostring(expected), tostring(actual)), 0)
		end
	end

	t.describe("RespawnTimer.deadline", function()
		t.test("사망 시각 + 쿨타임 = 준비 시각(15초)", function()
			t.expect(RespawnTimer.deadline(100, 15)).toBe(115)
			t.expect(RespawnTimer.deadline(0, 15)).toBe(15)
		end)

		t.test(
			"대기 시간이 다르면 준비 시각이 그만큼 다르다(부활 쿨타임과 전환 대기는 따로 넣는다)",
			function()
				local diedAt = 200
				t.expect(RespawnTimer.deadline(diedAt, 15)).toBe(215)
				t.expect(RespawnTimer.deadline(diedAt, 20)).toBe(220)
				t.expect(RespawnTimer.deadline(diedAt, 7.5)).toBe(207.5)
			end
		)

		t.test("대기 시간이 0 이면 그 시각에 바로 준비된다", function()
			local deadline = RespawnTimer.deadline(100, 0)
			t.expect(deadline).toBe(100)
			t.expect(RespawnTimer.isReady(deadline, 100)).toBe(true)
		end)

		t.test("대기 시간이 음수면 0 으로 본다(준비 시각이 과거로 가지 않는다)", function()
			t.expect(RespawnTimer.deadline(100, -5)).toBe(100)
			t.expect(RespawnTimer.deadline(100, -0.001)).toBe(100)
			t.expect(RespawnTimer.deadline(100, -math.huge)).toBe(100)
		end)
	end)

	t.describe("RespawnTimer.isReady", function()
		t.test("경계 시각에 준비됨(now == deadline)", function()
			t.expect(RespawnTimer.isReady(115, 115)).toBe(true)
		end)

		t.test("경계 직전에는 준비되지 않았고 직후에는 준비됐다", function()
			t.expect(RespawnTimer.isReady(115, 114.999)).toBe(false)
			t.expect(RespawnTimer.isReady(115, 115.001)).toBe(true)
		end)

		t.test("사망 직후(대기 시간 전체가 남음)에는 준비되지 않았다", function()
			local deadline = RespawnTimer.deadline(100, 15)
			t.expect(RespawnTimer.isReady(deadline, 100)).toBe(false)
			t.expect(RespawnTimer.isReady(deadline, 114)).toBe(false)
			t.expect(RespawnTimer.isReady(deadline, 115)).toBe(true)
			t.expect(RespawnTimer.isReady(deadline, 1000)).toBe(true)
		end)
	end)

	t.describe("RespawnTimer.remaining", function()
		t.test("남은 시간은 준비 시각까지의 소수 초다", function()
			t.expect(RespawnTimer.remaining(115, 100)).toBe(15)
			t.expect(RespawnTimer.remaining(115, 114.5)).toBe(0.5)
			t.expect(RespawnTimer.remaining(115, 115)).toBe(0)
		end)

		t.test("남은 시간은 0 미만이 되지 않는다", function()
			t.expect(RespawnTimer.remaining(115, 115.001)).toBe(0)
			t.expect(RespawnTimer.remaining(115, 200)).toBe(0)
			t.expect(RespawnTimer.remaining(115, 1e9)).toBe(0)
		end)

		t.test("remaining 은 isReady 와 일관된다: 준비됐으면 0, 아니면 0 보다 크다", function()
			local deadline = RespawnTimer.deadline(100, 15)
			for step = 0, 1700 do
				local now = 100 + step * 0.01
				local ready = RespawnTimer.isReady(deadline, now)
				local left = RespawnTimer.remaining(deadline, now)
				if ready and left ~= 0 then
					error(
						string.format("now=%s: 준비됐는데 남은 시간이 %s", tostring(now), tostring(left)),
						0
					)
				end
				if not ready and left <= 0 then
					error(
						string.format("now=%s: 준비 전인데 남은 시간이 %s", tostring(now), tostring(left)),
						0
					)
				end
			end
		end)
	end)

	t.describe("RespawnTimer.secondsLeft", function()
		t.test("secondsLeft 는 올림(14.0000001 → 14)", function()
			-- 14.0000001 초 남음: 부동소수 오차 수준의 잔여라서 15 로 튀지 않고 14 로 보인다
			t.expect(RespawnTimer.secondsLeft(14.0000001, 0)).toBe(14)
			t.expect(RespawnTimer.secondsLeft(15.0000001, 0)).toBe(15)
		end)

		t.test("남은 0.2 초는 1 로, 정확히 0 은 0 으로 보인다", function()
			t.expect(RespawnTimer.secondsLeft(0.2, 0)).toBe(1)
			t.expect(RespawnTimer.secondsLeft(0, 0)).toBe(0)
		end)

		t.test("소수 잔여는 올림한다(허용오차보다 큰 잔여는 한 칸 위로)", function()
			expectNumber(RespawnTimer.secondsLeft(15, 0), 15, "남은 15")
			expectNumber(RespawnTimer.secondsLeft(14.9, 0), 15, "남은 14.9")
			expectNumber(RespawnTimer.secondsLeft(14.5, 0), 15, "남은 14.5")
			expectNumber(RespawnTimer.secondsLeft(14.00001, 0), 15, "남은 14.00001")
			expectNumber(RespawnTimer.secondsLeft(1, 0), 1, "남은 1")
			expectNumber(RespawnTimer.secondsLeft(0.9999999, 0), 1, "남은 0.9999999")
			expectNumber(RespawnTimer.secondsLeft(0.5, 0), 1, "남은 0.5")
			expectNumber(RespawnTimer.secondsLeft(0.000005, 0), 1, "남은 0.000005")
		end)

		t.test("허용오차(1e-6)보다 작은 잔여는 0 이다", function()
			expectNumber(RespawnTimer.secondsLeft(0.0000002, 0), 0, "남은 2e-7")
			expectNumber(RespawnTimer.secondsLeft(0.00000001, 0), 0, "남은 1e-8")
		end)

		t.test("준비 시각이 지난 뒤에는 0 이다(음수·-0 이 아니다)", function()
			local deadline = RespawnTimer.deadline(100, 15)
			for _, now in { 115, 115.0001, 116, 500 } do
				local seconds = RespawnTimer.secondsLeft(deadline, now)
				expectNumber(seconds, 0, "now=" .. tostring(now))
				-- 1 / -0 = -inf 이므로 부호 있는 0 이 섞이지 않았음을 확인한다
				expectNumber(1 / seconds, math.huge, "now=" .. tostring(now) .. " 의 0 의 부호")
			end
		end)

		t.test(
			"사망 직후 15, 이후 매초 하나씩 줄어 준비 시각에 0 이 된다(정수 시각)",
			function()
				local deadline = RespawnTimer.deadline(100, 15)
				for elapsed = 0, 15 do
					expectNumber(
						RespawnTimer.secondsLeft(deadline, 100 + elapsed),
						15 - elapsed,
						"경과 " .. elapsed .. "초"
					)
				end
			end
		)

		t.test("정수 초 사이에서는 올림한 값이 유지된다(0.5 초 단위)", function()
			local deadline = RespawnTimer.deadline(100, 15)
			expectNumber(RespawnTimer.secondsLeft(deadline, 100.5), 15, "경과 0.5초")
			expectNumber(RespawnTimer.secondsLeft(deadline, 101.5), 14, "경과 1.5초")
			expectNumber(RespawnTimer.secondsLeft(deadline, 114.5), 1, "경과 14.5초")
			expectNumber(RespawnTimer.secondsLeft(deadline, 114.999), 1, "경과 14.999초")
		end)

		t.test("서버 시각 크기(1.7e9 대)에서도 정수 초 경계에서 한 칸 튀지 않는다", function()
			local diedAt = 1700000000.123456
			local deadline = RespawnTimer.deadline(diedAt, 15)
			for elapsed = 0, 15 do
				local seconds = RespawnTimer.secondsLeft(deadline, diedAt + elapsed)
				expectNumber(seconds, 15 - elapsed, "경과 " .. elapsed .. "초")
			end
			t.expect(RespawnTimer.isReady(deadline, diedAt + 15)).toBe(true)
			t.expect(RespawnTimer.isReady(deadline, diedAt + 14.999)).toBe(false)
		end)

		t.test(
			"시간이 흐를수록 표시 초는 줄기만 한다(15 에서 시작해 0 으로 끝난다)",
			function()
				local deadline = RespawnTimer.deadline(100, 15)
				local previous = RespawnTimer.secondsLeft(deadline, 100)
				expectNumber(previous, 15, "시작")
				for step = 1, 1700 do
					local now = 100 + step * 0.01
					local seconds = RespawnTimer.secondsLeft(deadline, now)
					if seconds > previous then
						error(
							string.format(
								"now=%s: 표시 초가 늘었다(%d → %d)",
								tostring(now),
								previous,
								seconds
							),
							0
						)
					end
					previous = seconds
				end
				expectNumber(previous, 0, "끝")
			end
		)

		t.test(
			"준비 시각 직전에는 1 초가 보이고 준비 전이며, 준비 시각에는 0 초이고 준비됐다",
			function()
				local deadline = RespawnTimer.deadline(100, 15)
				-- 준비 시각보다 허용오차보다 훨씬 이전(0.01 초 전)에는 아직 1 초가 보이고 준비 전이다
				expectNumber(RespawnTimer.secondsLeft(deadline, 114.99), 1, "0.01초 전")
				t.expect(RespawnTimer.isReady(deadline, 114.99)).toBe(false)
				-- 준비 시각 이후에는 0 초이고 준비됐다
				expectNumber(RespawnTimer.secondsLeft(deadline, 115), 0, "준비 시각")
				t.expect(RespawnTimer.isReady(deadline, 115)).toBe(true)
			end
		)
	end)
end
