# 7a단계 설계 계약 — 함선 3종(구축함·전함·항모 선체)과 항행 제한·해군기지 소환·함포 [7단계 1/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-172~D-186**, 그리고 D-014·D-020·D-129~D-171), 이전 계약 `stage-6c.md`(§3.1·§3.2·§3.6·§3.8 — 가장 가까운 선례), `stage-6a.md`(§3.6·§3.9·§8), `stage-6b.md`(§3.4·§3.5·§8), `stage-3a.md`(§3.3 항행 마스크), `stage-3b.md`(§3.2·§3.6·§8 ShipSpawns·Tag.BasePad).
구현자는 자기 소유 파일(§12)만 수정한다. 6a·6b·6c 파일 수정은 **동작을 보존하는 추가만**(기존 공개 API·시험 불변). 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다. 7b(항모 갑판·수리)가 이 단계의 `record.Ship`·`Anchored`·`hullCenterY` 에 의존한다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/Ship.luau`(새) · `Config/{Vehicle(Ship 켬·`Summon.RangeByKind`),VehicleWeapons(함포 3종),Projectile(HitRatio 3),Net(`Ship.GetNavMask`),Strings(`Vehicle.ShipNavBlocked/SpeedWithWarning`·`VehicleWeapon.Names` 3·`Ship`),Ui(`ShipHud`),Debug(`Ship`)}` · `Names`(Remote `ShipGetNavMask`·VehicleWeapon 3) · `Data/{Vehicles(구축함·전함 Weapons·TurretPart),VehicleWeapons(3종)}` · `Assets/Vehicles`(구축함·전함 `Turret`·`Muzzle` 회색 박스, 전함 좌석 위치) · `Logic/{ShipDrive,ShipCheck,NavPack,ShipHudState}`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다) · `Logic/VehicleRules`(`rangeFor`·`deckExitCandidates` 스텁 + 머리말) · `Logic/VehicleUiState`(`HudInput.NavBlocked` 타입·머리말) · `tests/unit/ship/ship_config.spec.luau`(통과 중) · 값이 뒤집힌 6a·6b·6c 시험 10개의 단언 갱신(D-186). 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- 군대: "포인트 해금(영구) = 전차, 전투기, 헬리콥터, 미사일 발사기, 구축함, 전함, 항공모함. 지상 차량과 항공기는 기지에서, **함선은 해군기지 앞바다에서 소환한다**."
- 군대: "**함선과 바다형 괴수는 바다와, 폭이 기준값 이상인 강 구간만 항행할 수 있다. 함선은 기준 미만 구간에 진입할 수 없다.**"
- 차량 공통: "플레이어마다 가장 최근에 소환한 차량 1대만 남고 이전 소환 차량은 디스폰된다. **예외로 항공모함은 이 규칙으로 사라지지 않는다(플레이어당 항모 1척, 새 항모를 소환하면 이전 항모만 교체)**."
- 건물 파괴: "중화기(전차/미사일/**함포**/항공 무장)". / 서버 권한(소환·피해는 서버 확정), PC·모바일 모두 지원(차량·항공기·**함선** 조종), 3D 디자인 추측 금지(회색 박스/원기둥 + 이름표), 기존 작품 연상 이름 금지, 순수 로직(**항행 가능 판정 포함**)은 Lune 으로 테스트.
### 하는 것
(1) 함선 소환 켜기(해군기지 ShipSpawns, 종류별 범위) + 항모 소환 규칙 예외를 실제 흐름으로 시험 (2) 함선 조종(클라이언트 물리 + 순수 `ShipDrive`) (3) 항행 제한 3층(클라이언트 탐침·`NavPack` 마스크 전송·서버 `ShipCheck`) (4) 서버 점검 틱 공용화·수면 대역·빈 배 고정 (5) 갑판 하차 (6) 함포 3종 + 슬롯 전환(함선용 최소 HUD) (7) 시험 지원·시험.
### 하지 않는 것
D-185: 항모 갑판 소환·`Size` 규칙·갑판 스폰 지점·수리(7b) · 방공(8) · 건물 파괴(9) · 파밍·개조·민간 차량(10) · 함선 충돌 피해·침몰 연출·소리·연료·파도·부력 물리·함선 간 충돌·승객 사격·탐침 다점.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/ShipWorld.luau`(새), `VehicleWorld`·`ServiceWorld`·`ClientWorld`(`opts.ship` 최소 확장) | 시험 지원 | 해군기지 ShipSpawns·수면 높이·항행 마스크 주입·가짜 `Net` 항행 마스크 응답·함선 소환·운전·점검 시계·제약 적분 | test-support |
| `Logic/ShipDrive` | 순수 | 함선 조종(목표 속도·방위·수면 유지·항행 불가 차단)·소환 자세 높이·점검 한도 | ship-logic |
| `Logic/ShipCheck` | 순수 | 수평 속도 예산·수면 높이 대역·항행 불가 연속·비유한 | ship-logic |
| `Logic/NavPack` | 순수 | 항행 비트맵 압축(base64)·복원·질의 | ship-logic |
| `Logic/ShipHudState` | 순수 | 무기 전환 버튼 보임·PC 안내 문구·배치(겹침) | ship-logic |
| `Logic/VehicleRules`·`Logic/VehicleUiState`(**추가만**) | 순수 | 종류별 소환 범위·갑판 하차 후보 / `NavBlocked` 문구 | ship-logic |
| `Services/VehicleService`(**추가만**) | Roblox(서버) | 함선 지점 패드·소환 자세·빈 배 고정·갑판 하차·함선 점검 틱(공용)·항행 마스크 제공·카운터 | ship-server |
| `Controllers/ShipDriveController`(73) | Roblox(클라) | 운전석 함선 구동(제약·입력·수면 유지·탐침)·항행 마스크 캐시 | ship-client |
| `Controllers/ShipController`(74) + `Ui/ShipHudView` | Roblox(클라) | 무기 슬롯 키·터치 전환 버튼·PC 안내 | ship-client |
| `Controllers/VehicleController`(**추가만**) | Roblox(클라) | `NavBlocked` 를 6a 운전 HUD 계산에 전달 | ship-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`. **규칙의 정본은 스텁 머리말**이며 아래는 요점·연결 방식이다.

### 3.1 `ShipDrive`(D-173·D-177·D-178)
`step(cfg = Config.Ship, stats = cfg.Stats[ID], scale = Attr VehicleSpeedScale, state, input, ctx, dt) → (State, Output)`. 상태 `{ Speed(앞 방향 부호 있는 속도), Yaw(명령 방위, 라디안) }`. 입력 `{ Throttle, Steer }`(-1~1, 6a 와 같은 부호). 문맥 `{ X, Z, Y?, SurfaceY?, HalfLength, Navigable?: (x, z) → boolean }`. 출력 `{ Velocity{x,y,z}, Yaw, YawRate, Speed, TargetSpeed, Blocked }`(방위 조립 = `CFrame.Angles(0, Yaw, 0)`, 앞 = `(-sin, -cos)`).
- 속도: 목표 속도(전진/후진 비율) → 가속/감속(물 저항)/제동(반대 방향) — 6a `VehicleDrive` 와 같은 곡선. 선회: `turnRate = rad(TurnRate)·(StillTurnRatio + (1 - StillTurnRatio)·min(1, |속도|/(MaxSpeed·scale·TurnFullSpeedRatio)))`, 오른쪽 입력 = yaw 감소, 후진 중 조타 반전.
- **항행 차단**: 진행 방향(속도 부호, 거의 정지면 `Throttle` 부호)으로 `HalfLength + Nav.ProbeMargin` 앞 점이 `ctx.Navigable` 에서 false 이면 그 방향 속도를 0 으로(`Blocked = true`). 후진·선회는 허용. `Navigable == nil` 이면 막지 않는다.
- **수면 유지**: 수직 속도 = `clamp((SurfaceY - Y)·Surface.HoldGain, ±MaxVerticalSpeed)`. `hullCenterY(waterY, stats, halfHeight) = waterY - Draft + halfHeight`(서버 소환 자세·서버 수면 점검·클라이언트가 같은 식). `maxSpeed`·`turnRate`·`measuredSpeed(state, vx, vz)`(실제 속도의 앞 방향 투영 — 컨트롤러가 매 프레임 `state.Speed` 로 되먹임)·`newState(yaw, speed)`.

### 3.2 `ShipCheck`(D-174·D-176·D-180)
`newCheck(position, now)`·`checkStep(cfg = Config.Ship, check, { Position, Now, MaxSpeed, SurfaceY?, Navigable? }) → (Check, Verdict)`. 순서: 비유한(`Invalid`) → 경과 0 이하 무시 → 수면 대역(`Water`, 즉시) → 항행 불가 연속 `NavViolationTicks`(`Nav`) → 수평 속도 예산 위반 연속 `ViolationTicks`(`Speed`). 항행 불가 틱의 위치는 정상으로 받지 않는다(`LastGood` 불변). `Verdict = { Stop, Reason?, Speed, Deviation?, Violations, NavTicks, ReturnTo? }`(`Stop`·`Reason`·`Speed`·`Violations`·`ReturnTo` 는 6a·6c 와 같은 이름 — `forceStop` 이 그대로 읽는다).

### 3.3 `NavPack`(D-175)
`encode(grid, navigableClasses) → Packed`(`{ Version = 1, OriginX, OriginZ, CellSize, Cols, Rows, Data = base64 비트맵 }`), `decode(packed, maxChars?) → Mask?`(외부 값: 형식·길이 검사 실패는 nil), `isNavigable(mask, x, z) → boolean`(밖·비유한 false, 서버 `NavMask.isNavigableIn` 과 모든 셀 일치), `byteCount(cols, rows)`. 비트 순서·base64 규칙은 스텁 머리말이 정본.

### 3.4 `ShipHudState`(D-184)
`compute({ Role, IsShip, SlotCount, IsTouch, Cfg = Config.Ship, Strings }) → { Visible, SwitchVisible, SwitchText, HintVisible, HintText }`, `layout(uiAll, screen, isTouch, reserves, avoid?) → { Switch, Hint }`(6c `AircraftHudState.layout` 와 같은 격자 탐색, 터치 버튼 ≥ 100px·점프/스틱/메뉴 자리와 절대 안 겹침, PC 에서 터치 Rect 크기 0).

### 3.5 `VehicleRules`·`VehicleUiState` 추가(D-172·D-179·D-183·D-184)
`VehicleRules.rangeFor(cfg, kind)` = `cfg.Summon.RangeByKind[kind]`(유한한 수) 아니면 `cfg.Summon.Range` — **`pickPad` 가 이 함수로 범위를 읽는다**(그 밖의 6a 규칙 불변). **패드 점유 보강**: `VehicleRules.Point` 에 선택 필드 `Hull = { HalfX, HalfZ, AxisX, AxisZ }`(선체 상자 반 크기·로컬 X 축의 수평 방향)를 둔다. `VehicleService.collectVehiclePoints` 가 함선에만 `Primary.Size/2`·`CFrame.RightVector` 로 채우고, `VehicleRules.occupiesPad` 가 "중심이 PadOccupyRadius 이내 또는 선체 상자가 패드 둘레 PadOccupyRadius 원에 닿음"이면 점유로 본다(Hull 없는 지상·항공은 6a 그대로). 상자는 방향을 따르므로 나란한 지점(Z 간격 90)의 옆 선체는 막지 않는다. `deckExitCandidates(shipExitCfg = Config.Ship.Exit, seatPos, forward) → { ExitCandidate }`(좌석 기준 Right/Left/Back/Front, 높이 = 좌석 y + `Lift`). `VehicleUiState.hudCompute` 의 `input.NavBlocked == true` 이면 속도 문구 뒤에 `format(Strings.Vehicle.SpeedWithWarning, 속도 문구, Strings.Vehicle.ShipNavBlocked)`(그 두 문자열 키는 `NavBlocked` 일 때만 필요).

### 3.6 `VehicleService` 추가(서버, Priority 76 그대로, D-172~D-183)
공개 API 시그니처는 6a·6c 와 같고 `getCounters()` 에 키만 더한다: `ShipChecks`(`Forced` 표에는 `Nav`·`Water` 사유가 생길 수 있다). 신규 공개 함수 없음.
- **상태**: `VehicleRecord.Ship = { Stats: any, HalfHeight: number, Check: ShipCheck.Check? }?` — 차량 생성 시 `Info.Class == "Ship"` ∧ `Config.Ship.Stats[ID]` 가 있으면 만든다(`HalfHeight = Primary.Size.Y / 2`, `Check` 는 운전자가 앉을 때 `ShipCheck.newCheck(Primary.Position, now)`, 내리면 nil — `startShipSamples`/`releaseSeat` 가 6c `startAirSamples` 와 같은 자리).
- **소환 지점(D-172·D-179)**: `collectPads` 가 각 기지의 `base.ShipSpawns`(`{ Id, Center, Yaw }`)를 `{ Id, Kind = "Ship", x, z, Yaw }` 로 `Pads` 에 더한다. `getSnapshot` 의 `Pads.Ship` 도 같은 목록·`pickPad`(종류별 범위 = `rangeFor`)로 계산한다. `summon` ③ 의 자세: 함선이면 `bottom = CFrame.new(pad.x, mapService.getWaterY() - Config.Ship.Stats[ID].Draft, pad.z) * CFrame.Angles(0, rad(pad.Yaw), 0)`, `Lift = 0`(→ 선체 중심 Y = `ShipDrive.hullCenterY`). 지상·항공 소환 자세는 6a 그대로.
- **빈 배 고정(D-177)**: 함선 생성 직후 `Primary.Anchored = true`. 운전석 점유(`enterSeat`) 때 `Anchored = false` → `SetNetworkOwner(driver)` 순서. 운전자가 내리면(`releaseSeat`, 강제 정지·하차·사망·디스폰 모두) `Anchored = true`(파괴된 함선도). 승객만 탄 배는 고정 상태다.
- **하차(D-183)**: `pickExitPosition(record, character, seat)` — `record.Ship ~= nil` 이면 `VehicleRules.deckExitCandidates(Config.Ship.Exit, 그 좌석 Position, Primary.CFrame.LookVector 수평)` 순서로 `GetPartBoundsInBox(CheckSize)` 로 비었는지 보고 첫 빈 후보(모두 막히면 마지막). 그 밖은 6a 그대로.
- **점검 틱(D-180)**: 6c 항공 Heartbeat 누적기(`Config.Aircraft.Check.CheckInterval`)를 공용으로 쓴다: 같은 틱에서 `runAirChecks` 뒤에 `runShipChecks(now)` 를 부른다(누적기 변수 이름은 `fastElapsed` 로 바꿔도 된다. 누적기 수는 3개 그대로). `runShipChecks`: 운전자 있는 살아 있는 함선(`record.Ship ~= nil`, `Ship.Check ~= nil`)마다 `counters.ShipChecks += 1` → `ShipCheck.checkStep(Config.Ship, check, { Position, Now, MaxSpeed = ShipDrive.maxSpeed(stats, Attr VehicleSpeedScale), SurfaceY = ShipDrive.hullCenterY(mapService.getWaterY(), stats, HalfHeight), Navigable = (Debug.Ship.DisableNavCheck 또는 맵 계획 없음) ? nil : mapService.isNavigable(x, z) })`. `Stop` 이면 `forceStop(record, driver, verdict, now, Config.Ship.Check)`(6a 공용 함수: 타입에 `ShipCheck.Verdict` 추가) 뒤 운전자가 아직 있으면 `Ship.Check = newCheck(...)` 로 다시 시작, 아니면 `Ship.Check = checkStep 결과`. 충돌 추정은 없다(D-181).
- **항행 마스크 제공(D-175)**: `Init` 에서 `Net.onServerInvoke(Names.Remote.ShipGetNavMask, handler)`(인자 무시). 핸들러 = `mapService.getPlan()` 이 nil 이면 nil, 아니면 캐시된 `NavPack.encode(plan.Terrain.Water, { MapKinds.WaterClass.Sea, MapKinds.WaterClass.RiverNavigable })`(첫 요청 때 한 번 만들고 `plan` 참조가 바뀌면 다시). 대기 금지(동기), 응답에 클라이언트 값 없음.
- 그 밖(좌석·내구도·정리·기본 차량·항모 `planResummon`)은 종류와 무관하게 6a 그대로다. `forceStop` 의 `StopOnViolation` 되돌림은 함선도 `PivotTo` + 속도 0(고정 중이면 속도는 이미 0).

### 3.7 `VehicleWeaponService` — 코드 변경 없음(예상)
함포 3종은 `Turret = true`·`Data/Vehicles.TurretPart` 라 6b 경로(원점 = 차체 CFrame × `PivotOffset` + 조준 × `MuzzleLength`, `clampAim`, 포탑 Attribute, 운전자만 사격, 탄창·재장전)를 그대로 탄다. 같은 차량의 포탑 무기가 둘이라 `Vehicle.Aim` 은 슬롯 1 무기 한계로 자르는 6b 동작이 그대로인데 두 무기의 방위·고각 한계·포탑 위치가 같아서(스펙이 검사; 고각은 세 함포 모두 -5~40 으로 통일 — 달랐을 때 슬롯 2 조준에서 포탑 Attribute 가 슬롯 1 한계와 번갈아 덮어써 떨리던 문제를 수정) 모순이 없다. 코드를 바꿔야 하면 요청 사항으로 적는다.

### 3.8 클라이언트(D-173~D-175·D-184)
- **`ShipDriveController`(73)**: `Humanoid.SeatPart` 가 운전석(`Attr VehicleSeatRole == "Driver"`)이고 그 차량(`Tag.Vehicle` 조상)의 `Data/Vehicles.Info[VehicleId].Class == "Ship"` ∧ `Config.Ship.Stats[ID]` 가 있을 때만 동작(멱등, 6c `AircraftDriveController` 와 같은 생애: 내림·사망·진영/스폰 변경·파괴(`VehicleHealth <= 0`)·`Destroy` 면 전부 파괴). 만드는 것: `PrimaryPart` 에 로컬 `Attachment`·`LinearVelocity`(`Attachment0`, `RelativeTo = World`, `VelocityConstraintMode = Vector`, `ForceLimitMode = Magnitude`, `MaxForce = Client.VelocityMaxForce`)·`AlignOrientation`(`Mode = OneAttachment`, `RigidityEnabled = false`, `MaxTorque`, `Responsiveness`). **매 프레임**: 입력 = `Config.Vehicle.Client.InputSource` 대로 `seat.ThrottleFloat/SteerFloat` 또는 `MoveDirection` 분해(`VehicleDrive.inputFromMove`) → `VehicleDrive.sanitizeInput(…, Client.InputDeadzone)` → `state.Speed = ShipDrive.measuredSpeed(state, 실제 AssemblyLinearVelocity X/Z)` → 문맥(`X/Z/Y = Primary.Position`, `SurfaceY = ShipDrive.hullCenterY(Config.Map.GroundY - Config.Map.WaterDrop, stats, Primary.Size.Y/2)`, `HalfLength = Primary.Size.Z/2`, `Navigable` = 마스크가 있으면 `(x, z) → NavPack.isNavigable(mask, x, z)`, 없으면 nil) → `ShipDrive.step` → `LinearVelocity.VectorVelocity`·`AlignOrientation.CFrame = CFrame.Angles(0, Output.Yaw, 0)`. 항공과 달리 **키를 먹지 않는다**(`ContextActionService` 없음 — 하차 = 기본 점프). **항행 마스크 캐시**: `Start` 에서 별도 스레드가 `Workspace` Attr `MapReady == true` 를 기다렸다가 `Net.invokeServer(Names.Remote.ShipGetNavMask)`(pcall) → `NavPack.decode(packed, Config.Ship.NavMaskNet.MaxPayloadChars)`; 실패(nil·오류·형식 불량)면 `task.delay(Client.NavFetchRetrySeconds)` 로 재시도(최대 `NavFetchMaxAttempts`, 대기 금지·`wait` 금지). 공개: `getShipInfo(): { Speed, Blocked, NavReady }?`(HUD 가 읽음, 운전 중이 아니면 nil. `Blocked` 는 `Output.Blocked` 를 `Nav.BlockedClearSeconds` 동안 유지), `isNavMaskReady(): boolean`, 시험용 `getState`.
- **`ShipController`(74)**: 함선 HUD(`ShipHudState.compute/layout` → `ShipHudView:Render/SetLayout`, 갱신 = 운전 중 Heartbeat 누적기 `Client.HudRefreshInterval`·좌석 변화). 무기 슬롯 키(`Client.Keys.Slot[1..2]` 직접, `CycleSlot` 순환 → `controllers.VehicleWeaponController.setActiveSlot/cycleSlot`, `gameProcessed` 아님 ∧ `GetFocusedTextBox() == nil` ∧ 내가 함선 운전석), 터치 전환 버튼. `avoid` = `VehicleUiState.hudLayout` 의 `Status`·`Exit` + `VehicleWeaponHudState.layout` 결과 영역 + `MapLoadingState.otherHudRects` + `VehicleUiState.openButtonRect`(6c 와 같다).
- **`Ui/ShipHudView.new({ Parent, Config }) → View`**: `ScreenGui "ShipHud"`(`ResetOnSpawn = false`, `DisplayOrder = Ui.ShipHud.DisplayOrder`, `UIScale = Config.Platform`), PC 안내 알약 + 터치 전환 버튼(`Active = true`). `View:Render(vm)`·`View:SetLayout(screen, isTouch, avoid?)`·`View:Destroy()`, 신호 `SwitchPressed`.
- **`VehicleController` 추가(동작 보존)**: 운전 HUD `hudCompute` 입력에 `NavBlocked = controllers.ShipDriveController ~= nil and getShipInfo() ~= nil and getShipInfo().Blocked`(없으면 nil·false). 6a 와 같은 갱신 누적기를 쓴다(새 Heartbeat 연결 금지).

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Ship`(새) | `Nav{ProbeMargin ProbeMinSpeed BlockedClearSeconds}` `Surface{HoldGain MaxVerticalSpeed}` `Check{SpeedTolerance StallAllowanceSeconds ViolationTicks NavViolationTicks WaterBand{Above Below} ForcedLockSeconds StopOnViolation}`(**주기 키 없음 — `Config.Aircraft.Check.CheckInterval` 공용**) `Exit{Candidates SideOffset Lift}` `NavMaskNet{MaxPayloadChars}` `Client{Keys{Slot CycleSlot} VelocityMaxForce AlignMaxTorque AlignResponsiveness InputDeadzone HudRefreshInterval NavFetchRetrySeconds NavFetchMaxAttempts WaitForChildTimeout}` `Stats[함선 ID]{MaxSpeed ReverseRatio Acceleration Deceleration Brake TurnRate StillTurnRatio TurnFullSpeedRatio Draft}` | logic·server·client(읽음) |
| `Vehicle.Summon` | `EnabledClasses.Ship = true` · `RangeByKind = { Ship = 220 }`(없는 종류는 `Range`) | logic·server |
| `VehicleWeapons` | `VWpn_NavalGun_T1`·`VWpn_HeavyNavalGun_T1`·`VWpn_ShipMissile_T1`(포탑 무기, `Mount.PivotOffset` = 두 함선 `Turret` 박스 중심 (0, 7.5, -34)) | server·client(읽음) |
| `Projectile.BalanceTarget.HitRatio` | 함포 3종 명중률 | logic(밸런스) |
| `Ui.ShipHud`·`Strings.Ship`·`Strings.Vehicle.{ShipNavBlocked,SpeedWithWarning}`·`Strings.VehicleWeapon.Names` | 표시 순서 42·전환 버튼 110px·안내 알약·문구 | logic·client(자기 구역 값만 조정) |
| `Net.RateLimitOverrides["Ship.GetNavMask"]` | 1/2 | server |
| `Debug.Ship` | `VerboseLog DisableNavCheck`(라이브 false) | server |
관계(설계자의 `ship_config.spec` 이 검사): 함선 3종 ↔ `Stats` 키 완비·구축함 > 전함 > 항모(최고 속도·가속·선회)·`StillTurnRatio < 1`·흘수 + 2 ≤ 선체 높이·**`ProbeMargin` 지점의 해안·최소 폭 강 둑 깊이 ≥ 최대 흘수**·`ProbeMargin` > 최대 반폭·`SpeedTolerance > 1`·`CheckInterval(공용) × ViolationTicks ≥ 1`·`NavViolationTicks ≥ 2`·수면 대역 > 수직 속도 상한·**부두 끝에서 `RangeByKind.Ship` 이 최소 한 지점에 닿고 기본 `Range` 로는 안 닿고 군인 스폰 패드에서는 안 닿음**·항모가 부두에 안 겹침·지점끼리 안 겹침·함포 탄속 ≥ 함선 최고 속도 × 1.5·한 척 동시 투사체 ≤ `MaxPerOwner`·같은 차량 포탑 무기의 `PivotOffset`·방위 한계 동일·`Turret` 박스가 좌석과 안 겹침·`NavMaskNet.MaxPayloadChars` > 맵 격자 base64 길이.

