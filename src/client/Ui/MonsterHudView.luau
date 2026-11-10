--!strict
-- [Roblox · 클라이언트] 괴수 공격 HUD(View). ScreenGui 를 코드로 만들고(에셋 불필요) MonsterHudState.ViewModel 대로 쿨다운 막대·물 밖 경고·(터치) 공격 버튼을 그린다.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/MonsterHudState.compute 가, 어디에 둘지는 MonsterHudState.attackButtonRect 가,
-- 언제 갱신할지·입력을 어떻게 해석할지는 MonsterController 가 정한다. 이 View 는 (1) 화면 구성 (2) 배율·배치 적용 (3) 버튼 신호만 맡는다. 계약: docs/stages/stage-5a.md §3.9.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "MonsterHud"  (ResetOnSpawn=false, ScreenInsets=None, DisplayOrder = Config.Ui.MonsterHud.DisplayOrder)
--     UIScale               Config.Platform.Mobile/Pc.UiScale
--     Hud                   화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 살아 있는 괴수가 아니면 통째로 숨긴다
--       CooldownBar         화면 가운데 아래 막대(Fill = 남은 쿨다운 비율). 조준선이 없는 괴수용
--       AttackButton        터치 공격 버튼(모바일만. Active=true, 누르고 있는 동안 AttackPressed → AttackReleased)
--   ScreenGui "MonsterHudTop" (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = 같은 값) + UIScale
--     Hud                   투명한 틀
--       Warning             물 밖 경고 알약(위쪽 가운데 '진영 변경'·카운트다운·'괴수 선택' 버튼 아래. MonsterHudState.warningRect)
--
-- ScreenInsets = None 인 이유: 쿨다운 막대가 화면 정중앙(카메라 시점 기준)에서 일정 거리에 있어야 하고, 터치 버튼 자리는 점프 버튼 추정 영역(Config.Ui.Combat.JumpReserve) 기준이다.
-- 경고 알약만 별도 ScreenGui(CoreUISafeInsets)에 두는 이유: 피해야 하는 위쪽 가운데 버튼들('진영 변경'·'괴수 선택')이 안전 영역(기기 노치·Roblox 상단 바 안쪽) 기준으로 놓여서, 같은 좌표계에 둬야 겹침 계산이 맞는다.
-- Hud 틀을 두는 이유는 CombatHudView 머리말과 같다(UIScale 이 위치까지 곱하는지 문서에 없어서 1/배율 로 줄인 틀 안에서 계산한다).
-- 공개 신호(Util/Signal): AttackPressed · AttackReleased

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local MonsterHudState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterHudState"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type Rect = MonsterHudState.Rect

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.MonsterHud · Ui.Combat(점프 영역) · Platform 을 읽는다
}

export type ScreenSize = { w: number, h: number }

type ViewFields = {
	AttackPressed: Signal.Signal,
	AttackReleased: Signal.Signal,
	_janitor: Janitor.Janitor,
	_ui: any, -- Config.Ui.MonsterHud
	_uiAll: any, -- Config.Ui 전체(점프 영역·다른 HUD 자리를 구한다)
	_platform: any, -- Config.Platform
	_gui: ScreenGui,
	_uiScale: UIScale,
	_warnGui: ScreenGui, -- 경고 알약 전용(CoreUISafeInsets)
	_warnScale: UIScale,
	_warnHud: Frame,
	_hud: Frame,
	_bar: Frame,
	_fill: Frame,
	_warning: TextLabel,
	_button: TextButton,
	_viewport: ScreenSize?, -- 실제 화면 크기(px). SetLayout 이 정한다. 아직 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_avoid: { Rect }?, -- SetLayout 이 받은 겹침 회피 영역(nil = 기본: 다른 단계 HUD 자리를 계산)
	_holdInput: InputObject?, -- 공격 버튼을 누르고 있는 입력(없으면 nil)
	_destroyed: boolean,
}

