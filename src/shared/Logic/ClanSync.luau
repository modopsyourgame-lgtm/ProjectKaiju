--!strict
-- [순수] 클랜 캐시·서버 간 동기화 규칙(재조회 시점, 메시지 합치기, 발행 제한, 포인터 검증, 활성 클랜 계산, 클라이언트 상태 만들기). 계약: docs/stages/stage-2b.md §3.4 (D-042, D-047).
-- require·Roblox 전역 금지. 시각(now)은 전부 인자(서비스가 workspace:GetServerTimeNow() 나 os.clock 같은 **단조 시계 하나**로 통일해서 넘긴다. DataStore epoch 와 섞지 않는다).
--
-- ■ 원칙: 정확성은 TTL 재조회(RefreshInterval)가 보장하고 MessagingService 는 가속용이다. 메시지는 유실·지연·중복·순서 뒤바뀜이 있어도 되고, 받으면 "그 클랜을 곧 다시 읽자" 표시만 한다.
--   · 접속자가 속한(슬롯에 가진) 클랜만 캐시한다(track/untrack). 관심(Interest)이 0 이 되면 캐시를 버린다(누수 방지).
--   · 재조회 점검은 서비스의 Heartbeat 한 곳에서 TickInterval 마다 due() 를 부른다.
--   · 캐시 갱신은 Rev 가 더 큰 것만 채택한다(낡은 GetAsync 캐시 응답 무시). 메시지가 알린 Rev(Want)보다 낮게 읽으면 MessageRetryDelay 뒤 다시 읽는다.
--
-- ■ 캐시 항목(Entry): { ClanId, Rev(알려진 최신, 모르면 -1), Status("Unknown"|"Live"|"Deleted"|"Missing"), Summary(ClanRules.Summary, Live 일 때만),
--     FetchedAt, Want(메시지·로컬 변경으로 알게 된 최소 Rev), RefreshDue(다음 재조회 가능 시각), InFlight, InFlightSince, Interest = { [userId] = true } }
--
-- ■ 계약에서 구현이 보탠 세부(스펙이 시험한다)
--   · Deleted 항목은 메시지(onMessage)를 무시한다(되돌아가지 않으므로 더 읽을 이유가 없다). Deleted/Missing 을 읽으면 Rev 는 그대로이므로 Want 를 Rev 이하로 내린다(무한 재시도 방지).
--   · Missing 을 읽었는데 Want > Rev(메시지는 있다고 하는데 안 보임)면 MessageRetryDelay 뒤 한 번만 더 읽는다(그 간격은 GetAsync 캐시 4초보다 길어 두 번째는 신선하다).
--   · Live → Live 에서만 낮은 Rev 를 낡은 응답으로 버린다(Missing → Live 는 Rev 를 새로 받는다: 손상됐던 레코드가 고쳐진 경우). 삭제 표시는 "없음"(Missing)으로 덮이지 않는다.
--   · estimateSize 는 cfg 가 없어서 넘겨받은 페이로드 그대로 센다(큰 문자·따옴표는 JSON 이스케이프를 최악으로 더한다). 최악 시험은 최대 길이 ID 로 만든 페이로드로 한다.
--   · ClientState 의 CanManageChannels 는 cfg.ChannelManageOwnerOnly(생략하면 true)를 쓴다 — Config 타입에 선택 키로 추가했다.

local ClanSync = {}

ClanSync.Kind = table.freeze({ Updated = "U", Deleted = "D" })

local STATUS_LIVE = "Live"
local STATUS_DELETED = "Deleted"
local STATUS_MISSING = "Missing"
local STATUS_ERROR = "Error"
local STATUS_UNKNOWN = "Unknown"
local PUBLISH_WINDOW_SECONDS = 60 -- "분당" 발행 제한의 창(초): Config 의 PublishMaxPerMinute 와 한 쌍인 단위 정의
local NO_REV = -1 -- 아직 모르는 Rev
-- JSON 크기 추정용 인코딩 사실(게임플레이 수치가 아니다)
local JSON_CONTROL_LIMIT = 32 -- 이 미만 바이트는 JSON 에서 \u00XX(6바이트)로 나갈 수 있다
local JSON_CONTROL_ESCAPE_BYTES = 6
local JSON_QUOTE_ESCAPE_BYTES = 2
local JSON_QUOTE_BYTE = string.byte('"')
local JSON_BACKSLASH_BYTE = string.byte("\\")
local JSON_TEMPLATE = '{"K":"","C":"","R":}' -- 필드 이름·구두점만(값은 따로 더한다)
local JSON_NUMBER_FORMAT = "%.17g"

