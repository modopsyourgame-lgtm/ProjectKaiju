--!strict
-- [Config 섹션: Monster] 5a단계 괴수 기반의 모든 수치: 계열 기본값 × 서식지 배율 × 업그레이드 효과, 바다형 물/육지 규칙, 재생, 근접 공격, 몸·카메라, 선택 시간, 밸런스 목표.
-- 순수 규칙: Logic/{MonsterStats,Habitat,MonsterMelee,MonsterSelectState,MonsterHudState}. 서버 창구: MonsterService. 계약: docs/stages/stage-5a.md §4. 결정: D-103~D-117.
-- 전부 임시값이다(플레이 테스트하며 조정). 표의 키는 Names.Upgrade·Data/Unlocks/Monsters 의 Family("Bio"|"NonBio")·Habitat("Land"|"Sea"|"Air")·Tier 와 같은 문자열/숫자다.
-- 상위 괴수(Tier 2~)는 Data/Unlocks/Monsters 에 항목을 넣고 아래 Tier 표에 같은 번호의 행을 추가하면 된다(코드 수정 없음).
--
-- ■ 능력치 공식(Logic/MonsterStats.compute): 값 = Family[계열] × Tier[번호] × Habitat[서식지] × Environment(서식지·환경) × Upgrade(레벨)
--   능력치 키(Stat): MaxHealth WalkSpeed RegenPerSecond DetectionRange AttackDamage AttackRate AttackRange (AttackCooldown 은 Family 의 기본 초 ÷ AttackRate)
--
-- ■ 한눈에 보는 비교(Tier 1, 업그레이드 0, 환경 중립 기준. 괄호는 생물형 육지를 1.0 으로 본 비율)
--   괴수              체력           속도        재생/초     감지(studs)   공격력   공격속도  사거리
--   Bio_Land_T1       60000 (1.00)   36  (1.00)  120 (1.00)  400 (1.00)    90       1.0       30
--   Bio_Sea_T1  물    84000 (1.40)   54  (1.50)  120 (1.00)  400 (1.00)    90       1.4       36     ← 물에서 우월
--   Bio_Sea_T1  육지  60000 (1.00)   36  (1.00)   30 (0.25)  400 (1.00)    90       0.4       36     ← 공격속도 크게 느림 + 재생 1/4 + 주기적 체력 감소
--   Bio_Air_T1        45000 (0.75)   50.4(1.40)   96 (0.80)  480 (1.20)    72       1.0       30     ← 속도 위주(비행은 5b)
--   NonBio_Land_T1    39000 (0.65)   29  (0.80)  360 (3.00) 1000 (2.50)    90       1.0       30
--   NonBio_Sea_T1 물  54600 (0.91)   43.5(1.21)  360 (3.00) 1000 (2.50)    90       1.4       36
--   NonBio_Sea_T1 육지 39000 (0.65)  29  (0.80)   90 (0.75) 1000 (2.50)    90       0.4       36     ← 육지 재생 1/4 로 드레인(약 292/초)을 못 이김
--   NonBio_Air_T1     29250 (0.49)   40.6(1.13)  288 (2.40) 1200 (3.00)    72       1.0       30

