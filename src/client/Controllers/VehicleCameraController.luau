--!strict
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local VehicleDynamics = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleDynamics"))

local VehicleCameraController = { Name = "VehicleCameraController", Priority = 72 }
local BIND_NAME = "VehicleCameraMotion"
local SUBJECT_BIND = "EnclosedVehicleCamera"
local resetSubject: (() -> ())?

local function vehicleOf(seat: BasePart?): (Model?, string?)
	local current: Instance? = seat
	while current ~= nil and current ~= workspace do
		local id = current:GetAttribute(Names.Attr.VehicleId)
		if current:IsA("Model") and type(id) == "string" then
			return current, id
		end
		current = current.Parent
	end
	return nil, nil
end

function VehicleCameraController.Init(ctx: { Config: any })
	RunService:UnbindFromRenderStep(BIND_NAME)
	local dynamics = ctx.Config.VehicleDynamics
	local config = dynamics.Camera
	local settings = ctx.Config.Vehicle.Occupants
	local player = Players.LocalPlayer
	RunService:UnbindFromRenderStep(SUBJECT_BIND)
	if resetSubject then
		resetSubject()
	end
	local previousMode: Enum.CameraMode? = nil
	local previousMin, previousMax = 0, 0
	local lastCamera: Camera? = nil
	local lastBody: BasePart? = nil
	local function restore()
		if previousMode then
			player.CameraMinZoomDistance = previousMin
			player.CameraMaxZoomDistance = previousMax
			player.CameraMode = previousMode
			previousMode = nil
		end
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if lastCamera and lastCamera.CameraSubject == lastBody and humanoid then
			lastCamera.CameraSubject = humanoid
		end
		lastCamera, lastBody = nil, nil
	end
	resetSubject = restore

	RunService:BindToRenderStep(SUBJECT_BIND, Enum.RenderPriority.Camera.Value - 1, function()
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local vehicle = vehicleOf(if humanoid and humanoid.Health > 0 then humanoid.SeatPart else nil)
		local body = if vehicle and vehicle:GetAttribute(Names.Attr.VehicleHideOccupants) == true
			then vehicle.PrimaryPart
			else nil
		local camera = workspace.CurrentCamera
		if not body or not camera or camera.CameraType == Enum.CameraType.Scriptable then
			if previousMode then
				restore()
			end
			return
		end
		if camera ~= lastCamera or body ~= lastBody then
			restore()
			previousMode, previousMin, previousMax =
				player.CameraMode, player.CameraMinZoomDistance, player.CameraMaxZoomDistance
			local minimum =
				math.clamp(body.Size.Z * settings.CameraHullRatio, settings.CameraMinZoom, settings.CameraMinZoomCap)
			player.CameraMode = Enum.CameraMode.Classic
			player.CameraMaxZoomDistance = math.max(previousMax, minimum)
			player.CameraMinZoomDistance = math.max(previousMin, minimum)
			lastCamera, lastBody = camera, body
		end
		if camera.CameraSubject ~= body then
			camera.CameraSubject = body
		end
	end)
	if not config.Enabled then
		return
	end
	local lastVehicle: Model? = nil
	local smoothed = Vector3.zero
	local moving = false
	local shake = 0
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 2, function(dt)
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local seat = if humanoid and humanoid.Health > 0 then humanoid.SeatPart else nil
		local vehicle, id = vehicleOf(seat)
		local body = if vehicle then vehicle.PrimaryPart else nil
		local camera = workspace.CurrentCamera
		if
			not body
			or not camera
			or camera.CameraType == Enum.CameraType.Scriptable
			or GuiService.ReducedMotionEnabled
		then
			lastVehicle = nil
			return
		end
		local mass = VehicleDynamics.mass(dynamics, id)
		if mass == nil then
			lastVehicle = nil
			return
		end
		local position = body.Position
		local isMoving = body.AssemblyLinearVelocity.Magnitude >= config.DepartureSpeed
		if lastVehicle ~= vehicle then
			lastVehicle = vehicle
			smoothed, moving, shake = position, isMoving, 0
		elseif isMoving and not moving then
			shake = config.SettleSeconds
		end
		moving = isMoving
		smoothed = smoothed:Lerp(position, 1 - math.exp(-dt / mass.Lag))
		local offset = smoothed - position
		if offset.Magnitude > config.MaxLag then
			offset = offset.Unit * config.MaxLag
			smoothed = position + offset
		end
		local fraction = shake / config.SettleSeconds
		local pitch = config.DeparturePitch * math.sin(fraction * math.pi * 2) * fraction
		shake = math.max(0, shake - dt)
		camera.CFrame = (camera.CFrame + offset) * CFrame.Angles(math.rad(pitch), 0, 0)
	end)
end

return VehicleCameraController
