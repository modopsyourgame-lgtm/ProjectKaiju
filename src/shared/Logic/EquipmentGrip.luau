--!strict
local Grip = {}
function Grip.infer(boxes: { any }, cfg: any): (any?, string)
	local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	for _, b in boxes do
		for a = 1, 3 do
			lo[a] = math.min(lo[a], b.Lo[a])
			hi[a] = math.max(hi[a], b.Hi[a])
		end
	end
	local axis = if hi[1] - lo[1] > hi[3] - lo[3] then 1 else 3
	local cross = if axis == 1 then 3 else 1
	local length = hi[axis] - lo[axis]
	local middle = (hi[axis] + lo[axis]) / 2
	if length <= 0 or length < (hi[cross] - lo[cross]) * cfg.AxisRatio then
		return nil, "총의 앞뒤 축을 구분하기 어려움"
	end
	local barrel, stock, grip = 0, 0, nil
	local conflict = false
	for _, b in boxes do
		local name = b.Name:lower()
		local offset = (b.Lo[axis] + b.Hi[axis]) / 2 - middle
		local direction = if offset > length * cfg.EndMargin
			then 1
			elseif offset < -length * cfg.EndMargin then -1
			else 0
		if name:find("barrel", 1, true) or name:find("muzzle", 1, true) then
			if b.Hi[2] - b.Lo[2] < length * cfg.ThinRatio and direction ~= 0 then
				conflict = conflict or (barrel ~= 0 and barrel ~= direction)
				barrel = direction
			end
		end
		if name:find("stock", 1, true) or name:find("butt", 1, true) then
			if direction ~= 0 then
				conflict = conflict or (stock ~= 0 and stock ~= direction)
				stock = direction
			end
		end
		-- Charging Handle/Foregrip/bolt Handle은 오른손 손잡이가 아니다.
		if name == "grip" or name == "pistol grip" or name == "pistolgrip" then
			if b.Hi[axis] - b.Lo[axis] <= length * cfg.GripMaxLength then
				if grip then
					conflict = true
				end
				grip = {
					(b.Lo[1] + b.Hi[1]) / 2 / length,
					(b.Lo[2] + b.Hi[2]) / 2 / length,
					(b.Lo[3] + b.Hi[3]) / 2 / length,
				}
			end
		end
	end
	if conflict or (barrel ~= 0 and stock ~= 0 and barrel == stock) then
		return nil, "총열·개머리 또는 손잡이 단서 충돌"
	end
	if barrel == 0 or stock == 0 then
		return nil, "독립 총열·개머리 단서를 모두 확인하지 못함"
	end
	local yaw = if axis == 3 then (if barrel < 0 then 0 else 180) else (if barrel < 0 then 270 else 90)
	return { Yaw = yaw, Point = grip },
		if grip
			then "총열·개머리·오른손 손잡이 일치"
			else "방향 확인, 오른손 손잡이 위치 직접 지정"
end
function Grip.validPoint(point: any, cfg: any): boolean
	if type(point) ~= "table" or #point ~= 3 then
		return false
	end
	for _, v in point do
		if type(v) ~= "number" or v ~= v or math.abs(v) > cfg.MaxOffset then
			return false
		end
	end
	return true
end
return Grip
