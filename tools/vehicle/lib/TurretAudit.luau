--!nonstrict
-- 포탑·포신 검사(D-388). 외형 모델 파일(.rbxm)과 포탑 지정(Rig 정의)만으로 판정한다. 도구(tools/vehicle/auditModels)와 시험(turret_barrel_parts.spec)이 같이 쓴다.
-- 방향을 맞춘 뒤(앞 = -Z) 포신 부품들의 경계 상자로 잰다.
--   포탑·포신이 다른 부품이어야 하고, 포신 부품이 모델에 있어야 하고, 앞쪽으로 길쭉해야 한다(길이 ÷ 폭·높이 중 큰 값 >= MinElongation).
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local TurretAudit = {}

-- 모델 좌표 → 게임 안 방향. Util/EquipmentVisual.rotation 과 같은 식.
local function orientation(yaw, roll, pitch)
	return roblox.CFrame.Angles(0, math.rad(yaw or 0), 0)
		* roblox.CFrame.Angles(math.rad(pitch or 0), 0, math.rad(roll or 0))
end

-- 부품 묶음의 방향을 맞춘 경계 상자 { Low, High }. 부품이 없으면 nil.
local function orientedBounds(parts, rotation)
	local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	local count = 0
	for _, part in parts do
		count += 1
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
	end
	if count == 0 then
		return nil
	end
	return { Low = low, High = high }
end

local function extentOf(bounds)
	return { bounds.High[1] - bounds.Low[1], bounds.High[2] - bounds.Low[2], bounds.High[3] - bounds.Low[3] }
end

-- settings: { PartAttribute = "EquipmentPartId", MinElongation = 1.5 }
-- definition: Rig 정의({ Groups = { { Turret = {...}, Barrel = {...} } } }) 또는 nil
-- 돌려주는 값: Status = "정상" | "미지정" | "모델 없음" | "포신 없음" | "포탑과 부품 겹침" | "포신 부품이 모델에 없음" | "포신 끝이 뒤쪽" | "앞으로 길쭉하지 않음"
function TurretAudit.check(path, definition, yaw, roll, pitch, settings)
	if not fs.isFile(path) then
		return { Status = "모델 없음" }
	end
	local spec = definition and definition.Groups and definition.Groups[1]
	if not spec then
		return { Status = "미지정" }
	end
	return TurretAudit.checkModel(roblox.deserializeModel(fs.readFile(path))[1], definition, yaw, roll, pitch, settings)
end

-- 이미 읽은 모델(Instance)로 같은 검사를 한다(시험에서 가짜 모델을 만들어 쓴다).
function TurretAudit.checkModel(model, definition, yaw, roll, pitch, settings)
	local spec = definition and definition.Groups and definition.Groups[1]
	if not spec then
		return { Status = "미지정" }
	end
	local rotation = orientation(yaw, roll, pitch)
	local byId, visible = {}, {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			table.insert(visible, part)
			local id = part:GetAttribute(settings.PartAttribute)
			if id ~= nil then
				byId[id] = part
			end
		end
	end
	local result = { Turret = #spec.Turret, Barrel = #spec.Barrel, Overlap = 0, TurretFound = 0, BarrelFound = 0 }
	local turretSet, turretParts, barrelParts = {}, {}, {}
	for _, id in spec.Turret do
		turretSet[id] = true
		if byId[id] then
			result.TurretFound += 1
			table.insert(turretParts, byId[id])
		end
	end
	for _, id in spec.Barrel do
		if turretSet[id] then
			result.Overlap += 1
		end
		if byId[id] then
			result.BarrelFound += 1
			table.insert(barrelParts, byId[id])
		end
	end
	if result.Barrel == 0 then
		result.Status = "포신 없음"
	elseif result.Overlap > 0 then
		result.Status = "포탑과 부품 겹침"
	elseif result.BarrelFound ~= result.Barrel then
		result.Status = "포신 부품이 모델에 없음"
	end
	if result.Status then
		return result
	end
	local barrel = orientedBounds(barrelParts, rotation)
	local turret = orientedBounds(turretParts, rotation)
	local all = orientedBounds(visible, rotation)
	local reference = turret or all -- 포탑 부품이 없으면 차체 중심을 기준으로 본다
	local referenceZ = (reference.Low[3] + reference.High[3]) / 2
	local extent = extentOf(barrel)
	result.Extent = extent
	result.TurretExtent = if turret then extentOf(turret) else nil
	result.Elongation = extent[3] / math.max(extent[1], extent[2], 1e-9)
	-- 포신의 먼 쪽 끝이 기준점의 앞(-Z)인지
	result.TipForward = referenceZ - barrel.Low[3] >= barrel.High[3] - referenceZ
	if not result.TipForward then
		result.Status = "포신 끝이 뒤쪽"
	elseif result.Elongation < settings.MinElongation then
		result.Status = "앞으로 길쭉하지 않음"
	else
		result.Status = "정상"
	end
	return result
end

return TurretAudit
