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
		-- 가져오기에서 기록한 고정 부품 ID. 통짜 차체는 등록하지 않는다.
		Models = {
			Eq_Helicopter_03 = {
				{ Parts = { "p002" }, Axis = "Y", PivotOffsetZ = 0.04 }, -- 고정값(에셋): 로터 길이 대비 허브 위치
			},
			Eq_Helicopter_05 = {
				{ Parts = { "p069", "p070" }, Axis = "Y" }, -- 고정값(에셋)
				{ Parts = { "p064", "p065", "p066", "p067", "p068" }, Axis = "X" }, -- 고정값(에셋)
			},
			Eq_Helicopter_11 = {
				{ Parts = { "p002" }, Axis = "Y" }, -- 고정값(에셋)
				{ Parts = { "p003" }, Axis = "X" }, -- 고정값(에셋)
			},
			Eq_Helicopter_13 = {
				{ Parts = { "p010" }, Axis = "Y" }, -- 고정값(에셋)
				{ Parts = { "p004" }, Axis = "X" }, -- 고정값(에셋)
			},
			Eq_Helicopter_15 = {
				{ Parts = { "p003" }, Axis = "Y", PivotOffsetZ = -0.185 }, -- 고정값(에셋): 동축 상단 로터
				{ Parts = { "p002" }, Axis = "Y", PivotOffsetZ = -0.02475, Reverse = true }, -- 고정값(에셋): 동축 하단 로터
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
