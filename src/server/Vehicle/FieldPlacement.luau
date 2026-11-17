--!strict
-- [Roblox · 서버] 플레이어 앞의 바닥, 차체 공간, 이륙로, 항행 가능한 물을 검사한다.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Logic = Shared:WaitForChild("Logic")
local FarmSummon = require(Logic:WaitForChild("FarmSummon"))
local FieldSummon = require(Logic:WaitForChild("FieldSummon"))
local NavMask = require(Logic:WaitForChild("NavMask"))

local FieldPlacement = {}
local cfg = Config.Vehicle.Summon.Field

export type Request = {
	Character: Model,
	Root: BasePart,
	Size: { number },
	Replaced: { Instance },
	TakeoffDistance: number?,
	Helicopter: boolean?,
	Draft: number?,
	Plan: any,
	RunwayDirection: FieldSummon.Point?,
}

-- groundY = 플레이어 자리의 지면 월드 높이(MapService.getGroundYAt). 높이 지형(D-377)에서 활주로가 있는 공군기지 평탄지는 GroundY 보다 높다(8)라 평지 GroundY 로 재면 "서 있는 높이가 맞지 않다"로 거절된다.
-- 안 주면 plan.GroundY(평지 계획·DevTools 호환).
function FieldPlacement.runwayDirection(plan: any, root: BasePart, groundY: number?): FieldSummon.Point?
	local point = root.Position
	local ground = if groundY ~= nil then groundY else plan.GroundY
	if ground == nil or math.abs(point.Y - ground - cfg.RootToFoot) > cfg.MaxStepUp then
		return nil
	end
	local look = root.CFrame.LookVector
	for _, base in plan.Bases or {} do
		for _, structure in base.Structures or {} do
			if structure.Kind == "Runway" then
				local direction = FieldSummon.runwayDirection({
					Center = structure.Center,
					W = structure.Size.w,
					D = structure.Size.d,
					Yaw = structure.Yaw,
				}, { x = point.X, z = point.Z }, { x = look.X, z = look.Z })
				if direction ~= nil then
					return direction
				end
			end
		end
	end
	return nil
end

local function queryParams(req: Request): (RaycastParams, OverlapParams)
	local ray = RaycastParams.new()
	ray.FilterType = Enum.RaycastFilterType.Exclude
	ray.IgnoreWater = false
	ray.RespectCanCollide = true
	local excluded: { Instance } = { req.Character }
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil and player.Character ~= req.Character then
			table.insert(excluded, player.Character)
		end
	end
	local vehicles = workspace:FindFirstChild(Names.Folder.Vehicles)
	if vehicles ~= nil then
		table.insert(excluded, vehicles)
	end
	ray.FilterDescendantsInstances = excluded

	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	local overlapExcluded: { Instance } = { req.Character }
	for _, model in req.Replaced do
		table.insert(overlapExcluded, model)
	end
	overlap.FilterDescendantsInstances = overlapExcluded
	overlap.RespectCanCollide = true
	return ray, overlap
end

local function ground(x: number, z: number, y: number, ray: RaycastParams): (number?, string?)
	local hit = workspace:Raycast(Vector3.new(x, y + cfg.RayStartHeight, z), Vector3.new(0, -cfg.RayLength, 0), ray)
	if hit == nil then
		return nil, "NoGround"
	end
	if hit.Material == Enum.Material.Water then
		return nil, "Water"
	end
	local part = hit.Instance
	if part ~= nil and part ~= workspace.Terrain then
		local structure = part:GetAttribute(Names.Attr.StructureId)
		if
			part:GetAttribute(Names.Attr.BuildingId) ~= nil
			or (type(structure) == "string" and not string.match(structure, "/Runway$"))
		then
			return nil, "NoSpace"
		end
	end
	if hit.Normal.Y < math.cos(math.rad(cfg.MaxSlopeDegrees)) then
		return nil, "Steep"
	end
	return hit.Position.Y, nil
end

local function clear(center: CFrame, size: Vector3, overlap: OverlapParams): boolean
	for _, part in workspace:GetPartBoundsInBox(center, size, overlap) do
		if part.CanCollide then
			return false
		end
	end
	return true
end

local function checkGround(
	pose: CFrame,
	centerY: number,
	halfWidth: number,
	nearZ: number,
	farZ: number,
	ray: RaycastParams
): string?
	local count = math.max(1, math.ceil((farZ - nearZ) / cfg.SurfaceSampleStep))
	for step = 0, count do
		local z = nearZ + (farZ - nearZ) * step / count
		for _, x in { -halfWidth, 0, halfWidth } do
			local point = (pose * CFrame.new(x, 0, z)).Position
			local height, code = ground(point.X, point.Z, centerY, ray)
			if height == nil then
				return code or "NoGround"
			end
			if math.abs(height - centerY) > cfg.MaxHeightVariation then
				return "Steep"
			end
		end
	end
	return nil
