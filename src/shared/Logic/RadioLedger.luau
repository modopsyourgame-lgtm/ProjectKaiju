--!strict
-- [순수] 무전 장부: 플레이어별 무전 상태(주파수·클랜 채널·대상·송신)와 채널 키별 멤버 색인. 계약: docs/stages/stage-11.md §3.3, 결정 D-292·D-295·D-296.
-- require·Roblox 전역 금지. 제자리 변경하는 서버 메모리 장부(BuildLedger·FarmLedger 와 같은 방식): 변경 함수는 장부를 바꾸고 '무슨 일이 일어났는지'를 Change 목록으로 돌려준다.
-- RadioService 는 이 목록과 장부를 보고 TextChannel 멤버·음성 Wire 를 맞춘다(실제 객체는 장부에 맞추는 '조정(reconcile)' 방식 — 장부가 정본). 검증(권한·진영 규칙)은 RadioRules 가 먼저 하고 이 모듈은 이미 허가된 변경을 적용한다.
-- cfg = Config.Radio(전체), access = Data/RadioAccess. UserId 는 number. 잘못된 인자(비유한 UserId·모르는 Kind)는 내부 불변식 위반이라 error.
--
-- ■ 채널 키(문자열): frequencyKey(f) = "F" .. f (예 "F300"), clanKey(clanId, channelId) = "C:" .. clanId .. "/" .. channelId. parseKey(key) →
--     { Kind = "Frequency", Frequency } | { Kind = "Clan", ClanId, ChannelId } | nil(모르는 모양). 키는 서버 안에서만 쓰는 식별자다(TextChannel 이름은 RadioService 가 Config.Radio.Text 접두어로 만든다).
-- ■ 사용자 상태 UserState = { Faction: string?, Frequency: number?, FrequencyFixed: boolean, ClanId: string?, ClanChannelId: string?, Target: "Frequency"|"Clan"|nil, TransmitKey: string?, TransmitSince: number? }.
--     한 사람은 주파수 ≤ 1 + 클랜 채널 ≤ 1. FrequencyFixed = 군 공용 주파수 자동 참가(access Mode "Fixed")라 tune 으로 바꾸지 않는 값(onDeath 도 지우지 않는다).
-- ■ Change = { Kind, UserId, Key: string?, Reason: string? }. Kind: "Joined"(키 멤버가 됨) | "Left"(키 멤버에서 빠짐) | "Target"(대상 종류가 바뀜. Key = 새 대상 키 또는 nil) | "TransmitStopped"(송신이 끊김. Key = 끊긴 송신의 대상 키).
--     한 함수가 여러 Change 를 돌려줄 때 순서 = Left → Joined → TransmitStopped → Target. Reason 은 사유 코드 문자열: "Faction" | "Tune" | "Clan" | "ChannelGone" | "Death" | "Left"(서버 이탈) | "Released"(직접 뗌) | "Retarget"(대상 종류를 바꿔 송신 대상이 달라짐).
-- ■ 대상 규칙(자동): 변경 뒤 Target 이 가리키는 종류의 멤버십이 아직 있으면 유지, 없으면 기본값 = 주파수가 있으면 "Frequency", 아니면 클랜 채널이 있으면 "Clan", 아니면 nil. 바뀌면 "Target" Change 를 맨 끝에 낸다.
--     송신 중에 송신 대상 키의 멤버십이 사라지거나 대상 키가 바뀌면 송신은 끊긴다(TransmitStopped 먼저, Reason = 그 변경의 Reason).
--
-- ■ new() → Ledger.
-- ■ setFaction(ledger, cfg, access, userId, faction) → { Change }: 사용자가 없으면 만든다. faction 이 지금과 같으면 {} (멱등). 다르면 기존 멤버십을 전부 Left("Faction")·송신 끊김("Faction") 하고,
--     access.Info[faction].Mode == "Fixed" 면 cfg.Frequency.Military 에 Joined(FrequencyFixed = true). faction 이 nil 이면 상태만 비운다(사용자는 남는다).
-- ■ tune(ledger, userId, frequency: number?) → { Change }: 허가된 번호로 맞춘다(nil = 끊기). 같은 번호면 {}. 이전 번호 Left("Tune") → 새 번호 Joined. 사용자가 없거나 FrequencyFixed 면 {}(RadioRules.checkTune 이 먼저 거절하는 입력).
-- ■ joinClan(ledger, userId, clanId: string?, channelId: string?) → { Change }: 클랜 채널 참가(둘 다 nil = 나가기). 같은 (clanId, channelId) 면 {}. 이전 Left("Clan") → 새 Joined. 사용자가 없으면 {}.
-- ■ syncClan(ledger, userId, activeClanId: string?, channelIds: { string }) → { Change }: 사용자가 참가한 클랜이 activeClanId 와 다르면 Left("Clan"), 같지만 그 채널 ID 가 channelIds 에 없으면 Left("ChannelGone"). 문제가 없으면 {}.
-- ■ setTarget(ledger, userId, target: string) → (boolean, { Change }): target("Frequency"|"Clan")의 멤버십이 있어야 true. 이미 같은 대상이면 (true, {}). 대상 키가 바뀌므로 송신 중이면 TransmitStopped("Retarget") 후 Target Change. 멤버십이 없으면 (false, {}).
-- ■ onDeath(ledger, cfg, userId) → { Change }: 송신을 끊는다("Death"). 군 공용 주파수(FrequencyFixed)는 항상 유지, 맞춘 주파수는 cfg.Death.KeepFrequency 가 false 일 때만 Left("Death"), 클랜 채널은 cfg.Death.KeepClanChannel 이 false 일 때만 Left("Death").
-- ■ beginTransmit(ledger, userId, now) → (boolean, string?): Target 이 있으면 (true, 대상 키)이고 TransmitKey·TransmitSince(= now) 를 기록한다. 이미 송신 중이면 (true, 키) — TransmitSince 는 그대로. 대상이 없으면 (false, nil).
-- ■ endTransmit(ledger, userId, reason: string) → Change?: 송신 중이 아니면 nil, 아니면 "TransmitStopped" Change(Reason = reason)를 돌려주고 상태를 지운다.
-- ■ remove(ledger, userId) → { Change }: 서버 이탈. 모든 멤버십 Left("Left"), 송신 끊김("Left"), 사용자 삭제. 없으면 {}.
-- ■ 조회(변경 없음): get(ledger, userId) → UserState?(복사본) · membersOf(ledger, key) → { number }(UserId 오름차순 새 목록) · memberCount(ledger, key) → number · keysOf(ledger, userId) → { string }(주파수 키, 클랜 키 순)
--     · targetKeyOf(ledger, userId) → string? · isTransmitting(ledger, userId) → boolean · transmitters(ledger) → { { UserId: number, Key: string, Since: number } }(UserId 오름차순)
--     · transmittersOn(ledger, key) → { number }(UserId 오름차순) · channelKeys(ledger) → { string }(멤버가 1명 이상인 키, 사전순) · counts(ledger) → { Users, Channels, Memberships, Transmitting }.

