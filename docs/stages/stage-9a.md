# 9a단계 설계 계약 — 건물 파괴 런타임(manifest 기반 조각·지지 붕괴·30분 복구·잔해) [9단계 1/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, manifest 형식 `docs/MANIFEST_FORMAT.md`, 결정 `docs/DECISIONS.md`(**D-218~D-229**, 그리고 D-020·D-054~D-081·D-103~D-128·D-142~D-156·D-202~D-217), 이전 계약 `stage-8.md`(§3.8 BaseService·§8), `stage-3b.md`(§3.2 건물·기지 구조물 레코드), `stage-5a.md`(Attacked)·`stage-6b.md`(Exploded).
구현자는 자기 소유 파일(§12)만 수정한다. **기존 서비스(`MapService`·`MonsterService`·`ProjectileService`·`BaseService`·`MapBuilder`)는 수정하지 않는다**(D-228: 신호·공개 API 만 쓴다). 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/{Destruction(새),Debug(Destruction),Platform(DebrisScale)}` · `Assets/Destruction`(새) · `Data/BuildingModels`(새) · `Names`(Tag `BuildingPiece`·Folder `BuildingPieces`·`DebrisFx`·Remote `DestructionDebris`) · `Logic/{BuildingManifest,Support,SpatialGrid,PieceSelect,RestorePlan,DebrisPlan}`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, `_` 접두어는 구현하며 뗀다) · `docs/MANIFEST_FORMAT.md` · `tools/check/apinames_allow.txt`(`JSONDecode`) · `tests/unit/destruction/destruction_config.spec`(통과 중). 값이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- 건물 파괴: "**모든 건물과 기지 구조물은 조각 단위로 구성되고, 조각 정보는 manifest.json(조각별 이름, 경계 상자, 부피, 층 번호, 인접·지지 관계)으로 관리한다. 괴수 접촉과 중화기(전차/미사일/함포/항공 무장) 피격 시 조각이 떨어져 나간다. 소총은 파괴하지 못한다. 아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다. 파괴된 건물은 30분 뒤 원상 복구한다. 잔해는 일정 시간 뒤 제거한다. 지금은 플레이스홀더 건물을 박스 조각 격자로 만들되, 같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체되게 한다.**"
- 괴수: "근접 공격을 하고, 지나가는 건물을 파괴한다." / 공통: 서버 권한, PC·모바일, 3D 디자인 추측 금지(회색 박스), 수치는 Config 임시값, 순수 로직은 Lune 테스트.
### 하는 것 (D-218)
(1) manifest 형식·검증·박스 격자 생성기·조회 (2) **지연 분할**: 건물은 평소 3b 단일 프록시, 처음 피해 때 조각으로 전환 (3) 피해 입력 3종(괴수 근접·괴수 접촉·중화기 폭발) (4) 지지 붕괴 (5) 30분 복구 (6) **기지 구조물 연동**(HP 정본 = BaseService, 조각은 HP 비율을 따라감) (7) 클라이언트 잔해 연출 (8) 시험 지원·시험.
### 하지 않는 것
`tools/fracture`(9b)·실제 3D 모델 조각·**서버 물리 잔해**·건물 안 사람 피해·낙석 피해·소리·영속 저장. 방공 포탑(`Tag.AntiAirTurret`)은 대상이 아니다. 소총(`Bullet`)은 파괴 경로 자체가 없다.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/DestructionWorld.luau`(새), `ServiceWorld`·`ClientWorld`(`opts.destruction` 최소 확장; 필요하면 `BaseWorld`·`MapWorld` 최소 확장) | 시험 지원 | 가짜 건물 프록시·계획·괴수 상자·폭발 신호·조각 읽기·연출 기록 | test-support |
| `Logic/BuildingManifest` | 순수 | 형식·검증·박스 격자 생성·색인·좌표 변환 | destruct-logic |
| `Logic/Support` | 순수 | 접지 판정·붕괴(선형 시간) | destruct-logic |
| `Logic/SpatialGrid` | 순수 | XZ 격자 색인(반경·상자 질의) | destruct-logic |
| `Logic/PieceSelect` | 순수 | 폭발·상자·부채꼴 → 조각, HP 비율 → 조각 | destruct-logic |
| `Logic/RestorePlan` | 순수 | 첫 파괴 시각·30분 복구·분할 상한·가장 오래된 것 | destruct-logic |
| `Logic/DebrisPlan` | 순수 | 연출 이벤트 묶음·수신자·클라이언트 예산·낙하 계산·형식 검증 | destruct-logic |
| `Services/DestructionService`(새, 85) | Roblox(서버) | 사이트 장부·피해 입력·분할/복구 작업·기지 연동·연출 전송 | destruct-server |
| `server/Destruction/{SiteBuilder,PieceFactory}`(새) | Roblox(서버) | 계획→사이트·manifest 캐시 / 조각 파트 생성·프록시 숨김·실제 모델 훅 | destruct-server |
| `Controllers/DebrisController`(77) + `Ui/DebrisFx` | Roblox(클라) | 이벤트 수신·검증·예산·잔해 파트 낙하 | destruct-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변(상태 객체만 변경)·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 nil/빈 결과). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. **규칙의 정본은 스텁 머리말**이며 아래는 요점·연결 방식이다. 조각은 `BuildingManifest.index` 의 **번호**로 다룬다.

