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
}
