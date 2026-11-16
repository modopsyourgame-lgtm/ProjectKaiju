--!strict
-- [순수] 항공형 비행 HUD 상태·배치(5b단계). 계약: docs/stages/stage-5b.md §3.4, 결정 D-126. 클라이언트 FlightController·Ui/FlightHudView 가 쓴다.
-- 하는 일: (1) 어떤 요소를 보일지(전환 버튼·상승/하강 버튼·'비행 중 · 고도' 알약·PC 키 안내)와 문자열 (2) 터치 버튼 3개와 상태 알약의 화면 배치(점프·이동 스틱 영역과 다른 HUD 를 피한다).
-- 문자열은 Config.Strings.Flight, 수치는 Config.Ui.FlightHud·Config.Monster.Flight 를 인자로 받는다. 화면 크기는 "UIScale 적용 전 px"(실제 크기 ÷ Config.Platform 배율) — 다른 View 와 같은 규약.
-- 서버 값(진영·스폰 단계·Attribute)은 표시용이다: 비행 허가·속도·고도 제한은 서버(FlightService)가 정한다. 입력 테이블은 바꾸지 않는다.

local FlightHudState = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 알약 고도 숫자의 표시 한도(자릿수가 폭주하거나 %d 가 정수로 못 바꾸는 값을 막는 표시용 상수, 게임플레이 수치 아님)
local MAX_DISPLAY_ALTITUDE = 999999

-- KeyCode 이름의 표시 이름(Strings.Flight.KeyNames 에 없으면 KeyCode 이름 그대로)
local function keyLabel(names: any, keyName: any): string
	if type(keyName) ~= "string" then
		error("FlightHudState.compute: Keys 에는 KeyCode 이름 문자열이 있어야 한다", 3)
	end
	local label = names[keyName]
	if type(label) == "string" then
		return label
	end
	return keyName
end

export type Rect = { x: number, y: number, w: number, h: number }

export type Input = {
	Faction: string?, -- 내 Player Attribute Faction
	MonsterFaction: string, -- Names.Faction.Monster
	Phase: string?, -- 내 Player Attribute SpawnPhase
	AlivePhase: string, -- SpawnFlow.Phase.Alive 값(인자로 받는다 — require 금지)
	HasMonsterBody: boolean, -- 내 캐릭터에 Attr.MonsterId 가 있다
	CanFly: boolean, -- Data/Habitats.Info[내 괴수 Attr.MonsterHabitat].CanFly (모르면 false)
	FlightEnabled: boolean, -- Config.Monster.Flight.Enabled
	Flying: boolean?, -- 내 캐릭터 Attr.MonsterFlying
	Altitude: number?, -- Flight.altitude(루트 Y, Attr.MonsterFlightBaseY). 모르면 nil
	IsTouch: boolean, -- 터치 UI 판정(D-097 과 같은 식)
	Now: number, -- workspace:GetServerTimeNow()
	LastToggleAt: number?, -- 로컬이 마지막으로 전환 요청을 보낸 시각(전환 버튼 잠깐 비활성 표시용)
	Cooldown: number, -- Config.Monster.Flight.ToggleCooldown
	Keys: { Toggle: string, Ascend: string, Descend: string }, -- Config.Monster.Flight.Keys (KeyCode 이름)
	CursorKey: string?,
	Strings: any, -- Config.Strings
}

export type ViewModel = {
	Visible: boolean, -- Faction == MonsterFaction and Phase == AlivePhase and HasMonsterBody and CanFly and FlightEnabled
	Flying: boolean, -- Visible and Flying == true
	ToggleText: string, -- Flying ? Strings.Flight.ToggleLand : Strings.Flight.ToggleTakeoff
	ToggleEnabled: boolean, -- Visible and (LastToggleAt == nil or Now - LastToggleAt >= Cooldown) (표시용 — 서버가 다시 판정한다)
	TouchToggleVisible: boolean, -- Visible and IsTouch
	UpDownVisible: boolean, -- Flying and IsTouch (상승·하강 버튼은 비행 중에만)
	AscendText: string, -- Strings.Flight.Ascend
	DescendText: string, -- Strings.Flight.Descend
	StatusVisible: boolean, -- Flying (PC·모바일 모두)
	StatusText: string, -- Altitude ~= nil ? format(Strings.Flight.Status, 반올림한 정수 고도) : Strings.Flight.StatusNoAltitude
	HintVisible: boolean, -- Visible and not IsTouch (PC 는 비행 중에도 키 안내를 보인다. 상태와 안내를 한 알약에 어떻게 두는지는 FlightHudView 가 정한다)
	HintText: string, -- format(Strings.Flight.HintPc, 키 표시 이름 3개 = Toggle, Ascend, Descend). 표시 이름 = Strings.Flight.KeyNames[KeyCode 이름] 없으면 KeyCode 이름
}

