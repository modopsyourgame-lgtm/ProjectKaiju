--!strict
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Logic = Shared:WaitForChild("Logic")
local Radar = require(Logic:WaitForChild("Radar"))
local HudLayout = require(Logic:WaitForChild("HudLayout"))
local Coast = require(Logic:WaitForChild("Coast"))
local River = require(Logic:WaitForChild("River"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

type Contact = { Id: number, Name: string, Position: Vector3, Locked: boolean }
type Source = { Id: number, Kind: string, Position: Vector3 }
type Marker = { Map: TextButton, Hud: TextLabel }
type Rect = { x: number, y: number, w: number, h: number }

local RadarController = { Name = "RadarController", Priority = 105 }
local janitor = Janitor.new()
local cfg, text = Config.Radar, Config.Strings.Radar
local compassCfg = Config.Ui.RadarCompass
local military, monster, civilian = Names.Faction.Military, Names.Faction.Monster, Names.Faction.Civilian
local contacts: { Contact } = {}
local sources: { Source } = {}
local operator = false

function RadarController.getContacts(): { Contact }
	return contacts
end

local function color(rgb: { number }): Color3
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function place(gui: GuiObject, rect: Rect)
	gui.Position = UDim2.fromOffset(rect.x, rect.y)
	gui.Size = UDim2.fromOffset(rect.w, rect.h)
end

local function screen(parent: PlayerGui, name: string, order: number): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.DisplayOrder = order
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.Parent = parent
	janitor:Add(gui)
	return gui
end

local function label(parent: Instance, name: string, value: string, size: number): TextLabel
	local gui = Instance.new("TextLabel")
	gui.Name = name
	gui.Text = value
	gui.TextSize = size
	gui.Font = Enum.Font.GothamBold
	gui.TextColor3 = color(cfg.TextColor)
	gui.BackgroundTransparency = 1
	gui.Parent = parent
	return gui
end

local function button(parent: Instance, name: string, value: string): TextButton
	local gui = Instance.new("TextButton")
	gui.Name = name
	gui.Text = value
	gui.TextSize = cfg.TextSize
	gui.Font = Enum.Font.GothamBold
	gui.TextColor3 = color(cfg.TextColor)
	gui.BackgroundColor3 = color(cfg.ButtonColor)
	gui.BorderSizePixel = 0
	gui.Parent = parent
	return gui
end

local function frame(parent: Instance, name: string, rgb: { number }): Frame
	local gui = Instance.new("Frame")
	gui.Name = name
	gui.BackgroundColor3 = color(rgb)
	gui.BorderSizePixel = 0
	gui.Parent = parent
	return gui
end

local function drawWater(map: Frame)
	local coast = Coast.build(Config.Map)
	local rivers = River.build(Config.Map)
	local samples = cfg.Map.WaterSamples
	local side = Config.Map.Size
	for row = 0, samples - 1 do
		local z = ((row + 0.5) / samples - 0.5) * side
		local first: number? = nil
		for column = 0, samples do
			local x = ((column + 0.5) / samples - 0.5) * side
			local water = column < samples and (Coast.isSea(coast, x, z) or River.isRiver(rivers, x, z))
			if water and first == nil then
				first = column
			elseif not water and first ~= nil then
				local band = frame(map, "Water", cfg.WaterColor)
				band.Position = UDim2.fromScale(first / samples, row / samples)
				band.Size = UDim2.fromScale((column - first) / samples, 1 / samples)
				first = nil
			end
		end
	end
end

function RadarController.Start()
	janitor:Cleanup()
	local player = Players.LocalPlayer
	local gui = player:WaitForChild("PlayerGui", Config.Projectile.Client.WaitForChildTimeout) :: PlayerGui?
	if gui == nil then
		return
	end
	local hud = screen(gui, "RadarHud", cfg.DisplayOrder)
	local modal = screen(gui, "RadarMap", cfg.MapDisplayOrder)
	modal.Enabled = false
	local compassScreen = screen(gui, "RadarCompass", cfg.DisplayOrder)
	compassScreen.IgnoreGuiInset = true
	compassScreen.ScreenInsets = Enum.ScreenInsets.None
	local strip = frame(compassScreen, "Compass", cfg.PanelColor)
	local coordinates = label(compassScreen, "Coordinates", "", compassCfg.CoordinateTextSize)
	coordinates.BackgroundTransparency = 0
	coordinates.BackgroundColor3 = color(cfg.PanelColor)
	local warning = label(compassScreen, "RadarWarning", text.Caught, cfg.TextSize)
	warning.TextColor3 = color(cfg.WarningColor)
	local mapButton = button(hud, "OpenMap", text.Map)
	mapButton.AnchorPoint = Vector2.new(1, 0)
	mapButton.Size = UDim2.fromOffset(cfg.Hud.ButtonWidth, cfg.Hud.ButtonHeight)
	mapButton.Position =
		UDim2.new(1, -cfg.Hud.Margin - cfg.FireControl.InlineWidth - cfg.Hud.ControlGap, 0, cfg.Hud.ControlTop)
	local backdrop = button(modal, "Backdrop", "")
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundTransparency = cfg.Map.BackdropTransparency
	local panel = frame(backdrop, "MapPanel", cfg.PanelColor)
	panel.Active = true
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	local heading = label(panel, "Title", text.Map, cfg.TextSize)
	heading.Position = UDim2.fromOffset(cfg.Map.Padding, 0)
	heading.Size = UDim2.new(1, -cfg.Map.CloseWidth - 2 * cfg.Map.Padding, 0, cfg.Map.HeadingHeight)
	heading.TextXAlignment = Enum.TextXAlignment.Left
	local close = button(panel, "Close", text.Close)
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, -cfg.Map.Padding, 0, 0)
	close.Size = UDim2.fromOffset(cfg.Map.CloseWidth, cfg.Map.HeadingHeight)
	local map = frame(panel, "Grid", cfg.MapColor)
	map.Position = UDim2.fromOffset(cfg.Map.Padding, cfg.Map.HeadingHeight + cfg.Map.Padding)
	map.Size = UDim2.new(1, -2 * cfg.Map.Padding, 1, -cfg.Map.HeadingHeight - 2 * cfg.Map.Padding)
	map.ClipsDescendants = true
	drawWater(map)

	for index = 0, cfg.GridDivisions - 1 do
		local at = index / cfg.GridDivisions
		local vertical = frame(map, "GridX", cfg.GridColor)
		vertical.Position = UDim2.fromScale(at, 0)
		vertical.Size = UDim2.new(0, 1, 1, 0)
		local horizontal = frame(map, "GridZ", cfg.GridColor)
		horizontal.Position = UDim2.fromScale(0, at)
		horizontal.Size = UDim2.new(1, 0, 0, 1)
		local value = string.format("%03d", math.floor(at * cfg.GridScale))
		local x = label(map, "X", value, cfg.GridTextSize)
		x.ZIndex = map.ZIndex + 1
		x.Position = UDim2.fromScale(at, 0)
		x.Size = UDim2.fromScale(1 / cfg.GridDivisions, 1 / cfg.GridDivisions)
		local z = label(map, "Z", value, cfg.GridTextSize)
		z.ZIndex = x.ZIndex
		z.Visible = index ~= 0
		z.Position = UDim2.fromScale(0, at)
		z.Size = x.Size
	end

	local sound: Sound? = nil
	if cfg.RadarWarning.SoundId ~= "" then
		local created = Instance.new("Sound")
		created.Name = "RadarWarningSound"
		local id = cfg.RadarWarning.SoundId
		created.SoundId = if string.match(id, "^%d+$") then "rbxassetid://" .. id else id
		created.Volume = cfg.RadarWarning.Volume
		created.Looped = true
		created.Parent = hud
		sound = created
	end
	local ticks: { TextLabel } = {}
	for _ = 0, math.ceil(2 * cfg.CompassHalfAngle / cfg.CompassStep) + 1 do
		local tick = label(strip, "Tick", "", compassCfg.TickTextSize)
		tick.AnchorPoint = Vector2.new(0.5, 0.5)
		tick.Size =
			UDim2.new(cfg.CompassStep / (2 * cfg.CompassHalfAngle), 0, 0, compassCfg.Height - compassCfg.BearingHeight)
		table.insert(ticks, tick)
	end
	strip.ClipsDescendants = true
	local directionIcons: { [number]: TextLabel } = {}
	local markers: { [number]: Marker } = {}
	local function layout()
		local topbar = GuiService:GetInsetArea(Enum.ScreenInsets.TopbarSafeInsets)
		local fullArea = GuiService:GetInsetArea(Enum.ScreenInsets.None)
		local leftOffset = -fullArea.Min.X
		local compass, alert, grid = HudLayout.radarCompassRects(
			compassCfg,
			compassScreen.AbsoluteSize.X,
			topbar.Min.X + leftOffset,
			topbar.Max.X + leftOffset,
			topbar.Max.Y - fullArea.Min.Y
		)
		place(strip, compass)
		place(warning, alert)
		place(coordinates, grid)
		local availableHeight = modal.AbsoluteSize.Y - 2 * cfg.Map.Padding - cfg.Map.HeadingHeight
		local size = math.max(0, math.min(cfg.Map.Width, modal.AbsoluteSize.X - 4 * cfg.Map.Padding, availableHeight))
		panel.Size = UDim2.fromOffset(size + 2 * cfg.Map.Padding, size + cfg.Map.HeadingHeight + 2 * cfg.Map.Padding)
	end
	janitor:Add(compassScreen:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout))
	janitor:Add(GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(layout))
	janitor:Add(modal:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout))
	layout()
	janitor:Add(mapButton.Activated:Connect(function()
		modal.Enabled = not modal.Enabled
	end))
	local function hideMap()
		modal.Enabled = false
	end
	janitor:Add(close.Activated:Connect(hideMap))
	janitor:Add(backdrop.Activated:Connect(hideMap))

	local function refreshMarkers()
		local seen: { [number]: boolean } = {}
		for _, item in contacts do
			local id = item.Id
			seen[id] = true
			local marker = markers[id]
			if marker == nil then
				local dot = button(map, "Contact", "")
				dot.ZIndex = map.ZIndex + 2
				dot.Size = UDim2.fromOffset(cfg.Map.MarkerSize, cfg.Map.MarkerSize)
				dot.AnchorPoint = Vector2.new(0.5, 0.5)
				dot.Activated:Connect(function()
					if operator then
						Net.fireServer(Names.Remote.RadarLock, id)
					end
				end)
				local worldLabel = label(hud, "Contact", "", cfg.TextSize)
				worldLabel.AnchorPoint = Vector2.new(0.5, 0.5)
				worldLabel.Size = UDim2.fromOffset(cfg.Hud.MarkerWidth, cfg.Hud.MarkerHeight)
				worldLabel.TextColor3 = color(cfg.WarningColor)
				marker = { Map = dot, Hud = worldLabel }
				markers[id] = marker
			end
			marker.Map.Text = if item.Locked then "◆" else "●"
			marker.Map.Position = UDim2.fromScale(
				math.clamp(item.Position.X / Config.Map.Size + 0.5, 0, 1),
				math.clamp(item.Position.Z / Config.Map.Size + 0.5, 0, 1)
			)
			marker.Hud.Text = if item.Locked then string.format(text.Locked, item.Name) else item.Name
		end
		for id, marker in markers do
			if not seen[id] then
				marker.Map:Destroy()
				marker.Hud:Destroy()
				markers[id] = nil
			end
		end
		table.clear(seen)
		for _, source in sources do
			seen[source.Id] = true
			if directionIcons[source.Id] == nil then
				local icon = label(strip, "RadarBearing", "", cfg.TextSize)
				icon.TextColor3 = color(cfg.WarningColor)
				icon.AnchorPoint = Vector2.new(0.5, 0)
				icon.Size = UDim2.fromOffset(compassCfg.IconWidth, compassCfg.BearingHeight)
				icon.ZIndex = strip.ZIndex + 1
				directionIcons[source.Id] = icon
			end
		end
		for id, icon in directionIcons do
			if not seen[id] then
				icon:Destroy()
				directionIcons[id] = nil
			end
		end
	end

	local function syncFaction()
		local team = player:GetAttribute(Names.Attr.Faction)
		local isMonster, isMilitary = team == monster, team == military
		strip.Visible = isMonster or isMilitary or team == civilian
		coordinates.Visible = isMilitary or team == civilian
		warning.Visible = isMonster and #sources > 0
		mapButton.Visible = isMilitary
		mapButton.Text = if #contacts > 0 then string.format(text.Contacts, #contacts) else text.Map
		if not isMilitary then
			hideMap()
		end
		if sound ~= nil then
			if warning.Visible and not sound.IsPlaying then
				sound:Play()
			elseif not warning.Visible and sound.IsPlaying then
				sound:Stop()
			end
		end
	end
	janitor:Add(player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
		contacts, sources, operator = {}, {}, false
		refreshMarkers()
		syncFaction()
	end))
	syncFaction()

	local cardinals = { [0] = "N", [90] = "E", [180] = "S", [270] = "W" }
	janitor:Add(RunService.RenderStepped:Connect(function()
		local camera = workspace.CurrentCamera
		if camera == nil then
			return
		end
		if strip.Visible then
			local look = camera.CFrame.LookVector
			local headingNow = Radar.heading(look.X, look.Z)
			local first = math.floor((headingNow - cfg.CompassHalfAngle) / cfg.CompassStep) * cfg.CompassStep
			for index, tick in ticks do
				local angle = first + (index - 1) * cfg.CompassStep
				local norm = angle % 360
				tick.Text = cardinals[norm] or tostring(norm)
				tick.Position = UDim2.new(
					(angle - headingNow) / (2 * cfg.CompassHalfAngle) + 0.5,
					0,
					0,
					(compassCfg.Height + compassCfg.BearingHeight) / 2
				)
			end
			local character = player.Character
			local position = if character then character:GetPivot().Position else camera.CFrame.Position
			if coordinates.Visible then
				local x, z = Radar.mapCell(Config.Map.Size, cfg.GridScale, position.X, position.Z)
				coordinates.Text = if character
						and x
						and z
					then string.format("X %03d  Y %d  Z %03d", x, math.round(position.Y), z)
					else ""
			end
			local iconMargin = compassCfg.IconWidth / math.max(compassCfg.IconWidth, strip.AbsoluteSize.X) / 2
			for _, source in sources do
				local delta = source.Position - position
				local bearing = Radar.bearingOffset(headingNow, Radar.heading(delta.X, delta.Z))
				local icon = directionIcons[source.Id]
				if icon ~= nil then
					local shape = if source.Kind == "Air" then "▲" else "■"
					icon.Text = if bearing < -cfg.CompassHalfAngle
						then "‹" .. shape
						elseif bearing > cfg.CompassHalfAngle then shape .. "›"
						else shape
					icon.Position = UDim2.fromScale(
						math.clamp(bearing / (2 * cfg.CompassHalfAngle) + 0.5, iconMargin, 1 - iconMargin),
						0
					)
				end
			end
		end
		local inset = hud.AbsolutePosition
		for _, contact in contacts do
			local marker = markers[contact.Id]
			if marker then
				local point, onScreen = camera:WorldToViewportPoint(contact.Position)
				marker.Hud.Visible = onScreen and mapButton.Visible and not modal.Enabled
				marker.Hud.Position = UDim2.fromOffset(point.X - inset.X, point.Y - inset.Y)
			end
		end
	end))
	janitor:Add(Net.onClientEvent(Names.Remote.RadarState, function(snapshot: any)
		local team = player:GetAttribute(Names.Attr.Faction)
		contacts = if team == military then snapshot.Contacts or {} else {}
		sources = if team == monster then snapshot.Sources or {} else {}
		operator = team == military and snapshot.Operator == true
		refreshMarkers()
		syncFaction()
	end))
end

return RadarController
