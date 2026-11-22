--!strict
-- [Config 섹션: Debug] 개발용 설정. 출시 전에 검토한다.

return {
	LogLevel = "Info", -- 임시값: "Debug" | "Info" | "Warn" | "Error"

	-- 플레이스홀더 모델 이름표(BillboardGui)
	ShowPlaceholderLabels = true, -- 임시값: 실제 모델로 교체한 뒤에는 끄거나 무시된다
	PlaceholderLabelMaxDistance = 150, -- 임시값 (studs)
	PlaceholderLabelSize = { 150, 20 }, -- 임시값 (px)
	PlaceholderLabelTextSize = 12, -- 임시값 (px)

	-- true 면 서비스 Init/Start 에서 오류가 나면 서버 부팅을 중단한다(개발 중 오류를 놓치지 않기 위한 옵션)
	FailFastOnServiceError = false, -- 임시값

	-- Studio(RunService:IsStudio())에서만: 프로필을 불러올 때 포인트가 이 값보다 적으면 이 값까지 채운다(상점 시험용).
	-- 라이브 서버에서는 절대 지급하지 않는다. 0 이면 끈다. 출시 전에 0 으로 두거나 그대로 둬도 라이브에는 영향이 없다.
	StudioStartPoints = 100000, -- 임시값 (포인트)

	DevTools = {
		Enabled = true, -- 임시값: 출시 전에 false로 바꾸고 DevTools 폴더를 제거한다.
		AllowedUserIds = { 11966953940, 2392673440 }, -- 임시값: modops_yourgame, Dark_Dragon2024
		PanelKey = "F8",
		FreeCamera = {
			WorldSize = 60, -- 임시값 (studs): 일반 화면 이동 속도의 기준 크기
			SpeedPerStud = 0.65, -- 임시값: 장비 크기 대비 초당 이동 거리
			MinSpeed = 3, -- 임시값 (studs/초)
			MaxSpeed = 240, -- 임시값 (studs/초)
			SlowMultiplier = 0.2, -- 임시값: Shift 정밀 이동
			LookRadiansPerPixel = 0.003, -- 임시값 (라디안/px)
			PitchLimitDegrees = 88, -- 임시값: 위아래 시점 한계
			MaxStep = 0.1, -- 임시값 (초): 창 전환 뒤 한 프레임의 최대 이동 시간
		},
		KaijuJoint = { -- D-384: F8 "관절 보정"(Ui/KaijuJointEditor)
			BallSize = 1.2, -- 임시값 (studs): 관절 구 크기
			Color = { 70, 255, 220 }, -- 임시값
			SelectedColor = { 255, 220, 70 }, -- 임시값
			Step = 0.02, -- 임시값: 한 번 누를 때 관절이 조각 크기의 이만큼 움직인다
			CutStep = 0.01, -- 임시값: 한 번 누를 때 절단 경계가 이만큼(0~1 비율) 움직인다
		},
		Calibration = {
			RotationStep = 90, -- 고정값(사양): R/T/Y
			InputPriority = 3000, -- 임시값: 보정 키가 게임 조작보다 우선
			FineRotationStep = 5, -- 고정값(사양): Q/E, Shift+T/Y, 버튼
			PreciseRotationStep = 1, -- 고정값(사양): Shift+Q/E
			AxisMisalignmentDegrees = 10, -- 고정값(사양): 자동 축 조사 기준

			MaxGripOffset = 1, -- 임시값: 원본 모델 길이로 정규화
			LogDays = 14, -- 임시값 (일): tools/equipment/collectCalibration 이 읽는 Studio·플레이어 로그의 기간(파일 이름 시각 기준)
			Turret = {
				BodyColor = { 120, 120, 120 }, -- 임시값
				TurretColor = { 60, 160, 255 }, -- 임시값
				BarrelColor = { 255, 80, 80 }, -- 임시값
				RayDistance = 10000, -- 임시값 (studs)
				PivotSize = 0.6, -- 임시값 (studs)
				YawColor = { 70, 255, 220 }, -- 임시값
				PitchColor = { 255, 220, 70 }, -- 임시값
				PreviewYaw = 35, -- 임시값 (도)
				PreviewPitch = 15, -- 임시값 (도)
			},
			Tour = {
				PersonMeters = 1.75, -- 임시값 (m)
				FrontGap = 14, -- 임시값 (studs)
				MarkerGap = 2, -- 임시값 (studs)
				ArrowMinLength = 6, -- 임시값 (studs)
				ArrowMaxLength = 18, -- 임시값 (studs)
				ArrowRatio = 0.3, -- 임시값
				ArrowThickness = 0.24, -- 임시값 (studs)
				PoleWidth = 0.25, -- 임시값 (studs)
				Clearance = 180, -- 임시값 (studs): 지형과 건물 위 로컬 미리보기 높이
				CameraAngle = { 1, 0.65, 0.8 }, -- 임시값: 측면·상부가 보이는 방향
				CameraNearMargin = 2, -- 임시값 (studs): 근접 클리핑 여유
				PreviewFogEnd = 16000, -- 임시값 (studs): 미리보기 동안 먼 대형 외형 표시
				CameraPadding = 0.86, -- 임시값: 화면 여백
				MinVisibleFraction = 0.2, -- 임시값: 매우 낮은 화면의 최소 구도 영역
				ReviewHeaderHeight = 72, -- 임시값 (px): 이름, 검토 이유, 공유 장비 각 한 줄
				ReviewTurnDegrees = 15, -- 임시값 (도): 품질 검토의 좌우 회전 간격
				ReviewTextSize = 16, -- 임시값 (px)
				HudWidth = 720, -- 임시값 (px)
				HeaderHeight = 55, -- 임시값 (px)
				HudGap = 6, -- 임시값 (px)
			},
			MarkerSize = 0.55, -- 임시값 (studs)
			SelectionDistance = 120, -- 임시값 (studs): 가까운 내 차량을 먼저 선택
			RiflePreviewHeight = 3, -- 임시값 (studs): 손에 든 소총 위에 미리보기 표시
			MaxSeatOffset = 600, -- 임시값 (studs): 보정 로그의 좌석 좌표 검증 한도
			SeatStep = 0.15, -- 임시값 (studs)
			ScaleStep = 0.025, -- 임시값
			MinScale = 0.75, -- 임시값
			MaxScale = 1.25, -- 임시값
		},
		NearbyOffset = 18, -- 임시값 (studs)
		CleanupRadius = 150, -- 임시값 (studs)
		TargetSize = { 12, 20, 12 }, -- 임시값 (studs)
		TargetHealth = 1000, -- 임시값
		MaxTargets = 12, -- 임시값 (서버 전체)
		FirstTargetId = -1000000, -- 임시값: Studio 플레이어 ID와 구분
		MaxSpeedup = 120, -- 임시값 (배)
		MaxPointGrant = 1000000, -- 임시값 (한 요청)
		InfoInterval = 1, -- 임시값 (초)
		MaxPanelWidth = 620, -- 임시값 (px)
		MaxPanelHeight = 660, -- 임시값 (px)
		RowHeight = 40, -- 임시값 (px)
		Landmarks = {
			-- D-405 새 맵(v3) 기준(지도 격자 = 정규화 좌표 × 1000). 기지 위치는 Config.Map.Bases, 도시는 Cities.Zones, 강 하구는 Config.Map.Nav.Mouths 를 따른다.
			{ "북부 기지", 450, 60 }, -- 임시값 (지도 격자)
			{ "서부 산록 기지", 220, 450 }, -- 임시값
			{ "남쪽 만 해군기지", 380, 900 }, -- 임시값
			{ "공군기지", 250, 800 }, -- 임시값
			{ "동쪽 만 해군기지", 620, 520 }, -- 임시값
			{ "항구 도시", 575, 375 }, -- 임시값
			{ "합류점 도시", 465, 340 }, -- 임시값
			{ "남쪽 만 도시", 450, 705 }, -- 임시값
			{ "호숫가 도시", 360, 48 }, -- 임시값
			{ "동쪽 만 앞바다", 680, 470 }, -- 임시값
			{ "활주로", 250, 812 }, -- 임시값
			{ "강 A 하구", 600, 455 }, -- 임시값
			{ "심해", 920, 500 }, -- 임시값 (바다형 괴수 스폰)
		},
	},

	TestSpawn = {
		Enabled = true, -- 임시값: 공용 테스트 스폰. 출시 전 false로 바꾼다.
		X = -3800, -- 임시값 (studs): 서남부 공군기지(Config.Map.Bases BaseAir (0.25, 0.80) = 월드 (-3750, 4500)) 활주로 남쪽 공터의 월드 X(D-405: 새 맵 v3)
		Z = 4900, -- 임시값 (studs): 공터 첫 줄의 월드 Z(활주로·기지 영역 남쪽. 시험이 배포 계획에서 한 줄이 육지·기지·건물·도로 밖임을 지킨다)
		Spacing = 48, -- 임시값 (studs): 대형 괴수도 겹치지 않는 스폰 간격
		Columns = 25, -- 임시값: 활주로와 나란히 놓는 한 줄의 자리 수
	},

	-- 2b단계 클랜(전부 임시값, 라이브에서도 안전한 진단용)

	-- 3b단계 맵 생성 진단(전부 임시값 불리언, 시험·Studio 빠른 확인용. 라이브에서는 모두 false)
	MapSkipTerrain = false, -- 임시값(불리언): true 면 Terrain 단계를 건너뛴다(계획·인스턴스·스폰만 확인할 때)
	MapSkipInstances = false, -- 임시값(불리언): true 면 인스턴스 생성 단계를 건너뛴다
	MapLogVerbose = false, -- 임시값(불리언): true 면 타일·배치 단위로 자세히 Debug 로그를 남긴다

	-- 4단계 Studio 확인용 더미 표적(Studio 에서 혼자 접속해도 사격감을 볼 수 있게). 더미는 모든 진영의 적이고 포인트를 주지 않는다(피아 판정 우회 태그).
	-- 켜짐 조건 = Enabled 이고 (StudioOnly 가 아니거나 RunService:IsStudio()). 라이브에서는 StudioOnly 때문에 꺼진다. 출시 전에 Enabled 를 false 로 두어도 된다.
	CombatDummies = {
		Enabled = true, -- 임시값(불리언)
		StudioOnly = true, -- 임시값(불리언)
		Health = 500, -- 임시값 (체력)
		RespawnSeconds = 5, -- 임시값 (초): 죽은 뒤 이 시간이 지나면 같은 자리에 새로 만든다(Humanoid 는 죽으면 되살릴 수 없다)
		PerMilitaryBase = 3, -- 임시값 (개): 기지마다 군 스폰 패드 근처에 두는 더미 수
		PerCivilianSpawns = 5, -- 임시값 (개): 민간인 스폰 지점(앞에서부터) 근처에 두는 더미 총수
		DistanceFromSpawn = 25, -- 임시값 (studs): 스폰 지점에서 더미까지 거리(스폰 방향 앞쪽에 부채꼴로)
		FanDegrees = 40, -- 임시값 (도): 더미들이 퍼지는 부채꼴 각도
		MapWaitTimeout = 120, -- 임시값 (초): 맵 준비를 기다리는 한도(넘으면 Config.Spawn.Pads 근처로 둔다)
		HeightOffset = 0.5, -- 임시값 (studs): 지면 윗면에서 더미 몸통 아랫면까지 띄우는 높이
	},

	-- 5a단계 괴수 진단(전부 임시값 시험용 스위치. 라이브에서는 기본값 그대로 둔다)
	Monster = {
		ForceMonsterId = "", -- 임시값(문자열): 비어 있지 않으면 모든 괴수 스폰이 이 괴수 ID 로 나온다(해금 검사·선택 무시. 시험·Studio 빠른 확인용). 라이브에서는 비워 둔다
		SkipPickWindow = false, -- 임시값(불리언): true 면 괴수 선택 창 대기 없이 바로 스폰한다(Studio 에서 빠르게 확인할 때)
		VerboseLog = false, -- 임시값(불리언): true 면 환경 전환·드레인·공격 판정을 Debug 로그로 자세히 남긴다
	},

	-- 5b단계 감지·비행 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Detection = {
		VerboseLog = false, -- 임시값(불리언): true 면 감지 집합 변화·전송을 Debug 로그로 남긴다
		IncludeDummies = true, -- 임시값(불리언): true 면 Tag.CombatDummy 더미(4단계, Studio 에만 있다)도 감지 대상이다. Studio 에서 혼자 괴수로 접속해도 빨간 테두리를 볼 수 있다
	},
	Flight = {
		VerboseLog = false, -- 임시값(불리언): true 면 이륙·착륙·서버 점검(속도·고도 위반)을 Debug 로그로 남긴다
	},

	-- 6a단계 차량 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Vehicle = {
		VerboseLog = false, -- 임시값(불리언): true 면 소환·탑승·하차·디스폰·속도 점검을 Debug 로그로 남긴다
		SkipDefaultVehicles = false, -- 임시값(불리언): true 면 맵 기본 차량 스폰을 건너뛴다(맵·소환만 확인할 때)
	},

	-- 6b단계 투사체·차량 무기 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Projectile = {
		VerboseLog = false, -- 임시값(불리언): true 면 투사체 발사·폭발·거절을 Debug 로그로 자세히 남긴다
		ForceUnlimitedAmmo = false, -- 임시값(불리언): true 면 차량 무기 탄약을 줄이지 않는다(Studio 에서 폭발·조준을 반복 확인할 때. 라이브에서는 반드시 false)
	},

	-- 6c단계 항공 차량 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Aircraft = {
		VerboseLog = false, -- 임시값(불리언): true 면 항공 점검(속도·고도·경계 위반)·충돌 추정·피해를 Debug 로그로 자세히 남긴다
		DisableCrashDamage = false, -- 임시값(불리언): true 면 충돌 피해를 주지 않는다(Studio 에서 이착륙·조종을 반복 확인할 때. Config.Aircraft.Crash.Enabled 와 별개의 개발용 스위치, 라이브에서는 반드시 false)
	},

	-- 7a단계 함선 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Ship = {
		VerboseLog = false, -- 임시값(불리언): true 면 함선 점검(속도·항행 불가·수면 높이 위반)·소환 자세·항행 마스크 전송을 Debug 로그로 자세히 남긴다
		DisableNavCheck = false, -- 임시값(불리언): true 면 서버가 항행 불가 점검(Reason Nav)을 하지 않는다(Studio 에서 지형·마스크 문제를 분리해 확인할 때. 라이브에서는 반드시 false)
	},
	-- 7b 항모 갑판. 소환 패드 후보·스폰 선택·수리 틱 로그.
	Carrier = {
		VerboseLog = false, -- 임시값(불리언): true 면 갑판 패드 계산·갑판 부활 위치·수리 틱(대상·회복량)·선택 변경을 Debug 로그로 자세히 남긴다
	},

	-- 8단계 기지 구조물 HP·반파·방공 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Base = {
		VerboseLog = false, -- 임시값(불리언): true 면 구조물 피해·반파 진입·재건·알림을 Debug 로그로 자세히 남긴다
		StructureDamageMultiplier = 1, -- 임시값 (배, 라이브 1): 구조물 피해에 곱한다(Studio 에서 반파를 빨리 보려면 키운다)
		RebuildTimeScale = 1, -- 임시값 (배, 라이브 1): Config.Base.RebuildSeconds 에 곱한다(Studio 에서 30분 재건을 빨리 보려면 줄인다. 반파로 들어가는 순간 RebuildAt 계산에만 쓴다)
	},
	AntiAir = {
		VerboseLog = false, -- 임시값(불리언): true 면 포탑 생성·표적 선택·발사·거절을 Debug 로그로 자세히 남긴다
		Disabled = false, -- 임시값(불리언, 라이브 false): true 면 모든 포탑이 쏘지 않는다(Studio 에서 괴수 시험을 포탑 없이 할 때)
	},

	-- 9a단계 건물 파괴 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Destruction = {
		VerboseLog = false, -- 임시값(불리언): true 면 분할·조각 제거·붕괴·복구·접촉 점검을 Debug 로그로 자세히 남긴다
		Disabled = false, -- 임시값(불리언, 라이브 false): true 면 건물 파괴를 하지 않는다(Studio 에서 괴수 시험을 건물 그대로 둘 때). 모든 피해 입력을 무시하므로 중화기(전차·미사일·함포)의 기지 구조물 HP 피해도 함께 꺼진다(괴수 근접은 BaseService 가 직접 처리해 계속 깎임)
		RestoreTimeScale = 1, -- 임시값 (배, 라이브 1): Config.Destruction.RestoreSeconds 에 곱한다(Studio 에서 30분 복구를 빨리 보려면 줄인다. 첫 파괴 때 복구 시각 계산에만 쓴다)
	},

	-- 10a단계 파밍 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Farm = {
		VerboseLog = false, -- 임시값(불리언): true 면 지점 생성·상호작용·굴림·재충전·정리를 Debug 로그로 자세히 남긴다
		ForceItemId = "", -- 임시값(문자열): 비어 있지 않으면 굴림이 항상 이 상품 ID 를 낸다(Studio 확인용. 해금·보유 제외 규칙은 그대로 적용되고, 제외되면 정상 굴림으로 돌아간다). 라이브에서는 비워 둔다
		RefillTimeScale = 1, -- 임시값 (배, 라이브 1): Config.Farm.Refill.Seconds 에 곱한다(Studio 에서 재충전을 빨리 보려면 줄인다. 지점을 비우는 순간 재충전 시각 계산에만 쓴다)
	},

	-- 10b단계 건설·개조 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Build = {
		VerboseLog = false, -- 임시값(불리언): true 면 설치·철거·피해·경보 점검·알림을 Debug 로그로 자세히 남긴다
		IgnoreKeepOut = false, -- 임시값(불리언, 라이브 false): true 면 기지·스폰 금지 반경 검사를 건너뛴다(Studio 에서 기지 옆에 설치해 보려는 용도)
		AlarmCooldownScale = 1, -- 임시값 (배, 라이브 1): Config.Build.Alarm.DeviceCooldown 에 곱한다(Studio 에서 경보를 자주 울려 보려면 줄인다)
	},
	Mod = {
		VerboseLog = false, -- 임시값(불리언): true 면 설치·효과 적용·위장막 샘플링을 Debug 로그로 자세히 남긴다
		FreeInstall = false, -- 임시값(불리언, 라이브 false): true 면 해금·파밍 부품 없이도 설치할 수 있다(Studio 확인용. 소모도 하지 않는다)
	},

	-- 11단계 무전 진단(전부 임시값 스위치. 라이브에서는 기본값 그대로 둔다)
	Radio = {
		VerboseLog = false, -- 임시값(불리언): true 면 채널 생성·삭제·멤버 조정·송신 시작/끝·음성 자격·Wire 조정을 Debug 로그로 자세히 남긴다
		DisableVoice = false, -- 임시값(불리언, 라이브 false): true 면 음성 Wire 를 만들지 않는다(텍스트 무전만 확인할 때)
		ForceVoiceEnabled = false, -- 임시값(불리언, 라이브 false): true 면 음성 자격 조회를 건너뛰고 모두 자격 있음(Yes)으로 본다(Studio 에서 송신·Wire 조정을 확인하는 용도. 실제 음성은 게시 후 계정 2개로만 확인된다)
	},

	-- 13단계 성능 측정(Config.Perf 가 간격·예산을 정한다). 켜면 [PERF] 한 줄 로그를 주기적으로 남긴다. 라이브 기본은 꺼짐이고, 측정할 때만 켠다.
	Perf = {
		ServerLog = false, -- 임시값(불리언, 라이브 false): true 면 서버 PerfService 가 [PERF] 로그를 남긴다
		ClientLog = false, -- 임시값(불리언, 라이브 false): true 면 클라이언트 PerfController 가 [PERF] 로그를 남기기 시작한다
	},
	Uptime = {
		Enabled = false, -- 임시값: 운영 로그 [UPTIME] 켜기
		IntervalSeconds = 300, -- 임시값 (초): 서버 상태 기록 간격
		TrackConnections = false, -- 임시값: Janitor에 등록된 연결의 진단용 집계
		SoakTimeScale = 1, -- 임시값: Studio 장기 테스트가 환산에 쓰는 배율
	},
}
