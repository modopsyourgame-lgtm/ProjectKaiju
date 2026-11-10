--!strict
-- [Roblox · 클라이언트] 항공형 비행 HUD(View). ScreenGui 를 코드로 만들고(에셋 불필요) FlightHudState.ViewModel 대로 터치 버튼 3개와 상태/안내 알약을 그린다.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/FlightHudState.compute 가, 어디에 둘지는 FlightHudState.layout 이,
-- 언제 갱신할지·입력을 어떻게 해석할지는 FlightController 가 정한다. 이 View 는 (1) 화면 구성 (2) 배율·배치 적용(겹치지 않을 다른 HUD 영역 모으기) (3) 버튼 신호만 맡는다. 계약: docs/stages/stage-5b.md §3.8.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "FlightHud"  (ResetOnSpawn=false, ScreenInsets=None, DisplayOrder = Config.Ui.FlightHud.DisplayOrder)
--     UIScale              Config.Platform.Mobile/Pc.UiScale
--     Hud                  화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 비행 HUD 를 쓸 수 없는 상태(괴수가 아님·항공형이 아님·죽음)면 통째로 숨긴다
--       ToggleButton       터치 전환 버튼(비행 ↔ 착륙). Activated 하면 TogglePressed
--       AscendButton       터치 상승 버튼(비행 중에만. 누르고 있는 동안 AscendPressed → AscendReleased)
--       DescendButton      터치 하강 버튼(비행 중에만. DescendPressed → DescendReleased)
--       Status             '비행 중 · 고도' 알약(비행 중, PC·모바일 모두). PC 에서 비행 중이 아니면 같은 자리에 키 안내를 보인다
--       Hint               PC 키 안내 알약(비행 중이면 Status 바로 아래)
-- ScreenInsets = None 인 이유: 버튼 자리는 점프 버튼·이동 스틱 추정 영역(Config.Ui.Combat.JumpReserve·ThumbstickReserve) 기준이고 5a 괴수 HUD 의 쿨다운 막대·공격 버튼도 같은 좌표계(화면 전체)라 같은 곳에 둬야 겹침 계산이 맞는다.
-- Hud 틀을 두는 이유는 MonsterHudView 머리말과 같다(UIScale 이 위치까지 곱하는지 문서에 없어서 1/배율 로 줄인 틀 안에서 계산한다).
-- 공개 신호(Util/Signal): TogglePressed · AscendPressed/AscendReleased · DescendPressed/DescendReleased

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FlightHudState = require(Shared:WaitForChild("Logic"):WaitForChild("FlightHudState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local MonsterHudState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterHudState"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type Rect = FlightHudState.Rect

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.FlightHud · Ui.Combat(점프·스틱 영역) · Platform · Strings 를 읽는다
}

export type ScreenSize = { w: number, h: number }

-- 누르고 있는 버튼: "Ascend" | "Descend"
type HoldName = "Ascend" | "Descend"

type ViewFields = {
	TogglePressed: Signal.Signal,
	AscendPressed: Signal.Signal,
	AscendReleased: Signal.Signal,
	DescendPressed: Signal.Signal,
	DescendReleased: Signal.Signal,
	_janitor: Janitor.Janitor,
	_ui: any, -- Config.Ui.FlightHud
	_uiAll: any, -- Config.Ui 전체(점프·스틱 영역·다른 HUD 자리를 구한다)
	_platform: any, -- Config.Platform
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_toggle: TextButton,
	_ascend: TextButton,
	_descend: TextButton,
	_status: TextLabel,
	_hint: TextLabel,
	_viewport: ScreenSize?, -- 실제 화면 크기(px). SetLayout 이 정한다. 아직 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_avoid: { Rect }?, -- SetLayout 이 받은 겹침 회피 영역(nil = 다른 HUD 자리를 모아서 계산)
	_layout: FlightHudState.Layout?, -- 마지막으로 계산한 배치(UIScale 적용 전 px)
	_statusSlotShown: boolean, -- 마지막 Render 에서 상태 알약이 보였는가(안내 알약 자리를 정한다)
	_holds: { [string]: InputObject? }, -- 이름 → 그 버튼을 누르고 있는 입력(없으면 nil)
	_destroyed: boolean,
}

local FlightHudView = {}
FlightHudView.__index = FlightHudView

export type View = typeof(setmetatable({} :: ViewFields, FlightHudView))

local GUI_NAME = "FlightHud"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.FlightHud 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "FlightHudView: Config.Ui.FlightHud." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"FlightHudView: Config.Ui.FlightHud." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 + 키보드·마우스를 둘 다 갖춘 PC 형태가 아님. MonsterHudView 와 같은 규칙)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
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

