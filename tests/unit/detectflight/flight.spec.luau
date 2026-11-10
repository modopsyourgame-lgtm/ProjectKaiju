--!nonstrict
-- 5b단계 detect-flight-logic: Logic/Flight(토글 판정·속도 한도·목표 속도·고도·서버 점검·지상 속도). 계약: docs/stages/stage-5b.md §3.3·§9.2.
-- 사양: "항공형: 속도 위주. 비행과 착륙(지상 이동)을 전환할 수 있다." 규칙 시험은 시험이 직접 만든 설정 표를 쓰고, 마지막 묶음만 실제 Config.Monster.Flight 를 쓴다.
return function(t)
	local expect = t.expect
	local Flight = t.load("shared/Logic/Flight")
	local MonsterConfig = t.load("shared/Config/Monster")
	local TableUtil = t.load("shared/Util/TableUtil")

	-- 걷는 속도 30 → 수평 한도 60, 수직 80 → 합 정확히 100, 허용 1.5 배 → 점검 한도 150
	local CFG = {
		Enabled = true,
		SpeedMultiplier = 2,
		VerticalSpeed = 80,
		MaxSpeed = 160,
		MaxAltitude = 700,
		AltitudeMargin = 25,
		ToggleCooldown = 0.75,
		GroundSpeedMultiplier = 0.5,
		CheckInterval = 0.5,
		SpeedTolerance = 1.5,
		ViolationTicks = 3,
		StallAllowanceSeconds = 2, -- 예산 상한 = 한도 150 × 2 = 300 studs
		ForcedLockSeconds = 3,
	}
	local MONSTER = "Monster"

	local function pos(x, y, z)
		return { x = x, y = y or 0, z = z or 0 }
	end
	local function toggleInput(extra)
		local input = {
			HasBody = true,
			Faction = MONSTER,
			MonsterFaction = MONSTER,
			Alive = true,
			SpawnHeld = false,
			CanFly = true,
			Now = 100,
		}
		for key, value in extra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return input
	end

	t.describe("토글 판정 tryToggle(사양: 비행과 착륙을 전환할 수 있다)", function()
		t.test("처음 상태는 착륙(Flying false), 기록 없음", function()
			expect(Flight.newState()).toEqual({ Flying = false })
		end)

		t.test("조건이 맞으면 Ok: 이륙 → 착륙 → 이륙으로 뒤집히고 LastToggleAt = Now", function()
			local state = Flight.newState()
			local code
			code, state = Flight.tryToggle(CFG, state, toggleInput({ Now = 100 }))
			expect(code).toBe(Flight.Code.Ok)
			expect(state.Flying).toBe(true)
			expect(state.LastToggleAt).toBe(100)
			code, state = Flight.tryToggle(CFG, state, toggleInput({ Now = 101 }))
			expect(code).toBe("Ok")
			expect(state.Flying).toBe(false)
			expect(state.LastToggleAt).toBe(101)
			code, state = Flight.tryToggle(CFG, state, toggleInput({ Now = 102 }))
			expect(code).toBe("Ok")
			expect(state.Flying).toBe(true)
		end)

		t.test(
			"코드 순서: NoBody → WrongFaction → NotAlive → SpawnHeld → Disabled → NotFlyer → Locked → Cooldown → Ok",
			function()
				-- 모든 조건이 나쁜 입력에서 한 가지씩 고쳐 가면 다음 순서의 코드가 나와야 한다
				local cfg = TableUtil.deepCopy(CFG)
				cfg.Enabled = false
				local input = toggleInput({
					HasBody = false,
					Faction = "Military",
					Alive = false,
					SpawnHeld = true,
					CanFly = false,
					Now = 100,
				})
				local state = { Flying = false, LastToggleAt = 99.9, LockedUntil = 110 }
				local fixes = {
					{
						"NoBody",
						function()
							input.HasBody = true
						end,
					},
					{
						"WrongFaction",
						function()
							input.Faction = MONSTER
						end,
					},
					{
						"NotAlive",
						function()
							input.Alive = true
						end,
					},
					{
						"SpawnHeld",
						function()
							input.SpawnHeld = false
						end,
					},
					{
						"Disabled",
						function()
							cfg.Enabled = true
						end,
					},
					{
						"NotFlyer",
						function()
							input.CanFly = true
						end,
					},
					{
						"Locked",
						function()
							state.LockedUntil = nil
						end,
					},
					{
						"Cooldown",
						function()
							state.LastToggleAt = nil
						end,
					},
					{ "Ok", function() end },
				}
				for _, step in fixes do
					local code = Flight.tryToggle(cfg, state, input)
					expect(code).toBe(step[1])
					step[2]()
				end
			end
		)

		t.test("진영이 nil 이어도 WrongFaction", function()
			local code = Flight.tryToggle(CFG, Flight.newState(), toggleInput({ Faction = "<nil>" }))
			expect(code).toBe("WrongFaction")
		end)

		t.test(
			"거절하면 상태가 그대로인 복사본을 돌려준다(입력 상태는 바뀌지 않는다)",
			function()
				local state = { Flying = true, LastToggleAt = 99.9, LockedUntil = nil }
				local code, result = Flight.tryToggle(CFG, state, toggleInput({ Now = 100 }))
				expect(code).toBe("Cooldown")
				expect(result).toEqual(state)
				expect(result == state).toBe(false)
				local _, ok = Flight.tryToggle(CFG, state, toggleInput({ Now = 101 }))
				expect(ok.Flying).toBe(false)
				expect(state.Flying).toBe(true)
			end
		)

		t.test(
			"쿨다운 경계: 간격 미만이면 Cooldown, 정확히 간격이면 Ok(이륙·착륙 모두)",
			function()
				local flying = { Flying = true, LastToggleAt = 100 }
				local grounded = { Flying = false, LastToggleAt = 100 }
				for _, state in { flying, grounded } do
					expect((Flight.tryToggle(CFG, state, toggleInput({ Now = 100.74 })))).toBe("Cooldown")
					expect((Flight.tryToggle(CFG, state, toggleInput({ Now = 100.75 })))).toBe("Ok")
				end
			end
		)

		t.test(
			"강제 착륙 잠금: 착륙 상태에서만 이륙을 막고(경계 Now == LockedUntil 은 허용) 착륙은 언제나 가능",
			function()
				local locked = { Flying = false, LastToggleAt = 100, LockedUntil = 103 }
				expect((Flight.tryToggle(CFG, locked, toggleInput({ Now = 102.99 })))).toBe("Locked")
				expect((Flight.tryToggle(CFG, locked, toggleInput({ Now = 103 })))).toBe("Ok")
				-- 비행 중인데 잠금이 남아 있어도(이륙 직후가 아니라 시계 오차 등) 착륙은 막지 않는다
				local flyingLocked = { Flying = true, LastToggleAt = 90, LockedUntil = 200 }
				expect((Flight.tryToggle(CFG, flyingLocked, toggleInput({ Now = 100 })))).toBe("Ok")
			end
		)

		t.test("forceLand: 착륙 상태, LastToggleAt = now, LockedUntil = now + ForcedLockSeconds", function()
			local state = Flight.forceLand(CFG, { Flying = true, LastToggleAt = 1 }, 50)
			expect(state).toEqual({ Flying = false, LastToggleAt = 50, LockedUntil = 53 })
			-- 잠금이 끝나면 다시 이륙할 수 있다(쿨다운도 지났다)
			expect((Flight.tryToggle(CFG, state, toggleInput({ Now = 52.9 })))).toBe("Locked")
			expect((Flight.tryToggle(CFG, state, toggleInput({ Now = 53 })))).toBe("Ok")
		end)

		t.test("설정 오류: ToggleCooldown·ForcedLockSeconds 가 숫자가 아니면 error", function()
			expect(function()
				Flight.tryToggle({ Enabled = true }, { Flying = false, LastToggleAt = 1 }, toggleInput())
			end).toThrow("ToggleCooldown")
			expect(function()
				Flight.forceLand({}, Flight.newState(), 1)
			end).toThrow("ForcedLockSeconds")
		end)
	end)

	t.describe("속도 한도 limits", function()
		t.test(
			"수평 = min(걷는 속도 × 배율, MaxSpeed), 수직 = VerticalSpeed, 합 = 피타고라스",
			function()
				local limits = Flight.limits(CFG, 30)
				expect(limits.Horizontal).toBe(60)
				expect(limits.Vertical).toBe(80)
				expect(limits.Total).toBeNear(100, 1e-9)
			end
		)

		t.test("MaxSpeed 로 자른다(능력치가 커져도 상한)", function()
			local limits = Flight.limits(CFG, 1000)
			expect(limits.Horizontal).toBe(160)
			expect(limits.Total).toBeNear(math.sqrt(160 * 160 + 80 * 80), 1e-9)
		end)

		t.test("걷는 속도가 유한하지 않거나 음수면 0 으로 본다", function()
			for _, bad in { 0 / 0, math.huge, -math.huge, -5 } do
				local limits = Flight.limits(CFG, bad)
				expect(limits.Horizontal).toBe(0)
				expect(limits.Total).toBeNear(80, 1e-9)
			end
		end)

		t.test("설정에 숫자가 빠지면 error", function()
			expect(function()
				Flight.limits({ SpeedMultiplier = 2, MaxSpeed = 160 }, 30)
			end).toThrow("VerticalSpeed")
		end)
	end)

	t.describe("목표 속도 targetVelocity(클라이언트 조종)", function()
		local function velocity(extra)
			local input = { MoveX = 0, MoveZ = 0, Up = 0, Speed = 100, Altitude = 50 }
			for key, value in extra or {} do
				input[key] = if value == "<nil>" then nil else value
			end
			return Flight.targetVelocity(CFG, input)
		end
		local function length(v)
			return math.sqrt(v.x * v.x + v.z * v.z)
		end

		t.test("입력이 없으면 정지, 한 축 입력은 Speed 만큼", function()
			expect(velocity()).toEqual({ x = 0, y = 0, z = 0 })
			local forward = velocity({ MoveZ = -1 })
			expect(forward.z).toBe(-100)
			expect(forward.x).toBe(0)
		end)

		t.test("대각선이 √2 배로 빨라지지 않는다(수평 길이 1 로 정규화)", function()
			local diagonal = velocity({ MoveX = 1, MoveZ = 1 })
			expect(length(diagonal)).toBeNear(100, 1e-9)
			expect(diagonal.x).toBeNear(diagonal.z, 1e-9)
			expect(length(velocity({ MoveX = 3, MoveZ = 4 }))).toBeNear(100, 1e-9)
		end)

		t.test("길이 1 이하의 입력(약한 스틱)은 그만큼만 움직인다", function()
			expect(length(velocity({ MoveX = 0.5 }))).toBeNear(50, 1e-9)
			expect(velocity({ MoveX = 0.6, MoveZ = 0.8 }).x).toBeNear(60, 1e-9)
		end)

		t.test("Speed 는 MaxSpeed 로 자르고 음수·유한하지 않으면 0", function()
			expect(velocity({ MoveX = 1, Speed = 999 }).x).toBe(160)
			for _, bad in { -50, 0 / 0, math.huge, "fast" } do
				expect(velocity({ MoveX = 1, Speed = bad }).x).toBe(0)
			end
			expect(velocity({ MoveX = 1, Speed = "<nil>" }).x).toBe(0)
		end)

		t.test("수평 입력이 유한하지 않으면 0 으로 본다", function()
			local v = velocity({ MoveX = 0 / 0, MoveZ = math.huge })
			expect(v.x).toBe(0)
			expect(v.z).toBe(0)
		end)

		t.test("상승·하강 = clamp(Up, -1, 1) × VerticalSpeed(유한하지 않으면 0)", function()
			expect(velocity({ Up = 1 }).y).toBe(80)
			expect(velocity({ Up = -1 }).y).toBe(-80)
			expect(velocity({ Up = 0.5 }).y).toBe(40)
			expect(velocity({ Up = 9 }).y).toBe(80)
			expect(velocity({ Up = -9 }).y).toBe(-80)
			expect(velocity({ Up = 0 / 0 }).y).toBe(0)
		end)

		t.test("고도 제한: MaxAltitude 이상에서는 상승이 0, 내려가는 것은 허용", function()
			expect(velocity({ Up = 1, Altitude = 699.9 }).y).toBe(80)
			expect(velocity({ Up = 1, Altitude = 700 }).y).toBe(0)
			expect(velocity({ Up = 1, Altitude = 900 }).y).toBe(0)
			expect(velocity({ Up = -1, Altitude = 900 }).y).toBe(-80)
		end)

		t.test("고도를 모르면(nil) 제한 없음", function()
			expect(velocity({ Up = 1, Altitude = "<nil>" }).y).toBe(80)
		end)

		t.test("수평 이동은 고도 제한과 무관하다", function()
			expect(velocity({ MoveX = 1, Altitude = 900 }).x).toBe(100)
		end)
	end)

	t.describe("고도·수평 방향·점검 시작", function()
		t.test("altitude = 루트 Y - 기준 높이, 둘 중 하나라도 유한하지 않으면 nil", function()
			expect(Flight.altitude(130, 100)).toBe(30)
			expect(Flight.altitude(80, 100)).toBe(-20)
			expect(Flight.altitude(130, nil)).toBeNil()
			expect(Flight.altitude(130, 0 / 0)).toBeNil()
			expect(Flight.altitude(math.huge, 0)).toBeNil()
			expect(Flight.altitude(0 / 0, 0)).toBeNil()
		end)

		t.test("flatDirection: 길이 1 로 정규화, 너무 짧으면 nil(거의 수직 시선)", function()
			local d = Flight.flatDirection(3, 4, 0.05)
			expect(d.x).toBeNear(0.6, 1e-9)
			expect(d.z).toBeNear(0.8, 1e-9)
			expect(Flight.flatDirection(0.01, 0.01, 0.05)).toBeNil()
			expect(Flight.flatDirection(0, 0, 0.05)).toBeNil()
			expect(Flight.flatDirection(0, 0, 0)).toBeNil()
		end)

		t.test(
			"flatDirection 경계: 길이가 minLength 와 같으면 방향이 있다, 유한하지 않으면 nil",
			function()
				expect(Flight.flatDirection(0.05, 0, 0.05)).toEqual({ x = 1, z = 0 })
				expect(Flight.flatDirection(0 / 0, 1, 0.05)).toBeNil()
				expect(Flight.flatDirection(1, math.huge, 0.05)).toBeNil()
				expect(Flight.flatDirection(1, 1, 0 / 0)).toBeNil()
			end
		)

		t.test("newCheck: 이륙 위치 복사본, 시각, 위반 0, 거리 예산 0", function()
			local p = pos(1, 2, 3)
			local check = Flight.newCheck(p, 10)
			expect(check).toEqual({ LastGood = { x = 1, y = 2, z = 3 }, LastGoodAt = 10, Violations = 0, Budget = 0 })
			p.x = 99
			expect(check.LastGood.x).toBe(1)
		end)
	end)

	t.describe("서버 점검 checkStep(이동은 클라이언트 물리, 서버의 유일한 방어)", function()
		local ORIGIN = pos(0, 100, 0)
		local function input(position, now, extra)
			local result = { Position = position, Now = now, WalkSpeed = 30, BaseY = 0 }
			for key, value in extra or {} do
				result[key] = if value == "<nil>" then nil else value
			end
			return result
		end
		local function fresh()
			return Flight.newCheck(ORIGIN, 0)
		end

		t.test(
			"한도 안의 정상 이동: 착륙시키지 않고 마지막 정상 위치·시각을 갱신, 속도·고도를 돌려준다",
			function()
				local check, verdict = Flight.checkStep(CFG, fresh(), input(pos(50, 100, 0), 0.5))
				expect(verdict.ForceLand).toBe(false)
				expect(verdict.Reason).toBeNil()
				expect(verdict.Speed).toBeNear(100, 1e-9)
				expect(verdict.Altitude).toBe(100)
				expect(verdict.Violations).toBe(0)
				expect(check.LastGood).toEqual({ x = 50, y = 100, z = 0 })
				expect(check.LastGoodAt).toBe(0.5)
				expect(check.Violations).toBe(0)
			end
		)

		t.test(
			"경계: 속도 == 한도(Total × SpeedTolerance = 150)는 정상, 조금이라도 넘으면 위반",
			function()
				local _, atLimit = Flight.checkStep(CFG, fresh(), input(pos(75, 100, 0), 0.5))
				expect(atLimit.Speed).toBeNear(150, 1e-9)
				expect(atLimit.Violations).toBe(0)
				local check, over = Flight.checkStep(CFG, fresh(), input(pos(75.1, 100, 0), 0.5))
				expect(over.Violations).toBe(1)
				expect(over.ForceLand).toBe(false)
				expect(check.LastGood).toEqual(ORIGIN)
				expect(check.LastGoodAt).toBe(0)
			end
		)

		t.test("3차원 이동(수직 포함)도 속도에 들어간다", function()
			local _, verdict = Flight.checkStep(CFG, fresh(), input(pos(0, 100 + 76, 0), 0.5))
			expect(verdict.Violations).toBe(1)
		end)

		t.test(
			"연속 ViolationTicks 번 위반해야 강제 착륙: Speed, ReturnTo = 마지막 정상 위치",
			function()
				local check = fresh()
				local verdict
				for tick = 1, 2 do
					check, verdict = Flight.checkStep(CFG, check, input(pos(5000, 100, 0), tick * 0.5))
					expect(verdict.ForceLand).toBe(false)
					expect(verdict.Violations).toBe(tick)
				end
				check, verdict = Flight.checkStep(CFG, check, input(pos(5000, 100, 0), 1.5))
				expect(verdict.ForceLand).toBe(true)
				expect(verdict.Reason).toBe(Flight.Reason.Speed)
				expect(verdict.Violations).toBe(3)
				expect(verdict.ReturnTo).toEqual({ x = 0, y = 100, z = 0 })
				expect(verdict.Speed).toBeGreaterThan(150)
			end
		)

		t.test(
			"순간 이동은 사라지지 않는다: 위반해도 기준(마지막 정상 위치)을 갱신하지 않으므로 같은 자리에서 계속 위반",
			function()
				local check = fresh()
				local forced = false
				for tick = 1, 3 do
					local verdict
					check, verdict = Flight.checkStep(CFG, check, input(pos(900, 100, 0), tick * 0.5))
					forced = verdict.ForceLand
				end
				expect(forced).toBe(true)
			end
		)

		t.test(
			"정상 점검이 끼면 위반 횟수가 0 으로 돌아간다(순간 끊김 한 번으로는 착륙시키지 않는다)",
			function()
				local check = fresh()
				local verdict
				check, verdict = Flight.checkStep(CFG, check, input(pos(500, 100, 0), 0.5))
				expect(verdict.Violations).toBe(1)
				-- 다음 점검: 마지막 정상 위치(t=0) 기준 75 ÷ 1초 = 초속 75 → 정상, 위반 횟수 0
				check, verdict = Flight.checkStep(CFG, check, input(pos(75, 100, 0), 1))
				expect(verdict.Violations).toBe(0)
				expect(verdict.ForceLand).toBe(false)
				expect(check.LastGoodAt).toBe(1)
			end
		)

		t.test(
			"지연으로 위치가 몰려도 정상 플레이어는 착륙당하지 않는다(정지 구간에 모인 예산으로 받아 준다)",
			function()
				-- 초속 100 으로 계속 날고 있었는데 t=0.5 점검에는 위치가 안 갱신(0), t=1.0 에는 몰려서 100 만큼, t=1.5 에는 정상 150
				local check = fresh()
				local verdict
				check, verdict = Flight.checkStep(CFG, check, input(pos(0, 100, 0), 0.5))
				expect(verdict.ForceLand).toBe(false)
				expect(check.Budget).toBeNear(75, 1e-9) -- 안 움직인 구간의 한도 몫(150 × 0.5)이 예산으로 남는다
				check, verdict = Flight.checkStep(CFG, check, input(pos(100, 100, 0), 1)) -- 0.5 초에 100(초속 200): 예산 75 + 75 = 150 안이라 정상
				expect(verdict.Violations).toBe(0)
				expect(check.Budget).toBeNear(50, 1e-9)
				check, verdict = Flight.checkStep(CFG, check, input(pos(150, 100, 0), 1.5))
				expect(verdict.ForceLand).toBe(false)
				expect(verdict.Violations).toBe(0)
			end
		)

		-- 정지 후 따라잡기(검증 지적): 서버가 보는 루트 위치가 멈춰 있다가(클라이언트 패킷 지연) 한꺼번에 따라붙는 정상 비행.
		-- 초속 100 수평 순항(한도 150 안), 점검 간격 0.5초, 위치는 (freezeFrom, freezeTo] 동안 얼린 채 그 뒤 실제 위치로 따라붙는다.
		local function cruiseWithFreeze(cfg, freezeFrom, freezeTo, seconds, extra)
			local check = fresh()
			local verdict
			for tick = 1, math.floor(seconds / 0.5) do
				local now = tick * 0.5
				local x = 100 * now
				if now > freezeFrom and now <= freezeTo then
					x = 100 * freezeFrom
				end
				check, verdict = Flight.checkStep(cfg, check, input(pos(x, 100, 0), now, extra))
				if verdict.ForceLand then
					return verdict, now
				end
			end
			return verdict, nil
		end

		t.test(
			"정지 후 따라잡기: 허용 시간(StallAllowanceSeconds) 이하로 멈췄다 따라붙는 정상 비행은 착륙당하지 않는다",
			function()
				-- 정지 0.5초·1초·1.5초(전부 StallAllowanceSeconds 2 이하). 한도 150, 순항 100 이라 정지 중에도 예산이 모인다
				for _, freeze in { 0.5, 1, 1.5 } do
					local verdict, landedAt = cruiseWithFreeze(CFG, 2, 2 + freeze, 8)
					expect(landedAt).toBeNil()
					expect(verdict.ForceLand).toBe(false)
					expect(verdict.Violations).toBe(0)
				end
			end
		)

		t.test(
			"정지 후 따라잡기(실제 Config, 수평 100 studs/초 순항): 정지 1·1.5·2초 뒤 따라붙어도 착륙당하지 않는다",
			function()
				local Real = MonsterConfig.Flight
				for _, freeze in { 1, 1.5, Real.StallAllowanceSeconds } do
					local verdict, landedAt = cruiseWithFreeze(Real, 2, 2 + freeze, 10, { WalkSpeed = 50.4 })
					expect(landedAt).toBeNil()
					expect(verdict.Violations).toBe(0)
				end
			end
		)

		t.test(
			"정지 후 따라잡기: 허용 시간을 넘게 멈췄다 따라붙으면(예산 상한 초과) 연속 위반으로 강제 착륙",
			function()
				local _, landedAt = cruiseWithFreeze(CFG, 2, 2 + 4, 12) -- 4초 정지: 따라붙는 거리 400+ > 상한 300
				expect(landedAt ~= nil).toBe(true)
			end
		)

		t.test(
			"예산 상한: 오래 얌전히 날아도 한 번에 순간 이동할 수 있는 최대 거리는 한도 × StallAllowanceSeconds(= 300) + 이번 몫",
			function()
				local check = fresh()
				for tick = 1, 40 do
					check = Flight.checkStep(CFG, check, input(pos(0, 100, 0), tick * 0.5)) -- 제자리 20초
				end
				expect(check.Budget).toBeNear(300, 1e-9)
				-- 상한은 모은 몫에 이번 경과분을 더한 값에 걸리므로 순간 이동 한계 = min(300 + 75, 300) = 300
				local _, atCap = Flight.checkStep(CFG, check, input(pos(300, 100, 0), 20.5))
				expect(atCap.Violations).toBe(0)
				local _, over = Flight.checkStep(CFG, check, input(pos(300.1, 100, 0), 20.5))
				expect(over.Violations).toBe(1)
			end
		)

		t.test(
			"지속 위반 중에도 예산은 상한을 넘어 늘지 않는다(오래 뭉개도 순간 이동은 상한까지)",
			function()
				local check = fresh()
				local verdict
				-- 1000 studs 순간 이동을 계속 들고 있다: 시간이 아무리 쌓여도 예산은 상한 300 을 넘지 않아 위반이 이어지고 3회째에 착륙
				for tick = 1, 3 do
					check, verdict = Flight.checkStep(CFG, check, input(pos(1000, 100, 0), tick * 5))
				end
				expect(verdict.ForceLand).toBe(true)
				expect(verdict.Reason).toBe("Speed")
			end
		)

		t.test("고도: MaxAltitude + AltitudeMargin 을 넘으면 즉시 Altitude(경계는 정상)", function()
			local _, atEdge = Flight.checkStep(CFG, fresh(), input(pos(0, 725, 0), 100))
			expect(atEdge.ForceLand).toBe(false)
			local _, over = Flight.checkStep(CFG, fresh(), input(pos(0, 725.01, 0), 100))
			expect(over.ForceLand).toBe(true)
			expect(over.Reason).toBe("Altitude")
			expect(over.Altitude).toBeNear(725.01, 1e-9)
			expect(over.ReturnTo).toEqual(ORIGIN)
		end)

		t.test(
			"고도는 BaseY 기준이다(BaseY 만큼 높은 지형 위는 정상), BaseY 가 없으면 고도 점검 없음",
			function()
				local _, high = Flight.checkStep(CFG, fresh(), input(pos(0, 100, 0), 100, { BaseY = -700 }))
				expect(high.Altitude).toBe(800)
				expect(high.Reason).toBe("Altitude")
				local _, offset = Flight.checkStep(
					CFG,
					Flight.newCheck(pos(0, 2000, 0), 0),
					input(pos(0, 2000, 0), 100, { BaseY = 1500 })
				)
				expect(offset.ForceLand).toBe(false)
				local _, none = Flight.checkStep(CFG, fresh(), input(pos(0, 99999, 0), 100, { BaseY = "<nil>" }))
				expect(none.Altitude).toBeNil()
				expect(none.Reason).toBeNil()
			end
		)

		t.test("위치가 유한하지 않으면 즉시 Invalid(경과 시간이 0 이어도)", function()
			for _, bad in { pos(0 / 0, 0, 0), pos(0, math.huge, 0), pos(0, 0, -math.huge) } do
				local _, verdict = Flight.checkStep(CFG, fresh(), input(bad, 0))
				expect(verdict.ForceLand).toBe(true)
				expect(verdict.Reason).toBe("Invalid")
				expect(verdict.ReturnTo).toEqual(ORIGIN)
			end
		end)

		t.test("경과 시간이 0 이하면 아무것도 하지 않는다(상태 그대로, 착륙 없음)", function()
			local check = fresh()
			for _, now in { 0, -1 } do
				local after, verdict = Flight.checkStep(CFG, check, input(pos(99999, 99999, 0), now))
				expect(verdict.ForceLand).toBe(false)
				expect(after).toEqual(check)
			end
		end)

		t.test("고도 위반이 속도 위반보다 먼저 판정된다", function()
			local _, verdict = Flight.checkStep(CFG, fresh(), input(pos(9000, 800, 0), 0.5))
			expect(verdict.Reason).toBe("Altitude")
		end)

		t.test("입력(check·input)은 바뀌지 않는다", function()
			local check = fresh()
			local snapshot = TableUtil.deepCopy(check)
			local data = input(pos(75, 100, 0), 0.5)
			local dataSnapshot = TableUtil.deepCopy(data)
			Flight.checkStep(CFG, check, data)
			Flight.checkStep(CFG, check, input(pos(5000, 100, 0), 0.5))
			expect(check).toEqual(snapshot)
			expect(data).toEqual(dataSnapshot)
		end)

		t.test("WalkSpeed 가 클수록 한도가 커진다(Total 은 MaxSpeed 로 상한)", function()
			local slow = select(2, Flight.checkStep(CFG, fresh(), input(pos(120, 100, 0), 0.5, { WalkSpeed = 30 })))
			local fast = select(2, Flight.checkStep(CFG, fresh(), input(pos(120, 100, 0), 0.5, { WalkSpeed = 80 })))
			expect(slow.Violations).toBe(1)
			expect(fast.Violations).toBe(0)
		end)
	end)

	t.describe("지상 속도 groundWalkSpeed·클라이언트 비행 유지 shouldBeFlying", function()
		t.test(
			"비행 가능 서식지만 × GroundSpeedMultiplier, 육지·바다형과 비행 꺼짐은 그대로",
			function()
				expect(Flight.groundWalkSpeed(CFG, true, 40)).toBe(20)
				expect(Flight.groundWalkSpeed(CFG, false, 40)).toBe(40)
				local off = TableUtil.deepCopy(CFG)
				off.Enabled = false
				expect(Flight.groundWalkSpeed(off, true, 40)).toBe(40)
			end
		)

		t.test("shouldBeFlying: 플래그가 true(불리언) ∧ 생존 ∧ 몸", function()
			expect(Flight.shouldBeFlying(true, true, true)).toBe(true)
			expect(Flight.shouldBeFlying(true, false, true)).toBe(false)
			expect(Flight.shouldBeFlying(true, true, false)).toBe(false)
			for _, flag in { false, "true", 1, {} } do
				expect(Flight.shouldBeFlying(flag, true, true)).toBe(false)
			end
			expect(Flight.shouldBeFlying(nil, true, true)).toBe(false)
		end)
	end)

	t.describe(
		"실제 Config.Monster.Flight 와의 정합(정상 비행은 서버 점검에 걸리지 않는다)",
		function()
			local Real = MonsterConfig.Flight

			t.test(
				"최대 입력(대각선 + 상승)의 속도 크기는 limits.Total 이하라 점검 한도(× SpeedTolerance) 안이다",
				function()
					for _, walkSpeed in { 0, 10, 36, 50.4, 90, 400 } do
						local limits = Flight.limits(Real, walkSpeed)
						local v = Flight.targetVelocity(
							Real,
							{ MoveX = 1, MoveZ = 1, Up = 1, Speed = limits.Horizontal, Altitude = 10 }
						)
						local magnitude = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
						expect(magnitude).toBeLessThanOrEqual(limits.Total * (1 + 1e-9))
						expect(magnitude).toBeLessThan(limits.Total * Real.SpeedTolerance + 1e-9)
					end
				end
			)

			t.test(
				"한도 속도로 점검 간격마다 날아도 ViolationTicks 번이 아니라 한 번도 위반하지 않는다",
				function()
					local limits = Flight.limits(Real, 50)
					local check = Flight.newCheck(pos(0, 100, 0), 0)
					for tick = 1, 20 do
						local travelled = limits.Horizontal * Real.CheckInterval * tick
						local verdict
						check, verdict = Flight.checkStep(Real, check, {
							Position = pos(travelled, 100, 0),
							Now = Real.CheckInterval * tick,
							WalkSpeed = 50,
							BaseY = 0,
						})
						expect(verdict.ForceLand).toBe(false)
						expect(verdict.Violations).toBe(0)
					end
				end
			)

			t.test(
				"클라이언트가 멈추는 고도(MaxAltitude)는 서버 강제 착륙 고도(+ AltitudeMargin) 아래다",
				function()
					local check = Flight.newCheck(pos(0, Real.MaxAltitude, 0), 0)
					local _, verdict = Flight.checkStep(
						Real,
						check,
						{ Position = pos(0, Real.MaxAltitude, 0), Now = 1, WalkSpeed = 50, BaseY = 0 }
					)
					expect(verdict.ForceLand).toBe(false)
					expect(Real.AltitudeMargin).toBeGreaterThan(0)
				end
			)

			t.test("실제 Config 로 토글·강제 착륙 잠금이 동작한다", function()
				local code, state = Flight.tryToggle(Real, Flight.newState(), toggleInput({ Now = 10 }))
				expect(code).toBe("Ok")
				expect(state.Flying).toBe(true)
				local landed = Flight.forceLand(Real, state, 20)
				expect(landed.LockedUntil).toBe(20 + Real.ForcedLockSeconds)
			end)
		end
	)
end