local MonsterHudView = {}
MonsterHudView.__index = MonsterHudView

export type View = typeof(setmetatable({} :: ViewFields, MonsterHudView))

local GUI_NAME = "MonsterHud"
local WARN_GUI_NAME = "MonsterHudTop"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.MonsterHud 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "MonsterHudView: Config.Ui.MonsterHud." .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"MonsterHudView: Config.Ui.MonsterHud." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"MonsterHudView: Config.Ui.MonsterHud." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 + 키보드·마우스를 둘 다 갖춘 PC 형태가 아님. CombatHudView 와 같은 규칙)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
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

-- 점프 버튼 추정 영역 크기(Config.Ui.Combat.JumpReserve = { 너비, 높이 }). 없으면 { 0, 0 } (피할 곳 없음).
local function jumpReserve(uiAll: any): { number }
	local combat = if type(uiAll) == "table" then uiAll.Combat else nil
	local value = if type(combat) == "table" then combat.JumpReserve else nil
	if type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number" then
		return { value[1], value[2] }
	end
	return { 0, 0 }
end

-- 공격 버튼이 가리면 안 되는 다른 단계 HUD 의 자리(위쪽 가운데 진영 변경·카운트다운, 왼쪽 가운데 포인트·상점·클랜 버튼). 전투 HUD 와 같은 방식.
-- Config.Ui 에 해당 구역이 없으면(시험용 가짜 설정 등) nil = 피할 곳 없음. UIScale 적용 전 px 기준.
local function otherHudRects(uiAll: any, screen: ScreenSize): { Rect }?
	if
		type(uiAll) ~= "table"
		or type(uiAll.FactionSelect) ~= "table"
		or type(uiAll.PointsHud) ~= "table"
		or type(uiAll.Shop) ~= "table"
		or type(uiAll.Clan) ~= "table"
	then
		return nil
	end
	local rects = MapLoadingState.otherHudRects(uiAll, screen, 1) -- 진영 수는 FactionPanel(안 쓴다)에만 영향
	local list: { Rect } = {}
	for name, rect in rects do
		if name ~= "FactionPanel" then
			table.insert(list, rect)
		end
	end
	return list
end

-- 경고 알약이 피해야 하는 위쪽 가운데 HUD 의 자리: '진영 변경' 버튼·카운트다운(1단계)과 그 아래 '괴수 선택' 버튼(5a). 안전 영역 기준 좌표(경고 알약도 같은 안전 영역 ScreenGui).
-- 해당 구역이 Config.Ui 에 없으면(시험용 가짜 설정 등) 그만큼만 돌려준다. UIScale 적용 전 px 기준.
local function topCenterRects(uiAll: any, screen: ScreenSize): { Rect }
	local list: { Rect } = {}
	if type(uiAll) ~= "table" then
		return list
	end
	if
		type(uiAll.FactionSelect) == "table"
		and type(uiAll.PointsHud) == "table"
		and type(uiAll.Shop) == "table"
		and type(uiAll.Clan) == "table"
	then
		local rects = MapLoadingState.otherHudRects(uiAll, screen, 1)
		table.insert(list, rects.ChangeButton)
		table.insert(list, rects.Countdown)
	end
	if type(uiAll.FactionSelect) == "table" and type(uiAll.MonsterSelect) == "table" then
		table.insert(list, MonsterSelectState.openButtonRect(uiAll, screen))
	end
	return list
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

local function setTransparency(target: GuiObject, value: number)
	if target.BackgroundTransparency ~= value then
		target.BackgroundTransparency = value
	end
end

local function setRect(target: GuiObject, rect: Rect)
	local position = UDim2.fromOffset(rect.x, rect.y)
	local size = UDim2.fromOffset(rect.w, rect.h)
	if target.Position ~= position then
		target.Position = position
	end
	if target.Size ~= size then
		target.Size = size
	end
end

