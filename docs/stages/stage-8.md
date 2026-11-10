# 8단계 설계 계약 — 기지 방공(자동 포탑)과 기지 구조물 HP·반파 30분 재건

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-202~D-215**, 그리고 D-020·D-054~D-081·D-082~D-102·D-142~D-156·D-188~D-201), 이전 계약 `stage-3b.md`(§3.2 기지 구조물·패드 레코드, §3.6 MapService), `stage-4.md`(CombatService 피아 판정), `stage-5a.md`·`stage-5b.md`(MonsterService), `stage-6b.md`(ProjectileService), `stage-7b.md`(§3.5 SpawnService 훅 — 이번 단계는 쓰지 않음).
구현자는 자기 소유 파일(§12)만 수정한다. 5a·6b 파일(`ProjectileService`·`Logic/Projectile`)의 수정은 **동작을 보존하는 추가만**(새 필드가 없는 입력은 6b 와 똑같이 동작, 기존 시험 불변). 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/{Base(새),AntiAir(새),Strings(Base),Ui(BaseToast),Debug(Base·AntiAir)}` · `Assets/AntiAir`(새) · `Names`(Attr 4·Tag 1·Remote 1·Folder 1·`BaseState`·`BaseEvent`) · `Logic/{BaseLedger,BaseStatus,StructureMelee,AntiAir,BaseUiState}`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, `_` 접두어는 구현하며 뗀다) · `Logic/Projectile.victimAllowed`(스텁 + 머리말) · `tests/unit/base/base_config.spec`(통과 중). 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- 군사기지: "**군대는 기지에서 스폰한다. 기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다. 기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다.**"
- 건물 파괴: "소총은 파괴하지 못한다." / 괴수: "근접 공격을 하고, 지나가는 건물을 파괴한다." / 공통: 서버 권한(피해·재건 확정은 서버), PC·모바일 모두 지원, 3D 디자인 추측 금지(회색 박스/원기둥 + 이름표), 모든 수치는 Config 임시값, 순수 로직은 Lune 으로 테스트.
### 하는 것 (D-202)
(1) **구조물 HP 장부**: 맵 준비 때 계획의 기지 구조물을 서버 메모리 HP 로 올리고 `damageStructure` 로만 깎는다 (2) **반파·재건 상태 기계**: 합계 비율 <= 50% 이면 한 번만 반파, 30분 뒤 기지 전체 원상 재건 (3) **괴수 근접 → 구조물 피해**(`MonsterService.Attacked` 구독) (4) **방공 포탑**: 기지마다 `AntiAirSlots` 위에 회색 포탑을 만들고 괴수만 자동 조준·발사 (5) **반파 중 포탑 꺼짐** (6) **알림**: 군인에게 토스트(이벤트 + 폴더 Attribute 접속 동기화) (7) 시험 지원·시험.
### 하지 않는 것 (D-202)
구조물 시각 파괴·조각·무너짐(9), 중화기 폭발의 구조물 피해(9), 포탑 HP·수리·파괴, 반파 영속 저장, 인간을 향한 방공, 소리, 군인이 자기 기지를 부수는 것을 막는 규칙(9가 판단), 반파 중 스폰 불가 등 다른 반파 효과. 5a·6a~7b 규칙은 바꾸지 않는다.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/BaseWorld.luau`(새), `ServiceWorld`·`ClientWorld`(`opts.base` 최소 확장; 필요하면 `ProjectileWorld`·`MonsterWorld` 최소 확장) | 시험 지원 | 구조물·방공 패드가 있는 가짜 기지·가짜 괴수·시계·알림·클라이언트 기지 폴더 | test-support |
| `Logic/BaseLedger` | 순수 | 구조물 HP 장부·클램프·합계 비율·종류 거름·복제 스로틀 | base-logic |
| `Logic/BaseStatus` | 순수 | 반파·재건 상태 기계(경계·한 번 진입·타이머 불연장·시계 이상) | base-logic |
| `Logic/StructureMelee` | 순수 | 괴수 근접 부채꼴 ∩ 구조물 상자 선택·피해량 | base-logic |
| `Logic/AntiAir` | 순수 | 켜짐·표적 선택·선행 조준·발사 가능·포탄 요청 모양·포신 스로틀·DPS | base-logic |
| `Logic/BaseUiState` | 순수 | 알림 파싱·중복 제거·문구·토스트 목록·배치 | base-logic |
| `Logic/Projectile`(**추가만**: `victimAllowed`) | 순수 | 아군 오사 진영 필터 | base-logic |
| `Services/BaseService`(새, 71) | Roblox(서버) | 장부·상태 기계 연결·근접 피해·Attribute·알림·신호 | base-server |
| `Services/AntiAirService`(새, 80) | Roblox(서버) | 포탑 생성·표적·조준·포신·발사 | base-server |
| `Services/ProjectileService`(**추가만**: `TargetFactions`) | Roblox(서버) | 요청 필드 검증·충돌·폭발 후보 진영 필터 | base-server |
| `Controllers/BaseController`(76) + `Ui/BaseToastView` | Roblox(클라) | 이벤트·접속 동기화·토스트 화면 | base-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변(장부만 상태 객체)·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`. **규칙의 정본은 스텁 머리말**이며 아래는 요점·연결 방식이다.

### 3.1 `BaseLedger`(D-203·D-206)
`new(bases)` → `Ledger`(상태 객체) · `damage(ledger, id, amount) → { Code(Ok/Unknown/Invalid/Dead), Applied, HpBefore, HpAfter, BaseId?, BaseRatio? }`(`Applied = min(amount, 현재 HP)`·HP 는 0 아래로 안 내려감) · `restoreBase(ledger, baseId)` · 조회 `hp/baseOf/ratio/totals/structureIds/baseIds` · `kindAllowed(Config.Base.DamageKinds, kind)`(닫는 쪽 실패) · `quantize(ratio, step)`(0·1 은 정말 0·1 일 때만) · `publishDecision(Config.Base.Publish, last, ratio, now, force) → (publish, next, value)`.

### 3.2 `BaseStatus`(D-205)
`new()` · `onRatio(cfg, status, ratio, now) → (Status, event?)` — ratio <= `HalfDestroyedRatio`(**경계 포함**)이면 **한 번만** HalfDestroyed 진입(`RebuildAt = now + RebuildSeconds`), 이미 반파면 변화 없음(타이머 불연장) · `check(cfg, status, now) → (Status, event?)` — `now >= RebuildAt` 이면 Intact + `Rebuilt` 한 번, 시계가 뒤로 가 대기가 `RebuildSeconds` 를 넘으면 `now + RebuildSeconds` 로 줄임 · `remaining` · `isHalfDestroyed`. `cfg = { HalfDestroyedRatio, RebuildSeconds }`(연결부가 `Config.Base` + `Debug.Base.RebuildTimeScale` 로 만든다).

### 3.3 `StructureMelee`(D-204)
`boxOf(structure, groundY) → Box`(중심 y = 지면 + h/2 와 같은 구간) · `select(Config.Base.Melee, attack, boxes) → { { Id, Distance } }`(수직 허용·수평 직사각형 거리 <= `Range + RangePadding`·부채꼴 근사 (a)~(d)·가까운 순·`MaxStructuresPerAttack` 상한) · `damageFor(cfg, attackDamage) = attackDamage × DamageMultiplier`. `attack` 은 `MonsterService.Attacked` 인자(원점·수평 방향·사거리·`info.AngleDegrees`·`info.VerticalReach`)로 만든다.

### 3.4 `AntiAir`(D-207·D-209~D-212) — 머리말이 정본
`isEnabled(cfg, baseState, debugDisabled)`(꺼짐은 정확히 `"HalfDestroyed"` 일 때만) · `pickTarget(Targeting, origin, candidates, hasLineOfSight) → (Candidate?, checks)`(**`IsMonster == true` ∧ `Alive`** ∧ `MinRange`~`Range`, 가까운 순, 가시선 토글·`MaxLosChecks`) · `aim(Weapon, { launchDirection }, pivot, target) → Aim?`(선행 조준 + 6b `launchDirection` 주입) · `canFire(Weapon, state, now, liveTurret, liveTotal) → (ok, "Ok"|"Cooldown"|"TurretCap"|"TotalCap"|"BadTime")` · `markFired` · `spawnSpec(Config.AntiAir, aim)`(**`TargetFactions` 항상 포함**) · `barrelUpdate(Barrel, state, yaw, pitch, now, force) → (state, write)` · `angleDiff` · `sustainedDps`.

### 3.5 `BaseUiState`(D-207) — 머리말이 정본
`parseEvent`·`dedupKey`·`accept`·`minutesLeft`·`baseName`·`message`·`eventsFromAttributes`·`compute`·`toastRects`.

### 3.6 `Projectile.victimAllowed(allowedFactions: {string}?, victimFaction: any) → boolean`(D-211)
nil 목록 = 항상 true(6b 불변), 표이면 `victimFaction` 이 문자열이고 목록에 있을 때만 true(nil 진영·빈 표 = false).

### 3.7 `ProjectileService` 추가(base-server, 동작 보존, D-211)
- `SpawnRequest.TargetFactions: { string }?` — `requestShapeOk`: nil 이거나 문자열 배열(원소 1~32자, 개수 <= `Names.Faction` 수 3)이어야 한다(아니면 `Invalid`, 기존 거절 코드·카운터 그대로). 통과하면 `ProjectileRecord.TargetFactions` 에 복사 저장.
- 피해자 진영 해석 `victimFactionOf(model)`: 플레이어 캐릭터 = `FactionService.getFaction(player)`, 그 밖의 Humanoid Model = `Attr.Faction`(문자열), 차량 = `VehicleService.getDamageContext(vehicle).Faction`, 모르면 nil.
- **`classifyHit`**: `record.TargetFactions ~= nil` 이고 `not Projectile.victimAllowed(...)` 이면 `(victim, false)`(= 데미지 불가 → 통과, `CombatService` 가 없는 시험 세계의 조기 반환보다 **먼저** 본다). **`blastTargetOf`**: 같은 조건이면 nil(폭발 후보에서 뺀다). `TargetFactions == nil` 이면 두 함수 모두 기존 코드 경로 그대로. 카운터·`getCounters()` 모양은 바꾸지 않는다(기존 스펙 `toEqual` 보호).

### 3.8 `BaseService`(서버, Priority 71) — `Services/BaseService.luau`
```lua
BaseService.StructureDamaged: Signal   -- :Connect(function(structureId: string, hpBefore: number, hpAfter: number, source: DamageSource) end)  실제로 HP 가 줄 때마다(피해 > 0)
BaseService.BaseHalfDestroyed: Signal  -- :Connect(function(baseId: string) end)   반파 진입 순간 한 번(StructureDamaged 뒤)
BaseService.BaseRebuilt: Signal        -- :Connect(function(baseId: string) end)   재건 시각 도래 → 장부를 전부 복구한 **뒤** 한 번(9단계가 조각을 복원)
BaseService.isReady(): boolean                                  -- 장부가 만들어져 있는가(맵 준비 후)
BaseService.damageStructure(structureId: string, amount: number, source: DamageSource): number   -- 실제 피해(0 이상). 아래 규칙
BaseService.getBaseStatus(baseId: string): { Ratio: number, State: string, RebuildAt: number? }?   -- State = Names.BaseState 값, RebuildAt 은 반파일 때만. 모르는 기지·준비 전이면 nil. 복사본
BaseService.getStructureHp(structureId: string): (number?, number?)   -- (현재, 최대), 없으면 nil
BaseService.getStructures(baseId: string): { { Id: string, Hp: number, MaxHp: number, Instance: Instance? } }?   -- 계획 순서
BaseService.getCounters(): { Damaged: number, DamageTotal: number, Ignored: { [string]: number }, HalfDestroyed: number, Rebuilt: number, MeleeAttacks: number, MeleeHits: number, Notified: number, AttrWrites: number, Ticks: number }
type DamageSource = { Kind: string, Attacker: Player?, Detail: string? }   -- Kind = Names.DamageKind 값(없거나 모르면 거절)
```
- **`damageStructure`**(동기, yield 없음): ① 준비 전 → 0(`Ignored.NotReady`) ② `source` 가 표가 아니거나 `Kind` 가 `BaseLedger.kindAllowed(Config.Base.DamageKinds, Kind)` 가 아니면 0(`Ignored.Kind` — **소총 `Bullet` 은 여기서 막힌다**) ③ `amount × Debug.Base.StructureDamageMultiplier` 를 `BaseLedger.damage` ④ `Ok` 면 `StructureDamaged:Fire`, 복제 Attribute 갱신 표시, `BaseStatus.onRatio` → `HalfDestroyed` 이벤트면 상태 저장·기지 폴더 Attribute 즉시 쓰기·알림·`BaseHalfDestroyed:Fire` ⑤ `Applied` 반환(`Unknown/Invalid/Dead` 는 0, `Ignored.*` 카운터). 호출은 서버 서비스만(클라이언트 리모트 없음).
- **수명주기**: `Init(ctx)`(대기 금지·재호출 안전: 연결은 Janitor): `Net.event(Names.Remote.BaseStatusChanged)`, `MapService.Ready` 연결(ok → `build()`, 아니면 장부 비움·`isReady` false), `MonsterService.Attacked` 연결, Heartbeat 누적기 **하나**(`Config.Base.CheckInterval`). `Start(ctx)`: `MapService.isReady()` 면 `build()`. 서비스가 없으면 그 기능만 건너뛴다(nil 검사).
- **`build()`(멱등: 같은 계획이면 건너뜀)**: `MapService.getPlan().Bases` → `BaseLedger.new`·기지마다 `BaseStatus.new()`; `CollectionService:GetTagged(Names.Tag.BaseStructure)` 를 `Attr.StructureId` 로 색인해 구조물에 `Instance` 연결(없으면 `Log.warn` 한 번, 장부는 계획만으로 동작); 기지 폴더(`Workspace.Map.Bases:FindFirstChild(baseId)`)에 `BaseState = Intact`·`BaseHpRatio = 1`·`BaseRebuildAt = 0`, 구조물 인스턴스에 `StructureHpRatio = 1` 을 쓴다. 이전 장부·상태는 버린다(맵 재생성).
- **근접 피해 `onMonsterAttacked(player, origin, direction, range, info)`**: 준비 전·`MonsterService.getStats(player)` 가 nil 이면 무시. `StructureMelee.boxOf`(+ `MapService.getGroundY()`)로 만든 상자(HP 0 인 구조물은 `Alive = false`)와 `attack` 으로 `StructureMelee.select(Config.Base.Melee, ...)` → 각 `Id` 에 `damageStructure(id, StructureMelee.damageFor(Config.Base.Melee, stats.AttackDamage), { Kind = "Melee", Attacker = player, Detail = info.MonsterId })`. 카운터 `MeleeAttacks`(대상이 없어도 +1)·`MeleeHits`.
- **틱**: 누적기가 `CheckInterval` 마다 ① 반파 기지마다 `BaseStatus.check(cfg, status, serverNow)` → `Rebuilt` 이벤트면 `BaseLedger.restoreBase` → 상태 Intact → Attribute 즉시(`BaseState`·`BaseRebuildAt = 0`·`BaseHpRatio`·구조물 `StructureHpRatio = 1`) → 알림 → `BaseRebuilt:Fire` ② 표시가 밀린 Attribute(구조물·기지 비율)를 `publishDecision` 으로 마저 쓴다(`Ticks += 1`).
- **알림**: `Players:GetPlayers()` 중 `Config.Base.Notify.Factions[FactionService.getFaction(player)] == true` 인 접속자에게 `Net.fireClients(Names.Remote.BaseStatusChanged, 목록, { BaseId, Event, RebuildAt(Rebuilt 면 0), ServerTime })`. 받는 사람이 없으면 보내지 않는다.
- 상태 전환 Attribute 는 스로틀 없이 즉시, 비율 Attribute 는 `publishDecision`(D-206). `Debug.Base.VerboseLog` 로그.

### 3.9 `AntiAirService`(서버, Priority 80) — `Services/AntiAirService.luau`
```lua
AntiAirService.getTurrets(): { { Id: string, BaseId: string, Model: Model, Enabled: boolean, LastShotAt: number? } }   -- 만든 순서(계획 기지·슬롯 순), 복사본
AntiAirService.getCounters(): { Turrets: number, MissingPads: number, Ticks: number, DisabledTicks: number, Targeted: number, LosChecks: number, LosBlocked: number, Shots: number, ShotRejected: { [string]: number }, CapBlocked: number }
```
- **수명주기**: `Init(ctx)`: 연결(Janitor)·`MapService.Ready`(ok → `rebuildTurrets()`, 아니면 비움)·Heartbeat 누적기 하나(`Config.AntiAir.TickInterval`), 대기 금지·재호출 안전. `Start(ctx)`: 맵이 이미 준비됐으면 `rebuildTurrets()`.
- **`rebuildTurrets()`(멱등)**: `Workspace.AntiAirTurrets`(`Names.Folder.AntiAir`)를 만들거나 비운다. 계획 `Bases[].AntiAirSlots` 마다 `Tag.BasePad` + `Attr.PadId == slot.Id` 패드 인스턴스를 찾아(패드는 플레이스홀더 단일 Part 이거나 실제 Model(D-006) — 둘 다 `PVInstance` 로 받고, Part·Model 이 아닌 종류는 별도 경고 후 건너뜀. 없으면 `MissingPads += 1`·경고, 건너뜀) `ModelFactory.create(Config.AntiAir.Turret.AssetId)` 를 만든다: `Name = slot.Id`, `Attr.BaseId`·`Attr.PadId`, `Tag.AntiAirTurret`, 받침 중심 y = 패드 윗면(Part: `GetPivot().Position.Y + Assets.MapPad_AntiAir.Size[2] / 2`, Model: `GetBoundingBox()` 윗면. 수평 위치 = `GetPivot().Position`) + 받침 높이 / 2, 방향 = `slot.Yaw`. `Barrel` 의 `WeldConstraint` 를 지우고 모든 파트 `Anchored = true`. **회전 중심 = 받침 중심 + `Turret.PivotOffset`**, 포신 CFrame = `CFrame.new(회전 중심) * CFrame.Angles(0, rad(yaw), 0) * CFrame.Angles(rad(pitch), 0, 0) * CFrame.new(0, 0, -3)`(Assets 의 포신 중심 오프셋). 포탑 상태(`TurretState`·`BarrelState`)는 서비스 메모리. 포탑은 `Tag.BaseStructure` 가 아니고 HP 가 없다.
- **틱**(포탑마다, 순서 고정): ① 괴수 후보 한 번 모으기: `CollectionService:GetTagged(Names.Tag.Monster)` 중 `MonsterService.isMonster(model)`(없으면 태그만) ∧ `Humanoid.Health > 0` ∧ 루트 파트 → `Candidate`(`Position`·`Velocity = AssemblyLinearVelocity`·`Alive`·`IsMonster = true`·`Id` = 모델 Id 문자열) ② `AntiAir.isEnabled(Config.AntiAir, BaseService.getBaseStatus(baseId)?.State, Config.Debug.AntiAir.Disabled)` 아니면 `DisabledTicks += 1`·건너뜀 ③ `pickTarget(Targeting, 회전 중심, 후보, los)`: `los(c)` = 포신 끝(회전 중심에서 표적 방향 `MuzzleLength`)에서 `c.Position` 까지 `workspace:Raycast`(`RaycastParams` Exclude = { 포탑 Model, 그 후보 Model }, 물 무시 `Config.Projectile.Collision.IgnoreWater`)가 아무것도 안 맞으면 가시, 맞으면 `LosBlocked += 1`. **단 맞은 것이 Humanoid 를 가진 Model(군인·민간인·다른 괴수)이나 등록된 차량(`VehicleService.getVehicleOf`)이면 포탄이 통과하는 대상이므로(D-211) 그 Model 을 Exclude 에 더해 다시 쏜다(최대 `Config.Projectile.Collision.MaxPassThrough` 회, 넘으면 가려짐). 세계 파트(지형·건물·구조물·이웃 포탑 — 포탄도 여기서 터진다)만 가림막이다** ④ 표적 없으면 끝 ⑤ `AntiAir.aim(Weapon, { launchDirection = Projectile.launchDirection }, 회전 중심, { Position, Velocity })` nil 이거나 `Reachable == false` 면 끝 ⑥ `barrelUpdate`(발사 직전이면 `force = true`)로 쓸 때만 포신 CFrame 갱신 ⑦ `canFire(Weapon, state, now, ProjectileService.getLiveCount(ownerKey), 모든 포탑 getLiveCount 합)` 가 `Ok` 면 `ProjectileService.spawn({ AttackerFaction = Names.Faction.Military, OwnerKey = "AntiAir:" .. turretId, WeaponId, Kind, Origin = Vector3(spec.Origin), Velocity = Vector3(spec.Velocity), Gravity, Lifetime, MaxRange, Explosion, TargetFactions = spec.TargetFactions, IgnoreInstances = { 포탑 Model } })` — 성공(`Id ~= nil`)이면 `markFired`·`Shots += 1`, 실패 코드는 `ShotRejected[code]`, `TurretCap/TotalCap` 은 `CapBlocked`(마지막 발사 시각 불변, 다음 틱에 재시도).
- `Config.Debug.AntiAir.Disabled` 가 true 면 ③ 이전에 모두 건너뜀(`DisabledTicks`). `Debug.AntiAir.VerboseLog` 로그.

### 3.10 `BaseController`(클라이언트, Priority 76)·`Ui/BaseToastView`(D-207)
- **`BaseController`**: `Init`(대기 금지, 서버 통신 없음)에서 `Net.onClientEvent(Names.Remote.BaseStatusChanged)`·Attribute(`Faction`) 연결, PlayerGui 가 없으면 `Start` 가 기다려 View 를 만든다. 상태 = `toasts`·`seen`·`syncedFor`(진영이 알림 대상 진영으로 바뀔 때마다 한 번 접속 동기화). 이벤트 수신: `BaseUiState.parseEvent(Config.Base.Client, payload)` → nil 이면 무시 → `accept(seen, event)` 가 false 면 무시 → `toasts` 에 `{ Key, Event, At = os.clock() }`(Rebuilt 이면 그 기지의 이전 `seen` 키·반파 토스트 제거). **접속 동기화**(`Config.Base.Client.JoinSync` ∧ 현재 진영이 `Config.Base.Notify.Factions` 의 true): `workspace:WaitForChild("Map", WaitForChildTimeout)` → `Bases` 하위 폴더들의 `Attr.BaseState`·`Attr.BaseRebuildAt` 읽기 → `eventsFromAttributes(목록, workspace:GetServerTimeNow())` → 위와 같은 경로. 갱신은 `task.defer` 로 합치고 Heartbeat 연결은 **토스트가 하나 이상 있는 동안만**(페이드 때문). 시험용 `getView`·`getState`. 계산 = `BaseUiState.compute`, 배치 = `toastRects(Config.Ui.BaseToast, 배율 적용 전 화면, SpawnChoiceUiState.buttonRect(Config.Ui.SpawnChoice, 같은 화면, VehicleUiState.openButtonRect(Config.Ui, 같은 화면)), 줄 수, { Avoid = 다른 HUD 영역 목록, Slots = MaxVisible })`. `Avoid` = 차량 소환 열기 버튼·스폰 위치 열기 버튼·`MapLoadingState.otherHudRects` 의 진영 변경 버튼·카운트다운·포인트·상점·클랜 버튼(`FactionPanel` 은 DisplayOrder 가 토스트보다 높은 모달이라 제외). **기본 자리**는 스폰 위치 열기 버튼 아래 가운데 열이고, `Avoid` 와 겹치거나 줄이 `Slots` 개 못 들어가면 **폴백**(빈자리 탐색: 위쪽 우선, 너비를 `Config.Ui.BaseToast.MinWidth` 까지 줄이며 `Avoid`·앵커를 `Gap` 만큼 피해 가장 많은 줄이 들어가는 곳 — 줄 수 > 너비 > 위쪽 순). 폴백이 기본 자리보다 줄을 더 못 만들면 기본 자리를 쓴다. `Slots` 덕분에 `count` 가 달라도 줄 i 의 자리는 같다. `Avoid` 가 없으면 폴백 없이 기본 자리 규칙만(순수 단위 시험용).
- **`Ui/BaseToastView.new({ Parent, Config }) → View`**: `ScreenGui "BaseToast"`(`ResetOnSpawn = false`, `DisplayOrder = Ui.BaseToast.DisplayOrder`, `IgnoreGuiInset` 는 기존 View 와 같게, `UIScale = Config.Platform`), 줄 = 둥근 `Frame` + `TextLabel`(`TextScaled = false`, `TextSize = Ui.BaseToast.TextSize`), 클릭 입력 없음(`Active = false`). `View:Render(rows: { BaseUiState.Row }, rects: { Rect })`(색 = Kind 별 `HalfDestroyedColor`/`RebuiltColor`, 투명도 = `BackgroundTransparency` 와 `Alpha` 합성)·`View:SetLayout(screen, isTouch)`·`View:Destroy()`.

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값, 사양 고정값은 "고정값")
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Base` | `HalfDestroyedRatio`(고정 0.5) `RebuildSeconds`(고정 1800) `CheckInterval` `DamageKinds`(Bullet=false 고정) `Melee{DamageMultiplier MaxStructuresPerAttack RangePadding}` `Publish{RatioStep MinInterval}` `Notify.Factions` `Client{ToastSeconds MaxVisible JoinSync WaitForChildTimeout MaxIdLength}` | logic·server·client(읽음) |
| `AntiAir` | `TickInterval` `DisableWhenHalfDestroyed` `Targeting{Range MinRange RequireLineOfSight MaxLosChecks TargetFactions}` `Weapon{Id Kind FireInterval Speed Gravity Lifetime MaxRange Explosion MuzzleLength LeadIterations MaxLeadSeconds MaxLivePerTurret MaxLiveTotal}` `Turret{AssetId PivotOffset}` `Barrel{AngleEpsilon MinInterval}` `Balance.HitRatio` | logic·server |
| `Strings.Base` | `HalfDestroyed`(`%s`,`%d`) `Rebuilt`(`%s`) `UnknownName` `Names[기지 Id]` | logic·client |
| `Ui.BaseToast` | 표시 순서 49·크기 420x52·간격·색·글자 20·`FadeSeconds` | logic·client |
| `Debug.Base` / `Debug.AntiAir` | `VerboseLog`·`StructureDamageMultiplier`(라이브 1)·`RebuildTimeScale`(라이브 1) / `VerboseLog`·`Disabled`(라이브 false) | server |
| `Assets/AntiAir` | `AntiAir_Turret_T1`(원기둥 받침 6x3x6 + `Barrel` 박스 1.2x1.2x8, 이름표 '방공 포탑') | server |
관계(설계자의 `base_config.spec` 이 검사): 반파 비율·재건 시간 = 사양 값·`DamageKinds` 키 = `Names.DamageKind` 전부(Bullet 거짓)·모든 기지 종류에 방공 자리 1개 이상·한 구조물이 합계의 절반 미만·포탄이 `Config.Projectile.Limits` 안(속도·중력·수명·사거리·폭발 반경/피해·`MaxLivePerTurret <= MaxPerOwner`·`MaxLiveTotal < MaxTotal`)·`Targeting.TargetFactions == { "Monster" }`·포탄 사거리 >= 표적 사거리·`MuzzleLength` = 포신 앞 끝 거리·`Strings.Base.Names` 가 모든 기지 Id 를 덮음·토스트 표시 순서 48 < x < 50.

