--!strict
-- [Roblox · 클라이언트] 민간인 차고 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) FarmUiState.GarageViewModel 대로 열기 버튼·차고 창을 그린다. 계약: docs/stages/stage-10a.md §3.8, 결정 D-254·D-255.
-- 판단은 하지 않는다: 무엇을 보여 줄지(ViewModel)는 Logic/FarmUiState.garageCompute 가, 서버에 요청을 보내는 일은 FarmController 가 한다.
-- 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·배치 적용만 맡는다. 6a 차량 소환 화면(VehicleSummonView)과 같은 구조다.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "FarmGarage"        (ResetOnSpawn=false, ScreenInsets=DeviceSafeInsets, DisplayOrder = Config.Ui.FarmGarage.DisplayOrder)
--     UIScale                     Config.Platform.Mobile/Pc.UiScale
--     Backdrop                    창이 열려 있을 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 바깥을 누르면 닫는다)
--       Panel                     화면 가운데 패널. 위치·크기 = FarmUiState.panelRect
--         Content                 세로 목록(제목 · 메시지 · 스크롤 · 아래 줄)
--           Title                 Strings.Farm.Garage.WindowTitle
--           Message               소환 결과 메시지(없으면 '현재 꺼낸 차량' 문구, 둘 다 없으면 빈 줄)
--           Scroll                VehiclesHeader · VehicleList(Row_<차량 ID>: Name·Desc·Status·Summon 버튼, 지금 꺼낸 차량은 외곽선 / 없으면 Empty) · Spacer · ModsHeader · ModList(Mod_<부품 ID> / 없으면 EmptyMods)
--           Footer                Hint(파밍한 것은 잃는다는 안내) · Close
--   ScreenGui "FarmGarageOpen"    (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = Config.Ui.FarmGarage.OpenButtonDisplayOrder)
--     Hud                         화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       OpenButton                위쪽 가운데 '차고'. 자리 = VehicleUiState.openButtonRect(군인의 '차량 소환' 버튼과 같은 자리 — 민간인 전용이라 동시에 보이지 않는다), x 는 가운데 정렬
--
-- 차량 줄의 Status 글자 = "<출처> / <상태>" (FarmUiState 가 준 SourceText 와 StatusText 를 한 줄에 합친다: 줄 높이가 96px 라 글자 줄을 셋으로 유지하려고).
-- 화면 크기는 SetLayout(실제 px)이 알려 준다. View 가 UIScale 배율로 나눈 "배율 적용 전 px" 로 순수 규칙에 넘긴다.
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 비활성 줄의 꺼내기 버튼은 눌러도 아무 일도 없다(표시일 뿐, 판정은 서버).
-- (10b 추가 — 동작 보존. 계약: docs/stages/stage-10b.md §3.6·§3.9, 결정 D-276·D-278) 창에 탭 둘(차고 | 개조)이 생겼다. 제목 아래 탭 줄(TabRow: TabGarage·TabMods)이 있고, 차고 탭은 위 구성 그대로(창 높이만 탭 줄만큼 늘었다),
--   개조 탭은 ModsScroll 이 Scroll 을 대신한다: ModTarget(대상 차량 줄) · ModRowList(ModRow_<개조 ID>: Name·Desc·Status·Install 버튼) · OptionBlock(OptionHeader · OptionList 의 Option_<무기 상품 ID> 버튼 — 무기 거치의 거치할 무기 선택).
--   개조 탭의 창 높이·탭 버튼 자리는 ModUiState.panelRect·tabRects 가 정한다. 판단(상태·문구)은 ModUiState.tabCompute 가, 서버 통신은 FarmController 가 한다. 탭 전환은 컨트롤러가 SetTab 으로 알려 준다(이 View 는 TabPressed 만 알린다).
-- 공개 신호(Util/Signal): OpenPressed · ClosePressed · SummonPressed(vehicleId) · TabPressed(tab "Garage"|"Mods") · InstallPressed(modId) · OptionPressed(itemId)
-- 공개: new · Render(vm) · RenderMods(vm) · SetTab(tab) · SetOpen(open) · SetLayout(screen, isTouch) · Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FarmUiState = require(Shared:WaitForChild("Logic"):WaitForChild("FarmUiState"))
local ItemDetailView = require(script.Parent:WaitForChild("ItemDetailView"))
local ModUiState = require(Shared:WaitForChild("Logic"):WaitForChild("ModUiState"))
local RefineryUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RefineryUiState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = FarmUiState.GarageViewModel
type Row = FarmUiState.GarageRow
type ModRow = FarmUiState.ModRow
type ModsViewModel = ModUiState.TabViewModel
type ModsRow = ModUiState.ModRow
type OptionRow = ModUiState.OptionRow

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui(FarmGarage·VehicleSummon·FactionSelect·MonsterSelect) / Platform / Strings 를 읽는다
}

export type ScreenSize = { w: number, h: number }

-- 차량 줄 하나(Frame + 안쪽 글자 3개 + 꺼내기 버튼 + 외곽선)
type RowView = {
	VehicleId: string,
	Frame: GuiObject, -- 눌러서 상세를 여는 TextButton 틀(D-396)
	Name: TextLabel,
	Desc: TextLabel,
	Status: TextLabel,
	Button: TextButton,
	Stroke: UIStroke, -- 지금 꺼내 둔 차량(IsCurrent) 외곽선
	CanSummon: boolean, -- 지금 꺼내기 버튼을 눌러도 되는가
}

-- 부품 줄 하나(읽기 전용)
type ModView = {
	Frame: GuiObject, -- 눌러서 상세를 여는 TextButton 틀(D-396)
	Label: TextLabel,
}

-- 개조 탭의 개조 줄 하나(Frame + 안쪽 글자 3개 + 설치 버튼)
type ModsRowView = {
	ModId: string,
	Frame: GuiObject, -- 눌러서 상세를 여는 TextButton 틀(D-396)
	Name: TextLabel,
	Desc: TextLabel,
	Status: TextLabel,
	Button: TextButton,
	CanInstall: boolean, -- 지금 설치 버튼을 눌러도 되는가
}

-- 개조 탭의 무기 선택 줄 하나(버튼)
type OptionView = {
	ItemId: string,
	Button: TextButton,
	Owned: boolean,
}

