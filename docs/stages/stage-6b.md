# 6b단계 설계 계약 — 투사체 시스템(서버 권위·폭발 반경 피해·건물 파괴 훅)과 전차 포·미사일 발사기·차량 무기 HUD [6단계 2/3]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-142~D-155**, 그리고 D-014·D-020·D-082~D-141), 이전 계약 `stage-6a.md`(§3.6·§3.7·§8·결과), `stage-4.md`(§3.1·§3.2·§3.7·§8), `stage-5a.md`(§3·§8 괴수 체력·밸런스).
구현자는 자기 소유 파일(§12)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다. 6c(항공 무장)·7(함포)·8(방공)·9(건물 파괴)가 이 단계의 공개 API·시그널·Attribute 에 의존하므로 이름·형식을 바꾸지 않는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/{Projectile,VehicleWeapons}.luau`(새, 값 채움) · `Config/{Net(리모트 4),Strings(VehicleWeapon),Ui(VehicleWeaponHud),Debug(Projectile)}.luau` 추가 키 · `Names.luau` 추가분(Attr 2·Folder 1·Remote 7·`VehicleWeapon` 섹션) · `Data/VehicleWeapons.luau`(새)·`Data/Vehicles.luau`(`Weapons`·`TurretPart`) · `Assets/Vehicles.luau`(전차·발사대 `Turret` 파트) · `Logic/{Projectile,VehicleWeapon,VehicleWeaponHudState}.luau`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다) · `tools/check/apinames_allow.txt`(CFrame 좌표 변환) · `tests/unit/projectile/projectile_config.spec.luau`(통과 중) · 6a 시험 `vehiclerules_misc.spec` 의 `partCount`(3 → 4) 갱신. 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- 군대: "포인트 해금 = 전차, 전투기, 헬리콥터, 미사일 발사기, 구축함, 전함, 항공모함." / 건물 파괴: "괴수 접촉과 중화기(전차/미사일/함포/항공 무장) 피격 시 조각이 떨어져 나간다. 소총은 파괴하지 못한다(9단계)." / "괴수는 체력이 매우 높고 재생도 있어서 인간 수십 명이 중후반 무기로 계속 공격해야 1마리를 잡는다." / "서버 권한: 데미지는 서버에서만 확정." / "PC·모바일 모두 지원, 3D 디자인 추측 금지, 기존 작품 연상 이름 금지."
### 하는 것
(1) 서버 권위 투사체 시스템 `ProjectileService`(시뮬레이션·충돌 선분·폭발 반경 거리 감쇠 피해·상한·`Exploded` 훅) (2) 차량 무기 `VehicleWeaponService`(운전자 발사·재장전·조준·포탑 각도·차량별 탄약) — 전차 포·미사일 발사기 (3) 클라이언트 투사체·폭발 표시, 포탑 회전, 차량 무기 입력(PC·모바일)과 HUD (4) 데이터·Config·에셋(`Turret`)·순수 로직 3개.
### 하지 않는 것
항공 차량·항공 무장(6c) · 함선·함포(7) · 방공(8) · 건물 파괴(9 — `Exploded` 신호만) · 승객 사격·개조 무기(10) · 탄약 보급 · 소리 · 지연 보상 · 폭 있는 충돌 · 차량 피해 포인트(6a D-134). 상세 D-154.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/ProjectileWorld.luau`(새), `ServiceWorld`·`ClientWorld`·`VehicleWorld`(`opts.projectile` 최소 확장) | 시험 지원 | 가짜 `workspace:Raycast`(선분)·`GetPartBoundsInRadius`·`OverlapParams`·폭발 대상 캐릭터/차량·카메라 조준·`Projectile.*` 리모트 기록·차량 포탑 파트 | test-support |
| `Logic/Projectile` | 순수 | 궤적·진행(선분)·발사 검증·상한·폭발 감쇠·박스 거리·대상 중복 제거·수신자·고각 보정·폭발 시각 | projectile-logic |
| `Logic/VehicleWeapon` | 순수 | 슬롯 조회·운전자 게이팅·seq·포탑 가동 범위 자르기·포구·투사체 정의·각도 접근·지속 DPS | projectile-logic |
| `Logic/VehicleWeaponHudState` | 순수 | HUD 문구·탄약·재장전·조준선·버튼 활성·PC 안내·배치(겹침) | projectile-logic |
| `Services/ProjectileService`(77) | Roblox(서버) | `spawn`·Heartbeat 시뮬레이션·Raycast·폭발·`Exploded`·상한·Fx 전송 | projectile-server |
| `Services/VehicleWeaponService`(78) | Roblox(서버) | `Vehicle.Fire/Reload/Aim/WeaponGetState`·차량별 탄약(`WeaponRules`)·포탑 Attribute·스냅샷 | projectile-server |
| `Services/CombatService`(**추가만**) | Roblox(서버) | `canDamage`(예행 판정) | projectile-server |
| `Controllers/ProjectileController`(70)·`Ui/ProjectileFx` | Roblox(클라) | `Projectile.Spawned/Ended` 수신, 투사체·폭발 파트 표시, `spawnLocal` | projectile-client |
| `Controllers/VehicleWeaponController`(71)·`Ui/VehicleWeaponHudView`·`Ui/VehicleTurretRig` | Roblox(클라) | 운전석 감지·무기 상태·입력·조준·예측·HUD·포탑 회전 | projectile-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`.

### 3.1~3.3 순수 모듈 — **규칙은 스텁 머리말·주석이 계약**(경계 포함 여부·검사 순서·코드 값). 요점
- **`Projectile`**: 궤적 `Origin + V·t + ½(0,-G,0)t²`(서버·클라이언트 공용). `advance(spec, state, dt, maxStep) → (State, from, to, ended?)` — 수명·사거리에서 선분을 잘라 `"Lifetime"`/`"Range"`(사거리 우선). `validate`→`Ok|Invalid`, `checkCaps`→`Ok|TotalCap|OwnerCap`. `explosionFactor`(전량 반경 안 1 → 반경 가장자리 `EdgeRatio`, 밖 0)·`boxDistance`(파트 로컬 점 → 상자 최단 거리)·`pickTargets`(Key 중복 제거·거리순·상한). `flightTime`·`fxRecipients`(궤적 표본 점 중 하나라도 반경 안)·`nearPoint`. `launchDirection`(낮은 곡선 고각 해, 닿지 못하면 45° + `reachable=false`). `explosionVisual`(폭발 구 크기·투명도).
- **`VehicleWeapon`**: `weaponsOf/weaponAt`(Data/Vehicles 슬롯), `checkOperator` 순서 `NotInVehicle → NotDriver → VehicleDestroyed → NoWeapon → Ok`, `acceptSeq`, `anglesOf/dirOf`(yaw 0 = 앞·양수 = 오른쪽, pitch 양수 = 위), `clampAim(mount, 로컬 방향) → { Dir, Yaw, Pitch, Clamped }`, `muzzleLocal`, `projectileSpec(wcfg, 원점, 방향)`, `approachAngle`·`angleChanged`(방위 최단 호), `cycleDps`(밸런스 스펙용), `slotView`.
- **`VehicleWeaponHudState`**: `compute(HudInput) → HudViewModel`(보임 = 운전자 ∧ 무기 있음, 탄약·재장전·조준선 벌어짐·한계 표시·버튼 활성·PC 안내), `layout(Config.Ui, screen, isTouch, avoid) → HudLayout`(터치 발사/재장전 ≥ 100px·점프/스틱과 절대 겹치지 않음·서로 겹치지 않음).

### 3.4 `ProjectileService` (서버, Priority 77) — `Services/ProjectileService.luau`
```lua
-- 시그널: 모듈 로드 시점에 만든다(다른 서비스가 Init 에서 바로 :Connect)
ProjectileService.Exploded: Signal  -- :Connect(function(attacker: Player?, position: Vector3, radius: number, kind: string, weaponId: string, hitInstance: Instance?, attackerFaction: string?) end)
                                    -- 폭발마다 한 번, 피해(applyDamage) 처리가 끝난 뒤. 9단계 건물 파괴 훅(6b 는 건물에 아무것도 하지 않는다). hitInstance = 맞은 파트(수명·사거리 종료면 nil)
