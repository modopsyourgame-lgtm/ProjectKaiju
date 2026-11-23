--!strict
-- [Roblox · 클라이언트] 건설 메뉴·건설 모드 막대 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) BuildUiState.MenuViewModel 대로 열기 버튼·종류 선택 창·건설 모드 막대를 그린다. 계약: docs/stages/stage-10b.md §3.6·§3.9, 결정 D-277.
-- 판단은 하지 않는다: 무엇을 보여 줄지(ViewModel)는 Logic/BuildUiState.menuCompute 가, 배치(열기 버튼·막대·창 자리)는 BuildUiState.openButtonRect·modeBarRects·panelRect 가,
-- 서버에 요청을 보내는 일과 모드·고스트는 BuildController 가 한다. 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·배치 적용만 맡는다. 10a FarmGarageView 와 같은 구조다.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "BuildMenu"        (ResetOnSpawn=false, ScreenInsets=DeviceSafeInsets, DisplayOrder = Config.Ui.BuildMenu.DisplayOrder)
--     UIScale                    Config.Platform.Mobile/Pc.UiScale
--     Backdrop                   창이 열려 있을 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 바깥을 누르면 닫는다)
--       Panel                    화면 가운데 패널. 위치·크기 = BuildUiState.panelRect
--         Content                세로 목록(제목 · 결과 메시지 · 종류 줄 스크롤 · 안내 · 닫기)
--           Scroll > Row_<종류>  Name · Desc · Cost(건설비 한 줄, D-409) · Select 버튼(글자 = 개수 "n/상한", 선택됨이면 줄 색 = RowSelectedColor)
--   ScreenGui "BuildMenuOpen"    (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = Config.Ui.BuildMenu.OpenButtonDisplayOrder)
--     Hud                        화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       OpenButton               차고 열기 버튼 바로 아래 '건설'(자리 = BuildUiState.openButtonRect)
--       ModeText                 건설 모드 막대 바로 위 한 줄(결과 메시지 또는 조작 안내, 읽기 전용)
--       Mode_Rotate · Mode_Place · Mode_Demolish · Mode_Cancel   건설 모드 막대(화면 아래 가운데 한 줄, 자리 = BuildUiState.modeBarRects. PC 도 같은 버튼을 보인다)
-- 화면 크기는 SetLayout(실제 px)이 알려 준다. View 가 UIScale 배율로 나눈 "배율 적용 전 px" 로 순수 규칙에 넘긴다. LogicalScreen() 은 컨트롤러가 토스트 자리 계산에 쓴다.
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 비활성 종류 줄(상한에 찬 종류)의 선택 버튼은 눌러도 아무 일도 없다(표시일 뿐, 판정은 서버).
-- 공개 신호(Util/Signal): OpenPressed · ClosePressed · SelectPressed(kind) · RotatePressed · PlacePressed · DemolishPressed · CancelPressed
-- 공개: new · Render(vm) · RenderBar(bar) · SetOpen(open) · SetLayout(screen, isTouch) · LogicalScreen() · GetBarRects() · Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BuildUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BuildUiState"))
local HudLayout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local CombatUiState = require(Shared:WaitForChild("Logic"):WaitForChild("CombatUiState"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local SpawnChoiceUiState = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnChoiceUiState"))
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type MenuViewModel = BuildUiState.MenuViewModel
type MenuRow = BuildUiState.MenuRow

export type Rect = { x: number, y: number, w: number, h: number }
export type ScreenSize = { w: number, h: number }

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui(BuildMenu·…) / Platform / Strings(Build) 를 읽는다
}

-- 건설 모드 막대 상태(컨트롤러가 만든다). Names = 보일 버튼 이름(BuildUiState.ModeButtons 의 부분 목록, 왼쪽부터), Demolish = 철거 모드인가, Text = 막대 위 한 줄(없으면 "")
export type Bar = { Names: { string }, Demolish: boolean, Text: string, TextIsError: boolean }

type RowView = {
	Kind: string,
	Frame: Frame,
	Name: TextLabel,
	Desc: TextLabel,
	Cost: TextLabel, -- D-409: 건설비 한 줄(설명이 길어도 안 잘리게 별도 줄)
	Button: TextButton,
	CanSelect: boolean,
}

type ViewFields = {
	OpenPressed: Signal.Signal,
	ClosePressed: Signal.Signal,
	SelectPressed: Signal.Signal,
	RotatePressed: Signal.Signal,
	PlacePressed: Signal.Signal,
	DemolishPressed: Signal.Signal,
	CancelPressed: Signal.Signal,

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: TextButton,
	_panel: Frame,
	_scroll: ScrollingFrame,
	_title: TextLabel,
	_message: TextLabel,
	_hint: TextLabel,
	_closeButton: TextButton,
	_rowList: Frame,
	_openGui: ScreenGui,
	_openScale: UIScale,
	_openHud: Frame,
	_openButton: TextButton,
	_modeText: TextLabel,
	_modeButtons: { [string]: TextButton },
	_ui: any, -- Config.Ui.BuildMenu
	_uiAll: any, -- Config.Ui 전체
	_hudCtx: any, -- HudLayout.contextFor(Config, 모듈 표). 12단계: 막대 자리를 전투 HUD·고정 HUD 를 피해 HudLayout.buildBarRects 가 정한다
	_platform: any, -- Config.Platform
	_strings: any, -- Config.Strings.Build
	_palette: { [string]: Color3 },
	_rows: { [string]: RowView },
	_rowCount: number,
	_vm: MenuViewModel?,
	_bar: Bar,
	_barRects: { [string]: Rect },
	_open: boolean,
	_screen: ScreenSize?,
	_isTouch: boolean,
	_destroyed: boolean,
}

local BuildMenuView = {}
BuildMenuView.__index = BuildMenuView

export type View = typeof(setmetatable({} :: ViewFields, BuildMenuView))

local GUI_NAME = "BuildMenu"
local OPEN_GUI_NAME = "BuildMenuOpen"

local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham

-- 레이아웃 구조 상수(게임플레이 수치가 아니다)
local TEXT_ROW_EXTRA = 6 -- px: 글자가 줄 상자 위아래에 딱 붙지 않게 하는 여유
local ROW_INNER = 6 -- px: 종류 줄 안쪽 여백
local OUTER_GAP_COUNT = 4 -- 패널 안 항목(제목·결과 메시지·종류 줄 묶음·안내·닫기) 사이 간격 수. BuildUiState.panelRect 의 4곳과 같다
local MODE_TEXT_KEY = "ModeText" -- GetBarRects 에서 막대 위 한 줄의 자리를 가리키는 키(막대 버튼 이름과 겹치지 않는다)

-- 막대 버튼 이름 → Strings.Build 키
local BAR_TEXT_KEYS: { [string]: string } = {
	Rotate = "RotateButton",
	Place = "PlaceButton",
	Demolish = "DemolishButton",
	Cancel = "CancelButton",
}

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.BuildMenu 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "BuildMenuView: Config.Ui.BuildMenu." .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"BuildMenuView: Config.Ui.BuildMenu." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"BuildMenuView: Config.Ui.BuildMenu." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function stringOf(strings: any, key: string): string
	local value = strings[key]
	assert(type(value) == "string", "BuildMenuView: Config.Strings.Build." .. key .. " 는 문자열이어야 한다")
	return value
end

-- 모바일 판정(터치 가능 여부)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
local function computeScale(platform: any): number
	local mobile = UserInputService.TouchEnabled
	local entry = if mobile then platform.Mobile else platform.Pc
	local scale = if type(entry) == "table" then entry.UiScale else nil
	if type(scale) == "number" and scale > 0 then
		return scale
	end
	return 1
end

----------------------------------------------------------------------
-- Instance 도우미 (바뀐 값만 대입해서 불필요한 재배치를 피한다)
----------------------------------------------------------------------

local function setText(target: TextLabel | TextButton, text: string)
	if target.Text ~= text then
		target.Text = text
	end
end

local function setVisible(target: GuiObject, visible: boolean)
	if target.Visible ~= visible then
		target.Visible = visible
	end
end

local function setColor(target: GuiObject, color: Color3)
	if target.BackgroundColor3 ~= color then
		target.BackgroundColor3 = color
	end
end

local function setTextColor(target: TextLabel | TextButton, color: Color3)
	if target.TextColor3 ~= color then
		target.TextColor3 = color
	end
end

local function addCorner(parent: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function addPadding(parent: Instance, pixels: number)
	local padding = Instance.new("UIPadding")
	local inset = UDim.new(0, pixels)
	padding.PaddingTop = inset
	padding.PaddingBottom = inset
	padding.PaddingLeft = inset
	padding.PaddingRight = inset
	padding.Parent = parent
end

local function newLabel(name: string, font: Enum.Font, textSize: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Active = false
	label.Font = font
	label.TextSize = textSize
	label.TextColor3 = color
	label.Text = ""
	return label
end

local function newTextButton(
	name: string,
	font: Enum.Font,
	textSize: number,
	background: Color3,
	text: Color3
): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Font = font
	button.TextSize = textSize
	button.BackgroundColor3 = background
	button.TextColor3 = text
	button.Text = ""
	return button
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- 지금 기준 화면 크기(UIScale 적용 전 px). SetLayout 이 알려 준 실제 크기 / 배율, 모르면 ScreenGui.AbsoluteSize / 배율. 모르면 nil.
local function logicalScreen(self: View): ScreenSize?
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return nil
	end
	local screen = self._screen
	local width, height
	if screen ~= nil then
		width, height = screen.w, screen.h
	else
		local size = self._gui.AbsoluteSize
		width, height = size.X, size.Y
	end
	if width <= 0 or height <= 0 then
		return nil
	end
	return { w = width / scale, h = height / scale }
end

local function placeRect(target: GuiObject, rect: Rect)
	local position = UDim2.fromOffset(rect.x, rect.y)
	if target.Position ~= position then
		target.Position = position
	end
	local size = UDim2.fromOffset(rect.w, rect.h)
	if target.Size ~= size then
		target.Size = size
	end
end

-- 막대 버튼·막대 위 한 줄의 자리를 정한다(보이는 이름만 순서대로).
local function layoutBar(self: View, screen: ScreenSize)
	local names = self._bar.Names
	-- 12단계: 네 칸 자리는 항상 HudLayout.buildBarRects(전투 HUD·고정 HUD·점프 영역을 피한 자리, 장면 점검과 같은 계산)가 정하고, 보일 이름만 그 칸에 놓는다. 막대 위 한 줄도 그 함수가 정한 자리다.
	local all = HudLayout.buildBarRects(self._hudCtx, screen, self._isTouch, self._uiScale.Scale)
	local rects: { [string]: Rect } = {}
	for _, name in names do
		rects[name] = all[name]
	end
	self._barRects = rects
	for name, button in self._modeButtons do
		local rect = rects[name]
		if rect ~= nil then
			placeRect(button, rect)
		end
	end
	if #names > 0 then
		placeRect(self._modeText, all.Text)
		if self._modeText.Visible then
			rects[MODE_TEXT_KEY] = all.Text -- 토스트가 피해야 하는 자리에 막대 위 한 줄도 넣는다(GetBarRects)
		end
	end
end

-- 막·Hud 틀을 화면 크기에 맞추고, 패널·스크롤·열기 버튼·막대의 자리를 정한다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	local openScale = self._openScale.Scale
	if scale <= 0 or openScale <= 0 then
		return
	end
	self._backdrop.Size = UDim2.fromScale(1 / scale, 1 / scale)
	self._openHud.Size = UDim2.fromScale(1 / openScale, 1 / openScale)
	local screen = logicalScreen(self)
	if screen == nil then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). 크기가 정해지면 AbsoluteSize 변경 신호나 SetLayout 이 다시 부른다.
	end
	local ui = self._ui

	local rect = BuildUiState.panelRect(ui, screen, self._rowCount)
	self._panel.Position = UDim2.fromOffset(rect.x, rect.y)
	self._panel.Size = UDim2.fromOffset(rect.w, rect.h)

	-- 스크롤 높이 = 패널 높이 - (위아래 여백 + 항목 사이 간격 + 제목 + 메시지 + 안내 + 닫기)
	local padding = numberOf(ui, "Padding")
	local _, closeHeight = pairOf(ui, "CloseButtonSize")
	local fixed = 2 * padding
		+ OUTER_GAP_COUNT * padding
		+ numberOf(ui, "TitleHeight")
		+ numberOf(ui, "MessageHeight")
		+ numberOf(ui, "HintTextSize") * 2
		+ closeHeight
	self._scroll.Size = UDim2.new(1, 0, 0, math.max(0, rect.h - fixed))

	-- 열기 버튼: 차고 열기 버튼 바로 아래(군인의 '스폰 위치' 버튼과 같은 자리)
	local safeSize = self._openGui.AbsoluteSize
	local openScreen = if safeSize.X > 0 and safeSize.Y > 0
		then { w = safeSize.X / openScale, h = safeSize.Y / openScale }
		else screen
	local garageRect = VehicleUiState.openButtonRect(self._uiAll, openScreen)
	local secondary = BuildUiState.openButtonRect(ui, garageRect)
	placeRect(self._openButton, VehicleUiState.compactSecondaryOpenRect(self._uiAll, openScreen, garageRect, secondary))
	layoutBar(self, screen)
end

-- 플랫폼 배율을 다시 평가한다(블루투스 키보드 연결 등으로 바뀔 수 있다).
local function applyScale(self: View)
	local scale = computeScale(self._platform)
	if self._uiScale.Scale ~= scale then
		self._uiScale.Scale = scale
		self._openScale.Scale = scale
		relayout(self)
	end
end

----------------------------------------------------------------------
-- 종류 줄
----------------------------------------------------------------------

-- 종류 줄 하나를 만든다(처음 Render 될 때 순서대로 한 번씩).
local function createRow(self: View, kind: string): RowView
	local ui = self._ui
	local palette = self._palette
	local nameSize = numberOf(ui, "NameTextSize")
	local descSize = numberOf(ui, "DescTextSize")
	local nameRow = nameSize + TEXT_ROW_EXTRA
	local descRow = descSize + TEXT_ROW_EXTRA
	local buttonWidth, buttonHeight = pairOf(ui, "SelectButtonSize")
	local textWidth = UDim.new(1, -(buttonWidth + 3 * ROW_INNER)) -- 줄 너비에서 선택 버튼 칸을 뺀 글자 칸

	local frame = Instance.new("Frame")
	frame.Name = "Row_" .. kind
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = palette.Row
	frame.Size = UDim2.new(1, -numberOf(ui, "ScrollBarThickness"), 0, numberOf(ui, "RowHeight"))
	addCorner(frame, numberOf(ui, "CornerRadius"))

	local name = newLabel("Name", FONT_BOLD, nameSize, palette.Text)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER)
	name.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, nameRow)
	name.Parent = frame

	local desc = newLabel("Desc", FONT_REGULAR, descSize, palette.Text)
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.TextTruncate = Enum.TextTruncate.AtEnd
	desc.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER + nameRow)
	desc.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, descRow)
	desc.Parent = frame

	local cost = newLabel("Cost", FONT_BOLD, descSize, palette.Price)
	cost.TextXAlignment = Enum.TextXAlignment.Left
	cost.TextTruncate = Enum.TextTruncate.AtEnd
	cost.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER + nameRow + descRow)
	cost.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, descRow)
	cost.Parent = frame

	local button = newTextButton("Select", FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.Button, palette.Text)
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -ROW_INNER, 0.5, 0)
	button.Size = UDim2.fromOffset(buttonWidth, buttonHeight)
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Parent = frame

	local view: RowView =
		{ Kind = kind, Frame = frame, Name = name, Desc = desc, Cost = cost, Button = button, CanSelect = false }
	self._janitor:Add(button.Activated:Connect(function()
		-- 상한에 찬 종류면 아무 일도 없다. 서버가 어차피 다시 검증하므로 이 검사는 편의다.
		if view.CanSelect and not self._destroyed then
			self.SelectPressed:Fire(kind)
		end
	end))
	frame.Parent = self._rowList
	return view
