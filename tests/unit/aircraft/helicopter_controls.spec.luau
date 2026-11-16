--!nonstrict
return function(t)
	local Input = t.load("shared/Logic/HelicopterInput")
	local Heli = t.load("shared/Config/Helicopter")
	local Drive = t.load("shared/Logic/AircraftDrive")
	local Aircraft = t.load("shared/Config/Aircraft")
	local stats = Aircraft.Stats.Mil_Heli_T1
	local context = { X = 0, Z = 0, Altitude = 100 }
	local function fly(input, seconds, state, customStats, customContext)
		local output
		state = state or Drive.newState("Rotary", 0, 0, 0, 0)
		for _ = 1, seconds * 60 do
			state, output =
				Drive.step(Aircraft, "Rotary", customStats or stats, 1, state, input, customContext or context, 1 / 60)
		end
		return state, output
	end
	t.test(
		"Shift/Ctrl은 높이, A/D는 롤과 요, 방향키·숫자패드와 두 모바일 스틱도 독립 축을 만든다",
		function()
			t.expect(Input.axes(Heli.Keys, { LeftShift = true }, nil, nil))
				.toEqual({ Lift = 1, Steer = 0, Throttle = 0, Strafe = 0 })
			t.expect(Input.axes(Heli.Keys, { RightControl = true, E = true, D = true, Up = true }, nil, nil))
				.toEqual({ Lift = -1, Steer = 1, Throttle = 1, Strafe = 1 })
			t.expect(Input.axes(Heli.Keys, { A = true }, nil, nil))
				.toEqual({ Lift = 0, Steer = -1, Throttle = 0, Strafe = -1 })
			t.expect(Input.axes(Heli.Keys, { A = true, Q = true }, nil, nil))
				.toEqual(Input.axes(Heli.Keys, { A = true }, nil, nil))
			t.expect(Input.axes(Heli.Keys, { D = true, E = true }, nil, nil))
				.toEqual(Input.axes(Heli.Keys, { D = true }, nil, nil))
			t.expect(Input.axes(Heli.Keys, { E = true }, nil, nil))
				.toEqual({ Lift = 0, Steer = 1, Throttle = 0, Strafe = 0 })
			t.expect(Input.axes(Heli.Keys, { KeypadEight = true, KeypadSix = true }, nil, nil))
				.toEqual({ Lift = 0, Steer = 0, Throttle = 1, Strafe = 1 })
			t.expect(Input.axes(Heli.Keys, {}, { 1, -1 }, { -1, 1 }))
				.toEqual({ Lift = 1, Steer = 1, Throttle = -1, Strafe = -1 })
			local diagonal = Input.stick(100, 100, 50)
			t.expect(diagonal[1] ^ 2 + diagonal[2] ^ 2).toBeNear(1, 1e-9)
		end
	)
	t.test(
		"롤은 옆으로 이동하며 요와 독립이고 대각선 최고 속도는 증가하지 않는다",
		function()
			local side, output = fly({ Throttle = 0, Steer = 0, Lift = 0, Strafe = 1 }, 20)
			t.expect(side.Yaw).toBe(0)
			t.expect(side.Roll > 0 and output.Velocity.x > 0).toBe(true)
			t.expect(output.Velocity.z).toBe(0)
			local yaw = fly({ Throttle = 0, Steer = 1, Lift = 0, Strafe = 0 }, 1)
			t.expect(yaw.Yaw < 0 and yaw.Roll == 0).toBe(true)
			local _, diagonal = fly({ Throttle = 1, Steer = 0, Lift = 0, Strafe = 1 }, 30)
			t.expect(diagonal.Speed).toBeNear(stats.MaxSpeed, 1e-6)
		end
	)
	t.test("입력을 놓으면 설정 속도로 수평 복귀하고 관성은 서서히 줄어든다", function()
		local state = Drive.newState("Rotary", 0, -0.3, 0.2, 50)
		state.Side = 20
		local changed = fly({ Throttle = 0, Steer = 0, Lift = 0, Strafe = 0 }, 1 / 60, state)
		t.expect(changed.Speed > 0 and changed.Speed < 50 and changed.Side < 20).toBe(true)
		t.expect(changed.Pitch).toBeNear(-0.3 + math.rad(stats.AutoLevelRate) / 60, 1e-9)
		local settled = fly({ Throttle = 0, Steer = 0, Lift = 0, Strafe = 0 }, 20, state)
		t.expect({ settled.Pitch, settled.Roll, settled.Speed, settled.Side }).toEqual({ 0, 0, 0, 0 })
	end)
	t.test("Shift 상승은 로터 준비가 끝나기 전 이륙하지 않는다", function()
		local custom = table.clone(stats)
		custom.EngineSpoolSeconds = 4
		local ground = { X = 0, Z = 0, Altitude = 0, Clearance = 0 }
		local start = fly(Input.axes(Heli.Keys, { LeftShift = true }), 3, nil, custom, ground)
		t.expect(start.Vy).toBe(0)
		local endState = fly(Input.axes(Heli.Keys, { LeftShift = true }), 2, start, custom, ground)
		t.expect(endState.Vy > 0 and endState.Spool == 1).toBe(true)
	end)
end
