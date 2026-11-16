--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Input = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Radar = require(Shared:WaitForChild("Logic"):WaitForChild("Radar"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

local controller = { Name = "TargetingController", Priority = 106 }
local janitor = Janitor.new()
local cfg = Config.Radar.FireControl
local text = Config.Strings.Targeting
local controllers: { [string]: any } = {}
local weaponId: string? = nil
local mode = "Direct"
local selected: number? = nil
local xBox: TextBox? = nil
local zBox: TextBox? = nil
local yBox: TextBox? = nil

local function lockedContacts()
	local radar = controllers.RadarController
	local result = {}
	for _, contact in if radar then radar.getContacts() else {} do
		if contact.Locked then
			table.insert(result, contact)
		end
	end
	table.sort(result, function(a, b)
		return a.Id < b.Id
	end)
	return result
end

local function numberFrom(box: TextBox?): number?
	local value = if box then box.Text else ""
	return if string.match(value, "^%d%d?%d?$") then tonumber(value) else nil
end

function controller.getShot(id: string): (string, number?, number?, number?)
	if id ~= weaponId or mode == "Direct" then
		return "Direct", nil, nil
	end
	if mode == "Radar" then
		for _, contact in lockedContacts() do
			if contact.Id == selected then
				return "Radar", selected, nil
			end
		end
	else
		local x, z = numberFrom(xBox), numberFrom(zBox)
		local y = if yBox then tonumber(yBox.Text) else nil
		if
			Radar.cellCenter(Config.Map.Size, Config.Radar.GridScale, x, z) ~= nil
			and y
			and y % 1 == 0
			and y >= Config.ClanCoordination.MinY
			and y <= Config.ClanCoordination.MaxY
		then
			return "Coordinate", x, z, y
		end
	end
	return "Pending", nil, nil
end

function controller.cycleTarget(delta: number)
	local weapon = if weaponId then (Config.VehicleWeapons :: any)[weaponId] else nil
	local options = lockedContacts()
	if #options == 0 then
		selected = nil
		return
	end
	local current = if delta < 0 then 1 else 0
	for index, contact in options do
		if contact.Id == selected then
			current = index
		end
	end
	selected = options[(current - 1 + delta) % #options + 1].Id
	if weapon and weapon.Targeting and weapon.Targeting.TurnRate then
		mode = "Radar"
	end
end

function controller.selectedTarget(): number?
	return selected
end

function controller.Start(ctx: { Controllers: { [string]: any } })
	janitor:Cleanup()
	weaponId, mode, selected = nil, "Direct", nil
	controllers = ctx.Controllers
	local weapons = controllers.VehicleWeaponController
	if weapons == nil then
		return
	end
	local player = Players.LocalPlayer
	local parent = player:WaitForChild("PlayerGui", Config.Projectile.Client.WaitForChildTimeout)
	if parent == nil then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "FireControl"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.DisplayOrder = Config.Radar.MapDisplayOrder
	gui.Enabled = false
	gui.Parent = parent
	janitor:Add(gui)
	local open = Instance.new("TextButton")
	open.Name = "Open"
	open.AnchorPoint = Vector2.new(1, 0)
	open.Position = UDim2.new(1, -cfg.Margin, 0, Config.Radar.Hud.ControlTop)
	open.Size = UDim2.fromOffset(cfg.Width, cfg.ButtonHeight)
	open.TextSize = Config.Radar.TextSize
	open.TextTruncate = Enum.TextTruncate.AtEnd
	open.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(cfg.Width, cfg.ButtonHeight * cfg.Rows + cfg.Gap * (cfg.Rows - 1))
	panel.BackgroundTransparency = 1
	panel.Visible = false
	panel.Parent = gui
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, cfg.Gap)
	list.Parent = panel

	local function makeButton(id: string, value: string, order: number): TextButton
		local button = Instance.new("TextButton")
		button.Name = id
		button.Text = value
		button.TextSize = Config.Radar.TextSize
		button.TextTruncate = Enum.TextTruncate.AtEnd
		button.LayoutOrder = order
		button.Size = UDim2.new(1, 0, 0, cfg.ButtonHeight)
		button.Parent = panel
		return button
	end
	local direct = makeButton("Direct", text.Direct, 1)
	local guided = makeButton("Radar", text.Radar, 2)
	local coordinate = makeButton("Coordinate", text.Coordinate, 3)
	local target = makeButton("Target", text.NoLock, 4)
	local inputs = Instance.new("Frame")
	inputs.Name = "GridInputs"
	inputs.LayoutOrder = 4
	inputs.Size = UDim2.new(1, 0, 0, cfg.ButtonHeight)
	inputs.BackgroundTransparency = 1
	inputs.Parent = panel
	local function input(name: string, index: number): TextBox
		local box = Instance.new("TextBox")
		box.Name = name
		box.PlaceholderText = name .. " 000"
		box.Text = ""
		box.TextSize = Config.Radar.TextSize
		box.ClearTextOnFocus = false
		box.Size = UDim2.new(1 / 3, -cfg.Gap, 1, 0)
		box.Position = UDim2.fromScale(index / 3, 0)
		box.Parent = inputs
		return box
	end
	xBox, yBox, zBox = input("X", 0), input("Y", 1), input("Z", 2)
	yBox.Text = tostring(Config.Map.GroundY)
	local function choose(value: string)
		mode = value
		panel.Visible = value ~= "Direct"
	end
	janitor:Add(direct.Activated:Connect(function()
		choose("Direct")
	end))
	janitor:Add(guided.Activated:Connect(function()
		choose("Radar")
	end))
	janitor:Add(coordinate.Activated:Connect(function()
		choose("Coordinate")
	end))
	janitor:Add(open.Activated:Connect(function()
		panel.Visible = not panel.Visible
	end))
	janitor:Add(target.Activated:Connect(function()
		controller.cycleTarget(1)
	end))
	local function cycleOnTab()
		local current = weapons.getActiveWeaponId()
		local weapon = if current then (Config.VehicleWeapons :: any)[current] else nil
		if
			not weapon
			or not weapon.Targeting
			or not weapon.Targeting.TurnRate
			or player:GetAttribute(Names.Attr.Faction) ~= Names.Faction.Military
			or player:GetAttribute(Names.Attr.DevToolsInputActive)
			or Input:GetFocusedTextBox() ~= nil
			or GuiService.MenuIsOpen
			or #lockedContacts() == 0
		then
			return false
		end
		weaponId = current
		controller.cycleTarget(1)
		return true
	end
	local actions = game:GetService("ContextActionService")
	local actionName = "CycleGuidedTarget"
	actions:BindActionAtPriority(actionName, function(_, inputState)
		if inputState == Enum.UserInputState.Begin and cycleOnTab() then
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, cfg.CyclePriority, Enum.KeyCode[cfg.CycleKey])
	janitor:Add(function()
		actions:UnbindAction(actionName)
	end)
	janitor:Add(RunService.RenderStepped:Connect(function()
		local current = weapons.getActiveWeaponId()
		if weaponId ~= current then
			weaponId, mode = current, "Direct"
			panel.Visible = false
		end
		local weapon = if weaponId then (Config.VehicleWeapons :: any)[weaponId] else nil
		local targeting = if weapon then weapon.Targeting else nil
		gui.Enabled = targeting ~= nil and player:GetAttribute(Names.Attr.Faction) == Names.Faction.Military
		if not gui.Enabled then
			return
		end
		guided.Visible = targeting.TurnRate ~= nil
		inputs.Visible = mode == "Coordinate"
		target.Visible = mode == "Radar"
		if target.Visible then
			local options = lockedContacts()
			local active = nil
			for _, contact in options do
				if contact.Id == selected then
					active = contact
					break
				end
			end
			if active == nil then
				active = options[1]
				selected = if active then active.Id else nil
			end
			target.Text = if active then string.format(text.Target, active.Name) else text.NoLock
			open.Text = if active and not Input.TouchEnabled
				then string.format(text.CycleTarget, active.Name)
				else text.Radar
		else
			open.Text = (text :: any)[mode]
		end
		local character = player.Character
		local human = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local seat = if human then human.SeatPart else nil
		local vehicle = if seat then seat.Parent else nil
		if vehicle and vehicle:GetAttribute("CoordinateFirePending") then
			open.Text = Config.FirePreparation.Text.AutoAim
		end
		local notice = player:GetAttribute("VehicleFireNotice")
		if notice and (player:GetAttribute("VehicleFireNoticeUntil") or 0) > workspace:GetServerTimeNow() then
			open.Text = Config.FirePreparation.Text[notice] or open.Text
		end
	end))
end

return controller
