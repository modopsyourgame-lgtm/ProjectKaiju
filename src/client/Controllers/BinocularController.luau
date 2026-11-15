--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
	local toggle = button("Toggle", text.Binoculars, -cfg.Margin, Config.Radar.Hud.ControlTop)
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
	aim.Position = UDim2.fromScale(0.5, 0.5)
	aim.Size = UDim2.fromOffset(cfg.Width, cfg.Height)
	aim.Parent = gui

	local camera: Camera? = nil
	local previousFov: number? = nil
	local active = false
	local message: string? = nil
	local cellX: number? = nil
	local cellY: number? = nil
	local cellZ: number? = nil
	local sending = false
	local statusUntil = 0
	local function restore()
		if camera ~= nil and previousFov ~= nil then
			camera.FieldOfView = previousFov
		end
		camera, previousFov = nil, nil
	end
	local function setActive(value: boolean)
		active = value
		toggle.Text = if active then text.CloseBinoculars else text.Binoculars
		if not value then
			restore()
		end
	end
	janitor:Add(restore)
	janitor:Add(toggle.Activated:Connect(function()
		if gui.Enabled then
			setActive(not active)
		end
	end))
	janitor:Add(send.Activated:Connect(function()
		local x, z = cellX, cellZ
		if not active or x == nil or z == nil or sending or os.clock() < statusUntil then
			return
		end
		sending = true
		if radio == nil or not radio.sendGrid(x, cellY, z) then
			statusUntil = os.clock() + cfg.StatusSeconds
		end
		sending = false
	end))
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	janitor:Add(RunService.RenderStepped:Connect(function()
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
		aim.Visible = allowed and active
		send.Visible = aim.Visible
		if not allowed and active then
			setActive(false)
		end
		if not active then
			return
		end
		local current = workspace.CurrentCamera
		if current ~= camera then
			restore()
			camera = current
			if current then
				previousFov = current.FieldOfView
				current.FieldOfView = cfg.Fov
			end
		end
		if current == nil then
			return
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
		aim.Text = "+\n" .. (if os.clock() < statusUntil then text.RadioUnavailable else (message or text.NoCoordinate))
	end))
end

return BinocularController
