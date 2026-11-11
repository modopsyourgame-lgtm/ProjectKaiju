--!strict
-- [순수] PC 조작 ↔ 터치 대응 정적 점검(12-나). 계약: docs/stages/stage-12-13.md §3.3. 표 = Data/TouchActions. 구현: hud-layout 패키지.
-- 파일 읽기·Config 는 인자로 주입한다(require·io 없음). audit 는 문제 문구 목록을 돌려준다(빈 배열 = 통과).
-- 검사: (1) 모든 항목에 Id·Context·Pc·Touch (2) Pc.Kind == "Key"/"Prompt" 의 ConfigPath 가 Config 에서 문자열(또는 문자열 배열)로 풀린다
--   (3) Pc.Literal 이 있으면 Source 파일 텍스트에 "Enum.KeyCode.<이름>"(뒤에 식별자 문자 없음) 또는 따옴표 친 "<이름>"(키 이름 표)이 들어 있다 (4) Touch.Kind == "Button" 이면 Source 파일에 Marker 문자열이 있고 Element 가 ElementIds 에 있다
--   (5) Touch.Kind == "None" 이면 Waiver 가 비어 있지 않다(개수는 waivers() 로 센다) (6) Id 중복 없음.
-- 역방향 검사(빠진 PC 키 잡기): collectConfigKeys(config) 가 Config 에서 PC 키 설정 경로를 모아 주면 표의 ConfigPath 에 없는 것을 missingKeys 로 돌려준다.

local TouchParity = {}

export type Action = {
	Id: string,
	Context: string,
	Pc: { Kind: string, ConfigPath: string?, Literal: string?, Source: string?, Note: string? },
	Touch: { Kind: string, Element: string?, Source: string?, Marker: string?, Note: string?, Waiver: string? },
}

export type Context = {
	Config: any, -- Config 전체(섹션 테이블 모음, Lune 에서는 t.load 로 모은 것)
	ReadSource: (path: string) -> string?, -- 프로젝트 루트 기준 파일 텍스트(없으면 nil)
	ElementIds: { [string]: boolean }, -- HudLayout.collect 가 어떤 장면·터치 화면에서든 돌려주는 요소 ID 집합
}

-- 점(.)으로 이은 경로를 Config 에서 푼다. 못 풀면 nil.
function TouchParity.resolve(config: any, path: string): any
	local current: any = config
	for part in string.gmatch(path, "[^%.]+") do
		if type(current) ~= "table" then
			return nil
		end
		current = current[part]
		if current == nil then
			return nil
		end
	end
	return current
end

-- 값이 문자열이거나 문자열만 든 비어 있지 않은 배열인가(PC 키 설정의 모양)
local function isKeyValue(value: any): boolean
	if type(value) == "string" then
		return #value > 0
	end
	if type(value) ~= "table" or #value == 0 then
		return false
	end
	for _, item in value do
		if type(item) ~= "string" or #item == 0 then
			return false
		end
	end
	return true
end

