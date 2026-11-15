--!strict
local Marker = {}
function Marker.fade(distance: number, start: number, finish: number): number
	return 1 - math.clamp((distance - start) / math.max(1, finish - start), 0, 1)
end
function Marker.place(
	x: number,
	y: number,
	width: number,
	height: number,
	screen: any,
	avoid: { any },
	margin: number
): any
	local left, right = width / 2 + margin, math.max(width / 2 + margin, screen.X - width / 2 - margin)
	local top, bottom = height / 2 + margin, math.max(height / 2 + margin, screen.Y - height / 2 - margin)
	x, y = math.clamp(x, left, right), math.clamp(y, top, bottom)
	local candidates = { y, top, bottom }
	for _, r in avoid do
		table.insert(candidates, math.clamp(r.y - height / 2 - margin, top, bottom))
		table.insert(candidates, math.clamp(r.y + r.h + height / 2 + margin, top, bottom))
	end
	local best, score, distance = y, math.huge, math.huge
	for _, cy in candidates do
		local overlap = 0
		for _, r in avoid do
			overlap += math.max(0, math.min(x + width / 2 + margin, r.x + r.w) - math.max(x - width / 2 - margin, r.x)) * math.max(
				0,
				math.min(cy + height / 2 + margin, r.y + r.h) - math.max(cy - height / 2 - margin, r.y)
			)
		end
		local d = math.abs(cy - y)
		if overlap < score or (overlap == score and d < distance) then
			best, score, distance = cy, overlap, d
		end
	end
	return { x = x - width / 2, y = best - height / 2, w = width, h = height }
end
return Marker
