--!strict
-- [Config 섹션: Mod] 10b단계 민간 차량 개조 5종(체력·속도·무기 거치·반사판·위장막)의 수치. 계약: docs/stages/stage-10b.md, 결정 D-267~.
-- 개조 부품 ID 는 Names.Item 의 Mod_*(= Data/Unlocks/Civilian 상품 = Data/Mods 의 키). 순수 규칙은 Logic/{ModRules,ModLedger,CamoSample,ModUiState}, 서버 창구는 ModService.
-- 사양: "차량 개조(민간인만, 대상은 맵 기본 스폰 차량과 민간인이 소환한 차량) ... 개조는 그 차량 인스턴스에 붙고, 차량이 사라지면 함께 사라진다."
-- 길이 studs, 시간 초. 전부 임시값이다(플레이 테스트하며 조정).

return {
	----------------------------------------------------------------------
	-- 설치 검증(서버 ModService, Mod.Install). 한 차량에 종류별 1개. 순서는 Logic/ModRules.Code.
	----------------------------------------------------------------------
	Install = {
		Range = 20, -- 임시값 (studs): 플레이어 루트와 차량 PrimaryPart 의 수평 거리 상한(가장 가까운 개조 가능 차량 1대가 대상)
		Cooldown = 1, -- 임시값 (초): 마지막 "성공한" 설치 뒤 다음 설치까지(플레이어마다)
		RequireEmpty = true, -- 임시값(불리언): true 면 그 차량에 탑승자가 없어야 설치할 수 있다(운전 중 무기 목록·탑승자 감지가 바뀌는 일을 막는다)
		AllowOthersVehicles = false, -- 임시값(불리언): false 면 맵 기본 차량 또는 내가 소환한 차량(Attr OwnerUserId 가 나)만 대상이다(남의 소환 차량 불가)
		TargetFaction = "Civilian", -- 임시값: 개조할 수 있는 차량 진영(Data/Vehicles.Info[ID].Faction). 군 차량은 불가
	},

	----------------------------------------------------------------------
	-- 효과 수치. 체력·속도 = VehicleService.setHealthScale/setSpeedScale 배율, 반사판 = 차량 Model Attr DetectionScale(5b DetectionService 가 읽는다, 1 미만).
	----------------------------------------------------------------------
	Effects = {
		HealthScale = 1.5, -- 임시값 (배): Mod_Health 설치 시 최대 체력 배율(현재 체력은 비율 유지)
		SpeedScale = 1.25, -- 임시값 (배): Mod_Speed 설치 시 최고 속도 배율
		DetectionScale = 0.6, -- 임시값 (배): Mod_Reflector 설치 시 괴수 감지 거리 배율(< 1. 사양: 그 차량과 탑승자가 감지에 걸리는 거리를 줄인다)
	},

	----------------------------------------------------------------------
	-- 무기 거치(Mod_WeaponMount). 거치 무기는 민간인이 얻을 수 있는 4종뿐이고, 6b 차량 무기 체계를 그대로 쓴다(운전자가 쏜다, 새 발사 경로 없음).
	-- Allowed: 상품 ID(Names.Item Wpn_*) → 차량 무기 ID(Names.VehicleWeapon 의 Mount*, Config.VehicleWeapons·Data/VehicleWeapons 에 등록). 시각은 Assets 의 거치대 회색 박스(VisualAsset).
	----------------------------------------------------------------------
	WeaponMount = {
		Allowed = {
			Wpn_Pistol_T1 = "VWpn_MountPistol_T1",
			Wpn_Smg_T1 = "VWpn_MountSmg_T1",
			Wpn_Shotgun_T1 = "VWpn_MountShotgun_T1",
			Wpn_Rifle_T1 = "VWpn_MountRifle_T1",
		},
		VehicleDamageMultiplier = 1.0, -- 임시값 (배): 같은 휴대 무기가 같은 거리에서 차량에 주는 한 발 피해 기준
		RequireOwned = true, -- 임시값(불리언): true 면 그 무기를 해금했거나 지금 소지품(로드아웃)에 가진 사람만 거치할 수 있다(거치로 파밍·해금을 건너뛰지 못하게)
		VisualAsset = "Mod_MountVisual", -- 거치대 회색 박스 에셋 ID(Assets/Build). 서버가 차량 PrimaryPart 에 용접(충돌·질량 없음)
		VisualOffset = { 0, 3, 6 }, -- 임시값 (studs): 차체 중심 기준 {오른쪽, 위, 앞(-Z)} 거치대 위치. 거치 무기 Mount.PivotOffset 과 같아야 한다(두 민간 차량의 지붕·좌석 위)
	},

	----------------------------------------------------------------------
	-- 위장막(Mod_Camo): 시각 효과만 있다. 서버가 주기적으로 차량 아래 지면을 샘플링해 Attr CamoColor·CamoMaterial 로만 알리고, 클라이언트가 로컬에서 차체를 칠한다.
	----------------------------------------------------------------------
	Camo = {
		SampleInterval = 1.5, -- 임시값 (초): 한 차량을 다시 샘플링하기까지 최소 간격
		ForceInterval = 10, -- 임시값 (초): 움직이지 않아도 이 시간이 지나면 다시 샘플링(지형이 바뀐 경우)
		MinMoveDistance = 3, -- 임시값 (studs): 마지막 샘플 위치에서 이만큼 움직였을 때만 SampleInterval 마다 샘플링한다(정지 차량 비용 절약)
		MaxPerTick = 8, -- 임시값 (대): 한 점검 틱에 샘플링하는 차량 상한(오래 안 본 차량부터)
		TickInterval = 0.5, -- 임시값 (초): 샘플링 누적기 간격(낮은 빈도)
		RayStartHeight = 2, -- 임시값 (studs): 차량 PrimaryPart 아래 방향 Raycast 의 시작 높이(차체 중심 위)
		RayLength = 25, -- 임시값 (studs): 아래로 쏘는 Raycast 길이
		BlendRatio = 0.6, -- 임시값 (0~1): 새 샘플 색을 이전 색에 섞는 비율(1 = 즉시 바뀜)
		ChangeEpsilon = 12, -- 임시값 (RGB 거리): 양자화한 색이 이전 색과 이 거리 이상 달라야 Attribute 를 다시 쓴다(복제 억제)
		ColorStep = 8, -- 임시값 (0~255 단위): 색 양자화 간격
		DefaultColor = { 110, 120, 90 }, -- 임시값: 샘플링에 실패했을 때(물·허공)의 색
		FallbackMaterial = "Fabric", -- 임시값(Enum.Material 항목 이름): 허용 목록에 없는 재질일 때 쓰는 재질(길리슈트 느낌)
		-- 허용 재질(Enum.Material 항목 이름) → 지형 색을 못 구할 때의 대체 색. 이 표의 키만 Attr CamoMaterial 로 나간다.
		Materials = {
			Grass = { 106, 127, 63 }, -- 임시값
			Sand = { 190, 170, 120 }, -- 임시값
			Ground = { 102, 92, 59 }, -- 임시값
			Mud = { 90, 70, 50 }, -- 임시값
			Rock = { 110, 110, 105 }, -- 임시값
			Slate = { 80, 85, 90 }, -- 임시값
			Asphalt = { 70, 70, 74 }, -- 임시값
			Concrete = { 127, 127, 122 }, -- 임시값
			Pavement = { 150, 150, 145 }, -- 임시값
			Plastic = { 163, 162, 165 }, -- 임시값
		},
		TweenSeconds = 0.8, -- 임시값 (초): 클라이언트가 칠한 색이 새 색으로 바뀌는 시간
	},

	----------------------------------------------------------------------
	-- 클라이언트(차고 창 '개조' 탭). 서버는 이 값을 신뢰하지 않는다.
	----------------------------------------------------------------------
	Client = {
		SnapshotPollSeconds = 2, -- 임시값 (초): 개조 탭이 열려 있는 동안 Mod.GetState 를 다시 부르는 간격(서버 호출 제한 1/초보다 길게)
		ResultClearSeconds = 3, -- 임시값 (초): 설치 결과 메시지를 지우는 시간
		MaxIdLength = 64, -- 임시값 (글자): 서버 페이로드의 ID 문자열 길이 상한(이보다 길면 무시)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
}
