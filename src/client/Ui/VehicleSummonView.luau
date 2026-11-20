--!strict
-- [Roblox · 클라이언트] 차량 소환 화면(View). ScreenGui 를 코드로 만들고(에셋 불필요) VehicleUiState.SummonViewModel 대로 열기 버튼·소환 창을 그린다.
-- 판단은 하지 않는다: 무엇을 보여 줄지(ViewModel)는 Logic/VehicleUiState.summonCompute 가, 서버에 요청을 보내는 일은 VehicleController 가 한다.
-- 이 View 는 (1) 화면 구성 (2) 버튼 입력을 시그널로 알림 (3) PC/모바일 배율·배치 적용만 맡는다. 계약: docs/stages/stage-6a.md §3.9.
--
-- 화면 구성(아래로 갈수록 위에 그려진다):
--   ScreenGui "VehicleSummon"      (ResetOnSpawn=false, ScreenInsets=DeviceSafeInsets, DisplayOrder = Config.Ui.VehicleSummon.DisplayOrder)
--     UIScale                      Config.Platform.Mobile/Pc.UiScale
--     Backdrop                     창이 열려 있을 때만 보이는 어두운 막(뒤쪽 3D 화면으로 입력이 새지 않게 막고, 바깥을 누르면 닫는다)
--       Panel                      화면 가운데 패널. 위치·크기 = VehicleUiState.panelRect
--         Content                  세로 목록(제목 · 메시지 · 차량 줄 스크롤 · 아래 줄)
--           Title                  Strings.Vehicle.WindowTitle
--           Message                소환 결과 메시지(없으면 '현재 소환한 차량' 문구, 둘 다 없으면 빈 줄)
--           Scroll                 차량 줄 Row_<차량 ID>(Name·Desc·Status·Summon 버튼, 지금 소환한 차량은 외곽선) / 줄이 없으면 Empty 문구
--           Footer                 Hint(새 차량을 소환하면 이전 차량이 사라진다는 안내) · Close
--   ScreenGui "VehicleSummonOpen"  (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder = Config.Ui.VehicleSummon.OpenButtonDisplayOrder)
--     Hud                          화면 크기에 정확히 맞춘 투명한 틀(입력을 막지 않는다)
--       OpenButton                 위쪽 가운데 '차량 소환'. y = VehicleUiState.openButtonRect(괴수 선택 버튼과 같은 자리), x 는 가운데 정렬
--
-- 창을 ScreenInsets=DeviceSafeInsets 으로 두는 이유·Hud 틀을 두는 이유·열기 버튼을 CoreUISafeInsets 로 두는 이유는 MonsterSelectView 머리말과 같다.
-- 화면 크기는 SetLayout(실제 px)이 알려 준다. View 가 UIScale 배율로 나눈 "배율 적용 전 px" 로 VehicleUiState 에 넘긴다.
-- 입력은 전부 TextButton.Activated(마우스·터치 공통). 비활성 줄의 소환 버튼은 눌러도 아무 일도 없다(표시일 뿐, 판정은 서버).
-- 공개 신호(Util/Signal): OpenPressed · ClosePressed · SummonPressed(vehicleId)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local ItemDetailView = require(script.Parent:WaitForChild("ItemDetailView"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))

type ViewModel = VehicleUiState.SummonViewModel
type Row = VehicleUiState.Row

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. Ui(VehicleSummon·FactionSelect·MonsterSelect) / Platform / Strings 를 읽는다
}

export type ScreenSize = { w: number, h: number }

-- 차량 줄 하나(눌러서 상세를 여는 TextButton 틀(D-396) + 안쪽 글자 3개 + 소환 버튼 + 외곽선)
type RowView = {
	VehicleId: string,
	Frame: GuiObject,
	Name: TextLabel,
	Desc: TextLabel,
	Status: TextLabel,
	Button: TextButton,
	Stroke: UIStroke, -- 지금 소환해 둔 차량(IsCurrent) 외곽선
	CanSummon: boolean, -- 지금 소환 버튼을 눌러도 되는가
}

