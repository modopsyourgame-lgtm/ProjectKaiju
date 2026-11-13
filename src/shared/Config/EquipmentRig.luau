--!strict
return {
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
