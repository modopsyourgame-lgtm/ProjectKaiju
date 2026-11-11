--!strict
-- [Roblox · 클라이언트] 품질 설정 화면(View). ScreenGui 둘을 코드로 만든다(에셋 불필요). 계약: docs/stages/stage-12-13.md §3.4, 결정 D-306~D-308.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/QualityUiState.compute, 패널·줄 자리는 QualityUiState.panelRect/rowRects, 설정 버튼 자리는
-- MapLoadingState.otherHudRects(...).SettingsButton(hud-layout)이 정한다. 프리셋 적용은 QualityController 가 한다. 이 View 는 (1) 화면 구성 (2) 누름을 시그널로 알림 (3) 배율·자리 적용만 맡는다.
--
-- 화면 구성:
--   ScreenGui "QualitySettingsButton" (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = Config.Quality.ButtonDisplayOrder)
--     UIScale          Config.Platform.Mobile/Pc.UiScale
--     Hud              화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       Button         '설정' 버튼. 자리 = otherHudRects.SettingsButton(배율 적용 전 px)
--   ScreenGui "QualitySettings" (ResetOnSpawn=false, ScreenInsets=None, DisplayOrder = Config.Quality.DisplayOrder) — 진영 선택 패널(50)·무전 패널(51) 위
--     UIScale
--     Backdrop         열렸을 때만 보이는 어두운 막(뒤 화면으로 입력이 새지 않게 막고, 누르면 닫는다)
--       Panel          가운데 패널(자리 = QualityUiState.panelRect). 빈 곳을 눌러도 막으로 전달되지 않는다(Active)
--         Title · Current · Note · Close · Row_<레벨>(Name 글자 + Hint 라벨)
-- 공개 신호(Util/Signal): OpenRequested · LevelSelected(level) · CloseRequested
-- 공개: new · Render(vm) · SetLayout(screen, isTouch) · LogicalScreen() · GetButtonRect() · GetPanelRect() · Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local QualityUiState = require(Shared:WaitForChild("Logic"):WaitForChild("QualityUiState"))
local Factions = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = QualityUiState.ViewModel

export type Rect = { x: number, y: number, w: number, h: number }
export type ScreenSize = { w: number, h: number }

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Quality · Ui · Platform 을 읽는다
}

type RowView = { Button: TextButton, Hint: TextLabel, Level: string }

type ViewFields = {
	OpenRequested: Signal.Signal, -- () 설정 버튼을 눌렀다
	LevelSelected: Signal.Signal, -- (level: string) 프리셋 줄을 눌렀다
	CloseRequested: Signal.Signal, -- () 닫기 버튼이나 막을 눌렀다

	_janitor: Janitor.Janitor,
	_config: any,
	_ui: any, -- Config.Quality
	_buttonGui: ScreenGui,
	_buttonScale: UIScale,
	_buttonHud: Frame,
	_button: TextButton,
	_panelGui: ScreenGui,
	_panelScale: UIScale,
	_backdrop: TextButton,
	_panel: Frame,
	_title: TextLabel,
	_current: TextLabel,
	_note: TextLabel,
	_close: TextButton,
	_rows: { RowView },
	_colors: { [string]: Color3 },
	_vm: ViewModel?,
	_screen: ScreenSize?, -- SetLayout 이 알려 준 실제 화면 크기
	_isTouch: boolean,
	_buttonRect: Rect?,
	_panelRect: Rect?,
	_destroyed: boolean,
}

local QualitySettingsView = {}
QualitySettingsView.__index = QualitySettingsView

export type View = typeof(setmetatable({} :: ViewFields, QualitySettingsView))

local BUTTON_GUI_NAME = "QualitySettingsButton"
local PANEL_GUI_NAME = "QualitySettings"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "QualitySettingsView: Config.Quality." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"QualitySettingsView: Config.Quality." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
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
	label.Active = false
	label.Font = font
	label.TextSize = textSize
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextWrapped = true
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

local function setRect(object: GuiObject, rect: Rect, screenHeight: number?)
	local position = if screenHeight ~= nil
		then UDim2.new(0, rect.x, 1, rect.y - screenHeight)
		else UDim2.fromOffset(rect.x, rect.y)
	if object.Position ~= position then
		object.Position = position
	end
	local size = UDim2.fromOffset(rect.w, rect.h)
	if object.Size ~= size then
		object.Size = size
	end
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