local function addCorner(target: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = target
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- 현재 화면 크기·배율·터치 여부로 모든 요소의 자리를 다시 정한다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	if scale <= 0 or self._warnScale.Scale <= 0 then
		return
	end
	self._hud.Size = UDim2.fromScale(1 / scale, 1 / scale)
	local viewport = self._viewport
	local width, height
	if viewport ~= nil then
		width, height = viewport.w, viewport.h
	else
		local size = self._gui.AbsoluteSize
		width, height = size.X, size.Y
	end
	if width <= 0 or height <= 0 then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). SetLayout 이 크기를 알려 준다.
	end
	local screen: ScreenSize = { w = width / scale, h = height / scale }
	local ui = self._ui

	-- 쿨다운 막대: 화면 가운데 아래(가운데에서 CooldownBarOffsetY 만큼 아래가 막대 중심)
	local barW, barH = pairOf(ui, "CooldownBarSize")
	setRect(self._bar, {
		x = (screen.w - barW) / 2,
		y = screen.h / 2 + numberOf(ui, "CooldownBarOffsetY") - barH / 2,
		w = barW,
		h = barH,
	})

	-- 물 밖 경고 알약: 가로 가운데, 세로 = 화면 높이 × WarningAnchorY 이되 위쪽 가운데 HUD('진영 변경'·카운트다운·'괴수 선택') 아래로 민다(MonsterHudState.warningRect).
	-- 안전 영역 ScreenGui 안이라 가로는 AnchorPoint 0.5 / Position 0.5 로 가운데에 둔다.
	local warnRect = MonsterHudState.warningRect(ui, screen, topCenterRects(self._uiAll, screen))
	self._warnHud.Size = UDim2.fromScale(1 / self._warnScale.Scale, 1 / self._warnScale.Scale)
	local warnPosition = UDim2.new(0.5, 0, 0, warnRect.y)
	local warnSize = UDim2.fromOffset(warnRect.w, warnRect.h)
	if self._warning.Position ~= warnPosition then
		self._warning.Position = warnPosition
	end
	if self._warning.Size ~= warnSize then
		self._warning.Size = warnSize
	end

	-- 터치 공격 버튼(모바일만 보인다. 보임 여부는 Render 가 정한다): 점프 영역 왼쪽, 다른 HUD 와 겹치지 않는 자리
	if self._isTouch then
		local avoid = self._avoid
		if avoid == nil then
			avoid = otherHudRects(self._uiAll, screen)
		end
		setRect(self._button, MonsterHudState.attackButtonRect(ui, screen, jumpReserve(self._uiAll), avoid))
	end
end

-- 플랫폼 배율을 다시 평가한다(블루투스 키보드 연결 등으로 바뀔 수 있다).
local function applyScale(self: View)
	local scale = computeScale(self._platform)
	if self._uiScale.Scale ~= scale then
		self._uiScale.Scale = scale
		self._warnScale.Scale = scale
		relayout(self)
	end
end

----------------------------------------------------------------------
-- 공격 버튼 "누르고 있기"
----------------------------------------------------------------------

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

