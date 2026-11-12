--!strict
-- [Config 섹션: AntiAir] 8단계 기지 방공 포탑(자동 조준·발사). 계약: docs/stages/stage-8.md, 결정 D-202~D-215.
-- 사양: "기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다." 포탑 자리 = 3b 의 AntiAirSlots(Tag.BasePad, PadId '<BaseId>/AA<n>').
-- 발사 = 6b ProjectileService.spawn(AttackerFaction = Military, 포탑마다 OwnerKey). 순수 규칙은 Logic/AntiAir, 서버 창구는 AntiAirService, 모양은 Assets/AntiAir(회색 박스·원기둥 + 이름표).
-- 길이 studs, 시간 초, 속도 studs/초, 각도 도(degree). 전부 임시값이다(플레이 테스트하며 조정). 수치가 아닌 불리언·이름 표도 사용자가 바꿀 수 있다.
-- 밸런스: 목표는 '괴수는 인간 수십 명이 중후반 무기로 계속 공격해야 잡는 수준'. 한 기지 방공 합계 DPS 만으로는 가장 약한 괴수를 Config.Projectile.BalanceTarget(5a MinSeconds)에 못 잡아야 한다(antiair_balance.spec).

return {
	----------------------------------------------------------------------
	-- 서비스 주기(Heartbeat 누적기 하나)
	----------------------------------------------------------------------
	TickInterval = 0.25, -- 임시값 (초): 표적 선택·조준·발사 판단 간격(낮은 빈도)
	DisableWhenHalfDestroyed = true, -- 임시값(불리언): 반파된 기지의 포탑은 꺼진다(재건되면 다시 켜진다, D-208. 사용자가 바꿀 수 있음). 그 밖의 반파 효과(스폰 불가 등)는 없다

	----------------------------------------------------------------------
	-- 표적 선택(Logic/AntiAir.pickTarget). 표적 = 살아 있는 괴수뿐이다(인간·차량·더미는 절대 표적이 아니다).
	----------------------------------------------------------------------
	Targeting = {
		Range = 500, -- 임시값 (studs): 포탑 중심에서 표적 루트까지 거리가 이 값 이하(경계 포함)여야 한다
		MinRange = 20, -- 임시값 (studs): 이보다 가까우면 쏘지 않는다(폭발이 포탑 자리 가까이서 터지는 것을 피한다)
		RequireLineOfSight = true, -- 임시값(불리언): true 면 포신 끝에서 표적까지 workspace:Raycast 로 가려지지 않아야 쏜다(표적 괴수·포탑 자신은 무시)
		MaxLosChecks = 3, -- 임시값 (회): 포탑 하나가 한 틱에 가시선 Raycast 를 하는 최대 횟수(가까운 후보부터)
		TargetFactions = { "Monster" }, -- 고정값(사양: 괴수를 자동 조준): 포탑 폭발이 피해를 줄 수 있는 진영(Names.Faction 값). ProjectileService.spawn 의 TargetFactions 로 그대로 넘어가 아군 오사를 막는다(D-211)
	},

	----------------------------------------------------------------------
	-- 포탄(ProjectileService.spawn 요청). Config.Projectile.Limits 안이어야 한다(스펙이 검사).
	----------------------------------------------------------------------
	Weapon = {
		Id = "AntiAir_Shell_T1", -- 고정값: 투사체 WeaponId(표시·Exploded 신호용 문자열. 기존 작품 연상 이름 금지: 일반 명사 + Tier)
		Kind = "Explosion", -- 임시값: Names.DamageKind 값(Heavy 가 아니다 — 9단계 건물 파괴의 '중화기'에 방공 포탄을 넣을지는 9단계가 정한다, D-209)
		FireInterval = 2.5, -- 임시값 (초): 포탑 하나의 발사 간격
		Speed = 320, -- 임시값 (studs/초): 포탄 초기 속도 크기(Config.Projectile.Limits.MaxSpeed 이하)
		Gravity = 40, -- 임시값 (studs/초²): 중력(양수 = 아래로)
		Lifetime = 4, -- 임시값 (초)
		MaxRange = 800, -- 임시값 (studs): 포탄 사거리(Targeting.Range 이상이어야 한다)
		Explosion = {
			Radius = 14, -- 임시값 (studs)
			FullRadius = 4, -- 임시값 (studs)
			EdgeRatio = 0.4, -- 임시값 (비율 0~1)
			Damage = 200, -- 임시값 (피해량): 한 발 피해(괴수 체력 3만~6만 대비 아주 작다 — 압박용이지 처치용이 아니다)
		},
		MuzzleLength = 7, -- 임시값 (studs): 포신 회전 중심(Turret.PivotOffset)에서 포구까지 거리(Assets 의 Barrel 길이·위치와 맞아야 한다 — 스펙이 검사)
		LeadIterations = 3, -- 임시값 (회): 이동 표적 선행 조준 반복 횟수(비행 시간 추정 → 예상 위치 → 다시)
		MaxLeadSeconds = 3, -- 임시값 (초): 선행 조준이 앞서는 최대 시간
		MaxLivePerTurret = 3, -- 임시값 (발): 포탑 하나가 동시에 날려 두는 포탄 상한(Config.Projectile.Limits.MaxPerOwner 이하)
		MaxLiveTotal = 30, -- 임시값 (발): 모든 포탑이 합쳐 동시에 날려 두는 포탄 상한(Config.Projectile.Limits.MaxTotal 의 일부만 쓴다 — 플레이어 중화기를 굶기지 않게)
	},

	----------------------------------------------------------------------
	-- 포탑 몸체(회색 원기둥 받침 + 회색 박스 포신, 모양은 Assets/AntiAir). 포탑은 HP 가 없고 괴수 근접 표적이 아니다.
	----------------------------------------------------------------------
	Turret = {
		Health = 900, -- 임시값
		RespawnSeconds = 30 * 60, -- 고정값(사양): 30분
		AssetId = "AntiAir_Turret_T1", -- 고정값: Assets/AntiAir 의 에셋 ID(ModelFactory.create 가 만든다)
		PivotOffset = { 0, 2.5, 0 }, -- 임시값 (studs): 포신 회전 중심의 받침 몸체 중심 기준 오프셋(Assets 의 Barrel 파트 Offset 과 y·x 가 같아야 한다)
	},

	----------------------------------------------------------------------
	-- 포신 회전 복제 절약: 서버가 Barrel 파트 CFrame 을 갱신하되 각도 변화가 크고 간격이 지났을 때만(D-210, 클라이언트 보간 없음)
	----------------------------------------------------------------------
	Barrel = {
		AngleEpsilon = 3, -- 임시값 (도): 마지막으로 반영한 방위·고각과 이 값 이상 차이 나야 CFrame 을 다시 쓴다(발사 순간은 예외 — 발사 때는 항상 맞춰 쓴다)
		MinInterval = 0.25, -- 임시값 (초): 포신 CFrame 을 다시 쓰는 최소 간격
	},

	----------------------------------------------------------------------
	-- 밸런스 스펙 입력(antiair_balance.spec 이 계산). 코드는 읽지 않는다.
	----------------------------------------------------------------------
	Balance = {
		HitRatio = 0.6, -- 임시값 (비율): 겨눈 포탄 중 괴수를 맞히는 비율(이동 표적이라 중화기 0.5~0.7 근처)
	},
}
