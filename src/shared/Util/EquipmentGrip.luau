--!strict
local Shared = script.Parent.Parent
local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local Config = require(Shared:WaitForChild("Config"))
local Data = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentGrips"))
local Sizes = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentRigs"))
local Grip = {}
function Grip.point(id: string): { number }
	local saved = Config.EquipmentCorrections[id]
	return (saved and saved.Grip) or (Data[id] and Data[id].Point) or { 0, 0, 0 }
end
function Grip.localPoint(id: string, length: number, yaw: number, point: { number }?): Vector3
	local size = Sizes[id] and Sizes[id].Size
	if not size then
		return Vector3.zero
	end
	local factor = length / Equipment.orientedSize(size, yaw)[3]
	return CFrame.Angles(0, math.rad(yaw), 0)
		:VectorToWorldSpace(Vector3.new(table.unpack(point or Grip.point(id))) * factor)
end
function Grip.offset(model: Model): CFrame
	local id = model:GetAttribute("EquipmentAppearance")
	local length = model:GetAttribute("EquipmentVisualLength")
	if type(id) ~= "string" or type(length) ~= "number" then
		return CFrame.identity
	end
	return CFrame.new(-Grip.localPoint(id, length, model:GetAttribute("EquipmentVisualYaw") or 0))
end
return Grip
