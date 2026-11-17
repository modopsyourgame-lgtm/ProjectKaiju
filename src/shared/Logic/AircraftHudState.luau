--!strict
-- [순수] 항공 HUD 상태·배치(6c단계 air-logic). 계약: docs/stages/stage-6c.md §3.4, 결정 D-167. 클라이언트 AircraftController·Ui/AircraftHudView 가 쓴다.
-- 하는 일: (1) 항공기 운전석 탑승 중 무엇을 보일지(고도·대기 속도 알약, 지상/비행 중·고도 한계 경고, 터치 상승/하강·무기 전환 버튼, PC 조종 안내)와 문자열 (2) 터치 버튼 3개와 알약 3개의 화면 배치.
-- 6a 운전 HUD(역할·속도·내구도·하차)·6b 무기 HUD(탄약·조준선)는 그대로 두고 이 HUD 가 항공 정보만 더한다(기종별 힌트가 다르다 — Data/Vehicles 의 FlightModel).
-- 문자열은 Config.Strings.Aircraft, 수치는 Config.Ui.AircraftHud·Config.Aircraft 를 인자로 받는다. 화면 크기는 "UIScale 적용 전 px"(실제 크기 ÷ Config.Platform 배율) — 다른 View 와 같은 규약. 입력 테이블은 바꾸지 않는다.
-- 서버 값(Attribute·좌석)은 표시용이다: 비행 허가·한도·충돌은 서버가 정한다.
--
-- compute(input) → ViewModel(규칙):
--   Visible = Role == "Driver" ∧ FlightModel 이 "FixedWing" 또는 "Rotary"(승객·지상 차량·함선은 안 보인다).
--   StatusText = format(Strings.Aircraft.Status, 반올림한 고도(|값|이 999999 를 넘으면 자른다), 반올림한 대기 속도 × input.SpeedDisplayScale). 고도·속도가 nil·비유한이면 0.
--   StateText = Grounded == true ? Strings.Aircraft.StateGround : StateAir. CeilingWarn = Visible ∧ 고도가 유한 ∧ 고도 >= Cfg.Altitude.MaxHeight - Cfg.Altitude.WarnMargin. CeilingText = Strings.Aircraft.CeilingWarning.
--   UpDownVisible = Visible ∧ IsTouch. UpText/DownText = FlightModel 에 따라 Up/DownFixedWing·Up/DownRotary.
--   SwitchVisible = Visible ∧ IsTouch ∧ SlotCount >= 2. SwitchText = Strings.Aircraft.SwitchButton.
--   HintVisible = Visible ∧ not IsTouch. HintText = format(HintFixedWing | HintRotary, 표시이름(Keys.Ascend), 표시이름(Keys.Descend), 표시이름(Keys.Exit), 표시이름(Keys.Slot[1]), 표시이름(Keys.Slot[2])).
--     FighterKeys(PC 전투기 키)면 HintFighterKeyboard, FighterKeys ∧ Bomber 면 HintBomberKeyboard(D-371) — 이때 기수 두 자리는 Cfg.Fighter.Keys.NoseUp/NoseDown.
--     표시이름(키) = Strings.Aircraft.KeyNames[키] 없으면 키 이름 그대로. Keys = Cfg.Client.Keys. Strings 키가 빠졌거나 Keys.Slot 이 2개 미만이면 error(설정 오류).
--   ExitKey = Cfg.Client.Keys.Exit(KeyCode 이름 — VehicleController 가 6a 운전 HUD 의 PC 하차 안내를 이 키로 바꿔 부른다. Visible 이 아니어도 값은 같다).
--
-- layout(uiAll, screen, isTouch, reserves, avoid) → Layout(규칙): ui = uiAll.AircraftHud(Config.Ui 전체를 받는다).
--   · 항상 화면 안. 터치(isTouch)일 때만 Up·Down·Switch 가 의미 있고 PC 에서는 크기 0 Rect(x = y = 0, w = h = 0) 이다. Hint 는 PC 에서만 의미 있고 터치에서는 크기 0 Rect.
--   · 터치 버튼은 크기가 100px 미만으로 설정돼 있으면 100 으로 키운다. Up·Down·Switch 는 서로, 그리고 reserves(Roblox 기본 점프·이동 스틱 영역, 오른쪽 아래·왼쪽 아래 모서리)·Ui.AircraftHud.MenuReserve(왼쪽 위 Roblox 메뉴·채팅 아이콘 자리, CoreGui 가 위에 그린다)와 절대 겹치지 않는다.
--   · 선호 자리(UIScale 적용 전 px): Down 은 오른쪽 가장자리(TouchMargin)·점프 영역 바로 위(TouchGap), Up 은 Down 바로 위(자리가 없으면 Down 왼쪽), Switch 는 Up·Down 묶음의 왼쪽(Down 과 세로 가운데 맞춤).
--     Status 는 가로 가운데(너비 = min(StatusSize[1], 화면 너비 - 2 × TouchMargin)), 세로 중심 = 화면 높이 / 2 + StatusOffsetY. State 는 Status 바로 아래(TouchGap 의 절반 간격), 가로 가운데. Hint 는 가로 가운데·윗면 = HintOffsetY(너비 = min(HintSize[1], 화면 너비 - 2 × TouchMargin)).
--   · 상승·하강·전환은 avoid 를 피하더라도 흩어지지 않게 한 덩어리로 움직인다(앵커 = 하강 버튼, 격자 탐색, 모양 4가지: 상승 위·전환 왼쪽 / 세로 한 줄 / 가로 한 줄 / 상승 왼쪽·전환 위, 서로 TouchGap 간격).
--     화면이 너무 좁아 세 버튼 덩어리가 반드시 피할 것을 못 피하면 상승·하강 두 버튼만 덩어리로 놓고 전환은 따로 놓는다(상승·하강은 번갈아 눌러야 하므로 항상 붙인다).
--   · avoid(6a 운전 HUD Status·Exit, 6b 무기 HUD 결과 영역(조준선·탄약 패널·발사·재장전 버튼·안내), MapLoadingState.otherHudRects, VehicleUiState.openButtonRect)와는 가능한 한 겹치지 않는 자리를 격자(8px 간격)로 찾는다.
--     버튼 3개는 reserves·메뉴 자리·이미 놓은 요소와 절대 겹치지 않고 avoid 와는 겹침이 가장 적은 자리(덩어리째), 알약 3개는 버튼과 절대 겹치지 않고 reserves·avoid 와는 가급적 겹치지 않는다(화면이 너무 좁으면 겹침을 감수 — 알려진 겹침 허용치는 스펙이 화면 크기별로 못 박는다, 12단계에서 0).
--   · 5b FlightHudState.layout·6a VehicleUiState.hudLayout 과 같은 격자 탐색 방식이다(그 모듈의 place 를 복사해 쓴다 — 순수 모듈끼리 require 금지).
-- 구현 메모: 알약끼리(Status·State·Hint)도 서로 겹치지 않게 놓는다(앞서 놓은 알약을 반드시 피한다). 점프·이동 스틱 영역은 알약에는 가급적 피할 대상이다.

