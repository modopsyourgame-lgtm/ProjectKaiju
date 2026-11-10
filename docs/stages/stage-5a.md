# 5a단계 설계 계약 — 괴수 기반: 6종 데이터·능력치·서식지 규칙·상륙 페널티·업그레이드 효과·재생·근접 공격·선택·몸체 [5단계 1/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-103~D-117**, 그리고 D-004·D-014·D-025·D-034·D-036·D-057·D-082~D-102), 이전 계약 `stage-1.md`(§3.9 스폰·§8), `stage-2a.md`(§3.7·§8), `stage-3b.md`(§3.6~3.7·§8), `stage-4.md`(§3.7·§8).
구현자는 자기 소유 파일(§12)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/Monster.luau`(값 포함, **표 주석에 6종 비교표**) + `Config/{Strings,Ui,Net,Debug}.luau` 추가 키, `Data/Habitats.luau`, `Assets/Monsters.luau`(6종 몸 플레이스홀더), `Names.luau` 추가분(Attr 8·Tag 2·Remote 4), `Logic/{MonsterStats,Habitat,MonsterMelee,MonsterSelectState,MonsterHudState}.luau`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다), `tools/check/apinames_allow.txt`(`GetBoundingBox`), `tests/unit/monster/monster_config.spec.luau`(통과 중). 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- "괴수 6종 = 생물형/비생물형 × 육지/바다/항공. 데이터 레지스트리에 Tier 필드를 둬서 상위 괴수를 데이터만 추가해 늘릴 수 있게 한다. 지금은 Tier1 6종만."
- "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매한다."
- "능력치 = 계열 기본값 × 서식지 배율(Config): 생물형 = 체력 높음·속도 빠름·감지 범위 좁음. 비생물형 = 체력 비교적 낮음·재생 높음·속도 비교적 느림·감지 범위 매우 넓음. 육지형 = 균형형(모든 배율 1.0 근처). 항공형 = 속도 위주, 비행과 착륙(지상 이동)을 전환할 수 있다(5b). 바다형 = 물에서는 속도·체력·공격속도가 모두 우월하다. 육지(그리고 항행 불가 폭의 강)에 오르면 체력이 주기적으로 감소하고 공격속도가 크게 느려진다."
- "체력이 매우 높고 재생도 있어서 인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는 수준이 목표다."
- "근접 공격을 하고, 지나가는 건물을 파괴한다."(건물 파괴는 9단계 — 5a 는 훅만)
- "업그레이드 3종(최대 체력, 감지 범위, 재생력)은 괴수마다 따로 사고 따로 저장하며 다른 괴수로 승계되지 않는다."(저장·구매는 2a 완료, 이번엔 효과 적용)
- "괴수 이름은 Bio_Land_T1 같은 임시 ID 만, 기존 영화·게임 괴수를 닮은 디자인·이름 금지, 3D 디자인은 만들지 말고 회색 박스/원기둥 플레이스홀더 + 이름표(BillboardGui)."
### 하는 것
능력치 계산 / 서식지·환경 규칙(바다형 물/육지, 드레인) / 업그레이드 효과 / 재생 / 근접 공격(서버 검증) / 선택(`Monster.Select`·선택 창 대기) / 몸체 만들기·스폰 위치 공급자 / 클라이언트 선택 창·공격 입력·카메라·HUD / 밸런스 목표 스펙.
### 하지 않는 것(훅만)
**감지 공유·빨간 Highlight(5b)** — `Attr.DetectionRange`·`Tag.Monster` 만 둔다 / **항공형 비행·착륙(5b)** — `Data/Habitats.Info.Air.CanFly`·`Config.Monster.Flight.Enabled=false` 만 / **건물 파괴(9)** — `MonsterService.Attacked` 시그널 + `Tag.MonsterBody` 만(5a 는 건물에 아무것도 안 한다) / 괴수 소리·피격 UI·괴수 전용 포인트 HUD / 선택의 영구 저장(D-107).

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Config/{Monster,Strings,Ui,Net,Debug}`, `Data/Habitats`, `Assets/Monsters`, `Names`, 스텁 5개, `monster_config.spec` | 순수/프로젝트 | 수치·이름·데이터·외형·스텁 | 설계자(완료) |
| `tests/support/MonsterWorld.luau`(새), `ServiceWorld`·`ClientWorld`(`opts.monster` 최소 확장) | 시험 지원 | 가짜 괴수 캐릭터·공간 질의·가짜 Shop/Map/Spawn 확장·클라이언트 카메라/태그 | test-support |
| `Logic/MonsterStats` | 순수 | 계열×Tier×서식지×환경×업그레이드 능력치, 몸 기하, 카메라 줌, 밸런스 DPS | monster-logic |
| `Logic/Habitat` | 순수 | 물/육지 판정, 환경 배율, 드레인·재생 틱, 체력 비율 유지, 스폰 점 선택 | monster-logic |
| `Logic/MonsterMelee` | 순수 | 방향 검증, 부채꼴 대상 선택(결정적), 쿨다운 | monster-logic |
| `Logic/MonsterSelectState` | 순수 | 선택 판정 코드·선택 창 대기(Pick)·카드/카운트다운/배치 | monster-logic |
| `Logic/MonsterHudState` | 순수 | 전투 HUD 숨김 규칙·쿨다운·경고·공격 버튼 배치·공격 이펙트 계획 | monster-logic |
| `Services/MonsterService` (70) | Roblox(서버) | 선택·스폰 공급자·적용(능력치)·Heartbeat(재생·환경·드레인)·공격 | monster-server |
| `server/Monster/MonsterBody` | Roblox(서버) | `ModelFactory` 모델 → 괴수 몸(루트·Humanoid·태그·속성) | monster-server |
| `Services/SpawnService` (30, **추가만**) | Roblox(서버) | `registerSpawnGate`·`recheckSpawns` (§3.7) | monster-server |
| `Controllers/MonsterSelectController` (63) + `Ui/MonsterSelectView` | Roblox(클라) | 선택 창·'괴수 선택' 버튼·확인 흐름 | monster-client |
| `Controllers/MonsterController` (64) + `Ui/MonsterHudView` | Roblox(클라) | 공격 입력(PC·모바일)·쿨다운/경고 HUD·카메라 줌·공격 이펙트 | monster-client |
| `Controllers/CombatController` (**한 줄 수정**) | Roblox(클라) | 괴수에게 전투 HUD·입력 숨김(§3.9) | monster-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`.

### 3.1 `Logic/MonsterStats` · 3.2 `Logic/Habitat` · 3.3 `Logic/MonsterMelee` · 3.4 `Logic/MonsterSelectState` · 3.5 `Logic/MonsterHudState`
**규칙은 스텁 머리말이 계약이다**(검사 순서·코드 값·공식·좌표 규약). 요점:
- **능력치** = `Family[계열] × Tier[번호] × Habitat[서식지] × 환경 배율(Habitat.environmentMultiplier) × 업그레이드(1 + PerLevel × 레벨, 레벨은 Config.Shop.Upgrades 최대로 자름)`. `AttackCooldown = Family.AttackCooldown ÷ 최종 AttackRate`. 모르는 계열·서식지·Tier 는 `(nil, 코드)`.
- **환경 상태** `Water`(MapService.isNavigable == true) / `Land`(육지·항행 불가 강) / `Neutral`(물 의존 없는 서식지, **맵 정보를 모를 때**). 바다형만 `Config.Monster.Environment.Sea` 가 적용된다.
- **드레인**: `Land` 가 연속 `DrainInterval` 지속될 때마다 `최대 체력 × DrainFraction`(서버 멈춤 뒤에도 한 번에 한 번). **재생**: 지연(`Regen.Delay`, 기본 0) 뒤 `RegenPerSecond × min(경과, MaxStep)`, 체력이 줄어든 것을 피격으로 감지.
- **최대 체력 변경 시 체력 비율 유지**(`Habitat.rescaleHealth`, 살아 있으면 최소 1).
- **근접**: 방향 `normalizeDirection`(길이 1 ± 허용) → `horizontalDirection`(수평 투영, 거의 수직이면 캐릭터 방향) → `selectTargets`(수평 거리 ≤ 사거리+반경, |dy| ≤ VerticalReach, 수평 각도 ≤ 반각, 겹치면 통과, 거리 오름차순·Id 사전순, `CleaveCap`) → 쿨다운 `tryAttack`(허용 오차).
- **선택**: `decide` 검사 순서 `Invalid → WrongFaction → NotFound → NotUnlocked → Same → Ok`. 선택 창 대기 `Pick{EndsAt, Confirmed}`.
- **HUD**: `shouldHideCombatHud`·`attackReady`·`compute`·`attackButtonRect`(점프 영역·다른 HUD 회피)·`warningRect(ui, screen, avoid)`(물 밖 경고 알약: 중심 = 화면 높이 × `WarningAnchorY` 에서 시작해 위쪽 가운데 '진영 변경'·카운트다운·'괴수 선택' 영역과 겹치면 그 아래로 `WarningGap` 간격을 두고 민다, 결과는 항상 화면 안)·`attackFx`. `MonsterHudView` 는 경고 알약만 별도 `ScreenGui "MonsterHudTop"`(`CoreUISafeInsets`, 같은 DisplayOrder)에 두어 위쪽 가운데 버튼들과 같은 안전 영역 좌표로 겹침을 계산한다.

### 3.6 `MonsterService` (서버, Priority 70)
```lua
MonsterService.Selected: Signal   -- :Connect(function(player: Player, monsterId: string) end)   선택이 바뀔 때(Ok 일 때만, Same 은 발화 안 함)
MonsterService.Spawned: Signal    -- :Connect(function(player: Player, monsterId: string, character: Model) end)   능력치 적용이 끝난 직후
MonsterService.Attacked: Signal   -- :Connect(function(player: Player, origin: Vector3, direction: Vector3, range: number, info: AttackInfo) end)
--   direction = 수평 단위벡터, range = 이번 공격의 최종 사거리(AttackRange). AttackInfo = { MonsterId: string, AngleDegrees: number, VerticalReach: number, Hits: { Model } }   Hits = applyDamage 를 호출한 대상.
--   9단계 건물 파괴 훅: 이 부채꼴 안의 건물 조각을 부순다. 5a 는 건물에 아무것도 하지 않는다. 쿨다운·검증을 통과한 공격마다(대상이 없어도) 발화
MonsterService.getMonsterId(player: Player): string?             -- 살아 있는 괴수 몸의 ID. 괴수 몸이 없으면(죽음·대기·다른 진영) nil
MonsterService.getStats(player: Player): Stats?                  -- 지금 적용 중인 능력치(MonsterStats.Stats 의 복사본). getMonsterId 가 nil 이면 nil
MonsterService.getSelection(player: Player): string?             -- 다음 스폰에 쓸 선택(괴수 진영 여부와 무관하게 서버가 기억, 접속 중이 아니면 nil)
MonsterService.setSelection(player: Player, monsterId: any): (boolean, string)   -- 서버 코드용(리모트와 같은 판정 = MonsterSelectState.decide). 코드 = MonsterSelectState.Code
MonsterService.isMonster(instance: Instance?): boolean           -- Tag.Monster 를 가진 Model(살아 있든 아니든)
MonsterService.getCounters(): { Attacks: number, Rejected: { [string]: number } }   -- 거절 사유별 카운터(13단계 입력)
```
- **상태**: `record = { Selected: string, Pick: Pick?, Seq: number, Body: BodyState?, LockedId: string?, Attack: MonsterMelee.CooldownState, AttackSeq: number, Janitor }`, `BodyState = { Character, Humanoid, Root, MonsterId, Habitat, Env, Stats, Regen: Habitat.RegenState, Drain: Habitat.DrainState, Levels }`. 플레이어 이탈·진영 이탈(괴수가 아님)·캐릭터 사망/제거 때 정리(Janitor). 기본 선택 = `MonsterSelectState.defaultMonster(UnlockCatalog, "Monster")`(접속 시 기록). 선택은 **서버 메모리에만**(퇴장하면 사라짐, D-107).
- **스폰 공급자**(Init 에서 등록 + `MapService.Ready` 때마다 다시 등록 + `Start` 에서 `MapService.isReady()` 면 다시 등록 — **MapService 가 Finish 단계에 진영 전부의 공급자를 (나중에 등록해서 덮어쓰며) 등록하기 때문**, D-110):
  - `registerSpawnProvider("Monster", fn)`: 선택(또는 `LockedId`)을 확정해 `record.LockedId` 에 **잠근다**(공급자 둘 사이 선택 변경 경쟁 방지). **맵이 준비되지 않았으면**(`MapService.isReady() ~= true` — 플랜이 없거나, 플랜은 있어도 생성이 실패·진행 중: `failRun` 은 플랜을 지우지 않고 임시 패드를 남긴다) nil(임시 패드; 선택 잠금은 nil 을 돌려줘도 먼저 한다). 맵이 준비됐으면 **절대 nil/NaN 이 아님**(몸 측정 `geometryOf` 가 실패하거나 카탈로그 항목이 없어도 기본 높이 `Body.DefaultRootSize[2]/2 + HipClearance + SpawnClearance`·`Land` 표면으로 유한한 위치): `Habitat.pickSpawnPoint(plan.Spawn.Monster, Habitat.spawnSurface(…), rand)` → 점이 없으면(`"None"`) `MapService.pickSpawn("Monster")`(3b 가 항상 유한한 Pose 를 준다). 위치 y = `(Sea ? plan.WaterY : plan.GroundY) + geometry.SpawnLift`(몸 측정은 `MonsterBody.measure` 를 에셋 ID 별로 한 번 캐시). `CFrame.new(x, y, z) * CFrame.Angles(0, rad(Yaw), 0)`.
  - `registerCharacterProvider("Monster", fn)`: `LockedId`(없으면 선택)로 `MonsterStats.compute`(환경 = 바다형이면 Water, 그 밖 Neutral, 업그레이드 = `ShopService.getUpgradeLevel`) → `MonsterBody.create` → 부모 없는 Model. 실패·오류면 nil(SpawnService 가 기본 휴머노이드로 대체, 경고 로그).
  - `Debug.Monster.ForceMonsterId` 가 비어 있지 않으면 선택·해금 검사를 무시하고 그 ID 를 쓴다(시험용).
- **`DataService.ProfileLoaded`**: 살아 있는 몸이 있으면 `applyStats`(체력 비율 유지). 프로필 로드 전에 스폰해 업그레이드 레벨 0 으로 계산된 몸을 바로잡는다(`UpgradeChanged` 는 구매 때만 발화한다). `DataService` 가 없으면(시험 세계) 연결하지 않는다.
- **`CharacterSpawned(player, character, faction)`**: faction ≠ Monster → 괴수 상태 정리만. 괴수이고 `character:GetAttribute(Attr.MonsterId)` 가 있으면 `BodyState` 구성 → **환경을 실제 루트 위치로 다시 판정** → `applyStats`(아래) → `Humanoid.MaxHealth = Health = Stats.MaxHealth`(4단계 `HumanMaxHealth` 는 `RegenFactions.Monster=false` 로 건드리지 않는다, D-101) → `Spawned`. 몸이 없으면(공급자 실패로 기본 휴머노이드) `Log.warn` 후 `BodyState=nil`.
- **`applyStats(body)`**(Spawn·UpgradeChanged·환경 전환에서 같은 함수): `Levels` = `ShopService.getUpgradeLevel(player, 괴수ID, 업그레이드ID)` 3개, 환경 배율 = `Habitat.environmentMultiplier`, `MonsterStats.compute` → `MaxHealth` 가 바뀌면 `Habitat.rescaleHealth` 로 `Humanoid.Health` 비율 유지(Spawn 때는 가득) → `Humanoid.WalkSpeed`·`JumpPower` → Character Attribute `DetectionRange`·`MonsterAttackCooldown`·`MonsterOffWater` → `Habitat.noteHealth`. 값이 같으면 다시 쓰지 않는다.
- **`ShopService.UpgradeChanged(player, monsterId, …)`**: 살아 있는 몸의 괴수 ID 와 같으면 `applyStats`(체력 비율 유지). 다른 괴수의 업그레이드는 무시(승계 없음).
- **Heartbeat 한 곳**(누적기 3개): ① `Regen.TickInterval` — 살아 있는 몸마다 `Habitat.regenStep` → `Humanoid.Health = min(MaxHealth, Health + 양)` → `noteHealth`; 선택 창 만료 확인(만료·확정 때 `SpawnService.recheckSpawns()` + 상태 푸시). ② `EnvTickInterval` — `Habitat.environment(Data/Habitats, 서식지, MapService.isReady() and getPlan() ~= nil, MapService.isNavigable(루트 x, z))`; 바뀌었으면 `applyStats`; `Habitat.drainStep` 양 > 0 이면 `CombatService.applyDamage({ Victim = player, Amount = 양, Kind = "Environment", Source = "HabitatDrain" })`(공격자 없음 — `AllowNoAttacker.Environment` 가 받는다, 사망·킬 크레딧·포인트는 4단계 경로 그대로).
- **정리**: 연결 전부 Janitor, `PlayerRemoving` 에서 record 삭제, 서비스 `Init` 을 다시 불러도 연결이 겹치지 않는다.
- **근접 공격 `onAttack(player, direction)`**(`Net.onServerEvent(MonsterAttack, handler, validate)`, validate = `Validate.vector3`; 한 동기 구간, 순서가 계약, 거절은 조용히 무시 + 카운터 `Rejected[사유]`):
  1. 접속 중·record·`BodyState` 있음, 아니면 무시(`NoBody`). 2. 진영 == Monster, `SpawnService.getPhase == "Alive"`, Humanoid 체력 > 0 (`NotAlive`), `not isSpawnHeld()`. 3. `normalizeDirection` 실패 → `BadDirection`. 4. `tryAttack(record.Attack, now, Stats.AttackCooldown, Melee.CooldownTolerance)` ≠ Ok → `TooSoon`(쿨다운은 **서버가 가진 현재 능력치** — 클라이언트 값 무시). 5. 방향 = `horizontalDirection(dir, 루트 LookVector, Melee.MinHorizontal)`(nil → `BadDirection`). 6. 후보 = `workspace:GetPartBoundsInRadius(루트 위치, queryRadius, OverlapParams{ Exclude, 내 캐릭터 })` → 파트에서 부모 사슬을 올라가 `Humanoid` 가진 Model(중복 제거, 죽은 것 제외, `HumanoidRootPart` 위치·`Radius = nil`) → 대상 종류: **플레이어 캐릭터는 `RelationService.canDamage(attacker, victim)` 통과, 플레이어가 아닌 것은 `CombatService.isDummy` 인 것만**(Studio 확인용), 그 밖은 건너뜀. 7. `selectTargets` → 대상마다 `CombatService.applyDamage({ Attacker = player, Victim = 대상 Model, Amount = Stats.AttackDamage, Kind = "Melee", HitPos = 대상 루트, Source = 괴수ID })`. 8. `record.AttackSeq += 1` → `Attr.MonsterAttackSeq`, `Attacked:Fire(...)`, `Attacks += 1`. 피아·킬 크레딧·포인트(`awardKill`)는 `applyDamage` 가 한다(괴수↔괴수 불가·같은 클랜 무관은 표 그대로).
- **선택 `onSelect(player, monsterId)`**(`Net.onServerInvoke`): `MonsterSelectState.decide(UnlockCatalog, "Monster", MAX_ID_LENGTH, { Faction = FactionService.getFaction, MonsterId, Unlocked = ShopService.isUnlocked, Current })` → `Ok`: `record.Selected` 변경·`Selected` 발화·상태 푸시. **`Ok` 와 `Same` 모두 선택 창 대기를 확정**(`MonsterSelectState.confirm`, `SpawnService.recheckSpawns()`). 응답 `(ok = code ∈ {Ok, Same}, code)`. 살아 있는 몸은 건드리지 않는다(**다음 스폰부터 적용**, D-107). 사망 후 부활 대기 중에도 변경할 수 있고 부활은 기존 쿨다운을 따른다.
- **선택 창 게이트**: `SpawnService.registerSpawnGate("MonsterPick", fn)`, `fn(player, faction) = faction == "Monster" and 보류`. record 의 `Pick` 이 없으면 **이 자리에서 만들어**(`newPick(now, PickSeconds)`, `Debug.Monster.SkipPickWindow` 면 확정 상태로) 보류한다 — `FactionChanged` 처리 순서상 `SpawnService` 가 먼저 `tryBegin` 하므로 게이트가 스스로 창을 시작해야 경쟁이 없다(D-108). `FactionChanged`(→ Monster) 핸들러도 같은 `ensurePick` 을 불러 상태를 푸시한다. 괴수가 아닌 진영으로 바꾸면 `Pick` 삭제.

### 3.7 `SpawnService` 추가(추가만 — 기존 동작·시험 불변)
```lua
SpawnService.registerSpawnGate(key: string, fn: (player: Player, faction: string) -> boolean): () -> ()   -- 플레이어별 스폰 보류 게이트. true = 이번에는 스폰을 시작하지 않는다. 같은 key 는 교체. 반환 = 해제 함수
SpawnService.recheckSpawns()                                                                          -- 게이트가 열렸을 수 있다고 알림: 다음 Heartbeat 에 폴링 간격을 기다리지 않고 대기자를 다시 검사(pollElapsed = PollInterval)
```
- `tryBegin` 순서: 전역 `spawnHolds`(3b) → 진영 있음 → **게이트들**(`pcall(fn, player, faction)`; true 면 `return`, 상태 변경 없음; **오류는 경고 후 "열림"**으로 취급해 스폰이 영원히 막히지 않게; 비불리언은 열림) → `SpawnFlow.beginSpawn`. 게이트는 대기자가 준비될 때마다(폴링마다) 다시 평가된다(상태 변경 없음 → 부작용 없음).
- 다른 진영·기존 시험 동작 불변(게이트가 없으면 이전과 같다). `isSpawnHeld()` 는 전역 열쇠만 본다(변경 없음).

### 3.8 `MonsterBody` (서버 전용 모듈, `src/server/Monster/MonsterBody.luau` — Services 폴더 밖이라 자동 로드되지 않는다)
```lua
MonsterBody.measure(model: Model): MonsterStats.Measure          -- GetBoundingBox/루트 크기로 잰 몸 높이·루트 높이·루트 아랫면의 몸 바닥 위 높이
MonsterBody.create(monsterId: string, stats: MonsterStats.Stats, info: { Family: string, Habitat: string, Tier: number }): (Model?, MonsterStats.Geometry?)
```
- `ModelFactory.create(monsterId)`(실제 모델이 있으면 그것, 없으면 회색 박스 + 이름표) → `HumanoidRootPart` 찾기(없으면 `Body.DefaultRootSize` 로 만들어 `WeldConstraint`) → `model.PrimaryPart = 루트` → 모든 `BasePart`: `Anchored=false`, `CanQuery=true`, `Tag.MonsterBody`; 루트 `CanCollide=RootCanCollide`·`Transparency=RootTransparency`, 그 밖 `CanCollide=BodyCanCollide`·`Massless=BodyMassless` → `measure` → `MonsterStats.geometry` → `Humanoid`(새로 만든다. 이미 있으면 재사용): `HipHeight`·`AutoRotate`·`RequiresNeck`·`BreakJointsOnDeath`·`UseJumpPower`·`JumpPower`·`WalkSpeed`·`MaxHealth = Health`·`CameraOffset = Vector3.new(0, CameraOffsetY, 0)`, `ShowHumanoidName == false` 이면 `DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None`·`HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff` → Character Attribute `MonsterId/MonsterFamily/MonsterHabitat/MonsterTier/DetectionRange/MonsterAttackCooldown/MonsterOffWater(false)/MonsterAttackSeq(0)` + `Tag.Monster` → **Parent 는 설정하지 않는다**. 실패(에셋 오류)면 nil + `Log.warn`. 모든 속성 이름은 공식 문서로 확인했다(Humanoid·WorldRoot·Player·Model 페이지, 2026-11-10; `GetBoundingBox` 는 허용 목록 등재).

### 3.9 클라이언트
- `Ui/MonsterSelectView.new({ Parent, Config }) → View`: `ScreenGui "MonsterSelect"`(`ResetOnSpawn=false`, `DisplayOrder = Ui.MonsterSelect.DisplayOrder`, `UIScale` = `Config.Platform`) — 어두운 막 + 패널(제목·카운트다운·카드 6장 스크롤·메시지·확인·닫기), 별도 `ScreenGui "MonsterSelectOpen"`(`OpenButtonDisplayOrder`)에 '괴수 선택' 버튼(위치 = `MonsterSelectState.openButtonRect`: 진영 변경 버튼·카운트다운 알약 아래. 좁은 세로 화면(너비 < `Ui.MonsterSelect.OpenButtonWrapMaxWidth`)에서는 카운트다운이 줄바꿈으로 두 줄이 될 수 있어 `OpenButtonCountdownLines`(2)줄 높이를 비워 둔다). `View:Render(vm)`·`View:SetLayout(screen)`(실제 화면 크기, View 가 배율로 나눈다)·`View:SetMessage(text)`·`View:Destroy()`, 신호 `View.CardPressed(monsterId)`·`ConfirmPressed`·`ClosePressed`·`OpenPressed`(`Util/Signal`). 카드 높이 ≥ 100px·버튼 ≥ 60px(터치).
- `Controllers/MonsterSelectController`(63): `Init` 에서 View 생성·입력 연결, **`Net.onClientEvent(MonsterState)` 는 `Start` 맨 앞**(Init 금지 — `profile_write_window.spec` 이 잡는다), `Start` 에서 `Net.invokeServer(MonsterGetState)` 를 응답이 올 때까지 `StateRetrySeconds` 간격으로 재시도. 상태 = `{ Snapshot(Seq 큰 것만 채택), Pending, Open, Message }`; 입력 = Player Attribute `Faction`·`DataController.getProfile().Unlocked`·`workspace:GetServerTimeNow()`. 카드를 누르면 `Pending`(로컬 강조, 서버 호출 없음), 확인 → `Net.invokeServer(MonsterSelect, ConfirmMonsterId)` → `(ok, code)` → 메시지(`resultMessage`, 응답 nil 이면 `Throttled`) → 성공하면 창 닫기(`Open=false`). 대기 창(`PickEndsAt` 남음)이면 자동으로 보이고 카운트다운은 Heartbeat 하나로 갱신(보일 때만 연결). 갱신은 같은 프레임에서 모아 한 번(`task.defer`). **클라이언트는 선택 결과를 신뢰하지 않고 표시만**(`Selected` 는 서버 스냅샷).
- `Ui/MonsterHudView.new({ Parent, Config }) → View`: `ScreenGui "MonsterHud"`(`DisplayOrder = Ui.MonsterHud.DisplayOrder`) — 쿨다운 막대(화면 가운데 아래)·물 밖 경고 알약·(터치면) 공격 버튼(`Active=true`, 누르고 있으면 연사). `View:Render(vm)`(`MonsterHudState.compute`)·`View:SetLayout(screen, isTouch, avoid)`·신호 `AttackPressed/AttackReleased`·`View:Destroy()`.
- `Controllers/MonsterController`(64): 입력 = PC 마우스 왼쪽(`gameProcessed` 아님·`GetFocusedTextBox() == nil`)·모바일 공격 버튼. **살아 있는 괴수일 때만**(`MonsterHudState.compute.Visible`). 누르고 있으면 Heartbeat 에서 `attackReady`(로컬 `LastAttackAt`, `Attr.MonsterAttackCooldown`)가 true 일 때마다 `Net.fireServer(MonsterAttack, workspace.CurrentCamera.CFrame.LookVector)` + `LastAttackAt = now`(서버가 쿨다운·방향을 다시 검증). **공격 이펙트는 서버가 받아들인 공격(`Attr.MonsterAttackSeq` 증가)에 반응**해 모든 클라이언트가 같은 코드로 그린다(`CollectionService:GetTagged/GetInstanceAddedSignal(Tag.Monster)` 로 괴수 캐릭터를 추적, 거리 `AttackFxMaxDistance` 밖은 생략): `MonsterHudState.attackFx` 로 만든 얇은 반투명 회색 원판 파트(`Anchored, CanCollide=false, CanQuery=false, CanTouch=false`, 폴더 `Workspace/<Folder.CombatFx>` 재사용 아님 — 클라이언트 로컬 폴더 `MonsterFx`), 수명 `AttackFxLifetime`, 동시 `AttackFxMaxLive`. **카메라**: 내 캐릭터에 `Attr.MonsterId` 가 있으면 `MonsterStats.cameraDistances(Config.Monster, character:GetExtentsSize().Y)` 로 `Player.CameraMaxZoomDistance/CameraMinZoomDistance` 설정, 괴수가 아니게 되면 `Init` 에서 저장해 둔 원래 값으로 복원.
- **전투 HUD 숨김(CombatController 한 줄)**: `readAlive(player)` 를 `Attr.SpawnPhase == Alive and not MonsterHudState.shouldHideCombatHud(Attr.Faction, "Monster")` 로 바꾼다(`MonsterHudState` 는 순수라 require 가능; `Faction` Attribute 변경도 구독해 갱신). 괴수는 무기가 없으므로 조준선·탄약·터치 버튼이 사라지고 마우스 입력은 `CombatController` 가 아니라 `MonsterController` 가 쓴다.

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Monster.Family` | `Bio`·`NonBio` 각 `MaxHealth WalkSpeed RegenPerSecond DetectionRange AttackDamage AttackCooldown` | monster-logic(읽음) |
| `Monster.Tier` / `Habitat` | 숫자 키 `[1]`(Tier) / `Land Sea Air` 각 7개 Stat 배율(`MaxHealth WalkSpeed RegenPerSecond DetectionRange AttackDamage AttackRate AttackRange`) | monster-logic(읽음) |
| `Monster.Environment.Sea` | `Water{MaxHealth WalkSpeed AttackRate}`·`Land{AttackRate RegenPerSecond}`·`DrainInterval`·`DrainFraction`; `EnvTickInterval` | monster-logic·server |
| `Monster.Regen`·`UpgradeEffect`·`Melee` | `Delay TickInterval MaxStep` / 업그레이드별 `{Stat, PerLevel}` / `Range AngleDegrees CleaveCap VerticalReach TargetRadius CooldownTolerance DirectionLengthTolerance MinHorizontal` | logic·server |
| `Monster.Body`·`Camera`·`Select`·`Flight` | 몸 설정 11개·카메라 4개·`PickSeconds`·`Flight.Enabled=false`(5b) | server·client |
| `Monster.BalanceTarget` | `Humans FewHumans Weapon Faction HitPart Distance HitRatio MinSeconds MaxSeconds` | monster-logic(스펙) |
| `Ui.MonsterSelect`·`Ui.MonsterHud` | 배치·크기(터치 ≥ 100px)·색·표시 순서(`MonsterHud 41 < Combat 42 < MonsterSelectOpen 43 < Shop 45 < Clan 46 < MonsterSelect 47 < FactionSelect 50`) | monster-client(자기 구역 값만 조정) |
| `Strings.Monster` | 선택 창·버튼·카운트다운·결과 7종·경고 | monster-client |
| `Net.RateLimitOverrides["Monster.*"]` | `Select`(2/4) `GetState`(1/3) `Attack`(4/6) | monster-server |
| `Debug.Monster` | `ForceMonsterId SkipPickWindow VerboseLog` | monster-server |
관계(설계자의 `monster_config.spec` 가 이미 검사): 식별자 한 벌(6종 = Names.Item = Data/Unlocks = Assets = Strings.Items), 표 키 완전성, 업그레이드 키 = `Names.Upgrade` 이고 최대 레벨은 `Config.Shop` 한 곳, 사양 방향(생물형 체력↑·속도↑·감지↓ / 비생물형 체력↓·재생↑·속도↓·감지 ≥ 2배, 육지 1.0 근처, 항공 속도↑, 바다 물 우월·육지 공격속도 ≤ 0.6), `Monster.Attack` 호출 제한 ≥ 최고 공격 속도 × 1.2, 표시 순서·터치 크기.