local function releaseHold(self: View)
	if self._holdInput == nil then
		return
	end
	self._holdInput = nil
	self.AttackReleased:Fire()
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function MonsterHudView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.MonsterHud else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	assert(type(ui) == "table", "MonsterHudView: Config.Ui.MonsterHud 가 없다")
	assert(type(platform) == "table", "MonsterHudView: Config.Platform 이 없다")
	local strings: any = if type(config.Strings) == "table" then config.Strings.Monster else nil
	assert(type(strings) == "table", "MonsterHudView: Config.Strings.Monster 가 없다")

	local janitor = Janitor.new()
	local textColor = colorOf(ui, "TextColor")
	local panelColor = colorOf(ui, "PanelColor")
	local panelTransparency = numberOf(ui, "PanelTransparency")
	local cornerRadius = numberOf(ui, "CornerRadius")

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도 남아 있어야 한다
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = computeScale(platform)
	uiScale.Parent = gui

	local hud = Instance.new("Frame")
	hud.Name = "Hud"
	hud.BackgroundTransparency = 1
	hud.BorderSizePixel = 0
	hud.Active = false
	hud.Size = UDim2.fromScale(1 / uiScale.Scale, 1 / uiScale.Scale)
	hud.Visible = false
	hud.Parent = gui

	-- 쿨다운 막대(Fill 너비 = 남은 비율)
	local bar = Instance.new("Frame")
	bar.Name = "CooldownBar"
	bar.BackgroundColor3 = panelColor
	bar.BackgroundTransparency = panelTransparency
	bar.BorderSizePixel = 0
	bar.Active = false
	bar.Visible = false
	addCorner(bar, cornerRadius)
	bar.Parent = hud
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = colorOf(ui, "CooldownBarColor")
	fill.BackgroundTransparency = 0
	fill.BorderSizePixel = 0
	fill.Active = false
	fill.Size = UDim2.fromScale(0, 1)
	addCorner(fill, cornerRadius)
	fill.Parent = bar

	-- 물 밖 경고 알약: 위쪽 가운데 버튼들과 같은 안전 영역을 쓰는 별도 ScreenGui 에 둔다(머리말)
	local warnGui = Instance.new("ScreenGui")
	warnGui.Name = WARN_GUI_NAME
	warnGui.ResetOnSpawn = false
	warnGui.DisplayOrder = numberOf(ui, "DisplayOrder")
	warnGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	warnGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	janitor:Add(warnGui)

	local warnScale = Instance.new("UIScale")
	warnScale.Scale = uiScale.Scale
	warnScale.Parent = warnGui

	local warnHud = Instance.new("Frame")
	warnHud.Name = "Hud"
	warnHud.BackgroundTransparency = 1
	warnHud.BorderSizePixel = 0
	warnHud.Active = false
	warnHud.Size = UDim2.fromScale(1 / warnScale.Scale, 1 / warnScale.Scale)
	warnHud.Parent = warnGui

	local warning = Instance.new("TextLabel")
	warning.Name = "Warning"
	warning.AnchorPoint = Vector2.new(0.5, 0)
	warning.BackgroundColor3 = panelColor
	warning.BackgroundTransparency = panelTransparency
	warning.BorderSizePixel = 0
	warning.Font = FONT_BOLD
	warning.TextSize = numberOf(ui, "WarningTextSize")
	warning.TextColor3 = colorOf(ui, "WarningColor")
	warning.TextWrapped = true
	warning.Text = ""
	warning.Visible = false
	addCorner(warning, cornerRadius)
	warning.Parent = warnHud

	-- 터치 공격 버튼(모바일만 보인다). 눌린 채 유지하는 입력을 이 버튼이 받는다(Active=true: 카메라 드래그로 새지 않는다).
	local button = Instance.new("TextButton")
	button.Name = "AttackButton"
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Active = true
	button.Font = FONT_BOLD
	button.Text = tostring(strings.AttackButton)
	button.TextSize = numberOf(ui, "TouchTextSize")
	button.TextColor3 = textColor
	button.TextScaled = false
	button.BackgroundColor3 = colorOf(ui, "TouchButtonColor")
	button.BackgroundTransparency = numberOf(ui, "TouchButtonTransparency")
	button.Visible = false
	addCorner(button, cornerRadius)
	button.Parent = hud

	local self: View = setmetatable({
		AttackPressed = Signal.new(),
		AttackReleased = Signal.new(),
		_janitor = janitor,
		_ui = ui,
		_uiAll = uiAll,
		_platform = platform,
		_gui = gui,
		_uiScale = uiScale,
		_warnGui = warnGui,
		_warnScale = warnScale,
		_warnHud = warnHud,
		_hud = hud,
		_bar = bar,
		_fill = fill,
		_warning = warning,
		_button = button,
		_viewport = nil,
		_isTouch = false,
		_avoid = nil,
		_holdInput = nil,
		_destroyed = false,
	}, MonsterHudView)

	for _, signal in { self.AttackPressed, self.AttackReleased } do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end

	-- 공격 버튼: 누르는 동안 연사. 버튼의 입력 이벤트로 시작하고, 같은 입력이 어디서 끝나든(손가락이 버튼 밖으로 나가도) 끝낸다.
	local began = eventOf(button, "InputBegan")
	if began ~= nil then
		janitor:Add(began:Connect(function(input: InputObject)
			MonsterHudView.AttackInputBegan(self, input)
		end))
	end
	janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		MonsterHudView.AttackInputEnded(self, input)
	end))
	-- 화면 크기가 바뀌면 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	for _, name in { GUI_NAME, WARN_GUI_NAME } do
		local previous = options.Parent:FindFirstChild(name)
		if previous ~= nil then
			previous:Destroy()
		end
	end
	gui.Parent = options.Parent
	warnGui.Parent = options.Parent
	relayout(self)
	return self