## 5. Names (추가됨)
`Attr`: `StructureHpRatio`(구조물 인스턴스)·`BaseState`·`BaseHpRatio`·`BaseRebuildAt`(기지 폴더 `Workspace.Map.Bases.<BaseId>`). `Tag.AntiAirTurret`(포탑 Model). `Remote.BaseStatusChanged = "Base.StatusChanged"`. `Folder.AntiAir = "AntiAirTurrets"`(Workspace). 새 섹션 `BaseState`(Intact/HalfDestroyed)·`BaseEvent`(HalfDestroyed/Rebuilt) — 문자열은 순수 `BaseStatus.State/Event` 와 같다.

## 6. 리모트 프로토콜
| 이름 | 종류·방향 | 인자 → 검증 / 반환 |
|---|---|---|
| `Base.StatusChanged` | RemoteEvent S→클라이언트(`Config.Base.Notify.Factions` 진영의 접속자) | `{ BaseId: string, Event: "HalfDestroyed"|"Rebuilt", RebuildAt: number(Rebuilt 면 0), ServerTime: number }`. 클라이언트→서버 호출은 없다(검증할 클라이언트 입력 없음, 호출 제한 없음). 클라이언트가 `WaitForChild` 로 기다리므로 `BaseService.Init` 이 `Net.event` 로 미리 만든다. 클라이언트는 `parseEvent` 로 형식·길이를 검증한다 |
구조물 피해·반파·재건·방공 사격은 전부 서버가 정한다. 클라이언트가 읽는 Attribute(`BaseState` 등)는 표시용이다.

