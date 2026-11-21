# 항공기 경고 (D-395, 2026-11-21)

조종석에 앉은 **본인에게만** 보이고 들리는 항공기 경고다. 경고는 **이미 게임에 있는 상태의 표시**일 뿐이다(새 규칙·피해·판정을 만들지 않았다). 없는 시스템의 경고는 만들지 않고 아래 '제외한 경고'에 이유를 적었다.

- 순수 규칙: `src/shared/Logic/AircraftWarning.luau` (Lune 시험) · 수치·소리 ID 칸: `src/shared/Config/AircraftWarning.luau` · 문구: `Config.Strings.AircraftWarning`
- 서버: `src/server/Services/AircraftWarningService.luau`(미사일 접근·락온 경고, 락온 원천은 `AirLockService`) · 클라이언트: `Controllers/AircraftWarningController.luau`·`Ui/AircraftWarningView.luau`
- 소리 파일 만들기: `lune run tools/sounds/generateWarnings` → `assets_raw/sounds/warnings/<경고 이름>.wav`

## 1. 조사 결과 (실제로 있는 시스템인가)

| 항목 | 있음/없음 | 근거 |
|---|---|---|
| 비행 모델 | 있음 | `Logic/AircraftDrive`(고정익 `FixedWing`·회전익 `Rotary`), 능력치 `Config.Aircraft.Stats`, 기종 `Data/Vehicles` 의 `FlightModel` |
| **실속** | **없음** | 공중 속도는 `MinFlightSpeed` 아래로 내려가지 않는다("공중에서는 이 아래로 안 내려가고 실속 없음" — `Config.Aircraft` 주석·`AircraftDrive` 머리말). `AircraftDrive.step` 의 출력·상태에 실속 값이 없다(시험이 600틱 감속해도 최저 속도에서 멈춤을 확인) |
| 지형 충돌 | 있음(서버 추정) | `Logic/AircraftCrash`(점검 틱 사이의 속도 급감으로 충돌을 추정해 `VehicleService.damage`), 고도 한계는 `Logic/AircraftCheck`. **조종사에게 미리 알려 주는 경고는 없었다** → 이번에 만들었다 |
| 지면 높이 | 있음 | 높이 지형(D-377): 서버 `MapService.getGroundYAt`(= `GroundY` + 높이 격자). **클라이언트는 높이 격자가 없다**(계획은 서버만 가진다) → 클라이언트가 읽을 수 있는 실제 값은 지형·구조물에 쏜 레이캐스트(기존 `AircraftDriveController.probeClearance` 도 같은 방식). 고도 `Altitude` 는 지형 높이가 아니라 고정 기준면 `GroundY` 대비라 풀업 판단에 못 쓴다 |
| 미사일 | 부분 | 서버 `ProjectileService` 에 **기체를 쫓는 유도탄을 세는 창구** `getChasers(targets)` 가 있다(3단계 D-394). **지금 게임에는 기체를 쫓는 유도 미사일이 없다**: `Guidance.Target` 을 정하는 곳은 `VehicleWeaponService.onFire` 의 `homingTarget` 하나이고 값은 `RadarService.getLockedTarget` = 레이더로 포착한 **괴수**뿐이다. 방공 포탑(`AntiAirService`)은 괴수만 쏘고 무유도 |
| **락온(기체가 표적으로 잠김)** | **있음(D-400)** | 이 문서를 처음 쓸 때(D-395)는 없었다. D-400 이 공중 표적 유도탄(`VWpn_AirToAir_T1`)과 서버 `AirLockService` 를 더해 "적 전투기가 이 기체를 고정했다"는 상태가 생겼다. 그 상태(`AirLockService.getLockersOf` — **고정 완료만** 센다)가 락온 경고의 원천이다. 레이더 락온(`RadarService`)은 여전히 괴수 접점만 잠근다 |
| 레이더 경고음 | 있음, **항공기와 무관** | `Config.Radar.RadarWarning`(`SoundId = ""`, 볼륨 0.35)·`RadarController` 의 `RadarWarning`: **괴수 진영**이 군 레이더에 잡혔을 때 "레이더에 포착됨"을 띄우고(소리 ID 가 있으면 반복 재생) 군인에게는 안 보인다. 항공기 경고와 듣는 사람·상황이 모두 다르다 → **중복이 아니라서 통합하지 않고 그대로 둔다**. 같은 규칙('소리 ID 칸이 비면 소리·Sound 인스턴스 없음')을 따랐다 |
| 기체 손상(내구도) | 있음 | 서버가 차량 Model 에 쓰는 Attribute `VehicleHealth`·`VehicleMaxHealth`(`VehicleService`, 피해는 `CombatService.applyDamage` → `VehicleDamage`) |
| 플레어 | 있음 | 3단계 D-394: 서버가 `FlareCount`·`FlareReadyAt` 을 차량 Model 에 쓴다(`FlareService`). 알약 `[C] 플레어 없음` 이 0 개 상태를 이미 보인다 |
| 기존 항공 경고 | 있음 | 항공 HUD 의 **고도 한계** 문구(`AircraftHudState` 의 `CeilingWarn`, 소리 없음). 이번 요청 목록에 없어 그대로 뒀다 |

