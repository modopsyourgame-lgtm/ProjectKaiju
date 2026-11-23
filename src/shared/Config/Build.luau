--!strict
-- [Config 섹션: Build] 10b단계 민간인 건설(벽·감압판·레이저 트립와이어)과 경보 장치의 수치. 계약: docs/stages/stage-10b.md, 결정 D-267~.
-- 건설물 종류 식별자는 Names.BuildKind = Data/BuildKinds 의 키, 모양은 Assets/Build(회색 박스만, 디자인 추측 금지), 진영 키는 Names.Faction, 데미지 종류 키는 Names.DamageKind.
-- 순수 규칙은 Logic/{BuildLedger,BuildPlacement,AlarmTrigger,BuildUiState}. 길이 studs, 시간 초, 각도 도(degree). 전부 임시값이다(플레이 테스트하며 조정).
-- 사양: "건설(민간인만): 벽, 경보 장치 2종(밟으면 울리는 감압판, 지나가면 울리는 레이저 트립와이어). 경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다."

return {
	----------------------------------------------------------------------
	-- 종류별 모양·HP. Footprint = 회전 전 로컬 크기(w = 로컬 X, d = 로컬 Z, h = 높이). PivotHeight = 모델 피벗(Body 중심)의 지면 위 높이.
	-- Yaw 규약은 3a 와 같다(CFrame.Angles(0, rad(Yaw), 0), Yaw 0 = 북(-Z)). 트립와이어는 Body 가 레이저 선(가느다란 박스, 지면에서 PivotHeight 높이)이고 양 끝 기둥은 Assets 의 PostA·PostB 파트다.
	----------------------------------------------------------------------
	Structures = {
		Wall = {
			Footprint = { w = 8, d = 1.5, h = 6 }, -- 임시값 (studs)
			PivotHeight = 3, -- 임시값 (studs): 벽 높이의 절반
			Hp = 600, -- 임시값: 벽 최대 HP(괴수 근접·중화기 폭발로만 깎인다)
		},
		PressurePlate = {
			Footprint = { w = 4, d = 4, h = 0.4 }, -- 임시값 (studs): 밟는 발판 영역(수평 상자)
			PivotHeight = 0.2, -- 임시값 (studs)
			Hp = 120, -- 임시값
		},
		Tripwire = {
			Footprint = { w = 10, d = 1, h = 3 }, -- 임시값 (studs): w = 양 끝 기둥 중심 사이 + 기둥 굵기(로컬 X), 기둥 높이 h
			PivotHeight = 1.5, -- 임시값 (studs): 레이저 선의 지면 위 높이
			PostInset = 0.5, -- 임시값 (studs): 레이저 선 끝점 = 로컬 X 끝(±w/2)에서 안쪽으로 이만큼(기둥 중심)
			Hp = 120, -- 임시값
		},
		-- 정제소(D-403): 본관 상자(16 x 10 x 12) + 원통 저장 탱크 2개(지름 7·높이 8, 본관 양옆) + 굴뚝 1개(지름 2.4·높이 14, 본관 지붕). Footprint 는 이 전부를 덮는 직사각형(회전 전 로컬 크기)이다.
		Refinery = {
			Footprint = { w = 32, d = 12, h = 24 }, -- 임시값 (studs): 탱크가 본관 양옆으로 ±16 까지, 굴뚝 꼭대기가 지면 위 24 까지
			PivotHeight = 5, -- 임시값 (studs): 본관(Body) 높이의 절반
			Hp = 8000, -- 임시값: 정제소 최대 HP(벽 600 의 13배 이상 — 괴수 근접·중화기 폭발로 여러 번 맞아야 부서진다. 부서져도 재건되지 않는다)
		},
	},

	----------------------------------------------------------------------
	-- 건설비 표시 원본(D-409): 종류 → Config 안의 건설비 숫자 위치(경로). 건설 목록은 이 경로의 값을 읽어 "건설비 N P" 로 보인다.
	-- 여기 없는 종류는 포인트가 안 든다("건설비 없음"). 서버가 실제로 차감하는 값과 같은 자리를 가리켜야 한다(시험이 비교한다).
	----------------------------------------------------------------------
	CostSource = { Refinery = { "Refinery", "Build", "Cost" } },

	----------------------------------------------------------------------
	-- 개수 상한(건설 자원 비용은 없다 — 개수 상한과 쿨다운만, D-267). BuildLedger.canAdd 순서: KindLimit → AlarmLimit → TotalLimit.
	----------------------------------------------------------------------
	Limits = {
		PerPlayerKind = { Wall = 10, PressurePlate = 3, Tripwire = 3, Refinery = 1 }, -- 임시값 (개): 플레이어 한 명이 종류별로 동시에 둘 수 있는 개수(정제소는 독점 방지로 1개. 서버 전체 상한은 Config.Refinery.Build.MaxCount)
		MaxAlarmTotal = 120, -- 임시값 (개): 서버 전체 경보 장치(감압판 + 트립와이어) 상한(경보 점검 비용의 상한 — 장치 수 × 근처 후보만 본다)
		MaxTotal = 300, -- 임시값 (개): 서버 전체 건설물(벽 포함) 상한
	},

	----------------------------------------------------------------------
	-- 설치 검증(서버 BuildService.Build.Place). 순서는 Logic/BuildPlacement.Code. 클라이언트는 종류·x·z·yaw 만 보낸다(y 무시, 서버가 지면 Raycast).
	----------------------------------------------------------------------
	Place = {
		Cooldown = 1, -- 임시값 (초): 마지막 "성공한" 설치 뒤 다음 설치까지(플레이어마다). 실패한 요청은 쿨다운을 쓰지 않는다
		MaxDistance = 24, -- 임시값 (studs): 플레이어 루트와 설치 지점의 수평 거리 상한
		MaxHeightGap = 10, -- 임시값 (studs): 플레이어 루트와 설치 지점 지면의 높이 차 상한
		RayStartHeight = 30, -- 임시값 (studs): 설치 지점 위로 이만큼 올라가서 아래로 지면 Raycast
		RayLength = 80, -- 임시값 (studs): 아래로 쏘는 Raycast 길이
		MinNormalY = 0.9, -- 임시값: 지면 법선 Y 하한(경사 거절)
		YawStep = 15, -- 임시값 (도): 서버가 방향을 이 배수로 맞춘다(클라이언트 고스트 회전 단위와 같다)
		OverlapMargin = 0.25, -- 임시값 (studs): 다른 건물·구조물·건설물과의 겹침 판정 여유(바깥으로)
		BaseKeepOut = 40, -- 임시값 (studs): 군사기지 영역(Footprint 직사각형)에서 이 거리 안에는 설치 불가
		SpawnKeepOut = 20, -- 임시값 (studs): 스폰 지점(군·민간·괴수·차량, 계획의 Spawn) 에서 이 거리 안에는 설치 불가
		GridCellSize = 32, -- 임시값 (studs): 겹침 질의용 공간 격자 칸 크기(Logic/SpatialGrid)
		RootToFoot = 3, -- 임시값 (studs): 플레이어 루트에서 발밑까지(지면 높이 차 비교용)
		CharacterClearance = 1.5, -- 임시값 (studs): 벽은 어떤 캐릭터 루트와도 수평으로 이 거리 안(상자까지의 거리 기준)이면 Blocked(끼임 방지). 경보 장치는 검사하지 않는다(밟게 하려는 것)
	},

	-- 철거(서버 BuildService, Build.Remove): 설치자만. 설치자가 서버를 나가거나 진영을 바꾸면 그의 건설물 전부 제거(사망은 유지).
	Remove = {
		MaxDistance = 40, -- 임시값 (studs): 플레이어 루트와 건설물 중심의 수평 거리 상한(멀리서 원격 철거 방지)
	},

	----------------------------------------------------------------------
	-- 피해(벽·경보 장치는 HP 가 있다). 괴수 근접(MonsterService.Attacked 부채꼴, Logic/StructureMelee 재사용)과 중화기 폭발(ProjectileService.Exploded, 종류 Heavy 만)로만 깎인다.
	-- 소총(Bullet)·방공 포탄(Explosion)·환경은 무피해, 설치자·같은 클랜원(아군)의 피해도 무피해. 부서지면 그냥 제거(조각·잔해 없음).
	----------------------------------------------------------------------
	DamageKinds = {
		Bullet = false, -- 고정값(사양): 소총·권총 등 일반 탄은 건설물에 피해를 주지 않는다
		Melee = true, -- 괴수 근접
		Heavy = true, -- 중화기 폭발(9a Config.Destruction.Blast.Kinds 와 같은 규칙)
		Explosion = false, -- 방공 포탄·민간 거치 무기(Kind Explosion)는 건설물을 부수지 않는다
		Environment = false,
	},
	Melee = {
		DamageMultiplier = 1.5, -- 임시값 (배): 건설물 피해 = 괴수 근접 공격력(MonsterService.getStats 의 AttackDamage) × 이 값
		MaxStructuresPerAttack = 3, -- 임시값 (개): 한 번의 근접 공격이 맞히는 건설물 상한(가까운 순)
		RangePadding = 2, -- 임시값 (studs): 박스 가장자리 판정 여유(StructureMelee 와 같은 키)
	},
	Blast = {
		HeavyDamageMultiplier = 1, -- 임시값 (배): 건설물 피해 = 무기 폭발 피해 × 거리 감쇠(Projectile.explosionDamage) × 이 값
		MaxStructuresPerBlast = 6, -- 임시값 (개): 폭발 한 번이 깎는 건설물 상한(가까운 순)
		FallbackExplosionDamage = 300, -- 임시값: 무기 설정을 못 찾았을 때의 폭발 전량 피해
		FallbackFullRadiusRatio = 0.3, -- 임시값: 폭발 반경 대비 전량 피해 반경 비율(무기 설정을 못 찾았을 때)
		FallbackEdgeRatio = 0.25, -- 임시값: 폭발 반경 가장자리 피해 비율(무기 설정을 못 찾았을 때)
	},
	Publish = {
		RatioStep = 0.1, -- 임시값 (비율 0~1): Attr.BuildHpRatio 를 이 간격으로 반올림해 값이 바뀌었을 때만 쓴다(BaseLedger.quantize)
	},

	----------------------------------------------------------------------
	-- 경보 점검(서버 Heartbeat 누적기 하나). 감압판 = 발판 영역을 밟으면, 트립와이어 = 두 기둥 사이 선분을 지나가면. 후보 캐릭터의 직전·현재 위치를 이은 선분(swept)으로 판정해 놓치지 않는다.
	-- 설치자·같은 클랜원은 발동시키지 않는다(그 밖의 모든 플레이어·괴수는 발동). 비용: 후보 캐릭터 위치 격자(Logic/SpatialGrid)에 장치마다 한 번씩 질의(전수 비교 금지).
	----------------------------------------------------------------------
	Alarm = {
		CheckInterval = 0.25, -- 임시값 (초): 점검 누적기 간격(낮은 빈도)
		DeviceCooldown = 8, -- 임시값 (초): 한 장치가 다시 울리기까지(장치마다)
		NotifyMinInterval = 3, -- 임시값 (초): 같은 수신자에게 알림을 다시 보내는 최소 간격(여러 장치가 연달아 울려도 도배하지 않는다)
		TeleportDistance = 80, -- 임시값 (studs): 한 점검 사이 이보다 멀리 움직이면 순간이동(부활·전송)으로 보고 선분을 잇지 않는다
		IgnoreFlyingMonsters = true, -- 임시값(불리언): true 면 비행 중인 괴수(Attr MonsterFlying)는 후보가 아니다(땅 장치를 밟을 수 없다)
		-- 후보 종류별 몸 크기. Radius = 수평 여유(선분 끝·발판 가장자리를 이만큼 넓힌다), ReachAbove = 장치 윗면 위로 루트가 이 높이 안이어야 한다, ReachBelow = 장치 바닥 아래로 이 깊이까지
		Candidates = {
			Human = { Radius = 1, ReachAbove = 7, ReachBelow = 1.5 }, -- 임시값: 군인·민간인 캐릭터(루트가 지면 위 약 3)
			Monster = { Radius = 4, ReachAbove = 40, ReachBelow = 6 }, -- 임시값: 괴수(몸이 크고 루트가 높다)
		},
		SoundMaxSeconds = 10, -- 임시값 (초): 클라이언트 경보 소리 Sound 인스턴스가 남아 있을 수 있는 최대 시간(잘못된 에셋 ID 로 Ended 가 오지 않아도 이 뒤에 치운다)
		-- 소리 ID 는 각 장치의 SoundId 에 숫자 문자열 또는 "rbxassetid://..." 로 넣는다. 빈 문자열이면 화면 알림만 표시한다.
		Sounds = {
			PressurePlate = { SoundId = "", Volume = 0.8 }, -- 임시값
			Laser = { SoundId = "", Volume = 0.8 }, -- 임시값: 레이저 트립와이어
		},
	},

	----------------------------------------------------------------------
	-- 클라이언트(BuildController·건설 메뉴·고스트·경보 토스트). 서버는 이 값을 신뢰하지 않는다.
	----------------------------------------------------------------------
	Client = {
		OpenKey = "F", -- 임시값: 건설 메뉴(건설 모드)를 여닫는 PC 키(Enum.KeyCode 항목 이름. 기존 V/B/R/E/G/Q/X/Space/Ctrl/1~9 와 겹치지 않게)
		PlaceKey = "C", -- 임시값: 건설 모드에서 설치하는 PC 키(왼쪽 클릭은 발사에 쓰이므로 쓰지 않는다)
		RotateKey = "T", -- 임시값: 건설 모드에서 고스트를 YawStep 만큼 돌리는 PC 키
		DemolishKey = "Y", -- 임시값: 철거 모드 토글 PC 키(철거 모드에서 PlaceKey 가 조준한 내 건설물을 철거)
		SnapshotPollSeconds = 2, -- 임시값 (초): 건설 메뉴가 열려 있는 동안 Build.GetState 를 다시 부르는 간격(서버 호출 제한 1/초보다 길게)
		ResultClearSeconds = 3, -- 임시값 (초): 설치·철거 결과 메시지를 지우는 시간
		ToastSeconds = 6, -- 임시값 (초): 경보 토스트가 보이는 시간
		MaxVisible = 3, -- 임시값 (줄): 동시에 보이는 경보 토스트 줄 수
		GhostForward = 12, -- 임시값 (studs): 터치(또는 조준점이 없을 때) 고스트가 플레이어 앞에 놓이는 거리
		GhostSnapSeconds = 0.1, -- 임시값 (초): 고스트 위치·서버 근사 점검 갱신 간격
		AimRayLength = 200, -- 임시값 (studs): PC 마우스 조준 Raycast 길이(고스트 위치는 MaxDistance 안으로 자른다)
		MaxIdLength = 64, -- 임시값 (글자): 서버 페이로드의 ID 문자열 길이 상한(이보다 길면 무시)
		WaitForChildTimeout = 10, -- 임시값 (초)
	},
}
