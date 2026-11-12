--!strict
-- [Roblox · 클라이언트] 진영 선택 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) FactionUiState.ViewModel 대로 그린다.
-- 판단은 하지 않는다: 무엇을 보여 줄지는 Logic/FactionUiState.compute 가, 서버에 요청을 보내는 일은 컨트롤러가 한다.
-- 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·여백 적용만 맡는다.
-- 계약: docs/stages/stage-1.md §3.10. 12단계(모바일)는 UI 배율 적용 방식(모바일 판정 = 터치 가능 + 키보드·마우스가 모두 있지는 않음, D-097)을 여기서 참고한다.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "FactionSelect"  (ResetOnSpawn=false, 안전 영역 안쪽)
--     UIScale                  Config.Platform.Mobile/Pc.UiScale
--     Backdrop                 선택 패널이 열렸을 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 바깥을 누르면 닫는다)
--       Panel > Scroll         제목 / 전환 경고 / 진영 버튼들 / 결과 메시지 / 닫기 (화면보다 길면 스크롤)
--     Hud                      화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 아래 두 요소가 이 안에 들어 있다
--       ChangeButton           왼쪽 아래 열(MapLoadingState.coreStack)의 첫 칸 '진영 변경'
--       Countdown              부활·전환 카운트다운: 위쪽 가운데 열기 버튼 줄 아래(MapLoadingState.countdownTop; 선택 패널이 열려 있는 동안은 맨 위), 가운데 정렬
--
-- 위쪽 가운데에 두는 이유(둘 다 실제 결함이어서 고쳤다):
--   (1) Roblox 기본 UI(CoreGui)는 PlayerGui 의 어떤 ScreenGui 보다 위에 그려지고 입력도 먼저 받는다. 우상단은 기본 플레이어 목록
--       (접속자가 많으면 길어진다)이 같은 자리라서 버튼이 가려지고, 좌상단은 채팅 창, 아래쪽은 핫바·터치 조작이 차지한다.
--       위쪽 가운데만 기본 UI 와 겹치지 않는다.
--   (2) 카운트다운을 버튼과 같은 줄(상단 중앙 + 우상단)에 두면 세로 폰처럼 좁은 화면에서는 글자가 아무리 짧아도 겹친다.
--       그래서 카운트다운을 버튼 아래 줄로 내리고, 알약의 폭을 화면 너비(양쪽 여백 제외)로 제한해서(넘치면 줄바꿈) 화면 폭과
--       관계없이 서로 겹치지도 화면 밖으로 잘리지도 않게 한다.
--
-- Hud 틀을 두는 이유: UIScale 이 ScreenGui 직속 요소의 위치(가운데 0.5 같은 비율)까지 곱하는지 문서에 없다. 막(Backdrop)처럼
--   1/배율 로 줄여서 화면과 정확히 같게 맞춘 틀 안에 두면, 틀과 자식이 같은 배율로 함께 커지므로(문서: 부모와 모든 자식을 비례해서
--   키운다) 가운데 정렬·세로 쌓기·폭 제한이 어느 쪽 해석에서도 맞는다. 위치 계산에 배율을 섞지 않아도 된다.
--
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 비활성 버튼은 누르면 아무 일도 없다(표시일 뿐, 판정은 서버).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FactionUiState = require(Shared:WaitForChild("Logic"):WaitForChild("FactionUiState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = FactionUiState.ViewModel
type ButtonModel = FactionUiState.ButtonModel

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.FactionSelect / Platform / Strings 를 읽는다
}

type Palette = {
	Panel: Color3,
	Button: Color3,
	ButtonDisabled: Color3,
	ButtonCurrent: Color3,
	Text: Color3,
	TextDisabled: Color3,
}

-- 진영 버튼 하나(버튼 + 안쪽 글자 4개)
type ButtonView = {
	Faction: string,
	Button: TextButton,
	Label: TextLabel, -- 진영 이름
	Desc: TextLabel, -- 한 줄 설명
	Count: TextLabel, -- 'n/상한'
	Hint: TextLabel, -- 현재 진영 / 가득 참
	Active: boolean, -- 지금 눌러도 되는가(요청 중이면 잠긴다)
}

type ViewFields = {
	-- 공개 시그널(핸들러는 Signal 이 task.spawn 으로 실행하므로 핸들러에서 대기해도 된다)
	SelectRequested: Signal.Signal, -- (faction: string) 활성 진영 버튼을 눌렀다
	ChangeRequested: Signal.Signal, -- () '진영 변경' 을 눌렀다
	CloseRequested: Signal.Signal, -- () 패널의 '닫기' 를 눌렀다

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: TextButton, -- 막(패널 바깥을 누르면 닫는다)
	_panel: Frame,
	_scroll: ScrollingFrame,
	_list: UIListLayout,
	_scrollPadding: UIPadding,
	_title: TextLabel,
	_warning: TextLabel,
	_message: TextLabel,
	_closeButton: TextButton,
	_hud: Frame, -- 상시 표시 층(화면 크기에 정확히 맞춘 투명한 틀). 막과 마찬가지로 1/배율 로 줄인다
	_changeButton: TextButton,
	_countdown: TextLabel,
	_countdownLimit: UISizeConstraint, -- 카운트다운 알약의 최대 폭(화면 너비 - 양쪽 여백). relayout 이 정한다
	_countdownTop: number, -- 카운트다운의 현재 세로 위치(Position 오프셋, px). 같은 값을 다시 대입하지 않으려고 기억한다
	_ui: any, -- Config.Ui.FactionSelect
	_platform: any, -- Config.Platform
	_palette: Palette,
	_cornerRadius: number,
	_labelTextSize: number,
	_descTextSize: number,
	_margin: number, -- 화면 가장자리 여백(px)
	_panelStyle: any,
	_countdownMaxWidth: number, -- 카운트다운 알약의 최대 폭(Config.Ui.FactionSelect.CountdownMaxWidth, 12단계: MapLoadingState.otherHudRects 의 Countdown 폭과 같다)
	_countdownRestTop: number, -- 선택 패널이 닫혀 있을 때 카운트다운 윗면 y(MapLoadingState.countdownTop)
	_monsterCountdownTop: number, -- 괴수 카운트다운은 나침반과 괴수 선택 버튼 아래에 둔다
	_buttons: { [string]: ButtonView },
	_busy: boolean,
	_model: ViewModel?, -- 마지막으로 Render 한 값(요청 잠금 변화를 다시 그릴 때 쓴다)
	_destroyed: boolean,
}

local FactionSelectView = {}
FactionSelectView.__index = FactionSelectView

export type View = typeof(setmetatable({} :: ViewFields, FactionSelectView))

local GUI_NAME = "FactionSelect"

-- 글꼴. 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_BOLD = Enum.Font.GothamBold
local FONT_REGULAR = Enum.Font.Gotham

-- 패널 안 세로 목록의 순서(LayoutOrder). 진영 버튼은 ORDER_FACTION_BASE + 순번.
local ORDER_TITLE = 1
local ORDER_WARNING = 2
local ORDER_FACTION_BASE = 10
local ORDER_MESSAGE = 100
local ORDER_CLOSE = 101

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.FactionSelect 에 있다. 코드에는 수치를 두지 않는다)
----------------------------------------------------------------------