## 7. 수명주기·Priority
서버: `BaseService` **71**(`MapService` 35·`MonsterService` 70 뒤. `Init` 에서 `ctx.Services.MapService/MonsterService/FactionService`, 없는 서비스는 nil 검사) · `AntiAirService` **80**(`ProjectileService` 77·`SpawnChoiceService` 79 뒤. `MapService/BaseService/MonsterService/ProjectileService`) · `ProjectileService` 77(추가만). Heartbeat 누적기: `BaseService` 1개·`AntiAirService` 1개, 연결은 Janitor, `Init` 재호출에도 겹치지 않음, 대기 금지. `MapService.Start` 재실행(`Ready` 재발화)은 두 서비스가 장부·포탑을 새로 만든다. 클라이언트: `BaseController` **76**(`SpawnChoiceController` 75 뒤). `profile_write_window.spec` 이 `Init` 의 대기·Net 수신을 잡는다(클라이언트는 `Net.onClientEvent` 만).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 9(건물 파괴) | **`BaseService.damageStructure(structureId, amount, source)`** 가 중화기 폭발(`ProjectileService.Exploded` 의 `Kind` Heavy)·접촉 파괴의 구조물 HP 입구(`Debug.Base.StructureDamageMultiplier` 는 안에서 곱함). `BaseService.StructureDamaged`(조각 떼어내기)·**`BaseRebuilt`(30분 뒤 조각 복원 — 9단계는 따로 타이머를 만들지 않고 이 신호에 맞춘다)**·`BaseHalfDestroyed`·`getStructures/getBaseStatus`. `Tag.AntiAirTurret` 포탑은 건물 파괴 대상이 아니다. 방공 포탄의 `Exploded` 는 `WeaponId = Config.AntiAir.Weapon.Id`·`Kind = Explosion`·`attackerFaction = Military` 로 나가므로 9단계가 `Heavy` 만 대상으로 삼으면 자동으로 빠진다. 기지 구조물 인스턴스는 HP 0 이어도 남아 있다(9단계가 조각으로 대체) |
| 10~11 | 영향 없음 |
| 12(모바일) | `Ui.BaseToast`·`BaseUiState.toastRects` 겹침 허용치 0 유지(순수·클라이언트 시뮬레이션으로 고정, 8단계 수정으로 이미 0). 새 HUD 가 생기면 `BaseController.refreshView` 의 `Avoid` 목록에 추가. 토스트 글자 크기(폴백에서 너비 `MinWidth` 면 두 줄로 접힘)·터치 배율 확인 |
| 13(성능) | `BaseService.getCounters()`·`AntiAirService.getCounters()`·Heartbeat 누적기 2개(1초·0.25초)·포탑 최대 약 22개(기지 5곳 4~6자리)×괴수 최대 10 후보·가시선 Raycast 상한 3/포탑/틱·Attribute 쓰기 횟수(`AttrWrites`) |
| 모든 단계 | 구조물 HP·기지 상태는 `BaseService`, 포탑은 `AntiAirService`, 피해는 `CombatService.applyDamage`(괴수 대상 포탑 포탄은 `ProjectileService` 경유)·`damageStructure` 로만 |

