--!strict
-- [Roblox · 클라이언트] 항공기 경고 문구·소리 화면(D-395). 계약: docs/DECISIONS.md D-395, 설정 Config.AircraftWarning(Ui·Kinds), 문구 Config.Strings.AircraftWarning, 판단 Logic/AircraftWarning.
-- ScreenGui "AircraftWarningHud" 하나에 TextLabel "AircraftWarningText" 하나를 둔다: 켜진 경고 문구를 Order 순서(왼쪽부터)로 Ui.Separator 를 끼워 한 줄에 모두 보인다(여러 경고가 겹쳐도 문구는 전부 보인다).
--   빨간 글자 + 어두운 바탕 + 검은 테두리. 글자는 줄 폭에 맞게 줄어든다(TextScaled, 최대 Ui.TextSize·최소 Ui.MinTextSize). 경고가 없으면 숨는다. 입력을 받지 않는다(Active = false — 마우스·터치가 그대로 아래로 간다).
-- 소리: SoundId 가 올바른 경고에만 Sound 인스턴스를 만든다(Sound "<종류>Sound", ScreenGui 아래 — 위치 없는 화면 소리). 비어 있으면 Sound 를 만들지 않고 PlaySound/StopSound 는 아무 일도 하지 않는다(오류·경고 로그 없음).
--   재생은 pcall 로 감싼다(잘못된 소리 ID 가 화면을 막지 않게). 한 번에 하나만 내는 것은 판단(Logic/AircraftWarning.step)이 정하고 여기서는 시키는 대로 멈추고 낸다.
-- 판단은 하지 않는다: 무엇을 보일지(문구)·무슨 소리를 낼지는 AircraftWarningController 가 Logic 으로 정하고, 자리는 HudLayout 의 빈자리 탐색(Ui/CoordinationLayout, 요소 "AircraftWarning.Text", 장면 MilitaryAircraft·MilitaryHelicopter)이 정한다.
-- 공개: AircraftWarningView.new({ Parent, Config }) → View / View:Render(texts) / View:PlaySound(kind) / View:StopSound(kind) / View:StopAllSounds() / View:HasSound(kind) / View:Destroy().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AircraftWarning = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftWarning"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local CoordinationLayout = require(script.Parent:WaitForChild("CoordinationLayout"))

export type Options = {
	Parent: Instance, -- ScreenGui 를 넣을 곳(보통 LocalPlayer.PlayerGui)
	Config: any, -- 집계 Config. AircraftWarning(Ui·Kinds)과 CoordinationLayout 이 읽는 HUD 설정
}

type ViewFields = {
	_janitor: Janitor.Janitor,
	_cfg: any, -- Config.AircraftWarning
	_gui: ScreenGui,
	_label: TextLabel,
	_sounds: { [string]: Sound },
	_layout: (({ [string]: GuiObject }) -> any)?, -- Ui/CoordinationLayout 이 만든 자리 맞춤
	_destroyed: boolean,
}

local AircraftWarningView = {}
AircraftWarningView.__index = AircraftWarningView

export type View = typeof(setmetatable({} :: ViewFields, AircraftWarningView))

local GUI_NAME = "AircraftWarningHud"
local LABEL_NAME = "AircraftWarningText"
local FONT_BOLD = Enum.Font.GothamBold -- 한글 글자는 Roblox 가 대체 글꼴로 그린다.
local LAYOUT_KEY = "AircraftWarning.Text" -- HudLayout 요소 ID(묶음 AircraftWarning, 이름 Text)

