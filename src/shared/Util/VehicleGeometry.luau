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

return VehicleGeometry
