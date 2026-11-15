--!strict
local Motion = {}

function Motion.look(yaw: number, pitch: number, dx: number, dy: number, config: any): (number, number)
	local limit = math.rad(config.PitchLimitDegrees)
	local turn = config.LookRadiansPerPixel
	return yaw - dx * turn, math.clamp(pitch - dy * turn, -limit, limit)
end

function Motion.distance(size: number, slow: boolean, dt: number, config: any): number
	local speed = math.clamp(size * config.SpeedPerStud, config.MinSpeed, config.MaxSpeed)
	return speed * math.min(dt, config.MaxStep) * (if slow then config.SlowMultiplier else 1)
end

return Motion