end

local function groundPlacement(req: Request, ray: RaycastParams, overlap: OverlapParams): (CFrame?, string)
	local root = req.Root
	local origin, look = root.Position, root.CFrame.LookVector
	local x, z = look.X, look.Z
	if req.RunwayDirection ~= nil then
		x, z = req.RunwayDirection.x, req.RunwayDirection.z
	end
	local yaw = FarmSummon.yawDegrees(x, z)
	local heading = CFrame.Angles(0, math.rad(yaw), 0)
	local halfWidth = req.Size[1] / 2 + cfg.SideClearance
	local halfLength = req.Size[3] / 2
	local distance = req.TakeoffDistance or 0
	local height = req.Size[2] + (if req.Helicopter then cfg.HelicopterClearance else 0)
	local bestReason = "NoGround"
	for _, offset in cfg.Candidates do
		local localOffset =
			CFrame.new(if req.RunwayDirection then 0 else offset.Right, 0, -(halfLength + offset.Forward))
		local point = (CFrame.new(origin.X, origin.Y, origin.Z) * heading * localOffset).Position
		local y, reason = ground(point.X, point.Z, origin.Y, ray)
		local footY = origin.Y - cfg.RootToFoot
		if y == nil or y - footY > cfg.MaxStepUp or footY - y > cfg.MaxStepDown then
			bestReason = if bestReason == "NoGround" then (reason or "NoGround") else bestReason
			continue
		end
		local bottom = CFrame.new(point.X, y, point.Z) * heading
		local groundReason = checkGround(bottom, y, halfWidth, -halfLength, halfLength, ray)
		if groundReason ~= nil then
			bestReason = groundReason
			continue
		end
		local bottomLift = Config.Vehicle.Summon.SpawnClearance
		local center = bottom * CFrame.new(0, bottomLift + height / 2, 0)
		if not clear(center, Vector3.new(halfWidth * 2, height, req.Size[3]), overlap) then
			bestReason = if req.Helicopter then "NoAirClearance" else "NoSpace"
			continue
		end
		if distance > 0 then
			local runwayReason = checkGround(bottom, y, halfWidth, -halfLength - distance, -halfLength, ray)
			local strip = bottom * CFrame.new(0, bottomLift + height / 2, -halfLength - distance / 2)
			if runwayReason ~= nil or not clear(strip, Vector3.new(halfWidth * 2, height, distance), overlap) then
				bestReason = "ShortRunway"
				continue
			end
		end
		return bottom, "Ok"
	end
	return nil, if distance > 0 then "ShortRunway" else bestReason
end

local function shipPlacement(req: Request, overlap: OverlapParams): (CFrame?, string)
	local water = if req.Plan.Terrain ~= nil then req.Plan.Terrain.Water else nil
	if water == nil then
		return nil, "NoNavigableWater"
	end
	local root = req.Root
	local yaw = FarmSummon.yawDegrees(root.CFrame.LookVector.X, root.CFrame.LookVector.Z)
	local heading = CFrame.Angles(0, math.rad(yaw), 0)
	local draft = req.Draft :: number
	local bottomY = req.Plan.WaterY - draft
	local size = Vector3.new(req.Size[1], req.Size[2], req.Size[3])
	local dx = math.max(1, math.ceil(size.X / (water.CellSize / 2)))
	local dz = math.max(1, math.ceil(size.Z / (water.CellSize / 2)))
	local function navigable(x: number, z: number): boolean
		return NavMask.isNavigableIn(water, x, z)
	end
	local foundWater = false
	local function shipFits(x: number, z: number): boolean
		local bottom = CFrame.new(x, bottomY, z) * heading
		for col = 0, dx do
			for row = 0, dz do
				local sample = (bottom * CFrame.new((col / dx - 0.5) * size.X, 0, (row / dz - 0.5) * size.Z)).Position
				if not navigable(sample.X, sample.Z) or NavMask.bedDepthAt(water, sample.X, sample.Z) < draft then
					return false
				end
			end
		end
		foundWater = true
		return clear(bottom * CFrame.new(0, size.Y / 2, 0), size, overlap)
	end
	local point = FieldSummon.nearestWater(
		water,
		{ x = root.Position.X, z = root.Position.Z },
		cfg.ShipSearchRadius,
		navigable,
		shipFits
	)
	if point == nil then
		return nil, if foundWater then "NoSpace" else "NoNavigableWater"
	end
	return CFrame.new(point.x, bottomY, point.z) * heading, "Ok"
end

function FieldPlacement.find(req: Request): (CFrame?, string)
	local ray, overlap = queryParams(req)
	if req.Draft ~= nil then
		return shipPlacement(req, overlap)
	end
	return groundPlacement(req, ray, overlap)
end

return FieldPlacement
