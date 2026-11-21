--!strict
-- [Roblox · 클라이언트] 공중 표적 유도탄 고정 화면(D-400). 계약: docs/DECISIONS.md D-400, 설정 Config.AirLock(Ui), 문구 Config.Strings.AirLock, 판단 Logic/AirLock.hud.
-- ScreenGui "AirLockHud" 하나에 (1) 한 줄 안내 TextLabel "AirLockText"(탐색 중·락온 중 %·락온 완료. 자리는 HudLayout 의 빈자리 탐색이 정한다 — 요소 "AirLock.Text", 장면 MilitaryAircraft)와
--   (2) 표적 위 사각 표시 Frame "AirLockMarker"(고정 중 = 흰색, 고정됨 = 빨강. 표적을 따라 움직이는 화면 요소라 배치 점검 대상이 아니다)를 둔다. 둘 다 입력을 받지 않는다(Active = false).
-- 판단은 하지 않는다: 무엇을 보일지는 AirLockController 가 Logic/AirLock.hud 로 정하고 여기서는 시키는 대로 그린다.
-- 공개: AirLockView.new({ Parent, Config }) → View / View:Render({ Visible, Text, Locked, Marker }) / View:Destroy().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local CoordinationLayout = require(script.Parent:WaitForChild("CoordinationLayout"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. AirLock(Ui)과 CoordinationLayout 이 읽는 HUD 설정
}

export type RenderState = {
	Visible: boolean, -- 안내 글자를 보일지
	Text: string,
	Locked: boolean, -- 고정됨(빨강) 여부
	Marker: Vector2?, -- 표적 위 사각 표시의 화면 좌표(픽셀, 화면 원점 기준). nil = 표시 숨김
}

type ViewFields = {
	_janitor: Janitor.Janitor,
	_cfg: any, -- Config.AirLock
	_gui: ScreenGui,
	_label: TextLabel,
	_marker: Frame,
	_stroke: UIStroke,
	_layout: (({ [string]: GuiObject }) -> any)?,
	_destroyed: boolean,
}

local AirLockView = {}
AirLockView.__index = AirLockView

export type View = typeof(setmetatable({} :: ViewFields, AirLockView))

local GUI_NAME = "AirLockHud"
local LABEL_NAME = "AirLockText"
local MARKER_NAME = "AirLockMarker"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local LAYOUT_KEY = "AirLock.Text" -- HudLayout 요소 ID(묶음 AirLock, 이름 Text)

local function numberOf(tbl: any, key: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(type(value) == "number", "AirLockView: Config.AirLock.Ui." .. key .. " 는 숫자여야 한다")
	return value
end

local function colorOf(rgb: any, label: string): Color3
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"AirLockView: Config.AirLock.Ui." .. label .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 화면을 만든다. 처음에는 숨겨져 있고, 대기(yield)하지 않는다.
function AirLockView.new(options: Options): View
	local config: any = options.Config
	local cfg: any = if type(config) == "table" then config.AirLock else nil
	assert(type(cfg) == "table" and type(cfg.Ui) == "table", "AirLockView: Config.AirLock(Ui 포함)가 없다")
	local ui: any = cfg.Ui
	local janitor = Janitor.new()

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None -- 좌표 = 다른 보조 HUD(플레어·항공기 경고)와 같은 화면 원점
	janitor:Add(gui)

	local label = Instance.new("TextLabel")
	label.Name = LABEL_NAME
	label.Active = false
	label.BorderSizePixel = 0
	label.Font = FONT_BOLD
	label.Text = ""
	label.TextSize = numberOf(ui, "TextSize")
	label.TextScaled = true
	label.TextWrapped = false
	label.TextColor3 = colorOf(ui.TextColor, "TextColor")
	label.TextStrokeColor3 = colorOf(ui.StrokeColor, "StrokeColor")
	label.TextStrokeTransparency = numberOf(ui, "StrokeTransparency")
	label.BackgroundColor3 = colorOf(ui.BackgroundColor, "BackgroundColor")
	label.BackgroundTransparency = numberOf(ui, "BackgroundTransparency")
	label.Size = UDim2.fromOffset(numberOf(ui, "Width"), numberOf(ui, "Height"))
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, numberOf(ui, "CornerRadius"))
	corner.Parent = label
	local sizes = Instance.new("UITextSizeConstraint")
	sizes.MaxTextSize = numberOf(ui, "TextSize")
	sizes.MinTextSize = numberOf(ui, "MinTextSize")
	sizes.Parent = label
	label.Visible = false
	label.Parent = gui

	local marker = Instance.new("Frame")
	marker.Name = MARKER_NAME
	marker.Active = false
	marker.BackgroundTransparency = 1 -- 속이 빈 사각(테두리만)
	marker.BorderSizePixel = 0
	marker.AnchorPoint = Vector2.new(0.5, 0.5)
	local markerSize = numberOf(ui, "MarkerSize")
	marker.Size = UDim2.fromOffset(markerSize, markerSize)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = numberOf(ui, "MarkerThickness")
	stroke.Color = colorOf(ui.AcquiringColor, "AcquiringColor")
	stroke.Parent = marker
	marker.Visible = false
	marker.Parent = gui

	local player = Players.LocalPlayer
	local self: View = setmetatable({
		_janitor = janitor,
		_cfg = cfg,
		_gui = gui,
		_label = label,
		_marker = marker,
		_stroke = stroke,
		_layout = if player ~= nil then CoordinationLayout.new(config, player) else nil,
		_destroyed = false,
	}, AirLockView)

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	local previous = options.Parent:FindFirstChild(GUI_NAME)
	if previous ~= nil then
		previous:Destroy()
	end
	gui.Parent = options.Parent
	return self
end

-- 상태를 반영한다. 여러 번 불러도 안전하다(바뀐 값만 대입).
function AirLockView.Render(self: View, state: RenderState)
	if self._destroyed then
		return
	end
	local ui: any = self._cfg.Ui
	local label = self._label
	if label.Visible ~= state.Visible then
		label.Visible = state.Visible
	end
	if state.Visible then
		if label.Text ~= state.Text then
			label.Text = state.Text
		end
		local color = colorOf(if state.Locked then ui.LockedTextColor else ui.TextColor, "TextColor")
		if label.TextColor3 ~= color then
			label.TextColor3 = color
		end
		local layout = self._layout
		if layout ~= nil then
			layout({ [LAYOUT_KEY] = label })
		end
	elseif label.Text ~= "" then
		label.Text = ""
	end

	local marker = self._marker
	local point = state.Marker
	if point == nil then
		if marker.Visible then
			marker.Visible = false
		end
		return
	end
	local markerColor = colorOf(if state.Locked then ui.LockedColor else ui.AcquiringColor, "LockedColor")
	if self._stroke.Color ~= markerColor then
		self._stroke.Color = markerColor
	end
	marker.Position = UDim2.fromOffset(point.X, point.Y)
	if not marker.Visible then
		marker.Visible = true
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function AirLockView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._janitor:Cleanup()
end

return AirLockView
