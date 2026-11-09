--!strict
-- [순수] 플레이어 프로필(계정에 영구 저장되는 데이터)의 모양, 정리(sanitize), 스키마 마이그레이션, 크기 추정, 클라이언트 보기.
-- 계약: docs/stages/stage-2a.md §3.2. 순수 모듈이라 require 를 쓰지 않는다(필요한 도구는 이 파일 안에 둔다).
--
-- 저장 값 규칙(DataStore): JSON 직렬화 가능한 값만(문자열 키 맵, 1..n 연속 배열, 유한한 숫자, 문자열, 불리언). 배열 구멍·정수 키 맵·Instance·
--   Vector3·함수·NaN·무한대 금지. 집합은 { [id] = true }. 값 4MB·키 50자 한도(Config.Data).
-- 보존 원칙(D-032): 손상·알 수 없는 것은 지우지 않는다.
--   · 알 수 없는 최상위 필드, Unlocked 의 알 수 없는 상품 ID, MonsterUpgrades 의 알 수 없는 괴수/업그레이드 ID, ClanIds 의 알 수 없는 진영 키는
--     값이 올바른 형식이면 그대로 보존한다(Data/Unlocks·Config 에서 빠진 ID 도 지우지 않는다: 롤백·단계 이전 버전 서버가 있어도 안전).
--   · 알려진 필드가 손상됐으면(예: Points = "abc", 음수, NaN) 안전한 값으로 대체하되 원본을 Profile.Recovered["경로"] = 원본(직렬화 가능한 복사본,
--     Config.Data.MaxRecoveredBytes 초과 시 문자열 앞부분만, 항목 수는 MaxRecoveredEntries 까지 — 넘으면 새 항목을 버리고 report 에 기록)에 남긴다.
--   · raw 가 테이블이 아니면 기본 프로필 + Recovered["_Root"] = 원본(직렬화 가능한 경우만, 아니면 문자열로 바꾼 것).
--   · raw.Version 이 CURRENT_VERSION 보다 크면(더 새로운 서버가 쓴 데이터) 다운그레이드·삭제하지 않는다: Version 을 그대로 두고 알 수 없는 필드를
--     보존하며 report.FutureVersion = true.
--
-- 구현 메모(계약에 없는 세부 결정):
--   · 최상위에 문자열이 아닌 키(또는 UTF-8 이 아닌 키)가 있으면 그 항목들만 Recovered["_BadKeys"] 로 옮긴다(저장 불가능한 키라서 프로필에 둘 수 없다).
--   · Unlocked 의 값이 false 인 항목은 "해금 안 됨"이라는 올바른 표현이므로 조용히 버린다(손상이 아님). true/false 가 아닌 값은 손상으로 본다.
--   · 마이그레이션 단계가 오류를 던지면(코드 버그) sanitize 는 오류를 던지지 않고, 마이그레이션 없이 그대로 정리하며 Recovered["_Migration"] 에 문구를 남긴다
--     (Version 은 그대로라서 다음 접속에서 다시 시도한다).
--   · raw 가 nil 인 새 프로필의 report.FromVersion 은 CURRENT_VERSION(마이그레이션할 것이 없다).

local ProfileSchema = {}

-- 현재 스키마 버전. 필드를 바꾸는 단계는 이 값을 올리고 ProfileSchema.Steps[이전버전] 에 마이그레이션 함수를 추가한다.
ProfileSchema.CURRENT_VERSION = 1

-- 직렬화 규격 상수(게임플레이 수치가 아니라 DataStore/JSON 형식에서 온 값이다)
local MAX_DEPTH = 64 -- 테이블 중첩 깊이 한도
local NUMBER_TEXT_MAX = 24 -- 소수·아주 큰 수를 JSON 으로 쓸 때의 최대 글자 수(보수적)
local PLAIN_INTEGER_LIMIT = 1e14 -- tostring 이 지수 표기로 바꾸기 전까지의 정수 크기(이보다 작으면 글자 수를 그대로 센다)
local STRING_SPECIAL_EXTRA = 5 -- 제어 문자·따옴표·역슬래시는 \u00XX(6바이트)가 될 수 있다
local STRING_HIGH_EXTRA = 2 -- UTF-8 바이트를 \uXXXX 로 쓰는 인코더를 가정해도 작지 않게(바이트당 +2)
local BOOLEAN_TEXT_MAX = 5 -- "false"
local ROOT_PATH = "_Root" -- raw 자체가 프로필이 아닐 때 원본을 남기는 Recovered 경로
local BAD_KEYS_PATH = "_BadKeys"
local MIGRATION_PATH = "_Migration"

