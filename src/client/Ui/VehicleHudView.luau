--!strict
-- [Roblox · 클라이언트] 차량 운전 HUD(View). ScreenGui 를 코드로 만들고(에셋 불필요) VehicleUiState.HudViewModel 대로 상태 알약(역할·속도·내구도 막대)·PC 안내 알약·터치 하차 버튼을 그린다.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/VehicleUiState.hudCompute 가, 어디에 둘지는 VehicleUiState.hudLayout 이, 언제 갱신할지·하차 요청을 어떻게 보낼지는 VehicleController 가 정한다.
-- 이 View 는 (1) 화면 구성 (2) 배율·배치 적용(점프·스틱 영역과 다른 HUD 자리 모으기) (3) 하차 버튼 신호만 맡는다. 계약: docs/stages/stage-6a.md §3.9.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "VehicleHud"  (ResetOnSpawn=false, ScreenInsets=None, DisplayOrder = Config.Ui.VehicleHud.DisplayOrder)
--     UIScale               Config.Platform.Mobile/Pc.UiScale
--     Hud                   화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 탑승 중이 아니면 통째로 숨긴다
--       Status              상태 알약(화면 아래 가운데): Role(역할)·Speed(속도)·Health(내구도 글자)·Bar(내구도 막대: Fill)
--       Hint                PC 하차 안내 알약(상태 알약 바로 위, PC 에서만)
--       ExitButton          터치 하차 버튼(터치에서만, 오른쪽 아래 점프 영역 위. Active = true). Activated 하면 ExitPressed
-- ScreenInsets = None 인 이유: 버튼 자리는 점프 버튼·이동 스틱 추정 영역(Config.Ui.Combat.JumpReserve·ThumbstickReserve) 기준이고 5b 비행 HUD 와 같은 좌표계(화면 전체)라 같은 곳에 둬야 겹침 계산이 맞는다.
-- Hud 틀을 두는 이유는 FlightHudView 머리말과 같다(UIScale 이 위치까지 곱하는지 문서에 없어서 1/배율 로 줄인 틀 안에서 계산한다).
-- 공개 신호(Util/Signal): ExitPressed

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type Rect = VehicleUiState.Rect

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.VehicleHud · Ui.Combat(점프·스틱 영역) · Platform · Strings 를 읽는다
}

export type ScreenSize = { w: number, h: number }

type ViewFields = {
	ExitPressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_ui: any, -- Config.Ui.VehicleHud
	_uiAll: any, -- Config.Ui 전체(점프·스틱 영역·다른 HUD 자리를 구한다)
	_platform: any, -- Config.Platform
	_exitText: string, -- Strings.Vehicle.ExitButton
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_status: Frame,
	_role: TextLabel,
	_speed: TextLabel,
	_health: TextLabel,
	_barFill: Frame,
	_hint: TextLabel,
	_exit: TextButton,
	_viewport: ScreenSize?, -- 실제 화면 크기(px). SetLayout 이 정한다. 아직 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_avoid: { Rect }?, -- SetLayout 이 받은 겹침 회피 영역(nil = 다른 HUD 자리를 모아서 계산)
	_layout: VehicleUiState.HudLayout?, -- 마지막으로 계산한 배치(UIScale 적용 전 px)
	_destroyed: boolean,
}

local VehicleHudView = {}
VehicleHudView.__index = VehicleHudView

export type View = typeof(setmetatable({} :: ViewFields, VehicleHudView))

local GUI_NAME = "VehicleHud"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

-- 레이아웃 구조 상수(게임플레이 수치가 아니라 알약 안쪽 배치용 간격·줄 높이)
local PILL_PAD = 8 -- px: 알약 안쪽 여백
local LINE_EXTRA = 6 -- px: 글자가 줄 상자 위아래에 딱 붙지 않게 하는 여유
local BAR_BOTTOM = 10 -- px: 내구도 막대 아랫면과 알약 아랫면 사이
local HINT_EXTRA = 12 -- px: 안내 알약 높이 = 안내 글자 크기 + 이 값
local SPEED_WIDTH = 0.5 -- 상태 알약 첫 줄에서 속도 글자가 차지하는 너비 비율(나머지는 역할)

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.VehicleHud 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "VehicleHudView: Config.Ui.VehicleHud." .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"VehicleHudView: Config.Ui.VehicleHud." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"VehicleHudView: Config.Ui.VehicleHud." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 + 키보드·마우스를 둘 다 갖춘 PC 형태가 아님. FlightHudView 와 같은 규칙)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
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
local function reservesOf(uiAll: any): VehicleUiState.Reserves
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

-- 차량 소환 열기 버튼 자리를 구할 수 있는 Config 인가(VehicleUiState.openButtonRect 가 읽는 표)
local function hasOpenButtonSections(uiAll: any): boolean
	return type(uiAll) == "table" and type(uiAll.MonsterSelect) == "table" and type(uiAll.VehicleSummon) == "table"
