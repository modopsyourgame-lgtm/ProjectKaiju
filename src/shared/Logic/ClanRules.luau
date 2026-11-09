--!strict
-- [순수] 클랜 레코드·이름 선점 레코드의 변경 규칙. 전부 DataStore UpdateAsync 의 "변환 함수 본체"로 쓰인다. 계약: docs/stages/stage-2b.md §3.2 (D-044).
-- require·Roblox 전역 금지. 시각(now)·ID·UserId 는 인자로 받는다. 변환 함수 규칙(D-039)을 지킨다:
--   · yield·오류 없음(외부 입력이 이상하면 거부 코드), 여러 번 불려도 같은 입력 → 같은 결과(부작용 없음), 입력(current)을 변경하지 않는다(새 테이블을 돌려준다).
--   · 반환 (newValue, decision). newValue == nil 이면 "쓰지 않음"(UpdateAsync 취소)이고 decision 이 이유다.
--       decision.Ok == true  and newValue == nil  → 이미 원하는 상태라 쓸 것이 없음(멱등 성공, decision.Changed == false)
--       decision.Ok == false and newValue == nil  → 거부(decision.Code)
--       newValue ~= nil                           → 쓴다(decision.Ok == true, decision.Changed == true, Rev + 1)
--     호출자(ClanOps)는 변환 함수의 "마지막 호출" decision 을 저장해 판정 사유로 쓴다(UpdateAsync 반환값에 의존하지 않음).
--   · current 가 손상된 값이어도 오류를 던지지 않는다: 모양이 틀린 클랜 레코드는 NotFound 로 취급한다(소속의 권위가 깨진 클랜은 없는 것으로 보고 포인터 검증이 지운다).
--     Format 이 CURRENT_FORMAT 보다 크면(더 새로운 서버가 쓴 모양) 덮어쓰지 않고 Code.Unsupported 로 거부한다.
--
-- ■ 레코드 모양(모두 JSON 직렬화 가능)
--   (아래 Format 이 더 큰 레코드는 "모르는 모양" 이므로 변경 거부 = Code.Unsupported)
--   클랜 레코드(키 = 클랜 ID):
--     { Format = 1, Rev = n,
--       Clan = { Id, Faction, Name, NameKey, OwnerUserId = number, CreatedAt = epoch초,
--                Members = { [tostring(UserId)] = { JoinedAt = epoch초 } },
--                Channels = { [채널ID] = { Name, NameKey, CreatedBy = number, CreatedAt } },
--                NextChannelSeq = n(다음에 쓸 번호, 줄지 않는다),
--                Deleted = true?, DeletedAt = epoch초?, DeletedBy = number? } }
--     삭제 표시: Deleted = true 인 레코드를 남긴다(UpdateAsync 로는 키를 지울 수 없고, 다른 서버 캐시가 Rev 증가로 삭제를 알아채며, 이름 선점 인계 판정이 "삭제됨"을 읽는다).
--     삭제 때 Members 를 비우고(= 멤버 0) Channels 는 지운다(Id·Faction·Name·NameKey·OwnerUserId 는 남긴다 — 이름 선점 반납·포인터 검증이 읽는다). 삭제된 레코드는 다시 살아나지 않는다(모든 변경이 NotFound 로 거부).
--   이름 선점 레코드(키 = ClanName.claimKey):
--     { Format = 1, Rev = n, Claim = { ClanId, Faction, NameKey, ClaimedAt = epoch초, ClaimedBy = number }, Released = true? }
--     Released = true 면 아무도 선점하지 않은 상태(삭제된 클랜이 조건부로 반납). 같은 키를 다시 선점할 수 있다.
--
-- ■ 판정 코드(Code): Ok Invalid NotFound Full NotOwner NotMember WrongFaction NameTaken NameUnavailable ChannelsFull ChannelNameTaken ChannelNotFound Unsupported
--   (ClanService 가 더하는 NotLoaded Busy Cooldown AlreadyInClan NotInClan NameFiltered StoreError 와 ClanName 의 Name* 코드까지 합친 전체 목록이 Code 다.)

local ClanRules = {}

ClanRules.CURRENT_FORMAT = 1