## 5. Names (추가됨)
`Attr`(Character, 서버만 설정·모두 읽기): `MonsterId`(string) `MonsterFamily` `MonsterHabitat` `MonsterTier`(number) **`DetectionRange`**(number studs — 5b) `MonsterAttackCooldown`(number 초) `MonsterOffWater`(boolean) `MonsterAttackSeq`(number, 증가). `Tag`: **`Monster`**(Model, 5b·9) `MonsterBody`(BasePart, 9). `Remote`: `MonsterSelect`·`MonsterGetState`·`MonsterState`·`MonsterAttack`. `Folder` 추가 없음(클라이언트 이펙트 폴더 `MonsterFx` 는 클라이언트 로컬 상수로 `MonsterHudView` 안에 둔다 — 복제되지 않는다).

## 6. 리모트 프로토콜 (모두 `Net` 으로)
| 이름 | 종류·방향 | 인자 → 서버 검증 / 페이로드 |
|---|---|---|
| `Monster.Select` | RemoteFunction C→S | `(monsterId: string)` → `(ok: boolean, code: string)`. `Validate.string(≤ Catalog.MAX_ID_LENGTH, ≥ 1)`, 진영 = Monster, 카탈로그의 괴수, `ShopService.isUnlocked`(서버). 코드 `Ok Same NotFound NotUnlocked WrongFaction Invalid`(+ 클라이언트 `Throttled`). 호출 제한으로 막히면 nil |
| `Monster.GetState` | RemoteFunction C→S | `() → Snapshot?`. 접속 직후 record 가 없으면 nil |
| `Monster.State` | RemoteEvent S→본인만 | `Snapshot = { Seq, Selected: string, PickEndsAt: number(0 = 대기 창 없음), ServerTime }`. 선택 변경·창 시작/확정/만료·진영 변경 때 푸시, `Seq` 단조(낡은 것은 클라이언트가 버림) |
| `Monster.Attack` | RemoteEvent C→S | `(direction: Vector3)`. `Validate.vector3` + §3.6 검증 순서. 응답 없음(결과는 데미지·`MonsterAttackSeq` Attribute) |
서버→클라이언트는 이벤트만. 클라이언트가 보낸 쿨다운·사거리·피해량·대상은 없고 서버가 전부 계산한다.