end

-- 가급적 피할 다른 HUD 의 자리(왼쪽 가운데 포인트·상점·클랜 버튼, 위쪽 가운데 진영 변경·카운트다운, 위쪽 가운데 '차량 소환' 열기 버튼). FactionPanel(가운데 진영 선택 창)은 운전 중 열릴 일이 없어 뺀다.
-- 열기 버튼은 앉아 있어도 계속 보이고(VehicleUiState.summonCompute 의 ButtonVisible 은 좌석을 보지 않는다) DisplayOrder 가 운전 HUD 보다 높아 알약·하차 버튼 위를 덮으므로 반드시 넣는다.
-- 순수 규칙 시험(vehicleuistate.spec avoidFor)과 같은 구성이다: otherHudRects(FactionPanel 제외) + openButtonRect.
local function collectAvoid(uiAll: any, screen: ScreenSize): { Rect }
	local list: { Rect } = {}
	if hasHudSections(uiAll) then
		for name, rect in MapLoadingState.otherHudRects(uiAll, screen, 1) do -- 진영 수는 FactionPanel(안 쓴다)에만 영향
			if name ~= "FactionPanel" then
				table.insert(list, rect)
			end
		end
	end
	if hasHudSections(uiAll) and hasOpenButtonSections(uiAll) then
		table.insert(list, VehicleUiState.openButtonRect(uiAll, screen))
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

-- 안내 알약 자리: 상태 알약 바로 위(TouchGap 간격). 위로 넘치면 화면 안으로 민다.
local function hintRect(self: View, status: Rect): Rect
	local gap = numberOf(self._ui, "TouchGap")
	local height = numberOf(self._ui, "HintTextSize") + HINT_EXTRA
	return { x = status.x, y = math.max(0, status.y - gap - height), w = status.w, h = height }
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
		avoid = collectAvoid(self._uiAll, screen)
	end
	local layout = VehicleUiState.hudLayout(self._uiAll, screen, reservesOf(self._uiAll), avoid)
	self._layout = layout
	setRect(self._status, layout.Status)
	setRect(self._exit, layout.Exit)
	setRect(self._hint, hintRect(self, layout.Status))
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
-- 만들기 도우미
----------------------------------------------------------------------

