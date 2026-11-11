--!strict
-- [Roblox · 클라이언트] 포인트 HUD(View). ScreenGui 를 코드로 만들고(에셋 불필요) 포인트 문자열 하나를 알약으로 그린다.
-- 판단은 하지 않는다: 무엇을 보여 줄지(문자열)는 Logic/ShopUiState 가, 언제 갱신할지는 컨트롤러(ShopController)가 정한다.
-- 이 View 는 (1) 화면 구성 (2) PC/모바일 배율·여백 적용만 맡는다. 계약: docs/stages/stage-2a.md §3.12.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "PointsHud"  (ResetOnSpawn=false, 안전 영역 안쪽, DisplayOrder = Config.Ui.PointsHud.DisplayOrder)
--     UIScale              Config.Platform.Mobile/Pc.UiScale
--     Hud                  화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       Pill               왼쪽 가운데의 포인트 알약(글자 수만큼 자라고 화면 너비를 넘지 못한다)
--
-- 위치 이유(겹침 방지): 위쪽 가운데는 1단계 '진영 변경'+카운트다운, 우상단은 Roblox 기본 플레이어 목록, 좌상단은 메뉴·채팅,
--   모바일 좌하단은 이동 스틱·우하단은 점프, 아래 가운데는 핫바다. 그래서 왼쪽 가운데(세로 위치 = Config.Ui.PointsHud.AnchorY)에 둔다.
--   그 바로 아래에 Ui/ShopView 가 '상점' 열기 버튼을 쌓는다(같은 Config.Ui.PointsHud 값으로 위치를 계산하므로 두 화면이 어긋나지 않는다).
--
-- Hud 틀을 두는 이유(FactionSelectView 선례): UIScale 이 ScreenGui 직속 요소의 위치(0.42 같은 비율)까지 곱하는지 문서에 없다.
--   1/배율 로 줄여서 화면과 정확히 같게 맞춘 틀 안에 두면, 틀과 자식이 같은 배율로 함께 커지므로 어느 해석에서도 위치가 맞는다.
--   (위치 계산에 배율을 섞지 않는다.)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui.PointsHud / Platform 을 읽는다
}

type ViewFields = {
	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_hud: Frame, -- 화면 크기에 정확히 맞춘 투명한 틀(1/배율)
	_pill: TextLabel,
	_pillLimit: UISizeConstraint, -- 알약의 최대 폭(화면 너비 - 양쪽 여백). relayout 이 정한다
	_platform: any, -- Config.Platform
	_margin: number, -- 화면 왼쪽 여백(px). 알약 안쪽 좌우 여백으로도 쓴다
	_destroyed: boolean,
}

local PointsHudView = {}
PointsHudView.__index = PointsHudView

export type View = typeof(setmetatable({} :: ViewFields, PointsHudView))

local GUI_NAME = "PointsHud"

-- 글꼴. 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_BOLD = Enum.Font.GothamBold

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.PointsHud 에 있다. 코드에는 수치를 두지 않는다)
----------------------------------------------------------------------

-- 반드시 있어야 하는 숫자 설정. 없으면 Config 실수이므로 빨리 드러낸다.
local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "PointsHudView: Config.Ui.PointsHud." .. key .. " 는 숫자여야 한다")
	return value
end

-- { r, g, b } (0~255) → Color3
local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"PointsHudView: Config.Ui.PointsHud." .. key .. " 는 { r, g, b } 여야 한다"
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

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- Hud 틀을 현재 배율에 맞춰 화면 크기와 같게 하고, 알약의 최대 폭을 화면 너비에 맞춘다.
-- UIScale 이 모든 오프셋을 키우므로 화면 크기는 배율로 나눠서 "배율 적용 전 px" 로 맞춘다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return
	end
	local inverse = 1 / scale
	self._hud.Size = UDim2.fromScale(inverse, inverse)

	local viewport = self._gui.AbsoluteSize
	if viewport.X <= 0 or viewport.Y <= 0 then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). 크기가 정해지면 AbsoluteSize 변경 신호로 다시 온다.
	end
	-- 알약은 글자만큼 자라되 화면 너비(양쪽 여백 제외)를 넘지 못한다. 넘치면 글자 끝을 말줄임표로 자른다. 높이 쪽 한도는 없다.
	local limit = math.floor(math.max(0, viewport.X / scale - 2 * self._margin))
	self._pillLimit.MaxSize = Vector2.new(limit, math.huge)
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

