--!nonstrict
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Assets = require(Shared:WaitForChild("Assets"))
local EquipmentData = require(Shared:WaitForChild("EquipmentData"))
local settings = Config.Debug.DevTools.Calibration.Tour

local Equipment = require(Shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local Framing = require(Shared:WaitForChild("DevTools"):WaitForChild("PreviewFraming"))
local FreeCamera = require(script.Parent:WaitForChild("FreeCamera"))
local TourStage = {}

local function part(parent, name, frame, size, color)
	local item = Instance.new("Part")
	item.Name = name
	item.Size, item.CFrame, item.Color = size, frame, color
	item.Anchored, item.CanCollide, item.CanTouch, item.CanQuery = true, false, false, false
	item.Parent = parent
	return item
end

local function floorAt(character, size)
	local frame = character:GetPivot()
	local look = frame.LookVector
	local forward = Vector3.new(look.X, 0, look.Z)
	forward = if forward.Magnitude > 0 then forward.Unit else -Vector3.zAxis
	local radius = size.Magnitude / 2
	local origin = frame.Position
		+ forward * (settings.FrontGap + radius)
		+ Vector3.yAxis * (settings.Clearance + radius)
	return CFrame.lookAt(origin, origin + forward)
end

-- 카메라와 외형은 클라이언트에서만 만들고, 미리보기 종료 시 이전 화면을 복구한다.
function TourStage.camera(stage, hudHeight)
	local camera = Workspace.CurrentCamera
	if not camera then
		return function() end, function() end, function() end
	end
	local previousType, previousFrame, previousFocus = camera.CameraType, camera.CFrame, camera.Focus
	local viewOffset = stage.PrimaryPart.CFrame:VectorToWorldSpace(Vector3.new(table.unpack(settings.CameraAngle)))
	local fog = Lighting.FogEnd
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	local density, haze
	if atmosphere then
		density, haze = atmosphere.Density, atmosphere.Haze
		atmosphere.Density, atmosphere.Haze = 0, 0
	end
	Lighting.FogEnd = math.max(fog, settings.PreviewFogEnd)
	local releaseFreeCamera
	local function frame()
		if releaseFreeCamera then
			return
		end
		local bounds, size = stage:GetBoundingBox()
		local viewport = camera.ViewportSize
		local view = CFrame.lookAt(bounds.Position + viewOffset, bounds.Position)
		local corners = {}
		for _, x in { -1, 1 } do
			for _, y in { -1, 1 } do
				for _, z in { -1, 1 } do
					local world = bounds:VectorToWorldSpace(size * Vector3.new(x, y, z) / 2)
					local point = view:VectorToObjectSpace(world)
					table.insert(corners, { point.X, point.Y, point.Z })
				end
			end
		end
		local distance, rise = Framing.fit(corners, camera.FieldOfView, viewport.X, viewport.Y, hudHeight, settings)
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = view.Rotation
			+ (bounds.Position - view.LookVector * distance + view:VectorToWorldSpace(Vector3.yAxis * rise))
		camera.Focus = CFrame.new(bounds.Position)
	end
	local function stopFreeCamera()
		if releaseFreeCamera then
			releaseFreeCamera()
			releaseFreeCamera = nil
		end
	end
	local function setFreeCamera(enabled)
		if enabled and not releaseFreeCamera then
			releaseFreeCamera = FreeCamera.start(camera, stage.PrimaryPart.Size.Magnitude)
		elseif not enabled then
			stopFreeCamera()
			frame()
		end
	end
	local connection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(frame)
	return frame,
		function()
			stopFreeCamera()
			connection:Disconnect()
			Lighting.FogEnd = fog
			if atmosphere and atmosphere.Parent then
				atmosphere.Density, atmosphere.Haze = density, haze
			end
			camera.CFrame, camera.Focus, camera.CameraType = previousFrame, previousFocus, previousType
		end,
		setFreeCamera
end

function TourStage.create(character, id, template, yaw, roll, pitch, markers)
	local spec = Assets.get(id)
	local size = Vector3.new(table.unpack(spec.Size))
	local maximumLength = size.Z
		* Config.Debug.DevTools.Calibration.MaxScale
		/ ((Config.EquipmentCorrections[id] or {}).Scale or 1)
	local personHeight = settings.PersonMeters
		/ Config.EquipmentDimensions.ReferenceHeightMeters
		* Config.EquipmentDimensions.ReferenceHeightStuds
	local extents = template:GetExtentsSize()
	local oriented = Equipment.orientedSize({ extents.X, extents.Y, extents.Z }, yaw, roll, pitch)
	local width, length = oriented[1], oriented[3]
	local reserved = Vector3.new(
		maximumLength * width / length,
		math.max(maximumLength * oriented[2] / length, personHeight),
		maximumLength
	)
	local arrowLength = math.clamp(size.Z * settings.ArrowRatio, settings.ArrowMinLength, settings.ArrowMaxLength)
	local floor = floorAt(character, reserved)
	local stage = Instance.new("Model")
	local hull = EquipmentData.Geometry[id]
	if hull and hull.FitAxes then
		stage:SetAttribute("EquipmentVisualSize", size)
	end
	stage.Name = "EquipmentCalibrationTour"
	local root = part(stage, "PreviewRoot", floor * CFrame.new(0, size.Y / 2, 0), size, Color3.new(1, 1, 1))
	root.Transparency = 1
	stage.PrimaryPart = root
	if markers == false then
		stage.Name = "EquipmentQualityTour"
		stage.Parent = Workspace
		return stage, floor, size
	end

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
