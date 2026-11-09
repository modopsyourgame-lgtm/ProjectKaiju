--!nonstrict
-- [도구 라이브러리 · 순수] require 정적 점검의 핵심 로직. 파일 시스템·프로세스에 접근하지 않고 문자열·테이블만 다룬다.
-- (실행 스크립트: tools/check/requires.luau — 파일 읽기·출력·종료 코드만 담당한다. 계약: docs/stages/stage-1.md §11.1)
--
-- 하는 일
--   1) default.project.json 의 $path 매핑으로 Rojo 규칙의 "가상 인스턴스 트리"를 만든다(buildTree).
--   2) 각 Luau 소스를 어휘 분석(tokenize) → 구문 분석(scan)해서 require(...) 호출과 전역 변수 사용을 모은다.
--      정규식이 아니라 실제 문법을 따라가므로 주석·문자열·타입 표기·필드 이름·지역 변수 가림(shadowing)을 정확히 구분한다.
--   3) require 인자를 간이 평가(evaluate)해서 대상 ModuleScript 를 해석한다. 해석 불가·존재하지 않는 경로는 오류.
--   4) 의존 그래프에서 순환(Tarjan SCC), Services/Controllers 끼리의 직접 require, 서버 전용 모듈 참조를 찾는다.
--   5) 순수 파일(Logic/Data/Config/Assets, [순수] 표시가 있는 Util)에서 require 와 Roblox 전역 사용을 찾는다.
--
-- require 인자로 해석하는 표현(그 밖의 식은 "해석 불가" 오류)
--   script, game, workspace, 지역 변수 별칭(별칭 체인·함수 안 지역 변수·가림 포함, 예: local Shared = Rs:WaitForChild("Shared"))
--   .Parent  .이름  ["이름"]  :WaitForChild("이름"[, 시간])  :FindFirstChild("이름"[, true])  game:GetService("서비스")
--   :FindFirstChildOfClass/WhichIsA("클래스")  :FindFirstAncestor("이름")  (식) 괄호  식 :: 타입 (타입 단언은 무시)
--   assert(식)  그리고 for _, v in 식:GetChildren() do require(v) end 같은 반복(그 폴더의 모든 ModuleScript 를 require 한 것으로 본다)
--
-- 의도적 예외: 해당 줄(여러 줄 호출이면 호출이 걸친 줄 중 하나)에 `-- requires:ignore` 주석을 단다.
--   예외 줄의 require 는 해석·그래프·순환 검사에서 빠지고, 그 줄의 순수성 위반도 보고하지 않는다.
--
-- 도구의 한계(의도된 범위):
--   - require(...) 호출만 의존 관계로 본다. local req = require 처럼 require 를 다른 이름에 담아 부르거나
--     pcall(require, x) / xpcall(require, ..., x) 로 부르는 것은 의존 관계에 넣지 않는다(순수 파일에서는 require 값 사용으로 잡는다).
--   - 경로는 정적으로 따라갈 수 있는 것만 평가한다. 런타임에 정해지는 이름·테이블 반복·함수 결과는 "해석 불가"다.
--   - Rojo 의 *.meta.json(className 재정의 등)과 $properties 는 반영하지 않는다.
--   - 조건 분기(if)에 따라 달라지는 지역 변수 값은 분기를 구분하지 않는다: 다시 대입되는 별칭은 해석 불가로 본다.
--
-- 이 파일이 추가로 점검하는 것(계약 외): 서버 전용 모듈(ServerScriptService/ServerStorage)을 공용·클라이언트 코드가 require 하면
--   클라이언트에서 실패하므로 오류로 본다(serverOnly).

local RequireGraph = {}

export type Diagnostic = {
	File: string, -- 프로젝트 루트 기준 "/" 경로
	Line: number,
	Kind: string, -- unresolved | missing | notModule | cycle | layer | serverOnly | pureRequire | pureGlobal | parse | project | internal
	Message: string,
}

export type Node = {
	Name: string,
	Class: string, -- DataModel | Folder | ModuleScript | Script | LocalScript | Model | 서비스 이름 ...
	Parent: Node?,
	Children: { Node },
	ByName: { [string]: Node }, -- 같은 이름이 여럿이면 먼저 만들어진 것
	File: string?, -- 소스 파일 경로(스크립트/JSON 모듈 노드만)
	Open: boolean?, -- 런타임에 자식이 생길 수 있어 "없다"고 단정할 수 없는 노드(Workspace, Players 등)
	Virtual: boolean?, -- 프로젝트에 선언되지 않은 서비스(GetService 로 만든 가상 노드)
}

----------------------------------------------------------------------
-- 상수
----------------------------------------------------------------------

local IGNORE_MARKER = "requires:ignore"
local PURE_MARKER = "[순수]"
local PURE_MARKER_SCAN_LINES = 5

-- 순수 파일 규칙이 적용되는 폴더(프로젝트 루트 기준). SkipInit: init 파일(집계 모듈)은 Roblox 전용이라 제외
local PURE_DIRS = {
	{ Prefix = "src/shared/Logic/", Label = "Logic", SkipInit = false },
	{ Prefix = "src/shared/Data/", Label = "Data", SkipInit = false },
	{ Prefix = "src/shared/Config/", Label = "Config", SkipInit = true },
	{ Prefix = "src/shared/Assets/", Label = "Assets", SkipInit = true },
}
local UTIL_PREFIX = "src/shared/Util/"

-- 순수 파일에서 값으로 쓰면 안 되는 Roblox 전역. Lune(테스트 환경)에는 없거나 의미가 다른 것들이다.
-- 이름은 전부 roblox.yml(Selene 이 만든 Roblox 표준 라이브러리)의 전역 목록에 있는 것만 적었다(없는 이름을 추측해서 넣지 않는다).
local ROBLOX_GLOBAL_NAMES = {
	-- 환경
	"game",
	"workspace",
	"Workspace",
	"script",
	"plugin",
	"shared",
	"settings",
	"UserSettings",
	-- 인스턴스·열거형
	"Instance",
	"Enum",
	-- 자료형(Roblox 전용 생성자)
	"Vector3",
	"Vector2",
	"Vector3int16",
	"Vector2int16",
	"CFrame",
	"Color3",
	"BrickColor",
	"UDim",
	"UDim2",
	"Rect",
	"Region3",
	"Region3int16",
	"Ray",
	"TweenInfo",
	"NumberRange",
	"NumberSequence",
	"NumberSequenceKeypoint",
	"ColorSequence",
	"ColorSequenceKeypoint",
	"Faces",
	"Axes",
	"PhysicalProperties",
	"Font",
	"DateTime",
	"RaycastParams",
	"OverlapParams",
	"CatalogSearchParams",
	"PathWaypoint",
	"SharedTable",
	"DockWidgetPluginGuiInfo",
	"Random",
	-- 스케줄러·시간(순수 모듈은 시간을 인자로 받는다)
	"task",
	"wait",
	"spawn",
	"delay",
	"tick",
	"time",
	"elapsedTime",
}

local ROBLOX_GLOBALS = {}
-- 구문 분석이 기록할 전역 이름 집합: Roblox 전역 + require
local GLOBAL_FILTER = { require = true }
for _, name in ROBLOX_GLOBAL_NAMES do
	ROBLOX_GLOBALS[name] = true
	GLOBAL_FILTER[name] = true
end

RequireGraph.IgnoreMarker = IGNORE_MARKER
RequireGraph.RobloxGlobals = ROBLOX_GLOBALS

-- Services/Controllers 폴더의 모듈끼리는 서로 require 하지 않는다(ctx 로 접근). 값 = 다른 모듈을 부르는 방법
local LAYER_FOLDERS = {
	Services = { Label = "서비스", Access = "ctx.Services" },
	Controllers = { Label = "컨트롤러", Access = "ctx.Controllers" },
}

-- 클라이언트에 복제되지 않는 서버 전용 컨테이너
local SERVER_ONLY_CONTAINERS = { ServerScriptService = true, ServerStorage = true }

local SCRIPT_CLASSES = { ModuleScript = true, Script = true, LocalScript = true }

local IGNORE_HINT = " (의도한 예외라면 줄 끝에 -- requires:ignore)"

----------------------------------------------------------------------
-- 작은 도구들
----------------------------------------------------------------------

local function hasSuffix(text, suffix)
	return #text >= #suffix and string.sub(text, -#suffix) == suffix
end

