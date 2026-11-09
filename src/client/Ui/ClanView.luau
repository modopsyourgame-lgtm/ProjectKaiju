--!strict
-- [Roblox · 클라이언트] 클랜 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) ClanUiState.ViewModel 대로 그린다.
-- 판단은 하지 않는다: 무엇을 보여 줄지는 Logic/ClanUiState.compute 가, 서버에 요청을 보내는 일은 컨트롤러(ClanController)가 한다.
-- 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·좁은 화면 배치 적용만 맡는다.
-- 계약: docs/stages/stage-2b.md §3.8. 최종 배치 점검은 12단계(모바일).
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "Clan"  (ResetOnSpawn=false, 안전 영역 안쪽, DisplayOrder = Config.Ui.Clan.DisplayOrder)
--     UIScale          Config.Platform.Mobile/Pc.UiScale
--     Backdrop         열렸을 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 바깥을 누르면 닫는다)
--       Panel          가운데 패널(너비 = Config 값과 화면 너비 중 작은 쪽, 높이 = 내용과 화면 높이 비율 한도 중 작은 쪽)
--         Header       제목(왼쪽) / 닫기 버튼(오른쪽). 스크롤하지 않는다
--         Tabs         진영 탭(Tab_<진영>). 현재 진영은 외곽선(UIStroke) + 작은 표시(Marker), 선택된 탭은 배경색
--         Message      요청 결과 한 줄. 스크롤하지 않는다
--         Scroll       상태 문구 / 멤버 구역(Member) / 이름으로 가입(Join) / 클랜 만들기(Create) / 이 서버의 클랜 목록(List) / 무전 하위 채널(Channels)
--   ScreenGui "ClanOpen"  (열기 버튼 전용, ResetOnSpawn=false, 안전 영역 안쪽, DisplayOrder = Config.Ui.Clan.OpenButtonDisplayOrder)
--     UIScale          위와 같은 배율
--     Hud              화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       OpenButton     왼쪽 가운데 '클랜' 열기 버튼. 2a 상점 열기 버튼 바로 아래(Config.Ui.Clan 머리말의 식)
-- 열기 버튼을 별도 ScreenGui 로 나눈 이유: 상점 모달(DisplayOrder 45)과 클랜 모달(46) 사이에 클랜 열기 버튼이 끼어
-- 상점 막 위로 뚫고 나오지 않게(열기 버튼은 상점보다 낮은 44, 패널·막은 상점보다 높은 46). 어느 쪽 모달이 열려도 다른 쪽 열기 버튼은 막에 가려진다.
--
-- 구역(Section)은 한 번 만들어 두고 ViewModel 의 Visible 값으로 보였다 숨겼다 한다(이름 입력 칸의 글자가 모드가 바뀌어도 남도록).
-- 목록 행(클랜 목록·채널)은 키(클랜 ID·채널 ID)로 재사용하고 사라진 행만 지운다. 목록은 열려 있는 동안에만 그린다.
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 비활성 버튼은 누르면 아무 일도 없다(표시일 뿐, 판정은 서버).
-- 이름 입력 칸(TextBox)의 글자는 InputChanged(kind, text) 로 컨트롤러에 알리기만 한다(서버로 보내지 않는다). 서버로는 버튼을 눌렀을 때만 간다.
-- 좁은 화면(정보·입력 칸이 버튼 너비보다 좁아지는 휴대폰 세로)에서는 행을 세로로 쌓는다(ShopView 와 같은 규칙).
-- Hud 틀을 두는 이유(UIScale 의 위치 배율 해석과 무관하게 맞추려고 1/배율 로 줄인 틀 안에 둔다)는 Ui/FactionSelectView 머리말과 같다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ClanUiState = require(Shared:WaitForChild("Logic"):WaitForChild("ClanUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = ClanUiState.ViewModel
type Tab = ClanUiState.Tab
type Panel = ClanUiState.Panel

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.Clan / Ui.PointsHud / Ui.Shop / Strings / Platform 을 읽는다
}

type Palette = {
	Panel: Color3,
	Row: Color3,
	Tab: Color3,
	TabSelected: Color3,
	TabOutline: Color3,
	Button: Color3,
	ButtonDanger: Color3,
	ButtonDisabled: Color3,
	Input: Color3,
	Text: Color3,
	TextDisabled: Color3,
	Owner: Color3,
}

-- 행 하나: Frame > [Main(정보·입력·버튼) + Button]. 넓은 화면은 가로, 좁은 화면은 세로로 쌓는다.
type RowView = {
	Frame: Frame,
	Layout: UIListLayout,
	Main: GuiObject,
	MainKind: string, -- "Info"(이름·설명, 높이 자동) | "Input"(이름 입력 칸) | "Button"(고정 크기 버튼)
	Button: TextButton,
	DangerStyle: boolean, -- 활성일 때 위험(탈퇴·삭제) 색을 쓴다
	NameText: TextLabel?, -- Info 일 때
	DetailText: TextLabel?, -- Info 일 때
	Active: boolean, -- Button 을 지금 눌러도 되는가(요청 중이면 잠긴다)
	MainActive: boolean, -- Main 이 버튼일 때(MainKind == "Button") 그 버튼을 지금 눌러도 되는가
	Compact: boolean, -- 지금의 배치 방향(true = 세로)
}

type TabView = { Button: TextButton, Marker: TextLabel, Outline: UIStroke }

-- 입력 칸 종류(ClanUiState.Args 의 CreateInput / JoinInput / ChannelInput 에 대응)
local KIND_CREATE = "Create"
local KIND_JOIN = "Join"
local KIND_CHANNEL = "Channel"

type ViewFields = {
	-- 공개 시그널(핸들러는 Signal 이 task.spawn 으로 실행하므로 핸들러에서 대기해도 된다)
	OpenRequested: Signal.Signal, -- () '클랜' 열기 버튼
	CloseRequested: Signal.Signal, -- () 닫기 버튼이나 패널 바깥(막)
	TabSelected: Signal.Signal, -- (faction: string)
	CreateRequested: Signal.Signal, -- (name: string) 활성 '만들기' 버튼(입력 칸의 현재 글자)
	JoinByNameRequested: Signal.Signal, -- (name: string)
	JoinRequested: Signal.Signal, -- (clanId: string) 목록의 가입 버튼
	LeaveRequested: Signal.Signal, -- ()
	DeleteRequested: Signal.Signal, -- () 삭제 버튼(첫 누름 = 확인 단계 진입, 두 번째 누름 = 확정은 컨트롤러가 가린다)
	AddChannelRequested: Signal.Signal, -- (name: string)
	RemoveChannelRequested: Signal.Signal, -- (channelId: string)
	InputChanged: Signal.Signal, -- (kind: "Create" | "Join" | "Channel", text: string) 입력 칸의 글자가 바뀜(서버로 보내지 않는다)

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hudGui: ScreenGui, -- 열기 버튼 전용 ScreenGui(상점 모달보다 낮은 DisplayOrder)
	_hudUiScale: UIScale,
	_backdrop: TextButton,
	_panel: Frame,
	_title: TextLabel,
	_closeButton: TextButton,
	_tabsFrame: Frame,
	_tabs: { [string]: TabView },
	_message: TextLabel,
	_scroll: ScrollingFrame,
	_list: UIListLayout,
	_status: TextLabel,
	-- 멤버 구역
	_memberSection: Frame,
	_clanName: TextLabel,
	_roleText: TextLabel,
	_memberText: TextLabel,
	_leaveRow: RowView, -- Main = 탈퇴 버튼, Button = 삭제 버튼
	-- 이름으로 가입 구역
	_joinSection: Frame,
	_joinBox: TextBox,
	_joinRow: RowView,
	-- 클랜 만들기 구역
	_createSection: Frame,
	_createHint: TextLabel,
	_createBox: TextBox,
	_createRow: RowView,
	-- 이 서버의 클랜 목록 구역
	_listSection: Frame,
	_listEmpty: TextLabel,
	_listRows: { [string]: RowView },
	_listHost: Frame,
	-- 무전 하위 채널 구역
	_channelsSection: Frame,
	_channelsCount: TextLabel,
	_channelsNotSupported: TextLabel,
	_channelsEmpty: TextLabel,
	_channelRows: { [string]: RowView },
	_channelHost: Frame,
	_channelBox: TextBox,
	_channelAddRow: RowView,
	_hud: Frame,
	_openButton: TextButton,
	_hudMargin: number, -- 열기 버튼의 왼쪽 여백(포인트 알약과 같은 값)
	_hudAnchorY: number, -- 열기 버튼의 세로 기준(화면 높이 비율, 포인트 알약과 같은 값)
	_openStackY: number, -- 상점 버튼 바로 아래에 둘 때의 세로 오프셋(px)
	_openBesideX: number, -- 아래에 둘 자리가 없을 때 상점 버튼 오른쪽에 둘 가로 위치(px)
	_openBesideY: number, -- 그때의 세로 오프셋(px) = 상점 버튼과 같은 줄
	_openHeight: number,

	_ui: any, -- Config.Ui.Clan
	_strings: any, -- Config.Strings.Clan
	_platform: any, -- Config.Platform
	_palette: Palette,
	_cornerRadius: number,
	_padding: number,
	_panelWidth: number,
	_maxHeightScale: number,
	_scrollTop: number, -- 스크롤 영역이 시작하는 세로 위치
	_rowHeight: number,
	_buttonWidth: number,
	_buttonHeight: number,
	_inputHeight: number,
	_tabHeight: number,
	_tabOutline: number, -- 현재 진영 탭 외곽선 굵기
	_nameTextSize: number,
	_descTextSize: number,
	_buttonTextSize: number,
	_headerHeight: number,
	_open: boolean,
	_openAllowed: boolean,
	_busy: boolean,
	_compact: boolean,
	_model: ViewModel?,
	_destroyed: boolean,
}

local ClanView = {}
ClanView.__index = ClanView

export type View = typeof(setmetatable({} :: ViewFields, ClanView))

local GUI_NAME = "Clan"
local HUD_GUI_NAME = "ClanOpen"

-- 글꼴. 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_BOLD = Enum.Font.GothamBold
local FONT_REGULAR = Enum.Font.Gotham

-- 한 묶음 안의 순서(1 부터)
local ORDER_FIRST = 1
local ORDER_SECOND = 2
local ORDER_THIRD = 3
local ORDER_FOURTH = 4
local ORDER_FIFTH = 5
local ORDER_SIXTH = 6

local MAIN_INFO = "Info"
local MAIN_INPUT = "Input"
local MAIN_BUTTON = "Button"

-- Instance 이름 접두어(행 키 = 클랜 ID·채널 ID)
local KEY_LIST_ROW = "Row_"
local KEY_CHANNEL_ROW = "Channel_"
local KEY_TAB = "Tab_"

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.Clan 에 있다. 코드에는 수치를 두지 않는다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "ClanView: Config.Ui 의 " .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): { number }
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"ClanView: Config.Ui 의 " .. key .. " 는 { 가로, 세로 } 여야 한다"
	)
	return { value[1], value[2] }
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"ClanView: Config.Ui.Clan." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function stringOf(strings: any, key: string): string
	local value = strings[key]
	assert(type(value) == "string", "ClanView: Config.Strings.Clan." .. key .. " 는 문자열이어야 한다")
	return value
