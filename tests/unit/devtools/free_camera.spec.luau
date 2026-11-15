--!nonstrict
return function(t)
	local motion = t.load("shared/DevTools/FreeCameraMotion")
	local config = t.load("shared/Config/Debug").DevTools.FreeCamera
	local expect = t.expect

	t.test("자유 카메라는 마우스를 따라 회전하고 위아래 한계에서 멈춘다", function()
		local yaw, pitch = motion.look(0, 0, 20, -10, config)
		expect(yaw).toBeNear(-20 * config.LookRadiansPerPixel, 1e-6)
		expect(pitch).toBeNear(10 * config.LookRadiansPerPixel, 1e-6)
		local limit = math.rad(config.PitchLimitDegrees)
		local _, upper = motion.look(yaw, pitch, 0, -10000, config)
		local _, lower = motion.look(yaw, pitch, 0, 10000, config)
		expect(upper).toBe(limit)
		expect(lower).toBe(-limit)
	end)

	t.test(
		"작은 외형과 큰 외형에 맞춰 이동하고 Shift와 긴 프레임의 이동량을 제한한다",
		function()
			local dt = config.MaxStep / 2
			expect(motion.distance(0, false, dt, config)).toBeNear(config.MinSpeed * dt, 1e-6)
			expect(motion.distance(10000, false, 1, config)).toBeNear(config.MaxSpeed * config.MaxStep, 1e-6)
			local normal = motion.distance(config.WorldSize, false, dt, config)
			expect(motion.distance(config.WorldSize, true, dt, config)).toBeNear(normal * config.SlowMultiplier, 1e-6)
		end
	)
end