ProjectileService.spawn(req: SpawnRequest): (number?, string)   -- (Id | nil, "Ok"|"Invalid"|"TotalCap"|"OwnerCap"|"NotReady"). 동기·yield 없음
ProjectileService.getLiveCount(ownerKey: any?): number          -- 전체(nil) 또는 그 발사자(Player 또는 문자열 키)의 살아 있는 투사체 수
ProjectileService.getCounters(): { Spawned: number, SpawnRejected: { [string]: number }, Live: number, Exploded: number, ExplodedBy: { Hit: number, Lifetime: number, Range: number }, Targets: number, PassThrough: number, Dropped: number }
```
```lua
SpawnRequest = {
  Attacker: Player?, AttackerFaction: string?,   -- Attacker 가 있으면 서버가 FactionService 로 진영을 다시 읽는다. 둘 다 없으면 "Invalid"(Heavy/Explosion 은 AllowNoAttacker 가 아님)
  WeaponId: string,                               -- 1~64 자 문자열(Source·Fx 표시용, 차량 무기면 Names.VehicleWeapon 값)
  Kind: string,                                   -- "Heavy" | "Explosion" (그 밖은 "Invalid")
  Origin: Vector3, Velocity: Vector3,             -- 속도 크기 = 탄속. 원점은 호출자(서비스)가 정한다 — 이 API 는 클라이언트 값을 받지 않는다
  Gravity: number, Lifetime: number, MaxRange: number,
  Explosion: { Radius: number, FullRadius: number, EdgeRatio: number, Damage: number },
  IgnoreInstances: { Instance }?,                 -- 충돌·폭발 대상에서 뺄 것(발사자 차량 Model·그 탑승자 캐릭터 등)
  FireSeq: number?,                               -- 발사자 로컬 표시가 Ended 와 짝을 짓는 번호(Vehicle.Fire 의 seq)
  OwnerKey: string?,                              -- Attacker 가 없을 때 발사자별 상한 키(기본 AttackerFaction)
}
```
- **상태**: `live: { [number]: ProjectileRecord }`(Id 오름차순 순회 — `Id` 는 서버 전역 단조), 레코드 = `{ Id, Spec(Projectile.Spec), State, Attacker, AttackerFaction, WeaponId, Kind, Ignore: {Instance}, PassCount, FireSeq, Recipients: { Player }, OwnerKey }`. 소유 수는 `OwnerKey` 로 센다. `Janitor` 로 연결 관리, `Init` 재호출에도 겹치지 않음.
- **`spawn` 순서(동기)**: ① `Projectile.validate(Config.Projectile.Limits, spec)`(원점·속도를 `{x,y,z}` 로 바꿔 넘긴다. `Kind`·`WeaponId` 도 검사) ② `checkCaps`(소유 수) ③ 레코드 등록·카운터 ④ `Projectile.Spawned` 전송: 모든 플레이어 루트 위치로 `Projectile.fxRecipients(spec, positions, Fx.Radius, Fx.PathSamples)` — **Attacker 본인은 제외**(로컬 즉시 표시), 레코드에 수신자 저장 ⑤ `(Id, "Ok")`. `MapService`/`CombatService` 가 없으면(시험 세계) 폭발 피해만 건너뛴다.
- **Heartbeat 한 곳**: 레코드마다(최대 `Step.MaxProjectilesPerStep`, 남은 것은 다음 프레임) `Projectile.advance(spec, state, dt, Step.MaxStepSeconds)` → 선분 `[from,to]` 를 Raycast(`RaycastParams`: Exclude = `Ignore` + 통과한 대상, `IgnoreWater = Collision.IgnoreWater`). 맞았으면: 맞은 파트 → 캐릭터 Model(Humanoid) 또는 `VehicleService.getVehicleOf` → `CombatService.canDamage({ Attacker, AttackerFaction, Victim, Kind })` 가 false 이면 그 Model 을 필터에 더해 같은 선분을 다시 쏜다(레코드당 `Collision.MaxPassThrough` 회까지, 초과하면 거기서 폭발) — 4단계 `firePellet` 과 같은 규칙. 데미지 가능 대상·세계 파트·지형이면 `result.Position` 에서 폭발(`hitInstance = result.Instance`). 안 맞고 `ended ~= nil` 이면 `to` 에서 폭발. 폭발은 프레임당 `Step.MaxExplosionsPerStep` 건까지(나머지는 다음 프레임).
- **폭발(`explode`)**: `OverlapParams`(Exclude = 빈 목록, `MaxParts = Explosion.MaxParts`) + `workspace:GetPartBoundsInRadius(위치, Radius, params)` → 파트마다 대상 해석: 캐릭터 Model(`Humanoid.Health > 0`; `Explosion.ExcludeSeated` 이면 `SeatPart ~= nil` 인 캐릭터 제외; `Ignore` 에 든 것 제외) 또는 차량 Model(`VehicleService.getVehicleOf`, `Ignore` 에 든 것 제외). 후보 `{ Key = Model, Distance = Projectile.boxDistance(part.CFrame:PointToObjectSpace(위치), part.Size / 2) }` → `pickTargets(후보, Radius, Explosion.MaxTargets)` → 대상마다 `amount = Projectile.explosionDamage(ecfg, Damage, Distance)`, `amount >= Explosion.MinDamage` 이면 `CombatService.applyDamage({ Attacker, AttackerFaction, Victim = Model, Amount = amount, Kind, HitPos = 위치, Source = WeaponId })`(플레이어 캐릭터 Model 도 그대로 — applyDamage 가 Player 로 되돌린다). 결과는 카운터만. 그다음 `Projectile.Ended` 전송(Spawned 받은 사람 + `Projectile.nearPoint(위치, positions, Fx.EndRadius)` + Attacker 본인, 중복 제거), 레코드 삭제, `Exploded:Fire`.
- **정리**: `Players.PlayerRemoving` → 그 플레이어(Attacker)의 레코드 조용히 삭제(`Dropped += 1`, 이벤트 없음 — 클라이언트는 `EndGraceSeconds` 뒤 스스로 지운다). 시그널·연결은 Janitor.

### 3.5 `VehicleWeaponService` (서버, Priority 78) — `Services/VehicleWeaponService.luau`
```lua
VehicleWeaponService.Fired: Signal      -- :Connect(function(player: Player, vehicle: Model, weaponId: string, projectileId: number) end)  발사 확정(투사체 spawn 성공) 뒤
VehicleWeaponService.getWeaponState(vehicle: Instance?): { SlotView }?      -- 그 차량의 슬롯 상태(WeaponRules 반영, 복사본). 무기 없는 차량·모르는 차량은 nil
VehicleWeaponService.getSnapshot(player: Player): WeaponSnapshot?           -- 그 플레이어가 운전 중인 차량의 스냅샷. 운전 중이 아니면 nil
VehicleWeaponService.getCounters(): { Shots: number, Rejected: { [string]: number }, Reloads: number, AimUpdates: number, States: number }
```
`WeaponSnapshot = { Seq: number(플레이어별 단조), VehicleId: string, LastFireSeq: number, Slots: { SlotView }, ServerTime: number }`, `SlotView = { WeaponId, Mag, Reserve, ReloadEndsAt: number? }`(`VehicleWeapon.slotView`).
- **상태**: `vehicles: { [Model]: { Slots: { [number]: WeaponRules.Slot }, Dirty: boolean } }`(차량에 붙는다 — D-147; 처음 운전자가 앉을 때(`VehicleService.Entered`, role Driver) 만들고 `VehicleService.Despawned` 에서 지운다. 슬롯 = `VehicleWeapon.weaponsOf` 순서, `WeaponRules.newSlot(Config.VehicleWeapons[id], id, now)` + `onEquip`(`EquipTime`)), `players: { [Player]: { LastFireSeq: number, LastAimAt: number, SnapshotSeq: number, LastSentAt: number, LastLogAt: { [string]: number } } }`. 연결은 Janitor, Heartbeat 하나(`Vehicle.TickInterval` 누적기: 재장전 완료 반영·`AutoReloadWhenEmpty` 자동 재장전·더러워진 차량의 운전자에게 스냅샷 `StateSendInterval` 이상 간격으로 전송).
- **`Vehicle.Fire(slot, direction, clientTime, seq)`** — 한 동기 구간, 순서가 계약(D-146): ① `player.Parent == Players` ∧ record ② `VehicleWeapon.acceptSeq(LastFireSeq, seq, MaxFireSeqGap)` 아니면 `BadSeq`(이후 `LastFireSeq = seq`) ③ 생존·진영·스폰 게이트(`SpawnService.getPhase == "Alive"`, `isSpawnHeld()` 아님, `Humanoid.Health > 0`) 아니면 `NotAlive` ④ 좌석: `humanoid.SeatPart` → `VehicleService.getVehicleOf` → `getSeats` 에서 역할 → `VehicleWeapon.checkOperator({ SeatRole, VehicleAlive = getVehicleInfo.Alive, WeaponId = weaponAt(Data/Vehicles, VehicleId, slot), DriverOnly })` ≠ Ok 이면 그 코드로 거절 ⑤ `|clientTime - now| <= Config.Combat.MaxClientTimeSkew` 아니면 `BadTime`, `Ballistics.validDirection(방향, Config.Combat.DirectionLengthTolerance)` 아니면 `BadDirection` ⑥ `WeaponRules.tryFire(wcfg, slot, now, Config.Combat.FireIntervalTolerance)` ≠ Ok 이면 그 코드(`NoAmmo`·`Reloading`·`NotReady`·`TooSoon`)로 거절(새 slot 의 시간 경과는 반영) ⑦ 방향을 차체 로컬로(`Primary.CFrame:VectorToObjectSpace`) `VehicleWeapon.clampAim(mount, …)` → `Dir`/`Yaw`/`Pitch` ⑧ 서버 원점 = `Primary.CFrame:PointToWorldSpace(VehicleWeapon.muzzleLocal(mount, Dir))`(그 뒤 회전축 `PivotOffset` → 포구 선분을 `workspace:Raycast`(Exclude = 차량·탑승자 캐릭터)로 한 번 쏴서 막히면 회전축을 원점으로 쓴다 — 얇은 벽 너머 사격 차단, 4단계 `muzzleOriginChecked` 와 같은 규칙), 월드 방향 = `VectorToWorldSpace(Dir)` 에 퍼짐(`Ballistics.currentSpread(wcfg, WeaponRules.currentBloom(...), false)` → `Ballistics.sampleCone`, `Random` 한 개) ⑨ `ProjectileService.spawn({ Attacker = player, WeaponId, Kind = wcfg.Kind, Origin, Velocity = VehicleWeapon.projectileSpec 의 속도, … , IgnoreInstances = { 차량 Model, 모든 탑승자 캐릭터 }, FireSeq = seq })` — 실패(코드 ≠ Ok)면 ⑥ 의 소비를 되돌려(소비 전 slot 유지) 그 코드로 거절 ⑩ 성공: slot 확정(`Debug.Projectile.ForceUnlimitedAmmo` 이면 `Mag` 를 줄이지 않음), `AutoReloadWhenEmpty ∧ WeaponRules.needsAutoReload` 면 `startReload`, 차량 `Dirty`, 포탑 Attribute 갱신(⑪), `Fired:Fire`. 거절은 응답 없이 카운터 `Rejected[코드]` + `SuspicionLogInterval` 마다 `Log.warn`.
- **`Vehicle.Aim(direction)`**: 운전석 탑승 중(위 ④ 중 `SeatRole`·`DriverOnly`)이고 그 차량의 슬롯 1 무기 `Data/VehicleWeapons.Turret == true` 이며 `now - LastAimAt >= AimSendIntervalMin`(아니면 버림)·`Ballistics.validDirection` 통과일 때만: `clampAim` → Attribute `TurretYaw`/`TurretPitch` 를 `VehicleWeapon.angleChanged/차이 > TurretAttrEpsilon` 일 때만 쓴다(`AimUpdates += 1`). 발사(⑩)도 같은 Attribute 를 갱신한다. 차량이 만들어질 때 Attribute 는 0/0 으로 둔다(`VehicleWeaponService` 가 처음 `Entered` 때 또는 차량 생성 감지 때).
- **`Vehicle.Reload(slot)`**: 운전자 ∧ 차량 생존 ∧ 슬롯 있음일 때 `WeaponRules.startReload`(`Full`/`NoReserve`/`Reloading` 은 조용히 무시, 카운터 `Reloads`). **`Vehicle.WeaponGetState`**: `getSnapshot(player)`(없으면 nil). 스냅샷 `Vehicle.WeaponState` 는 운전석에 앉을 때·재장전 시작/완료·발사 뒤(최소 간격)·`WeaponGetState` 응답과 같은 형식이고 **현재 운전자에게만** 보낸다. 운전자가 내리면 더 이상 보내지 않는다(차량 상태·재장전은 유지).
- **Init**: `Net.onServerEvent(VehicleFire, handler, validate)`(`Validate.integer(slot, 1, #최대 슬롯)`·`vector3`·`finite`·`integer(seq, 1)`)·`VehicleReload`(`integer(slot, 1)`)·`VehicleAim`(`vector3`), `Net.onServerInvoke(VehicleWeaponGetState, …)`, `Net.event(VehicleWeaponState)`. `VehicleService.Entered/Exited/Despawned/Destroyed`·`Players.PlayerRemoving` 연결. 대기 금지.

### 3.6 `CombatService` 추가 — **추가만, 기존 시험·동작 불변**(소유 = projectile-server, 4단계 파일)
`CombatService.canDamage(req: { Attacker: Player?, AttackerFaction: string?, Victim: Instance, Kind: string }): boolean` — `applyDamage` ①~③(형식·차량 분기·피해자 조회·`DamageRules.decide`: 피아·클랜·자해·종류·생존)의 **예행 판정**: 상태를 바꾸지 않고(킬 크레딧·시그널·체력·포인트 없음) `Applied` 가 될 수 있으면 true. 피해량 0(`NoEffect`)은 보지 않는다. 피해자 = `Player`·캐릭터 Model(Humanoid)·더미·차량 Model(`getDamageContext`) 모두. 시험: 같은 입력에서 `canDamage == true` ⇔ `applyDamage` 결과 `Code` 가 `Invalid`/`NoHumanoid`/`VictimDead`/`SelfBlocked`/`NoAttacker`/`NotAllowed` 가 아님(비교 스펙 `combatservice_candamage_sim`). 그 밖의 `CombatService` 동작은 바꾸지 않는다(`applyDamage` 는 이미 `Heavy`/`Explosion`·차량·킬 크레딧·포인트를 다룬다).

### 3.7 클라이언트
- **`Controllers/ProjectileController`**(70): `Init` 에서 `Ui/ProjectileFx`(폴더 `Workspace/ProjectileFx`, `Names.Folder.ProjectileFx`, 복제 안 됨)와 Janitor·Heartbeat(투사체가 있는 동안만) 준비, **`Start` 에서** `Net.onClientEvent(ProjectileSpawned/Ended)`(대기 규칙). 공개: `ProjectileController.spawnLocal(info: { Seq: number, WeaponId: string, Origin: Vector3, Velocity: Vector3, Gravity: number, Lifetime: number })`(발사자 로컬 즉시 표시, `Seq` 로 짝), `ProjectileController.getFx(): ProjectileFx.Fx?`, `ProjectileController.getLiveCount(): number`. 수신 `Spawned` = `{ Id, WeaponId, Origin, Velocity, Gravity, Lifetime, ServerTime }`: 형식 검증(유한 벡터·숫자, 비정상이면 버림) 뒤 `Config.VehicleWeapons[WeaponId]`(없으면 `Config.Projectile.Client` 기본 표시)로 파트 생성, 매 프레임 `Projectile.positionAt(spec, workspace:GetServerTimeNow() - ServerTime)`(음수 경과는 0)로 `CFrame.lookAt`, 상한 `Client.MaxLiveProjectiles`(넘으면 가장 오래된 것 삭제), `Lifetime + EndGraceSeconds` 뒤 자동 삭제. 수신 `Ended` = `{ Id, Position, Radius, WeaponId, FireSeq? }`: `Id` 또는(발사자 본인) `FireSeq` 로 짝을 찾아 삭제하고 `Position`/`Radius` 로 폭발 구(`Projectile.explosionVisual`, `Client.ExplosionLifetime`, 상한 `MaxLiveExplosions`)를 낸다. 짝이 없어도(스트리밍·늦은 도착) 폭발만 낸다. 4단계 `CombatFx` 풀 방식을 따른다(디자인 추측 금지: 회색·밝은색 단순 `Part`·`Ball`).
- **`Controllers/VehicleWeaponController`**(71): `Init` 에서 Humanoid/`SeatPart`/Attribute 구독·입력·Heartbeat·View 준비(대기 금지, `PlayerGui` 가 없으면 `Start` 가 기다려 만든다), **`Start` 에서** `Net.onClientEvent(VehicleWeaponState)` 와 첫 `Net.invokeServer(VehicleWeaponGetState)`. **활성 조건** = 내 `Humanoid.SeatPart` 가 좌석 ∧ 그 조상 Model 에 `Tag.Vehicle` ∧ `Data/Vehicles.Info[VehicleId].Weapons` 가 있음 ∧ `VehicleWeaponHudState` 의 보임(운전자). 활성이 되면 상태 조회(실패하면 `StateRetrySeconds` 뒤 재시도), 비활성이면 입력·Heartbeat·HUD 를 끈다(탑승 중에만 Heartbeat 하나 — `Heartbeat` 연결 수 시험 대상). **상태**: 슬롯 = 서버 스냅샷(`Seq` 낡으면 버림)을 `WeaponRules.Slot` 으로 복원 + 4단계 `CombatController` 와 같은 예측(`WeaponRules.tryFire(.., Client.FireTolerance)`·`startReload`·자동 재장전, 표시 탄창 = 서버 탄창 - `LastFireSeq` 이후 미확인 발사 수). **입력**: PC 마우스 왼쪽 누름 = 발사 시작(`Auto` 는 Heartbeat 가 이어서, `Semi` 는 클릭마다 한 번), 떼면 중지, `R` = 재장전(`Net.fireServer(VehicleReload, 1)` + 로컬 예측), `gameProcessed`·`GetFocusedTextBox()` 가 있으면 무시, 활성이 아니면 무시. 터치: View 의 `FirePressed/FireReleased/ReloadPressed`. **조준**(Heartbeat, 발사·`Vehicle.Aim` 공용): 화면 가운데 `ViewportPointToRay` → `workspace:Raycast`(제외 = 내 캐릭터·내 차량·**같은 차량 좌석의 모든 탑승자 캐릭터**(`Seat.Occupant.Parent` — 승객 캐릭터는 차량 Model 의 자식이 아니라 별도 Model 이라 빼지 않으면 운전석 뒤 승객 몸이 레이를 막는다. 서버도 모든 탑승자를 `IgnoreInstances` 에 넣는다), 최대 `Client.AimMaxDistance`)로 목표 지점 → 포구 추정(차체 `PrimaryPart.CFrame` × `Mount.PivotOffset` + 방향 × `MuzzleLength`) → 방향 = `Gravity > 0` 이면 `Projectile.launchDirection(Speed, Gravity, 포구, 목표)`, 아니면 포구→목표 → 차체 로컬로 바꿔 `VehicleWeapon.clampAim`(→ `AimLimited = Clamped`) → 월드 방향. 발사 = `Net.fireServer(VehicleFire, 1, 방향, serverNow, seq)`(seq 는 컨트롤러 수명 동안 단조 증가), `ProjectileController.spawnLocal`(포구 추정에서 `Projectile.Speed` 로), 로컬 섬광, `Client.RecoilEnabled` 면 카메라 반동(4단계 `CombatController` 방식). `Vehicle.Aim` 은 `Client.AimSendInterval` 마다 방향이 바뀌었을 때만. **포탑 시각**: 운전자 본인은 로컬 조준 결과(`Yaw`/`Pitch`)를 즉시 `VehicleTurretRig` 에 적용, 다른 차량은 Attribute `TurretYaw/TurretPitch`(변경 신호)를 목표로 `Client.TurretTurnRate` 로 `VehicleWeapon.approachAngle`(고각은 선형)해 따라간다 — `Tag.Vehicle` 추가/제거(`CollectionService:GetInstanceAddedSignal/RemovedSignal`)로 `Data/Vehicles.Info[VehicleId].TurretPart` 가 있는 차량마다 Rig 를 붙이고 떼며, Rig 는 목표에 닿으면 Heartbeat 에서 빠진다. **HUD**: `VehicleWeaponHudState.compute`/`layout`(avoid = 6a 운전 HUD 와 같은 구성: `VehicleUiState.hudLayout(Config.Ui, screen, reserves, otherHudRects + openButtonRect)` 의 `Status`·`Exit` + `MapLoadingState.otherHudRects` + `VehicleUiState.openButtonRect`) → `VehicleWeaponHudView:Render/SetLayout`. 4단계 `CombatController` 는 탑승 중 숨는다(6a) — 수정하지 않는다.
- **`Ui/VehicleWeaponHudView.new({ Parent, Config }) → View`**: `ScreenGui "VehicleWeaponHud"`(`ResetOnSpawn = false`, `DisplayOrder = Ui.VehicleWeaponHud.DisplayOrder`, `UIScale = Config.Platform` 배율, 사양 PC·모바일), 조준선(4팔·벌어짐·한계 색)·재장전 막대·무기 이름/탄약/상태 패널·PC 안내·한계 문구·터치 발사(`TouchFireSize`, `Active = true`)/재장전 버튼(≥ 100px). `View:Render(vm)`·`View:SetLayout(screen, isTouch, avoid)`·`View:Destroy()`, 신호 `FirePressed`·`FireReleased`·`ReloadPressed`. 배치는 `VehicleWeaponHudState.layout`.
- **`Ui/VehicleTurretRig`**: `VehicleTurretRig.attach(vehicle: Model, partName: string, pivotCFrame)` → `{ SetTarget(yaw, pitch), Step(dt, turnRate): boolean(아직 도는 중), Current(): (number, number), Destroy() }`. 포탑 파트의 `WeldConstraint`(Placeholder 가 몸체에 붙인 것)를 **로컬에서** 지우고 `Motor6D`(`Part0 = Body`, `Part1 = 포탑 파트`, `C0 = 몸체 기준 포탑 CFrame`, `Transform = Angles(pitch, -yaw, 0)` 식 — 방위 양수 = 오른쪽 = Roblox 의 -Y 회전)로 대체한다. `Destroy` 는 원래 용접을 되돌릴 수 없으므로(복제본이라 스트림 재진입 때 원상) 로컬 Motor6D 만 지운다. 포탑 파트가 스트리밍에 없으면 건너뛰고 나중에 `ChildAdded`/`WaitForChild(타임아웃)` 로 붙인다.
- **`Ui/ProjectileFx`**: `ProjectileFx.new({ Config }) → Fx`, `Fx:Spawn(weaponId) → handle(파트)`·`Fx:Move(handle, cframe)`·`Fx:Remove(handle)`·`Fx:Explode(position, radius, age 갱신은 Fx:Step(dt))`·`Fx:Flash(position)`·`Fx:LiveProjectiles()`·`Fx:LiveExplosions()`·`Fx:Destroy()`.

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Projectile`(새) | `Limits{MaxTotal MaxPerOwner MaxSpeed MaxGravity MaxLifetime MaxRange MaxExplosionRadius MaxExplosionDamage MaxCoordinate}` `Step{MaxStepSeconds MaxProjectilesPerStep MaxExplosionsPerStep}` `Collision{MaxPassThrough IgnoreWater}` `Explosion{MaxParts MaxTargets MinDamage ExcludeSeated}` `Fx{Radius PathSamples EndRadius}` `Vehicle{TickInterval StateSendInterval AutoReloadWhenEmpty DriverOnly AimSendIntervalMin TurretAttrEpsilon MaxFireSeqGap SuspicionLogInterval}` `Client{AimMaxDistance AimSendInterval TurretTurnRate StateRetrySeconds WaitForChildTimeout FireTolerance MaxLiveProjectiles EndGraceSeconds MaxLiveExplosions ExplosionLifetime ExplosionStartScale ExplosionColor ExplosionTransparency FlashSize FlashLifetime FlashColor RecoilEnabled RecoilPitch RecoilRecoverPerSecond}` `BalanceTarget{Units FewUnits Faction HitRatio[무기 ID]}` | logic(읽음)·server·client·logic(밸런스) |
| `VehicleWeapons`(새) | 키 = 무기 ID: `FireMode RoundsPerMinute MagazineSize ReserveAmmo ReloadTime EquipTime Spread MovingSpreadAdd SpreadPerShot SpreadRecoverPerSecond MaxSpread`(= `WeaponRules.WeaponCfg` 가 읽는 키) `Kind` `Projectile{Speed Gravity Lifetime MaxRange ExplosionRadius ExplosionFullRadius ExplosionEdgeRatio ExplosionDamage}` `Mount{PivotOffset MuzzleLength YawMin YawMax PitchMin PitchMax}` `VisualSize VisualColor` | logic·server·client |
| `Ui.VehicleWeaponHud` | 표시 순서 42·조준선·탄약 패널·재장전 막대·한계 문구·PC 안내·터치 버튼(≥ 100px)·색·글자 | client(자기 구역 값만 조정) |
| `Strings.VehicleWeapon` | `Names[무기 ID] Ammo Reloading Empty AimLimit FireButton ReloadButton HintPc FireKey ReloadKey KeyNames` | logic·client |
| `Net.RateLimitOverrides` | `Vehicle.Fire 6/10`·`Vehicle.Reload 2/4`·`Vehicle.Aim 20/30`·`Vehicle.WeaponGetState 1/3` | server |
| `Debug.Projectile` | `VerboseLog ForceUnlimitedAmmo` | server |
관계(설계자의 `projectile_config.spec` 이 검사): 무기 ID 집합이 `Names.VehicleWeapon`·`Data/VehicleWeapons`·`Config.VehicleWeapons`·`Strings.VehicleWeapon.Names` 에서 같음·`Names.Item` 에 없음·`WeaponRules` 키 완비·`Projectile` 값이 `Limits` 안·`MaxExplosionDamage <= Combat.MaxDamagePerRequest`·`Mount` 한계 올바름·`Turret` 에셋 중심 = `PivotOffset`·`Vehicle.Fire` 호출 제한 > 가장 빠른 무기 발사율×(1+허용 오차)·`Vehicle.Aim` 제한 ≥ 1/`AimSendInterval`·표시 순서(`VehicleHud 41 ≤ VehicleWeaponHud ≤ Combat 42 < 열기 43`)·터치 버튼 ≥ 100px.

## 5. Names (추가됨)
`Attr`(차량 Model, `VehicleWeaponService` 만 쓴다·모두 읽기): **`TurretYaw`**·**`TurretPitch`**(number, 차체 기준 도, 포탑 있는 차량만). `Folder.ProjectileFx`(클라이언트 로컬 `Workspace/ProjectileFx`). `VehicleWeapon`: `TankCannon = "VWpn_TankCannon_T1"`·`MissileLauncher = "VWpn_Missile_T1"`. `Remote`: `VehicleFire`(`"Vehicle.Fire"`)·`VehicleReload`(`"Vehicle.Reload"`)·`VehicleAim`(`"Vehicle.Aim"`)·`VehicleWeaponGetState`(`"Vehicle.WeaponGetState"`)·`VehicleWeaponState`(`"Vehicle.WeaponState"`)·`ProjectileSpawned`(`"Projectile.Spawned"`)·`ProjectileEnded`(`"Projectile.Ended"`).

## 6. 리모트 프로토콜 (모두 `Net` 으로)
| 이름 | 종류·방향 | 인자 → 서버 검증 / 페이로드 |
|---|---|---|
| `Vehicle.Fire` | RemoteEvent C→S | `(slot: integer 1.., direction: Vector3, clientTime: number, seq: integer >= 1)` — `Net` validate 로 타입·유한성, 핸들러가 §3.5 ①~⑪. 거절은 조용히 + 카운터. 호출 제한 6/10 |
| `Vehicle.Reload` | RemoteEvent C→S | `(slot: integer 1..)` — 운전자·슬롯 있음일 때만 `startReload`. 제한 2/4 |
| `Vehicle.Aim` | RemoteEvent C→S | `(direction: Vector3)` — 운전자·포탑 무기일 때만, 서버가 가동 범위로 잘라 Attribute 에 쓴다. 최소 간격 `AimSendIntervalMin`. 제한 20/30 |
| `Vehicle.WeaponGetState` | RemoteFunction C→S | 인자 없음 → `WeaponSnapshot?`(운전 중이 아니면 nil). 제한 1/3 |
| `Vehicle.WeaponState` | RemoteEvent S→현재 운전자 본인 | `WeaponSnapshot`(`Seq` 로 순서 보장: 낡은 것은 클라이언트가 버린다) |
| `Projectile.Spawned` | RemoteEvent S→궤적 주변(`Fx.Radius`) 클라이언트(발사자 본인 제외) | `{ Id: number, WeaponId: string, Origin: Vector3, Velocity: Vector3, Gravity: number, Lifetime: number, ServerTime: number }` |
| `Projectile.Ended` | RemoteEvent S→Spawned 수신자 + 폭발 지점 `Fx.EndRadius` 안 + 발사자 본인 | `{ Id: number, Position: Vector3, Radius: number, WeaponId: string, FireSeq: number? }` |
서버→클라이언트 `Spawned`/`Ended` 는 표시용일 뿐 결과를 정하지 않는다(피해·폭발은 서버가 정한다). 클라이언트가 보내는 것은 발사 의도(슬롯·방향·시각·번호)·재장전·조준 방향·조회뿐이고 원점·탄속·피해·폭발 반경·탄약·사거리는 전부 서버가 정한다.

## 7. 수명주기·Priority
서버 `ProjectileService` **77**·`VehicleWeaponService` **78**(`CombatService` 60·`VehicleService` 76 뒤). 클라이언트 `ProjectileController` **70**·`VehicleWeaponController` **71**(`VehicleController` 69 뒤). 서비스끼리 `require` 하지 않고 `ctx.Services`(`CombatService`·`VehicleService`·`FactionService`·`SpawnService`·`ProjectileService`)로 쓴다(없는 서비스는 nil 검사 — 시험 세계). `Init`: 시그널은 모듈 로드 시점, 리모트·시그널 연결·Heartbeat 하나·record 만들기, **대기 금지**(클라이언트 `Net.onClientEvent` 는 `Start`). Heartbeat 연결은 서비스마다 하나, 연결은 Janitor, `Init` 재호출에도 겹치지 않음.

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 6c(항공 무장) | `ProjectileService.spawn(SpawnRequest)` 를 그대로 쓴다(전투기 기관포·폭탄). `Data/VehicleWeapons.Turret = false`(고정 무기), `Config.VehicleWeapons` 에 무기 ID 추가, `Data/Vehicles.Info[ID].Weapons`·`Names.VehicleWeapon`·`Strings.VehicleWeapon.Names` 추가. `VehicleWeaponService` 의 발사 검증(운전자·`WeaponRules`)은 종류와 무관하게 동작한다(조준 한계가 없는 무기는 `Mount` 한계를 전방위로 둘 수 있게 `Turret = false` 일 때 `clampAim` 을 생략하는 분기를 6c 가 추가) |
| 7(함포) | 함선 무기 = `Config.VehicleWeapons` 항목 + `Data/Vehicles.Weapons`(슬롯 여러 개 가능 — `Vehicle.Fire` 의 `slot` 이 이미 열려 있다). 승객 사격 허용이 필요하면 `Config.Projectile.Vehicle.DriverOnly = false` |
| 8(방공) | 서버 포탑은 `ProjectileService.spawn({ AttackerFaction = "Military", Attacker = nil, … })`(`Attacker` 없음 → `AttackerFaction` 필수)로 쏜다. 목표는 괴수 |
| 9(건물 파괴) | **`ProjectileService.Exploded(attacker, position, radius, kind, weaponId, hitInstance, attackerFaction)`** 를 구독해 반경 안 `Tag.MapBuilding`/`Tag.BaseStructure` 조각을 떼어 낸다(`kind == "Heavy"|"Explosion"` 만, 소총 `Bullet` 은 투사체가 아니다). 6b 는 건물에 아무것도 하지 않는다 |
| 10(개조) | `Mod_WeaponMount`(차량 위 무기)는 `VehicleWeaponService` 슬롯 규칙을 재사용(`DriverOnly` 와 별개로 소유자 정책은 10 이 정한다) |
| 12(모바일) | `Config.Ui.VehicleWeaponHud` 최종 배치·`VehicleWeaponHudState.layout` 겹침 허용치를 0 으로 |
| 13(성능) | `ProjectileService.getCounters()`(Live·Exploded)·`Config.Projectile.Limits/Step/Explosion` 상한·`VehicleWeaponService.getCounters()` |
| 모든 단계 | 투사체 피해는 `CombatService.applyDamage` 로만. 차량 Attribute 는 `VehicleService`, 포탑 Attribute 는 `VehicleWeaponService` 만 쓴다 |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름, `tests/unit/projectile/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식의 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행: 가짜 Raycast·공간 질의·차량·캐릭터·좌석, **실제** `CombatService`·`VehicleService`·`WeaponRules` 소스).
**9.1 test-support(가장 먼저)** — `projectileworld.spec`·`serviceworld_projectile.spec`·`clientworld_projectile.spec`: `tests/support/ProjectileWorld.luau` 가 `opts.projectile`(= `opts.vehicle` + `opts.combat` 부품 위에 추가, `MonsterWorld` 의 가짜 `GetPartBoundsInRadius`·`OverlapParams`(MaxParts·필터)·`CombatWorld` 의 선분 Raycast 흉내 재사용)을 켠 세계에 설치한다. 서버: ① 가짜 `workspace:Raycast`(선분·축 정렬 박스 표적·Exclude 필터·호출 기록·주입 핸들러)와 `GetPartBoundsInRadius`(구-박스 교차, 파트 `CFrame:PointToObjectSpace` 흉내 포함) ② 폭발 대상 만들기(`world.addTarget`: 캐릭터(Humanoid)·차량 모델·좌석 탑승자·괴수·더미 위치/크기 지정, 체력 기록) ③ `world.step(dt)` 시계(투사체 진행) ④ `Projectile.Spawned/Ended` 발송 기록(`world.fireClientLog`) ⑤ 가짜 `Random`(고정 수열) ⑥ 운전자가 앉은 차량(`VehicleWorld` 의 `world.newVehicleModel("Mil_Tank_T1")` + 좌석 + `Turret` 파트 + 몸체 CFrame 설정). 클라이언트: ⑦ 카메라 `ViewportPointToRay`·가짜 Raycast 조준·마우스/키·터치 버튼 입력 ⑧ `Net.fireServer` 기록·`Net.invokeServer` 가짜 응답 ⑨ `Motor6D`·`WeldConstraint` 가짜(Part0/Part1/C0/Transform), `CollectionService` 태그 신호. 기존 시험의 기본 동작은 그대로(옵션을 켰을 때만).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| "서버 권한: 데미지는 서버에서만 확정" — 투사체 정의 검증(`Invalid` 각 필드·경계)·동시 상한(전체 먼저)·발사자별 상한 | `projectile_validate.spec`(logic) |
| 궤적 적분·중력 0 직진·수명 종료·사거리 종료("Range" 우선)·선분 이어짐(from = 이전 to)·`dt` 비정상·`maxStep` 자르기·한 프레임 길어도 거리 일정 | `projectile_step.spec`(logic) |
| "중화기 피격": 폭발 거리 감쇠(전량 반경·가장자리·밖 0·경계 포함)·`boxDistance`(안·면·모서리)·`pickTargets`(같은 대상 파트 여러 개 → 하나·거리순·상한·반경 밖 제외) | `projectile_explosion.spec`(logic) |
| 표시 수신자(궤적 중간을 지나는 사람)·`nearPoint`·`flightTime`·`launchDirection`(낮은 곡선·닿지 못함 45°·중력 0·정수직)·`explosionVisual`(경계) | `projectile_fx.spec`(logic) |
| 포탑 가동 범위 자르기(전방위·제한·가까운 끝·고각·`Clamped` 거짓 양성 없음)·각도 접근(최단 호·랩)·`angleChanged`·`muzzleLocal` | `vehicleweapon_aim.spec`(logic) |
| 운전자만 쏜다("승객 사격은 하지 않는다")·검사 순서·seq 단조·슬롯 조회·`projectileSpec`·`cycleDps`·`WeaponRules` 재사용(연발 간격·탄창 6/12·재장전) | `vehicleweapon_gate.spec`(logic) |
| HUD 문구·탄약·재장전 진행·조준선 벌어짐·한계 문구·버튼 활성(`Full`/`NoReserve` 와 같은 뜻)·PC/터치 보임·배치(360x640·667x375·844x390·932x430·1280x720·1920x1080: 화면 안·터치 버튼 ≥ 100px·점프/스틱과 절대 겹치지 않음·서로 겹치지 않음·6a 하차 버튼과 겹침 허용치 고정·`overlaps`) | `vehicleweaponhudstate.spec`(logic) |
| "괴수는 인간 수십 명이 … 잡는다": 5a 소총 스펙은 그대로 통과 + 차량 `Units`(10)대가 6종 최악 상태를 `MaxSeconds` 안에 잡고 `FewUnits`(3)대는 최약 상태도 `MinSeconds` 안에 못 잡고 중화기 한 대 > 소총 인간 한 명(`Config.VehicleWeapons`·`Config.Monster` 로 계산) | `heavy_balance.spec`(logic) |
| 변이 시험(순수): 폭발 감쇠 무시(`explosionFactor` 항상 1)·대상 중복 제거 삭제·반경 밖 포함·사거리 종료 삭제·상한 검사 삭제·고각 보정 삭제·조준 자르기 삭제·승객 허용(`checkOperator`)·seq 단조 삭제·`boxDistance` → 중심 거리 | `projectile_logic_mutation.spec`(logic) |
| 서버 `spawn`: 형식 거절 코드·상한(전체·발사자)·`Spawned` 수신자(발사자 제외·궤적 주변)·Id 단조·카운터·`Attacker` 와 `AttackerFaction` 둘 다 없으면 `Invalid` | `projectileservice_spawn_sim.spec`(server) |
| 서버 비행: Heartbeat 진행·선분 Raycast·맞으면 그 지점 폭발·수명/사거리 종료 폭발·데미지 불가 대상(같은 진영·같은 클랜·죽은 대상) 통과 후 뒤의 대상 적중·`MaxPassThrough` 초과 시 폭발·발사자 차량·탑승자 통과·프레임당 처리 수 상한·퇴장 시 삭제 | `projectileservice_fly_sim.spec`(server) |
| 서버 폭발 피해(실제 `CombatService`·`VehicleService`): 반경 안 거리 감쇠 피해·반경 밖 무피해·같은 대상 한 번만(여러 파트 큰 괴수)·피아(같은 진영 무피해·적 진영 피해)·클랜·좌석에 앉은 사람 직접 안 맞고 차량이 대신 맞음·차량 파괴 시 탑승자 처리(6a)·괴수 큰 몸(가장자리 반경까지)·`MaxTargets`·`Exploded` 인자(attacker·위치·반경·kind·무기·hitInstance·진영)·소총 `Bullet` 은 `Exploded` 안 냄·킬 크레딧 | `projectileservice_explosion_sim.spec`(server) |
| 서버 표시 전송: `Ended` 수신자(Spawned 수신자 + 폭발 주변 + 발사자)·중복 없음·`FireSeq` 전달 | `projectileservice_fx_sim.spec`(server) |
| `CombatService.canDamage` = `applyDamage` 의 거절 코드와 일치(플레이어·캐릭터 Model·더미·차량·괴수·자해·죽은 대상·`NoAttacker`) + `applyDamage` 기존 동작 불변 | `combatservice_candamage_sim.spec`(server) |
| 차량 무기 발사(실제 `WeaponRules`): 운전자 성공·승객 거절(`DriverOnly`)·승객 허용 옵션·서버가 클라이언트 원점을 쓰지 않음(원점 = 차체 + 오프셋)·포탑 한계 자르기·seq 단조·시각 편차·방향 길이·탄창/재장전/간격 거절·탄약 차량에 귀속(운전자 교체 유지)·`spawn` 실패 시 탄약 되돌림·자동 재장전·`ForceUnlimitedAmmo`·차량 파괴 후 거절·`Fired` | `vehicleweaponservice_fire_sim.spec`(server) |
| 포탑 Attribute: `Vehicle.Aim` 이 한계 안으로 잘라 `TurretYaw/Pitch` 에 씀·변화량 미만이면 안 씀·운전자 아님/포탑 없음 무시·최소 간격·발사가 갱신 | `vehicleweaponservice_aim_sim.spec`(server) |
| 상태 스냅샷·재장전: 앉을 때 전송·`WeaponGetState`·`Seq` 단조·재장전 시작/완료 반영·운전자 교체·내리면 전송 중지·차량 디스폰 시 정리·`Init` 재호출 | `vehicleweaponservice_state_sim.spec`(server) |
| 변이 시험(서버): 폭발 감쇠 무시·피아 판정 삭제(`canDamage` 항상 true)·대상 중복 제거 삭제·발사 간격 검사 삭제·서버가 클라이언트 원점 사용·상한 삭제·승객 사격 허용·좌석 탑승자 직접 피해·`Seated` 제외 삭제·자기 차량 피해·퇴장 정리 삭제 | `projectile_server_mutation.spec`(server) |
| 클라이언트 표시: `Spawned` 로 파트 생성·궤적 이동(서버 시각 기준)·`Ended` 로 삭제·폭발 구·`spawnLocal` 과 `FireSeq` 짝·비정상 페이로드 무시·상한·`EndGraceSeconds`·Heartbeat 연결 수·`ResetOnSpawn` 무관(Fx 폴더) | `client_projectile_sim.spec`(client) |
| 클라이언트 입력·조준·예측: 운전석에서만 활성·승객/무기 없는 차량 비활성·좌클릭 연사(Auto)/클릭(Semi)·R 재장전·채팅 중 무시·`Vehicle.Fire` 인자(방향 = 고각 보정·한계 안·seq 단조)·탄창 예측과 서버 스냅샷 정정(`LastFireSeq`)·낡은 스냅샷 버림·`Vehicle.Aim` 전송 간격·로컬 투사체·내리면 입력·Heartbeat 해제 | `client_vehicleweapon_input_sim.spec`(client) |
| 클라이언트 HUD(PC·모바일): 운전자일 때만 보임·탄약/재장전 문구·조준선 벌어짐·한계 표시·터치 버튼 → 발사/재장전·PC 안내·`ResetOnSpawn = false`·모바일 배율·6a 운전 HUD 와 겹침 없음(실제 연결 결과 = 순수 배치) | `client_vehicleweapon_hud_sim.spec`(client) |
| 포탑 시각: Rig 가 용접을 로컬 `Motor6D` 로 대체·운전자 즉시 회전·다른 차량 Attribute 따라 부드럽게(`TurnRate`)·스트리밍 늦은 파트·차량 제거 시 정리·Rig 도는 동안만 Heartbeat | `client_turret_sim.spec`(client) |
| 변이 시험(클라): 승객 입력 허용·서버 스냅샷 정정 삭제·고각 보정 삭제·낡은 스냅샷 채택·채팅 중 발사 | `projectile_client_mutation.spec`(client) |
| 정합(이미 통과 중·읽기 전용) | `projectile_config.spec`(설계자) |
기존 1~6a 스펙을 깨지 않는다(`names.spec`·`config.spec`·`project_sync.spec`·`combatservice_*`·`vehicleservice_*`·`monsterstats_balance`·`client_vehicle_*`·정적 점검 포함). 맵 스펙은 느리므로(`lune run tests/run <필터>`) 맵을 건드리지 않았다면 필터로 제외해 확인한다.