end

-- 공격 버튼 위에서 포인터 입력(터치·마우스 왼쪽)이 시작됐다. 이미 누르고 있으면 무시(다른 손가락).
function MonsterHudView.AttackInputBegan(self: View, input: InputObject)
	if self._destroyed or self._holdInput ~= nil or not self._isTouch or not isPointerInput(input) then
		return
	end
	self._holdInput = input
	self.AttackPressed:Fire()
end

-- 포인터 입력이 끝났다. 공격 버튼을 누르게 한 바로 그 입력(또는 마우스 왼쪽 버튼)일 때만 AttackReleased.
function MonsterHudView.AttackInputEnded(self: View, input: InputObject)
	local held = self._holdInput
	if self._destroyed or held == nil then
		return
	end
	if
		input == held
		or (input.UserInputType == Enum.UserInputType.MouseButton1 and held.UserInputType == input.UserInputType)
	then
		releaseHold(self)
	end
end

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). avoid = 겹치지 않을 다른 HUD 영역(UIScale 적용 전 px, nil = 다른 단계 HUD 자리를 계산).
function MonsterHudView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean, avoid: { Rect }?)
	if self._destroyed then
		return
	end
	self._viewport = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	self._avoid = avoid
	applyScale(self)
	relayout(self)
	if not isTouch then
		releaseHold(self)
	end
end

-- MonsterHudState.compute 의 결과를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function MonsterHudView.Render(self: View, vm: MonsterHudState.ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	setVisible(self._hud, vm.Visible)
	if not vm.Visible then
		setVisible(self._warning, false) -- 경고 알약은 Hud 틀 밖(안전 영역 ScreenGui)이라 따로 숨긴다
		releaseHold(self) -- 숨는 순간 눌려 있던 공격은 끝낸다
		return
	end
	local ui = self._ui

	-- 터치 버튼은 SetLayout 의 터치 여부와 ViewModel 이 모두 켜져 있을 때만(사용할 수 없을 때는 더 흐리게)
	setText(self._button, vm.ButtonText)
	setVisible(self._button, vm.TouchButtonVisible and self._isTouch)
	setTransparency(
		self._button,
		if vm.AttackEnabled
			then numberOf(ui, "TouchButtonTransparency")
			else numberOf(ui, "TouchButtonDisabledTransparency")
	)

	-- 쿨다운 막대
	setVisible(self._bar, vm.CooldownVisible)
	if vm.CooldownVisible then
		local size = UDim2.fromScale(vm.CooldownFraction, 1)
		if self._fill.Size ~= size then
			self._fill.Size = size
		end
	end

	-- 물 밖 경고
	setText(self._warning, vm.WarningText)
	setVisible(self._warning, vm.Visible and vm.WarningVisible)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function MonsterHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._holdInput = nil
	self._janitor:Cleanup()
end

return MonsterHudView