local RadioLedger = {}

export type UserState = {
	Faction: string?,
	Frequency: number?,
	FrequencyFixed: boolean,
	ClanId: string?,
	ClanChannelId: string?,
	Target: string?,
	TransmitKey: string?,
	TransmitSince: number?,
}
export type Change = { Kind: string, UserId: number, Key: string?, Reason: string? }
export type Access = { Info: { [string]: { Mode: string } } }
export type Transmitter = { UserId: number, Key: string, Since: number }
export type Counts = { Users: number, Channels: number, Memberships: number, Transmitting: number }
export type Ledger = { Users: { [number]: UserState }, Members: { [string]: { [number]: boolean } } }
export type ParsedKey = { Kind: string, Frequency: number?, ClanId: string?, ChannelId: string? }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function checkUserId(userId: any, label: string)
	if not isFinite(userId) then
		error("RadioLedger." .. label .. ": userId 는 유한한 숫자여야 한다")
	end
end

function RadioLedger.new(): Ledger
	return { Users = {}, Members = {} }
end

function RadioLedger.frequencyKey(frequency: number): string
	return "F" .. frequency
end

function RadioLedger.clanKey(clanId: string, channelId: string): string
	return "C:" .. clanId .. "/" .. channelId
end

function RadioLedger.parseKey(key: any): ParsedKey?
	if type(key) ~= "string" then
		return nil
	end
	local digits = string.match(key, "^F(%d+)$")
	if digits ~= nil then
		return { Kind = "Frequency", Frequency = tonumber(digits) }
	end
	local clanId, channelId = string.match(key, "^C:([^/]+)/([^/]+)$")
	if clanId ~= nil and channelId ~= nil then
		return { Kind = "Clan", ClanId = clanId, ChannelId = channelId }
	end
	return nil