type ViewFields = {
	OpenPressed: Signal.Signal,
	ClosePressed: Signal.Signal,
	SummonPressed: Signal.Signal,
	TabPressed: Signal.Signal,
	InstallPressed: Signal.Signal,
	OptionPressed: Signal.Signal,

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: TextButton,
	_panel: Frame,
	_scroll: ScrollingFrame,
	_detail: ItemDetailView.View, -- 차량·부품 줄을 누르면 차고 탭 목록 칸을 대신 차지하는 상세 페이지(D-396)
	_modsDetail: ItemDetailView.View, -- 개조 줄을 누르면 개조 탭 목록 칸을 대신 차지하는 상세 페이지(D-396)
	_config: any, -- 집계 Config
	_title: TextLabel,
	_message: TextLabel,
	_vehiclesHeader: TextLabel,
	_modsHeader: TextLabel,
	_vehicleList: Frame,
	_modList: Frame,
	_emptyVehicles: TextLabel,
	_emptyMods: TextLabel,
	_hint: TextLabel,
	_closeButton: TextButton,
	_tabRow: Frame,
	_tabGarage: TextButton,
	_tabMods: TextButton,
	_tabRefinery: TextButton, -- D-403: 세 번째 탭 '정제소'(누르면 TabPressed("Refinery") — 컨트롤러가 정제소 창(북마크 모드)을 연다)
	_modsScroll: ScrollingFrame,
	_modTarget: TextLabel,
	_modRowList: Frame,
	_optionBlock: Frame,
	_optionHeader: TextLabel,
	_optionList: Frame,
	_openGui: ScreenGui,
	_openScale: UIScale,
	_openHud: Frame,
	_openButton: TextButton,
	_ui: any, -- Config.Ui.FarmGarage
	_modUi: any, -- Config.Ui.ModTab
	_modStrings: any, -- Config.Strings.Mod
	_refineryTabText: string, -- Config.Strings.Refinery.Window.TabRefinery
	_uiAll: any, -- Config.Ui 전체
	_platform: any, -- Config.Platform
	_strings: any, -- Config.Strings.Farm.Garage
	_palette: { [string]: Color3 },
	_rows: { [string]: RowView },
	_mods: { [string]: ModView },
	_modsRows: { [string]: ModsRowView },
	_options: { [string]: OptionView },
	_rowCount: number, -- 마지막으로 Render 한 차량 줄 수(패널 높이 계산)
	_modCount: number, -- 마지막으로 Render 한 부품 줄 수
	_modsRowCount: number, -- 마지막으로 RenderMods 한 개조 줄 수
	_optionRowCount: number, -- 마지막으로 RenderMods 한 무기 선택 줄 수
	_vm: ViewModel?, -- 마지막으로 받은 ViewModel(창을 열 때 바로 그린다)
	_modsVm: ModsViewModel?, -- 마지막으로 받은 개조 탭 ViewModel
	_tab: string, -- 지금 탭("Garage" | "Mods")
	_open: boolean, -- 창이 열려 있는가(SetOpen)
	_screen: ScreenSize?, -- SetLayout 이 알려 준 실제 화면 크기(px). 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_destroyed: boolean,
}

local FarmGarageView = {}
FarmGarageView.__index = FarmGarageView

export type View = typeof(setmetatable({} :: ViewFields, FarmGarageView))

local GUI_NAME = "FarmGarage"
local OPEN_GUI_NAME = "FarmGarageOpen"

local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham

-- 레이아웃 구조 상수(게임플레이 수치가 아니다)
local TEXT_ROW_EXTRA = 6 -- px: 글자가 줄 상자 위아래에 딱 붙지 않게 하는 여유
local ROW_INNER = 6 -- px: 차량 줄 안쪽 여백
local OUTER_GAP_COUNT = 4 -- 패널 안(스크롤 밖) 항목(제목·탭 줄·메시지·스크롤·아래 줄) 사이 간격 수. 차고 탭은 스크롤 안쪽의 구역 사이 간격 1곳이 더해져 FarmUiState.panelRect 의 4곳 + 탭 줄 1곳, 개조 탭은 ModUiState.panelRect 와 맞는다
local TAB_GARAGE = "Garage"
local TAB_MODS = "Mods"
local OUTLINE_THICKNESS = 2 -- px: 지금 꺼낸 차량 줄 외곽선
local STATUS_SEPARATOR = " / " -- 출처와 상태 글자 사이

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.FarmGarage 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "FarmGarageView: Config.Ui.FarmGarage." .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"FarmGarageView: Config.Ui.FarmGarage." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"FarmGarageView: Config.Ui.FarmGarage." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function stringOf(strings: any, key: string): string
	local value = strings[key]
	assert(
		type(value) == "string",
		"FarmGarageView: Config.Strings.Farm.Garage." .. key .. " 는 문자열이어야 한다"
	)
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

-- 세로로 쌓이는 줄 목록 틀(높이는 안쪽 줄이 정한다)
local function newList(name: string, order: number, gap: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.LayoutOrder = order
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, gap)
	layout.Parent = frame
	return frame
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

