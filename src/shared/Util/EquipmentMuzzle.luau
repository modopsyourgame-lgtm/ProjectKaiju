--!strict
-- 상세 외형과 같은 치수·방향으로 포구를 계산해 서버 차체에 기록한다.
local Shared = script.Parent.Parent
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Rig = require(script.Parent:WaitForChild("EquipmentRig"))
local Visual = require(script.Parent:WaitForChild("EquipmentVisual"))

local EquipmentMuzzle = {}

local function bounds(frame: CFrame, size: Vector3): (Vector3, Vector3)
	local center = frame.Position
	local function abs(vector: Vector3): Vector3
		return Vector3.new(math.abs(vector.X), math.abs(vector.Y), math.abs(vector.Z))
	end
	local half = (abs(frame.RightVector) * size.X + abs(frame.UpVector) * size.Y + abs(frame.LookVector) * size.Z) / 2
	return center - half, center + half
end

function EquipmentMuzzle.apply(
	model: Model,
	template: Model,
	id: string,
	group: string,
	length: number?,
	yaw: number?,
	roll: number?,
	pitch: number?,
	fit: Vector3?
)
	local primary = model.PrimaryPart
	if not primary then
		return
	end
	local launcher = if group == "Launcher" then Config.FirePreparation.Visuals[id] else nil
	local definition = if group ~= "Launcher" then Rig.definition(id) else nil
	local turret = if definition and definition.Groups then definition.Groups[1] else nil
	local parts = if launcher then launcher.Launcher elseif turret then turret.Barrel else nil
	if not parts or #parts == 0 then
		if group == "Apc" or group == "Artillery" then
			model:SetAttribute(Names.Attr.EquipmentMuzzleHull, fit or primary.Size)
		end
		return
	end
	local pose = Visual.pose(template, length, yaw, roll, pitch, -primary.Size.Y / 2, fit)
	local low = Vector3.new(math.huge, math.huge, math.huge)
	local high = -low
	local tip: Vector3? = nil
	for _, part in template:GetDescendants() do
		if part:IsA("BasePart") and table.find(parts, part:GetAttribute(Config.EquipmentRig.PartAttribute)) then
			local frame, scale = pose.part(part)
			local min, max = bounds(frame, part.Size * scale)
			if tip == nil or min.Z < tip.Z then
				tip = Vector3.new(frame.Position.X, frame.Position.Y, min.Z)
			end
			low = Vector3.new(math.min(low.X, min.X), math.min(low.Y, min.Y), math.min(low.Z, min.Z))
			high = Vector3.new(math.max(high.X, max.X), math.max(high.Y, max.Y), math.max(high.Z, max.Z))
		end
	end
	if not tip then
		return
	end
	if launcher then
		local center = (low + high) / 2
		local hinge = Vector3.new(center.X, low.Y, high.Z)
		tip = hinge + CFrame.Angles(math.rad(launcher.Pitch), 0, 0):VectorToWorldSpace(tip - hinge)
	elseif turret then
		model:SetAttribute(Names.Attr.EquipmentMuzzleYaw, pose.point(Vector3.new(table.unpack(turret.YawPivot))))
		model:SetAttribute(Names.Attr.EquipmentMuzzlePitch, pose.point(Vector3.new(table.unpack(turret.PitchPivot))))
	end
	model:SetAttribute(Names.Attr.EquipmentMuzzle, tip)
end

return EquipmentMuzzle