### 3.1 `BuildingManifest`(D-220)
`validate(cfg, manifest) → (ok, errors)`(외부 입력, 오류 문구 목록) · `index(manifest) → Index`(ByName·Volumes·TotalVolume·Min/Max·Floors·Neighbors·SupportedBy·Supports(역방향)·Grounded) · `generateBox(Config.Destruction.Grid, { Name, Width, Depth, Floors, FloorHeight }) → Manifest`(층마다 둘레 벽 구간 `2nx+2nz` + 코어 1, 이름 `<Name>_<층>_<구간>`, 위층 벽 ← 아래 같은 구간 ± `SupportSpread`, 항상 `validate` 통과) · `pieceCount`·`signature`(크기별 캐시 키)·`specOfBuilding`·`specOfStructure`(층 수 = `ceil(h / StructureFloorHeight)`) · 좌표 `toLocal/toWorld/toLocalDir/toLocalBox/worldBoundsXZ/boundsDistance`(`Pose = { X, Y(지면), Z, Yaw }`, Yaw 규약 = `StructureMelee` 와 같음).
### 3.2 `Support`(D-221)
`newAlive` · `unsupported(index, alive)` · **`remove(index, alive, removed) → collapsed`**(alive 를 변경: 제거 + 접지와 끊긴 조각 연쇄 붕괴, 한 번의 너비 우선 탐색 O(조각+간선)) · `aliveCount/aliveVolume/standingRatio`. 접지 규칙 = **OR**(서 있는 받침이 하나라도 있으면 선다, 접지 조각 = `SupportedBy` 빈 조각).
### 3.3 `SpatialGrid`(D-220)
`new(cellSize)` · `insert(grid, id, minX, minZ, maxX, maxZ)` · `remove` · `queryCircle(grid, x, z, r) → { id }`(상자까지 거리 <= r, **Id 오름차순**) · `queryBox` · `count/has/boundsOf/clear`.
### 3.4 `PieceSelect`(D-221·D-224) — 전부 건물 로컬 좌표
`byBlast(index, alive?, center, radius, max) → { Hit{Index,Distance} }` · `byBox(index, alive?, box, padding, max)`(괴수 몸체 접촉) · `byFan(index, alive?, attack, Config.Destruction.Melee, max)`(`StructureMelee` 와 같은 수직·거리·부채꼴 근사) · `forHpRatio(index, alive, hpRatio, impact?, { remove = Support.remove }, maxRemove) → { Removed, Collapsed, RemainingVolume, More }`(남은 부피가 `hpRatio × 전체 부피` 에 **가장 가깝게**: `remaining - Volume(다음)/2 <= target` 이면 멈춤, 충격에 가까운 조각 우선·없으면 위층부터, alive 복사본에서 시뮬레이션). `alive == nil` = 전부 서 있음(분할 전 점검용).
### 3.5 `RestorePlan`(D-223)
`new` · `markDamaged(plan, cfg, id, now, { Timed, Evictable, Weight }) → { IsNew, Evict }`(**이미 있으면 변화 없음 = 추가 피해가 복구를 늘리지 않는다**; 새로 등록한 뒤 Evictable 개수 > `MaxFractured` 또는 Weight 합 > `MaxWeight` 이면 **방금 등록한 것을 뺀 가장 오래된 것**부터 Evict) · `due(plan, cfg, now)`(경계 포함, 시계 뒤로 점프 보정) · `release/restoreAt/remaining/has/count/evictableCount/evictableWeight/ids/clear`. `cfg = { RestoreSeconds(× Debug.RestoreTimeScale), MaxFractured, MaxWeight }`.
### 3.6 `DebrisPlan`(D-222)
서버: `newQueue` · `push(queue, cfg, item) → accepted`(`MaxPendingPieces` 상한, 같은 SiteId 합침) · `flush(queue, cfg, now) → { Event }`(`FlushInterval`·`MaxEventsPerFlush`·이벤트당 `MaxPiecesPerEvent` 고르게 솎기) · `recipients(cfg, event, players)`(`RecipientRadius`·가까운 순·`MaxRecipientsPerEvent`) · `payload(event, groundY, seq)`. 클라이언트: `parsePayload(cfg, payload) → Parsed?` · `budget(cfg, scale, live, requested)` · `launch(cfg, dir, rand)`(난수 5번 고정 순서) · `state(cfg, launch, pos0, size, groundY, age)`(해석적 낙하·착지 정지) · `transparency(cfg, age)`(nil = 제거).

### 3.7 `DestructionService`(서버, Priority 85) — `Services/DestructionService.luau`
```lua
DestructionService.PiecesRemoved: Signal   -- :Connect(function(siteId: string, removed: number, collapsed: number, cause: string) end)  cause = "Melee"|"Contact"|"Blast"|"BaseHp"  (조각이 실제로 줄 때마다, 직접 + 붕괴 개수)
DestructionService.SiteRestored: Signal    -- :Connect(function(siteId: string) end)  원상 복구가 끝날 때(논리 상태 복구 시점, 조각 파트 삭제는 뒤에 이어질 수 있다)
DestructionService.isReady(): boolean
DestructionService.getSite(siteId: string): { Id, Kind, IsBase: boolean, BaseId: string?, State: "Intact"|"Fracturing"|"Fractured", PieceCount: number, AliveCount: number, StandingRatio: number, RestoreAt: number? }?   -- 복사본, 모르면 nil
DestructionService.getFracturedCount(): number            -- 분할 중·분할된 일반 건물 수(기지 구조물 제외)
DestructionService.restoreSite(siteId: string): boolean   -- 즉시 복구(시험·진단용. 있었으면 true)
DestructionService.getCounters(): { Sites, Fractured, Fractures, Restores, Evictions, PiecesRemoved, PiecesCollapsed, MeleeAttacks, ContactTicks, ContactSkipped, BlastEvents, BlastIgnored: { [string]: number }, DebrisEvents, DebrisDropped, JobsQueued, JobsDropped, ManifestFallbacks, Ticks }
```
- **사이트 = 건물 하나(일반) 또는 기지 구조물 하나.** `SiteBuilder.build` 가 맵 준비 때(`MapService.Ready(true)`, 이미 준비면 `Start`) 만든다: 일반 건물 = `plan.Buildings`(Id = `Building.Id`, 프록시 = `Tag.MapBuilding` + `Attr.BuildingId` 인스턴스), 기지 구조물 = `plan.Bases[].Structures`(Id = `Structure.Id`, 프록시 = `Tag.BaseStructure` + `Attr.StructureId`; `BaseService.getStructures(baseId)[i].Instance` 와 같은 것). Pose = `{ X = Center.x, Y = groundY, Z = Center.z, Yaw }`. manifest = `Data/BuildingModels` 의 출처대로(Generated: `specOf*` → `generateBox`, **`signature` 로 한 번만 만들어 `index` 와 함께 캐시** / Model: `PieceFactory.loadManifest` 실패 시 Generated 로 폴백, `ManifestFallbacks`). 사이트 경계(`SpatialGrid` 등록) = `worldBoundsXZ(pose, manifest.Size)`. 프록시가 없으면 경고 한 번(사이트는 만들되 숨길 프록시가 없다). 이전 사이트·조각은 전부 복구·삭제한다(맵 재생성).
- **상태**: `Intact`(분할 전, `Alive = nil`) → 첫 조각 제거 시 `Fracturing`(조각 파트 생성 중) → `Fractured`. 논리 상태(`Alive` 마스크)는 **즉시** 갱신하고 파트는 따라온다: 아직 안 만든 조각이 이미 죽었으면 만들지 않는다. 복구하면 `Epoch` 를 올려 진행 중인 작업을 무효화(MapService 의 runId 와 같은 방식)하고 `Intact`.
- **분할(D-219)**: 첫 제거 때 `RestorePlan.markDamaged`. 조각 수 <= `ImmediateMaxPieces` 면 같은 호출 안에서 모든 서 있는 조각을 만든다. 넘으면 작업 큐(Fracture 작업)에 넣고 단일 작업 스레드(`task.spawn`)가 `TimeSlicer`(`SliceBudgetSeconds`·`PiecesPerSlice`, 양보 `task.wait`)로 나눠 만든다(큐가 `MaxQueuedJobs` 면 `JobsDropped` 후 논리 상태만 반영 — 조각 파트가 없는 채 프록시가 남아 있다가 다음 피해 때 다시 시도). **마지막 조각을 만든 뒤에** 프록시를 숨긴다(`ProxyHiddenTransparency`·`CanCollide`·`CanQuery`·`CanTouch` 끔, 원래 값 보관). 조각 = `Folder(Workspace.BuildingPieces/<사이트 Id>)` 아래 앵커된 파트(§3.8).
- **일반 건물 피해**: 모두 `damagePieces(site, hitIndices, cause, impact)` 한 곳으로: `Support.remove` → 존재하는 조각 파트 `Destroy` → `RestorePlan.markDamaged`(`Timed = true`, `Evictable = true`, `Weight = 조각 수`) → 새 건물이면 분할 시작, `Evict` 목록은 `restoreSite` → 연출 `DebrisPlan.push` → `PiecesRemoved:Fire`. 그 밖에 `Debug.Destruction.Disabled` 면 모든 피해 입력을 무시(`Ignored`) — 중화기(전차·미사일·함포)의 기지 구조물 HP 피해(`blastStructure`)도 함께 꺼진다(괴수 근접은 BaseService 가 직접 처리). 잔해 연출 조각 크기는 `Debris.Client.MaxPieceSize` 로 눌러 담는다(긴 코어 조각 때문에 이벤트 전체가 클라이언트에서 버려지는 것을 막음).
  - **(가) 근접**: `MonsterService.Attacked` 구독. `MonsterService.getStats(player)` nil 이면 무시. `SpatialGrid.queryCircle(origin, range + RangePadding)` → 일반 건물만(기지 구조물은 BaseService 가 같은 신호로 처리하므로 **건너뛴다 — 이중 피해 금지**) → 사이트 경계까지 가까운 순 `MaxSitesPerAttack` → `PieceSelect.byFan`(`toLocal`·`toLocalDir`; `AngleDegrees`·`VerticalReach` 는 `info`) → 합계 `MaxPiecesPerAttack`.
  - **(나) 접촉**: 아래 §3.9.
  - **(다) 중화기**: `ProjectileService.Exploded` 구독. **`Config.Destruction.Blast.Kinds[kind] == true`** 인 종류만(기본 `Heavy`; 방공 포탄 `Explosion`·`Bullet` 은 `BlastIgnored[kind]`). 질의 `queryCircle(position, radius)` → 가까운 순 `MaxSitesPerBlast` 사이트. 일반 건물 = `byBlast(toLocal(position), radius, 남은 MaxPiecesPerBlast)`. 기지 구조물 = §3.8 의 HP 경로. 군인이 자기 기지를 부수는 것은 허용(D-227): 공격자 진영을 보지 않는다.
