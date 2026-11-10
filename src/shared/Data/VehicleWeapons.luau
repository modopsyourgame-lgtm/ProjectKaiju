--!strict
-- [Data 레지스트리: VehicleWeapons] 차량 무기의 식별자와 구조적 사실(6b단계, docs/stages/stage-6b.md §4). 수치는 두지 않고 Config.VehicleWeapons[무기 ID] 를 참조한다.
-- 무기 ID = Names.VehicleWeapon 의 값 = Config.VehicleWeapons 의 키 = Strings.VehicleWeapon.Names 의 키. 차량과의 연결은 Data/Vehicles.Info[차량 ID].Weapons.
-- 기존 영화·게임 무기를 연상시키는 이름 금지(일반 명사 + Tier). 무기를 늘리려면 여기·Config.VehicleWeapons·Names.VehicleWeapon·Strings.VehicleWeapon.Names 를 함께 추가한다.
-- 순수 데이터(require 금지).
--
-- 필드
--   Class      "Cannon"(단발 포) | "RocketLauncher"(로켓 발사대) — 표시·구분용. 6c 항공 무장·7 함포가 종류를 더한다
--   Kind       Names.DamageKind 값(Config.VehicleWeapons[ID].Kind 와 같아야 한다 — tests 가 검사). 폭발이 applyDamage 로 넘기는 종류
--   Turret     true 면 포탑(조준 방향이 차체와 독립) — 차량 Model 에 TurretPart 파트가 있어야 하고 Attr TurretYaw/TurretPitch 가 쓰인다. false 면 고정 무기(6c 항공 무장): Mount.ConeHalfAngle·ConeAxisPitch 원뿔로 자른다

return {
	List = {
		"VWpn_TankCannon_T1",
		"VWpn_Missile_T1",
		"VWpn_AutoCannon_T1",
		"VWpn_AirMissile_T1",
		"VWpn_RocketPod_T1",
		"VWpn_ChainGun_T1",
		"VWpn_NavalGun_T1",
		"VWpn_HeavyNavalGun_T1",
		"VWpn_ShipMissile_T1",
	}, -- 표시·검사 순서
	Classes = { "Cannon", "RocketLauncher" },
	Info = {
		VWpn_TankCannon_T1 = {
			Class = "Cannon",
			Kind = "Heavy",
			Turret = true,
		},
		VWpn_Missile_T1 = {
			Class = "RocketLauncher",
			Kind = "Heavy",
			Turret = true,
		},
		-- 6c 항공 무장(고정 무기: 차체 정면 기준 조준 원뿔 안으로 자른다 — Logic/VehicleWeapon.clampFixed). 항공 무장도 중화기(Heavy, 건물 파괴 9단계).
		VWpn_AutoCannon_T1 = { Class = "Cannon", Kind = "Heavy", Turret = false }, -- 전투기 기관포(빠른 직진 연발)
		VWpn_AirMissile_T1 = { Class = "RocketLauncher", Kind = "Heavy", Turret = false }, -- 전투기 미사일(장약 큰 로켓)
		VWpn_RocketPod_T1 = { Class = "RocketLauncher", Kind = "Heavy", Turret = false }, -- 헬기 로켓 포드(연발 로켓)
		VWpn_ChainGun_T1 = { Class = "Cannon", Kind = "Heavy", Turret = false }, -- 헬기 기관포(아래로 기울어진 넓은 원뿔)
		-- 7a 함포(포탑 무기). 함포는 중화기(Heavy, 건물 파괴 9단계). 한 차량의 포탑 무기들은 PivotOffset 이 같아야 한다(차량당 Turret 파트 하나)
		VWpn_NavalGun_T1 = { Class = "Cannon", Kind = "Heavy", Turret = true }, -- 함포(구축함 슬롯 1·전함 슬롯 2): 연발
		VWpn_HeavyNavalGun_T1 = { Class = "Cannon", Kind = "Heavy", Turret = true }, -- 주포(전함 슬롯 1): 느린 대구경 단발
		VWpn_ShipMissile_T1 = { Class = "RocketLauncher", Kind = "Heavy", Turret = true }, -- 함대지 미사일(구축함 슬롯 2)
	},
}
