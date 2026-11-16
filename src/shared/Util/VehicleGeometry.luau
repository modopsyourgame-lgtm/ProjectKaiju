--!strict
local Shared = script.Parent.Parent
local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Names = require(Shared:WaitForChild("Names"))

local VehicleGeometry = {}

function VehicleGeometry.point(vehicle: Model, position: Vector3): Vector3
	local id = vehicle:GetAttribute(Names.Attr.VehicleId)
	local info = if type(id) == "string" then Vehicles.Info[id] else nil
	local hull = if info then info.Geometry else nil
	if hull == nil then
		return position
	end
	local p = Equipment.hullPoint(hull, { position.X, position.Y, position.Z })
	return Vector3.new(p[1], p[2], p[3])
end

-- 벽이나 지면으로 가려진 포구는 회전축으로 되돌린다.
function VehicleGeometry.clearMuzzle(pivot: Vector3, muzzle: Vector3, params: RaycastParams): Vector3
	local offset = muzzle - pivot
	if offset.Magnitude > 0 and workspace:Raycast(pivot, offset, params) ~= nil then
		return pivot
	end
	return muzzle
end

return VehicleGeometry