## 10. 결정·위험·미결
- 결정: `docs/DECISIONS.md` **D-142~D-155**.
- 위험(Studio·실제 엔진에서만 확인 — §11): ① 포탑 `Motor6D` 가 로컬 용접 제거 뒤 용접된 어셈블리(운전자 네트워크 소유) 위에서 어긋나지 않는가·`Transform` 대신 `C0` 갱신이 필요한가 ② 서버가 보는 차체 위치는 운전자 클라이언트 물리라 지연된다 → 포구 원점이 화면보다 약간 뒤처질 수 있다(원점은 서버 위치 기준, D-146) ③ 투사체가 자기 포탑 안에서 시작해 자기 차량을 맞히지 않는가(필터에 차량 Model·탑승자 포함) ④ 점(선분) 충돌이라 얇은 물체 옆을 빠르게 스치면 못 맞힌다(폭발 반경이 보완) ⑤ `GetPartBoundsInRadius` 가 `CanQuery = false` 파트·큰 괴수 파트를 다루는 방식·`MaxParts` 로 잘림 ⑥ 큰 괴수 몸 파트 개수가 많으면 폭발 한 번의 질의 비용 ⑦ 여러 투사체가 한 프레임에 터질 때 프레임 길이(`MaxExplosionsPerStep`) ⑧ 지연이 큰 플레이어의 발사 거절(`FireIntervalTolerance` 0.2 재사용). 서버 `CombatService` 변경은 기존 시험이 지킨다.
- 미결(이번에 결정하지 않음): 탄약 보급, 승객 사격, 슬롯 전환 UI, 발사자 로컬 투사체와 서버 투사체 위치 차이 보정, 건물 피격 시 폭발 모양, 투사체 충돌 소리·연기, 포탑 사격 소음.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio 에서만 확인되는 것: 위 위험 ①~⑧, 전차 포·미사일 발사 감(탄속·중력·낙하·폭발 크기·재장전 시간)·조준선이 포탑 한계에서 색이 바뀌는지·고각 보정이 목표 지점에 맞는지·포탑 파트가 조준 방향으로 도는지(본인·다른 플레이어에게)·PC(좌클릭·R)·모바일 발사/재장전 버튼 위치·6a 하차 버튼과 겹침·폭발 구 크기·괴수/차량/적 플레이어 피해 체감·탑승자가 맞지 않고 차량이 대신 맞는지·`Debug.Projectile.ForceUnlimitedAmmo`.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저) | 이 문서 §3.4·§3.5·§9.1, `tests/support/{ServiceWorld,ClientWorld,VehicleWorld,CombatWorld,MonsterWorld,DetectFlightWorld}`, `tests/unit/vehicle/{vehicleservice_damage_sim,combatservice_vehicle_sim,client_vehicle_hud_sim}.spec`(세계 쓰는 선례), `Assets/Vehicles`, `Data/{Vehicles,VehicleWeapons}`, `Config/{Projectile,VehicleWeapons,Vehicle}`, `Util/Placeholder`·`ModelFactory` | `tests/support/ProjectileWorld.luau`, `tests/support/{ServiceWorld,ClientWorld,VehicleWorld}.luau`(`opts.projectile` 최소 확장만), `tests/unit/projectile/{projectileworld,serviceworld_projectile,clientworld_projectile}.spec.luau` |
| **projectile-logic** | §3.1~3.3·스텁 머리말, `Logic/{WeaponRules,Ballistics,DamageRules,MonsterStats,VehicleUiState,CombatUiState,MapLoadingState}`(재사용·선례), `tests/support/Mutate`, `tests/unit/monster/monsterstats_balance.spec`, `Config/{Projectile,VehicleWeapons,Monster,Combat,Weapons,Ui,Strings}`, `Data/{Vehicles,VehicleWeapons}` | `src/shared/Logic/{Projectile,VehicleWeapon,VehicleWeaponHudState}.luau`, `tests/unit/projectile/{projectile_validate,projectile_step,projectile_explosion,projectile_fx,vehicleweapon_aim,vehicleweapon_gate,vehicleweaponhudstate,heavy_balance,projectile_logic_mutation}.spec.luau` |
| **projectile-server**(test-support·projectile-logic 뒤) | §3.4~3.6·§6·§7, `Services/{CombatService,VehicleService,WeaponService,SpawnService,FactionService,RelationService,MonsterService}`, `server/Vehicle/VehicleBody`, `Logic/{Projectile,VehicleWeapon,WeaponRules,Ballistics,DamageRules}`(**실제 구현**), `Config/{Projectile,VehicleWeapons,Combat,Vehicle,Net}`, D-142~D-155, `tests/support/*` | `src/server/Services/{ProjectileService,VehicleWeaponService}.luau`, `src/server/Services/CombatService.luau`(§3.6 추가만), `tests/unit/projectile/{projectileservice_spawn_sim,projectileservice_fly_sim,projectileservice_explosion_sim,projectileservice_fx_sim,combatservice_candamage_sim,vehicleweaponservice_fire_sim,vehicleweaponservice_aim_sim,vehicleweaponservice_state_sim,projectile_server_mutation}.spec.luau` |
| **projectile-client**(test-support·projectile-logic 뒤) | §3.7·§6, `Controllers/{CombatController,VehicleController,VehicleDriveController,DataController}`, `Ui/{CombatFx,CombatHudView,VehicleHudView}`, `Logic/{Projectile,VehicleWeapon,VehicleWeaponHudState,WeaponRules,Ballistics,VehicleUiState,MapLoadingState}`(**실제 구현**), `Config/{Projectile,VehicleWeapons,Ui,Strings,Platform}`, D-150·D-151, `tests/support/*` | `src/client/Controllers/{ProjectileController,VehicleWeaponController}.luau`, `src/client/Ui/{ProjectileFx,VehicleWeaponHudView,VehicleTurretRig}.luau`, `tests/unit/projectile/{client_projectile_sim,client_vehicleweapon_input_sim,client_vehicleweapon_hud_sim,client_turret_sim,projectile_client_mutation}.spec.luau` |
`Names.luau`·`Config/*`·`Data/*`·`Assets/*` 스캐폴딩은 설계자 소유(읽기 전용, 값 조정만 허용). 서버·클라이언트 패키지는 시험 지원이 끝나기 전에 순수 로직 호출만으로 개발해도 되지만 연결부 시뮬레이션 스펙은 test-support 가 끝난 뒤 쓴다. 통합 단계가 `lune run scripts/check fix` 전체 통과를 확인하고 `PROGRESS.md`·이 문서의 "결과"를 채운다.

