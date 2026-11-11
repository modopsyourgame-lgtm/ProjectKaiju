--!strict
-- [Roblox · 클라이언트] 무전 패널(View). ScreenGui 를 코드로 만들고(에셋 불필요) RadioUiState.PanelModel 대로 튜닝·클랜 채널·송신 대상·채팅 대상·음성 상태를 그린다. 계약: docs/stages/stage-11.md §3.8, 결정 D-299·D-300.
-- 판단은 하지 않는다: 무엇을 보일지(PanelModel)는 Logic/RadioUiState.compute 가, 패널 자리는 RadioUiState.panelRect 가, 서버 요청은 RadioController 가 한다.
-- 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·좁은 화면 배치 적용만 맡는다. 비활성 버튼은 누르면 아무 일도 없다(표시일 뿐, 판정은 서버).
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "RadioPanel"  (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = Config.Ui.Radio.DisplayOrder)
--     UIScale               Config.Platform.Mobile/Pc.UiScale
--     Backdrop              열렸을 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 바깥을 누르면 닫는다)
--       Panel               가운데 패널(자리 = RadioUiState.panelRect. 화면보다 크면 안쪽 Scroll 이 스크롤한다)
--         Content           세로 목록(제목과 닫기 · 결과 메시지 · 스크롤)
--           Scroll > Body   주파수와 조절 / 채팅 대상 / 클랜 채널 / 송신 대상 / 음성 상태와 조작 안내
-- 모든 높이는 Config.Ui.Radio 의 고정 값이라 내용 높이를 계산해서 패널 높이를 정한다(AutomaticSize 에 기대지 않는다).
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 번호 입력 칸(TextBox)의 글자는 InputChanged(text) 로 컨트롤러에 알리기만 한다(서버로 보내지 않는다. 서버로는 '맞추기'를 눌렀을 때만 간다).
-- 공개 신호(Util/Signal): TuneDown · TuneUp · TuneSet(text) · TuneLeave · JoinRequested(channelId) · LeaveClanRequested · TargetSelected(target) · ChatModeSelected(mode) · CloseRequested · InputChanged(text)
-- 공개: new · Render(panelModel) · SetOpen(open) · SetInput(text) · SetLayout(screen) · LogicalScreen() · GetPanelRect() · Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type PanelModel = RadioUiState.PanelModel

export type Rect = { x: number, y: number, w: number, h: number }
export type ScreenSize = { w: number, h: number }

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.Radio / Platform / Strings(Radio) 를 읽는다
}

-- 누를 수 있는 버튼 하나(Enabled 가 거짓이면 누름을 무시한다)
type Btn = { Button: TextButton, Enabled: boolean }

type ClanRow = { Frame: Frame, Name: TextLabel, Detail: TextLabel, Action: Btn }

type ViewFields = {
	TuneDown: Signal.Signal,
	TuneUp: Signal.Signal,
	TuneSet: Signal.Signal, -- (text: string) 입력 칸의 현재 글자
	TuneLeave: Signal.Signal,
	JoinRequested: Signal.Signal, -- (channelId: string)
	LeaveClanRequested: Signal.Signal,
	TargetSelected: Signal.Signal, -- (target: string)
	ChatModeSelected: Signal.Signal, -- (mode: string)
	CloseRequested: Signal.Signal,
	InputChanged: Signal.Signal, -- (text: string) 입력 칸 글자가 바뀜(서버로 보내지 않는다)

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: TextButton,
	_panel: Frame,
	_title: TextLabel,
	_message: TextLabel,
	_scroll: ScrollingFrame,
	_body: Frame,
	_freqText: TextLabel,
	_countText: TextLabel,
	_tuneRow: Frame,
	_tuneInput: TextBox,
	_down: Btn,
	_up: Btn,
	_actionRow: Frame,
	_set: Btn,
	_leave: Btn,
	_clanHeader: TextLabel,
	_clanNote: TextLabel,
	_clanHost: Frame,
	_clanRows: { [string]: ClanRow },
	_targetHeader: TextLabel,
	_targetRows: { [string]: Btn },
	_chatRow: Frame,
	_chatRows: { [string]: Btn },
	_voiceText: TextLabel,
	_hintText: TextLabel,
	_ui: any,
	_strings: any,
	_platform: any,
	_palette: { [string]: Color3 },
	_model: PanelModel?,
	_bodyHeight: number, -- 마지막으로 계산한 Body 높이
	_screen: ScreenSize?,
	_open: boolean,
	_settingInput: boolean, -- SetInput 이 입력 칸을 바꾸는 동안 InputChanged 를 보내지 않는다
	_rect: Rect?,
	_destroyed: boolean,
}