-- 반드시 있어야 하는 숫자 설정. 없으면 Config 실수이므로 빨리 드러낸다.
local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "FactionSelectView: Config.Ui.FactionSelect." .. key .. " 는 숫자여야 한다")
	return value
end

-- { r, g, b } (0~255) → Color3
local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"FactionSelectView: Config.Ui.FactionSelect." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- Strings[section][key]. 없으면 "" (표에 구멍이 있어도 화면 전체가 멈추지 않게 한다)
local function lookupString(strings: any, section: string, key: string): string
	if type(strings) ~= "table" then
		return ""
	end
	local group = strings[section]
	if type(group) ~= "table" then
		return ""
	end
	local value = group[key]
	if type(value) == "string" then
		return value
	end
	return ""
end

-- 모바일 판정(터치 가능 + 키보드·마우스가 모두 있지는 않음. D-097, 컨트롤러와 같은 식)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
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

local function addCorner(parent: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function setPadding(padding: UIPadding, pixels: number)
	local inset = UDim.new(0, pixels)
	padding.PaddingTop = inset
	padding.PaddingBottom = inset
	padding.PaddingLeft = inset
	padding.PaddingRight = inset
end

local function addPadding(parent: Instance, pixels: number): UIPadding
	local padding = Instance.new("UIPadding")
	setPadding(padding, pixels)
	padding.Parent = parent
	return padding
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

local function layoutFactionButton(self: View, view: ButtonView)
	local style = self._panelStyle
	local pad = style.ButtonSpacing
	local labelRow = style.LabelTextSize + style.RowExtra
	local descRow = style.DescTextSize + style.RowExtra
	local ui = self._ui

	view.Button.Size = UDim2.new(1, 0, 0, style.ButtonHeight)
	view.Label.TextSize = style.LabelTextSize
	view.Label.Position = UDim2.fromOffset(pad, pad)
	view.Label.Size = UDim2.new(ui.ColumnNameWidth, -pad, 0, labelRow)
	view.Count.TextSize = style.LabelTextSize
	view.Count.Position = UDim2.new(1, -pad, 0, pad)
	view.Count.Size = UDim2.new(ui.ColumnCountWidth, -pad, 0, labelRow)
	view.Desc.TextSize = style.DescTextSize
	view.Desc.Position = UDim2.fromOffset(pad, pad + labelRow)
	view.Desc.Size = UDim2.new(ui.ColumnDescWidth, -pad, 1, -(2 * pad + labelRow))
	view.Hint.TextSize = style.DescTextSize
	view.Hint.Position = UDim2.new(1, -pad, 0, pad + labelRow)
	view.Hint.Size = UDim2.new(ui.ColumnHintWidth, -pad, 0, descRow)
end

local function applyPanelStyle(self: View, style: any)
	if self._panelStyle == style then
		return
	end
	self._panelStyle = style
	self._list.Padding = UDim.new(0, style.ButtonSpacing)
	setPadding(self._scrollPadding, style.ButtonSpacing)
	self._title.Size = UDim2.new(1, 0, 0, style.TitleHeight)
	self._title.TextSize = style.TitleTextSize
	self._warning.TextSize = style.DescTextSize
	self._message.Size = UDim2.new(1, 0, 0, style.MessageHeight)
	self._message.TextSize = style.DescTextSize
	setVisible(self._message, style == self._ui or self._message.Text ~= "")
	for _, view in self._buttons do
		layoutFactionButton(self, view)
	end
end

-- 막·상시 표시 층(Hud)의 크기, 패널 크기, 카운트다운 알약의 최대 폭을 화면에 맞춘다.
-- 패널: 너비 = Config 값과 (화면 너비 - 여백) 중 작은 쪽, 높이 = 내용 높이와 (화면 높이 - 여백) 중 작은 쪽.
-- 내용이 화면보다 길면(모바일 가로 화면 등) 안쪽 ScrollingFrame 이 스크롤된다.
-- UIScale 이 모든 오프셋을 키우므로 화면 크기는 배율로 나눠서 "배율 적용 전 px" 로 맞춘다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	local viewport = self._gui.AbsoluteSize
	if viewport.X <= 0 or viewport.Y <= 0 or scale <= 0 then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). 크기가 정해지면 AbsoluteSize 변경 신호로 다시 온다.
	end
	-- 막(Backdrop)과 상시 표시 층(Hud)은 UIScale 로 같이 커지므로 1/배율 로 줄여서 정확히 화면 크기로 맞춘다.
	self._backdrop.Size = UDim2.fromScale(1 / scale, 1 / scale)
	self._hud.Size = UDim2.fromScale(1 / scale, 1 / scale)

	local screen = { w = viewport.X / scale, h = viewport.Y / scale }
	local style = MapLoadingState.factionPanelStyle(self._ui, screen.h)
	applyPanelStyle(self, style)
	local availableWidth = screen.w - 2 * self._margin

	-- 카운트다운 알약은 글자 폭만큼 자라되 화면 너비(양쪽 여백 제외)를 넘지 못한다. 넘치는 문구는 줄바꿈해서 높이가 늘어난다.
	-- (좁은 세로 화면에서 알약이 양옆으로 잘리지 않게. 화면 크기·회전·배율이 바뀔 때마다 이 함수가 다시 정한다.)
	-- 높이 쪽 한도는 없다(기본값과 같은 무한대).
	self._countdownLimit.MaxSize =
		Vector2.new(math.floor(math.max(0, math.min(availableWidth, self._countdownMaxWidth))), math.huge)

	local listHeight = self._list.AbsoluteContentSize.Y / scale
	local content = if listHeight > 0 then listHeight + 2 * style.ButtonSpacing else 0
	local panel = MapLoadingState.factionPanelRect(self._ui, screen, content)
	self._panel.Size = UDim2.fromOffset(math.floor(panel.w), math.ceil(panel.h))
