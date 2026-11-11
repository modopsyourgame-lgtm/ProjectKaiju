--!strict
-- [Roblox · 클라이언트] 무전 버튼(View). ScreenGui 를 코드로 만들고(에셋 불필요) RadioUiState.ViewModel 의 버튼 부분을 그린다. 계약: docs/stages/stage-11.md §3.8, 결정 D-300.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/RadioUiState.compute 가, 버튼 자리(Rect)는 RadioUiState.buttonRect 가,
-- 짧게/길게 누르기 해석과 서버 요청은 RadioController 가 한다. 이 View 는 (1) 화면 구성 (2) 누름·뗌을 시그널로 알림 (3) PC/모바일 배율·자리 적용만 맡는다.
--
-- 화면 구성:
--   ScreenGui "RadioButton"  (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = Config.Ui.Radio.ButtonDisplayOrder)
--     UIScale                Config.Platform.Mobile/Pc.UiScale
--     Hud                    화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다. 이유는 Ui/FactionSelectView 머리말과 같다)
--       Button               무전 버튼 1개(PC 는 주파수 글자 포함, 터치는 56x56). 자리 = Render 로 받은 Rect(배율 적용 전 px)
-- 입력: 버튼 위에서 포인터(마우스 왼쪽·터치)가 시작하면 PressBegan, 그 입력이 어디서 끝나든(손가락이 버튼 밖으로 나가도) PressEnded.
--   TextButton.Activated 는 쓰지 않는다(길게 누르기와 짧게 누르기를 컨트롤러가 가르므로 누름·뗌만 필요하다).
-- 공개 신호(Util/Signal): PressBegan · PressEnded
-- 공개: new · Render(vm, rect) · SetLayout(screen, isTouch) · LogicalScreen() · GetButtonRect() · Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = RadioUiState.ViewModel

export type Rect = { x: number, y: number, w: number, h: number }
export type ScreenSize = { w: number, h: number }

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.Radio / Platform 을 읽는다
}

type ViewFields = {
	PressBegan: Signal.Signal, -- () 버튼 위에서 포인터 입력이 시작됐다
	PressEnded: Signal.Signal, -- () 그 입력이 끝났다(버튼 밖에서 끝나도)
	LayoutChanged: Signal.Signal, -- () ScreenGui 안전 영역의 크기가 달라졌다

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_button: TextButton,
	_ui: any, -- Config.Ui.Radio
	_platform: any,
	_idleColor: Color3,
	_talkingColor: Color3,
	_noChannelColor: Color3,
	_textColor: Color3,
	_textSizePc: number,
	_textSizeTouch: number,
	_screen: ScreenSize?, -- SetLayout 이 알려 준 실제 화면 크기(배율 적용 전이 아님)
	_isTouch: boolean,
	_rect: Rect?,
	_holdInput: any?, -- 버튼을 누르게 한 입력(같은 입력의 끝에서만 PressEnded)
	_destroyed: boolean,
}

local RadioButtonView = {}
RadioButtonView.__index = RadioButtonView

export type View = typeof(setmetatable({} :: ViewFields, RadioButtonView))

local GUI_NAME = "RadioButton"
local BUTTON_NAME = "Button"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "RadioButtonView: Config.Ui.Radio." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"RadioButtonView: Config.Ui.Radio." .. key .. " 는 { r, g, b } 여야 한다"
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

-- 인스턴스의 이벤트(InputBegan 같은 것). 이벤트가 아니면(가짜 세계 등) nil.
local function eventOf(instance: Instance, name: string): any?
	local ok, signal = pcall(function()
		return (instance :: any)[name]
	end)
	if ok and signal ~= nil and type(signal) ~= "function" and type((signal :: any).Connect) == "function" then
		return signal
	end
	return nil
end

-- 마우스 왼쪽 버튼이나 터치(포인터)인가
local function isPointerInput(input: InputObject): boolean
	local inputType = input.UserInputType
	return inputType == Enum.UserInputType.Touch or inputType == Enum.UserInputType.MouseButton1
end

local function logicalScreen(self: View): ScreenSize?
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return nil
	end
	local screen = self._screen
	local size = self._gui.AbsoluteSize
	local width, height = size.X, size.Y
	if (not self._isTouch or width <= 0 or height <= 0) and screen ~= nil then
		width, height = screen.w, screen.h
	end
	if width <= 0 or height <= 0 then
		return nil
	end
	return { w = width / scale, h = height / scale }
end

local function applyRect(self: View)
	local rect = self._rect
	if rect == nil then
		return
	end
	local position = UDim2.fromOffset(rect.x, rect.y)
	if self._isTouch then
		local screen = logicalScreen(self)
		if screen ~= nil then
			position = UDim2.new(0, rect.x, 1, rect.y - screen.h)
		end
	end
	if self._button.Position ~= position then
		self._button.Position = position
	end
	local size = UDim2.fromOffset(rect.w, rect.h)
	if self._button.Size ~= size then
		self._button.Size = size
	end
end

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