## 5. Names (추가됨)
`Remote.ShipGetNavMask = "Ship.GetNavMask"`, `VehicleWeapon.{NavalGun,HeavyNavalGun,ShipMissile}`. 그 밖의 `Attr`·`Tag`·`Folder` 추가는 **없다**(함선 상태는 로컬 계산·기존 `VehicleDriver`/`VehicleHealth`/`VehicleSpeedScale`/`VehicleSeatRole`/`TurretYaw·Pitch` 사용).

## 6. 리모트 프로토콜
| 이름 | 종류·방향 | 인자 → 서버 검증 / 반환 |
|---|---|---|
| `Ship.GetNavMask` | RemoteFunction C→S | 인자 없음(있어도 무시) → `Packed?`(`NavPack.Packed`: `{ Version, OriginX, OriginZ, CellSize, Cols, Rows, Data }`). 맵 계획이 없으면 nil. 응답은 서버가 한 번 만들어 캐시한 값이라 클라이언트 입력에 의존하지 않는다. 호출 제한 1/2. 클라이언트는 응답을 `NavPack.decode` 로 형식 검사해 통과분만 채택 |
그 밖에 새 리모트는 없다. 함선은 6a `Vehicle.Summon`·`Vehicle.Exit`·`Vehicle.GetState`, 6b `Vehicle.Fire(slot, direction, clientTime, seq)`(slot 1~2)·`Vehicle.Reload`·`Vehicle.Aim`·`Vehicle.WeaponGetState`·`Vehicle.WeaponState`·`Projectile.Spawned/Ended` 를 그대로 쓴다. 조종 의도는 서버에 가지 않는다(위치·속도 점검만). 소환 가능 여부·해금·지점·쿨다운·피해·항행 판정은 전부 서버가 정한다.