local function hasPrefix(text, prefix)
	return string.sub(text, 1, #prefix) == prefix
end

local function sortedKeys(map)
	local keys = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

-- "\" → "/", 앞쪽 "./", 뒤쪽 "/", 겹친 "//" 정리
local function normalizePath(path)
	local normalized = string.gsub(path, "\\", "/")
	normalized = string.gsub(normalized, "/+", "/")
	while hasPrefix(normalized, "./") do
		normalized = string.sub(normalized, 3)
	end
	if #normalized > 1 and hasSuffix(normalized, "/") then
		normalized = string.sub(normalized, 1, -2)
	end
	return normalized
end

-- "a/b/c.luau" → ("a/b", "c.luau"), "c.luau" → ("", "c.luau")
local function splitPath(path)
	local dir, name = string.match(path, "^(.*)/([^/]*)$")
	if dir == nil then
		return "", path
	end
	return dir, name
end

local function joinPath(dir, name)
	if dir == "" then
		return name
	end
	return dir .. "/" .. name
end

local function parseError(line, message)
	error({ ParseError = true, Line = line, Message = message }, 0)
end

----------------------------------------------------------------------
-- 1. 어휘 분석
----------------------------------------------------------------------

local KEYWORDS = {
	["and"] = true,
	["break"] = true,
	["do"] = true,
	["else"] = true,
	["elseif"] = true,
	["end"] = true,
	["false"] = true,
	["for"] = true,
	["function"] = true,
	["if"] = true,
	["in"] = true,
	["local"] = true,
	["nil"] = true,
	["not"] = true,
	["or"] = true,
	["repeat"] = true,
	["return"] = true,
	["then"] = true,
	["true"] = true,
	["until"] = true,
	["while"] = true,
}

local OPERATORS_3 = { ["..."] = true, ["..="] = true, ["//="] = true }
local OPERATORS_2 = {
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
	[".."] = true,
	["//"] = true,
}
local OPERATORS_1 = {}
for operator in string.gmatch("+-*/%^#&|<>=(){}[];:,.?@", ".") do
	OPERATORS_1[operator] = true
end

local SIMPLE_ESCAPES = {
	a = "\a",
	b = "\b",
	f = "\f",
	n = "\n",
	r = "\r",
	t = "\t",
	v = "\v",
	["\\"] = "\\",
	['"'] = '"',
	["'"] = "'",
	["\n"] = "\n",
}

-- 따옴표 문자열의 이스케이프를 푼다(경로 이름 비교에 쓰므로 정확해야 한다)
local function decodeString(raw)
	if string.find(raw, "\\", 1, true) == nil then
		return raw
	end
	local out = {}
	local i = 1
	local length = #raw
	while i <= length do
		local slash = string.find(raw, "\\", i, true)
		if slash == nil then
			table.insert(out, string.sub(raw, i))
			break
		end
		table.insert(out, string.sub(raw, i, slash - 1))
		local code = string.sub(raw, slash + 1, slash + 1)
		if SIMPLE_ESCAPES[code] ~= nil then
			table.insert(out, SIMPLE_ESCAPES[code])
			i = slash + 2
		elseif code == "\r" then
			-- 역슬래시 + 줄바꿈(CRLF 포함)은 줄바꿈 하나
			table.insert(out, "\n")
			i = slash + (string.sub(raw, slash + 2, slash + 2) == "\n" and 3 or 2)
		elseif code == "z" then
			local _, spaceEnd = string.find(raw, "^%s*", slash + 2)
			i = spaceEnd + 1
		elseif code == "x" and string.find(raw, "^%x%x", slash + 2) ~= nil then
			table.insert(out, string.char(tonumber(string.sub(raw, slash + 2, slash + 3), 16)))
			i = slash + 4
		elseif code == "u" and string.find(raw, "^{%x+}", slash + 2) ~= nil then
			local hex = string.match(raw, "^{(%x+)}", slash + 2)
			local ok, character = pcall(utf8.char, tonumber(hex, 16))
			table.insert(out, ok and character or "")
			i = slash + 4 + #hex
		elseif string.find(code, "^%d") ~= nil then
			local digits = string.match(raw, "^%d%d?%d?", slash + 1)
			table.insert(out, string.char(math.min(255, tonumber(digits))))
			i = slash + 1 + #digits
		else
			table.insert(out, code)
			i = slash + 2
		end
	end
	return table.concat(out)
end

local function isNameStart(byte)
	return byte ~= nil and ((byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122) or byte == 95)
end

local function isDigit(byte)
	return byte ~= nil and byte >= 48 and byte <= 57
end

-- 숫자 리터럴이 끝나는 위치(0x.., 0b.., 소수, 지수, 밑줄 구분자)
local function numberEnd(source, pos)
	local _, hexEnd = string.find(source, "^0[xX][%x_]+", pos)
	if hexEnd ~= nil then
		return hexEnd
	end
	local _, binaryEnd = string.find(source, "^0[bB][01_]+", pos)
	if binaryEnd ~= nil then
		return binaryEnd
	end
	local _, stop = string.find(source, "^[%d_]*%.?[%d_]*", pos)
	local _, exponentEnd = string.find(source, "^[eE][%+%-]?%d[%d_]*", stop + 1)
	return exponentEnd or stop
end

-- 소스를 토큰으로 나눈다. 주석과 공백은 버리지만 `requires:ignore` 가 들어 있는 주석의 줄은 기록한다.
-- 토큰: { k = 종류, v = 값, line = 시작 줄, eline = 끝 줄, s/e = 소스 안의 시작/끝 위치 }
--   종류: name(식별자) kw(예약어) num str(값 = 이스케이프를 푼 내용) op istr(보간 문자열 조각, part = simple|begin|mid|end) eof
-- 문법 오류(닫히지 않은 문자열 등)는 { ParseError = true, Line, Message } 를 error 로 던진다.
function RequireGraph.tokenize(source)
	local tokens = {}
	local ignored = {}
	local interpolation = {} -- 보간 문자열 안의 식에서 열려 있는 { 개수의 스택
	local length = #source
	local line = 1
	local pos = 1
	if string.sub(source, 1, 3) == "\239\187\191" then -- UTF-8 BOM
		pos = 4
	end

	local function add(kind, value, startPos, endPos, startLine)
		local token = { k = kind, v = value, line = startLine, eline = line, s = startPos, e = endPos }
		table.insert(tokens, token)
		return token
	end

	-- 보간 문자열의 조각을 from 부터 읽어서, 닫는 ` 또는 식을 여는 { 의 위치와 { 였는지를 돌려준다.
	local function scanInterpolatedChunk(from, startLine)
		local i = from
		while true do
			local byte = string.byte(source, i)
			if byte == nil then
				parseError(startLine, "보간 문자열이 닫히지 않았다")
			elseif byte == 96 then
				return i, false
			elseif byte == 123 then
				return i, true
			elseif byte == 92 then
				if string.byte(source, i + 1) == 10 then
					line += 1
				end
				i += 2
			else
				if byte == 10 then
					line += 1
				end
				i += 1
			end
		end
	end

	while pos <= length do
		local c = string.byte(source, pos)
		if c == 10 then
			line += 1
			pos += 1
		elseif c == 32 or c == 9 or c == 13 or c == 11 or c == 12 then
			pos += 1
		elseif c == 45 and string.byte(source, pos + 1) == 45 then
			-- 주석: -- 한 줄, --[[ ]] / --[==[ ]==] 블록
			local startLine = line
			local level = string.match(source, "^%-%-%[(=*)%[", pos)
			local stop
			if level ~= nil then
				local _, closeEnd = string.find(source, "]" .. level .. "]", pos + 4 + #level, true)
				if closeEnd == nil then
					parseError(startLine, "블록 주석이 닫히지 않았다")
				end
				stop = closeEnd
			else
				local newline = string.find(source, "\n", pos, true)
				stop = (newline or (length + 1)) - 1
			end
			local text = string.sub(source, pos, stop)
			local _, breaks = string.gsub(text, "\n", "")
			if string.find(text, IGNORE_MARKER, 1, true) ~= nil then
				for ignoredLine = startLine, startLine + breaks do
					ignored[ignoredLine] = true
				end
			end
			line += breaks
			pos = stop + 1
		elseif isNameStart(c) then
			local _, stop = string.find(source, "^[%w_]+", pos)
			local word = string.sub(source, pos, stop)
			add(KEYWORDS[word] and "kw" or "name", word, pos, stop, line)
			pos = stop + 1
		elseif isDigit(c) or (c == 46 and isDigit(string.byte(source, pos + 1))) then
			local stop = numberEnd(source, pos)
			add("num", string.sub(source, pos, stop), pos, stop, line)
			pos = stop + 1
		elseif c == 34 or c == 39 then
			-- 따옴표 문자열
			local startLine = line
			local i = pos + 1
			while true do
				local byte = string.byte(source, i)
				if byte == nil or byte == 10 then
					parseError(startLine, "문자열이 닫히지 않았다")
				elseif byte == c then
					break
				elseif byte == 92 then
					local following = string.byte(source, i + 1)
					if following == 13 and string.byte(source, i + 2) == 10 then
						line += 1
						i += 3
					elseif following == 122 then
						-- \z: 뒤따르는 공백(줄바꿈 포함)을 모두 건너뛴다
						i += 2
						local blank = string.byte(source, i)
						while blank == 32 or blank == 9 or blank == 13 or blank == 10 or blank == 11 or blank == 12 do
							if blank == 10 then
								line += 1
							end
							i += 1
							blank = string.byte(source, i)
						end
					else
						if following == 10 then
							line += 1
						end
						i += 2
					end
				else
					i += 1
				end
			end
			add("str", decodeString(string.sub(source, pos + 1, i - 1)), pos, i, startLine)
			pos = i + 1
		elseif c == 91 and string.find(source, "^%[=*%[", pos) ~= nil then
			-- 긴 문자열 [[ ]] / [==[ ]==]
			local startLine = line
			local level = string.match(source, "^%[(=*)%[", pos)
			local bodyStart = pos + 2 + #level
			local closeStart, closeEnd = string.find(source, "]" .. level .. "]", bodyStart, true)
			if closeStart == nil then
				parseError(startLine, "긴 문자열이 닫히지 않았다")
			end
			local _, breaks = string.gsub(string.sub(source, pos, closeEnd), "\n", "")
			line += breaks
			add("str", string.sub(source, bodyStart, closeStart - 1), pos, closeEnd, startLine)
			pos = closeEnd + 1
		elseif c == 96 then
			-- 보간 문자열 `...{식}...`
			local startLine = line
			local stop, opensExpression = scanInterpolatedChunk(pos + 1, startLine)
			local token = add("istr", string.sub(source, pos + 1, stop - 1), pos, stop, startLine)
			if opensExpression then
				token.part = "begin"
				table.insert(interpolation, 0)
			else
				token.part = "simple"
			end
			pos = stop + 1
		elseif c == 125 and #interpolation > 0 and interpolation[#interpolation] == 0 then
			-- 보간 식을 닫는 }: 문자열 조각이 이어진다
			local startLine = line
			local stop, opensExpression = scanInterpolatedChunk(pos + 1, startLine)
			local token = add("istr", string.sub(source, pos + 1, stop - 1), pos, stop, startLine)
			if opensExpression then
				token.part = "mid"
			else
				token.part = "end"
				table.remove(interpolation)
			end
			pos = stop + 1
		else
			local three = string.sub(source, pos, pos + 2)
			local two = string.sub(source, pos, pos + 1)
			local one = string.sub(source, pos, pos)
			local text
			if OPERATORS_3[three] then
				text = three
			elseif OPERATORS_2[two] then
				text = two
			elseif OPERATORS_1[one] then
				text = one
			else
				parseError(line, string.format("알 수 없는 문자 '%s'", one))
			end
			if #interpolation > 0 then
				if text == "{" then
					interpolation[#interpolation] += 1
				elseif text == "}" then
					interpolation[#interpolation] -= 1
				end
			end
			add("op", text, pos, pos + #text - 1, line)
			pos += #text
		end
	end

	if #interpolation > 0 then
		parseError(line, "보간 문자열 안의 식이 닫히지 않았다")
	end
	add("eof", "<eof>", length + 1, length, line)
	return { Tokens = tokens, IgnoredLines = ignored }
end

----------------------------------------------------------------------
-- 2. 구문 분석(요구 사항 수집용): 문장 구조와 식을 따라가며 지역 변수 범위를 추적한다.
--    식은 경로 평가에 필요한 모양만 남긴 작은 트리로 만든다(나머지는 Other).
--      Name{name, binding}  String{value}  Bool{value}  Index{base, key}  IndexExpr{base, key}
--      MethodCall{base, method, args}  Call{callee, args}  Paren{inner}  Other
--    타입 표기는 문법대로 읽어서 버린다(typeof(식) 안의 식만 값으로 본다).
----------------------------------------------------------------------

local OTHER = { k = "Other" }

local BINARY_OPERATORS = {
	["+"] = true,
	["-"] = true,
	["*"] = true,
	["/"] = true,
	["//"] = true,
	["%"] = true,
	["^"] = true,
	[".."] = true,
	["=="] = true,
	["~="] = true,
	["<"] = true,
	["<="] = true,
	[">"] = true,
	[">="] = true,
}

local COMPOUND_OPERATORS = {
	["+="] = true,
	["-="] = true,
	["*="] = true,
	["/="] = true,
	["//="] = true,
	["%="] = true,
	["^="] = true,
	["..="] = true,
}

local BLOCK_ENDERS = { ["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true }

local function describeToken(token)
	if token.k == "eof" then
		return "파일 끝"
	elseif token.k == "str" then
		return "문자열"
	elseif token.k == "istr" then
		return "보간 문자열"
	end
	return "'" .. tostring(token.v) .. "'"
end

local function isOp(token, value)
	return token.k == "op" and token.v == value
end

local function isKw(token, value)
	return token.k == "kw" and token.v == value
end

-- 토큰 목록을 읽어 { Requires, Globals } 를 만든다. 문법 오류는 { ParseError = true, ... } 를 던진다.
local function parseTokens(tokens, source, options)
	local globalFilter = options and options.GlobalFilter
	local endOfFile = tokens[#tokens]
	local pos = 1
	local scope = { vars = {} }
	local requires = {}
	local globals = {}

	local parseExpr
	local parseType
	local parseBlock
	local parseFunctionBody

	local function peek(offset)
		return tokens[pos + (offset or 0)] or endOfFile
	end

	local function fail(message, token)
		parseError((token or peek()).line, message)
	end

	local function expectOp(value)
		local token = peek()
		if not isOp(token, value) then
			fail(string.format("'%s' 가 와야 하는데 %s", value, describeToken(token)), token)
		end
		pos += 1
		return token
	end

	local function expectKw(value)
		local token = peek()
		if not isKw(token, value) then
			fail(string.format("'%s' 가 와야 하는데 %s", value, describeToken(token)), token)
		end
		pos += 1
		return token
	end

	local function expectName()
		local token = peek()
		if token.k ~= "name" then
			fail("이름이 와야 하는데 " .. describeToken(token), token)
		end
		pos += 1
		return token
	end

	local function acceptOp(value)
		if isOp(peek(), value) then
			pos += 1
			return true
		end
		return false
	end

	local function acceptKw(value)
		if isKw(peek(), value) then
			pos += 1
			return true
		end
		return false
	end

	-- 토큰 first..last 의 원문(공백·줄바꿈은 한 칸으로)
	local function sliceText(first, last)
		local text = string.sub(source, tokens[first].s, tokens[last].e)
		text = string.gsub(text, "%s+", " ")
		return text
	end

	-- 지역 변수 범위
	local function pushScope()
		scope = { parent = scope, vars = {} }
	end

	local function popScope()
		scope = scope.parent
	end

	local function declare(name, binding)
		scope.vars[name] = binding
		return binding
	end

	local function lookup(name)
		local current = scope
		while current ~= nil do
			local binding = current.vars[name]
			if binding ~= nil then
				return binding
			end
			current = current.parent
		end
		return nil
	end

	local function noteGlobal(name, line)
		if globalFilter == nil or globalFilter[name] then
			table.insert(globals, { Name = name, Line = line })
		end
	end

	-- 이름 식. 지역 변수가 아니면 전역 사용으로 기록한다.
	local function nameExpr(token)
		local binding = lookup(token.v)
		if binding == nil then
			noteGlobal(token.v, token.line)
		end
		return { k = "Name", name = token.v, binding = binding, line = token.line }
	end

	----------------------------------------------------------------
	-- 타입 표기(읽어서 버린다)
	----------------------------------------------------------------

	local function parseGenericDeclaration()
		expectOp("<")
		while not isOp(peek(), ">") do
			expectName()
			acceptOp("...")
			if acceptOp("=") then
				parseType()
			end
			if not acceptOp(",") then
				break
			end
		end
		expectOp(">")
	end

	local function parseTypeArguments()
		expectOp("<")
		while not isOp(peek(), ">") do
			parseType()
			if not acceptOp(",") then
				break
			end
		end
		expectOp(">")
	end

	local function parseTableType()
		expectOp("{")
		while not isOp(peek(), "}") do
			local token = peek()
			-- 접근 한정자: `read x: T`, `write [K]: V` (이름이 read/write 이고 바로 뒤가 ':' 가 아닐 때)
			if token.k == "name" and (token.v == "read" or token.v == "write") and not isOp(peek(1), ":") then
				pos += 1
				token = peek()
			end
			if isOp(token, "[") then
				pos += 1
				parseType()
				expectOp("]")
				expectOp(":")
				parseType()
			elseif token.k == "name" and isOp(peek(1), ":") then
				pos += 2
				parseType()
			else
				parseType()
			end
			if not (acceptOp(",") or acceptOp(";")) then
				break
			end
		end
		expectOp("}")
	end

	-- (A, B) 묶음, (이름: A) -> R 함수 타입
	local function parseParenthesizedType()
		expectOp("(")
		while not isOp(peek(), ")") do
			local token = peek()
			if token.k == "name" and isOp(peek(1), ":") then
				pos += 2
			end
			parseType()
			if not acceptOp(",") then
				break
			end
		end
		expectOp(")")
		if acceptOp("->") then
			parseType()
		end
	end

	local function parseTypeAtom()
		local token = peek()
		if token.k == "str" or (token.k == "kw" and (token.v == "nil" or token.v == "true" or token.v == "false")) then
			pos += 1 -- 글자·불리언 리터럴 타입
		elseif token.k == "name" then
			pos += 1
			if token.v == "typeof" and isOp(peek(), "(") then
				pos += 1
				parseExpr()
				expectOp(")")
			else
				if isOp(peek(), ".") then
					pos += 1
					expectName()
				end
				if isOp(peek(), "<") then
					parseTypeArguments()
				end
				acceptOp("...")
			end
		elseif isOp(token, "{") then
			parseTableType()
		elseif isOp(token, "(") then
			parseParenthesizedType()
		elseif isOp(token, "<") then
			parseGenericDeclaration()
			parseParenthesizedType()
		elseif isOp(token, "...") then
			pos += 1
			parseType()
		else
			fail("타입이 와야 하는데 " .. describeToken(token), token)
		end
	end

	function parseType()
		if isOp(peek(), "|") or isOp(peek(), "&") then
			pos += 1
		end
		parseTypeAtom()
		while true do
			local token = peek()
			if isOp(token, "?") then
				pos += 1
			elseif isOp(token, "|") or isOp(token, "&") then
				pos += 1
				parseTypeAtom()
			else
				return
			end
		end
	end

	----------------------------------------------------------------
	-- 식
	----------------------------------------------------------------

	local function parseTable()
		expectOp("{")
		while not isOp(peek(), "}") do
			local token = peek()
			if isOp(token, "[") then
				pos += 1
				parseExpr()
				expectOp("]")
				expectOp("=")
				parseExpr()
			elseif token.k == "name" and isOp(peek(1), "=") then
				pos += 2
				parseExpr()
			else
				parseExpr()
			end
			if not (acceptOp(",") or acceptOp(";")) then
				break
			end
		end
		expectOp("}")
	end

	local function parseInterpolatedString()
		local first = peek()
		pos += 1
		if first.part == "simple" then
			return
		end
		while true do
			parseExpr()
			local following = peek()
			if following.k == "istr" and following.part == "mid" then
				pos += 1
			elseif following.k == "istr" and following.part == "end" then
				pos += 1
				return
			else
				fail("보간 문자열 안의 식이 올바르지 않다", following)
			end
		end
	end

	-- 호출 인자. 첫 인자의 원문(require 점검 메시지용)도 돌려준다.
	local function parseCallArguments()
		local token = peek()
		if isOp(token, "(") then
			pos += 1
			local args = {}
			local firstText = nil
			if not isOp(peek(), ")") then
				local first = pos
				table.insert(args, parseExpr())
				firstText = sliceText(first, pos - 1)
				while acceptOp(",") do
					table.insert(args, parseExpr())
				end
			end
			expectOp(")")
			return args, firstText
		elseif token.k == "str" then
			pos += 1
			return { { k = "String", value = token.v } }, sliceText(pos - 1, pos - 1)
		elseif isOp(token, "{") then
			local first = pos
			parseTable()
			return { OTHER }, sliceText(first, pos - 1)
		end
		local first = pos
		parseInterpolatedString()
		return { OTHER }, sliceText(first, pos - 1)
	end

	local function startsCallArguments(token)
		return isOp(token, "(")
			or isOp(token, "{")
			or token.k == "str"
			or (token.k == "istr" and (token.part == "simple" or token.part == "begin"))
	end

	-- 이름 또는 (식) 으로 시작해서 .이름 [식] :메서드(…) (…) 가 이어지는 식
	local function parsePrefixExpr()
		local token = peek()
		local expr
		if token.k == "name" then
			pos += 1
			expr = nameExpr(token)
		elseif isOp(token, "(") then
			pos += 1
			local inner = parseExpr()
			expectOp(")")
			expr = { k = "Paren", inner = inner }
		else
			fail("식이 와야 하는데 " .. describeToken(token), token)
		end
		while true do
			local following = peek()
			if isOp(following, ".") then
				pos += 1
				local nameToken = expectName()
				expr = { k = "Index", base = expr, key = nameToken.v, line = nameToken.line }
			elseif isOp(following, "[") then
				pos += 1
				local key = parseExpr()
				expectOp("]")
				expr = { k = "IndexExpr", base = expr, key = key }
			elseif isOp(following, "<") and isOp(peek(1), "<") then
				-- 명시적 타입 인스턴스화 f<<T>>(...): 타입 인자를 읽어서 버리고 호출 인자로 이어간다
				pos += 2
				while not isOp(peek(), ">") do
					parseType()
					if not acceptOp(",") then
						break
					end
				end
				expectOp(">")
				expectOp(">")
			elseif isOp(following, ":") then
				pos += 1
				local nameToken = expectName()
				local args = parseCallArguments()
				expr = { k = "MethodCall", base = expr, method = nameToken.v, args = args, line = nameToken.line }
			elseif startsCallArguments(following) then
				local callee = expr
				local args, firstText = parseCallArguments()
				expr = { k = "Call", callee = callee, args = args, line = callee.line or following.line }
				if callee.k == "Name" and callee.binding == nil and callee.name == "require" then
					table.insert(requires, {
						Line = callee.line,
						EndLine = tokens[pos - 1].eline,
						Arg = args[1],
						ArgText = firstText or "",
					})
				end
			else
				return expr
			end
		end
	end

	local function parseIfExpression()
		pos += 1
		parseExpr()
		expectKw("then")
		parseExpr()
		while acceptKw("elseif") do
			parseExpr()
			expectKw("then")
			parseExpr()
		end
		expectKw("else")
		parseExpr()
	end

	local function parseSimpleExpr()
		local token = peek()
		if token.k == "num" or isKw(token, "nil") or isOp(token, "...") then
			pos += 1
			return OTHER
		elseif token.k == "str" then
			pos += 1
			return { k = "String", value = token.v }
		elseif token.k == "istr" and (token.part == "simple" or token.part == "begin") then
			parseInterpolatedString()
			return OTHER
		elseif token.k == "kw" and (token.v == "true" or token.v == "false") then
			pos += 1
			return { k = "Bool", value = token.v == "true" }
		elseif isKw(token, "function") then
			pos += 1
			parseFunctionBody(false)
			return OTHER
		elseif isOp(token, "{") then
			parseTable()
			return OTHER
		elseif isKw(token, "if") then
			parseIfExpression()
			return OTHER
		end
		return parsePrefixExpr()
	end

	local function parseUnaryExpr()
		local token = peek()
		if isKw(token, "not") or isOp(token, "-") or isOp(token, "#") then
			pos += 1
			parseUnaryExpr()
			return OTHER
		end
		local expr = parseSimpleExpr()
		while isOp(peek(), "::") do
			pos += 1
			parseType()
		end
		return expr
	end

	local function isBinaryOperator(token)
		return (token.k == "op" and BINARY_OPERATORS[token.v] == true)
			or (token.k == "kw" and (token.v == "and" or token.v == "or"))
	end

	function parseExpr()
		local expr = parseUnaryExpr()
		while isBinaryOperator(peek()) do
			pos += 1
			parseUnaryExpr()
			expr = OTHER
		end
		return expr
	end

	local function parseExprList()
		local exprs = { parseExpr() }
		while acceptOp(",") do
			table.insert(exprs, parseExpr())
		end
		return exprs
	end

	----------------------------------------------------------------
	-- 문장
	----------------------------------------------------------------

	-- function (<제네릭>)(인자: 타입, ...): 반환타입 본문 end
	function parseFunctionBody(isMethod)
		if isOp(peek(), "<") then
			parseGenericDeclaration()
		end
		expectOp("(")
		pushScope()
		if isMethod then
			declare("self", { kind = "param" })
		end
		while not isOp(peek(), ")") do
			if isOp(peek(), "...") then
				pos += 1
			else
				local nameToken = expectName()
				declare(nameToken.v, { kind = "param" })
			end
			if acceptOp(":") then
				parseType()
			end
			if not acceptOp(",") then
				break
			end
		end
		expectOp(")")
		if acceptOp(":") then
			parseType()
		end
		parseBlock()
		expectKw("end")
		popScope()
	end

	-- 지역 변수에 대입한다: 초기값이 없던 변수의 첫 대입은 별칭 값으로 보고, 그 밖은 "다시 대입됨"으로 표시한다.
	local function noteAssignment(target, valueExpr)
		if target.k ~= "Name" or target.binding == nil then
			return
		end
		local binding = target.binding
		if binding.kind == "uninit" and binding.assigned == nil and valueExpr ~= nil then
			binding.kind = "local"
			binding.init = valueExpr
			binding.assigned = true
		else
			binding.reassigned = true
		end
	end

	local function parseLocalStatement()
		pos += 1
		if acceptKw("function") then
			local nameToken = expectName()
			declare(nameToken.v, { kind = "function" })
			parseFunctionBody(false)
			return
		end
		local names = {}
		repeat
			local nameToken = expectName()
			if acceptOp(":") then
				parseType()
			end
			table.insert(names, nameToken.v)
		until not acceptOp(",")
		local exprs = {}
		if acceptOp("=") then
			exprs = parseExprList()
		end
		-- 오른쪽 식을 다 읽은 뒤에 선언한다(오른쪽의 같은 이름은 바깥 변수를 가리킨다)
		for index, name in names do
			local binding = { kind = "local", init = exprs[index] }
			if #exprs == 0 then
				binding.kind = "uninit"
			end
			declare(name, binding)
		end
	end

	local function parseFunctionStatement()
		pos += 1
		local nameToken = expectName()
		local binding = lookup(nameToken.v)
		if binding == nil then
			noteGlobal(nameToken.v, nameToken.line)
		end
		local isPlain = true
		local isMethod = false
		while acceptOp(".") do
			expectName()
			isPlain = false
		end
		if acceptOp(":") then
			expectName()
			isMethod = true
			isPlain = false
		end
		if isPlain and binding ~= nil then
			binding.reassigned = true
		end
		parseFunctionBody(isMethod)
	end

	local function parseIfStatement()
		pos += 1
		parseExpr()
		expectKw("then")
		pushScope()
		parseBlock()
		popScope()
		while acceptKw("elseif") do
			parseExpr()
			expectKw("then")
			pushScope()
			parseBlock()
			popScope()
		end
		if acceptKw("else") then
			pushScope()
			parseBlock()
			popScope()
		end
		expectKw("end")
	end

	local function parseForStatement()
		pos += 1
		local names = {}
		repeat
			local nameToken = expectName()
			if acceptOp(":") then
				parseType()
			end
			table.insert(names, nameToken.v)
		until not acceptOp(",")
		local iterator = nil
		if acceptOp("=") then
			parseExpr()
			expectOp(",")
			parseExpr()
			if acceptOp(",") then
				parseExpr()
			end
		else
			expectKw("in")
			local exprs = parseExprList()
			if #exprs == 1 then
				iterator = exprs[1]
			end
		end
		expectKw("do")
		pushScope()
		for index, name in names do
			-- for _, 값 in 반복자 do: 두 번째 변수가 반복자의 원소다
			declare(name, { kind = "loop", loopOf = index == 2 and iterator or nil })
		end
		parseBlock()
		expectKw("end")
		popScope()
	end

	local function parseTypeStatement()
		pos += 1
		if acceptKw("function") then
			expectName()
			parseFunctionBody(false)
			return
		end
		expectName()
		if isOp(peek(), "<") then
			parseGenericDeclaration()
		end
		expectOp("=")
		parseType()
	end

	-- @native, @checked, @[속성 …] 같은 함수 속성
	local function skipAttribute()
		pos += 1
		if isOp(peek(), "[") then
			local depth = 0
			repeat
				local token = peek()
				if token.k == "eof" then
					fail("속성이 닫히지 않았다", token)
				end
				if isOp(token, "[") then
					depth += 1
				elseif isOp(token, "]") then
					depth -= 1
				end
				pos += 1
			until depth == 0
		else
			expectName()
		end
	end

	local function parseExpressionStatement()
		local first = parsePrefixExpr()
		local token = peek()
		if isOp(token, "=") or isOp(token, ",") or (token.k == "op" and COMPOUND_OPERATORS[token.v] == true) then
			local targets = { first }
			while acceptOp(",") do
				table.insert(targets, parsePrefixExpr())
			end
			local operator = peek()
			if isOp(operator, "=") then
				pos += 1
				local exprs = parseExprList()
				for index, target in targets do
					noteAssignment(target, exprs[index])
				end
			elseif operator.k == "op" and COMPOUND_OPERATORS[operator.v] == true then
				pos += 1
				parseExpr()
				for _, target in targets do
					noteAssignment(target, nil)
				end
			else
				fail("대입 연산자가 와야 하는데 " .. describeToken(operator), operator)
			end
		elseif first.k ~= "Call" and first.k ~= "MethodCall" then
			fail("문장은 호출이거나 대입이어야 한다", token)
		end
	end

	local function startsContinueStatement(following)
		return following.k ~= "op" or following.v == ";" or following.v == "@"
	end

	local function parseStatement()
		local token = peek()
		if token.k == "kw" then
			local word = token.v
			if word == "local" then
				parseLocalStatement()
			elseif word == "function" then
				parseFunctionStatement()
			elseif word == "if" then
				parseIfStatement()
			elseif word == "for" then
				parseForStatement()
			elseif word == "while" then
				pos += 1
				parseExpr()
				expectKw("do")
				pushScope()
				parseBlock()
				popScope()
				expectKw("end")
			elseif word == "do" then
				pos += 1
				pushScope()
				parseBlock()
				popScope()
				expectKw("end")
			elseif word == "repeat" then
				pos += 1
				pushScope()
				parseBlock()
				expectKw("until")
				parseExpr()
				popScope()
			elseif word == "return" then
				pos += 1
				local following = peek()
				if
					not (
						following.k == "eof"
						or (following.k == "kw" and BLOCK_ENDERS[following.v])
						or isOp(following, ";")
					)
				then
					parseExprList()
				end
			elseif word == "break" then
				pos += 1
			else
				fail("문장이 와야 하는데 " .. describeToken(token), token)
			end
		elseif isOp(token, ";") then
			pos += 1
		elseif isOp(token, "@") then
			skipAttribute()
		elseif token.k == "name" then
			local following = peek(1)
			if token.v == "type" and (following.k == "name" or isKw(following, "function")) then
				parseTypeStatement()
			elseif token.v == "export" and following.k == "name" and following.v == "type" then
				pos += 1
				parseTypeStatement()
			elseif token.v == "continue" and startsContinueStatement(following) then
				pos += 1
			else
				parseExpressionStatement()
			end
		elseif isOp(token, "(") then
			-- (식):메서드() 처럼 괄호로 시작하는 호출·대입 문장
			parseExpressionStatement()
		else
			fail("문장이 와야 하는데 " .. describeToken(token), token)
		end
	end

	function parseBlock()
		while true do
			local token = peek()
			if token.k == "eof" or (token.k == "kw" and BLOCK_ENDERS[token.v]) then
				return
			end
			parseStatement()
		end
	end

	parseBlock()
	if peek().k ~= "eof" then
		fail("예상하지 못한 " .. describeToken(peek()))
	end
	return { Requires = requires, Globals = globals }
end

-- 소스를 분석해서 { Requires, Globals, IgnoredLines } 를 돌려준다.
--   Requires: { Line, EndLine, Arg(식 트리 또는 nil), ArgText(첫 인자 원문) } — require(...) 호출마다 하나
--   Globals:  { Name, Line } — 지역 변수로 가려지지 않은 이름 사용. options.GlobalFilter(집합)가 있으면 그 이름만
--   IgnoredLines: { [줄] = true } — `requires:ignore` 주석이 있는 줄
-- 문법 오류는 { ParseError = true, Line, Message } 를 error 로 던진다.
function RequireGraph.scan(source, options)
	local lexed = RequireGraph.tokenize(source)
	local parsed = parseTokens(lexed.Tokens, source, options)
	return { Requires = parsed.Requires, Globals = parsed.Globals, IgnoredLines = lexed.IgnoredLines }
end

----------------------------------------------------------------------
-- 3. 가상 인스턴스 트리 (Rojo 규칙)
----------------------------------------------------------------------

local function newNode(name, class, parent)
	local node = { Name = name, Class = class, Parent = parent, Children = {}, ByName = {} }
	if parent ~= nil then
		table.insert(parent.Children, node)
		if parent.ByName[name] == nil then
			parent.ByName[name] = node
		end
	end
	return node
end

-- 파일 이름 → 인스턴스 정보. nil 이면 Rojo 가 인스턴스로 만들지 않는 파일(점 파일, 메타 파일, 알 수 없는 확장자).
--   Class: 만들어지는 클래스, Name: 인스턴스 이름, Script: 스크립트인가, HasSource: 소스 파일 경로를 노드에 남기는가
local function classifyFile(fileName)
	if string.sub(fileName, 1, 1) == "." then
		return nil
	end
	for _, extension in { ".luau", ".lua" } do
		if hasSuffix(fileName, extension) then
			local stem = string.sub(fileName, 1, -#extension - 1)
			if hasSuffix(stem, ".server") and #stem > #".server" then
				return {
					Class = "Script",
					Name = string.sub(stem, 1, -#".server" - 1),
					Script = true,
					HasSource = true,
				}
			elseif hasSuffix(stem, ".client") and #stem > #".client" then
				return {
					Class = "LocalScript",
					Name = string.sub(stem, 1, -#".client" - 1),
					Script = true,
					HasSource = true,
				}
			elseif #stem > 0 then
				return { Class = "ModuleScript", Name = stem, Script = true, HasSource = true }
			end
			return nil
		end
	end
	if hasSuffix(fileName, ".meta.json") or hasSuffix(fileName, ".project.json") then
		return nil
	end
	if hasSuffix(fileName, ".model.json") then
		return { Class = "Model", Name = string.sub(fileName, 1, -#".model.json" - 1) }
	end
	for _, extension in { ".json", ".toml", ".yaml", ".yml" } do
		if hasSuffix(fileName, extension) and #fileName > #extension then
			return { Class = "ModuleScript", Name = string.sub(fileName, 1, -#extension - 1), HasSource = true }
		end
	end
	local others = {
		[".csv"] = "LocalizationTable",
		[".txt"] = "StringValue",
		[".rbxm"] = "Model",
		[".rbxmx"] = "Model",
	}
	for extension, class in others do
		if hasSuffix(fileName, extension) and #fileName > #extension then
			return { Class = class, Name = string.sub(fileName, 1, -#extension - 1) }
		end
	end
	return nil
end

-- 파일 목록(경로 → 내용)과 빈 폴더 목록에서 폴더별 목록을 만든다.
local function buildIndex(files, dirs)
	local index = {}
	local fileSet = {}

	local function ensureDir(path)
		local existing = index[path]
		if existing ~= nil then
			return existing
		end
		local entry = { Files = {}, Dirs = {} }
		index[path] = entry
		if path ~= "" then
			local parent, name = splitPath(path)
			ensureDir(parent).Dirs[name] = true
		end
		return entry
	end

	ensureDir("")
	for path in files do
		local normalized = normalizePath(path)
		local dir, name = splitPath(normalized)
		ensureDir(dir).Files[name] = true
		fileSet[normalized] = true
	end
	for _, dir in dirs or {} do
		ensureDir(normalizePath(dir))
	end
	return index, fileSet
end

-- 디렉터리 하나를 node 아래에 펼친다. init 스크립트가 있으면 node 자체가 그 스크립트가 된다.
local function populateDirectory(node, dirPath, index)
	local entry = index[dirPath]
	local fileNames = sortedKeys(entry.Files)
	local dirNames = sortedKeys(entry.Dirs)

	for _, fileName in fileNames do
		local info = classifyFile(fileName)
		if info ~= nil and info.Script and info.Name == "init" and node.File == nil then
			node.Class = info.Class
			node.File = joinPath(dirPath, fileName)
		end
	end
	for _, fileName in fileNames do
		local info = classifyFile(fileName)
		if info ~= nil and not (info.Script and info.Name == "init") then
			local child = newNode(info.Name, info.Class, node)
			if info.HasSource then
				child.File = joinPath(dirPath, fileName)
			end
		end
	end
	for _, dirName in dirNames do
		local child = newNode(dirName, "Folder", node)
		populateDirectory(child, joinPath(dirPath, dirName), index)
	end
end

local function addProjectNode(name, definition, parent, index, fileSet, problems)
	local className = definition["$className"]
	local inferredClass = className
	if inferredClass == nil then
		if parent == nil then
			inferredClass = "DataModel"
		elseif parent.Class == "DataModel" then
			inferredClass = name -- DataModel 바로 아래는 서비스(이름 = 클래스)
		else
			inferredClass = "Folder"
		end
	end
	local node = newNode(name, inferredClass, parent)

	local path = definition["$path"]
	if type(path) == "string" then
		local normalized = normalizePath(path)
		if index[normalized] ~= nil then
			populateDirectory(node, normalized, index)
		elseif fileSet[normalized] then
			local _, fileName = splitPath(normalized)
			local info = classifyFile(fileName)
			if info ~= nil then
				node.Class = info.Class
				if info.HasSource then
					node.File = normalized
				end
			end
		else
			table.insert(problems, string.format("$path '%s' 가 존재하지 않는다 (%s)", path, name))
		end
	end

	local hasDeclaredChildren = false
	for _, key in sortedKeys(definition) do
		local child = definition[key]
		if string.sub(key, 1, 1) ~= "$" and type(child) == "table" then
			hasDeclaredChildren = true
			addProjectNode(key, child, node, index, fileSet, problems)
		end
	end

	-- DataModel 바로 아래 서비스인데 경로도 자식도 선언되지 않았으면 런타임에 내용이 생기는 서비스다
	if parent ~= nil and parent.Class == "DataModel" and path == nil and not hasDeclaredChildren then
		node.Open = true
	end
	return node
end

-- default.project.json 을 디코딩한 테이블(project)과 파일 목록으로 Rojo 규칙의 인스턴스 트리를 만든다.
--   files: { [프로젝트 루트 기준 경로] = 내용 } (스크립트가 아닌 파일은 내용을 "" 로 두어도 된다)
--   dirs:  파일이 없는 빈 폴더 경로 목록(선택)
-- 돌려주는 값: { Root, Problems(프로젝트 파일 문제 문자열), ScriptNodes(분석 대상 Luau 노드), NodeByFile }
function RequireGraph.buildTree(project, files, dirs)
	local index, fileSet = buildIndex(files, dirs)
	local problems = {}
	local definition = project.tree or {}
	local root = addProjectNode("game", definition, nil, index, fileSet, problems)
	root.Class = definition["$className"] or "DataModel"
	root.Open = true

	local scriptNodes = {}
	local nodeByFile = {}
	local function collect(node)
		if node.File ~= nil and nodeByFile[node.File] == nil then
			nodeByFile[node.File] = node
			if hasSuffix(node.File, ".luau") or hasSuffix(node.File, ".lua") then
				table.insert(scriptNodes, node)
			end
		end
		for _, child in node.Children do
			collect(child)
		end
	end
	collect(root)
	return { Root = root, Problems = problems, ScriptNodes = scriptNodes, NodeByFile = nodeByFile }
end

-- 노드의 경로 문자열(예: "ReplicatedStorage.Shared.Util")
local function nodePath(node)
	local parts = {}
	local current = node
	while current ~= nil and current.Parent ~= nil do
		table.insert(parts, 1, current.Name)
		current = current.Parent
	end
	if #parts == 0 then
		return "game"
	end
	return table.concat(parts, ".")
end

-- "ReplicatedStorage.Shared.Util" 같은 경로로 노드를 찾는다(앞의 "game." 은 생략 가능). 없으면 nil.
function RequireGraph.getNode(tree, path)
	local current = tree.Root
	for part in string.gmatch(path, "[^%.]+") do
		if not (current == tree.Root and part == "game") then
			current = current.ByName[part]
			if current == nil then
				return nil
			end
		end
	end
	return current
end

----------------------------------------------------------------------
-- 4. require 인자 평가
--    값: node{node} / nodes{list: GetChildren 결과} / member{list: 그중 하나(반복 변수)} / string{value}
--        missing{parent, name} / unknown{reason}
----------------------------------------------------------------------

local function unknownValue(reason)
	return { k = "unknown", reason = reason }
end

local function nodeValue(node)
	return { k = "node", node = node }
end

local function isInstanceClass(node, className)
	if className == "Instance" or className == node.Class then
		return true
	end
	if className == "LuaSourceContainer" then
		return SCRIPT_CLASSES[node.Class] == true
	elseif className == "BaseScript" then
		return node.Class == "Script" or node.Class == "LocalScript"
	end
	return false
end

local function childOf(node, name)
	local child = node.ByName[name]
	if child ~= nil then
		return nodeValue(child)
	end
	if node.Open or node.Virtual then
		return unknownValue(string.format("%s 의 내용은 런타임에 정해져서 알 수 없다", nodePath(node)))
	end
	return { k = "missing", parent = node, name = name }
end

local function findDescendant(node, name)
	for _, child in node.Children do
		if child.Name == name then
			return child
		end
		local found = findDescendant(child, name)
		if found ~= nil then
			return found
		end
	end
	return nil
end

local function collectDescendants(node, list)
	for _, child in node.Children do
		table.insert(list, child)
		collectDescendants(child, list)
	end
	return list
end

local evaluate

local function evaluateMember(base, name)
	if base.k == "missing" or base.k == "unknown" then
		return base
	end
	if base.k ~= "node" then
		return unknownValue(string.format("'%s' 접근 대상의 값을 알 수 없다", name))
	end
	local node = base.node
	if name == "Parent" then
		if node.Parent == nil then
			return unknownValue("최상위 노드의 Parent 는 없다")
		end
		return nodeValue(node.Parent)
	elseif name == "Name" then
		return { k = "string", value = node.Name }
	elseif name == "ClassName" then
		return { k = "string", value = node.Class }
	end
	return childOf(node, name)
end

local function evaluateBinding(binding, name, context)
	if binding.reassigned then
		return unknownValue(string.format("지역 변수 '%s' 가 다시 대입된다", name))
	end
	if binding.evaluating then
		return unknownValue(string.format("지역 변수 '%s' 가 자기 자신을 참조한다", name))
	end
	binding.evaluating = true
	local value
	if binding.kind == "local" and binding.init ~= nil then
		value = evaluate(binding.init, context)
	elseif binding.kind == "loop" and binding.loopOf ~= nil then
		local iterated = evaluate(binding.loopOf, context)
		if iterated.k == "nodes" then
			value = { k = "member", list = iterated.list }
		elseif iterated.k == "missing" or iterated.k == "unknown" then
			value = iterated
		else
			value = unknownValue(string.format("반복 변수 '%s' 의 원소를 알 수 없다", name))
		end
	elseif binding.kind == "param" then
		value = unknownValue(string.format("함수 인자 '%s' 의 값은 호출할 때 정해진다", name))
	elseif binding.kind == "uninit" then
		value = unknownValue(string.format("지역 변수 '%s' 에 값이 대입되지 않았다", name))
	else
		value = unknownValue(string.format("지역 변수 '%s' 의 값을 알 수 없다", name))
	end
	binding.evaluating = nil
	return value
end

local function evaluateService(context, serviceName)
	for _, child in context.Root.Children do
		if child.Class == serviceName or child.Name == serviceName then
			return nodeValue(child)
		end
	end
	-- 프로젝트에 선언되지 않은 서비스: 내용을 알 수 없는 가상 노드
	local virtual = { Name = serviceName, Class = serviceName, Parent = context.Root, Children = {}, ByName = {} }
	virtual.Virtual = true
	return nodeValue(virtual)
end

local function evaluateMethod(expr, context)
	local base = evaluate(expr.base, context)
	if base.k == "missing" or base.k == "unknown" then
		return base
	end
	local method = expr.method
	if base.k ~= "node" then
		return unknownValue(string.format(":%s 호출 대상의 값을 알 수 없다", method))
	end
	local node = base.node

	if method == "GetChildren" then
		return { k = "nodes", list = table.clone(node.Children) }
	elseif method == "GetDescendants" then
		return { k = "nodes", list = collectDescendants(node, {}) }
	end

	local firstArg = expr.args[1] ~= nil and evaluate(expr.args[1], context) or nil
	if firstArg ~= nil and (firstArg.k == "missing" or firstArg.k == "unknown") then
		return firstArg
	end
	if firstArg == nil or firstArg.k ~= "string" then
		return unknownValue(string.format(":%s 의 이름 인자를 알 수 없다", method))
	end
	local argument = firstArg.value

	if method == "WaitForChild" then
		return childOf(node, argument)
	elseif method == "FindFirstChild" then
		local recursive = expr.args[2]
		if recursive ~= nil and recursive.k == "Bool" and recursive.value then
			local found = findDescendant(node, argument)
			if found ~= nil then
				return nodeValue(found)
			end
			return { k = "missing", parent = node, name = argument }
		end
		return childOf(node, argument)
	elseif method == "FindFirstChildOfClass" or method == "FindFirstChildWhichIsA" then
		for _, child in node.Children do
			if child.Class == argument or (method == "FindFirstChildWhichIsA" and isInstanceClass(child, argument)) then
				return nodeValue(child)
			end
		end
		return { k = "missing", parent = node, name = argument, byClass = true }
	elseif method == "GetService" then
		if node.Class ~= "DataModel" then
			return unknownValue("GetService 는 game 에서만 평가한다")
		end
		return evaluateService(context, argument)
	elseif
		method == "FindFirstAncestor"
		or method == "FindFirstAncestorOfClass"
		or method == "FindFirstAncestorWhichIsA"
	then
		local current = node.Parent
		while current ~= nil do
			if method == "FindFirstAncestor" then
				if current.Name == argument then
					return nodeValue(current)
				end
			elseif
				current.Class == argument
				or (method == "FindFirstAncestorWhichIsA" and isInstanceClass(current, argument))
			then
				return nodeValue(current)
			end
			current = current.Parent
		end
		return { k = "missing", parent = node, name = argument, ancestor = true }
	end
	return unknownValue(string.format("지원하지 않는 메서드 :%s", method))
end

function evaluate(expr, context)
	local kind = expr.k
	if kind == "String" then
		return { k = "string", value = expr.value }
	elseif kind == "Paren" then
		return evaluate(expr.inner, context)
	elseif kind == "Name" then
		if expr.binding ~= nil then
			return evaluateBinding(expr.binding, expr.name, context)
		end
		local name = expr.name
		if name == "script" then
			return nodeValue(context.SelfNode)
		elseif name == "game" then
			return nodeValue(context.Root)
		elseif name == "workspace" or name == "Workspace" then
			return evaluateService(context, "Workspace")
		end
		return unknownValue(string.format("'%s' 의 값을 알 수 없다", name))
	elseif kind == "Index" then
		return evaluateMember(evaluate(expr.base, context), expr.key)
	elseif kind == "IndexExpr" then
		local base = evaluate(expr.base, context)
		local key = evaluate(expr.key, context)
		if base.k == "missing" or base.k == "unknown" then
			return base
		end
		if key.k ~= "string" then
			return unknownValue("대괄호 안의 이름을 알 수 없다")
		end
		return evaluateMember(base, key.value)
	elseif kind == "MethodCall" then
		return evaluateMethod(expr, context)
	elseif kind == "Call" then
		local callee = expr.callee
		if callee.k == "Name" and callee.binding == nil then
			if callee.name == "assert" or callee.name == "ipairs" or callee.name == "pairs" then
				if expr.args[1] ~= nil then
					return evaluate(expr.args[1], context)
				end
			elseif callee.name == "require" then
				return unknownValue("require 의 반환값은 모듈이 정한다")
			end
		end
		return unknownValue("함수 호출의 결과를 알 수 없다")
	end
	return unknownValue("지원하지 않는 식")
end

-- 평가 결과 → 대상 ModuleScript 목록, 또는 (nil, Kind, 메시지)
local function resolveTargets(value, argText)
	if value.k == "node" then
		if value.node.Class == "ModuleScript" then
			return { value.node }
		end
		return nil,
			"notModule",
			string.format(
				"require 대상이 ModuleScript 가 아니다: %s (%s 의 클래스는 %s)",
				argText,
				nodePath(value.node),
				value.node.Class
			)
	elseif value.k == "member" then
		local list = {}
		for _, node in value.list do
			if node.Class == "ModuleScript" then
				table.insert(list, node)
			end
		end
		return list
	elseif value.k == "missing" then
		local what
		if value.ancestor then
			what = string.format("이름이 '%s' 인 조상을 %s 위에서", value.name, nodePath(value.parent))
		elseif value.byClass then
			what = string.format("클래스가 '%s' 인 자식을 %s 안에서", value.name, nodePath(value.parent))
		else
			what = string.format("'%s' 을(를) %s 안에서", value.name, nodePath(value.parent))
		end
		return nil,
			"missing",
			string.format("존재하지 않는 require 경로: %s (%s 찾을 수 없다)", argText, what)
	end
	local reason = value.k == "unknown" and value.reason or "경로가 아닌 값이다"
	return nil,
		"unresolved",
		string.format("require 경로를 해석할 수 없다: %s — %s%s", argText, reason, IGNORE_HINT)
end

----------------------------------------------------------------------
-- 5. 의존 그래프: 순환(Tarjan), 계층
----------------------------------------------------------------------

-- graph: { [정점] = { 정점, ... } }. 순환에 속한 강연결 요소(크기 2 이상이거나 자기 자신을 가리키는 것)를 모두 돌려준다.
-- 각 요소와 전체 목록은 이름순으로 정렬한다.
function RequireGraph.findCycles(graph)
	local vertices = {}
	local seen = {}
	for from, targets in graph do
		if not seen[from] then
			seen[from] = true
			table.insert(vertices, from)
		end
		for _, to in targets do
			if not seen[to] then
				seen[to] = true
				table.insert(vertices, to)
			end
		end
	end
	table.sort(vertices)

	local order = {}
	local lowlink = {}
	local onStack = {}
	local stack = {}
	local counter = 0
	local components = {}

	local function sortedTargets(vertex)
		local targets = table.clone(graph[vertex] or {})
		table.sort(targets)
		return targets
	end

	local function strongConnect(vertex)
		counter += 1
		order[vertex] = counter
		lowlink[vertex] = counter
		table.insert(stack, vertex)
		onStack[vertex] = true
		local targets = sortedTargets(vertex)
		for _, target in targets do
			if order[target] == nil then
				strongConnect(target)
				lowlink[vertex] = math.min(lowlink[vertex], lowlink[target])
			elseif onStack[target] then
				lowlink[vertex] = math.min(lowlink[vertex], order[target])
			end
		end
		if lowlink[vertex] == order[vertex] then
			local component = {}
			repeat
				local member = table.remove(stack)
				onStack[member] = nil
				table.insert(component, member)
			until member == vertex
			table.sort(component)
			local isCycle = #component > 1 or table.find(targets, vertex) ~= nil
			if isCycle then
				table.insert(components, component)
			end
		end
	end

	for _, vertex in vertices do
		if order[vertex] == nil then
			strongConnect(vertex)
		end
	end
	table.sort(components, function(a, b)
		return a[1] < b[1]
	end)
	return components
end

-- 강연결 요소 안에서 사전순 첫 정점에서 출발해 다시 그 정점으로 돌아오는 가장 짧은 경로(BFS). { a, b, ..., a }
local function shortestCycle(component, graph)
	local inComponent = {}
	for _, vertex in component do
		inComponent[vertex] = true
	end
	local start = component[1]
	local queue = { start }
	local parentOf = { [start] = false }
	local head = 1
	while head <= #queue do
		local vertex = queue[head]
		head += 1
		local targets = table.clone(graph[vertex] or {})
		table.sort(targets)
		for _, target in targets do
			if target == start then
				local reversed = {}
				local current = vertex
				while current do
					table.insert(reversed, current)
					current = parentOf[current]
				end
				local path = {}
				for index = #reversed, 1, -1 do
					table.insert(path, reversed[index])
				end
				table.insert(path, start)
				return path
			elseif inComponent[target] and parentOf[target] == nil then
				parentOf[target] = vertex
				table.insert(queue, target)
			end
		end
	end
	return { start, start }
end

-- node 가 서비스/컨트롤러 폴더 바로 아래의 모듈(또는 그 모듈의 내부 모듈)이면 (소유 모듈, 그 폴더)
local function layerOwner(node)
	local current = node
	while current.Parent ~= nil do
		local parent = current.Parent
		if LAYER_FOLDERS[parent.Name] ~= nil and parent.Class == "Folder" then
			if SCRIPT_CLASSES[current.Class] then
				return current, parent
			end
			return nil, nil
		end
		if not SCRIPT_CLASSES[parent.Class] then
			return nil, nil
		end
		current = parent
	end
	return nil, nil
end

-- 최상위 컨테이너(DataModel 바로 아래 서비스)의 이름
local function containerOf(node)
	local current = node
	while current.Parent ~= nil and current.Parent.Parent ~= nil do
		current = current.Parent
	end
	return current.Name
end

----------------------------------------------------------------------
-- 6. 순수 파일 규칙
----------------------------------------------------------------------

local function hasPureMarker(source)
	local stop = 0
	for _ = 1, PURE_MARKER_SCAN_LINES do
		local newline = string.find(source, "\n", stop + 1, true)
		if newline == nil then
			stop = #source
			break
		end
		stop = newline
	end
	return string.find(string.sub(source, 1, stop), PURE_MARKER, 1, true) ~= nil
end

-- 순수 파일이면 그 이유(표시용 문자열), 아니면 nil.
--   src/shared/Logic·Data 전체, Config·Assets(init 제외), 첫 5줄 안에 [순수] 가 있는 src/shared/Util 파일
function RequireGraph.pureReason(path, source)
	local normalized = normalizePath(path)
	for _, rule in PURE_DIRS do
		if hasPrefix(normalized, rule.Prefix) then
			local _, name = splitPath(normalized)
			if rule.SkipInit and hasPrefix(name, "init.") then
				return nil
			end
			return rule.Label
		end
	end
	if hasPrefix(normalized, UTIL_PREFIX) and hasPureMarker(source or "") then
		return "Util [순수]"
	end
	return nil
end

----------------------------------------------------------------------
-- 7. 전체 점검
----------------------------------------------------------------------

-- 순수 파일의 위반을 report 한다: require 와 Roblox 전역 사용이 곧 위반이다. (순수 파일의 require 는 해석하지 않는다)
local function checkPureFile(file, pureReason, scanned, report)
	local reported = {}
	for _, use in scanned.Globals do
		local key = use.Line .. ":" .. use.Name
		if not scanned.IgnoredLines[use.Line] and not reported[key] then
			reported[key] = true
			if use.Name == "require" then
				report(
					file,
					use.Line,
					"pureRequire",
					string.format(
						"순수 파일(%s)에서 require 를 쓸 수 없다: 의존하는 설정·데이터·규칙은 함수 인자로 주입한다",
						pureReason
					)
				)
			else
				report(
					file,
					use.Line,
					"pureGlobal",
					string.format(
						"순수 파일(%s)에서 Roblox 전역 '%s' 를 쓸 수 없다: Lune 에서 돌 수 있어야 한다",
						pureReason,
						use.Name
					)
				)
			end
		end
	end
end

-- 가져온 모듈 target 이 계층 규칙을 어기는지 검사해서 report 한다.
local function checkLayers(file, line, node, target, report)
	-- 서비스끼리/컨트롤러끼리 직접 require 금지(서비스 안의 내부 모듈은 그 서비스 소유로 본다)
	local fromOwner, fromFolder = layerOwner(node)
	local toOwner, toFolder = layerOwner(target)
	if fromOwner ~= nil and toOwner ~= nil and fromFolder == toFolder and fromOwner ~= toOwner then
		local layer = LAYER_FOLDERS[fromFolder.Name]
		report(
			file,
			line,
			"layer",
			string.format(
				"%s끼리 직접 require 할 수 없다: %s → %s (%s.%s 로 접근하고 Init 이후에만 호출한다)",
				layer.Label,
				fromOwner.Name,
				toOwner.Name,
				layer.Access,
				toOwner.Name
			)
		)
	end

	-- 서버 전용 모듈을 클라이언트/공용 코드가 require 하면 클라이언트에서 실패한다
	if SERVER_ONLY_CONTAINERS[containerOf(target)] and not SERVER_ONLY_CONTAINERS[containerOf(node)] then
		report(
			file,
			line,
			"serverOnly",
			string.format(
				"서버 전용 모듈을 클라이언트/공용 코드에서 require 할 수 없다: %s (%s)",
				nodePath(target),
				containerOf(target)
			)
		)
	end
end

-- 일반(순수가 아닌) 파일의 require 를 해석해서 오류를 report 하고 의존 간선과 계층 위반을 기록한다.
local function checkRequires(node, scanned, tree, addEdge, report, stats)
	local file = node.File
	local context = { SelfNode = node, Root = tree.Root }
	for _, call in scanned.Requires do
		local ignored = false
		for line = call.Line, call.EndLine do
			ignored = ignored or scanned.IgnoredLines[line] == true
		end
		if not ignored then
			stats.Requires += 1
			local value
			if call.Arg ~= nil then
				value = evaluate(call.Arg, context)
			else
				value = unknownValue("require 에 인자가 없다")
			end
			local targets, kind, message = resolveTargets(value, call.ArgText)
			if targets == nil then
				report(file, call.Line, kind, message)
			else
				for _, target in targets do
					if target.File ~= nil then
						addEdge(file, target.File, call.Line)
					end
					checkLayers(file, call.Line, node, target, report)
				end
			end
		end
	end
end

-- 입력: { Project = default.project.json 디코딩 결과, Files = { [경로] = 내용 }, Dirs = 빈 폴더 목록(선택),
--         Options = { ProjectFile = 프로젝트 파일 이름(메시지용) }? }
-- 출력: { Diagnostics = { Diagnostic }(파일·줄 순), Stats = { Scripts, Requires, Edges }, Edges = { [파일] = { [대상 파일] = 줄 } }, Tree }
function RequireGraph.analyze(input)
	local files = {}
	for path, content in input.Files or {} do
		files[normalizePath(path)] = content
	end
	local options = input.Options or {}
	local projectFile = options.ProjectFile or "default.project.json"
	local tree = RequireGraph.buildTree(input.Project, files, input.Dirs)

	local diagnostics = {}
	local function report(file, line, kind, message)
		table.insert(diagnostics, { File = file, Line = line, Kind = kind, Message = message })
	end

	for _, problem in tree.Problems do
		report(projectFile, 1, "project", problem)
	end

	local stats = { Scripts = 0, Requires = 0, Edges = 0 }
	local graph = {} -- 파일 → { 대상 파일 }
	local edgeLines = {} -- 파일 → { 대상 파일 → 줄 }

	local function addEdge(fromFile, toFile, line)
		local lines = edgeLines[fromFile]
		if lines == nil then
			lines = {}
			edgeLines[fromFile] = lines
			graph[fromFile] = {}
		end
		if lines[toFile] == nil then
			lines[toFile] = line
			table.insert(graph[fromFile], toFile)
			stats.Edges += 1
		end
	end

	local function analyzeScript(node)
		local file = node.File
		local source = files[file] or ""
		local scanOk, scanned = pcall(RequireGraph.scan, source, { GlobalFilter = GLOBAL_FILTER })
		if not scanOk then
			if type(scanned) == "table" and scanned.ParseError then
				report(
					file,
					scanned.Line,
					"parse",
					"구문을 해석하지 못했다: "
						.. scanned.Message
						.. " (점검 도구가 지원하지 않는 구문이면 lib/RequireGraph 를 고친다)"
				)
				return
			end
			error(scanned, 0)
		end
		local pureReason = RequireGraph.pureReason(file, source)
		if pureReason ~= nil then
			checkPureFile(file, pureReason, scanned, report)
		else
			checkRequires(node, scanned, tree, addEdge, report, stats)
		end
	end

	for _, node in tree.ScriptNodes do
		stats.Scripts += 1
		local ok, err = pcall(analyzeScript, node)
		if not ok then
			report(node.File, 1, "internal", "점검 도구 내부 오류: " .. tostring(err))
		end
	end

	-- 순환 require
	for _, component in RequireGraph.findCycles(graph) do
		local path = shortestCycle(component, graph)
		local anchorFile = path[1]
		local anchorLine = (edgeLines[anchorFile] and edgeLines[anchorFile][path[2]]) or 1
		local message = "순환 require: " .. table.concat(path, " → ")
		if #component > #path - 1 then
			message ..= string.format(
				" (순환에 포함된 파일 %d개: %s)",
				#component,
				table.concat(component, ", ")
			)
		end
		report(anchorFile, anchorLine, "cycle", message)
	end

	table.sort(diagnostics, function(a, b)
		if a.File ~= b.File then
			return a.File < b.File
		elseif a.Line ~= b.Line then
			return a.Line < b.Line
		end
		return a.Message < b.Message
	end)

	return { Diagnostics = diagnostics, Stats = stats, Edges = edgeLines, Tree = tree }
end

-- "파일:줄 메시지"
function RequireGraph.formatDiagnostic(diagnostic)
	return string.format("%s:%d %s", diagnostic.File, diagnostic.Line, diagnostic.Message)
end

return RequireGraph