## 9. 테스트 계획 (사양 문장 → 스펙, `tests/unit/base/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식의 시뮬레이션 스펙(실제 `BaseService`·`AntiAirService`·`ProjectileService`·`CombatService` 소스를 가짜 세계에서 실행; `MonsterService` 는 가짜 — `Attacked` 신호·`getStats`·`isMonster`).
**9.1 test-support(가장 먼저)** — `baseworld.spec`·`serviceworld_base.spec`·`clientworld_base.spec`: `ServiceWorld.new({ base = true | { 옵션 } })` = `projectile`(→ combat·vehicle·monster…)을 켠 세계에 `BaseWorld` 설치. 서버: ① `BaseWorld.defaultBases()` = 3a `BaseLayout.Base` 모양의 가짜 기지 2~3곳(지상 기지 구조물 5·공군 기지 방공 6자리·해군 기지) — 구조물 `{ Id, Kind, Center, Yaw, Size, MaxHp }`·`AntiAirSlots`·`TotalMaxHp`·`Footprint`, 가짜 `MapService`(`getPlan() = { Bases, GroundY, WaterY, Hash }`·`getBase`·`getGroundY`·`isReady`·`Ready` 신호·`hasFailed`, 기존 가짜 확장) ② 가짜 인스턴스: 구조물 파트(`Tag.BaseStructure`·`Attr.StructureId`·`Attr.BaseId`)·방공 패드 파트(`Tag.BasePad`·`Attr.PadId`)·기지 폴더(`Workspace.Map.Bases.<BaseId>`) ③ `world.addMonster({ Position, Velocity, Health, MonsterId })` → `Tag.Monster`·`Attr.Faction = Monster`·루트 `AssemblyLinearVelocity`·Humanoid 가진 모델 + 가짜 `MonsterService.isMonster/getStats/Attacked` ④ `world.monsterAttack(monster|player, { Origin, Direction, Range, AngleDegrees?, VerticalReach?, AttackDamage? })` = `Attacked` 신호 발화(+ 그 공격력의 `getStats`) ⑤ `world.advance(초)`·`world.stepBase()`(= `CheckInterval` 만큼 시계·Heartbeat)·`world.stepAntiAir()`(= `TickInterval`) ⑥ `world.addHuman`(기존)으로 군인·민간인·차량을 포탑 근처·폭발 반경에 둔다 ⑦ 읽기: `world.structureHp(id)`·`world.baseFolderAttrs(baseId)`·`world.structureAttr(id, name)`·`world.statusEvents()`(`Base.StatusChanged` 발화 기록 `{ Players, Payload }`)·`world.shots()`(`ProjectileService.spawn` 호출 기록)·`world.damageLog()`(`CombatService.Damaged`). 클라이언트(`ClientWorld.new({ base = true })`): ⑧ `world.fireBaseStatus(payload)`(`Base.StatusChanged` 수신)·`world.setBaseFolder(baseId, { BaseState, BaseRebuildAt })`(가짜 `Workspace.Map.Bases`)·`world.setFaction(f)`·`world.toastRows()`(뷰에 그려진 줄)·`world.stepClient(초)`. 기존 시험의 기본 동작은 그대로(옵션을 켰을 때만).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| 구조물 HP 장부: 피해·**0 아래로 안 내려감(클램프)**·합계 비율·존재하지 않는 구조물(`Unknown`)·비양수·비유한 피해(`Invalid`)·이미 0(`Dead`)·`restoreBase`(전부 최대)·모르는 기지·`kindAllowed`(**소총 `Bullet` 거짓**·모르는 종류 거짓)·`quantize`(0·1 경계)·`publishDecision`(스로틀·`force`·처음 값) | `baseledger.spec`(logic) |
| "**HP 합계가 50% 이하가 되면 반파**": 경계(정확히 50% 포함·50% 초과는 아님)·**한 번만 진입**·진입 시 `RebuildAt = now + RebuildSeconds`·**추가 피해는 타이머를 늘리지 않음**·"**30분 뒤 재건**": 경계(`now == RebuildAt` 포함)·한 번만 `Rebuilt`·시계 비정상(비유한·뒤로 점프 → 대기 상한)·비정상 ratio·`remaining` | `basestatus.spec`(logic) |
| 괴수 근접 → 구조물: 회전(yaw 0·90·180·임의) 직사각형 거리·수직 도달·부채꼴 (a)~(d)·사거리 경계(+`RangePadding`)·가까운 순·상한·`Alive = false` 제외·`boxOf`·`damageFor` | `structuremelee.spec`(logic) |
| 방공 판단: `isEnabled`(반파 꺼짐·디버그 꺼짐·상태 모름)·**`pickTarget`: 표적은 괴수뿐(`IsMonster`·`Alive`)·사거리 경계(`MinRange`~`Range`)·가장 가까운·동률 Id·가시선 토글(검사 상한·오류=가려짐)**·`aim`(정지·이동 표적 선행·닿을 수 없음·비유한)·`canFire` 코드 4종·경계·`spawnSpec`(**`TargetFactions` 포함**)·`barrelUpdate`(임계값·간격·방위 순환·force)·`angleDiff`·`sustainedDps` | `antiair.spec`(logic) |
| "**인간 수십 명이 중후반 무기로 계속 공격해야 잡는 수준**": 한 기지 방공 합계 DPS(`sustainedDps`) 로는 가장 약한 괴수(6종 최저 체력)를 `MinSeconds` 안에 못 잡는다·포탄이 `Config.Projectile.Limits` 안·`heavy_balance`·`air_balance`·`ship_balance`·5a 소총 스펙 입력 불변 확인 | `antiair_balance.spec`(logic) |
| 알림: `parseEvent`(형식·길이·종류)·`dedupKey`/`accept`·`minutesLeft`(올림·최소 1)·`message`(두 문구)·`eventsFromAttributes`(반파·남은 시간만)·`compute`(최근 N개·만료·페이드)·`toastRects`(6개 화면 × PC/터치 배율: 360x640·667x375·844x390·932x430·1280x720·1920x1080 — 첫 줄 이상·화면 안·스폰 위치 버튼·차량 소환 버튼·진영 변경 버튼·카운트다운·포인트·상점·클랜 버튼과 겹침 0, `Avoid` 폴백·`Slots` 자리 고정·`MinWidth`) | `baseuistate.spec`(logic) |
| `victimAllowed`: nil 목록 = true·목록 안/밖·nil·비문자열 진영·빈 표 | `projectile_victimallowed.spec`(logic) |
| 변이 시험(순수, `tests/support/Mutate`): 반파 경계를 `<` 로·재진입 허용(타이머 연장)·재건 경계 삭제·클램프 삭제·`kindAllowed` 가 Bullet 허용·표적에서 `IsMonster` 검사 삭제·`isEnabled` 의 반파 꺼짐 삭제·`spawnSpec` 의 `TargetFactions` 삭제·`victimAllowed` 항상 true·`publishDecision` 스로틀 삭제 | `base_logic_mutation.spec`(logic) |
| 서버 장부·피해: 맵 준비 후 장부(계획 `MaxHp`·합계 = `TotalMaxHp`)·`damageStructure` 실제 피해·클램프·`StructureDamaged` 인자·**소총(`Bullet`)·환경 피해는 0**·알 수 없는 구조물·준비 전 0·복제 Attribute(5% 단위·`MinInterval`·기지 폴더)·인스턴스 없는 구조물도 장부 동작·`Debug` 배율·맵 재생성 시 새 장부 | `baseservice_ledger_sim.spec`(server) |
| 서버 반파·재건: 합계가 정확히 50% 가 되는 피해로 반파(경계)·`BaseHalfDestroyed` 한 번·`getBaseStatus`(`RebuildAt = 서버시각 + 1800`)·**반파 중 추가 피해가 `RebuildAt` 불변**·29분 59초에는 반파 유지·**1800초에 전부 원상 재건**(모든 구조물 HP 최대·상태 Intact·`BaseRebuilt` 한 번·Attribute)·다른 기지 무영향·재건 뒤 다시 반파 가능·`Debug.RebuildTimeScale` | `baseservice_status_sim.spec`(server) |
| 서버 근접 연결: `Attacked` 신호 → 부채꼴 안 구조물에 `AttackDamage × 1.5`·범위 밖·방향 반대 무피해·가까운 순 상한 3·HP 0 인 구조물 건너뜀·`getStats` nil 무시·여러 번 공격으로 반파까지·카운터 | `baseservice_melee_sim.spec`(server) |
| 서버 알림: 반파·재건 때 군인에게만 `Base.StatusChanged`(`Notify.Factions`)·민간인·괴수에게 안 감·접속자 없음·페이로드 형식·기지 폴더 Attribute 가 이벤트와 일치·`Init` 재호출에 연결 하나 | `baseservice_notify_sim.spec`(server) |
| 서버 방공: 슬롯마다 포탑 생성(이름 = 슬롯 Id·`Tag.AntiAirTurret`·패드 위 높이·`BaseId`/`PadId`·`Tag.BaseStructure` 아님·HP 없음)·패드 없으면 건너뜀(`MissingPads`)·맵 재생성 시 다시 만듦·**괴수 사거리 안에서 `ProjectileService.spawn`(`AttackerFaction = Military`·`OwnerKey`·`TargetFactions`)**·사거리 밖·`MinRange` 안쪽·가장 가까운 괴수·주기(`FireInterval`)·포탄 상한(`TurretCap`/`TotalCap`)·가시선 가림(벽 파트)·**포구 앞의 군인·민간인·차량은 가림막이 아님(통과 횟수 상한 포함)**·패드가 실제 Model 로 교체돼도 포탑 생성·**인간·차량·더미는 표적이 아님**·포신 갱신 임계값·`Debug.Disabled` | `antiairservice_sim.spec`(server) |
| **서버 아군 오사 금지**: 군인·민간인·군 차량·민간 차량이 포탑 폭발 반경 한가운데에 있어도 피해 0(`CombatService.applyDamage` 호출 없음)·괴수만 피해(`Applied`)·포탑 포탄이 인간을 통과(`PassThrough`)·`TargetFactions` 없는 6b 호출은 인간에게 피해(동작 보존)·진영 모르는 대상 안 맞힘 | `antiairservice_friendly_sim.spec`(server) |
| `ProjectileService.TargetFactions`: 요청 검증(형식·길이·개수 → `Invalid`)·폭발 후보 필터·선분 충돌 통과·nil 이면 6b 와 같음(기존 폭발·충돌 시험의 핵심 케이스 재확인) | `projectileservice_targetfactions_sim.spec`(server) |
| 서버 반파 중 포탑 꺼짐: 반파 → 같은 상황에서 발사 없음(`DisabledTicks`)·재건 → 다시 발사·`DisableWhenHalfDestroyed = false` 면 반파여도 발사·다른 기지 포탑 무영향 | `antiairservice_disable_sim.spec`(server) |
| 종단 흐름: 괴수가 기지를 근접 공격 → 구조물 HP 감소 → 반파(알림) → 포탑 꺼짐 → 30분 경과 → 재건(알림)·포탑 재가동 → 괴수 접근 시 포탑 사격 | `base_flow_sim.spec`(server) |
| 변이 시험(서버): 반파 경계 삭제·타이머 연장(재진입 허용)·재건 복구 삭제·소총 피해 허용·표적 필터 삭제(인간 표적)·**`TargetFactions` 필터 삭제(아군 오사)**·꺼짐 조건 삭제·클램프 삭제 | `base_server_mutation.spec`(server) |
| 클라이언트 토스트(PC·모바일): 이벤트 수신 → 문구(`반파 — N분`·`재건 완료`)·중복 이벤트 한 번·접속 동기화로 이미 반파인 기지 알림(진영이 대상일 때만)·페이드·만료·`MaxVisible` 상한·`ResetOnSpawn = false`·`Config.Platform` 배율·잘못된 페이로드 무시·`Rebuilt` 가 반파 토스트 정리·Heartbeat 연결은 토스트 있는 동안만 | `client_basetoast_sim.spec`(client) |
| 클라이언트 배치: 실제 연결 결과 = 순수 `toastRects`·기존 HUD(스폰 위치 버튼·차량 소환 버튼·진영 변경 버튼·MapLoading·포인트·상점·클랜 버튼)와 겹침 **0**(6개 화면 × PC/터치, 허용치 0, 모든 화면에서 첫 줄 이상 보임) | `client_basetoast_layout_sim.spec`(client) |
| 변이 시험(클라): 중복 제거 삭제·접속 동기화 삭제·만료 삭제·형식 검증 삭제 | `base_client_mutation.spec`(client) |
| 정합(통과 중·읽기 전용) | `base_config.spec`(설계자) |
기존 1~7b 스펙을 깨지 않는다(`names.spec`·`config.spec`·`project_sync.spec`·`projectileservice_*`·`heavy_balance`·`mapservice_*`·`monsterservice_*`·정적 점검·`profile_write_window` 포함). 전체 게이트는 약 60초.

