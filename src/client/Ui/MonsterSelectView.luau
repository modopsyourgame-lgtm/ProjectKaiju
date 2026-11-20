--!strict
-- [Roblox · 클라이언트] 괴수 선택 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) MonsterSelectState.ViewModel 대로 그린다.
-- 판단은 하지 않는다: 무엇을 보여 줄지는 Logic/MonsterSelectState.compute 가, 서버에 요청을 보내는 일은 MonsterSelectController 가 한다.
-- 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·배치 적용만 맡는다. 계약: docs/stages/stage-5a.md §3.9.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "MonsterSelect"      (ResetOnSpawn=false, ScreenInsets=DeviceSafeInsets, DisplayOrder = Config.Ui.MonsterSelect.DisplayOrder)
--     UIScale                      Config.Platform.Mobile/Pc.UiScale
--     Backdrop                     선택 창이 보일 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 닫을 수 있을 때는 바깥을 누르면 닫는다)
--       Panel                      화면 가운데 패널. 위치·크기 = MonsterSelectState.panelRect
--         Content                  세로 목록(제목 · 카운트다운/안내 · 카드 스크롤 · 메시지 · 버튼 줄)
--           Scroll                 괴수 카드 6장(Card_<ID>: Name·Meta·Desc·Status, 서버가 확정한 현재 선택은 외곽선)
--           Buttons                Confirm · Close
--   ScreenGui "MonsterSelectOpen"  (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = Config.Ui.MonsterSelect.OpenButtonDisplayOrder)
--     Hud                          화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       OpenButton                 위쪽 가운데 '괴수 선택'. y = MonsterSelectState.openButtonRect(1단계 '진영 변경'·카운트다운 아래), x 는 가운데 정렬
--
-- 선택 창을 ScreenInsets=DeviceSafeInsets 으로 두는 이유: 막이 화면 전체를 덮고 패널이 화면 한가운데에 놓여야 한다(panelRect 는 실제 화면 크기 기준).
-- 열기 버튼은 1단계 '진영 변경' 버튼과 같은 안전 영역(CoreUISafeInsets) 안에 두어서 그 아래 쌓이는 자리가 어긋나지 않게 한다.
-- 화면 크기는 SetLayout(실제 px)이 알려 준다. View 가 UIScale 배율로 나눈 "배율 적용 전 px" 로 MonsterSelectState 에 넘긴다.
-- Hud 틀·막을 두는 이유는 FactionSelectView 머리말과 같다(UIScale 이 위치까지 곱하는지 문서에 없어서 1/배율 로 줄인 틀 안에서 계산).
--
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 비활성 카드·버튼은 눌러도 아무 일도 없다(표시일 뿐, 판정은 서버).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local ItemDetailView = require(script.Parent:WaitForChild("ItemDetailView"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = MonsterSelectState.ViewModel
type Card = MonsterSelectState.Card

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui(MonsterSelect·FactionSelect) / Platform 을 읽는다
}

export type ScreenSize = { w: number, h: number }

-- 괴수 카드 하나(버튼 + 안쪽 글자 4개 + 외곽선)
type CardView = {
	MonsterId: string,
	Button: TextButton,
	Name: TextLabel,
	Meta: TextLabel, -- '생물형 · 육지 · 1단계'
	Desc: TextLabel,
	Status: TextLabel, -- 선택 중 / 현재 선택 / 구매 필요
	Stroke: UIStroke, -- 서버가 확정한 현재 선택 외곽선
	Active: boolean, -- 지금 눌러도 되는가
}

type ViewFields = {
	-- 공개 시그널(핸들러는 Signal 이 task.spawn 으로 실행하므로 핸들러에서 대기해도 된다)
	CardPressed: Signal.Signal, -- (monsterId: string) 누를 수 있는 카드를 눌렀다
	ConfirmPressed: Signal.Signal, -- () 확인을 눌렀다
	ClosePressed: Signal.Signal, -- () 닫기(또는 닫을 수 있을 때 막)를 눌렀다
	OpenPressed: Signal.Signal, -- () 위쪽 가운데 '괴수 선택' 을 눌렀다

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: TextButton,
	_panel: Frame,
	_scroll: ScrollingFrame,
	_detail: ItemDetailView.View, -- 괴수 카드를 누르면 카드 목록 칸을 대신 차지하는 상세 페이지(D-396)
	_config: any, -- 집계 Config
	_title: TextLabel,
	_countdown: TextLabel,
	_message: TextLabel,
	_confirmButton: TextButton,
	_closeButton: TextButton,
	_openGui: ScreenGui,
	_openScale: UIScale,
	_openHud: Frame,
	_openButton: TextButton,
	_ui: any, -- Config.Ui.MonsterSelect
	_uiAll: any, -- Config.Ui 전체
	_platform: any, -- Config.Platform
	_palette: { [string]: Color3 },
	_cards: { [string]: CardView },
	_cardCount: number, -- 마지막으로 Render 한 카드 수(패널 높이 계산)
	_confirmEnabled: boolean,
	_closeVisible: boolean,
	_screen: ScreenSize?, -- SetLayout 이 알려 준 실제 화면 크기(px). 모르면 ScreenGui.AbsoluteSize
	_destroyed: boolean,
}

local MonsterSelectView = {}
MonsterSelectView.__index = MonsterSelectView

export type View = typeof(setmetatable({} :: ViewFields, MonsterSelectView))

local GUI_NAME = "MonsterSelect"
local OPEN_GUI_NAME = "MonsterSelectOpen"

local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham

-- 레이아웃 구조 상수(게임플레이 수치가 아니다)
local TEXT_ROW_EXTRA = 6 -- px: 글자가 줄 상자 위아래에 딱 붙지 않게 하는 여유
local CARD_RIGHT_WIDTH = 0.38 -- 카드 오른쪽 칸(분류·상태)이 카드 너비에서 차지하는 비율. 왼쪽 칸 = 1 - 이 값
local GAP_COUNT = 4 -- 패널 안 항목(제목·카운트다운·카드·메시지·버튼 줄) 사이 간격 수

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.MonsterSelect 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "MonsterSelectView: Config.Ui.MonsterSelect." .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"MonsterSelectView: Config.Ui.MonsterSelect." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"MonsterSelectView: Config.Ui.MonsterSelect." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 여부. D-097, 컨트롤러와 같은 식)에 따른 UI 배율. 값이 이상하면 1(배율 없음). 다른 진영·상점 View 와 같은 규칙.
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