end

-- 모바일 판정(터치 가능 + 키보드 없음)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
local function computeScale(platform: any): number
	local mobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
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

-- 세로로 쌓는 구역(높이는 내용에 맞춰 자동)
local function newSection(name: string, order: number, padding: number): Frame
	local section = newFrame(name)
	section.LayoutOrder = order
	section.Size = UDim2.fromScale(1, 0)
	section.AutomaticSize = Enum.AutomaticSize.Y
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, padding)
	layout.Parent = section
	return section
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

-- 글자 폭만큼 자라는 한 줄 글자 칸
local function makeInline(label: TextLabel, order: number)
	label.LayoutOrder = order
	label.Size = UDim2.fromOffset(0, 0)
	label.AutomaticSize = Enum.AutomaticSize.XY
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
--   넓은 화면: 가로(Main = 행 너비 - 버튼 - 간격 또는 고정 버튼 너비, 버튼 = Config 크기). 좁은 화면: 세로(둘 다 행 너비).
local function applyRowMode(self: View, row: RowView)
	local compact = self._compact
	if row.Compact == compact then
		return
	end
	row.Compact = compact
	row.Layout.FillDirection = if compact then Enum.FillDirection.Vertical else Enum.FillDirection.Horizontal
	local mainHeight = 0
	if row.MainKind == MAIN_INPUT then
		mainHeight = self._inputHeight
	elseif row.MainKind == MAIN_BUTTON then
		mainHeight = self._buttonHeight
	end
	if compact then
		row.Main.Size = UDim2.new(1, 0, 0, mainHeight)
		row.Button.Size = UDim2.new(1, 0, 0, self._buttonHeight)
	else
		row.Main.Size = if row.MainKind == MAIN_BUTTON
			then UDim2.fromOffset(self._buttonWidth, mainHeight)
			else UDim2.new(1, -(self._buttonWidth + self._padding), 0, mainHeight)
		row.Button.Size = UDim2.fromOffset(self._buttonWidth, self._buttonHeight)
	end