type ViewFields = {
	OpenPressed: Signal.Signal,
	ClosePressed: Signal.Signal,
	SummonPressed: Signal.Signal,

	_janitor: Janitor.Janitor,
	_gui: ScreenGui,
	_uiScale: UIScale,
	_backdrop: TextButton,
	_panel: Frame,
	_scroll: ScrollingFrame,
	_detail: ItemDetailView.View, -- 차량 줄을 누르면 목록 칸을 대신 차지하는 상세 페이지(D-396)
	_config: any, -- 집계 Config
	_title: TextLabel,
	_message: TextLabel,
	_empty: TextLabel,
	_hint: TextLabel,
	_closeButton: TextButton,
	_openGui: ScreenGui,
	_openScale: UIScale,
	_openHud: Frame,
	_openButton: TextButton,
	_ui: any, -- Config.Ui.VehicleSummon
	_uiAll: any, -- Config.Ui 전체
	_platform: any, -- Config.Platform
	_strings: any, -- Config.Strings.Vehicle
	_palette: { [string]: Color3 },
	_rows: { [string]: RowView },
	_rowCount: number, -- 마지막으로 Render 한 줄 수(패널 높이 계산)
	_vm: ViewModel?, -- 마지막으로 받은 ViewModel(창을 열 때 바로 그린다)
	_open: boolean, -- 창이 열려 있는가(SetOpen)
	_screen: ScreenSize?, -- SetLayout 이 알려 준 실제 화면 크기(px). 모르면 ScreenGui.AbsoluteSize
	_isTouch: boolean,
	_destroyed: boolean,
}

local VehicleSummonView = {}
VehicleSummonView.__index = VehicleSummonView

export type View = typeof(setmetatable({} :: ViewFields, VehicleSummonView))

local GUI_NAME = "VehicleSummon"
local OPEN_GUI_NAME = "VehicleSummonOpen"

local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local FONT_REGULAR = Enum.Font.Gotham

-- 레이아웃 구조 상수(게임플레이 수치가 아니다)
local TEXT_ROW_EXTRA = 6 -- px: 글자가 줄 상자 위아래에 딱 붙지 않게 하는 여유
local ROW_INNER = 6 -- px: 차량 줄 안쪽 여백
local GAP_COUNT = 3 -- 패널 안 항목(제목·메시지·줄 스크롤·아래 줄) 사이 간격 수(VehicleUiState.panelRect 와 같다)
local OUTLINE_THICKNESS = 2 -- px: 지금 소환한 차량 줄 외곽선

----------------------------------------------------------------------
-- Config 읽기 (모든 수치는 Config.Ui.VehicleSummon 에 있다)
----------------------------------------------------------------------

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	assert(type(value) == "number", "VehicleSummonView: Config.Ui.VehicleSummon." .. key .. " 는 숫자여야 한다")
	return value
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"VehicleSummonView: Config.Ui.VehicleSummon." .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return value[1], value[2]
end

