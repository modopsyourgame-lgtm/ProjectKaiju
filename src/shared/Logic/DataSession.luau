--!strict
-- [순수] 플레이어 한 명의 "저장 세션" 규칙: 세션 잠금 획득(불러오기), 주기 저장(잠금 갱신), 해제 저장, 일시 오류 재시도, 실패 상태의 저장 금지.
-- Roblox 없이 시험하려고 저장소 어댑터·시계·sleep·난수·Config·스키마를 전부 인자로 받는다(D-003). 계약: docs/stages/stage-2a.md §3.3.
--
-- ■ 저장 레코드(봉투, DataStore 키 하나의 값)
--     { Format = 1, Rev = 정수, Profile = <프로필>, Lock = { JobId, SessionId, RefreshedAt(epoch 초) } | nil, SavedAt = epoch 초, ...알 수 없는 필드 }
--   · Lock.SessionId = 이 세션의 GUID(같은 서버에서 같은 플레이어가 재접속해도 세션이 다르다). JobId 는 어느 서버인지 알려 주는 정보다.
--   · Rev = 쓰기마다 1 증가. 세션은 자신이 마지막으로 쓴 Rev 를 기억하고, 저장할 때 현재 Rev 가 그 값과 같을 때만 쓴다(낡은 서버의 덮어쓰기 방지).
--   · 알 수 없는 봉투 필드는 저장할 때 그대로 옮긴다(더 새로운 서버가 덧붙인 필드를 지우지 않는다). Format 이 더 큰 값이면 그 값도 그대로 둔다(다운그레이드 금지).
--   · Format 이 없는 값: 테이블이면 "옛 프로필 자체"로 보고 Profile 로 감싼다(sanitize 가 마이그레이션). 테이블이 아니면(손상) sanitize(raw) 가 Recovered 에 보존한다.
--
-- ■ 변환 함수 규칙(UpdateAsync): yield·오류를 내지 않는다. 여러 번 불려도 부작용이 없다(결정은 호출마다 새로 계산하고, 마지막 호출의 결과만 쓴다).
--   nil 을 돌려주면 쓰기 취소다. 변환 함수는 현재 값을 변경하지 않는다(항상 새 테이블).
--
-- ■ 세션 상태: Idle → Loading → Loaded → (Releasing → Released) / Failed(불러오기 실패·취소) / LockLost(저장 중 내 잠금을 잃음, 이후 쓰기 금지)
--   Failed·LockLost·Released 상태에서는 어떤 쓰기도 하지 않는다(기존 데이터를 기본값으로 덮어쓰지 않는다, D-031). 예외: abandon(아래).
--
-- ■ 구현 메모(계약에 없는 세부 결정)
--   · 응답 유실(호출 안): 저장·해제를 재시도할 때 "이전 시도가 실제로는 써졌다"(현재 Rev == 이번 호출이 쓰려던 Rev 이고 잠금이 내 것/해제면 없음)를 알아보고
--     성공으로 친다(그렇지 않으면 내 쓰기를 보고 LockLost 로 오판해서 플레이어를 Kick 한다). 불러오기는 decideLoad 가 내 잠금을 알아본다.
--   · 응답 유실(호출 사이): 재시도가 모두 실패해도 마지막 시도가 실제로는 써졌을 수 있다. 다음 save/release 는 아직 쓰기를 보내지 않은 상태에서
--     현재 Rev == 내 Rev + 1 이고 잠금이 내 것(release 는 잠금 없음도)이면 내 미확인 쓰기로 보고 그 Rev 를 이어받아(ExpectedRev 갱신) 이번 스냅샷을 쓴다.
--     이미 쓴 것을 LockLost 로 오판하지 않는다. 쓰지 못하고 끝나도 이어받은 Rev 는 기억한다(다음 호출이 다시 알아보지 않아도 된다).
--   · release 와 진행 중인 저장: release 는 저장의 재시도 루프에 중단을 알리고(저장은 BusyPollInterval 안에 "Superseded" 로 끝난다) 진행 중인
--     요청 하나가 끝나길 기다린 뒤(최대 ReleaseBusyWait) 자기 스냅샷으로 쓴다. 재시도 백오프(최대 수십 초)를 기다리다 포기해 마지막 변경을 잃지 않는다.
--   · 불러오기가 Cancelled 로 끝났고 그 전에 쓰기를 시도했거나 성공했다면(잠금을 얻었을 수 있다) decideUnlock 으로 잠금만 푼다.
--   · release 가 TooLarge/Invalid 로 프로필 쓰기를 거부하면 프로필은 쓰지 않고(저장소에는 마지막 성공 저장이 남는다) 잠금만 푼다(decideUnlock).
--     결과는 Ok=false·Code=TooLarge/Invalid 그대로다(호출자는 로그만 남기면 된다). 잠금 해제에 실패하면 상태는 Releasing 으로 남아 다시 release 할 수 있다.
--   · abandon 은 상태가 Failed 일 때만 쓴다(Loaded·Releasing 에서는 NotLoaded 로 거부, 나머지는 할 일 없음).
--   · 마지막 쓰기 시각(getLastWriteAt)은 쓰기 호출이 끝난 뒤의 Now() 값이다.

local DataSession = {}

DataSession.FORMAT = 1 -- 봉투 형식 버전(프로필 스키마 버전 ProfileSchema.CURRENT_VERSION 과 별개)

-- 오류 문구 규격(Roblox 오류 코드 범위). 게임플레이 수치가 아니라 DataStore 오류 코드표다.
local CODE_API_DISABLED = 403
local CODE_FATAL_FIRST, CODE_FATAL_LAST = 101, 107
local CODE_THROTTLE_FIRST, CODE_THROTTLE_LAST = 301, 306
local BACKOFF_BASE = 2 -- 지수 백오프의 밑

export type Lock = { JobId: string, SessionId: string, RefreshedAt: number }
export type Record = { Format: number, Rev: number, Profile: any, Lock: Lock?, SavedAt: number }

