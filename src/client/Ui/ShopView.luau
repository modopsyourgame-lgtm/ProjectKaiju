--!strict
-- [Roblox · 클라이언트] 상점 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) ShopUiState.ViewModel 대로 그린다.
-- 판단은 하지 않는다: 무엇을 보여 줄지는 Logic/ShopUiState.compute 가, 서버에 요청을 보내는 일은 컨트롤러(ShopController)가 한다.
-- 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·좁은 화면 배치 적용만 맡는다.
-- 계약: docs/stages/stage-2a.md §3.12. 12단계(모바일)는 UI 배율 적용 방식(모바일 판정 = 터치 가능 여부, D-097)을 여기서 참고한다.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "Shop"  (ResetOnSpawn=false, 안전 영역 안쪽, DisplayOrder = Config.Ui.Shop.DisplayOrder)
--     UIScale          Config.Platform.Mobile/Pc.UiScale
--     Backdrop         열렸을 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 바깥을 누르면 닫는다)
--       Panel          가운데 패널(너비 = Config 값과 화면 너비 중 작은 쪽, 높이 = 내용과 화면 높이 비율 한도 중 작은 쪽)
--         Header       제목 + 포인트 문자열(왼쪽) / 닫기 버튼(오른쪽). 스크롤하지 않는다
--         Message      구매·업그레이드 결과 한 줄. 스크롤하지 않는다(긴 목록 아래에 있으면 결과를 못 본다)
--         Scroll       불러오는 중 문구 / 구역 제목 / 상품 행들 / 괴수 이름 / 업그레이드 행들 (화면보다 길면 스크롤)
--     Hud              화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       OpenButton     왼쪽 가운데 '상점' 열기 버튼. Ui/PointsHudView 의 포인트 알약 바로 아래(같은 Config.Ui.PointsHud 값으로 위치 계산)
--
-- 행(Row) 구조: Frame(AutomaticSize.Y, Config 높이가 최소) > [Info(이름·설명·작은 글자 줄) + Button].
--   넓은 화면: 가로 배치(정보 왼쪽, 버튼 오른쪽 가운데). 좁은 화면(정보 칸이 버튼 너비보다 좁아질 때 = 휴대폰 세로): 세로 배치(정보 위, 버튼 아래 전체 너비).
--   높이를 글자 크기로 추정하지 않고 AutomaticSize 로 맡겨서 글꼴·줄바꿈이 달라도 글자가 잘리지 않는다.
--
-- 목록은 열려 있는 동안에만 만든다(닫힌 동안은 제목·열기 버튼 글자만 갱신): 접속 직후 수십 개의 Instance 를 만들지 않는다.
-- 행은 키(상품 ID 등)로 재사용하고, 사라진 행만 지운다(Render 가 매번 Instance 를 새로 만들지 않는다).
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 비활성 버튼은 누르면 아무 일도 없다(표시일 뿐, 판정은 서버).
-- Hud 틀을 두는 이유(UIScale 의 위치 배율 해석과 무관하게 맞추려고 1/배율 로 줄인 틀 안에 둔다)는 Ui/FactionSelectView 머리말과 같다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShopUiState = require(Shared:WaitForChild("Logic"):WaitForChild("ShopUiState"))
local EquipmentCredits = require(Shared:WaitForChild("Data"):WaitForChild("EquipmentCredits"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local ItemDetailView = require(script.Parent:WaitForChild("ItemDetailView"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = ShopUiState.ViewModel
type ItemRow = ShopUiState.ItemRow
type UpgradeRow = ShopUiState.UpgradeRow
type UpgradeGroup = ShopUiState.UpgradeGroup

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.Shop / Ui.PointsHud / Platform 을 읽는다
}

type Palette = {
	Panel: Color3,
	Row: Color3,
	Button: Color3,
	ButtonDisabled: Color3,
	Text: Color3,
	TextDisabled: Color3,
	Price: Color3,
}

-- 행 하나(상품 행 또는 업그레이드 행). MetaA·MetaB 는 이름·설명 아래의 작은 글자 두 칸이다.
--   상품: MetaA = 가격(금색), MetaB = 힌트(흐림) / 업그레이드: MetaA = 레벨, MetaB = 비용(금색)
type RowView = {
	Frame: Frame,
	Layout: UIListLayout, -- 정보와 버튼의 배치 방향(가로/세로)
	Info: GuiObject, -- 상품 줄은 눌러서 상세를 여는 TextButton(D-396), 업그레이드 줄은 Frame
	NameText: TextLabel,
	DescText: TextLabel,
	Meta: Frame,
	MetaA: TextLabel,
	MetaB: TextLabel,
	Hint: TextLabel?, -- 상품 줄의 '상세 ▸' 안내
	Button: TextButton,
	Press: () -> (), -- 활성 버튼을 눌렀을 때 하는 일(상세 페이지의 행동 버튼도 같은 일을 한다)
	Active: boolean, -- 지금 눌러도 되는가(요청 중이면 잠긴다)
	Compact: boolean, -- 지금의 배치 방향(true = 세로)
}

type ViewFields = {
	-- 공개 시그널(핸들러는 Signal 이 task.spawn 으로 실행하므로 핸들러에서 대기해도 된다)
	PreviewRequested: Signal.Signal,
	PurchaseRequested: Signal.Signal, -- (itemId: string) 활성 상품 버튼을 눌렀다
	UpgradeRequested: Signal.Signal, -- (monsterId: string, upgradeId: string) 활성 강화 버튼을 눌렀다
	OpenRequested: Signal.Signal, -- () '상점' 열기 버튼을 눌렀다
	CloseRequested: Signal.Signal, -- () 닫기 버튼이나 패널 바깥(막)을 눌렀다

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: TextButton, -- 막(패널 바깥을 누르면 닫는다)
	_panel: Frame,
	_header: Frame,
	_titleBlock: Frame,
	_title: TextLabel,
	_points: TextLabel, -- 패널 안의 포인트 문자열(포인트 HUD 와 같은 문자열)
	_closeButton: TextButton,
	_creditsButton: TextButton?,
	_message: TextLabel,
	_scroll: ScrollingFrame,
	_detail: ItemDetailView.View, -- 상품 줄을 누르면 목록 칸을 대신 차지하는 상세 페이지(D-396)
	_list: UIListLayout,
	_loading: TextLabel, -- '불러오는 중...' (프로필 보기를 아직 못 받았을 때만 보인다)
	_hud: Frame, -- 열기 버튼이 들어 있는 투명한 틀(화면 크기에 정확히 맞춘다)
	_openButton: TextButton,
	_rows: { [string]: RowView }, -- Instance 이름(키) → 행
	_labels: { [string]: TextLabel }, -- Instance 이름(키) → 구역 제목·괴수 이름
	_config: any, -- 집계 Config(상세 정보 안내 글자·상세 페이지가 읽는다)
	_ui: any, -- Config.Ui.Shop
	_platform: any, -- Config.Platform
	_palette: Palette,
	_cornerRadius: number,
	_padding: number, -- 패널 안쪽·행 사이 여백(px)
	_equipment: any,
	_tabs: ScrollingFrame?,
	_tabButtons: { [string]: TextButton },
	_group: string?,
	_preview: ViewportFrame?,
	_rowHeight: number, -- 상품 행 최소 높이
	_upgradeRowHeight: number, -- 업그레이드 행 최소 높이
	_buttonWidth: number, -- 행 오른쪽 버튼 너비
	_buttonHeight: number,
	_nameTextSize: number,
	_headerTextSize: number,
	_headerHeight: number, -- 구역 제목 줄 높이
	_descTextSize: number,
	_open: boolean, -- 패널이 열려 있는가
	_openAllowed: boolean, -- 열기 버튼을 보여도 되는가(진영을 고른 뒤)
	_busy: boolean, -- 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	_compact: boolean, -- 좁은 화면 배치(행을 세로로 쌓는다)
	_model: ViewModel?, -- 마지막으로 Render 한 값(열 때·요청 잠금이 바뀔 때 다시 그린다)
	_destroyed: boolean,
}

local ShopView = {}
ShopView.__index = ShopView

export type View = typeof(setmetatable({} :: ViewFields, ShopView))

local GUI_NAME = "Shop"

-- 글꼴. 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_BOLD = Enum.Font.GothamBold
local FONT_REGULAR = Enum.Font.Gotham

-- 스크롤 목록 맨 위의 '불러오는 중' 문구의 순서. 나머지 칸은 그릴 때마다 1 부터 차례로 매긴다(상품 → 괴수 업그레이드 순서).
local ORDER_LOADING = 0
-- 한 묶음(머리·행·정보 칸) 안의 순서
local ORDER_FIRST = 1
local ORDER_SECOND = 2
local ORDER_THIRD = 3

-- Instance 이름(= 행·제목의 키). 접두어 + 상품 ID / 괴수 ID 로 유일하게 만든다.
local KEY_ITEMS_HEADER = "Header_Items"
local KEY_UPGRADES_HEADER = "Header_Upgrades"
local KEY_ITEM_ROW = "Row_"
local KEY_GROUP = "Group_"
local KEY_UPGRADE_ROW = "UpgradeRow_"

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.Shop / Config.Ui.PointsHud 에 있다. 코드에는 수치를 두지 않는다)
----------------------------------------------------------------------

-- 반드시 있어야 하는 숫자 설정. 없으면 Config 실수이므로 빨리 드러낸다.
local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "ShopView: Config.Ui 의 " .. key .. " 는 숫자여야 한다")
	return value
end

-- { 가로, 세로 } 두 숫자
local function pairOf(ui: any, key: string): { number }
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"ShopView: Config.Ui 의 " .. key .. " 는 { 가로, 세로 } 여야 한다"
	)
	return { value[1], value[2] }