export type Stats = {
	Sessions: number, -- 접속(프로필 불러오기 성공) 횟수
	FirstJoinAt: number, -- 첫 접속 epoch 초
	LastSeenAt: number, -- 마지막 접속/저장 epoch 초
	PointsEarned: number, -- 평생 적립 포인트(정수, 적립 시 PointsService 가 올린다)
	PointsSpent: number, -- 평생 사용 포인트(구매·업그레이드 시 올린다)
}

export type Profile = {
	Version: number, -- 스키마 버전
	Points: number, -- 포인트 잔액: 정수, 0 ~ Config.Points.MaxBalance
	Unlocked: { [string]: boolean }, -- 구매로 해금한 상품 ID 집합 { [id] = true } (기본 해금 상품은 저장하지 않는다)
	MonsterUpgrades: { [string]: { [string]: number } }, -- [괴수ID][업그레이드ID] = 레벨(0 이상 정수). 괴수마다 따로
	ClanIds: { [string]: string }, -- [진영] = 클랜 ID(2b단계가 채운다. 기본 비어 있음. 2a 는 검증·보존만)
	Stats: Stats,
	Recovered: { [string]: any }, -- 손상돼서 대체한 값의 원본(보존용, 게임 로직은 읽지 않는다)
	-- 그 밖의 알 수 없는 최상위 필드는 같은 테이블에 그대로 남는다(타입 시스템에는 적지 않는다).
}

-- 클라이언트에 보내는 "내 프로필 보기"(Recovered·알 수 없는 필드·통계 제외). Seq 는 서버가 변경마다 올리는 번호(낡은 값 무시용)
export type ClientView = {
	Seq: number,
	Points: number,
	Unlocked: { [string]: boolean },
	MonsterUpgrades: { [string]: { [string]: number } },
	ClanIds: { [string]: string },
}

export type SanitizeOptions = {
	Now: number, -- 현재 epoch 초(새 프로필의 FirstJoinAt 등)
	MaxBalance: number, -- Config.Points.MaxBalance
	MaxRecoveredEntries: number, -- Config.Data.MaxRecoveredEntries
	MaxRecoveredBytes: number, -- Config.Data.MaxRecoveredBytes
}

-- sanitize 가 무엇을 했는지(로그·시험용)
export type Report = {
	FromVersion: number, -- 입력의 스키마 버전(Version 이 없거나 이상하면 0)
	Migrated: boolean, -- 마이그레이션 단계를 하나라도 실행했는가
	FutureVersion: boolean, -- raw.Version > CURRENT_VERSION
	Repaired: { string }, -- 대체한 필드 경로 목록(예: "Points", "Unlocked.Foo")
	UnknownFields: { string }, -- 보존한 알 수 없는 최상위 필드 이름
	RecoveredDropped: number, -- 상한 때문에 Recovered 에 못 남긴 항목 수
	WasNew: boolean, -- raw 가 nil 이라 기본 프로필을 만들었는가
}

-- 마이그레이션 표: Steps[n] = function(raw: {[string]: any}): {[string]: any} — 버전 n 의 원본을 n+1 로 바꾼다(새 테이블을 돌려준다, 입력 변경 금지).
-- Steps[0] 은 "Version 필드가 없던 옛 데이터 → 1" 이다(필드 이름을 바꾸지 않고 Version 만 붙인다).
ProfileSchema.Steps = {} :: { [number]: (raw: { [string]: any }) -> { [string]: any } }

ProfileSchema.Steps[0] = function(raw: { [string]: any }): { [string]: any }
	local migrated = table.clone(raw)
	migrated.Version = 1
	return migrated
end

----------------------------------------------------------------------
-- 작은 도구
----------------------------------------------------------------------

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isWholeNumber(value: any): boolean
	return isFiniteNumber(value) and value == math.floor(value)
end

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

-- 키를 (타입, 문자열 표현) 순으로 정렬해서 돌려준다(순회 순서를 항상 같게 → 보고서·시험이 결정적)
local function sortedKeys(map: any): { any }
	local keys: { any } = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys, function(a: any, b: any): boolean
		local typeA, typeB = type(a), type(b)
		if typeA ~= typeB then
			return typeA < typeB
		end
		if typeA == "number" then
			return a < b
		end
		return tostring(a) < tostring(b)
	end)
	return keys
end