-- 저장소 어댑터(Logic/DataStoreAdapter.wrap 이 만든다). 모든 호출은 yield 할 수 있고 오류를 던지지 않는다: (ok, 값 또는 오류).
export type UpdateResult = {
	Written: boolean, -- 변환 함수의 마지막 호출이 nil 이 아닌 값을 돌려줬고 쓰기가 성공했는가
	Value: any?, -- 변환 함수의 마지막 호출이 돌려준 값(쓰지 않았으면 nil). UpdateAsync 의 반환값이 아니라 변환 함수가 직접 기록한 것이다(D-039)
}
export type Adapter = {
	update: (key: string, transform: (current: any?) -> any?, userIds: { number }) -> (boolean, any), -- 성공이면 (true, UpdateResult)
	get: (key: string) -> (boolean, any), -- 성공이면 (true, 값 또는 nil)
}

export type Deps = {
	Config: any, -- Config.Data 섹션
	Adapter: Adapter,
	Schema: any, -- Logic/ProfileSchema (순수 모듈끼리 require 할 수 없어 주입한다)
	Key: string, -- 저장소 키
	UserIds: { number }, -- 저장에 붙이는 UserIds 메타데이터(삭제 요청 대응)
	JobId: string, -- 서버 식별자
	SessionId: string, -- 이 세션의 고유 ID(GUID)
	MaxBalance: number, -- Config.Points.MaxBalance (sanitize 옵션)
	Now: () -> number, -- epoch 초(서버 간 비교 가능한 시계)
	Sleep: (seconds: number) -> (), -- yield 하며 기다린다
	Random: () -> number, -- [0, 1)
	ShouldCancel: (() -> boolean)?, -- true 면 불러오기를 중단한다(플레이어가 로딩 중에 나감). 각 시도 전·sleep 뒤에 확인
	Log: ((level: string, message: string) -> ())?, -- level = "Debug"|"Info"|"Warn"|"Error"
}

export type State = "Idle" | "Loading" | "Loaded" | "Failed" | "LockLost" | "Releasing" | "Released"
export type ErrorKind = "Throttle" | "Transient" | "Fatal" | "ApiDisabled"

export type LoadResult = {
	Ok: boolean,
	Code: string, -- "Ok" | "Locked"(대기 한도까지 다른 서버의 신선한 잠금) | "StoreError"(재시도 소진) | "ApiDisabled" | "Fatal" | "Cancelled"
	Message: string?, -- 마지막 오류 문구(로그용)
	Profile: any?, -- 성공이면 sanitize 된 Profile(세션이 쓰는 원본이 아니라 호출자가 가져가는 사본)
	WasNew: boolean, -- 저장된 데이터가 없어 새로 만들었는가
	Stole: boolean, -- 오래된 잠금을 탈취했는가
	Report: any?, -- ProfileSchema.Report
	Attempts: number, -- 저장소 호출 횟수(재시도 포함)
	WaitedSeconds: number, -- 불러오기에 걸린 시간(Now 기준)
}

export type SaveResult = {
	Ok: boolean,
	Code: string, -- "Ok" | "LockLost" | "NotLoaded"(Loaded 가 아니라서 쓰지 않음) | "Busy"(다른 저장 진행 중) | "TooLarge" | "Invalid"(직렬화 불가) | "StoreError" | "ApiDisabled" | "Fatal" | "Timeout"(release Deadline 초과) | "Superseded"(release 가 끼어들어 save 재시도를 멈춤 — 최신 스냅샷은 release 가 쓴다)
	Message: string?,
	Attempts: number,
	Skipped: boolean, -- 쓰기를 하지 않았는가(NotLoaded·Busy·TooLarge·Invalid, 이미 Released 인 해제 등)
}

----------------------------------------------------------------------
-- 작은 도구
----------------------------------------------------------------------

-- 순환 참조도 안전한 깊은 복사(메타테이블은 복사하지 않는다)
local function deepCopy(value: any, seen: { [any]: any }?): any
	if type(value) ~= "table" then
		return value
	end
	local visited = seen or {}
	local existing = visited[value]
	if existing ~= nil then
		return existing
	end
	local copy: { [any]: any } = {}
	visited[value] = copy
	for k, v in value do
		copy[deepCopy(k, visited)] = deepCopy(v, visited)
	end
	return copy
end

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 문자열 안의 오류 코드(세 자리 숫자 뒤에 콜론, 또는 숫자만)를 모두 모은다
local function errorCodes(message: string): { number }
	local codes: { number } = {}
	for digits in string.gmatch(message, "%f[%d](%d%d%d)%f[%D]%s*:") do
		table.insert(codes, tonumber(digits) :: number)
	end
	local only = string.match(message, "^%s*(%d%d%d)%s*$")
	if only ~= nil then
		table.insert(codes, tonumber(only) :: number)
	end
	return codes
end

local function hasCodeIn(codes: { number }, first: number, last: number): boolean
	for _, code in codes do
		if code >= first and code <= last then
			return true
		end
	end
	return false
end

-- 저장소 오류(문자열 또는 임의 값)를 분류한다. 순수 문자열 규칙:
--   Throttle    : 메시지에 "Throttle"(Throttled·DatastoreThrottled·KeyThrottled·TransformThrottle, 대소문자 무시), "queue"(대소문자 무시) 또는 오류 코드 301~306 이 있다
--   ApiDisabled : "StudioAccessToApisNotAllowed", "Studio access to APIs", "must publish", 오류 코드 403 — 재시도해도 소용없음
--   Fatal       : 오류 코드 101~107(입력 검증, 예: 105 값 크기 초과) — 재시도해도 소용없음
--   Transient   : 그 밖의 모든 것(501~504, 502 "API Services rejected", 네트워크, nil·알 수 없는 값 포함)
-- 우선순위: ApiDisabled > Fatal > Throttle > Transient. 오류를 던지지 않는다.
function DataSession.classifyError(err: any): ErrorKind
	local converted, text = pcall(tostring, err)
	if not converted or type(text) ~= "string" then
		return "Transient"
	end
	local lowered = string.lower(text)
	local codes = errorCodes(text)
	if
		string.find(lowered, "studioaccesstoapisnotallowed", 1, true) ~= nil
		or string.find(lowered, "studio access to apis", 1, true) ~= nil
		or string.find(lowered, "must publish", 1, true) ~= nil
		or table.find(codes, CODE_API_DISABLED) ~= nil
	then
		return "ApiDisabled"
	end
	if hasCodeIn(codes, CODE_FATAL_FIRST, CODE_FATAL_LAST) then
		return "Fatal"
	end
	if
		string.find(lowered, "throttle", 1, true) ~= nil
		or string.find(lowered, "queue", 1, true) ~= nil
		or hasCodeIn(codes, CODE_THROTTLE_FIRST, CODE_THROTTLE_LAST)
	then
		return "Throttle"
	end
	return "Transient"
