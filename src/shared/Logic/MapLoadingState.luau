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

-- 겹침 시험용: 같은 화면 크기에서 다른 화면 요소의 영역 — 위쪽 가운데 "진영 변경" 버튼+카운트다운, 왼쪽 가운데 포인트·상점·클랜 버튼 묶음,
-- 가운데 진영 선택 패널.
-- uiAll = Config.Ui 전체, factionCount = 진영 선택 패널의 진영 버튼 수(Data/Factions.List 의 길이 — 인자로 받는다, require 없음).
-- 계산식은 각 View 의 머리말(Ui/FactionSelectView, PointsHudView, ShopView, ClanView)과 같다.
-- 돌려주는 이름: ChangeButton, Countdown, Points, ShopButton, ClanButton, FactionPanel.
--   Countdown 은 가장 넓게 자랐을 때(화면 너비 - 양쪽 여백)의 한 줄 높이(글자 크기 + 위아래 안쪽 여백)로 어림한다(줄바꿈으로 더 커질 수는 있다).
--   '진영 변경' 버튼이 보이는 동안의 위치(그때가 알약과 같이 보일 수 있는 상태)다.
--   FactionPanel 은 FactionSelectView.relayout 과 같다: 폭 = min(PanelWidth, 화면 너비 - 2 × 여백), 높이 = min(내용 높이, 화면 높이 - 2 × 여백), 가운데 정렬.
--     내용 높이 = 위아래 안쪽 여백 + 제목 + (진영 버튼 수 × 버튼 높이) + 결과 메시지 줄 + 항목 사이 간격(항목 수 - 1).
--     맵 생성 중 처음 진영을 고르는 상태(전환 경고문·닫기 버튼이 없는 가장 낮은 패널)로 잡는다.
function MapLoadingState.otherHudRects(
	uiAll: any,
	screen: { w: number, h: number },
	factionCount: number
): { [string]: Rect }
	local faction: any = uiAll.FactionSelect
	local points: any = uiAll.PointsHud
	local shop: any = uiAll.Shop
	local clan: any = uiAll.Clan
	assert(
		type(faction) == "table" and type(points) == "table" and type(shop) == "table" and type(clan) == "table",
		"MapLoadingState: Config.Ui 에 FactionSelect·PointsHud·Shop·Clan 이 있어야 한다"
	)

	-- 위쪽 가운데: '진영 변경' 버튼, 그 아래(ButtonSpacing 간격) 카운트다운
	local changeW, changeH = requirePair(faction, "ChangeButtonSize")
	local edge = requireNumber(faction, "ChangeButtonMargin")
	local spacing = requireNumber(faction, "ButtonSpacing")
	local countdownText = requireNumber(faction, "CountdownTextSize")
	local changeButton: Rect = { x = (screen.w - changeW) / 2, y = edge, w = changeW, h = changeH }
	local countdownWidth = math.max(0, screen.w - 2 * edge)
	local countdown: Rect = {
		x = edge,
		y = edge + changeH + spacing,
		w = countdownWidth,
		h = countdownText + 2 * spacing,
	}

	-- 가운데: 진영 선택 패널(내용이 화면보다 길면 화면 높이에서 위아래 여백을 뺀 만큼으로 줄고 안쪽이 스크롤된다)
	assert(
		type(factionCount) == "number" and factionCount == math.floor(factionCount) and factionCount >= 1,
		"MapLoadingState.otherHudRects: factionCount 는 1 이상의 정수여야 한다"
	)
	local panelWidth = requireNumber(faction, "PanelWidth")
	local buttonHeight = requireNumber(faction, "ButtonHeight")
	local titleHeight = requireNumber(faction, "TitleHeight")
	local messageHeight = requireNumber(faction, "MessageHeight")
	local itemCount = factionCount + 2 -- 제목 + 진영 버튼들 + 결과 메시지
	local contentHeight = 2 * spacing
		+ titleHeight
		+ factionCount * buttonHeight
		+ messageHeight
		+ (itemCount - 1) * spacing
	local panelW = math.max(0, math.min(panelWidth, screen.w - 2 * edge))
	local panelH = math.max(0, math.min(contentHeight, screen.h - 2 * edge))
	local factionPanel: Rect = { x = (screen.w - panelW) / 2, y = (screen.h - panelH) / 2, w = panelW, h = panelH }

	-- 왼쪽 가운데: 포인트 알약 →상점 버튼 → 클랜 버튼(아래에 자리가 없으면 상점 버튼 오른쪽)
	local hudMargin = requireNumber(points, "Margin")
	local hudAnchorY = requireNumber(points, "AnchorY")
	local pillW, pillH = requirePair(points, "Size")
	local shopW, shopH = requirePair(shop, "OpenButtonSize")
	local shopGap = requireNumber(shop, "OpenButtonGap")
	local clanW, clanH = requirePair(clan, "OpenButtonSize")
	local clanGap = requireNumber(clan, "OpenButtonGap")

	local top = screen.h * hudAnchorY
	local shopOffsetY = pillH + shopGap
	local clanStackY = shopOffsetY + shopH + clanGap
	local clanFitsBelow = top + clanStackY + clanH + hudMargin <= screen.h
	local clanButton: Rect
	if clanFitsBelow then
		clanButton = { x = hudMargin, y = top + clanStackY, w = clanW, h = clanH }
	else
		clanButton = { x = hudMargin + shopW + clanGap, y = top + shopOffsetY, w = clanW, h = clanH }
	end

	return {
		ChangeButton = changeButton,
		Countdown = countdown,
		Points = { x = hudMargin, y = top, w = pillW, h = pillH },
		ShopButton = { x = hudMargin, y = top + shopOffsetY, w = shopW, h = shopH },
		ClanButton = clanButton,
		FactionPanel = factionPanel,
	}
end

return MapLoadingState