-- UTF-8 이 아닌 바이트를 "?" 로 바꿔서 항상 유효한 UTF-8 문자열로 만든다
local function toValidUtf8(text: string): string
	if utf8.len(text) ~= nil then
		return text
	end
	local pieces: { string } = {}
	local start = 1
	while start <= #text do
		local length, badAt = utf8.len(text, start)
		if length ~= nil then
			table.insert(pieces, string.sub(text, start))
			break
		end
		local bad = badAt :: number
		table.insert(pieces, string.sub(text, start, bad - 1))
		table.insert(pieces, "?")
		start = bad + 1
	end
	return table.concat(pieces)
end

-- 글자(UTF-8 문자)를 쪼개지 않고 limit 바이트 이하로 앞부분만 남긴다
local function truncateUtf8(text: string, limit: number): string
	if #text <= limit then
		return text
	end
	local cut = math.max(0, math.floor(limit))
	while cut > 0 do
		local byte = string.byte(text, cut + 1)
		if byte ~= nil and byte >= 128 and byte < 192 then
			cut -= 1 -- 이어지는 바이트(문자 중간)라서 한 칸 물러난다
		else
			break
		end
	end
	return string.sub(text, 1, cut)
end

----------------------------------------------------------------------
-- 직렬화 가능 검사 · 크기 추정
----------------------------------------------------------------------

local function trailText(trail: { any }, count: number): string
	local text = "$"
	for i = 1, count do
		local key = trail[i]
		if type(key) == "number" then
			text ..= "[" .. tostring(key) .. "]"
		else
			text ..= "." .. tostring(key)
		end
	end
	return text
end

-- 문제가 있으면 한국어 이유를, 없으면 nil. level = 지금까지 내려온 테이블 수(루트 값은 0), trail[1..level] = 내려온 키
local function checkValue(value: any, trail: { any }, level: number, visiting: { [any]: boolean }): string?
	local kind = type(value)
	if kind == "string" then
		if utf8.len(value) == nil then
			return trailText(trail, level) .. ": UTF-8 이 아닌 문자열은 저장할 수 없다"
		end
		return nil
	elseif kind == "number" then
		if value ~= value then
			return trailText(trail, level) .. ": NaN 은 저장할 수 없다"
		end
		if value == math.huge or value == -math.huge then
			return trailText(trail, level) .. ": 무한대는 저장할 수 없다"
		end
		return nil
	elseif kind == "boolean" then
		return nil
	elseif kind ~= "table" then
		return trailText(trail, level) .. ": " .. kind .. " 값은 저장할 수 없다"
	end

	local where = trailText(trail, level)
	if level + 1 > MAX_DEPTH then
		return where .. ": 테이블 중첩이 " .. tostring(MAX_DEPTH) .. " 단계를 넘는다"
	end
	if visiting[value] then
		return where .. ": 순환 참조는 저장할 수 없다"
	end
	if getmetatable(value) ~= nil then
		return where .. ": 메타테이블이 있는 테이블은 저장할 수 없다"
	end

	local count, maxIndex = 0, 0
	local hasNumber, hasString = false, false
	for key in value do
		count += 1
		local keyType = type(key)
		if keyType == "number" then
			hasNumber = true
			if key ~= math.floor(key) or key < 1 then
				return where .. ": 양의 정수가 아닌 숫자 키(" .. tostring(key) .. ")는 저장할 수 없다"
			end
			maxIndex = math.max(maxIndex, key)
		elseif keyType == "string" then
			hasString = true
			if utf8.len(key) == nil then
				return where .. ": UTF-8 이 아닌 키는 저장할 수 없다"
			end
		else
			return where .. ": " .. keyType .. " 키는 저장할 수 없다"
		end
	end
	if hasNumber and hasString then
		return where .. ": 숫자 키와 문자열 키가 섞인 테이블은 저장할 수 없다"
	end
	if hasNumber and maxIndex ~= count then
		return where
			.. ": 배열에 구멍이 있거나 정수 키 맵이다(1..n 연속 배열만 저장할 수 있다)"
	end

	visiting[value] = true
	local problem: string? = nil
	if hasNumber then
		for i = 1, count do
			trail[level + 1] = i
			problem = checkValue(value[i], trail, level + 1, visiting)
			if problem ~= nil then
				break
			end
		end
	else
		for key, child in value do
			trail[level + 1] = key
			problem = checkValue(child, trail, level + 1, visiting)
			if problem ~= nil then
				break
			end
		end
	end
	visiting[value] = nil
	return problem
end

-- value 가 DataStore 에 저장 가능한 값인가: (true) 또는 (false, "한국어 이유(경로 포함)").
-- 허용: nil 아닌 불리언·유한한 숫자·UTF-8 문자열·테이블. 테이블은 (a) 1..n 연속 배열 또는 (b) 모든 키가 문자열인 맵이어야 한다
-- (빈 테이블 허용, 혼합 키·정수 키 맵·구멍·메타테이블·순환 참조·함수·thread·userdata 는 거부). 깊이 제한 64.
function ProfileSchema.isSerializable(value: any): (boolean, string?)
	local problem = checkValue(value, {}, 0, {})
	if problem ~= nil then
		return false, problem
	end
	return true, nil