- **복구 틱**: Heartbeat 연결 하나 + 누적기 3개(`CheckInterval` 1초 복구 확인 / `Contact.TickInterval` 0.25초 접촉 / `Debris.FlushInterval` 0.1초 연출 전송·기지 구조물 이어 떼기). 복구 = `RestorePlan.due` 목록을 `restoreSite`: 프록시 즉시 복원 → `Alive = nil` → `RestorePlan.release` → 조각 폴더 삭제(조각 수 > `ImmediateMaxPieces` 면 Destroy 작업으로 `PiecesPerSlice` 씩 나눠) → `SiteRestored:Fire`. `Debug.Destruction.RestoreTimeScale` 는 `RestorePlan` 의 `RestoreSeconds` 에 곱해 넘긴다.
- **수명주기**: `Init(ctx)`(대기 금지·재호출 안전: 연결은 Janitor, 작업 스레드는 중복 생성 금지): `Net.event(Names.Remote.DestructionDebris)`, `MapService.Ready` 연결(ok → 사이트 새로 만들기, 아니면 비움), `MonsterService.Attacked`·`ProjectileService.Exploded`·`BaseService.StructureDamaged`/`BaseRebuilt` 연결, Heartbeat. `Start(ctx)`: `MapService.isReady()` 면 만든다. 서비스가 없으면 그 입력만 건너뛴다(nil 검사). `ctx.Services.{MapService,MonsterService,ProjectileService,BaseService}`.

### 3.8 기지 구조물 연동(D-224) — HP 정본은 BaseService
- 중화기 폭발: 각 기지 구조물 사이트의 `boundsDistance(size, toLocal(position)) <= radius` 이면 `damage = Projectile.explosionDamage({ Radius = radius, FullRadius, EdgeRatio }, 무기 폭발 피해, 거리) × Base.HeavyDamageMultiplier`(무기 값은 `Config.VehicleWeapons[weaponId].Projectile.{ExplosionDamage, ExplosionFullRadius, ExplosionEdgeRatio}`, 없으면 `Base.Fallback*`) → `pendingImpact[structureId] = position` 을 걸고 `BaseService.damageStructure(id, damage, { Kind = "Heavy", Attacker = attacker, Detail = weaponId })` 호출 → `pendingImpact` 해제. 조각을 직접 떼지 않는다.
- `BaseService.StructureDamaged(structureId, _, hpAfter, source)`: `ratio = hpAfter / maxHp`(`getStructureHp`) → `PieceSelect.forHpRatio(index, alive 또는 전부 true, ratio, localImpact, { remove = Support.remove }, Base.MaxRemovePerEvent)`. 충격 위치 = `pendingImpact[id]`, 없으면 `source.Attacker` 캐릭터 루트 위치(근접), 그것도 없으면 nil(위층부터). 결과를 `Support.remove` 로 적용하고 `damagePieces` 의 뒷부분(파트 삭제·연출·`PiecesRemoved("BaseHp")`)을 탄다. `More = true` 면 사이트에 `TargetRatio = ratio` 를 기록하고 연출 틱마다 같은 비율로 이어 처리, 끝나면 지운다. **HP 0(비율 0)이면 모든 조각이 사라진다.** 지지 붕괴가 목표보다 더 많이 뗄 수 있다(남은 비율이 목표보다 낮은 쪽 오차는 허용, 높은 쪽 오차는 조각 하나의 부피 절반 이내 — 시험이 이 범위를 고정).
- 기지 구조물은 `RestorePlan` 에 `Timed = false`, `Evictable = false`, `Weight = 0` 으로 등록(타이머·상한 대상 아님). **`BaseService.BaseRebuilt(baseId)`** 에서 그 기지의 모든 구조물 사이트를 `restoreSite`(별도 30분 타이머를 만들지 않는다). 기지 구조물 접촉(나)·근접(가) 직접 파괴 경로는 쓰지 않는다. `Config.Base.DamageKinds.Heavy = true` 는 8단계에서 이미 참(값 조정 불필요).

### 3.9 접촉 점검(D-226)
`Contact.Enabled` 일 때 누적기 `Contact.TickInterval`: `CollectionService:GetTagged(Names.Tag.Monster)` 중 `MonsterService.isMonster(model)`(없으면 태그만) ∧ `Humanoid.Health > 0`, 앞에서 `Contact.MaxMonsters` 마리. 괴수마다 `Model:GetBoundingBox()`(= `Tag.MonsterBody` 파트 전체의 경계 상자 한 개)로 월드 상자(`CFrame` 회전 → 축 정렬 외접, `BoxPadding` 가산)를 만들고, `SkipIfStill ∧ 직전과 중심·크기 변화 < StillMoveEpsilon ∧ 직전에 상한에 안 걸림` 이면 건너뛴다(`ContactSkipped`). 아니면 `queryBox` → 일반 건물만 → 사이트 경계까지 가까운 순 `MaxSitesPerMonster` → 사이트별로 `toLocalBox` → 경계 상자 먼저 거르고 `PieceSelect.byBox(…, 0, 남은 MaxPiecesPerTick)` → `damagePieces("Contact")`. 한 틱 합계가 `MaxPiecesPerTick` 에 닿으면 그 괴수는 다음 틱에 다시 본다(`SkipIfStill` 무효). 기지 구조물은 대상이 아니다.

