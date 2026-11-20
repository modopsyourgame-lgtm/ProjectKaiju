--!nonstrict
-- 포탑과 포신이 한 메시로 붙어 있는지 자동 검사(D-389).
-- 외형 모델 파일의 부품(MeshPart 포함)마다 방향을 맞춘 경계 상자(앞 = -Z)를 재서, '위쪽에 있고 앞으로 길게 튀어나온' 부품을 찾는다.
--   포신이 따로 있는 모델은 포탑 부품이 정사각에 가깝고 포신 부품이 아주 가늘다(길이 ÷ 굵기가 크다).
--   한 메시에 붙어 있으면 부품 하나가 포탑 굵기이면서 앞으로 길다: 길이 ÷ 폭 이 Min 이상 Max 미만이고, 길이가 차체 길이의 MinHullFraction 이상이다.
-- 메시 안쪽 정점은 읽을 수 없으므로(메시는 Roblox 에 올라가 있다) 경계 상자로만 판정한다 — 결과는 '의심' 목록이며, 확정은 OBJ 로 내려받아 자르기를 돌릴 때 나온다(scripts/split_barrel).
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local MergedBarrel = {}

local function orientation(yaw, roll, pitch)
	return roblox.CFrame.Angles(0, math.rad(yaw or 0), 0)
		* roblox.CFrame.Angles(math.rad(pitch or 0), 0, math.rad(roll or 0))
end

-- 부품 하나의 방향을 맞춘 경계 상자 { Low, High }
local function bounds(part, rotation)
	local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local point = rotation:VectorToWorldSpace(
					part.CFrame:PointToWorldSpace(
						roblox.Vector3.new(part.Size.X / 2 * sx, part.Size.Y / 2 * sy, part.Size.Z / 2 * sz)
					)
				)
				low = { math.min(low[1], point.X), math.min(low[2], point.Y), math.min(low[3], point.Z) }
				high = { math.max(high[1], point.X), math.max(high[2], point.Y), math.max(high[3], point.Z) }
			end
		end
	end
	return { Low = low, High = high }
end

-- settings: { PartAttribute, MinRatio, MaxRatio, MinHullFraction, MinHeightFraction }
-- HullVolumeFraction: 가장 큰 부품 부피의 이 비율 이상이면 차체로 보고 뺀다.
-- 돌려주는 값: { Suspects = { { PartId, Name, Class, Extent = {폭,높이,길이}, Ratio, HullFraction } }, Parts = 부품 수 } 또는 모델이 없으면 nil
function MergedBarrel.scan(path, yaw, roll, pitch, settings)
	if not fs.isFile(path) then
		return nil
	end
	local model = roblox.deserializeModel(fs.readFile(path))[1]
	local rotation = orientation(yaw, roll, pitch)
	local all, boxes = { Low = { math.huge, math.huge, math.huge }, High = { -math.huge, -math.huge, -math.huge } }, {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			local box = bounds(part, rotation)
			table.insert(boxes, { Part = part, Box = box })
			for axis = 1, 3 do
				all.Low[axis] = math.min(all.Low[axis], box.Low[axis])
				all.High[axis] = math.max(all.High[axis], box.High[axis])
			end
		end
	end
	if #boxes == 0 then
		return nil
	end
	-- 부피가 가장 큰 부품이 차체다(Meshy 모델은 차체 메시 하나 + 포탑 + 포신). 차체는 검사에서 뺀다.
	local largest = 0
	for _, item in boxes do
		local box = item.Box
		item.Volume = (box.High[1] - box.Low[1]) * (box.High[2] - box.Low[2]) * (box.High[3] - box.Low[3])
		largest = math.max(largest, item.Volume)
	end
	local hullLength = all.High[3] - all.Low[3]
	local hullHeight = all.High[2] - all.Low[2]
	local suspects = {}
	for _, item in boxes do
		local box = item.Box
		local width, height, length = box.High[1] - box.Low[1], box.High[2] - box.Low[2], box.High[3] - box.Low[3]
		local centerHeight = ((box.Low[2] + box.High[2]) / 2 - all.Low[2]) / math.max(hullHeight, 1e-9)
		local ratio = length / math.max(width, height, 1e-9)
		-- 차체 전체를 감싸는 큰 부품(차체)은 뺀다: 길이가 차체의 90% 이상이고 높이도 크면 차체
		local isHull = item.Volume >= settings.HullVolumeFraction * largest
			or (length >= 0.9 * hullLength and height >= 0.4 * hullHeight)
		if
			not isHull
			and centerHeight >= settings.MinHeightFraction
			and ratio >= settings.MinRatio
			and ratio < settings.MaxRatio
			and length >= settings.MinHullFraction * hullLength
		then
			table.insert(suspects, {
				PartId = item.Part:GetAttribute(settings.PartAttribute),
				Name = item.Part.Name,
				Class = item.Part.ClassName,
				Extent = { width, height, length },
				Ratio = ratio,
				HullFraction = length / hullLength,
			})
		end
	end
	return { Suspects = suspects, Parts = #boxes, HullLength = hullLength }
end

return MergedBarrel