end

local function setCompact(self: View, compact: boolean)
	if self._compact == compact then
		return
	end
	self._compact = compact
	local function apply(row: RowView)
		applyRowMode(self, row)
	end
	apply(self._leaveRow)
	apply(self._joinRow)
	apply(self._createRow)
	apply(self._channelAddRow)
	for _, row in self._listRows do
		apply(row)
	end
	for _, row in self._channelRows do
		apply(row)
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
	local inverse = 1 / scale
	self._backdrop.Size = UDim2.fromScale(inverse, inverse)
	self._hudUiScale.Scale = scale
	self._hud.Size = UDim2.fromScale(inverse, inverse)

	local padding = self._padding
	local screenHeight = viewport.Y / scale
	local availableWidth = viewport.X / scale - 2 * padding
	local availableHeight = screenHeight - 2 * padding
	local width = math.floor(math.max(0, math.min(self._panelWidth, availableWidth)))
	local maxHeight = math.max(0, math.min(availableHeight, screenHeight * self._maxHeightScale))

	local content = self._list.AbsoluteContentSize.Y / scale
	local height = maxHeight
	if content > 0 then
		height = math.min(self._scrollTop + content + padding, maxHeight)
	end
	self._panel.Size = UDim2.fromOffset(width, math.ceil(math.max(0, height)))

	-- 열기 버튼 위치: 기본은 상점 버튼 바로 아래(Config.Ui.Clan 머리말의 식).
	-- 그렇게 쌓으면 화면 아래로 넘치는 낮은 화면(휴대폰 가로)에서는 상점 버튼 오른쪽(같은 줄)으로 옮긴다. 최종 점검은 12단계.
	local fitsBelow = self._hudAnchorY * screenHeight + self._openStackY + self._openHeight + self._hudMargin
		<= screenHeight
	local openPosition = if fitsBelow
		then UDim2.new(0, self._hudMargin, self._hudAnchorY, self._openStackY)
		else UDim2.new(0, self._openBesideX, self._hudAnchorY, self._openBesideY)
	if self._openButton.Position ~= openPosition then
		self._openButton.Position = openPosition
	end

	-- 입력·정보 칸이 버튼 하나의 너비보다 좁아지면(= 글자가 한두 글자씩 줄바꿈될 만큼) 행을 세로로 쌓는다.
	local rowInner = width - 4 * padding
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

-- 행 하나를 만든다. mainKind 는 왼쪽(또는 위) 칸의 종류, framed 면 행 색 배경 + 안쪽 여백(목록 행). 버튼 연결은 호출한 쪽이 한다.
local function createRow(self: View, name: string, parent: Instance, mainKind: string, framed: boolean): RowView
	local palette = self._palette
	local padding = self._padding

	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BorderSizePixel = 0
	frame.AutomaticSize = Enum.AutomaticSize.Y
	if framed then
		frame.BackgroundColor3 = palette.Row
		frame.Size = UDim2.new(1, 0, 0, self._rowHeight) -- AutomaticSize.Y 에서는 최소 높이
		addCorner(frame, self._cornerRadius)
		addPadding(frame, padding)
	else
		frame.BackgroundTransparency = 1
		frame.Size = UDim2.fromScale(1, 0)
	end

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, padding)
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Parent = frame

	local main: GuiObject
	local nameText: TextLabel? = nil
	local detailText: TextLabel? = nil
	if mainKind == MAIN_INFO then
		local info = newFrame("Info")
		info.AutomaticSize = Enum.AutomaticSize.Y
		local infoLayout = Instance.new("UIListLayout")
		infoLayout.SortOrder = Enum.SortOrder.LayoutOrder
		infoLayout.Parent = info
		local nameLabel = newLabel("NameText", FONT_BOLD, self._nameTextSize, palette.Text)
		makeWrapping(nameLabel, ORDER_FIRST)
		nameLabel.Parent = info
		local detailLabel = newLabel("DetailText", FONT_REGULAR, self._descTextSize, palette.TextDisabled)
		makeWrapping(detailLabel, ORDER_SECOND)
		detailLabel.Parent = info
		nameText = nameLabel
		detailText = detailLabel
		main = info
	elseif mainKind == MAIN_INPUT then
		local box = Instance.new("TextBox")
		box.Name = "Input"
		box.BorderSizePixel = 0
		box.BackgroundColor3 = palette.Input
		box.Font = FONT_REGULAR
		box.TextSize = self._nameTextSize
		box.TextColor3 = palette.Text
		box.PlaceholderColor3 = palette.TextDisabled
		box.TextXAlignment = Enum.TextXAlignment.Left
		box.ClearTextOnFocus = false
		box.Text = ""
		addCorner(box, self._cornerRadius)
		addPadding(box, padding)
		main = box
	else
		main = newTextButton("Button1", FONT_BOLD, self._buttonTextSize, palette.Button, palette.Text)
		addCorner(main, self._cornerRadius)
	end
	main.LayoutOrder = ORDER_FIRST
	main.Parent = frame

	local button = newTextButton("Button", FONT_BOLD, self._buttonTextSize, palette.Button, palette.Text)
	button.LayoutOrder = ORDER_SECOND
	addCorner(button, self._cornerRadius)
	button.Parent = frame

	local row: RowView = {
		Frame = frame,
		Layout = layout,
		Main = main,
		MainKind = mainKind,
		Button = button,
		DangerStyle = false,
		NameText = nameText,
		DetailText = detailText,
		Active = false,
		MainActive = false,
		Compact = not self._compact, -- 아래 applyRowMode 가 처음 한 번 모든 크기를 정하게 한다
	}
	frame.Parent = parent
	applyRowMode(self, row)
	return row
end