local function colorOf(ui: any, key: string): Color3
	local rgb = ui[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"VehicleSummonView: Config.Ui.VehicleSummon." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function stringOf(strings: any, key: string): string
	local value = strings[key]
	assert(
		type(value) == "string",
		"VehicleSummonView: Config.Strings.Vehicle." .. key .. " 는 문자열이어야 한다"
	)
	return value
end

-- 모바일 판정(터치 가능 여부. FlightHudView 와 같은 규칙)에 따른 UI 배율. 값이 이상하면 1(배율 없음).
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

local function addCorner(parent: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function addPadding(parent: Instance, pixels: number)
	local padding = Instance.new("UIPadding")
	local inset = UDim.new(0, pixels)
	padding.PaddingTop = inset
	padding.PaddingBottom = inset
	padding.PaddingLeft = inset
	padding.PaddingRight = inset
	padding.Parent = parent
end

local function newLabel(name: string, font: Enum.Font, textSize: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = font
	label.TextSize = textSize
	label.TextColor3 = color
	label.Text = ""
	return label
end

local function newTextButton(
	name: string,
	font: Enum.Font,
	textSize: number,
	background: Color3,
	text: Color3
): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Font = font
	button.TextSize = textSize
	button.BackgroundColor3 = background
	button.TextColor3 = text
	button.Text = ""
	return button
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------

-- 지금 기준 화면 크기(UIScale 적용 전 px). SetLayout 이 알려 준 실제 크기 / 배율, 모르면 ScreenGui.AbsoluteSize / 배율. 모르면 nil.
local function logicalScreen(self: View): ScreenSize?
	local scale = self._uiScale.Scale
	if scale <= 0 then
		return nil
	end
	local screen = self._screen
	local width, height
	if screen ~= nil then
		width, height = screen.w, screen.h
	else
		local size = self._gui.AbsoluteSize
		width, height = size.X, size.Y
	end
	if width <= 0 or height <= 0 then
		return nil
	end
	return { w = width / scale, h = height / scale }
end

-- 막·Hud 틀을 화면 크기에 맞추고, 패널·줄 스크롤·열기 버튼의 자리를 정한다.
local function relayout(self: View)
	local scale = self._uiScale.Scale
	local openScale = self._openScale.Scale
	if scale <= 0 or openScale <= 0 then
		return
	end
	self._backdrop.Size = UDim2.fromScale(1 / scale, 1 / scale)
	self._openHud.Size = UDim2.fromScale(1 / openScale, 1 / openScale)
	local screen = logicalScreen(self)
	if screen == nil then
		return -- 아직 화면 크기를 모른다(부모에 붙기 전). 크기가 정해지면 AbsoluteSize 변경 신호나 SetLayout 이 다시 부른다.
	end
	local ui = self._ui

	-- 줄이 없어도 '소환할 차량이 없습니다' 문구가 들어갈 한 줄 자리를 둔다
	local rect = VehicleUiState.panelRect(ui, screen, math.max(1, self._rowCount))
	self._panel.Position = UDim2.fromOffset(rect.x, rect.y)
	self._panel.Size = UDim2.fromOffset(rect.w, rect.h)

	-- 줄 스크롤 높이 = 패널 높이 - (위아래 여백 + 항목 사이 간격 + 제목 + 메시지 + 아래 줄)
	local padding = numberOf(ui, "Padding")
	local _, closeHeight = pairOf(ui, "CloseButtonSize")
	local fixed = 2 * padding
		+ GAP_COUNT * padding
		+ numberOf(ui, "TitleHeight")
		+ numberOf(ui, "MessageHeight")
		+ closeHeight
	self._scroll.Size = UDim2.new(1, 0, 0, math.max(0, rect.h - fixed))

	-- 열기 버튼: 위쪽 가운데(x 는 가운데 정렬, y = 진영 변경 버튼·카운트다운 아래 — 괴수 선택 버튼과 같은 자리)
	local safeSize = self._openGui.AbsoluteSize
	local openScreen = if safeSize.X > 0 and safeSize.Y > 0
		then { w = safeSize.X / openScale, h = safeSize.Y / openScale }
		else screen
	local openRect = VehicleUiState.openButtonRect(self._uiAll, openScreen)
	self._openButton.AnchorPoint = Vector2.new(0.5, 0)
	self._openButton.Position = UDim2.new(0.5, 0, 0, openRect.y)
	self._openButton.Size = UDim2.fromOffset(openRect.w, openRect.h)
end

-- 플랫폼 배율을 다시 평가한다(블루투스 키보드 연결 등으로 바뀔 수 있다).
local function applyScale(self: View)
	local scale = computeScale(self._platform)
	if self._uiScale.Scale ~= scale then
		self._uiScale.Scale = scale
		self._openScale.Scale = scale
		relayout(self)
	end
end

----------------------------------------------------------------------
-- 차량 줄
----------------------------------------------------------------------

-- 줄 하나를 만든다(처음 Render 될 때 순서대로 한 번씩).
local function createRow(self: View, vehicleId: string): RowView
	local ui = self._ui
	local palette = self._palette
	local nameSize = numberOf(ui, "NameTextSize")
	local descSize = numberOf(ui, "DescTextSize")
	local nameRow = nameSize + TEXT_ROW_EXTRA
	local descRow = descSize + TEXT_ROW_EXTRA
	local buttonWidth, buttonHeight = pairOf(ui, "SummonButtonSize")
	local textWidth = UDim.new(1, -(buttonWidth + 3 * ROW_INNER)) -- 줄 너비에서 소환 버튼 칸을 뺀 글자 칸

	-- 줄 전체가 버튼이다: 누르면 상세 페이지가 열린다(안쪽 소환 버튼은 그 위에서 따로 입력을 받는다)
	local frame = newTextButton("Row_" .. vehicleId, FONT_REGULAR, descSize, palette.Row, palette.Text)
	frame.AutoButtonColor = false
	frame.Selectable = false
	frame.Size = UDim2.new(1, -numberOf(ui, "ScrollBarThickness"), 0, numberOf(ui, "RowHeight"))
	addCorner(frame, numberOf(ui, "CornerRadius"))

	local stroke = Instance.new("UIStroke")
	stroke.Color = palette.Text
	stroke.Thickness = OUTLINE_THICKNESS
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Enabled = false
	stroke.Parent = frame

	local name = newLabel("Name", FONT_BOLD, nameSize, palette.Text)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER)
	name.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, nameRow)
	name.Parent = frame

	local desc = newLabel("Desc", FONT_REGULAR, descSize, palette.Text)
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.TextTruncate = Enum.TextTruncate.AtEnd
	desc.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER + nameRow)
	desc.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, descRow)
	desc.Parent = frame

	local status = newLabel("Status", FONT_BOLD, descSize, palette.Text)
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextTruncate = Enum.TextTruncate.AtEnd
	status.Position = UDim2.fromOffset(ROW_INNER, ROW_INNER + nameRow + descRow)
	status.Size = UDim2.new(textWidth.Scale, textWidth.Offset, 0, descRow)
	status.Parent = frame

	local button = newTextButton("Summon", FONT_BOLD, numberOf(ui, "ButtonTextSize"), palette.Button, palette.Text)
	button.Text = stringOf(self._strings, "SummonButton")
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -ROW_INNER, 0.5, 0)
	button.Size = UDim2.fromOffset(buttonWidth, buttonHeight)
	addCorner(button, numberOf(ui, "CornerRadius"))
	button.Parent = frame

	-- '상세 ▸' 안내: 줄 오른쪽 위(소환 버튼 위쪽 여백)
	local hint = ItemDetailView.newHint(self._config, "DetailHint")
	hint.AnchorPoint = Vector2.new(1, 0)
	hint.Position = UDim2.new(1, -ROW_INNER, 0, 0)
	hint.Parent = frame

	local view: RowView = {
		VehicleId = vehicleId,
		Frame = frame,
		Name = name,
		Desc = desc,
		Status = status,
		Button = button,
		Stroke = stroke,
		CanSummon = false,
	}
	self._janitor:Add(button.Activated:Connect(function()
		-- 비활성(잠김·쿨다운·패드 없음·상태 전)이면 아무 일도 없다. 서버가 어차피 다시 검증하므로 이 검사는 편의다.
		if view.CanSummon and not self._destroyed then
			self.SummonPressed:Fire(vehicleId)
		end
	end))
	self._janitor:Add(frame.Activated:Connect(function()
		-- 잠긴 차량도 상세는 볼 수 있다(해금하기 전에 보는 것이 목적이다)
		if not self._destroyed then
			self._detail:Show(nil, vehicleId, {
				Text = button.Text,
				Enabled = view.CanSummon,
				Press = function()
					if view.CanSummon and not self._destroyed then
						self.SummonPressed:Fire(vehicleId)
					end
				end,
			})
		end
	end))
	frame.Parent = self._scroll
	return view