local RadioPanelView = {}
RadioPanelView.__index = RadioPanelView

export type View = typeof(setmetatable({} :: ViewFields, RadioPanelView))

local GUI_NAME = "RadioPanel"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham

-- 레이아웃 구조 상수(게임플레이 수치가 아니다)
local TEXT_ROW_EXTRA = 6 -- px: 글자가 줄 상자 위아래에 딱 붙지 않게 하는 여유
local ROW_INNER = 8 -- px: 줄 안쪽 여백

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "RadioPanelView: Config.Ui.Radio." .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"RadioPanelView: Config.Ui.Radio." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"RadioPanelView: Config.Ui.Radio." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function stringOf(strings: any, key: string): string
	local value = strings[key]
	assert(type(value) == "string", "RadioPanelView: Config.Strings.Radio." .. key .. " 는 문자열이어야 한다")
	return value
end

-- 모바일 판정(터치 가능 + 키보드·마우스를 둘 다 갖춘 PC 형태가 아님)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
local function computeScale(platform: any): number
	local mobile = UserInputService.TouchEnabled
		and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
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
	label.TextXAlignment = Enum.TextXAlignment.Left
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

-- 칸에 맞춰 글자가 줄어드는 라벨(긴 문구가 넘치지 않게)
local function shrinkToFit(label: TextLabel, maxTextSize: number)
	label.TextWrapped = true
	label.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxTextSize
	limit.Parent = label
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

local function logicalScreen(self: View): ScreenSize?
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return nil
	end
	local size = self._gui.AbsoluteSize
	local width, height = size.X, size.Y
	local screen = self._screen
	if (width <= 0 or height <= 0) and screen ~= nil then
		width, height = screen.w, screen.h
	end
	if width <= 0 or height <= 0 then
		return nil
	end
	return { w = width / scale, h = height / scale }
end

-- 막·패널·스크롤의 자리를 정한다. 패널 높이 = 내용 높이(제목·메시지·스크롤 내용·닫기·간격)와 화면 한도 중 작은 쪽.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return
	end
	self._backdrop.Size = UDim2.fromScale(1 / scale, 1 / scale)
	local screen = logicalScreen(self)
	if screen == nil then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). 크기가 정해지면 AbsoluteSize 변경 신호나 SetLayout 이 다시 부른다.
	end
	local ui = self._ui
	local padding = numberOf(ui, "Padding")
	local fixed = numberOf(ui, "TitleHeight") + padding
	if self._message.Visible then
		fixed += numberOf(ui, "MessageHeight") + padding
	end
	local rect = RadioUiState.panelRect(ui, screen, fixed + self._bodyHeight)
	self._rect = rect
	self._panel.Position = UDim2.fromOffset(rect.x, rect.y)
	self._panel.Size = UDim2.fromOffset(rect.w, rect.h)
	local scrollHeight = math.max(0, rect.h - 2 * padding - fixed)
	self._scroll.Size = UDim2.new(1, 0, 0, scrollHeight)
	self._scroll.CanvasSize = UDim2.fromOffset(0, self._bodyHeight)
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
-- 내용
----------------------------------------------------------------------

local function setEnabled(btn: Btn, enabled: boolean, palette: { [string]: Color3 })
	btn.Enabled = enabled
	setColor(btn.Button, if enabled then palette.Button else palette.ButtonDisabled)
	setTextColor(btn.Button, if enabled then palette.Text else palette.TextDisabled)
end

