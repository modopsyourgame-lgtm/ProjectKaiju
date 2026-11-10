--!strict
-- [Config 섹션: Farm] 10a단계 민간인 파밍·민간 차량 소환의 수치. 계약: docs/stages/stage-10a.md, 결정 D-247~.
-- 아이템 ID 는 Names.Item(= Data/Unlocks 상품 ID), 진영 키는 Names.Faction. 길이 studs, 시간 초.
-- 순수 규칙은 Logic/{FarmLoot,FarmLedger,FarmSite,FarmSummon,FarmUiState}. 전부 임시값이다(플레이 테스트하며 조정).

return {
	----------------------------------------------------------------------
	-- 파밍 지점 = 마을 집(Kind House) 하나당 1곳. 집 프록시 파트에 ProximityPrompt 를 붙인다(파트를 늘리지 않는다).
	----------------------------------------------------------------------
	Site = {
		Kind = "House", -- 임시값: 파밍 지점으로 쓸 건물 종류(Data/MapKinds.BuildingKinds 의 키)
		MaxSites = 300, -- 임시값 (곳): 지점 수 상한(Id 순으로 자른다). 마을 15곳 x 집 15채 = 225 가 사양상 최대
		PromptKey = "E", -- 임시값: ProximityPrompt.KeyboardKeyCode 의 Enum.KeyCode 항목 이름
		PromptHoldSeconds = 1.2, -- 임시값 (초): ProximityPrompt.HoldDuration (뒤지는 시간)
		PromptActivationDistance = 22, -- 임시값 (studs): ProximityPrompt.MaxActivationDistance(집 중심 기준. 집 한 변 최대 16 이라 벽에서 약 14 studs)
		PromptRequiresLineOfSight = false, -- 임시값(불리언): 벽이 시선을 가리므로 끈다
		MaxDistance = 28, -- 임시값 (studs): 서버가 재는 플레이어 루트와 집 중심의 수평 거리 상한(프롬프트 거리보다 크게 — 지연 여유)
		MaxHeightGap = 14, -- 임시값 (studs): 플레이어 루트와 집 중심의 높이 차 상한(2층 집 높이 20 의 절반 + 여유)
	},
	Refill = {
		Seconds = 300, -- 임시값 (초): 지점을 비운 뒤 다시 채워지기까지(사양: 일정 시간 뒤 다시 채워진다)
		CheckInterval = 2, -- 임시값 (초): 재충전 확인 Heartbeat 누적기 간격(낮은 빈도)
	},
	Player = {
		Cooldown = 2, -- 임시값 (초): 같은 플레이어가 한 번 뒤진(성공) 뒤 다음 파밍까지
		NoticeInterval = 0.5, -- 임시값 (초): 거절 안내(Farm.Result Rejected)를 같은 플레이어에게 보내는 최소 간격(프롬프트 연타 방어)
	},

	----------------------------------------------------------------------
	-- 획득 표: 상품 ID -> 가중치(양의 정수). Kind(Weapon/Vehicle/Mod)는 Data/Unlocks 에서 읽는다. 무기 4종·민간 차량 2종·개조 부품 5종 전부 있어야 한다.
	-- 이미 해금한 상품·이미 가진 무기·장부 상한에 찬 것은 그 굴림에서 빠진다(Logic/FarmLoot.excludedIds).
	----------------------------------------------------------------------
	Loot = {
		Weights = {
			Wpn_Pistol_T1 = 30, -- 임시값
			Wpn_Smg_T1 = 12, -- 임시값
			Wpn_Shotgun_T1 = 10, -- 임시값
			Wpn_Rifle_T1 = 5, -- 임시값
			Civ_Vehicle_1 = 8, -- 임시값
			Civ_Vehicle_2 = 4, -- 임시값
			Mod_Health = 8, -- 임시값
			Mod_Speed = 8, -- 임시값
			Mod_WeaponMount = 4, -- 임시값
			Mod_Reflector = 6, -- 임시값
			Mod_Camo = 5, -- 임시값
		},
		MaxPerItem = 3, -- 임시값 (개): 장부(FarmLedger)에 쌓이는 같은 차량 권리·같은 부품의 최대 개수(찬 것은 굴림에서 빠진다)
	},

	----------------------------------------------------------------------
	-- 민간 차량 소환 배치(기지 패드가 없다). 플레이어 앞 지면의 빈자리를 후보 순서대로 점검해 첫 빈자리에 놓는다.
	-- 로컬 좌표: Forward = 플레이어가 바라보는 수평 방향, Right = 그 오른쪽(Roblox 기준). 차량 방향 = 플레이어 시선 방향.
	----------------------------------------------------------------------
	Summon = {
		Candidates = {
			{ Forward = 14, Right = 0 }, -- 임시값
			{ Forward = 14, Right = 10 }, -- 임시값
			{ Forward = 14, Right = -10 }, -- 임시값
			{ Forward = 24, Right = 0 }, -- 임시값
			{ Forward = 24, Right = 12 }, -- 임시값
			{ Forward = 24, Right = -12 }, -- 임시값
			{ Forward = 6, Right = 16 }, -- 임시값
			{ Forward = 6, Right = -16 }, -- 임시값
		},
		RayStartHeight = 30, -- 임시값 (studs): 후보 위치 위로 이만큼 올라가서 아래로 지면 Raycast
		RayLength = 80, -- 임시값 (studs): 아래로 쏘는 Raycast 길이
		RootToFoot = 3, -- 임시값 (studs): 플레이어 루트 높이에서 발밑까지(지면 높이 차 비교용)
		MaxStepUp = 5, -- 임시값 (studs): 발밑보다 이만큼 이하로만 높은 지면이면 허용
		MaxStepDown = 8, -- 임시값 (studs): 발밑보다 이만큼 이하로만 낮은 지면이면 허용
		MinNormalY = 0.8, -- 임시값: 지면 법선 Y 하한(급경사 거절)
		BoxClearance = 1, -- 임시값 (studs): 차량 몸체 크기에 수평 방향으로 더하는 여유(양쪽)
		BoxLift = 1.5, -- 임시값 (studs): 점검 상자를 지면에서 띄우는 높이(지형 자체가 겹침으로 잡히지 않게)
		BoxExtraHeight = 2, -- 임시값 (studs): 점검 상자 높이에 더하는 여유
	},

	----------------------------------------------------------------------
	-- 클라이언트(FarmController·토스트·차고 창). 서버는 이 값을 신뢰하지 않는다.
	----------------------------------------------------------------------
	Client = {
		OpenKey = "G", -- 임시값: 차고 창을 여는 PC 키(Enum.KeyCode 항목 이름. 차량 소환 V·스폰 선택 B·재장전 R 과 겹치지 않게)
		SnapshotPollSeconds = 2, -- 임시값 (초): 창이 열려 있는 동안 Farm.GetState 를 다시 부르는 간격(서버 호출 제한 1/초보다 길게)
		ResultClearSeconds = 3, -- 임시값 (초): 소환 결과 메시지를 지우는 시간
		ToastSeconds = 3.5, -- 임시값 (초): 파밍 토스트가 보이는 시간
		MaxVisible = 3, -- 임시값 (줄): 동시에 보이는 토스트 줄 수
		MaxIdLength = 64, -- 임시값 (글자): 서버 페이로드의 ID 문자열 길이 상한(이보다 길면 무시)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
}
