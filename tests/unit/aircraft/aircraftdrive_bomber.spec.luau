--!nonstrict
-- D-371·D-372 폭격기 조종 규칙(Logic/AircraftDrive: 문맥 Bomber = true + PC 키 입력 Bank 또는 터치 스틱 입력 StickBank). 설정은 Config.Aircraft.Bomber, PC 키는 전투기와 같다(Fighter.Keys).
-- Studio 측정(D 3초 → 놓기 → A 3초 → 놓기 → S 3초)에서 드러난 문제를 순수 규칙으로 고정한다: 폭격기는 계속 구르거나(롤 유지) 기운 채 S 로 기수가 내려가지 않는다.
-- 사양 문장 → 시험: A/D 를 오래 눌러도 45도 이하 · 놓으면 3초 안에 1도 미만 · 기운 채 W/S 가 없으면 목표 수직 속도 0·옆 성분 0 · D = 오른쪽 선회, A = 왼쪽 ·
--   W/S 를 놓으면 기수가 0 으로 · 시작 롤이 범위 밖이면 자른다 · 터치 스틱(StickBank)은 같은 규칙(스틱 좌우 = A/D, 수평 회전 없음) ·
--   지상·PC 좌석 대체 경로·전투기 키보드·터치 전투기 경로는 그대로.
return function(t)
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local Aircraft = t.load("shared/Config/Aircraft")

	local CFG = Aircraft
	local BOMBER = Aircraft.Bomber
	local STATS = Aircraft.Stats.Mil_Bomber_T1
	local MODEL = "FixedWing"
	local DT = 1 / 60
	local SPEED = 100 -- 시험 속도(최저 비행 속도와 최고 속도 사이, 1초 가속해도 최고 속도 아래)
	local MAX_BANK = math.rad(BOMBER.MaxBank)

	-- 키보드 입력(컨트롤러가 Fighter.Keys 로 만드는 축): Bank +1 = D, Lift +1 = S(기수 올림), Steer +1 = E, Throttle = Shift/Ctrl
	local function keys(o)
		o = o or {}
		return {
			Throttle = o.Throttle or 0,
			Steer = o.Steer or 0,
			Lift = o.Lift or 0,
			Bank = o.Bank or 0,
			Level = o.Level == true,
		}
	end

	local function air(extra)
		local ctx = { Clearance = nil, Altitude = 200, X = 0, Z = 0, Bomber = true }
		for key, value in extra or {} do
			ctx[key] = if value == "<nil>" then nil else value
		end
		return ctx
	end

	local function flying(extra)
		local state = AircraftDrive.newState(MODEL, 0, 0, 0, SPEED)
		for key, value in extra or {} do
			state[key] = value
		end
		return state
	end

	-- seconds 동안 같은 입력으로 돌린다. onStep(state, output) 는 매 걸음 뒤에 부른다.
	local function run(state, input, ctx, seconds, onStep)
		local output
		for _ = 1, math.floor(seconds / DT + 0.5) do
			state, output = AircraftDrive.step(CFG, MODEL, STATS, nil, state, input, ctx or air(), DT)
			if onStep then
				onStep(state, output)
			end
		end
		return state, output
	end

	-- yaw 의 오른쪽 수평 단위 벡터(forwardOf(yaw, 0) 를 오른쪽으로 90도)
	local function rightOf(yaw)
		return { x = math.cos(yaw), y = 0, z = -math.sin(yaw) }
	end

	t.describe("기울임(A/D)", function()
		t.test(
			"D·A 를 10초 눌러도 기울임은 MaxBank(45도)를 넘지 않고 그 값에서 멈춘다",
			function()
				expect(BOMBER.MaxBank).toBe(45)
				for _, bank in { 1, -1 } do
					local largest = 0
					local state = run(flying(), keys({ Bank = bank }), air(), 10, function(next)
						largest = math.max(largest, math.abs(next.Roll))
					end)
					expect(largest).toBeLessThanOrEqual(MAX_BANK + 1e-12)
					expect(state.Roll).toBeNear(bank * MAX_BANK, 1e-9)
				end
				-- RollRate 로 간다: 1초 뒤 RollRate 만큼
				local oneSecond = run(flying(), keys({ Bank = 1 }), air(), 1)
				expect(oneSecond.Roll).toBeNear(math.rad(BOMBER.RollRate), 1e-9)
			end
		)

		t.test(
			"A/D 를 놓으면 3초 안에 |roll| < 1도로 돌아오고 반대로 넘어가지 않는다(LevelRate)",
			function()
				for _, bank in { 1, -1 } do
					local banked = run(flying(), keys({ Bank = bank }), air(), 3)
					expect(banked.Roll).toBeNear(bank * MAX_BANK, 1e-9)
					local previous = math.abs(banked.Roll)
					local level = run(banked, keys(), air(), 3, function(next)
						expect(next.Roll * bank).toBeGreaterThanOrEqual(0) -- 지나쳐 반대로 기울지 않는다
						expect(math.abs(next.Roll)).toBeLessThanOrEqual(previous + 1e-12) -- 점점 줄어든다
						previous = math.abs(next.Roll)
					end)
					expect(math.abs(level.Roll)).toBeLessThan(math.rad(1))
				end
				expect(BOMBER.MaxBank / BOMBER.LevelRate).toBeLessThanOrEqual(3) -- 설정이 3초 수평 복귀를 지킨다
			end
		)

		t.test("Z(Level)는 A/D 를 누르고 있어도 수평 복귀가 앞선다", function()
			local banked = run(flying(), keys({ Bank = 1 }), air(), 3)
			local level = run(banked, keys({ Bank = 1, Level = true }), air(), 3)
			expect(math.abs(level.Roll)).toBeLessThan(math.rad(1))
		end)

		t.test(
			"시작 자세가 범위 밖이면(뒤집힘 등) 첫 걸음에 ±MaxBank 안으로 자른다",
			function()
				for _, start in { 150, -150, 200, -400, 720 + 60 } do
					local state = flying({ Roll = math.rad(start) })
					local next, output = AircraftDrive.step(CFG, MODEL, STATS, nil, state, keys(), air(), DT)
					expect(math.abs(next.Roll)).toBeLessThanOrEqual(MAX_BANK + 1e-12)
					expect(output.Roll).toBe(next.Roll)
				end
			end
		)
	end)

	t.describe("선회·고도", function()
		t.test(
			"D 는 오른쪽(+X)으로, A 는 왼쪽(-X)으로 돈다(오른쪽 선회 = yaw 감소, 전투기와 같은 부호)",
			function()
				local right, rightOut = run(flying(), keys({ Bank = 1 }), air(), 3)
				expect(right.Yaw).toBeLessThan(0)
				expect(rightOut.Velocity.x).toBeGreaterThan(0)
				local left, leftOut = run(flying(), keys({ Bank = -1 }), air(), 3)
				expect(left.Yaw).toBeGreaterThan(0)
				expect(leftOut.Velocity.x).toBeLessThan(0)
				expect(left.Yaw).toBeNear(-right.Yaw, 1e-9) -- 좌우 대칭
			end
		)

		t.test(
			"방위 회전은 기울임에 비례한다: MaxBank 에서 BankTurnRate, 절반 기울임에서 절반",
			function()
				local full = flying({ Roll = MAX_BANK })
				local afterFull = run(full, keys({ Bank = 1 }), air(), 1)
				expect(afterFull.Yaw).toBeNear(-math.rad(BOMBER.BankTurnRate), 1e-9)
				local half = flying({ Roll = MAX_BANK / 2 })
				local afterHalf = run(half, keys({ Bank = 0.5 }), air(), 1) -- 목표 = 절반 기울임(그대로 유지)
				expect(afterHalf.Roll).toBeNear(MAX_BANK / 2, 1e-12)
				expect(afterHalf.Yaw).toBeNear(-math.rad(BOMBER.BankTurnRate) / 2, 1e-9)
				local _, level = run(flying(), keys(), air(), 1) -- 기울임이 없으면 돌지 않는다
				expect(level.Yaw).toBe(0)
			end
		)

		t.test(
			"기운 채 W/S 가 없으면 목표 수직 속도는 0(고도 그대로)이고 옆 성분이 없다(속력도 그대로)",
			function()
				local height = 0
				for _, bank in { 1, -1 } do
					run(flying(), keys({ Bank = bank }), air(), 5, function(state, output)
						local velocity = output.Velocity
						expect(velocity.y).toBe(0)
						height += velocity.y * DT
						local right = rightOf(state.Yaw)
						expect(velocity.x * right.x + velocity.z * right.z).toBeNear(0, 1e-9) -- 기수 방향으로만 간다
						expect(math.sqrt(velocity.x ^ 2 + velocity.y ^ 2 + velocity.z ^ 2)).toBeNear(SPEED, 1e-9)
					end)
				end
				expect(height).toBe(0)
			end
		)

		t.test(
			"Q/E 수평 회전과 속도 규칙은 전투기 키보드와 같다(최저 비행 속도 아래로 안 내려간다)",
			function()
				local turned = run(flying(), keys({ Steer = 1 }), air(), 1)
				expect(turned.Yaw).toBeNear(-math.rad(STATS.TurnRate * CFG.Fighter.YawRateMultiplier), 1e-9)
				expect(turned.Roll).toBe(0) -- Q/E 는 기울이지 않는다
				local faster = run(flying(), keys({ Throttle = 1 }), air(), 1)
				expect(faster.Speed).toBeNear(SPEED + STATS.Acceleration, 1e-6)
				local slowest = run(flying(), keys({ Throttle = -1 }), air(), 60)
				expect(slowest.Speed).toBe(STATS.MinFlightSpeed)
			end
		)
	end)

	t.describe("기수(W/S)", function()
		t.test("W/S 는 기울임과 상관없이 기수만 바꾸고(PitchRate) 범위 안에 머문다", function()
			local banked = flying({ Roll = MAX_BANK })
			local climbing = run(banked, keys({ Bank = 1, Lift = 1 }), air(), 0.5)
			expect(climbing.Pitch).toBeNear(math.rad(BOMBER.PitchRate) * 0.5, 1e-9) -- cos(roll) 로 줄지 않는다
			local turning = run(banked, keys({ Bank = 1 }), air(), 0.5)
			expect(climbing.Yaw).toBeNear(turning.Yaw, 1e-12) -- S 가 선회를 더하지 않는다(기울임 선회만)
			expect(run(flying(), keys({ Lift = 1 }), air(), 10).Pitch).toBeNear(math.rad(BOMBER.PitchUpLimit), 1e-9)
			expect(run(flying(), keys({ Lift = -1 }), air(), 10).Pitch).toBeNear(-math.rad(BOMBER.PitchDownLimit), 1e-9)
			local _, output = run(flying(), keys({ Lift = 1 }), air(), 0.5)
			expect(output.Velocity.y).toBeGreaterThan(0) -- S = 기수 올림 = 상승
		end)

		t.test("W/S 를 놓으면 기수가 PitchLevelRate 로 0 으로 돌아온다(Z 도 같다)", function()
			for _, sign in { 1, -1 } do
				local raised = flying({ Pitch = sign * math.rad(BOMBER.PitchUpLimit) })
				local partly = run(raised, keys(), air(), 1)
				expect(partly.Pitch).toBeNear(sign * math.rad(BOMBER.PitchUpLimit - BOMBER.PitchLevelRate), 1e-9)
				expect(run(raised, keys(), air(), 5).Pitch).toBe(0)
				expect(run(raised, keys({ Lift = sign, Level = true }), air(), 5).Pitch).toBe(0)
			end
		end)

		t.test("최고 고도(MaxHeight)에서는 폭격기도 기수를 0 이상으로 못 올린다", function()
			local state, output = run(flying(), keys({ Lift = 1 }), air({ Altitude = CFG.Altitude.MaxHeight }), 2)
			expect(state.Pitch).toBeLessThanOrEqual(0)
			expect(output.Velocity.y).toBeLessThanOrEqual(0)
			local below = run(flying(), keys({ Lift = 1 }), air({ Altitude = CFG.Altitude.MaxHeight - 200 }), 1)
			expect(below.Pitch).toBeGreaterThan(0)
		end)
	end)

	t.describe(
		"Studio 측정 순서 재현(수평 5초 → D 3초 → 놓기 5초 → A 3초 → 놓기 5초 → S 3초)",
		function()
			t.test(
				"기울임 ≤ 45도, 놓은 뒤 3초 안에 수평, 기울임 구간의 고도 변화 0, S 구간만 상승",
				function()
					local state = flying()
					local height = 0
					local phases = {
						{ 5, keys() },
						{ 3, keys({ Bank = 1 }) },
						{ 5, keys() },
						{ 3, keys({ Bank = -1 }) },
						{ 5, keys() },
						{ 3, keys({ Lift = 1 }) },
					}
					for index, phase in phases do
						local elapsed = 0
						local before = height
						state = run(state, phase[2], air(), phase[1], function(next, output)
							elapsed += DT
							height += output.Velocity.y * DT
							expect(math.abs(next.Roll)).toBeLessThanOrEqual(MAX_BANK + 1e-12)
							if phase[2].Bank == 0 and phase[2].Lift == 0 and elapsed >= 3 - 1e-9 then
								expect(math.abs(next.Roll)).toBeLessThan(math.rad(1))
							end
						end)
						if index < #phases then
							expect(height).toBe(before) -- W/S 가 없는 구간은 고도가 그대로
						end
					end
					expect(height).toBeGreaterThan(0) -- 마지막 S 구간은 오른다
				end
			)
		end
	)

	t.describe("터치 스틱(StickBank)", function()
		-- 터치 입력(컨트롤러가 좌석 Steer/Throttle·기수 버튼으로 만드는 축): Steer = 스틱 좌우, Lift = 기수 올림/내림 버튼, StickBank = 터치 폭격기 표시
		local function stick(o)
			o = o or {}
			return { Throttle = o.Throttle or 0, Steer = o.Steer or 0, Lift = o.Lift or 0, StickBank = true }
		end

		local function same(a, b)
			expect(a.Speed).toBe(b.Speed)
			expect(a.Yaw).toBe(b.Yaw)
			expect(a.Pitch).toBe(b.Pitch)
			expect(a.Roll).toBe(b.Roll)
		end

		t.test(
			"공중에서 스틱 좌우는 같은 값의 A/D 와 자세·속도가 똑같다(밀기 정도만큼 기울고 Q/E 수평 회전은 없다)",
			function()
				for _, steer in { 1, -1, 0.5, -0.3, 0 } do
					for _, lift in { 1, 0, -1 } do
						for _, throttle in { 1, 0, -1 } do
							local touch, touchOut =
								run(flying(), stick({ Steer = steer, Lift = lift, Throttle = throttle }), air(), 2)
							local key, keyOut =
								run(flying(), keys({ Bank = steer, Lift = lift, Throttle = throttle }), air(), 2)
							same(touch, key)
							expect(touchOut.Velocity).toEqual(keyOut.Velocity)
						end
					end
				end
				-- 절반만 밀면 절반 기울어 절반 빠르기로 돈다
				local half = run(flying(), stick({ Steer = 0.5 }), air(), 3)
				expect(half.Roll).toBeNear(MAX_BANK / 2, 1e-9)
			end
		)

		t.test(
			"Studio 측정 순서를 스틱으로(수평 5초 → 오른쪽 3초 → 놓기 5초 → 왼쪽 3초 → 놓기 5초 → 기수 올림 3초): 기울임 ≤ 45도, 놓은 뒤 3초 안에 수평, 고도 그대로, 오른쪽·왼쪽 선회",
			function()
				local state = flying()
				local height = 0
				local phases = {
					{ 5, stick() },
					{ 3, stick({ Steer = 1 }) },
					{ 5, stick() },
					{ 3, stick({ Steer = -1 }) },
					{ 5, stick() },
					{ 3, stick({ Lift = 1 }) },
				}
				for index, phase in phases do
					local elapsed = 0
					local before, startYaw = height, state.Yaw
					state = run(state, phase[2], air(), phase[1], function(next, output)
						elapsed += DT
						height += output.Velocity.y * DT
						expect(math.abs(next.Roll)).toBeLessThanOrEqual(MAX_BANK + 1e-12)
						if phase[2].Steer == 0 and phase[2].Lift == 0 and elapsed >= 3 - 1e-9 then
							expect(math.abs(next.Roll)).toBeLessThan(math.rad(1))
						end
					end)
					if phase[2].Steer ~= 0 then
						expect(math.sign(state.Yaw - startYaw)).toBe(-phase[2].Steer) -- 오른쪽(+1) = yaw 감소 = 오른쪽 선회
					end
					if index < #phases then
						expect(height).toBe(before) -- 기수 버튼이 없는 구간은 고도가 그대로
					end
				end
				expect(height).toBeGreaterThan(0) -- 마지막 기수 올림 구간은 오른다
			end
		)

		t.test(
			"지상 활주에서는 아무 일도 하지 않는다: 스틱 좌우가 그대로 활주 방향이다(전투기 키 배율 없음 = 예전 터치와 같다)",
			function()
				local function taxi(input)
					-- 1.5초 가속해도 이륙 속도 아래(계속 지상)
					return run(
						AircraftDrive.newState(MODEL, 0, 0, 0, 0),
						input,
						air({ Clearance = 0, Altitude = 0 }),
						1.5
					)
				end
				local touch, touchOut = taxi(stick({ Throttle = 1, Steer = 1, Lift = 1 }))
				local seat, seatOut = taxi({ Throttle = 1, Steer = 1, Lift = 1 })
				same(touch, seat)
				expect(touchOut.Grounded).toBe(true)
				expect(touchOut.Velocity).toEqual(seatOut.Velocity)
				expect(touch.Yaw < 0).toBe(true) -- 오른쪽으로 방향을 바꿨다
				local keyTaxi = taxi(keys({ Throttle = 1, Steer = 1 })) -- PC Q/E 활주는 배율(YawRateMultiplier)로 느리다
				expect(math.abs(touch.Yaw)).toBeGreaterThan(math.abs(keyTaxi.Yaw))
			end
		)

		t.test(
			"Bomber 문맥이 없으면(터치 전투기) StickBank 는 무시되고 예전 규칙이다(Steer → BankAngle·TurnRate)",
			function()
				local fighterCtx = air({ Bomber = "<nil>" })
				local touch = run(flying(), stick({ Steer = 1, Lift = 1 }), fighterCtx, 2)
				same(touch, run(flying(), { Throttle = 0, Steer = 1, Lift = 1 }, fighterCtx, 2))
				expect(touch.Roll).toBeNear(math.rad(STATS.BankAngle), 1e-9)
				expect(touch.Yaw).toBeNear(-math.rad(STATS.TurnRate) * 2, 1e-9)
			end
		)

		t.test("PC 키(Bank)가 있으면 StickBank 는 무시된다", function()
			local both = keys({ Bank = 1, Steer = 1, Lift = 1 })
			both.StickBank = true
			same(run(flying(), both, air(), 2), run(flying(), keys({ Bank = 1, Steer = 1, Lift = 1 }), air(), 2))
		end)

		t.test(
			"sanitizeInput 은 StickBank 를 정확히 true 일 때만 남기고, 데드존 안의 스틱은 0(수평 복귀)이다",
			function()
				expect(AircraftDrive.sanitizeInput({ Steer = 0.5, StickBank = true }, 0).StickBank).toBe(true)
				for _, value in { false, 1, "true", {} } do
					expect(AircraftDrive.sanitizeInput({ Steer = 0.5, StickBank = value }, 0).StickBank).toBeNil()
				end
				expect(AircraftDrive.sanitizeInput({ Steer = 0.5 }, 0).StickBank).toBeNil()
				local cleaned = AircraftDrive.sanitizeInput(stick({ Steer = 0.04 }), 0.05)
				expect(cleaned.Steer).toBe(0)
				local banked = flying({ Roll = math.rad(10) })
				local next = AircraftDrive.step(CFG, MODEL, STATS, nil, banked, cleaned, air(), 0.1)
				expect(next.Roll).toBeNear(math.rad(10 - BOMBER.LevelRate * 0.1), 1e-12)
			end
		)
	end)

	t.describe("다른 경로는 그대로", function()
		local function same(a, b)
			expect(a.Speed).toBe(b.Speed)
			expect(a.Yaw).toBe(b.Yaw)
			expect(a.Pitch).toBe(b.Pitch)
			expect(a.Roll).toBe(b.Roll)
		end

		t.test("지상 활주는 Bomber 문맥과 상관없이 같다(같은 키보드 입력)", function()
			local function taxi(bomber)
				local state = AircraftDrive.newState(MODEL, 0, 0, math.rad(10), 0)
				local outputs = {}
				-- 가속(이륙 속도 아래) → 추력 없이 선회·기수 올림 입력(마찰로 느려져 계속 지상)
				for _, input in { keys({ Throttle = 1, Bank = 1 }), keys({ Steer = 1, Lift = 1, Bank = -1 }) } do
					local output
					state, output = run(state, input, air({ Clearance = 0, Altitude = 0, Bomber = bomber }), 1)
					table.insert(outputs, output)
				end
				return state, outputs
			end
			local plain, plainOut = taxi("<nil>")
			local bomber, bomberOut = taxi(true)
			same(bomber, plain)
			expect(bomberOut[2].Grounded).toBe(true)
			expect(bomberOut[2].Velocity).toEqual(plainOut[2].Velocity)
		end)

		t.test(
			"PC 좌석 대체 경로(Bank·StickBank 없음)는 Bomber 문맥이 있어도 기존 규칙(Steer → BankAngle)이다",
			function()
				local seatInput = { Throttle = 0, Steer = 1, Lift = 1 }
				local plain = run(flying(), seatInput, air({ Bomber = "<nil>" }), 2)
				local bomber = run(flying(), seatInput, air(), 2)
				same(bomber, plain)
				expect(bomber.Roll).toBeNear(math.rad(STATS.BankAngle), 1e-9) -- 45도 제한이 아니다
			end
		)

		t.test(
			"Bomber 문맥이 없으면 키보드 전투기 규칙: 계속 굴고 놓으면 각도를 유지한다",
			function()
				local fighterCtx = air({ Bomber = "<nil>" })
				local rolled = run(flying(), keys({ Bank = 1 }), fighterCtx, 1)
				expect(rolled.Roll).toBeNear(math.rad(STATS.RollRate), 1e-9) -- 150도: 45도에서 멈추지 않는다
				local held = run(rolled, keys(), fighterCtx, 2)
				expect(held.Roll).toBe(rolled.Roll)
				local falseCtx = air({ Bomber = false })
				same(
					run(flying(), keys({ Bank = 1, Lift = 1 }), falseCtx, 1),
					run(flying(), keys({ Bank = 1, Lift = 1 }), fighterCtx, 1)
				)
			end
		)

		t.test("설정 오류: cfg.Bomber 가 없거나 MaxBank 가 0 이하이면 오류", function()
			local missing = table.clone(CFG)
			missing.Bomber = nil
			expect(function()
				AircraftDrive.step(missing, MODEL, STATS, nil, flying(), keys({ Bank = 1 }), air(), DT)
			end).toThrow("MaxBank")
			local zero = table.clone(CFG)
			zero.Bomber = table.clone(CFG.Bomber)
			zero.Bomber.MaxBank = 0
			expect(function()
				AircraftDrive.step(zero, MODEL, STATS, nil, flying(), keys({ Bank = 1 }), air(), DT)
			end).toThrow("MaxBank")
		end)
	end)

	t.describe("설정 정합", function()
		t.test(
			"폭격기 기본 ID 는 키보드 경로(Fighter.Bases)에도 있고 각도는 90도 미만이다",
			function()
				for id in BOMBER.Bases do
					expect(CFG.Fighter.Bases[id]).toBe(true)
					expect(CFG.Stats[id]).never.toBeNil()
				end
				for _, key in { "MaxBank", "PitchUpLimit", "PitchDownLimit" } do
					expect(BOMBER[key] > 0 and BOMBER[key] < 90).toBe(true)
				end
				for _, key in
					{ "RollRate", "LevelRate", "BankTurnRate", "PitchRate", "PitchLevelRate", "AlignResponsiveness" }
				do
					expect(BOMBER[key] > 0).toBe(true)
				end
			end
		)

		t.test("폭격기 방향 변화는 서버 충돌 허용 변화량(dynamics.TurnRate) 안이다", function()
			for id in BOMBER.Bases do
				local stats = CFG.Stats[id]
				local limit = AircraftDrive.dynamics(MODEL, stats).TurnRate
				local yawRate = math.rad(BOMBER.BankTurnRate + stats.TurnRate * CFG.Fighter.YawRateMultiplier)
				local pitchRate = math.rad(BOMBER.PitchRate)
				expect(math.sqrt(yawRate ^ 2 + pitchRate ^ 2)).toBeLessThanOrEqual(limit)
			end
		end)
	end)
end
