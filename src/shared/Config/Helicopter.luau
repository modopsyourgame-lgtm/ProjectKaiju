--!strict
return {
	Keys = {
		Ascend = { "LeftShift", "RightShift" },
		Descend = { "LeftControl", "RightControl" },
		YawLeft = { "Q", "A" },
		YawRight = { "E", "D" },
		PitchForward = { "W", "KeypadEight", "Up" },
		PitchBack = { "S", "KeypadFive", "Down" },
		RollLeft = { "A", "KeypadFour", "Left" },
		RollRight = { "D", "KeypadSix", "Right" },
		Gear = "G",
		CycleWeapon = "U",
		Fire = "Space",
		PreviousTarget = "KeypadSeven",
		NextTarget = "KeypadNine",
	},
	Rotors = {
		MotorName = "AircraftRotor",
		RevolutionsPerSecond = 7, -- 임시값: 최고 시각 회전 속도
		SpinUpSeconds = 2, -- 임시값: 시각 회전 가속·감속 시간
		-- 검증한 외형의 순서와 이름을 사용한다. 통짜 차체는 등록하지 않는다.
		Models = {
			Eq_Helicopter_05 = {
				{ Indices = { 69, 70 }, Name = "Union", Axis = "Y" }, -- 고정값(에셋)
				{ Indices = { 64, 65, 66, 67, 68 }, Name = "Part", Axis = "X" }, -- 고정값(에셋)
			},
			Eq_Helicopter_13 = {
				{ Indices = { 10 }, Name = "MeshPart", Axis = "Y" }, -- 고정값(에셋)
				{ Indices = { 4 }, Name = "MeshPart", Axis = "X" }, -- 고정값(에셋)
			},
		},
	},
	IdleSinkSpeed = 4, -- 임시값 (studs/초): 공중에서 상승·하강 입력이 없을 때의 침하 속도
	Gear = {
		Attribute = "LandingGearDown",
		PartAttribute = "LandingGear",
		PartNames = { LandingGear = true, GearLeft = true, GearRight = true, GearFront = true },
		Models = {
			Eq_Fighter_17 = { "Visual", "Arm", "Visual", "Arm", "Visual", "Arm" },
		},
	},
	Ui = {
		RefreshSeconds = 0.1, -- 임시값
		DisplayOrder = 42, -- 임시값
		KnobDiameter = 34, -- 임시값 (px)
		TextSize = 13, -- 임시값
		Background = { 52, 58, 72 }, -- 임시값
		Foreground = { 240, 240, 240 }, -- 임시값
		Transparency = 0.25, -- 임시값
		LeftLabel = "상승/하강 · 회전",
		RightLabel = "피치 · 롤",
		GearDown = "기어↓",
		GearUp = "기어↑",
		NextTarget = "목표→",
	},
}
