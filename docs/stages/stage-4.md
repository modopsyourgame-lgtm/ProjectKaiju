# 4단계 설계 계약 — 기본 전투: 총기 데이터·서버 히트스캔·데미지·킬 크레딧·포인트 연결·로드아웃·PC/모바일 조작 HUD

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-082~D-095**, 그리고 D-008·D-014·D-016·D-020·D-028·D-034·D-036·D-049), 이전 계약 `stage-1.md`(§3.9 스폰·§8), `stage-2a.md`(§3.6 포인트·§3.7 상점·§8), `stage-2b.md`(§3.7·§8), `stage-3b.md`(§3.7·§8).
구현자는 자기 소유 파일(§12)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/{Combat,Weapons}.luau`(값 포함) + `Config/{Debug,Ui,Strings,Net,Shop}.luau` 추가 키, `Data/Weapons.luau`, `Data/Unlocks/Civilian.luau`(무기 4종), `Assets/Combat.luau`, `Names.luau` 추가분, `Logic/{WeaponRules,Ballistics,DamageRules,Loadout,CombatUiState}.luau`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다), `src/starter/CharacterScripts/Health.server.luau` + `default.project.json` 매핑, `tools/check/apinames_allow.txt`(5개 등재), `tests/unit/combat/combat_config.spec.luau`(통과 중), 1~3b 시험의 상품 수 갱신(20 → 24, 민간인 7 → 11). 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- "서버 권한: 데미지, 포인트, 해금, 구매, 건설, 소환, 개조는 서버에서만 확정한다. 클라이언트 요청은 전부 서버에서 검증한다."(공통)
- "피아 판정: 괴수↔인간 적, 괴수↔괴수 항상 데미지 없음, 인간↔인간(군인끼리, 민간인끼리, 군인↔민간인 모두) 공격 가능. 단 같은 클랜이면 데미지 없음." / "같은 클랜끼리는 데미지가 없다."
- "괴수: 인간을 처치하면 포인트를 얻는다. 군대와 민간인: 적에게 준 데미지에 비례해 포인트를 얻는다."
- "군대 기본 지급: 소총 + 무전기(무전은 11단계)." / "민간인: 무기는 권총~소총 등 총기류까지만 있다. 무기, 민간 차량, 개조 부품은 맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라지고, 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다."
- "건물 파괴: … 소총은 파괴하지 못한다(중화기만 — 9단계)."
- "괴수는 체력이 매우 높고 재생도 있어서 인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는 수준이 목표다."(괴수 능력치는 5단계)
- "PC와 모바일을 모두 지원한다. 모바일 터치 조작(이동, 조준·사격 …)을 PC 조작과 함께 만든다."
### 하는 것
무기 데이터·Config / 서버 `WeaponService`(로드아웃·탄약·장착·무기 외형·상태 스냅샷) / 서버 `CombatService`(발사 검증·서버 레이캐스트·`applyDamage` 단일 경로·킬 크레딧·포인트 연결·인간 자동 회복·Fx) / Studio 더미 표적 / 클라이언트 입력·HUD·히트 마커·사격 이펙트(PC·모바일).
### 하지 않는 것(훅·계약만)
괴수 능력치·근접(5), 차량·함선 무기(6·7), 기지 방공 포탑(8), 건물 파괴(9 — 탄이 건물에 맞으면 막히기만 하고 `BulletBlocked` 시그널 + `DamageKind` 훅), 파밍 지점·집 상호작용(10 — `giveWeapon(…,"Farmed")` API 만), 무전(11), 모바일 최종 점검(12), 소리, 지연 보상(D-082 알려진 한계).

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Config/{Combat,Weapons}`, `Config/{Debug,Ui,Strings,Net,Shop}` 추가 키, `Data/Weapons`, `Data/Unlocks/Civilian`, `Assets/Combat`, `Names`, `starter/CharacterScripts/Health.server`, 스텁 5개 | 순수/프로젝트 | 수치·이름·데이터·외형·스텁 | 설계자(완료) |
| `tests/support/{CombatWorld(새),ServiceWorld,ClientWorld}.luau` | 시험 지원 | 가짜 Raycast·캐릭터·Humanoid·가짜 서비스·입력·카메라 | test-support |
| `Logic/WeaponRules` | 순수 | 슬롯 상태 기계(발사 간격·탄창·재장전·장착) | combat-logic |
| `Logic/Ballistics` | 순수 | 방향 검증·퍼짐 표본·총구·감쇠·부위 배율·펠릿 | combat-logic |
| `Logic/DamageRules` | 순수 | 적용 판정·배율·유효 데미지·킬 크레딧 창·인간 회복 | combat-logic |
| `Logic/Loadout` | 순수 | 진영별 지급·해금·출처별 제거·슬롯 상한·장착 | combat-logic |
| `Logic/CombatUiState` | 순수 | HUD 문구·버튼 활성화·히트 마커 수명·터치 배치·겹침 계산 | combat-logic |
| `Services/WeaponService` (55) | Roblox(서버) | 로드아웃 소유·탄약 확정·장착/재장전 리모트·무기 외형·스냅샷 | combat-server |
| `Services/CombatService` (60) | Roblox(서버) | 발사 처리·`applyDamage`·킬 크레딧·포인트·회복·Fx·카운터 | combat-server |
| `Services/CombatDummyService` (65) | Roblox(서버) | Studio 더미 표적 | combat-server |
| `Controllers/CombatController` (62) | Roblox(클라) | 입력·조준·예측·리모트·HUD 갱신 | combat-client |
| `Ui/CombatHudView`, `Ui/CombatFx` | Roblox(클라) | HUD 그리기(조준선·탄약·슬롯·터치 버튼·마커) / 총구 섬광·탄도 선 | combat-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변(CreditBook·Loadout.State 처럼 호출자 소유 상태는 제자리 변경을 머리말이 밝힌다)·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`.

### 3.1 `Logic/WeaponRules` · 3.2 `Logic/Ballistics` · 3.3 `Logic/DamageRules` · 3.4 `Logic/Loadout` · 3.5 `Logic/CombatUiState`
**규칙은 스텁 머리말이 계약이다**(검사 순서·코드 값·좌표 규약·펠릿 난수 호출 순서·회복 공식·슬롯 정렬/장착 보정). 요점만 옮긴다.
- 발사 검사 순서: 재장전 완료 반영 → `Reloading` → `NotReady` → `NoAmmo` → `TooSoon`(간격 × (1 − 허용 오차)) → `Ok`. 재장전은 전량·무기 교체 시 취소.
- 탄도: 서버 원점 = 눈 + `MuzzleOffset`{오른쪽, 위, 앞}을 조준 방향 기준으로. 퍼짐 = min(`MaxSpread`, `Spread` + 이동 + 연사 누적). 원뿔 균등 표본, 펠릿마다 `rand()` 를 u1, u2 순서로. 피해 = `Damage` × 감쇠(선형) × 부위.
- 데미지: `decide`(종류→생존→자해→공격자 없음→더미→피아) / `finalAmount`(= 정리한 양 × 진영 상대 배율) / `effective`(= 적용 전후 체력 차) / 킬 크레딧 `creditRecord·Resolve·Clear·Prune` / `regenStep`.
- 로드아웃: 스폰마다 `rebuild`(Default + Unlocked, `Sort` 순, `MaxSlots`), `give`·`removeBySource`·`equip` 은 제자리 변경, 장착 인덱스는 같은 무기를 계속 가리키게 보정.
- 출처 우선순위: 이미 `Farmed` 로 들고 있는 무기를 `Unlocked`/`Default` 로 다시 `give` 하면 `Duplicate` 가 아니라 출처만 올려 `Ok`(슬롯·탄약·장착 유지) — 그래야 `clearFarmed` 가 포인트로 해금한 무기를 지우지 않는다. 반대(해금 → 파밍)·같은 출처 중복은 변경 없이 `Duplicate`.
- HUD: `compute`(탄약 문구·경고·재장전 진행·슬롯 행·마커·조준선 벌어짐·버튼 활성화), `displayMag`(서버 탄창 − 미확인 발사), `nextSlot`, `touchLayout`·`hudLayout`·`reservedRects`·`overlaps`.

### 3.6 `WeaponService` (서버, Priority 55)
```lua
WeaponService.LoadoutChanged: Signal   -- :Connect(function(player: Player, reason: string) end)   reason ∈ "Spawn" | "Give" | "Remove" | "Equip" | "Cleared"
WeaponService.getLoadout(player: Player): LoadoutView?                     -- { Equipped: number?, Slots: { { WeaponId, Source, Mag, Reserve, ReloadEndsAt: number? } } } 읽기 전용 복사. 살아 있지 않으면 nil
WeaponService.getEquippedWeaponId(player: Player): string?
WeaponService.giveWeapon(player: Player, weaponId: any, source: any): (boolean, string)   -- 10단계(Farmed)·내부(Unlocked). 코드 = Loadout.Code 또는 "NotAlive" | "Invalid"(인자 형식)
WeaponService.clearFarmed(player: Player): number                          -- Farmed 출처 제거(지운 수). 장착 무기가 지워지면 모델도 갱신
WeaponService.noteFireSeq(player: Player, seq: number): boolean           -- 발사 번호 단조 확인(seq > 마지막이고 차이 <= MaxFireSeqGap) 성공이면 마지막 = seq. CombatService 전용
WeaponService.tryConsumeShot(player: Player, slot: number, now: number): (string, ShotInfo?)   -- CombatService 전용: 보유·장착·WeaponRules.tryFire. Ok 이면 탄 소모·LastFireAt 확정
--   ShotInfo = { WeaponId: string, Cfg: WeaponCfg, Bloom: number }   Bloom = 이 발사 직전의 현재 연사 퍼짐(도). 탄이 0 이 되고 AutoReloadWhenEmpty 면 곧바로 재장전 시작
WeaponService.getSnapshot(player: Player): Snapshot?                      -- 리모트로 보내는 것과 같은 값(§6)
```
- **상태**: 플레이어마다 `record = { State: Loadout.State, LastFireSeq, SnapshotSeq, Dirty, LastSentAt, Held(모델), Janitor }`. 살아 있지 않으면(죽음·대기) 빈 상태.
- `CharacterSpawned(player, character, faction)` → `Loadout.rebuild(Config.Combat, Data.Weapons, faction, isUnlocked, makeSlot)`(`isUnlocked = ShopService.isUnlocked`, `makeSlot = WeaponRules.newSlot(Config.Weapons[id], id, now)`) → 첫 슬롯 장착 처리(`onEquip` + 무기 외형) → `Attr.EquippedWeapon` → `LoadoutChanged("Spawn")`. 스폰 시각 이전의 이전 캐릭터 상태는 버린다(스폰 번호/Gen 이 어긋난 낡은 호출 무시).
- `CharacterDied` → 모든 소지품·모델 제거(Farmed 포함, 사양: 잃으면 사라짐), `LastFireSeq` 는 유지(리스폰 뒤에도 단조). `FactionChanged`(Switch/Left) → 같은 정리. `PlayerRemoving` → record 삭제·Janitor.
- 구매 즉시 지급: `ShopService.UnlockChanged(player, itemId)` — `Config.Combat.Loadout.GiveOnUnlock` 이고 살아 있고 `Data/Weapons` 의 `ItemId` 이며 `Info.Faction == 현재 진영`이면 `give(…, "Unlocked")`. `DataService.ProfileLoaded(player)` — 이미 살아 있으면 해금 무기를 `Duplicate` 아닌 것만 보충(`Farmed` 로 이미 들고 있던 같은 무기는 출처가 `Unlocked` 로 올라간다).
- **무기 외형(서버 생성·모든 클라이언트에 복제, 스트리밍 Atomic 아님)**: 장착 무기가 바뀔 때마다 이전 `HeldWeapon` 모델을 `Destroy`, `ModelFactory.create(Data.Weapons.Info[id].AssetId)`(회색 박스, 이름표 없음 — 실제 모델이 있으면 그것) → 이름 `"HeldWeapon"`, 모든 `BasePart` 를 `Anchored=false, CanCollide=false, CanQuery=false, CanTouch=false, Massless=true` → 붙일 파트 = R15 `RightHand` / R6 `Right Arm` / 없으면 `HumanoidRootPart`(`Config.Combat.HeldOffset` R15/R6/Root) → `model:PivotTo(붙일 파트.CFrame * CFrame.new(오프셋))` → `WeldConstraint`(Part0 = 붙일 파트, Part1 = 모델 `PrimaryPart`) → `model.Parent = character`(**Parent 는 마지막**). 캐릭터가 `Humanoid` 를 못 찾으면 붙이지 않고 `Log.warn`. Character Attribute `Names.Attr.EquippedWeapon` = 무기 ID(없으면 nil). `CanQuery=false` 라서 다른 사람의 총이 탄을 막지 않는다.
- **Heartbeat 한 곳**(`WeaponTickInterval`): 재장전 중인 장착 슬롯의 완료 반영(`WeaponRules.update`) → dirty. `StateSendInterval` 이상 지났고 dirty 인 플레이어에게 스냅샷 전송(`Net.fireClient(CombatState)`, `SnapshotSeq += 1`). 모든 요청 처리 시작에서도 `update` 를 먼저 적용(지연 없이 정확).
- 리모트: `Combat.Equip`·`Combat.Reload`·`Combat.GetState` 핸들러(§6). `Equip` = 살아 있음 + `Loadout.equip` + 이전 슬롯 `cancelReload` + 새 슬롯 `onEquip`(바뀐 경우만) + 외형 교체. `Reload` = 장착 슬롯 번호와 같을 때만 `WeaponRules.startReload`.
- 정리: 모든 연결 Janitor, `Destroying` 처리, 플레이어 이탈·사망·진영 전환 시 모델·record 정리(메모리 누수 없음).

### 3.7 `CombatService` (서버, Priority 60)
```lua
CombatService.Damaged: Signal       -- :Connect(function(attacker: Player?, victim: Player | Model, amount: number, effective: number, kind: string, info: DamageInfo) end)
                                    --   amount = 배율 적용 후 최종 피해량, effective = 실제로 깎인 체력(0 이면 발화하지 않는다). DamageInfo = { Source: string?, HitPos: Vector3?, Headshot: boolean }
