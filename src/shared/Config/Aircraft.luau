--!strict
-- [Config 섹션: Aircraft] 6c단계 군 항공 차량(전투기·헬리콥터)의 조종·서버 점검·충돌 피해·클라이언트 입력 수치. 계약: docs/stages/stage-6c.md, 결정 D-157~D-170.
-- 기체 식별자·구조는 Data/Vehicles(Class = "Air", FlightModel, Size, Weapons), 모양은 Assets/Vehicles, 순수 규칙은 Logic/{AircraftDrive,AircraftCheck,AircraftCrash,AircraftHudState}.
-- 무장 수치는 Config.VehicleWeapons, 내구도는 Config.Vehicle.Stats[ID].MaxHealth(6a). 길이 studs, 시간 초, 속도 studs/초, 각도 도(순수 모듈은 라디안으로 바꿔 돌려준다).
-- 전부 임시값이다(플레이 테스트하며 조정). 수치가 아닌 불리언·이름 표도 사용자가 바꿀 수 있다.

return {
	----------------------------------------------------------------------
	-- 고도·맵 가장자리(조종 한도 = 클라이언트, 서버 점검 한도 = 이 값 + 여유). 지면 높이 = Config.Map.GroundY(맵 계획의 GroundY, 서버는 MapService.getGroundY()).
	-- 고도 = 기체 바닥 높이 - GroundY(바닥 = PrimaryPart.Y - 몸체 높이/2).
	-- 높이 지형(D-377 2단계): 이 고도는 "그 자리 지형 위 높이"가 아니라 GroundY 고정 기준면(datum)에서 잰 절대 고도다(지형·고지 기지·산 위치와 무관한 한 값).
	--   · 최고 한계: 최고봉(GroundY 위 최대 약 375)·가장 높은 도시 건물 지붕(도시 평탄지 88 + 30층 × 12 = 448) 위로도 날 수 있어야 한다 → MaxHeight - 그 높이 >= Config.Map.Heights.PeakMargin(tests 가 검사).
	--   · 최저 한계: 육지 지면은 항상 GroundY 이상이고 산 속(지형 아래)은 물리 충돌이 막으므로, 하한은 기준면 아래로 빠지는(월드 밑·해저 아래) 악용만 막으면 된다 → 평지 기준 그대로 둔다.
	----------------------------------------------------------------------
	Altitude = {
		MaxHeight = 600, -- 임시값 (studs): GroundY 기준면 위 최대 고도. 최고봉(약 375)·가장 높은 건물 지붕(평탄지 높이 + CityHigh 30층 × 12, 최대 448)을 PeakMargin 이상 넘어야 한다(tests). 클라이언트는 이 높이에서 상승을 멈춘다
		MaxMargin = 40, -- 임시값 (studs): 서버 점검은 MaxHeight + 이 값을 넘으면 즉시 위반(Reason Altitude)
		MinHeight = -8, -- 임시값 (studs): GroundY 기준면 대비 이 높이 미만이면 즉시 위반(Reason Altitude). 기준면 아래(땅·해저 밑 월드 바깥)로 빠지는 악용 방지. 산 속은 물리 충돌이 막으므로 지형 높이와 무관하게 유지한다. 수면은 지면보다 4 낮고 물은 충돌이 없다
		WarnMargin = 60, -- 임시값 (studs): MaxHeight - 이 값 이상이면 HUD 에 '고도 한계' 경고
	},
	Bounds = {
		EdgeMargin = 150, -- 임시값 (studs): 맵 한 변(Config.Map.Size) 가장자리에서 이 안으로 들어오면 클라이언트가 바깥으로 향하는 수평 속도 성분을 서서히 줄여 가장자리(±Size/2)에서 0 이 되게 한다(보이지 않는 벽)
		EdgeBrake = 170, -- 임시값 (studs/초²): 가장자리 감속 한도. 바깥 성분 상한 = sqrt(2 × 이 값 × 가장자리까지 남은 거리). 급정지하면 서버 충돌 추정(AircraftCrash)이 벽 충돌로 오인하므로, 표본 간격(CheckInterval) × 이 값이 허용 변화량 + SafeHorizontalLoss 안이어야 하고(점검 시험이 고정), 2 × 이 값 × EdgeMargin ≥ 전투기 최고 속도² 여야 진입 순간 속도가 튀지 않는다
		ServerMargin = 300, -- 임시값 (studs): 서버 점검은 맵 경계(±Size/2)를 이만큼 넘으면 즉시 위반(Reason Bounds)
	},

	----------------------------------------------------------------------
	-- 서버 점검(VehicleService Heartbeat 누적기 하나, Logic/AircraftCheck) — 운전자가 있는 항공기만. 이동은 클라이언트 물리라 서버의 방어는 이 점검과 충돌 추정뿐이다.
	----------------------------------------------------------------------
	Check = {
		CheckInterval = 0.25, -- 임시값 (초): 점검·충돌 표본 간격(6a 지상 0.5 보다 촘촘하게 — 빠른 기체의 충돌을 잡으려면)
		SpeedTolerance = 1.5, -- 임시값 (배): 3차원 속도 한도 = AircraftDrive.maxSpeed3D × VehicleSpeedScale × 이 값. 1 초과여야 한다
		StallAllowanceSeconds = 2, -- 임시값 (초): 예산 상한 = 한도 × 이 시간(네트워크가 잠깐 멈췄다 따라붙는 정상 비행 허용)
		ViolationTicks = 4, -- 임시값 (번): 연속 위반이 이 횟수면 강제 정지(CheckInterval × 이 값 ≥ 1 초). 고도·경계·비유한은 즉시
		FallSpeed = 260, -- 임시값 (studs/초): 낙하 허용 속도. 아래로 이동한 거리 중 이 속도 × 경과 시간까지는 3차원 예산에서 뺀다(중력 낙하·급강하 오탐 방지). 아래로 이 속도 × SpeedTolerance 를 넘는 하강은 위반
		ForcedLockSeconds = 5, -- 임시값 (초): 강제 정지된 운전자가 운전석에 다시 앉지 못하는 시간
		StopOnViolation = true, -- 임시값(불리언): 위반 시 마지막 정상 위치로 되돌리고 속도를 0 으로 만든다(운전자 해제는 항상)
	},

	----------------------------------------------------------------------
	-- 충돌·추락 피해(서버 추정, Logic/AircraftCrash). 점검 틱 사이의 속도 급감으로 충돌을 추정해 applyDamage(Kind = Environment)를 차량에 준다. 운전자가 있을 때만.
	-- 허용 변화량 = AllowanceFactor × dt × (최대 감속 + 이전 속력 × 최대 선회 각속도(라디안/초)) — 정상 제동·선회·강하 회복(급기동)은 충돌로 보지 않는다.
	-- 손실 = 이전·현재 속도의 (수평 속력 감소 - 허용), (수직 속력 감소 - 허용). 피해 = (max(0, 수평 손실 - SafeHorizontalLoss) + max(0, 수직 손실 - SafeVerticalLoss)) × DamagePerSpeed.
	----------------------------------------------------------------------
	Crash = {
		Enabled = true, -- 임시값(불리언): false 면 충돌 피해를 주지 않는다(Studio 에서 조종만 확인할 때)
		AllowanceFactor = 1, -- 임시값 (배): 허용 변화량 배율(1 = 최대 가감속·선회 그대로. 높이면 정상 급기동 오탐이 줄고 충돌 감지가 둔해진다)
		SafeHorizontalLoss = 40, -- 임시값 (studs/초): 이 이하의 수평 속력 손실(스치기·낮은 속도 접촉)은 피해 없음
		SafeVerticalLoss = 28, -- 임시값 (studs/초): 이 이하의 수직 속력 손실(정상 착륙·패드 접지)은 피해 없음. 헬기 하강 속도·전투기 접지 침하율보다 커야 한다
		DamagePerSpeed = 16, -- 임시값 (피해/(studs/초)): 안전 한도를 넘은 손실 1 당 피해(전투기 내구도 1200 은 안전 한도를 넘는 손실 합이 75 이상이면 파괴)
		RepeatCooldown = 0.75, -- 임시값 (초): 한 번 충돌로 본 뒤 이 시간 안의 추가 충돌은 무시(벽을 스치며 여러 번 계산되는 것 방지)
		Source = "AircraftCrash", -- applyDamage 의 Source 문자열(Damaged 시그널 info — 표시·로그용)
	},

	----------------------------------------------------------------------
	-- 클라이언트 조종(AircraftDriveController, AircraftController). 서버는 이 값을 신뢰하지 않는다(서버는 Check·Crash 로 점검).
	----------------------------------------------------------------------
	Fighter = {
		-- 이 기본 ID(또는 장비의 EquipmentBase)인 항공기가 PC 키보드 고정익 조종(아래 Keys·착륙장치·추적 시점)을 쓴다. 폭격기도 같은 키를 쓰고, 공중 자세 규칙만 아래 Bomber 를 따른다
		Bases = { Mil_Fighter_T1 = true, Mil_Bomber_T1 = true },
		Keys = {
			NoseUp = { "S" },
			NoseDown = { "W" },
			BankLeft = { "A" },
			BankRight = { "D" },
			Accelerate = { "LeftShift", "RightShift" },
			Brake = { "LeftControl", "RightControl" },
			TurnLeft = { "Q" },
			TurnRight = { "E" },
			Level = { "Z" },
			Gear = "G",
		},
		YawRateMultiplier = 0.25, -- 임시값: Q/E 수평 회전 속도 배율
	},
	-- 폭격기 조종(D-371, 터치 D-372). PC 키는 Fighter.Keys 그대로이고 지상 활주·속도는 기종 Stats 그대로다. 공중 자세만 이 표를 따른다(PC 키보드와 터치 모두):
	--   A/D 를 누르는 동안 ±MaxBank 까지 기울고(전투기처럼 계속 굴지 않는다) 놓으면 수평으로 돌아오며, 기운 만큼 방위가 돈다(기울여도 고도·옆 미끄러짐 없음).
	--   W/S 는 기울임과 상관없이 기수만 올리고 내리며 놓으면 수평으로 돌아온다. Q/E 수평 회전·Z 수평 복귀는 전투기와 같은 키.
	--   터치는 스틱 좌우가 A/D(밀기 정도만큼 기울임), 기수 올림/내림 버튼이 S/W 와 같다(Q/E·Z 없음). 지상에서는 스틱 좌우가 그대로 활주 방향이다.
	--   서버 충돌 허용 변화량(AircraftDrive.dynamics = Stats 의 max(PitchRate, TurnRate))보다 BankTurnRate + Q/E(TurnRate × YawRateMultiplier)와 PitchRate 가 작아야 한다(시험이 고정).
	Bomber = {
		Bases = { Mil_Bomber_T1 = true }, -- 이 기본 ID(또는 장비의 EquipmentBase)인 항공기가 폭격기 규칙을 쓴다(PC 는 Fighter.Bases 에도 있어야 키보드 경로를 탄다. 터치는 이 표만으로)
		MaxBank = 45, -- 임시값 (도): 최대 기울임. A/D 목표 = 입력 × 이 값. 앉는 순간 더 기울어 있어도 이 안으로 자른다
		RollRate = 30, -- 임시값 (도/초): A/D 를 누르는 동안 목표 기울임으로 가는 빠르기(0 → 45도 1.5초)
		LevelRate = 25, -- 임시값 (도/초): A/D 를 놓거나 Z 일 때 0 으로 돌아오는 빠르기(45도 → 0 이 1.8초. 3초 안이어야 한다 — 시험이 고정)
		BankTurnRate = 25, -- 임시값 (도/초): MaxBank 로 기울었을 때의 방위 회전(기울임 / MaxBank 에 비례). 한 바퀴 선회 약 14초
		PitchRate = 20, -- 임시값 (도/초): W/S 기수 각속도
		PitchUpLimit = 30, -- 임시값 (도): 기수 최대 올림
		PitchDownLimit = 40, -- 임시값 (도): 기수 최대 내림(급강하 폭격 여유)
		PitchLevelRate = 15, -- 임시값 (도/초): W/S 를 놓으면 기수가 0 으로 돌아오는 빠르기(30도 → 0 이 2초)
		AlignResponsiveness = 45, -- 임시값: 폭격기 규칙(PC 키보드·터치)의 AlignOrientation.Responsiveness(전투기·헬기·PC 대체 경로는 Client.AlignResponsiveness). 2026-11-17 Studio 실측에서 18 이면 45도 선회 중 방위가 약 5.3도, 기울기 시작 순간 최대 8도 늦었다 — 목표/실제 자세 차이 5도 안을 위해 높인다(시험이 실측 비례식으로 5도 예산을 고정)
	},
	Client = {
		-- 입력(KeyCode 이름: Enum.KeyCode[이름]). 추력·선회는 운전석 VehicleSeat 의 ThrottleFloat/SteerFloat(Config.Vehicle.Client.InputSource 를 따른다), 상승·하강은 이 키·터치 버튼.
		-- Space 는 Roblox 기본 점프 = 좌석에서 내리기라서 운전 중에는 ContextActionService 로 먹는다(SinkJumpKeys). 대신 하차는 Exit 키(Vehicle.Exit 리모트). Shift 는 Shift 잠금 토글이라 하강은 LeftControl(5b D-124 와 같다).
		Keys = {
			Ascend = "Space", -- 임시값: 상승(헬기 = 고도 상승, 전투기 = 기수 올림. PC, 누르는 동안)
			Descend = "LeftControl", -- 임시값: 하강(헬기 = 고도 하강, 전투기 = 기수 내림)
			Exit = "X", -- 임시값: 하차(PC. SinkJumpKeys 가 켜져 있는 동안 Space 하차가 막히므로)
			Slot = { "One", "Two", "Three" }, -- 임시값: 무기 슬롯 1·2·3 직접 선택(PC). 3 = 공중 표적 유도탄(전투기만, D-400 — 슬롯이 없는 기종은 눌러도 아무 일도 없다). 터치는 무기 전환 버튼이 세 슬롯을 돌린다
			CycleSlot = "Q", -- 임시값: 다음 무기로(PC)
		},
		SinkJumpKeys = true, -- 임시값(불리언): 항공기 운전 중 Ascend·Descend 키를 ContextActionService 로 먹어 기본 점프(= 하차)를 막는다. 엔진에서 안 먹히면 Keys.Ascend 를 다른 키로 바꾼다(Studio 확인)
		SinkPriority = 3000, -- 임시값: ContextActionService:BindActionAtPriority 우선순위(Enum.ContextActionPriority.High = 3000, 기본 조작 모듈의 Medium 보다 높게)
		SinkActionName = "AircraftKeySink", -- 임시값: 바인딩 이름(운전을 마치면 UnbindAction)
		-- 제약 한도는 기체 질량·관성에 비례한다(D-371, AircraftDrive.constraintLimits): MaxForce = max(VelocityMaxForce, AssemblyMass × ForcePerMass),
		-- MaxTorque = max(AlignMaxTorque, 최대 주축 관성 × TorquePerInertia). 고정 1e8 토크로는 B-2 급(롤 관성 약 2.2e8) 기체의 롤 각가속도가 26도/초² 밖에 안 돼 목표 자세를 놓쳤다(Studio 측정).
		VelocityMaxForce = 100000000, -- 임시값: LinearVelocity.MaxForce 하한(Vector 모드). 가벼운 기체(전투기·헬기)는 이 값 그대로다
		ForcePerMass = 1000, -- 임시값 (studs/초² = 힘/질량): 낼 수 있는 가속도. 중력 196.2 + 급기동(최고 속도 220 × 최대 선회 각속도 1.22 ≈ 269)의 2배 이상(시험이 고정)
		AlignMaxTorque = 100000000, -- 임시값: AlignOrientation.MaxTorque 하한
		TorquePerInertia = 100, -- 임시값 (라디안/초² = 토크/관성): 낼 수 있는 각가속도. 명령 롤 각가속도(롤 각속도 × AlignResponsiveness: 전투기 150도/초 × 18 ≈ 47, 폭격기 규칙(PC·터치) 30도/초 × Bomber.AlignResponsiveness 45 ≈ 23.6)의 2배 이상(시험이 고정)
		AlignResponsiveness = 18, -- 임시값: AlignOrientation.Responsiveness(목표 자세를 따라가는 빠르기. 높을수록 즉각)
		InputDeadzone = 0.05, -- 임시값: 입력 절댓값이 이 값 미만이면 0(6a 와 같은 뜻)
		GroundProbeDistance = 40, -- 임시값 (studs): 기체 바닥 아래로 지면·구조물까지 거리를 재는 레이 길이(착륙·이륙 판정, 레이는 매 프레임 한 번)
		HudRefreshInterval = 0.1, -- 임시값 (초): 항공 HUD 숫자 갱신 간격(Heartbeat 누적기)
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui·좌석 등 WaitForChild 대기 한도
	},

	----------------------------------------------------------------------
	-- 기종별 조종 능력치. 키 = Data/Vehicles 의 항공기 ID. 모델(FlightModel)은 Data/Vehicles 가 정한다: FixedWing(고정익) | Rotary(회전익).
	-- ■ FixedWing(Mil_Fighter_T1): 아케이드 고정익. 입력 Throttle(W/S)=추력(속도 조절), Steer(A/D)=선회(방위 회전 + 기울임), Lift(상승/하강 키·버튼)=기수 올림/내림.
	--   MaxSpeed 최고 속도 / MinFlightSpeed 공중 최저 속도(공중에서는 이 아래로 안 내려가고 실속 없음) / TakeoffSpeed 이 속도 이상에서만 기수를 TakeoffPitchLimit 이상으로 든다
	--   Acceleration 추력 가속 / Deceleration 공중 감속(후진 입력) / GroundFriction 지상에서 입력 없을 때 자연 감속 / Brake 지상 후진 입력 제동
	--   PitchRate 기수 각속도(도/초) / PitchUpLimit·PitchDownLimit 기수 최대 올림·내림(도) / AutoLevelRate 입력 없을 때 수평으로 돌아오는 각속도(도/초)
	--   TurnRate 최대 선회 각속도(도/초) / BankAngle 최대 선회 기울임(도, 시각) / RollRate 기울임 각속도(도/초) / GroundTurnRate 지상 활주 중 최대 방향 전환(도/초) / GroundTurnFullSpeedRatio 그 전환이 전권이 되는 속도 비율(이륙 속도 대비)
	--   TakeoffPitchLimit 지상(이륙 속도 미만)에서 기수 최대 올림(도) / GroundContactHeight 기체 바닥에서 지면까지 이 이하면 지상(활주) 모드(studs)
	--   지상 활주 허용(가장 단순한 쪽, D-160): 별도 활주로 규칙 없이 어느 지면·패드에서나 이륙 속도까지 가속해 떠오른다(공군기지 패드는 활주로 옆 주기장이라 활주로를 요구하지 않는다).
	-- ■ Rotary(Mil_Heli_T1): Throttle=전진·후진, Steer=방위 회전, Lift=상승·하강, Strafe=옆 이동. 키는 Config.Helicopter.
	--   MaxSpeed 전진 최고 속도 / ReverseRatio 후진 최고 속도 비율 / Acceleration·Deceleration 수평 가속·정지 감속 / ClimbSpeed·DescendSpeed 상승·하강 최고 속도 / VerticalAcceleration 수직 가감속
	--   TurnRate 방위 각속도 / TiltAngle 피치 입력 기울기 / BankAngle 롤 입력 기울기 / AttitudeRate 입력 시 각속도 / AutoLevelRate 놓았을 때 수평 복귀 / GroundContactHeight 지상 높이
	----------------------------------------------------------------------
	Stats = {
		Mil_Fighter_T1 = {
			MinTakeoffDistance = 180, -- 임시값 (studs): 현장 소환 시 차체 앞의 평평한 직선 거리
			MaxSpeed = 220, -- 임시값
			MinFlightSpeed = 70, -- 임시값
			TakeoffSpeed = 85, -- 임시값
			Acceleration = 55, -- 임시값
			Deceleration = 25, -- 임시값
			GroundFriction = 20, -- 임시값
			Brake = 70, -- 임시값
			PitchRate = 55, -- 임시값
			PitchUpLimit = 60, -- 임시값
			PitchDownLimit = 70, -- 임시값
			AutoLevelRate = 30, -- 임시값
			TurnRate = 70, -- 임시값
			BankAngle = 60, -- 임시값
			RollRate = 150, -- 임시값
			GroundTurnRate = 35, -- 임시값
			GroundTurnFullSpeedRatio = 0.5, -- 임시값 (배): 지상 활주 중 방향 전환이 전권(GroundTurnRate)이 되는 속도 = TakeoffSpeed × 이 값(그 아래는 속도에 비례해 약해진다)
			TakeoffPitchLimit = 15, -- 임시값
			GroundContactHeight = 3, -- 임시값
		},
		Mil_PatrolPlane_T1 = {
			MinTakeoffDistance = 140, -- 임시값 (studs): 현장 소환 시 차체 앞의 평평한 직선 거리
			MaxSpeed = 165, -- 임시값
			MinFlightSpeed = 52, -- 임시값
			TakeoffSpeed = 66, -- 임시값
			Acceleration = 46, -- 임시값
			Deceleration = 25, -- 임시값
			GroundFriction = 20, -- 임시값
			Brake = 70, -- 임시값
			PitchRate = 55, -- 임시값
			PitchUpLimit = 60, -- 임시값
			PitchDownLimit = 70, -- 임시값
			AutoLevelRate = 30, -- 임시값
			TurnRate = 54, -- 임시값
			BankAngle = 60, -- 임시값
			RollRate = 150, -- 임시값
			GroundTurnRate = 54, -- 임시값
			GroundTurnFullSpeedRatio = 0.5, -- 임시값 (배): 지상 활주 중 방향 전환이 전권(GroundTurnRate)이 되는 속도 = TakeoffSpeed × 이 값(그 아래는 속도에 비례해 약해진다)
			TakeoffPitchLimit = 15, -- 임시값
			GroundContactHeight = 3, -- 임시값
		},
		Mil_Bomber_T1 = {
			MinTakeoffDistance = 230, -- 임시값 (studs): 현장 소환 시 차체 앞의 평평한 직선 거리
			MaxSpeed = 155, -- 임시값
			MinFlightSpeed = 62, -- 임시값
			TakeoffSpeed = 78, -- 임시값
			Acceleration = 42, -- 임시값
			Deceleration = 25, -- 임시값
			GroundFriction = 20, -- 임시값
			Brake = 70, -- 임시값
			PitchRate = 55, -- 임시값
			PitchUpLimit = 60, -- 임시값
			PitchDownLimit = 70, -- 임시값
			AutoLevelRate = 30, -- 임시값
			TurnRate = 70, -- 임시값
			BankAngle = 60, -- 임시값
			RollRate = 150, -- 임시값
			GroundTurnRate = 35, -- 임시값
			GroundTurnFullSpeedRatio = 0.5, -- 임시값 (배): 지상 활주 중 방향 전환이 전권(GroundTurnRate)이 되는 속도 = TakeoffSpeed × 이 값(그 아래는 속도에 비례해 약해진다)
			TakeoffPitchLimit = 15, -- 임시값
			GroundContactHeight = 4, -- 임시값
		},
		Mil_Heli_T1 = {
			MaxSpeed = 95, -- 임시값
			ReverseRatio = 0.4, -- 임시값
			Acceleration = 35, -- 임시값
			Deceleration = 30, -- 임시값
			ClimbSpeed = 36, -- 임시값
			DescendSpeed = 24, -- 임시값
			VerticalAcceleration = 45, -- 임시값
			TurnRate = 70, -- 임시값
			TiltAngle = 18, -- 임시값
			BankAngle = 12, -- 임시값
			AttitudeRate = 60, -- 임시값
			AutoLevelRate = 35, -- 임시값 (도/초): 조작을 놓으면 수평으로 복귀
			StrafeRatio = 0.6, -- 임시값: 측면 이동 최고 속도/전진 최고 속도
			GroundContactHeight = 3, -- 임시값
		},
	},
}
