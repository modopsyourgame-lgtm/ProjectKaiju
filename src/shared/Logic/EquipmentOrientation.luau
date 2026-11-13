--!strict
local EquipmentOrientation = {}

export type Box = {
	Lo: { number },
	Hi: { number },
	Glass: boolean?,
	Barrel: boolean?,
	Nose: boolean?,
	Driver: boolean?,
}

local function extent(boxes: { Box }, axis: number, sampleAxis: number?, from: number?, to: number?): (number, number)
	local lo, hi = math.huge, -math.huge
	for _, box in boxes do
		if sampleAxis and (box.Hi[sampleAxis] < (from :: number) or box.Lo[sampleAxis] > (to :: number)) then
			continue
		end
		lo = math.min(lo, box.Lo[axis])
		hi = math.max(hi, box.Hi[axis])
	end
	return lo, hi
end

local function sign(value: number, margin: number): number
	return if value > margin then 1 elseif value < -margin then -1 else 0
end

function EquipmentOrientation.infer(group: string, boxes: { Box }, cfg: any): (number?, string)
	local x0, x1 = extent(boxes, 1)
	local z0, z1 = extent(boxes, 3)
	local axis = if x1 - x0 > z1 - z0 then 1 else 3
	local cross = if axis == 1 then 3 else 1
	local lo, hi = extent(boxes, axis)
	local crossLo, crossHi = extent(boxes, cross)
	local y0, y1 = extent(boxes, 2)
	local length, width, height = hi - lo, crossHi - crossLo, y1 - y0
	if length <= 0 or width <= 0 or length / width < cfg.AxisRatio then
		return nil, "가장 긴 수평 축을 구분하기 어려움"
	end

	local middle = (hi + lo) / 2
	local function widthAt(direction: number, fraction: number): number
		local point = middle + direction * length * fraction
		local w0, w1 = extent(boxes, cross, axis, point - length * cfg.SampleBand, point + length * cfg.SampleBand)
		return math.max(0, w1 - w0)
	end
	local function taper(fraction: number): number
		local negative, positive = widthAt(-1, fraction), widthAt(1, fraction)
		if negative == 0 or positive == 0 then
			return 0
		end
		return sign(negative - positive, width * cfg.TaperDifference)
	end

	local function partVote(clue: string): (number, boolean)
		local vote = 0
		for _, box in boxes do
			local isClue = false
			local boxLength = box.Hi[axis] - box.Lo[axis]
			local boxWidth = box.Hi[cross] - box.Lo[cross]
			local offset = (box.Hi[axis] + box.Lo[axis]) / 2 - middle
			if clue == "Glass" then
				isClue = box.Glass == true
					and boxLength <= length * cfg.GlassMaxLength
					and boxWidth <= width * cfg.GlassMaxWidth
			elseif clue == "Barrel" then
				local thin = boxLength >= length * cfg.BarrelMinLength and boxWidth <= width * cfg.BarrelMaxWidth
				local aboveHull = (box.Hi[2] + box.Lo[2]) / 2 >= y0 + height * cfg.BarrelHeight
				isClue = aboveHull
					and thin
					and (box.Barrel == true or math.abs(offset) + boxLength / 2 >= length * cfg.BarrelTip)
			elseif clue == "Driver" then
				isClue = box.Driver == true
			elseif clue == "Nose" then
				isClue = box.Nose == true and boxWidth < width * cfg.GlassMaxWidth
			else
				isClue = box.Barrel == true
			end
			if isClue then
				local direction = sign(offset, length * cfg.CenterMargin)
				if vote ~= 0 and direction ~= 0 and vote ~= direction then
					return 0, true
				end
				if direction ~= 0 then
					vote = direction
				end
			end
		end
		return vote, false
	end

	local first, second, conflict = 0, 0, false
	if #boxes == 1 then
		return nil, "한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움"
	end
	local missing = ""
	local air = group == "Fighter" or group == "Bomber" or group == "Helicopter"
	if air then
		first, conflict = partVote("Glass")
		local named, namedConflict = partVote("Nose")
		second = taper(cfg.OuterSample)
		conflict = conflict or namedConflict or (named ~= 0 and second ~= 0 and named ~= second)
		if second == 0 then
			second = named
		end
		missing = "조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움"
	elseif group == "Ship" then
		first, second = taper(cfg.InnerSample), taper(cfg.OuterSample)
		missing = "뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음"
	elseif group == "Tank" or group == "Artillery" or group == "Rifle" then
		first, conflict = partVote(if group == "Rifle" then "Rifle" else "Barrel")
		second = taper(cfg.OuterSample)
		if second == 0 and first ~= 0 then
			local negative, positive = widthAt(-1, cfg.OuterSample), widthAt(1, cfg.OuterSample)
			-- A barrel sometimes extends past the hull and supplies the only narrow end.
			if first == 1 and positive == 0 and negative > 0 then
				second = 1
			end
			if first == -1 and negative == 0 and positive > 0 then
				second = -1
			end
		end
		missing = if group == "Rifle"
			then "총열과 총구 쪽 폭으로 앞을 확인하기 어려움"
			else "차체에서 포신이 뻗은 방향을 분리하기 어려움"
	else
		first, conflict = partVote("Glass")
		local driver, driverConflict = partVote("Driver")
		local nose, noseConflict = partVote("Nose")
		second = taper(cfg.OuterSample)
		conflict = conflict or driverConflict or noseConflict
		for _, clue in { driver, nose } do
			if clue ~= 0 then
				conflict = conflict or (first ~= 0 and first ~= clue) or (second ~= 0 and second ~= clue)
				if second == 0 then
					second = clue
				end
			end
		end
		missing = "유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요"
	end
	if conflict or (first ~= 0 and second ~= 0 and first ~= second) then
		return nil, "앞쪽 단서가 서로 반대임"
	end
	if first == 0 or second == 0 then
		return nil, missing
	end
	if axis == 3 then
		return if first < 0 then 0 else 180, "확신 높음"
	end
	return if first < 0 then 270 else 90, "확신 높음"
end

return EquipmentOrientation