-- 전체 코드 표(UI·서비스·스펙이 공유). Strings.Clan.Result 가 이 키 전부 + Throttled 를 덮어야 한다(스펙이 검사).
ClanRules.Code = table.freeze({
	Ok = "Ok",
	Invalid = "Invalid", -- 잘못된 인자(진영·ID·UserId 형식)
	NotLoaded = "NotLoaded", -- 프로필 미로드·이탈 중 (서비스)
	Busy = "Busy", -- 같은 플레이어의 다른 클랜 작업이 진행 중 (서비스)
	Cooldown = "Cooldown", -- CreateCooldown (서비스)
	NotFound = "NotFound", -- 클랜 레코드 없음/삭제됨/손상
	Full = "Full", -- MaxMembers
	NotOwner = "NotOwner", -- 클랜장만 가능
	NotMember = "NotMember", -- 멤버만 가능
	WrongFaction = "WrongFaction", -- 클랜의 진영과 요청 진영이 다름
	AlreadyInClan = "AlreadyInClan", -- 그 진영 슬롯에 이미 클랜이 있음 (ClanOps/서비스)
	NotInClan = "NotInClan", -- 그 진영 슬롯이 비어 있음 (ClanOps/서비스)
	NameTaken = "NameTaken", -- 같은 진영의 같은 정규화 이름을 다른 클랜이 쓰는 중
	NameUnavailable = "NameUnavailable", -- 해시 충돌(같은 키 이름·다른 NameKey)
	NameFiltered = "NameFiltered", -- TextService 필터가 바꿨거나 필터 실패·시간 초과 (ClanOps)
	NameEmpty = "NameEmpty",
	NameTooShort = "NameTooShort",
	NameTooLong = "NameTooLong",
	NameBadChar = "NameBadChar",
	ChannelsFull = "ChannelsFull",
	ChannelNameTaken = "ChannelNameTaken",
	ChannelNotFound = "ChannelNotFound",
	Unsupported = "Unsupported", -- 이 진영은 무전 채널 없음 / 모르는 Format
	StoreError = "StoreError", -- 저장소 오류·시간 초과 (ClanOps)
})

-- 결과 종류(decision.Outcome): 탈퇴 결과 등 호출자가 후속 처리를 고르는 데 쓴다
ClanRules.Outcome = table.freeze({
	Left = "Left", -- 탈퇴해서 클랜이 남음(클랜장이 아니었거나 클랜장이 아니라 그대로)
	Transferred = "Transferred", -- 클랜장이 탈퇴해서 다른 멤버에게 이양됨(decision.NewOwnerUserId)
	Deleted = "Deleted", -- 마지막 멤버의 탈퇴 또는 클랜장 삭제로 클랜이 삭제됨(호출자가 이름 선점을 반납한다)
	NotMember = "NotMember", -- 이미 멤버가 아님(멱등 성공)
	Already = "Already", -- 이미 원하는 상태(가입 중복·삭제 중복·채널 중복)
})

export type Member = { JoinedAt: number }
export type Channel = { Name: string, NameKey: string, CreatedBy: number, CreatedAt: number }
export type Clan = {
	Id: string,
	Faction: string,
	Name: string,
	NameKey: string,
	OwnerUserId: number,
	CreatedAt: number,
	Members: { [string]: Member },
	Channels: { [string]: Channel },
	NextChannelSeq: number,
	Deleted: boolean?,
	DeletedAt: number?,
	DeletedBy: number?,
}
export type Record = { Format: number, Rev: number, Clan: Clan }
export type NameClaim = { ClanId: string, Faction: string, NameKey: string, ClaimedAt: number, ClaimedBy: number }
export type ClaimRecord = { Format: number, Rev: number, Claim: NameClaim, Released: boolean? }

export type Decision = {
	Ok: boolean,
	Code: string,
	Changed: boolean, -- true 면 새 값을 쓴다
	Outcome: string?, -- ClanRules.Outcome
	NewOwnerUserId: number?, -- Outcome == Transferred
	ChannelId: string?, -- addChannel 이 만든(또는 이미 있던) 채널 ID
	HolderClanId: string?, -- claimName 이 NameTaken 일 때 선점한 클랜 ID(호출자가 그 레코드를 읽어 낡은 선점인지 판단)
	HolderClaimedAt: number?,
}

-- cfg = Config.Clan(필요한 키: MaxMembers, MaxChannels, RadioFactions, ChannelManageOwnerOnly, ChannelIdPrefix)
export type Config = {
	MaxMembers: number,
	MaxChannels: number,
	RadioFactions: { [string]: boolean },
	ChannelManageOwnerOnly: boolean,
	ChannelIdPrefix: string,
}

----------------------------------------------------------------------
-- 내부 도우미
----------------------------------------------------------------------

