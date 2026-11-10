--!nonstrict
-- 7b단계 deck-logic: Logic/VehicleDamage.heal 내구도 회복(항모 수리). 계약: docs/stages/stage-7b.md §3.4·§9.2, 결정 D-197.
-- 사양 문장: "항모는 반경 안의 아군 함선 체력을 주기적으로 수리·회복한다" — 최대 체력을 넘지 않고, 파괴된 차량은 되살리지 않으며, 회복은 파괴를 만들지 않는다.
return function(t)
	local expect = t.expect
	local Damage = t.load("shared/Logic/VehicleDamage")

	t.describe("heal: 최대 체력까지 회복", function()
		t.test(
			"부족분 안이면 amount 만큼, 넘치면 최대 체력까지(Healed 는 실제로 늘어난 양)",
			function()
				expect(Damage.heal(100, 50, 30)).toEqual({ Health = 80, Healed = 30 })
				expect(Damage.heal(100, 50, 50)).toEqual({ Health = 100, Healed = 50 })
				expect(Damage.heal(100, 50, 80)).toEqual({ Health = 100, Healed = 50 })
				expect(Damage.heal(100, 99.5, 1)).toEqual({ Health = 100, Healed = 0.5 })
			end
		)

		t.test("이미 가득이면 Healed = 0", function()
			expect(Damage.heal(100, 100, 30)).toEqual({ Health = 100, Healed = 0 })
		end)

		t.test("현재 체력이 최대보다 크면 최대로 자른 뒤 회복 없음", function()
			expect(Damage.heal(100, 140, 30)).toEqual({ Health = 100, Healed = 0 })
		end)

		t.test("파괴된 차량(체력 <= 0)은 되살리지 않는다", function()
			expect(Damage.heal(100, 0, 50)).toEqual({ Health = 0, Healed = 0 })
			expect(Damage.heal(100, -10, 50)).toEqual({ Health = 0, Healed = 0 })
			expect(Damage.heal(100, -0.0001, 1e9)).toEqual({ Health = 0, Healed = 0 })
		end)

		t.test(
			"살아 있는 차량에 0 이하·비유한 amount 는 회복 없음(체력은 [0, max] 로 정리)",
			function()
				for _, amount in { 0, -5, 0 / 0, math.huge, -math.huge } do
					expect(Damage.heal(100, 40, amount)).toEqual({ Health = 40, Healed = 0 })
				end
			end
		)

		t.test("maxHealth 가 유한한 양수가 아니면 { 0, 0 }", function()
			for _, max in { 0, -100, 0 / 0, math.huge } do
				expect(Damage.heal(max, 40, 10)).toEqual({ Health = 0, Healed = 0 })
			end
		end)

		t.test("health 가 유한하지 않으면 { 0, 0 }(죽은 것으로 안전하게)", function()
			for _, health in { 0 / 0, math.huge, -math.huge } do
				expect(Damage.heal(100, health, 10)).toEqual({ Health = 0, Healed = 0 })
			end
		end)

		t.test(
			"회복은 파괴를 만들지 않는다: 살아 있으면 결과도 살아 있고 Health 는 항상 [0, max]",
			function()
				for _, health in { 1, 50, 99.9, 100 } do
					for _, amount in { 0, 1, 80, 1e9 } do
						local result = Damage.heal(100, health, amount)
						expect(result.Health >= health).toBe(true)
						expect(result.Health <= 100).toBe(true)
						expect(result.Healed >= 0).toBe(true)
						expect(result.Health).toBeNear(health + result.Healed, 1e-9)
					end
				end
			end
		)
	end)

	t.describe("heal 은 apply 와 대칭", function()
		t.test("apply 로 깎은 양을 같은 양만큼 heal 하면 원래 체력으로 돌아온다", function()
			local cases = { { 100, 100, 30 }, { 8000, 5000, 4999 }, { 20000, 12345, 100 }, { 100, 37, 36 } }
			for _, case in cases do
				local max, health, damage = case[1], case[2], case[3]
				local hit = Damage.apply(max, health, damage)
				expect(hit.Destroyed).toBe(false)
				local healed = Damage.heal(max, hit.Health, hit.Effective)
				expect(healed.Health).toBeNear(health, 1e-9)
				expect(healed.Healed).toBeNear(hit.Effective, 1e-9)
			end
		end)

		t.test("파괴된 뒤에는 같은 양을 heal 해도 되살아나지 않는다", function()
			local hit = Damage.apply(100, 30, 500)
			expect(hit.Destroyed).toBe(true)
			expect(Damage.heal(100, hit.Health, 500)).toEqual({ Health = 0, Healed = 0 })
		end)

		t.test("입력 숫자는 값이라 바뀌지 않고 같은 입력은 같은 결과", function()
			local a, b = Damage.heal(100, 50, 30), Damage.heal(100, 50, 30)
			expect(a).toEqual(b)
			expect(a).never.toBe(b) -- 호출마다 새 표
		end)
	end)
end
