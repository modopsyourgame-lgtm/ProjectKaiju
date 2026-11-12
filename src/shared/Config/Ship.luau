--!strict
-- [Config 섹션: Ship] 7a단계 군 함선 3종(구축함·전함·항공모함 선체)의 조종·항행 제한·서버 점검·하차·클라이언트 입력 수치. 계약: docs/stages/stage-7a.md, 결정 D-172~D-186.
-- 함선 식별자·구조는 Data/Vehicles(Class = "Ship", Weapons, TurretPart), 모양은 Assets/Vehicles, 순수 규칙은 Logic/{ShipDrive,ShipCheck,NavPack,ShipHudState}.
-- 무장 수치는 Config.VehicleWeapons, 내구도는 Config.Vehicle.Stats[ID].MaxHealth(6a), 소환 지점 범위는 Config.Vehicle.Summon.RangeByKind.Ship.
-- 조종 표를 Config.Vehicle.Stats[ID].Drive 에 두지 않는 이유: 그 키가 있으면 6a 지상 점검(VehicleRules.driveStats)이 함선을 잡는다(6c Config.Aircraft 와 같다, D-173).
-- 길이 studs, 시간 초, 속도 studs/초, 각도 도(순수 모듈은 라디안으로 바꿔 돌려준다). 전부 임시값이다(플레이 테스트하며 조정). 수치가 아닌 불리언·이름 표도 사용자가 바꿀 수 있다.
-- 수면 높이 = MapService.getWaterY()(= Config.Map.GroundY - WaterDrop). 선체 중심 높이 = 수면 - 흘수(Draft) + 선체 높이 / 2(Assets 몸체 Size.Y).