local function numberOf(tbl: any, key: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(
		type(value) == "number",
		"AircraftWarningView: Config.AircraftWarning.Ui." .. key .. " 는 숫자여야 한다"
	)
	return value
end

local function colorOf(rgb: any, label: string): Color3
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"AircraftWarningView: Config.AircraftWarning.Ui." .. label .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

-- 화면을 만든다. 처음에는 숨겨져 있고, 대기(yield)하지 않는다.
function AircraftWarningView.new(options: Options): View
	local config: any = options.Config
	local cfg: any = if type(config) == "table" then config.AircraftWarning else nil
	assert(
		type(cfg) == "table" and type(cfg.Ui) == "table",
		"AircraftWarningView: Config.AircraftWarning(Ui 포함)가 없다"
	)
	local ui: any = cfg.Ui
	assert(
		type(ui.Separator) == "string",
		"AircraftWarningView: Config.AircraftWarning.Ui.Separator 는 문자열이어야 한다"
	)
	local janitor = Janitor.new()

	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.ResetOnSpawn = false
	gui.DisplayOrder = numberOf(ui, "DisplayOrder")
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None -- 좌표 = 다른 보조 HUD(플레어·발사 준비)와 같은 화면 원점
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
	-- 글자 크기 범위(TextScaled 가 이 안에서 줄 폭에 맞춘다)
	local sizes = Instance.new("UITextSizeConstraint")
	sizes.MaxTextSize = numberOf(ui, "TextSize")
	sizes.MinTextSize = numberOf(ui, "MinTextSize")
	sizes.Parent = label
	label.Visible = false
	label.Parent = gui

	-- 소리: 올바른 SoundId 가 있는 경고만 Sound 를 만든다
	local sounds: { [string]: Sound } = {}
	local kinds: any = cfg.Kinds
	if type(kinds) == "table" then
		for kind, entry in kinds do
			local uri = if type(entry) == "table" then AircraftWarning.soundUri(entry.SoundId) else nil
			if uri ~= nil then
				local sound = Instance.new("Sound")
				sound.Name = kind .. "Sound"
				sound.SoundId = uri
				sound.Looped = entry.Looped == true -- D-400: 연속음(고정 경고)은 이어서 반복한다. 끊는 것은 StopSound 뿐
				if type(entry.Volume) == "number" then
					sound.Volume = entry.Volume
				end
				sound.Parent = gui
				sounds[kind] = sound
			end
		end
	end

	local player = Players.LocalPlayer
	local self: View = setmetatable({
		_janitor = janitor,
		_cfg = cfg,
		_gui = gui,
		_label = label,
		_sounds = sounds,
		_layout = if player ~= nil then CoordinationLayout.new(config, player) else nil,
		_destroyed = false,
	}, AircraftWarningView)

	-- 같은 이름의 낡은 화면이 남아 있으면(스튜디오에서 스크립트 재실행 등) 정리하고 붙인다.
	local previous = options.Parent:FindFirstChild(GUI_NAME)
	if previous ~= nil then
		previous:Destroy()
	end
	gui.Parent = options.Parent
	return self
end

-- 문구를 반영한다. texts = 왼쪽부터 보일 문구들. 비어 있으면 숨긴다. 여러 번 불러도 안전하다(바뀐 값만 대입).
function AircraftWarningView.Render(self: View, texts: { string })
	if self._destroyed then
		return
	end
	local label = self._label
	local visible = #texts > 0
	if label.Visible ~= visible then
		label.Visible = visible
	end
	if not visible then
		if label.Text ~= "" then
			label.Text = ""
		end
		return
	end
	local text = table.concat(texts, self._cfg.Ui.Separator)
	if label.Text ~= text then
		label.Text = text
	end
	local layout = self._layout
	if layout ~= nil then
		layout({ [LAYOUT_KEY] = label })
	end
end

-- 그 종류의 소리가 있는가(SoundId 가 올바르게 채워져 Sound 를 만들었는가)
function AircraftWarningView.HasSound(self: View, kind: string): boolean
	return self._sounds[kind] ~= nil
end

-- 그 종류의 소리를 처음부터 낸다. 소리가 없으면(SoundId 비어 있음) 아무 일도 없다. 재생 실패는 삼킨다(화면에 영향 없음).
function AircraftWarningView.PlaySound(self: View, kind: string)
	local sound = if self._destroyed then nil else self._sounds[kind]
	if sound == nil then
		return
	end
	pcall(function()
		sound.TimePosition = 0
		sound:Play()
	end)
end

-- 그 종류의 소리를 멈춘다. 소리가 없으면 아무 일도 없다.
function AircraftWarningView.StopSound(self: View, kind: string)
	local sound = if self._destroyed then nil else self._sounds[kind]
	if sound == nil then
		return
	end
	pcall(function()
		sound:Stop()
	end)
end

function AircraftWarningView.StopAllSounds(self: View)
	for kind in self._sounds do
		self:StopSound(kind)
	end
end

-- 화면과 모든 연결을 정리한다(Janitor). 소리도 멈추고 지운다. 이후 호출은 무시된다.
function AircraftWarningView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self:StopAllSounds()
	self._destroyed = true
	self._janitor:Cleanup()
end

return AircraftWarningView