local function newLabel(name: string, ui: any, textSize: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Active = false
	label.Font = FONT_BOLD
	label.Text = ""
	label.TextSize = textSize
	label.TextColor3 = colorOf(ui, "TextColor")
	return label
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function VehicleHudView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.VehicleHud else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	assert(type(ui) == "table", "VehicleHudView: Config.Ui.VehicleHud 가 없다")
	assert(type(platform) == "table", "VehicleHudView: Config.Platform 이 없다")
	local strings: any = config.Strings
	local vehicleStrings: any = if type(strings) == "table" then strings.Vehicle else nil
	assert(
		type(vehicleStrings) == "table" and type(vehicleStrings.ExitButton) == "string",
		"VehicleHudView: Config.Strings.Vehicle.ExitButton 이 없다"
	)

	local janitor = Janitor.new()
	local radius = numberOf(ui, "CornerRadius")
	local panelColor = colorOf(ui, "PanelColor")
	local panelTransparency = numberOf(ui, "PanelTransparency")
	local roleSize = numberOf(ui, "RoleTextSize")
	local statusSize = numberOf(ui, "StatusTextSize")
	local _, barHeight = pairOf(ui, "HealthBarSize")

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

	-- 상태 알약: 첫 줄 = 역할(왼쪽)·속도(오른쪽), 둘째 줄 = 내구도 글자, 맨 아래 = 내구도 막대
	local status = Instance.new("Frame")
	status.Name = "Status"
	status.BorderSizePixel = 0
	status.Active = false
	status.BackgroundColor3 = panelColor
	status.BackgroundTransparency = panelTransparency
	addCorner(status, radius)
	status.Parent = hud

	local lineHeight = statusSize + LINE_EXTRA
	local role = newLabel("Role", ui, roleSize)
	role.TextXAlignment = Enum.TextXAlignment.Left
	role.Position = UDim2.fromOffset(PILL_PAD, PILL_PAD)
	role.Size = UDim2.new(1 - SPEED_WIDTH, -PILL_PAD, 0, lineHeight)
	role.Parent = status

	local speed = newLabel("Speed", ui, statusSize)
	speed.TextXAlignment = Enum.TextXAlignment.Right
	speed.AnchorPoint = Vector2.new(1, 0)
	speed.Position = UDim2.new(1, -PILL_PAD, 0, PILL_PAD)
	speed.Size = UDim2.new(SPEED_WIDTH, -PILL_PAD, 0, lineHeight)
	speed.Parent = status

	local health = newLabel("Health", ui, roleSize)
	health.TextXAlignment = Enum.TextXAlignment.Left
	health.Position = UDim2.fromOffset(PILL_PAD, PILL_PAD + lineHeight)
	health.Size = UDim2.new(1, -2 * PILL_PAD, 0, roleSize + LINE_EXTRA)
	health.Parent = status

	local bar = Instance.new("Frame")
	bar.Name = "Bar"
	bar.BorderSizePixel = 0
	bar.Active = false
	bar.BackgroundColor3 = Color3.new(0, 0, 0)
	bar.BackgroundTransparency = panelTransparency
	bar.AnchorPoint = Vector2.new(0, 1)
	bar.Position = UDim2.new(0, PILL_PAD, 1, -BAR_BOTTOM)
	bar.Size = UDim2.new(1, -2 * PILL_PAD, 0, barHeight) -- 너비는 알약에 맞춘다
	addCorner(bar, math.floor(barHeight / 2))
	bar.Parent = status

	local barFill = Instance.new("Frame")
	barFill.Name = "Fill"
	barFill.BorderSizePixel = 0
	barFill.Active = false
	barFill.BackgroundColor3 = colorOf(ui, "HealthColor")
	barFill.Size = UDim2.fromScale(0, 1)
	addCorner(barFill, math.floor(barHeight / 2))
	barFill.Parent = bar

	-- PC 하차 안내 알약
	local hint = newLabel("Hint", ui, numberOf(ui, "HintTextSize"))
	hint.BackgroundColor3 = panelColor
	hint.BackgroundTransparency = panelTransparency
	hint.TextWrapped = true
	hint.Visible = false
	addCorner(hint, radius)
	hint.Parent = hud

	-- 터치 하차 버튼(Active: 카메라 드래그로 입력이 새지 않게)
	local exit = Instance.new("TextButton")
	exit.Name = "ExitButton"
	exit.BorderSizePixel = 0
	exit.AutoButtonColor = false
	exit.Active = true
	exit.Font = FONT_BOLD
	exit.Text = vehicleStrings.ExitButton
	exit.TextSize = numberOf(ui, "TouchTextSize")
	exit.TextColor3 = colorOf(ui, "TextColor")
	exit.BackgroundColor3 = colorOf(ui, "TouchButtonColor")
	exit.BackgroundTransparency = numberOf(ui, "TouchButtonTransparency")
	exit.Visible = false
	addCorner(exit, radius)
	exit.Parent = hud

	local self: View = setmetatable({
		ExitPressed = Signal.new(),
		_janitor = janitor,
		_ui = ui,
		_uiAll = uiAll,
		_platform = platform,
		_exitText = vehicleStrings.ExitButton,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_status = status,
		_role = role,
		_speed = speed,
		_health = health,
		_barFill = barFill,
		_hint = hint,
		_exit = exit,
		_viewport = nil,
		_isTouch = false,
		_avoid = nil,
		_layout = nil,
		_destroyed = false,
	}, VehicleHudView)

	janitor:Add(function()
		self.ExitPressed:DisconnectAll()
	end)

	-- 하차 버튼: 눌렀다 뗀 한 번(Activated). 서버가 좌석을 다시 확인한다.
	janitor:Add(exit.Activated:Connect(function()
		if not self._destroyed then
			self.ExitPressed:Fire()
		end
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

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). avoid = 겹치지 않을 다른 HUD 영역(UIScale 적용 전 px, nil = View 가 다른 HUD 들의 자리를 모아서 계산).
function VehicleHudView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean, avoid: { Rect }?)
	if self._destroyed then
		return
	end
	self._viewport = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	self._avoid = avoid
	applyScale(self)
	relayout(self)
end

-- VehicleUiState.hudCompute 의 결과를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function VehicleHudView.Render(self: View, vm: VehicleUiState.HudViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	setVisible(self._hud, vm.Visible)
	if not vm.Visible then
		return
	end
	local ui = self._ui
	setText(self._role, vm.RoleText)
	setText(self._speed, vm.SpeedText)
	setText(self._health, vm.HealthText)
	local fill = UDim2.fromScale(vm.HealthFraction, 1)
	if self._barFill.Size ~= fill then
		self._barFill.Size = fill
	end
	local color = colorOf(ui, if vm.HealthLow then "HealthLowColor" else "HealthColor")
	if self._barFill.BackgroundColor3 ~= color then
		self._barFill.BackgroundColor3 = color
	end
	setText(self._hint, vm.HintText)
	setVisible(self._hint, vm.HintVisible)
	setText(self._exit, self._exitText)
	setVisible(self._exit, vm.ExitVisible)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function VehicleHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return VehicleHudView
