--!strict
-- [Roblox · 클라이언트] 항공 HUD(View, 6c단계). ScreenGui 를 코드로 만들고(에셋 불필요) AircraftHudState.ViewModel 대로 고도·대기 속도 알약, 지상/비행 중·고도 한계 알약, PC 조종 안내 알약,
-- 터치 기수 올림(상승)·기수 내림(하강)·무기 전환 버튼을 그린다. 계약: docs/stages/stage-6c.md §3.4·§3.8, 결정 D-167.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/AircraftHudState.compute 가, 어디에 둘지는 AircraftHudState.layout 이, 언제 갱신할지·눌림을 어디에 전하는지는 AircraftController 가 정한다.
-- 이 View 는 (1) 화면 구성 (2) 배율·배치 적용(점프·스틱 영역과 6a 운전 HUD·6b 무기 HUD·다른 HUD 자리 모으기) (3) 버튼 신호만 맡는다.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "AircraftHud"  (ResetOnSpawn=false, ScreenInsets=None, DisplayOrder = Config.Ui.AircraftHud.DisplayOrder)
--     UIScale               Config.Platform.Mobile/Pc.UiScale
--     Hud                   화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 항공기 운전석이 아니면(vm.Visible = false) 통째로 숨긴다
--       Status              고도·대기 속도 알약
--       State               '지상/비행 중' 알약(고도 한계 경고 중에는 경고 문구·경고 색)
--       Hint                PC 조종 안내 알약(터치에서는 숨김)
--       UpButton·DownButton·SwitchButton   터치 버튼(터치에서만, ≥ 100px. Active=true). 상승·하강은 누르고 있는 동안 UpPressed → UpReleased(DownPressed → DownReleased), 전환은 SwitchPressed
-- ScreenInsets = None 인 이유와 Hud 틀을 두는 이유는 VehicleHudView 와 같다(점프·스틱 추정 영역·다른 HUD 와 같은 좌표계, UIScale 이 위치까지 곱하는지 문서에 없다).
--   그래서 layout 에 넘기는 화면 크기는 "실제 화면 크기 / 배율"(UIScale 적용 전 px)이다.
-- 공개 신호(Util/Signal): UpPressed · UpReleased · DownPressed · DownReleased · SwitchPressed
-- 공개 함수: AircraftHudView.new({ Parent, Config }) → View / View:Render(vm) / View:SetLayout(screen, isTouch, avoid?) / View:GetLayout() / View:GetScale() / View:Destroy()
--   avoid = 겹치지 않을 다른 HUD 영역(UIScale 적용 전 px). nil 이면 View 가 직접 모은다: 왼쪽 가운데 포인트·상점·클랜, 위쪽 가운데 진영 변경·카운트다운, '차량 소환' 열기 버튼(MapLoadingState.otherHudRects·
--   VehicleUiState.openButtonRect), 6a 운전 HUD 의 Status·Exit(VehicleUiState.hudLayout), 6b 무기 HUD 의 결과 영역(VehicleWeaponHudState.layout — 6b View 가 쓰는 avoid 와 같은 목록으로 부른다).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AircraftHudState = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftHudState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local VehicleWeaponHudState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeaponHudState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type Rect = AircraftHudState.Rect

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.AircraftHud · Ui(점프·스틱·다른 HUD 영역) · Platform 을 읽는다
}

export type ScreenSize = { w: number, h: number }

type ViewFields = {
	UpPressed: Signal.Signal,
	UpReleased: Signal.Signal,
	DownPressed: Signal.Signal,
	DownReleased: Signal.Signal,
	SwitchPressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_ui: any, -- Config.Ui.AircraftHud
	_uiAll: any, -- Config.Ui 전체(점프·스틱 영역·다른 HUD 자리를 구한다)
	_platform: any, -- Config.Platform
	_colors: { [string]: Color3 }, -- Config 색(키 → Color3) 캐시
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_status: TextLabel,
	_state: TextLabel,
	_hint: TextLabel,
	_up: TextButton,
	_down: TextButton,
	_switch: TextButton,
	_viewport: ScreenSize?, -- 실제 화면 크기(px). SetLayout 이 정한다. 아직 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_avoid: { Rect }?, -- SetLayout 이 받은 겹침 회피 영역(nil = 다른 HUD 자리를 모아서 계산)
	_layout: AircraftHudState.Layout?, -- 마지막으로 계산한 배치(UIScale 적용 전 px)
	_holdUp: InputObject?, -- 상승 버튼을 누르고 있는 입력
	_holdDown: InputObject?,
	_destroyed: boolean,
}

