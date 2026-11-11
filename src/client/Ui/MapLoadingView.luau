--!strict
-- [Roblox · 클라이언트] "맵 생성 중… n%" 문구(View). ScreenGui 를 코드로 만들고(에셋 불필요) 알약 하나를 아래 가운데에 그린다.
-- 판단은 하지 않는다: 무엇을 보일지(ViewModel)와 어디에 둘지(layout)는 Logic/MapLoadingState 가, 언제 갱신할지는 컨트롤러(MapLoadingController)가 정한다.
-- 이 View 는 (1) 화면 구성 (2) PC/모바일 배율 적용 (3) 계산된 위치·문구·색을 대입하는 일만 맡는다. 계약: docs/stages/stage-3b.md §3.9.
--
-- 화면 구성:
--   ScreenGui "MapLoading"  (ResetOnSpawn=false, 안전 영역 안쪽, DisplayOrder = Config.Ui.MapLoading.DisplayOrder)
--     UIScale               Config.Platform.Mobile/Pc.UiScale
--     Hud                   화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       Pill                아래 가운데 알약(TextLabel, TextScaled, 입력을 막지 않는다: Active=false)
--
-- Hud 틀을 두는 이유(PointsHudView·FactionSelectView 선례): UIScale 이 ScreenGui 직속 요소의 위치까지 곱하는지 문서에 없다.
--   1/배율 로 줄여서 화면과 정확히 같게 맞춘 틀 안에 두면, 틀과 자식이 같은 배율로 함께 커지므로 어느 해석에서도 위치가 맞는다.
--   위치 계산에는 "배율 적용 전 px" 의 화면 크기(실제 크기 / 배율)를 넣는다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.MapLoading / Platform 을 읽는다
}

type ViewFields = {
	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame, -- 화면 크기에 정확히 맞춘 투명한 틀(1/배율)
	_pill: TextLabel,
	_ui: any, -- Config.Ui.MapLoading
	_platform: any, -- Config.Platform
	_textColor: Color3,
	_failedTextColor: Color3,
	_destroyed: boolean,
}

local MapLoadingView = {}
MapLoadingView.__index = MapLoadingView

export type View = typeof(setmetatable({} :: ViewFields, MapLoadingView))

local GUI_NAME = "MapLoading"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.MapLoading 에 있다. 코드에는 수치를 두지 않는다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "MapLoadingView: Config.Ui.MapLoading." .. key .. " 는 숫자여야 한다")
	return value
end

-- { r, g, b } (0~255) → Color3
local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"MapLoadingView: Config.Ui.MapLoading." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 모바일 판정(터치 가능 + 키보드·마우스가 모두 있지는 않음. D-097, 컨트롤러와 같은 식)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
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

----------------------------------------------------------------------
-- Instance 도우미 (바뀐 값만 대입해서 불필요한 재배치를 피한다)
----------------------------------------------------------------------

local function setText(target: TextLabel, text: string)
	if target.Text ~= text then
		target.Text = text
	end
end

local function setVisible(target: GuiObject, visible: boolean)
	if target.Visible ~= visible then
		target.Visible = visible
	end
end

