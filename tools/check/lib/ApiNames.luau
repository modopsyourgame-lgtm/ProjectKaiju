--!nonstrict
-- [도구 B · 순수 로직] 존재하지 않는 Roblox API 이름 의심 탐지.
-- 파일·프로세스에 접근하지 않고 문자열/테이블만 받는다(스펙은 가짜 roblox.yml 구조와 가짜 소스 문자열로 검증한다).
-- 실행 스크립트(파일 읽기·출력·종료 코드): tools/check/apinames.luau
--
-- 아이디어: Luau 소스에서 주석·문자열을 지운 뒤 ".이름" 멤버 접근과 ":이름(" 메서드 호출을 모은다.
-- 그 이름이 아래 셋 중 어디에도 없으면 환각(존재하지 않는 API)이거나 오타일 가능성이 높다고 보고한다.
--   (1) 알려진 이름   roblox.yml(structs·roblox_classes·globals) + Luau 표준 라이브러리
--   (2) 저장소 정의   저장소 코드가 스스로 정의한 이름(함수·테이블 필드·타입 필드·지역 변수·매개변수·타입 이름·파일 이름)
--   (3) 허용 목록     tools/check/apinames_allow.txt (roblox.yml 에 없는 실제 API 를 이유와 함께 등록)
--
-- 한계: 값의 타입을 모르므로 "이 이름이 어딘가에는 존재한다"까지만 확인한다(Players:LoadCharacter 처럼 클래스가 틀린 경우는 못 잡는다).
-- 이름 집합은 일부러 넓게 잡는다(오탐 0 이 목표, docs/stages/stage-1.md §11.2). 그래서 지역 변수·매개변수 이름도 정의로 치고,
-- 저장소 어딘가에 같은 이름이 있으면 통과한다(예: local health 가 있으면 .health 오타는 가려진다).
-- 단, "x.y = 값" 대입은 x 가 이 파일에서 만든 테이블일 때만 y 를 정의로 인정한다
-- (part.Anchord = true 같은 속성 오타가 스스로를 정의해 버리는 것을 막기 위해). 앞에 . 이나 : 가 붙은 이름도 정의로 안 친다.

local ApiNames = {}

export type Token = { Kind: string, Text: string, Line: number } -- Kind: "name" | "number" | "string" | "op"
export type Access = { Name: string, Line: number, Kind: string } -- Kind: "." (멤버 접근) | ":" (메서드 호출)
export type SourceFile = { Path: string, Source: string }
export type Problem = { Path: string, Line: number, Kind: string, Name: string }
export type AllowEntry = { Name: string, Line: number, Reason: string }
export type AllowList = {
	Names: { [string]: boolean },
	Entries: { AllowEntry },
	Problems: { { Line: number, Message: string } }, -- 형식 오류(검사 실패 사유)
	Duplicates: { AllowEntry }, -- 같은 이름이 또 나온 줄(참고용)
}

----------------------------------------------------------------------
-- 공통 도구
----------------------------------------------------------------------

local function isIdentifier(value: any): boolean
	return type(value) == "string" and string.match(value, "^[%a_][%w_]*$") ~= nil
end

local function countNewlines(text: string): number
	local _, count = string.gsub(text, "\n", "")
	return count
end

local function trim(text: string): string
	-- string.gsub 는 값을 둘(문자열, 치환 횟수) 돌려주므로 변수에 받아 첫 값만 쓴다
	local withoutLeading = string.gsub(text, "^%s+", "")
	local trimmed = string.gsub(withoutLeading, "%s+$", "")
	return trimmed
end

----------------------------------------------------------------------
-- 1. 알려진 이름 집합
----------------------------------------------------------------------

