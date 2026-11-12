--!strict
-- [순수] 클랜·채널 이름·ID 규칙. 계약: docs/stages/stage-2b.md §3.1 (D-043).
-- require·Roblox 전역 금지. 설정(Config.Clan 섹션)은 인자로 받는다. utf8 은 Luau 표준 라이브러리라 쓸 수 있다.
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
	ChannelIdPrefix: string,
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
