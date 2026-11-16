--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Input = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Prepare = require(Shared:WaitForChild("Logic"):WaitForChild("FirePreparation"))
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

local function readGrid(): (number?, number?, number?, Vector3?)
	local x, z = numberFrom(xBox), numberFrom(zBox)
	local y = if yBox then tonumber(yBox.Text) else nil
	local wx, wz = Radar.cellCenter(Config.Map.Size, Config.Radar.GridScale, x, z)
	if
		wx ~= nil
		and wz ~= nil
		and y
		and y % 1 == 0
		and y >= Config.ClanCoordination.MinY
		and y <= Config.ClanCoordination.MaxY
	then
		return x, z, y, Vector3.new(wx, y, wz)
	end
	return nil, nil, nil, nil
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
		local x, z, y, target = readGrid()
		if target ~= nil then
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
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	local panelHeight = cfg.InlineHeight * 3 + cfg.Gap * 2
	panel.Size = UDim2.fromOffset(cfg.InlineWidth, panelHeight)
	panel.BackgroundTransparency = 1
	panel.Parent = gui
	local function row(name: string, value: string, index: number): TextButton
		local button = Instance.new("TextButton")
		button.Name = name
		button.Text = value
		button.TextSize = Config.Radar.TextSize
		button.TextTruncate = Enum.TextTruncate.AtEnd
		button.Position = UDim2.fromOffset(0, index * (cfg.InlineHeight + cfg.Gap))
		button.Size = UDim2.new(1, 0, 0, cfg.InlineHeight)
		button.Parent = panel
		return button
	end
	local toggle = row("AimMode", text.Direct, 0)
	local fire = row("FireCoordinate", text.FireCoordinate, 2)
	local function input(name: string, value: string, index: number): TextBox
		local box = Instance.new("TextBox")
		box.Name = name
		box.PlaceholderText = name .. " 000"
		box.Text = value
		box.TextSize = Config.Radar.TextSize
		box.ClearTextOnFocus = false
		box.Size = UDim2.new(1 / 3, -cfg.Gap, 0, cfg.InlineHeight)
		box.Position = UDim2.new(index / 3, 0, 0, cfg.InlineHeight + cfg.Gap)
		box.Parent = panel
		return box
	end
	xBox, yBox, zBox = input("X", "", 0), input("Y", "", 1), input("Z", "", 2)
	local marker = Instance.new("TextLabel")
	marker.Name = "CoordinateMarker"
	marker.AutomaticSize = Enum.AutomaticSize.XY
	marker.AnchorPoint = Vector2.new(0.5, 0.5)
	marker.Text = text.CoordinateMarker
	marker.TextSize = cfg.MarkerSize
	marker.TextStrokeTransparency = 0
	marker.BackgroundTransparency = 1
	marker.Visible = false
	marker.Parent = gui
	local aligned = false
	janitor:Add(fire.Activated:Connect(function()
		if aligned and not GuiService.MenuIsOpen and not player:GetAttribute(Names.Attr.DevToolsInputActive) then
			mode = "Coordinate"
			weapons.setFiring(true)
			weapons.setFiring(false)
		end
	end))
	janitor:Add(toggle.Activated:Connect(function()
		if mode ~= "Direct" then
			mode = "Direct"
		else
			controller.cycleTarget(1)
		end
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
		end
		local weapon = if weaponId then (Config.VehicleWeapons :: any)[weaponId] else nil
		local targeting = if weapon then weapon.Targeting else nil
		gui.Enabled = targeting ~= nil and player:GetAttribute(Names.Attr.Faction) == Names.Faction.Military
		if not gui.Enabled then
			return
		end
		local character = player.Character
		local human = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local seat = if human then human.SeatPart else nil
		local vehicle: Instance? = if seat then seat.Parent else nil
		while vehicle ~= nil and not vehicle:GetAttribute(Names.Attr.VehicleId) do
			vehicle = vehicle.Parent
		end
		local prep = if vehicle
			then (Config.FirePreparation.Vehicles :: any)[vehicle:GetAttribute(Names.Attr.VehicleId)]
			else nil
		local _, _, _, target = readGrid()
		local camera = workspace.CurrentCamera
		aligned = false
		marker.Visible = camera ~= nil and target ~= nil
		if camera and target then
			local cf = camera.CFrame
			local delta, direction = target - cf.Position, cf.LookVector
			local id = if vehicle then vehicle:GetAttribute(Names.Attr.VehicleId) else nil
			local info = if type(id) == "string" then Vehicles.Info[id] else nil
			local needsAim = (prep ~= nil and prep.Mode == "Angled")
				or targeting.HighArc
				or (info and info.Class == "Air")
			aligned = not needsAim
				or Prepare.inView(
					{ x = direction.X, y = direction.Y, z = direction.Z },
					{ x = delta.X, y = delta.Y, z = delta.Z },
					Config.FirePreparation.FacingTolerance
				)
			local screen = camera:WorldToViewportPoint(target)
			local bounds, origin = gui.AbsoluteSize, gui.AbsolutePosition
			local edge = cfg.MarkerEdge
			if screen.Z < 0 then
				screen = Vector3.new(
					if delta:Dot(cf.RightVector) < 0 then 0 else camera.ViewportSize.X,
					camera.ViewportSize.Y * 0.5,
					0
				)
			end
			marker.Position = UDim2.fromOffset(
				math.clamp(screen.X - origin.X, edge, math.max(edge, bounds.X - edge)),
				math.clamp(screen.Y - origin.Y, edge, math.max(edge, bounds.Y - edge))
			)
			marker.TextColor3 =
				Color3.fromRGB(table.unpack(if aligned then Config.Radar.TextColor else Config.Radar.WarningColor))
		end
		fire.Active = aligned
		fire.AutoButtonColor = aligned
		fire.Text = if target == nil or aligned then text.FireCoordinate else Config.FirePreparation.Text.CenterTarget
		toggle.Text = (text :: any)[mode]
		if mode == "Radar" then
			local options = lockedContacts()
			local contactChoice = options[1]
			for _, contact in options do
				if contact.Id == selected then
					contactChoice = contact
					break
				end
			end
			selected = if contactChoice then contactChoice.Id else nil
			toggle.Text = if contactChoice then string.format(text.Target, contactChoice.Name) else text.NoLock
		end
		if vehicle and vehicle:GetAttribute("CoordinateFirePending") then
			toggle.Text = Config.FirePreparation.Text.AutoAim
		end
		local notice = player:GetAttribute("VehicleFireNotice")
		if notice and (player:GetAttribute("VehicleFireNoticeUntil") or 0) > workspace:GetServerTimeNow() then
			toggle.Text = Config.FirePreparation.Text[notice] or toggle.Text
		end
		local origin = gui.AbsolutePosition
		local x, y = gui.AbsoluteSize.X - cfg.InlineWidth - cfg.Margin, Config.Radar.Hud.ControlTop
		for _, name in { "AircraftHud", "ShipHud", "VehicleHud" } do
			local other = parent:FindFirstChild(name)
			local status = if other
					and other:IsA("ScreenGui")
					and other.Enabled
				then other:FindFirstChild("Status", true)
				else nil
			if status and status:IsA("GuiObject") and status.Visible and status.AbsoluteSize.X > 0 then
				local left = status.AbsolutePosition.X - origin.X - cfg.InlineWidth - cfg.Margin
				if left >= cfg.Margin then
					x, y = left, status.AbsolutePosition.Y - origin.Y
				end
				break
			end
		end
		panel.Position = UDim2.fromOffset(
			x,
			math.clamp(y, cfg.Margin, math.max(cfg.Margin, gui.AbsoluteSize.Y - panelHeight - cfg.Margin))
		)
	end))
end

return controller
