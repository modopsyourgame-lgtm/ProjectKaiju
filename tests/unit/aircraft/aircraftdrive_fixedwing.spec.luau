--!nonstrict
-- 6c단계 air-logic: Logic/AircraftDrive 전투기(FixedWing) 조종 규칙. 계약: docs/stages/stage-6c.md §3.1·§9.2, 결정 D-158~D-161.
-- 사양 연결: "지상 차량과 항공기는 기지에서 소환" 한 전투기를 PC·모바일 입력 3축으로 조종한다(서버 권한은 AircraftCheck·AircraftCrash 가 따로 점검).
-- 사양 문장 → 시험: 지상 활주 가속 · 이륙 속도 전 기수 못 듦 · 이륙 후 최저 비행 속도 아래로 안 내려감 · 추력 입력 없음 = 속도 유지 · 오른쪽 선회 = yaw 감소 · 기수 자동 수평
--   · 최고 고도에서 상승 불가 · scale 은 속도 종류 값에만 · 비정상 입력·dt <= 0 · 맵 가장자리에서 바깥 속도 0.
return function(t)
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local Aircraft = t.load("shared/Config/Aircraft")

	local CFG = Aircraft
	local STATS = Aircraft.Stats.Mil_Fighter_T1
	local MODEL = "FixedWing"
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

	local function inputOf(throttle, steer, lift)
		return { Throttle = throttle or 0, Steer = steer or 0, Lift = lift or 0 }
	end

	-- 지상(지면 거리 0)·공중(지면에서 멀리) 문맥
	local function ground(extra)
		local context = { Clearance = 0, Altitude = 0, X = 0, Z = 0 }
		for key, value in extra or {} do
			context[key] = if value == "<nil>" then nil else value
		end
		return context
	end
	local function air(extra)
		local context = { Clearance = nil, Altitude = 200, X = 0, Z = 0 }
		for key, value in extra or {} do
			context[key] = if value == "<nil>" then nil else value
		end
		return context
	end

	local function steps(state, input, context, count, dt, scale)
		local output
		for _ = 1, count do
			state, output = AircraftDrive.step(CFG, MODEL, STATS, scale, state, input, context, dt or DT)
		end
		return state, output
	end

	t.describe("입력 정리·방향·시작 상태", function()
		t.test(
			"sanitizeInput: 비유한은 0, -1~1 로 자르고, 데드존 미만은 0, 새 표를 돌려준다",
			function()
				local raw = { Throttle = 0 / 0, Steer = 5, Lift = -0.04 }
				local clean = AircraftDrive.sanitizeInput(raw, 0.05)
				expect(clean).toEqual({ Throttle = 0, Steer = 1, Lift = 0 })
				expect(raw.Steer).toBe(5) -- 입력은 바뀌지 않는다
				expect(clean ~= raw).toBe(true)
				expect(AircraftDrive.sanitizeInput({ Throttle = -0.05, Steer = math.huge, Lift = -9 }, 0.05)).toEqual(
					{ Throttle = -0.05, Steer = 0, Lift = -1 } -- 경계값(= 데드존)은 살아남는다
				)
				expect(AircraftDrive.sanitizeInput(nil, 0.05)).toEqual({ Throttle = 0, Steer = 0, Lift = 0 })
				expect(AircraftDrive.sanitizeInput({ Throttle = 0.3 }, 0 / 0).Throttle).toBe(0.3) -- 데드존이 비유한이면 0 으로 본다
			end
		)

		t.test("forwardOf: yaw 0 = -Z, yaw 양수 = 왼쪽(-X), pitch 양수 = 위, 길이 1", function()
			local ahead = AircraftDrive.forwardOf(0, 0)
			expect(ahead.x).toBeNear(0, 1e-12)
			expect(ahead.y).toBeNear(0, 1e-12)
			expect(ahead.z).toBeNear(-1, 1e-12)
			expect(AircraftDrive.forwardOf(math.pi / 2, 0).x).toBeNear(-1, 1e-12)
			expect(AircraftDrive.forwardOf(0, rad(30)).y).toBeNear(0.5, 1e-12)
			local tilted = AircraftDrive.forwardOf(0.7, -0.4)
			expect(math.sqrt(tilted.x ^ 2 + tilted.y ^ 2 + tilted.z ^ 2)).toBeNear(1, 1e-12)
		end)

		t.test(
			"newState: 앉은 순간의 자세·속도가 시작 상태(Vy 0, 공중 아님), 알 수 없는 기종은 오류",
			function()
				expect(AircraftDrive.newState(MODEL, 1, 0.2, -0.1, 50)).toEqual({
					Speed = 50,
					Yaw = 1,
					Pitch = 0.2,
					Roll = -0.1,
					Vy = 0,
					Grounded = false,
				})
				expect(AircraftDrive.newState(MODEL, 0 / 0, 0, 0, math.huge).Speed).toBe(0)
				expect(function()
					AircraftDrive.newState("Hover", 0, 0, 0, 0)
				end).toThrow("FlightModel")
			end
		)
	end)

	t.describe("지상 활주", function()
		t.test(
			"지상은 속도 0 부터 추력 가속(Acceleration × 시간)하고 Grounded, 최고 속도를 못 넘는다",
			function()
				local state, output = steps(stateOf(), inputOf(1), ground(), 60)
				expect(output.Grounded).toBe(true)
				expect(state.Speed).toBeNear(STATS.Acceleration * 1, 1e-6)
				expect(output.Velocity.z).toBeNear(-state.Speed, 1e-6)
				expect(output.Velocity.y).toBe(0) -- 지면에 박히지 않는다
				local fast = steps(stateOf(), inputOf(1), ground(), 600)
				expect(fast.Speed).toBeLessThanOrEqual(STATS.MaxSpeed)
			end
		)

		t.test(
			"지상: 추력 없음 = GroundFriction 으로 서서히 서고, 후진 입력 = Brake 로 더 빨리 서며 0 아래로 안 간다",
			function()
				local rolling = stateOf({ Speed = 60 })
				local coasted = steps(rolling, inputOf(0), ground(), 30, 1 / 30)
				expect(coasted.Speed).toBeNear(60 - STATS.GroundFriction * 1, 1e-6)
				local braked = steps(rolling, inputOf(-1), ground(), 30, 1 / 30)
				expect(braked.Speed).toBeNear(math.max(0, 60 - STATS.Brake * 1), 1e-6)
				expect(braked.Speed).toBeLessThan(coasted.Speed)
				expect(steps(rolling, inputOf(-1), ground(), 300).Speed).toBe(0)
				expect(steps(stateOf(), inputOf(0), ground(), 30).Speed).toBe(0)
			end
		)

		t.test("이륙 속도 전에는 기수를 못 든다(Lift 를 눌러도 pitch 0·수직 속도 0)", function()
			local slow = stateOf({ Speed = STATS.TakeoffSpeed - 20 })
			local _, output = steps(slow, inputOf(0, 0, 1), ground(), 5)
			expect(output.Pitch).toBe(0)
			expect(output.Velocity.y).toBe(0)
			expect(output.Grounded).toBe(true)
			local pitched = stateOf({ Speed = STATS.TakeoffSpeed - 20, Pitch = 0.3 }) -- 이미 든 기수도 활주 중에는 0 으로
			local _, afterwards = AircraftDrive.step(CFG, MODEL, STATS, nil, pitched, inputOf(), ground(), DT)
			expect(afterwards.Pitch).toBe(0)
		end)

		t.test(
			"이륙 속도 이상에서 기수를 올리면 TakeoffPitchLimit 까지 오르고 떠오른다(다음 프레임은 공중)",
			function()
				local fast = stateOf({ Speed = STATS.TakeoffSpeed + 5 })
				local state, output = AircraftDrive.step(CFG, MODEL, STATS, nil, fast, inputOf(1, 0, 1), ground(), 1)
				expect(state.Pitch).toBeNear(rad(STATS.TakeoffPitchLimit), 1e-9) -- 한 번에 한도까지만
				expect(output.Grounded).toBe(true)
				expect(output.Velocity.y).toBeGreaterThan(0)
				local _, next = AircraftDrive.step(CFG, MODEL, STATS, nil, state, inputOf(1, 0, 1), ground(), DT)
				expect(next.Grounded).toBe(false) -- 이륙 속도 이상 + 기수 듦 → 지상 모드가 아니다
			end
		)

		t.test("이륙 속도 이상이어도 기수를 안 들면 활주 그대로(기수 0 유지)", function()
			local _, output = steps(stateOf({ Speed = STATS.TakeoffSpeed + 5 }), inputOf(1), ground(), 10)
			expect(output.Pitch).toBe(0)
			expect(output.Grounded).toBe(true)
		end)

		t.test(
			"지상 방향 전환은 속도에 비례: 정지 중엔 못 돌고, 이륙 속도 절반 이상이면 GroundTurnRate",
			function()
				local _, still = steps(stateOf(), inputOf(0, 1), ground(), 10)
				expect(still.Yaw).toBe(0)
				local _, half = AircraftDrive.step(
					CFG,
					MODEL,
					STATS,
					nil,
					stateOf({ Speed = STATS.TakeoffSpeed * 0.5 }),
					inputOf(0, 1),
					ground(),
					1
				)
				-- 속도가 마찰로 줄기 전의 값이 아니라 갱신 뒤 속도 기준이므로 최대치 이하
				expect(half.Yaw).toBeLessThan(0)
				expect(half.Yaw).toBeGreaterThanOrEqual(-rad(STATS.GroundTurnRate) - 1e-9)
				local _, quick = AircraftDrive.step(
					CFG,
					MODEL,
					STATS,
					nil,
					stateOf({ Speed = STATS.TakeoffSpeed }),
					inputOf(1, 1),
					ground(),
					1
				)
				expect(quick.Yaw).toBeNear(-rad(STATS.GroundTurnRate), 1e-9)
			end
		)

		t.test("지상에서는 기울임(roll)이 0 쪽으로 돌아온다", function()
			local state, output = steps(stateOf({ Roll = 0.5, Speed = 40 }), inputOf(0, 1), ground(), 120)
			expect(state.Roll).toBe(0)
			expect(output.Roll).toBe(0)
		end)

		t.test(
			"지상 판정: 지면 거리가 GroundContactHeight 이하(경계 포함)일 때만, 기수가 올라 있으면 공중",
			function()
				local fast = stateOf({ Speed = STATS.TakeoffSpeed + 5 })
				local function groundedAt(clearance, pitch)
					local state = stateOf({ Speed = fast.Speed, Pitch = pitch })
					local _, output =
						AircraftDrive.step(CFG, MODEL, STATS, nil, state, inputOf(), air({ Clearance = clearance }), DT)
					return output.Grounded
				end
				expect(groundedAt(STATS.GroundContactHeight, 0)).toBe(true)
				expect(groundedAt(STATS.GroundContactHeight + 0.01, 0)).toBe(false)
				expect(groundedAt(nil, 0)).toBe(false) -- 프로브 안에 지면이 없다 = 공중
				expect(groundedAt(0, rad(5))).toBe(false)
				expect(groundedAt(0, rad(-5))).toBe(true) -- 기수를 내린 채 접지는 지상
			end
		)
	end)

	t.describe("공중 비행", function()
		local function flying(speed, extra)
			local state = stateOf({ Speed = speed })
			for key, value in extra or {} do
				state[key] = value
			end
			return state
		end

		t.test("추력 입력이 없으면 속도를 유지한다(실속·자연 감속 없음)", function()
			local state, output = steps(flying(120), inputOf(0), air(), 600)
			expect(state.Speed).toBe(120)
			expect(output.Speed).toBe(120)
			expect(output.Grounded).toBe(false)
		end)

		t.test(
			"추력을 올리면 Acceleration 으로 최고 속도까지, 내리면 Deceleration 으로 줄어든다",
			function()
				local faster = steps(flying(100), inputOf(1), air(), 60)
				expect(faster.Speed).toBeNear(100 + STATS.Acceleration, 1e-6)
				expect(steps(flying(100), inputOf(1), air(), 6000).Speed).toBe(STATS.MaxSpeed)
				local slower = steps(flying(150), inputOf(-1), air(), 60)
				expect(slower.Speed).toBeNear(150 - STATS.Deceleration, 1e-6)
				local half = steps(flying(100), inputOf(0.5), air(), 60)
				expect(half.Speed).toBeNear(100 + STATS.Acceleration * 0.5, 1e-6)
			end
		)

		t.test(
			"공중에서는 최저 비행 속도 아래로 안 내려간다(후진 입력을 오래 눌러도)",
			function()
				local state = steps(flying(STATS.MinFlightSpeed + 10), inputOf(-1), air(), 6000)
				expect(state.Speed).toBe(STATS.MinFlightSpeed)
				local _, output = AircraftDrive.step(CFG, MODEL, STATS, nil, flying(5), inputOf(0), air(), DT)
				expect(output.Speed).toBe(STATS.MinFlightSpeed) -- 느리게 공중에 뜬 기체도 최저 속도로 끌어올린다
			end
		)

		t.test(
			"오른쪽 선회(Steer +1)는 yaw 를 줄여 오른쪽(+X)으로 돌고 오른쪽으로 기운다",
			function()
				local state, output = steps(flying(120), inputOf(0, 1), air(), 60)
				expect(state.Yaw).toBeNear(-rad(STATS.TurnRate) * 1, 1e-9)
				expect(output.Velocity.x).toBeGreaterThan(0)
				expect(state.Roll).toBeNear(rad(STATS.BankAngle), 1e-9) -- BankAngle 까지 RollRate 로 기운다
				local left = steps(flying(120), inputOf(0, -1), air(), 60)
				expect(left.Yaw).toBeNear(rad(STATS.TurnRate) * 1, 1e-9)
				expect(left.Roll).toBeNear(-rad(STATS.BankAngle), 1e-9)
			end
		)

		t.test(
			"Lift 가 기수를 올리고(PitchUpLimit)·내리며(PitchDownLimit) 속도 벡터가 기수를 따른다",
			function()
				local up, upOut = steps(flying(120), inputOf(0, 0, 1), air(), 30, 1 / 30)
				expect(up.Pitch).toBeNear(rad(STATS.PitchRate), 1e-9)
				expect(upOut.Velocity.y).toBeGreaterThan(0)
				expect(upOut.Speed).toBe(120)
				local ceiling = steps(flying(120), inputOf(0, 0, 1), air(), 600)
				expect(ceiling.Pitch).toBeNear(rad(STATS.PitchUpLimit), 1e-9)
				local diving, divingOut = steps(flying(120), inputOf(0, 0, -1), air(), 600)
				expect(diving.Pitch).toBeNear(-rad(STATS.PitchDownLimit), 1e-9)
				expect(divingOut.Velocity.y).toBeLessThan(0)
			end
		)

		t.test(
			"Lift 를 놓으면 기수가 AutoLevelRate 로 수평으로 돌아오고 지나치지 않는다",
			function()
				local nose = flying(120, { Pitch = rad(40) })
				local partly = steps(nose, inputOf(0), air(), 30, 1 / 30)
				expect(partly.Pitch).toBeNear(rad(40 - STATS.AutoLevelRate), 1e-9)
				expect(steps(nose, inputOf(0), air(), 600).Pitch).toBe(0)
				local dive = flying(120, { Pitch = -rad(40) })
				expect(steps(dive, inputOf(0), air(), 600).Pitch).toBe(0)
			end
		)

		t.test("최고 고도(MaxHeight)에서는 기수를 0 이상으로 못 올려 더 못 오른다", function()
			local atCeiling = air({ Altitude = CFG.Altitude.MaxHeight })
			local state, output = steps(flying(120), inputOf(0, 0, 1), atCeiling, 120)
			expect(state.Pitch).toBeLessThanOrEqual(0)
			expect(output.Velocity.y).toBeLessThanOrEqual(0)
			local raised = flying(120, { Pitch = rad(30) }) -- 이미 든 기수도 즉시 0 으로
			local _, forced = AircraftDrive.step(CFG, MODEL, STATS, nil, raised, inputOf(), atCeiling, DT)
			expect(forced.Pitch).toBeLessThanOrEqual(0)
			-- 한 칸 아래에서는 오른다, 고도를 모르면(nil) 제한 없음
			local below = steps(flying(120), inputOf(0, 0, 1), air({ Altitude = CFG.Altitude.MaxHeight - 1 }), 30)
			expect(below.Pitch).toBeGreaterThan(0)
			local unknown = steps(flying(120), inputOf(0, 0, 1), air({ Altitude = "<nil>" }), 30)
			expect(unknown.Pitch).toBeGreaterThan(0)
			-- 최고 고도에서도 내리는 것은 된다
			local dive = steps(flying(120), inputOf(0, 0, -1), atCeiling, 30)
			expect(dive.Pitch).toBeLessThan(0)
		end)

		t.test(
			"부드러운 천장: 남은 높이가 적을수록 허용 기수가 낮아지고(0 이상), 높은 기수는 PitchRate 의 배수 한도로 내려온다",
			function()
				local previous = math.huge
				local pitches = {}
				for _, remaining in { 1000, 400, 200, 100, 50, 10, 1 } do
					local altitude = CFG.Altitude.MaxHeight - remaining
					local state = steps(flying(120), inputOf(0, 0, 1), air({ Altitude = altitude }), 120)
					table.insert(pitches, state.Pitch)
					expect(state.Pitch).toBeGreaterThan(0) -- 천장 아래에서는 항상 오를 수 있다
					expect(state.Pitch).toBeLessThanOrEqual(previous + 1e-12) -- 천장에 가까울수록 단조 감소
					previous = state.Pitch
				end
				expect(pitches[1]).toBeNear(rad(STATS.PitchUpLimit), 1e-9) -- 멀리서는 제한 없음
				expect(pitches[#pitches]).toBeLessThan(pitches[1] / 2)
				-- 이미 높은 기수가 상한 위에 있으면 한 프레임에 꺾지 않고 PitchRate 의 2배 한도로 내려온다
				local steep = flying(120, { Pitch = rad(50) })
				local _, output = AircraftDrive.step(
					CFG,
					MODEL,
					STATS,
					nil,
					steep,
					inputOf(),
					air({ Altitude = CFG.Altitude.MaxHeight - 5 }),
					DT
				)
				expect(output.Pitch).toBeLessThan(rad(50))
				expect(output.Pitch).toBeGreaterThanOrEqual(rad(50) - 2 * rad(STATS.PitchRate) * DT - 1e-9)
			end
		)

		t.test(
			"출력 자세: Yaw·Pitch·Roll 은 갱신된 상태와 같고 Altitude 는 문맥 그대로",
			function()
				local state, output = steps(flying(120), inputOf(0, 0.5, 0.5), air({ Altitude = 321 }), 20)
				expect(output.Yaw).toBe(state.Yaw)
				expect(output.Pitch).toBe(state.Pitch)
				expect(output.Roll).toBe(state.Roll)
				expect(output.Altitude).toBe(321)
				local _, unknown =
					AircraftDrive.step(CFG, MODEL, STATS, nil, flying(120), inputOf(), air({ Altitude = "<nil>" }), DT)
				expect(unknown.Altitude).toBeNil()
			end
		)
	end)

	t.describe("scale(VehicleSpeedScale)·비정상 값·맵 가장자리", function()
		t.test(
			"scale 은 속도 종류 값(최고·최저·이륙)에만 곱하고 가속에는 곱하지 않는다",
			function()
				local fast = steps(stateOf({ Speed = 100 }), inputOf(1), air(), 6000, DT, 2)
				expect(fast.Speed).toBe(STATS.MaxSpeed * 2)
				local slow = steps(stateOf({ Speed = 100 }), inputOf(-1), air(), 6000, DT, 2)
				expect(slow.Speed).toBe(STATS.MinFlightSpeed * 2)
				local launched = steps(stateOf(), inputOf(1), ground(), 60, DT, 0.5)
				expect(launched.Speed).toBeNear(STATS.Acceleration, 1e-6) -- 가속은 scale 무관
				-- 이륙 속도도 scale 배: 반으로 줄면 기수 올림이 TakeoffSpeed × 0.5 부터
				local _, lifted = AircraftDrive.step(
					CFG,
					MODEL,
					STATS,
					0.5,
					stateOf({ Speed = STATS.TakeoffSpeed * 0.5 + 1 }),
					inputOf(1, 0, 1),
					ground(),
					DT
				)
				expect(lifted.Pitch).toBeGreaterThan(0)
				-- 유효하지 않은 scale(nil·0·음수·NaN)은 1
				for _, bad in { 0, -3, 0 / 0, math.huge } do
					expect(steps(stateOf({ Speed = 100 }), inputOf(1), air(), 6000, DT, bad).Speed).toBe(STATS.MaxSpeed)
				end
			end
		)

		t.test(
			"비정상 입력(NaN·무한·범위 밖)은 안전한 값으로 처리하고 상태는 항상 유한하다",
			function()
				local weird = { Throttle = 0 / 0, Steer = math.huge, Lift = -50 }
				local state, output = steps(stateOf({ Speed = 100 }), weird, air(), 120)
				local same, _ = steps(stateOf({ Speed = 100 }), inputOf(0, 0, -1), air(), 120)
				expect(state.Speed).toBe(100) -- Throttle NaN = 0
				expect(state.Pitch).toBe(same.Pitch)
				for _, value in
					{
						state.Speed,
						state.Yaw,
						state.Pitch,
						state.Roll,
						output.Velocity.x,
						output.Velocity.y,
						output.Velocity.z,
					}
				do
					expect(value == value and math.abs(value) < math.huge).toBe(true)
				end
				expect(function()
					AircraftDrive.step(CFG, MODEL, STATS, nil, stateOf(), nil, air(), DT)
				end).never.toThrow()
			end
		)

		t.test(
			"dt 가 0 이하이거나 비유한이면 상태는 그대로(복사본), 출력은 그 상태로 만든다",
			function()
				local start = stateOf({ Speed = 100, Yaw = 0.4, Pitch = 0.2, Roll = 0.1 })
				for _, dt in { 0, -1, 0 / 0, math.huge, -math.huge } do
					local state, output = AircraftDrive.step(CFG, MODEL, STATS, nil, start, inputOf(1, 1, 1), air(), dt)
					expect(state).toEqual({ Speed = 100, Yaw = 0.4, Pitch = 0.2, Roll = 0.1, Vy = 0, Grounded = false })
					expect(state ~= start).toBe(true)
					expect(output.Speed).toBe(100)
					expect(output.Yaw).toBe(0.4)
				end
				expect(start.Speed).toBe(100) -- 입력 상태는 바뀌지 않는다
			end
		)

		t.test(
			"설정 오류(키 없음·비유한·알 수 없는 기종)는 오류, step 은 입력 상태를 바꾸지 않는다",
			function()
				local broken = table.clone(STATS)
				broken.MinFlightSpeed = nil
				expect(function()
					AircraftDrive.step(CFG, MODEL, broken, nil, stateOf(), inputOf(), air(), DT)
				end).toThrow("MinFlightSpeed")
				expect(function()
					AircraftDrive.step(CFG, "Hover", STATS, nil, stateOf(), inputOf(), air(), DT)
				end).toThrow("FlightModel")
				local before = stateOf({ Speed = 90 })
				AircraftDrive.step(CFG, MODEL, STATS, nil, before, inputOf(1, 1, 1), air(), DT)
				expect(before.Speed).toBe(90)
				expect(before.Pitch).toBe(0)
			end
		)

		-- 월드 +X 로 날아가는 자세(yaw = -90도)
		local EAST = -math.pi / 2
		local EDGE = CFG.Bounds.EdgeMargin
		local HALF = 1000
		local function eastbound(x, extra)
			local state = stateOf({ Speed = 120, Yaw = EAST })
			local context = air({ X = x, Half = HALF })
			for key, value in extra or {} do
				context[key] = if value == "<nil>" then nil else value
			end
			local _, output = AircraftDrive.step(CFG, MODEL, STATS, nil, state, inputOf(), context, DT)
			return output
		end

		t.test(
			"맵 가장자리(EdgeMargin 안)에서는 바깥으로 향하는 수평 속도가 남은 거리에 따라 줄어 가장자리에서 0, 안쪽은 그대로",
			function()
				expect(eastbound(HALF - EDGE - 1).Velocity.x).toBeGreaterThan(100) -- 가장자리 밖: 그대로
				expect(eastbound(HALF - EDGE).Velocity.x).toBeGreaterThan(100) -- 안쪽 경계: 상한(sqrt(2·EdgeBrake·EdgeMargin))이 속도보다 커서 그대로
				expect(eastbound(HALF - 10).Velocity.x).toBeNear(math.sqrt(2 * CFG.Bounds.EdgeBrake * 10), 1e-9) -- 가까울수록 줄어든다
				expect(eastbound(HALF - 10).Velocity.x).toBeLessThan(eastbound(HALF - 50).Velocity.x)
				expect(eastbound(HALF).Velocity.x).toBe(0)
				expect(eastbound(HALF + 5).Velocity.x).toBe(0) -- 밖에서도 0
				local westward = stateOf({ Speed = 120, Yaw = -EAST })
				local _, back =
					AircraftDrive.step(CFG, MODEL, STATS, nil, westward, inputOf(), air({ X = HALF, Half = HALF }), DT)
				expect(back.Velocity.x).toBeLessThan(-100) -- 안쪽으로 향하는 성분은 그대로
				local _, west =
					AircraftDrive.step(CFG, MODEL, STATS, nil, westward, inputOf(), air({ X = -HALF, Half = HALF }), DT)
				expect(west.Velocity.x).toBe(0)
			end
		)

		t.test(
			"가장자리 처리는 x·z 를 따로 보고, 다른 성분·속도·상태는 건드리지 않는다",
			function()
				local northEast = stateOf({ Speed = 100, Yaw = -math.pi / 4 }) -- +X·-Z 로 비스듬히
				local state, output = AircraftDrive.step(
					CFG,
					MODEL,
					STATS,
					nil,
					northEast,
					inputOf(),
					air({ X = HALF, Z = 0, Half = HALF }),
					DT
				)
				expect(output.Velocity.x).toBe(0)
				expect(output.Velocity.z).toBeLessThan(-60) -- 평행 성분은 그대로
				expect(output.Speed).toBe(100)
				expect(state.Speed).toBe(100)
				local _, corner = AircraftDrive.step(
					CFG,
					MODEL,
					STATS,
					nil,
					stateOf({ Speed = 100, Yaw = math.pi * 0.75 }),
					inputOf(),
					air({ X = 0, Z = -HALF, Half = HALF }),
					DT
				) -- yaw 135도: 앞 = (-0.707, 0, +0.707)... 남쪽 향하므로 z 가 양(안쪽) — 그대로
				expect(corner.Velocity.z).toBeGreaterThan(60)
				local _, north = AircraftDrive.step(
					CFG,
					MODEL,
					STATS,
					nil,
					stateOf({ Speed = 100, Yaw = 0 }),
					inputOf(),
					air({ X = 0, Z = -HALF, Half = HALF }),
					DT
				)
				expect(north.Velocity.z).toBe(0)
				-- Half 가 없으면(nil) 경계가 없다
				expect(eastbound(1e6, { Half = "<nil>" }).Velocity.x).toBeGreaterThan(100)
			end
		)
	end)
end
