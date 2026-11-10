--!nonstrict
-- 병렬 테스트 러너의 순수 로직 스펙: tests/lib/ShardPlan.luau
-- 가짜 스펙 목록·가짜 자식 결과(종료 코드·stdout·stderr)만 쓴다. 실제 자식 프로세스는 띄우지 않는다(빠르게).
-- 실제 러너(tests/run)의 병렬 실행 전체는 `lune run tests/run` 자체가 시험한다.

local serde = require("@lune/serde")
local ShardPlan = require("../../lib/ShardPlan")

local function encode(value)
	return serde.encode("json", value)
end

local function decode(text)
	return serde.decode("json", text)
end

-- 자식이 정상 종료하며 낸 stdout(스펙의 print 잡음 + 결과 줄)
local function okStdout(spec, passed, failures)
	local report = {
		specs = 1,
		specNames = { "tests/unit/" .. spec },
		passed = passed,
		failed = #failures,
		failures = failures,
		passedNames = {},
	}
	return "스펙이 print 한 잡음\n" .. ShardPlan.reportLine(report, encode) .. "\n"
end

local function childOk(spec, passed)
	return { ok = true, code = 0, stdout = okStdout(spec, passed, {}), stderr = "" }
end

local function interpret(spec, outcome)
	return ShardPlan.interpretChild(spec, outcome, decode)
end

