--!strict
-- [순수] 클랜·채널 이름 규칙 + DataStore 키 만들기. 계약: docs/stages/stage-2b.md §3.1 (D-043).
-- require·Roblox 전역 금지. 설정(Config.Clan 섹션)은 인자로 받는다. utf8·bit32 는 Luau 표준 라이브러리라 쓸 수 있다.
--
-- ■ 이름 규칙(validate)
--   1) 입력이 문자열이 아니거나 cfg.MaxInputBytes 바이트보다 길면 Invalid(파싱하지 않는다).
--   2) utf8 이 올바르지 않으면 NameBadChar.
--   3) 허용 문자 검사: 한글 음절(U+AC00~U+D7A3) · 영문 a-z A-Z · 숫자 0-9 · 공백(' ' U+0020 만) · '-' · '_'. 그 밖의 모든 코드포인트
--      (제어 문자, 보이지 않는 문자 U+200B~U+200F · U+2028~U+202F · U+2060~U+206F · U+FEFF, 양방향 제어 문자 U+202A~U+202E · U+2066~U+2069,
--      탭·줄바꿈, 전각 공백, 이모지 …)는 NameBadChar. (허용 목록 방식이라 위 목록은 예시일 뿐이다.)
--   4) 정리: 앞뒤 공백 제거, 연속 공백은 1개로(정리 결과가 저장되는 이름이다). 정리 뒤 길이가 0 이면 NameEmpty.
--   5) 길이(utf8 글자 수): 정리 뒤 cfg.Name 또는 cfg.ChannelName 의 MinLength 미만이면 NameTooShort, MaxLength 초과면 NameTooLong.
--   검사 순서: 1 → 2 → 3 → 4(NameEmpty) → 5. 코드는 ClanRules.Code 와 같은 문자열이다(스펙이 일치를 검사).
--
-- ■ 비교용 키(key)
--   정리된 이름에서 공백·'-'·'_' 를 모두 지우고 영문을 소문자로 바꾼 문자열("Red Fox" 와 "red-fox" 와 "REDFOX" 는 같은 키). 한글·숫자는 그대로.
--   키가 빈 문자열이 되는 이름(예: "- -")은 validate 가 NameBadChar 로 거부한다(글자 규칙을 통과해도 비교할 내용이 없다).
--
-- ■ 해시(hash) · 키 이름(claimKey / recordKey)
--   hash(key): 순수 64비트 비암호 해시(예: FNV-1a 두 개를 서로 다른 시드로 돌려 32비트 둘을 이어 붙임) → 소문자 16진 cfg.NameHashLength 글자.
--     bit32 로 구현한다. 32비트 곱셈은 2^53 을 넘어 정밀도를 잃을 수 있으니 16비트씩 나눠 곱하고 bit32.band 로 자른다. 같은 입력 → 같은 출력(결정적).
--   claimKey(cfg, faction, key) = cfg.NameKeyPrefix .. faction .. "_" .. hash(key) — 한글 이름이어도 길이가 고정이라 cfg.MaxKeyLength 를 넘지 않는다.
--     faction 은 영문 식별자(Names.Faction)여야 하며 아니면 error(내부 불변식).
--   recordKey(cfg, clanId) = clanId (클랜 ID 가 곧 키).
--   해시 충돌은 이 모듈이 아니라 선점 레코드에 같이 저장하는 NameKey 비교로 ClanRules.claimName 이 감지한다.
--
-- ■ 클랜 ID
--   newClanId(cfg, guid): cfg.RecordKeyPrefix .. guid (guid 는 중괄호 없는 GenerateGUID(false) 결과). 길이가 cfg.MaxKeyLength 를 넘으면 error.
--   isClanId(cfg, value): 문자열이고 RecordKeyPrefix 로 시작하며 prefix 뒤가 1글자 이상, 전체 길이 ≤ cfg.MaxKeyLength, 문자는 [A-Za-z0-9_-] 만.
--     리모트로 받은 클랜 ID 문자열의 형식 검사에 쓴다(외부 입력이므로 오류를 던지지 않고 false).
--   isChannelId(cfg, value): ChannelIdPrefix + 1자리 이상 10진 숫자(길이 ≤ 16)

