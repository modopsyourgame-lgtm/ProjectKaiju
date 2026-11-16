--!strict
return {
	Measured = { -- 로컬 모델에서 분리 부품의 경계를 측정한 회전축
		Eq_Tank_04 = {
			Groups = {
				{
					Turret = { "p009" },
					Barrel = { "p001" },
					YawPivot = { 0.000479, -0.002346, 0.065613 }, -- 고정값(모델 측정)
					PitchPivot = { 0.001953, 0.053180, -0.071809 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Tank_06 = {
			Groups = {
				{
					Turret = { "p004" },
					Barrel = { "p001" },
					YawPivot = { -0.001254, 0.022765, 0.088115 }, -- 고정값(모델 측정)
					PitchPivot = { -0.001254, 0.069165, -0.046463 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Tank_10 = {
			Groups = {
				{
					Turret = { "p002" },
					Barrel = { "p003" },
					YawPivot = { 0.006854, -0.032812, -0.165176 }, -- 고정값(모델 측정)
					PitchPivot = { -0.000029, 0.006167, -0.042279 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Artillery_11 = {
			Groups = {
				{
					Turret = { "p003" },
					Barrel = { "p005" },
					YawPivot = { -0.004911, -0.029870, 0.274041 }, -- 고정값(모델 측정)
					PitchPivot = { 0.007139, 0.036749, 0.262841 }, -- 고정값(모델 측정)
				},
			},
		},
	},
	PartAttribute = "EquipmentPartId",
	Groups = { Tank = true, Apc = true, Artillery = true, Ship = true },
	MaxGroups = 16, -- 임시값: 외형 하나의 독립 회전 중심 수
	MaxParts = 300, -- 임시값: 저장 검증 한도
	MaxPivotOffset = 2, -- 임시값: 원본 최대 수평 길이에 대한 비율
	BarrelRatio = 5, -- 임시값: 포신 길이 / 두께
	BarrelMinLength = 0.12, -- 임시값: 전체 길이에 대한 최소 포신 길이
	BarrelMaxLength = 0.65, -- 임시값
	BarrelMaxWidth = 0.08, -- 임시값
	AboveHull = 0.55, -- 임시값: 바닥 기준 최소 높이 비율
	CenterLane = 0.15, -- 임시값: 중앙 포신의 가로 편차 / 차체 폭
	AttachmentMargin = 0.05, -- 임시값: 포탑 부속의 경계 여유 / 전체 길이
	TurretMinWidth = 0.25, -- 임시값: 차체 폭 대비 포탑 폭
	TurretMaxWidth = 0.85, -- 임시값
	RingAspect = 1.5, -- 임시값: 포탑 링 수평 두 축 비율 상한
	NearRoot = 0.25, -- 임시값: 포신 뿌리와 포탑 중심 거리 / 전체 길이
	AmbiguityRatio = 1.6, -- 임시값: 두 후보의 거리가 비슷하면 자동 적용하지 않는다
}