local function logicalScreen(self: View, gui: ScreenGui, scaleObject: UIScale): ScreenSize?
	local scale = scaleObject.Scale
	if scale <= 0 then
		return nil
	end
	local screen = self._screen
	local size = gui.AbsoluteSize
	local width, height = size.X, size.Y
	if (width <= 0 or height <= 0) and screen ~= nil then
		width, height = screen.w, screen.h
	end
	if width <= 0 or height <= 0 then
		return nil
	end
	return { w = width / scale, h = height / scale }
end

-- 배율 보정: 틀·막은 배율로 나눈 크기여야 화면 전체를 덮는다.
local function relayoutFrames(self: View)
	local scale = self._buttonScale.Scale
	if scale > 0 then
		self._buttonHud.Size = UDim2.fromScale(1 / scale, 1 / scale)
	end
	local panelScale = self._panelScale.Scale
	if panelScale > 0 then
		self._backdrop.Size = UDim2.fromScale(1 / panelScale, 1 / panelScale)
	end
end

local function applyScale(self: View)
	local scale = computeScale(self._config.Platform)
	if self._buttonScale.Scale ~= scale then
		self._buttonScale.Scale = scale
	end
	if self._panelScale.Scale ~= scale then
		self._panelScale.Scale = scale
	end
	relayoutFrames(self)
end

local function ensureRows(self: View, vm: ViewModel)
	local rows = self._rows
	-- 줄 수·순서가 바뀌었으면 다시 만든다(보통 처음 한 번)
	local same = #rows == #vm.Rows
	if same then
		for index, row in vm.Rows do
			if rows[index].Level ~= row.Level then
				same = false
				break
			end
		end
	end
	if same then
		return
	end
	for _, old in rows do
		old.Button:Destroy()
	end
	table.clear(rows)
	local ui = self._ui
	for index, row in vm.Rows do
		local button = newTextButton(
			"Row_" .. row.Level,
			FONT_BOLD,
			numberOf(ui, "RowTextSize"),
			self._colors.Row,
			self._colors.Text
		)
		button.TextXAlignment = Enum.TextXAlignment.Left
		local hint = newLabel("Hint", FONT_REGULAR, numberOf(ui, "HintTextSize"), self._colors.TextDim)
		hint.Parent = button
		addCorner(button, numberOf(ui, "CornerRadius"))
		local level = row.Level
		self._janitor:Add(button.Activated:Connect(function()
			if not self._destroyed then
				self.LevelSelected:Fire(level)
			end
		end))
		button.Parent = self._panel
		rows[index] = { Button = button, Hint = hint, Level = level }
	end
end

