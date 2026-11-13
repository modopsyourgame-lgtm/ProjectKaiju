--!strict
local Framing = {}

-- 카메라 기준 경계 모서리를 UI 아래의 화면 영역에 넣는다.
function Framing.fit(
	points: { { number } },
	fov: number,
	width: number,
	height: number,
	hud: number,
	settings: any
): (number, number)
	local visible = math.clamp(1 - hud / math.max(1, height), settings.MinVisibleFraction, 1)
	local vertical = math.tan(math.rad(fov) / 2)
	local centerSlope = vertical * (1 - visible)
	local horizontal = vertical * math.max(1, width) / math.max(1, height) * settings.CameraPadding
	local halfSlope = vertical * visible * settings.CameraPadding
	local top, bottom = -centerSlope + halfSlope, -centerSlope - halfSlope
	local distance = settings.CameraNearMargin
	for _, point in points do
		local x, y, z = point[1], point[2], point[3]
		distance = math.max(
			distance,
			z + settings.CameraNearMargin,
			z + math.abs(x) / horizontal,
			(y + z * top) / halfSlope,
			(-y - z * bottom) / halfSlope
		)
	end
	return distance, distance * centerSlope
end

return Framing
