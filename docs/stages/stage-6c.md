# 6c단계 설계 계약 — 군 항공 차량(전투기·헬리콥터)과 항공 무장 [6단계 3/3]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-157~D-170**, 그리고 D-014·D-020·D-082~D-156), 이전 계약 `stage-6a.md`(§3.6·§3.9·§8), `stage-6b.md`(§3.4·§3.5·§3.7·§8), `stage-5b.md`(§3.6 비행 점검 선례).
구현자는 자기 소유 파일(§12)만 수정한다. 6a·6b 파일 수정은 **동작을 보존하는 추가만**(기존 공개 API·시험 불변). 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다. 7(항모 갑판)·9(건물 파괴)·10(개조)이 이 단계의 `Size`·`Exploded`·`Attr` 에 의존한다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/Aircraft.luau`(새) · `Config/{Vehicle(Air 켬),VehicleWeapons(항공 4종),Projectile(HitRatio·MaxPerOwner 16),Net(Vehicle.Fire 12/18),Strings(Aircraft·무기 이름),Ui(AircraftHud),Debug(Aircraft)}` · `Names.VehicleWeapon` 4개(Attr·Tag·Remote 추가 없음) · `Data/{Vehicles(FlightModel·Weapons),VehicleWeapons}` · `Assets/Vehicles`(Wing/Tail/Rotor/TailBoom 회색 박스) · `Logic/{AircraftDrive,AircraftCheck,AircraftCrash,AircraftHudState}`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다) · `Logic/VehicleWeapon`(`clampFixed`·`clamp`·`cycleSlot` 스텁, `Mount` 타입 추가) · `Logic/VehicleUiState`(`HudInput.ExitKey` 타입) · `tools/check/apinames_allow.txt`(`BindActionAtPriority`·`UnbindAction`) · `tests/unit/aircraft/aircraft_config.spec.luau`(통과 중) · 값이 뒤집힌 6a·6b 시험 8개의 단언 갱신(D-170). 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- 군대: "포인트 해금(영구) = 전차, 전투기, 헬리콥터, 미사일 발사기, 구축함, 전함, 항공모함. 지상 차량과 항공기는 기지에서, 함선은 해군기지 앞바다에서 소환한다." / 항공모함(7단계): "항공 유닛(전투기·헬리콥터)을 갑판에서 소환할 수 있고 항공기 데이터의 Size 필드(Normal/Oversized) 중 Oversized 는 갑판 소환을 거부한다."
- 차량 공통: "플레이어당 가장 최근 소환 1대만 유지, 군 차량에 민간인·민간 차량에 군인 탑승 가능." / 건물 파괴: "중화기(전차/미사일/함포/항공 무장)" / 서버 권한, PC·모바일 모두 지원, 3D 디자인 추측 금지(회색 박스 + 이름표), 기존 작품 연상 이름 금지.
### 하는 것
(1) 항공 소환 켜기(Air 패드) (2) 전투기·헬리콥터 조종(클라이언트 물리 + 순수 `AircraftDrive`) (3) 서버 3차원 점검(`AircraftCheck`)·충돌 피해 추정(`AircraftCrash`) (4) 항공 무장 4종 + 고정 포 조준 원뿔 + 무기 슬롯 전환 (5) 항공 HUD(`AircraftHudView`)·PC/모바일 입력 (6) 시험 지원·시험.
### 하지 않는 것
D-169: 함선·항모(7) · 방공(8) · 건물 파괴(9) · 개조(10) · 소리 · 연료·실속 · 기체 간 충돌 · 승객 사격 · 활주로 전용 규칙 · 항모 갑판 소환(`Size` 필드만).

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/AircraftWorld.luau`(새), `VehicleWorld`·`ServiceWorld`·`ClientWorld`(`opts.aircraft` 최소 확장) | 시험 지원 | 공군기지 Air 패드가 있는 플랜·가짜 항공 좌석·속도(`AssemblyLinearVelocity`) 설정·충돌 주입·`ContextActionService`·지면 Raycast·`world.stepAircraft` | test-support |
| `Logic/AircraftDrive` | 순수 | 기종별 조종(목표 속도·자세·지상 모드)·입력 정리·한도·점검용 `maxSpeed3D`·`dynamics` | air-logic |
| `Logic/AircraftCheck` | 순수 | 3차원 속도 예산·고도 상하한·맵 경계·낙하 예외 | air-logic |
| `Logic/AircraftCrash` | 순수 | 속도 급감 → 충돌 추정·피해 | air-logic |
| `Logic/AircraftHudState` | 순수 | 항공 HUD 문구·버튼 보임·배치(겹침) | air-logic |
| `Logic/VehicleWeapon`(**추가만**), `Logic/VehicleUiState`(**추가만**) | 순수 | `clampFixed`·`clamp`·`cycleSlot` / `hudCompute` 의 `ExitKey` | air-logic |
| `Services/VehicleService`(**추가만**) | Roblox(서버) | 항공 점검·충돌 샘플러·강제 정지(공용)·카운터 | air-server |
| `Services/VehicleWeaponService`(**한 줄**) | Roblox(서버) | `clampAim` → `VehicleWeapon.clamp(포탑 여부, …)` | air-server |
| `Controllers/AircraftDriveController`(67) | Roblox(클라) | 운전석 항공기 구동(제약·입력·지면 프로브·키 먹기) | air-client |
| `Controllers/AircraftController`(72) + `Ui/AircraftHudView` | Roblox(클라) | 항공 HUD·터치 버튼·하차 키·무기 슬롯 입력 | air-client |
| `Controllers/{VehicleController,VehicleWeaponController}`(**추가만**) | Roblox(클라) | 항공기 하차 안내 키 전달 / 활성 슬롯·`VehicleWeapon.clamp` | air-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`. **규칙의 정본은 스텁 머리말**이며 아래는 요점·연결 방식이다.

### 3.1 `AircraftDrive`(D-158~D-160)
`step(cfg, model, stats, scale, state, input, ctx, dt) → (State, Output)`. `cfg = Config.Aircraft`, `model = Data/Vehicles.Info[ID].FlightModel`, `stats = cfg.Stats[ID]`, `scale = Attr VehicleSpeedScale`. 입력 `{ Throttle, Steer, Lift }`(-1~1), 문맥 `{ Clearance?, Altitude?, X, Z, Half? }`, 출력 `{ Velocity, Yaw, Pitch, Roll, Speed, Grounded, Altitude? }`(자세는 라디안, 조립 = `CFrame.Angles(0,yaw,0) * CFrame.Angles(pitch,0,0) * CFrame.Angles(0,0,-roll)`).
- **FixedWing**: 지상(활주) 모드 = 지면 거리 ≤ `GroundContactHeight` ∧ ¬(이륙 속도 이상 ∧ 기수 듦). 지상: 속도 0 부터 가속, 이륙 속도 전에는 기수 못 듦, 방향 전환은 속도 비례. 공중: 최저 비행 속도 아래로 안 내려감, 추력 입력 없으면 속도 유지, `Lift` 가 기수(없으면 수평 복귀), 선회 = 방위 회전 + 기울임, 최고 고도에서는 못 오름.
- **Rotary**: 전진·후진(`ReverseRatio`)·방위 회전·수직 속도(상승·하강 최고 속도 다름)·입력 0 이면 정지·호버, 지면에서 하강 못 함, 최고 고도에서 상승 못 함, 시각 자세(앞으로 갈수록 기수 숙임·선회 기울임).
- 공통: 맵 가장자리(`Bounds.EdgeMargin`) 안에서 바깥으로 향하는 수평 속도 성분을 상한 `sqrt(2·Bounds.EdgeBrake·(Half - 바깥 방향 위치))`로 자른다(일정 감속으로 가장자리에서 0. **한 프레임에 0 으로 만들면 서버 `AircraftCrash` 가 급감을 벽 충돌로 오인해 전투기가 즉사한다 — 6c 수정**). `Config.Aircraft.Bounds.EdgeBrake`(임시값)는 `2·EdgeBrake·EdgeMargin ≥ 최고 속도²` 를 만족해야 한다(`aircraft_config.spec`). `measuredSpeed(model, state, vx, vy, vz)` = 컨트롤러가 매 프레임 상태 `Speed` 로 되먹이는 속력(실제 자세 `LookVector` 가 아니라 직전 목표 자세 Yaw·Pitch 방향 투영 — 정렬 지연 중 cos 배 감소 방지. 전투기 지상은 수평 투영, 헬기는 수평 앞 방향). 전투기 지상 선회는 `Stats.GroundTurnFullSpeedRatio`(임시값 0.5, 이륙 속도 대비 전권 속도 비율). `maxSpeed3D(model, stats, scale)`·`dynamics(...) → { MaxDecel, TurnRate }`는 서버가 점검·충돌 한도에 쓴다. `newState(model, yaw, pitch, roll, speed)` = 운전석에 앉은 순간의 시작 상태.

### 3.2 `AircraftCheck`(D-162·D-163)
`newCheck(position, now)`·`checkStep(cfg = Config.Aircraft, check, { Position, Now, MaxSpeed, BaseY?, Half? }) → (Check, Verdict)`. 순서: 비유한(`Invalid`) → 경과 0 이하 무시 → 고도 상·하한(`Altitude`, 즉시) → 맵 경계(`Bounds`, 즉시) → 이동 예산 두 개(3차원 예산 + 낙하 예산, 낙하 예외로 아래 이동 중 `FallSpeed × dt` 는 3차원 예산에서 뺌) 위반 연속 `ViolationTicks` → `Speed`. 위반 중 기준(`LastGood`) 불변. `Verdict = { Stop, Reason?, Speed, Height?, Violations, ReturnTo? }`(6a `VehicleCheck.Verdict` 와 같은 필드 이름 — `forceStop` 이 그대로 읽는다).

### 3.3 `AircraftCrash`(D-164)
`newState(velocity, now)`·`step(cfg = Config.Aircraft.Crash, state, { Velocity, Now, Dynamics }) → (State, Result{ Impact, LossH, LossV, Severity, Damage })`. 허용 변화량 = `AllowanceFactor × dt × (MaxDecel + 이전 속력 × TurnRate)`, 수평 손실·수직 손실(아래로 가던 기체가 멈추거나 튕김) → 안전 한도 초과분 합 × `DamagePerSpeed`. `RepeatCooldown` 안의 추가 충돌 무시. 정상 착륙·이륙 활주·강하 회복은 피해 없음(스펙이 못 박는다).

### 3.4 `AircraftHudState`(D-167)
`compute(Input) → ViewModel`: 보임 = 운전석 ∧ `FlightModel` 있음. `StatusText`(고도·대기 속도)·`StateText`(지상/비행 중)·`CeilingWarn`·`UpDownVisible`/`UpText`/`DownText`(기종별)·`SwitchVisible`(터치 ∧ 슬롯 ≥ 2)·`HintVisible`/`HintText`(PC, 기종별 + 키 표시 이름)·`ExitKey`. `layout(uiAll, screen, isTouch, reserves, avoid?) → { Up, Down, Switch, Status, State, Hint }`: 항상 화면 안, 터치 버튼 ≥ 100px·서로·점프/스틱·`Ui.AircraftHud.MenuReserve`(왼쪽 위 Roblox 메뉴·채팅 아이콘 자리)와 절대 겹치지 않음, 상승·하강(·전환)은 흩어지지 않고 서로 `TouchGap` 간격으로 붙은 한 덩어리로 움직임(화면이 너무 좁으면 전환만 따로), `avoid`(6a 운전 HUD·6b 무기 HUD 결과 영역·`MapLoadingState.otherHudRects`·`VehicleUiState.openButtonRect`)와는 가능한 한 안 겹침(허용치는 스펙이 고정). PC 에서 터치 Rect·터치에서 Hint 는 크기 0.

### 3.5 `VehicleWeapon` 추가(D-165)
`clampFixed(mount, localDir) → Aim?`(원뿔 `ConeHalfAngle`·축 `ConeAxisPitch`, 방위·고각을 따로 자르지 않음, 반환은 `clampAim` 과 같은 `Aim`), `clamp(turret, mount, localDir)`(포탑 = `clampAim`, 고정 = `clampFixed`), `cycleSlot(count, current, step) → number`. `VehicleUiState.hudCompute` 는 `input.ExitKey` 가 있으면 그 키 이름으로 PC 하차 안내를 만든다(없으면 6a 와 같음).

### 3.6 `VehicleService` 추가(서버, Priority 76 그대로)
공개 API 시그니처는 6a 와 같고 `getCounters()` 에 키만 더한다: `AirChecks`, `Crashes`, `CrashDamage`(`Forced` 표에는 `Altitude`·`Bounds` 사유가 생길 수 있다). 신규 공개 함수 없음.
- **상태**: `VehicleRecord.Air = { Model: string, Stats: any, Check: AircraftCheck.Check?, Crash: AircraftCrash.State? }?` — 차량 생성 시 `Info.Class == "Air"` ∧ `Config.Aircraft.Stats[ID]` 가 있으면 만든다(`Check`·`Crash` 는 운전자가 앉을 때 `newCheck(Primary.Position, now)`·`AircraftCrash.newState(Primary.AssemblyLinearVelocity, now)`, 운전자가 내리면 nil). 6a 지상 점검(`VehicleRules.driveStats`)은 `Drive` 가 없는 항공을 이미 건너뛴다.
- **항공 점검 틱**(Heartbeat 누적기 하나 추가, 간격 `Config.Aircraft.Check.CheckInterval`): 운전자 있는 살아 있는 항공 레코드마다 ① `AircraftCheck.checkStep(Config.Aircraft, check, { Position, Now, MaxSpeed = AircraftDrive.maxSpeed3D(model, stats, Attr VehicleSpeedScale), BaseY = MapService.getGroundY(), Half = Config.Map.Size / 2 })`. `Stop` 이면 `Forced[reason] += 1`·`Log.warn`·6a `forceStop`(공용화: 잠금 시간 인자 = `Config.Aircraft.Check.ForcedLockSeconds`, `StopOnViolation` = `Config.Aircraft.Check.StopOnViolation`)·`Check`·`Crash` 를 새로 시작(`newCheck`·`newState`). ② `Stop` 이 아니면 `AircraftCrash.step(Config.Aircraft.Crash, state, { Velocity, Now, Dynamics = AircraftDrive.dynamics(...) })`; `Impact` ∧ `not Config.Debug.Aircraft.DisableCrashDamage` 이면 `services.CombatService.applyDamage({ Victim = 차량, Amount = Damage, Kind = Names.DamageKind.Environment, Source = Config.Aircraft.Crash.Source, HitPos = Primary.Position })`·`Crashes += 1`·`CrashDamage += Damage`. 파괴·탑승자 처리는 6a `damage` 경로가 한다(기본 `Kill`).
- 소환(`summon`)·좌석·내구도·정리·기본 차량은 종류와 무관하게 6a 그대로 동작한다(항공 소환은 `Config` 한 값).

### 3.7 `VehicleWeaponService` 한 줄
`Vehicle.Fire` ⑦ 의 `VehicleWeapon.clampAim(wcfg.Mount, …)` 를 `VehicleWeapon.clamp(isTurretWeapon(weaponId), wcfg.Mount, …)` 로 바꾼다(포탑 무기 동작 불변). `Vehicle.Aim`·포탑 Attribute 는 포탑 무기만 다루므로 변경 없음. 그 밖의 검증(운전자만·`seq`·시각·탄약·투사체 `spawn`)은 종류와 무관하게 그대로 동작한다.

### 3.8 클라이언트
- **`AircraftDriveController`(67)**: `Humanoid.SeatPart` 가 운전석(`Attr VehicleSeatRole == "Driver"`)이고 그 차량(`Tag.Vehicle` 조상)의 `Data/Vehicles.Info[VehicleId].Class == "Air"` ∧ `Config.Aircraft.Stats[ID]` 가 있을 때만 동작(멱등, 6a `VehicleDriveController` 와 같은 생애: 내림·사망·진영/스폰 변경·파괴(`VehicleHealth <= 0`)·`Destroy` 면 전부 파괴). 만드는 것: `PrimaryPart` 에 로컬 `Attachment`·`LinearVelocity`(`Attachment0`, `RelativeTo = World`, `VelocityConstraintMode = Vector`, `ForceLimitMode = Magnitude`, `MaxForce = Client.VelocityMaxForce`)·`AlignOrientation`(`Mode = OneAttachment`, `RigidityEnabled = false`, `MaxTorque`, `Responsiveness`). **매 프레임**: 입력 = 추력·선회는 `InputSource`(6a D-131)대로 `seat.ThrottleFloat/SteerFloat` 또는 `MoveDirection` 분해(`VehicleDrive.inputFromMove` 재사용, 그 모듈은 `require` 가능 — 클라이언트는 순수 모듈을 `require` 한다), `Lift` = `UserInputService:IsKeyDown(Keys.Ascend/Descend)` ± 터치 버튼(`AircraftController` 가 가진 눌림 상태를 `AircraftDriveController.setTouchLift(-1|0|1)` 로 전달) → `AircraftDrive.sanitizeInput` → 문맥(지면 거리 = `workspace:Raycast(Primary.Position, (0, -(Size.Y/2 + Client.GroundProbeDistance), 0))`, 제외 = 차량 Model + 내 캐릭터, `IgnoreWater`, 맞은 거리 - `Size.Y/2`; 고도 = `Primary.Position.Y - Size.Y/2 - Config.Map.GroundY`; `Half = Config.Map.Size / 2`) → `state.Speed`(FixedWing = 실제 속도의 앞 방향 성분, Rotary = 수평 앞 성분)·`state.Vy` 를 실제 속도로 덮어쓰고 → `AircraftDrive.step` → `VectorVelocity = Output.Velocity`·`AlignOrientation.CFrame = 조립한 자세`. 운전 중 `Client.SinkJumpKeys` 이면 `ContextActionService:BindActionAtPriority(Client.SinkActionName, 먹는 핸들러, false, Client.SinkPriority, Enum.KeyCode[Keys.Ascend], Enum.KeyCode[Keys.Descend])`(핸들러는 `Enum.ContextActionResult.Sink` 반환), 구동이 끝나면 `UnbindAction`. 공개: `AircraftDriveController.getFlightInfo(): { Speed, Altitude?, Grounded, FlightModel }?`(HUD 가 읽음, 운전 중이 아니면 nil), `setTouchLift(lift: number)`.
- **`AircraftController`(72)**: 항공 HUD(`AircraftHudState.compute/layout` → `AircraftHudView:Render/SetLayout`, 갱신 = 운전 중 Heartbeat 누적기 `Client.HudRefreshInterval`·좌석 변화), 하차 키(`Keys.Exit`, `gameProcessed` 아님 ∧ `GetFocusedTextBox() == nil` ∧ 항공기 좌석에 앉음 → `Net.fireServer(Names.Remote.VehicleExit)`), 무기 슬롯 키(`Keys.Slot[1..2]` 직접, `CycleSlot` 순환 → `controllers.VehicleWeaponController.setActiveSlot/cycleSlot`), 터치 상승/하강(눌러 있는 동안 `setTouchLift`)·무기 전환 버튼. `avoid` = `VehicleUiState.hudLayout` 의 `Status`·`Exit` + `VehicleWeaponHudState.layout` 결과 영역 + `MapLoadingState.otherHudRects` + `VehicleUiState.openButtonRect`. `VehicleController` 는 항공기 운전석일 때 `hudCompute` 에 `ExitKey = Config.Aircraft.Client.Keys.Exit` 를 넘긴다.
- **`Ui/AircraftHudView.new({ Parent, Config }) → View`**: `ScreenGui "AircraftHud"`(`ResetOnSpawn = false`, `DisplayOrder = Ui.AircraftHud.DisplayOrder`, `UIScale = Config.Platform`), 알약 둘·PC 안내·터치 버튼(`Active = true`). `View:Render(vm)`·`View:SetLayout(screen, isTouch, avoid?)`·`View:Destroy()`, 신호 `UpPressed/UpReleased/DownPressed/DownReleased/SwitchPressed`.
- **`VehicleWeaponController` 추가(동작 보존)**: 활성 슬롯 `s.activeSlot`(기본 1, 활성 해제·차량 바뀜에서 1 로) — 지금 하나뿐인 `PRIMARY_SLOT`·`s.slot/wcfg/weaponId/isTurret` 를 활성 슬롯에서 파생시키고 슬롯별 예측 탄창을 `s.slots[index]` 로 둔다. 발사·재장전 = 활성 슬롯 번호로 `Vehicle.Fire/Reload`, 조준 = `VehicleWeapon.clamp(s.isTurret, mount, …)`(`AimLimited` 는 `Clamped`), 포탑 조준 전송·Rig 는 포탑 무기일 때만. 공개: `setActiveSlot(slot)`·`cycleSlot(step)`·`getActiveSlot()`. 슬롯이 하나인 차량은 6b 와 같게 동작(기존 6b 시험 불변).

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Aircraft`(새) | `Altitude{MaxHeight MaxMargin MinHeight WarnMargin}` `Bounds{EdgeMargin ServerMargin}` `Check{CheckInterval SpeedTolerance StallAllowanceSeconds ViolationTicks FallSpeed ForcedLockSeconds StopOnViolation}` `Crash{Enabled AllowanceFactor SafeHorizontalLoss SafeVerticalLoss DamagePerSpeed RepeatCooldown Source}` `Client{Keys{Ascend Descend Exit Slot CycleSlot} SinkJumpKeys SinkPriority SinkActionName VelocityMaxForce AlignMaxTorque AlignResponsiveness InputDeadzone GroundProbeDistance HudRefreshInterval WaitForChildTimeout}` `Stats[기체 ID]`(FixedWing/Rotary 키는 `Config/Aircraft.luau` 머리말) | logic·server·client(읽음) |
| `VehicleWeapons` | 4종 추가. 고정 무기 `Mount.ConeHalfAngle`·`ConeAxisPitch`(Yaw/Pitch 한계 = 원뿔을 감싸는 상자, 쓰지 않음) | logic·server·client |
| `Ui.AircraftHud` | 표시 순서 42·알약·안내 크기·터치 버튼(≥ 100px)·여백·`MenuReserve`(왼쪽 위 메뉴 자리)·색·글자 | client(자기 구역 값만 조정) |
| `Strings.Aircraft` · `Strings.VehicleWeapon.Names` | 상태·경고·버튼·기종별 힌트·키 표시 이름 / 무기 이름 4개 | logic·client |
| `Vehicle.Summon.EnabledClasses.Air` | true | server |
| `Net.RateLimitOverrides["Vehicle.Fire"]` · `Projectile.Limits.MaxPerOwner` | 12/18 · 16 | server |
| `Debug.Aircraft` | `VerboseLog DisableCrashDamage`(라이브 false) | server |
관계(설계자의 `aircraft_config.spec` 이 검사): `FlightModel` ↔ `Stats` 키 완비·최저 비행 < 이륙 < 최고 속도·헬기 하강 속도 < `SafeVerticalLoss`·최고 고도 > 360(가장 높은 건물)·`SpeedTolerance > 1`·`CheckInterval × ViolationTicks ≥ 1`·`FallSpeed ≥` 전투기 최대 급강하·전투기 파괴 가능한 `DamagePerSpeed × 75 ≥ 내구도`·키 서로 다름·표시 이름 있음·원뿔이 상자 안·항공 탄속 ≥ 기체 최고 속도 × 1.5·`Vehicle.Fire` 제한 > 가장 빠른 무기·전투기 동시 투사체 ≤ `MaxPerOwner`·터치 버튼 ≥ 100px·표시 순서(`VehicleHud 41 ≤ AircraftHud 42 < 열기 43`).

