--!strict
local Players = game:GetService("Players")
local Chat = game:GetService("TextChatService")
local Run = game:GetService("RunService")
local Input = game:GetService("UserInputService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Names = require(Shared.Names)
local Net = require(Shared.Net)
local Janitor = require(Shared.Util.Janitor)
local Layout = require(script.Parent.Parent.Ui.CoordinationLayout)
local Marker = require(Shared.Logic.CoordinateMarker)
local Controller = { Name = "ClanCoordinationController", Priority = 66 }
local cfg = Config.ClanCoordination
local janitor = Janitor.new()
local status: TextButton? = nil
local untilAt = 0
local player = Players.LocalPlayer
local markers: { [number]: any } = {}
local function clear()
	for id, row in markers do
		row.Part:Destroy()
		row.Label:Destroy()
		markers[id] = nil
	end
end
function Controller.sendGrid(x: number?, y: number?, z: number?): boolean
	local ok, accepted = pcall(Net.invokeServer, Names.Remote.ClanPing, x, y, z)
	if status then
		status.Text = if ok and accepted then cfg.Text.Sent else cfg.Text.Invalid
	end
	untilAt = os.clock() + Config.Radar.Binoculars.StatusSeconds
	return ok and accepted == true
end
function Controller.Start()
	janitor:Cleanup()
	clear()
	local gui = Instance.new("ScreenGui")
	gui.Name = "ClanCoordination"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	gui.DisplayOrder = cfg.DisplayOrder
	gui.Parent = player:WaitForChild("PlayerGui")
	janitor:Add(gui)
	janitor:Add(clear)
	local function button(name: string, title: string, row: number): TextButton
		local b = Instance.new("TextButton")
		b.Name = name
		b.Text = title
		b.Size = UDim2.fromOffset(cfg.ButtonWidth, cfg.ButtonHeight)
		b.Position = UDim2.new(1, -cfg.Margin, 0, cfg.ButtonTop + row * (cfg.ButtonHeight + cfg.Gap))
		b.AnchorPoint = Vector2.new(1, 0)
		b.TextSize = cfg.TextSize
		b.TextWrapped = true
		b.BackgroundColor3 = Color3.fromRGB(table.unpack(Config.Radar.ButtonColor))
		b.TextColor3 = Color3.fromRGB(table.unpack(Config.Radar.TextColor))
		b.Parent = gui
		return b
	end
	local chat = button("Chat", if Input.TouchEnabled then cfg.Text.TouchChat else cfg.Text.Chat, 0)
	status = button("Share", cfg.Text.Share, 1)
	local share = status
	local layout = Layout.new(Config, player)
	janitor:Add(chat.Activated:Connect(function()
		local id = player:GetAttribute(Names.Attr.ClanId)
		local channel = if id then Chat:FindFirstChild(cfg.ChannelPrefix .. id, true) else nil
		if channel and channel:IsA("TextChannel") then
			Chat.ChatInputBarConfiguration.TargetTextChannel = channel
			chat.Text = if Input.TouchEnabled then cfg.Text.TouchChat else cfg.Text.Chat
		else
			chat.Text = cfg.Text.Unavailable
		end
	end))
	janitor:Add(share.Activated:Connect(function()
		Controller.sendGrid(nil, nil, nil)
	end))
	janitor:Add(player:GetAttributeChangedSignal(Names.Attr.ClanId):Connect(function()
		clear()
		local target = Chat.ChatInputBarConfiguration.TargetTextChannel
		if target and string.sub(target.Name, 1, #cfg.ChannelPrefix) == cfg.ChannelPrefix then
			Chat.ChatInputBarConfiguration.TargetTextChannel = Chat:FindFirstChild("RBXGeneral", true)
		end
	end))
	janitor:Add(Net.onClientEvent(Names.Remote.ClanPosition, function(packet)
		if
			type(packet) ~= "table"
			or packet.ClanId ~= player:GetAttribute(Names.Attr.ClanId)
			or typeof(packet.Position) ~= "Vector3"
		then
			return
		end
		local old = markers[packet.UserId]
		if old then
			old.Part:Destroy()
			old.Label:Destroy()
		end
		local part = Instance.new("Part")
		part.Name = "ClanPosition"
		part.Shape = Enum.PartType.Ball
		part.Size = Vector3.one * cfg.Radius * 2
		part.Position = packet.Position
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.Material = Enum.Material.Neon
		part.Color = Color3.fromRGB(table.unpack(cfg.Color))
		part.Transparency = cfg.Transparency
		part.Parent = workspace
		local label = Instance.new("TextLabel")
		label.Name = "PositionDirection"
		label.BackgroundTransparency = cfg.Transparency
		label.BackgroundColor3 = Color3.new(0, 0, 0)
		label.TextColor3 = part.Color
		label.TextSize = cfg.TextSize
		label.Size = UDim2.fromOffset(cfg.MarkerWidth, cfg.MarkerHeight)
		label.AnchorPoint = Vector2.new(0.5, 0.5)
		label.Text = string.format(cfg.Text.Coordinate, packet.X, packet.Y, packet.Z)
		label.Parent = gui
		markers[packet.UserId] = { Part = part, Label = label, Packet = packet }
		local channel = Chat:FindFirstChild(cfg.ChannelPrefix .. packet.ClanId, true)
			or Chat:FindFirstChild("RBXGeneral", true)
		if channel and channel:IsA("TextChannel") then
			channel:DisplaySystemMessage(string.format(cfg.Text.Ping, packet.Name, packet.X, packet.Y, packet.Z))
		end
	end))
	janitor:Add(Run.RenderStepped:Connect(function()
		local rectangles = layout({ ["ClanCoordination.Chat"] = chat, ["ClanCoordination.Share"] = share }) or {}
		local avoid = {}
		for _, rect in rectangles do
			table.insert(avoid, rect)
		end
		local id = player:GetAttribute(Names.Attr.ClanId)
		chat.Visible = id ~= nil
		share.Visible = id ~= nil
		if os.clock() > untilAt then
			share.Text = if Input.TouchEnabled then cfg.Text.TouchShare else cfg.Text.Share
		end
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local size = camera.ViewportSize
		local left = cfg.MarkerWidth / 2 + cfg.Margin
		local right = math.max(left, size.X - left)
		local top = cfg.Top
		local bottom = math.max(top, size.Y - cfg.Bottom)
		for key, row in markers do
			if row.Packet.EndsAt <= workspace:GetServerTimeNow() or row.Packet.ClanId ~= id then
				row.Part:Destroy()
				row.Label:Destroy()
				markers[key] = nil
				continue
			end
			local projected, visible = camera:WorldToViewportPoint(row.Packet.Position)
			row.Part.LocalTransparencyModifier =
				Marker.fade((camera.CFrame.Position - row.Part.Position).Magnitude, cfg.NearFadeStart, cfg.NearFadeEnd)
			local x, y = projected.X, projected.Y
			local arrow = "▼ "
			if not visible or x < left or x > right or y < top or y > bottom then
				local localPos = camera.CFrame:PointToObjectSpace(row.Packet.Position)
				x = if localPos.X < 0 then left else right
				y = math.clamp(y, top, bottom)
				arrow = if localPos.X < 0 then "◀ " else "▶ "
			end
			local rect = Marker.place(
				math.clamp(x, left, right),
				math.clamp(y, top, bottom),
				cfg.MarkerWidth,
				cfg.MarkerHeight,
				size,
				avoid,
				cfg.Gap
			)
			row.Label.Position = UDim2.fromOffset(rect.x + rect.w / 2, rect.y + rect.h / 2)
			table.insert(avoid, rect)
			row.Label.Text = arrow .. string.format(cfg.Text.Coordinate, row.Packet.X, row.Packet.Y, row.Packet.Z)
		end
	end))
end
return Controller
