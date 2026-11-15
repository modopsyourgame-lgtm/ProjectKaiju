--!nonstrict
local Actions = game:GetService("ContextActionService")
local Input = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local settings = require(Shared:WaitForChild("Config")).Debug.DevTools
local Motion = require(Shared:WaitForChild("DevTools"):WaitForChild("FreeCameraMotion"))
local FreeCamera = {}

local action = "DevToolsFreeCamera"
local config = settings.FreeCamera
local keys = Enum.KeyCode

function FreeCamera.start(camera, referenceSize)
	local originalType, originalFrame, originalFocus = camera.CameraType, camera.CFrame, camera.Focus
	local position, direction = originalFrame.Position, originalFrame.LookVector
	local yaw, pitch = math.atan2(-direction.X, -direction.Z), math.asin(direction.Y)
	local held = {}
	local previousMouseBehavior
	local function releaseLook()
		if previousMouseBehavior then
			Input.MouseBehavior = previousMouseBehavior
			previousMouseBehavior = nil
		end
	end
	local function clearInput()
		table.clear(held)
		releaseLook()
	end
	local function capture(_, state, input)
		if state == Enum.UserInputState.Cancel then
			clearInput()
			return Enum.ContextActionResult.Sink
		end
		local down = state == Enum.UserInputState.Begin
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			if down and not Input:GetFocusedTextBox() then
				previousMouseBehavior = previousMouseBehavior or Input.MouseBehavior
				Input.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
			else
				releaseLook()
			end
		else
			held[input.KeyCode] = down and not Input:GetFocusedTextBox() or nil
		end
		return if Input:GetFocusedTextBox() then Enum.ContextActionResult.Pass else Enum.ContextActionResult.Sink
	end
	camera.CameraType = Enum.CameraType.Scriptable
	Actions:BindActionAtPriority(
		action,
		capture,
		false,
		settings.Calibration.InputPriority,
		keys.W,
		keys.A,
		keys.S,
		keys.D,
		keys.Space,
		keys.C,
		Enum.UserInputType.MouseButton2
	)
	local mouse = Input.InputChanged:Connect(function(input)
		if previousMouseBehavior and input.UserInputType == Enum.UserInputType.MouseMovement then
			yaw, pitch = Motion.look(yaw, pitch, input.Delta.X, input.Delta.Y, config)
		end
	end)
	local window = Input.WindowFocusReleased:Connect(clearInput)
	local textBox = Input.TextBoxFocused:Connect(clearInput)
	local function axis(positive, negative)
		return (if held[positive] then 1 else 0) - (if held[negative] then 1 else 0)
	end
	local render = RunService.RenderStepped:Connect(function(dt)
		if Workspace.CurrentCamera ~= camera then
			clearInput()
			return
		end
		local facing = CFrame.fromOrientation(pitch, yaw, 0)
		local offset = facing.RightVector * axis(keys.D, keys.A)
			+ facing.LookVector * axis(keys.W, keys.S)
			+ Vector3.yAxis * axis(keys.Space, keys.C)
		if offset.Magnitude > 0 then
			local slow = Input:IsKeyDown(keys.LeftShift) or Input:IsKeyDown(keys.RightShift)
			position += offset.Unit * Motion.distance(referenceSize, slow, dt, config)
		end
		camera.CFrame = facing + position
		camera.Focus = CFrame.new(position + facing.LookVector * referenceSize)
	end)
	return function()
		Actions:UnbindAction(action)
		render:Disconnect()
		mouse:Disconnect()
		window:Disconnect()
		textBox:Disconnect()
		clearInput()
		camera.CFrame, camera.Focus, camera.CameraType = originalFrame, originalFocus, originalType
	end
end

return FreeCamera
