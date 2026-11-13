--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Boarding = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleBoarding"))
local Util = {}
local function eligible(part: Instance): boolean
	return part:IsA("BasePart")
		and (part.CanQuery or part.CanCollide)
		and not part:IsA("Seat")
		and not part:IsA("VehicleSeat")
end
function Util.distance(model: Model, point: Vector3): number
	local distance = math.huge
	for _, part in model:GetDescendants() do
		if eligible(part) then
			local p = (part :: BasePart).CFrame:PointToObjectSpace(point)
			local size = (part :: BasePart).Size
			distance = math.min(distance, Boarding.distance({ p.X, p.Y, p.Z }, { size.X, size.Y, size.Z }))
		end
	end
	return distance
end
function Util.finite(point: any): boolean
	return typeof(point) == "Vector3"
		and point.X == point.X
		and point.Y == point.Y
		and point.Z == point.Z
		and math.abs(point.X) < math.huge
		and math.abs(point.Y) < math.huge
		and math.abs(point.Z) < math.huge
end
function Util.aimAllowed(model: Model, character: Model, root: BasePart, point: any, config: any): boolean
	if not Util.finite(point) or Util.distance(model, point) > config.AimTolerance then
		return false
	end
	local head = character:FindFirstChild("Head")
	local eye = if head and head:IsA("BasePart") then head.Position else root.Position
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local hit = workspace:Raycast(eye, point - eye, params)
	return not hit or hit.Instance:IsDescendantOf(model)
end
return Util
