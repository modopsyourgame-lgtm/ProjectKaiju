--!nonstrict
-- 8단계 base-logic: Logic/Projectile.victimAllowed 아군 오사 진영 필터. 계약: docs/stages/stage-8.md §3.6·§9.2, 결정 D-211.
-- 규칙: nil 목록 = 항상 true(6b 동작 불변), 표이면 victimFaction 이 문자열이고 목록에 있을 때만 true(nil 진영·비문자열·빈 표 = false).
return function(t)
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")

	t.describe("victimAllowed", function()
		t.test("목록이 nil 이면(필터를 요청하지 않은 6b 발사) 어떤 진영이든 true", function()
			for _, faction in { "Monster", "Military", "Civilian", "Unknown", 5, false } do
				expect(Projectile.victimAllowed(nil, faction)).toBe(true)
			end
			expect(Projectile.victimAllowed(nil, nil)).toBe(true)
		end)

		t.test("목록 안의 진영만 true, 밖은 false(방공 포탄은 괴수만 맞힌다)", function()
			local monsterOnly = { "Monster" }
			expect(Projectile.victimAllowed(monsterOnly, "Monster")).toBe(true)
			expect(Projectile.victimAllowed(monsterOnly, "Military")).toBe(false)
			expect(Projectile.victimAllowed(monsterOnly, "Civilian")).toBe(false)
			expect(Projectile.victimAllowed(monsterOnly, "monster")).toBe(false) -- 대소문자 구분
		end)

		t.test("여러 진영 목록: 목록에 있으면 모두 true", function()
			local two = { "Monster", "Civilian" }
			expect(Projectile.victimAllowed(two, "Monster")).toBe(true)
			expect(Projectile.victimAllowed(two, "Civilian")).toBe(true)
			expect(Projectile.victimAllowed(two, "Military")).toBe(false)
		end)

		t.test("진영을 알 수 없으면(nil·비문자열) 맞히지 않는다(닫는 쪽 실패)", function()
			local monsterOnly = { "Monster" }
			for _, faction in { 5, true, {}, 0 / 0 } do
				expect(Projectile.victimAllowed(monsterOnly, faction)).toBe(false)
			end
			expect(Projectile.victimAllowed(monsterOnly, nil)).toBe(false)
		end)

		t.test("빈 표는 아무도 허용하지 않는다", function()
			expect(Projectile.victimAllowed({}, "Monster")).toBe(false)
			expect(Projectile.victimAllowed({}, nil)).toBe(false)
		end)

		t.test("입력 목록을 바꾸지 않는다", function()
			local list = { "Monster" }
			Projectile.victimAllowed(list, "Military")
			expect(list).toEqual({ "Monster" })
		end)
	end)
end
