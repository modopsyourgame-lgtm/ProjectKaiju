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

	-- D-377 2단계 높이 지형: 지면이 어디에나 GroundY 인 평지가 아니다(구릉 40~96·산지 150~270·봉우리 최대 약 375, 기지 평탄지 8~176, 다리 상판 약 127).
	-- 서버는 차량 자리의 받침 높이 함수(GroundAt)를 넘긴다. 평지 BaseY 로만 재면 산·언덕 위 정상 주행이 '공중에 뜸'으로 읽혀 강제 하차된다.
	t.describe("지면 높이 함수(GroundAt): 높이 지형 위의 지면 위 높이", function()
		-- x 를 따라 오르는 비탈: 높이 = x × 0.5 (x = 750 에서 375, 최고봉 규모)
		local function slope(x)
			return 20 + math.max(0, x) * 0.5
		end
		local function climb(extra)
			local check = Check.newCheck(pos(0, slope(0) + 2, 0), 0)
			local verdict
			for tick = 1, 40 do
				local x = tick * TOP * 0.5 -- 한도 안의 속도(수평)
				local input = { Position = pos(x, slope(x) + 2, 0), Now = tick * 0.5, MaxSpeed = TOP }
				for key, value in extra do
					input[key] = value
				end
				check, verdict = Check.checkStep(CFG, check, input)
				if verdict.Stop then
					return check, verdict, tick
				end
			end
			return check, verdict, nil
		end

		t.test(
			"산비탈을 한도 속도로 올라가도(지면 위 2 studs) 위반이 아니다 — 평지 BaseY 로 재면 같은 주행이 Height 로 멈춘다",
			function()
				local _, verdict, stoppedAt = climb({ GroundAt = slope, BaseY = 20 })
				expect(stoppedAt).toBeNil()
				expect(verdict.Stop).toBe(false)
				expect(verdict.Height).toBeNear(2, 1e-9)
				-- 같은 주행을 평지 기준(BaseY 만)으로 재면 높이가 60 을 넘는 시점에 Stop(Height) — GroundAt 이 필요한 이유
				local _, flat, flatStop = climb({ BaseY = 20 })
				expect(flat.Stop).toBe(true)
				expect(flat.Reason).toBe(Check.Reason.Height)
				expect(flatStop).never.toBeNil()
			end
		)

		t.test(
			"고지 위(지면 376)에서 지면 위 높이는 GroundAt 기준이다: 한도(60)까지 통과, 넘으면 즉시 Stop(Height)",
			function()
				local function ground()
					return 376
				end
				local check = Check.newCheck(pos(0, 376, 0), 0)
				local _, edge = Check.checkStep(
					CFG,
					check,
					{ Position = pos(0, 376 + 60, 0), Now = 0.5, MaxSpeed = TOP, GroundAt = ground }
				)
				expect(edge.Stop).toBe(false)
				expect(edge.Height).toBe(60)
				local _, airborne = Check.checkStep(
					CFG,
					check,
					{ Position = pos(0, 376 + 60.01, 0), Now = 0.5, MaxSpeed = TOP, GroundAt = ground }
				)
				expect(airborne.Stop).toBe(true)
				expect(airborne.Reason).toBe(Check.Reason.Height)
				expect(airborne.ReturnTo).toEqual({ x = 0, y = 376, z = 0 })
			end
		)

		t.test(
			"GroundAt 은 차량의 x·z 로 불린다(자리마다 다른 지면): 같은 높이도 낮은 골짜기 위에서는 위반",
			function()
				local function ground(x)
					if x < 100 then
						return 20 -- 평야
					end
					return 200 -- 고지 기지 평탄지
				end
				local check = Check.newCheck(pos(0, 22, 0), 0)
				local _, onPlain = Check.checkStep(
					CFG,
					check,
					{ Position = pos(50, 222, 0), Now = 0.5, MaxSpeed = TOP, GroundAt = ground }
				)
				expect(onPlain.Stop).toBe(true) -- 평야 위 202 높이는 공중
				expect(onPlain.Height).toBe(202)
				local _, onPlateau = Check.checkStep(
					CFG,
					check,
					{ Position = pos(120, 222, 0), Now = 0.5, MaxSpeed = TOP, GroundAt = ground }
				)
				expect(onPlateau.Stop).toBe(false) -- 고지 위 22 높이는 정상
				expect(onPlateau.Height).toBe(22)
			end
		)

		t.test(
			"다리 상판처럼 격자보다 높은 받침 위(127)도 정상이고, 다리 밖에서 같은 높이는 위반이다",
			function()
				local function ground(x)
					return if math.abs(x) <= 10 then 147 else 20 -- 폭 20 다리(상판 147) · 그 밖 지면 20
				end
				local check = Check.newCheck(pos(0, 149, 0), 0)
				local _, onBridge = Check.checkStep(
					CFG,
					check,
					{ Position = pos(5, 149, 0), Now = 0.5, MaxSpeed = TOP, GroundAt = ground }
				)
				expect(onBridge.Stop).toBe(false)
				expect(onBridge.Height).toBe(2)
				local _, offBridge = Check.checkStep(
					CFG,
					check,
					{ Position = pos(30, 149, 0), Now = 0.5, MaxSpeed = TOP, GroundAt = ground }
				)
				expect(offBridge.Stop).toBe(true)
				expect(offBridge.Reason).toBe(Check.Reason.Height)
			end
		)

		t.test(
			"GroundAt 이 우선이고, 모르면(nil·유한하지 않은 값) BaseY 로 되돌아간다",
			function()
				local check = Check.newCheck(pos(0, 100, 0), 0)
				local at = pos(0, 130, 0)
				local function reading(extra)
					local input = { Position = at, Now = 0.5, MaxSpeed = TOP }
					for key, value in extra do
						input[key] = value
					end
					local _, verdict = Check.checkStep(CFG, check, input)
					return verdict
				end
				-- BaseY 0 이면 130 은 공중, GroundAt 이 100 이라고 하면 30 이라 정상(GroundAt 우선)
				local prefer = reading({
					BaseY = 0,
					GroundAt = function()
						return 100
					end,
				})
				expect(prefer.Stop).toBe(false)
				expect(prefer.Height).toBe(30)
				-- GroundAt 이 nil·NaN·무한대를 주면 모르는 것: BaseY(0)로 잰다 → 공중
				for _, unknown in { "<nil>", 0 / 0, math.huge, -math.huge } do
					local verdict = reading({
						BaseY = 0,
						GroundAt = function()
							if unknown == "<nil>" then
								return nil
							end
							return unknown
						end,
					})
					expect(verdict.Stop).toBe(true)
					expect(verdict.Reason).toBe(Check.Reason.Height)
					expect(verdict.Height).toBe(130)
				end
				-- 둘 다 모르면 이 검사를 건너뛴다
				local none = reading({
					GroundAt = function()
						return nil
					end,
				})
				expect(none.Stop).toBe(false)
				expect(none.Height).toBeNil()
			end
		)

		t.test(
			"GroundAt 은 점검마다 현재 위치의 x·z 만 받는다(다른 값·표를 만들지 않는다)",
			function()
				local seen = {}
				local check = Check.newCheck(pos(7, 22, -9), 0)
				Check.checkStep(CFG, check, {
					Position = pos(7, 22, -9),
					Now = 0.5,
					MaxSpeed = TOP,
					GroundAt = function(...)
						table.insert(seen, { ... })
						return 20
					end,
				})
				expect(#seen).toBe(1)
				expect(seen[1]).toEqual({ 7, -9 })
			end
		)

		t.test(
			"경과 시간이 0 이하여도 Height 값은 GroundAt 으로 보고한다(판정은 안 한다)",
			function()
				local check = Check.newCheck(pos(0, 30, 0), 10)
				local after, verdict = Check.checkStep(CFG, check, {
					Position = pos(0, 500, 0),
					Now = 10,
					MaxSpeed = TOP,
					GroundAt = function()
						return 400
					end,
				})
				expect(verdict.Stop).toBe(false)
				expect(verdict.Height).toBe(100)
				expect(after).toEqual(check)
			end
		)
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
