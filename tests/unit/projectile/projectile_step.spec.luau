--!nonstrict
-- 6b단계 projectile-logic: Logic/Projectile 궤적 적분·시간 진행(선분)·수명/사거리 종료. 사양: "중화기(전차/미사일/함포/항공 무장) 피격" — 서버가 투사체를 한 프레임씩 진행시키며 선분으로 충돌을 본다.
-- 시험이 주입하는 입력값(속도·중력·수명 등)은 Config 와 무관한 시험용 숫자다. 계약: docs/stages/stage-6b.md §3.1·§9.2.
return function(t)
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")
	local TableUtil = t.load("shared/Util/TableUtil")

	local ENDED = Projectile.Ended
	local MAX_STEP = 0.1 -- 시험용 한 번에 나아가는 시간 상한

	-- 시험용 정의: 원점 (0, 10, 0), 속도 100 으로 +x 방향
	local function specOf(overrides)
		local spec = {
			Origin = { x = 0, y = 10, z = 0 },
			Velocity = { x = 100, y = 0, z = 0 },
			Gravity = 0,
			Lifetime = 100,
			MaxRange = 100000,
			Explosion = { Radius = 10, FullRadius = 2, EdgeRatio = 0.25, Damage = 100 },
		}
		for key, value in overrides or {} do
			spec[key] = value
		end
		return spec
	end

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-9)
	end

	local function vecNear(a, b, epsilon)
		return near(a.x, b.x, epsilon) and near(a.y, b.y, epsilon) and near(a.z, b.z, epsilon)
	end

	local function lengthOf(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
	end

	t.test("탄도 미사일은 발사대 방향으로 상승하고 목표에 가파르게 떨어진다", function()
		local config = t.load("shared/Config/FirePreparation").LaunchPaths.Ballistic
		local origin, target = { x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = -500 }
		local upward = { x = 0, y = 1, z = 0 }
		local function at(time)
			return Projectile.loftedPosition(origin, upward, target, 500, time, config)
		end
		expect(at(0)).toEqual(origin)
		expect(at(1)).toEqual(target)
		expect(at(0.5).y).toBeGreaterThan(100)
		expect(at(0.01).y).toBeGreaterThan(math.abs(at(0.01).z))
		expect(at(0.99).y).toBeGreaterThan(math.abs(at(0.99).z - target.z))
	end)

	t.test("폭탄 예상 착탄은 기체 전진 속도, 중력, 첫 지면 접촉을 반영한다", function()
		local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
		local cfg = { Projectile = { Speed = 30, Gravity = 100, Lifetime = 6, MaxRange = 1300 } }
		local spec = VehicleWeapon.projectileSpec(
			cfg,
			{ x = 0, y = 80, z = 0 },
			{ x = 0, y = -1, z = 0 },
			{ x = 120, y = 0, z = 0 }
		)
		local function ground(start, finish)
			if finish.y > 0 then
				return nil
			end
			local fraction = start.y / (start.y - finish.y)
			return { x = start.x + (finish.x - start.x) * fraction, y = 0, z = 0 }
		end
		local hit = Projectile.firstContact(spec, MAX_STEP, ground)
		expect(hit.y).toBe(0)
		expect(near(hit.x, 120, 1e-6)).toBe(true)
		spec.MaxRange = 10
		expect(Projectile.firstContact(spec, MAX_STEP, ground)).toBeNil()
		spec.MaxRange = 1300
		spec.Lifetime = 0.25
		expect(Projectile.firstContact(spec, MAX_STEP, ground)).toBeNil()
	end)

	t.describe("궤적: 위치(t) = 원점 + 속도 × t + ½(0, -중력, 0)t²", function()
		t.test("중력 0 이면 직진한다(t 초 뒤 = 원점 + 속도 × t)", function()
			local spec = specOf()
			expect(Projectile.positionAt(spec, 0)).toEqual({ x = 0, y = 10, z = 0 })
			expect(vecNear(Projectile.positionAt(spec, 2.5), { x = 250, y = 10, z = 0 })).toBe(true)
		end)

		t.test("중력이 있으면 y 가 ½ g t² 만큼 아래로 휘고 x·z 는 직진이다", function()
			local spec = specOf({ Gravity = 20, Velocity = { x = 30, y = 40, z = -10 } })
			local position = Projectile.positionAt(spec, 3)
			expect(near(position.x, 90)).toBe(true)
			expect(near(position.z, -30)).toBe(true)
			expect(near(position.y, 10 + 40 * 3 - 0.5 * 20 * 9)).toBe(true) -- 40
		end)

		t.test("속도(t) = 처음 속도 + (0, -중력 × t, 0)", function()
			local spec = specOf({ Gravity = 20, Velocity = { x = 30, y = 40, z = -10 } })
			expect(Projectile.velocityAt(spec, 0)).toEqual({ x = 30, y = 40, z = -10 })
			expect(Projectile.velocityAt(spec, 2)).toEqual({ x = 30, y = 0, z = -10 })
		end)

		t.test("t 가 NaN·무한대·음수이면 위치는 원점, 속도는 처음 속도(오류 없음)", function()
			local spec = specOf({ Gravity = 20 })
			for _, bad in { 0 / 0, math.huge, -math.huge, -1 } do
				expect(Projectile.positionAt(spec, bad)).toEqual({ x = 0, y = 10, z = 0 })
				expect(Projectile.velocityAt(spec, bad)).toEqual({ x = 100, y = 0, z = 0 })
			end
		end)

		t.test("돌려준 위치를 고쳐도 정의의 원점은 바뀌지 않는다", function()
			local spec = specOf()
			local position = Projectile.positionAt(spec, 0)
			position.x = 999
			expect(spec.Origin.x).toBe(0)
		end)
	end)

	t.describe("advance: 한 번의 진행 = 선분(from → to)", function()
		t.test("새 상태는 Age 0·Travelled 0 이다", function()
			expect(Projectile.newState()).toEqual({ Age = 0, Travelled = 0 })
		end)

		t.test(
			"선분은 위치(Age) → 위치(Age + dt), Age 와 Travelled(선분 길이 합)가 늘고 종료 이유는 없다",
			function()
				local spec = specOf({ Gravity = 20 })
				local state, from, to, ended = Projectile.advance(spec, Projectile.newState(), 0.05, MAX_STEP)
				expect(ended).toBeNil()
				expect(vecNear(from, Projectile.positionAt(spec, 0))).toBe(true)
				expect(vecNear(to, Projectile.positionAt(spec, 0.05))).toBe(true)
				expect(near(state.Age, 0.05)).toBe(true)
				expect(near(state.Travelled, lengthOf(from, to))).toBe(true)
			end
		)

		t.test("선분이 이어진다(다음 from = 이전 to)·Travelled 는 선분 길이의 합", function()
			local spec = specOf({ Gravity = 20, Velocity = { x = 60, y = 50, z = 0 } })
			local state = Projectile.newState()
			local previousTo = nil
			local sum = 0
			for _ = 1, 20 do
				local nextState, from, to = Projectile.advance(spec, state, 0.03, MAX_STEP)
				if previousTo ~= nil then
					expect(vecNear(from, previousTo)).toBe(true)
				end
				sum += lengthOf(from, to)
				previousTo, state = to, nextState
			end
			expect(near(state.Travelled, sum, 1e-9)).toBe(true)
			expect(near(state.Age, 0.6, 1e-9)).toBe(true)
		end)

		t.test("입력 정의·상태 표를 바꾸지 않는다", function()
			local spec, state = specOf({ Gravity = 20 }), { Age = 0.3, Travelled = 12 }
			local specBefore, stateBefore = TableUtil.deepCopy(spec), TableUtil.deepCopy(state)
			local newState = Projectile.advance(spec, state, 0.05, MAX_STEP)
			expect(spec).toEqual(specBefore)
			expect(state).toEqual(stateBefore)
			expect(newState ~= state).toBe(true)
		end)
	end)

	t.describe("advance: dt 가 비정상이면 움직이지 않는다", function()
		for _, case in
			{
				{ "0", 0 },
				{ "음수", -0.5 },
				{ "NaN", 0 / 0 },
				{ "무한대", math.huge },
				{ "음의 무한대", -math.huge },
			}
		do
			t.test("dt = " .. case[1] .. " → 같은 상태·from = to = 현재 위치·종료 없음", function()
				local spec = specOf({ Gravity = 20 })
				local state = { Age = 0.4, Travelled = 40 }
				local newState, from, to, ended = Projectile.advance(spec, state, case[2], MAX_STEP)
				expect(newState).toEqual(state)
				expect(vecNear(from, Projectile.positionAt(spec, 0.4))).toBe(true)
				expect(vecNear(to, from)).toBe(true)
				expect(ended).toBeNil()
			end)
		end

		t.test("maxStep 이 0 이하이면 설정 실수로 error", function()
			expect(function()
				Projectile.advance(specOf(), Projectile.newState(), 0.05, 0)
			end).toThrow()
			expect(function()
				Projectile.advance(specOf(), Projectile.newState(), 0.05, -1)
			end).toThrow()
		end)
	end)

	t.describe("advance: dt 는 maxStep 으로 자른다(프레임이 길게 튀어도 거리는 일정)", function()
		t.test("dt 가 maxStep 보다 길면 maxStep 만 나아가고 넘는 시간은 버린다", function()
			local state, from, to = Projectile.advance(specOf(), Projectile.newState(), 5, MAX_STEP)
			expect(near(state.Age, MAX_STEP)).toBe(true)
			expect(near(lengthOf(from, to), 100 * MAX_STEP, 1e-9)).toBe(true)
		end)

		t.test("dt 가 maxStep 이하이면 그대로 나아간다(경계 dt = maxStep)", function()
			local state = Projectile.advance(specOf(), Projectile.newState(), MAX_STEP, MAX_STEP)
			expect(near(state.Age, MAX_STEP)).toBe(true)
			local small = Projectile.advance(specOf(), Projectile.newState(), 0.02, MAX_STEP)
			expect(near(small.Age, 0.02)).toBe(true)
		end)

		t.test(
			"프레임 길이가 달라도(1/60·1/20·0.5 초) 선분 하나의 길이는 속도 × maxStep 을 넘지 않는다",
			function()
				for _, dt in { 1 / 60, 1 / 20, 0.5 } do
					local _, from, to = Projectile.advance(specOf(), Projectile.newState(), dt, MAX_STEP)
					expect(lengthOf(from, to) <= 100 * MAX_STEP + 1e-9).toBe(true)
				end
			end
		)
	end)

	t.describe("advance: 수명 종료(Lifetime)", function()
		t.test(
			'수명을 넘기는 프레임은 Age 를 Lifetime 으로 자르고 그 위치까지의 선분과 "Lifetime" 을 돌려준다',
			function()
				local spec = specOf({ Lifetime = 1, Gravity = 10 })
				local state, from, to, ended = Projectile.advance(spec, { Age = 0.95, Travelled = 0 }, 0.1, MAX_STEP)
				expect(ended).toBe(ENDED.Lifetime)
				expect(state.Age).toBe(1)
				expect(vecNear(from, Projectile.positionAt(spec, 0.95))).toBe(true)
				expect(vecNear(to, Projectile.positionAt(spec, 1))).toBe(true)
			end
		)

		t.test("새 Age 가 정확히 Lifetime 이면 그 프레임에서 끝난다(경계)", function()
			local spec = specOf({ Lifetime = 1 })
			local state, _, _, ended = Projectile.advance(spec, { Age = 0.9, Travelled = 0 }, 0.1, MAX_STEP)
			expect(ended).toBe(ENDED.Lifetime)
			expect(state.Age).toBe(1)
			local _, _, _, before = Projectile.advance(spec, { Age = 0.8, Travelled = 0 }, 0.1, MAX_STEP)
			expect(before).toBeNil()
		end)

		t.test(
			"이미 Age >= Lifetime 인 상태는 움직이지 않고 종료 이유를 바로 돌려준다",
			function()
				local spec = specOf({ Lifetime = 1 })
				local state = { Age = 1, Travelled = 25 }
				local newState, from, to, ended = Projectile.advance(spec, state, 0.05, MAX_STEP)
				expect(ended).toBe(ENDED.Lifetime)
				expect(newState).toEqual(state)
				expect(vecNear(from, Projectile.positionAt(spec, 1))).toBe(true)
				expect(vecNear(to, from)).toBe(true)
			end
		)

		t.test("끝까지 반복하면 합쳐서 정확히 Lifetime 초만 날고 한 번만 끝난다", function()
			local spec = specOf({ Lifetime = 1 })
			local state, endings, steps = Projectile.newState(), 0, 0
			while steps < 100 do
				steps += 1
				local newState, _, _, ended = Projectile.advance(spec, state, 1 / 60, MAX_STEP)
				state = newState
				if ended ~= nil then
					endings += 1
					break
				end
			end
			expect(endings).toBe(1)
			expect(state.Age).toBe(1)
			expect(near(state.Travelled, 100, 1e-6)).toBe(true)
		end)
	end)

	t.describe(
		"advance: 사거리 종료(Range) — 선분을 비율로 잘라 거리 합이 MaxRange 를 넘지 않는다",
		function()
			t.test(
				'남은 사거리보다 긴 선분은 그 비율로 잘라 "Range" 를 돌려준다(시간도 같은 비율)',
				function()
					local spec = specOf({ MaxRange = 45 })
					local state = Projectile.newState()
					local ended, to
					for _ = 1, 4 do
						state, _, to, ended = Projectile.advance(spec, state, 0.1, MAX_STEP)
						expect(ended).toBeNil()
					end
					expect(near(state.Travelled, 40, 1e-9)).toBe(true)
					state, _, to, ended = Projectile.advance(spec, state, 0.1, MAX_STEP)
					expect(ended).toBe(ENDED.Range)
					expect(near(to.x, 45, 1e-9)).toBe(true)
					expect(near(state.Age, 0.45, 1e-9)).toBe(true)
					expect(state.Travelled).toBe(45)
				end
			)

			t.test(
				"선분 길이가 남은 사거리와 정확히 같으면 그 프레임에서 끝난다(경계)",
				function()
					local spec = specOf({ MaxRange = 10 })
					local state, _, to, ended = Projectile.advance(spec, Projectile.newState(), 0.1, MAX_STEP)
					expect(ended).toBe(ENDED.Range)
					expect(near(to.x, 10, 1e-9)).toBe(true)
					expect(state.Travelled).toBe(10)
				end
			)

			t.test('같은 프레임에 수명과 사거리가 모두 닿으면 "Range" 가 우선한다', function()
				local spec = specOf({ Lifetime = 0.45, MaxRange = 42 })
				local state = { Age = 0.4, Travelled = 40 }
				local newState, _, to, ended = Projectile.advance(spec, state, 0.1, MAX_STEP)
				expect(ended).toBe(ENDED.Range)
				expect(near(to.x, 42, 1e-9)).toBe(true)
				expect(newState.Travelled).toBe(42)
			end)

			t.test(
				'이미 사거리에 닿은 상태는 움직이지 않고 "Range" 를 돌려준다(수명도 지났으면 Range 우선)',
				function()
					local spec = specOf({ Lifetime = 1, MaxRange = 50 })
					for _, age in { 0.5, 1, 2 } do
						local state = { Age = age, Travelled = 50 }
						local newState, from, to, ended = Projectile.advance(spec, state, 0.05, MAX_STEP)
						expect(ended).toBe(ENDED.Range)
						expect(newState).toEqual(state)
						expect(vecNear(from, to)).toBe(true)
					end
				end
			)

			t.test(
				"곡선(중력)에서도 끝까지 반복하면 지나온 거리 합이 정확히 MaxRange 이고 한 번만 끝난다",
				function()
					local spec = specOf({ Gravity = 30, Velocity = { x = 80, y = 60, z = 0 }, MaxRange = 120 })
					local state, endings = Projectile.newState(), 0
					for _ = 1, 400 do
						local newState, _, _, ended = Projectile.advance(spec, state, 1 / 60, MAX_STEP)
						state = newState
						if ended ~= nil then
							endings += 1
							expect(ended).toBe(ENDED.Range)
							break
						end
					end
					expect(endings).toBe(1)
					expect(state.Travelled).toBe(120)
				end
			)

			t.test("프레임 길이(1/60·1/20·0.1)가 달라도 직진 투사체의 끝 위치는 같다", function()
				local spec = specOf({ MaxRange = 333 })
				local ends = {}
				for _, dt in { 1 / 60, 1 / 20, 0.1 } do
					local state = Projectile.newState()
					for _ = 1, 1000 do
						local newState, _, to, ended = Projectile.advance(spec, state, dt, MAX_STEP)
						state = newState
						if ended ~= nil then
							table.insert(ends, to.x)
							break
						end
					end
				end
				expect(#ends).toBe(3)
				for _, x in ends do
					expect(near(x, 333, 1e-6)).toBe(true)
				end
			end)
		end
	)
end
