--!nonstrict
return function(t)
	local Log = t.load("shared/Util/Log")

	local captured
	t.beforeEach(function()
		captured = {}
		Log.setLevel("Info")
		Log.setSink(function(level, message)
			table.insert(captured, { level = level, message = message })
		end)
	end)
	t.afterEach(function()
		Log.setSink(nil)
		Log.setLevel("Info")
	end)

	t.describe("Log", function()
		t.test("레벨 아래의 로그는 버린다", function()
			Log.debug("T", "숨김")
			Log.info("T", "보임")
			t.expect(#captured).toBe(1)
			t.expect(captured[1].level).toBe("Info")
		end)

		t.test("Debug 레벨이면 debug 도 나온다", function()
			Log.setLevel("Debug")
			Log.debug("T", "보임")
			t.expect(#captured).toBe(1)
		end)

		t.test("형식 문자열을 채우고 태그를 붙인다", function()
			Log.info("Faction", "%s 님이 %d 번 선택", "A", 3)
			t.expect(captured[1].message).toContain("[Faction]")
			t.expect(captured[1].message).toContain("A 님이 3 번 선택")
		end)

		t.test("형식이 잘못돼도 오류 없이 원문을 출력한다", function()
			Log.info("T", "%d", "숫자아님")
			t.expect(#captured).toBe(1)
		end)

		t.test("알 수 없는 레벨은 setLevel 오류", function()
			t.expect(function()
				Log.setLevel("Nope")
			end).toThrow("알 수 없는 레벨")
		end)
	end)
end