## 2. 넣은 경고 (5가지 — 락온은 D-400 에서 더했다)

우선순위 `Order`는 작을수록 먼저(문구는 왼쪽부터, 소리는 이 순서로 하나만). 전부 `Config.AircraftWarning`(임시값). 문구는 빨간 글자.

| 경고 | 문구 | Order | 켜지는 조건 | 대상 | 소리 파일 · 반복 |
|---|---|---|---|---|---|
| 미사일 접근(발사·접근) | `미사일 접근!` | 1 | 기체(또는 탑승자)를 쫓는 유도탄이 `Missile.Radius`(2500 studs) 안에 1발 이상. 서버가 센다(`getChasers`). 마지막 알림 뒤 `ExpireSeconds`(2.5초) 안 | 모든 항공기(전투기·폭격기·초계기·헬기)의 운전석 | `MissileApproach.wav` · 0.7초마다 |
| **락온 경고**(D-400) | `락온 경고!` | 2 | 적 전투기가 공중 표적 유도탄으로 이 기체를 **고정 완료**했다(`AirLockService.getLockersOf` ≥ 1, 서버가 조종사에게만 `AircraftWarning.Lock` 으로 알림 — 수가 바뀌면 바로, 같은 상태는 `Lock.ResendSeconds`(1초)마다, 해제는 바로. 마지막 알림 뒤 `Lock.ExpireSeconds`(2.5초) 안) | 모든 항공기 운전석 | `LockOn.wav`(1400 Hz 1.0초) · **연속음**(`Looped = true`, 반복 간격 없음 — 끌 때까지 이어서 낸다) |
| 지형 접근(풀업) | `지형! 상승` | 3 | 지금 속도 벡터대로 `LookAheadSeconds`(4초, 최대 900 studs) 앞까지 0.5초 간격으로 읽은 **실제 지면 높이** 위 예상 여유가 `MinClearance`(15 studs) 미만이고, 지금 여유보다 `MinClosure`(8 studs) 이상 줄어들 때. 위험이 사라진 뒤 `HoldSeconds`(1초) 유지 | **고정익**(전투기·폭격기·초계기) 운전석 | `TerrainPullUp.wav` · 0.9초마다 |
| 기체 손상 | `기체 손상` | 4 | `VehicleHealth` 가 0 초과이고 `VehicleMaxHealth × 0.35` 이하 | 모든 항공기 운전석 | `HullDamage.wav` · 3초마다 |
| 플레어 소진 | `플레어 소진` | 5 | `FlareCount` 가 1 이상에서 0 이 되는 순간부터 `OnceSeconds`(4초) 동안(`Mode = "Once"`). `Sustained` 로 바꾸면 0 개인 동안 계속 | 플레어를 쓰는 **군** 전투기·폭격기 운전석 | `FlareEmpty.wav` · 한 번만 |

