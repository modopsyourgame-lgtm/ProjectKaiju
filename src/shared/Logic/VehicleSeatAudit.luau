--!strict
-- [순수] 좌석·충돌 상자 정합 검사(D-374). 탈것 하나의 최종 좌표(차체 중심이 원점, 단위 studs)에서 두 가지를 잰다:
--   1) 좌석이 충돌 상자 안에 있거나 표면에서 얼마나 떨어져 있는가(서버 탑승 검사가 좌석이 아니라 충돌 표면까지의 거리를 재므로, 좌석이 멀리 떠 있으면 탑승이 거부된다).
--   2) 충돌 상자 전체의 경계가 외형 경계 상자(= 차체 Size, 외형이 기준)를 축마다 얼마나 덮는가(덮임 비율)와 중심이 얼마나 어긋났는가(어긋남).
-- 입력 Vehicle = { Id, Size = {x,y,z}(외형 경계), Visual = { Lo, Hi }?(외형 경계 상자의 위치. 없으면 차체 중심에 놓은 Size. 기본 차량은 회색 차체가 아니라 외형 모델이 기준이라 바닥을 차체 바닥에 맞춘 외형 크기를 넘긴다), Boxes = { {Lo = {x,y,z}, Hi = {x,y,z}} }(차체 중심 기준 최종 충돌 상자), Seats = { {Name, Offset = {x,y,z}} } }.
-- 기준값 limits = Config.EquipmentCollision.Audit(SeatMaxDistance, MinAxisCoverage, MaxCenterOffset). 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변).
--   · SeatDistance = 좌석 중심에서 가장 가까운 상자 표면까지의 거리(상자 안이면 0). 가장 큰 값(최악 좌석)을 돌려준다.
--   · Coverage[축] = (충돌 경계와 외형 경계가 겹친 길이) / 외형 길이(0~1). 외형 밖으로 튀어나온 부분은 세지 않는다. Extent[축] = 충돌 경계 길이 / 외형 길이.
--   · Offset[축] = (충돌 경계 중심 - 외형 중심) / 외형 길이(부호 있음, 위가 +). Volume = 세 축 덮임의 곱(경계 상자끼리 겹친 비율).
--   · Ok = SeatDistance <= SeatMaxDistance ∧ 모든 축 Coverage >= MinAxisCoverage ∧ 모든 축 |Offset| <= MaxCenterOffset. Problems 는 어긋난 이유 목록(문자열).
local VehicleSeatAudit = {}

export type Vec = { number }
export type Box = { Lo: Vec, Hi: Vec }
export type Seat = { Name: string, Offset: Vec }
export type Vehicle = { Id: string, Size: Vec, Visual: Box?, Boxes: { Box }, Seats: { Seat } }
export type Limits = { SeatMaxDistance: number, MinAxisCoverage: number, MaxCenterOffset: number }
export type Result = {
	Id: string,
	SeatDistance: number,
	WorstSeat: string?,
	Coverage: Vec,
	Extent: Vec,
	Offset: Vec,
	Volume: number,
	Ok: boolean,
	Problems: { string },
}

local AXIS_NAMES = { "X", "Y", "Z" }
local TOLERANCE = 1e-4 -- 알고리즘 상수: 경계값(예: 정확히 90%)이 부동소수점 오차로 어긋남이 되지 않게 한다

-- 점에서 상자 표면까지의 거리(상자 안이면 0)
function VehicleSeatAudit.pointToBox(point: Vec, box: Box): number
	local sum = 0
	for axis = 1, 3 do
		local outside = math.max(box.Lo[axis] - point[axis], 0, point[axis] - box.Hi[axis])
		sum += outside * outside
	end
	return math.sqrt(sum)
end

-- 점에서 가장 가까운 상자까지의 거리. 상자가 하나도 없으면 math.huge.
function VehicleSeatAudit.pointToBoxes(point: Vec, boxes: { Box }): number
	local best = math.huge
	for _, box in boxes do
		best = math.min(best, VehicleSeatAudit.pointToBox(point, box))
	end
	return best
end

local function numberOf(limits: any, key: string): number
	local value = if type(limits) == "table" then limits[key] else nil
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		error("VehicleSeatAudit: limits." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

function VehicleSeatAudit.measure(vehicle: Vehicle, limits: Limits): Result
	local maxDistance = numberOf(limits, "SeatMaxDistance")
	local minCoverage = numberOf(limits, "MinAxisCoverage")
	local maxOffset = numberOf(limits, "MaxCenterOffset")
	local problems: { string } = {}

	local seatDistance, worstSeat = 0, nil :: string?
	for _, seat in vehicle.Seats do
		local distance = VehicleSeatAudit.pointToBoxes(seat.Offset, vehicle.Boxes)
		if distance > seatDistance or worstSeat == nil then
			seatDistance, worstSeat = distance, seat.Name
		end
	end
	if #vehicle.Boxes == 0 then
		seatDistance = math.huge
		table.insert(problems, "충돌 상자가 없다")
	elseif seatDistance > maxDistance then
		table.insert(
			problems,
			string.format(
				"좌석 %s 가 충돌 표면에서 %.1f studs 떨어져 있다(한도 %g)",
				tostring(worstSeat),
				seatDistance,
				maxDistance
			)
		)
	end

	local coverage, extent, offset = { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 }
	local volume = 1
	if #vehicle.Boxes > 0 then
		local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
		for _, box in vehicle.Boxes do
			for axis = 1, 3 do
				lo[axis] = math.min(lo[axis], box.Lo[axis])
				hi[axis] = math.max(hi[axis], box.Hi[axis])
			end
		end
		for axis = 1, 3 do
			local visual = vehicle.Visual
			local visualLo = if visual then visual.Lo[axis] else -vehicle.Size[axis] / 2
			local visualHi = if visual then visual.Hi[axis] else vehicle.Size[axis] / 2
			local size = visualHi - visualLo
			local overlap = math.max(0, math.min(hi[axis], visualHi) - math.max(lo[axis], visualLo))
			coverage[axis] = if size > 0 then overlap / size else 0
			extent[axis] = if size > 0 then (hi[axis] - lo[axis]) / size else 0
			offset[axis] = if size > 0 then ((lo[axis] + hi[axis]) / 2 - (visualLo + visualHi) / 2) / size else 0
			volume *= coverage[axis]
			if coverage[axis] + TOLERANCE < minCoverage then
				table.insert(
					problems,
					string.format(
						"%s 축 덮임 %.0f%%(기준 %.0f%%)",
						AXIS_NAMES[axis],
						coverage[axis] * 100,
						minCoverage * 100
					)
				)
			end
			if math.abs(offset[axis]) > maxOffset + TOLERANCE then
				table.insert(
					problems,
					string.format(
						"%s 축 중심 어긋남 %+.0f%%(한도 ±%.0f%%)",
						AXIS_NAMES[axis],
						offset[axis] * 100,
						maxOffset * 100
					)
				)
			end
		end
	else
		volume = 0
	end

	return {
		Id = vehicle.Id,
		SeatDistance = seatDistance,
		WorstSeat = worstSeat,
		Coverage = coverage,
		Extent = extent,
		Offset = offset,
		Volume = volume,
		Ok = #problems == 0,
		Problems = problems,
	}
end

return VehicleSeatAudit
