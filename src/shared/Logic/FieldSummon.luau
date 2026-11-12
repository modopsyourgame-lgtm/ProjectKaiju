--!strict
-- [순수] 현장 차량 소환용 활주로 방향과 가까운 물 셀 선택.
local FieldSummon = {}

export type Point = { x: number, z: number }
export type Runway = { Center: Point, W: number, D: number, Yaw: number }
export type Grid = { OriginX: number, OriginZ: number, CellSize: number, Cols: number, Rows: number }

function FieldSummon.runwayDirection(runway: Runway, at: Point, look: Point): Point?
	local yaw = math.rad(runway.Yaw)
	local rightX, rightZ = math.cos(yaw), -math.sin(yaw)
	local forwardX, forwardZ = -math.sin(yaw), -math.cos(yaw)
	local dx, dz = at.x - runway.Center.x, at.z - runway.Center.z
	local x, z = dx * rightX + dz * rightZ, dx * forwardX + dz * forwardZ
	if math.abs(x) > runway.W / 2 or math.abs(z) > runway.D / 2 then
		return nil
	end
	local axisX, axisZ, offset = rightX, rightZ, x
	if runway.D > runway.W then
		axisX, axisZ, offset = forwardX, forwardZ, z
	end
	local along = look.x * axisX + look.z * axisZ
	local sign = if math.abs(along) > 1e-6 then math.sign(along) else if offset > 0 then -1 else 1
	return { x = axisX * sign, z = axisZ * sign }
end

-- 항행 격자에서 범위 내 셀 중심을 가까운 순서로 시도한다. 같은 거리는 행, 열 순서다.
function FieldSummon.nearestWater(
	grid: Grid,
	at: Point,
	radius: number,
	isNavigable: (number, number) -> boolean,
	isClear: (number, number) -> boolean
): Point?
	local step = grid.CellSize
	local firstCol = math.max(0, math.floor((at.x - radius - grid.OriginX) / step))
	local lastCol = math.min(grid.Cols - 1, math.floor((at.x + radius - grid.OriginX) / step))
	local firstRow = math.max(0, math.floor((at.z - radius - grid.OriginZ) / step))
	local lastRow = math.min(grid.Rows - 1, math.floor((at.z + radius - grid.OriginZ) / step))
	local candidates = {}
	for row = firstRow, lastRow do
		local z = grid.OriginZ + (row + 0.5) * step
		for col = firstCol, lastCol do
			local x = grid.OriginX + (col + 0.5) * step
			local distance = (x - at.x) ^ 2 + (z - at.z) ^ 2
			if distance <= radius ^ 2 and isNavigable(x, z) then
				table.insert(candidates, { x = x, z = z, Distance = distance, Index = row * grid.Cols + col })
			end
		end
	end
	table.sort(candidates, function(a, b)
		return if a.Distance == b.Distance then a.Index < b.Index else a.Distance < b.Distance
	end)
	for _, candidate in candidates do
		if isClear(candidate.x, candidate.z) then
			return { x = candidate.x, z = candidate.z }
		end
	end
	return nil
end

return FieldSummon