CombatService.Killed: Signal        -- :Connect(function(killer: Player?, victim: Player | Model, kind: string) end)       killer 는 킬 크레딧 창 안의 마지막 가해자(없으면 nil)
CombatService.BulletBlocked: Signal -- :Connect(function(attacker: Player, hit: Instance, position: Vector3, normal: Vector3, weaponId: string) end)   Bullet 이 데미지 없이 막힌 곳(건물·지형·그 밖). 9단계 훅
CombatService.applyDamage(req: DamageRequest): DamageResult    -- 5·6·7·8·9단계 공용 데미지 창구. yield 없음
--   DamageRequest = { Attacker: Player?, AttackerFaction: string?, Victim: Player | Model, Amount: number, Kind: string, HitPos: Vector3?, Source: string?, Headshot: boolean? }
--   DamageResult  = { Applied: boolean, Code: string, Effective: number, Killed: boolean }   Code = DamageRules.Code 값 | "Invalid"(req 형식) | "NoHumanoid"
CombatService.isDummy(model: Instance): boolean               -- Tag.CombatDummy 이고 Humanoid 를 가진 Model
CombatService.getStats(): { Shots: number, Hits: number, Kills: number, Rejected: { [string]: number } }   -- 거절 사유별 카운터(악용 징후, 13단계 입력)
```
- **발사 처리 `onFire(player, slot, direction, clientTime, seq)`**(`Net.onServerEvent(CombatFire, handler, validate)` — validate 는 `Validate.integer(slot,1,MaxSlots)`, `Validate.vector3`, `Validate.finite(clientTime)`, `Validate.integer(seq,1)`; 한 동기 구간, 순서가 계약):
  1. 접속 중(`player.Parent == Players`)·record 있음. 아니면 무시.
  2. `WeaponService.noteFireSeq` 실패 → 거절 `BadSeq`(seq 소비 안 됨). 이후 단계의 거절도 seq 는 소비된 상태.
  3. 진영 있음, `SpawnService.getPhase == "Alive"`, `not isSpawnHeld()`, 캐릭터·Humanoid 체력 > 0·루트 있음 → 아니면 `NotAlive`.
  4. `|clientTime − now| <= MaxClientTimeSkew` 아니면 `BadTime`. `Ballistics.validDirection(dir, DirectionLengthTolerance)` 아니면 `BadDirection`.
  5. `WeaponService.tryConsumeShot(player, slot, now)` 코드 ≠ Ok → 거절(코드 그대로 카운트).
  6. 원점 = `Ballistics.muzzleOrigin(눈 위치, dir, Cfg.MuzzleOffset)`(단, 눈→총구 선분을 사격자 캐릭터 제외로 한 번 먼저 쏴서 막히면 원점 = 눈 — 얇은 벽 너머 사격 차단, Raycast +1), 눈 위치 = Head 위치(없으면 루트 + `EyeHeightFallback`) — **클라이언트 원점은 받지도 쓰지도 않는다**. 이동 중 = 루트 `AssemblyLinearVelocity` 수평 속도 > `MovingSpeedThreshold`. 퍼짐 = `Ballistics.currentSpread(Cfg, Bloom, moving)`. 펠릿 방향 = `Ballistics.pelletDirections(dir, 퍼짐, Cfg.Pellets, rand)` (`rand` = 서비스가 가진 `Random.new()` 의 `NextNumber`).
  7. 펠릿마다 `workspace:Raycast(origin, 방향 × 사거리, params)` 1회(`params`: `FilterType = Exclude`, `FilterDescendantsInstances = { 사격자 캐릭터 }`, `IgnoreWater = Config.Combat.IgnoreWater`; 사거리 = `Ballistics.effectiveRange`). 맞은 `Instance` 에서 부모 사슬을 올라가 `Humanoid` 가진 Model 을 찾는다(없으면 세계 파트). **세계 파트·건물·지형이면 거기서 끝**(`BulletBlocked` 발화, 데미지 없음). 캐릭터이면: 피해자 판정(플레이어 `GetPlayerFromCharacter` / `isDummy` / 그 밖은 세계로 취급)에서 **`RelationService.canDamage(player, victim)` 가 false 이거나 죽은 대상이면 그 캐릭터를 필터에 추가해 남은 사거리로 다시 쏜다**(발사당 최대 `MaxPassThrough` 회, 초과하면 거기서 끝). 맞으면 `pelletDamage(Cfg, Combat, Result.Distance, Result.Instance.Name)` 를 피해자별로 합산하고 머리 여부를 기록.
  8. 피해자마다 `applyDamage({ Attacker = player, Victim, Amount = 합계, Kind = "Bullet", HitPos, Source = weaponId, Headshot })`. 결과가 `Applied` 이고 `Effective > 0` 이면 사격자에게 `Combat.Hit`(`{ Seq, Effective, Killed, Head }`).
  9. `Combat.Fx` 를 사격자 루트에서 `Fx.Radius` 안의 **사격자 외** 플레이어에게만(`{ Shooter = UserId, Weapon = id, Origin, Ends = { Vector3… <= MaxEnds } }`, `Ends` 는 펠릿 끝점: 맞은 곳 또는 사거리 끝). `Stats.Shots += 1`.
- **`applyDamage(req)` 순서**(동기, 계약): ① 형식 검증(Victim 이 `Player` 또는 `Humanoid` 가진 `Model`, `Kind` 가 `Names.DamageKind`, `Amount` 숫자) 아니면 `Invalid`. ② 피해자 Humanoid 와 플레이어 여부·더미 여부·진영(`FactionService.getFaction`) 조회(**Victim 이 `Model` 이면 `Players:GetPlayerFromCharacter` 로 플레이어를 먼저 찾아 있으면 `Player` 와 같은 길을 탄다** — 클랜·자해·포인트·회복 지연·`Damaged`/`Killed` 의 victim 이 `Player`). ③ `DamageRules.decide` — `RelationAllows`: 공격자·피해자가 둘 다 플레이어면 `RelationService.canDamage`, 공격자가 플레이어가 아니고 `AttackerFaction` 만 있으면 `canDamageFaction(AttackerFaction, 피해자 진영, false)`(피해자가 비플레이어 더미면 해당 없음). 불허면 `Applied=false` + 코드. ④ `amount = DamageRules.finalAmount(…)`, 0 이면 `NoEffect`. ⑤ `before = Humanoid.Health` → `Humanoid:TakeDamage(amount)` → `effective = DamageRules.effective(before, Humanoid.Health)`. ⑥ `effective > 0` 이면 피해자 회복 상태 `regenNoteHit`, 공격자가 플레이어이고 자기 자신이 아니면 `creditRecord`, `Damaged` 발화, 포인트(공격자·피해자 모두 플레이어이고 다름이며 `shouldAwardPoints(RelationService.isEnemy(a, v), Config.Points.NonEnemyMultiplier)` 일 때 `PointsService.awardDamage(attacker, victim, effective)`). ⑦ `Humanoid.Health <= 0` 이고 아직 처리 안 한 Humanoid 이면 `resolveDeath`: `creditResolve` 로 킬러 결정 → `Killed(killer, victim, kind)` → 킬러·피해자 모두 플레이어이고 다름이며 `shouldAwardPoints` 면 `PointsService.awardKill(killer, victim)` → 기록 정리. 반환 `Killed`. **`PointsService` 가 아직 로드되지 않았거나(`ctx.Services` 에 없음) 오류가 나도 데미지 처리는 계속한다**(`pcall` + `Log.warn`).
- **`Humanoid.Died` 처리**: `CharacterSpawned` 마다 `Died` 를 연결해 `task.defer(resolveDeath, …)` — `applyDamage` 를 거치지 않은 사망(낙하·환경)도 킬 크레딧 창 안의 가해자에게 귀속(kind 가 기록에 없으면 `"Environment"`). 같은 Humanoid 는 한 번만 처리(약한 키 표).
- **자동 회복(인간만)**: `CharacterSpawned`(Military/Civilian, `Config.Combat.RegenFactions`)에서 `MaxHealth = Health = HumanMaxHealth`, 캐릭터의 `Health` Script 가 있으면 `Destroy`(방어, §7), `DamageRules.newRegenState`. Heartbeat 한 곳(`RegenTickInterval`)에서 살아 있는 인간마다 `regenStep` → 회복량 > 0 이면 `Humanoid.Health = math.min(MaxHealth, Health + 회복량)`. `creditPrune`(창을 넘긴 기록 정리). 죽음·이탈에서 상태 삭제.
- **정리**: 연결은 전부 Janitor(캐릭터 Janitor + 서비스 Janitor), `PlayerRemoving` 에서 record·크레딧(피해자 키)·카운터 삭제. 킬러가 나간 뒤의 킬은 귀속하지 않는다(`GetPlayerByUserId` nil).
- 오류 로그: 거절은 `(플레이어, 사유)`별로 `SuspicionLogInterval` 마다 한 줄 `Log.warn("Combat", …)`, 카운터는 항상 센다.

### 3.8 `CombatDummyService` (서버, Priority 65)
`Config.Debug.CombatDummies.Enabled` 이고 (`not StudioOnly` 또는 `RunService:IsStudio()`)일 때만 동작(아니면 `Init`·`Start` 가 아무것도 하지 않는다). `Start`(대기 가능): `MapService.isReady()` 가 될 때까지 `MapService.Ready` 를 `MapWaitTimeout` 초 기다린 뒤 위치를 정한다 — 성공이면 `MapService.getPlan().Spawn.Military`(기지별 첫 점부터 `PerMilitaryBase` 개씩)·`.Civilian`(앞에서부터 총 `PerCivilianSpawns` 개) 점의 `Yaw` 방향 앞 `DistanceFromSpawn` 에 `FanDegrees` 부채꼴로, y = `MapService.getGroundY()` + `HeightOffset`. 맵이 없거나 실패면 `Config.Spawn.Pads` 근처. `Workspace/<Folder.CombatDummies>` 폴더 아래 `ModelFactory.create("Combat_Dummy")` → 모든 `BasePart.Anchored = true` → `Humanoid`(`MaxHealth = Health = Config.Debug.CombatDummies.Health`) 추가 → `CollectionService:AddTag(model, Names.Tag.CombatDummy)` → `Parent` 마지막. 죽으면(`Died`) `RespawnSeconds` 뒤 `Destroy` 하고 같은 CFrame 에 새로 만든다(`task.delay`, 서비스 Janitor 로 취소 가능). 더미는 포인트를 주지 않고 모든 진영의 적이다(`applyDamage` 의 더미 경로).

### 3.9 클라이언트: `CombatController`(62) + `Ui/CombatHudView` + `Ui/CombatFx`
- `CombatHudView.new({ Parent, Config }) → View`: `ScreenGui "Combat"`(`ResetOnSpawn=false`, `DisplayOrder=Config.Ui.Combat.DisplayOrder`, `ScreenInsets=None` — 조준선이 화면 정중앙(조준 레이가 지나는 점)이어야 해서 안전 영역으로 줄이지 않는다, `UIScale` = `Config.Platform`), 조준선·히트 마커·탄약 패널·슬롯 바·재장전 막대·(모바일이면) 발사/재장전/교체 버튼. `View:Render(vm)`(`CombatUiState.compute` 결과), `View:SetLayout(screen, isTouch)`(화면 크기 변경. **`screen` 은 실제 화면 크기(px)이고 View 가 `Config.Platform` 배율로 나눠 "UIScale 적용 전 px" 로 `CombatUiState.hudLayout/touchLayout` 에 넣는다.** 슬롯 칸 수가 바뀌면 `hudLayout` 을 다시 계산한다), 버튼 신호 `View.FirePressed/FireReleased/ReloadPressed/SwitchPressed/SlotPressed(index)`(`Util/Signal`), `View:Destroy()`. 버튼 크기·위치는 `CombatUiState.touchLayout/hudLayout`(모바일이면 View 가 `MapLoadingState.otherHudRects` 로 구한 다른 단계 HUD 자리 — 포인트·상점·클랜 열기 버튼·진영 변경·카운트다운 — 를 `avoid` 인자로 넘겨, 터치 버튼·탄약 패널·슬롯 바가 그 자리와 이동 스틱·점프를 되도록 가리지 않게 빈 자리를 찾는다), 터치 버튼은 `Active=true`(눌린 채 유지 = 연사), 그 밖 HUD 는 입력을 막지 않는다.
- `CombatFx.new({ Config }) → Fx`: `Fx:Tracer(from: Vector3, to: Vector3)`·`Fx:Flash(position: Vector3)`·`Fx:Destroy()`. 짧게 사는 밝은 단순 파트(`Anchored, CanCollide=false, CanQuery=false, CanTouch=false`, 폴더 `Workspace/<Folder.CombatFx>`), 수명 `TracerLifetime`·`FlashLifetime`, 동시 `MaxLiveParts`(넘으면 가장 오래된 것 재사용), 정리 `task.delay`/Heartbeat 한 곳, 파괴 시 전부 제거.
- `CombatController`: `Init` 에서 View·Fx 생성(`PlayerGui` 가 이미 있으면; 없으면 `Start` 에서 `WaitForChildTimeout` 대기)과 입력 연결. **`Net.onClientEvent` 로 `CombatState`·`CombatHit`·`CombatFx` 를 연결하는 것은 `Start` 맨 앞**(클라이언트의 `Net.*` 는 리모트가 나타날 때까지 대기하므로 Init 금지 — `profile_write_window.spec` 이 잡는다). `Start` 에서 `Net.invokeServer(CombatGetState)` 를 응답이 올 때까지 `StateRetrySeconds` 간격으로 재시도.
  - **살아 있음** = Player Attribute `SpawnPhase == "Alive"`(1단계). 아니면 입력·HUD 를 막는다(`Visible=false`).
  - **조준**: 화면 가운데(뷰포트 중심)의 `Camera:ViewportPointToRay` → 로컬 `RaycastParams`(자기 캐릭터 제외, `IgnoreWater = Config.Combat.IgnoreWater`)로 `Client.AimMaxDistance` 안에서 목표 지점을 찾고(없으면 그 거리의 점), 총구 추정(로컬 Head + `Ballistics.muzzleOrigin(…, MuzzleOffset)`)에서 목표로 가는 **단위 방향**을 만든다. 서버는 이 방향만 쓴다.
  - **PC**: 마우스 왼쪽 누름(`gameProcessed` 가 아니고 `GetFocusedTextBox() == nil`)으로 `firing = true`, 뗌으로 false. `Auto` 무기는 누르고 있는 동안 Heartbeat 에서 `WeaponRules.tryFire`(허용 오차 0, 서버 시각)가 `Ok` 일 때마다 발사, `Semi` 는 누를 때 한 번. `R` 재장전, 숫자 키 1~`MaxSlots` 슬롯, 휠 `Client.WheelStep` 칸. **모바일**: View 버튼 신호로 같은 동작(발사 버튼 누르고 있기 = 연사, 교체 = `CombatUiState.nextSlot`). 카메라는 Roblox 기본 터치 카메라. **터치 UI 판정**(컨트롤러 `isMobile`·View `computeScale` 공통): `TouchEnabled and not (KeyboardEnabled and MouseEnabled)` — 키보드만 붙은 태블릿은 마우스가 없어 탭으로만 쏠 수 있으므로 터치 버튼을 유지하고, 터치 노트북처럼 키보드·마우스가 다 있으면 PC 조작. (1단계 화면들의 `not KeyboardEnabled` 판정은 12단계 모바일 점검에서 맞춘다.)
  - **발사 1회** = `seq += 1` → 로컬 예측(`tryFire` 결과를 로컬 슬롯에 반영, 미확인 발사 수 += 1) → `Net.fireServer(CombatFire, slot, dir, workspace:GetServerTimeNow(), seq)` → 로컬 Fx(총구 섬광 + 탄도 선, 시각 반동 `RecoilEnabled` 일 때 카메라에 `BindToRenderStep` 로 덧씌우고 `RecoilRecoverPerSecond` 로 회복). 탄이 0 이고 예비 탄이 있으면 서버가 자동 재장전을 시작한다(클라이언트도 `startReload` 를 예측).
  - **스냅샷 수신**: 새 스냅샷(`Seq` 가 더 크면)을 서버 값으로 채택하고 `PendingShots = max(0, 보낸 seq − LastFireSeq)`. 슬롯·탄창 표시는 `CombatUiState.compute`. 재장전 진행·히트 마커 수명은 Heartbeat 에서만 갱신(변경이 없으면 렌더 생략). `CombatHit` → 마커(`Hit`/`Head`/`Kill`) 시작. `CombatFx`(타인) → `Fx:Flash(Origin)` + `Fx:Tracer(Origin, End)`.
  - 모든 연결은 `Janitor`. 서버가 응답하지 않아도(리모트 제한) 멈추지 않는다.

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Combat` 검증 | `FireIntervalTolerance DirectionLengthTolerance MaxClientTimeSkew MaxRange IgnoreWater MaxPassThrough MovingSpeedThreshold MaxMuzzleForward EyeHeightFallback SuspicionLogInterval MaxFireSeqGap` | combat-server |
| `Combat` 데미지 | `MaxDamagePerRequest DefaultPartGroup PartMultiplier PartGroups VersusMultiplier DummyMultiplier SelfDamageKinds AllowNoAttacker` | combat-logic(읽음)·server |
| `Combat` 킬·체력 | `KillCreditWindow MeaningfulDamageMin HumanMaxHealth RegenDelay RegenPerSecond RegenTickInterval RegenFactions` | combat-server |
| `Combat` 로드아웃·무기 외형 | `MaxSlots Loadout{Defaults AutoEquipOnSpawn AutoReloadWhenEmpty GiveOnUnlock} WeaponTickInterval StateSendInterval HeldOffset{R15 R6 Root}` | combat-server |
| `Combat` 이펙트·클라 | `Fx{Radius MaxEnds TracerLifetime TracerWidth TracerColor FlashLifetime FlashSize FlashColor MaxLiveParts} Client{AimMaxDistance RecoilEnabled WheelStep HitMarkerLifetime HeadHitMarkerLifetime KillMarkerLifetime WaitForChildTimeout StateRetrySeconds}` | combat-client |
| `Weapons[무기ID]` | `FireMode Damage Pellets RoundsPerMinute MagazineSize ReserveAmmo ReloadTime EquipTime Range Spread MovingSpreadAdd SpreadPerShot SpreadRecoverPerSecond MaxSpread FalloffStart FalloffEnd MinDamageRatio MuzzleOffset RecoilPitch RecoilRecoverPerSecond` (필드 설명은 파일 머리말) | combat-logic·server·client(읽음) |
| `Ui.Combat` | 조준선·히트 마커·탄약 패널·슬롯 바·재장전 막대·터치 버튼 크기·`TouchMargin/Gap`·`*Reserve`(Roblox 기본 UI 추정 영역)·색·글자 크기 | combat-client(자기 구역 값 조정 가능) |
| `Strings.Combat`, `Strings.Items[Wpn_*]` | HUD 문구, 무기 이름·설명 | combat-client |
| `Net.RateLimitOverrides["Combat.*"]` | `Fire`(24/36) `Reload` `Equip` `GetState` | combat-server |
| `Shop.Prices[Wpn_*]` | 권총 300 · 기관단총 1200 · 산탄총 1500 · 소총 2500 | — |
| `Debug.CombatDummies` | `Enabled StudioOnly Health RespawnSeconds PerMilitaryBase PerCivilianSpawns DistanceFromSpawn FanDegrees MapWaitTimeout HeightOffset` | combat-server |
관계(설계자의 `combat_config.spec` 가 이미 검사): 무기 ID 4곳 일치, 민간 무기 상품 4종(기본 해금 아님·가격·문자열), 감쇠 시작 < 끝, `MuzzleOffset` 앞 성분 ≤ `MaxMuzzleForward`, 부위 그룹 표 ⊂ 배율 표(R15·R6 이름), 진영 상대 배율이 모든 쌍을 덮음, 데미지 종류 표 키 = `Names.DamageKind`, 군대 기본 지급 = 소총, 슬롯 상한 ≥ 민간 무기 수, `Combat.Fire` 제한 ≥ 최대 발사율 × 1.2, 터치 버튼 높이 ≥ 100.

