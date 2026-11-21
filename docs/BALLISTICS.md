# 탄도 규칙 (D-397, 2026-11-21)

게임의 모든 발사체(차량 무기·방공포탄·휴대 총기)가 **직선**인지 **포물선**인지를 한 곳(`Config.Ballistics`)에서 정하고, 서버와 클라이언트가 같은 함수(`Logic/BallisticRules`)로 읽는다. 아래 §2 의 표는 코드에서 자동으로 만든다(`lune run tools/ballistics/printTable`). 새 무기를 데이터에 한 줄 더하면 표에 한 줄이 늘고 시험이 규칙을 검사한다.

이번 단계는 **탄도 규칙 정리**다. 이전 요청의 직사/곡사 전환(키·버튼)은 만들지 않았다. D-398 에서 지상·함선 미사일의 눈에 보이는 호(§9)를, D-399 에서 군인 로켓 발사기(`InfantryRocket` 군, §10)를 이 규칙 위에 추가했다. 대공 유도 미사일은 D-400 에서 추가한다.

## 1. 규칙

| 규칙 | 뜻 | 해당하는 것 |
|---|---|---|
| **직선** (`Straight`) | 중력 낙하 없음. 화면 조준점이 가리키는 지점으로 곧장(위아래 각도 포함) 겨눈다 | 총탄(소총·기관총·거치 총기·휴대 총기)·기관포·전차포·보병 로켓 |
| **포물선** (`Arc`) | 중력이 있다. 조준점에 닿는 낮은 호의 고각을 더한다 | 미사일(유도·좌표 사격 포함)·좌표 사격 무기(자주포·함포 포함) |
| **규칙에 없음** (`Unruled`) | 사용자 규칙에 언급이 없는 탄 — **현행 동작 유지**(중력·발사 방식을 바꾸지 않는다) | 무유도 로켓(헬기 로켓 포드)·폭탄·방공포탄 |

- **데이터 위치**: 규칙표 `Config.Ballistics.Families`(군 → 규칙), 무기의 군 `Data/VehicleWeapons.Info[무기].Family`(차량 무기)·`Data/Weapons.Info[무기].Family`(휴대 총기)·`Config.Ballistics.Others`(방공포탄 등 그 밖의 투사체). 장비 확장 무기 ID(`<기본 ID>_<그룹>_<단계>` 차량 무기 54개 + 장비 소총 `Eq_Rifle_NN` 15개)는 기본 무기의 `Info` 를 그대로 쓰므로 군이 같다(시험이 전수 확인). 기본 무기 21개와 합쳐 표는 모두 90줄이다.
- **새 무기를 더하는 법**: 데이터에 한 줄을 더하고 `Family` 만 고른다(예: 보병 로켓은 `Family = "InfantryRocket"` — 이미 직선 칸이 있다). 군을 빼먹거나, 직선인데 설정 중력이 0 이 아니거나, 포물선인데 중력이 `MinArcGravity` 미만이면 시험이 실패한다(`ballistics_rules.spec`).
- **발사 중력의 단 하나의 입구**: `BallisticRules.gravityFor(Config.Ballistics, 무기 Info, 설정 중력)`. 직선 군은 설정 값과 상관없이 **0**(설정이 잘못돼도 직진), 포물선 군·규칙에 없는 군은 설정 값. 서버(`VehicleWeaponService.gravityOf`)와 클라이언트(`VehicleWeaponController.shotGravityOf`)가 둘 다 이 함수만 부른다(시험이 소스를 읽어 확인).

## 2. 지금의 표 (자동 생성 — 손으로 고치지 않는다)

`lune run tools/ballistics/printTable --write` 가 표시 사이를 다시 쓰고, `ballistics_doc.spec` 이 문서와 데이터가 같은지 검사한다.

<!-- BALLISTICS-TABLE:BEGIN -->
### 규칙표 (Config.Ballistics.Families)

| 군 | 규칙 | 설명 | 이 군의 무기 |
| --- | --- | --- | --- |
| `AutoCannon` | 직선 | 기관포 | `VWpn_AutoCannon_T1` `VWpn_ChainGun_T1` |
| `Bullet` | 직선 | 총탄(소총·기관총·거치 총기) | `VWpn_MachineGun_T1` `VWpn_MountPistol_T1` `VWpn_MountSmg_T1` `VWpn_MountShotgun_T1` `VWpn_MountRifle_T1` `Wpn_Pistol_T1` `Wpn_Smg_T1` `Wpn_Shotgun_T1` `Wpn_Rifle_T1` |
| `InfantryRocket` | 직선 | 보병 로켓(군인 로켓 발사기, D-399) | `Wpn_Rocket_T1` |
| `TankGun` | 직선 | 전차포 | `VWpn_TankCannon_T1` |
| `Artillery` | 포물선 | 자주포(좌표 사격 곡사) | `VWpn_Artillery_T1` |
| `Missile` | 포물선 | 미사일(유도·좌표 사격 포함) | `VWpn_Missile_T1` `VWpn_AirMissile_T1` `VWpn_AirToAir_T1` `VWpn_SurfaceToAir_T1` `VWpn_ShipMissile_T1` |
| `NavalGun` | 포물선 | 함포(좌표 사격 무기 군 — 지금은 직접 조준만 있다) | `VWpn_NavalGun_T1` `VWpn_HeavyNavalGun_T1` |
| `AntiAirGun` | 규칙에 없음 — 현행 유지 | 방공포 | `AntiAir_Shell_T1` |
| `Bomb` | 규칙에 없음 — 현행 유지 | 폭탄 | `VWpn_Bomb_T1` |
| `Rocket` | 규칙에 없음 — 현행 유지 | 무유도 로켓 | `VWpn_RocketPod_T1` |