local AircraftHudState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type Reserves = { Jump: { number }, Thumbstick: { number } } -- Config.Ui.Combat.JumpReserve / ThumbstickReserve ({ 너비, 높이 })

export type Input = {
	Role: string?, -- 내 좌석 Attr VehicleSeatRole("Driver" | "Passenger"), 좌석이 아니면 nil
	FlightModel: string?, -- Data/Vehicles.Info[VehicleId].FlightModel(항공기가 아니면 nil)
	Speed: number?, -- AircraftDrive.step Output.Speed(로컬 계산) 또는 실제 속력. 모르면 nil
	Altitude: number?, -- 지면 대비 기체 바닥 높이. 모르면 nil
	Grounded: boolean?, -- AircraftDrive.step Output.Grounded
	GearDown: boolean?,
	FighterKeys: boolean?,
	Bomber: boolean?, -- 폭격기(Config.Aircraft.Bomber.Bases). FighterKeys 와 함께면 PC 안내가 폭격기 문구(HintBomberKeyboard, D-371)
	IsTouch: boolean, -- 터치 UI 판정(D-097 과 같은 식)
	SlotCount: number, -- 이 차량의 무기 슬롯 수(Data/Vehicles.Info[ID].Weapons 길이, 없으면 0)
	SpeedDisplayScale: number, -- Config.Vehicle.Client.SpeedDisplayScale
	Cfg: any, -- Config.Aircraft
	Strings: any, -- Config.Strings(Aircraft 표를 읽는다)
}