end

-- { r, g, b } (0~255) → Color3
local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"ShopView: Config.Ui.Shop." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 여부. D-097, 컨트롤러와 같은 식)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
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

-- 투명한 틀(레이아웃용 묶음)
local function newFrame(name: string): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	return frame
end

local function newLabel(name: string, font: Enum.Font, textSize: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = font
	label.TextSize = textSize
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = ""
	return label
end

-- 부모 너비를 채우고 높이는 글자(줄바꿈 포함)에 맞춰 자동으로 정하는 글자 칸
local function makeWrapping(label: TextLabel, order: number)
	label.LayoutOrder = order
	label.Size = UDim2.fromScale(1, 0)
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.TextWrapped = true
	label.TextYAlignment = Enum.TextYAlignment.Top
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

-- 행의 배치 방향을 현재 모드에 맞춘다. 바뀐 행만 고친다.
--   넓은 화면: 가로(정보 = 행 너비 - 버튼 - 간격, 버튼 = Config 크기). 좁은 화면: 세로(정보 = 행 너비, 버튼 = 행 너비 × Config 높이).
local function applyRowMode(self: View, row: RowView)
	local compact = self._compact
	if row.Compact == compact then
		return
	end
	row.Compact = compact
	row.Layout.FillDirection = if compact then Enum.FillDirection.Vertical else Enum.FillDirection.Horizontal
	row.Info.Size = if compact then UDim2.fromScale(1, 0) else UDim2.new(1, -(self._buttonWidth + self._padding), 0, 0)
	row.Button.Size = if compact
		then UDim2.new(1, 0, 0, self._buttonHeight)
		else UDim2.fromOffset(self._buttonWidth, self._buttonHeight)
end

local function setCompact(self: View, compact: boolean)
	if self._compact == compact then
		return
	end
	self._compact = compact
	for _, row in self._rows do
		applyRowMode(self, row)
	end
end

-- 막·열기 버튼 틀(Hud)의 크기, 패널 크기, 행 배치 모드를 화면에 맞춘다.
-- 패널: 너비 = Config 값과 (화면 너비 - 양쪽 여백) 중 작은 쪽, 높이 = (고정 영역 + 목록 높이)와 화면 높이 비율 한도 중 작은 쪽.
-- 내용이 한도보다 길면 안쪽 ScrollingFrame 이 스크롤된다. UIScale 이 모든 오프셋을 키우므로 화면 크기는 배율로 나눠서 "배율 적용 전 px" 로 맞춘다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	local viewport = self._gui.AbsoluteSize
	if viewport.X <= 0 or viewport.Y <= 0 or scale <= 0 then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). 크기가 정해지면 AbsoluteSize 변경 신호로 다시 온다.
	end
	-- 막(Backdrop)과 열기 버튼 틀(Hud)은 UIScale 로 같이 커지므로 1/배율 로 줄여서 정확히 화면 크기로 맞춘다.
	local inverse = 1 / scale
	self._backdrop.Size = UDim2.fromScale(inverse, inverse)
	self._hud.Size = UDim2.fromScale(inverse, inverse)

	local tabs = self._tabs
	local layout = ShopUiState.panelLayout(
		self._ui,
		if self._equipment then self._equipment.Compact else nil,
		viewport.X / scale,
		viewport.Y / scale,
		tabs ~= nil and tabs.Visible,
		self._message.Text ~= "",
		self._list.AbsoluteContentSize.Y / scale
	)
	local padding = layout.Padding
	local headerHeight = layout.HeaderHeight
	local messageTop = padding + headerHeight
	self._panel.Size = UDim2.fromOffset(layout.Width, layout.Height)
	self._header.Position = UDim2.fromOffset(padding, padding)
	self._header.Size = UDim2.new(1, -2 * padding, 0, headerHeight)
	self._closeButton.Size = UDim2.fromOffset(headerHeight, headerHeight)
	self._title.TextSize = if layout.Compact then self._equipment.Compact.TitleTextSize else self._ui.TitleTextSize
	local creditWidth = 0
	local creditsButton = self._creditsButton
	if creditsButton ~= nil and creditsButton.Visible then
		creditWidth = self._equipment.CreditsWidth + padding
		creditsButton.Position = UDim2.new(1, -(headerHeight + padding), 0.5, 0)
		creditsButton.Size = UDim2.fromOffset(self._equipment.CreditsWidth, headerHeight)
	end
	self._titleBlock.Size = UDim2.new(1, -(headerHeight + padding + creditWidth), 0, 0)
	self._message.Position = UDim2.fromOffset(padding, messageTop)
	self._message.Size = UDim2.new(1, -2 * padding, 0, layout.MessageHeight)
	self._message.Visible = layout.MessageHeight > 0
	self._scroll.Position = UDim2.fromOffset(padding, layout.ListTop)
	self._scroll.Size = UDim2.new(1, -2 * padding, 1, -(layout.ListTop + padding))
	if tabs ~= nil then
		tabs.Position = UDim2.fromOffset(padding, messageTop + layout.MessageHeight)
		tabs.Size = UDim2.new(1, -2 * padding, 0, layout.TabHeight)
		for _, button in self._tabButtons do
			button.Size = UDim2.fromOffset(self._equipment.TabWidth, layout.TabHeight)
		end
	end

	-- 정보 칸이 버튼 하나의 너비보다 좁아지면(= 글자가 한두 글자씩 줄바꿈될 만큼) 행을 세로로 쌓는다.
	-- 행 안쪽 너비 = 패널 너비 - 스크롤 양쪽 여백 - 행 양쪽 여백, 정보 칸 = 행 안쪽 너비 - 버튼 - 간격.
	local rowInner = layout.Width - 2 * padding - 2 * self._padding
	setCompact(self, rowInner - self._buttonWidth - padding < self._buttonWidth)