-- Roblox 기본 점프·이동 스틱 영역 추정 크기(Config.Ui.Combat.JumpReserve·ThumbstickReserve = { 너비, 높이 }). 없으면 { 0, 0 } (피할 곳 없음).
local function reservesOf(uiAll: any): FlightHudState.Reserves
	local combat = if type(uiAll) == "table" then uiAll.Combat else nil
	local function pairValue(key: string): { number }
		local value = if type(combat) == "table" then combat[key] else nil
		if type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number" then
			return { value[1], value[2] }
		end
		return { 0, 0 }
	end
	return { Jump = pairValue("JumpReserve"), Thumbstick = pairValue("ThumbstickReserve") }
end

local function hasHudSections(uiAll: any): boolean
	return type(uiAll) == "table"
		and type(uiAll.FactionSelect) == "table"
		and type(uiAll.PointsHud) == "table"
		and type(uiAll.Shop) == "table"
		and type(uiAll.Clan) == "table"
end

-- 다른 단계 HUD 의 자리(왼쪽 가운데 포인트·상점·클랜 버튼, 위쪽 가운데 진영 변경·카운트다운). 5a MonsterHudView 가 공격 버튼을 놓을 때 피하는 것과 같은 값.
local function otherHudRects(uiAll: any, screen: ScreenSize): { Rect }
	local list: { Rect } = {}
	if not hasHudSections(uiAll) then
		return list
	end
	for name, rect in MapLoadingState.otherHudRects(uiAll, screen, 1) do -- 진영 수는 FactionPanel(안 쓴다)에만 영향
		if name ~= "FactionPanel" then
			table.insert(list, rect)
		end
	end
	return list
end

-- 위쪽 가운데 HUD('진영 변경'·카운트다운·'괴수 선택' 버튼)의 자리. 5a 경고 알약이 이 아래로 밀리므로 경고 알약 자리를 구할 때 쓴다.
local function topCenterRects(uiAll: any, screen: ScreenSize): { Rect }
	local list: { Rect } = {}
	if type(uiAll) ~= "table" then
		return list
	end
	if hasHudSections(uiAll) then
		local rects = MapLoadingState.otherHudRects(uiAll, screen, 1)
		table.insert(list, rects.ChangeButton)
		table.insert(list, rects.Countdown)
	end
	if type(uiAll.FactionSelect) == "table" and type(uiAll.MonsterSelect) == "table" then
		table.insert(list, MonsterSelectState.openButtonRect(uiAll, screen))
	end
	return list
end

-- 비행 HUD 가 가급적 피해야 하는 다른 HUD 의 자리를 모은다(UIScale 적용 전 px):
-- 5a 공격 버튼(터치일 때만) · 5a 쿨다운 막대 · 왼쪽 가운데·위쪽 가운데 HUD(FactionPanel 제외) · '괴수 선택' 버튼 · 5a 경고 알약.
-- Config.Ui 에 해당 구역이 없으면(시험용 가짜 설정 등) 그만큼만 모은다. 5a 파일은 수정하지 않고 같은 규칙(MonsterHudState·MonsterSelectState)을 불러서 같은 값을 만든다.
local function collectAvoid(uiAll: any, screen: ScreenSize, isTouch: boolean): { Rect }
	local list: { Rect } = {}
	if type(uiAll) ~= "table" then
		return list
	end
	local others = otherHudRects(uiAll, screen)
	for _, rect in others do
		table.insert(list, rect)
	end
	if type(uiAll.FactionSelect) == "table" and type(uiAll.MonsterSelect) == "table" then
		table.insert(list, MonsterSelectState.openButtonRect(uiAll, screen))
	end
	local monsterUi = uiAll.MonsterHud
	if type(monsterUi) == "table" then
		local reserves = reservesOf(uiAll)
		if isTouch then
			table.insert(list, MonsterHudState.attackButtonRect(monsterUi, screen, reserves.Jump, others))
		end
		local barSize = monsterUi.CooldownBarSize
		local barOffsetY = monsterUi.CooldownBarOffsetY
		if
			type(barSize) == "table"
			and type(barSize[1]) == "number"
			and type(barSize[2]) == "number"
			and type(barOffsetY) == "number"
		then
			table.insert(list, {
				x = (screen.w - barSize[1]) / 2,
				y = screen.h / 2 + barOffsetY - barSize[2] / 2,
				w = barSize[1],
				h = barSize[2],
			})
		end
		table.insert(list, MonsterHudState.warningRect(monsterUi, screen, topCenterRects(uiAll, screen)))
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