### 모든 발사체 (기본 무기 24개 — 장비 확장 ID 는 기본 무기와 같은 군이다)

| 무기 ID | 군 | 탄 종류 | 탄도 | 중력 (실제 값 ← 설정 필드) | 방식 | 유도·좌표 | 고각 범위 | 방향 결정 (화면 조준점 반영) | 서버 계산 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `VWpn_MachineGun_T1` | 총탄(소총·기관총·거치 총기) | Tracer_Rifle | 직선 | 0 ← `Config.VehicleWeapons.VWpn_MachineGun_T1.Projectile.Gravity` | 투사체 | 무유도 | -12~55° (포탑) | 화면 조준점으로 곧장(위·아래 포함, 고각 보정 없음) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_Artillery_T1` | 자주포(좌표 사격 곡사) | Shell | 포물선 | 34 (직접 조준 180 이내는 0) ← `Config.VehicleWeapons.VWpn_Artillery_T1.Projectile.Gravity` | 투사체 | 좌표 사격(곡사) | -12~78° (포탑) | 화면 조준점에 닿는 낮은 호의 고각(중력 보정) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_Bomb_T1` | 폭탄 | Bomb | 규칙에 없음 — 현행 유지 | 100 (투하) ← `Config.VehicleWeapons.VWpn_Bomb_T1.Projectile.Gravity` | 투하 | 무유도 | -90° 고정 | 조준과 무관하게 아래로 투하(기체 속도를 물려받는다) | VehicleWeaponService → ProjectileService |
| `VWpn_TankCannon_T1` | 전차포 | Shell | 직선 | 0 ← `Config.VehicleWeapons.VWpn_TankCannon_T1.Projectile.Gravity` | 투사체 | 무유도 | -8~35° (포탑) | 화면 조준점으로 곧장(위·아래 포함, 고각 보정 없음) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_Missile_T1` | 미사일(유도·좌표 사격 포함) | GuidedMissile | 포물선 | 8 ← `Config.VehicleWeapons.VWpn_Missile_T1.Projectile.Gravity` | 투사체 | 유도 95°/초 · 좌표 사격 · 호 Lofted(꼭대기 = 거리의 15%) | -5~70° (포탑) | 화면 조준점에 닿는 낮은 호의 고각(중력 보정) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_AutoCannon_T1` | 기관포 | Tracer_Cannon | 직선 | 0 ← `Config.VehicleWeapons.VWpn_AutoCannon_T1.Projectile.Gravity` | 투사체 | 무유도 | -6~6° (원뿔) | 화면 조준점으로 곧장 → 기수 원뿔 안으로 자름(고정 무장 — 원뿔 밖은 기체 조종) · 서버도 같은 원뿔로 자름 | VehicleWeaponService → ProjectileService |
| `VWpn_AirMissile_T1` | 미사일(유도·좌표 사격 포함) | GuidedMissile | 포물선 | 8 ← `Config.VehicleWeapons.VWpn_AirMissile_T1.Projectile.Gravity` | 투사체 | 유도 105°/초 · 좌표 사격 | -10~10° (원뿔) | 화면 조준점에 닿는 낮은 호의 고각 → 기수 원뿔 안으로 자름(고정 무장) · 서버도 같은 원뿔로 자름 | VehicleWeaponService → ProjectileService |
| `VWpn_AirToAir_T1` | 미사일(유도·좌표 사격 포함) | GuidedMissile | 포물선 | 8 ← `Config.VehicleWeapons.VWpn_AirToAir_T1.Projectile.Gravity` | 투사체 | 무유도 | -10~10° (원뿔) | 화면 조준점에 닿는 낮은 호의 고각 → 기수 원뿔 안으로 자름(고정 무장) · 서버도 같은 원뿔로 자름 | VehicleWeaponService → ProjectileService |
| `VWpn_SurfaceToAir_T1` | 미사일(유도·좌표 사격 포함) | GuidedMissile | 포물선 | 8 ← `Config.VehicleWeapons.VWpn_SurfaceToAir_T1.Projectile.Gravity` | 투사체 | 무유도 | -5~70° (포탑) | 화면 조준점에 닿는 낮은 호의 고각(중력 보정) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_RocketPod_T1` | 무유도 로켓 | Rocket | 규칙에 없음 — 현행 유지 | 12 ← `Config.VehicleWeapons.VWpn_RocketPod_T1.Projectile.Gravity` | 투사체 | 좌표 사격 | -32~8° (원뿔) | 화면 조준점 → 기수 원뿔 안으로 자름(고정 무장 — 원뿔 밖은 기체 조종) · 서버도 같은 원뿔로 자름 | VehicleWeaponService → ProjectileService |
| `VWpn_ChainGun_T1` | 기관포 | Tracer_Cannon | 직선 | 0 ← `Config.VehicleWeapons.VWpn_ChainGun_T1.Projectile.Gravity` | 투사체 | 무유도 | -28~8° (원뿔) | 화면 조준점으로 곧장 → 기수 원뿔 안으로 자름(고정 무장 — 원뿔 밖은 기체 조종) · 서버도 같은 원뿔로 자름 | VehicleWeaponService → ProjectileService |
| `VWpn_NavalGun_T1` | 함포(좌표 사격 무기 군 — 지금은 직접 조준만 있다) | Shell | 포물선 | 40 ← `Config.VehicleWeapons.VWpn_NavalGun_T1.Projectile.Gravity` | 투사체 | 무유도 | -5~40° (포탑) | 화면 조준점에 닿는 낮은 호의 고각(중력 보정) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_HeavyNavalGun_T1` | 함포(좌표 사격 무기 군 — 지금은 직접 조준만 있다) | Shell | 포물선 | 45 ← `Config.VehicleWeapons.VWpn_HeavyNavalGun_T1.Projectile.Gravity` | 투사체 | 무유도 | -5~40° (포탑) | 화면 조준점에 닿는 낮은 호의 고각(중력 보정) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_ShipMissile_T1` | 미사일(유도·좌표 사격 포함) | GuidedMissile | 포물선 | 6 ← `Config.VehicleWeapons.VWpn_ShipMissile_T1.Projectile.Gravity` | 투사체 | 유도 85°/초 · 좌표 사격 · 호 Lofted(꼭대기 = 거리의 15%) | -5~40° (포탑) | 화면 조준점에 닿는 낮은 호의 고각(중력 보정) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_MountPistol_T1` | 총탄(소총·기관총·거치 총기) | Tracer_Rifle | 직선 | 0 ← `Config.VehicleWeapons.VWpn_MountPistol_T1.Projectile.Gravity` | 투사체 | 무유도 | -10~45° (포탑) | 화면 조준점으로 곧장(위·아래 포함, 고각 보정 없음) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_MountSmg_T1` | 총탄(소총·기관총·거치 총기) | Tracer_Rifle | 직선 | 0 ← `Config.VehicleWeapons.VWpn_MountSmg_T1.Projectile.Gravity` | 투사체 | 무유도 | -10~45° (포탑) | 화면 조준점으로 곧장(위·아래 포함, 고각 보정 없음) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_MountShotgun_T1` | 총탄(소총·기관총·거치 총기) | Tracer_Rifle | 직선 | 0 ← `Config.VehicleWeapons.VWpn_MountShotgun_T1.Projectile.Gravity` | 투사체 | 무유도 | -10~45° (포탑) | 화면 조준점으로 곧장(위·아래 포함, 고각 보정 없음) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `VWpn_MountRifle_T1` | 총탄(소총·기관총·거치 총기) | Tracer_Rifle | 직선 | 0 ← `Config.VehicleWeapons.VWpn_MountRifle_T1.Projectile.Gravity` | 투사체 | 무유도 | -10~45° (포탑) | 화면 조준점으로 곧장(위·아래 포함, 고각 보정 없음) → 포탑 한계로 자름 · 서버도 같은 한계로 자르고 회전 속도로 따라감 | VehicleWeaponService → ProjectileService |
| `Wpn_Pistol_T1` | 총탄(소총·기관총·거치 총기) | Pistol | 직선 | 0 (즉시 명중 — 낙하 없음) | 즉시 명중 | 무유도 | — | 카메라 조준선(위·아래 포함)을 서버가 쏴 즉시 명중 판정 | CombatService(즉시 명중 · 로켓은 서버가 ProjectileService 투사체로 쏜다) |
| `Wpn_Smg_T1` | 총탄(소총·기관총·거치 총기) | Smg | 직선 | 0 (즉시 명중 — 낙하 없음) | 즉시 명중 | 무유도 | — | 카메라 조준선(위·아래 포함)을 서버가 쏴 즉시 명중 판정 | CombatService(즉시 명중 · 로켓은 서버가 ProjectileService 투사체로 쏜다) |
| `Wpn_Shotgun_T1` | 총탄(소총·기관총·거치 총기) | Shotgun | 직선 | 0 (즉시 명중 — 낙하 없음) | 즉시 명중 | 무유도 | — | 카메라 조준선(위·아래 포함)을 서버가 쏴 즉시 명중 판정 | CombatService(즉시 명중 · 로켓은 서버가 ProjectileService 투사체로 쏜다) |
| `Wpn_Rifle_T1` | 총탄(소총·기관총·거치 총기) | Rifle | 직선 | 0 (즉시 명중 — 낙하 없음) | 즉시 명중 | 무유도 | — | 카메라 조준선(위·아래 포함)을 서버가 쏴 즉시 명중 판정 | CombatService(즉시 명중 · 로켓은 서버가 ProjectileService 투사체로 쏜다) |
| `Wpn_Rocket_T1` | 보병 로켓(군인 로켓 발사기, D-399) | Launcher | 직선 | 0 ← `Config.Weapons.Wpn_Rocket_T1.Projectile.Gravity` | 투사체 | 무유도 | — | 화면 조준점으로 곧장(위·아래 포함) — 서버가 단위 방향을 받아 서버 원점에서 직선 투사체로 쏜다(CombatService) | CombatService(즉시 명중 · 로켓은 서버가 ProjectileService 투사체로 쏜다) |
| `AntiAir_Shell_T1` | 방공포 | Tracer_Cannon | 규칙에 없음 — 현행 유지 | 40 ← `Config.AntiAir.Weapon.Gravity` | 투사체 | 무유도 | — | 서버가 괴수를 자동 조준(선행 조준 + 고각 보정) | AntiAirService → ProjectileService |
<!-- BALLISTICS-TABLE:END -->