end

-- 플랫폼 배율을 다시 평가한다(블루투스 키보드 연결 등으로 바뀔 수 있다).
local function applyScale(self: View)
	local scale = computeScale(self._platform)
	if self._uiScale.Scale ~= scale then
		self._uiScale.Scale = scale
		relayout(self)
	end
end

----------------------------------------------------------------------
-- 행
----------------------------------------------------------------------

-- 행 하나를 만든다. onPress 는 활성 버튼을 눌렀을 때 호출된다(행의 상품·괴수 ID 를 담은 클로저).
-- 버튼의 Activated 연결은 버튼 Instance 가 갖는다: 행을 Destroy 하면 연결도 함께 끊긴다.
local function createRow(self: View, key: string, isItem: boolean, onPress: () -> (), onSelect: (() -> ())?): RowView
	local palette = self._palette
	local padding = self._padding

	local frame = Instance.new("Frame")
	frame.Name = key
	frame.BackgroundColor3 = palette.Row
	frame.BorderSizePixel = 0
	frame.Size = UDim2.new(1, 0, 0, if isItem then self._rowHeight else self._upgradeRowHeight) -- AutomaticSize.Y 에서는 최소 높이
	frame.AutomaticSize = Enum.AutomaticSize.Y
	addCorner(frame, self._cornerRadius)
	addPadding(frame, padding)

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, padding)
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Parent = frame

	-- 정보 칸: 이름 / 설명 / 작은 글자 줄(가로로 늘어선 두 칸)
	-- 상품 줄의 정보 칸은 눌러서 상세를 여는 버튼이다(D-396). 안쪽 글자는 입력을 받지 않고 이 버튼이 받는다. 업그레이드 줄은 그냥 틀이다.
	local info: GuiObject
	if isItem then
		local button = newTextButton("Info", FONT_REGULAR, self._descTextSize, palette.Row, palette.Text)
		button.BackgroundTransparency = 1
		button.AutoButtonColor = false
		button.Selectable = false
		info = button
	else
		info = newFrame("Info")
	end
	info.LayoutOrder = ORDER_FIRST
	info.AutomaticSize = Enum.AutomaticSize.Y
	info.Size = UDim2.fromScale(1, 0) -- 가로 크기는 applyRowMode 가 정한다
	local infoLayout = Instance.new("UIListLayout")
	infoLayout.SortOrder = Enum.SortOrder.LayoutOrder
	infoLayout.Parent = info

	local nameText = newLabel("NameText", FONT_BOLD, self._nameTextSize, palette.Text)
	makeWrapping(nameText, ORDER_FIRST)
	nameText.Parent = info

	local descText = newLabel("DescText", FONT_REGULAR, self._descTextSize, palette.TextDisabled)
	makeWrapping(descText, ORDER_SECOND)
	descText.Parent = info

	local meta = newFrame("Meta")
	meta.LayoutOrder = ORDER_THIRD
	meta.AutomaticSize = Enum.AutomaticSize.Y
	meta.Size = UDim2.fromScale(1, 0)
	local metaLayout = Instance.new("UIListLayout")
	metaLayout.SortOrder = Enum.SortOrder.LayoutOrder
	metaLayout.FillDirection = Enum.FillDirection.Horizontal
	metaLayout.Padding = UDim.new(0, padding)
	metaLayout.Parent = meta

	-- 작은 글자 두 칸은 글자 폭만큼 자란다(한 줄)
	local colorA = if isItem then palette.Price else palette.Text
	local colorB = if isItem then palette.TextDisabled else palette.Price
	local metaA = newLabel("MetaA", FONT_REGULAR, self._descTextSize, colorA)
	local metaB = newLabel("MetaB", FONT_REGULAR, self._descTextSize, colorB)
	for order, label in { metaA, metaB } do
		label.LayoutOrder = order
		label.Size = UDim2.fromOffset(0, 0)
		label.AutomaticSize = Enum.AutomaticSize.XY
		label.Parent = meta
	end
	local hint: TextLabel? = nil
	if isItem then
		hint = ItemDetailView.newHint(self._config, "DetailHint")
		hint.LayoutOrder = ORDER_THIRD
		hint.Parent = meta
	end
	meta.Parent = info
	info.Parent = frame

	local button =
		newTextButton("Button", FONT_BOLD, numberOf(self._ui, "ButtonTextSize"), palette.Button, palette.Text)
	button.LayoutOrder = ORDER_SECOND
	button.Size = UDim2.fromOffset(self._buttonWidth, self._buttonHeight) -- 배치 방향은 applyRowMode 가 정한다
	addCorner(button, self._cornerRadius)
	button.Parent = frame

	local row: RowView = {
		Frame = frame,
		Layout = layout,
		Info = info,
		NameText = nameText,
		DescText = descText,
		Meta = meta,
		MetaA = metaA,
		MetaB = metaB,
		Hint = hint,
		Button = button,
		Press = onPress,
		Active = false,
		Compact = not self._compact, -- 아래 applyRowMode 가 처음 한 번 모든 크기를 정하게 한다
	}
	button.Activated:Connect(function()
		-- 비활성(포인트 부족·보유 중·잠김·요청 중)이면 아무 일도 없다. 서버가 어차피 다시 검증하므로 이 검사는 편의다.
		if row.Active and not self._destroyed then
			onPress()
		end
	end)
	if onSelect ~= nil then
		-- 정보 칸을 누르면 상세 페이지가 열린다(비활성 상품도 열린다: 사기 전에 보는 것이 목적이다)
		(info :: any).Activated:Connect(function()
			if not self._destroyed then
				onSelect()
			end
		end)
	end
	frame.Parent = self._scroll
	applyRowMode(self, row)
	return row