## 5. Names (추가됨)
`Attr.EquippedWeapon`(Character, string), `Tag.CombatDummy`, `Remote.CombatFire/Reload/Equip/GetState/State/Fx/Hit`, `Folder.CombatDummies/CombatFx`, `Item.Wpn_Pistol_T1/Smg_T1/Shotgun_T1/Rifle_T1`, `DamageKind.{Bullet,Heavy,Melee,Explosion,Environment}`, `WeaponSource.{Default,Unlocked,Farmed}`. (기존 `Tag.Farmed` 는 Instance 태그 규약(10단계)이고 `WeaponSource.Farmed` 는 로드아웃 출처 문자열 — 별개.)

## 6. 리모트 프로토콜 (모두 `Net` 으로, 이름은 `Names.Remote`)
| 이름 | 종류·방향 | 인자 → 서버 검증 / 페이로드 |
|---|---|---|
| `Combat.Fire` | RemoteEvent C→S, 응답 없음 | `(slot: integer 1..MaxSlots, direction: Vector3, clientTime: number, seq: integer >= 1)`. `Net` validate 로 타입·유한성, 핸들러가 §3.7 1~5 단계(접속·seq·생존·시각·방향 길이·보유·장착·탄창·재장전·장착 대기·간격). 거절은 조용히 무시 + 카운터 |
| `Combat.Reload` | RemoteEvent C→S | `(slot: integer)`. 살아 있음, 장착 슬롯과 같음, `startReload` 코드 Ok 일 때만 |
| `Combat.Equip` | RemoteEvent C→S | `(slot: integer)`. 살아 있음, 슬롯 존재. 이미 장착 중이면 무시 |
| `Combat.GetState` | RemoteFunction C→S | `() → Snapshot?`. 살아 있지 않거나 준비 전이면 nil |
| `Combat.State` | RemoteEvent S→본인만 | `Snapshot = { Seq, LastFireSeq, Equipped: number?, Slots = { { WeaponId, Source, Mag, Reserve, ReloadEndsAt: number? } }, ServerTime }`. 변경이 있고 `StateSendInterval` 이상 지났을 때, `Seq` 단조 증가(낡은 것은 클라이언트가 버림). 살아 있지 않게 되면 빈 `Slots` 한 번 |
| `Combat.Fx` | RemoteEvent S→사격자 주변(`Fx.Radius`) **사격자 외** | `{ Shooter: number(UserId), Weapon: string, Origin: Vector3, Ends: { Vector3 } (<= Fx.MaxEnds) }` |
| `Combat.Hit` | RemoteEvent S→사격자만 | `{ Seq: number, Effective: number, Killed: boolean, Head: boolean }` (유효 데미지가 있을 때만) |
서버→클라이언트는 이벤트만(`InvokeClient` 금지). 클라이언트가 보낸 원점·맞은 대상·피해량은 없고, 서버는 받은 값을 믿지 않는다. 서버 시각은 항상 `workspace:GetServerTimeNow()`.