-- 막·Hud 틀을 화면 크기에 맞추고, 패널·스크롤·열기 버튼의 자리를 정한다.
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

	local padding = numberOf(ui, "Padding")
	local modUi = self._modUi
	local rect
	if self._tab == TAB_MODS then
		rect = ModUiState.panelRect(ui, modUi, screen, self._modsRowCount, self._optionRowCount)
	else
		-- 차고 탭: 10a 규칙의 창 높이(차량 줄이 없어도 '꺼낼 수 있는 차량이 없습니다' 문구가 들어갈 한 줄 자리를 둔다) + 탭 줄(탭 높이 + 항목 사이 간격). 화면 높이 비율 상한은 합친 값에 적용한다.
		local base =
			FarmUiState.panelRect(ui, { w = screen.w, h = math.huge }, math.max(1, self._rowCount), self._modCount)
		local height = math.max(
			0,
			math.min(base.h + numberOf(modUi, "TabHeight") + padding, screen.h * numberOf(ui, "PanelMaxHeightScale"))
		)
		rect = { x = base.x, y = (screen.h - height) / 2, w = base.w, h = height }
	end
	self._panel.Position = UDim2.fromOffset(rect.x, rect.y)
	self._panel.Size = UDim2.fromOffset(rect.w, rect.h)

	-- 스크롤 높이 = 패널 높이 - (위아래 여백 + 항목 사이 간격 + 제목 + 탭 줄 + 메시지 + 아래 줄). 차고·개조 두 스크롤이 같은 자리를 쓴다
	local _, closeHeight = pairOf(ui, "CloseButtonSize")
	local fixed = 2 * padding
		+ OUTER_GAP_COUNT * padding
		+ numberOf(ui, "TitleHeight")
		+ numberOf(modUi, "TabHeight")
		+ numberOf(ui, "MessageHeight")
		+ closeHeight
	local scrollSize = UDim2.new(1, 0, 0, math.max(0, rect.h - fixed))
	self._scroll.Size = scrollSize
	self._modsScroll.Size = scrollSize

	-- 탭 버튼 셋(차고 | 개조 | 정제소): 탭 줄 안의 자리(탭 줄 왼쪽 = 패널 안쪽 여백). 순수 규칙 RefineryUiState.tabRects(ModUiState.tabRects 의 세 칸 판)를 패널 원점 기준으로 불러 쓴다
	local tabRects = RefineryUiState.tabRects(ui, modUi, { x = 0, y = 0, w = rect.w, h = rect.h })
	local rowTop = padding + numberOf(ui, "TitleHeight") + padding
	local function placeTab(button: TextButton, tabRect: ModUiState.Rect)
		button.Position = UDim2.fromOffset(tabRect.x - padding, tabRect.y - rowTop)
		button.Size = UDim2.fromOffset(tabRect.w, tabRect.h)
	end
	placeTab(self._tabGarage, tabRects.Garage)
	placeTab(self._tabMods, tabRects.Mods)
	placeTab(self._tabRefinery, tabRects.Refinery)

	-- 열기 버튼: 위쪽 가운데(x 는 가운데 정렬, y = 군인의 '차량 소환' 열기 버튼과 같은 자리)
	local safeSize = self._openGui.AbsoluteSize
	local openScreen = if safeSize.X > 0 and safeSize.Y > 0
		then { w = safeSize.X / openScale, h = safeSize.Y / openScale }
		else screen
	local openRect = VehicleUiState.openButtonRect(self._uiAll, openScreen)
	self._openButton.AnchorPoint = Vector2.new(0.5, 0)
	self._openButton.Position = UDim2.new(0.5, 0, 0, openRect.y)
	self._openButton.Size = UDim2.fromOffset(openRect.w, openRect.h)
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
-- 차량 줄·부품 줄
----------------------------------------------------------------------

-- 차량 줄 하나를 만든다(처음 Render 될 때 순서대로 한 번씩).
local function createRow(self: View, vehicleId: string): RowView
	local ui = self._ui
	local palette = self._palette
	local nameSize = numberOf(ui, "NameTextSize")
	local descSize = numberOf(ui, "DescTextSize")
	local nameRow = nameSize + TEXT_ROW_EXTRA
	local descRow = descSize + TEXT_ROW_EXTRA
	local buttonWidth, buttonHeight = pairOf(ui, "SummonButtonSize")
	local textWidth = UDim.new(1, -(buttonWidth + 3 * ROW_INNER)) -- 줄 너비에서 꺼내기 버튼 칸을 뺀 글자 칸

	-- 줄 전체가 버튼이다: 누르면 상세 페이지가 열린다(안쪽 꺼내기 버튼은 그 위에서 따로 입력을 받는다)
	local frame = newTextButton("Row_" .. vehicleId, FONT_REGULAR, descSize, palette.Row, palette.Text)
	frame.AutoButtonColor = false
	frame.Selectable = false
	frame.Size = UDim2.new(1, -numberOf(ui, "ScrollBarThickness"), 0, numberOf(ui, "RowHeight"))
	addCorner(frame, numberOf(ui, "CornerRadius"))

	local stroke = Instance.new("UIStroke")
	stroke.Color = palette.Text
	stroke.Thickness = OUTLINE_THICKNESS
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Enabled = false
	stroke.Parent = frame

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

	local status = newLabel("Status", FONT_BOLD, descSize, palette.Text)
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextTruncate = Enum.TextTruncate.AtEnd
	status.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER + nameRow + descRow)
	status.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, descRow)
	status.Parent = frame

	local button = newTextButton("Summon", FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.Button, palette.Text)
	button.Text = stringOf(self._strings, "SummonButton")
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -ROW_INNER, 0.5, 0)
	button.Size = UDim2.fromOffset(buttonWidth, buttonHeight)
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Parent = frame

	-- '상세 ▸' 안내: 줄 오른쪽 위(꺼내기 버튼 위쪽 여백)
	local hint = ItemDetailView.newHint(self._config, "DetailHint")
	hint.AnchorPoint = Vector2.new(1, 0)
	hint.Position = UDim2.new(1, -ROW_INNER, 0, 0)
	hint.Parent = frame

	local view: RowView = {
		VehicleId = vehicleId,
		Frame = frame,
		Name = name,
		Desc = desc,
		Status = status,
		Button = button,
		Stroke = stroke,
		CanSummon = false,
	}
	self._janitor:Add(button.Activated:Connect(function()
		-- 비활성(미보유·쿨다운·상태 전)이면 아무 일도 없다. 서버가 어차피 다시 검증하므로 이 검사는 편의다.
		if view.CanSummon and not self._destroyed then
			self.SummonPressed:Fire(vehicleId)
		end
	end))
	self._janitor:Add(frame.Activated:Connect(function()
		-- 꺼낼 수 없는 차량도 상세는 볼 수 있다
		if not self._destroyed then
			self._detail:Show(nil, vehicleId, {
				Text = button.Text,
				Enabled = view.CanSummon,
				Press = function()
					if view.CanSummon and not self._destroyed then
						self.SummonPressed:Fire(vehicleId)
					end
				end,
			})
		end
	end))
	frame.Parent = self._vehicleList
	return view
end

