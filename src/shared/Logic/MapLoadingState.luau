--!strict
-- [순수] "맵 생성 중… n%" 화면 상태·배치 계산(3b단계 client-map). 계약: docs/stages/stage-3b.md §3.9.
-- 클라이언트 컨트롤러가 Workspace Attribute(MapProgress·MapReady·MapFailed)를 읽어 입력으로 넘기면 무엇을 보일지(ViewModel)와 어디에 둘지(layout)를 돌려준다.
-- View(Ui/MapLoadingView)는 이 결과를 그리기만 한다. 화면 크기는 "UIScale 적용 전 px"(실제 크기 / Config.Platform 배율) — 다른 View 와 같은 규약.
-- 이 모듈은 Roblox 를 모르고 require 도 없다(설정 표는 인자로 받는다).

local MapLoadingState = {}

export type Input = {
	Progress: number?, -- Workspace Attr.MapProgress(0~1). 숫자가 아니면 nil 로 본다(NaN 은 0)
	Ready: boolean?, -- Attr.MapReady
	Failed: string?, -- Attr.MapFailed(실패한 단계 이름)
	SinceDone: number?, -- 준비 완료 또는 실패를 처음 본 뒤 지난 시간(초). 모르면 0
}
export type ViewModel = {
	Visible: boolean,
	Percent: number, -- 0~100 정수. 준비 완료 전에는 99 를 넘지 않는다
	Text: string, -- Strings.MapLoading.Loading 의 %d 에 Percent 를 넣은 문구, 실패면 Strings.MapLoading.Failed
	IsFailure: boolean,
}
export type Rect = { x: number, y: number, w: number, h: number }

local PERCENT_MAX = 100 -- 퍼센트 표기의 끝(완료일 때만)
local PERCENT_BEFORE_READY_MAX = PERCENT_MAX - 1 -- 준비 완료 전에는 100 을 보이지 않는다(서버가 1 을 먼저 써도 99 에서 멈춘다)
local FRACTION_TO_PERCENT = 100 -- 0~1 → 0~100

----------------------------------------------------------------------
-- 입력 읽기 도우미
----------------------------------------------------------------------

local function isNaN(value: number): boolean
	return value ~= value
end

