--!nonstrict
-- 7a단계 ship-logic: Logic/ShipDrive 의 항행 차단(진행 방향 탐침 1점). 계약: docs/stages/stage-7a.md §3.1·§9.2, 결정 D-174.
-- 사양 문장: "함선은 기준 미만 구간에 진입할 수 없다" — 클라이언트 쪽 1층: 진행 방향으로 (반길이 + ProbeMargin) 앞 점이 항행 불가이면 그 방향 속도를 0 으로 만든다(후진·선회는 허용).
return function(t)
	local expect = t.expect
	local ShipDrive = t.load("shared/Logic/ShipDrive")
	local Ship = t.load("shared/Config/Ship")

	local DT = 1 / 60
	local STATS = Ship.Stats.Mil_Destroyer_T1
	local HALF = 50
	local REACH = HALF + Ship.Nav.ProbeMargin
	local MIN_SPEED = Ship.Nav.ProbeMinSpeed

	-- 기록하는 탐침: 부른 점을 모으고 answer(x, z) 로 판정한다
	local function probe(answer)
		local calls = {}
		local function navigable(x, z)
			table.insert(calls, { x = x, z = z })
			return answer(x, z)
		end
		return navigable, calls
	end

	local function ctx(navigable, extra)
		local result = { X = 0, Z = 0, HalfLength = HALF, Navigable = navigable }
		for key, value in extra or {} do
			result[key] = value
		end
		return result
	end

	local function step(state, input, context, dt)
		return ShipDrive.step(Ship, STATS, 1, state, input, context, dt or DT)
	end

	-- 앞(-Z) 쪽만 막힌 바다: z <= -LIMIT 이면 항행 불가(탐침이 -REACH 에 닿으면 막힘)
	local function blockedAhead(_, z)
		return z > -REACH + 1
	end
	local function blockedBehind(_, z)
		return z < REACH - 1
	end
	local function blockedEverywhere()
		return false
	end

	t.describe("항행 불가 앞에서 전진 속도 0(해안·좁은 강 앞에서 멈춤)", function()
		t.test("탐침점이 항행 불가이면 전진 속도 0·Blocked = true(속도 벡터도 0)", function()
			local navigable = probe(blockedAhead)
			local state, output = step({ Speed = 30, Yaw = 0 }, { Throttle = 1, Steer = 0 }, ctx(navigable))
			expect(output.Blocked).toBe(true)
			expect(output.Speed).toBe(0)
			expect(state.Speed).toBe(0)
			expect(output.Velocity.x).toBe(0)
			expect(output.Velocity.z).toBe(0)
		end)

		t.test("탐침 거리 = 반길이 + ProbeMargin, 방향 = 새 방위의 앞(-sin, -cos)", function()
			local navigable, calls = probe(function()
				return true
			end)
			step({ Speed = 30, Yaw = 0 }, { Throttle = 1, Steer = 0 }, ctx(navigable, { X = 10, Z = 20 }))
			expect(#calls).toBe(1) -- 프레임당 탐침 1점
			expect(calls[1].x).toBeNear(10, 1e-9)
			expect(calls[1].z).toBeNear(20 - REACH, 1e-9)

			local turned, turnedCalls = probe(function()
				return true
			end)
			step({ Speed = 30, Yaw = math.pi / 2 }, { Throttle = 1, Steer = 0 }, ctx(turned, { X = 10, Z = 20 }))
			expect(turnedCalls[1].x).toBeNear(10 - REACH, 1e-9) -- yaw π/2 의 앞 = -X
			expect(turnedCalls[1].z).toBeNear(20, 1e-9)
		end)

		t.test("탐침은 조타를 반영한 새 방위를 쓴다", function()
			local navigable, calls = probe(function()
				return true
			end)
			local state = step({ Speed = 30, Yaw = 0 }, { Throttle = 1, Steer = -1 }, ctx(navigable), 0.5)
			expect(state.Yaw).toBeGreaterThan(0)
			expect(calls[1].x).toBeNear(-math.sin(state.Yaw) * REACH, 1e-9)
			expect(calls[1].z).toBeNear(-math.cos(state.Yaw) * REACH, 1e-9)
		end)

		t.test(
			"진행 방향(속도 부호)이 후진이면 뒤쪽 점을 본다 — 후진 중 뒤가 막히면 후진 속도 0",
			function()
				local navigable, calls = probe(blockedBehind)
				local _, output = step({ Speed = -10, Yaw = 0 }, { Throttle = -1, Steer = 0 }, ctx(navigable))
				expect(calls[1].z).toBeNear(REACH, 1e-9)
				expect(output.Blocked).toBe(true)
				expect(output.Speed).toBe(0)
			end
		)

		t.test(
			"후진은 허용: 앞만 막혔을 때 정지 중 후진 입력은 가속하고 막힘 경고도 없다",
			function()
				local navigable = probe(blockedAhead)
				local state = { Speed = 0, Yaw = 0 }
				local output
				for _ = 1, 60 do
					state, output = step(state, { Throttle = -1, Steer = 0 }, ctx(navigable))
				end
				expect(output.Blocked).toBe(false)
				expect(state.Speed).toBeLessThan(-1)
			end
		)

		t.test(
			"선회는 허용: 막혀도 조타로 방위가 계속 바뀐다(정지 중 제자리 선회로 빠져나온다)",
			function()
				local navigable = probe(blockedAhead)
				local state = { Speed = 0, Yaw = 0 }
				for _ = 1, 30 do
					state = step(state, { Throttle = 1, Steer = -1 }, ctx(navigable))
				end
				expect(state.Speed).toBe(0)
				expect(state.Yaw).toBeGreaterThan(0.05)
			end
		)

		t.test(
			"정지 중 막힌 쪽으로는 가속할 수 없다(오래 눌러도 속도 0·Blocked 유지)",
			function()
				local navigable = probe(blockedAhead)
				local state = { Speed = 0, Yaw = 0 }
				for _ = 1, 180 do
					local output
					state, output = step(state, { Throttle = 1, Steer = 0 }, ctx(navigable))
					expect(state.Speed).toBe(0)
					expect(output.Blocked).toBe(true)
				end
			end
		)

		t.test("막히지 않은 곳에서는 정상 가속하고 Blocked = false", function()
			local navigable = probe(function()
				return true
			end)
			local state, output = { Speed = 0, Yaw = 0 }, nil
			for _ = 1, 60 do
				state, output = step(state, { Throttle = 1, Steer = 0 }, ctx(navigable))
			end
			expect(output.Blocked).toBe(false)
			expect(state.Speed).toBeGreaterThan(5)
		end)

		t.test("진행 방향이 아닌 쪽이 막혀도 영향이 없다(전진 중 뒤가 막힘)", function()
			local navigable = probe(blockedBehind)
			local _, output = step({ Speed = 20, Yaw = 0 }, { Throttle = 1, Steer = 0 }, ctx(navigable))
			expect(output.Blocked).toBe(false)
			expect(output.Speed).toBeGreaterThan(20)
		end)

		t.test(
			"Navigable 이 nil(항행 마스크를 아직 못 받음)이면 막지 않고 Blocked = false",
			function()
				local state = { Speed = 0, Yaw = 0 }
				local output
				for _ = 1, 60 do
					state, output = step(state, { Throttle = 1, Steer = 0 }, ctx(nil))
				end
				expect(output.Blocked).toBe(false)
				expect(state.Speed).toBeGreaterThan(5)
			end
		)

		t.test(
			"좌표나 반길이가 비유한이면 탐침을 건너뛰고(막지 않음) 오류도 없다",
			function()
				local navigable, calls = probe(blockedEverywhere)
				for _, extra in { { X = 0 / 0 }, { Z = math.huge }, { HalfLength = 0 / 0 } } do
					local _, output = step({ Speed = 10, Yaw = 0 }, { Throttle = 1, Steer = 0 }, ctx(navigable, extra))
					expect(output.Blocked).toBe(false)
				end
				expect(#calls).toBe(0)
			end
		)

		t.test("탐침이 false 가 아닌 값(true)을 주면 막지 않는다", function()
			local navigable = probe(function()
				return true
			end)
			local _, output = step({ Speed = 10, Yaw = 0 }, { Throttle = 1, Steer = 0 }, ctx(navigable))
			expect(output.Blocked).toBe(false)
		end)
	end)

	t.describe(
		"진행 방향 판정: 속력 >= ProbeMinSpeed 면 속도 부호, 미만이면 입력(Throttle) 부호",
		function()
			t.test("정지 중 입력이 없으면 탐침을 부르지 않는다(Blocked = false)", function()
				local navigable, calls = probe(blockedEverywhere)
				local _, output = step({ Speed = 0, Yaw = 0 }, { Throttle = 0, Steer = 0 }, ctx(navigable))
				expect(#calls).toBe(0)
				expect(output.Blocked).toBe(false)
			end)

			t.test(
				"속력이 ProbeMinSpeed 미만이고 입력이 없으면 탐침 없음, 이상이면 속도 부호로 앞을 본다",
				function()
					local navigable, calls = probe(blockedEverywhere)
					-- 0.3 → 물 저항으로 0.2(< ProbeMinSpeed): 입력 없음 → 탐침 없음
					local _, slow = step(
						{ Speed = MIN_SPEED - 0.2, Yaw = 0 },
						{ Throttle = 0, Steer = 0 },
						ctx(navigable)
					)
					expect(#calls).toBe(0)
					expect(slow.Blocked).toBe(false)
					expect(slow.Speed).toBeGreaterThan(0)
					-- 충분히 빠르면 입력이 없어도 속도 부호(전진)로 앞을 보고 막히면 0
					local fast = probe(function()
						return false
					end)
					local _, quick = step({ Speed = MIN_SPEED + 5, Yaw = 0 }, { Throttle = 0, Steer = 0 }, ctx(fast))
					expect(quick.Blocked).toBe(true)
					expect(quick.Speed).toBe(0)
				end
			)

			t.test("느리게 후진 입력을 누르면 입력 부호(후진)로 뒤를 본다", function()
				local navigable, calls = probe(blockedBehind)
				local _, output = step({ Speed = 0, Yaw = 0 }, { Throttle = -1, Steer = 0 }, ctx(navigable))
				expect(calls[1].z).toBeNear(REACH, 1e-9)
				expect(output.Blocked).toBe(true)
				expect(output.Speed).toBe(0)
			end)

			t.test(
				"항행 불가에 막혔다 풀린 다음 프레임에는 다시 가속한다(상태가 갇히지 않는다)",
				function()
					local open = false
					local navigable = probe(function()
						return open
					end)
					local state = { Speed = 0, Yaw = 0 }
					for _ = 1, 10 do
						state = step(state, { Throttle = 1, Steer = 0 }, ctx(navigable))
					end
					expect(state.Speed).toBe(0)
					open = true
					local output
					state, output = step(state, { Throttle = 1, Steer = 0 }, ctx(navigable))
					expect(output.Blocked).toBe(false)
					expect(state.Speed).toBeGreaterThan(0)
				end
			)
		end
	)
end