local function applyRow(self: View, view: RowView, row: Row)
	local palette = self._palette
	view.CanSummon = row.CanSummon
	setText(view.Name, row.Name)
	setText(view.Desc, row.Desc)
	setText(view.Status, row.SourceText .. STATUS_SEPARATOR .. row.StatusText)

	setColor(view.Frame, if row.CanSummon then palette.Row else palette.RowDisabled)
	local textColor = if row.CanSummon then palette.Text else palette.TextDisabled
	for _, target in { view.Name, view.Desc, view.Status } do
		setTextColor(target, textColor)
	end
	setColor(view.Button, if row.CanSummon then palette.Button else palette.ButtonDisabled)
	setTextColor(view.Button, textColor)
	if view.Button.AutoButtonColor ~= row.CanSummon then
		view.Button.AutoButtonColor = row.CanSummon -- 누를 수 없는 버튼은 마우스를 올려도 반응하지 않는다
	end
	if view.Stroke.Enabled ~= row.IsCurrent then
		view.Stroke.Enabled = row.IsCurrent
	end
end

-- Rows(차량 목록 순서)와 실제 줄을 맞춘다: 없으면 만들고, 순서·내용을 갱신하고, 사라진 것은 지운다.
local function syncRows(self: View, rows: { Row })
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		local view = self._rows[row.VehicleId]
		if view == nil then
			view = createRow(self, row.VehicleId)
			self._rows[row.VehicleId] = view
		end
		if view.Frame.LayoutOrder ~= index then
			view.Frame.LayoutOrder = index
		end
		applyRow(self, view, row)
		seen[row.VehicleId] = true
	end
	for vehicleId, view in self._rows do
		if not seen[vehicleId] then
			view.Frame:Destroy()
			self._rows[vehicleId] = nil
		end
	end
end

-- 열려 있는 차고 탭 상세 페이지를 다시 그린 목록과 맞춘다: 차량이면 꺼내기 버튼을 줄 버튼과 맞추고, 차량도 부품도 사라졌으면 닫는다.
local function refreshGarageDetail(self: View)
	local id = self._detail:SelectedId()
	if id == nil then
		return
	end
	local view = self._rows[id]
	if view ~= nil then
		self._detail:SetAction({
			Text = view.Button.Text,
			Enabled = view.CanSummon,
			Press = function()
				if view.CanSummon and not self._destroyed then
					self.SummonPressed:Fire(id)
				end
			end,
		})
	elseif self._mods[id] == nil then
		self._detail:Hide()
	end
end

-- 부품 줄 하나를 만든다(읽기 전용 글자 한 줄).
local function createMod(self: View, itemId: string): ModView
	local ui = self._ui
	local palette = self._palette
	-- 부품 줄도 누르면 그 부품의 상세 페이지가 열린다(D-396)
	local frame = newTextButton("Mod_" .. itemId, FONT_REGULAR, numberOf(ui, "DescTextSize"), palette.Row, palette.Text)
	frame.AutoButtonColor = false
	frame.Selectable = false
	frame.Size = UDim2.new(1, -numberOf(ui, "ScrollBarThickness"), 0, numberOf(ui, "ModRowHeight"))
	addCorner(frame, numberOf(ui, "CornerRadius"))

	local label = newLabel("Text", FONT_BOLD, numberOf(ui, "DescTextSize"), palette.Text)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Position = UDim2.fromOffset(ROW_INNER, 0)
	label.Size = UDim2.new(1, -2 * ROW_INNER, 1, 0)
	label.Parent = frame

	self._janitor:Add(frame.Activated:Connect(function()
		if not self._destroyed then
			self._detail:Show("Mod", itemId, nil)
		end
	end))
	frame.Parent = self._modList
	return { Frame = frame, Label = label }
end

local function syncMods(self: View, modRows: { ModRow })
	local seen: { [string]: boolean } = {}
	for index, row in modRows do
		local view = self._mods[row.ItemId]
		if view == nil then
			view = createMod(self, row.ItemId)
			self._mods[row.ItemId] = view
		end
		if view.Frame.LayoutOrder ~= index then
			view.Frame.LayoutOrder = index
		end
		setText(view.Label, row.Text)
		seen[row.ItemId] = true
	end
	for itemId, view in self._mods do
		if not seen[itemId] then
			view.Frame:Destroy()
			self._mods[itemId] = nil
		end
	end
end

-- 열려 있을 때 창 안쪽(제목·메시지·줄·안내)을 ViewModel 대로 채운다.
local function applyPanel(self: View, vm: ViewModel)
	if #vm.Rows ~= self._rowCount or #vm.ModRows ~= self._modCount then
		self._rowCount = #vm.Rows
		self._modCount = #vm.ModRows
		relayout(self)
	end
	setText(self._title, stringOf(self._strings, "WindowTitle"))
	setText(self._closeButton, stringOf(self._strings, "CloseButton"))
	setText(self._vehiclesHeader, stringOf(self._strings, "VehiclesHeader"))
	setText(self._modsHeader, stringOf(self._strings, "ModsHeader"))
	setText(self._hint, vm.HintText)

	-- 결과 메시지가 있으면 그것(실패는 오류 색), 없으면 현재 꺼낸 차량, 둘 다 없으면 빈 줄
	local message = vm.MessageText or vm.CurrentText or ""
	setText(self._message, message)
	setTextColor(
		self._message,
		if vm.MessageText ~= nil and vm.MessageIsError then self._palette.Error else self._palette.Text
	)

	syncRows(self, vm.Rows)
	syncMods(self, vm.ModRows)
	setText(self._emptyVehicles, vm.EmptyVehiclesText or "")
	setVisible(self._emptyVehicles, vm.EmptyVehiclesText ~= nil)
	setText(self._emptyMods, vm.EmptyModsText or "")
	setVisible(self._emptyMods, vm.EmptyModsText ~= nil)
	refreshGarageDetail(self)
end

----------------------------------------------------------------------
-- 개조 탭 (10b): 개조 줄·무기 선택 줄
----------------------------------------------------------------------

local function modNumber(modUi: any, key: string): number
	local value = modUi[key]
	assert(type(value) == "number", "FarmGarageView: Config.Ui.ModTab." .. key .. " 는 숫자여야 한다")
	return value
end

