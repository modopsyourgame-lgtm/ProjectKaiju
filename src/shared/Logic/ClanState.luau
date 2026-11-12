--!strict
-- 클랜 레코드에서 접속자 한 명에게 보낼 상태를 만들고, 클라이언트에서 최신 응답만 적용한다.
local ClanState = {}

export type SlotInfo = {
	ClanId: string,
	Verified: boolean,
	Name: string?,
	MemberCount: number?,
	IsOwner: boolean?,
	ChannelsSupported: boolean?,
	CanManageChannels: boolean?,
	Channels: { { Id: string, Name: string } }?,
}
export type ListEntry = { ClanId: string, Name: string, MemberCount: number, OnlineCount: number, Full: boolean }
export type ClientState = {
	Seq: number,
	Slots: { [string]: SlotInfo },
	Lists: { [string]: { ListEntry } },
}

function ClanState.build(
	cfg: any,
	factions: { string },
	rules: any,
	records: { [string]: any },
	slots: { [string]: string },
	userId: number,
	seq: number
): ClientState
	local view: ClientState = { Seq = seq, Slots = {}, Lists = {} }
	for _, faction in factions do
		view.Lists[faction] = {}
		local id = slots[faction]
		local record = if id then records[id] else nil
		if record ~= nil then
			local clan = record.Clan
			local isOwner = clan.OwnerUserId == userId
			local supported = cfg.RadioFactions[faction] == true
			local channels = {}
			for _, channel in rules.listChannels(cfg, clan) do
				table.insert(channels, { Id = channel.Id, Name = channel.Name })
			end
			view.Slots[faction] = {
				ClanId = id,
				Verified = true,
				Name = clan.Name,
				MemberCount = rules.memberCount(clan),
				IsOwner = isOwner,
				ChannelsSupported = supported,
				CanManageChannels = supported and (isOwner or not cfg.ChannelManageOwnerOnly),
				Channels = channels,
			}
		end
	end
	for id, record in records do
		local clan = record.Clan
		if slots[clan.Faction] ~= id then
			local count = rules.memberCount(clan)
			table.insert(view.Lists[clan.Faction], {
				ClanId = id,
				Name = clan.Name,
				MemberCount = count,
				OnlineCount = count,
				Full = count >= cfg.MaxMembers,
			})
		end
	end
	for _, list in view.Lists do
		table.sort(list, function(a, b)
			if a.MemberCount ~= b.MemberCount then
				return a.MemberCount > b.MemberCount
			end
			if a.Name ~= b.Name then
				return a.Name < b.Name
			end
			return a.ClanId < b.ClanId
		end)
		while #list > cfg.MaxListedClans do
			table.remove(list)
		end
	end
	return view
end

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in value do
		copy[key] = deepCopy(child)
	end
	return copy
end

function ClanState.mergeClientState(current: ClientState?, incoming: any): ClientState?
	if type(incoming) ~= "table" then
		return current
	end
	local seq = incoming.Seq
	if
		type(seq) ~= "number"
		or not (math.abs(seq) < math.huge)
		or type(incoming.Slots) ~= "table"
		or type(incoming.Lists) ~= "table"
	then
		return current
	end
	if current ~= nil and not (seq > current.Seq) then
		return current
	end
	return { Seq = seq, Slots = deepCopy(incoming.Slots), Lists = deepCopy(incoming.Lists) }
end

return ClanState
