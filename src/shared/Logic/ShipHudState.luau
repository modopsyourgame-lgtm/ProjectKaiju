--!strict
-- [순수] 함선 HUD 상태·배치(7a단계 ship-logic). 계약: docs/stages/stage-7a.md §3.4, 결정 D-184. 클라이언트 ShipController·Ui/ShipHudView 가 쓴다.
-- 하는 일: (1) 함선 운전석 탑승 중 무엇을 보일지(터치 무기 전환 버튼·PC 조종 안내 알약)와 문자열 (2) 버튼 1개·알약 1개의 화면 배치.
-- 6a 운전 HUD(역할·속도·내구도·하차·'항행 불가 구간' 경고)·6b 무기 HUD(탄약·조준선·발사·재장전)는 그대로 두고, 6c 가 항공기에만 둔 무기 전환 입력(1/2/Q·전환 버튼)을 함선에도 준다(D-184).
-- 문자열은 Config.Strings.Ship, 수치는 Config.Ui.ShipHud·Config.Ship 을 인자로 받는다. 화면 크기는 "UIScale 적용 전 px"(실제 크기 ÷ Config.Platform 배율) — 다른 View 와 같은 규약. 입력 테이블은 바꾸지 않는다.
--
-- compute(input) → ViewModel(규칙):
--   Visible = Role == "Driver" ∧ IsShip(내 좌석의 차량이 Data/Vehicles 의 Class "Ship"). 승객·지상 차량·항공기는 안 보인다.
--   SwitchVisible = Visible ∧ IsTouch ∧ SlotCount >= 2. SwitchText = Strings.Ship.SwitchButton.
--   HintVisible = Visible ∧ not IsTouch. HintText = format(Strings.Ship.HintPc, 표시이름(Cfg.Client.Keys.Slot[1]), 표시이름(Keys.Slot[2]), 표시이름(Keys.CycleSlot)). 표시이름(키) = Strings.Ship.KeyNames[키] 없으면 키 이름 그대로.
--     Strings 키가 빠졌거나 Keys.Slot 이 2개 미만이면 error(설정 오류).
-- layout(uiAll, screen, isTouch, reserves, avoid) → Layout(규칙): ui = uiAll.ShipHud(Config.Ui 전체를 받는다).
--   · 항상 화면 안. 터치일 때만 Switch 가 의미 있고 PC 에서는 크기 0 Rect(x = y = 0, w = h = 0). Hint 는 PC 에서만 의미 있고 터치에서는 크기 0 Rect.
--   · Switch 는 크기가 100px 미만으로 설정돼 있으면 100 으로 키운다. reserves(Roblox 기본 점프·이동 스틱 영역)·ui.MenuReserve(왼쪽 위 메뉴·채팅 아이콘 자리)와 절대 겹치지 않는다.
--     선호 자리: 오른쪽 가장자리(TouchMargin)·점프 영역 바로 위(TouchGap). avoid(6a 운전 HUD Status·Exit, 6b 무기 HUD 결과 영역, MapLoadingState.otherHudRects, VehicleUiState.openButtonRect)와는 가능한 한 안 겹치는 자리를
--     격자(8px 간격)로 찾는다(AircraftHudState.layout 의 place 와 같은 방식 — 그 모듈을 읽고 복사해 쓴다, 순수 모듈끼리 require 금지). 겹침 허용치는 스펙이 화면 크기별로 고정한다(12단계에서 0).
--   · Hint 는 가로 가운데·윗면 = ui.HintOffsetY(너비 = min(HintSize[1], 화면 너비 - 2 × TouchMargin)). avoid·reserves 와 가급적 겹치지 않는다.

local ShipHudState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type Reserves = { Jump: { number }, Thumbstick: { number } } -- Config.Ui.Combat.JumpReserve / ThumbstickReserve ({ 너비, 높이 })

export type Input = {
	Role: string?, -- 내 좌석 Attr VehicleSeatRole("Driver" | "Passenger"), 좌석이 아니면 nil
	IsShip: boolean, -- 내가 앉은 차량이 함선(Data/Vehicles.Info[VehicleId].Class == "Ship")인가
	SlotCount: number, -- 이 차량의 무기 슬롯 수(Data/Vehicles.Info[ID].Weapons 길이, 없으면 0)
	IsTouch: boolean, -- 터치 UI 판정(D-097 과 같은 식)
	Cfg: any, -- Config.Ship
	Strings: any, -- Config.Strings(Ship 표를 읽는다)
}

export type ViewModel = {
	Visible: boolean,
	SwitchVisible: boolean,
	SwitchText: string,
	HintVisible: boolean,
	HintText: string,
}