end

-- 상품 줄의 행동 버튼(구매·소환·장착)을 상세 페이지에 비춘다: 글자·활성·누르면 하는 일이 줄 버튼과 같다.
local function actionOf(self: View, key: string): ItemDetailView.Action?
	local row = self._rows[key]
	if row == nil then
		return nil
	end
	return {
		Text = row.Button.Text,
		Enabled = row.Active,
		Press = function()
			if row.Active and not self._destroyed then
				row.Press()
			end
		end,
	}
end

-- 상품 줄을 눌렀다: 그 상품의 상세 페이지를 연다(종류는 ViewModel 행의 카탈로그 Kind).
local function showDetail(self: View, itemId: string)
	local kind: string? = nil
	local model = self._model
	local entries = if model ~= nil then model.Items else {}
	for _, entry in entries do
		if entry.ItemId == itemId then
			kind = entry.Kind
			break
		end
	end
	self._detail:Show(kind, itemId, actionOf(self, KEY_ITEM_ROW .. itemId))
end

-- 목록이 다시 그려졌다: 열려 있는 상세 페이지의 행동 버튼을 줄 버튼과 맞추고, 그 상품이 사라졌으면 닫는다.
local function refreshDetail(self: View)
	local id = self._detail:SelectedId()
	if id == nil then
		return
	end
	local key = KEY_ITEM_ROW .. id
	if self._rows[key] == nil then
		self._detail:Hide()
	else
		self._detail:SetAction(actionOf(self, key))
	end
end

-- 행 오른쪽 버튼의 글자·색·잠금을 맞춘다. 요청 중에는 눌러도 되는 버튼도 잠근다(중복 클릭 방지).
local function applyRowButton(self: View, row: RowView, text: string, enabled: boolean)
	local palette = self._palette
	local active = enabled and not self._busy
	row.Active = active
	setText(row.Button, text)
	setColor(row.Button, if active then palette.Button else palette.ButtonDisabled)
	local textColor = if active then palette.Text else palette.TextDisabled
	if row.Button.TextColor3 ~= textColor then
		row.Button.TextColor3 = textColor
	end
	if row.Button.AutoButtonColor ~= active then
		row.Button.AutoButtonColor = active -- 누를 수 없는 버튼은 마우스를 올려도 반응하지 않는다
	end
end

-- 작은 글자 두 칸의 글자를 맞춘다. 글자가 없는 칸은 숨기고, 둘 다 없으면 줄 전체를 숨긴다(빈 줄이 높이를 차지하지 않게).
local function setMeta(row: RowView, textA: string, textB: string)
	setText(row.MetaA, textA)
	setVisible(row.MetaA, textA ~= "")
	setText(row.MetaB, textB)
	setVisible(row.MetaB, textB ~= "")
	setVisible(row.Meta, textA ~= "" or textB ~= "")
end

-- '장착'(군 소총 바꿔 끼우기, Equipment.SelectRifle)은 장비 소총(장비 단계가 있는 항목)만 한다. 같은 '총' 탭의 다른 군 무기(휴대용 로켓 발사기 D-398)는 구매하면 별도 슬롯으로 자동 지급되어 장착 버튼이 없다.
local function canEquip(item: ItemRow): boolean
	return item.EquipmentGroup == "Rifle"
		and item.Kind == "Weapon"
		and item.State == "Owned"
		and item.EquipmentTier ~= nil