end

-- 카운트다운의 세로 위치를 정한다(가로는 항상 가운데).
--   '진영 변경' 버튼이 보이는 동안: 버튼 바로 아래 줄. 같은 줄에 두면 좁은 화면에서는 글자가 아무리 짧아도 버튼을 가린다.
--   버튼이 숨겨지는 동안(선택 패널이 열려 있을 때): 맨 위. 버튼 자리를 비워 두고 아래에 있으면 패널 안의 전환 경고문을 덮는다.
-- 좌표는 Hud 틀 안의 값(배율 적용 전 px)이다. 틀 안의 버튼과 알약은 같은 배율로 함께 커지므로 배율을 곱하지 않는다.
-- Position 의 오프셋은 정수라서 올림한다. 값이 같으면 다시 대입하지 않는다.
-- Render 가 끝에서 부른다(버튼 표시가 정해진 뒤라서, 버튼이 나타나거나 사라질 때마다 이 한 곳에서 다시 계산된다).
local function placeCountdown(self: View, isMonster: boolean?)
	local top = self._margin
	if self._changeButton.Visible then
		top = if isMonster then self._monsterCountdownTop else self._countdownRestTop
	end
	top = math.ceil(top)
	if self._countdownTop ~= top then
		self._countdownTop = top
		self._countdown.Position = UDim2.new(0.5, 0, 0, top)
	end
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
-- 진영 버튼
----------------------------------------------------------------------