-- 막·Hud 틀을 화면 크기에 맞추고, 패널·카드 스크롤·열기 버튼의 자리를 정한다.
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

	local rect = MonsterSelectState.panelRect(ui, screen, self._cardCount)
	self._panel.Position = UDim2.fromOffset(rect.x, rect.y)
	self._panel.Size = UDim2.fromOffset(rect.w, rect.h)

	-- 카드 스크롤 높이 = 패널 높이 - (위아래 여백 + 항목 사이 간격 + 제목 + 카운트다운 + 메시지 + 버튼 줄)
	local padding = numberOf(ui, "Padding")
	local _, confirmHeight = pairOf(ui, "ConfirmButtonSize")
	local fixed = 2 * padding
		+ GAP_COUNT * padding
		+ numberOf(ui, "TitleHeight")
		+ numberOf(ui, "CountdownHeight")
		+ numberOf(ui, "MessageHeight")
		+ confirmHeight
	local scrollHeight = math.max(0, rect.h - fixed)
	self._scroll.Size = UDim2.new(1, 0, 0, scrollHeight)

	-- 열기 버튼: 위쪽 가운데(x 는 가운데 정렬, y = 진영 변경 버튼·카운트다운 아래)
	local openRect = MonsterSelectState.openButtonRect(self._uiAll, screen)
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
-- 카드
----------------------------------------------------------------------