local function modPair(modUi: any, key: string): (number, number)
	local value = modUi[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"FarmGarageView: Config.Ui.ModTab." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function modString(strings: any, key: string): string
	local value = strings[key]
	assert(type(value) == "string", "FarmGarageView: Config.Strings.Mod." .. key .. " 는 문자열이어야 한다")
	return value
end

-- 개조 줄 하나를 만든다(처음 RenderMods 될 때 순서대로 한 번씩).
local function createModsRow(self: View, modId: string): ModsRowView
	local ui = self._ui
	local modUi = self._modUi
	local palette = self._palette
	local nameSize = numberOf(ui, "NameTextSize")
	local descSize = numberOf(ui, "DescTextSize")
	local nameRow = nameSize + TEXT_ROW_EXTRA
	local descRow = descSize + TEXT_ROW_EXTRA
	local buttonWidth, buttonHeight = modPair(modUi, "InstallButtonSize")
	local textWidth = UDim.new(1, -(buttonWidth + 3 * ROW_INNER)) -- 줄 너비에서 설치 버튼 칸을 뺀 글자 칸

	-- 줄 전체가 버튼이다: 누르면 그 개조 부품의 상세 페이지가 열린다(안쪽 설치 버튼은 그 위에서 따로 입력을 받는다)
	local frame = newTextButton("ModRow_" .. modId, FONT_REGULAR, descSize, palette.Row, palette.Text)
	frame.AutoButtonColor = false
	frame.Selectable = false
	frame.Size = UDim2.new(1, -numberOf(ui, "ScrollBarThickness"), 0, modNumber(modUi, "RowHeight"))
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

	local status = newLabel("Status", FONT_BOLD, descSize, palette.Text)
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextTruncate = Enum.TextTruncate.AtEnd
	status.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER + nameRow + descRow)
	status.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, descRow)
	status.Parent = frame

	local button = newTextButton("Install", FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.Button, palette.Text)
	button.Text = modString(self._modStrings, "InstallButton")
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -ROW_INNER, 0.5, 0)
	button.Size = UDim2.fromOffset(buttonWidth, buttonHeight)
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Parent = frame

	-- '상세 ▸' 안내: 줄 오른쪽 위(설치 버튼 위쪽 여백)
	local hint = ItemDetailView.newHint(self._config, "DetailHint")
	hint.AnchorPoint = Vector2.new(1, 0)
	hint.Position = UDim2.new(1, -ROW_INNER, 0, 0)
	hint.Parent = frame

	local view: ModsRowView = {
		ModId = modId,
		Frame = frame,
		Name = name,
		Desc = desc,
		Status = status,
		Button = button,
		CanInstall = false,
	}
	self._janitor:Add(button.Activated:Connect(function()
		-- 비활성(대상 없음·부품 없음·쿨다운·무기 미선택·이미 설치)이면 아무 일도 없다. 서버가 어차피 다시 검증하므로 이 검사는 편의다.
		if view.CanInstall and not self._destroyed then
			self.InstallPressed:Fire(modId)
		end
	end))
	self._janitor:Add(frame.Activated:Connect(function()
		if not self._destroyed then
			self._modsDetail:Show("Mod", modId, {
				Text = button.Text,
				Enabled = view.CanInstall,
				Press = function()
					if view.CanInstall and not self._destroyed then
						self.InstallPressed:Fire(modId)
					end
				end,
			})
		end
	end))
	frame.Parent = self._modRowList
	return view
end

local function applyModsRow(self: View, view: ModsRowView, row: ModsRow)
	local palette = self._palette
	view.CanInstall = row.CanInstall
	setText(view.Name, row.Name)
	setText(view.Desc, row.Desc)
	setText(view.Status, row.SourceText .. STATUS_SEPARATOR .. row.StatusText)

	local live = row.Status == ModUiState.RowStatus.Ready
		or row.Status == ModUiState.RowStatus.Cooldown
		or row.Status == ModUiState.RowStatus.Installed
	if row.Installed then
		setColor(view.Frame, palette.Installed)
	else
		setColor(view.Frame, if live then palette.Row else palette.RowDisabled)
	end
	local textColor = if live then palette.Text else palette.TextDisabled
	for _, target in { view.Name, view.Desc, view.Status } do
		setTextColor(target, textColor)
	end
	setText(
		view.Button,
		if row.Installed
			then modString(self._modStrings, "InstalledMark")
			else modString(self._modStrings, "InstallButton")
	)
	setColor(view.Button, if row.CanInstall then palette.Button else palette.ButtonDisabled)
	setTextColor(view.Button, if row.CanInstall then palette.Text else palette.TextDisabled)
	if view.Button.AutoButtonColor ~= row.CanInstall then
		view.Button.AutoButtonColor = row.CanInstall -- 누를 수 없는 버튼은 마우스를 올려도 반응하지 않는다
	end
end

local function syncModsRows(self: View, rows: { ModsRow })
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		local view = self._modsRows[row.ModId]
		if view == nil then
			view = createModsRow(self, row.ModId)
			self._modsRows[row.ModId] = view
		end
		if view.Frame.LayoutOrder ~= index then
			view.Frame.LayoutOrder = index
		end
		applyModsRow(self, view, row)
		seen[row.ModId] = true
	end
	for modId, view in self._modsRows do
		if not seen[modId] then
			view.Frame:Destroy()
			self._modsRows[modId] = nil
		end
	end
	-- 열려 있는 개조 상세 페이지의 설치 버튼을 줄 버튼과 맞추고, 그 개조 줄이 사라졌으면 닫는다
	local id = self._modsDetail:SelectedId()
	if id ~= nil then
		local view = self._modsRows[id]
		if view == nil then
			self._modsDetail:Hide()
		else
			self._modsDetail:SetAction({
				Text = view.Button.Text,
				Enabled = view.CanInstall,
				Press = function()
					if view.CanInstall and not self._destroyed then
						self.InstallPressed:Fire(id)
					end
				end,
			})
		end
	end
end

-- 무기 선택 줄 하나(누르면 그 무기를 고른다. 보유하지 않은 무기는 눌러도 아무 일도 없다).
local function createOption(self: View, itemId: string): OptionView
	local ui = self._ui
	local palette = self._palette
	local button =
		newTextButton("Option_" .. itemId, FONT_BOLD, numberOf(ui, "DescTextSize"), palette.Row, palette.Text)
	button.Size = UDim2.new(1, -numberOf(ui, "ScrollBarThickness"), 0, modNumber(self._modUi, "OptionRowHeight"))
	addCorner(button, numberOf(ui, "CornerRadius"))
	local view: OptionView = { ItemId = itemId, Button = button, Owned = false }
	self._janitor:Add(button.Activated:Connect(function()
		if view.Owned and not self._destroyed then
			self.OptionPressed:Fire(itemId)
		end
	end))
	button.Parent = self._optionList
	return view
