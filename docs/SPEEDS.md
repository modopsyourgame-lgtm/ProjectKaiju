# 실제 속도와 종류별 속도 비율 (D-383, 2026-11-21)

기종마다 **실제 최고 속도(km/h)** 를 장비 데이터에 적으면, 게임 속도는 `max(실제 속도 × 종류별 비율, 종류 속도 하한)` 으로 정해진다(D-404 하한). 같은 종류 안에서 하한에 걸리지 않은 기종끼리는 실제 속도의 순서와 비율이 그대로 유지되고(선형), 하한에 걸린 기종은 하한 값으로 같아진다.

## 1. 어디에 무엇이 있나

| 무엇 | 어디 |
|---|---|
| 실제 최고 속도 칸 | `src/shared/Data/EquipmentRoster.luau` 항목의 선택 필드 `SpeedKmh = 숫자`(km/h). **82개 기종이 채워져 있고 7개는 출처가 없어 비어 있다(D-384, 3절 표)** |
| 종류별 비율·종류 분류·괴수 환산 종류 | `src/shared/Config/Speed.luau` (전부 임시값) |
| 속도 하한 비율 | `Config.Speed.FloorRatio`(임시값 0.4). 종류 하한 = `Classes[종류].Ratio × Classes[종류].ReferenceKmh × FloorRatio` (D-404) |
| 순수 환산 규칙 | `src/shared/Logic/Speed.luau` (`toGame`·`toKmh`·`floorGame`·`gameSpeed`·`isFloored`·`displayKmh`·`multiplier`·`crossingSeconds`) |
| 게임 속도에 반영 | `Logic/Equipment.extendConfig` — 값이 있으면 max(km/h × 비율, 종류 하한) ÷ 기본 기체 최고 속도 가 속도 배율이 되고, 없으면 예전처럼 기본 기체 × 단계 배율(`Config.Equipment.Speed`·`ShipSpeed`, 하한 없음) |
| 상점 상세 표시 | `Logic/ItemDetail` — 속도 줄은 게임 속도를 종류 비율로 되돌린 km/h. 값이 있는 기종은 하한에 걸려도 **실제 값 그대로**(`Logic/Speed.displayKmh`), 없는 기종과 괴수는 라벨에 `(환산)` / `(전차 환산)` |
| 이 문서의 표 | `lune run tools/speed/report --write` (아래 표시 사이를 데이터로 다시 쓴다. 시험이 문서와 데이터가 같은지 비교한다) |

## 2. 규칙

