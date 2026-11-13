--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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

function controller.getShot(id: string): (string, number?, number?)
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
		if Radar.cellCenter(Config.Map.Size, Config.Radar.GridScale, x, z) ~= nil then
			return "Coordinate", x, z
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
	local function input(name: string, right: boolean): TextBox
		local box = Instance.new("TextBox")
		box.Name = name
		box.PlaceholderText = name .. " 000"
		box.Text = ""
		box.TextSize = Config.Radar.TextSize
		box.ClearTextOnFocus = false
		box.Size = UDim2.new(0.5, -cfg.Gap / 2, 1, 0)
		box.Position = UDim2.new(if right then 0.5 else 0, if right then cfg.Gap / 2 else 0, 0, 0)
		box.Parent = inputs
		return box
	end
	xBox, zBox = input("X", false), input("Z", true)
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
		end
		open.Text = (text :: any)[mode]
	end))
end

return controller
