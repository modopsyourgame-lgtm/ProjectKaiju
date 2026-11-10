--!strict
-- [Config 섹션: VehicleWeapons] 6b단계 차량 무기별 수치. 키 = 차량 무기 ID(Names.VehicleWeapon = Data/VehicleWeapons 의 키). 계약: docs/stages/stage-6b.md §4, 결정 D-142~D-155.
-- 공통 설정(투사체 상한·폭발 질의·이펙트·조준 전송·클라이언트)은 Config.Projectile. 순수 규칙은 Logic/{Projectile,VehicleWeapon,VehicleWeaponHudState}.
-- 전부 임시값이다(플레이 테스트하며 조정). 길이 studs, 시간 초, 속도 studs/초, 각도 도(degree).
--
-- 필드
--   [발사 상태 기계 — 4단계 Logic/WeaponRules.WeaponCfg 와 같은 이름·뜻. WeaponRules 가 읽는 키만 둔다(Damage·Range·Falloff·MuzzleOffset 은 투사체/Mount 가 대신한다)]
--   FireMode               "Auto"(누르고 있으면 연사) | "Semi"(클릭 한 번에 한 발). 서버는 구분하지 않고 간격만 검사한다
--   RoundsPerMinute        분당 발사 수(간격 = 60 / 이 값)
--   MagazineSize           탄창 크기(차량 한 대의 탄창. 차량에 붙어 있어서 운전자가 바뀌어도 유지된다)
--   ReserveAmmo            차량이 만들어질 때 가진 예비 탄(탄창과 별도). 차량이 사라지면 함께 사라진다
--   ReloadTime             재장전 시간(초)
--   EquipTime              운전석에 앉은 뒤 첫 발까지 기다리는 시간(초)
--   Spread / MovingSpreadAdd / SpreadPerShot / SpreadRecoverPerSecond / MaxSpread   퍼짐 반각(도). 차량은 항상 "이동 안 함"으로 보아 MovingSpreadAdd 는 0
--   [종류]
--   Kind                   Names.DamageKind 값. 폭발이 applyDamage 로 넘기는 종류("Heavy" = 건물 파괴 가능 중화기, 9단계)
--   [Projectile — 투사체 하나의 물리·폭발]
--   Speed                  발사 속도(studs/초). 방향 단위벡터 × Speed 가 처음 속도
--   Gravity                중력 가속(studs/초², 양수 = 아래로). 0 이면 직진
--   Lifetime               수명(초). 넘으면 그 자리에서 폭발
--   MaxRange               최대 사거리(studs, 지나온 거리 합). 넘으면 그 자리에서 폭발
--   ExplosionRadius        폭발 반경(studs). 이 안의 대상만 피해
--   ExplosionFullRadius    전량 피해 반경(studs, ExplosionRadius 이하). 이 안은 감쇠 없음
--   ExplosionEdgeRatio     폭발 반경 가장자리에서의 피해 비율(0~1). FullRadius~Radius 사이는 1 → 이 값으로 선형 감쇠
--   ExplosionDamage        전량 피해 기본값(CombatService.applyDamage 의 Amount. 진영 배율·차량 배율은 CombatService 가 따로 곱한다)
--   [Mount — 포탑 가동 범위(차체 기준, 서버가 조준 방향을 이 안으로 자른다)와 포구 위치]
--   PivotOffset            포탑 회전축 위치 { 오른쪽, 위, 앞(-Z 가 앞이므로 앞쪽은 음수) } (차체 중심 기준, Assets 의 좌표 규약과 같다)
--   MuzzleLength           회전축에서 조준 방향으로 포구까지의 거리(서버가 원점 = 차체 CFrame × PivotOffset + 조준 방향 × MuzzleLength 로 계산)
--   YawMin / YawMax        방위 한계(도, 0 = 차체 앞, 양수 = 오른쪽). 폭이 360 이상이면 제한 없음
--   PitchMin / PitchMax    고각 한계(도, 0 = 수평, 양수 = 위)
--   [Visual — 클라이언트 투사체 표시(회색·밝은색 단순 파트, 디자인 추측 금지)]
--   VisualSize             { 너비, 높이, 길이 } 투사체 파트 크기
--   VisualColor            { r, g, b }