- **게임 속도(studs/초) = 실제 속도(km/h) × `Config.Speed.Classes[종류].Ratio`.** 종류: 제트기(Jet)·프로펠러기(Prop)·헬기(Helicopter)·궤도 차량(Tracked)·바퀴 차량(Wheeled)·함선(Ship). 종류는 기종의 모양(궤도·바퀴·프로펠러)이고 속도 값이 아니다: `ClassOverrides[ID]` → `BaseClass[ID]` → `GroupClass[묶음]` 순으로 정한다. 반궤도(Sd.Kfz. 251)처럼 애매한 것은 `Config.Speed` 주석에 이유를 적었다.
- **속도 하한(D-404)**: 실제 속도가 너무 느린 기종(Renault FT 7 km/h → 15000 맵 가로지르기 44분 39초)이 있어, 실제 속도 칸은 그대로 두고 **게임 속도에만** 하한을 둔다. 게임 속도 = `max(실제 속도 × 종류 비율, 종류 대표 게임 속도 × FloorRatio)`, 종류 대표 게임 속도 = 비율 × 대표 km/h(아래 첫 표). `FloorRatio` 는 임시값 0.4 → 하한 제트 88 · 프로펠러 70 · 헬기 36 · 궤도 20.8 · 바퀴 19.8 · 함선 18 studs/초. 지금 하한에 걸리는 기종은 4개(Renault FT·Handley Page O/400·Gotha G.IV·Sopwith Camel — 아래 표)이고 나머지는 예전 그대로다. 하한에 걸린 기종끼리는 게임 속도가 같아져(프로펠러 3기 모두 70) 순서가 "같거나 더 빠름"이 된다. 최소 비행·이륙·상승 속도는 같은 배율로 같이 올라간다. 칸이 빈 기종(기본 기체 × 단계 배율)에는 하한을 쓰지 않는다. 상점 상세의 속도는 하한과 무관하게 실제 속도 칸 값이다.
- **값을 지어내지 않았다.** `SpeedKmh` 는 웹에서 실제로 연 문서의 값만 적었다(D-384): 82개 기종은 출처 URL과 함께 3절 표에, 찾지 못했거나 출처가 서로 15% 넘게 다르거나 공식 값이 없는 7개는 비워 두고 이유를 적었다. 비워 둔 기종은 예전처럼 기본 기체 × 단계 배율을 쓴다. 값이 여러 개이면(도로/야지, 해면/고고도) 최고 도로·고고도 값을 적고 표의 메모에 적었다. 출처는 대부분 Wikipedia 정보상자(공식·박물관·Janes 페이지는 접근이 막히거나 찾지 못함)라 **사용자가 중요한 기종은 공식 자료로 다시 확인하는 것이 좋다.**
- **최고 속도에 묶인 값은 같이 맞춰진다**: 최소 비행 속도(`MinFlightSpeed`)·이륙 속도·가속·감속·상승·하강 속도는 `Logic/Equipment` 의 `speedFields` 가 최고 속도와 같은 배율로 함께 바꾼다(시험이 확인). 이착륙 거리·실속 기준은 이 속도들에서 나오므로 같은 배율로 따라간다. 폭격기 기울임 45°·수평 복귀 3초는 각도·시간 규칙이라 속도와 무관하고, 속도를 바꾼 폭격기에서도 지켜짐을 Lune 시험으로 확인했다(`tests/unit/speed/speed_bomber.spec`). Studio 비행 물리 재측정은 사용자 확인 목록에 있다.
- **비율**: 첫 값(D-383)은 기본 기체 속도 ÷ 대표 속도였고, 실제 값을 채운 뒤(D-384) 종류별 실제 범위 × 비율이 예전 게임 속도 범위와 크게 어긋나지 않게 다시 맞췄다 — 제트기 0.10, 프로펠러기 0.23 → **0.25**, 헬기 0.32 → **0.30**, 궤도 0.70 → **0.80**, 바퀴 0.70 → **0.55**, 함선 0.80 → **0.75**. 근거는 2절 아래 "D-384 재조정" 표.
- **종류 확정(D-384)**: **Sd.Kfz. 251 = 궤도(Tracked)** — Wikipedia 가 "half-tracked armoured personnel carrier"(앞바퀴 + 뒤 궤도, 서스펜션 토션바(궤도)·판스프링(바퀴))로 서술하고, 속도·험지 주행이 궤도 차량에 가깝다. **Tu-95 = 제트기(Jet)** — NK-12 터보프롭 4기·이중반전 프로펠러(Wikipedia)지만 후퇴익에 최고 925 km/h 로 제트 폭격기 Il-28(902 km/h)·B-52(1050 km/h)와 같은 속도대다. 프로펠러기 비율(0.25)을 쓰면 게임 속도가 Il-28 의 2.6배가 되는 모순이 생겨 제트기로 확정했다(`Config.Speed` 주석).
- **괴수**는 실제 속도가 없다. 괴수의 게임 속도를 궤도 차량 비율로 되돌려(÷ 0.70) 전차와 같은 환산 km/h 로 비교한다(`Config.Speed.MonsterClass`). 괴수 능력치·걷기 속도 규칙은 바꾸지 않았다.
- 맵은 한 변 15000 studs(D-382)다. 가로지르는 시간 = 15000 ÷ 게임 속도.

