--!nonstrict
-- 5a단계 monster-logic: Logic/MonsterMelee(근접 공격 규칙). 계약: docs/stages/stage-5a.md §3.3·§9.2. 사양 문장: "근접 공격을 하고, 지나가는 건물을 파괴한다"(건물은 9단계, 5a 는 대상 선택까지).
return function(t)
	local expect = t.expect
	local Melee = t.load("shared/Logic/MonsterMelee")
	local Config = t.load("shared/Config/Monster")

	-- 값이 딱 떨어지는 시험용 설정: 사거리 30 · 부채꼴 90°(반각 45°) · 수직 10 · 반경 2 · 상한 3
	local melee = {
		Range = 30,
		AngleDegrees = 90,
		CleaveCap = 3,
		VerticalReach = 10,
		TargetRadius = 2,
		CooldownTolerance = 0.2,
		DirectionLengthTolerance = 0.05,
		MinHorizontal = 0.01,
	}
	local ORIGIN = { x = 0, y = 0, z = 0 }
	local FORWARD = { x = 0, y = 0, z = -1 } -- Roblox 의 앞(-Z)

	local function candidate(id, x, y, z, radius)
		return { Id = id, Position = { x = x, y = y, z = z }, Radius = radius }
	end

	local function ids(list)
		local result = {}
		for _, entry in list do
			table.insert(result, entry.Id)
		end
		return result
	end

	local function select(candidates, cfg, range, direction)
		return ids(Melee.selectTargets(cfg or melee, range or 30, ORIGIN, direction or FORWARD, candidates))
	end

	t.describe("방향 검증: 길이 1 ± 허용 오차 안만 받고 길이 1 로 정규화", function()
		t.test("단위 벡터는 그대로, 허용 오차 안(경계 포함)은 정규화한다", function()
			local unit = Melee.normalizeDirection({ x = 0, y = 0, z = -1 }, 0.05)
			expect(unit).toEqual({ x = 0, y = 0, z = -1 })
			local scaled = Melee.normalizeDirection({ x = 0, y = 0, z = -1.05 }, 0.05)
			expect(scaled.z).toBeNear(-1, 1e-9)
			local shrunk = Melee.normalizeDirection({ x = 0.95, y = 0, z = 0 }, 0.05)
			expect(shrunk.x).toBeNear(1, 1e-9)
		end)

		t.test("허용 오차 밖·0 벡터·유한하지 않은 값·테이블이 아닌 값은 nil", function()
			expect(Melee.normalizeDirection({ x = 0, y = 0, z = -1.06 }, 0.05)).toBeNil()
			expect(Melee.normalizeDirection({ x = 0, y = 0, z = -0.94 }, 0.05)).toBeNil()
			expect(Melee.normalizeDirection({ x = 0, y = 0, z = 0 }, 0.05)).toBeNil()
			expect(Melee.normalizeDirection({ x = 0 / 0, y = 0, z = -1 }, 0.05)).toBeNil()
			expect(Melee.normalizeDirection({ x = 0, y = math.huge, z = -1 }, 0.05)).toBeNil()
			expect(Melee.normalizeDirection({ x = "1", y = 0, z = 0 }, 0.05)).toBeNil()
			expect(Melee.normalizeDirection(nil, 0.05)).toBeNil()
			expect(Melee.normalizeDirection(5, 0.05)).toBeNil()
		end)

		t.test("허용 오차가 음수·NaN 이면 0(단위 길이만 받는다)", function()
			expect(Melee.normalizeDirection({ x = 0, y = 0, z = -1.01 }, -1)).toBeNil()
			expect(Melee.normalizeDirection({ x = 0, y = 0, z = -1.01 }, 0 / 0)).toBeNil()
			expect(Melee.normalizeDirection({ x = 0, y = 0, z = -1 }, -1)).toBeTruthy()
		end)

		t.test("실제 설정의 허용 오차로 길이 1.04 는 받고 1.2 는 거절", function()
			local tolerance = Config.Melee.DirectionLengthTolerance
			expect(Melee.normalizeDirection({ x = 1 + tolerance / 2, y = 0, z = 0 }, tolerance)).toBeTruthy()
			expect(Melee.normalizeDirection({ x = 1 + tolerance * 4, y = 0, z = 0 }, tolerance)).toBeNil()
		end)
	end)

	t.describe(
		"수평 투영: 위아래를 보며 쳐도 수평으로 공격, 거의 수직이면 캐릭터 방향",
		function()
			t.test("비스듬히 아래를 보면 수평 성분만 남겨 단위화(y = 0)", function()
				local dir = Melee.horizontalDirection({ x = 0.6, y = -0.8, z = 0 }, nil, 0.01)
				expect(dir.x).toBeNear(1, 1e-9)
				expect(dir.y).toBe(0)
				expect(dir.z).toBeNear(0, 1e-9)
			end)

			t.test(
				"수평 성분이 minHorizontal 보다 작으면 fallback 을 수평 투영해 쓴다(단위 아님도 허용)",
				function()
					local dir = Melee.horizontalDirection({ x = 0, y = -1, z = 0 }, { x = 3, y = 5, z = 4 }, 0.01)
					expect(dir.x).toBeNear(0.6, 1e-9)
					expect(dir.z).toBeNear(0.8, 1e-9)
					expect(dir.y).toBe(0)
					-- 경계: 수평 성분이 딱 minHorizontal 이면 조준 방향을 쓴다
					local edge = Melee.horizontalDirection({ x = 0.01, y = -1, z = 0 }, { x = 0, y = 0, z = -1 }, 0.01)
					expect(edge.x).toBeNear(1, 1e-9)
				end
			)

			t.test("조준도 fallback 도 쓸 수 없으면 nil", function()
				expect(Melee.horizontalDirection({ x = 0, y = 1, z = 0 }, nil, 0.01)).toBeNil()
				expect(Melee.horizontalDirection({ x = 0, y = 1, z = 0 }, { x = 0, y = 1, z = 0 }, 0.01)).toBeNil()
				expect(Melee.horizontalDirection({ x = 0, y = 1, z = 0 }, { x = 0 / 0, y = 0, z = 1 }, 0.01)).toBeNil()
				expect(Melee.horizontalDirection({ x = 0 / 0, y = 0, z = 1 }, nil, 0.01)).toBeNil()
			end)

			t.test(
				"minHorizontal 이 0 이어도 수평 성분이 0 이면 nil(0 으로 나누지 않는다)",
				function()
					expect(Melee.horizontalDirection({ x = 0, y = 1, z = 0 }, nil, 0)).toBeNil()
				end
			)
		end
	)

	t.describe("공간 질의 반경", function()
		t.test("sqrt((사거리 + 반경)^2 + 수직^2)", function()
			expect(Melee.queryRadius(melee, 30)).toBeNear(math.sqrt(32 * 32 + 10 * 10), 1e-9)
		end)
	end)

	t.describe("부채꼴 대상 선택", function()
		t.test(
			"앞쪽 사거리 안이면 맞고, 사거리 + 반경 밖이면 안 맞는다(경계 포함)",
			function()
				expect(select({ candidate("in", 0, 0, -32), candidate("out", 0, 0, -32.01) })).toEqual({ "in" })
			end
		)

		t.test("후보 Radius 는 사거리에 더해진다(큰 대상은 더 멀리서도 맞는다)", function()
			expect(select({ candidate("big", 0, 0, -40, 10), candidate("small", 0, 0, -40) })).toEqual({ "big" })
		end)

		t.test(
			"각도: 반각(45°) 안은 맞고 밖은 안 맞는다(경계 포함), 뒤쪽은 안 맞는다",
			function()
				local at45 = candidate("edge", 10, 0, -10)
				local at46 = candidate("past", 10 * math.tan(math.rad(46)) / 1, 0, -10)
				local behind = candidate("behind", 0, 0, 10)
				local side = candidate("side", 10, 0, 0)
				expect(select({ at45, at46, behind, side })).toEqual({ "edge" })
			end
		)

		t.test(
			"각도가 부채꼴 전체 각도의 절반이다(AngleDegrees = 180 이면 옆은 맞고 뒤는 안 맞는다)",
			function()
				local wide = table.clone(melee)
				wide.AngleDegrees = 180
				expect(select({ candidate("side", 10, 0, 0), candidate("behind", 0, 0, 10) }, wide)).toEqual({ "side" })
			end
		)

		t.test(
			"겹침: 몸 안(수평 거리 <= 반경)이면 각도와 무관하게 통과(바로 뒤에 붙은 대상도)",
			function()
				expect(select({ candidate("onTop", 1, 0, 1), candidate("behindFar", 0, 0, 5) })).toEqual({ "onTop" })
				expect(select({ candidate("sameSpot", 0, 0, 0) })).toEqual({ "sameSpot" })
			end
		)

		t.test("수직: |dy| <= VerticalReach 이면 맞고 넘으면 안 맞는다(위·아래 모두)", function()
			expect(select({ candidate("up", 0, 10, -5), candidate("down", 0, -10, -5) })).toEqual({ "down", "up" })
			expect(select({ candidate("tooHigh", 0, 10.01, -5), candidate("tooLow", 0, -10.01, -5) })).toEqual({})
		end)

		t.test("방향이 바뀌면 부채꼴도 따라 돈다(+X 를 보면 +X 쪽 대상)", function()
			expect(
				select(
					{ candidate("east", 20, 0, 0), candidate("north", 0, 0, -20) },
					nil,
					nil,
					{ x = 1, y = 0, z = 0 }
				)
			).toEqual({
				"east",
			})
		end)

		t.test(
			"결과는 수평 거리 오름차순, 같으면 Id 사전순, 입력 순서와 무관하게 같다",
			function()
				local a = candidate("b", 0, 0, -10)
				local b = candidate("a", 0, 0, -10)
				local c = candidate("c", 0, 0, -5)
				local d = candidate("d", 0, 0, -20)
				local expected = { "c", "a", "b", "d" }
				local uncapped = table.clone(melee)
				uncapped.CleaveCap = 10
				expect(select({ a, b, c, d }, uncapped)).toEqual(expected)
				expect(select({ d, c, b, a }, uncapped)).toEqual(expected)
				expect(select({ b, d, a, c }, uncapped)).toEqual(expected)
			end
		)

		t.test("CleaveCap 개까지만(가까운 순), 상한을 넘는 먼 대상은 빠진다", function()
			local many = {}
			for index = 1, 6 do
				table.insert(many, candidate("t" .. index, 0, 0, -3 * index))
			end
			expect(select(many)).toEqual({ "t1", "t2", "t3" })
			local one = table.clone(melee)
			one.CleaveCap = 1
			expect(select(many, one)).toEqual({ "t1" })
			local none = table.clone(melee)
			none.CleaveCap = 0
			expect(select(many, none)).toEqual({})
		end)

		t.test("Radius 가 없거나 이상하면 TargetRadius 를 쓴다", function()
			expect(select({ candidate("nilR", 0, 0, -32) })).toEqual({ "nilR" })
			expect(select({ candidate("negR", 0, 0, -32, -5) })).toEqual({ "negR" })
			expect(select({ candidate("nanR", 0, 0, -32.5, 0 / 0) })).toEqual({})
		end)

		t.test(
			"좌표가 유한하지 않은 후보는 건너뛰고, 방향 0 벡터·이상한 사거리는 빈 목록",
			function()
				local bad = { Id = "bad", Position = { x = 0 / 0, y = 0, z = -5 } }
				expect(select({ bad, candidate("ok", 0, 0, -5) })).toEqual({ "ok" })
				expect(select({ candidate("ok", 0, 0, -5) }, nil, nil, { x = 0, y = 1, z = 0 })).toEqual({})
				expect(select({ candidate("ok", 0, 0, -5) }, nil, 0 / 0)).toEqual({})
			end
		)

		t.test("입력(후보 목록·좌표)을 바꾸지 않는다", function()
			local list =
				table.freeze({ table.freeze(candidate("a", 0, 0, -5)), table.freeze(candidate("b", 0, 0, -9)) })
			expect(select(list)).toEqual({ "a", "b" })
			expect(list[1].Id).toBe("a")
		end)
	end)

	t.describe("쿨다운", function()
		t.test("기본 쿨다운 ÷ 공격속도 배율, 배율 0 이하·유한하지 않음은 error", function()
			expect(Melee.cooldown(1.2, 1.5)).toBeNear(0.8, 1e-9)
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				expect(function()
					Melee.cooldown(1.2, bad)
				end).toThrow("attackRate")
			end
		end)

		t.test("처음 공격은 항상 Ok 이고 시각을 기록한다", function()
			local code, state = Melee.tryAttack(Melee.newState(), 50, 1.2, 0.2)
			expect(code).toBe("Ok")
			expect(state.LastAttackAt).toBe(50)
		end)

		t.test("쿨다운 × (1 - 허용 오차) 이상 지나면 Ok, 모자라면 TooSoon(같은 상태)", function()
			local state = { LastAttackAt = 100 }
			-- 쿨다운 2 초, 허용 0.2 → 1.6 초부터
			local code, same = Melee.tryAttack(state, 101.59, 2, 0.2)
			expect(code).toBe("TooSoon")
			expect(same).toBe(state)
			local ok, advanced = Melee.tryAttack(state, 101.6, 2, 0.2)
			expect(ok).toBe("Ok")
			expect(advanced.LastAttackAt).toBe(101.6)
			expect(state.LastAttackAt).toBe(100)
		end)

		t.test("허용 오차는 0~1 로 자른다(음수 = 정확히 쿨다운, 1 초과 = 무제한)", function()
			local state = { LastAttackAt = 0 }
			expect(Melee.tryAttack(state, 1.9, 2, -1)).toBe("TooSoon")
			expect(Melee.tryAttack(state, 2, 2, -1)).toBe("Ok")
			expect(Melee.tryAttack(state, 0, 2, 5)).toBe("Ok")
			expect(Melee.tryAttack(state, 1.9, 2, 0 / 0)).toBe("TooSoon")
		end)

		t.test("시계가 거꾸로 가면(now < LastAttackAt) TooSoon", function()
			expect(Melee.tryAttack({ LastAttackAt = 100 }, 50, 2, 0.2)).toBe("TooSoon")
		end)

		t.test("쿨다운이 유한한 양수가 아니면 error", function()
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				expect(function()
					Melee.tryAttack({}, 0, bad, 0.1)
				end).toThrow("cooldown")
			end
		end)

		t.test(
			"실제 설정의 공격 속도 한계: 허용 오차가 있어도 연사는 쿨다운의 (1 - 허용) 아래로 못 간다",
			function()
				local state = Melee.newState()
				local cooldown = 1.2
				local accepted = 0
				local now = 0
				for _ = 1, 100 do
					local code
					code, state = Melee.tryAttack(state, now, cooldown, Config.Melee.CooldownTolerance)
					if code == "Ok" then
						accepted += 1
					end
					now += 0.1
				end
				-- 10 초 동안 최대 10 / (1.2 × 0.85) + 1 번
				expect(accepted).toBeLessThanOrEqual(
					math.floor(10 / (cooldown * (1 - Config.Melee.CooldownTolerance))) + 1
				)
				expect(accepted).toBeGreaterThan(5)
			end
		)
	end)
end