### 3.10 `PieceFactory`·`SiteBuilder`(서버 내부, `src/server/Destruction/`) — 형식은 destruct-server 가 정하되 규칙은 아래
- `PieceFactory.loadManifest(modelName) → Manifest?`: `ServerStorage/Models/<Data.ModelsFolder>/<modelName>/<Data.ManifestInstanceName>`(StringValue) → `HttpService:JSONDecode` → `BuildingManifest.validate`. 어느 단계든 실패하면 `Log.warn` 후 nil.
- `PieceFactory.makePiece(site, manifest, pieceIndex, parentFolder) → BasePart?`: Source Generated = `Placeholder.buildPart(Data.PieceAsset, spec, { Size = manifest 조각 Size, Labels = false })`, 색 = 프록시 `Color`(프록시 없으면 에셋 기본색); Source Model = 템플릿 파트 `Clone`, CFrame = `월드 자세 × (템플릿 폴더 피벗:ToObjectSpace(파트.CFrame))`. 공통: `Name = piece.Name`, `Anchored = true`, `CanCollide = Fracture.PieceCanCollide`, `CanQuery = true`, `CanTouch = false`, `CastShadow = Fracture.PieceCastShadow`, `Tag.BuildingPiece`, Attribute `Attr.BuildingId`(일반) 또는 `Attr.StructureId`(기지) = 사이트 Id, **`.Parent` 는 마지막**. Generated 의 CFrame = `CFrame.new(pose.X, pose.Y, pose.Z) * CFrame.Angles(0, rad(Yaw), 0) * CFrame.new(piece.Center)`.
- `PieceFactory.hideProxy(site)` / `showProxy(site)`: 프록시의 `Transparency·CanCollide·CanQuery·CanTouch·CastShadow` 를 보관·복원(프록시 nil 이면 아무 일도 안 한다).
- 새 Roblox API: `HttpService:JSONDecode` 하나(`apinames_allow.txt` 등재됨). 그 밖에는 이전 단계가 쓰는 이름(`Model:GetBoundingBox`·`GetPivot`·`CFrame:ToObjectSpace`·`CollectionService:GetTagged`)이다.

