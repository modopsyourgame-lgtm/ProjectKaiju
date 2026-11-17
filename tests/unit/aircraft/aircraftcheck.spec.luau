--!nonstrict
-- 6c단계 air-logic: Logic/AircraftCheck(서버 3차원 점검). 계약: docs/stages/stage-6c.md §3.2·§9.2, 결정 D-162·D-163.
-- 사양 문장 "서버 권한 ... 클라이언트 요청은 전부 서버에서 검증"(조종은 클라이언트 물리라 서버는 위치로 판정): 정상 비행은 위반이 아니고, 순간 이동·너무 빠른 이동·고도/맵 이탈은 막되
-- 낙하(급강하·자유낙하)는 오탐이 아니다.
return function(t)
	local expect = t.expect
	local AircraftCheck = t.load("shared/Logic/AircraftCheck")
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local Aircraft = t.load("shared/Config/Aircraft")

	local CFG = Aircraft
	local CHECK = Aircraft.Check
	local FIGHTER_SPEED = AircraftDrive.maxSpeed3D("FixedWing", Aircraft.Stats.Mil_Fighter_T1, 1)
	local HELI_SPEED = AircraftDrive.maxSpeed3D("Rotary", Aircraft.Stats.Mil_Heli_T1, 1)
	local TICK = CHECK.CheckInterval
	local ORIGIN = { x = 0, y = 100, z = 0 }
	local HALF = 1000

	local function vec(x, y, z)
		return { x = x, y = y, z = z }
	end

	local function fresh(position)
		return AircraftCheck.newCheck(position or ORIGIN, 0)
	end

	-- 점검 한 번(Now = 지정). 반환 (새 check, verdict)
	local function step(check, position, now, extra)
		local input = { Position = position, Now = now, MaxSpeed = FIGHTER_SPEED, BaseY = 0, Half = HALF }
		for key, value in extra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return AircraftCheck.checkStep(CFG, check, input)
	end

	-- 같은 속도(studs/초)로 count 틱 직진한 점검 결과(마지막 check·verdict)
	local function fly(check, velocity, count, startNow, extra)
		local now = startNow or check.LastGoodAt
		local position = check.LastGood
		local verdict
		for _ = 1, count do
			now += TICK
			position =
				vec(position.x + velocity.x * TICK, position.y + velocity.y * TICK, position.z + velocity.z * TICK)
			check, verdict = step(check, position, now, extra)
			if verdict.Stop then
				break
			end
		end
		return check, verdict
	end

	t.describe("newCheck", function()
		t.test("마지막 정상 위치·시각을 복사해 시작하고 위반·예산은 0", function()
			local position = vec(1, 2, 3)
			local check = AircraftCheck.newCheck(position, 7)
			expect(check).toEqual({
				LastGood = vec(1, 2, 3),
				LastGoodAt = 7,
				Violations = 0,
				Budget = 0,
				FallBudget = 0,
			})
			position.x = 99
			expect(check.LastGood.x).toBe(1) -- 복사본
		end)
	end)

	t.describe("정상 비행은 위반이 아니다", function()
		t.test(
			"최고 속도 직진·수직 상승·수평 비행이 오래 이어져도 한 번도 멈추지 않는다",
			function()
				for _, velocity in { vec(FIGHTER_SPEED, 0, 0), vec(0, FIGHTER_SPEED, 0), vec(0, 0, -FIGHTER_SPEED) } do
					local check, verdict =
						fly(fresh(vec(0, 10, 0)), velocity, 12, 0, { Half = "<nil>", BaseY = "<nil>" })
					expect(verdict.Stop).toBe(false)
					expect(check.Violations).toBe(0)
					expect(check.LastGoodAt).toBe(12 * TICK)
				end
			end
		)

		t.test(
			"판정 한도는 MaxSpeed × SpeedTolerance × 경과(경계 포함): 한도 이하는 통과, 넘으면 위반",
			function()
				local limit = FIGHTER_SPEED * CHECK.SpeedTolerance * TICK
				local _, atLimit = step(fresh(), vec(limit, 100, 0), TICK)
				expect(atLimit.Violations).toBe(0)
				expect(atLimit.Stop).toBe(false)
				local _, over = step(fresh(), vec(limit + 0.5, 100, 0), TICK)
				expect(over.Violations).toBe(1)
			end
		)

		t.test("Verdict: Speed = 3차원 거리 ÷ 경과, Height = 위치 y - BaseY", function()
			local _, verdict = step(fresh(vec(0, 0, 0)), vec(30, 40, 0), TICK, { BaseY = -5 })
			expect(verdict.Speed).toBeNear(50 / TICK, 1e-9)
			expect(verdict.Height).toBe(45)
			local _, unknown = step(fresh(), vec(1, 1, 1), TICK, { BaseY = "<nil>" })
			expect(unknown.Height).toBeNil()
		end)

		t.test(
			"SpeedScale: 호출자가 넘기는 MaxSpeed 가 한도의 기준(2배면 2배 이동도 정상)",
			function()
				local far = vec(FIGHTER_SPEED * CHECK.SpeedTolerance * TICK * 1.8, 100, 0)
				local _, normal = step(fresh(), far, TICK)
				expect(normal.Violations).toBe(1)
				local _, scaled = step(fresh(), far, TICK, { MaxSpeed = FIGHTER_SPEED * 2 })
				expect(scaled.Violations).toBe(0)
			end
		)

		t.test(
			"헬기 한도(maxSpeed3D)는 전투기보다 작다: 헬기 최고 속도 비행은 통과, 전투기 속도는 위반",
			function()
				local _, ok = step(fresh(), vec(HELI_SPEED * TICK, 100, 0), TICK, { MaxSpeed = HELI_SPEED })
				expect(ok.Violations).toBe(0)
				local _, fast = step(fresh(), vec(FIGHTER_SPEED * 2 * TICK, 100, 0), TICK, { MaxSpeed = HELI_SPEED })
				expect(fast.Violations).toBe(1)
			end
		)
	end)

	t.describe("속도 위반: 연속 ViolationTicks 번이면 Speed 로 정지", function()
		local FAR = vec(1200, 100, 0) -- 맵 경계 안(경계 검사에 먼저 걸리지 않게)

		t.test(
			"순간 이동은 위반 횟수가 쌓이다 ViolationTicks 번째에 Stop(Speed), 되돌릴 곳은 마지막 정상 위치",
			function()
				local check = fresh()
				local verdict
				for index = 1, CHECK.ViolationTicks do
					check, verdict = step(check, FAR, TICK * index)
					expect(verdict.Violations).toBe(index)
					expect(verdict.Stop).toBe(index >= CHECK.ViolationTicks)
				end
				expect(verdict.Reason).toBe(AircraftCheck.Reason.Speed)
				expect(verdict.ReturnTo).toEqual(ORIGIN)
				expect(check.LastGood).toEqual(ORIGIN) -- 위반 중에는 기준이 그대로
				expect(check.LastGoodAt).toBe(0)
			end
		)

		t.test(
			"위반 중 기준(LastGood·LastGoodAt·예산)은 그대로라 같은 곳에 머물러도 계속 위반이다",
			function()
				local check = fresh()
				local verdict
				for index = 1, CHECK.ViolationTicks - 1 do
					check, verdict = step(check, FAR, TICK * index)
					expect(verdict.Stop).toBe(false)
				end
				expect(check.LastGood).toEqual(ORIGIN)
				expect(check.Budget).toBe(0)
			end
		)

		t.test("정상 틱이 끼면 위반 횟수가 0 으로 돌아가고 기준이 갱신된다", function()
			local check = fresh()
			check = step(check, FAR, TICK) -- 위반 1
			expect(check.Violations).toBe(1)
			local near = vec(10, 100, 0)
			local verdict
			check, verdict = step(check, near, TICK * 2)
			expect(verdict.Violations).toBe(0)
			expect(check.Violations).toBe(0)
			expect(check.LastGood).toEqual(near)
			expect(check.LastGoodAt).toBe(TICK * 2)
		end)

		t.test("위로 너무 빠른 이동(수직 성분)도 3차원 예산을 넘으면 위반이다", function()
			local climb = vec(0, 100 + FIGHTER_SPEED * CHECK.SpeedTolerance * TICK * 1.5, 0)
			local _, verdict = step(fresh(), climb, TICK, { BaseY = "<nil>" })
			expect(verdict.Violations).toBe(1)
		end)

		t.test(
			"정지가 길었다 몰려도 예산 상한(StallAllowanceSeconds)까지는 면제, 그 너머는 위반",
			function()
				local limit = FIGHTER_SPEED * CHECK.SpeedTolerance
				local cap = limit * CHECK.StallAllowanceSeconds
				-- 한 번에 오래 쉬었다 상한만큼 이동 = 통과
				local _, lump = step(fresh(), vec(cap, 100, 0), CHECK.StallAllowanceSeconds * 3)
				expect(lump.Violations).toBe(0)
				-- 아무리 오래 쉬었어도 상한을 넘는 이동은 위반
				local _, tooFar = step(fresh(), vec(cap + 1, 100, 0), CHECK.StallAllowanceSeconds * 3)
				expect(tooFar.Violations).toBe(1)
				-- 여러 틱 쉬어 모은 예산도 상한을 못 넘는다
				local check = fresh()
				for index = 1, 40 do
					check = step(check, ORIGIN, TICK * index)
				end
				expect(check.Budget).toBeNear(cap, 1e-6)
			end
		)
	end)

	t.describe("낙하는 오탐이 아니다", function()
		t.test(
			"헬기 한도로도 자유낙하(FallSpeed 이하)는 오래 이어져도 위반이 아니다",
			function()
				local check, verdict = fly(
					fresh(vec(0, 800, 0)),
					vec(0, -CHECK.FallSpeed * 0.9, 0),
					12,
					0,
					{ MaxSpeed = HELI_SPEED, BaseY = "<nil>" }
				)
				expect(verdict.Stop).toBe(false)
				expect(check.Violations).toBe(0)
				expect(check.LastGood.y).toBeLessThan(800 - 12 * TICK * CHECK.FallSpeed * 0.8)
			end
		)

		t.test("전투기 최대 급강하(수직 FallSpeed)도 정상이다", function()
			local _, verdict =
				fly(fresh(vec(0, 800, 0)), vec(FIGHTER_SPEED * 0.3, -CHECK.FallSpeed, 0), 12, 0, { BaseY = "<nil>" })
			expect(verdict.Stop).toBe(false)
		end)

		t.test(
			"중력보다 빠르게 내리꽂는 이동(FallSpeed × SpeedTolerance 초과)은 낙하 상한 위반",
			function()
				local check = fresh(vec(0, 900, 0))
				local fast = vec(0, -CHECK.FallSpeed * CHECK.SpeedTolerance * 1.5, 0)
				local _, verdict = fly(check, fast, CHECK.ViolationTicks, 0, { MaxSpeed = 100000, BaseY = "<nil>" })
				expect(verdict.Stop).toBe(true) -- 3차원 예산은 크게 줘도 낙하 예산이 잡는다
				expect(verdict.Reason).toBe(AircraftCheck.Reason.Speed)
				-- 상한 이하는 통과
				local ok = vec(0, -CHECK.FallSpeed * CHECK.SpeedTolerance * 0.99, 0)
				local _, fine = fly(fresh(vec(0, 5000, 0)), ok, 8, 0, { MaxSpeed = 100000, BaseY = "<nil>" })
				expect(fine.Stop).toBe(false)
			end
		)

		t.test(
			"낙하와 함께 수평으로 너무 빠르게 움직이면(낙하 예외는 아래 성분에만) 3차원 예산이 잡는다",
			function()
				local _, verdict = fly(
					fresh(vec(0, 5000, 0)),
					vec(FIGHTER_SPEED * 3, -CHECK.FallSpeed, 0),
					CHECK.ViolationTicks,
					0,
					{ BaseY = "<nil>" }
				)
				expect(verdict.Stop).toBe(true)
			end
		)
	end)

	t.describe("고도 상하한·맵 경계·비유한(즉시)", function()
		local TOP = Aircraft.Altitude.MaxHeight + Aircraft.Altitude.MaxMargin
		local BOTTOM = Aircraft.Altitude.MinHeight

		t.test(
			"지면 대비 높이가 MaxHeight + MaxMargin 을 넘으면 즉시 Stop(Altitude), 경계는 통과",
			function()
				local check = fresh(vec(0, TOP - 1, 0))
				local _, ok = step(check, vec(0, TOP, 0), TICK, { MaxSpeed = 100000 })
				expect(ok.Stop).toBe(false)
				local after, verdict = step(check, vec(0, TOP + 0.5, 0), TICK, { MaxSpeed = 100000 })
				expect(verdict.Stop).toBe(true)
				expect(verdict.Reason).toBe(AircraftCheck.Reason.Altitude)
				expect(verdict.Violations).toBe(0) -- 횟수와 무관(즉시)
				expect(verdict.ReturnTo).toEqual(vec(0, TOP - 1, 0))
				expect(verdict.Height).toBe(TOP + 0.5)
				expect(after.LastGood).toEqual(vec(0, TOP - 1, 0))
			end
		)

		t.test(
			"지면 아래로 MinHeight 미만이면 즉시 Stop(Altitude), 경계는 통과, BaseY 를 더해 판단",
			function()
				local check = fresh(vec(0, 5, 0))
				local _, ok = step(check, vec(0, BOTTOM, 0), TICK)
				expect(ok.Stop).toBe(false)
				local _, verdict = step(check, vec(0, BOTTOM - 0.5, 0), TICK)
				expect(verdict.Stop).toBe(true)
				expect(verdict.Reason).toBe(AircraftCheck.Reason.Altitude)
				-- 지면이 높은 맵(BaseY 20): y = 15 는 지면 아래 5 → 통과, y = 5 는 15 아래 → 정지
				local _, raised = step(check, vec(0, 15, 0), TICK, { BaseY = 20 })
				expect(raised.Stop).toBe(false)
				local _, deep = step(check, vec(0, 5, 0), TICK, { BaseY = 20 })
				expect(deep.Stop).toBe(true)
				-- BaseY 를 모르면 고도 검사를 건너뛴다
				local _, unknown =
					step(check, vec(0, -5000, 0), TICK, { BaseY = "<nil>", MaxSpeed = 1000000, Half = "<nil>" })
				expect(unknown.Reason).toBeNil()
			end
		)

		-- D-377 2단계 높이 지형: 항공 고도는 지형이 아니라 GroundY 고정 기준면(BaseY = MapService.getGroundY())에서 잰다. 산·고지 기지 위를 나는 것은 정상이고
		-- (최고봉 약 375 위 PeakMargin 만큼의 여유가 MaxHeight 안에 이미 있다), 산 속(지형 아래)으로 들어가는 것은 물리 충돌이 막는다 — 점검은 기준면 아래로 빠지는 것만 본다.
		t.test(
			"높이 지형: 최고봉(GroundY + 375) 위 PeakMargin 만큼 높이(고도 475)에서도 정상이고, 고지 기지(176) 이륙·이착륙 높이도 정상이다",
			function()
				local MapCfg = t.load("shared/Config/Map")
				local groundY = MapCfg.GroundY
				local peak = 0
				for _, range in MapCfg.Heights.Ranges do
					peak = math.max(peak, range.Max)
				end
				local check = fresh(vec(0, groundY + MapCfg.Heights.Bases.BaseNorthwest + 3, 0))
				-- 기지에서 이륙해 봉우리 위(고도 peak + PeakMargin)로 올라가는 위치들은 전부 고도 위반이 아니다(속도는 한도를 풀고 고도만 본다)
				for _, altitude in
					{
						MapCfg.Heights.Bases.BaseNorthwest + 3,
						MapCfg.Heights.Bases.BaseAir + 3,
						peak + MapCfg.Heights.PeakMargin,
						Aircraft.Altitude.MaxHeight,
					}
				do
					local _, verdict =
						step(check, vec(500, groundY + altitude, 0), TICK, { BaseY = groundY, MaxSpeed = 1e6 })
					expect(verdict.Stop).toBe(false)
					expect(verdict.Height).toBe(altitude)
				end
			end
		)

		t.test(
			"높이 지형: 고도 판정은 y 로만 정해지고 x·z 위치(어느 산 위인지)와 무관하다 — 하한은 기준면 아래(월드 밑)만 막는다",
			function()
				local groundY = t.load("shared/Config/Map").GroundY
				local check = fresh(vec(0, groundY + 200, 0))
				local outcomes = {}
				for _, spot in
					{ vec(0, groundY + 200, 0), vec(300, groundY + 200, -300), vec(-400, groundY + 200, 100) }
				do
					local _, verdict = step(check, spot, TICK, { BaseY = groundY, MaxSpeed = 1e6 })
					table.insert(outcomes, { verdict.Stop, verdict.Height })
				end
				expect(outcomes[1]).toEqual({ false, 200 })
				expect(outcomes[2]).toEqual(outcomes[1])
				expect(outcomes[3]).toEqual(outcomes[1])
				local _, below = step(
					check,
					vec(300, groundY + Aircraft.Altitude.MinHeight - 0.5, -300),
					TICK,
					{ BaseY = groundY, MaxSpeed = 1e6 }
				)
				expect(below.Stop).toBe(true)
				expect(below.Reason).toBe(AircraftCheck.Reason.Altitude)
			end
		)

		t.test(
			"맵 경계(±Half)를 ServerMargin 넘게 벗어나면 즉시 Stop(Bounds)(x·z·음수 모두), 경계는 통과",
			function()
				local limit = HALF + Aircraft.Bounds.ServerMargin
				local check = fresh(vec(0, 100, 0))
				for _, edge in { vec(limit, 100, 0), vec(-limit, 100, 0), vec(0, 100, limit), vec(0, 100, -limit) } do
					local _, ok = step(check, edge, TICK, { MaxSpeed = 100000 })
					expect(ok.Stop).toBe(false)
				end
				for _, outside in
					{ vec(limit + 1, 100, 0), vec(-limit - 1, 100, 0), vec(0, 100, limit + 1), vec(0, 100, -limit - 1) }
				do
					local after, verdict = step(check, outside, TICK, { MaxSpeed = 100000 })
					expect(verdict.Stop).toBe(true)
					expect(verdict.Reason).toBe(AircraftCheck.Reason.Bounds)
					expect(verdict.Violations).toBe(0)
					expect(verdict.ReturnTo).toEqual(ORIGIN)
					expect(after.LastGood).toEqual(ORIGIN)
				end
				local _, unbounded = step(check, vec(1e6, 100, 0), TICK, { Half = "<nil>", MaxSpeed = 1e9 })
				expect(unbounded.Stop).toBe(false) -- Half 를 모르면 경계 검사 없음
			end
		)

		t.test(
			"위치가 유한하지 않으면(NaN·무한) 즉시 Stop(Invalid)·되돌림, 상태는 그대로",
			function()
				local check = fresh()
				for _, bad in { vec(0 / 0, 0, 0), vec(0, math.huge, 0), vec(0, 0, -math.huge) } do
					local after, verdict = step(check, bad, TICK)
					expect(verdict.Stop).toBe(true)
					expect(verdict.Reason).toBe(AircraftCheck.Reason.Invalid)
					expect(verdict.ReturnTo).toEqual(ORIGIN)
					expect(after).toEqual(check)
				end
			end
		)

		t.test(
			"경과 시간이 0 이하(시계 정지·역행)면 아무것도 하지 않는다(고도 이탈이어도 Stop 아님)",
			function()
				local check = fresh()
				for _, now in { 0, -1 } do
					local after, verdict = step(check, vec(0, TOP * 10, 0), now)
					expect(verdict.Stop).toBe(false)
					expect(verdict.Violations).toBe(0)
					expect(after).toEqual(check)
				end
			end
		)
	end)

	t.describe("입력 불변·설정 오류", function()
		t.test("check 와 Position 을 바꾸지 않고 새 표를 돌려준다", function()
			local check = fresh()
			local position = vec(10, 100, 0)
			local after = step(check, position, TICK)
			expect(check).toEqual(fresh())
			expect(after ~= check).toBe(true)
			expect(after.LastGood ~= position).toBe(true)
			expect(position).toEqual(vec(10, 100, 0))
		end)

		t.test("MaxSpeed 가 유한한 양수가 아니거나 설정 키가 빠지면 오류", function()
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				expect(function()
					step(fresh(), vec(1, 100, 0), TICK, { MaxSpeed = bad })
				end).toThrow("MaxSpeed")
			end
			local broken = { Altitude = Aircraft.Altitude, Bounds = Aircraft.Bounds, Check = {} }
			expect(function()
				AircraftCheck.checkStep(broken, fresh(), { Position = ORIGIN, Now = TICK, MaxSpeed = 100 })
			end).toThrow("cfg.Check")
			expect(function()
				AircraftCheck.checkStep({}, fresh(), { Position = ORIGIN, Now = TICK, MaxSpeed = 100 })
			end).toThrow("Altitude")
		end)
	end)
end