## 5. Names (추가됨)
`VehicleWeapon`: `AutoCannon = "VWpn_AutoCannon_T1"`·`AirMissile = "VWpn_AirMissile_T1"`·`RocketPod = "VWpn_RocketPod_T1"`·`ChainGun = "VWpn_ChainGun_T1"`. 그 밖의 `Attr`·`Tag`·`Folder`·`Remote` 추가는 **없다**(항공 상태는 로컬 계산·기존 `VehicleDriver`/`VehicleHealth`/`VehicleSpeedScale`/`VehicleSeatRole` 사용).

## 6. 리모트 프로토콜
새 리모트 없음. 항공기는 6a `Vehicle.Summon`·`Vehicle.Exit`(PC `X` 도 이것)·`Vehicle.GetState`, 6b `Vehicle.Fire(slot, direction, clientTime, seq)`(slot 1~2)·`Vehicle.Reload(slot)`·`Vehicle.WeaponGetState`·`Vehicle.WeaponState`·`Projectile.Spawned/Ended` 를 그대로 쓴다. 서버 검증 규칙은 6a·6b 와 같고 이번에 추가된 것은 "고정 무기 조준 원뿔 자르기"(서버가 방향을 자른다)와 점검·충돌(서버가 위치·속도로 판정)뿐이다. 클라이언트가 보내는 값을 서버가 믿는 것은 없다(조종 의도는 서버에 가지 않는다 — 위치·속도 점검만).