## 3. 출처와 값 (D-384)

최고 도로·수상·고고도 값이다(헬기는 최고 수평 속도, 함선은 설계/시운전 최고 속도). 비움 7개는 이유를 적었다.

| ID | 기종 | km/h | 출처 | 메모 |
|---|---|---:|---|---|
| `Eq_Tank_01` | Renault FT | 7 | https://en.wikipedia.org/wiki/Renault_FT | 정보상자 7 km/h(도로/야지 구분 없음) |
| `Eq_Tank_02` | Panzer II | 40 | https://en.wikipedia.org/wiki/Panzer_II | 도로, Ausf. C 수치(표 39.5) |
| `Eq_Tank_04` | T-34-85 | 53 | https://en.wikipedia.org/wiki/T-34 | 도로, T-34 표 값(모델별로 크게 다르지 않다고 서술) |
| `Eq_Tank_05` | Tiger I | 45.4 | https://en.wikipedia.org/wiki/Tiger_I | 도로. 1943-11 이후 제한기로 약 38. 야지 20~25 |
| `Eq_Tank_06` | Centurion | 34.6 | https://en.wikipedia.org/wiki/Centurion_(tank) | 정보상자 21.5 mph(마크 미지정) |
| `Eq_Tank_07` | T-55 | 51 | https://en.wikipedia.org/wiki/T-55 | 정보상자(도로/야지 구분 없음) |
| `Eq_Tank_08` | Leopard 1 | 65 | https://en.wikipedia.org/wiki/Leopard_1 | 정보상자(도로/야지 구분 없음) |
| `Eq_Tank_09` | T-72 | 60 | https://en.wikipedia.org/wiki/T-72 | 도로, 제원표 |
| `Eq_Tank_10` | T-80U | 70 | https://en.wikipedia.org/wiki/T-80 | 도로(야지 48) |
| `Eq_Tank_11` | M1A2 Abrams | 67 | https://en.wikipedia.org/wiki/M1_Abrams | 도로(제한기 42 mph), 야지 40 |
| `Eq_Tank_12` | Challenger 2 | 59 | https://en.wikipedia.org/wiki/Challenger_2 | 도로(본문 60), 야지 40 |
| `Eq_Tank_14` | Leopard 2A7 | 68 | https://en.wikipedia.org/wiki/Leopard_2 | 2A7 전용 수치 없음 — Leopard 2 계열 도로 68(표 70) |
| `Eq_Artillery_01` | Grille Ausf. M | 35 | https://en.wikipedia.org/wiki/Grille_(artillery) | 정보상자 최고 속도 |
| `Eq_Artillery_02` | M7 Priest | 39 | https://en.wikipedia.org/wiki/M7_Priest | 도로(야지 24) |
| `Eq_Artillery_04` | ISU-152 | 30 | https://en.wikipedia.org/wiki/ISU-152 | 도로, 원형 ISU-152(후기형 40, 야지 15~20) |
| `Eq_Artillery_06` | 2S1 Gvozdika | 60 | https://en.wikipedia.org/wiki/2S1_Gvozdika | 도로 |
| `Eq_Artillery_09` | 2S7 Pion | 50 | https://en.wikipedia.org/wiki/2S7_Pion | 정보상자(도로/야지 구분 없음) |
| `Eq_Artillery_10` | 2S9 Nona | 60 | https://en.wikipedia.org/wiki/2S9_Nona | 도로 |
| `Eq_Artillery_11` | G6 Rhino | 90 | https://en.wikipedia.org/wiki/G6_howitzer | 정보상자(Chant 인용, 도로/야지 구분 없음) |
| `Eq_Artillery_12` | 2S19 Msta-S | 60 | https://en.wikipedia.org/wiki/2S19_Msta | 정보상자(도로/야지 구분 없음) |
| `Eq_Artillery_15` | K9 Thunder | 67 | https://en.wikipedia.org/wiki/K9_Thunder | 정보상자(도로/야지 구분 없음) |
| `Eq_Apc_02` | Sd.Kfz. 251 | 52.5 | https://en.wikipedia.org/wiki/Sd.Kfz._251 | 도로, 정보상자 |
| `Eq_Apc_03` | BTR-152 | 75 | https://en.wikipedia.org/wiki/BTR-152 | 도로, 기본형(BTR-152V 65) |
| `Eq_Apc_04` | M113 | 67.6 | https://en.wikipedia.org/wiki/M113_armored_personnel_carrier | 도로(변형표 64) |
| `Eq_Apc_05` | BTR-60 | 80 | https://en.wikipedia.org/wiki/BTR-60 | 도로, BTR-60PB |
| `Eq_Apc_06` | MT-LB | 61 | https://en.wikipedia.org/wiki/MT-LB | 도로(야지 30) |
| `Eq_Apc_07` | BTR-70 | 80 | https://en.wikipedia.org/wiki/BTR-70 | 도로 |
| `Eq_Apc_08` | BMP-1 | 65 | https://en.wikipedia.org/wiki/BMP-1 | 도로(야지 45) |
| `Eq_Apc_09` | BTR-80 | 90 | https://en.wikipedia.org/wiki/BTR-80 | 도로, 정보상자 80~90 범위의 윗값 |
| `Eq_Apc_10` | BMP-2 | 65 | https://en.wikipedia.org/wiki/BMP-2 | 도로(야지 45) |
| `Eq_Apc_11` | LAV-25 | 100 | https://en.wikipedia.org/wiki/LAV-25 | 도로 |
| `Eq_Apc_12` | Stryker | 97 | https://en.wikipedia.org/wiki/Stryker | 도로(60 mph) |
| `Eq_Apc_13` | BMP-3 | 72 | https://en.wikipedia.org/wiki/BMP-3 | 도로 |
| `Eq_Apc_14` | CV9030 | 70 | https://en.wikipedia.org/wiki/CV90 | CV90 계열 값(CV9030 전용 아님) |
| `Eq_Apc_15` | Puma | 70 | https://en.wikipedia.org/wiki/Puma_(IFV) | 도로 |
| `Eq_Launcher_01` | BM-13 Katyusha | **비움** | https://en.wikipedia.org/wiki/ZIS-6 | 발사대 쪽 문서에 속도 없음; 차체가 ZIS-6(55)·Studebaker US6(72)로 15% 넘게 달라 비워 둠 |
| `Eq_Launcher_02` | BM-21 Grad | 75 | https://en.wikipedia.org/wiki/BM-21_Grad | 도로(Ural-375 문서도 75) |
| `Eq_Launcher_06` | BM-30 Smerch | 60 | https://en.wikipedia.org/wiki/9K58_Smerch | 체계 정보상자 값(MAZ-543 전용 아님) |
| `Eq_Launcher_07` | Patriot | 100 | https://en.wikipedia.org/wiki/Heavy_Expanded_Mobility_Tactical_Truck | HEMTT 표(M977A4) 100, 검색 요약상 Oshkosh M983A4 100·구형 M983A2 88 |
| `Eq_Launcher_08` | HIMARS | 94 | https://en.wikipedia.org/wiki/M142_HIMARS | 도로(58 mph) |
| `Eq_Launcher_10` | S-400 | 60 | https://en.wikipedia.org/wiki/S-400_missile_system | 문서에 도로 60, 야지 25 |
| `Eq_Radar_06` | SCR-270 | **비움** | https://en.wikipedia.org/wiki/SCR-270 | 문서에 차량 속도 없음 |
| `Eq_Radar_02` | P-18 | **비움** | https://en.wikipedia.org/wiki/P-18_radar | Ural-4320 차체라고만 하고 속도 없음(Ural-375 값은 다른 차체라 쓰지 않음) |
| `Eq_Radar_03` | Parol-4 IFF | **비움** | https://mil-airfields.de/equipment/soviet-russian-iff-parol.htm | 차량 속도 자료를 찾지 못함 |
| `Eq_Radar_04` | Type 03 레이더차 | **비움** | https://en.wikipedia.org/wiki/Type_03_Ch%C5%AB-SAM | 공식 도로 속도 없음(게임 위키 값은 쓸 수 없음) |
| `Eq_Helicopter_03` | UH-1 Huey | 204 | https://en.wikipedia.org/wiki/Bell_UH-1_Iroquois | UH-1H 204(Vne와 같은 값으로 서술) |
| `Eq_Helicopter_05` | AH-1 Cobra | 276 | https://en.wikipedia.org/wiki/Bell_AH-1_Cobra | AH-1G |
| `Eq_Helicopter_06` | AH-6 Little Bird | 282 | https://en.wikipedia.org/wiki/MD_Helicopters_MH-6_Little_Bird | MH-6 제원(AH-6 별도 없음) |
| `Eq_Helicopter_07` | Mi-24 Hind | 320 | https://en.wikipedia.org/wiki/Mil_Mi-24 | 단일 제원 값(1978 기록 368은 개조기라 제외) |
| `Eq_Helicopter_08` | Ka-29 | 270 | https://en.wikipedia.org/wiki/Kamov_Ka-29 | Ka-27 제원(Ka-29 별도 없음) |
| `Eq_Helicopter_11` | Mi-28 Havoc | 305 | https://roe.ru/en/production/aerospace-forces/helicopters/combat-and-combat-transport-helicopters/mi-28ne/ | Mi-28NME 제조사 305(검색 요약; Wikipedia 320, TASS 300) |
| `Eq_Helicopter_12` | EC-665 Tiger | 290 | https://en.wikipedia.org/wiki/Eurocopter_Tiger | 로터 마스트 장착 290(마스트 제외 HAD 315, 무장 HAP 약 280) |
| `Eq_Helicopter_13` | Mi-35 | 305 | https://roe.ru/en/production/aerospace-forces/helicopters/combat-and-combat-transport-helicopters/mi-35m/ | Mi-35M Rosoboronexport 305(검색 요약; Airforce Technology 305, 제조사 카탈로그 300) |
| `Eq_Helicopter_15` | Ka-52 | 315 | https://en.wikipedia.org/wiki/Kamov_Ka-50 | Ka-50/52 문서 최고 속도 315(Vne 350 제외; 검색 요약 300~310) |
| `Eq_Ship_02` | Akizuki | 61 | https://en.wikipedia.org/wiki/Akizuki-class_destroyer_(1942) | 33노트(설계) |
| `Eq_Ship_05` | Arleigh Burke급 | 57 | https://en.wikipedia.org/wiki/Arleigh_Burke-class_destroyer | 31노트 이상(해군 표현 30+) |
| `Eq_Ship_08` | Bismarck | 55.6 | https://en.wikipedia.org/wiki/German_battleship_Bismarck | 시운전 30.01노트(설계 29) |
| `Eq_Ship_16` | USS Iowa | 61 | https://en.wikipedia.org/wiki/USS_Iowa_(BB-61) | 33노트(설계 속도) |
| `Eq_Ship_11` | USS Enterprise CV-6 | 60.2 | https://en.wikipedia.org/wiki/USS_Enterprise_(CV-6) | 32.5노트 |
| `Eq_Ship_13` | USS Forrestal | 61 | https://en.wikipedia.org/wiki/USS_Forrestal_(CV-59) | 33노트 |
| `Eq_Ship_14` | USS John F. Kennedy CV-67 | 63 | https://en.wikipedia.org/wiki/USS_John_F._Kennedy_(CV-67) | 34노트 |
| `Eq_Ship_15` | USS Nimitz | 58.3 | https://en.wikipedia.org/wiki/USS_Nimitz | 31.5노트(해군은 30+ 노트, 실제 최고 속도는 비공개) |
| `Eq_Bomber_01` | Handley Page O/400 | 157 | https://en.wikipedia.org/wiki/Handley_Page_Type_O | O/400, 고도 미표기 |
| `Eq_Bomber_02` | Gotha G.IV | 135 | https://en.wikipedia.org/wiki/Gotha_G.IV | 초기 생산분, 고도 미표기 |
| `Eq_Bomber_03` | He 111 | 435 | https://en.wikipedia.org/wiki/Heinkel_He_111 | H-6, 6000 m |
| `Eq_Bomber_06` | Avro Lancaster | 462 | https://warbirdsresourcegroup.org/BARC/lancaster-specifications.html | Mk I, 3500 m |
| `Eq_Bomber_17` | Il-28 | 902 | https://en.wikipedia.org/wiki/Ilyushin_Il-28 | 4500 m |
| `Eq_Bomber_10` | B-52 | 1050 | https://en.wikipedia.org/wiki/Boeing_B-52_Stratofortress | B-52H |
| `Eq_Bomber_11` | Tu-95 | 925 | https://en.wikipedia.org/wiki/Tupolev_Tu-95 | Tu-95MS (터보프롭 NK-12 4기, 이중반전 프로펠러) |
| `Eq_Bomber_13` | B-1 Lancer | 1325 | https://en.wikipedia.org/wiki/Rockwell_B-1_Lancer | B-1B 마하 1.25 고고도(본문) |
| `Eq_Bomber_14` | Tu-160 | 2220 | https://en.wikipedia.org/wiki/Tupolev_Tu-160 | 12200 m, 마하 2.05 |
| `Eq_Bomber_15` | B-2 Spirit | 1010 | https://en.wikipedia.org/wiki/Northrop_Grumman_B-2_Spirit | Block 30, 12000 m |
| `Eq_Bomber_16` | B-21 Raider | **비움** | https://en.wikipedia.org/wiki/Northrop_Grumman_B-21_Raider | 공식 수치 없음(추정 마하 0.8+만 있음) |
| `Eq_Fighter_01` | Sopwith Camel | 182 | https://en.wikipedia.org/wiki/Sopwith_Camel | 고도 미표기 |
| `Eq_Fighter_03` | P-40 Warhawk | 581 | https://en.wikipedia.org/wiki/Curtiss_P-40_Warhawk | P-40E, 4500 m |
| `Eq_Fighter_04` | Bf 109 G-6 | 642 | https://en.wikipedia.org/wiki/Messerschmitt_Bf_109 | 6300 m(해면 530) |
| `Eq_Fighter_05` | A6M5 Zero | 565 | https://en.wikipedia.org/wiki/Mitsubishi_A6M_Zero | Model 52, 6000 m |
| `Eq_Fighter_06` | P-51 Mustang | 703 | https://www.museumofflight.org/exhibits-and-events/aircraft/north-american-p-51d-mustang | P-51D 437 mph(Wikipedia 440 mph와 1% 차이) |
| `Eq_Fighter_08` | MiG-15 | 1107 | https://en.wikipedia.org/wiki/Mikoyan-Gurevich_MiG-15 | MiG-15bis, 3000 m |
| `Eq_Fighter_09` | F-86 Sabre | 1105 | https://en.wikipedia.org/wiki/North_American_F-86_Sabre | F-86F-40 687 mph(해면) |
| `Eq_Fighter_11` | F-4 Phantom | 2370 | https://en.wikipedia.org/wiki/McDonnell_Douglas_F-4_Phantom_II | F-4E, 12000 m, 마하 2.23 |
| `Eq_Fighter_13` | F-14 Tomcat | 2485 | https://en.wikipedia.org/wiki/Grumman_F-14_Tomcat | F-14D, 12190 m, 마하 2.34 |
| `Eq_Fighter_14` | F-16C | 2178 | https://en.wikipedia.org/wiki/General_Dynamics_F-16_Fighting_Falcon | Block 50/52, 고고도 마하 2.05(해면 1482) |
| `Eq_Fighter_15` | Rafale | 1912 | https://en.wikipedia.org/wiki/Dassault_Rafale | 고고도 마하 1.8(저고도 1390) |
| `Eq_Fighter_16` | Su-35 | 2400 | https://en.wikipedia.org/wiki/Sukhoi_Su-35 | Su-35S, 고고도 마하 2.25 |
| `Eq_Fighter_17` | F-22 Raptor | 2414 | https://en.wikipedia.org/wiki/Lockheed_Martin_F-22_Raptor | F-22A 마하 2.25(Air Forces Monthly 인용, 공식 아님) |
| `Eq_Fighter_18` | F-35A | 1976 | https://en.wikipedia.org/wiki/Lockheed_Martin_F-35_Lightning_II | F-35A 마하 1.6 고고도 |
| `Eq_Fighter_19` | J-20 | **비움** | https://en.wikipedia.org/wiki/Chengdu_J-20 | 공식 수치 없음(칭화대 인용 마하 2.0 비공식만 있음) |
| `Eq_Fighter_20` | s-57 | 2135 | https://en.wikipedia.org/wiki/Sukhoi_Su-57 | Su-57E 마하 2.0 고고도(Wikipedia 제원표, 제조사 페이지 아님) |