return {
	VWpn_TankCannon_T1 = {
		FireMode = "Semi",
		RoundsPerMinute = 15, -- 임시값 (느린 단발: 4초 간격)
		MagazineSize = 6, -- 임시값
		ReserveAmmo = 36, -- 임시값
		ReloadTime = 4, -- 임시값 (초)
		EquipTime = 0.5, -- 임시값 (초)
		Spread = 0.25, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 1, -- 임시값 (도/초)
		MaxSpread = 0.25, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 300, -- 임시값 (studs/초)
			Gravity = 50, -- 임시값 (studs/초²): 중력 있음. 사거리 800 에서 약 2.7초 날아 낙하 약 180 → 클라이언트가 Logic/Projectile.launchDirection 으로 고각을 보정해 보낸다
			Lifetime = 6, -- 임시값 (초)
			MaxRange = 900, -- 임시값 (studs)
			ExplosionRadius = 16, -- 임시값 (studs): 큰 폭발
			ExplosionFullRadius = 5, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 2400, -- 임시값: 괴수 체력(Config.Monster) 대비 소수 대수로 처치 가능한 수준(heavy_balance.spec 가 검사)
		},
		Mount = {
			PivotOffset = { 0, 2.5, -0.5 }, -- 임시값 (studs): Assets/Vehicles Mil_Tank_T1 의 Turret 파트 중심과 같다(좌석과 같은 높이라 차량 경계 상자는 6a 와 같다)
			MuzzleLength = 8, -- 임시값 (studs): Assets 의 Muzzle(앞쪽 -8.5)에 가깝게
			YawMin = -180, -- 임시값 (도): 전방위 회전
			YawMax = 180, -- 임시값 (도)
			PitchMin = -8, -- 임시값 (도)
			PitchMax = 35, -- 임시값 (도)
		},
		VisualSize = { 0.9, 0.9, 2.2 }, -- 임시값 (studs)
		VisualColor = { 190, 190, 195 }, -- 임시값
	},
	VWpn_Missile_T1 = {
		FireMode = "Auto",
		RoundsPerMinute = 72, -- 임시값 (연발: 약 0.83초 간격)
		MagazineSize = 12, -- 임시값
		ReserveAmmo = 48, -- 임시값
		ReloadTime = 5, -- 임시값 (초)
		EquipTime = 0.5, -- 임시값 (초)
		Spread = 1, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.3, -- 임시값 (도)
		SpreadRecoverPerSecond = 2, -- 임시값 (도/초)
		MaxSpread = 3, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 220, -- 임시값 (studs/초)
			Gravity = 8, -- 임시값 (studs/초²): 직진 위주
			Lifetime = 5, -- 임시값 (초)
			MaxRange = 800, -- 임시값 (studs)
			ExplosionRadius = 10, -- 임시값 (studs): 중간 폭발
			ExplosionFullRadius = 3, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 600, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, 3, 4 }, -- 임시값 (studs): Assets/Vehicles Mil_MissileLauncher_T1 의 Turret 파트 중심과 같다(차체 뒤쪽 적재 칸)
			MuzzleLength = 3, -- 임시값 (studs)
			YawMin = -60, -- 임시값 (도): 발사대는 앞쪽 부채꼴만
			YawMax = 60, -- 임시값 (도)
			PitchMin = -5, -- 임시값 (도)
			PitchMax = 70, -- 임시값 (도)
		},
		VisualSize = { 0.6, 0.6, 2.6 }, -- 임시값 (studs)
		VisualColor = { 210, 210, 215 }, -- 임시값
	},
}