### 3.11 `DebrisController`(클라이언트, Priority 77)·`Ui/DebrisFx`
`Init`(대기 금지, 서버 통신 없음): `Ui/DebrisFx`·Janitor 준비만. **`Start`** 에서 `Net.onClientEvent(Names.Remote.DestructionDebris, handler)` 연결(클라이언트의 `Net.*` 는 서버가 리모트를 만들 때까지 기다리므로 `Init` 에서 연결하지 않는다 — `profile_write_window` 가 잡는다). handler: `DebrisPlan.parsePayload(Config.Destruction.Debris, payload)` nil 이면 무시 → 모바일 판정(D-097 과 같은 규칙) → `scale = Config.Platform.{Mobile|Pc}.DebrisScale` → `n = DebrisPlan.budget(Debris, scale, live, #Pieces)` 개만(앞에서) 띄운다. `Ui/DebrisFx.spawn(parsed, index, launch)` = `Workspace.DebrisFx` 폴더(로컬, 없으면 만든다)에 **Anchored·CanCollide/CanQuery/CanTouch 끔·Massless·CastShadow 끔** 파트(색 = `Color`, 크기 = 조각 `Size`, 재질 SmoothPlastic, 초기 CFrame = `CFrame.new(Pos) * CFrame.Angles(0, rad(Yaw), 0)`). Heartbeat 연결은 **살아 있는 잔해가 하나 이상 있는 동안만**: 매 프레임 `DebrisPlan.state`(위치·각도, `CFrame.fromAxisAngle(SpinAxis, rad(각도))`) 로 CFrame 갱신, `transparency` 로 페이드, nil 이면 `Destroy`. 난수 = `math.random` 을 `rand` 로 주입(연출 전용, 결정성 불필요; 시험 환경에는 `Random` 클래스가 없다). 이 연출은 서버 상태를 확정하지 않는다. 시험용 `getState`(살아 있는 수·누적 생성 수).

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값, 사양 고정값은 "고정값")
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Destruction` | `RestoreSeconds`(고정 1800)·`CheckInterval`·`Manifest{Version MaxPieces MaxNameLength BoundsTolerance VolumeTolerance MaxErrors}`·`Grid{PieceWidth WallThickness SupportSpread StructureFloorHeight}`·`Fracture{MaxFracturedBuildings MaxLivePieces ImmediateMaxPieces PiecesPerSlice SliceBudgetSeconds MaxQueuedJobs PieceCanCollide PieceCastShadow ProxyHiddenTransparency}`·`Index{CellSize}`·`Melee{RangePadding MaxPiecesPerAttack MaxSitesPerAttack}`·`Contact{Enabled TickInterval MaxMonsters BoxPadding MaxSitesPerMonster MaxPiecesPerTick SkipIfStill StillMoveEpsilon}`·`Blast{Kinds MaxPiecesPerBlast MaxSitesPerBlast}`·`Base{HeavyDamageMultiplier FallbackExplosionDamage FallbackFullRadiusRatio FallbackEdgeRatio MaxRemovePerEvent}`·`Debris{Seconds FlushInterval MaxPiecesPerEvent MaxEventsPerFlush MaxPendingPieces RecipientRadius MaxRecipientsPerEvent Client{MaxLiveParts MaxPieceSize Gravity ImpulseSpeed UpSpeed SpreadSpeed SpinDegPerSecond FadeSeconds WaitForChildTimeout}}` | logic·server·client |
| `Platform` | `Mobile.DebrisScale`(0.5)·`Pc.DebrisScale`(1) | client |
| `Debug.Destruction` | `VerboseLog`·`Disabled`(라이브 false)·`RestoreTimeScale`(라이브 1) | server |
| `Assets/Destruction` | `MapPiece_Box`(회색 박스 8x12x4, 이름표 없음 — 조각마다 `Size` 가 우선) | server |
| `Data/BuildingModels` | 종류 → `{ Source = "Generated" | "Model", ModelName? }`·`ModelsFolder`·`ManifestInstanceName`·`PieceAsset` | server |
관계(설계자의 `destruction_config.spec` 이 검사): 복구 1800·`Blast.Kinds` 키 = `Names.DamageKind` 전부(Bullet 거짓·Heavy 참·방공 포탄 종류 거짓)·`Config.Base.DamageKinds.Heavy` 참·`Grid.PieceWidth == Config.Map.Budget.PieceWidth`·`Manifest.Version == BuildingManifest.MANIFEST_VERSION`·가장 큰 건물·구조물 조각 수 <= `MaxPieces`·`ImmediateMaxPieces <= MaxLivePieces`·`Contact.MaxMonsters >= Faction.MonsterCap`·`Debris.MaxPiecesPerEvent <= MaxPendingPieces`·`<= Client.MaxLiveParts`·모든 중화기 무기가 폭발 피해·반경 값을 가짐·`Platform.Mobile.DebrisScale <= Pc`.

## 5. Names (추가됨)
`Tag.BuildingPiece`(조각 파트) · `Folder.BuildingPieces`(Workspace, 사이트별 하위 폴더) · `Folder.DebrisFx`(Workspace, 클라이언트 로컬) · `Remote.DestructionDebris = "Destruction.Debris"`. Attribute 는 기존 `Attr.BuildingId`·`Attr.StructureId` 를 조각에 재사용한다(새 Attribute 없음). 프록시의 `Tag.MapBuilding`·`Tag.BaseStructure` 는 분할 뒤에도 그대로다.

## 6. 리모트 프로토콜
| 이름 | 종류·방향 | 인자 → 검증 |
|---|---|---|
| `Destruction.Debris` | RemoteEvent S→클라이언트(조각 중심 `RecipientRadius` 안 플레이어만) | `{ Seq: integer, Yaw: number, GroundY: number, Color: {r,g,b}(배열 [1]~[3], 0~255), Dir: {x,y,z}, Total: integer, Pieces: { x,y,z,sx,sy,sz, … }(6개씩 평평한 배열, 조각 1..24) }`. 클라이언트→서버 호출은 없다(검증할 클라이언트 입력 없음, 호출 제한 없음). 클라이언트는 `DebrisPlan.parsePayload` 로 형식·길이·크기를 검증하고 틀리면 이벤트 전체를 무시한다 |
조각 제거·붕괴·복구는 전부 서버가 정한다. 클라이언트가 읽는 것은 복제된 조각 파트뿐이고(상태는 서버), 잔해 파트는 연출이다.

## 7. 수명주기·Priority
서버: `DestructionService` **85**(`BaseService` 71·`ProjectileService` 77·`AntiAirService` 80 뒤. `Init` 에서 `ctx.Services.MapService/MonsterService/ProjectileService/BaseService`, 없는 서비스는 nil 검사). Heartbeat 연결 **1개**(누적기 3개), 연결은 Janitor, `Init` 재호출에도 겹치지 않음, 대기 금지. 작업 스레드(분할·삭제 큐)는 하나. `MapService.Start` 재실행(`Ready` 재발화)은 사이트를 새로 만든다. 클라이언트: `DebrisController` **77**(`BaseController` 76 뒤). `profile_write_window.spec` 이 `Init` 의 대기·Net 수신을 잡는다(클라이언트는 `Net.onClientEvent` 만).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 9b(조각 분할 도구) | `docs/MANIFEST_FORMAT.md` 의 형식·이름 규칙·지지 규칙·모델 폴더 연결(`Data/BuildingModels` 한 곳). 9b 가 만든 `manifest.json` 은 `BuildingManifest.validate` 를 통과해야 한다 |
| 10(건설·민간) | 건설물은 건물 파괴 대상이 아니다(사양에 없음). 필요하면 `DestructionService` 사이트로 등록하는 확장점은 `SiteBuilder` |
| 12(모바일) | `Platform.*.DebrisScale`·`Debris.Client.MaxLiveParts` 조정(잔해가 모바일 프레임을 먹는지) |
| 13(성능) | `DestructionService.getCounters()`·`getFracturedCount()`·Heartbeat 누적기 3개·분할 최대 조각 수(`MaxLivePieces` 12000 + 기지 구조물)·접촉 점검 비용(`ContactTicks/Skipped`)·작업 큐 길이(`JobsQueued/Dropped`) |
| 모든 단계 | 건물·기지 구조물의 조각은 `DestructionService`, 구조물 HP 는 `BaseService.damageStructure` 로만. 소총·`Explosion`·`Environment` 는 조각을 떼지 못한다 |

## 9. 테스트 계획 (사양 문장 → 스펙, `tests/unit/destruction/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식 시뮬레이션 스펙(실제 `DestructionService`·`BaseService` 소스를 가짜 세계에서 실행, `MonsterService`·`ProjectileService.Exploded` 는 가짜 신호). **9.1 test-support(가장 먼저)**: `ServiceWorld.new({ destruction = true | { buildings = {...}, … } })` = `base = true` 세계 위에 `DestructionWorld` 설치. ① 가짜 `plan.Buildings`(기본 4채: 집 13x15·2층, 중층 40x40·6층, 고층 52x52·20층, 일반 24x24·3층, 서로 멀리·Yaw 0/90 섞음)와 프록시 파트(`Tag.MapBuilding`·`Attr.BuildingId`, 중심 y = 지면 + h/2) ② `world.proxy(id)`·`world.pieces(siteId)`(`Workspace.BuildingPieces/<id>` 자식 이름 집합)·`world.pieceCount(id)`·`world.siteInfo(id)`(`getSite`) ③ `world.explode({ Position, Radius, Kind, WeaponId, Attacker })`(= `ProjectileService.Exploded:Fire`, 진짜 ProjectileService 없이도) ④ 괴수: 기존 `world.addMonster`·`world.monsterAttack` + `GetBoundingBox` 가 되는 가짜 모델·`world.moveMonster(monster, Vector3)` ⑤ 시계 `world.stepDestruction(초)`·`world.fastForward`(복구 1800초) ⑥ 읽기 `world.debrisSent()`(`Destruction.Debris` 발화 기록 `{ Players, Payload }`)·`world.removedSignals()`·`world.installBuildingModel(이름, manifest 표)`(가짜 `ServerStorage.Models.Buildings`·`StringValue`·`HttpService:JSONDecode`). 클라이언트 `ClientWorld.new({ destruction = true })`: `world.fireDebris(payload)`·`world.debrisParts()`·`world.stepClient(초)`·모바일 토글(기존). 기존 시험의 기본 동작은 그대로.
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| "조각 정보는 manifest.json(…)으로 관리": `validate`(형식·이름 유일·상자 경계·`Volume` 상한·이웃 대칭·지지 층 순서·바닥 접지·떠 있는 조각 금지·비표 입력·Pieces/Neighbors/SupportedBy 비배열(JSON 객체·구멍))·`generateBox`(조각 수 = 공식·결정성·**모든 종류의 크기 범위가 validate 통과**·Volume 합 = 건물 부피·SupportSpread)·`index`·`specOf*`·`signature`·좌표 변환(yaw 0·90·180·270·임의)·`toLocalBox`·`boundsDistance` | `buildingmanifest.spec`(logic) |
| "아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다": 접지·바닥 하나 제거(`SupportSpread` 로 위가 선다)·좌우 모두 제거(붕괴)·연쇄·코어·**대형(조각 1천+)에서 선형 시간 상한**·이미 죽은 번호·한 번만 셈·`standingRatio` | `support.spec`(logic) |
| 공간 색인: 삽입·삭제·재삽입·경계 포함·음수 좌표·긴 상자(활주로)·Id 오름차순·비정상 입력 | `spatialgrid.spec`(logic) |
| "괴수 접촉과 중화기 피격 시 조각이 떨어져 나간다": `byBlast`(반경 경계 포함·안/밖·정렬·상한)·`byBox`(겹침·패딩·경계)·`byFan`(수직·사거리·부채꼴 (a)~(d)·방향 0)·`forHpRatio`(반올림 규칙·99.9%·0%·충격 우선·위층 우선·붕괴 포함·`More`·입력 불변) | `pieceselect.spec`(logic) |
| "파괴된 건물은 30분 뒤 원상 복구한다": 첫 파괴 시각·**추가 피해가 복구를 늘리지 않음**·경계 포함·상한 초과 시 가장 오래된 것(동률 Seq)·방금 등록은 유지·`Weight` 상한·`Timed = false` 는 `due` 에 안 나옴·시계 뒤로 점프 | `restoreplan.spec`(logic) |
| "잔해는 일정 시간 뒤 제거한다": 이벤트 묶음(상한·솎기·같은 사이트 합침·대기열 상한)·수신자 반경·`payload`·`parsePayload`(형식 오류 전부 nil)·`budget`(모바일 배율)·`launch`(난수 5번)·`state`(착지·정지)·`transparency`(`Seconds` 에 제거) | `debrisplan.spec`(logic) |
| 플레이스홀더 건물이 같은 manifest 형식: 계획 범위의 모든 건물·구조물 크기 조합이 생성 → validate → index 통과 | `manifest_placeholders.spec`(logic) |
| 변이 시험(순수, `tests/support/Mutate`): 지지 접지 판정 반전·붕괴 삭제·`byBlast` 경계 `<`·`forHpRatio` 반올림 반대·복구 경계 삭제·분할 상한 삭제(Evict 삭제)·타이머 연장 허용·`parsePayload` 크기 검사 삭제·`budget` 상한 삭제 | `destruct_logic_mutation.spec`(logic) |
| 서버 분할·복구: 첫 피해 전 프록시만(조각 0)·첫 피해 → 조각 폴더·프록시 숨김(Transparency·CanCollide·CanQuery)·큰 건물 시간 분할(양보 횟수·**분할 중 추가 피해 논리 반영**)·**1800초에 전체 원상(조각 삭제·프록시 복원·Alive 초기화)**·추가 피해가 복구 시각 불변·29분 59초엔 유지·다른 건물 무영향·재분할·`Debug.RestoreTimeScale`·`Disabled`·`MaxFracturedBuildings`/`MaxLivePieces` 초과 시 가장 오래된 것 즉시 복구·맵 재생성 | `destructionservice_fracture_sim.spec`(server) |
| 서버 피해 입력 — 근접: 부채꼴 안 조각만·밖·방향 반대 무피해·`MaxPiecesPerAttack`·**기지 구조물은 건드리지 않음(이중 피해 금지)**·`getStats` nil 무시 / 접촉: 괴수 상자와 겹친 조각·지나가면 연속으로 뚫림·서 있으면 건너뜀·상한·기지 구조물 제외 / 사람(비괴수)·죽은 괴수 무시 | `destructionservice_input_sim.spec`(server) |
| **"소총은 파괴하지 못한다"·중화기만**: `Heavy` 폭발 반경 안 조각 제거·반경 밖 무피해·**`Explosion`(방공 포탄)·`Bullet` 은 무시**·`MaxSitesPerBlast`/`MaxPiecesPerBlast`·군인이 쏴도 조각이 떨어짐·소총 발사 경로 자체가 `Exploded` 를 안 내는 것(4단계 `BulletBlocked`) 확인 | `destructionservice_blast_sim.spec`(server) |
| 서버 지지 붕괴: 아래층 구멍으로 위층 조각 붕괴(`PiecesRemoved` 의 collapsed)·좌우 받침이 있으면 유지·바닥 층 전부 제거 시 전체 붕괴·붕괴 조각도 파트 삭제·연출 포함 | `destructionservice_support_sim.spec`(server) |
| 서버 기지 구조물: 중화기 폭발 → `BaseService.damageStructure` 만 호출(HP 감소)·`StructureDamaged` → **남은 조각 부피 비율 ≈ HP 비율**(여러 단계·충격에 가까운 조각 우선·HP 0 이면 전부)·`More` 이어 처리·**근접은 BaseService 경로 하나(이중 피해 없음)**·`BaseRebuilt` 에서 그 기지 구조물 전부 복원(다른 기지 무영향)·별도 타이머 없음·`RestorePlan` 상한에 안 걸림·방공 포탑은 대상 아님 | `destructionservice_base_sim.spec`(server) |
| 서버 실제 모델 훅: `Models/Buildings/<이름>` 이 있으면 manifest 를 읽어 그 조각을 복제·크기는 manifest 기준·없거나 검증 실패면 플레이스홀더로 폴백(`ManifestFallbacks`) | `destructionservice_model_sim.spec`(server) |
| 서버 연출 전송: 제거 조각이 근처 플레이어에게만(반경·최대 수신자)·이벤트당 조각 상한·묶음 간격·대기열 상한 초과분 버림(상태 영향 없음)·페이로드 형식 | `destructionservice_debris_sim.spec`(server) |
| 종단 흐름: 괴수가 도시를 지나감 → 접촉으로 조각 파괴·붕괴 → 중화기 폭발 → 30분 → 복구 / 기지: 구조물 HP 감소 → 조각 감소 → 반파 → `BaseRebuilt` → 복원 | `destruction_flow_sim.spec`(server) |
| 변이 시험(서버): `Bullet` 경로 허용·방공 포탄 `Kind` 허용·지지 붕괴 삭제·복구 삭제·분할 상한 삭제·접지 판정 반전·**이중 피해 허용(기지 구조물을 근접으로도 직접 부숨)**·타이머 연장·프록시 숨김 삭제 | `destruction_server_mutation.spec`(server) |
| 클라이언트 잔해(PC·모바일): 이벤트 → 로컬 파트 생성(Anchored·충돌 없음·크기·색)·`Debris.Seconds` 뒤 제거·마지막 `FadeSeconds` 페이드·`Config.Platform` 배율(모바일 0.5 → 개수 감소)·동시 상한·잘못된 페이로드 무시·**Heartbeat 연결은 잔해가 있는 동안만**·착지 뒤 정지·`ResetOnSpawn` 해당 없음 | `client_debris_sim.spec`(client) |
| 변이 시험(클라): 형식 검증 삭제·동시 상한 삭제·제거 시간 삭제 | `destruction_client_mutation.spec`(client) |
| 정합(통과 중·읽기 전용) | `destruction_config.spec`(설계자) |
기존 1~8 스펙을 깨지 않는다(`names.spec`·`config.spec`·`assets.spec`·`project_sync.spec`·`mapservice_*`·`baseservice_*`·`projectileservice_*`·정적 점검·`profile_write_window` 포함). 전체 게이트는 약 100초.

