--!nonstrict
-- 6c단계 air-logic: Logic/AircraftDrive 헬리콥터(Rotary) 조종 규칙 + maxSpeed3D·dynamics(서버 점검·충돌 한도의 기준). 계약: docs/stages/stage-6c.md §3.1·§9.2, 결정 D-158~D-161.
-- 사양 문장 → 시험: 입력 0 이면 정지·호버 · 전진/후진(ReverseRatio) · 수직 가감속(상승·하강 최고 속도 다름) · 지면에서 하강 불가 · 최고 고도 상승 불가 · 방위 회전 · 시각 자세(앞으로 가면 기수 숙임·선회 기울임)
--   · maxSpeed3D·dynamics.
return function(t)
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local Aircraft = t.load("shared/Config/Aircraft")

	local CFG = Aircraft
	local STATS = Aircraft.Stats.Mil_Heli_T1
	local FIGHTER = Aircraft.Stats.Mil_Fighter_T1
	local MODEL = "Rotary"
	local DT = 1 / 60

	local function rad(degrees)
		return math.rad(degrees)
	end

	local function stateOf(extra)
		local state = AircraftDrive.newState(MODEL, 0, 0, 0, 0)
		for key, value in extra or {} do
			state[key] = value
		end
		return state
	end

	local function inputOf(throttle, steer, lift, strafe)
		return { Throttle = throttle or 0, Steer = steer or 0, Lift = lift or 0, Strafe = strafe or 0 }
	end

	local function context(extra)
		local result = { Clearance = nil, Altitude = 100, X = 0, Z = 0 }
		for key, value in extra or {} do
			result[key] = if value == "<nil>" then nil else value
		end
		return result
	end
	local function onGround(extra)
		local result = context({ Clearance = 0, Altitude = 0 })
		for key, value in extra or {} do
			result[key] = value
		end
		return result
	end

	local function steps(state, input, ctx, count, dt, scale)
		local output
		for _ = 1, count do
			state, output = AircraftDrive.step(CFG, MODEL, STATS, scale, state, input, ctx, dt or DT)
		end
		return state, output
	end

	t.describe("수평 이동: 전진·후진·정지·호버", function()
		t.test("입력이 없으면 제자리에 선다(수평·수직 모두 0 으로 수렴) — 호버", function()
			local drifting = stateOf({ Speed = 60, Vy = 10 })
			local state, output = steps(drifting, inputOf(), context(), 600)
			expect(state.Speed).toBe(0)
			expect(state.Vy).toBe(0)
			expect(output.Velocity.x + 0).toBe(0)
			expect(output.Velocity.y).toBe(0)
			expect(output.Velocity.z + 0).toBe(0)
			expect(output.Speed).toBe(0)
			expect(output.Grounded).toBe(false)
		end)

		t.test(
			"전진은 Acceleration 으로 MaxSpeed 까지(앞 = -Z), 후진은 MaxSpeed × ReverseRatio 까지",
			function()
				local part = steps(stateOf(), inputOf(1), context(), 60)
				expect(part.Speed).toBeNear(STATS.Acceleration * 1, 1e-6)
				local fast, output = steps(stateOf(), inputOf(1), context(), 6000)
				expect(fast.Speed).toBe(STATS.MaxSpeed)
				expect(output.Velocity.z).toBeNear(-STATS.MaxSpeed, 1e-9)
				local back, backOut = steps(stateOf(), inputOf(-1), context(), 6000)
				expect(back.Speed).toBeNear(-STATS.MaxSpeed * STATS.ReverseRatio, 1e-9)
				expect(backOut.Velocity.z).toBeGreaterThan(0)
				local gentle = steps(stateOf(), inputOf(0.5), context(), 6000)
				expect(gentle.Speed).toBeNear(STATS.MaxSpeed * 0.5, 1e-9)
			end
		)

		t.test("가속은 Acceleration, 정지·감속·반대 방향은 Deceleration 으로 접근한다", function()
			local braking = steps(stateOf({ Speed = 60 }), inputOf(), context(), 30, 1 / 30)
			expect(braking.Speed).toBeNear(60 - STATS.Deceleration * 1, 1e-6)
			local reversing = steps(stateOf({ Speed = 60 }), inputOf(-1), context(), 30, 1 / 30)
			expect(reversing.Speed).toBeNear(60 - STATS.Deceleration * 1, 1e-6) -- 반대 방향 입력도 감속 가속도
			local easing = steps(stateOf({ Speed = 80 }), inputOf(0.5), context(), 30, 1 / 30)
			expect(easing.Speed).toBeNear(80 - STATS.Deceleration * 1, 1e-6) -- 목표보다 빠르면 감속
			local startingBack = steps(stateOf({ Speed = -10 }), inputOf(-1), context(), 15, 1 / 30)
			expect(startingBack.Speed).toBeNear(-10 - STATS.Acceleration * 0.5, 1e-6) -- 같은 방향이고 목표가 더 크면 가속
		end)

		t.test("한 걸음에 목표를 넘지 않는다(큰 dt 에서도)", function()
			local state = steps(stateOf(), inputOf(1), context(), 1, 100)
			expect(state.Speed).toBe(STATS.MaxSpeed)
			local backed = steps(stateOf({ Speed = 80 }), inputOf(), context(), 1, 100)
			expect(backed.Speed).toBe(0)
		end)
	end)

	t.describe("수직 이동: 상승·하강·지면·최고 고도", function()
		t.test(
			"상승 최고 속도(ClimbSpeed)와 하강 최고 속도(DescendSpeed)는 다르고 VerticalAcceleration 으로 접근한다",
			function()
				local rising = steps(stateOf(), inputOf(0, 0, 1), context(), 10, 1 / 30)
				expect(rising.Vy).toBeNear(STATS.VerticalAcceleration / 3, 1e-6)
				local climb, climbOut = steps(stateOf(), inputOf(0, 0, 1), context(), 6000)
				expect(climb.Vy).toBe(STATS.ClimbSpeed)
				expect(climbOut.Velocity.y).toBe(STATS.ClimbSpeed)
				local sink, sinkOut = steps(stateOf(), inputOf(0, 0, -1), context(), 6000)
				expect(sink.Vy).toBe(-STATS.DescendSpeed)
				expect(sinkOut.Velocity.y).toBe(-STATS.DescendSpeed)
				expect(STATS.ClimbSpeed).never.toBe(STATS.DescendSpeed)
				local half = steps(stateOf(), inputOf(0, 0, 0.5), context(), 6000)
				expect(half.Vy).toBeNear(STATS.ClimbSpeed * 0.5, 1e-9)
			end
		)

		t.test("Lift 를 놓으면 수직 속도가 0 으로 돌아와 그 높이에 머문다(호버)", function()
			local state = steps(stateOf({ Vy = STATS.ClimbSpeed }), inputOf(), context(), 600)
			expect(state.Vy).toBe(0)
		end)

		t.test(
			"지면(GroundContactHeight 이하, 경계 포함)에서는 하강 못 하고 Grounded, 위쪽 속도는 허용",
			function()
				local sinking = stateOf({ Vy = -STATS.DescendSpeed })
				local state, output =
					steps(sinking, inputOf(0, 0, -1), onGround({ Clearance = STATS.GroundContactHeight }), 60)
				expect(state.Vy).toBe(0)
				expect(output.Velocity.y).toBe(0)
				expect(output.Grounded).toBe(true)
				local airborne =
					steps(sinking, inputOf(0, 0, -1), onGround({ Clearance = STATS.GroundContactHeight + 0.01 }), 1)
				expect(airborne.Vy).toBeLessThan(0) -- 한 칸 위에서는 하강 중
				local _, taking =
					AircraftDrive.step(CFG, MODEL, STATS, nil, stateOf(), inputOf(0, 0, 1), onGround(), 0.1)
				expect(taking.Velocity.y).toBeGreaterThan(0) -- 지면에서 상승은 된다
				expect(taking.Grounded).toBe(false) -- 상승 입력 중에는 지상이 아니다
			end
		)

		t.test(
			"최고 고도(MaxHeight)에서는 상승 목표가 0 이하라 더 못 오르고, 아래에서는 오른다",
			function()
				local atCeiling = context({ Altitude = CFG.Altitude.MaxHeight })
				local state, output = steps(stateOf(), inputOf(0, 0, 1), atCeiling, 120)
				expect(state.Vy).toBeLessThanOrEqual(0)
				expect(output.Velocity.y).toBeLessThanOrEqual(0)
				local rising = stateOf({ Vy = STATS.ClimbSpeed })
				local settled = steps(rising, inputOf(0, 0, 1), atCeiling, 120)
				expect(settled.Vy).toBe(0) -- 이미 오르던 기체도 멈춘다
				local below = steps(stateOf(), inputOf(0, 0, 1), context({ Altitude = CFG.Altitude.MaxHeight - 1 }), 30)
				expect(below.Vy).toBeGreaterThan(0)
				local unknown = steps(stateOf(), inputOf(0, 0, 1), context({ Altitude = "<nil>" }), 30)
				expect(unknown.Vy).toBeGreaterThan(0) -- 고도를 모르면 제한 없음
				local dive = steps(stateOf(), inputOf(0, 0, -1), atCeiling, 30)
				expect(dive.Vy).toBeLessThan(0) -- 최고 고도에서도 내려가는 것은 된다
			end
		)

		t.test("HUD 대기 속도(Output.Speed) = hypot(수평 속도, 수직 속도)", function()
			local _, output = AircraftDrive.step(
				CFG,
				MODEL,
				STATS,
				nil,
				stateOf({ Speed = 30, Vy = 40 }),
				inputOf(1, 0, 1),
				context(),
				1e-9
			)
			expect(output.Speed).toBeNear(50, 1e-3)
		end)
	end)

	t.describe("방위 회전·시각 자세", function()
		t.test(
			"오른쪽 회전(Steer +1)은 yaw 를 줄이고(TurnRate) 위치와 상관없이 제자리에서도 돈다",
			function()
				local state = steps(stateOf(), inputOf(0, 1), context(), 60)
				expect(state.Yaw).toBeNear(-rad(STATS.TurnRate), 1e-9)
				expect(state.Speed).toBe(0) -- 제자리 회전
				local left = steps(stateOf(), inputOf(0, -1), context(), 60)
				expect(left.Yaw).toBeNear(rad(STATS.TurnRate), 1e-9)
			end
		)

		t.test("속도 벡터는 방위(yaw)를 따른다: 오른쪽으로 90도 돈 뒤 전진하면 +X", function()
			local state = stateOf({ Yaw = -math.pi / 2, Speed = 50 })
			local _, output = AircraftDrive.step(CFG, MODEL, STATS, nil, state, inputOf(1), context(), 1e-9)
			expect(output.Velocity.x).toBeNear(50, 1e-3)
			expect(output.Velocity.z).toBeNear(0, 1e-3)
		end)

		t.test(
			"시각 자세: 앞으로 갈수록 기수를 숙이고(TiltAngle) 후진이면 든다, 롤 입력은 BankAngle 만큼 기운다",
			function()
				local forward, output = steps(stateOf(), inputOf(1), context(), 600)
				expect(forward.Pitch).toBeNear(-rad(STATS.TiltAngle), 1e-9)
				expect(output.Pitch).toBe(forward.Pitch)
				local back = steps(stateOf(), inputOf(-1), context(), 600)
				expect(back.Pitch).toBeNear(rad(STATS.TiltAngle), 1e-9)
				local banked = steps(stateOf(), inputOf(0, 0, 0, 1), context(), 600)
				expect(banked.Roll).toBeNear(rad(STATS.BankAngle), 1e-9)
				local half = steps(stateOf({ Speed = STATS.MaxSpeed * 0.5 }), inputOf(0.5), context(), 600)
				expect(half.Pitch).toBeNear(-rad(STATS.TiltAngle) * 0.5, 1e-9)
			end
		)

		t.test(
			"시각 자세는 AttitudeRate 로 따라가고, 호버(입력 0)에서 수평으로 돌아온다",
			function()
				local partly = steps(stateOf(), inputOf(0, 0, 0, 1), context(), 30, 1 / 30)
				expect(partly.Roll).toBeNear(rad(math.min(STATS.AttitudeRate, STATS.BankAngle)), 1e-9)
				local level = steps(stateOf({ Pitch = -0.3, Roll = 0.2 }), inputOf(), context(), 600)
				expect(level.Pitch).toBe(0)
				expect(level.Roll).toBe(0)
			end
		)

		t.test(
			"지상에서는 자세가 0 쪽으로 돌아온다(전진해도 기수를 숙이지 않는다)",
			function()
				local state, output = steps(stateOf({ Pitch = -0.2, Roll = 0.2 }), inputOf(1, 1), onGround(), 600)
				expect(state.Pitch).toBe(0)
				expect(state.Roll).toBe(0)
				expect(output.Grounded).toBe(true)
				expect(output.Velocity.z).toBeLessThan(0) -- 지상 이동(택시)은 된다
			end
		)
	end)

	t.describe("scale·비정상 값·맵 가장자리", function()
		t.test(
			"scale 은 속도 종류 값(전진·상승·하강)에만 곱하고 가속에는 곱하지 않는다",
			function()
				expect(steps(stateOf(), inputOf(1), context(), 6000, DT, 2).Speed).toBe(STATS.MaxSpeed * 2)
				expect(steps(stateOf(), inputOf(0, 0, 1), context(), 6000, DT, 2).Vy).toBe(STATS.ClimbSpeed * 2)
				expect(steps(stateOf(), inputOf(0, 0, -1), context(), 6000, DT, 0.5).Vy).toBe(-STATS.DescendSpeed * 0.5)
				expect(steps(stateOf(), inputOf(1), context(), 60, DT, 0.5).Speed).toBeNear(STATS.Acceleration, 1e-6)
				for _, bad in { 0, -2, 0 / 0 } do
					expect(steps(stateOf(), inputOf(1), context(), 6000, DT, bad).Speed).toBe(STATS.MaxSpeed)
				end
			end
		)

		t.test("비정상 입력·dt <= 0·비유한 상태에도 유한한 결과(상태 그대로)", function()
			local start = stateOf({ Speed = 20, Vy = 5, Yaw = 0.3 })
			for _, dt in { 0, -0.5, 0 / 0, math.huge } do
				local state, output = AircraftDrive.step(CFG, MODEL, STATS, nil, start, inputOf(1, 1, 1), context(), dt)
				expect(state).toEqual({ Speed = 20, Yaw = 0.3, Pitch = 0, Roll = 0, Vy = 5, Grounded = false })
				expect(output.Velocity.y).toBe(5)
			end
			local weird = { Throttle = 0 / 0, Steer = -math.huge, Lift = 99 }
			local state = steps(stateOf(), weird, context(), 600)
			expect(state.Speed).toBe(0)
			expect(state.Vy).toBe(STATS.ClimbSpeed) -- Lift 99 → 1
			expect(state.Yaw).toBe(0) -- Steer 비유한 → 0
			local broken = stateOf({ Speed = 0 / 0, Vy = math.huge })
			local fixed = steps(broken, inputOf(), context(), 1)
			expect(fixed.Speed).toBe(0)
			expect(fixed.Vy).toBe(0)
		end)

		t.test(
			"맵 가장자리(EdgeMargin 안)에서 바깥으로 향하는 수평 속도는 남은 거리에 따라 줄어 가장자리에서 0, 수직 속도는 그대로",
			function()
				local HALF = 1000
				local edge = HALF - CFG.Bounds.EdgeMargin
				local function velocityAt(x, z, yaw)
					local state = stateOf({ Speed = 60, Yaw = yaw, Vy = 12 })
					local _, output = AircraftDrive.step(
						CFG,
						MODEL,
						STATS,
						nil,
						state,
						inputOf(1, 0, 1),
						context({ X = x, Z = z, Half = HALF }),
						1e-9
					)
					return output.Velocity
				end
				local east = -math.pi / 2
				local brake = CFG.Bounds.EdgeBrake
				expect(velocityAt(edge - 1, 0, east).x).toBeGreaterThan(50)
				expect(velocityAt(edge, 0, east).x).toBeGreaterThan(50) -- 안쪽 경계에서는 상한(sqrt(2·EdgeBrake·EdgeMargin))이 속도보다 커서 그대로
				expect(velocityAt(HALF - 10, 0, east).x).toBeNear(math.sqrt(2 * brake * 10), 1e-9) -- 가장자리에 가까울수록 상한이 줄어든다
				expect(velocityAt(HALF, 0, east).x).toBe(0) -- 가장자리에서는 0
				expect(velocityAt(HALF + 5, 0, east).x).toBe(0) -- 밖에서도 0
				expect(velocityAt(HALF - 10, 0, east).y).toBeGreaterThan(10) -- 수직은 그대로
				expect(velocityAt(-HALF, 0, -east).x).toBe(0)
				expect(velocityAt(-(HALF - 10), 0, -east).x).toBeNear(-math.sqrt(2 * brake * 10), 1e-9)
				expect(velocityAt(0, HALF, math.pi).z).toBe(0) -- +Z(남쪽) 바깥
				expect(velocityAt(0, HALF, 0).z).toBeLessThan(-50) -- 안쪽(-Z)은 그대로
			end
		)
	end)

	t.describe("maxSpeed3D·dynamics(서버 점검·충돌 한도의 기준)", function()
		t.test(
			"maxSpeed3D: 전투기 = MaxSpeed × scale, 헬기 = hypot(MaxSpeed, max(Climb, Descend)) × scale",
			function()
				expect(AircraftDrive.maxSpeed3D("FixedWing", FIGHTER, nil)).toBe(FIGHTER.MaxSpeed)
				expect(AircraftDrive.maxSpeed3D("FixedWing", FIGHTER, 2)).toBe(FIGHTER.MaxSpeed * 2)
				local vertical = math.max(STATS.ClimbSpeed, STATS.DescendSpeed)
				local expected = math.sqrt(STATS.MaxSpeed ^ 2 + vertical ^ 2)
				expect(AircraftDrive.maxSpeed3D(MODEL, STATS, nil)).toBeNear(expected, 1e-9)
				expect(AircraftDrive.maxSpeed3D(MODEL, STATS, 1.5)).toBeNear(expected * 1.5, 1e-9)
				expect(AircraftDrive.maxSpeed3D(MODEL, STATS, 0 / 0)).toBeNear(expected, 1e-9) -- 비정상 scale = 1
				expect(function()
					AircraftDrive.maxSpeed3D("Hover", STATS, nil)
				end).toThrow("FlightModel")
			end
		)

		t.test(
			"maxSpeed3D 는 실제 비행의 최고 3차원 속력 이상이다(점검이 정상 비행을 위반으로 보지 않게)",
			function()
				local state, output = steps(stateOf(), inputOf(1, 0, 1), context(), 6000)
				local speed = math.sqrt(output.Velocity.x ^ 2 + output.Velocity.y ^ 2 + output.Velocity.z ^ 2)
				expect(speed).toBeLessThanOrEqual(AircraftDrive.maxSpeed3D(MODEL, STATS, nil) + 1e-9)
				expect(state.Speed).toBe(STATS.MaxSpeed)
			end
		)

		t.test(
			"dynamics: 전투기 = (max(Brake, Deceleration, GroundFriction), rad(max(PitchRate, TurnRate)))",
			function()
				local dynamics = AircraftDrive.dynamics("FixedWing", FIGHTER, 3) -- scale 은 곱하지 않는다
				expect(dynamics.MaxDecel).toBe(math.max(FIGHTER.Brake, FIGHTER.Deceleration, FIGHTER.GroundFriction))
				expect(dynamics.TurnRate).toBeNear(rad(math.max(FIGHTER.PitchRate, FIGHTER.TurnRate)), 1e-12)
				expect(AircraftDrive.dynamics("FixedWing", FIGHTER, nil)).toEqual(dynamics)
			end
		)

		t.test(
			"dynamics: 헬기 = (max(Deceleration, VerticalAcceleration), rad(TurnRate)), 알 수 없는 기종은 오류",
			function()
				local dynamics = AircraftDrive.dynamics(MODEL, STATS, nil)
				expect(dynamics.MaxDecel).toBe(math.max(STATS.Deceleration, STATS.VerticalAcceleration))
				expect(dynamics.TurnRate).toBeNear(rad(STATS.TurnRate), 1e-12)
				expect(function()
					AircraftDrive.dynamics("Hover", STATS, nil)
				end).toThrow("FlightModel")
				expect(function()
					AircraftDrive.dynamics(MODEL, FIGHTER, nil) -- 전투기 표로 헬기 한도를 구하면 키가 없다
				end).toThrow("stats")
			end
		)
	end)
end
