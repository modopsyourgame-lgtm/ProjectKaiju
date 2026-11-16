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

-- 포신과 발사관 끝은 상세 외형의 관절과 같은 방식으로 차체에 대해 회전한다.
function VehicleGeometry.muzzle(
	vehicle: Model,
	pivot: Vector3,
	fallback: Vector3,
	yaw: number,
	pitch: number
): (Vector3, Vector3)
	local tip = vehicle:GetAttribute(Names.Attr.EquipmentMuzzle)
	if typeof(tip) ~= "Vector3" then
		return VehicleGeometry.point(vehicle, pivot), VehicleGeometry.point(vehicle, fallback)
	end
	local yawPivot = vehicle:GetAttribute(Names.Attr.EquipmentMuzzleYaw)
	local pitchPivot = vehicle:GetAttribute(Names.Attr.EquipmentMuzzlePitch)
	if typeof(yawPivot) ~= "Vector3" or typeof(pitchPivot) ~= "Vector3" then
		return VehicleGeometry.point(vehicle, pivot), tip -- 전개 완료 발사관 끝
	end
	local heading = CFrame.Angles(0, -math.rad(yaw), 0)
	local elevation = CFrame.Angles(math.rad(pitch), 0, 0)
	local barrelRoot = yawPivot + heading:VectorToWorldSpace(pitchPivot - yawPivot)
	return barrelRoot, barrelRoot + (heading * elevation):VectorToWorldSpace(tip - pitchPivot)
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