end

-- 재시도 전 대기 시간(초). attempt = 1 이면 첫 재시도.
--   Transient: min(RetryMaxDelay, RetryBaseDelay × 2^(attempt-1)) , Throttle: min(ThrottleMaxDelay, ThrottleBaseDelay × 2^(attempt-1)),
--   그 값에 (1 + RetryJitter × (random × 2 - 1)) 를 곱한다(random ∈ [0,1)). 결과는 0 이상. Fatal·ApiDisabled 는 재시도하지 않으므로 호출하지 않는다.
function DataSession.retryDelay(cfg: any, kind: ErrorKind, attempt: number, random: number): number
	local base, cap = cfg.RetryBaseDelay, cfg.RetryMaxDelay
	if kind == "Throttle" then
		base, cap = cfg.ThrottleBaseDelay, cfg.ThrottleMaxDelay
	end
	local steps = math.max(0, math.floor(attempt) - 1)
	local delay = math.min(cap, base * BACKOFF_BASE ^ steps)
	local roll = if isFiniteNumber(random) then random else 0.5 -- 이상한 난수면 지터 없음
	return math.max(0, delay * (1 + cfg.RetryJitter * (roll * 2 - 1)))
end

----------------------------------------------------------------------
-- UpdateAsync 변환 규칙(순수·부작용 없음 — 저장소 없이 직접 시험한다)
----------------------------------------------------------------------

-- 봉투에서 알려진 필드를 뺀 나머지(알 수 없는 필드)를 깊은 복사해서 새 레코드의 바탕으로 쓴다
local KNOWN_ENVELOPE = { Format = true, Rev = true, Profile = true, Lock = true, SavedAt = true }

local function copyEnvelopeExtras(current: any): { [string]: any }
	local record: { [string]: any } = {}
	if type(current) == "table" then
		for key, value in current do
			if type(key) == "string" and not KNOWN_ENVELOPE[key] then
				record[key] = deepCopy(value)
			end
		end
	end
	return record
end

-- 이미 있는 봉투의 Format 을 그대로 둔다(더 새로운 형식을 다운그레이드하지 않는다). 숫자가 아니거나 더 작으면 현재 형식.
local function formatOf(current: any): number
	if type(current) == "table" then
		local format = current.Format
		if isFiniteNumber(format) and format > DataSession.FORMAT then
			return format
		end
	end
	return DataSession.FORMAT
end

local function revOf(current: any): number
	if type(current) == "table" and isFiniteNumber(current.Rev) and current.Rev >= 0 then
		return math.floor(current.Rev)
	end
	return 0
end

-- 잠금으로 읽을 수 있는 값이면 (SessionId, RefreshedAt)을 돌려준다. 테이블이 아니거나 SessionId 가 문자열이 아니면 nil(잠금 없음으로 본다).
-- RefreshedAt 이 이상하면 -무한대(아주 오래된 것 → 탈취 가능).
local function readLock(lock: any): Lock?
	if type(lock) ~= "table" or type(lock.SessionId) ~= "string" then
		return nil
	end
	local refreshed = if isFiniteNumber(lock.RefreshedAt) then lock.RefreshedAt else -math.huge
	return {
		JobId = if type(lock.JobId) == "string" then lock.JobId else "",
		SessionId = lock.SessionId,
		RefreshedAt = refreshed,
	}
end

export type LoadDecision = {
	Kind: string, -- "New"(저장된 값 없음) | "Acquired"(잠금이 없거나 내 세션의 잠금) | "Stole"(오래된 잠금 탈취) | "Locked"(다른 세션의 신선한 잠금 → 쓰지 않음)
	Report: any?, -- ProfileSchema.Report (Locked 가 아닐 때)
	Profile: any?, -- 새로 쓸 sanitize 된 프로필(Locked 가 아닐 때)
	Rev: number?, -- 쓸 Rev
	HeldBy: Lock?, -- Locked 일 때 잠금 보유자
}

export type LoadContext = {
	JobId: string,
	SessionId: string,
	Now: number,
	LockTimeout: number,
	Schema: any,
	SanitizeOptions: any, -- ProfileSchema.SanitizeOptions
}