장비 확장 무기 ID 까지 한 줄씩 보려면 `lune run tools/ballistics/printTable --all`.

## 3. 변경 전 → 후 (전체 발사체)

변경 전은 HEAD `70a1700`(D-396)의 코드를 읽고 Lune 서버·클라이언트 시뮬레이션으로 측정했다. 후는 §2 의 자동 표와 같은 값이다.

| 무기 (탄) | 규칙 | 전: 중력 / 방향 결정 | 후: 중력 / 방향 결정 | 바뀌었나 |
|---|---|---|---|---|
| `VWpn_MachineGun_T1` 및 거치 총기 4종 `VWpn_Mount*_T1` (소총·기관총 예광) | 직선 | 0 / 조준점 고각 그대로(포탑 한계 −12~55°·−10~45°) | 같다 | 아니오 |
| `VWpn_AutoCannon_T1` (전투기 기관포)·`VWpn_ChainGun_T1` (헬기 기관포) | 직선 | 0 / 조준점 → 기수 원뿔 안으로 자름(±6°·−28~8°) | 같다 | 아니오 |
| `Wpn_Pistol/Smg/Shotgun/Rifle_T1` (휴대 총기, 즉시 명중) | 직선 | 낙하 없음 / 카메라 조준선(위아래 포함) | 같다 | 아니오 |
| **`VWpn_TankCannon_T1`** (전차 포탄) | 직선 | **50** / 낙하를 메우려고 고각을 들었다(수평 조준 → +16.9°) | **0** / 조준점으로 곧장 | **예** |
| **`VWpn_AirMissile_T1`** (전투기 미사일) | 포물선 | **0** / 직진(유도·좌표도 중력 0 강제) | **8** / 낮은 호 + 유도 중 처짐 | **예** |
| **`VWpn_Missile_T1`** (지상 미사일 발사차) | 포물선 | 8 / 직접 발사만. **유도·좌표 발사는 중력 0 강제** | 8 / 유도·좌표 발사도 중력 적용 → **D-398: 호 `Lofted`**(§9) | **예**(유도·좌표) |
| **`VWpn_ShipMissile_T1`** (함대지 미사일) | 포물선 | 6 / 직접 발사만. **유도·좌표 발사는 중력 0 강제** | 6 / 유도·좌표 발사도 중력 적용 → **D-398: 호 `Lofted`**(§9) | **예**(유도·좌표) |
| `VWpn_Artillery_T1` (자주포) | 포물선 | 34 / 좌표 사격 낮은 호·`HighArc`·`StraightRange` 180 안은 직선 | 같다(확인) | 아니오 |
| `VWpn_NavalGun_T1`·`VWpn_HeavyNavalGun_T1` (함포) | 포물선 | 40·45 / 고각 보정 | 같다(확인) | 아니오 |
| `VWpn_RocketPod_T1` (헬기 로켓 포드, 무유도 로켓) | 규칙에 없음 | 12 / 원뿔 안 고각 보정 | 같다 | 아니오 — 규칙에 없음, 현행 유지 |
| `VWpn_Bomb_T1` (폭탄) | 규칙에 없음 | 100 / 투하(조준 무관) | 같다 | 아니오 — 규칙에 없음, 현행 유지 |
| `AntiAir_Shell_T1` (방공포탄) | 규칙에 없음 | 40 / 서버 자동 조준(선행 + 고각) | 같다 | 아니오 — 규칙에 없음, 현행 유지 |
| 보병 로켓 (`InfantryRocket` 군) | 직선 | 게임에 없음 | 규칙 칸만(무기 없음) | **D-399 에서 `Wpn_Rocket_T1` 로 추가**(§10) |
| 괴수 투사체 | — | 없음(투사체 발사처는 차량 무기·방공포뿐) | — | — |

