--!strict
-- 모델 기준: X 좌우, Y 위, -Z 앞. Yaw * Pitch * Roll 순서.
local Rotation = {}
function Rotation.point(point: { number }, yaw: number, roll: number, pitch: number): { number }
	local x, y, z = point[1], point[2], point[3]
	local r, p, h = math.rad(roll), math.rad(pitch), math.rad(yaw)
	x, y = x * math.cos(r) - y * math.sin(r), x * math.sin(r) + y * math.cos(r)
	y, z = y * math.cos(p) - z * math.sin(p), y * math.sin(p) + z * math.cos(p)
	x, z = x * math.cos(h) + z * math.sin(h), -x * math.sin(h) + z * math.cos(h)
	return { x, y, z }
end
-- corners는 파트 로컬 회전까지 반영한 원본 모델 좌표의 모서리 목록이다.
-- 상세/간략 외형이 같은 원본 목록을 사용해야 전환 시 높이가 튀지 않는다.
function Rotation.floorOffset(
	corners: { { number } },
	yaw: number,
	roll: number,
	pitch: number,
	scale: number,
	floorY: number
): number
	assert(#corners > 0, "model bounds required")
	assert(scale > 0 and scale < math.huge, "positive finite scale required")
	local lowest = math.huge
	for _, point in corners do
		lowest = math.min(lowest, Rotation.point(point, yaw, roll, pitch)[2] * scale)
	end
	return floorY - lowest
end
-- 저장/표시는 0~359 정수. 음수 방향 입력도 같은 범위로 돌아온다.
function Rotation.advance(angle: number, delta: number): number
	assert(
		angle == angle and delta == delta and math.abs(angle) < math.huge and math.abs(delta) < math.huge,
		"finite angles required"
	)
	return math.floor(angle + delta + 0.5) % 360
end
-- 수평 점 분포의 긴 축. 앞/뒤 부호는 판정하지 않으므로 최대 90도만 보정한다.
-- 날개 등으로 폭이 긴 모델은 이 결과만으로 기수 방향을 확정하면 안 된다.
function Rotation.horizontalAxis(points: { { number } }): (number?, number)
	if #points < 2 then
		return nil, 0
	end
	local x, z = 0, 0
	for _, p in points do
		x += p[1]
		z += p[3]
	end
	x /= #points
	z /= #points
	local xx, zz, xz = 0, 0, 0
	for _, p in points do
		local dx, dz = p[1] - x, p[3] - z
		xx += dx * dx
		zz += dz * dz
		xz += dx * dz
	end
	local total = xx + zz
	if total == 0 then
		return nil, 0
	end
	local spread = math.sqrt((xx - zz) ^ 2 + 4 * xz * xz)
	if spread == 0 then
		return nil, 0
	end
	local angle = math.deg(math.atan2(2 * xz, xx - zz)) / 2 - 90
	angle = (angle + 90) % 180 - 90
	return angle, spread / total
end
return Rotation