-- 버튼 하나의 글자·색·잠금을 맞춘다. 요청 중에는 눌러도 되는 버튼도 잠근다(중복 클릭 방지).
local function applyButton(self: View, button: TextButton, text: string, enabled: boolean, danger: boolean): boolean
	local palette = self._palette
	local active = enabled and not self._busy
	setText(button, text)
	setColor(
		button,
		if not active then palette.ButtonDisabled elseif danger then palette.ButtonDanger else palette.Button
	)
	local textColor = if active then palette.Text else palette.TextDisabled
	if button.TextColor3 ~= textColor then
		button.TextColor3 = textColor
	end
	if button.AutoButtonColor ~= active then
		button.AutoButtonColor = active -- 누를 수 없는 버튼은 마우스를 올려도 반응하지 않는다
	end
	return active
end

local function applyRowButton(self: View, row: RowView, text: string, enabled: boolean)
	row.Active = applyButton(self, row.Button, text, enabled, row.DangerStyle)
end

-- 행의 버튼을 누르면 onPress. 비활성(잠금·요청 중)이면 아무 일도 없다(서버가 어차피 다시 검증하므로 이 검사는 편의다).
local function connectRowButton(self: View, row: RowView, onPress: () -> ())
	self._janitor:Add(row.Button.Activated:Connect(function()
		if row.Active and not self._destroyed then
			onPress()
		end
	end))
end

----------------------------------------------------------------------
-- 탭
----------------------------------------------------------------------

local function syncTabs(self: View, tabs: { Tab })
	local palette = self._palette
	local count = #tabs
	local seen: { [string]: boolean } = {}
	for index, tab in tabs do
		local key = KEY_TAB .. tab.Faction
		seen[key] = true
		local view = self._tabs[key]
		if view == nil then
			local button = newTextButton(key, FONT_BOLD, self._buttonTextSize, palette.Tab, palette.Text)
			button.TextYAlignment = Enum.TextYAlignment.Bottom
			addCorner(button, self._cornerRadius)
			local outline = Instance.new("UIStroke")
			outline.Name = "Outline"
			outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			outline.Color = palette.TabOutline
			outline.Thickness = self._tabOutline
			outline.Enabled = false
			outline.Parent = button
			local marker = newLabel("Marker", FONT_BOLD, self._descTextSize, palette.TabOutline)
			marker.Size = UDim2.new(1, 0, 0, self._descTextSize)
			marker.TextXAlignment = Enum.TextXAlignment.Center
			marker.TextTruncate = Enum.TextTruncate.AtEnd
			marker.Parent = button
			local faction = tab.Faction
			self._janitor:Add(button.Activated:Connect(function()
				if not self._destroyed then
					self.TabSelected:Fire(faction)
				end
			end))
			button.Parent = self._tabsFrame
			view = { Button = button, Marker = marker, Outline = outline }
			self._tabs[key] = view
		end
		local tabView = view :: TabView
		tabView.Button.LayoutOrder = index
		-- 탭 너비 = 전체를 N 등분하고 간격 몫을 뺀다
		tabView.Button.Size = UDim2.new(1 / count, -self._padding * (count - 1) / count, 0, self._tabHeight)
		setText(tabView.Button, tab.Label)
		setColor(tabView.Button, if tab.IsSelected then palette.TabSelected else palette.Tab)
		setText(tabView.Marker, tab.MarkerText)
		setVisible(tabView.Marker, tab.IsCurrent)
		if tabView.Outline.Enabled ~= tab.IsCurrent then
			tabView.Outline.Enabled = tab.IsCurrent
		end
	end
	for key, view in self._tabs do
		if not seen[key] then
			view.Button:Destroy()
			self._tabs[key] = nil
		end
	end
end

----------------------------------------------------------------------
-- 내용 동기화
----------------------------------------------------------------------

local function syncListRows(self: View, panel: Panel)
	local seen: { [string]: boolean } = {}
	for index, item in panel.ListRows do
		local key = KEY_LIST_ROW .. item.ClanId
		seen[key] = true
		local row = self._listRows[key]
		if row == nil then
			row = createRow(self, key, self._listHost, MAIN_INFO, true)
			local clanId = item.ClanId
			connectRowButton(self, row, function()
				self.JoinRequested:Fire(clanId)
			end)
			self._listRows[key] = row
		end
		local listRow = row :: RowView
		listRow.Frame.LayoutOrder = index
		setText(listRow.NameText :: TextLabel, item.Name)
		setText(listRow.DetailText :: TextLabel, item.DetailText)
		applyRowButton(self, listRow, item.ButtonText, item.ButtonEnabled)
	end
	for key, row in self._listRows do
		if not seen[key] then
			row.Frame:Destroy()
			self._listRows[key] = nil
		end
	end
end

local function syncChannelRows(self: View, panel: Panel)
	local seen: { [string]: boolean } = {}
	for index, item in panel.ChannelRows do
		local key = KEY_CHANNEL_ROW .. item.ChannelId
		seen[key] = true
		local row = self._channelRows[key]
		if row == nil then
			row = createRow(self, key, self._channelHost, MAIN_INFO, true)
			row.DangerStyle = true
			local channelId = item.ChannelId
			connectRowButton(self, row, function()
				self.RemoveChannelRequested:Fire(channelId)
			end)
			self._channelRows[key] = row
		end
		local channelRow = row :: RowView
		channelRow.Frame.LayoutOrder = index
		setText(channelRow.NameText :: TextLabel, item.Name)
		setVisible(channelRow.DetailText :: TextLabel, false) -- 채널 행은 이름 한 줄
		setVisible(channelRow.Button, item.CanDelete)
		applyRowButton(self, channelRow, stringOf(self._strings, "ChannelDeleteButton"), item.DeleteEnabled)
	end
	for key, row in self._channelRows do
		if not seen[key] then
			row.Frame:Destroy()
			self._channelRows[key] = nil
		end
	end
end

