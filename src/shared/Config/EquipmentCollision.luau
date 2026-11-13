--!strict
return {
	MaxBoxes = 8, -- 임시값: 차량 하나의 충돌·피격 근사 상자 상한
	SplitSteps = 8, -- 임시값: 빈 공간을 줄이는 분할 후보 수
	MinVolumeGain = 0.000001, -- 임시값: 분할 중단 체적
	MinThickness = 0.02, -- 임시값 (보관 외형 studs): 평면 표본의 최소 두께
	MaxAxisError = 0.1, -- 고정값(사양): 원본 외형 경계 대비 축별 허용 차이
	MeasurementEpsilon = 0.00001, -- 임시값: 경계 직렬화 반올림 허용치
	ScanSteps = 20, -- 임시값: Studio 표면 측정 격자 간격 수
	ScanMargin = 1, -- 임시값 (studs): 경계 밖 레이 시작 거리
}
