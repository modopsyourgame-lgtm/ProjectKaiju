--!nonstrict
-- Names(이름 상수) 검사: 같은 섹션 안에서 값이 중복되지 않고, 진영 상수가 사양의 3개 진영과 일치한다.
return function(t)
	local Names = t.load("shared/Names")

	t.describe("Names", function()
		t.test("섹션 안에서 값이 중복되지 않는다", function()
			for sectionName, section in Names do
				local seen = {}
				for key, value in section do
					if seen[value] then
						error(
							string.format(
								"Names.%s: 값 '%s' 가 %s 와 %s 에서 중복",
								sectionName,
								tostring(value),
								seen[value],
								key
							),
							0
						)
					end
					seen[value] = key
				end
			end
		end)

		t.test("진영 상수는 Monster / Military / Civilian 3개이고 키와 값이 같다", function()
			local count = 0
			for key, value in Names.Faction do
				t.expect(value).toBe(key)
				count += 1
			end
			t.expect(count).toBe(3)
			t.expect(Names.Faction.Monster).toBe("Monster")
			t.expect(Names.Faction.Military).toBe("Military")
			t.expect(Names.Faction.Civilian).toBe("Civilian")
		end)
	end)
end