## 13. 결과 (통합 단계가 채움)

### 구현 요약
- **순수 로직**: `Logic/Projectile`(궤적·진행·검증·상한·폭발 감쇠·박스 거리·대상 선택·수신자·고각 보정·폭발 시각), `Logic/VehicleWeapon`(슬롯·운전자 게이팅·seq·포탑 자르기·포구·투사체 정의·각도 접근), `Logic/VehicleWeaponHudState`(HUD 문구·조준선·버튼·배치). 스텁(`error("미구현")`)은 남지 않았다.
- **서버**: `ProjectileService`(77)·`VehicleWeaponService`(78)·`CombatService.canDamage`(추가만, `applyDamage` 동작 불변).
- **클라이언트**: `ProjectileController`(70)·`VehicleWeaponController`(71)·`Ui/{ProjectileFx,VehicleWeaponHudView,VehicleTurretRig}`.
- **시험 지원**: `tests/support/ProjectileWorld.luau`(+ `ServiceWorld`·`ClientWorld`·`VehicleWorld` 의 `opts.projectile`).
- **검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build), 테스트 6099개·스펙 221개(6a 5331개·194개 대비 +768개·+27개).

### 계약 구체화(구현에서 정해진 것 — 계약 문장과 같은 뜻, 세부만 정함)
- `Projectile.advance` 는 `maxStep <= 0`·비숫자면 `error`(서비스는 `Step.MaxStepSeconds` 를 그대로 넘긴다). `Projectile.positionAt(spec, t)` 는 `t < 0` 이면 원점(클라이언트 표시의 "음수 경과 = 0" 규칙과 같다). `VehicleWeapon.clampAim` 은 `Mount` 가 잘못되면 `error`, 방향이 0·비유한이면 nil 이라 서비스가 `Ballistics.validDirection` 으로 먼저 거른다. `VehicleWeapon.projectileSpec` 은 `wcfg.Projectile` 이 없으면 `error`. `VehicleWeaponHudState.compute` 는 보임인데 `WeaponCfg` 가 nil 이면 `error`(WeaponId 가 있으면 항상 `Config.VehicleWeapons[WeaponId]` 를 넘긴다). PC 배치에서 발사·재장전은 0 크기 Rect 라 View 는 터치일 때만 그 Rect 를 쓰고, PC 안내(Hint)는 layout 결과 Rect 를 그대로 따른다.
- `ProjectileService`: Heartbeat 처리 순서는 **회전 커서**(프레임당 `MaxProjectilesPerStep` 를 넘으면 다음 프레임에 이어서)와 레코드별 `Accum`(처리 못 한 경과 시간 누적)으로 굶는 투사체가 없게 한다. 폭발 확정 지점은 `Blast`(위치·맞은 파트)로 저장해 폭발 상한(`MaxExplosionsPerStep`)에 걸려 다음 프레임으로 미뤄져도 같은 자리에서 터진다. `explode` 는 **레코드를 먼저 삭제**한 뒤(피해 처리 중 오류가 나도 중복 폭발·누수가 없게) `pcall` 로 피해를 적용하고 `Ended` 전송 → 카운터 → `Exploded:Fire` 순서다. 발사자 퇴장 정리는 `PlayerRemoving` 만 쓰고 차량 `Exited` 는 연결하지 않는다(내려도 날아간 투사체는 유지).
- `Projectile.Ended` 의 **`FireSeq` 는 발사자 본인에게 가는 사본에만** 넣는다. 다른 사람 사본(`FireSeq = nil`)은 별도 발송이라, 한 폭발에 `Ended` 가 최대 2번(타인용·발사자용) 나간다(통합 단계에서 `ProjectileService` 와 `projectileservice_fx_sim.spec` 수정 — 다른 클라이언트의 로컬 투사체 번호와 우연히 겹쳐 잘못 지우는 일을 막는다). `FireSeq` 가 없거나 발사자가 수신자가 아니면 한 번만 나간다.
- `VehicleWeaponService`: `Vehicle.Fire`/`Reload`/`Aim`·자동 재장전 등으로 차량 상태가 바뀌면 `Dirty` 를 세운다. **거절된 발사도 `Dirty` 를 세워** 운전자 클라이언트의 낙관적 예측 탄창이 서버 스냅샷으로 정정되게 한다(스냅샷 간격 `StateSendInterval` 은 지킨다). 슬롯 수 상한은 `Data/Vehicles` 의 최대 무기 슬롯 수에서 계산해 `Validate.integer(slot, 1, 최대)` 에 쓴다(Config 키 추가 없음).
- 시험 세계 쪽: `workspace:Raycast` 의 방향 벡터 길이 = 선분 길이, `CanQuery ~= false` 인 모든 파트를 맞힌다. `OverlapParams.MaxParts` 는 workspace 순회 순서 앞에서 자른다. `ClientWorld` 의 가짜 Instance 에는 `ChildAdded` 이벤트가 없다(클라이언트 코드가 쓰게 되면 `EVENT_NAMES` 확장 필요 — 포탑 Rig 는 `WaitForChild(타임아웃)` 을 쓴다).
- `docs/DECISIONS.md` D-142~D-155 는 변경 없음(위는 모두 결정 범위 안의 세부).

