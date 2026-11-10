# 10b단계 설계 계약 — 민간인 건설·경보 장치·차량 개조 5종 [10단계 2/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-267~D-280**, 그리고 D-129~D-155·D-202~D-217·D-247~D-266), 이전 계약 `stage-10a.md`(§3.6~3.8·§8), `stage-8.md`(BaseLedger·StructureMelee), `stage-6a.md`·`stage-6b.md`(차량·차량 무기), `stage-5b.md`(DetectionScale), `stage-2b.md`(클랜 온라인 멤버), `stage-9a.md`(SpatialGrid).
구현자는 자기 소유 파일(§11)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다. 10a·6b 파일은 **추가·호출 지점 교체만**(기존 시험이 그대로 통과해야 한다).
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/{Build,Mod}.luau`(새, 값까지) · `Config/{Net,Strings(Build·Mod),Ui(BuildMenu·BuildToast·ModTab),Debug(Build·Mod),VehicleWeapons(거치 4종)}.luau` · `Data/{BuildKinds,Mods}.luau`(새)·`Data/VehicleWeapons.luau`(`MountList`) · `Assets/Build.luau`(새) · `Names.luau` 추가분 · `Logic/{BuildLedger,BuildPlacement,AlarmTrigger,ModLedger,ModRules,CamoSample,BuildUiState,ModUiState}.luau`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다)·`Logic/VehicleWeapon.luau` 스텁 2개 · `tests/unit/build/build_config.spec.luau`(통과 중) · `tests/unit/projectile/projectile_config.spec.luau` 두 줄(거치 무기 `MountList` 반영). 값이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- "건설(민간인만): 벽, 경보 장치 2종(밟으면 울리는 감압판, 지나가면 울리는 레이저 트립와이어). 경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다."
- "차량 개조(민간인만, 대상은 맵 기본 스폰 차량과 민간인이 소환한 차량): 체력 증가 / 속도 증가 / 차량 위 무기 거치(민간인이 얻을 수 있는 무기만) / 반사판(그 차량과 탑승자가 괴수 감지에 걸리는 거리를 줄임, 배율은 Config) / 위장막(길리슈트처럼 주변과 동화되어 보이게 하는 시각 효과만 있다. 차량 아래 지형·바닥 재질을 주기적으로 샘플링해 위장막 색과 재질을 맞춘다. 다른 게임 효과는 없다.) / 개조는 그 차량 인스턴스에 붙고, 차량이 사라지면 함께 사라진다."
- "군대는 건설과 개조를 할 수 없다." / "서버 권한: 건설·개조는 서버에서만 확정한다." / "PC 와 모바일 모두 지원(건설 버튼 포함)." / "3D 디자인 추측 금지." / 파밍 부품은 잃으면 사라지고 포인트 해금 부품은 영구(10a).
### 하는 것
(1) 건설물 3종(벽·감압판·레이저 트립와이어, 회색 박스 플레이스홀더): 서버가 진영·생존·사거리·지면(클라이언트 y 무시, 서버 Raycast)·물/경사·겹침(공간 격자)·기지/스폰 금지 반경·종류별/경보/전체 개수 상한·쿨다운을 검증하고 확정. 철거는 설치자만. 설치자가 나가거나 진영을 바꾸면 그의 건설물 전부 제거(사망은 유지), 영속 저장 없음 (2) 벽·경보 장치는 HP, 괴수 근접(`MonsterService.Attacked` 부채꼴, `StructureMelee` 재사용)·중화기 폭발(`ProjectileService.Exploded` Kind Heavy 만)로만 깎임, 0 이 되면 그냥 제거 (3) 경보: 서버 낮은 빈도 점검에서 직전·현재 위치 선분(swept)으로 감압판 발판/트립와이어 선 통과를 판정(순수 `AlarmTrigger`), 설치자·같은 클랜원은 발동시키지 않음, 장치별 재발동 쿨다운, 캐릭터 위치 격자 질의로 비용을 묶음 (4) 알림: 설치자 + 같은 클랜 온라인 멤버에게 토스트(종류·방향·거리) + 소리(소리 ID 는 빈 자리표 — 비면 시각 알림만) (5) 개조 5종(해금 상품 `Mod_*`): 민간 진영 차량(맵 기본·내가 소환한 차량)에 서버가 검증·확정, 한 차량에 종류별 1개, 해금 우선·파밍 부품은 1개 소모, `ModLedger`(차량 인스턴스 키) + 차량 사라짐 시 정리 (6) 효과: 체력=`setHealthScale`, 속도=`setSpeedScale`, 반사판=`Attr.DetectionScale`, 무기 거치=6b 차량 무기 체계 재사용(`Attr.MountedWeapon`), 위장막=서버 샘플링 → `Attr.CamoColor/CamoMaterial` → 클라이언트 로컬 칠하기 (7) 클라이언트: 건설 메뉴(PC `F` 키·모바일 버튼)·로컬 고스트·건설 모드 막대·경보 토스트·소리, 차고 창 '개조' 탭, 위장막 칠하기.
### 하지 않는 것
무전(11) · 건설물/개조 영속 저장 · 실제 3D 디자인 · 알림 소리 실제 에셋(자리표만) · 건설물 조각 파괴·잔해(9a 건물 파괴 대상 아님) · 군인 건설/개조 · 건설 자원 비용(개수 상한과 쿨다운만) · 남의 소환 차량 개조(Config 로 기본 불가) · 건설물과 차량/플레이어 간 충돌 피해 · 12단계 이전의 HUD 겹침 정리(이번 단계는 새 겹침을 만들지 않는다).

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/{BuildWorld,ModWorld}.luau`(새), `ServiceWorld`·`ClientWorld`(`opts.build`·`opts.mod` 최소 확장) | 시험 지원 | 가짜 플랜(집·기지·스폰 점)·지면 Raycast·가짜 캐릭터 이동·가짜 클랜·차량 개조 도우미·클라이언트 건설/개조 리모트 | test-support |
| `Logic/BuildLedger` | 순수 | 건설물 장부(개수 상한·HP·소유자·피해 허용 종류) | bm-logic |
| `Logic/BuildPlacement` | 순수 | 설치·철거 검증 순서(`precheck`·`evaluate`·`checkRemove`)·방향 맞춤·상자·겹침·금지 반경 | bm-logic |
| `Logic/AlarmTrigger` | 순수 | 감압판·트립와이어 선분 판정·장치별 쿨다운 점검(`scan`)·수신자·알림 간격 | bm-logic |
| `Logic/ModLedger`·`Logic/ModRules` | 순수 | 차량별 개조 기록 / 설치 검증 순서·대상 고르기·효과 계산·`Attr.VehicleMods` 직렬화 | bm-logic |
| `Logic/CamoSample` | 순수 | 지면 샘플 → 색·재질·섞기·Attribute 갱신 결정·샘플링 대상 고르기·색 보간 | bm-logic |
| `Logic/BuildUiState`·`Logic/ModUiState` | 순수 | 건설 메뉴·고스트·토스트·막대 배치 / 개조 탭 상태·패널 배치 | bm-logic |
| `Logic/VehicleWeapon`(**추가만**) | 순수 | `weaponsOfMounted`·`weaponAtMounted`(차량 인스턴스에 거치한 무기 슬롯) | bm-logic |
| `Services/BuildService`(88) + `server/Build/{PlacementProbe,AlarmScan}`(새) | Roblox(서버) | 설치·철거·수명·HP·피해 입력 2종·경보 점검·알림 / 지면 Raycast·겹침 격자·금지 반경 자료 / 후보 캐릭터 격자·선분 입력 | build-server |
| `Services/ModService`(89) + `Services/VehicleWeaponService`(**호출 지점 교체만**) | Roblox(서버) | 설치·효과·`ModLedger`·거치대·위장막 샘플링·정리 / 거치 무기 슬롯 인식 | mod-server |
| `Controllers/{BuildController,CamoController}` + `Ui/{BuildMenuView,BuildGhostView,BuildToastView}`·`FarmController`·`FarmGarageView`·`VehicleWeaponController`(**추가만**) | Roblox(클라) | 건설 모드·메뉴·고스트·경보 / 위장막 칠하기 / 개조 탭 / 거치 무기 인식 | bm-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 시각은 `workspace:GetServerTimeNow()`. 서비스끼리 `require` 금지(`ctx.Services`, 없는 서비스는 nil 검사). **순수 모듈의 규칙은 스텁 머리말이 정본이다**(검사 순서·코드 값·경계 포함 여부). 요점만 적는다.