end

-- 검사를 통과한 값의 JSON 크기(바이트)를 실제보다 작지 않게 센다
local function measure(value: any): number
	local kind = type(value)
	if kind == "string" then
		local text = value :: string
		local _, special = string.gsub(text, '[%c"\\]', "")
		local _, high = string.gsub(text, "[\128-\255]", "")
		return #text + 2 + special * STRING_SPECIAL_EXTRA + high * STRING_HIGH_EXTRA
	elseif kind == "number" then
		local number = value :: number
		if number == math.floor(number) and math.abs(number) < PLAIN_INTEGER_LIMIT then
			return #tostring(number)
		end
		return NUMBER_TEXT_MAX
	elseif kind == "boolean" then
		return BOOLEAN_TEXT_MAX
	elseif kind ~= "table" then
		return 0
	end
	local size = 2 -- 여는·닫는 괄호
	for key, child in value do
		if type(key) == "string" then
			size += measure(key) + 1 -- 키와 콜론
		end
		size += measure(child) + 1 -- 값과 쉼표
	end
	return size
end

-- JSON 직렬화했을 때의 대략적인 바이트 수(정확한 값일 필요는 없지만 실제보다 작게 잡으면 안 된다: 키·값 길이 + 구분자 여유).
-- DataService 가 MaxProfileBytes 와 비교한다. 직렬화 불가능한 값이 있으면 math.huge.
function ProfileSchema.estimateSize(value: any): number
	if not ProfileSchema.isSerializable(value) then
		return math.huge
	end
	return measure(value)
end

-- 값을 사람이 읽을 수 있는 짧은 문자열로 만든다(Recovered 용: 직렬화 불가능·너무 큰 원본을 limit 바이트 이하로). 항상 유효한 UTF-8.
local function describe(value: any, limit: number): string
	local parts: { string } = {}
	local size = 0
	local seen: { [any]: boolean } = {}

	local function push(text: string): boolean
		table.insert(parts, text)
		size += #text
		return size <= limit
	end

	local function walk(item: any, depth: number): boolean
		local kind = type(item)
		if kind == "string" then
			return push(string.format("%q", item))
		elseif kind ~= "table" then
			return push(tostring(item))
		end
		if seen[item] or depth > MAX_DEPTH then
			return push("...")
		end
		seen[item] = true
		local keepGoing = push("{")
		if keepGoing then
			for _, key in sortedKeys(item) do
				keepGoing = push(tostring(key) .. "=") and walk(item[key], depth + 1) and push(",")
				if not keepGoing then
					break
				end
			end
		end
		seen[item] = nil
		return keepGoing and push("}")
	end

	walk(value, 1)
	return truncateUtf8(toValidUtf8(table.concat(parts)), limit)
end

-- Recovered 에 넣을 원본: 직렬화 가능하고 작으면 깊은 복사, 아니면 앞부분만 남긴 문자열
local function toRecoverable(value: any, maxBytes: number): any
	if ProfileSchema.isSerializable(value) and measure(value) <= maxBytes then
		return deepCopy(value)
	end
	if type(value) == "string" then
		return truncateUtf8(toValidUtf8(value), maxBytes)
	end
	return describe(value, maxBytes)
end

----------------------------------------------------------------------
-- 기본 프로필 · 마이그레이션
----------------------------------------------------------------------

-- 기본 프로필(모든 필드가 채워진 새 테이블). now = 현재 epoch 초
function ProfileSchema.new(now: number): Profile
	local stamp = if isFiniteNumber(now) then math.max(0, now) else 0
	return {
		Version = ProfileSchema.CURRENT_VERSION,
		Points = 0,
		Unlocked = {},
		MonsterUpgrades = {},
		ClanIds = {},
		Stats = {
			Sessions = 0,
			FirstJoinAt = stamp,
			LastSeenAt = stamp,
			PointsEarned = 0,
			PointsSpent = 0,
		},
		Recovered = {},
	}
end

-- 입력의 Version 을 읽는다: 0 이상의 정수면 그 값, 없거나 이상하면 0
local function readVersion(raw: { [string]: any }): number
	local version = raw.Version
	if isWholeNumber(version) and version >= 0 then
		return version
	end
	return 0
end

