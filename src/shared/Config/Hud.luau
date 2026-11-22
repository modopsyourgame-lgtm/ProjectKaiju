--!strict
-- [Config 섹션: Hud] 12단계 통합 HUD 배치 점검의 기준(Logic/HudAudit·HudLayout 이 읽는다). 계약: docs/stages/stage-12-13.md §3~§4, 결정 D-303~.
-- 게임플레이 수치가 아니라 "화면에서 무엇을 어떤 조건으로 검사하는가"의 표다. 좌표는 UIScale 적용 전 px(= 실제 화면 ÷ 배율).
-- 장면(Scenes)의 Groups 는 그 상황에서 동시에 보이는 HUD 묶음 이름(HudLayout.GROUPS 와 같은 문자열). 새 HUD 를 만들면 여기와 HudLayout 에 함께 추가한다.

return {
	-- 검사 화면(원본 크기 = 실제 화면 px). Touch = 터치 UI 판정(Config.Platform.Mobile 배율·터치 버튼 포함)
	Screens = {
		{ Id = "Pc1280x720", W = 1280, H = 720, Touch = false }, -- 임시값
		{ Id = "Touch360x640", W = 360, H = 640, Touch = true }, -- 임시값: 세로 휴대폰
		{ Id = "Touch667x375", W = 667, H = 375, Touch = true }, -- 임시값: 가로 휴대폰(작은 쪽)
		{ Id = "Touch640x300", W = 640, H = 300, Touch = true }, -- 임시값: 낮은 가로 화면
		{ Id = "Touch844x390", W = 844, H = 390, Touch = true }, -- 임시값: 가로 휴대폰(노치 있는 쪽)
	},

	-- 규칙
	MinButtonPx = 44, -- 임시값 (px): 버튼(Kind = "Button")의 짧은 변 × 배율이 이 값 이상이어야 한다(화면에 실제로 보이는 크기 기준)
	OverlapTolerance = 0, -- 임시값 (px²): 겹침 허용 면적. 사양 목표는 0. 단계별 겹침 허용 표를 대체한다(그 표는 삭제)
	-- 같은 부모 아래 자식 요소는 부모와 겹쳐도 된다(Element.Parent). 아래 종류 쌍은 겹침 검사에서 제외한다(조준선 한가운데에 재장전 막대가 놓이는 식의 의도된 겹침).
	ExemptKindPairs = { "Marker|Bar", "Marker|Marker", "Reserved|Reserved" }, -- 임시값: "종류A|종류B"(사전순). Reserved|Reserved: Roblox 기본 UI 끼리는 우리가 어쩔 수 없다

	-- 위쪽 안전 영역 추정(ScreenGui.ScreenInsets = CoreUISafeInsets 인 화면은 원점이 이만큼 아래로 내려간다). 실제 픽셀 → 검사는 ÷배율로 환산한다.
	-- 모르면 Studio 에서 확인한다(사용자 확인 목록). 0 으로 두면 이 영향을 무시한다.
	TopInsetPx = { Pc = 58, Touch = 58 }, -- 임시값 (px)

	-- Roblox 기본 UI 추정 영역을 검사에 넣는가. 이름: Jump·Thumbstick·PlayerList·Chat(Config.Ui.Combat 의 *Reserve 크기, CombatUiState.reservedRects) + TopLeft·TopRight(위쪽 모서리 Roblox 메뉴·채팅·목록 아이콘 줄: 폭 TopCornerWidthPx, 높이 = 안전 영역 위쪽 inset).
	-- 터치: 점프 버튼만 화면에 고정된 눌림 대상이라(CoreGui 가 위에 그려 우리 버튼을 가린다) 겹침 0 을 강제한다. 이동 스틱(DynamicThumbstick)은 터치한 곳에 나타나고 GUI 버튼이 먼저 입력을 받아 겹쳐도 눌림에 지장이 없다 → 제외(사용자 확인 목록).
	-- 플레이어 목록·채팅 창은 휴대폰에서는 위쪽 모서리 아이콘 줄에 접혀 있다(TopLeft·TopRight). PC 는 창이 펼쳐져 있어 큰 추정 영역(PlayerList·Chat)을 쓴다.
	ReservedTouch = { "Jump", "TopLeft", "TopRight" }, -- 임시값: 터치에서 검사할 예약 영역
	ReservedPc = { "PlayerList", "Chat" }, -- 임시값: PC 에서 검사할 예약 영역
	TopCornerWidthPx = 150, -- 임시값 (px, 배율 적용 전): 위쪽 모서리 Roblox 아이콘 줄 폭(메뉴·채팅 아이콘 자리 = Config.Ui.AircraftHud.MenuReserve 의 폭과 같다)

	-- 장면 = 동시에 보이는 HUD 묶음. 모든 장면 × 모든 화면에서 겹침 0 이어야 한다.
	-- CoreCountdown = 부활·전환 카운트다운 알약(사망·전환 대기 중에만 보이고 그때는 전투·운전 HUD 가 숨는다 — 살아 있는 장면에는 넣지 않는다).
	Scenes = {
		{
			Id = "CivilianWalk",
			Groups = {
				"Boarding",
				"RadarHuman",
				"Core",
				"Combat",
				"FarmGarageOpen",
				"BuildOpen",
				"ClanCoordination",
				"FarmToast",
				"BuildToast",
			},
		},
		{
			Id = "CivilianBuildMode",
			Groups = { "RadarHuman", "Core", "Combat", "BuildOpen", "BuildModeBar", "ClanCoordination", "BuildToast" },
		},
		{
			Id = "CivilianVehicle",
			Groups = {
				"Boarding",
				"RadarHuman",
				"Core",
				"VehicleHud",
				"VehicleWeaponHud",
				"FarmGarageOpen",
				"BuildOpen",
				"ClanCoordination",
				"FarmToast",
				"BuildToast",
			},
		},
		{
			Id = "MilitaryWalk",
			Groups = {
				"Boarding",
				"RadarHuman",
				"Core",
				"Combat",
				"VehicleSummonOpen",
				"SpawnChoiceOpen",
				"ClanCoordination",
				"BaseToast",
			},
		},
		{
			Id = "MilitaryGroundVehicle",
			Groups = {
				"Boarding",
				"RadarHuman",
				"Core",
				"FirePreparation",
				"GunFreeLook",
				"GroundSwitch",
				"AirLock",
				"VehicleHud",
				"VehicleWeaponHud",
				"VehicleSummonOpen",
				"SpawnChoiceOpen",
				"ClanCoordination",
				"BaseToast",
			},
		},
		{
			Id = "MilitaryAircraft",
			Groups = {
				"Boarding",
				"RadarHuman",
				"Core",
				"VehicleHud",
				"VehicleWeaponHud",
				"AircraftHud",
				"AircraftFlare",
				"AircraftWarning",
				"AirLock",
				"VehicleSummonOpen",
				"SpawnChoiceOpen",
				"ClanCoordination",
				"BaseToast",
			},
		},
		{
			Id = "MilitaryHelicopter",
			Groups = {
				"Boarding",
				"RadarHuman",
				"Core",
				"VehicleHud",
				"VehicleWeaponHud",
				"AircraftHud",
				"AircraftWarning",
				"Helicopter",
				"VehicleSummonOpen",
				"SpawnChoiceOpen",
				"ClanCoordination",
				"BaseToast",
			},
		},
		{
			Id = "MilitaryShip",
			Groups = {
				"Boarding",
				"RadarHuman",
				"Core",
				"VehicleHud",
				"VehicleWeaponHud",
				"ShipHud",
				"VehicleSummonOpen",
				"SpawnChoiceOpen",
				"ClanCoordination",
				"BaseToast",
			},
		},
		{
			Id = "MilitaryDead",
			Groups = { "RadarHuman", "Core", "CoreCountdown", "SpawnChoiceOpen", "BaseToast" },
		},
		{ Id = "MonsterDead", Groups = { "RadarMonster", "Core", "CoreCountdown", "MonsterSelectOpen" } },
		{
			Id = "MonsterGround",
			Groups = { "RadarMonster", "Core", "MonsterHud", "MonsterSelectOpen", "ClanCoordination" },
		},
		{
			Id = "MonsterFlying",
			Groups = { "RadarMonster", "Core", "MonsterHud", "FlightHud", "MonsterSelectOpen", "ClanCoordination" },
		},
	},

	-- 모달 패널(상점·클랜·차고·건설 메뉴·무전 패널·스폰 선택·차량 소환·괴수 선택·품질 설정)은 HUD 와 겹쳐도 된다(막 위에 뜬다).
	-- 대신 모든 화면에서 화면 안에 들어가야 한다(HudLayout.modals 가 영역을 돌려준다). 줄 수는 검사용 대표값이다.
	ModalRowCounts = { Vehicle = 6, Spawn = 6, Farm = 6, Build = 4, Mod = 6, Monster = 6, Quality = 3, Refinery = 6 }, -- 임시값 (줄 수)
}