### 3.1 `BuildLedger` / 3.2 `BuildPlacement` / 3.3 `AlarmTrigger`
- `BuildLedger`: 제자리 변경 상태. `canAdd/add` 순서 `BadId → Duplicate → BadKind → BadOwner → KindLimit → AlarmLimit → TotalLimit → Ok` · `damage`(HP 0 이어도 항목은 남고 `Destroyed` 를 서비스가 보고 `remove`) · `removeOwner` · `countsOf` · `damageAllowed(cfg.DamageKinds, kind, ally)`(Heavy·Melee 만, 아군·모르는 종류는 false).
- `BuildPlacement`: `precheck`(값싼 검사) 순서 `Invalid → WrongFaction → NotAlive → NotReady → Cooldown → 개수 상한 코드 → TooFar`, `evaluate`(Raycast·격자 질의 뒤) 순서 `NoGround → Water → Steep → TooFar(높이) → KeepOut → Blocked`, `footprint`는 `StructureMelee.Box` 와 같은 모양 → `StructureMelee.select` 에 그대로 넘긴다. `checkRemove` 순서 `Invalid → WrongFaction → NotAlive → NotFound → NotOwner → TooFar`. `snapYaw`는 서버·클라이언트 고스트가 같이 쓴다.
- `AlarmTrigger`: `plateHit`(선분이 부풀린 발판 직사각형과 접촉, 정지 중 발판 위도 접촉)·`wireHit`(선의 양쪽을 **가로지를 때만**, 서 있다고 다시 울리지 않음)·`scan`(장치마다 쿨다운 → 격자 `Query` 로 근처 후보만 → 첫 후보 한 건, `Checked` 카운터)·`recipients`·`notifyDue`·`teleported`·`candidateClass`.

### 3.4 `ModLedger` / `ModRules`
- `ModLedger`: 차량 키(서버 내부 `"V<번호>"`) → `{ [modId] = { Source, Option } }`. `add` 순서 `BadKey → BadMod → BadSource → Already`. `remove(key)` 는 두 번 불러도 안전.
- `ModRules.check` 순서 `Invalid → WrongFaction → NotAlive → NotReady → NoTarget → WrongVehicle → NotYours → Seated → TooFar → Cooldown → Already → NoPart → BadOption`, `Source` = 해금이 있으면 항상 `"Unlocked"`(소모 없음), 없고 파밍 부품이 있으면 `"Farmed"`(서비스가 `FarmService.consumeMod`). `vehicleCheck`·`pickTarget`(가장 가까운 개조 가능 차량)·`effects`·`modsAttr/parseModsAttr` 는 서버·클라이언트 공용.

### 3.5 `CamoSample` · 거치 무기 `VehicleWeapon` 확장
- `CamoSample`: `sample`(Raycast 결과 → 색·재질, 허용 재질 표 밖이면 `FallbackMaterial`)·`decide`(섞기 → 양자화 → `ChangeEpsilon` 미만이면 Attribute 를 다시 쓰지 않음)·`due/pickDue`(샘플링 간격·이동 거리·틱당 상한)·`lerpColor`·`paintable`.
- `VehicleWeapon.weaponsOfMounted/weaponAtMounted(registry, vehicleId, mountedWeaponId)`: `Data/Vehicles` 에 정적 `Weapons` 가 있으면 그것(거치는 무기 없는 차량에만), 없고 `mountedWeaponId` 가 있으면 `{ { Slot = 1, WeaponId } }`.

### 3.6 `BuildUiState` / `ModUiState`
스텁 머리말 참고. 핵심: 모든 표시 문구는 `Config.Strings`, 열기 버튼 자리는 `BuildUiState.openButtonRect(Ui.BuildMenu, 차고 열기 버튼 영역)`(= 군인 '스폰 위치' 버튼 자리, 민간인에게는 비어 있음), 건설 모드 막대 `modeBarRects`(화면 아래 가운데 한 줄), 경보 토스트 줄은 `BaseUiState.toastRects` 재사용, 개조 탭 `tabCompute`(Status 순서 `Installed → Unknown → NoTarget → NoPart → Cooldown → Ready`)·`panelRect`·`tabRects`.