end

local function applyItemRow(self: View, row: RowView, item: ItemRow)
	setText(row.NameText, item.Name)
	setText(row.DescText, item.Desc)
	setVisible(row.DescText, item.Desc ~= "")
	local meta = if item.TierText and item.PriceText ~= ""
		then item.TierText .. " · " .. item.PriceText
		else item.TierText or item.PriceText
	setMeta(row, meta, item.HintText)
	local equip = canEquip(item)
	applyRowButton(
		self,
		row,
		if equip then self._equipment.EquipRifle else item.ButtonText,
		equip or item.ButtonEnabled
	)
end

local function applyUpgradeRow(self: View, row: RowView, upgrade: UpgradeRow)
	setText(row.NameText, upgrade.Name)
	setText(row.DescText, upgrade.Desc)
	setVisible(row.DescText, upgrade.Desc ~= "")
	setMeta(row, upgrade.LevelText, upgrade.CostText)
	applyRowButton(self, row, upgrade.ButtonText, upgrade.ButtonEnabled)
end

-- 구역 제목(group = false) 또는 괴수 이름(group = true) 글자 칸을 얻는다(없으면 만든다).
local function ensureLabel(self: View, key: string, group: boolean): TextLabel
	local existing = self._labels[key]
	if existing ~= nil then
		return existing
	end
	local label: TextLabel
	if group then
		label = newLabel(key, FONT_BOLD, self._nameTextSize, self._palette.Text)
		makeWrapping(label, ORDER_FIRST)
	else
		label = newLabel(key, FONT_BOLD, self._headerTextSize, self._palette.Text)
		label.Size = UDim2.new(1, 0, 0, self._headerHeight)
		label.TextTruncate = Enum.TextTruncate.AtEnd
	end
	label.Parent = self._scroll
	self._labels[key] = label
	return label
end

-- ViewModel 대로 목록(불러오는 중 문구·구역 제목·행들)을 맞춘다: 없으면 만들고, 순서·내용을 갱신하고, 사라진 것은 지운다.
-- LayoutOrder 는 그리는 순서대로 1 부터 매긴다(상품 → 괴수 업그레이드). 키는 Instance 이름과 같다.
local function syncTabs(self: View, model: ViewModel)
	local equipment = self._equipment
	if equipment == nil then
		return
	end
	local order, seen = {}, {}
	if model.Tabs ~= nil then
		order = model.Tabs
		for _, group in order do
			seen[group] = true
		end
	else
		for _, item in model.Items do
			local group = item.EquipmentGroup
			if group ~= nil and not seen[group] then
				table.insert(order, group)
				seen[group] = true
			end
		end
	end
	seen.Credits = #EquipmentCredits > 0
	local creditButton = self._creditsButton
	if creditButton ~= nil then
		creditButton.Visible = seen.Credits
	end
	local visible = #order > 0
	if self._group == nil or not seen[self._group] then
		self._group = order[1]
	end
	if visible and self._tabs == nil then
		local tabs = Instance.new("ScrollingFrame")
		tabs.Name = "EquipmentTabs"
		tabs.BackgroundTransparency = 1
		tabs.BorderSizePixel = 0
		tabs.CanvasSize = UDim2.fromOffset(0, 0)
		tabs.AutomaticCanvasSize = Enum.AutomaticSize.X
		tabs.ScrollingDirection = Enum.ScrollingDirection.X
		tabs.ScrollBarThickness = self._scroll.ScrollBarThickness
		tabs.Parent = self._panel
		local layout = Instance.new("UIListLayout")
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.Padding = UDim.new(0, self._padding)
		layout.Parent = tabs
		self._tabs = tabs
	end
	local tabs = self._tabs
	if tabs == nil then
		relayout(self)
		return
	end
	tabs.Visible = visible
	for group, button in self._tabButtons do
		button.Visible = seen[group] == true
	end
	for index, group in order do
		local button = self._tabButtons[group]
		if button == nil then
			button = newTextButton(group, FONT_BOLD, self._descTextSize, self._palette.Button, self._palette.Text)
			button.Text = equipment.Labels[group] or equipment.SupportLabel
			button.TextWrapped = true
			button.Size = UDim2.fromOffset(equipment.TabWidth, self._buttonHeight)
			addCorner(button, self._cornerRadius)
			button.Parent = tabs
			self._tabButtons[group] = button
			button.Activated:Connect(function()
				self:SelectGroup(group)
			end)
		end
		button.LayoutOrder = index
		button.BackgroundColor3 = if group == self._group then self._palette.Button else self._palette.Row
	end
	relayout(self)
end

