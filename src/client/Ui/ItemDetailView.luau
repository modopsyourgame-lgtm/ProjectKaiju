--!strict
-- [Roblox · 클라이언트] 상세 정보 페이지(View, D-396). 상점·차량 소환·차고·괴수 선택 화면이 모두 이 한 컴포넌트를 쓴다.
-- 판단은 하지 않는다: 줄 목록은 Logic/ItemDetail(src/shared/ItemDetailSource 를 거쳐)이 만들고, 이 View 는 그 줄을 구역·무장 묶음으로 그리고 스크롤하게 만들 뿐이다.
--
-- 동작: 화면의 목록 칸(Slot, 보통 ScrollingFrame)을 눌러 항목을 고르면 그 칸을 같은 크기·같은 자리의 상세 페이지가 대신 차지한다(목록은 잠깐 숨는다).
--   제목 줄(맨 위): [← 목록] 항목 이름 [구매·소환 같은 행동 버튼]  — 터치 대상은 모두 44px 이상(Config.ItemDetail.Ui.HeaderHeight).
--   그 아래는 ScrollingFrame(터치로 밀어서 스크롤, 긴 무장 목록도 읽힌다): 구역 제목(기본·이동 속도·무장·효과·기능) → 줄(라벨 | 값). 무장은 무장 이름 아래에 사거리·피해·탑재량·좌석 줄이 한 묶음이다.
--   제목·머리글·칸 밖의 다른 버튼(창 제목·닫기·탭)은 건드리지 않는다. 목록 칸만 바뀌므로 창의 다른 레이아웃은 밀리지 않는다.
--   행동 버튼 = 목록 줄에 있는 구매·소환 버튼을 그대로 비춘다(글자·눌러도 되는지·누르면 같은 일). 서버 판정은 그대로이고 이 버튼은 편의다.
--
-- Slot 의 부모가 UIListLayout 이어도 되고(같은 LayoutOrder 로 같은 자리에 들어간다) 아니어도 된다(Position·Size 를 따라간다). Slot 이 숨겨지거나 창이 닫히면 상세도 닫힌다.
-- 공개: new · Show(kind, id, action?) · SetAction(action?) · Hide() · IsOpen() · SelectedId() · Destroy() / 신호: Opened(kind, id) · Closed()
-- 읽는 설정: Config.ItemDetail.Ui(크기·색·글자), Config.Strings.ItemDetail(문구). 수치는 코드에 두지 않는다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ItemDetailSource = require(Shared:WaitForChild("ItemDetailSource"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

export type Action = {
	Text: string, -- 버튼 글자(목록 줄의 같은 버튼과 같다)
	Enabled: boolean, -- 지금 눌러도 되는가
	Press: () -> (), -- 누르면 목록 줄 버튼과 같은 일을 한다
}

export type Options = {
	Slot: GuiObject, -- 이 칸을 대신 차지한다(목록)
	Config: any, -- 집계 Config(ItemDetail 설정과 Strings 를 읽고, 상세 정보 계산에도 쓴다)
	Name: string?, -- 상세 페이지 Frame 이름(한 화면에 둘 이상일 때 구분한다. 기본 "ItemDetail")
}

type ViewFields = {
	Opened: Signal.Signal,
	Closed: Signal.Signal,

	_janitor: Janitor.Janitor,
	_slot: GuiObject,
	_config: any,
	_ui: any,
	_strings: any,
	_frame: Frame,
	_title: TextLabel,
	_back: TextButton,
	_actionButton: TextButton,
	_scroll: ScrollingFrame,
	_palette: { [string]: Color3 },
	_nodes: { Instance }, -- 내용으로 만든 화면 요소(다시 그릴 때 지운다)
	_open: boolean,
	_kind: string?,
	_id: string?,
	_action: Action?,
	_hidSlot: boolean, -- 이 View 가 목록 칸을 숨겼다(닫을 때 되돌린다)
	_slotVisible: boolean?, -- 이 View 가 마지막으로 정해 둔(또는 열 때 본) 목록 칸의 Visible. 신호가 이 값과 다르면 호스트가 바꾼 것이다
	_destroyed: boolean,
}

local ItemDetailView = {}
ItemDetailView.__index = ItemDetailView

export type View = typeof(setmetatable({} :: ViewFields, ItemDetailView))

local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham

local FRAME_NAME = "ItemDetail"
local LOG_TAG = "ItemDetail"

----------------------------------------------------------------------
-- Config 읽기
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "ItemDetailView: Config.ItemDetail.Ui." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"ItemDetailView: Config.ItemDetail.Ui." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function stringOf(strings: any, key: string): string
	local value = strings[key]
	assert(
		type(value) == "string",
		"ItemDetailView: Config.Strings.ItemDetail." .. key .. " 는 문자열이어야 한다"
	)
	return value
end

----------------------------------------------------------------------
-- Instance 도우미
----------------------------------------------------------------------

local function addCorner(parent: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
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
	label.TextYAlignment = Enum.TextYAlignment.Top
	label.TextWrapped = true
	label.Text = ""
	return label
end

local function newButton(name: string, textSize: number, background: Color3, text: Color3): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Font = FONT_BOLD
	button.TextSize = textSize
	button.BackgroundColor3 = background
	button.TextColor3 = text
	button.TextWrapped = true
	button.Text = ""
	return button
end

local function newBox(name: string, order: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.LayoutOrder = order
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	return frame
end

local function addList(parent: Instance, gap: number): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, gap)
	layout.Parent = parent
	return layout
end

----------------------------------------------------------------------
-- 목록 줄 안내(상세 보기 힌트): 호스트가 줄 안 어디에 둘지 정한다
----------------------------------------------------------------------

-- '상세 ▸' 안내 글자 칸을 만든다(눌러서 상세를 열 수 있다는 표시, 입력은 받지 않는다). 크기·글자는 Config.ItemDetail.Ui.
function ItemDetailView.newHint(config: any, name: string): TextLabel
	local ui = config.ItemDetail.Ui
	local label = newLabel(name, FONT_REGULAR, numberOf(ui, "HintTextSize"), colorOf(ui, "MutedTextColor"))
	label.TextXAlignment = Enum.TextXAlignment.Right
	label.TextWrapped = false
	label.Size = UDim2.fromOffset(numberOf(ui, "HintWidth"), numberOf(ui, "HintHeight"))
	label.Text = stringOf(config.Strings.ItemDetail, "RowHint")
	return label
end

----------------------------------------------------------------------
-- 내용(줄 목록 → 화면)
----------------------------------------------------------------------

local function clearContent(self: View)
	for _, node in self._nodes do
		node:Destroy()
	end
	table.clear(self._nodes)
end

-- 내용으로 만든 요소를 부모에 붙인다. track = true 면 다시 그릴 때 지우도록 기억한다(스크롤 영역에 바로 붙는 요소)
local function attach(self: View, node: Instance, parent: Instance, track: boolean)
	node.Parent = parent
	if track then
		table.insert(self._nodes, node)
	end
end

-- 줄 하나: 왼쪽 라벨 | 오른쪽 값(둘 다 줄바꿈되면 줄 높이가 자란다)
local function addLine(self: View, parent: Instance, order: number, labelText: string, valueText: string)
	local ui = self._ui
	local palette = self._palette
	local ratio = numberOf(ui, "LabelWidthRatio")
	local gap = numberOf(ui, "LineGap")
	local row = newBox("Line", order)
	row.Size = UDim2.new(1, 0, 0, numberOf(ui, "LineMinHeight"))
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, gap)
	layout.Parent = row

	local label = newLabel("Label", FONT_REGULAR, numberOf(ui, "LineTextSize"), palette.Muted)
	label.LayoutOrder = 1
	label.Size = UDim2.new(ratio, -gap, 0, 0)
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.Text = labelText
	label.Parent = row

	local value = newLabel("Value", FONT_BOLD, numberOf(ui, "LineTextSize"), palette.Text)
	value.LayoutOrder = 2
	value.Size = UDim2.fromScale(1 - ratio, 0)
	value.AutomaticSize = Enum.AutomaticSize.Y
	value.Text = valueText
	value.Parent = row
	attach(self, row, parent, parent == self._scroll)
end

-- 구역 제목
local function addSection(self: View, order: number, text: string)
	local label = newLabel("Section", FONT_BOLD, numberOf(self._ui, "SectionTextSize"), self._palette.Accent)
	label.LayoutOrder = order
	label.Size = UDim2.fromScale(1, 0)
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.Text = text
	attach(self, label, self._scroll, true)
end

-- 무장 한 묶음(이름 + 줄들)
local function newGroup(self: View, order: number, name: string): Frame
	local ui = self._ui
	local box = newBox("Group", order)
	box.BackgroundTransparency = 0
	box.BackgroundColor3 = self._palette.Group
	addCorner(box, numberOf(ui, "CornerRadius"))
	local padding = Instance.new("UIPadding")
	local inset = UDim.new(0, numberOf(ui, "Padding"))
	padding.PaddingTop = inset
	padding.PaddingBottom = inset
	padding.PaddingLeft = inset
	padding.PaddingRight = inset
	padding.Parent = box
	addList(box, numberOf(ui, "LineGap"))
	local title = newLabel("Name", FONT_BOLD, numberOf(ui, "GroupTextSize"), self._palette.Accent)
	title.LayoutOrder = 0
	title.Size = UDim2.fromScale(1, 0)
	title.AutomaticSize = Enum.AutomaticSize.Y
	title.Text = name
	title.Parent = box
	attach(self, box, self._scroll, true)
	return box
end

local function renderContent(self: View, detail: any?)
	clearContent(self)
	local strings = self._strings
	if detail == nil then
		local message = newLabel("Unavailable", FONT_REGULAR, numberOf(self._ui, "LineTextSize"), self._palette.Muted)
		message.Size = UDim2.fromScale(1, 0)
		message.AutomaticSize = Enum.AutomaticSize.Y
		message.Text = stringOf(strings, "Unavailable")
		attach(self, message, self._scroll, true)
		return
	end
	local order = 0
	local section: string? = nil
	local group: string? = nil
	local box: Frame? = nil
	local lineOrder = 0
	for _, line in detail.Lines do
		if line.Section ~= section then
			section = line.Section
			group = nil
			box = nil
			order += 1
			addSection(self, order, self._strings.Sections[line.Section] or "")
		end
		if line.Group ~= nil then
			if line.Group ~= group then
				group = line.Group
				order += 1
				box = newGroup(self, order, line.Group)
				lineOrder = 0
			end
			lineOrder += 1
			addLine(self, box :: Frame, lineOrder, line.Label, line.Value)
		else
			order += 1
			addLine(self, self._scroll, order, line.Label, line.Value)
		end
	end
end

----------------------------------------------------------------------
-- 칸 따라가기·행동 버튼
----------------------------------------------------------------------

-- 상세 페이지를 목록 칸과 같은 자리·크기로 맞춘다
local function syncToSlot(self: View)
	local slot, frame = self._slot, self._frame
	frame.AnchorPoint = slot.AnchorPoint
	frame.Position = slot.Position
	frame.Size = slot.Size
	frame.LayoutOrder = slot.LayoutOrder
	local z = slot.ZIndex
	frame.ZIndex = (if type(z) == "number" then z else 0) + 1
end

local function applyAction(self: View)
	local action = self._action
	local button = self._actionButton
	local palette = self._palette
	if action == nil then
		button.Visible = false
	else
		button.Visible = true
		button.Text = action.Text
		button.BackgroundColor3 = if action.Enabled then palette.Button else palette.ButtonDisabled
		button.TextColor3 = if action.Enabled then palette.Text else palette.TextDisabled
		button.AutoButtonColor = action.Enabled
	end
	-- 제목은 버튼이 차지하지 않은 자리를 쓴다
	local ui = self._ui
	local used = numberOf(ui, "BackWidth") + numberOf(ui, "Padding") * 2
	if action ~= nil then
		used += numberOf(ui, "ActionWidth") + numberOf(ui, "Padding")
	end
	self._title.Size = UDim2.new(1, -used, 1, 0)
end

-- 목록 칸의 Visible 을 우리가 바꾼다. 바꾼 값을 기억해 두면 그 변경 신호(Deferred 로 뒤늦게 와도)를 호스트의 변경과 구별할 수 있다.
-- (예전에는 "지금 우리가 바꾸는 중" 깃발을 썼는데, 게시된 게임의 기본 SignalBehavior 는 Deferred 라서 신호가 깃발을 내린 뒤에 도착해
--  상세를 열자마자 닫고 목록 칸을 숨긴 채 남겼다 — 상점 상세가 안 열리던 버그.)
local function setSlotVisible(self: View, visible: boolean)
	self._slotVisible = visible
	self._slot.Visible = visible
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

function ItemDetailView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.ItemDetail.Ui
	local strings: any = config.Strings.ItemDetail
	local slot = options.Slot
	local parent = slot.Parent
	assert(parent ~= nil, "ItemDetailView: Slot 이 부모에 붙어 있어야 한다")

	local palette: { [string]: Color3 } = {
		Panel = colorOf(ui, "PanelColor"),
		Header = colorOf(ui, "HeaderColor"),
		Group = colorOf(ui, "GroupColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Text = colorOf(ui, "TextColor"),
		Muted = colorOf(ui, "MutedTextColor"),
		Accent = colorOf(ui, "AccentColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
	}
	local padding = numberOf(ui, "Padding")
	local headerHeight = numberOf(ui, "HeaderHeight")
	local radius = numberOf(ui, "CornerRadius")

	local frame = Instance.new("Frame")
	frame.Name = options.Name or FRAME_NAME
	frame.BackgroundColor3 = palette.Panel
	frame.BorderSizePixel = 0
	frame.Active = true -- 아래 목록으로 입력이 새지 않게(숨겨 두지만 만약을 위해)
	frame.Visible = false
	addCorner(frame, radius)

	-- 제목 줄: [← 목록] 이름 [행동 버튼]
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundColor3 = palette.Header
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, headerHeight)
	addCorner(header, radius)
	header.Parent = frame

	local back = newButton("Back", numberOf(ui, "ActionTextSize"), palette.Button, palette.Text)
	back.Size = UDim2.fromOffset(numberOf(ui, "BackWidth"), headerHeight)
	back.Text = stringOf(strings, "Back")
	addCorner(back, radius)
	back.Parent = header

	local title = newLabel("Title", FONT_BOLD, numberOf(ui, "TitleTextSize"), palette.Text)
	title.TextYAlignment = Enum.TextYAlignment.Center
	title.TextWrapped = false
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Position = UDim2.fromOffset(numberOf(ui, "BackWidth") + padding, 0)
	title.Size = UDim2.new(1, -(numberOf(ui, "BackWidth") + padding * 2), 1, 0)
	title.Parent = header

	local actionButton = newButton("Action", numberOf(ui, "ActionTextSize"), palette.Button, palette.Text)
	actionButton.AnchorPoint = Vector2.new(1, 0)
	actionButton.Position = UDim2.fromScale(1, 0)
	actionButton.Size = UDim2.fromOffset(numberOf(ui, "ActionWidth"), headerHeight)
	actionButton.Visible = false
	addCorner(actionButton, radius)
	actionButton.Parent = header

	-- 스크롤 영역: 제목 줄 아래부터 끝까지(터치로 밀어서 스크롤)
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "DetailScroll"
	scroll.Position = UDim2.fromOffset(0, headerHeight + padding)
	scroll.Size = UDim2.new(1, 0, 1, -(headerHeight + padding))
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = frame
	addList(scroll, numberOf(ui, "SectionGap"))

	local janitor = Janitor.new()
	janitor:Add(frame)
	local self: View = setmetatable({
		Opened = Signal.new(),
		Closed = Signal.new(),
		_janitor = janitor,
		_slot = slot,
		_config = config,
		_ui = ui,
		_strings = strings,
		_frame = frame,
		_title = title,
		_back = back,
		_actionButton = actionButton,
		_scroll = scroll,
		_palette = palette,
		_nodes = {},
		_open = false,
		_kind = nil,
		_id = nil,
		_action = nil,
		_hidSlot = false,
		_slotVisible = nil,
		_destroyed = false,
	}, ItemDetailView)

	janitor:Add(back.Activated:Connect(function()
		self:Hide()
	end))
	janitor:Add(actionButton.Activated:Connect(function()
		local action = self._action
		if action ~= nil and action.Enabled and not self._destroyed then
			action.Press()
		end
	end))
	for _, property in { "Position", "Size", "AnchorPoint", "LayoutOrder", "ZIndex" } do
		janitor:Add(slot:GetPropertyChangedSignal(property):Connect(function()
			syncToSlot(self)
		end))
	end
	janitor:Add(slot:GetPropertyChangedSignal("Visible"):Connect(function()
		-- 호스트가 목록 칸을 다시 보이거나 숨겼다(탭 전환 등): 상세는 닫는다. 우리가 정한 값과 같으면 우리가 한 변경(또는 이미 반영된 값)이라 무시한다.
		-- 신호가 즉시(Immediate)든 뒤늦게(Deferred)든 같은 결과여야 하므로, 깃발이 아니라 "우리가 정한 값과 지금 값이 다른가"로 판단한다.
		if self._open and slot.Visible ~= self._slotVisible then
			self._hidSlot = false
			self:Hide()
		end
	end))
	janitor:Add(function()
		self.Opened:DisconnectAll()
		self.Closed:DisconnectAll()
	end)

	frame.Parent = parent
	syncToSlot(self)
	applyAction(self)
	return self
end

-- 항목의 상세 정보를 보인다. 목록 칸은 숨는다. action = 목록 줄의 구매·소환 버튼을 비춘 행동 버튼(없으면 숨긴다).
function ItemDetailView.Show(self: View, kind: string?, id: string, action: Action?)
	if self._destroyed then
		return
	end
	-- 상세 정보를 만들다 오류가 나도 목록·구매·소환은 그대로여야 한다: 오류는 경고로 남기고 정보 없음 페이지를 보인다.
	local ok, built = pcall(ItemDetailSource.build, self._config, kind, id)
	local detail: any? = nil
	if ok then
		detail = built
	else
		Log.warn(LOG_TAG, "%s 상세 정보를 만들지 못했다: %s", id, tostring(built))
	end
	self._kind, self._id = kind, id
	self._title.Text = if detail ~= nil then detail.Name else id
	renderContent(self, detail)
	self._scroll.CanvasPosition = Vector2.zero
	self._action = action
	applyAction(self)
	syncToSlot(self)
	if not self._open then
		self._open = true
		self._frame.Visible = true
		self._slotVisible = self._slot.Visible
		if self._slot.Visible then
			self._hidSlot = true
			setSlotVisible(self, false)
		end
	end
	self.Opened:Fire(kind, id)
end

-- 행동 버튼을 바꾼다(목록 줄 버튼의 글자·활성이 바뀔 때). 열려 있지 않으면 아무 일도 없다.
function ItemDetailView.SetAction(self: View, action: Action?)
	if self._destroyed or not self._open then
		return
	end
	self._action = action
	applyAction(self)
end

-- 상세를 닫고 목록 칸을 되돌린다.
function ItemDetailView.Hide(self: View)
	if self._destroyed or not self._open then
		return
	end
	self._open = false
	self._frame.Visible = false
	self._action = nil
	self._kind, self._id = nil, nil
	if self._hidSlot then
		self._hidSlot = false
		setSlotVisible(self, true)
	end
	self.Closed:Fire()
end

function ItemDetailView.IsOpen(self: View): boolean
	return self._open and not self._destroyed
end

-- 지금 보고 있는 항목 ID(닫혀 있으면 nil)
function ItemDetailView.SelectedId(self: View): string?
	return if self._open then self._id else nil
end

function ItemDetailView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._open = false
	self._janitor:Cleanup()
end

return ItemDetailView
