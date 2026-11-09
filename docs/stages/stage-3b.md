# 3b단계 설계 계약 — 맵 생성: Roblox 연결부(Terrain · 플레이스홀더 인스턴스 · 스폰 공급자 · 준비 완료 게이트) [3단계 2/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 원문 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-070~D-076**, 그리고 D-003·D-006·D-019~D-025·D-054~D-069), 3a 계약 `docs/stages/stage-3a.md`(아래 "3a §N"), 스폰 계약 `docs/stages/stage-1.md` §3.9·§8.
구현자는 자기 소유 파일(§12)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
스캐폴딩(설계자가 이미 만듦, 읽기 전용): `Config/MapBuild.luau`(값 포함) + `Config/{Debug,Ui,Strings,Game,Map}.luau` 추가·수정 키, `Names.luau` 추가분, `default.project.json`(`StreamingIntegrityMode`), `Logic/{TerrainPlan,MapBuildPlan,SpawnRules,MapProgress,TimeSlicer,MapLoadingState}.luau`(시그니처 스텁 `error("미구현")`), `tools/check/apinames_allow.txt`(`GetTagged` 1개 등재), `tests/unit/map/mapbuild_config.spec.luau`(통과 중). **스텁의 시그니처·export type·머리말 주석이 계약이다**(안 쓰는 인자의 `_` 접두어는 구현하며 뗀다). 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- "지형과 물은 Terrain API로 생성하는 스크립트로 만들고, 시드를 고정해 다시 실행해도 같은 결과가 나오게 한다." / "StreamingEnabled를 켠다(100명 + 큰 맵)." (공통)
- "3D 모델 디자인은 … 전부 회색 박스/원기둥 플레이스홀더에 이름표(BillboardGui)를 단다 … 모델 참조는 ID별 에셋 테이블 한 곳에서 관리한다." (공통)
- "군대는 기지에서 스폰한다. 기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다." / "나머지는 숲이고, 작은 마을 15곳 안팎 … 도로가 도시·마을·기지를 잇는다. 차량은 도시와 마을에 기본 스폰된다." (군사기지·맵)
- 맵 섹션(동쪽 바다·큰 강·지류·대도시 2·숲·마을·기지 5곳) — 좌표·크기는 3a 의 `Plan` 이 이미 정했다.
### 하는 것
3a `Plan`(Roblox 와 무관한 순수 계획)을 **읽기만 해서** Roblox 세계로 옮긴다: ① `Terrain`(육지·바다·강·바닥) ② 플레이스홀더 파트(건물·집·도로·다리·나무·기지 구조물·패드·방공 자리·함선 소환 표식) ③ 스폰 공급자(군대·민간인·괴수) 등록과 임시 회색 패드 제거 ④ 준비 완료 게이트(준비 전 스폰 보류) ⑤ 클라이언트 '맵 생성 중… n%' 표시 ⑥ `default.project.json` 의 `StreamingIntegrityMode`. 사양 좌표는 다시 계산하지 않는다.
### 하지 않는 것
지형 기복·강 곡률·맵 가장자리 보호벽, 실제 3D 모양·색·텍스처(지형 색 변경 없음), 미리 구워 두는(bake) 방식, 건물 조각 격자·파괴(9), 기지 HP·방공 포탑 동작(8), 차량 소환(6·7·10), 괴수 서식지 스폰(5), 민간인 파밍 지점(10), 모바일 UI 최종 배치(12), 성능 최적화(13). 계획 데이터를 클라이언트에 보내지 않는다.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Config/MapBuild.luau`, `Config/{Debug,Ui,Strings,Game,Map}` 추가 키, `Names.luau`, `default.project.json` | 순수(Config)/프로젝트 | 수치·문구·이름·스트리밍 설정 | 설계자(완료) |
| `tests/support/{FakeTerrain,VoxelSim}.luau`, `ServiceWorld`·`ClientWorld` 확장(+ 필요하면 `MapWorld.luau`) | 시험 지원 | 가짜 Terrain·복셀 재생기·가짜 워크스페이스/태그/데이터 타입 | test-support |
| `Logic/TerrainPlan.luau` | 순수 | Plan → 지형 연산 목록(Block/Voxels), 복셀 내용 계산 | terrain-logic |
| `Logic/MapBuildPlan.luau` | 순수 | Plan → 파트 레코드 목록(폴더·이름·좌표·속성·태그·충돌) | build-logic |
| `Logic/SpawnRules.luau` | 순수 | 계획 점 → 스폰 Pose(높이·Yaw·NaN 방지·폴백) | build-logic |
| `Logic/MapProgress.luau`, `Logic/TimeSlicer.luau` | 순수 | 단계 가중 진행률·게시 간격, 시간 분할·배치 | build-logic |
| `Services/MapService.luau`, `server/Map/{MapBuilder,TerrainWriter}.luau` | Roblox(서버) | 수명주기·게이트·공급자·Attribute·로그 / 인스턴스 생성 / Terrain 적용 | server-map |
| `Services/SpawnService.luau`(추가만), `Util/Placeholder.luau`(ShowLabel·단일 Part), `ModelFactory.luau`(`hasReal`) | Roblox | 스폰 게이트 API·플레이스홀더 규칙 | server-map |
| `Logic/MapLoadingState.luau`, `Controllers/MapLoadingController.luau`, `Ui/MapLoadingView.luau` | 순수 / Roblox(클라이언트) | 표시 상태·배치 / 연결 / 화면 | client-map |

## 3. 공개 API

공통 규칙은 3a §3 와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류·내부 불변식 위반은 `error`(메시지에 어느 Config 키·Id 인지), `pairs` 순서가 출력에 영향을 주지 않게). 좌표 월드 studs(x=동, z=남), Yaw(도) 0 = 북(-Z), `CFrame.Angles(0, rad(Yaw), 0)`.

### 3.1 `Logic/TerrainPlan` (D-071) — 규칙은 스텁 머리말이 계약
`build(tcfg = Config.MapBuild.Terrain, plan, kit = { Coast, River }, step?) → Result{ PlanHash, VoxelSize, Bottom, SurfaceBottom, Ops, Stats }`, `chunkData(tcfg, plan, kit, op) → { Mat: string, Occ: string }`, `columnDepth(plan, kit, x, z) → number`(0 = 육지 열, 정답 질의), `Role{Air 0, Land 1, Bed 2, Water 3}`, `Phase{Base, Surface, Edge}`.
- 연산 `BlockOp{ Kind="Block", Phase, Role, Min, Max }`(`[Min,Max)` 복셀 경계 정렬, 적용 = `FillBlock(CFrame.new((Min+Max)/2), Max-Min, 재질)`), `VoxelsOp{ Kind="Voxels", Phase, Min, Dims{nx,ny,nz} }`(적용 = `WriteVoxels(Region3.new(Min, Min+Dims×4), 4, materials, occupancy)`, 내용은 `chunkData`).
- 분할: `BlockTile` 쿼드트리 → 균일(전부 육지 / 전부 깊은 바다)은 Block, 경계는 `ChunkColumns` 까지 쪼개 Voxels. Base 슬래브(바닥~`SurfaceBottom`) + Surface + Edge. 출력 순서 Phase(Base→Surface→Edge) → z → x → y. 연산은 서로 겹치지 않는다. 같은 입력 → 같은 배열(해시 같은 계획 → 같은 연산).
- 복셀 내용(열 중심에서 `d = max(Coast.depthAt, River.depthAt(rivers, x, z, BedStep))`, 바닥 `GroundY - d`; 물 열은 바닥 아래 Bed, 바닥 걸친 층은 Bed 부분 점유, `WaterY` 까지 Water, 위는 Air; 육지 열은 `GroundY` 까지 Land)·바이트 인코딩([x][y][z] 순서)·입력 검증 오류·상한(`MaxOps`·`MaxVoxelCells`)은 머리말.
- 균일 판정은 안전 쪽(의심 → 경계). `Coast.signedDistance`·`River.query` 의 거리에 타일 반대각선 절반 + `ClassifyMargin` + **강 폭 테이퍼 보정**(폭은 호 길이 선형 보간이라 중심선 최근점 폭만으로는 부족)을 반영한다. 정확성은 §9 의 무작위 열 표본 스펙이 증명한다.
- 성능 목표(Lune, 기본 설정 전체): `build` ≤ 5초, `chunkData` 한 개 ≤ 100 ms. 예상 규모: Block 수백 + Voxels 수백 개, 칸 수 수백만(`MaxVoxelCells` 1600만 이하).

### 3.2 `Logic/MapBuildPlan` (D-072) — 규칙은 스텁 머리말이 계약
`build(cfg = Config.MapBuild, plan, deps = { Kinds = Data/MapKinds, Assets = {[에셋ID]=Spec}, Names }, step?) → Result{ PlanHash, Folders, Records, Stats }`. `PartRecord{ Id, Name, Folder, Asset, Pos, Yaw, Size, Label?, Attrs?, Tags?, CanCollide, CastShadow }`.
| 개체(Plan) | 폴더(`Workspace.Map/…`) | 에셋 | 크기(x,y,z) | 중심 y | 속성·태그 |
|---|---|---|---|---|---|
| 건물·집 `Buildings` | `Buildings/<Zone>` | `Kinds.BuildingKinds[Kind].Asset` | (w, Height, d) | GroundY + Height/2 | Attr BuildingId, Tag MapBuilding |
| 도로 `Roads.Segments` | `Roads/Arterial`·`CityStreet`·`TownStreet` | `Kinds.RoadKinds[Kind].Asset` | (Width, 두께, 길이 + Width×RoadEndExtend×2). 늘린 길이가 `MaxPartLength` 를 넘으면 N 조각(Id·이름 `<Id>#n`)으로 균등 분할 | GroundY + RoadTopOffset − 두께/2 | 없음 |
| 다리 `Roads.Bridges` | `Roads/Bridges` | `Kinds.BridgeAsset` | (Width, 두께, Length). `MaxPartLength` 를 넘으면 같은 식으로 분할 | GroundY + BridgeTopOffset − 두께/2 | 없음 |
| 나무 `Trees` | `Trees/G<열>_<행>`(위치 격자 `TreeGroupSize`) | `Kinds.TreeAsset` | (d, h, d) 원기둥 | GroundY + h/2 | 없음 |
| 기지 구조물 `Bases[].Structures` | `Bases/<BaseId>` | `Kinds.StructureKinds[Kind].Asset` | (w, h, d) | GroundY + h/2 | Attr BaseId·StructureId, Tag BaseStructure, 이름표 |
| 군인·소환 패드, 방공 자리 | `Bases/<BaseId>` | `Kinds.PadKinds[Soldier/Ground/Air/AntiAir].Asset` | 패드 Size(w,d) × 에셋 높이 / 방공 = 에셋 크기 | GroundY + h/2 | Attr BaseId·PadId, Tag BasePad, 이름표 |
| 함선 소환 지점 `ShipSpawns` | `Bases/<BaseId>` | `Kinds.PadKinds.Ship.Asset` | 에셋 크기 | WaterY + ShipMarkerRaise + h/2 | 위와 같음, `CanCollide = CollideShipMarkers` |
레코드 수 = Plan 개체 수(건물 + 도로 선분 + 다리 + 나무 + 구조물 + 패드·표식. 긴 선분·다리는 `MaxPartLength`(Roblox `Part.Size` 축 상한 2048 에 여유를 둔 임시값 2000) 때문에 조각 수만큼 늘어난다), 모든 레코드의 Size 축 ≤ `MaxPartLength`, 이름·Id 유일, 위치는 맵 안·지면 위, 도로·다리 윗면 규칙, 이름표는 `ShowLabel ~= false` 에셋만(`Label`), 폴더 분배·`Stats` 일관성, 총 파트 수 ≤ `Budget.MaxParts` / 폴더 수 ≤ `MaxFolders` / 폴더당 ≤ `MaxRecordsPerFolder` 는 스펙이 검사한다(`build` 는 error 하지 않고 `Stats` 로 보고).

