--!nonstrict
-- 3a단계 plan: PlanHash(정규화 순회 FNV-1a 두 개). 계약: docs/stages/stage-3a.md §3.9, 결정 D-055.
return function(t)
	local PlanHash = t.load("shared/Logic/PlanHash")
	local expect = t.expect

	-- 키를 주어진 순서로 넣어 만든 테이블(삽입 순서가 pairs 순서에 영향을 주도록 키가 많다)
	local function buildWithOrder(keys)
		local result = {}
		for _, key in keys do
			result[key] = { Value = #key, Name = key }
		end
		return result
	end

	local function manyKeys()
		local keys = {}
		for i = 1, 60 do
			table.insert(keys, "Key" .. string.format("%03d", (i * 37) % 101))
		end
		return keys
	end

	local function reversed(list)
		local copy = {}
		for i = #list, 1, -1 do
			table.insert(copy, list[i])
		end
		return copy
	end

	t.describe("해시 형식", function()
		t.test("16자리 소문자 16진 문자열이다", function()
			local hash = PlanHash.of({ Seed = 1, Name = "a" })
			expect(#hash).toBe(16)
			expect(string.find(hash, "^[0-9a-f]+$") ~= nil).toBe(true)
		end)

		t.test("빈 입력(바이트열)도 16자리이고 첫 4바이트는 FNV-1a 초기값 계열이다", function()
			expect(#PlanHash.bytes("")).toBe(16)
			expect(string.sub(PlanHash.bytes(""), 1, 8)).toBe("811c9dc5") -- 표준 FNV-1a 32비트 초기값
		end)

		t.test(
			"블록 단위 처리가 한 바이트씩 처리한 기준 구현과 같다(긴 문자열 포함)",
			function()
				for _, text in
					{ "a", "foobar", string.rep("x", 3999), string.rep("ab", 4001), string.rep("\0\255", 9000) }
				do
					expect(PlanHash.bytes(text)).toBe(PlanHash.bytesReference(text))
				end
			end
		)

		t.test("FNV-1a 알려진 값('a' = 0xE40C292C, 'foobar' = 0xBF9CF968)을 첫 해시가 따른다", function()
			expect(string.sub(PlanHash.bytes("a"), 1, 8)).toBe("e40c292c")
			expect(string.sub(PlanHash.bytes("foobar"), 1, 8)).toBe("bf9cf968")
		end)
	end)

	t.describe("같은 시드 → 같은 값 · 값 하나만 바뀌어도 다른 값", function()
		t.test("같은 내용의 테이블은 만든 순서와 상관없이 같은 해시다(키 정렬)", function()
			local keys = manyKeys()
			expect(PlanHash.of({ Data = buildWithOrder(keys) })).toBe(
				PlanHash.of({ Data = buildWithOrder(reversed(keys)) })
			)
			expect(PlanHash.of(buildWithOrder(keys))).toBe(PlanHash.of(buildWithOrder(reversed(keys))))
		end)

		t.test("값 하나(숫자·문자열·불리언)가 바뀌면 해시가 바뀐다", function()
			local base = PlanHash.of({ A = 1, B = "x", C = true, D = { 1, 2, 3 } })
			expect(PlanHash.of({ A = 2, B = "x", C = true, D = { 1, 2, 3 } })).never.toBe(base)
			expect(PlanHash.of({ A = 1, B = "y", C = true, D = { 1, 2, 3 } })).never.toBe(base)
			expect(PlanHash.of({ A = 1, B = "x", C = false, D = { 1, 2, 3 } })).never.toBe(base)
			expect(PlanHash.of({ A = 1, B = "x", C = true, D = { 1, 2, 4 } })).never.toBe(base)
			expect(PlanHash.of({ A = 1, B = "x", C = true, D = { 1, 2, 3 }, E = 0 })).never.toBe(base)
		end)

		t.test("배열 순서가 바뀌면 해시가 바뀐다", function()
			expect(PlanHash.of({ List = { 1, 2, 3 } })).never.toBe(PlanHash.of({ List = { 3, 2, 1 } }))
			expect(PlanHash.of({ List = { { Id = "a" }, { Id = "b" } } })).never.toBe(
				PlanHash.of({ List = { { Id = "b" }, { Id = "a" } } })
			)
		end)

		t.test("타입 태그: 문자열 '1' 과 숫자 1, 문자열 경계가 다른 해시를 만든다", function()
			expect(PlanHash.of({ V = "1" })).never.toBe(PlanHash.of({ V = 1 }))
			expect(PlanHash.of({ V = true })).never.toBe(PlanHash.of({ V = 1 }))
			expect(PlanHash.of({ L = { "ab", "c" } })).never.toBe(PlanHash.of({ L = { "a", "bc" } }))
			expect(PlanHash.of({ L = {} })).never.toBe(PlanHash.of({ L = { {} } }))
		end)

		t.test("숫자 형식: 정수·소수 3자리·-0 이 고정된다", function()
			expect(PlanHash.of({ V = 5 })).toBe(PlanHash.of({ V = 5.0 }))
			expect(PlanHash.of({ V = 0 })).toBe(PlanHash.of({ V = -0 }))
			expect(PlanHash.of({ V = 1.2341 })).toBe(PlanHash.of({ V = 1.2344 })) -- 소수 3자리까지만 본다("1.234")
			expect(PlanHash.of({ V = 1.234 })).never.toBe(PlanHash.of({ V = 1.236 }))
			expect(PlanHash.of({ V = -0.0001 })).toBe(PlanHash.of({ V = 0.0001 })) -- 둘 다 "0.000"
		end)

		t.test("최상위 Hash 키는 해시에서 제외되고, 안쪽의 Hash 키는 포함된다", function()
			expect(PlanHash.of({ Seed = 1, Hash = "aaaa" })).toBe(PlanHash.of({ Seed = 1, Hash = "bbbb" }))
			expect(PlanHash.of({ Seed = 1, Hash = "aaaa" })).toBe(PlanHash.of({ Seed = 1 }))
			expect(PlanHash.of({ Seed = 1, Inner = { Hash = "aaaa" } })).never.toBe(
				PlanHash.of({ Seed = 1, Inner = { Hash = "bbbb" } })
			)
		end)

		t.test("같은 테이블을 두 번 해시해도 같고, 입력 테이블을 고치지 않는다", function()
			local plan = { Seed = 7, List = { { x = 1.5 }, { x = 2.5 } }, Name = "n" }
			local first = PlanHash.of(plan)
			expect(PlanHash.of(plan)).toBe(first)
			expect(plan).toEqual({ Seed = 7, List = { { x = 1.5 }, { x = 2.5 } }, Name = "n" })
		end)

		t.test("같은 테이블을 여러 곳에서 공유해도(순환이 아님) 해시할 수 있다", function()
			local shared = { x = 1 }
			expect(#PlanHash.of({ A = shared, B = shared })).toBe(16)
		end)
	end)

	t.describe("오류 경로: 해시할 수 없는 값은 어디인지 알려 준다", function()
		t.test("함수·스레드·NaN·무한대가 있으면 오류(경로 포함)", function()
			expect(function()
				PlanHash.of({ Inner = { Fn = function() end } })
			end).toThrow("plan.Inner.Fn")
			expect(function()
				PlanHash.of({ Co = coroutine.create(function() end) })
			end).toThrow("thread")
			expect(function()
				PlanHash.of({ N = 0 / 0 })
			end).toThrow("NaN")
			expect(function()
				PlanHash.of({ List = { 1, math.huge } })
			end).toThrow("plan.List[2]")
		end)

		t.test("순환 참조와 메타테이블이 있으면 오류", function()
			local cyclic = { Name = "loop" }
			cyclic.Self = cyclic
			expect(function()
				PlanHash.of(cyclic)
			end).toThrow("순환")
			expect(function()
				PlanHash.of({ Meta = setmetatable({}, {}) })
			end).toThrow("메타테이블")
		end)

		t.test("plan 이 테이블이 아니거나 키 종류가 지원되지 않으면 오류", function()
			expect(function()
				PlanHash.of("문자열")
			end).toThrow("테이블")
			expect(function()
				PlanHash.of({ [true] = 1 })
			end).toThrow("키")
			expect(function()
				PlanHash.of({ Inner = { [true] = 1, a = 2 } })
			end).toThrow("키")
		end)
	end)
end
