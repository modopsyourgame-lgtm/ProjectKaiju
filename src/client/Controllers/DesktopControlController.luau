--!strict
-- PC 비행 시점과 전차 확대. 메뉴·F8·하차에서 마우스와 카메라 소유권을 돌려준다.
local Players = game:GetService("Players")
local Input = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Flight = require(Shared:WaitForChild("Logic"):WaitForChild("MouseFlight"))
local Controller = { Name = "DesktopControlController", Priority = 108 }
local reset: (() -> ())? = nil

function Controller.Init(ctx: { Config: any })
	if reset then
		reset()
	end
	local cfg = ctx.Config.DesktopControls
	if not cfg or not cfg.Enabled then
		return
	end
	local player = Players.LocalPlayer
	local camera: Camera? = nil
	local body: BasePart? = nil
	local previousType: Enum.CameraType? = nil
	local previousMouse = Input.MouseBehavior
	local previousIcon = Input.MouseIconEnabled
	local yaw, pitch, distance = 0, 0, 0
	local fovCamera: Camera? = nil
	local fov: number? = nil
	local function restoreScope()
		if fovCamera and fov then
			fovCamera.FieldOfView = fov
		end
		fovCamera, fov = nil, nil
	end
	local function restore()
		if camera and previousType and camera.CameraType == Enum.CameraType.Scriptable then
			camera.CameraType = previousType
		end
		if camera then
			Input.MouseBehavior, Input.MouseIconEnabled = previousMouse, previousIcon
		end
		camera, body, previousType = nil, nil, nil
	end
	reset = function()
		RunService:UnbindFromRenderStep("DesktopCombatCamera")
		restore()
		restoreScope()
	end
	local priority = if typeof(Enum.RenderPriority.Camera) == "EnumItem" then Enum.RenderPriority.Camera.Value else 200
	RunService:BindToRenderStep("DesktopCombatCamera", priority + 3, function(dt)
		local character = player.Character
		local human = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local current = workspace.CurrentCamera
		local blocked = Input.TouchEnabled
			or Input:GetFocusedTextBox() ~= nil
			or GuiService.MenuIsOpen
			or player:GetAttribute(Names.Attr.DevToolsInputActive) == true
			or Input:IsKeyDown(Enum.KeyCode[cfg.CursorKey])
		local vehicle: Instance? = if human then human.SeatPart else nil
		local driver = vehicle and vehicle:GetAttribute(Names.Attr.VehicleSeatRole) == "Driver"
		while vehicle and vehicle ~= workspace and not vehicle:GetAttribute(Names.Attr.VehicleId) do
			vehicle = vehicle.Parent
		end
		local id = if vehicle then vehicle:GetAttribute(Names.Attr.VehicleId) else nil
		local info = if type(id) == "string" then Vehicles.Info[id] else nil
		local flying = cfg.MouseFlight
			and (
				(driver and info and info.Class == "Air" and (info.FlightModel ~= "Rotary" or cfg.MouseHelicopter))
				or (character and character:GetAttribute(Names.Attr.MonsterFlying) == true)
			)
		local root = if flying
			then (if info
					and vehicle
					and vehicle:IsA("Model")
				then vehicle.PrimaryPart
				else (if character then character.PrimaryPart else nil))
			else nil
		if blocked or not human or human.Health <= 0 or not current or not root then
			restore()
		else
			if current ~= camera or body ~= root then
				restore()
				camera, body, previousType = current, root, current.CameraType
				previousMouse, previousIcon = Input.MouseBehavior, Input.MouseIconEnabled
				-- 헬기는 탑승 전 내려다보던 카메라가 곧바로 전진 입력이 되지 않게 기체 방향에서 시작한다.
				local look = if info and info.FlightModel == "Rotary"
					then root.CFrame.LookVector
					else current.CFrame.LookVector
				yaw, pitch = math.atan2(-look.X, -look.Z), math.asin(math.clamp(look.Y, -1, 1))
				local size = if character and not info
					then character:GetAttribute(Names.Attr.MonsterBodySize)
					else root.Size
				if typeof(size) ~= "Vector3" then
					size = root.Size
				end
				distance = math.max(cfg.CameraMinDistance, size.Magnitude * cfg.CameraDistanceRatio)
			end
			Input.MouseBehavior, Input.MouseIconEnabled = Enum.MouseBehavior.LockCenter, false
			local delta = Input:GetMouseDelta()
			yaw, pitch = Flight.orbit(yaw, pitch, delta.X, delta.Y, cfg.Sensitivity, cfg.PitchLimit)
			local rotation = CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
			local target = root.Position + Vector3.new(0, root.Size.Y * cfg.CameraHeightRatio, 0)
			local desired = CFrame.new(target - rotation.LookVector * distance) * rotation
			current.CameraType = Enum.CameraType.Scriptable
			local follow = current.CFrame.Position
				+ (desired.Position - current.CFrame.Position) * (1 - math.exp(-cfg.FollowResponse * dt))
			current.CFrame = CFrame.new(follow) * rotation
			current.Focus = CFrame.new(target)
		end
		local scope = not blocked
			and human
			and human.Health > 0
			and driver
			and info
			and info.Class == "Ground"
			and info.TurretPart ~= nil
			and Input:IsKeyDown(Enum.KeyCode[cfg.ScopeKey])
		if scope and current then
			if fovCamera ~= current then
				restoreScope()
				fovCamera, fov = current, current.FieldOfView
			end
			current.FieldOfView = cfg.ScopeFov
		else
			restoreScope()
		end
	end)
end

function Controller.Start() end

return Controller