end

local function syncOptions(self: View, rows: { OptionRow })
	local palette = self._palette
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		local view = self._options[row.ItemId]
		if view == nil then
			view = createOption(self, row.ItemId)
			self._options[row.ItemId] = view
		end
		if view.Button.LayoutOrder ~= index then
			view.Button.LayoutOrder = index
		end
		view.Owned = row.Owned
		setText(view.Button, if row.StatusText ~= "" then row.Name .. STATUS_SEPARATOR .. row.StatusText else row.Name)
		setColor(
			view.Button,
			if row.Selected then palette.TabActive elseif row.Owned then palette.Row else palette.RowDisabled
		)
		setTextColor(view.Button, if row.Owned then palette.Text else palette.TextDisabled)
		seen[row.ItemId] = true
	end
	for itemId, view in self._options do
		if not seen[itemId] then
			view.Button:Destroy()
			self._options[itemId] = nil
		end
	end
end

-- 개조 탭이 열려 있을 때 창 안쪽(대상 줄·개조 줄·무기 선택·메시지·안내)을 ViewModel 대로 채운다.
local function applyMods(self: View, vm: ModsViewModel)
	if #vm.Rows ~= self._modsRowCount or #vm.OptionRows ~= self._optionRowCount then
		self._modsRowCount = #vm.Rows
		self._optionRowCount = #vm.OptionRows
		relayout(self)
	end
	setText(self._title, stringOf(self._strings, "WindowTitle"))
	setText(self._closeButton, stringOf(self._strings, "CloseButton"))
	setText(self._hint, vm.HintText)
	setText(self._modTarget, vm.TargetText)
	setText(self._optionHeader, modString(self._modStrings, "OptionHeader"))
	setVisible(self._optionBlock, vm.OptionVisible)
	setText(self._message, vm.MessageText or "")
	setTextColor(
		self._message,
		if vm.MessageText ~= nil and vm.MessageIsError then self._palette.Error else self._palette.Text
	)
	syncModsRows(self, vm.Rows)
	syncOptions(self, vm.OptionRows)
end