### 3.3 `Logic/SpawnRules` (D-073) — 규칙은 스텁 머리말이 계약
`poseFor(spawnCfg = Config.MapBuild.Spawn, spawnHeightOffset = Config.Spawn.SpawnHeightOffset, plan, point) → Pose?`, `fallbackPose(...) → Pose`, `pick(deps = { SpawnPlan }, spawnCfg, spawnHeightOffset, plan, faction, state, rng) → (Pose, source)`. `Pose{ x, y, z, Yaw, Surface, PointId? }`. Land/Road 높이 `GroundY + offset`, Sea `WaterY + SeaHeightOffset`. `pick` 은 **절대 nil·NaN·무한대를 돌려주지 않는다**(요청 진영 → Civilian → Military → Monster → `fallbackPose`), `source` = `"Plan"|"Alternate"|"Fallback"`.

### 3.4 `Logic/MapProgress` / 3.5 `Logic/TimeSlicer` — 규칙은 스텁 머리말이 계약
`MapProgress.new(Config.MapBuild.Progress.Weights)` / `set(tracker, phase, done, total)` / `finish` / `value`(0~1 단조) / `shouldPublish(tracker, now, interval)` / `markPublished`. 단계 = `MapProgress.Phases`(Plan, Terrain, Instances, Finish). `TimeSlicer.new{ Budget, Clock, Yield, MaxStepsPerSlice? }` / `:step(n?) → 양보했는가` / `:yieldNow()` / `TimeSlicer.batches(total, size)`; 필드 `Steps`, `Yields`.

### 3.6 `MapService` (서버, Priority 35) — `Services/MapService.luau`
```lua
MapService.Ready: Signal                    -- :Connect(function(ok: boolean) end) 성공·실패 종료 때마다 한 번(다시 만들면 또)
MapService.isReady(): boolean               -- 지형·인스턴스·공급자까지 끝났고 오류 없음(= Workspace Attr.MapReady)
MapService.hasFailed(): boolean             -- 마지막 실행이 실패(= Attr.MapFailed ~= nil)
MapService.getPlan(): Plan?                 -- 읽기 전용(TableUtil.deepFreeze). 계획 생성 전이거나 계획 단계 실패면 nil
MapService.getBase(baseId: string): Base?   -- Plan.Bases 에서 Id 로. 없으면 nil
MapService.getGroundY(): number             -- plan.GroundY, 계획이 없으면 Config.Map.GroundY
MapService.getWaterY(): number              -- plan.WaterY, 없으면 Config.Map.GroundY - Config.Map.WaterDrop
MapService.isNavigable(x: number, z: number): boolean   -- NavMask.isNavigable(plan, x, z) 래퍼. 계획이 없으면 false
MapService.pickSpawn(faction: string): SpawnRules.Pose? -- SpawnRules.pick 결과. 계획이 없으면 nil
MapService.getReport(): Report?             -- { Phases = { Plan = {Seconds}, Terrain = {Seconds, Ops, Blocks, VoxelChunks, VoxelCells, SlowestSeconds}, Instances = {Seconds, Parts, Folders}, Finish = {Seconds} }, TotalSeconds, PlanHash } (13단계 입력)
```
**수명주기**
- `Init(ctx)`: 대기 금지. `ctx.Services.SpawnService.holdSpawns(Config.MapBuild.Run.SpawnGateKey)`(게이트 닫기), Workspace Attr `MapReady=false`·`MapProgress=0`·`MapFailed=nil`·`MapPlanHash=nil` 초기화, `Ready` 시그널 생성(모듈 로드 때 만들어 두기).
  - **[구현 차이]** 실제 `Init` 은 `MapPlanHash` 를 `Run.SkipTerrainIfHashMatches == false`(기본)일 때만 지운다(굽기 대비로 켜져 있으면 장소 파일에 든 해시를 `Start` 가 비교해야 하므로 남긴다).
  - **[알려진 한계]** `Start` 를 다시 불러 재생성하다가 실패하면 임시 패드가 이미 지워진 뒤라 공급자도 패드도 없다(재시작은 개발·시험용, 라이브 경로 아님).
  - 시험은 `MapPlan`·`TerrainPlan` 대체와 `luau.load` 코드 실행이라 느리다(전체 게이트의 상당 부분은 맵 스펙이다).