export type Layout = { Switch: Rect, Hint: Rect }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 터치 버튼 최소 크기(px). 사양 "PC 와 모바일 모두 지원" — Config 값이 더 크면 Config 그대로
local MIN_TOUCH_SIZE = 44 -- 12단계: 100 → 44(Config.Hud.MinButtonPx 와 같은 값. 버튼 크기 하한 — 작은 휴대폰 화면에 들어가게)
-- 격자 탐색 간격(px): 빈 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)
local SCAN_STEP = 8

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("ShipHudState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(parent: any, key: string, where: string): any
	local value = if type(parent) == "table" then parent[key] else nil
	if type(value) ~= "table" then
		error("ShipHudState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("ShipHudState: " .. where .. "." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function keyString(keys: any, key: string): string
	local value = if type(keys) == "table" then keys[key] else nil
	if type(value) ~= "string" or value == "" then
		error("ShipHudState: Cfg.Client.Keys." .. key .. " 는 키 이름 문자열이어야 한다", 3)
	end
	return value
end

function ShipHudState.compute(input: Input): ViewModel
	local strings = tableOf(input.Strings, "Ship", "Strings")
	for _, key in { "SwitchButton", "HintPc" } do
		if type(strings[key]) ~= "string" then
			error("ShipHudState: Strings.Ship." .. key .. " 문자열이 없다", 2)
		end
	end
	local names = tableOf(strings, "KeyNames", "Strings.Ship")
	local keys = tableOf(tableOf(input.Cfg, "Client", "Cfg"), "Keys", "Cfg.Client")
	local slots = tableOf(keys, "Slot", "Cfg.Client.Keys")
	if type(slots[1]) ~= "string" or type(slots[2]) ~= "string" then
		error("ShipHudState: Cfg.Client.Keys.Slot 은 키 이름 2개가 필요하다", 2)
	end
	local cycle = keyString(keys, "CycleSlot")

	local function label(key: string): string
		local shown: any = names[key]
		return if type(shown) == "string" then shown else key
	end

	local visible = input.Role == "Driver" and input.IsShip == true
	local touch = input.IsTouch == true
	return {
		Visible = visible,
		SwitchVisible = visible and touch and isFinite(input.SlotCount) and input.SlotCount >= 2,
		SwitchText = strings.SwitchButton,
		HintVisible = visible and not touch,
		HintText = string.format(strings.HintPc, label(slots[1]), label(slots[2]), label(cycle)),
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
		error("ShipHudState.layout: reserves." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

-- 사각형 하나의 자리 찾기(6a VehicleUiState.hudLayout·6c AircraftHudState 의 place 와 같다). 선호 자리(화면 안으로 민 것)가 blockers(반드시 피할 것)·avoid(가급적 피할 것)와 겹치지 않으면 그대로.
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

function ShipHudState.layout(uiAll: any, screen: Screen, isTouch: boolean, reserves: Reserves, avoid: { Rect }?): Layout
	local ui = tableOf(uiAll, "ShipHud", "Ui")
	local switchW, switchH = pairOf(ui, "SwitchButtonSize", "Ui.ShipHud")
	local hintW, hintH = pairOf(ui, "HintSize", "Ui.ShipHud")
	local margin = numberOf(ui, "TouchMargin", "Ui.ShipHud")
	local gap = numberOf(ui, "TouchGap", "Ui.ShipHud")
	local hintOffsetY = numberOf(ui, "HintOffsetY", "Ui.ShipHud")
	local menuW, menuH = pairOf(ui, "MenuReserve", "Ui.ShipHud")
	local jumpW, jumpH = reservePair(reserves, "Jump")
	local stickW, stickH = reservePair(reserves, "Thumbstick")
	switchW, switchH = math.max(switchW, MIN_TOUCH_SIZE), math.max(switchH, MIN_TOUCH_SIZE)

	local jumpRect: Rect = { x = screen.w - jumpW, y = screen.h - jumpH, w = jumpW, h = jumpH }
	local stickRect: Rect = { x = 0, y = screen.h - stickH, w = stickW, h = stickH }
	local menuRect: Rect = { x = 0, y = 0, w = menuW, h = menuH } -- Roblox 메뉴·채팅 아이콘 자리(CoreGui 가 위에 그린다)
	local avoidList: { Rect } = avoid or {}
	local noRect: Rect = { x = 0, y = 0, w = 0, h = 0 }

	-- 터치 전환 버튼: 오른쪽 가장자리·점프 영역 바로 위. reserves·메뉴 자리는 반드시 피하고 avoid 는 가급적 피한다
	local switch = noRect
	if isTouch then
		switch = place(
			{ x = screen.w - margin - switchW, y = jumpRect.y - gap - switchH, w = switchW, h = switchH },
			{ jumpRect, stickRect, menuRect },
			avoidList,
			screen
		)
	end

	-- PC 안내 알약: 가로 가운데·윗면 = HintOffsetY. 버튼은 반드시 피하고 reserves·avoid 는 가급적 피한다
	local hint = noRect
	if not isTouch then
		local softList: { Rect } = { jumpRect, stickRect }
		for _, other in avoidList do
			table.insert(softList, other)
		end
		local hintWidth = math.max(0, math.min(hintW, screen.w - 2 * margin))
		hint = place(
			{ x = (screen.w - hintWidth) / 2, y = hintOffsetY, w = hintWidth, h = hintH },
			{},
			softList,
			screen
		)
	end

	return { Switch = switch, Hint = hint }
end

return ShipHudState
