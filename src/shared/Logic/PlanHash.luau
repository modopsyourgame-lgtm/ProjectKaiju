--!strict
-- [순수] 계획 해시(3a단계 plan). 계약: docs/stages/stage-3a.md §3.9, 결정 D-055.
--
-- 계획 테이블 전체를 "정규화된 순서"로 훑어 32비트 FNV-1a 두 개(다른 초기값)를 이어 붙인 16자리 소문자 16진 문자열을 만든다.
-- 정규화: 문자열 키 테이블은 키를 정렬해서 순회(pairs 순서 무관), 배열은 순서대로, 숫자는 string.format("%.3f")(정수면 "%d"), 불리언·문자열은 그대로,
-- 타입 태그를 섞어서 문자열 "1" 과 숫자 1 이 다른 해시가 되게 한다. 해시 대상에서 최상위 키 "Hash" 는 제외한다. 함수·스레드가 있으면 오류.
-- Roblox·Lune 어디서나 같아야 한다(중간 곱셈은 16비트로 쪼개 2^53 미만 유지).
--
-- 토큰 형식(바이트열에 이어 붙인다): 숫자 "n<값>;", 문자열 "s<길이>:<내용>", 불리언 "b1;"/"b0;", 배열 "[<개수>:" … "]", 맵 "{<개수>:" (키 토큰, 값 토큰)… "}".
-- 길이·개수 접두어가 있어서 서로 다른 구조가 같은 바이트열이 되지 않는다. 빈 테이블은 배열·맵 구분 없이 "[0:]" 이다.

local PlanHash = {}

local TWO32 = 4294967296
local TWO24 = 16777216
local FNV_PRIME_LOW = 403 -- FNV 소수 16777619 = 2^24 + 403
local OFFSET_A = 2166136261 -- 0x811C9DC5 (표준 FNV-1a 초기값)
local OFFSET_B = 2870177450 -- 두 번째 해시의 초기값(A 와 다른 임의의 32비트 값)

local STRING_FORMAT = string.format
local STRING_BYTE = string.byte

type State = { a: number, b: number }

-- 바이트 하나를 두 해시에 섞는다(상태 테이블을 직접 갱신). 기준 구현이자 시험용.
local function mix(state: State, byte: number)
	local a = bit32.bxor(state.a, byte)
	state.a = ((a % 256) * TWO24 + a * FNV_PRIME_LOW) % TWO32
	local b = bit32.bxor(state.b, byte)
	state.b = ((b % 256) * TWO24 + b * FNV_PRIME_LOW) % TWO32
end

local function feed(state: State, text: string)
	local a, b = state.a, state.b
	for i = 1, #text do
		local byte = STRING_BYTE(text, i)
		a = bit32.bxor(a, byte)
		a = ((a % 256) * TWO24 + a * FNV_PRIME_LOW) % TWO32
		b = bit32.bxor(b, byte)
		b = ((b % 256) * TWO24 + b * FNV_PRIME_LOW) % TWO32
	end
	state.a, state.b = a, b
end

-- 숫자 → 고정 형식 문자열. 정수는 "%d", 그 밖은 "%.3f"(-0.000 은 0.000). NaN·무한대는 nil(호출자가 경로와 함께 오류를 낸다).
local function numberText(value: number): string?
	if value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	if value == math.floor(value) and math.abs(value) < 9007199254740992 then
		return STRING_FORMAT("%d", value)
	end
	local text = STRING_FORMAT("%.3f", value)
	if text == "-0.000" then
		return "0.000"
	end
	return text
end

-- 키 정렬 규칙: 숫자 키가 문자열 키보다 앞, 같은 종류끼리는 값 순서
local function keyLess(a: any, b: any): boolean
	local ta, tb = type(a), type(b)
	if ta ~= tb then
		return ta == "number"
	end
	return a < b
end

-- 오류 메시지용 경로: 노드마다 문자열을 만들면 느리므로(문자열 생성·보관 비용) 키 스택에 쌓아 두고 오류가 날 때만 글자로 바꾼다.
type Walk = { Keys: { any }, Depth: number, Active: { [any]: boolean } }

local function pathText(w: Walk): string
	local parts = { "plan" }
	for i = 1, w.Depth do
		local key = w.Keys[i]
		table.insert(parts, if type(key) == "number" then "[" .. key .. "]" else "." .. tostring(key))
	end
	return table.concat(parts)
end

local walk: (State, any, Walk) -> ()

