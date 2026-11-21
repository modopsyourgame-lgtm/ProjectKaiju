--!strict
return {
	HoldKey = "H",
	HoldSeconds = 1, -- 임시값 (초)
	DeploySeconds = 3, -- 임시값 (초)
	RetractSeconds = 3, -- 임시값 (초)
	MaxDeploySpeed = 2, -- 임시값 (studs/초)
	FacingTolerance = 15, -- 고정값(사양): 경사 발사차량의 차체 앞 방향과 화면 중앙 기준
	MaxAimCameraOffset = 240, -- 임시값 (studs): 차량에서 조준 카메라까지 허용 거리
	VerticalPitch = 90, -- 고정값(사양)
	AngledPitch = 45, -- 고정값(사양)
	LaunchPaths = {
		Cruise = {
			BoostHeight = 50, -- 임시값 (studs)
			Clearance = 45, -- 임시값 (studs)
			ProbeAhead = 105, -- 임시값 (studs)
			TerminalDistance = 190, -- 임시값 (studs)
		},
		Ballistic = {
			BoostFraction = 0.15, -- 임시값 (비율)
			ArcHeightFraction = 0.36, -- 임시값 (비율)
			MinArcHeight = 70, -- 임시값 (studs)
			MaxArcHeight = 550, -- 임시값 (studs)
			DurationFactor = 1.35, -- 임시값 (비율)
		},
		-- D-398: 눈에 보이는 호. 유도·좌표 미사일(지상 발사차·함대지)이 위로 솟았다가 표적으로 내려온다. 꼭대기 높이 = 직선 거리 x PeakFraction 을 [MinPeak, MaxPeak] 안으로 자른 값(표적 직선 위로 얼마나 솟는가).
		-- 한 호는 포물선 s(1-s) 모양이고 표적이 움직이면 매 스텝 현재 표적 위치로 끝점이 따라간다. 차량의 FirePreparation.Vehicles[].Path = "Lofted" 로 프로필 차량에도 쓸 수 있다.
		Lofted = {
			PeakFraction = 0.15, -- 임시값 (비율): 꼭대기 높이 = 거리의 15%
			MinPeak = 20, -- 임시값 (studs)
			MaxPeak = 450, -- 임시값 (studs)
			DurationFactor = 1.08, -- 임시값 (비율): 호가 직선보다 길어서(약 6%) 평균 속도가 탄속과 비슷하도록 비행 시간을 늘린다
		},
	},
	AimTolerance = 0.5, -- 임시값 (도)
	AimSettleSeconds = 0.12, -- 임시값 (초): 외형이 목표 각도에 닿는 시간
	QueueTimeout = 25, -- 임시값 (초)
	NoticeSeconds = 3, -- 임시값 (초)
	Visuals = {
		Eq_Launcher_10 = { Launcher = { "p006" }, Pitch = 90 }, -- 고정값: Studio에서 발사관 묶음 확인. 차체/바퀴 제외
	},
	Vehicles = {
		Mil_MissileLauncher_T1 = { Mode = "Vertical", Path = "Cruise", Outriggers = true }, -- 기본 S-400 외형
		Eq_Launcher_01 = { Mode = "Angled", Path = "Ballistic", Outriggers = false }, -- BM-13: 발사 레일 각도 변경
		Eq_Launcher_02 = { Mode = "Angled", Path = "Ballistic", Outriggers = false }, -- BM-21: 발사관 묶음 각도 변경
		Eq_Launcher_06 = { Mode = "Angled", Path = "Ballistic", Outriggers = true }, -- BM-30: 지지대가 확인된 모델만 이동
		Eq_Launcher_07 = { Mode = "Angled", Path = "Cruise", Outriggers = true }, -- Patriot
		Eq_Launcher_08 = { Mode = "Angled", Path = "Ballistic", Outriggers = false }, -- HIMARS: 별도 다리를 만들지 않는다
		Eq_Launcher_10 = { Mode = "Vertical", Path = "Cruise", Outriggers = true }, -- S-400
	},
	Ui = {
		TouchWidth = 64, -- 임시값
		Anchor = { 0.96, 0.45 }, -- 임시값
		ScanStep = 4, -- 임시값
		Width = 190, -- 임시값
		Height = 44, -- 임시값
		Top = 222, -- 임시값
		Margin = 8, -- 임시값
		TextSize = 16, -- 임시값
	}, -- 임시값
	TouchText = {
		Stowed = "준비(꾹)",
		Deployed = "접기(꾹)",
		Deploying = "전개 중",
		Retracting = "접는 중",
		Holding = "계속 꾹",
	},
	Text = {
		Stowed = "H 길게: 발사 준비",
		Deploying = "발사대 전개 중",
		Deployed = "준비 완료 · H 길게: 접기",
		Retracting = "발사대 접는 중",
		Holding = "H 계속 누르기",
		FaceTarget = "차체를 목표 좌표 방향으로 돌리세요",
		CenterTarget = "목표를 화면 중앙 ±15° 안에 맞추세요",
		LauncherNotReady = "H를 길게 눌러 발사 준비를 하세요",
		Moving = "정지한 뒤 발사 준비를 하세요",
		AutoAim = "좌표 자동 조준 중",
		OutOfRange = "사거리 또는 포신 각도 밖입니다",
		InvalidTarget = "유효한 목표 좌표가 아닙니다",
	},
}
