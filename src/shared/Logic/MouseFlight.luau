--!strict
-- 마우스 시선을 기존 비행 속도·선회 한도 안의 입력으로 바꾼다.
local Flight = {}

function Flight.axes(yaw: number, x: number, y: number, z: number, rate: number, response: number): (number, number)
	local targetYaw = math.atan2(-x, -z)
	local errorYaw = (targetYaw - yaw + math.pi) % (2 * math.pi) - math.pi
	local targetPitch = math.asin(math.clamp(y, -1, 1))
	local steer = -math.clamp(errorYaw * response / math.max(math.rad(rate), 1e-6), -1, 1)
	return steer, targetPitch
end

function Flight.orbit(
	yaw: number,
	pitch: number,
	dx: number,
	dy: number,
	sensitivity: number,
	limit: number
): (number, number)
	return (yaw - dx * sensitivity) % (2 * math.pi),
		math.clamp(pitch - dy * sensitivity, -math.rad(limit), math.rad(limit))
end

return Flight