- `Start(ctx)`(별도 스레드): 이미 실행 중이면 경고 후 반환. 시작 시 게이트를 다시 닫고 이전 결과를 정리(`Workspace.Map` 폴더 삭제, 이전 공급자 해제 — 멱등). 워치독 `task.delay(Run.TimeoutSeconds)`. 파이프라인(전체 `pcall`, 실패 단계 이름 기억):
  1. **Plan**: `MapKit`(shared) + `MapPlan.build(Config.Map, { Kit, Yield = 슬라이서 step, Progress = 단계 진행, Validate = Run.ValidatePlan })`. 결과 `plan` 깊게 얼림.
  2. **Terrain**(`Debug.MapSkipTerrain` 면 건너뜀, `Run.SkipTerrainIfHashMatches` 이고 `Attr.MapPlanHash == plan.Hash` 이고 Terrain 이 비어 있지 않으면 건너뜀): `Attr.MapPlanHash` 를 먼저 지움 → `TerrainPlan.build` → `TerrainWriter.apply`(Clear → 연산 순서대로 `FillBlock`/`chunkData`+`WriteVoxels`, 연산마다 `pcall`, 시간 분할, 진행률, 느린 연산 경고).
  3. **Instances**(`Debug.MapSkipInstances` 면 건너뜀): `MapBuildPlan.build` → `MapBuilder.build`(폴더 먼저, 레코드 배치 단위 시간 분할, 진행률).
  4. **Finish**: 스폰 공급자 등록(`Data.Factions.List` 의 세 진영, 해제 함수 보관) → `SpawnService.removeTempPads()` → `Workspace` Attr `MapPlanHash = plan.Hash` → `MapReady = true` → `MapProgress = 1` → `SpawnService.releaseSpawns(key)` → `Ready:Fire(true)`. **이 순서는 계약이다**(공급자 → 패드 제거 → Ready·게이트 열기). 공급자가 있기 전에 패드를 지우면 허공 스폰(D-025).
  - 어느 단계든 오류(또는 워치독 만료): `Log.error("Map", …)`, `Attr.MapFailed = 단계 이름`("Plan"|"Terrain"|"Instances"|"Finish"|"Timeout"), `MapProgress = 1`, 공급자는 등록하지 않는다(이미 등록했다면 해제), 임시 패드 유지, 게이트 열기, `Ready:Fire(false)`. 이미 만든 인스턴스·지형은 지우지 않는다.
  - **[리뷰 수정: 실패 뒤 스폰 높이]** 실패 경로는 "임시 패드 유지 + 게이트 열기"인데, 지형이 이미 만들어진 뒤(Instances·Finish 실패, 워치독, `SkipTerrainIfHashMatches`)에는 패드가 지형 속에 묻히면 스폰 캐릭터도 땅속에 낀다. 그래서 `Config.Spawn.Pads` 의 y 를 지면 윗면(`Config.Map.GroundY` = 20) 이상인 21(패드 두께 2 → 아랫면이 지면에 닿음)로 올렸다. `stage1_consistency.spec` 이 "패드 윗면 ≥ GroundY"를, `mapservice_failure_sim.spec` 이 "Terrain 성공 후 Instances/Finish 실패 → 세 진영 스폰 y ≥ GroundY"를 확인한다. (공급자로 폴백 위치를 주는 방식은 Terrain 이 안 만들어졌을 때 허공이라 택하지 않았다.)
  - **실행 토큰(오케스트레이터 보강)**: `Start` 는 실행마다 증가하는 `runId` 를 만들고 **모든 단계 경계와 시간 분할 양보 직후**에 `runId` 가 현재 값과 같은지 확인한다. 워치독이 만료되면 `runId` 를 먼저 무효화(증가)한 뒤 위 실패 처리를 하므로, 늦게 끝나는 낡은 파이프라인은 다음 확인 시점에서 조용히 종료하고 Attribute·공급자·게이트·패드·`Ready` 에 아무것도 하지 않는다(실패 뒤에 뒤늦게 `MapReady` 가 되거나 공급자가 등록되는 일이 없다). 다시 `Start`(멱등 재실행)해도 같은 방식으로 낡은 실행이 종료된다. `mapservice_failure_sim.spec` 이 "워치독 만료 뒤 늦게 끝나는 파이프라인이 아무것도 하지 않음"을 검사한다.
- 공급자 `fn(player)`: `pose = MapService.pickSpawn(faction)` → `CFrame.new(pose.x, pose.y, pose.z) * CFrame.Angles(0, math.rad(pose.Yaw), 0)`. nil 을 돌려주지 않는다(`pickSpawn` 이 계획이 있을 때 항상 Pose). 난수 `Rng`·`SpawnPlan.newState()` 는 서비스가 보유(시드 = `Random.new():NextNumber()` 에서 파생, 계획 결정성과 무관).
- 로그(`[Kaiju][Map]`, `Run.LogPhaseTimes`): 단계마다 한 줄(소요 초·연산/파트 수), 마지막에 총 소요, `Debug.MapLogVerbose` 면 타일·배치 단위 Debug 로그. 진행률 게시는 `MapProgress.shouldPublish`(간격 `ProgressPublishInterval`) 일 때만 `workspace:SetAttribute(Names.Attr.MapProgress, 값)`.

### 3.7 `SpawnService` 추가(D-073) — 기존 함수·동작 불변, 추가만
```lua
SpawnService.holdSpawns(key: string)      -- 게이트 닫기(열쇠 추가). 같은 열쇠 중복은 하나. key 가 비어 있지 않은 문자열이 아니면 error
SpawnService.releaseSpawns(key: string)   -- 열쇠 제거. 마지막 열쇠였다면 다음 Heartbeat 에 곧바로 대기자를 처리(pollElapsed 를 PollInterval 로). 모르는 열쇠는 무시
SpawnService.isSpawnHeld(): boolean
SpawnService.removeTempPads()             -- Workspace/SpawnPads 폴더 Destroy + padInfos 비움. 없으면 아무 일도 안 한다(멱등)
```
`tryBegin` 맨 앞에서 `isSpawnHeld()` 이면 **상태를 바꾸지 않고** 반환(`SpawnFlow.beginSpawn` 전). 진행 중인 스폰(`Spawning`)은 막지 않는다. `Init` 은 열쇠를 지우지 않는다. 기본(열쇠 없음)은 열림.

