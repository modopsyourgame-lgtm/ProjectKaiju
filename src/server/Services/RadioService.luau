--!strict
-- [서버 서비스 · Priority 90] RadioService: 무전(주파수 텍스트 채널 · 클랜 하위 채널 · 음성 무전) 연결부 — 진영·스폰·클랜 시그널을 장부에 잇고, 텍스트 채널 멤버·음성 Wire 를 장부에 맞추고, Radio.* 리모트를 받는다.
-- 계약: docs/stages/stage-11.md §3.6·§3.7·§6·§7, 결정 D-292~D-299.
-- 사양: "텍스트: TextChatService로 주파수마다 TextChannel을 만든다(Roblox 기본 필터링과 자동 번역이 그대로 적용되게 할 것. 자체 번역 구현 금지)." / "군대는 공용 군 주파수에 자동 참가한다. 민간인은 무전기를 얻어도 채널이 없고, 주파수 번호를 맞춰야 대화할 수 있다."
--   / "클랜 하위 채널은 클랜 섹션 규칙을 따른다." / "음성: … 무전 송신 키를 누르는 동안만 같은 주파수 전원에게 거리 무관하게 전달한다(무전 느낌의 이퀄라이저 적용). 음성 자격이 없는 유저는 텍스트 무전만 쓴다." / "서버 권한"
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈이 한다: Logic/RadioLedger(장부·Change 목록) · RadioRules(검증 순서·코드) · RadioVoice(음성 자격 캐시·청취자 고르기·Wire 차이·이퀄라이저 값) · RadioFrequency(번호 규칙은 RadioRules 가 쓴다).
-- 엔진 객체는 server/Radio/TextChannels(TextChannel·TextSource) 와 server/Radio/AudioRouter(AudioDeviceOutput·AudioEqualizer·Wire)가 만든다(서비스 폴더 밖 도우미).
-- 여기서는 Roblox 사건(FactionChanged·CharacterDied·ActiveClanChanged·ClanChannelsChanged·PlayerAdded/Removing·Heartbeat·리모트) ↔ 규칙 호출 + 결과 적용(채널 조정·객체·신호·상태 푸시)만 한다.
--
-- [핵심 불변식]
--   - 장부(RadioLedger)가 정본이다. TextChannel 멤버와 Wire 는 장부에 맞추는 '조정(reconcile)'의 결과일 뿐이라, 낡은 사건·실패한 호출이 있어도 다음 조정이 장부와 일치시킨다.
--   - 멤버십·대상·송신 상태·청취자·음성 자격·채널 이름·Wire 는 서버가 정한다. 클라이언트가 보내는 것은 번호·채널 ID·대상 종류·키 눌림뿐이고 전부 검증한다(리모트 = Validate 모양 + RadioRules).
--   - 송신(setTransmit)은 판정부터 객체 만들기까지 한 동기 구간이다(yield 없음). 텍스트 조정·음성 자격 조회만 별도 스레드(task.spawn)에서 yield 한다.
--   - SendAsync·자체 필터·자체 번역을 쓰지 않는다(필터링·번역은 엔진이 TextChannel 에서 그대로 한다).
--   - Heartbeat 누적기는 하나(Config.Radio.Service.TickInterval): 시간 초과·음성 자격 상실·자격 조회 시작·빈 채널 정리·청취자 조정·상태 푸시.
--   - 서비스끼리 require 하지 않는다(ctx.Services). FactionService 만 필수고 SpawnService·ClanService 가 없으면 그 기능만 건너뛴다. 연결은 Janitor 로 모아 Init 재호출에도 겹치지 않는다. Init 은 대기하지 않는다.
--   - 다른 사람의 UserId·이름은 클라이언트에 보내지 않는다(Snapshot 에는 본인 상태와 인원 수만).
--
-- 시그널(모듈 로드 시점에 만든다 — 다른 서비스가 Init 에서 바로 :Connect 해도 된다):
--   MembershipChanged: :Connect(function(player: Player, key: string, joined: boolean) end)   장부 변경 직후(텍스트·음성 조정 전)
--   TransmitChanged:   :Connect(function(player: Player, transmitting: boolean, targetKey: string?, reason: string) end)   reason = 시작 "Pressed" 또는 끝 사유(RadioLedger Reason | "MaxSeconds" | "Voice" | "Released")
--
-- getCounters(): TextChannels · TextChannelsCreated · TextChannelsDestroyed · TextAdds · TextAddFailed · TextNoChat · TextRemoves · Reconciles · TransmitStarts · TransmitRejected({ [Code] = 수 }) ·
--   TransmitEnds({ [사유] = 수 }) · VoiceChecks · VoiceCheckFailures · ListenersDropped · Outputs · Equalizers · Wires · StateSends · Users · Memberships.
-- getTarget(player) 는 대상 '키'("F300" · "C:클랜/채널")를 돌려준다(getMembers·TransmitChanged 의 targetKey 와 같은 값. 종류는 Snapshot.Target).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local RadioAccess = require(Shared:WaitForChild("Data"):WaitForChild("RadioAccess"))
local Logic = Shared:WaitForChild("Logic")
local ClanName = require(Logic:WaitForChild("ClanName"))
local RadioLedger = require(Logic:WaitForChild("RadioLedger"))
local RadioRules = require(Logic:WaitForChild("RadioRules"))
local RadioVoice = require(Logic:WaitForChild("RadioVoice"))
local Radar = require(Logic:WaitForChild("Radar"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))
local Validate = require(Util:WaitForChild("Validate"))