local function syncContent(self: View, model: ViewModel)
	syncTabs(self, model)
	local tier: number? = nil
	local seen: { [string]: boolean } = {}
	local order = 0
	-- 순서를 매기고 "이번에 그렸다" 표시를 한다
	local function place(target: GuiObject)
		order += 1
		if target.LayoutOrder ~= order then
			target.LayoutOrder = order
		end
		seen[target.Name] = true
	end

	setText(self._loading, model.LoadingText)
	local credits = self._group == "Credits"
	setVisible(self._loading, model.Loading and not credits)
	if credits then
		for index, credit in EquipmentCredits do
			local label = ensureLabel(self, "EquipmentCredit_" .. index, true)
			setText(label, credit)
			place(label)
		end
	end

	if self._group == nil and #model.Items > 0 then
		local header = ensureLabel(self, KEY_ITEMS_HEADER, false)
		setText(header, model.ItemsHeader)
		place(header)
	end
	local modsHeading = false
	for _, item in ShopUiState.rowsForGroup(model.Items, self._group) do
		if item.Kind == "Mod" and self._group == "CivilVehicle" and not modsHeading then
			local heading = ensureLabel(self, "EquipmentMods", false)
			setText(heading, self._equipment.ModsLabel)
			place(heading)
			modsHeading = true
		end
		if item.EquipmentTier ~= nil and tier ~= item.EquipmentTier then
			tier = item.EquipmentTier
			local heading = ensureLabel(self, "EquipmentStage_" .. tostring(tier), false)
			setText(heading, string.format(self._equipment.StageLabel, tier))
			place(heading)
		end
		local key = KEY_ITEM_ROW .. item.ItemId
		local row = self._rows[key]
		if row == nil then
			local itemId = item.ItemId
			row = createRow(self, key, true, function()
				local selected = if self._model then self._model.Items else {}
				for _, entry in selected do
					if entry.ItemId == itemId then
						self.PurchaseRequested:Fire(itemId, canEquip(entry), entry.Summon)
						return
					end
				end
			end, function()
				showDetail(self, itemId)
			end)
			if item.Preview then
				local preview =
					newTextButton("Preview", FONT_BOLD, self._descTextSize, self._palette.Button, self._palette.Text)
				preview.Text = self._equipment.Preview
				preview.LayoutOrder = ORDER_THIRD + 1
				preview.Size = UDim2.fromOffset(self._buttonWidth, self._buttonHeight)
				addCorner(preview, self._cornerRadius)
				preview.Parent = row.Info
				preview.Activated:Connect(function()
					self.PreviewRequested:Fire(itemId)
				end)
			end
			self._rows[key] = row
		end
		applyItemRow(self, row, item)
		place(row.Frame)
	end

	if self._group == nil and model.ShowUpgrades and #model.UpgradeGroups > 0 then
		local header = ensureLabel(self, KEY_UPGRADES_HEADER, false)
		setText(header, model.UpgradesHeader)
		place(header)
		for _, group in model.UpgradeGroups do
			local groupLabel = ensureLabel(self, KEY_GROUP .. group.MonsterId, true)
			setText(groupLabel, group.Name)
			-- 아직 해금하지 않은 괴수의 이름은 흐리게(그 괴수의 강화 버튼은 '잠김')
			local color = if group.Owned then self._palette.Text else self._palette.TextDisabled
			if groupLabel.TextColor3 ~= color then
				groupLabel.TextColor3 = color
			end
			place(groupLabel)
			for _, upgrade in group.Rows do
				local key = KEY_UPGRADE_ROW .. upgrade.MonsterId .. "_" .. upgrade.UpgradeId
				local row = self._rows[key]
				if row == nil then
					local monsterId = upgrade.MonsterId
					local upgradeId = upgrade.UpgradeId
					row = createRow(self, key, false, function()
						self.UpgradeRequested:Fire(monsterId, upgradeId)
					end, nil)
					self._rows[key] = row
				end
				applyUpgradeRow(self, row, upgrade)
				place(row.Frame)
			end
		end
	end

	-- 이번에 그리지 않은 것(진영이 바뀌어 사라진 상품 등)은 지운다
	for key, row in self._rows do
		if not seen[key] then
			row.Frame:Destroy()
			self._rows[key] = nil
		end
	end
	for key, label in self._labels do
		if not seen[key] then
			label:Destroy()
			self._labels[key] = nil
		end
	end
	refreshDetail(self)
end

