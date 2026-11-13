--!strict
return {
	ScaleTolerance = 0.003, -- 임시값: 원본과 사본 파트의 균일 배율 오차
	UpDotTolerance = 0.999, -- 임시값: 서로 같은 위쪽 축으로 인정하는 내적
	MinMatches = 2, -- 임시값: 여러 파트 모델의 독립 일치 표본 최소 수
	ConsensusFraction = 0.9, -- 임시값: 방향 복원에 필요한 일치 표본 비율
}