end

-- 목록이 다시 그려졌다: 열려 있는 상세 페이지의 소환 버튼을 줄 버튼과 맞추고, 그 차량 줄이 사라졌으면 닫는다.
local function refreshDetail(self: View)
	local id = self._detail:SelectedId()
	if id == nil then
		return
	end
	local view = self._rows[id]
	if view == nil then
		self._detail:Hide()
		return
	end
	self._detail:SetAction({
		Text = view.Button.Text,
		Enabled = view.CanSummon,
		Press = function()
			if view.CanSummon and not self._destroyed then
				self.SummonPressed:Fire(id)
			end
		end,
	})
end

local function applyRow(self: View, view: RowView, row: Row)
	local palette = self._palette
	view.CanSummon = row.CanSummon
	setText(view.Name, row.Name)
	setText(view.Desc, row.Desc)
	setText(view.Status, row.StatusText)

	setColor(view.Frame, if row.CanSummon then palette.Row else palette.RowDisabled)
	local textColor = if row.CanSummon then palette.Text else palette.TextDisabled
	for _, target in { view.Name, view.Desc, view.Status } do
		setTextColor(target, textColor)
	end
	setColor(view.Button, if row.CanSummon then palette.Button else palette.ButtonDisabled)
	setTextColor(view.Button, textColor)
	if view.Button.AutoButtonColor ~= row.CanSummon then
		view.Button.AutoButtonColor = row.CanSummon -- 누를 수 없는 버튼은 마우스를 올려도 반응하지 않는다
	end
	if view.Stroke.Enabled ~= row.IsCurrent then
		view.Stroke.Enabled = row.IsCurrent
	end
