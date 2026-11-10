--!nonstrict
-- 6c단계 air-logic 수정: 맵 가장자리(보이지 않는 벽)와 서버 충돌 추정(AircraftCrash)의 연결 시험 + 그 곁의 순수 규칙(measuredSpeed·지상 선회 전권 비율).
-- 사양 연결: "서버 권한"(충돌 피해는 서버 추정) — 클라이언트가 가장자리에서 속도를 자르는 것(조종 보정)은 벽 충돌이 아니므로 피해가 없어야 한다. 정상 비행(맵 끝까지 직진)이 기체를 죽이면 안 된다.
-- 시험 방식: AircraftDrive.step 출력 속도로 위치를 적분하고(클라이언트 LinearVelocity 가 목표 속도를 그대로 따라간다고 본다), 0.25초마다 그 속도를 AircraftCrash.step 에 넣는다(서버 runAirChecks 와 같은 표본 간격).
--   표본 위상을 바꿔 가며(한 프레임 급감이 어느 표본 구간에 걸쳐도) 모든 방향·모서리로 최고 속도 직진해 한 번도 충돌로 보지 않아야 한다.
return function(t)
	local expect = t.expect
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local AircraftCrash = t.load("shared/Logic/AircraftCrash")
	local Aircraft = t.load("shared/Config/Aircraft")
	local Mutate = require("../../support/Mutate")

	local DT = 1 / 60
	local SAMPLE_FRAMES = math.round(Aircraft.Check.CheckInterval / DT) -- 표본 간격(프레임 수)
	local HALF = 1000 -- 시험용 맵 반변(진짜 맵은 5000, 같은 규칙이라 짧게)
	local FIGHTER = { Model = "FixedWing", Stats = Aircraft.Stats.Mil_Fighter_T1 }
	local HELI = { Model = "Rotary", Stats = Aircraft.Stats.Mil_Heli_T1 }

	-- yaw 방향으로 날아가는 속도 벡터(수평 속력 speed)
	local function velocityOf(model, yaw, speed)
		if model == "FixedWing" then
			local forward = AircraftDrive.forwardOf(yaw, 0)
			return { x = forward.x * speed, y = 0, z = forward.z * speed }
		end
		return { x = -math.sin(yaw) * speed, y = 0, z = -math.cos(yaw) * speed }
	end

	-- 한 기체를 한 방향으로 seconds 초 날린다. 반환: 총 피해, 충돌로 본 횟수, 최대 Severity, 최종 위치, 가장자리를 넘은 최대 거리.
	local function fly(Drive, craft, yaw, startSpeed, seconds, phase, start)
		local state = Drive.newState(craft.Model, yaw, 0, 0, startSpeed)
		local pos = { x = start and start.x or 0, z = start and start.z or 0 }
		local velocity = velocityOf(craft.Model, yaw, startSpeed)
		local dynamics = Drive.dynamics(craft.Model, craft.Stats, nil)
		local crash = AircraftCrash.newState(velocity, 0)
		local input = { Throttle = 1, Steer = 0, Lift = 0 }
		local totalDamage, impacts, worst, overshoot = 0, 0, 0, 0
		for frame = 1, math.floor(seconds / DT) do
			local context = { Clearance = nil, Altitude = 300, X = pos.x, Z = pos.z, Half = HALF }
			local output
			state, output = Drive.step(Aircraft, craft.Model, craft.Stats, nil, state, input, context, DT)
			velocity = output.Velocity
			pos.x += velocity.x * DT
			pos.z += velocity.z * DT
			overshoot = math.max(overshoot, math.abs(pos.x) - HALF, math.abs(pos.z) - HALF)
			-- 클라이언트 컨트롤러가 하는 되먹임: 실제 속도로 상태를 다시 맞춘다
			state.Speed = Drive.measuredSpeed(craft.Model, state, velocity.x, velocity.y, velocity.z)
			state.Vy = velocity.y
			if frame % SAMPLE_FRAMES == phase % SAMPLE_FRAMES then
				local result
				crash, result = AircraftCrash.step(
					Aircraft.Crash,
					crash,
					{ Velocity = velocity, Now = frame * DT, Dynamics = dynamics }
				)
				totalDamage += result.Damage
				worst = math.max(worst, result.Severity)
				if result.Impact then
					impacts += 1
				end
			end
		end
		return {
			Damage = totalDamage,
			Impacts = impacts,
			Severity = worst,
			X = pos.x,
			Z = pos.z,
			Overshoot = overshoot,
			Speed = state.Speed,
		}
	end

	t.describe(
		"맵 가장자리 + 서버 충돌 추정: 최고 속도로 가장자리에 들어가도 피해 0",
		function()
			t.test(
				"전투기가 동쪽 가장자리로 정면 직진(최고 속도): 모든 표본 위상에서 충돌 없음, 가장자리에서 멈춘다",
				function()
					for phase = 0, SAMPLE_FRAMES - 1 do
						local run = fly(AircraftDrive, FIGHTER, -math.pi / 2, FIGHTER.Stats.MaxSpeed, 30, phase)
						expect(run.Impacts).toBe(0)
						expect(run.Damage).toBe(0)
						expect(run.Severity).toBe(0)
						expect(run.X).toBeGreaterThan(HALF - 5) -- 가장자리까지 갔고
						expect(run.Overshoot).toBeLessThan(1) -- 거의 넘지 않는다(서버 경계 점검 ServerMargin 보다 훨씬 안쪽)
					end
				end
			)

			t.test("헬기가 가장자리로 최고 속도 직진: 충돌 없음", function()
				for phase = 0, SAMPLE_FRAMES - 1 do
					local run = fly(AircraftDrive, HELI, -math.pi / 2, HELI.Stats.MaxSpeed, 30, phase)
					expect(run.Impacts).toBe(0)
					expect(run.Damage).toBe(0)
					expect(run.X).toBeGreaterThan(HALF - 5)
					expect(run.Overshoot).toBeLessThan(1)
				end
			end)

			t.test(
				"15도 간격 모든 방향(모서리 포함)으로 날아도 두 기종 모두 충돌 없음, 맵 밖으로 안 나간다",
				function()
					for _, craft in { FIGHTER, HELI } do
						for degrees = 0, 345, 15 do
							for _, phase in { 0, 5, 10 } do
								local run =
									fly(AircraftDrive, craft, math.rad(degrees), craft.Stats.MaxSpeed, 30, phase)
								expect(run.Impacts).toBe(0)
								expect(run.Damage).toBe(0)
								expect(run.Overshoot).toBeLessThan(1)
							end
						end
					end
				end
			)

			t.test("옆(가장자리와 평행)·안쪽으로 가는 비행은 영향이 없다", function()
				-- 북쪽(-Z)으로 날다 동쪽 가장자리 근처에서 출발: x 는 가장자리 안(Half - 50), 바깥 성분이 없으니 속도 그대로
				local run = fly(AircraftDrive, FIGHTER, 0, FIGHTER.Stats.MaxSpeed, 2, 0, { x = HALF - 50, z = 0 })
				expect(run.Speed).toBeGreaterThan(FIGHTER.Stats.MaxSpeed - 1)
				expect(run.Impacts).toBe(0)
			end)

			t.test(
				"변이: 가장자리에서 속도를 한 프레임에 0 으로 만들면(예전 동작) 전투기가 충돌로 보여 이 시험이 잡는다",
				function()
					local Mutant = Mutate.load(
						"src/shared/Logic/AircraftDrive.luau",
						"vx = capOutward(vx, (half :: number) - ctx.X, brake)",
						"vx = 0"
					)
					local killed = false
					for phase = 0, SAMPLE_FRAMES - 1 do
						local run = fly(Mutant, FIGHTER, -math.pi / 2, FIGHTER.Stats.MaxSpeed, 30, phase)
						if run.Impacts > 0 and run.Damage > 1200 then
							killed = true -- 전투기 내구도(Config.Vehicle.Stats.Mil_Fighter_T1.MaxHealth 1200)를 넘는 피해
						end
					end
					expect(killed).toBe(true)
				end
			)
		end
	)

	t.describe("measuredSpeed: 실제 속도를 목표 자세 방향으로 투영(선회 중 속도 유지)", function()
		local function state(extra)
			local s = AircraftDrive.newState("FixedWing", -math.pi / 2, 0, 0, 0) -- 동쪽(+X)을 본다
			for key, value in extra or {} do
				s[key] = value
			end
			return s
		end

		t.test(
			"전투기 공중: 목표 앞 방향과 속도가 같은 방향이면 선회·기수 올림 중에도 |속도| 그대로",
			function()
				local yaw, pitch = 0.7, 0.4
				local forward = AircraftDrive.forwardOf(yaw, pitch)
				local s = state({ Yaw = yaw, Pitch = pitch })
				expect(AircraftDrive.measuredSpeed("FixedWing", s, forward.x * 150, forward.y * 150, forward.z * 150)).toBeNear(
					150,
					1e-9
				)
				-- 매 프레임 이 값이 되먹임돼도 추력 입력이 없으면 속도가 줄지 않는다(공중 규칙은 속도 유지)
				local speed = 150
				for _ = 1, 600 do
					local after = AircraftDrive.step(
						Aircraft,
						"FixedWing",
						FIGHTER.Stats,
						nil,
						state({ Yaw = yaw, Pitch = pitch, Speed = speed }),
						{ Throttle = 0, Steer = 1, Lift = 0 },
						{ Clearance = nil, Altitude = 200, X = 0, Z = 0 },
						DT
					)
					local fwd = AircraftDrive.forwardOf(after.Yaw, after.Pitch)
					speed = AircraftDrive.measuredSpeed(
						"FixedWing",
						after,
						fwd.x * after.Speed,
						fwd.y * after.Speed,
						fwd.z * after.Speed
					)
					yaw, pitch = after.Yaw, after.Pitch
				end
				expect(speed).toBeNear(150, 1e-6)
			end
		)

		t.test("막혀 멈추면 0, 거꾸로 밀리면 음수", function()
			local s = state()
			expect(AircraftDrive.measuredSpeed("FixedWing", s, 0, 0, 0)).toBe(0)
			expect(AircraftDrive.measuredSpeed("FixedWing", s, 40, 0, 0)).toBeNear(40, 1e-9)
			expect(AircraftDrive.measuredSpeed("FixedWing", s, -10, 0, 0)).toBeNear(-10, 1e-9)
		end)

		t.test(
			"전투기 지상(활주)은 수평 앞 방향 투영(기수를 들어도 활주 속도가 부풀지 않는다)",
			function()
				local s = state({ Grounded = true, Pitch = math.rad(15) })
				-- 지상 속도 벡터 = 수평 앞 × Speed + (0, Speed·sin(pitch), 0)
				expect(AircraftDrive.measuredSpeed("FixedWing", s, 60, 60 * math.sin(math.rad(15)), 0)).toBeNear(
					60,
					1e-9
				)
			end
		)

		t.test("헬기: 수평 앞(방위) 부호 있는 속도, 수직 속도는 섞이지 않는다", function()
			local s = AircraftDrive.newState("Rotary", 0, 0, 0, 0) -- 앞 = -Z
			expect(AircraftDrive.measuredSpeed("Rotary", s, 0, 5, -30)).toBeNear(30, 1e-9)
			expect(AircraftDrive.measuredSpeed("Rotary", s, 0, 5, 20)).toBeNear(-20, 1e-9)
			expect(AircraftDrive.measuredSpeed("Rotary", s, 12, 0, 0)).toBeNear(0, 1e-9)
		end)

		t.test("알 수 없는 모델은 오류", function()
			expect(function()
				AircraftDrive.measuredSpeed("Hover", state(), 1, 0, 0)
			end).toThrow("FlightModel")
		end)
	end)

	t.describe("지상 선회 전권 비율(GroundTurnFullSpeedRatio, 설정)", function()
		local function groundYaw(ratio, speed)
			local stats = table.clone(Aircraft.Stats.Mil_Fighter_T1)
			stats.GroundTurnFullSpeedRatio = ratio
			local state = AircraftDrive.newState("FixedWing", 0, 0, 0, speed)
			local after = AircraftDrive.step(
				Aircraft,
				"FixedWing",
				stats,
				nil,
				state,
				{ Throttle = 1, Steer = 1, Lift = 0 },
				{ Clearance = 0, Altitude = 0, X = 0, Z = 0 },
				1e-6
			)
			return after.Yaw
		end

		t.test(
			"비율이 작을수록 낮은 속도에서도 일찍 전권으로 돈다(속도 비례 구간이 줄어든다)",
			function()
				local takeoff = Aircraft.Stats.Mil_Fighter_T1.TakeoffSpeed
				local slow = takeoff * 0.25
				expect(groundYaw(0.25, slow) / groundYaw(0.5, slow)).toBeNear(2, 1e-3) -- 0.25 는 전권, 0.5 는 절반
				expect(groundYaw(0.5, takeoff)).toBeNear(groundYaw(0.25, takeoff), 1e-12) -- 둘 다 전권
			end
		)

		t.test("0 이하면 설정 오류", function()
			expect(function()
				groundYaw(0, 10)
			end).toThrow("GroundTurnFullSpeedRatio")
		end)
	end)
end