### 3.8 `MapBuilder`·`TerrainWriter`(서버 내부, `src/server/Map/`)
`MapBuilder.build(env, result)`/`clear(env)`, `TerrainWriter.apply(env, terrainResult)`/`clear(env)` — `env` = `{ workspace, Config, Names, Assets, ModelFactory, Placeholder, CollectionService, Slicer, Progress(done, total), Log }`(시험이 주입). 형식은 server-map 이 정하되 규칙은 아래.
- **[구현된 env 형식]** `MapBuilder.build(env, result)`: `env = { workspace, Config, Names, Assets, ModelFactory, Placeholder, CollectionService, Slicer, Verbose, Log, Progress(done,total) }`, `result` = `MapBuildPlan.Result`(`Folders` 는 앞에서부터 그대로 만들면 부모가 먼저, 경로는 `/` 구분, `Workspace.Map` 아래; 루트 4개는 레코드가 없어도 포함). `PartRecord.Label == nil` 이면 이름표 없음(건물·도로·나무), 있으면 글자는 Id 전체, `Instance.Name` 은 접두를 뗀 `Name`. 함선 표식(`MapPad_Ship`)·방공 자리(`MapPad_AntiAir`)는 `Shape = Cylinder`, Size = `{지름, 높이, 지름}`. `TerrainWriter.apply(env, terrainResult)`: `env = { workspace, Config, Log, Slicer, Verbose, RoleMaterials{[Role]=재질 이름}, Progress, ChunkData(op) }`, Phase 순서대로 적용(연산은 서로 겹치지 않음), Voxels 는 적용 직전에 `ChunkData(op)` 호출, 점유 = Occ 바이트 / 255. `TerrainWriter.isEmpty(env)` 는 `Terrain.MaxExtents` 로 판단.
- **[열 분류(D-071 보충)]** 수면 바로 아래 층이 바닥을 가로지르면 그 층을 Water 로 쓴다: 깊이 d = 0 육지, 0 < d <= WaterDrop 마른 바닥, d > WaterDrop 물. 그래서 바닥 높이는 최대 `VoxelSize` 만큼 낮게 보일 수 있다.
- 파트: 레코드마다 에셋 ID 별로 `ModelFactory.hasReal(asset)`(없으면 false, 결과는 실행 동안 캐시)가 거짓이면 **단일 Part**(`Placeholder.buildPart`), 참이면 `ModelFactory.create` 의 모델(크기 조정 없음, 모든 BasePart `Anchored`). 둘 다 `Name = record.Name`, 속성·태그(`CollectionService:AddTag`) 적용, `Anchored = true`, `CanCollide`·`CastShadow` 는 레코드 값. 배치 CFrame = `CFrame.new(Pos) * CFrame.Angles(0, rad(Yaw), 0)`(원기둥은 Roblox Cylinder 의 길이 축이 X 라서 `* CFrame.Angles(0, 0, rad(90))` 를 더해 세운다, `Size = (높이, 지름, 지름)`). **`.Parent` 는 마지막에 지정**. 폴더는 `Instance.new("Folder")`(두 번째 인자 금지), 경로의 부모 먼저.
- `Placeholder`(server-map 소유): `build` 가 `spec.ShowLabel == false` 면 이름표를 만들지 않는다(기존 에셋 동작 불변: `ShowLabel` 생략 = true). 새 `buildPart(id, spec, options{ Size?: Vector3, Label?: string, Labels?, LabelMaxDistance? }) → Part`(`Body` 와 같은 스타일, 이름표는 `ShowLabel ~= false` 이고 `Labels ~= false` 일 때만, 글자 `options.Label or spec.Label`). `ModelFactory.hasReal(id): boolean` 추가(기존 `create` 불변).
- Terrain: `terrain:Clear()`(`ClearBeforeBuild`), Block → `FillBlock(CFrame.new(중심), Vector3.new(크기), Enum.Material:FromName(재질 이름))`, Voxels → `chunkData` 의 바이트를 `materials[x][y][z]`(`Enum.Material`)·`occupancy[x][y][z]`(= 바이트/255)로 펼쳐 `WriteVoxels(Region3.new(min, max), 4, …)`. Terrain 메서드가 yield 하는지·한계는 문서에 없다 → 호출 전후 상태에 의존하지 않고, 연산마다 `os.clock` 으로 시간을 재 로그·경고(`VoxelChunkTimeWarnSeconds`)한다.

### 3.9 클라이언트: `Logic/MapLoadingState` + `MapLoadingController`(Priority 55) + `Ui/MapLoadingView`
`MapLoadingState.compute(ui = Config.Ui.MapLoading, strings = Config.Strings.MapLoading, input{ Progress, Ready, Failed, SinceDone }, shownPercent) → ViewModel{ Visible, Percent, Text, IsFailure }`, `layout(ui, screen{w,h}) → Rect`, `otherHudRects(Config.Ui, screen, factionCount) → { [이름]=Rect }`(겹침 시험용, factionCount = `Data/Factions.List` 길이).
- **[구현 확정]** `otherHudRects` 의 반환 이름: `ChangeButton`, `Countdown`, `Points`, `ShopButton`, `ClanButton`, `FactionPanel`(가운데 진영 선택 패널: 폭 min(PanelWidth, 화면 너비 - 2 × 여백), 높이 min(내용 높이, 화면 높이 - 2 × 여백), 가운데 정렬; 처음 고르는 상태의 가장 낮은 패널). 알약은 휴대폰 화면 전부(360x640·667x375·844x390·932x430)와 PC 800x600 에서 낮아진 진영 패널의 아래쪽과 겹친다(알약은 `Active=false` 라 입력은 막지 않는다; 겹치는 화면 목록을 스펙이 못 박아 둔다, 최종 배치는 12단계). `Ui.MapLoading` 값은 `PillSize = {300, 40}`, `AnchorY = 0.89`(휴대폰 가로 667x375 에서 상점·클랜 버튼과 겹쳐 0.84·52 에서 내렸다). `compute` 해석: `Ready == false` 만 있어도(진행률 없음) 0% 로 보이고, 실패(`Failed`)가 완료(`Ready`)보다 우선한다.
- 컨트롤러: `Init` 에서 View 생성(`PlayerGui` 가 이미 있으면; 없으면 `Start` 에서 `WaitForChildTimeout` 대기), Workspace Attribute(`MapProgress`·`MapReady`·`MapFailed`)를 `GetAttributeChangedSignal` 로 구독하고 **변경이 있을 때만** `compute` → `View:Render`(`task.defer` 로 같은 프레임 합치기). 실패·완료 뒤 숨김은 `task.delay` 로 한 번(매 프레임 갱신 금지, `Heartbeat` 연결 없음). 외부 공개 함수 없음. 모든 연결은 `Janitor`.
- View: `MapLoadingView.new({ Parent, Config }) → View`, `View:Render(vm: ViewModel)`, `View:Destroy()`. `ScreenGui "MapLoading"`(`ResetOnSpawn=false`, `DisplayOrder = Config.Ui.MapLoading.DisplayOrder`, 안전 영역), `UIScale = Config.Platform` 배율, 투명한 `Hud` 틀(`PointsHudView` 선례) 안에 알약 `TextLabel`(`TextScaled`, 입력을 막지 않는다 — `Active=false`). 배치는 `MapLoadingState.layout`, 문구는 `vm.Text`, 실패면 `FailedTextColor`.

