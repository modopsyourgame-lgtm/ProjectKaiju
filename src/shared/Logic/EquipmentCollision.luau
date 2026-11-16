--!strict
local Collision = {}
export type Box = { Lo: { number }, Hi: { number } }

function Collision.bounds(items: { Box }): Box
	local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	for _, item in items do
		for axis = 1, 3 do
			lo[axis] = math.min(lo[axis], item.Lo[axis])
			hi[axis] = math.max(hi[axis], item.Hi[axis])
		end
	end
	return { Lo = lo, Hi = hi }
end
local function volume(box: Box): number
	return math.max(0, box.Hi[1] - box.Lo[1]) * math.max(0, box.Hi[2] - box.Lo[2]) * math.max(0, box.Hi[3] - box.Lo[3])
end

-- 큰 부품을 자르지 않고 빈 공간을 덜 막는 위치에서 그룹을 나눈다.
function Collision.partition(items: { Box }, config: any): { Box }
	if #items == 0 then
		return {}
	end
	local groups = { items }
	while #groups < config.MaxBoxes do
		local bestGain, bestGroup, bestLeft, bestRight = 0, nil, nil, nil
		for index, group in groups do
			local box = Collision.bounds(group)
			for axis = 1, 3 do
				for step = 1, config.SplitSteps - 1 do
					local split = box.Lo[axis] + (box.Hi[axis] - box.Lo[axis]) * step / config.SplitSteps
					local left, right = {}, {}
					for _, item in group do
						table.insert(if (item.Lo[axis] + item.Hi[axis]) / 2 < split then left else right, item)
					end
					if #left > 0 and #right > 0 then
						local gain = volume(box) - volume(Collision.bounds(left)) - volume(Collision.bounds(right))
						if gain > bestGain then
							bestGain, bestGroup, bestLeft, bestRight = gain, index, left, right
						end
					end
				end
			end
		end
		if bestGroup == nil or bestGain <= config.MinVolumeGain then
			break
		end
		groups[bestGroup] = bestLeft
		table.insert(groups, bestRight)
	end
	local boxes = {}
	for _, group in groups do
		table.insert(boxes, Collision.bounds(group))
	end
	return boxes
end

function Collision.transform(
	box: Box,
	yaw: number,
	factor: number | { number },
	roll: number?,
	pitch: number?,
	rotate: any?
): Box
	local angle = math.rad(yaw)
	local cos, sin = math.cos(angle), math.sin(angle)
	local points = {}
	for _, x in { box.Lo[1], box.Hi[1] } do
		for _, y in { box.Lo[2], box.Hi[2] } do
			for _, z in { box.Lo[3], box.Hi[3] } do
				local p = if rotate
					then rotate({ x, y, z }, yaw, roll or 0, pitch or 0)
					else { x * cos + z * sin, y, -x * sin + z * cos }
				for axis = 1, 3 do
					p[axis] *= if type(factor) == "number" then factor else factor[axis]
				end
				table.insert(points, { Lo = p, Hi = p })
			end
		end
	end
	return Collision.bounds(points)
end

function Collision.nearestFace(boxes: { Box }, point: { number }, normalAxis: number?): { number }
	local distance = math.huge
	local chosen = point
	for _, box in boxes do
		for axis = 1, 3 do
			if normalAxis and axis ~= normalAxis then
				continue
			end
			for _, face in { box.Lo[axis], box.Hi[axis] } do
				local p = {
					math.clamp(point[1], box.Lo[1], box.Hi[1]),
					math.clamp(point[2], box.Lo[2], box.Hi[2]),
					math.clamp(point[3], box.Lo[3], box.Hi[3]),
				}
				p[axis] = face
				local d = (p[1] - point[1]) ^ 2 + (p[2] - point[2]) ^ 2 + (p[3] - point[3]) ^ 2
				if d < distance then
					distance, chosen = d, p
				end
			end
		end
	end
	return chosen
end
return Collision
