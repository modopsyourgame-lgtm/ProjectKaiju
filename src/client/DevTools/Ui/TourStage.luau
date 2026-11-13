--!nonstrict
local Workspace = game:GetService("Workspace")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Assets = require(Shared:WaitForChild("Assets"))
local settings = Config.Debug.DevTools.Calibration.Tour

local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local TourStage = {}

local function part(parent, name, frame, size, color)
	local item = Instance.new("Part")
	item.Name = name
	item.Size, item.CFrame, item.Color = size, frame, color
	item.Anchored, item.CanCollide, item.CanTouch, item.CanQuery = true, false, false, false
	item.Parent = parent
	return item
end

local function floorAt(character, size, arrowLength)
	local frame = character:GetPivot()
	local look = frame.LookVector
	local forward = Vector3.new(look.X, 0, look.Z)
	if forward.Magnitude == 0 then
		return nil
	end
	forward = forward.Unit
	local right = Vector3.new(-forward.Z, 0, forward.X)

	local rays = RaycastParams.new()
	rays.FilterType = Enum.RaycastFilterType.Exclude
	rays.FilterDescendantsInstances = { character }
	rays.RespectCanCollide = true
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = { character }
	overlap.RespectCanCollide = true
	overlap.MaxParts = 1

	local depth = size.Z + arrowLength + settings.MarkerGap
	local width = size.X + settings.MarkerGap * 2 + settings.PoleWidth * 2
	local half = depth / 2
	local origin = frame.Position
	for step = 0, settings.SearchAttempts - 1 do
		local middle = origin + forward * (settings.FrontGap + half + step * settings.SearchStep)
		local heights = {}
		for _, offset in { Vector3.zero, forward * half, -forward * half, right * width / 2, -right * width / 2 } do
			local sample = Workspace:Raycast(
				middle + offset + Vector3.yAxis * settings.ProbeUp,
				-Vector3.yAxis * (settings.ProbeUp + settings.ProbeDown),
				rays
			)
			if not sample or sample.Material == Enum.Material.Water then
				break
			end
			table.insert(heights, sample.Position.Y)
		end
		if
			#heights ~= 5
			or math.max(table.unpack(heights)) - math.min(table.unpack(heights)) > settings.MaxFloorDelta
		then
			continue
		end
		local y = math.max(table.unpack(heights))
		local center = Vector3.new(middle.X, y, middle.Z)
		local check = CFrame.lookAt(
			center + Vector3.yAxis * (size.Y / 2 + settings.ArrowThickness),
			center + Vector3.yAxis * (size.Y / 2 + settings.ArrowThickness) + forward
		)
		if #Workspace:GetPartBoundsInBox(check, Vector3.new(width, size.Y, depth), overlap) == 0 then
			local root = center - forward * ((arrowLength + settings.MarkerGap) / 2)
			return CFrame.lookAt(root, root + forward)
		end
	end
	return nil
end

function TourStage.create(character, id, template, yaw)
	local spec = Assets.get(id)
	local size = Vector3.new(table.unpack(spec.Size))
	local maximumLength = size.Z
		* Config.Debug.DevTools.Calibration.MaxScale
		/ ((Config.EquipmentCorrections[id] or {}).Scale or 1)
	local personHeight = settings.PersonMeters
		/ Config.EquipmentDimensions.ReferenceHeightMeters
		* Config.EquipmentDimensions.ReferenceHeightStuds
	local extents = template:GetExtentsSize()
	local oriented = Equipment.orientedSize({ extents.X, extents.Y, extents.Z }, yaw)
	local width, length = oriented[1], oriented[3]
	local reserved = Vector3.new(
		maximumLength * width / length,
		math.max(maximumLength * extents.Y / length, personHeight),
		maximumLength
	)
	local arrowLength = math.clamp(size.Z * settings.ArrowRatio, settings.ArrowMinLength, settings.ArrowMaxLength)
	local floor = floorAt(character, reserved, arrowLength)
	if not floor then
		return nil
	end
	local stage = Instance.new("Model")
	stage.Name = "EquipmentCalibrationTour"
	local root = part(stage, "PreviewRoot", floor * CFrame.new(0, size.Y / 2, 0), size, Color3.new(1, 1, 1))
	root.Transparency = 1
	stage.PrimaryPart = root

	local start = reserved.Z / 2 + settings.MarkerGap
	local thick = settings.ArrowThickness
	local arrow = floor * CFrame.new(0, thick, -start)
	local color = Color3.fromRGB(255, 206, 70)
	part(
		stage,
		"ForwardShaft",
		arrow * CFrame.new(0, 0, -arrowLength / 2),
		Vector3.new(arrowLength / 9, thick, arrowLength),
		color
	)
	local tip = arrow * CFrame.new(0, 0, -arrowLength)
	for _, side in { -1, 1 } do
		local arm = tip * CFrame.Angles(0, math.rad(side * 40), 0)
		part(
			stage,
			"ForwardHead",
			arm * CFrame.new(0, 0, arrowLength / 6),
			Vector3.new(arrowLength / 9, thick, arrowLength / 3),
			color
		)
	end

	local pole = part(
		stage,
		"PersonHeight",
		floor * CFrame.new(reserved.X / 2 + settings.MarkerGap, personHeight / 2, size.Z / 2),
		Vector3.new(settings.PoleWidth, personHeight, settings.PoleWidth),
		Color3.fromRGB(86, 224, 255)
	)
	local label = Instance.new("BillboardGui")
	label.Size = UDim2.fromOffset(120, 28)
	label.StudsOffsetWorldSpace = Vector3.yAxis * personHeight / 2
	label.Parent = pole
	local text = Instance.new("TextLabel")
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundTransparency = 1
	text.TextColor3 = pole.Color
	text.TextStrokeTransparency = 0
	text.TextScaled = true
	text.Text = string.format("%.2f m", settings.PersonMeters)
	text.Parent = label
	stage.Parent = Workspace
	return stage, floor, size
end

return TourStage