end

-- Rows(차량 목록 순서)와 실제 줄을 맞춘다: 없으면 만들고, 순서·내용을 갱신하고, 사라진 것은 지운다.
local function syncRows(self: View, rows: { Row })
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		local view = self._rows[row.VehicleId]
		if view == nil then
			view = createRow(self, row.VehicleId)
			self._rows[row.VehicleId] = view
		end
		if view.Frame.LayoutOrder ~= index then
			view.Frame.LayoutOrder = index
		end
		applyRow(self, view, row)
		seen[row.VehicleId] = true
	end
	for vehicleId, view in self._rows do
		if not seen[vehicleId] then
			view.Frame:Destroy()
			self._rows[vehicleId] = nil
		end
	end
	refreshDetail(self)
end

-- 열려 있을 때 창 안쪽(제목·메시지·줄·안내)을 ViewModel 대로 채운다.
local function applyPanel(self: View, vm: ViewModel)
	if #vm.Rows ~= self._rowCount then
		self._rowCount = #vm.Rows
		relayout(self)
	end
	setText(self._title, stringOf(self._strings, "WindowTitle"))
	setText(self._closeButton, stringOf(self._strings, "CloseButton"))
	setText(self._hint, vm.HintText)

	-- 결과 메시지가 있으면 그것(실패는 오류 색), 없으면 현재 소환한 차량, 둘 다 없으면 빈 줄
	local message = vm.MessageText or vm.CurrentText or ""
	setText(self._message, message)
	setTextColor(
		self._message,
		if vm.MessageText ~= nil and vm.MessageIsError then self._palette.Error else self._palette.Text
	)

	syncRows(self, vm.Rows)
	setText(self._empty, stringOf(self._strings, "Empty"))
	setVisible(self._empty, #vm.Rows == 0)
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 화면을 만든다. 처음에는 전부 숨겨져 있고 Render 가 열기 버튼을, SetOpen 이 창을 보인다. 대기(yield)하지 않는다.
function VehicleSummonView.new(options: Options): View
	local config: any = options.Config
	local uiAll: any = if type(config) == "table" then config.Ui else nil
	local ui: any = if type(uiAll) == "table" then uiAll.VehicleSummon else nil
	local platform: any = if type(config) == "table" then config.Platform else nil
	local strings: any = if type(config) == "table" and type(config.Strings) == "table"
		then config.Strings.Vehicle
		else nil
	assert(type(ui) == "table", "VehicleSummonView: Config.Ui.VehicleSummon 이 없다")
	assert(type(platform) == "table", "VehicleSummonView: Config.Platform 이 없다")
	assert(type(strings) == "table", "VehicleSummonView: Config.Strings.Vehicle 이 없다")

	local palette: { [string]: Color3 } = {
		Panel = colorOf(ui, "PanelColor"),
		Row = colorOf(ui, "RowColor"),
		RowDisabled = colorOf(ui, "RowDisabledColor"),
		Button = colorOf(ui, "ButtonColor"),
		ButtonDisabled = colorOf(ui, "ButtonDisabledColor"),
		Text = colorOf(ui, "TextColor"),
		TextDisabled = colorOf(ui, "TextDisabledColor"),
		Error = colorOf(ui, "ErrorTextColor"),
	}
	local padding = numberOf(ui, "Padding")
	local cornerRadius = numberOf(ui, "CornerRadius")
	local buttonTextSize = numberOf(ui, "ButtonTextSize")
	local descTextSize = numberOf(ui, "DescTextSize")
	local closeWidth, closeHeight = pairOf(ui, "CloseButtonSize")
	local openWidth, openHeight = pairOf(ui, "OpenButtonSize")

	local janitor = Janitor.new()
	local initialScale = computeScale(platform)

	-- 소환 창: 막 → 패널
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false -- 캐릭터가 다시 태어나도 남아 있어야 한다
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	janitor:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = initialScale
	uiScale.Parent = gui

	-- 막은 버튼이라서 (1) 막 뒤의 3D 화면으로 클릭·터치가 새지 않게 입력을 먹고 (2) 바깥을 누르면 닫는다.
	local backdrop = newTextButton("Backdrop", FONT_REGULAR, descTextSize, Color3.new(0, 0, 0), palette.Text)
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
	backdrop.BackgroundTransparency = numberOf(ui, "BackdropTransparency")
	backdrop.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	backdrop.Visible = false
	backdrop.Parent = gui

	-- 패널도 입력을 먹는다(Active): 패널 안쪽의 빈 곳을 눌러도 막으로 전달되어 닫히지 않게.
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.BackgroundColor3 = palette.Panel
	panel.BorderSizePixel = 0
	panel.Active = true
	addCorner(panel, cornerRadius)
	panel.Parent = backdrop

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Size = UDim2.fromScale(1, 1)
	content.Parent = panel
	addPadding(content, padding)

	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, padding)
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.Parent = content

	local title = newLabel("Title", FONT_BOLD, numberOf(ui, "TitleTextSize"), palette.Text)
	title.LayoutOrder = 1
	title.Size = UDim2.new(1, 0, 0, numberOf(ui, "TitleHeight"))
	title.Parent = content

	local message = newLabel("Message", FONT_REGULAR, descTextSize, palette.Text)
	message.LayoutOrder = 2
	message.Size = UDim2.new(1, 0, 0, numberOf(ui, "MessageHeight"))
	message.TextTruncate = Enum.TextTruncate.AtEnd
	message.Parent = content

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.LayoutOrder = 3
	scroll.Size = UDim2.fromScale(1, 0) -- 높이는 relayout 이 정한다
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Active = true
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = numberOf(ui, "ScrollBarThickness")
	scroll.Parent = content

	-- 상세 페이지(D-396): 차량 줄을 누르면 이 줄 목록 칸(같은 LayoutOrder)을 대신 차지한다.
	local detail = ItemDetailView.new({ Slot = scroll, Config = config })
	janitor:Add(detail)

	local rowList = Instance.new("UIListLayout")
	rowList.SortOrder = Enum.SortOrder.LayoutOrder
	rowList.Padding = UDim.new(0, numberOf(ui, "RowGap"))
	rowList.Parent = scroll

	-- 줄이 없을 때 문구(줄과 같은 목록에 들어가므로 LayoutOrder 를 맨 앞으로 둔다)
	local empty = newLabel("Empty", FONT_REGULAR, descTextSize, palette.TextDisabled)
	empty.LayoutOrder = 0
	empty.Size = UDim2.new(1, 0, 0, numberOf(ui, "RowHeight"))
	empty.Visible = false
	empty.Parent = scroll

	-- 아래 줄: 안내(왼쪽, 남는 너비)·닫기(오른쪽)
	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.LayoutOrder = 4
	footer.BackgroundTransparency = 1
	footer.BorderSizePixel = 0
	footer.Size = UDim2.new(1, 0, 0, closeHeight)
	footer.Parent = content

	local hint = newLabel("Hint", FONT_REGULAR, descTextSize, palette.TextDisabled)
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.TextWrapped = true
	hint.TextTruncate = Enum.TextTruncate.AtEnd
	hint.Size = UDim2.new(1, -(closeWidth + padding), 1, 0)
	hint.Parent = footer

	local closeButton = newTextButton("Close", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.fromScale(1, 0)
	closeButton.Size = UDim2.fromOffset(closeWidth, closeHeight)
	addCorner(closeButton, cornerRadius)
	closeButton.Parent = footer

	-- 열기 버튼: 소환 창과 별도의 ScreenGui(표시 순서가 달라서 상점·클랜 모달 뒤로 간다)
	local openGui = Instance.new("ScreenGui")
	openGui.Name = OPEN_GUI_NAME
	openGui.ResetOnSpawn = false
	openGui.DisplayOrder = numberOf(ui, "OpenButtonDisplayOrder")
	openGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	openGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	janitor:Add(openGui)

	local openScale = Instance.new("UIScale")
	openScale.Scale = initialScale
	openScale.Parent = openGui

	local openHud = Instance.new("Frame")
	openHud.Name = "Hud"
	openHud.BackgroundTransparency = 1
	openHud.BorderSizePixel = 0
	openHud.Active = false
	openHud.Size = UDim2.fromScale(1, 1) -- 배율 보정은 relayout 이 한다
	openHud.Parent = openGui

	local openButton = newTextButton("OpenButton", FONT_BOLD, buttonTextSize, palette.Button, palette.Text)
	openButton.Size = UDim2.fromOffset(openWidth, openHeight)
	openButton.Visible = false
	addCorner(openButton, cornerRadius)
	openButton.Parent = openHud

	local self: View = setmetatable({
		OpenPressed = Signal.new(),
		ClosePressed = Signal.new(),
		SummonPressed = Signal.new(),

		_janitor = janitor,
		_gui = gui,
		_uiScale = uiScale,
		_backdrop = backdrop,
		_panel = panel,
		_scroll = scroll,
		_detail = detail,
		_config = config,
		_title = title,
		_message = message,
		_empty = empty,
		_hint = hint,
		_closeButton = closeButton,
		_openGui = openGui,
		_openScale = openScale,
		_openHud = openHud,
		_openButton = openButton,
		_ui = ui,
		_uiAll = uiAll,
		_platform = platform,
		_strings = strings,
		_palette = palette,
		_rows = {},
		_rowCount = 0,
		_vm = nil,
		_open = false,
		_screen = nil,
		_isTouch = false,
		_destroyed = false,
	}, VehicleSummonView)

	janitor:Add(closeButton.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(backdrop.Activated:Connect(function()
		if self._open and not self._destroyed then
			self.ClosePressed:Fire()
		end
	end))
	janitor:Add(openButton.Activated:Connect(function()
		if not self._destroyed then
			self.OpenPressed:Fire()
		end
	end))
	-- 화면 크기가 바뀌면 다시 맞춘다(이벤트가 있을 때만 실행된다).
	janitor:Add(openGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))
	janitor:Add(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(self)
	end))

	for _, signal in { self.OpenPressed, self.ClosePressed, self.SummonPressed } do
		janitor:Add(function()
			signal:DisconnectAll()
		end)
	end

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	for _, name in { GUI_NAME, OPEN_GUI_NAME } do
		local previous = options.Parent:FindFirstChild(name)
		if previous ~= nil then
			previous:Destroy()
		end
	end
	gui.Parent = options.Parent
	openGui.Parent = options.Parent
	relayout(self)
	return self