## 4. Config 키 (`Config/MapBuild.luau`, 값은 파일에 있음 — 전부 임시값, 엔진 상수만 "고정값(엔진)")
| 하위 | 키(요지) | 패키지 |
|---|---|---|
| `Run` | `SpawnGateKey SliceBudgetSeconds ProgressPublishInterval TimeoutSeconds ValidatePlan SkipTerrainIfHashMatches LogPhaseTimes` | server-map |
| `Progress.Weights` | `Plan Terrain Instances Finish`(합계 1) | build-logic |
| `Terrain` | `VoxelSize(4, 고정값) ClearBeforeBuild LandThickness BlockTile MaxBlockSize ChunkColumns ClassifyMargin LandMaterial BedMaterial MaxOps MaxVoxelCells VoxelChunkTimeWarnSeconds VoxelCostCells` | terrain-logic |
| `Parts` | `RoadTopOffset RoadEndExtend BridgeTopOffset MaxPartLength ShipMarkerRaise TreeGroupSize MaxPartsPerSlice CastShadow{Buildings,Roads,Trees} Collide{ShipMarkers,Pads}` | build-logic |
| `Budget` | `MaxParts MaxFolders MaxRecordsPerFolder` | build-logic |
| `Spawn` | `SeaHeightOffset FallbackPosition{X,Z} FallbackExtraHeight` | build-logic |
추가·수정된 다른 섹션: `Config.Debug.{MapSkipTerrain, MapSkipInstances, MapLogVerbose}`, `Config.Ui.MapLoading`(배치·색·시간), `Config.Strings.MapLoading.{Loading, Failed}`, `Config.Game.Streaming.IntegrityMode`, **`Config.Map.WaterDrop` 3 → 4**(D-071, `Plan.WaterY` = 16). 관계(설계자가 만든 `tests/unit/map/mapbuild_config.spec` 이 이미 검사): 가중치 합 1, `GroundY`·`WaterY`·`Coast.SeaDepth`·`BlockTile`·`MaxBlockSize` 가 `VoxelSize` 의 배수, `MaxBlockSize ≤ BlockTile`, `LandThickness ≥ max(Rivers.MaxDepth, Coast.SeaDepth) + 2×VoxelSize`, `Parts.TreeGroupSize > 0`, `MaxPartsPerSlice ≥ 1`, 재질 이름이 `Enum.Material` 에 존재하는 알려진 이름(Grass/Sand/Mud/…).

## 5. Names (추가됨)
`Attr.MapProgress`(Workspace, number 0~1, 서버만 설정), `Attr.MapFailed`(Workspace, string 실패 단계, 성공이면 nil), `Attr.StructureId`(기지 구조물 인스턴스), `Tag.BasePad`. (3a 에서 이미 추가: `Attr.MapReady/MapPlanHash/BuildingId/BaseId/PadId`, `Tag.MapBuilding/BaseStructure`, `Folder.Map*`.)

## 6. 리모트 프로토콜
없음. 클라이언트는 리모트 대신 **Workspace Attribute**(`MapProgress`·`MapReady`·`MapFailed`·`MapPlanHash`)만 읽는다(스트리밍과 무관하게 복제됨, 서버 값은 표시 전용 — 클라이언트는 아무것도 확정하지 않는다). 클라이언트가 서버에 보내는 요청이 없으므로 서버 검증 대상도 없다. 스폰·소환 확정은 전부 서버(`SpawnService`).

## 7. 수명주기·Priority
`MapService` Priority **35**(`SpawnService` 30 뒤, 10~19 기반 · 20~49 코어 규약). `Init` 은 게이트 닫기·초기 Attribute 만(대기 금지), `Start` 에서 파이프라인(대기 가능, 별도 스레드). `SpawnService.Start` 가 만든 임시 패드는 `MapService.Start` 의 마지막 단계에서 지운다(`Start` 는 Priority 순으로 스레드가 시작되고 `SpawnService.Start` 는 yield 없이 끝나므로 패드가 먼저 있다). 클라이언트 `MapLoadingController` Priority **55**(진영 선택 50 뒤). 서비스끼리 `require` 하지 않는다: `MapService` 가 `SpawnService` 를 `ctx.Services.SpawnService` 로 쓰고, `src/server/Map/*` 는 서비스가 아닌 도우미 모듈이라 `MapService` 가 `script.Parent.Parent:WaitForChild("Map")` 로 `require` 한다(`requires` 점검이 통과해야 한다).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 4(전투) | 지면·건물 충돌 = 3b 파트(`Anchored`, `CanCollide`). 건물 `Tag.MapBuilding`·`Attr.BuildingId`. 변경 없음 |
| 5(괴수) | `MapService.getPlan()`, `isNavigable`, `getPlan().Spawn.Monster`, 스폰 공급자 교체: `SpawnService.registerSpawnProvider("Monster", fn)` 가 3b 공급자를 대체(진영당 하나). 수면 `getWaterY()` |
| 6·10(차량·민간) | `getPlan().Spawn.Vehicles/Civilian`, 군 소환 패드 = `Tag.BasePad` 인스턴스(`Attr.BaseId`·`PadId`) 또는 `getBase(id).SummonPads` |
| 7(함선) | `getBase("BaseNaval").ShipSpawns`(+ `Tag.BasePad` 표식), `isNavigable`, `getPlan().Nav.Reaches`, `getWaterY()` |
| 8(방공·재건) | `Tag.BaseStructure` + `Attr.BaseId`·`StructureId`, `getBase(id).TotalMaxHp`·`Structures[].MaxHp`, 방공 자리 = `Tag.BasePad` 중 `AntiAirSlots` Id(`<BaseId>/AA<n>`) |
| 9(건물 파괴) | `Tag.MapBuilding` + `Attr.BuildingId` ↔ `getPlan().Buildings[].Id`. 3b 건물은 단일 Part 이므로 9단계가 manifest 조각 모델로 교체/분해한다 |
| 12·13 | `Config.Ui.MapLoading` 최종 위치, `MapService.getReport()`·`[Kaiju][Map]` 로그, 파트 수 `Budget.MaxParts` 와 실측 비교 |
| 모두 | `MapService.Ready`/`isReady()` 로 맵 준비를 기다린다(준비 전 스폰은 게이트가 막는다). `Ready` 는 실패에도 발화하므로 `ok` 를 확인한다 |

