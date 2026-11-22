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
--   Gravity                중력 가속(studs/초², 양수 = 아래로). 0 이면 직진. 탄도 규칙(Config.Ballistics 의 군 규칙)을 따라야 한다: 직선 군 = 0, 포물선 군 = MinArcGravity 이상(D-397, ballistics_rules.spec 이 모든 무기에서 검사). 실제 발사에는 Logic/BallisticRules.gravityFor 를 거친 값을 서버·클라이언트가 같이 쓴다(직선 군은 여기 값과 상관없이 0)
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
--   [고정 무기(Data/VehicleWeapons.Turret = false, 6c 항공 무장) — Mount 에 아래 두 키가 더 있다]
--   ConeHalfAngle          조준 원뿔 반각(도, 0 초과 90 이하). 서버·클라이언트는 조준 방향을 "원뿔 축에서 이 각도 안"으로 자른다(Logic/VehicleWeapon.clampFixed). 포탑 무기에는 없다
--   ConeAxisPitch          원뿔 축의 고각(도, 0 = 차체 정면, 음수 = 아래로 기울어짐). 방위는 항상 차체 정면
--   고정 무기의 YawMin/YawMax/PitchMin/PitchMax 는 원뿔을 감싸는 상자 값이다(서버·클라이언트는 쓰지 않는다. 6b 정합 시험의 Mount 검사를 통과시키는 용도이며 aircraft_config.spec 이 원뿔과 맞는지 본다).
--   PivotOffset 은 포구 기준점(기수 앞)이고 MuzzleLength 는 그 점에서 조준 방향으로 포구까지의 거리다. 탄속은 기체 최고 속도(Config.Aircraft.Stats)보다 충분히 빠르게(투사체는 기체 속도를 물려받지 않는다, D-166).
--   AirLock                (D-400) 공중 표적 유도탄만: { TurnRate(도/초), Lifetime(초), PathRange(studs) } — 표적을 고정(Config.AirLock)하고 쏘면 이 선회 한도로 표적 쪽으로 방향을 튼다. Targeting 과 같은 이름의 칸이 같은 뜻이다
--   Targeting.LaunchPath   유도·좌표 발사(차량의 발사 프로필이 없을 때)가 따르는 경로 이름(D-398): "Lofted" = 거리 비례 높이의 눈에 보이는 호(Config.FirePreparation.LaunchPaths.Lofted). 없으면 중력·선회만(전투기 미사일). 장비 확장 무기는 기본 무기의 Targeting 을 그대로 쓴다
--   [Visual — 클라이언트 투사체 표시(회색·밝은색 단순 파트, 디자인 추측 금지)]
--   VisualSize             { 너비, 높이, 길이 } 투사체 파트 크기
--   VisualColor            { r, g, b }
--   Caliber                구경(mm, D-382). 탄 모양의 크기를 정한다(Config.Projectile.Look: 지름 = 구경 x StudsPerMm, 최소 크기 보장). 서버 판정에는 쓰이지 않는 표시 전용 값