end

----------------------------------------------------------------------
-- 내부 도우미
----------------------------------------------------------------------
local function newState(): UserState
	return { Faction = nil, Frequency = nil, FrequencyFixed = false, ClanId = nil, ClanChannelId = nil }
end

local function stateOf(ledger: Ledger, userId: number): UserState
	local state = ledger.Users[userId]
	if state == nil then
		state = newState()
		ledger.Users[userId] = state
	end
	return state
end

local function frequencyKeyOf(state: UserState): string?
	if state.Frequency == nil then
		return nil
	end
	return RadioLedger.frequencyKey(state.Frequency)
end

local function clanKeyOf(state: UserState): string?
	if state.ClanId == nil or state.ClanChannelId == nil then
		return nil
	end
	return RadioLedger.clanKey(state.ClanId, state.ClanChannelId)
end

local function keysOfState(state: UserState): { string }
	local keys = {}
	local frequencyKey = frequencyKeyOf(state)
	if frequencyKey ~= nil then
		table.insert(keys, frequencyKey)
	end
	local clanKey = clanKeyOf(state)
	if clanKey ~= nil then
		table.insert(keys, clanKey)
	end
	return keys
end

local function targetKeyOfState(state: UserState): string?
	if state.Target == "Frequency" then
		return frequencyKeyOf(state)
	elseif state.Target == "Clan" then
		return clanKeyOf(state)
	end
	return nil
end

local function addMember(ledger: Ledger, key: string, userId: number)
	local members = ledger.Members[key]
	if members == nil then
		members = {}
		ledger.Members[key] = members
	end
	members[userId] = true
end

local function removeMember(ledger: Ledger, key: string, userId: number)
	local members = ledger.Members[key]
	if members == nil then
		return
	end
	members[userId] = nil
	if next(members) == nil then
		ledger.Members[key] = nil
	end
end

local function change(kind: string, userId: number, key: string?, reason: string?): Change
	return { Kind = kind, UserId = userId, Key = key, Reason = reason }
end

local function hasMembership(state: UserState, target: string?): boolean
	if target == "Frequency" then
		return state.Frequency ~= nil
	elseif target == "Clan" then
		return clanKeyOf(state) ~= nil
	end
	return false
end

-- 멤버십 변경 뒤 마무리: 대상 자동 규칙·송신 끊김·Change 순서(Left → Joined → TransmitStopped → Target).
-- oldTarget = 변경 전 Target 종류. forceStop = 대상 키가 그대로여도 송신을 끊는다(사망).
local function settle(
	userId: number,
	state: UserState,
	lefts: { Change },
	joineds: { Change },
	reason: string,
	oldTarget: string?,
	forceStop: boolean
): { Change }
	if not hasMembership(state, state.Target) then
		if state.Frequency ~= nil then
			state.Target = "Frequency"
		elseif clanKeyOf(state) ~= nil then
			state.Target = "Clan"
		else
			state.Target = nil
		end
	end
	local out = {}
	for _, item in lefts do
		table.insert(out, item)
	end
	for _, item in joineds do
		table.insert(out, item)
	end
	local transmitKey = state.TransmitKey
	if transmitKey ~= nil and (forceStop or targetKeyOfState(state) ~= transmitKey) then
		state.TransmitKey = nil
		state.TransmitSince = nil
		table.insert(out, change("TransmitStopped", userId, transmitKey, reason))
	end
	if state.Target ~= oldTarget then
		table.insert(out, change("Target", userId, targetKeyOfState(state), nil))
	end
	return out
end

local function leaveFrequency(ledger: Ledger, userId: number, state: UserState, reason: string, lefts: { Change })
	local key = frequencyKeyOf(state)
	if key ~= nil then
		removeMember(ledger, key, userId)
		table.insert(lefts, change("Left", userId, key, reason))
	end
	state.Frequency = nil
	state.FrequencyFixed = false
end

local function leaveClan(ledger: Ledger, userId: number, state: UserState, reason: string, lefts: { Change })
	local key = clanKeyOf(state)
	if key ~= nil then
		removeMember(ledger, key, userId)
		table.insert(lefts, change("Left", userId, key, reason))
	end
	state.ClanId = nil
	state.ClanChannelId = nil
end