## 9. 테스트 계획 (사양 문장 → 스펙, `tests/unit/map/` 와 지정한 곳; 스펙 파일 800줄 제한)
기본 설정 계획은 스펙 한 곳에서 한 번만 만들어 캐시(`tests/support/MapKit`). 소형 시험은 `MapTestConfig.fast()` 계획(해시·구조 시험용).
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| 지형과 물은 Terrain API 연산으로 만든다(Block + Voxels), 같은 시드 → 같은 연산(배열·해시), 다른 시드 → 다름 | `terrainplan.spec`(terrain-logic) |
| 연산 수 ≤ `MaxOps`, 칸 수 ≤ `MaxVoxelCells`, 모든 경계가 복셀 정렬, 연산끼리 겹치지 않음(정방향·역방향 재생이 같다), Phase 순서 | `terrainplan.spec` |
| 입력 검증 오류(GroundY/WaterY 비정렬, 두께 부족, MaxBlockSize 초과, HeightFn 비 Flat) 메시지에 Config 키 | `terrainplan.spec` |
| 연산 재생(VoxelSim)이 Plan 의 바다·강·육지와 일치(표본 점 분류 불일치율 상한, 해안 램프·강둑 마른 바닥 허용 띠 제외), 바다 동쪽·강 중심선 물·균일 타일 안 무작위 열이 전부 균일, 수면 = WaterY, 항행 가능 강 셀 = 물, 육지 윗면 = GroundY | `terrainplan_voxelsim.spec`(terrain-logic, test-support 의 `VoxelSim`) |
| 연산 순서 의존 케이스: 파낸 뒤 채움(Air 블록 → 뒤의 연산이 이긴다), 겹치는 가상 입력의 "뒤가 이김" 규칙 | `voxelsim.spec`(test-support), `terrainplan_voxelsim.spec` |
| 가짜 Terrain 이 호출을 기록·지연·실패 주입하고 최대 블록 크기 초과를 거절 | `faketerrain.spec`(test-support) |
| 레코드 수 = Plan 개체 수, 이름·Id 유일, 위치가 맵 안·지면 위, 건물 중심 y = GroundY + 높이/2, 도로·다리 윗면 규칙, 나무 세움·폴더 분배, 이름표는 ShowLabel 켜진 에셋만, 속성·태그, 결정적 순서·입력 불변, 파트·폴더 예산 | `mapbuildplan.spec`, `mapbuildplan_budget.spec`(build-logic) |
| 스폰 높이·Yaw·NaN 방지·바다 점 높이·폴백 체인·라운드로빈 보존·`pick` 이 nil 을 돌려주지 않음(후보 없는 계획 포함) | `spawnrules.spec` |
| 진행률 단조 증가·0~1·가중 합계 1·게시 간격 / 시간 분할 양보 횟수·배치 나누기·시계 주입 | `mapprogress.spec`, `timeslicer.spec` |
| Config 정합(가중치 합·정렬·재질 이름·Debug 키·Names·Strings·Ui 키) | `mapbuild_config.spec`(설계자 스캐폴딩, 통과 중·읽기 전용) |
| 연결부 시뮬레이션(D-020, 실제 소스 그대로): 게이트가 준비 전 스폰을 막고 준비 후 한꺼번에 처리 | `tests/unit/faction/spawngate_sim.spec`(server-map; 기존 `spawnservice_sim` 의 세계 만들기 방식을 복사해 새 파일로) |
| MapService: 순서(공급자 → 패드 제거 → 속성 → 게이트 열기 → Ready), Init 에서 게이트 닫힘·대기 없음, 지형·인스턴스가 시간 분할(양보 횟수), 진행률 단조·게시 간격, 로그 항목, 디버그 토글, 공급자가 nil/NaN 을 돌려주지 않음, 지형 연산·파트가 계획과 일치(가짜 Terrain 호출 수·파트 수·폴더 구조) | `mapservice_sim.spec`(server-map) |
| 실패: 단계별 오류 주입 → `MapFailed`·패드 유지·공급자 미등록·게이트 열림·`Ready(false)`·워치독 만료, 멱등 재실행(두 번 돌려도 같은 호출 목록·폴더 비움), `SkipTerrainIfHashMatches` | `mapservice_failure_sim.spec`(server-map) |
| 플레이스홀더: `ShowLabel=false` 면 이름표 없음, 단일 Part 원기둥이 선다, 실제 모델 경로(`hasReal`) | `placeholder_map_sim.spec`(server-map) |
| 프로젝트: `StreamingIntegrityMode` 일치 | `tests/unit/project/project_sync.spec`(server-map 수정) |
| 클라이언트: 진행률·완료·실패 표시 상태, 서버 정보 없으면 숨김, 겹침 없음(여러 화면 크기), 컨트롤러가 Attribute 변경에만 갱신, `ResetOnSpawn=false`, 모바일 배율 | `maploadingstate.spec`, `client_maploading_sim.spec`(client-map) |
**변이 시험**(각 패키지가 자기 파일에 수행, `tests/support/Mutate`, 변이체마다 어느 스펙 이름에서 잡혔는지 보고): terrain — 균일 판정 여유(`ClassifyMargin`) 제거, 강 깊이 무시(`River.depthAt` 항 삭제), 파낸 뒤 채움 순서 뒤바꿈; build — 도로 윗면 오프셋 무시, `ShowLabel` 무시, 이름 중복 허용, 스폰 `pick` 이 폴백 없이 nil 반환; server — 공급자 등록 전에 패드 제거, 게이트를 `Ready` 전에 열기, `tryBegin` 의 게이트 검사 삭제, 실패 경로가 게이트를 열지 않음; client — 완료 뒤 숨김 삭제. 이름은 `terrain_mutation`/`build_mutation`/`server_map_mutation`/`client_map_mutation` `.spec`.

