--!nonstrict
-- 6a단계 vehicle-logic: Logic/VehicleCheck 서버 속도·높이 점검(수평 거리 토큰 버킷). 계약: docs/stages/stage-6a.md §3.3·§9.2.
return function(t)
	local expect = t.expect
	local Check = t.load("shared/Logic/VehicleCheck")
	local Config = t.load("shared/Config/Vehicle")
	local Drive = t.load("shared/Logic/VehicleDrive")
	local TableUtil = t.load("shared/Util/TableUtil")

	-- 시험용 고정 표: 한도 = MaxSpeed × 1.5, 예산 상한 = 한도 × 2 초
	local CFG = { SpeedTolerance = 1.5, StallAllowanceSeconds = 2, ViolationTicks = 3, MaxHeightAboveGround = 60 }
	local TOP = 40 -- studs/초 → 한도 60, 상한 120
	local LIMIT, CAP = TOP * CFG.SpeedTolerance, TOP * CFG.SpeedTolerance * CFG.StallAllowanceSeconds

	local function pos(x, y, z)
		return { x = x, y = y or 0, z = z or 0 }
	end
	local function run(check, x, now, extra)
		local input = { Position = pos(x, 0, 0), Now = now, MaxSpeed = TOP, BaseY = 0 }
		for key, value in extra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return Check.checkStep(CFG, check, input)
	end

	t.describe("newCheck", function()
		t.test("그 위치·시각에서 시작(위반 0, 예산 0)하고 입력 위치를 복사한다", function()
			local start = pos(1, 2, 3)
			local check = Check.newCheck(start, 50)
			expect(check).toEqual({ LastGood = { x = 1, y = 2, z = 3 }, LastGoodAt = 50, Violations = 0, Budget = 0 })
			start.x = 99
			expect(check.LastGood.x).toBe(1)
		end)
	end)

	t.describe("정상 주행은 위반이 아니다", function()
		t.test("최고 속도로 달리면 매 점검 통과, 기준(LastGood)이 따라간다", function()
			local check = Check.newCheck(pos(0), 0)
			for tick = 1, 40 do
				local verdict
				check, verdict = run(check, tick * TOP * 0.5, tick * 0.5)
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(0)
				expect(verdict.Speed).toBeNear(TOP, 1e-9)
			end
			expect(check.LastGood.x).toBeNear(40 * TOP * 0.5, 1e-9)
			expect(check.LastGoodAt).toBe(20)
		end)

		t.test(
			"한도(최고 속도 × SpeedTolerance)까지는 위반이 아니고 조금만 넘어도 위반",
			function()
				local check = Check.newCheck(pos(0), 0)
				local _, atLimit = run(check, LIMIT * 0.5, 0.5)
				expect(atLimit.Stop).toBe(false)
				expect(atLimit.Violations).toBe(0)
				local _, over = run(check, LIMIT * 0.5 + 0.01, 0.5)
				expect(over.Violations).toBe(1)
			end
		)

		t.test(
			"남은 예산이 쌓인다: 얌전히 달린 뒤 한 번에 조금 더 가도 받아 준다(상한까지)",
			function()
				local check = Check.newCheck(pos(0), 0)
				check = run(check, 0, 1) -- 제자리 1 초: 예산 = 한도 × 1
				local _, burst = run(check, 100, 2) -- 한도 × 1 + 예산 = 120(상한) 까지 허용
				expect(burst.Stop).toBe(false)
				expect(burst.Violations).toBe(0)
			end
		)
	end)

	t.describe("속도 위반(연속 ViolationTicks 번 → Speed)", function()
		t.test(
			"순간 이동은 연속 3 번째 점검에서 Stop(Speed), 마지막 정상 위치로 되돌린다",
			function()
				local check = Check.newCheck(pos(5, 1, 7), 0)
				local verdict
				check, verdict = run(check, 5 + 500, 0.5, { Position = pos(505, 1, 7) })
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(1)
				check, verdict = run(check, 0, 1, { Position = pos(505, 1, 7) })
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(2)
				check, verdict = run(check, 0, 1.5, { Position = pos(505, 1, 7) })
				expect(verdict.Stop).toBe(true)
				expect(verdict.Reason).toBe(Check.Reason.Speed)
				expect(verdict.Violations).toBe(3)
				expect(verdict.ReturnTo).toEqual({ x = 5, y = 1, z = 7 })
			end
		)

		t.test(
			"위반 중에도 기준(LastGood·LastGoodAt·Budget)은 그대로 — 순간 이동이 사라지지 않는다",
			function()
				local check = Check.newCheck(pos(0), 0)
				local after = run(check, 1000, 0.5)
				expect(after.LastGood).toEqual({ x = 0, y = 0, z = 0 })
				expect(after.LastGoodAt).toBe(0)
				expect(after.Violations).toBe(1)
				expect(after.Budget).toBe(0)
				-- 기준이 그대로라 같은 위치를 계속 재면 계속 위반(경과 시간이 늘어도 상한 이상은 못 간다)
				local verdict
				after, verdict = run(after, 1000, 100)
				expect(verdict.Violations).toBe(2)
				after, verdict = run(after, 1000, 200)
				expect(verdict.Stop).toBe(true)
			end
		)

		t.test(
			"2 배속 부정 주행도 연속 3 번 안에 잡힌다(예산은 시간이 지나도 상한을 못 넘는다)",
			function()
				local check = Check.newCheck(pos(0), 0)
				local stopped = 0
				for tick = 1, 6 do
					local verdict
					check, verdict = run(check, tick * TOP * 2 * 0.5, tick * 0.5)
					if verdict.Stop then
						stopped = tick
						break
					end
				end
				expect(stopped).toBe(3)
			end
		)

		t.test(
			"예산 상한: 오래 가만히 있어도 한 번에 한도 × StallAllowanceSeconds 를 넘게는 못 간다",
			function()
				local check = Check.newCheck(pos(0), 0)
				local _, okJump = run(check, CAP, 1000)
				expect(okJump.Violations).toBe(0)
				local _, badJump = run(check, CAP + 0.01, 1000)
				expect(badJump.Violations).toBe(1)
			end
		)

		t.test("연속이 끊기면 위반 횟수가 리셋된다(정상 점검 한 번)", function()
			local check = Check.newCheck(pos(0), 0)
			local verdict
			check, verdict = run(check, 300, 0.5)
			expect(verdict.Violations).toBe(1)
			check, verdict = run(check, 300, 1)
			expect(verdict.Violations).toBe(2)
			check, verdict = run(check, 10, 1.5) -- 기준 근처로 돌아옴(예산 안)
			expect(verdict.Violations).toBe(0)
			expect(verdict.Stop).toBe(false)
			expect(check.Violations).toBe(0)
			expect(check.LastGood.x).toBe(10)
			check, verdict = run(check, 400, 2)
			expect(verdict.Violations).toBe(1)
		end)

		t.test("속도 한도는 MaxSpeed(= VehicleDrive.topSpeed × SpeedScale)에 비례한다", function()
			local check = Check.newCheck(pos(0), 0)
			local _, normal = run(check, 100, 1)
			expect(normal.Violations).toBe(1)
			local _, boosted = run(check, 100, 1, { MaxSpeed = TOP * 2 }) -- SpeedScale 2 개조 차량
			expect(boosted.Violations).toBe(0)
		end)

		t.test(
			"낙하·점프 같은 수직 이동만으로는 속도 위반이 아니다(수평 거리만 잰다)",
			function()
				local check = Check.newCheck(pos(0, 50, 0), 0)
				local verdict
				check, verdict = run(check, 0, 0.5, { Position = pos(0, 0, 0) })
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(0)
				expect(verdict.Speed).toBe(0)
				check, verdict = run(check, 0, 1, { Position = pos(0, -900, 0) })
				expect(verdict.Violations).toBe(0)
				expect(verdict.Height).toBe(-900)
			end
		)

		t.test("수평 거리는 x·z 의 유클리드(대각선 이동)", function()
			local check = Check.newCheck(pos(0), 0)
			local dist = LIMIT * 0.5 -- 한도 딱 맞는 거리
			local _, diagonal = run(check, 0, 0.5, { Position = pos(dist * 0.6, 0, dist * 0.8) })
			expect(diagonal.Violations).toBe(0)
			local _, over = run(check, 0, 0.5, { Position = pos(dist * 0.6 + 0.02, 0, dist * 0.8 + 0.02) })
			expect(over.Violations).toBe(1)
		end)
	end)

	t.describe("높이 점검(Height, 즉시)", function()
		t.test("지면 위 높이 > MaxHeightAboveGround 이면 즉시 Stop(Height), 경계(==)는 통과", function()
			local check = Check.newCheck(pos(0), 0)
			local _, edge = run(check, 0, 0.5, { Position = pos(0, 60, 0), BaseY = 0 })
			expect(edge.Stop).toBe(false)
			local _, high = run(check, 0, 0.5, { Position = pos(0, 60.01, 0), BaseY = 0 })
			expect(high.Stop).toBe(true)
			expect(high.Reason).toBe(Check.Reason.Height)
			expect(high.Height).toBeNear(60.01, 1e-9)
			expect(high.ReturnTo).toEqual({ x = 0, y = 0, z = 0 })
		end)

		t.test("높이는 BaseY(지면) 기준이다 · BaseY 가 없으면 이 검사를 건너뛴다", function()
			local check = Check.newCheck(pos(0, 300, 0), 0)
			local _, ground = run(check, 0, 0.5, { Position = pos(0, 330, 0), BaseY = 300 })
			expect(ground.Stop).toBe(false)
			expect(ground.Height).toBe(30)
			local _, unknown = run(check, 0, 0.5, { Position = pos(0, 9999, 0), BaseY = "<nil>" })
			expect(unknown.Stop).toBe(false)
			expect(unknown.Height).toBeNil()
		end)

		t.test("높이 위반은 속도 위반 횟수를 기다리지 않는다(한 번에 Stop)", function()
			local check = Check.newCheck(pos(0), 0)
			local _, verdict = run(check, 0, 0.5, { Position = pos(0, 500, 0) })
			expect(verdict.Stop).toBe(true)
			expect(verdict.Reason).toBe("Height")
		end)
	end)

	t.describe("비정상 입력", function()
		t.test("위치가 유한하지 않으면 즉시 Stop(Invalid), 어떤 축이든", function()
			local check = Check.newCheck(pos(1, 2, 3), 0)
			local bads = { pos(0 / 0, 0, 0), pos(0, math.huge, 0), pos(0, 0, -math.huge) }
			for _, bad in bads do
				local _, verdict = run(check, 0, 1, { Position = bad })
				expect(verdict.Stop).toBe(true)
				expect(verdict.Reason).toBe(Check.Reason.Invalid)
				expect(verdict.ReturnTo).toEqual({ x = 1, y = 2, z = 3 })
			end
		end)

		t.test("Invalid 는 경과 시간 검사보다 먼저다(같은 시각이어도 잡는다)", function()
			local check = Check.newCheck(pos(0), 5)
			local _, verdict = run(check, 0, 5, { Position = pos(0 / 0, 0, 0) })
			expect(verdict.Stop).toBe(true)
		end)

		t.test(
			"경과 시간이 0 이하이면(같은 시각·시계가 거꾸로) 아무것도 하지 않는다",
			function()
				local check = Check.newCheck(pos(0), 10)
				for _, now in { 10, 9 } do
					local after, verdict = run(check, 5000, now, { Position = pos(5000, 999, 0) })
					expect(verdict.Stop).toBe(false)
					expect(after).toEqual(check)
					expect(after).never.toBe(check)
				end
			end
		)

		t.test("MaxSpeed 가 유한한 양수가 아니거나 설정 키가 없으면 설정 오류", function()
			local check = Check.newCheck(pos(0), 0)
			for _, bad in { 0, -5, 0 / 0, math.huge } do
				expect(function()
					run(check, 1, 1, { MaxSpeed = bad })
				end).toThrow("MaxSpeed")
			end
			for _, key in { "SpeedTolerance", "StallAllowanceSeconds", "ViolationTicks", "MaxHeightAboveGround" } do
				local broken = TableUtil.deepCopy(CFG)
				broken[key] = nil
				expect(function()
					Check.checkStep(broken, check, { Position = pos(1), Now = 1, MaxSpeed = TOP, BaseY = 0 })
				end).toThrow(key)
			end
		end)

		t.test("입력·상태를 바꾸지 않고 새 상태를 돌려준다", function()
			local check = Check.newCheck(pos(0), 0)
			local snapshot = TableUtil.deepCopy(check)
			local input = { Position = pos(10), Now = 1, MaxSpeed = TOP, BaseY = 0 }
			local inputSnapshot = TableUtil.deepCopy(input)
			local after = Check.checkStep(CFG, check, input)
			expect(check).toEqual(snapshot)
			expect(input).toEqual(inputSnapshot)
			expect(after).never.toBe(check)
		end)
	end)

	t.describe("실제 Config(Vehicle.Check) + 주행 표", function()
		t.test(
			"지상 차량이 최고 속도로 달리면 점검이 걸리지 않는다(4종, 후진 포함 topSpeed 기준)",
			function()
				for _, id in { "Mil_Tank_T1", "Mil_MissileLauncher_T1", "Civ_Vehicle_1", "Civ_Vehicle_2" } do
					local drive = Config.Stats[id].Drive
					local top = Drive.topSpeed(drive, 1)
					local check = Check.newCheck(pos(0), 0)
					local step = Config.Check.CheckInterval
					for tick = 1, 60 do
						local verdict
						check, verdict = Check.checkStep(
							Config.Check,
							check,
							{ Position = pos(tick * step * top, 0, 0), Now = tick * step, MaxSpeed = top, BaseY = 0 }
						)
						expect(verdict.Stop).toBe(false)
					end
				end
			end
		)

		t.test("최고 속도의 2 배로 달리면 ViolationTicks 안에 Speed 로 멈춘다", function()
			local drive = Config.Stats.Civ_Vehicle_1.Drive
			local top = Drive.topSpeed(drive, 1)
			local check = Check.newCheck(pos(0), 0)
			local step = Config.Check.CheckInterval
			local stoppedAt
			for tick = 1, 40 do
				local verdict
				check, verdict = Check.checkStep(
					Config.Check,
					check,
					{ Position = pos(tick * step * top * 2, 0, 0), Now = tick * step, MaxSpeed = top, BaseY = 0 }
				)
				if verdict.Stop then
					stoppedAt = tick
					expect(verdict.Reason).toBe("Speed")
					break
				end
			end
			expect(stoppedAt).never.toBeNil()
		end)
	end)
end
