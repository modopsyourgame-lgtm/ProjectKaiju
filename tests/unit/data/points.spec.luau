--!nonstrict
-- Points(포인트 적립 규칙) 스펙. 계약: docs/stages/stage-2a.md §3.6, 결정 D-008(인간↔인간 배율)·D-027(소수 누적)·D-028(적립 규칙)
--   사양: "괴수: 인간을 처치하면 포인트를 얻는다. 군대와 민간인: 적에게 준 데미지에 비례해 포인트를 얻는다."
-- 설정은 실제 Config.Points 를 복사해서 쓰고(사양 문장 시험), 경계·오류 경로는 시험용 설정으로 바꿔서 본다.
return function(t)
	local Points = t.load("shared/Logic/Points")
	local PointsConfig = t.load("shared/Config/Points")
	local Factions = t.load("shared/Data/Factions")
	local TableUtil = t.load("shared/Util/TableUtil")

	local NAN = 0 / 0
	local MONSTER, MILITARY, CIVILIAN = "Monster", "Military", "Civilian"

	local function cfg(overrides)
		local copy = TableUtil.deepCopy(PointsConfig)
		for key, value in overrides or {} do
			copy[key] = value
		end
		return copy
	end

	----------------------------------------------------------------------
	-- 실제 설정이 사양을 담고 있는가
	----------------------------------------------------------------------

	t.describe("사양: 괴수는 처치, 군대·민간인은 데미지로 포인트", function()
		t.test("괴수가 인간을 처치하면 고정 포인트(군인·민간인 모두)", function()
			local config = cfg()
			t.expect(config.KillReward.Monster).toBeGreaterThan(0)
			for _, victim in { MILITARY, CIVILIAN } do
				t.expect(Points.killReward(config, Factions, MONSTER, victim, true)).toBe(config.KillReward.Monster)
			end
		end)

		t.test("괴수는 데미지로는 포인트를 받지 않는다", function()
			local config = cfg()
			for _, victim in { MILITARY, CIVILIAN } do
				t.expect(Points.damageReward(config, Factions, MONSTER, victim, true, 5000)).toBe(0)
			end
		end)

		t.test("군인·민간인이 괴수에게 준 유효 데미지 × 배율", function()
			local config = cfg()
			for _, attacker in { MILITARY, CIVILIAN } do
				t.expect(config.DamageRate[attacker]).toBeGreaterThan(0)
				t.expect(Points.damageReward(config, Factions, attacker, MONSTER, true, 200))
					.toBeNear(200 * config.DamageRate[attacker])
			end
		end)

		t.test("군인·민간인은 처치 보상이 따로 없다(데미지로만)", function()
			local config = cfg()
			for _, attacker in { MILITARY, CIVILIAN } do
				t.expect(Points.killReward(config, Factions, attacker, MONSTER, true)).toBe(0)
			end
		end)

		t.test("비례한다(2배 데미지 = 2배 포인트, 0 데미지 = 0)", function()
			local config = cfg()
			local one = Points.damageReward(config, Factions, MILITARY, MONSTER, true, 400)
			t.expect(Points.damageReward(config, Factions, MILITARY, MONSTER, true, 800)).toBeNear(one * 2)
			t.expect(Points.damageReward(config, Factions, MILITARY, MONSTER, true, 0)).toBe(0)
		end)

		t.test(
			"과잉 데미지는 호출자가 빼서 넘기고, 한 번에 반영하는 양은 MaxDamagePerAward 로 자른다",
			function()
				local config = cfg()
				local atCap = Points.damageReward(config, Factions, MILITARY, MONSTER, true, config.MaxDamagePerAward)
				t.expect(Points.damageReward(config, Factions, MILITARY, MONSTER, true, config.MaxDamagePerAward * 10))
					.toBe(atCap)
				t.expect(Points.damageReward(config, Factions, MILITARY, MONSTER, true, config.MaxDamagePerAward - 1))
					.toBeLessThan(atCap)
				t.expect(Points.damageReward(config, Factions, MILITARY, MONSTER, true, math.huge)).toBe(0)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 배율: D-008 인간↔인간
	----------------------------------------------------------------------

	t.describe("multiplier — 적·인간↔인간(D-008)·그 밖", function()
		t.test("적(isEnemy)이면 1", function()
			t.expect(Points.multiplier(cfg(), Factions, MONSTER, MILITARY, true)).toBe(1)
			t.expect(Points.multiplier(cfg(), Factions, MILITARY, MONSTER, true)).toBe(1)
		end)

		t.test("인간↔인간은 기본 0, 배율을 켜면 그 배율", function()
			for _, pair in
				{ { MILITARY, CIVILIAN }, { CIVILIAN, MILITARY }, { MILITARY, MILITARY }, { CIVILIAN, CIVILIAN } }
			do
				t.expect(Points.multiplier(cfg(), Factions, pair[1], pair[2], false)).toBe(0)
				t.expect(Points.multiplier(cfg({ NonEnemyMultiplier = 0.5 }), Factions, pair[1], pair[2], false))
					.toBe(0.5)
			end
			t.expect(PointsConfig.NonEnemyMultiplier).toBe(0)
		end)

		t.test("배율을 켜면 인간끼리도 데미지 보상이 지급된다(켜지 않으면 0)", function()
			local on = cfg({ NonEnemyMultiplier = 1 })
			t.expect(Points.damageReward(on, Factions, MILITARY, CIVILIAN, false, 100))
				.toBeNear(100 * on.DamageRate.Military)
			t.expect(Points.damageReward(cfg(), Factions, MILITARY, CIVILIAN, false, 100)).toBe(0)
		end)

		t.test("괴수↔괴수·알 수 없는 진영·진영 없음은 0", function()
			local on = cfg({ NonEnemyMultiplier = 1 })
			t.expect(Points.multiplier(on, Factions, MONSTER, MONSTER, false)).toBe(0)
			t.expect(Points.multiplier(on, Factions, "Aliens", MILITARY, false)).toBe(0)
			t.expect(Points.multiplier(on, Factions, MILITARY, "Aliens", false)).toBe(0)
			t.expect(Points.multiplier(on, Factions, nil, MILITARY, false)).toBe(0)
			t.expect(Points.multiplier(on, Factions, MILITARY, nil, false)).toBe(0)
		end)

		t.test("인간↔괴수인데 적이 아니라고 오는 경우(표 오설정)는 0", function()
			local on = cfg({ NonEnemyMultiplier = 1 })
			t.expect(Points.multiplier(on, Factions, MILITARY, MONSTER, false)).toBe(0)
			t.expect(Points.multiplier(on, Factions, MONSTER, CIVILIAN, false)).toBe(0)
			t.expect(Points.killReward(on, Factions, MONSTER, CIVILIAN, false)).toBe(0)
		end)

		t.test(
			"비정상 배율(NaN·음수·무한대)은 0 으로 본다 — 잔액을 줄이거나 폭주시키지 않는다",
			function()
				for _, bad in { NAN, -1, -math.huge, "1", false } do
					t.expect(Points.multiplier(cfg({ NonEnemyMultiplier = bad }), Factions, MILITARY, CIVILIAN, false))
						.toBe(0)
				end
				t.expect(
					Points.multiplier(cfg({ NonEnemyMultiplier = math.huge }), Factions, MILITARY, CIVILIAN, false)
				)
					.toBe(0)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 보상 계산의 입력 보호
	----------------------------------------------------------------------

	t.describe("sanitizeAmount / 비정상 입력", function()
		t.test("NaN·음수·무한대·숫자 아님은 0, 정상값은 max 로 자른다(경계 포함)", function()
			for _, bad in { NAN, -1, -0.001, math.huge, -math.huge, "5", true, {}, false } do
				t.expect(Points.sanitizeAmount(bad, 100)).toBe(0)
			end
			t.expect(Points.sanitizeAmount(nil, 100)).toBe(0)
			t.expect(Points.sanitizeAmount(0, 100)).toBe(0)
			t.expect(Points.sanitizeAmount(99.5, 100)).toBe(99.5)
			t.expect(Points.sanitizeAmount(100, 100)).toBe(100)
			t.expect(Points.sanitizeAmount(100.5, 100)).toBe(100)
		end)

		t.test("max 가 비정상이어도 결과는 0 이상이다", function()
			t.expect(Points.sanitizeAmount(5, -10)).toBe(0)
			t.expect(Points.sanitizeAmount(5, NAN)).toBe(5)
			t.expect(Points.sanitizeAmount(5, math.huge)).toBe(5)
		end)

		t.test("비정상 유효 데미지는 보상 0(잔액을 줄이지 않는다)", function()
			for _, bad in { NAN, -50, -math.huge, math.huge, "100", false } do
				t.expect(Points.damageReward(cfg(), Factions, MILITARY, MONSTER, true, bad)).toBe(0)
			end
			t.expect(Points.damageReward(cfg(), Factions, MILITARY, MONSTER, true, nil)).toBe(0)
		end)

		t.test(
			"설정이 망가져도(비율 NaN·음수·진영 없음·표 없음) 보상은 0 이상의 유한한 수",
			function()
				local broken = {
					cfg({ DamageRate = { Military = NAN } }),
					cfg({ DamageRate = { Military = -1 } }),
					cfg({ DamageRate = {} }),
					cfg({ DamageRate = "x" }),
					cfg({ KillReward = { Monster = NAN } }),
					cfg({ KillReward = { Monster = -100 } }),
					cfg({ KillReward = {} }),
					cfg({ DamageRate = { Military = 1e308 }, MaxDamagePerAward = 1e308 }),
				}
				for index, config in broken do
					local damage = Points.damageReward(config, Factions, MILITARY, MONSTER, true, 1e308)
					local kill = Points.killReward(config, Factions, MONSTER, MILITARY, true)
					for _, value in { damage, kill } do
						if value ~= value or value < 0 or value == math.huge then
							error(
								"망가진 설정 #" .. index .. " 에서 보상이 비정상: " .. tostring(value),
								0
							)
						end
					end
				end
				-- 넘침(1e308 × 1e308)은 지급하지 않는다
				local overflow = cfg({ DamageRate = { Military = 1e308 }, MaxDamagePerAward = 1e308 })
				t.expect(Points.damageReward(overflow, Factions, MILITARY, MONSTER, true, 1e308)).toBe(0)
			end
		)

		t.test("알 수 없는 공격자 진영은 보상 0", function()
			t.expect(Points.killReward(cfg(), Factions, "Aliens", MILITARY, true)).toBe(0)
			t.expect(Points.damageReward(cfg(), Factions, nil, MONSTER, true, 100)).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	-- 소수 누적(D-027)
	----------------------------------------------------------------------

	t.describe(
		"accumulate — 소수 이하는 누적해 정수로 지급, 잔여분은 저장하지 않는다",
		function()
			t.test("정수 보상은 그대로 지급하고 잔여분은 그대로", function()
				local paid, carry = Points.accumulate(0, 100)
				t.expect(paid).toBe(100)
				t.expect(carry).toBe(0)
				paid, carry = Points.accumulate(0.5, 3)
				t.expect(paid).toBe(3)
				t.expect(carry).toBeNear(0.5)
			end)

			t.test("소수 보상은 잔여분으로 쌓였다가 1 을 넘으면 지급된다", function()
				local paid, carry = Points.accumulate(0, 0.4)
				t.expect(paid).toBe(0)
				t.expect(carry).toBeNear(0.4)
				paid, carry = Points.accumulate(carry, 0.4)
				t.expect(paid).toBe(0)
				t.expect(carry).toBeNear(0.8)
				paid, carry = Points.accumulate(carry, 0.4)
				t.expect(paid).toBe(1)
				t.expect(carry).toBeNear(0.2)
			end)

			t.test("0.1 을 30번 더하면 정확히 3 (부동소수 오차로 한 칸 늦지 않는다)", function()
				local carry, total = 0, 0
				for step = 1, 30 do
					local paid
					paid, carry = Points.accumulate(carry, 0.1)
					total += paid
					-- 10 번째·20 번째·30 번째에 지급된다
					t.expect(total).toBe(math.floor(step / 10))
				end
				t.expect(total).toBe(3)
				t.expect(carry).toBeLessThan(1e-6)
			end)

			t.test("지급한 정수 + 남은 잔여분 = 넣은 보상의 합(손실·중복 없음)", function()
				local rewards = { 0.05 * 37, 0.05 * 14, 3, 0.05 * 100, 0.3, 0.7, 0.9999, 12.34 }
				local carry, total, sum = 0, 0, 0
				for _, reward in rewards do
					local paid
					paid, carry = Points.accumulate(carry, reward)
					t.expect(paid).toBe(math.floor(paid))
					t.expect(carry >= 0 and carry < 1).toBe(true)
					total += paid
					sum += reward
				end
				t.expect(total + carry).toBeNear(sum, 1e-6)
			end)

			t.test(
				"비정상 보상(음수·NaN·무한대·숫자 아님)은 무시하고 잔여분을 그대로 돌려준다",
				function()
					for _, bad in { -1, NAN, math.huge, -math.huge, "5" } do
						local paid, carry = Points.accumulate(0.25, bad)
						t.expect(paid).toBe(0)
						t.expect(carry).toBe(0.25)
					end
				end
			)

			t.test("잔여분이 범위 밖(음수·1 이상·NaN)이면 0 으로 보고 시작한다", function()
				for _, bad in { -0.5, 1, 7, NAN, math.huge } do
					local paid, carry = Points.accumulate(bad, 0.25)
					t.expect(paid).toBe(0)
					t.expect(carry).toBeNear(0.25)
				end
			end)

			t.test("잔여분은 항상 0 이상 1 미만", function()
				for _, reward in { 0, 0.999999999, 1, 1.0000000001, 2.5, 1e6 + 0.7 } do
					local _, carry = Points.accumulate(0.9, reward)
					t.expect(carry >= 0 and carry < 1).toBe(true)
				end
			end)
		end
	)
end