local AircraftHudView = {}
AircraftHudView.__index = AircraftHudView

export type View = typeof(setmetatable({} :: ViewFields, AircraftHudView))

local GUI_NAME = "AircraftHud"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.AircraftHud 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "AircraftHudView: Config.Ui.AircraftHud." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"AircraftHudView: Config.Ui.AircraftHud." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 + 키보드·마우스를 둘 다 갖춘 PC 형태가 아님. 다른 View 와 같은 규칙)
local function isMobileNow(): boolean
	return UserInputService.TouchEnabled and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
end

-- 모바일 여부에 따른 UI 배율. 값이 이상하면 1(배율 없음).
local function scaleFor(platform: any, mobile: boolean): number
	local entry = if mobile then platform.Mobile else platform.Pc
	local scale = if type(entry) == "table" then entry.UiScale else nil
	if type(scale) == "number" and scale > 0 then
		return scale
	end
	return 1
end

-- 점프·이동 스틱 영역 추정 크기(Config.Ui.Combat.JumpReserve·ThumbstickReserve = { 너비, 높이 }). 없으면 { 0, 0 }.
local function reservesOf(uiAll: any): AircraftHudState.Reserves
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

-- 가급적 피할 다른 HUD 의 자리. 6b 무기 View 가 쓰는 목록(왼쪽 가운데 포인트·상점·클랜, 위쪽 가운데 진영 변경·카운트다운, '차량 소환' 열기 버튼, 6a 운전 HUD 의 Status·Exit)에
-- 6b 무기 HUD 의 결과 영역(조준선·탄약 패널·안내·재장전 막대·한계 문구, 터치는 발사·재장전 버튼)을 더한다. 가운데 진영 선택 패널은 운전 중 열릴 일이 없어 뺀다.
-- Config.Ui 에 해당 구역이 없으면(시험용 가짜 설정) 있는 것만 모은다. UIScale 적용 전 px 기준.
local function collectAvoid(uiAll: any, screen: ScreenSize, isTouch: boolean): { Rect }
	local list: { Rect } = {}
	if type(uiAll) ~= "table" or not hasHudSections(uiAll) then
		return list
	end
	for name, rect in MapLoadingState.otherHudRects(uiAll, screen, 1) do -- 진영 수는 FactionPanel(안 쓴다)에만 영향
		if name ~= "FactionPanel" then
			table.insert(list, rect)
		end
	end
	if type(uiAll.MonsterSelect) == "table" and type(uiAll.VehicleSummon) == "table" then
		table.insert(list, VehicleUiState.openButtonRect(uiAll, screen))
	end
	if type(uiAll.VehicleHud) == "table" then
		local hud = VehicleUiState.hudLayout(uiAll, screen, reservesOf(uiAll), list)
		table.insert(list, hud.Status)
		table.insert(list, hud.Exit)
	end
	if type(uiAll.VehicleWeaponHud) == "table" then
		-- 6b View 는 터치에서만 avoid 를 쓴다(PC 배치는 avoid 를 쓰지 않는다): 같은 인자로 불러 같은 자리를 얻는다
		local weapon = VehicleWeaponHudState.layout(uiAll, screen, isTouch, if isTouch then table.clone(list) else nil)
		for _, rect in { weapon.Ammo, weapon.Hint, weapon.ReloadBar, weapon.Crosshair, weapon.LimitLabel } do
			table.insert(list, rect)
		end
		if isTouch then
			table.insert(list, weapon.Fire)
			table.insert(list, weapon.Reload)
		end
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

local function setTextColor(target: TextLabel | TextButton, color: Color3)
	if target.TextColor3 ~= color then
		target.TextColor3 = color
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

local function cachedColor(self: View, key: string): Color3
	local color = self._colors[key]
	if color == nil then
		color = colorOf(self._ui, key)
		self._colors[key] = color
	end
	return color
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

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
	local layout = AircraftHudState.layout(self._uiAll, screen, self._isTouch, reservesOf(self._uiAll), avoid)
	self._layout = layout
	setRect(self._status, layout.Status)
	setRect(self._state, layout.State)
	setRect(self._hint, layout.Hint)
	setRect(self._up, layout.Up)
	setRect(self._down, layout.Down)
	setRect(self._switch, layout.Switch)
