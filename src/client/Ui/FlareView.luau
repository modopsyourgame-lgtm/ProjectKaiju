--!strict
-- [Roblox · 클라이언트] 전투기·폭격기 플레어 알약·버튼 화면(D-394). 계약: docs/DECISIONS.md D-394, 설정 Config.Flare.Ui, 문구 Config.Strings.Flare.
-- ScreenGui "FlareHud" 하나에 TextButton "FlareButton" 하나를 둔다: 남은 개수·재사용 대기를 글자로 보이고(PC 는 키 이름 포함), 누르면(마우스 왼쪽·터치) Pressed 신호를 낸다.
--   PC 도 같은 자리의 알약이고 누를 수 있다(키 C 와 같은 일). 색: 쏠 수 있음 · 재사용 대기 중 · 남은 개수 0.
-- 판단은 하지 않는다: 무엇을 보일지(문구·상태)는 FlareController 가 Logic/Flare 로 정하고, 자리는 HudLayout 의 빈자리 탐색(Ui/CoordinationLayout, 묶음 "AircraftFlare", 장면 MilitaryAircraft)이 정한다.
-- 공개: FlareView.new({ Parent, Config }) → View / View:Render(vm) / View:Destroy(). 신호: Pressed.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local CoordinationLayout = require(script.Parent:WaitForChild("CoordinationLayout"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Flare.Ui 와 CoordinationLayout 이 읽는 HUD 설정
}

-- Render 가 받는 값: Visible = 항공기 운전석이고 플레어 기종인가, Text = 버튼 글자, State = "Ready" | "Cooling" | "Empty"
export type ViewModel = { Visible: boolean, Text: string, State: string }

type ViewFields = {
	Pressed: Signal.Signal,
	_janitor: Janitor.Janitor,
	_cfg: any, -- Config.Flare.Ui
	_gui: ScreenGui,
	_button: TextButton,
	_colors: { Ready: Color3, Cooling: Color3, Empty: Color3 },
	_layout: (({ [string]: TextButton }) -> any)?, -- Ui/CoordinationLayout 이 만든 자리 맞춤
	_destroyed: boolean,
}

local FlareView = {}
FlareView.__index = FlareView

export type View = typeof(setmetatable({} :: ViewFields, FlareView))

local GUI_NAME = "FlareHud"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local LAYOUT_KEY = "AircraftFlare.Flare" -- HudLayout 요소 ID(묶음 AircraftFlare, 이름 Flare)

local function numberOf(tbl: any, key: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(type(value) == "number", "FlareView: Config.Flare.Ui." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(rgb: any, label: string): Color3
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"FlareView: Config.Flare.Ui." .. label .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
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

-- 화면을 만든다. 처음에는 숨겨져 있고(Render 가 보인다), 대기(yield)하지 않는다.
function FlareView.new(options: Options): View
	local config: any = options.Config
	local cfg: any = if type(config) == "table" and type(config.Flare) == "table" then config.Flare.Ui else nil
	assert(type(cfg) == "table", "FlareView: Config.Flare.Ui 가 없다")
	local janitor = Janitor.new()

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(cfg, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None -- 좌표 = 다른 보조 버튼(GunReticle·FirePreparation)과 같은 화면 원점
	janitor:Add(gui)

	local colors = {
		Ready = colorOf(cfg.Color, "Color"),
		Cooling = colorOf(cfg.CoolingColor, "CoolingColor"),
		Empty = colorOf(cfg.EmptyColor, "EmptyColor"),
	}
	local button = Instance.new("TextButton")
	button.Name = "FlareButton"
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Active = true -- 누르는 입력을 이 버튼이 받는다(카메라 드래그로 새지 않는다)
	button.Font = FONT_BOLD
	button.Text = ""
	button.TextWrapped = true
	button.TextSize = numberOf(cfg, "TextSize")
	button.TextColor3 = colorOf(cfg.TextColor, "TextColor")
	button.BackgroundColor3 = colors.Ready
	button.BackgroundTransparency = numberOf(cfg, "Transparency")
	button.Size = UDim2.fromOffset(numberOf(cfg, "Width"), numberOf(cfg, "Height"))
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, numberOf(cfg, "CornerRadius"))
	corner.Parent = button
	button.Visible = false
	button.Parent = gui

	local player = Players.LocalPlayer
	local self: View = setmetatable({
		Pressed = Signal.new(),
		_janitor = janitor,
		_cfg = cfg,
		_gui = gui,
		_button = button,
		_colors = colors,
		_layout = if player ~= nil then CoordinationLayout.new(config, player) else nil,
		_destroyed = false,
	}, FlareView)

	janitor:Add(function()
		self.Pressed:DisconnectAll()
	end)
	local began = eventOf(button, "InputBegan")
	if began ~= nil then
		janitor:Add(began:Connect(function(input: InputObject)
			if not self._destroyed and isPointerInput(input) then
				self.Pressed:Fire()
			end
		end))
	end

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	local previous = options.Parent:FindFirstChild(GUI_NAME)
	if previous ~= nil then
		previous:Destroy()
	end
	gui.Parent = options.Parent
	return self
end

-- 문구·색·자리를 반영한다. 여러 번 불러도 안전하다(바뀐 값만 대입).
function FlareView.Render(self: View, vm: ViewModel)
	if self._destroyed then
		return
	end
	local button = self._button
	if button.Visible ~= vm.Visible then
		button.Visible = vm.Visible
	end
	if not vm.Visible then
		return
	end
	if button.Text ~= vm.Text then
		button.Text = vm.Text
	end
	local color = (self._colors :: any)[vm.State] or self._colors.Ready
	if button.BackgroundColor3 ~= color then
		button.BackgroundColor3 = color
	end
	local layout = self._layout
	if layout ~= nil then
		layout({ [LAYOUT_KEY] = button })
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function FlareView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return FlareView