바뀐 곳은 **세 곳**이다: 전차포 중력 50 → 0(`Config.VehicleWeapons`), 공대공 미사일 중력 0 → 8(`Config.VehicleWeapons`), 지상·함대지 미사일의 **유도·좌표 발사** 중력 0 강제 해제(`VehicleWeaponService`·`ProjectileService`). 새로 정한 중력 수치는 없다 — 같은 미사일 군의 기존 값(8·6)을 공대공 미사일에도 같은 크기(8)로 썼다.

## 4. 수평으로만 나가던 무기 조사 (변경 전 측정)

**결론: 직선 무기 중에 위아래 각도를 버리고 수평으로만 나가던 무기는 없었다.** 서버(`onFire`·`onAim`)와 클라이언트(`aimFromSight`·`applyAim`) 모두 방향 전체(방위+고각)를 쓰고 한계 안에서만 자른다. 측정은 두 가지다.

**① 서버**(HEAD): 같은 방위에서 요청 고각 −40~85° 를 보내 실제 발사 고각을 쟀다. 모든 무기가 한계 안은 그대로, 밖은 한계로 잘렸다(예: 전차포 40° → 35°, 기관총 70° → 55°, 기관포 10° → 6°).

**② 클라이언트**(HEAD): 화면 조준을 0~60° 로 두고(지면에 안 닿는 시선) `Vehicle.Fire` 로 보낸 방향의 고각을 쟀다. 한계로 잘리는 칸은 *굵게*.

| 무기 | 화면 0° | 5° | 15° | 30° | 45° | 60° | 변경 후 |
|---|---|---|---|---|---|---|---|
| 전차포(전: 중력 50) | **16.9** | 22.3 | 33.0 | *35.0* | *35.0* | *35.0* | 0.3 · 5.3 · 15.3 · 30.2 · *35* · *35* |
| 기관총(APC) | 0.2 | 5.2 | 15.2 | 30.2 | 45.2 | *55.0* | 같다 |
| 전투기 기관포 | 0.3 | 5.5 | *6.0* | *6.0* | *6.0* | *6.0* | 같다 |
| 헬기 기관포 | 0.4 | 5.6 | *8.0* | *8.0* | *8.0* | *8.0* | 같다 |
| 전투기 미사일(전: 중력 0) | 0.1 | 5.2 | *10.0* | *10.0* | *10.0* | *10.0* | 6.8 · *10* · *10* · … (수평 조준이 +6.8° 로 든다) |
| 지상 미사일 발사차 | 13.9 | 19.1 | 29.4 | 44.0 | 57.4 | 69.5 | 같다 |
| 함포·함대지 미사일·주포 | 9.2 · 9.6 · 12.8 | 14.8 · 14.8 · 18.5 | 25.6 · 25.0 · 29.5 | *40* | *40* | *40* | 같다 |
| 헬기 로켓 포드 | 6.7 | *8.0* | *8.0* | *8.0* | *8.0* | *8.0* | 같다 |
| **자주포** | **0.0** | **0.0** | **0.0** | **0.0** | **0.0** | **0.0** | 같다 — 아래 ③ |