-- 안내 알약 자리: 상태 알약이 보이면 그 바로 아래(화면 안으로 민다), 아니면 상태 알약 자리 그대로
local function hintRect(self: View, status: Rect, screen: ScreenSize): Rect
	if not self._statusSlotShown then
		return status
	end
	local gap = numberOf(self._ui, "TouchGap")
	local y = math.max(0, math.min(status.y + status.h + gap, screen.h - status.h))
	return { x = status.x, y = y, w = status.w, h = status.h }
end

-- 현재 화면 크기·배율·터치 여부로 모든 요소의 자리를 다시 정한다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	if scale <= 0 then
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

	local avoid = self._avoid
	if avoid == nil then
		avoid = collectAvoid(self._uiAll, screen, self._isTouch)
	end
	local layout = FlightHudState.layout(self._ui, screen, reservesOf(self._uiAll), avoid)
	self._layout = layout
	setRect(self._toggle, layout.Toggle)
	setRect(self._ascend, layout.Up)
	setRect(self._descend, layout.Down)
	setRect(self._status, layout.Status)
	setRect(self._hint, hintRect(self, layout.Status, screen))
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
-- 상승·하강 버튼 "누르고 있기"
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

local function releaseHold(self: View, name: HoldName)
	if self._holds[name] == nil then
		return
	end
	self._holds[name] = nil
	if name == "Ascend" then
		self.AscendReleased:Fire()
	else
		self.DescendReleased:Fire()
	end
end

local function releaseAllHolds(self: View)
	releaseHold(self, "Ascend")
	releaseHold(self, "Descend")
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

local function newButton(parent: Instance, name: string, ui: any, color: Color3, radius: number): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Active = true -- 카메라 드래그로 입력이 새지 않게
	button.Font = FONT_BOLD
	button.Text = ""
	button.TextSize = numberOf(ui, "TouchTextSize")
	button.TextColor3 = colorOf(ui, "TextColor")
	button.TextScaled = false
	button.BackgroundColor3 = color
	button.BackgroundTransparency = numberOf(ui, "TouchButtonTransparency")
	button.Visible = false
	addCorner(button, radius)
	button.Parent = parent
	return button
end

local function newPill(parent: Instance, name: string, ui: any, textSize: number, radius: number): TextLabel
	local pill = Instance.new("TextLabel")
	pill.Name = name
	pill.BorderSizePixel = 0
	pill.Active = false
	pill.Font = FONT_BOLD
	pill.Text = ""
	pill.TextSize = textSize
	pill.TextColor3 = colorOf(ui, "TextColor")
	pill.TextWrapped = true
	pill.BackgroundColor3 = colorOf(ui, "PanelColor")
	pill.BackgroundTransparency = numberOf(ui, "PanelTransparency")
	pill.Visible = false
	addCorner(pill, radius)
	pill.Parent = parent
	return pill
end

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function FlightHudView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.FlightHud else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	assert(type(ui) == "table", "FlightHudView: Config.Ui.FlightHud 가 없다")
	assert(type(platform) == "table", "FlightHudView: Config.Platform 이 없다")

	local janitor = Janitor.new()
	local radius = numberOf(ui, "CornerRadius")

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

	local toggle = newButton(hud, "ToggleButton", ui, colorOf(ui, "TouchToggleColor"), radius)
	local ascend = newButton(hud, "AscendButton", ui, colorOf(ui, "TouchButtonColor"), radius)
	local descend = newButton(hud, "DescendButton", ui, colorOf(ui, "TouchButtonColor"), radius)
	local status = newPill(hud, "Status", ui, numberOf(ui, "StatusTextSize"), radius)
	local hint = newPill(hud, "Hint", ui, numberOf(ui, "HintTextSize"), radius)

	local self: View = setmetatable({
		TogglePressed = Signal.new(),
		AscendPressed = Signal.new(),
		AscendReleased = Signal.new(),
		DescendPressed = Signal.new(),
		DescendReleased = Signal.new(),
		_janitor = janitor,
		_ui = ui,
		_uiAll = uiAll,
		_platform = platform,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_toggle = toggle,
		_ascend = ascend,
		_descend = descend,
		_status = status,
		_hint = hint,
		_viewport = nil,
		_isTouch = false,
		_avoid = nil,
		_layout = nil,
		_statusSlotShown = false,
		_holds = {},
		_destroyed = false,
	}, FlightHudView)

	for _, signal in
		{
			self.TogglePressed,
			self.AscendPressed,
			self.AscendReleased,
			self.DescendPressed,
			self.DescendReleased,
		}
	do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end

	-- 전환 버튼: 눌렀다 뗀 한 번(Activated)
	janitor:Add(toggle.Activated:Connect(function()
		if not self._destroyed then
			self.TogglePressed:Fire()
		end
	end))

	-- 상승·하강 버튼: 누르는 동안 유지. 버튼의 입력 이벤트로 시작하고, 같은 입력이 어디서 끝나든(손가락이 버튼 밖으로 나가도) 끝낸다.
	local ascendBegan = eventOf(ascend, "InputBegan")
	if ascendBegan ~= nil then
		janitor:Add(ascendBegan:Connect(function(input: InputObject)
			FlightHudView.HoldInputBegan(self, "Ascend", input)
		end))
	end
	local descendBegan = eventOf(descend, "InputBegan")
	if descendBegan ~= nil then
		janitor:Add(descendBegan:Connect(function(input: InputObject)
			FlightHudView.HoldInputBegan(self, "Descend", input)
		end))
	end
	janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		FlightHudView.HoldInputEnded(self, input)
	end))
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