-- UserId 는 tostring 으로 키를 만든다(1e15 이상이면 지수 표기가 되어 키가 흔들리므로 그 이상은 잘못된 값으로 본다. Roblox UserId 는 그보다 훨씬 작다).
local MAX_ABS_USER_ID = 1e15
-- 최악 크기 추정용: DataStore 키 길이 한도(Roblox 고정 50)와 숫자 하나를 JSON 으로 쓸 때의 최대 글자 수
local KEY_MAX_BYTES = 50
local NUMBER_MAX_BYTES = 24
local CHANNEL_ID_DIGITS = 10 -- ClanName.isChannelId 가 받는 채널 번호 최대 자리 수(길이 16 - 접두어)에 맞춘 여유
local JSON_STRING_ESCAPE_FACTOR = 6 -- 글자 하나가 \uXXXX 로 쓰여도 안 모자라게

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isWholeNumber(value: any): boolean
	return isFiniteNumber(value) and value == math.floor(value)
end

local function isUserId(value: any): boolean
	return isWholeNumber(value) and math.abs(value) < MAX_ABS_USER_ID
end

local function isNonEmptyString(value: any): boolean
	return type(value) == "string" and value ~= ""
end

local function userKey(userId: number): string
	return tostring(userId)
end

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy: { [any]: any } = {}
	for k, v in value do
		copy[k] = deepCopy(v)
	end
	return copy
end

-- 결과(decision) 만들기
local function accept(outcome: string?, changed: boolean): Decision
	return { Ok = true, Code = ClanRules.Code.Ok, Changed = changed, Outcome = outcome }
end

local function reject(code: string): Decision
	return { Ok = false, Code = code, Changed = false }
end

-- 클랜 레코드의 모양 검사. 반환: 상태("Live" | "Deleted" | "Missing" | "Malformed" | "Future")
local function inspect(current: any): string
	if current == nil then
		return "Missing"
	end
	if type(current) ~= "table" then
		return "Malformed"
	end
	if isWholeNumber(current.Format) and current.Format > ClanRules.CURRENT_FORMAT then
		return "Future"
	end
	if current.Format ~= ClanRules.CURRENT_FORMAT or not isWholeNumber(current.Rev) or current.Rev < 0 then
		return "Malformed"
	end
	local clan = current.Clan
	if type(clan) ~= "table" then
		return "Malformed"
	end
	if
		not isNonEmptyString(clan.Id)
		or not isNonEmptyString(clan.Faction)
		or type(clan.Name) ~= "string"
		or type(clan.NameKey) ~= "string"
		or not isUserId(clan.OwnerUserId)
		or not isFiniteNumber(clan.CreatedAt)
		or type(clan.Members) ~= "table"
		or type(clan.Channels) ~= "table"
		or not isWholeNumber(clan.NextChannelSeq)
		or clan.NextChannelSeq < 1
	then
		return "Malformed"
	end
	for key, member in clan.Members do
		if
			type(key) ~= "string"
			or tostring(tonumber(key)) ~= key
			or type(member) ~= "table"
			or not isFiniteNumber(member.JoinedAt)
		then
			return "Malformed"
		end
	end
	for id, channel in clan.Channels do
		if
			type(id) ~= "string"
			or type(channel) ~= "table"
			or type(channel.Name) ~= "string"
			or type(channel.NameKey) ~= "string"
			or not isUserId(channel.CreatedBy)
			or not isFiniteNumber(channel.CreatedAt)
		then
			return "Malformed"
		end
	end
	if clan.Deleted ~= nil and type(clan.Deleted) ~= "boolean" then
		return "Malformed"
	end
	if clan.Deleted == true then
		return "Deleted"
	end
	return "Live"
end

-- 변경을 거부해야 하는 레코드 상태를 코드로: Live 가 아니면 (코드). 모르는 Format 은 Unsupported, 그 밖은 NotFound.
local function notLiveCode(state: string): string
	if state == "Future" then
		return ClanRules.Code.Unsupported
	end
	return ClanRules.Code.NotFound
end

-- 새 Rev 로 복사본을 만든다(입력은 건드리지 않는다)
local function bumped(current: Record): Record
	local copy: Record = deepCopy(current)
	copy.Rev = current.Rev + 1
	return copy
end

local function markDeleted(record: Record, userId: number, now: number)
	local clan = record.Clan
	clan.Deleted = true
	clan.DeletedAt = now
	clan.DeletedBy = userId
	clan.Members = {}
	clan.Channels = {}
end