**위아래가 잘리는 경우(수평이 아니라 한계)** — 물리적으로 조준 권한이 제한된 곳이다:
- **고정 무장 원뿔**: 전투기 기관포 ±6°·전투기 미사일 ±10°(축 0°), 헬기 기관포 −28~8°(축 −10°, 반각 18°)·로켓 포드 −32~8°(축 −12°, 반각 20°). 기수에 고정된 무기라 원뿔 밖은 기체를 조종해 겨눈다(D-165). 사용자가 "물리적으로 조준 권한이 없는 고정 무장은 기존 설계를 존중"하도록 정한 대로 **바꾸지 않았다**(바꾸면 항공 전투 밸런스가 눈에 띄게 달라진다).
- **포탑 고각 한계**: 전차포 −8~35°·기관총 −12~55°·자주포 −12~78°·미사일 발사차 −5~70°·함포 −5~40°·거치 총기 −10~45°. 포탑의 기계적 한계라 그대로다. 서버도 같은 한계로 자른다(§5).

**③ 자주포의 수평 대체 경로(고치지 않음)**: 자주포는 포물선 군(좌표 사격·`HighArc`)이다. 화면 조준이 하늘·수평선이라 아무것도 못 맞히거나, 낮은 호가 포탑 한계 밖일 때 클라이언트가 포신을 **방위만 쓰고 고각 0°** 로 두고 한계(빨간 원)를 표시한다(`aimFromSight` 의 `artillery` 대체 경로, D-393). 이 값은 포신의 표시일 뿐 **실제 포탄은 서버가 목표 지점에서 낮은 호를 계산**해 쏜다(`coordinateAim`, 못 닿으면 `OutOfRange` 로 거절). 직선 무기가 아니고 거절·표시 설계라 바꾸지 않았다.

**고친 것**: "수평으로만 나가는" 무기는 없었지만, 직선 규칙과 어긋난 **전차포**가 있었다. 전차포는 낙하(중력 50)를 메우려고 조준보다 위로 포신을 들었다(수평 조준 → +16.9°, 포탄은 조준점에 떨어졌지만 방향이 조준점을 향하지 않았다). 직선 규칙에 맞춰 중력 0 으로 하고 화면 조준점으로 곧장 겨누게 했다.

## 5. 서버도 같은 식으로 계산한다

| 계산 | 서버 | 클라이언트(표시·예측) | 공유하는 순수 함수 |
|---|---|---|---|
| 발사 중력 | `VehicleWeaponService.gravityOf` | `VehicleWeaponController.shotGravityOf` | `Logic/BallisticRules.gravityFor` + `Config.Ballistics` (클라이언트가 보낸 값은 쓰지 않는다) |
| 포탑·원뿔 한계로 자르기 | `onFire`·`onAim` | `aimFromSight`(조준)·`probeBarrel` | `Logic/VehicleWeapon.clamp`(포탑 `clampAim`·고정 `clampFixed`) |
| 낮은 호 고각 | `onFire`(`targeted`)·`coordinateAim` | `aimFromSight` | `Logic/Projectile.launchDirection`·`artilleryGravity` |
| 궤적(위치) | `ProjectileService.advanceRecord` | `ProjectileController`·`GunReticle.impactPoint` | `Logic/Projectile.advance`·`positionAt` |
| 유도 미사일 선회·처짐 | `ProjectileService.advanceRecord` | 서버가 보낸 갱신(`Update`)을 같은 `positionAt` 으로 그린다 | `Logic/Projectile.steer`·`droop` |

- **서버는 클라이언트의 방향을 그대로 믿지 않는다**: 방향이 비었거나(영벡터)·길이가 단위가 아니거나·NaN/무한대면 거절(`BadDirection`), 한계 밖의 위아래·좌우 각은 같은 한계로 잘라 쏜다. 중력·탄속·원점·피해는 클라이언트가 보낼 수 없고 서버가 정한다. 직선 무기의 방향은 클라이언트가 단위 방향으로 보내고 서버가 한계로 자른다 — 위조해도 포탑·원뿔 한계 밖으로 나가지 않고, 중력은 서버가 직선 군에서 0 으로 정한다.
- 시험: `ballistics_server_sim.spec`(서버: 직선 낙하 없음·고각 반영·한계 경계·위조 방향·포물선 중력·유도 미사일), `ballistics_client_sim.spec`(클라이언트: 직선 곧장·한계 경계·포물선 보정·**같은 방향이면 클라이언트 로컬 탄 = 서버 spawn 요청의 중력·방향**).

## 6. 사거리·도달 시간이 달라진 무기

`Config` 의 `MaxRange`(경로 길이 상한)·`Targeting.Range`(목표 거리 한도)는 **하나도 바꾸지 않았다**(의미 유지, D-396 의 SHOP_DETAILS 표시와 같다).