-- 표시 상태. Strings.Flight 의 키가 빠졌으면 error(설정 오류). 외부 값(Altitude·LastToggleAt)이 유한하지 않으면 없는 것(nil)으로 본다.
function FlightHudState.compute(input: Input): ViewModel
	local strings: any = input.Strings.Flight
	if type(strings) ~= "table" then
		error("FlightHudState.compute: Strings.Flight 표가 없다", 2)
	end
	for _, key in { "ToggleTakeoff", "ToggleLand", "Ascend", "Descend", "Status", "StatusNoAltitude", "HintPc" } do
		if type(strings[key]) ~= "string" then
			error("FlightHudState.compute: Strings.Flight." .. key .. " 문자열이 없다", 2)
		end
	end
	if type(strings.KeyNames) ~= "table" then
		error("FlightHudState.compute: Strings.Flight.KeyNames 표가 없다", 2)
	end

	local visible = input.Faction ~= nil
		and input.Faction == input.MonsterFaction
		and input.Phase == input.AlivePhase
		and input.HasMonsterBody
		and input.CanFly
		and input.FlightEnabled
	local flying = visible and input.Flying == true

	local lastToggleAt = if isFinite(input.LastToggleAt) then input.LastToggleAt else nil
	local cooldown = if isFinite(input.Cooldown) then input.Cooldown else 0
	local toggleEnabled = visible and (lastToggleAt == nil or input.Now - lastToggleAt >= cooldown)

	local statusText = strings.StatusNoAltitude
	if isFinite(input.Altitude) then
		local rounded = math.floor((input.Altitude :: number) + 0.5)
		statusText = string.format(strings.Status, math.clamp(rounded, -MAX_DISPLAY_ALTITUDE, MAX_DISPLAY_ALTITUDE))
	end

	return {
		Visible = visible,
		Flying = flying,
		ToggleText = if flying then strings.ToggleLand else strings.ToggleTakeoff,
		ToggleEnabled = toggleEnabled,
		TouchToggleVisible = visible and input.IsTouch,
		UpDownVisible = flying and input.IsTouch,
		AscendText = strings.Ascend,
		DescendText = strings.Descend,
		StatusVisible = flying,
		StatusText = statusText,
		HintVisible = visible and not input.IsTouch,
		HintText = string.format(
			if input.CursorKey then strings.HintCursorPc else strings.HintPc,
			keyLabel(strings.KeyNames, input.Keys.Toggle),
			keyLabel(strings.KeyNames, input.Keys.Ascend),
			keyLabel(strings.KeyNames, input.CursorKey or input.Keys.Descend)
		),
	}
end

export type Reserves = { Jump: { number }, Thumbstick: { number } } -- Config.Ui.Combat.JumpReserve / ThumbstickReserve ({ 너비, 높이 })
export type Layout = { Toggle: Rect, Up: Rect, Down: Rect, Status: Rect }

local function overlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

