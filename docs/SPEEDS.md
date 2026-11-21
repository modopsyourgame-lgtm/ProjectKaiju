# 실제 속도와 종류별 속도 비율 (D-383, 2026-11-21)

기종마다 **실제 최고 속도(km/h)** 를 장비 데이터에 적으면, 게임 속도는 `실제 속도 × 종류별 비율` 로 정해진다. 같은 종류 안에서는 실제 속도의 순서와 비율이 그대로 유지된다(선형).

## 1. 어디에 무엇이 있나

| 무엇 | 어디 |
|---|---|
| 실제 최고 속도 칸 | `src/shared/Data/EquipmentRoster.luau` 항목의 선택 필드 `SpeedKmh = 숫자`(km/h). **지금은 모든 항목이 비어 있다** |
| 종류별 비율·종류 분류·괴수 환산 종류 | `src/shared/Config/Speed.luau` (전부 임시값) |
| 순수 환산 규칙 | `src/shared/Logic/Speed.luau` (`toGame`·`toKmh`·`multiplier`·`crossingSeconds`) |
| 게임 속도에 반영 | `Logic/Equipment.extendConfig` — 값이 있으면 (km/h × 비율) ÷ 기본 기체 최고 속도 가 속도 배율이 되고, 없으면 예전처럼 기본 기체 × 단계 배율(`Config.Equipment.Speed`·`ShipSpeed`) |
| 상점 상세 표시 | `Logic/ItemDetail` — 속도 줄은 게임 속도를 종류 비율로 되돌린 km/h. 값이 있는 기종은 실제 값 그대로, 없는 기종과 괴수는 라벨에 `(환산)` / `(전차 환산)` |
| 이 문서의 표 | `lune run tools/speed/report --write` (아래 표시 사이를 데이터로 다시 쓴다. 시험이 문서와 데이터가 같은지 비교한다) |

## 2. 규칙

- **게임 속도(studs/초) = 실제 속도(km/h) × `Config.Speed.Classes[종류].Ratio`.** 종류: 제트기(Jet)·프로펠러기(Prop)·헬기(Helicopter)·궤도 차량(Tracked)·바퀴 차량(Wheeled)·함선(Ship). 종류는 기종의 모양(궤도·바퀴·프로펠러)이고 속도 값이 아니다: `ClassOverrides[ID]` → `BaseClass[ID]` → `GroupClass[묶음]` 순으로 정한다. 반궤도(Sd.Kfz. 251)처럼 애매한 것은 `Config.Speed` 주석에 이유를 적었다.
- **값을 지어내지 않았다.** 저장소 문서(`docs/EQUIPMENT_ROSTER.md` 등)에는 길이·폭 같은 제원만 있고 실제 최고 속도는 어디에도 없다. 그래서 `SpeedKmh` 칸을 만들기만 하고 모두 비워 두었다(아래 목록). 값을 적으면 그 기종만 새 규칙을 따른다.
- **최고 속도에 묶인 값은 같이 맞춰진다**: 최소 비행 속도(`MinFlightSpeed`)·이륙 속도·가속·감속·상승·하강 속도는 `Logic/Equipment` 의 `speedFields` 가 최고 속도와 같은 배율로 함께 바꾼다(시험이 확인). 이착륙 거리·실속 기준은 이 속도들에서 나오므로 같은 배율로 따라간다. 폭격기 기울임 45°·수평 복귀 3초는 각도·시간 규칙이라 속도와 무관하고, 속도를 바꾼 폭격기에서도 지켜짐을 Lune 시험으로 확인했다(`tests/unit/speed/speed_bomber.spec`). Studio 비행 물리 재측정은 사용자 확인 목록에 있다.
- **비율의 첫 값**은 지금 게임 속도와 비슷하게 맞췄다: 지금 기본 기체 속도 ÷ 대표 실제 속도(어림값, 장비 데이터가 아니다) — 제트기 220 ÷ 2200 = 0.10, 프로펠러기 163 ÷ 700 = 0.23, 헬기 95 ÷ 300 = 0.32, 궤도 45 ÷ 65 = 0.70, 바퀴 63 ÷ 90 = 0.70, 함선 45 ÷ 56 = 0.80.
- **괴수**는 실제 속도가 없다. 괴수의 게임 속도를 궤도 차량 비율로 되돌려(÷ 0.70) 전차와 같은 환산 km/h 로 비교한다(`Config.Speed.MonsterClass`). 괴수 능력치·걷기 속도 규칙은 바꾸지 않았다.
- 맵은 한 변 15000 studs(D-382)다. 가로지르는 시간 = 15000 ÷ 게임 속도.