-- 버튼 하나를 눌렀을 때 Enabled 일 때만 fn 을 부른다
local function bind(self: View, btn: Btn, fn: () -> ())
	self._janitor:Add(btn.Button.Activated:Connect(function()
		if not self._destroyed and btn.Enabled then
			fn()
		end
	end))
end

local function newActionButton(self: View, name: string, text: string, order: number): Btn
	local ui = self._ui
	local width, height = pairOf(ui, "ActionButtonSize")
	local button =
		newTextButton(name, FONT_BOLD, numberOf(ui, "ButtonTextSize"), self._palette.Button, self._palette.Text)
	button.LayoutOrder = order
	button.Size = UDim2.fromOffset(width, height)
	button.Text = text
	addCorner(button, numberOf(ui, "CornerRadius"))
	return { Button = button, Enabled = true }
end

-- 줄 하나(선택 버튼 하나가 전체 너비): 송신 대상·채팅 대상
local function newChoiceRow(self: View, name: string, order: number, parent: Instance): Btn
	local ui = self._ui
	local button = newTextButton(name, FONT_BOLD, numberOf(ui, "ButtonTextSize"), self._palette.Row, self._palette.Text)
	button.LayoutOrder = order
	button.Size = UDim2.new(1, 0, 0, numberOf(ui, "RowHeight"))
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Parent = parent
	return { Button = button, Enabled = true }
end

local function newClanRow(self: View, channelId: string, order: number): ClanRow
	local ui = self._ui
	local palette = self._palette
	local frame = Instance.new("Frame")
	frame.Name = "Clan_" .. channelId
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = palette.Row
	frame.LayoutOrder = order
	frame.Size = UDim2.new(1, 0, 0, numberOf(ui, "RowHeight"))
	addCorner(frame, numberOf(ui, "CornerRadius"))
	local actionWidth = pairOf(ui, "ActionButtonSize")
	local nameLabel = newLabel("Name", FONT_BOLD, numberOf(ui, "NameTextSize"), palette.Text)
	nameLabel.Position = UDim2.fromOffset(ROW_INNER, 0)
	nameLabel.Size = UDim2.new(1, -(actionWidth + 3 * ROW_INNER), 0.6, 0)
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	nameLabel.Parent = frame
	local detail = newLabel("Detail", FONT_REGULAR, numberOf(ui, "HintTextSize"), palette.TextDisabled)
	detail.Position = UDim2.new(0, ROW_INNER, 0.6, 0)
	detail.Size = UDim2.new(1, -(actionWidth + 3 * ROW_INNER), 0.4, 0)
	detail.Parent = frame
	local action = newActionButton(self, "Action", "", 1)
	action.Button.AnchorPoint = Vector2.new(1, 0.5)
	action.Button.Position = UDim2.new(1, -ROW_INNER, 0.5, 0)
	action.Button.Parent = frame
	return { Frame = frame, Name = nameLabel, Detail = detail, Action = action }
end