### 3.7 `BuildService` (서버, Priority 88) — `Services/BuildService.luau`
```lua
-- 시그널(모듈 로드 시점에 만든다)
BuildService.Placed: Signal     -- :Connect(function(player: Player, id: string, kind: string, position: Vector3) end)  설치 성공 직후
BuildService.Removed: Signal    -- :Connect(function(id: string, kind: string, ownerUserId: number, reason: string) end)  reason = "Demolished"|"Destroyed"|"OwnerLeft"|"Faction"|"Map"|"Server"
BuildService.Alarmed: Signal    -- :Connect(function(ownerUserId: number, deviceId: string, kind: string, position: Vector3, triggeredBy: Player) end)  경보 발동(알림 전송 직전)
BuildService.Damaged: Signal    -- :Connect(function(id: string, kind: string, applied: number, hpAfter: number, attacker: Player?) end)
BuildService.place(player: Player, kind: any, x: any, z: any, yaw: any): (boolean, string, string?)   -- 리모트와 같은 경로(서버 코드·시험용). 코드 = BuildPlacement.Code
BuildService.remove(player: Player, id: any): (boolean, string)                                          -- 철거(설치자만). 코드 = BuildPlacement.RemoveCode
BuildService.damageStructure(id: string, amount: number, source: { Kind: string, Attacker: Player?, Detail: string? }): number   -- 적용된 HP. 종류·아군 규칙 입구(BuildLedger.damageAllowed)
BuildService.getStructure(id: string): { Id, Kind, OwnerUserId, Hp, MaxHp, Instance: Model, Box }?    -- 복사본
BuildService.getStructures(ownerUserId: number?): { ... }                                                -- Id 순(진단·시험)
BuildService.getSnapshot(player: Player): { Seq, Counts, CooldownEndsAt }?                                -- Build.GetState 응답과 같다
BuildService.clearOwner(ownerUserId: number, reason: string): number                                    -- 시험·내부 정리
BuildService.getCounters(): { Placed, Removed, Rejected: { [Code]: number }, RemoveRejected: { [Code]: number }, Damaged, DamageTotal, Ignored: { [string]: number }, AlarmScans, AlarmChecked, AlarmTriggers, AlarmNotices, AlarmThrottled, AttrWrites, Devices, Structures }   -- D-285
```
- **상태**: 장부 1개, `structures: { [Id]: { Model, Box, Kind, OwnerUserId } }`, 겹침용 격자 1개(맵 건물·기지 구조물은 맵 준비 때 한 번 넣고 건설물은 설치·제거 때 갱신, 칸 크기 `Place.GridCellSize`), 기지 금지 영역 상자·스폰 점 목록(맵 계획에서), 플레이어별 `{ LastPlaceAt, SnapshotSeq, LastNoticeAt }`, 경보 장치 목록(캐시)·`lastTriggerAt[Id]`·`lastPos[Player]`, Heartbeat 누적기 1개(`Alarm.CheckInterval`), Janitor. 맵 재생성(`MapService.Ready(true)`)이면 모든 건설물을 `"Map"` 으로 지우고 격자를 다시 만든다(멱등).
- **설치(`Build.Place` → `place`) — 한 동기 구간(yield 없음), 순서가 계약**: ① 인자 모양(`Validate`) ② `BuildPlacement.precheck`(입력 = `FactionService.getFaction`·`SpawnService.getPhase == "Alive"` ∧ `Humanoid.Health > 0`·`MapService` 계획 있음 ∧ `not SpawnService.isSpawnHeld()`·`LimitCode = BuildLedger.canAdd`·루트–(x,z) 수평 거리) ③ 지면 Raycast(`PlacementProbe`: (x, 루트Y + RayStartHeight, z) 아래로 `RayLength`, `IgnoreWater = false`, 제외 = `PlayerBuilds`·`Vehicles` 폴더·모든 캐릭터; `RaycastResult.Material == Water` → `IsWater`) ④ `footprint(snapYaw(yaw))` + `keepOutHit`(`Debug.Build.IgnoreKeepOut` 이면 건너뜀) + 격자 질의 후 `overlaps(box, 후보, OverlapMargin)` 개수 + (벽만) 캐릭터 루트가 `CharacterClearance` 안이면 겹침 +1 ⑤ `evaluate` ≠ Ok → `Rejected[코드] += 1`·`(false, 코드)` ⑥ `ledger.add` → `ModelFactory.create(Info.AssetId)` → `PivotTo(CFrame(x, groundY + PivotHeight, z) * Angles(0, rad(yaw), 0))`·모든 파트 `Anchored`·경보 장치는 `CanCollide = false`·Attribute `BuildId`("B"..카운터)·`BuildKind`·`OwnerUserId`·`BuildHpRatio`(1)·`Tag.PlayerBuild`·`Parent = Workspace.PlayerBuilds` 마지막 ⑦ 격자 갱신·`LastPlaceAt`·카운터·`Placed:Fire` ⑧ `(true, "Ok", id)`. 모델 생성이 실패하면 장부를 되돌리고 `Failed`. 클라이언트가 보낸 y·크기·HP 는 없다.
- **철거(`Build.Remove`)**: `checkRemove`(입력 `Exists`·`OwnerKey == tostring(UserId)`·수평 거리) → 제거(`"Demolished"`). **정리**: `Players.PlayerRemoving`→`"OwnerLeft"`, `FactionService.FactionChanged(player, new, old, reason)` 에서 `reason == "Left"`(서버 이탈)면 `"OwnerLeft"`, `Switch` 이거나 새 진영이 민간인이 아니면 `"Faction"`(사망은 유지 — `CharacterDied` 를 구독하지 않는다; D-281). 제거 = 모델 `Destroy`·격자·장부·경보 캐시에서 한 번에, `Removed:Fire`.
- **피해**: ① `MonsterService.Attacked(player, origin, direction, range, info)` → 건설물 격자 `queryCircle(origin, range + RangePadding)` 후보 → `StructureMelee.select(Config.Build.Melee, attack, boxes)` → `damageFor(Melee, getStats(player).AttackDamage)` → `damageStructure(..., { Kind = "Melee" })` ② `ProjectileService.Exploded(attacker, position, radius, kind, weaponId, hit, attackerFaction)` → `Config.Build.DamageKinds[kind] ~= true` 이면 무시(방공 포탄·거치 무기·소총), 아니면 가까운 순 `MaxStructuresPerBlast` 개: `distanceToBox`(평면)와 상자 높이 바깥 수직 거리를 합친 3차원 거리 `≤ radius`·`Kind == "Heavy"` 만(D-282)·피해 = `Projectile.explosionDamage(무기 ExplosionFullRadius/EdgeRatio/ExplosionDamage 또는 Blast.Fallback*, distance) × HeavyDamageMultiplier`(`DestructionService.blastStructure` 와 같은 계산). `damageStructure` 입구에서 `ally`(공격자가 설치자 또는 `RelationService.areSameClan`)·종류 규칙으로 걸러 `Ignored[이유]` 카운터. HP 0 → `BuildLedger.remove` + `"Destroyed"`. `Attr.BuildHpRatio` 는 `BaseLedger.quantize(ratio, Publish.RatioStep)` 가 바뀔 때만 쓴다.
- **경보 점검(Heartbeat 누적기 하나, `Alarm.CheckInterval`)**: `AlarmScan` 이 살아 있는 캐릭터(HumanoidRootPart·Humanoid.Health > 0·진영 있음)를 후보로 만든다 — `candidateClass(isMonster = Tag.Monster, isFlying = Attr.MonsterFlying, IgnoreFlyingMonsters)`·`From = lastPos`(없거나 `teleported` 면 현재 위치)·`To` = 현재·`Radius/Reach*` = `Alarm.Candidates[class]`. 후보 경계(`candidateBounds`)를 `SpatialGrid` 임시 격자에 넣고 `AlarmTrigger.scan` 의 `Query` 로 `queryBox` 를 준다. 장치가 없으면 `lastPos` 만 갱신. `Excluded(deviceId, key)` = 설치자 본인 또는 `RelationService.areSameClan`. `Cooldown = Alarm.DeviceCooldown × Debug.Build.AlarmCooldownScale`. 발동한 장치마다 `lastTriggerAt` 기록·`Alarmed:Fire`·알림.
- **알림**: 수신자 = `AlarmTrigger.recipients(설치자, ClanService.getOnlineMembers(ClanService.getActiveClanId(설치자), true) 의 UserId 문자열)`(클랜이 없으면 설치자만) → 수신자별 `notifyDue(LastNoticeAt, now, NotifyMinInterval)` 통과분에 `Net.fireClient(Build.Alarm, 수신자, { DeviceId, Kind, X, Z, ServerTime })`. 소리는 클라이언트가 `Config.Build.Alarm.Sounds` 로 낸다(서버는 소리를 모른다).
- **Net**: `Init` 에서 `Net.onServerInvoke(Build.GetState / Build.Place / Build.Remove, handler)`·`Net.event(Build.Alarm)` 미리 생성. `Build.GetState` 는 민간인·살아 있음·접속이 아니면 nil, 아니면 `getSnapshot`(`Seq` 서버 전역 단조).