| 무기 | 변화 | 수치(같은 높이 목표) |
|---|---|---|
| 전차포 | 낙하가 없어져 도달 시간이 조금 짧아진다(탄속 300 그대로). 조준점에 닿는다는 점은 같다 | 800 studs: 2.739 s → 2.667 s(−2.6%), 900 studs: 3.106 s → 3.000 s(−3.4%), 400 studs: 1.342 s → 1.333 s |
| 전투기 미사일(직접 발사) | 중력 8 로 처진다. 클라이언트가 고각을 보정하므로(원뿔 ±10° 안) 조준점에 닿는다 | 1000 studs: 고각 +1.98°, 도달 시간 2.941 s → 2.943 s. 같은 고각으로 쏘면 1300 studs 에서 58 studs 낙하 |
| 유도·좌표 미사일(지상 발사차 8·함대지 6·전투기 8) | 낮은 호로 쏘고 중력으로 처지며 선회 한도 안에서 표적으로 되돌아간다. **선회 한도(95·85·105°/초)는 그대로** | 지상 발사차 좌표 유도 약 2000 studs: 발사 고각 10.07°(표적 직선 0.43°), 표적 직선에서 최대 **1.54 studs** 벗어났다가 돌아옴, 도달 시간 9.08 s → 9.08 s(차이 없음), 표적에 정확히 도달 |

> (D-397 시점의 측정. **D-398 이후 지상·함대지 유도·좌표 미사일은 이 처짐 호가 아니라 §9 의 눈에 보이는 호를 쓴다. 전투기 미사일만 이 처짐 호 그대로.**) 유도 미사일의 호가 작은 이유: 선회 한도(95~105°/초)가 중력이 만드는 처짐(8/340 rad/초 ≈ 1.3°/초)보다 수십 배 커서 steer 가 곧바로 되돌린다. 호를 더 눈에 띄게 하려면 `Config.VehicleWeapons` 의 중력을 올리면 되지만, 낮은 호가 닿아야 하는 거리(`속도² / 중력 ≥ Targeting.Range`) 때문에 지상 미사일 발사차는 약 17, 함대지는 약 18, 전투기는 약 34 가 상한이다(시험이 이 조건을 검사한다). 선회 한도를 바꾸지 않는다는 요청대로 기존 값(8·6)을 유지했다.

## 7. 규칙의 예외·해석(보수적 기본값)

- **경로가 있는 유도탄**(`Config.FirePreparation.Vehicles` 의 순항 `Cruise`·탄도 `Ballistic` 발사 차량, D-398 의 `Lofted` 호)은 자체 경로식이 위치를 정해 **중력을 또 주지 않는다**(`Ballistic` 은 베지어 호 `loftedPosition`, `Cruise` 는 지형 추적, `Lofted` 는 `Projectile.arcPosition`) — 현행 유지.
- **자주포 `StraightRange`**(180 studs): 이 안의 직접 조준은 직선(중력 0)으로 쏜다 — 자주포의 기존 설계라 그대로 둔다(표의 "직접 조준 180 이내는 0").
- **함포(`NavalGun`)**: 지금 좌표 사격 입력이 없고 직접 조준만 있다. 사용자 규칙("좌표 사격 무기, 자주포·함포 포함")대로 포물선 군이고 중력은 원래 있었다(40·45).
- **고정 무장 원뿔·포탑 한계**: 바꾸지 않았다(§4).
- **휴대 총기(즉시 명중)**: 중력 필드가 없고 낙하가 없다 — 직선. 서버가 카메라 조준선을 쏴 판정한다(`CombatService`).
- **직사/곡사 전환 키·버튼**: 만들지 않았다(이전 요청 취소). 이번 단계는 입력이 바뀌지 않는다(조준 방식만 바뀜) — 새 키·모바일 버튼 없음.

## 9. 눈에 보이는 미사일 호 (D-398, 2026-11-21)

D-397 의 유도 미사일 호(중력 처짐)는 약 1.5 studs 라 눈에 안 보였다. 지상 발사차·함선에서 쏘는 **유도·좌표 미사일**이 위로 솟았다가 표적으로 내려오는 호를 그린다. **전투기 미사일(`VWpn_AirMissile_T1`)은 호 없이 D-397 그대로(거의 직선)**다.

| 항목 | 값 |
|---|---|
| 설정 | `Config.FirePreparation.LaunchPaths.Lofted`: `PeakFraction` 0.15(거리의 15%)·`MinPeak` 20·`MaxPeak` 450 studs·`DurationFactor` 1.08(전부 임시값). 어느 무기가 쓰는가: `Config.VehicleWeapons[무기].Targeting.LaunchPath = "Lofted"`(지상 미사일 `VWpn_Missile_T1`·함대지 `VWpn_ShipMissile_T1`, 장비 확장 무기 ID 는 기본 무기 그대로) |
| 꼭대기 높이 | `Projectile.arcPeak(거리) = clamp(거리 x 0.15, MinPeak, MaxPeak)`. 호는 표적 직선 위로 `4 x peak x t(1 - t)` 솟는다(t = 비행 비율) — `Projectile.arcPosition` |
| 위치 | 서버 `ProjectileService.advanceRecord` 가 스텝마다 `arcPosition` 으로 정한다(중력·선회 한도 개입 없음, `Gravity` 0). 표적이 움직이면(레이더 락온 괴수·차량) 끝점이 매 스텝 현재 표적 위치를 따라간다. 처음 방향 = 호의 출발 접선(`arcStartDirection`) |
| 비행 시간 | `거리 / 탄속 x DurationFactor`(호가 직선보다 약 6% 길어 1.08 배) — 수명·경로 길이 한도(`Targeting.Lifetime`·`PathRange`) 안 |
| 경로 우선순위 | 발사 프로필(`FirePreparation.Vehicles`) 경로(순항·탄도)가 있는 차량은 그 경로. 없으면 무기의 `LaunchPath`. 둘 다 없으면 D-397 의 중력 처짐(전투기 미사일). 프로필 차량도 `Vehicles[차량].Path = "Lofted"` 한 줄이면 이 호를 쓴다 |
| 플레어 | 플레어가 추적을 끊으면(`ProjectileService.diverge`) 경로 정보가 지워지고 플레어 지점으로 휜다(시험) |
| 직접 발사(좌표·락온 없이) | 유도가 아니므로 D-397 그대로(중력 처짐, 클라이언트가 고각 보정) |