end

-- 플랫폼 배율을 다시 평가한다(블루투스 키보드 연결 등으로 바뀔 수 있다). isTouch 는 호출한 쪽이 정한 모바일 판정.
local function applyScale(self: View)
	local scale = scaleFor(self._platform, self._isTouch)
	if self._uiScale.Scale ~= scale then
		self._uiScale.Scale = scale
		relayout(self)
	end
end

----------------------------------------------------------------------
-- 상승·하강 버튼 "누르고 있기"
----------------------------------------------------------------------

local function releaseUp(self: View)
	if self._holdUp ~= nil then
		self._holdUp = nil
		self.UpReleased:Fire()
	end
end

local function releaseDown(self: View)
	if self._holdDown ~= nil then
		self._holdDown = nil
		self.DownReleased:Fire()
	end
end

local function releaseHolds(self: View)
	releaseUp(self)
	releaseDown(self)
end

-- 버튼 위에서 포인터 입력(터치·마우스 왼쪽)이 시작됐다. 이미 누르고 있으면 무시(다른 손가락).
local function upInputBegan(self: View, input: InputObject)
	if self._destroyed or self._holdUp ~= nil or not isPointerInput(input) then
		return
	end
	self._holdUp = input
	self.UpPressed:Fire()
end

local function downInputBegan(self: View, input: InputObject)
	if self._destroyed or self._holdDown ~= nil or not isPointerInput(input) then
		return
	end
	self._holdDown = input
	self.DownPressed:Fire()
end

-- 같은 입력(또는 마우스 왼쪽 뗌)인가
local function sameInput(input: InputObject, held: InputObject): boolean
	return input == held
		or (input.UserInputType == Enum.UserInputType.MouseButton1 and held.UserInputType == input.UserInputType)
end

-- 포인터 입력이 끝났다. 버튼을 누르게 한 바로 그 입력일 때만 Released.
local function inputEnded(self: View, input: InputObject)
	if self._destroyed then
		return
	end
	local up, down = self._holdUp, self._holdDown
	if up ~= nil and sameInput(input, up) then
		releaseUp(self)
	end
	if down ~= nil and sameInput(input, down) then
		releaseDown(self)
	end
end

----------------------------------------------------------------------
-- 만들기 도우미
----------------------------------------------------------------------

local function newPill(name: string, ui: any, textSize: number, parent: Instance): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BorderSizePixel = 0
	label.Active = false
	label.Font = FONT_BOLD
	label.Text = ""
	label.TextSize = textSize
	label.TextWrapped = true
	label.TextColor3 = colorOf(ui, "TextColor")
	label.BackgroundColor3 = colorOf(ui, "PanelColor")
	label.BackgroundTransparency = numberOf(ui, "PanelTransparency")
	addCorner(label, numberOf(ui, "CornerRadius"))
	label.Parent = parent
	return label
end