### 3.8 `ModService` (서버, Priority 89) — `Services/ModService.luau`
```lua
ModService.Installed: Signal   -- :Connect(function(player: Player, vehicle: Model, modId: string, source: string) end)  설치 확정 직후
ModService.Cleared: Signal     -- :Connect(function(vehicle: Model, modIds: { string }, reason: string) end)  reason = "Despawned"|"Destroyed"
ModService.install(player: Player, vehicle: any, modId: any, option: any): (boolean, string)       -- 리모트와 같은 경로. 코드 = ModRules.Code
ModService.getMods(vehicle: Instance?): { string }                                                  -- registry 순서 복사본(없으면 빈 목록)
ModService.findTarget(player: Player): Model?                                                       -- 가장 가까운 개조 가능 차량(ModRules.pickTarget). 스냅샷·검증이 같은 규칙
ModService.getSnapshot(player: Player): { Seq, Target: Model?, TargetVehicleId: string?, Installed: { [id]: boolean }, CooldownEndsAt: number, OwnedWeapons: { [string]: boolean } }?
ModService.getCounters(): { Installs, Rejected: { [Code]: number }, Consumed, Cleared, CamoSamples, CamoWrites, CamoVehicles, Mounted }
```
- **설치(`Mod.Install(vehicle, modId, option)`) — 한 동기 구간**: ① 인자(`Validate.instanceOf(vehicle, "Model")`·`string`) ② 입력 모으기: `FactionService.getFaction`·`SpawnService`(Alive·Ready)·`VehicleService.getVehicleOf(vehicle) == vehicle`·`getVehicleInfo`(진영·`Default`·`OwnerUserId`·`Alive`)·`getOccupants`(탑승자)·`Humanoid.SeatPart`·루트–`PrimaryPart` 수평 거리·`ModLedger.has`·`ShopService.isUnlocked(player, modId)`·`FarmService.getModCount`·`Owned`(= 거치 허용 무기 4종 중 `ShopService.isUnlocked` 이거나 `WeaponService.getLoadout(player).Slots` 의 `WeaponId` 인 것) ③ `ModRules.check`(`Debug.Mod.FreeInstall` 이면 `NoPart` 만 건너뜀) ≠ Ok → `Rejected[코드] += 1`·`(false, 코드)` ④ 적용(순서가 계약): 효과 적용 → `Source == "Farmed"` 면 `FarmService.consumeMod(player, modId)`(false 면 효과를 되돌리고 `Failed`) → `ModLedger.add` → `Attr.VehicleMods = ModRules.modsAttr` → `LastInstallAt`·카운터·`Installed:Fire` → `(true, "Ok")`. 소모된 파밍 부품은 차량이 사라져도 돌려주지 않는다.
- **효과(`ModRules.effects` 값을 적용)**: 체력 `VehicleService.setHealthScale(vehicle, Effects.HealthScale)` · 속도 `setSpeedScale` · 반사판 `vehicle:SetAttribute(Names.Attr.DetectionScale, Effects.DetectionScale)`(5b `DetectionService` 가 읽는다, 탑승자는 5b 규칙 그대로) · 무기 거치 = `Attr.MountedWeapon = Resolved` + 거치대(`ModelFactory.create(WeaponMount.VisualAsset)` 를 `PrimaryPart` 에 `WeldConstraint` 로 붙임, `CanCollide`·`Massless`, 차량 Model 안에 `Parent`) · 위장막 = 샘플링 대상 등록(아래).
- **위장막 샘플링(Heartbeat 누적기 하나, `Camo.TickInterval`)**: 위장막 차량 항목 `{ Last: Sample?, LastAt, LastPos }` → `CamoSample.pickDue` 가 고른 최대 `MaxPerTick` 대 → 차량 `PrimaryPart` 위치에서 아래로 Raycast(제외 = 차량 Model·캐릭터·`PlayerBuilds`) → `Material == Water` 면 `hit = nil`, 지형이면 `IsTerrain = true`·`workspace.Terrain:GetMaterialColor(result.Material)`, 파트면 `BasePart.Color` → `CamoSample.sample/decide` → `write` 일 때만 `Attr.CamoColor`(Color3)·`CamoMaterial` 를 쓴다. **서버는 파트 색·재질·충돌·게임 효과를 바꾸지 않는다.** 위장막이 설치되면 즉시 한 번 샘플링한다.
- **정리**: `VehicleService.Despawned(vehicle, ownerUserId, reason)`·`Destroyed(vehicle, attacker, ownerUserId)` → `ModLedger.remove(key)`·`Attr.VehicleMods/MountedWeapon/CamoColor/CamoMaterial/DetectionScale` 지움(`nil`)·거치대 `Destroy`·위장막 항목 삭제·`Cleared:Fire`(두 번 와도 안전). 맵 기본 차량의 방치 복귀(같은 인스턴스)는 개조를 유지한다(D-273).
- **Net**: `Init` 에서 `Net.onServerInvoke(Mod.GetState / Mod.Install)`. `Mod.GetState` 는 민간인·살아 있음이 아니면 nil. `getSnapshot`(`Seq` 서버 전역 단조)의 `Target` = `findTarget`.
- **`VehicleWeaponService`(6b, 호출 지점 교체만)**: `weaponsOf(VehiclesData, id)`·`weaponAt(...)` 호출 4곳(`hasTurret`·`ensureVehicle`·`slotViews`·`checkOperator`)을 `VehicleWeapon.weaponsOfMounted/weaponAtMounted(..., vehicle:GetAttribute(Names.Attr.MountedWeapon))` 로 바꾼다(차량 기록 `VehicleRecord` 에 설치 시점의 무기 목록을 저장해 `slotViews` 가 쓴다). 새 발사 경로·새 리모트 없음 — `Vehicle.Fire`·`ProjectileService.spawn`(Kind `Explosion`)·`WeaponRules` 그대로. 설치는 탑승자 없는 차량에만(`RequireEmpty`)이라 `ensureVehicle` 캐시가 낡을 일이 없다.

