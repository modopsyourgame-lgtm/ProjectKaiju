--!strict
-- [Roblox · 클라이언트] 전차·자주포 포신 방향 표시 화면(D-393). 계약: docs/DECISIONS.md D-393, 설정 Config.GunReticle, 판단 Logic/GunReticle.
-- ScreenGui "GunReticle"(ScreenInsets = None 이라 좌표가 Camera:WorldToViewportPoint·UserInputService:GetMouseLocation 과 같은 화면 원점) 하나에
--   TargetCircle  큰 원(카메라 조준 방향 = 조준 좌표), BarrelCircle 작은 원(포신이 향한 곳. 보통·한계·조준 완료 색), FreeLookLabel 자유 시점 중 문구, FreeLookButton 모바일 버튼(누르는 동안)을 둔다.
--   원은 입력을 막지 않는다(Active = false). 이 ScreenGui 는 내 PlayerGui 에만 있으므로 해당 좌석의 플레이어에게만 보인다.
-- 판단은 하지 않는다: 어디에 어떤 색으로 그릴지는 Logic/GunReticle.compute 의 ViewModel, 언제 그릴지·포신 방향 레이캐스트는 VehicleWeaponController.
-- 모바일 '자유 시점' 버튼의 자리는 HudLayout 의 빈자리 탐색(Ui/CoordinationLayout, 묶음 "GunFreeLook", 장면 MilitaryGroundVehicle)이 정한다. 누르는 동안 FreeLookPressed → 떼면 FreeLookReleased
--   (손가락이 버튼 밖으로 나가도 같은 입력이 끝나는 순간 끝난다. 발사 버튼과 같은 방식).
-- 공개: GunReticleView.new({ Parent, Config }) → View / View:Render(vm, touch) / View:IsHolding() / View:Destroy(). 신호: FreeLookPressed · FreeLookReleased.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GunReticle = require(Shared:WaitForChild("Logic"):WaitForChild("GunReticle"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local CoordinationLayout = require(script.Parent:WaitForChild("CoordinationLayout"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. GunReticle · Strings.GunReticle 과 CoordinationLayout 이 읽는 HUD 설정
}

type ViewFields = {
	FreeLookPressed: Signal.Signal,
	FreeLookReleased: Signal.Signal,
	_janitor: Janitor.Janitor,
	_cfg: any, -- Config.GunReticle
	_colors: { [string]: Color3 },
	_gui: ScreenGui,
	_target: Frame,
	_barrel: Frame,
	_barrelStroke: UIStroke,
	_label: TextLabel,
	_button: TextButton,
	_layout: (({ [string]: TextButton }) -> any)?, -- Ui/CoordinationLayout 이 만든 자리 맞춤(터치에서만 쓴다)
	_buttonColor: Color3,
	_heldColor: Color3,
	_holdInput: InputObject?,
	_buttonVisible: boolean,
	_destroyed: boolean,
}

local GunReticleView = {}
GunReticleView.__index = GunReticleView

export type View = typeof(setmetatable({} :: ViewFields, GunReticleView))

local GUI_NAME = "GunReticle"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local LAYOUT_KEY = "GunFreeLook.FreeLook" -- HudLayout 요소 ID(묶음 GunFreeLook, 이름 FreeLook)

local function numberOf(tbl: any, key: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(type(value) == "number", "GunReticleView: Config.GunReticle." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(rgb: any, label: string): Color3
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"GunReticleView: Config.GunReticle." .. label .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function setVisible(target: GuiObject, visible: boolean)
	if target.Visible ~= visible then
		target.Visible = visible
	end
end

local function setPosition(target: GuiObject, x: number, y: number)
	local position = UDim2.fromOffset(x, y)
	if target.Position ~= position then
		target.Position = position
	end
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

local function newCircle(name: string, parent: Instance, diameter: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BorderSizePixel = 0
	frame.Active = false
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Size = UDim2.fromOffset(diameter, diameter)
	frame.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = frame
	frame.Parent = parent
	return frame
end

local function releaseHold(self: View)
	if self._holdInput == nil then
		return
	end
	self._holdInput = nil
	self._button.BackgroundColor3 = self._buttonColor
	self.FreeLookReleased:Fire()
end

local function holdBegan(self: View, input: InputObject)
	if self._destroyed or self._holdInput ~= nil or not isPointerInput(input) then
		return
	end
	self._holdInput = input
	self._button.BackgroundColor3 = self._heldColor
	self.FreeLookPressed:Fire()
end

local function holdEnded(self: View, input: InputObject)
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

-- 화면을 만든다. 처음에는 전부 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function GunReticleView.new(options: Options): View
	local config: any = options.Config
	local cfg: any = if type(config) == "table" then config.GunReticle else nil
	local strings: any = if type(config) == "table" and type(config.Strings) == "table"
		then config.Strings.GunReticle
		else nil
	assert(type(cfg) == "table", "GunReticleView: Config.GunReticle 이 없다")
	assert(
		type(strings) == "table"
			and type(strings.FreeLookButton) == "string"
			and type(strings.FreeLookLabel) == "string",
		"GunReticleView: Config.Strings.GunReticle.FreeLookButton·FreeLookLabel 이 없다"
	)
	local janitor = Janitor.new()

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(cfg, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None -- 좌표 = Camera:WorldToViewportPoint 와 같은 화면 원점
	janitor:Add(gui)

	local targetCfg = cfg.TargetCircle
	local barrelCfg = cfg.BarrelCircle
	local target = newCircle("TargetCircle", gui, numberOf(targetCfg, "Diameter"))
	target.BackgroundTransparency = 1
	local targetStroke = Instance.new("UIStroke")
	targetStroke.Color = colorOf(targetCfg.Color, "TargetCircle.Color")
	targetStroke.Thickness = numberOf(targetCfg, "Thickness")
	targetStroke.Transparency = numberOf(targetCfg, "Transparency")
	targetStroke.Parent = target

	local barrel = newCircle("BarrelCircle", gui, numberOf(barrelCfg, "Diameter"))
	barrel.BackgroundTransparency = numberOf(barrelCfg, "FillTransparency")
	local barrelStroke = Instance.new("UIStroke")
	barrelStroke.Thickness = numberOf(barrelCfg, "Thickness")
	barrelStroke.Parent = barrel

	local labelCfg = cfg.FreeLookLabel
	local label = Instance.new("TextLabel")
	label.Name = "FreeLookLabel"
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Size = UDim2.fromOffset(labelCfg.Size[1], labelCfg.Size[2])
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Active = false
	label.Font = FONT_BOLD
	label.TextSize = numberOf(labelCfg, "TextSize")
	label.TextColor3 = colorOf(labelCfg.TextColor, "FreeLookLabel.TextColor")
	label.TextStrokeTransparency = numberOf(labelCfg, "StrokeTransparency")
	label.Text = strings.FreeLookLabel
	label.Visible = false
	label.Parent = gui

	local ui = cfg.Ui
	local buttonColor = colorOf(ui.Color, "Ui.Color")
	local button = Instance.new("TextButton")
	button.Name = "FreeLookButton"
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Active = true -- 눌린 채 유지하는 입력을 이 버튼이 받는다(카메라 드래그로 새지 않는다)
	button.Font = FONT_BOLD
	button.Text = strings.FreeLookButton
	button.TextWrapped = true
	button.TextSize = numberOf(ui, "TextSize")
	button.TextColor3 = colorOf(ui.TextColor, "Ui.TextColor")
	button.BackgroundColor3 = buttonColor
	button.BackgroundTransparency = numberOf(ui, "Transparency")
	button.Size = UDim2.fromOffset(numberOf(ui, "TouchWidth"), numberOf(ui, "Height"))
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, numberOf(ui, "CornerRadius"))
	corner.Parent = button
	button.Visible = false
	button.Parent = gui

	local player = Players.LocalPlayer
	local self: View = setmetatable({
		FreeLookPressed = Signal.new(),
		FreeLookReleased = Signal.new(),
		_janitor = janitor,
		_cfg = cfg,
		_colors = {
			Normal = colorOf(cfg.Colors.Normal, "Colors.Normal"),
			Limited = colorOf(cfg.Colors.Limited, "Colors.Limited"),
			Aligned = colorOf(cfg.Colors.Aligned, "Colors.Aligned"),
		},
		_gui = gui,
		_target = target,
		_barrel = barrel,
		_barrelStroke = barrelStroke,
		_label = label,
		_button = button,
		_layout = if player ~= nil then CoordinationLayout.new(config, player) else nil,
		_buttonColor = buttonColor,
		_heldColor = colorOf(ui.HeldColor, "Ui.HeldColor"),
		_holdInput = nil,
		_buttonVisible = false,
		_destroyed = false,
	}, GunReticleView)

	for _, signal in { self.FreeLookPressed, self.FreeLookReleased } do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end
	local began = eventOf(button, "InputBegan")
	if began ~= nil then
		janitor:Add(began:Connect(function(input: InputObject)
			holdBegan(self, input)
		end))
	end
	janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		holdEnded(self, input)
	end))

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	local previous = options.Parent:FindFirstChild(GUI_NAME)
	if previous ~= nil then
		previous:Destroy()
	end
	gui.Parent = options.Parent
	return self
end

-- GunReticle.compute 의 결과를 그린다. touch = 터치 UI 인가(모바일 버튼은 터치에서 보일 때만). 여러 번 불러도 안전하다(바뀐 값만 반영).
function GunReticleView.Render(self: View, vm: GunReticle.ViewModel, touch: boolean)
	if self._destroyed then
		return
	end
	local showButton = vm.Visible and touch
	setVisible(self._target, vm.Visible)
	setVisible(self._label, vm.Visible and vm.FreeLook)
	if showButton ~= self._buttonVisible then
		self._buttonVisible = showButton
		setVisible(self._button, showButton)
	end
	if not vm.Visible then
		setVisible(self._barrel, false)
		releaseHold(self) -- 숨는 순간 눌려 있던 자유 시점은 끝낸다
		return
	end
	setPosition(self._target, vm.TargetX, vm.TargetY)
	setPosition(self._label, vm.TargetX, vm.TargetY + numberOf(self._cfg.FreeLookLabel, "Offset"))
	setVisible(self._barrel, vm.BarrelVisible)
	if vm.BarrelVisible then
		local color = self._colors[vm.BarrelColor]
		if self._barrel.BackgroundColor3 ~= color then
			self._barrel.BackgroundColor3 = color
		end
		if self._barrelStroke.Color ~= color then
			self._barrelStroke.Color = color
		end
		setPosition(self._barrel, vm.BarrelX, vm.BarrelY)
		local transparency = if vm.BarrelPinned then numberOf(self._cfg.BarrelCircle, "EdgeTransparency") else 0
		if self._barrelStroke.Transparency ~= transparency then
			self._barrelStroke.Transparency = transparency
		end
	end
	if showButton then
		local layout = self._layout
		if layout ~= nil then
			layout({ [LAYOUT_KEY] = self._button })
		end
	end
end

-- 모바일 '자유 시점' 버튼을 누르고 있는가
function GunReticleView.IsHolding(self: View): boolean
	return self._holdInput ~= nil
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function GunReticleView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._holdInput = nil
	self._janitor:Cleanup()
end

return GunReticleView