-- Luau 표준 라이브러리(string/table/math/os/utf8/bit32/coroutine/buffer/debug/vector)의 멤버.
-- roblox.yml 이 이미 담고 있지만(별도 출처), 이 목록이 있으면 yml 이 부실해도 표준 이름은 오탐이 나지 않는다.
local STDLIB_MEMBERS = {
	string = "byte char find format gmatch gsub len lower match pack packsize rep reverse split sub unpack upper",
	table = "clear clone concat create find foreach foreachi freeze getn insert isfrozen maxn move pack remove sort unpack",
	math = "abs acos asin atan atan2 ceil clamp cos cosh deg exp floor fmod frexp huge ldexp lerp log log10 map max min modf noise pi pow rad random randomseed round sign sin sinh sqrt tan tanh",
	os = "clock date difftime time",
	utf8 = "char charpattern codepoint codes graphemes len nfcnormalize nfdnormalize offset",
	bit32 = "arshift band bnot bor btest bxor byteswap countlz countrz extract lrotate lshift replace rrotate rshift",
	coroutine = "close create isyieldable resume running status wrap yield",
	buffer = "copy create fill fromstring len readf32 readf64 readi16 readi32 readi8 readstring readu16 readu32 readu8 tostring writef32 writef64 writei16 writei32 writei8 writestring writeu16 writeu32 writeu8",
	debug = "info profilebegin profileend resetmemorycategory setmemorycategory traceback",
	vector = "abs angle ceil clamp create cross dot floor magnitude max min normalize one sign zero",
}

-- Luau 전역 함수·변수(멤버로 보일 수 있는 형태: x: typeof(y) 같은 타입 표기가 메서드 호출처럼 읽히는 경우 등)
local STDLIB_GLOBALS =
	"assert collectgarbage error gcinfo getfenv getmetatable ipairs loadstring newproxy next pairs pcall print rawequal rawget rawlen rawset require select setfenv setmetatable tonumber tostring type typeof unpack warn xpcall _G _VERSION"

local function addWords(set: { [string]: boolean }, words: string)
	for word in string.gmatch(words, "%S+") do
		set[word] = true
	end
end

-- Luau 표준 라이브러리 이름 집합(새 테이블)
function ApiNames.standardLibraryNames(): { [string]: boolean }
	local set = {}
	for _, words in STDLIB_MEMBERS do
		addWords(set, words)
	end
	addWords(set, STDLIB_GLOBALS)
	return set
end

local function addName(set: { [string]: boolean }, value: any)
	if isIdentifier(value) then
		set[value] = true
	end
end

-- roblox.yml 을 serde.decode("yaml", …) 한 테이블(std)에서 알려진 이름 집합을 만든다.
--   structs         구조체 이름과 모든 멤버 이름('*' 제외)      예) BasePart, Anchored, FindFirstChild, Connect
--   roblox_classes  클래스 이름과 events·properties 이름         예) Players, PlayerAdded, CharacterAutoLoads
--   globals         점(.) 뒤의 이름                              예) Vector3.new → new, Enum.Material.Plastic → Material, Plastic
--   + Luau 표준 라이브러리 이름
-- 클래스 이름도 넣는 이유: game.Players, character.Humanoid 처럼 서비스·자식 이름으로 접근하기 때문이다.
-- 형식이 전혀 다르면(selene 버전이 바뀌어 구조가 달라진 경우 등) nil, 한국어 이유를 돌려준다.
function ApiNames.buildKnownNames(std: any): ({ [string]: boolean }?, string?)
	if type(std) ~= "table" then
		return nil,
			"roblox.yml 을 읽었지만 테이블이 아니다. selene generate-roblox-std 로 다시 만드세요"
	end
	local structs, classes, globals = std.structs, std.roblox_classes, std.globals
	if type(structs) ~= "table" and type(classes) ~= "table" and type(globals) ~= "table" then
		return nil,
			"roblox.yml 에 structs / roblox_classes / globals 가 하나도 없다(selene 버전 변경?). selene generate-roblox-std 로 다시 만들거나 도구를 점검하세요"
	end

	local known = ApiNames.standardLibraryNames()

	if type(structs) == "table" then
		for structName, members in structs do
			addName(known, structName)
			if type(members) == "table" then
				for memberName in members do
					if memberName ~= "*" then
						addName(known, memberName)
					end
				end
			end
		end
	end

	if type(classes) == "table" then
		for className, info in classes do
			addName(known, className)
			if type(info) == "table" then
				for _, list in { info.events, info.properties } do
					if type(list) == "table" then
						for _, name in list do
							addName(known, name)
						end
					end
				end
			end
		end
	end

	if type(globals) == "table" then
		for fullName in globals do
			if type(fullName) == "string" then
				local isFirst = true
				for part in string.gmatch(fullName, "[^%.]+") do
					if isFirst then
						isFirst = false
					else
						addName(known, part)
					end
				end
			end
		end
	end

	return known, nil