## 10. 결정·위험·미결
- 결정: `docs/DECISIONS.md` **D-218~D-229**(사양 해석·범위 / 지연 분할·파트 예산 / manifest·레지스트리·색인·실제 모델 훅 / 피해 입력·지지 규칙 / 잔해 / 복구 / 기지 연동 / 서비스 구조 / 접촉 비용 / 자기 기지 / 기존 파일 / 설계 기록).
- 위험(Studio·실제 엔진에서만 확인): ① 지연 분할 순간의 **프록시→조각 전환이 눈에 띄는가**(조각 생성 중 프록시가 보이는 구간·복제 순서 깜박임) ② 큰 건물(조각 1천+) 분할이 서버 프레임을 끊는가(`SliceBudgetSeconds` 4ms·`PiecesPerSlice` 100) ③ 조각 파트 수가 클라이언트 스트리밍·충돌에 주는 부담(분할 상한 30채·1.2만 개) ④ `Model:GetBoundingBox` 가 큰 괴수·비행 괴수에 너무 넓은 상자를 주는가(접촉이 과하게 부순다) ⑤ 클라이언트 잔해가 착지하는 높이(지면만 안다 — 위층 파편이 아래 조각을 통과해 떨어진다) ⑥ 괴수가 기지 안을 걸을 때 구조물 조각이 접촉으로 안 부서지는 것이 어색한가 ⑦ 중화기가 기지 구조물에 주는 HP 피해량(전차 포 2400 vs 사령부 4000)이 체감상 맞는가 ⑧ 조각 `CanCollide` 가 캐릭터·차량 이동을 막는 정도 ⑨ 실제 FBX 조각의 피벗·`Center` 일치(9b) ⑩ `HttpService:JSONDecode` 가 `HttpEnabled` 와 무관하게 동작하는가(문서가 명시하지 않음).
- 미결(이번에 결정하지 않음): 건설물(10)·차량 충돌의 건물 피해, 사람이 안에 있을 때 낙석 피해, 복구 시각 영속, 잔해 소리, 서버 물리 잔해, 분할 상한을 넘는 건물의 점진 복구, 접촉 점검의 파트 단위 정밀화.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio 에서만: 위 위험 ①~⑩, 괴수가 도시를 지나갈 때 건물이 부서지는 모습(조각이 떨어지고 위층이 무너지는지)·전차 포·미사일 폭발로 건물이 뚫리는 모습·`Debug.Destruction.RestoreTimeScale` 을 줄여 복구 확인·기지 구조물 HP 가 줄면서 조각이 같이 줄어드는 모습·잔해가 10초 뒤 사라지는 모습(PC·모바일 에뮬레이터 개수)·소총으로 쏴도 건물이 안 부서지는 것.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저, destruct-logic 과 병렬) | 이 문서 §3.7~§3.11·§9.1, `tests/support/{ServiceWorld,ClientWorld,BaseWorld,MapWorld}`, `tests/unit/base/{baseworld,serviceworld_base,clientworld_base}.spec`(패턴), `Services/{MapService,MonsterService,ProjectileService,BaseService}`(가짜가 흉내 낼 계약), `Config/{Destruction,Base,Map}` | `tests/support/DestructionWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(`opts.destruction` 최소 확장만), `tests/support/{BaseWorld,MapWorld}.luau`(필요할 때 최소 확장만), `tests/unit/destruction/{destructionworld,serviceworld_destruction,clientworld_destruction}.spec.luau` |
| **destruct-logic** | §3.1~§3.6·스텁 머리말, `Logic/{StructureMelee,BaseLedger,BaseStatus,Projectile,TimeSlicer}`(선례), `tests/support/{Mutate,MapKit,MapTestConfig}`, `tests/unit/base/{structuremelee,basestatus,base_logic_mutation}.spec`(패턴), `Config/{Destruction,Map,Platform}`, `docs/MANIFEST_FORMAT.md`, D-218~D-224 | `src/shared/Logic/{BuildingManifest,Support,SpatialGrid,PieceSelect,RestorePlan,DebrisPlan}.luau`, `tests/unit/destruction/{buildingmanifest,support,spatialgrid,pieceselect,restoreplan,debrisplan,manifest_placeholders,destruct_logic_mutation}.spec.luau` |
| **destruct-server**(test-support·destruct-logic 뒤) | §3.7~§3.10·§7·§9, `Services/{BaseService,MapService,MonsterService,ProjectileService}`(선례: 서비스 구조·Janitor·카운터·Heartbeat 누적기), `server/Map/MapBuilder`(프록시 속성·태그), `Util/Placeholder`·`ModelFactory`, `Logic/{Building*,Support,SpatialGrid,PieceSelect,RestorePlan,DebrisPlan,Projectile,TimeSlicer}`(**실제 구현**), `Assets/{Destruction,Map}`, `Data/{BuildingModels,MapKinds}`, `Config/{Destruction,Base,Debug,VehicleWeapons}`, `tests/support/*`, D-218~D-228 | `src/server/Services/DestructionService.luau`(새), `src/server/Destruction/{SiteBuilder,PieceFactory}.luau`(새), `tests/unit/destruction/{destructionservice_fracture_sim,destructionservice_input_sim,destructionservice_blast_sim,destructionservice_support_sim,destructionservice_base_sim,destructionservice_model_sim,destructionservice_debris_sim,destruction_flow_sim,destruction_server_mutation}.spec.luau` |
| **destruct-client**(test-support·destruct-logic 뒤) | §3.6·§3.11·§7·§9, `Controllers/{ProjectileController,BaseController}`·`Ui/ProjectileFx`(로컬 연출 파트 선례), `Logic/DebrisPlan`(**실제 구현**), `Config/{Destruction,Platform}`, `tests/support/ClientWorld`, D-222 | `src/client/Controllers/DebrisController.luau`(새), `src/client/Ui/DebrisFx.luau`(새), `tests/unit/destruction/{client_debris_sim,destruction_client_mutation}.spec.luau` |
`Names.luau`·`Config/*`·`Data/*`·`Assets/*`·`Util/Placeholder`·`Logic/AssetSpec` 스캐폴딩은 설계자 소유(읽기 전용, 값 조정만 허용). `tools/check/apinames_allow.txt`: `JSONDecode` 등재됨, 새 이름이 걸리면 공식 문서 확인 후 이유와 함께 추가만. destruct-server·destruct-client 는 destruct-logic 이 끝나기 전에 스텁 시그니처만으로 개발해도 되지만 연결부 시뮬레이션 스펙은 test-support 와 destruct-logic 이 끝난 뒤 쓴다. 통합 단계가 `lune run scripts/check fix` 전체 통과를 확인하고 `PROGRESS.md`·이 문서의 "결과"를 채운다.

## 13. 결과 (통합 단계)

- **최종 검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 90초). 테스트 8659개·스펙 343개(8단계 8221개·320개 대비 +438개·+23 스펙, 전부 `tests/unit/destruction/`). 스텁(`error("미구현")`) 잔존 없음.
- **계약과 달라진 점(코드에 맞춰 문서화)**: ① `DebrisController` 의 `Net.onClientEvent` 연결은 `Start` 에서(§3.11·§7 정정), 난수는 `math.random` 주입 ② 페이로드 `Color` 는 배열 [1]~[3](0~255), `Dir` 은 이름 키 `{x,y,z}`(§6 정정, `Names.Remote.DestructionDebris` 주석도 맞춤) ③ `Support.remove` 는 죽은 조각을 `false` 로 둔다(nil 아님) → 서버는 `alive[i] == true` 로 읽는다 ④ 모든 `DebrisPlan` 함수의 `cfg` 는 전체 `Config.Destruction.Debris` 표 ⑤ `generateBox` 의 `Name` 은 허용 문자(A-Z a-z 0-9 _ # -)만.
- **시험 지원 확장**: `ServiceWorld`·`ClientWorld` 의 `opts.destruction`(최소 확장), `MapWorld.CFrame.fromAxisAngle` 추가(3b 소유 파일의 최소 확장). `DestructionWorld.payload` 의 `Color` 를 서버 형식(배열 0~255)으로 고쳤다(통합 단계 수정, `destructionworld.spec` 갱신) — 이전에는 `parsePayload` 가 거절하는 이름표 형식이었다.
- **서비스 규약(시험이 기댐)**: `DestructionService.PiecesRemoved`·`SiteRestored` 는 모듈 필드 신호(Init 안에서 새로 만들지 않는다). 조각 폴더는 `Workspace.BuildingPieces/<siteId>`. `Data/BuildingModels` 는 서비스 `Init` 전에 바꿔야 한다(SiteBuilder 가 manifest 를 캐시).
- **알려진 한계(Studio 확인으로 넘김)**: 복구 직후 옛 조각 폴더(`<Id>#Cleanup`)가 삭제될 때까지 잠깐 남는 것(큰 건물은 수 프레임), 분할 큐가 가득 찰 때 프록시만 남는 건물(다음 피해 때 재시도). 계약 위험 ①②와 같은 범주이며 `PROGRESS.md` 사용자 직접 확인 목록에 있다.
- **다음(9b)에 주는 인수인계**: `docs/MANIFEST_FORMAT.md`·`Data/BuildingModels`(모델 폴더 연결)·`BuildingManifest.validate` 통과가 9b 산출물(`manifest.json`)의 기준이다.

## 결과 (마무리 단계)

- **최종 검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 104초). `lune run tests/run` 결과 통과 8660·실패 0, 스펙 343개(8단계 8221개·320개 대비 +439개·+23 스펙, 전부 `tests/unit/destruction/`). 통합 단계의 8659개에서 +1(마무리 직전 수정에서 추가된 시험).
- **구현된 공개 API 요약**
  - 순수 로직(`src/shared/Logic/`, Lune 시험): `BuildingManifest`(`validate`·`generateBox`·`index`·`specOf*`·`signature`·좌표 변환·`toLocalBox`·`boundsDistance`), `Support`(접지·붕괴·`standingRatio`, 선형 시간), `SpatialGrid`(XZ 격자 색인), `PieceSelect`(`byBlast`·`byBox`·`byFan`·`forHpRatio`), `RestorePlan`(첫 파괴 시각·1800초 복구·상한 초과 시 가장 오래된 것), `DebrisPlan`(이벤트 묶음·수신자·`payload`·`parsePayload`·`budget`·`launch`·`state`·`transparency`).
  - 서버: `DestructionService`(Priority 85, Heartbeat 1개, `PiecesRemoved`·`SiteRestored` 신호, `getSite`·`getCounters`·`getFracturedCount`), `server/Destruction/{SiteBuilder,PieceFactory}`(플레이스홀더 건물·실제 모델 manifest 폴백 `ManifestFallbacks`). 피해 입력은 괴수 근접·괴수 접촉·`Heavy` 폭발 3종이고 소총·방공 포탄(`Explosion`)·`Bullet` 은 조각을 못 뗀다. 기지 구조물은 `BaseService.damageStructure`·`StructureDamaged`·`BaseRebuilt` 로만 연동한다.
  - 클라이언트: `DebrisController`(Priority 77)·`Ui/DebrisFx`(로컬 잔해 파트, `Debris.Seconds` 뒤 제거, 모바일 배율, 동시 상한, 잔해가 있는 동안만 Heartbeat).
- **시험 구성**: 순수 로직 스펙(변이 시험 포함) + 서버 시뮬레이션 스펙 9개(변이 시험 포함) + 클라이언트 시뮬레이션 스펙 2개 + 시험 지원(`DestructionWorld`·`ServiceWorld`/`ClientWorld` 의 `opts.destruction`·`MapWorld.CFrame.fromAxisAngle`) 스펙 3개 + `destruction_config.spec`.
- **알려진 한계**
  - 리뷰 보류: 모든 구조물의 조각 최대 변 <= `MaxPieceSize` 를 확인하는 스펙(`generateBox` 분할)이 없다. 서버 쪽 크기 상한 적용으로 연출 손실은 없지만, 필요하면 `DebrisPlan.push` 에 상한을 옮기고 스펙을 추가하는 후속 작업을 한다(`DestructionService` 는 Roblox 의존이라 Lune 순수 시험 불가).
  - 연결부(`DestructionService`·`DebrisController`)는 가짜 Roblox 환경에서만 시험했다. 계약 §10 위험 ①~⑩(프록시→조각 전환 깜박임·큰 건물 분할 끊김·파트 수 부담·`GetBoundingBox` 상자 크기·잔해 착지 높이 등)은 Studio 에서만 확인된다.
  - 복구 직후 옛 조각 폴더(`<Id>#Cleanup`)가 잠깐 남는 것, 분할 큐가 가득 찰 때 프록시만 남는 건물은 다음 피해 때 재시도(통합 단계 기록과 같음).
  - 미결: 건설물·차량 충돌의 건물 피해, 사람이 안에 있을 때 낙석 피해, 복구 시각 영속, 잔해 소리, 서버 물리 잔해, 분할 상한 초과 건물의 점진 복구.
- **다음(9b)에 주는 인수인계**: 산출물 `manifest.json` 은 `docs/MANIFEST_FORMAT.md` 형식이고 `BuildingManifest.validate`·`index` 를 통과해야 한다(이름 유일·상자 경계·이웃 대칭·지지 층 순서·바닥 접지·떠 있는 조각 금지). 모델 폴더 연결은 `Data/BuildingModels` 한 곳이며 서비스 `Init` 전에 바꿔야 한다(SiteBuilder 가 manifest 캐시). 조각 이름은 허용 문자(A-Z a-z 0-9 _ # -)만, 조각 피벗은 `Center` 와 일치해야 한다(위험 ⑨).