local ClanName = {}

export type NameLimits = { MinLength: number, MaxLength: number }
export type Config = {
	Name: NameLimits,
	ChannelName: NameLimits,
	MaxInputBytes: number,
	RecordKeyPrefix: string,
	NameKeyPrefix: string,
	ChannelIdPrefix: string,
	NameHashLength: number,
	MaxKeyLength: number,
}

-- ClanRules.Code 의 부분집합(같은 문자열)
ClanName.Code = table.freeze({
	Ok = "Ok",
	Invalid = "Invalid",
	NameEmpty = "NameEmpty",
	NameTooShort = "NameTooShort",
	NameTooLong = "NameTooLong",
	NameBadChar = "NameBadChar",
})

-- 규칙의 고정 글자(사양 문장이 정한 문자 집합 — 게임플레이 수치가 아니라 문자 규칙이다)
local HANGUL_FIRST = 0xAC00 -- 한글 음절 시작(U+AC00)
local HANGUL_LAST = 0xD7A3 -- 한글 음절 끝(U+D7A3)
local SPACE = 0x20
local HYPHEN = 0x2D
local UNDERSCORE = 0x5F

-- 채널 ID 전체 길이 상한(접두어 + 숫자). 계약: ChannelIdPrefix + 1자리 이상 10진 숫자(길이 ≤ 16)
local CHANNEL_ID_MAX_LENGTH = 16

-- 해시: 32비트 FNV-1a 두 개(서로 다른 시드·순서)를 이어 붙인 64비트. 첫 절반은 표준 FNV-1a 32(오프셋 0x811C9DC5, 소수 0x01000193)와 같다.
local FNV_PRIME_HIGH = 0x0100 -- 0x01000193 의 위 16비트
local FNV_PRIME_LOW = 0x0193 -- 0x01000193 의 아래 16비트
local FNV_SEED_FIRST = 0x811C9DC5
local FNV_SEED_SECOND = 0x9E3779B9 -- 두 번째 해시의 시드(황금비 상수)
local HASH_HEX_MAX = 16 -- 64비트 = 16진 16글자
local TWO_16 = 65536
local TWO_32 = 4294967296

local function isNonEmptyString(value: any): boolean
	return type(value) == "string" and value ~= ""
end

local function isAllowedCodepoint(code: number): boolean
	return (code >= HANGUL_FIRST and code <= HANGUL_LAST)
		or (code >= 0x61 and code <= 0x7A) -- a-z
		or (code >= 0x41 and code <= 0x5A) -- A-Z
		or (code >= 0x30 and code <= 0x39) -- 0-9
		or code == SPACE
		or code == HYPHEN
		or code == UNDERSCORE
end

-- 32비트 곱셈(mod 2^32)을 16비트씩 나눠서 한다(double 의 정밀도 2^53 을 넘지 않게)
local function mulPrime(h: number): number
	local low = bit32.band(h, 0xFFFF)
	local high = bit32.rshift(h, 16)
	local cross = bit32.band(high * FNV_PRIME_LOW + low * FNV_PRIME_HIGH, 0xFFFF)
	return (low * FNV_PRIME_LOW + cross * TWO_16) % TWO_32
end

local function fnv1a(text: string, seed: number, reverse: boolean): number
	local h = seed
	local length = #text
	for i = 1, length do
		local index = if reverse then length - i + 1 else i
		h = mulPrime(bit32.bxor(h, string.byte(text, index)))
	end
	return h
end

