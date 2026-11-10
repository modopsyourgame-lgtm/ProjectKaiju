--!nonstrict
-- 6c단계 air-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   AircraftDrive    : 최저 비행 속도 삭제·지상 모드 삭제(이륙 전 기수 허용)·지상 판정 삭제·지면 마찰 삭제·고도 한계 삭제(전투기 하드·부드러운 천장, 헬기)·맵 가장자리 삭제(x·z)·헬기 지면 하강 불가 삭제·선회 부호 반전
--   AircraftCheck    : 3차원 점검의 수직 성분 삭제·낙하 예외 삭제·낙하 속도 상한 삭제·고도 하한·상한 삭제·맵 경계 삭제·위반 중 기준 갱신·연속 횟수 무시·예산 상한 삭제
--   AircraftCrash    : 충돌 안전 한도 삭제·허용 변화량 삭제·수직(아래로) 손실 분기 삭제·반복 쿨다운 삭제·Enabled 무시·피해 배율 삭제
--   VehicleWeapon    : 고정 포 원뿔 한계 삭제·원뿔 축 기울임 무시·clamp 가 항상 포탑 분기·cycleSlot 고정
--   AircraftHudState : 운전석 검사 삭제(승객에게 보임)·무기 전환 슬롯 수 무시·고도 경고 임계값 / VehicleUiState: ExitKey 무시
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect

	local LOGIC = "src/shared/Logic/"
	local DT = 1 / 60

	local FIXED = {
		MaxSpeed = 220,
		MinFlightSpeed = 70,
		TakeoffSpeed = 85,
		Acceleration = 55,
		Deceleration = 25,
		GroundFriction = 20,
		Brake = 70,
		PitchRate = 55,
		PitchUpLimit = 60,
		PitchDownLimit = 70,
		AutoLevelRate = 30,
		TurnRate = 70,
		BankAngle = 60,
		RollRate = 150,
		GroundTurnRate = 35,
		GroundTurnFullSpeedRatio = 0.5,
		TakeoffPitchLimit = 15,
		GroundContactHeight = 3,
	}
	local ROTARY = {
		MaxSpeed = 95,
		ReverseRatio = 0.4,
		Acceleration = 35,
		Deceleration = 30,
		ClimbSpeed = 36,
		DescendSpeed = 24,
		VerticalAcceleration = 45,
		TurnRate = 70,
		TiltAngle = 18,
		BankAngle = 12,
		AttitudeRate = 60,
		GroundContactHeight = 3,
	}
	local ACFG = {
		Altitude = { MaxHeight = 600, MaxMargin = 40, MinHeight = -8, WarnMargin = 60 },
		Bounds = { EdgeMargin = 150, EdgeBrake = 170, ServerMargin = 300 },
		Check = {
			CheckInterval = 0.25,
			SpeedTolerance = 1.5,
			StallAllowanceSeconds = 2,
			ViolationTicks = 4,
			FallSpeed = 260,
		},
	}
	local CRASH = {
		Enabled = true,
		AllowanceFactor = 1,
		SafeHorizontalLoss = 40,
		SafeVerticalLoss = 28,
		DamagePerSpeed = 16,
		RepeatCooldown = 0.75,
	}

	local function vec(x, y, z)
		return { x = x, y = y, z = z }
	end

	-- 검사를 돌려 true 를 돌려주면 통과. 오류로 죽으면 실패
	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	-- 원본은 통과하고 변이체는 실패해야 한다
	local function expectKilled(file, find, replace, check)
		expect(passes(check, Mutate.original(LOGIC .. file))).toBe(true)
		expect(passes(check, Mutate.load(LOGIC .. file, find, replace))).toBe(false)
	end

	----------------------------------------------------------------------
	-- AircraftDrive
	----------------------------------------------------------------------
	local function run(Drive, model, stats, state, input, ctx, count, dt, scale)
		local output
		for _ = 1, count do
			state, output = Drive.step(ACFG, model, stats, scale, state, input, ctx, dt or DT)
		end
		return state, output
	end
	local function air(extra)
		local ctx = { Clearance = nil, Altitude = 200, X = 0, Z = 0 }
		for key, value in extra or {} do
			ctx[key] = value
		end
		return ctx
	end
	local function ground()
		return air({ Clearance = 0, Altitude = 0 })
	end
	local function newFixed(Drive, speed, extra)
		local state = Drive.newState("FixedWing", 0, 0, 0, speed)
		for key, value in extra or {} do
			state[key] = value
		end
		return state
	end
	local function newRotary(Drive, extra)
		local state = Drive.newState("Rotary", 0, 0, 0, 0)
		for key, value in extra or {} do
			state[key] = value
		end
		return state
	end

	t.describe("AircraftDrive 변이", function()
		local DRIVE_CASES = {
			{
				"최저 비행 속도 삭제: 공중에서 후진 입력을 오래 눌러 최저 속도 아래로 내려간다",
				"speed = math.min(math.max(speed, minFlight), maxSpeed)",
				"speed = math.min(speed, maxSpeed)",
				function(Drive)
					local state = run(
						Drive,
						"FixedWing",
						FIXED,
						newFixed(Drive, 100),
						{ Throttle = -1, Steer = 0, Lift = 0 },
						air(),
						1200
					)
					return state.Speed >= FIXED.MinFlightSpeed - 1e-9
				end,
			},
			{
				"지상 모드 삭제(이륙 전 기수 허용): 이륙 속도 전에도 기수가 올라간다",
				"if speed < takeoff then",
				"if false then",
				function(Drive)
					local state, output = run(
						Drive,
						"FixedWing",
						FIXED,
						newFixed(Drive, 40),
						{ Throttle = 0, Steer = 0, Lift = 1 },
						ground(),
						20
					)
					return state.Pitch == 0 and output.Velocity.y == 0
				end,
			},
			{
				"지상 판정 삭제: 활주로(지면 거리 0)에서 공중 규칙(최저 속도)을 적용한다",
				"local grounded = isFinite(clearance)",
				"local grounded = false and isFinite(clearance)",
				function(Drive)
					local state, output = run(
						Drive,
						"FixedWing",
						FIXED,
						newFixed(Drive, 0),
						{ Throttle = 1, Steer = 0, Lift = 0 },
						ground(),
						60
					)
					return output.Grounded == true and math.abs(state.Speed - FIXED.Acceleration) < 1e-6
				end,
			},
			{
				"지면 마찰 삭제: 지상에서 추력 없이도 속도가 줄지 않는다",
				"speed = speed - friction * dt",
				"speed = speed",
				function(Drive)
					local state = run(
						Drive,
						"FixedWing",
						FIXED,
						newFixed(Drive, 60),
						{ Throttle = 0, Steer = 0, Lift = 0 },
						ground(),
						600
					)
					return state.Speed == 0
				end,
			},
			{
				"고도 한계 삭제(전투기 하드): 최고 고도에서 이미 든 기수가 그대로다",
				"pitch = math.min(pitch, 0)",
				"pitch = pitch",
				function(Drive)
					local state = newFixed(Drive, 120, { Pitch = math.rad(30) })
					local _, output = Drive.step(
						ACFG,
						"FixedWing",
						FIXED,
						nil,
						state,
						{ Throttle = 0, Steer = 0, Lift = 1 },
						air({ Altitude = ACFG.Altitude.MaxHeight }),
						DT
					)
					return output.Pitch <= 0 and output.Velocity.y <= 0
				end,
			},
			{
				"고도 한계 삭제(전투기 부드러운 천장): 최고 고도로 급상승하면 수직 속도가 한 프레임에 사라진다",
				"pitch = math.min(pitch, math.max(cap, state.Pitch - CEILING_DESCENT_FACTOR * pitchRate * dt))",
				"pitch = pitch",
				function(Drive)
					local state = newFixed(Drive, 150)
					local height, previousVy, biggestDrop = 450, 0, 0
					for _ = 1, 600 do
						local output
						state, output = Drive.step(
							ACFG,
							"FixedWing",
							FIXED,
							nil,
							state,
							{ Throttle = 1, Steer = 0, Lift = 1 },
							air({ Altitude = height }),
							DT
						)
						height += output.Velocity.y * DT
						biggestDrop = math.max(biggestDrop, previousVy - output.Velocity.y)
						previousVy = output.Velocity.y
					end
					return biggestDrop < 8 and height <= ACFG.Altitude.MaxHeight + 1
				end,
			},
			{
				"고도 한계 삭제(헬기): 최고 고도에서도 계속 상승한다",
				"targetVy = math.min(targetVy, 0)",
				"targetVy = targetVy",
				function(Drive)
					local state = run(
						Drive,
						"Rotary",
						ROTARY,
						newRotary(Drive),
						{ Throttle = 0, Steer = 0, Lift = 1 },
						air({ Altitude = ACFG.Altitude.MaxHeight }),
						120
					)
					return state.Vy <= 0
				end,
			},
			{
				"맵 가장자리 삭제(x): 동쪽 가장자리에서 바깥(+X)으로 계속 간다",
				"if (ctx.X >= inner and vx > 0) or (ctx.X <= -inner and vx < 0) then",
				"if false then",
				function(Drive)
					local state = newFixed(Drive, 120, { Yaw = -math.pi / 2 })
					local _, output = Drive.step(
						ACFG,
						"FixedWing",
						FIXED,
						nil,
						state,
						{ Throttle = 0, Steer = 0, Lift = 0 },
						air({ X = 1000, Half = 1000 }),
						DT
					)
					return output.Velocity.x == 0
				end,
			},
			{
				"맵 가장자리 삭제(z): 북쪽 가장자리에서 바깥(-Z)으로 계속 간다",
				"if (ctx.Z >= inner and vz > 0) or (ctx.Z <= -inner and vz < 0) then",
				"if false then",
				function(Drive)
					local state = newFixed(Drive, 120)
					local _, output = Drive.step(
						ACFG,
						"FixedWing",
						FIXED,
						nil,
						state,
						{ Throttle = 0, Steer = 0, Lift = 0 },
						air({ Z = -1000, Half = 1000 }),
						DT
					)
					return output.Velocity.z == 0
				end,
			},
			{
				"헬기 지면 하강 불가 삭제: 지면에서 내려가려는 수직 속도가 남는다",
				"vy = math.max(vy, 0)",
				"vy = vy",
				function(Drive)
					local state = newRotary(Drive, { Vy = -20 })
					local after = run(
						Drive,
						"Rotary",
						ROTARY,
						state,
						{ Throttle = 0, Steer = 0, Lift = -1 },
						air({ Clearance = 0, Altitude = 0 }),
						30
					)
					return after.Vy >= 0
				end,
			},
			{
				"선회 부호 반전: 오른쪽 입력(Steer +1)이 왼쪽으로 돈다",
				"yaw = yaw - input.Steer * turnRate * dt",
				"yaw = yaw + input.Steer * turnRate * dt",
				function(Drive)
					local state, output = run(
						Drive,
						"FixedWing",
						FIXED,
						newFixed(Drive, 120),
						{ Throttle = 0, Steer = 1, Lift = 0 },
						air(),
						30
					)
					return state.Yaw < 0 and output.Velocity.x > 0
				end,
			},
		}
		for _, case in DRIVE_CASES do
			t.test(case[1], function()
				expectKilled("AircraftDrive.luau", case[2], case[3], case[4])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- AircraftCheck
	----------------------------------------------------------------------
	local FIGHTER_MAX = 220
	local HELI_MAX = 101.6
	local TICK = ACFG.Check.CheckInterval
	local ORIGIN = vec(0, 100, 0)

	local function checkStep(Check, check, position, now, extra)
		local input = { Position = position, Now = now, MaxSpeed = FIGHTER_MAX, BaseY = 0, Half = 1000 }
		for key, value in extra or {} do
			input[key] = value
		end
		return Check.checkStep(ACFG, check, input)
	end

	-- 같은 속도로 count 틱 직진. 반환 (check, 마지막 verdict)
	local function fly(Check, start, velocity, count, extra)
		local check = Check.newCheck(start, 0)
		local position = start
		local verdict
		for index = 1, count do
			position =
				vec(position.x + velocity.x * TICK, position.y + velocity.y * TICK, position.z + velocity.z * TICK)
			check, verdict = checkStep(Check, check, position, TICK * index, extra)
			if verdict.Stop then
				break
			end
		end
		return check, verdict
	end

	t.describe("AircraftCheck 변이", function()
		local CHECK_CASES = {
			{
				"3차원 점검의 수직 성분 삭제: 한도를 넘는 속도로 수직 상승해도 위반이 아니다",
				"local up = math.max(0, dy)",
				"local up = 0",
				function(Check)
					local _, verdict = checkStep(
						Check,
						Check.newCheck(ORIGIN, 0),
						vec(0, 100 + FIGHTER_MAX * 1.5 * TICK * 1.5, 0),
						TICK,
						{ BaseY = false }
					)
					return verdict.Violations == 1
				end,
			},
			{
				"낙하 예외 삭제: 헬기 한도로 자유낙하(FallSpeed 이하)하면 오탐으로 멈춘다",
				"local downCharged = math.max(0, down - fallSpeed * elapsed)",
				"local downCharged = down",
				function(Check)
					local _, verdict = fly(
						Check,
						vec(0, 900, 0),
						vec(0, -ACFG.Check.FallSpeed * 0.9, 0),
						12,
						{ MaxSpeed = HELI_MAX, BaseY = false }
					)
					return verdict.Stop == false
				end,
			},
			{
				"낙하 속도 상한 삭제: 중력보다 훨씬 빠르게 내리꽂아도 위반이 아니다",
				"if distance3 > credit or down > fallCredit then",
				"if distance3 > credit then",
				function(Check)
					local _, verdict = fly(
						Check,
						vec(0, 5000, 0),
						vec(0, -ACFG.Check.FallSpeed * 2.5, 0),
						ACFG.Check.ViolationTicks,
						{ MaxSpeed = 100000, BaseY = false }
					)
					return verdict.Stop == true and verdict.Reason == Check.Reason.Speed
				end,
			},
			{
				"고도 하한 삭제: 지면 아래로 파고들어도 즉시 정지하지 않는다",
				"or height < minHeight",
				"or false",
				function(Check)
					local _, verdict = checkStep(
						Check,
						Check.newCheck(vec(0, 5, 0), 0),
						vec(0, ACFG.Altitude.MinHeight - 0.5, 0),
						TICK
					)
					return verdict.Stop == true and verdict.Reason == Check.Reason.Altitude
				end,
			},
			{
				"고도 상한 삭제: 최고 고도 + 여유를 넘어도 즉시 정지하지 않는다",
				"height > maxHeight + maxMargin",
				"false",
				function(Check)
					local top = ACFG.Altitude.MaxHeight + ACFG.Altitude.MaxMargin
					local _, verdict = checkStep(
						Check,
						Check.newCheck(vec(0, top - 1, 0), 0),
						vec(0, top + 0.5, 0),
						TICK,
						{ MaxSpeed = 100000 }
					)
					return verdict.Stop == true and verdict.Reason == Check.Reason.Altitude
				end,
			},
			{
				"맵 경계 삭제: 맵 밖 한참 멀리 가도 즉시 정지하지 않는다",
				"if math.abs(position.x) > limit or math.abs(position.z) > limit then",
				"if false then",
				function(Check)
					local out = 1000 + ACFG.Bounds.ServerMargin + 1
					local _, verdict =
						checkStep(Check, Check.newCheck(ORIGIN, 0), vec(out, 100, 0), TICK, { MaxSpeed = 100000 })
					return verdict.Stop == true and verdict.Reason == Check.Reason.Bounds
				end,
			},
			{
				"위반 중 기준 갱신: 순간 이동한 자리에 머물면 다음 틱부터 정상으로 받아들인다",
				"local violations = check.Violations + 1",
				"lastGood = position\n\t\tlocal violations = check.Violations + 1",
				function(Check)
					local check = Check.newCheck(ORIGIN, 0)
					local verdict
					for index = 1, ACFG.Check.ViolationTicks do
						check, verdict = checkStep(Check, check, vec(1200, 100, 0), TICK * index)
					end
					return verdict.Stop == true and verdict.Reason == Check.Reason.Speed
				end,
			},
			{
				"연속 횟수 무시: 한 번의 위반만으로 즉시 정지한다",
				"if violations >= violationTicks then",
				"if true then",
				function(Check)
					local check, verdict = checkStep(Check, Check.newCheck(ORIGIN, 0), vec(1200, 100, 0), TICK)
					if verdict.Stop then
						return false
					end
					check, verdict = checkStep(Check, check, vec(10, 100, 0), TICK * 2)
					return verdict.Stop == false and verdict.Violations == 0
				end,
			},
			{
				"예산 상한 삭제: 오래 쉬었다 한 번에 아주 멀리 가도 위반이 아니다",
				", limit * stallSeconds)",
				", math.huge)",
				function(Check)
					local _, verdict = checkStep(Check, Check.newCheck(ORIGIN, 0), vec(900, 100, 0), 100)
					return verdict.Violations == 1
				end,
			},
		}
		for _, case in CHECK_CASES do
			t.test(case[1], function()
				expectKilled("AircraftCheck.luau", case[2], case[3], case[4])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- AircraftCrash
	----------------------------------------------------------------------
	local function crashStep(Crash, before, after, cfg, dynamics, dt)
		local state = Crash.newState(before, 10)
		return Crash.step(
			cfg or CRASH,
			state,
			{ Velocity = after, Now = 10 + (dt or 0.25), Dynamics = dynamics or { MaxDecel = 0, TurnRate = 0 } }
		)
	end

	t.describe("AircraftCrash 변이", function()
		local CRASH_CASES = {
			{
				"충돌 안전 한도 삭제: 안전 한도 이하의 작은 속도 손실(스침)도 피해가 된다",
				"local severity = math.max(0, lossH - safeH) + math.max(0, lossV - safeV)",
				"local severity = lossH + lossV",
				function(Crash)
					local _, small = crashStep(Crash, vec(100, 0, 0), vec(80, 0, 0))
					local _, soft = crashStep(Crash, vec(50, -20, 0), vec(50, 0, 0))
					local _, hard = crashStep(Crash, vec(100, 0, 0), vec(0, 0, 0))
					return small.Impact == false
						and soft.Impact == false
						and hard.Impact == true
						and hard.Damage == 60 * 16
				end,
			},
			{
				"허용 변화량 삭제: 정상 급제동·선회가 충돌로 오탐된다",
				"local allow = allowanceFactor * dt * (maxDecel + previousSpeed3 * turnRate)",
				"local allow = 0",
				function(Crash)
					-- 허용 = 0.5 × 100 = 50: 손실 90 - 50 = 40 = 안전 한도(피해 없음)
					local _, braking =
						crashStep(Crash, vec(200, 0, 0), vec(110, 0, 0), nil, { MaxDecel = 100, TurnRate = 0 }, 0.5)
					return braking.Impact == false
				end,
			},
			{
				"수직(아래로) 손실 분기 삭제: 지면 직격(아래로 가다 멈춤)이 피해 없음",
				"if previous.y < 0 then",
				"if false then",
				function(Crash)
					local _, hit = crashStep(Crash, vec(50, -150, 0), vec(50, 0, 0))
					return hit.Impact == true and hit.LossV == 150
				end,
			},
			{
				"반복 쿨다운 삭제: 쿨다운 안의 추가 충돌도 피해가 된다",
				"local impact = severity > 0 and (lastImpactAt == nil or now - lastImpactAt >= cooldown)",
				"local impact = severity > 0",
				function(Crash)
					local state = { Velocity = vec(100, 0, 0), At = 1.5, LastImpactAt = 1.25 }
					local _, result = Crash.step(
						CRASH,
						state,
						{ Velocity = vec(0, 0, 0), Now = 1.75, Dynamics = { MaxDecel = 0, TurnRate = 0 } }
					)
					return result.Impact == false and result.Damage == 0
				end,
			},
			{
				"Enabled 무시: 꺼져 있어도 충돌 피해를 준다",
				'local enabled = type(cfg) == "table" and cfg.Enabled == true',
				"local enabled = true",
				function(Crash)
					local cfg = { Enabled = false }
					for key, value in CRASH do
						if key ~= "Enabled" then
							cfg[key] = value
						end
					end
					local _, result = crashStep(Crash, vec(100, 0, 0), vec(0, 0, 0), cfg)
					return result.Impact == false and result.Damage == 0
				end,
			},
			{
				"피해 배율 삭제: 피해가 속도 손실에 DamagePerSpeed 를 곱하지 않는다",
				"Damage = if impact then severity * damagePerSpeed else 0,",
				"Damage = if impact then severity else 0,",
				function(Crash)
					local _, result = crashStep(Crash, vec(100, 0, 0), vec(0, 0, 0))
					return result.Damage == result.Severity * CRASH.DamagePerSpeed
				end,
			},
		}
		for _, case in CRASH_CASES do
			t.test(case[1], function()
				expectKilled("AircraftCrash.luau", case[2], case[3], case[4])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- VehicleWeapon(6c 추가)
	----------------------------------------------------------------------
	local MOUNT = {
		PivotOffset = { 0, 0, -3 },
		MuzzleLength = 5,
		YawMin = -30,
		YawMax = 30,
		PitchMin = -30,
		PitchMax = 30,
		ConeHalfAngle = 10,
		ConeAxisPitch = 0,
	}

	local function angleBetween(a, b)
		return math.deg(math.acos(math.clamp(a.x * b.x + a.y * b.y + a.z * b.z, -1, 1)))
	end

	t.describe("VehicleWeapon 변이", function()
		local WEAPON_CASES = {
			{
				"고정 포 원뿔 한계 삭제: 원뿔 밖 방향이 잘리지 않는다",
				"if theta <= half + CLAMP_EPSILON then",
				"if true then",
				function(Weapon)
					local aim = Weapon.clampFixed(MOUNT, { x = 1, y = 0, z = 0 })
					return aim.Clamped == true and math.abs(angleBetween(aim.Dir, { x = 0, y = 0, z = -1 }) - 10) < 1e-9
				end,
			},
			{
				"원뿔 축 기울임 무시: 아래로 기운 축의 원뿔이 정면 축으로 계산된다",
				"local axis = VehicleWeapon.dirOf(0, axisPitch)",
				"local axis = VehicleWeapon.dirOf(0, 0)",
				function(Weapon)
					local mount = table.clone(MOUNT)
					mount.ConeAxisPitch = -30
					mount.ConeHalfAngle = 10
					local axis = Weapon.dirOf(0, -30)
					return Weapon.clampFixed(mount, axis).Clamped == false
						and Weapon.clampFixed(mount, Weapon.dirOf(0, 0)).Clamped == true
				end,
			},
			{
				"clamp 가 항상 포탑 분기: 고정 무기가 상자(넓은 한계)로만 잘린다",
				"if turret == true then",
				"if true then",
				function(Weapon)
					local dir = Weapon.dirOf(20, 0) -- 상자(±30) 안, 원뿔(10도) 밖
					return Weapon.clamp(false, MOUNT, dir).Clamped == true
						and Weapon.clamp(true, MOUNT, dir).Clamped == false
				end,
			},
			{
				"cycleSlot 고정: 다음·이전 입력에도 슬롯이 바뀌지 않는다",
				"return (from - 1 + delta) % total + 1",
				"return from",
				function(Weapon)
					return Weapon.cycleSlot(2, 1, 1) == 2
						and Weapon.cycleSlot(2, 2, 1) == 1
						and Weapon.cycleSlot(3, 1, -1) == 3
				end,
			},
		}
		for _, case in WEAPON_CASES do
			t.test(case[1], function()
				expectKilled("VehicleWeapon.luau", case[2], case[3], case[4])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- AircraftHudState · VehicleUiState.hudCompute
	----------------------------------------------------------------------
	local STRINGS = {
		Aircraft = {
			Status = "ALT %d SPD %d",
			StateGround = "ground",
			StateAir = "air",
			CeilingWarning = "ceiling",
			UpFixedWing = "pitch up",
			DownFixedWing = "pitch down",
			UpRotary = "up",
			DownRotary = "down",
			SwitchButton = "switch",
			HintFixedWing = "%s %s %s %s %s",
			HintRotary = "%s %s %s %s %s",
			KeyNames = { Space = "Space" },
		},
		Vehicle = {
			RoleDriver = "driver",
			RolePassenger = "passenger",
			Speed = "%d",
			Health = "%d/%d",
			HintPc = "[%s]",
			ExitKey = "Space",
			KeyNames = { Space = "Space", X = "X" },
		},
	}
	local HUD_CFG = {
		Altitude = ACFG.Altitude,
		Client = { Keys = { Ascend = "Space", Descend = "LeftControl", Exit = "X", Slot = { "One", "Two" } } },
	}
	local function hudInput(extra)
		local input = {
			Role = "Driver",
			FlightModel = "FixedWing",
			Speed = 100,
			Altitude = 100,
			Grounded = false,
			IsTouch = true,
			SlotCount = 2,
			SpeedDisplayScale = 1,
			Cfg = HUD_CFG,
			Strings = STRINGS,
		}
		for key, value in extra or {} do
			input[key] = value
		end
		return input
	end

	t.describe("HUD 변이", function()
		local HUD_CASES = {
			{
				"AircraftHudState 운전석 검사 삭제: 승객에게도 항공 HUD 가 보인다",
				"AircraftHudState.luau",
				'local visible = input.Role == "Driver" and (fixedWing or model == "Rotary")',
				'local visible = (fixedWing or model == "Rotary")',
				function(Module)
					return Module.compute(hudInput({ Role = "Passenger" })).Visible == false
						and Module.compute(hudInput()).Visible == true
				end,
			},
			{
				"AircraftHudState 무기 전환 슬롯 수 무시: 슬롯이 하나여도 전환 버튼이 보인다",
				"AircraftHudState.luau",
				"input.SlotCount >= 2",
				"input.SlotCount >= 0",
				function(Module)
					return Module.compute(hudInput({ SlotCount = 1 })).SwitchVisible == false
						and Module.compute(hudInput({ SlotCount = 2 })).SwitchVisible == true
				end,
			},
			{
				"AircraftHudState 고도 경고 임계값 변경: 경고선에 닿아도 경고가 없다",
				"AircraftHudState.luau",
				"(altitude :: number) >= ceiling,",
				"(altitude :: number) >= ceiling + 1000,",
				function(Module)
					local threshold = ACFG.Altitude.MaxHeight - ACFG.Altitude.WarnMargin
					return Module.compute(hudInput({ Altitude = threshold })).CeilingWarn == true
						and Module.compute(hudInput({ Altitude = threshold - 1 })).CeilingWarn == false
				end,
			},
			{
				"VehicleUiState ExitKey 무시: 항공기 운전석의 PC 하차 안내가 여전히 Space 다",
				"VehicleUiState.luau",
				'if type(input.ExitKey) == "string" and input.ExitKey ~= ""',
				"if false",
				function(Module)
					local base = {
						Role = "Driver",
						SpeedStuds = 5,
						Health = 10,
						MaxHealth = 10,
						IsTouch = false,
						Cfg = { Client = { SpeedDisplayScale = 1 } },
						Ui = { HealthLowFraction = 0.25 },
						Strings = STRINGS,
					}
					local withKey = Module.hudCompute({
						Role = base.Role,
						SpeedStuds = base.SpeedStuds,
						Health = base.Health,
						MaxHealth = base.MaxHealth,
						IsTouch = base.IsTouch,
						Cfg = base.Cfg,
						Ui = base.Ui,
						Strings = base.Strings,
						ExitKey = "X",
					})
					return withKey.HintText == "[X]" and Module.hudCompute(base).HintText == "[Space]"
				end,
			},
		}
		for _, case in HUD_CASES do
			t.test(case[1], function()
				expectKilled(case[2], case[3], case[4], case[5])
			end)
		end
	end)
end