-- 상승/하강 버튼 위에서 포인터 입력(터치·마우스 왼쪽)이 시작됐다. 그 버튼을 이미 누르고 있으면 무시(다른 손가락).
function FlightHudView.HoldInputBegan(self: View, name: HoldName, input: InputObject)
	if self._destroyed or self._holds[name] ~= nil or not self._isTouch or not isPointerInput(input) then
		return
	end
	self._holds[name] = input
	if name == "Ascend" then
		self.AscendPressed:Fire()
	else
		self.DescendPressed:Fire()
	end
end

-- 포인터 입력이 끝났다. 버튼을 누르게 한 바로 그 입력(또는 마우스 왼쪽 버튼)일 때만 해당 버튼의 Released.
function FlightHudView.HoldInputEnded(self: View, input: InputObject)
	if self._destroyed then
		return
	end
	for _, name in { "Ascend", "Descend" } :: { HoldName } do
		local held = self._holds[name]
		if
			held ~= nil
			and (
				input == held
				or (
					input.UserInputType == Enum.UserInputType.MouseButton1
					and held.UserInputType == input.UserInputType
				)
			)
		then
			releaseHold(self, name)
		end
	end
end

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). avoid = 겹치지 않을 다른 HUD 영역(UIScale 적용 전 px, nil = View 가 5a HUD 들의 자리를 모아서 계산).
function FlightHudView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean, avoid: { Rect }?)
	if self._destroyed then
		return
	end
	self._viewport = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	self._avoid = avoid
	applyScale(self)
	relayout(self)
	if not isTouch then
		releaseAllHolds(self)
	end
end

-- FlightHudState.compute 의 결과를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function FlightHudView.Render(self: View, vm: FlightHudState.ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	setVisible(self._hud, vm.Visible)
	if not vm.Visible then
		releaseAllHolds(self) -- 숨는 순간 눌려 있던 상승·하강은 끝낸다
		return
	end
	local ui = self._ui

	-- 터치 버튼은 SetLayout 의 터치 여부와 ViewModel 이 모두 켜져 있을 때만(전환 쿨다운 중에는 더 흐리게)
	setText(self._toggle, vm.ToggleText)
	setVisible(self._toggle, vm.TouchToggleVisible and self._isTouch)
	setTransparency(
		self._toggle,
		if vm.ToggleEnabled
			then numberOf(ui, "TouchButtonTransparency")
			else numberOf(ui, "TouchButtonDisabledTransparency")
	)
	local upDownVisible = vm.UpDownVisible and self._isTouch
	setText(self._ascend, vm.AscendText)
	setText(self._descend, vm.DescendText)
	setVisible(self._ascend, upDownVisible)
	setVisible(self._descend, upDownVisible)
	if not upDownVisible then
		releaseAllHolds(self)
	end

	-- 상태 알약(비행 중)과 PC 키 안내. 안내 알약 자리는 상태 알약이 보이는지에 따라 달라진다.
	setText(self._status, vm.StatusText)
	setVisible(self._status, vm.StatusVisible)
	setText(self._hint, vm.HintText)
	setVisible(self._hint, vm.HintVisible)
	if self._statusSlotShown ~= vm.StatusVisible then
		self._statusSlotShown = vm.StatusVisible
		relayout(self)
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function FlightHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	table.clear(self._holds)
	self._janitor:Cleanup()
end

return FlightHudView
