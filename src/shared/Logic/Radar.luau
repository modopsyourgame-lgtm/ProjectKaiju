--!strict
-- 레이더 탐지와 좌표·나침반 표시를 위한 순수 계산.
local Radar = {}

export type Vec = { x: number, y: number, z: number }

function Radar.detects(origin: Vec, target: Vec, radius: number): boolean
	local dx, dy, dz = target.x - origin.x, target.y - origin.y, target.z - origin.z
	return dx * dx + dy * dy + dz * dz <= radius * radius
end

function Radar.damageShare(reward: number, fraction: number, count: number): number
	return if count > 0 and reward > 0 then reward * fraction / count else 0
end

function Radar.heading(x: number, z: number): number
	return math.deg(math.atan2(x, -z)) % 360
end

function Radar.bearingOffset(heading: number, bearing: number): number
	return (bearing - heading + 180) % 360 - 180
end

function Radar.mapCell(size: number, scale: number, x: number, z: number): (number?, number?)
	local nx, nz = x / size + 0.5, z / size + 0.5
	if not (nx >= 0 and nx <= 1 and nz >= 0 and nz <= 1) then
		return nil, nil
	end
	return math.min(scale - 1, math.floor(nx * scale)), math.min(scale - 1, math.floor(nz * scale))
end

local function validCell(value: any, scale: number): boolean
	return type(value) == "number" and value >= 0 and value < scale and value == math.floor(value)
end

function Radar.cellCenter(size: number, scale: number, x: any, z: any): (number?, number?)
	if not validCell(x, scale) or not validCell(z, scale) then
		return nil, nil
	end
	return ((x + 0.5) / scale - 0.5) * size, ((z + 0.5) / scale - 0.5) * size
end

-- 확대율은 시야각의 절반 탄젠트에 대한 비율이다.
function Radar.zoomStep(current: number, wheel: number, cfg: any): number
	if wheel ~= wheel then
		return current
	end
	return math.clamp(current * cfg.WheelZoomFactor ^ wheel, cfg.MinZoom, cfg.MaxZoom)
end

function Radar.zoomFov(normalFov: number, zoom: number): number
	return math.deg(2 * math.atan(math.tan(math.rad(normalFov) / 2) / zoom))
end

function Radar.scopeAim(
	yaw: number,
	pitch: number,
	dx: number,
	dy: number,
	fineX: number,
	fineY: number,
	dt: number,
	zoom: number,
	cfg: any
): (number, number)
	local fineStep = math.rad(cfg.FineTurnSpeed) * dt
	local limit = math.rad(cfg.PitchLimit)
	yaw = (yaw - (dx * cfg.MouseSensitivity + fineX * fineStep) / zoom) % (2 * math.pi)
	pitch = math.clamp(pitch + (-dy * cfg.MouseSensitivity + fineY * fineStep) / zoom, -limit, limit)
	return yaw, pitch
end

return Radar
