--!strict
-- [Roblox · 클라이언트] 민간인 정제소 창(View, D-403). 계약: docs/DECISIONS.md D-403, 설정 Config.Ui.Refinery, 문구 Config.Strings.Refinery, 판단 Logic/RefineryUiState.
-- 한 창이 두 모드를 맡는다: "Refinery"(정제소에 다가가 눌렀을 때: 북마크 버튼·기부 금액 줄·해금 목록(모금 진행 막대·기부/소환 버튼)) / "Bookmarks"(차고 창의 '정제소' 탭: 북마크한 정제소별 해금 차량·소환 버튼).
-- 판단은 하지 않는다: 무엇을 보일지는 RefineryController 가 Logic/RefineryUiState 로 계산해 RenderWindow / RenderBookmarks 로 시키고, 서버에 요청을 보내는 일도 컨트롤러가 한다.
--
-- 화면 구성(ScreenGui "Refinery", ResetOnSpawn=false, DisplayOrder = Config.Ui.Refinery.DisplayOrder)
--   UIScale · Backdrop(열려 있을 때만 보이는 어두운 막, 바깥을 누르면 닫는다)
--     Panel(자리·크기 = RefineryUiState.panelRect)
--       Content(세로 목록): Title · TabRow(차고|개조|정제소 — Bookmarks 모드에서만) · Message · ActionRow(북마크 버튼·체력 글자 — Refinery 모드) · StepRow(기부 금액 버튼 — Refinery 모드) ·
--         Scroll(줄: Header_<묶음>·Row_<차량 ID>·Section_<정제소>·Mark_<정제소>_<차량> — 키가 같으면 제자리에서 갱신하고 없어진 줄만 지운다) · Footer(Hint · Close)
-- 차량 줄을 누르면(Row_/Mark_) 상세 정보 페이지(ItemDetailView, D-396 — 상점 상세 재사용)가 목록 칸을 대신 차지한다(행동 버튼 = 그 줄의 기부/소환 버튼).
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 눌러도 되는지는 표시일 뿐(서버가 다시 검증한다).
-- 공개 신호(Util/Signal): ClosePressed · BookmarkPressed · StepPressed(amount) · DonatePressed(vehicleId) · SummonPressed(refineryId, vehicleId) · UnbookmarkPressed(refineryId) · TabPressed(tab "Garage"|"Mods")
-- 공개: new · SetMode(mode) · SetOpen(open) · RenderWindow(vm) · RenderBookmarks(vm) · SetLayout(screen, isTouch) · Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RefineryUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RefineryUiState"))
local ItemDetailView = require(script.Parent:WaitForChild("ItemDetailView"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.Refinery · Ui.ModTab · Platform · Strings 를 읽는다
}

export type ScreenSize = { w: number, h: number }

type RowView = {
	Key: string,
	Kind: string,
	Frame: GuiObject,
	Name: TextLabel?,
	Status: TextLabel?,
	Button: TextButton?,
	Fill: Frame?,
	Back: Frame?,
	VehicleId: string?,
	RefineryId: string?,
	Action: string?,
	Enabled: boolean,
}

type ViewFields = {
	ClosePressed: Signal.Signal,
	BookmarkPressed: Signal.Signal,
	StepPressed: Signal.Signal,
	DonatePressed: Signal.Signal,
	SummonPressed: Signal.Signal,
	UnbookmarkPressed: Signal.Signal,
	TabPressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_config: any,
	_ui: any,
	_modUi: any,
	_strings: any,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: Frame,
	_panel: Frame,
	_title: TextLabel,
	_tabRow: Frame,
	_tabs: { [string]: TextButton },
	_message: TextLabel,
	_actionRow: Frame,
	_bookmarkButton: TextButton,
	_hpLabel: TextLabel,
	_stepRow: Frame,
	_stepLabel: TextLabel,
	_stepButtons: { TextButton },
	_scroll: ScrollingFrame,
	_hint: TextLabel,
	_close: TextButton,
	_detail: ItemDetailView.View,
	_palette: { [string]: Color3 },
	_rows: { [string]: RowView },
	_mode: string,
	_open: boolean,
	_rowCount: number,
	_screen: ScreenSize?,
	_destroyed: boolean,
}

local RefineryView = {}
RefineryView.__index = RefineryView

export type View = typeof(setmetatable({} :: ViewFields, RefineryView))

local GUI_NAME = "Refinery"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham
local MODE_REFINERY = "Refinery"
local MODE_BOOKMARKS = "Bookmarks"
local ROW_INNER = 12 -- 줄 안쪽 여백(px)

local function numberOf(tbl: any, key: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(
		type(value) == "number" and value == value,
		"RefineryView: Config.Ui.Refinery." .. key .. " 는 숫자여야 한다"
	)
	return value
end

local function pairOf(tbl: any, key: string): (number, number)
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"RefineryView: Config.Ui.Refinery." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(tbl: any, key: string): Color3
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(
		type(value) == "table"
			and type(value[1]) == "number"
			and type(value[2]) == "number"
			and type(value[3]) == "number",
		"RefineryView: Config.Ui.Refinery." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(value[1], value[2], value[3])
end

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

local function addCorner(target: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = target
end

local function newLabel(name: string, font: Enum.Font, size: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Active = false
	label.Font = font
	label.TextSize = size
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = ""
	return label
end

local function newButton(name: string, font: Enum.Font, size: number, background: Color3, text: Color3): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Active = true
	button.Font = font
	button.TextSize = size
	button.TextColor3 = text
	button.BackgroundColor3 = background
	button.Text = ""
	return button
end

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

-- 막·패널·스크롤의 자리와 크기를 정한다(RefineryUiState.panelRect / tabRects).
local function relayout(self: View)
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return
	end
	self._backdrop.Size = UDim2.fromScale(1 / scale, 1 / scale)
	local screen = logicalScreen(self)
	if screen == nil then
		return
	end
	local ui = self._ui
	local padding = numberOf(ui, "Padding")
	local rect = RefineryUiState.panelRect(ui, screen, self._rowCount)
	self._panel.Position = UDim2.fromOffset(rect.x, rect.y)
	self._panel.Size = UDim2.fromOffset(rect.w, rect.h)

	local _, closeHeight = pairOf(ui, "CloseButtonSize")
	local bookmarks = self._mode == MODE_BOOKMARKS
	local fixed = 2 * padding + numberOf(ui, "TitleHeight") + numberOf(ui, "MessageHeight") + closeHeight
	local items = 4 -- 제목·메시지·스크롤·아래 줄
	if bookmarks then
		fixed += numberOf(ui, "TabHeight")
		items += 1
	else
		fixed += numberOf(ui, "StepsHeight") + numberOf(ui, "TabHeight") -- 기부 금액 줄 + 북마크 줄(탭 줄 높이와 같은 높이)
		items += 2
	end
	fixed += (items - 1) * padding
	self._scroll.Size = UDim2.new(1, 0, 0, math.max(0, rect.h - fixed))

	-- 탭 버튼 셋(Bookmarks 모드): 탭 줄 안의 자리
	local tabRects = RefineryUiState.tabRects(ui, self._modUi, { x = 0, y = 0, w = rect.w, h = rect.h })
	local rowTop = padding + numberOf(ui, "TitleHeight") + padding
	for name, button in self._tabs do
		local tabRect = tabRects[name]
		button.Position = UDim2.fromOffset(tabRect.x - padding, tabRect.y - rowTop)
		button.Size = UDim2.fromOffset(tabRect.w, tabRect.h)
	end
end

----------------------------------------------------------------------
-- 줄 만들기·갱신
----------------------------------------------------------------------

local function newRow(self: View, row: any, order: number): RowView
	local ui, palette = self._ui, self._palette
	local frame: GuiObject
	local view: RowView = { Key = row.Key, Kind = row.Kind, Frame = frame :: any, Enabled = false }
	if row.Kind == "Header" or row.Kind == "Section" or row.Kind == "Empty" then
		local height = if row.Kind == "Empty" then numberOf(ui, "HeaderHeight") else numberOf(ui, "HeaderHeight")
		local holder = Instance.new("Frame")
		holder.Name = row.Key
		holder.BackgroundTransparency = 1
		holder.BorderSizePixel = 0
		holder.LayoutOrder = order
		holder.Size = UDim2.new(1, 0, 0, height)
		local label = newLabel(
			"Text",
			if row.Kind == "Empty" then FONT_REGULAR else FONT_BOLD,
			numberOf(ui, "HeaderTextSize"),
			if row.Kind == "Empty" then palette.TextDisabled else palette.Text
		)
		label.Size = UDim2.new(1, -170, 1, 0)
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.Parent = holder
		view.Name = label
		if row.Kind == "Section" then
			local width, buttonHeight = pairOf(ui, "BookmarkButtonSize")
			local button =
				newButton("Unbookmark", FONT_BOLD, numberOf(ui, "ButtonTextSize") - 4, palette.Button, palette.Text)
			button.AnchorPoint = Vector2.new(1, 0.5)
			button.Position = UDim2.fromScale(1, 0.5)
			button.Size = UDim2.fromOffset(width, math.min(buttonHeight, numberOf(ui, "HeaderHeight")))
			addCorner(button, numberOf(ui, "CornerRadius"))
			button.Parent = holder
			view.Button = button
			self._janitor:Add(button.Activated:Connect(function()
				if not self._destroyed and view.RefineryId ~= nil then
					self.UnbookmarkPressed:Fire(view.RefineryId)
				end
			end))
		end
		view.Frame = holder
		holder.Parent = self._scroll
		return view
	end

	-- 차량 줄(Row_ / Mark_)
	local rowFrame = Instance.new("TextButton")
	rowFrame.Name = row.Key
	rowFrame.Text = ""
	rowFrame.AutoButtonColor = false
	rowFrame.BorderSizePixel = 0
	rowFrame.Active = true
	rowFrame.LayoutOrder = order
	rowFrame.BackgroundColor3 = palette.Row
	rowFrame.Size = UDim2.new(1, 0, 0, numberOf(ui, "RowHeight"))
	addCorner(rowFrame, numberOf(ui, "CornerRadius"))
	local buttonWidth, buttonHeight = pairOf(ui, "ButtonSize")
	local name = newLabel("Name", FONT_BOLD, numberOf(ui, "NameTextSize"), palette.Text)
	name.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER / 2)
	name.Size = UDim2.new(1, -(buttonWidth + 3 * ROW_INNER), 0, 30)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.Parent = rowFrame
	local status = newLabel("Status", FONT_REGULAR, numberOf(ui, "DescTextSize"), palette.Text)
	status.Position = UDim2.fromOffset(ROW_INNER, 36)
	status.Size = UDim2.new(1, -(buttonWidth + 3 * ROW_INNER), 0, 24)
	status.TextTruncate = Enum.TextTruncate.AtEnd
	status.Parent = rowFrame
	local back = Instance.new("Frame")
	back.Name = "ProgressBack"
	back.BorderSizePixel = 0
	back.BackgroundColor3 = palette.ProgressBack
	back.Position = UDim2.new(0, ROW_INNER, 1, -(ROW_INNER / 2 + numberOf(ui, "ProgressHeight")))
	back.Size = UDim2.new(1, -(buttonWidth + 3 * ROW_INNER), 0, numberOf(ui, "ProgressHeight"))
	back.Parent = rowFrame
	local fill = Instance.new("Frame")
	fill.Name = "ProgressFill"
	fill.BorderSizePixel = 0
	fill.BackgroundColor3 = palette.Progress
	fill.Size = UDim2.fromScale(0, 1)
	fill.Parent = back
	local button = newButton("Action", FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.Button, palette.Text)
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -ROW_INNER, 0.5, 0)
	button.Size = UDim2.fromOffset(buttonWidth, buttonHeight)
	button.TextWrapped = true
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Parent = rowFrame
	local hint = ItemDetailView.newHint(self._config, "DetailHint")
	hint.AnchorPoint = Vector2.new(1, 0)
	hint.Position = UDim2.new(1, -ROW_INNER, 0, 0)
	hint.Parent = rowFrame

	view.Frame = rowFrame
	view.Name = name
	view.Status = status
	view.Button = button
	view.Fill = fill
	view.Back = back
	local function press()
		if view.Enabled and not self._destroyed then
			if view.Kind == "Vehicle" and view.Action == "Donate" and view.VehicleId ~= nil then
				self.DonatePressed:Fire(view.VehicleId)
			elseif view.VehicleId ~= nil then
				self.SummonPressed:Fire(view.RefineryId, view.VehicleId)
			end
		end
	end
	self._janitor:Add(button.Activated:Connect(press))
	self._janitor:Add(rowFrame.Activated:Connect(function()
		if self._destroyed or view.VehicleId == nil then
			return
		end
		self._detail:Show(nil, view.VehicleId, {
			Text = button.Text,
			Enabled = view.Enabled,
			Press = press,
		})
	end))
	rowFrame.Parent = self._scroll
	return view
end

local function applyRow(self: View, view: RowView, row: any, order: number)
	local palette = self._palette
	view.Frame.LayoutOrder = order
	view.VehicleId = row.VehicleId
	view.RefineryId = row.RefineryId
	view.Action = row.Action
	if row.Kind == "Header" or row.Kind == "Empty" then
		if view.Name ~= nil then
			setText(view.Name, row.Text)
		end
		return
	end
	if row.Kind == "Section" then
		if view.Name ~= nil then
			setText(view.Name, row.Text)
		end
		local button = view.Button
		if button ~= nil then
			setVisible(button, row.ButtonVisible == true)
			setText(button, row.ButtonText)
		end
		return
	end
	view.Enabled = row.ButtonEnabled == true
	if view.Name ~= nil then
		setText(view.Name, row.Name)
	end
	if view.Status ~= nil then
		setText(view.Status, row.StatusText)
	end
	local button = view.Button
	if button ~= nil then
		setText(button, row.ButtonText)
		setColor(button, if view.Enabled then palette.Button else palette.ButtonDisabled)
		button.TextColor3 = if view.Enabled then palette.Text else palette.TextDisabled
	end
	local percent = if type(row.Percent) == "number" then row.Percent else 0
	if view.Back ~= nil and view.Fill ~= nil then
		setVisible(view.Back, row.Percent ~= nil)
		view.Fill.Size = UDim2.fromScale(math.clamp(percent / 100, 0, 1), 1)
	end
	setColor(view.Frame, if row.Unlocked == true then palette.UnlockedRow else palette.Row)
end

-- 줄 목록을 키로 맞춘다: 있는 줄은 갱신하고, 새 줄은 만들고, 없어진 줄은 지운다.
local function syncRows(self: View, rows: { any })
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		seen[row.Key] = true
		local view = self._rows[row.Key]
		if view == nil or view.Kind ~= row.Kind then
			if view ~= nil then
				view.Frame:Destroy()
			end
			view = newRow(self, row, index)
			self._rows[row.Key] = view
		end
		applyRow(self, view, row, index)
	end
	for key, view in self._rows do
		if not seen[key] then
			view.Frame:Destroy()
			self._rows[key] = nil
		end
	end
	self._rowCount = #rows
end

local function setMessage(self: View, vm: any)
	local palette = self._palette
	setText(self._message, if vm.MessageText ~= nil then vm.MessageText else "")
	self._message.TextColor3 = if vm.MessageIsError then palette.ErrorText else palette.Text
end

----------------------------------------------------------------------
-- 만들기
----------------------------------------------------------------------

function RefineryView.new(options: Options): View
	local config: any = options.Config
	local ui: any = if type(config) == "table" and type(config.Ui) == "table" then config.Ui.Refinery else nil
	local modUi: any = if type(config) == "table" and type(config.Ui) == "table" then config.Ui.ModTab else nil
	assert(type(ui) == "table", "RefineryView: Config.Ui.Refinery 가 없다")
	assert(type(modUi) == "table", "RefineryView: Config.Ui.ModTab 이 없다")
	local strings: any = if type(config.Strings) == "table" then config.Strings.Refinery else nil
	assert(
		type(strings) == "table" and type(strings.Window) == "table",
		"RefineryView: Config.Strings.Refinery.Window 가 없다"
	)
	local janitor = Janitor.new()

	local palette: { [string]: Color3 } = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		UnlockedRow = colorOf(ui, "UnlockedRowColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Step = colorOf(ui, "StepColor"),
		StepSelected = colorOf(ui, "StepSelectedColor"),
		Progress = colorOf(ui, "ProgressColor"),
		ProgressBack = colorOf(ui, "ProgressBackColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
		ErrorText = colorOf(ui, "ErrorTextColor"),
		TabActive = colorOf(modUi, "TabActiveColor"),
		TabInactive = colorOf(modUi, "TabInactiveColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	local platform: any = config.Platform
	local entry: any = if UserInputService.TouchEnabled then platform.Mobile else platform.Pc
	uiScale.Scale = if type(entry) == "table"
			and type(entry.UiScale) == "number"
			and entry.UiScale > 0
		then entry.UiScale
		else 1
	uiScale.Parent = gui

	local backdrop = Instance.new("TextButton") -- 바깥을 누르면 닫는다(뒤쪽 3D 화면으로 입력이 새지 않게 막는 역할도 한다)
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BorderSizePixel = 0
	backdrop.Active = true
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = numberOf(ui, "BackdropTransparency")
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.Visible = false
	backdrop.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.BorderSizePixel = 0
	panel.Active = true -- 패널 안을 눌러도 막으로 전달되지 않는다
	panel.BackgroundColor3 = palette.Panel
	addCorner(panel, cornerRadius)
	panel.Parent = backdrop

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(padding, padding)
	content.Size = UDim2.new(1, -2 * padding, 1, -2 * padding)
	content.Parent = panel
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, padding)
	list.Parent = content

	local title = newLabel("Title", FONT_BOLD, numberOf(ui, "TitleTextSize"), palette.Text)
	title.LayoutOrder = 1
	title.Size = UDim2.new(1, 0, 0, numberOf(ui, "TitleHeight"))
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Parent = content

	local tabRow = Instance.new("Frame")
	tabRow.Name = "TabRow"
	tabRow.LayoutOrder = 2
	tabRow.BackgroundTransparency = 1
	tabRow.BorderSizePixel = 0
	tabRow.Size = UDim2.new(1, 0, 0, numberOf(ui, "TabHeight"))
	tabRow.Visible = false
	tabRow.Parent = content
	local tabs: { [string]: TextButton } = {}
	for _, name in { "Garage", "Mods", "Refinery" } do
		local button =
			newButton("Tab" .. name, FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.TabInactive, palette.Text)
		addCorner(button, cornerRadius)
		button.Parent = tabRow
		tabs[name] = button
	end

	local message = newLabel("Message", FONT_REGULAR, numberOf(ui, "DescTextSize"), palette.Text)
	message.LayoutOrder = 3
	message.Size = UDim2.new(1, 0, 0, numberOf(ui, "MessageHeight"))
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = content

	local actionRow = Instance.new("Frame")
	actionRow.Name = "ActionRow"
	actionRow.LayoutOrder = 4
	actionRow.BackgroundTransparency = 1
	actionRow.BorderSizePixel = 0
	actionRow.Size = UDim2.new(1, 0, 0, numberOf(ui, "TabHeight"))
	actionRow.Parent = content
	local bookmarkWidth, bookmarkHeight = pairOf(ui, "BookmarkButtonSize")
	local bookmarkButton =
		newButton("Bookmark", FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.Button, palette.Text)
	bookmarkButton.Size = UDim2.fromOffset(bookmarkWidth, bookmarkHeight)
	addCorner(bookmarkButton, cornerRadius)
	bookmarkButton.Parent = actionRow
	local hpLabel = newLabel("Hp", FONT_REGULAR, numberOf(ui, "DescTextSize"), palette.Text)
	hpLabel.Position = UDim2.fromOffset(bookmarkWidth + padding, 0)
	hpLabel.Size = UDim2.new(1, -(bookmarkWidth + padding), 1, 0)
	hpLabel.Parent = actionRow

	local stepRow = Instance.new("Frame")
	stepRow.Name = "StepRow"
	stepRow.LayoutOrder = 5
	stepRow.BackgroundTransparency = 1
	stepRow.BorderSizePixel = 0
	stepRow.Size = UDim2.new(1, 0, 0, numberOf(ui, "StepsHeight"))
	stepRow.Parent = content
	local stepLabel = newLabel("StepsLabel", FONT_BOLD, numberOf(ui, "DescTextSize"), palette.Text)
	stepLabel.Size = UDim2.fromOffset(120, numberOf(ui, "StepsHeight"))
	stepLabel.Parent = stepRow

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.LayoutOrder = 6
	scroll.Size = UDim2.fromScale(1, 0) -- 높이는 relayout 이 정한다
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = content
	local scrollList = Instance.new("UIListLayout")
	scrollList.SortOrder = Enum.SortOrder.LayoutOrder
	scrollList.Padding = UDim.new(0, numberOf(ui, "RowGap"))
	scrollList.Parent = scroll

	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.LayoutOrder = 7
	footer.BackgroundTransparency = 1
	footer.BorderSizePixel = 0
	local closeWidth, closeHeight = pairOf(ui, "CloseButtonSize")
	footer.Size = UDim2.new(1, 0, 0, closeHeight)
	footer.Parent = content
	local hint = newLabel("Hint", FONT_REGULAR, numberOf(ui, "DescTextSize"), palette.TextDisabled)
	hint.TextWrapped = true
	hint.TextScaled = true
	hint.Size = UDim2.new(1, -(closeWidth + padding), 1, 0)
	local hintLimit = Instance.new("UITextSizeConstraint")
	hintLimit.MaxTextSize = numberOf(ui, "DescTextSize")
	hintLimit.Parent = hint
	hint.Parent = footer
	local closeButton = newButton("Close", FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.Button, palette.Text)
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.fromScale(1, 0)
	closeButton.Size = UDim2.fromOffset(closeWidth, closeHeight)
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = footer

	local detail = ItemDetailView.new({ Slot = scroll, Config = config, Name = "RefineryItemDetail" })
	janitor:Add(detail)

	local self: View = setmetatable({
		ClosePressed = Signal.new(),
		BookmarkPressed = Signal.new(),
		StepPressed = Signal.new(),
		DonatePressed = Signal.new(),
		SummonPressed = Signal.new(),
		UnbookmarkPressed = Signal.new(),
		TabPressed = Signal.new(),
		_janitor = janitor,
		_config = config,
		_ui = ui,
		_modUi = modUi,
		_strings = strings,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_title = title,
		_tabRow = tabRow,
		_tabs = tabs,
		_message = message,
		_actionRow = actionRow,
		_bookmarkButton = bookmarkButton,
		_hpLabel = hpLabel,
		_stepRow = stepRow,
		_stepLabel = stepLabel,
		_stepButtons = {},
		_scroll = scroll,
		_hint = hint,
		_close = closeButton,
		_detail = detail,
		_palette = palette,
		_rows = {},
		_mode = MODE_REFINERY,
		_open = false,
		_rowCount = 0,
		_screen = nil,
		_destroyed = false,
	}, RefineryView)

	for _, signal in
		{
			self.ClosePressed,
			self.BookmarkPressed,
			self.StepPressed,
			self.DonatePressed,
			self.SummonPressed,
			self.UnbookmarkPressed,
			self.TabPressed,
		}
	do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end
	janitor:Add(closeButton.Activated:Connect(function()
		if not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		if not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(bookmarkButton.Activated:Connect(function()
		if not self._destroyed then
			self.BookmarkPressed:Fire()
		end
	end))
	for tabName, button in tabs do
		janitor:Add(button.Activated:Connect(function()
			if not self._destroyed and tabName ~= "Refinery" then
				self.TabPressed:Fire(tabName)
			end
		end))
	end
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))

	local previous = options.Parent:FindFirstChild(GUI_NAME)
	if previous ~= nil then
		previous:Destroy()
	end
	gui.Parent = options.Parent
	relayout(self)
	return self
end

----------------------------------------------------------------------
-- 공개
----------------------------------------------------------------------

local TAB_TEXT_KEYS = { Garage = "TabGarage", Mods = "TabMods" }

function RefineryView.SetMode(self: View, mode: string)
	if self._destroyed or (mode ~= MODE_REFINERY and mode ~= MODE_BOOKMARKS) or self._mode == mode then
		return
	end
	self._mode = mode
	self._detail:Hide()
	for key, view in self._rows do
		view.Frame:Destroy()
		self._rows[key] = nil
	end
	self._rowCount = 0
	local bookmarks = mode == MODE_BOOKMARKS
	setVisible(self._tabRow, bookmarks)
	setVisible(self._actionRow, not bookmarks)
	setVisible(self._stepRow, not bookmarks)
	local palette = self._palette
	local modStrings: any = self._config.Strings.Mod
	for name, button in self._tabs do
		if name == "Refinery" then
			setText(button, self._strings.Window.TabRefinery)
			setColor(button, palette.TabActive)
		else
			local key = TAB_TEXT_KEYS[name]
			setText(
				button,
				if type(modStrings) == "table" and type(modStrings[key]) == "string" then modStrings[key] else name
			)
			setColor(button, palette.TabInactive)
		end
	end
	relayout(self)
end

function RefineryView.SetOpen(self: View, open: boolean)
	if self._destroyed then
		return
	end
	self._open = open
	if not open then
		self._detail:Hide()
	end
	setVisible(self._backdrop, open)
	relayout(self)
end

-- 정제소 모드 그리기. vm = RefineryUiState.windowCompute 결과
function RefineryView.RenderWindow(self: View, vm: any)
	if self._destroyed then
		return
	end
	local palette = self._palette
	setText(self._title, vm.Title)
	setMessage(self, vm)
	setText(self._hint, vm.HintText)
	setText(self._close, vm.CloseText)
	setText(self._bookmarkButton, vm.BookmarkText)
	setColor(self._bookmarkButton, if vm.BookmarkEnabled then palette.Button else palette.ButtonDisabled)
	self._bookmarkButton.TextColor3 = if vm.BookmarkEnabled then palette.Text else palette.TextDisabled
	setText(self._hpLabel, vm.HpText)
	setText(self._stepLabel, vm.StepsLabel)
	-- 기부 금액 버튼(없는 만큼 만들고 값·색을 맞춘다)
	local stepWidth, stepHeight = pairOf(self._ui, "StepButtonSize")
	for index, step in vm.StepRows do
		local button = self._stepButtons[index]
		if button == nil then
			button = newButton(
				"Step" .. index,
				FONT_BOLD,
				numberOf(self._ui, "ButtonTextSize") - 4,
				palette.Step,
				palette.Text
			)
			addCorner(button, numberOf(self._ui, "CornerRadius"))
			button.Size = UDim2.fromOffset(stepWidth, stepHeight)
			button.Position = UDim2.fromOffset(
				128 + (index - 1) * (stepWidth + 8),
				(numberOf(self._ui, "StepsHeight") - stepHeight) / 2
			)
			button.Parent = self._stepRow
			local amount = step.Amount
			self._janitor:Add(button.Activated:Connect(function()
				if not self._destroyed then
					self.StepPressed:Fire(amount)
				end
			end))
			self._stepButtons[index] = button
		end
		setText(button, step.Text)
		setColor(button, if step.Selected then palette.StepSelected else palette.Step)
	end
	syncRows(self, vm.Rows)
	relayout(self)
end

-- 소환 탭(북마크) 모드 그리기. vm = RefineryUiState.bookmarksCompute 결과
function RefineryView.RenderBookmarks(self: View, vm: any)
	if self._destroyed then
		return
	end
	setText(self._title, vm.Title)
	setMessage(self, vm)
	setText(self._hint, vm.HintText)
	setText(self._close, vm.CloseText)
	syncRows(self, vm.Rows)
	relayout(self)
end

-- 화면 크기를 알려 준다(실제 px). View 가 UIScale 로 나눈 "배율 적용 전 px" 로 순수 규칙에 넘긴다.
function RefineryView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	local platform: any = self._config.Platform
	local entry: any = if isTouch then platform.Mobile else platform.Pc
	if type(entry) == "table" and type(entry.UiScale) == "number" and entry.UiScale > 0 then
		self._uiScale.Scale = entry.UiScale
	end
	self._screen = screen
	relayout(self)
end

function RefineryView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._open = false
	self._janitor:Cleanup()
	table.clear(self._rows)
end

return RefineryView