export type Payload = { K: string, C: string, R: number } -- 종류, 클랜 ID, Rev (수십 바이트)

export type Config = {
	RefreshInterval: number,
	MessageRefreshDelay: number,
	MessageRetryDelay: number,
	MaxRefreshPerTick: number,
	PublishMinInterval: number,
	PublishMaxPerMinute: number,
	MaxMessageBytes: number,
	RecordKeyPrefix: string,
	MaxKeyLength: number,
	MaxListedClans: number,
	MaxMembers: number,
	RadioFactions: { [string]: boolean },
	ChannelManageOwnerOnly: boolean?, -- 생략하면 true(클랜장만 — 가장 보수적)
}

export type Entry = {
	ClanId: string,
	Rev: number,
	Status: string,
	Summary: any?, -- ClanRules.Summary
	FetchedAt: number?,
	Want: number,
	RefreshDue: number,
	InFlight: boolean,
	InFlightSince: number,
	Interest: { [number]: boolean },
}

export type State = {
	Entries: { [string]: Entry },
	PendingPublish: { [string]: { Kind: string, Rev: number, Due: number } },
	LastPublishAt: { [string]: number }, -- 클랜별 마지막 발행 시각
	SentTimes: { number }, -- 최근 발행 시각들(분당 제한 계산용)
}

-- applyRecord 의 결과: 서비스가 이것으로 ClanChanged / ClanChannelsChanged / 포인터 검증 / 복제 표시를 한다.
export type Change = {
	Applied: boolean, -- 새 값을 채택했는가(false = 낡은 응답·읽기 실패라 캐시 그대로)
	Stale: boolean, -- 읽은 Rev 가 캐시보다 낮아 버렸는가
	InfoChanged: boolean, -- 이름·클랜장·멤버·삭제 상태가 바뀜(첫 채택은 true)
	ChannelsChanged: boolean, -- 채널 목록이 바뀜
	StatusChanged: boolean, -- Status 가 바뀜(예: Live → Deleted)
	Status: string, -- 이 호출 뒤 항목의 상태(읽기 실패는 "Error", 항목이 없으면 넘겨받은 status 그대로)
}

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy: { [any]: any } = {}
	for k, v in value do
		copy[deepCopy(k)] = deepCopy(v)
	end
	return copy
end

----------------------------------------------------------------------
-- 메시지(MessagingService 페이로드)
----------------------------------------------------------------------

function ClanSync.encode(kind: string, clanId: string, rev: number): Payload
	assert(kind == ClanSync.Kind.Updated or kind == ClanSync.Kind.Deleted, "ClanSync.encode: 모르는 종류")
	return { K = kind, C = clanId, R = rev }
end