-- ViewModel.Panel 대로 구역을 보이고 숨기고 글자·잠금을 맞춘다.
local function syncContent(self: View, model: ViewModel)
	local panel = model.Panel
	local palette = self._palette

	setText(self._status, panel.StatusText)
	setVisible(self._status, panel.StatusText ~= "")

	-- 멤버 구역
	local isMember = panel.Mode == ClanUiState.Modes.Member
	setVisible(self._memberSection, isMember)
	setText(self._clanName, panel.ClanName)
	setText(self._roleText, panel.RoleText)
	local roleColor = if panel.IsOwner then palette.Owner else palette.TextDisabled
	if self._roleText.TextColor3 ~= roleColor then
		self._roleText.TextColor3 = roleColor
	end
	setText(self._memberText, panel.MemberText)
	self._leaveRow.MainActive =
		applyButton(self, self._leaveRow.Main :: TextButton, stringOf(self._strings, "Leave"), panel.LeaveEnabled, true)
	setVisible(self._leaveRow.Main, panel.LeaveVisible)
	applyRowButton(self, self._leaveRow, panel.DeleteText, panel.DeleteEnabled)
	setVisible(self._leaveRow.Button, panel.DeleteVisible)

	-- 이름으로 가입 / 클랜 만들기
	setVisible(self._joinSection, panel.JoinVisible)
	applyRowButton(self, self._joinRow, stringOf(self._strings, "JoinButton"), panel.JoinEnabled)
	setVisible(self._createSection, panel.CreateVisible)
	setText(self._createHint, panel.NameHintText)
	applyRowButton(self, self._createRow, stringOf(self._strings, "CreateButton"), panel.CreateEnabled)

	-- 이 서버의 클랜 목록
	setVisible(self._listSection, panel.ListVisible)
	setText(self._listEmpty, panel.ListEmptyText)
	setVisible(self._listEmpty, panel.ListEmptyText ~= "")
	syncListRows(self, panel)

	-- 무전 하위 채널
	local showChannels = panel.ChannelsVisible or panel.ChannelsNotSupportedText ~= ""
	setVisible(self._channelsSection, showChannels)
	setText(self._channelsCount, panel.ChannelsCountText)
	setText(self._channelsNotSupported, panel.ChannelsNotSupportedText)
	setVisible(self._channelsNotSupported, panel.ChannelsNotSupportedText ~= "")
	setText(self._channelsEmpty, panel.ChannelsEmptyText)
	setVisible(self._channelsEmpty, panel.ChannelsEmptyText ~= "")
	setVisible(self._channelAddRow.Frame, panel.ChannelAddVisible)
	applyRowButton(self, self._channelAddRow, stringOf(self._strings, "ChannelAddButton"), panel.ChannelAddEnabled)
	syncChannelRows(self, panel)
end