<!-- SPEED-REPORT:BEGIN -->
### 종류별 비율과 맵 가로지르는 시간 (대표 속도 기준)

게임 속도(studs/초) = 실제 속도(km/h) × 비율. 대표 속도는 비율 첫 값을 지금 게임 속도와 비슷하게 맞출 때 쓴 **어림값**이며 장비 데이터가 아니다. 맵 한 변 15000 studs(이전 10000)를 가로지르는 시간.

| 종류 | 비율 | 대표 실제 속도(km/h) | 대표 게임 속도(studs/초) | 가로지르기 10000 | 가로지르기 15000 |
|---|---:|---:|---:|---:|---:|
| Jet | 0.10 | 2200 | 220.0 | 45초 (0분 45초) | 68초 (1분 08초) |
| Prop | 0.23 | 700 | 161.0 | 62초 (1분 02초) | 93초 (1분 33초) |
| Helicopter | 0.32 | 300 | 96.0 | 104초 (1분 44초) | 156초 (2분 36초) |
| Tracked | 0.70 | 65 | 45.5 | 220초 (3분 40초) | 330초 (5분 30초) |
| Wheeled | 0.70 | 90 | 63.0 | 159초 (2분 39초) | 238초 (3분 58초) |
| Ship | 0.80 | 56 | 44.8 | 223초 (3분 43초) | 335초 (5분 35초) |

### 지금 게임 속도 범위 (실제 속도 칸이 비어 있어 기본 기체 × 단계 배율을 쓴다)

| 종류 | 기종 수 | 게임 속도(studs/초) 최소~최대 | 환산 km/h 최소~최대 | 가로지르기 15000 가장 빠름~가장 느림 |
|---|---:|---:|---:|---:|
| Jet | 17 | 127.1 ~ 220.0 | 1271 ~ 2200 | 68초 (1분 08초) ~ 118초 (1분 58초) |
| Prop | 10 | 102.3 ~ 162.8 | 445 ~ 708 | 92초 (1분 32초) ~ 147초 (2분 27초) |
| Helicopter | 9 | 62.7 ~ 89.3 | 196 ~ 279 | 168초 (2분 48초) ~ 239초 (3분 59초) |
| Tracked | 28 | 25.7 ~ 59.2 | 37 ~ 85 | 253초 (4분 13초) ~ 583초 (9분 43초) |
| Wheeled | 17 | 33.0 ~ 55.4 | 47 ~ 79 | 271초 (4분 31초) ~ 455초 (7분 35초) |
| Ship | 8 | 30.3 ~ 50.1 | 38 ~ 63 | 299초 (4분 59초) ~ 496초 (8분 16초) |

### 실제 최고 속도가 비어 있는 기종 (89 / 89)


**장갑차 (Apc)**
- `Eq_Apc_02` Sd.Kfz. 251 — 종류 Tracked, 지금 게임 속도 41.6 studs/초 (환산 59 km/h)
- `Eq_Apc_03` BTR-152 — 종류 Wheeled, 지금 게임 속도 41.6 studs/초 (환산 59 km/h)
- `Eq_Apc_04` M113 — 종류 Tracked, 지금 게임 속도 46.6 studs/초 (환산 67 km/h)
- `Eq_Apc_05` BTR-60 — 종류 Wheeled, 지금 게임 속도 46.6 studs/초 (환산 67 km/h)
- `Eq_Apc_06` MT-LB — 종류 Tracked, 지금 게임 속도 46.6 studs/초 (환산 67 km/h)
- `Eq_Apc_07` BTR-70 — 종류 Wheeled, 지금 게임 속도 51.7 studs/초 (환산 74 km/h)
- `Eq_Apc_08` BMP-1 — 종류 Tracked, 지금 게임 속도 51.7 studs/초 (환산 74 km/h)
- `Eq_Apc_09` BTR-80 — 종류 Wheeled, 지금 게임 속도 51.7 studs/초 (환산 74 km/h)
- `Eq_Apc_10` BMP-2 — 종류 Tracked, 지금 게임 속도 51.7 studs/초 (환산 74 km/h)
- `Eq_Apc_11` LAV-25 — 종류 Wheeled, 지금 게임 속도 55.4 studs/초 (환산 79 km/h)
- `Eq_Apc_12` Stryker — 종류 Wheeled, 지금 게임 속도 55.4 studs/초 (환산 79 km/h)
- `Eq_Apc_13` BMP-3 — 종류 Tracked, 지금 게임 속도 59.2 studs/초 (환산 85 km/h)
- `Eq_Apc_14` CV9030 — 종류 Tracked, 지금 게임 속도 59.2 studs/초 (환산 85 km/h)
- `Eq_Apc_15` Puma — 종류 Tracked, 지금 게임 속도 59.2 studs/초 (환산 85 km/h)