return function(t)
	local expect = t.expect

	t.describe("workerCount: 코어 수 → 동시 실행 수", function()
		t.test("코어 16 이면 상한 12", function()
			expect(ShardPlan.workerCount(nil, 16, 127)).toBe(12)
		end)

		t.test("코어가 적으면 코어 수만큼", function()
			expect(ShardPlan.workerCount(nil, 4, 127)).toBe(4)
			expect(ShardPlan.workerCount(nil, 1, 127)).toBe(1)
		end)

		t.test("환경변수 문자열도 받는다(공백 허용)", function()
			expect(ShardPlan.workerCount(nil, ShardPlan.parseCores("8"), 127)).toBe(8)
			expect(ShardPlan.parseCores(" 16 ")).toBe(16)
		end)

		t.test("코어 수를 못 읽으면 4", function()
			expect(ShardPlan.workerCount(nil, nil, 127)).toBe(4)
			expect(ShardPlan.workerCount(nil, ShardPlan.parseCores("abc"), 127)).toBe(4)
			expect(ShardPlan.workerCount(nil, ShardPlan.parseCores("0"), 127)).toBe(4)
			expect(ShardPlan.workerCount(nil, ShardPlan.parseCores(""), 127)).toBe(4)
			expect(ShardPlan.parseCores(nil)).toBeNil()
			expect(ShardPlan.parseCores("-3")).toBeNil()
			expect(ShardPlan.parseCores("3.5")).toBeNil()
		end)

		t.test("요청값이 있으면 코어 수와 상한을 무시하고 그 값(스펙 수까지)", function()
			expect(ShardPlan.workerCount(20, 4, 127)).toBe(20)
			expect(ShardPlan.workerCount(2, 16, 127)).toBe(2)
			expect(ShardPlan.workerCount(3.9, 16, 127)).toBe(3)
		end)

		t.test("스펙 수보다 많이 띄우지 않는다. 결과는 항상 1 이상", function()
			expect(ShardPlan.workerCount(nil, 16, 3)).toBe(3)
			expect(ShardPlan.workerCount(12, 16, 1)).toBe(1)
			expect(ShardPlan.workerCount(0, 0, 0)).toBe(4)
			expect(ShardPlan.workerCount(nil, 16, 0)).toBe(12)
			expect(ShardPlan.workerCount(-5, nil, nil)).toBe(4)
		end)
	end)

	t.describe("oversubscribeWarning: 코어 수보다 큰 강제 동시 수", function()
		t.test("코어 수 이하이거나 요청이 없으면 경고 없음", function()
			expect(ShardPlan.oversubscribeWarning(nil, 16)).toBeNil()
			expect(ShardPlan.oversubscribeWarning(16, 16)).toBeNil()
			expect(ShardPlan.oversubscribeWarning(8, 16)).toBeNil()
			expect(ShardPlan.oversubscribeWarning(64, nil)).toBeNil()
		end)

		t.test("코어 수보다 크면 두 수가 든 경고", function()
			local warning = ShardPlan.oversubscribeWarning(64, 16)
			expect(warning).toContain("64")
			expect(warning).toContain("16")
			expect(warning).toContain("성능 시험")
		end)
	end)

	t.describe("sanitizeText: 깨진 UTF-8 만 이스케이프", function()
		t.test("올바른 한글·ASCII 는 그대로", function()
			expect(ShardPlan.sanitizeText('기대값 "다른값", 실제값 abc')).toBe(
				'기대값 "다른값", 실제값 abc'
			)
			expect(ShardPlan.sanitizeText("")).toBe("")
			expect(ShardPlan.sanitizeText(42)).toBe("42")
		end)

		t.test("깨진 바이트만 \\xNN 으로 바꾸고 주변 한글은 남긴다", function()
			expect(ShardPlan.sanitizeText("한글\255끝")).toBe("한글\\xFF끝")
			expect(ShardPlan.sanitizeText("\128시작")).toBe("\\x80시작")
			expect(ShardPlan.sanitizeText("가\255나\254다")).toBe("가\\xFF나\\xFE다")
		end)

		t.test("연속된 깨진 바이트와 잘린 다바이트 글자도 처리한다", function()
			expect(ShardPlan.sanitizeText("\255\255")).toBe("\\xFF\\xFF")
			-- "가" 의 첫 바이트만 남은 경우(0xEA)
			expect(ShardPlan.sanitizeText("a\234b")).toBe("a\\xEAb")
		end)

		t.test("결과는 항상 올바른 UTF-8 이라 JSON 인코딩이 된다", function()
			local cleaned = ShardPlan.sanitizeText("PNG\137\080\078\071\026한글\255\000")
			expect(utf8.len(cleaned) ~= nil).toBe(true)
			expect(cleaned).toContain("한글")
			expect(#encode({ message = cleaned }) > 0).toBe(true)
		end)
	end)

	t.describe("order: 실행 순서", function()
		local HINTS = { ["b/slow.spec"] = 30, ["a/mid.spec"] = 9, ["c/also30.spec"] = 30 }

		t.test(
			"힌트가 있는 스펙이 먼저(비용 큰 순, 같으면 이름순), 나머지는 이름순",
			function()
				local specs =
					{ "z/last.spec", "a/mid.spec", "a/first.spec", "c/also30.spec", "b/slow.spec", "m/other.spec" }
				expect(ShardPlan.order(specs, HINTS)).toEqual({
					"b/slow.spec",
					"c/also30.spec",
					"a/mid.spec",
					"a/first.spec",
					"m/other.spec",
					"z/last.spec",
				})
			end
		)

		t.test("입력 순서와 무관하게 결과가 같다(결정적)", function()
			local a = { "x.spec", "b/slow.spec", "a/mid.spec", "y.spec" }
			local b = { "y.spec", "a/mid.spec", "x.spec", "b/slow.spec" }
			expect(ShardPlan.order(a, HINTS)).toEqual(ShardPlan.order(b, HINTS))
		end)

		t.test("입력 목록을 바꾸지 않는다", function()
			local specs = { "z.spec", "a.spec" }
			ShardPlan.order(specs, HINTS)
			expect(specs).toEqual({ "z.spec", "a.spec" })
		end)

		t.test("힌트가 없거나 비어 있으면 이름순", function()
			expect(ShardPlan.order({ "b.spec", "a.spec" }, nil)).toEqual({ "a.spec", "b.spec" })
			expect(ShardPlan.order({ "b.spec", "a.spec" }, {})).toEqual({ "a.spec", "b.spec" })
			expect(ShardPlan.order({}, HINTS)).toEqual({})
		end)

		t.test("목록에 없는 스펙의 힌트는 무시한다", function()
			expect(ShardPlan.order({ "q.spec" }, HINTS)).toEqual({ "q.spec" })
		end)
	end)

	t.describe("결과 줄 찾기", function()
		t.test("마커 줄만 찾는다(앞뒤 잡음·CRLF 허용)", function()
			local stdout = "잡음 1\r\n" .. ShardPlan.MARKER .. '{"a":1}\r\n잡음 2\r\n'
			expect(ShardPlan.findReportLine(stdout)).toBe('{"a":1}')
		end)

		t.test("마커가 여러 번이면 마지막 것, 없으면 nil", function()
			expect(ShardPlan.findReportLine(ShardPlan.MARKER .. "1\n" .. ShardPlan.MARKER .. "2\n")).toBe("2")
			expect(ShardPlan.findReportLine("그냥 출력\n")).toBeNil()
			expect(ShardPlan.findReportLine("")).toBeNil()
			expect(ShardPlan.findReportLine(nil)).toBeNil()
		end)

		t.test("줄 중간에 마커가 있는 것은 결과 줄이 아니다", function()
			expect(ShardPlan.findReportLine("앞 " .. ShardPlan.MARKER .. "{}\n")).toBeNil()
		end)
	end)

	t.describe("interpretChild: 자식 한 개의 결과", function()
		t.test("정상: 통과 수와 스펙 1개를 읽는다", function()
			local result = interpret("util/rng.spec", childOk("util/rng.spec", 12))
			expect(result.crashed).toBe(false)
			expect(result.passed).toBe(12)
			expect(result.failed).toBe(0)
			expect(result.reportedSpecs).toBe(1)
			expect(result.failures).toEqual({})
		end)

		t.test("시험 실패(종료 코드 1): 실패 이름·메시지·스택을 모은다", function()
			local failures = {
				{ name = "tests/unit/a.spec › 하나", message = "기대값 1, 실제값 2", trace = "스택 줄" },
				{ name = "tests/unit/a.spec › 둘", message = "다른 메시지" },
			}
			local result = interpret("a.spec", {
				ok = false,
				code = 1,
				stdout = okStdout("a.spec", 5, failures),
				stderr = "",
			})
			expect(result.crashed).toBe(false)
			expect(result.passed).toBe(5)
			expect(result.failed).toBe(2)
			expect(#result.failures).toBe(2)
			expect(result.failures[1].name).toBe("tests/unit/a.spec › 하나")
			expect(result.failures[1].message).toBe("기대값 1, 실제값 2")
			expect(result.failures[1].trace).toBe("스택 줄")
			expect(result.failures[2].trace).toBeNil()
		end)

		t.test(
			"결과 줄 없이 종료(크래시): 실패 1개로 기록하고 stderr 끝부분을 남긴다",
			function()
				local result = interpret(
					"boom.spec",
					{ ok = false, code = 101, stdout = "", stderr = "panic: 어딘가\n스택 1\n" }
				)
				expect(result.crashed).toBe(true)
				expect(result.failed).toBe(1)
				expect(result.passed).toBe(0)
				expect(result.reportedSpecs).toBe(0)
				expect(result.failures[1].name).toContain("boom.spec")
				expect(result.failures[1].message).toContain("종료 코드 101")
				expect(result.failures[1].message).toContain("panic: 어딘가")
			end
		)

		t.test("종료 코드 0 인데 결과 줄이 없어도 성공으로 치지 않는다", function()
			local result =
				interpret("silent.spec", { ok = true, code = 0, stdout = "아무 말 없음\n", stderr = "" })
			expect(result.crashed).toBe(true)
			expect(result.failed).toBe(1)
		end)

		t.test("시간 초과·실행 실패는 실패로 기록한다", function()
			local slow = interpret("slow.spec", { ok = false, code = 9, stdout = "", stderr = "", timedOut = true })
			expect(slow.crashed).toBe(true)
			expect(slow.failures[1].message).toContain("시간 초과")

			local missing = interpret("x.spec", { spawnError = "program not found" })
			expect(missing.crashed).toBe(true)
			expect(missing.failures[1].message).toContain("program not found")

			expect(interpret("x.spec", nil).crashed).toBe(true)
		end)

		t.test("결과 줄이 깨졌거나 형식이 다르면 크래시로 본다", function()
			local broken =
				interpret("x.spec", { ok = true, code = 0, stdout = ShardPlan.MARKER .. "{깨짐\n", stderr = "" })
			expect(broken.crashed).toBe(true)

			local wrongShape = interpret("x.spec", {
				ok = true,
				code = 0,
				stdout = ShardPlan.reportLine({ passed = "많이", failed = 0, specs = 1, failures = {} }, encode)
					.. "\n",
				stderr = "",
			})
			expect(wrongShape.crashed).toBe(true)
		end)

		t.test("보고한 실패 수와 실패 목록이 다르면 크래시로 본다(유실 방지)", function()
			local report = { specs = 1, passed = 3, failed = 2, failures = { { name = "n", message = "m" } } }
			local result = interpret("x.spec", {
				ok = false,
				code = 1,
				stdout = ShardPlan.reportLine(report, encode) .. "\n",
				stderr = "",
			})
			expect(result.crashed).toBe(true)
		end)

		t.test("실패 0 으로 보고했지만 비정상 종료면 크래시로 본다", function()
			local result = interpret("x.spec", {
				ok = false,
				code = 3,
				stdout = okStdout("x.spec", 4, {}),
				stderr = "나중에 죽음",
			})
			expect(result.crashed).toBe(true)
		end)

		t.test("맡기지 않은 다른 스펙을 실행했다고 보고하면 크래시로 본다", function()
			local result = interpret("x.spec", childOk("other.spec", 4))
			expect(result.crashed).toBe(true)
			expect(result.failures[1].message).toContain("other.spec")
		end)
	end)

	t.describe("merge: 합산과 검증", function()
		local function resultsFor(specs, passedEach)
			local results = {}
			for _, spec in specs do
				table.insert(results, interpret(spec, childOk(spec, passedEach)))
			end
			return results
		end

		t.test("통과·실패 수와 스펙 수를 정확히 합산한다", function()
			local collected = { "a.spec", "b.spec", "c.spec" }
			local results = {
				interpret("a.spec", childOk("a.spec", 10)),
				interpret("b.spec", {
					ok = false,
					code = 1,
					stdout = okStdout(
						"b.spec",
						7,
						{ { name = "b › x", message = "m1" }, { name = "b › y", message = "m2" } }
					),
					stderr = "",
				}),
				interpret("c.spec", childOk("c.spec", 3)),
			}
			local merged = ShardPlan.merge(collected, results)
			expect(merged.passed).toBe(20)
			expect(merged.failed).toBe(2)
			expect(merged.specCount).toBe(3)
			expect(merged.errors).toEqual({})
			expect(#merged.failures).toBe(2)
			expect(merged.failures[1].name).toBe("b › x")
		end)

		t.test("결과가 끝난 순서가 달라도 합계와 정렬이 같다", function()
			local collected = { "a.spec", "b.spec", "c.spec" }
			local results = resultsFor(collected, 2)
			local reversed = { results[3], results[2], results[1] }
			local one = ShardPlan.merge(collected, results)
			local two = ShardPlan.merge(collected, reversed)
			expect(two.passed).toBe(one.passed)
			expect(two.failed).toBe(one.failed)
			expect(two.ordered[1].spec).toBe("a.spec")
			expect(two.ordered[3].spec).toBe("c.spec")
		end)

		t.test("크래시한 자식은 실패 1개로 집계하고 스펙 수에는 포함한다", function()
			local collected = { "a.spec", "boom.spec" }
			local results = {
				interpret("a.spec", childOk("a.spec", 4)),
				interpret("boom.spec", { ok = false, code = 101, stdout = "", stderr = "죽음" }),
			}
			local merged = ShardPlan.merge(collected, results)
			expect(merged.passed).toBe(4)
			expect(merged.failed).toBe(1)
			expect(merged.specCount).toBe(2)
			expect(merged.errors).toEqual({})
			expect(merged.failures[1].name).toContain("boom.spec")
			expect(merged.failures[1].message).toContain("죽음")
		end)

		t.test("수집한 스펙의 결과가 빠지면 오류", function()
			local merged = ShardPlan.merge({ "a.spec", "b.spec" }, resultsFor({ "a.spec" }, 1))
			expect(#merged.errors).toBe(1)
			expect(merged.errors[1]).toContain("b.spec")
		end)

		t.test("같은 스펙의 결과가 두 번 오거나 수집하지 않은 스펙이 오면 오류", function()
			local twice = resultsFor({ "a.spec", "a.spec" }, 1)
			expect(#ShardPlan.merge({ "a.spec" }, twice).errors > 0).toBe(true)

			local stranger = resultsFor({ "a.spec", "zzz.spec" }, 1)
			expect(#ShardPlan.merge({ "a.spec" }, stranger).errors > 0).toBe(true)
		end)

		t.test("자식이 보고한 스펙 수가 1 이 아니면(수집 수 ≠ 보고 수) 오류", function()
			local report = { specs = 0, specNames = {}, passed = 0, failed = 0, failures = {}, passedNames = {} }
			local result = interpret("a.spec", {
				ok = true,
				code = 0,
				stdout = ShardPlan.reportLine(report, encode) .. "\n",
				stderr = "",
			})
			expect(result.crashed).toBe(false)
			local merged = ShardPlan.merge({ "a.spec" }, { result })
			expect(#merged.errors).toBe(1)
			expect(merged.errors[1]).toContain("a.spec")

			local many = { specs = 2, passed = 1, failed = 0, failures = {} }
			local manyResult = interpret("a.spec", {
				ok = true,
				code = 0,
				stdout = ShardPlan.reportLine(many, encode) .. "\n",
				stderr = "",
			})
			expect(#ShardPlan.merge({ "a.spec" }, { manyResult }).errors).toBe(1)
		end)

		t.test("스펙이 하나도 없으면 빈 합계(호출자가 실패로 처리한다)", function()
			local merged = ShardPlan.merge({}, {})
			expect(merged.specCount).toBe(0)
			expect(merged.passed).toBe(0)
			expect(merged.failed).toBe(0)
			expect(merged.errors).toEqual({})
		end)
	end)
end
