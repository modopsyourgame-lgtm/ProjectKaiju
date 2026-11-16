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

-- 헬기는 시선 아래 = 전진 기울임, 시선 위 = 후진 기울임. 높이/롤은 독립 키로 조절한다.
-- 방향키 피치를 누르면 마우스 피치보다 우선하므로 기존 보조 조작도 사용할 수 있다.
function Flight.rotaryThrottle(keyThrottle: number, targetPitch: number, tiltAngle: number): number
	if keyThrottle ~= 0 then
		return math.clamp(keyThrottle, -1, 1)
	end
	return -math.clamp(targetPitch / math.max(math.rad(tiltAngle), 1e-6), -1, 1)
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