-- 0 이상의 숫자 설정. 없거나 이상하면 Config 실수이므로 메시지에 키를 넣어 빨리 드러낸다.
local function requireNumber(ui: any, key: string): number
	local value = if type(ui) == "table" then ui[key] else nil
	assert(
		type(value) == "number" and not isNaN(value) and value >= 0,
		"MapLoadingState: Config.Ui.MapLoading." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value
end

local function requirePair(ui: any, key: string): (number, number)
	local value = if type(ui) == "table" then ui[key] else nil
	assert(
		type(value) == "table"
			and type(value[1]) == "number"
			and type(value[2]) == "number"
			and value[1] >= 0
			and value[2] >= 0,
		"MapLoadingState: Config.Ui.MapLoading." .. key .. " 는 { 너비, 높이 } (0 이상) 여야 한다"
	)
	return value[1], value[2]
end

local function requireString(strings: any, key: string): string
	local value = if type(strings) == "table" then strings[key] else nil
	assert(
		type(value) == "string",
		"MapLoadingState: Config.Strings.MapLoading." .. key .. " 는 문자열이어야 한다"
	)
	return value
end

-- 지난 시간: 숫자가 아니거나 NaN·음수면 0(방금 본 것으로 취급)
local function cleanSince(value: any): number
	if type(value) ~= "number" or isNaN(value) or value < 0 then
		return 0
	end
	return value
end

-- 이미 보인 퍼센트: 숫자가 아니면 0, 0~99 로 자른다(100 은 완료 전용)
local function cleanShown(value: any): number
	if type(value) ~= "number" or isNaN(value) then
		return 0
	end
	return math.clamp(math.floor(value), 0, PERCENT_BEFORE_READY_MAX)
end

-- 진행률(0~1) → 퍼센트 정수 0~99. NaN 은 0, ±무한대는 자른다.
local function percentOf(progress: number): number
	if isNaN(progress) then
		return 0
	end
	local scaled = math.clamp(progress, 0, 1) * FRACTION_TO_PERCENT
	return math.clamp(math.floor(scaled), 0, PERCENT_BEFORE_READY_MAX)
end

----------------------------------------------------------------------
-- 표시 상태
----------------------------------------------------------------------

-- ui = Config.Ui.MapLoading, strings = Config.Strings.MapLoading. shownPercent = 지금까지 화면에 보인 값(줄어들지 않게 max 를 취한다, 없으면 0).
-- 규칙: Failed 가 있으면 SinceDone < FailedShowSeconds 동안 보임(IsFailure). Ready == true 면 SinceDone < ReadyHideDelay 동안만 보임(Percent 100).
--   그 밖에 Progress 가 있으면 보임. Ready == false 만 있어도(서버가 닫아 두었다는 뜻) 보임(0% 부터).
--   Progress·Ready·Failed 가 모두 nil 이면 숨김(서버에 맵 서비스가 없다 — 영원히 걸려 있지 않게).
function MapLoadingState.compute(ui: any, strings: any, input: Input, shownPercent: number?): ViewModel
	local failedShowSeconds = requireNumber(ui, "FailedShowSeconds")
	local readyHideDelay = requireNumber(ui, "ReadyHideDelay")
	local loadingFormat = requireString(strings, "Loading")
	local failedText = requireString(strings, "Failed")

	local since = cleanSince(input.SinceDone)
	local shown = cleanShown(shownPercent)

	-- 실패: 완료(Ready)보다 우선한다. 보이는 값은 지금까지 보인 퍼센트를 그대로 둔다.
	local failed = input.Failed
	if type(failed) == "string" and #failed > 0 then
		return {
			Visible = since < failedShowSeconds,
			Percent = shown,
			Text = failedText,
			IsFailure = true,
		}
	end

	-- 완료: 100% 를 ReadyHideDelay 동안만 보인다(0 이면 바로 숨김).
	if input.Ready == true then
		return {
			Visible = since < readyHideDelay,
			Percent = PERCENT_MAX,
			Text = string.format(loadingFormat, PERCENT_MAX),
			IsFailure = false,
		}
	end

	-- 진행 중(Progress 가 있거나 Ready == false 로 닫혀 있다는 정보가 있다)
	local progress = input.Progress
	local hasProgress = type(progress) == "number"
	local hasInfo = hasProgress or input.Ready == false
	local percent = shown
	if hasProgress then
		percent = math.max(shown, percentOf(progress :: number))
	end
	return {
		Visible = hasInfo,
		Percent = percent,
		Text = string.format(loadingFormat, percent),
		IsFailure = false,
	}
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- 알약 위치·크기(화면 안, 아래 가운데). 폭 = min(PillSize[1], 화면 너비 × (1 - 2 × TouchSideFraction)), 높이 = PillSize[2],
-- 가운데 정렬(x = (화면 너비 - 폭) / 2), 세로 중심 = 화면 높이 × AnchorY. 화면 밖으로 나가면 안쪽으로 민다(0 <= y, y + h <= 화면 높이).
function MapLoadingState.layout(ui: any, screen: { w: number, h: number }): Rect
	local pillWidth, pillHeight = requirePair(ui, "PillSize")
	local anchorY = requireNumber(ui, "AnchorY")
	local sideFraction = requireNumber(ui, "TouchSideFraction")
	assert(
		sideFraction < 0.5,
		"MapLoadingState: Config.Ui.MapLoading.TouchSideFraction 는 0.5 보다 작아야 한다"
	)

	local width = math.min(pillWidth, math.max(0, screen.w * (1 - 2 * sideFraction)))
	local x = (screen.w - width) / 2
	local y = screen.h * anchorY - pillHeight / 2
	if y + pillHeight > screen.h then
		y = screen.h - pillHeight
	end
	if y < 0 then
		y = 0
	end
	return { x = x, y = y, w = width, h = pillHeight }
end

-- 왼쪽 열(진영 변경 버튼 → 포인트 알약 → 상점 버튼 → 클랜 버튼 → 설정 버튼)의 세로 배치(12단계). 열 맨 위 y = AnchorY × (화면 높이 - 열 높이 - 아래 여백(Margin)). AnchorY 1 이면 아래 가장자리에 붙는다.
-- 왜 왼쪽 아래 열인가: 화면 가운데(조준선·재장전 막대)는 비워야 하고, 낮은 가로 휴대폰(높이 312)에는 위쪽 가운데 열이 가운데까지 내려올 자리가 없다 → 위쪽 가운데는 열기 버튼 두 줄만 쓰고
-- (카운트다운은 그 아래), 나머지 고정 버튼은 왼쪽 아래 한 열에 모은다. 좁은 세로 휴대폰에서도 열 위쪽이 위쪽 가운데 열기 버튼 줄과 세로로 갈라진다.
-- 이 함수는 열 안의 위치(맨 위 = 0)와 열 높이를 돌려준다 — 각 View 가 같은 값으로 Position 을 만든다: UDim2.new(0, Margin, AnchorY, 오프셋 - AnchorY × (Height + Margin)).
-- uiAll = Config.Ui 전체(PointsHud·Shop·Clan 필수, FactionSelect·Settings 는 없으면 그 칸 없음).
export type CoreStack = {
	Height: number, -- 열 전체 높이
	Margin: number, -- 왼쪽·아래 여백
	AnchorY: number, -- 0~1
	Change: number?, -- 열 맨 위에서 각 요소 윗면까지(px). 진영 변경 버튼 — 열의 첫 칸(없으면 nil)
	Points: number,
	Shop: number,
	Clan: number,
	Settings: number?,
}
function MapLoadingState.coreStack(uiAll: any): CoreStack
	local points: any = uiAll.PointsHud
	local shop: any = uiAll.Shop
	local clan: any = uiAll.Clan
	assert(
		type(points) == "table" and type(shop) == "table" and type(clan) == "table",
		"MapLoadingState: Config.Ui 에 PointsHud·Shop·Clan 이 있어야 한다"
	)
	local _, pillH = requirePair(points, "Size")
	local _, shopH = requirePair(shop, "OpenButtonSize")
	local shopGap = requireNumber(shop, "OpenButtonGap")
	local _, clanH = requirePair(clan, "OpenButtonSize")
	local clanGap = requireNumber(clan, "OpenButtonGap")
	local anchorY = requireNumber(points, "AnchorY")
	assert(anchorY <= 1, "MapLoadingState: Config.Ui.PointsHud.AnchorY 는 0~1 이어야 한다")
	local changeY: number? = nil
	local pointsY = 0
	local faction: any = uiAll.FactionSelect
	if type(faction) == "table" then -- 시험용 가짜 설정에 FactionSelect 가 없으면 그 칸은 없다
		local _, changeH = requirePair(faction, "ChangeButtonSize")
		changeY = 0
		pointsY = changeH + requireNumber(faction, "ChangeButtonGap")
	end
	local shopY = pointsY + pillH + shopGap
	local clanY = shopY + shopH + clanGap
	local height = clanY + clanH
	local settingsY: number? = nil
	local settings: any = uiAll.Settings
	if type(settings) == "table" then
		local _, settingsH = requirePair(settings, "OpenButtonSize")
		settingsY = clanY + clanH + requireNumber(settings, "OpenButtonGap")
		height = (settingsY :: number) + settingsH
	end
	return {
		Height = height,
		Margin = requireNumber(points, "Margin"),
		AnchorY = anchorY,
		Change = changeY,
		Points = pointsY,
		Shop = shopY,
		Clan = clanY,
		Settings = settingsY,
	}
end

-- 위쪽 가운데 카운트다운 알약의 윗면 y(안전 영역 기준) = 열기 버튼 열의 맨 아래 + ButtonSpacing. 열기 버튼 열 = 1줄: 괴수 선택·차량 소환(차고), 2줄: 스폰 위치·건설(차량 소환 버튼 아래 + 각자의 OpenButtonGap). 있는 구역만 센다.
function MapLoadingState.countdownTop(uiAll: any, isMonster: boolean?): number
	local faction: any = uiAll.FactionSelect
	assert(type(faction) == "table", "MapLoadingState: Config.Ui 에 FactionSelect 가 있어야 한다")
	local edge = requireNumber(faction, "ChangeButtonMargin")
	local rowBottom = edge
	local monsterSelect: any = uiAll.MonsterSelect
	if type(monsterSelect) == "table" then
		local _, h = requirePair(monsterSelect, "OpenButtonSize")
		local compass = uiAll.RadarCompass
		local reserved = if isMonster and compass
			then compass.Margin + compass.Height + compass.Gap + compass.WarningHeight
			else 0
		rowBottom = math.max(rowBottom, edge + reserved + h)
	end
	local vehicleBottom = edge
	local vehicleSummon: any = uiAll.VehicleSummon
	if type(vehicleSummon) == "table" then
		local _, h = requirePair(vehicleSummon, "OpenButtonSize")
		vehicleBottom = edge + h
		rowBottom = math.max(rowBottom, vehicleBottom)
	end
	for _, name in { "SpawnChoice", "BuildMenu" } do
		local section: any = uiAll[name]
		if type(section) == "table" then
			local _, h = requirePair(section, "OpenButtonSize")
			rowBottom = math.max(rowBottom, vehicleBottom + requireNumber(section, "OpenButtonGap") + h)
		end
	end
	return rowBottom + requireNumber(faction, "ButtonSpacing")
end

function MapLoadingState.factionPanelStyle(faction: any, screenHeight: number): any
	local compact = faction.Compact
	if compact and screenHeight <= compact.MaxScreenHeight then
		return compact
	end
	return faction
end

function MapLoadingState.factionPanelRect(faction: any, screen: { w: number, h: number }, contentHeight: number): Rect
	local edge = requireNumber(faction, "ChangeButtonMargin")
	local w = math.max(0, math.min(requireNumber(faction, "PanelWidth"), screen.w - 2 * edge))
	local h = math.max(0, math.min(contentHeight, screen.h - 2 * edge))
	return { x = (screen.w - w) / 2, y = (screen.h - h) / 2, w = w, h = h }
end

-- 겹침 시험용: 같은 화면 크기에서 다른 화면 요소의 영역 — 왼쪽 아래 열(진영 변경·포인트·상점·클랜·설정 버튼), 위쪽 가운데 카운트다운, 가운데 진영 선택 패널.
-- uiAll = Config.Ui 전체, factionCount = 진영 선택 패널의 진영 버튼 수(Data/Factions.List 의 길이 — 인자로 받는다, require 없음).
-- 계산식은 각 View 의 머리말(Ui/FactionSelectView, PointsHudView, ShopView, ClanView)과 같다.
-- 돌려주는 이름: ChangeButton, Countdown, Points, ShopButton, ClanButton, SettingsButton(12단계 — 열의 마지막 칸, 없으면 키 없음), RadioSlot(12단계 — 터치 무전 버튼 자리: 설정 버튼 오른쪽, Ui.Radio 가 없으면 키 없음), FactionPanel.
--   ChangeButton: 열의 첫 칸(coreStack). 12단계 전에는 위쪽 가운데였다.
--   Countdown 은 위쪽 가운데 열기 버튼들(괴수 선택·차량 소환/차고·스폰 위치·건설) 바로 아래(ButtonSpacing 간격)에 가운데 정렬로 놓인다 — 사망·전환 대기 중에만 보이고 그때는 전투·운전 HUD 가 숨는다.
--     폭 = min(FactionSelect.CountdownMaxWidth, 화면 너비 - 2 × 여백)(View 가 UISizeConstraint 로 같은 폭을 넘지 못하게 한다. 넘치는 문구는 줄바꿈), 높이 = FactionSelect.CountdownLines × 글자 크기 + 2 × 간격.
--     열기 버튼 열의 맨 아래 = 괴수 선택·차량 소환 버튼 윗면(여백)에서 시작해 스폰 위치·건설 버튼(차량 소환 버튼 아래 줄)까지.
--   FactionPanel 은 FactionSelectView.relayout 과 같다: 폭 = min(PanelWidth, 화면 너비 - 2 × 여백), 높이 = min(내용 높이, 화면 높이 - 2 × 여백), 가운데 정렬.
--     맵 생성 중 처음 진영을 고르는 상태로 잡는다. 낮은 화면에서는 축소 배치를 쓰고 빈 결과 줄을 접는다.
function MapLoadingState.otherHudRects(
	uiAll: any,
	screen: { w: number, h: number },
	factionCount: number,
	isMonster: boolean?
): { [string]: Rect }
	local faction: any = uiAll.FactionSelect
	assert(type(faction) == "table", "MapLoadingState: Config.Ui 에 FactionSelect 가 있어야 한다")

	local changeW, changeH = requirePair(faction, "ChangeButtonSize")
	local edge = requireNumber(faction, "ChangeButtonMargin")
	local spacing = requireNumber(faction, "ButtonSpacing")
	local countdownText = requireNumber(faction, "CountdownTextSize")

	local countdownWidth = math.max(0, math.min(requireNumber(faction, "CountdownMaxWidth"), screen.w - 2 * edge))
	local countdown: Rect = {
		x = (screen.w - countdownWidth) / 2,
		y = MapLoadingState.countdownTop(uiAll, isMonster),
		w = countdownWidth,
		h = requireNumber(faction, "CountdownLines") * countdownText + 2 * spacing,
	}

	-- 가운데: 진영 선택 패널(내용이 화면보다 길면 화면 높이에서 위아래 여백을 뺀 만큼으로 줄고 안쪽이 스크롤된다)
	assert(
		type(factionCount) == "number" and factionCount == math.floor(factionCount) and factionCount >= 1,
		"MapLoadingState.otherHudRects: factionCount 는 1 이상의 정수여야 한다"
	)
	local style = MapLoadingState.factionPanelStyle(faction, screen.h)
	local gap = requireNumber(style, "ButtonSpacing")
	local contentHeight = requireNumber(style, "TitleHeight")
		+ factionCount * requireNumber(style, "ButtonHeight")
		+ (factionCount + 2) * gap
	if style == faction then
		contentHeight += requireNumber(style, "MessageHeight") + gap
	end
	local factionPanel = MapLoadingState.factionPanelRect(faction, screen, contentHeight)

	-- 왼쪽 아래 열: 진영 변경 → 포인트 알약 → 상점 → 클랜 → 설정 (열 위치는 coreStack)
	local stack = MapLoadingState.coreStack(uiAll)
	local pillW, pillH = requirePair(uiAll.PointsHud, "Size")
	local shopW, shopH = requirePair(uiAll.Shop, "OpenButtonSize")
	local clanW, clanH = requirePair(uiAll.Clan, "OpenButtonSize")
	local top = stack.AnchorY * (screen.h - stack.Height - stack.Margin)
	local result: { [string]: Rect } = {
		ChangeButton = { x = stack.Margin, y = top + (stack.Change :: number), w = changeW, h = changeH },
		Countdown = countdown,
		Points = { x = stack.Margin, y = top + stack.Points, w = pillW, h = pillH },
		ShopButton = { x = stack.Margin, y = top + stack.Shop, w = shopW, h = shopH },
		ClanButton = { x = stack.Margin, y = top + stack.Clan, w = clanW, h = clanH },
		FactionPanel = factionPanel,
	}
	if stack.Settings ~= nil then
		local settingsW, settingsH = requirePair(uiAll.Settings, "OpenButtonSize")
		result.SettingsButton = { x = stack.Margin, y = top + stack.Settings, w = settingsW, h = settingsH }
		-- 터치 무전 버튼 자리: 설정 버튼 오른쪽(같은 줄, 열 맨 아래). Ui.Radio 가 없으면 키 없음. PC 무전 버튼은 이 자리를 쓰지 않는다(RadioUiState.buttonRect 의 빈자리 탐색).
		local radio: any = uiAll.Radio
		if type(radio) == "table" and type(radio.TouchButtonSize) == "table" then
			local radioW, radioH = requirePair(radio, "TouchButtonSize")
			result.RadioSlot = {
				x = stack.Margin + settingsW + requireNumber(uiAll.Settings, "OpenButtonGap"),
				y = top + stack.Settings + (settingsH - radioH) / 2,
				w = radioW,
				h = radioH,
			}
		end
	end
	return result
end

return MapLoadingState