**측정(시험 월드, 같은 높이 표적, 서버 선분 기록)** — 호 높이 = 표적 직선 위로 솟은 최대 높이:

| 발사 | 경로 | 직선 거리 | 호 높이 | 비행 시간(직선 시간) | 표적 오차 |
|---|---|---|---|---|---|
| 지상 발사차(프로필 없음) | Lofted | 296 | 44.3 (15.0%) | 1.47 s (1.35 s) | 0.0 |
| 지상 발사차(프로필 없음) | Lofted | 996 | 149.4 (15.0%) | 4.90 s (4.53 s) | 0.0 |
| 지상 발사차(프로필 없음) | Lofted | 1996 | 299.4 (15.0%) | 9.80 s (9.07 s) | 0.0 |
| 구축함 함대지 미사일 | Lofted | 2428 | 364.1 (15.0%) | 10.10 s (9.34 s) | 0.0 |
| (참고) 순항 프로필 지상 발사차 | Cruise | 999 | 180.6 (18.1%) | 5.28 s (4.54 s) | 0.0 |
| (참고) 탄도 프로필 지상 발사차 | Ballistic | 998 | 230.6 (23.1%) | 6.13 s (4.53 s) | 0.0 |

**게임 안의 지상 발사 차량은 모두 발사 프로필(순항·탄도)을 가졌다**(`FirePreparation.Vehicles`: 기본 발사차·Patriot·S-400 = 순항, BM-13·BM-21·BM-30·HIMARS = 탄도). 그래서 이 차량들은 전부터 호가 눈에 보였고(위 참고 행: 순항 약 18%·탄도 약 23%) 이번 변경이 바꾼 것은 **프로필이 없는 유도·좌표 미사일 = 함선(함대지)과, 프로필 없이 설정한 지상 발사차**다. 프로필 차량을 15% 호로 바꾸려면 `Vehicles[차량].Path = "Lofted"` 한 줄이다(순항의 지형 추적·탄도의 높은 호는 사용자가 정한 기종 설정 D-365 라 바꾸지 않았다).

## 10. 군인 로켓 발사기 (D-399, 2026-11-21)

`Wpn_Rocket_T1`: `InfantryRocket` 군(**직선**, 중력 0)의 첫 무기다. 군인 진영 보병이 상점에서 사서 소총 다음 슬롯에 들고 쏜다. 표 §2 에 한 줄로 자동으로 들어 있다(방식 = 투사체, 방향 = 화면 조준점으로 곧장).

| 항목 | 값 |
|---|---|
| 발사 | 쏘면 서버가 서버 원점(눈 + `MuzzleOffset`)에서 직선 투사체를 만든다(`CombatService.onFire` → `ProjectileService.spawn`, `Kind = "Explosion"`, 건물은 부수지 않는다). 클라이언트는 방향만 보낸다(소총과 같은 4개 인자). 중력은 차량 무기와 같은 함수 `BallisticRules.gravityFor` 가 정한다(설정 중력이 남아도 0) |
| 방향 | 화면 조준점을 향해 위아래 각도까지 그대로(PC 마우스 포인터·모바일 화면 가운데). 서버가 영벡터·길이 이상 방향을 거절하고 퍼짐(`Spread`)을 더한다 |
| 수치(전부 임시값, `Config.Weapons.Wpn_Rocket_T1`) | 1발 피해 1200(폭발 중심, 반경 12·전량 반경 3·가장자리 25%), 탄속 150 studs/초, 수명 4초, 사거리(경로 길이) 500 studs, 발사 간격 3초(분당 20발), **탄창 1발 + 예비탄 4발**, 장전 3.2초(쏠 때마다 장전), 장착 대기 0.7초, 퍼짐 0.4°(이동 중 +1.6°) |
| 균형(`docs/BALANCE_TTK.md` 기존 무기 사이) | 지상 미사일 600 < **로켓 1200** < 전차 포 2400. 전차(3000) 3발·장갑차(2200) 2발·헬기(1500) 2발·전투기(1200) 1발. 괴수(체력 3만~6만)에게는 한 발이 소총 한 발(26)의 46배 |
| 가격 | 4500 포인트(군 소총 1단계 800·5단계 6500 사이) |
| 지급 | 소총은 기본 지급 슬롯 하나를 선택으로 바꾸지만(`Equipment.SelectRifle`) 로켓 발사기는 **추가 슬롯**이다: 해금하고 스폰하거나 산 직후 슬롯 2에 들어온다. 민간인·괴수는 받지 못한다 |
| 외형(임시) | `Assets/Combat.Wpn_Rocket_T1` = 앞뒤로 누운 원통 발사관(`Shape = "Cylinder"`, 새 `Axis = "Z"`) + 손잡이(`Grip`) + 조준기(`Sight`) + `Muzzle` 부착점뿐. **외형 ID 칸** = `Data/Weapons.Info.Wpn_Rocket_T1.AssetId` — 실제 모델은 `models/Wpn_Rocket_T1.rbxm` 으로 바꾼다(외형만 바뀌고 규칙은 그대로) |
| 투사체 모양 | `Config.Projectile.Look.Others.Wpn_Rocket_T1 = { Ammo = "Rocket", Caliber = 90 }` — 무유도 로켓 모양과 연기 꼬리(D-382·D-383) |
| 상점·해금 | `Data/Unlocks/Military.Wpn_Rocket_T1`(Kind `Weapon`) → 상점 군 무기 탭(소총 탭)에 자동으로 보이고 상세 정보(`ItemDetail`: 사거리·1발 피해·탑재량·발사 방식)·해금 저장이 같은 데이터에서 읽힌다. 보유 중인 로켓 행에는 '장착' 버튼이 없다(소총만 장착, 로켓은 슬롯 키) |
| 키·모바일 | **새 키·버튼 없음**: 발사는 기존 발사 버튼, 무기 바꾸기는 기존 슬롯 키(2)·휠·모바일 무기 전환 버튼·슬롯 막대 |

