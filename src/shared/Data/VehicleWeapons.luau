--!strict
-- [Data 레지스트리: VehicleWeapons] 차량 무기의 식별자와 구조적 사실(6b단계, docs/stages/stage-6b.md §4). 수치는 두지 않고 Config.VehicleWeapons[무기 ID] 를 참조한다.
-- 무기 ID = Names.VehicleWeapon 의 값 = Config.VehicleWeapons 의 키 = Strings.VehicleWeapon.Names 의 키. 차량과의 연결은 Data/Vehicles.Info[차량 ID].Weapons.
-- 기존 영화·게임 무기를 연상시키는 이름 금지(일반 명사 + Tier). 무기를 늘리려면 여기·Config.VehicleWeapons·Names.VehicleWeapon·Strings.VehicleWeapon.Names 를 함께 추가한다.
-- 순수 데이터(require 금지).
--
-- 필드
--   Class      "Cannon"(단발 포) | "RocketLauncher"(로켓 발사대) — 표시·구분용. 6c 항공 무장·7 함포가 종류를 더한다
--   Ammo       탄 종류(D-382, 클라이언트 탄 모양): Config.Projectile.Look.Ammo 의 키(Tracer_Rifle · Tracer_Cannon · Shell · GuidedMissile · Rocket · Bomb). 새 무기를 더하면 반드시 정한다(projectile_look.spec 이 빠진 무기를 잡는다)
--   Family     탄도 군(D-397, Config.Ballistics.Families 의 키): Bullet(총탄) · AutoCannon(기관포) · TankGun(전차포) · Missile(미사일) · Artillery(자주포) · NavalGun(함포) · Rocket(무유도 로켓) · Bomb(폭탄). 군이 탄도 규칙(직선/포물선/규칙에 없음)을 정한다. 새 무기를 더하면 반드시 정한다(ballistics_rules.spec 이 빠진 무기를 잡는다). 장비 확장 ID 는 기본 무기의 Info 를 그대로 쓴다
--   Kind       Names.DamageKind 값(Config.VehicleWeapons[ID].Kind 와 같아야 한다 — tests 가 검사). 폭발이 applyDamage 로 넘기는 종류
--   Turret     true 면 포탑(조준 방향이 차체와 독립) — 차량 Model 에 TurretPart 파트가 있어야 하고 Attr TurretYaw/TurretPitch 가 쓰인다. false 면 고정 무기(6c 항공 무장): Mount.ConeHalfAngle·ConeAxisPitch 원뿔로 자른다