-- 진영 버튼 하나를 만든다(처음 Render 될 때 Buttons 순서대로 한 번씩).
local function createFactionButton(self: View, faction: string): ButtonView
	local palette = self._palette
	local button = newTextButton("Faction_" .. faction, FONT_BOLD, self._labelTextSize, palette.Button, palette.Text)
	addCorner(button, self._cornerRadius)

	-- 왼쪽 위: 진영 이름 / 오른쪽 위: 인원. 왼쪽 아래: 설명 / 오른쪽 아래: 힌트(현재 진영·가득 참)
	local label = newLabel("Label", FONT_BOLD, self._labelTextSize, palette.Text)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = button

	local count = newLabel("Count", FONT_BOLD, self._labelTextSize, palette.Text)
	count.TextXAlignment = Enum.TextXAlignment.Right
	count.AnchorPoint = Vector2.new(1, 0)
	count.Parent = button

	-- 설명은 길면 줄바꿈하고, 칸을 넘치면 말줄임표로 자른다(좁은 모바일 세로 화면 대비).
	local desc = newLabel("Desc", FONT_REGULAR, self._descTextSize, palette.Text)
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.TextYAlignment = Enum.TextYAlignment.Top
	desc.TextWrapped = true
	desc.TextTruncate = Enum.TextTruncate.AtEnd
	desc.Parent = button

	local hint = newLabel("Hint", FONT_REGULAR, self._descTextSize, palette.Text)
	hint.TextXAlignment = Enum.TextXAlignment.Right
	hint.AnchorPoint = Vector2.new(1, 0)
	hint.Parent = button

	local view: ButtonView = {
		Faction = faction,
		Button = button,
		Label = label,
		Desc = desc,
		Count = count,
		Hint = hint,
		Active = false,
	}
	layoutFactionButton(self, view)
	self._janitor:Add(button.Activated:Connect(function()
		-- 비활성(가득 참·현재 진영·요청 중)이면 아무 일도 없다. 서버가 어차피 다시 검증하므로 이 검사는 편의다.
		if view.Active and not self._destroyed then
			self.SelectRequested:Fire(faction)
		end
	end))
	button.Parent = self._scroll
	return view
end

-- 모델(서버 값에서 계산된 표시 상태)대로 버튼의 글자·색·잠금을 맞춘다.
local function applyButton(self: View, view: ButtonView, model: ButtonModel)
	local palette = self._palette
	local enabled = model.Enabled and not self._busy
	view.Active = enabled

	setText(view.Label, model.Label)
	setText(view.Desc, model.Desc)
	setText(view.Count, model.CountText)
	setText(view.Hint, model.Hint)

	-- 현재 진영은 눌 수 없지만 눈에 띄게(파랑), 가득 찬 진영은 흐리게
	local background = if model.IsCurrent
		then palette.ButtonCurrent
		elseif enabled then palette.Button
		else palette.ButtonDisabled
	local textColor = if model.IsCurrent or enabled then palette.Text else palette.TextDisabled
	setColor(view.Button, background)
	for _, target in { view.Label, view.Desc, view.Count, view.Hint } do
		if target.TextColor3 ~= textColor then
			target.TextColor3 = textColor
		end
	end
	if view.Button.AutoButtonColor ~= enabled then
		view.Button.AutoButtonColor = enabled -- 누를 수 없는 버튼은 마우스를 올려도 반응하지 않는다
	end