시험: `rocket_config.spec`(정합·균형·외형·상점 21)·`rocket_server_sim.spec`(서버 17)·`client_rocket_sim.spec`(클라이언트 7)·`rocket_mutation.spec`(변이 15).

## 11. 공중 표적 유도탄 (D-400, 2026-11-21)

`VWpn_AirToAir_T1`(전투기 슬롯 3): `GuidedMissile` 군(**포물선**) — 표 §2 에 한 줄로 자동으로 들어 있다. 고정하지 못한 직접 발사는 이 군의 중력(`Projectile.Gravity` 8)이 걸려 약하게 처진다(고정 발사가 아닌 경우의 규칙이라 다른 미사일과 같다). **고정 발사는 표적을 쫓는다**: 서버가 `AirLockService.lockedTarget` 의 표적을 `HomingTarget` 으로 넘기고, 투사체는 `AirLock.TurnRate`(초당 110°) 한도로 표적 쪽으로 방향을 튼다(기존 `ProjectileService` 의 차량·괴수 유도 — 매 스텝 `Projectile.steer`, 스텝이 끝나면 `Projectile.droop`).

| 항목 | 값 |
|---|---|
| 발사 | 서버 `VehicleWeaponService.onFire` — 고정 표적이 있으면 유도 투사체(`HomingTurnRate`·`Lifetime 14`·`MaxRange 3600`·`ServerVisual`), 없으면 일반 직접 발사(`Lifetime 4`·`MaxRange 1400`). 클라이언트는 슬롯·방향·시각·번호만 보낸다(표적은 보낼 수 없다) |
| 탄속·피해(전부 임시값, `Config.VehicleWeapons.VWpn_AirToAir_T1`) | 탄속 360 studs/초(전투기 최고 220 보다 빠름) · 폭발 반경 12(전량 3.5·가장자리 25%) · 피해 1500 · 분당 30발 · 예비탄 없음 · 탑재 수량 = 기종별(`Data/EquipmentRoster.AirToAir`, 4 또는 6) |
| 표적 거리 | 고정 `Config.AirLock.Range` 2200 · 유지 `KeepRange` 2500 · 경로 길이 상한 `AirLock.PathRange` 3600 |
| 대공 관점의 균형 | 1발 피해 1500: 전투기(1200) 1발 · 초계기(1450) 1발 · 헬기(1500) 1발 · 폭격기(2000) 2발(`docs/BALANCE_TTK.md`) |
| 플레어 | 기존 `FlareService`(`Config.Flare.Effect.BreakChance`)가 이 유도를 확률로 끊는다(`getChasers`·`diverge`) |

시험: `airlock_service_sim.spec`(서버 34 — 발사 요청의 표적·선회·수명·경로 길이, 표적이 비켜도 맞힘 / 고정 못 하면 빗나감, 플레어 차단)·`airlock_server_mutation.spec`(변이 28)·`ballistics_rules.spec`(규칙표·무기 23개).

## 8. 시험·도구

| 파일 | 내용 |
|---|---|
| `tests/unit/projectile/ballistics_rules.spec` | 규칙 함수·규칙표 구조(모든 무기·장비 확장 ID 가 군을 가진다, 직선 = 중력 0, 포물선 ≥ 최소 중력, 낮은 호가 닿는다)·새 무기 한 줄 추가·변이 시험 |
| `tests/unit/projectile/ballistics_server_sim.spec` | 서버: 직선 낙하 없음·고각 반영·한계 경계·위조 방향·포물선 중력·같은 궤적·유도 미사일 호 |
| `tests/unit/projectile/ballistics_client_sim.spec` | 클라이언트: 직선 곧장·한계 경계·포물선 보정·서버와 같은 중력·방향 |
| `tests/unit/projectile/ballistics_doc.spec` | 이 문서의 §2 표가 데이터와 같다 |
| `tests/unit/combat/rocket_*.spec`·`client_rocket_sim.spec` | D-399 로켓 발사기(§10) |
| `tests/unit/projectile/missile_arc.spec`·`missile_arc_sim.spec` | D-398 호: 순수 함수(꼭대기·끝점·접선·변이)·서버(높이 15%·최소·최대·도달·시간·움직이는 표적·플레어·프로필 차량 그대로·함선) |
| `tests/unit/projectile/ballistics_mutation.spec` | 핵심 줄을 깨뜨린 사본을 위 시험이 잡는다 |
| `lune run tools/ballistics/printTable [--all \| --write]` | 표 출력 / 장비 확장 ID 까지 / 문서 갱신 |