<!-- SPEED-REPORT:BEGIN -->
### 종류별 비율과 맵 가로지르는 시간 (대표 속도 기준)

게임 속도(studs/초) = 실제 속도(km/h) × 비율. 대표 속도는 표의 가로지르기 계산용 **어림값**이며 장비 데이터가 아니다. 맵 한 변 15000 studs(이전 10000)를 가로지르는 시간.

| 종류 | 비율 | 대표 실제 속도(km/h) | 대표 게임 속도(studs/초) | 가로지르기 10000 | 가로지르기 15000 |
|---|---:|---:|---:|---:|---:|
| Jet | 0.10 | 2200 | 220.0 | 45초 (0분 45초) | 68초 (1분 08초) |
| Prop | 0.25 | 700 | 175.0 | 57초 (0분 57초) | 86초 (1분 26초) |
| Helicopter | 0.30 | 300 | 90.0 | 111초 (1분 51초) | 167초 (2분 47초) |
| Tracked | 0.80 | 65 | 52.0 | 192초 (3분 12초) | 288초 (4분 48초) |
| Wheeled | 0.55 | 90 | 49.5 | 202초 (3분 22초) | 303초 (5분 03초) |
| Ship | 0.75 | 60 | 45.0 | 222초 (3분 42초) | 333초 (5분 33초) |

