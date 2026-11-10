--!strict
-- [Roblox · 클라이언트] 파밍 결과 토스트 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) 줄(Row)과 자리(Rect)대로 읽기 전용 줄을 그린다. 계약: docs/stages/stage-10a.md §3.8, 결정 D-254·D-255.
-- 판단은 하지 않는다: 무엇을 보여 줄지(Row: 문구·종류·투명도)는 Logic/FarmUiState.toastCompute 가, 어디에 둘지(Rect)는 BaseUiState.toastRects 가, 이벤트·시간은 FarmController 가 한다.
-- 이 View 는 (1) 화면 구성 (2) 줄 풀(Instance 를 매번 새로 만들지 않고 재사용) (3) PC/모바일 배율 적용만 맡는다. 토스트는 읽기 전용이라 입력을 받지 않는다(Active = false, 버튼 없음). 8단계 BaseToastView 와 같은 구조다.
--
-- 화면 구성:
--   ScreenGui "FarmToast"   (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets — 차고 열기 버튼 화면과 같다, DisplayOrder = Config.Ui.FarmToast.DisplayOrder)
--     UIScale               Config.Platform.Mobile/Pc.UiScale
--     Hud                   화면 크기에 정확히 맞춘 투명한 틀(배율 보정). 줄의 좌표 기준
--       Row<번호>           둥근 Frame(배경색 = Kind(Got/Empty/Rejected) 별 색, 투명도 = BackgroundTransparency 와 Alpha 합성)
--         Text              TextLabel(TextScaled = false, TextSize = Config.Ui.FarmToast.TextSize)
-- 화면 크기는 SetLayout(실제 px)이 알려 준다. LogicalScreen() 이 배율로 나눈 "배율 적용 전 px" 를 돌려주므로 컨트롤러가 순수 규칙(toastRects)에 그대로 넘긴다.
-- 공개: new · Render(vm, rects) · SetLayout(screen, isTouch) · LogicalScreen() · Destroy()   (vm = FarmUiState.toastCompute 결과 { Rows })

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FarmUiState = require(Shared:WaitForChild("Logic"):WaitForChild("FarmUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

export type Rect = { x: number, y: number, w: number, h: number }
export type Row = FarmUiState.ToastRow
export type ViewModel = { Rows: { Row } }
export type ScreenSize = { w: number, h: number }

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.FarmToast / Platform 을 읽는다
}

type RowView = {
	Frame: Frame,
	Label: TextLabel,
}

type ViewFields = {
	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_ui: any, -- Config.Ui.FarmToast
	_platform: any, -- Config.Platform
	_rows: { RowView },
	_screen: ScreenSize?, -- SetLayout 이 알려 준 실제 화면 크기(px). 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_destroyed: boolean,
}

local FarmToastView = {}
FarmToastView.__index = FarmToastView

export type View = typeof(setmetatable({} :: ViewFields, FarmToastView))

local GUI_NAME = "FarmToast"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local TEXT_PADDING = 8 -- px: 줄 안쪽 좌우 여백(레이아웃 구조 상수, 게임플레이 수치가 아니다)

-- 종류(Got/Empty/Rejected) → 배경색 Config 키
local COLOR_KEYS: { [string]: string } = {
	[FarmUiState.ToastKind.Got] = "GotColor",
	[FarmUiState.ToastKind.Empty] = "EmptyColor",
	[FarmUiState.ToastKind.Rejected] = "RejectedColor",
}

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.FarmToast 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "FarmToastView: Config.Ui.FarmToast." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"FarmToastView: Config.Ui.FarmToast." .. key .. " 는 { r, g, b } 여야 한다"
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

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- 배율 적용 전 화면 크기(SetLayout 이 알려 준 실제 크기 / 배율, 모르면 ScreenGui.AbsoluteSize / 배율). 모르면 nil.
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

-- Hud 틀을 화면 크기에 맞춘다(UIScale 이 곱해지므로 1/배율).
local function relayout(self: View)
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return
	end
	self._hud.Size = UDim2.fromScale(1 / scale, 1 / scale)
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
-- 줄 풀
----------------------------------------------------------------------

local function setVisible(target: GuiObject, visible: boolean)
	if target.Visible ~= visible then
		target.Visible = visible
	end
end

-- 줄 하나(Frame + TextLabel)를 만든다. 처음 필요할 때 한 번씩만 만든다.
local function createRow(self: View, index: number): RowView
	local ui = self._ui
	local frame = Instance.new("Frame")
	frame.Name = "Row" .. tostring(index)
	frame.BorderSizePixel = 0
	frame.Active = false -- 읽기 전용: 입력을 받지 않는다
	frame.Visible = false
	frame.BackgroundColor3 = colorOf(ui, "GotColor")

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, numberOf(ui, "CornerRadius"))
	corner.Parent = frame

	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Active = false
	label.Font = FONT_BOLD
	label.TextScaled = false
	label.TextSize = numberOf(ui, "TextSize")
	label.TextColor3 = colorOf(ui, "TextColor")
	label.TextWrapped = true
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Position = UDim2.fromOffset(TEXT_PADDING, 0)
	label.Size = UDim2.new(1, -2 * TEXT_PADDING, 1, 0)
	label.Text = ""
	label.Parent = frame

	frame.Parent = self._hud
	local rowView: RowView = { Frame = frame, Label = label }
	self._rows[index] = rowView
	return rowView
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 줄은 처음 Render 될 때 만들어진다. 대기(yield)하지 않는다.
function FarmToastView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.FarmToast else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	assert(type(ui) == "table", "FarmToastView: Config.Ui.FarmToast 가 없다")
	assert(type(platform) == "table", "FarmToastView: Config.Platform 이 없다")
	-- 줄을 만들 때가 아니라 지금 Config 오류를 드러낸다
	for _, key in COLOR_KEYS do
		colorOf(ui, key)
	end
	colorOf(ui, "TextColor")
	numberOf(ui, "TextSize")
	numberOf(ui, "CornerRadius")
	numberOf(ui, "BackgroundTransparency")

	local janitor = Janitor.new()
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도(부활 때마다) 남아 있어야 한다
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- 위치 기준이 되는 차고 열기 버튼 화면과 같게
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = computeScale(platform)
	uiScale.Parent = gui

	local hud = Instance.new("Frame")
	hud.Name = "Hud"
	hud.BackgroundTransparency = 1
	hud.BorderSizePixel = 0
	hud.Active = false -- 입력을 막지 않는다
	hud.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	hud.Parent = gui

	local self: View = setmetatable({
		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_ui = ui,
		_platform = platform,
		_rows = {},
		_screen = nil,
		_isTouch = false,
		_destroyed = false,
	}, FarmToastView)

	-- 화면 크기가 바뀌면 틀을 다시 맞춘다(이벤트가 있을 때만 실행된다).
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

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). View 가 배율로 나눠서 쓴다.
function FarmToastView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	applyScale(self)
	relayout(self)
