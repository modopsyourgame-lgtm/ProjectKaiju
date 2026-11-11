--!nonstrict
-- 13-가 Logic/PerfReport 순수 규칙 스펙. 계약: docs/stages/stage-12-13.md §3.5·§6.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고" / 계약 문장:
--   "flatten: 중첩 표의 숫자 잎을 A.B.C 키로(NaN·무한대·불리언·문자열·함수는 버린다, 깊이 초과는 버린다)" · "rates: gaugeKeys 는 지금 값, prev 에 없으면 0, seconds <= 0 이면 빈 표" ·
--   "summarize: 빈 배열이면 전부 0, P95 = 정렬 후 ceil(0.95 × n) 번째, Slow = 임계를 넘는 개수" · "rank: 비율 내림차순(같으면 키 사전순), 예산 없는 키는 맨 뒤" ·
--   "top: Level ~= Ok 우선, 모자라면 비율 큰 순, limit <= 0 이면 빈 배열" · "warnings: Warn·Over 만, 순위 순서, 라벨 없으면 키" · "formatLine: 정수는 %d, 아니면 %.2f, 공백은 _, 줄바꿈 없음".
local PerfReport = require("../../../src/shared/Logic/PerfReport")

return function(t)
	local expect = t.expect
	local Strings = t.load("shared/Config/Strings").Perf
	local PERF = t.load("shared/Config/Perf")
	local LEVELS = { Warn = 0.7, Over = 1.0 }

	t.describe("flatten", function()
		t.test("중첩 표의 숫자 잎을 점으로 이은 키로 펼친다(prefix 가 앞에 붙는다)", function()
			local flat = PerfReport.flatten({ A = 1, B = { C = 2, D = { E = 3 } } }, "Svc.")
			expect(flat).toEqual({ ["Svc.A"] = 1, ["Svc.B.C"] = 2, ["Svc.B.D.E"] = 3 })
			expect(PerfReport.flatten({ A = { B = 1 } })).toEqual({ ["A.B"] = 1 })
		end)

		t.test("NaN·무한대·불리언·문자열·함수는 버린다", function()
			local flat = PerfReport.flatten({
				Ok = 1,
				Nan = 0 / 0,
				Inf = math.huge,
				NegInf = -math.huge,
				Flag = true,
				Text = "7",
				Fn = function() end,
			})
			expect(flat).toEqual({ Ok = 1 })
		end)

		t.test(
			"깊이 maxDepth 를 넘는 잎은 버린다(경계: 키 경로 길이 == maxDepth 는 남긴다)",
			function()
				local tree = { A = { B = { C = 1 }, X = 5 }, Y = 9 }
				expect(PerfReport.flatten(tree, nil, 2)).toEqual({ ["A.X"] = 5, Y = 9 })
				expect(PerfReport.flatten(tree, nil, 3)).toEqual({ ["A.B.C"] = 1, ["A.X"] = 5, Y = 9 })
				expect(PerfReport.flatten(tree, nil, 1)).toEqual({ Y = 9 })
			end
		)

		t.test("표가 아니거나 비어 있으면 빈 표, 정수 키도 글자가 된다", function()
			expect(PerfReport.flatten(nil)).toEqual({})
			expect(PerfReport.flatten(5)).toEqual({})
			expect(PerfReport.flatten({})).toEqual({})
			expect(PerfReport.flatten({ 10, 20 })).toEqual({ ["1"] = 10, ["2"] = 20 })
		end)
	end)

	t.describe("rates", function()
		t.test("증가량 ÷ 초: 이전 값이 없는 키는 0 에서 시작한다", function()
			local rates = PerfReport.rates({ A = 10 }, { A = 40, B = 6 }, 3, {})
			expect(rates).toEqual({ A = 10, B = 2 })
		end)

		t.test("gaugeKeys(마지막 경로 요소 기준)는 지금 값 그대로다", function()
			local rates = PerfReport.rates(
				{ ["Svc.Live"] = 99 },
				{ ["Svc.Live"] = 5, ["Svc.Fired"] = 10 },
				5,
				{ "Live" }
			)
			expect(rates["Svc.Live"]).toBe(5)
			expect(rates["Svc.Fired"]).toBe(2)
			-- 이름 일부만 같다고 게이지가 되지는 않는다
			expect(PerfReport.rates({}, { ["Svc.LiveCount"] = 10 }, 2, { "Live" })["Svc.LiveCount"]).toBe(5)
		end)

		t.test("seconds <= 0(또는 NaN·무한)이면 빈 표", function()
			expect(PerfReport.rates({}, { A = 1 }, 0, {})).toEqual({})
			expect(PerfReport.rates({}, { A = 1 }, -1, {})).toEqual({})
			expect(PerfReport.rates({}, { A = 1 }, 0 / 0, {})).toEqual({})
		end)

		t.test("카운터가 되돌아가면 음수가 아니라 0", function()
			expect(PerfReport.rates({ A = 100 }, { A = 5 }, 1, {}).A).toBe(0)
		end)
	end)

	t.describe("summarize", function()
		t.test("빈 배열이면 전부 0", function()
			expect(PerfReport.summarize({}, 5)).toEqual({ Count = 0, Avg = 0, Max = 0, P95 = 0, Slow = 0 })
		end)

		t.test("평균·최대·개수, 원본 배열은 바뀌지 않는다", function()
			local values = { 30, 10, 20 }
			local s = PerfReport.summarize(values)
			expect(s.Count).toBe(3)
			expect(s.Avg).toBe(20)
			expect(s.Max).toBe(30)
			expect(values).toEqual({ 30, 10, 20 })
		end)

		t.test(
			"P95 = 정렬 후 ceil(0.95 × n) 번째(경계: n=20 → 19번째, n=21 → 20번째, n=1 → 첫째)",
			function()
				local twenty = {}
				for i = 1, 20 do
					table.insert(twenty, i)
				end
				expect(PerfReport.summarize(twenty).P95).toBe(19)
				table.insert(twenty, 21)
				expect(PerfReport.summarize(twenty).P95).toBe(20)
				expect(PerfReport.summarize({ 7 }).P95).toBe(7)
			end
		)

		t.test("Slow 는 임계값을 '넘는' 개수(같으면 세지 않는다), 임계가 nil 이면 0", function()
			local values = { 10, 33, 34, 50 }
			expect(PerfReport.summarize(values, 33).Slow).toBe(2)
			expect(PerfReport.summarize(values, nil).Slow).toBe(0)
		end)
	end)

	t.describe("rank·top·warnings", function()
		local budgets = { A = 10, B = 10, C = 100, Zero = 0 }

		t.test(
			"비율 내림차순, 같으면 키 사전순, 예산 없는(또는 0 이하) 키는 맨 뒤(키 사전순)",
			function()
				local ranked =
					PerfReport.rank({ B = 5, A = 5, C = 90, Zero = 3, Free = 1, Another = 2 }, budgets, LEVELS)
				local keys = {}
				for _, entry in ranked do
					table.insert(keys, entry.Key)
				end
				expect(keys).toEqual({ "C", "A", "B", "Another", "Free", "Zero" })
				expect(ranked[1].Ratio).toBe(0.9)
				expect(ranked[4].Ratio).toBeNil()
				expect(ranked[4].Budget).toBeNil()
				expect(ranked[6].Level).toBe("Ok")
			end
		)

		t.test("단계 경계: Warn 미만 Ok · Warn 정확히 Warn · Over 정확히 Over", function()
			local ranked = PerfReport.rank({ A = 6.9, B = 7, C = 100 }, budgets, LEVELS)
			local byKey = {}
			for _, entry in ranked do
				byKey[entry.Key] = entry.Level
			end
			expect(byKey).toEqual({ A = "Ok", B = "Warn", C = "Over" })
		end)

		t.test(
			"top: Warn·Over 가 먼저이고 모자라면 비율 큰 순으로 채우며, 예산 없는 항목은 넣지 않는다",
			function()
				local ranked = PerfReport.rank({ A = 12, B = 8, C = 20, Free = 99 }, budgets, LEVELS)
				expect(#PerfReport.top(ranked, 1)).toBe(1)
				expect(PerfReport.top(ranked, 1)[1].Key).toBe("A")
				local three = PerfReport.top(ranked, 3)
				expect(#three).toBe(3)
				expect(three[1].Key).toBe("A")
				expect(three[2].Key).toBe("B")
				expect(three[3].Key).toBe("C")
				expect(#PerfReport.top(ranked, 10)).toBe(3) -- Free 는 비율이 없어 병목이 아니다
			end
		)

		t.test("top: limit 가 0 이하면 빈 배열", function()
			local ranked = PerfReport.rank({ A = 12 }, budgets, LEVELS)
			expect(PerfReport.top(ranked, 0)).toEqual({})
			expect(PerfReport.top(ranked, -3)).toEqual({})
		end)

		t.test(
			"warnings: Warn·Over 만, 순위 순서, 실제 Strings.Perf 문구와 라벨(없으면 키)",
			function()
				local ranked =
					PerfReport.rank({ MemoryMb = 1500, PartsTotal = 50000, Other = 5 }, PERF.Budgets, PERF.Levels)
				local lines = PerfReport.warnings(ranked, Strings)
				expect(#lines).toBe(2)
				expect(lines[1]).toBe("[초과] 파트: 전체 50000 / 예산 40000 (125%)")
				expect(lines[2]).toBe("[주의] 서버 메모리(MB) 1500 / 예산 2000 (75%)")
				local unlabeled = PerfReport.warnings(PerfReport.rank({ A = 9 }, { A = 10 }, LEVELS), Strings)
				expect(unlabeled[1]).toBe("[주의] A 9 / 예산 10 (90%)")
			end
		)

		t.test("warnings: 모두 Ok 면 빈 배열", function()
			expect(PerfReport.warnings(PerfReport.rank({ A = 1 }, { A = 10 }, LEVELS), Strings)).toEqual({})
		end)
	end)

	t.describe("formatLine", function()
		t.test(
			"머리표 범위 키=값, 키는 주어진 순서, 정수는 소수점 없이 아니면 소수 둘째 자리",
			function()
				local line = PerfReport.formatLine("[PERF]", "server", {
					{ Key = "t", Value = 12 },
					{ Key = "avg", Value = 16.666666 },
					{ Key = "big", Value = 12345678901 },
					{ Key = "flag", Value = true },
				})
				expect(line).toBe("[PERF] server t=12 avg=16.67 big=12345678901 flag=true")
			end
		)

		t.test("공백·줄바꿈은 _ 로 바뀌어 한 줄이 유지되고, 빈 문자열은 _", function()
			local line = PerfReport.formatLine("[PERF]", "client", {
				{ Key = "name", Value = "a b\nc\td" },
				{ Key = "empty", Value = "" },
				{ Key = "two words", Value = 1 },
			})
			expect(string.find(line, "[\n\r\t]")).toBeNil()
			expect(line).toBe("[PERF] client name=a_b_c_d empty=_ two_words=1")
		end)

		t.test("NaN·무한대는 글자로(숫자 서식 오류 없음)", function()
			local line = PerfReport.formatLine("[PERF]", "x", {
				{ Key = "a", Value = 0 / 0 },
				{ Key = "b", Value = math.huge },
			})
			expect(line).toBe("[PERF] x a=nan b=inf")
		end)

		t.test("필드가 없으면 머리표와 범위만", function()
			expect(PerfReport.formatLine("[PERF]", "server", {})).toBe("[PERF] server")
		end)
	end)
end