-- 카드 하나를 만든다(처음 Render 될 때 순서대로 한 번씩).
local function createCard(self: View, monsterId: string): CardView
	local ui = self._ui
	local palette = self._palette
	local inner = numberOf(ui, "CardGap") -- 카드 안쪽 여백
	local nameSize = numberOf(ui, "NameTextSize")
	local descSize = numberOf(ui, "DescTextSize")
	local nameRow = nameSize + TEXT_ROW_EXTRA
	local descRow = descSize + TEXT_ROW_EXTRA
	local cardHeight = numberOf(ui, "CardHeight")

	local button = newTextButton("Card_" .. monsterId, FONT_BOLD, nameSize, palette.Card, palette.Text)
	button.Size = UDim2.new(1, -numberOf(ui, "ScrollBarThickness"), 0, cardHeight)
	addCorner(button, numberOf(ui, "CornerRadius"))

	local stroke = Instance.new("UIStroke")
	stroke.Color = palette.CurrentOutline
	stroke.Thickness = numberOf(ui, "CardOutlineThickness")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Enabled = false
	stroke.Parent = button

	local leftWidth = 1 - CARD_RIGHT_WIDTH
	local name = newLabel("Name", FONT_BOLD, nameSize, palette.Text)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.Position = UDim2.fromOffset(inner, inner)
	name.Size = UDim2.new(leftWidth, -inner, 0, nameRow)
	name.Parent = button

	local desc = newLabel("Desc", FONT_REGULAR, descSize, palette.Text)
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.TextYAlignment = Enum.TextYAlignment.Top
	desc.TextWrapped = true
	desc.TextTruncate = Enum.TextTruncate.AtEnd
	desc.Position = UDim2.fromOffset(inner, inner + nameRow)
	desc.Size = UDim2.new(leftWidth, -inner, 1, -(2 * inner + nameRow))
	desc.Parent = button

	local meta = newLabel("Meta", FONT_REGULAR, descSize, palette.Text)
	meta.TextXAlignment = Enum.TextXAlignment.Right
	meta.TextTruncate = Enum.TextTruncate.AtEnd
	meta.AnchorPoint = Vector2.new(1, 0)
	meta.Position = UDim2.new(1, -inner, 0, inner)
	meta.Size = UDim2.new(CARD_RIGHT_WIDTH, -inner, 0, descRow)
	meta.Parent = button

	local status = newLabel("Status", FONT_BOLD, descSize, palette.Text)
	status.TextXAlignment = Enum.TextXAlignment.Right
	status.TextYAlignment = Enum.TextYAlignment.Top
	status.TextWrapped = true
	status.TextTruncate = Enum.TextTruncate.AtEnd
	status.AnchorPoint = Vector2.new(1, 0)
	status.Position = UDim2.new(1, -inner, 0, inner + descRow)
	status.Size = UDim2.new(CARD_RIGHT_WIDTH, -inner, 1, -(2 * inner + descRow))
	status.Parent = button

	-- 상세 안내: 카드 오른쪽 아래
	local hint = ItemDetailView.newHint(self._config, "DetailHint")
	hint.AnchorPoint = Vector2.new(1, 1)
	hint.Position = UDim2.new(1, -inner, 1, -inner)
	hint.Parent = button

	local view: CardView = {
		MonsterId = monsterId,
		Button = button,
		Name = name,
		Meta = meta,
		Desc = desc,
		Status = status,
		Stroke = stroke,
		Active = false,
	}
	self._janitor:Add(button.Activated:Connect(function()
		if self._destroyed then
			return
		end
		-- 비활성(잠김·스냅샷 전)이면 선택은 아무 일도 없다. 서버가 어차피 다시 검증하므로 이 검사는 편의다.
		if view.Active then
			self.CardPressed:Fire(monsterId)
		end
		-- 카드를 누르면 상세 페이지가 열린다(잠긴 괴수도 볼 수 있다: 사기 전에 보는 것이 목적이다). 확인·닫기 버튼은 아래 줄에 그대로 있다.
		self._detail:Show("Monster", monsterId, nil)
	end))
	button.Parent = self._scroll
	return view
end

local function applyCard(self: View, view: CardView, card: Card)
	local palette = self._palette
	view.Active = card.Enabled
	setText(view.Name, card.Name)
	setText(view.Desc, card.Desc)
	setText(view.Meta, card.FamilyText .. " · " .. card.HabitatText .. " · " .. card.TierText)
	setText(view.Status, card.StatusText)

	local background = if card.Locked
		then palette.CardLocked
		elseif card.IsPending then palette.CardPending
		else palette.Card
	setColor(view.Button, background)
	local textColor = if card.Locked then palette.TextDisabled else palette.Text
	for _, target in { view.Name, view.Desc, view.Meta, view.Status } do
		setTextColor(target, textColor)
	end
	if view.Stroke.Enabled ~= card.IsCurrent then
		view.Stroke.Enabled = card.IsCurrent
	end
	if view.Button.AutoButtonColor ~= card.Enabled then
		view.Button.AutoButtonColor = card.Enabled -- 누를 수 없는 카드는 마우스를 올려도 반응하지 않는다
	end
end