**전차 (Tank)**
- `Eq_Tank_01` Renault FT — 종류 Tracked, 지금 게임 속도 29.7 studs/초 (환산 42 km/h)
- `Eq_Tank_02` Panzer II — 종류 Tracked, 지금 게임 속도 33.3 studs/초 (환산 48 km/h)
- `Eq_Tank_04` T-34-85 — 종류 Tracked, 지금 게임 속도 33.3 studs/초 (환산 48 km/h)
- `Eq_Tank_05` Tiger I — 종류 Tracked, 지금 게임 속도 33.3 studs/초 (환산 48 km/h)
- `Eq_Tank_06` Centurion — 종류 Tracked, 지금 게임 속도 36.9 studs/초 (환산 53 km/h)
- `Eq_Tank_07` T-55 — 종류 Tracked, 지금 게임 속도 36.9 studs/초 (환산 53 km/h)
- `Eq_Tank_08` Leopard 1 — 종류 Tracked, 지금 게임 속도 36.9 studs/초 (환산 53 km/h)
- `Eq_Tank_09` T-72 — 종류 Tracked, 지금 게임 속도 39.6 studs/초 (환산 57 km/h)
- `Eq_Tank_10` T-80U — 종류 Tracked, 지금 게임 속도 39.6 studs/초 (환산 57 km/h)
- `Eq_Tank_11` M1A2 Abrams — 종류 Tracked, 지금 게임 속도 39.6 studs/초 (환산 57 km/h)
- `Eq_Tank_12` Challenger 2 — 종류 Tracked, 지금 게임 속도 39.6 studs/초 (환산 57 km/h)
- `Eq_Tank_14` Leopard 2A7 — 종류 Tracked, 지금 게임 속도 42.3 studs/초 (환산 60 km/h)

**자주포 (Artillery)**
- `Eq_Artillery_01` Grille Ausf. M — 종류 Tracked, 지금 게임 속도 25.7 studs/초 (환산 37 km/h)
- `Eq_Artillery_02` M7 Priest — 종류 Tracked, 지금 게임 속도 25.7 studs/초 (환산 37 km/h)
- `Eq_Artillery_04` ISU-152 — 종류 Tracked, 지금 게임 속도 25.7 studs/초 (환산 37 km/h)
- `Eq_Artillery_06` 2S1 Gvozdika — 종류 Tracked, 지금 게임 속도 28.9 studs/초 (환산 41 km/h)
- `Eq_Artillery_09` 2S7 Pion — 종류 Tracked, 지금 게임 속도 32.0 studs/초 (환산 46 km/h)
- `Eq_Artillery_10` 2S9 Nona — 종류 Tracked, 지금 게임 속도 32.0 studs/초 (환산 46 km/h)
- `Eq_Artillery_11` G6 Rhino — 종류 Wheeled, 지금 게임 속도 34.3 studs/초 (환산 49 km/h)
- `Eq_Artillery_12` 2S19 Msta-S — 종류 Tracked, 지금 게임 속도 34.3 studs/초 (환산 49 km/h)
- `Eq_Artillery_15` K9 Thunder — 종류 Tracked, 지금 게임 속도 36.7 studs/초 (환산 52 km/h)

