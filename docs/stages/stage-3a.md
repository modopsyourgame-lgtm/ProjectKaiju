# 3a단계 설계 계약 — 맵 계획(해안·강 폭과 항행 마스크·도시·마을·숲·도로·기지, 시드 고정)과 PNG 미리보기 [3단계 1/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 원문 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(D-054~D-064, 그리고 D-003·D-015·D-025), 스폰 공급자 계약 `docs/stages/stage-1.md` §8, 서술 방식은 2b 문서와 같다.
구현자는 자기 소유 파일(§12)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
스캐폴딩(설계자가 이미 만듦, 읽기 전용): `Config/Map.luau`(값 포함), `Data/MapKinds.luau`, `Assets/Map.luau`, `Names.luau` 추가분, `Logic/{MapSpace,MapGeom,MapStreams,Coast,River,NavMask,CityLayout,TownLayout,ForestLayout,BaseLayout,SpawnPlan,RoadNetwork,PlanHash,MapPlan}.luau`(시그니처 스텁 `error("미구현")`), `Logic/AssetSpec.luau`(`ShowLabel` 추가), `src/shared/MapKit.luau`, `tests/support/{MapKit,MapTestConfig,Mutate}.luau`, `tools/map/{preview.luau,lib/Png.luau,lib/Preview.luau}`(스텁), `tests/unit/map/map_config.spec.luau`(통과 중). **스텁의 시그니처·export type·머리말 주석이 계약이다**(안 쓰는 인자의 `_` 접두어는 구현하며 뗀다). `Config/Map.luau` 의 값은 임시값이므로 불변식이 깨지면 해당 패키지가 값을 조정할 수 있다(자기 구역만, 키 추가·삭제는 요청 — 머리말 참고).