### 알려진 한계
- 연결부는 가짜 Roblox 환경에서만 시험했다(위험 ①~⑧ — `Motor6D` 로컬 용접 제거 후의 어긋남·서버가 보는 차체 위치의 지연·`GetPartBoundsInRadius` 와 `CanQuery` 파트·큰 괴수 질의 비용·폭발이 몰릴 때의 프레임 길이 등은 Studio 확인, `PROGRESS.md` 사용자 직접 확인 목록).
- 투사체는 점(폭 없음) 충돌이다. 얇은 물체 옆을 빠르게 스치면 못 맞힌다(폭발 반경이 보완). 탄약 보급·승객 사격·슬롯 전환 UI·발사자 로컬 투사체와 서버 투사체 위치 차이 보정·소리·연기는 없다(D-154).
- 건물 파괴는 하지 않는다 — `ProjectileService.Exploded` 신호만 노출(9단계).
- 좁은 폰 화면의 겹침 허용치는 6a 와 같이 12단계에서 0 으로(`VehicleWeaponHudState.layout` 시험이 현재 허용치를 고정).

### 인수인계 (6c 이후가 알아야 할 것)
- **6c**: `ProjectileService.spawn(SpawnRequest)` 를 그대로 쓴다. `Config.VehicleWeapons` 에 무기 ID 추가, `Data/VehicleWeapons.Turret = false`, `Data/Vehicles.Info[ID].Weapons`, `Names.VehicleWeapon`, `Strings.VehicleWeapon.Names` 를 함께 늘린다(`projectile_config.spec` 이 집합 일치를 검사). 조준 한계가 없는 무기는 `Turret = false` 일 때 `clampAim` 생략 분기를 6c 가 추가한다.
- **7·8·9·10**: §8 계약 표를 따른다. 투사체 피해는 `CombatService.applyDamage` 로만, 포탑 Attribute(`TurretYaw/TurretPitch`)는 `VehicleWeaponService` 만 쓴다.
