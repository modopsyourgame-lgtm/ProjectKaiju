# 상점 상세 정보 (D-396, 2026-11-21)

상점·차량 소환·민간 차고·괴수 선택 화면에서 항목을 누르면 **체력 · 최대 이동 속도(km/h) · 무장별 정보 · 실제로 가진 기능**을 보여 준다. 표시 전용이다 — 구매·해금·소환 규칙(서버 판정)과 게임 수치는 바꾸지 않았다.
모든 값은 장비·괴수 데이터와 Config 에서 **자동으로** 읽고, 손으로 적은 숫자·설명은 없다(시험이 소스를 읽어 확인한다). 단위는 1 stud = 0.28 m (`Config.Game.MetersPerStud`, 이미 있던 한 곳을 그대로 쓴다).

## 1. 사용법
- 상점·차량 소환·차고(차고 탭의 차량·부품 줄, 개조 탭의 개조 줄)·괴수 선택에서 **줄의 글자 칸을 누른다**(줄 오른쪽 위/아래에 작게 `상세 ▸` 안내가 있다). 괴수 선택은 카드를 누르면 선택(강조)과 상세가 같이 된다.
- 상세 페이지가 **목록 칸을 같은 자리·같은 크기로 대신 차지한다**(창 제목·포인트·탭·닫기·확인 버튼은 그대로이고 밀리지 않는다). 위 줄: `← 목록` · 항목 이름 · 구매/소환/설치 같은 **행동 버튼**(목록 줄의 같은 버튼을 그대로 비춘다. 글자·눌러도 되는지·누르면 하는 일이 같다). 그 아래는 스크롤 영역이다(PC 휠·모바일 손가락).
- `← 목록`·탭 전환·창 닫기를 하면 상세가 닫히고 목록이 돌아온다(목록 스크롤 위치는 그대로). 포인트가 모자라거나 잠긴 항목도 상세는 볼 수 있다(사기 전에 보는 것이 목적이다).
- **새 키·모바일 버튼은 없다**(항목 선택 = 터치·클릭).

## 2. 소환·해금·구매 화면 조사
`src/client/Ui` 의 모든 화면(View)을 훑어서 상품·항목 목록을 보여 주는 화면만 골랐다. 군인이 차량 소환 버튼·V 키를 누르면 `ShopController.openVehicles()` 가 상점 창의 '전차' 탭을 대신 열기 때문에, 실제 플레이에서는 **상점이 군 소환 화면** 역할을 하고 소환 창(2번)은 상점이 없을 때의 대체 화면이다. 둘 다 같은 상세 패널을 쓴다.

| # | 화면(View) | 종류 | 항목 종류 | 상세 패널 |
|---|---|---|---|---|
| 1 | `ShopView` 상점(군 장비 탭 12개·민간 탭·괴수) | 구매·해금·소환 | 차량·항공기·함선(`Eq_*`, 기본형 `Mil_*`)·보병 무기(군 소총 15 + 군 로켓 발사기 1(D-399) + 민간 4)·망원경·민간 차량·개조 부품·괴수 14종 | **적용** (줄의 정보 칸) |
| 2 | `VehicleSummonView` 차량 소환 창 | 소환 | 군 차량·항공기·함선 전부(`Data/Vehicles` 목록) | **적용** (줄 전체) |
| 3 | `FarmGarageView` 차고 탭 | 소환(꺼내기) | 민간 차량 + 개조 부품 줄 | **적용** (차량 줄·부품 줄) |
| 4 | `FarmGarageView` 개조 탭 | 설치(개조) | 개조 부품 5종 | **적용** (개조 줄, 상세 페이지 따로) |
| 5 | `MonsterSelectView` 괴수 선택 | 소환(출격 선택) | 괴수 14종 | **적용** (카드) |
| 6 | `SpawnChoiceView` 스폰 위치 선택 | 부활 위치 고르기 | 기지·아군 항모 갑판(월드에 떠 있는 항모 1척 = 플레이어 항모) | 적용 안 함 — 소환·해금·구매 상품이 아니라 **위치**이다. 항모 항목의 사양은 상점의 `Mil_Carrier_T1` 상세에 있다 |
| 7 | `BuildMenuView` 건설 메뉴 | 건설 | 벽·압력판·트립와이어(포인트 없이 한도 안에서 설치) | 적용 안 함 — 구매·해금·소환이 아니고 요청한 항목 종류(차량·항공기·함선·무기·괴수)가 아니다 |
| - | 진영 선택·클랜·무전·품질 설정·포인트 HUD·각 HUD | 상품이 아님 | - | 해당 없음 |