### 속도 하한 (D-404, 게임 속도 = max(실제 속도 × 비율, 종류 대표 게임 속도 × 0.40))

실제 속도가 너무 느린 기종이 맵을 가로지르는 데 몇십 분씩 걸리지 않게 게임 속도에만 하한을 둔다. 실제 속도 칸(SpeedKmh)과 상점 상세의 속도는 그대로다. 하한에 걸린 기종끼리는 게임 속도가 같아진다(순서는 "같거나 더 빠름"으로 유지).

| 종류 | 대표 게임 속도(studs/초) | 하한(studs/초) | 하한 환산 km/h | 하한에 걸린 기종 수 |
|---|---:|---:|---:|---:|
| Jet | 220.0 | 88.0 | 880 | 0 |
| Prop | 175.0 | 70.0 | 280 | 3 |
| Helicopter | 90.0 | 36.0 | 120 | 0 |
| Tracked | 52.0 | 20.8 | 26 | 1 |
| Wheeled | 49.5 | 19.8 | 36 | 0 |
| Ship | 45.0 | 18.0 | 24 | 0 |

하한에 걸린 기종 4개 (실제 속도 칸이 채워진 기종 중 실제 속도 × 비율이 하한보다 낮은 것). 가로지르기는 맵 한 변 15000 studs 기준.