export type ViewModel = {
	Visible: boolean,
	StatusText: string,
	StateText: string,
	CeilingWarn: boolean,
	CeilingText: string,
	UpDownVisible: boolean,
	UpText: string,
	DownText: string,
	SwitchVisible: boolean,
	SwitchText: string,
	HintVisible: boolean,
	HintText: string,
	ExitKey: string,
}

export type Layout = { Up: Rect, Down: Rect, Switch: Rect, Status: Rect, State: Rect, Hint: Rect }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 표시 숫자의 한도(%d 가 정수로 못 바꾸는 값·자릿수 폭주를 막는 표시용 상수, 게임플레이 수치 아님)
local MAX_DISPLAY_NUMBER = 999999
-- 터치 버튼 최소 크기(px). 사양 "PC 와 모바일 모두 지원" — Config 값이 더 크면 Config 그대로
local MIN_TOUCH_SIZE = 44 -- 12단계: 100 → 44(Config.Hud.MinButtonPx 와 같은 값. 버튼 크기 하한 — 작은 휴대폰 화면에 들어가게)
-- 격자 탐색 간격(px): 빈 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)
local SCAN_STEP = 8

local STRING_KEYS = {
	"Status",
	"StateGround",
	"StateAir",
	"CeilingWarning",
	"UpFixedWing",
	"DownFixedWing",
	"UpRotary",
	"DownRotary",
	"SwitchButton",
	"HintFixedWing",
	"HintRotary",
}

