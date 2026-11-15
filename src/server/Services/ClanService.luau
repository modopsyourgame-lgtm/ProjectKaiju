--!strict
-- 서버에 접속해 있는 동안 유지하는 진영별 클랜. 모든 변경은 이름 필터 이후 같은 실행 구간에서 확정한다.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Factions = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local Logic = Shared:WaitForChild("Logic")
local ClanName = require(Logic:WaitForChild("ClanName"))
local ClanRules = require(Logic:WaitForChild("ClanRules"))
local ClanState = require(Logic:WaitForChild("ClanState"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

type PlayerState = {
	Player: Player,
	Slots: { [string]: string },
	Active: string?,
	Busy: boolean,
	Seq: number,
	Dirty: boolean,
	LastSentAt: number,
	LastCreateAt: number,
}

local ClanService = {
	Name = "ClanService",
	Priority = 48,
	ActiveClanChanged = Signal.new(),
	ClanChanged = Signal.new(),
	ClanChannelsChanged = Signal.new(),
}
local cfg = Config.Clan
local Code = ClanRules.Code
local records: { [string]: ClanRules.Record } = {}
local players: { [Player]: PlayerState } = {}
local factions: any
local janitor = Janitor.new()

local function onPlayerAdded(player: Player)
	if players[player] == nil then
		players[player] = {
			Player = player,
			Slots = {},
			Active = nil,
			Busy = false,
			Seq = 0,
			Dirty = true,
			LastSentAt = -math.huge,
			LastCreateAt = -math.huge,
		}
	end
end

function ClanService.getClanId(player: Player, faction: string): string?
	local state = players[player]
	return if state then state.Slots[faction] else nil
end

function ClanService.getActiveClanId(player: Player): string?
	local faction = factions.getFaction(player)
	return if faction then ClanService.getClanId(player, faction) else nil
end

function ClanService.areSameClan(a: Player, b: Player): boolean
	local id = ClanService.getActiveClanId(a)
	return id ~= nil and id == ClanService.getActiveClanId(b)
end

function ClanService.getClanInfo(id: string): ClanRules.Summary?
	local record = records[id]
	return if record then ClanRules.summarize(cfg, record) else nil
end

function ClanService.getChannels(id: string): { { Id: string, Name: string, CreatedBy: number } }
	local record = records[id]
	return if record then ClanRules.listChannels(cfg, record.Clan) else {}
end

function ClanService.getOnlineMembers(id: string, activeOnly: boolean?): { Player }
	local result: { Player } = {}
	local record = records[id]
	if record ~= nil then
		for player, state in players do
			if
				state.Slots[record.Clan.Faction] == id and (not activeOnly or ClanService.getActiveClanId(player) == id)
			then
				table.insert(result, player)
			end
		end
	end
	return result
end

local function updateActive(state: PlayerState)
	local player = state.Player
	local newId = ClanService.getActiveClanId(player)
	local oldId = state.Active
	if newId == oldId then
		return
	end
	state.Active = newId
	player:SetAttribute(Names.Attr.ClanName, if newId then records[newId].Clan.Name else nil)
	player:SetAttribute(Names.Attr.ClanId, newId)
	Log.info("Clan", "%s 활성 클랜: %s -> %s", player.Name, tostring(oldId), tostring(newId))
	ClanService.ActiveClanChanged:Fire(player, newId, oldId)
end

-- 레코드와 모든 슬롯을 먼저 바꾼 뒤 같은 클랜 판정·무전 구독자에게 알린다.
local function apply(record: ClanRules.Record, channelsChanged: boolean?)
	local clan = record.Clan
	local id = clan.Id
	records[id] = if clan.Deleted then nil else record
	for _, state in players do
		if ClanRules.isMember(clan, state.Player.UserId) then
			state.Slots[clan.Faction] = id
		elseif state.Slots[clan.Faction] == id then
			state.Slots[clan.Faction] = nil
		end
		state.Dirty = true
	end
	for _, state in players do
		updateActive(state)
	end
	ClanService.ClanChanged:Fire(id)
	if channelsChanged or clan.Deleted then
		ClanService.ClanChannelsChanged:Fire(id)
	end
end

local function onPlayerRemoving(player: Player)
	local state = players[player]
	if state == nil then
		return
	end
	-- 필터 응답이 나중에 돌아와도 이 세션의 작업을 확정할 수 없다.
	players[player] = nil
	for _, id in state.Slots do
		local record = ClanRules.leave(cfg, records[id], { UserId = player.UserId, Now = os.time() })
		if record ~= nil then
			apply(record)
		end
	end
	updateActive(state)
end

local function filterText(text: string, userId: number): (boolean, string?)
	local authorPresent = false
	for _, candidate in Players:GetPlayers() do
		if candidate.UserId == userId then
			authorPresent = true
			break
		end
	end
	if not authorPresent then
		return false, nil
	end

	local finished = false
	local parked = false
	local resultOk = false
	local resultText: string? = nil
	local waiting = coroutine.running()

	task.spawn(function()
		local ok, value = pcall(function(): string
			local filtered = game:GetService("TextService")
				:FilterStringAsync(text, userId, Enum.TextFilterContext.PublicChat)
			return filtered:GetNonChatStringForBroadcastAsync()
		end)
		if finished then
			return -- 시간 초과로 이미 거절했다: 늦게 끝난 결과는 버린다
		end
		finished = true
		if ok and type(value) == "string" then
			resultOk = true
			resultText = value
		else
			Log.warn("Clan", "텍스트 필터 실패: %s", tostring(value))
		end
		if parked then
			task.spawn(waiting)
		end
	end)

	if not finished then
		local timer = task.delay(cfg.FilterTimeout, function()
			if finished then
				return
			end
			finished = true
			Log.warn(
				"Clan",
				"텍스트 필터가 %s초 안에 끝나지 않아 거절한다",
				tostring(cfg.FilterTimeout)
			)
			if parked then
				task.spawn(waiting)
			end
		end)
		parked = true
		coroutine.yield()
		parked = false
		pcall(task.cancel, timer) -- 이미 끝났어도 오류 없이 무시한다
	end
	return resultOk, resultText
end

local function requestState(player: Player, faction: any): (PlayerState?, string)
	if type(faction) ~= "string" or not table.find(Factions.List, faction) then
		return nil, Code.Invalid
	end
	local state = players[player]
	if state == nil or player.Parent ~= Players then
		return nil, Code.NotLoaded
	end
	if state.Busy then
		return nil, Code.Busy
	end
	return state, Code.Ok
end

local function filterName(state: PlayerState, cleaned: string): string?
	state.Busy = true
	local ok, filtered = filterText(cleaned, state.Player.UserId)
	state.Busy = false
	if players[state.Player] ~= state or state.Player.Parent ~= Players then
		return Code.NotLoaded
	end
	if not ok or filtered ~= cleaned then
		return Code.NameFiltered
	end
	return nil
end

local function findByName(faction: string, key: string): ClanRules.Record?
	for _, record in records do
		if record.Clan.Faction == faction and record.Clan.NameKey == key then
			return record
		end
	end
	return nil
end

local function finish(
	record: ClanRules.Record?,
	decision: ClanRules.Decision,
	channelsChanged: boolean?
): (boolean, string)
	if record ~= nil then
		apply(record, channelsChanged)
	end
	return decision.Ok, decision.Code
end

function ClanService.create(player: Player, faction: any, rawName: any): (boolean, string)
	local state, code = requestState(player, faction)
	if state == nil then
		return false, code
	end
	if state.Slots[faction] ~= nil then
		return false, Code.AlreadyInClan
	end
	local valid, cleaned, nameCode = ClanName.validate(cfg, rawName, "Clan")
	if not valid or cleaned == nil then
		return false, nameCode
	end
	local now = workspace:GetServerTimeNow()
	if now - state.LastCreateAt < cfg.CreateCooldown then
		return false, Code.Cooldown
	end
	state.LastCreateAt = now
	local filterCode = filterName(state, cleaned)
	if filterCode ~= nil then
		return false, filterCode
	end
	local key = ClanName.key(cleaned)
	if findByName(faction, key) ~= nil then
		return false, Code.NameTaken
	end
	local id = ClanName.newClanId(cfg, HttpService:GenerateGUID(false))
	local record, decision = ClanRules.create(cfg, records[id], {
		ClanId = id,
		Faction = faction,
		Name = cleaned,
		NameKey = key,
		OwnerUserId = player.UserId,
		Now = os.time(),
		JoinOrder = 1,
	})
	return finish(record, decision)
end

local function joinRecord(state: PlayerState, faction: string, current: ClanRules.Record?): (boolean, string)
	if state.Slots[faction] ~= nil then
		return false, Code.AlreadyInClan
	end
	if current == nil then
		return false, Code.NotFound
	end
	local record, decision = ClanRules.join(cfg, current, {
		UserId = state.Player.UserId,
		Faction = faction,
		Now = os.time(),
		JoinOrder = current.Rev + 1,
	})
	return finish(record, decision)
end

function ClanService.join(player: Player, faction: any, id: any): (boolean, string)
	local state, code = requestState(player, faction)
	if state == nil then
		return false, code
	end
	if not ClanName.isClanId(cfg, id) then
		return false, Code.Invalid
	end
	return joinRecord(state, faction, records[id])
end

function ClanService.joinByName(player: Player, faction: any, rawName: any): (boolean, string)
	local state, code = requestState(player, faction)
	if state == nil then
		return false, code
	end
	local valid, cleaned, nameCode = ClanName.validate(cfg, rawName, "Clan")
	if not valid or cleaned == nil then
		return false, nameCode
	end
	return joinRecord(state, faction, findByName(faction, ClanName.key(cleaned)))
end

local function memberRecord(player: Player, faction: any): (ClanRules.Record?, PlayerState?, string)
	local state, code = requestState(player, faction)
	if state == nil then
		return nil, nil, code
	end
	local id = state.Slots[faction]
	if id == nil then
		return nil, state, Code.NotInClan
	end
	return records[id], state, Code.Ok
end

function ClanService.leave(player: Player, faction: any): (boolean, string)
	local current, _, code = memberRecord(player, faction)
	if current == nil then
		return false, code
	end
	local record, decision = ClanRules.leave(cfg, current, { UserId = player.UserId, Now = os.time() })
	return finish(record, decision)
end

function ClanService.delete(player: Player, faction: any): (boolean, string)
	local current, _, code = memberRecord(player, faction)
	if current == nil then
		return false, code
	end
	local record, decision = ClanRules.delete(cfg, current, { UserId = player.UserId, Now = os.time() })
	return finish(record, decision)
end

function ClanService.addChannel(player: Player, faction: any, rawName: any): (boolean, string)
	local current, state, code = memberRecord(player, faction)
	if current == nil or state == nil then
		return false, code
	end
	if cfg.RadioFactions[faction] ~= true then
		return false, Code.Unsupported
	end
	if cfg.ChannelManageOwnerOnly and current.Clan.OwnerUserId ~= player.UserId then
		return false, Code.NotOwner
	end
	local valid, cleaned, nameCode = ClanName.validate(cfg, rawName, "Channel")
	if not valid or cleaned == nil then
		return false, nameCode
	end
	local id = current.Clan.Id
	local filterCode = filterName(state, cleaned)
	if filterCode ~= nil then
		return false, filterCode
	end
	if state.Slots[faction] ~= id then
		return false, Code.NotInClan
	end
	local record, decision = ClanRules.addChannel(cfg, records[id], {
		UserId = player.UserId,
		Name = cleaned,
		NameKey = ClanName.key(cleaned),
		Now = os.time(),
	})
	return finish(record, decision, true)
end

function ClanService.removeChannel(player: Player, faction: any, channelId: any): (boolean, string)
	if not ClanName.isChannelId(cfg, channelId) then
		return false, Code.Invalid
	end
	local current, _, code = memberRecord(player, faction)
	if current == nil then
		return false, code
	end
	local record, decision = ClanRules.removeChannel(cfg, current, { UserId = player.UserId, ChannelId = channelId })
	return finish(record, decision, true)
end

local function buildState(state: PlayerState): ClanState.ClientState
	state.Seq += 1
	state.Dirty = false
	return ClanState.build(cfg, Factions.List, ClanRules, records, state.Slots, state.Player.UserId, state.Seq)
end

function ClanService.Init(ctx: { Services: { [string]: any } })
	factions = ctx.Services.FactionService
	janitor:Cleanup()
	table.clear(players)
	table.clear(records)

	Net.event(Names.Remote.ClanStateChanged)
	Net.onServerInvoke(Names.Remote.ClanGetState, function(player: Player): ClanState.ClientState?
		local state = players[player]
		return if state then buildState(state) else nil
	end)
	Net.onServerInvoke(Names.Remote.ClanCreate, ClanService.create)
	Net.onServerInvoke(Names.Remote.ClanJoin, ClanService.join)
	Net.onServerInvoke(Names.Remote.ClanJoinByName, ClanService.joinByName)
	Net.onServerInvoke(Names.Remote.ClanLeave, ClanService.leave)
	Net.onServerInvoke(Names.Remote.ClanDelete, ClanService.delete)
	if cfg.SubchannelsEnabled then
		Net.onServerInvoke(Names.Remote.ClanAddChannel, ClanService.addChannel)
		Net.onServerInvoke(Names.Remote.ClanRemoveChannel, ClanService.removeChannel)
	end
	janitor:Add(Players.PlayerAdded:Connect(onPlayerAdded))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(factions.FactionChanged:Connect(function(player: Player)
		local state = players[player]
		if state ~= nil then
			updateActive(state)
		end
	end))
	janitor:Add(RunService.Heartbeat:Connect(function()
		local now = workspace:GetServerTimeNow()
		for player, state in players do
			if state.Dirty and now - state.LastSentAt >= cfg.ClientSyncInterval then
				state.LastSentAt = now
				Net.fireClient(Names.Remote.ClanStateChanged, player, buildState(state))
			end
		end
	end))
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	ctx.Services.RelationService.setClanResolver(ClanService.areSameClan)
end

return ClanService