return {
	----------------------------------------------------------------------
	-- 항행 제한(사양: "함선은 바다와, 폭이 기준값 이상인 강 구간만 항행할 수 있다. 기준 미만 구간에 진입할 수 없다"). 판정 = 3a 항행 마스크(Config.Map.NavMinWidth 가 기준 폭).
	-- 클라이언트는 서버가 압축해 보낸 비트맵(Logic/NavPack)으로 진행 방향 앞쪽 탐침점을 검사해 막는다. 서버는 선체 중심이 항행 불가인 점검 틱이 연속이면 강제 정지한다(Logic/ShipCheck).
	----------------------------------------------------------------------
	Nav = {
		ProbeMargin = 40, -- 임시값 (studs): 탐침점 = 선체 중심에서 진행 방향으로 (선체 반길이 + 이 값). 이 점이 항행 불가이면 그 방향 속도를 0 으로 만든다. 선체 반폭(항모 20)·정지 여유·해안 경사(흘수가 닿지 않는 깊이)보다 커야 한다(ship_config.spec)
		ProbeMinSpeed = 0.5, -- 임시값 (studs/초): 속력(절댓값)이 이 값 미만이면 진행 방향을 입력(Throttle 부호)으로 본다(정지 중 앞으로 가려 할 때 막힘 판정용)
		BlockedClearSeconds = 0.5, -- 임시값 (초): 막힘 경고('항행 불가 구간')가 풀린 뒤에도 문구를 유지하는 시간(깜빡임 방지, HUD 전용)
	},

	----------------------------------------------------------------------
	-- 수면 유지(클라이언트 조종 중). 부력·파도 물리는 없다: 선체 중심 높이를 목표 높이(수면 - 흘수 + 반높이)에 P 제어 수직 속도로 붙잡는다.
	----------------------------------------------------------------------
	Surface = {
		HoldGain = 3, -- 임시값 (1/초): 수직 속도 = (목표 높이 - 현재 높이) × 이 값(MaxVerticalSpeed 로 자른다)
		MaxVerticalSpeed = 10, -- 임시값 (studs/초): 수직 속도 상한(스치는 충돌 뒤 튀어 오르지 않게)
	},

	----------------------------------------------------------------------
	-- 서버 점검(VehicleService 의 공용 점검 틱, Logic/ShipCheck) — 운전자가 있는 살아 있는 함선만.
	-- 점검 주기 = Config.Aircraft.Check.CheckInterval(공용 누적기: 항공·함선을 같은 Heartbeat 누적기·같은 틱에서 처리, D-180). 이 섹션에는 주기 키를 두지 않는다.
	----------------------------------------------------------------------
	Check = {
		SpeedTolerance = 1.5, -- 임시값 (배): 수평 속도 한도 = ShipDrive.maxSpeed × VehicleSpeedScale × 이 값. 1 초과여야 한다
		StallAllowanceSeconds = 2, -- 임시값 (초): 예산 상한 = 한도 × 이 시간(네트워크가 잠깐 멈췄다 따라붙는 정상 항해 허용)
		ViolationTicks = 4, -- 임시값 (번): 연속 속도 위반이 이 횟수면 강제 정지(점검 주기 × 이 값 ≥ 1 초)
		NavViolationTicks = 3, -- 임시값 (번): 선체 중심이 항행 불가인 점검 틱이 연속 이 횟수면 강제 정지(Reason Nav). 2 이상(한 번의 표본 지터로 멈추지 않게)
		WaterBand = {
			Above = 12, -- 임시값 (studs): 선체 중심 높이가 목표 높이보다 이만큼 넘게 높으면 즉시 위반(Reason Water. 배가 날아오르는 악용)
			Below = 12, -- 임시값 (studs): 목표 높이보다 이만큼 넘게 낮으면 즉시 위반(가라앉는·해저로 빠지는 악용)
		},
		ForcedLockSeconds = 5, -- 임시값 (초): 강제 정지된 운전자가 운전석에 다시 앉지 못하는 시간
		StopOnViolation = true, -- 임시값(불리언): 위반 시 마지막 정상 위치로 되돌리고 속도를 0 으로 만든다(운전자 해제는 항상)
	},

	----------------------------------------------------------------------
	-- 하차(6a 지상 기준 하차 위치는 함선에서 물에 빠진다 → 갑판 위 좌석 곁으로 내린다. Logic/VehicleRules.deckExitCandidates)
	----------------------------------------------------------------------
	Exit = {
		Candidates = { "Right", "Left", "Back", "Front" }, -- 임시값: 내리는 좌석 기준 후보 순서(오른쪽 → 왼쪽 → 뒤 → 앞). 모두 막히면 마지막 후보
		SideOffset = 3.5, -- 임시값 (studs): 좌석 중심에서 후보까지 수평 거리(좌석 폭 2 + 캐릭터 폭 여유)
		Lift = 3.5, -- 임시값 (studs): 좌석 중심 높이 위로 올린 높이(발이 갑판 위에 놓이게)
	},

	----------------------------------------------------------------------
	-- 항행 마스크 전송(Ship.GetNavMask). 서버가 plan.Terrain.Water 를 1비트/셀 비트맵으로 압축한 문자열을 한 번만 만들어 캐시한다(Logic/NavPack).
	----------------------------------------------------------------------
	NavMaskNet = {
		MaxPayloadChars = 200000, -- 임시값 (글자): 클라이언트가 받아들이는 압축 문자열 길이 상한(비정상 응답 거름. 맵 10000 / 셀 20 = 500x500 셀 ≈ 41700자)
	},

	----------------------------------------------------------------------
	-- 클라이언트 조종(ShipDriveController, ShipController). 서버는 이 값을 신뢰하지 않는다(서버는 Check 로 점검).
	-- 추력·선회 입력은 운전석 VehicleSeat 의 ThrottleFloat/SteerFloat(Config.Vehicle.Client.InputSource 를 따른다, D-131). 상승·하강 입력은 없다.
	-- 하차는 Roblox 기본 점프(Space)이고 함선은 Space 를 쓰지 않으므로 키를 먹지 않는다(항공 SinkJumpKeys 와 다름).
	----------------------------------------------------------------------
	Client = {
		Keys = {
			Slot = { "One", "Two" }, -- 임시값: 무기 슬롯 1·2 직접 선택(PC)
			CycleSlot = "Q", -- 임시값: 다음 무기로(PC)
		},
		VelocityMaxForce = 100000000, -- 임시값: LinearVelocity.MaxForce(Vector 모드. 중력·관성을 이기고 목표 속도를 따라가게 크게)
		AlignMaxTorque = 100000000, -- 임시값: AlignOrientation.MaxTorque
		VelocityFeedbackLead = 3, -- 임시값 (studs/s): 대형 선체의 수중 저항을 보상하는 속도 추적 차이 상한
		ForceGravityMargin = 1.35, -- 임시값: 대형 선체의 중력을 버티고 수면 높이를 회복할 힘
		AlignAccelerationDegrees = 120, -- 임시값 (도/초²): 선체 관성을 이기고 조종 목표 각도를 따라가는 제약 한도
		AlignResponsiveness = 12, -- 임시값: AlignOrientation.Responsiveness(목표 방위를 따라가는 빠르기. 큰 배라 항공보다 느리게)
		InputDeadzone = 0.05, -- 임시값: 입력 절댓값이 이 값 미만이면 0(6a 와 같은 뜻)
		HudRefreshInterval = 0.1, -- 임시값 (초): 함선 HUD(무기 전환 버튼 보임 등) 갱신 간격(Heartbeat 누적기)
		NavFetchRetrySeconds = 3, -- 임시값 (초): 항행 마스크 조회가 실패(nil·오류)했을 때 다시 부르는 간격(서버 호출 제한보다 길게)
		NavFetchMaxAttempts = 10, -- 임시값 (번): 항행 마스크 조회 재시도 상한(넘으면 포기하고 탐침 없이 서버 점검에 맡긴다)
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui·좌석 등 WaitForChild 대기 한도
	},

	----------------------------------------------------------------------
	-- 함선별 조종 능력치. 키 = Data/Vehicles 의 함선 ID. 구축함 빠르고 민첩 / 전함 중간 / 항모 느리고 둔함.
	--   MaxSpeed 전진 최고 속도 / ReverseRatio 후진 최고 속도 비율 / Acceleration 가속 / Deceleration 입력 없을 때 자연 감속(물 저항) / Brake 반대 방향 입력 제동
	--   TurnRate 최대 선회 각속도(도/초, TurnFullSpeedRatio 이상 속도에서) / StillTurnRatio 정지 중 선회 비율(0~1: 정지해도 느리게 돈다, 속력에 비례해 TurnRate 까지 커진다)
	--   TurnFullSpeedRatio 선회가 전권이 되는 속도 비율(최고 속도 대비) / Draft 흘수(선체가 물에 잠기는 깊이)
	-- 선회 각속도 = TurnRate × (StillTurnRatio + (1 - StillTurnRatio) × min(1, |속도| / (MaxSpeed × scale × TurnFullSpeedRatio))) (Logic/ShipDrive 머리말이 정본)
	----------------------------------------------------------------------
	Stats = {
		Mil_Destroyer_T1 = {
			MaxSpeed = 55, -- 임시값
			ReverseRatio = 0.4, -- 임시값
			Acceleration = 12, -- 임시값
			Deceleration = 6, -- 임시값
			Brake = 20, -- 임시값
			TurnRate = 28, -- 임시값
			StillTurnRatio = 0.25, -- 임시값
			TurnFullSpeedRatio = 0.5, -- 임시값
			Draft = 4, -- 임시값
		},
		Mil_Battleship_T1 = {
			MaxSpeed = 42, -- 임시값
			ReverseRatio = 0.35, -- 임시값
			Acceleration = 8, -- 임시값
			Deceleration = 5, -- 임시값
			Brake = 16, -- 임시값
			TurnRate = 18, -- 임시값
			StillTurnRatio = 0.2, -- 임시값
			TurnFullSpeedRatio = 0.5, -- 임시값
			Draft = 5, -- 임시값
		},
		Mil_Carrier_T1 = {
			MaxSpeed = 30, -- 임시값
			ReverseRatio = 0.3, -- 임시값
			Acceleration = 5, -- 임시값
			Deceleration = 4, -- 임시값
			Brake = 12, -- 임시값
			TurnRate = 10, -- 임시값
			StillTurnRatio = 0.15, -- 임시값
			TurnFullSpeedRatio = 0.5, -- 임시값
			Draft = 6, -- 임시값
		},
	},
}
