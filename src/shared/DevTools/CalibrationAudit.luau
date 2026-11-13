--!strict
local Audit = {}
function Audit.inspect(points: { { number } }, bottom: { { number } }, rotation: any, cfg: any): any
	local angle, confidence = rotation.horizontalAxis(points)
	local yaw = if angle
			and math.abs(angle) >= cfg.AxisMisalignmentDegrees
			and confidence >= cfg.AxisConfidence
		then rotation.advance(0, angle)
		else 0
	local lo, hi = math.huge, -math.huge
	for _, p in points do
		lo = math.min(lo, p[2])
		hi = math.max(hi, p[2])
	end
	local above, below = 0, 0
	local center = (lo + hi) / 2
	for _, p in bottom do
		if p[2] > center + (hi - lo) * cfg.BottomMargin then
			above += 1
		end
		if p[2] < center - (hi - lo) * cfg.BottomMargin then
			below += 1
		end
	end
	local inverted = #bottom >= cfg.MinimumBottomClues and above == #bottom
	local upright = #bottom >= cfg.MinimumBottomClues and below == #bottom
	return {
		Yaw = yaw,
		Roll = if inverted then 180 else 0,
		Pitch = 0,
		Axis = angle,
		Confidence = confidence,
		Vertical = if inverted then "Inverted" elseif upright then "Upright" else "Unknown",
		Clues = #bottom,
	}
end
return Audit