end

----------------------------------------------------------------------
-- 2. 주석·문자열 제거
----------------------------------------------------------------------

-- source 의 pos 에서 긴 괄호 "[=*[" 가 시작하면 "=" 의 개수(레벨)를, 아니면 nil 을 돌려준다.
local function longBracketLevel(source: string, pos: number): number?
	local equals = string.match(source, "^%[(=*)%[", pos)
	if equals == nil then
		return nil
	end
	return #equals
end

-- 짧은 문자열("…" 또는 '…')을 건너뛴다. pos 는 여는 따옴표 위치.
-- 돌려주는 값: 문자열 다음 위치, 문자열 안에서 이스케이프된 줄바꿈의 수(줄 번호 보존용).
-- 닫히지 않은 문자열은 줄 끝에서 끝낸다(오류를 던지지 않는다).
local function skipQuoted(source: string, pos: number, quote: string): (number, number)
	local length = #source
	local newlines = 0
	local stopPattern = "[\\\n" .. quote .. "]"
	local at = pos + 1
	while at <= length do
		local found = string.find(source, stopPattern, at)
		if found == nil then
			return length + 1, newlines
		end
		local char = string.sub(source, found, found)
		if char == quote then
			return found + 1, newlines
		elseif char == "\n" then
			return found, newlines
		end
		-- 백슬래시 이스케이프
		local escaped = string.sub(source, found + 1, found + 1)
		if escaped == "\n" then
			newlines += 1
			at = found + 2
		elseif escaped == "\r" and string.sub(source, found + 2, found + 2) == "\n" then
			newlines += 1
			at = found + 3
		elseif escaped == "z" then
			-- \z: 뒤따르는 공백(줄바꿈 포함)을 건너뛴다
			local spaces = string.match(source, "^%s*", found + 2) or ""
			newlines += countNewlines(spaces)
			at = found + 2 + #spaces
		else
			at = found + 2
		end
	end
	return length + 1, newlines
end