## 7. 수명주기·Priority
서버: 새 서비스 없음(`VehicleService` 76·`VehicleWeaponService` 78 에 추가). Heartbeat 누적기 `VehicleService` 3개(지상 점검·고속 점검(항공+함선 공용)·기본 차량), 연결은 Janitor, `Init` 재호출에도 겹치지 않음(항행 마스크 핸들러 포함), 대기 금지. 클라이언트: `ShipDriveController` **73**(`AircraftController` 72 뒤), `ShipController` **74**. `Init`: `PlayerGui` 가 없으면 `Start` 가 기다려 View 생성, 제약·Heartbeat 는 함선 운전 중에만(연결 수 시험 대상), 항행 마스크 조회 스레드는 `Start`. 서비스·컨트롤러끼리 `require` 하지 않고 `ctx.Services`/`ctx.Controllers` 로 쓴다(없으면 nil 검사). `profile_write_window.spec` 이 `Init` 의 Net 수신을 잡는다(클라이언트는 `Net.invokeServer` 만 쓴다).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 7b(항모 갑판·수리) | 항모 = 7a 의 `Mil_Carrier_T1`(선체 40×14×200, 윗면 = 중심 + 7, 갑판 소환 지점은 7b 가 `Pads` 에 더한다). `Data/Vehicles.Info[항공기].Size`·`SummonPadKind = "Air"`(6c). **빈 함선은 `Anchored = true`**(갑판 위 항공기 이륙 시 항모가 움직이지 않는다 — 운전 중인 항모 위 소환은 7b 가 판단). `Config.Aircraft.Altitude.MinHeight` 는 지면 기준이라 갑판 높이(수면 + 8)는 7b 가 확인. 수리 = 함선 내구도 회복 API 가 아직 없다(`VehicleService.damage` 만) — 7b 가 `heal` 류를 더한다. `record.Ship`·`ShipDrive.hullCenterY` 재사용 |
| 8(방공) | 함선도 `VehicleService.damage`/`applyDamage` 피해자(6a `Kind` 배율). 방공 표적은 괴수라 영향 없음 |
| 9(건물 파괴) | 함포 폭발은 6b `ProjectileService.Exploded(…, kind = "Heavy")` 로 이미 나간다(구독만). 함선이 건물에 닿아도 부서지지 않는다(항행 제한이 해안 밖으로 못 가게 한다) |
| 10(개조) | `setSpeedScale` 은 `ShipDrive`(스케일 곱)·`ShipCheck`(한도)가 읽는다(함선 개조는 사양에 없음 — 민간 차량 대상) |
| 12(모바일) | `Config.Ui.ShipHud` 최종 배치·`ShipHudState.layout` 겹침 허용치를 0 으로 |
| 13(성능) | `VehicleService.getCounters()`(`ShipChecks`)·Heartbeat 누적기 3개·`Ship.GetNavMask` 1회 응답 약 42 KB·클라이언트 디코드 1회(약 31 KB)·운전 중 프레임당 탐침 1점 |
| 모든 단계 | 차량 Attribute 는 `VehicleService`, 포탑 Attribute 는 `VehicleWeaponService`, 피해는 `CombatService.applyDamage` 로만 |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름, `tests/unit/ship/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식의 시뮬레이션 스펙(실제 `VehicleService`·`VehicleWeaponService`·`CombatService`·`ProjectileService` 소스를 가짜 세계에서 실행).
**9.1 test-support(가장 먼저)** — `shipworld.spec`·`serviceworld_ship.spec`·`clientworld_ship.spec`: `ShipWorld` 가 `opts.ship`(= `opts.projectile` 위에 추가, 6c `AircraftWorld` 패턴)을 켠 세계에 설치. 서버: ① 해군기지가 있는 가짜 플랜(`ShipWorld.defaultBases()` = 지상 기지 + `BaseNaval`: `ShipSpawns` 3곳(Yaw 270)·기지 군인 패드·부두 끝 위치 상수 `PIER_STAND`, 좌표는 `Config.Map` 식과 같게) + `world.unlock(player, "Mil_Destroyer_T1")` ② 가짜 `MapService.getWaterY()`·`isNavigable(x, z)`(`world.setNavigable(fn | 사각형 목록)`)·`getPlan().Terrain.Water`(작은 가짜 `WaterGrid` — `NavPack.encode` 가 읽는 필드) ③ 함선 모델(`Assets/Vehicles` 로 생성)·`world.addShip({ VehicleId, Position, Yaw, Driver })`·`world.addShipCaptain(이름, { position, unlock })`·`world.moveVehicle`·`world.setVelocity` ④ `world.stepShip(초?)`(= 공용 점검 틱 한 번, `stepAircraft` 와 같은 시계)·`world.sailShip(모델, 속도, 초)`(표본 간격마다 이동 → 속도 → 한 틱) ⑤ `Anchored` 기록. 클라이언트: ⑥ 가짜 `Net.invokeServer("Ship.GetNavMask")` 응답(`world.setNavMaskResponse(Packed | nil | 오류 | 함수)`·호출 횟수) ⑦ 가짜 `Workspace` Attr `MapReady` ⑧ `world.addDrivenShip(ID, { position, yaw })`·`world.integrateShip(모델, 초)`(제약 속도·자세대로 옮김, 6c `integrateAircraft` 와 같은 방식) ⑨ `ShipDriveController` ↔ `ShipController`·`VehicleController` 사이 `controllers`. 기존 시험의 기본 동작은 그대로(옵션을 켰을 때만).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| 조종: 기종별 가감속(구축함 > 전함 > 항모)·후진 비율·**정지 중에도 느리게 선회·선회 각속도가 속력에 비례**·선회 부호·후진 조타 반전·`scale`·비정상 입력·`dt <= 0`·수면 높이 P 제어(위·아래·상한·`SurfaceY` nil)·`hullCenterY`·`measuredSpeed`·`maxSpeed` | `shipdrive.spec`(logic) |
| "**함선은 기준 미만 구간에 진입할 수 없다**": 탐침점 항행 불가면 전진 속도 0(후진·선회 허용)·정지 중 막힌 쪽 가속 불가·탐침 거리 = 반길이 + `ProbeMargin`·`Navigable` nil 이면 막지 않음·`Blocked` 플래그 | `shipdrive_nav.spec`(logic) |
| "서버 권한": 수평 속도 점검(정상 항해 무위반·연속 위반 → `Speed`·순간 이동·지연 몰림 면제·위반 중 기준 불변·`SpeedScale`)·**수면 대역**(위·아래 경계 포함 안 됨·즉시)·**항행 불가 연속 → `Nav`**(한 번 지터 무시·`NavTicks` 리셋·항행 불가 위치 비채택)·비유한·`Navigable` nil 이면 항행 점검 생략 | `shipcheck.spec`(logic) |
| 항행 마스크 압축: 왕복 일치·비트·base64 형식·클래스 선택·조작 입력 → nil·결정적·입력 불변 / **실제 3a 마스크와 모든 셀 중심·경계·맵 밖·NaN 에서 서버 `NavMask.isNavigableIn` 과 일치** | `navpack.spec`·`navpack_plan.spec`(logic, `tests/support/MapKit`·`MapTestConfig` 로 작은 실제 계획 사용) |
| 소환 규칙(`VehicleRules`): `rangeFor`(종류별·없으면 기본)·**`pickPad` 가 Ship 에만 큰 범위**(경계 포함·다른 종류 무영향)·`deckExitCandidates`(순서·좌표·높이·이름 오류) | `vehiclerules_ship.spec`(logic) |
| HUD: `NavBlocked` 문구(속도 뒤 경고, 아니면 6a 와 같음)·함선 전환 버튼(터치 ∧ 슬롯 ≥ 2)·PC 안내·배치(360x640·667x375·844x390·932x430·1280x720·1920x1080: 화면 안·점프/스틱/메뉴와 안 겹침·허용치 고정) | `vehicleuistate_ship.spec`·`shiphudstate.spec`(logic) |
| "인간 수십 명이 … 잡는다"를 깨지 않고 함포가 기여: 함포 3종 각각 소총 1명보다 강함·구축함 + 전함 편대(예: 각 3척)의 지속 DPS 합이 가장 단단한 괴수를 `MaxSeconds` 안에 잡고 함선 `FewUnits` 척은 가장 약한 괴수를 `MinSeconds` 안에 못 잡음 + 5a 소총·6b `heavy_balance`·6c `air_balance` 그대로 통과 | `ship_balance.spec`(logic) |
| 변이 시험(순수, `tests/support/Mutate`): 종류별 범위 무시(`rangeFor` 가 항상 기본)·탐침 삭제·정지 중 선회 삭제·수면 P 제어 삭제·항행 불가 점검 삭제·수면 대역 삭제·수평 속도 점검 삭제·마스크 비트 반전·좌표→셀 규칙 변경·`NavBlocked` 문구 삭제 | `ship_logic_mutation.spec`(logic) |
| 서버 소환: **해군기지 지점에서만**(지상 패드만 있으면 `NoPad`)·**부두 끝(`PIER_STAND`)에서 소환 성공·기지 군인 패드 위치에서 `NoPad`**·세 척 모두 해금(서버 `ShopService.isUnlocked`)·위치 = 지점 x·z, 높이 = `hullCenterY`, 방향 = 지점 Yaw·`Tag.Vehicle`·Attr·**항모 예외 실제 흐름**(항모 소환이 전차를 디스폰하지 않고, 전차 소환이 항모를 디스폰하지 않고, 새 항모는 이전 항모만 교체)·플레이어당 1대(구축함 소환이 전함 디스폰)·`PadBusy`(세 지점이 차면)·`Disabled`(설정 사본) | `vehicleservice_ship_summon_sim.spec`(server) |
| 서버 점검·빈 배 고정: 정상 항해 무영향·속도 위반 → 되돌림·속도 0·운전자 내림·잠금·카운터(`ShipChecks`·`Forced.Speed`)·**해안(항행 불가) 연속 → `Nav`**·수면 높이 이탈 → `Water`·비유한·운전자 없으면 점검 없음·강제 정지 뒤 표본 재시작·공용 틱(항공과 같은 틱·누적기 수 3)·`Init` 재호출·**소환 직후·내린 뒤·파괴 뒤 `Anchored = true`, 운전석에 앉으면 풀리고 네트워크 소유권 이전** | `vehicleservice_ship_check_sim.spec`(server) |
| 서버 갑판 하차: 좌석 곁 갑판 위 위치(물 높이 위)·막히면 다음 후보·파괴·강제 정지·`Vehicle.Exit` 모두 같은 위치 규칙·지상 차량 하차 불변 | `vehicleservice_ship_exit_sim.spec`(server) |
| 서버 항행 마스크 제공: `Ship.GetNavMask` 응답이 `NavPack.decode` 를 통과하고 모든 셀이 가짜 `isNavigable` 과 일치·계획 없으면 nil·두 번째 호출은 같은 캐시·호출 제한 설정·`Init` 재호출에 핸들러 하나 | `vehicleservice_ship_navmask_sim.spec`(server) |
| 서버 함포(실제 `VehicleWeaponService`·`ProjectileService`): 운전자만 쏜다(승객 거절)·슬롯 1·2 각자 탄창·원점 = 서버 계산(포탑 `PivotOffset`)·방위 전방위 허용·`Vehicle.Aim` 이 슬롯 1 무기 한계로 포탑 Attr 갱신·항모는 무기 없음(`NoWeapon`)·탄약 차량에 귀속·폭발 피해로 괴수/차량 피해·`Fired` | `vehicleweaponservice_ship_sim.spec`(server) |
| 종단 흐름: 부두에서 소환 → 탑승 → 항해(`sailShip`) → 해안에 닿아 `Nav` 강제 정지 → 재탑승 → 함포 발사 → 파괴 | `ship_flow_sim.spec`(server) |
| 변이 시험(서버): Ship 지점 `Pads` 추가 삭제·종류별 범위 삭제·항행 불가 점검 삭제·수면 대역 점검 삭제·수평 속도 점검 삭제·항모 예외 삭제·승객 사격 허용·빈 배 고정 삭제·갑판 하차를 지상 규칙으로 되돌림·해금 검사 삭제 | `ship_server_mutation.spec`(server) |
| 클라이언트 조종: 함선 운전석에서만 제약 생성(`VectorVelocity`·`AlignOrientation`)·승객석·지상 차량·항공기·괴수는 제약 없음·입력 → 속도·방위(`VehicleSeat` / `MoveDirection`)·**키 바인딩 없음(`ContextActionService` 호출 0)**·내리면·사망·파괴·진영 변경 시 제약 파괴·수면 유지(`SurfaceY`)·**해안 앞에서 전진 속도 0**·Heartbeat 연결 수 | `client_ship_drive_sim.spec`(client) |
| 클라이언트 항행 마스크: `MapReady` 뒤 한 번 조회·성공하면 탐침 활성·**nil·형식 불량 응답은 `NavFetchRetrySeconds` 뒤 재시도(상한 `NavFetchMaxAttempts`)·마스크 없으면 막지 않음**·조회 중 운전해도 멈추지 않음·`isNavMaskReady` | `client_ship_navmask_sim.spec`(client) |
| 클라이언트 HUD(PC·모바일): 함선 운전자일 때만 보임·터치 전환 버튼(슬롯 ≥ 2)·항모는 안 보임·PC 안내·`ResetOnSpawn = false`·모바일 배율·**6a 운전 HUD 가 막히면 '항행 불가 구간' 문구**·실제 연결 결과 = 순수 배치 | `client_ship_hud_sim.spec`(client) |
| 클라이언트 무기 슬롯: `1`/`2`/`Q`/전환 버튼 → `VehicleWeaponController` 활성 슬롯·발사 `Vehicle.Fire` 의 slot 인자·채팅 중 무시·승객·항공기에서는 동작 안 함 | `client_ship_weapon_slot_sim.spec`(client) |
| 변이 시험(클라): 승객석에서 제약 생성·내려도 제약 유지·탐침 삭제·마스크 형식 검사 삭제·슬롯 키 무시·`NavBlocked` 전달 삭제 | `ship_client_mutation.spec`(client) |
| 정합(이미 통과 중·읽기 전용) | `ship_config.spec`(설계자) |
기존 1~6c 스펙을 깨지 않는다(`names.spec`·`config.spec`·`project_sync.spec`·`heavy_balance`·`air_balance`·`monsterstats_balance`·`vehicleservice_*`·`vehicleweapon*`·`client_vehicle*`·정적 점검 포함). 전체 게이트는 약 50초.

## 10. 결정·위험·미결
- 결정: `docs/DECISIONS.md` **D-172~D-186**(소환·설정 위치 / 조종 모델·`Config.Ship` / 항행 제한 3층 / `NavPack` / `ShipCheck` / 수면 유지·빈 배 고정 / 흘수·깊이 / 소환 지점 범위 / 점검 틱 공용화 / 충돌·침몰 없음 / 함포 / 갑판 하차 / UI·슬롯 전환 / 하지 않는 것 / 설계 기록).
- 위험(Studio·실제 엔진에서만 확인 — §11): ① **빈 배 `Anchored`**: 용접 어셈블리 전체가 고정되는가·`Anchored = false` 직후 `SetNetworkOwner` 가 통하는가·고정된 배 위 승객·하차한 사람이 서 있는가 ② `LinearVelocity` Vector + 수면 P 제어로 200 studs 선체가 `Terrain` 물에서 안정적인가(물이 부력을 주지 않는지·해저 접촉)·`AlignOrientation` yaw 추종 ③ 탐침 1점의 한계: 정지 중 선회로 선수·선미가 해안을 스치거나 강 둑에 걸림(서버는 선체 중심만 본다) ④ `Ship.GetNavMask` 응답 약 42 KB 의 전송·디코드 시간(접속 직후 한 번)·`MapReady` 보다 먼저 호출되는 경우 ⑤ 함선 지점 3곳이라 3척을 넘기면 `PadBusy`(`Config.Map.BaseKinds.Naval.ShipSpawnOffsets` 확장은 계획 해시를 바꿔 3b 시험이 영향 — 미결) ⑥ 부두 끝에서 `RangeByKind.Ship`(220) 안 소환 가능 여부·소환 시 선체가 부두와 겹침(다른 함선과의 겹침은 수정 — 패드 점유 판정이 함선 선체 상자 `Hull` 을 봐서, 주차한 긴 함선이 걸친 지점은 `PadBusy`. 새로 소환되는 선체가 기존 지상 차량과 겹치는 경우는 미결) ⑦ 함포 투사체가 자기 선체·포탑에 맞는가(원점 = 포탑 중심 + 조준 × `MuzzleLength`)·포탑 박스가 회전하는 모습 ⑧ 움직이는 배 위에서 캐릭터가 미끄러지는가·갑판 하차 위치 ⑨ 모바일 버튼 겹침(전환·발사·재장전·하차·점프) ⑩ 점검 틱 공용화로 항공 점검 주기를 바꾸면 함선도 바뀜.
- 미결(이번에 결정하지 않음): 함선 지점 추가·탐침 다점·함선 충돌/좌초 피해·침몰 연출·소리·항모 갑판 소환·수리(7b)·운전자가 내린 함선의 표류.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio 에서만 확인되는 것: 위 위험 ①~⑩, 함선 조작감(구축함·전함·항모의 가속·선회·후진 차이·정지 중 선회)·해안·좁은 강 앞에서 멈춤 + '항행 불가 구간' 문구·부두에서 소환 창으로 소환되는 위치와 방향(동쪽 앞바다)·항모가 전차 소환으로 사라지지 않고 새 항모만 교체되는지·갑판 하차(물에 빠지지 않음)·PC(`1`/`2`/`Q` 무기·`Space` 하차)·모바일 전환 버튼 위치·함포·주포·미사일 발사 감과 포탑 회전·`Debug.Ship`·바다형 괴수가 함선을 때리는 높이.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저) | 이 문서 §3.6·§3.8·§9.1, `tests/support/{ServiceWorld,ClientWorld,VehicleWorld,AircraftWorld,ProjectileWorld}`, `tests/unit/aircraft/{aircraftworld,serviceworld_aircraft,clientworld_aircraft}.spec`, `Assets/Vehicles`, `Data/Vehicles`, `Config/{Ship,Vehicle,Map,Aircraft}`, `Logic/{BaseLayout,NavMask}` | `tests/support/ShipWorld.luau`(새), `tests/support/{VehicleWorld,ServiceWorld,ClientWorld}.luau`(`opts.ship` 최소 확장만), `tests/unit/ship/{shipworld,serviceworld_ship,clientworld_ship}.spec.luau` |
| **ship-logic** | §3.1~3.5·스텁 머리말, `Logic/{AircraftDrive,AircraftCheck,VehicleDrive,VehicleCheck,AircraftHudState,VehicleUiState,VehicleRules,NavMask,MapSpace}`(선례), `tests/support/Mutate`·`MapKit`·`MapTestConfig`, `tests/unit/projectile/heavy_balance.spec`·`aircraft/air_balance.spec`·`map/navmask.spec`, `Config/{Ship,Ui,Strings,VehicleWeapons,Monster,Combat,Projectile,Map}` | `src/shared/Logic/{ShipDrive,ShipCheck,NavPack,ShipHudState}.luau`, `src/shared/Logic/{VehicleRules,VehicleUiState}.luau`(§3.5 추가만), `tests/unit/ship/{shipdrive,shipdrive_nav,shipcheck,navpack,navpack_plan,vehiclerules_ship,vehicleuistate_ship,shiphudstate,ship_balance,ship_logic_mutation}.spec.luau` |
| **ship-server**(test-support·ship-logic 뒤) | §3.6·§3.7·§7, `Services/{VehicleService,VehicleWeaponService,CombatService,ProjectileService,MapService}`, `server/Vehicle/VehicleBody`, `Logic/Ship*`·`NavPack`·`VehicleRules`(**실제 구현**), `Config/{Ship,Vehicle,Map,Debug,Aircraft}`, D-172~D-186, `tests/support/*` | `src/server/Services/VehicleService.luau`(§3.6 추가만), `tests/unit/ship/{vehicleservice_ship_summon_sim,vehicleservice_ship_check_sim,vehicleservice_ship_exit_sim,vehicleservice_ship_navmask_sim,vehicleweaponservice_ship_sim,ship_flow_sim,ship_server_mutation}.spec.luau` (`VehicleWeaponService`·`VehicleBody` 는 변경 없음 예상 — 필요하면 요청 사항) |
| **ship-client**(test-support·ship-logic 뒤) | §3.8·§7, `Controllers/{AircraftDriveController,AircraftController,VehicleController,VehicleDriveController,VehicleWeaponController}`, `Ui/{AircraftHudView,VehicleHudView,VehicleWeaponHudView}`, `Logic/{Ship*,NavPack,VehicleUiState,VehicleWeaponHudState,MapLoadingState}`(**실제 구현**), `Config/{Ship,Ui,Strings,Platform,Vehicle,Map}`, D-173~D-175·D-184 | `src/client/Controllers/{ShipDriveController,ShipController}.luau`, `src/client/Controllers/VehicleController.luau`(§3.8 추가만 — 기존 시험 불변), `src/client/Ui/ShipHudView.luau`, `tests/unit/ship/{client_ship_drive_sim,client_ship_navmask_sim,client_ship_hud_sim,client_ship_weapon_slot_sim,ship_client_mutation}.spec.luau` |
`Names.luau`·`Config/*`·`Data/*`·`Assets/*` 스캐폴딩은 설계자 소유(읽기 전용, 값 조정만 허용). `tools/check/apinames_allow.txt` 는 새 Roblox API 이름이 생기면 이유와 함께 추가만 한다(함선 구동은 6c 와 같은 `LinearVelocity`·`AlignOrientation`·`Anchored` 속성이라 추가가 필요 없을 것으로 본다). 서버·클라이언트 패키지는 시험 지원이 끝나기 전에 순수 로직 호출만으로 개발해도 되지만 연결부 시뮬레이션 스펙은 test-support 가 끝난 뒤 쓴다. 통합 단계가 `lune run scripts/check fix` 전체 통과를 확인하고 `PROGRESS.md`·이 문서의 "결과"를 채운다.

## 13. 결과 (통합 단계가 채움)

### 구현 요약
- **순수 로직**: `Logic/{ShipDrive,ShipCheck,NavPack,ShipHudState}`(스텁 미구현 잔존 없음), `Logic/VehicleRules`(`rangeFor`·`deckExitCandidates`·`pickPad` 범위), `Logic/VehicleUiState`(`NavBlocked`).
- **서버**: `VehicleService`(함선 지점 `Pads`·소환 자세·빈 배 `Anchored`·갑판 하차·공용 고속 점검 틱 `fastElapsed` 의 `runShipChecks`·`Ship.GetNavMask` 핸들러·카운터 `ShipChecks`). `VehicleWeaponService`·`VehicleBody` 는 변경 없음(함포가 6b 경로를 그대로 탐 — `vehicleweaponservice_ship_sim.spec` 확인).
- **클라이언트**: `ShipDriveController`(73)·`ShipController`(74)·`Ui/ShipHudView`, `VehicleController`(`NavBlocked` 전달, 운전자일 때만).
- **시험 지원**: `tests/support/ShipWorld.luau`(+ `ServiceWorld`·`ClientWorld`·`VehicleWorld` 의 `opts.ship`).
- **검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build), 테스트 7135개·스펙 270개(6c 6587개·244개 대비 +543개·+26 스펙, 게이트 약 64초). `tests/unit/ship/` 26개 스펙(541개 테스트).
- **공개 API 한눈에**: 서버 신규 공개 함수 없음(`VehicleService.getCounters()` 에 `ShipChecks`, `Forced` 에 `Nav`·`Water` 사유). 순수 `ShipDrive.{step,newState,measuredSpeed,maxSpeed,turnRate,hullCenterY}`·`ShipCheck.{newCheck,checkStep}`·`NavPack.{encode,decode,isNavigable,byteCount}`·`ShipHudState.{compute,layout}`·`VehicleRules.{rangeFor,deckExitCandidates}`. 클라이언트 `ShipDriveController.{getShipInfo,isNavMaskReady,getState}`.

### 마무리 단계(최종 게이트·문서·커밋)
- 최종 게이트 첫 실행에서 정적 점검 `apinames` 가 `VehicleService.collectVehiclePoints` 의 `cframe.RightVector`(함선 선체 상자 축)를 존재하지 않는 API 로 의심해 실패했다. `CFrame.RightVector` 는 `LookVector` 와 같은 공식 `CFrame` 속성이라 `tools/check/apinames_allow.txt` 에 출처와 함께 등재했다(D-187). 코드는 바꾸지 않았다.
- 재실행 `lune run scripts/check fix` 모두 통과(stylua·selene·tests·requires·apinames·build, 약 66초), `lune run tests/run` 통과 7135·실패 0·스펙 270개(7a 시작 전 6587개·244개 대비 +548개·+26 스펙).
- 리뷰 보류 항목 없음.

### 통합 단계 점검
- 게이트는 첫 실행에서 통과(구현자가 보고한 `ship_flow_sim` selene 1건은 이미 해소돼 있었다).
- 계약 대조: 리모트 이름 `Ship.GetNavMask`·컨트롤러 Priority 73/74·`ctx.Controllers.ShipDriveController.getShipInfo` 연결(`VehicleController`)·점검 누적기 3개·`Init` 의 핸들러 등록을 코드에서 확인. 계약 §9.2 의 모든 스펙 파일이 `tests/unit/ship/` 에 있다.

### 계약 구체화(구현자 보고 반영)
- `ShipCheck.checkStep` 의 `MaxSpeed` 는 `ShipDrive.maxSpeed(stats, scale)` 의 유한한 양수여야 한다(아니면 `error`). `Verdict.NavTicks` 가 있고 `Stop` 일 때 `ReturnTo` 는 `LastGood` 복사본이다.
- 클라이언트는 `ShipDrive.newState(yaw, speed)` 로 상태를 만들고 매 프레임 `state.Speed = ShipDrive.measuredSpeed(state, vx, vz)` 로 되먹인다. `ctx.Navigable` 은 `NavPack.isNavigable` 을 묶은 `(x, z) → boolean`(nil 이면 막지 않음).
- `VehicleUiState.hudCompute` 의 `NavBlocked` 는 Visible 이면(승객 포함) 경고를 붙이므로 `VehicleController` 는 운전자일 때만 `getShipInfo().Blocked` 를 넘긴다.
- 시험 세계: 항행 사각형은 20 studs 셀 경계(원점 -200)에 맞출 것. 해안선 x=500, 함선 지점 (790, 210/300/390), 부두 끝 `ShipWorld.PIER_STAND` = (650, 300). 함선 모델은 `VehicleService` 가 Parent 한 뒤 `Anchored` 추적이 시작되어 첫 기록은 그 시점 값이다.

### 알려진 한계
- 연결부는 가짜 Roblox 환경에서만 시험(위험 ①~⑩ 은 Studio 확인, `PROGRESS.md` 사용자 직접 확인 목록).
- 항모 갑판 소환·수리(7b), 함선 충돌 피해·침몰 연출·소리·연료·파도·부력·승객 사격·탐침 다점은 없다(D-181·D-185). 탐침은 1점이라 정지 중 선회로 선수·선미가 해안을 스칠 수 있다(서버는 선체 중심만 본다).
- 함선 지점 3곳이라 4척째 소환은 `PadBusy`. 지점 추가는 계획 해시를 바꿔 3b 시험에 영향(미결).
- 좁은 폰 화면 HUD 겹침 허용치(`shiphudstate.spec`)는 12단계에서 0 으로.

### 인수인계 (7b 이후)
- **7b**: `record.Ship`·`Anchored`(빈 배 고정 — 갑판 위 항공기 이륙 시 항모 안 움직임)·`ShipDrive.hullCenterY`·항모 선체 40×14×200(윗면 = 중심 + 7) 재사용. 수리는 `VehicleService` 에 `heal` 류 추가 필요(현재 `damage` 만). `Config.Aircraft.Altitude.MinHeight` 는 지면 기준이라 갑판 높이(수면 + 8) 확인.
- **8·9·10·12·13**: §8 표 그대로. 13 은 `getCounters().ShipChecks`·`Ship.GetNavMask` 1회 응답 약 42 KB·운전 중 프레임당 탐침 1점.
