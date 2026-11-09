--!nonstrict
return function(t)
	local TableUtil = t.load("shared/Util/TableUtil")

	t.describe("TableUtil", function()
		t.test("deepCopy 는 중첩 테이블까지 복사한다", function()
			local original = { a = 1, nested = { b = { 1, 2, 3 } } }
			local copy = TableUtil.deepCopy(original)
			t.expect(copy).toEqual(original)
			copy.nested.b[1] = 99
			t.expect(original.nested.b[1]).toBe(1)
		end)

		t.test("deepFreeze 는 중첩 테이블까지 얼린다", function()
			local frozen = TableUtil.deepFreeze({ a = { b = 1 } })
			t.expect(table.isfrozen(frozen)).toBe(true)
			t.expect(table.isfrozen(frozen.a)).toBe(true)
			t.expect(function()
				frozen.a.b = 2
			end).toThrow()
		end)

		t.test("deepEqual", function()
			t.expect(TableUtil.deepEqual({ 1, { 2 } }, { 1, { 2 } })).toBe(true)
			t.expect(TableUtil.deepEqual({ 1, { 2 } }, { 1, { 3 } })).toBe(false)
			t.expect(TableUtil.deepEqual({ a = 1 }, { a = 1, b = 2 })).toBe(false)
			t.expect(TableUtil.deepEqual({ a = 1, b = 2 }, { a = 1 })).toBe(false)
		end)

		t.test("count 는 배열이 아닌 테이블도 센다", function()
			t.expect(TableUtil.count({ a = 1, b = 2, c = 3 })).toBe(3)
			t.expect(TableUtil.count({})).toBe(0)
		end)

		t.test("sortedKeys 는 정렬된 키 배열", function()
			t.expect(TableUtil.sortedKeys({ b = 1, a = 2, c = 3 })).toEqual({ "a", "b", "c" })
		end)

		t.test("merge 는 원본을 바꾸지 않고 덮어쓴다", function()
			local base = { a = 1, b = 2 }
			local merged = TableUtil.merge(base, { b = 3, c = 4 })
			t.expect(merged).toEqual({ a = 1, b = 3, c = 4 })
			t.expect(base).toEqual({ a = 1, b = 2 })
		end)

		t.test("indexOf / removeValue", function()
			local list = { "x", "y", "z", "y" }
			t.expect(TableUtil.indexOf(list, "y")).toBe(2)
			t.expect(TableUtil.indexOf(list, "q")).toBeNil()
			t.expect(TableUtil.removeValue(list, "y")).toBe(true)
			t.expect(list).toEqual({ "x", "z", "y" })
			t.expect(TableUtil.removeValue(list, "q")).toBe(false)
		end)
	end)
end