-- 주석과 문자열 내용을 지운다. 줄바꿈은 그대로 남겨서 줄 번호가 보존된다.
--   - 주석(--, --[[ ]], --[=[ ]=])은 공백 하나로
--   - 문자열("…", '…', [[…]], [=[…]=])은 빈 문자열 "" 하나로(:메서드"문자열" 같은 호출 형태를 알아볼 수 있게)
--   - 보간 문자열(`글자 {식} 글자`)은 글자 부분만 지우고 {식} 안의 코드는 남긴다
-- 닫히지 않은 주석·문자열은 끝까지 지운다(오류를 던지지 않는다).
function ApiNames.stripCommentsAndStrings(source: string): string
	local out = {}
	local length = #source
	local pos = 1
	local inInterpolated = false -- 보간 문자열의 글자 부분을 읽는 중인가
	local braceDepths = {} -- 보간 {식} 안에서 열린 { 의 수(중첩된 보간 문자열마다 하나)

	while pos <= length do
		if inInterpolated then
			local at = string.find(source, "[`{\\\n]", pos)
			if at == nil then
				break
			end
			local char = string.sub(source, at, at)
			if char == "`" then
				inInterpolated = false
				pos = at + 1
			elseif char == "{" then
				table.insert(out, " ")
				table.insert(braceDepths, 0)
				inInterpolated = false
				pos = at + 1
			elseif char == "\\" then
				if string.sub(source, at + 1, at + 1) == "\n" then
					table.insert(out, "\n")
				end
				pos = at + 2
			else
				table.insert(out, "\n")
				pos = at + 1
			end
		else
			local at = string.find(source, "[%-\"'`%[{}]", pos)
			if at == nil then
				table.insert(out, string.sub(source, pos))
				break
			end
			if at > pos then
				table.insert(out, string.sub(source, pos, at - 1))
			end
			local char = string.sub(source, at, at)
			pos = at + 1
			if char == "-" then
				if string.sub(source, at + 1, at + 1) ~= "-" then
					table.insert(out, "-")
				else
					local level = longBracketLevel(source, at + 2)
					if level ~= nil then
						local closer = "]" .. string.rep("=", level) .. "]"
						local _, closerEnd = string.find(source, closer, at + 2 + level + 2, true)
						local stop = closerEnd or length
						table.insert(out, " " .. string.rep("\n", countNewlines(string.sub(source, at, stop))))
						pos = stop + 1
					else
						table.insert(out, " ")
						pos = string.find(source, "\n", at, true) or (length + 1)
					end
				end
			elseif char == '"' or char == "'" then
				local nextPos, newlines = skipQuoted(source, at, char)
				table.insert(out, '""' .. string.rep("\n", newlines))
				pos = nextPos
			elseif char == "`" then
				table.insert(out, '""')
				inInterpolated = true
			elseif char == "[" then
				local level = longBracketLevel(source, at)
				if level == nil then
					table.insert(out, "[")
				else
					local closer = "]" .. string.rep("=", level) .. "]"
					local _, closerEnd = string.find(source, closer, at + level + 2, true)
					local stop = closerEnd or length
					table.insert(out, '""' .. string.rep("\n", countNewlines(string.sub(source, at, stop))))
					pos = stop + 1
				end
			elseif char == "{" then
				if #braceDepths > 0 then
					braceDepths[#braceDepths] += 1
				end
				table.insert(out, "{")
			elseif #braceDepths > 0 and braceDepths[#braceDepths] == 0 then
				-- 보간 {식} 의 닫는 중괄호: 다시 문자열 글자 부분으로
				table.remove(braceDepths)
				table.insert(out, " ")
				inInterpolated = true
			else
				if #braceDepths > 0 then
					braceDepths[#braceDepths] -= 1
				end
				table.insert(out, "}")
			end
		end
	end
	return table.concat(out)
end

----------------------------------------------------------------------
-- 3. 토큰화
----------------------------------------------------------------------

local THREE_CHAR_OPS = { ["..."] = true, ["..="] = true, ["//="] = true }
local TWO_CHAR_OPS = {
	[".."] = true,
	["::"] = true,
	["->"] = true,
	["=="] = true,
	["~="] = true,
	["<="] = true,
	[">="] = true,
	["+="] = true,
	["-="] = true,
	["*="] = true,
	["/="] = true,
	["%="] = true,
	["^="] = true,
	["//"] = true,
}

-- 숫자 리터럴 하나를 읽어 문자열로 돌려준다(1.5, .5, 0x1F, 1e-3, 1_000). "1..2" 의 ".." 는 숫자가 아니다.
local function readNumber(text: string, pos: number): string
	local radix = string.match(text, "^0[xX][%x_]*", pos) or string.match(text, "^0[bB][01_]*", pos)
	if radix ~= nil then
		return radix
	end
	local number = string.match(text, "^[%d_]*", pos) or ""
	local at = pos + #number
	if string.sub(text, at, at) == "." and string.sub(text, at + 1, at + 1) ~= "." then
		local fraction = string.match(text, "^%.[%d_]*", at) or ""
		number ..= fraction
		at += #fraction
	end
	local exponent = string.match(text, "^[eE][%+%-]?%d[%d_]*", at)
	if exponent ~= nil then
		number ..= exponent
	end
	return number
end

-- 주석·문자열을 지운 소스를 토큰으로 나눈다. 모든 토큰에 줄 번호가 붙는다.
-- 종류: name(키워드 포함), number, string(지워진 문자열 ""), op(구두점·연산자 — "." ":" "::" ".." "..." 를 구분한다)
function ApiNames.tokenize(stripped: string): { Token }
	local tokens = {}
	local line = 1
	local pos = 1
	local length = #stripped
	while pos <= length do
		local char = string.sub(stripped, pos, pos)
		if char == "\n" then
			line += 1
			pos += 1
		elseif string.find(char, "^%s") ~= nil then
			pos += 1
		else
			local word = string.match(stripped, "^[%a_][%w_]*", pos)
			if word ~= nil then
				table.insert(tokens, { Kind = "name", Text = word, Line = line })
				pos += #word
			elseif
				string.find(char, "^%d") ~= nil or (char == "." and string.find(stripped, "^%d", pos + 1) ~= nil)
			then
				local number = readNumber(stripped, pos)
				table.insert(tokens, { Kind = "number", Text = number, Line = line })
				pos += math.max(#number, 1)
			elseif char == '"' then
				local size = string.sub(stripped, pos + 1, pos + 1) == '"' and 2 or 1
				table.insert(tokens, { Kind = "string", Text = '""', Line = line })
				pos += size
			else
				local three = string.sub(stripped, pos, pos + 2)
				local two = string.sub(stripped, pos, pos + 1)
				local text = char
				if THREE_CHAR_OPS[three] then
					text = three
				elseif TWO_CHAR_OPS[two] then
					text = two
				end
				table.insert(tokens, { Kind = "op", Text = text, Line = line })
				pos += #text
			end
		end
	end
	return tokens
end

----------------------------------------------------------------------
-- 4. 멤버 접근·메서드 호출 수집
----------------------------------------------------------------------

local function isOp(token: Token?, text: string): boolean
	return token ~= nil and token.Kind == "op" and token.Text == text
end

local function isNameToken(token: Token?): boolean
	return token ~= nil and token.Kind == "name"
end

-- 값(식)의 끝으로 보이는 토큰인가: 이름·문자열·) ] }  — 그 뒤의 . 또는 : 만 멤버 접근/메서드 호출이다.
local function endsValue(token: Token?): boolean
	if token == nil then
		return false
	end
	if token.Kind == "name" or token.Kind == "string" then
		return true
	end
	return token.Kind == "op" and (token.Text == ")" or token.Text == "]" or token.Text == "}")
end

-- ".이름" 과 ":이름(" 을 모은다. 숫자 리터럴(1.5)·".."·"..."·타입 표기(x: T)는 해당하지 않는다.
local function accessesFromTokens(tokens: { Token }): { Access }
	local accesses = {}
	for i = 2, #tokens do
		local token = tokens[i]
		local nameToken = tokens[i + 1]
		if token.Kind == "op" and isNameToken(nameToken) and endsValue(tokens[i - 1]) then
			if token.Text == "." then
				table.insert(accesses, { Name = nameToken.Text, Line = nameToken.Line, Kind = "." })
			elseif token.Text == ":" then
				-- 메서드 호출은 이름 뒤에 ( 또는 문자열 또는 { 가 온다
				local after = tokens[i + 2]
				if after ~= nil and (after.Kind == "string" or isOp(after, "(") or isOp(after, "{")) then
					table.insert(accesses, { Name = nameToken.Text, Line = nameToken.Line, Kind = ":" })
				end
			end
		end
	end
	return accesses
end

-- 소스 문자열에서 접근 목록을 모은다. 각 항목: { Name, Line, Kind } (Kind: "." 또는 ":")
function ApiNames.collectAccesses(source: string): { Access }
	return accessesFromTokens(ApiNames.tokenize(ApiNames.stripCommentsAndStrings(source)))
end

----------------------------------------------------------------------
-- 5. 저장소가 정의한 이름 수집
----------------------------------------------------------------------

local OPENERS = { ["("] = true, ["{"] = true, ["["] = true, ["<"] = true }
local CLOSERS = { [")"] = true, ["}"] = true, ["]"] = true, [">"] = true }

-- openIndex 의 여는 괄호와 짝이 맞는 닫는 괄호의 위치(없으면 nil). 같은 종류의 괄호만 센다.
local function matchingClose(tokens: { Token }, openIndex: number): number?
	local open = tokens[openIndex].Text
	local close = ({ ["("] = ")", ["{"] = "}", ["["] = "]", ["<"] = ">" })[open]
	local depth = 0
	for i = openIndex, #tokens do
		local token = tokens[i]
		if token.Kind == "op" then
			if token.Text == open then
				depth += 1
			elseif token.Text == close then
				depth -= 1
				if depth == 0 then
					return i
				end
			end
		end
	end
	return nil
end

-- start 에서 시작하는 타입 표현식 하나를 건너뛰고, 그 다음 토큰의 위치를 돌려준다.
-- 깊이 0 에서 , = ; 또는 바깥 괄호를 닫는 토큰을 만나면 끝. 줄이 바뀌었는데 타입이 이어지는 표시(| & ->)가 없어도 끝.
local function skipType(tokens: { Token }, start: number): number
	local depth = 0
	local i = start
	while tokens[i] ~= nil do
		local token = tokens[i]
		local previous = tokens[i - 1]
		if i > start and depth == 0 and token.Line > previous.Line then
			local continues = isOp(token, "|")
				or isOp(token, "&")
				or isOp(previous, "|")
				or isOp(previous, "&")
				or isOp(previous, "->")
			if not continues then
				return i
			end
		end
		if token.Kind == "op" then
			if OPENERS[token.Text] then
				depth += 1
			elseif CLOSERS[token.Text] then
				if depth == 0 then
					return i
				end
				depth -= 1
			elseif depth == 0 and (token.Text == "," or token.Text == "=" or token.Text == ";") then
				return i
			end
		end
		i += 1
	end
	return i
end

-- 함수 매개변수 목록 "( … )" 에서 매개변수 이름을 정의로 등록한다. openIndex 는 "(" 의 위치.
local function defineParameters(tokens: { Token }, openIndex: number, defined: { [string]: boolean })
	local close = matchingClose(tokens, openIndex) or (#tokens + 1)
	local depth = 0
	local atStart = true
	for i = openIndex + 1, close - 1 do
		local token = tokens[i]
		if depth == 0 and atStart and token.Kind == "name" then
			defined[token.Text] = true
		end
		if depth == 0 then
			atStart = isOp(token, ",")
		end
		if token.Kind == "op" then
			if OPENERS[token.Text] then
				depth += 1
			elseif CLOSERS[token.Text] then
				depth -= 1
			end
		end
	end
end

-- "local X = {" / "local X: 타입 = {" / "local X = setmetatable(" 로 만든 테이블 지역 변수 이름(+ self).
-- 이런 테이블에 대한 "X.y = 값" 대입만 y 를 정의로 인정한다.
local function findTableLocals(tokens: { Token }): { [string]: boolean }
	local tableLocals = { self = true }
	for i, token in tokens do
		local nameToken = tokens[i + 1]
		if
			token.Kind == "name"
			and token.Text == "local"
			and isNameToken(nameToken)
			and nameToken.Text ~= "function"
		then
			local at = i + 2
			if isOp(tokens[at], ":") then
				at = skipType(tokens, at + 1)
			end
			if isOp(tokens[at], "=") then
				local init = tokens[at + 1]
				if isOp(init, "{") or (isNameToken(init) and init.Text == "setmetatable") then
					tableLocals[nameToken.Text] = true
				end
			end
		end
	end
	return tableLocals
end

-- 토큰에서 정의된 이름을 모은다. 정의로 인정하는 형태(넓게):
--   function a.b.c / function a:b / function name   함수 이름 경로의 모든 이름
--   함수 매개변수(타입 표기·제네릭 포함)
--   local a, b / local a: T / for a, b in / for i =  지역·반복 변수
--   type X = / export type X = / type function X     타입 이름
--   { name = 값 }                                    테이블 생성자 필드("{" "," ";" 바로 뒤의 name =)
--   name: 타입                                       타입 필드·매개변수 이름·타입 표기가 붙은 변수
--   T.y = 값                                         T 가 이 파일에서 만든 테이블(또는 self)일 때의 대입
-- ".이름:" 처럼 앞에 . 또는 : 가 붙은 이름은 정의가 아니다(오타 낸 속성이 스스로를 정의하는 것을 막는다).
local function definitionsFromTokens(tokens: { Token }): { [string]: boolean }
	local defined = {}
	local tableLocals = findTableLocals(tokens)

	for i, token in tokens do
		if token.Kind == "name" then
			local previous = tokens[i - 1]
			if not (isOp(previous, ".") or isOp(previous, ":")) then
				local text = token.Text
				local nextToken = tokens[i + 1]

				if text == "function" then
					local at = i + 1
					if isNameToken(tokens[at]) then
						defined[tokens[at].Text] = true
						at += 1
						while (isOp(tokens[at], ".") or isOp(tokens[at], ":")) and isNameToken(tokens[at + 1]) do
							defined[tokens[at + 1].Text] = true
							at += 2
						end
					end
					if isOp(tokens[at], "<") then
						at = (matchingClose(tokens, at) or at) + 1
					end
					if isOp(tokens[at], "(") then
						defineParameters(tokens, at, defined)
					end
				elseif text == "local" then
					local at = i + 1
					while isNameToken(tokens[at]) and tokens[at].Text ~= "function" do
						defined[tokens[at].Text] = true
						at += 1
						if isOp(tokens[at], ":") then
							at = skipType(tokens, at + 1)
						end
						if not isOp(tokens[at], ",") then
							break
						end
						at += 1
					end
				elseif text == "for" then
					local at = i + 1
					while isNameToken(tokens[at]) do
						defined[tokens[at].Text] = true
						at += 1
						if isOp(tokens[at], ":") then
							at = skipType(tokens, at + 1)
						end
						if not isOp(tokens[at], ",") then
							break
						end
						at += 1
					end
				elseif text == "type" and isNameToken(nextToken) then
					if nextToken.Text == "function" then
						if isNameToken(tokens[i + 2]) then
							defined[tokens[i + 2].Text] = true
						end
					elseif isOp(tokens[i + 2], "=") or isOp(tokens[i + 2], "<") then
						defined[nextToken.Text] = true
					end
				end

				-- 생성자 필드: { name = 값 } / , name = 값 / ; name = 값
				if isOp(nextToken, "=") and (isOp(previous, "{") or isOp(previous, ",") or isOp(previous, ";")) then
					defined[text] = true
				end
				-- 타입 필드·매개변수 이름·타입 표기 변수: name: 타입
				if isOp(nextToken, ":") then
					defined[text] = true
				end
				-- 이 파일에서 만든 테이블(또는 self)에 대한 대입: T.a.b = 값 → b
				if tableLocals[text] then
					local at = i + 1
					local last = nil
					while isOp(tokens[at], ".") and isNameToken(tokens[at + 1]) do
						last = tokens[at + 1].Text
						at += 2
					end
					if last ~= nil and isOp(tokens[at], "=") then
						defined[last] = true
					end
				end
			end
		end
	end
	return defined
end

-- 소스 문자열에서 정의된 이름 집합을 모은다.
function ApiNames.collectDefinitions(source: string): { [string]: boolean }
	return definitionsFromTokens(ApiNames.tokenize(ApiNames.stripCommentsAndStrings(source)))
end

-- 파일 경로에서 모듈 이름 목록을 뽑는다: src/shared/Config/Faction.luau → src, shared, Config, Faction.
-- init(.server/.client).luau 는 폴더 이름이 모듈 이름이므로 init 자체는 뺀다. Config.Faction, Services.FactionService 같은
-- "파일 이름으로 접근하는" 멤버가 정의로 인정되게 한다.
function ApiNames.moduleNamesFromPath(path: string): { string }
	local names = {}
	for part in string.gmatch(path, "[^/\\]+") do
		local base = string.gsub(part, "%.luau?$", "")
		base = string.gsub(base, "%.server$", "")
		base = string.gsub(base, "%.client$", "")
		if base ~= "init" and isIdentifier(base) then
			table.insert(names, base)
		end
	end
	return names
end

----------------------------------------------------------------------
-- 6. 허용 목록 파일
----------------------------------------------------------------------

-- apinames_allow.txt 를 읽는다. 형식(줄 단위): 이름  # 이유(어느 클래스의 실제 API, 출처)
-- '#' 이후는 주석, 빈 줄과 주석뿐인 줄은 무시한다. 이름은 식별자여야 하고 이유 주석이 반드시 있어야 한다(Problems).
-- 같은 이름이 또 나오면 Duplicates 에만 기록한다(실패 사유 아님).
function ApiNames.parseAllowList(text: string): AllowList
	local result: AllowList = { Names = {}, Entries = {}, Problems = {}, Duplicates = {} }
	if string.sub(text, 1, 3) == "\239\187\191" then
		text = string.sub(text, 4)
	end
	local lineNumber = 0
	for line in string.gmatch(text .. "\n", "(.-)\r?\n") do
		lineNumber += 1
		local hashAt = string.find(line, "#", 1, true)
		local name = trim(hashAt and string.sub(line, 1, hashAt - 1) or line)
		local reason = hashAt and trim(string.sub(line, hashAt + 1)) or ""
		if name ~= "" then
			if not isIdentifier(name) then
				table.insert(result.Problems, {
					Line = lineNumber,
					Message = string.format(
						"허용 이름이 올바르지 않다(영문·숫자·_ 한 단어만, 뒤에 # 이유): %q",
						name
					),
				})
			elseif reason == "" then
				table.insert(result.Problems, {
					Line = lineNumber,
					Message = string.format(
						"허용 이름 '%s' 에 이유 주석이 없다(형식: 이름  # 이유)",
						name
					),
				})
			else
				local entry = { Name = name, Line = lineNumber, Reason = reason }
				if result.Names[name] then
					table.insert(result.Duplicates, entry)
				else
					result.Names[name] = true
					table.insert(result.Entries, entry)
				end
			end
		end
	end
	return result
end

----------------------------------------------------------------------
-- 7. 점검
----------------------------------------------------------------------

-- 파일들을 점검한다.
--   files  { { Path = "src/…/X.luau", Source = "소스 문자열" }, … }
--   known  알려진 이름 집합(buildKnownNames 결과)
--   allow  허용 이름 집합(parseAllowList(...).Names)
-- 돌려주는 값: { Problems = {{Path, Line, Kind, Name}…}, Used = 접근된 이름 집합, Defined = 저장소 정의 이름 집합 }
-- 같은 파일·줄·종류·이름은 한 번만 보고한다. 보고 순서는 files 순서, 파일 안에서는 줄 순서.
function ApiNames.check(files: { SourceFile }, known: { [string]: boolean }, allow: { [string]: boolean })
	local defined = {}
	local analyzed = {}
	for _, file in files do
		local tokens = ApiNames.tokenize(ApiNames.stripCommentsAndStrings(file.Source))
		for name in definitionsFromTokens(tokens) do
			defined[name] = true
		end
		for _, name in ApiNames.moduleNamesFromPath(file.Path) do
			defined[name] = true
		end
		table.insert(analyzed, { Path = file.Path, Accesses = accessesFromTokens(tokens) })
	end

	local problems = {}
	local used = {}
	for _, item in analyzed do
		local reported = {}
		for _, access in item.Accesses do
			local name = access.Name
			used[name] = true
			if not (known[name] or defined[name] or allow[name]) then
				local key = access.Kind .. name .. "@" .. access.Line
				if not reported[key] then
					reported[key] = true
					table.insert(problems, { Path = item.Path, Line = access.Line, Kind = access.Kind, Name = name })
				end
			end
		end
	end
	return { Problems = problems, Used = used, Defined = defined }
end

-- 보고 한 줄: "경로:줄 존재하지 않는 API 의심: .이름"  (메서드 호출은 ":이름")
function ApiNames.formatProblem(problem: Problem): string
	return string.format(
		"%s:%d 존재하지 않는 API 의심: %s%s",
		problem.Path,
		problem.Line,
		problem.Kind,
		problem.Name
	)
end

-- 허용 목록 위생 점검(참고용, 실패 사유 아님). 돌려주는 값: { Unused = {…이름}, Redundant = {…이름} }
--   Unused     저장소 코드가 더 이상 접근하지 않는 허용 이름 → 지워도 된다
--   Redundant  roblox.yml/표준 라이브러리가 이미 아는 이름 → 허용 목록에 둘 이유가 없다
function ApiNames.auditAllowList(
	entries: { AllowEntry },
	known: { [string]: boolean },
	used: { [string]: boolean }
): { Unused: { string }, Redundant: { string } }
	local unused = {}
	local redundant = {}
	for _, entry in entries do
		if known[entry.Name] then
			table.insert(redundant, entry.Name)
		elseif not used[entry.Name] then
			table.insert(unused, entry.Name)
		end
	end
	return { Unused = unused, Redundant = redundant }
end

return ApiNames
