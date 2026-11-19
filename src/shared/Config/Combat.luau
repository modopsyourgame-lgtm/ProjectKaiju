--!strict
-- [Config 섹션: Combat] 4단계 기본 전투의 공통 수치(발사 검증·부위 배율·진영 상대 배율·킬 크레딧·인간 체력과 회복·이펙트·로드아웃·HUD 연결).
-- 무기별 수치는 Config.Weapons. 순수 규칙은 Logic/{WeaponRules,Ballistics,DamageRules,Loadout,CombatUiState}, 서버 창구는 CombatService·WeaponService.
-- 계약: docs/stages/stage-4.md §4. 진영 키는 Names.Faction, 데미지 종류 키는 Names.DamageKind, 무기 출처는 Names.WeaponSource 와 같은 문자열.
-- 전부 임시값이다(플레이 테스트하며 조정). 수치가 아닌 불리언·이름 표도 사용자가 바꿀 수 있다.

return {
	----------------------------------------------------------------------
	-- 발사 검증(서버). 이상한 요청은 조용히 무시하고 카운터·로그만 남긴다(악용 징후).
	----------------------------------------------------------------------
	-- 마지막 발사로부터 (무기 간격 × (1 - 이 값)) 이상 지나야 다음 발사를 받는다. 네트워크 지터로 한꺼번에 도착하는 정상 연사를 억울하게 버리지 않게 두는 여유.
	FireIntervalTolerance = 0.2, -- 임시값 (비율 0~1)
	DirectionLengthTolerance = 0.05, -- 임시값: 방향 벡터 길이가 1 ± 이 값 안이어야 한다(그 밖이면 무시, 안이면 서버가 정규화)
	MaxClientTimeSkew = 30, -- 임시값 (초): 클라이언트가 보낸 시각과 서버 시각 차이 상한(GetServerTimeNow 끼리 비교). 넘으면 무시. 시각은 지연 보상용이 아니라 악용 징후 판단용
	MaxRange = 1000, -- 임시값 (studs): 무기 사거리의 절대 상한. 무기별 Range 가 이보다 크면 이 값으로 자른다(Raycast 길이 한도 15000 보다 훨씬 작게)
	IgnoreWater = true, -- 임시값(불리언): true 면 Terrain 물을 통과한다(수영하는 대상도 맞출 수 있게)
	MaxPassThrough = 4, -- 임시값 (회): 한 탄이 "데미지 불가 대상(같은 클랜·괴수↔괴수 등)"을 통과해 다시 쏘는 최대 횟수(추가 Raycast 상한)
	MovingSpeedThreshold = 2, -- 임시값 (studs/초): 루트 수평 속도가 이보다 크면 "이동 중"(퍼짐 가산)
	MaxMuzzleForward = 1.0, -- 임시값 (studs): 무기별 MuzzleOffset 의 앞(Forward) 성분 상한(얇은 벽 너머로 쏘는 것을 막는 안전 한도, 스펙이 검사)
	EyeHeightFallback = 1.5, -- 임시값 (studs): 캐릭터에 Head 가 없을 때 HumanoidRootPart 위로 올려 눈 위치로 쓰는 높이
	SuspicionLogInterval = 10, -- 임시값 (초): 같은 플레이어·같은 거절 사유의 경고 로그 최소 간격(카운터는 매번 센다)
	MaxFireSeqGap = 100000, -- 임시값: 클라이언트 발사 번호(seq)가 직전보다 이만큼 이상 뛰면 비정상으로 거절한다

	----------------------------------------------------------------------
	-- 데미지 계산
	----------------------------------------------------------------------
	MaxDamagePerRequest = 10000, -- 임시값 (데미지): applyDamage 한 번에 반영하는 피해량 상한(버그 방어)
	DefaultPartGroup = "Torso", -- 임시값(이름): 표에 없는 부위(액세서리 Handle 등)는 이 그룹으로 본다. PartMultiplier 의 키여야 한다
	-- 부위 그룹 배율(머리 / 몸통 / 팔다리)
	PartMultiplier = {
		Head = 2.0, -- 임시값
		Torso = 1.0, -- 임시값
		Limb = 0.75, -- 임시값
	},
	-- 부위 이름 → 그룹. R15(Head, UpperTorso, LowerTorso, *UpperArm/LowerArm/Hand, *UpperLeg/LowerLeg/Foot, HumanoidRootPart)와
	-- R6(Head, Torso, Left/Right Arm·Leg) 이름을 모두 둔다. 모르는 부위는 DefaultPartGroup.
	PartGroups = {
		Head = "Head",
		UpperTorso = "Torso",
		LowerTorso = "Torso",
		HumanoidRootPart = "Torso",
		Torso = "Torso",
		LeftUpperArm = "Limb",
		LeftLowerArm = "Limb",
		LeftHand = "Limb",
		RightUpperArm = "Limb",
		RightLowerArm = "Limb",
		RightHand = "Limb",
		LeftUpperLeg = "Limb",
		LeftLowerLeg = "Limb",
		LeftFoot = "Limb",
		RightUpperLeg = "Limb",
		RightLowerLeg = "Limb",
		RightFoot = "Limb",
		["Left Arm"] = "Limb",
		["Right Arm"] = "Limb",
		["Left Leg"] = "Limb",
		["Right Leg"] = "Limb",
	} :: { [string]: string },
	-- 진영 상대별 배율 [공격자 진영][피해자 진영]. 5단계가 괴수 체력에 맞춰 조정한다(괴수 대상 기본 1.0). 모든 데미지 종류에 곱한다.
	VersusMultiplier = {
		Monster = { Monster = 1.0, Military = 1.0, Civilian = 1.0 }, -- 임시값
		Military = { Monster = 1.0, Military = 1.0, Civilian = 1.0 }, -- 임시값
		Civilian = { Monster = 1.0, Military = 1.0, Civilian = 1.0 }, -- 임시값
	},
	DummyMultiplier = 1.0, -- 임시값: 더미 표적(플레이어가 아닌 Humanoid 모델)에 곱하는 배율
	-- 자해 허용(공격자 == 피해자). RelationService.canDamage(a, a) 는 항상 false 이므로(D-014) 종류별로 여기서 정한다. 포인트·킬 크레딧은 없다.
	SelfDamageKinds = {
		Bullet = false,
		Heavy = false,
		Melee = false,
		Explosion = true,
		Environment = true,
	},
	-- 공격자(Attacker 도 AttackerFaction 도) 없이 들어오는 데미지를 받아 주는 종류. 그 밖의 종류는 피아 판정을 우회하는 호출 실수로 보고 거절한다.
	AllowNoAttacker = {
		Bullet = false,
		Heavy = false,
		Melee = false,
		Explosion = false,
		Environment = true,
	},

	----------------------------------------------------------------------
	-- 킬 크레딧·포인트 연결(2a 규약 그대로)
	----------------------------------------------------------------------
	KillCreditWindow = 10, -- 임시값 (초): 피해자가 죽으면 이 시간 안에 마지막으로 "의미 있는 피해"를 준 플레이어에게 킬을 귀속한다
	MeaningfulDamageMin = 1, -- 임시값 (데미지): 유효 데미지가 이 값 이상이어야 킬 크레딧을 갱신한다

	----------------------------------------------------------------------
	-- 인간 체력과 자동 회복. Roblox 기본 회복(캐릭터 Health 스크립트)은 StarterCharacterScripts 의 빈 Health 스크립트로 끈다(D-087).
	----------------------------------------------------------------------
	HumanMaxHealth = 100, -- 임시값 (체력): 군대·민간인 캐릭터의 최대 체력(스폰 때 서버가 설정). 괴수 체력은 5단계
	RegenDelay = 6, -- 임시값 (초): 마지막 피격 뒤 이 시간이 지나야 회복이 시작된다
	RegenPerSecond = 4, -- 임시값 (체력/초)
	RegenTickInterval = 0.5, -- 임시값 (초): 회복·피격 감지를 한꺼번에 도는 Heartbeat 간격(서버 부하)
	RegenFactions = {
		Monster = false, -- 괴수 회복은 5단계
		Military = true,
		Civilian = true,
	},

	----------------------------------------------------------------------
	-- 로드아웃(Logic/Loadout, WeaponService)
	----------------------------------------------------------------------
	MaxSlots = 4, -- 임시값 (개): 한 플레이어가 가질 수 있는 무기 슬롯 수
	-- 진영 기본 지급(출처 Default). 사양: 군대 = 소총(+ 무전기는 11단계). 민간인은 해금·파밍으로만 얻는다.
	Loadout = {
		Defaults = {
			Monster = {},
			Military = { "Wpn_Rifle_T1" },
			Civilian = {},
		} :: { [string]: { string } },
		DefaultMilitaryRifleAppearance = "Eq_Rifle_09", -- 임시값: 기본 지급 소총에 M16A1 외형만 재사용
		AutoEquipOnSpawn = true, -- 임시값(불리언): 스폰 때 첫 슬롯을 자동 장착
		AutoReloadWhenEmpty = true, -- 임시값(불리언): 탄창이 비면 서버가 곧바로 재장전을 시작한다
		GiveOnUnlock = true, -- 임시값(불리언): 상점에서 무기를 사면 살아 있는 동안 즉시 지급한다(ShopService.UnlockChanged)
	},
	WeaponTickInterval = 0.1, -- 임시값 (초): 재장전 완료 감지·상태 전송을 도는 Heartbeat 간격
	StateSendInterval = 0.1, -- 임시값 (초): 같은 플레이어에게 무기 상태 스냅샷을 보내는 최소 간격(변경을 모은다)

	----------------------------------------------------------------------
	-- 들고 있는 무기 외형의 위치는 붙이는 파트 기준 {오른쪽, 위, 앞(-Z 쪽이 앞이라 음수)} (studs).
	----------------------------------------------------------------------
	HeldOffset = {
		R15 = { 0, -0.3, -1.0 }, -- 임시값: RightHand 기준
		R6 = { 0, -1.0, -1.0 }, -- 임시값: Right Arm 기준
		Root = { 1.2, 0.2, -1.5 }, -- 임시값: HumanoidRootPart 기준(손 파트가 없을 때)
	},

	----------------------------------------------------------------------
	-- 이펙트(소리 없음). 총구 섬광·탄도 선은 짧게 사는 단순 파트(디자인 추측 금지).
	----------------------------------------------------------------------
	Fx = {
		Radius = 400, -- 임시값 (studs): 서버가 Combat.Fx 를 보내는 사격자 주변 반경(스트리밍 반경 이내, 대역폭 제한)
		MaxEnds = 8, -- 임시값 (개): 한 발의 Fx 에 담는 탄도 끝점 최대 수(산탄 펠릿 수 상한)
		TracerLifetime = 0.08, -- 임시값 (초)
		TracerWidth = 0.15, -- 임시값 (studs)
		TracerColor = { 255, 190, 70 }, -- 임시값 (D-382: 소총·기관총 예광 = 주황빛 노랑, Config.Projectile.Look.Ammo.Tracer_Rifle 과 같은 색)
		FlashLifetime = 0.05, -- 임시값 (초)
		FlashSize = 0.8, -- 임시값 (studs)
		FlashColor = { 255, 220, 120 }, -- 임시값
		MaxLiveParts = 64, -- 임시값 (개): 클라이언트가 동시에 살려 두는 이펙트 파트 상한(넘으면 가장 오래된 것부터 재사용)
	},

	----------------------------------------------------------------------
	-- 클라이언트 입력 연결(CombatController). 서버는 이 값을 신뢰하지 않는다.
	----------------------------------------------------------------------
	Client = {
		AimMaxDistance = 1000, -- 임시값 (studs): 화면 가운데 레이로 목표 지점을 찾는 최대 거리(맞는 것이 없으면 이 거리의 점을 조준)
		RecoilEnabled = true, -- 임시값(불리언): 카메라에 시각 반동을 덧씌운다(문제가 되면 끈다)
		WheelStep = 1, -- 임시값: 마우스 휠 한 칸당 슬롯 이동 칸 수
		HitMarkerLifetime = 0.25, -- 임시값 (초): 일반 히트 마커 표시 시간
		HeadHitMarkerLifetime = 0.35, -- 임시값 (초): 머리 맞춤 표시 시간
		KillMarkerLifetime = 0.6, -- 임시값 (초): 처치 표시 시간
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui 등 WaitForChild 대기 한도
		StateRetrySeconds = 2, -- 임시값 (초): 무기 상태 조회 실패(서버 미준비) 뒤 재시도 간격(서버 호출 제한 1/초보다 길게)
	},
}