### 3.9 클라이언트 — `BuildController`(79)·`CamoController`(80)·`Ui/*`
- **`BuildController`**: `Init` 에서 Attribute(`Faction`·`SpawnPhase`)·입력(`F` 메뉴 토글, 건설 모드의 `C` 설치·`T` 회전·`Y` 철거 모드)·정리 연결(대기·서버 통신 금지). `Net.onClientEvent(Build.Alarm)` 는 `Start` 에서 별도 스레드로 연결(10a `FarmController` 와 같다). 민간인·살아 있을 때만 열기 버튼(`BuildUiState.openButtonRect`) 보임. 건설 모드 = 종류 선택 후 로컬 고스트(`BuildGhostView`, 회색 박스, 색 = `ghostCompute`)와 막대(`modeBarRects`: 회전·설치·철거·취소 — **PC 도 같은 버튼을 보이되 키로도 된다**). 고스트 위치 = `ghostPoint`(PC: 마우스 지면 Raycast 점, 터치: 앞 `GhostForward`)·방향 = `rotateYaw`. 설치 = `Net.invokeServer(Build.Place, kind, x, z, yaw)`(pcall, 결과를 메시지로, 곧바로 스냅샷 재조회). 철거 모드 = 조준 Raycast 에서 `Attr.BuildId` 가 있는 조상 Model → `Net.invokeServer(Build.Remove, id)`. 클라이언트는 **y·HP·소유자를 보내지 않는다**. 경보 = `BuildUiState.parseAlarm` 통과분을 토스트(`alarmMessage`)로 올리고 `Config.Build.Alarm.Sounds[Kind].SoundId ~= ""` 이면 로컬 `Sound` 재생(비면 시각만). 진영·단계 변경으로 열기 버튼이 사라지면 건설 모드·창·폴링을 닫는다.
- **`FarmController`/`FarmGarageView`(추가만)**: 차고 창에 탭 두 개(차고 | 개조). 개조 탭이 열리면 열릴 때와 `Mod.Client.SnapshotPollSeconds` 마다 `Net.invokeServer(Mod.GetState)`(pcall, `ModUiState.parseSnapshot`·`acceptSnapshot` 통과분만), 줄의 '설치' → `Net.invokeServer(Mod.Install, Target, modId, option)`(pcall, `(ok, code)` → `Result`, 곧바로 재조회). 무기 거치 줄은 무기 선택 줄(`OptionRows`)에서 고른 무기 상품 ID 를 `option` 으로 보낸다. 파밍 토스트의 앵커 = 건설 열기 버튼 영역(차고 열기 버튼 아래에 건설 버튼이 놓이므로), `Avoid` 에 `BuildController.getToastRects()`(경보 줄)를 더한다(경보가 우선). 새 프롬프트·키는 만들지 않는다(차고 G 키·열기 버튼 그대로).
- **`CamoController`**: 차량 Model 마다 `Attr.CamoColor/CamoMaterial`(+ `VehicleMods` 에 `Mod_Camo`) 변화를 구독해 `CamoSample.paintable` 파트만 로컬로 칠한다(원래 색·재질을 기억했다가 속성이 지워지면 복원, `TweenSeconds` 동안 `lerpColor` 로 보간). 서버 파트는 건드리지 않는다. 스트리밍으로 나타난 차량도 처리, 연결은 Janitor.
- **`VehicleWeaponController`(6b, 추가만)**: `weaponsOf/weaponAt` 호출을 `weaponsOfMounted/weaponAtMounted(..., 차량 Model 의 Attr MountedWeapon)` 로 교체(슬롯 정의·활성 맥락). 포탑 시각 회전은 없다(거치대는 고정 박스 — D-274).
- **창 배타(리뷰 수정)**: 건설 창·건설 모드(막대)와 차고 창은 같은 층(`DisplayOrder` 47)의 가운데 모달이라 한 번에 하나만 연다 — 새로 여는 쪽이 이긴다. `BuildController.openMenu` 는 `ctx.Controllers.FarmController.closeWindow()` 를, `FarmController.openWindow` 는 `ctx.Controllers.BuildController.closeAll()`(창 + 건설 모드 종료)을 먼저 부른다(컨트롤러끼리 `require` 하지 않고 없으면 건너뛴다). 시험: `client_build_garage_exclusive_sim.spec`.
- **경보 소리 정리(리뷰 수정)**: `playAlarmSound` 의 Sound 는 `Ended` 에서 치우는 것에 더해 `Config.Build.Alarm.SoundMaxSeconds`(임시값 10초) 뒤에 `task.delay` 로 남아 있으면 치운다(잘못된 에셋 ID 로 `Ended` 가 오지 않을 때의 누수 방지).
- 배치(겹침 허용 목록을 늘리지 않는다): 열기 버튼 = 차고 열기 버튼 바로 아래(`SpawnChoice` 자리), 건설 모드 막대 = 화면 아래 가운데(`ModeBarBottomMargin` 으로 아래 조작 HUD 를 피함 — 겹치면 값을 조정), 경보 토스트 = `BaseUiState.toastRects(Ui.BuildToast, screen, 건설 열기 버튼, count, { Avoid })`. `client_build_layout_sim` 이 PC 1280x720·터치 360x640·667x375·844x390 에서 열기 버튼·막대·토스트의 `otherHudRects` 및 서로의 겹침을 확인한다. **구현 결과**: PC 는 모두 0, 터치의 건설 모드 막대 ↔ 기존 HUD 는 알려진 한계(7728/17628/13736 px²)로 고정하고 12단계가 0 으로 만든다(D-288).

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Build`(새) | `Structures[종류]{Footprint PivotHeight Hp PostInset?}` `Limits{PerPlayerKind MaxAlarmTotal MaxTotal}` `Place{Cooldown MaxDistance MaxHeightGap RayStartHeight RayLength MinNormalY YawStep OverlapMargin BaseKeepOut SpawnKeepOut GridCellSize RootToFoot CharacterClearance}` `Remove{MaxDistance}` `DamageKinds` `Melee{DamageMultiplier MaxStructuresPerAttack RangePadding}` `Blast{HeavyDamageMultiplier MaxStructuresPerBlast Fallback*}` `Publish{RatioStep}` `Alarm{CheckInterval DeviceCooldown NotifyMinInterval TeleportDistance IgnoreFlyingMonsters Candidates{Human Monster} Sounds}` `Client{OpenKey PlaceKey RotateKey DemolishKey SnapshotPollSeconds ResultClearSeconds ToastSeconds MaxVisible GhostForward GhostSnapSeconds AimRayLength MaxIdLength WaitForChildTimeout}` | logic·server·client(읽음) |
| `Mod`(새) | `Install{Range Cooldown RequireEmpty AllowOthersVehicles TargetFaction}` `Effects{HealthScale SpeedScale DetectionScale}` `WeaponMount{Allowed RequireOwned VisualAsset VisualOffset}` `Camo{SampleInterval ForceInterval MinMoveDistance MaxPerTick TickInterval RayStartHeight RayLength BlendRatio ChangeEpsilon ColorStep DefaultColor FallbackMaterial Materials TweenSeconds}` `Client{SnapshotPollSeconds ResultClearSeconds MaxIdLength WaitForChildTimeout}` | logic·server·client(읽음) |
| `VehicleWeapons` | `VWpn_Mount{Pistol,Smg,Shotgun,Rifle}_T1`(Kind `Explosion`, 직진 탄환 투사체, `PivotOffset` = `Mod.WeaponMount.VisualOffset`) | server·client(읽음) |
| `Ui.BuildMenu`·`Ui.BuildToast`·`Ui.ModTab` | 창·줄·버튼 크기(≥ 44px)·막대·고스트 색 / 토스트 / 탭 | client(자기 구역 값만 조정) |
| `Strings.Build`·`Strings.Mod` | 열기 버튼·종류 이름/설명·결과 문구(코드 → 문구)·경보 문구·방향·개조 탭 문구 | logic·client |
| `Net.RateLimitOverrides` | `Build.GetState/Mod.GetState 1/3`·`Build.Place/Build.Remove 2/4`·`Mod.Install 1/3` | server |
| `Debug.Build`·`Debug.Mod` | `VerboseLog IgnoreKeepOut AlarmCooldownScale` / `VerboseLog FreeInstall` | server |
관계(설계자의 `build_config.spec` 이 검사): 종류 키 = `Data/BuildKinds.List`·`Names.BuildKind` · `Assets/Build` 크기 = `Footprint` · 거치 허용 표 = 민간 무기 4종 ↔ `MountList` 4종·같은 `PivotOffset` · 거치대가 두 민간 차량 지붕 위·좌석 밖 · `DamageKinds` 가 `Config.Destruction.Blast.Kinds` 와 같은 Heavy/Explosion 규칙 · 클라이언트 키가 기존 키와 서로 겹치지 않음 · 결과 문구가 `BuildPlacement.Code`·`RemoveCode`·`ModRules.Code` 를 덮음 · 열기 버튼 크기가 `SpawnChoice` 자리 안 · `BuildToast` 가 `BaseToast` 와 같은 배치 키 · `Debug` 라이브 기본값.

## 5. Names (추가됨)
`Attr`: `BuildId`·`BuildKind`·`BuildHpRatio`(건설물 Model)·`VehicleMods`(차량 Model, 쉼표 문자열)·`MountedWeapon`(차량 Model)·`CamoColor`(Color3)·`CamoMaterial`(string) — 서버(BuildService·ModService)만 쓴다. `Tag.PlayerBuild`. `Folder.PlayerBuilds`. `Remote`: `BuildGetState`·`BuildPlace`·`BuildRemove`·`BuildAlarm`·`ModGetState`·`ModInstall`. `BuildKind`(새 섹션: `Wall PressurePlate Tripwire`). `VehicleWeapon`: `MountPistol/Smg/Shotgun/Rifle`. 기존 `Attr.DetectionScale`·`OwnerUserId`·`VehicleFarmed`·`VehicleSpeedScale` 를 그대로 쓴다.

## 6. 리모트 프로토콜 (모두 `Net` 으로)
| 이름 | 종류·방향 | 인자 → 서버 검증 / 반환 |
|---|---|---|
| `Build.GetState` | RemoteFunction C→S | 인자 없음(있어도 무시) → `{ Seq, Counts: { [kind]: number }, CooldownEndsAt }?`. 접속·민간인·살아 있음이 아니면 nil. 호출 제한 1/3 |
| `Build.Place` | RemoteFunction C→S | `(kind: string ≤ MaxIdLength, x: finite, z: finite, yaw: finite)` → `(ok: boolean, code: string, id: string?)`. 형식이 어긋나면 `(false, "Invalid")`. 모든 판정은 §3.7 순서. 호출 제한 2/4 |
| `Build.Remove` | RemoteFunction C→S | `(id: string ≤ MaxIdLength)` → `(ok, code)`. 설치자만·사거리 `Remove.MaxDistance`. 호출 제한 2/4 |
| `Build.Alarm` | RemoteEvent S→수신자 | `{ DeviceId: string, Kind: string, X: number, Z: number, ServerTime: number }`. 수신자 = 설치자 + 같은 클랜 온라인 멤버, 수신자별 `NotifyMinInterval` 이상 간격. 클라이언트는 형식을 `parseAlarm` 으로 검증 |
| `Mod.GetState` | RemoteFunction C→S | 인자 없음 → `{ Seq, Target: Model?, TargetVehicleId: string?, Installed: { [id]: true }, CooldownEndsAt, OwnedWeapons: { [Wpn id]: true } }?`. 민간인·살아 있음이 아니면 nil. 1/3 |
| `Mod.Install` | RemoteFunction C→S | `(vehicle: Instance(Model), modId: string, option: string?)` → `(ok, code)`. 서버가 차량이 등록된 차량인지·진영·사거리·소유·탑승·부품 보유를 전부 다시 검증(클라이언트의 대상 선택은 참고일 뿐). 1/3 |
**서버가 정하는 것**: 위치의 y·건설물 ID·HP·소유자·쿨다운·개수·경보 발동·수신자·개조 효과·부품 소모. 클라이언트가 보내는 의도는 종류·(x, z, yaw)·철거 ID·차량 참조·개조 ID·무기 선택뿐이다.

## 7. 수명주기·Priority
서버 `BuildService` **88**(`FarmService` 86 뒤 — `ctx.Services` 로 `FactionService`·`SpawnService`·`MapService`·`MonsterService`·`ProjectileService`·`ClanService`·`RelationService` 접근, 없는 서비스는 그 기능만 건너뜀), `ModService` **89**(`VehicleService` 76·`VehicleWeaponService` 78·`FarmService` 86·`ShopService`·`WeaponService`·`FactionService`·`SpawnService`·`MapService`·`DetectionService` 접근). 클라이언트 `BuildController` **79**(`FarmController` 78 뒤)·`CamoController` **80**. `Init`: 시그널은 모듈 로드 시점, 리모트 핸들러·시그널 연결·Heartbeat 누적기 하나(서비스당)·플레이어 상태 생성, **대기 금지**(`profile_write_window` 가 잡는다); 건설물 격자 구성은 `MapService.Ready` 핸들러와 `Start`(이미 준비됨), 멱등. `Init` 을 다시 불러도 연결이 겹치지 않는다(Janitor).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 11(무전) | 영향 없음 |
| 12(모바일) | `Ui.BuildMenu`·`BuildToast`·`ModTab` 최종 배치(열기 버튼은 `SpawnChoice` 자리, 건설 모드 막대 자리 `ModeBarBottomMargin`), 알려진 겹침 정리와 함께 허용치 0 유지 |
| 13(성능) | `BuildService.getCounters()`(`AlarmScans·AlarmChecked`)·경보 장치 ≤ `MaxAlarmTotal`·`ModService.getCounters()`(`CamoSamples`)·위장막 차량당 Raycast 1회/`SampleInterval`·`MaxPerTick`, 건설물 ≤ `MaxTotal`, Heartbeat 누적기 서비스당 1개 |
| 알림 소리 | `Config.Build.Alarm.Sounds[종류].SoundId` 에 `"rbxassetid://…"` 를 넣으면 된다(사용자 확인 목록) |
| 실제 모델 | `Assets/Build` 의 같은 ID 로 `models/<ID>.rbxm` 교체(`PostA/PostB` 파트 이름 유지) |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름)
순수 스펙은 `tests/unit/build/`, 시뮬레이션은 `ServiceWorld({ build = true, mod = true, … })`·`ClientWorld({ build = true, mod = true })`.
| 사양·결정 문장 | 스펙 · 테스트 이름(요지) |
|---|---|
| "건설(민간인만)" / "군대는 건설과 개조를 할 수 없다" | `buildplacement.spec`: `precheck` 순서·경계(거리·쿨다운) / `buildservice_place_sim`: 군인·괴수·죽은 사람·먼 거리·쿨다운 중 거절(장부 불변) |
| "서버 권한: 건설은 서버에서만" | `buildservice_place_sim`·`build_flow_sim`: y·HP·소유자 조작 불가(인자는 종류·x·z·yaw 뿐)·서버 Raycast 지면·`profile_write_window` 통과 |
| 지면·물·경사·겹침·금지 반경·개수 상한 | `buildplacement.spec`: `evaluate` 순서·경계, `overlaps`·`keepOutHit`·`snapYaw` / `buildledger.spec`: 종류별·경보·전체 상한 / `buildservice_place_sim`: 물·경사·기지 곁·스폰 점 곁·겹침·벽 캐릭터 끼임 거절 |
| 철거는 설치자만, 나가거나 진영 바꾸면 전부 제거(사망은 유지) | `buildplacement.spec`: `checkRemove` / `buildservice_lifecycle_sim`: 남의 건설물 철거 거절·이탈·진영 전환 제거·사망 유지·맵 재생성 정리 |
| "벽·경보 장치는 HP, 괴수 근접·중화기만, 소총·방공 포탄·아군 무피해, 부서지면 제거" | `buildledger.spec`: `damage` 클램프·`damageAllowed` / `buildservice_damage_sim`: 근접 부채꼴(`StructureMelee`)·Heavy 폭발 거리 감쇠·Bullet/Explosion 무피해·설치자·같은 클랜 무피해·HP 0 제거·`BuildHpRatio` 스로틀 |
| "밟으면 울리는 감압판 / 지나가면 울리는 트립와이어" | `alarmtrigger.spec`: `plateHit`·`wireHit`(빠르게 달려 지나가도·서 있으면 안 울림·높이 범위·괴수 반경) / `buildservice_alarm_sim`: 틱 사이 통과·설치자·같은 클랜 제외·장치 쿨다운·순간이동 보정·비행 괴수 제외 |
| 점검 비용(전수 비교 금지) | `alarmtrigger.spec`: `scan` 의 `Checked` 가 근처 후보만 / `buildservice_alarm_sim`: 멀리 있는 후보는 질의에 안 잡힘(카운터)·장치 없으면 점검 생략 |
| "경보가 울리면 설치자와 같은 클랜원에게 알림과 소리" | `alarmtrigger.spec`: `recipients`·`notifyDue` / `buildservice_notify_sim`: 설치자 + 같은 클랜 온라인 멤버만·클랜 없으면 설치자만·수신자별 간격 / `client_build_alarm_sim`: 토스트 방향·거리·소리 ID 빈 문자열이면 소리 없음 |
| "차량 개조(민간인만, 대상은 …)" | `modrules.spec`: `check` 순서·경계·`vehicleCheck`·`pickTarget` / `modservice_install_sim`: 군인·괴수·군 차량·남의 소환 차량·탑승 중·먼 거리·이미 설치 거절 |
| 해금 우선·파밍 부품 소모 | `modrules.spec`: `Source` / `modservice_install_sim`: 해금이면 소모 없음·파밍이면 `getModCount` 1 감소·소모 뒤 차량 사라져도 반환 없음 |
| 체력·속도·반사판 효과 | `modrules.spec`: `effects` / `modservice_effects_sim`: `Attr.VehicleMaxHealth`·`VehicleSpeedScale`·`DetectionScale` 값·`DetectionService` 가 거리 줄임(진짜 서비스 사용) |
| 무기 거치(민간인이 얻을 수 있는 무기만) | `vehicleweapon_mounted.spec`: 정적 무기 우선·거치 슬롯 1 / `modservice_mount_sim`: 허용 4종만·미보유 거절·거치 뒤 운전자 `Vehicle.Fire` 로 투사체(`Explosion`)·건물·건설물 무피해·새 리모트 없음 / `client_vehicleweapon_mounted_sim` |
| 위장막(시각 효과만, 주기 샘플링) | `camosample.spec`: `sample`·`decide`·`due`·`pickDue` / `modservice_camo_sim`: 주기·이동 조건·Attribute 만 변경(파트 속성 불변)·물 위 무시 / `client_camo_sim`: 로컬 칠하기·복원 |
| "개조는 그 차량 인스턴스에 붙고, 차량이 사라지면 함께 사라진다" | `modledger.spec`: `remove` 멱등 / `modservice_lifecycle_sim`: `Despawned`·`Destroyed` 정리·거치대·Attribute 지움 |
| 클라이언트(PC·모바일) | `builduistate.spec`·`moduistate.spec`: 파싱 방어·메뉴·고스트·토스트·패널 / `client_build_menu_sim`·`client_build_ghost_sim`·`client_mod_tab_sim`: F 키·터치 버튼·설치 요청·낡은 Seq 무시 / `client_build_layout_sim`: 겹침 0 |
| 변이 시험 | `build_logic_mutation`(검사 순서·경계·swept·가로지름·쿨다운·상한)·`build_server_mutation`·`mod_server_mutation`·`bm_client_mutation` — `tests/support/Mutate` 패턴(`farm_logic_mutation` 참고) |
기존 시험은 모두 그대로 통과해야 한다(설계자가 갱신한 `projectile_config.spec` 두 줄만 예외).

## 10. 결정·위험·미결
### 결정 (`docs/DECISIONS.md` D-267~D-280 에 기록됨 — 사양에 없어 정한 것은 사용자가 바꿀 수 있음)
범위·건설 자원 비용 없음(D-267) · 장부·상한(D-268) · 피해 규칙과 9a 와의 관계(D-269, D-266 ① 답) · 설치 검증(D-270) · 경보 판정(D-271) · 경보 점검 비용·알림·소리 자리표(D-272) · 개조 대상·부품·수명(D-273, D-266 ② 답) · 무기 거치(D-274) · 위장막(D-275) · 효과 연결(D-276) · 건설 UI(D-277) · 개조 탭·토스트 앵커(D-278) · 서비스 구조·수정 파일(D-279) · 설계 기록(D-280).
### 위험
① 거치 무기가 `Explosion` 종류라 차량 상대 피해 배율이 `Bullet` 의 20배(`Config.Vehicle.DamageMultiplier`)·자해 허용(폭발 반경은 작음) — 거치 한 발 피해를 낮게 잡았고 밸런스는 12·13단계(대안: `ProjectileService` 가 `Bullet` 을 받게 하는 6b 변경 — 기존 시험 3곳을 뒤집어야 해서 하지 않음) ② 건설물과 차량·플레이어 겹침은 벽의 캐릭터 끼임만 막는다(차량 위 설치·차량 충돌 피해 없음) ③ 알림 소리는 자리표라 소리 없이 시각 알림만 확인된다 ④ 경보 후보의 `Radius/Reach` 는 괴수 몸 크기를 추정한 값이다(Studio 에서 큰 괴수가 발판을 밟는 판정 확인) ⑤ 위장막 칠하기는 클라이언트가 복제된 서버 파트를 로컬로 바꾸는 것이라 서버 갱신(체력 시각 등)이 색을 덮어쓰는지·`Material` 변경이 Studio 에서 자연스러운지 확인 필요, 이름표(BillboardGui)는 그대로 보인다 ⑥ 새 API(`Terrain:GetMaterialColor` — `roblox.yml` 에 있음·`RaycastResult.Material.Name`·`Color3` Attribute·`WeldConstraint`)는 `apinames` 확인(필요한 이름만 `tools/check/apinames_allow.txt` 에 이유와 함께 추가) ⑦ 맵 기본 차량 개조가 방치 복귀 뒤에도 남아 누구든 개조·재사용 가능(소유자 없음) ⑧ 건설물은 `Workspace.PlayerBuilds` 파트 예산(`MaxTotal` ≤ 300 모델, 트립와이어 3파트)·StreamingEnabled 에서 멀면 클라이언트에 없다(경보는 서버 판정이라 무관, 철거 조준은 가까이서만).
### 미결(이번 단계에서 결정하지 않음)
건설물 영속 저장·건설물 충돌 피해·길 막힘(도로 금지) 규칙·알림 소리 에셋·군 사격에 대한 벽 엄폐 피해·개조 해제/교체·남의 차량 개조 허용·거치 포탑 시각 회전.

## 11. 작업 패키지와 파일 소유권 (겹침 없음)
`Names.luau`·`tools/check/apinames_allow.txt` 는 공용(구현자가 `Edit` 로 자기 항목/이름만 추가, 이유 주석 필수). 통합 단계(오케스트레이터)가 `lune run scripts/check fix` 전체를 돌린다.
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저, bm-logic 과 병렬) | 이 문서 §3.7~§3.9·§9, `tests/support/{ServiceWorld,ClientWorld,FarmWorld,DestructionWorld,VehicleWorld,CombatWorld}`(`opts.farm`·`opts.destruction`·`opts.vehicle` 패턴·머리말), `tests/unit/farm/{farmworld,serviceworld_farm,clientworld_farm}.spec`(패턴), `Services/{MapService,VehicleService,VehicleWeaponService,MonsterService,ProjectileService,ClanService,RelationService,FarmService}`(가짜가 흉내 낼 계약) | `tests/support/{BuildWorld,ModWorld}.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(`opts.build`·`opts.mod` 최소 확장만), `tests/unit/build/{buildworld,modworld,serviceworld_build,clientworld_build}.spec.luau` |
| **bm-logic**(test-support 와 병렬) | 이 문서 §3.1~§3.6, 스텁 8개 + `VehicleWeapon` 스텁 머리말(정본), `Logic/{BaseLedger,StructureMelee,SpatialGrid,FarmLedger,FarmSummon,FarmUiState,BaseUiState,VehicleUiState,Detection,Projectile}`(선례), `Config/{Build,Mod,Strings,Ui,Farm}`, `Data/{BuildKinds,Mods}`, `tests/support/Mutate`, `tests/unit/farm/{farmledger,farmsummon,farmuistate,farm_logic_mutation}.spec`·`tests/unit/base/*logic*`(패턴) | `src/shared/Logic/{BuildLedger,BuildPlacement,AlarmTrigger,ModLedger,ModRules,CamoSample,BuildUiState,ModUiState}.luau`, `src/shared/Logic/VehicleWeapon.luau`(**추가만**), `tests/unit/build/{buildledger,buildplacement,alarmtrigger,modledger,modrules,camosample,builduistate,moduistate,vehicleweapon_mounted,build_logic_mutation}.spec.luau` |
| **build-server**(test-support·bm-logic 뒤) | 이 문서 §3.7·§6·§7, `Services/{BaseService,DestructionService,FarmService,MonsterService,ProjectileService,ClanService,RelationService,FactionService,SpawnService,MapService}`(선례: 서비스 구조·Janitor·카운터·누적기·`Exploded`·`Attacked` 구독), `server/Farm/FarmPlacement`(Raycast 선례), `Logic/{Build*,AlarmTrigger,StructureMelee,SpatialGrid,Projectile,BaseLedger}`(**실제 구현**), `Config/{Build,Debug,Net,Destruction}`, `Assets/Build`, `ModelFactory`, `tests/support/*`, D-267~D-272 | `src/server/Services/BuildService.luau`(새), `src/server/Build/{PlacementProbe,AlarmScan}.luau`(새), `tests/unit/build/{buildservice_place_sim,buildservice_damage_sim,buildservice_lifecycle_sim,buildservice_alarm_sim,buildservice_notify_sim,build_flow_sim,build_server_mutation}.spec.luau` |
| **mod-server**(test-support·bm-logic 뒤, build-server 와 병렬) | 이 문서 §3.8·§6·§7, `Services/{VehicleService,VehicleWeaponService,FarmService,ShopService,WeaponService,DetectionService,FactionService,SpawnService,MapService}`, `server/Vehicle/VehicleBody`, `Logic/{Mod*,CamoSample,VehicleWeapon,Detection}`(**실제 구현**), `Config/{Mod,VehicleWeapons,Debug,Net}`, `Assets/Build`, `tests/support/*`, `tests/unit/projectile/*vehicleweapon*`·`tests/unit/aircraft/vehicleweaponservice_air_sim.spec`(기존 시험이 그대로 통과해야 함), D-273~D-276 | `src/server/Services/ModService.luau`(새), `src/server/Services/VehicleWeaponService.luau`(**호출 지점 교체만**), `tests/unit/build/{modservice_install_sim,modservice_effects_sim,modservice_mount_sim,modservice_camo_sim,modservice_lifecycle_sim,mod_flow_sim,mod_server_mutation}.spec.luau` |
| **bm-client**(test-support·bm-logic 뒤, 서버 패키지와 병렬) | 이 문서 §3.9·§6, `Controllers/{FarmController,BaseController,VehicleController,VehicleWeaponController,SpawnChoiceController,DataController}`·`Ui/{FarmGarageView,FarmToastView,BaseToastView,SpawnChoiceView}`(선례), `Logic/{Build*UiState,ModUiState,CamoSample,FarmUiState,BaseUiState,VehicleUiState,MapLoadingState}`, `Config/{Build,Mod,Ui,Strings,Platform}`, `tests/support/ClientWorld`, `tests/unit/farm/client_*_sim.spec`·`tests/unit/base/client_*_sim.spec`(패턴) | `src/client/Controllers/{BuildController,CamoController}.luau`(새), `src/client/Ui/{BuildMenuView,BuildGhostView,BuildToastView}.luau`(새), `src/client/Controllers/FarmController.luau`·`src/client/Ui/FarmGarageView.luau`·`src/client/Controllers/VehicleWeaponController.luau`(**추가만**), `tests/unit/build/{client_build_menu_sim,client_build_ghost_sim,client_build_alarm_sim,client_build_layout_sim,client_mod_tab_sim,client_camo_sim,client_vehicleweapon_mounted_sim,bm_client_mutation}.spec.luau`, **수정 허용(토스트 앵커·탭 추가로 깨질 때 최소 수정)**: `tests/unit/farm/{client_farm_garage_sim,client_farm_layout_sim,client_farm_toast_sim}.spec.luau` |