## 1. 범위
### 사양 문장(원문)
- "동쪽 바다: 해안선 x≈0.77, 남쪽(z>0.85)에서 해안이 동쪽으로 휘어 x≈0.98까지." / "큰 강: 북서 (0.02,0.08)에서 남동쪽 (0.37,0.39)까지, 거기서 동쪽으로 바다(0.77, z 0.39~0.50)로 흐른다. 하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다. (0.35,0.45) 근처에서 남쪽 지류가 (0.38,0.70)까지 이어지고, 지류는 좁다. 강 폭 분포와 항행 기준 폭은 Config이며, 항행 가능 구간을 데이터 마스크로 미리 계산한다."
- "대도시1(강을 둘러쌈): 강 북쪽 x 0.23~0.77, z 0.21~0.39 / 강 남쪽 x 0.37~0.77, z 0.50~0.63 / 지류 서쪽 x 0.18~0.27, z 0.33~0.60. 대도시2: x 0.04~0.32, z 0.73~0.97."
- "나머지는 숲이고, 작은 마을(집 5~15채) 15곳 안팎을 흩어 둔다. 도로가 도시·마을·기지를 잇는다. 차량은 도시와 마을에 기본 스폰된다."
- "군사기지 5곳(임시 배치, Config): 북부 (0.55,0.07) / 북서 (0.08,0.45) / 남서 (0.42,0.80) / 남부 공군기지·활주로 (0.60,0.93) / 해군기지 (0.74,0.72, 해안 부두)."
- "지형과 물은 Terrain API로 생성하는 스크립트로 만들고, 시드를 고정해 다시 실행해도 같은 결과가 나오게 한다." / 군사기지: "군대는 기지에서 스폰한다. 기지마다 기본 방공시설(자동 포탑)", "구조물 HP 합계가 50% 이하가 되면 반파" / 건물: "건물 데이터에 크기·층수"(9단계 조각 격자의 입력).
- 공통: 모든 수치 Config + "임시값", 3D 디자인 추측 금지(회색 박스·원기둥 + 이름표), 서버 권한, StreamingEnabled.
### 하는 것
Roblox 없이 Lune 으로 시험하는 **순수 맵 계획**: 좌표 변환, 해안·강 기하와 항행 마스크(+바닥 깊이 격자), 도시 구역·격자 거리·건물, 마을, 숲, 도로망·다리, 군사기지 5곳, 스폰 계획과 선택 규칙, 계획 조립·통계·해시·불변식 검증, PNG 미리보기 도구. **계획 데이터 형식(§3.8)이 3b 와 4~10단계의 계약이다.**
### 하지 않는 것(3b 이후)
Terrain 쓰기, 플레이스홀더 인스턴스 생성(`ModelFactory`), 스폰 공급자 등록(`registerSpawnProvider`)과 임시 패드 제거(D-025), 준비 완료 게이트, 클라이언트·리모트(이번 단계에 없음), 기지 방공 포탑·HP 판정(8), 건물 조각 격자(9), 괴수 서식지 규칙(5), 차량 소환(6·10). **Roblox 전용 코드는 이번 단계에 `MapKit.luau` 하나뿐**(모듈 묶음).

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Config/Map.luau`, `Data/MapKinds.luau`, `Assets/Map.luau`, `Names.luau`, `AssetSpec.ShowLabel`, `MapKit.luau`, `tests/support/{MapKit,MapTestConfig,Mutate}`, `tests/unit/map/map_config.spec` | 순수(+MapKit 은 Roblox) | 수치·종류·에셋·이름·묶음·시험 도우미 | 설계자(완료) |
| `Logic/MapSpace`, `MapGeom`, `MapStreams` | 순수 | 좌표·기하·공간 색인·이름 붙은 난수 스트림 | geo |
| `Logic/Coast`, `River`, `NavMask` | 순수 | 해안선·강 기하, 항행 마스크 격자, 구간 목록 | geo |
| `Logic/CityLayout`, `TownLayout`, `ForestLayout` | 순수 | 도시 구역·거리·건물, 마을(위치·집), 나무 군집 | layout |
| `Logic/BaseLayout`, `SpawnPlan` | 순수 | 기지 5곳(구조물·패드·부두), 스폰 점·선택 규칙·차량 지점 | layout |
| `Logic/RoadNetwork` | 순수 | 노드 연결 A*·간선 선분·다리·연결성 | roads |
| `Logic/MapPlan`, `PlanHash` | 순수 | 조립(단계 순서·ctx)·정렬·통계·해시·불변식 검증 | plan |
| `tools/map/{preview,lib/Png,lib/Preview}.luau`, `docs/map/*`, `README.md`(명령) | 도구(Lune) | PNG 미리보기·범례 | plan |

## 3. 공개 API와 계획 데이터 형식
공통: `--!strict`, 순수 모듈 `require` 금지·입력 불변(받은 테이블을 고치지 않는다), 외부 입력 아닌 설정 오류·내부 불변식 위반은 `error`(메시지에 어느 Config 키·Id 인지). 좌표는 전부 **월드 studs(x=동, z=남), round2**. 포인트 `{ x, z }`, 사각형 `{ x0, z0, x1, z1 }`(x0<x1). 무거운 반복은 `ctx.Step()` 호출. **`pairs()`·`next` 순회 결과가 출력 순서에 영향을 주면 안 된다**(배열 또는 정렬된 키로 순회). `Config.Map` 이 아니라 인자로 받은 `cfg`(= Config.Map 섹션)만 읽는다. 타입은 스텁의 `export type` 을 따른다.

### 3.1 geo — `MapSpace`, `MapGeom`
`MapSpace`: `round2 toWorld toNorm normRectToWorld rotate localToWorld newGrid cellIndex cellCenter`(좌표계·Yaw 공식·격자 인덱스 규칙은 스텁 머리말: 월드 = (정규화 − 0.5)·Size, Yaw 는 `CFrame.Angles(0, rad(Yaw), 0)`, 문자열 인덱스 = row·Cols + col + 1). `MapGeom`: `distPointSegment rectFromCenter pointInRect rectsOverlap segmentTouchesRect polylineLength polylineAt` + 균일 격자 공간 색인 `newIndex/indexInsert/indexQuery`(id 양의 정수, 질의 결과 id 오름차순). layout·roads 는 이 둘만 기하에 쓴다(같은 함수를 쓰므로 판정이 서로 어긋나지 않는다).

### 3.2 geo — `MapStreams`(결정성의 핵심, D-055)
`new(RngModule, seed)`, `get(streams, name)`(매번 처음 상태의 새 `Rng`), `salt(name)`(FNV-1a 32비트), `key(name, sub)`. 스트림 이름은 `MapStreams.Names` 상수만 쓴다.
| 상수(이름) | 쓰는 곳 | 하위 키 |
|---|---|---|
| `CityLots` "Cities.Lots" | CityLayout.build | 구역 ID |
| `CityHubs` "Cities.Hubs" | CityLayout.hubs 동률 처리 | — |
| `TownSites` "Towns.Sites" | TownLayout.sites | — |
| `TownHouses` "Towns.Houses" | TownLayout.build | 마을 ID |
| `ForestClusters` "Forest.Clusters" / `ForestTrees` "Forest.Trees" | ForestLayout | 군집 번호(ForestTrees) |
| `RoadTiebreak` "Roads.Tiebreak" | RoadNetwork(필요할 때만) | — |
| `SpawnCivilian` / `SpawnMonsterLand` / `SpawnMonsterSea` / `SpawnVehicles` | SpawnPlan.build | — |
BaseLayout·NavMask·Coast·River 는 난수를 쓰지 않는다. 새 무작위가 필요하면 **새 상수를 추가**(요청 사항)하고 기존 이름을 재사용하지 않는다.

### 3.3 geo — `Coast`, `River`, `NavMask`(D-056, D-057)
- `Coast.build(cfg) → CoastData{ Points, SeaDepth, ShoreRampWidth }`, `shoreX`, `isSea`(x > shoreX(z)), `distanceToShore`, `signedDistance`(바다 +), `depthAt`(바다 안 ≥ 1 BedStep, 육지 0, 램프 선형).
- `River.build(cfg) → { RiverData{ Id, Kind, Points{ x,z,w,depth }, Length } }`(Order 순서), `query(rivers, x, z) → Hit?{ RiverId, Distance, Width, T, Inside }`(Inside = 거리 ≤ 폭/2, 겹치면 폭 큰 쪽), `isRiver`, `widthAt(river, t)`(호 길이 선형 보간), `depthAt`(포물선).
- `NavMask.build(cfg, coast, rivers, step?) → WaterGrid`, `reaches(cfg, rivers) → { Reach }`, `classAt`, `bedDepthAt`, `isWater`, `isNavigableIn(grid, x, z)`, **`isNavigable(plan, x, z)`**(5·7단계 공개 질의, O(1)). 셀 중심 표본: 바다 → Sea(1), 강 안이면 폭 ≥ `NavMinWidth` → RiverNavigable(2) 아니면 RiverNarrow(3), 그 밖 Land(0). **바다는 항상 항행 가능, 지류(폭 ≤ 60)는 기본 불가, 육지 불가.** 격자 밖은 육지. 성능 힌트: 강 래스터화는 선분 AABB 범위 셀만, 바다는 행마다 `shoreX` 한 번으로(셀 25만 개 × 강 선분 전부 비교 금지).

### 3.4 layout — `CityLayout`, `TownLayout`, `ForestLayout`(D-058~D-060)
- `CityLayout.zones(cfg) → { Zone{ Id, City, Rect } }`(Config 순서), `hubs(cfg, water, zones) → { Hub{ ZoneId, x, z } }`(구역마다 하나, 격자 교차점·육지), `build(ctx, zones, roads) → { Streets, Buildings }`. `roads = { Segments, Bridges }`(간선 결과, 건물이 `RoadClearance` 이상 비킨다). 건물은 앞쪽 구역이 이미 만든 도시 거리(`CS:`)도 `LotMargin` 이상 비킨다(앞쪽 구역 가장자리 거리는 폭 절반이 구역 사각형 밖으로 번지므로 사각형 겹침만으로는 부족하다). 거리 선분은 물·소유 영역 밖에서 끊는다. 건물 Id `"<구역ID>-<4자리>"`.
- `TownLayout.sites(ctx, zones, bases) → { Site }`(포아송 원판, Id "T01"…, 거리 방향 Yaw 0|90, `Entry` = 도로 노드가 되는 거리 끝), `build(ctx, sites, roads) → { Towns, Buildings(House), Streets(TownStreet) }`. 집 Id `"<마을ID>-H<2자리>"`.
- `ForestLayout.build(ctx, obstacles) → { Trees, Clusters }`, `spotChecker(ctx, obstacles) → (x, z) → boolean`. `obstacles = { Zones, Towns, Bases, Buildings, Roads }`(계획의 해당 표). 총수 ≤ `Forest.MaxTrees`(반드시).

### 3.5 layout — `BaseLayout`(D-062)
`build(ctx) → { Base }`(Config 순서): `{ Id, Kind, Center, Yaw, Footprint{w,d}, Structures{ Id("<BaseId>/<이름>"), Kind, Center, Yaw, Size{w,d,h}, MaxHp }, SpawnPads, SummonPads, ShipSpawns, AntiAirSlots, Gate{x,z,Yaw}, TotalMaxHp }`. 로컬(X=기지 오른쪽, Z=기지 아래)→월드는 `MapSpace.localToWorld`. 해군기지 부두 = `Structures` 의 `Kind "Pier"`(길이는 해안까지 계산, 스텁 머리말), 공군기지 활주로 = `Kind "Runway"`. 구조물·패드 Id 규칙은 스텁 머리말.

### 3.6 layout — `SpawnPlan`(D-063)
`build(ctx, parts) → Spawn{ Military, Civilian, Monster, Vehicles }`(각 `SpawnPoint{ Id, Faction?, Zone?, BaseId?, PadId?, x, z, Yaw, Surface }`), `newState()`, **`pick(spawn, faction, state, rng) → SpawnPoint?`**: Military = 라운드로빈(기지 → 패드), Civilian/Monster = `rng:int` 균등(런타임 난수라 계획 결정성과 무관), 후보 없으면 nil. `faction` 은 `Names.Faction` 값. 3b 는 `registerSpawnProvider(진영, player → CFrame)` 안에서 `pick` 점의 (x, z)와 Surface 로 높이를 정한다.

### 3.7 roads — `RoadNetwork`(D-061)
`build(ctx, nodes, obstacles?) → Roads{ Nodes, Edges, Segments, Bridges }`, `isConnected(roads)`. `obstacles` = `{ Id, x0, z0, x1, z1 }` 목록(도로가 지나면 안 되는 사각형). `MapPlan.build` 는 **모든 기지의 영역(Footprint)과 구조물 사각형**을 넘긴다: 간선·다리(폭/2 만큼 키운 중심선)는 이 사각형에 닿지 않고, 기지 정문(영역 바깥 `GateOutset`)까지만 와서 닿는다. `MapPlan.validate`(checkRoads)가 같은 목록으로 다시 검사한다("도로-기지 겹침 없음"). 변이 시험: `roads_mutation`(장애물 무시), `plan_mutation`(검사 삭제). `nodes` = `{ Id("Hub:<구역>"|"Town:<마을>"|"Gate:<기지>"), Kind, x, z }` Id 정렬. 선분 `Segment{ Id("RA#####"), Kind "Arterial", A, B, Width }`, `Bridge{ Id("BR###"), A, B, Width, Length, RiverId, EdgeId }`(강 위 구간만, Length ≤ `MaxBridgeLength`), `Edge{ Id, A, B, SegmentIds, BridgeIds, Length }`. 알고리즘 권장안과 보장 사항은 스텁 머리말(끝까지 연결 못 하면 `error`, 고립 노드 이름 포함).

### 3.8 계획 데이터 형식 — **`MapPlan.Plan`(3b·4~10단계의 계약)**
직렬화 가능한 순수 테이블(함수·메타테이블·순환 없음). 좌표는 월드 studs round2. Id 는 계획 전체에서 유일(같은 표 안), 배열은 아래 정렬 규칙을 지킨다.
| 키 | 모양 | 설명·소비자 |
|---|---|---|
| `Version` `Seed` `Hash` `Size` `GroundY` `WaterY` | number/string | Version = `Config.Map.Version`(형식 바꾸면 올림). Hash = `PlanHash.of`(Hash 키 제외) 16자리 16진. WaterY = GroundY − WaterDrop |
| `Terrain.HeightFn` | `{ Kind="Flat", Y }` | 높이 함수 자리. 지금 지면은 평평(GroundY). 기복이 생기면 Kind 를 늘린다 |
| `Terrain.Coast` | `CoastData` | 해안 꺾은선(월드, z 오름차순). 바다 = 동쪽. 3b 가 지형 가장자리를 파는 기준 |
| `Terrain.Rivers` | `{ RiverData }` | 중심선 점 `{x,z,w,depth}`(폭·깊이 포함). 지류도 별개의 강 |
| `Terrain.Water` | `WaterGrid{ OriginX, OriginZ, CellSize, Cols, Rows, Class, Bed, BedStep }` | 셀 1바이트 문자열 2개(`string.byte`, 인덱스 규칙 MapSpace). `Class` = `MapKinds.WaterClass`(0 육지/1 바다/2 항행 강/3 협소 강), `Bed` = 깊이 바이트(×BedStep studs, 물이면 ≥1). **3b 는 이것으로 Terrain 을 판다(사양 좌표 재계산 금지)** |
| `Nav` | `{ MinWidth, Reaches{ {RiverId, Points{x,z,w}} } }` | 항행 가능 강 구간(폭은 제어점 사이 선형 보간 기준: 시작·끝 점은 기준 폭을 가로지르는 보간점이며 셀 표본 여유만큼 안쪽, 마스크의 RiverNavigable 셀과 일치). 질의는 `NavMask.isNavigable(plan, x, z)` |
| `Zones` | `{ {Id, City, Rect} }` | 도시 구역 월드 사각형(Config 순서) |
| `Buildings` | `{ Building }` Id 오름차순 | `{ Id, Kind(CityLow/CityMid/CityHigh/House), Center, Yaw(90 배수), Size{w,d}, Floors, FloorHeight, Height, Zone, EstParts }`. 직육면체 플레이스홀더. 9단계가 같은 데이터로 조각 격자 manifest 를 만든다 |
| `Towns` | `{ {Id, Center, Yaw, Radius, HouseIds, StreetId, Entry} }` Id 순 | 집은 `Buildings` 안(Kind House, Zone = 마을 ID) |
| `Roads.Nodes` / `Edges` | RoadNetwork 형식 | 노드 Id `Hub:/Town:/Gate:`, 연결 그래프 |
| `Roads.Segments` | `{ {Id, Kind(Arterial/CityStreet/TownStreet), A, B, Width} }` Id 오름차순 | 간선+도시 거리+마을 거리(전부 축 정렬 또는 직선). 물 위 구간은 없다 |
| `Roads.Bridges` | `{ {Id, A, B, Width, Length, RiverId, EdgeId} }` | 강 위에서만. A·B 는 육지 쪽 끝 |
| `Bases` | `{ Base }` Config 순서 | §3.5 모양. 구조물·패드·정문·방공 자리·함선 소환 지점. 8단계 HP 합계 = `TotalMaxHp` |
| `Trees` | `{ {x, z, h, d} }` | 회색 원기둥. 총수 ≤ MaxTrees. 3b 는 필요하면 군집 단위로 묶어 생성한다 |
| `Spawn` | `{ Military, Civilian, Monster, Vehicles }` | §3.6 점 목록. 3b 의 스폰 공급자와 6·10단계 차량 소환이 쓴다 |
| `Stats` | `MapPlan.Stats` | 건물 수·종류별·예상 파트 수, 마을·집 수, 나무 수, 도로 선분·길이·다리·최장 다리, 기지 수·HP 합계(기지별), 물 셀 수·항행 구간 길이, 숲 비율, 스폰 점 수. **시간·환경 값 금지**(결정적 숫자) |
| `Warnings` | `{ string }` | 예: 마을 수가 Count 에 못 미침. 결정적 |

### 3.9 plan — `PlanHash`
`of(plan) → 16자리 16진 문자열`. 규칙은 스텁 머리말(키 정렬 순회·타입 태그·`Hash` 키 제외·숫자 형식 고정). 같은 시드 → 같은 값, 다른 시드 → 다른 값, 배열 순서·값 하나만 바뀌어도 바뀐다.

### 3.10 plan — `MapPlan`
- `build(cfg, opts) → Plan`. `opts = { Kit, Yield?, Validate?, Progress? }`. 단계 순서·정렬은 스텁 머리말(① geo → ② 기지·마을 위치·허브 → ③ 도로 → ④ 도시 건물·집(도로를 비켜서) → ⑤ 숲·스폰 → ⑥ 조립). 각 단계는 `ctx = { Cfg, Kit, Streams, Coast, Rivers, Water, Step }` 를 첫 인자로 받는다(`ctx.Step()` 이 `YieldEvery` 번마다 `opts.Yield`). 노드 구성: 허브 `Hub:<구역ID>`, 마을 `Town:<마을ID>`(= `Site.Entry`), 정문 `Gate:<기지ID>`(= `Base.Gate`).
- `validate(plan, cfg, kit) → { string }`: §9 불변식 전부(빈 배열 = 통과). `build` 는 `opts.Validate` 일 때만 호출·위반이면 `error`.
- `computeStats(plan, cfg) → Stats`.
- 시간: Lune 에서 기본 설정 전체 생성이 `Budget.MaxBuildSeconds` 이하(스펙이 검사). 단계별 목표 geo ≤ 3초·roads ≤ 4초·layout ≤ 8초(합계 안에서).

### 3.11 plan — PNG 미리보기 도구(사양 스케치 비교용)
`Png.crc32/chunk/encode(width, height, rgb: buffer, compress)`(순수: CRC32 알려진 값 `crc32("123456789") = 0xCBF43926`, 청크 = 길이+종류+데이터+CRC, 8비트 RGB·필터 0·IDAT 는 주입한 `compress`(Lune: `serde.compress("zlib", s)`)), `Preview.render(plan, cfg) → { Width, Height, Pixels }`, `Preview.legend(cfg)`. `lune run tools/map/preview [-- --out 경로] [-- --seed N] [-- --fast]` → `docs/map/map-preview.png`(커밋). 1픽셀 = `Preview.StudsPerPixel`(10) studs, 북쪽 위·동쪽 오른쪽. 색·범례: 바다, 강(항행 가능/불가), 육지, 숲, 도시 구역, 건물 점, 마을, 도로, 다리, 기지(Ground/Air/Naval 색). 범례는 `docs/map/README.md`(색 이름·의미·좌표 읽는 법). **구현자는 PNG 를 만든 뒤 Read 도구로 열어 해안·강·도시·기지 위치가 사양 좌표와 맞는지 눈으로 확인하고 보고한다.** 게이트에는 넣지 않는다(`Png` 순수 부분과 `Preview.render` 소형 계획은 스펙으로 시험). `README.md` 개발자용 명령에 미리보기 실행법을 추가한다.

## 4. Config (값은 `Config/Map.luau` 에 있음 — 전부 임시값 또는 "고정값(사양)")
| 하위 | 키(요지) | 패키지 |
|---|---|---|
| 루트 | `Version Seed Size GroundY WaterDrop NavMinWidth MaxBridgeLength` | geo |
| `Raster` / `Coast` / `Rivers` | `CellSize BedStep` / `Points SeaDepth ShoreRampWidth` / `Order DepthPerWidth MinDepth MaxDepth Main Tributary(Points{X,Z,Width})` | geo |
| `Cities` | `Zones(4, 정규화 사각형) BlockSize RoadWidth LotsPerAxis{Min,Max} LotMargin LotFillChance RoadClearance CoreRing MidRing FloorHeight Kinds(CityLow/Mid/High: Floors·Side·Core/Mid/EdgeWeight) HubSearchRadius` | layout |
| `Towns` | `Count CountMin CountMax HousesMin HousesMax MinSpacing CityBuffer BaseBuffer WaterBuffer EdgeMargin PoissonTries SpareCandidates StreetWidth HouseSpacing HouseOffset StreetPad HouseSide* HouseFloors* HouseFloorHeight` | layout |
| `Forest` | `ClusterCount TreesPerCluster* ClusterRadius MaxAttemptsPerTree Height* Diameter* City/Town/Base/Road/WaterBuffer MaxTrees` | layout |
| `Bases` / `BaseKinds` | 사양 좌표·Kind·Yaw·GateSide / 종류별 `Footprint GateOutset Structures SoldierPads SummonPads AntiAirSlots PadSize`, 해군 `Pier ShipSpawnOffsets` | layout |
| `Spawn` | `CivilianPointsPerZone/Town MonsterLand/SeaPoints MonsterMinHumanDistance MonsterSeaShoreDistance MaxVehicleSpawns VehicleSpacing VehiclesPerTown VehicleSideOffset` | layout |
| `Roads` | `CellSize ArterialWidth BridgeWidth NeighborLinks ExtraLinks LandCost RiverCost WideRiverWidth` | roads |
| `Budget` / `Preview` | `MaxBuildings MaxEstimatedParts PieceWidth MaxRoadSegments MaxBridges MaxBuildSeconds YieldEvery` / `StudsPerPixel Colors` | plan |
관계(스펙 `map_config` 가 이미 검사): 사양 좌표 전부, 본류 폭이 하류로 줄지 않음, 하구 폭 = 0.11·Size, 지류 폭 < NavMinWidth, 본류 상류 < NavMinWidth < 하구, `ClusterCount × TreesPerClusterMax ≤ MaxTrees`, `WideRiverWidth > NavMinWidth`, `Raster.CellSize` < 가장 좁은 강 폭, `BedStep × 255 > 최대 깊이`, Data 에셋 ID 가 `Assets/Map` 에 존재, `MapKit` 두 파일의 키가 같음.

## 5. Names (추가됨)
`Attr.MapReady`(Workspace, boolean, 3b 가 준비 게이트로 설정), `Attr.MapPlanHash`(Workspace, string), `Attr.BuildingId`(건물 인스턴스), `Attr.BaseId`, `Attr.PadId`; `Tag.MapBuilding`, `Tag.BaseStructure`; `Folder.Map`(Workspace 루트), `MapBuildings`("Buildings"), `MapRoads`, `MapTrees`, `MapBases`. 전부 3b 가 설정·생성한다.

## 6. 리모트 프로토콜
없음(서버 전용 순수 데이터 단계).

## 7. 수명주기·Priority
서비스·컨트롤러 없음. 3b 의 `MapService`(제안 Priority 35: `SpawnService`(30) 뒤, 서비스 Start 에서 `MapKit`+`MapPlan.build(Config.Map, { Kit, Yield = task.wait 계열 })` → Terrain·인스턴스 → 스폰 공급자 등록(D-025: 임시 패드를 지우기 **전에** 공급자를 등록하고 nil 을 돌려주지 않는다) → `Workspace:SetAttribute(MapReady, true)`).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 3b | `Plan`(§3.8)만 읽는다: 지형 = `Terrain.Water`(Class·Bed·CellSize·Origin)·`Terrain.Coast`·`GroundY`·`WaterY`·`HeightFn`. 건물·도로·나무·기지 구조물·패드 = `Assets/Map` 에셋 ID(`Data/MapKinds` 의 Kind → Asset)이고 **레코드의 Size 가 에셋 기본 Size 보다 우선**. `AssetSpec.ShowLabel=false` 는 이름표를 끈다(`Util/Placeholder` 가 따라야 함). 인스턴스에 `Attr.BuildingId/BaseId/PadId`·`Tag.MapBuilding/BaseStructure` 부여. 스폰 = `SpawnPlan.pick` 점의 (x, z) + Surface 로 높이(Land/Road = `GroundY` + `Config.Spawn.SpawnHeightOffset`, Sea = `WaterY`). 군인은 기지 패드, 민간은 Civilian 점, 괴수는 임시로 Monster 점(5단계가 서식지 규칙으로 대체) |
| 4(전투) | 변경 없음. 지면·건물 충돌은 3b 인스턴스 |
| 5(괴수) | 바다형 이동 제한: `NavMask.isNavigable(plan, x, z)`(바다 + 폭 ≥ NavMinWidth 인 강). 육지 올라감 페널티 판정 = `NavMask.classAt` 가 Land/RiverNarrow. 괴수 지점 임시 목록은 `Spawn.Monster` |
| 6·10(차량·민간) | 기본 차량 스폰 지점 `Spawn.Vehicles`(x, z, Yaw, Zone), 민간 스폰 `Spawn.Civilian` |
| 7(함선) | 항행 질의 `NavMask.isNavigable`, 함선 소환 지점 `Base.ShipSpawns`(해군기지), 구간 `Nav.Reaches`, 항모 갑판 소환은 7단계 |
| 8(방공·재건) | 기지 `AntiAirSlots`, 구조물 `MaxHp`·`TotalMaxHp`(반파 = 합계 50% 이하), 기지 단위 Id(`Attr.BaseId`) |
| 9(건물 파괴) | `Buildings`(Kind·Size·Floors·FloorHeight·Yaw·Center)가 조각 격자 manifest 의 입력. 기지 구조물도 같은 방식 |
| 12·13 | 파트 수 예산·`Stats.EstimatedParts` 를 실측과 비교. 모바일 표시 거리는 StreamingEnabled(이미 켜짐) |

## 9. 테스트 계획 (사양 문장 → 스펙, `tests/unit/map/`, 스펙 파일 800줄 제한)
스펙 이름은 사양 문장 그대로. "빠른 설정" = `TestConfig.fast()`, 기본 설정 전체 생성은 plan 스펙에서 한 번만(캐시).
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| 좌표 0~1·월드 변환·Yaw·반올림 | `mapspace.spec`, `mapgeom.spec`(geo) |
| 해안선 x≈0.77, z>0.85 에서 x≈0.98 까지 | `coast.spec`(geo): `shoreX(z)` 표본·`isSea`·부호거리 |
| 큰 강 시작·끝·하구 z 0.39~0.50, 하류가 가장 넓고 상류가 좁다, 지류 (0.35,0.45)→(0.38,0.70)·좁다 | `river.spec`(geo) |
| 항행 가능 구간 = 데이터 마스크: 하류 ≥ 상류, 지류 불가, 바다 가능, 육지 불가, 마스크 = 강 폭 일치 | `navmask.spec`(geo, 기본 래스터) |
| 같은 시드 → 같은 계획 해시, 다른 시드 → 다름, 파생 스트림 독립(순서·횟수 무관) | `mapstreams.spec`(geo), `mapplan_determinism.spec`(plan), `planhash.spec`(plan) |
| 도시 사각형 4개 사양 좌표, 물·도로 위 건물 없음, 건물끼리 겹침 없음, Yaw 90 배수, 건물 수·예상 파트 수 ≤ 예산 | `citylayout.spec`(layout), `mapplan_invariants.spec`(plan) |
| 마을 13~17곳·집 5~15채·간격(도시·기지·물·마을), 숲 = 도시·마을·기지·도로·물 밖·총수 ≤ MaxTrees | `townlayout.spec`, `forestlayout.spec`(layout) |
| 군사기지 5곳 사양 좌표·육지 위·구조물이 육지·해군기지 부두가 해안에 닿음(육지와 바다를 모두 덮음)·함선 소환 지점은 바다·공군기지 활주로 | `baselayout.spec`(layout) |
| 도로 그래프 연결(모든 노드)·바다 위 도로 없음·다리는 강 위에서만·길이 ≤ MaxBridgeLength·하류 폭 큰 강은 건너지 않음 | `roadnetwork.spec`, `roadnetwork_scenarios.spec`(roads: 작은 고정 입력 + 실제 지형) |
| 스폰: 군대 라운드로빈·민간 안전 지점(건물과 겹침 없음·거리 위)·괴수 육지(사람에서 멀리)·바다(항행 가능)·차량 상한 | `spawnplan.spec`(layout) |
| 개체 수 상한·생성 시간 상한·Stats 일관성·Hash 필드·직렬화 가능(순환·함수 없음) | `mapplan_invariants.spec`, `mapplan_budget.spec`(plan) |
| PNG: CRC32 알려진 값·청크 구조·IHDR·필터·미리보기 래스터(작은 계획) | `png.spec`, `preview.spec`(plan) |
**변이 시험**(각 패키지가 자기 파일에 수행, `tests/support/Mutate`): geo — 해안선 제어점 무시(`Coast.shoreX` 가 점 하나만 쓰게), 항행 기준 비교 반대(`>=` → `<`), 스트림 이름 충돌(두 이름이 같은 salt); layout — 건물-물 겹침 검사 삭제, 집 간격·마을 간격 검사 삭제, 부두 길이를 해안 거리 무시; roads — 도로 연결 검사 삭제, 다리 길이 상한 무시, 바다 셀 허용; plan — 해시가 키 정렬을 무시, `validate` 의 한 항목 삭제. 각 변이체가 **어떤 스펙 이름에서 잡혔는지 보고**한다(스펙은 변이체에 같은 검사를 적용해 "실패해야 통과").

## 10. 결정·위험·미결
결정: D-054~D-064(`DECISIONS.md`). 요점: 평평한 지면, Seed + 이름 붙은 스트림, 순수 기하 해안·강(지류 합류점 임시), 항행 마스크 = 20 studs 격자 + 구간 목록, 도로 먼저·건물이 비킴, 마을 = 거리 한 줄 + 양옆 집, 기지 라운드로빈 스폰.
위험:
- **하류 넓은 강 + 도시 두 구역 사이 연결**: 북쪽 도시와 남쪽 도시는 폭 ≤ ~280 인 상류에서만 다리로 이어진다. A* 가 한 노드를 못 잇는 설정이면 `RoadNetwork.build` 가 `error` — 그때는 `NavMinWidth`·`WideRiverWidth`·`MaxBridgeLength` 를 같이 조정(roads 가 보고).
- **Rng.fork 순환 겹침**: 모든 스트림이 같은 mulberry32 순환의 서로 다른 위치에서 시작한다(이름 해시가 다르면 시작 위치가 다르다). 한 스트림이 수백만 번 뽑지 않는 한 겹치지 않는다. 스펙이 이름별 첫 8개 값이 서로 다름을 확인한다.
- **굵은 래스터의 좁은 강 끊김**: 지류 폭 40~60 < 셀 100(fast 설정) → 기하 스펙은 기본 래스터 20 으로(MapTestConfig 머리말).
- **계획 크기**: 건물 수천 개 + 격자 문자열 2개(각 25만 바이트) + 나무 ≤ 8000. 메모리는 수 MB, 해시 순회는 수십만 노드. 서버 부팅 시간 분할은 `opts.Yield`.
- **파트 수**: `EstimatedParts` 는 가정(`PieceWidth`)이다 — 9단계 실제 조각 수·13단계 실측으로 `Budget` 을 조정.
- **지형 기복·강 곡률**: 이번엔 없다(`HeightFn` 자리만). 강 폭 보간은 호 길이 선형이라 급한 굽이에서 폭이 불연속처럼 보일 수 있다(미리보기로 확인, 필요하면 점 추가).
미결(이번 단계에서 결정하지 않음): 지형 기복, 괴수 서식지 규칙(5), 차량 종류·소환(6·10), 도로 위 노면 높이 처리, 3b 의 Terrain 해상도(`Terrain` 4 stud 복셀 vs 격자 20 stud → 3b 가 격자 보간 방식 결정).

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
`Config/Map.luau`·`Names.luau` 는 공용(구현자는 자기 구역 키의 **값만** 조정, 필요한 새 키는 요청). `tests/support/*`·`Data`·`Assets` 는 읽기 전용. 변이 시험·스펙은 각자 파일.
| 패키지 | 소유 파일 | 읽을 범위 |
|---|---|---|
| **geo**(먼저) | `Logic/{MapSpace,MapGeom,MapStreams,Coast,River,NavMask}.luau`; `tests/unit/map/{mapspace,mapgeom,mapstreams,coast,river,navmask,geo_mutation}.spec.luau` | 이 문서 §3.1~3.3·3.8(Terrain)·4(geo 열)·9, 해당 스텁 머리말, `Config/Map.luau`, `Data/MapKinds`, `Util/{Rng,TableUtil}`, `tests/support/{MapTestConfig,Mutate}`, `tests/unit/util/rng.spec` 스타일 |
| **layout** | `Logic/{CityLayout,TownLayout,ForestLayout,BaseLayout,SpawnPlan}.luau`; `tests/unit/map/{citylayout,townlayout,forestlayout,baselayout,spawnplan,layout_mutation}.spec.luau` | 이 문서 §3.1~3.2·3.4~3.6·3.8·4(layout 열)·9, 해당 스텁, **geo 의 실제 구현**(MapSpace·MapGeom·MapStreams·Coast·NavMask), `Config/Map`, `Data/MapKinds`, `tests/support/*`. 도로가 필요하면 작은 고정 `roads = { Segments, Bridges }` 를 만들어 쓴다 |
| **roads** | `Logic/RoadNetwork.luau`; `tests/unit/map/{roadnetwork,roadnetwork_scenarios,roads_mutation}.spec.luau` | 이 문서 §3.1·3.3·3.7·3.8(Roads)·4(Roads 열)·9, 스텁 머리말, **geo 의 실제 구현**(MapGeom·NavMask·River), `Config/Map`, `tests/support/*` |
| **plan**(마지막) | `Logic/{MapPlan,PlanHash}.luau`; `tools/map/{preview.luau,lib/Png.luau,lib/Preview.luau}`; `docs/map/README.md`, `docs/map/map-preview.png`; `README.md`(개발자용 명령에 미리보기 추가); `tests/unit/map/{planhash,mapplan_determinism,mapplan_invariants,mapplan_budget,png,preview,plan_mutation}.spec.luau` | 이 문서 전체, **다른 세 패키지의 실제 구현**, `Config/Map`(Budget·Preview), `tests/support/*`, `tools/check/*` 규약(도구 스타일) |
의존 순서: **geo → (layout ∥ roads) → plan**. layout·roads 는 geo 구현이 끝난 뒤 시험하고, plan 은 `Png`·`Preview`·`PlanHash` 를 먼저 쓰고(독립) 마지막에 `MapPlan` 을 통합한다. 통합 단계(integration)가 그 밖의 모든 파일(`docs/**`·`PROGRESS.md`·`tools/check/apinames_allow.txt`)을 맡고 전체 게이트(`lune run scripts/check`)를 통과시킨다. 각 구현자는 자기 파일에만 `stylua`/`selene` 를 돌린다. git 명령 금지.

## 13. 구현 결과 — 통합 단계에서 확정한 사항(계약과 달라진 점 포함)
- `MapPlan.computeStats(plan, cfg, kit?)`: 세 번째 인자 `kit` 는 선택(숲 비율 계산에 `Coast`·`River` 질의가 필요할 때만; 없으면 `plan.Stats.ForestAreaFraction` 을 재사용). `validate(plan, cfg, kit)` 는 계약 그대로.
- `River.depthAt` 은 선택 인자 `minDepth`(= `Raster.BedStep`)를 받는다. `Nav.Reaches` = `NavMask.reaches(cfg, rivers)` 결과 그대로. `reaches` 는 제어점 사이 보간 폭이 `NavMinWidth` 를 넘는 위치에 시작·끝 점을 새로 삽입한다(셀 대각선 절반 이상 안쪽으로 들여 구간 점이 마스크에서도 항행 가능). 마스크의 항행 가능 강 셀은 모두 구간이 덮는다(navmask.spec 이 검사).
- `NavMask` 는 `require` 금지 규칙 때문에 `Coast`·`River` 의 공식을 복제한다. **해안·강 기하를 바꾸면 세 모듈을 같이 고친다**(`navmask.spec` 의 "모든 셀 중심에서 … 다시 분류한 값과 같다" 가 어긋남을 잡는다). 강 안 판정은 해석(`River.isRiver`)과 격자(`NavMask.classAt`)가 셀 중심에서 같고 셀 경계에서는 최대 한 셀(20 studs) 차이가 난다.
- 도로 단계 ctx 는 `Kit`(Coast·River·NavMask 포함)·`Coast`·`Rivers`·`Water`·`Cfg` 를 갖는다. `RoadNetwork.build` 는 `ctx.Kit.Coast`·`ctx.Kit.River`(물 격자가 있으면 `ctx.Kit.NavMask`)가 없으면 `error`. 노드가 물 위·맵 밖이면 `error`.
- **집이 모자라 빠지는 마을(통합에서 해결)**: 도로를 먼저 깔고 집이 비키므로 `TownLayout.build` 가 집 수 < `HousesMin` 인 마을을 뺄 수 있다. `MapPlan.build` 는 마을 후보를 `Count + Towns.SpareCandidates`(예비 4곳, 앞 `Count` 곳은 예비 없이 뽑은 것과 같다)로 뽑아 앞에서 `Count` 곳만 쓰고, 빠진 마을은 `Town:<ID>` 노드에서 빼고 **다음 예비 후보로 채운 뒤** 도로망을 다시 만든다(최대 `MAX_TOWN_ROAD_ROUNDS` = 8 회, 빠진 후보는 다시 쓰지 않는다). 그래서 `Roads.Nodes` 의 `Town:` 노드와 `Towns` 가 일대일이다(막다른 길 없음, `mapplan_invariants.spec` 이 검사). 시드 3·42·99·123456 에서 예전엔 마을이 10~12곳이었으나 이제 13~15곳이고(`mapplan_towns.spec` 이 여러 시드로 검사), 기본 시드는 15곳이다. 예비로도 못 채우면 `Warnings` 에 "마을이 N곳이다 …" 가 남고, 13곳 미만이면 `validate` 의 마을 수 검사(13~17)가 실패한다. 마을 Id 는 빠진 번호가 비어 있을 수 있다(T03·T08 등).
- `Spawn.VehicleSideOffset` 은 6 → 3(임시값, `Config/Map.luau`). 도로 반폭 + 3 위치가 건물·집과 겹치지 않게.
- `SpawnPlan.build` 의 `parts.Roads.Segments` 는 간선·`CityStreet`·`TownStreet` 전부여야 한다(Id `CS:<구역>-NNNN`·`TS:<마을>` 로 구역을 찾는다). `ForestLayout.build` 의 `obstacles.Roads` 에도 같은 합친 Segments 를 넘긴다(`MapPlan` 이 그렇게 한다).
- 빠른 설정(`TestConfig.fast`, 래스터 셀 100)은 지류 폭(40~60)이 격자에서 끊겨 도시 거리·간선이 물 위로 지나는 위반이 `validate` 에 나온다. 그래서 불변식 스펙은 기본 설정에서만, fast 는 해시 결정성 시험에만 쓴다(필수 수정 아님).
- 기본 설정 결과(시드 7340517): 건물 약 3.4천 채·예상 파트 약 43만(예산 50만), 마을 15곳·집 128채, 나무 약 5.7천 그루, 다리 3개(최장 290), 계획 생성 약 1초(Lune).

## 결과
3a단계(3단계 1/2) 완료. Roblox 와 무관한 **순수 맵 계획**과 PNG 미리보기 도구를 만들었다. 게이트(`lune run scripts/check fix`) 전체 통과: StyLua·Selene·테스트·requires·apinames·rojo build.

### 검증 수치
- 테스트 **2233개 통과, 실패 0, 스펙 84개**(2b 단계 끝 1806개·59개 → +427개·+25개). 맵 스펙 25개는 `tests/unit/map/`.
- 변이 시험(`geo_mutation`·`layout_mutation`·`roads_mutation`·`plan_mutation` 스펙: 해안 제어점 무시, 항행 비교 반대, 스트림 이름 충돌, 건물-물·집·마을 간격 검사 삭제, 부두 길이 무시, 도로 연결·다리 길이·바다 셀 허용, 해시 키 정렬 무시, `validate` 항목 삭제)가 각각 스펙에서 잡힌다.
- 기본 설정(시드 7340517) 계획 생성은 Lune 에서 약 1초(상한 `Budget.MaxBuildSeconds`).

### 실제 구현된 공개 API 요약
| 모듈 | 공개 함수 |
|---|---|
| `MapSpace` | `round2 toWorld toNorm normRectToWorld rotate localToWorld newGrid cellIndex cellCenter` |
| `MapGeom` | `distPointSegment rectFromCenter pointInRect rectsOverlap segmentTouchesRect polylineLength polylineAt`, 공간 색인 `newIndex indexInsert indexQuery` |
| `MapStreams` | `new get salt key` + `Names` 상수 |
| `Coast` | `build shoreX isSea distanceToShore signedDistance depthAt` |
| `River` | `build query isRiver widthAt depthAt(…, minDepth?)` |
| `NavMask` | `build reaches classAt bedDepthAt isWater isNavigableIn`, **`isNavigable(plan, x, z)`**(5·7단계용 O(1) 질의) |
| `CityLayout` | `zones hubs build` |
| `TownLayout` | `sites build` |
| `ForestLayout` | `build spotChecker` |
| `BaseLayout` | `build` |
| `SpawnPlan` | `build newState pick` |
| `RoadNetwork` | `build isConnected` |
| `PlanHash` | `of` |
| `MapPlan` | `build(cfg, opts) validate(plan, cfg, kit) computeStats(plan, cfg, kit?)` |
| `tools/map` | `lune run tools/map/preview [-- --out 경로 | --seed N | --fast]` → `docs/map/map-preview.png`, `Png.crc32/chunk/encode`, `Preview.render/legend` |

계획 데이터 형식은 §3.8 그대로다(`Plan.Terrain.{HeightFn,Coast,Rivers,Water}`, `Nav`, `Zones`, `Buildings`, `Towns`, `Roads`, `Bases`, `Trees`, `Spawn`, `Stats`, `Warnings`). 변경점은 §13 에 있다.

### 알려진 한계
- **Roblox 에 아무것도 만들지 않는다.** Terrain·인스턴스·스폰 공급자·준비 완료 게이트는 3b. 지금 게임 실행 화면은 2단계까지와 같다(임시 회색 스폰 패드 3개).
- 지면은 평평(`HeightFn Flat`). 지형 기복·강 곡률(굽이)은 없다. 강 폭은 호 길이 선형 보간이라 급한 굽이에서 불연속처럼 보일 수 있다.
- 지류 합류점·마을 모양·스폰 계획·부두/활주로 모양은 사양에 없어 임시로 정했다(D-056·D-059·D-062·D-063). 미리보기를 보고 마음에 안 들면 `Config.Map` 값만 바꾸면 된다(키 추가가 필요하면 요청).
- `NavMask` 가 `Coast`·`River` 공식을 복제한다(순수 모듈 `require` 금지 때문). 해안·강 기하를 바꾸면 세 모듈을 함께 고쳐야 하며 `navmask.spec` 이 어긋남을 잡는다.
- 강 안 판정은 해석(`River.isRiver`)과 격자(`NavMask.classAt`)가 셀 경계에서 최대 한 셀(20 studs) 차이가 난다.
- 예상 파트 수(`EstParts`, 약 43만/예산 50만)는 `PieceWidth` 가정이다. 9단계의 실제 조각 수·13단계 실측으로 `Budget` 을 조정해야 한다.
- 시드를 바꾸면 불변식 위반이 나는 시드가 있을 수 있다(미리보기·`validate` 가 항목을 알려 준다). 시드는 `Config.Map.Seed` 한 곳이다.
- `fast` 설정(래스터 100)은 좁은 지류가 끊겨 불변식 스펙에는 쓰지 않는다(해시 결정성에만).

### 다음 단계(3b)에 주는 인수인계
1. 시작 전에 읽을 것: 이 문서 §3.8(계획 형식)·§8(3b 행)·§13, `docs/stages/stage-1.md` §8·D-025(스폰 공급자 계약), `docs/DECISIONS.md` D-054~D-069.
2. `MapService`(제안 Priority 35, `SpawnService` 뒤)에서 `MapKit` + `MapPlan.build(Config.Map, { Kit, Yield })` 로 계획을 만들고(`Yield` 는 `task.wait` 계열, 부팅이 멈추지 않게) 그 `Plan` 만 읽는다. 사양 좌표를 다시 계산하지 않는다.
3. Terrain: `Plan.Terrain.Water`(`Class`·`Bed`·`CellSize`·`OriginX/Z`·`BedStep`, 인덱스 규칙은 `MapSpace.cellIndex`)로 판다. Terrain 복셀(4 studs)과 격자(20 studs)의 해상도 차이는 3b 가 보간 방식을 정한다. **시간 분할·진행 로그·멱등(같은 계획으로 다시 돌려도 같은 결과)**을 지킨다.
4. 인스턴스: 건물·도로·다리·기지 구조물·패드·나무는 `Assets/Map` 에셋 ID(`Data/MapKinds`)이고 **레코드 `Size` 가 에셋 기본 Size 보다 우선**. `Util/Placeholder` 는 `AssetSpec.ShowLabel=false` 를 따른다. `Attr.BuildingId/BaseId/PadId`, `Tag.MapBuilding/BaseStructure`, `Folder.Map…` 을 `Names` 대로 붙인다. 나무(≤ 8000)는 군집 단위로 묶어 만든다.
5. 스폰: **임시 회색 패드를 지우기 전에** 공급자(`registerSpawnProvider`)를 등록하고 nil 을 돌려주지 않는다(D-025). `SpawnPlan.pick` 점의 (x, z)와 `Surface` 로 높이를 정한다(Land/Road = `GroundY` + `Config.Spawn.SpawnHeightOffset`, Sea = `WaterY`).
6. 준비 완료: 모든 생성이 끝나면 `Workspace:SetAttribute(Attr.MapReady, true)`, 계획 해시는 `Attr.MapPlanHash`. 이 전에는 스폰이 일어나면 안 된다.
7. 계획 데이터는 직렬화 가능한 순수 테이블이므로 클라이언트에 보낼 필요가 있으면 `Plan` 전체가 아니라 필요한 부분(예: `Nav`)만 보낸다.