-- raw 를 단계별로 마이그레이션한다(Version = n → Steps[n] … CURRENT_VERSION 이 될 때까지). steps 를 넘기면 그 표를 쓴다(시험용).
-- 반환: (마이그레이션된 새 테이블, 입력의 버전, 실행한 단계 수). raw 가 테이블이 아니면 (raw, 0, 0) 그대로. 빠진 단계가 있으면 error.
-- 입력을 변경하지 않는다. raw.Version 이 CURRENT_VERSION 이상이면 단계를 실행하지 않는다.
function ProfileSchema.migrate(
	raw: any,
	steps: { [number]: (raw: { [string]: any }) -> { [string]: any } }?,
	targetVersion: number?
): (any, number, number)
	if type(raw) ~= "table" then
		return raw, 0, 0
	end
	local table_ = steps or ProfileSchema.Steps
	local target = targetVersion or ProfileSchema.CURRENT_VERSION
	local current: { [string]: any } = deepCopy(raw)
	local fromVersion = readVersion(current)
	local version = fromVersion
	local ran = 0
	while version < target do
		local step = table_[version]
		if type(step) ~= "function" then
			error(
				string.format(
					"ProfileSchema.migrate: 마이그레이션 단계 Steps[%d](버전 %d → %d)가 없다",
					version,
					version,
					version + 1
				),
				2
			)
		end
		local result = step(current)
		if type(result) ~= "table" then
			error(
				string.format("ProfileSchema.migrate: Steps[%d] 가 테이블이 아닌 값을 돌려줬다", version),
				2
			)
		end
		version += 1
		result.Version = version -- 단계가 버전을 올리는 것을 잊어도 무한 반복하지 않게 직접 붙인다
		current = result
		ran += 1
	end
	return current, fromVersion, ran
end

----------------------------------------------------------------------
-- sanitize
----------------------------------------------------------------------

type Ctx = {
	Opts: SanitizeOptions,
	Report: Report,
	Recovered: { [string]: any },
	Entries: number, -- Recovered 에 들어 있는 항목 수
}

local KNOWN_FIELDS: { [string]: boolean } = {
	Version = true,
	Points = true,
	Unlocked = true,
	MonsterUpgrades = true,
	ClanIds = true,
	Stats = true,
	Recovered = true,
}
local STAT_ORDER = { "Sessions", "FirstJoinAt", "LastSeenAt", "PointsEarned", "PointsSpent" }
local STAT_IS_COUNT: { [string]: boolean } = { Sessions = true, PointsEarned = true, PointsSpent = true }

-- 대체한 값의 원본을 Recovered 에 남긴다(항목 수 상한·같은 경로 중복은 버리고 report 에 센다)
local function recover(ctx: Ctx, path: string, original: any)
	local key = toValidUtf8(path)
	table.insert(ctx.Report.Repaired, key)
	if ctx.Recovered[key] ~= nil or ctx.Entries >= ctx.Opts.MaxRecoveredEntries then
		ctx.Report.RecoveredDropped += 1
		return
	end
	ctx.Recovered[key] = toRecoverable(original, ctx.Opts.MaxRecoveredBytes)
	ctx.Entries += 1
end

-- 올바른 키: 비어 있지 않은 UTF-8 문자열
local function isGoodKey(key: any): boolean
	return type(key) == "string" and key ~= "" and utf8.len(key) ~= nil
end

local function sanitizePoints(ctx: Ctx, value: any): number
	if value == nil then
		return 0
	end
	if not isFiniteNumber(value) or value < 0 then
		recover(ctx, "Points", value)
		return 0
	end
	local whole = math.floor(value)
	if whole > ctx.Opts.MaxBalance then
		recover(ctx, "Points", value)
		return ctx.Opts.MaxBalance
	end
	if whole == 0 then
		return 0 -- -0 도 0 으로
	end
	return whole
end