## 10. 결정·위험·미결
결정: D-070~D-076(`DECISIONS.md`). 요점: 런타임 생성 + 게이트(+ 워치독·실패 시 패드 유지), 순수 지형 연산(쿼드트리 Block/Voxels, 열 중심 해석 평가), 수면 4 정렬(`WaterDrop` 4), 단일 Part 레코드, 스폰 게이트·공급자 폴백 체인, Attribute 전용 클라이언트 표시, `PauseOutsideLoadedArea`.
위험:
- **Terrain 처리 속도·최대 영역·yield 여부는 공식 문서에 없다**(`FillBlock`·`WriteVoxels` 모두). 그래서 크기·배치 단위가 전부 Config 이고 단계별 시간을 로그로 남긴다. 느리면 `ChunkColumns`·`BlockTile` 조정 또는 후속 단계에서 굽기. **Studio 에서 사용자가 확인**한다(PROGRESS 사용자 확인 목록).
- 수면(WaterY 16)이 지면보다 4 낮아 얕은 가장자리 띠가 마른 모래다(D-071). 마음에 안 들면 `WaterDrop` 을 줄이고 부분 점유 처리를 추가해야 한다(큰 변경).
- 균일 타일 판정이 틀리면 지형이 잘못 칠해진다 → 무작위 열 표본 스펙 + 안전 여유. 강 폭 테이퍼가 가장 틀리기 쉬운 곳.
- 단일 Part 건물은 9단계 조각 분해 때 교체된다(데이터 `BuildingId` 가 연결 키). 실제 모델 교체 시 크기 맞춤은 하지 않는다.
- 파트 약 9.4천 + 나무 군집 폴더 수백 개: StreamingEnabled 로 클라이언트 부하는 거리 규칙. 서버가 한꺼번에 만들 때 복제 폭주는 배치 시간 분할로 완화(13단계 실측).
- `PauseOutsideLoadedArea` 는 아직 불러오지 않은 영역에서 게임플레이를 멈춘다: 스폰 직후 `RequestStreamAroundAsync`(1단계 `StreamTimeout` 3초)로 완화하지만 실제 느낌은 사용자가 확인.
- 게이트 동안 진영 선택 화면 문구(대기 중 카운트다운이 0 으로 보일 수 있음)는 12단계 UI 점검에서 다듬는다.
미결(이번에 정하지 않음): 지형 기복·강 곡률, 맵 가장자리 보호, 굽기 방식, 괴수 서식지 스폰(5), 실제 모델 크기 맞춤, 도로 노면 높이 처리(지형이 평평하다).

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio Play 에서: ① 맵 생성 소요 시간(콘솔 `[Kaiju][Map]` 로그)과 지형 모양(바다 동쪽·큰 강·지류·강 하구, 해안 완만한 경사) ② 수면 높이와 마른 모래 띠가 보기 괜찮은지 ③ 건물·도로·다리·나무·기지·패드가 3a PNG 미리보기와 맞는지, 도로 깜박임(z-파이팅) ④ 게이트 동안 '맵 생성 중… n%' 문구가 진영 선택 화면·포인트·상점·클랜 버튼과 겹치지 않는지(PC·모바일 에뮬레이터), 준비 후 스폰 위치가 기지/도시/숲인지 ⑤ 스트리밍(`PauseOutsideLoadedArea`)이 걷거나 스폰할 때 거슬리지 않는지 ⑥ 임시 회색 패드가 사라졌는지.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
`Config/MapBuild.luau`·`Names.luau`·`Config/Ui.luau` 등은 공용(구현자는 자기 구역 키의 **값만** 조정, 필요한 새 키는 요청). `Data`·`Assets`·3a 모듈은 읽기 전용(Placeholder·ModelFactory 만 server-map 이 수정). 같은 파일을 두 패키지가 소유하지 않는다.
| 패키지 | 소유 파일 | 읽을 범위 |
|---|---|---|
| **test-support**(먼저) | `tests/support/{FakeTerrain,VoxelSim,MapWorld}.luau`(새 파일), `tests/support/{ServiceWorld,ClientWorld}.luau`(확장: 가짜 워크스페이스 — `Terrain` 자식·`FindFirstChild`·`SetAttribute/GetAttribute/GetAttributeChangedSignal`·`Parent` 트리, `CollectionService`(AddTag/HasTag/GetTagged), `Vector3/CFrame(new, Angles, 곱)/Region3.new/Color3/Enum.Material(FromName)/PartType/SurfaceType`, `Random.new`, `task.wait/cancel`, `os.clock` 가짜, 서버 `Map` 폴더 마운트(`MapService` 의 `script.Parent.Parent:WaitForChild("Map")` 해석), ClientWorld 의 workspace 속성·`task.delay`); `tests/unit/map/{faketerrain,voxelsim,serviceworld_map}.spec.luau` | 이 문서 §3.1·3.6·3.8·9, `tests/support/{ServiceWorld,ClientWorld,MapKit,MapTestConfig}.luau`, `tests/unit/faction/{spawnservice_sim,client_ui_sim}.spec.luau`(세계 만들기 선례), `Logic/{TerrainPlan(머리말),Coast,River,NavMask}.luau`(VoxelSim 정답 비교용), `Util/Placeholder.luau`(가짜가 받쳐야 할 API) |
| **terrain-logic** | `Logic/TerrainPlan.luau`; `tests/unit/map/{terrainplan,terrainplan_voxelsim,terrain_mutation}.spec.luau` | 이 문서 §3.1·4(Terrain 열)·9, `TerrainPlan` 머리말, **`Logic/{Coast,River,NavMask,MapSpace}.luau` 실제 구현**, `Config/{Map,MapBuild}.luau`, `tests/support/{FakeTerrain,VoxelSim,MapKit,MapTestConfig,Mutate}.luau`, 3a §3.3·3.8(Terrain) |
| **build-logic** | `Logic/{MapBuildPlan,SpawnRules,MapProgress,TimeSlicer}.luau`; `tests/unit/map/{mapbuildplan,mapbuildplan_budget,spawnrules,mapprogress,timeslicer,build_mutation}.spec.luau` | 이 문서 §3.2~3.5·4·5·9, 각 스텁 머리말, `Logic/{SpawnPlan,BaseLayout,CityLayout,RoadNetwork,ForestLayout}.luau`(출력 형식·Id 규칙, 3a §3.4~3.8), `Data/MapKinds`, `Assets/Map`, `Config/{Map,MapBuild,Spawn,Debug,Ui,Strings,Game}.luau`, `Names.luau`, `tests/support/{MapKit,MapTestConfig,Mutate}.luau` |
| **server-map**(마지막 서버) | `Services/MapService.luau`, `src/server/Map/{MapBuilder,TerrainWriter}.luau`, `Services/SpawnService.luau`(추가만), `Util/Placeholder.luau`, `ModelFactory.luau`; `tests/unit/map/{mapservice_sim,mapservice_failure_sim,placeholder_map_sim,server_map_mutation}.spec.luau`, `tests/unit/faction/spawngate_sim.spec.luau`, `tests/unit/project/project_sync.spec.luau`(수정: `StreamingIntegrityMode`) | 이 문서 전체, `docs/stages/stage-1.md` §3.9·§8(스폰 계약)·D-025, **terrain-logic·build-logic 의 실제 구현**, `Services/SpawnService.luau`·`Util/{Placeholder,Log,Signal,Janitor,TableUtil}`·`ModelFactory`·`MapKit`, `Config/{Map,MapBuild,Spawn,Debug}.luau`, `Data/Factions`, `tests/support/*`, `tests/unit/faction/spawnservice_sim.spec.luau`(세계 선례), `tools/check/{requires 규약}` |
| **client-map** | `Logic/MapLoadingState.luau`, `Controllers/MapLoadingController.luau`, `Ui/MapLoadingView.luau`; `tests/unit/map/{maploadingstate,client_maploading_sim,client_map_mutation}.spec.luau` | 이 문서 §3.9·4(Ui)·5·9, `Logic/MapLoadingState` 머리말, `Config/{Ui,Strings,Platform}.luau`, `Ui/PointsHudView.luau`·`Controllers/DataController.luau`(구조 선례), `Ui/FactionSelectView.luau`(배치 계산식), `tests/support/ClientWorld.luau`, `tests/unit/faction/client_ui_sim.spec.luau` |
의존 순서: **test-support → (terrain-logic ∥ build-logic ∥ client-map 의 `MapLoadingState`) → (server-map ∥ client-map 의 컨트롤러·View)**. 통합 단계(integration)가 그 밖의 모든 파일(`docs/**`·`PROGRESS.md`·`tools/check/apinames_allow.txt`·`README.md`)을 맡고 전체 게이트(`lune run scripts/check`, 약 3분 — 맵 스펙이 느리다)를 통과시킨다. 각 구현자는 자기 파일에만 `stylua`/`selene` 를 돌린다. git 명령 금지.

## 결과
3b단계(3단계 2/2) 완료 — **3단계 전체 완료**. 3a `Plan` 을 Roblox 세계로 옮기는 연결부를 만들었다: Terrain(육지·바다·강), 플레이스홀더 파트(건물·집·도로·다리·나무·기지 구조물·패드·방공 자리·함선 표식), 스폰 공급자와 임시 패드 제거, 준비 완료 게이트, 클라이언트 '맵 생성 중… n%' 표시, StreamingIntegrityMode. 게이트(`lune run scripts/check fix`) 전체 통과: StyLua·Selene·테스트·requires·apinames·rojo build(총 약 215초, 테스트가 약 212초 — 맵 스펙이 대부분).

### 검증 수치
- 테스트 **2712개 통과, 실패 0, 스펙 105개**(3a 끝 2233개·84개 → +479개·+21개). 맵 스펙은 `tests/unit/map/` 에 모여 있고, 스폰 게이트 시뮬레이션은 `tests/unit/faction/spawngate_sim.spec`, 스트리밍 설정 일치는 `tests/unit/project/project_sync.spec`.
- 변이 시험(`terrain_mutation`·`build_mutation`·`server_map_mutation`·`client_map_mutation`): 균일 판정 여유 제거, 강 깊이 무시, 파낸 뒤 채움 순서 뒤바꿈, 도로 윗면 오프셋 무시, `ShowLabel` 무시, 이름 중복 허용, `pick` 의 폴백 제거, 공급자 등록 전 패드 제거, 게이트를 `Ready` 전에 열기, `tryBegin` 게이트 검사 삭제, 실패 경로가 게이트를 열지 않음, 완료 뒤 숨김 삭제가 각각 스펙에서 잡힌다.
- 지형 정확성은 순수 연산 목록을 `tests/support/VoxelSim` 으로 재생해 3a 계획(바다·강·육지·항행 격자)과 대조하고, 균일 타일 안 무작위 열 표본으로 확인한다. Roblox 연결부(`MapService`·`MapBuilder`·`TerrainWriter`·`SpawnService`·클라이언트 화면)는 가짜 Roblox 환경(가짜 Terrain 포함)에서 **실제 소스를 그대로 실행**하는 시뮬레이션 스펙으로 시험했다. 실제 엔진 동작은 PROGRESS 의 사용자 직접 확인 목록.

