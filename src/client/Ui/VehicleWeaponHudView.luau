--!strict
-- [Roblox · 클라이언트] 차량 무기 HUD(View, 6b단계). ScreenGui 를 코드로 만들고(에셋 불필요) VehicleWeaponHudState.HudViewModel 대로 조준선·재장전 막대·무기 이름/탄약/상태 패널·포탑 한계 문구·PC 안내·터치 발사/재장전 버튼을 그린다.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/VehicleWeaponHudState.compute 가, 어디에 둘지는 VehicleWeaponHudState.layout 이, 언제 갱신할지·입력을 어떻게 해석할지는 VehicleWeaponController 가 정한다.
-- 이 View 는 (1) 화면 구성 (2) 배율·배치 적용(점프·스틱·6a 운전 HUD 와 겹치지 않게 다른 HUD 자리 모으기) (3) 버튼 신호만 맡는다. 계약: docs/stages/stage-6b.md §3.7, 결정 D-151.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "VehicleWeaponHud"  (ResetOnSpawn=false, ScreenInsets=DeviceSafeInsets, DisplayOrder = Config.Ui.VehicleWeaponHud.DisplayOrder)
--     UIScale               Config.Platform.Mobile/Pc.UiScale
--     Hud                   화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 운전자가 아니면(vm.Visible = false) 통째로 숨긴다
--       Crosshair           가운데 정사각형(Top·Bottom·Left·Right 네 팔, 벌어짐 = vm.CrosshairGap, 포탑 한계에서 잘리면 한계 색)
--       ReloadBar           조준선 아래 막대(Fill = 진행률). 재장전 중에만 보인다
--       LimitLabel          조준선 옆 '포탑 한계' 문구(조준이 한계에서 잘렸을 때만)
--       Ammo                무기 이름(Name)·탄약(Count)·상태 문구(Status: 재장전 중·탄약 없음) 패널
--       Hint                PC 안내 알약(탄약 패널 위, 터치에서는 숨김)
--       FireButton·ReloadButton   터치 버튼(터치에서만, ≥ 100px. Active=true, 발사는 누르고 있는 동안 FirePressed → FireReleased)
-- ScreenInsets = DeviceSafeInsets 인 이유와 Hud 틀을 두는 이유는 CombatHudView 와 같다(조준선은 화면 정중앙·UIScale 이 위치까지 곱하는지 문서에 없다).
--   그래서 layout 에 넘기는 화면 크기는 "실제 화면 크기 / 배율"(UIScale 적용 전 px)이다.
-- 공개 신호(Util/Signal): FirePressed · FireReleased · ReloadPressed
-- 공개 함수: VehicleWeaponHudView.new({ Parent, Config }) → View / View:Render(vm) / View:SetLayout(screen, isTouch, avoid?) / View:GetScale() / View:Destroy()
--   avoid = 다른 HUD 영역(UIScale 적용 전 px). nil 이면 View 가 직접 모은다(왼쪽 가운데 포인트·상점·클랜, 위쪽 가운데 진영 변경·카운트다운, '차량 소환' 열기 버튼, 그리고 6a 운전 HUD 의 Status·Exit).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local HudLayout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local CombatUiState = require(Shared:WaitForChild("Logic"):WaitForChild("CombatUiState"))
local AircraftHudState = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftHudState"))
local ShipHudState = require(Shared:WaitForChild("Logic"):WaitForChild("ShipHudState"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local SpawnChoiceUiState = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnChoiceUiState"))
local BuildUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BuildUiState"))
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local VehicleWeaponHudState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeaponHudState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local AimPointer = require(Shared:WaitForChild("Util"):WaitForChild("AimPointer"))

type Rect = VehicleWeaponHudState.Rect

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.VehicleWeaponHud · Ui(점프·스틱·다른 HUD 영역) · Platform · Strings.VehicleWeapon 을 읽는다
}

export type ScreenSize = { w: number, h: number }

type ViewFields = {
	FirePressed: Signal.Signal,
	FireReleased: Signal.Signal,
	ReloadPressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_ui: any, -- Config.Ui.VehicleWeaponHud
	_hudCtx: any, -- HudLayout.contextFor(Config, 모듈 표). 12단계
	_uiAll: any, -- Config.Ui 전체
	_platform: any, -- Config.Platform
	_desktop: any,
	_scoped: boolean,
	_normalGap: number,
	_colors: { [string]: Color3 }, -- Config 색(키 → Color3) 캐시
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_crosshair: Frame,
	_bombMarker: Frame,
	_bombCaption: TextLabel,
	_bombArrow: TextLabel,
	_bombImpactText: string,
	_bombBearingText: string,
	_arms: { [string]: Frame },
	_reloadBar: Frame,
	_reloadFill: Frame,
	_limitLabel: TextLabel,
	_ammo: Frame,
	_ammoName: TextLabel,
	_ammoCount: TextLabel,
	_ammoStatus: TextLabel,
	_hint: TextLabel,
	_fireButton: TextButton,
	_reloadButton: TextButton,
	_viewport: ScreenSize?, -- 실제 화면 크기(px). SetLayout 이 정한다. 아직 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_avoid: { Rect }?, -- SetLayout 이 받은 겹침 회피 영역(nil = 다른 HUD 자리를 모아서 계산)
	_layout: VehicleWeaponHudState.HudLayout?, -- 마지막으로 계산한 배치(UIScale 적용 전 px)
	_crosshairCenter: number,
	_gap: number, -- 지금 그려진 조준선 벌어짐(px)
	_limited: boolean, -- 지금 조준선이 한계 색인가
	_holdInput: InputObject?, -- 발사 버튼을 누르고 있는 입력(없으면 nil)
	_destroyed: boolean,
}

local VehicleWeaponHudView = {}
VehicleWeaponHudView.__index = VehicleWeaponHudView

export type View = typeof(setmetatable({} :: ViewFields, VehicleWeaponHudView))

local GUI_NAME = "VehicleWeaponHud"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

-- 탄약 패널 안쪽 구조 상수(위에서부터 이름·탄약·상태 줄이 패널 높이를 나누는 비율. 합 1)
local NAME_SCALE = 0.3
local COUNT_SCALE = 0.4
local STATUS_SCALE = 0.3

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.VehicleWeaponHud 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(
		type(value) == "number",
		"VehicleWeaponHudView: Config.Ui.VehicleWeaponHud." .. key .. " 는 숫자여야 한다"
	)
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"VehicleWeaponHudView: Config.Ui.VehicleWeaponHud." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 여부. 다른 View 와 같은 규칙)
local function isMobileNow(): boolean
	return UserInputService.TouchEnabled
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