HUD 겹침 감사: 상점 계열은 막 위에 뜨는 모달이라 겹침 대상이 아니고 화면 안 점검(`hud_modals`)만 받는다. 상세 페이지는 **기존 패널 안 같은 칸**이라 패널 경계가 변하지 않아 감사 결과가 그대로다(전체 게이트 통과).

## 3. 값의 출처 (판정과 같은 함수·필드)
`Logic/ItemDetail`(순수)이 아래 함수를 **주입받아**(`require` 없음) 서버가 같은 값을 읽는 그 함수로 읽는다. `Config` 한 값을 바꾸면 화면과 판정이 같이 바뀐다(시험이 변이 방식으로 확인).

| 보이는 값 | 읽는 곳 (판정 쪽 함수/필드) |
|---|---|
| 체력(차량) | `VehicleRules.maxHealth(Config.Vehicle, id)` = `Config.Vehicle.Stats[id].MaxHealth` (장비는 `Equipment.extendConfig` 가 만든 확장 표) |
| 최대 속도(지상) | `VehicleDrive.topSpeed(Drive)` (`Config.Vehicle.Stats[id].Drive.MaxSpeed`) |
| 최대 속도(함선) | `ShipDrive.maxSpeed(Config.Ship.Stats[id])` |
| 최대 속도(항공) | 고정익 `AircraftDrive.maxSpeed3D`, 헬기 수평 최고 속도 `Config.Aircraft.Stats[id].MaxSpeed` |
| 최소 비행 속도 | `Config.Aircraft.Stats[id].MinFlightSpeed` (고정익만. 헬기·지상·함선은 줄을 숨긴다) |
| 무장 목록·좌석 번호 | `VehicleWeapon.weaponsOfMounted(Data/Vehicles, id)` (서버가 슬롯을 만드는 같은 목록) |
| 무장 최대 사거리 / 1발 피해 | `VehicleWeapon.projectileSpec(Config.VehicleWeapons[무기])` 의 `MaxRange` / `Explosion.Damage` (서버가 투사체를 만드는 같은 함수) |
| 탑재량 | `WeaponRules.newSlot` 의 탄창 + 예비 탄(서버가 슬롯을 채우는 같은 함수) |
| 좌석 이름 | `VehicleWeapon.checkOperator`(서버 판정)가 쏠 수 있다고 한 좌석 = `Config.Strings.Vehicle.RoleDriver`/`RolePassenger` (지금은 `Config.Projectile.Vehicle.DriverOnly = true` 라 운전석만) |
| 휴대 무기 사거리 / 피해 / 탑재량 | `Ballistics.effectiveRange(무기, Config.Combat)`(무기 `Range` 와 `Combat.MaxRange` 중 작은 쪽) / `Config.Weapons[id].Damage`(×`Pellets`) / `WeaponRules.newSlot` |
| 괴수 체력·속도·근접 공격 | `MonsterStats.compute`(계열×단계×서식지×환경 배율, 업그레이드 0) + `Habitat.environment`·`environmentMultiplier` + `Flight.groundWalkSpeed`·`Flight.limits` + `Wading.speedFactor`(서버 `MonsterService` 가 쓰는 함수 그대로) |
| 개조 효과 | `ModRules.effects(Config.Mod, Data/Mods, 부품)` |