## 12. 결과 (통합 단계)
- 게이트 `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build), 테스트 10381개·스펙 406개(10a 이후 +1074개·+37 스펙). 스텁(`error("미구현")`) 잔존 없음, `src/server/Build`(PlacementProbe·AlarmScan)는 Services 폴더 밖이라 서비스 자동 로드에 섞이지 않고 rojo build 통과.
- 패키지 간 일치 확인: 리모트 이름(`Names.Remote.Build*/Mod*`)·`Build.Alarm` 페이로드(`DeviceId·Kind·X·Z·ServerTime`)와 `BuildUiState.parseAlarm`·Attribute 이름(`BuildId·BuildKind·BuildHpRatio·VehicleMods·MountedWeapon·CamoColor·CamoMaterial·DetectionScale`)·서비스 API(`VehicleService.setHealthScale/setSpeedScale/getVehicleInfo/getOccupants/getVehicleOf/Despawned/Destroyed`, `FarmService.getModCount/consumeMod`, `ShopService.isUnlocked`, `WeaponService.getLoadout`, `ClanService.getActiveClanId/getOnlineMembers`, `SpawnService.isSpawnHeld`, `MapService.isReady/Ready`)·Priority(88/89/79/80)·Init(대기 없음)/Start 구분.
- 구현 중 정한 해석은 D-281~D-288 에 기록했다(이탈 사유 `OwnerLeft`, 폭발 3차원 거리, 격자 둘, 정적 자료 재구성, 카운터 추가, 순수 로직 해석, 개조 서버 연결, 터치 막대 겹침 한계).
- 알려진 한계: 건설 모드 막대의 터치 겹침(D-288, 12단계). 가짜 `MapService.setReady(true)` 가 `Ready:Fire()` 를 인자 없이 쏜다(실제는 `Fire(true)`) — `BuildService` 는 `false` 만 실패로 봐서 영향 없음.

## 13. 결과 (마무리 단계)
- **검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 120초). 테스트·스펙 개수는 아래 "테스트 수" 참고. 스텁(`error("미구현")`) 잔존 없음, 리뷰 보류 항목 없음.
- **공개 API 요약(구현된 그대로)**
  - 서버 `BuildService`(Priority 88): 시그널 `Placed`·`Removed`·`Alarmed`·`Damaged`, 함수 `place`·`remove`·`damageStructure`·`getStructure`·`getStructures`·`getSnapshot`·`clearOwner`·`getCounters`. 리모트 `Build.GetState`·`Build.Place`·`Build.Remove`(서버 호출)·`Build.Alarm`(서버 → 수신자). 설치는 한 동기 구간(인자 → `precheck` → 지면 Raycast → `evaluate` → 장부 `add`)이고 클라이언트는 종류·(x, z, yaw)만 보낸다. 피해는 괴수 근접(`MonsterService.Attacked`)과 `Kind == "Heavy"` 폭발뿐이고 아군·소총·방공 포탄·거치 무기는 무피해. 경보는 Heartbeat 누적기 하나가 근처 후보만 격자로 점검한다.
  - 서버 `ModService`(Priority 89): `Installed`·`Cleared` 시그널, `install`·`getMods`·`findTarget`·`getSnapshot`·`getCounters`, 리모트 `Mod.GetState`·`Mod.Install`. 개조 5종 = 체력·속도(`VehicleService.setHealthScale/setSpeedScale`)·반사판(`Attr.DetectionScale`)·무기 거치(`Attr.MountedWeapon` + 거치대, 6b `VehicleWeaponService` 가 `weaponsOfMounted` 로 읽음)·위장막(`Attr.CamoColor/CamoMaterial` 주기 샘플링). 해금이면 부품 소모 없음, 파밍 부품이면 `FarmService.consumeMod` 1 소모.
  - 클라이언트: `BuildController`(79)·`CamoController`(80), `Ui/{BuildMenuView,BuildGhostView,BuildToastView}`, 10a `FarmController`·`FarmGarageView` 에 '개조' 탭, `VehicleWeaponController` 가 거치 무기 인식. 열기 버튼·건설 모드 막대·경보 토스트는 `Config.Ui` 배치를 따른다.
  - 순수 로직(`src/shared/Logic`): `BuildLedger`·`BuildPlacement`·`AlarmTrigger`·`ModLedger`·`ModRules`·`CamoSample`·`BuildUiState`·`ModUiState`, `VehicleWeapon`(`weaponsOfMounted`·`weaponAtMounted` 추가). 서버 보조 `src/server/Build/{PlacementProbe,AlarmScan}`(서비스 아님).
- **리뷰 수정**: 건설 창·건설 모드와 차고 창 배타(D-289), 경보 소리 `Sound` 최대 수명(D-290).
- **테스트 수**: 테스트 10387개·스펙 407개(통합 단계 10381개·406개 이후 최종 게이트 기준).
- **알려진 한계**
  1. 건설 모드 막대의 터치 화면 겹침(D-288, 12단계에서 0 으로).
  2. 전부 가짜 Roblox 환경(`BuildWorld`·`ModWorld`)에서만 시험했다 — 실제 Studio 의 지면 Raycast 와 격자 겹침 판정 정확도, 위장막이 서버 파트 갱신에 덮어써지는지, 거치대 위치(지붕 위인지), 경보 후보 반경(`Config.Build.Alarm.Candidates`) 추정은 사용자가 Studio 에서 확인한다.
  3. 알림 소리 에셋 ID 가 비어 있다(`Config.Build.Alarm.Sounds[종류].SoundId`) — 지금은 시각 알림만.
  4. 건설물·개조는 영속 저장하지 않는다. 맵 기본 차량의 개조는 방치 복귀 뒤에도 남는다(D-273). 거치 무기는 `Explosion` 종류라 차량 상대 피해 배율이 크다(밸런스는 12·13단계).
  5. 가짜 `MapService.setReady(true)` 가 `Ready:Fire()` 를 인자 없이 쏜다(실제는 `Fire(true)`) — `BuildService` 는 `false` 만 실패로 봐서 영향 없음.
- **다음 단계(11, 무전)에 주는 인수인계**: 11단계는 건설·개조를 건드리지 않는다. `ClanService.getChannels(clanId)`·`Config.Clan.ChannelManageOwnerOnly`(D-009, 기본 클랜장만 생성)를 소비한다. 12단계는 `Ui.BuildMenu`·`BuildToast`·`ModTab` 배치와 D-288 겹침을 정리, 13단계는 `BuildService.getCounters()`(`AlarmScans·AlarmChecked`)·`ModService.getCounters()`(`CamoSamples`)·건설물 ≤ `MaxTotal`·Heartbeat 누적기 서비스당 1개를 확인한다. 알림 소리·실제 모델은 `Config.Build.Alarm.Sounds`·`Assets/Build`(`PostA/PostB` 이름 유지)만 바꾸면 된다.