-- 격자 탐색 간격(px): 빈 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)
local SCAN_STEP = 8

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("FlightHudState.layout: Config.Ui.FlightHud." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	if not isFinite(value) then
		error("FlightHudState.layout: Config.Ui.FlightHud." .. key .. " 는 숫자여야 한다", 3)
	end
	return value
end

local function reservePair(reserves: any, key: string): (number, number)
	local value = if type(reserves) == "table" then reserves[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("FlightHudState.layout: reserves." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

-- 사각형 하나의 자리 찾기. 선호 자리(화면 안으로 민 것)가 blockers(반드시 피할 것)·avoid(가급적 피할 것)와 겹치지 않으면 그대로.
-- 겹치면 격자로 훑어 (blockers·화면 밖 면적이 가장 작은, 보통 0) → (avoid 겹침 면적이 가장 작은) → (선호 자리에 가까운) 순으로 고른다.
local function place(preferred: Rect, blockers: { Rect }, avoid: { Rect }, screen: { w: number, h: number }): Rect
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
		for _, blocker in avoid do
			total += overlapArea(candidate, blocker)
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
	local y = 0
	local rows: { number } = {}
	while y <= maxY do
		table.insert(rows, y)
		y += SCAN_STEP
	end
	if rows[#rows] ~= maxY then
		table.insert(rows, maxY)
	end

	for _, row in rows do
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

-- 배치. ui = Config.Ui.FlightHud, screen = 화면 크기, reserves = Roblox 기본 점프·이동 스틱 영역 추정 크기(오른쪽 아래·왼쪽 아래 모서리), avoid = 겹치면 안 되는 다른 HUD 영역
-- (호출자가 모은다: 5a 공격 버튼 MonsterHudState.attackButtonRect, 쿨다운 막대, MapLoadingState.otherHudRects 의 왼쪽 가운데·위쪽 가운데 항목, 5a '괴수 선택' 버튼 MonsterSelectState.openButtonRect, 경고 알약. nil = 없음).
-- 선호 자리(UIScale 적용 전 px):
--   · 상승·하강: 오른쪽 가장자리(TouchMargin) 점프 영역 바로 위(TouchGap 간격)에 세로로 쌓는다(하강이 아래, 상승이 그 위). 화면 높이가 모자라 화면 밖으로 나가면 가로로(하강 오른쪽·상승 그 왼쪽) 나란히 놓는다.
--   · 전환: 상승/하강 묶음의 왼쪽(TouchGap 간격)에서 하강 버튼과 세로 가운데를 맞춘다.
--   · 상태 알약: 가로 가운데(좁은 화면에서는 너비를 화면 너비 - 2 × TouchMargin 으로), 세로 중심 = 화면 높이 / 2 + StatusOffsetY.
-- 선호 자리가 점프·이동 스틱 영역(reserves)이나 이미 놓은 다른 요소·avoid 와 겹치면 격자(8px 간격)로 훑어 reserves·이미 놓은 요소와는 절대 겹치지 않고 avoid 와는 겹침이 가장 적은 자리 중 선호 자리에 가까운 곳을 쓴다.
-- 결과는 항상 화면 안, 네 사각형은 서로 겹치지 않고 reserves 와도 겹치지 않는다(화면이 너무 작아 불가능하면 avoid 겹침을 더 감수한다 — 알려진 겹침 허용치는 스펙이 화면 크기별로 못 박는다, 12단계 목표 0).
function FlightHudState.layout(ui: any, screen: { w: number, h: number }, reserves: Reserves, avoid: { Rect }?): Layout
	local toggleW, toggleH = pairOf(ui, "ToggleButtonSize")
	local udW, udH = pairOf(ui, "UpDownButtonSize")
	local statusW, statusH = pairOf(ui, "StatusSize")
	local margin = numberOf(ui, "TouchMargin")
	local gap = numberOf(ui, "TouchGap")
	local statusOffsetY = numberOf(ui, "StatusOffsetY")
	local jumpW, jumpH = reservePair(reserves, "Jump")
	local stickW, stickH = reservePair(reserves, "Thumbstick")

	local jumpRect: Rect = { x = screen.w - jumpW, y = screen.h - jumpH, w = jumpW, h = jumpH }
	local stickRect: Rect = { x = 0, y = screen.h - stickH, w = stickW, h = stickH }
	local avoidList: { Rect } = avoid or {}
	local placed: { Rect } = { jumpRect, stickRect }

	-- 하강: 오른쪽 가장자리, 점프 영역 바로 위
	local down =
		place({ x = screen.w - margin - udW, y = jumpRect.y - gap - udH, w = udW, h = udH }, placed, avoidList, screen)
	table.insert(placed, down)

	-- 상승: 하강 바로 위(자리가 없으면 하강 왼쪽에 나란히)
	local upPreferred: Rect = { x = down.x, y = down.y - gap - udH, w = udW, h = udH }
	if upPreferred.y < 0 then
		upPreferred = { x = down.x - gap - udW, y = down.y, w = udW, h = udH }
	end
	local up = place(upPreferred, placed, avoidList, screen)
	table.insert(placed, up)

	-- 전환: 상승/하강 묶음의 왼쪽, 하강과 세로 가운데를 맞춘다
	local toggle = place({
		x = math.min(down.x, up.x) - gap - toggleW,
		y = down.y + (udH - toggleH) / 2,
		w = toggleW,
		h = toggleH,
	}, placed, avoidList, screen)
	table.insert(placed, toggle)

	-- 상태 알약: 가로 가운데(좁은 화면은 너비를 맞춘다), 세로 중심 = 화면 높이 / 2 + StatusOffsetY
	local width = math.max(0, math.min(statusW, screen.w - 2 * margin))
	local status = place(
		{ x = (screen.w - width) / 2, y = screen.h / 2 + statusOffsetY - statusH / 2, w = width, h = statusH },
		placed,
		avoidList,
		screen
	)

	return { Toggle = toggle, Up = up, Down = down, Status = status }
end

return FlightHudState
