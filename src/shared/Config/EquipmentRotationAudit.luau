--!strict
return {
	AxisMisalignmentDegrees = 10, -- 고정값(사양)
	AxisConfidence = 0.05, -- 임시값: 거의 원형인 분포는 방향 확정 불가
	HighConfidence = 0.7, -- 임시값
	MediumConfidence = 0.2, -- 임시값
	BottomMargin = 0.1, -- 임시값: 중앙 높이의 애매한 단서 제외
	MinimumBottomClues = 2, -- 임시값: 서로 일치하는 하부 단서
	BottomNames = { "wheel", "track", "tire", "keel" },
}