local function newFrame(name: string, parent: Instance): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BorderSizePixel = 0
	frame.BackgroundTransparency = 1
	frame.Active = false
	frame.Parent = parent
	return frame
end

local function newLabel(name: string, parent: Instance, textColor: Color3, maxTextSize: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Active = false
	label.Font = FONT_BOLD
	label.TextColor3 = textColor
	label.TextScaled = true
	label.Text = ""
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxTextSize
	limit.Parent = label
	label.Parent = parent
	return label
end

local function addCorner(target: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = target
end

local function newButton(name: string, parent: Instance, ui: any, text: string, color: Color3): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Active = true -- 눌린 채 유지하는 입력을 이 버튼이 받는다(카메라 드래그로 새지 않는다)
	button.Font = FONT_BOLD
	button.Text = text
	button.TextColor3 = colorOf(ui, "TextColor")
	button.TextScaled = true
	button.BackgroundColor3 = color
	button.BackgroundTransparency = numberOf(ui, "TouchButtonTransparency")
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = numberOf(ui, "TouchTextSize")
	limit.Parent = button
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Visible = false
	button.Parent = parent
	return button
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

-- Config.Ui.VehicleWeaponHud 색을 한 번만 Color3 로 바꿔 둔다.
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

-- 조준선 네 팔을 벌어짐 gap 에 맞춰 놓는다(Crosshair 정사각형의 중심 기준).
local function placeArms(self: View, gap: number)
	local center = self._crosshairCenter
	local arm = if self._scoped then self._desktop.ScopeArm else numberOf(self._ui, "CrosshairArm")
	local thick = numberOf(self._ui, "CrosshairThickness")
	local function place(name: string, x: number, y: number, w: number, h: number)
		local frame = self._arms[name]
		local position = UDim2.fromOffset(x, y)
		local size = UDim2.fromOffset(w, h)
		if frame.Position ~= position then
			frame.Position = position
		end
		if frame.Size ~= size then
			frame.Size = size
		end
	end
	place("Top", center - thick / 2, center - gap - arm, thick, arm)
	place("Bottom", center - thick / 2, center + gap, thick, arm)
	place("Left", center - gap - arm, center - thick / 2, arm, thick)
	place("Right", center + gap, center - thick / 2, arm, thick)
	self._gap = gap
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
	-- 12단계: 기본 배치는 HudLayout.vehicleStack(장면 점검과 같은 계산: 고정 HUD + 운전 HUD 의 Status·Exit 를 피한다). SetLayout 이 avoid 를 주면 그것을 쓴다(PC 배치는 avoid 를 쓰지 않는다).
	local avoid = self._avoid
	local layout
	if avoid ~= nil or not self._isTouch then
		layout = VehicleWeaponHudState.layout(self._uiAll, screen, self._isTouch, if self._isTouch then avoid else nil)
	else
		layout = HudLayout.vehicleStack(self._hudCtx, screen, self._isTouch, scale).Weapon
	end
	self._layout = layout

	setRect(self._crosshair, layout.Crosshair)
	self._crosshairCenter = layout.Crosshair.w / 2
	placeArms(self, self._gap)
	setRect(self._reloadBar, layout.ReloadBar)
	setRect(self._limitLabel, layout.LimitLabel)
	setRect(self._ammo, layout.Ammo)
	setRect(self._hint, layout.Hint)
	if self._isTouch then
		setRect(self._fireButton, layout.Fire)
		setRect(self._reloadButton, layout.Reload)
	end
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
-- 발사 버튼 "누르고 있기"
----------------------------------------------------------------------

local function releaseHold(self: View)
	if self._holdInput == nil then
		return
	end
	self._holdInput = nil
	self.FireReleased:Fire()
end

-- 발사 버튼 위에서 포인터 입력(터치·마우스 왼쪽)이 시작됐다. 이미 누르고 있으면 무시(다른 손가락).
local function fireInputBegan(self: View, input: InputObject)
	if self._destroyed or self._holdInput ~= nil or not isPointerInput(input) then
		return
	end
	self._holdInput = input
	self.FirePressed:Fire()
end

-- 포인터 입력이 끝났다. 발사 버튼을 누르게 한 바로 그 입력(또는 마우스 왼쪽 버튼)일 때만 FireReleased.
local function fireInputEnded(self: View, input: InputObject)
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

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function VehicleWeaponHudView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.VehicleWeaponHud else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	local strings: any = if type(config) == "table" and type(config.Strings) == "table"
		then config.Strings.VehicleWeapon
		else nil
	assert(type(ui) == "table", "VehicleWeaponHudView: Config.Ui.VehicleWeaponHud 가 없다")
	assert(type(platform) == "table", "VehicleWeaponHudView: Config.Platform 이 없다")
	assert(
		type(strings) == "table" and type(strings.FireButton) == "string" and type(strings.ReloadButton) == "string",
		"VehicleWeaponHudView: Config.Strings.VehicleWeapon.FireButton·ReloadButton 이 없다"
	)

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
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets -- 조준선을 화면 정중앙에 둔다(머리말)
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = scaleFor(platform, isMobileNow())
	uiScale.Parent = gui

	local hud = newFrame("Hud", gui)
	hud.Size = UDim2.fromScale(1 / uiScale.Scale, 1 / uiScale.Scale)
	hud.Visible = false

	-- 조준선
	local crosshair = newFrame("Crosshair", hud)
	local crosshairColor = colorOf(ui, "CrosshairColor")
	local arms: { [string]: Frame } = {}
	for _, name in { "Top", "Bottom", "Left", "Right" } do
		local arm = newFrame(name, crosshair)
		arm.BackgroundColor3 = crosshairColor
		arm.BackgroundTransparency = 0
		arms[name] = arm
	end

	local bombMarker = newFrame("BombImpact", hud)
	local markerSize = numberOf(ui, "BombMarkerSize")
	local markerColor = colorOf(ui, "BombMarkerColor")
	bombMarker.Size = UDim2.fromOffset(markerSize, markerSize)
	bombMarker.AnchorPoint = Vector2.new(0.5, 0.5)
	bombMarker.Visible = false
	local markerCorner = Instance.new("UICorner")
	markerCorner.CornerRadius = UDim.new(0.5, 0)
	markerCorner.Parent = bombMarker
	local markerStroke = Instance.new("UIStroke")
	markerStroke.Color = markerColor
	markerStroke.Thickness = numberOf(ui, "BombMarkerStroke")
	markerStroke.Parent = bombMarker
	local label = Instance.new("TextLabel")
	label.Name = "Caption"
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.fromScale(0.5, 1)
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.BackgroundTransparency = 1
	label.Font = FONT_BOLD
	label.TextColor3 = markerColor
	label.TextStrokeTransparency = 0
	label.TextSize = numberOf(ui, "BombMarkerTextSize")
	label.Text = strings.BombImpact
	label.Parent = bombMarker
	local arrow = Instance.new("TextLabel")
	arrow.Name = "Direction"
	arrow.Size = UDim2.fromScale(1, 1)
	arrow.BackgroundTransparency = 1
	arrow.TextColor3 = markerColor
	arrow.TextStrokeTransparency = 0
	arrow.TextScaled = true
	arrow.Text = "▲"
	arrow.Visible = false
	arrow.Parent = bombMarker

	-- 재장전 막대
	local reloadBar = newFrame("ReloadBar", hud)
	reloadBar.BackgroundColor3 = panelColor
	reloadBar.BackgroundTransparency = panelTransparency
	reloadBar.Visible = false
	local reloadFill = newFrame("Fill", reloadBar)
	reloadFill.BackgroundColor3 = colorOf(ui, "ReloadBarColor")
	reloadFill.BackgroundTransparency = 0
	reloadFill.Size = UDim2.fromScale(0, 1)

	-- 포탑 한계 문구
	local limitLabel = newLabel("LimitLabel", hud, colorOf(ui, "CrosshairLimitColor"), numberOf(ui, "SubTextSize"))
	limitLabel.Visible = false

	-- 무기 이름·탄약·상태 패널
	local ammo = newFrame("Ammo", hud)
	ammo.BackgroundColor3 = panelColor
	ammo.BackgroundTransparency = panelTransparency
	addCorner(ammo, cornerRadius)
	local ammoName = newLabel("Name", ammo, textColor, numberOf(ui, "NameTextSize"))
	ammoName.Position = UDim2.fromScale(0, 0)
	ammoName.Size = UDim2.fromScale(1, NAME_SCALE)
	local ammoCount = newLabel("Count", ammo, textColor, numberOf(ui, "AmmoTextSize"))
	ammoCount.Position = UDim2.fromScale(0, NAME_SCALE)
	ammoCount.Size = UDim2.fromScale(1, COUNT_SCALE)
	local ammoStatus = newLabel("Status", ammo, textColor, numberOf(ui, "SubTextSize"))
	ammoStatus.Position = UDim2.fromScale(0, NAME_SCALE + COUNT_SCALE)
	ammoStatus.Size = UDim2.fromScale(1, STATUS_SCALE)

	-- PC 안내 알약
	local hint = newLabel("Hint", hud, textColor, numberOf(ui, "HintTextSize"))
	hint.BackgroundColor3 = panelColor
	hint.BackgroundTransparency = panelTransparency
	hint.Visible = false
	addCorner(hint, cornerRadius)

	-- 터치 버튼(터치에서만 보인다)
	local fireButton = newButton("FireButton", hud, ui, strings.FireButton, colorOf(ui, "TouchFireColor"))
	local reloadButton = newButton("ReloadButton", hud, ui, strings.ReloadButton, colorOf(ui, "TouchButtonColor"))

	local self: View = setmetatable({
		FirePressed = Signal.new(),
		FireReleased = Signal.new(),
		ReloadPressed = Signal.new(),
		_janitor = janitor,
		_ui = ui,
		_uiAll = uiAll,
		_hudCtx = HudLayout.contextFor(config, {
			MapLoadingState = MapLoadingState,
			CombatUiState = CombatUiState,
			MonsterSelectState = MonsterSelectState,
			VehicleUiState = VehicleUiState,
			VehicleWeaponHudState = VehicleWeaponHudState,
			AircraftHudState = AircraftHudState,
			ShipHudState = ShipHudState,
			SpawnChoiceUiState = SpawnChoiceUiState,
			BuildUiState = BuildUiState,
			RadioUiState = RadioUiState,
		}),
		_platform = platform,
		_desktop = config.DesktopControls,
		_scoped = false,
		_normalGap = numberOf(ui, "CrosshairGap"),
		_colors = {},
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_crosshair = crosshair,
		_bombMarker = bombMarker,
		_bombCaption = label,
		_bombArrow = arrow,
		_bombImpactText = strings.BombImpact,
		_bombBearingText = strings.BombBearing,
		_arms = arms,
		_reloadBar = reloadBar,
		_reloadFill = reloadFill,
		_limitLabel = limitLabel,
		_ammo = ammo,
		_ammoName = ammoName,
		_ammoCount = ammoCount,
		_ammoStatus = ammoStatus,
		_hint = hint,
		_fireButton = fireButton,
		_reloadButton = reloadButton,
		_viewport = nil,
		_isTouch = isMobileNow(),
		_avoid = nil,
		_layout = nil,
		_crosshairCenter = 0,
		_gap = numberOf(ui, "CrosshairGap"),
		_limited = false,
		_holdInput = nil,
		_destroyed = false,
	}, VehicleWeaponHudView)

	for _, signal in { self.FirePressed, self.FireReleased, self.ReloadPressed } do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end

	janitor:Add(reloadButton.Activated:Connect(function()
		if not self._destroyed then
			self.ReloadPressed:Fire()
		end
	end))
	-- 발사 버튼: 누르는 동안 연사. 버튼의 입력 이벤트로 시작하고, 같은 입력이 어디서 끝나든(손가락이 버튼 밖으로 나가도) 끝낸다.
	local began = eventOf(fireButton, "InputBegan")
	if began ~= nil then
		janitor:Add(began:Connect(function(input: InputObject)
			fireInputBegan(self, input)
		end))
	end
	janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		fireInputEnded(self, input)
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
function VehicleWeaponHudView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean, avoid: { Rect }?)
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

-- 지금 UIScale 배율(컨트롤러가 화면 크기를 UIScale 적용 전 px 로 바꿀 때 쓴다)
function VehicleWeaponHudView.GetScale(self: View): number
	return self._uiScale.Scale
end

-- VehicleWeaponHudState.compute 의 결과를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function VehicleWeaponHudView.UpdateAim(self: View)
	local camera = workspace.CurrentCamera
	local pointer = AimPointer.usesPointer(self._desktop, self._isTouch)
	local scoped = pointer and AimPointer.scoped()
	if camera and pointer then
		local point = AimPointer.position(camera, self._desktop, self._isTouch)
		local origin, scale = self._hud.AbsolutePosition, self._uiScale.Scale
		local x, y = (point.X - origin.X) / scale, (point.Y - origin.Y) / scale
		self._crosshair.Position = UDim2.fromOffset(x - self._crosshairCenter, y - self._crosshairCenter)
	end
	local gap = if scoped then self._desktop.ScopeGap else self._normalGap
	if gap ~= self._gap or scoped ~= self._scoped then
		self._scoped = scoped
		placeArms(self, gap)
	end
end

function VehicleWeaponHudView.ShowBombImpact(self: View, position: Vector3?, dropping: boolean)
	setVisible(self._crosshair, not dropping)
	local camera = workspace.CurrentCamera
	if camera ~= nil and position ~= nil then
		local screen, visible = camera:WorldToViewportPoint(position)
		local origin, scale = self._hud.AbsolutePosition, self._uiScale.Scale
		local point = (Vector2.new(screen.X, screen.Y) - origin) / scale
		if not visible then
			local center = self._hud.AbsoluteSize / scale * 0.5
			local offset = point - center
			if screen.Z <= 0 then
				local localPoint = camera.CFrame:PointToObjectSpace(position)
				offset = Vector2.new(localPoint.X, -localPoint.Y)
			end
			if offset.Magnitude == 0 then
				offset = Vector2.yAxis
			end
			local margin = numberOf(self._ui, "BombMarkerEdge")
			local xScale = if offset.X == 0 then math.huge else math.max(0, center.X - margin) / math.abs(offset.X)
			local yScale = if offset.Y == 0 then math.huge else math.max(0, center.Y - margin) / math.abs(offset.Y)
			point = center + offset * math.min(xScale, yScale)
			self._bombArrow.Rotation = math.deg(math.atan2(offset.X, -offset.Y))
		end
		setVisible(self._bombArrow, not visible)
		setText(self._bombCaption, if visible then self._bombImpactText else self._bombBearingText)
		self._bombMarker.Position = UDim2.fromOffset(point.X, point.Y)
		setVisible(self._bombMarker, true)
		return
	end
	setVisible(self._bombMarker, false)
end

function VehicleWeaponHudView.Render(self: View, vm: VehicleWeaponHudState.HudViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	setVisible(self._hud, vm.Visible)
	if not vm.Visible then
		releaseHold(self) -- 숨는 순간 눌려 있던 발사는 끝낸다
		return
	end
	local ui = self._ui

	-- 조준선(벌어짐·한계 색)
	self._normalGap = vm.CrosshairGap
	self:UpdateAim()
	if vm.CrosshairLimited ~= self._limited then
		self._limited = vm.CrosshairLimited
		local color = cachedColor(self, if vm.CrosshairLimited then "CrosshairLimitColor" else "CrosshairColor")
		for _, arm in self._arms do
			setColor(arm, color)
		end
	end

	-- 한계 문구
	setVisible(self._limitLabel, vm.LimitText ~= "")
	setText(self._limitLabel, vm.LimitText)

	-- 탄약 패널
	setText(self._ammoName, vm.NameText)
	setText(self._ammoCount, vm.AmmoText)
	setTextColor(self._ammoCount, cachedColor(self, if vm.AmmoLow then "LowAmmoColor" else "TextColor"))
	setText(self._ammoStatus, vm.StatusText)

	-- 재장전 막대
	setVisible(self._reloadBar, vm.Reloading)
	if vm.Reloading then
		local size = UDim2.fromScale(vm.ReloadFraction, 1)
		if self._reloadFill.Size ~= size then
			self._reloadFill.Size = size
		end
	end

	-- PC 안내
	setText(self._hint, vm.HintText)
	setVisible(self._hint, vm.HintVisible)

	-- 터치 버튼(사용할 수 없을 때는 더 흐리게)
	setVisible(self._fireButton, vm.TouchVisible)
	setVisible(self._reloadButton, vm.TouchVisible)
	local enabled = numberOf(ui, "TouchButtonTransparency")
	local disabled = numberOf(ui, "TouchButtonDisabledTransparency")
	setTransparency(self._fireButton, if vm.FireEnabled then enabled else disabled)
	setTransparency(self._reloadButton, if vm.ReloadEnabled then enabled else disabled)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function VehicleWeaponHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._holdInput = nil
	self._janitor:Cleanup()
end

return VehicleWeaponHudView