- **하드코딩 고도 없음**: 지형 경고는 기체 앞 지점마다 위에서 아래로 레이를 쏜다. 시작 높이 = `GroundY`(고도 기준면) + 비행 최고 고도(`Aircraft.Altitude.MaxHeight`) + `RayTopMargin`(60), 바닥 = `GroundY` + 비행 최저 고도(`MinHeight`). 레이가 못 맞춘 곳(스트리밍 밖·바다)은 그 바닥을 지면으로 본다(서버도 그 아래는 위반으로 멈춘다). 산·구릉·건물·나무의 윗면은 레이가 읽어 오므로 새 높이 지형이 그대로 반영된다. 예상 거리 상한 900 은 서버 `StreamingTargetRadius`(1024) 안이라야 지면이 클라이언트에 있기 때문이다(시험이 둘을 비교).
- **지형 경고를 하지 않는 경우(거짓 경고 방지)**: 헬기(제자리 정지·수직 착륙이 정상이고 비행 규칙이 땅에 박히지 않게 막는다) · 지상 활주(지금 바닥 여유 6 studs 이하) · 속도 30 studs/초 미만 · **G 키로 착륙장치를 직접 내린 착륙 접근**(Attribute `LandingGearDown = true`. 처음 소환 때의 기본 상태는 '값 없음'이라 해당하지 않는다) · 저공 수평 비행·이륙 직후 상승(지면에 다가가는 것이 아니다).
- **플레어 소진이 한 번(Once)인 이유**: 플레어 알약(`[C] 플레어 없음`)이 소진 상태 동안 그대로 보이므로, 경고를 상태 내내 띄우면 같은 정보를 두 번 보이고 HUD 도 계속 차지한다. 그래서 소진된 순간 4초만 빨간 문구와 소리를 내고 이후는 알약에 맡긴다. 이미 0 개인 기체에 앉았을 때는 띄우지 않는다. `Config.AircraftWarning.FlareEmpty.Mode = "Sustained"` 로 바꾸면 상태 내내 띄운다.

### 소리는 하나만(겹침 규칙)

여러 경고가 동시에 켜지면 **문구는 모두** 한 줄에 Order 순서로 보이고(`미사일 접근! · 지형! 상승 · 기체 손상 · 플레어 소진`), **소리는 하나만** 낸다: 켜진 경고 중 소리 ID 가 올바른 것 가운데 Order 가 가장 작은 경고. 소유 경고가 바뀌면 앞 소리를 멈추고 새 소리를 낸다. 소리 ID 가 비어 있는 경고는 소리 후보에서 빠진다(그 경고가 다른 경고의 소리를 막지 않는다).

## 3. 제외한 경고(지금 게임에 없는 시스템)

| 경고 | 제외 이유 |
|---|---|
| **실속** | 공중 최저 속도가 있어 실속이 일어나지 않는다. 실속 상태가 생기면(시험 `실속이 없다` 가 실패한다) 종류를 하나 더하면 된다 |
| 괴수 EMP·엔진 정지 | 요청 목록에 없고 새 경고 설계가 필요해 만들지 않았다(`KaijuEmpUntil` Attribute 는 있다 — 필요하면 요청) |

**지금 실전에서 켜지는 경고**: 지형 접근·기체 손상·플레어 소진, 그리고 D-400 이후 **락온 경고와 미사일 접근**(공중 표적 유도탄이 항공기를 쫓는 유도탄을 처음 만들었다 — 그 유도탄이 `getChasers` 에 잡히므로 발사 뒤에는 기존 미사일 접근 경고가 그대로 이어받는다).

## 4. 본인에게만 보이고 들린다

