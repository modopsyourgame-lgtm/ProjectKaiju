--!strict
return {
	Enabled = true,
	MouseAim = true,
	MouseFlight = true,
	FighterKeys = true,
	SmoothChaseBases = { Mil_Bomber_T1 = true },
	FighterChasePitch = -8, -- 임시값 (도): 기체 뒤에서 바라보는 기본 각도
	Sensitivity = 0.003, -- 임시값 (라디안/픽셀)
	PitchLimit = 75, -- 임시값 (도)
	FollowResponse = 5, -- 임시값 (1/초)
	TurnResponse = 3, -- 임시값 (1/초)
	CameraDistanceRatio = 1.5, -- 임시값: 몸 대각선 대비 거리
	CameraMinDistance = 22, -- 임시값 (studs)
	CameraHeightRatio = 0.2, -- 임시값
	ScopeFov = 24, -- 임시값 (도)
	AircraftScopeFov = 42, -- 임시값 (도)
	ScopeArm = 26, -- 임시값 (px)
	ScopeGap = 3, -- 임시값 (px)
	ScopeKey = "LeftShift",
	ScopeAlternateKey = "RightShift",
	CursorKey = "LeftAlt",
}