## 7. 수명주기·Priority
`WeaponService` **55**(`ShopService` 45·`ClanService` 48 뒤), `CombatService` **60**, `CombatDummyService` **65**; 클라이언트 `CombatController` **62**(진영 선택 50·맵 로딩 55·상점 60 뒤). `Init`: 시그널 생성(모듈 로드 시점에 만들어 둔다 — 다른 서비스가 `Init` 에서 `:Connect` 할 수 있게), 리모트·이벤트 연결, `Net.event(...)` 미리 만들기(클라이언트가 `WaitForChild` 하므로 첫 사용 전에도 있어야 한다), **대기 금지**. `Start`: 대기 가능(더미만 맵을 기다린다). 서비스끼리 `require` 하지 않고 `ctx.Services`(`SpawnService`·`FactionService`·`RelationService`·`ShopService`·`PointsService`·`DataService`·`MapService`) 로 쓴다 — **없는 서비스를 부르기 전 `nil` 검사**(시험 세계에 일부만 있을 수 있다).
기본 회복 제거(D-087): `src/starter/CharacterScripts/Health.server.luau`(빈 Script, 설계자가 추가·Rojo 매핑 완료)가 `LoadCharacterAsync` 캐릭터의 기본 회복을 막는다. 서버가 직접 만든 캐릭터(5단계 공급자)에는 안 들어갈 수 있어 `CombatService` 가 스폰 때 캐릭터의 `Health` Script 를 발견하면 `Destroy`(방어).
캐릭터 정리 순서: `SpawnService` 가 `Humanoid.Died` → `CharacterDied` 를 발화(1단계)하고, `Humanoid.Died` 의 `CombatService` 처리는 `task.defer` 로 미룬 뒤 `applyDamage` 가 먼저 킬을 처리했다면 건너뛴다.

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 5(괴수) | **데미지 창구 = `CombatService.applyDamage`**: 근접은 `Kind = "Melee"`, 괴수 체력·재생은 5단계가 설정(`Humanoid.MaxHealth/Health`, 인간 회복은 `RegenFactions.Monster=false` 라 건드리지 않음). 괴수 대 인간 킬 포인트는 `applyDamage` 가 `PointsService.awardKill` 로 위임. `VersusMultiplier[*].Monster` 로 인간 무기 대 괴수 배율 조정. 괴수 캐릭터는 로드아웃이 비어 있고 무기를 들지 않는다. `Killed`·`Damaged` 시그널 사용 가능 |
| 6·7(차량·함선) | 차량·함선 무기는 `applyDamage` 에 `Kind = "Bullet"|"Heavy"|"Explosion"`, `Attacker` = 탑승자, `Source` = 무기 이름으로 호출. 탑승 중 소지품 무기 사격 규칙은 6단계가 정한다(이 단계는 걷는 캐릭터만) |
| 8(방공 포탑) | 플레이어 없는 공격자: `applyDamage({ AttackerFaction = "Military", Victim = 괴수, Kind = "Heavy"/"Bullet", Amount })`(피아 판정은 `canDamageFaction`) |
| 9(건물 파괴) | `CombatService.BulletBlocked(attacker, hit, position, normal, weaponId)`(소총류는 파괴하지 못하고 막히기만) / 중화기는 `applyDamage` 의 `Kind = "Heavy"`·`"Explosion"` 로 구분. 건물 파트: `Tag.MapBuilding`·`Attr.BuildingId`. 무기 외형 파트는 `CanQuery=false` |
| 10(파밍) | `WeaponService.giveWeapon(player, weaponId, "Farmed")`·`clearFarmed(player)`. 사망·진영 전환에서는 4단계가 이미 Farmed 소지품을 제거한다(차량 파괴 등 다른 상실은 10단계가 `clearFarmed`/개별 처리). 슬롯 상한(`MaxSlots`)을 넘으면 `Full`. 로드아웃 출처 `Farmed` 문자열은 `Names.WeaponSource.Farmed` |
| 11(무전)·12(모바일) | 전투 HUD(`Config.Ui.Combat`)의 최종 배치·터치 점검·Shift 잠금 조작감은 12단계. 11단계는 `Config.Ui` 배치와 겹치지 않게 |
| 13(성능) | `CombatService.getStats()`, 발사당 Raycast 수(평소 펠릿 수, 통과 시 +), `Combat.Fx` 반경 거리 계산, `WeaponTickInterval`/`RegenTickInterval` 부하 |
| 모든 단계 | **데미지는 `applyDamage` 로만**(직접 `Humanoid:TakeDamage`·`Health` 대입 금지: 피아·킬 크레딧·포인트 누락). 포인트는 `PointsService` 로만(직접 프로필 변경 금지) |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름, `tests/unit/combat/`; 스펙 파일 800줄 제한)
연결부(서버·클라이언트)는 D-020 방식의 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행)이다. 가짜 세계는 `tests/support/CombatWorld.luau`(§12 test-support).
**9.1 test-support(가장 먼저 완성)** — 스펙 `combatworld.spec`·`serviceworld_combat.spec`·`clientworld_combat.spec`:
- 가짜 `workspace:Raycast(origin, direction, params)`: 등록한 파트(`world.addTarget(part)`, 축 정렬 박스)·`world.setRaycastHandler(fn)` 로 맞는 대상 주입. `params.FilterType`(Exclude/Include)·`FilterDescendantsInstances`·`CanQuery=false` 존중, 호출 기록(`world.raycastCalls`: 원점·방향·필터 목록·호출 순서). 결과 `{ Instance, Position, Normal, Distance, Material }`. 전역 `RaycastParams.new()`, `Enum.RaycastFilterType`.
- 가짜 캐릭터·Humanoid: `world.addCharacter(player, { rig = "R15"|"R6", position, health, maxHealth })`(Model + Humanoid + 리그별 파트 이름 + `HumanoidRootPart`, `Player.Character`·`Players:GetPlayerFromCharacter`), `world.addDummy(position, health)`(태그 부착), Humanoid: `Health/MaxHealth/TakeDamage/Died/HealthChanged/RigType`, `world.setForceField(model, true)`(TakeDamage 가 깎지 않음), `Died` 를 즉시/지연 발화 선택, 루트 `AssemblyLinearVelocity`.
- 가짜 서비스 팩토리(`opts.overrides = { [서비스이름] = 표 }` 로 파일 대신 주입): `SpawnService`(시그널·`getPhase`·`isSpawnHeld`·`registerSpawn…` 무시), `ShopService`(`isUnlocked`·`UnlockChanged`), `PointsService`(`awardKill/awardDamage` 호출 기록), `MapService`(`isReady/Ready/getPlan/getGroundY`), `DataService`(`ProfileLoaded`만). 진짜 `FactionService`·`RelationService` 는 그대로 쓴다.
- 서버 이벤트 흉내: `world.fireEvent(player, remoteName, ...)`(`OnServerEvent`, 기존 Net 경로 그대로), 기록 `world.firedTo(player, name)`.
- 클라이언트: 가짜 `UserInputService` 이벤트(`InputBegan/Ended/Changed`, `MouseWheel`, `GetFocusedTextBox`, 키 코드·`UserInputType`), `world.input.press/release/scroll`, 가짜 `workspace.CurrentCamera`(`CFrame`·`ViewportSize`·`ViewportPointToRay`), 로컬 캐릭터(Head·루트), `Net.fireServer` 호출 기록(`world.firedServer(name)`), `RenderStepped`/`BindToRenderStep`, FX 용 `Part` 최소 지원(`Size/CFrame/Anchored/Parent/Destroy`).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| 발사 간격·탄창·재장전 상태기계: 검사 순서·허용 오차·전량 재장전·무기 교체 취소·장착 대기·연사 퍼짐 누적/회복 | `weaponrules.spec`(combat-logic) |
| "데미지 = 기본 피해 × 거리 감쇠 × 부위 배율 × 펠릿", 머리 배율, R15·R6 부위 이름, 모르는 부위는 몸통, 감쇠 경계, 방향 검증(비유한·길이), 총구 원점 좌표, 원뿔 표본(고정 수열 → 결정적, 상한 각도 안), 이동 퍼짐 | `ballistics.spec`(combat-logic) |
| "괴수↔괴수 항상 데미지 없음 / 인간↔인간 공격 가능 / 같은 클랜 데미지 없음"(`RelationAllows` 를 받아 판정), 더미는 모든 진영의 적, 자해는 종류별, 공격자 없음은 환경만, 진영 상대 배율, 유효 데미지(과잉 제외), 킬 크레딧 창(기록·갱신·만료·의미 없는 피해 무시), 포인트 호출 조건, 인간 회복(지연·초당·상한·외부 피해 감지) | `damagerules.spec`, `damagerules_credit.spec`(combat-logic) |
| "군대 기본 지급 소총", "민간인: 해금한 무기는 언제든 꺼내 쓴다", "파밍한 것은 잃으면 사라진다", 슬롯 상한·정렬·장착 보정·중복·출처 검증 | `loadout.spec`(combat-logic) |
| HUD 문구·경고·재장전 진행·마커 수명·버튼 활성화·`displayMag`·`nextSlot`, 터치 버튼 크기 ≥ 100, 여러 화면 크기(360x640·667x375·844x390·932x430·1280x720·800x600·1920x1080)에서 HUD 요소끼리·`reservedRects`·3b `otherHudRects`(위쪽 가운데 버튼·카운트다운·왼쪽 가운데 포인트·상점·클랜)와 겹치지 않고 화면 안 | `combatuistate.spec`(combat-logic) |
| 변이 시험(순수): 발사 간격 검사 삭제, 감쇠 무시, 부위 배율 무시, 킬 크레딧 창 무시, 같은 클랜 통과 판정 삭제(DamageRules 쪽), Farmed 제거 삭제, 슬롯 상한 무시 | `combat_logic_mutation.spec`(combat-logic, `tests/support/Mutate`) |
| 서버 권한·검증: 클라이언트 원점·피해량은 받지 않는다(리모트 인자 4개뿐, 서버가 원점 산출), 접속·생존·진영·게이트·seq 단조·시각 편차·방향·보유·장착·탄창·재장전·간격 위반은 무시+카운터, 리모트 제한이 최대 발사율 이상 | `combatservice_fire_sim.spec`(combat-server) |
| 서버 히트스캔: 발사당 Raycast 1회(산탄은 펠릿 수), 원점은 서버 눈 위치, 건물·지형에서 끝(`BulletBlocked`), 같은 클랜·괴수↔괴수·죽은 대상은 통과해 뒤의 적이 맞음(`MaxPassThrough`), 본인·CanQuery 꺼진 파트 무시, 더미만 비플레이어 표적, 부위·거리 → 피해 수치 | `combatservice_fire_sim.spec`, `combatservice_hits_sim.spec`(combat-server) |
| 데미지 API: `applyDamage` 순서·결과 코드, 피아·자해·AttackerFaction·환경, ForceField 면 유효 0 → 포인트·킬 없음, 진영 상대 배율, `Damaged`/`Killed` 인자, 사망 한 번만 처리(`Died` 지연·즉시 둘 다), 마지막 가해자 킬 귀속(환경 사망 포함), 킬러 이탈 | `combatservice_damage_sim.spec`(combat-server) |
| "괴수: 인간을 처치하면 포인트 / 군대·민간인: 적에게 준 데미지에 비례" — `awardDamage` 유효 데미지 인자, `awardKill`, 인간↔인간은 호출 안 함(`NonEnemyMultiplier` 0), 더미·자해 포인트 없음, PointsService 없음·오류에도 데미지 계속 | `combatservice_points_sim.spec`(combat-server) |
| 인간 자동 회복: 피격 뒤 `RegenDelay` 지나야 시작, 초당 `RegenPerSecond`, 상한, 괴수·사망 제외, 외부 피해도 지연 리셋, 기본 `Health` 스크립트 제거(방어) | `combatservice_regen_sim.spec`(combat-server) |
| 로드아웃: 스폰마다 재구성(군대 소총·민간 해금 무기·괴수 없음), 구매 즉시 지급, 프로필 늦게 로드, `giveWeapon`/`clearFarmed`, 사망·진영 전환에서 Farmed 제거, 무기 외형 부착(R15·R6·루트, 모델 교체, `CanQuery=false`, Attribute), 스냅샷(`LastFireSeq`·`ReloadEndsAt`), 장착·재장전 리모트 검증, 정리(누수 없음) | `weaponservice_sim.spec`(combat-server) |
| 더미: 켜짐 조건(Studio 전용), 위치(맵 있을 때/없을 때), 죽으면 `RespawnSeconds` 뒤 새로 생성, 태그·앵커, 포인트 없음 | `combatdummy_sim.spec`(combat-server) |
| 프로젝트: `StarterCharacterScripts` 에 `Health` Script 매핑 존재 | `tests/unit/project/project_sync.spec`(combat-server 수정) |
| 변이 시험(서버): 피아 판정 삭제, 발사 간격 검사 삭제, 서버가 클라이언트 원점 사용, 감쇠 무시, 킬 크레딧 창 무시, 같은 클랜 통과 삭제, Farmed 제거 삭제, 유효 데미지를 요청량으로 대체 | `combat_server_mutation.spec`(combat-server) |
| 클라이언트: PC 마우스·R·숫자·휠, 모바일 버튼, 채팅 입력 중·살아 있지 않을 때 무시, 조준 방향 = 화면 가운데 레이(목표 지점 → 단위 방향), `Auto`/`Semi` 연사, 예측 탄약과 스냅샷 정정(`LastFireSeq`), 히트 마커, 타인 Fx, `ResetOnSpawn=false`, 모바일 배율, Heartbeat 연결 1개 이하, 정리 | `client_combat_sim.spec`, `combatfx_sim.spec`(combat-client) |
| 변이 시험(클라): 서버 스냅샷 정정 삭제, 살아 있지 않을 때 입력 허용, 채팅 중 발사 허용 | `client_combat_mutation.spec`(combat-client) |
| 정합(이미 통과 중·읽기 전용) | `combat_config.spec`(설계자) |