local function setTextColor(target: TextLabel, color: Color3)
	if target.TextColor3 ~= color then
		target.TextColor3 = color
	end
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- Hud 틀을 현재 배율에 맞춰 화면 크기와 같게 하고, 알약을 MapLoadingState.layout 이 정한 자리에 둔다.
-- UIScale 이 모든 오프셋을 키우므로 화면 크기는 배율로 나눠서 "배율 적용 전 px" 로 계산한다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return
	end
	local inverse = 1 / scale
	local hudSize = UDim2.fromScale(inverse, inverse)
	if self._hud.Size ~= hudSize then
		self._hud.Size = hudSize
	end

	local viewport = self._gui.AbsoluteSize
	if viewport.X <= 0 or viewport.Y <= 0 then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). 크기가 정해지면 AbsoluteSize 변경 신호로 다시 온다.
	end
	local rect = MapLoadingState.layout(self._ui, { w = viewport.X / scale, h = viewport.Y / scale })
	-- 오프셋은 정수라서 내림한다(알약이 화면 밖으로 1px 도 나가지 않게)
	local position = UDim2.fromOffset(math.floor(rect.x), math.floor(rect.y))
	local size = UDim2.fromOffset(math.floor(rect.w), math.floor(rect.h))
	if self._pill.Position ~= position then
		self._pill.Position = position
	end
	if self._pill.Size ~= size then
		self._pill.Size = size
	end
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
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 알약이 숨겨져 있고(Render 로 보인다), 대기(yield)하지 않는다.
function MapLoadingView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Ui.MapLoading
	local platform: any = config.Platform
	assert(type(ui) == "table", "MapLoadingView: Config.Ui.MapLoading 이 없다")
	assert(type(platform) == "table", "MapLoadingView: Config.Platform 이 없다")

	local textColor = colorOf(ui, "TextColor")
	local failedTextColor = colorOf(ui, "FailedTextColor")
	local cornerRadius = numberOf(ui, "CornerRadius")

	local janitor = Janitor.new()

	-- ScreenGui: 캐릭터가 다시 태어나도 남아 있어야 하므로 ResetOnSpawn=false.
	-- ScreenInsets=CoreUISafeInsets: 기기 노치·둥근 모서리와 Roblox 상단 바를 피한 안전 영역 안쪽에만 그린다(모바일 대응).
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = computeScale(platform)
	uiScale.Parent = gui

	-- 상시 표시 층(Hud): 화면 크기에 정확히 맞춘 투명한 틀. 입력을 막지 않는다(Active=false, 투명).
	local hud = Instance.new("Frame")
	hud.Name = "Hud"
	hud.BackgroundTransparency = 1
	hud.BorderSizePixel = 0
	hud.Active = false
	hud.Size = UDim2.fromScale(1 / uiScale.Scale, 1 / uiScale.Scale)
	hud.Parent = gui

	-- 문구 알약: 크기·위치는 relayout 이 정한다. TextScaled 라서 좁은 화면에서는 글자가 줄어들고(TextSize 는 최대 글자 크기),
	-- 긴 실패 문구는 줄바꿈(TextWrapped)해서 알약 안에 맞춘다. 입력을 막지 않는다(TextLabel, Active=false).
	local pill = Instance.new("TextLabel")
	pill.Name = "Pill"
	pill.BorderSizePixel = 0
	pill.Active = false
	pill.Font = FONT_BOLD
	pill.TextScaled = true
	pill.TextWrapped = true
	pill.TextColor3 = textColor
	pill.BackgroundColor3 = colorOf(ui, "BackgroundColor")
	pill.BackgroundTransparency = numberOf(ui, "BackgroundTransparency")
	pill.Text = ""
	pill.AnchorPoint = Vector2.new(0, 0)
	pill.Position = UDim2.fromOffset(0, 0)
	pill.Size = UDim2.fromOffset(0, 0)
	pill.Visible = false

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, cornerRadius)
	corner.Parent = pill

	-- 글자가 알약 가장자리에 붙지 않게 좌우 여백(모서리 둥글기와 같은 값)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, cornerRadius)
	padding.PaddingRight = UDim.new(0, cornerRadius)
	padding.Parent = pill

	-- 글자 크기의 상한(TextScaled 가 알약에 맞추되 이 크기보다 커지지는 않는다)
	local textLimit = Instance.new("UITextSizeConstraint")
	textLimit.MaxTextSize = numberOf(ui, "TextSize")
	textLimit.Parent = pill
	pill.Parent = hud

	local self: View = setmetatable({
		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_pill = pill,
		_ui = ui,
		_platform = platform,
		_textColor = textColor,
		_failedTextColor = failedTextColor,
		_destroyed = false,
	}, MapLoadingView)

	-- 화면 크기가 바뀌면(회전 등) 알약 자리를 다시 계산한다(이벤트가 있을 때만 실행된다).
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

-- 계산된 표시 상태(MapLoadingState.compute 의 결과)를 그린다. 여러 번 불러도 안전하다(바뀐 값만 반영).
function MapLoadingView.Render(self: View, viewModel: MapLoadingState.ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	setText(self._pill, viewModel.Text)
	setTextColor(self._pill, if viewModel.IsFailure then self._failedTextColor else self._textColor)
	setVisible(self._pill, viewModel.Visible)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function MapLoadingView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return MapLoadingView