**헬리콥터 (Helicopter)**
- `Eq_Helicopter_03` UH-1 Huey — 종류 Helicopter, 지금 게임 속도 62.7 studs/초 (환산 196 km/h)
- `Eq_Helicopter_05` AH-1 Cobra — 종류 Helicopter, 지금 게임 속도 70.3 studs/초 (환산 220 km/h)
- `Eq_Helicopter_06` AH-6 Little Bird — 종류 Helicopter, 지금 게임 속도 70.3 studs/초 (환산 220 km/h)
- `Eq_Helicopter_07` Mi-24 Hind — 종류 Helicopter, 지금 게임 속도 70.3 studs/초 (환산 220 km/h)
- `Eq_Helicopter_08` Ka-29 — 종류 Helicopter, 지금 게임 속도 70.3 studs/초 (환산 220 km/h)
- `Eq_Helicopter_11` Mi-28 Havoc — 종류 Helicopter, 지금 게임 속도 77.9 studs/초 (환산 243 km/h)
- `Eq_Helicopter_12` EC-665 Tiger — 종류 Helicopter, 지금 게임 속도 83.6 studs/초 (환산 261 km/h)
- `Eq_Helicopter_13` Mi-35 — 종류 Helicopter, 지금 게임 속도 83.6 studs/초 (환산 261 km/h)
- `Eq_Helicopter_15` Ka-52 — 종류 Helicopter, 지금 게임 속도 89.3 studs/초 (환산 279 km/h)

**미사일 발사차량 (Launcher)**
- `Eq_Launcher_01` BM-13 Katyusha — 종류 Wheeled, 지금 게임 속도 33.0 studs/초 (환산 47 km/h)
- `Eq_Launcher_02` BM-21 Grad — 종류 Wheeled, 지금 게임 속도 37.0 studs/초 (환산 53 km/h)
- `Eq_Launcher_06` BM-30 Smerch — 종류 Wheeled, 지금 게임 속도 41.0 studs/초 (환산 59 km/h)
- `Eq_Launcher_07` Patriot — 종류 Wheeled, 지금 게임 속도 41.0 studs/초 (환산 59 km/h)
- `Eq_Launcher_08` HIMARS — 종류 Wheeled, 지금 게임 속도 44.0 studs/초 (환산 63 km/h)
- `Eq_Launcher_10` S-400 — 종류 Wheeled, 지금 게임 속도 44.0 studs/초 (환산 63 km/h)

**레이더 차량 (Radar)**
- `Eq_Radar_06` SCR-270 — 종류 Wheeled, 지금 게임 속도 35.6 studs/초 (환산 51 km/h)
- `Eq_Radar_02` P-18 — 종류 Wheeled, 지금 게임 속도 40.0 studs/초 (환산 57 km/h)
- `Eq_Radar_03` Parol-4 IFF — 종류 Wheeled, 지금 게임 속도 44.3 studs/초 (환산 63 km/h)
- `Eq_Radar_04` Type 03 레이더차 — 종류 Wheeled, 지금 게임 속도 47.5 studs/초 (환산 68 km/h)

**함선 (Ship)**
- `Eq_Ship_02` Akizuki — 종류 Ship, 지금 게임 속도 30.3 studs/초 (환산 38 km/h)
- `Eq_Ship_05` Arleigh Burke급 — 종류 Ship, 지금 게임 속도 34.1 studs/초 (환산 43 km/h)
- `Eq_Ship_08` Bismarck — 종류 Ship, 지금 게임 속도 37.8 studs/초 (환산 47 km/h)
- `Eq_Ship_16` USS Iowa — 종류 Ship, 지금 게임 속도 42.0 studs/초 (환산 52 km/h)
- `Eq_Ship_11` USS Enterprise CV-6 — 종류 Ship, 지금 게임 속도 45.9 studs/초 (환산 57 km/h)
- `Eq_Ship_13` USS Forrestal — 종류 Ship, 지금 게임 속도 50.1 studs/초 (환산 63 km/h)
- `Eq_Ship_14` USS John F. Kennedy CV-67 — 종류 Ship, 지금 게임 속도 50.1 studs/초 (환산 63 km/h)
- `Eq_Ship_15` USS Nimitz — 종류 Ship, 지금 게임 속도 50.1 studs/초 (환산 63 km/h)