return {
	----------------------------------------------------------------------
	-- 계열 기본값(Tier 1, 육지형 배율 1.0 기준의 절대값). 사양: 생물형 = 체력 높음·속도 빠름·감지 좁음 / 비생물형 = 체력 비교적 낮음·재생 높음·속도 비교적 느림·감지 매우 넓음.
	-- 비생물형 값은 생물형의 체력 약 0.65·속도 0.8·재생 3.0·감지 2.5 배(D-104).
	----------------------------------------------------------------------
	Family = {
		Bio = {
			MaxHealth = 60000, -- 임시값 (체력): 소총 인간 30명이 계속 쏘면 약 40초(BalanceTarget 이 검사)
			WalkSpeed = 36, -- 임시값 (studs/초): 인간 기본 16 의 약 2.25배(몸이 크다)
			RegenPerSecond = 120, -- 임시값 (체력/초): 최대 체력의 0.2%/초. 소총 인간 5명이 쏴도 못 죽일 만큼은 된다
			DetectionRange = 400, -- 임시값 (studs): 5b 감지 공유가 쓴다. 좁음
			AttackDamage = 90, -- 임시값 (체력): 인간(HumanMaxHealth 100) 한두 번에 쓰러진다
			AttackCooldown = 1.2, -- 임시값 (초): AttackRate 1.0 일 때의 공격 간격
		},
		NonBio = {
			MaxHealth = 39000, -- 임시값 (체력): 생물형의 0.65
			WalkSpeed = 29, -- 임시값 (studs/초): 생물형의 0.8
			RegenPerSecond = 360, -- 임시값 (체력/초): 생물형의 3배
			DetectionRange = 1000, -- 임시값 (studs): 생물형의 2.5배(매우 넓음)
			AttackDamage = 90, -- 임시값 (체력)
			AttackCooldown = 1.2, -- 임시값 (초)
		},
	},

	-- Tier 배율. 키 = Data/Unlocks/Monsters 의 Tier(양의 정수). 상위 괴수는 행을 추가한다(없는 Tier 의 괴수는 MonsterStats 가 UnknownTier 로 거절).
	Tier = {
		[1] = {
			MaxHealth = 1.0, -- 임시값
			WalkSpeed = 1.0, -- 임시값
			RegenPerSecond = 1.0, -- 임시값
			DetectionRange = 1.0, -- 임시값
			AttackDamage = 1.0, -- 임시값
			AttackRate = 1.0, -- 임시값
			AttackRange = 1.0, -- 임시값
		},
		[2] = {
			MaxHealth = 1.4, -- 고정값(사양)
			WalkSpeed = 1.4, -- 고정값(사양)
			RegenPerSecond = 1.4, -- 고정값(사양)
			DetectionRange = 1.4, -- 고정값(사양)
			AttackDamage = 1.4, -- 고정값(사양)
			AttackRate = 1.4, -- 고정값(사양)
			AttackRange = 1.4, -- 고정값(사양)
		},
	},

	----------------------------------------------------------------------
	-- 서식지 배율(항상 적용). 육지형 = 균형형(전부 1.0). 항공형 = 속도 위주(5a 에서는 비행 없이 지상 이동에 이 배율을 적용, 비행은 5b).
	-- 바다형은 여기서 1.0 이고 물/육지 상태 배율은 아래 Environment 가 곱한다.
	----------------------------------------------------------------------
	Habitat = {
		Land = {
			MaxHealth = 1.0, -- 임시값
			WalkSpeed = 1.0, -- 임시값
			RegenPerSecond = 1.0, -- 임시값
			DetectionRange = 1.0, -- 임시값
			AttackDamage = 1.0, -- 임시값
			AttackRate = 1.0, -- 임시값
			AttackRange = 1.0, -- 임시값
		},
		Sea = {
			MaxHealth = 1.0, -- 임시값
			WalkSpeed = 1.0, -- 임시값
			RegenPerSecond = 1.0, -- 임시값
			DetectionRange = 1.0, -- 임시값
			AttackDamage = 1.0, -- 임시값
			AttackRate = 1.0, -- 임시값
			AttackRange = 1.2, -- 임시값: 바다형은 몸이 길다
		},
		Air = {
			MaxHealth = 0.75, -- 임시값
			WalkSpeed = 1.4, -- 임시값: 속도 위주
			RegenPerSecond = 0.8, -- 임시값
			DetectionRange = 1.2, -- 임시값
			AttackDamage = 0.8, -- 임시값
			AttackRate = 1.0, -- 임시값
			AttackRange = 1.0, -- 임시값
		},
	},

	----------------------------------------------------------------------
	-- 서식지별 환경 상태 규칙(Logic/Habitat). 지금은 바다형만 있다. 물 = MapService.isNavigable(x, z) (바다 + 항행 기준 폭 이상의 강. 육지·좁은 강은 물이 아니다).
	-- 상태: Water(물) / Land(육지·항행 불가 강) / Neutral(물 의존 없는 서식지, 맵 정보가 없을 때). 표에 없는 Stat 키는 1.0.
	-- 우월 체력 배율은 MaxHealth 를 바꾸며 체력 비율을 유지한다(D-106).
	----------------------------------------------------------------------
	Environment = {
		Sea = {
			Water = {
				MaxHealth = 1.4, -- 임시값: 물에서 체력 우월
				WalkSpeed = 1.5, -- 임시값: 물에서 속도 우월
				AttackRate = 1.4, -- 임시값: 물에서 공격속도 우월
			},
			Land = {
				AttackRate = 0.4, -- 임시값: 육지에서 공격속도가 크게 느려진다(사양)
				RegenPerSecond = 0.25, -- 임시값: 육지에서는 재생이 1/4 로 줄어 드레인을 이기지 못한다(안 그러면 비생물형 재생 360/초가 드레인 약 292/초를 이겨 육지에서 안 죽는다)
			},
			-- 육지 상태가 연속으로 Interval 초 지속될 때마다 최대 체력의 Fraction 만큼 CombatService.applyDamage(Kind = "Environment", 공격자 없음)로 깎는다.
			-- 물 상태가 되면 누적 시간이 0 으로 돌아간다. 사망·킬 크레딧은 4단계 경로 그대로(창 안의 마지막 가해 인간에게 킬).
			DrainInterval = 2, -- 임시값 (초)
			DrainFraction = 0.015, -- 임시값 (최대 체력 비율): 최대 체력 60000 이면 한 번에 900. 육지 재생 배율 0.25 와 함께 순감: 생물형 약 420/초(약 2.4분), 비생물형 약 200/초(약 3.2분). 업그레이드 최대에서도 드레인 > 재생(monsterstats_balance.spec 이 검사)
		},
	},

	-- 환경 판정·드레인 도는 간격(서버 Heartbeat 한 곳에서 간격별 누적기로 돈다)
	EnvTickInterval = 0.5, -- 임시값 (초)

	----------------------------------------------------------------------
	-- 육지 괴수 물 건너기(D-379, Logic/Wading). 육지형은 강·수로·호수를 걸어서 건너고(속도 감소), 바다는 해안 얕은 띠까지만 들어가며 그 너머 깊은 바다는 금지(서버가 마지막 안전 위치로 되돌린다).
	-- 바다형·항공형·함선 규칙은 바꾸지 않는다. 판정은 EnvTickInterval 마다 한다.
	----------------------------------------------------------------------
	Wading = {
		Enabled = true, -- 임시값(불리언)
		Habitats = { Land = true }, -- 임시값: 규칙이 적용되는 서식지(육지형만)
		RiverSpeed = 0.6, -- 임시값: 강·수로·호수 안 걷는 속도 배율
		SeaShallowSpeed = 0.5, -- 임시값: 바다 얕은 띠 안 걷는 속도 배율
		SeaShoreBand = 80, -- 임시값 (studs): 해안에서 이 거리 안의 바다까지만 들어갈 수 있다(깊이는 해안에서 ShoreRampWidth 만에 최대가 되므로 이 띠의 깊이는 최대 약 16)
		SurfaceMargin = 6, -- 임시값 (studs): 발이 수면보다 이만큼 이상 높으면(다리 위·점프) 물에 든 것이 아니다
	},

	----------------------------------------------------------------------
	-- 재생(서버 Heartbeat 한 곳). 사양: 재생이 있다. Delay 0 = 지연 없이 연속 회복(D-105, 사용자가 바꿀 수 있음).
	----------------------------------------------------------------------
	Regen = {
		Delay = 0, -- 임시값 (초): 마지막 피격(체력이 줄어든 것을 감지) 뒤 이 시간이 지나야 회복을 시작한다. 0 이면 지연 없음
		TickInterval = 0.25, -- 임시값 (초): 회복 틱 간격
		MaxStep = 1, -- 임시값 (초): 한 틱에 반영하는 경과 시간 상한(서버 멈춤 뒤 한꺼번에 폭주 회복 방지)
	},

	----------------------------------------------------------------------
	-- 업그레이드 효과(레벨당). 최대 레벨은 Config.Shop.Upgrades[업그레이드].MaxLevel 을 쓴다(여기에 따로 두지 않는다).
	-- 배율 = 1 + PerLevel × 레벨(선형). 키 = Names.Upgrade 값.
	----------------------------------------------------------------------
	UpgradeEffect = {
		MaxHealth = { Stat = "MaxHealth", PerLevel = 0.06 }, -- 임시값: 최대 레벨 10 에서 ×1.6
		DetectionRange = { Stat = "DetectionRange", PerLevel = 0.10 }, -- 임시값: 최대 레벨 5 에서 ×1.5
		Regen = { Stat = "RegenPerSecond", PerLevel = 0.08 }, -- 임시값: 최대 레벨 10 에서 ×1.8
	},

	----------------------------------------------------------------------
	-- 근접 공격. 부채꼴 = 괴수 루트에서 조준 방향(수평 투영) 기준 반각 AngleDegrees/2 안, 수평 거리 ≤ 사거리 + 대상 반경, |높이 차| ≤ VerticalReach.
	----------------------------------------------------------------------
	Melee = {
		Range = 30, -- 임시값 (studs): AttackRange 배율이 곱해진다
		AngleDegrees = 110, -- 임시값 (도): 부채꼴 전체 각도
		CleaveCap = 6, -- 임시값 (명): 한 번에 맞는 대상 상한(가까운 순)
		VerticalReach = 40, -- 임시값 (studs): 루트 기준 위아래 허용 높이(몸이 커서 발 밑의 인간도 맞힌다)
		TargetRadius = 2, -- 임시값 (studs): 대상(인간) 몸 반경 가정
		CooldownTolerance = 0.15, -- 임시값 (비율 0~1): 마지막 공격 뒤 쿨다운 × (1 - 이 값) 이상 지나면 받는다(지연 지터 여유)
		DirectionLengthTolerance = 0.05, -- 임시값: 방향 벡터 길이가 1 ± 이 값 안이어야 한다
		MinHorizontal = 0.01, -- 임시값: 조준 방향의 수평 성분이 이보다 작으면(거의 수직) 캐릭터가 바라보는 방향으로 대신한다
	},

	----------------------------------------------------------------------
	-- 몸체(서버가 만드는 Model: Assets 의 회색 박스 + HumanoidRootPart + Humanoid). 몸 크기는 Assets/Monsters 의 6개 명세가 정한다(D-109).
	----------------------------------------------------------------------
	Body = {
		HipClearance = 0.5, -- 임시값 (studs): 몸 바닥을 지면에서 띄우는 여유(HipHeight 에 더한다)
		SpawnClearance = 3, -- 임시값 (studs): 스폰 때 지면(수면)에서 더 띄워 떨어뜨리는 높이
		JumpPower = 90, -- 임시값: Humanoid.JumpPower(UseJumpPower = true). 점프 높이 ≈ 제곱/(2 × 중력 196.2) ≈ 20 studs
		UseJumpPower = true, -- 임시값(불리언)
		AutoRotate = true, -- 임시값(불리언): 이동 방향으로 몸을 돌린다
		RequiresNeck = false, -- 임시값(불리언): 머리·목이 없는 몸이므로 반드시 false(true 이면 즉사 가능성)
		BreakJointsOnDeath = false, -- 임시값(불리언): 거대한 몸이 한꺼번에 흩어지지 않게. 시체는 다음 스폰 때 SpawnService 가 지운다
		RootCanCollide = true, -- 임시값(불리언)
		BodyCanCollide = true, -- 임시값(불리언): false 면 몸이 장애물을 통과하고 루트만 부딪힌다(작은 장애물 걸림 완화용 토글, D-111)
		BodyMassless = true, -- 임시값(불리언): 몸 파트를 Massless 로 둬서 이동·점프가 둔해지지 않게(루트만 질량)
		RootTransparency = 1, -- 임시값 (0~1): HumanoidRootPart 투명도(몸 안에 숨는다)
		ShowHumanoidName = false, -- 임시값(불리언): false 면 Humanoid 기본 이름·체력 막대를 끈다(이름표는 BillboardGui)
		DefaultRootSize = { 4, 4, 4 }, -- 임시값 (studs): 실제 모델에 HumanoidRootPart 가 없을 때 서버가 만드는 루트 크기
	},

	-- 카메라(클라이언트가 Player 에 설정). 몸 높이(스터드)에 곱한다. 인간으로 돌아가면 원래 값으로 되돌린다.
	Camera = {
		MaxZoomPerBodyHeight = 5, -- 임시값: Player.CameraMaxZoomDistance = 몸 높이 × 이 값
		MinZoomPerBodyHeight = 0.7, -- 임시값: Player.CameraMinZoomDistance = 몸 높이 × 이 값(몸 안으로 파고들지 않게)
		RealModelMinZoomPerRadius = 1.2, -- 임시값: 모델 경계와 시점 높이를 감싸는 반경 대비 최소 거리
		RealModelMaxZoomPerRadius = 3, -- 임시값: 긴 모델도 충분히 멀리서 볼 수 있는 최대 거리
		OffsetPerBodyHeight = 0.2, -- 임시값: Humanoid.CameraOffset.Y = 몸 높이 × 이 값(서버가 설정, 시선이 몸 위쪽을 보게)
		MaxZoomCap = 2000, -- 임시값 (studs): 최대 줌 상한(버그 방어)
	},

	----------------------------------------------------------------------
	-- 선택(Monster.Select). 괴수 진영에 들어오면 스폰 전에 선택 창이 PickSeconds 동안 열린다(D-107, 사용자가 바꿀 수 있음).
	----------------------------------------------------------------------
	Select = {
		PickSeconds = 15, -- 임시값 (초): 선택 창 대기 시간. 지나거나 확인하면 현재 선택(기본 = 첫 기본 해금 괴수)으로 스폰한다
	},

	----------------------------------------------------------------------
	-- 5b 항공형 비행·착륙(Logic/Flight, 서버 FlightService, 클라이언트 FlightController). 계약: docs/stages/stage-5b.md, 결정 D-123~D-126.
	-- 사양: "항공형: 속도 위주. 비행과 착륙(지상 이동)을 전환할 수 있다." 비행은 Data/Habitats.Info[서식지].CanFly 인 괴수(Bio_Air_T1·NonBio_Air_T1)만.
	-- 비행 속도 = 능력치 WalkSpeed(서식지·환경 반영) × SpeedMultiplier(수평, MaxSpeed 로 자른다) / VerticalSpeed(상승·하강). 이동은 클라이언트 물리이고 서버가 속도·고도를 점검한다.
	----------------------------------------------------------------------
	Flight = {
		Enabled = true, -- 임시값(불리언): false 면 항공형도 지상 이동만 한다(5a 동작). 서버 토글 검사와 HUD 가 이 값을 본다
		SpeedMultiplier = 2, -- 임시값: 비행 수평 속도 = 능력치 WalkSpeed × 이 값(Bio_Air_T1 36 × 서식지 1.4 × 2 ≈ 100 studs/초: 맵 한 변 10000 을 약 100초)
		VerticalSpeed = 50, -- 임시값 (studs/초): 상승·하강 속도(수평 속도 배율과 무관)
		MaxSpeed = 160, -- 임시값 (studs/초): 수평 속도 절대 상한(능력치가 커져도 이를 넘지 않는다. 서버 점검 한도의 기준이기도 하다)
		MaxAltitude = 700, -- 임시값 (studs): 지면 대비 최대 고도(루트 중심 기준, 기준 높이 = Attr.MonsterFlightBaseY = 이륙 자리의 지면 월드 높이(D-377 높이 지형: 평지 GroundY 가 아니다. 베일만 평지 GroundY — 기준이 비행 바닥이라서)). 맵에서 가장 높은 건물 = CityHigh 30층 × 층 높이 12 = 360 을 넘어야 한다(도시 평탄지가 최대 88 높아도 건물 윗면은 GroundY 위 448 이라 700 안이다)
		AltitudeMargin = 25, -- 임시값 (studs): 서버 점검은 MaxAltitude + 이 값을 넘을 때 강제 착륙(클라이언트는 MaxAltitude 에서 상승을 멈추므로 물리 오차 여유)
		ToggleCooldown = 0.75, -- 임시값 (초): 이륙·착륙 전환 사이 최소 간격(서버가 판정, 클라이언트 버튼도 같은 값으로 잠시 비활성)
		GroundSpeedMultiplier = 1, -- 임시값: 착륙해 걷는 동안의 지상 속도 = 능력치 WalkSpeed × 이 값(비행 가능 서식지만). 1 = 5a 와 같다. 줄이면 비행을 쓰게 만드는 손잡이
		-- 서버 속도·고도 점검(FlightService Heartbeat 한 곳). 비행 중인 괴수의 루트가 CheckInterval 마다 움직인 거리 ÷ 경과 시간 = 속도.
		CheckInterval = 0.5, -- 임시값 (초): 점검 간격
		SpeedTolerance = 1.4, -- 임시값: 속도 한도 = hypot(수평 한도, VerticalSpeed) × 이 값(네트워크 지터·물리 오차 여유)
		ViolationTicks = 3, -- 임시값 (회): 한도를 연속으로 이만큼 넘으면 강제 착륙(순간 끊김 한 번으로는 착륙시키지 않는다). 고도 초과는 즉시
		StallAllowanceSeconds = 2, -- 임시값 (초): 거리 예산 상한 = 속도 한도 × 이 값. 네트워크가 이만큼까지 멈췄다 따라붙는 정상 비행은 착륙시키지 않는다(모바일 회선 끊김). 동시에 한 번에 순간 이동할 수 있는 최대 거리(한도 × 이 값, 약 300 studs)이기도 하다. 점검 간격의 2배 이상
		ForcedLockSeconds = 3, -- 임시값 (초): 강제 착륙 뒤 이 시간 동안은 다시 이륙할 수 없다(착륙은 언제나 가능)
		-- 입력(KeyCode 이름 문자열: Enum.KeyCode[이름]). 수평 이동은 Humanoid.MoveDirection(PC WASD·모바일 스틱 모두, 카메라 기준)을 쓴다.
		Keys = {
			Toggle = "F", -- 임시값: 비행/착륙 전환 키(PC)
			Ascend = "Space", -- 임시값: 상승(PC, 누르는 동안)
			Descend = "LeftControl", -- 임시값: 하강(PC, 누르는 동안). Shift 는 Roblox 기본 Shift 잠금(마우스 잠금) 토글 키라 피한다(조준 때 Shift 잠금을 권장)
		},
		CursorRelease = {
			Key = "LeftControl",
			AlternateKey = "RightControl",
			Monsters = { Bio_Air_T1 = true, Bio_Air_T2 = true },
		},
		-- 클라이언트 비행 제어(FlightController가 로컬로 만드는 제약)
		Client = {
			VelocityMaxForce = 10000000, -- 임시값: LinearVelocity.MaxForce(중력·관성을 이기도록 크게. 루트 질량이 작아 이 값이면 목표 속도를 즉시 따른다)
			AlignMaxTorque = 10000000, -- 임시값: AlignOrientation.MaxTorque
			AlignResponsiveness = 25, -- 임시값: AlignOrientation.Responsiveness(몸이 카메라 수평 방향을 따라 도는 빠르기)
			MinFlatLength = 0.05, -- 임시값: 수평 성분(카메라 시선·이동 입력)이 이보다 짧으면 방향이 없는 것으로 본다(거의 수직 시선에서 몸이 튀지 않게)
			AltitudeRefreshSeconds = 0.1, -- 임시값 (초): HUD 고도 숫자 갱신 간격
			-- 전환 버튼·키의 로컬 쿨다운 = ToggleCooldown + 이 값. 서버는 "받은" 시각 간격으로 ToggleCooldown 을 재므로, 같은 값이면 네트워크 지터로 두 번째 요청이
			-- 먼저 도착한 듯 보여 경계 근처의 정상 입력이 서버에서 조용히 거절된다(응답이 없어 클라이언트는 모른다). 여유를 더해 그 경계를 피한다.
			ToggleCooldownMargin = 0.15, -- 임시값 (초): 로컬 쿨다운 여유(왕복 지연 차이 흡수)
		},
	},

	----------------------------------------------------------------------
	-- 밸런스 목표(사양: 인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는 수준). tests/unit/monster/monsterstats_balance.spec 가 Config.Weapons 의 피해·분당 발사수·감쇠,
	-- Config.Combat 의 부위 배율·VersusMultiplier 로 인간 1명의 지속 피해(DPS)를 계산해 아래 범위를 벗어나면 실패한다(재생이 너무 커서 아무도 못 잡는 설정도 잡는다).
	-- DPS(1명) = Damage × 거리감쇠 × 부위배율 × 진영상대배율 × HitRatio × 발사수/초 × 사격 비율(= 탄창 소진 시간 / (소진 시간 + 재장전)). 예비 탄 부족은 보급 가정으로 무시.
	----------------------------------------------------------------------
	BalanceTarget = {
		Humans = 30, -- 임시값 (명): "수십 명"
		FewHumans = 5, -- 임시값 (명): 이 인원으로는 제한 시간 안에 못 잡아야 한다(소수 인원으로 혼자 잡기 방지)
		Weapon = "Wpn_Rifle_T1", -- 현재 가장 강한 인간 무기(Config.Weapons 의 키). 이후 단계에서 무기가 늘면 바꾼다
		Faction = "Military", -- 사격하는 인간 진영(VersusMultiplier 행)
		HitPart = "Body", -- 맞는 부위 이름(Config.Combat.PartGroups 에 없으면 DefaultPartGroup 몸통)
		Distance = 150, -- 임시값 (studs): 사격 거리(감쇠 계산)
		HitRatio = 0.4, -- 임시값 (비율): 겨눈 탄 중 맞는 비율
		MinSeconds = 15, -- 임시값 (초): Humans 명이 쏠 때 가장 약한 상태(업그레이드 0, 모든 6종)도 이보다 오래 걸려야 한다
		MaxSeconds = 120, -- 임시값 (초): Humans 명이 쏠 때 가장 단단한 상태(업그레이드 최대, 바다형은 물에서, 모든 6종)도 이 안에는 잡혀야 한다
	},
}