속도 환산(D-383): **게임 속도(studs/초) ÷ 종류별 비율(`Config.Speed.Classes`)** → km/h. 실제 최고 속도 칸(`SpeedKmh`)이 있는 기종은 실제 값 그대로(라벨 "최대 이동 속도"), 칸이 비어 있는 기종은 환산 값이라 라벨에 "(환산)"이 붙는다. 괴수는 궤도 차량 비율로 되돌려 "(전차 환산)" 으로 보여 전차와 비교할 수 있다. 사거리 환산은 그대로 studs × `Config.Game.MetersPerStud`(0.28) → m. 소수 자리·천 단위 쉼표는 `Config.ItemDetail.Format`. 화면 글자는 `Config.Strings.ItemDetail`. 자세한 규칙·목록: `docs/SPEEDS.md`.

괴수 속도(데이터로 실제 이동하는 서식만): **지상** = 걷기(바다형은 육지에서의 값), **물** = 바다형의 물 속도(`Environment.Sea.Water.WalkSpeed` 배율)와 육지형이 강·호수를 걸어 건널 때의 속도(`Wading.RiverSpeed` 배율), **공중** = `Data/Habitats.CanFly` 이고 `Config.Monster.Flight.Enabled` 인 괴수의 비행 수평 속도(`Flight.limits.Horizontal`). 체력은 바다형만 물·육지 두 줄이다.

## 4. 기능 목록 (데이터 술어 표 `ItemDetail.Features`)
`기능 ID → 데이터를 보고 참/거짓을 정하는 함수 + 문구(Config.Strings.ItemDetail.Features)` 표 한 곳. 해당 없으면 줄이 없다. 항목별로 손으로 적은 기능은 없다.

| 기능 | 대상 | 판정 술어(원천) | 문구 |
|---|---|---|---|
| 승객석 | 차량 | 서버 좌석 규칙(운전석 1번, 이후 승객석 중 `Config.Vehicle.Stats.SeatCapacity` 이내) | 승객석: N석 |
| 플레어 | 차량 | `Flare.countFor(Config.Flare, id, EquipmentBase)` (D-394) | 플레어: N발 |
| 레이더 | 차량 | `Data/Vehicles.Info[id].Radar` + `Config.Radar.Radius[종류]` × `Config.Equipment.RadarRange[단계]` (서버 `RadarService` 와 같은 식) | 레이더: 탐지 반경 N m |
| 항모 갑판 소환 / 갑판 스폰 지점 | 차량 | `Info.Deck`(패드·부활 지점 목록) | 항공기 소환 패드 N곳 / 스폰 지점 N곳 |
| 아군 함선 수리 | 차량 | `Info.Deck ~= nil`(서버: 항모만 수리 틱) + `Config.Carrier.Repair` | 반경 N m · N초마다 최대 체력의 N% |
| 포신 방향 표시 | 차량 | `GunReticle.supports(Config.GunReticle, id, EquipmentBase)` (D-393, 전차·자주포) | 있음 (자유 시점 포함) |
| 좌표 사격 | 무장별 | `Config.VehicleWeapons[무기].Targeting`(서버: 좌표 사격 요청은 `Targeting` 이 있어야 받고 목표는 `Targeting.Range` 안) | 무기 이름 · 최대 N m |
| 유도 미사일 락온 | 무장별 | `Targeting.TurnRate`(서버: 레이더 락온 `Radar` 사격은 `TurnRate` 가 있는 무기만, 목표 = `RadarService` 가 잠근 괴수) | 무기 이름 |
| 비행 | 괴수 | `Data/Habitats.CanFly` + `Config.Monster.Flight.Enabled` | 비행·착륙 전환 |
| 수생 | 괴수 | `Habitats.WaterDependent` + `Config.Monster.Environment[서식지].DrainInterval/DrainFraction` | 육지에서 N초마다 최대 체력의 N% 감소 |
| 특수 능력 | 괴수 | `Data/KaijuDesign[id].Ability` + `Config.KaijuAbilities[능력].Cooldown` | 능력 이름 · 재사용 N초 |
| 발사 방식 | 휴대 무기 | `Config.Weapons[id].FireMode` | 자동 연사 / 단발 |
| 확대 조준 / 좌표 공유 | 망원경 | `Config.Radar.Binoculars.MaxZoom` / `.SendKey` | 최대 N배 / XYZ 좌표 확인·클랜 공유 |
| 위장막 / 무기 거치 | 개조 | `ModRules.effects(...).Camo` / `Data/Mods.Info[id].Effect = "WeaponMount"` + `Config.Mod.WeaponMount.Allowed` | 있음 / 거치 가능한 무기 이름 |
| (효과 줄) 체력·속도·감지 거리 | 개조 | `ModRules.effects` 의 `HealthScale`·`SpeedScale`·`DetectionScale` | +50% · +25% · -40% |

