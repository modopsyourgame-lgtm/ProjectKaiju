--!strict
return {
	ScanInterval = 0.25, -- 임시값 (초)
	Radius = { Ground = 850, Air = 1350 }, -- 임시값 (studs)
	PointsPerSecond = 1, -- 임시값
	DamageBonusFraction = 0.1, -- 고정값(사양)
	RadarWarning = {
		SoundId = "", -- 사용자가 지정할 에셋 ID
		Volume = 0.35, -- 임시값
	},
	GridScale = 1000, -- 고정값(사양): 000~999
	CoordinateProbeHeight = 900, -- 임시값 (studs): 지면 찾기 레이의 시작 고도
	CoordinateProbeDepth = 1500, -- 임시값 (studs): 지면 찾기 레이의 길이
	GridDivisions = 10, -- 임시값
	GridTextSize = 14, -- 임시값
	CompassHalfAngle = 60, -- 임시값 (도)
	CompassStep = 15, -- 임시값 (도)
	Map = {
		Width = 520, -- 임시값
		WaterSamples = 48, -- 임시값 (지도 해안과 강을 그리는 표본 격자)
		Padding = 8, -- 임시값
		HeadingHeight = 44, -- 임시값
		MarkerSize = 32, -- 임시값
		CloseWidth = 68, -- 임시값
		BackdropTransparency = 0.35, -- 임시값
	}, -- 임시값
	Hud = {
		ButtonWidth = 112, -- 임시값
		ButtonHeight = 44, -- 임시값
		MarkerWidth = 144, -- 임시값
		MarkerHeight = 26, -- 임시값
		Margin = 8, -- 임시값
		ControlTop = 54, -- 임시값
		ControlGap = 6, -- 임시값
	}, -- 임시값
	FireControl = {
		Gap = 3, -- 임시값 (px)
		InlineWidth = 132, -- 임시값 (px)
		InlineHeight = 23, -- 임시값 (px)
		TouchHeight = 32, -- 임시값 (px)
		TextSize = 12, -- 임시값 (px)
		CornerRadius = 4, -- 임시값 (px)
		MarkerSize = 28, -- 임시값 (px)
		MarkerEdge = 22, -- 임시값 (px)
		Margin = 8, -- 임시값
		CycleKey = "Tab",
		CyclePriority = 3000, -- 임시값
	}, -- 임시값
	Binoculars = {
		InitialZoom = 2.5, -- 임시값 (배)
		MouseSensitivity = 0.003, -- 임시값 (라디안/픽셀, 1배)
		FineTurnSpeed = 12, -- 임시값 (도/초, 1배)
		PitchLimit = 85, -- 임시값 (도)
		FocusDistance = 16, -- 임시값 (studs)
		FineKeys = { Left = "Left", Right = "Right", Up = "Up", Down = "Down" },
		WheelZoomFactor = 1.25, -- 임시값 (배/칸)
		MaxZoom = 20, -- 고정값(사양)
		MinZoom = 1, -- 고정값: 기본 시야의 배율
		NightBrightness = 0.12, -- 임시값
		NightContrast = 0.12, -- 임시값
		NightSaturation = -0.75, -- 임시값
		NightTint = { 156, 255, 177 }, -- 임시값
		ReticleSize = 23, -- 임시값 (px)
		ReticleText = "········ + ········",
		SendKey = "K",
		ProbeDistance = 2800, -- 임시값
		CameraAllowance = 64, -- 임시값 (studs): 3인칭 시점의 캐릭터와 카메라 사이 여유
		Width = 144, -- 임시값
		Height = 44, -- 임시값
		Margin = 8, -- 임시값
		TextStrokeTransparency = 0.35, -- 임시값
		StatusSeconds = 2, -- 임시값
	}, -- 임시값
	TextSize = 17, -- 임시값
	DisplayOrder = 44, -- 임시값
	MapDisplayOrder = 49, -- 임시값
	PanelColor = { 24, 26, 32 }, -- 임시값
	MapColor = { 58, 75, 62 }, -- 임시값
	WaterColor = { 46, 69, 94 }, -- 임시값
	GridColor = { 88, 110, 111 }, -- 임시값
	ButtonColor = { 46, 96, 150 }, -- 임시값
	WarningColor = { 255, 82, 82 }, -- 임시값
	TextColor = { 240, 240, 240 }, -- 임시값
}
