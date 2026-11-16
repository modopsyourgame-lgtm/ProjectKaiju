--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Collision = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentCollision"))
local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local Rotation = require(Shared:WaitForChild("Logic"):WaitForChild("EquipmentRotation"))
local Names = require(Shared:WaitForChild("Names"))
local CollisionBody = {}

function CollisionBody.boxes(model: Model): { Collision.Box }?
	local id = model:GetAttribute(Names.Attr.EquipmentAppearance)
	local source = if type(id) == "string" then Config.EquipmentCollisionModels[id] else nil
	if not source then
		return nil
	end
	local yaw = model:GetAttribute("EquipmentVisualYaw") or 0
	local length = model:GetAttribute("EquipmentVisualLength")
	local roll, pitch = model:GetAttribute("EquipmentVisualRoll") or 0, model:GetAttribute("EquipmentVisualPitch") or 0
	local original = Equipment.orientedSize(source.SourceSize, yaw, roll, pitch)
	local factor = if type(length) == "number" then length / original[3] else 1
	local size = model:GetAttribute("EquipmentVisualSize")
	local scales = if typeof(size) == "Vector3" then { size.X / original[1], size.Y / original[2], factor } else factor
	local boxes = {}
	for _, box in source.Boxes do
		table.insert(boxes, Collision.transform(box, yaw, scales, roll, pitch, Rotation.point))
	end
	if model.PrimaryPart then
		local low = Collision.bounds(boxes).Lo[2]
		local lift = -model.PrimaryPart.Size.Y / 2 - low
		for _, box in boxes do
			box.Lo[2] += lift
			box.Hi[2] += lift
		end
	end
	return boxes
end

function CollisionBody.apply(model: Model)
	local boxes = CollisionBody.boxes(model)
	local body = model.PrimaryPart
	if not boxes or not body then
		return
	end
	-- 기존 몸체는 질량·구동 기준점으로 남고 물리 접촉 및 레이는 근사 상자가 맡는다.
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
		end
	end
	for index, box in boxes do
		local lo, hi = Vector3.new(table.unpack(box.Lo)), Vector3.new(table.unpack(box.Hi))
		local part = Instance.new("Part")
		part.Name = "CollisionBox" .. index
		part.Size = hi - lo
		part.CFrame = body.CFrame * CFrame.new((lo + hi) / 2)
		part.Transparency = 1
		part.CanCollide = true
		part.CanQuery = true
		part.CanTouch = false
		part.Massless = true
		part.CastShadow = false
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = body
		weld.Part1 = part
		weld.Parent = part
		part.Parent = model
	end
end

function CollisionBody.windowOffset(model: Model, offset: { number }, size: { number }): { number }
	local boxes = CollisionBody.boxes(model)
	if not boxes then
		return offset
	end
	local axis = 1
	for i = 2, 3 do
		if size[i] < size[axis] then
			axis = i
		end
	end
	return Collision.nearestFace(boxes, offset, axis)
end
return CollisionBody
