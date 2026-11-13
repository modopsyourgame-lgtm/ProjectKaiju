--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local CollectionService = game:GetService("CollectionService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Input = require(Shared:WaitForChild("Logic"):WaitForChild("HelicopterInput"))
local HudLayout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local Controller = { Name = "HelicopterController", Priority = 73 }
local cleanup = Janitor.new()
local context: any = nil
local function driven(): Model?
	local character = Players.LocalPlayer.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local seat = if humanoid and humanoid.Health > 0 then humanoid.SeatPart else nil
	if not seat or seat:GetAttribute(Names.Attr.VehicleSeatRole) ~= "Driver" then
		return nil
	end
	local model = seat.Parent
	local info = if model then Vehicles.Info[model:GetAttribute(Names.Attr.VehicleId)] else nil
	return if info and info.FlightModel == "Rotary" then model :: Model else nil
end
function Controller.command(command: string)
	if not context or not driven() or GuiService.MenuIsOpen then
		return
	end
	local controllers = context.Controllers
	if command == "Gear" then
		Net.fireServer(Names.Remote.VehicleGear)
	elseif command == "CycleWeapon" then
		controllers.VehicleWeaponController.cycleSlot(1)
	elseif command == "PreviousTarget" then
		controllers.TargetingController.cycleTarget(-1)
	elseif command == "NextTarget" then
		controllers.TargetingController.cycleTarget(1)
	end
end
function Controller.Start(ctx: any)
	cleanup:Cleanup()
	context = ctx
	local config, player = ctx.Config, Players.LocalPlayer
	local cfg, ui = config.Helicopter, config.Helicopter.Ui
	local drive = ctx.Controllers.AircraftDriveController
	local mods = {}
	for _, name in
		{
			"MapLoadingState",
			"CombatUiState",
			"MonsterHudState",
			"MonsterSelectState",
			"FlightHudState",
			"VehicleUiState",
			"VehicleWeaponHudState",
			"AircraftHudState",
			"ShipHudState",
			"BuildUiState",
			"FarmUiState",
			"SpawnChoiceUiState",
			"BaseUiState",
			"RadioUiState",
		}
	do
		mods[name] = require(Shared.Logic:WaitForChild(name)) -- requires:ignore 고정 HUD 모듈 목록
	end
	local hudContext = HudLayout.contextFor(config, mods)
	local lastSize, stickRects = nil, {}
	local groups = {}
	for _, scene in config.Hud.Scenes do
		if scene.Id == "MilitaryHelicopter" then
			groups = scene.Groups
		end
	end

	local watched: { [Instance]: any } = {}
	local function unwatch(model: Instance)
		if watched[model] then
			watched[model]:Cleanup()
			watched[model] = nil
		end
	end
	local function watch(model: Instance)
		if watched[model] then
			return
		end
		local janitor = Janitor.new()
		watched[model] = janitor
		local function apply(part: Instance)
			if not part:IsA("BasePart") then
				return
			end
			local ancestor: Instance? = part
			while ancestor and ancestor ~= model do
				if cfg.Gear.PartNames[ancestor.Name] or ancestor:GetAttribute(cfg.Gear.PartAttribute) == true then
					part.LocalTransparencyModifier = if model:GetAttribute(cfg.Gear.Attribute) == false then 1 else 0
					return
				end
				ancestor = ancestor.Parent
			end
		end
		local function all()
			for _, part in model:GetDescendants() do
				apply(part)
			end
		end
		janitor:Add(model.DescendantAdded:Connect(apply))
		janitor:Add(model:GetAttributeChangedSignal(cfg.Gear.Attribute):Connect(all))
		janitor:Add(model.Destroying:Connect(function()
			unwatch(model)
		end))
		all()
	end
	cleanup:Add(CollectionService:GetInstanceAddedSignal(Names.Tag.Vehicle):Connect(watch))
	cleanup:Add(CollectionService:GetInstanceRemovedSignal(Names.Tag.Vehicle):Connect(unwatch))
	for _, model in CollectionService:GetTagged(Names.Tag.Vehicle) do
		watch(model)
	end
	cleanup:Add(function()
		for model in watched do
			unwatch(model)
		end
	end)
	local gui = Instance.new("ScreenGui")
	gui.Name = "HelicopterControls"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = ui.DisplayOrder
	gui.Enabled = false
	gui.Parent = player:WaitForChild("PlayerGui")
	cleanup:Add(gui)
	local scale = Instance.new("UIScale")
	scale.Parent = gui
	local function button(name: string): TextButton
		local b = Instance.new("TextButton")
		b.Name, b.TextSize = name, ui.TextSize
		b.BackgroundColor3 = Color3.fromRGB(table.unpack(ui.Background))
		b.TextColor3 = Color3.fromRGB(table.unpack(ui.Foreground))
		b.BackgroundTransparency = ui.Transparency
		b.Active = true
		b.Parent = gui
		return b
	end
	local gear, target = button("Gear"), button("NextTarget")
	cleanup:Add(gear.Activated:Connect(function()
		Controller.command("Gear")
	end))
	cleanup:Add(target.Activated:Connect(function()
		Controller.command("NextTarget")
	end))
	local sticks = {}
	local function moveStick(name: string, stick: any, input: InputObject)
		local pad = stick.Pad
		local center = pad.AbsolutePosition + pad.AbsoluteSize / 2
		local radius = math.min(pad.AbsoluteSize.X, pad.AbsoluteSize.Y) / 2
		local values = Input.stick(input.Position.X - center.X, input.Position.Y - center.Y, radius)
		drive.setTouchRotary(name, values[1], values[2])
		local travel = math.max(0, 0.5 - stick.Knob.AbsoluteSize.X / (4 * radius))
		stick.Knob.Position = UDim2.fromScale(0.5 + values[1] * travel, 0.5 + values[2] * travel)
	end
	for _, name in { "Left", "Right" } do
		local pad = button(name .. "Stick")
		pad.Text = if name == "Left" then ui.LeftLabel else ui.RightLabel
		pad.TextWrapped = true
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = pad
		local knob = Instance.new("Frame")
		knob.Name = "Knob"
		knob.AnchorPoint = Vector2.new(0.5, 0.5)
		knob.Position = UDim2.fromScale(0.5, 0.5)
		knob.Size = UDim2.fromOffset(ui.KnobDiameter, ui.KnobDiameter)
		knob.BackgroundColor3 = Color3.fromRGB(table.unpack(ui.Foreground))
		knob.BackgroundTransparency = ui.Transparency
		knob.Parent = pad
		local round = corner:Clone()
		round.Parent = knob
		local stick = { Pad = pad, Knob = knob, Input = nil :: InputObject? }
		sticks[name] = stick
		cleanup:Add(pad.InputBegan:Connect(function(input: InputObject)
			if gui.Enabled and input.UserInputType == Enum.UserInputType.Touch and not stick.Input then
				stick.Input = input
				moveStick(name, stick, input)
			end
		end))
	end
	local function reset()
		ctx.Controllers.VehicleWeaponController.setFiring(false)
		for name, stick in sticks do
			stick.Input = nil
			stick.Knob.Position = UDim2.fromScale(0.5, 0.5)
			drive.setTouchRotary(name, 0, 0)
		end
	end
	cleanup:Add(UserInputService.InputChanged:Connect(function(input: InputObject)
		for name, stick in sticks do
			if input == stick.Input then
				moveStick(name, stick, input)
			end
		end
	end))
	cleanup:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		for name, stick in sticks do
			if input == stick.Input then
				stick.Input = nil
				drive.setTouchRotary(name, 0, 0)
				stick.Knob.Position = UDim2.fromScale(0.5, 0.5)
			end
		end
	end))
	cleanup:Add(UserInputService.WindowFocusReleased:Connect(reset))
	cleanup:Add(UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or UserInputService:GetFocusedTextBox() then
			return
		end
		for _, command in { "Gear", "CycleWeapon", "PreviousTarget", "NextTarget" } do
			if input.KeyCode == Enum.KeyCode[cfg.Keys[command]] then
				Controller.command(command)
			end
		end
	end))
	local controls, controlsDisabled = nil, false
	local alive = true
	-- 기본 이동/점프 스틱을 잠시 숨겨 같은 터치가 헬기와 캐릭터를 동시에 조작하지 않게 한다.
	task.spawn(function()
		local scripts = player:WaitForChild("PlayerScripts")
		local module = scripts:WaitForChild("PlayerModule", config.Aircraft.Client.WaitForChildTimeout)
		if module and alive then
			controls = require(module):GetControls() -- requires:ignore Roblox 기본 PlayerModule
		end
	end)
	local function setRect(item: GuiObject, r: any)
		item.Position, item.Size = UDim2.fromOffset(r.x, r.y), UDim2.fromOffset(r.w, r.h)
	end
	local function refresh()
		local model = driven()
		local mobile = UserInputService.TouchEnabled
		local shown = model ~= nil and mobile and not GuiService.MenuIsOpen
		if (gui.Enabled and not shown) or (model and GuiService.MenuIsOpen) then
			reset()
		end
		gui.Enabled = shown
		local disable = model ~= nil and mobile
		if controls and controlsDisabled ~= disable then
			controlsDisabled = disable
			if disable then
				controls:Disable()
			else
				controls:Enable()
			end
		end
		if not shown then
			return
		end
		scale.Scale = config.Platform.Mobile.UiScale
		local aircraft = ctx.Controllers.AircraftController.getView()
		local layout = if aircraft then aircraft:GetLayout() else nil
		local camera = workspace.CurrentCamera
		if layout and camera then
			setRect(gear, layout.Up)
			setRect(target, layout.Down)

			if lastSize ~= camera.ViewportSize then
				lastSize = camera.ViewportSize
				for _, element in
					HudLayout.collect(hudContext, groups, { W = lastSize.X, H = lastSize.Y, Touch = true })
				do
					if element.Group == "Helicopter" then
						stickRects[element.Id:match("%.(.+)Stick")] = element.Rect
					end
				end
			end
			for name, stick in sticks do
				setRect(stick.Pad, stickRects[name])
			end
		end
		gear.Text = if model:GetAttribute(cfg.Gear.Attribute) == false then ui.GearUp else ui.GearDown
		target.Text = ui.NextTarget
	end
	local elapsed = 0
	cleanup:Add(RunService.RenderStepped:Connect(function(dt)
		elapsed += dt
		if elapsed >= ui.RefreshSeconds then
			elapsed = 0
			refresh()
		end
	end))
	cleanup:Add(function()
		alive = false
		reset()
		if controlsDisabled and controls then
			controls:Enable()
		end
		context = nil
	end)
	cleanup:Add(player.Destroying:Connect(function()
		cleanup:Cleanup()
	end))
end
return Controller