## 7. 수명주기·Priority
서버: 새 서비스 없음(`VehicleService` 76·`VehicleWeaponService` 78 에 추가). Heartbeat 누적기는 `VehicleService` 3개(지상 점검·기본 차량·항공 점검, 13단계 보고), 연결은 Janitor, `Init` 재호출에도 겹치지 않음, 대기 금지. 클라이언트: `AircraftDriveController` **67**(`DetectionController` 66 뒤·`VehicleDriveController` 68 앞), `AircraftController` **72**(`VehicleWeaponController` 71 뒤 — 슬롯 API 를 `controllers` 로 호출). `Init`: `PlayerGui` 가 없으면 `Start` 가 기다려 View 생성, Heartbeat 는 운전 중에만(연결 수 시험 대상), `ContextActionService` 바인딩은 운전 중에만. 서비스·컨트롤러끼리 `require` 하지 않고 `ctx.Services`/`ctx.Controllers` 로 쓴다(없으면 nil 검사).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 7(항모) | `Data/Vehicles.Info[항공기].Size`("Normal" 둘 다; Oversized 는 갑판 소환 거부 규칙이 읽음)·`SummonPadKind = "Air"`(갑판 소환 지점은 7 이 `Pads` 에 더한다)·`AircraftDrive`·`AircraftCheck` 는 갑판 위 이륙에도 그대로(지면 프로브가 갑판 구조물을 맞힌다)·`Config.Aircraft.Altitude.MinHeight` 는 맵 지면 기준이라 항모 갑판 높이는 7 이 확인 |
| 8(방공) | 항공기도 `VehicleService.damage`/`applyDamage` 피해자(`Kind` 배율 6a). 방공 표적은 괴수이므로 영향 없음 |
| 9(건물 파괴) | 항공 무장 폭발은 6b `ProjectileService.Exploded(…, kind = "Heavy")` 로 이미 나간다. 항공기 충돌로 건물이 부서지지 않는다(속도 손실 피해만) |
| 10(개조) | `setSpeedScale` 은 `AircraftDrive`(스케일 곱)·`AircraftCheck`(한도)가 읽는다(항공 개조는 사양에 없음 — 민간 차량 대상) |
| 12(모바일) | `Config.Ui.AircraftHud` 최종 배치·`AircraftHudState.layout` 겹침 허용치를 0 으로 |
| 13(성능) | `VehicleService.getCounters()`(`AirChecks`·`Crashes`)·Heartbeat 누적기 3개·`ProjectileService.getCounters()`(기관포 연발)·지면 프로브 매 프레임 Raycast 1회 |
| 모든 단계 | 차량 Attribute 는 `VehicleService`, 포탑 Attribute 는 `VehicleWeaponService`, 충돌 피해도 `CombatService.applyDamage` 로만 |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름, `tests/unit/aircraft/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식의 시뮬레이션 스펙(실제 `VehicleService`·`VehicleWeaponService`·`CombatService`·`ProjectileService` 소스를 가짜 세계에서 실행).
**9.1 test-support(가장 먼저)** — `aircraftworld.spec`·`serviceworld_aircraft.spec`·`clientworld_aircraft.spec`: `AircraftWorld` 가 `opts.aircraft`(= `opts.projectile` 위에 추가)를 켠 세계에 설치. 서버: ① 공군기지 Air 패드 4곳(+ 지상 패드)이 있는 가짜 플랜·`world.unlock(player, "Mil_Fighter_T1")` ② 항공 차량 모델(`Assets/Vehicles` 로 생성)·`world.setVelocity(model, v)`(`AssemblyLinearVelocity` 설정)·`world.moveVehicle(model, pos)`·`world.stepAircraft(dt)`(점검 간격만큼 시계 전진) ③ 충돌 주입(속도를 한 번에 0 으로) ④ 가짜 `MapService.getGroundY`. 클라이언트: ⑤ 가짜 `ContextActionService`(`BindActionAtPriority`/`UnbindAction`, 바인딩 목록·`world.pressSunk(key)` 가 Sink 여부 확인) ⑥ `workspace:Raycast` 지면 높이 주입 ⑦ `UserInputService:IsKeyDown` 가짜 ⑧ 가짜 `LinearVelocity`(`VectorVelocity`)·`AlignOrientation`(`CFrame`, 6a·5b 가짜 재사용) ⑨ `AircraftDriveController` ↔ `AircraftController` 사이 `controllers`. 기존 시험의 기본 동작은 그대로(옵션을 켰을 때만).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| 조종(전투기): 지상 활주 가속·이륙 속도 전 기수 못 듦·이륙 후 공중에서 최저 비행 속도 아래로 안 내려감·추력으로 속도 조절(입력 없음 = 유지)·선회 부호(오른쪽 = yaw 감소)·기수 자동 수평·최고 고도에서 상승 불가·`scale`·비정상 입력·`dt <= 0`·맵 가장자리 속도가 남은 거리에 따라 줄어 가장자리에서 0 | `aircraftdrive_fixedwing.spec`(logic) |
| 가장자리 + 충돌 추정 연결(`AircraftDrive.step` 출력 → `AircraftCrash.step`, 모든 방향·표본 위상, 두 기종, 최고 속도 직진 피해 0, 한 프레임에 0 으로 만드는 변이 잡힘)·`measuredSpeed`·`GroundTurnFullSpeedRatio` | `aircraft_edge_crash.spec`(logic) |
| 조종(헬기): 정지·호버·후진 비율·수직 가감속·지면에서 하강 불가·최고 고도 상승 불가·방위 회전·시각 자세·`maxSpeed3D`·`dynamics` | `aircraftdrive_rotary.spec`(logic) |
| "서버 권한": 3차원 속도 점검(정상 비행은 위반 아님·연속 위반 → `Speed`·순간 이동·지연 몰림 면제)·고도 상하한 즉시·맵 경계 즉시·비유한·**낙하는 오탐 아님**(급강하·자유낙하)·낙하 속도 상한·위반 중 기준 불변·`SpeedScale` | `aircraftcheck.spec`(logic) |
| 충돌: 정상 착륙·이륙 활주·급강하 회복·제동·선회는 피해 없음, 지면·벽 직격은 속도에 비례한 피해, 수직/수평 손실 안전 한도 경계, 반복 쿨다운, `Enabled = false`, 비유한·`dt <= 0` | `aircraftcrash.spec`(logic) |
| HUD: 운전석·항공기에서만 보임·고도·속도 문구·지상/비행·고도 경고·터치 버튼 ≥ 100px(PC 는 없음)·무기 전환은 슬롯 ≥ 2·기종별 힌트·`ExitKey`·배치(360x640·667x375·844x390·932x430·1280x720·1920x1080: 화면 안·서로·점프/스틱과 안 겹침·6a/6b HUD 와 겹침 허용치 고정) | `aircrafthudstate.spec`(logic) |
| 고정 포 조준 원뿔(경계 포함·`Clamped` 거짓 양성 없음·축 기울임·정반대 방향)·`clamp` 분기·`cycleSlot`·`hudCompute` 의 `ExitKey` | `vehicleweapon_fixed.spec`(logic) |
| "괴수는 인간 수십 명이 … 잡는다"를 깨지 않고 항공 무장이 기여: 항공 4종 각각 소총 1명보다 강함·전투기+헬기 혼성 편대(예: 각 3대 + 전차 2대)의 지속 DPS 합이 가장 단단한 괴수를 `MaxSeconds` 안에 잡고 항공기 `FewUnits` 대는 가장 약한 괴수를 `MinSeconds` 안에 못 잡음(`Config.VehicleWeapons`·`Config.Monster`·`Config.Projectile.BalanceTarget` 계산) + 5a 소총·6b 중화기 스펙 그대로 통과 | `air_balance.spec`(logic) |
| 변이 시험(순수, `tests/support/Mutate`): 최저 비행 속도 삭제·지상 모드 삭제(이륙 전 기수 허용)·고도 한계 삭제·맵 가장자리 삭제·3차원 점검의 수직 성분 삭제·낙하 예외 삭제(낙하 오탐)·고도 하한 삭제·충돌 안전 한도 삭제·허용 변화량 삭제(정상 급기동 오탐)·고정 포 원뿔 한계 삭제·`clamp` 가 항상 포탑 분기·`cycleSlot` 고정 | `air_logic_mutation.spec`(logic) |
| 서버 소환: 항공 해금·Air 패드에서만(지상 패드만 있으면 `NoPad`)·패드 위 위치·방향·`Tag.Vehicle`·Attr·플레이어당 1대(전차 소환이 전투기를 디스폰)·함선은 여전히 `Disabled`·해금은 서버(`ShopService.isUnlocked`) 확인 | `vehicleservice_air_summon_sim.spec`(server) |
| 서버 점검: 정상 비행 무영향·3차원 위반 → 되돌림·속도 0·운전자 내림·잠금·카운터·고도 초과·맵 경계·낙하 오탐 없음·운전자 없으면 점검 없음·강제 정지 뒤 점검·충돌 표본 재시작·`Init` 재호출·누적기 수 | `vehicleservice_air_check_sim.spec`(server) |
| 서버 충돌: 지면 직격 속도 급감 → 차량 내구도 감소(`Damaged` 시그널 Kind `Environment`)·한도 안 착륙 무피해·치명 충돌 → 파괴·탑승자 처리(6a)·`DisableCrashDamage`·운전자 없는 기체는 추정 안 함·반복 쿨다운·카운터 | `vehicleservice_air_crash_sim.spec`(server) |
| 서버 항공 무장(실제 `VehicleWeaponService`·`ProjectileService`): 운전자만 쏜다(승객 거절)·슬롯 1·2 각자 탄창·고정 원뿔 밖 방향은 자름·원점은 서버(클라이언트 값 미사용)·`Vehicle.Aim` 은 고정 무기에 무시·재장전·탄약 차량에 귀속·`Fired`·폭발 피해로 괴수/차량 피해 | `vehicleweaponservice_air_sim.spec`(server) |
| 종단 흐름: 소환 → 탑승 → 이륙 속도 주입 → 발사 → 충돌 → 파괴 | `air_flow_sim.spec`(server) |
| 변이 시험(서버): Air 패드 검사 삭제·고도 한계 삭제·3차원 속도 점검 삭제·충돌 피해 삭제·승객 사격 허용·고정 포 한계 삭제(`clamp` 가 자르지 않음)·강제 정지 뒤 운전자 해제 삭제·해금 검사 삭제 | `air_server_mutation.spec`(server) |
| 클라이언트 조종: 항공기 운전석에서만 제약 생성(`VectorVelocity`·`AlignOrientation`)·승객석·지상 차량·괴수는 제약 없음·입력 → 속도·자세(`VehicleSeat` / `MoveDirection`)·`Space`·`LeftControl` 먹기(바인딩·해제)·내리면·사망·파괴·진영 변경 시 제약 파괴와 바인딩 해제·지면 프로브로 지상 모드·Heartbeat 연결 수·터치 상승/하강(`setTouchLift`) | `client_aircraft_drive_sim.spec`(client) |
| 클라이언트 HUD(PC·모바일): 항공기 운전자일 때만 보임·고도/속도 문구·터치 버튼 → 상승/하강/전환·PC 안내·`X` 하차 → `Vehicle.Exit`·채팅 중 무시·6a 하차 안내가 `X` 로 바뀜·`ResetOnSpawn = false`·모바일 배율·실제 연결 결과 = 순수 배치 | `client_aircraft_hud_sim.spec`(client) |
| 클라이언트 무기 슬롯: `1`/`2`/`Q`/전환 버튼 → 활성 슬롯·발사 `Vehicle.Fire` 의 slot 인자·슬롯별 예측 탄창·재장전은 활성 슬롯·고정 무기 조준 원뿔·`Vehicle.Aim` 미전송·슬롯 하나인 차량(전차)은 6b 와 같음(기존 6b 시험 통과) | `client_aircraft_weapon_slot_sim.spec`(client) |
| 변이 시험(클라): 승객석에서 제약 생성·내려도 제약 유지·키 먹기 삭제(Space 하차 방지)·하차 키 무시·슬롯 전환 무시·고정 포 `clamp` 삭제 | `aircraft_client_mutation.spec`(client) |
| 정합(이미 통과 중·읽기 전용) | `aircraft_config.spec`(설계자) |
기존 1~6b 스펙을 깨지 않는다(`names.spec`·`config.spec`·`project_sync.spec`·`heavy_balance`·`monsterstats_balance`·`vehicleservice_*`·`vehicleweapon*`·`client_vehicle*`·정적 점검 포함). 전체 게이트는 약 30~35초.

## 10. 결정·위험·미결
- 결정: `docs/DECISIONS.md` **D-157~D-170**(소환·설정 위치 / 클라이언트 물리 / 기종 규칙 / 지상 활주 / 입력 키 / `AircraftCheck` / 점검 대상·주기 / 충돌 추정 / 항공 무장·고정 포·슬롯 전환 / 탄속·상한 / UI / 밸런스·감지 / 하지 않는 것 / 설계 기록).
- 위험(Studio·실제 엔진에서만 확인 — §11): ① `ContextActionService` 로 `Space` 를 먹어도 기본 점프(= 좌석 하차)가 막히는가(`PlayerActions.CharacterJump` 경로는 키 바인딩과 별도일 수 있음, 우선순위 `High` = 3000 은 문서 본문에서 확인 못 함 — 안 되면 `Keys.Ascend` 변경 또는 `Humanoid` 점프 상태 비활성 대체) ② `LinearVelocity` Vector 모드(중력·충돌 위에서 목표 속도 추종)·`AlignOrientation` OneAttachment 가 큰 어셈블리(날개 용접)에서 안정적인가·롤 부호(`-roll`) ③ 클라이언트 소유 기체의 `AssemblyLinearVelocity` 서버 복제 지연·표본 지터에 의한 충돌 오탐/미탐(`AllowanceFactor`·`SafeHorizontalLoss` 조정) ④ 공군기지 항공 패드(주기장)에서 지상 활주 이륙이 되는가·공중 소환 직후 패드에 끼지 않는가·패드 범위(`Summon.Range` 90): 공군기지 군인 스폰 패드에서 항공 패드까지 약 100 studs 라 걸어가야 한다 ⑤ 서버가 본 차체 위치 지연으로 기관포 탄이 화면 기수보다 뒤에서 나가 보임(D-166) ⑥ 헬기 기관포·로켓이 지상 표적을 맞히기 쉬운 원뿔 값 ⑦ 모바일 버튼 겹침(상승·하강·전환·발사·재장전·하차·점프가 오른쪽에 몰림) ⑧ 지면 프로브 Raycast 가 건물·나무·패드를 맞혔을 때의 지상 모드 판정 ⑨ 고도 600 에서 `Atomic` 스트리밍·감지 대상 ⑩ `VehicleWeaponController` 다중 슬롯 개조의 회귀 위험(6b 시험이 지킨다).
- 미결(이번에 결정하지 않음): 활주로 규칙·항모 갑판 소환(7)·기체 간·건물 충돌 피해·연료·소리·공중 승객 사격·항공기 시각 효과·운전자가 내린 기체의 충돌 피해.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio 에서만 확인되는 것: 위 위험 ①~⑩, 전투기·헬기 조작감(추력·선회·기수·이륙 속도·착륙·호버·상승/하강 속도)·PC(`Space`/`Ctrl` 상승·하강이 하차를 일으키지 않는지·`X` 하차·`1`/`2`/`Q` 무기)·모바일 버튼 위치·HUD 보임(고도·속도·기종별 안내)·충돌 피해 체감(착륙·지면/건물 충돌)·기관포·미사일·로켓 발사 감과 조준 원뿔·`Debug.Aircraft`·괴수가 비행 중 항공기를 때리는 높이.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저) | 이 문서 §3.6·§3.8·§9.1, `tests/support/{ServiceWorld,ClientWorld,VehicleWorld,ProjectileWorld,DetectFlightWorld}`, `tests/unit/{vehicle,projectile}/{vehicleworld,serviceworld_*,clientworld_*}.spec`, `Assets/Vehicles`, `Data/Vehicles`, `Config/{Aircraft,Vehicle,Map}` | `tests/support/AircraftWorld.luau`(새), `tests/support/{VehicleWorld,ServiceWorld,ClientWorld}.luau`(`opts.aircraft` 최소 확장만), `tests/unit/aircraft/{aircraftworld,serviceworld_aircraft,clientworld_aircraft}.spec.luau` |
| **air-logic** | §3.1~3.5·스텁 머리말, `Logic/{Flight,VehicleCheck,VehicleDrive,VehicleDamage,FlightHudState,VehicleUiState,VehicleWeapon,VehicleWeaponHudState,MapLoadingState}`(선례), `tests/support/Mutate`, `tests/unit/projectile/heavy_balance.spec`, `Config/{Aircraft,Ui,Strings,VehicleWeapons,Monster,Combat,Projectile}` | `src/shared/Logic/{AircraftDrive,AircraftCheck,AircraftCrash,AircraftHudState}.luau`, `src/shared/Logic/{VehicleWeapon,VehicleUiState}.luau`(§3.5 추가만), `tests/unit/aircraft/{aircraftdrive_fixedwing,aircraftdrive_rotary,aircraftcheck,aircraftcrash,aircrafthudstate,vehicleweapon_fixed,air_balance,air_logic_mutation}.spec.luau` |
| **air-server**(test-support·air-logic 뒤) | §3.6·§3.7·§7, `Services/{VehicleService,VehicleWeaponService,CombatService,ProjectileService,MapService}`, `Logic/Aircraft*`(**실제 구현**), `Config/{Aircraft,Vehicle,Map,Debug}`, D-157~D-170, `tests/support/*` | `src/server/Services/VehicleService.luau`(§3.6 추가만), `src/server/Services/VehicleWeaponService.luau`(§3.7 한 줄), `tests/unit/aircraft/{vehicleservice_air_summon_sim,vehicleservice_air_check_sim,vehicleservice_air_crash_sim,vehicleweaponservice_air_sim,air_flow_sim,air_server_mutation}.spec.luau` |
| **air-client**(test-support·air-logic 뒤) | §3.8·§7, `Controllers/{VehicleDriveController,VehicleController,VehicleWeaponController,FlightController,CombatController}`, `Ui/{VehicleHudView,VehicleWeaponHudView,FlightHudView}`, `Logic/{Aircraft*,VehicleWeapon,VehicleUiState,VehicleWeaponHudState,MapLoadingState}`(**실제 구현**), `Config/{Aircraft,Ui,Strings,Platform,Vehicle}`, D-161·D-167 | `src/client/Controllers/{AircraftDriveController,AircraftController}.luau`, `src/client/Controllers/{VehicleController,VehicleWeaponController}.luau`(§3.8 추가만 — 기존 시험 불변), `src/client/Ui/AircraftHudView.luau`, `tests/unit/aircraft/{client_aircraft_drive_sim,client_aircraft_hud_sim,client_aircraft_weapon_slot_sim,aircraft_client_mutation}.spec.luau` |
`Names.luau`·`Config/*`·`Data/*`·`Assets/*` 스캐폴딩은 설계자 소유(읽기 전용, 값 조정만 허용). 서버·클라이언트 패키지는 시험 지원이 끝나기 전에 순수 로직 호출만으로 개발해도 되지만 연결부 시뮬레이션 스펙은 test-support 가 끝난 뒤 쓴다. 통합 단계가 `lune run scripts/check fix` 전체 통과를 확인하고 `PROGRESS.md`·이 문서의 "결과"를 채운다.

## 13. 결과 (통합 단계가 채움)

### 구현 요약
- **순수 로직**: `Logic/{AircraftDrive,AircraftCheck,AircraftCrash,AircraftHudState}`, `Logic/VehicleWeapon`(`clampFixed`·`clamp`·`cycleSlot` 추가), `Logic/VehicleUiState`(`ExitKey`). 스텁(`error("미구현")`)은 남지 않았다.
- **서버**: `VehicleService`(항공 점검 누적기·충돌 추정·`forceStop` 공용화·카운터 `AirChecks`/`Crashes`/`CrashDamage`), `VehicleWeaponService`(`VehicleWeapon.clamp` 한 줄).
- **클라이언트**: `AircraftDriveController`(67)·`AircraftController`(72)·`Ui/AircraftHudView`, `VehicleController`(항공기 `ExitKey`)·`VehicleWeaponController`(활성 슬롯 `setActiveSlot`/`cycleSlot`/`getActiveSlot`).
- **시험 지원**: `tests/support/AircraftWorld.luau`(+ `ServiceWorld`·`ClientWorld`·`VehicleWorld` 의 `opts.aircraft`).
- **검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build), 최종(리뷰 수정 반영 후 재검증) 테스트 6587개·스펙 244개(6b 6099개·221개 대비 +488개·+23개, 게이트 약 51초).
- **공개 API 한눈에**: 서버 신규 공개 함수 없음(`VehicleService.getCounters()` 에 `AirChecks`·`Crashes`·`CrashDamage`). 순수 `AircraftDrive.{step,newState,sanitizeInput,measuredSpeed,maxSpeed3D,dynamics}`·`AircraftCheck.{newCheck,checkStep}`·`AircraftCrash.{newState,step}`·`AircraftHudState.{compute,layout}`·`VehicleWeapon.{clampFixed,clamp,cycleSlot}`. 클라이언트 `AircraftDriveController.{getFlightInfo,setTouchLift}`·`VehicleWeaponController.{setActiveSlot,cycleSlot,getActiveSlot}`.
- **리뷰 보류(1건)**: `AircraftHud` 와 6b 무기 HUD 의 `DisplayOrder` 를 다르게 두는 제안은 채택하지 않았다. `aircraft_config.spec` 이 'VehicleHud 41 ≤ AircraftHud 42 < 열기 43' 으로 고정해 정수로는 41 또는 42 만 가능한데 41 은 6a 운전 HUD, 42 는 6b 무기 HUD 와 겹쳐 어느 쪽이든 같은 층이라 이득이 없다. 설정·스펙은 그대로이고 겹침 영역은 생성 순서에 달린다(12단계 이월, `PROGRESS.md` 알려진 문제).

### 통합 단계 수정
- 6a `tests/unit/vehicle/vehicleservice_check_sim.spec` '주행 표가 없는 차량(항공·함선)은 점검하지 않는다': 6c 부터 항공 점검이 9000 studs 순간 이동을 강제 정지시키는 것이 정상이라, 순간 이동 대신 움직이지 않고 한 점검 구간만 흘려 `Checks == 0`(6a 지상 점검 미적용)·`AirChecks > 0`·운전자 유지를 단언하도록 갱신.
- 6b `tests/unit/projectile/projectile_server_mutation.spec` '포탑 가동 범위 자르기 삭제': 소스가 `VehicleWeapon.clamp(isTurretWeapon(weaponId), wcfg.Mount, …)` 로 바뀌어 찾는 문자열을 `VehicleWeapon.clamp(isTurretWeapon(weaponId), wcfg.Mount,` 로, 바꿀 문자열을 `VehicleWeapon.clampAim({ 무제한 Mount },` 로 갱신(기댓값 불변).

### 계약 구체화
- `AircraftDriveController` 는 입력 `Lift·Throttle·Steer` 를 `AircraftDrive.sanitizeInput(input, Client.InputDeadzone)` 로 먼저 정리해 `step` 에 넘긴다(`step` 안은 비유한 제거·클램프만). 지상 문맥 `Clearance` 는 기체 바닥 기준 거리, `Altitude` 는 바닥 기준 지면 대비 높이.
- `AircraftCrash.newState` 는 강제 정지(`PivotTo`·속도 0) 뒤에도 반드시 다시 호출한다(서버 `startAirSamples`). `AircraftCheck.checkStep` 의 `MaxSpeed` 는 `AircraftDrive.maxSpeed3D` 의 유한한 양수여야 한다(아니면 `error`).
- 항공 점검 누적기는 `if elapsed >= CheckInterval` 형태(시험의 `world.stepAircraft()` 한 번 = 한 틱).

### 알려진 한계
- 연결부는 가짜 Roblox 환경에서만 시험(위험 ①~⑩ 은 Studio 확인, `PROGRESS.md` 사용자 직접 확인 목록).
- 연료·실속·기체 간/건물 충돌·소리·승객 사격·항모 갑판 소환은 없다(D-169).
- 좁은 폰 화면 HUD 겹침 허용치(`aircrafthudstate.spec` 의 `KNOWN_OVERLAP_TOUCH/PC`)는 12단계에서 0 으로.
  - 상승·하강을 붙여 놓는 대신 터치 버튼의 겹침 허용치가 좁은 폰 화면에서 늘었다(360x640 23770·667x375 24000·844x390 9816·932x430 7340). 터치 버튼이 6b 무기 HUD 와 같은 `DisplayOrder`(42)라 겹치는 영역은 생성 순서에 달린다 — 12단계에서 버튼 배치 자체(상단 모서리·6b 버튼과의 겹침)를 확정하고 허용치를 0 으로.
- 시험 세계: 회전이 있는 기체를 약 50틱(0.1초 걸음) 넘게 `AircraftWorld.integrateAircraft` 로 적분하면 `VehicleWorld.rigidMove` 의 직교 가정 오차가 쌓임(스펙은 틱 수 제한).

### 인수인계 (7 이후)
- **7(항모)**: `Data/Vehicles.Info[항공기].Size`·`SummonPadKind = "Air"`, 갑판 위 이륙은 `AircraftDrive`·`AircraftCheck` 그대로(지면 프로브가 갑판을 맞힘), `Config.Aircraft.Altitude.MinHeight` 는 맵 지면 기준이라 갑판 높이 확인 필요.
- **12(모바일)**: `AircraftHud`·6b 무기 HUD·6a 운전 HUD 의 `DisplayOrder` 가 같아(42, 41) 겹침 영역은 생성 순서에 달린다. 버튼 배치를 확정하며 허용치(`KNOWN_OVERLAP_TOUCH/PC`)를 0 으로 낮춘다.
- **8·9·10**: 항공기도 `applyDamage` 피해자(`Kind` 배율 6a), 항공 무장 폭발은 `ProjectileService.Exploded(kind = "Heavy")` 로 이미 나간다(9가 구독), 충돌로는 건물이 부서지지 않는다.
- **13(성능)**: 항공 운전 중 클라이언트 Raycast 는 매 프레임 2회(지면 프로브 1 + 무기 조준 1), Heartbeat 연결은 항공기 운전석에서 `AircraftDriveController`·`AircraftController`·`VehicleController`·`VehicleWeaponController` 각 1개. 서버 `VehicleService` Heartbeat 누적기 3개, `getCounters()` 의 `AirChecks`·`Crashes`.
