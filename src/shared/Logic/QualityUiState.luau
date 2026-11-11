--!strict
-- [순수] 품질 설정 UI 상태·배치(12-다). 계약: docs/stages/stage-12-13.md §3.4. 구현: quality-client 패키지. View(Ui/QualitySettingsView)는 그리기만 한다.
-- 화면 크기는 UIScale 적용 전 px(다른 View 와 같은 규약). ui = Config.Quality, strings = Config.Strings.Quality, platformQuality = Config.Platform.Quality.

local QualityUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }

export type Input = {
	Level: string, -- 지금 적용된 레벨
	Open: boolean, -- 패널이 열려 있는가
	Mobile: boolean,
}

export type Row = { Level: string, Text: string, Hint: string, Selected: boolean }

export type ViewModel = {
	ButtonText: string,
	PanelVisible: boolean,
	Title: string,
	CloseText: string,
	CurrentText: string, -- string.format(strings.Current, strings.Levels[Level])
	NoteText: string,
	Rows: { Row }, -- platformQuality.Order 순서
}

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(
		type(value) == "number" and value == value,
		"QualityUiState: Config.Quality." .. key .. " 는 숫자여야 한다"
	)
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"QualityUiState: Config.Quality." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function stringOf(strings: any, key: string): string
	local value = strings[key]
	assert(
		type(value) == "string",
		"QualityUiState: Config.Strings.Quality." .. key .. " 는 문자열이어야 한다"
	)
	return value
end

function QualityUiState.compute(ui: any, strings: any, platformQuality: any, input: Input): ViewModel
	assert(
		type(ui) == "table" and type(strings) == "table" and type(platformQuality) == "table",
		"QualityUiState.compute: 설정 표가 필요하다"
	)
	assert(
		type(input) == "table" and type(input.Level) == "string",
		"QualityUiState.compute: Level 은 문자열이어야 한다"
	)
	local levelNames: any = strings.Levels
	local levelHints: any = strings.LevelHints
	assert(
		type(levelNames) == "table" and type(levelHints) == "table",
		"QualityUiState.compute: Strings.Quality.Levels·LevelHints 가 없다"
	)
	local rows: { Row } = {}
	for _, level in platformQuality.Order do
		local text: any = levelNames[level]
		local hint: any = levelHints[level]
		assert(
			type(text) == "string" and type(hint) == "string",
			"QualityUiState.compute: 문구가 없는 레벨: " .. tostring(level)
		)
		table.insert(rows, { Level = level, Text = text, Hint = hint, Selected = level == input.Level })
	end
	local currentName: any = levelNames[input.Level]
	return {
		ButtonText = stringOf(strings, "ButtonText"),
		PanelVisible = input.Open == true,
		Title = stringOf(strings, "Title"),
		CloseText = stringOf(strings, "Close"),
		CurrentText = string.format(
			stringOf(strings, "Current"),
			if type(currentName) == "string" then currentName else input.Level
		),
		NoteText = stringOf(strings, "Note"),
		Rows = rows,
	}
end

-- 설정 버튼 자리는 이 모듈이 정하지 않는다: MapLoadingState.otherHudRects(uiAll, screen, n).SettingsButton(Config.Ui.Settings, hud-layout 패키지, 결정 D-306).

-- 세로 배치: 안쪽 여백 · 제목 · 줄 n개(각 RowHeight + RowGap) · 안내(HintHeight) · 닫기 · 안쪽 여백.
local function fixedHeight(ui: any): number
	local _, closeH = pairOf(ui, "CloseButtonSize")
	return 2 * numberOf(ui, "Padding") + numberOf(ui, "TitleHeight") + closeH
end

-- 가운데 패널(너비 = min(PanelWidth, 화면 너비 - 2 × Padding), 높이 = 제목 + 줄 수 × (RowHeight + RowGap) + 안내 + 닫기 + 안쪽 여백, 화면 높이를 넘으면 화면 높이 - 2 × Padding).
function QualityUiState.panelRect(ui: any, screen: Screen, rowCount: number): Rect
	assert(
		rowCount >= 0 and rowCount == math.floor(rowCount),
		"QualityUiState.panelRect: rowCount 는 0 이상의 정수여야 한다"
	)
	local padding = numberOf(ui, "Padding")
	local width = math.max(0, math.min(numberOf(ui, "PanelWidth"), screen.w - 2 * padding))
	local content = fixedHeight(ui)
		+ rowCount * (numberOf(ui, "RowHeight") + numberOf(ui, "RowGap"))
		+ numberOf(ui, "HintHeight")
	local height = math.max(0, math.min(content, screen.h - 2 * padding))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

-- 패널 안 줄·닫기 버튼 영역(패널 좌표가 아니라 화면 좌표). 줄은 위에서 아래로 rowCount 개, Close 는 패널 아래쪽 가운데.
-- 낮은 패널에서는 안내 줄을 줄인다. 줄 높이가 최소에 닿으면 간격을 줄이고, 그래도 모자랄 때만 줄을 더 낮춘다.
-- 안내 문구 자리 = 마지막 줄 아래~닫기 위(View 가 그 높이가 HintHeight 이상일 때만 보인다).
function QualityUiState.rowRects(ui: any, panel: Rect, rowCount: number): { Rows: { Rect }, Close: Rect }
	local padding = numberOf(ui, "Padding")
	local rowHeight = numberOf(ui, "RowHeight")
	local rowGap = numberOf(ui, "RowGap")
	local closeW, closeH = pairOf(ui, "CloseButtonSize")
	local rowsFull = rowCount * (rowHeight + rowGap)
	local available = math.max(0, panel.h - fixedHeight(ui))
	if available < rowsFull and rowsFull > 0 then
		local pitch = available / rowCount
		local minHeight = numberOf(ui, "RowMinHeight")
		rowHeight = math.min(rowHeight, pitch, math.max(minHeight, pitch - rowGap))
		rowGap = pitch - rowHeight
	end
	local innerW = math.max(0, panel.w - 2 * padding)
	local rows: { Rect } = {}
	local top = panel.y + padding + numberOf(ui, "TitleHeight")
	local pitch = rowHeight + rowGap
	for index = 1, rowCount do
		table.insert(rows, { x = panel.x + padding, y = top + (index - 1) * pitch, w = innerW, h = rowHeight })
	end
	local width = math.min(closeW, innerW)
	local close: Rect = {
		x = panel.x + (panel.w - width) / 2,
		y = panel.y + panel.h - padding - closeH,
		w = width,
		h = closeH,
	}
	return { Rows = rows, Close = close }
end

return QualityUiState