end

local function applyRow(self: View, view: RowView, row: MenuRow)
	local palette = self._palette
	view.CanSelect = row.CanSelect
	setText(view.Name, row.Name)
	setText(view.Desc, row.Desc)
	setText(view.Cost, row.CostText)
	setText(view.Button, row.CountText)
	setColor(view.Frame, if row.Selected then palette.RowSelected else palette.Row)
	local textColor = if row.CanSelect then palette.Text else palette.TextDisabled
	setTextColor(view.Name, textColor)
	setTextColor(view.Desc, textColor)
	setTextColor(view.Cost, if row.CanSelect then palette.Price else palette.TextDisabled)
	setColor(view.Button, if row.CanSelect then palette.Button else palette.ButtonDisabled)
	setTextColor(view.Button, textColor)
	if view.Button.AutoButtonColor ~= row.CanSelect then
		view.Button.AutoButtonColor = row.CanSelect
	end
end

-- Rows(종류 목록 순서)와 실제 줄을 맞춘다: 없으면 만들고, 순서·내용을 갱신하고, 사라진 것은 지운다.
local function syncRows(self: View, rows: { MenuRow })
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		local view = self._rows[row.Kind]
		if view == nil then
			view = createRow(self, row.Kind)
			self._rows[row.Kind] = view
		end
		if view.Frame.LayoutOrder ~= index then
			view.Frame.LayoutOrder = index
		end
		applyRow(self, view, row)
		seen[row.Kind] = true
	end
	for kind, view in self._rows do
		if not seen[kind] then
			view.Frame:Destroy()
			self._rows[kind] = nil
		end
	end
