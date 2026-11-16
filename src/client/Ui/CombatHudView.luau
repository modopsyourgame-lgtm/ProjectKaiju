--!strict
-- [Roblox · 클라이언트] 전투 HUD(View). ScreenGui 를 코드로 만들고(에셋 불필요) 조준선·히트 마커·탄약 패널·슬롯 바·재장전 막대·(모바일) 터치 버튼을 그린다.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/CombatUiState.compute 가, 어디에 둘지(Rect)는 CombatUiState.hudLayout/touchLayout 이,
-- 언제 갱신할지·입력을 어떻게 해석할지는 CombatController 가 정한다. 이 View 는 (1) 화면 구성 (2) 배율·배치 적용 (3) 버튼 신호만 맡는다. 계약: docs/stages/stage-4.md §3.9.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "Combat"  (ResetOnSpawn=false, ScreenInsets=DeviceSafeInsets, DisplayOrder = Config.Ui.Combat.DisplayOrder)
--     UIScale           Config.Platform.Mobile/Pc.UiScale
--     Hud               화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 살아 있지 않으면 통째로 숨긴다
--       Crosshair       가운데 정사각형(Arms: Top·Bottom·Left·Right 네 팔, 벌어짐 = ViewModel.CrosshairGap)
--       HitMarker       조준선 위 X 모양(A·B 두 막대, 종류별 색, 투명도 = 남은 수명)
--       ReloadBar       조준선 아래 막대(Fill = 진행률) + Hint(안내 문구)
--       Ammo            탄약 패널(Name = 무기 이름, Count = "탄창 / 예비")
--       SlotBar         슬롯 줄(Slot1.. 버튼, 탭하면 그 슬롯 장착)
--       FireButton·ReloadButton·SwitchButton   터치 버튼(모바일만. Active=true, 발사는 누르고 있는 동안 FirePressed → FireReleased)
--
-- ScreenInsets = DeviceSafeInsets 인 이유: 조준선이 화면 정중앙(Camera.ViewportSize / 2, 조준 레이가 지나는 점)에 있어야 한다. 안전 영역으로 줄이면 가운데가 어긋난다.
--   (노치·홈 바 여백은 CombatUiState 의 배치 여백이 흡수한다. 모바일 최종 배치는 12단계.)
-- Hud 틀을 두는 이유(PointsHudView 선례): UIScale 이 ScreenGui 직속 요소의 위치까지 곱하는지 문서에 없다. 1/배율 로 줄여서 화면과 같게 맞춘 틀 안에 두면 어느 해석에서도 맞는다.
--   그래서 CombatUiState 에 넘기는 화면 크기는 "실제 화면 크기 / 배율"(UIScale 적용 전 px)이다.
--
-- 공개 신호(Util/Signal): FirePressed · FireReleased · ReloadPressed · SwitchPressed · SlotPressed(index)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatUiState = require(Shared:WaitForChild("Logic"):WaitForChild("CombatUiState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local HudLayout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local SpawnChoiceUiState = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnChoiceUiState"))
local BuildUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BuildUiState"))
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local AimPointer = require(Shared:WaitForChild("Util"):WaitForChild("AimPointer"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.Combat · Strings.Combat · Platform 을 읽는다(터치 배치가 피할 다른 HUD 자리는 Ui 전체에서 계산한다)
}

export type ScreenSize = { w: number, h: number }

type SlotButton = TextButton

type ViewFields = {
	FirePressed: Signal.Signal,
	FireReleased: Signal.Signal,
	ReloadPressed: Signal.Signal,
	SwitchPressed: Signal.Signal,
	SlotPressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_ui: any, -- Config.Ui.Combat
	_uiAll: any, -- Config.Ui 전체(다른 단계 HUD 의 자리를 구한다. 없으면 nil)
	_hudCtx: any, -- HudLayout.contextFor(Config, 모듈 표). 12단계: 고정 HUD·전투 HUD 배치를 HudLayout 한 곳에서 계산한다
	_strings: any, -- Config.Strings.Combat
	_platform: any, -- Config.Platform
	_desktop: any,
	_scoped: boolean,
	_normalGap: number,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_crosshair: Frame,
	_hasWeapon: boolean,
	_arms: { [string]: Frame },
	_marker: Frame,
	_markerBars: { Frame },
	_reloadBar: Frame,
	_reloadFill: Frame,
	_hint: TextLabel,
	_ammo: Frame,
	_ammoName: TextLabel,
	_ammoCount: TextLabel,
	_slotBar: Frame,
	_slotButtons: { SlotButton },
	_colors: { [string]: Color3 }, -- Config 색(키 → Color3) 캐시: 프레임마다 새로 만들지 않는다
	_fireButton: TextButton,
	_reloadButton: TextButton,
	_switchButton: TextButton,
	_viewport: ScreenSize?, -- 실제 화면 크기(px). SetLayout 이 정한다. 아직 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_slotCount: number,
	_crosshairCenter: number, -- Crosshair 정사각형의 중심(= 한 변의 절반, px)
	_gap: number, -- 지금 그려진 조준선 벌어짐(px)
	_holdInput: InputObject?, -- 발사 버튼을 누르고 있는 입력(없으면 nil)
	_destroyed: boolean,
}

local CombatHudView = {}
CombatHudView.__index = CombatHudView

export type View = typeof(setmetatable({} :: ViewFields, CombatHudView))

local GUI_NAME = "Combat"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

-- 이름 칸과 탄약 칸이 패널 높이를 나누는 비율(구조 상수: 위 40%, 아래 60%)
local NAME_HEIGHT_SCALE = 0.4

-- X 모양 히트 마커의 두 막대 기울기(도). 기하 상수.
local MARKER_ANGLE = 45

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.Combat 에 있다. 코드에는 게임플레이 수치를 두지 않는다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "CombatHudView: Config.Ui.Combat." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"CombatHudView: Config.Ui.Combat." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"CombatHudView: Config.Ui.Combat." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

-- 모바일 판정(터치 가능 여부. CombatController.isMobile 과 같은 규칙)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
local function computeScale(platform: any): number
	local mobile = UserInputService.TouchEnabled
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

local function setRect(target: GuiObject, rect: CombatUiState.Rect)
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

-- 눌렀다 뗐을 때(탭) 신호를 내는 버튼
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

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- 조준선 네 팔을 벌어짐 gap 에 맞춰 놓는다(Crosshair 정사각형의 중심 기준).
local function placeArms(self: View, gap: number)
	local center = self._crosshairCenter
	local arm = if self._scoped then self._desktop.ScopeArm else numberOf(self._ui, "CrosshairArm")
	local thick = numberOf(self._ui, "CrosshairThickness")
	local arms = self._arms
	local function place(name: string, x: number, y: number, w: number, h: number)
		local frame = arms[name]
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

-- 현재 화면 크기·배율·터치 여부·슬롯 수로 모든 요소의 자리를 다시 정한다.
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
	local screen: CombatUiState.Screen = { w = width / scale, h = height / scale }
	local ui = self._ui
	-- 12단계: 터치는 고정 HUD(진영 변경·포인트·상점·클랜·설정·무전·열기 버튼들·위쪽 모서리 아이콘 줄)와 화면 가운데 조준선·재장전 막대를 피한다(HudLayout.combatRects — 장면 점검과 같은 계산)
	local layout, buttons = HudLayout.combatRects(self._hudCtx, screen, self._isTouch, scale, self._slotCount)

	setRect(self._crosshair, layout.Crosshair)
	self._crosshairCenter = layout.Crosshair.w / 2
	placeArms(self, self._gap)

	-- 히트 마커는 조준선 정사각형과 같은 중심
	local markerSize = numberOf(ui, "HitMarkerSize")
	local centerX = layout.Crosshair.x + layout.Crosshair.w / 2
	local centerY = layout.Crosshair.y + layout.Crosshair.h / 2
	setRect(
		self._marker,
		{ x = centerX - markerSize / 2, y = centerY - markerSize / 2, w = markerSize, h = markerSize }
	)

	setRect(self._reloadBar, layout.ReloadBar)
	local hintW = pairOf(ui, "AmmoPanelSize")
	local hintH = numberOf(ui, "NameTextSize")
	setRect(self._hint, {
		x = layout.ReloadBar.x + layout.ReloadBar.w / 2 - hintW / 2,
		y = layout.ReloadBar.y + layout.ReloadBar.h + numberOf(ui, "SlotGap"),
		w = hintW,
		h = hintH,
	})

	setRect(self._ammo, layout.Ammo)
	setRect(self._slotBar, layout.SlotBar)
	local slotW, slotH = pairOf(ui, "SlotButtonSize")
	local slotGap = numberOf(ui, "SlotGap")
	for index, button in self._slotButtons do
		setRect(button, { x = (index - 1) * (slotW + slotGap), y = 0, w = slotW, h = slotH })
	end

	setVisible(self._fireButton, self._isTouch)
	setVisible(self._reloadButton, self._isTouch)
	setVisible(self._switchButton, self._isTouch)
	if self._isTouch and buttons ~= nil then
		setRect(self._fireButton, buttons.Fire)
		setRect(self._reloadButton, buttons.Reload)
		setRect(self._switchButton, buttons.Switch)
	end
end

-- Config.Ui.Combat 색을 한 번만 Color3 로 바꿔 둔다.
local function cachedColor(self: View, key: string): Color3
	local color = self._colors[key]
	if color == nil then
		color = colorOf(self._ui, key)
		self._colors[key] = color
	end
	return color
end

-- 플랫폼 배율을 다시 평가한다(블루투스 키보드 연결 등으로 바뀔 수 있다).
local function applyScale(self: View)
	local scale = computeScale(self._platform)
	if self._uiScale.Scale ~= scale then
		self._uiScale.Scale = scale
		relayout(self)
	end
end

-- 슬롯 버튼 index 번을 (없으면 만들어서) 돌려준다.
local function slotButton(self: View, index: number): SlotButton
	local existing = self._slotButtons[index]
	if existing ~= nil then
		return existing
	end
	local ui = self._ui
	local slotW, slotH = pairOf(ui, "SlotButtonSize")
	local button = newButton("Slot" .. index, self._slotBar, ui, "", colorOf(ui, "SlotColor"))
	local limit = button:FindFirstChildOfClass("UITextSizeConstraint")
	if limit ~= nil then
		limit.MaxTextSize = numberOf(ui, "SlotTextSize")
	end
	button.Size = UDim2.fromOffset(slotW, slotH)
	button.Position = UDim2.fromOffset((index - 1) * (slotW + numberOf(ui, "SlotGap")), 0)
	button.BackgroundTransparency = numberOf(ui, "PanelTransparency")
	self._janitor:Add(button.Activated:Connect(function()
		self.SlotPressed:Fire(index)
	end))
	self._slotButtons[index] = button
	return button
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

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function CombatHudView.new(options: Options): View
	local config: any = options.Config
	local ui: any = if type(config) == "table" and type(config.Ui) == "table" then config.Ui.Combat else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	local strings: any = if type(config) == "table" and type(config.Strings) == "table"
		then config.Strings.Combat
		else nil
	assert(type(ui) == "table", "CombatHudView: Config.Ui.Combat 가 없다")
	assert(type(platform) == "table", "CombatHudView: Config.Platform 이 없다")
	assert(type(strings) == "table", "CombatHudView: Config.Strings.Combat 가 없다")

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
	uiScale.Scale = computeScale(platform)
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

	-- 히트 마커(X)
	local marker = newFrame("HitMarker", hud)
	marker.Visible = false
	local markerBars: { Frame } = {}
	for index, name in { "A", "B" } do
		local bar = newFrame(name, marker)
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = UDim2.fromScale(0.5, 0.5)
		bar.Size = UDim2.fromOffset(numberOf(ui, "HitMarkerThickness"), numberOf(ui, "HitMarkerSize"))
		bar.Rotation = if index == 1 then MARKER_ANGLE else -MARKER_ANGLE
		bar.BackgroundTransparency = 0
		bar.BackgroundColor3 = colorOf(ui, "HitMarkerColor")
		table.insert(markerBars, bar)
	end

	-- 재장전 막대 + 안내 문구
	local reloadBar = newFrame("ReloadBar", hud)
	reloadBar.BackgroundColor3 = panelColor
	reloadBar.BackgroundTransparency = panelTransparency
	reloadBar.Visible = false
	local reloadFill = newFrame("Fill", reloadBar)
	reloadFill.BackgroundColor3 = colorOf(ui, "ReloadBarColor")
	reloadFill.BackgroundTransparency = 0
	reloadFill.Size = UDim2.fromScale(0, 1)
	local hint = newLabel("Hint", hud, textColor, numberOf(ui, "NameTextSize"))
	hint.Visible = false

	-- 탄약 패널
	local ammo = newFrame("Ammo", hud)
	ammo.BackgroundColor3 = panelColor
	ammo.BackgroundTransparency = panelTransparency
	addCorner(ammo, cornerRadius)
	local ammoName = newLabel("Name", ammo, textColor, numberOf(ui, "NameTextSize"))
	ammoName.Position = UDim2.fromScale(0, 0)
	ammoName.Size = UDim2.fromScale(1, NAME_HEIGHT_SCALE)
	local ammoCount = newLabel("Count", ammo, textColor, numberOf(ui, "AmmoTextSize"))
	ammoCount.Position = UDim2.fromScale(0, NAME_HEIGHT_SCALE)
	ammoCount.Size = UDim2.fromScale(1, 1 - NAME_HEIGHT_SCALE)

	-- 슬롯 바(버튼은 슬롯 수에 맞춰 Render 가 만든다)
	local slotBar = newFrame("SlotBar", hud)

	-- 터치 버튼(모바일만 보인다)
	local fireButton = newButton("FireButton", hud, ui, tostring(strings.TouchFire), colorOf(ui, "TouchFireColor"))
	local reloadButton =
		newButton("ReloadButton", hud, ui, tostring(strings.TouchReload), colorOf(ui, "TouchButtonColor"))
	local switchButton =
		newButton("SwitchButton", hud, ui, tostring(strings.TouchSwitch), colorOf(ui, "TouchButtonColor"))
	fireButton.Visible = false
	reloadButton.Visible = false
	switchButton.Visible = false

	local self: View = setmetatable({
		FirePressed = Signal.new(),
		FireReleased = Signal.new(),
		ReloadPressed = Signal.new(),
		SwitchPressed = Signal.new(),
		SlotPressed = Signal.new(),
		_janitor = janitor,
		_ui = ui,
		_uiAll = if type(config) == "table" then config.Ui else nil,
		_hudCtx = HudLayout.contextFor(config, {
			MapLoadingState = MapLoadingState,
			CombatUiState = CombatUiState,
			MonsterSelectState = MonsterSelectState,
			VehicleUiState = VehicleUiState,
			SpawnChoiceUiState = SpawnChoiceUiState,
			BuildUiState = BuildUiState,
			RadioUiState = RadioUiState,
		}),
		_strings = strings,
		_platform = platform,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_crosshair = crosshair,
		_hasWeapon = false,
		_arms = arms,
		_marker = marker,
		_markerBars = markerBars,
		_reloadBar = reloadBar,
		_reloadFill = reloadFill,
		_hint = hint,
		_ammo = ammo,
		_ammoName = ammoName,
		_ammoCount = ammoCount,
		_slotBar = slotBar,
		_slotButtons = {},
		_colors = {},
		_fireButton = fireButton,
		_reloadButton = reloadButton,
		_switchButton = switchButton,
		_viewport = nil,
		_isTouch = false,
		_slotCount = 0,
		_desktop = options.Config.DesktopControls,
		_scoped = false,
		_normalGap = numberOf(ui, "CrosshairGap"),
		_crosshairCenter = 0,
		_gap = numberOf(ui, "CrosshairGap"),
		_holdInput = nil,
		_destroyed = false,
	}, CombatHudView)

	for _, signal in { self.FirePressed, self.FireReleased, self.ReloadPressed, self.SwitchPressed, self.SlotPressed } do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end

	-- 탭 버튼
	janitor:Add(reloadButton.Activated:Connect(function()
		self.ReloadPressed:Fire()
	end))
	janitor:Add(switchButton.Activated:Connect(function()
		self.SwitchPressed:Fire()
	end))

	-- 발사 버튼: 누르는 동안 연사. 버튼의 입력 이벤트로 시작하고, 같은 입력이 어디서 끝나든(손가락이 버튼 밖으로 나가도) 끝낸다.
	local began = eventOf(fireButton, "InputBegan")
	if began ~= nil then
		janitor:Add(began:Connect(function(input: InputObject)
			CombatHudView.FireInputBegan(self, input)
		end))
	end
	janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		CombatHudView.FireInputEnded(self, input)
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

-- 발사 버튼 위에서 포인터 입력(터치·마우스 왼쪽)이 시작됐다. 이미 누르고 있으면 무시(다른 손가락).
function CombatHudView.FireInputBegan(self: View, input: InputObject)
	if self._destroyed or self._holdInput ~= nil or not isPointerInput(input) then
		return
	end
	self._holdInput = input
	self.FirePressed:Fire()
end

-- 포인터 입력이 끝났다. 발사 버튼을 누르게 한 바로 그 입력(또는 마우스 왼쪽 버튼)일 때만 FireReleased.
function CombatHudView.FireInputEnded(self: View, input: InputObject)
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

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). 배율을 나눈 "UIScale 적용 전 px" 로 배치한다.
function CombatHudView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	self._viewport = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	applyScale(self)
	relayout(self)
	if not isTouch then
		releaseHold(self)
	end