-- 탭에 맞는 구역(차고 스크롤 / 개조 스크롤)을 보이고 탭 버튼 색을 맞춘다. 창이 열려 있으면 그 탭의 마지막 ViewModel 로 안쪽을 그린다.
local function applyTab(self: View)
	local palette = self._palette
	local garage = self._tab == TAB_GARAGE
	self._detail:Hide() -- 탭을 바꾸면 상세 페이지는 닫는다
	self._modsDetail:Hide()
	setVisible(self._scroll, garage)
	setVisible(self._modsScroll, not garage)
	setColor(self._tabGarage, if garage then palette.TabActive else palette.TabInactive)
	setColor(self._tabMods, if garage then palette.TabInactive else palette.TabActive)
	setText(self._tabGarage, modString(self._modStrings, "TabGarage"))
	setText(self._tabMods, modString(self._modStrings, "TabMods"))
	setColor(self._tabRefinery, palette.TabInactive)
	setText(self._tabRefinery, self._refineryTabText)
	relayout(self)
	if self._open then
		if garage and self._vm ~= nil then
			applyPanel(self, self._vm)
		elseif not garage and self._modsVm ~= nil then
			applyMods(self, self._modsVm)
		end
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고 Render 가 열기 버튼을, SetOpen 이 창을 보인다. 대기(yield)하지 않는다.
function FarmGarageView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.FarmGarage else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	local farmStrings: any = if type(config) == "table" and type(config.Strings) == "table"
		then config.Strings.Farm
		else nil
	local strings: any = if type(farmStrings) == "table" then farmStrings.Garage else nil
	assert(type(ui) == "table", "FarmGarageView: Config.Ui.FarmGarage 가 없다")
	assert(type(platform) == "table", "FarmGarageView: Config.Platform 이 없다")
	assert(type(strings) == "table", "FarmGarageView: Config.Strings.Farm.Garage 가 없다")

	local palette: { [string]: Color3 } = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		RowDisabled = colorOf(ui, "RowDisabledColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
		Error = colorOf(ui, "ErrorTextColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")
	local descTextSize = numberOf(ui, "DescTextSize")
	local headerTextSize = numberOf(ui, "HeaderTextSize")
	local rowGap = numberOf(ui, "RowGap")
	local closeWidth, closeHeight = pairOf(ui, "CloseButtonSize")
	local openWidth, openHeight =
		pairOf(if type(uiAll.VehicleSummon) == "table" then uiAll.VehicleSummon else {}, "OpenButtonSize")

	local janitor = Janitor.new()
	local initialScale = computeScale(platform)

	-- 차고 창: 막 → 패널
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

	-- 탭 줄(차고 | 개조). 버튼 자리는 relayout 이 정한다
	local modUi: any = if type(uiAll.ModTab) == "table" then uiAll.ModTab else nil
	local modStrings: any = if type(config.Strings.Mod) == "table" then config.Strings.Mod else nil
	assert(type(modUi) == "table", "FarmGarageView: Config.Ui.ModTab 이 없다")
	assert(type(modStrings) == "table", "FarmGarageView: Config.Strings.Mod 가 없다")
	palette.Installed = colorOf(modUi, "InstalledColor")
	palette.TabActive = colorOf(modUi, "TabActiveColor")
	palette.TabInactive = colorOf(modUi, "TabInactiveColor")

	local tabRow = Instance.new("Frame")
	tabRow.Name = "TabRow"
	tabRow.LayoutOrder = 2
	tabRow.BackgroundTransparency = 1
	tabRow.BorderSizePixel = 0
	tabRow.Size = UDim2.new(1, 0, 0, modNumber(modUi, "TabHeight"))
	tabRow.Parent = content

	local tabGarage = newTextButton("TabGarage", FONT_BOLD, buttonTextSize, palette.TabActive, palette.Text)
	tabGarage.Text = modString(modStrings, "TabGarage")
	addCorner(tabGarage, cornerRadius)
	tabGarage.Parent = tabRow
	local tabMods = newTextButton("TabMods", FONT_BOLD, buttonTextSize, palette.TabInactive, palette.Text)
	tabMods.Text = modString(modStrings, "TabMods")
	addCorner(tabMods, cornerRadius)
	tabMods.Parent = tabRow
	local refineryStrings: any = if type(config.Strings.Refinery) == "table"
			and type(config.Strings.Refinery.Window) == "table"
		then config.Strings.Refinery.Window
		else nil
	assert(
		type(refineryStrings) == "table" and type(refineryStrings.TabRefinery) == "string",
		"FarmGarageView: Config.Strings.Refinery.Window.TabRefinery 가 없다"
	)
	local tabRefinery = newTextButton("TabRefinery", FONT_BOLD, buttonTextSize, palette.TabInactive, palette.Text)
	tabRefinery.Text = refineryStrings.TabRefinery
	addCorner(tabRefinery, cornerRadius)
	tabRefinery.Parent = tabRow

	local message = newLabel("Message", FONT_REGULAR, descTextSize, palette.Text)
	message.LayoutOrder = 3
	message.Size = UDim2.new(1, 0, 0, numberOf(ui, "MessageHeight"))
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = content

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.LayoutOrder = 4
	scroll.Size = UDim2.fromScale(1, 0) -- 높이는 relayout 이 정한다
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = content

	-- 스크롤 안: 차량 구역 제목 → 차량 줄 → (간격 Padding) → 부품 구역 제목 → 부품 줄
	local scrollList = Instance.new("UIListLayout")
	scrollList.SortOrder = Enum.SortOrder.LayoutOrder
	scrollList.Padding = UDim.new(0, 0)
	scrollList.Parent = scroll

	local headerHeight = numberOf(ui, "HeaderHeight")
	local vehiclesHeader = newLabel("VehiclesHeader", FONT_BOLD, headerTextSize, palette.Text)
	vehiclesHeader.LayoutOrder = 1
	vehiclesHeader.TextXAlignment = Enum.TextXAlignment.Left
	vehiclesHeader.Size = UDim2.new(1, 0, 0, headerHeight)
	vehiclesHeader.Parent = scroll

	local vehicleList = newList("VehicleList", 2, rowGap)
	vehicleList.Parent = scroll

	-- 줄이 없을 때 문구(줄과 같은 목록에 들어가므로 LayoutOrder 를 맨 앞으로 둔다)
	local emptyVehicles = newLabel("EmptyVehicles", FONT_REGULAR, descTextSize, palette.TextDisabled)
	emptyVehicles.LayoutOrder = 0
	emptyVehicles.Size = UDim2.new(1, 0, 0, numberOf(ui, "RowHeight"))
	emptyVehicles.Visible = false
	emptyVehicles.Parent = vehicleList

	local spacer = Instance.new("Frame")
	spacer.Name = "Spacer"
	spacer.LayoutOrder = 3
	spacer.BackgroundTransparency = 1
	spacer.BorderSizePixel = 0
	spacer.Size = UDim2.new(1, 0, 0, padding)
	spacer.Parent = scroll

	local modsHeader = newLabel("ModsHeader", FONT_BOLD, headerTextSize, palette.Text)
	modsHeader.LayoutOrder = 4
	modsHeader.TextXAlignment = Enum.TextXAlignment.Left
	modsHeader.Size = UDim2.new(1, 0, 0, headerHeight)
	modsHeader.Parent = scroll

	local modList = newList("ModList", 5, rowGap)
	modList.Parent = scroll

	local emptyMods = newLabel("EmptyMods", FONT_REGULAR, descTextSize, palette.TextDisabled)
	emptyMods.LayoutOrder = 0
	emptyMods.Size = UDim2.new(1, 0, 0, numberOf(ui, "ModRowHeight"))
	emptyMods.Visible = false
	emptyMods.Parent = modList

	-- 개조 탭 스크롤(차고 스크롤과 같은 자리·같은 크기, 한 번에 하나만 보인다): 대상 차량 줄 → 개조 줄 → (간격 Padding) → 무기 선택 구역
	local modsScroll = Instance.new("ScrollingFrame")
	modsScroll.Name = "ModsScroll"
	modsScroll.LayoutOrder = 4
	modsScroll.Size = UDim2.fromScale(1, 0) -- 높이는 relayout 이 정한다
	modsScroll.BackgroundTransparency = 1
	modsScroll.BorderSizePixel = 0
	modsScroll.Active = true
	modsScroll.Visible = false
	modsScroll.CanvasSize = UDim2.fromOffset(0, 0)
	modsScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	modsScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	modsScroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	modsScroll.Parent = content

	-- 상세 페이지 둘(D-396): 차고 탭 목록 칸용과 개조 탭 목록 칸용. 각각 자기 칸을 같은 자리·같은 크기로 대신 차지한다.
	local detail = ItemDetailView.new({ Slot = scroll, Config = config })
	janitor:Add(detail)
	local modsDetail = ItemDetailView.new({ Slot = modsScroll, Config = config, Name = "ModsItemDetail" })
	janitor:Add(modsDetail)

	local modsLayout = Instance.new("UIListLayout")
	modsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	modsLayout.Padding = UDim.new(0, padding) -- ModUiState.panelRect 의 항목 사이 간격(대상 줄 → 개조 줄 → 무기 선택)
	modsLayout.Parent = modsScroll

	local modTarget = newLabel("ModTarget", FONT_BOLD, descTextSize, palette.Text)
	modTarget.LayoutOrder = 1
	modTarget.TextXAlignment = Enum.TextXAlignment.Left
	modTarget.TextTruncate = Enum.TextTruncate.AtEnd
	modTarget.Size = UDim2.new(1, 0, 0, modNumber(modUi, "TargetHeight"))
	modTarget.Parent = modsScroll

	local modRowList = newList("ModRowList", 2, modNumber(modUi, "RowGap"))
	modRowList.Parent = modsScroll

	local optionBlock = newList("OptionBlock", 3, 0)
	optionBlock.Visible = false
	optionBlock.Parent = modsScroll
	local optionHeader = newLabel("OptionHeader", FONT_BOLD, headerTextSize, palette.Text)
	optionHeader.LayoutOrder = 1
	optionHeader.TextXAlignment = Enum.TextXAlignment.Left
	optionHeader.Size = UDim2.new(1, 0, 0, headerHeight)
	optionHeader.Parent = optionBlock
	local optionList = newList("OptionList", 2, modNumber(modUi, "RowGap"))
	optionList.Parent = optionBlock

	-- 아래 줄: 안내(왼쪽, 남는 너비)·닫기(오른쪽)
	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.LayoutOrder = 5
	footer.BackgroundTransparency = 1
	footer.BorderSizePixel = 0
	footer.Size = UDim2.new(1, 0, 0, closeHeight)
	footer.Parent = content

	-- 안내 문장이 길어서 칸에 맞춰 글자가 줄어든다(최대 크기 = DescTextSize)
	local hint = newLabel("Hint", FONT_REGULAR, descTextSize, palette.TextDisabled)
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.TextWrapped = true
	hint.TextScaled = true
	hint.Size = UDim2.new(1, -(closeWidth + padding), 1, 0)
	local hintLimit = Instance.new("UITextSizeConstraint")
	hintLimit.MaxTextSize = descTextSize
	hintLimit.Parent = hint
	hint.Parent = footer

	local closeButton = newTextButton("Close", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.fromScale(1, 0)
	closeButton.Size = UDim2.fromOffset(closeWidth, closeHeight)
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = footer

	-- 열기 버튼: 차고 창과 별도의 ScreenGui(표시 순서가 달라서 상점·클랜 모달 뒤로 간다)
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

	local self: View = setmetatable({
		OpenPressed = Signal.new(),
		ClosePressed = Signal.new(),
		SummonPressed = Signal.new(),
		TabPressed = Signal.new(),
		InstallPressed = Signal.new(),
		OptionPressed = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_scroll = scroll,
		_detail = detail,
		_modsDetail = modsDetail,
		_config = config,
		_title = title,
		_message = message,
		_vehiclesHeader = vehiclesHeader,
		_modsHeader = modsHeader,
		_vehicleList = vehicleList,
		_modList = modList,
		_emptyVehicles = emptyVehicles,
		_emptyMods = emptyMods,
		_hint = hint,
		_closeButton = closeButton,
		_tabRow = tabRow,
		_tabGarage = tabGarage,
		_tabMods = tabMods,
		_tabRefinery = tabRefinery,
		_refineryTabText = refineryStrings.TabRefinery,
		_modsScroll = modsScroll,
		_modTarget = modTarget,
		_modRowList = modRowList,
		_optionBlock = optionBlock,
		_optionHeader = optionHeader,
		_optionList = optionList,
		_openGui = openGui,
		_openScale = openScale,
		_openHud = openHud,
		_openButton = openButton,
		_ui = ui,
		_modUi = modUi,
		_modStrings = modStrings,
		_uiAll = uiAll,
		_platform = platform,
		_strings = strings,
		_palette = palette,
		_rows = {},
		_mods = {},
		_modsRows = {},
		_options = {},
		_rowCount = 0,
		_modCount = 0,
		_modsRowCount = 0,
		_optionRowCount = 0,
		_vm = nil,
		_modsVm = nil,
		_tab = TAB_GARAGE,
		_open = false,
		_screen = nil,
		_isTouch = false,
		_destroyed = false,
	}, FarmGarageView)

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
	janitor:Add(tabGarage.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.TabPressed:Fire(TAB_GARAGE)
		end
	end))
	janitor:Add(tabMods.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.TabPressed:Fire(TAB_MODS)
		end
	end))
	janitor:Add(tabRefinery.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.TabPressed:Fire("Refinery")
		end
	end))
	-- 화면 크기가 바뀌면 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(openGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))

	for _, signal in
		{
			self.OpenPressed,
			self.ClosePressed,
			self.SummonPressed,
			self.TabPressed,
			self.InstallPressed,
			self.OptionPressed,
		}
	do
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
function FarmGarageView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	applyScale(self)
	relayout(self)