end

-- 열기 버튼은 민간인이 살아 있을 때 보이지만 건설 모드(막대가 보이는 동안)에는 숨긴다: 막대의 취소 버튼이 그 일을 하고, 낮은 화면에서 막대가 열기 버튼 자리를 쓴다.
local function applyOpenButton(self: View)
	local vm = self._vm
	setVisible(self._openButton, vm ~= nil and vm.ButtonVisible and #self._bar.Names == 0)
end

-- 열려 있을 때 창 안쪽(제목·메시지·줄·안내)을 ViewModel 대로 채운다.
local function applyPanel(self: View, vm: MenuViewModel)
	if #vm.Rows ~= self._rowCount then
		self._rowCount = #vm.Rows
		relayout(self)
	end
	setText(self._title, stringOf(self._strings, "MenuTitle"))
	setText(self._closeButton, stringOf(self._strings, "CloseButton"))
	setText(self._hint, vm.HintText)
	setText(self._message, vm.MessageText or "")
	setTextColor(
		self._message,
		if vm.MessageText ~= nil and vm.MessageIsError then self._palette.Error else self._palette.Text
	)
	syncRows(self, vm.Rows)
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고 Render 가 열기 버튼을, SetOpen 이 창을, RenderBar 가 막대를 보인다. 대기(yield)하지 않는다.
function BuildMenuView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.BuildMenu else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	local strings: any = if type(config) == "table" and type(config.Strings) == "table"
		then config.Strings.Build
		else nil
	assert(type(ui) == "table", "BuildMenuView: Config.Ui.BuildMenu 가 없다")
	assert(type(platform) == "table", "BuildMenuView: Config.Platform 이 없다")
	assert(type(strings) == "table", "BuildMenuView: Config.Strings.Build 가 없다")

	local palette: { [string]: Color3 } = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		RowSelected = colorOf(ui, "RowSelectedColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Demolish = colorOf(ui, "DemolishColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
		Error = colorOf(ui, "ErrorTextColor"),
		Price = colorOf(ui, "PriceColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")
	local descTextSize = numberOf(ui, "DescTextSize")
	local hintTextSize = numberOf(ui, "HintTextSize")
	local closeWidth, closeHeight = pairOf(ui, "CloseButtonSize")
	local openWidth, openHeight = pairOf(ui, "OpenButtonSize")
	local barWidth, barHeight = pairOf(ui, "ModeBarButtonSize")

	local janitor = Janitor.new()
	local initialScale = computeScale(platform)

	-- 메뉴 창: 막 → 패널
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도 남아 있어야 한다
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = initialScale
	uiScale.Parent = gui

	-- 막은 버튼이라서 (1) 막 뒤의 3D 화면으로 클릭·터치가 새지 않게 입력을 먹고 (2) 바깥을 누르면 닫는다.
	local backdrop = newTextButton("Backdrop", FONT_REGULAR, descTextSize, Color3.new(0, 0, 0), palette.Text)
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
	backdrop.BackgroundTransparency = numberOf(ui, "BackdropTransparency")
	backdrop.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	backdrop.Visible = false
	backdrop.Parent = gui

	-- 패널도 입력을 먹는다(Active): 패널 안쪽의 빈 곳을 눌러도 막으로 전달되어 닫히지 않게.
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.BackgroundColor3 = palette.Panel
	panel.BorderSizePixel = 0
	panel.Active = true
	addCorner(panel, cornerRadius)
	panel.Parent = backdrop

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Size = UDim2.fromScale(1, 1)
	content.Parent = panel
	addPadding(content, padding)

	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, padding)
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.Parent = content

	local title = newLabel("Title", FONT_BOLD, numberOf(ui, "TitleTextSize"), palette.Text)
	title.LayoutOrder = 1
	title.Size = UDim2.new(1, 0, 0, numberOf(ui, "TitleHeight"))
	title.Parent = content

	local message = newLabel("Message", FONT_REGULAR, descTextSize, palette.Text)
	message.LayoutOrder = 2
	message.Size = UDim2.new(1, 0, 0, numberOf(ui, "MessageHeight"))
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = content

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.LayoutOrder = 3
	scroll.Size = UDim2.fromScale(1, 0) -- 높이는 relayout 이 정한다
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = content

	local rowList = Instance.new("Frame")
	rowList.Name = "RowList"
	rowList.BackgroundTransparency = 1
	rowList.BorderSizePixel = 0
	rowList.Size = UDim2.fromScale(1, 0)
	rowList.AutomaticSize = Enum.AutomaticSize.Y
	local rowLayout = Instance.new("UIListLayout")
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Padding = UDim.new(0, numberOf(ui, "RowGap"))
	rowLayout.Parent = rowList
	rowList.Parent = scroll

	-- 안내 문구: 두 줄 높이(BuildUiState.panelRect 의 HintTextSize × 2), 칸에 맞춰 글자가 줄어든다
	local hint = newLabel("Hint", FONT_REGULAR, hintTextSize, palette.TextDisabled)
	hint.LayoutOrder = 4
	hint.TextWrapped = true
	hint.TextScaled = true
	hint.Size = UDim2.new(1, 0, 0, hintTextSize * 2)
	local hintLimit = Instance.new("UITextSizeConstraint")
	hintLimit.MaxTextSize = hintTextSize
	hintLimit.Parent = hint
	hint.Parent = content

	local closeButton = newTextButton("Close", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.LayoutOrder = 5
	closeButton.Size = UDim2.fromOffset(closeWidth, closeHeight)
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = content

	-- 열기 버튼·건설 모드 막대: 메뉴 창과 별도의 ScreenGui(표시 순서가 달라서 상점·클랜 모달 뒤로 간다)
	local openGui = Instance.new("ScreenGui")
	openGui.Name = OPEN_GUI_NAME
	openGui.ResetOnSpawn = false
	openGui.DisplayOrder = numberOf(ui, "OpenButtonDisplayOrder")
	openGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	openGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	janitor:Add(openGui)

	local openScale = Instance.new("UIScale")
	openScale.Scale = initialScale
	openScale.Parent = openGui

	local openHud = Instance.new("Frame")
	openHud.Name = "Hud"
	openHud.BackgroundTransparency = 1
	openHud.BorderSizePixel = 0
	openHud.Active = false
	openHud.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	openHud.Parent = openGui

	local openButton = newTextButton("OpenButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	openButton.Size = UDim2.fromOffset(openWidth, openHeight)
	openButton.Visible = false
	addCorner(openButton, cornerRadius)
	openButton.Parent = openHud

	local modeText = newLabel("ModeText", FONT_BOLD, hintTextSize, palette.Text)
	modeText.TextWrapped = true
	modeText.TextTruncate = Enum.TextTruncate.AtEnd
	modeText.Visible = false
	modeText.Parent = openHud

	local modeButtons: { [string]: TextButton } = {}
	for _, name in BuildUiState.ModeButtons do
		local button = newTextButton("Mode_" .. name, FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
		button.Size = UDim2.fromOffset(barWidth, barHeight)
		button.Text = stringOf(strings, BAR_TEXT_KEYS[name])
		button.Visible = false
		addCorner(button, cornerRadius)
		button.Parent = openHud
		modeButtons[name] = button
	end

	local self: View = setmetatable({
		OpenPressed = Signal.new(),
		ClosePressed = Signal.new(),
		SelectPressed = Signal.new(),
		RotatePressed = Signal.new(),
		PlacePressed = Signal.new(),
		DemolishPressed = Signal.new(),
		CancelPressed = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_scroll = scroll,
		_title = title,
		_message = message,
		_hint = hint,
		_closeButton = closeButton,
		_rowList = rowList,
		_openGui = openGui,
		_openScale = openScale,
		_openHud = openHud,
		_openButton = openButton,
		_modeText = modeText,
		_modeButtons = modeButtons,
		_ui = ui,
		_uiAll = uiAll,
		_hudCtx = HudLayout.contextFor(config, {
			MapLoadingState = MapLoadingState,
			CombatUiState = CombatUiState,
			MonsterSelectState = MonsterSelectState,
			VehicleUiState = VehicleUiState,
			SpawnChoiceUiState = SpawnChoiceUiState,
			BuildUiState = BuildUiState,
			RadioUiState = RadioUiState,
		}),
		_platform = platform,
		_strings = strings,
		_palette = palette,
		_rows = {},
		_rowCount = 0,
		_vm = nil,
		_bar = { Names = {}, Demolish = false, Text = "", TextIsError = false },
		_barRects = {},
		_open = false,
		_screen = nil,
		_isTouch = false,
		_destroyed = false,
	}, BuildMenuView)

	janitor:Add(closeButton.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(openButton.Activated:Connect(function()
		if not self._destroyed then
			self.OpenPressed:Fire()
		end
	end))
	local barSignals: { [string]: Signal.Signal } = {
		Rotate = self.RotatePressed,
		Place = self.PlacePressed,
		Demolish = self.DemolishPressed,
		Cancel = self.CancelPressed,
	}
	for name, button in modeButtons do
		janitor:Add(button.Activated:Connect(function()
			if not self._destroyed then
				barSignals[name]:Fire()
			end
		end))
	end
	-- 화면 크기가 바뀌면 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(openGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))

	for _, signal in barSignals do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end
	for _, signal in { self.OpenPressed, self.ClosePressed, self.SelectPressed } do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	for _, name in { GUI_NAME, OPEN_GUI_NAME } do
		local previous = options.Parent:FindFirstChild(name)
		if previous ~= nil then
			previous:Destroy()
		end
	end
	gui.Parent = options.Parent
	openGui.Parent = options.Parent
	relayout(self)
	return self
end

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). View 가 배율로 나눠서 쓴다.
function BuildMenuView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	applyScale(self)
	relayout(self)
end

-- 배율 적용 전 화면 크기. 컨트롤러가 토스트 자리 계산에 쓴다. 아직 화면 크기를 모르면 nil.
function BuildMenuView.LogicalScreen(self: View): ScreenSize?
	if self._destroyed then
		return nil
	end
	applyScale(self)
	return logicalScreen(self)
end

-- ViewModel 대로 열기 버튼을 갱신하고, 창이 열려 있으면 창 안쪽도 갱신한다. 여러 번 불러도 안전하고(바뀐 값만 반영), 매번 Instance 를 새로 만들지 않는다.
function BuildMenuView.Render(self: View, vm: MenuViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	self._vm = vm
	setText(self._openButton, vm.ButtonText)
	applyOpenButton(self)
	if self._open then
		applyPanel(self, vm)
	end
end

-- 건설 모드 막대를 갱신한다: bar.Names 의 버튼만 보이고(왼쪽부터), 철거 모드면 철거 버튼이 철거 색이다. bar.Text 는 막대 위 한 줄(없으면 숨김).
function BuildMenuView.RenderBar(self: View, bar: Bar)
	if self._destroyed then
		return
	end
	applyScale(self)
	self._bar =
		{ Names = table.clone(bar.Names), Demolish = bar.Demolish, Text = bar.Text, TextIsError = bar.TextIsError }
	applyOpenButton(self)
	local shown: { [string]: boolean } = {}
	for _, name in bar.Names do
		shown[name] = true
	end
	local palette = self._palette
	for name, button in self._modeButtons do
		setVisible(button, shown[name] == true)
		local color = palette.Button
		if name == "Demolish" and bar.Demolish then
			color = palette.Demolish
		elseif name == "Cancel" then
			color = palette.ButtonDisabled
		end
		setColor(button, color)
	end
	local text = bar.Text
	setText(self._modeText, text)
	setTextColor(self._modeText, if bar.TextIsError then palette.Error else palette.Text)
	setVisible(self._modeText, #bar.Names > 0 and text ~= "")
	local screen = logicalScreen(self)
	if screen ~= nil then
		layoutBar(self, screen)
	end
end

-- 막대 버튼 자리(배율 적용 전 px, 이름 → Rect)와, 보일 때는 막대 위 한 줄(ModeText) 자리. 컨트롤러가 토스트가 피할 자리로 쓰고 시험이 읽는다(복사본).
function BuildMenuView.GetBarRects(self: View): { [string]: Rect }
	local copy: { [string]: Rect } = {}
	for name, rect in self._barRects do
		copy[name] = { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
	end
	return copy
end

-- 창을 열거나 닫는다. 열 때는 마지막으로 받은 ViewModel 로 바로 그린다.
function BuildMenuView.SetOpen(self: View, open: boolean)
	if self._destroyed then
		return
	end
	self._open = open
	setVisible(self._backdrop, open)
	if open and self._vm ~= nil then
		applyPanel(self, self._vm)
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function BuildMenuView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._open = false
	self._janitor:Cleanup()
	table.clear(self._rows)
end

return BuildMenuView