## 10. 결정·위험·미결
결정: D-082~D-095(`DECISIONS.md`). 요점: 서버 권한 히트스캔(원점·난수·판정 전부 서버, 지연 보상 없음), 조용한 거절 + 카운터, 데미지 단일 경로 `applyDamage`(유효 데미지는 적용 전후 체력 차), 킬 크레딧 창 + 포인트 위임, 기본 회복 제거 + 자체 회복, 로드아웃 스폰 때 재구성·Farmed 제거, 클라이언트 예측 + 스냅샷 정정, 더미는 Studio 전용.
위험:
- **네트워크 지터와 간격 검사**: 서버는 도착 시각 기준이라 지연이 묶여 도착하면 정상 연사의 일부가 거절된다(허용 오차 0.2로 완화, 거절은 `LastFireSeq` 로 클라이언트가 정정). 체감이 나쁘면 허용 오차를 키우거나 누적 크레딧 방식으로 바꾼다(스펙·`WeaponRules` 만 수정).
- **총구 오프셋과 벽(수정 반영)**: 서버 원점이 눈 + 오프셋(앞 ≤ 1)이라 얇은 벽에 바짝 붙으면 총구 점이 벽 안·너머에 놓일 수 있다. 그래서 발사마다 펠릿보다 먼저 **눈→총구 선분을 `workspace:Raycast` 한 번**(사격자 캐릭터 제외, 발사당 Raycast +1, 첫 호출) 쏘고, 무엇에든 막히면 **원점을 눈으로 물려** 쏜다(그 탄은 바로 그 벽에 맞아 `BulletBlocked` 로 끝난다). 오프셋이 0 이면 검사하지 않는다. 시험: `combatservice_fire_sim`·`combat_server_mutation`(muzzleWall).
- **통과 재사격 비용**: 같은 클랜 밀집 지역에서 탄이 동료를 여러 명 통과하면 Raycast 가 늘어난다(`MaxPassThrough` 로 한도). 부하는 13단계에서 `getStats` 로 측정.
- **`Humanoid.Died` 타이밍**: 신호 동작(즉시/지연)에 상관없이 `applyDamage` 가 먼저 킬을 처리하고 `Died` 는 `task.defer` 후 중복 건너뛰기로 막는다. 시험이 두 경우를 모두 돌린다.
- **ForceField**: `TakeDamage` 가 ForceField 에서 어떻게 동작하는지 공식 문서에 명시가 없어 **적용 전후 체력 차**로 유효 데미지를 잰다(깎이지 않으면 포인트·킬 없음). 실제 동작은 사용자가 Studio 에서 확인(스폰 보호는 이번 단계에 없음).
- **기본 회복 제거의 실제 동작**: 개발자 포럼·Humanoid 문서의 설명에 근거(공식 문서 본문에서 직접 확인하지 못함). Studio 에서 피격 뒤 체력이 천천히 자동으로 차오르지 않는지 사용자가 확인.
- **PC 조준(화면 가운데 vs 커서)**: 기본 3인칭에서 커서가 자유로우면 조준선이 어긋나 보인다 → Shift 잠금 권장, 최종 조작감은 12단계.
- **시각 반동**: 카메라에 덧씌우는 방식이 기본 카메라 스크립트와 충돌하면 `Client.RecoilEnabled=false`.
- **새 민간인은 무기가 없다**(D-085). 파밍은 10단계. Studio 는 시작 포인트로 구매.
- 더미 Humanoid 가 `HumanoidRootPart` 없이 앵커된 모델인 점(기본 Roblox 체력바 표시는 그대로 — 시험 편의).
- 탑승 중(차량)·괴수(5단계) 사격 규칙은 이번 범위 밖.
미결(이번에 정하지 않음): 지연 보상, 무기 소리, 무기 줍기/버리기, 무기 업그레이드·부착물, 크리티컬/방어구, 스폰 보호(ForceField), 탄약 보급.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio Play(혼자 접속, 더미 표적)에서: ① 군대로 스폰하면 소총이 손에 회색 박스로 보이고 더미 쪽으로 쏘면 총구 섬광·탄도 선·히트 마커가 보이는지, 더미 머리를 맞히면 피해가 큰지 ② 민간인으로 상점에서 권총~소총을 사면 즉시 손에 드는지 ③ 연사·재장전·슬롯 전환(숫자 키·휠)과 탄약 표시가 자연스러운지(서버 정정이 눈에 거슬리지 않는지) ④ 피격 뒤 체력이 Roblox 기본처럼 천천히 차오르지 않고 몇 초 뒤부터 설정 속도로 차오르는지(기본 회복 제거 확인) ⑤ PC 조준선 위치(Shift 잠금 사용)와 화면 가운데 조준감, 모바일 에뮬레이터에서 발사·재장전·교체 버튼 크기·위치가 점프 버튼·이동 스틱·기존 버튼과 겹치지 않는지 ⑥ 계정 2개(또는 Studio 로컬 서버 2명)로 서로 쏘았을 때 피해·히트 마커, 같은 클랜끼리 통과 ⑦ 무기 밸런스(피해·연사·반동)는 임시값이므로 사용자가 취향대로 `Config.Weapons` 조정.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
`Names.luau`·`Config/*`·`Data/*`·`Assets/*` 는 공용(구현자는 자기 구역 키의 **값만** 조정, 필요한 새 키는 요청). 스텁 5개의 **시그니처·머리말은 combat-logic 이 구현하며 바꾸지 않는다**(바꿔야 하면 요청). 같은 파일을 두 패키지가 소유하지 않는다.
| 패키지 | 소유 파일 | 읽을 범위 |
|---|---|---|
| **test-support**(먼저) | `tests/support/CombatWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(확장: `opts.overrides`·`opts.combat`·입력·카메라·Raycast 훅 최소 변경), `tests/unit/combat/{combatworld,serviceworld_combat,clientworld_combat}.spec.luau` | 이 문서 §3.6·3.7·3.9·9.1, `tests/support/{ServiceWorld,ClientWorld,MapWorld,Mutate}.luau`, `tests/unit/faction/{spawnservice_sim,client_ui_sim}.spec.luau`(세계 만들기 선례), `Util/{Placeholder,Validate}`, `ModelFactory.luau`, `Net.luau` |
| **combat-logic** | `Logic/{WeaponRules,Ballistics,DamageRules,Loadout,CombatUiState}.luau`; `tests/unit/combat/{weaponrules,ballistics,damagerules,damagerules_credit,loadout,combatuistate,combat_logic_mutation}.spec.luau` | 이 문서 §3.1~3.5·4·9, 각 스텁 머리말, `Config/{Combat,Weapons,Ui,Strings,Points}.luau`, `Data/Weapons.luau`, `Logic/{Points,Relation,MapLoadingState(otherHudRects)}.luau`(형식 선례), `Util/Rng`, `tests/support/Mutate.luau`, `tests/unit/combat/combat_config.spec.luau` |
| **combat-server**(test-support·combat-logic 뒤) | `Services/{WeaponService,CombatService,CombatDummyService}.luau`; `tests/unit/combat/{weaponservice_sim,combatservice_fire_sim,combatservice_hits_sim,combatservice_damage_sim,combatservice_points_sim,combatservice_regen_sim,combatdummy_sim,combat_server_mutation}.spec.luau`, `tests/unit/project/project_sync.spec.luau`(수정: `StarterCharacterScripts`) | 이 문서 전체, `docs/stages/stage-1.md` §3.8·3.9, `stage-2a.md` §3.6·3.7, `stage-3b.md` §3.6·3.7, D-014·D-028·D-034·D-049, `Services/{SpawnService,FactionService,RelationService,PointsService,ShopService,MapService}.luau`(API 읽기), `Util/{Janitor,Signal,Log,Validate}`, `ModelFactory`·`Placeholder`, `Net.luau`, **combat-logic 의 실제 구현**, `tests/support/*` |
| **combat-client**(test-support·combat-logic 뒤) | `Controllers/CombatController.luau`, `Ui/{CombatHudView,CombatFx}.luau`; `tests/unit/combat/{client_combat_sim,combatfx_sim,client_combat_mutation}.spec.luau` | 이 문서 §3.9·4(Ui·Strings)·6·9, `Logic/CombatUiState`·`WeaponRules`·`Ballistics` 구현, `Config/{Combat,Weapons,Ui,Strings,Platform}.luau`, `Ui/{PointsHudView,FactionSelectView,MapLoadingView}.luau`·`Controllers/{DataController,MapLoadingController,FactionSelectController}.luau`(구조·UIScale·모바일 판정 선례), `tests/support/ClientWorld.luau`, `tests/unit/faction/client_ui_sim.spec.luau`, `tests/unit/map/client_maploading_sim.spec.luau` |
의존 순서: **test-support → combat-logic → (combat-server ∥ combat-client)**. test-support 와 combat-logic 은 서로 독립이라 병렬 가능(단, combat-server·combat-client 는 둘 다 끝난 뒤). 통합 단계(integration)가 그 밖의 모든 파일(`docs/**`·`PROGRESS.md`·`README.md`·`tools/check/apinames_allow.txt` 정리)을 맡고 전체 게이트(`lune run scripts/check`, 약 4분)를 통과시킨다. 각 구현자는 자기 파일에만 `stylua`/`selene` 를 돌린다. git 명령 금지.

## 13. 통합 단계 확정 사항(구현 중 계약 문구의 해석을 정한 것 — 계약 문구는 바꾸지 않았다)
- **통과 예산은 펠릿(탄)마다**: `MaxPassThrough` 는 펠릿 하나가 데미지 불가 대상(같은 클랜·괴수↔괴수·죽은 대상)을 통과해 다시 쏠 수 있는 횟수다(샷건도 펠릿마다 따로 센다). 초과하면 그 지점에서 끝난다.
- **재사격은 원래 원점에서**: 통과 뒤 다시 쏠 때 원점·방향·사거리는 처음 그대로이고 필터에 그 캐릭터를 더할 뿐이다(맞은 지점에서 남은 사거리로 쏘는 것과 같은 결과). 총구 원점 한도(`MaxMuzzleForward`)도 처음 한 번만 적용된다.
- **`tryConsumeShot` 의 추가 코드**: 코드는 `WeaponRules.Code` 외에 `"NotAlive"`(소지품 기록 없음·죽음)·`"NotOwned"`(그 슬롯 없음)·`"NotEquipped"`(장착 중 아님)·`"Invalid"`(슬롯이 정수 아님)가 있다. 실패해도 재장전 완료 같은 시간 경과는 슬롯에 반영된다.
- **`Combat.GetState` 는 `Seq` 를 새로 매긴다**: 응답은 `SnapshotSeq` 를 1 올려 만든다. 그래야 받아 간 값이 이후 이벤트 스냅샷보다 새 것으로 취급되고, 순서가 뒤바뀐 낡은 이벤트가 채택되지 않는다.
- **회복 상태**: `applyDamage` 가 유효 데미지 직후 `DamageRules.regenNoteHit(state, now)` 로 피격을 기록하고 `regenStep` 이 돌려준 새 상태를 저장한다(같은 피격이 Heartbeat 걸음에서 중복 피격으로 세어지지 않게).
- **더미 배치 규칙**: 맵 계획이 있으면 군은 기지(첫 등장 순서)마다 첫 점부터 `PerMilitaryBase` 개 점의 `Yaw` 앞 `DistanceFromSpawn`(`FanDegrees` 부채꼴), 민간은 앞에서부터 `PerCivilianSpawns` 개 점의 정면. 맵이 없거나 시간 초과면 `Config.Spawn.Pads` 군·민간 패드 윗면 위 정북 방향 부채꼴.
- **`CombatController` 의 `Net.*` 는 `Start`**: §3.9 참고. 가짜 Enum 시험 환경 때문에 `Enum.RenderPriority.Camera` 의 `Value` 는 `typeof(item) == "EnumItem"` 일 때만 쓰고 아니면 고정 대체값을 쓴다.
- **휴대폰 겹침 허용치**: `tests/unit/combat/combatuistate.spec.luau` 의 `SCREENS` 표 `knownExternalMax`(다른 단계 HUD 와 겹치는 최대 값)는 12단계 목표가 0 이다. `knownBlockedMax` 는 그중 **터치 버튼이 눌러서 쓰는 UI(상점·클랜 열기 버튼, 진영 변경, 이동 스틱, 점프)를 가리는 개수**(휴대폰 세로 360x640 = 3, 667x375 = 3, 844x390 = 1, 932x430 = 0, 12단계 목표 0)다. 상점·클랜 열기 버튼은 DisplayOrder(45/44)가 전투 HUD(42)보다 높아 겹친 부분의 터치를 그 버튼이 받으므로, `touchLayout` 이 `avoid` 로 그 자리를 피한다(상점 모달 위로 전투 버튼을 올리지 않으려고 DisplayOrder 는 그대로 둔다). 좁은 화면에서 남는 겹침은 100px 버튼 세 개가 들어갈 빈 자리가 모자라서이고, 해소는 12단계(상점·클랜 버튼 위치 재배치 또는 터치 버튼 크기 조정). `Config.Ui.Combat` 값이나 배치를 바꿔 겹침이 줄면 이 값도 함께 줄인다.

## 결과

게이트(`lune run scripts/check fix`: StyLua → Selene → Lune 테스트 → requires → apinames → rojo build) 전부 통과. 테스트 3455개, 스펙 127개(3b 대비 +743개, +22 스펙 — 전부 `tests/unit/combat/`). 전투 스펙만 `lune run tests/run combat` 으로 742개·74초.

### 실제 구현된 공개 API 요약
- **순수 로직(`src/shared/Logic/`)**: `WeaponRules`(슬롯 상태 기계: `newSlot`·`tryFire`·`startReload`·`cancelReload`·`update`·`onEquip`), `Ballistics`(`validDirection`·`muzzleOrigin`·`currentSpread`·`pelletDirections`·`effectiveRange`·`pelletDamage`), `DamageRules`(`decide`·`finalAmount`·`effective`·`creditRecord/Resolve/Clear/Prune`·`shouldAwardPoints`·`newRegenState/regenNoteHit/regenStep`), `Loadout`(`rebuild`·`give`·`removeBySource`·`equip`), `CombatUiState`(`compute`·`displayMag`·`nextSlot`·`touchLayout`·`hudLayout`·`reservedRects`·`overlaps`). 시그니처와 머리말은 설계 계약 그대로다.
- **`WeaponService`(서버, 55)**: `LoadoutChanged`, `getLoadout`, `getEquippedWeaponId`, `giveWeapon(player, weaponId, source)`, `clearFarmed(player)`, `noteFireSeq`, `tryConsumeShot`, `getSnapshot`. 스폰마다 로드아웃 재구성(군대 = 기본 소총, 민간인 = 해금 무기, 괴수 = 없음), 구매 즉시 지급(`ShopService.UnlockChanged`), 프로필 늦게 로드 보충, 사망·진영 전환·이탈 정리, 손에 든 무기 모델(`HeldWeapon`)·`Attr.EquippedWeapon`, `Combat.Equip/Reload/GetState/State` 리모트.
- **`CombatService`(서버, 60)**: `Damaged`, `Killed`, `BulletBlocked` 시그널, `applyDamage(req)`(5~9단계 공용 유일 데미지 창구, 동기), `isDummy`, `getStats()`. `Combat.Fire` 처리(접속·seq·생존·시각·방향·보유·장착·탄창·재장전·간격 검증 → 눈 위치 + 총구 원점 → 펠릿 `workspace:Raycast` → 건물·지형은 `BulletBlocked`, 같은 클랜·괴수↔괴수·죽은 대상은 통과 → 피해자당 `applyDamage` 1회 → `Combat.Hit`/`Combat.Fx`), 킬 크레딧 창, `PointsService.awardDamage/awardKill` 위임(없거나 오류여도 데미지 계속), 인간 자동 회복(기본 `Health` 스크립트 제거 + 자체 회복).
- **`CombatDummyService`(서버, 65)**: Studio 에서만 기지·민간 스폰 앞 부채꼴에 더미 표적(회색 박스, Humanoid), 죽으면 `RespawnSeconds` 뒤 재생성, 포인트 없음.
- **클라이언트**: `CombatController`(62: 입력·조준·예측·스냅샷 정정·히트 마커·타인 Fx), `Ui/CombatHudView`(조준선·히트 마커·탄약·슬롯·재장전 막대·터치 버튼 3개), `Ui/CombatFx`(총구 섬광·탄도 선, 수명·최대 개수 관리). `getView()`·`getFx()` 는 시험용 접근자.
- **리모트**: `Combat.Fire/Reload/Equip`(C→S), `Combat.GetState`(RemoteFunction), `Combat.State/Fx/Hit`(S→C). 클라이언트가 보내는 값은 슬롯·조준 방향·시각·seq 뿐이다.

### 검증 방식
- 순수 로직은 Roblox 없이 Lune 스펙으로, 서버·클라이언트 연결부는 `tests/support/CombatWorld`·`ServiceWorld`·`ClientWorld`(가짜 Raycast·캐릭터·Humanoid·입력·카메라)에서 실제 소스를 실행하는 시뮬레이션 스펙으로 시험했다.
- 변이 시험 3종(`combat_logic_mutation`·`combat_server_mutation`·`client_combat_mutation`)이 발사 간격·감쇠·부위 배율·킬 크레딧 창·같은 클랜 통과·Farmed 제거·슬롯 상한·클라이언트 원점 사용·유효 데미지 대체·서버 정정 삭제 등을 일부러 깨뜨려 스펙이 실패하는지 확인한다.
- 검증 중 고친 지적: 얇은 벽 너머 사격(총구 선분 사전 검사, D-098), 통과 재사격의 펠릿별 예산(D-096), `GetState` 응답 `Seq` 단조(D-096), 터치 버튼이 상점·클랜 열기 버튼을 가리지 않도록 `avoid`(D-099).

### 알려진 한계
- **지연 보상 없음**(D-082): 서버 위치 기준으로 맞는다. 핑이 높으면 움직이는 표적이 맞히기 어렵다. 필요하면 후속 단계에서 위치 기록 되감기를 추가한다.
- **네트워크 지터와 발사 간격 검사**: 도착 시각 기준이라 지연이 묶여 오면 정상 연사 일부가 거절된다(`FireIntervalTolerance` 0.2 로 완화, 거절은 `LastFireSeq` 로 클라이언트가 정정). 체감이 나쁘면 허용 오차를 키우거나 누적 크레딧 방식으로 바꾼다.
- 실제 Roblox 동작은 가짜 환경에서만 시험했다: 기본 자동 회복 제거(빈 `Health` Script — 포럼·Humanoid 문서 근거, 공식 본문 직접 확인 못 함), `ForceField` 에서의 `TakeDamage`(전후 체력 차로 유효 데미지를 재서 안전), 손에 든 모델 `WeldConstraint` 의 자연스러움, `CollectionService` 태그 복제, 화면 모양·터치. 사용자 확인 목록으로 넘겼다.
- 휴대폰 좁은 화면에서 전투 터치 버튼·탄약 패널·슬롯 바가 다른 단계 HUD 와 일부 겹친다(`knownExternalMax`/`knownBlockedMax`, 12단계 목표 0). 시각 반동은 기본 카메라와 충돌하면 `Client.RecoilEnabled=false`.
- 무기 소리·줍기/버리기·부착물·방어구·스폰 보호(ForceField)·탄약 보급 없음. 탑승 중 사격과 괴수(5단계)의 사격 규칙은 범위 밖. 더미는 `HumanoidRootPart` 없이 앵커된 모델이다.
- 새 민간인은 무기가 없다(파밍 10단계, 포인트 상점 구매). 가격·피해·연사·반동은 모두 임시값(`Config.Weapons`·`Shop.Prices`).
- 통과 재사격 비용: 같은 클랜 밀집 지역에서 Raycast 가 늘 수 있다(`MaxPassThrough` 한도). 부하 측정은 13단계(`getStats`).

### 다음 단계에 주는 인수인계
- **5단계(괴수)**: 데미지는 반드시 `CombatService.applyDamage` — 근접은 `Kind = "Melee"`, `Attacker` = 괴수 플레이어. 괴수 체력·재생은 5단계가 `Humanoid.MaxHealth/Health` 로 설정(인간 회복은 `RegenFactions.Monster=false` 라 건드리지 않음). `VersusMultiplier[*].Monster` 로 인간 무기 대 괴수 배율 조정. 괴수 캐릭터는 로드아웃이 비어 있고 무기를 들지 않는다. 괴수를 서버가 직접 만들면 기본 `Health` Script 가 없을 수 있다 — `CombatService` 는 스폰 때 발견하면 지운다. 괴수 대 인간 킬 포인트는 `applyDamage` 가 `PointsService.awardKill` 로 위임한다. `Killed`·`Damaged` 시그널 사용 가능.
- **6·7단계**: 차량·함선 무기는 `applyDamage` 에 `Kind = "Bullet"|"Heavy"|"Explosion"`, `Attacker` = 탑승자, `Source` = 무기 이름. 탑승 중 소지품 무기 사격 규칙은 6단계가 정한다.
- **8단계**: 플레이어 없는 공격자는 `AttackerFaction = "Military"`(피아 판정은 `canDamageFaction`).
- **9단계**: `CombatService.BulletBlocked(attacker, hit, position, normal, weaponId)` 로 소총류 막힘을 받고, 중화기는 `Kind = "Heavy"|"Explosion"`. 건물 파트 `Tag.MapBuilding`·`Attr.BuildingId`.
- **10단계**: `WeaponService.giveWeapon(player, weaponId, "Farmed")`·`clearFarmed(player)`. 사망·진영 전환의 Farmed 제거는 이미 4단계가 한다.
- **11·12단계**: 전투 HUD(`Config.Ui.Combat`, DisplayOrder 42) 최종 배치·터치 겹침 해소·Shift 잠금 조작감은 12단계. 11단계 HUD 는 이 배치와 겹치지 않게(`CombatUiState.reservedRects`·`otherHudRects` 참고).
- **13단계**: `CombatService.getStats()`(`Shots`·`Hits`·`Kills`·`Rejected[사유]`), 발사당 Raycast 수, `WeaponTickInterval`·`RegenTickInterval`·`Combat.Fx` 반경 계산 부하.
- **모든 단계 규칙**: 데미지는 `applyDamage` 로만(직접 `Humanoid:TakeDamage`·`Health` 대입 금지), 포인트는 `PointsService` 로만.
