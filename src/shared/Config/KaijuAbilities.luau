--!strict
return {
	-- stud 환산은 Config.EquipmentDimensions의 캐릭터 키를 공유한다.
	BodySize = {
		Land = { Axis = 2, Meters = 50 }, -- 고정값(사양)
		Sea = { Axis = 3, Meters = 120 }, -- 고정값(사양)
		Air = { Axis = 1, Meters = 80 }, -- 고정값(사양)
		Veil = { Axis = 2, Meters = 80 }, -- 고정값(사양)
	},
	Key = "Q",
	SubmergeKey = "Z",
	Tick = 0.1, -- 임시값 (초)
	Tier2Reach = 1.25, -- 임시값: 거리·범위·지속시간
	Charge = { Cooldown = 18, Distance = 160, Duration = 0.8, Radius = 28, Damage = 135, Pieces = 24 }, -- 임시값
	Wrap = { Cooldown = 24, Range = 135, Duration = 5, Interval = 1, Damage = 160 }, -- 임시값
	Submerge = { Cooldown = 1, Depth = 12, Speed = 1.45, RadarRange = 0.45 }, -- 임시값
	Dive = { Cooldown = 22, MinAltitude = 90, Radius = 105, Damage = 230, Duration = 0.7, Pieces = 26 }, -- 임시값
	Slam = { Cooldown = 20, Radius = 80, Damage = 160, Duration = 6, Interval = 1, Burn = 36, Pieces = 18 }, -- 임시값
	Spikes = { Cooldown = 14, Range = 220, ConeDegrees = 65, Shots = 9, Damage = 45 }, -- 임시값
	ReefWaterRegen = 1.5, -- 고정값(사양)
	Emp = { Cooldown = 25, Radius = 160, Duration = 6 }, -- 임시값
	EmpHudHz = 26, -- 임시값: HUD 흔들림 계수
	EmpHudSwing = 3, -- 임시값 (도)
	Phase = { Cooldown = 24, Duration = 5, Transparency = 0.58 }, -- 임시값
	VeilClearance = 8, -- 임시값 (studs)
	Mimic = {
		Cooldown = 30, -- 고정값(사양), 초
		Transition = 2, -- 고정값(사양), 초
		Shirt = 0, -- 임시값: 민간인 상의 에셋 슬롯
		Pants = 0, -- 임시값: 민간인 하의 에셋 슬롯
		AllyLabelRange = 150, -- 임시값: 괴수에게만 보이는 아군 이름표 거리(studs)
	},
	Fx = {
		Duration = 0.55, -- 임시값 (초)
		Thickness = 1, -- 임시값 (studs)
	},
	Animation = {
		GaitHz = 1.2, -- 임시값
		WalkThreshold = 1, -- 임시값 (studs/초)
		Swing = 28, -- 임시값 (도)
		RingVelocity = 75, -- 임시값 (도/초)
		ActionDuration = 0.55, -- 임시값 (초)
		BlendRate = 8, -- 임시값 (1/초)
		StrideHeightRatio = 0.35, -- 임시값: 몸 키 대비 보폭
		BodyBob = 0.006, -- 임시값: 몸 키 대비 이동 상하폭
		IdleBob = 0.002, -- 임시값: 부유형 호흡 상하폭
		BodyRoll = 2, -- 임시값
		SwimYaw = 4, -- 임시값 (도)
		AttackPitch = 9, -- 임시값
		AttackReach = 0.025, -- 임시값 (도, 몸 길이 비율)
		PhaseOffset = 1.57, -- 임시값 (라디안): 여러 다리 파동 간격
	},
	Segmentation = {
		MaxTriangles = 19000, -- 고정값(사양): 개별 메시
		SeamTolerance = 1e-6, -- 임시값: 원본 크기 대비 GLB 중복 정점 거리
		CenterLane = 0.22, -- 임시값: 몸 중심으로 보는 반폭 비율
		Low = 0.42, -- 임시값: 다리가 있는 아래 영역 비율
		Behind = -0.22, -- 임시값: 꼬리가 있는 뒤 영역 비율
		CoreFraction = 0.35, -- 임시값: 핵심 부품과 주변 부품 구분
	},
}
