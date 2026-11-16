--!nonstrict
return function(t)
	local mouse = t.load("shared/Logic/MouseFlight")
	local drive = t.load("shared/Logic/AircraftDrive")
	local cfg = t.load("shared/Config/Aircraft")
	local stats = cfg.Stats.Mil_Fighter_T1
	t.test(
		"PC 마우스는 오른쪽 시선으로 선회하고 360도 경계에서 짧은 방향을 고른다",
		function()
			local steer, pitch = mouse.axes(0, 1, 0, 0, 30, 3)
			t.expect(steer).toBe(1)
			t.expect(pitch).toBe(0)
			local wrap = mouse.axes(math.rad(359), -math.sin(math.rad(1)), 0, -math.cos(math.rad(1)), 30, 3)
			t.expect(wrap < 0 and wrap > -1).toBe(true)
		end
	)
	t.test(
		"마우스 비행은 목표 피치를 유지하고 선회 한도와 이륙 속도를 우회하지 않는다",
		function()
			local input = { Throttle = 0, Steer = 0, Lift = 0, TargetPitch = math.rad(20) }
			local state = drive.newState("FixedWing", 0, math.rad(20), 0, stats.TakeoffSpeed)
			local nextState =
				drive.step(cfg, "FixedWing", stats, 1, state, input, { Altitude = 100, X = 0, Z = 0 }, 0.01)
			t.expect(nextState.Pitch).toBe(state.Pitch)
			state = drive.newState("FixedWing", 0, 0, 0, 0)
			nextState = drive.step(
				cfg,
				"FixedWing",
				stats,
				1,
				state,
				input,
				{ Clearance = 0, Altitude = 0, X = 0, Z = 0 },
				0.01
			)
			t.expect(nextState.Pitch).toBe(0)
			t.expect(drive.sanitizeInput({ TargetPitch = 0 / 0 }, 0).TargetPitch).toBe(nil)
		end
	)
	t.test("자유 시선 피치는 상한으로 제한된다", function()
		local _, pitch = mouse.orbit(0, 0, 100, -100000, 0.003, 75)
		t.expect(pitch).toBe(math.rad(75))
	end)
	t.test(
		"헬기 마우스 피치는 기체 한도에 맞추고 키 조작과 수평 중립을 보존한다",
		function()
			local tilt = cfg.Stats.Mil_Heli_T1.TiltAngle
			t.expect(mouse.rotaryThrottle(0, -math.rad(tilt / 2), tilt)).toBeNear(0.5, 1e-6)
			t.expect(mouse.rotaryThrottle(0, math.rad(tilt * 2), tilt)).toBe(-1)
			t.expect(mouse.rotaryThrottle(0, 0, tilt)).toBe(0)
			t.expect(mouse.rotaryThrottle(-1, -math.rad(tilt), tilt)).toBe(-1)
		end
	)
end
