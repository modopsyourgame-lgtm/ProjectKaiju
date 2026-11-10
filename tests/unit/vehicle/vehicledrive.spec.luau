--!nonstrict
-- 6a단계 vehicle-logic: Logic/VehicleDrive 아케이드 주행(목표 속도·가속/감속/제동·조향 부호·제자리 회전·입력 정리·MoveDirection 분해). 계약: docs/stages/stage-6a.md §3.2·§9.2.
return function(t)
	local expect = t.expect
	local Drive = t.load("shared/Logic/VehicleDrive")
	local Config = t.load("shared/Config/Vehicle")
	local TableUtil = t.load("shared/Util/TableUtil")

	-- 시험용 고정 표(Config 를 조정해도 계산이 안 깨지게). 일반 차(PivotTurn = false)
	local CAR = {
		MaxSpeed = 40,
		ReverseRatio = 0.5,
		Acceleration = 20,
		Deceleration = 10,
		Brake = 40,
		TurnRate = 90,
		PivotTurn = false,
		MinTurnSpeed = 5,
		TurnSpeedFalloff = 0.5,
	}
	local TANK = TableUtil.deepCopy(CAR)
	TANK.PivotTurn = true

	local function stepFrom(drive, speed, throttle, steer, dt, scale)
		return Drive.step(drive, scale, { Speed = speed }, { Throttle = throttle, Steer = steer }, dt)
	end

	t.test("새 상태는 속도 0", function()
		expect(Drive.newState()).toEqual({ Speed = 0 })
	end)

	t.describe("목표 속도", function()
		t.test("전진 = MaxSpeed × 입력, 후진 = MaxSpeed × ReverseRatio × 입력, 입력 없음 = 0", function()
			local cases = { { 1, 40 }, { 0.5, 20 }, { -1, -20 }, { -0.5, -10 }, { 0, 0 } }
			for _, case in cases do
				local _, out = stepFrom(CAR, 0, case[1], 0, 0.1)
				expect(out.TargetSpeed).toBeNear(case[2], 1e-9)
			end
		end)

		t.test("속도 배율(VehicleSpeedScale)이 곱해진다 · 유한한 양수가 아니면 1", function()
			local _, scaled = stepFrom(CAR, 0, 1, 0, 0.1, 1.5)
			expect(scaled.TargetSpeed).toBeNear(60, 1e-9)
			local _, scaledReverse = stepFrom(CAR, 0, -1, 0, 0.1, 2)
			expect(scaledReverse.TargetSpeed).toBeNear(-40, 1e-9)
			for _, bad in { 0, -1, 0 / 0, math.huge, "x", false } do
				local _, out = stepFrom(CAR, 0, 1, 0, 0.1, bad)
				expect(out.TargetSpeed).toBeNear(40, 1e-9)
			end
			local _, none = stepFrom(CAR, 0, 1, 0, 0.1, nil)
			expect(none.TargetSpeed).toBeNear(40, 1e-9)
		end)
	end)

	t.describe("가속·자연 감속·제동", function()
		t.test("가속: 목표가 더 빠르면 Acceleration × dt 만큼 오른다", function()
			local state, out = stepFrom(CAR, 0, 1, 0, 0.1)
			expect(state.Speed).toBeNear(2, 1e-9)
			expect(out.Speed).toBeNear(2, 1e-9)
			local _, reverse = stepFrom(CAR, 0, -1, 0, 0.1)
			expect(reverse.Speed).toBeNear(-2, 1e-9)
		end)

		t.test("목표를 넘지 않는다(큰 dt 에도, 부분 입력에도)", function()
			expect(stepFrom(CAR, 39, 1, 0, 1).Speed).toBe(40)
			expect(stepFrom(CAR, 0, 0.5, 0, 100).Speed).toBe(20)
			expect(stepFrom(CAR, 0, -1, 0, 100).Speed).toBe(-20)
			expect(stepFrom(CAR, 40, 1, 0, 1).Speed).toBe(40)
		end)

		t.test(
			"입력이 없으면 Deceleration 으로 0 쪽으로 줄고 0 을 넘지 않는다(후진도)",
			function()
				expect(stepFrom(CAR, 20, 0, 0, 0.5).Speed).toBeNear(15, 1e-9)
				expect(stepFrom(CAR, 3, 0, 0, 1).Speed).toBe(0)
				expect(stepFrom(CAR, -20, 0, 0, 0.5).Speed).toBeNear(-15, 1e-9)
				expect(stepFrom(CAR, -3, 0, 0, 1).Speed).toBe(0)
			end
		)

		t.test("전진 중 후진 입력(부호 반대)은 Brake 로 줄고 목표까지 이어서 간다", function()
			expect(stepFrom(CAR, 20, -1, 0, 0.25).Speed).toBeNear(10, 1e-9) -- Brake 40 × 0.25
			expect(stepFrom(CAR, 5, -1, 0, 1).Speed).toBe(-20) -- 0 을 지나 목표(후진 최고)까지
			expect(stepFrom(CAR, -10, 1, 0, 0.25).Speed).toBeNear(0, 1e-9)
		end)

		t.test("같은 방향에서 목표가 현재보다 느리면 Deceleration(제동이 아니다)", function()
			expect(stepFrom(CAR, 40, 0.5, 0, 0.5).Speed).toBeNear(35, 1e-9)
			expect(stepFrom(CAR, -20, -0.5, 0, 0.5).Speed).toBeNear(-15, 1e-9)
		end)

		t.test("가속은 입력 크기와 무관하게 Acceleration, 최고 속도는 입력 비례", function()
			expect(stepFrom(CAR, 0, 0.25, 0, 0.1).Speed).toBeNear(2, 1e-9)
			expect(stepFrom(CAR, 9, 0.25, 0, 0.1).Speed).toBe(10) -- 목표(10)에서 멈춘다
			expect(stepFrom(CAR, 9.9, 0.25, 0, 1).Speed).toBe(10)
		end)

		t.test(
			"시간이 지나면 최고 속도에 닿고 넘지 않는다(실제 Config 의 지상 차량 4종)",
			function()
				for _, id in { "Mil_Tank_T1", "Mil_MissileLauncher_T1", "Civ_Vehicle_1", "Civ_Vehicle_2" } do
					local drive = Config.Stats[id].Drive
					local state = Drive.newState()
					local previous = 0
					for _ = 1, 60 * 20 do
						state = Drive.step(drive, 1, state, { Throttle = 1, Steer = 0 }, 1 / 60)
						expect(state.Speed).toBeLessThanOrEqual(drive.MaxSpeed)
						expect(state.Speed).toBeGreaterThanOrEqual(previous)
						previous = state.Speed
					end
					expect(state.Speed).toBe(drive.MaxSpeed)
					for _ = 1, 60 * 20 do
						state = Drive.step(drive, 1, state, { Throttle = -1, Steer = 0 }, 1 / 60)
						expect(state.Speed).toBeGreaterThanOrEqual(-drive.MaxSpeed * drive.ReverseRatio - 1e-9)
					end
					expect(state.Speed).toBeNear(-drive.MaxSpeed * drive.ReverseRatio, 1e-9)
				end
			end
		)
	end)

	t.describe("조향(부호: 오른쪽 입력 = 음수 YawRate, Roblox 는 양수가 왼쪽)", function()
		t.test("최고 속도에서 오른쪽 입력은 음수, 왼쪽 입력은 양수 각속도", function()
			local _, right = stepFrom(CAR, 40, 1, 1, 0.1)
			local _, left = stepFrom(CAR, 40, 1, -1, 0.1)
			-- 최고 속도: pivotFactor 1, falloff = 1 - 0.5 × 1
			expect(right.YawRate).toBeNear(-math.rad(90) * 0.5, 1e-9)
			expect(left.YawRate).toBeNear(math.rad(90) * 0.5, 1e-9)
		end)

		t.test("조향 입력이 없으면 각속도 0", function()
			expect(select(2, stepFrom(CAR, 40, 1, 0, 0.1)).YawRate).toBe(0)
			expect(select(2, stepFrom(TANK, 0, 0, 0, 0.1)).YawRate).toBe(0)
		end)

		t.test("일반 차는 정지 중 못 돌고 MinTurnSpeed 까지 속도에 비례해 돈다", function()
			expect(select(2, stepFrom(CAR, 0, 0, 1, 0.1)).YawRate).toBe(0)
			local halfSpeed = CAR.MinTurnSpeed / 2
			local _, slow = stepFrom(CAR, halfSpeed, 1, 1, 0) -- dt 0: 속도 그대로
			local falloff = 1 - CAR.TurnSpeedFalloff * halfSpeed / CAR.MaxSpeed
			expect(slow.YawRate).toBeNear(-math.rad(CAR.TurnRate) * 0.5 * falloff, 1e-9)
			local _, atMin = stepFrom(CAR, CAR.MinTurnSpeed, 1, 1, 0)
			local _, above = stepFrom(CAR, CAR.MinTurnSpeed * 3, 1, 1, 0)
			expect(math.abs(atMin.YawRate)).toBeGreaterThan(math.abs(slow.YawRate))
			expect(atMin.YawRate).toBeNear(-math.rad(CAR.TurnRate) * (1 - CAR.TurnSpeedFalloff * 5 / 40), 1e-9)
			expect(math.abs(above.YawRate)).toBeLessThan(math.abs(atMin.YawRate)) -- 고속 감쇠가 더 크다
		end)

		t.test("전차(PivotTurn)는 정지 중에도 제자리 회전한다", function()
			local _, right = stepFrom(TANK, 0, 0, 1, 0.1)
			local _, left = stepFrom(TANK, 0, 0, -1, 0.1)
			expect(right.YawRate).toBeNear(-math.rad(TANK.TurnRate), 1e-9)
			expect(left.YawRate).toBeNear(math.rad(TANK.TurnRate), 1e-9)
		end)

		t.test("고속 감쇠: 최고 속도에서 회전이 (1 - TurnSpeedFalloff) 배", function()
			local _, standing = stepFrom(TANK, 0, 0, 1, 0)
			local _, fast = stepFrom(TANK, 40, 1, 1, 0)
			expect(fast.YawRate).toBeNear(standing.YawRate * (1 - TANK.TurnSpeedFalloff), 1e-9)
			local noFalloff = TableUtil.deepCopy(TANK)
			noFalloff.TurnSpeedFalloff = 0
			local _, same = stepFrom(noFalloff, 40, 1, 1, 0)
			expect(same.YawRate).toBeNear(standing.YawRate, 1e-9)
		end)

		t.test(
			"속도 배율이 크면 같은 속도에서 감쇠가 덜하다(감쇠 기준 = MaxSpeed × scale)",
			function()
				local _, plain = stepFrom(TANK, 40, 1, 1, 0)
				local _, boosted = stepFrom(TANK, 40, 1, 1, 0, 2)
				expect(math.abs(boosted.YawRate)).toBeGreaterThan(math.abs(plain.YawRate))
				expect(boosted.YawRate).toBeNear(-math.rad(TANK.TurnRate) * (1 - TANK.TurnSpeedFalloff * 0.5), 1e-9)
			end
		)

		t.test("후진 중에는 조향이 뒤집힌다(차 방식: 오른쪽 입력 = 양수 각속도)", function()
			local _, reverseRight = stepFrom(CAR, -10, -1, 1, 0)
			local _, forwardRight = stepFrom(CAR, 10, 1, 1, 0)
			expect(reverseRight.YawRate).toBeGreaterThan(0)
			expect(forwardRight.YawRate).toBeLessThan(0)
			local _, tankReverse = stepFrom(TANK, -10, -1, 1, 0)
			expect(tankReverse.YawRate).toBeGreaterThan(0)
		end)

		t.test(
			"조향은 이번 걸음의 새 속도로 계산한다(입력 없이 멈추는 순간 일반 차는 더 못 돈다)",
			function()
				local _, out = stepFrom(CAR, 5, 0, 1, 1) -- 감속 10 × 1 → 0
				expect(out.Speed).toBe(0)
				expect(out.YawRate).toBe(0)
			end
		)
	end)

	t.describe("비정상 입력", function()
		t.test("dt 가 0 이하이거나 유한하지 않으면 속도는 그대로(각속도는 계산)", function()
			for _, dt in { 0, -1, 0 / 0, math.huge } do
				local state, out = stepFrom(TANK, 12, 1, 1, dt)
				expect(state.Speed).toBe(12)
				expect(out.Speed).toBe(12)
				expect(out.YawRate).never.toBe(0)
			end
		end)

		t.test("입력이 유한하지 않으면 0, 범위 밖이면 [-1, 1] 로 잘라 쓴다", function()
			local _, out = Drive.step(CAR, 1, { Speed = 0 }, { Throttle = 0 / 0, Steer = math.huge }, 0.1)
			expect(out.TargetSpeed).toBe(0)
			expect(out.YawRate).toBe(0)
			local _, big = Drive.step(TANK, 1, { Speed = 0 }, { Throttle = 7, Steer = -9 }, 0.1)
			expect(big.TargetSpeed).toBe(40)
			expect(big.YawRate).toBeNear(math.rad(90) * (1 - 0.5 * big.Speed / 40), 1e-9)
		end)

		t.test("상태 속도가 유한하지 않으면 0 으로 본다", function()
			expect(stepFrom(CAR, 0 / 0, 1, 0, 0.1).Speed).toBeNear(2, 1e-9)
		end)

		t.test("입력·상태·표를 바꾸지 않는다", function()
			local drive, state, input = TableUtil.deepCopy(CAR), { Speed = 7 }, { Throttle = 1, Steer = -1 }
			local snapshot = TableUtil.deepCopy({ drive, state, input })
			local newState = Drive.step(drive, 1.2, state, input, 0.1)
			expect({ drive, state, input }).toEqual(snapshot)
			expect(newState).never.toBe(state)
		end)

		t.test("설정 오류(키 없음·숫자 아님·PivotTurn 불리언 아님·MaxSpeed 0)는 error", function()
			for _, key in
				{
					"MaxSpeed",
					"ReverseRatio",
					"Acceleration",
					"Deceleration",
					"Brake",
					"TurnRate",
					"TurnSpeedFalloff",
					"PivotTurn",
					"MinTurnSpeed",
				}
			do
				local broken = TableUtil.deepCopy(CAR)
				broken[key] = nil
				expect(function()
					stepFrom(broken, 0, 1, 1, 0.1)
				end).toThrow(key)
			end
			local zero = TableUtil.deepCopy(CAR)
			zero.MaxSpeed = 0
			expect(function()
				stepFrom(zero, 0, 1, 0, 0.1)
			end).toThrow("MaxSpeed")
			local text = TableUtil.deepCopy(CAR)
			text.Acceleration = "20"
			expect(function()
				stepFrom(text, 0, 1, 0, 0.1)
			end).toThrow("Acceleration")
			-- 전차(PivotTurn)는 MinTurnSpeed 가 없어도 된다
			local noMin = TableUtil.deepCopy(TANK)
			noMin.MinTurnSpeed = nil
			expect(select(2, stepFrom(noMin, 0, 0, 1, 0.1)).YawRate).never.toBe(0)
		end)
	end)

	t.describe("sanitizeInput", function()
		t.test("유한하지 않거나 숫자가 아니면 0, [-1, 1] 로 자른다", function()
			expect({ Drive.sanitizeInput(5, -5, 0.05) }).toEqual({ 1, -1 })
			for _, bad in { 0 / 0, math.huge, -math.huge, "1", true, {} } do
				expect({ Drive.sanitizeInput(bad, bad, 0.05) }).toEqual({ 0, 0 })
			end
			expect({ Drive.sanitizeInput(nil, nil, 0.05) }).toEqual({ 0, 0 })
		end)

		t.test("절댓값이 deadzone 미만이면 0(경계는 유지), 두 축을 따로 본다", function()
			expect({ Drive.sanitizeInput(0.049, -0.049, 0.05) }).toEqual({ 0, 0 })
			expect({ Drive.sanitizeInput(0.05, -0.05, 0.05) }).toEqual({ 0.05, -0.05 })
			expect({ Drive.sanitizeInput(0.04, 0.5, 0.05) }).toEqual({ 0, 0.5 })
			expect({ Drive.sanitizeInput(0.001, -0.001, 0) }).toEqual({ 0.001, -0.001 })
			expect({ Drive.sanitizeInput(0.001, 0.2, 0 / 0) }).toEqual({ 0.001, 0.2 })
		end)
	end)

	t.describe("forwardSpeed·velocity", function()
		t.test(
			"forwardSpeed: 실제 수평 속도를 앞 방향에 투영한 부호 있는 값(길이는 정규화)",
			function()
				expect(Drive.forwardSpeed(0, -10, 0, -1)).toBeNear(10, 1e-9)
				expect(Drive.forwardSpeed(0, 10, 0, -1)).toBeNear(-10, 1e-9)
				expect(Drive.forwardSpeed(10, 0, 0, -1)).toBe(0)
				expect(Drive.forwardSpeed(0, -10, 0, -5)).toBeNear(10, 1e-9)
				expect(Drive.forwardSpeed(6, 8, 3, 4)).toBeNear(10, 1e-9)
			end
		)

		t.test("forwardSpeed: 앞 방향 길이가 0 이거나 유한하지 않으면 0", function()
			expect(Drive.forwardSpeed(5, 5, 0, 0)).toBe(0)
			expect(Drive.forwardSpeed(5, 5, 0 / 0, 1)).toBe(0)
			expect(Drive.forwardSpeed(5, 5, math.huge, 1)).toBe(0)
			expect(Drive.forwardSpeed(0 / 0, 5, 0, -1)).toBe(0)
		end)

		t.test(
			"velocity: 단위 앞 방향 × 속도 = { x, z }(후진은 반대), 방향 없음은 { 0, 0 }",
			function()
				expect(Drive.velocity(10, 0, -1)).toEqual({ x = 0, z = -10 })
				expect(Drive.velocity(-10, 0, -1)).toEqual({ x = 0, z = 10 })
				expect(Drive.velocity(10, 3, 4)).toEqual({ x = 6, z = 8 })
				expect(Drive.velocity(10, 0, 0)).toEqual({ x = 0, z = 0 })
				expect(Drive.velocity(0 / 0, 0, -1)).toEqual({ x = 0, z = 0 })
			end
		)

		t.test("velocity 와 forwardSpeed 는 서로 되돌린다", function()
			for _, look in { { 0, -1 }, { 1, 1 }, { -3, 0.5 } } do
				local v = Drive.velocity(-17.5, look[1], look[2])
				expect(Drive.forwardSpeed(v.x, v.z, look[1], look[2])).toBeNear(-17.5, 1e-9)
			end
		end)
	end)

	t.describe(
		"inputFromMove(카메라 방향과 무관한 분해: throttle = dot(move, forward), steer = dot(move, right))",
		function()
			local function near(actual, expected)
				expect(actual[1]).toBeNear(expected[1], 1e-9)
				expect(actual[2]).toBeNear(expected[2], 1e-9)
			end

			t.test(
				"앞이 -Z(Roblox 기본)일 때: -Z 이동 = 전진, +X 이동 = 오른쪽, +Z 이동 = 후진",
				function()
					near({ Drive.inputFromMove(0, -1, 0, -1) }, { 1, 0 })
					near({ Drive.inputFromMove(1, 0, 0, -1) }, { 0, 1 })
					near({ Drive.inputFromMove(-1, 0, 0, -1) }, { 0, -1 })
					near({ Drive.inputFromMove(0, 1, 0, -1) }, { -1, 0 })
				end
			)

			t.test("차가 다른 방향을 보면 그 방향 기준으로 분해한다", function()
				near({ Drive.inputFromMove(1, 0, 1, 0) }, { 1, 0 }) -- 차 앞 = +X: +X 이동은 전진
				near({ Drive.inputFromMove(0, 1, 1, 0) }, { 0, 1 }) -- 오른쪽 = +Z
				near({ Drive.inputFromMove(0, 1, 0, 1) }, { 1, 0 }) -- 차 앞 = +Z
				near({ Drive.inputFromMove(-1, 0, 0, 1) }, { 0, 1 }) -- 오른쪽 = -X
			end)

			t.test("이동 크기는 유지(스틱을 덜 밀면 덜 간다), 앞 방향은 정규화", function()
				near({ Drive.inputFromMove(0, -0.5, 0, -1) }, { 0.5, 0 })
				near({ Drive.inputFromMove(0, -1, 0, -9) }, { 1, 0 })
				near({ Drive.inputFromMove(0.6, -0.8, 0, -1) }, { 0.8, 0.6 })
			end)

			t.test("앞 방향이 없거나 값이 유한하지 않으면 (0, 0)", function()
				near({ Drive.inputFromMove(1, 1, 0, 0) }, { 0, 0 })
				near({ Drive.inputFromMove(0 / 0, 1, 0, -1) }, { 0, 0 })
				near({ Drive.inputFromMove(1, 1, math.huge, 0) }, { 0, 0 })
			end)
		end
	)

	t.describe("topSpeed(서버 속도 점검 기준)", function()
		t.test("전진·후진 중 더 큰 최고 속도 × scale", function()
			expect(Drive.topSpeed(CAR, 1)).toBe(40)
			expect(Drive.topSpeed(CAR, 1.5)).toBe(60)
			local backwards = TableUtil.deepCopy(CAR)
			backwards.ReverseRatio = 2
			expect(Drive.topSpeed(backwards, 1)).toBe(80)
		end)
		t.test("scale 이 유한한 양수가 아니면 1", function()
			for _, bad in { 0, -2, 0 / 0, math.huge, "2" } do
				expect(Drive.topSpeed(CAR, bad)).toBe(40)
			end
			expect(Drive.topSpeed(CAR, nil)).toBe(40)
		end)
		t.test("실제 Config: 지상 차량의 점검 기준 속도는 최고 속도", function()
			for _, id in { "Mil_Tank_T1", "Mil_MissileLauncher_T1", "Civ_Vehicle_1", "Civ_Vehicle_2" } do
				local drive = Config.Stats[id].Drive
				expect(Drive.topSpeed(drive, 1)).toBe(math.max(drive.MaxSpeed, drive.MaxSpeed * drive.ReverseRatio))
			end
		end)
	end)
end