**폭격기 (Bomber)**
- `Eq_Bomber_01` Handley Page O/400 — 종류 Prop, 지금 게임 속도 102.3 studs/초 (환산 445 km/h)
- `Eq_Bomber_02` Gotha G.IV — 종류 Prop, 지금 게임 속도 102.3 studs/초 (환산 445 km/h)
- `Eq_Bomber_03` He 111 — 종류 Prop, 지금 게임 속도 114.7 studs/초 (환산 499 km/h)
- `Eq_Bomber_06` Avro Lancaster — 종류 Prop, 지금 게임 속도 114.7 studs/초 (환산 499 km/h)
- `Eq_Bomber_17` Il-28 — 종류 Jet, 지금 게임 속도 127.1 studs/초 (환산 1271 km/h)
- `Eq_Bomber_10` B-52 Stratofortress — 종류 Jet, 지금 게임 속도 136.4 studs/초 (환산 1364 km/h)
- `Eq_Bomber_11` Tu-95 — 종류 Prop, 지금 게임 속도 136.4 studs/초 (환산 593 km/h)
- `Eq_Bomber_13` B-1 Lancer — 종류 Jet, 지금 게임 속도 136.4 studs/초 (환산 1364 km/h)
- `Eq_Bomber_14` Tu-160 — 종류 Jet, 지금 게임 속도 145.7 studs/초 (환산 1457 km/h)
- `Eq_Bomber_15` B-2 Spirit — 종류 Jet, 지금 게임 속도 145.7 studs/초 (환산 1457 km/h)
- `Eq_Bomber_16` B-21 Raider — 종류 Jet, 지금 게임 속도 145.7 studs/초 (환산 1457 km/h)

**전투기 (Fighter)**
- `Eq_Fighter_01` Sopwith Camel — 종류 Prop, 지금 게임 속도 145.2 studs/초 (환산 631 km/h)
- `Eq_Fighter_03` P-40 Warhawk — 종류 Prop, 지금 게임 속도 162.8 studs/초 (환산 708 km/h)
- `Eq_Fighter_04` Bf 109 G-6 — 종류 Prop, 지금 게임 속도 162.8 studs/초 (환산 708 km/h)
- `Eq_Fighter_05` A6M5 Zero — 종류 Prop, 지금 게임 속도 162.8 studs/초 (환산 708 km/h)
- `Eq_Fighter_06` P-51 Mustang — 종류 Prop, 지금 게임 속도 162.8 studs/초 (환산 708 km/h)
- `Eq_Fighter_08` MiG-15 — 종류 Jet, 지금 게임 속도 180.4 studs/초 (환산 1804 km/h)
- `Eq_Fighter_09` F-86 Sabre — 종류 Jet, 지금 게임 속도 180.4 studs/초 (환산 1804 km/h)
- `Eq_Fighter_11` F-4 Phantom — 종류 Jet, 지금 게임 속도 193.6 studs/초 (환산 1936 km/h)
- `Eq_Fighter_13` F-14 Tomcat — 종류 Jet, 지금 게임 속도 206.8 studs/초 (환산 2068 km/h)
- `Eq_Fighter_14` F-16C Fighting Falcon — 종류 Jet, 지금 게임 속도 206.8 studs/초 (환산 2068 km/h)
- `Eq_Fighter_15` Rafale — 종류 Jet, 지금 게임 속도 206.8 studs/초 (환산 2068 km/h)
- `Eq_Fighter_16` Su-35 — 종류 Jet, 지금 게임 속도 206.8 studs/초 (환산 2068 km/h)
- `Eq_Fighter_17` F-22 Raptor — 종류 Jet, 지금 게임 속도 220.0 studs/초 (환산 2200 km/h)
- `Eq_Fighter_18` F-35A Lightning II — 종류 Jet, 지금 게임 속도 220.0 studs/초 (환산 2200 km/h)
- `Eq_Fighter_19` J-20 — 종류 Jet, 지금 게임 속도 220.0 studs/초 (환산 2200 km/h)
- `Eq_Fighter_20` s-57 — 종류 Jet, 지금 게임 속도 220.0 studs/초 (환산 2200 km/h)
<!-- SPEED-REPORT:END -->