end

-- ViewModel 대로 열기 버튼을 갱신하고, 창이 열려 있으면 창 안쪽도 갱신한다. 여러 번 불러도 안전하고(바뀐 값만 반영), 매번 Instance 를 새로 만들지 않는다.
function FarmGarageView.Render(self: View, vm: ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	self._vm = vm
	setText(self._openButton, vm.ButtonText)
	setVisible(self._openButton, vm.ButtonVisible)
	if self._open and self._tab == TAB_GARAGE then
		applyPanel(self, vm)
	end
end

-- 개조 탭 ViewModel 을 받는다. 개조 탭이 열려 있을 때만 안쪽을 그린다(아니면 기억만 해 두었다가 탭을 열 때 바로 그린다).
function FarmGarageView.RenderMods(self: View, vm: ModsViewModel)
	if self._destroyed then
		return
	end
	self._modsVm = vm
	if self._open and self._tab == TAB_MODS then
		applyMods(self, vm)
	end
end

-- 탭을 바꾼다("Garage" | "Mods"). 모르는 값은 무시한다. 컨트롤러가 TabPressed 를 받아 부른다(창을 닫을 때 "Garage" 로 되돌린다).
function FarmGarageView.SetTab(self: View, tab: string)
	if self._destroyed or (tab ~= TAB_GARAGE and tab ~= TAB_MODS) or self._tab == tab then
		return
	end
	self._tab = tab
	applyTab(self)
end

-- 창을 열거나 닫는다. 열 때는 마지막으로 받은 ViewModel 로 바로 그린다.
function FarmGarageView.SetOpen(self: View, open: boolean)
	if self._destroyed then
		return
	end
	self._open = open
	if not open then
		self._detail:Hide() -- 창을 닫으면 상세 페이지도 닫는다
		self._modsDetail:Hide()
	end
	setVisible(self._backdrop, open)
	if open then
		if self._tab == TAB_GARAGE and self._vm ~= nil then
			applyPanel(self, self._vm)
		elseif self._tab == TAB_MODS and self._modsVm ~= nil then
			applyMods(self, self._modsVm)
		end
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function FarmGarageView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._open = false
	self._janitor:Cleanup()
	table.clear(self._rows)
	table.clear(self._mods)
	table.clear(self._modsRows)
	table.clear(self._options)
end

return FarmGarageView
