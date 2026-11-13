ProjectKaiju 군 장비 후보와 전투기 해금가

2026-11-12 Claude 인수인계

군 장비 10종의 **장비 편성안 142개**를 정리했다. 현재 선별을 통과한 무료 Creator Store 후보는 **125개**이고, 대체 모델이나 추가 확인이 필요한 장비는 **17개**다. 레이더는 차량에 장착된 장비 5종, 미사일·로켓 발사차량은 10종, 전투기는 세계대전 복엽기부터 현대 스텔스기까지 20종이다.

## 사용자 결정

- 군 장비의 대략적인 진행 순서는 소총 ≤ 장갑차 ≤ 전차 = 자주포 ≤ 헬리콥터 ≤ 미사일 발사차량 = 차량 탑재 레이더 = 함선 ≤ 폭격기 ≤ 전투기다. 레이더는 화력 대신 탐지와 추적 역할을 기준으로 배치한다.
- 각 종류 안에서는 기본 장비부터 상급 장비 순서로 배치한다. 1·2차 세계대전에 사용된 장비도 기본 후보에 포함한다.
- 파트 수가 적은 모델을 우선하고, 다른 게임에서 추출한 모델과 로고가 붙은 모델은 피한다. 눈에 띄는 군 표식도 이번 선별에서 보류하거나 대체했다.
- 미국과 러시아 기체의 해금가는 세대와 역할이 비슷하면 같은 가격대에 둔다. 최상위 스텔스기인 F-22, F-35A, J-20, Su-57은 네 기체 모두 동일한 해금가를 쓴다.

## 전투기 해금가 초안

현재 전투기 설정의 11,500P를 현대 기체의 기준으로 삼았다. 표의 포인트는 게임 내 기체별 해금가 초안이다. 다른 장비 종류의 가격은 이 편성안에서 정하지 않았다.

| 단계 | 기체 | 기체당 해금가 |
| --- | --- | ---: |
| 1차대전 복엽기 | Sopwith Camel, Fokker Dr.I | 2,500P |
| 2차대전 프로펠러기 | P-40, Bf 109, A6M Zero, P-51 | 4,500P |
| 초기 제트기 | Me 262, MiG-15, F-86 | 6,500P |
| 냉전기 제트기 | MiG-21, F-4, F-5E | 8,500P |
| 현대 전투기 | F-14, F-16C, Rafale, Su-35 | 11,500P |
| **최상위 스텔스기** | **F-22, F-35A, J-20, Su-57** | **15,000P** |

## 모델 적용 전 확인