-- 열기 버튼은 진영을 고른 뒤(허용)이고 패널이 닫혀 있을 때만 보인다.
local function updateOpenButton(self: View)
	setVisible(self._openButton, self._openAllowed and not self._open)
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 패널·열기 버튼이 숨겨져 있고, 대기(yield)하지 않는다.
function ShopView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Ui.Shop
	local hudUi: any = config.Ui.PointsHud
	local platform: any = config.Platform
	assert(type(ui) == "table", "ShopView: Config.Ui.Shop 이 없다")
	assert(type(hudUi) == "table", "ShopView: Config.Ui.PointsHud 가 없다")
	assert(type(platform) == "table", "ShopView: Config.Platform 이 없다")

	local palette: Palette = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
		Price = colorOf(ui, "PriceColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")
	local buyButton = pairOf(ui, "BuyButtonSize")
	local openSize = pairOf(ui, "OpenButtonSize")
	local titleTextSize = numberOf(ui, "TitleTextSize")
	local headerTextSize = numberOf(ui, "HeaderTextSize")
	local nameTextSize = numberOf(ui, "NameTextSize")
	local descTextSize = numberOf(ui, "DescTextSize")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")
	local messageHeight = numberOf(ui, "MessageHeight")
	-- 머리 줄 높이: 제목 칸과 버튼 중 큰 쪽(닫기 버튼은 구매 버튼과 같은 높이의 정사각형이라서 터치하기 충분하다)
	local headerRowHeight = math.max(numberOf(ui, "TitleHeight"), buyButton[2])
	local closeWidth = buyButton[2]
	-- 열기 버튼 위치: 포인트 알약(Ui/PointsHudView) 바로 아래. 알약과 같은 Config.Ui.PointsHud 값으로 계산한다.
	local hudMargin = numberOf(hudUi, "Margin")
	local hudAnchorY = numberOf(hudUi, "AnchorY")
	local stack = MapLoadingState.coreStack(config.Ui) -- 12단계: 왼쪽 열의 칸 위치(포인트 알약·상점·클랜·설정)

	local janitor = Janitor.new()

	-- ScreenGui: 캐릭터가 다시 태어나도 남아 있어야 하므로 ResetOnSpawn=false.
	-- ScreenInsets=CoreUISafeInsets: 기기 노치·둥근 모서리와 Roblox 상단 바를 피한 안전 영역 안쪽에만 그린다(모바일 대응).
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = computeScale(platform)
	uiScale.Parent = gui

	-- 패널: 어두운 막 위에 가운데 정렬. 막은 버튼이라서
	--  (1) 막 뒤의 3D 화면으로 클릭·터치가 새지 않게 입력을 먹고, (2) 패널 바깥을 누르면 닫는다.
	local backdrop = newTextButton("Backdrop", FONT_REGULAR, descTextSize, Color3.new(0, 0, 0), palette.Text)
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false -- 게임패드 선택 대상에서 제외(패널 안의 버튼이 먼저 선택되게)
	backdrop.BackgroundTransparency = numberOf(ui, "BackdropTransparency")
	backdrop.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	backdrop.Visible = false
	backdrop.Parent = gui

	-- 패널과 스크롤 영역도 입력을 먹는다(Active): 패널 안쪽의 빈 곳을 눌러도 막으로 전달되어 닫히지 않게.
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(numberOf(ui, "PanelWidth"), 0) -- 실제 크기는 relayout 이 정한다
	panel.BackgroundColor3 = palette.Panel
	panel.BorderSizePixel = 0
	panel.Active = true
	addCorner(panel, cornerRadius)
	panel.Parent = backdrop

	-- 머리 줄: 제목 + 포인트(왼쪽, 세로로 쌓고 가운데 정렬) / 닫기 버튼(오른쪽)
	local header = newFrame("Header")
	header.Position = UDim2.fromOffset(padding, padding)
	header.Size = UDim2.new(1, -2 * padding, 0, headerRowHeight)
	header.Parent = panel

	local titleBlock = newFrame("TitleBlock")
	titleBlock.AnchorPoint = Vector2.new(0, 0.5)
	titleBlock.Position = UDim2.fromScale(0, 0.5)
	titleBlock.Size = UDim2.new(1, -(closeWidth + padding), 0, 0)
	titleBlock.AutomaticSize = Enum.AutomaticSize.Y
	titleBlock.Parent = header
	local titleLayout = Instance.new("UIListLayout")
	titleLayout.SortOrder = Enum.SortOrder.LayoutOrder
	titleLayout.Parent = titleBlock

	local title = newLabel("Title", FONT_BOLD, titleTextSize, palette.Text)
	title.LayoutOrder = ORDER_FIRST
	title.Size = UDim2.fromScale(1, 0)
	title.AutomaticSize = Enum.AutomaticSize.Y
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Parent = titleBlock

	local points = newLabel("PointsText", FONT_BOLD, descTextSize, palette.Price)
	points.LayoutOrder = ORDER_SECOND
	points.Size = UDim2.fromScale(1, 0)
	points.AutomaticSize = Enum.AutomaticSize.Y
	points.TextTruncate = Enum.TextTruncate.AtEnd
	points.Parent = titleBlock

	local closeButton = newTextButton("CloseButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.AnchorPoint = Vector2.new(1, 0.5)
	closeButton.Position = UDim2.fromScale(1, 0.5)
	closeButton.Size = UDim2.fromOffset(closeWidth, headerRowHeight)
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = header

	local creditsButton: TextButton? = nil
	if config.Equipment ~= nil and #EquipmentCredits > 0 then
		local button = newTextButton("CreditsButton", FONT_BOLD, descTextSize, palette.Button, palette.Text)
		button.Text = config.Equipment.CreditsLabel
		button.AnchorPoint = Vector2.new(1, 0.5)
		button.TextWrapped = true
		addCorner(button, cornerRadius)
		button.Parent = header
		creditsButton = button
	end

	-- 결과 메시지 한 줄(머리 바로 아래, 스크롤하지 않는다)
	local message = newLabel("Message", FONT_REGULAR, descTextSize, palette.Text)
	message.Position = UDim2.fromOffset(padding, padding + headerRowHeight)
	message.Size = UDim2.new(1, -2 * padding, 0, messageHeight)
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = panel

	-- 스크롤 영역: 머리·메시지 아래부터 패널 아래 여백까지. 패널 높이가 정해지면 크기가 따라온다(세로는 패널 높이 - 고정 영역).
	local scrollTop = padding + headerRowHeight + messageHeight
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.Position = UDim2.fromOffset(padding, scrollTop)
	scroll.Size = UDim2.new(1, -2 * padding, 1, -(scrollTop + padding))
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = panel

	-- 상세 페이지(D-396): 상품 줄의 정보 칸을 누르면 이 목록 칸을 같은 자리·같은 크기로 대신 차지한다(창의 다른 부분은 그대로).
	local detail = ItemDetailView.new({ Slot = scroll, Config = config })
	janitor:Add(detail)

	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, padding)
	list.Parent = scroll

	local loading = newLabel("Loading", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeWrapping(loading, ORDER_LOADING)
	loading.Visible = false
	loading.Parent = scroll

	-- 열기 버튼 틀(Hud): 화면 크기에 정확히 맞춘 투명한 틀. 입력을 막지 않는다(Active=false, 투명).
	-- 막(Backdrop) 다음에 만들어서 막 위에 그려진다. 크기는 배율 보정이 필요해서 relayout 이 정한다.
	local hud = newFrame("Hud")
	hud.Active = false
	hud.Size = UDim2.fromScale(1, 1)
	hud.Parent = gui

	-- 왼쪽 가운데 '상점' 열기 버튼: 포인트 알약 바로 아래(알약과 같은 왼쪽 여백·세로 기준). 진영을 고른 뒤 패널이 닫혀 있을 때만 보인다.
	local openButton = newTextButton("OpenButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	openButton.AnchorPoint = Vector2.new(0, 0)
	openButton.Position = UDim2.new(0, hudMargin, hudAnchorY, stack.Shop - hudAnchorY * (stack.Height + stack.Margin))
	openButton.Size = UDim2.fromOffset(openSize[1], openSize[2])
	openButton.Visible = false
	addCorner(openButton, cornerRadius)
	openButton.Parent = hud

	local self: View = setmetatable({
		PreviewRequested = Signal.new(),
		PurchaseRequested = Signal.new(),
		UpgradeRequested = Signal.new(),
		OpenRequested = Signal.new(),
		CloseRequested = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_header = header,
		_titleBlock = titleBlock,
		_title = title,
		_points = points,
		_closeButton = closeButton,
		_creditsButton = creditsButton,
		_message = message,
		_scroll = scroll,
		_detail = detail,
		_list = list,
		_loading = loading,
		_hud = hud,
		_openButton = openButton,
		_rows = {},
		_labels = {},
		_config = config,
		_ui = ui,
		_platform = platform,
		_palette = palette,
		_cornerRadius = cornerRadius,
		_padding = padding,
		_equipment = config.Equipment,
		_tabButtons = {},
		_rowHeight = numberOf(ui, "RowHeight"),
		_upgradeRowHeight = numberOf(ui, "UpgradeRowHeight"),
		_buttonWidth = buyButton[1],
		_buttonHeight = buyButton[2],
		_nameTextSize = nameTextSize,
		_headerTextSize = headerTextSize,
		_headerHeight = numberOf(ui, "HeaderHeight"),
		_descTextSize = descTextSize,
		_open = false,
		_openAllowed = false,
		_busy = false,
		_compact = false,
		_model = nil,
		_destroyed = false,
	}, ShopView)

	janitor:Add(openButton.Activated:Connect(function()
		self.OpenRequested:Fire()
	end))
	janitor:Add(closeButton.Activated:Connect(function()
		self.CloseRequested:Fire()
	end))
	if creditsButton ~= nil then
		janitor:Add(creditsButton.Activated:Connect(function()
			self:SelectGroup("Credits")
		end))
	end
	janitor:Add(backdrop.Activated:Connect(function()
		-- 패널 바깥(막)을 누르면 닫는다. 패널과 스크롤 영역은 Active 라서 안쪽을 눌러도 여기로 오지 않는다.
		self.CloseRequested:Fire()
	end))
	-- 화면 크기나 목록 높이가 바뀌면 패널 크기를 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))
	janitor:Add(list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
		relayout(self)
	end))

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	local previous = options.Parent:FindFirstChild(GUI_NAME)
	if previous ~= nil then
		previous:Destroy()
	end
	gui.Parent = options.Parent
	relayout(self)
	return self
