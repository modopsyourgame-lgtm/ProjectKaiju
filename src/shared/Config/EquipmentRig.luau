--!strict
return {
	Measured = { -- 로컬 모델에서 분리 부품의 경계를 측정한 회전축
		Eq_Apc_02 = {
			Groups = {
				{
					Turret = { "p001" },
					Barrel = { "p007" },
					YawPivot = { -0.000992, 0.158644, 0.010411 }, -- 고정값(모델 측정)
					PitchPivot = { -0.000992, 0.153686, 0.010411 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Apc_07 = {
			Groups = {
				{
					Turret = { "p004" },
					Barrel = { "p005" },
					YawPivot = { 0.000472, 0.128851, 0.128379 }, -- 고정값(모델 측정)
					PitchPivot = { -0.003776, 0.118939, 0.176993 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Apc_13 = {
			Groups = {
				{
					Turret = { "p002" },
					Barrel = { "p016" },
					YawPivot = { 0, 0.125180, 0.056443 }, -- 고정값(모델 측정)
					PitchPivot = { 0.006706, 0.108415, 0.117356 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Artillery_02 = {
			Groups = {
				{
					Turret = { "p004", "p011" },
					Barrel = { "p002", "p009", "p015" },
					YawPivot = { -0.021007, 0.046683, 0.166308 }, -- 고정값(모델 측정)
					PitchPivot = { -0.023342, 0.031511, 0.166308 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Artillery_04 = {
			Groups = {
				{
					Turret = {},
					Barrel = { "p001" },
					YawPivot = { -0.025813, 0.071552, 0.139480 }, -- 고정값(모델 측정)
					PitchPivot = { -0.025813, 0.071552, 0.139480 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Artillery_09 = {
			Groups = {
				{
					Turret = { "p008", "p009", "p011" },
					Barrel = { "p001" },
					YawPivot = { 0.176130, 0.036156, -0.289245 }, -- 고정값(모델 측정)
					PitchPivot = { 0.176130, 0.041321, 0.003099 }, -- 고정값(모델 측정)
				},
				{
					Turret = { "p015", "p018", "p023" },
					Barrel = { "p022" },
					YawPivot = { -0.176646, 0.036156, -0.289245 }, -- 고정값(모델 측정)
					PitchPivot = { -0.176646, 0.041321, 0.003099 }, -- 고정값(모델 측정)
				},
			},
		},
		Eq_Artillery_10 = {
			Groups = {
				{
					Turret = { "p008" },
					Barrel = { "p011" },
					YawPivot = { 0.001001, 0.142196, -0.014019 }, -- 고정값(모델 측정)
					PitchPivot = { 0, 0.101139, 0.121667 }, -- 고정값(모델 측정)
				},
			},
		},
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
	-- D-391: 무장이 없는 장비(항모: 장비 데이터 Weapons 가 비어 있고 TurretPart 도 없다)는 포탑 지정 대상이 아니다. F8 포탑 지정·검사·미지정 목록에서 뺀다.
	-- 장비 데이터와 맞는지는 tests/unit/vehicle/turret_barrel_parts.spec 이 확인한다.
	NoTurret = { "Eq_Ship_11", "Eq_Ship_13", "Eq_Ship_14", "Eq_Ship_15" }, -- 임시값(목록)
	MaxGroups = 16, -- 임시값: 외형 하나의 독립 회전 중심 수
	MaxParts = 300, -- 임시값: 저장 검증 한도
	MaxPivotOffset = 2, -- 임시값: 원본 최대 수평 길이에 대한 비율
	Muzzle = { -- D-387: 탄 발사 위치·방향 시험(tests/unit/vehicle/turret_muzzle_geometry.spec)
		MaxTipError = 0.05, -- 임시값 (studs): 서버가 정한 발사 위치와 클라이언트 외형 포신 끝(회전 반영)의 허용 거리
		MaxAxisAngle = 8, -- 임시값 (도): 발사 방향과 외형 포신 방향의 허용 각도
	},
	-- D-388: 지정된 포신 검사(tools/vehicle/auditModels, tests/unit/vehicle/turret_barrel_parts.spec)
	Barrel = {
		MinElongation = 1.5, -- 임시값: 방향을 맞춘 뒤 포신 부품들의 앞뒤 길이 / 폭·높이 중 큰 값의 최솟값
		-- 사용자가 지정한 대로 반영했지만 검사 기준(포신 끝이 앞, 발사 방향 허용 각도)을 넘는 외형. 눈으로 확인해 방향 보정을 정할 때까지 검사에서 빼고 시험이 목록을 출력한다(D-389).
		ReviewNeeded = { "Eq_Apc_05", "Eq_Ship_05" }, -- 임시값(목록)
		-- 포탑·포신이 한 메시로 붙은 의심 검사(tools/vehicle/lib/MergedBarrel, D-389): 방향을 맞춘 부품 경계 상자 기준
		Merged = {
			MinRatio = 1.3, -- 임시값: 앞뒤 길이 / 폭·높이 중 큰 값의 최솟값(이보다 작으면 포탑처럼 둥근 덩어리)
			MaxRatio = 4, -- 임시값: 이 이상이면 포신만 있는 가는 부품
			MinHullFraction = 0.2, -- 임시값: 부품 앞뒤 길이가 차체 길이에서 차지하는 최소 비율
			MinHeightFraction = 0.5, -- 임시값: 부품 중심이 차체 높이의 이 비율 이상(위쪽)
			HullVolumeFraction = 0.3, -- 임시값: 가장 큰 부품 부피의 이 비율 이상이면 차체로 보고 뺀다
			TurretRatio = 1.5, -- 임시값: 포탑 지정이 있는 외형에서 포탑 부품 경계 상자 길이/굵기가 이 이상이면 참고 목록에 낸다
		},
	},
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
