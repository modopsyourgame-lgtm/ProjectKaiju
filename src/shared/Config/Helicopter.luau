--!strict
return {
	Keys = {
		Ascend = { "W" },
		Descend = { "S" },
		YawLeft = {},
		YawRight = {},
		PitchForward = { "KeypadEight", "Up" },
		PitchBack = { "KeypadFive", "Down" },
		RollLeft = { "A", "KeypadFour", "Left" },
		RollRight = { "D", "KeypadSix", "Right" },
		Gear = "G",
		CycleWeapon = "E",
		Fire = "Space",
		PreviousTarget = "KeypadSeven",
		NextTarget = "KeypadNine",
	},
	Gear = {
		Attribute = "LandingGearDown",
		PartAttribute = "LandingGear",
		PartNames = { LandingGear = true, GearLeft = true, GearRight = true, GearFront = true },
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
