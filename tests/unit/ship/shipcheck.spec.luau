--!nonstrict
-- 7a단계 ship-logic: Logic/ShipCheck(서버 함선 점검: 수평 속도 예산·수면 높이 대역·항행 불가 연속·비유한). 계약: docs/stages/stage-7a.md §3.2·§9.2, 결정 D-174·D-176·D-180.
-- 사양 문장: "서버 권한 ... 클라이언트 요청은 전부 서버에서 검증"(조종은 클라이언트 물리라 서버는 위치로 판정) · "함선은 기준 미만 구간에 진입할 수 없다"(서버 2층: 선체 중심이 항행 불가인 틱이 연속이면 강제 정지).
return function(t)
	local expect = t.expect
	local ShipCheck = t.load("shared/Logic/ShipCheck")
	local ShipDrive = t.load("shared/Logic/ShipDrive")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Ship = t.load("shared/Config/Ship")
	local Aircraft = t.load("shared/Config/Aircraft")

	local CHECK = Ship.Check
	local TICK = Aircraft.Check.CheckInterval -- 공용 점검 주기(D-180)
	local SPEED = ShipDrive.maxSpeed(Ship.Stats.Mil_Destroyer_T1, 1)
	local SURFACE = 3
	local ORIGIN = { x = 0, y = SURFACE, z = 0 }

	local function vec(x, y, z)
		return { x = x, y = y, z = z }
	end

	local function fresh(position)
		return ShipCheck.newCheck(position or ORIGIN, 0)
	end

	-- 점검 한 번. extra 의 "<nil>" 은 필드를 없앤다
	local function step(check, position, now, extra)
		local input = { Position = position, Now = now, MaxSpeed = SPEED, SurfaceY = SURFACE, Navigable = true }
		for key, value in extra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return ShipCheck.checkStep(Ship, check, input)
	end

	-- 같은 속도(studs/초)로 count 틱 직진. 멈추면(Stop) 거기서 끝낸다
	local function sail(check, speed, count, extra)
		local now = check.LastGoodAt
		local position = check.LastGood
		local verdict
		for _ = 1, count do
			now += TICK
			position = vec(position.x + speed * TICK, position.y, position.z)
			check, verdict = step(check, position, now, extra)
			if verdict.Stop then
				break
			end
		end
		return check, verdict
	end

	t.describe("newCheck", function()
		t.test("마지막 정상 위치·시각을 복사해 시작하고 위반·항행 틱·예산은 0", function()
			local position = vec(1, 2, 3)
			local check = ShipCheck.newCheck(position, 7)
			expect(check).toEqual({ LastGood = vec(1, 2, 3), LastGoodAt = 7, Violations = 0, NavTicks = 0, Budget = 0 })
			position.x = 99
			expect(check.LastGood.x).toBe(1) -- 복사본
		end)
	end)

	t.describe("정상 항해와 수평 속도 예산", function()
		t.test(
			"최고 속도로 오래 항해해도 위반이 없고 마지막 정상 위치가 따라간다",
			function()
				local check, verdict = sail(fresh(), SPEED, 80)
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(0)
				expect(verdict.NavTicks).toBe(0)
				expect(check.LastGood.x).toBeNear(SPEED * TICK * 80, 1e-6)
				expect(verdict.Speed).toBeNear(SPEED, 1e-6)
			end
		)

		t.test("한도(MaxSpeed × SpeedTolerance) 이내의 빠른 항해도 위반이 아니다", function()
			local _, verdict = sail(fresh(), SPEED * CHECK.SpeedTolerance * 0.99, 80)
			expect(verdict.Stop).toBe(false)
		end)

		t.test(
			"한도를 넘는 속도가 연속 ViolationTicks 번이면 Stop(Speed), 마지막 정상 위치로 되돌린다",
			function()
				local check = fresh()
				local fast = SPEED * CHECK.SpeedTolerance * 3
				local verdict
				for tick = 1, 60 do
					local position = vec(fast * TICK * tick, SURFACE, 0)
					check, verdict = step(check, position, TICK * tick)
					if verdict.Stop then
						break
					end
				end
				expect(verdict.Stop).toBe(true)
				expect(verdict.Reason).toBe("Speed")
				expect(verdict.Violations).toBeGreaterThanOrEqual(CHECK.ViolationTicks)
				expect(verdict.ReturnTo.x).toBeLessThan(fast * TICK * CHECK.ViolationTicks)
				expect(verdict.Speed).toBeGreaterThan(SPEED * CHECK.SpeedTolerance)
			end
		)

		t.test(
			"순간 이동은 예산(한도 × StallAllowanceSeconds)을 넘으면 연속 위반으로 잡힌다",
			function()
				local check = fresh()
				local far = SPEED * CHECK.SpeedTolerance * CHECK.StallAllowanceSeconds * 2
				local verdict
				for tick = 1, CHECK.ViolationTicks do
					check, verdict = step(check, vec(far, SURFACE, 0), TICK * tick)
					expect(verdict.Violations).toBe(tick)
					expect(verdict.Stop).toBe(tick >= CHECK.ViolationTicks)
				end
				expect(verdict.Reason).toBe("Speed")
				expect(verdict.ReturnTo).toEqual(vec(0, SURFACE, 0))
			end
		)

		t.test(
			"위반 중에는 마지막 정상 위치·시각·예산 기준이 바뀌지 않는다(순간 이동이 사라지지 않는다)",
			function()
				local check = fresh()
				local far = SPEED * CHECK.SpeedTolerance * CHECK.StallAllowanceSeconds * 2
				local after, verdict = step(check, vec(far, SURFACE, 0), TICK)
				expect(verdict.Stop).toBe(false)
				expect(after.LastGood).toEqual(check.LastGood)
				expect(after.LastGoodAt).toBe(check.LastGoodAt)
				expect(after.Budget).toBe(check.Budget)
				expect(after.Violations).toBe(1)
			end
		)

		t.test("한 번 위반하고 정상으로 돌아오면 위반 횟수가 0 으로 돌아간다", function()
			local check = fresh()
			local far = SPEED * CHECK.SpeedTolerance * CHECK.StallAllowanceSeconds * 2
			local verdict
			check, verdict = step(check, vec(far, SURFACE, 0), TICK)
			expect(verdict.Violations).toBe(1)
			check, verdict = step(check, vec(1, SURFACE, 0), TICK * 2)
			expect(verdict.Violations).toBe(0)
			expect(verdict.Stop).toBe(false)
		end)

		t.test(
			"지연 몰림 면제: 정지(네트워크 멈춤)가 StallAllowanceSeconds 안이면 몰려 와도 위반이 아니다",
			function()
				local check = fresh()
				local stall = CHECK.StallAllowanceSeconds * 0.9
				-- 멈춰 있다가(위치 그대로) 한꺼번에 따라붙는다: 예산 = 한도 × 경과 시간 이내
				local position = vec(SPEED * stall, SURFACE, 0)
				local _, verdict = step(check, position, stall)
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(0)
			end
		)

		t.test("수직 이동은 수평 속도 예산에 들어가지 않는다(수면 대역 안에서)", function()
			local check = fresh()
			local _, verdict = step(check, vec(0, SURFACE + CHECK.WaterBand.Above * 0.9, 0), TICK)
			expect(verdict.Stop).toBe(false)
			expect(verdict.Violations).toBe(0)
		end)

		t.test(
			"MaxSpeed 의 SpeedScale: 느려진 배(scale 0.25)는 같은 이동이 위반, 빨라진 배(scale 2)는 정상",
			function()
				local distance = SPEED * CHECK.SpeedTolerance * TICK * 1.5
				local slow = ShipDrive.maxSpeed(Ship.Stats.Mil_Destroyer_T1, 0.25)
				local fast = ShipDrive.maxSpeed(Ship.Stats.Mil_Destroyer_T1, 2)
				local _, slowVerdict = step(fresh(), vec(distance, SURFACE, 0), TICK, { MaxSpeed = slow })
				local _, fastVerdict = step(fresh(), vec(distance, SURFACE, 0), TICK, { MaxSpeed = fast })
				expect(slowVerdict.Violations).toBe(1)
				expect(fastVerdict.Violations).toBe(0)
			end
		)

		t.test("경과 시간이 0 이하(시계 역행·같은 시각)이면 아무것도 하지 않는다", function()
			local check = fresh()
			for _, now in { 0, -5 } do
				local after, verdict = step(check, vec(9999, SURFACE, 0), now)
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(0)
				expect(after).toEqual(check)
			end
			local _, nan = step(check, vec(9999, SURFACE, 0), 0 / 0)
			expect(nan.Stop).toBe(false)
		end)

		t.test("MaxSpeed 가 유한한 양수가 아니면 호출자 버그라 error", function()
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				expect(function()
					step(fresh(), vec(1, SURFACE, 0), TICK, { MaxSpeed = bad })
				end).toThrow("MaxSpeed")
			end
		end)
	end)

	t.describe("수면 높이 대역(즉시, 경계는 위반 아님)", function()
		t.test("목표 높이보다 Above 를 넘게 높으면 즉시 Stop(Water), 딱 Above 는 정상", function()
			local _, edge = step(fresh(), vec(0, SURFACE + CHECK.WaterBand.Above, 0), TICK)
			expect(edge.Stop).toBe(false)
			local _, over = step(fresh(), vec(0, SURFACE + CHECK.WaterBand.Above + 0.01, 0), TICK)
			expect(over.Stop).toBe(true)
			expect(over.Reason).toBe("Water")
			expect(over.Deviation).toBeNear(CHECK.WaterBand.Above + 0.01, 1e-9)
			expect(over.ReturnTo).toEqual(ORIGIN)
		end)

		t.test("Below 를 넘게 낮으면 즉시 Stop(Water), 딱 Below 는 정상", function()
			local _, edge = step(fresh(), vec(0, SURFACE - CHECK.WaterBand.Below, 0), TICK)
			expect(edge.Stop).toBe(false)
			local _, under = step(fresh(), vec(0, SURFACE - CHECK.WaterBand.Below - 0.01, 0), TICK)
			expect(under.Stop).toBe(true)
			expect(under.Reason).toBe("Water")
			expect(under.Deviation).toBeNear(-CHECK.WaterBand.Below - 0.01, 1e-9)
		end)

		t.test(
			"위반 횟수와 무관하게 즉시이고, 항행 불가·속도 점검보다 먼저 판정한다",
			function()
				local _, verdict = step(fresh(), vec(99999, SURFACE + 100, 0), TICK, { Navigable = false })
				expect(verdict.Reason).toBe("Water")
				expect(verdict.Violations).toBe(0)
				expect(verdict.NavTicks).toBe(0)
			end
		)

		t.test("SurfaceY 를 모르면(nil·비유한) 수면 점검을 건너뛰고 Deviation 도 없다", function()
			local _, nilSurface = step(fresh(), vec(0, 5000, 0), TICK, { SurfaceY = "<nil>" })
			expect(nilSurface.Stop).toBe(false)
			expect(nilSurface.Deviation).toBeNil()
			local _, nanSurface = step(fresh(), vec(0, -5000, 0), TICK, { SurfaceY = 0 / 0 })
			expect(nanSurface.Stop).toBe(false)
		end)

		t.test("낙하 예외는 없다: 서서히 가라앉아도 대역을 벗어나면 잡는다", function()
			local check = fresh()
			local verdict
			for tick = 1, 100 do
				check, verdict = step(check, vec(0, SURFACE - 0.5 * tick, 0), TICK * tick)
				if verdict.Stop then
					break
				end
			end
			expect(verdict.Stop).toBe(true)
			expect(verdict.Reason).toBe("Water")
		end)
	end)

	t.describe('항행 불가 연속 → Nav("함선은 기준 미만 구간에 진입할 수 없다")', function()
		local function onLand(check, tick, x)
			return step(check, vec(x or 0, SURFACE, 0), TICK * tick, { Navigable = false })
		end

		t.test("연속 NavViolationTicks 번째 틱에 Stop(Nav), 직전까지는 Stop = false", function()
			local check = fresh()
			local verdict
			for tick = 1, CHECK.NavViolationTicks do
				check, verdict = onLand(check, tick)
				expect(verdict.NavTicks).toBe(tick)
				expect(verdict.Stop).toBe(tick >= CHECK.NavViolationTicks)
			end
			expect(verdict.Reason).toBe("Nav")
			expect(verdict.ReturnTo).toEqual(ORIGIN)
		end)

		t.test(
			"한 번의 표본 지터는 무시하고 항행 가능 틱이 끼면 NavTicks 가 0 으로 돌아간다",
			function()
				local check = fresh()
				local verdict
				check, verdict = onLand(check, 1)
				expect(verdict.NavTicks).toBe(1)
				check, verdict = step(check, vec(0, SURFACE, 0), TICK * 2, { Navigable = true })
				expect(verdict.NavTicks).toBe(0)
				expect(verdict.Stop).toBe(false)
				check, verdict = onLand(check, 3)
				expect(verdict.NavTicks).toBe(1) -- 다시 처음부터
				expect(verdict.Stop).toBe(false)
			end
		)

		t.test(
			"항행 불가 틱의 위치는 정상으로 받지 않는다(LastGood·LastGoodAt·Budget·Violations 그대로)",
			function()
				local check = fresh()
				local after, verdict = onLand(check, 1, 5)
				expect(verdict.Stop).toBe(false)
				expect(after.LastGood).toEqual(check.LastGood)
				expect(after.LastGoodAt).toBe(check.LastGoodAt)
				expect(after.Budget).toBe(check.Budget)
				expect(after.Violations).toBe(check.Violations)
				expect(after.NavTicks).toBe(1)
			end
		)

		t.test(
			"항행 불가로 쌓인 틱 뒤에 항행 가능 위치로 돌아오면 정상 판정(예산이 쌓인 만큼 따라붙어도 된다)",
			function()
				local check = fresh()
				for tick = 1, CHECK.NavViolationTicks - 1 do
					check = onLand(check, tick)
				end
				local _, verdict =
					step(check, vec(SPEED * TICK, SURFACE, 0), TICK * CHECK.NavViolationTicks, { Navigable = true })
				expect(verdict.Stop).toBe(false)
				expect(verdict.Violations).toBe(0)
				expect(verdict.NavTicks).toBe(0)
			end
		)

		t.test(
			"Navigable 이 nil(맵 계획 없음·Debug.Ship.DisableNavCheck)이면 항행 점검을 건너뛴다",
			function()
				local check = fresh()
				local verdict
				for tick = 1, CHECK.NavViolationTicks * 3 do
					check, verdict = step(check, vec(0, SURFACE, 0), TICK * tick, { Navigable = "<nil>" })
					expect(verdict.Stop).toBe(false)
					expect(verdict.NavTicks).toBe(0)
				end
			end
		)

		t.test("항행 불가 틱에서 쌓인 NavTicks 는 nil(생략) 틱에서도 0 으로 돌아간다", function()
			local check = fresh()
			check = onLand(check, 1)
			local _, verdict = step(check, vec(0, SURFACE, 0), TICK * 2, { Navigable = "<nil>" })
			expect(verdict.NavTicks).toBe(0)
		end)
	end)

	t.describe("비유한 위치·입력 불변", function()
		t.test(
			"위치가 NaN·inf 이면 즉시 Stop(Invalid), ReturnTo = 마지막 정상 위치, 상태는 그대로",
			function()
				for _, bad in { vec(0 / 0, SURFACE, 0), vec(0, math.huge, 0), vec(0, SURFACE, -math.huge) } do
					local check = fresh()
					local after, verdict = step(check, bad, TICK)
					expect(verdict.Stop).toBe(true)
					expect(verdict.Reason).toBe("Invalid")
					expect(verdict.ReturnTo).toEqual(ORIGIN)
					expect(after).toEqual(check)
				end
			end
		)

		t.test("Invalid 는 경과 시간이 없어도(Now 가 같아도) 먼저 잡는다", function()
			local _, verdict = step(fresh(), vec(0 / 0, SURFACE, 0), 0)
			expect(verdict.Reason).toBe("Invalid")
		end)

		t.test("입력·check·cfg 를 바꾸지 않고 새 표를 돌려준다", function()
			local check = sail(fresh(), SPEED, 10)
			local input =
				{ Position = vec(1, SURFACE, 1), Now = 5, MaxSpeed = SPEED, SurfaceY = SURFACE, Navigable = true }
			local before = TableUtil.deepCopy({ check, input, Ship })
			local after = ShipCheck.checkStep(Ship, check, input)
			expect(TableUtil.deepCopy({ check, input, Ship })).toEqual(before)
			expect(rawequal(after, check)).toBe(false)
			expect(rawequal(after.LastGood, check.LastGood)).toBe(false)
		end)

		t.test("설정 오류(Check 표·WaterBand·키 없음)는 error", function()
			local function call(cfg)
				return function()
					ShipCheck.checkStep(cfg, fresh(), { Position = ORIGIN, Now = TICK, MaxSpeed = SPEED })
				end
			end
			local noCheck = TableUtil.deepCopy(Ship)
			noCheck.Check = nil
			expect(call(noCheck)).toThrow("Check")
			local noBand = TableUtil.deepCopy(Ship)
			noBand.Check.WaterBand = nil
			expect(call(noBand)).toThrow("WaterBand")
			for _, key in { "SpeedTolerance", "StallAllowanceSeconds", "ViolationTicks", "NavViolationTicks" } do
				local broken = TableUtil.deepCopy(Ship)
				broken.Check[key] = "x"
				expect(call(broken)).toThrow(key)
			end
		end)
	end)
end