**제외한 기능(데이터에 없거나 근거가 약해서 만들지 않았다)**
- **핵**: 게임 데이터·코드 어디에도 없다.
- **직사/곡사 전환**: 1단계 보류로 그런 기능·필드가 없다(자주포의 `Targeting.HighArc`/`StraightRange` 는 고정된 탄도 성질이라 '전환'이 아니다. 표기하지 않았다).
- **수리(일반)**: 수리하는 장비는 항모뿐이고 그것만 넣었다. 수리 차량·정비 기능은 데이터에 없다.
- **항공기 경고(D-395)**: 모든 항공기가 똑같이 가지는 조종사 보조 표시이고 '미사일 접근'은 지금 게임에서 일어나지 않아 항목마다 다른 기능이 아니다 → 넣지 않았다. (전차·자주포 포신 방향 표시(D-393)는 대상 차량만 다르고 실제 있는 기능이라 넣었다.)
- **대형(Oversized) 기체의 갑판 소환 불가**: 기능이 아니라 제한이라 넣지 않았다.
- **괴수 업그레이드 효과·감지 범위·재생**: 이번 요청 항목(체력·속도·무장·기능)이 아니라서 넣지 않았다.

## 5. 구조
- `src/shared/Config/ItemDetail.luau` 표기·단위·화면 크기(전부 임시값/고정값). 문구 `Config/Strings.ItemDetail`.
- `src/shared/Logic/ItemDetail.luau` 순수 규칙: `build(env, kind, id) → Detail{ Lines = {Section, Key, Label, Value, Number, Raw, Unit, Source, Derived, Group, WeaponId} }`, `toText`, `kmh`, `meters`, 기능 표. `Source` 는 원본 필드 경로(`Config.Vehicle.Stats.<ID>.MaxHealth`), `Derived` 는 규칙 함수로 계산한 값이라는 뜻이다.
- `src/shared/ItemDetailSource.luau` Roblox 집계: 실제 `Config`·`EquipmentData`·섹션 데이터·규칙 함수를 모아 env 로 만든다(모든 화면이 이 한 곳). 상세를 만들다 오류가 나도 화면은 `이 항목의 상세 정보가 없습니다` 와 경고 로그만 내고 목록·구매·소환은 그대로다.
- `src/client/Ui/ItemDetailView.luau` 공용 패널. 4개 화면(5개 목록 칸)이 같은 컴포넌트를 쓴다(시험이 구조 동일성을 확인).
- `tools/shop/printDetails.luau` 상세를 글자로 출력(`lune run tools/shop/printDetails <ID> | --all [--sources]`).