## 7. 수명주기·Priority
`MonsterService` **70**(`SpawnService` 30·`MapService` 35·`ShopService` 45·`WeaponService` 55·`CombatService` 60 뒤); 클라이언트 `MonsterSelectController` **63**·`MonsterController` **64**(`CombatController` 62 뒤). `Init`: 시그널은 모듈 로드 시점에 만들고, 리모트·게이트·공급자 등록·시그널 연결(`FactionChanged`·`CharacterSpawned/Died`·`UpgradeChanged`·`MapService.Ready`), `Net.event(MonsterState)` 미리 만들기, **대기 금지**. `Start`: `MapService.isReady()` 면 공급자 재등록. 서비스끼리 `require` 하지 않고 `ctx.Services`(`SpawnService`·`FactionService`·`RelationService`·`ShopService`·`CombatService`·`MapService`)로 쓴다 — **없는 서비스는 nil 검사**(시험 세계에 일부만 있을 수 있다; `MapService` 없음 = 맵 정보 없음 = Neutral·공급자 nil).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 5b(감지·비행) | `Attr.DetectionRange`(Character, 서식지·업그레이드 반영, 업그레이드 즉시 갱신), `Tag.Monster`(Model), 진영 판정 `RelationService.isEnemy`. 항공 비행은 `Data/Habitats.Info.Air.CanFly`·`Config.Monster.Flight` 에 값을 채우고 `MonsterService` 의 `applyStats`·`BodyState` 에 비행 상태를 추가(5a 는 지상 이동만). 환경 상태 `Env` 에 `Air` 가 필요하면 `Habitat.environment` 확장 |
| 6~7(차량·함선) | `MonsterService.isMonster(instance)`·`getMonsterId`; 괴수 피격은 `applyDamage` 그대로. 바다형·함선 항행 판정은 같은 `MapService.isNavigable` |
| 8(방공) | 포탑의 괴수 표적 = `Tag.Monster` + `Faction` Attribute 가 `Monster`(4단계 `AttackerFaction` 경로) |
| 9(건물 파괴) | **`MonsterService.Attacked(player, origin, direction, range, info)`**(부채꼴 정보 `AngleDegrees`·`VerticalReach` 포함) + `Tag.MonsterBody`(접촉 감지). 5a 는 건물을 건드리지 않는다 |
| 10·12 | 괴수 선택 창·공격 HUD 의 최종 배치·터치 점검은 12단계(`Config.Ui.MonsterSelect/MonsterHud`) |
| 13(성능) | `MonsterService.getCounters()`, Heartbeat 누적기 3개 부하(괴수 최대 10명), 공격당 공간 질의 1회 |
| 모든 단계 | 괴수 데미지는 `applyDamage` 로만(직접 `Health` 대입은 재생·비율 보정 한정), 괴수 선택·능력치는 `MonsterService` 가 유일한 창구 |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름, `tests/unit/monster/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식의 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행): 가짜 캐릭터·가짜 `MapService`(`isNavigable` 주입)·가짜 `ShopService`(업그레이드 레벨·해금)·`CombatService` 실제 소스.
**9.1 test-support(가장 먼저)** — `monsterworld.spec`·`serviceworld_monster.spec`·`clientworld_monster.spec`: `MonsterWorld.luau` 가 ① 가짜 괴수 캐릭터(`world.addMonster(player, { monsterId, position, health })` — 루트·Body·Humanoid(HipHeight 등 속성 기록)·Attribute·태그) ② 가짜 `workspace:GetPartBoundsInRadius`·`OverlapParams`(등록 파트의 축 정렬 박스와 구 교차, Exclude 필터, 호출 기록) ③ 가짜 서비스 팩토리 확장(`ShopService`: `getUpgradeLevel`·`setUpgradeLevel`·`UpgradeChanged`, `MapService`: `getPlan().Spawn.Monster`·`isNavigable` 주입 함수·`Ready`, `SpawnService` 가짜의 `registerSpawnGate`·`recheckSpawns` 호출 기록) ④ `CollectionService:AddTag/GetTagged/GetInstanceAddedSignal` 가짜(클라이언트·서버) ⑤ 클라이언트: `Player.CameraMaxZoomDistance/MinZoomDistance`, 마우스 왼쪽 입력, 카메라 `LookVector`, 로컬 괴수 캐릭터. 기존 시험의 기본 동작은 그대로(옵션 `opts.monster` 를 켰을 때만).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| "능력치 = 계열 기본값 × 서식지 배율", 생물형/비생물형 방향, 육지 1.0, 항공 속도, Tier 확장(행 추가만으로 새 Tier), 업그레이드 레벨당 효과·최대 레벨 자름·승계 없음, 입력 검증(모르는 계열·서식지·Tier·이상한 레벨), 몸 기하·카메라 줌 | `monsterstats.spec`(monster-logic) |
| "인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는 수준": 소총 N 명 지속 DPS(감쇠·부위·진영 상대 배율·재장전 비율) → 6종 모두 처치 시간 `[MinSeconds, MaxSeconds]`(업그레이드 0 → 최소, 최대 업그레이드·바다형 물 → 최대), `FewHumans` 는 `MaxSeconds` 안에 못 잡는다, 재생이 너무 커서 아무도 못 잡는 설정은 실패 | `monsterstats_balance.spec`(monster-logic) |
| "바다형: 물에서는 속도·체력·공격속도 우월 / 육지(그리고 항행 불가 강)에서는 체력 주기적 감소·공격속도 크게 느림": 환경 판정(물/육지/중립, 맵 모름 = 중립), 배율 표, 드레인(연속 시간·한 번에 한 번·물에 들어가면 중단·서버 멈춤 뒤 폭주 없음), 체력 비율 유지, 재생(지연·상한·피격 감지), 스폰 점 선택(표면·대체·없음·비유한 제외) | `habitat.spec`(monster-logic) |
| "근접 공격": 방향 검증·수평 투영·폴백, 부채꼴(거리·각도·수직·겹침·반경·경계), CleaveCap·결정적 순서(입력 순서 무관), 쿨다운 허용 오차 | `monstermelee.spec`(monster-logic) |
| "기본 해금 3종·비생물형은 구매": 선택 판정 코드 순서, 기본 선택(첫 기본 해금), 선택 창 대기(Pick), 카드 상태·카운트다운·확인 대상·잠김 표시·결과 메시지, 패널·열기 버튼 배치(여러 화면 크기에서 화면 안·다른 HUD 와 겹침 없음) | `monsterselectstate.spec`(monster-logic) |
| 전투 HUD 숨김, 쿨다운 표시·가능 여부, 경고, 공격 버튼 배치(점프·다른 HUD 회피, 360x640·667x375·844x390·932x430·1280x720·1920x1080), 공격 이펙트 계획 | `monsterhudstate.spec`(monster-logic) |
| 변이 시험(순수): 업그레이드 효과 무시, 환경 배율 무시, 드레인 삭제, 재생 지연 무시, 체력 비율 유지 삭제, 부채꼴 각도 무시, CleaveCap 무시, 쿨다운 허용 오차 방향 반전, 해금 검사 삭제 | `monster_logic_mutation.spec`(monster-logic, `tests/support/Mutate`) |
| 서버 선택: 진영·ID·해금·`Same`·`Invalid` 검증, 기본 선택, 다음 스폰부터 적용(살아 있는 몸 불변), 사망 후 변경, 선택 창 게이트(첫 선택 보류·확정·만료·`Debug.SkipPickWindow`·진영 전환 재시작·인간은 영향 없음), `Selected` 시그널, 리모트 제한, 상태 푸시 `Seq` | `monsterservice_select_sim.spec`(monster-server) |
| 스폰·몸체: 공급자 등록·`MapService.Ready` 뒤 재등록(3b 가 덮어써도 괴수 공급자가 이긴다), 서식지별 점(육지·바다·항공=육지)·대체·플랜 없음 nil·플랜 있으면 항상 유한, 선택 잠금, 몸 구조(루트·Humanoid 속성·Attribute 8·태그·`CanCollide`·`Massless`·이름표), `CharacterSpawned` 적용(MaxHealth = Health, WalkSpeed, 속성), 인간 진영 무시, `Spawned` | `monsterservice_spawn_sim.spec`, `monsterbody_sim.spec`(monster-server) |
| 업그레이드 효과·재생: `UpgradeChanged` 즉시 재계산·비율 유지, 다른 괴수 업그레이드 무시, 재생 틱(지연 0·지연 > 0·상한·사망 후 정지), Heartbeat 연결 1개, 정리 | `monsterservice_stats_sim.spec`(monster-server) |
| 환경: 물↔육지 전환(배율·`MonsterOffWater`·체력 비율), 드레인 = `applyDamage(Kind=Environment, 공격자 없음)`·사망 시 킬 크레딧 경로, 맵 없음 = 중립, 육지·항공형 영향 없음 | `monsterservice_env_sim.spec`(monster-server) |
| 근접: 검증 순서·카운터(접속·진영·생존·게이트·방향·쿨다운), 대상 선택(피아 `canDamage`·같은 클랜 무관·더미·괴수 제외·죽은 대상·`CleaveCap`), `applyDamage` 인자(`Kind=Melee`·`Source`·`Amount = 서버 능력치`), 괴수가 인간을 죽이면 `awardKill`, `Attacked` 인자·`MonsterAttackSeq`, **건물에 아무것도 하지 않음** | `monsterservice_attack_sim.spec`(monster-server) |
| `SpawnService` 게이트: 게이트 true 면 스폰 시작 안 함(상태 불변)·열리면 시작·`recheckSpawns` 즉시 재검사·오류는 열림·여러 게이트·해제·키 검증·게이트 없으면 기존 동작 | `spawnservice_gate_sim.spec`(monster-server) |
| 변이 시험(서버): 해금 확인 삭제, 쿨다운 검사 삭제, 환경 드레인 삭제, 업그레이드 즉시 적용 삭제, 피아 판정 삭제, 게이트 삭제, 클라이언트 쿨다운 신뢰 | `monster_server_mutation.spec`(monster-server) |
| 클라이언트: 선택 창(자동 표시·카운트다운·카드 강조·확인 → `Monster.Select`·결과 메시지·낡은 Seq 무시·`ResetOnSpawn=false`·모바일 배율), 공격(PC 마우스·모바일 버튼·채팅 중·살아 있지 않을 때·괴수 아닐 때 무시, 쿨다운 안 보냄, 카메라 줌 설정·복원, 이펙트는 `MonsterAttackSeq` 로), 전투 HUD 가 괴수에게 숨겨짐, Heartbeat 연결 수, 정리 | `client_monsterselect_sim.spec`, `client_monster_sim.spec`(monster-client) |
| 변이 시험(클라): 괴수 아닐 때 공격 허용, 채팅 중 공격 허용, 낡은 `Seq` 채택, 전투 HUD 숨김 삭제 | `monster_client_mutation.spec`(monster-client) |
| 정합(이미 통과 중·읽기 전용) | `monster_config.spec`(설계자) |

## 10. 결정·위험·미결
결정: D-103~D-117(`DECISIONS.md`). 요점: 능력치 = 표 곱셈 + 선형 업그레이드, 바다형 우월 체력은 **MaxHealth 변경 + 체력 비율 유지**, 재생 지연 없음(키만), 선택은 서버 메모리·다음 스폰부터·선택 창 PickSeconds 15초, **플레이어별 스폰 보류는 키 hold/release 가 아니라 게이트 콜백**(FactionChanged 순서 경쟁), 몸 크기는 Assets 한 곳, 공격 이펙트는 서버 확정 `MonsterAttackSeq`, 전투 HUD 는 `CombatController` 한 줄로 숨김.
위험:
- **`SpawnService` 게이트 경쟁(핵심)**: `SpawnService`(30)가 `FactionChanged` 를 먼저 받아 `tryBegin` 하므로 키 기반 `hold` 는 늦는다 → 게이트가 pull 방식으로 스스로 창을 시작. 시험이 "첫 선택에서 스폰이 시작되지 않는다"를 직접 확인한다.
- **3b 공급자 덮어쓰기**: `MapService` 가 Finish 에서 `Monster` 공급자도 등록하므로 `MapService.Ready` 뒤에 `MonsterService` 가 다시 등록해야 한다(시험이 Ready 순서를 재현). 맵 실패·미준비(`isReady() ~= true`, 플랜이 남아 있어도) 시 공급자가 nil → 임시 패드(D-025 와 같은 정책: 맵이 준비됐으면 nil 금지).
- **거대한 몸의 Humanoid 동작**(`HipHeight` 큰 값·`Massless`·`RequiresNeck=false`·수영·점프·경사)은 가짜 환경이 흉내 내지 못한다 → 사용자 직접 확인 목록. 충돌: 나무(20 높이)·도로 조각에 걸릴 수 있다 — `Body.BodyCanCollide=false` 토글(몸이 통과, 루트만 부딪힘) 제공, 근본 해결(충돌 그룹 분리)은 9·12단계. 알려진 문제로 PROGRESS 에 기록.
- **물 판정 경계 깜빡임**: 해안선에서 `Water↔Land` 가 빠르게 바뀌면 최대 체력이 오르내린다(체력 비율은 유지되어 악용 이득 없음). 드레인 누적은 육지 연속 시간 기준이라 해안을 오가면 드레인이 줄어든다(물에 들어가 우월 배율을 받는 대가). 완화 필요 시 히스테리시스 키 추가.
- **공격 조준은 클라이언트 의도**(카메라 방향): 원점·피해·쿨다운은 서버, 방향은 신뢰(총기와 같은 모델, 지연 보상 없음). 캐릭터가 바라보는 방향과 무관하게 부채꼴을 돌릴 수 있다 — 필요하면 `Melee.MaxAimOffsetDegrees` 추가.
- **밸런스는 가정 위에 있다**(명중률 0.4·거리 150·예비 탄 무시). 스펙이 값이 어긋나면 잡지만 실제 체감은 사용자가 조정. 이후 중화기·차량이 생기면 괴수가 더 쉽게 죽는다.
- **선택 창 시계**: 창이 `FactionChanged` 시점에 시작해 맵 생성 중에 만료될 수 있다(그래도 스폰 전까지 선택은 가능, 첫 스폰은 그때의 선택). **선택은 저장하지 않는다**(재접속하면 기본).
- 클라이언트 '괴수 선택' 버튼이 위쪽 가운데(진영 변경·카운트다운 아래)라 좁은 폰 화면에서 Roblox 기본 채팅 추정 영역과 겹칠 수 있다(최종 12단계).
미결(이번에 정하지 않음): 선택 영구 저장, 괴수 소리·피격 연출·사체 정리 시간, 지연 보상, 공격 애니메이션(디자인 추측 금지), 괴수 전용 포인트 HUD, 체력 막대 UI.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio Play 에서(혼자 접속): ① 괴수 진영 선택 → 선택 창 6장 카드·15초 카운트다운 → 확인하면 곧바로 스폰, 기다리면 자동 스폰되는지 ② 회색 박스 몸·이름표가 서식지별 크기로 보이고 `HipHeight` 로 땅 위에 자연스럽게 서 있는지(발이 묻히거나 뜨지 않는지), 이동·점프·카메라 줌(몸 크기에 맞는지) ③ 바다형을 골라 바다에 스폰 → 헤엄치는 속도·물 밖으로 올라오면 경고 문구·체력이 줄고 공격이 느려지는지 ④ 클릭(모바일 버튼)으로 근접 공격 → 더미/다른 플레이어가 맞고 이펙트 원판이 보이는지, 쿨다운 막대 ⑤ 상점에서 업그레이드를 사면 살아 있는 괴수에 즉시 반영(체력 상한·재생) ⑥ 나무·도로 조각에 몸이 걸리는지(`Body.BodyCanCollide` 토글) ⑦ 항공형이 지상 이동만 하는지(5b 비행 전) ⑧ 4단계 전투 HUD(조준선·탄약)가 괴수일 때 안 보이는지 ⑨ 수치(체력·재생·속도·공격력)는 임시값이므로 `Config.Monster` 를 취향대로 조정.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
`Names.luau`·`Config/*`·`Data/*`·`Assets/*` 는 공용(구현자는 자기 구역 키의 **값만** 조정, 필요한 새 키는 요청). 스텁 5개의 **시그니처·머리말은 monster-logic 이 구현하며 바꾸지 않는다**(바꿔야 하면 요청). 같은 파일을 두 패키지가 소유하지 않는다.
| 패키지 | 소유 파일 | 읽을 범위 |
|---|---|---|
| **test-support**(먼저) | `tests/support/MonsterWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(확장: `opts.monster` 최소 변경), `tests/unit/monster/{monsterworld,serviceworld_monster,clientworld_monster}.spec.luau` | 이 문서 §3.6·3.7·3.9·9.1, `tests/support/{ServiceWorld,ClientWorld,CombatWorld,MapWorld,Mutate}.luau`, `tests/unit/combat/{combatworld,serviceworld_combat,clientworld_combat}.spec.luau`(선례), `Util/{Janitor,Signal,Validate}`, `Net.luau` |
| **monster-logic** | `Logic/{MonsterStats,Habitat,MonsterMelee,MonsterSelectState,MonsterHudState}.luau`; `tests/unit/monster/{monsterstats,monsterstats_balance,habitat,monstermelee,monsterselectstate,monsterhudstate,monster_logic_mutation}.spec.luau` | 이 문서 §3.1~3.5·4·9, 각 스텁 머리말, `Config/{Monster,Weapons,Combat,Shop,Ui,Strings}.luau`, `Data/{Habitats,Unlocks/Monsters}.luau`, `Assets/Monsters.luau`, `Logic/{Catalog,Shop,CombatUiState(touchLayout·overlaps 형식),MapLoadingState(otherHudRects),DamageRules(regenStep 선례),Ballistics(감쇠 공식)}.luau`, `Util/Rng`, `tests/support/Mutate.luau`, `tests/unit/monster/monster_config.spec.luau` |
| **monster-server**(test-support·monster-logic 뒤) | `Services/MonsterService.luau`, `Services/SpawnService.luau`(**추가만** — §3.7), `src/server/Monster/MonsterBody.luau`; `tests/unit/monster/{monsterservice_select_sim,monsterservice_spawn_sim,monsterservice_stats_sim,monsterservice_env_sim,monsterservice_attack_sim,monsterbody_sim,spawnservice_gate_sim,monster_server_mutation}.spec.luau` | 이 문서 전체, `stage-1.md` §3.9, `stage-2a.md` §3.7, `stage-3b.md` §3.6~3.7, `stage-4.md` §3.7·§8, D-014·D-025·D-034·D-036·D-057·D-101, `Services/{SpawnService,FactionService,RelationService,ShopService,MapService,CombatService}.luau`(API 읽기), `Util/{Janitor,Signal,Log,Validate}`, `ModelFactory`·`Placeholder`, `Net.luau`, **monster-logic 의 실제 구현**, `tests/support/*` |
| **monster-client**(test-support·monster-logic 뒤) | `Controllers/{MonsterSelectController,MonsterController}.luau`, `Ui/{MonsterSelectView,MonsterHudView}.luau`, `Controllers/CombatController.luau`(**`readAlive` 한 곳 + `Faction` Attribute 구독만**); `tests/unit/monster/{client_monsterselect_sim,client_monster_sim,monster_client_mutation}.spec.luau` | 이 문서 §3.9·4(Ui·Strings)·6·9, `Logic/{MonsterSelectState,MonsterHudState,MonsterStats,CombatUiState}` 구현, `Config/{Monster,Ui,Strings,Platform}.luau`, `Ui/{ShopView,ClanView,FactionSelectView,CombatHudView}.luau`·`Controllers/{ShopController,DataController,CombatController,FactionSelectController}.luau`(구조·UIScale·터치 판정 D-097·`Net` 연결 시점 선례), `tests/support/ClientWorld.luau`, `tests/unit/faction/client_ui_sim.spec.luau`, `tests/unit/combat/client_combat_sim.spec.luau`(깨지 않는다) |
의존 순서: **test-support ∥ monster-logic → (monster-server ∥ monster-client)**. 통합 단계가 그 밖의 모든 파일(`docs/**`·`PROGRESS.md`·`README.md`·`tools/check/apinames_allow.txt` 정리)을 맡고 전체 게이트(`lune run scripts/check`, 약 30초~)를 통과시킨다. 각 구현자는 자기 파일에만 `stylua`/`selene` 를 돌린다. git 명령 금지.

## 13. 통합 결과 — 구현 중 계약에서 달라진 점·인수인계 (통합 단계 기록)
게이트(`lune run scripts/check fix`) 전체 통과. 아래는 계약 본문(§3)과 구현이 **다르거나 구체화된** 곳이다(코드가 정본).
- **근접 거절 사유 `SpawnHeld` 추가**: §3.6 검증 순서 2 의 `not isSpawnHeld()` 실패는 `getCounters().Rejected.SpawnHeld` 로 센다(`NotAlive` 와 분리).
- **대상 루트**: 근접 대상의 위치는 `HumanoidRootPart` 를 먼저 찾고, 없으면 `Model.PrimaryPart` 로 대체한다(회색 박스 더미는 루트 이름이 다를 수 있다).
- **스폰 높이는 점 표면 기준**: 위치 y = `(점 표면이 Sea ? plan.WaterY : plan.GroundY) + geometry.SpawnLift`. 점이 없어 `MapService.pickSpawn` 으로 대체했을 때는 그 Pose 의 `Surface` 를 쓴다.
- **`MonsterBody.geometryOf(monsterId): Geometry?` 추가**: 스폰 공급자가 캐릭터를 만들기 전에 위치를 정해야 해서, 에셋 ID 별로 임시 모델을 한 번 재 캐시한다(§3.8 `measure` 의 캐시 책임을 이 함수가 진다).
- **`MonsterBody` 는 `MonsterService` 모듈 로드 시점에 `require`**(`script.Parent.Parent:WaitForChild("Monster")`, `MapService` 의 `Map` 폴더와 같은 방식). `Init` 에서 대기하면 `profile_write_window.spec` 이 실패한다(§3.9 `Init` 대기 금지). 시험 세계는 `ServiceWorld` 가 `src/server/Monster` 를 서버 폴더 아래 `Monster` 로 마운트한다(`world.serverMonsterFolder`).
- **`Attacked`·`Spawned` 시그널 등 공개 API·리모트 이름·Attribute 이름은 계약과 같다**(클라이언트↔서버 읽기·쓰기 이름을 통합 단계가 대조했다).
- **정적 점검 허용 목록**: `LookVector`(CFrame 속성)·`GetInstanceAddedSignal`·`GetInstanceRemovedSignal`(CollectionService) 추가. `GetBoundingBox` 는 `roblox.yml` 에 이미 있어 허용 목록에서 뺐다.
- **알려진 시험 한계**: 가짜 Instance 에 `AncestryChanged` 가 없어, 진짜 `SpawnService` + 진짜 `MonsterBody` 모델로 끝까지 스폰하는 통합 시험은 없다(`spawnservice_gate_sim` 은 공급자 호출 횟수·`LoadCharacterAsync` 로 확인). 필요하면 가짜 Instance 에 이벤트를 추가한다.
- **사용자 직접 확인**은 §11 의 항목을 `PROGRESS.md` 에 옮겼고, 클라이언트 쪽 Studio 확인 항목(선택 창 레이아웃, 카메라 줌, 모바일 공격 버튼 배치·연사, 이펙트 원판)을 더했다.

## 결과

게이트(`lune run scripts/check fix`) 전체 통과: StyLua·Selene·테스트·requires·apinames·rojo build. **테스트 4065개 통과, 스펙 150개**(4단계 3455 → 3b 이후 러너 시험 포함 3485 대비 이번 단계 +580개). 이번 단계의 스펙은 `tests/unit/monster/` 22개 파일이다. 결정은 D-103~D-118(+ D-119 보류 기록).

### 실제 구현된 공개 API 요약
- **순수 로직(`src/shared/Logic/`)**: `MonsterStats.compute`(계열×Tier×서식지×환경×업그레이드 능력치 + 몸 기하·카메라), `Habitat`(환경 판정·`environmentMultiplier`·드레인·`regenStep`·`rescaleHealth`), `MonsterMelee`(방향 정규화·수평 투영·부채꼴 대상 선택·쿨다운), `MonsterSelectState`(`decide` 검사 순서 `Invalid → WrongFaction → NotFound → NotUnlocked → Same → Ok`·선택 창 대기), `MonsterHudState`(전투 HUD 숨김·공격 가능·경고 알약·공격 버튼 배치).
- **서버**: `MonsterService`(Priority 70) — `Selected`·`Spawned`·`Attacked` 시그널, `getMonsterId`·`getStats`·`getSelection`·`setSelection`·`isMonster`·`getCounters`; 스폰 공급자(`Monster`)·캐릭터 공급자·`MapService.Ready` 때 재등록; 선택 창 게이트(`MonsterPick`). `SpawnService` 에 `registerSpawnGate`·`recheckSpawns` 추가(게이트가 없으면 이전 동작 그대로). `MonsterBody.create/measure/geometryOf`(회색 박스 + 이름표, `HipHeight`·`Massless`).
- **클라이언트**: `MonsterSelectController`/`MonsterSelectView`(선택 창 카드 6장·카운트다운·'괴수 선택' 버튼), `MonsterController`/`MonsterHudView`(PC 마우스 왼쪽·모바일 공격 버튼, 쿨다운 막대, 물 밖 경고 알약, 이펙트 원판), `CombatController` 는 괴수일 때 전투 HUD 숨김 한 곳만 변경.
- **리모트·Attribute**: 계약(§6·§8)과 같다. 5b 가 쓸 `Attr.DetectionRange`·`Tag.Monster` 는 이미 노출된다.
- **시험 지원**: `tests/support/MonsterWorld.luau`(+ `ServiceWorld`·`ClientWorld` 의 `opts.monster`).

### 알려진 한계
- 연결부(`MonsterService`·`MonsterBody`·`SpawnService` 게이트·선택 창·공격 HUD·카메라)는 가짜 Roblox 환경에서만 시험했다. 거대한 몸의 Humanoid 동작(`HipHeight`·`Massless`·수영·점프·경사)·나무/도로 조각 충돌·카메라 줌은 Studio 육안 확인이 필요하다(충돌 그룹 분리는 9·12단계).
- 진짜 `SpawnService` + 진짜 `MonsterBody` 로 끝까지 스폰하는 통합 시험은 없다(가짜 Instance 에 `AncestryChanged` 없음).
- 해안선에서 `Water↔Land` 가 빠르게 바뀌면 최대 체력이 오르내린다(체력 비율 유지, 이득 없음). 공격 조준 방향은 클라이언트 카메라를 신뢰한다. 선택은 서버 메모리에만 있다(재접속하면 기본). '괴수 선택' 버튼은 좁은 폰 화면에서 기본 채팅 영역과 겹칠 수 있다(12단계).
- **[리뷰 보류]** `tests/unit/monster/monsterstats.spec.luau` 의 일부 리터럴(60000·84000·39000 등 스캐폴딩 비교표 값 고정 83~89줄은 의도적, 85·106·114·177·205줄은 Config 에서 계산하도록 고쳐야 함)이 남아 있다. 변이 스펙 담당의 소유 범위 밖이라 건드리지 않았고, 값이 바뀌면 이 스펙이 어긋남을 알려 준다(D-119).

### 다음 단계(5b)에 주는 인수인계
- 감지 공유: `Attr.DetectionRange`(Character, 서식지·업그레이드 반영·업그레이드 즉시 갱신)를 읽어 범위 안의 인간 캐릭터에 **괴수 화면에만** 빨간 `Highlight`(3초 유지, 벽 너머 토글, 차량 전체, 반사판 거리 배율, 동시 31개 한도 근접 우선)를 건다. 적 판정은 `RelationService.isEnemy`, 대상 표시는 `Tag.Monster`·`MonsterService.isMonster` 로.
- 항공형: `Data/Habitats.Info.Air.CanFly`·`Config.Monster.Flight` 에 값을 채우고 `MonsterService` 의 `applyStats`·`BodyState` 에 비행 상태를 추가한다. 5a 의 항공형은 육지에서 지상 이동만 한다. 환경 상태에 `Air` 가 필요하면 `Habitat.environment` 를 확장한다. 모바일 비행·착륙 조작은 `MonsterHudState`·`MonsterHudView` 에 버튼을 더한다.
- 건물 파괴(9단계)는 `MonsterService.Attacked`(부채꼴 정보 포함)와 `Tag.MonsterBody` 에 붙는다. 괴수 피해는 `CombatService.applyDamage` 로만.