-- 불러오기 변환: current(저장소의 값, nil 가능)를 보고 새 레코드를 정한다. 반환 (새 레코드 또는 nil, 결정).
--   current == nil                        → 새 프로필, Rev = 1, 내 잠금            (Kind "New")
--   Lock 없음 또는 Lock.SessionId == 내 것  → 프로필 sanitize(마이그레이션), Rev = current.Rev + 1, 내 잠금 (Kind "Acquired")
--   Lock 이 다른 세션이고 Now - RefreshedAt > LockTimeout → 위와 같되 Kind "Stole"
--   Lock 이 다른 세션이고 신선함(Now - RefreshedAt <= LockTimeout, 미래 시각 포함) → (nil, Locked)
--   current 가 Format 없는 테이블/테이블 아님 → 위 머리말대로 감싼다(Rev = 1, 잠금 없음으로 간주 → Kind "Acquired")
-- 새 레코드는 항상 새 테이블이다(current 변경 금지). 알 수 없는 봉투 필드는 복사한다. Lock.RefreshedAt = Now, SavedAt = Now.
function DataSession.decideLoad(current: any, ctx: LoadContext): (Record?, LoadDecision)
	local kind = "Acquired"
	local record: { [string]: any } = {}
	local rawProfile: any = nil
	local rev = 1

	if current == nil then
		kind = "New"
	elseif type(current) == "table" and current.Format ~= nil then
		-- 봉투: 잠금을 먼저 본다
		local lock = readLock(current.Lock)
		if lock ~= nil and lock.SessionId ~= ctx.SessionId then
			if ctx.Now - lock.RefreshedAt <= ctx.LockTimeout then
				return nil, { Kind = "Locked", HeldBy = lock }
			end
			kind = "Stole"
		end
		record = copyEnvelopeExtras(current)
		record.Format = formatOf(current)
		rawProfile = current.Profile
		rev = revOf(current) + 1
	else
		-- Format 이 없는 값: 테이블이면 옛 프로필 자체, 아니면 손상된 값(sanitize 가 Recovered 에 보존한다). 잠금 없음, Rev 1.
		rawProfile = current
	end

	local profile, report = ctx.Schema.sanitize(rawProfile, ctx.SanitizeOptions)
	record.Format = record.Format or DataSession.FORMAT
	record.Rev = rev
	record.Profile = profile
	record.Lock = { JobId = ctx.JobId, SessionId = ctx.SessionId, RefreshedAt = ctx.Now }
	record.SavedAt = ctx.Now
	return record :: any,
		{
			Kind = kind,
			Report = report,
			Profile = deepCopy(profile), -- 호출자가 가져가는 사본(저장소로 가는 레코드와 테이블을 공유하지 않는다)
			Rev = rev,
		}
end

export type SaveContext = {
	JobId: string,
	SessionId: string,
	Now: number,
	ExpectedRev: number, -- 이 세션이 마지막으로 쓴 Rev
	Snapshot: any, -- 저장할 프로필(호출 시점의 깊은 복사본)
	Release: boolean, -- true 면 Lock = nil 로 쓴다(해제)
}

-- 저장 변환. 반환 (새 레코드 또는 nil, "Ok" | "LockLost").
--   current 가 테이블이고 Rev == ExpectedRev 이고 (Lock == nil 이거나 Lock.SessionId == 내 것) → 새 레코드(Rev + 1, Profile = Snapshot, Lock = Release 면 nil 아니면 {내 것, Now}, SavedAt = Now)
--   그 외(다른 세션의 잠금, Rev 불일치, current 가 nil 이거나 테이블이 아님) → (nil, "LockLost") — 쓰지 않는다
function DataSession.decideSave(current: any, ctx: SaveContext): (Record?, string)
	if type(current) ~= "table" then
		return nil, "LockLost"
	end
	if current.Rev ~= ctx.ExpectedRev then
		return nil, "LockLost"
	end
	local rawLock = current.Lock
	if rawLock ~= nil then
		if type(rawLock) ~= "table" or rawLock.SessionId ~= ctx.SessionId then
			return nil, "LockLost"
		end
	end
	local record = copyEnvelopeExtras(current)
	record.Format = formatOf(current)
	record.Rev = ctx.ExpectedRev + 1
	record.Profile = deepCopy(ctx.Snapshot)
	if not ctx.Release then
		record.Lock = { JobId = ctx.JobId, SessionId = ctx.SessionId, RefreshedAt = ctx.Now }
	end
	record.SavedAt = ctx.Now
	return record :: any, "Ok"
end

-- 포기 변환(abandon 용): current 의 Lock.SessionId == 내 것일 때만 Lock = nil 로 쓰고(Profile·Rev 외 나머지는 그대로, Rev + 1), 아니면 (nil, "NotOwner").
-- 프로필·SavedAt 은 건드리지 않는다(데이터를 저장한 것이 아니라 잠금만 푼다).
function DataSession.decideUnlock(current: any, ctx: { SessionId: string, Now: number }): (Record?, string)
	if type(current) ~= "table" then
		return nil, "NotOwner"
	end
	local lock = current.Lock
	if type(lock) ~= "table" or lock.SessionId ~= ctx.SessionId then
		return nil, "NotOwner"
	end
	local record = copyEnvelopeExtras(current)
	record.Format = formatOf(current)
	record.Rev = revOf(current) + 1
	record.Profile = deepCopy(current.Profile)
	record.SavedAt = current.SavedAt
	return record :: any, "Ok"
end

----------------------------------------------------------------------
-- 세션 객체
----------------------------------------------------------------------