local function applyLayout(self: View)
	local vm = self._vm
	local ui = self._ui
	-- 설정 버튼: 자리는 hud-layout 의 otherHudRects 가 정한다
	local buttonScreen = logicalScreen(self, self._buttonGui, self._buttonScale)
	if buttonScreen ~= nil then
		local others = MapLoadingState.otherHudRects(self._config.Ui, buttonScreen, #Factions.List)
		local rect: Rect? = others.SettingsButton
		assert(
			rect ~= nil,
			"QualitySettingsView: MapLoadingState.otherHudRects 에 SettingsButton 이 없다(hud-layout 패키지)"
		)
		self._buttonRect = { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
		setRect(self._button, rect, buttonScreen.h)
	end
	if vm == nil then
		return
	end
	local screen = logicalScreen(self, self._panelGui, self._panelScale)
	if screen == nil then
		return
	end
	local rowCount = #vm.Rows
	local panel = QualityUiState.panelRect(ui, screen, rowCount)
	self._panelRect = panel
	setRect(self._panel, panel)
	local rects = QualityUiState.rowRects(ui, panel, rowCount)
	local padding = numberOf(ui, "Padding")
	local hintMin = numberOf(ui, "RowHintMinHeight")
	local hintSize = numberOf(ui, "HintTextSize")
	for index, row in self._rows do
		local rect = rects.Rows[index]
		setRect(row.Button, { x = rect.x - panel.x, y = rect.y - panel.y, w = rect.w, h = rect.h })
		local showHint = rect.h >= hintMin
		row.Hint.Visible = showHint
		row.Hint.Position = UDim2.fromOffset(padding, rect.h - hintSize - 8)
		row.Hint.Size = UDim2.fromOffset(math.max(0, rect.w - 2 * padding), hintSize + 4)
		row.Button.TextYAlignment = if showHint then Enum.TextYAlignment.Top else Enum.TextYAlignment.Center
	end
	local close = rects.Close
	setRect(self._close, { x = close.x - panel.x, y = close.y - panel.y, w = close.w, h = close.h })
	-- 제목(위) + 현재 레벨(그 아래, 제목 칸 안)
	local titleHeight = numberOf(ui, "TitleHeight")
	local titleText = numberOf(ui, "TitleTextSize")
	local innerW = math.max(0, panel.w - 2 * padding)
	setRect(self._title, { x = padding, y = padding, w = innerW, h = math.min(titleText + 4, titleHeight) })
	setRect(self._current, {
		x = padding,
		y = padding + math.min(titleText + 4, titleHeight),
		w = innerW,
		h = math.max(0, titleHeight - titleText - 4),
	})
	-- 안내 문구: 마지막 줄 아래~닫기 위가 HintHeight 이상일 때만
	local noteTop = panel.y + padding + titleHeight
	if #rects.Rows > 0 then
		local last = rects.Rows[#rects.Rows]
		noteTop = last.y + last.h
	end
	local noteHeight = close.y - noteTop
	local showNote = noteHeight >= numberOf(ui, "HintHeight")
	self._note.Visible = showNote
	if showNote then
		setRect(self._note, { x = padding, y = noteTop - panel.y, w = innerW, h = noteHeight })
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

function QualitySettingsView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Quality
	assert(type(ui) == "table", "QualitySettingsView: Config.Quality 가 없다")
	assert(type(config.Platform) == "table", "QualitySettingsView: Config.Platform 이 없다")
	assert(type(config.Ui) == "table", "QualitySettingsView: Config.Ui 가 없다")
	local janitor = Janitor.new()
	local colors = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		RowSelected = colorOf(ui, "RowSelectedColor"),
		Button = colorOf(ui, "ButtonColor"),
		Text = colorOf(ui, "TextColor"),
		TextDim = colorOf(ui, "TextDimColor"),
	}
	local cornerRadius = numberOf(ui, "CornerRadius")
	local scale = computeScale(config.Platform)

	-- 설정 버튼 화면
	local buttonGui = Instance.new("ScreenGui")
	buttonGui.Name = BUTTON_GUI_NAME
	buttonGui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도 남아 있어야 한다
	buttonGui.DisplayOrder = numberOf(ui, "ButtonDisplayOrder")
	buttonGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	buttonGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	buttonGui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	janitor:Add(buttonGui)
	local buttonScale = Instance.new("UIScale")
	buttonScale.Scale = scale
	buttonScale.Parent = buttonGui
	local buttonHud = Instance.new("Frame")
	buttonHud.Name = "Hud"
	buttonHud.BackgroundTransparency = 1
	buttonHud.BorderSizePixel = 0
	buttonHud.Active = false
	buttonHud.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayoutFrames 가 한다
	buttonHud.Parent = buttonGui
	local button = newTextButton("Button", FONT_BOLD, numberOf(ui, "ButtonTextSize"), colors.Button, colors.Text)
	button.BackgroundTransparency = numberOf(ui, "ButtonTransparency")
	button.TextWrapped = true
	addCorner(button, cornerRadius)
	button.Parent = buttonHud

	-- 모달 화면
	local panelGui = Instance.new("ScreenGui")
	panelGui.Name = PANEL_GUI_NAME
	panelGui.ResetOnSpawn = false
	panelGui.DisplayOrder = numberOf(ui, "DisplayOrder")
	panelGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	panelGui.ScreenInsets = Enum.ScreenInsets.None
	janitor:Add(panelGui)
	local panelScale = Instance.new("UIScale")
	panelScale.Scale = scale
	panelScale.Parent = panelGui
	local backdrop =
		newTextButton("Backdrop", FONT_REGULAR, numberOf(ui, "HintTextSize"), Color3.new(0, 0, 0), colors.Text)
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
	backdrop.BackgroundTransparency = numberOf(ui, "BackdropTransparency")
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.Visible = false
	backdrop.Parent = panelGui
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.BackgroundColor3 = colors.Panel
	panel.BorderSizePixel = 0
	panel.Active = true -- 빈 곳을 눌러도 막으로 전달되어 닫히지 않게
	addCorner(panel, cornerRadius)
	panel.Parent = backdrop
	local title = newLabel("Title", FONT_BOLD, numberOf(ui, "TitleTextSize"), colors.Text)
	title.Parent = panel
	local current = newLabel("Current", FONT_REGULAR, numberOf(ui, "HintTextSize"), colors.TextDim)
	current.Parent = panel
	local note = newLabel("Note", FONT_REGULAR, numberOf(ui, "HintTextSize"), colors.TextDim)
	note.Parent = panel
	local close = newTextButton("Close", FONT_BOLD, numberOf(ui, "ButtonTextSize"), colors.Button, colors.Text)
	addCorner(close, cornerRadius)
	close.Parent = panel

	local self: View = setmetatable({
		OpenRequested = Signal.new(),
		LevelSelected = Signal.new(),
		CloseRequested = Signal.new(),

		_janitor = janitor,
		_config = config,
		_ui = ui,
		_buttonGui = buttonGui,
		_buttonScale = buttonScale,
		_buttonHud = buttonHud,
		_button = button,
		_panelGui = panelGui,
		_panelScale = panelScale,
		_backdrop = backdrop,
		_panel = panel,
		_title = title,
		_current = current,
		_note = note,
		_close = close,
		_rows = {},
		_colors = colors,
		_vm = nil,
		_screen = nil,
		_isTouch = false,
		_buttonRect = nil,
		_panelRect = nil,
		_destroyed = false,
	}, QualitySettingsView)

	janitor:Add(button.Activated:Connect(function()
		if not self._destroyed then
			self.OpenRequested:Fire()
		end
	end))
	janitor:Add(close.Activated:Connect(function()
		if not self._destroyed then
			self.CloseRequested:Fire()
		end
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		if not self._destroyed then
			self.CloseRequested:Fire()
		end
	end))
	janitor:Add(function()
		self.OpenRequested:DisconnectAll()
		self.LevelSelected:DisconnectAll()
		self.CloseRequested:DisconnectAll()
	end)
	janitor:Add(buttonGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayoutFrames(self)
		applyLayout(self)
	end))

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	for _, name in { BUTTON_GUI_NAME, PANEL_GUI_NAME } do
		local previous = options.Parent:FindFirstChild(name)
		if previous ~= nil then
			previous:Destroy()
		end
	end
	buttonGui.Parent = options.Parent
	panelGui.Parent = options.Parent
	relayoutFrames(self)
	return self
end

-- ViewModel 대로 화면을 갱신한다. 여러 번 불러도 안전하고(바뀐 값만 반영) 줄 수가 같으면 Instance 를 새로 만들지 않는다.
function QualitySettingsView.Render(self: View, vm: ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	self._vm = vm
	ensureRows(self, vm)
	if self._button.Text ~= vm.ButtonText then
		self._button.Text = vm.ButtonText
	end
	self._title.Text = vm.Title
	self._current.Text = vm.CurrentText
	self._note.Text = vm.NoteText
	self._close.Text = vm.CloseText
	for index, row in vm.Rows do
		local view = self._rows[index]
		view.Button.Text = row.Text
		view.Button.BackgroundColor3 = if row.Selected then self._colors.RowSelected else self._colors.Row
		view.Hint.Text = row.Hint
	end
	if self._backdrop.Visible ~= vm.PanelVisible then
		self._backdrop.Visible = vm.PanelVisible
	end
	applyLayout(self)
end

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). View 가 배율로 나눠서 쓴다.
function QualitySettingsView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	applyScale(self)
	applyLayout(self)
end

-- 배율 적용 전 화면 크기. 아직 모르면 nil.
function QualitySettingsView.LogicalScreen(self: View): ScreenSize?
	if self._destroyed then
		return nil
	end
	applyScale(self)
	return logicalScreen(self, self._buttonGui, self._buttonScale)
end

-- 지금 설정 버튼 자리(배율 적용 전 px, 복사본). 아직 모르면 nil.
function QualitySettingsView.GetButtonRect(self: View): Rect?
	local rect = self._buttonRect
	if rect == nil then
		return nil
	end
	return { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
end

-- 지금 패널 자리(배율 적용 전 px, 복사본). 아직 모르면 nil.
function QualitySettingsView.GetPanelRect(self: View): Rect?
	local rect = self._panelRect
	if rect == nil then
		return nil
	end
	return { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function QualitySettingsView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return QualitySettingsView