### 실제 구현된 공개 API 요약
| 모듈 | 공개 API |
|---|---|
| `Logic/TerrainPlan` | `build(tcfg, plan, kit, step?) → { PlanHash, VoxelSize, Bottom, SurfaceBottom, Ops, Stats }`, `chunkData(tcfg, plan, kit, op) → { Mat, Occ }`, `columnDepth(plan, kit, x, z)`, `Role`, `Phase` |
| `Logic/MapBuildPlan` | `build(cfg, plan, deps, step?) → { PlanHash, Folders, Records, Stats }`(`PartRecord`) |
| `Logic/SpawnRules` | `poseFor`, `fallbackPose`, `pick`(절대 nil·NaN 아님, `source` = Plan/Alternate/Fallback) |
| `Logic/MapProgress` | `new set finish value shouldPublish markPublished`, `Phases` |
| `Logic/TimeSlicer` | `new` → `:step(n?)`·`:yieldNow()`, `batches(total, size)`, 필드 `Steps`·`Yields` |
| `Logic/MapLoadingState` | `compute layout otherHudRects` |
| `MapService`(서버, Priority 35) | `Ready: Signal(ok)`, `isReady() hasFailed() getPlan() getBase(id) getGroundY() getWaterY() isNavigable(x, z) pickSpawn(faction) getReport()` |
| `SpawnService`(추가) | `holdSpawns(key) releaseSpawns(key) isSpawnHeld() removeTempPads()` |
| `server/Map/MapBuilder`·`TerrainWriter` | `MapBuilder.build(env, result)/clear(env)`, `TerrainWriter.apply(env, terrainResult)/clear(env)/isEmpty(env)` |
| `Util/Placeholder`·`ModelFactory` | `Placeholder.buildPart(id, spec, options)`, `ShowLabel=false` 지원, `ModelFactory.hasReal(id)` |
| 클라이언트 | `MapLoadingController`(Priority 55, 외부 공개 함수 없음), `MapLoadingView.new/Render/Destroy` |
| Workspace Attribute | `MapProgress`(0~1)·`MapReady`·`MapFailed`(실패 단계)·`MapPlanHash` — 서버만 쓰고 클라이언트는 표시에만 읽는다 |

### 구현 중 확정된 것(설계 대비)
- `Init` 은 `MapPlanHash` 를 `SkipTerrainIfHashMatches == false`(기본)일 때만 지운다(D-077).
- 실행 토큰 `runId`: 워치독 만료·재실행 뒤 낡은 파이프라인은 조용히 종료한다(D-078).
- 실패 경로가 임시 패드를 유지하므로 `Config.Spawn.Pads` 의 y 를 지면 윗면 이상(21)으로 올렸다(D-079).
- 수면 정렬을 위해 `Config.Map.WaterDrop` 3 → 4(`WaterY` 16)(D-071), 알약 `AnchorY` 0.89(D-080).

### 알려진 한계
- **Terrain 처리 속도·최대 영역·yield 여부는 공식 문서에 없다.** 크기·배치 단위는 전부 `Config.MapBuild` 이고 단계별 시간·가장 느린 연산을 `[Kaiju][Map]` 로그와 `MapService.getReport()` 로 남긴다. 실제 Studio 소요 시간은 아직 모른다(사용자 확인). 너무 느리면 `ChunkColumns`·`BlockTile` 조정 또는 후속 단계에서 굽기.
- 지면은 평평하고 지형 기복·강 곡률·맵 가장자리 보호벽은 없다. 수면(16)이 지면(20)보다 4 낮아 수면 아래 깊이 4 미만인 가장자리 띠(해안 약 13 studs, 강둑)는 마른 모래이고, 바닥 높이가 최대 한 복셀(4 studs) 낮게 보일 수 있다(D-071).
- 지형 색을 바꾸지 않는다(재질만: 육지 Grass, 바닥 Sand, 물 Water). 실제 모델·텍스처·건물 모양은 없다(전부 회색 박스/원기둥 + 이름표).
- 건물은 단일 Part 이다. 9단계가 manifest 조각 모델로 교체·분해한다(연결 키 `Attr.BuildingId` ↔ `Plan.Buildings[].Id`). `ModelFactory.hasReal` 경로는 실제 모델이 들어와도 레코드 `Size` 로 늘리지 않는다.
- `MapService.Start` 를 개발·시험 목적으로 다시 불러 재생성하다가 실패하면 임시 패드가 이미 지워진 뒤라 공급자도 패드도 없다(라이브 경로가 아님).
- `SkipTerrainIfHashMatches` 는 기본 꺼짐이며 실제 엔진에서 `Terrain.MaxExtents` 가 지형이 있을 때 0 크기가 아닌지에 의존한다(사용자 확인). `task.cancel` 로 워치독을 취소하는 것도 실제 Studio 에서 확인 대상이다.
- 가운데 진영 선택 패널이 낮은 화면(휴대폰 전부·PC 800x600)에서 아래쪽의 '맵 생성 중' 알약과 겹친다(알약은 입력을 막지 않고 맵 생성 중에만 보임). 겹치는 화면 목록은 `maploadingstate.spec` 이 못 박아 두고 해소는 12단계. 게이트 동안 진영 선택 화면의 부활 카운트다운 문구도 12단계에서 다듬는다.
- 서버가 한꺼번에 만든 파트(약 9.4천 개 + 나무 군집 폴더 수백 개)의 복제 부하와 `PauseOutsideLoadedArea` 의 체감은 실측하지 못했다(13단계·사용자 확인).
- 게이트가 열린 직후 대기 중이던 스폰 요청이 한꺼번에 처리된다(1단계 한계와 같은 줄기, 13단계).

### 다음 단계(4단계)에 주는 인수인계
1. 시작 전에 읽을 것: 이 문서 §8(다음 단계가 의존하는 계약)·이 결과 섹션, `docs/stages/stage-2a.md` §8(`PointsService.awardKill/awardDamage` 규약), `docs/stages/stage-2b.md` §8(`RelationService.canDamage`·클랜), `docs/SPEC.md` 의 군대·민간인·공통 섹션, `docs/DECISIONS.md` D-008·D-028(포인트 적립 규칙), D-070~D-081(맵).
2. 맵 준비는 `MapService.isReady()` / `MapService.Ready`(실패에도 발화하므로 `ok` 확인)로 기다린다. 스폰은 준비 전 게이트가 막는다. 4단계 전투 코드는 `MapService.getPlan()` 을 읽기 전용으로만 쓰고 Plan 을 직접 고치지 않는다.
3. 충돌·히트 대상: 건물·도로·다리·기지 구조물은 전부 `Anchored` 단일 Part 이고 건물은 `Tag.MapBuilding` + `Attr.BuildingId`, 기지 구조물은 `Tag.BaseStructure` + `Attr.BaseId`·`StructureId`, 패드·방공 자리·함선 표식은 `Tag.BasePad`. 지면은 Terrain(육지 윗면 y = `GroundY` 20, 수면 y = `WaterY` 16)이다. 히트스캔의 Raycast 는 Terrain·건물 파트에 맞는다. 도로·다리 윗면은 `GroundY` + 0.3 / 0.8.
4. 스폰: 군대 = 기지 패드 라운드로빈, 민간인 = 도시·마을, 괴수 = 임시 지점(5단계가 `SpawnService.registerSpawnProvider("Monster", fn)` 으로 서식지 규칙 공급자로 대체, 진영당 하나). 임시 회색 패드는 맵 준비 때 사라진다.
5. 데미지·포인트: 서버가 확정한다. 피아 판정은 `RelationService.canDamage`(같은 클랜 데미지 없음, 괴수↔인간은 클랜 무관), 포인트는 `PointsService.awardKill/awardDamage`(과잉 데미지 제외한 유효 데미지를 넘긴다, `MaxDamagePerAward` 한도). 클라이언트는 발사·조준 입력만 보내고 서버가 모든 것을 검증한다.
6. 수치는 `Config` 에 "임시값" 주석과 함께, 순수 판정(탄도·히트·데미지 계산)은 `src/shared/Logic` 에 `require` 없이 두고 Lune 테스트를 붙인다.