function RadioButtonView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Ui.Radio
	local platform: any = config.Platform
	assert(type(ui) == "table", "RadioButtonView: Config.Ui.Radio 가 없다")
	assert(type(platform) == "table", "RadioButtonView: Config.Platform 이 없다")
	local janitor = Janitor.new()
	local textColor = colorOf(ui, "TextColor")
	local idleColor = colorOf(ui, "RadioIdleColor")

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도 남아 있어야 한다
	gui.DisplayOrder = numberOf(ui, "ButtonDisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = computeScale(platform)
	uiScale.Parent = gui

	local hud = Instance.new("Frame")
	hud.Name = "Hud"
	hud.BackgroundTransparency = 1
	hud.BorderSizePixel = 0
	hud.Active = false
	hud.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	hud.Parent = gui

	local button = Instance.new("TextButton")
	button.Name = BUTTON_NAME
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Font = FONT_BOLD
	button.TextSize = numberOf(ui, "ButtonTextSize")
	button.BackgroundColor3 = idleColor
	button.BackgroundTransparency = numberOf(ui, "ButtonTransparency")
	button.TextColor3 = textColor
	button.TextWrapped = true
	button.Text = ""
	button.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, numberOf(ui, "CornerRadius"))
	corner.Parent = button
	button.Parent = hud

	local self: View = setmetatable({
		PressBegan = Signal.new(),
		PressEnded = Signal.new(),
		LayoutChanged = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_button = button,
		_ui = ui,
		_platform = platform,
		_idleColor = idleColor,
		_talkingColor = colorOf(ui, "RadioTalkingColor"),
		_noChannelColor = colorOf(ui, "RadioNoChannelColor"),
		_textColor = textColor,
		_textSizePc = numberOf(ui, "ButtonTextSize"),
		_textSizeTouch = numberOf(ui, "ButtonTextSizeTouch"),
		_screen = nil,
		_isTouch = false,
		_rect = nil,
		_holdInput = nil,
		_destroyed = false,
	}, RadioButtonView)

	-- 버튼 위에서 시작한 포인터 입력. 이미 누르고 있으면 무시(다른 손가락).
	local began = eventOf(button, "InputBegan")
	if began ~= nil then
		janitor:Add(began:Connect(function(input: InputObject)
			if self._destroyed or self._holdInput ~= nil or not isPointerInput(input) then
				return
			end
			self._holdInput = input
			self.PressBegan:Fire()
		end))
	end
	-- 같은 입력이 어디서 끝나든 끝낸다(손가락이 버튼 밖으로 나가도). 마우스는 왼쪽 버튼이 떼어지면 끝.
	janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		local held = self._holdInput
		if self._destroyed or held == nil then
			return
		end
		if
			input == held
			or (input.UserInputType == Enum.UserInputType.MouseButton1 and held.UserInputType == input.UserInputType)
		then
			self._holdInput = nil
			self.PressEnded:Fire()
		end
	end))
	janitor:Add(function()
		self.PressBegan:DisconnectAll()
		self.PressEnded:DisconnectAll()
		self.LayoutChanged:DisconnectAll()
	end)
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
		self.LayoutChanged:Fire()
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
function RadioButtonView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	applyScale(self)
	relayout(self)
end

-- 배율 적용 전 화면 크기(컨트롤러가 버튼 자리 계산에 쓴다). 아직 모르면 nil.
function RadioButtonView.LogicalScreen(self: View): ScreenSize?
	if self._destroyed then
		return nil
	end
	applyScale(self)
	return logicalScreen(self)
end

-- 지금 버튼 자리(배율 적용 전 px, 복사본). 아직 자리를 받지 못했거나 보이지 않으면 nil.
function RadioButtonView.GetButtonRect(self: View): Rect?
	local rect = self._rect
	if rect == nil or not self._button.Visible then
		return nil
	end
	return { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
end

-- ViewModel 대로 버튼을 갱신한다. rect = 버튼 자리(RadioUiState.buttonRect). 여러 번 불러도 안전하고(바뀐 값만 반영) Instance 를 새로 만들지 않는다.
function RadioButtonView.Render(self: View, vm: ViewModel, rect: Rect)
	if self._destroyed then
		return
	end
	applyScale(self)
	local button = self._button
	local visible = vm.ButtonVisible
	if button.Visible ~= visible then
		button.Visible = visible
	end
	if not visible then
		-- 보이지 않는 동안 눌려 있던 입력은 끝난 것으로 본다(컨트롤러도 같은 때 제스처를 취소한다)
		self._holdInput = nil
		return
	end
	self._rect = { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
	applyRect(self)
	if button.Text ~= vm.ButtonText then
		button.Text = vm.ButtonText
	end
	local textSize = if self._isTouch then self._textSizeTouch else self._textSizePc
	if button.TextSize ~= textSize then
		button.TextSize = textSize
	end
	local color = self._idleColor
	if vm.ButtonState == "Talking" then
		color = self._talkingColor
	elseif vm.ButtonState == "NoChannel" then
		color = self._noChannelColor
	end
	if button.BackgroundColor3 ~= color then
		button.BackgroundColor3 = color
	end
end

-- 누르고 있던 입력을 끝난 것으로 잊는다(PressEnded 는 쏘지 않는다). 창 포커스를 잃어 InputEnded 가 오지 않을 때 컨트롤러가 부른다:
-- 안 잊으면 다음 눌림이 "이미 누르는 중" 으로 무시된다.
function RadioButtonView.CancelPress(self: View)
	self._holdInput = nil
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function RadioButtonView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._holdInput = nil
	self._janitor:Cleanup()
end

return RadioButtonView