export type Session = {
	-- 불러오기: 잠금 획득 + 프로필 읽기. yield. 상태 Idle → Loading → Loaded / Failed.
	--   시도 루프: (1) ShouldCancel() 이면 "Cancelled" (2) Adapter.update(decideLoad 변환) (3) 오류면 classifyError 로 재시도/중단
	--   (Transient/Throttle 은 MaxRetries 까지 retryDelay 만큼 Sleep, ApiDisabled/Fatal 은 즉시 중단) (4) Locked 결정이면 LockRetryInterval 만큼 Sleep 후 재시도,
	--   Now() - 시작 시각 >= LoadMaxWait 이면 "Locked" 로 실패. 잠금 대기는 재시도 횟수(MaxRetries)에 세지 않는다.
	--   Cancelled 도중에 이미 잠금을 얻었으면 즉시 abandon 과 같은 해제를 시도한다.
	--   두 번 부르면 오류(error) — 세션은 한 번만 불러온다.
	load: (self: Session) -> LoadResult,

	-- 저장(주기 저장·우선 저장): 상태가 Loaded 일 때만. snapshot 은 호출 시점의 프로필(세션이 깊은 복사한다 — 호출자가 저장 중에 프로필을 바꿔도 안전).
	--   크기(Schema.estimateSize > MaxProfileBytes) → {Code="TooLarge", Skipped=true}, 직렬화 불가 → "Invalid". 쓰는 동안 busy(다른 save/release 는 "Busy"/대기).
	--   decideSave 가 "LockLost" 이면 상태를 LockLost 로 바꾸고 {Ok=false, Code="LockLost"} (더 쓰지 않는다). 성공하면 Rev·마지막 쓰기 시각 갱신.
	--   일시 오류는 MaxRetries 까지 재시도, 그래도 실패하면 {Ok=false, Code="StoreError"|…} 이고 상태는 Loaded 로 남는다(다음 주기에 다시 시도한다).
	--   재시도 도중 release 가 요청되면 재시도를 멈추고 {Ok=false, Code="Superseded"} (release 가 최신 스냅샷을 쓴다).
	--   마지막 시도가 실제로는 써졌는데 응답만 잃은 경우(StoreError)에도 다음 save/release 가 그 쓰기를 이어받는다(LockLost 로 오판하지 않는다).
	save: (self: Session, snapshot: any) -> SaveResult,

	-- 해제 저장: 마지막 프로필을 쓰면서 잠금을 제거한다. 상태 Loaded → Releasing → Released. 진행 중인 저장이 있으면 그 저장의 재시도를 멈추게 하고 BusyPollInterval 로 기다린다(진행 중인 요청 하나가 끝나길 최대 ReleaseBusyWait).
	--   프로필이 너무 크거나 직렬화할 수 없으면 프로필은 쓰지 않고 잠금만 푼다(결과는 Ok=false, Code=TooLarge/Invalid).
	--   Failed/LockLost/Idle/Loading 에서는 쓰지 않고 {Ok=true, Skipped=true}. 이미 Released 면 {Ok=true, Skipped=true}(이중 해제 무해).
	--   실패(재시도 소진)해도 상태는 Released 가 아니라 Loaded 로 되돌리지 않는다: 호출자는 {Ok=false} 를 보고 로그만 남긴다(서버가 곧 사라지므로 잠금은 LockTimeout 뒤 만료).
	--   opts.Deadline(epoch 초)이 있으면 재시도 대기가 그 시각을 넘기게 되는 순간 재시도를 멈추고 {Ok=false, Code="Timeout"} (서버 종료 예산 안에서 끝내려는 용도).
	release: (self: Session, snapshot: any, opts: { Deadline: number? }?) -> SaveResult,

	-- 불러오기에 실패했지만 내가 잠금을 얻었을 수도 있을 때(응답 유실 등)의 최선 노력 해제: decideUnlock 변환만 쓴다(프로필 데이터는 건드리지 않는다).
	abandon: (self: Session) -> SaveResult,

	getState: (self: Session) -> State,
	isBusy: (self: Session) -> boolean,
	getRev: (self: Session) -> number, -- 마지막으로 쓴(또는 불러온) Rev, 모르면 0
	getLastWriteAt: (self: Session) -> number, -- 마지막으로 쓰기에 성공한 Now() 값, 없으면 0
}

-- 쓰기 시도 루프의 결과
type Outcome = {
	Status: string, -- "Written"(쓰기 성공) | "Declined"(변환 함수가 쓰지 않기로 했다: DecisionCode) | "Failed"(FailCode)
	DecisionCode: string?,
	Value: any?, -- Written 일 때 마지막으로 쓴 레코드
	FailCode: string?, -- "StoreError" | "ApiDisabled" | "Fatal" | "Timeout"
	Message: string?,
	Attempts: number,
}

