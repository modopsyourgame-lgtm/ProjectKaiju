--!strict
return {
	Price = {
		Rifle = { 800, 1500, 2700, 4100, 6500 }, -- 임시값
		Apc = { 1000, 2000, 3400, 5000, 7300 }, -- 임시값
		Tank = { 1200, 2500, 4200, 6200, 9000 }, -- 임시값
		Artillery = { 1200, 2500, 4200, 6200, 9000 }, -- 임시값
		Helicopter = { 1400, 2800, 4800, 6800, 9800 }, -- 임시값
		Launcher = { 1600, 3800, 6500, 9500 }, -- 임시값
		Radar = { 1600, 3700, 6100, 9000 }, -- 임시값
		Ship = { 1600, 3500, 5500, 7500, 9500, 12500 }, -- 임시값
		Bomber = { 2000, 3800, 5900, 8600, 12000 }, -- 임시값
		Fighter = { 2500, 4500, 6500, 8500, 11500, 15000 }, -- 고정값(사양)
	},
	Health = { 0.72, 0.84, 1, 1.15, 1.32, 1.5 }, -- 임시값
	Speed = { 0.66, 0.74, 0.82, 0.88, 0.94, 1 }, -- 임시값
	ShipSpeed = { 0.55, 0.62, 0.90, 1, 1.53, 1.67 }, -- 임시값: 함종별 기본 속도 차이 반영
	Damage = { 0.72, 0.84, 1, 1.14, 1.28, 1.42 }, -- 임시값
	RadarRange = { 0.72, 0.86, 1, 1.12, 1.25, 1.38 }, -- 임시값
	MaxTriangles = { Rifle = 15000, Vehicle = 40000, Ship = 80000 }, -- 임시값
	MaxParts = { Rifle = 30, Vehicle = 150, Ship = 300 }, -- 임시값: 외형 원본의 BasePart 수 상한
	Decoration = { MaxRelativeExtent = 0.16, MaxVolumeRatio = 0.002 }, -- 임시값: 같은 재질·색에서 덜어낼 작은 장식의 크기 상한
	Detail = {
		CoarseMaxParts = 6, -- 임시값: 원거리 외형은 원래 색의 큰 파트만 남긴다(고정점 별도).
		EnterDistance = 340, -- 임시값 (studs): 이 거리 안으로 들어오면 상세 외형 후보
		ExitDistance = 400, -- 임시값 (studs): 상세 외형을 유지하는 최대 거리
		RefreshSeconds = 0.25, -- 임시값 (초): 카메라 거리와 파트 예산 재평가 간격
		MaxLiveParts = 1500, -- 임시값: 클라이언트 한 명의 상세/간략 외형과 모든 고정점 합계 상한
	},
	Resize = {
		Reference = {
			Launcher = { 8, 6, 18 }, -- 임시값: 길쭉한 수송·발사차량 외형 기준(studs)
			Radar = { 9, 10, 18 }, -- 임시값: 안테나 높이를 포함한 레이더 외형 기준(studs)
		},
		WindowThickness = 0.15, -- 임시값 (studs): 외피에 맞춘 창문 판정 두께
		WindowNames = { Eq_Fighter_17 = { Windows = true } }, -- 원본에서 확인한 F-22 캐노피 부품
		YawById = { Eq_Fighter_17 = 90, Eq_Launcher_10 = 180 }, -- 임시값 (도): 로컬 원본의 전방을 -Z로 맞춘다.
	},
	TabOrder = {
		"Rifle",
		"Apc",
		"Tank",
		"Artillery",
		"Helicopter",
		"Launcher",
		"Radar",
		"Ship",
		"Bomber",
		"Fighter",
		"CivilVehicle",
		"CivilWeapon",
	},
	-- 구형 스폰 경로의 범용 군 장비도 이미 검증된 같은 분류의 외형을 쓴다.
	BaseAppearances = {
		Mil_Tank_T1 = "Eq_Tank_04",
		Mil_Apc_T1 = "Eq_Apc_04",
		Mil_Artillery_T1 = "Eq_Artillery_06",
		Mil_MissileLauncher_T1 = "Eq_Launcher_10",
		Mil_RadarTruck_T1 = "Eq_Radar_06",
		Mil_Heli_T1 = "Eq_Helicopter_05",
		Mil_Fighter_T1 = "Eq_Fighter_17",
		Mil_Bomber_T1 = "Eq_Bomber_15",
		Mil_Destroyer_T1 = "Eq_Ship_05",
		Mil_Battleship_T1 = "Eq_Ship_08",
		Mil_Carrier_T1 = "Eq_Ship_11",
	},
	LegacyGroups = {
		Mil_Apc_T1 = "Apc",
		Mil_Tank_T1 = "Tank",
		Mil_Artillery_T1 = "Artillery",
		Mil_Heli_T1 = "Helicopter",
		Mil_MissileLauncher_T1 = "Launcher",
		Mil_RadarTruck_T1 = "Radar",
		Mil_PatrolPlane_T1 = "Radar",
		Mil_Destroyer_T1 = "Ship",
		Mil_Battleship_T1 = "Ship",
		Mil_Carrier_T1 = "Ship",
		Mil_Bomber_T1 = "Bomber",
		Mil_Fighter_T1 = "Fighter",
	},
	Labels = {
		Rifle = "총",
		Apc = "장갑차",
		Tank = "전차",
		Artillery = "자주포",
		Helicopter = "헬기",
		Launcher = "미사일",
		Radar = "레이더",
		Ship = "함선",
		Bomber = "폭격기",
		Fighter = "전투기",
		CivilVehicle = "민간 차량",
		CivilWeapon = "무기",
	},
	StageLabel = "단계 %d",
	SupportLabel = "지원 장비",
	BaseStage = "기본형",
	SummonLabel = "소환 %s",
	FarmedLabel = "파밍 획득",
	ModsLabel = "개조 부품",
	CreditsWidth = 100, -- 임시값 (px)
	Compact = {
		MaxScreenHeight = 400, -- 임시값 (px): 낮은 안전 영역에서 접은 헤더를 쓴다
		Padding = 8, -- 임시값 (px)
		HeaderHeight = 44, -- 임시값 (px)
		TabHeight = 44, -- 임시값 (px)
		MessageHeight = 24, -- 임시값 (px)
		TitleTextSize = 22, -- 임시값 (px)
	},
	CreditsLabel = "모델 크레딧",
	EquipRifle = "장착",
	RifleEquipped = "군 소총을 장착했습니다",
	RifleUnavailable = "지금은 이 소총을 장착할 수 없습니다",
	Preview = "미리보기",
	PreviewUnavailable = "플레이스홀더 외형",
	PreviewHeight = 132, -- 임시값 (px)
	PreviewCamera = { 1.35, 0.85, -1.65 }, -- 임시값: 크기 대비 카메라 위치
	TabWidth = 128, -- 임시값 (px)
}