## 6. 시험
`tests/unit/shop/`
- `itemdetail.spec`(83): 단위 환산(0.28·km/h, 계수를 바꾸면 모든 항목이 같은 비율로) · **같은 출처**(Config 한 값을 바꾸면 화면 줄의 원본 값과 판정 함수 값이 같이 바뀐다 — 체력·지상/함선/항공 속도·최소 비행 속도·무장 사거리/피해/탑재량/좌석·휴대 무기·괴수·플레어·레이더·항모 수리·개조·망원경) · 소스에 숫자 상수 없음(0·1 뿐)·순수성 · **전수**(142개 항목: 카탈로그 상품 전부·차량 레지스트리 전부·개조 — 하드코딩 목록 없이 실제 목록, 오류 없음·구조 규칙·출처 필드 해석·무장 4줄 완비·최소 비행 속도는 고정익만·괴수 서식별 속도) · 숨김 규칙 · 기능 술어(있는 항목/없는 항목) · 설정·문구 구조.
- `itemdetail_source.spec`(12): 실제 연결(`ItemDetailSource`)과 시험 환경이 같은 조각을 채우는지, 서버가 같은 함수를 실제로 부르는지, 4개 화면이 공용 패널을 쓰는지.
- `itemdetail_mutation.spec`(17): 변이 15가지(환산 계수·숨김 규칙 삭제·출처 필드 교체·기능 술어 교체 …)를 모두 잡는다.
- `client_itemdetail_sim.spec`(29): 항목 선택 → 패널 갱신, ← 목록·탭 전환·창 닫기, 스크롤 영역, 행동 버튼 = 목록 버튼, 5개 목록 칸이 같은 구조, 칸 크기 추종, 터치 대상 44px, 오류가 나도 선택·구매 그대로.

## 7. 예시 (실제 상세 모듈 출력 그대로 — `lune run tools/shop/printDetails Eq_Tank_05 Eq_Fighter_09 Bio_Sea_T1`)
```
Tiger I (Eq_Tank_05)
[기본]
  체력: 2,520
[이동 속도]
  최대 이동 속도(환산): 47.6 km/h
[무장]
  전차 포
    최대 사거리: 252 m
    1발 피해: 2,016
    탑재량: 42발 (탄창 6 + 예비 36)
    좌석: 운전석
[기능]
  승객석: 1석
  포신 방향 표시: 있음 (자유 시점 포함)

F-86 Sabre (Eq_Fighter_09)
[기본]
  체력: 1,200
[이동 속도]
  최대 이동 속도(환산): 1,804 km/h
  최소 비행 속도(환산): 574 km/h
[무장]
  기관포
    최대 사거리: 179 m
    1발 피해: 90
    탑재량: 600발 (탄창 150 + 예비 450)
    좌석: 운전석
  공대지 미사일
    최대 사거리: 364 m
    1발 피해: 2,000
    탑재량: 16발 (탄창 4 + 예비 12)
    좌석: 운전석
[기능]
  플레어: 10발
  좌표 사격: 공대지 미사일 · 최대 952 m
  유도 미사일 락온: 공대지 미사일

레비아 (Bio_Sea_T1)
[기본]
  체력 (물): 84,000
  체력 (육지): 60,000
[이동 속도]
  지상 속도(전차 환산): 51.4 km/h
  물 속도(전차 환산): 77.1 km/h
[무장]
  근접 공격
    최대 사거리: 10 m
    1회 피해: 90
[기능]
  수생: 육지에서 2초마다 최대 체력의 1.5% 감소
  특수 능력: 잠수와 촉수 감기 · 재사용 24초
```

## 8. 읽을 때 알아 둘 점(데이터 그대로라서 보이는 것)
- **최대 사거리는 직접 사격 값(`Projectile.MaxRange`, 탄이 날아가는 경로 길이 상한)**이다. 유도·좌표 사격이 가능한 무기는 목표 거리 한도(`Targeting.Range`)가 훨씬 길다(공대지 미사일 최대 사거리 364 m, 좌표 사격 952 m). 그래서 좌표 사격은 기능 줄에 따로 거리를 적었다. 곡사포·함포처럼 포물선으로 나가는 무기의 최대 사거리는 수평 거리가 아니라 **경로 길이**이다(자주포 518 m ≥ 좌표 사격 한도 336 m).
- 괴수 체력·속도는 **업그레이드 0 기준**이다(상점 업그레이드 3종은 별도 줄에서 올린다).
- 항공기 최대 속도는 서버가 쓰는 수평 최고 속도다(헬기는 수직 속도가 따로 있다).