end

-- ViewModel 대로 화면을 갱신한다. 여러 번 불러도 안전하고(바뀐 값만 반영), 매번 Instance 를 새로 만들지 않는다.
-- 제목·포인트·열기 버튼 글자는 항상 갱신하고, 목록(행)은 패널이 열려 있을 때만 그린다(열 때 SetOpen 이 마지막 ViewModel 로 그린다).
function ShopView.Render(self: View, viewModel: ViewModel)
	if self._destroyed then
		return
	end
	self._model = viewModel
	applyScale(self)

	setText(self._title, viewModel.Title)
	setText(self._points, viewModel.PointsText)
	setText(self._closeButton, viewModel.CloseText)
	setText(self._openButton, viewModel.OpenButtonText)
	if self._open then
		syncContent(self, viewModel)
	end
end

-- 구매·업그레이드 결과 한 줄(패널 머리 아래). 빈 문자열이면 비운다. 언제 지울지는 호출한 쪽이 정한다.
function ShopView.SetPreview(self: View, id: string, source: Model)
	local row = self._rows[KEY_ITEM_ROW .. id]
	if not self._open or row == nil then
		return
	end
	if self._preview then
		self._preview:Destroy()
	end
	local frame = Instance.new("ViewportFrame")
	frame.Name = "EquipmentAppearance"
	frame.Size = UDim2.new(1, 0, 0, self._equipment.PreviewHeight)
	frame.LayoutOrder = ORDER_THIRD + 2
	frame.BackgroundColor3 = self._palette.Panel
	local model = source:Clone()
	for _, item in model:GetDescendants() do
		if item:IsA("BillboardGui") or item:IsA("ProximityPrompt") then
			item:Destroy()
		end
	end
	model.Parent = frame
	local center, size = model:GetBoundingBox()
	local camera = Instance.new("Camera")
	local offset = Vector3.new(table.unpack(self._equipment.PreviewCamera)) * math.max(size.X, size.Y, size.Z)
	camera.CFrame = CFrame.lookAt(center.Position + offset, center.Position)
	camera.Parent = frame
	frame.CurrentCamera = camera
	frame.Parent = row.Info
	self._preview = frame
	self:SetMessage(if source:GetAttribute("IsPlaceholder") then self._equipment.PreviewUnavailable else "")
end

function ShopView.SetMessage(self: View, text: string)
	if self._destroyed then
		return
	end
	setText(self._message, text)
	relayout(self)
end

function ShopView.SelectGroup(self: View, group: string)
	if self._destroyed or self._group == group then
		return
	end
	if self._preview then
		self._preview:Destroy()
		self._preview = nil
	end
	self._detail:Hide() -- 다른 탭으로 가면 상세 페이지를 닫는다
	self._group = group
	self._scroll.CanvasPosition = Vector2.zero
	if self._open and self._model then
		syncContent(self, self._model)
	end
end

-- 요청이 서버 응답을 기다리는 동안 모든 행 버튼을 잠근다(중복 클릭 방지). 푸는 것도 같은 함수.
function ShopView.SetBusy(self: View, busy: boolean)
	if self._destroyed or self._busy == busy then
		return
	end
	self._busy = busy
	local model = self._model
	if self._open and model ~= nil then
		syncContent(self, model)
	end
end

-- 패널(막 포함)을 열거나 닫는다. 열 때 마지막 ViewModel 로 목록을 그린다. 패널이 열려 있는 동안 열기 버튼은 숨겨진다.
function ShopView.SetOpen(self: View, open: boolean)
	if self._destroyed or self._open == open then
		return
	end
	self._open = open
	if not open then
		self._detail:Hide() -- 창을 닫으면 상세 페이지도 닫는다(다시 열면 목록부터)
	end
	self._gui.DisplayOrder = numberOf(self._ui, if open then "ModalDisplayOrder" else "DisplayOrder")
	if not open and self._preview then
		self._preview:Destroy()
		self._preview = nil
	end
	setVisible(self._backdrop, open)
	updateOpenButton(self)
	local model = self._model
	if open and model ~= nil then
		syncContent(self, model)
	end
end

-- 열기 버튼을 보여도 되는가(진영을 고르기 전에는 숨긴다: 그때는 진영 선택 화면이 화면을 덮고 상점에는 살 것이 없다).
function ShopView.SetOpenButtonVisible(self: View, visible: boolean)
	if self._destroyed then
		return
	end
	self._openAllowed = visible
	updateOpenButton(self)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function ShopView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._model = nil
	self.PreviewRequested:DisconnectAll()
	self.PurchaseRequested:DisconnectAll()
	self.UpgradeRequested:DisconnectAll()
	self.OpenRequested:DisconnectAll()
	self.CloseRequested:DisconnectAll()
	self._janitor:Cleanup()
	table.clear(self._rows)
	table.clear(self._labels)
end

return ShopView