local function roundedDisplay(value: any): number
	if not isFinite(value) then
		return 0
	end
	return math.clamp(math.floor((value :: number) + 0.5), -MAX_DISPLAY_NUMBER, MAX_DISPLAY_NUMBER)
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("AircraftHudState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(parent: any, key: string, where: string): any
	local value = if type(parent) == "table" then parent[key] else nil
	if type(value) ~= "table" then
		error("AircraftHudState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("AircraftHudState: " .. where .. "." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function keyString(keys: any, key: string): string
	local value = if type(keys) == "table" then keys[key] else nil
	if type(value) ~= "string" or value == "" then
		error("AircraftHudState: Cfg.Client.Keys." .. key .. " 는 키 이름 문자열이어야 한다", 3)
	end
	return value
end

function AircraftHudState.compute(input: Input): ViewModel
	local strings = tableOf(input.Strings, "Aircraft", "Strings")
	for _, key in STRING_KEYS do
		if type(strings[key]) ~= "string" then
			error("AircraftHudState: Strings.Aircraft." .. key .. " 문자열이 없다", 2)
		end
	end
	local names = tableOf(strings, "KeyNames", "Strings.Aircraft")
	local cfg = input.Cfg
	local keys = tableOf(tableOf(cfg, "Client", "Cfg"), "Keys", "Cfg.Client")
	local slots = tableOf(keys, "Slot", "Cfg.Client.Keys")
	if type(slots[1]) ~= "string" or type(slots[2]) ~= "string" then
		error("AircraftHudState: Cfg.Client.Keys.Slot 은 키 이름 2개가 필요하다", 2)
	end
	local ascend, descend = keyString(keys, "Ascend"), keyString(keys, "Descend")
	local exitKey = keyString(keys, "Exit")
	local altitudeCfg = tableOf(cfg, "Altitude", "Cfg")
	local ceiling = numberOf(altitudeCfg, "MaxHeight", "Cfg.Altitude")
		- numberOf(altitudeCfg, "WarnMargin", "Cfg.Altitude")

	local function label(key: string): string
		local shown: any = names[key]
		return if type(shown) == "string" then shown else key
	end

	local model = input.FlightModel
	local fixedWing = model == "FixedWing"
	local visible = input.Role == "Driver" and (fixedWing or model == "Rotary")
	local touch = input.IsTouch == true
	local scale = if isFinite(input.SpeedDisplayScale) then input.SpeedDisplayScale else 1
	local speed = if isFinite(input.Speed) then (input.Speed :: number) * scale else 0
	local altitude = input.Altitude

	local hintFormat = if input.FighterKeys and input.Bomber
		then strings.HintBomberKeyboard
		elseif input.FighterKeys then strings.HintFighterKeyboard
		elseif fixedWing then strings.HintFixedWing
		else strings.HintRotary
	local stateText = if input.Grounded == true then strings.StateGround else strings.StateAir
	if input.GearDown ~= nil and (model == "Rotary" or fixedWing) then
		stateText ..= if input.GearDown then strings.GearDown else strings.GearUp
	end
	if not fixedWing then
		ascend, descend = "LeftShift", "LeftControl"
	elseif input.FighterKeys then
		ascend, descend = cfg.Fighter.Keys.NoseUp[1], cfg.Fighter.Keys.NoseDown[1]
	end
	return {
		Visible = visible,
		StatusText = string.format(strings.Status, roundedDisplay(altitude), roundedDisplay(speed)),
		StateText = stateText,
		CeilingWarn = visible and isFinite(altitude) and (altitude :: number) >= ceiling,
		CeilingText = strings.CeilingWarning,
		UpDownVisible = visible and touch and fixedWing,
		UpText = if fixedWing then strings.UpFixedWing else strings.UpRotary,
		DownText = if fixedWing then strings.DownFixedWing else strings.DownRotary,
		SwitchVisible = visible and touch and isFinite(input.SlotCount) and input.SlotCount >= 2,
		SwitchText = strings.SwitchButton,
		HintVisible = visible and not touch,
		HintText = string.format(
			hintFormat,
			label(ascend),
			label(descend),
			label(exitKey),
			label(slots[1]),
			label(slots[2])
		),
		ExitKey = exitKey,
	}
end

local function overlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

local function reservePair(reserves: any, key: string): (number, number)
	local value = if type(reserves) == "table" then reserves[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("AircraftHudState.layout: reserves." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

-- 사각형 하나의 자리 찾기(6a VehicleUiState.hudLayout 의 place 와 같다). 선호 자리(화면 안으로 민 것)가 blockers(반드시 피할 것)·avoid(가급적 피할 것)와 겹치지 않으면 그대로.
-- 겹치면 격자로 훑어 (blockers·화면 밖 면적이 가장 작은, 보통 0) → (avoid 겹침 면적이 가장 작은) → (선호 자리에 가까운) 순으로 고른다.
local function place(preferred: Rect, blockers: { Rect }, avoid: { Rect }, screen: Screen): Rect
	local width, height = preferred.w, preferred.h
	local maxX = math.max(0, screen.w - width)
	local maxY = math.max(0, screen.h - height)
	local screenRect: Rect = { x = 0, y = 0, w = screen.w, h = screen.h }

	local function hardOf(candidate: Rect): number
		local total = width * height - overlapArea(candidate, screenRect)
		for _, blocker in blockers do
			total += overlapArea(candidate, blocker)
		end
		return total
	end
	local function softOf(candidate: Rect): number
		local total = 0
		for _, other in avoid do
			total += overlapArea(candidate, other)
		end
		return total
	end

	local start: Rect =
		{ x = math.clamp(preferred.x, 0, maxX), y = math.clamp(preferred.y, 0, maxY), w = width, h = height }
	local bestHard, bestSoft = hardOf(start), softOf(start)
	if bestHard <= 0 and bestSoft <= 0 then
		return start
	end
	local best, bestDistance = start, 0

	local columns: { number } = {}
	local x = 0
	while x <= maxX do
		table.insert(columns, x)
		x += SCAN_STEP
	end
	if columns[#columns] ~= maxX then
		table.insert(columns, maxX)
	end
	local rowsList: { number } = {}
	local y = 0
	while y <= maxY do
		table.insert(rowsList, y)
		y += SCAN_STEP
	end
	if rowsList[#rowsList] ~= maxY then
		table.insert(rowsList, maxY)
	end

	for _, row in rowsList do
		for _, column in columns do
			local candidate: Rect = { x = column, y = row, w = width, h = height }
			local hard = hardOf(candidate)
			if hard <= bestHard then
				local soft = softOf(candidate)
				local dx, dy = column - start.x, row - start.y
				local distance = dx * dx + dy * dy
				if hard < bestHard or soft < bestSoft or (soft == bestSoft and distance < bestDistance) then
					best, bestHard, bestSoft, bestDistance = candidate, hard, soft, distance
				end
			end
		end
	end
	return best
end

-- 묶음 하나의 자리 찾기. 앵커(하강 버튼의 왼쪽 위 모서리)를 격자로 훑고 앵커마다 모든 묶음 모양을 따져
-- (blockers·화면 밖 면적이 가장 작은, 보통 0) → (avoid 겹침 면적이 가장 작은) → (선호 앵커에 가까운) → (모양 순서) 로 고른다. 같은 점수면 먼저 본 것(선호 앵커·앞 모양)이 남는다.
-- build(shape, x, y) 는 앵커가 (x, y) 일 때 묶음 사각형들을 돌려준다. 돌려주는 값: 사각형들·그 hard 점수(0 이면 반드시 피할 것과 안 겹치고 화면 안).
local function searchGroup(
	shapeCount: number,
	build: (number, number, number) -> { Rect },
	preferred: Rect,
	blockers: { Rect },
	avoid: { Rect },
	screen: Screen
): ({ Rect }, number)
	local screenRect: Rect = { x = 0, y = 0, w = screen.w, h = screen.h }
	local maxX = math.max(0, screen.w - preferred.w)
	local maxY = math.max(0, screen.h - preferred.h)
	local startX, startY = math.clamp(preferred.x, 0, maxX), math.clamp(preferred.y, 0, maxY)

	local bestRects: { Rect } = build(1, startX, startY)
	local bestHard, bestSoft, bestDistance = math.huge, math.huge, math.huge
	local function consider(shape: number, x: number, y: number)
		local rects = build(shape, x, y)
		local hard, soft = 0, 0
		for _, rect in rects do
			hard += rect.w * rect.h - overlapArea(rect, screenRect)
			for _, blocker in blockers do
				hard += overlapArea(rect, blocker)
			end
			for _, other in avoid do
				soft += overlapArea(rect, other)
			end
		end
		local dx, dy = x - startX, y - startY
		local distance = dx * dx + dy * dy
		if
			hard < bestHard
			or (hard == bestHard and (soft < bestSoft or (soft == bestSoft and distance < bestDistance)))
		then
			bestRects, bestHard, bestSoft, bestDistance = rects, hard, soft, distance
		end
	end

	for shape = 1, shapeCount do
		consider(shape, startX, startY)
	end
	if bestHard <= 0 and bestSoft <= 0 then
		return bestRects, bestHard
	end

	-- 하강 버튼이 화면 안에 있는 앵커만 훑는다(묶음이 화면을 넘으면 hard 에서 진다)
	local columns: { number } = {}
	local x = 0
	while x <= maxX do
		table.insert(columns, x)
		x += SCAN_STEP
	end
	if columns[#columns] ~= maxX then
		table.insert(columns, maxX)
	end
	local rowsList: { number } = {}
	local y = 0
	while y <= maxY do
		table.insert(rowsList, y)
		y += SCAN_STEP
	end
	if rowsList[#rowsList] ~= maxY then
		table.insert(rowsList, maxY)
	end
	for _, row in rowsList do
		for _, column in columns do
			for shape = 1, shapeCount do
				consider(shape, column, row)
			end
		end
	end
	return bestRects, bestHard
end

-- 터치 버튼 3개의 자리. 버튼을 하나씩 따로 놓으면 avoid 를 피하느라 번갈아 눌러야 하는 상승·하강이 멀리 떨어지고 화면 모서리로 밀리므로 덩어리째 놓는다.
--   1단계: 상승·하강·전환 세 개를 한 덩어리로(하강 기준 상대 위치) — 모양 1 상승이 위·전환이 왼쪽(선호), 2 세로 한 줄(상승 위·전환 그 위), 3 가로 한 줄(상승·전환이 왼쪽으로), 4 상승이 왼쪽·전환이 위.
--   2단계(1단계가 반드시 피할 것을 못 피할 만큼 화면이 좁을 때만): 상승·하강 두 개만 한 덩어리(모양 1 위, 2 왼쪽)로 놓고 전환은 따로 place 한다.
local function placeButtons(
	udW: number,
	udH: number,
	switchW: number,
	switchH: number,
	gap: number,
	preferred: Rect,
	blockers: { Rect },
	avoid: { Rect },
	screen: Screen
): (Rect, Rect, Rect)
	local upDx, upDy = udW + gap, udH + gap -- 상승을 하강 왼쪽/위에 두는 거리
	local swCenterY = (udH - switchH) / 2
	local triple: { { number } } = {
		{ 0, -upDy, -(gap + switchW), swCenterY },
		{ 0, -upDy, 0, -upDy - gap - switchH },
		{ -upDx, 0, -upDx - gap - switchW, swCenterY },
		{ -upDx, 0, 0, -(gap + switchH) },
	}
	local function buildTriple(shape: number, x: number, y: number): { Rect }
		local offsets = triple[shape]
		return {
			{ x = x + offsets[1], y = y + offsets[2], w = udW, h = udH },
			{ x = x, y = y, w = udW, h = udH },
			{ x = x + offsets[3], y = y + offsets[4], w = switchW, h = switchH },
		}
	end
	local rects, hard = searchGroup(#triple, buildTriple, preferred, blockers, avoid, screen)
	if hard <= 0 then
		return rects[1], rects[2], rects[3]
	end

	local function buildPair(shape: number, x: number, y: number): { Rect }
		return {
			{ x = if shape == 1 then x else x - upDx, y = if shape == 1 then y - upDy else y, w = udW, h = udH },
			{ x = x, y = y, w = udW, h = udH },
		}
	end
	local pair, pairHard = searchGroup(2, buildPair, preferred, blockers, avoid, screen)
	if pairHard > 0 and hard <= pairHard then
		-- 두 버튼 묶음도 더 낫지 않으면 세 버튼 묶음 결과를 그대로 쓴다(화면이 너무 좁다)
		return rects[1], rects[2], rects[3]
	end
	local up, down = pair[1], pair[2]
	local placedAll: { Rect } = table.clone(blockers)
	table.insert(placedAll, up)
	table.insert(placedAll, down)
	local switch = place({
		x = math.min(down.x, up.x) - gap - switchW,
		y = down.y + swCenterY,
		w = switchW,
		h = switchH,
	}, placedAll, avoid, screen)
	return up, down, switch
end

function AircraftHudState.layout(
	uiAll: any,
	screen: Screen,
	isTouch: boolean,
	reserves: Reserves,
	avoid: { Rect }?
): Layout
	local ui = tableOf(uiAll, "AircraftHud", "Ui")
	local statusW, statusH = pairOf(ui, "StatusSize", "Ui.AircraftHud")
	local stateW, stateH = pairOf(ui, "StateSize", "Ui.AircraftHud")
	local hintW, hintH = pairOf(ui, "HintSize", "Ui.AircraftHud")
	local udW, udH = pairOf(ui, "UpDownButtonSize", "Ui.AircraftHud")
	local switchW, switchH = pairOf(ui, "SwitchButtonSize", "Ui.AircraftHud")
	local margin = numberOf(ui, "TouchMargin", "Ui.AircraftHud")
	local gap = numberOf(ui, "TouchGap", "Ui.AircraftHud")
	local statusOffsetY = numberOf(ui, "StatusOffsetY", "Ui.AircraftHud")
	local hintOffsetY = numberOf(ui, "HintOffsetY", "Ui.AircraftHud")
	local jumpW, jumpH = reservePair(reserves, "Jump")
	local stickW, stickH = reservePair(reserves, "Thumbstick")
	local menuW, menuH = pairOf(ui, "MenuReserve", "Ui.AircraftHud")
	udW, udH = math.max(udW, MIN_TOUCH_SIZE), math.max(udH, MIN_TOUCH_SIZE)
	switchW, switchH = math.max(switchW, MIN_TOUCH_SIZE), math.max(switchH, MIN_TOUCH_SIZE)

	local jumpRect: Rect = { x = screen.w - jumpW, y = screen.h - jumpH, w = jumpW, h = jumpH }
	local stickRect: Rect = { x = 0, y = screen.h - stickH, w = stickW, h = stickH }
	local menuRect: Rect = { x = 0, y = 0, w = menuW, h = menuH } -- Roblox 메뉴·채팅 아이콘 자리(CoreGui 가 위에 그린다)
	local avoidList: { Rect } = avoid or {}
	local noRect: Rect = { x = 0, y = 0, w = 0, h = 0 }

	-- 터치 버튼: reserves·메뉴 자리는 반드시 피하고 avoid 는 가급적 피한다
	local up, down, switch = noRect, noRect, noRect
	local buttons: { Rect } = {}
	if isTouch then
		local placed: { Rect } = { jumpRect, stickRect, menuRect }
		-- 12단계: 오른쪽 위 Roblox 아이콘 줄(플레이어 목록 등)도 비운다(Ui.AircraftHud.MenuReserveRight 가 있을 때)
		local rightW, rightH = 0, 0
		if type(ui.MenuReserveRight) == "table" then
			rightW, rightH = pairOf(ui, "MenuReserveRight", "Ui.AircraftHud")
			table.insert(placed, { x = screen.w - rightW, y = 0, w = rightW, h = rightH })
		end
		-- 하강: 오른쪽 가장자리, 점프 영역 바로 위. 상승·전환은 하강 옆에 붙은 한 덩어리(placeButtons)
		up, down, switch = placeButtons(
			udW,
			udH,
			switchW,
			switchH,
			gap,
			{ x = screen.w - margin - udW, y = jumpRect.y - gap - udH, w = udW, h = udH },
			placed,
			avoidList,
			screen
		)
		buttons = { up, down, switch }
	end

	-- 알약: 버튼·앞서 놓은 알약은 반드시 피하고 reserves·avoid 는 가급적 피한다
	local softList: { Rect } = { jumpRect, stickRect }
	for _, other in avoidList do
		table.insert(softList, other)
	end
	local pillBlockers: { Rect } = table.clone(buttons)

	local statusWidth = math.max(0, math.min(statusW, screen.w - 2 * margin))
	local status = place({
		x = (screen.w - statusWidth) / 2,
		y = screen.h / 2 + statusOffsetY - statusH / 2,
		w = statusWidth,
		h = statusH,
	}, pillBlockers, softList, screen)
	table.insert(pillBlockers, status)

	local stateWidth = math.max(0, math.min(stateW, screen.w - 2 * margin))
	local state = place({
		x = (screen.w - stateWidth) / 2,
		y = status.y + status.h + gap / 2,
		w = stateWidth,
		h = stateH,
	}, pillBlockers, softList, screen)
	table.insert(pillBlockers, state)

	local hint = noRect
	if not isTouch then
		local hintWidth = math.max(0, math.min(hintW, screen.w - 2 * margin))
		hint = place(
			{ x = (screen.w - hintWidth) / 2, y = hintOffsetY, w = hintWidth, h = hintH },
			pillBlockers,
			softList,
			screen
		)
	end

	return { Up = up, Down = down, Switch = switch, Status = status, State = state, Hint = hint }
end

return AircraftHudState
