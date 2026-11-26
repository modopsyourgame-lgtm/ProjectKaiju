--!strict
-- [Config 섹션: Weapons] 무기별 수치(4단계). 키 = 무기 ID(= Names.Item 의 Wpn_* = Data/Weapons 의 키 = Assets 의 ID). 전부 임시값이다.
-- 식별자·종류·에셋·상점 연결은 Data/Weapons, 공통 규칙(부위 배율·허용 오차 등)은 Config.Combat. 계약: docs/stages/stage-4.md §4.
--
-- 필드(Logic/WeaponRules.WeaponCfg 와 같은 이름):
--   FireMode               "Auto"(누르고 있으면 연사) | "Semi"(클릭 한 번에 한 발). 서버는 구분하지 않고 간격만 검사한다(클라이언트 입력 방식)
--   Damage                 펠릿 하나의 기본 피해(머리·거리 배율 적용 전)
--   Pellets                한 발에 나가는 펠릿 수(산탄총 > 1)
--   RoundsPerMinute        분당 발사 수(간격 = 60 / 이 값)
--   MagazineSize           탄창 크기
--   ReserveAmmo            지급 때 들고 있는 예비 탄(탄창과 별도)
--   ReloadTime             재장전 시간(초). 탄창을 채우고 예비 탄에서 뺀다(전량 재장전, 도중에 무기를 바꾸면 취소)
--   EquipTime              장착 뒤 첫 발까지 기다리는 시간(초)
--   Range                  사거리(studs, Config.Combat.MaxRange 로 잘린다)
--   Spread                 기본 퍼짐 반각(도)
--   MovingSpreadAdd        이동 중 추가 퍼짐(도, Config.Combat.MovingSpeedThreshold 보다 빠를 때)
--   SpreadPerShot          한 발마다 쌓이는 연사 퍼짐(도)
--   SpreadRecoverPerSecond 쌓인 연사 퍼짐이 줄어드는 속도(도/초)
--   MaxSpread              퍼짐의 상한(도, 기본 + 이동 + 연사 합계를 자른다)
--   FalloffStart/End       거리 감쇠 시작·끝(studs). 시작 이하 1.0, 끝 이상 MinDamageRatio, 사이는 선형
--   MinDamageRatio         감쇠 끝 거리 이후의 피해 비율(0 초과 1 이하)
--   MuzzleOffset           서버가 총구(탄 시작점)를 정하는 눈 위치 기준 오프셋 { 오른쪽, 위, 앞 } (studs, 앞 성분 ≤ Config.Combat.MaxMuzzleForward)
--   RecoilPitch            발사 때 카메라가 위로 튀는 시각 반동(도, 클라이언트 표시 전용)
--   RecoilRecoverPerSecond 시각 반동이 돌아오는 속도(도/초)
--   Projectile             (선택, D-398) 있으면 즉시 명중이 아니라 투사체로 쏜다(휴대용 로켓 발사기). 서버 CombatService 가 ProjectileService.spawn 으로 날리고 클라이언트 CombatController 가 같은 순수 규칙
--                          (Logic/InfantryRocket.projectileSpec)으로 로컬 탄을 보여 준다. 피해량은 위 Damage 한 곳이다(폭발 중심 = 전량 피해 반경 안의 1발 피해, 종류 Heavy). 필드:
--     Speed                  발사 속도(studs/초). 방향 단위벡터 × Speed
--     Gravity                중력(studs/초²). 0 이면 직진. 탄도 군 InfantryRocket 은 직선이라 실제 발사에는 항상 0 을 쓴다(Logic/BallisticRules.gravityFor — 서버·클라이언트 공통 입구)
--     Lifetime               수명(초). 사거리(Range)에 먼저 닿도록 Speed × Lifetime >= Range 여야 한다
--     ExplosionRadius        폭발 반경(studs). 이 안의 대상만 피해
--     ExplosionFullRadius    전량 피해 반경(studs, ExplosionRadius 이하)
--     ExplosionEdgeRatio     폭발 반경 가장자리에서의 피해 비율(0~1). FullRadius~Radius 사이는 1 → 이 값으로 선형 감쇠
--   즉시 명중 무기에만 쓰는 필드(Pellets·Spread·Falloff*)는 투사체 무기에서 퍼짐(Spread)만 서버가 방향에 적용하고, 거리 감쇠는 쓰지 않는다(폭발 반경 감쇠가 대신한다).