end

-- Buttons(Registry.List 순서)와 실제 버튼을 맞춘다: 없으면 만들고, 순서·내용을 갱신하고, 사라진 진영은 지운다.
local function syncButtons(self: View, models: { ButtonModel })
	local seen: { [string]: boolean } = {}
	for index, model in models do
		local view = self._buttons[model.Faction]
		if view == nil then
			view = createFactionButton(self, model.Faction)
			self._buttons[model.Faction] = view
		end
		local order = ORDER_FACTION_BASE + index
		if view.Button.LayoutOrder ~= order then
			view.Button.LayoutOrder = order
		end
		applyButton(self, view, model)
		seen[model.Faction] = true
	end
	for faction, view in self._buttons do
		if not seen[faction] then
			view.Button:Destroy()
			self._buttons[faction] = nil
		end
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고, Render 가 호출되면 보인다. 대기(yield)하지 않는다.
function FactionSelectView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Ui.FactionSelect
	local platform: any = config.Platform
	local strings: any = config.Strings
	assert(type(ui) == "table", "FactionSelectView: Config.Ui.FactionSelect 가 없다")
	assert(type(platform) == "table", "FactionSelectView: Config.Platform 이 없다")

	local palette: Palette = {
		Panel = colorOf(ui, "PanelColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		ButtonCurrent = colorOf(ui, "ButtonCurrentColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
	}
	local panelWidth = numberOf(ui, "PanelWidth")
	local spacing = numberOf(ui, "ButtonSpacing")
	local margin = numberOf(ui, "ChangeButtonMargin")
	local changeSize: any = ui.ChangeButtonSize
	assert(
		type(changeSize) == "table" and type(changeSize[1]) == "number" and type(changeSize[2]) == "number",
		"FactionSelectView: Config.Ui.FactionSelect.ChangeButtonSize 는 { 너비, 높이 } 여야 한다"
	)
	local cornerRadius = numberOf(ui, "CornerRadius")
	local labelTextSize = numberOf(ui, "LabelTextSize")
	local descTextSize = numberOf(ui, "DescTextSize")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")
	local backdropTransparency = numberOf(ui, "BackdropTransparency")

	local janitor = Janitor.new()

	-- ScreenGui: 캐릭터가 다시 태어나도 남아 있어야 하므로 ResetOnSpawn=false.
	-- ScreenInsets=CoreUISafeInsets: 기기 노치·둥근 모서리와 Roblox 상단 바를 피한 안전 영역 안쪽에만 그린다(모바일 대응).
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = computeScale(platform)
	uiScale.Parent = gui

	-- 선택 패널: 어두운 막 위에 가운데 정렬. 막은 버튼이라서
	--  (1) 막 뒤의 3D 화면으로 클릭·터치가 새지 않게 입력을 먹고,
	--  (2) 패널 바깥을 누르면 닫는다(닫기 버튼이 보일 때만) — 가로 모바일 화면에서 아래쪽 '닫기' 까지 스크롤하지 않아도 되게.
	local backdrop = newTextButton("Backdrop", FONT_REGULAR, descTextSize, Color3.new(0, 0, 0), palette.Text)
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false -- 게임패드 선택 대상에서 제외(진영 버튼이 먼저 선택되게)
	backdrop.BackgroundTransparency = backdropTransparency
	backdrop.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	backdrop.Visible = false
	backdrop.Parent = gui

	-- 패널과 스크롤 영역도 입력을 먹는다(Active): 패널 안쪽의 빈 곳을 눌러도 막으로 전달되어 닫히지 않게.
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(panelWidth, 0) -- 실제 크기는 relayout 이 정한다
	panel.BackgroundColor3 = palette.Panel
	panel.BorderSizePixel = 0
	panel.Active = true
	addCorner(panel, cornerRadius)
	panel.Parent = backdrop

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.Size = UDim2.fromScale(1, 1)
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = panel
	local scrollPadding = addPadding(scroll, spacing)

	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, spacing)
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.Parent = scroll

	local title = newLabel("Title", FONT_BOLD, numberOf(ui, "TitleTextSize"), palette.Text)
	title.LayoutOrder = ORDER_TITLE
	title.Size = UDim2.new(1, 0, 0, numberOf(ui, "TitleHeight"))
	title.Parent = scroll

	-- 전환 경고: 길이가 화면 너비에 따라 줄바꿈되므로 높이는 글자에 맞춰 자동으로 정한다.
	local warning = newLabel("Warning", FONT_REGULAR, descTextSize, palette.TextDisabled)
	warning.LayoutOrder = ORDER_WARNING
	warning.Size = UDim2.fromScale(1, 0)
	warning.AutomaticSize = Enum.AutomaticSize.Y
	warning.TextWrapped = true
	warning.Visible = false
	warning.Parent = scroll

	local message = newLabel("Message", FONT_REGULAR, descTextSize, palette.Text)
	message.LayoutOrder = ORDER_MESSAGE
	message.Size = UDim2.new(1, 0, 0, numberOf(ui, "MessageHeight"))
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = scroll

	local closeButton = newTextButton("CloseButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.LayoutOrder = ORDER_CLOSE
	closeButton.Size = UDim2.new(1, 0, 0, changeSize[2])
	closeButton.Text = lookupString(strings, "FactionSelect", "Close")
	closeButton.Visible = false
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = scroll

	-- 상시 표시 층(Hud): 화면 크기에 정확히 맞춘 투명한 틀. 아래 '진영 변경'·카운트다운이 이 안에 들어간다(이유는 머리말).
	-- 입력을 막지 않는다(Active=false, 투명): 안의 버튼만 입력을 받고 나머지 화면은 뒤쪽 3D 화면으로 통과한다.
	-- 크기는 배율 보정이 필요해서 relayout 이 정한다. 막(Backdrop) 다음에 만들어서 막 위에 그려진다.
	local hud = Instance.new("Frame")
	hud.Name = "Hud"
	hud.BackgroundTransparency = 1
	hud.BorderSizePixel = 0
	hud.Active = false
	hud.Size = UDim2.fromScale(1, 1)
	hud.Parent = gui

	-- 위쪽 가운데 '진영 변경'(작게). 진영이 있고 패널이 닫혀 있을 때만 보인다.
	-- 우상단이 아닌 이유: 그 자리에는 Roblox 기본 플레이어 목록(CoreGui)이 그려져서 버튼이 가려지고 입력도 먼저 받는다(머리말 참고).
	local changeButton = newTextButton("ChangeButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	-- 12단계: 왼쪽 아래 열의 첫 칸(포인트·상점·클랜·설정 버튼 위). Position = UDim2.new(0, 열 왼쪽 여백, AnchorY, 오프셋 - AnchorY × (열 높이 + 아래 여백))
	local stack = MapLoadingState.coreStack(config.Ui)
	changeButton.AnchorPoint = Vector2.new(0, 0)
	changeButton.Position = UDim2.new(
		0,
		stack.Margin,
		stack.AnchorY,
		(stack.Change :: number) - stack.AnchorY * (stack.Height + stack.Margin)
	)
	changeButton.Size = UDim2.fromOffset(changeSize[1], changeSize[2])
	changeButton.Visible = false
	addCorner(changeButton, cornerRadius)
	changeButton.Parent = hud

	-- 카운트다운: 글자 크기에 맞춰 자라는 반투명 알약. 선택 패널이 열려 있어도 보인다.
	--  가로: 항상 가운데. 폭은 글자만큼 자라되 UISizeConstraint 가 화면 너비(양쪽 여백 제외)로 막고(값은 relayout 이 정한다),
	--        넘치면 줄바꿈해서 높이가 늘어난다(TextWrapped). 글자 폭을 추정하지 않아도 어느 화면에서나 잘리지 않는다.
	--  세로: placeCountdown 이 정한다('진영 변경' 버튼 바로 아래, 버튼이 숨겨지면 맨 위).
	local countdown = newLabel("Countdown", FONT_BOLD, numberOf(ui, "CountdownTextSize"), palette.Text)
	countdown.AnchorPoint = Vector2.new(0.5, 0)
	countdown.Position = UDim2.new(0.5, 0, 0, margin)
	countdown.Size = UDim2.fromOffset(0, 0)
	countdown.AutomaticSize = Enum.AutomaticSize.XY
	countdown.TextWrapped = true
	countdown.BackgroundColor3 = palette.Panel
	countdown.BackgroundTransparency = backdropTransparency
	countdown.Visible = false
	addCorner(countdown, cornerRadius)
	addPadding(countdown, spacing)
	local countdownLimit = Instance.new("UISizeConstraint")
	countdownLimit.Parent = countdown
	countdown.Parent = hud

	local self: View = setmetatable({
		SelectRequested = Signal.new(),
		ChangeRequested = Signal.new(),
		CloseRequested = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_scroll = scroll,
		_list = list,
		_scrollPadding = scrollPadding,
		_title = title,
		_warning = warning,
		_message = message,
		_closeButton = closeButton,
		_hud = hud,
		_changeButton = changeButton,
		_countdown = countdown,
		_countdownLimit = countdownLimit,
		_countdownTop = margin, -- 위 Position 과 같은 값(처음에는 버튼이 숨겨져 있으므로 맨 위)
		_ui = ui,
		_platform = platform,
		_palette = palette,
		_cornerRadius = cornerRadius,
		_labelTextSize = labelTextSize,
		_descTextSize = descTextSize,
		_margin = margin,
		_panelStyle = ui,
		_countdownMaxWidth = numberOf(ui, "CountdownMaxWidth"),
		_countdownRestTop = MapLoadingState.countdownTop(config.Ui),
		_monsterCountdownTop = MapLoadingState.countdownTop(config.Ui, true),
		_buttons = {},
		_busy = false,
		_model = nil,
		_destroyed = false,
	}, FactionSelectView)

	janitor:Add(changeButton.Activated:Connect(function()
		self.ChangeRequested:Fire()
	end))
	janitor:Add(closeButton.Activated:Connect(function()
		self.CloseRequested:Fire()
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		-- 진영을 고르기 전(닫기 버튼이 없을 때)에는 패널 바깥을 눌러도 닫히지 않는다
		if closeButton.Visible then
			self.CloseRequested:Fire()
		end
	end))
	-- 화면 크기나 내용 높이가 바뀌면 패널 크기를 다시 맞춘다(이벤트가 있을 때만 실행된다).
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
function FactionSelectView.Render(self: View, viewModel: ViewModel, isMonster: boolean?)
	if self._destroyed then
		return
	end
	self._model = viewModel
	applyScale(self)

	-- 선택 패널(막 포함)
	setVisible(self._backdrop, viewModel.MenuVisible)
	if viewModel.MenuVisible then
		setText(self._title, viewModel.Title)
		setText(self._warning, viewModel.WarningText)
		setVisible(self._warning, viewModel.ShowWarning)
		syncButtons(self, viewModel.Buttons)
		setVisible(self._closeButton, viewModel.CanClose)
	end

	-- 위쪽 가운데 '진영 변경'
	setText(self._changeButton, viewModel.ChangeButtonText)
	setVisible(self._changeButton, viewModel.ChangeButtonVisible)

	-- 카운트다운: 버튼이 보이면 그 아래 줄, 숨겨지면 맨 위(버튼 표시를 바꾼 직후에 위치를 정한다)
	setText(self._countdown, viewModel.CountdownText)
	setVisible(self._countdown, viewModel.CountdownVisible)
	placeCountdown(self, isMonster)
end

-- 패널 아래 한 줄 메시지(선택 결과 등). 빈 문자열이면 비운다. 언제 지울지는 호출한 쪽이 정한다.
function FactionSelectView.SetMessage(self: View, text: string)
	if self._destroyed then
		return
	end
	setText(self._message, text)
	setVisible(self._message, self._panelStyle == self._ui or text ~= "")
end

-- 선택 요청이 서버 응답을 기다리는 동안 진영 버튼을 잠근다(중복 클릭 방지). 푸는 것도 같은 함수.
function FactionSelectView.SetBusy(self: View, busy: boolean)
	if self._destroyed or self._busy == busy then
		return
	end
	self._busy = busy
	local model = self._model
	if model ~= nil then
		syncButtons(self, model.Buttons)
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function FactionSelectView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._model = nil
	self.SelectRequested:DisconnectAll()
	self.ChangeRequested:DisconnectAll()
	self.CloseRequested:DisconnectAll()
	self._janitor:Cleanup()
	table.clear(self._buttons)
end

return FactionSelectView