-- 터치 버튼(Active: 누른 채 유지하는 입력을 이 버튼이 받는다 — 카메라 드래그로 새지 않는다)
local function newButton(name: string, ui: any, colorKey: string, parent: Instance): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Active = true
	button.Font = FONT_BOLD
	button.Text = ""
	button.TextSize = numberOf(ui, "TouchTextSize")
	button.TextWrapped = true
	button.TextColor3 = colorOf(ui, "TextColor")
	button.BackgroundColor3 = colorOf(ui, colorKey)
	button.BackgroundTransparency = numberOf(ui, "TouchButtonTransparency")
	button.Visible = false
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Parent = parent
	return button
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function AircraftHudView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.AircraftHud else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	assert(type(ui) == "table", "AircraftHudView: Config.Ui.AircraftHud 가 없다")
	assert(type(platform) == "table", "AircraftHudView: Config.Platform 이 없다")

	local janitor = Janitor.new()
	local mobile = isMobileNow()

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도 남아 있어야 한다
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = scaleFor(platform, mobile)
	uiScale.Parent = gui

	local hud = Instance.new("Frame")
	hud.Name = "Hud"
	hud.BackgroundTransparency = 1
	hud.BorderSizePixel = 0
	hud.Active = false
	hud.Size = UDim2.fromScale(1 / uiScale.Scale, 1 / uiScale.Scale)
	hud.Visible = false
	hud.Parent = gui

	local status = newPill("Status", ui, numberOf(ui, "StatusTextSize"), hud)
	local stateLabel = newPill("State", ui, numberOf(ui, "StateTextSize"), hud)
	local hint = newPill("Hint", ui, numberOf(ui, "HintTextSize"), hud)
	hint.Visible = false
	local up = newButton("UpButton", ui, "TouchButtonColor", hud)
	local down = newButton("DownButton", ui, "TouchButtonColor", hud)
	local switch = newButton("SwitchButton", ui, "TouchSwitchColor", hud)

	local self: View = setmetatable({
		UpPressed = Signal.new(),
		UpReleased = Signal.new(),
		DownPressed = Signal.new(),
		DownReleased = Signal.new(),
		SwitchPressed = Signal.new(),
		_janitor = janitor,
		_ui = ui,
		_uiAll = uiAll,
		_platform = platform,
		_colors = {},
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_status = status,
		_state = stateLabel,
		_hint = hint,
		_up = up,
		_down = down,
		_switch = switch,
		_viewport = nil,
		_isTouch = mobile,
		_avoid = nil,
		_layout = nil,
		_holdUp = nil,
		_holdDown = nil,
		_destroyed = false,
	}, AircraftHudView)

	for _, signal in { self.UpPressed, self.UpReleased, self.DownPressed, self.DownReleased, self.SwitchPressed } do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end

	-- 무기 전환 버튼: 눌렀다 뗀 한 번(Activated)
	janitor:Add(switch.Activated:Connect(function()
		if not self._destroyed then
			self.SwitchPressed:Fire()
		end
	end))
	-- 상승·하강 버튼: 누르는 동안 유지. 버튼의 입력 이벤트로 시작하고, 같은 입력이 어디서 끝나든(손가락이 버튼 밖으로 나가도) 끝낸다.
	local upBegan = eventOf(up, "InputBegan")
	if upBegan ~= nil then
		janitor:Add(upBegan:Connect(function(input: InputObject)
			upInputBegan(self, input)
		end))
	end
	local downBegan = eventOf(down, "InputBegan")
	if downBegan ~= nil then
		janitor:Add(downBegan:Connect(function(input: InputObject)
			downInputBegan(self, input)
		end))
	end
	janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		inputEnded(self, input)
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

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). 배율을 나눈 "UIScale 적용 전 px" 로 배치한다.
-- avoid = 겹치지 않을 다른 HUD 영역(UIScale 적용 전 px, nil = View 가 다른 HUD 들의 자리를 모아서 계산).
function AircraftHudView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean, avoid: { Rect }?)
	if self._destroyed then
		return
	end
	self._viewport = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	self._avoid = avoid
	applyScale(self)
	relayout(self)
	if not isTouch then
		releaseHolds(self) -- 터치 버튼이 사라진 자리에 눌림이 남지 않게
	end
end

-- 마지막으로 계산한 배치(UIScale 적용 전 px). 아직 화면 크기를 모르면 nil.
function AircraftHudView.GetLayout(self: View): AircraftHudState.Layout?
	return self._layout
end

-- 지금 UIScale 배율
function AircraftHudView.GetScale(self: View): number
	return self._uiScale.Scale
end

-- AircraftHudState.compute 의 결과를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function AircraftHudView.Render(self: View, vm: AircraftHudState.ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	setVisible(self._hud, vm.Visible)
	if not vm.Visible then
		releaseHolds(self) -- 숨는 순간 눌려 있던 상승·하강은 끝낸다
		return
	end
	setText(self._status, vm.StatusText)
	if vm.CeilingWarn then
		setText(self._state, vm.CeilingText)
		setTextColor(self._state, cachedColor(self, "WarnColor"))
	else
		setText(self._state, vm.StateText)
		setTextColor(self._state, cachedColor(self, "TextColor"))
	end
	setText(self._hint, vm.HintText)
	setVisible(self._hint, vm.HintVisible)
	setText(self._up, vm.UpText)
	setText(self._down, vm.DownText)
	setText(self._switch, vm.SwitchText)
	setVisible(self._up, vm.UpDownVisible)
	setVisible(self._down, vm.UpDownVisible)
	setVisible(self._switch, vm.SwitchVisible)
	if not vm.UpDownVisible then
		releaseHolds(self)
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function AircraftHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._holdUp, self._holdDown = nil, nil
	self._janitor:Cleanup()
end

return AircraftHudView