Creator Store의 무료 등록 정보, 제작 설명과 공개 미리보기를 대조했다. 다른 게임에서 가져왔다고 명시된 모델은 후보 링크에서 제외했다. 이전 Yamato 링크는 동명의 검 모델이어서, 제작자가 직접 제작했다고 설명한 1,258 삼각형 전함 선체로 교체했다. [Roblox Creator Store 문서](https://create.roblox.com/docs/production/creator-store)

표의 MeshPart 수와 삼각형 수는 공개 수치다. MeshPart가 0개여도 기본 Part나 Union이 들어 있을 수 있다. —는 공개 수치를 확인하지 못한 칸이다. 모델을 적용할 때는 Studio에서 전체 BasePart 수와 텍스처의 표식, 원제작 출처를 확인한다. 표에 기록된 스크립트 수는 후보에 들어 있는 스크립트의 개수다. 레이더 세트는 레이더가 실제로 달린 차량만 적용 대상으로 본다.

ProjectKaiju의 모델 연결은 `src/shared/Assets/`에서 에셋 ID로 관리한다. 가격 조정은 `src/shared/Config/Shop.luau`의 기존 규약을 따른다. 아래 표는 외형 후보와 가격 초안을 전달한다. 실제 채택과 게임 내 조작·성능 검증은 Studio에서 모델을 확인한 뒤 진행한다.

## 소총 (16종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | Mosin–Nagant | [5951587883](https://create.roblox.com/store/asset/5951587883) | 0 | 14,226 | 0 | — |
| 2 | Lee–Enfield | [128601756336670](https://create.roblox.com/store/asset/128601756336670) | 0 | 6,394 | 0 | — |
| 3 | Kar98k | [4863797343](https://create.roblox.com/store/asset/4863797343) | 5 | 12,988 | 0 | — |
| 4 | M1 Garand | [117943394109472](https://create.roblox.com/store/asset/117943394109472) | 5 | 11,756 | 0 | — |
| 5 | StG 44 | [4890139130](https://create.roblox.com/store/asset/4890139130) | 8 | 21,990 | 0 | — |
| 6 | AK-47 | [8974619704](https://create.roblox.com/store/asset/8974619704) | 13 | 18,662 | 0 | — |
| 7 | FN FAL | [113226037999918](https://create.roblox.com/store/asset/113226037999918) | 6 | 12,444 | 0 | — |
| 8 | G3A3 | [128647278779203](https://create.roblox.com/store/asset/128647278779203) | 18 | 46,591 | 0 | — |
| 9 | M16A1 | [72926362188653](https://create.roblox.com/store/asset/72926362188653) | 14 | 12,882 | 0 | — |
| 10 | AK-74 | [18867845038](https://create.roblox.com/store/asset/18867845038) | 11 | 16,804 | 0 | — |
| 11 | AUG | [119076628475186](https://create.roblox.com/store/asset/119076628475186) | 13 | 13,661 | 0 | — |
| 12 | M4A1 | [4657043472](https://create.roblox.com/store/asset/4657043472) | 0 | 388 | 0 | 게시자 설명에 직접 제작 표기 |
| 13 | G36 | [4611451825](https://create.roblox.com/store/asset/4611451825) | 0 | 928 | 0 | 게시자 설명에 직접 제작 표기 |
| 14 | HK416A5 | [101573272074503](https://create.roblox.com/store/asset/101573272074503) | 23 | 47,642 | 0 | — |
| 15 | AK-12 | [18768179641](https://create.roblox.com/store/asset/18768179641) | 14 | 25,257 | 0 | — |
| 16 | XM7 | 보류 | — | — | — | 기존 모델을 리사이즈한 재게시본으로 원제작 출처 확인 필요 |

## 장갑차와 보병전투차 (15종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | M3 Half-track | [62356854](https://create.roblox.com/store/asset/62356854) | 0 | 10,424 | 0 | — |
| 2 | Sd.Kfz. 251 | [5349764833](https://create.roblox.com/store/asset/5349764833) | 7 | 10,286 | 0 | — |
| 3 | BTR-152 | [7955949210](https://create.roblox.com/store/asset/7955949210) | 24 | 20,092 | 0 | — |
| 4 | M113 | [1207363693](https://create.roblox.com/store/asset/1207363693) | 4 | 9,323 | 0 | — |
| 5 | BTR-60 | [1409577176](https://create.roblox.com/store/asset/1409577176) | 0 | 9,304 | 0 | — |
| 6 | MT-LB | [10167663194](https://create.roblox.com/store/asset/10167663194) | 20 | 5,798 | 0 | — |
| 7 | BTR-70 | [2728620688](https://create.roblox.com/store/asset/2728620688) | 5 | 10,083 | 0 | — |
| 8 | BMP-1 | [7931446025](https://create.roblox.com/store/asset/7931446025) | 40 | 143,277 | 0 | — |
| 9 | BTR-80 | [18266314965](https://create.roblox.com/store/asset/18266314965) | 11 | 6,113 | 0 | — |
| 10 | BMP-2 | [1656632077](https://create.roblox.com/store/asset/1656632077) | 7 | 9,204 | 0 | — |
| 11 | LAV-25 | [10762493430](https://create.roblox.com/store/asset/10762493430) | 1 | 6,649 | 0 | — |
| 12 | Stryker | 보류 | — | — | — | 차체의 색상 표식 확인 필요 |
| 13 | BMP-3 | [15927640664](https://create.roblox.com/store/asset/15927640664) | 20 | 16,955 | 0 | — |
| 14 | CV9030 | 보류 | — | — | — | MeshPart 101개, 삼각형 200,344개. 경량 대체 필요 |
| 15 | Puma | 보류 | — | — | — | MeshPart 80개, 삼각형 180,745개. 경량 대체 필요 |

## 전차 (15종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | Renault FT | [3430803335](https://create.roblox.com/store/asset/3430803335) | 15 | 22,948 | 0 | — |
| 2 | Panzer II | [26745508](https://create.roblox.com/store/asset/26745508) | 0 | 14,882 | 0 | — |
| 3 | M4 Sherman | [3878652124](https://create.roblox.com/store/asset/3878652124) | 0 | 1,350 | 0 | — |
| 4 | T-34-85 | [13535342555](https://create.roblox.com/store/asset/13535342555) | 8 | 10,847 | 0 | — |
| 5 | Tiger I | [2844484552](https://create.roblox.com/store/asset/2844484552) | 0 | 22,292 | 0 | — |
| 6 | Centurion | [2527946899](https://create.roblox.com/store/asset/2527946899) | 8 | 22,843 | 0 | — |
| 7 | T-55 | [1207362744](https://create.roblox.com/store/asset/1207362744) | 5 | 13,898 | 0 | — |
| 8 | Leopard 1 | [9920086216](https://create.roblox.com/store/asset/9920086216) | 15 | 45,791 | 0 | — |
| 9 | T-72 | [1207345431](https://create.roblox.com/store/asset/1207345431) | 5 | 7,821 | 0 | — |
| 10 | T-80U | [1609722889](https://create.roblox.com/store/asset/1609722889) | 3 | 10,367 | 0 | — |
| 11 | M1A2 Abrams | [17423668313](https://create.roblox.com/store/asset/17423668313) | 0 | 7,452 | 0 | — |
| 12 | Challenger 2 | [127772561993668](https://create.roblox.com/store/asset/127772561993668) | — | — | 0 | — |
| 13 | Type 10 | 보류 | — | — | — | 기존 후보는 표식이 있고 대체 후보도 MeshPart 99개. 경량 무표식 모델 필요 |
| 14 | Leopard 2A7 | [72398694798990](https://create.roblox.com/store/asset/72398694798990) | — | — | 0 | 대체는 2A7V형. 공개 메시·삼각형 수 없음 |
| 15 | T-90M | [14527708811](https://create.roblox.com/store/asset/14527708811) | 21 | 33,578 | 0 | — |

## 자주포 (15종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | Grille Ausf. M | [5329464924](https://create.roblox.com/store/asset/5329464924) | 16 | 79,782 | 0 | — |
| 2 | M7 Priest | [15942657176](https://create.roblox.com/store/asset/15942657176) | 15 | 27,644 | 0 | — |
| 3 | SU-122 | [3339901538](https://create.roblox.com/store/asset/3339901538) | 0 | 6,762 | 0 | — |
| 4 | ISU-152 | [2008065886](https://create.roblox.com/store/asset/2008065886) | 5 | 15,010 | 0 | — |
| 5 | Bandkanon 1C | 보류 | — | — | — | MeshPart 41개, 삼각형 183,046개. 경량 대체 필요 |
| 6 | 2S1 Gvozdika | 보류 | — | — | — | MeshPart 148개, 삼각형 317,848개. 동체 글자 표식도 보임 |
| 7 | 2S3M Akatsiya | [9263788662](https://create.roblox.com/store/asset/9263788662) | 28 | 160,097 | 0 | — |
| 8 | Type 75 | [9048643956](https://create.roblox.com/store/asset/9048643956) | 28 | 125,436 | 0 | — |
| 9 | 2S7 Pion | [10937430516](https://create.roblox.com/store/asset/10937430516) | 26 | 14,798 | 0 | — |
| 10 | 2S9 Nona | [10224107486](https://create.roblox.com/store/asset/10224107486) | 11 | 39,635 | 0 | — |
| 11 | G6 Rhino | [15736780262](https://create.roblox.com/store/asset/15736780262) | 7 | 18,668 | 0 | — |
| 12 | 2S19 Msta-S | [17803868627](https://create.roblox.com/store/asset/17803868627) | 50 | 49,448 | 0 | — |
| 13 | M109 Paladin | [1435377587](https://create.roblox.com/store/asset/1435377587) | 0 | 21,988 | 2 | 스크립트가 있는 외형 후보 |
| 14 | PzH 2000 | [12229373265](https://create.roblox.com/store/asset/12229373265) | 31 | 50,362 | 0 | — |
| 15 | K9 Thunder | [15479866878](https://create.roblox.com/store/asset/15479866878) | 20 | 39,374 | 10 | — |

## 헬리콥터 (15종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | Mi-4 | 보류 | — | — | — | MeshPart 45개, 삼각형 179,648개. 경량 대체 필요 |
| 2 | OH-6 Cayuse | 보류 | — | — | — | 기존 게시자가 타인 모델이라고 명시. 대체 모델의 원제작 출처 확인 필요 |
| 3 | UH-1 Huey | [324825467](https://create.roblox.com/store/asset/324825467) | 0 | 936 | 0 | 게시자 설명에 직접 제작 표기 |
| 4 | Mi-8 | 보류 | — | — | — | 기존 게시자가 타인 모델을 가져왔다고 명시. 대체 후보에도 동체 표식이 보임 |
| 5 | AH-1 Cobra | [12653578975](https://create.roblox.com/store/asset/12653578975) | 1 | 1,530 | 0 | — |
| 6 | AH-6 Little Bird | [2009326788](https://create.roblox.com/store/asset/2009326788) | 0 | 31,296 | 4 | — |
| 7 | Mi-24 Hind | [13098962856](https://create.roblox.com/store/asset/13098962856) | 1 | 4,237 | 0 | — |
| 8 | Ka-29 | 보류 | — | — | — | 기존 설명에 War Thunder 출처가 표기됨. 외형이 같은 대체 모델은 출처 확인 필요 |
| 9 | AH-64 Apache | [74372725305771](https://create.roblox.com/store/asset/74372725305771) | 23 | 26,286 | 0 | — |
| 10 | Ka-50 | [9819763271](https://create.roblox.com/store/asset/9819763271) | 27 | 18,866 | 0 | — |
| 11 | Mi-28 Havoc | 보류 | — | — | — | 동체에 별 표식이 보임 |
| 12 | EC-665 Tiger | 보류 | — | — | — | 조종석 아래 표식 확인 필요 |
| 13 | Mi-35 | [3453264304](https://create.roblox.com/store/asset/3453264304) | 16 | 23,658 | 0 | — |
| 14 | AH-1Z Viper | [10167299242](https://create.roblox.com/store/asset/10167299242) | 35 | 40,302 | 0 | — |
| 15 | Ka-52 | [118772569116700](https://create.roblox.com/store/asset/118772569116700) | 0 | 68,724 | 0 | 미리보기에 두 대가 포함됨 |

## 미사일과 로켓 발사차량 (10종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | BM-13 Katyusha | [5408227111](https://create.roblox.com/store/asset/5408227111) | 14 | 42,842 | 0 | — |
| 2 | BM-21 Grad | [11463416043](https://create.roblox.com/store/asset/11463416043) | — | — | 0 | 전체 차체가 보이는 대체 모델. 공개 메시·삼각형 수 없음 |
| 3 | Scud | [3351272296](https://create.roblox.com/store/asset/3351272296) | 0 | 3,318 | 0 | — |
| 4 | M113 TOW | [9319214063](https://create.roblox.com/store/asset/9319214063) | 26 | 93,979 | 0 | — |
| 5 | M270 MLRS | [107651772217342](https://create.roblox.com/store/asset/107651772217342) | 0 | 3,006 | 0 | — |
| 6 | BM-30 Smerch | [70896222847520](https://create.roblox.com/store/asset/70896222847520) | 2 | 6,986 | 0 | — |
| 7 | Patriot | [72061466094062](https://create.roblox.com/store/asset/72061466094062) | 3 | 13,649 | 0 | 여러 차량이 포함된 세트. 발사차량을 기준으로 검토 |
| 8 | HIMARS | [10898016284](https://create.roblox.com/store/asset/10898016284) | 0 | 6,700 | 0 | — |
| 9 | Iskander | [12825783825](https://create.roblox.com/store/asset/12825783825) | 0 | 2,308 | 0 | — |
| 10 | S-400 | [6693437196](https://create.roblox.com/store/asset/6693437196) | 8 | 30,135 | 0 | — |

## 차량 탑재 레이더 (5종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | RMAR | [31538715](https://create.roblox.com/store/asset/31538715) | 0 | 2,256 | 0 | — |
| 2 | P-18 | [4803627011](https://create.roblox.com/store/asset/4803627011) | 31 | 98,013 | 0 | 설명에 차체 제작자 크레딧이 있음 |
| 3 | Parol-4 IFF | [4851570309](https://create.roblox.com/store/asset/4851570309) | 31 | 105,607 | 0 | 설명에 차체 제작자 크레딧과 무료 사용 표기가 있음 |
| 4 | Type 03 레이더차 | [80595496084568](https://create.roblox.com/store/asset/80595496084568) | — | — | 0 | 여러 차량이 포함된 세트. 레이더차만 대상 |
| 5 | S-300PMU1 레이더차 | [135774945331790](https://create.roblox.com/store/asset/135774945331790) | 0 | 19,402 | 0 | 레이더차와 발사차량이 함께 들어 있는 세트. 레이더차만 대상 |

## 함선 (15종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | USS Fletcher | [341554556](https://create.roblox.com/store/asset/341554556) | 0 | 30,486 | 0 | — |
| 2 | Akizuki | [8825130731](https://create.roblox.com/store/asset/8825130731) | 30 | 59,696 | 0 | — |
| 3 | USS Allen M. Sumner | [341114660](https://create.roblox.com/store/asset/341114660) | 0 | 19,090 | 0 | — |
| 4 | USS Gearing | [196209444](https://create.roblox.com/store/asset/196209444) | 0 | 9,026 | 0 | — |
| 5 | Arleigh Burke급 | [5340643425](https://create.roblox.com/store/asset/5340643425) | 0 | 27,953 | 0 | — |
| 6 | HMS Warspite | [13544062937](https://create.roblox.com/store/asset/13544062937) | 0 | 5,716 | 0 | — |
| 7 | HMS King George V | [3995452202](https://create.roblox.com/store/asset/3995452202) | 0 | 29,742 | 0 | — |
| 8 | Bismarck | [4791435853](https://create.roblox.com/store/asset/4791435853) | 5 | 4,369 | 0 | — |
| 9 | Yamato | [665678427](https://create.roblox.com/store/asset/665678427) | 1 | 1,258 | 0 | 게시자가 직접 제작한 단순 선체. 주포·포탑은 별도 구성 |
| 10 | USS Iowa | [236000755](https://create.roblox.com/store/asset/236000755) | 0 | 57,598 | 0 | — |
| 11 | USS Enterprise CV-6 | [747338160](https://create.roblox.com/store/asset/747338160) | 3 | 6,161 | 0 | — |
| 12 | USS Midway | [2614541105](https://create.roblox.com/store/asset/2614541105) | 34 | 106,681 | 0 | — |
| 13 | USS Forrestal | 보류 | — | — | — | MeshPart 41개, 삼각형 224,943개. 경량 대체 필요 |
| 14 | USS John F. Kennedy CV-67 | 보류 | — | — | — | MeshPart 103개, 삼각형 225,373개. 경량 대체 필요 |
| 15 | USS Nimitz | [5258794649](https://create.roblox.com/store/asset/5258794649) | 5 | 22,898 | 0 | — |

## 폭격기 (16종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | Handley Page O/400 | [4602111533](https://create.roblox.com/store/asset/4602111533) | 15 | 7,728 | 0 | — |
| 2 | Gotha G.IV | [100330578390180](https://create.roblox.com/store/asset/100330578390180) | — | — | 0 | — |
| 3 | He 111 | [5310104833](https://create.roblox.com/store/asset/5310104833) | 23 | 39,238 | 0 | — |
| 4 | B-25 Mitchell | [31000697](https://create.roblox.com/store/asset/31000697) | 0 | 11,636 | 0 | — |
| 5 | B-17 Flying Fortress | [37928620](https://create.roblox.com/store/asset/37928620) | — | — | 0 | 공개 메시·삼각형 수 없음 |
| 6 | Avro Lancaster | [4293341](https://create.roblox.com/store/asset/4293341) | 0 | 18,748 | 0 | — |
| 7 | B-29 Superfortress | [84650075](https://create.roblox.com/store/asset/84650075) | 0 | 37,466 | 0 | 게시 제목상 B-29/50 계열 외형 |
| 8 | Ar 234 | [4964852117](https://create.roblox.com/store/asset/4964852117) | 24 | 36,403 | 0 | — |
| 9 | Il-28 | [5982832731](https://create.roblox.com/store/asset/5982832731) | 6 | 9,286 | 0 | — |
| 10 | B-52 Stratofortress | 보류 | — | — | — | 기존 설명에 Call of Duty Black Ops 출처가 표기됨. 경량 무표식 대체 필요 |
| 11 | Tu-95 | [532705840](https://create.roblox.com/store/asset/532705840) | 1 | 4,886 | 0 | — |
| 12 | Tu-22M3 | [12575845786](https://create.roblox.com/store/asset/12575845786) | 1 | 19,599 | 0 | — |
| 13 | B-1 Lancer | 보류 | — | — | — | MeshPart 101개. 경량 대체 필요 |
| 14 | Tu-160 | [4459543254](https://create.roblox.com/store/asset/4459543254) | 50 | 51,988 | 0 | — |
| 15 | B-2 Spirit | [4735054708](https://create.roblox.com/store/asset/4735054708) | 0 | 4,812 | 0 | — |
| 16 | B-21 Raider | [103561733758167](https://create.roblox.com/store/asset/103561733758167) | — | — | 0 | — |

## 전투기 (20종)

| 순서 | 장비 | Creator Store | MeshPart | 삼각형 | 스크립트 | 메모 |
| ---: | --- | --- | ---: | ---: | ---: | --- |
| 1 | Sopwith Camel | [568422215](https://create.roblox.com/store/asset/568422215) | 0 | 17,449 | 0 | — |
| 2 | Fokker Dr.I | [26843128](https://create.roblox.com/store/asset/26843128) | 0 | 3,508 | 0 | — |
| 3 | P-40 Warhawk | [4501387325](https://create.roblox.com/store/asset/4501387325) | 11 | 26,134 | 0 | — |
| 4 | Bf 109 G-6 | [137471247395008](https://create.roblox.com/store/asset/137471247395008) | 0 | 5,810 | 0 | — |
| 5 | A6M5 Zero | [9299481333](https://create.roblox.com/store/asset/9299481333) | 19 | 10,527 | 0 | A6M 계열의 무표식 외형 후보. 세부 형식 확인 필요 |
| 6 | P-51 Mustang | [7170592033](https://create.roblox.com/store/asset/7170592033) | 0 | 17,684 | 0 | — |
| 7 | Me 262 | [14574496135](https://create.roblox.com/store/asset/14574496135) | 0 | 558 | 0 | — |
| 8 | MiG-15 | [743209963](https://create.roblox.com/store/asset/743209963) | 2 | 5,197 | 0 | — |
| 9 | F-86 Sabre | [340386677](https://create.roblox.com/store/asset/340386677) | 0 | 19,162 | 0 | — |
| 10 | MiG-21 | [5982830691](https://create.roblox.com/store/asset/5982830691) | 5 | 14,252 | 0 | — |
| 11 | F-4 Phantom | [8261136239](https://create.roblox.com/store/asset/8261136239) | 1 | 4,852 | 0 | — |
| 12 | F-5E Tiger II | [362980215](https://create.roblox.com/store/asset/362980215) | 0 | 16,358 | 0 | — |
| 13 | F-14 Tomcat | [11924398983](https://create.roblox.com/store/asset/11924398983) | 1 | 8,452 | 0 | — |
| 14 | F-16C Fighting Falcon | [8153730924](https://create.roblox.com/store/asset/8153730924) | 1 | 4,504 | 0 | — |
| 15 | Rafale | [16520092532](https://create.roblox.com/store/asset/16520092532) | 21 | 11,161 | 12 | — |
| 16 | Su-35 | [143358238](https://create.roblox.com/store/asset/143358238) | 0 | 101,280 | 0 | 게시자가 사용 시 크레딧을 요청 |
| 17 | F-22 Raptor | [6438053256](https://create.roblox.com/store/asset/6438053256) | 11 | 1,840 | 0 | — |
| 18 | F-35A Lightning II | [15406448099](https://create.roblox.com/store/asset/15406448099) | 19 | 130,241 | 0 | — |
| 19 | J-20 | [15965360369](https://create.roblox.com/store/asset/15965360369) | 59 | 14,420 | 5 | 스크립트 포함. 공개 삼각형 수에 비해 MeshPart가 많음 |
| 20 | Su-57 | [12000119343](https://create.roblox.com/store/asset/12000119343) | 30 | 5,190 | 0 | 단순 외형 모델. 상점 표시명은 s-57

## 최초 게임 적용 결과

장비 142종의 구매·성능을 등록했다. 실제 외형 49종을 저장했으며, 나머지 93종은 아래 사유로 원본 외형을 보류했다.
장비 외형을 보류한 경우 같은 종류·단계의 첫 번째 적용 모델을 사용한다. 해당 단계에 적용 모델이 없으면 기존 회색 차체를 사용한다.
Studio에서 125종의 후보를 처리했다. 기존 원본 4개는 해당 로컬 파일을 사용했다. 아래 삼각형 수는 편성안 공개값을 우선하고, 공개값이 없을 때 Studio에서 확인 가능한 메시 면 수와 기본 파트의 보수적 추정치를 사용했다. 허용 한도는 소총 15,000, 차량·항공기 40,000, 함선 80,000이다.
차체와 외형의 비율 차이는 좌석과 주요 기능 파트를 포함한 차체의 경계에서 균일 배율을 적용해 계산한다. 축 하나라도 30% 이상 차이가 나면 원본 외형을 보류했다.

### 소총

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | Mosin–Nagant | 800P | 14,226 | 보류 · 차체 비율 오차 72.8% | Kar98k |
| 1 | Lee–Enfield | 800P | 6,394 | 보류 · 차체 비율 오차 42.1% | Kar98k |
| 1 | Kar98k | 800P | 12,988 | 적용 | Kar98k |
| 1 | M1 Garand | 800P | 11,756 | 보류 · 차체 비율 오차 30.1% | Kar98k |
| 2 | StG 44 | 1,500P | 21,990 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | FN FAL |
| 2 | AK-47 | 1,500P | 18,662 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | FN FAL |
| 2 | FN FAL | 1,500P | 12,444 | 적용 | FN FAL |
| 2 | G3A3 | 1,500P | 46,591 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | FN FAL |
| 3 | M16A1 | 2,700P | 12,882 | 적용 | M16A1 |
| 3 | AK-74 | 2,700P | 16,804 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | M16A1 |
| 3 | AUG | 2,700P | 13,661 | 보류 · 차체 비율 오차 36.2% | M16A1 |
| 4 | M4A1 | 4,100P | 388 | 보류 · 차체 비율 오차 78.7% | 플레이스홀더 |
| 4 | G36 | 4,100P | 928 | 보류 · 차체 비율 오차 40.1% | 플레이스홀더 |
| 5 | HK416A5 | 6,500P | 47,642 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 5 | AK-12 | 6,500P | 25,257 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 5 | XM7 | 6,500P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |

### 장갑차

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | M3 Half-track | 1,000P | 10,424 | 적용 | M3 Half-track |
| 1 | Sd.Kfz. 251 | 1,000P | 10,286 | 적용 | Sd.Kfz. 251 |
| 1 | BTR-152 | 1,000P | 20,092 | 보류 · 차체 비율 오차 43.4% | M3 Half-track |
| 2 | M113 | 2,000P | 9,323 | 적용 | M113 |
| 2 | BTR-60 | 2,000P | 9,304 | 적용 | BTR-60 |
| 2 | MT-LB | 2,000P | 5,798 | 보류 · 메시 로딩 실패 | M113 |
| 3 | BTR-70 | 3,400P | 10,083 | 적용 | BTR-70 |
| 3 | BMP-1 | 3,400P | 143,277 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | BTR-70 |
| 3 | BTR-80 | 3,400P | 6,113 | 적용 | BTR-80 |
| 3 | BMP-2 | 3,400P | 9,204 | 보류 · 차체 비율 오차 41.4% | BTR-70 |
| 4 | LAV-25 | 5,000P | 6,649 | 보류 · 차체 비율 오차 30.2% | 플레이스홀더 |
| 4 | Stryker | 5,000P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 5 | BMP-3 | 7,300P | 16,955 | 적용 | BMP-3 |
| 5 | CV9030 | 7,300P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | BMP-3 |
| 5 | Puma | 7,300P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | BMP-3 |

### 전차

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | Renault FT | 1,200P | 22,948 | 보류 · 차체 비율 오차 44.5% | 플레이스홀더 |
| 2 | Panzer II | 2,500P | 14,882 | 보류 · 차체 비율 오차 47.6% | Tiger I |
| 2 | M4 Sherman | 2,500P | 1,350 | 보류 · 차체 비율 오차 33.5% · 기존 tank.rbxm | Tiger I |
| 2 | T-34-85 | 2,500P | 10,847 | 보류 · 차체 비율 오차 34.6% | Tiger I |
| 2 | Tiger I | 2,500P | 22,292 | 적용 | Tiger I |
| 3 | Centurion | 4,200P | 22,843 | 보류 · 차체 비율 오차 30.1% | 플레이스홀더 |
| 3 | T-55 | 4,200P | 13,898 | 보류 · 차체 비율 오차 45.3% | 플레이스홀더 |
| 3 | Leopard 1 | 4,200P | 45,791 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 4 | T-72 | 6,200P | 7,821 | 보류 · 차체 비율 오차 48.9% | T-80U |
| 4 | T-80U | 6,200P | 10,367 | 적용 | T-80U |
| 4 | M1A2 Abrams | 6,200P | 7,452 | 적용 | M1A2 Abrams |
| 4 | Challenger 2 | 6,200P | — | 보류 · 삼각형 확인 실패, 경량 대체 필요 | T-80U |
| 5 | Type 10 | 9,000P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | T-90M |
| 5 | Leopard 2A7 | 9,000P | — | 보류 · 삼각형 확인 실패, 경량 대체 필요 | T-90M |
| 5 | T-90M | 9,000P | 33,578 | 적용 | T-90M |

### 자주포

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | Grille Ausf. M | 1,200P | 79,782 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | M7 Priest |
| 1 | M7 Priest | 1,200P | 27,644 | 적용 | M7 Priest |
| 1 | SU-122 | 1,200P | 6,762 | 적용 | SU-122 |
| 1 | ISU-152 | 1,200P | 15,010 | 적용 | ISU-152 |
| 2 | Bandkanon 1C | 2,500P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 2 | 2S1 Gvozdika | 2,500P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 2 | 2S3M Akatsiya | 2,500P | 160,097 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 2 | Type 75 | 2,500P | 125,436 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 3 | 2S7 Pion | 4,200P | 14,798 | 적용 | 2S7 Pion |
| 3 | 2S9 Nona | 4,200P | 39,635 | 적용 | 2S9 Nona |
| 4 | G6 Rhino | 6,200P | 18,668 | 보류 · 차체 비율 오차 31.5% | M109 Paladin |
| 4 | 2S19 Msta-S | 6,200P | 49,448 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | M109 Paladin |
| 4 | M109 Paladin | 6,200P | 21,988 | 적용 | M109 Paladin |
| 5 | PzH 2000 | 9,000P | 50,362 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 5 | K9 Thunder | 9,000P | 39,374 | 보류 · 차체 비율 오차 45.0% | 플레이스홀더 |

### 헬리콥터

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | Mi-4 | 1,400P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 1 | OH-6 Cayuse | 1,400P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 1 | UH-1 Huey | 1,400P | 936 | 보류 · 차체 비율 오차 58.5% | 플레이스홀더 |
| 1 | Mi-8 | 1,400P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 2 | AH-1 Cobra | 2,800P | 1,530 | 보류 · 차체 비율 오차 40.7% | Mi-24 Hind |
| 2 | AH-6 Little Bird | 2,800P | 31,296 | 보류 · 차체 비율 오차 73.6% | Mi-24 Hind |
| 2 | Mi-24 Hind | 2,800P | 4,237 | 적용 | Mi-24 Hind |
| 2 | Ka-29 | 2,800P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | Mi-24 Hind |
| 3 | AH-64 Apache | 4,800P | 26,286 | 적용 | AH-64 Apache |
| 3 | Ka-50 | 4,800P | 18,866 | 적용 | Ka-50 |
| 3 | Mi-28 Havoc | 4,800P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | AH-64 Apache |
| 4 | EC-665 Tiger | 6,800P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | Mi-35 |
| 4 | Mi-35 | 6,800P | 23,658 | 적용 | Mi-35 |
| 5 | AH-1Z Viper | 9,800P | 40,302 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 5 | Ka-52 | 9,800P | 68,724 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |

### 미사일·로켓 발사차량

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | BM-13 Katyusha | 1,600P | 42,842 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 2 | BM-21 Grad | 3,800P | — | 보류 · 삼각형 확인 실패, 경량 대체 필요 | 플레이스홀더 |
| 2 | Scud | 3,800P | 3,318 | 보류 · 차체 비율 오차 40.3% | 플레이스홀더 |
| 2 | M113 TOW | 3,800P | 93,979 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 3 | M270 MLRS | 6,500P | 3,006 | 적용 | M270 MLRS |
| 3 | BM-30 Smerch | 6,500P | 6,986 | 적용 | BM-30 Smerch |
| 3 | Patriot | 6,500P | 13,649 | 보류 · 단일 차체 미확인 | M270 MLRS |
| 4 | HIMARS | 9,500P | 6,700 | 보류 · 차체 비율 오차 50.8% | 플레이스홀더 |
| 4 | Iskander | 9,500P | 2,308 | 보류 · 차체 비율 오차 30.7% | 플레이스홀더 |
| 4 | S-400 | 9,500P | 30,135 | 보류 · 차체 비율 오차 45.2% · 기존 missile_carrier.rbxm | 플레이스홀더 |

### 레이더 차량

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | RMAR | 1,600P | 2,256 | 보류 · 차체 비율 오차 38.1% · 로고 데칼 제거 | 플레이스홀더 |
| 2 | P-18 | 3,700P | 98,013 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 3 | Parol-4 IFF | 6,100P | 105,607 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 4 | Type 03 레이더차 | 9,000P | — | 보류 · 삼각형 확인 실패, 경량 대체 필요 | 플레이스홀더 |
| 4 | S-300PMU1 레이더차 | 9,000P | 19,402 | 보류 · 차체 비율 오차 57.8% · 기존 radar_truck.rbxm | 플레이스홀더 |

### 함선

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | USS Fletcher | 1,600P | 30,486 | 보류 · 차체 비율 오차 38.1% | 플레이스홀더 |
| 1 | Akizuki | 1,600P | 59,696 | 보류 · 차체 비율 오차 49.2% | 플레이스홀더 |
| 1 | USS Allen M. Sumner | 1,600P | 19,090 | 보류 · 차체 비율 오차 36.8% | 플레이스홀더 |
| 1 | USS Gearing | 1,600P | 9,026 | 보류 · 차체 비율 오차 39.8% | 플레이스홀더 |
| 2 | Arleigh Burke급 | 3,500P | 27,953 | 보류 · 차체 비율 오차 55.8% | 플레이스홀더 |
| 3 | HMS Warspite | 5,500P | 5,716 | 적용 | HMS Warspite |
| 3 | HMS King George V | 5,500P | 29,742 | 보류 · 차체 비율 오차 49.2% | HMS Warspite |
| 3 | Bismarck | 5,500P | 4,369 | 보류 · 차체 비율 오차 47.8% | HMS Warspite |
| 3 | Yamato | 5,500P | 1,258 | 보류 · 차체 비율 오차 40.3% | HMS Warspite |
| 4 | USS Iowa | 7,500P | 57,598 | 적용 | USS Iowa |
| 5 | USS Enterprise CV-6 | 9,500P | 6,161 | 보류 · 차체 비율 오차 51.6% | 플레이스홀더 |
| 5 | USS Midway | 9,500P | 106,681 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 6 | USS Forrestal | 12,500P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 6 | USS John F. Kennedy CV-67 | 12,500P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | 플레이스홀더 |
| 6 | USS Nimitz | 12,500P | 22,898 | 보류 · 차체 비율 오차 48.2% | 플레이스홀더 |

### 폭격기

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | Handley Page O/400 | 2,000P | 7,728 | 적용 | Handley Page O/400 |
| 1 | Gotha G.IV | 2,000P | — | 보류 · 삼각형 확인 실패, 경량 대체 필요 | Handley Page O/400 |
| 2 | He 111 | 3,800P | 39,238 | 적용 | He 111 |
| 2 | B-25 Mitchell | 3,800P | 11,636 | 적용 | B-25 Mitchell |
| 2 | B-17 Flying Fortress | 3,800P | 15,872 | 적용 | B-17 Flying Fortress |
| 2 | Avro Lancaster | 3,800P | 18,748 | 보류 · 차체 비율 오차 93.8% | He 111 |
| 2 | B-29 Superfortress | 3,800P | 37,466 | 적용 | B-29 Superfortress |
| 3 | Ar 234 | 5,900P | 36,403 | 적용 | Ar 234 |
| 3 | Il-28 | 5,900P | 9,286 | 적용 | Il-28 |
| 4 | B-52 Stratofortress | 8,600P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | Tu-95 |
| 4 | Tu-95 | 8,600P | 4,886 | 적용 | Tu-95 |
| 4 | Tu-22M3 | 8,600P | 19,599 | 적용 | Tu-22M3 |
| 4 | B-1 Lancer | 8,600P | — | 보류 · 편성안 후보 없음, 경량 대체 필요 | Tu-95 |
| 5 | Tu-160 | 12,000P | 51,988 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | 플레이스홀더 |
| 5 | B-2 Spirit | 12,000P | 4,812 | 보류 · 차체 비율 오차 35.7% | 플레이스홀더 |
| 5 | B-21 Raider | 12,000P | — | 보류 · 삼각형 확인 실패, 경량 대체 필요 | 플레이스홀더 |

### 전투기

| 단계 | 장비 | 해금가 | 삼각형 | 외형 원본 처리 | 게임 외형 |
|---:|---|---:|---:|---|---|
| 1 | Sopwith Camel | 2,500P | 17,449 | 보류 · 차체 비율 오차 66.7% | Fokker Dr.I |
| 1 | Fokker Dr.I | 2,500P | 3,508 | 적용 | Fokker Dr.I |
| 2 | P-40 Warhawk | 4,500P | 26,134 | 적용 | P-40 Warhawk |
| 2 | Bf 109 G-6 | 4,500P | 5,810 | 적용 | Bf 109 G-6 |
| 2 | A6M5 Zero | 4,500P | 10,527 | 적용 | A6M5 Zero |
| 2 | P-51 Mustang | 4,500P | 17,684 | 보류 · 차체 비율 오차 83.2% | P-40 Warhawk |
| 3 | Me 262 | 6,500P | 558 | 적용 | Me 262 |
| 3 | MiG-15 | 6,500P | 5,197 | 적용 | MiG-15 |
| 3 | F-86 Sabre | 6,500P | 19,162 | 보류 · 차체 비율 오차 77.1% | Me 262 |
| 4 | MiG-21 | 8,500P | 14,252 | 보류 · 차체 비율 오차 72.1% | 플레이스홀더 |
| 4 | F-4 Phantom | 8,500P | 4,852 | 보류 · 차체 비율 오차 87.4% | 플레이스홀더 |
| 4 | F-5E Tiger II | 8,500P | 16,358 | 보류 · 차체 비율 오차 78.4% | 플레이스홀더 |
| 5 | F-14 Tomcat | 11,500P | 8,452 | 적용 | F-14 Tomcat |
| 5 | F-16C Fighting Falcon | 11,500P | 4,504 | 적용 | F-16C Fighting Falcon |
| 5 | Rafale | 11,500P | 11,161 | 적용 | Rafale |
| 5 | Su-35 | 11,500P | 101,280 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | F-14 Tomcat |
| 6 | F-22 Raptor | 15,000P | 1,840 | 적용 · 기존 fighter.rbxm | F-22 Raptor |
| 6 | F-35A Lightning II | 15,000P | 130,241 | 보류 · 삼각형 상한 초과, 경량 대체 필요 | F-22 Raptor |
| 6 | J-20 | 15,000P | 14,420 | 적용 | J-20 |
| 6 | s-57 | 15,000P | 5,190 | 적용 | s-57 |

### 표면 표식과 스크립트 제거 기록

Decal, Texture, SurfaceGui 및 BillboardGui는 가져온 후보 전체에서 제거했다. 출처나 표시 내용을 바로 확인할 수 없는 표면 이미지도 함께 제거했다. 표면 이미지가 포함될 수 있는 SurfaceAppearance와 메시 텍스처 참조도 제거했다. 스크립트에서 발견한 직접 require 호출은 아래에 표시했다.

| 장비 | 제거된 표면 요소 | 제거된 메시 텍스처 | 제거된 스크립트 |
|---|---|---:|---|
| Kar98k | — | — | ModuleScript 1 |
| StG 44 | — | 8 | — |
| AK-47 | SurfaceAppearance 13 | — | — |
| FN FAL | — | 6 | — |
| G3A3 | SurfaceAppearance 18 | — | — |
| M16A1 | SurfaceAppearance 14 | — | — |
| AK-74 | SurfaceAppearance 11 | — | — |
| AUG | SurfaceAppearance 13 | — | — |
| HK416A5 | SurfaceAppearance 23 | — | — |
| AK-12 | SurfaceAppearance 14 | — | — |
| Sd.Kfz. 251 | — | 7 | — |
| M113 | — | 4 | — |
| MT-LB | — | 20 | — |
| BTR-70 | — | 5 | — |
| BMP-1 | — | 40 | — |
| BTR-80 | — | 11 | — |
| BMP-2 | — | 5 | — |
| BMP-3 | — | 18 | — |
| Panzer II | Decal 1 | — | — |
| T-55 | — | 5 | — |
| T-72 | — | 5 | — |
| T-80U | — | 3 | — |
| Challenger 2 | SurfaceAppearance 10 | 4 | — |
| Leopard 2A7 | — | 477 | — |
| T-90M | Texture 21 | — | — |
| Grille Ausf. M | Decal 1 | 16 | — |
| M7 Priest | — | 15 | — |
| SU-122 | Decal 4 | — | — |
| 2S3M Akatsiya | — | 28 | — |
| Type 75 | — | 28 | — |
| 2S7 Pion | — | 26 | — |
| 2S9 Nona | — | 11 | — |
| G6 Rhino | — | 6 | — |
| 2S19 Msta-S | SurfaceAppearance 2 | 43 | — |
| M109 Paladin | Decal 5 | — | Script 2 |
| PzH 2000 | — | 29 | — |
| K9 Thunder | BillboardGui 1, Decal 65 | — | LocalScript (require) 2, Script 6, Script (require) 2 |
| AH-1 Cobra | — | 1 | — |
| AH-6 Little Bird | Decal 4, SurfaceGui 2 | — | Script 4 |
| Ka-50 | Decal 1 | 25 | — |
| Ka-52 | Decal 4 | — | — |
| BM-13 Katyusha | Decal 13 | — | — |
| BM-21 Grad | BillboardGui 1, Decal 1 | 53 | LocalScript 6, LocalScript (require) 4, ModuleScript 6, Script 10, Script (require) 4 |
| M113 TOW | — | 26 | — |
| BM-30 Smerch | — | 2 | — |
| Patriot | — | 3 | — |
| Iskander | — | 2 | — |
| S-400 | Part 1, SurfaceGui 1 | 8 | — |
| RMAR | Decal 1 | — | — |
| P-18 | — | 1 | — |
| Parol-4 IFF | — | 1 | — |
| Type 03 레이더차 | — | 291 | — |
| Akizuki | Decal 11 | 4 | — |
| USS Gearing | Decal 1 | — | — |
| Bismarck | Decal 4 | — | — |
| Yamato | — | 1 | — |
| USS Enterprise CV-6 | Decal 1 | 3 | — |
| USS Midway | — | 34 | — |
| B-17 Flying Fortress | Decal 2 | — | Script 14 |
| Ar 234 | — | 23 | — |
| Tu-95 | — | 1 | — |
| B-21 Raider | — | 268 | ModuleScript 1, Script (require) 1 |
| Fokker Dr.I | Decal 8 | — | — |
| P-51 Mustang | Decal 2 | — | — |
| MiG-15 | — | 2 | — |
| MiG-21 | SurfaceAppearance 1 | — | — |
| F-14 Tomcat | — | 1 | — |
| F-16C Fighting Falcon | — | 1 | — |
| Rafale | — | 24 | LocalScript 2, Script 10 |
| F-35A Lightning II | SurfaceAppearance 17 | — | — |
| J-20 | Decal 1 | 3 | ModuleScript 1, Script 2, Script (require) 3 |

RMAR의 `Model.Brick.Decal` 로고를 제거했다. S-400의 표지판 SurfaceGui와 뒤판도 제거했다.
MT-LB 외형은 Studio에서 참조 메시 `473126439`를 가져오지 못해 보류했다. 보류된 에셋 ID는 위 원본 목록의 같은 장비 행에서 확인할 수 있다.

## 후속 작업 전 보류 93종 분류

장비마다 이전 적용 검사의 주된 보류 사유를 한 가지 기록했다. 가져오기 실패에는 모델의 참조 메시 로딩, 삼각형 확인 및 단일 차체 추출에 실패한 경우를 포함한다. 파트 수와 로고·표식만으로 보류된 모델은 이 시점에 없었다.

| 사유 | 수 | 장비 |
|---|---:|---|
| 비율 차이 | 45 | `Eq_Rifle_01` Mosin–Nagant (72.8%)<br>`Eq_Rifle_02` Lee–Enfield (42.1%)<br>`Eq_Rifle_04` M1 Garand (30.1%)<br>`Eq_Rifle_11` AUG (36.2%)<br>`Eq_Rifle_12` M4A1 (78.7%)<br>`Eq_Rifle_13` G36 (40.1%)<br>`Eq_Apc_03` BTR-152 (43.4%)<br>`Eq_Apc_10` BMP-2 (41.4%)<br>`Eq_Apc_11` LAV-25 (30.2%)<br>`Eq_Tank_01` Renault FT (44.5%)<br>`Eq_Tank_02` Panzer II (47.6%)<br>`Eq_Tank_03` M4 Sherman (33.5%)<br>`Eq_Tank_04` T-34-85 (34.6%)<br>`Eq_Tank_06` Centurion (30.1%)<br>`Eq_Tank_07` T-55 (45.3%)<br>`Eq_Tank_09` T-72 (48.9%)<br>`Eq_Artillery_11` G6 Rhino (31.5%)<br>`Eq_Artillery_15` K9 Thunder (45.0%)<br>`Eq_Helicopter_03` UH-1 Huey (58.5%)<br>`Eq_Helicopter_05` AH-1 Cobra (40.7%)<br>`Eq_Helicopter_06` AH-6 Little Bird (73.6%)<br>`Eq_Launcher_03` Scud (40.3%)<br>`Eq_Launcher_08` HIMARS (50.8%)<br>`Eq_Launcher_09` Iskander (30.7%)<br>`Eq_Launcher_10` S-400 (45.2%)<br>`Eq_Radar_01` RMAR (38.1%) · 로고 데칼 제거<br>`Eq_Radar_05` S-300PMU1 레이더차 (57.8%)<br>`Eq_Ship_01` USS Fletcher (38.1%)<br>`Eq_Ship_02` Akizuki (49.2%)<br>`Eq_Ship_03` USS Allen M. Sumner (36.8%)<br>`Eq_Ship_04` USS Gearing (39.8%)<br>`Eq_Ship_05` Arleigh Burke급 (55.8%)<br>`Eq_Ship_07` HMS King George V (49.2%)<br>`Eq_Ship_08` Bismarck (47.8%)<br>`Eq_Ship_09` Yamato (40.3%)<br>`Eq_Ship_11` USS Enterprise CV-6 (51.6%)<br>`Eq_Ship_15` USS Nimitz (48.2%)<br>`Eq_Bomber_06` Avro Lancaster (93.8%)<br>`Eq_Bomber_15` B-2 Spirit (35.7%)<br>`Eq_Fighter_01` Sopwith Camel (66.7%)<br>`Eq_Fighter_06` P-51 Mustang (83.2%)<br>`Eq_Fighter_09` F-86 Sabre (77.1%)<br>`Eq_Fighter_10` MiG-21 (72.1%)<br>`Eq_Fighter_11` F-4 Phantom (87.4%)<br>`Eq_Fighter_12` F-5E Tiger II (78.4%) |
| 삼각형 초과 | 23 | `Eq_Rifle_05` StG 44<br>`Eq_Rifle_06` AK-47<br>`Eq_Rifle_08` G3A3<br>`Eq_Rifle_10` AK-74<br>`Eq_Rifle_14` HK416A5<br>`Eq_Rifle_15` AK-12<br>`Eq_Apc_08` BMP-1<br>`Eq_Tank_08` Leopard 1<br>`Eq_Artillery_01` Grille Ausf. M<br>`Eq_Artillery_07` 2S3M Akatsiya<br>`Eq_Artillery_08` Type 75<br>`Eq_Artillery_12` 2S19 Msta-S<br>`Eq_Artillery_14` PzH 2000<br>`Eq_Helicopter_14` AH-1Z Viper<br>`Eq_Helicopter_15` Ka-52<br>`Eq_Launcher_01` BM-13 Katyusha<br>`Eq_Launcher_04` M113 TOW<br>`Eq_Radar_02` P-18<br>`Eq_Radar_03` Parol-4 IFF<br>`Eq_Ship_12` USS Midway<br>`Eq_Bomber_14` Tu-160<br>`Eq_Fighter_16` Su-35<br>`Eq_Fighter_18` F-35A Lightning II |
| 파트 수 | 0 | — |
| 로고·표식 | 0 | — |
| 가져오기 실패 | 8 | `Eq_Apc_06` MT-LB (참조 메시 로딩 실패)<br>`Eq_Tank_12` Challenger 2 (삼각형 확인 실패)<br>`Eq_Tank_14` Leopard 2A7 (삼각형 확인 실패)<br>`Eq_Launcher_02` BM-21 Grad (삼각형 확인 실패)<br>`Eq_Launcher_07` Patriot (단일 차체 추출 실패)<br>`Eq_Radar_04` Type 03 레이더차 (삼각형 확인 실패)<br>`Eq_Bomber_02` Gotha G.IV (삼각형 확인 실패)<br>`Eq_Bomber_16` B-21 Raider (삼각형 확인 실패) |
| 편성안 보류 | 17 | `Eq_Rifle_16` XM7<br>`Eq_Apc_12` Stryker<br>`Eq_Apc_14` CV9030<br>`Eq_Apc_15` Puma<br>`Eq_Tank_13` Type 10<br>`Eq_Artillery_05` Bandkanon 1C<br>`Eq_Artillery_06` 2S1 Gvozdika<br>`Eq_Helicopter_01` Mi-4<br>`Eq_Helicopter_02` OH-6 Cayuse<br>`Eq_Helicopter_04` Mi-8<br>`Eq_Helicopter_08` Ka-29<br>`Eq_Helicopter_11` Mi-28 Havoc<br>`Eq_Helicopter_12` EC-665 Tiger<br>`Eq_Ship_13` USS Forrestal<br>`Eq_Ship_14` USS John F. Kennedy CV-67<br>`Eq_Bomber_10` B-52 Stratofortress<br>`Eq_Bomber_13` B-1 Lancer |
| **합계** | **93** | |

## 외형 파트 상한 적용

같은 재질·색의 작은 장식을 줄인 외형은 8종이다. 경계에 닿는 파트와 고유 외관은 남겼다. 기존 적용 외형 49종이 모두 상한 안에 들었다.

| 장비 | 정리 전 BasePart | 정리 후 BasePart |
|---|---:|---:|
| M3 Half-track | 211 | 150 |
| M109 Paladin | 517 | 150 |
| B-29 Superfortress | 1,049 | 150 |
| HMS Warspite | 325 | 300 |
| USS Iowa | 1,307 | 300 |
| Tiger I | 230 | 150 |
| M1A2 Abrams | 166 | 150 |
| T-90M | 1,119 | 150 |

## 차체 비율 재검사

종류별 기준 경계의 각 축 0.6~1.5배에 들어오는 균일 배율을 적용했다. 레이더 기준 크기는 안테나를 포함해 9×10×18 studs, 미사일·로켓 발사차량은 8×6×18 studs로 잡았다. 다른 장비는 기존 차체와 부품의 경계를 기준으로 했다.
이전 비율 보류 45종 중 21종의 외형을 복원했다. 복원 외형 21종의 메시 로딩과 외형 파트 상한을 확인했다. RMAR는 로고 데칼을 제거한 사본을 적용했다.

| 종류 | 적용 전→후 | 보류 전→후 |
|---|---:|---:|
| 소총 | 3 → 7 | 13 → 9 |
| 장갑차 | 7 → 9 | 8 → 6 |
| 전차 | 4 → 7 | 11 → 8 |
| 자주포 | 6 → 7 | 9 → 8 |
| 헬리콥터 | 4 → 5 | 11 → 10 |
| 미사일·로켓 발사차량 | 2 → 5 | 8 → 5 |
| 레이더 차량 | 0 → 2 | 5 → 3 |
| 함선 | 2 → 6 | 13 → 9 |
| 폭격기 | 9 → 10 | 7 → 6 |
| 전투기 | 12 → 12 | 8 → 8 |
| **전체** | **49 → 70** | **93 → 72** |

| 이전 비율 보류 장비 | 재검사 | 적용 경계 X×Y×Z (studs) | BasePart | 게임 외형 |
|---|---|---:|---:|---|
| Mosin–Nagant | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | Lee–Enfield |
| Lee–Enfield | 적용 | 0.24 × 0.85 × 4.71 | 15 | Lee–Enfield |
| M1 Garand | 적용 | 0.28 × 0.76 × 4.16 | 5 | M1 Garand |
| AUG | 적용 | 0.26 × 1.09 × 3.14 | 13 | AUG |
| M4A1 | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | G36 |
| G36 | 적용 | 0.56 × 0.75 × 1.92 | 30 | G36 |
| BTR-152 | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | M3 Half-track |
| BMP-2 | 적용 | 6.00 × 8.68 × 13.23 | 7 | BMP-2 |
| LAV-25 | 적용 | 6.98 × 7.81 × 17.70 | 1 | LAV-25 |
| Renault FT | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| Panzer II | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | M4 Sherman |
| M4 Sherman | 적용 | 6.65 × 6.68 × 13.19 | 22 | M4 Sherman |
| T-34-85 | 적용 | 6.54 × 6.73 × 16.18 | 19 | T-34-85 |
| Centurion | 적용 | 6.99 × 5.92 × 20.82 | 8 | Centurion |
| T-55 | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | Centurion |
| T-72 | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | T-80U |
| G6 Rhino | 적용 | 6.85 × 9.20 × 19.15 | 7 | G6 Rhino |
| K9 Thunder | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| UH-1 Huey | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| AH-1 Cobra | 적용 | 9.60 × 6.33 × 27.07 | 1 | AH-1 Cobra |
| AH-6 Little Bird | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | AH-1 Cobra |
| Scud | 적용 | 5.18 × 8.12 × 17.70 | 124 | Scud |
| HIMARS | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | Iskander |
| Iskander | 적용 | 6.42 × 6.65 × 21.55 | 47 | Iskander |
| S-400 | 적용 | 5.17 × 6.88 × 24.37 | 8 | S-400 |
| RMAR | 적용 | 7.69 × 11.45 × 19.56 | 93 | RMAR |
| S-300PMU1 레이더차 | 적용 | 5.55 × 13.83 × 19.75 | 62 | S-300PMU1 레이더차 |
| USS Fletcher | 적용 | 12.38 × 19.70 × 124.28 | 294 | USS Fletcher |
| Akizuki | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | USS Fletcher |
| USS Allen M. Sumner | 적용 | 12.65 × 20.52 × 96.52 | 264 | USS Allen M. Sumner |
| USS Gearing | 적용 | 12.04 × 20.97 × 89.19 | 300 | USS Gearing |
| Arleigh Burke급 | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| HMS King George V | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | HMS Warspite |
| Bismarck | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | HMS Warspite |
| Yamato | 적용 | 15.60 × 21.16 × 104.25 | 1 | Yamato |
| USS Enterprise CV-6 | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| USS Nimitz | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| Avro Lancaster | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | He 111 |
| B-2 Spirit | 적용 | 37.99 × 4.50 × 48.13 | 30 | B-2 Spirit |
| Sopwith Camel | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | Fokker Dr.I |
| P-51 Mustang | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | P-40 Warhawk |
| F-86 Sabre | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | Me 262 |
| MiG-21 | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| F-4 Phantom | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |
| F-5E Tiger II | 보류 · 균일 배율로 축별 범위 충족 불가 | — | — | 플레이스홀더 |

## Studio 외형·크기·좌석 점검 (142종)

- Studio 서버와 클라이언트 2명에서 142종을 하나씩 생성했다. 가까운 화면과 먼 화면에서 모두 표시 가능한 파트가 1개 이상이었다(142/142). 자체 모델 70종, 같은 단계 모델 44종, 회색 차체 또는 회색 무기 28종이다.
- 소총 16종은 손에 드는 모델로 확인했다. 차량은 약 55/460 studs에서 확인했다. 파트 표시 여부를 검사했으며 모델의 방향, 텍스처와 탑승 위치는 눈으로 확인할 항목이다.
- 길이는 대표 형식의 임시값이다. 1 stud = 0.28 m, 함선은 추가로 0.4배를 적용한다. 정확한 형식별 길이를 확인하지 못한 8종은 기존 기준 크기를 사용한다. 대표 출처는 [미 공군 F-22](https://www.jble.af.mil/Portals/46/F-22%20Fact%20Sheet.pdf), [미 공군 F-35A](https://www.eielson.af.mil/About-Us/Fact-Sheets/Display/Article/3591523/f-35-lightning-ii/), [미 해군 Fletcher](https://www.history.navy.mil/research/histories/ship-histories/danfs/f/fletcher.html), [Boeing AH-64](https://www.boeing.com/defense/military-rotorcraft/ah-64-apache)다.
- 저장소 원본 4종과 기존 Studio 가져오기 보관본에서 Seat/VehicleSeat를 찾지 못했다. 차량 126종은 기준 차체의 좌석 위치를 크기에 맞춰 쓰며 모두 보정 대상이다. 새로 가져오는 모델은 정리하기 전에 원본 좌석 위치·방향을 기록할 수 있다.
- 보정 모드에서 M4 Sherman의 회전·크기·좌석 미리보기 및 Output의 Config 형식 출력을 확인했다.
- 예산 재계산 결과는 차량 2,876/3,000(96%), 전체 20,559/40,000(51%)이다.

| 장비 ID | 장비 | 기준 길이(m) | 가까운 외형 출처 | 근거리 파트 | 원거리 파트 | 좌석 |
|---|---|---:|---|---:|---:|---|
| `Eq_Rifle_01` | Mosin–Nagant | 1.232 | Lee–Enfield | 15 | 15 | 해당 없음 |
| `Eq_Rifle_02` | Lee–Enfield | 1.13 | 자체 모델 | 15 | 15 | 해당 없음 |
| `Eq_Rifle_03` | Kar98k | 1.11 | 자체 모델 | 6 | 6 | 해당 없음 |
| `Eq_Rifle_04` | M1 Garand | 1.107 | 자체 모델 | 5 | 5 | 해당 없음 |
| `Eq_Rifle_05` | StG 44 | 0.94 | FN FAL | 6 | 6 | 해당 없음 |
| `Eq_Rifle_06` | AK-47 | 0.87 | FN FAL | 6 | 6 | 해당 없음 |
| `Eq_Rifle_07` | FN FAL | 1.09 | 자체 모델 | 6 | 6 | 해당 없음 |
| `Eq_Rifle_08` | G3A3 | 1.025 | FN FAL | 6 | 6 | 해당 없음 |
| `Eq_Rifle_09` | M16A1 | 0.986 | 자체 모델 | 12 | 12 | 해당 없음 |
| `Eq_Rifle_10` | AK-74 | 0.94 | M16A1 | 12 | 12 | 해당 없음 |
| `Eq_Rifle_11` | AUG | 0.79 | 자체 모델 | 13 | 13 | 해당 없음 |
| `Eq_Rifle_12` | M4A1 | 0.838 | G36 | 15 | 8 | 해당 없음 |
| `Eq_Rifle_13` | G36 | 0.999 | 자체 모델 | 21 | 9 | 해당 없음 |
| `Eq_Rifle_14` | HK416A5 | 0.893 | 회색 무기 | 1 | 1 | 해당 없음 |
| `Eq_Rifle_15` | AK-12 | 0.94 | 회색 무기 | 1 | 1 | 해당 없음 |
| `Eq_Rifle_16` | XM7 | 0.914 | 회색 무기 | 1 | 1 | 해당 없음 |
| `Eq_Apc_01` | M3 Half-track | 6.18 | 자체 모델 | 150 | 7 | 보정 필요 |
| `Eq_Apc_02` | Sd.Kfz. 251 | 5.8 | 자체 모델 | 7 | 7 | 보정 필요 |
| `Eq_Apc_03` | BTR-152 | 6.55 | M3 Half-track | 150 | 7 | 보정 필요 |
| `Eq_Apc_04` | M113 | 4.86 | 자체 모델 | 4 | 7 | 보정 필요 |
| `Eq_Apc_05` | BTR-60 | 7.56 | 자체 모델 | 142 | 7 | 보정 필요 |
| `Eq_Apc_06` | MT-LB | 6.45 | M113 | 4 | 7 | 보정 필요 |
| `Eq_Apc_07` | BTR-70 | 7.535 | 자체 모델 | 5 | 7 | 보정 필요 |
| `Eq_Apc_08` | BMP-1 | 6.735 | BTR-70 | 5 | 7 | 보정 필요 |
| `Eq_Apc_09` | BTR-80 | 7.65 | 자체 모델 | 11 | 7 | 보정 필요 |
| `Eq_Apc_10` | BMP-2 | 6.735 | 자체 모델 | 7 | 7 | 보정 필요 |
| `Eq_Apc_11` | LAV-25 | 6.39 | 자체 모델 | 1 | 7 | 보정 필요 |
| `Eq_Apc_12` | Stryker | 6.95 | LAV-25 | 1 | 7 | 보정 필요 |
| `Eq_Apc_13` | BMP-3 | 7.14 | 자체 모델 | 20 | 7 | 보정 필요 |
| `Eq_Apc_14` | CV9030 | 6.55 | BMP-3 | 20 | 7 | 보정 필요 |
| `Eq_Apc_15` | Puma | 7.6 | BMP-3 | 20 | 7 | 보정 필요 |
| `Eq_Tank_01` | Renault FT | 5.0 | 회색 차체 | 4 | 4 | 보정 필요 |
| `Eq_Tank_02` | Panzer II | 4.81 | M4 Sherman | 22 | 4 | 보정 필요 |
| `Eq_Tank_03` | M4 Sherman | 5.84 | 자체 모델 | 22 | 4 | 보정 필요 |
| `Eq_Tank_04` | T-34-85 | 6.1 | 자체 모델 | 19 | 4 | 보정 필요 |
| `Eq_Tank_05` | Tiger I | 6.316 | 자체 모델 | 150 | 4 | 보정 필요 |
| `Eq_Tank_06` | Centurion | 7.6 | 자체 모델 | 8 | 4 | 보정 필요 |
| `Eq_Tank_07` | T-55 | 6.2 | Centurion | 8 | 4 | 보정 필요 |
| `Eq_Tank_08` | Leopard 1 | 7.09 | Centurion | 8 | 4 | 보정 필요 |
| `Eq_Tank_09` | T-72 | 6.95 | T-80U | 3 | 4 | 보정 필요 |
| `Eq_Tank_10` | T-80U | 7.01 | 자체 모델 | 3 | 4 | 보정 필요 |
| `Eq_Tank_11` | M1A2 Abrams | 7.93 | 자체 모델 | 150 | 4 | 보정 필요 |
| `Eq_Tank_12` | Challenger 2 | 8.3 | T-80U | 3 | 4 | 보정 필요 |
| `Eq_Tank_13` | Type 10 | 9.42 | T-90M | 150 | 4 | 보정 필요 |
| `Eq_Tank_14` | Leopard 2A7 | 10.97 | T-90M | 150 | 4 | 보정 필요 |
| `Eq_Tank_15` | T-90M | 9.53 | 자체 모델 | 150 | 4 | 보정 필요 |
| `Eq_Artillery_01` | Grille Ausf. M | 4.95 | M7 Priest | 15 | 3 | 보정 필요 |
| `Eq_Artillery_02` | M7 Priest | 6.02 | 자체 모델 | 15 | 3 | 보정 필요 |
| `Eq_Artillery_03` | SU-122 | 6.95 | 자체 모델 | 110 | 3 | 보정 필요 |
| `Eq_Artillery_04` | ISU-152 | 9.18 | 자체 모델 | 5 | 3 | 보정 필요 |
| `Eq_Artillery_05` | Bandkanon 1C | 11.0 | 회색 차체 | 3 | 3 | 보정 필요 |
| `Eq_Artillery_06` | 2S1 Gvozdika | 7.26 | 회색 차체 | 3 | 3 | 보정 필요 |
| `Eq_Artillery_07` | 2S3M Akatsiya | 7.76 | 회색 차체 | 3 | 3 | 보정 필요 |
| `Eq_Artillery_08` | Type 75 | 7.79 | 회색 차체 | 3 | 3 | 보정 필요 |
| `Eq_Artillery_09` | 2S7 Pion | 13.1 | 자체 모델 | 26 | 3 | 보정 필요 |
| `Eq_Artillery_10` | 2S9 Nona | 6.02 | 자체 모델 | 11 | 3 | 보정 필요 |
| `Eq_Artillery_11` | G6 Rhino | 10.4 | 자체 모델 | 7 | 3 | 보정 필요 |
| `Eq_Artillery_12` | 2S19 Msta-S | 11.92 | G6 Rhino | 7 | 3 | 보정 필요 |
| `Eq_Artillery_13` | M109 Paladin | 9.12 | 자체 모델 | 150 | 3 | 보정 필요 |
| `Eq_Artillery_14` | PzH 2000 | 11.67 | 회색 차체 | 3 | 3 | 보정 필요 |
| `Eq_Artillery_15` | K9 Thunder | 12.0 | 회색 차체 | 3 | 3 | 보정 필요 |
| `Eq_Helicopter_01` | Mi-4 | 16.79 | 회색 차체 | 6 | 6 | 보정 필요 |
| `Eq_Helicopter_02` | OH-6 Cayuse | 7.49 | 회색 차체 | 6 | 6 | 보정 필요 |
| `Eq_Helicopter_03` | UH-1 Huey | 12.69 | 회색 차체 | 6 | 6 | 보정 필요 |
| `Eq_Helicopter_04` | Mi-8 | 18.17 | 회색 차체 | 6 | 6 | 보정 필요 |
| `Eq_Helicopter_05` | AH-1 Cobra | 13.59 | 자체 모델 | 1 | 6 | 보정 필요 |
| `Eq_Helicopter_06` | AH-6 Little Bird | 7.62 | AH-1 Cobra | 1 | 6 | 보정 필요 |
| `Eq_Helicopter_07` | Mi-24 Hind | 17.51 | 자체 모델 | 1 | 6 | 보정 필요 |
| `Eq_Helicopter_08` | Ka-29 | 11.3 | AH-1 Cobra | 1 | 6 | 보정 필요 |
| `Eq_Helicopter_09` | AH-64 Apache | 14.7 | 자체 모델 | 22 | 6 | 보정 필요 |
| `Eq_Helicopter_10` | Ka-50 | 13.53 | 자체 모델 | 38 | 6 | 보정 필요 |
| `Eq_Helicopter_11` | Mi-28 Havoc | 17.01 | AH-64 Apache | 22 | 6 | 보정 필요 |
| `Eq_Helicopter_12` | EC-665 Tiger | 13.85 | Mi-35 | 16 | 6 | 보정 필요 |
| `Eq_Helicopter_13` | Mi-35 | 17.49 | 자체 모델 | 16 | 6 | 보정 필요 |
| `Eq_Helicopter_14` | AH-1Z Viper | 13.87 | 회색 차체 | 6 | 6 | 보정 필요 |
| `Eq_Helicopter_15` | Ka-52 | 13.53 | 회색 차체 | 6 | 6 | 보정 필요 |
| `Eq_Launcher_01` | BM-13 Katyusha | 6.1 | 회색 차체 | 4 | 4 | 보정 필요 |
| `Eq_Launcher_02` | BM-21 Grad | 7.35 | Scud | 124 | 4 | 보정 필요 |
| `Eq_Launcher_03` | Scud | 13.36 | 자체 모델 | 124 | 4 | 보정 필요 |
| `Eq_Launcher_04` | M113 TOW | 4.86 | Scud | 124 | 4 | 보정 필요 |
| `Eq_Launcher_05` | M270 MLRS | 6.97 | 자체 모델 | 77 | 4 | 보정 필요 |
| `Eq_Launcher_06` | BM-30 Smerch | 12.37 | 자체 모델 | 2 | 4 | 보정 필요 |
| `Eq_Launcher_07` | Patriot | 미확인 | M270 MLRS | 77 | 4 | 보정 필요 |
| `Eq_Launcher_08` | HIMARS | 7.0 | Iskander | 47 | 4 | 보정 필요 |
| `Eq_Launcher_09` | Iskander | 13.07 | 자체 모델 | 47 | 4 | 보정 필요 |
| `Eq_Launcher_10` | S-400 | 12.0 | 자체 모델 | 8 | 4 | 보정 필요 |
| `Eq_Radar_01` | RMAR | 미확인 | 자체 모델 | 93 | 2 | 보정 필요 |
| `Eq_Radar_02` | P-18 | 미확인 | 회색 차체 | 2 | 2 | 보정 필요 |
| `Eq_Radar_03` | Parol-4 IFF | 미확인 | 회색 차체 | 2 | 2 | 보정 필요 |
| `Eq_Radar_04` | Type 03 레이더차 | 미확인 | S-300PMU1 레이더차 | 62 | 2 | 보정 필요 |
| `Eq_Radar_05` | S-300PMU1 레이더차 | 미확인 | 자체 모델 | 62 | 2 | 보정 필요 |
| `Eq_Ship_01` | USS Fletcher | 114.681 | 자체 모델 | 294 | 6 | 보정 필요 |
| `Eq_Ship_02` | Akizuki | 134.2 | USS Fletcher | 294 | 6 | 보정 필요 |
| `Eq_Ship_03` | USS Allen M. Sumner | 114.76 | 자체 모델 | 264 | 6 | 보정 필요 |
| `Eq_Ship_04` | USS Gearing | 119.02 | 자체 모델 | 300 | 6 | 보정 필요 |
| `Eq_Ship_05` | Arleigh Burke급 | 155.3 | 회색 차체 | 6 | 6 | 보정 필요 |
| `Eq_Ship_06` | HMS Warspite | 196.8 | 자체 모델 | 300 | 6 | 보정 필요 |
| `Eq_Ship_07` | HMS King George V | 227.1 | HMS Warspite | 300 | 6 | 보정 필요 |
| `Eq_Ship_08` | Bismarck | 251 | HMS Warspite | 300 | 6 | 보정 필요 |
| `Eq_Ship_09` | Yamato | 263 | 자체 모델 | 1 | 6 | 보정 필요 |
| `Eq_Ship_10` | USS Iowa | 270.4 | 자체 모델 | 300 | 6 | 보정 필요 |
| `Eq_Ship_11` | USS Enterprise CV-6 | 251.4 | 회색 차체 | 13 | 13 | 보정 필요 |
| `Eq_Ship_12` | USS Midway | 295.1 | 회색 차체 | 13 | 13 | 보정 필요 |
| `Eq_Ship_13` | USS Forrestal | 325 | 회색 차체 | 13 | 13 | 보정 필요 |
| `Eq_Ship_14` | USS John F. Kennedy CV-67 | 320.6 | 회색 차체 | 13 | 13 | 보정 필요 |
| `Eq_Ship_15` | USS Nimitz | 332.8 | 회색 차체 | 13 | 13 | 보정 필요 |
| `Eq_Bomber_01` | Handley Page O/400 | 19.16 | 자체 모델 | 15 | 2 | 보정 필요 |
| `Eq_Bomber_02` | Gotha G.IV | 12.36 | Handley Page O/400 | 15 | 2 | 보정 필요 |
| `Eq_Bomber_03` | He 111 | 16.4 | 자체 모델 | 83 | 2 | 보정 필요 |
| `Eq_Bomber_04` | B-25 Mitchell | 16.13 | 자체 모델 | 76 | 2 | 보정 필요 |
| `Eq_Bomber_05` | B-17 Flying Fortress | 22.66 | 자체 모델 | 113 | 2 | 보정 필요 |
| `Eq_Bomber_06` | Avro Lancaster | 21.18 | He 111 | 83 | 2 | 보정 필요 |
| `Eq_Bomber_07` | B-29 Superfortress | 30.18 | 자체 모델 | 150 | 2 | 보정 필요 |
| `Eq_Bomber_08` | Ar 234 | 12.64 | 자체 모델 | 24 | 2 | 보정 필요 |
| `Eq_Bomber_09` | Il-28 | 17.65 | 자체 모델 | 62 | 2 | 보정 필요 |
| `Eq_Bomber_10` | B-52 Stratofortress | 48.5 | Tu-95 | 1 | 2 | 보정 필요 |
| `Eq_Bomber_11` | Tu-95 | 46.2 | 자체 모델 | 1 | 2 | 보정 필요 |
| `Eq_Bomber_12` | Tu-22M3 | 42.46 | 자체 모델 | 1 | 2 | 보정 필요 |
| `Eq_Bomber_13` | B-1 Lancer | 44.5 | Tu-95 | 1 | 2 | 보정 필요 |
| `Eq_Bomber_14` | Tu-160 | 54.1 | B-2 Spirit | 30 | 2 | 보정 필요 |
| `Eq_Bomber_15` | B-2 Spirit | 21.03 | 자체 모델 | 30 | 2 | 보정 필요 |
| `Eq_Bomber_16` | B-21 Raider | 미확인 | B-2 Spirit | 30 | 2 | 보정 필요 |
| `Eq_Fighter_01` | Sopwith Camel | 5.72 | Fokker Dr.I | 109 | 4 | 보정 필요 |
| `Eq_Fighter_02` | Fokker Dr.I | 5.77 | 자체 모델 | 109 | 4 | 보정 필요 |
| `Eq_Fighter_03` | P-40 Warhawk | 9.66 | 자체 모델 | 11 | 4 | 보정 필요 |
| `Eq_Fighter_04` | Bf 109 G-6 | 8.95 | 자체 모델 | 13 | 4 | 보정 필요 |
| `Eq_Fighter_05` | A6M5 Zero | 9.12 | 자체 모델 | 19 | 4 | 보정 필요 |
| `Eq_Fighter_06` | P-51 Mustang | 9.83 | P-40 Warhawk | 11 | 4 | 보정 필요 |
| `Eq_Fighter_07` | Me 262 | 10.6 | 자체 모델 | 53 | 4 | 보정 필요 |
| `Eq_Fighter_08` | MiG-15 | 10.08 | 자체 모델 | 2 | 4 | 보정 필요 |
| `Eq_Fighter_09` | F-86 Sabre | 11.43 | Me 262 | 53 | 4 | 보정 필요 |
| `Eq_Fighter_10` | MiG-21 | 15.76 | 회색 차체 | 4 | 4 | 보정 필요 |
| `Eq_Fighter_11` | F-4 Phantom | 19.2 | 회색 차체 | 4 | 4 | 보정 필요 |
| `Eq_Fighter_12` | F-5E Tiger II | 14.45 | 회색 차체 | 4 | 4 | 보정 필요 |
| `Eq_Fighter_13` | F-14 Tomcat | 19.1 | 자체 모델 | 1 | 4 | 보정 필요 |
| `Eq_Fighter_14` | F-16C Fighting Falcon | 15.06 | 자체 모델 | 1 | 4 | 보정 필요 |
| `Eq_Fighter_15` | Rafale | 15.27 | 자체 모델 | 27 | 4 | 보정 필요 |
| `Eq_Fighter_16` | Su-35 | 21.9 | F-14 Tomcat | 1 | 4 | 보정 필요 |
| `Eq_Fighter_17` | F-22 Raptor | 18.9 | 자체 모델 | 11 | 4 | 보정 필요 |
| `Eq_Fighter_18` | F-35A Lightning II | 15.7 | F-22 Raptor | 11 | 4 | 보정 필요 |
| `Eq_Fighter_19` | J-20 | 20.4 | 자체 모델 | 62 | 4 | 보정 필요 |
| `Eq_Fighter_20` | s-57 | 미확인 | 자체 모델 | 32 | 4 | 보정 필요 |

## 모델 단위 방향 보정

실제 외형 74개 중 **직접 보정 59개**, 자동 방향 적용 9개, 수동 저장 완료 6개다.
같은 외형을 사용하는 편성 장비는 보정값을 공유한다. 회색 외형은 집계에서 제외한다.

위의 142종 표는 외형 표시 점검 당시 기록이다. 밀폐 장비의 현재 보정 대상은 아래 목록을 따른다.

모델을 구성하는 파트의 경계와 재질로 방향을 판단한다. 한 덩어리로 합쳐진 메시는 내부 형상을 구분할 수 없으므로 검토 목록에 남길 수 있다.

| 모델 ID | 모델 이름 | 이 외형을 쓰는 장비 | 직접 보정 사유 |
|---|---|---|---|
| Eq_Apc_04 | M113 | M113, MT-LB | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Apc_10 | BMP-2 | BMP-2 | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Apc_11 | LAV-25 | LAV-25, Stryker | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Eq_Artillery_02 | M7 Priest | Grille Ausf. M, M7 Priest | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| Eq_Artillery_03 | SU-122 | SU-122 | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| Eq_Artillery_04 | ISU-152 | ISU-152 | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| Eq_Artillery_10 | 2S9 Nona | 2S9 Nona | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| Eq_Artillery_11 | G6 Rhino | G6 Rhino, 2S19 Msta-S | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| Eq_Artillery_13 | M109 Paladin | M109 Paladin | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| Eq_Bomber_01 | Handley Page O/400 | Handley Page O/400, Gotha G.IV | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Bomber_03 | He 111 | He 111, Avro Lancaster | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Bomber_04 | B-25 Mitchell | B-25 Mitchell | 앞쪽 단서가 서로 반대임 |
| Eq_Bomber_05 | B-17 Flying Fortress | B-17 Flying Fortress | 앞쪽 단서가 서로 반대임 |
| Eq_Bomber_07 | B-29 Superfortress | B-29 Superfortress | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Bomber_08 | Ar 234 | Ar 234 | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Bomber_09 | Il-28 | Il-28 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Bomber_11 | Tu-95 | B-52 Stratofortress, Tu-95, B-1 Lancer | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Bomber_12 | Tu-22M3 | Tu-22M3 | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Eq_Bomber_15 | B-2 Spirit | Tu-160, B-2 Spirit, B-21 Raider | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Fighter_02 | Fokker Dr.I | Sopwith Camel, Fokker Dr.I | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Fighter_03 | P-40 Warhawk | P-40 Warhawk, P-51 Mustang | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Fighter_04 | Bf 109 G-6 | Bf 109 G-6 | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Fighter_05 | A6M5 Zero | A6M5 Zero | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Fighter_07 | Me 262 | Me 262, F-86 Sabre | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Fighter_08 | MiG-15 | MiG-15 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Fighter_13 | F-14 Tomcat | F-14 Tomcat, Su-35 | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Fighter_14 | F-16C Fighting Falcon | F-16C Fighting Falcon | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Eq_Fighter_15 | Rafale | Rafale | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Fighter_17 | F-22 Raptor | F-22 Raptor, F-35A Lightning II | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Fighter_19 | J-20 | J-20 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Helicopter_02 | OH-6 Cayuse | Mi-4, OH-6 Cayuse, UH-1 Huey, Mi-8 | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Helicopter_05 | AH-1 Cobra | AH-1 Cobra, AH-6 Little Bird, Ka-29 | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Eq_Helicopter_07 | Mi-24 Hind | Mi-24 Hind | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Eq_Helicopter_09 | AH-64 Apache | AH-64 Apache, Mi-28 Havoc | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Helicopter_10 | Ka-50 | Ka-50 | 가장 긴 수평 축을 구분하기 어려움 |
| Eq_Helicopter_13 | Mi-35 | EC-665 Tiger, Mi-35 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Eq_Launcher_03 | Scud | BM-21 Grad, Scud, M113 TOW | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Launcher_05 | M270 MLRS | M270 MLRS, Patriot | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Launcher_06 | BM-30 Smerch | BM-30 Smerch | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Launcher_09 | Iskander | HIMARS, Iskander | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Launcher_10 | S-400 | S-400 | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Radar_01 | RMAR | RMAR | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Radar_05 | S-300PMU1 레이더차 | Type 03 레이더차, S-300PMU1 레이더차 | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Eq_Rifle_02 | Lee–Enfield | Mosin–Nagant, Lee–Enfield | 총열과 총구 쪽 폭으로 앞을 확인하기 어려움 |
| Eq_Rifle_03 | Kar98k | Kar98k | 총열과 총구 쪽 폭으로 앞을 확인하기 어려움 |
| Eq_Rifle_04 | M1 Garand | M1 Garand | 총열과 총구 쪽 폭으로 앞을 확인하기 어려움 |
| Eq_Rifle_07 | FN FAL | StG 44, AK-47, FN FAL, G3A3 | 총열과 총구 쪽 폭으로 앞을 확인하기 어려움 |
| Eq_Rifle_09 | M16A1 | M16A1, AK-74 | 총열과 총구 쪽 폭으로 앞을 확인하기 어려움 |
| Eq_Rifle_11 | AUG | AUG | 총열과 총구 쪽 폭으로 앞을 확인하기 어려움 |
| Eq_Rifle_13 | G36 | M4A1, G36 | 총열과 총구 쪽 폭으로 앞을 확인하기 어려움 |
| Eq_Ship_01 | USS Fletcher | USS Fletcher, Akizuki | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Eq_Ship_03 | USS Allen M. Sumner | USS Allen M. Sumner | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Eq_Ship_04 | USS Gearing | USS Gearing | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Eq_Ship_05 | Arleigh Burke급 | Arleigh Burke급 | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Eq_Ship_06 | HMS Warspite | HMS Warspite, HMS King George V, Bismarck | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Eq_Ship_09 | Yamato | Yamato | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Eq_Ship_15 | USS Nimitz | USS Forrestal, USS John F. Kennedy CV-67, USS Nimitz | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Eq_Tank_03 | M4 Sherman | Panzer II, M4 Sherman | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| Eq_Tank_10 | T-80U | T-72, T-80U, Challenger 2 | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |

## 캐릭터 기준 크기 재설정

Studio R15 실측 키 5.09375 studs를 1.75 m에 대응한다. 머리·몸통·팔다리만 재고 장신구를 제외했다. 이전 6.25 studs 기준에서 알려진 실제 길이 134종은 18.5% 줄었다. 실제 길이가 미확인인 8종은 표에 표시했다.

| 장비 | 실제 길이(m) | 이전 길이(studs) | 새 길이(studs) | 변화 |
| --- | --- | --- | --- | --- |
| Mosin–Nagant | 1.232 | 4.400 | 3.586 | -18.5% |
| Lee–Enfield | 1.130 | 4.036 | 3.289 | -18.5% |
| Kar98k | 1.110 | 3.964 | 3.231 | -18.5% |
| M1 Garand | 1.107 | 3.954 | 3.222 | -18.5% |
| StG 44 | 0.940 | 3.357 | 2.736 | -18.5% |
| AK-47 | 0.870 | 3.107 | 2.532 | -18.5% |
| FN FAL | 1.090 | 3.893 | 3.173 | -18.5% |
| G3A3 | 1.025 | 3.661 | 2.983 | -18.5% |
| M16A1 | 0.986 | 3.521 | 2.870 | -18.5% |
| AK-74 | 0.940 | 3.357 | 2.736 | -18.5% |
| AUG | 0.790 | 2.821 | 2.299 | -18.5% |
| M4A1 | 0.838 | 2.993 | 2.439 | -18.5% |
| G36 | 0.999 | 3.568 | 2.908 | -18.5% |
| HK416A5 | 0.893 | 3.189 | 2.599 | -18.5% |
| AK-12 | 0.940 | 3.357 | 2.736 | -18.5% |
| XM7 | 0.914 | 3.264 | 2.660 | -18.5% |
| M3 Half-track | 6.180 | 22.071 | 17.988 | -18.5% |
| Sd.Kfz. 251 | 5.800 | 20.714 | 16.882 | -18.5% |
| BTR-152 | 6.550 | 23.393 | 19.065 | -18.5% |
| M113 | 4.860 | 17.357 | 14.146 | -18.5% |
| BTR-60 | 7.560 | 27.000 | 22.005 | -18.5% |
| MT-LB | 6.450 | 23.036 | 18.774 | -18.5% |
| BTR-70 | 7.535 | 26.911 | 21.932 | -18.5% |
| BMP-1 | 6.735 | 24.054 | 19.604 | -18.5% |
| BTR-80 | 7.650 | 27.321 | 22.267 | -18.5% |
| BMP-2 | 6.735 | 24.054 | 19.604 | -18.5% |
| LAV-25 | 6.390 | 22.821 | 18.599 | -18.5% |
| Stryker | 6.950 | 24.821 | 20.229 | -18.5% |
| BMP-3 | 7.140 | 25.500 | 20.782 | -18.5% |
| CV9030 | 6.550 | 23.393 | 19.065 | -18.5% |
| Puma | 7.600 | 27.143 | 22.121 | -18.5% |
| Renault FT | 5.000 | 17.857 | 14.554 | -18.5% |
| Panzer II | 4.810 | 17.179 | 14.001 | -18.5% |
| M4 Sherman | 5.840 | 20.857 | 16.999 | -18.5% |
| T-34-85 | 6.100 | 21.786 | 17.755 | -18.5% |
| Tiger I | 6.316 | 22.557 | 18.384 | -18.5% |
| Centurion | 7.600 | 27.143 | 22.121 | -18.5% |
| T-55 | 6.200 | 22.143 | 18.046 | -18.5% |
| Leopard 1 | 7.090 | 25.321 | 20.637 | -18.5% |
| T-72 | 6.950 | 24.821 | 20.229 | -18.5% |
| T-80U | 7.010 | 25.036 | 20.404 | -18.5% |
| M1A2 Abrams | 7.930 | 28.321 | 23.082 | -18.5% |
| Challenger 2 | 8.300 | 29.643 | 24.159 | -18.5% |
| Type 10 | 9.420 | 33.643 | 27.419 | -18.5% |
| Leopard 2A7 | 10.970 | 39.179 | 31.931 | -18.5% |
| T-90M | 9.530 | 34.036 | 27.739 | -18.5% |
| Grille Ausf. M | 4.950 | 17.679 | 14.408 | -18.5% |
| M7 Priest | 6.020 | 21.500 | 17.523 | -18.5% |
| SU-122 | 6.950 | 24.821 | 20.229 | -18.5% |
| ISU-152 | 9.180 | 32.786 | 26.720 | -18.5% |
| Bandkanon 1C | 11.000 | 39.286 | 32.018 | -18.5% |
| 2S1 Gvozdika | 7.260 | 25.929 | 21.132 | -18.5% |
| 2S3M Akatsiya | 7.760 | 27.714 | 22.587 | -18.5% |
| Type 75 | 7.790 | 27.821 | 22.674 | -18.5% |
| 2S7 Pion | 13.100 | 46.786 | 38.130 | -18.5% |
| 2S9 Nona | 6.020 | 21.500 | 17.523 | -18.5% |
| G6 Rhino | 10.400 | 37.143 | 30.271 | -18.5% |
| 2S19 Msta-S | 11.920 | 42.571 | 34.696 | -18.5% |
| M109 Paladin | 9.120 | 32.571 | 26.546 | -18.5% |
| PzH 2000 | 11.670 | 41.679 | 33.968 | -18.5% |
| K9 Thunder | 12.000 | 42.857 | 34.929 | -18.5% |
| Mi-4 | 16.790 | 59.964 | 48.871 | -18.5% |
| OH-6 Cayuse | 7.490 | 26.750 | 21.801 | -18.5% |
| UH-1 Huey | 12.690 | 45.321 | 36.937 | -18.5% |
| Mi-8 | 18.170 | 64.893 | 52.888 | -18.5% |
| AH-1 Cobra | 13.590 | 48.536 | 39.557 | -18.5% |
| AH-6 Little Bird | 7.620 | 27.214 | 22.180 | -18.5% |
| Mi-24 Hind | 17.510 | 62.536 | 50.967 | -18.5% |
| Ka-29 | 11.300 | 40.357 | 32.891 | -18.5% |
| AH-64 Apache | 14.700 | 52.500 | 42.788 | -18.5% |
| Ka-50 | 13.530 | 48.321 | 39.382 | -18.5% |
| Mi-28 Havoc | 17.010 | 60.750 | 49.511 | -18.5% |
| EC-665 Tiger | 13.850 | 49.464 | 40.313 | -18.5% |
| Mi-35 | 17.490 | 62.464 | 50.908 | -18.5% |
| AH-1Z Viper | 13.870 | 49.536 | 40.372 | -18.5% |
| Ka-52 | 13.530 | 48.321 | 39.382 | -18.5% |
| BM-13 Katyusha | 6.100 | 21.786 | 17.755 | -18.5% |
| BM-21 Grad | 7.350 | 26.250 | 21.394 | -18.5% |
| Scud | 13.360 | 47.714 | 38.887 | -18.5% |
| M113 TOW | 4.860 | 17.357 | 14.146 | -18.5% |
| M270 MLRS | 6.970 | 24.893 | 20.288 | -18.5% |
| BM-30 Smerch | 12.370 | 44.179 | 36.006 | -18.5% |
| Patriot | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |
| HIMARS | 7.000 | 25.000 | 20.375 | -18.5% |
| Iskander | 13.070 | 46.679 | 38.043 | -18.5% |
| S-400 | 12.000 | 42.857 | 34.929 | -18.5% |
| RMAR | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |
| P-18 | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |
| Parol-4 IFF | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |
| Type 03 레이더차 | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |
| S-300PMU1 레이더차 | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |
| USS Fletcher | 114.681 | 163.830 | 133.521 | -18.5% |
| Akizuki | 134.200 | 191.714 | 156.247 | -18.5% |
| USS Allen M. Sumner | 114.760 | 163.943 | 133.613 | -18.5% |
| USS Gearing | 119.020 | 170.029 | 138.573 | -18.5% |
| Arleigh Burke급 | 155.300 | 221.857 | 180.814 | -18.5% |
| HMS Warspite | 196.800 | 281.143 | 229.131 | -18.5% |
| HMS King George V | 227.100 | 324.429 | 264.409 | -18.5% |
| Bismarck | 251.000 | 358.571 | 292.236 | -18.5% |
| Yamato | 263.000 | 375.714 | 306.207 | -18.5% |
| USS Iowa | 270.400 | 386.286 | 314.823 | -18.5% |
| USS Enterprise CV-6 | 251.400 | 359.143 | 292.701 | -18.5% |
| USS Midway | 295.100 | 421.571 | 343.581 | -18.5% |
| USS Forrestal | 325.000 | 464.286 | 378.393 | -18.5% |
| USS John F. Kennedy CV-67 | 320.600 | 458.000 | 373.270 | -18.5% |
| USS Nimitz | 332.800 | 475.429 | 387.474 | -18.5% |
| Handley Page O/400 | 19.160 | 68.429 | 55.769 | -18.5% |
| Gotha G.IV | 12.360 | 44.143 | 35.976 | -18.5% |
| He 111 | 16.400 | 58.571 | 47.736 | -18.5% |
| B-25 Mitchell | 16.130 | 57.607 | 46.950 | -18.5% |
| B-17 Flying Fortress | 22.660 | 80.929 | 65.957 | -18.5% |
| Avro Lancaster | 21.180 | 75.643 | 61.649 | -18.5% |
| B-29 Superfortress | 30.180 | 107.786 | 87.845 | -18.5% |
| Ar 234 | 12.640 | 45.143 | 36.791 | -18.5% |
| Il-28 | 17.650 | 63.036 | 51.374 | -18.5% |
| B-52 Stratofortress | 48.500 | 173.214 | 141.170 | -18.5% |
| Tu-95 | 46.200 | 165.000 | 134.475 | -18.5% |
| Tu-22M3 | 42.460 | 151.643 | 123.589 | -18.5% |
| B-1 Lancer | 44.500 | 158.929 | 129.527 | -18.5% |
| Tu-160 | 54.100 | 193.214 | 157.470 | -18.5% |
| B-2 Spirit | 21.030 | 75.107 | 61.212 | -18.5% |
| B-21 Raider | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |
| Sopwith Camel | 5.720 | 20.429 | 16.649 | -18.5% |
| Fokker Dr.I | 5.770 | 20.607 | 16.795 | -18.5% |
| P-40 Warhawk | 9.660 | 34.500 | 28.118 | -18.5% |
| Bf 109 G-6 | 8.950 | 31.964 | 26.051 | -18.5% |
| A6M5 Zero | 9.120 | 32.571 | 26.546 | -18.5% |
| P-51 Mustang | 9.830 | 35.107 | 28.612 | -18.5% |
| Me 262 | 10.600 | 37.857 | 30.854 | -18.5% |
| MiG-15 | 10.080 | 36.000 | 29.340 | -18.5% |
| F-86 Sabre | 11.430 | 40.821 | 33.269 | -18.5% |
| MiG-21 | 15.760 | 56.286 | 45.873 | -18.5% |
| F-4 Phantom | 19.200 | 68.571 | 55.886 | -18.5% |
| F-5E Tiger II | 14.450 | 51.607 | 42.060 | -18.5% |
| F-14 Tomcat | 19.100 | 68.214 | 55.595 | -18.5% |
| F-16C Fighting Falcon | 15.060 | 53.786 | 43.835 | -18.5% |
| Rafale | 15.270 | 54.536 | 44.447 | -18.5% |
| Su-35 | 21.900 | 78.214 | 63.745 | -18.5% |
| F-22 Raptor | 18.900 | 67.500 | 55.012 | -18.5% |
| F-35A Lightning II | 15.700 | 56.071 | 45.698 | -18.5% |
| J-20 | 20.400 | 72.857 | 59.379 | -18.5% |
| s-57 | 미확인 | 기존 기준 | 기존 기준 | 길이 자료 필요 |

## 포탑·포신 분리 검사

유형 기준 자동 검사 후보는 고유 모델 31개: 자동 적용 2개, 낮은 확신 29개다. 낮은 확신 후보 중 무장이 없는 Nimitz 공용 외형 1개를 제외하면 실제 직접 지정 대상은 28개다. 같은 외형을 쓰는 장비는 이 설정을 공유한다.

단일 메시 2개(LAV-25, Yamato)는 원본 부품 분리가 필요하다. 차량의 판정·체력·피해는 유지한다.

| 모델 ID | 모델 | 사용 장비 | 결과 | 사유 |
|---|---|---|---|---|
| Eq_Apc_01 | M3 Half-track | M3 Half-track, BTR-152 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Apc_02 | Sd.Kfz. 251 | Sd.Kfz. 251 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Apc_04 | M113 | M113, MT-LB | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Apc_05 | BTR-60 | BTR-60 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Apc_07 | BTR-70 | BTR-70, BMP-1 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Apc_09 | BTR-80 | BTR-80 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Apc_10 | BMP-2 | BMP-2 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Apc_11 | LAV-25 | LAV-25, Stryker | 포탑 지정 필요 | 단일 메시: 원본 포탑·포신 분리 필요 |
| Eq_Apc_13 | BMP-3 | BMP-3, CV9030, Puma | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Tank_03 | M4 Sherman | Panzer II, M4 Sherman | 자동 적용 | 독립 파트의 포탑 링·포신 경계 일치 |
| Eq_Tank_04 | T-34-85 | T-34-85 | 자동 적용 | 독립 파트의 포탑 링·포신 경계 일치 |
| Eq_Tank_05 | Tiger I | Tiger I | 포탑 지정 필요 | 포신 주변의 포탑 후보가 여럿: 회전 중심 직접 지정 |
| Eq_Tank_06 | Centurion | Centurion, T-55, Leopard 1 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Tank_10 | T-80U | T-72, T-80U, Challenger 2 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Tank_11 | M1A2 Abrams | M1A2 Abrams | 포탑 지정 필요 | 포신 주변의 포탑 후보가 여럿: 회전 중심 직접 지정 |
| Eq_Tank_15 | T-90M | Type 10, Leopard 2A7, T-90M | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Artillery_02 | M7 Priest | Grille Ausf. M, M7 Priest | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Artillery_03 | SU-122 | SU-122 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Artillery_04 | ISU-152 | ISU-152 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Artillery_09 | 2S7 Pion | 2S7 Pion | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Artillery_10 | 2S9 Nona | 2S9 Nona | 포탑 지정 필요 | 포신 주변의 포탑 후보가 여럿: 회전 중심 직접 지정 |
| Eq_Artillery_11 | G6 Rhino | G6 Rhino, 2S19 Msta-S | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Artillery_13 | M109 Paladin | M109 Paladin | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Ship_01 | USS Fletcher | USS Fletcher, Akizuki | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Ship_03 | USS Allen M. Sumner | USS Allen M. Sumner | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Ship_04 | USS Gearing | USS Gearing | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Ship_05 | Arleigh Burke급 | Arleigh Burke급 | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Ship_06 | HMS Warspite | HMS Warspite, HMS King George V, Bismarck | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Ship_09 | Yamato | Yamato | 포탑 지정 필요 | 단일 메시: 원본 포탑·포신 분리 필요 |
| Eq_Ship_10 | USS Iowa | USS Iowa | 포탑 지정 필요 | 분리된 포탑 링과 포신을 확실히 구분하지 못함 |
| Eq_Ship_15 | USS Nimitz | USS Forrestal, USS John F. Kennedy CV-67, USS Nimitz | 포탑 지정 불필요 | 현재 항모 규칙은 무장 없음. 방향 보정만 유지 |

## 소총 방향·손잡이 보정

| 모델 | 사용 장비 | 방향 | 손잡이 | 사유 |
|---|---|---|---|---|
| Lee–Enfield (Eq_Rifle_02) | Mosin–Nagant, Lee–Enfield | 180° 자동 | 직접 보정 | 방향 확인, 오른손 손잡이 위치 직접 지정 |
| Kar98k (Eq_Rifle_03) | Kar98k | 직접 보정 | 직접 보정 | 독립 총열·개머리 단서를 모두 확인하지 못함 |
| M1 Garand (Eq_Rifle_04) | M1 Garand | 직접 보정 | 직접 보정 | 독립 총열·개머리 단서를 모두 확인하지 못함 |
| FN FAL (Eq_Rifle_07) | StG 44, AK-47, FN FAL, G3A3 | 직접 보정 | 직접 보정 | 독립 총열·개머리 단서를 모두 확인하지 못함 |
| M16A1 (Eq_Rifle_09) | M16A1, AK-74 | 직접 보정 | 직접 보정 | 독립 총열·개머리 단서를 모두 확인하지 못함 |
| AUG (Eq_Rifle_11) | AUG | 직접 보정 | 직접 보정 | 독립 총열·개머리 단서를 모두 확인하지 못함 |
| G36 (Eq_Rifle_13) | M4A1, G36 | 직접 보정 | 직접 보정 | 독립 총열·개머리 단서를 모두 확인하지 못함 |
| AK-12 (Eq_Rifle_15) | HK416A5, AK-12, XM7 | 직접 보정 | 직접 보정 | 독립 총열·개머리 단서를 모두 확인하지 못함 |

## 장갑차 앞 방향 재검사 (피드백 2차)

차체 이동 방향(-Z) 화살표와 9개 고유 외형을 Studio 2인 환경에서 비교했다. 유리 하나만으로 운전석을 확정하던 로직을 제거하고 운전석 이름/전면 형상과 교차 확인한다. 다른 종류에도 같은 보수적 조건을 적용한다.

| 모델 | 확인한 단서 | 조치 |
|---|---|---|
| M3 / Eq_Apc_01 | 보닛·앞바퀴 | 모델 공통 180도 |
| Sd.Kfz.251 / Eq_Apc_02 | 운전실·앞바퀴 | 모델 공통 180도 |
| M113 / Eq_Apc_04 | 원본과 렌더 조립체 회전은 일치하나 형태 추가 확인 필요 | 직접 보정 유지, 임의 회전 안 함 |
| BTR-60 / Eq_Apc_05 | 전면 경사 | 잘못된 유리 자동 판정 대신 확인한 180도 |
| BTR-70 / Eq_Apc_07 | 운전실·전면 경사 | 모델 공통 180도 |
| BTR-80 / Eq_Apc_09 | 운전실·전면 경사 | 모델 공통 180도 |
| BMP-2 / Eq_Apc_10 | 포신과 차체 단서가 불확실 | 직접 보정 유지 |
| LAV-25 / Eq_Apc_11 | 차체 경사 앞부분이 이미 이동 방향 | 기존 0도 유지, 단일 메시 직접 보정 목록 유지 |
| BMP-3 / Eq_Apc_13 | 차체 전면·포신 | 모델 공통 180도 |

위 180도 보정은 수평 방향만 바꾸므로 길이·체력·가속·무장 피해는 유지한다. 충돌 상자·좌석·창문·무장 기준은 동일한 모델별 회전을 사용한다.

검증: Lune 방향·모델 공유 검사 통과. Studio 서버+2클라이언트에서 9개 모델의 회전값·복제를 확인하고 수정된 M3/Sd.Kfz.251 앞부분이 -Z 화살표와 일치함을 확인했다(2026-11-13 12:11 UTC, [APC-2P] COMPLETE).

## 피드백 2차 최종 외형 분류 (2026-11-13)

실제 보관 모델 70 → 74개. 같은 단계 대체 외형 포함 114 → 125종, 회색 플레이스홀더 28 → 17종. 아래 결과가 이전 시점의 표시 표보다 최신이다.

| 종류 | 전체 | 외형 적용 전→후 | 고유 모델 | 플레이스홀더 전→후 |
|---|---:|---:|---:|---:|
| Apc | 15 | 15 → 15 | 9 | 0 → 0 |
| Artillery | 15 | 9 → 9 | 7 | 6 → 6 |
| Bomber | 16 | 16 → 16 | 10 | 0 → 0 |
| Fighter | 20 | 17 → 17 | 12 | 3 → 3 |
| Helicopter | 15 | 9 → 13 | 6 | 6 → 2 |
| Launcher | 10 | 9 → 9 | 5 | 1 → 1 |
| Radar | 5 | 3 → 3 | 2 | 2 → 2 |
| Rifle | 16 | 13 → 16 | 8 | 3 → 0 |
| Ship | 15 | 9 → 13 | 8 | 6 → 2 |
| Tank | 15 | 14 → 14 | 7 | 1 → 1 |

원인 분류: (a) 검증된 모델 없음, (b) 거리/예산에 따른 외형 전환, (c) 가져오기 회전 문제, (d) 대체 연결 누락, (e) 회색 좌석 등 기본 부품 노출. Rojo 빌드에서 메시 데이터가 손실되는 사례와 대체 연결 누락은 이번 검사에서 발견하지 못했다. (c)의 10개는 원본과 일치하는 위쪽 축을 복원했다.

| 장비 | 현재 외형 | 원인·조치 | 근거리 / 원거리 표시 |
|---|---|---|---|
| Mosin–Nagant (Eq_Rifle_01) | Eq_Rifle_02 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| Lee–Enfield (Eq_Rifle_02) | Eq_Rifle_02 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| Kar98k (Eq_Rifle_03) | Eq_Rifle_03 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| M1 Garand (Eq_Rifle_04) | Eq_Rifle_04 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| StG 44 (Eq_Rifle_05) | Eq_Rifle_07 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| AK-47 (Eq_Rifle_06) | Eq_Rifle_07 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| FN FAL (Eq_Rifle_07) | Eq_Rifle_07 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| G3A3 (Eq_Rifle_08) | Eq_Rifle_07 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| M16A1 (Eq_Rifle_09) | Eq_Rifle_09 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| AK-74 (Eq_Rifle_10) | Eq_Rifle_09 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| AUG (Eq_Rifle_11) | Eq_Rifle_11 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| M4A1 (Eq_Rifle_12) | Eq_Rifle_13 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| G36 (Eq_Rifle_13) | Eq_Rifle_13 | 근접 회색 미재현; 손잡이/선택 저장 수정, 실제 외형 유지 | 2명 정상 / 2명 정상 |
| HK416A5 (Eq_Rifle_14) | Eq_Rifle_15 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| AK-12 (Eq_Rifle_15) | Eq_Rifle_15 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| XM7 (Eq_Rifle_16) | Eq_Rifle_15 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| M3 Half-track (Eq_Apc_01) | Eq_Apc_01 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Sd.Kfz. 251 (Eq_Apc_02) | Eq_Apc_02 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| BTR-152 (Eq_Apc_03) | Eq_Apc_01 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| M113 (Eq_Apc_04) | Eq_Apc_04 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| BTR-60 (Eq_Apc_05) | Eq_Apc_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| MT-LB (Eq_Apc_06) | Eq_Apc_04 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| BTR-70 (Eq_Apc_07) | Eq_Apc_07 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| BMP-1 (Eq_Apc_08) | Eq_Apc_07 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| BTR-80 (Eq_Apc_09) | Eq_Apc_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| BMP-2 (Eq_Apc_10) | Eq_Apc_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| LAV-25 (Eq_Apc_11) | Eq_Apc_11 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Stryker (Eq_Apc_12) | Eq_Apc_11 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| BMP-3 (Eq_Apc_13) | Eq_Apc_13 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| CV9030 (Eq_Apc_14) | Eq_Apc_13 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Puma (Eq_Apc_15) | Eq_Apc_13 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Renault FT (Eq_Tank_01) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| Panzer II (Eq_Tank_02) | Eq_Tank_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| M4 Sherman (Eq_Tank_03) | Eq_Tank_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| T-34-85 (Eq_Tank_04) | Eq_Tank_04 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Tiger I (Eq_Tank_05) | Eq_Tank_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Centurion (Eq_Tank_06) | Eq_Tank_06 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| T-55 (Eq_Tank_07) | Eq_Tank_06 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Leopard 1 (Eq_Tank_08) | Eq_Tank_06 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| T-72 (Eq_Tank_09) | Eq_Tank_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| T-80U (Eq_Tank_10) | Eq_Tank_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| M1A2 Abrams (Eq_Tank_11) | Eq_Tank_11 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Challenger 2 (Eq_Tank_12) | Eq_Tank_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Type 10 (Eq_Tank_13) | Eq_Tank_15 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Leopard 2A7 (Eq_Tank_14) | Eq_Tank_15 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| T-90M (Eq_Tank_15) | Eq_Tank_15 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Grille Ausf. M (Eq_Artillery_01) | Eq_Artillery_02 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| M7 Priest (Eq_Artillery_02) | Eq_Artillery_02 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| SU-122 (Eq_Artillery_03) | Eq_Artillery_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| ISU-152 (Eq_Artillery_04) | Eq_Artillery_04 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Bandkanon 1C (Eq_Artillery_05) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| 2S1 Gvozdika (Eq_Artillery_06) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| 2S3M Akatsiya (Eq_Artillery_07) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| Type 75 (Eq_Artillery_08) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| 2S7 Pion (Eq_Artillery_09) | Eq_Artillery_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| 2S9 Nona (Eq_Artillery_10) | Eq_Artillery_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| G6 Rhino (Eq_Artillery_11) | Eq_Artillery_11 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| 2S19 Msta-S (Eq_Artillery_12) | Eq_Artillery_11 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| M109 Paladin (Eq_Artillery_13) | Eq_Artillery_13 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| PzH 2000 (Eq_Artillery_14) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| K9 Thunder (Eq_Artillery_15) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| Mi-4 (Eq_Helicopter_01) | Eq_Helicopter_02 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| OH-6 Cayuse (Eq_Helicopter_02) | Eq_Helicopter_02 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| UH-1 Huey (Eq_Helicopter_03) | Eq_Helicopter_02 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| Mi-8 (Eq_Helicopter_04) | Eq_Helicopter_02 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| AH-1 Cobra (Eq_Helicopter_05) | Eq_Helicopter_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| AH-6 Little Bird (Eq_Helicopter_06) | Eq_Helicopter_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Mi-24 Hind (Eq_Helicopter_07) | Eq_Helicopter_07 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Ka-29 (Eq_Helicopter_08) | Eq_Helicopter_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| AH-64 Apache (Eq_Helicopter_09) | Eq_Helicopter_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Ka-50 (Eq_Helicopter_10) | Eq_Helicopter_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Mi-28 Havoc (Eq_Helicopter_11) | Eq_Helicopter_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| EC-665 Tiger (Eq_Helicopter_12) | Eq_Helicopter_13 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Mi-35 (Eq_Helicopter_13) | Eq_Helicopter_13 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| AH-1Z Viper (Eq_Helicopter_14) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| Ka-52 (Eq_Helicopter_15) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| BM-13 Katyusha (Eq_Launcher_01) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| BM-21 Grad (Eq_Launcher_02) | Eq_Launcher_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Scud (Eq_Launcher_03) | Eq_Launcher_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| M113 TOW (Eq_Launcher_04) | Eq_Launcher_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| M270 MLRS (Eq_Launcher_05) | Eq_Launcher_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| BM-30 Smerch (Eq_Launcher_06) | Eq_Launcher_06 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Patriot (Eq_Launcher_07) | Eq_Launcher_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| HIMARS (Eq_Launcher_08) | Eq_Launcher_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Iskander (Eq_Launcher_09) | Eq_Launcher_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| S-400 (Eq_Launcher_10) | Eq_Launcher_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| RMAR (Eq_Radar_01) | Eq_Radar_01 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| P-18 (Eq_Radar_02) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| Parol-4 IFF (Eq_Radar_03) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| Type 03 레이더차 (Eq_Radar_04) | Eq_Radar_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| S-300PMU1 레이더차 (Eq_Radar_05) | Eq_Radar_05 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| USS Fletcher (Eq_Ship_01) | Eq_Ship_01 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Akizuki (Eq_Ship_02) | Eq_Ship_01 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| USS Allen M. Sumner (Eq_Ship_03) | Eq_Ship_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| USS Gearing (Eq_Ship_04) | Eq_Ship_04 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Arleigh Burke급 (Eq_Ship_05) | Eq_Ship_05 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| HMS Warspite (Eq_Ship_06) | Eq_Ship_06 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| HMS King George V (Eq_Ship_07) | Eq_Ship_06 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Bismarck (Eq_Ship_08) | Eq_Ship_06 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Yamato (Eq_Ship_09) | Eq_Ship_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| USS Iowa (Eq_Ship_10) | Eq_Ship_10 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| USS Enterprise CV-6 (Eq_Ship_11) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| USS Midway (Eq_Ship_12) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| USS Forrestal (Eq_Ship_13) | Eq_Ship_15 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| USS John F. Kennedy CV-67 (Eq_Ship_14) | Eq_Ship_15 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| USS Nimitz (Eq_Ship_15) | Eq_Ship_15 | (a) 해소: 새 정리 모델 또는 같은 단계 대체 연결 | 2명 정상 / 2명 정상 |
| Handley Page O/400 (Eq_Bomber_01) | Eq_Bomber_01 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Gotha G.IV (Eq_Bomber_02) | Eq_Bomber_01 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| He 111 (Eq_Bomber_03) | Eq_Bomber_03 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| B-25 Mitchell (Eq_Bomber_04) | Eq_Bomber_04 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| B-17 Flying Fortress (Eq_Bomber_05) | Eq_Bomber_05 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| Avro Lancaster (Eq_Bomber_06) | Eq_Bomber_03 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| B-29 Superfortress (Eq_Bomber_07) | Eq_Bomber_07 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| Ar 234 (Eq_Bomber_08) | Eq_Bomber_08 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Il-28 (Eq_Bomber_09) | Eq_Bomber_09 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| B-52 Stratofortress (Eq_Bomber_10) | Eq_Bomber_11 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Tu-95 (Eq_Bomber_11) | Eq_Bomber_11 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Tu-22M3 (Eq_Bomber_12) | Eq_Bomber_12 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| B-1 Lancer (Eq_Bomber_13) | Eq_Bomber_11 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Tu-160 (Eq_Bomber_14) | Eq_Bomber_15 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| B-2 Spirit (Eq_Bomber_15) | Eq_Bomber_15 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| B-21 Raider (Eq_Bomber_16) | Eq_Bomber_15 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Sopwith Camel (Eq_Fighter_01) | Eq_Fighter_02 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| Fokker Dr.I (Eq_Fighter_02) | Eq_Fighter_02 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| P-40 Warhawk (Eq_Fighter_03) | Eq_Fighter_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Bf 109 G-6 (Eq_Fighter_04) | Eq_Fighter_04 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| A6M5 Zero (Eq_Fighter_05) | Eq_Fighter_05 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| P-51 Mustang (Eq_Fighter_06) | Eq_Fighter_03 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Me 262 (Eq_Fighter_07) | Eq_Fighter_07 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| MiG-15 (Eq_Fighter_08) | Eq_Fighter_08 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| F-86 Sabre (Eq_Fighter_09) | Eq_Fighter_07 | (c) 원본 위쪽 축 복원; (b) 원색 간략 외형 | 2명 정상 / 2명 정상 |
| MiG-21 (Eq_Fighter_10) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| F-4 Phantom (Eq_Fighter_11) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| F-5E Tiger II (Eq_Fighter_12) | 회색 플레이스홀더 | (a) 성능·동일 형식을 확인한 대체 모델 미확보 → 회색 유지 | 2명 정상 / 2명 정상 |
| F-14 Tomcat (Eq_Fighter_13) | Eq_Fighter_13 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| F-16C Fighting Falcon (Eq_Fighter_14) | Eq_Fighter_14 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Rafale (Eq_Fighter_15) | Eq_Fighter_15 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| Su-35 (Eq_Fighter_16) | Eq_Fighter_13 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| F-22 Raptor (Eq_Fighter_17) | Eq_Fighter_17 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| F-35A Lightning II (Eq_Fighter_18) | Eq_Fighter_17 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| J-20 (Eq_Fighter_19) | Eq_Fighter_19 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |
| s-57 (Eq_Fighter_20) | Eq_Fighter_20 | (b) 원색 간략 외형; (e) 외형 아래 회색 좌석 숨김 | 2명 정상 / 2명 정상 |

### 추가 모델 및 제거 기록

| 슬롯 | 모델 / 게시자 | 파트 | 삼각형 수·상한 | 결과 |
|---|---|---:|---:|---|
| Eq_Helicopter_02 | OH-6 Cayuse / Mattdr1 | 24 | 12,478 | 시각 전용·표식 이미지 제거, 원본 좌석 1개 기록 |
| Eq_Rifle_15 | AK-12 / emanuelbayah | 5 | 6,023 | 시각 전용·표식 이미지 제거, 원본 좌석 0개 기록 |
| Eq_Ship_05 | Arleigh Burke급 / terran4629 | 4 | 75,872 (전체 팩의 보수적 상한) | 시각 전용·표식 이미지 제거, 원본 좌석 0개 기록 |
| Eq_Ship_15 | USS Nimitz / terran4629 | 5 | 75,872 (전체 팩의 보수적 상한) | 시각 전용·표식 이미지 제거, 원본 좌석 0개 기록 |

추가 모델의 스크립트·기능 부품·의심 이미지 제거 경로는 `assets/equipment-analysis/alternatives.json`에 보관한다. AK-12의 원작자는 게시자도 미상이라고 명시했다. 함선은 Bandai Namco / Ace Combat 7 원작 표기를 게임 크레딧과 CREDITS.md에 남겼다.

### 회색으로 남는 17종

| 장비 | 확인 결과 |
|---|---|
| Renault FT (Eq_Tank_01) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| Bandkanon 1C (Eq_Artillery_05) | 검색 결과 12126959220은 Decal이며 모델이 아님 |
| 2S1 Gvozdika (Eq_Artillery_06) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| 2S3M Akatsiya (Eq_Artillery_07) | 후보 13423438711은 2S3 네 형식 묶음 184,919삼각형. 2S3M 단독 40,000 이하를 확인하지 못함 |
| Type 75 (Eq_Artillery_08) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| PzH 2000 (Eq_Artillery_14) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| K9 Thunder (Eq_Artillery_15) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| AH-1Z Viper (Eq_Helicopter_14) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| Ka-52 (Eq_Helicopter_15) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| BM-13 Katyusha (Eq_Launcher_01) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| P-18 (Eq_Radar_02) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| Parol-4 IFF (Eq_Radar_03) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| USS Enterprise CV-6 (Eq_Ship_11) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| USS Midway (Eq_Ship_12) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| MiG-21 (Eq_Fighter_10) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |
| F-4 Phantom (Eq_Fighter_11) | 후보 209782491은 Muv Luv 로봇이며 요청한 항공기가 아님 |
| F-5E Tiger II (Eq_Fighter_12) | Creator Store 검색에서 같은 형식·성능 상한을 검증할 후보를 확보하지 못함 |

HK416A5 후보 90344793102326(202,488삼각형), XM7 후보 11687456348(51,984삼각형), UH-1 후보 11558230762(82,857삼각형)은 상한을 초과해 적용하지 않았다. 해당 편성은 새 같은 단계 대체 외형으로 표시한다. 검색에서 확보하지 못했다는 것은 모델이 존재하지 않는다는 뜻은 아니다.

## 피드백 2차 새 직접 보정 목록

방향 52개 고유 차량 모델, 소총 손잡이 8개 고유 모델, 포탑 지정 28개 고유 모델이다. 항목끼리 중복되므로 합산하지 않는다. F8 순회에는 방향 또는 손잡이가 남은 고유 모델 60개가 들어간다. 좌석은 밀폐 장비의 직접 보정 항목에서 제외한다.

실제 길이 미확인 장비는 8종(적용 외형 기준 고유 5개 + 회색 2종, 같은 외형 중복 포함)이다. 알려진 134종은 캐릭터 키 기준 길이 오차 5% 이내 검사 대상이다. 미확인 크기를 추측해 확정하지 않는다.

| 종류 | 직접 방향 | 손잡이 | 포탑 지정 |
|---|---:|---:|---:|
| Apc | 3 | 0 | 9 |
| Artillery | 6 | 0 | 7 |
| Bomber | 10 | 0 | 0 |
| Fighter | 11 | 0 | 0 |
| Helicopter | 6 | 0 | 0 |
| Launcher | 5 | 0 | 0 |
| Radar | 2 | 0 | 0 |
| Rifle | 0 | 8 | 0 |
| Ship | 7 | 0 | 7 |
| Tank | 2 | 0 | 5 |

### 차량 방향 (52개)

| 모델 | 사용하는 장비 | 사유 |
|---|---|---|
| M113 (Eq_Apc_04) | M113, MT-LB | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| BMP-2 (Eq_Apc_10) | BMP-2 | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| LAV-25 (Eq_Apc_11) | LAV-25, Stryker | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| M4 Sherman (Eq_Tank_03) | Panzer II, M4 Sherman | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| T-80U (Eq_Tank_10) | T-72, T-80U, Challenger 2 | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| M7 Priest (Eq_Artillery_02) | Grille Ausf. M, M7 Priest | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| SU-122 (Eq_Artillery_03) | SU-122 | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| ISU-152 (Eq_Artillery_04) | ISU-152 | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| 2S9 Nona (Eq_Artillery_10) | 2S9 Nona | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| G6 Rhino (Eq_Artillery_11) | G6 Rhino, 2S19 Msta-S | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| M109 Paladin (Eq_Artillery_13) | M109 Paladin | 차체에서 포신이 뻗은 방향을 분리하기 어려움 |
| OH-6 Cayuse (Eq_Helicopter_02) | Mi-4, OH-6 Cayuse, UH-1 Huey, Mi-8 | 가장 긴 수평 축을 구분하기 어려움 |
| AH-1 Cobra (Eq_Helicopter_05) | AH-1 Cobra, AH-6 Little Bird, Ka-29 | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Mi-24 Hind (Eq_Helicopter_07) | Mi-24 Hind | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| AH-64 Apache (Eq_Helicopter_09) | AH-64 Apache, Mi-28 Havoc | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Ka-50 (Eq_Helicopter_10) | Ka-50 | 가장 긴 수평 축을 구분하기 어려움 |
| Mi-35 (Eq_Helicopter_13) | EC-665 Tiger, Mi-35 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Scud (Eq_Launcher_03) | BM-21 Grad, Scud, M113 TOW | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| M270 MLRS (Eq_Launcher_05) | M270 MLRS, Patriot | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| BM-30 Smerch (Eq_Launcher_06) | BM-30 Smerch | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| Iskander (Eq_Launcher_09) | HIMARS, Iskander | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| S-400 (Eq_Launcher_10) | S-400 | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| RMAR (Eq_Radar_01) | RMAR | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| S-300PMU1 레이더차 (Eq_Radar_05) | Type 03 레이더차, S-300PMU1 레이더차 | 유리만으로 운전석을 확정할 수 없음: 운전석·전면 형상 교차 확인 필요 |
| USS Fletcher (Eq_Ship_01) | USS Fletcher, Akizuki | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| USS Allen M. Sumner (Eq_Ship_03) | USS Allen M. Sumner | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| USS Gearing (Eq_Ship_04) | USS Gearing | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Arleigh Burke급 (Eq_Ship_05) | Arleigh Burke급 | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| HMS Warspite (Eq_Ship_06) | HMS Warspite, HMS King George V, Bismarck | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Yamato (Eq_Ship_09) | Yamato | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| USS Nimitz (Eq_Ship_15) | USS Forrestal, USS John F. Kennedy CV-67, USS Nimitz | 뱃머리 폭이 두 구간에서 뚜렷하게 좁아지지 않음 |
| Handley Page O/400 (Eq_Bomber_01) | Handley Page O/400, Gotha G.IV | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| He 111 (Eq_Bomber_03) | He 111, Avro Lancaster | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| B-25 Mitchell (Eq_Bomber_04) | B-25 Mitchell | 앞쪽 단서가 서로 반대임 |
| B-17 Flying Fortress (Eq_Bomber_05) | B-17 Flying Fortress | 앞쪽 단서가 서로 반대임 |
| B-29 Superfortress (Eq_Bomber_07) | B-29 Superfortress | 가장 긴 수평 축을 구분하기 어려움 |
| Ar 234 (Eq_Bomber_08) | Ar 234 | 가장 긴 수평 축을 구분하기 어려움 |
| Il-28 (Eq_Bomber_09) | Il-28 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Tu-95 (Eq_Bomber_11) | B-52 Stratofortress, Tu-95, B-1 Lancer | 가장 긴 수평 축을 구분하기 어려움 |
| Tu-22M3 (Eq_Bomber_12) | Tu-22M3 | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| B-2 Spirit (Eq_Bomber_15) | Tu-160, B-2 Spirit, B-21 Raider | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Fokker Dr.I (Eq_Fighter_02) | Sopwith Camel, Fokker Dr.I | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| P-40 Warhawk (Eq_Fighter_03) | P-40 Warhawk, P-51 Mustang | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Bf 109 G-6 (Eq_Fighter_04) | Bf 109 G-6 | 가장 긴 수평 축을 구분하기 어려움 |
| A6M5 Zero (Eq_Fighter_05) | A6M5 Zero | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| Me 262 (Eq_Fighter_07) | Me 262, F-86 Sabre | 가장 긴 수평 축을 구분하기 어려움 |
| MiG-15 (Eq_Fighter_08) | MiG-15 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| F-14 Tomcat (Eq_Fighter_13) | F-14 Tomcat, Su-35 | 가장 긴 수평 축을 구분하기 어려움 |
| F-16C Fighting Falcon (Eq_Fighter_14) | F-16C Fighting Falcon | 한 파트에 외형이 합쳐져 양쪽 끝의 형상을 분리하기 어려움 |
| Rafale (Eq_Fighter_15) | Rafale | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| F-22 Raptor (Eq_Fighter_17) | F-22 Raptor, F-35A Lightning II | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |
| J-20 (Eq_Fighter_19) | J-20 | 조종석 유리와 기수 폭으로 같은 방향을 확인하기 어려움 |

### 길이 기준 확인 필요 (8종)

| 장비 | 현재 외형 | 사유 |
|---|---|---|
| Patriot (Eq_Launcher_07) | Eq_Launcher_05 | 원형·형식의 실제 길이 미확인 |
| RMAR (Eq_Radar_01) | Eq_Radar_01 | 원형·형식의 실제 길이 미확인 |
| P-18 (Eq_Radar_02) | 회색 | 원형·형식의 실제 길이 미확인 |
| Parol-4 IFF (Eq_Radar_03) | 회색 | 원형·형식의 실제 길이 미확인 |
| Type 03 레이더차 (Eq_Radar_04) | Eq_Radar_05 | 원형·형식의 실제 길이 미확인 |
| S-300PMU1 레이더차 (Eq_Radar_05) | Eq_Radar_05 | 원형·형식의 실제 길이 미확인 |
| B-21 Raider (Eq_Bomber_16) | Eq_Bomber_15 | 원형·형식의 실제 길이 미확인 |
| s-57 (Eq_Fighter_20) | Eq_Fighter_20 | 원형·형식의 실제 길이 미확인 |

소총 8개 손잡이 목록은 위의 `소총 방향·손잡이 보정`, 포탑 28개 목록은 `포탑·포신 분리 검사` 표를 따른다. 같은 모델을 사용하는 장비는 보정값을 공유한다.

최종 Studio 서버+클라이언트 2명에서 142종을 처음부터 다시 소환해 근/원거리 가시 파트, 원색 유지, 좌석 숨김, 1,500파트 상한 및 삭제 후 외형 정리를 통과했다. 두 클라이언트 각각 메시/CSG 인스턴스 1,632개 사전 로드 실패는 0건이다. 실제 측정값과 로그 식별자는 `assets/equipment-analysis/visibility.json`에 보관한다. 회색 17종도 누락 없이 플레이스홀더로 표시된다.

포탑 자동 생성 자료의 낮은 확신 후보 29개에는 무장 없는 항모 공용 모델 Eq_Ship_15가 포함된다. 현재 게임 규칙(Data/Vehicles의 Mil_Carrier_T1)상 포탑 지정을 할 필요가 없어 사용자 작업에서는 제외했다. 장비 3종이 이 한 모델을 공유하며 회색 항모 2종은 원래 모델 보정 대상이 아니다. 게임 동작이나 검사 기준을 바꾼 것이 아닌 보고서 분류의 정정이다.


## 세 축·미세 회전 자동 조사 (2026-11-14)

현재 직접 보정 순회 60개 고유 모델을 실제 파일의 파트 모서리로 조사했다. 수평 사전 정렬 13개, 추가 뒤집힘 확정 0개다.
사전값은 순회 미리보기에 적용하며 수동 저장값을 덮어쓰지 않는다. 전투 장비의 확정 보정은 기존처럼 CALIB 수집으로 반영한다. 수평 긴 축은 앞뒤 부호나 항공기의 기수와 같다는 보장이 없으므로 화살표 눈 확인 후 저장한다. 10° 이상 어긋나도 거의 원형인 분포는 자동 정렬하지 않는다.
이름이 없는 단일 메시의 바퀴·선체 바닥은 파트 경계만으로 확정할 수 없다. 하부 단서 부족은 정상 판정이 아니다. G6는 이전 복구 파일과 추가 롤 180°를 Studio에서 비교했고, 현재 파일의 바퀴가 아래에 있으므로 추가 반전을 보류했다.

| 모델 | 이 외형을 쓰는 장비 | 수평 오차 / 축 분리도(확신) | 위아래 조사 | 사전 회전 수평 / 롤 / 피치 |
|---|---|---|---|---|
| Eq_Apc_04 · M113 | M113, MT-LB | -0.0° / 0.56 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Apc_10 · BMP-2 | BMP-2 | 0.1° / 0.69 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Apc_11 · LAV-25 | LAV-25, Stryker | 0.0° / 0.73 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Artillery_02 · M7 Priest | Grille Ausf. M, M7 Priest | 0.6° / 0.73 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Artillery_03 · SU-122 | SU-122 | -0.5° / 0.70 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Artillery_04 · ISU-152 | ISU-152 | 0.9° / 0.70 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Artillery_10 · 2S9 Nona | 2S9 Nona | -0.0° / 0.60 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Artillery_11 · G6 Rhino | G6 Rhino, 2S19 Msta-S | 0.2° / 0.68 (중간) | 기존 파일의 180° 복구 유지. Studio 추가 180° 비교 시 역전됨 | 추가 회전 없음 |
| Eq_Artillery_13 · M109 Paladin | M109 Paladin | 2.8° / 0.61 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Bomber_01 · Handley Page O/400 | Handley Page O/400, Gotha G.IV | 0.0° / 0.21 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Bomber_03 · He 111 | He 111, Avro Lancaster | -89.3° / 0.44 (중간) | 하부 단서 부족/불일치 | 271 / 0 / 0 |
| Eq_Bomber_04 · B-25 Mitchell | B-25 Mitchell | -0.7° / 0.06 (낮음) | 하부 단서 아래쪽 | 추가 회전 없음 |
| Eq_Bomber_05 · B-17 Flying Fortress | B-17 Flying Fortress | 89.9° / 0.16 (낮음) | 하부 단서 부족/불일치 | 90 / 0 / 0 |
| Eq_Bomber_07 · B-29 Superfortress | B-29 Superfortress | -89.5° / 0.14 (낮음) | 하부 단서 부족/불일치 | 270 / 0 / 0 |
| Eq_Bomber_08 · Ar 234 | Ar 234 | -89.7° / 0.24 (중간) | 하부 단서 부족/불일치 | 270 / 0 / 0 |
| Eq_Bomber_09 · Il-28 | Il-28 | -89.7° / 0.12 (낮음) | 하부 단서 부족/불일치 | 270 / 0 / 0 |
| Eq_Bomber_11 · Tu-95 | B-52 Stratofortress, Tu-95, B-1 Lancer | 0.0° / 0.09 (낮음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Bomber_12 · Tu-22M3 | Tu-22M3 | 0.0° / 0.21 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Bomber_15 · B-2 Spirit | Tu-160, B-2 Spirit, B-21 Raider | -35.0° / 0.32 (중간) | 하부 단서 부족/불일치 | 325 / 0 / 0 |
| Eq_Fighter_02 · Fokker Dr.I | Sopwith Camel, Fokker Dr.I | -2.2° / 0.11 (낮음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Fighter_03 · P-40 Warhawk | P-40 Warhawk, P-51 Mustang | -33.7° / 0.09 (낮음) | 하부 단서 부족/불일치 | 326 / 0 / 0 |
| Eq_Fighter_04 · Bf 109 G-6 | Bf 109 G-6 | -86.9° / 0.30 (중간) | 하부 단서 부족/불일치 | 273 / 0 / 0 |
| Eq_Fighter_05 · A6M5 Zero | A6M5 Zero | -90.0° / 0.27 (중간) | 하부 단서 부족/불일치 | 270 / 0 / 0 |
| Eq_Fighter_07 · Me 262 | Me 262, F-86 Sabre | -0.4° / 0.44 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Fighter_08 · MiG-15 | MiG-15 | 90.0° / 0.29 (중간) | 하부 단서 부족/불일치 | 90 / 0 / 0 |
| Eq_Fighter_13 · F-14 Tomcat | F-14 Tomcat, Su-35 | 0.0° / 0.02 (낮음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Fighter_14 · F-16C Fighting Falcon | F-16C Fighting Falcon | -90.0° / 0.42 (중간) | 하부 단서 부족/불일치 | 270 / 0 / 0 |
| Eq_Fighter_15 · Rafale | Rafale | -4.3° / 0.28 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Fighter_17 · F-22 Raptor | F-22 Raptor, F-35A Lightning II | -0.0° / 0.52 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Fighter_19 · J-20 | J-20 | 85.2° / 0.81 (높음) | 하부 단서 아래쪽 | 85 / 0 / 0 |
| Eq_Helicopter_02 · OH-6 Cayuse | Mi-4, OH-6 Cayuse, UH-1 Huey, Mi-8 | -11.8° / 0.07 (낮음) | 하부 단서 부족/불일치 | 348 / 0 / 0 |
| Eq_Helicopter_05 · AH-1 Cobra | AH-1 Cobra, AH-6 Little Bird, Ka-29 | 0.0° / 0.78 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Helicopter_07 · Mi-24 Hind | Mi-24 Hind | 0.0° / 0.20 (낮음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Helicopter_09 · AH-64 Apache | AH-64 Apache, Mi-28 Havoc | -0.2° / 0.72 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Helicopter_10 · Ka-50 | Ka-50 | -0.5° / 0.52 (중간) | 하부 단서 아래쪽 | 추가 회전 없음 |
| Eq_Helicopter_13 · Mi-35 | EC-665 Tiger, Mi-35 | 2.6° / 0.31 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Launcher_03 · Scud | BM-21 Grad, Scud, M113 TOW | 0.3° / 0.80 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Launcher_05 · M270 MLRS | M270 MLRS, Patriot | 0.0° / 0.69 (중간) | 하부 단서 아래쪽 | 추가 회전 없음 |
| Eq_Launcher_06 · BM-30 Smerch | BM-30 Smerch | -0.2° / 0.76 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Launcher_09 · Iskander | HIMARS, Iskander | -0.1° / 0.73 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Launcher_10 · S-400 | S-400 | 0.1° / 0.89 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Radar_01 · RMAR | RMAR | 0.3° / 0.65 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Radar_05 · S-300PMU1 레이더차 | Type 03 레이더차, S-300PMU1 레이더차 | -1.0° / 0.74 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_02 · Lee–Enfield | Mosin–Nagant, Lee–Enfield | -0.0° / 1.00 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_03 · Kar98k | Kar98k | -0.2° / 0.95 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_04 · M1 Garand | M1 Garand | 0.1° / 0.99 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_07 · FN FAL | StG 44, AK-47, FN FAL, G3A3 | -0.1° / 0.98 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_09 · M16A1 | M16A1, AK-74 | -0.3° / 0.98 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_11 · AUG | AUG | -0.5° / 0.98 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_13 · G36 | M4A1, G36 | -0.1° / 0.93 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Rifle_15 · AK-12 | HK416A5, AK-12, XM7 | 0.0° / 0.99 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Ship_01 · USS Fletcher | USS Fletcher, Akizuki | -0.0° / 0.98 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Ship_03 · USS Allen M. Sumner | USS Allen M. Sumner | -0.2° / 0.97 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Ship_04 · USS Gearing | USS Gearing | 0.0° / 0.98 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Ship_05 · Arleigh Burke급 | Arleigh Burke급 | -0.0° / 0.96 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Ship_06 · HMS Warspite | HMS Warspite, HMS King George V, Bismarck | -0.5° / 0.95 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Ship_09 · Yamato | Yamato | 0.0° / 0.96 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Ship_15 · USS Nimitz | USS Forrestal, USS John F. Kennedy CV-67, USS Nimitz | -3.2° / 0.85 (높음) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Tank_03 · M4 Sherman | Panzer II, M4 Sherman | 2.4° / 0.55 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
| Eq_Tank_10 · T-80U | T-72, T-80U, Challenger 2 | 0.2° / 0.63 (중간) | 하부 단서 부족/불일치 | 추가 회전 없음 |