| ID | 기종 | 종류 | 실제 속도(km/h) | 게임 속도 전 → 후(studs/초) | 가로지르기 전 → 후 |
|---|---|---|---:|---:|---|
| `Eq_Tank_01` | Renault FT | Tracked | 7 | 5.6 → 20.8 | 2679초 (44분 39초) → 721초 (12분 01초) |
| `Eq_Bomber_01` | Handley Page O/400 | Prop | 157 | 39.2 → 70.0 | 382초 (6분 22초) → 214초 (3분 34초) |
| `Eq_Bomber_02` | Gotha G.IV | Prop | 135 | 33.8 → 70.0 | 444초 (7분 24초) → 214초 (3분 34초) |
| `Eq_Fighter_01` | Sopwith Camel | Prop | 182 | 45.5 → 70.0 | 330초 (5분 30초) → 214초 (3분 34초) |

### 지금 게임 속도 범위 (하한 적용 후. 칸이 채워진 기종은 max(실제 속도 × 비율, 하한), 빈 기종은 기본 기체 × 단계 배율)

| 종류 | 기종 수 | 게임 속도(studs/초) 최소~최대 | 환산 km/h 최소~최대 | 가로지르기 15000 가장 빠름~가장 느림 |
|---|---:|---:|---:|---:|
| Jet | 18 | 90.2 ~ 248.5 | 902 ~ 2485 | 60초 (1분 00초) ~ 166초 (2분 46초) |
| Prop | 9 | 70.0 ~ 175.8 | 280 ~ 703 | 85초 (1분 25초) ~ 214초 (3분 34초) |
| Helicopter | 9 | 61.2 ~ 96.0 | 204 ~ 320 | 156초 (2분 36초) ~ 245초 (4분 05초) |
| Tracked | 28 | 20.8 ~ 57.6 | 26 ~ 72 | 260초 (4분 20초) ~ 721초 (12분 01초) |
| Wheeled | 17 | 33.0 ~ 55.0 | 60 ~ 100 | 273초 (4분 33초) ~ 455초 (7분 35초) |
| Ship | 8 | 41.7 ~ 47.2 | 56 ~ 63 | 317초 (5분 17초) ~ 360초 (6분 00초) |