end

-- CombatUiState.compute 의 결과를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function CombatHudView.UpdateAim(self: View)
	local camera = workspace.CurrentCamera
	local pointer = AimPointer.usesPointer(self._desktop, self._isTouch)
	local scoped = pointer and AimPointer.scoped()
	setVisible(self._crosshair, self._hasWeapon and not AimPointer.visibleCursor(self._desktop, self._isTouch))
	if camera and pointer then
		local point = AimPointer.position(camera, self._desktop, self._isTouch)
		local origin, scale = self._hud.AbsolutePosition, self._uiScale.Scale
		local x, y = (point.X - origin.X) / scale, (point.Y - origin.Y) / scale
		local marker = numberOf(self._ui, "HitMarkerSize") / 2
		self._crosshair.Position = UDim2.fromOffset(x - self._crosshairCenter, y - self._crosshairCenter)
		self._marker.Position = UDim2.fromOffset(x - marker, y - marker)
	end
	local gap = if scoped then self._desktop.ScopeGap else self._normalGap
	if gap ~= self._gap or scoped ~= self._scoped then
		self._scoped = scoped
		placeArms(self, gap)
	end
end

function CombatHudView.Render(self: View, vm: CombatUiState.ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	local ui = self._ui
	if #vm.Slots ~= self._slotCount then
		self._slotCount = #vm.Slots
		relayout(self)
	end

	setVisible(self._hud, vm.Visible)
	if not vm.Visible then
		releaseHold(self) -- 숨는 순간 눌려 있던 발사는 끝낸다
		return
	end

	-- 조준선
	self._hasWeapon = vm.HasWeapon
	self._normalGap = vm.CrosshairGap
	self:UpdateAim()

	-- 히트 마커
	setVisible(self._marker, vm.MarkerVisible)
	if vm.MarkerVisible then
		local color = cachedColor(
			self,
			if vm.MarkerKind == "Kill"
				then "KillMarkerColor"
				elseif vm.MarkerKind == "Head" then "HeadMarkerColor"
				else "HitMarkerColor"
		)
		local transparency = 1 - vm.MarkerAlpha
		for _, bar in self._markerBars do
			setColor(bar, color)
			setTransparency(bar, transparency)
		end
	end

	-- 탄약 패널
	setText(self._ammoName, vm.WeaponName)
	setText(self._ammoCount, vm.AmmoText)
	setTextColor(self._ammoCount, cachedColor(self, if vm.AmmoLow or vm.AmmoEmpty then "LowAmmoColor" else "TextColor"))

	-- 재장전 막대와 안내
	setVisible(self._reloadBar, vm.Reloading)
	if vm.Reloading then
		local size = UDim2.fromScale(vm.ReloadFraction, 1)
		if self._reloadFill.Size ~= size then
			self._reloadFill.Size = size
		end
	end
	local hint = vm.Hint
	setVisible(self._hint, hint ~= nil)
	if hint ~= nil then
		setText(self._hint, hint)
		setTextColor(self._hint, cachedColor(self, if vm.AmmoEmpty then "LowAmmoColor" else "TextColor"))
	end

	-- 슬롯 바
	for index, row in vm.Slots do
		local button = slotButton(self, index)
		setVisible(button, true)
		setText(button, if row.Farmed then row.Label .. " " .. tostring(self._strings.SourceFarmed) else row.Label)
		setColor(button, cachedColor(self, if row.Equipped then "SlotSelectedColor" else "SlotColor"))
	end
	for index, button in self._slotButtons do
		if index > #vm.Slots then
			setVisible(button, false)
		end
	end

	-- 터치 버튼(사용할 수 없을 때는 더 흐리게)
	local enabled = numberOf(ui, "TouchButtonTransparency")
	local disabled = numberOf(ui, "TouchButtonDisabledTransparency")
	setTransparency(self._fireButton, if vm.FireEnabled then enabled else disabled)
	setTransparency(self._reloadButton, if vm.ReloadEnabled then enabled else disabled)
	setTransparency(self._switchButton, if vm.SwitchEnabled then enabled else disabled)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function CombatHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._holdInput = nil
	self._janitor:Cleanup()
end

return CombatHudView
