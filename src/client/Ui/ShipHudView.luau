--!strict
-- [Roblox · 클라이언트] 함선 HUD(View, 7a단계). ScreenGui 를 코드로 만들고(에셋 불필요) ShipHudState.ViewModel 대로 PC 조종 안내 알약과 터치 무기 전환 버튼을 그린다. 계약: docs/stages/stage-7a.md §3.4·§3.8, 결정 D-184.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)는 Logic/ShipHudState.compute 가, 어디에 둘지는 ShipHudState.layout 이, 언제 갱신할지·눌림을 어디에 전하는지는 ShipController 가 정한다.
-- 속도·내구도·하차·'항행 불가 구간' 경고는 6a 운전 HUD(VehicleHudView)가, 탄약·조준선·발사·재장전은 6b 무기 HUD 가 이미 그린다. 이 View 는 (1) 화면 구성 (2) 배율·배치 적용 (3) 전환 버튼 신호만 맡는다.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "ShipHud"  (ResetOnSpawn=false, ScreenInsets=None, DisplayOrder = Config.Ui.ShipHud.DisplayOrder)
--     UIScale            Config.Platform.Mobile/Pc.UiScale
--     Hud                화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다). 함선 운전석이 아니면(vm.Visible = false) 통째로 숨긴다
--       Hint             PC 조종 안내 알약(터치에서는 숨김)
--       SwitchButton     터치 무기 전환 버튼(터치 ∧ 무기 슬롯 ≥ 2 에서만, ≥ 100px. Active=true)
-- ScreenInsets = None 인 이유와 Hud 틀을 두는 이유는 VehicleHudView·AircraftHudView 와 같다(점프·스틱 추정 영역·다른 HUD 와 같은 좌표계).
--   그래서 layout 에 넘기는 화면 크기는 "실제 화면 크기 / 배율"(UIScale 적용 전 px)이다.
-- 공개 신호(Util/Signal): SwitchPressed
-- 공개 함수: ShipHudView.new({ Parent, Config }) → View / View:Render(vm) / View:SetLayout(screen, isTouch, avoid?) / View:GetLayout() / View:GetScale() / View:Destroy()
--   avoid = 겹치지 않을 다른 HUD 영역(UIScale 적용 전 px). nil 이면 View 가 직접 모은다: 왼쪽 가운데 포인트·상점·클랜, 위쪽 가운데 진영 변경·카운트다운, '차량 소환' 열기 버튼(MapLoadingState.otherHudRects·
--   VehicleUiState.openButtonRect), 6a 운전 HUD 의 Status·Exit(VehicleUiState.hudLayout), 6b 무기 HUD 의 결과 영역(VehicleWeaponHudState.layout — 6b View 가 쓰는 avoid 와 같은 목록으로 부른다).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local ShipHudState = require(Shared:WaitForChild("Logic"):WaitForChild("ShipHudState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local VehicleWeaponHudState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeaponHudState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type Rect = ShipHudState.Rect

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.ShipHud · Ui(점프·스틱 영역·다른 HUD 자리) · Platform 을 읽는다
}

export type ScreenSize = { w: number, h: number }

type ViewFields = {
	SwitchPressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_ui: any, -- Config.Ui.ShipHud
	_uiAll: any, -- Config.Ui 전체(점프·스틱 영역·다른 HUD 자리를 구한다)
	_platform: any, -- Config.Platform
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame,
	_hint: TextLabel,
	_switch: TextButton,
	_viewport: ScreenSize?, -- 실제 화면 크기(px). SetLayout 이 정한다. 아직 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_avoid: { Rect }?, -- SetLayout 이 받은 겹침 회피 영역(nil = 다른 HUD 자리를 모아서 계산)
	_layout: ShipHudState.Layout?, -- 마지막으로 계산한 배치(UIScale 적용 전 px)
	_destroyed: boolean,
}

local ShipHudView = {}
ShipHudView.__index = ShipHudView

export type View = typeof(setmetatable({} :: ViewFields, ShipHudView))

local GUI_NAME = "ShipHud"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.ShipHud 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "ShipHudView: Config.Ui.ShipHud." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"ShipHudView: Config.Ui.ShipHud." .. key .. " 는 { r, g, b } 여야 한다"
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
local function reservesOf(uiAll: any): ShipHudState.Reserves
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

-- 가급적 피할 다른 HUD 의 자리(AircraftHudView 와 같은 구성). 6b 무기 View 가 쓰는 목록(왼쪽 가운데 포인트·상점·클랜, 위쪽 가운데 진영 변경·카운트다운, '차량 소환' 열기 버튼, 6a 운전 HUD 의 Status·Exit)에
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
	local layout = ShipHudState.layout(self._uiAll, screen, self._isTouch, reservesOf(self._uiAll), avoid)
	self._layout = layout
	setRect(self._hint, layout.Hint)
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
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function ShipHudView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.ShipHud else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	assert(type(ui) == "table", "ShipHudView: Config.Ui.ShipHud 가 없다")
	assert(type(platform) == "table", "ShipHudView: Config.Platform 이 없다")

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

	local hint = Instance.new("TextLabel")
	hint.Name = "Hint"
	hint.BorderSizePixel = 0
	hint.Active = false
	hint.Font = FONT_BOLD
	hint.Text = ""
	hint.TextSize = numberOf(ui, "HintTextSize")
	hint.TextWrapped = true
	hint.TextColor3 = colorOf(ui, "TextColor")
	hint.BackgroundColor3 = colorOf(ui, "PanelColor")
	hint.BackgroundTransparency = numberOf(ui, "PanelTransparency")
	hint.Visible = false
	addCorner(hint, numberOf(ui, "CornerRadius"))
	hint.Parent = hud

	-- 터치 버튼(Active: 누른 입력을 이 버튼이 받는다 — 카메라 드래그로 새지 않는다)
	local switch = Instance.new("TextButton")
	switch.Name = "SwitchButton"
	switch.BorderSizePixel = 0
	switch.AutoButtonColor = false
	switch.Active = true
	switch.Font = FONT_BOLD
	switch.Text = ""
	switch.TextSize = numberOf(ui, "TouchTextSize")
	switch.TextWrapped = true
	switch.TextColor3 = colorOf(ui, "TextColor")
	switch.BackgroundColor3 = colorOf(ui, "TouchSwitchColor")
	switch.BackgroundTransparency = numberOf(ui, "TouchButtonTransparency")
	switch.Visible = false
	addCorner(switch, numberOf(ui, "CornerRadius"))
	switch.Parent = hud

	local self: View = setmetatable({
		SwitchPressed = Signal.new(),
		_janitor = janitor,
		_ui = ui,
		_uiAll = uiAll,
		_platform = platform,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_hint = hint,
		_switch = switch,
		_viewport = nil,
		_isTouch = mobile,
		_avoid = nil,
		_layout = nil,
		_destroyed = false,
	}, ShipHudView)

	janitor:Add(function()
		self.SwitchPressed:DisconnectAll()
	end)

	-- 무기 전환 버튼: 눌렀다 뗀 한 번(Activated)
	janitor:Add(switch.Activated:Connect(function()
		if not self._destroyed then
			self.SwitchPressed:Fire()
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

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). 배율을 나눈 "UIScale 적용 전 px" 로 배치한다.
-- avoid = 겹치지 않을 다른 HUD 영역(UIScale 적용 전 px, nil = View 가 다른 HUD 들의 자리를 모아서 계산).
function ShipHudView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean, avoid: { Rect }?)
	if self._destroyed then
		return
	end
	self._viewport = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	self._avoid = avoid
	applyScale(self)
	relayout(self)
end

-- 마지막으로 계산한 배치(UIScale 적용 전 px). 아직 화면 크기를 모르면 nil.
function ShipHudView.GetLayout(self: View): ShipHudState.Layout?
	return self._layout
end

-- 지금 UIScale 배율
function ShipHudView.GetScale(self: View): number
	return self._uiScale.Scale
end

-- ShipHudState.compute 의 결과를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function ShipHudView.Render(self: View, vm: ShipHudState.ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	setVisible(self._hud, vm.Visible)
	if not vm.Visible then
		return
	end
	setText(self._hint, vm.HintText)
	setVisible(self._hint, vm.HintVisible)
	setText(self._switch, vm.SwitchText)
	setVisible(self._switch, vm.SwitchVisible)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function ShipHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return ShipHudView