-- 모델 대로 모든 칸을 갱신하고 Body 높이를 다시 계산한다.
local function applyModel(self: View, model: PanelModel)
	local ui = self._ui
	local strings = self._strings
	local palette = self._palette
	local rowHeight = numberOf(ui, "RowHeight")
	local rowGap = numberOf(ui, "RowGap")
	local headerHeight = numberOf(ui, "HeaderHeight")
	local _, tuneHeight = pairOf(ui, "TuneButtonSize")
	local _, actionHeight = pairOf(ui, "ActionButtonSize")
	local noteHeight = numberOf(ui, "HintTextSize") * 2 + TEXT_ROW_EXTRA
	local hintHeight = numberOf(ui, "HintTextSize") * 2 + TEXT_ROW_EXTRA

	setText(self._title, model.Title)
	local message = model.MessageText
	setText(self._message, message or "")
	setTextColor(self._message, if model.MessageIsError then palette.Error else palette.Text)
	setVisible(self._message, message ~= nil)

	-- 보이는 항목의 높이를 모아 Body 높이를 구한다(UIListLayout 이 RowGap 간격으로 쌓는다)
	local heights: { number } = {}
	local function item(visible: boolean, height: number)
		if visible then
			table.insert(heights, height)
		end
	end

	-- 주파수 구역
	local frequency = model.Frequency
	setText(self._freqText, frequency.Text)
	item(true, numberOf(ui, "TuneDisplayHeight"))
	local countText = frequency.CountText
	setText(self._countText, countText or "")
	setVisible(self._countText, countText ~= nil)
	item(countText ~= nil, headerHeight)
	setVisible(self._tuneRow, frequency.CanTune)
	item(frequency.CanTune, tuneHeight)
	setVisible(self._actionRow, frequency.CanTune)
	item(frequency.CanTune, actionHeight)
	setEnabled(self._down, frequency.DownEnabled, palette)
	setEnabled(self._up, frequency.UpEnabled, palette)
	setEnabled(self._set, frequency.SetEnabled, palette)
	setEnabled(self._leave, frequency.LeaveEnabled, palette)
	self._tuneInput.TextEditable = frequency.InputEnabled

	-- 클랜 채널 구역
	local clan = model.Clan
	setText(self._clanHeader, clan.Header)
	item(true, headerHeight)
	local note = clan.NoteText
	setText(self._clanNote, note or "")
	setVisible(self._clanNote, note ~= nil)
	item(note ~= nil, noteHeight)
	local wanted: { [string]: boolean } = {}
	for index, row in clan.Rows do
		wanted[row.Id] = true
		local view = self._clanRows[row.Id]
		if view == nil then
			view = newClanRow(self, row.Id, index)
			self._clanRows[row.Id] = view
			bind(self, view.Action, function()
				local current = self._model
				if current == nil then
					return
				end
				for _, candidate in current.Clan.Rows do
					if candidate.Id == row.Id then
						if candidate.Joined then
							self.LeaveClanRequested:Fire()
						else
							self.JoinRequested:Fire(row.Id)
						end
						return
					end
				end
			end)
			view.Frame.Parent = self._clanHost
		end
		view.Frame.LayoutOrder = index
		setText(view.Name, row.Name)
		setText(view.Detail, if row.Joined then stringOf(strings, "ClanJoined") else "")
		setColor(view.Frame, if row.Joined then palette.RowSelected else palette.Row)
		setText(
			view.Action.Button,
			if row.Joined then stringOf(strings, "ClanLeave") else stringOf(strings, "ClanJoin")
		)
		setEnabled(view.Action, row.JoinEnabled or row.LeaveEnabled, palette)
	end
	for id, view in self._clanRows do
		if not wanted[id] then
			view.Frame:Destroy()
			self._clanRows[id] = nil
		end
	end
	local rowCount = #clan.Rows
	local hostHeight = if rowCount > 0 then rowCount * rowHeight + (rowCount - 1) * rowGap else 0
	self._clanHost.Size = UDim2.new(1, 0, 0, hostHeight)
	setVisible(self._clanHost, rowCount > 0)
	item(rowCount > 0, hostHeight)

	-- 송신 대상 구역
	item(true, headerHeight)
	local targetNames: { [string]: boolean } = {}
	for index, entry in model.Targets do
		targetNames[entry.Target] = true
		local btn = self._targetRows[entry.Target]
		if btn == nil then
			btn = newChoiceRow(self, "Target_" .. entry.Target, index, self._body)
			self._targetRows[entry.Target] = btn
			local target = entry.Target
			bind(self, btn, function()
				self.TargetSelected:Fire(target)
			end)
		end
		btn.Button.LayoutOrder = 30 + index
		setText(btn.Button, entry.Text)
		btn.Enabled = entry.Enabled
		setColor(btn.Button, if entry.Selected then palette.RowSelected else palette.Row)
		setTextColor(btn.Button, if entry.Enabled then palette.Text else palette.TextDisabled)
		item(true, rowHeight)
	end
	for key, btn in self._targetRows do
		if not targetNames[key] then
			btn.Button:Destroy()
			self._targetRows[key] = nil
		end
	end

	-- 채팅 대상 구역
	item(true, headerHeight)
	local chatCount = #model.Chat
	setVisible(self._chatRow, chatCount > 0)
	item(chatCount > 0, rowHeight)
	local chatNames: { [string]: boolean } = {}
	for index, entry in model.Chat do
		chatNames[entry.Mode] = true
		local btn = self._chatRows[entry.Mode]
		if btn == nil then
			btn = newChoiceRow(self, "Chat_" .. entry.Mode, index, self._chatRow)
			self._chatRows[entry.Mode] = btn
			local mode = entry.Mode
			bind(self, btn, function()
				self.ChatModeSelected:Fire(mode)
			end)
		end
		btn.Button.LayoutOrder = index
		btn.Button.Size = UDim2.new(1 / chatCount, -(chatCount - 1) * rowGap / chatCount, 0, rowHeight)
		setText(btn.Button, entry.Text)
		btn.Enabled = entry.Enabled
		setColor(btn.Button, if entry.Selected then palette.RowSelected else palette.Row)
		setTextColor(btn.Button, if entry.Enabled then palette.Text else palette.TextDisabled)
	end
	for key, btn in self._chatRows do
		if not chatNames[key] then
			btn.Button:Destroy()
			self._chatRows[key] = nil
		end
	end

	setText(self._voiceText, model.VoiceText)
	item(true, hintHeight)
	setText(self._hintText, model.HintText)
	item(true, hintHeight)

	local total = 0
	for _, height in heights do
		total += height
	end
	if #heights > 1 then
		total += (#heights - 1) * rowGap
	end
	self._bodyHeight = total
	self._body.Size = UDim2.new(1, 0, 0, total)
	relayout(self)
end

----------------------------------------------------------------------
-- 만들기
----------------------------------------------------------------------

function RadioPanelView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Ui.Radio
	local platform: any = config.Platform
	local strings: any = config.Strings.Radio
	assert(type(ui) == "table", "RadioPanelView: Config.Ui.Radio 가 없다")
	assert(type(platform) == "table", "RadioPanelView: Config.Platform 이 없다")
	assert(type(strings) == "table", "RadioPanelView: Config.Strings.Radio 가 없다")
	local palette: { [string]: Color3 } = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		RowSelected = colorOf(ui, "RowSelectedColor"),
		Input = colorOf(ui, "InputColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
		Error = colorOf(ui, "ErrorTextColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")
	local headerSize = numberOf(ui, "HeaderTextSize")
	local hintSize = numberOf(ui, "HintTextSize")
	local rowGap = numberOf(ui, "RowGap")
	local headerHeight = numberOf(ui, "HeaderHeight")
	local closeWidth, closeHeight = pairOf(ui, "CloseButtonSize")
	local tuneWidth, tuneHeight = pairOf(ui, "TuneButtonSize")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")

	local janitor = Janitor.new()
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도 남아 있어야 한다
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = computeScale(platform)
	uiScale.Parent = gui

	-- 막은 버튼이라서 (1) 막 뒤의 3D 화면으로 클릭·터치가 새지 않게 입력을 먹고 (2) 바깥을 누르면 닫는다.
	local backdrop = newTextButton("Backdrop", FONT_REGULAR, hintSize, Color3.new(0, 0, 0), palette.Text)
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
	local contentList = Instance.new("UIListLayout")
	contentList.SortOrder = Enum.SortOrder.LayoutOrder
	contentList.Padding = UDim.new(0, padding)
	contentList.HorizontalAlignment = Enum.HorizontalAlignment.Center
	contentList.Parent = content

	local heading = Instance.new("Frame")
	heading.Name = "Heading"
	heading.BackgroundTransparency = 1
	heading.LayoutOrder = 1
	heading.Size = UDim2.new(1, 0, 0, numberOf(ui, "TitleHeight"))
	heading.Parent = content
	local title = newLabel("Title", FONT_BOLD, numberOf(ui, "TitleTextSize"), palette.Text)
	title.Size = UDim2.new(1, -closeWidth - padding, 1, 0)
	title.Parent = heading

	local message = newLabel("Message", FONT_REGULAR, hintSize, palette.Text)
	message.LayoutOrder = 2
	message.Size = UDim2.new(1, 0, 0, numberOf(ui, "MessageHeight"))
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Visible = false
	message.Parent = content

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.LayoutOrder = 3
	scroll.Size = UDim2.fromScale(1, 0) -- 높이는 relayout 이 정한다
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = content

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.Size = UDim2.fromScale(1, 0) -- 높이는 applyModel 이 정한다
	local bodyList = Instance.new("UIListLayout")
	bodyList.SortOrder = Enum.SortOrder.LayoutOrder
	bodyList.Padding = UDim.new(0, rowGap)
	bodyList.Parent = body
	body.Parent = scroll

	local closeButton = newTextButton("Close", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.Size = UDim2.fromOffset(closeWidth, closeHeight)
	closeButton.AnchorPoint = Vector2.new(1, 0.5)
	closeButton.Position = UDim2.fromScale(1, 0.5)
	closeButton.Text = stringOf(strings, "CloseButton")
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = heading

	-- 본문 항목(LayoutOrder 순서가 화면 순서)
	local function header(name: string, order: number): TextLabel
		local label = newLabel(name, FONT_BOLD, headerSize, palette.Text)
		label.LayoutOrder = order
		label.Size = UDim2.new(1, 0, 0, headerHeight)
		label.Parent = body
		return label
	end
	local freqText = newLabel("FreqText", FONT_BOLD, numberOf(ui, "FrequencyTextSize"), palette.Text)
	freqText.LayoutOrder = 2
	freqText.Size = UDim2.new(1, 0, 0, numberOf(ui, "TuneDisplayHeight"))
	shrinkToFit(freqText, numberOf(ui, "FrequencyTextSize"))
	freqText.Parent = body

	local countText = newLabel("CountText", FONT_REGULAR, hintSize, palette.TextDisabled)
	countText.LayoutOrder = 3
	countText.Size = UDim2.new(1, 0, 0, headerHeight)
	countText.Visible = false
	countText.Parent = body

	local tuneRow = Instance.new("Frame")
	tuneRow.Name = "TuneRow"
	tuneRow.BackgroundTransparency = 1
	tuneRow.BorderSizePixel = 0
	tuneRow.LayoutOrder = 4
	tuneRow.Size = UDim2.new(1, 0, 0, tuneHeight)
	tuneRow.Visible = false
	tuneRow.Parent = body

	local function tuneButton(name: string, text: string): TextButton
		local button = newTextButton(name, FONT_BOLD, numberOf(ui, "FrequencyTextSize"), palette.Button, palette.Text)
		button.Size = UDim2.fromOffset(tuneWidth, tuneHeight)
		button.Text = text
		addCorner(button, cornerRadius)
		button.Parent = tuneRow
		return button
	end
	local downButton = tuneButton("TuneDown", stringOf(strings, "TuneDown"))
	downButton.Position = UDim2.fromOffset(0, 0)
	local upButton = tuneButton("TuneUp", stringOf(strings, "TuneUp"))
	upButton.AnchorPoint = Vector2.new(1, 0)
	upButton.Position = UDim2.fromScale(1, 0)

	local box = Instance.new("TextBox")
	box.Name = "TuneInput"
	box.BorderSizePixel = 0
	box.BackgroundColor3 = palette.Input
	box.Font = FONT_REGULAR
	box.TextSize = numberOf(ui, "FrequencyTextSize")
	box.TextColor3 = palette.Text
	box.PlaceholderColor3 = palette.TextDisabled
	box.PlaceholderText = stringOf(strings, "TuneInputPlaceholder")
	box.ClearTextOnFocus = false
	box.Text = ""
	box.Position = UDim2.fromOffset(tuneWidth + rowGap, 0)
	box.Size = UDim2.new(1, -(2 * tuneWidth + 2 * rowGap), 0, tuneHeight)
	addCorner(box, cornerRadius)
	box.Parent = tuneRow

	local _, actionHeight = pairOf(ui, "ActionButtonSize")
	local actionRow = Instance.new("Frame")
	actionRow.Name = "ActionRow"
	actionRow.BackgroundTransparency = 1
	actionRow.BorderSizePixel = 0
	actionRow.LayoutOrder = 5
	actionRow.Size = UDim2.new(1, 0, 0, actionHeight)
	actionRow.Visible = false
	local actionLayout = Instance.new("UIListLayout")
	actionLayout.FillDirection = Enum.FillDirection.Horizontal
	actionLayout.SortOrder = Enum.SortOrder.LayoutOrder
	actionLayout.Padding = UDim.new(0, rowGap)
	actionLayout.Parent = actionRow
	actionRow.Parent = body

	local clanHeader = header("ClanHeader", 10)
	local clanNote = newLabel("ClanNote", FONT_REGULAR, hintSize, palette.TextDisabled)
	clanNote.LayoutOrder = 11
	clanNote.Size = UDim2.new(1, 0, 0, hintSize * 2 + TEXT_ROW_EXTRA)
	shrinkToFit(clanNote, hintSize)
	clanNote.Parent = body
	local clanHost = Instance.new("Frame")
	clanHost.Name = "ClanRows"
	clanHost.BackgroundTransparency = 1
	clanHost.BorderSizePixel = 0
	clanHost.LayoutOrder = 12
	clanHost.Size = UDim2.fromScale(1, 0)
	local clanList = Instance.new("UIListLayout")
	clanList.SortOrder = Enum.SortOrder.LayoutOrder
	clanList.Padding = UDim.new(0, rowGap)
	clanList.Parent = clanHost
	clanHost.Parent = body

	local targetHeader = header("TargetHeader", 20)
	targetHeader.Text = stringOf(strings, "TargetHeader")
	local chatHeader = header("ChatHeader", 6)
	chatHeader.Text = stringOf(strings, "ChatHeader")
	local chatRow = Instance.new("Frame")
	chatRow.Name = "ChatRow"
	chatRow.BackgroundTransparency = 1
	chatRow.LayoutOrder = 7
	chatRow.Size = UDim2.new(1, 0, 0, numberOf(ui, "RowHeight"))
	chatRow.Visible = false
	local chatLayout = Instance.new("UIListLayout")
	chatLayout.FillDirection = Enum.FillDirection.Horizontal
	chatLayout.SortOrder = Enum.SortOrder.LayoutOrder
	chatLayout.Padding = UDim.new(0, rowGap)
	chatLayout.Parent = chatRow
	chatRow.Parent = body

	local voiceText = newLabel("VoiceText", FONT_REGULAR, hintSize, palette.TextDisabled)
	voiceText.LayoutOrder = 60
	voiceText.Size = UDim2.new(1, 0, 0, hintSize * 2 + TEXT_ROW_EXTRA)
	shrinkToFit(voiceText, hintSize)
	voiceText.Parent = body
	local hintText = newLabel("HintText", FONT_REGULAR, hintSize, palette.TextDisabled)
	hintText.LayoutOrder = 61
	hintText.Size = UDim2.new(1, 0, 0, hintSize * 2 + TEXT_ROW_EXTRA)
	shrinkToFit(hintText, hintSize)
	hintText.Parent = body

	local self: View = setmetatable({
		TuneDown = Signal.new(),
		TuneUp = Signal.new(),
		TuneSet = Signal.new(),
		TuneLeave = Signal.new(),
		JoinRequested = Signal.new(),
		LeaveClanRequested = Signal.new(),
		TargetSelected = Signal.new(),
		ChatModeSelected = Signal.new(),
		CloseRequested = Signal.new(),
		InputChanged = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_title = title,
		_message = message,
		_scroll = scroll,
		_body = body,
		_freqText = freqText,
		_countText = countText,
		_tuneRow = tuneRow,
		_tuneInput = box,
		_down = { Button = downButton, Enabled = false },
		_up = { Button = upButton, Enabled = false },
		_actionRow = actionRow,
		_set = { Button = nil :: any, Enabled = false },
		_leave = { Button = nil :: any, Enabled = false },
		_clanHeader = clanHeader,
		_clanNote = clanNote,
		_clanHost = clanHost,
		_clanRows = {},
		_targetHeader = targetHeader,
		_targetRows = {},
		_chatRow = chatRow,
		_chatRows = {},
		_voiceText = voiceText,
		_hintText = hintText,
		_ui = ui,
		_strings = strings,
		_platform = platform,
		_palette = palette,
		_model = nil,
		_bodyHeight = 0,
		_screen = nil,
		_open = false,
		_settingInput = false,
		_rect = nil,
		_destroyed = false,
	}, RadioPanelView)

	local setBtn = newActionButton(self, "TuneSet", stringOf(strings, "TuneSet"), 1)
	setBtn.Button.Parent = actionRow
	self._set = setBtn
	local leaveBtn = newActionButton(self, "TuneLeave", stringOf(strings, "TuneLeave"), 2)
	leaveBtn.Button.Parent = actionRow
	self._leave = leaveBtn

	bind(self, self._down, function()
		self.TuneDown:Fire()
	end)
	bind(self, self._up, function()
		self.TuneUp:Fire()
	end)
	bind(self, setBtn, function()
		self.TuneSet:Fire(box.Text)
	end)
	bind(self, leaveBtn, function()
		self.TuneLeave:Fire()
	end)
	janitor:Add(closeButton.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.CloseRequested:Fire()
		end
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.CloseRequested:Fire()
		end
	end))
	janitor:Add(box:GetPropertyChangedSignal("Text"):Connect(function()
		if not self._settingInput and not self._destroyed then
			self.InputChanged:Fire(box.Text)
		end
	end))
	janitor:Add(function()
		for _, signal in
			{
				self.TuneDown,
				self.TuneUp,
				self.TuneSet,
				self.TuneLeave,
				self.JoinRequested,
				self.LeaveClanRequested,
				self.TargetSelected,
				self.ChatModeSelected,
				self.CloseRequested,
				self.InputChanged,
			}
		do
			signal:DisconnectAll()
		end
	end)
	-- 화면 크기가 바뀌면 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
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

----------------------------------------------------------------------
-- 공개 함수
----------------------------------------------------------------------

-- GUI 안전 영역 크기가 준비되기 전 사용할 화면 크기(실제 px)를 알린다.
function RadioPanelView.SetLayout(self: View, screen: ScreenSize)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	applyScale(self)
	relayout(self)
end

-- 배율 적용 전 화면 크기. 아직 모르면 nil.
function RadioPanelView.LogicalScreen(self: View): ScreenSize?
	if self._destroyed then
		return nil
	end
	applyScale(self)
	return logicalScreen(self)
end

-- 지금 패널 자리(배율 적용 전 px, 복사본). 아직 모르면 nil.
function RadioPanelView.GetPanelRect(self: View): Rect?
	local rect = self._rect
	if rect == nil then
		return nil
	end
	return { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
end

-- 모델을 받아 둔다. 패널이 열려 있을 때만 화면에 반영한다(닫혀 있는 동안은 아무것도 만들지 않는다).
function RadioPanelView.Render(self: View, model: PanelModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	self._model = model
	if self._open then
		applyModel(self, model)
	end
end

-- 패널을 열거나 닫는다. 열 때는 마지막으로 받은 모델로 바로 그린다.
function RadioPanelView.SetOpen(self: View, open: boolean)
	if self._destroyed or self._open == open then
		return
	end
	self._open = open
	setVisible(self._backdrop, open)
	if open and self._model ~= nil then
		applyModel(self, self._model)
		self._scroll.CanvasPosition = Vector2.new(0, 0)
	end
end

-- 번호 입력 칸의 글자를 바꾼다(InputChanged 를 보내지 않는다).
function RadioPanelView.SetInput(self: View, text: string)
	if self._destroyed or self._tuneInput.Text == text then
		return
	end
	self._settingInput = true
	self._tuneInput.Text = text
	self._settingInput = false
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function RadioPanelView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._open = false
	self._janitor:Cleanup()
	table.clear(self._clanRows)
	table.clear(self._targetRows)
	table.clear(self._chatRows)
end

return RadioPanelView
