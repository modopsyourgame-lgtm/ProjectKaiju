--!strict
local Players = game:GetService("Players")
local Chat = game:GetService("TextChatService")
local Run = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Names = require(Shared.Names)
local Net = require(Shared.Net)
local Radar = require(Shared.Logic.Radar)
local Coordinate = require(Shared.Logic.ClanCoordinate)
local Janitor = require(Shared.Util.Janitor)
local Service = { Name = "ClanCoordinationService", Priority = 65 }
local cfg = Config.ClanCoordination
local janitor = Janitor.new()
local clans: any
local channels: { [string]: TextChannel } = {}
local pending: { [Player]: string } = {}
local retry: { [Player]: number } = {}

local function sync()
	local active: { [string]: { Player } } = {}
	for _, player in Players:GetPlayers() do
		local id = clans.getActiveClanId(player)
		if id then
			active[id] = active[id] or {}
			table.insert(active[id], player)
		end
	end
	for id, channel in channels do
		if not active[id] then
			channel:Destroy()
			channels[id] = nil
		end
	end
	for id, members in active do
		local channel = channels[id]
		if not channel then
			channel = Instance.new("TextChannel")
			channel.Name = cfg.ChannelPrefix .. id
			channel.AddPlayersOnJoin = false
			channel.ShouldDeliverCallback = function(message, target)
				local source = message.TextSource
				local sender = if source then Players:GetPlayerByUserId(source.UserId) else nil
				local receiver = Players:GetPlayerByUserId(target.UserId)
				return sender ~= nil
					and receiver ~= nil
					and clans.getActiveClanId(sender) == id
					and clans.getActiveClanId(receiver) == id
			end
			channel.Parent = Chat
			channels[id] = channel
		end
		local present: { [number]: boolean } = {}
		for _, source in channel:GetChildren() do
			if source:IsA("TextSource") then
				local p = Players:GetPlayerByUserId(source.UserId)
				if not p or clans.getActiveClanId(p) ~= id then
					source:Destroy()
				else
					present[p.UserId] = true
				end
			end
		end
		for _, player in members do
			if present[player.UserId] or pending[player] or (retry[player] or 0) > os.clock() then
				continue
			end
			pending[player] = id
			task.spawn(function()
				local ok, source = pcall(function()
					return channel:AddUserAsync(player.UserId)
				end)
				if
					ok
					and source
					and (player.Parent ~= Players or clans.getActiveClanId(player) ~= id or channels[id] ~= channel)
				then
					source:Destroy()
				end
				pending[player] = nil
				if player.Parent == Players then
					retry[player] = os.clock() + cfg.RetryInterval
				end
			end)
		end
	end
end

function Service.share(player: Player, x: any, y: any, z: any): (boolean, string)
	local id = clans.getActiveClanId(player)
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local human = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if not id or not root or not human or human.Health <= 0 then
		return false, "NoClan"
	end
	if x == nil and y == nil and z == nil then
		x, z = Radar.mapCell(Config.Map.Size, Config.Radar.GridScale, root.Position.X, root.Position.Z)
		y = math.round(root.Position.Y)
	end
	if not Coordinate.valid(cfg, Config.Radar.GridScale, x, y, z) then
		return false, "Invalid"
	end
	local wx, wz = Radar.cellCenter(Config.Map.Size, Config.Radar.GridScale, x, z)
	if not wx or not wz then
		return false, "Invalid"
	end
	local position = Vector3.new(wx, y, wz)
	if not Coordinate.canShare(id, true, (position - root.Position).Magnitude, cfg.MaxDistance) then
		return false, "Invalid"
	end
	local packet = {
		ClanId = id,
		UserId = player.UserId,
		Name = player.Name,
		X = x,
		Y = y,
		Z = z,
		Position = position,
		EndsAt = workspace:GetServerTimeNow() + cfg.PingLifetime,
	}
	for _, member in clans.getOnlineMembers(id, true) do
		Net.fireClient(Names.Remote.ClanPosition, member, packet)
	end
	return true, "Ok"
end
function Service.Init(ctx: any)
	janitor:Cleanup()
	for _, c in channels do
		c:Destroy()
	end
	channels, pending, retry = {}, {}, {}
	clans = ctx.Services.ClanService
	Net.event(Names.Remote.ClanPosition)
	Net.onServerInvoke(Names.Remote.ClanPing, Service.share)
end
function Service.Start()
	janitor:Add(clans.ActiveClanChanged:Connect(function(player)
		retry[player] = nil
		sync()
	end))
	janitor:Add(Players.PlayerRemoving:Connect(function(player)
		retry[player] = nil
		pending[player] = nil
	end))
	local elapsed = 0
	janitor:Add(Run.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed >= cfg.SyncInterval then
			elapsed = 0
			sync()
		end
	end))
	sync()
end
return Service
