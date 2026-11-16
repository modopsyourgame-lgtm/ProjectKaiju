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
		IdleHz = 0.48, -- 임시값 (Hz)
		FlapHz = 0.85, -- 임시값 (Hz)
		SwimHz = 0.45, -- 임시값 (Hz)
		Swing = 36, -- 임시값 (도)
		RingVelocity = 75, -- 임시값 (도/초)
		Melee = { Windup = 0.09, Strike = 0.08, Recover = 0.35, Pitch = -15, Reach = 0.045, Lift = 0 }, -- 임시값
		BlendRate = 8, -- 임시값 (1/초)
		PoseRate = 18, -- 임시값 (1/초)
		TurnSpeed = 2.2, -- 임시값: 이 각속도에서 최대 기울기 (rad/s)
		StrideHeightRatio = 0.3, -- 임시값: 몸 키 대비 보폭
		BodyBob = 0.018, -- 임시값: 몸 높이 대비 보행 상하폭
		IdleBob = 0.003, -- 임시값: 몸 높이 대비 대기 상하폭
		HoverBob = 0.016, -- 임시값: 몸 높이 대비 부유 상하폭
		GaitPitch = 4, -- 임시값 (도)
		BodyRoll = 5, -- 임시값 (도)
		SwimYaw = 9, -- 임시값 (도)
		Bank = 19, -- 임시값 (도)
		ClimbPitch = 14, -- 임시값 (도)
		PhaseOffset = 1.05, -- 임시값 (라디안)
		ChainSwing = 0.6, -- 임시값: 끝 관절 각도 배율
		Recoil = 0.33, -- 임시값: 공격 준비 시 반대 방향으로 당기는 정도
		HingeInset = 0.42, -- 임시값: 부위 중심부터 경계까지 크기 대비 기본 관절 거리 상한
		Profiles = {
			Charge = {
				Gait = 1, -- 임시값
				Weight = 1.15, -- 임시값
				Action = { Windup = 0.12, Strike = 0.25, Recover = 0.48, Pitch = -16, Reach = 0.062, Lift = -0.018 }, -- 임시값
			}, -- 임시값
			Wrap = {
				Gait = 0.9, -- 임시값
				Weight = 1, -- 임시값
				Swim = true,
				Action = {
					Windup = 0.16, -- 임시값
					Strike = 0.32, -- 임시값
					Recover = 0.55, -- 임시값
					Pitch = -10, -- 임시값
					Reach = 0.022, -- 임시값
					Lift = 0.035, -- 임시값
					Yaw = 15, -- 임시값
				},
			}, -- 임시값
			Dive = {
				Gait = 1.05, -- 임시값
				Weight = 0.9, -- 임시값
				Wings = true,
				Action = { Windup = 0.15, Strike = 0.28, Recover = 0.5, Pitch = -33, Reach = 0.035, Lift = -0.038 }, -- 임시값
			}, -- 임시값
			Slam = {
				Gait = 0.67, -- 임시값
				Weight = 1.35, -- 임시값
				Action = { Windup = 0.21, Strike = 0.14, Recover = 0.55, Pitch = -24, Reach = 0.02, Lift = -0.034 }, -- 임시값
			}, -- 임시값
			Spikes = {
				Gait = 1.2, -- 임시값
				Weight = 0.8, -- 임시값
				Swim = true,
				Action = { Windup = 0.24, Strike = 0.1, Recover = 0.43, Pitch = 16, Reach = -0.018, Lift = 0.023 }, -- 임시값
			}, -- 임시값
			Emp = {
				Gait = 0.8, -- 임시값
				Weight = 0.7, -- 임시값
				Hover = true,
				Action = { Windup = 0.23, Strike = 0.12, Recover = 0.58, Pitch = 8, Reach = 0, Lift = 0.046, Roll = 15 }, -- 임시값
			}, -- 임시값
			Phase = {
				Gait = 0.72, -- 임시값
				Weight = 0.65, -- 임시값
				Hover = true,
				Action = {
					Windup = 0.16, -- 임시값
					Strike = 0.22, -- 임시값
					Recover = 0.57, -- 임시값
					Pitch = -12, -- 임시값
					Reach = 0.032, -- 임시값
					Lift = 0.028, -- 임시값
					Yaw = 19, -- 임시값
				},
			}, -- 임시값
			Mimic = {
				Gait = 1.38, -- 임시값
				Weight = 1.22, -- 임시값
				Action = { Windup = 0.24, Strike = 0.42, Recover = 0.7, Pitch = -19, Reach = 0, Lift = -0.04 }, -- 임시값
			}, -- 임시값
		},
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
