--!nonstrict
-- 7a단계 ship-logic: Logic/ShipDrive(함선 아케이드 조종: 가감속·정지 중 선회·수면 P 제어·소환 자세 높이). 계약: docs/stages/stage-7a.md §3.1·§9.2, 결정 D-173·D-177·D-178.
-- 사양 문장 "PC·모바일 모두 지원(함선 조종)": 구축함 > 전함 > 항모 순으로 빠르고 민첩하고, 정지 중에도 느리게 선회하며(속력에 비례해 커진다), 부력 대신 수면 높이에 붙잡는다.
-- 항행 차단(탐침)은 shipdrive_nav.spec.
return function(t)
	local expect = t.expect
	local ShipDrive = t.load("shared/Logic/ShipDrive")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Ship = t.load("shared/Config/Ship")

	local DT = 1 / 60
	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local STATS = Ship.Stats[DESTROYER]
	local CTX = { X = 0, Z = 0, HalfLength = 50 }

	local function drive(stats, state, input, ctx, dt, scale)
		return ShipDrive.step(Ship, stats, scale, state, input, ctx or CTX, dt or DT)
	end

	-- 같은 입력으로 seconds 초(dt 단위) 진행한 상태·마지막 출력
	local function run(stats, state, input, seconds, dt, scale, ctx)
		local step = dt or DT
		local output
		for _ = 1, math.floor(seconds / step + 0.5) do
			state, output = drive(stats, state, input, ctx, step, scale)
		end
		return state, output
	end

	local function throttle(value, steer)
		return { Throttle = value, Steer = steer or 0 }
	end

	t.describe("newState·maxSpeed·hullCenterY·measuredSpeed", function()
		t.test("newState: 방위는 (-π, π] 로 정규화, 속도는 그대로, 비유한은 0", function()
			expect(ShipDrive.newState(1, 5)).toEqual({ Speed = 5, Yaw = 1 })
			expect(ShipDrive.newState(3 * math.pi, 0).Yaw).toBeNear(math.pi, 1e-9)
			expect(ShipDrive.newState(-math.pi, 0).Yaw).toBeNear(math.pi, 1e-9) -- 구간은 (-π, π]
			expect(ShipDrive.newState(4, 0).Yaw).toBeNear(4 - 2 * math.pi, 1e-9)
			expect(ShipDrive.newState(0 / 0, math.huge)).toEqual({ Speed = 0, Yaw = 0 })
		end)

		t.test("maxSpeed = MaxSpeed × scale(유한한 양수가 아니면 1), 설정 오류는 error", function()
			expect(ShipDrive.maxSpeed(STATS, 1)).toBe(STATS.MaxSpeed)
			expect(ShipDrive.maxSpeed(STATS, 0.5)).toBe(STATS.MaxSpeed * 0.5)
			for _, bad in { 0, -2, 0 / 0, math.huge, "x" } do
				expect(ShipDrive.maxSpeed(STATS, bad)).toBe(STATS.MaxSpeed)
			end
			expect(ShipDrive.maxSpeed(STATS, nil)).toBe(STATS.MaxSpeed)
			expect(function()
				ShipDrive.maxSpeed({ MaxSpeed = 0 }, 1)
			end).toThrow("MaxSpeed")
			expect(function()
				ShipDrive.maxSpeed({}, 1)
			end).toThrow("MaxSpeed")
		end)

		t.test(
			"hullCenterY = 수면 - 흘수 + 반높이(소환 자세·서버 점검·클라이언트가 같은 식)",
			function()
				expect(ShipDrive.hullCenterY(100, { Draft = 4 }, 7)).toBe(103)
				expect(ShipDrive.hullCenterY(-4, STATS, 6.5)).toBe(-4 - STATS.Draft + 6.5)
				expect(function()
					ShipDrive.hullCenterY(0, {}, 1)
				end).toThrow("Draft")
			end
		)

		t.test(
			"measuredSpeed: 실제 속도의 앞 방향(-sin, -cos) 투영(부호 있음), 비유한은 0",
			function()
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = 0 }, 0, -10)).toBeNear(10, 1e-9) -- 앞 = -Z
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = 0 }, 0, 10)).toBeNear(-10, 1e-9)
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = 0 }, 7, 0)).toBeNear(0, 1e-9)
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = math.pi / 2 }, -10, 0)).toBeNear(10, 1e-9) -- 왼쪽(-X)을 향함
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = math.pi }, 0, 4)).toBeNear(4, 1e-9)
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = 0 }, 0 / 0, 3)).toBe(0)
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = 0 }, 3, math.huge)).toBe(0)
				expect(ShipDrive.measuredSpeed({ Speed = 0, Yaw = 0 / 0 }, 3, 3)).toBe(0)
			end
		)
	end)

	t.describe("가감속: 구축함 > 전함 > 항모, 물 저항·제동·후진 비율", function()
		t.test("한 걸음의 가속 = Acceleration × dt, 목표(MaxSpeed)를 넘지 않는다", function()
			local state, output = drive(STATS, ShipDrive.newState(0, 0), throttle(1))
			expect(state.Speed).toBeNear(STATS.Acceleration * DT, 1e-9)
			expect(output.TargetSpeed).toBe(STATS.MaxSpeed)
			local fast = run(STATS, ShipDrive.newState(0, 0), throttle(1), 30)
			expect(fast.Speed).toBe(STATS.MaxSpeed)
		end)

		t.test(
			"같은 시간 가속하면 구축함 > 전함 > 항모 순으로 빠르다(최고 속도·가속 모두)",
			function()
				local speeds = {}
				for _, id in { DESTROYER, BATTLESHIP, CARRIER } do
					table.insert(speeds, (run(Ship.Stats[id], ShipDrive.newState(0, 0), throttle(1), 3)).Speed)
				end
				expect(speeds[1]).toBeGreaterThan(speeds[2])
				expect(speeds[2]).toBeGreaterThan(speeds[3])
				expect(ShipDrive.maxSpeed(Ship.Stats[DESTROYER], 1)).toBeGreaterThan(
					ShipDrive.maxSpeed(Ship.Stats[BATTLESHIP], 1)
				)
				expect(ShipDrive.maxSpeed(Ship.Stats[BATTLESHIP], 1)).toBeGreaterThan(
					ShipDrive.maxSpeed(Ship.Stats[CARRIER], 1)
				)
			end
		)

		t.test(
			"입력이 없으면 Deceleration(물 저항)으로 0 쪽으로 줄고 0 을 넘지 않는다(전진·후진 모두)",
			function()
				local state = drive(STATS, ShipDrive.newState(0, 20), throttle(0))
				expect(state.Speed).toBeNear(20 - STATS.Deceleration * DT, 1e-9)
				state = drive(STATS, ShipDrive.newState(0, -20), throttle(0))
				expect(state.Speed).toBeNear(-20 + STATS.Deceleration * DT, 1e-9)
				expect((drive(STATS, ShipDrive.newState(0, 0.01), throttle(0))).Speed).toBe(0)
				expect((drive(STATS, ShipDrive.newState(0, -0.01), throttle(0))).Speed).toBe(0)
				expect((run(STATS, ShipDrive.newState(0, 30), throttle(0), 60)).Speed).toBe(0)
			end
		)

		t.test(
			"전진 중 후진 입력은 Brake(반대 방향 제동)로 줄고 후진 최고 속도는 MaxSpeed × ReverseRatio",
			function()
				local state, output = drive(STATS, ShipDrive.newState(0, 30), throttle(-1))
				expect(state.Speed).toBeNear(30 - STATS.Brake * DT, 1e-9)
				expect(output.TargetSpeed).toBeNear(-STATS.MaxSpeed * STATS.ReverseRatio, 1e-9)
				local reversed = run(STATS, ShipDrive.newState(0, 0), throttle(-1), 60)
				expect(reversed.Speed).toBeNear(-STATS.MaxSpeed * STATS.ReverseRatio, 1e-9)
				-- 후진 중 전진 입력도 Brake
				local forward = drive(STATS, ShipDrive.newState(0, -10), throttle(1))
				expect(forward.Speed).toBeNear(-10 + STATS.Brake * DT, 1e-9)
			end
		)

		t.test(
			"Throttle 비율 = 목표 속도 비율, 목표보다 빠르면 Acceleration 이 아니라 Deceleration 으로 줄인다",
			function()
				local _, output = drive(STATS, ShipDrive.newState(0, 0), throttle(0.5))
				expect(output.TargetSpeed).toBeNear(STATS.MaxSpeed * 0.5, 1e-9)
				local state = drive(STATS, ShipDrive.newState(0, STATS.MaxSpeed), throttle(0.5))
				expect(state.Speed).toBeNear(STATS.MaxSpeed - STATS.Deceleration * DT, 1e-9)
				local _, back = drive(STATS, ShipDrive.newState(0, 0), throttle(-0.5))
				expect(back.TargetSpeed).toBeNear(-STATS.MaxSpeed * STATS.ReverseRatio * 0.5, 1e-9)
			end
		)

		t.test("스텝 크기(dt)와 무관하게 같은 곡선(0.25초 가속·감속·제동)", function()
			for _, input in { throttle(1), throttle(0), throttle(-1) } do
				local start = ShipDrive.newState(0, 10)
				local fine = run(STATS, start, input, 0.25, 1 / 120)
				local coarse = run(STATS, start, input, 0.25, 1 / 4)
				expect(coarse.Speed).toBeNear(fine.Speed, 1e-9)
			end
		end)

		t.test("scale: 목표 속도·최고 속도가 비례해 변한다(유효하지 않으면 1)", function()
			local _, half = drive(STATS, ShipDrive.newState(0, 0), throttle(1), nil, nil, 0.5)
			expect(half.TargetSpeed).toBeNear(STATS.MaxSpeed * 0.5, 1e-9)
			local _, doubled = drive(STATS, ShipDrive.newState(0, 0), throttle(1), nil, nil, 2)
			expect(doubled.TargetSpeed).toBeNear(STATS.MaxSpeed * 2, 1e-9)
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				local _, same = drive(STATS, ShipDrive.newState(0, 0), throttle(1), nil, nil, bad)
				expect(same.TargetSpeed).toBe(STATS.MaxSpeed)
			end
		end)
	end)

	t.describe("선회: 정지 중에도 느리게, 속력에 비례, 부호와 후진 반전", function()
		local function yawChange(stats, speed, steer, dt)
			local push = if speed > 0 then 1 else 0
			local state = drive(stats, { Speed = speed, Yaw = 0 }, throttle(push, steer), nil, dt)
			return state.Yaw
		end

		t.test(
			"선회 각속도 상한 turnRate: 정지 = TurnRate × StillTurnRatio < 반속도 <= 전권(TurnRate)",
			function()
				local full = STATS.MaxSpeed * STATS.TurnFullSpeedRatio
				local still = ShipDrive.turnRate(STATS, 1, 0)
				local half = ShipDrive.turnRate(STATS, 1, full / 2)
				local top = ShipDrive.turnRate(STATS, 1, full)
				expect(still).toBeNear(math.rad(STATS.TurnRate) * STATS.StillTurnRatio, 1e-9)
				expect(still).toBeGreaterThan(0) -- 정지 중에도 돈다
				expect(still).toBeLessThan(half)
				expect(half).toBeLessThan(top)
				expect(top).toBeNear(math.rad(STATS.TurnRate), 1e-9)
				expect(ShipDrive.turnRate(STATS, 1, full * 3)).toBeNear(top, 1e-9) -- 전권 이상은 그대로
				expect(half).toBeNear((still + top) / 2, 1e-9) -- 속력에 비례(선형)
				expect(ShipDrive.turnRate(STATS, 1, -full / 2)).toBeNear(half, 1e-9) -- 후진도 절댓값
				expect(ShipDrive.turnRate(STATS, 1, 0 / 0)).toBeNear(still, 1e-9)
			end
		)

		t.test("scale 이 있으면 전권 속도도 scale 배(느려진 배도 같은 비율에서 전권)", function()
			local full = STATS.MaxSpeed * 0.5 * STATS.TurnFullSpeedRatio
			expect(ShipDrive.turnRate(STATS, 0.5, full)).toBeNear(math.rad(STATS.TurnRate), 1e-9)
		end)

		t.test("정지 중 조타: 입력이 있으면 느리게 돌고, 입력이 없으면 안 돈다", function()
			local state, output = drive(STATS, ShipDrive.newState(0, 0), throttle(0, -1))
			expect(state.Yaw).toBeNear(math.rad(STATS.TurnRate) * STATS.StillTurnRatio * DT, 1e-9)
			expect(output.YawRate).toBeNear(math.rad(STATS.TurnRate) * STATS.StillTurnRatio, 1e-9)
			expect((drive(STATS, ShipDrive.newState(0, 0), throttle(0, 0))).Yaw).toBe(0)
		end)

		t.test("선회 각속도가 속력에 비례: 정지 < 반속도 < 전속도(같은 조타)", function()
			local full = STATS.MaxSpeed * STATS.TurnFullSpeedRatio
			local atRest = math.abs(yawChange(STATS, 0, -1, DT))
			local half = math.abs(yawChange(STATS, full / 2, -1, DT))
			local top = math.abs(yawChange(STATS, STATS.MaxSpeed, -1, DT))
			expect(atRest).toBeLessThan(half)
			expect(half).toBeLessThan(top)
			expect(top).toBeNear(math.rad(STATS.TurnRate) * DT, 1e-6)
		end)

		t.test(
			"선회 부호: 오른쪽 입력(+1) = yaw 감소, 왼쪽(-1) = yaw 증가(YawRate 도 같은 부호)",
			function()
				local right, rightOut = drive(STATS, { Speed = 20, Yaw = 0 }, throttle(1, 1))
				local left, leftOut = drive(STATS, { Speed = 20, Yaw = 0 }, throttle(1, -1))
				expect(right.Yaw).toBeLessThan(0)
				expect(left.Yaw).toBeGreaterThan(0)
				expect(rightOut.YawRate).toBeLessThan(0)
				expect(leftOut.YawRate).toBeGreaterThan(0)
				expect(right.Yaw).toBeNear(-left.Yaw, 1e-12)
			end
		)

		t.test(
			"후진 중에는 조타가 뒤집힌다(차 방식), 정지 중에는 뒤집히지 않는다",
			function()
				local forwardRight = drive(STATS, { Speed = 20, Yaw = 0 }, throttle(1, 1))
				local reverseRight = drive(STATS, { Speed = -20, Yaw = 0 }, throttle(-1, 1))
				expect(forwardRight.Yaw).toBeLessThan(0)
				expect(reverseRight.Yaw).toBeGreaterThan(0)
				local still = drive(STATS, ShipDrive.newState(0, 0), throttle(0, 1))
				expect(still.Yaw).toBeLessThan(0)
			end
		)

		t.test("기종별 전권 선회: 구축함 > 전함 > 항모", function()
			local rates = {}
			for _, id in { DESTROYER, BATTLESHIP, CARRIER } do
				local stats = Ship.Stats[id]
				table.insert(rates, ShipDrive.turnRate(stats, 1, stats.MaxSpeed))
			end
			expect(rates[1]).toBeGreaterThan(rates[2])
			expect(rates[2]).toBeGreaterThan(rates[3])
		end)

		t.test("방위는 (-π, π] 로 정규화되고 계속 돌아도 범위를 벗어나지 않는다", function()
			local state = ShipDrive.newState(0, 0)
			for _ = 1, 600 do
				state = drive(STATS, state, throttle(0, -1))
				expect(state.Yaw).toBeGreaterThan(-math.pi)
				expect(state.Yaw).toBeLessThanOrEqual(math.pi)
			end
			local wrapped = drive(STATS, { Speed = 0, Yaw = math.pi - 1e-4 }, throttle(0, -1), nil, 1)
			expect(wrapped.Yaw).toBeLessThan(0) -- π 를 넘어 -π 쪽으로
		end)
	end)

	t.describe("출력: 속도 벡터·방위·비정상 입력·dt <= 0·입력 불변", function()
		t.test(
			"속도 벡터 = 앞 방향(-sin, -cos) × 속도, Output.Yaw = 새 상태 Yaw, Speed = 새 속도",
			function()
				local state, output = drive(STATS, { Speed = 10, Yaw = math.pi / 2 }, throttle(1), nil, 1e-6)
				expect(output.Velocity.x).toBeNear(-state.Speed, 1e-6)
				expect(output.Velocity.z).toBeNear(0, 1e-6)
				expect(output.Yaw).toBe(state.Yaw)
				expect(output.Speed).toBe(state.Speed)
				local _, back = drive(STATS, { Speed = 10, Yaw = 0 }, throttle(1), nil, 1e-6)
				expect(back.Velocity.x).toBeNear(0, 1e-6)
				expect(back.Velocity.z).toBeLessThan(0) -- 앞 = -Z
			end
		)

		t.test("비유한·범위 밖 입력: NaN·inf 는 0, 범위 밖은 [-1, 1] 로 자른다", function()
			local _, nan = drive(STATS, ShipDrive.newState(0, 0), { Throttle = 0 / 0, Steer = math.huge })
			expect(nan.TargetSpeed).toBe(0)
			expect(nan.YawRate).toBe(0)
			local _, clamped = drive(STATS, ShipDrive.newState(0, 0), { Throttle = 5, Steer = -9 })
			local _, exact = drive(STATS, ShipDrive.newState(0, 0), { Throttle = 1, Steer = -1 })
			expect(clamped).toEqual(exact)
			local _, strings = drive(STATS, ShipDrive.newState(0, 0), { Throttle = "x", Steer = nil })
			expect(strings.TargetSpeed).toBe(0)
		end)

		t.test("비정상 상태: 속도·방위가 비유한이면 0 으로 다룬다", function()
			local state = drive(STATS, { Speed = 0 / 0, Yaw = math.huge }, throttle(1))
			expect(state.Speed).toBeNear(STATS.Acceleration * DT, 1e-9)
			expect(state.Yaw).toBe(0)
		end)

		t.test(
			"dt <= 0·비유한이면 속도·방위는 그대로이고 출력만 현재 상태로 계산한다",
			function()
				for _, dt in { 0, -1, 0 / 0, math.huge } do
					local state, output = drive(STATS, { Speed = 10, Yaw = 0.5 }, throttle(1, 1), nil, dt)
					expect(state).toEqual({ Speed = 10, Yaw = 0.5 })
					expect(output.YawRate).toBe(0)
					expect(output.Speed).toBe(10)
					expect(output.Velocity.x).toBeNear(-math.sin(0.5) * 10, 1e-9)
					expect(output.Velocity.z).toBeNear(-math.cos(0.5) * 10, 1e-9)
					expect(output.TargetSpeed).toBe(STATS.MaxSpeed)
				end
			end
		)

		t.test("입력·상태·표를 바꾸지 않고 새 표를 돌려준다", function()
			local state = { Speed = 12, Yaw = 0.3 }
			local input = { Throttle = 1, Steer = 0.5 }
			local ctx = { X = 1, Z = 2, Y = 3, SurfaceY = 4, HalfLength = 5 }
			local before = TableUtil.deepCopy({ state, input, ctx, Ship })
			local newState, output = ShipDrive.step(Ship, STATS, 1, state, input, ctx, DT)
			expect(TableUtil.deepCopy({ state, input, ctx, Ship })).toEqual(before)
			expect(rawequal(newState, state)).toBe(false)
			expect(output.Velocity).toBeType("table")
		end)

		t.test("설정 오류(Nav·Surface 표·stats 키 없음·숫자 아님)는 error", function()
			local state = ShipDrive.newState(0, 0)
			local function step(cfg, stats)
				return function()
					ShipDrive.step(cfg, stats, 1, state, throttle(1), CTX, DT)
				end
			end
			local noNav = TableUtil.deepCopy(Ship)
			noNav.Nav = nil
			expect(step(noNav, STATS)).toThrow("Nav")
			local noSurface = TableUtil.deepCopy(Ship)
			noSurface.Surface.HoldGain = "x"
			expect(step(noSurface, STATS)).toThrow("HoldGain")
			for _, key in { "MaxSpeed", "ReverseRatio", "Acceleration", "Deceleration", "Brake" } do
				local broken = TableUtil.deepCopy(STATS)
				broken[key] = nil
				expect(step(Ship, broken)).toThrow(key)
			end
			for _, key in { "TurnRate", "StillTurnRatio", "TurnFullSpeedRatio" } do
				local broken = TableUtil.deepCopy(STATS)
				broken[key] = 0 / 0
				expect(function()
					ShipDrive.step(Ship, broken, 1, state, throttle(0, 1), CTX, DT)
				end).toThrow(key)
			end
		end)
	end)

	t.describe("수면 높이 P 제어(부력 대신 흘수선에 붙잡는다)", function()
		local GAIN, LIMIT = Ship.Surface.HoldGain, Ship.Surface.MaxVerticalSpeed
		local function vertical(y, surfaceY)
			local _, output = drive(
				STATS,
				ShipDrive.newState(0, 0),
				throttle(0),
				{ X = 0, Z = 0, HalfLength = 50, Y = y, SurfaceY = surfaceY }
			)
			return output.Velocity.y
		end

		t.test(
			"아래에 있으면 올라가고(+), 위에 있으면 내려가며(-), 딱 맞으면 0 — 속도는 오차 × HoldGain",
			function()
				expect(vertical(10, 10)).toBe(0)
				expect(vertical(8, 10)).toBeNear(2 * GAIN, 1e-9)
				expect(vertical(12.5, 10)).toBeNear(-2.5 * GAIN, 1e-9)
			end
		)

		t.test("수직 속도는 ±MaxVerticalSpeed 로 자른다", function()
			expect(vertical(-1000, 10)).toBe(LIMIT)
			expect(vertical(1000, 10)).toBe(-LIMIT)
			expect(vertical(10 - LIMIT / GAIN, 10)).toBeNear(LIMIT, 1e-9) -- 경계
		end)

		t.test("Y 나 SurfaceY 가 없거나 비유한이면 수직 속도 0", function()
			expect(vertical(nil, 10)).toBe(0)
			expect(vertical(5, nil)).toBe(0)
			expect(vertical(nil, nil)).toBe(0)
			expect(vertical(0 / 0, 10)).toBe(0)
			expect(vertical(5, math.huge)).toBe(0)
		end)

		t.test("수직 속도는 가감속·선회와 독립이다(정지·최고 속도 모두)", function()
			local _, moving = drive(
				STATS,
				{ Speed = 30, Yaw = 0 },
				throttle(1, 1),
				{ X = 0, Z = 0, HalfLength = 50, Y = 0, SurfaceY = 2 }
			)
			expect(moving.Velocity.y).toBeNear(2 * GAIN, 1e-9)
		end)
	end)
end