### 실제 최고 속도가 비어 있는 기종 (7 / 89)


**미사일 발사차량 (Launcher)**
- `Eq_Launcher_01` BM-13 Katyusha — 종류 Wheeled, 지금 게임 속도 33.0 studs/초 (환산 60 km/h)

**레이더 차량 (Radar)**
- `Eq_Radar_06` SCR-270 — 종류 Wheeled, 지금 게임 속도 35.6 studs/초 (환산 65 km/h)
- `Eq_Radar_02` P-18 — 종류 Wheeled, 지금 게임 속도 40.0 studs/초 (환산 73 km/h)
- `Eq_Radar_03` Parol-4 IFF — 종류 Wheeled, 지금 게임 속도 44.3 studs/초 (환산 81 km/h)
- `Eq_Radar_04` Type 03 레이더차 — 종류 Wheeled, 지금 게임 속도 47.5 studs/초 (환산 86 km/h)

**폭격기 (Bomber)**
- `Eq_Bomber_16` B-21 Raider — 종류 Jet, 지금 게임 속도 145.7 studs/초 (환산 1457 km/h)

**전투기 (Fighter)**
- `Eq_Fighter_19` J-20 — 종류 Jet, 지금 게임 속도 220.0 studs/초 (환산 2200 km/h)
<!-- SPEED-REPORT:END -->
