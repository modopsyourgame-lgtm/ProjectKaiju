--!nonstrict
-- 11단계 RadioFrequency 스펙: 번호 유효성(범위·격자·정수)·군 공용 번호·+/- 이동(처음 = 시작 번호·Wrap·군 번호 건너뜀)·입력 파싱(숫자만·자리수·공백).
-- 사양: "민간인은 … 주파수 번호를 맞춰야 대화할 수 있다". 계약: docs/stages/stage-11.md §3.1, 결정 D-293.
return function(t)
	local expect = t.expect
	local RadioFrequency = t.load("shared/Logic/RadioFrequency")
	local Config = t.load("shared/Config/Radio")
	local F = Config.Frequency

	-- 설정을 조정해 경계를 시험한다(고정값이라 Config 를 조정해도 깨지지 않는다)
	local function cfg(extra)
		local c = { Min = 100, Max = 999, Step = 1, Military = 150, CivilianStart = 300, Wrap = true, MaxDigits = 3 }
		for key, value in extra or {} do
			c[key] = value
		end
		return c
	end

	t.describe("isValid", function()
		t.test("범위 끝(Min·Max)은 유효하고 한 칸 밖은 무효", function()
			expect(RadioFrequency.isValid(F, F.Min)).toBe(true)
			expect(RadioFrequency.isValid(F, F.Max)).toBe(true)
			expect(RadioFrequency.isValid(F, F.Min - 1)).toBe(false)
			expect(RadioFrequency.isValid(F, F.Max + 1)).toBe(false)
			expect(RadioFrequency.isValid(F, F.Military)).toBe(true) -- 군 번호도 '유효한 번호'(맞출 수 없다는 규칙은 RadioRules)
		end)

		t.test("정수가 아니거나 숫자가 아니거나 비유한이면 무효(오류 없이)", function()
			for _, value in { 300.5, 0 / 0, math.huge, -math.huge, "300", true, {}, 1e300 } do
				expect(RadioFrequency.isValid(F, value)).toBe(false)
			end
			expect(RadioFrequency.isValid(F, nil)).toBe(false)
		end)

		t.test("격자: (번호 - Min) 이 Step 의 배수일 때만 유효", function()
			local c = cfg({ Step = 5, Military = 150, CivilianStart = 300 })
			for _, value in { 100, 105, 150, 995 } do
				expect(RadioFrequency.isValid(c, value)).toBe(true)
			end
			for _, value in { 101, 103, 104, 106, 999 } do
				expect(RadioFrequency.isValid(c, value)).toBe(false)
			end
		end)
	end)

	t.describe("isReserved", function()
		t.test("군 공용 번호만 예약", function()
			expect(RadioFrequency.isReserved(F, F.Military)).toBe(true)
			expect(RadioFrequency.isReserved(F, F.Military + 1)).toBe(false)
			expect(RadioFrequency.isReserved(F, F.Military - 1)).toBe(false)
		end)
	end)

	t.describe("step", function()
		t.test(
			"처음(current 가 nil)에는 delta 를 적용하지 않고 시작 번호를 준다(+ 도 - 도)",
			function()
				expect(RadioFrequency.step(F, nil, 1)).toBe(F.CivilianStart)
				expect(RadioFrequency.step(F, nil, -1)).toBe(F.CivilianStart)
				expect(RadioFrequency.step(F, nil, 7)).toBe(F.CivilianStart)
			end
		)

		t.test("current 가 유효하지 않으면 시작 번호부터 다시", function()
			for _, current in { F.Min - 1, F.Max + 1, 300.5, 0 / 0 } do
				expect(RadioFrequency.step(F, current, 1)).toBe(F.CivilianStart)
			end
		end)

		t.test("한 칸 위·아래, 여러 칸(크기 = 칸 수), 격자 Step 유지", function()
			expect(RadioFrequency.step(F, 300, 1)).toBe(301)
			expect(RadioFrequency.step(F, 300, -1)).toBe(299)
			expect(RadioFrequency.step(F, 300, 10)).toBe(310)
			expect(RadioFrequency.step(F, 300, -25)).toBe(275)
			local c = cfg({ Step = 5, Military = 150 })
			expect(RadioFrequency.step(c, 300, 1)).toBe(305)
			expect(RadioFrequency.step(c, 300, -2)).toBe(290)
		end)

		t.test("Wrap = true: Max 다음은 Min, Min 이전은 Max(격자 유지)", function()
			expect(RadioFrequency.step(F, F.Max, 1)).toBe(F.Min)
			expect(RadioFrequency.step(F, F.Min, -1)).toBe(F.Max)
			expect(RadioFrequency.step(F, F.Max, 2)).toBe(F.Min + 1)
			expect(RadioFrequency.step(F, F.Min, -3)).toBe(F.Max - 2)
			local c = cfg({ Min = 100, Max = 995, Step = 5, Military = 150 })
			expect(RadioFrequency.step(c, 995, 1)).toBe(100)
			expect(RadioFrequency.step(c, 100, -1)).toBe(995)
		end)

		t.test("Wrap = false: 끝에서 멈춘다", function()
			local c = cfg({ Wrap = false })
			expect(RadioFrequency.step(c, 999, 1)).toBe(999)
			expect(RadioFrequency.step(c, 100, -1)).toBe(100)
			expect(RadioFrequency.step(c, 998, 5)).toBe(999)
			expect(RadioFrequency.step(c, 102, -5)).toBe(100)
		end)

		t.test("군 공용 번호는 같은 방향으로 한 칸 더 가서 건너뛴다", function()
			expect(RadioFrequency.step(F, F.Military - 1, 1)).toBe(F.Military + 1)
			expect(RadioFrequency.step(F, F.Military + 1, -1)).toBe(F.Military - 1)
			expect(RadioFrequency.step(F, F.Military, 1)).toBe(F.Military + 1) -- 군 번호에서 출발해도 된다
			expect(RadioFrequency.step(F, F.Military - 5, 5)).toBe(F.Military + 1)
		end)

		t.test(
			"군 번호가 범위 끝이어도 건너뛴다(Wrap 이면 반대쪽 끝, 아니면 current 그대로)",
			function()
				local atMin = cfg({ Military = 100 })
				expect(RadioFrequency.step(atMin, 999, 1)).toBe(101) -- Max + 1 → Min(군) → 한 칸 더
				expect(RadioFrequency.step(atMin, 101, -1)).toBe(999)
				local noWrap = cfg({ Military = 999, Wrap = false })
				expect(RadioFrequency.step(noWrap, 998, 1)).toBe(998) -- 더 갈 곳이 없다
			end
		)

		t.test("범위에 군 번호밖에 없으면 current 그대로", function()
			local only = cfg({ Min = 150, Max = 150, Military = 150, CivilianStart = 150 })
			expect(RadioFrequency.step(only, 150, 1)).toBe(150)
		end)

		t.test("결과는 언제나 유효하고 군 번호가 아니다(작은 범위 전수 확인)", function()
			for _, wrap in { true, false } do
				local c = cfg({ Min = 10, Max = 18, Step = 2, Military = 14, CivilianStart = 12, Wrap = wrap })
				for current = 10, 18, 2 do
					for _, delta in { -3, -2, -1, 1, 2, 3 } do
						local result = RadioFrequency.step(c, current, delta)
						expect(RadioFrequency.isValid(c, result)).toBe(true)
						if current ~= 14 or result ~= 14 then
							expect(result ~= c.Military).toBe(true)
						end
					end
				end
			end
		end)

		t.test("delta 가 0 이거나 정수가 아니거나 비유한이면 오류", function()
			for _, delta in { 0, 0.5, 0 / 0, math.huge } do
				expect(function()
					RadioFrequency.step(F, 300, delta)
				end).toThrow("delta")
			end
		end)
	end)

	t.describe("parse", function()
		t.test("숫자만 1~MaxDigits 글자, 앞뒤 공백은 무시", function()
			expect(RadioFrequency.parse(F, "300")).toBe(300)
			expect(RadioFrequency.parse(F, "  300  ")).toBe(300)
			expect(RadioFrequency.parse(F, "\t999\n")).toBe(999)
			expect(RadioFrequency.parse(F, "100")).toBe(100)
		end)

		t.test("군 공용 번호도 파싱된다(거절은 서버 몫)", function()
			expect(RadioFrequency.parse(F, tostring(F.Military))).toBe(F.Military)
		end)

		t.test("범위 밖·자리수 초과·0 으로 시작하는 짧은 값은 nil", function()
			for _, text in { "99", "1000", "0300", "030", "0", "00" } do
				expect(RadioFrequency.parse(F, text)).toBeNil()
			end
		end)

		t.test("부호·소수점·공백 섞임·빈 글자·숫자 아닌 글자 거부", function()
			for _, text in
				{ "+300", "-300", "3.0", "300.5", "3 00", "", "   ", "abc", "30a", "１２３", "1e3", "0x12" }
			do
				expect(RadioFrequency.parse(F, text)).toBeNil()
			end
		end)

		t.test("문자열이 아니면 nil(오류 없이)", function()
			for _, value in { 300, true, {}, 0 / 0 } do
				expect(RadioFrequency.parse(F, value)).toBeNil()
			end
			expect(RadioFrequency.parse(F, nil)).toBeNil()
		end)

		t.test("격자가 아니면 nil", function()
			local c = cfg({ Step = 5, Military = 150 })
			expect(RadioFrequency.parse(c, "105")).toBe(105)
			expect(RadioFrequency.parse(c, "104")).toBeNil()
		end)

		t.test("MaxDigits 를 넘는 글자 수는 숫자가 범위 안이어도 거부", function()
			local c = cfg({ MaxDigits = 2, Min = 10, Max = 99, Military = 15, CivilianStart = 30 })
			expect(RadioFrequency.parse(c, "30")).toBe(30)
			expect(RadioFrequency.parse(c, "030")).toBeNil()
		end)
	end)
end