return {
	Wpn_Pistol_T1 = {
		FireMode = "Semi",
		Damage = 22, -- 임시값
		Pellets = 1, -- 임시값
		RoundsPerMinute = 360, -- 임시값
		MagazineSize = 12, -- 임시값
		ReserveAmmo = 48, -- 임시값
		ReloadTime = 1.4, -- 임시값 (초)
		EquipTime = 0.3, -- 임시값 (초)
		Range = 300, -- 임시값 (studs)
		Spread = 0.8, -- 임시값 (도)
		MovingSpreadAdd = 1.2, -- 임시값 (도)
		SpreadPerShot = 0.6, -- 임시값 (도)
		SpreadRecoverPerSecond = 3, -- 임시값 (도/초)
		MaxSpread = 4, -- 임시값 (도)
		FalloffStart = 40, -- 임시값 (studs)
		FalloffEnd = 150, -- 임시값 (studs)
		MinDamageRatio = 0.5, -- 임시값
		MuzzleOffset = { 0.4, -0.3, 0.6 }, -- 임시값 (studs)
		RecoilPitch = 0.12, -- 임시값 (도)
		RecoilRecoverPerSecond = 4, -- 임시값 (도/초)
	},
	Wpn_Smg_T1 = {
		FireMode = "Auto",
		Damage = 13, -- 임시값
		Pellets = 1, -- 임시값
		RoundsPerMinute = 800, -- 임시값
		MagazineSize = 30, -- 임시값
		ReserveAmmo = 120, -- 임시값
		ReloadTime = 1.9, -- 임시값 (초)
		EquipTime = 0.35, -- 임시값 (초)
		Range = 250, -- 임시값 (studs)
		Spread = 1.5, -- 임시값 (도)
		MovingSpreadAdd = 1.5, -- 임시값 (도)
		SpreadPerShot = 0.35, -- 임시값 (도)
		SpreadRecoverPerSecond = 5, -- 임시값 (도/초)
		MaxSpread = 6, -- 임시값 (도)
		FalloffStart = 30, -- 임시값 (studs)
		FalloffEnd = 120, -- 임시값 (studs)
		MinDamageRatio = 0.4, -- 임시값
		MuzzleOffset = { 0.4, -0.3, 0.8 }, -- 임시값 (studs)
		RecoilPitch = 0.10, -- 임시값 (도)
		RecoilRecoverPerSecond = 4, -- 임시값 (도/초)
	},
	Wpn_Shotgun_T1 = {
		FireMode = "Semi",
		Damage = 9, -- 임시값 (펠릿 하나)
		Pellets = 8, -- 임시값
		RoundsPerMinute = 70, -- 임시값
		MagazineSize = 6, -- 임시값
		ReserveAmmo = 24, -- 임시값
		ReloadTime = 2.6, -- 임시값 (초)
		EquipTime = 0.5, -- 임시값 (초)
		Range = 120, -- 임시값 (studs)
		Spread = 4.5, -- 임시값 (도)
		MovingSpreadAdd = 1.0, -- 임시값 (도)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 5, -- 임시값 (도/초)
		MaxSpread = 6, -- 임시값 (도)
		FalloffStart = 15, -- 임시값 (studs)
		FalloffEnd = 60, -- 임시값 (studs)
		MinDamageRatio = 0.2, -- 임시값
		MuzzleOffset = { 0.4, -0.3, 0.9 }, -- 임시값 (studs)
		RecoilPitch = 0.20, -- 임시값 (도)
		RecoilRecoverPerSecond = 4, -- 임시값 (도/초)
	},
	Wpn_Rifle_T1 = {
		FireMode = "Auto",
		Damage = 26, -- 임시값
		Pellets = 1, -- 임시값
		RoundsPerMinute = 600, -- 임시값
		MagazineSize = 30, -- 임시값
		ReserveAmmo = 120, -- 임시값
		ReloadTime = 2.2, -- 임시값 (초)
		EquipTime = 0.45, -- 임시값 (초)
		Range = 600, -- 임시값 (studs)
		Spread = 0.6, -- 임시값 (도)
		MovingSpreadAdd = 1.4, -- 임시값 (도)
		SpreadPerShot = 0.3, -- 임시값 (도)
		SpreadRecoverPerSecond = 4, -- 임시값 (도/초)
		MaxSpread = 5, -- 임시값 (도)
		FalloffStart = 80, -- 임시값 (studs)
		FalloffEnd = 400, -- 임시값 (studs)
		MinDamageRatio = 0.6, -- 임시값
		MuzzleOffset = { 0.4, -0.3, 1.0 }, -- 임시값 (studs)
		RecoilPitch = 0.14, -- 임시값 (도)
		RecoilRecoverPerSecond = 4, -- 임시값 (도/초)
	},
	-- D-398 휴대용 로켓 발사기(군대 상품). 단발 장전: 탄창 1발을 쏘면 서버가 곧바로 재장전을 시작한다(Config.Combat.Loadout.AutoReloadWhenEmpty). 근거는 docs/BALANCE_TTK.md "휴대용 로켓 발사기" 절의 발수 표:
	-- 1발 1000 = 전차·장갑차·자주포 3발, 전투기·헬기·초계기·미사일 수송차량·폭격기 2발, 민간 차량 1~2발로 파괴되는 대전차 피해(헬기 로켓 포드 700 보다 크고 전차포 2400 의 약 0.4배).
	-- 총 5발(탄창 1 + 예비 4)이라 한 사람이 한 번의 생에 전차 한 대를 겨우 잡고, 괴수는 한 발이 최대 체력(60000)의 약 1.7%·5발이 약 8% 다(생물형 기준, 비생물형 39000 은 2.6%·13%).
	-- 직선 탄도(Family InfantryRocket)라 중력은 0 이다.
	Wpn_Rocket_T1 = {
		FireMode = "Semi",
		Damage = 1000, -- 임시값 (폭발 전량 피해 반경 안의 1발 피해, 종류 Heavy)
		Pellets = 1, -- 임시값
		RoundsPerMinute = 30, -- 임시값 (발사 간격 2초 — 실제 간격은 아래 ReloadTime 이 정한다)
		MagazineSize = 1, -- 임시값 (단발 장전)
		ReserveAmmo = 4, -- 임시값 (총 5발)
		ReloadTime = 4.5, -- 임시값 (초)
		EquipTime = 0.9, -- 임시값 (초)
		Range = 450, -- 임시값 (studs)
		Spread = 0, -- 임시값 (도): 서 있으면 조준한 곳으로 곧장 간다(퍼짐 없음)
		MovingSpreadAdd = 1, -- 임시값 (도): 뛰면서 쏘면 조금 흔들린다(다른 휴대 무기와 같은 규칙, 서 있을 때 < 이동 중)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 3, -- 임시값 (도/초)
		MaxSpread = 1, -- 임시값 (도)
		FalloffStart = 0, -- 임시값 (studs): 투사체 무기는 거리 감쇠를 쓰지 않는다(폭발 반경 감쇠가 대신한다)
		FalloffEnd = 1000, -- 임시값 (studs)
		MinDamageRatio = 1, -- 임시값
		MuzzleOffset = { 0.4, -0.3, 0.9 }, -- 임시값 (studs)
		RecoilPitch = 0.8, -- 임시값 (도)
		RecoilRecoverPerSecond = 4, -- 임시값 (도/초)
		Projectile = {
			Speed = 180, -- 임시값 (studs/초): 전차포 300·헬기 로켓 230 보다 느린 보병 로켓
			Gravity = 0, -- 임시값 (studs/초²): 직선(D-397 탄도 규칙 — 군 InfantryRocket = Straight). 설정이 0 이 아니어도 발사에는 0 이 쓰인다
			Lifetime = 3, -- 임시값 (초): 사거리 450 에 먼저 닿는다(180 × 3 = 540 >= 450)
			ExplosionRadius = 6, -- 임시값 (studs)
			ExplosionFullRadius = 2, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.2, -- 임시값
		},
	},
}