end

-- 배율 적용 전 화면 크기. 컨트롤러가 toastRects 에 넘긴다. 아직 화면 크기를 모르면 nil.
function FarmToastView.LogicalScreen(self: View): ScreenSize?
	if self._destroyed then
		return nil
	end
	applyScale(self)
	return logicalScreen(self)
end

-- vm.Rows[i] 를 rects[i] 자리에 그린다. 자리가 모자라면 남는 줄은 그리지 않고, 쓰지 않는 줄 Frame 은 숨긴다.
-- 여러 번 불러도 안전하고(바뀐 값만 반영), 줄 Instance 는 처음 필요할 때만 만든다.
function FarmToastView.Render(self: View, vm: ViewModel, rects: { Rect })
	if self._destroyed then
		return
	end
	applyScale(self)
	local ui = self._ui
	local rows = vm.Rows
	local baseTransparency = numberOf(ui, "BackgroundTransparency")
	local count = math.min(#rows, #rects)
	for index = 1, count do
		local row = rows[index]
		local rect = rects[index]
		local rowView = self._rows[index] or createRow(self, index)
		local frame, label = rowView.Frame, rowView.Label

		local colorKey = COLOR_KEYS[row.Kind] or COLOR_KEYS[FarmUiState.ToastKind.Got]
		local color = colorOf(ui, colorKey)
		if frame.BackgroundColor3 ~= color then
			frame.BackgroundColor3 = color
		end
		local alpha = math.clamp(row.Alpha, 0, 1)
		local transparency = 1 - (1 - baseTransparency) * alpha
		if frame.BackgroundTransparency ~= transparency then
			frame.BackgroundTransparency = transparency
		end
		local textTransparency = 1 - alpha
		if label.TextTransparency ~= textTransparency then
			label.TextTransparency = textTransparency
		end
		if label.Text ~= row.Text then
			label.Text = row.Text
		end
		local position = UDim2.fromOffset(rect.x, rect.y)
		if frame.Position ~= position then
			frame.Position = position
		end
		local size = UDim2.fromOffset(rect.w, rect.h)
		if frame.Size ~= size then
			frame.Size = size
		end
		setVisible(frame, true)
	end
	for index = count + 1, #self._rows do
		setVisible(self._rows[index].Frame, false)
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function FarmToastView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
	table.clear(self._rows)
end

return FarmToastView