return {
	List = {
		"VWpn_MachineGun_T1",
		"VWpn_Artillery_T1",
		"VWpn_Bomb_T1",
		"VWpn_TankCannon_T1",
		"VWpn_Missile_T1",
		"VWpn_AutoCannon_T1",
		"VWpn_AirMissile_T1",
		"VWpn_AirToAir_T1",
		"VWpn_SurfaceToAir_T1",
		"VWpn_RocketPod_T1",
		"VWpn_ChainGun_T1",
		"VWpn_NavalGun_T1",
		"VWpn_HeavyNavalGun_T1",
		"VWpn_ShipMissile_T1",
	}, -- 표시·검사 순서(차량 Weapons 슬롯에 붙는 중화기. 10b 민간 거치 무기는 MountList)
	MountList = {
		"VWpn_MountPistol_T1",
		"VWpn_MountSmg_T1",
		"VWpn_MountShotgun_T1",
		"VWpn_MountRifle_T1",
	}, -- 10b 민간 거치 무기(Mod_WeaponMount). 어느 차량의 Weapons 슬롯에도 없고 Attr MountedWeapon 으로 차량 인스턴스에 붙는다. 6b/6c/7a 시험이 List 를 '중화기 전부'로 가정하므로 따로 둔다. Info 에는 함께 있다
	Classes = { "Cannon", "RocketLauncher" },
	Info = {
		VWpn_MachineGun_T1 = {
			Class = "Cannon",
			Family = "Bullet",
			Kind = "Explosion",
			Turret = true,
			Ammo = "Tracer_Rifle",
		},
		VWpn_Artillery_T1 = { Class = "Cannon", Family = "Artillery", Kind = "Heavy", Turret = true, Ammo = "Shell" },
		VWpn_Bomb_T1 = {
			Class = "Cannon",
			Family = "Bomb",
			Kind = "Heavy",
			Turret = false,
			Release = "Drop",
			Ammo = "Bomb",
		},
		VWpn_TankCannon_T1 = {
			Class = "Cannon",
			Family = "TankGun",
			Kind = "Heavy",
			Turret = true,
			Ammo = "Shell",
		},
		VWpn_Missile_T1 = {
			Class = "RocketLauncher",
			Family = "Missile",
			Kind = "Heavy",
			Turret = true,
			Ammo = "GuidedMissile",
		},
		-- 6c 항공 무장(고정 무기: 차체 정면 기준 조준 원뿔 안으로 자른다 — Logic/VehicleWeapon.clampFixed). 항공 무장도 중화기(Heavy, 건물 파괴 9단계).
		VWpn_AutoCannon_T1 = {
			Class = "Cannon",
			Family = "AutoCannon",
			Kind = "Heavy",
			Turret = false,
			Ammo = "Tracer_Cannon",
		}, -- 전투기 기관포(빠른 직진 연발)
		VWpn_AirMissile_T1 = {
			Class = "RocketLauncher",
			Family = "Missile",
			Kind = "Heavy",
			Turret = false,
			Ammo = "GuidedMissile",
		}, -- 전투기 미사일(장약 큰 로켓)
		-- D-400 공중 표적 유도탄(전투기 슬롯 3, 기종별 탑재: Data/EquipmentRoster 의 AirToAir). 조준 원뿔 안의 적 항공기·항공형 괴수를 Logic/AirLock 으로 고정하고 쏘면 고정된 표적 쪽으로 방향을 튼다
		VWpn_AirToAir_T1 = {
			Class = "RocketLauncher",
			Family = "Missile",
			Kind = "Heavy",
			Turret = false,
			Ammo = "GuidedMissile",
		},
		-- D-401 지대공 유도탄(지상 발사차 Patriot·S-400 슬롯 2, 기종별 탑재: Data/EquipmentRoster 의 AirToAir). 포탑(발사관) 조준 방향 원뿔 안의 적 항공기·항공형 괴수를 고정하고 쏘면 표적 쪽으로 방향을 튼다. 포탑 무기다
		VWpn_SurfaceToAir_T1 = {
			Class = "RocketLauncher",
			Family = "Missile",
			Kind = "Heavy",
			Turret = true,
			Ammo = "GuidedMissile",
		},
		VWpn_RocketPod_T1 = {
			Class = "RocketLauncher",
			Family = "Rocket",
			Kind = "Heavy",
			Turret = false,
			Ammo = "Rocket",
		}, -- 헬기 로켓 포드(연발 로켓)
		VWpn_ChainGun_T1 = {
			Class = "Cannon",
			Family = "AutoCannon",
			Kind = "Heavy",
			Turret = false,
			Ammo = "Tracer_Cannon",
		}, -- 헬기 기관포(아래로 기울어진 넓은 원뿔)
		-- 7a 함포(포탑 무기). 함포는 중화기(Heavy, 건물 파괴 9단계). 한 차량의 포탑 무기들은 PivotOffset 이 같아야 한다(차량당 Turret 파트 하나)
		VWpn_NavalGun_T1 = { Class = "Cannon", Family = "NavalGun", Kind = "Heavy", Turret = true, Ammo = "Shell" }, -- 함포(구축함 슬롯 1·전함 슬롯 2): 연발
		VWpn_HeavyNavalGun_T1 = { Class = "Cannon", Family = "NavalGun", Kind = "Heavy", Turret = true, Ammo = "Shell" }, -- 주포(전함 슬롯 1): 느린 대구경 단발
		VWpn_ShipMissile_T1 = {
			Class = "RocketLauncher",
			Family = "Missile",
			Kind = "Heavy",
			Turret = true,
			Ammo = "GuidedMissile",
		}, -- 함대지 미사일(구축함 슬롯 2)
		-- 10b 민간 거치 무기(개조 Mod_WeaponMount. 어느 차량의 Weapons 에도 없고 Attr MountedWeapon 으로 차량 인스턴스에 붙는다). 투사체 체계 재사용 — ProjectileService 가 Bullet 을 받지 않고 Heavy 는 건물을 부수므로 Kind = Explosion
		VWpn_MountPistol_T1 = {
			Class = "Cannon",
			Family = "Bullet",
			Kind = "Explosion",
			Turret = true,
			Ammo = "Tracer_Rifle",
		},
		VWpn_MountSmg_T1 = {
			Class = "Cannon",
			Family = "Bullet",
			Kind = "Explosion",
			Turret = true,
			Ammo = "Tracer_Rifle",
		},
		VWpn_MountShotgun_T1 = {
			Class = "Cannon",
			Family = "Bullet",
			Kind = "Explosion",
			Turret = true,
			Ammo = "Tracer_Rifle",
		},
		VWpn_MountRifle_T1 = {
			Class = "Cannon",
			Family = "Bullet",
			Kind = "Explosion",
			Turret = true,
			Ammo = "Tracer_Rifle",
		},
	},
}