## 10. 결정·위험·미결
- 결정: `docs/DECISIONS.md` **D-202~D-215**(사양 해석·범위 / 장부 서비스 / 근접 경로 / 반파 상태 기계 / 복제 Attribute / 알림·UI / 반파 중 꺼짐 / 포탑 서비스·발사 / 모양·포신 / **아군 오사 필터** / 표적·조준 / 밸런스 / 수정 범위 / 설계 기록).
- 위험(Studio·실제 엔진에서만 확인): ① **포신 `Barrel` 파트의 `WeldConstraint` 제거 + 앵커 CFrame 직접 갱신**이 실제로 원하는 대로 도는가·계단식 회전이 어색한가(보간은 12·13단계 후보) ② 포탄이 포탑·기지 구조물·괴수 몸 파트에 처음 맞는 위치(포신 끝 `MuzzleLength` 7 에서 나가 자기 포탑·같은 기지 구조물을 맞혀 터지지 않는가 — `IgnoreInstances` 는 포탑 Model 만, 구조물은 맞으면 폭발) ③ 가시선 Raycast 가 큰 괴수의 본체·구조물 박스 때문에 과하게 막히는가 ④ 포탄 한 발 피해 200 이 체감상 '압박'인가(`Config.AntiAir.Weapon`) ⑤ 근접 한 번에 구조물이 맞는 범위(`RangePadding`·부채꼴 근사)가 괴수 몸집과 맞는가, 괴수 한 마리가 반파까지 걸리는 시간(약 1분 내외 예상) ⑥ 스트리밍(`StreamingEnabled`)에서 기지 폴더 Attribute 가 접속 직후 읽히는가(폴더는 즉시 복제, 구조물 파트는 스트리밍) ⑦ 포탑 파트 CFrame 복제 비용(기지당 최대 6대)과 토스트 위치가 실제 화면(모바일)에서 겹치지 않는가 ⑧ 맵 재생성(`MapService.Start` 재실행)은 개발용이라 포탑·장부 재생성이 실제로는 거의 안 쓰인다.
- 미결(이번에 결정하지 않음): 방공 포탑이 인간 공중 유닛(전투기·헬기)을 쏘는지(없음, D-202), 반파 중 추가 효과(스폰·소환 제한), 포탑 HP·수리, 재건 시각 영속, 중화기 구조물 피해 종류(`Heavy` 만? `Explosion` 포함?), 군인이 자기 기지를 부수는 것, 괴수 접촉 파괴와 장부의 이중 피해 규칙(9단계).

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio 에서만 확인되는 것: 위 위험 ①~⑧, 기지마다 방공 포탑 위치·모양(회색 원기둥 + 포신 박스 + 이름표 '방공 포탑')·포신이 괴수를 따라 도는 모습·포탄이 날아가는 모습, 괴수로 기지 구조물을 때릴 때 HP 가 줄고 반파 때 토스트('<기지> 반파 — N분 뒤 재건', 모바일·PC 위치)가 뜨는 것, `Debug.Base.RebuildTimeScale` 을 줄여 재건 토스트·포탑 재가동 확인, 군인·민간인·차량이 포탑 사격 한가운데 있어도 안 맞는 것, 괴수가 포탑에게 맞는 정도의 체감.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저, base-logic 과 병렬) | 이 문서 §3.7~§3.10·§9.1, `tests/support/{ServiceWorld,ClientWorld,ProjectileWorld,MonsterWorld,ShipWorld,CarrierWorld,VehicleWorld}`, `tests/unit/carrier/{carrierworld,serviceworld_carrier,clientworld_carrier}.spec`(패턴), `Logic/BaseLayout`(기지 Base 모양), `Services/{MapService,MonsterService,ProjectileService,CombatService}`(가짜가 흉내 낼 계약), `Config/{Base,AntiAir,Projectile,Map}` | `tests/support/BaseWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(`opts.base` 최소 확장만), `tests/support/{ProjectileWorld,MonsterWorld}.luau`(필요할 때 최소 확장만), `tests/unit/base/{baseworld,serviceworld_base,clientworld_base}.spec.luau` |
| **base-logic** | §3.1~§3.6·스텁 머리말, `Logic/{MonsterMelee,Projectile,Relation,SpawnChoiceUiState,VehicleUiState,CarrierRepair}`(선례), `tests/support/Mutate`, `tests/unit/carrier/{carrierrepair,spawnchoiceuistate,carrier_logic_mutation}.spec`·`tests/unit/projectile/heavy_balance.spec`·`tests/unit/monster/monsterstats_balance.spec`(패턴), `Config/{Base,AntiAir,Monster,Projectile,Strings,Ui,Platform}`, D-202~D-213 | `src/shared/Logic/{BaseLedger,BaseStatus,StructureMelee,AntiAir,BaseUiState}.luau`, `src/shared/Logic/Projectile.luau`(`victimAllowed` 추가만), `tests/unit/base/{baseledger,basestatus,structuremelee,antiair,antiair_balance,baseuistate,projectile_victimallowed,base_logic_mutation}.spec.luau` |
| **base-server**(test-support·base-logic 뒤) | §3.7~§3.9·§7·§9, `Services/{MapService,MonsterService,ProjectileService,CombatService,FactionService,SpawnChoiceService}`(선례: 서비스 구조·Janitor·카운터), `server/Map/MapBuilder`(기지 폴더·구조물 인스턴스 이름), `Logic/{Base*,StructureMelee,AntiAir,Projectile}`(**실제 구현**), `ModelFactory`·`Assets/{AntiAir,Map}`, `Config/{Base,AntiAir,Projectile,Debug,Net}`, D-202~D-214, `tests/support/*`, `tests/unit/projectile/projectileservice_*`·`tests/unit/carrier/spawnchoiceservice_sim` | `src/server/Services/{BaseService,AntiAirService}.luau`(새), `src/server/Services/ProjectileService.luau`(§3.7 추가만), `tests/unit/base/{baseservice_ledger_sim,baseservice_status_sim,baseservice_melee_sim,baseservice_notify_sim,antiairservice_sim,antiairservice_friendly_sim,antiairservice_disable_sim,projectileservice_targetfactions_sim,base_flow_sim,base_server_mutation}.spec.luau` |
| **base-client**(test-support·base-logic 뒤) | §3.5·§3.10·§7, `Controllers/{SpawnChoiceController,VehicleController}`, `Ui/{SpawnChoiceView,VehicleSummonView}`, `Logic/{BaseUiState,SpawnChoiceUiState,VehicleUiState,MapLoadingState}`(**실제 구현**), `Config/{Base,Ui,Strings,Platform}`, D-207 | `src/client/Controllers/BaseController.luau`(새), `src/client/Ui/BaseToastView.luau`(새), `tests/unit/base/{client_basetoast_sim,client_basetoast_layout_sim,base_client_mutation}.spec.luau` |
`Names.luau`·`Config/*`·`Data/*`·`Assets/*`·`Util/Placeholder`·`Logic/AssetSpec` 스캐폴딩은 설계자 소유(읽기 전용, 값 조정만 허용). `tools/check/apinames_allow.txt`: 이번 단계는 새 Roblox API 가 없을 것으로 본다(`CollectionService:GetTagged`·`workspace:Raycast`·`RaycastParams`·`BasePart.AssemblyLinearVelocity`·`Instance:PivotTo`·`WeldConstraint:Destroy`·`Players:GetPlayers` 는 이미 쓰는 이름) — 새 이름이 걸리면 공식 문서 확인 후 이유와 함께 추가만. base-server·base-client 는 base-logic 이 끝나기 전에 스텁 시그니처만으로 개발해도 되지만 연결부 시뮬레이션 스펙은 test-support 와 base-logic 이 끝난 뒤 쓴다. 통합 단계가 `lune run scripts/check fix` 전체 통과를 확인하고 `PROGRESS.md`·이 문서의 "결과"를 채운다.

## 13. 결과

- **최종 검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 70초). 테스트 8221개·스펙 320개(7b 7728개·295개 대비 +493개·+25 스펙; 통합 단계 8196개 뒤 토스트 배치 리뷰 수정으로 시험 추가). 리뷰 보류 항목 없음.
- **결정**: D-202~D-217(마지막 D-217 = 마무리 기록). 8단계 커밋 "8단계: 기지 방공(자동 포탑)과 기지 구조물 HP·반파 30분 재건".
- **공개 API 요약**: 서버 `BaseService.damageStructure(id, amount, source) → 실제 피해`·`getBaseStatus`·`getStructureHp`·`getStructures`·`isReady`·`getCounters`·신호 `StructureDamaged`/`BaseHalfDestroyed`/`BaseRebuilt`(Priority 71), `AntiAirService.getTurrets`·`getCounters`(80), `ProjectileService.spawn` 의 선택 필드 `TargetFactions`(동작 보존), 리모트 `Base.StatusChanged`(S→C). 순수 `BaseLedger`·`BaseStatus`·`StructureMelee`·`AntiAir`·`BaseUiState`·`Projectile.victimAllowed`. 클라이언트 `BaseController`(76, 시험용 `getView`·`getState`)·`Ui/BaseToastView`(`ScreenGui "BaseToast"`).
- **계약과 달라진 점(코드에 맞춰 문서화)**: ① `BaseController` 의 토스트 나이 시계는 `workspace:GetServerTimeNow()`(계약은 `os.clock`; 차이만 쓰므로 동작 같음) ② `BaseLedger.quantize` 는 칸 번호 기반 계산(같은 칸 = 같은 값, `1 - step` 경계는 `(칸 수 - 1) / 칸 수`) — 통합 단계에서 고쳐 `BaseService` 의 우회를 단순화 ③ 방공 후보 `Candidate.Id` 는 괴수 Model 이름 ④ 시험 세계: 기지 구조물·방공 패드 `CanQuery = true` 기본(`base = { queryable = false }` 로 끔), `MonsterService` 는 가짜가 기본(`base = { fakeMonster = false }`).
- **알려진 한계**: 연결부는 가짜 Roblox 환경(`BaseWorld`)에서만 시험했다(위험 ①~⑧ 은 Studio 확인, `PROGRESS.md` 사용자 직접 확인 목록). **토스트 배치**(리뷰 수정 반영): 기본 자리(스폰 위치 버튼 아래)에 줄이 모자라거나 다른 HUD 와 겹치면 빈자리로 옮겨(`Avoid`·`MinWidth` 폴백) 6개 화면 × PC/터치 모두 첫 줄 이상·겹침 0 이다. 다만 터치 667x375(1줄, 위쪽 왼쪽 너비 179px)·터치 360x640(1줄)·터치 844x390(2줄)·PC 360x640(2줄)처럼 좁은 화면은 `MaxVisible` 3 보다 적게 보인다(HUD 가 빽빽해 자리가 없음, 12단계에서 HUD 배치를 확정하며 늘린다). 폴백 자리는 화면 아래쪽(조이스틱 근처)일 수 있다 — 실제 기기 확인은 사용자 직접 확인 목록. 방공은 '압박'이지 '처치'가 아니다(D-213). 포탑 HP·수리·반파 영속 저장·구조물 시각 파괴는 없다(D-202, 9단계).
- **다음 단계(9)에 주는 인수인계**: §8 표 그대로. 입구 `BaseService.damageStructure`(`Debug.Base.StructureDamageMultiplier` 는 안에서 곱함), 조각 떼기 `StructureDamaged`, 조각 복원 `BaseRebuilt`(별도 타이머 금지), `Tag.AntiAirTurret` 은 파괴 대상 아님, 구조물 인스턴스는 HP 0 이어도 남아 있다. 미결: 중화기 구조물 피해 종류(`Heavy` 만? `Explosion` 포함?)·군인이 자기 기지를 부수는 것·괴수 접촉 파괴와 장부의 이중 피해.
