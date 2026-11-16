--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Input = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Radar = require(Shared:WaitForChild("Logic"):WaitForChild("Radar"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

local BinocularController = { Name = "BinocularController", Priority = 106 }
local janitor = Janitor.new()
local cfg = Config.Radar.Binoculars
local text = Config.Strings.Targeting

function BinocularController.Start(ctx: { Controllers: { [string]: any } })
	local data, radio = ctx.Controllers.DataController, ctx.Controllers.ClanCoordinationController
	if data == nil then
		return
	end
	janitor:Cleanup()
	local player = Players.LocalPlayer
	local parent = player:WaitForChild("PlayerGui", Config.Projectile.Client.WaitForChildTimeout)
	if parent == nil then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "Binoculars"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.DisplayOrder = Config.Radar.DisplayOrder
	gui.Enabled = false
	gui.Parent = parent
	janitor:Add(gui)
	local function button(name: string, value: string, x: number, y: number): TextButton
		local b = Instance.new("TextButton")
		b.Name = name
		b.Text = value
		b.TextSize = Config.Radar.TextSize
		b.AnchorPoint = Vector2.new(1, 0)
		b.Position = UDim2.new(1, x, 0, y)
		b.Size = UDim2.fromOffset(cfg.Width, cfg.Height)
		b.Parent = gui
		return b
	end
	local hold = button("Hold", text.HoldBinoculars, -cfg.Margin, Config.Radar.Hud.ControlTop)
	local send = button("Send", text.Send, 0, 0)
	send.AnchorPoint = Vector2.new(0.5, 0)
	send.Position = UDim2.new(0.5, 0, 0.5, cfg.Height + cfg.Margin)
	local aim = Instance.new("TextLabel")
	aim.Name = "Coordinates"
	aim.BackgroundTransparency = 1
	aim.TextColor3 = Color3.fromRGB(table.unpack(Config.Radar.TextColor))
	aim.TextStrokeTransparency = cfg.TextStrokeTransparency
	aim.TextSize = Config.Radar.TextSize
	aim.AnchorPoint = Vector2.new(0.5, 0)
	aim.Position = UDim2.new(0.5, 0, 0.5, cfg.Margin)
	aim.Size = UDim2.fromOffset(cfg.Width, cfg.Height)
	aim.Parent = gui
	local reticle = Instance.new("TextLabel")
	reticle.Name = "Reticle"
	reticle.Position = UDim2.fromScale(0.5, 0.5)
	reticle.AnchorPoint = Vector2.new(0.5, 0.5)
	reticle.AutomaticSize = Enum.AutomaticSize.XY
	reticle.BackgroundTransparency = 1
	reticle.TextSize = cfg.ReticleSize
	reticle.TextColor3 = aim.TextColor3
	reticle.TextStrokeTransparency = cfg.TextStrokeTransparency
	reticle.Text = cfg.ReticleText
	reticle.Parent = gui
	local nightVision = Instance.new("ColorCorrectionEffect")
	nightVision.Name = "BinocularNightVision"
	nightVision.Enabled = false
	nightVision.Brightness = cfg.NightBrightness
	nightVision.Contrast = cfg.NightContrast
	nightVision.Saturation = cfg.NightSaturation
	nightVision.TintColor = Color3.fromRGB(table.unpack(cfg.NightTint))
	nightVision.Parent = Lighting
	janitor:Add(nightVision)

	local camera: Camera? = nil
	local previousFov: number? = nil
	local previousCameraType: Enum.CameraType? = nil
	local previousMouse: Enum.MouseBehavior? = nil
	local previousIcon: boolean? = nil
	local yaw, pitch = 0, 0
	local cameraJustSet = false
	local previousCameraMode: Enum.CameraMode? = nil
	local active, mouseHeld = false, false
	local zoom = cfg.InitialZoom
	local touchHold: InputObject? = nil
	local message: string? = nil
	local cellX: number? = nil
	local cellY: number? = nil
	local cellZ: number? = nil
	local sending = false
	local statusUntil = 0
	local function restore()
		if camera ~= nil and previousFov ~= nil then
			camera.FieldOfView = previousFov
			if previousCameraType ~= nil and camera.CameraType == Enum.CameraType.Scriptable then
				camera.CameraType = previousCameraType
			end
		end
		if previousMouse ~= nil then
			Input.MouseBehavior = previousMouse
			if previousIcon ~= nil then
				Input.MouseIconEnabled = previousIcon
			end
		end
		camera, previousFov, previousCameraType, previousMouse, previousIcon = nil, nil, nil, nil, nil
	end
	local function setActive(value: boolean)
		if value == active then
			return
		end
		active = value
		player:SetAttribute(Names.Attr.BinocularInUse, if value then true else nil)
		nightVision.Enabled = value
		if value then
			previousCameraMode = player.CameraMode
			player.CameraMode = Enum.CameraMode.LockFirstPerson
		else
			restore()
			if previousCameraMode ~= nil then
				player.CameraMode = previousCameraMode
			end
			previousCameraMode = nil
		end
	end
	janitor:Add(function()
		setActive(false)
	end)
	local function sendCoordinates()
		local x, z = cellX, cellZ
		if not active or x == nil or z == nil or sending or os.clock() < statusUntil then
			return
		end
		sending = true
		if radio == nil or not radio.sendGrid(x, cellY, z) then
			statusUntil = os.clock() + cfg.StatusSeconds
		end
		sending = false
	end
	janitor:Add(send.Activated:Connect(sendCoordinates))
	janitor:Add(hold.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			touchHold = input
		end
	end))
	janitor:Add(Input.InputBegan:Connect(function(input, processed)
		if processed or Input:GetFocusedTextBox() ~= nil then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			mouseHeld = true
		elseif input.KeyCode == Enum.KeyCode[cfg.SendKey] then
			sendCoordinates()
		end
	end))
	janitor:Add(Input.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			mouseHeld = false
		elseif input == touchHold then
			touchHold = nil
		end
	end))
	janitor:Add(Input.WindowFocusReleased:Connect(function()
		mouseHeld, touchHold = false, nil
	end))
	janitor:Add(Input.InputChanged:Connect(function(input, processed)
		if not processed and active and input.UserInputType == Enum.UserInputType.MouseWheel then
			zoom = Radar.zoomStep(zoom, input.Position.Z, cfg)
		end
	end))
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	janitor:Add(RunService.RenderStepped:Connect(function(dt)
		local profile = data.getProfile()
		local character = player.Character
		local human = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local allowed = player:GetAttribute(Names.Attr.Faction) == Names.Faction.Military
			and profile ~= nil
			and profile.Unlocked[Names.Item.Mil_Binoculars_T1] == true
			and human ~= nil
			and human.Health > 0
			and human.SeatPart == nil
		gui.Enabled = allowed
		local blocked = GuiService.MenuIsOpen
			or player:GetAttribute(Names.Attr.DevToolsInputActive) == true
			or Input:GetFocusedTextBox() ~= nil
		local emptyHands = character ~= nil and character:GetAttribute(Names.Attr.EquippedWeapon) == nil
		setActive(allowed and emptyHands and not blocked and (mouseHeld or touchHold ~= nil))
		if not allowed then
			mouseHeld, touchHold = false, nil
		end
		hold.Visible = allowed and emptyHands and Input.TouchEnabled
		aim.Visible = active
		reticle.Visible = active
		send.Visible = active and Input.TouchEnabled
		if not active then
			return
		end
		local current = workspace.CurrentCamera
		if current ~= camera then
			restore()
			camera = current
			if current then
				previousFov = current.FieldOfView
				if mouseHeld and touchHold == nil then
					previousCameraType = current.CameraType
					previousMouse, previousIcon = Input.MouseBehavior, Input.MouseIconEnabled
					local look = current.CFrame.LookVector
					yaw = math.atan2(-look.X, -look.Z)
					pitch = math.asin(math.clamp(look.Y, -1, 1))
					cameraJustSet = true
					current.CameraType = Enum.CameraType.Scriptable
				end
			end
		end
		if current == nil or previousFov == nil then
			return
		end
		current.FieldOfView = Radar.zoomFov(previousFov, zoom)
		if previousCameraType ~= nil and character ~= nil then
			Input.MouseBehavior = Enum.MouseBehavior.LockCenter
			Input.MouseIconEnabled = false
			local delta = Input:GetMouseDelta()
			local keys = cfg.FineKeys
			local function held(name: string): number
				return if Input:IsKeyDown(Enum.KeyCode[name]) then 1 else 0
			end
			yaw, pitch = Radar.scopeAim(
				yaw,
				pitch,
				if cameraJustSet then 0 else delta.X,
				if cameraJustSet then 0 else delta.Y,
				held(keys.Right) - held(keys.Left),
				held(keys.Up) - held(keys.Down),
				dt,
				zoom,
				cfg
			)
			cameraJustSet = false
			local head = character:FindFirstChild("Head") or character.PrimaryPart
			if head and head:IsA("BasePart") then
				current.CFrame = CFrame.new(head.Position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
				current.Focus = CFrame.new(head.Position + current.CFrame.LookVector * cfg.FocusDistance)
			end
		end
		local center = current.ViewportSize / 2
		local ray = current:ViewportPointToRay(center.X, center.Y)
		params.FilterDescendantsInstances = if character then { character } else {}
		local hit = workspace:Raycast(ray.Origin, ray.Direction * cfg.ProbeDistance, params)
		message, cellX, cellY, cellZ = nil, nil, nil, nil
		if hit then
			local x, z = Radar.mapCell(Config.Map.Size, Config.Radar.GridScale, hit.Position.X, hit.Position.Z)
			if x ~= nil and z ~= nil then
				cellX, cellY, cellZ = x, math.round(hit.Position.Y), z
				message = string.format(Config.ClanCoordination.Text.Coordinate, x, cellY, z)
			end
		end
		send.Active = message ~= nil and not sending
		local readout = if os.clock() < statusUntil then text.RadioUnavailable else (message or text.NoCoordinate)
		aim.Text = string.format(text.BinocularZoom, zoom) .. "\n" .. readout
		if not Input.TouchEnabled then
			aim.Text ..= "\n" .. text.BinocularsSendHint
		end
	end))
end

return BinocularController