-- 채널 ID 의 숫자(생성 순) — 접두어 뒤가 숫자가 아니면 nil
local function channelNumber(cfg: Config, id: string): number?
	if string.sub(id, 1, #cfg.ChannelIdPrefix) ~= cfg.ChannelIdPrefix then
		return nil
	end
	return tonumber(string.sub(id, #cfg.ChannelIdPrefix + 1))
end

----------------------------------------------------------------------
-- 읽기 도우미(입력 변경 없음)
----------------------------------------------------------------------

-- 레코드가 올바른 모양이면 true(살아 있는 클랜). nil·손상·삭제됨·모르는 Format 은 false. 반환 두 번째 값은 이유("Missing" | "Malformed" | "Deleted" | "Future").
function ClanRules.isLive(current: any): (boolean, string?)
	local state = inspect(current)
	if state == "Live" then
		return true, nil
	end
	return false, state
end

function ClanRules.memberCount(clan: Clan): number
	local count = 0
	for _ in clan.Members do
		count += 1
	end
	return count
end

function ClanRules.isMember(clan: Clan, userId: number): boolean
	return clan.Members[userKey(userId)] ~= nil
end

-- 채널을 ID 의 숫자 순(생성 순)으로 정렬한 목록 { { Id, Name, CreatedBy } }
function ClanRules.listChannels(cfg: Config, clan: Clan): { { Id: string, Name: string, CreatedBy: number } }
	local list: { { Id: string, Name: string, CreatedBy: number } } = {}
	for id, channel in clan.Channels do
		table.insert(list, { Id = id, Name = channel.Name, CreatedBy = channel.CreatedBy })
	end
	table.sort(list, function(a, b)
		local na, nb = channelNumber(cfg, a.Id), channelNumber(cfg, b.Id)
		if na ~= nil and nb ~= nil and na ~= nb then
			return na < nb
		end
		if (na == nil) ~= (nb == nil) then
			return na ~= nil -- 번호가 있는 쪽이 앞
		end
		return a.Id < b.Id
	end)
	return list
end

-- 클랜장이 떠날 때의 후계자: 남은 멤버 중 가장 먼저 가입(JoinedAt 최소), 동률이면 UserId 작은 쪽. excludeUserId 는 후보에서 뺀다. 후보가 없으면 nil.
function ClanRules.pickSuccessor(clan: Clan, excludeUserId: number): number?
	local best: number? = nil
	local bestJoined = 0
	for key, member in clan.Members do
		local userId = tonumber(key)
		if userId ~= nil and userId ~= excludeUserId then
			if best == nil or member.JoinedAt < bestJoined or (member.JoinedAt == bestJoined and userId < best) then
				best = userId
				bestJoined = member.JoinedAt
			end
		end
	end
	return best
end

-- 레코드를 클라이언트·캐시용 요약으로(ClanSync/ClanService 가 쓴다): { Id, Faction, Name, OwnerUserId, MemberCount, Members = {[문자열 UserId] = true}, Channels = 정렬된 목록, Rev }
export type Summary = {
	Id: string,
	Faction: string,
	Name: string,
	OwnerUserId: number,
	MemberCount: number,
	Members: { [string]: boolean },
	Channels: { { Id: string, Name: string, CreatedBy: number } },
	Rev: number,
}
function ClanRules.summarize(cfg: Config, record: Record): Summary
	local clan = record.Clan
	local members: { [string]: boolean } = {}
	local count = 0
	for key in clan.Members do
		members[key] = true
		count += 1
	end
	return {
		Id = clan.Id,
		Faction = clan.Faction,
		Name = clan.Name,
		OwnerUserId = clan.OwnerUserId,
		MemberCount = count,
		Members = members,
		Channels = ClanRules.listChannels(cfg, clan),
		Rev = record.Rev,
	}
end

-- 값 하나를 JSON 으로 썼을 때의 크기를 실제보다 작지 않게 추정한다(문자열은 글자마다 이스케이프 최대치, 숫자는 최대 글자 수)
local function jsonSize(value: any): number
	local kind = type(value)
	if kind == "string" then
		return #value * JSON_STRING_ESCAPE_FACTOR + 2
	elseif kind == "number" then
		return NUMBER_MAX_BYTES
	elseif kind == "boolean" then
		return 5
	elseif kind == "table" then
		local total = 2 -- 괄호
		local count = 0
		for key, item in value do
			count += 1
			total += jsonSize(tostring(key)) + 1 + jsonSize(item) -- "키": 값
		end
		return total + math.max(0, count - 1) -- 쉼표
	end
	return 0
end

-- 레코드 하나의 최악 추정 크기(바이트, 실제보다 작게 잡지 않음) — 관계 검사(Config.Clan.MaxRecordBytes)용: MaxMembers 명 + MaxChannels 개 + 가장 긴 이름
function ClanRules.worstCaseSize(cfg: Config, maxNameBytes: number): number
	local longName = string.rep("x", maxNameBytes)
	local members: { [string]: Member } = {}
	for i = 1, cfg.MaxMembers do
		members[string.rep("9", NUMBER_MAX_BYTES - 4) .. tostring(i)] = { JoinedAt = 0 } -- 키는 UserId 문자열(최대 길이)
	end
	local channels: { [string]: Channel } = {}
	for i = 1, cfg.MaxChannels do
		channels[cfg.ChannelIdPrefix .. string.rep("9", CHANNEL_ID_DIGITS - #tostring(i)) .. tostring(i)] =
			{ Name = longName, NameKey = longName, CreatedBy = 0, CreatedAt = 0 }
	end
	-- 삭제 필드까지 모두 채운 최악 모양(삭제되면 Members·Channels 는 비므로 더 크게 잡는 쪽이 안전)
	local record = {
		Format = 0,
		Rev = 0,
		Clan = {
			Id = string.rep("x", KEY_MAX_BYTES),
			Faction = longName,
			Name = longName,
			NameKey = longName,
			OwnerUserId = 0,
			CreatedAt = 0,
			Members = members,
			Channels = channels,
			NextChannelSeq = 0,
			Deleted = true,
			DeletedAt = 0,
			DeletedBy = 0,
		},
	}
	return jsonSize(record)
end

----------------------------------------------------------------------
-- 클랜 레코드 변경(변환 함수 본체)
----------------------------------------------------------------------

export type CreateArgs = {
	ClanId: string,
	Faction: string,
	Name: string,
	NameKey: string,
	OwnerUserId: number,
	Now: number,
}
-- current 가 nil 이어야 만든다(Rev 1, 멤버 = 만든 사람 하나, 채널 없음, NextChannelSeq 1). 응답 유실 후 재시도: current 가 같은 ClanId·같은 OwnerUserId 의 살아 있는 레코드면
-- Ok(Changed false, Outcome Already). 그 밖에 이미 값이 있으면(GUID 충돌) StoreError 가 아니라 Code.Invalid(호출자가 새 ID 로 다시 시도하지 않고 실패 처리 — 사실상 불가능).
function ClanRules.create(_cfg: Config, current: any, args: CreateArgs): (Record?, Decision)
	if
		not isNonEmptyString(args.ClanId)
		or not isNonEmptyString(args.Faction)
		or type(args.Name) ~= "string"
		or type(args.NameKey) ~= "string"
		or not isUserId(args.OwnerUserId)
		or not isFiniteNumber(args.Now)
	then
		return nil, reject(ClanRules.Code.Invalid)
	end
	if current == nil then
		local record: Record = {
			Format = ClanRules.CURRENT_FORMAT,
			Rev = 1,
			Clan = {
				Id = args.ClanId,
				Faction = args.Faction,
				Name = args.Name,
				NameKey = args.NameKey,
				OwnerUserId = args.OwnerUserId,
				CreatedAt = args.Now,
				Members = { [userKey(args.OwnerUserId)] = { JoinedAt = args.Now } },
				Channels = {},
				NextChannelSeq = 1,
			},
		}
		return record, accept(nil, true)
	end
	if
		inspect(current) == "Live"
		and current.Clan.Id == args.ClanId
		and current.Clan.OwnerUserId == args.OwnerUserId
	then
		return nil, accept(ClanRules.Outcome.Already, false)
	end
	return nil, reject(ClanRules.Code.Invalid)
end

export type JoinArgs = { UserId: number, Faction: string, Now: number }
-- 검사 순서: 레코드 없음/삭제/손상 → NotFound · 진영 불일치 → WrongFaction · 이미 멤버 → Ok(Already, 쓰지 않음) · 멤버 수 ≥ cfg.MaxMembers → Full · 가입(JoinedAt = Now).
function ClanRules.join(cfg: Config, current: any, args: JoinArgs): (Record?, Decision)
	if not isUserId(args.UserId) or not isNonEmptyString(args.Faction) or not isFiniteNumber(args.Now) then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local state = inspect(current)
	if state ~= "Live" then
		return nil, reject(notLiveCode(state))
	end
	local clan = current.Clan :: Clan
	if clan.Faction ~= args.Faction then
		return nil, reject(ClanRules.Code.WrongFaction)
	end
	if ClanRules.isMember(clan, args.UserId) then
		return nil, accept(ClanRules.Outcome.Already, false)
	end
	if ClanRules.memberCount(clan) >= cfg.MaxMembers then
		return nil, reject(ClanRules.Code.Full)
	end
	local record = bumped(current)
	record.Clan.Members[userKey(args.UserId)] = { JoinedAt = args.Now }
	return record, accept(nil, true)
end

export type LeaveArgs = { UserId: number, Now: number }
-- 레코드 없음/삭제/손상 → Ok(Outcome NotMember, 쓰지 않음: 목표 상태 달성) · 멤버가 아님 → Ok(NotMember) ·
-- 멤버: 제거. 남은 멤버가 없으면 클랜 삭제(Outcome Deleted, DeletedAt/DeletedBy = UserId, Members 비움, Channels 지움).
-- 클랜장이 떠나고 멤버가 남으면 pickSuccessor 에게 이양(Outcome Transferred, NewOwnerUserId). 그 외 Left.
function ClanRules.leave(_cfg: Config, current: any, args: LeaveArgs): (Record?, Decision)
	if not isUserId(args.UserId) or not isFiniteNumber(args.Now) then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local state = inspect(current)
	if state == "Future" then
		return nil, reject(ClanRules.Code.Unsupported)
	end
	if state ~= "Live" or not ClanRules.isMember(current.Clan, args.UserId) then
		return nil, accept(ClanRules.Outcome.NotMember, false)
	end
	local record = bumped(current)
	local clan = record.Clan
	clan.Members[userKey(args.UserId)] = nil
	if ClanRules.memberCount(clan) == 0 then
		markDeleted(record, args.UserId, args.Now)
		return record, accept(ClanRules.Outcome.Deleted, true)
	end
	if clan.OwnerUserId == args.UserId then
		local successor = ClanRules.pickSuccessor(clan, args.UserId)
		if successor == nil then
			error("ClanRules.leave: 멤버가 남았는데 후계자가 없다") -- 불변식 위반(멤버 키가 숫자가 아님은 isLive 가 아니라 여기서만 드러난다)
		end
		clan.OwnerUserId = successor
		local decision = accept(ClanRules.Outcome.Transferred, true)
		decision.NewOwnerUserId = successor
		return record, decision
	end
	return record, accept(ClanRules.Outcome.Left, true)
end

export type DeleteArgs = { UserId: number, Now: number }
-- 레코드 없음/손상 → NotFound · 이미 삭제됨: DeletedBy == UserId 면 Ok(Already, 쓰지 않음 — 응답 유실 재시도), 아니면 NotFound ·
-- 클랜장이 아니면 NotOwner(서버가 레코드의 OwnerUserId 와 대조) · 삭제(Outcome Deleted).
function ClanRules.delete(_cfg: Config, current: any, args: DeleteArgs): (Record?, Decision)
	if not isUserId(args.UserId) or not isFiniteNumber(args.Now) then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local state = inspect(current)
	if state == "Deleted" then
		if current.Clan.DeletedBy == args.UserId then
			return nil, accept(ClanRules.Outcome.Already, false)
		end
		return nil, reject(ClanRules.Code.NotFound)
	end
	if state ~= "Live" then
		return nil, reject(notLiveCode(state))
	end
	if current.Clan.OwnerUserId ~= args.UserId then
		return nil, reject(ClanRules.Code.NotOwner)
	end
	local record = bumped(current)
	markDeleted(record, args.UserId, args.Now)
	return record, accept(ClanRules.Outcome.Deleted, true)
end

export type TransferArgs = { UserId: number, NewOwnerUserId: number }
-- 클랜장이 다른 멤버에게 이양(이번 단계는 UI·리모트 없음 — 규칙과 시험만 있다). NotFound · NotOwner · 새 클랜장이 멤버가 아니면 NotMember · 이미 그 사람이 클랜장이면 Ok(Already).
function ClanRules.transferOwner(_cfg: Config, current: any, args: TransferArgs): (Record?, Decision)
	if not isUserId(args.UserId) or not isUserId(args.NewOwnerUserId) then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local state = inspect(current)
	if state ~= "Live" then
		return nil, reject(notLiveCode(state))
	end
	local clan = current.Clan :: Clan
	if clan.OwnerUserId ~= args.UserId then
		return nil, reject(ClanRules.Code.NotOwner)
	end
	if not ClanRules.isMember(clan, args.NewOwnerUserId) then
		return nil, reject(ClanRules.Code.NotMember)
	end
	if clan.OwnerUserId == args.NewOwnerUserId then
		return nil, accept(ClanRules.Outcome.Already, false)
	end
	local record = bumped(current)
	record.Clan.OwnerUserId = args.NewOwnerUserId
	return record, accept(nil, true)
end

-- 채널 변경 공통 검사(NotFound → Unsupported → NotMember → NotOwner). 통과하면 nil, 아니면 거부 decision
local function checkChannelAccess(cfg: Config, current: any, userId: number): Decision?
	local state = inspect(current)
	if state ~= "Live" then
		return reject(notLiveCode(state))
	end
	local clan = current.Clan :: Clan
	if cfg.RadioFactions[clan.Faction] ~= true then
		return reject(ClanRules.Code.Unsupported)
	end
	if not ClanRules.isMember(clan, userId) then
		return reject(ClanRules.Code.NotMember)
	end
	if cfg.ChannelManageOwnerOnly and clan.OwnerUserId ~= userId then
		return reject(ClanRules.Code.NotOwner)
	end
	return nil
end

export type AddChannelArgs = { UserId: number, Name: string, NameKey: string, Now: number }
-- 검사 순서: NotFound · cfg.RadioFactions[Faction] 아니면 Unsupported · 멤버가 아니면 NotMember · cfg.ChannelManageOwnerOnly 이고 클랜장이 아니면 NotOwner ·
-- 같은 NameKey 의 채널이 있으면 그 채널이 같은 CreatedBy 의 것이면 Ok(Already, ChannelId 돌려줌, 쓰지 않음)/아니면 ChannelNameTaken · 채널 수 ≥ cfg.MaxChannels → ChannelsFull ·
-- 추가: 채널 ID = cfg.ChannelIdPrefix .. NextChannelSeq, NextChannelSeq + 1.
function ClanRules.addChannel(cfg: Config, current: any, args: AddChannelArgs): (Record?, Decision)
	if
		not isUserId(args.UserId)
		or not isNonEmptyString(args.Name)
		or not isNonEmptyString(args.NameKey)
		or not isFiniteNumber(args.Now)
	then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local denied = checkChannelAccess(cfg, current, args.UserId)
	if denied ~= nil then
		return nil, denied
	end
	local clan = current.Clan :: Clan
	local count = 0
	for id, channel in clan.Channels do
		count += 1
		if channel.NameKey == args.NameKey then
			if channel.CreatedBy == args.UserId then
				local decision = accept(ClanRules.Outcome.Already, false)
				decision.ChannelId = id
				return nil, decision
			end
			return nil, reject(ClanRules.Code.ChannelNameTaken)
		end
	end
	if count >= cfg.MaxChannels then
		return nil, reject(ClanRules.Code.ChannelsFull)
	end
	local record = bumped(current)
	local newClan = record.Clan
	local seq = newClan.NextChannelSeq
	local id = cfg.ChannelIdPrefix .. string.format("%d", seq)
	while newClan.Channels[id] ~= nil do -- 손상으로 카운터가 뒤처졌어도 기존 채널을 덮어쓰지 않는다
		seq += 1
		id = cfg.ChannelIdPrefix .. string.format("%d", seq)
	end
	newClan.Channels[id] = { Name = args.Name, NameKey = args.NameKey, CreatedBy = args.UserId, CreatedAt = args.Now }
	newClan.NextChannelSeq = seq + 1
	local decision = accept(nil, true)
	decision.ChannelId = id
	return record, decision
end

export type RemoveChannelArgs = { UserId: number, ChannelId: string }
-- NotFound · Unsupported · 멤버가 아니면 NotMember · ChannelManageOwnerOnly 이고 클랜장이 아니면 NotOwner · 채널이 없으면 Ok(Already, 쓰지 않음) · 삭제(NextChannelSeq 는 그대로).
function ClanRules.removeChannel(cfg: Config, current: any, args: RemoveChannelArgs): (Record?, Decision)
	if not isUserId(args.UserId) or not isNonEmptyString(args.ChannelId) then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local denied = checkChannelAccess(cfg, current, args.UserId)
	if denied ~= nil then
		return nil, denied
	end
	if current.Clan.Channels[args.ChannelId] == nil then
		local decision = accept(ClanRules.Outcome.Already, false)
		decision.ChannelId = args.ChannelId
		return nil, decision
	end
	local record = bumped(current)
	record.Clan.Channels[args.ChannelId] = nil
	local decision = accept(nil, true)
	decision.ChannelId = args.ChannelId
	return record, decision
end

----------------------------------------------------------------------
-- 이름 선점 레코드 변경(변환 함수 본체)
----------------------------------------------------------------------

export type ClaimArgs = {
	ClanId: string,
	Faction: string,
	NameKey: string,
	ClaimedBy: number,
	Now: number,
	TakeoverFrom: string?, -- 낡은 선점 인계: current.Claim.ClanId 가 정확히 이 값일 때만 인계한다(그사이 다른 클랜이 선점했다면 가로채지 않는다)
}

-- 선점 레코드 모양 검사. 반환: "Missing" | "Malformed" | "Future" | "Released" | "Held"
local function inspectClaim(current: any): string
	if current == nil then
		return "Missing"
	end
	if type(current) ~= "table" then
		return "Malformed"
	end
	if isWholeNumber(current.Format) and current.Format > ClanRules.CURRENT_FORMAT then
		return "Future"
	end
	if current.Format ~= ClanRules.CURRENT_FORMAT or not isWholeNumber(current.Rev) or current.Rev < 0 then
		return "Malformed"
	end
	local claim = current.Claim
	if
		type(claim) ~= "table"
		or not isNonEmptyString(claim.ClanId)
		or not isNonEmptyString(claim.Faction)
		or type(claim.NameKey) ~= "string"
		or not isFiniteNumber(claim.ClaimedAt)
		or not isUserId(claim.ClaimedBy)
	then
		return "Malformed"
	end
	if current.Released ~= nil and type(current.Released) ~= "boolean" then
		return "Malformed"
	end
	if current.Released == true then
		return "Released"
	end
	return "Held"
end

local function newClaim(args: ClaimArgs, rev: number): ClaimRecord
	return {
		Format = ClanRules.CURRENT_FORMAT,
		Rev = rev,
		Claim = {
			ClanId = args.ClanId,
			Faction = args.Faction,
			NameKey = args.NameKey,
			ClaimedAt = args.Now,
			ClaimedBy = args.ClaimedBy,
		},
	}
end

-- current == nil 또는 Released → 선점(Rev + 1, ClaimedAt = Now). 같은 ClanId 가 이미 선점 → Ok(Already, 쓰지 않음).
-- 다른 클랜이 선점: Claim.NameKey ~= args.NameKey → NameUnavailable(해시 충돌) · TakeoverFrom == Claim.ClanId → 인계(덮어씀) ·
-- 그 외 NameTaken(decision.HolderClanId / HolderClaimedAt 를 채워 호출자가 낡은 선점인지 판단하게 한다).
-- 손상된 current(모양이 틀림)는 NameUnavailable(덮어쓰지 않는다 — 사람이 보기 전에는 지우지 않음).
function ClanRules.claimName(_cfg: Config, current: any, args: ClaimArgs): (ClaimRecord?, Decision)
	if
		not isNonEmptyString(args.ClanId)
		or not isNonEmptyString(args.Faction)
		or not isNonEmptyString(args.NameKey)
		or not isUserId(args.ClaimedBy)
		or not isFiniteNumber(args.Now)
		or (args.TakeoverFrom ~= nil and type(args.TakeoverFrom) ~= "string")
	then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local state = inspectClaim(current)
	if state == "Missing" then
		return newClaim(args, 1), accept(nil, true)
	end
	if state == "Future" then
		return nil, reject(ClanRules.Code.Unsupported)
	end
	if state == "Malformed" then
		return nil, reject(ClanRules.Code.NameUnavailable)
	end
	if state == "Released" then
		return newClaim(args, current.Rev + 1), accept(nil, true)
	end
	local claim = current.Claim :: NameClaim
	if claim.ClanId == args.ClanId then
		return nil, accept(ClanRules.Outcome.Already, false)
	end
	if claim.NameKey ~= args.NameKey then
		return nil, reject(ClanRules.Code.NameUnavailable)
	end
	if args.TakeoverFrom ~= nil and args.TakeoverFrom == claim.ClanId then
		return newClaim(args, current.Rev + 1), accept(nil, true)
	end
	local decision = reject(ClanRules.Code.NameTaken)
	decision.HolderClanId = claim.ClanId
	decision.HolderClaimedAt = claim.ClaimedAt
	return nil, decision
end

export type ReleaseArgs = { ClanId: string }
-- 조건부 반납: current.Claim.ClanId == ClanId 이고 Released 가 아닐 때만 Released = true(Rev + 1). 남의 선점·없음·이미 반납은 Ok(쓰지 않음).
function ClanRules.releaseName(_cfg: Config, current: any, args: ReleaseArgs): (ClaimRecord?, Decision)
	if not isNonEmptyString(args.ClanId) then
		return nil, reject(ClanRules.Code.Invalid)
	end
	local state = inspectClaim(current)
	if state == "Future" then
		return nil, reject(ClanRules.Code.Unsupported)
	end
	if state ~= "Held" or current.Claim.ClanId ~= args.ClanId then
		return nil, accept(nil, false)
	end
	local record: ClaimRecord = deepCopy(current)
	record.Rev = current.Rev + 1
	record.Released = true
	return record, accept(nil, true)
end

-- 낡은 선점 판정(순수): 선점한 클랜의 레코드 상태(holderState: "Live" | "Deleted" | "Missing" | "Unknown")와 선점 시각으로 인계 가능한가.
--   Deleted → true / Missing 이고 now - claimedAt > graceSeconds → true / 그 밖(Live, Unknown(읽기 실패), Missing 이지만 유예 안) → false
function ClanRules.isStaleClaim(holderState: string, claimedAt: number, now: number, graceSeconds: number): boolean
	if holderState == "Deleted" then
		return true
	end
	if holderState == "Missing" then
		return now - claimedAt > graceSeconds
	end
	return false
end

return ClanRules