-- 화면을 만든다. 처음에는 알약이 숨겨져 있고(SetVisible 로 보인다), 대기(yield)하지 않는다.
function PointsHudView.new(options: Options): View
	local config: any = options.Config
	local ui: any = config.Ui.PointsHud
	local platform: any = config.Platform
	assert(type(ui) == "table", "PointsHudView: Config.Ui.PointsHud 가 없다")
	assert(type(platform) == "table", "PointsHudView: Config.Platform 이 없다")

	local size: any = ui.Size
	assert(
		type(size) == "table" and type(size[1]) == "number" and type(size[2]) == "number",
		"PointsHudView: Config.Ui.PointsHud.Size 는 { 너비, 높이 } 여야 한다"
	)
	local margin = numberOf(ui, "Margin")
	local anchorY = numberOf(ui, "AnchorY")
	-- 12단계: 왼쪽 열(포인트·상점·클랜·설정)은 AnchorY × (화면 높이 - 열 높이 - 아래 여백) 에서 시작한다(MapLoadingState.coreStack 이 열 높이·칸 위치를 정한다)
	local stack = MapLoadingState.coreStack(config.Ui)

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

	-- 포인트 알약: 왼쪽 가운데. 가로는 최소 Size[1] 에서 글자만큼 자란다(AutomaticSize.X 에서 Size 는 최소 크기).
	-- 위쪽 끝이 AnchorY(화면 높이 비율)에 놓이고, 그 아래에 '상점' 열기 버튼이 쌓인다.
	local pill = Instance.new("TextLabel")
	pill.Name = "Pill"
	pill.BorderSizePixel = 0
	pill.Font = FONT_BOLD
	pill.TextSize = numberOf(ui, "TextSize")
	pill.TextColor3 = colorOf(ui, "TextColor")
	pill.BackgroundColor3 = colorOf(ui, "BackgroundColor")
	pill.BackgroundTransparency = numberOf(ui, "BackgroundTransparency")
	pill.Text = ""
	pill.TextTruncate = Enum.TextTruncate.AtEnd
	pill.AnchorPoint = Vector2.new(0, 0)
	pill.Position = UDim2.new(0, margin, anchorY, stack.Points - anchorY * (stack.Height + stack.Margin))
	pill.Size = UDim2.fromOffset(size[1], size[2])
	pill.AutomaticSize = Enum.AutomaticSize.X
	pill.Visible = false

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, numberOf(ui, "CornerRadius"))
	corner.Parent = pill

	-- 글자가 알약 가장자리에 붙지 않게 좌우 여백(AutomaticSize 의 가로 크기에도 더해진다)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, margin)
	padding.PaddingRight = UDim.new(0, margin)
	padding.Parent = pill

	local pillLimit = Instance.new("UISizeConstraint")
	pillLimit.Parent = pill
	pill.Parent = hud

	local self: View = setmetatable({
		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_hud = hud,
		_pill = pill,
		_pillLimit = pillLimit,
		_platform = platform,
		_margin = margin,
		_destroyed = false,
	}, PointsHudView)

	-- 화면 크기가 바뀌면(회전 등) 알약 최대 폭을 다시 맞춘다(이벤트가 있을 때만 실행된다).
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

-- 포인트 문자열을 그린다(예: "포인트 1,234", 아직 못 받았으면 "포인트 -"). 여러 번 불러도 안전하다(바뀐 값만 반영).
function PointsHudView.Render(self: View, text: string)
	if self._destroyed then
		return
	end
	applyScale(self)
	setText(self._pill, text)
end

-- 알약을 보이거나 숨긴다(진영을 고르기 전에는 숨긴다: 그때는 진영 선택 화면이 화면을 덮는다).
function PointsHudView.SetVisible(self: View, visible: boolean)
	if self._destroyed then
		return
	end
	setVisible(self._pill, visible)
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function PointsHudView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return PointsHudView