return {
	VWpn_MachineGun_T1 = {
		FireMode = "Auto",
		Kind = "Explosion",
		RoundsPerMinute = 540, -- 임시값
		MagazineSize = 60, -- 임시값
		ReserveAmmo = 240, -- 임시값
		ReloadTime = 4, -- 임시값
		EquipTime = 0.4, -- 임시값
		Spread = 1, -- 임시값
		MovingSpreadAdd = 0, -- 임시값
		SpreadPerShot = 0, -- 임시값
		SpreadRecoverPerSecond = 2, -- 임시값
		MaxSpread = 1, -- 임시값
		Projectile = {
			Speed = 550, -- 임시값
			Gravity = 0, -- 임시값
			Lifetime = 1.1, -- 임시값
			MaxRange = 420, -- 임시값
			ExplosionRadius = 1.5, -- 임시값
			ExplosionFullRadius = 1.5, -- 임시값
			ExplosionEdgeRatio = 1, -- 임시값
			ExplosionDamage = 24, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, 3, 0 }, -- 임시값
			MuzzleLength = 4, -- 임시값
			YawMin = -180, -- 임시값
			YawMax = 180, -- 임시값
			PitchMin = -12, -- 임시값
			PitchMax = 55, -- 임시값
		},
		VisualSize = { 0.5, 0.5, 1 }, -- 임시값
		VisualColor = { 210, 210, 210 }, -- 임시값
		Caliber = 12.7, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	VWpn_Artillery_T1 = {
		WaitForAlignment = true,
		Targeting = {
			Range = 1200, -- 임시값 (studs)
			Lifetime = 13, -- 임시값 (초)
			PathRange = 1900, -- 임시값 (studs)
			HighArc = true,
			StraightRange = 180, -- 임시값 (studs): 이 안의 직접 조준은 직선으로 발사한다
		},
		FireMode = "Semi",
		Kind = "Heavy",
		RoundsPerMinute = 12, -- 임시값
		MagazineSize = 3, -- 임시값
		ReserveAmmo = 15, -- 임시값
		ReloadTime = 8, -- 임시값
		EquipTime = 0.4, -- 임시값
		Spread = 0, -- 임시값
		MovingSpreadAdd = 0, -- 임시값
		SpreadPerShot = 0, -- 임시값
		SpreadRecoverPerSecond = 2, -- 임시값
		MaxSpread = 0, -- 임시값
		Projectile = {
			Speed = 210, -- 임시값
			Gravity = 34, -- 임시값
			Lifetime = 13, -- 임시값
			MaxRange = 1850, -- 임시값
			ExplosionRadius = 22, -- 임시값
			ExplosionFullRadius = 7, -- 임시값
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 2450, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, 3.5, 0 }, -- 임시값
			MuzzleLength = 4, -- 임시값
			YawMin = -180, -- 임시값
			YawMax = 180, -- 임시값
			PitchMin = -12, -- 임시값
			PitchMax = 78, -- 임시값
		},
		VisualSize = { 0.5, 0.5, 1 }, -- 임시값
		VisualColor = { 210, 210, 210 }, -- 임시값
		Caliber = 155, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	VWpn_Bomb_T1 = {
		FireMode = "Semi",
		Kind = "Heavy",
		RoundsPerMinute = 24, -- 임시값
		MagazineSize = 4, -- 임시값
		ReserveAmmo = 12, -- 임시값
		ReloadTime = 9, -- 임시값
		EquipTime = 0.4, -- 임시값
		Spread = 0, -- 임시값
		MovingSpreadAdd = 0, -- 임시값
		SpreadPerShot = 0, -- 임시값
		SpreadRecoverPerSecond = 2, -- 임시값
		MaxSpread = 0, -- 임시값
		Projectile = {
			Speed = 30, -- 임시값
			Gravity = 100, -- 임시값
			Lifetime = 6, -- 임시값
			MaxRange = 1300, -- 임시값
			ExplosionRadius = 24, -- 임시값
			ExplosionFullRadius = 8, -- 임시값
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 2300, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, -3, 0 }, -- 임시값
			MuzzleLength = 1, -- 임시값
			ConeHalfAngle = 4, -- 임시값
			ConeAxisPitch = -90, -- 임시값
		},
		VisualSize = { 0.5, 0.5, 1 }, -- 임시값
		VisualColor = { 210, 210, 210 }, -- 임시값
		Caliber = 450, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	VWpn_TankCannon_T1 = {
		WaitForAlignment = true,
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
			Gravity = 0, -- 임시값 (studs/초²): 전차포는 직선(D-397 탄도 규칙, Config.Ballistics 군 TankGun = Straight). 전에는 50 이었다(낙하를 고각 보정으로 메웠다). 직선이라 클라이언트는 화면 조준점으로 곧장 겨눈다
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
		Caliber = 120, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	VWpn_Missile_T1 = {
		Targeting = { Range = 2800, Lifetime = 17, PathRange = 4200, TurnRate = 95, LaunchPath = "Lofted" }, -- 임시값 (studs, 초, 도/초). LaunchPath: 프로필 없는 유도·좌표 발사의 경로(D-398 눈에 보이는 호, Config.FirePreparation.LaunchPaths.Lofted)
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
			Gravity = 8, -- 임시값 (studs/초²): 미사일은 포물선(D-397, 군 Missile = Arc). 직접 발사는 이 값으로 처지고(클라이언트가 고각을 보정), 유도·좌표 발사는 낮은 호로 쏘며 steer 가 표적으로 되돌린다(발사 프로필 경로 Cruise·Ballistic 은 자체 경로식이라 중력 0)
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
		Caliber = 180, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	----------------------------------------------------------------------
	-- 6c 항공 무장(고정 무기). 전투기 = 기관포(슬롯 1)·미사일(슬롯 2), 헬리콥터 = 로켓 포드(슬롯 1)·기관포(슬롯 2). 발사 상태 기계·탄창은 6b 와 같다(차량 한 대에 귀속).
	----------------------------------------------------------------------
	VWpn_AutoCannon_T1 = {
		FireMode = "Auto",
		RoundsPerMinute = 420, -- 임시값 (빠른 연발: 7발/초)
		MagazineSize = 150, -- 임시값
		ReserveAmmo = 450, -- 임시값
		ReloadTime = 4, -- 임시값 (초)
		EquipTime = 0.4, -- 임시값 (초)
		Spread = 0.6, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.05, -- 임시값 (도)
		SpreadRecoverPerSecond = 3, -- 임시값 (도/초)
		MaxSpread = 2.5, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 480, -- 임시값 (studs/초): 전투기 최고 속도 220 의 2배 이상
			Gravity = 0, -- 임시값 (studs/초²): 직진
			Lifetime = 1.4, -- 임시값 (초): 발사자 상한(Limits.MaxPerOwner)을 넘지 않게 짧게(7발/초 × 1.4초 = 약 10발이 동시에 날아간다)
			MaxRange = 640, -- 임시값 (studs)
			ExplosionRadius = 4, -- 임시값 (studs): 작은 폭발
			ExplosionFullRadius = 1.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.4, -- 임시값
			ExplosionDamage = 90, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, 0, -9.5 }, -- 임시값 (studs): 전투기 기수 앞
			MuzzleLength = 1, -- 임시값 (studs)
			YawMin = -6, -- 임시값 (도): 원뿔을 감싸는 상자(쓰지 않음)
			YawMax = 6, -- 임시값 (도)
			PitchMin = -6, -- 임시값 (도)
			PitchMax = 6, -- 임시값 (도)
			ConeHalfAngle = 6, -- 임시값 (도): 기수 방향에서 이 각도 안만 쏜다(조종으로 겨눈다)
			ConeAxisPitch = 0, -- 임시값 (도)
		},
		VisualSize = { 0.3, 0.3, 2 }, -- 임시값 (studs)
		VisualColor = { 255, 235, 150 }, -- 임시값
		Caliber = 30, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	VWpn_AirMissile_T1 = {
		Targeting = { Range = 3400, Lifetime = 17, PathRange = 4400, TurnRate = 105 }, -- 임시값 (studs, 초, 도/초)
		FireMode = "Semi",
		RoundsPerMinute = 40, -- 임시값 (1.5초 간격)
		MagazineSize = 4, -- 임시값
		ReserveAmmo = 12, -- 임시값
		ReloadTime = 6, -- 임시값 (초)
		EquipTime = 0.8, -- 임시값 (초)
		Spread = 0.3, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 1, -- 임시값 (도/초)
		MaxSpread = 0.3, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 340, -- 임시값 (studs/초)
			Gravity = 8, -- 임시값 (studs/초²): 미사일은 포물선(D-397, 군 Missile = Arc). 전에는 0(직진)이었다. 지상 미사일 발사차(8)·함대지(6)와 같은 크기. 유도 중에는 steer 가 표적으로 되돌린다
			Lifetime = 4, -- 임시값 (초)
			MaxRange = 1300, -- 임시값 (studs)
			ExplosionRadius = 14, -- 임시값 (studs): 큰 폭발
			ExplosionFullRadius = 4, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 2000, -- 임시값: 장약이 큰 로켓
		},
		Mount = {
			PivotOffset = { 0, -1.2, -9.5 }, -- 임시값 (studs): 기수 앞 아래
			MuzzleLength = 1.5, -- 임시값 (studs)
			YawMin = -10, -- 임시값 (도): 원뿔을 감싸는 상자(쓰지 않음)
			YawMax = 10, -- 임시값 (도)
			PitchMin = -10, -- 임시값 (도)
			PitchMax = 10, -- 임시값 (도)
			ConeHalfAngle = 10, -- 임시값 (도)
			ConeAxisPitch = 0, -- 임시값 (도)
		},
		VisualSize = { 0.6, 0.6, 3 }, -- 임시값 (studs)
		VisualColor = { 215, 215, 220 }, -- 임시값
		Caliber = 200, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	-- D-400 공중 표적 유도탄(전투기 슬롯 3, 기종별 탑재 수량은 Data/EquipmentRoster 의 AirToAir 가 MagazineSize 를 대신한다 — Equipment.extendConfig). 조준 원뿔 안의 적 항공기·항공형 괴수를
	-- 고정(Config.AirLock·Logic/AirLock)한 채 쏘면 AirLock.TurnRate 로 표적 쪽으로 방향을 튼다(플레어가 끊는다). 고정하지 못했으면 일반 미사일처럼 앞으로 나간다(중력 처짐만).
	-- 기존 Targeting(레이더·좌표 입력: 괴수용)은 없다 — 이 무기는 TargetingController 의 입력을 받지 않는다.
	VWpn_AirToAir_T1 = {
		AirLock = { TurnRate = 110, Lifetime = 14, PathRange = 3600 }, -- 임시값 (도/초, 초, studs): 고정 발사의 선회 한도·수명·경로 길이 상한(Targeting 의 같은 이름 칸과 같은 뜻)
		FireMode = "Semi",
		RoundsPerMinute = 30, -- 임시값 (2초 간격)
		MagazineSize = 4, -- 임시값: 기종별 탑재 수량(Data/EquipmentRoster.AirToAir)이 확장 무기 ID 에서 이 값을 대신한다
		ReserveAmmo = 0, -- 임시값: 예비탄 없음(탑재한 만큼만, 재장전 없음)
		ReloadTime = 5, -- 임시값 (초)
		EquipTime = 0.8, -- 임시값 (초)
		Spread = 0.3, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 1, -- 임시값 (도/초)
		MaxSpread = 0.3, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 360, -- 임시값 (studs/초): 전투기 최고 속도 220 보다 빠르다
			Gravity = 8, -- 임시값 (studs/초²): 미사일은 포물선(D-397, 군 Missile = Arc). 고정하지 못한 직접 발사만 처진다
			Lifetime = 4, -- 임시값 (초): 고정하지 못한 직접 발사의 수명(고정 발사는 AirLock.Lifetime)
			MaxRange = 1400, -- 임시값 (studs): 직접 발사의 사거리(고정 발사는 AirLock.PathRange)
			ExplosionRadius = 12, -- 임시값 (studs)
			ExplosionFullRadius = 3.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 1500, -- 임시값: 전투기(1200)·초계기(1450)·헬기(1500)를 한 발에, 폭격기(2000)를 두 발에 잡는다
		},
		Mount = {
			PivotOffset = { 0, -1.2, -9.5 }, -- 임시값 (studs): 기수 앞 아래
			MuzzleLength = 1.5, -- 임시값 (studs)
			YawMin = -10, -- 임시값 (도): 원뿔을 감싸는 상자(쓰지 않음)
			YawMax = 10, -- 임시값 (도)
			PitchMin = -10, -- 임시값 (도)
			PitchMax = 10, -- 임시값 (도)
			ConeHalfAngle = 10, -- 임시값 (도)
			ConeAxisPitch = 0, -- 임시값 (도)
		},
		VisualSize = { 0.5, 0.5, 2.6 }, -- 임시값 (studs)
		VisualColor = { 215, 215, 220 }, -- 임시값
		Caliber = 127, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	-- D-401 지대공 유도탄(지상 발사차 Patriot·S-400 슬롯 2, 기종별 탑재 수량은 Data/EquipmentRoster 의 AirToAir 가 MagazineSize 를 대신한다 — Equipment.extendConfig). 전투기 공중 표적 유도탄(VWpn_AirToAir_T1)과 같은
	-- 고정 규칙(Logic/AirLock·Services/AirLockService)을 쓰되, 원뿔 축이 차체 앞이 아니라 포탑(발사관) 조준 방향(Attr TurretYaw/TurretPitch)이고 AirLock 표의 고정 거리·유도 선회 값이 전투기와 다르다:
	-- 사거리는 더 길고(3200 > 2200) 선회는 더 느리다(80 < 110 도/초). AirLock 표에 없는 칸(원뿔 각·고정 시간 …)은 Config.AirLock 의 값을 쓴다. 고정하지 못했으면 일반 미사일처럼 발사관 방향으로 나간다.
	VWpn_SurfaceToAir_T1 = {
		AirLock = {
			TurnRate = 80, -- 임시값 (도/초): 유도 선회 한도(전투기 110 보다 느리게)
			Lifetime = 16, -- 임시값 (초): 고정 발사 수명
			PathRange = 4400, -- 임시값 (studs): 고정 발사 경로 길이 상한
			Range = 3200, -- 임시값 (studs): 고정 가능 거리(전투기 Config.AirLock.Range 2200 보다 길게)
			KeepRange = 3500, -- 임시값 (studs): 고정한 뒤 유지 거리(Range 이상)
			ConeHalfAngle = 8, -- 임시값 (도): 포탑 조준 방향 원뿔의 반각(전투기와 같은 값)
			KeepConeHalfAngle = 14, -- 임시값 (도): 고정한 뒤 유지 원뿔
			LockSeconds = 1.5, -- 임시값 (초): 원뿔 안에 머물러야 하는 시간(전투기와 같은 값)
		},
		FireMode = "Semi",
		RoundsPerMinute = 30, -- 임시값 (2초 간격)
		MagazineSize = 4, -- 임시값: 기종별 탑재 수량(Data/EquipmentRoster.AirToAir)이 확장 무기 ID 에서 이 값을 대신한다
		ReserveAmmo = 0, -- 임시값: 예비탄 없음(탑재한 만큼만, 재장전 없음)
		ReloadTime = 5, -- 임시값 (초)
		EquipTime = 0.8, -- 임시값 (초)
		Spread = 0.3, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 1, -- 임시값 (도/초)
		MaxSpread = 0.3, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 340, -- 임시값 (studs/초)
			Gravity = 8, -- 임시값 (studs/초²): 미사일은 포물선(D-397, 군 Missile = Arc). 고정하지 못한 직접 발사만 처진다
			Lifetime = 4, -- 임시값 (초): 고정하지 못한 직접 발사의 수명(고정 발사는 AirLock.Lifetime)
			MaxRange = 1400, -- 임시값 (studs): 직접 발사의 사거리(고정 발사는 AirLock.PathRange)
			ExplosionRadius = 12, -- 임시값 (studs)
			ExplosionFullRadius = 3.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 1500, -- 임시값: 전투기 공중 표적 유도탄과 같다(항공기 한 발)
		},
		Mount = {
			PivotOffset = { 0, 3, 4 }, -- 임시값 (studs): 같은 발사차의 지상 미사일(VWpn_Missile_T1)과 같다(차량당 포탑 파트 하나, 포탑 무기들은 PivotOffset 이 같아야 한다)
			MuzzleLength = 3, -- 임시값 (studs)
			YawMin = -60, -- 임시값 (도): 지상 미사일과 같다
			YawMax = 60, -- 임시값 (도)
			PitchMin = -5, -- 임시값 (도)
			PitchMax = 70, -- 임시값 (도)
		},
		VisualSize = { 0.5, 0.5, 2.6 }, -- 임시값 (studs)
		VisualColor = { 215, 215, 220 }, -- 임시값
		Caliber = 127, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	VWpn_RocketPod_T1 = {
		Targeting = { Range = 800, Lifetime = 4, PathRange = 800 }, -- 임시값 (studs, 초): 좌표 사격만
		FireMode = "Auto",
		RoundsPerMinute = 100, -- 임시값 (0.6초 간격)
		MagazineSize = 14, -- 임시값
		ReserveAmmo = 42, -- 임시값
		ReloadTime = 5, -- 임시값 (초)
		EquipTime = 0.5, -- 임시값 (초)
		Spread = 1.2, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.2, -- 임시값 (도)
		SpreadRecoverPerSecond = 2, -- 임시값 (도/초)
		MaxSpread = 3, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 230, -- 임시값 (studs/초): 헬기 최고 속도 95 의 2배 이상
			Gravity = 12, -- 임시값 (studs/초²): 직진 위주. 무유도 로켓은 탄도 규칙에 없다(D-397 군 Rocket = Unruled — 현행 유지)
			Lifetime = 4, -- 임시값 (초)
			MaxRange = 800, -- 임시값 (studs)
			ExplosionRadius = 9, -- 임시값 (studs): 중간 폭발
			ExplosionFullRadius = 3, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 700, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, -1.5, -6.5 }, -- 임시값 (studs): 기수 앞 아래
			MuzzleLength = 1.5, -- 임시값 (studs)
			YawMin = -20, -- 임시값 (도): 원뿔을 감싸는 상자(쓰지 않음)
			YawMax = 20, -- 임시값 (도)
			PitchMin = -32, -- 임시값 (도)
			PitchMax = 8, -- 임시값 (도)
			ConeHalfAngle = 20, -- 임시값 (도): 넓은 원뿔(헬기는 제자리에서 지상 표적을 겨눈다)
			ConeAxisPitch = -12, -- 임시값 (도): 아래로 기울어진 축
		},
		VisualSize = { 0.5, 0.5, 2.4 }, -- 임시값 (studs)
		VisualColor = { 210, 210, 215 }, -- 임시값
		Caliber = 70, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	VWpn_ChainGun_T1 = {
		FireMode = "Auto",
		RoundsPerMinute = 360, -- 임시값 (6발/초)
		MagazineSize = 120, -- 임시값
		ReserveAmmo = 360, -- 임시값
		ReloadTime = 4, -- 임시값 (초)
		EquipTime = 0.4, -- 임시값 (초)
		Spread = 1, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.05, -- 임시값 (도)
		SpreadRecoverPerSecond = 3, -- 임시값 (도/초)
		MaxSpread = 3, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 420, -- 임시값 (studs/초)
			Gravity = 0, -- 임시값 (studs/초²): 직진
			Lifetime = 1.4, -- 임시값 (초)
			MaxRange = 560, -- 임시값 (studs)
			ExplosionRadius = 4, -- 임시값 (studs)
			ExplosionFullRadius = 1.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.4, -- 임시값
			ExplosionDamage = 80, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, -1.2, -7 }, -- 임시값 (studs): 기수 앞 아래
			MuzzleLength = 1, -- 임시값 (studs)
			YawMin = -18, -- 임시값 (도): 원뿔을 감싸는 상자(쓰지 않음)
			YawMax = 18, -- 임시값 (도)
			PitchMin = -28, -- 임시값 (도)
			PitchMax = 8, -- 임시값 (도)
			ConeHalfAngle = 18, -- 임시값 (도)
			ConeAxisPitch = -10, -- 임시값 (도)
		},
		VisualSize = { 0.3, 0.3, 2 }, -- 임시값 (studs)
		VisualColor = { 255, 235, 150 }, -- 임시값
		Caliber = 30, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	----------------------------------------------------------------------
	-- 7a 함포(포탑 무기: Data/VehicleWeapons.Turret = true). 구축함 = 함포(슬롯 1)·함대지 미사일(슬롯 2), 전함 = 주포(슬롯 1)·함포(슬롯 2), 항모 = 무기 없음. 모두 Kind = Heavy(사양: 함포는 중화기, 9단계).
	-- 포탑 파트는 차량당 하나(Data/Vehicles.TurretPart)라서 같은 차량의 포탑 무기들은 PivotOffset·방위 한계를 같게 둔다. 함포는 구축함·전함이 같이 쓰므로 두 함선의 Turret 파트 중심이 같다(Assets/Vehicles: {0, 7.5, -34}).
	-- 발사 상태 기계·탄창은 6b 와 같다(차량 한 대에 귀속). 탄속은 함선 최고 속도(Config.Ship.Stats)보다 충분히 빠르고(투사체는 함선 속도를 물려받지 않는다, D-166) 중력 보정은 클라이언트가 한다.
	----------------------------------------------------------------------
	VWpn_NavalGun_T1 = {
		FireMode = "Auto",
		RoundsPerMinute = 150, -- 임시값 (0.4초 간격 연발)
		MagazineSize = 30, -- 임시값
		ReserveAmmo = 120, -- 임시값
		ReloadTime = 5, -- 임시값 (초)
		EquipTime = 0.5, -- 임시값 (초)
		Spread = 0.5, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.05, -- 임시값 (도)
		SpreadRecoverPerSecond = 2, -- 임시값 (도/초)
		MaxSpread = 2, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 380, -- 임시값 (studs/초)
			Gravity = 40, -- 임시값 (studs/초²): 사거리 1250 에서 약 3.3초 날아 낙하 약 220 → 클라이언트가 고각을 보정한다
			Lifetime = 3.5, -- 임시값 (초): 발사자 상한(Limits.MaxPerOwner 16)을 넘지 않게(2.5발/초 × 3.5초 = 약 9발 + 미사일 3발)
			MaxRange = 1250, -- 임시값 (studs, D-405: 1100 → 1250. 새 맵 배치에서 구축함 포가 닿는 도시 건물 면적이 69.6% 라 사양 80% 를 통과하는 최소값(1250 = 80.004%, 1249 = 79.8%)으로 늘렸다. 시드 6 기준이고 배치가 바뀌면 다시 맞춘다)
			ExplosionRadius = 8, -- 임시값 (studs)
			ExplosionFullRadius = 2.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.3, -- 임시값
			ExplosionDamage = 260, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, 7.5, -34 }, -- 임시값 (studs): Assets/Vehicles 구축함·전함 Turret 파트 중심(두 함선 공통)
			MuzzleLength = 5, -- 임시값 (studs)
			YawMin = -180, -- 임시값 (도): 전방위 회전
			YawMax = 180, -- 임시값 (도)
			PitchMin = -5, -- 임시값 (도)
			PitchMax = 40, -- 임시값 (도)
		},
		VisualSize = { 0.7, 0.7, 2.4 }, -- 임시값 (studs)
		VisualColor = { 200, 200, 205 }, -- 임시값
		Caliber = 127, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	VWpn_HeavyNavalGun_T1 = {
		FireMode = "Semi",
		RoundsPerMinute = 20, -- 임시값 (느린 단발: 3초 간격)
		MagazineSize = 4, -- 임시값
		ReserveAmmo = 24, -- 임시값
		ReloadTime = 8, -- 임시값 (초)
		EquipTime = 0.8, -- 임시값 (초)
		Spread = 0.2, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 1, -- 임시값 (도/초)
		MaxSpread = 0.2, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 330, -- 임시값 (studs/초)
			Gravity = 45, -- 임시값 (studs/초²)
			Lifetime = 7, -- 임시값 (초)
			MaxRange = 1600, -- 임시값 (studs): 사거리 1600 에서 약 4.8초
			ExplosionRadius = 20, -- 임시값 (studs): 큰 폭발
			ExplosionFullRadius = 6, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.2, -- 임시값
			ExplosionDamage = 3200, -- 임시값: 대구경 주포(heavy_balance.spec 가 괴수 대비 목표를 검사)
		},
		Mount = {
			PivotOffset = { 0, 7.5, -34 }, -- 임시값 (studs): Assets/Vehicles 전함 Turret 파트 중심(함포와 같다)
			MuzzleLength = 9, -- 임시값 (studs)
			YawMin = -180, -- 임시값 (도)
			YawMax = 180, -- 임시값 (도)
			PitchMin = -5, -- 임시값 (도)
			PitchMax = 40, -- 임시값 (도): 같은 차량의 포탑 무기와 같게(Vehicle.Aim 은 슬롯 1 한계로 포탑 Attribute 를 쓰므로 어긋나면 표시가 떨린다; ship_config.spec 이 검사)
		},
		VisualSize = { 1.2, 1.2, 4 }, -- 임시값 (studs)
		VisualColor = { 190, 190, 195 }, -- 임시값
		Caliber = 406, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
	VWpn_ShipMissile_T1 = {
		Targeting = { Range = 3600, Lifetime = 18, PathRange = 4600, TurnRate = 85, LaunchPath = "Lofted" }, -- 임시값 (studs, 초, 도/초). LaunchPath: 유도·좌표 발사의 경로(D-398 눈에 보이는 호)
		FireMode = "Auto",
		RoundsPerMinute = 30, -- 임시값 (2초 간격)
		MagazineSize = 4, -- 임시값
		ReserveAmmo = 16, -- 임시값
		ReloadTime = 8, -- 임시값 (초)
		EquipTime = 0.6, -- 임시값 (초)
		Spread = 0.8, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.2, -- 임시값 (도)
		SpreadRecoverPerSecond = 2, -- 임시값 (도/초)
		MaxSpread = 2.5, -- 임시값 (도)
		Kind = "Heavy",
		Projectile = {
			Speed = 260, -- 임시값 (studs/초)
			Gravity = 6, -- 임시값 (studs/초²): 함대지 미사일은 포물선(D-397, 군 Missile = Arc). 유도 중에는 steer 가 표적으로 되돌린다
			Lifetime = 6, -- 임시값 (초)
			MaxRange = 1500, -- 임시값 (studs)
			ExplosionRadius = 12, -- 임시값 (studs): 중간 폭발
			ExplosionFullRadius = 3.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 0.25, -- 임시값
			ExplosionDamage = 1800, -- 임시값
		},
		Mount = {
			PivotOffset = { 0, 7.5, -34 }, -- 임시값 (studs): Assets/Vehicles 구축함 Turret 파트 중심(함포와 같다)
			MuzzleLength = 4, -- 임시값 (studs)
			YawMin = -180, -- 임시값 (도)
			YawMax = 180, -- 임시값 (도)
			PitchMin = -5, -- 임시값 (도)
			PitchMax = 40, -- 임시값 (도): 같은 차량의 포탑 무기(함포)와 같게(위 주석 참고; ship_config.spec 이 검사)
		},
		VisualSize = { 0.6, 0.6, 2.8 }, -- 임시값 (studs)
		VisualColor = { 215, 215, 220 }, -- 임시값
		Caliber = 350, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	----------------------------------------------------------------------
	-- 10b 민간 차량 거치 무기(Mod_WeaponMount, Data/VehicleWeapons 에 등록되지만 어느 차량의 Weapons 슬롯에도 없다 — 개조가 차량 인스턴스에 Attr MountedWeapon 으로 붙인다).
	-- 투사체 체계 재사용(새 발사 경로 없음): ProjectileService 가 Bullet 을 받지 않고 Heavy 는 건물·건설물을 부수므로 Kind = "Explosion"(건물·건설물 무피해, Config.Destruction.Blast.Kinds·Config.Build.DamageKinds).
	-- ExplosionDamage 는 사람·괴수에 대한 값이다. 차량 직격은 휴대 무기의 피해와 감쇠(Config.Weapons), Bullet 차량 배율과 Config.Mod.WeaponMount.VehicleDamageMultiplier 를 쓴다.
	----------------------------------------------------------------------
	-- 거치 권총
	VWpn_MountPistol_T1 = {
		FireMode = "Semi",
		RoundsPerMinute = 360, -- 임시값
		MagazineSize = 12, -- 임시값
		ReserveAmmo = 48, -- 임시값
		ReloadTime = 1.4, -- 임시값 (초)
		EquipTime = 0.4, -- 임시값 (초)
		Spread = 1.5, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.5, -- 임시값 (도)
		SpreadRecoverPerSecond = 4, -- 임시값 (도/초)
		MaxSpread = 3, -- 임시값 (도)
		Kind = "Explosion",
		Projectile = {
			Speed = 450, -- 임시값 (studs/초): 탄환이라 빠르다
			Gravity = 0, -- 임시값 (studs/초²): 직진
			Lifetime = 1.5, -- 임시값 (초)
			MaxRange = 300, -- 임시값 (studs)
			ExplosionRadius = 1.5, -- 임시값 (studs): 탄환이라 아주 작은 폭발 = 명중 판정 반경
			ExplosionFullRadius = 1.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 1, -- 임시값
			ExplosionDamage = 12, -- 임시값: 사람·괴수에 대한 한 발 피해
		},
		Mount = {
			PivotOffset = { 0, 3, 6 }, -- 임시값 (studs): Config.Mod.WeaponMount.VisualOffset 과 같다(민간 차량 두 종의 지붕 뒤쪽, 좌석 위)
			MuzzleLength = 1.5, -- 임시값 (studs)
			YawMin = -180, -- 임시값 (도): 전방위
			YawMax = 180, -- 임시값 (도)
			PitchMin = -10, -- 임시값 (도)
			PitchMax = 45, -- 임시값 (도)
		},
		VisualSize = { 0.2, 0.2, 1.2 }, -- 임시값 (studs)
		VisualColor = { 200, 200, 205 }, -- 임시값
		Caliber = 9, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	-- 거치 기관단총
	VWpn_MountSmg_T1 = {
		FireMode = "Auto",
		RoundsPerMinute = 540, -- 임시값 (Vehicle.Fire 호출 제한 12/초 ÷ 허용 오차 1.2 = 10/초 아래)
		MagazineSize = 30, -- 임시값
		ReserveAmmo = 120, -- 임시값
		ReloadTime = 1.9, -- 임시값 (초)
		EquipTime = 0.4, -- 임시값 (초)
		Spread = 2.5, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.3, -- 임시값 (도)
		SpreadRecoverPerSecond = 4, -- 임시값 (도/초)
		MaxSpread = 5, -- 임시값 (도)
		Kind = "Explosion",
		Projectile = {
			Speed = 450, -- 임시값 (studs/초): 탄환이라 빠르다
			Gravity = 0, -- 임시값 (studs/초²): 직진
			Lifetime = 1, -- 임시값 (초)
			MaxRange = 250, -- 임시값 (studs)
			ExplosionRadius = 1.5, -- 임시값 (studs): 탄환이라 아주 작은 폭발 = 명중 판정 반경
			ExplosionFullRadius = 1.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 1, -- 임시값
			ExplosionDamage = 7, -- 임시값: 사람·괴수에 대한 한 발 피해
		},
		Mount = {
			PivotOffset = { 0, 3, 6 }, -- 임시값 (studs): Config.Mod.WeaponMount.VisualOffset 과 같다(민간 차량 두 종의 지붕 뒤쪽, 좌석 위)
			MuzzleLength = 1.5, -- 임시값 (studs)
			YawMin = -180, -- 임시값 (도): 전방위
			YawMax = 180, -- 임시값 (도)
			PitchMin = -10, -- 임시값 (도)
			PitchMax = 45, -- 임시값 (도)
		},
		VisualSize = { 0.2, 0.2, 1.2 }, -- 임시값 (studs)
		VisualColor = { 200, 200, 205 }, -- 임시값
		Caliber = 9, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	-- 거치 산탄총(펠릿 여러 개를 큰 반경 한 발로 근사)
	VWpn_MountShotgun_T1 = {
		FireMode = "Semi",
		RoundsPerMinute = 70, -- 임시값
		MagazineSize = 6, -- 임시값
		ReserveAmmo = 24, -- 임시값
		ReloadTime = 2.6, -- 임시값 (초)
		EquipTime = 0.4, -- 임시값 (초)
		Spread = 6, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0, -- 임시값 (도)
		SpreadRecoverPerSecond = 4, -- 임시값 (도/초)
		MaxSpread = 6, -- 임시값 (도)
		Kind = "Explosion",
		Projectile = {
			Speed = 350, -- 임시값 (studs/초): 탄환이라 빠르다
			Gravity = 0, -- 임시값 (studs/초²): 직진
			Lifetime = 0.6, -- 임시값 (초)
			MaxRange = 120, -- 임시값 (studs)
			ExplosionRadius = 2.5, -- 임시값 (studs): 탄환이라 아주 작은 폭발 = 명중 판정 반경
			ExplosionFullRadius = 2.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 1, -- 임시값
			ExplosionDamage = 30, -- 임시값: 사람·괴수에 대한 한 발 피해
		},
		Mount = {
			PivotOffset = { 0, 3, 6 }, -- 임시값 (studs): Config.Mod.WeaponMount.VisualOffset 과 같다(민간 차량 두 종의 지붕 뒤쪽, 좌석 위)
			MuzzleLength = 1.5, -- 임시값 (studs)
			YawMin = -180, -- 임시값 (도): 전방위
			YawMax = 180, -- 임시값 (도)
			PitchMin = -10, -- 임시값 (도)
			PitchMax = 45, -- 임시값 (도)
		},
		VisualSize = { 0.3, 0.3, 1.0 }, -- 임시값 (studs)
		VisualColor = { 200, 200, 205 }, -- 임시값
		Caliber = 18.5, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},

	-- 거치 소총
	VWpn_MountRifle_T1 = {
		FireMode = "Auto",
		RoundsPerMinute = 450, -- 임시값
		MagazineSize = 30, -- 임시값
		ReserveAmmo = 120, -- 임시값
		ReloadTime = 2.2, -- 임시값 (초)
		EquipTime = 0.4, -- 임시값 (초)
		Spread = 1, -- 임시값 (도)
		MovingSpreadAdd = 0, -- 임시값 (도)
		SpreadPerShot = 0.2, -- 임시값 (도)
		SpreadRecoverPerSecond = 4, -- 임시값 (도/초)
		MaxSpread = 3, -- 임시값 (도)
		Kind = "Explosion",
		Projectile = {
			Speed = 600, -- 임시값 (studs/초): 탄환이라 빠르다
			Gravity = 0, -- 임시값 (studs/초²): 직진
			Lifetime = 1.2, -- 임시값 (초)
			MaxRange = 600, -- 임시값 (studs)
			ExplosionRadius = 1.5, -- 임시값 (studs): 탄환이라 아주 작은 폭발 = 명중 판정 반경
			ExplosionFullRadius = 1.5, -- 임시값 (studs)
			ExplosionEdgeRatio = 1, -- 임시값
			ExplosionDamage = 14, -- 임시값: 사람·괴수에 대한 한 발 피해
		},
		Mount = {
			PivotOffset = { 0, 3, 6 }, -- 임시값 (studs): Config.Mod.WeaponMount.VisualOffset 과 같다(민간 차량 두 종의 지붕 뒤쪽, 좌석 위)
			MuzzleLength = 1.5, -- 임시값 (studs)
			YawMin = -180, -- 임시값 (도): 전방위
			YawMax = 180, -- 임시값 (도)
			PitchMin = -10, -- 임시값 (도)
			PitchMax = 45, -- 임시값 (도)
		},
		VisualSize = { 0.2, 0.2, 1.6 }, -- 임시값 (studs)
		VisualColor = { 200, 200, 205 }, -- 임시값
		Caliber = 7.62, -- 임시값 (mm): 탄 모양 크기(Config.Projectile.Look). 표시 전용
	},
}
