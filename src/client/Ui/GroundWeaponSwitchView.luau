--!strict
-- [Roblox · 클라이언트] 지상 발사차 무기 전환 화면(D-401). 계약: docs/DECISIONS.md D-401, 설정 Config.GroundWeaponSwitch(Ui), 문구 Config.Strings.GroundWeaponSwitch.
-- ScreenGui "GroundWeaponSwitch" 하나에 터치 버튼 TextButton "GroundSwitchButton" 하나를 둔다(PC 는 키라서 버튼이 없다). 자리는 HudLayout 의 빈자리 탐색(Ui/CoordinationLayout,
-- 묶음 "GroundSwitch", 장면 MilitaryGroundVehicle)이 정한다. 눌렀다 뗀 한 번(Activated) → SwitchPressed.
-- 판단은 하지 않는다: 보일지는 GroundWeaponSwitchController 가 정해 Render 로 시킨다.
-- 공개: GroundWeaponSwitchView.new({ Parent, Config }) → View / View:Render(visible) / View:Destroy(). 신호: SwitchPressed.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local CoordinationLayout = require(script.Parent:WaitForChild("CoordinationLayout"))

export type Options = {
	Parent: Instance,
	Config: any, -- 집계 Config. GroundWeaponSwitch(Ui)·Strings·CoordinationLayout 이 읽는 HUD 설정
}

type ViewFields = {
	SwitchPressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_button: TextButton,
	_layout: (({ [string]: GuiObject }) -> any)?,
	_visible: boolean,
	_destroyed: boolean,
}

local GroundWeaponSwitchView = {}
GroundWeaponSwitchView.__index = GroundWeaponSwitchView

export type View = typeof(setmetatable({} :: ViewFields, GroundWeaponSwitchView))

local GUI_NAME = "GroundWeaponSwitch"
local BUTTON_NAME = "GroundSwitchButton"
local FONT_BOLD = Enum.Font.GothamBold
local LAYOUT_KEY = "GroundSwitch.Switch" -- HudLayout 요소 ID(묶음 GroundSwitch, 이름 Switch)

local function numberOf(tbl: any, key: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(
		type(value) == "number",
		"GroundWeaponSwitchView: Config.GroundWeaponSwitch." .. key .. " 는 숫자여야 한다"
	)
	return value
end

local function colorOf(rgb: any, label: string): Color3
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"GroundWeaponSwitchView: Config.GroundWeaponSwitch.Ui." .. label .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

function GroundWeaponSwitchView.new(options: Options): View
	local config: any = options.Config
	local cfg: any = if type(config) == "table" then config.GroundWeaponSwitch else nil
	assert(
		type(cfg) == "table" and type(cfg.Ui) == "table",
		"GroundWeaponSwitchView: Config.GroundWeaponSwitch(Ui 포함)가 없다"
	)
	local strings: any = if type(config.Strings) == "table" then config.Strings.GroundWeaponSwitch else nil
	assert(
		type(strings) == "table" and type(strings.Button) == "string",
		"GroundWeaponSwitchView: Config.Strings.GroundWeaponSwitch.Button 이 없다"
	)
	local ui: any = cfg.Ui
	local janitor = Janitor.new()

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(cfg, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None -- 좌표 = 다른 보조 HUD 와 같은 화면 원점
	janitor:Add(gui)

	local button = Instance.new("TextButton")
	button.Name = BUTTON_NAME
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Active = true -- 누른 입력을 이 버튼이 받는다(카메라 드래그로 새지 않는다)
	button.Font = FONT_BOLD
	button.Text = strings.Button
	button.TextWrapped = true
	button.TextSize = numberOf(ui, "TextSize")
	button.TextColor3 = colorOf(ui.TextColor, "TextColor")
	button.BackgroundColor3 = colorOf(ui.Color, "Color")
	button.BackgroundTransparency = numberOf(ui, "Transparency")
	button.Size = UDim2.fromOffset(numberOf(ui, "TouchWidth"), numberOf(ui, "Height"))
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, numberOf(ui, "CornerRadius"))
	corner.Parent = button
	button.Visible = false
	button.Parent = gui

	local player = Players.LocalPlayer
	local self: View = setmetatable({
		SwitchPressed = Signal.new(),
		_janitor = janitor,
		_gui = gui,
		_button = button,
		_layout = if player ~= nil then CoordinationLayout.new(config, player) else nil,
		_visible = false,
		_destroyed = false,
	}, GroundWeaponSwitchView)

	janitor:Add(function()
		self.SwitchPressed:DisconnectAll()
	end)
	janitor:Add(button.Activated:Connect(function()
		if not self._destroyed then
			self.SwitchPressed:Fire()
		end
	end))

	local previous = options.Parent:FindFirstChild(GUI_NAME)
	if previous ~= nil then
		previous:Destroy()
	end
	gui.Parent = options.Parent
	return self
end

-- 버튼을 보일지(터치 + 슬롯 둘 이상인 지상 차량 운전석). 여러 번 불러도 안전하다(바뀐 값만 대입).
function GroundWeaponSwitchView.Render(self: View, visible: boolean)
	if self._destroyed then
		return
	end
	if visible ~= self._visible then
		self._visible = visible
		self._button.Visible = visible
	end
	if visible then
		local layout = self._layout
		if layout ~= nil then
			layout({ [LAYOUT_KEY] = self._button })
		end
	end
end

function GroundWeaponSwitchView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return GroundWeaponSwitchView