local function contains(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

-- 소스에 키 이름 literal 이 실제 키 코드로 들어 있는가. 부분 문자열("R" 이 "Reload" 에 걸리는 것)을 막으려고 두 모양만 인정한다:
--   (a) "Enum.KeyCode.<이름>" 뒤에 식별자 문자(영문·숫자·_)가 이어지지 않는 것 (RightShift 는 R 이 아니다)
--   (b) 따옴표로 감싼 "<이름>" — NUMBER_KEY_NAMES 같은 키 이름 표(Enum.KeyCode[name] 으로 읽는 곳)용. 표 안의 "One" 이 이 모양이다.
local function hasKeyCode(text: string, name: string): boolean
	local prefix = "Enum.KeyCode." .. name
	local from = 1
	while true do
		local _, last = string.find(text, prefix, from, true)
		if last == nil then
			break
		end
		if string.match(string.sub(text, last + 1, last + 1), "^[%w_]$") == nil then
			return true
		end
		from = last + 1
	end
	return contains(text, '"' .. name .. '"')
end

local function auditPc(pc: any, ctx: Context, fail: (string) -> ())
	if type(pc) ~= "table" or type(pc.Kind) ~= "string" then
		fail("Pc.Kind 가 없다")
		return
	end
	if (pc.Kind == "Key" or pc.Kind == "Prompt") and pc.ConfigPath ~= nil then
		local value = TouchParity.resolve(ctx.Config, pc.ConfigPath)
		if not isKeyValue(value) then
			fail(
				"Pc.ConfigPath "
					.. tostring(pc.ConfigPath)
					.. " 가 Config 에서 키 이름(문자열 또는 문자열 배열)으로 풀리지 않는다"
			)
		end
	elseif pc.Kind == "Key" and pc.Literal == nil then
		fail("Pc.Kind 가 Key 인데 ConfigPath 도 Literal 도 없다")
	end
	if pc.Literal ~= nil then
		local text = if type(pc.Source) == "string" then ctx.ReadSource(pc.Source) else nil
		if text == nil then
			fail("Pc.Source 파일을 읽을 수 없다: " .. tostring(pc.Source))
		elseif not hasKeyCode(text, tostring(pc.Literal)) then
			fail("Pc.Source 에 키 " .. tostring(pc.Literal) .. " 가 없다")
		end
	end
	if pc.Kind == "Mouse" and type(pc.Note) ~= "string" then
		fail("Pc.Note 가 없다")
	end
end

local function auditTouch(touch: any, ctx: Context, fail: (string) -> ())
	if type(touch) ~= "table" or type(touch.Kind) ~= "string" then
		fail("Touch.Kind 가 없다")
		return
	end
	if touch.Kind == "Button" then
		if type(touch.Source) ~= "string" or type(touch.Marker) ~= "string" or type(touch.Element) ~= "string" then
			fail("Touch.Kind 가 Button 인데 Element·Source·Marker 중 빠진 것이 있다")
			return
		end
		local text = ctx.ReadSource(touch.Source)
		if text == nil then
			fail("Touch.Source 파일을 읽을 수 없다: " .. touch.Source)
		elseif not contains(text, touch.Marker) then
			fail("Touch.Source 에 버튼 표지 " .. touch.Marker .. " 가 없다")
		end
		if not ctx.ElementIds[touch.Element] then
			fail("HudLayout 이 수집하는 요소 중 " .. touch.Element .. " 가 없다")
		end
	elseif touch.Kind == "Auto" then
		if type(touch.Note) ~= "string" or #touch.Note == 0 then
			fail("Touch.Kind 가 Auto 인데 Note 가 없다")
		end
	elseif touch.Kind == "None" then
		if type(touch.Waiver) ~= "string" or #touch.Waiver == 0 then
			fail("Touch.Kind 가 None 인데 Waiver(사유)가 없다")
		end
	else
		fail("모르는 Touch.Kind " .. touch.Kind)
	end
end

function TouchParity.audit(actions: { Action }, ctx: Context): { string }
	local problems: { string } = {}
	local seen: { [string]: boolean } = {}
	for index, action in actions do
		local hasId = type(action.Id) == "string" and #action.Id > 0
		local id = if hasId then action.Id else ("#" .. index)
		local function fail(message: string)
			table.insert(problems, id .. ": " .. message)
		end
		-- (1) 필수 필드, (6) Id 중복
		if not hasId then
			fail("Id 가 없다")
		elseif seen[id] then
			fail("Id 가 중복이다")
		end
		seen[id] = true
		if type(action.Context) ~= "string" or #action.Context == 0 then
			fail("Context 가 없다")
		end
		auditPc(action.Pc, ctx, fail)
		auditTouch(action.Touch, ctx, fail)
	end
	return problems
end

-- Kind == "None" 인 항목들(PROGRESS.md 보고용). 목표 0.
function TouchParity.waivers(actions: { Action }): { Action }
	local list: { Action } = {}
	for _, action in actions do
		if type(action.Touch) == "table" and action.Touch.Kind == "None" then
			table.insert(list, action)
		end
	end
	return list
end

-- Config 에서 PC 키 설정 경로를 모은다: 값이 문자열이고 마지막 키 이름이 "Key"·"PromptKey" 로 끝나거나(예: "Build.Client.OpenKey") 부모 키가 "Keys" 인(예: "Aircraft.Client.Keys.Exit", 배열이면 그 경로 하나) 모든 경로. 정렬된 배열.
function TouchParity.collectConfigKeys(config: any): { string }
	local found: { string } = {}
	local function walk(node: any, path: string, parentName: string)
		if type(node) ~= "table" then
			return
		end
		for key, value in node do
			if type(key) == "string" then
				local childPath = if path == "" then key else path .. "." .. key
				local keyLike = string.sub(key, -3) == "Key" or parentName == "Keys"
				if keyLike and isKeyValue(value) then
					table.insert(found, childPath)
				elseif type(value) == "table" then
					walk(value, childPath, key)
				end
			end
		end
	end
	walk(config, "", "")
	table.sort(found)
	return found
end

-- collectConfigKeys 결과 중 표의 어느 항목 ConfigPath(그 경로 또는 그 하위)에도 없고 ignore(Data/TouchActions.IgnoreConfigKeys: PC 조작 키가 아닌 "…Key" 설정)에도 없는 경로.
function TouchParity.missingKeys(actions: { Action }, configKeys: { string }, ignore: { string }): { string }
	local covered: { string } = {}
	for _, action in actions do
		local pc: any = action.Pc
		if type(pc) == "table" and type(pc.ConfigPath) == "string" then
			table.insert(covered, pc.ConfigPath)
		end
	end
	local function isCovered(path: string): boolean
		for _, base in covered do
			if path == base or string.sub(path, 1, #base + 1) == base .. "." then
				return true
			end
		end
		return false
	end
	local ignored: { [string]: boolean } = {}
	for _, path in ignore do
		ignored[path] = true
	end
	local missing: { string } = {}
	for _, path in configKeys do
		if not isCovered(path) and not ignored[path] then
			table.insert(missing, path)
		end
	end
	return missing
end

return TouchParity
