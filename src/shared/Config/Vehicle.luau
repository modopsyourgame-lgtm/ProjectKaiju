--!strict
-- [Config 섹션: Vehicle] 6a단계 차량 공통 기반(소환·좌석·교차 탑승·내구도·기본 맵 차량)과 지상 주행의 수치. 계약: docs/stages/stage-6a.md, 결정 D-129~D-140.
-- 차량 식별자·구조는 Data/Vehicles, 모양은 Assets/Vehicles, 순수 규칙은 Logic/{VehicleRules,VehicleDrive,VehicleCheck,VehicleDamage,VehicleUiState}.
-- 진영 키는 Names.Faction, 데미지 종류 키는 Names.DamageKind, 차량 ID 는 Names.Item 과 같은 문자열. 길이 studs, 시간 초, 속도 studs/초, 각도 도(순수 모듈은 라디안으로 바꿔 돌려준다).
-- 전부 임시값이다(플레이 테스트하며 조정). 수치가 아닌 불리언·이름 표도 사용자가 바꿀 수 있다.

return {
	Occupants = {
		HiddenByBase = {
			Mil_Tank_T1 = true,
			Mil_Apc_T1 = true,
			Mil_Artillery_T1 = true,
			Mil_MissileLauncher_T1 = true,
			Mil_RadarTruck_T1 = true,
			Mil_Destroyer_T1 = true,
			Mil_Battleship_T1 = true,
			Mil_Carrier_T1 = true,
			Mil_Fighter_T1 = true,
			Mil_Bomber_T1 = true,
			Mil_PatrolPlane_T1 = true,
			Mil_Heli_T1 = true,
		},
		CameraMinZoom = 10, -- 임시값 (studs)
		CameraHullRatio = 0.48, -- 임시값: 큰 장비에서 차체 길이 기준 최소 줌
		CameraMinZoomCap = 240, -- 임시값 (studs)
		ExitFloorClearance = 0.3, -- 임시값 (studs): 바닥에 닿기만 하는 경우 빈 하차 자리로 본다
		DeckSideRatio = 0.34, -- 임시값: 좌석과 무관하게 갑판 안쪽 양옆으로 하차
	},
	----------------------------------------------------------------------
	-- 소환(서버 VehicleService.summon). 검증 순서는 Logic/VehicleRules.Code 의 순서.
	----------------------------------------------------------------------
	Summon = {
		CostFraction = 0.05, -- 고정값(사양): 차량 해금 가격의 5%
		Cooldown = 10, -- 임시값 (초): 마지막 "성공한" 소환 뒤 다음 소환까지(플레이어마다). 실패한 요청은 쿨다운을 쓰지 않는다
		Range = 90, -- 임시값 (studs): 플레이어 루트와 패드 중심의 수평 거리가 이 값 이하인 패드만 쓴다(기지 안에 있어야 한다). 종류별 범위가 따로 있으면 RangeByKind 가 우선한다
		RangeByKind = { Ship = 220 }, -- 임시값 (studs): 패드 종류별 소환 범위(없는 종류는 Range). 함선 소환 지점은 부두 끝에서 140~166 studs 앞 바다에 있어 기본 90 으로는 부두에서 닿지 않는다(ship_config.spec 이 '부두 끝에서 최소 한 지점에 닿고 기지 군인 스폰 패드에서는 안 닿는다'를 검사)
		PadOccupyRadius = 14, -- 임시값 (studs): 패드 중심에서 수평 거리가 이 값 이하인 곳에 다른 차량의 PrimaryPart 가 있으면 그 패드는 "사용 중"(PadBusy)
		SpawnClearance = 0.5, -- 임시값 (studs): 패드 윗면과 차량 바닥 사이 여유(차량이 박히지 않게 살짝 띄워 떨어뜨린다)
		PadTopThickness = 1, -- 임시값 (studs): 패드 윗면 = 패드 자리의 지면 높이(MapService.getGroundYAt: 기지 평탄지 높이 8~176 포함) + 이 값. Assets/Map 의 MapPad_Ground·MapPad_Air 높이(1)와 같아야 한다(tests 가 검사)
		MaxTotalVehicles = 100, -- 임시값 (대): 근사 충돌 파트 포함 차량 예산 유지. 기본 차량·잔해 포함, 교체 대상 제외
		MaxByCategory = { Ground = 100, Air = 32, Bomber = 2, Ship = 8 }, -- 임시값 (대): 폭격기는 대형 항공기 별도 슬롯
		EnabledClasses = { Ground = true, Air = true, Ship = true }, -- 임시값(불리언): 소환을 켠 차량 종류. 6c 가 Air 를 켰고(Air 패드에서만) 7a 가 Ship 을 켰다(항모 포함 세 척, 해군기지 ShipSpawns 에서만 — 항모 갑판 기능은 7b)
		SummonFactions = { Monster = false, Military = true, Civilian = true }, -- 임시값(불리언): 소환할 수 있는 진영. 10a 가 민간인을 켰다(민간 차량은 기지 패드가 아니라 플레이어 앞 지면에 소환 — Logic/FarmSummon, 계약 docs/stages/stage-10a.md §3.4)
		Field = {
			Candidates = {
				{ Forward = 7, Right = 0 }, -- 임시값 (studs): 차체 뒤쪽과 플레이어 사이의 거리
				{ Forward = 7, Right = 8 }, -- 임시값
				{ Forward = 7, Right = -8 }, -- 임시값
				{ Forward = 15, Right = 0 }, -- 임시값
			},
			MaxSlopeDegrees = 9, -- 임시값 (도): 현장 소환 지면의 최대 경사
			MaxHeightVariation = 1.25, -- 임시값 (studs): 차체 바닥·이륙로 표본의 최대 높이 편차
			SurfaceSampleStep = 8, -- 임시값 (studs): 바닥·이륙로 표본 간격 상한
			RayStartHeight = 6, -- 임시값 (studs): 지면 탐색을 시작하는 위쪽 거리
			RayLength = 56, -- 임시값 (studs): 아래쪽 지면 탐색 길이
			RootToFoot = 3, -- 임시값 (studs): 사람 루트에서 발밑까지
			MaxStepUp = 5, -- 임시값 (studs): 플레이어 발보다 높은 지면의 허용 높이
			MaxStepDown = 7, -- 임시값 (studs): 플레이어 발보다 낮은 지면의 허용 높이
			SideClearance = 1, -- 임시값 (studs): 차체 양옆 공간
			HelicopterClearance = 28, -- 임시값 (studs): 헬기 차체 위 수직 이륙 공간
			ShipSearchRadius = 360, -- 임시값 (studs): 가까운 항행 가능 물 탐색 반경
		},
	},

	----------------------------------------------------------------------
	-- 탑승·하차(ProximityPrompt.Triggered → 서버 검증 → seat:Sit). 교차 탑승 허용, 괴수 불가.
	----------------------------------------------------------------------
	Board = {
		AllowedFactions = { Monster = false, Military = true, Civilian = true }, -- 임시값(불리언): 탑승할 수 있는 진영(사양: 군 차량에 민간인, 민간 차량에 군인. 괴수는 불가)
		MaxDistance = 16, -- 임시값 (studs): 서버가 재는 플레이어 루트와 장비 표면 사이 거리 상한
		DriverOwnerOnly = false, -- 임시값(불리언): true 면 소유자 있는 차량의 운전석은 소유자만 앉을 수 있다(기본 끔 = 먼저 앉은 사람)
		DriverKey = "E",
		PassengerKey = "F",
		AimRange = 1600, -- 임시값 (studs): 3인칭 카메라 중앙 레이 범위
		AimTolerance = 1, -- 임시값 (studs): 클라이언트 표면 좌표의 서버 오차 허용
		RefreshSeconds = 0.1, -- 임시값 (초)
		NoticeSeconds = 3, -- 임시값 (초)
		Messages = {
			Invalid = "올바른 탑승 대상이 아닙니다",
			NoBody = "지금은 탑승할 수 없습니다",
			WrongFaction = "이 진영은 탑승할 수 없습니다",
			NotAlive = "살아 있을 때 탑승할 수 있습니다",
			SpawnHeld = "맵 준비 후 탑승할 수 있습니다",
			Destroyed = "파괴된 장비입니다",
			AlreadySeated = "이미 다른 좌석에 타고 있습니다",
			Locked = "잠시 후 다시 탑승하세요",
			TooFar = "장비에 더 가까이 가세요",
			Occupied = "운전석은 사용 중입니다",
			DriverReserved = "소유자 전용 운전석입니다",
			NoPassenger = "승객석이 없는 장비입니다",
			Full = "빈 승객석이 없습니다",
			Blocked = "장비를 직접 바라보세요. 벽 너머로는 탈 수 없습니다",
			Error = "탑승 요청을 처리하지 못했습니다",
		},
		ReseatLockSeconds = 1, -- 임시값 (초): 서버가 강제로 내려놓은 플레이어(하차 요청·디스폰·점검 위반)가 이 시간 동안 어떤 좌석에도 다시 못 앉게 한다(VehicleRules.canBoard Locked). 좌석은 비어 있는 동안 늘 Seat.Disabled = true 라 접촉으로는 앉지 못한다
	},
	Exit = {
		Candidates = { "Right", "Left", "Back", "Front", "Top" }, -- 임시값: 안전한 하차 위치 후보 순서(Logic/VehicleRules.exitCandidates 가 이 이름으로 위치를 만든다)
		Clearance = 4, -- 임시값 (studs): 차체 옆면·앞뒤면에서 하차 위치까지 바깥 여유
		TopLift = 8, -- 임시값 (studs): "Top" 후보(차체 위)의 차체 윗면 위 높이(나머지 후보가 모두 막혔을 때)
		CheckSize = { 4, 6, 4 }, -- 임시값 (studs): 후보 위치가 비었는지 보는 상자 크기 {폭, 높이, 길이}(연결부가 GetPartBoundsInBox 로 확인)
		GroundDrop = 3, -- 임시값 (studs): 후보 위치 높이 = 차체 바닥 + 이 값(발이 땅에 닿도록 살짝 위에서 내려놓는다)
	},

	----------------------------------------------------------------------
	-- 내구도·파괴. 차량 Model 의 Attribute VehicleHealth/VehicleMaxHealth(서버만 쓴다). 피해는 CombatService.applyDamage 의 차량 분기가 VehicleService.damage 로 넘긴다.
	----------------------------------------------------------------------
	-- 종류별 피해 배율. Bullet 은 차량 장갑 배율도 곱한다. Heavy·Explosion·Melee·Environment 는 종류별 값만 사용한다.
	-- 이 값은 Config.Combat.VersusMultiplier[공격자 진영][차량 진영] 과 곱해진다(둘 다 1.0 이 기본).
	DamageMultiplier = {
		Bullet = 10 / 26, -- 임시값: 기본 피해 26인 소총이 비장갑 차량에 한 발당 10 피해
		Heavy = 1.0, -- 임시값
		Explosion = 1.0, -- 임시값
		Melee = 0.5, -- 임시값
		Environment = 1.0, -- 임시값
	},
	BulletArmorMultiplier = {
		Unarmored = 1.0, -- 임시값: 비장갑
		Light = 0.5, -- 임시값: 경장갑
		Heavy = 0.2, -- 임시값: 소총 150발의 전차 피해를 최대 체력의 10%로 제한
		Ship = 0.01, -- 임시값: 함선
	},
	Windows = {
		Civilian = true,
		Military = false,
		-- 차체 기준 위치와 크기(studs). 앞·뒤·양옆의 보이지 않는 총기 판정 영역.
		Placeholder = {
			Civ_Vehicle_1 = {
				{ Offset = { 0, 4, -7.125 }, Size = { 6, 2.5, 0.25 } }, -- 임시값
				{ Offset = { 0, 4, 7.125 }, Size = { 6, 2.5, 0.25 } }, -- 임시값
				{ Offset = { -3.625, 4, 0.5 }, Size = { 0.25, 2.5, 8 } }, -- 임시값
				{ Offset = { 3.625, 4, 0.5 }, Size = { 0.25, 2.5, 8 } }, -- 임시값
			},
			Civ_Vehicle_2 = {
				{ Offset = { 0, 4.5, -9.125 }, Size = { 7, 2.5, 0.25 } }, -- 임시값
				{ Offset = { 0, 4.5, 9.125 }, Size = { 7, 2.5, 0.25 } }, -- 임시값
				{ Offset = { -4.125, 4.5, 0 }, Size = { 0.25, 2.5, 13 } }, -- 임시값
				{ Offset = { 4.125, 4.5, 0 }, Size = { 0.25, 2.5, 13 } }, -- 임시값
			},
		},
	},
	Destroy = {
		OccupantFate = "Kill", -- 임시값: 파괴될 때 탑승자 처리. "Kill" = 탑승자를 죽인다(CombatService.applyDamage, 공격자가 있으면 킬 크레딧) | "Eject" = 안전한 곳에 내려놓는다
		OccupantDamage = 1000, -- 임시값 (피해량): Kill 일 때 탑승자 한 명당 applyDamage 로 주는 피해. 인간 최대 체력(Config.Combat.HumanMaxHealth)보다 커야 한다
		WreckSeconds = 8, -- 임시값 (초): 파괴된 차량(내구도 0, 탑승 불가·프롬프트 꺼짐)을 남겨 두었다가 Destroy 하는 지연(잔해 제거)
		ExplosionEnabled = true, -- 임시값(불리언): 파괴 순간 Explosion 이펙트를 만든다(BlastPressure 0·DestroyJointRadiusPercent 0 = 보기만, 아무것도 밀거나 부수지 않는다). 6b 가 실제 폭발 피해를 따로 둔다
		ExplosionRadius = 12, -- 임시값 (studs): 이펙트 반경(BlastRadius, 보기용)
	},

	----------------------------------------------------------------------
	-- 맵 기본 차량(도시·마을, 소유자 없음, 소환 규칙 무관). Plan.Spawn.Vehicles 점에 MapService.Ready 뒤 만든다.
	----------------------------------------------------------------------
	Default = {
		Enabled = true, -- 임시값(불리언): 기본 차량 스폰 켜기
		MaxVehicles = 60, -- 임시값 (대): 기본 차량 수(점이 이보다 적으면 점 수만큼). 점은 Logic/VehicleRules.pickDefaultPoints 가 고르게 뽑는다
		Models = { "Civ_Vehicle_1", "Civ_Vehicle_2" }, -- 임시값: 번갈아 스폰하는 민간 차량 ID(Data/Vehicles 의 Faction = Civilian)
		AbandonSeconds = 120, -- 임시값 (초): 마지막 탑승자가 내린 뒤 이 시간 동안 아무도 안 타면 방치로 본다
		ReturnMinDistance = 30, -- 임시값 (studs): 방치된 차량이 제자리에서 이 값 이상 떨어져 있을 때만 제자리로 되돌린다(가까우면 그대로 둔다)
		RespawnSeconds = 45, -- 임시값 (초): 파괴(잔해 제거 포함)된 기본 차량이 같은 자리에 새로 생기기까지(파괴 순간부터)
		CheckInterval = 5, -- 임시값 (초): 방치·리스폰 타이머를 도는 Heartbeat 간격
		SpawnBatch = 8, -- 임시값 (대): 시작할 때 기본 차량을 한 번에 만드는 수(배치마다 task.wait() 로 양보해 멈춤을 줄인다)
		HomeLift = 0.5, -- 임시값 (studs): 지면 위로 띄워 놓는 높이(기본 차량 스폰·되돌리기)
	},
	-- 차량 파트 예산(13단계 성능 보고용). 기본 차량 파트 수 = 차량 1대의 파트 수(몸체 + 좌석) × 대수. MapBuild.Budget.MaxParts 와 합산해 본다.
	Budget = {
		MaxDefaultVehicleParts = 700, -- 임시값 (개): 기본 차량이 차지할 수 있는 파트 수 상한(tests 가 Default.MaxVehicles × 최대 파트 수와 비교)
	},

	----------------------------------------------------------------------
	-- 서버 주기·속도 점검(Logic/VehicleCheck). 이동은 클라이언트 물리(네트워크 소유권)라서 서버의 방어는 이 점검뿐이다(5b Flight 와 같은 방식).
	----------------------------------------------------------------------
	Check = {
		CheckInterval = 0.5, -- 임시값 (초): 운전자 있는 차량 점검 Heartbeat 간격
		SpeedTolerance = 1.5, -- 임시값 (배): 한도 = 최고 속도 × VehicleSpeedScale × 이 값(지연·충격 여유). 1 초과여야 한다
		StallAllowanceSeconds = 2, -- 임시값 (초): 서버가 본 위치가 이 시간 이하로 멈췄다가 몰려도 받아 주는 예산 상한(한도 × 이 값)
		ViolationTicks = 3, -- 임시값 (번): 연속 위반이 이 횟수면 강제 정지(CheckInterval × 이 값 ≥ 1 초)
		MaxHeightAboveGround = 60, -- 임시값 (studs): 차량 바로 아래 지면 위 이 높이를 넘으면 즉시 위반(지상 차량이 하늘로 날아가는 악용 방지). 지면 = 그 자리의 높이 격자 지면(MapService.getGroundYAt: 언덕·산·고지 기지)과 다리 상판 중 높은 쪽(D-377 2단계). 평지 GroundY 가 아니다
		DeckMargin = 8, -- 임시값 (studs): 다리 상판으로 보는 범위 = 다리 폭 / 2 + 이 값(차폭의 절반 + 여유). 높이 격자는 물 칸을 0 으로 담아서 다리 위 차량의 지면 높이를 상판에서 가져온다(Logic/BridgeDeck)
		ForcedLockSeconds = 5, -- 임시값 (초): 강제 정지된 운전자가 운전석에 다시 앉지 못하는 시간
		StopOnViolation = true, -- 임시값(불리언): 위반 시 마지막 정상 위치로 되돌리고 속도를 0 으로 만든다(운전자 해제는 항상)
	},
	-- 서버 서비스 일반
	Service = {
		ModelStreamingMode = "Atomic", -- 임시값: 차량 Model.ModelStreamingMode 의 Enum.ModelStreamingMode 항목 이름(운전자·탑승자 클라이언트에 차체가 통째로 스트리밍되게). 문제가 있으면 "Default"
	},

	----------------------------------------------------------------------
	-- 차량별 능력치. 식별자 = Data/Vehicles 의 키. MaxHealth 는 모두, Drive 는 지상 차량(Class = Ground)만(항공 6c·함선 7 이 Drive 와 같은 위치에 자기 표를 더한다).
	-- Drive: MaxSpeed = 전진 최고 속도, ReverseRatio = 후진 최고 속도 / 전진 최고 속도, Acceleration = 가속, Deceleration = 입력 없을 때 자연 감속,
	--        Brake = 반대 방향 입력(전진 중 후진 등)의 제동, TurnRate = 최대 조향 각속도(도/초), PivotTurn = 정지·저속에서도 제자리 회전(전차는 true, 차는 false),
	--        MinTurnSpeed = PivotTurn 이 false 일 때 이 속도(절댓값) 미만에서는 속도에 비례해 회전이 줄어든다, TurnSpeedFalloff = 최고 속도에서 회전이 줄어드는 비율(0~1).
	----------------------------------------------------------------------
	Stats = {
		Mil_Apc_T1 = {
			MaxHealth = 2200, -- 임시값
			ArmorClass = "Heavy",
			SeatCapacity = 5, -- 임시값 (명): 운전석 포함, 모델 좌석 수를 넘으면 모델 한도 적용
			Drive = {
				MaxSpeed = 63, -- 임시값
				ReverseRatio = 0.5, -- 임시값
				Acceleration = 29, -- 임시값
				Deceleration = 17, -- 임시값
				Brake = 48, -- 임시값
				TurnRate = 67, -- 임시값
				PivotTurn = false, -- 임시값
				MinTurnSpeed = 5, -- 임시값
				TurnSpeedFalloff = 0.28, -- 임시값
			},
		},
		Mil_Artillery_T1 = {
			MaxHealth = 2700, -- 임시값
			ArmorClass = "Heavy",
			Drive = {
				MaxSpeed = 39, -- 임시값
				ReverseRatio = 0.5, -- 임시값
				Acceleration = 20, -- 임시값
				Deceleration = 16, -- 임시값
				Brake = 45, -- 임시값
				TurnRate = 48, -- 임시값
				PivotTurn = true, -- 임시값
				MinTurnSpeed = 4, -- 임시값
				TurnSpeedFalloff = 0.34, -- 임시값
			},
		},
		Mil_RadarTruck_T1 = {
			MaxHealth = 1400, -- 임시값
			ArmorClass = "Light",
			Drive = {
				MaxSpeed = 54, -- 임시값
				ReverseRatio = 0.5, -- 임시값
				Acceleration = 25, -- 임시값
				Deceleration = 15, -- 임시값
				Brake = 45, -- 임시값
				TurnRate = 60, -- 임시값
				PivotTurn = false, -- 임시값
				MinTurnSpeed = 6, -- 임시값
				TurnSpeedFalloff = 0.33, -- 임시값
			},
		},
		Mil_PatrolPlane_T1 = { MaxHealth = 1450, ArmorClass = "Light" }, -- 임시값
		Mil_Bomber_T1 = { MaxHealth = 2000, ArmorClass = "Light" }, -- 임시값
		Mil_Tank_T1 = {
			MaxHealth = 3000, -- 임시값
			ArmorClass = "Heavy",
			Drive = {
				MaxSpeed = 45, -- 임시값
				ReverseRatio = 0.5, -- 임시값
				Acceleration = 22, -- 임시값
				Deceleration = 14, -- 임시값
				Brake = 45, -- 임시값
				TurnRate = 60, -- 임시값
				PivotTurn = true, -- 임시값(불리언)
				MinTurnSpeed = 4, -- 임시값
				TurnSpeedFalloff = 0.3, -- 임시값
			},
		},
		Mil_MissileLauncher_T1 = {
			MaxHealth = 1800, -- 임시값
			ArmorClass = "Light",
			Drive = {
				MaxSpeed = 50, -- 임시값
				ReverseRatio = 0.5, -- 임시값
				Acceleration = 24, -- 임시값
				Deceleration = 14, -- 임시값
				Brake = 45, -- 임시값
				TurnRate = 55, -- 임시값
				PivotTurn = false, -- 임시값(불리언)
				MinTurnSpeed = 6, -- 임시값
				TurnSpeedFalloff = 0.35, -- 임시값
			},
		},
		Civ_Vehicle_1 = {
			MaxHealth = 600, -- 임시값
			ArmorClass = "Unarmored",
			Drive = {
				MaxSpeed = 75, -- 임시값
				ReverseRatio = 0.4, -- 임시값
				Acceleration = 40, -- 임시값
				Deceleration = 16, -- 임시값
				Brake = 70, -- 임시값
				TurnRate = 80, -- 임시값
				PivotTurn = false, -- 임시값(불리언)
				MinTurnSpeed = 8, -- 임시값
				TurnSpeedFalloff = 0.5, -- 임시값
			},
		},
		Civ_Vehicle_2 = {
			MaxHealth = 900, -- 임시값
			ArmorClass = "Unarmored",
			Drive = {
				MaxSpeed = 62, -- 임시값
				ReverseRatio = 0.4, -- 임시값
				Acceleration = 32, -- 임시값
				Deceleration = 16, -- 임시값
				Brake = 60, -- 임시값
				TurnRate = 70, -- 임시값
				PivotTurn = false, -- 임시값(불리언)
				MinTurnSpeed = 8, -- 임시값
				TurnSpeedFalloff = 0.5, -- 임시값
			},
		},
		-- 항공(6c)·함선(7a): 내구도만 여기 두고 조종 표는 Config.Aircraft.Stats·Config.Ship.Stats(Drive 표 아님 — 지상 Drive 점검 경로가 항공·함선을 건너뛴다).
		Mil_Fighter_T1 = { MaxHealth = 1200, ArmorClass = "Light" }, -- 임시값
		Mil_Heli_T1 = { MaxHealth = 1500, ArmorClass = "Light" }, -- 임시값
		Mil_Destroyer_T1 = { MaxHealth = 8000, ArmorClass = "Ship" }, -- 임시값
		Mil_Battleship_T1 = { MaxHealth = 14000, ArmorClass = "Ship" }, -- 임시값
		Mil_Carrier_T1 = { MaxHealth = 20000, ArmorClass = "Ship" }, -- 임시값
	},

	----------------------------------------------------------------------
	-- 클라이언트 주행·HUD(VehicleDriveController, VehicleController). 서버는 이 값을 신뢰하지 않는다(서버는 Check 로 점검).
	----------------------------------------------------------------------
	Client = {
		InputSource = "VehicleSeat", -- 임시값: 조향·가속 입력 출처. "VehicleSeat" = 운전석(VehicleSeat)의 ThrottleFloat/SteerFloat(기본 조작 모듈이 키보드·스틱으로 채움) | "MoveDirection" = Humanoid.MoveDirection 을 차량 방향 기준으로 분해(Studio 에서 VehicleSeat 가 안 채워지면 전환, D-131)
		ConstraintMode = "Plane", -- 임시값: LinearVelocity.VelocityConstraintMode 의 항목 이름. "Plane" = 수평면 속도만 구동(수직은 자유 — 중력·경사 유지) | "Vector" = 전체 벡터(수직 성분은 현재 속도 유지)
		VelocityMaxForce = 10000000, -- 임시값: LinearVelocity.MaxForce(ForceLimitMode Magnitude). 차량 질량이 커도 목표 속도를 따라가게 크게
		AngularMaxTorque = 10000000, -- 임시값: AngularVelocity.MaxTorque. 크게 두면 기울어짐(피치·롤)도 0 으로 눌러 차량이 안 뒤집힌다
		InputDeadzone = 0.05, -- 임시값: 입력 절댓값이 이 값 미만이면 0 으로 본다(키보드 0/±1, 패드·스틱 아날로그 잡음 제거)
		HudRefreshInterval = 0.1, -- 임시값 (초): HUD 속도·내구도 텍스트 갱신 간격(Heartbeat 누적기)
		SnapshotPollSeconds = 2, -- 임시값 (초): 소환 창이 열려 있는 동안 Vehicle.GetState 를 다시 부르는 간격(서버 호출 제한 1/초보다 길게)
		ResultClearSeconds = 3, -- 임시값 (초): 소환 결과 메시지를 지우는 시간
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui·좌석 등 WaitForChild 대기 한도
		SpeedDisplayScale = 1, -- 임시값: HUD 속도 표시 = 수평 속도(studs/초) × 이 값(예: 3.6 으로 바꾸면 km/h 처럼 보인다)
	},
}