- 서버(D-400 추가): 락온 경고도 같은 방식이다 — `AircraftWarning.Lock`(서버 → 클라이언트, `{ Count, ServerTime }`)을 표적이 된 항공기의 **운전석 본인에게만** 보낸다. 쏘는 쪽(공중 표적 유도탄 조종사)에게는 가지 않는다. 고정 중(아직 완료 전)에는 알리지 않는다.
- 서버: `AircraftWarning.Missile`(서버 → 클라이언트)을 그 항공기 **운전석 본인에게만** `Net.fireClient` 로 보낸다(승객·다른 플레이어에게는 가지 않는다). 하차·사망·기체 파괴·퇴장이면 해제(Count 0)를 보낸다. 클라이언트 → 서버 리모트는 없다(클라이언트가 '경고 켜짐'을 알리는 구조가 없다).
- 클라이언트: 기체 손상·플레어 소진은 서버가 쓰는 차량 Attribute 를 **운전석에 앉은 본인만** 읽어 표시한다(Attribute 값 자체는 다른 클라이언트도 볼 수 있지만 문구·소리는 본인만 만든다). 지형 접근은 클라이언트 로컬 계산이다 — **표시 전용이라 서버 검증이 필요 없다**: 틀려도 문구·소리만 틀릴 뿐 판정·피해·포인트가 이 값에 기대지 않는다(충돌 피해는 서버 `AircraftCrash` 가 따로 추정한다).
- 승객석·걷는 중·지상 차량·괴수 진영에서는 화면도 소리도 없다.

## 5. 소리 파일 만들기와 Roblox 에 올리기 (사람이 할 일)

1. 파일은 이미 만들어져 있다: `assets_raw/sounds/warnings/` 의 `MissileApproach.wav`·`LockOn.wav`·`TerrainPullUp.wav`·`HullDamage.wav`·`FlareEmpty.wav`. 단순한 사인파·사각파 비프이고 사람 목소리는 없다(22050 Hz 16-bit 모노, 0.4~0.8초). 다시 만들려면 `lune run tools/sounds/generateWarnings`(같은 입력은 항상 같은 파일, `--check` 는 저장소 파일과 같은지만 본다). 음의 높이·박자를 바꾸려면 `tools/sounds/lib/WarningTones.luau` 의 `Tones` 표를 고친다.
2. **업로드는 하지 않았다**(Roblox 계정·권한이 필요하다). Roblox 의 Creator Hub(또는 Studio 의 Asset Manager)에서 오디오로 올리면 화면에 안내되는 절차(검토·비용·한도)를 따르게 된다 — 이 부분은 이 저장소에서 확인한 사실이 아니라서 "화면에 안내되는 대로" 진행한다.
3. 올린 뒤 받은 **숫자 ID**(또는 `rbxassetid://숫자`)를 `src/shared/Config/AircraftWarning.luau` 의 해당 경고 `SoundId` 칸에 붙여 넣는다. 예: `Kinds.MissileApproach.SoundId = "123456789"`. 소리 크기는 같은 칸 옆의 `Volume`(0~1), 반복 간격은 `RepeatSeconds`.
4. **`SoundId` 가 비어 있으면**(지금 상태) 그 경고는 **문구만** 나온다: Sound 인스턴스를 만들지 않고 오류·경고 로그도 없다(시험이 고정). 올바르지 않은 값(임의 주소·글자)도 소리 없음으로 본다.

## 6. 화면(HUD)

- 빨간 글자 한 줄 `AircraftWarningText`(ScreenGui `AircraftWarningHud`). 켜진 경고가 없으면 숨는다. 글자는 줄 폭(270 px)에 맞게 줄어든다(최대 18·최소 9 — 다섯 경고가 한꺼번에 켜졌을 때 가장 작다).
- 자리는 `HudLayout` 묶음 `AircraftWarning`(장면 `MilitaryAircraft`·`MilitaryHelicopter`)의 빈자리 탐색이 정한다. 5개 화면(PC 1280x720 · 터치 360x640·667x375·640x300·844x390)에서 겹침 0 이다. **여러 줄로 쌓지 않고 한 줄**로 한 이유: 가장 좁은 터치 640x300 의 빈자리가 위쪽 가운데 한 줄뿐이었고, 폭 300 이상은 667x375 에서 겹쳤다(그래서 270).
- 키·모바일 버튼은 없다(입력이 없는 글자·소리). TouchActions 행도 필요 없다.

## 7. 시험

`tests/unit/aircraft/aircraft_warning.spec`(순수·설정), `aircraftwarning_service_sim.spec`(서버), `client_aircraft_warning_sim.spec`(클라이언트), `tests/unit/tools/warning_sounds.spec`(소리 생성기), `hud_scenes.spec`(5개 화면 겹침 0). Studio 가 필요한 확인은 `PROGRESS.md` 의 사용자 직접 확인 목록 맨 위에 있다.