local function joinFrequency(ledger: Ledger, userId: number, state: UserState, frequency: number, joineds: { Change })
	state.Frequency = frequency
	local key = RadioLedger.frequencyKey(frequency)
	addMember(ledger, key, userId)
	table.insert(joineds, change("Joined", userId, key, nil))
end

----------------------------------------------------------------------
-- 변경
----------------------------------------------------------------------
function RadioLedger.setFaction(ledger: Ledger, cfg: any, access: Access, userId: number, faction: string?): { Change }
	checkUserId(userId, "setFaction")
	local state = stateOf(ledger, userId)
	if state.Faction == faction then
		return {}
	end
	local oldTarget = state.Target
	local lefts, joineds = {}, {}
	leaveFrequency(ledger, userId, state, "Faction", lefts)
	leaveClan(ledger, userId, state, "Faction", lefts)
	state.Target = nil
	state.Faction = faction
	if faction ~= nil then
		local info = access.Info[faction]
		if info ~= nil and info.Mode == "Fixed" then
			joinFrequency(ledger, userId, state, cfg.Frequency.Military, joineds)
			state.FrequencyFixed = true
		end
	end
	return settle(userId, state, lefts, joineds, "Faction", oldTarget, false)
end

function RadioLedger.tune(ledger: Ledger, userId: number, frequency: number?): { Change }
	checkUserId(userId, "tune")
	local state = ledger.Users[userId]
	if state == nil or state.FrequencyFixed or state.Frequency == frequency then
		return {}
	end
	local oldTarget = state.Target
	local lefts, joineds = {}, {}
	leaveFrequency(ledger, userId, state, "Tune", lefts)
	if frequency ~= nil then
		joinFrequency(ledger, userId, state, frequency, joineds)
	end
	return settle(userId, state, lefts, joineds, "Tune", oldTarget, false)
end

function RadioLedger.joinClan(ledger: Ledger, userId: number, clanId: string?, channelId: string?): { Change }
	checkUserId(userId, "joinClan")
	local state = ledger.Users[userId]
	if state == nil then
		return {}
	end
	if clanId == nil or channelId == nil then
		clanId, channelId = nil, nil
	end
	if state.ClanId == clanId and state.ClanChannelId == channelId then
		return {}
	end
	local oldTarget = state.Target
	local lefts, joineds = {}, {}
	leaveClan(ledger, userId, state, "Clan", lefts)
	if clanId ~= nil and channelId ~= nil then
		state.ClanId = clanId
		state.ClanChannelId = channelId
		local key = RadioLedger.clanKey(clanId, channelId)
		addMember(ledger, key, userId)
		table.insert(joineds, change("Joined", userId, key, nil))
	end
	return settle(userId, state, lefts, joineds, "Clan", oldTarget, false)
end

function RadioLedger.syncClan(ledger: Ledger, userId: number, activeClanId: string?, channelIds: { string }): { Change }
	checkUserId(userId, "syncClan")
	local state = ledger.Users[userId]
	if state == nil or state.ClanId == nil then
		return {}
	end
	local reason
	if state.ClanId ~= activeClanId then
		reason = "Clan"
	elseif state.ClanChannelId == nil or table.find(channelIds, state.ClanChannelId) == nil then
		reason = "ChannelGone"
	else
		return {}
	end
	local oldTarget = state.Target
	local lefts = {}
	leaveClan(ledger, userId, state, reason, lefts)
	return settle(userId, state, lefts, {}, reason, oldTarget, false)
end

function RadioLedger.setTarget(ledger: Ledger, userId: number, target: string): (boolean, { Change })
	checkUserId(userId, "setTarget")
	local state = ledger.Users[userId]
	if state == nil or not hasMembership(state, target) then
		return false, {}
	end
	if state.Target == target then
		return true, {}
	end
	local oldTarget = state.Target
	state.Target = target
	return true, settle(userId, state, {}, {}, "Retarget", oldTarget, false)
end

function RadioLedger.onDeath(ledger: Ledger, cfg: any, userId: number): { Change }
	checkUserId(userId, "onDeath")
	local state = ledger.Users[userId]
	if state == nil then
		return {}
	end
	local oldTarget = state.Target
	local lefts = {}
	if not state.FrequencyFixed and not cfg.Death.KeepFrequency then
		leaveFrequency(ledger, userId, state, "Death", lefts)
	end
	if not cfg.Death.KeepClanChannel then
		leaveClan(ledger, userId, state, "Death", lefts)
	end
	return settle(userId, state, lefts, {}, "Death", oldTarget, true)