local function updateOpenButton(self: View)
	setVisible(self._openButton, self._openAllowed and not self._open)
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 패널·열기 버튼이 숨겨져 있고, 대기(yield)하지 않는다.
function ClanView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Ui.Clan
	local shopUi: any = config.Ui.Shop
	local hudUi: any = config.Ui.PointsHud
	local platform: any = config.Platform
	local strings: any = config.Strings.Clan
	assert(type(ui) == "table", "ClanView: Config.Ui.Clan 이 없다")
	assert(type(shopUi) == "table", "ClanView: Config.Ui.Shop 이 없다")
	assert(type(hudUi) == "table", "ClanView: Config.Ui.PointsHud 가 없다")
	assert(type(platform) == "table", "ClanView: Config.Platform 이 없다")
	assert(type(strings) == "table", "ClanView: Config.Strings.Clan 이 없다")

	local palette: Palette = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		Tab = colorOf(ui, "TabColor"),
		TabSelected = colorOf(ui, "TabSelectedColor"),
		TabOutline = colorOf(ui, "TabCurrentOutlineColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDanger = colorOf(ui, "ButtonDangerColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Input = colorOf(ui, "InputColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
		Owner = colorOf(ui, "OwnerColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")
	local button = pairOf(ui, "ButtonSize")
	local openSize = pairOf(ui, "OpenButtonSize")
	local titleTextSize = numberOf(ui, "TitleTextSize")
	local headerTextSize = numberOf(ui, "HeaderTextSize")
	local nameTextSize = numberOf(ui, "NameTextSize")
	local descTextSize = numberOf(ui, "DescTextSize")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")
	local messageHeight = numberOf(ui, "MessageHeight")
	local tabHeight = numberOf(ui, "TabHeight")
	-- 현재 진영 탭 외곽선 굵기
	local tabOutline = numberOf(ui, "TabOutlineThickness")
	local headerRowHeight = math.max(numberOf(ui, "TitleHeight"), button[2])
	local closeWidth = button[2]
	-- 열기 버튼 위치: 2a 상점 열기 버튼 바로 아래(Config.Ui.Clan 머리말의 식). 두 화면이 같은 Config 값으로 계산하므로 어긋나지 않는다.
	local hudMargin = numberOf(hudUi, "Margin")
	local hudAnchorY = numberOf(hudUi, "AnchorY")
	local pillHeight = pairOf(hudUi, "Size")[2]
	local shopOpenSize = pairOf(shopUi, "OpenButtonSize")
	local shopOffsetY = pillHeight + numberOf(shopUi, "OpenButtonGap") -- 상점 버튼의 세로 오프셋
	local openOffsetY = shopOffsetY + shopOpenSize[2] + numberOf(ui, "OpenButtonGap")
	local besideX = hudMargin + shopOpenSize[1] + numberOf(ui, "OpenButtonGap")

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

	-- 열기 버튼 전용 ScreenGui: 상점 모달(Config.Ui.Shop.DisplayOrder)보다 낮은 순서라 상점 막 뒤로 가려진다.
	-- 안전 영역·배율은 위와 같아서 두 화면의 크기·좌표계가 같다.
	local hudGui = Instance.new("ScreenGui")
	hudGui.Name = HUD_GUI_NAME
	hudGui.ResetOnSpawn = false
	hudGui.DisplayOrder = numberOf(ui, "OpenButtonDisplayOrder")
	hudGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	hudGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	janitor:Add(hudGui)

	local hudUiScale = Instance.new("UIScale")
	hudUiScale.Scale = uiScale.Scale
	hudUiScale.Parent = hudGui

	-- 막은 버튼이라서 (1) 막 뒤의 3D 화면으로 클릭·터치가 새지 않게 입력을 먹고, (2) 패널 바깥을 누르면 닫는다.
	local backdrop = newTextButton("Backdrop", FONT_REGULAR, descTextSize, Color3.new(0, 0, 0), palette.Text)
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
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

	-- 머리 줄: 제목(왼쪽) / 닫기 버튼(오른쪽)
	local header = newFrame("Header")
	header.Position = UDim2.fromOffset(padding, padding)
	header.Size = UDim2.new(1, -2 * padding, 0, headerRowHeight)
	header.Parent = panel

	local title = newLabel("Title", FONT_BOLD, titleTextSize, palette.Text)
	title.AnchorPoint = Vector2.new(0, 0.5)
	title.Position = UDim2.fromScale(0, 0.5)
	title.Size = UDim2.new(1, -(closeWidth + padding), 0, headerRowHeight)
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Parent = header

	local closeButton = newTextButton("CloseButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.AnchorPoint = Vector2.new(1, 0.5)
	closeButton.Position = UDim2.fromScale(1, 0.5)
	closeButton.Size = UDim2.fromOffset(closeWidth, headerRowHeight)
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = header

	-- 진영 탭 줄(탭은 첫 Render 에서 만든다)
	local tabsTop = padding + headerRowHeight + padding
	local tabsFrame = newFrame("Tabs")
	tabsFrame.Position = UDim2.fromOffset(padding, tabsTop)
	tabsFrame.Size = UDim2.new(1, -2 * padding, 0, tabHeight)
	local tabsLayout = Instance.new("UIListLayout")
	tabsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabsLayout.FillDirection = Enum.FillDirection.Horizontal
	tabsLayout.Padding = UDim.new(0, padding)
	tabsLayout.Parent = tabsFrame
	tabsFrame.Parent = panel

	-- 결과 메시지 한 줄(탭 바로 아래, 스크롤하지 않는다)
	local message = newLabel("Message", FONT_REGULAR, descTextSize, palette.Text)
	message.Position = UDim2.fromOffset(padding, tabsTop + tabHeight)
	message.Size = UDim2.new(1, -2 * padding, 0, messageHeight)
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = panel

	-- 스크롤 영역: 메시지 아래부터 패널 아래 여백까지
	local scrollTop = tabsTop + tabHeight + messageHeight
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

	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, padding)
	list.Parent = scroll

	local status = newLabel("Status", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeWrapping(status, ORDER_FIRST)
	status.Visible = false
	status.Parent = scroll

	local headerHeight = numberOf(ui, "HeaderHeight")

	-- 구역 제목 줄(글자 하나 또는 제목 + 오른쪽 작은 글자)
	local function newHeaderLabel(name: string, text: string): TextLabel
		local label = newLabel(name, FONT_BOLD, headerTextSize, palette.Text)
		label.Size = UDim2.new(1, 0, 0, headerHeight)
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.Text = text
		return label
	end

	-- ★ 구역과 행은 self 가 만들어지기 전에 필요한 값(크기·색)만 쓰므로 먼저 필드 표를 만든다.
	local self: View = setmetatable(
		{
			OpenRequested = Signal.new(),
			CloseRequested = Signal.new(),
			TabSelected = Signal.new(),
			CreateRequested = Signal.new(),
			JoinByNameRequested = Signal.new(),
			JoinRequested = Signal.new(),
			LeaveRequested = Signal.new(),
			DeleteRequested = Signal.new(),
			AddChannelRequested = Signal.new(),
			RemoveChannelRequested = Signal.new(),
			InputChanged = Signal.new(),

			_janitor = janitor,
			_gui = gui,
			_uiScale = uiScale,
			_hudGui = hudGui,
			_hudUiScale = hudUiScale,
			_backdrop = backdrop,
			_panel = panel,
			_title = title,
			_closeButton = closeButton,
			_tabsFrame = tabsFrame,
			_tabs = {},
			_message = message,
			_scroll = scroll,
			_list = list,
			_status = status,

			_ui = ui,
			_strings = strings,
			_platform = platform,
			_palette = palette,
			_cornerRadius = cornerRadius,
			_padding = padding,
			_panelWidth = numberOf(ui, "PanelWidth"),
			_maxHeightScale = numberOf(ui, "PanelMaxHeightScale"),
			_scrollTop = scrollTop,
			_rowHeight = numberOf(ui, "RowHeight"),
			_buttonWidth = button[1],
			_buttonHeight = button[2],
			_inputHeight = numberOf(ui, "InputHeight"),
			_tabHeight = tabHeight,
			_tabOutline = tabOutline,
			_nameTextSize = nameTextSize,
			_descTextSize = descTextSize,
			_buttonTextSize = buttonTextSize,
			_headerHeight = headerHeight,
			_open = false,
			_openAllowed = false,
			_busy = false,
			_compact = false,
			_model = nil,
			_destroyed = false,
		} :: any,
		ClanView
	)

	-- 멤버 구역: 클랜 이름 / (역할 + 멤버 수) / (탈퇴 + 삭제)
	local memberSection = newSection("Member", ORDER_SECOND, padding)
	memberSection.Visible = false
	memberSection.Parent = scroll
	local clanName = newLabel("ClanName", FONT_BOLD, nameTextSize, palette.Text)
	makeWrapping(clanName, ORDER_FIRST)
	clanName.Parent = memberSection
	local infoRow = newFrame("InfoRow")
	infoRow.LayoutOrder = ORDER_SECOND
	infoRow.Size = UDim2.fromScale(1, 0)
	infoRow.AutomaticSize = Enum.AutomaticSize.Y
	local infoLayout = Instance.new("UIListLayout")
	infoLayout.SortOrder = Enum.SortOrder.LayoutOrder
	infoLayout.FillDirection = Enum.FillDirection.Horizontal
	infoLayout.Padding = UDim.new(0, padding)
	infoLayout.Parent = infoRow
	local roleText = newLabel("RoleText", FONT_BOLD, descTextSize, palette.TextDisabled)
	makeInline(roleText, ORDER_FIRST)
	roleText.Parent = infoRow
	local memberText = newLabel("MemberText", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeInline(memberText, ORDER_SECOND)
	memberText.Parent = infoRow
	infoRow.Parent = memberSection
	local leaveRow = createRow(self, "LeaveRow", memberSection, MAIN_BUTTON, false)
	leaveRow.Frame.LayoutOrder = ORDER_THIRD
	leaveRow.DangerStyle = true
	leaveRow.Main.Name = "LeaveButton"
	leaveRow.Button.Name = "DeleteButton"

	-- 이름으로 가입 구역
	local joinSection = newSection("Join", ORDER_THIRD, padding)
	joinSection.Visible = false
	joinSection.Parent = scroll
	local joinHeader = newHeaderLabel("JoinHeader", stringOf(strings, "JoinHeader"))
	joinHeader.LayoutOrder = ORDER_FIRST
	joinHeader.Parent = joinSection
	local joinRow = createRow(self, "JoinRow", joinSection, MAIN_INPUT, false)
	joinRow.Frame.LayoutOrder = ORDER_SECOND
	local joinBox = joinRow.Main :: TextBox
	joinBox.PlaceholderText = stringOf(strings, "NamePlaceholder")
	joinBox.Name = "JoinInput"
	joinRow.Button.Name = "JoinButton"

	-- 클랜 만들기 구역
	local createSection = newSection("Create", ORDER_FOURTH, padding)
	createSection.Visible = false
	createSection.Parent = scroll
	local createHeader = newHeaderLabel("CreateHeader", stringOf(strings, "CreateHeader"))
	createHeader.LayoutOrder = ORDER_FIRST
	createHeader.Parent = createSection
	local createHint = newLabel("CreateHint", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeWrapping(createHint, ORDER_SECOND)
	createHint.Parent = createSection
	local createRow_ = createRow(self, "CreateRow", createSection, MAIN_INPUT, false)
	createRow_.Frame.LayoutOrder = ORDER_THIRD
	local createBox = createRow_.Main :: TextBox
	createBox.PlaceholderText = stringOf(strings, "NamePlaceholder")
	createBox.Name = "CreateInput"
	createRow_.Button.Name = "CreateButton"

	-- 이 서버의 클랜 목록 구역
	local listSection = newSection("List", ORDER_FIFTH, padding)
	listSection.Visible = false
	listSection.Parent = scroll
	local listHeader = newHeaderLabel("ListHeader", stringOf(strings, "ListHeader"))
	listHeader.LayoutOrder = ORDER_FIRST
	listHeader.Parent = listSection
	local listEmpty = newLabel("ListEmpty", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeWrapping(listEmpty, ORDER_SECOND)
	listEmpty.Visible = false
	listEmpty.Parent = listSection
	local listHost = newSection("ListRows", ORDER_THIRD, padding)
	listHost.Parent = listSection

	-- 무전 하위 채널 구역: 제목 + 개수 / 지원 안 함 안내 / 비어 있음 / 행들 / 추가 입력
	local channelsSection = newSection("Channels", ORDER_SIXTH, padding)
	channelsSection.Visible = false
	channelsSection.Parent = scroll
	local channelsHeaderRow = newFrame("HeaderRow")
	channelsHeaderRow.LayoutOrder = ORDER_FIRST
	channelsHeaderRow.Size = UDim2.new(1, 0, 0, headerHeight)
	local channelsHeaderLayout = Instance.new("UIListLayout")
	channelsHeaderLayout.SortOrder = Enum.SortOrder.LayoutOrder
	channelsHeaderLayout.FillDirection = Enum.FillDirection.Horizontal
	channelsHeaderLayout.Padding = UDim.new(0, padding)
	channelsHeaderLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	channelsHeaderLayout.Parent = channelsHeaderRow
	local channelsTitle = newLabel("ChannelsHeader", FONT_BOLD, headerTextSize, palette.Text)
	makeInline(channelsTitle, ORDER_FIRST)
	channelsTitle.Text = stringOf(strings, "ChannelsHeader")
	channelsTitle.Parent = channelsHeaderRow
	local channelsCount = newLabel("ChannelsCount", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeInline(channelsCount, ORDER_SECOND)
	channelsCount.Parent = channelsHeaderRow
	channelsHeaderRow.Parent = channelsSection
	local channelsNotSupported = newLabel("ChannelsNotSupported", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeWrapping(channelsNotSupported, ORDER_SECOND)
	channelsNotSupported.Visible = false
	channelsNotSupported.Parent = channelsSection
	local channelsEmpty = newLabel("ChannelsEmpty", FONT_REGULAR, descTextSize, palette.TextDisabled)
	makeWrapping(channelsEmpty, ORDER_THIRD)
	channelsEmpty.Visible = false
	channelsEmpty.Parent = channelsSection
	local channelHost = newSection("ChannelRows", ORDER_FOURTH, padding)
	channelHost.Parent = channelsSection
	local channelAddRow = createRow(self, "ChannelAddRow", channelsSection, MAIN_INPUT, false)
	channelAddRow.Frame.LayoutOrder = ORDER_FIFTH
	channelAddRow.Frame.Visible = false
	local channelBox = channelAddRow.Main :: TextBox
	channelBox.PlaceholderText = stringOf(strings, "ChannelAddPlaceholder")
	channelBox.Name = "ChannelInput"
	channelAddRow.Button.Name = "ChannelAddButton"

	-- 열기 버튼 틀(Hud): 화면 크기에 정확히 맞춘 투명한 틀. 입력을 막지 않는다(Active=false, 투명).
	local hud = newFrame("Hud")
	hud.Active = false
	hud.Size = UDim2.fromScale(1, 1)
	hud.Parent = hudGui

	-- 왼쪽 가운데 '클랜' 열기 버튼: 상점 열기 버튼 바로 아래. 진영을 고른 뒤 패널이 닫혀 있을 때만 보인다.
	local openButton = newTextButton("OpenButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	openButton.AnchorPoint = Vector2.new(0, 0)
	openButton.Position = UDim2.new(0, hudMargin, hudAnchorY, openOffsetY)
	openButton.Size = UDim2.fromOffset(openSize[1], openSize[2])
	openButton.Visible = false
	addCorner(openButton, cornerRadius)
	openButton.Parent = hud

	local fields: any = self
	fields._memberSection = memberSection
	fields._clanName = clanName
	fields._roleText = roleText
	fields._memberText = memberText
	fields._leaveRow = leaveRow
	fields._joinSection = joinSection
	fields._joinBox = joinBox
	fields._joinRow = joinRow
	fields._createSection = createSection
	fields._createHint = createHint
	fields._createBox = createBox
	fields._createRow = createRow_
	fields._listSection = listSection
	fields._listEmpty = listEmpty
	fields._listRows = {}
	fields._listHost = listHost
	fields._channelsSection = channelsSection
	fields._channelsCount = channelsCount
	fields._channelsNotSupported = channelsNotSupported
	fields._channelsEmpty = channelsEmpty
	fields._channelRows = {}
	fields._channelHost = channelHost
	fields._channelBox = channelBox
	fields._channelAddRow = channelAddRow
	fields._hud = hud
	fields._openButton = openButton
	fields._hudMargin = hudMargin
	fields._hudAnchorY = hudAnchorY
	fields._openStackY = openOffsetY
	fields._openBesideX = besideX
	fields._openBesideY = shopOffsetY
	fields._openHeight = openSize[2]

	-- 버튼 연결. 이름 입력은 누른 순간의 입력 칸 글자를 시그널로 넘긴다(서버로 보내는 것은 컨트롤러가 한다).
	janitor:Add(openButton.Activated:Connect(function()
		self.OpenRequested:Fire()
	end))
	janitor:Add(closeButton.Activated:Connect(function()
		self.CloseRequested:Fire()
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		-- 패널 바깥(막)을 누르면 닫는다. 패널과 스크롤 영역은 Active 라서 안쪽을 눌러도 여기로 오지 않는다.
		self.CloseRequested:Fire()
	end))
	connectRowButton(self, createRow_, function()
		self.CreateRequested:Fire(createBox.Text)
	end)
	connectRowButton(self, joinRow, function()
		self.JoinByNameRequested:Fire(joinBox.Text)
	end)
	connectRowButton(self, channelAddRow, function()
		self.AddChannelRequested:Fire(channelBox.Text)
	end)
	-- 탈퇴(Main)와 삭제(Button): 둘 다 같은 행의 버튼이다
	janitor:Add((leaveRow.Main :: TextButton).Activated:Connect(function()
		if leaveRow.MainActive and not self._destroyed then
			self.LeaveRequested:Fire()
		end
	end))
	connectRowButton(self, leaveRow, function()
		self.DeleteRequested:Fire()
	end)
	-- 입력 칸의 글자가 바뀌면 컨트롤러에 알린다(버튼 활성화 계산용). 서버로는 가지 않는다.
	for kind, box in { [KIND_CREATE] = createBox, [KIND_JOIN] = joinBox, [KIND_CHANNEL] = channelBox } do
		janitor:Add(box:GetPropertyChangedSignal("Text"):Connect(function()
			if not self._destroyed then
				self.InputChanged:Fire(kind, box.Text)
			end
		end))
	end
	-- 화면 크기나 목록 높이가 바뀌면 패널 크기를 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))
	janitor:Add(list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
		relayout(self)
	end))

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	for _, name in { GUI_NAME, HUD_GUI_NAME } do
		local previous = options.Parent:FindFirstChild(name)
		if previous ~= nil then
			previous:Destroy()
		end
	end
	hudGui.Parent = options.Parent
	gui.Parent = options.Parent
	relayout(self)
	return self
end

-- ViewModel 대로 화면을 갱신한다. 여러 번 불러도 안전하고(바뀐 값만 반영), 매번 Instance 를 새로 만들지 않는다.
-- 제목·탭·열기 버튼 글자는 항상 갱신하고, 구역(행)은 패널이 열려 있을 때만 그린다(열 때 SetOpen 이 마지막 ViewModel 로 그린다).
function ClanView.Render(self: View, viewModel: ViewModel)
	if self._destroyed then
		return
	end
	self._model = viewModel
	applyScale(self)

	setText(self._title, viewModel.Title)
	setText(self._closeButton, viewModel.CloseText)
	setText(self._openButton, viewModel.OpenText)
	syncTabs(self, viewModel.Tabs)
	if self._open then
		syncContent(self, viewModel)
	end
end

-- 요청 결과 한 줄(탭 바로 아래). 빈 문자열이면 비운다. 언제 지울지는 호출한 쪽이 정한다.
function ClanView.SetMessage(self: View, text: string)
	if self._destroyed then
		return
	end
	setText(self._message, text)
end

-- 요청이 서버 응답을 기다리는 동안 모든 행 버튼을 잠근다(중복 클릭 방지). 푸는 것도 같은 함수.
function ClanView.SetBusy(self: View, busy: boolean)
	if self._destroyed or self._busy == busy then
		return
	end
	self._busy = busy
	local model = self._model
	if self._open and model ~= nil then
		syncContent(self, model)
	end
end

-- 패널(막 포함)을 열거나 닫는다. 열 때 마지막 ViewModel 로 그린다. 패널이 열려 있는 동안 열기 버튼은 숨겨진다.
function ClanView.SetOpen(self: View, open: boolean)
	if self._destroyed or self._open == open then
		return
	end
	self._open = open
	setVisible(self._backdrop, open)
	updateOpenButton(self)
	local model = self._model
	if open and model ~= nil then
		syncContent(self, model)
	end
end

-- 열기 버튼을 보여도 되는가(진영을 고르기 전에는 숨긴다: 그때는 진영 선택 화면이 화면을 덮고 있다).
function ClanView.SetOpenButtonVisible(self: View, visible: boolean)
	if self._destroyed then
		return
	end
	self._openAllowed = visible
	updateOpenButton(self)
end

-- 이름 입력 칸의 글자를 바꾼다(성공 뒤 비우기 등). kind = "Create" | "Join" | "Channel". 바뀌면 InputChanged 가 나간다.
function ClanView.SetInputText(self: View, kind: string, text: string)
	if self._destroyed then
		return
	end
	local box: TextBox? = nil
	if kind == KIND_CREATE then
		box = self._createBox
	elseif kind == KIND_JOIN then
		box = self._joinBox
	elseif kind == KIND_CHANNEL then
		box = self._channelBox
	end
	if box ~= nil and box.Text ~= text then
		box.Text = text
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function ClanView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._model = nil
	self.OpenRequested:DisconnectAll()
	self.CloseRequested:DisconnectAll()
	self.TabSelected:DisconnectAll()
	self.CreateRequested:DisconnectAll()
	self.JoinByNameRequested:DisconnectAll()
	self.JoinRequested:DisconnectAll()
	self.LeaveRequested:DisconnectAll()
	self.DeleteRequested:DisconnectAll()
	self.AddChannelRequested:DisconnectAll()
	self.RemoveChannelRequested:DisconnectAll()
	self.InputChanged:DisconnectAll()
	self._janitor:Cleanup()
	table.clear(self._tabs)
	table.clear(self._listRows)
	table.clear(self._channelRows)
end

ClanView.KIND_CREATE = KIND_CREATE
ClanView.KIND_JOIN = KIND_JOIN
ClanView.KIND_CHANNEL = KIND_CHANNEL

return ClanView
