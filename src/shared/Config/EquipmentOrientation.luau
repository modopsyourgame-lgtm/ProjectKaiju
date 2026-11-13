--!strict
return {
	AxisRatio = 1.15, -- 임시값: 수평 경계 장축/단축 최소 비율
	CenterMargin = 0.07, -- 임시값: 중앙에서 떨어져야 단서로 채택하는 비율
	SampleBand = 0.012, -- 임시값: 폭 표본 구간의 반 너비
	InnerSample = 0.32, -- 임시값: 가운데 기준 길이 비율
	OuterSample = 0.44, -- 임시값: 가운데 기준 길이 비율
	TaperDifference = 0.15, -- 임시값: 양끝 폭 차이의 최소 비율
	GlassMaxLength = 0.34, -- 임시값: 유리로 볼 수 있는 길이 비율
	GlassMaxWidth = 0.70, -- 임시값: 유리로 볼 수 있는 폭 비율
	BarrelMinLength = 0.20, -- 임시값: 포신 후보의 최소 길이 비율
	BarrelMaxWidth = 0.23, -- 임시값: 포신 후보의 최대 폭 비율
	BarrelHeight = 0.53, -- 임시값: 포신 후보가 넘어야 하는 높이 비율
	BarrelTip = 0.42, -- 임시값: 포신 끝이 닿는 최소 길이 비율
}