-- 도우미 모듈은 서버 폴더의 Radio 아래(서비스 폴더 밖)에 있다. 서비스 ↔ 자기 도우미라서 require 해도 된다(BuildService·FarmService 와 같은 규약).
local RadioFolder = script.Parent.Parent:WaitForChild("Radio")
local TextChannels = require(RadioFolder:WaitForChild("TextChannels"))
local AudioRouter = require(RadioFolder:WaitForChild("AudioRouter"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Notice = { Code: string, Id: number }

type PlayerRecord = {
	Player: Player,
	UserId: number,
	StateSeq: number, -- 이 플레이어에게 보낸(응답 포함) Snapshot 번호(단조 증가)
	Dirty: boolean, -- 보낼 변경이 있다
	LastSendAt: number?,
	NoticeId: number,
	Notice: Notice?,
	Reconciling: boolean, -- 텍스트 조정 스레드가 돌고 있다
	ReconcileDirty: boolean, -- 도는 중에 원하는 것이 바뀌었다(스레드가 처음부터 다시 한다)
	TextMember: { [string]: boolean }, -- 실제로 TextChannel 멤버로 만든 키
	TextRetryAt: number?, -- 텍스트 멤버 추가를 포기했다: 이 시각(서버 시각)이 지나면 틱이 조정을 다시 예약한다(장부와 실제를 맞춘다)
	VoicePending: boolean, -- 음성 자격 조회가 진행 중이다
	Removed: boolean,
}

type Counters = {
	TextChannels: number,
	TextChannelsCreated: number,
	TextChannelsDestroyed: number,
	TextAdds: number,
	TextAddFailed: number,
	TextNoChat: number,
	TextRemoves: number,
	Reconciles: number,
	TransmitStarts: number,
	TransmitRejected: { [string]: number },
	TransmitEnds: { [string]: number },
	VoiceChecks: number,
	VoiceCheckFailures: number,
	ListenersDropped: number,
	Outputs: number,
	Equalizers: number,
	Wires: number,
	StateSends: number,
	Users: number,
	Memberships: number,
}

local RadioService = {}
RadioService.Name = "RadioService"
RadioService.Enabled = false -- 클랜 협동으로 교체. 이전 저장값·순수 규칙 회귀 검사용으로만 보존한다.
RadioService.Priority = 90

RadioService.MembershipChanged = Signal.new()
RadioService.TransmitChanged = Signal.new()

local LOG_TAG = "Radio"
local PHASE_ALIVE = "Alive" -- Logic/SpawnFlow.Phase 의 살아 있는 단계(BuildService 와 같은 값)
local FACTION_LEFT_REASON = "Left"
local CODE = RadioRules.Code
local VOICE = Names.RadioVoice
local KIND_JOINED = "Joined"
local KIND_LEFT = "Left"
local KIND_STOPPED = "TransmitStopped"
local REASON_PRESSED = "Pressed"
local REASON_RELEASED = "Released"
local REASON_MAX_SECONDS = "MaxSeconds"
local REASON_VOICE = "Voice"
local REASON_FAILED = "Failed"

-- 송신이 끊긴 사유 → 본인에게 알릴 Notice 코드(Released·Retarget·Tune·Left 는 본인이 한 일이라 알리지 않는다)
local NOTICE_BY_REASON: { [string]: string } = {
	Death = "Death",
	Faction = "Faction",
	Clan = "ChannelGone",
	ChannelGone = "ChannelGone",
	MaxSeconds = "MaxSeconds",
	Voice = "Voice",
}

local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local services: { [string]: any } = {}
local ledger: RadioLedger.Ledger = RadioLedger.new()
local voiceCache: RadioVoice.Cache = RadioVoice.newCache()
local players: { [Player]: PlayerRecord } = {}
local playerByUserId: { [number]: Player } = {}
local emptySince: { [string]: number } = {} -- 멤버가 0 이 된 시각(키별). 그 키의 TextChannel 을 DestroyEmptyDelay 뒤에 지운다
local accumulator = 0 -- Heartbeat 누적기(하나)
local textChannels: TextChannels.Channels? = nil
local audioRouter: AudioRouter.Router? = nil
local counters: Counters = {
	TextChannels = 0,
	TextChannelsCreated = 0,
	TextChannelsDestroyed = 0,
	TextAdds = 0,
	TextAddFailed = 0,
	TextNoChat = 0,
	TextRemoves = 0,
	Reconciles = 0,
	TransmitStarts = 0,
	TransmitRejected = {},
	TransmitEnds = {},
	VoiceChecks = 0,
	VoiceCheckFailures = 0,
	ListenersDropped = 0,
	Outputs = 0,
	Equalizers = 0,
	Wires = 0,
	StateSends = 0,
	Users = 0,
	Memberships = 0,
}

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local factionService: any = nil
local spawnService: any = nil
local clanService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Radio.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function bump(map: { [string]: number }, key: string)
	map[key] = (map[key] or 0) + 1
end

-- TextChannels·AudioRouter 는 Start 에서 만든다(Init 은 엔진 객체를 만지지 않는다). Start 전에 누가 먼저 불러도 되게 처음 쓸 때 만든다.
local function texts(): TextChannels.Channels
	local made = textChannels
	if made == nil then
		made =
			TextChannels.new({ TextChatService = game:GetService("TextChatService"), Config = Config.Radio, Log = Log })
		textChannels = made
	end
	return made :: TextChannels.Channels
end

local function router(): AudioRouter.Router
	local made = audioRouter
	if made == nil then
		made = AudioRouter.new({ Workspace = workspace, Players = Players, Config = Config.Radio, Log = Log })
		audioRouter = made
	end
	return made :: AudioRouter.Router
end

local function voiceEnabled(): boolean
	return Config.Radio.Voice.Enabled == true and Config.Debug.Radio.DisableVoice ~= true
end

-- 음성 자격(Yes/No/Unknown). Debug.Radio.ForceVoiceEnabled 면 조회 없이 Yes.
local function voiceStatusOf(userId: number): string
	if Config.Debug.Radio.ForceVoiceEnabled == true then
		return VOICE.Yes
	end
	-- 만료 뒤 재조회가 끝날 때까지는 RadioVoice.status 가 마지막 성공 값을 유지한다(stale-while-revalidate)
	return RadioVoice.status(voiceCache, userId, serverNow(), Config.Radio.Voice)
end

local function recordOf(player: Player): PlayerRecord
	local record = players[player]
	if record == nil then
		record = {
			Player = player,
			UserId = player.UserId,
			StateSeq = 0,
			Dirty = true,
			LastSendAt = nil,
			NoticeId = 0,
			Notice = nil,
			Reconciling = false,
			ReconcileDirty = false,
			TextMember = {},
			TextRetryAt = nil,
			VoicePending = false,
			Removed = false,
		}
		players[player] = record
		playerByUserId[player.UserId] = player
	end
	return record :: PlayerRecord
end

local function markDirty(userId: number)
	local player = playerByUserId[userId]
	local record = if player ~= nil then players[player] else nil
	if record ~= nil then
		record.Dirty = true
	end
end

-- UserId 오름차순의 기록 목록(틱의 처리 순서를 결정적으로)
local function sortedRecords(): { PlayerRecord }
	local list: { PlayerRecord } = {}
	for _, record in players do
		table.insert(list, record)
	end
	table.sort(list, function(a, b)
		return a.UserId < b.UserId
	end)
	return list
end

local function giveNotice(record: PlayerRecord, code: string)
	record.NoticeId += 1
	record.Notice = { Code = code, Id = record.NoticeId }
	record.Dirty = true
end

----------------------------------------------------------------------
-- 텍스트 조정(플레이어별 한 번에 하나의 스레드 + 다시 돌릴 표시)
----------------------------------------------------------------------

local function keySet(keys: { string }): { [string]: boolean }
	local set: { [string]: boolean } = {}
	for _, key in keys do
		set[key] = true
	end
	return set
end

-- 장부(원하는 키)와 실제(TextMember)를 한 번 맞춘다. yield 가능(AddUserAsync·재시도 대기).
local function reconcileOnce(record: PlayerRecord)
	local player, userId = record.Player, record.UserId
	counters.Reconciles += 1
	record.TextRetryAt = nil -- 이번 조정이 포기하면 다시 정한다
	local desired = RadioLedger.keysOf(ledger, userId)
	local wanted = keySet(desired)
	local channels = texts()
	-- 빠질 키: 실제에 있고 원하는 것에 없다
	local stale: { string } = {}
	for key in record.TextMember do
		if not wanted[key] then
			table.insert(stale, key)
		end
	end
	table.sort(stale)
	for _, key in stale do
		channels.remove(key, userId)
		record.TextMember[key] = nil
		counters.TextRemoves += 1
		verbose("텍스트 멤버 제거 %s ← %s", key, player.Name)
	end
	-- 들어갈 키: 원하는데 실제에 없다
	local maxAttempts: number = Config.Radio.Text.AddUserMaxAttempts
	local retryDelay: number = Config.Radio.Text.AddUserRetryDelay
	for _, key in desired do
		if record.TextMember[key] then
			continue
		end
		channels.ensure(key)
		local attempts = 0
		while true do
			if record.Removed or player.Parent == nil then
				return -- 나갔다: 엔진이 TextSource 를 정리한다
			end
			if not keySet(RadioLedger.keysOf(ledger, userId))[key] then
				break -- 기다리는 사이 원하는 것이 바뀌었다(다음 조정이 맞춘다)
			end
			attempts += 1
			counters.TextAdds += 1
			local result = channels.add(key, player)
			if result == "Added" or result == "Existing" then
				if record.Removed then
					channels.remove(key, userId) -- 넣는 사이 나갔다: 남은 TextSource 를 치운다
					return
				end
				record.TextMember[key] = true
				verbose("텍스트 멤버 추가 %s ← %s (%s)", key, player.Name, result)
				break
			elseif result == "NoChat" then
				counters.TextNoChat += 1 -- 채팅이 꺼진 사용자: 오류가 아니고 재시도하지 않는다(텍스트 없음)
				break
			end
			counters.TextAddFailed += 1
			if attempts >= maxAttempts then
				Log.warn(LOG_TAG, "텍스트 멤버 추가를 포기했다 %s ← %s", key, player.Name)
				-- 장부와 어긋난 채 남지 않게, 일정 시간 뒤 틱이 이 플레이어의 조정을 다시 예약한다
				record.TextRetryAt = serverNow() + (Config.Radio.Text.GiveUpRetrySeconds :: number)
				break
			end
			task.wait(retryDelay)
		end
	end
end

local function scheduleReconcile(record: PlayerRecord)
	if record.Removed then
		return
	end
	if record.Reconciling then
		record.ReconcileDirty = true
		return
	end
	record.Reconciling = true
	task.spawn(function()
		repeat
			record.ReconcileDirty = false
			local ok, err = pcall(reconcileOnce, record)
			if not ok then
				Log.warn(LOG_TAG, "텍스트 조정 오류 %s: %s", record.Player.Name, tostring(err))
			end
		until not record.ReconcileDirty or record.Removed
		record.Reconciling = false
	end)
end

----------------------------------------------------------------------
-- 음성: 청취자 계산·조정
----------------------------------------------------------------------

-- 송신자(talkerId)의 대상 채널 멤버 중 들려줄 사람(자격 Yes ∧ 출력 있음, 본인 제외, UserId 오름차순, 상한)
local function planFor(talkerId: number, key: string): RadioVoice.Plan
	local memberIds = RadioLedger.membersOf(ledger, key)
	local hearable: { [number]: boolean } = {}
	local audio = router()
	for _, id in memberIds do
		hearable[id] = voiceStatusOf(id) == VOICE.Yes and audio.hasOutput(id)
	end
	return RadioVoice.plan({
		TalkerId = talkerId,
		MemberIds = memberIds,
		Hearable = hearable,
		MaxListeners = Config.Radio.Voice.MaxListeners,
	})
end

local function reconcileTalker(talkerId: number)
	local state = RadioLedger.get(ledger, talkerId)
	local key = if state ~= nil then state.TransmitKey else nil
	if key == nil then
		return
	end
	router().reconcile(talkerId, planFor(talkerId, key).Listeners)
end

----------------------------------------------------------------------
-- Change 처리(한 곳)
----------------------------------------------------------------------

local function onTransmitStopped(change: RadioLedger.Change, player: Player?, record: PlayerRecord?)
	local reason = change.Reason or REASON_RELEASED
	router().stop(change.UserId)
	bump(counters.TransmitEnds, reason)
	verbose("송신 끝 %d %s (%s)", change.UserId, tostring(change.Key), reason)
	if player ~= nil then
		RadioService.TransmitChanged:Fire(player, false, change.Key, reason)
	end
	local noticeCode = NOTICE_BY_REASON[reason]
	if noticeCode ~= nil and record ~= nil and not record.Removed then
		giveNotice(record, noticeCode)
	end
end

-- 장부가 돌려준 Change 목록을 적용한다: MembershipChanged → 인원 표시 갱신(Dirty) → 텍스트 조정 예약 → 송신 끊김 정리 → 그 키를 대상으로 송신 중인 사람의 Wire 조정
local function applyChanges(changes: { RadioLedger.Change })
	if #changes == 0 then
		return
	end
	local touchedKeys: { string } = {}
	local touched: { [string]: boolean } = {}
	local toReconcile: { PlayerRecord } = {}
	local queued: { [PlayerRecord]: boolean } = {}
	local now = serverNow()
	for _, change in changes do
		local player = playerByUserId[change.UserId]
		local record = if player ~= nil then players[player] else nil
		if record ~= nil then
			record.Dirty = true
		end
		local key = change.Key
		if change.Kind == KIND_JOINED or change.Kind == KIND_LEFT then
			if key ~= nil and not touched[key] then
				touched[key] = true
				table.insert(touchedKeys, key)
			end
			if player ~= nil and key ~= nil then
				RadioService.MembershipChanged:Fire(player, key, change.Kind == KIND_JOINED)
			end
			if record ~= nil and not record.Removed and not queued[record] then
				queued[record] = true
				table.insert(toReconcile, record)
			end
		elseif change.Kind == KIND_STOPPED then
			onTransmitStopped(change, player, record)
		end
	end
	for _, record in toReconcile do
		scheduleReconcile(record)
	end
	for _, key in touchedKeys do
		local members = RadioLedger.membersOf(ledger, key)
		if #members == 0 then
			if emptySince[key] == nil then
				emptySince[key] = now
			end
		else
			emptySince[key] = nil
		end
		for _, memberId in members do
			markDirty(memberId) -- 인원 수 표시
		end
		for _, talkerId in RadioLedger.transmittersOn(ledger, key) do
			reconcileTalker(talkerId)
		end
	end
end

local function endTransmitFor(userId: number, reason: string)
	local change = RadioLedger.endTransmit(ledger, userId, reason)
	if change ~= nil then
		applyChanges({ change })
	end
end

----------------------------------------------------------------------
-- 진영·스폰·클랜 연결
----------------------------------------------------------------------

-- 장부의 진영이 FactionService 와 다르면 맞춘다(낡은 사건에도 장부가 정본으로 맞는다). 진영이 없고 장부에도 없으면 아무것도 하지 않는다.
local function radioFaction(player: Player): string?
	local character = player.Character
	if character and character:GetAttribute(Names.Attr.KaijuDisguised) then
		return Names.Faction.Civilian
	end
	return factionService.getFaction(player)
end

local function syncFaction(player: Player)
	local faction = radioFaction(player)
	local state = RadioLedger.get(ledger, player.UserId)
	if state == nil and faction == nil then
		return
	end
	if state == nil or state.Faction ~= faction then
		applyChanges(RadioLedger.setFaction(ledger, Config.Radio, RadioAccess, player.UserId, faction))
	end
end

local function handleLeft(player: Player)
	local record = players[player]
	if record == nil or record.Removed then
		return
	end
	record.Removed = true -- 텍스트 조정을 더 예약하지 않는다(엔진이 나간 사람의 TextSource 를 정리한다)
	local userId = player.UserId
	applyChanges(RadioLedger.remove(ledger, userId))
	router().stop(userId)
	router().removeOutput(userId)
	RadioVoice.forget(voiceCache, userId)
	players[player] = nil
	if playerByUserId[userId] == player then
		playerByUserId[userId] = nil
	end
end

local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, reason: string)
	if reason == FACTION_LEFT_REASON then
		handleLeft(player)
		return
	end
	recordOf(player).Dirty = true
	applyChanges(RadioLedger.setFaction(ledger, Config.Radio, RadioAccess, player.UserId, newFaction))
end

function RadioService.setMimicDisguise(player: Player, disguised: boolean)
	onFactionChanged(
		player,
		if disguised then Names.Faction.Civilian else factionService.getFaction(player),
		nil,
		"Disguise"
	)
end

local function onCharacterDied(player: Player)
	applyChanges(RadioLedger.onDeath(ledger, Config.Radio, player.UserId))
end

local function channelIdsOf(clanId: string?): { string }
	local ids: { string } = {}
	if clanService ~= nil and clanId ~= nil then
		for _, channel in clanService.getChannels(clanId) do
			table.insert(ids, channel.Id)
		end
	end
	return ids
end

local function onActiveClanChanged(player: Player, newClanId: string?, _oldClanId: string?)
	recordOf(player).Dirty = true
	applyChanges(RadioLedger.syncClan(ledger, player.UserId, newClanId, channelIdsOf(newClanId)))
end

local function onClanChannelsChanged(clanId: string)
	if clanService == nil then
		return
	end
	local ids = channelIdsOf(clanId)
	for _, member in clanService.getOnlineMembers(clanId, true) do
		markDirty(member.UserId) -- 채널 목록이 바뀌었다
		applyChanges(RadioLedger.syncClan(ledger, member.UserId, clanId, ids))
	end
end

local function onPlayerAdded(player: Player)
	recordOf(player)
end

----------------------------------------------------------------------
-- 공개 조회
----------------------------------------------------------------------

function RadioService.getFrequency(player: Player): number?
	local state = RadioLedger.get(ledger, player.UserId)
	return if state ~= nil then state.Frequency else nil
end

function RadioService.getClanChannel(player: Player): { ClanId: string, ChannelId: string }?
	local state = RadioLedger.get(ledger, player.UserId)
	if state == nil or state.ClanId == nil or state.ClanChannelId == nil then
		return nil
	end
	return { ClanId = state.ClanId, ChannelId = state.ClanChannelId }
end

function RadioService.getTarget(player: Player): string?
	return RadioLedger.targetKeyOf(ledger, player.UserId)
end

function RadioService.isTransmitting(player: Player): boolean
	return RadioLedger.isTransmitting(ledger, player.UserId)
end

-- 그 키의 멤버 중 이 서버의 접속자(UserId 오름차순)
function RadioService.getMembers(key: string): { Player }
	local list: { Player } = {}
	if type(key) ~= "string" then
		return list
	end
	for _, userId in RadioLedger.membersOf(ledger, key) do
		local player = playerByUserId[userId]
		if player ~= nil then
			table.insert(list, player)
		end
	end
	return list
end

-- Radio.GetState 응답 = Radio.State 페이로드. 괴수·진영 미선택·접속 아님이면 nil. 다른 사람의 UserId·이름은 넣지 않는다.
function RadioService.getSnapshot(player: Player): any?
	if player.Parent ~= Players then
		return nil
	end
	local faction = radioFaction(player)
	if faction == nil then
		return nil
	end
	local info = RadioAccess.Info[faction]
	if info == nil or info.Mode == "None" then
		return nil
	end
	local record = recordOf(player)
	local userId = player.UserId
	local state = RadioLedger.get(ledger, userId)
	local frequency = if state ~= nil then state.Frequency else nil
	local frequencyCount = 0
	if frequency ~= nil then
		frequencyCount = RadioLedger.memberCount(ledger, RadioLedger.frequencyKey(frequency))
	end
	local clanSupported = Config.Clan.RadioFactions[faction] == true
	local activeClanId: string? = if clanService ~= nil then clanService.getActiveClanId(player) else nil
	local clanChannels: { { Id: string, Name: string } } = {}
	if clanSupported and activeClanId ~= nil then
		for _, channel in clanService.getChannels(activeClanId) do
			table.insert(clanChannels, { Id = channel.Id, Name = channel.Name })
		end
	end
	local clanChannelId: string? = nil
	local clanCount = 0
	if state ~= nil and state.ClanId ~= nil and state.ClanChannelId ~= nil then
		clanChannelId = state.ClanChannelId
		clanCount = RadioLedger.memberCount(ledger, RadioLedger.clanKey(state.ClanId, state.ClanChannelId))
	end
	local targetKey = RadioLedger.targetKeyOf(ledger, userId)
	local voice = if voiceEnabled() then voiceStatusOf(userId) else VOICE.No
	record.StateSeq += 1
	return {
		Seq = record.StateSeq,
		Faction = faction,
		Mode = info.Mode,
		Frequency = frequency,
		FrequencyCount = frequencyCount,
		ClanSupported = clanSupported,
		HasClan = activeClanId ~= nil,
		ClanChannels = clanChannels,
		ClanChannelId = clanChannelId,
		ClanCount = clanCount,
		Target = if state ~= nil then state.Target else nil,
		TargetChannelName = if targetKey ~= nil then texts().nameOf(targetKey) else nil,
		Voice = voice,
		Transmitting = state ~= nil and state.TransmitKey ~= nil,
		Notice = if record.Notice ~= nil then table.clone(record.Notice) else nil,
	}
end

function RadioService.getCounters(): Counters
	local snapshot = table.clone(counters)
	snapshot.TransmitRejected = table.clone(counters.TransmitRejected)
	snapshot.TransmitEnds = table.clone(counters.TransmitEnds)
	local textStats = texts().stats()
	snapshot.TextChannels = textStats.Count
	snapshot.TextChannelsCreated = textStats.Created
	snapshot.TextChannelsDestroyed = textStats.Destroyed
	local audio = router().counts()
	snapshot.Outputs = audio.Outputs
	snapshot.Equalizers = audio.Equalizers
	snapshot.Wires = audio.Wires
	local ledgerCounts = RadioLedger.counts(ledger)
	snapshot.Users = ledgerCounts.Users
	snapshot.Memberships = ledgerCounts.Memberships
	return snapshot
end

----------------------------------------------------------------------
-- 요청(리모트와 같은 경로 — 서버 코드·시험도 이 함수를 부른다). 모두 동기 구간(yield 없음), 결과 = (성공, RadioRules.Code)
----------------------------------------------------------------------

-- 주파수 맞추기(nil = 끊기). 순서: 모양·번호(Invalid) → 진영(WrongFaction) → 군인(Fixed) → 군 공용 번호(Reserved) → 적용.
function RadioService.tune(player: Player, frequency: any): (boolean, string)
	if frequency ~= nil and not Validate.integer(frequency) then
		return false, CODE.Invalid
	end
	syncFaction(player)
	local code = RadioRules.checkTune({
		Faction = radioFaction(player),
		Frequency = frequency,
		FrequencyCfg = Config.Radio.Frequency,
		Access = RadioAccess,
	})
	if code ~= CODE.Ok then
		return false, code
	end
	applyChanges(RadioLedger.tune(ledger, player.UserId, frequency))
	return true, CODE.Ok
end

-- 내 활성 클랜의 하위 채널 참가(nil = 나가기). 채널 목록은 서버가 ClanService 에서 읽는다(클라이언트가 보낸 클랜 ID 는 없다).
function RadioService.joinClanChannel(player: Player, channelId: any): (boolean, string)
	if
		channelId ~= nil
		and not (
			Validate.string(channelId, Config.Radio.Service.MaxIdLength, 1)
			and ClanName.isChannelId(Config.Clan, channelId)
		)
	then
		return false, CODE.Invalid
	end
	syncFaction(player)
	local activeClanId: string? = if clanService ~= nil then clanService.getActiveClanId(player) else nil
	local channels = if activeClanId ~= nil then clanService.getChannels(activeClanId) else {}
	local code = RadioRules.checkJoinClan({
		Faction = radioFaction(player),
		ClanRadioFactions = Config.Clan.RadioFactions,
		ActiveClanId = activeClanId,
		ChannelId = channelId,
		Channels = channels,
		Access = RadioAccess,
	})
	if code ~= CODE.Ok then
		return false, code
	end
	if channelId == nil or activeClanId == nil then
		applyChanges(RadioLedger.joinClan(ledger, player.UserId, nil, nil))
	else
		applyChanges(RadioLedger.joinClan(ledger, player.UserId, activeClanId, channelId))
	end
	return true, CODE.Ok
end

-- 송신·채팅 대상 종류("Frequency" | "Clan"). 송신 중이면 끊기고 새 대상으로 다시 눌러야 한다(장부가 TransmitStopped("Retarget") 를 낸다).
function RadioService.setTarget(player: Player, target: any): (boolean, string)
	syncFaction(player)
	local state = RadioLedger.get(ledger, player.UserId)
	local code = RadioRules.checkTarget({
		Faction = radioFaction(player),
		Target = target,
		Targets = RadioAccess.Targets,
		Has = {
			Frequency = state ~= nil and state.Frequency ~= nil,
			Clan = state ~= nil and state.ClanId ~= nil and state.ClanChannelId ~= nil,
		},
		Access = RadioAccess,
	})
	if code ~= CODE.Ok then
		return false, code
	end
	local ok, changes = RadioLedger.setTarget(ledger, player.UserId, target)
	if not ok then
		return false, CODE.NoTarget
	end
	applyChanges(changes)
	return true, CODE.Ok
end

local function rejectTransmit(record: PlayerRecord, code: string): (boolean, string)
	bump(counters.TransmitRejected, code)
	giveNotice(record, code)
	return false, code
end

-- 송신 키: true = 눌림, false = 뗌(멱등). 판정부터 객체 만들기까지 한 동기 구간(yield 없음).
function RadioService.setTransmit(player: Player, active: any): (boolean, string)
	if type(active) ~= "boolean" then
		return false, CODE.Invalid
	end
	local userId = player.UserId
	if active == false then
		endTransmitFor(userId, REASON_RELEASED)
		return true, CODE.Ok
	end
	local record = recordOf(player)
	syncFaction(player)
	local audio = router()
	local state = RadioLedger.get(ledger, userId)
	local transmitting = state ~= nil and state.TransmitKey ~= nil
	local code = RadioRules.checkTransmit({
		Faction = radioFaction(player),
		Access = RadioAccess,
		Phase = if spawnService ~= nil then spawnService.getPhase(player) else PHASE_ALIVE,
		AlivePhase = PHASE_ALIVE,
		VoiceEnabled = voiceEnabled(),
		Voice = voiceStatusOf(userId),
		HasMic = audio.findMic(player) ~= nil,
		TargetKey = RadioLedger.targetKeyOf(ledger, userId),
		IsTransmitting = transmitting,
		ActiveTransmitters = #RadioLedger.transmitters(ledger),
		MaxConcurrent = Config.Radio.Voice.MaxConcurrentTransmitters,
	})
	if code ~= CODE.Ok then
		return rejectTransmit(record, code)
	end
	if transmitting then
		return true, CODE.Ok -- 이미 송신 중(멱등)
	end
	local began, key = RadioLedger.beginTransmit(ledger, userId, serverNow())
	if not began or key == nil then
		return rejectTransmit(record, CODE.NoTarget) -- checkTransmit 이 걸러서 여기에 오지 않는다(닫는 쪽 방어)
	end
	local plan = planFor(userId, key)
	if not audio.start(player, plan.Listeners) then
		RadioLedger.endTransmit(ledger, userId, REASON_FAILED) -- 객체 생성이 실패하면 장부를 되돌린다
		Log.warn(LOG_TAG, "송신 객체를 만들지 못했다: %s", player.Name)
		return rejectTransmit(record, CODE.Failed)
	end
	counters.TransmitStarts += 1
	counters.ListenersDropped += plan.Dropped
	record.Dirty = true
	verbose("송신 시작 %s → %s (청취자 %d, 제외 %d)", player.Name, key, #plan.Listeners, plan.Dropped)
	RadioService.TransmitChanged:Fire(player, true, key, REASON_PRESSED)
	return true, CODE.Ok
end

----------------------------------------------------------------------
-- Heartbeat 누적기(하나): 시간 초과·음성 자격 상실 · 자격 조회 · 빈 채널 정리 · 청취자 조정 · 상태 푸시
----------------------------------------------------------------------

-- 송신자가 음성 자격·마이크를 잃었나. 자격이 만료돼 다시 조회할 차례(조회 중이거나 이번 틱에 시작)이면 아직 잃은 것이 아니다.
local function lostVoice(userId: number, now: number): boolean
	local player = playerByUserId[userId]
	local record = if player ~= nil then players[player] else nil
	if player == nil or record == nil then
		return true
	end
	if not voiceEnabled() then
		return true
	end
	local status = voiceStatusOf(userId)
	if status == VOICE.No then
		return true
	end
	if
		status == VOICE.Unknown
		and not record.VoicePending
		and not RadioVoice.needsCheck(voiceCache, userId, now, Config.Radio.Voice)
	then
		return true -- 확인에 실패해 재시도를 기다리는 중
	end
	return router().findMic(player) == nil
end

local function startVoiceLookup(record: PlayerRecord)
	local player, userId = record.Player, record.UserId
	record.VoicePending = true
	RadioVoice.markPending(voiceCache, userId)
	counters.VoiceChecks += 1
	task.spawn(function()
		local ok, enabled = pcall(function()
			return game:GetService("VoiceChatService"):IsVoiceEnabledForUserIdAsync(userId)
		end)
		if record.Removed or players[player] ~= record then
			return -- 조회하는 사이 나갔다: 캐시를 다시 만들지 않는다
		end
		record.VoicePending = false
		local before = voiceStatusOf(userId)
		RadioVoice.record(voiceCache, userId, ok, if ok then enabled == true else nil, serverNow())
		if not ok then
			counters.VoiceCheckFailures += 1
			Log.warn(LOG_TAG, "음성 자격 조회 실패 %s: %s", player.Name, tostring(enabled))
		end
		local after = voiceStatusOf(userId)
		if after ~= before then
			record.Dirty = true
			verbose("음성 자격 %s: %s → %s", player.Name, before, after)
		end
		if voiceEnabled() then
			if after == VOICE.Yes then
				router().ensureOutput(player)
			elseif after == VOICE.No then
				router().removeOutput(userId)
			end
		end
	end)
end

local function pushStates(now: number)
	local interval: number = Config.Radio.Service.StateSyncInterval
	for _, record in sortedRecords() do
		if not record.Dirty then
			continue
		end
		if record.LastSendAt ~= nil and now - record.LastSendAt < interval then
			continue
		end
		record.Dirty = false
		record.LastSendAt = now
		local snapshot = RadioService.getSnapshot(record.Player)
		if snapshot ~= nil then
			record.Notice = nil -- 한 번 보낸 뒤 지운다
			counters.StateSends += 1
			Net.fireClient(Names.Remote.RadioState, record.Player, snapshot)
		end
	end
end

local function tick()
	local now = serverNow()
	local voiceConfig = Config.Radio.Voice
	local audio = router()

	-- ① 시간 초과 ② 음성 자격·마이크 상실
	for _, entry in RadioLedger.transmitters(ledger) do
		if RadioVoice.isExpired(entry.Since, now, voiceConfig) then
			endTransmitFor(entry.UserId, REASON_MAX_SECONDS)
		elseif lostVoice(entry.UserId, now) then
			endTransmitFor(entry.UserId, REASON_VOICE)
		end
	end

	-- ③ 음성 자격 조회 시작(틱당 상한) + 자격이 있는 사람의 출력 보장
	local started = 0
	local lookups = voiceEnabled() and Config.Debug.Radio.ForceVoiceEnabled ~= true
	for _, record in sortedRecords() do
		if voiceEnabled() and voiceStatusOf(record.UserId) == VOICE.Yes and not audio.hasOutput(record.UserId) then
			audio.ensureOutput(record.Player)
		end
		if
			lookups
			and started < voiceConfig.MaxEligibilityChecksPerTick
			and not record.VoicePending
			and RadioVoice.needsCheck(voiceCache, record.UserId, now, voiceConfig)
		then
			started += 1
			startVoiceLookup(record)
		end
	end

	-- ④ 멤버 0 인 텍스트 채널 정리(그사이 멤버가 생기면 취소)
	local channels = texts()
	local delay: number = Config.Radio.Text.DestroyEmptyDelay
	local present: { [string]: boolean } = {}
	for _, key in channels.keys() do
		present[key] = true
		if RadioLedger.memberCount(ledger, key) > 0 then
			emptySince[key] = nil
		else
			local since = emptySince[key]
			if since == nil then
				emptySince[key] = now
			elseif now - since >= delay then
				emptySince[key] = nil
				channels.destroy(key)
				for _, record in players do
					record.TextMember[key] = nil
				end
			end
		end
	end
	for key in emptySince do
		if not present[key] then
			emptySince[key] = nil
		end
	end

	-- ④-2 텍스트 멤버 추가를 포기한 플레이어는 간격을 두고 조정을 다시 예약한다(진행 중이면 건너뛴다: 그 조정이 끝나며 다시 정한다)
	for _, record in sortedRecords() do
		local retryAt = record.TextRetryAt
		if retryAt ~= nil and now >= retryAt and not record.Reconciling and not record.Removed then
			record.TextRetryAt = nil
			scheduleReconcile(record)
		end
	end

	-- ⑤ 송신 중인 사람마다 청취자 집합을 맞춘다(자격 변화·출력 생성 지연 반영)
	for _, entry in RadioLedger.transmitters(ledger) do
		reconcileTalker(entry.UserId)
	end

	-- ⑥ 변경이 있는 플레이어에게 상태 푸시
	pushStates(now)
end

local function onHeartbeat(deltaTime: number)
	accumulator += deltaTime
	local interval: number = Config.Radio.Service.TickInterval
	if accumulator < interval then
		return
	end
	accumulator %= interval
	local ok, err = pcall(tick)
	if not ok then
		Log.error(LOG_TAG, "틱 오류: %s", tostring(err))
	end
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- Init 을 다시 불렀을 때 이전 상태(장부·객체)를 치운다
local function resetState()
	if audioRouter ~= nil then
		for _, record in players do
			audioRouter.stop(record.UserId)
			audioRouter.removeOutput(record.UserId)
		end
	end
	if textChannels ~= nil then
		for _, key in textChannels.keys() do
			textChannels.destroy(key)
		end
	end
	for _, record in players do
		record.Removed = true
	end
	ledger = RadioLedger.new()
	voiceCache = RadioVoice.newCache()
	table.clear(players)
	table.clear(playerByUserId)
	table.clear(emptySince)
	accumulator = 0
end

-- 망원경이 만든 정수 좌표만 서버가 받아서 현재 무전 채널의 시스템 문구로 보낸다.
local function sendGrid(player: Player, x: any, z: any): boolean
	local key = RadioService.getTarget(player)
	local record = players[player]
	local shop = services.ShopService
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if
		player.Parent ~= Players
		or key == nil
		or record == nil
		or not record.TextMember[key]
		or radioFaction(player) ~= Names.Faction.Military
		or shop == nil
		or not shop.isUnlocked(player, Names.Item.Mil_Binoculars_T1)
		or humanoid == nil
		or humanoid.Health <= 0
		or humanoid.SeatPart ~= nil
		or root == nil
		or not root:IsA("BasePart")
	then
		return false
	end
	local wx, wz = Radar.cellCenter(Config.Map.Size, Config.Radar.GridScale, x, z)
	if wx == nil or wz == nil then
		return false
	end
	local probe = Config.Radar.Binoculars
	local cellSize = Config.Map.Size / Config.Radar.GridScale
	local dx, dz = wx - root.Position.X, wz - root.Position.Z
	local distance = math.sqrt(dx * dx + dz * dz)
	if distance > probe.ProbeDistance + cellSize + probe.CameraAllowance then
		return false
	end
	local chat = game:GetService("TextChatService")
	local ok, allowed = pcall(chat.CanUserChatAsync, chat, player.UserId)
	if not ok or not allowed or player.Parent ~= Players or RadioService.getTarget(player) ~= key then
		return false
	end
	local channelName = texts().nameOf(key)
	Net.fireClient(Names.Remote.RadioGrid, player, channelName, x, z)
	for _, recipient in RadioService.getMembers(key) do
		local receiver = players[recipient]
		if recipient ~= player and receiver ~= nil and receiver.TextMember[key] then
			task.spawn(function()
				local pairOk, canReceive = pcall(chat.CanUsersChatAsync, chat, player.UserId, recipient.UserId)
				if
					pairOk
					and canReceive
					and player.Parent == Players
					and RadioService.getTarget(player) == key
					and recipient.Parent == Players
					and not receiver.Removed
					and receiver.TextMember[key]
					and table.find(RadioLedger.keysOf(ledger, recipient.UserId), key) ~= nil
				then
					Net.fireClient(Names.Remote.RadioGrid, recipient, channelName, x, z)
				end
			end)
		end
	end
	return true
end

function RadioService.Init(ctx: Context)
	services = ctx.Services
	factionService = services.FactionService
	spawnService = services.SpawnService
	clanService = services.ClanService
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"RadioService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	resetState()

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다. 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다.
	Net.event(Names.Remote.RadioState)
	Net.event(Names.Remote.RadioGrid)
	Net.onServerInvoke(Names.Remote.RadioSendGrid, sendGrid)
	Net.onServerInvoke(Names.Remote.RadioGetState, function(player: Player): any?
		return RadioService.getSnapshot(player)
	end)
	Net.onServerInvoke(Names.Remote.RadioTune, function(player: Player, frequency: any): (boolean, string)
		return RadioService.tune(player, frequency)
	end)
	Net.onServerInvoke(Names.Remote.RadioJoinClan, function(player: Player, channelId: any): (boolean, string)
		return RadioService.joinClanChannel(player, channelId)
	end)
	Net.onServerInvoke(Names.Remote.RadioSetTarget, function(player: Player, target: any): (boolean, string)
		return RadioService.setTarget(player, target)
	end)
	janitor:Add(Net.onServerEvent(Names.Remote.RadioTransmit, function(player: Player, active: any)
		RadioService.setTransmit(player, active)
	end, function(active: any): boolean
		return Validate.boolean(active) -- 모양이 boolean 이 아니면 버린다
	end, function(active: any, ...: any): boolean
		-- 뗌(false)은 호출 제한에서 뺀다: 연타로 마지막 뗌이 버려지면 서버에 송신이 최대 MaxTransmitSeconds 동안 남는다(뗌은 멱등·값싸다). 눌림(true)만 제한한다.
		return active == false and select("#", ...) == 0
	end))

	janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	if spawnService ~= nil and spawnService.CharacterDied ~= nil then
		janitor:Add(spawnService.CharacterDied:Connect(onCharacterDied))
	end
	if clanService ~= nil then
		if clanService.ActiveClanChanged ~= nil then
			janitor:Add(clanService.ActiveClanChanged:Connect(onActiveClanChanged))
		end
		if clanService.ClanChannelsChanged ~= nil then
			janitor:Add(clanService.ClanChannelsChanged:Connect(onClanChannelsChanged))
		end
	end
	janitor:Add(Players.PlayerAdded:Connect(onPlayerAdded))
	janitor:Add(Players.PlayerRemoving:Connect(handleLeft))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 기록을 만든다
	for _, player in Players:GetPlayers() do
		recordOf(player)
	end
end

-- 이미 접속한 플레이어의 장부를 채우고(진영 → 군인 자동 참가) TextChannels·AudioRouter 를 만든다. 멱등.
function RadioService.Start(_ctx: Context?)
	texts()
	router()
	for _, player in Players:GetPlayers() do
		recordOf(player).Dirty = true
		syncFaction(player)
	end
end

return RadioService