end

-- 화면 크기(실제 px)와 터치 여부를 알린다(처음과 화면 크기가 바뀔 때). View 가 배율로 나눠서 쓴다.
function VehicleSummonView.SetLayout(self: View, screen: ScreenSize, isTouch: boolean)
	if self._destroyed then
		return
	end
	self._screen = { w = screen.w, h = screen.h }
	self._isTouch = isTouch
	applyScale(self)
	relayout(self)
end

-- ViewModel 대로 열기 버튼을 갱신하고, 창이 열려 있으면 창 안쪽도 갱신한다. 여러 번 불러도 안전하고(바뀐 값만 반영), 매번 Instance 를 새로 만들지 않는다.
function VehicleSummonView.Render(self: View, vm: ViewModel)
	if self._destroyed then
		return
	end
	applyScale(self)
	self._vm = vm
	setText(self._openButton, vm.ButtonText)
	setVisible(self._openButton, vm.ButtonVisible)
	if self._open then
		applyPanel(self, vm)
	end
end

-- 창을 열거나 닫는다. 열 때는 마지막으로 받은 ViewModel 로 바로 그린다.
function VehicleSummonView.SetOpen(self: View, open: boolean)
	if self._destroyed then
		return
	end
	self._open = open
	if not open then
		self._detail:Hide() -- 창을 닫으면 상세 페이지도 닫는다
	end
	setVisible(self._backdrop, open)
	if open and self._vm ~= nil then
		applyPanel(self, self._vm)
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 이후 호출은 무시된다.
function VehicleSummonView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._open = false
	self._janitor:Cleanup()
	table.clear(self._rows)
end

return VehicleSummonView