function DataSession.new(deps: Deps): Session
	assert(type(deps) == "table", "DataSession.new: deps 가 필요하다")
	assert(type(deps.Adapter) == "table", "DataSession.new: deps.Adapter 가 필요하다")
	assert(type(deps.Config) == "table", "DataSession.new: deps.Config 가 필요하다")
	assert(type(deps.Schema) == "table", "DataSession.new: deps.Schema 가 필요하다")
	assert(
		type(deps.Key) == "string" and deps.Key ~= "",
		"DataSession.new: deps.Key 는 비어 있지 않은 문자열이어야 한다"
	)
	assert(
		type(deps.SessionId) == "string" and deps.SessionId ~= "",
		"DataSession.new: deps.SessionId 가 필요하다"
	)
	assert(
		type(deps.Now) == "function" and type(deps.Sleep) == "function" and type(deps.Random) == "function",
		"DataSession.new: deps.Now/Sleep/Random 이 필요하다"
	)

	local cfg = deps.Config
	local schema = deps.Schema
	local adapter = deps.Adapter
	local state: State = "Idle"
	local rev = 0
	local lastWriteAt = 0
	local busy = false
	local releaseRequested = false -- release 가 불렸다(진행 중인 저장은 재시도를 멈춘다)
	local loadCalled = false

	local function log(level: string, message: string)
		if deps.Log ~= nil then
			deps.Log(level, message)
		end
	end

	local function sanitizeOptions(now: number): any
		return {
			Now = now,
			MaxBalance = deps.MaxBalance,
			MaxRecoveredEntries = cfg.MaxRecoveredEntries,
			MaxRecoveredBytes = cfg.MaxRecoveredBytes,
		}
	end

	local function shouldCancel(): boolean
		return deps.ShouldCancel ~= nil and deps.ShouldCancel()
	end

	-- 변환 함수를 Adapter.update 로 보내는 시도를 재시도 규칙대로 반복한다.
	--   decide(current, attempt) → (새 레코드 또는 nil, 결정 코드). 변환 함수 안에서 불리므로 yield·오류 금지.
	--   deadline 이 있으면 재시도 대기가 그 시각을 넘기게 되는 순간 "Timeout" 으로 끝낸다.
	--   abortIf 가 있으면 재시도 대기 중(BusyPollInterval 조각마다)과 다음 시도 전에 확인해서 true 면 "Superseded" 로 끝낸다(해제 요청이 진행 중인 저장을 밀어냄).
	local function writeWithRetry(
		decide: (current: any, attempt: number) -> (any?, string),
		deadline: number?,
		abortIf: (() -> boolean)?
	): Outcome
		local attempts, retries = 0, 0
		while true do
			attempts += 1
			local attempt = attempts
			local decided: { Code: string? } = {}
			local ok, result = adapter.update(deps.Key, function(current: any?): any?
				local record, code = decide(current, attempt)
				decided.Code = code -- 여러 번 불려도 마지막 호출의 결정만 남는다
				return record
			end, deps.UserIds)
			local decisionCode = decided.Code

			local kind: ErrorKind = "Transient"
			local message: string
			if ok then
				if type(result) == "table" and decisionCode ~= nil then
					if result.Written == true then
						return {
							Status = "Written",
							DecisionCode = decisionCode,
							Value = result.Value,
							Attempts = attempts,
						}
					elseif result.Written == false then
						return { Status = "Declined", DecisionCode = decisionCode, Attempts = attempts }
					end
				end
				message = "저장소 어댑터의 응답 형식이 이상하다"
			else
				message = tostring(result)
				kind = DataSession.classifyError(result)
			end

			if kind == "ApiDisabled" or kind == "Fatal" then
				return { Status = "Failed", FailCode = kind, Message = message, Attempts = attempts }
			end
			retries += 1
			if retries > cfg.MaxRetries then
				return { Status = "Failed", FailCode = "StoreError", Message = message, Attempts = attempts }
			end
			local delay = DataSession.retryDelay(cfg, kind, retries, deps.Random())
			if deadline ~= nil and deps.Now() + delay > deadline then
				return { Status = "Failed", FailCode = "Timeout", Message = message, Attempts = attempts }
			end
			if abortIf ~= nil and abortIf() then
				return { Status = "Failed", FailCode = "Superseded", Message = message, Attempts = attempts }
			end
			log(
				"Warn",
				string.format(
					"저장소 오류(%s) %d/%d 회 재시도, %.2f초 뒤: %s",
					kind,
					retries,
					cfg.MaxRetries,
					delay,
					message
				)
			)
			if abortIf == nil then
				deps.Sleep(delay)
			else
				-- 해제 요청이 왔을 때 오래 막지 않도록 조각내서 기다리며 확인한다
				local remaining = delay
				while remaining > 0 do
					local step = math.min(cfg.BusyPollInterval, remaining)
					deps.Sleep(step)
					remaining -= step
					if abortIf() then
						return { Status = "Failed", FailCode = "Superseded", Message = message, Attempts = attempts }
					end
				end
			end
		end
	end

	-- 잠금만 푼다(decideUnlock). 내 잠금일 때만 쓰고, 아니면 아무것도 쓰지 않는다.
	local function unlockOnly(): SaveResult
		local outcome = writeWithRetry(function(current: any, _attempt: number): (any?, string)
			return DataSession.decideUnlock(current, { SessionId = deps.SessionId, Now = deps.Now() })
		end, nil)
		if outcome.Status == "Written" then
			rev = (outcome.Value :: any).Rev
			lastWriteAt = deps.Now()
			return { Ok = true, Code = "Ok", Attempts = outcome.Attempts, Skipped = false }
		elseif outcome.Status == "Declined" then
			return { Ok = true, Code = "Ok", Message = "NotOwner", Attempts = outcome.Attempts, Skipped = true }
		end
		return {
			Ok = false,
			Code = outcome.FailCode :: string,
			Message = outcome.Message,
			Attempts = outcome.Attempts,
			Skipped = false,
		}
	end

	-- 저장·해제 쓰기(내 잠금·Rev 를 확인하는 decideSave). 이전 시도가 실제로 써졌다면(응답 유실) 알아보고 성공으로 친다.
	--   두 경우를 구분한다(내 SessionId 의 잠금을 단 Rev == 기준 Rev + 1 은 내가 쓴 것뿐이다 — 다른 세션은 내 잠금을 달 수 없다):
	--   (a) 이 호출의 앞선 시도가 써졌다(sent): 같은 스냅샷이므로 성공으로 친다(다시 쓰지 않는다).
	--   (b) 앞선 호출의 마지막 시도가 써졌는데 응답만 유실됐다(rev 가 낡았다): 그 Rev 를 이어받아 이번 스냅샷을 그 위에 쓴다.
	--       (이어받지 않으면 decideSave 가 Rev 불일치로 LockLost 를 돌려 정상 플레이어를 Kick 하고 마지막 변경이 사라진다.)
	local function writeProfile(snapshot: any, release: boolean, deadline: number?, abortIf: (() -> boolean)?): Outcome
		local observedRev = 0
		local baseRev = rev -- 이번 호출이 기준으로 삼는 Rev(응답이 유실된 앞선 쓰기를 알아보면 올라간다)
		local sent = false -- 이번 호출에서 변환 함수가 쓸 레코드를 돌려준 적이 있다
		local outcome = writeWithRetry(function(current: any, _attempt: number): (any?, string)
			if type(current) == "table" and current.Rev == baseRev + 1 then
				local lock = current.Lock
				local lockMine = type(lock) == "table" and lock.SessionId == deps.SessionId
				if sent then
					local mine = if release then lock == nil else lockMine
					if mine then
						observedRev = current.Rev
						return nil, "AlreadyWritten"
					end
				elseif lockMine or (release and lock == nil) then
					baseRev = current.Rev -- 앞선 호출의 유실된 쓰기(저장이면 잠금이 내 것, 해제면 잠금 없음도 가능)를 이어받는다
				end
			end
			local record, code = DataSession.decideSave(current, {
				JobId = deps.JobId,
				SessionId = deps.SessionId,
				Now = deps.Now(),
				ExpectedRev = baseRev,
				Snapshot = snapshot,
				Release = release,
			})
			if record ~= nil then
				sent = true
			end
			return record, code
		end, deadline, abortIf)
		if outcome.Status == "Declined" and outcome.DecisionCode == "AlreadyWritten" then
			outcome.Status = "Written"
			outcome.Value = { Rev = observedRev }
		elseif outcome.Status == "Failed" and baseRev > rev then
			rev = baseRev -- 못 썼어도 저장소의 Rev 는 이만큼 올라가 있다(다음 호출이 다시 알아보지 않아도 된다)
		end
		return outcome
	end

	-- 저장 전 검사: 직렬화 가능하고 크기 한도 안인가. 문제가 있으면 (SaveResult), 없으면 nil
	local function precheck(snapshot: any): SaveResult?
		local serializable, reason = schema.isSerializable(snapshot)
		if not serializable then
			return { Ok = false, Code = "Invalid", Message = reason, Attempts = 0, Skipped = true }
		end
		local size = schema.estimateSize(snapshot)
		if size > cfg.MaxProfileBytes then
			return {
				Ok = false,
				Code = "TooLarge",
				Message = string.format(
					"프로필 추정 크기 %d 바이트가 한도 %d 를 넘는다",
					size,
					cfg.MaxProfileBytes
				),
				Attempts = 0,
				Skipped = true,
			}
		end
		return nil
	end

	local function failedLoad(code: string, message: string?, attempts: number, startedAt: number): LoadResult
		state = "Failed"
		return {
			Ok = false,
			Code = code,
			Message = message,
			WasNew = false,
			Stole = false,
			Attempts = attempts,
			WaitedSeconds = deps.Now() - startedAt,
		}
	end

	local function load(_self: Session): LoadResult
		if loadCalled then
			error("DataSession.load: 세션은 한 번만 불러온다", 2)
		end
		loadCalled = true
		state = "Loading"
		local startedAt = deps.Now()
		local attempts, retries = 0, 0
		local lastMessage: string? = nil
		local mayHoldLock = false -- 저장소에 쓰기를 시도했다(응답 유실이면 성공했는지 모른다) → 취소할 때 잠금만 푼다
		local maybeNew, maybeStole = false, false -- 응답이 유실된 시도가 실제로는 써졌을 수 있다(다음 시도는 내 잠금을 알아본다) → 결과에 이어서 알린다

		local function cancelled(): LoadResult
			if mayHoldLock then
				unlockOnly()
			end
			return failedLoad("Cancelled", lastMessage, attempts, startedAt)
		end

		while true do
			if shouldCancel() then
				return cancelled()
			end
			attempts += 1
			local decided: { Decision: LoadDecision? } = {}
			local ok, result = adapter.update(deps.Key, function(current: any?): any?
				local now = deps.Now()
				local record, made = DataSession.decideLoad(current, {
					JobId = deps.JobId,
					SessionId = deps.SessionId,
					Now = now,
					LockTimeout = cfg.LockTimeout,
					Schema = schema,
					SanitizeOptions = sanitizeOptions(now),
				})
				decided.Decision = made -- 여러 번 불려도 마지막 호출의 결정만 남는다
				return record
			end, deps.UserIds)

			local found = decided.Decision
			if ok and type(result) == "table" and found ~= nil then
				if found.Kind == "Locked" then
					-- 다른 세션의 신선한 잠금: LockRetryInterval 로 기다린다(재시도 횟수에 세지 않는다)
					lastMessage = "다른 세션이 잠금을 쥐고 있다"
					if deps.Now() - startedAt >= cfg.LoadMaxWait then
						return failedLoad("Locked", lastMessage, attempts, startedAt)
					end
					deps.Sleep(cfg.LockRetryInterval)
					continue
				elseif result.Written == true then
					mayHoldLock = true
					local record: any = result.Value
					rev = if type(record) == "table" and type(record.Rev) == "number"
						then record.Rev
						else (found.Rev or 0)
					lastWriteAt = deps.Now()
					if shouldCancel() then
						return cancelled() -- 방금 얻은 잠금을 바로 푼다
					end
					state = "Loaded"
					if found.Kind == "Stole" then
						log("Warn", "오래된 잠금을 탈취했다: " .. deps.Key)
					end
					return {
						Ok = true,
						Code = "Ok",
						Profile = found.Profile,
						WasNew = maybeNew
							or found.Kind == "New"
							or (found.Report ~= nil and found.Report.WasNew == true),
						Stole = maybeStole or found.Kind == "Stole",
						Report = found.Report,
						Attempts = attempts,
						WaitedSeconds = deps.Now() - startedAt,
					}
				end
			end

			-- 오류(또는 이상한 응답): 분류해서 재시도하거나 중단한다
			mayHoldLock = true
			if found ~= nil then
				maybeNew = maybeNew or found.Kind == "New"
				maybeStole = maybeStole or found.Kind == "Stole"
			end
			local kind: ErrorKind = "Transient"
			if ok then
				lastMessage = "저장소 어댑터의 응답 형식이 이상하다"
			else
				lastMessage = tostring(result)
				kind = DataSession.classifyError(result)
			end
			if kind == "ApiDisabled" or kind == "Fatal" then
				return failedLoad(kind, lastMessage, attempts, startedAt)
			end
			retries += 1
			if retries > cfg.MaxRetries then
				return failedLoad("StoreError", lastMessage, attempts, startedAt)
			end
			local delay = DataSession.retryDelay(cfg, kind, retries, deps.Random())
			log(
				"Warn",
				string.format(
					"불러오기 오류(%s) %d/%d 회 재시도, %.2f초 뒤: %s",
					kind,
					retries,
					cfg.MaxRetries,
					delay,
					tostring(lastMessage)
				)
			)
			deps.Sleep(delay)
		end
	end

	-- busy 를 켜고 fn 을 실행한 뒤 반드시 끈다(fn 이 오류를 던져도)
	local function whileBusy(fn: () -> Outcome): Outcome
		busy = true
		local ok, outcome = pcall(fn)
		busy = false
		if not ok then
			error(outcome, 0)
		end
		return outcome
	end

	local function toSaveResult(outcome: Outcome): SaveResult
		return {
			Ok = false,
			Code = outcome.FailCode or outcome.DecisionCode or "StoreError",
			Message = outcome.Message,
			Attempts = outcome.Attempts,
			Skipped = false,
		}
	end

	local function save(_self: Session, snapshot: any): SaveResult
		if state ~= "Loaded" then
			return { Ok = false, Code = "NotLoaded", Message = "상태: " .. state, Attempts = 0, Skipped = true }
		end
		if busy then
			return { Ok = false, Code = "Busy", Attempts = 0, Skipped = true }
		end
		local rejected = precheck(snapshot)
		if rejected ~= nil then
			return rejected
		end
		local copy = deepCopy(snapshot) -- 호출자가 저장 중에 프로필을 바꿔도 안전하게
		local outcome = whileBusy(function()
			return writeProfile(copy, false, nil, function(): boolean
				return releaseRequested -- 해제가 요청되면 재시도를 멈추고 길을 비킨다(해제가 더 새 스냅샷을 쓴다)
			end)
		end)
		if outcome.Status == "Written" then
			rev = (outcome.Value :: any).Rev
			lastWriteAt = deps.Now()
			return { Ok = true, Code = "Ok", Attempts = outcome.Attempts, Skipped = false }
		end
		if outcome.Status == "Declined" then
			-- decideSave 가 "LockLost": 내 잠금을 잃었다. 이후 어떤 쓰기도 하지 않는다.
			state = "LockLost"
			log("Error", "저장 중 세션 잠금을 잃었다: " .. deps.Key)
			return {
				Ok = false,
				Code = "LockLost",
				Message = "다른 세션이 잠금을 가져갔거나 Rev 가 달라졌다",
				Attempts = outcome.Attempts,
				Skipped = false,
			}
		end
		return toSaveResult(outcome) -- 일시 실패: 상태는 Loaded 로 남아 다음 주기에 다시 시도한다
	end

	local function release(_self: Session, snapshot: any, opts: { Deadline: number? }?): SaveResult
		local deadline = if opts ~= nil then opts.Deadline else nil
		if state == "Loaded" or state == "Releasing" then
			releaseRequested = true -- 진행 중인 저장의 재시도 루프가 다음 대기 조각에서 멈춘다
		end
		-- 진행 중인 저장이 끝나길 기다린다(저장은 재시도를 멈추므로 쓰기 호출 하나가 끝날 때까지만 기다리면 된다)
		local waited = 0
		while busy do
			if waited >= cfg.ReleaseBusyWait then
				releaseRequested = false -- 포기했다: 진행 중이던 저장(멈춘 요청)이 이후 재시도를 계속할 수 있게
				return {
					Ok = false,
					Code = "Busy",
					Message = "진행 중인 저장이 끝나지 않았다",
					Attempts = 0,
					Skipped = true,
				}
			end
			if deadline ~= nil and deps.Now() >= deadline then
				releaseRequested = false
				return {
					Ok = false,
					Code = "Timeout",
					Message = "해제 기한을 넘겼다",
					Attempts = 0,
					Skipped = true,
				}
			end
			deps.Sleep(cfg.BusyPollInterval)
			waited += cfg.BusyPollInterval
		end
		-- Loaded(처음 해제) 또는 Releasing(앞의 해제가 실패해서 다시 시도)에서만 쓴다. 그 밖에는 할 일이 없다(이중 해제 무해).
		if state ~= "Loaded" and state ~= "Releasing" then
			return { Ok = true, Code = "Ok", Message = "상태: " .. state, Attempts = 0, Skipped = true }
		end
		local rejected = precheck(snapshot)
		if rejected ~= nil then
			-- 쓸 수 없는 스냅샷(TooLarge/Invalid)이라도 잠금은 푼다: 마지막으로 저장된 프로필은 그대로 두고 Lock 만 지운다
			-- (호출자가 프로필을 버린 뒤라 다시 부를 일이 없고, 안 풀면 LockTimeout 까지 재접속이 막힌다).
			state = "Releasing"
			busy = true
			local unlockOk, unlocked = pcall(unlockOnly)
			busy = false
			if not unlockOk then
				error(unlocked, 0)
			end
			if (unlocked :: SaveResult).Ok then
				state = "Released"
			end
			return rejected
		end
		local copy = deepCopy(snapshot)
		state = "Releasing"
		local outcome = whileBusy(function()
			return writeProfile(copy, true, deadline)
		end)
		if outcome.Status == "Written" then
			rev = (outcome.Value :: any).Rev
			lastWriteAt = deps.Now()
			state = "Released"
			return { Ok = true, Code = "Ok", Attempts = outcome.Attempts, Skipped = false }
		end
		if outcome.Status == "Declined" then
			state = "LockLost"
			log("Error", "해제 중 세션 잠금을 잃었다: " .. deps.Key)
			return {
				Ok = false,
				Code = "LockLost",
				Message = "다른 세션이 잠금을 가져갔거나 Rev 가 달라졌다",
				Attempts = outcome.Attempts,
				Skipped = false,
			}
		end
		return toSaveResult(outcome) -- 상태는 Releasing 으로 남는다(Released 도 Loaded 도 아니다)
	end

	local function abandon(_self: Session): SaveResult
		if state == "Loaded" or state == "Releasing" then
			return {
				Ok = false,
				Code = "NotLoaded",
				Message = "불러온 세션은 abandon 이 아니라 release 로 해제한다",
				Attempts = 0,
				Skipped = true,
			}
		end
		if state ~= "Failed" then
			return { Ok = true, Code = "Ok", Message = "상태: " .. state, Attempts = 0, Skipped = true }
		end
		return unlockOnly()
	end

	local session: Session = {
		load = load,
		save = save,
		release = release,
		abandon = abandon,
		getState = function(_self: Session): State
			return state
		end,
		isBusy = function(_self: Session): boolean
			return busy
		end,
		getRev = function(_self: Session): number
			return rev
		end,
		getLastWriteAt = function(_self: Session): number
			return lastWriteAt
		end,
	}
	return session
end

return DataSession