end

function RadioLedger.beginTransmit(ledger: Ledger, userId: number, now: number): (boolean, string?)
	checkUserId(userId, "beginTransmit")
	if not isFinite(now) then
		error("RadioLedger.beginTransmit: now 는 유한한 숫자여야 한다")
	end
	local state = ledger.Users[userId]
	if state == nil then
		return false, nil
	end
	if state.TransmitKey ~= nil then
		return true, state.TransmitKey
	end
	local key = targetKeyOfState(state)
	if key == nil then
		return false, nil
	end
	state.TransmitKey = key
	state.TransmitSince = now
	return true, key
end

function RadioLedger.endTransmit(ledger: Ledger, userId: number, reason: string): Change?
	checkUserId(userId, "endTransmit")
	local state = ledger.Users[userId]
	if state == nil or state.TransmitKey == nil then
		return nil
	end
	local key = state.TransmitKey
	state.TransmitKey = nil
	state.TransmitSince = nil
	return change("TransmitStopped", userId, key, reason)
end

function RadioLedger.remove(ledger: Ledger, userId: number): { Change }
	checkUserId(userId, "remove")
	local state = ledger.Users[userId]
	if state == nil then
		return {}
	end
	local out = {}
	leaveFrequency(ledger, userId, state, "Left", out)
	leaveClan(ledger, userId, state, "Left", out)
	local transmitKey = state.TransmitKey
	if transmitKey ~= nil then
		table.insert(out, change("TransmitStopped", userId, transmitKey, "Left"))
	end
	ledger.Users[userId] = nil
	return out
end

----------------------------------------------------------------------
-- 조회(변경 없음)
----------------------------------------------------------------------
function RadioLedger.get(ledger: Ledger, userId: number): UserState?
	local state = ledger.Users[userId]
	if state == nil then
		return nil
	end
	return table.clone(state)
end

local function sortedMembers(members: { [number]: boolean }?): { number }
	local list = {}
	if members ~= nil then
		for userId in members do
			table.insert(list, userId)
		end
	end
	table.sort(list)
	return list
end

function RadioLedger.membersOf(ledger: Ledger, key: string): { number }
	return sortedMembers(ledger.Members[key])
end

function RadioLedger.memberCount(ledger: Ledger, key: string): number
	local count = 0
	local members = ledger.Members[key]
	if members ~= nil then
		for _ in members do
			count += 1
		end
	end
	return count
end

function RadioLedger.keysOf(ledger: Ledger, userId: number): { string }
	local state = ledger.Users[userId]
	if state == nil then
		return {}
	end
	return keysOfState(state)
end

function RadioLedger.targetKeyOf(ledger: Ledger, userId: number): string?
	local state = ledger.Users[userId]
	if state == nil then
		return nil
	end
	return targetKeyOfState(state)
end

function RadioLedger.isTransmitting(ledger: Ledger, userId: number): boolean
	local state = ledger.Users[userId]
	return state ~= nil and state.TransmitKey ~= nil
end

function RadioLedger.transmitters(ledger: Ledger): { Transmitter }
	local list: { Transmitter } = {}
	for userId, state in ledger.Users do
		if state.TransmitKey ~= nil then
			table.insert(list, { UserId = userId, Key = state.TransmitKey, Since = state.TransmitSince or 0 })
		end
	end
	table.sort(list, function(a, b)
		return a.UserId < b.UserId
	end)
	return list
end

function RadioLedger.transmittersOn(ledger: Ledger, key: string): { number }
	local list = {}
	for userId, state in ledger.Users do
		if state.TransmitKey == key then
			table.insert(list, userId)
		end
	end
	table.sort(list)
	return list
end

function RadioLedger.channelKeys(ledger: Ledger): { string }
	local keys = {}
	for key, members in ledger.Members do
		if next(members) ~= nil then
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	return keys
end

function RadioLedger.counts(ledger: Ledger): Counts
	local users, transmitting = 0, 0
	for _, state in ledger.Users do
		users += 1
		if state.TransmitKey ~= nil then
			transmitting += 1
		end
	end
	local channels, memberships = 0, 0
	for _, members in ledger.Members do
		local size = 0
		for _ in members do
			size += 1
		end
		if size > 0 then
			channels += 1
			memberships += size
		end
	end
	return { Users = users, Channels = channels, Memberships = memberships, Transmitting = transmitting }
end

return RadioLedger