-- 받은 값을 검증한다(외부 입력): 테이블이고 K 가 Kind 값, C 가 문자열(길이 ≤ cfg.MaxKeyLength, cfg.RecordKeyPrefix 로 시작), R 이 0 이상의 정수. 아니면 nil. 추가 필드는 무시(복사본만 반환).
function ClanSync.decode(cfg: Config, raw: any): Payload?
	if type(raw) ~= "table" then
		return nil
	end
	local fields = raw :: { [string]: any }
	local kind, clanId, rev = fields.K, fields.C, fields.R
	if kind ~= ClanSync.Kind.Updated and kind ~= ClanSync.Kind.Deleted then
		return nil
	end
	if
		type(clanId) ~= "string"
		or #clanId > cfg.MaxKeyLength
		or string.sub(clanId, 1, #cfg.RecordKeyPrefix) ~= cfg.RecordKeyPrefix
	then
		return nil
	end
	if not isFiniteNumber(rev) or rev < 0 or rev ~= math.floor(rev) then
		return nil
	end
	return { K = kind, C = clanId, R = rev }
end

-- JSON 으로 쓸 때의 추정 크기(바이트, 실제보다 작지 않게). 문자열은 이스케이프 최악(따옴표·역슬래시 2바이트, 제어 문자 6바이트)으로 센다.
function ClanSync.estimateSize(payload: Payload): number
	local total = #JSON_TEMPLATE
	for _, text in { payload.K, payload.C } do
		for index = 1, #text do
			local byte = string.byte(text, index)
			if byte == JSON_QUOTE_BYTE or byte == JSON_BACKSLASH_BYTE then
				total += JSON_QUOTE_ESCAPE_BYTES
			elseif byte < JSON_CONTROL_LIMIT then
				total += JSON_CONTROL_ESCAPE_BYTES
			else
				total += 1
			end
		end
	end
	return total + #string.format(JSON_NUMBER_FORMAT, payload.R)
end

----------------------------------------------------------------------
-- 캐시 상태
----------------------------------------------------------------------

function ClanSync.newState(): State
	return { Entries = {}, PendingPublish = {}, LastPublishAt = {}, SentTimes = {} }
end

-- 플레이어(userId)가 이 클랜에 관심이 있다고 표시. 새 항목이면 Status Unknown, RefreshDue = now(바로 읽는다). 이미 있으면 관심만 추가. 반환: 새 항목이었는가.
function ClanSync.track(state: State, clanId: string, userId: number, now: number): boolean
	local entry = state.Entries[clanId]
	if entry ~= nil then
		entry.Interest[userId] = true
		return false
	end
	state.Entries[clanId] = {
		ClanId = clanId,
		Rev = NO_REV,
		Status = STATUS_UNKNOWN,
		Summary = nil,
		FetchedAt = nil,
		Want = NO_REV,
		RefreshDue = now,
		InFlight = false,
		InFlightSince = 0,
		Interest = { [userId] = true },
	}
	return true
end

-- 관심 제거. 관심이 0 이 된 항목은 지운다(PendingPublish 는 남긴다 — 방금 한 변경의 알림은 나가야 한다). 반환: 항목이 버려졌는가.
function ClanSync.untrack(state: State, clanId: string, userId: number): boolean
	local entry = state.Entries[clanId]
	if entry == nil then
		return false
	end
	entry.Interest[userId] = nil
	if next(entry.Interest) == nil then
		state.Entries[clanId] = nil
		return true
	end
	return false
end

-- 플레이어의 모든 관심 제거. 반환: 버려진 클랜 ID 목록(정렬).
function ClanSync.untrackUser(state: State, userId: number): { string }
	local dropped: { string } = {}
	for clanId, entry in state.Entries do
		if entry.Interest[userId] ~= nil then
			entry.Interest[userId] = nil
			if next(entry.Interest) == nil then
				table.insert(dropped, clanId)
			end
		end
	end
	for _, clanId in dropped do
		state.Entries[clanId] = nil
	end
	table.sort(dropped)
	return dropped
end

function ClanSync.get(state: State, clanId: string): Entry?
	return state.Entries[clanId]
end

local function sameMembers(a: { [string]: boolean }, b: { [string]: boolean }): boolean
	for userId in a do
		if b[userId] == nil then
			return false
		end
	end
	for userId in b do
		if a[userId] == nil then
			return false
		end
	end
	return true
end

local function sameChannels(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for index, channel in a do
		local other = b[index]
		if channel.Id ~= other.Id or channel.Name ~= other.Name then
			return false
		end
	end
	return true
end

local function sameInfo(a: any, b: any): boolean
	return a.Name == b.Name
		and a.Faction == b.Faction
		and a.OwnerUserId == b.OwnerUserId
		and sameMembers(a.Members, b.Members)
end

local function channelsOf(summary: any): { any }
	if summary == nil then
		return {}
	end
	return summary.Channels
end

-- 읽기·로컬 변경 결과를 캐시에 반영한다. status: "Live"(summary 는 호출자가 ClanRules.summarize 로 만들어 넘긴다) | "Deleted" | "Missing" | "Error".
--   항목이 없으면 아무 것도 하지 않는다(Applied = false). InFlight 를 끈다.
--   Live: 이미 Live 인데 rev < entry.Rev 이면 Stale(버림). 같거나 크면 채택(Summary·Rev·FetchedAt 갱신). 비교로 InfoChanged/ChannelsChanged 계산(첫 채택이면 InfoChanged = true).
--   Deleted/Missing: Status 변경 채택(Summary 비움 — 단 Rev 는 유지). Error: 캐시 그대로, RefreshDue = now + cfg.MessageRetryDelay.
--   다음 RefreshDue: 성공이고 entry.Want ≤ entry.Rev 면 now + cfg.RefreshInterval, 성공인데 Want > Rev(메시지가 더 새 Rev 를 알렸는데 낡은 값을 읽음)면 now + cfg.MessageRetryDelay.
--   Deleted 는 되돌아가지 않는다: Status Deleted 인 항목은 이후 Live 응답(낡은 캐시)을 Stale 로 버린다. Missing 은 Live 로 바뀔 수 있다(생성 중인 클랜을 읽은 경우).
function ClanSync.applyRecord(
	cfg: Config,
	state: State,
	clanId: string,
	status: string,
	summary: any?,
	now: number
): Change
	local entry = state.Entries[clanId]
	if entry == nil then
		return {
			Applied = false,
			Stale = false,
			InfoChanged = false,
			ChannelsChanged = false,
			StatusChanged = false,
			Status = status,
		}
	end
	entry.InFlight = false
	local oldStatus = entry.Status
	local oldSummary = entry.Summary

	local function unchanged(stale: boolean, resultStatus: string): Change
		return {
			Applied = false,
			Stale = stale,
			InfoChanged = false,
			ChannelsChanged = false,
			StatusChanged = false,
			Status = resultStatus,
		}
	end

	if status == STATUS_LIVE and summary ~= nil then
		-- Deleted 는 되돌아가지 않고, Live 끼리는 더 낮은 Rev(낡은 GetAsync 캐시)를 버린다
		if oldStatus == STATUS_DELETED then
			entry.RefreshDue = now + cfg.RefreshInterval
			return unchanged(true, entry.Status)
		end
		if oldStatus == STATUS_LIVE and summary.Rev < entry.Rev then
			entry.RefreshDue = now + cfg.MessageRetryDelay
			return unchanged(true, entry.Status)
		end
		local change: Change = {
			Applied = true,
			Stale = false,
			InfoChanged = oldStatus ~= STATUS_LIVE or oldSummary == nil or not sameInfo(oldSummary, summary),
			ChannelsChanged = not sameChannels(channelsOf(oldSummary), summary.Channels),
			StatusChanged = oldStatus ~= STATUS_LIVE,
			Status = STATUS_LIVE,
		}
		entry.Status = STATUS_LIVE
		entry.Summary = summary
		entry.Rev = summary.Rev
		entry.FetchedAt = now
		if entry.Want > entry.Rev then
			entry.RefreshDue = now + cfg.MessageRetryDelay -- 메시지가 더 새 Rev 를 알렸는데 낡은 값을 읽었다
		else
			entry.RefreshDue = now + cfg.RefreshInterval
		end
		return change
	end

	if status == STATUS_DELETED or status == STATUS_MISSING then
		if oldStatus == STATUS_DELETED and status == STATUS_MISSING then
			entry.RefreshDue = now + cfg.RefreshInterval
			return unchanged(true, entry.Status) -- 삭제 표시를 "없음"으로 바꾸지 않는다
		end
		local change: Change = {
			Applied = true,
			Stale = false,
			InfoChanged = oldStatus ~= status,
			ChannelsChanged = #channelsOf(oldSummary) > 0,
			StatusChanged = oldStatus ~= status,
			Status = status,
		}
		entry.Status = status
		entry.Summary = nil
		entry.FetchedAt = now
		if status == STATUS_MISSING and entry.Want > entry.Rev then
			-- 아직 안 보이는 생성 중인 클랜일 수 있다: 한 번만 더 읽는다
			entry.Want = entry.Rev
			entry.RefreshDue = now + cfg.MessageRetryDelay
		else
			entry.Want = math.min(entry.Want, entry.Rev)
			entry.RefreshDue = now + cfg.RefreshInterval
		end
		return change
	end

	-- 읽기 실패("Error")·모르는 상태: 캐시 그대로, 곧 다시 읽는다
	entry.RefreshDue = now + cfg.MessageRetryDelay
	return unchanged(false, STATUS_ERROR)
end

-- 메시지(decode 된 페이로드)를 받았을 때. 항목이 없거나(이 서버에 소속 접속자 없음) payload.R ≤ entry.Rev 이면 무시(false). 아니면 Want = max(Want, R),
-- RefreshDue = min(RefreshDue, now + cfg.MessageRefreshDelay)(합치기: 이미 더 이른 점검이 잡혀 있으면 그대로) 하고 true. Deleted 항목은 무시(되돌아가지 않는다).
function ClanSync.onMessage(cfg: Config, state: State, payload: Payload, now: number): boolean
	local entry = state.Entries[payload.C]
	if entry == nil or entry.Status == STATUS_DELETED or payload.R <= entry.Rev then
		return false
	end
	entry.Want = math.max(entry.Want, payload.R)
	entry.RefreshDue = math.min(entry.RefreshDue, now + cfg.MessageRefreshDelay)
	return true
end

-- (로컬 변경으로 Rev 를 알게 되면 서비스가 applyRecord 를 직접 부른다. 별도 함수는 없다.)

-- 지금 읽을 항목들. RefreshDue ≤ now 이고 InFlight 가 아닌 항목을 RefreshDue 가 이른 순(같으면 ClanId 순)으로 cfg.MaxRefreshPerTick 개까지 InFlight = true 로 바꿔 돌려준다.
-- 안전장치: InFlight 가 cfg.RefreshInterval 보다 오래 지속된 항목은 InFlight 를 풀고 다시 대상이 된다(읽기 스레드가 사라진 경우).
function ClanSync.due(cfg: Config, state: State, now: number): { string }
	local candidates: { Entry } = {}
	for _, entry in state.Entries do
		if entry.InFlight and now - entry.InFlightSince > cfg.RefreshInterval then
			entry.InFlight = false
		end
		if not entry.InFlight and entry.RefreshDue <= now then
			table.insert(candidates, entry)
		end
	end
	table.sort(candidates, function(a, b)
		if a.RefreshDue ~= b.RefreshDue then
			return a.RefreshDue < b.RefreshDue
		end
		return a.ClanId < b.ClanId
	end)
	local started: { string } = {}
	for _, entry in candidates do
		if #started >= cfg.MaxRefreshPerTick then
			break
		end
		entry.InFlight = true
		entry.InFlightSince = now
		table.insert(started, entry.ClanId)
	end
	return started
end

----------------------------------------------------------------------
-- 발행(MessagingService)
----------------------------------------------------------------------

-- 변경 알림을 예약한다. 같은 클랜의 예약은 합쳐진다(Rev 는 최대값, Kind 는 한 번이라도 Deleted 면 Deleted). Due = max(now, LastPublishAt[클랜] + cfg.PublishMinInterval).
-- 합칠 때 보낼 시각은 앞 예약 그대로다(합친다고 미루지 않는다).
function ClanSync.queuePublish(cfg: Config, state: State, clanId: string, kind: string, rev: number, now: number)
	assert(kind == ClanSync.Kind.Updated or kind == ClanSync.Kind.Deleted, "ClanSync.queuePublish: 모르는 종류")
	local pending = state.PendingPublish[clanId]
	if pending ~= nil then
		pending.Rev = math.max(pending.Rev, rev)
		if kind == ClanSync.Kind.Deleted then
			pending.Kind = ClanSync.Kind.Deleted
		end
		return
	end
	local due = now
	local last = state.LastPublishAt[clanId]
	if last ~= nil then
		due = math.max(now, last + cfg.PublishMinInterval)
	end
	state.PendingPublish[clanId] = { Kind = kind, Rev = rev, Due = due }
end

-- 지금 보낼 페이로드들. Due ≤ now 인 예약을 Due 순으로, 최근 60초 안(now - 보낸 시각 < 60)에 보낸 개수가 cfg.PublishMaxPerMinute 에 닿을 때까지만 꺼낸다(나머지는 예약에 남아 더 합쳐진다).
-- 꺼낸 것은 LastPublishAt·SentTimes 에 기록한다. 창 밖의 SentTimes 와 더는 영향 없는 LastPublishAt 은 지운다.
function ClanSync.takePublishes(cfg: Config, state: State, now: number): { Payload }
	local recent: { number } = {}
	for _, sentAt in state.SentTimes do
		if now - sentAt < PUBLISH_WINDOW_SECONDS then
			table.insert(recent, sentAt)
		end
	end
	state.SentTimes = recent
	for clanId, last in state.LastPublishAt do
		if now - last >= cfg.PublishMinInterval then
			state.LastPublishAt[clanId] = nil
		end
	end

	local ready: { { ClanId: string, Due: number } } = {}
	for clanId, pending in state.PendingPublish do
		if pending.Due <= now then
			table.insert(ready, { ClanId = clanId, Due = pending.Due })
		end
	end
	table.sort(ready, function(a, b)
		if a.Due ~= b.Due then
			return a.Due < b.Due
		end
		return a.ClanId < b.ClanId
	end)

	local payloads: { Payload } = {}
	for _, item in ready do
		if #state.SentTimes >= cfg.PublishMaxPerMinute then
			break
		end
		local pending = state.PendingPublish[item.ClanId]
		state.PendingPublish[item.ClanId] = nil
		state.LastPublishAt[item.ClanId] = now
		table.insert(state.SentTimes, now)
		table.insert(payloads, ClanSync.encode(pending.Kind, item.ClanId, pending.Rev))
	end
	return payloads
end

----------------------------------------------------------------------
-- 포인터 검증 · 활성 클랜
----------------------------------------------------------------------

-- 프로필 포인터(ClanIds[faction])를 레코드 상태와 대조한다(D-042). status: "Live" | "Deleted" | "Missing" | "Error"(또는 "Unknown").
--   Live: summary.Faction ≠ faction 이거나 summary.Members[tostring(userId)] 가 없으면 "Clear", 있으면 "Keep".
--   Deleted / Missing → "Clear". Error / Unknown → "Unknown"(지우지도 확정하지도 않는다 — 다음 재조회에서 다시).
function ClanSync.reconcilePointer(userId: number, faction: string, status: string, summary: any?): string
	if status == STATUS_LIVE and summary ~= nil then
		if summary.Faction ~= faction or summary.Members[tostring(userId)] ~= true then
			return "Clear"
		end
		return "Keep"
	end
	if status == STATUS_DELETED or status == STATUS_MISSING then
		return "Clear"
	end
	return "Unknown" -- 읽기 실패·모름(요약 없는 Live 같은 이상한 호출 포함): 지우지도 확정하지도 않는다
end

-- 슬롯 { [진영] = { ClanId = string, Verified = boolean } } 과 현재 진영에서 활성 클랜 ID 를 계산한다: 진영이 nil 이거나 슬롯이 없거나 Verified 가 아니면 nil.
function ClanSync.activeClanId(slots: { [string]: { ClanId: string, Verified: boolean } }, faction: string?): string?
	if faction == nil then
		return nil
	end
	local slot = slots[faction]
	if slot == nil or slot.Verified ~= true then
		return nil
	end
	return slot.ClanId
end

----------------------------------------------------------------------
-- 클라이언트 상태(Clan.GetState / Clan.StateChanged 페이로드)
----------------------------------------------------------------------

export type SlotInfo = {
	ClanId: string,
	Verified: boolean, -- false 면 아래 필드는 없다(UI 는 '확인 중' 표시)
	Name: string?,
	MemberCount: number?,
	IsOwner: boolean?,
	ChannelsSupported: boolean?, -- cfg.RadioFactions[진영]
	CanManageChannels: boolean?, -- 이 플레이어가 채널을 만들고 지울 수 있는가(ChannelManageOwnerOnly 면 클랜장만)
	Channels: { { Id: string, Name: string } }?, -- 생성 순
}
export type ListEntry = { ClanId: string, Name: string, MemberCount: number, OnlineCount: number, Full: boolean }
export type ClientState = {
	Seq: number,
	Slots: { [string]: SlotInfo }, -- 클랜이 있는 진영만
	Lists: { [string]: { ListEntry } }, -- 모든 진영(비어 있어도 빈 배열). 이 서버의 클랜(내 슬롯 클랜은 제외), 접속 인원 많은 순 → 멤버 많은 순 → 이름 순, 최대 cfg.MaxListedClans
}

export type BuildArgs = {
	Seq: number,
	UserId: number,
	Factions: { string }, -- Names.Faction 값 전부(순서 유지)
	Slots: { [string]: { ClanId: string, Verified: boolean } },
	State: State,
	OnlineCounts: { [string]: number }, -- 클랜 ID → 이 서버에서 그 클랜을 슬롯으로 가진 접속자 수
}
-- 순수 함수. 캐시에 Live 요약이 없는 슬롯은 Verified = false 로 내보낸다. 목록에는 Live 이고 Faction 이 맞는 캐시 항목만. UserId/클랜 ID 같은 다른 사람의 식별 정보는 넣지 않는다.
function ClanSync.buildClientState(cfg: Config, args: BuildArgs): ClientState
	local ownerOnly = cfg.ChannelManageOwnerOnly ~= false
	local slots: { [string]: SlotInfo } = {}
	local lists: { [string]: { ListEntry } } = {}
	local mine: { [string]: boolean } = {}

	for _, faction in args.Factions do
		local slot = args.Slots[faction]
		if slot ~= nil then
			mine[slot.ClanId] = true
			local entry = args.State.Entries[slot.ClanId]
			local summary = if entry ~= nil and entry.Status == STATUS_LIVE then entry.Summary else nil
			if slot.Verified == true and summary ~= nil then
				local isOwner = summary.OwnerUserId == args.UserId
				local supported = cfg.RadioFactions[faction] == true
				local channels: { { Id: string, Name: string } } = {}
				for _, channel in summary.Channels do
					table.insert(channels, { Id = channel.Id, Name = channel.Name })
				end
				slots[faction] = {
					ClanId = slot.ClanId,
					Verified = true,
					Name = summary.Name,
					MemberCount = summary.MemberCount,
					IsOwner = isOwner,
					ChannelsSupported = supported,
					CanManageChannels = supported and (isOwner or not ownerOnly),
					Channels = channels,
				}
			else
				slots[faction] = { ClanId = slot.ClanId, Verified = false }
			end
		end
	end

	for _, faction in args.Factions do
		local list: { ListEntry } = {}
		for clanId, entry in args.State.Entries do
			local summary = entry.Summary
			if entry.Status == STATUS_LIVE and summary ~= nil and summary.Faction == faction and not mine[clanId] then
				table.insert(list, {
					ClanId = clanId,
					Name = summary.Name,
					MemberCount = summary.MemberCount,
					OnlineCount = args.OnlineCounts[clanId] or 0,
					Full = summary.MemberCount >= cfg.MaxMembers,
				})
			end
		end
		table.sort(list, function(a, b)
			if a.OnlineCount ~= b.OnlineCount then
				return a.OnlineCount > b.OnlineCount
			end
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
		lists[faction] = list
	end

	return { Seq = args.Seq, Slots = slots, Lists = lists }
end

-- 클라이언트가 더 큰 Seq 만 채택하는 병합(ProfileSchema.mergeClientView 와 같은 규약): 형식이 틀리거나 낡으면 current 를 같은 테이블로 반환한다. 채택하면 깊은 복사본.
function ClanSync.mergeClientState(current: ClientState?, incoming: any): ClientState?
	if type(incoming) ~= "table" then
		return current
	end
	local fields = incoming :: { [string]: any }
	local seq = fields.Seq
	if not isFiniteNumber(seq) or type(fields.Slots) ~= "table" or type(fields.Lists) ~= "table" then
		return current
	end
	-- current 의 Seq 가 망가져 있으면(있을 수 없지만) 비교할 수 없으므로 새 값을 받는다.
	if current ~= nil and isFiniteNumber(current.Seq) and not (seq > current.Seq) then
		return current
	end
	return { Seq = seq, Slots = deepCopy(fields.Slots), Lists = deepCopy(fields.Lists) }
end

return ClanSync
