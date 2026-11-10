--!strict
-- [Roblox · 서버] TextChannels: 무전 채널 키마다 TextChannel 하나를 만들고 멤버(TextSource)를 서버가 맞춘다.
-- 계약: docs/stages/stage-11.md §3.7, 결정 D-295. 사양: "텍스트: TextChatService로 주파수마다 TextChannel을 만든다(Roblox 기본 필터링과 자동 번역이 그대로 적용되게 할 것. 자체 번역 구현 금지)."
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(RadioService 가 읽어 쓴다). 규칙(누가 어느 키의 멤버인가)은 장부(RadioLedger)가 정하고 여기서는 그 결과를 엔진 객체에 적용하기만 한다.
--
-- 이 모듈은 SendAsync·필터·번역을 하지 않는다: 멤버십이 곧 청취권이고, 메시지의 필터링·번역은 엔진이 TextChannel 에서 그대로 한다.
-- 채널은 AddPlayersOnJoin = false 로 만든다(접속자를 자동으로 넣지 않는다). 모든 속성을 정한 뒤 Parent 를 마지막에 지정한다.
-- 채널 이름 = Config.Radio.Text 접두어 + 번호(주파수) / 클랜 ID .. "_" .. 채널 ID(클랜). 채널 객체 이름과 Snapshot.TargetChannelName 이 같고 클라이언트가 이 이름으로 TextChatService 아래에서 찾는다.
--
-- 사용: local channels = TextChannels.new({ TextChatService = ..., Config = Config.Radio, Log = Log })
--   ensure(key): TextChannel · add(key, player): "Added"|"Existing"|"NoChat"|"Error"(yield) · remove(key, userId) · has(key, userId): boolean · destroy(key): boolean
--   nameOf(key): string? · keys(): { string }(지금 있는 채널 키, 사전순) · count(): number · stats(): { Count, Created, Destroyed }

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RadioLedger = require(Shared:WaitForChild("Logic"):WaitForChild("RadioLedger"))

local TextChannels = {}

local LOG_TAG = "Radio"
local CLASS_TEXT_SOURCE = "TextSource"

export type Deps = {
	TextChatService: any,
	Config: any, -- Config.Radio(전체)
	Log: any,
}

export type Stats = { Count: number, Created: number, Destroyed: number }

export type Channels = {
	ensure: (key: string) -> any,
	add: (key: string, player: Player) -> string,
	remove: (key: string, userId: number) -> (),
	has: (key: string, userId: number) -> boolean,
	destroy: (key: string) -> boolean,
	nameOf: (key: string) -> string?,
	keys: () -> { string },
	count: () -> number,
	stats: () -> Stats,
}

function TextChannels.new(deps: Deps): Channels
	local service = deps.TextChatService
	local textConfig = deps.Config.Text
	local log = deps.Log

	local channels: { [string]: any } = {}
	local count = 0
	local created = 0
	local destroyed = 0

	local function nameOf(key: string): string?
		local parsed = RadioLedger.parseKey(key)
		if parsed == nil then
			return nil
		end
		if parsed.Kind == "Frequency" then
			return textConfig.FrequencyNamePrefix .. tostring(parsed.Frequency)
		end
		return textConfig.ClanNamePrefix .. tostring(parsed.ClanId) .. "_" .. tostring(parsed.ChannelId)
	end

	-- 살아 있는 채널(엔진이 지웠으면 잊는다)
	local function live(key: string): any?
		local channel = channels[key]
		if channel ~= nil and channel.Parent == nil then
			channels[key] = nil
			count -= 1
			return nil
		end
		return channel
	end

	local function ensure(key: string): any
		local existing = live(key)
		if existing ~= nil then
			return existing
		end
		local name = nameOf(key)
		if name == nil then
			error("TextChannels.ensure: 알 수 없는 채널 키: " .. tostring(key))
		end
		local channel = Instance.new("TextChannel")
		channel.Name = name
		channel.AddPlayersOnJoin = false
		channel.Parent = service -- 속성을 모두 정한 뒤 마지막에
		channels[key] = channel
		count += 1
		created += 1
		log.debug(LOG_TAG, "TextChannel 생성 %s", name)
		return channel
	end

	local function sourcesOf(channel: any, userId: number): { any }
		local list = {}
		for _, child in channel:GetChildren() do
			if child.ClassName == CLASS_TEXT_SOURCE and child.UserId == userId then
				table.insert(list, child)
			end
		end
		return list
	end

	-- yield(AddUserAsync). 채팅이 꺼진 사용자는 (nil, false) 라 오류가 아니다("NoChat"). 예외는 "Error".
	local function add(key: string, player: Player): string
		local channel = ensure(key)
		local ok, source, added = pcall(function()
			return channel:AddUserAsync(player.UserId)
		end)
		if not ok then
			log.warn(
				LOG_TAG,
				"AddUserAsync 실패 %s ← %s: %s",
				tostring(channel.Name),
				player.Name,
				tostring(source)
			)
			return "Error"
		end
		if source == nil then
			return "NoChat"
		end
		if added == false then
			return "Existing"
		end
		return "Added"
	end

	local function remove(key: string, userId: number)
		local channel = live(key)
		if channel == nil then
			return
		end
		for _, source in sourcesOf(channel, userId) do
			source:Destroy()
		end
	end

	local function has(key: string, userId: number): boolean
		local channel = live(key)
		return channel ~= nil and #sourcesOf(channel, userId) > 0
	end

	local function destroy(key: string): boolean
		local channel = channels[key]
		if channel == nil then
			return false
		end
		channels[key] = nil
		count -= 1
		destroyed += 1
		log.debug(LOG_TAG, "TextChannel 삭제 %s", tostring(channel.Name))
		channel:Destroy()
		return true
	end

	local function keys(): { string }
		local list = {}
		for key in channels do
			if live(key) ~= nil then
				table.insert(list, key)
			end
		end
		table.sort(list)
		return list
	end

	return {
		ensure = ensure,
		add = add,
		remove = remove,
		has = has,
		destroy = destroy,
		nameOf = nameOf,
		keys = keys,
		count = function(): number
			return count
		end,
		stats = function(): Stats
			return { Count = count, Created = created, Destroyed = destroyed }
		end,
	}
end

return TextChannels