local function walkTable(state: State, value: { [any]: any }, w: Walk)
	if w.Active[value] then
		error("PlanHash.of: 순환 참조가 있다: " .. pathText(w))
	end
	if getmetatable(value :: any) ~= nil then
		error("PlanHash.of: 메타테이블이 있는 테이블은 해시할 수 없다: " .. pathText(w))
	end
	w.Active[value] = true

	local count = 0
	for _ in value do
		count += 1
	end
	-- 1..n 연속 정수 키만 있으면 배열
	if #value == count then
		feed(state, "[")
		feed(state, STRING_FORMAT("%d", count))
		feed(state, ":")
		for i = 1, count do
			w.Depth += 1
			w.Keys[w.Depth] = i
			walk(state, value[i], w)
			w.Depth -= 1
		end
		feed(state, "]")
	else
		local keys: { any } = {}
		for key in value do
			local kind = type(key)
			if kind ~= "string" and kind ~= "number" then
				error("PlanHash.of: 키는 문자열 또는 숫자여야 한다(" .. kind .. "): " .. pathText(w))
			end
			table.insert(keys, key)
		end
		table.sort(keys, keyLess)
		feed(state, "{")
		feed(state, STRING_FORMAT("%d", count))
		feed(state, ":")
		for _, key in keys do
			-- 키 자체도 값처럼 토큰으로 섞는다(숫자 키와 같은 문자열 키가 다르게)
			if type(key) == "number" then
				feed(state, "n")
				local text = numberText(key)
				if text == nil then
					error("PlanHash.of: 유한하지 않은 숫자(NaN/inf) 키가 있다: " .. pathText(w))
				end
				feed(state, text)
				feed(state, ";")
			else
				feed(state, "s")
				feed(state, STRING_FORMAT("%d", #key))
				feed(state, ":")
				feed(state, key)
			end
			w.Depth += 1
			w.Keys[w.Depth] = key
			walk(state, value[key], w)
			w.Depth -= 1
		end
		feed(state, "}")
	end
	w.Active[value] = nil
end

walk = function(state: State, value: any, w: Walk)
	local kind = type(value)
	if kind == "number" then
		feed(state, "n")
		local text = numberText(value)
		if text == nil then
			error("PlanHash.of: 유한하지 않은 숫자(NaN/inf)가 있다: " .. pathText(w))
		end
		feed(state, text)
		feed(state, ";")
	elseif kind == "string" then
		feed(state, "s")
		feed(state, STRING_FORMAT("%d", #value))
		feed(state, ":")
		feed(state, value)
	elseif kind == "boolean" then
		feed(state, if value then "b1;" else "b0;")
	elseif kind == "table" then
		walkTable(state, value, w)
	else
		error("PlanHash.of: 해시할 수 없는 값(" .. kind .. "): " .. pathText(w))
	end
end

-- 계획의 해시. 최상위 키 "Hash" 는 제외한다. 반환: 16자리 소문자 16진
function PlanHash.of(plan: any): string
	if type(plan) ~= "table" then
		error("PlanHash.of: plan 은 테이블이어야 한다: " .. type(plan))
	end
	local state: State = { a = OFFSET_A, b = OFFSET_B }
	local keys: { any } = {}
	for key in plan do
		if key ~= "Hash" then
			if type(key) ~= "string" then
				error("PlanHash.of: 최상위 키는 문자열이어야 한다: " .. tostring(key))
			end
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	local w: Walk = { Keys = {}, Depth = 0, Active = { [plan] = true } }
	feed(state, "{")
	feed(state, STRING_FORMAT("%d", #keys))
	feed(state, ":")
	for _, key in keys do
		feed(state, "s")
		feed(state, STRING_FORMAT("%d", #key))
		feed(state, ":")
		feed(state, key)
		w.Depth = 1
		w.Keys[1] = key
		walk(state, plan[key], w)
	end
	w.Depth = 0
	feed(state, "}")
	return STRING_FORMAT("%08x%08x", state.a, state.b)
end

-- 시험용: 바이트열 하나의 해시(해시 규칙 자체를 확인할 때 쓴다)
function PlanHash.bytes(text: string): string
	local state: State = { a = OFFSET_A, b = OFFSET_B }
	feed(state, text)
	return STRING_FORMAT("%08x%08x", state.a, state.b)
end

-- mix 는 한 바이트씩 섞는 기준 구현이다(스펙이 feed 와 같은 결과인지 비교한다)
function PlanHash.bytesReference(text: string): string
	local state: State = { a = OFFSET_A, b = OFFSET_B }
	for i = 1, #text do
		mix(state, STRING_BYTE(text, i))
	end
	return STRING_FORMAT("%08x%08x", state.a, state.b)
end

return PlanHash
