--!strict
local Players = game:GetService("Players")
local Input = game:GetService("UserInputService")
local Run = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Names = require(Shared.Names)
local Net = require(Shared.Net)
local Janitor = require(Shared.Util.Janitor)
local Layout = require(script.Parent.Parent.Ui.CoordinationLayout)
local Controller = { Name = "VehiclePreparationController", Priority = 107 }
local janitor = Janitor.new()
function Controller.Start()
	janitor:Cleanup()
	local player = Players.LocalPlayer
	local cfg = Config.FirePreparation
	local current: Model? = nil
	local held = false
	local pointer: InputObject? = nil
	local function send(value: boolean)
		if held == value then
			return
		end
		held = value
		Net.fireServer(Names.Remote.VehiclePrepare, value)
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "VehiclePreparation"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.Parent = player:WaitForChild("PlayerGui")
	janitor:Add(gui)
	janitor:Add(function()
		send(false)
	end)
	local button = Instance.new("TextButton")
	button.Name = "Prepare"
	button.AnchorPoint = Vector2.new(1, 0)
	button.Position = UDim2.new(1, -cfg.Ui.Margin, 0, cfg.Ui.Top)
	button.Size = UDim2.fromOffset(cfg.Ui.Width, cfg.Ui.Height)
	button.TextSize = cfg.Ui.TextSize
	button.TextWrapped = true
	button.BackgroundColor3 = Color3.fromRGB(table.unpack(Config.Radar.ButtonColor))
	button.TextColor3 = Color3.fromRGB(table.unpack(Config.Radar.TextColor))
	button.Parent = gui
	local layout = Layout.new(Config, player)
	janitor:Add(button.InputBegan:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.Touch
			or input.UserInputType == Enum.UserInputType.MouseButton1
		then
			pointer = input
			send(true)
		end
	end))
	janitor:Add(button.InputEnded:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.Touch
			or input.UserInputType == Enum.UserInputType.MouseButton1
		then
			send(false)
		end
	end))
	janitor:Add(Input.InputBegan:Connect(function(input, processed)
		if
			not processed
			and current
			and not Input:GetFocusedTextBox()
			and not player:GetAttribute(Names.Attr.DevToolsInputActive)
			and input.KeyCode == Enum.KeyCode[cfg.HoldKey]
		then
			send(true)
		end
	end))
	janitor:Add(Input.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode[cfg.HoldKey] or input == pointer then
			pointer = nil
			send(false)
		end
	end))
	janitor:Add(Input.WindowFocusReleased:Connect(function()
		send(false)
	end))
	janitor:Add(Run.RenderStepped:Connect(function()
		layout({ ["FirePreparation.Prepare"] = button })
		local c = player.Character
		local h = if c then c:FindFirstChildOfClass("Humanoid") else nil
		local seat = if h then h.SeatPart else nil
		local model: Instance? = seat
		while model and model ~= workspace and not model:GetAttribute(Names.Attr.VehicleId) do
			model = model.Parent
		end
		local valid = model
			and model:IsA("Model")
			and h
			and h.Health > 0
			and seat
			and seat:GetAttribute(Names.Attr.VehicleSeatRole) == "Driver"
			and cfg.Vehicles[model:GetAttribute(Names.Attr.VehicleId)]
		local nextModel = if valid then model :: Model else nil
		if current ~= nextModel or Input:GetFocusedTextBox() or player:GetAttribute(Names.Attr.DevToolsInputActive) then
			send(false)
		end
		current = nextModel
		gui.Enabled = current ~= nil
		if current then
			local state = current:GetAttribute("DeploymentState") or "Stowed"
			local notice = current:GetAttribute("DeploymentNotice")
			local text = if Input.TouchEnabled then cfg.TouchText else cfg.Text
			button.Text = if notice
				then cfg.Text[notice]
				elseif held and (state == "Stowed" or state == "Deployed") then text.Holding
				else text[state]
		end
	end))
end
return Controller