-- Cards(monsterList 순서)와 실제 카드를 맞춘다: 없으면 만들고, 순서·내용을 갱신하고, 사라진 것은 지운다.
local function syncCards(self: View, cards: { Card })
	local seen: { [string]: boolean } = {}
	for index, card in cards do
		local view = self._cards[card.MonsterId]
		if view == nil then
			view = createCard(self, card.MonsterId)
			self._cards[card.MonsterId] = view
		end
		if view.Button.LayoutOrder ~= index then
			view.Button.LayoutOrder = index
		end
		applyCard(self, view, card)
		seen[card.MonsterId] = true
	end
	for monsterId, view in self._cards do
		if not seen[monsterId] then
			view.Button:Destroy()
			self._cards[monsterId] = nil
		end
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고 Render 가 보인다. 대기(yield)하지 않는다.
function MonsterSelectView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = config.Ui
	local ui: any = if type(uiAll) == "table" then uiAll.MonsterSelect else nil
	local platform: any = config.Platform
	assert(type(ui) == "table", "MonsterSelectView: Config.Ui.MonsterSelect 가 없다")
	assert(type(platform) == "table", "MonsterSelectView: Config.Platform 이 없다")

	local palette: { [string]: Color3 } = {
		Panel = colorOf(ui, "PanelColor"),
		Card = colorOf(ui, "CardColor"),
		CardPending = colorOf(ui, "CardPendingColor"),
		CardLocked = colorOf(ui, "CardLockedColor"),
		CurrentOutline = colorOf(ui, "CardCurrentOutlineColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")
	local descTextSize = numberOf(ui, "DescTextSize")
	local confirmWidth, confirmHeight = pairOf(ui, "ConfirmButtonSize")
	local closeWidth, closeHeight = pairOf(ui, "CloseButtonSize")
	local openWidth, openHeight = pairOf(ui, "OpenButtonSize")
	local strings: any = config.Strings
	local closeText = if type(strings) == "table"
			and type(strings.Monster) == "table"
			and type(strings.Monster.Close) == "string"
		then strings.Monster.Close
		else ""

	local janitor = Janitor.new()
	local initialScale = computeScale(platform)

	-- 선택 창: 막 → 패널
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

	-- 막은 버튼이라서 (1) 막 뒤의 3D 화면으로 클릭·터치가 새지 않게 입력을 먹고 (2) 닫을 수 있을 때 바깥을 누르면 닫는다.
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

	local countdown = newLabel("Countdown", FONT_BOLD, descTextSize, palette.Text)
	countdown.LayoutOrder = 2
	countdown.Size = UDim2.new(1, 0, 0, numberOf(ui, "CountdownHeight"))
	countdown.TextTruncate = Enum.TextTruncate.AtEnd
	countdown.Parent = content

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

	-- 상세 페이지(D-396): 괴수 카드를 누르면 이 카드 목록 칸(같은 LayoutOrder)을 대신 차지한다.
	local detail = ItemDetailView.new({ Slot = scroll, Config = config })
	janitor:Add(detail)

	local cardList = Instance.new("UIListLayout")
	cardList.SortOrder = Enum.SortOrder.LayoutOrder
	cardList.Padding = UDim.new(0, numberOf(ui, "CardGap"))
	cardList.Parent = scroll

	local message = newLabel("Message", FONT_REGULAR, descTextSize, palette.Text)
	message.LayoutOrder = 4
	message.Size = UDim2.new(1, 0, 0, numberOf(ui, "MessageHeight"))
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = content

	local buttons = Instance.new("Frame")
	buttons.Name = "Buttons"
	buttons.LayoutOrder = 5
	buttons.BackgroundTransparency = 1
	buttons.BorderSizePixel = 0
	buttons.Size = UDim2.new(1, 0, 0, math.max(confirmHeight, closeHeight))
	buttons.Parent = content
	local buttonList = Instance.new("UIListLayout")
	buttonList.FillDirection = Enum.FillDirection.Horizontal
	buttonList.SortOrder = Enum.SortOrder.LayoutOrder
	buttonList.Padding = UDim.new(0, padding)
	buttonList.HorizontalAlignment = Enum.HorizontalAlignment.Center
	buttonList.VerticalAlignment = Enum.VerticalAlignment.Center
	buttonList.Parent = buttons

	local confirmButton = newTextButton("Confirm", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	confirmButton.LayoutOrder = 1
	confirmButton.Size = UDim2.fromOffset(confirmWidth, confirmHeight)
	addCorner(confirmButton, cornerRadius)
	confirmButton.Parent = buttons

	local closeButton = newTextButton("Close", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.LayoutOrder = 2
	closeButton.Size = UDim2.fromOffset(closeWidth, closeHeight)
	closeButton.Text = closeText
	closeButton.Visible = false
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = buttons

	-- 열기 버튼: 선택 창과 별도의 ScreenGui(표시 순서가 달라서 상점·클랜 모달 뒤로 간다)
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
		CardPressed = Signal.new(),
		ConfirmPressed = Signal.new(),
		ClosePressed = Signal.new(),
		OpenPressed = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_scroll = scroll,
		_detail = detail,
		_config = config,
		_title = title,
		_countdown = countdown,
		_message = message,
		_confirmButton = confirmButton,
		_closeButton = closeButton,
		_openGui = openGui,
		_openScale = openScale,
		_openHud = openHud,
		_openButton = openButton,
		_ui = ui,
		_uiAll = uiAll,
		_platform = platform,
		_palette = palette,
		_cards = {},
		_cardCount = 0,
		_confirmEnabled = false,
		_closeVisible = false,
		_screen = nil,
		_destroyed = false,
	}, MonsterSelectView)

	janitor:Add(confirmButton.Activated:Connect(function()
		-- 비활성(확인할 괴수가 없음)이면 아무 일도 없다. 서버가 다시 검증한다.
		if self._confirmEnabled and not self._destroyed then
			self.ConfirmPressed:Fire()
		end
	end))
	janitor:Add(closeButton.Activated:Connect(function()
		if self._closeVisible and not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		-- 대기 창 동안(닫기 버튼이 없을 때)에는 바깥을 눌러도 닫히지 않는다
		if self._closeVisible and not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(openButton.Activated:Connect(function()
		if not self._destroyed then
			self.OpenPressed:Fire()
		end
	end))
	-- 화면 크기가 바뀌면 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))

	for _, signal in { self.CardPressed, self.ConfirmPressed, self.ClosePressed, self.OpenPressed } do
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

-- 실제 화면 크기(px)를 알린다(처음과 화면 크기가 바뀔 때). View 가 배율로 나눠서 쓴다.
function MonsterSelectView.SetLayout(self: View, screen: ScreenSize)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	applyScale(self)
	relayout(self)
end

-- ViewModel 대로 화면을 갱신한다. 여러 번 불러도 안전하고(바뀐 값만 반영), 매번 Instance 를 새로 만들지 않는다.
function MonsterSelectView.Render(self: View, viewModel: ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)

	setVisible(self._backdrop, viewModel.Visible)
	if viewModel.Visible then
		if #viewModel.Cards ~= self._cardCount then
			self._cardCount = #viewModel.Cards
			relayout(self)
		end
		setText(self._title, viewModel.Title)
		-- 카운트다운 줄: 대기 창이면 카운트다운, 아니면 "다음 출격부터 적용" 안내
		setText(self._countdown, if viewModel.CountdownVisible then viewModel.CountdownText else viewModel.HintText)
		syncCards(self, viewModel.Cards)

		local palette = self._palette
		self._confirmEnabled = viewModel.ConfirmEnabled
		setText(self._confirmButton, viewModel.ConfirmText)
		setColor(self._confirmButton, if viewModel.ConfirmEnabled then palette.Button else palette.ButtonDisabled)
		setTextColor(self._confirmButton, if viewModel.ConfirmEnabled then palette.Text else palette.TextDisabled)
		if self._confirmButton.AutoButtonColor ~= viewModel.ConfirmEnabled then
			self._confirmButton.AutoButtonColor = viewModel.ConfirmEnabled
		end

		self._closeVisible = viewModel.CloseVisible
		setVisible(self._closeButton, viewModel.CloseVisible)
	else
		self._closeVisible = false
		self._confirmEnabled = false
		self._detail:Hide() -- 선택 창이 닫히면 상세 페이지도 닫는다
	end

	setText(self._openButton, viewModel.OpenButtonText)
	setVisible(self._openButton, viewModel.OpenButtonVisible)
end

-- 패널 아래 한 줄 메시지(선택 결과·불러오는 중 등). 빈 문자열이면 비운다. 언제 지울지는 호출한 쪽이 정한다.
function MonsterSelectView.SetMessage(self: View, text: string)
	if self._destroyed then
		return
	end
	setText(self._message, text)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function MonsterSelectView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
	table.clear(self._cards)
end

return MonsterSelectView