-- kind: "Clan" | "Channel"(채널 이름은 cfg.ChannelName 한도). 반환: (ok, 정리된 이름 또는 nil, 코드)
function ClanName.validate(cfg: Config, raw: any, kind: string): (boolean, string?, string)
	local Code = ClanName.Code
	assert(kind == "Clan" or kind == "Channel", "ClanName.validate: kind 는 Clan 또는 Channel")
	local limits = if kind == "Channel" then cfg.ChannelName else cfg.Name
	-- 1) 파싱 전 거절
	if type(raw) ~= "string" or #raw > cfg.MaxInputBytes then
		return false, nil, Code.Invalid
	end
	-- 2) utf8
	if utf8.len(raw) == nil then
		return false, nil, Code.NameBadChar
	end
	-- 3) 허용 목록
	for _, code in utf8.codes(raw) do
		if not isAllowedCodepoint(code) then
			return false, nil, Code.NameBadChar
		end
	end
	-- 4) 정리: 앞뒤 공백 제거, 연속 공백 1개로
	local cleaned = string.gsub(string.gsub(raw, "^ +", ""), " +$", "")
	cleaned = string.gsub(cleaned, " +", " ")
	if cleaned == "" then
		return false, nil, Code.NameEmpty
	end
	-- 5) 길이(글자 수)
	local length = utf8.len(cleaned) :: number
	if length < limits.MinLength then
		return false, nil, Code.NameTooShort
	end
	if length > limits.MaxLength then
		return false, nil, Code.NameTooLong
	end
	-- 비교할 내용이 없는 이름("- -")은 거부한다(마지막에 검사하므로 길이 코드가 우선한다)
	if ClanName.key(cleaned) == "" then
		return false, nil, Code.NameBadChar
	end
	return true, cleaned, Code.Ok
end

-- 정리된 이름 → 비교용 키(위 규칙). 정리되지 않은 입력도 같은 결과가 나와야 한다(공백·'-'·'_' 제거, 소문자).
function ClanName.key(cleaned: string): string
	local stripped = string.gsub(cleaned, "[ %-_]", "")
	local lowered = string.gsub(stripped, "[A-Z]", string.lower)
	return lowered
end

function ClanName.hash(key: string, hexLength: number): string
	assert(
		type(hexLength) == "number"
			and hexLength >= 1
			and hexLength <= HASH_HEX_MAX
			and hexLength == math.floor(hexLength),
		"ClanName.hash: hexLength 는 1~16 의 정수여야 한다"
	)
	local text = string.format("%08x%08x", fnv1a(key, FNV_SEED_FIRST, false), fnv1a(key, FNV_SEED_SECOND, true))
	return string.sub(text, 1, hexLength)
end

function ClanName.claimKey(cfg: Config, faction: string, key: string): string
	if type(faction) ~= "string" or string.match(faction, "^%a%w*$") == nil then
		error("ClanName.claimKey: 진영은 영문 식별자여야 한다: " .. tostring(faction), 2)
	end
	if type(key) ~= "string" then
		error("ClanName.claimKey: key 는 문자열이어야 한다", 2)
	end
	local result = cfg.NameKeyPrefix .. faction .. "_" .. ClanName.hash(key, cfg.NameHashLength)
	if #result > cfg.MaxKeyLength then
		error("ClanName.claimKey: DataStore 키가 너무 길다: " .. result, 2)
	end
	return result
end

function ClanName.recordKey(_cfg: Config, clanId: string): string
	return clanId
end

function ClanName.newClanId(cfg: Config, guid: string): string
	if not isNonEmptyString(guid) then
		error("ClanName.newClanId: guid 는 비어 있지 않은 문자열이어야 한다", 2)
	end
	local id = cfg.RecordKeyPrefix .. guid
	if #id > cfg.MaxKeyLength then
		error("ClanName.newClanId: 클랜 ID 가 키 길이 한도를 넘는다: " .. id, 2)
	end
	return id
end

function ClanName.isClanId(cfg: Config, value: any): boolean
	if type(value) ~= "string" then
		return false
	end
	local prefixLength = #cfg.RecordKeyPrefix
	if #value <= prefixLength or #value > cfg.MaxKeyLength then
		return false
	end
	if string.sub(value, 1, prefixLength) ~= cfg.RecordKeyPrefix then
		return false
	end
	return string.match(value, "^[%w_%-]+$") ~= nil
end

function ClanName.isChannelId(cfg: Config, value: any): boolean
	if type(value) ~= "string" then
		return false
	end
	local prefixLength = #cfg.ChannelIdPrefix
	if #value <= prefixLength or #value > CHANNEL_ID_MAX_LENGTH then
		return false
	end
	if string.sub(value, 1, prefixLength) ~= cfg.ChannelIdPrefix then
		return false
	end
	return string.match(string.sub(value, prefixLength + 1), "^%d+$") ~= nil
end

return ClanName