-- { [id] = true } 집합. 값이 true 인 올바른 키만 남기고 false 는 조용히 버리며 나머지는 손상으로 기록한다
local function sanitizeUnlocked(ctx: Ctx, value: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	if value == nil then
		return out
	end
	if type(value) ~= "table" then
		recover(ctx, "Unlocked", value)
		return out
	end
	for _, key in sortedKeys(value) do
		local item = value[key]
		if isGoodKey(key) then
			if item == true then
				out[key] = true
			elseif item ~= false then
				recover(ctx, "Unlocked." .. key, item)
			end
		else
			recover(ctx, "Unlocked." .. tostring(key), item)
		end
	end
	return out
end

local function sanitizeUpgrades(ctx: Ctx, value: any): { [string]: { [string]: number } }
	local out: { [string]: { [string]: number } } = {}
	if value == nil then
		return out
	end
	if type(value) ~= "table" then
		recover(ctx, "MonsterUpgrades", value)
		return out
	end
	for _, monsterId in sortedKeys(value) do
		local levels = value[monsterId]
		if not isGoodKey(monsterId) then
			recover(ctx, "MonsterUpgrades." .. tostring(monsterId), levels)
		elseif type(levels) ~= "table" then
			recover(ctx, "MonsterUpgrades." .. monsterId, levels)
		else
			local cleaned: { [string]: number } = {}
			for _, upgradeId in sortedKeys(levels) do
				local level = levels[upgradeId]
				if isGoodKey(upgradeId) and isFiniteNumber(level) and level >= 0 then
					cleaned[upgradeId] = math.floor(level)
				else
					recover(ctx, "MonsterUpgrades." .. monsterId .. "." .. tostring(upgradeId), level)
				end
			end
			out[monsterId] = cleaned
		end
	end
	return out
end

local function sanitizeClans(ctx: Ctx, value: any): { [string]: string }
	local out: { [string]: string } = {}
	if value == nil then
		return out
	end
	if type(value) ~= "table" then
		recover(ctx, "ClanIds", value)
		return out
	end
	for _, faction in sortedKeys(value) do
		local clanId = value[faction]
		if isGoodKey(faction) and isGoodKey(clanId) then
			out[faction] = clanId
		else
			recover(ctx, "ClanIds." .. tostring(faction), clanId)
		end
	end
	return out
end

local function sanitizeStats(ctx: Ctx, value: any): Stats
	local fresh = ProfileSchema.new(ctx.Opts.Now).Stats
	if value == nil then
		return fresh
	end
	if type(value) ~= "table" then
		recover(ctx, "Stats", value)
		return fresh
	end
	local out: { [string]: any } = fresh :: any
	for _, name in STAT_ORDER do
		local item = value[name]
		if item ~= nil then
			if isFiniteNumber(item) and item >= 0 then
				out[name] = if STAT_IS_COUNT[name] then math.floor(item) else item
			else
				recover(ctx, "Stats." .. name, item)
			end
		end
	end
	-- 알 수 없는 통계 필드도 지우지 않는다(더 새로운 서버가 덧붙였을 수 있다)
	for _, key in sortedKeys(value) do
		if table.find(STAT_ORDER, key) == nil then
			local item = value[key]
			if isGoodKey(key) and ProfileSchema.isSerializable(item) then
				out[key] = deepCopy(item)
			else
				recover(ctx, "Stats." .. tostring(key), item)
			end
		end
	end
	return out :: any
end

-- 이미 있던 Recovered 를 이어받는다(항목 수 상한 안이든 아니든 지우지 않는다)
local function inheritRecovered(ctx: Ctx, value: any)
	if value == nil then
		return
	end
	if type(value) ~= "table" then
		recover(ctx, "Recovered", value)
		return
	end
	for _, key in sortedKeys(value) do
		ctx.Recovered[toValidUtf8(tostring(key))] = toRecoverable(value[key], ctx.Opts.MaxRecoveredBytes)
		ctx.Entries += 1
	end
end

-- 저장소에서 읽은 값(손상됐을 수 있음)을 안전한 Profile 로 만든다. 입력을 변경하지 않고 항상 새 테이블을 돌려준다. 오류를 던지지 않는다.
-- raw == nil 이면 새 프로필(report.WasNew). 규칙은 머리말(보존 원칙)과 같다. 반드시 지켜야 하는 것:
--   Points = 유한한 수의 내림, 0~MaxBalance 로 제한(NaN·음수·문자열이면 0 + Recovered["Points"]) / Unlocked 는 값이 true 인 문자열 키만 /
--   MonsterUpgrades 레벨은 0 이상의 정수 / ClanIds 값은 문자열 / Stats 숫자 필드는 유한한 0 이상 / 결과는 isSerializable 을 통과한다.
function ProfileSchema.sanitize(raw: any, opts: SanitizeOptions): (Profile, Report)
	local report: Report = {
		FromVersion = 0,
		Migrated = false,
		FutureVersion = false,
		Repaired = {},
		UnknownFields = {},
		RecoveredDropped = 0,
		WasNew = false,
	}
	local profile = ProfileSchema.new(opts.Now)
	local ctx: Ctx = { Opts = opts, Report = report, Recovered = profile.Recovered, Entries = 0 }

	if raw == nil then
		report.WasNew = true
		report.FromVersion = ProfileSchema.CURRENT_VERSION
		return profile, report
	end
	if type(raw) ~= "table" then
		recover(ctx, ROOT_PATH, raw)
		return profile, report
	end

	-- 저장할 수 없는 키(숫자·UTF-8 아님)를 가진 항목은 Recovered 로 옮긴다
	local fields: { [string]: any } = {}
	local badKeys: { [string]: any } = {}
	local hasBadKeys = false
	for key, item in raw do
		if type(key) == "string" and utf8.len(key) ~= nil then
			fields[key] = item
		else
			badKeys[toValidUtf8(tostring(key))] = item
			hasBadKeys = true
		end
	end

	-- 이미 있던 Recovered 를 먼저 이어받아야 항목 수 상한이 맞다
	inheritRecovered(ctx, fields.Recovered)
	if hasBadKeys then
		recover(ctx, BAD_KEYS_PATH, badKeys)
	end

	-- 버전·마이그레이션
	local fromVersion = readVersion(fields)
	if fields.Version ~= nil and not (isWholeNumber(fields.Version) and fields.Version >= 0) then
		recover(ctx, "Version", fields.Version)
	end
	report.FromVersion = fromVersion
	local working = fields
	local versionOut = fromVersion -- 미래 버전·마이그레이션 실패일 때는 읽은 버전 그대로(다음 접속에서 다시 시도)
	if fromVersion > ProfileSchema.CURRENT_VERSION then
		report.FutureVersion = true -- 더 새로운 서버의 데이터: 다운그레이드하지 않는다
	else
		local input = fields
		if fields.Version ~= nil and fields.Version ~= fromVersion then
			input = table.clone(fields)
			input.Version = nil -- 이상한 Version 은 "옛 데이터"로 보고 0 부터 시작
		end
		local migratedOk, migrated, _, ran = pcall(ProfileSchema.migrate, input)
		if migratedOk and type(migrated) == "table" then
			working = migrated
			versionOut = readVersion(working)
			report.Migrated = (ran :: number) > 0
		else
			recover(ctx, MIGRATION_PATH, tostring(migrated)) -- 마이그레이션 없이 그대로 정리한다
		end
	end
	profile.Version = versionOut

	-- 알려진 필드
	profile.Points = sanitizePoints(ctx, working.Points)
	profile.Unlocked = sanitizeUnlocked(ctx, working.Unlocked)
	profile.MonsterUpgrades = sanitizeUpgrades(ctx, working.MonsterUpgrades)
	profile.ClanIds = sanitizeClans(ctx, working.ClanIds)
	profile.Stats = sanitizeStats(ctx, working.Stats)

	-- 알 수 없는 최상위 필드는 그대로 보존한다
	local out: { [string]: any } = profile :: any
	for _, key in sortedKeys(working) do
		if KNOWN_FIELDS[key] == nil then
			local item = working[key]
			if ProfileSchema.isSerializable(item) then
				out[key] = deepCopy(item)
				table.insert(report.UnknownFields, key)
			else
				recover(ctx, key, item)
			end
		end
	end
	return profile, report
end

----------------------------------------------------------------------
-- 포인트 창구(프로필 포인트의 유일한 수정 함수)
----------------------------------------------------------------------

-- 포인트를 더한다(서버가 mutate 안에서 호출). amount 는 정수여야 하며(아니면 0 처리), 잔액은 maxBalance 로 잘린다.
-- 반환: 실제로 더해진 양. Stats.PointsEarned 도 그만큼 올린다.
function ProfileSchema.creditPoints(profile: Profile, amount: number, maxBalance: number): number
	if not isWholeNumber(amount) or amount <= 0 or not isFiniteNumber(maxBalance) then
		return 0
	end
	local room = math.floor(maxBalance) - profile.Points
	if room <= 0 then
		return 0
	end
	local added = math.min(amount, room)
	profile.Points += added
	profile.Stats.PointsEarned += added
	return added
end

-- 잔액이 minPoints 보다 적으면 minPoints(maxBalance 로 제한)까지 채운다(Studio 시험용 시작 포인트, Config.Debug.StudioStartPoints). Stats.PointsEarned 는 올리지 않는다.
-- 반환: 실제로 늘어난 양(0 이상). minPoints 가 비정상(NaN·음수·무한대)이면 0. 서비스가 프로필 필드를 직접 대입하지 않으려고 둔 창구다.
function ProfileSchema.ensureMinPoints(profile: Profile, minPoints: number, maxBalance: number): number
	if not isFiniteNumber(minPoints) or minPoints < 0 or not isFiniteNumber(maxBalance) then
		return 0
	end
	local target = math.min(math.floor(minPoints), math.floor(maxBalance))
	if profile.Points >= target then
		return 0
	end
	local added = target - profile.Points
	profile.Points = target
	return added
end

-- 포인트를 쓴다. amount 가 양의 정수이고 잔액이 충분하면 차감하고(Stats.PointsSpent 증가) true, 아니면 아무것도 바꾸지 않고 false.
function ProfileSchema.spendPoints(profile: Profile, amount: number): boolean
	if not isWholeNumber(amount) or amount <= 0 or profile.Points < amount then
		return false
	end
	profile.Points -= amount
	profile.Stats.PointsSpent += amount
	return true
end

----------------------------------------------------------------------
-- 클랜 포인터 창구(2b단계, docs/stages/stage-2b.md §3.5, D-042)
----------------------------------------------------------------------

-- profile.ClanIds[faction] 의 유일한 수정 함수(서비스가 DataService.mutate 안에서 부른다. 필드를 직접 대입하지 않는다).
-- 비교 후 교체(CAS): 현재 값이 expected 와 같을 때만 new 로 바꾼다(expected/new 가 nil 이면 "비어 있음"/"지움").
--   faction 은 길이 1 이상의 올바른 UTF-8 문자열, new 는 nil 이거나 올바른 키 문자열(sanitize 의 isGoodKey 와 같은 기준)이어야 한다. 아니면 아무것도 바꾸지 않고 false.
--   현재 값 ≠ expected 면 false(바꾸지 않음). 현재 값 == new 면 true 지만 바꾼 것이 없다(두 번째 반환값 changed == false).
-- 반환: (성공 여부, 실제로 바뀌었는가). 알 수 없는 진영 키도 형식이 맞으면 다룬다(D-032 보존 원칙과 같다 — 진영 3값 검증은 서비스가 한다).
function ProfileSchema.setClanId(profile: Profile, faction: string, expected: string?, new: string?): (boolean, boolean)
	if type(profile) ~= "table" or type(profile.ClanIds) ~= "table" then
		return false, false
	end
	if not isGoodKey(faction) then
		return false, false
	end
	if (expected ~= nil and type(expected) ~= "string") or (new ~= nil and not isGoodKey(new)) then
		return false, false
	end
	local current = profile.ClanIds[faction]
	if current ~= expected then
		return false, false
	end
	if current == new then
		return true, false
	end
	profile.ClanIds[faction] = new
	return true, true
end

----------------------------------------------------------------------
-- 클라이언트 보기
----------------------------------------------------------------------

-- 클라이언트 보기를 만든다(깊은 복사: 프로필이 나중에 바뀌어도 영향 없음). 알 수 없는 필드·Recovered·Stats 는 넣지 않는다.
function ProfileSchema.clientView(profile: Profile, seq: number): ClientView
	return {
		Seq = seq,
		Points = profile.Points,
		Unlocked = deepCopy(profile.Unlocked),
		MonsterUpgrades = deepCopy(profile.MonsterUpgrades),
		ClanIds = deepCopy(profile.ClanIds),
	}
end

-- 클라이언트가 받은 값을 합친다(진영 인원 집계 FactionUiState.mergeSnapshot 과 같은 방식).
-- incoming 이 올바른 형식(Seq 유한, Points 유한한 수 ≥ 0, Unlocked/MonsterUpgrades/ClanIds 테이블)이고 (current == nil 또는 incoming.Seq > current.Seq)이면
-- incoming 의 깊은 복사본을, 아니면 current 를 같은 테이블 그대로(복사 아님) 돌려준다 → 호출자는 merged ~= current 로 "바뀌었는가"를 안다.
function ProfileSchema.mergeClientView(current: ClientView?, incoming: any): ClientView?
	if type(incoming) ~= "table" then
		return current
	end
	local fields = incoming :: { [string]: any }
	local seq = fields.Seq
	if not isFiniteNumber(seq) then
		return current
	end
	local points = fields.Points
	if not isFiniteNumber(points) or points < 0 then
		return current
	end
	if
		type(fields.Unlocked) ~= "table"
		or type(fields.MonsterUpgrades) ~= "table"
		or type(fields.ClanIds) ~= "table"
	then
		return current
	end
	-- current 의 Seq 가 망가져 있으면(있을 수 없지만) 비교할 수 없으므로 새 값을 받는다.
	if current ~= nil and isFiniteNumber(current.Seq) and not (seq > current.Seq) then
		return current
	end
	return {
		Seq = seq,
		Points = points,
		Unlocked = deepCopy(fields.Unlocked),
		MonsterUpgrades = deepCopy(fields.MonsterUpgrades),
		ClanIds = deepCopy(fields.ClanIds),
	}
end

return ProfileSchema
