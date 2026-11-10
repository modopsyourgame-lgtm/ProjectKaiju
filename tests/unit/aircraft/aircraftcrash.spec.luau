--!nonstrict
-- 6c단계 air-logic: Logic/AircraftCrash(충돌 추정·피해). 계약: docs/stages/stage-6c.md §3.3·§9.2, 결정 D-164.
-- 사양 문장 "서버 권한: 데미지는 서버에서만 확정"(항공 조종은 클라이언트 물리 → 서버가 점검 틱 사이의 속도 급감으로 충돌을 추정): 정상 착륙·이륙 활주·급강하 회복·제동·선회는 피해 없음,
-- 지면·벽 직격은 속도에 비례한 피해, 안전 한도 경계, 반복 쿨다운, Enabled = false, 비유한·dt <= 0.
-- 정상 비행 시나리오는 AircraftDrive.step(+ 단순한 지면 충돌)으로 만든 속도를 서버 표본 간격(CheckInterval)으로 뽑아 확인한다.
return function(t)
	local expect = t.expect
	local AircraftCrash = t.load("shared/Logic/AircraftCrash")
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local Aircraft = t.load("shared/Config/Aircraft")
	local VehicleConfig = t.load("shared/Config/Vehicle")

	local function vec(x, y, z)
		return { x = x, y = y, z = z }
	end

	----------------------------------------------------------------------
	-- 경계값 시험: 이 파일의 고정 설정(Config 를 조정해도 경계가 같게)
	----------------------------------------------------------------------
	local CFG = {
		Enabled = true,
		AllowanceFactor = 1,
		SafeHorizontalLoss = 40,
		SafeVerticalLoss = 28,
		DamagePerSpeed = 16,
		RepeatCooldown = 0.75,
		Source = "AircraftCrash",
	}
	local NO_ALLOWANCE = { MaxDecel = 0, TurnRate = 0 }
	local DT = 0.25

	local function sample(velocityBefore, velocityAfter, extraCfg, dynamics, dt)
		local cfg = table.clone(CFG)
		for key, value in extraCfg or {} do
			cfg[key] = value
		end
		local state = AircraftCrash.newState(velocityBefore, 10)
		return AircraftCrash.step(
			cfg,
			state,
			{ Velocity = velocityAfter, Now = 10 + (dt or DT), Dynamics = dynamics or NO_ALLOWANCE }
		)
	end

	t.describe("newState", function()
		t.test("속도·시각을 복사하고 LastImpactAt 은 없다, 비유한 속도는 0 으로 시작", function()
			local velocity = vec(1, 2, 3)
			local state = AircraftCrash.newState(velocity, 5)
			expect(state).toEqual({ Velocity = vec(1, 2, 3), At = 5 })
			velocity.x = 9
			expect(state.Velocity.x).toBe(1)
			expect(state.LastImpactAt).toBeNil()
			expect(AircraftCrash.newState(vec(0 / 0, 0, 0), 5).Velocity).toEqual(vec(0, 0, 0))
		end)
	end)

	t.describe("수평 속력 손실: 안전 한도(SafeHorizontalLoss) 초과분 × DamagePerSpeed", function()
		t.test(
			"안전 한도 이하(경계 포함)의 손실은 피해 없고, 1 넘으면 그만큼 피해",
			function()
				local _, atLimit = sample(vec(100, 0, 0), vec(60, 0, 0))
				expect(atLimit.Impact).toBe(false)
				expect(atLimit.Damage).toBe(0)
				expect(atLimit.Severity).toBe(0)
				expect(atLimit.LossH).toBe(40)
				local state, over = sample(vec(100, 0, 0), vec(59, 0, 0))
				expect(over.Impact).toBe(true)
				expect(over.Severity).toBe(1)
				expect(over.Damage).toBe(16)
				expect(state.LastImpactAt).toBe(10 + DT)
				expect(state.Velocity).toEqual(vec(59, 0, 0))
				expect(state.At).toBe(10 + DT)
			end
		)

		t.test("벽 직격(수평 속도 전부 상실)은 속도에 비례한 피해", function()
			local _, slow = sample(vec(100, 0, 0), vec(0, 0, 0))
			local _, fast = sample(vec(200, 0, 0), vec(0, 0, 0))
			expect(slow.Damage).toBe((100 - 40) * 16)
			expect(fast.Damage).toBe((200 - 40) * 16)
			expect(fast.Damage).toBeGreaterThan(slow.Damage)
			local _, diagonal = sample(vec(60, 30, 80), vec(0, 30, 0)) -- 수평 속력 100 → 0, 수직은 그대로
			expect(diagonal.LossH).toBe(100)
		end)

		t.test("속력이 늘거나 방향만 바뀌면(속도 벡터 회전) 손실이 아니다", function()
			local _, faster = sample(vec(100, 0, 0), vec(200, 0, 0))
			expect(faster.Impact).toBe(false)
			local _, turned = sample(vec(100, 0, 0), vec(0, 0, -100)) -- 수평 속력 그대로
			expect(turned.Impact).toBe(false)
			expect(turned.LossH).toBe(0)
		end)

		t.test(
			"허용 변화량 = AllowanceFactor × dt × (MaxDecel + 이전 속력 × TurnRate): 정상 제동·선회는 피해 없음",
			function()
				local dynamics = { MaxDecel = 100, TurnRate = 0.5 }
				-- allow = 0.25 × (100 + 200 × 0.5) = 50
				local _, within = sample(vec(200, 0, 0), vec(110, 0, 0), nil, dynamics) -- 손실 90 - 50 = 40 = 안전 한도
				expect(within.Impact).toBe(false)
				expect(within.LossH).toBe(40)
				local _, over = sample(vec(200, 0, 0), vec(109, 0, 0), nil, dynamics)
				expect(over.Impact).toBe(true)
				local _, doubled = sample(vec(200, 0, 0), vec(109, 0, 0), { AllowanceFactor = 2 }, dynamics) -- allow 100
				expect(doubled.Impact).toBe(false)
				-- 이전 속력은 3차원(수직 포함)이다: 수직 성분이 크면 허용도 크다
				local _, vertical = sample(vec(100, 0, 0), vec(10, 0, 0), nil, { MaxDecel = 0, TurnRate = 1 }) -- allow 25
				local _, tilted = sample(vec(100, 173.2, 0), vec(10, 173.2, 0), nil, { MaxDecel = 0, TurnRate = 1 }) -- 3차원 속력 200 → allow 50
				expect(tilted.LossH).toBeLessThan(vertical.LossH)
			end
		)
	end)

	t.describe("수직 속도 손실: 아래로 가던 기체가 멈추거나 튕김 = 큰 손실", function()
		t.test(
			"지면 직격(아래로 가다 멈춤)은 SafeVerticalLoss 초과분 × DamagePerSpeed, 경계 포함은 무피해",
			function()
				local _, soft = sample(vec(50, -28, 0), vec(50, 0, 0))
				expect(soft.Impact).toBe(false)
				expect(soft.LossV).toBe(28)
				local _, hard = sample(vec(50, -100, 0), vec(50, 0, 0))
				expect(hard.Impact).toBe(true)
				expect(hard.Severity).toBe(72)
				expect(hard.Damage).toBe(72 * 16)
				local _, justOver = sample(vec(50, -29, 0), vec(50, 0, 0))
				expect(justOver.Damage).toBe(16)
			end
		)

		t.test("튕김(아래 → 위)과 천장 충돌(위로 가다 멈춤·아래로 꺾임)도 손실", function()
			local _, bounce = sample(vec(50, -100, 0), vec(50, 60, 0))
			expect(bounce.LossV).toBe(100) -- 위로 튕긴 속도는 손실을 줄이지 않는다
			local _, ceiling = sample(vec(50, 100, 0), vec(50, 0, 0))
			expect(ceiling.LossV).toBe(100)
			expect(ceiling.Impact).toBe(true)
			local _, flipped = sample(vec(50, 100, 0), vec(50, -50, 0))
			expect(flipped.LossV).toBe(100)
		end)

		t.test(
			"강하 회복(아래로 남아 있음)·가속 낙하·수직 속도 증가는 손실이 감소분뿐이다",
			function()
				local _, recovering = sample(vec(50, -100, 0), vec(50, -90, 0))
				expect(recovering.LossV).toBe(10)
				expect(recovering.Impact).toBe(false)
				local _, falling = sample(vec(50, -100, 0), vec(50, -140, 0))
				expect(falling.LossV).toBe(0)
				local _, climbing = sample(vec(50, 20, 0), vec(50, 80, 0))
				expect(climbing.LossV).toBe(0)
				local _, level = sample(vec(50, 0, 0), vec(50, -80, 0)) -- 수평 → 급강하 시작(이전 vy 0)
				expect(level.LossV).toBe(0)
			end
		)

		t.test("수평·수직 손실은 합산된다(안전 한도 초과분의 합 × DamagePerSpeed)", function()
			local _, both = sample(vec(100, -100, 0), vec(0, 0, 0))
			expect(both.Severity).toBe((100 - 40) + (100 - 28))
			expect(both.Damage).toBe(both.Severity * 16)
		end)
	end)

	t.describe("반복 쿨다운·꺼짐·비정상 값", function()
		local function prior(lastImpactAt, at)
			return { Velocity = vec(100, 0, 0), At = at, LastImpactAt = lastImpactAt }
		end
		local function crashAt(state, now)
			return AircraftCrash.step(CFG, state, { Velocity = vec(0, 0, 0), Now = now, Dynamics = NO_ALLOWANCE })
		end

		t.test(
			"한 번 충돌로 본 뒤 RepeatCooldown 안의 추가 충돌은 무시(손실은 그대로 보고), 이후는 다시 충돌",
			function()
				local state, first = crashAt(prior(nil, 1), 1.25)
				expect(first.Impact).toBe(true)
				expect(state.LastImpactAt).toBe(1.25)
				local again = { Velocity = vec(100, 0, 0), At = 1.5, LastImpactAt = state.LastImpactAt }
				local kept, within = crashAt(again, 1.75) -- 0.5 < 0.75
				expect(within.Impact).toBe(false)
				expect(within.Damage).toBe(0)
				expect(within.Severity).toBeGreaterThan(0) -- 로그용 손실 값은 남는다
				expect(kept.LastImpactAt).toBe(1.25) -- 무시된 충돌은 쿨다운을 연장하지 않는다
				local _, edge = crashAt({ Velocity = vec(100, 0, 0), At = 1.75, LastImpactAt = 1.25 }, 2) -- 0.75 = 경계
				expect(edge.Impact).toBe(true)
			end
		)

		t.test("Enabled = false 면 충돌 없음(상태는 갱신)", function()
			local state, result = sample(vec(100, 0, 0), vec(0, 0, 0), { Enabled = false })
			expect(result.Impact).toBe(false)
			expect(result.Damage).toBe(0)
			expect(result.Severity).toBe(0)
			expect(state.Velocity).toEqual(vec(0, 0, 0))
			expect(state.At).toBe(10 + DT)
			local start = AircraftCrash.newState(vec(100, 0, 0), 0)
			local missing, missingResult = AircraftCrash.step(
				{},
				start,
				{ Velocity = vec(0, 0, 0), Now = 1, Dynamics = NO_ALLOWANCE }
			)
			expect(missingResult.Impact).toBe(false) -- Enabled 키가 없으면 꺼진 것
			expect(missing.Velocity.x).toBe(0)
		end)

		t.test("속도가 유한하지 않으면 충돌 없음·상태는 그대로(복사본)", function()
			local state = AircraftCrash.newState(vec(100, 0, 0), 10)
			for _, bad in { vec(0 / 0, 0, 0), vec(0, math.huge, 0), vec(0, 0, -math.huge) } do
				local after, result =
					AircraftCrash.step(CFG, state, { Velocity = bad, Now = 11, Dynamics = NO_ALLOWANCE })
				expect(result.Impact).toBe(false)
				expect(after).toEqual(state)
				expect(after ~= state).toBe(true)
			end
		end)

		t.test(
			"경과 시간이 0 이하이거나 시각이 비유한이면 아무것도 하지 않는다(상태 그대로)",
			function()
				local state = AircraftCrash.newState(vec(100, 0, 0), 10)
				for _, now in { 10, 9, 0 / 0, math.huge } do
					local after, result =
						AircraftCrash.step(CFG, state, { Velocity = vec(0, 0, 0), Now = now, Dynamics = NO_ALLOWANCE })
					expect(result.Impact).toBe(false)
					expect(after).toEqual(state)
				end
				local disabled, result = AircraftCrash.step(
					{ Enabled = false },
					state,
					{ Velocity = vec(0, 0, 0), Now = 9, Dynamics = NO_ALLOWANCE }
				)
				expect(result.Impact).toBe(false)
				expect(disabled.At).toBe(10) -- 꺼져 있어도 시계를 되감지 않는다
			end
		)

		t.test("입력(상태·속도)을 바꾸지 않고, 설정·Dynamics 오류는 오류", function()
			local state = AircraftCrash.newState(vec(100, 0, 0), 10)
			local velocity = vec(0, 0, 0)
			AircraftCrash.step(CFG, state, { Velocity = velocity, Now = 11, Dynamics = NO_ALLOWANCE })
			expect(state).toEqual({ Velocity = vec(100, 0, 0), At = 10 })
			expect(velocity).toEqual(vec(0, 0, 0))
			local broken = { Enabled = true, AllowanceFactor = 1 }
			expect(function()
				AircraftCrash.step(broken, state, { Velocity = velocity, Now = 11, Dynamics = NO_ALLOWANCE })
			end).toThrow("SafeHorizontalLoss")
			expect(function()
				AircraftCrash.step(CFG, state, { Velocity = velocity, Now = 11, Dynamics = { TurnRate = 1 } })
			end).toThrow("MaxDecel")
		end)
	end)

	----------------------------------------------------------------------
	-- 실제 Config + AircraftDrive 로 만든 비행: 정상 비행은 피해 없음, 직격은 피해
	----------------------------------------------------------------------
	local FRAME = 1 / 60
	local SAMPLE_FRAMES = math.max(1, math.floor(Aircraft.Check.CheckInterval / FRAME + 0.5))

	-- 비행 시뮬레이션: 클라이언트와 같은 순서(지면 거리·고도 → step → 속도 적용 → 실제 속도로 state 덮어쓰기)에 지면(y = 0)은 속도를 막는다.
	-- 반환: 충돌로 본 표본 목록(Result 들)·최저 고도·마지막 위치·마지막 상태·마지막 출력
	local function simulate(model, stats, seconds, start, controller)
		local state = AircraftDrive.newState(model, start.Yaw or 0, start.Pitch or 0, 0, start.Speed or 0)
		local position = vec(0, start.Y, 0)
		local forward = AircraftDrive.forwardOf(state.Yaw, state.Pitch)
		local velocity = if model == "FixedWing"
			then vec(forward.x * state.Speed, forward.y * state.Speed, forward.z * state.Speed)
			else vec(0, 0, 0)
		local dynamics = AircraftDrive.dynamics(model, stats, 1)
		local crash = AircraftCrash.newState(velocity, 0)
		local impacts, lowest, output = {}, position.y, nil
		local scale = start.Scale
		for frame = 1, math.floor(seconds / FRAME) do
			local now = frame * FRAME
			local context = {
				Clearance = if position.y <= Aircraft.Client.GroundProbeDistance then position.y else nil,
				Altitude = position.y,
				X = position.x,
				Z = position.z,
			}
			local input = controller(now, state, position, output)
			state, output = AircraftDrive.step(Aircraft, model, stats, scale, state, input, context, FRAME)
			velocity = vec(output.Velocity.x, output.Velocity.y, output.Velocity.z)
			if position.y + velocity.y * FRAME <= 0 then -- 지면이 막는다
				position.y = 0
				velocity.y = math.max(velocity.y, 0)
			else
				position.y += velocity.y * FRAME
			end
			position.x += velocity.x * FRAME
			position.z += velocity.z * FRAME
			lowest = math.min(lowest, position.y)
			-- 클라이언트는 실제 속도로 상태를 덮어쓴다
			local look = AircraftDrive.forwardOf(state.Yaw, state.Pitch)
			if model == "FixedWing" then
				state.Speed = math.max(0, velocity.x * look.x + velocity.y * look.y + velocity.z * look.z)
			else
				state.Speed = velocity.x * -math.sin(state.Yaw) + velocity.z * -math.cos(state.Yaw)
				state.Vy = velocity.y
			end
			if frame % SAMPLE_FRAMES == 0 then
				local result
				crash, result =
					AircraftCrash.step(Aircraft.Crash, crash, { Velocity = velocity, Now = now, Dynamics = dynamics })
				if result.Impact then
					table.insert(impacts, result)
				end
			end
		end
		return { Impacts = impacts, Lowest = lowest, Position = position, State = state, Output = output }
	end

	local FIGHTER = Aircraft.Stats.Mil_Fighter_T1
	local HELI = Aircraft.Stats.Mil_Heli_T1

	t.describe("전투기 정상 비행은 피해가 없다", function()
		t.test("이륙 활주(가속 → 이륙 속도에서 기수 올림 → 상승)", function()
			local run = simulate("FixedWing", FIGHTER, 14, { Y = 0 }, function(_, state, position)
				local lift = if state.Speed >= FIGHTER.TakeoffSpeed + 5 and position.y < 120 then 1 else 0
				return { Throttle = 1, Steer = 0, Lift = lift }
			end)
			expect(#run.Impacts).toBe(0)
			expect(run.Position.y).toBeGreaterThan(60) -- 실제로 떴다
		end)

		t.test("급선회를 번갈아 해도(좌우 최대 조향) 피해 없음", function()
			local run = simulate("FixedWing", FIGHTER, 12, { Y = 300, Speed = 150 }, function(now)
				return { Throttle = 1, Steer = if math.floor(now / 1.5) % 2 == 0 then 1 else -1, Lift = 0 }
			end)
			expect(#run.Impacts).toBe(0)
		end)

		t.test("급강하 후 회복(기수 내림 → 기수 올림)은 피해 없음", function()
			local run = simulate("FixedWing", FIGHTER, 8, { Y = 700, Speed = 150 }, function(now)
				return { Throttle = 1, Steer = 0, Lift = if now < 1.5 then -1 elseif now < 5.5 then 1 else 0 }
			end)
			expect(#run.Impacts).toBe(0)
			expect(run.Lowest).toBeGreaterThan(50) -- 지면에 닿지 않고 회복
		end)

		t.test("착륙(완만한 강하 → 접지 → 제동)과 최대 제동은 피해 없음", function()
			local run = simulate("FixedWing", FIGHTER, 25, { Y = 50, Speed = 130 }, function(_, state, position)
				local lift = if state.Pitch > math.rad(-4) then -1 elseif state.Pitch < math.rad(-6) then 1 else 0
				if position.y <= FIGHTER.GroundContactHeight then
					return { Throttle = -1, Steer = 0, Lift = 0 }
				end
				return { Throttle = 0, Steer = 0, Lift = lift }
			end)
			expect(#run.Impacts).toBe(0)
			expect(run.Output.Grounded).toBe(true)
			expect(run.State.Speed).toBe(0) -- 멈췄다
		end)

		t.test(
			"최고 고도까지 기수를 계속 올려도(천장) 최고 고도를 넘지 않고 피해 없음",
			function()
				local run = simulate("FixedWing", FIGHTER, 14, { Y = 450, Speed = 150 }, function()
					return { Throttle = 1, Steer = 0, Lift = 1 }
				end)
				expect(#run.Impacts).toBe(0)
				expect(run.Position.y).toBeLessThanOrEqual(Aircraft.Altitude.MaxHeight + 1)
				expect(run.Position.y).toBeGreaterThan(Aircraft.Altitude.MaxHeight - 5) -- 천장에 붙어 날고 있다
			end
		)

		t.test("최고 속도에서 최대 제동(후진 입력)과 가속 반복도 피해 없음", function()
			local run = simulate("FixedWing", FIGHTER, 10, { Y = 300, Speed = FIGHTER.MaxSpeed }, function(now)
				return { Throttle = if math.floor(now) % 2 == 0 then -1 else 1, Steer = 1, Lift = 0 }
			end)
			expect(#run.Impacts).toBe(0)
		end)
	end)

	t.describe("전투기 지면·벽 직격은 피해(속도에 비례)", function()
		t.test("급강하 직격(기수 -60도로 지면에 꽂힘)은 충돌이고 피해가 있다", function()
			local run = simulate("FixedWing", FIGHTER, 6, { Y = 150, Speed = 200, Pitch = math.rad(-60) }, function()
				return { Throttle = 1, Steer = 0, Lift = -1 }
			end)
			expect(#run.Impacts).toBeGreaterThanOrEqual(1)
			expect(run.Impacts[1].Damage).toBeGreaterThan(0)
		end)

		t.test(
			"벽 직격(최고 속도에서 수평 속도 전부 상실)은 전투기 내구도 이상의 피해(파괴)",
			function()
				local dynamics = AircraftDrive.dynamics("FixedWing", FIGHTER, 1)
				local state = AircraftCrash.newState(vec(0, 0, -FIGHTER.MaxSpeed), 0)
				local _, result = AircraftCrash.step(
					Aircraft.Crash,
					state,
					{ Velocity = vec(0, 0, 0), Now = Aircraft.Check.CheckInterval, Dynamics = dynamics }
				)
				expect(result.Impact).toBe(true)
				expect(result.Damage).toBeGreaterThanOrEqual(VehicleConfig.Stats.Mil_Fighter_T1.MaxHealth)
				-- 절반 속도면 피해도 그만큼 작다(비례)
				local _, slower = AircraftCrash.step(
					Aircraft.Crash,
					AircraftCrash.newState(vec(0, 0, -FIGHTER.MaxSpeed * 0.5), 0),
					{ Velocity = vec(0, 0, 0), Now = Aircraft.Check.CheckInterval, Dynamics = dynamics }
				)
				expect(slower.Damage).toBeLessThan(result.Damage)
				expect(slower.Damage).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("헬기: 정상 이착륙은 피해 없고 충돌은 피해", function()
		t.test(
			"상승 → 호버 → 최고 하강 속도로 착륙(접지에서 수직 속도 상실)은 피해 없음",
			function()
				local run = simulate("Rotary", HELI, 24, { Y = 0 }, function(now)
					local lift = if now < 3 then 1 elseif now < 5 then 0 else -1
					return { Throttle = 0, Steer = 0, Lift = lift }
				end)
				expect(#run.Impacts).toBe(0)
				expect(run.Output.Grounded).toBe(true)
				expect(run.Lowest).toBeGreaterThanOrEqual(0)
			end
		)

		t.test("전진 최고 속도 → 급정지 입력, 제자리 회전, 후진도 피해 없음", function()
			local run = simulate("Rotary", HELI, 12, { Y = 120 }, function(now)
				local throttle = if now < 5 then 1 elseif now < 7 then 0 else -1
				return { Throttle = throttle, Steer = if now > 8 then 1 else 0, Lift = 0 }
			end)
			expect(#run.Impacts).toBe(0)
		end)

		t.test(
			"헬기가 벽에 부딪히면(전진 최고 속도에서 정지) 충돌이고, 지면 직격 낙하도 충돌",
			function()
				local dynamics = AircraftDrive.dynamics("Rotary", HELI, 1)
				local _, wall = AircraftCrash.step(
					Aircraft.Crash,
					AircraftCrash.newState(vec(0, 0, -HELI.MaxSpeed), 0),
					{ Velocity = vec(0, 0, 0), Now = Aircraft.Check.CheckInterval, Dynamics = dynamics }
				)
				expect(wall.Impact).toBe(true)
				local _, drop = AircraftCrash.step(
					Aircraft.Crash,
					AircraftCrash.newState(vec(0, -120, 0), 0), -- 엔진 정지 낙하 같은 하강
					{ Velocity = vec(0, 0, 0), Now = Aircraft.Check.CheckInterval, Dynamics = dynamics }
				)
				expect(drop.Impact).toBe(true)
				expect(drop.Damage).toBeGreaterThan(0)
			end
		)
	end)
end
