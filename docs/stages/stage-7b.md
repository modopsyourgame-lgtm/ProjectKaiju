# 7b단계 설계 계약 — 항공모함 갑판(갑판 항공 소환·Size 규칙·갑판 스폰 지점 선택·아군 함선 수리) [7단계 2/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-188~D-200**, 그리고 D-020·D-025·D-129~D-187), 이전 계약 `stage-7a.md`(§3.6 VehicleService 추가·§13 결과 — 가장 가까운 선례), `stage-6c.md`(§3.6), `stage-6a.md`(§3 소환 규칙·`pickPad`·스냅샷), `stage-1.md`(§3.9 SpawnService 공급자·게이트·Gen).
구현자는 자기 소유 파일(§12)만 수정한다. 1·6a·6c·7a 파일(`SpawnService`·`VehicleService`·`VehicleRules`·`VehicleUiState`·`VehicleController`)의 수정은 **동작을 보존하는 추가만**(갑판 필드가 없는 입력은 7a 와 똑같이 동작, 기존 시험 불변). 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/{Carrier(새),Strings(Vehicle 상태·결과 + SpawnChoice),Ui(SpawnChoice),Net(Spawn.* 2),Debug(Carrier)}` · `Names`(Remote 3) · `Data/Vehicles`(항모 `Deck`) · `Assets/Vehicles`(항모 좌석 선미 이동·`DeckPad1..2`·`DeckSpawn1..6`) · `Logic/AssetSpec`·`Util/Placeholder`(`PartSpec.CanCollide`·`Label`, 완료) · `Logic/{CarrierDeck,CarrierRepair,SpawnChoice,SpawnChoiceUiState}`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, `_` 접두어는 구현하며 뗀다) · `Logic/VehicleRules`(`Code.Oversized`·`Pad`/`Point` 선택 필드·`deckStatus` 스텁 + 머리말 "(7b 추가)") · `Logic/VehicleUiState`(`Snapshot.BasePads/Deck` 타입 + 머리말) · `Logic/VehicleDamage`(`heal` 스텁) · `tests/unit/carrier/carrier_config.spec`(통과 중) · `vehicle_config.spec` 소환 코드 수 12 → 13 단언 갱신. 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- 군대: "**항공모함: 모든 군인이 항모 갑판을 스폰 지점으로 골라 항공 유닛(전투기, 헬기)을 소환할 수 있다. 항공기 데이터의 Size 필드(Normal/Oversized) 중 Oversized는 갑판 소환을 거부한다. 항모는 반경 안의 아군 함선 체력을 주기적으로 수리·회복한다(반경과 회복량은 Config).**" / "군대는 기지에서 스폰한다."
- 차량 공통: "예외로 항공모함은 이 규칙으로 사라지지 않는다(플레이어당 항모 1척, 새 항모를 소환하면 이전 항모만 교체)." / 서버 권한(소환·피해·회복은 서버 확정), PC·모바일 모두 지원, 3D 디자인 추측 금지(회색 박스/원기둥 + 이름표), 기존 작품 연상 이름 금지, 순수 로직은 Lune 으로 테스트.
### 하는 것 (D-188)
(1) **갑판 항공 소환**: 정지한 아군 항모 갑판 위에 서 있으면 항공 패드(`Kind = "Air"`, `Deck = true`)에 항공기를 소환 (2) **Size 규칙**: `Oversized` 는 갑판 거부(`Oversized` 코드) (3) **갑판 스폰 지점 선택**: 모든 군인이 '기지(자동)' 또는 아군 항모 갑판을 부활 위치로 고름(서버 검증·폴백) (4) **아군 함선 수리**: 낮은 빈도 틱으로 반경 안 아군 함선 `VehicleHealth` 회복 (5) 최소 UI(스폰 선택 버튼·목록, 소환 창 상태 문구 2개) (6) 시험 지원·시험.
### 하지 않는 것 (D-200)
방공(8)·건물 파괴(9)·파밍/개조(10)·무전(11), 움직이는 갑판 위 소환·이륙, 착함 유도·격납·탄약/연료 보급, 함재기 자동 회수, 원격 갑판 소환, 선택 지점 영구 저장, 기지 5곳 중 선택, 침몰 연출·소리, 함선 충돌 피해, 항모가 사라질 때 갑판 위 항공기·사람 처리. 7a(함선·항행·소환·함포)·6a·6c 규칙은 바꾸지 않는다.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/CarrierWorld.luau`(새), `ServiceWorld`·`ClientWorld`·`VehicleWorld`(`opts.carrier` 최소 확장) | 시험 지원 | 갑판 항모·군인·수리 시계·스폰 흐름·클라이언트 스폰 선택 가짜 응답 | test-support |
| `Logic/CarrierDeck` | 순수 | 갑판 로컬 오프셋 → 월드 패드·부활 지점(항모 위치·yaw·속도), 순환 지점 선택, 이륙 활주 거리 | deck-logic |
| `Logic/CarrierRepair` | 순수 | 아군 판정·회복량·수리 주문 계획(반경·상한·자기 제외·파괴 제외) | deck-logic |
| `Logic/SpawnChoice` | 순수 | 선택 검증·목록·폴백(resolve)·알림 사유 | deck-logic |
| `Logic/SpawnChoiceUiState` | 순수 | 스폰 선택 버튼·목록 줄·메시지·배치 | deck-logic |
| `Logic/{VehicleRules,VehicleUiState,VehicleDamage}`(**추가만**) | 순수 | 갑판 패드 후보·Size 규칙·`Oversized`·`deckStatus` / 소환 창 새 상태 2개 / `heal` | deck-logic |
| `Services/VehicleService`(**추가만**) | Roblox(서버) | 갑판 패드·점유·소환 자세·스냅샷·항모 목록·`repair`·수리 틱·카운터 | deck-server |
| `Services/SpawnService`(**추가만**) | Roblox(서버) | `registerSpawnOverride` 훅 | deck-server |
| `Services/SpawnChoiceService`(새, 79) | Roblox(서버) | 선택 상태·`Spawn.GetChoices/SetChoice` 핸들러·오버라이드 등록·폴백·알림 | deck-server |
| `Controllers/SpawnChoiceController`(75) + `Ui/SpawnChoiceView` | Roblox(클라) | 열기 버튼·선택 창·폴링·선택 요청·알림 | deck-client |
| `Controllers/VehicleController`(**추가만**) | Roblox(클라) | 스냅샷 `BasePads`·`Deck` 통과 | deck-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`. **규칙의 정본은 스텁 머리말**이며 아래는 요점·연결 방식이다.

### 3.1 `CarrierDeck`(D-189·D-190·D-194)
`carrierId(serial)`("C"..n) · `yawOf(lookX, lookZ)` · `isStill(cfg, speed)` · `worldPads(cfg, deck, carrier) → { WorldPad }`(`VehicleRules.Pad` 갑판 모양: `Id = "C3/DeckPad1"`, `Kind = "Air"`, `x,z`, `Yaw`(도), `Y`, `Deck`, `Carrier`, `Moving`, `Range`, `MaxVerticalGap`) · `worldSpawns(cfg, deck, carrier) → { WorldSpawn }`(루트 높이 포함) · `occupiedSpawns` · `pickSpawnIndex(count, cursor, occupied) → (index?, nextCursor)` · `takeoffRun(model, stats)` · `runToBow(deck, hullHalfLength, pad)`. `cfg = Config.Carrier`, `deck = Data/Vehicles.Info[Mil_Carrier_T1].Deck`, `carrier = { Id, Position, Yaw(라디안), Speed }`.

### 3.2 `CarrierRepair`(D-196~D-199)
`isAlly(mode, carrier, ship)`(`"Faction"` | `"Owner"`) · `amountFor(cfg.Repair, maxHealth)` = `maxHealth × AmountRatio` · `plan(cfg.Repair, carriers, ships) → { Order = { Key, Amount, Carrier } }`: 반경(수평, 경계 포함)·아군·`Alive`·`Health < MaxHealth`·자기 제외(`IncludeSelf`)·`Amount = min(amountFor, 부족분)`·`AllowStacking = false` 면 함선당 한 번·`MaxCarriersPerTick`/`MaxShipsConsidered`/`MaxRepairsPerTick`. 입력 순서 = 결정 순서.

### 3.3 `VehicleRules` 추가(D-190·D-191 — 머리말 "(7b 추가)"가 정본)
`Code.Oversized` · `Pad` 선택 필드 `Y, Deck, Carrier, Moving, Range, MaxVerticalGap` · `Point` 선택 필드 `y`(플레이어 높이)·`Id`(항모 선체 점) · `pickPad(cfg, kind, pads, playerPos, vehicles, opts?)`(`opts = { ExcludeDeck }`): 갑판 패드 후보 = `Moving ~= true` ∧ 수평 거리 <= `pad.Range` ∧ 높이 차 <= `pad.MaxVerticalGap`(둘 다 있을 때), 점유 판정은 `pad.Carrier == vehicle.Id` 인 점을 건너뜀 · `checkSummon` 8번째 자리: `Info.Size == "Oversized"` → `ExcludeDeck` 로 보고 `NoPad` 인데 갑판 포함 시 `NoPad` 가 아니면 `Oversized` · `deckStatus(cfg, pads, playerPos) → "None"|"Moving"|"Ready"`(범위 = 수평 ∧ 높이). 갑판 필드 없는 입력은 7a 와 똑같다(시험으로 고정).

### 3.4 `VehicleDamage.heal`·`VehicleService` 추가(서버, Priority 76 그대로, D-190~D-199)
- `VehicleDamage.heal(maxHealth, health, amount) → { Health, Healed }`: `[0, max]` 클램프·파괴(health <= 0)는 되살리지 않음·가득이면 0·비유한 안전 처리.
- **상태**: `VehicleRecord.Serial: number`(모듈 지역 `nextSerial`, 차량 생성마다 +1, `Init` 에서 리셋 안 함)·`CarrierId: string?`(`Info.Deck ~= nil` 일 때 `CarrierDeck.carrierId(Serial)`). 도우미 `carrierStateOf(record) → CarrierDeck.Carrier`(Position = `Primary.Position`, Yaw = `yawOf(LookVector.X, .Z)`, Speed = `AssemblyLinearVelocity` 의 수평 크기).
- **`collectPads`**: 7a 함선 지점 뒤에, 일련번호 순으로 `CarrierId ~= nil ∧ not Destroyed ∧ Info.Faction == Military` 항모마다 `CarrierDeck.worldPads(Config.Carrier, Info.Deck, carrierStateOf(record))` 를 더한다. **`collectVehiclePoints`**: 항모 선체 점에 `Id = CarrierId`. **`playerPoint`**: `y = root.Position.Y` 추가.
- **`summon` ③ 자세**: `pad.Deck == true` 이면 `bottom = CFrame.new(pad.x, pad.Y, pad.z) * CFrame.Angles(0, rad(pad.Yaw), 0)`, `lift = Config.Vehicle.Summon.SpawnClearance`(지상 바닥 식·함선 식은 그대로). 검증 순서·쿨다운·플레이어당 1대·`planResummon` 은 그대로(갑판 소환이 항모·다른 차량을 디스폰하지 않는다). 카운터 `DeckSummons`(갑판 패드로 성공한 소환).
- **`getSnapshot`**: `Pads[kind]`(기지 + 갑판)에 더해 `BasePads[kind]`(`pickPad(..., { ExcludeDeck = true })`)·`Deck = VehicleRules.deckStatus(Config.Vehicle, pads, position)`.
- **신규 공개 함수**: `getCarriers() → { CarrierInfo }`(살아 있는 항모만, 일련번호 순) · `getCarrier(id: string) → CarrierInfo?`(없거나 파괴면 nil) · `repair(vehicle: Instance, amount: number) → number`. `CarrierInfo = { Id: string, Model: Model, OwnerUserId: number?, Faction: string, Position: Vector3, Yaw: number, Speed: number }`. `repair`: 차량 아님·`record.Destroyed`·내구도 <= 0·amount 비정상이면 0, 아니면 `VehicleDamage.heal` 로 `VehicleHealth` Attribute 만 갱신하고 실제 회복량을 돌려준다(포인트·킬 크레딧·`Damaged`/`Destroyed`·파괴 판정 불변, 운전자 무관).
- **수리 틱(D-196)**: `repairElapsed` 누적기(네 번째, `Init` 에서 0)가 `Config.Carrier.Repair.Interval` 마다 `runCarrierRepair()`: 살아 있는 항모(`Carrier` = Key 모델·Faction·OwnerUserId·X·Z)와 `Class == "Ship"` 인 모든 함선(`Ship` = Key 모델·Health·MaxHealth 는 Attribute·`Alive = true` — 파괴돼 잔해로 남은 함선은 입력에서 아예 건너뛰어 `MaxShipsConsidered` 창을 차지하지 않는다)을 **일련번호 순**으로 만들어 `CarrierRepair.plan(Config.Carrier.Repair, ...)` → 주문마다 `VehicleService.repair`. 항모가 없으면 아무 일도 하지 않는다. 카운터 `RepairTicks`(항모가 있던 틱)·`Repaired`(회복 > 0 인 호출 수)·`RepairedHealth`(합계). `Debug.Carrier.VerboseLog` 로그.
- `getCounters()` 에 키만 추가: `DeckSummons`, `RepairTicks`, `Repaired`, `RepairedHealth`(`SummonRejected` 에 `Oversized` 가 생길 수 있다). Heartbeat 누적기는 **4개**(지상 점검·고속 점검(항공+함선)·기본 차량·수리).
- 그 밖(좌석·점검·하차·항행 마스크·`planResummon`)은 7a 그대로.

### 3.5 스폰 지점 선택(D-192·D-193·D-194)
- **`SpawnService.registerSpawnOverride(faction: string, fn: (player: Player) -> CFrame?) → () -> ()`**(추가만): 진영당 여러 개를 등록 순서대로 호출, 처음 유효한 `CFrame`(`typeof == "CFrame"` ∧ `Validate.vector3`)을 쓰고 nil·오류(pcall, 경고 로그)·잘못된 값은 다음으로, 모두 실패하면 기존 흐름(진영 공급자 → 임시 패드). `resolveSpawnCFrame` 맨 앞에서 호출. 알 수 없는 진영·함수 아님은 `registerProvider` 와 같은 `error`. 해제 함수는 자기 항목만 지운다. 등록부는 모듈 지역이며 `Init` 이 지우지 않는다(공급자와 같다). 오버라이드 없으면 1단계·3b 동작 불변(`Gen`·게이트·낡은 작업 폐기·임시 패드 폴백).
- **`SpawnChoiceService`(새, Priority 79)**: 상태 `choices[player] = carrierId?`, 항모별 순환 커서 `cursors[carrierId]`, 응답 `Seq`. `Init`(대기 금지·재호출 안전: 핸들러·연결은 Janitor): `registerSpawnOverride(Military, spawnOverride)`, `FactionService.FactionChanged`(→ 선택 지움, `Reason` 불문)·`Players.PlayerRemoving`(상태 삭제)·`VehicleService.Despawned`/`Destroyed`(그 항모를 고른 플레이어 선택 지움 + `CarrierGone` 알림), `Net.onServerInvoke(SpawnGetChoices)`·`(SpawnSetChoice)`. 항모 목록 = `VehicleService.getCarriers()` → `SpawnChoice.CarrierEntry`(`Alive = true`, `OwnerName` = 접속 중 소유자의 `DisplayName`, 없으면 nil). 공개: `getChoice(player) → string?`·`setChoice(player, choice: any) → (boolean, string)`(리모트와 같은 검증)·`getCounters() → { Sets, SetRejected, Fallbacks, DeckSpawns }`.
  `spawnOverride(player)`: 선택 nil → nil. 진영이 Military 가 아니면 지우고 nil. `SpawnChoice.resolve` 가 nil 이면 지우고(알림 여부 = `shouldNotify`) nil → 기존 기지 스폰. 아니면 `getCarrier(effective)` → `CarrierDeck.worldSpawns` → 다른 접속자 캐릭터 루트(살아 있는 Humanoid) 위치로 `occupiedSpawns` → `pickSpawnIndex(#spawns, cursors[id], occupied)` → `CFrame.new(pos) * CFrame.Angles(0, spawn.Yaw, 0)` 반환(`DeckSpawns += 1`). yield 없음.
  `SetChoice(player, choice)` 검증 순서 = `SpawnChoice.validate`(WrongFaction → Invalid → NotFound → Ok). 성공하면 상태 저장 + `Seq += 1`, 응답 `(true, "Ok", current)`. 실패는 `(false, code, 현재 선택)`. `GetChoices(player)`: Military 가 아니거나 접속 아님이면 nil, 아니면 `{ Seq, Current(resolve 결과), Carriers = SpawnChoice.listChoices(...) }`.
  알림: 선택을 서버가 지울 때 `shouldNotify(cfg, reason)` 이면 `Net.fireClient(SpawnChoiceChanged, player, { Seq, Current = nil, Reason })`.

### 3.6 `VehicleUiState` 추가(deck-logic, D-191)
머리말 "(7b 추가)": `summonCompute` 가 `Snapshot.BasePads`·`Deck`(선택 필드)로 줄 상태 `Oversized`·`DeckMoving` 을 더하고 없으면 7a 와 같다. `SpawnChoiceUiState.compute/acceptSnapshot/buttonRect/panelRect` 는 스텁 머리말이 정본.

### 3.7 클라이언트(deck-client, D-195)
- **`SpawnChoiceController`(75)**: `Init`(대기 금지, 서버 통신 없음)에서 View·입력·Attribute(`Faction`·`SpawnPhase`)·`Humanoid.SeatPart`(앉음 여부)·`Net.onClientEvent(SpawnChoiceChanged)` 연결, PlayerGui 가 없으면 `Start` 가 기다려 만든다. 상태 = 스냅샷·`lastSeq`(`acceptSnapshot`)·`pending`·`result`·`notice`·`open`. 열기(버튼·PC `Config.Carrier.Client.OpenKey`, `gameProcessed`·`GetFocusedTextBox() ~= nil` 이면 무시) → `Spawn.GetChoices` 즉시 + `Client.PollSeconds` 마다(별도 스레드, `pollToken`), 닫히거나 `ButtonVisible` 이 꺼지면 중단. 줄 '선택' → `pending = true` → `Net.invokeServer(SpawnSetChoice, id?)`(pcall, 전달값 = 줄 `Id`, 기지 줄 nil) → `(ok, code, current)` 형식 검사 → `result`·스냅샷 `Current` 갱신 → 재조회. 서버 알림 수신 → `notice`·스냅샷 `Current = nil`·재조회. 갱신은 `task.defer` 로 합침, Heartbeat 연결 없음. 시험용 `getView`·`getState`. 계산 = `SpawnChoiceUiState.compute`(좌석 = `Humanoid.SeatPart ~= nil`).
- **`Ui/SpawnChoiceView.new({ Parent, Config }) → View`**: `ScreenGui "SpawnChoice"`(`ResetOnSpawn = false`, `DisplayOrder = Ui.SpawnChoice.DisplayOrder`, 막·패널·줄 스크롤) + `"SpawnChoiceOpen"`(`OpenButtonDisplayOrder`, `Hud` 투명 틀 + `OpenButton`) 두 개(6a `VehicleSummonView` 와 같은 구조·`UIScale = Config.Platform`). `View:Render(vm)`·`View:SetLayout(screen, isTouch)`(버튼 = `buttonRect(ui, 배율 적용 전 화면, VehicleUiState.openButtonRect(Config.Ui, 같은 화면))`)·`View:SetOpen(open)`·`View:Destroy()`, 신호 `OpenPressed`·`ClosePressed`·`SelectPressed(id: string?)`. 입력은 `Activated`(마우스·터치).
- **`VehicleController` 추가(동작 보존)**: `cleanSnapshot` 이 `BasePads`(문자열 표 — 값은 `Ready|NoPad|Busy`만)·`Deck`(`None|Moving|Ready` 만)를 형식 검사해 통과시키고 `summonCompute` 입력 `Snapshot` 에 그대로 담는다. 없거나 형식 불량이면 nil(7a 와 같다). View·리모트·누적기 변경 없음.

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Carrier.Deck` | `MaxSummonSpeed SummonRange MaxVerticalGap PadThickness TakeoffMarginRatio` | logic·server(읽음) |
| `Carrier.Spawn` | `HeightOffset OccupyRadius OccupyVerticalGap` | logic·server |
| `Carrier.SpawnChoice` | `MaxIdLength MaxListed NoticeReasons{CarrierGone Faction}` | logic·server |
| `Carrier.Repair` | `Interval Radius AmountRatio IncludeSelf AllyMode AllowStacking MaxCarriersPerTick MaxShipsConsidered MaxRepairsPerTick` | logic·server |
| `Carrier.Client` | `PollSeconds ResultClearSeconds NoticeSeconds OpenKey WaitForChildTimeout` | client |
| `Ui.SpawnChoice` | 표시 순서 48/43·열기 버튼 220x48·창 520·줄 88·버튼 140x56·색·글자 크기 | logic·client |
| `Strings.Vehicle.{StatusOversized,StatusDeckMoving,Results.Oversized}` · `Strings.SpawnChoice` | 문구(`Results`·`Notices`) | logic·client |
| `Net.RateLimitOverrides` | `Spawn.GetChoices` 1/3 · `Spawn.SetChoice` 2/4 | server |
| `Debug.Carrier.VerboseLog` | 로그(라이브 false) | server |
| `Data/Vehicles.Info[Mil_Carrier_T1].Deck` | `TopY Pads[2] Spawns[6]`(로컬 오프셋·임시값) | logic·server |
관계(설계자의 `carrier_config.spec` 이 검사): 모든 부활 지점이 한 패드의 소환 범위 안·부활 지점끼리 `OccupyRadius` 초과·패드끼리 점유 원 안 겹침과 차선 분리·좌석이 활주 경로에 없음·**이륙 활주 필요 거리 × `TakeoffMarginRatio` <= 패드에서 선수까지 거리**·갑판 고도가 `Aircraft.Altitude.MinHeight`보다 높음·서 있는 높이 차 <= `MaxVerticalGap` < 수면 높이 차·수리 상한이 군대 상한(45)·함선 2척/플레이어 이상·`AmountRatio` 로 완전 회복 30~600초·`PollSeconds` >= 호출 제한 간격·Strings 키·서식·터치 크기 44px·표시 순서.

## 5. Names (추가됨)
`Remote.SpawnGetChoices = "Spawn.GetChoices"`, `SpawnSetChoice = "Spawn.SetChoice"`, `SpawnChoiceChanged = "Spawn.ChoiceChanged"`. `Attr`·`Tag`·`Folder` 추가는 **없다**(항모 식별자는 서버 메모리·리모트 값이고 Attribute 로 복제하지 않는다).

## 6. 리모트 프로토콜
| 이름 | 종류·방향 | 인자 → 서버 검증 / 반환 |
|---|---|---|
| `Spawn.GetChoices` | RemoteFunction C→S | 인자 없음(있어도 무시) → `ChoicesSnapshot?` = `{ Seq: number, Current: string?, Carriers: { { Id: string, OwnerName: string?, IsMine: boolean, DeckUsable: boolean } } }`. 접속·Military 가 아니면 nil. `Carriers` 는 `MaxListed` 이하·내 항모 먼저. 호출 제한 1/3 |
| `Spawn.SetChoice` | RemoteFunction C→S | `(choice: string?)`(nil = 기지) → `(ok: boolean, code: string, current: string?)`. 서버 검증: Military → 타입·길이(`MaxIdLength`) → 살아 있는 아군 항모 존재. 코드 `Ok/Invalid/WrongFaction/NotFound`(클라이언트 전용 `Error`). 호출 제한 2/4. 클라이언트 값에 의존하는 것 없음(식별자는 서버 목록과 대조) |
| `Spawn.ChoiceChanged` | RemoteEvent S→해당 본인 | `{ Seq, Current = nil, Reason = "CarrierGone" }`. 서버가 선택을 지웠을 때만(알림 사유 설정 시). 클라이언트는 `Reason` 문구가 없으면 무시. 클라이언트가 `WaitForChild` 로 기다리므로 `SpawnChoiceService.Init` 이 `Net.event` 로 미리 만들어 둔다 |
소환(`Vehicle.Summon`)·소환 창(`Vehicle.GetState`)은 6a 리모트 그대로(새 코드 `Oversized`·스냅샷 선택 필드 2개만). 소환 가능 여부·해금·패드·정지 한도·선택·수리는 전부 서버가 정한다.

## 7. 수명주기·Priority
서버: `VehicleService` 76(추가)·`SpawnService` 30(추가)·**`SpawnChoiceService` 79**(`Init` 에서 `ctx.Services.SpawnService/VehicleService/FactionService`, 없는 서비스는 nil 검사). Heartbeat 누적기 `VehicleService` 4개(지상 점검·고속 점검·기본 차량·**수리**), 연결은 Janitor, `Init` 재호출에도 겹치지 않음(핸들러 포함), 대기 금지. `SpawnChoiceService` 는 Heartbeat 연결 없음(이벤트·오버라이드 호출만). 클라이언트: `SpawnChoiceController` **75**(`ShipController` 74 뒤). `profile_write_window.spec` 이 `Init` 의 대기·Net 수신을 잡는다(클라이언트는 `Net.invokeServer` 만).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 8(방공) | 갑판 항공기·항모도 `VehicleService.damage` 피해자(6a 배율). `SpawnService.registerSpawnOverride` 는 기지 반파·재건 중 부활 위치 대체에 쓸 수 있다 |
| 9(건물 파괴) | 영향 없음 |
| 10(파밍/개조) | `VehicleService.repair`·`setHealthScale`(최대 체력 변경은 수리 비율에 자동 반영) |
| 12(모바일) | `Ui.SpawnChoice`·`SpawnChoiceUiState.buttonRect` 겹침 허용치를 0 으로 |
| 13(성능) | `getCounters()`(`DeckSummons·RepairTicks·Repaired·RepairedHealth`)·Heartbeat 누적기 4개·수리 틱 비용 = 항모 수 × 함선 수(상한 50 x 100)·`Spawn.GetChoices` 폴링 2초 |
| 모든 단계 | 차량 Attribute 는 `VehicleService`, 항모 선택 상태는 `SpawnChoiceService`, 피해는 `CombatService.applyDamage` 로만 |

## 9. 테스트 계획 (사양 문장 → 스펙, `tests/unit/carrier/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식의 시뮬레이션 스펙(실제 `VehicleService`·`SpawnService`·`SpawnChoiceService` 소스를 가짜 세계에서 실행).
**9.1 test-support(가장 먼저)** — `carrierworld.spec`·`serviceworld_carrier.spec`·`clientworld_carrier.spec`: `ServiceWorld.new({ carrier = true | { ... } })` = `ship`(→ `projectile`→…)과 `aircraft` 를 같이 켠 세계에 `CarrierWorld` 설치(기본 기지 = 공군기지 + 해군기지 `AircraftWorld`/`ShipWorld.defaultBases()` 합성). 서버: ① `world.addCarrier({ Owner = player?, Position, Yaw, Speed, Health, Driver = false })` → 7a `addShip` 핸들 + 항모 식별자(`world.carrierId(model)` = `VehicleService.getCarriers()` 에서 찾음) ② `world.standOnDeck(player, carrier, padIndex?)`(루트 = 갑판 윗면 + 3, 시험 편의 값)·`world.deckPadWorld(carrier, index)` ③ `world.setCarrierSpeed(model, speed)` ④ `world.stepRepair(초?)`(= 수리 간격만큼 시계·Heartbeat 한 번)·`world.addShip` 의 `Health` 로 부상 함선 ⑤ `world.oversizedAircraft(id)` = `opts.patches` 로 `Data/Vehicles.Info[id].Size = "Oversized"` 를 주입하는 값 ⑥ 스폰 흐름: 진짜 `SpawnService` 를 켜는 옵션(`services` 에 포함)에서 `world.respawn(player)`(사망 → 쿨타임 → 스폰 CFrame 기록, 기존 `spawnservice_sim` 방식)·가짜 `SpawnService` 일 때 `world.spawnOverride(player)`(등록된 오버라이드 호출) ⑦ `world.spawnChoiceCalls`. 클라이언트(`ClientWorld.new({ carrier = true })`): ⑧ 가짜 `Net.invokeServer("Spawn.GetChoices")`/`("Spawn.SetChoice")` — `world.setChoicesResponse(Packed|표|false|RAISE|fn)`·`world.setSetChoiceResponse(fn)`·호출 기록 ⑨ `world.fireChoiceChanged(payload)`(`Spawn.ChoiceChanged` 수신) ⑩ 기존 `Vehicle.GetState` 가짜에 `BasePads`·`Deck` 필드를 실을 수 있음. 기존 시험의 기본 동작은 그대로(옵션을 켰을 때만).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| 갑판 레이아웃: 로컬 오프셋 → 월드(yaw 0·90·180·임의, 항모 위치 평행 이동)·패드 `Id/Kind/Y/Moving/Range`·속도 한도(경계 포함)·비유한 → 빈 목록·`yawOf`↔`CFrame.Angles` 일치·`carrierId` | `carrierdeck.spec`(logic) |
| 갑판 부활 지점: 월드 높이·`occupiedSpawns`(반경·높이 경계)·`pickSpawnIndex`(순환·빈 지점 우선·모두 사용 중·cursor 비정상)·`takeoffRun`/`runToBow`(설정 사실과 일치) | `carrierdeck_spawn.spec`(logic) |
| "**항모는 반경 안의 아군 함선 체력을 … 수리·회복한다(반경과 회복량은 Config)**": 반경 안·밖(경계 포함)·아군(`Faction`·`Owner` 모드)·최대 체력 상한·**파괴된 함선 회복 불가**·자기 제외·다른 항모 포함·`AllowStacking`·세 상한·결정적 | `carrierrepair.spec`(logic) |
| `heal`: 클램프·파괴 안 되살림·비유한·입력 불변·`apply` 와 대칭 | `vehicledamage_heal.spec`(logic) |
| "**Oversized는 갑판 소환을 거부한다**": 갑판 패드 후보·`Moving`·범위·높이 차·`ExcludeDeck`·`Oversized` 코드(갑판만 범위 안)·기지 패드가 있으면 기지로·기지 패드 모두 사용 중이면 `PadBusy`·**갑판 필드 없는 입력은 7a 와 같음**·자기 선체가 자기 패드를 막지 않음·`deckStatus` | `vehiclerules_deck.spec`(logic) |
| 소환 창: `Oversized`·`DeckMoving` 줄 상태·`BasePads`/`Deck` 없으면 7a 와 같음·문자열 키 누락 error | `vehicleuistate_deck.spec`(logic) |
| "**모든 군인이 항모 갑판을 스폰 지점으로 골라**": `validate` 순서(WrongFaction → Invalid → NotFound → Ok)·nil = 기지·길이·타 진영 차량·죽은 항모·`listChoices`(내 항모 먼저·상한·`DeckUsable`)·`resolve` 폴백·`shouldNotify` | `spawnchoice.spec`(logic) |
| 스폰 선택 UI: 버튼 보임(Military ∧ 살아 있음/죽음 ∧ 앉지 않음)·문구·줄 구성·메시지 우선순위·`buttonRect`/`panelRect` 6개 화면(360x640·667x375·844x390·932x430·1280x720·1920x1080: 화면 안·차량 소환 버튼·진영 변경 버튼과 안 겹침·터치 44px 이상·허용치 고정) | `spawnchoiceuistate.spec`(logic) |
| 변이 시험(순수, `tests/support/Mutate`): 속도 한도 삭제·반경 검사 삭제·아군 판정 삭제·최대 체력 클램프 삭제·파괴 함선 회복 허용·자기 제외 삭제·갑판 Size 제외 삭제·높이 검사 삭제·선택 검증(타 진영·죽은 항모) 삭제·폴백 삭제·좌표 회전 부호 반전 | `carrier_logic_mutation.spec`(logic) |
| `AssetSpec` `CanCollide`·`Label` 검증(불리언·비어 있지 않은 문자열) | `assetspec_part.spec`(logic) |
| 서버 갑판 소환: 정지한 아군 항모 갑판 위에서 `Mil_Fighter_T1`·`Mil_Heli_T1` 성공(위치 = 패드 월드·높이 = 갑판 윗면 + 두께 + 여유·방향 = 항모 yaw + 패드 Yaw)·**소유자가 아닌 군인도 가능**·갑판에서 멀리/바다에서(높이 차)/항모 이동 중/파괴된 항모는 `NoPad`·패드 모두 점유면 `PadBusy`·**갑판 소환이 항모·다른 차량을 디스폰하지 않고 이전 항공기만 교체**·해금·쿨다운·진영·`Vehicle.GetState` 의 `Pads/BasePads/Deck` | `vehicleservice_deck_summon_sim.spec`(server) |
| 서버 Size 규칙: `Oversized` 주입 항공기는 갑판만 범위 안이면 `Oversized`·기지 패드 범위 안이면 기지로 성공·`SummonRejected.Oversized` 카운터 | `vehicleservice_deck_size_sim.spec`(server) |
| 서버 수리: 주기마다 반경 안 아군 함선 회복(`AmountRatio`)·반경 밖 불변·**운전자 유무 무관**·최대 체력 초과 없음·**파괴된 함선 불변**·항모 자신 제외·다른 항모 포함·진영·`AllowStacking`·`repair` 직접 호출·포인트·킬 크레딧·`Destroyed` 시그널 불변·카운터·누적기 4개·`Init` 재호출 | `vehicleservice_deck_repair_sim.spec`(server) |
| `SpawnService` 훅: 오버라이드 없으면 기존 동작 불변(공급자·임시 패드·`Gen` 낡은 작업·게이트)·nil/오류/잘못된 값은 다음 오버라이드 → 공급자 → 임시 패드·순서·해제·교체 안 함·다른 진영 무영향 | `spawnservice_override_sim.spec`(server) |
| 스폰 선택 서비스: Military 만·`SetChoice` 코드 4종·`GetChoices` 목록·내 항모 먼저·폴백(항모 디스폰/파괴 → 기지·알림 1회)·진영 전환·이탈 시 지움·갑판 부활 위치(월드 좌표·순환·사용 중 지점 피함)·리모트 호출 제한 설정·`Init` 재호출에 핸들러 하나·접속 동안만 | `spawnchoiceservice_sim.spec`(server) |
| 종단 흐름: 항모 소환 → 다른 군인 선택 → 사망 → 갑판 부활 → 갑판에서 전투기 소환 → 항모 파괴 → 폴백 부활 → 부상 함선 수리 | `carrier_flow_sim.spec`(server) |
| 변이 시험(서버): 갑판 패드 추가 삭제·Size 검사 삭제·정지 검사 삭제·높이 검사 삭제·아군 판정 삭제·반경 검사 삭제·클램프 삭제·파괴 회복 허용·선택 검증 삭제·폴백 삭제·진영 전환 시 정리 삭제·오버라이드 호출 삭제 | `carrier_server_mutation.spec`(server) |
| 클라이언트 스폰 선택(PC·모바일): 군인에게만 버튼·앉으면 숨김·창 열기/닫기·열 때 + 주기 조회·선택 → `Spawn.SetChoice` 인자·응답 반영·중복 클릭 방지·오류·nil 응답·서버 알림 문구·`ResetOnSpawn = false`·배율·터치 44px·`B` 키·채팅 중 무시 | `client_spawnchoice_sim.spec`(client) |
| 클라이언트 배치: 실제 연결 결과 = 순수 `buttonRect`/`panelRect`·기존 HUD(차량 소환 버튼·진영 변경·MapLoading 영역)와 겹침 허용치 고정 | `client_spawnchoice_layout_sim.spec`(client) |
| 클라이언트 소환 창: 스냅샷 `BasePads`·`Deck` 통과·`Oversized`·`DeckMoving` 줄 문구·없으면 7a 와 같음 | `client_vehicle_summon_deck_sim.spec`(client) |
| 변이 시험(클라): 앉아도 버튼 보임·서버 응답 무시·`pending` 삭제·스냅샷 필드 통과 삭제·`Seq` 검사 삭제 | `carrier_client_mutation.spec`(client) |
| 정합(통과 중·읽기 전용) | `carrier_config.spec`(설계자) |
기존 1~7a 스펙을 깨지 않는다(`names.spec`·`config.spec`·`project_sync.spec`·`vehicle_config`·`vehicleservice_*`·`ship_*`·`spawnservice_sim`·`mapservice_*`·정적 점검·`profile_write_window` 포함). 전체 게이트는 약 60초.

## 10. 결정·위험·미결
- 결정: `docs/DECISIONS.md` **D-188~D-200**(두 능력 해석 / 갑판 데이터·좌석 이동 / 패드 후보·높이 검사·점유 / Size·`Oversized` / 선택 모델·폴백 / SpawnService 훅 + 새 서비스 / 부활 위치 / UI / 수리 틱·API·아군·회복량 / 하지 않는 것).
- 위험(Studio·실제 엔진에서만 확인): ① **움직이는 항모의 갑판 부활**: 스폰 작업 중(스트리밍 대기 최대 3초) 항모가 이동하면 계산한 위치에서 벗어나 물에 빠질 수 있다 ② 항모 `Anchored`(빈 배)에서 항공기가 갑판에서 이륙·착지하는가(`GroundProbe` 가 갑판·패드 박스를 맞히는가, `GroundContactHeight` 3 안인가, 항공 충돌 추정 `AircraftCrash` 오탐) ③ 갑판 폭 40 에서 전투기 날개 20 의 차선·헬기 회전 날개가 좌석·표식과 부딪치는가(패드 2곳·좌석 선미 이동의 실제 여유) ④ 클라이언트 소유 항모의 `AssemblyLinearVelocity` 복제 지연이 `MaxSummonSpeed` 판정·수리 반경에 주는 오차 ⑤ 갑판 위 사람의 높이(`MaxVerticalGap` 7, 서 있는 높이 차 약 3·수면 약 8 — HipHeight·R6/R15 차이) ⑥ 항모가 디스폰될 때 갑판 위 항공기·사람(물에 빠짐·`AircraftCheck` 고도 위반)은 처리하지 않음 ⑦ 반경이 큰 수리(250)가 선체가 길어 '곁에 정박' 판정이 어색할 수 있음 ⑧ 폴백 알림이 부활 직전 화면에서 보이는가 ⑨ 모바일 스폰 선택 버튼 위치(위쪽 가운데 두 번째 줄)가 좁은 화면에서 진영 변경·차량 소환 버튼과 겹치지 않는가(순수 시험은 6개 화면 고정).
- 미결(이번에 결정하지 않음): 갑판 패드 3곳 이상·차선 확장, 이동 중 갑판 소환, 항모 소유자 전용 선택 옵션, 선택 영구 저장, 수리 중 전투 중단 규칙, 항모 디스폰 시 갑판 위 처리.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio 에서만 확인되는 것: 위 위험 ①~⑨, 항모 갑판 위에서 '차량 소환'(전투기·헬기)이 갑판 패드에 놓이는 위치·방향과 이륙 감, 갑판 패드 이름표 '항공 패드'·부활 지점 표식 모양, 스폰 위치 선택 버튼·목록(PC `B` 키·모바일 터치) 위치와 크기, 항모에서 부활했을 때 서 있는 위치, 항모 곁 부상 함선의 체력이 서서히 차는 속도(`AmountRatio`)와 반경(`Radius`)의 체감, `Debug.Carrier`.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저, deck-logic 과 병렬) | 이 문서 §3.4~§3.7·§9.1, `tests/support/{ServiceWorld,ClientWorld,VehicleWorld,AircraftWorld,ShipWorld}`, `tests/unit/ship/{shipworld,serviceworld_ship,clientworld_ship}.spec`, `tests/unit/faction/spawnservice_sim`(진짜 SpawnService 구동 방식), `Assets/Vehicles`, `Data/Vehicles`, `Config/{Carrier,Vehicle,Ship,Aircraft,Spawn,Map}` | `tests/support/CarrierWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld,VehicleWorld}.luau`(`opts.carrier` 최소 확장만), `tests/unit/carrier/{carrierworld,serviceworld_carrier,clientworld_carrier}.spec.luau` |
| **deck-logic** | §3.1~§3.3·§3.6·스텁 머리말, `Logic/{VehicleRules,VehicleUiState,VehicleDamage,SpawnFlow,SpawnPlacement,ShipDrive,AircraftDrive}`(선례), `tests/support/Mutate`, `tests/unit/vehicle/{vehiclerules_summon,vehicleuistate,vehicle_logic_mutation}.spec`, `tests/unit/ship/{vehiclerules_ship,ship_logic_mutation}.spec`(패턴), `Config/{Carrier,Vehicle,Ui,Strings,Aircraft,Ship}`, D-188~D-199 | `src/shared/Logic/{CarrierDeck,CarrierRepair,SpawnChoice,SpawnChoiceUiState}.luau`, `src/shared/Logic/{VehicleRules,VehicleUiState,VehicleDamage}.luau`(§3.3·§3.6 추가만), `tests/unit/carrier/{carrierdeck,carrierdeck_spawn,carrierrepair,vehicledamage_heal,vehiclerules_deck,vehicleuistate_deck,spawnchoice,spawnchoiceuistate,assetspec_part,carrier_logic_mutation}.spec.luau` |
| **deck-server**(test-support·deck-logic 뒤) | §3.4·§3.5·§7·§9, `Services/{VehicleService,SpawnService,FactionService,MapService,CombatService}`, `server/Vehicle/VehicleBody`, `Logic/Carrier*`·`SpawnChoice`·`VehicleRules`·`VehicleDamage`(**실제 구현**), `Config/{Carrier,Vehicle,Ship,Aircraft,Spawn,Net,Debug}`, D-188~D-200, `tests/support/*`, `tests/unit/faction/spawnservice_sim`·`tests/unit/ship/vehicleservice_ship_*` | `src/server/Services/{VehicleService,SpawnService}.luau`(§3.4·§3.5 추가만), `src/server/Services/SpawnChoiceService.luau`(새), `tests/unit/carrier/{spawnservice_override_sim,vehicleservice_deck_summon_sim,vehicleservice_deck_size_sim,vehicleservice_deck_repair_sim,spawnchoiceservice_sim,carrier_flow_sim,carrier_server_mutation}.spec.luau` |
| **deck-client**(test-support·deck-logic 뒤) | §3.6·§3.7·§7, `Controllers/{VehicleController,FactionSelectController,ShipController}`, `Ui/{VehicleSummonView,FactionSelectView,ShipHudView}`, `Logic/{SpawnChoiceUiState,VehicleUiState,MapLoadingState}`(**실제 구현**), `Config/{Carrier,Ui,Strings,Platform,Vehicle}`, D-195 | `src/client/Controllers/SpawnChoiceController.luau`(새), `src/client/Ui/SpawnChoiceView.luau`(새), `src/client/Controllers/VehicleController.luau`(§3.7 추가만), `tests/unit/carrier/{client_spawnchoice_sim,client_spawnchoice_layout_sim,client_vehicle_summon_deck_sim,carrier_client_mutation}.spec.luau` |
`Names.luau`·`Config/*`·`Data/*`·`Assets/*`·`Util/Placeholder`·`Logic/AssetSpec` 스캐폴딩은 설계자 소유(읽기 전용, 값 조정만 허용). `tools/check/apinames_allow.txt`: 이번 단계는 새 Roblox API 가 없을 것으로 본다(`CFrame`·`Players:GetPlayerByUserId`·`AssemblyLinearVelocity`·`UserInputService` 는 이미 쓰는 이름) — 새 이름이 걸리면 공식 문서 확인 후 이유와 함께 추가만. deck-server·deck-client 는 deck-logic 이 끝나기 전에 스텁 시그니처만으로 개발해도 되지만 연결부 시뮬레이션 스펙은 test-support 가 끝난 뒤 쓴다. 통합 단계가 `lune run scripts/check fix` 전체 통과를 확인하고 `PROGRESS.md`·이 문서의 "결과"를 채운다.

## 13. 결과 (통합 단계가 채움)

### 구현 요약
- **순수 로직**: `Logic/{CarrierDeck,CarrierRepair,SpawnChoice,SpawnChoiceUiState}`(스텁 미구현 잔존 없음), `Logic/VehicleRules`(갑판 패드 후보·`Oversized`·`deckStatus`)·`Logic/VehicleUiState`(`Oversized`·`DeckMoving`)·`Logic/VehicleDamage.heal`(추가만, 갑판 필드 없는 입력은 7a 와 같음).
- **서버**: `VehicleService`(`Serial`·`CarrierId`·갑판 패드 `collectPads`·갑판 소환 자세·스냅샷 `BasePads`/`Deck`·`getCarriers`/`getCarrier`/`repair`·네 번째 누적기 수리 틱·카운터 `DeckSummons`/`RepairTicks`/`Repaired`/`RepairedHealth`), `SpawnService.registerSpawnOverride`, 새 `SpawnChoiceService`(79).
- **클라이언트**: `SpawnChoiceController`(75)·`Ui/SpawnChoiceView`, `VehicleController`(스냅샷 `BasePads`·`Deck` 통과).
- **시험 지원**: `tests/support/CarrierWorld.luau`(+ `ServiceWorld`·`ClientWorld`·`VehicleWorld` 의 `opts.carrier`).
- **검증**: `lune run scripts/check fix` 첫 실행에서 전체 통과(stylua·selene·tests·requires·apinames·build, 약 61초). 테스트 7726개·스펙 295개(7a 7135개·270개 대비 +591개·+25 스펙, `tests/unit/carrier/` 25개 스펙).
- **공개 API 한눈에**: `VehicleService.getCarriers() → { CarrierInfo }`·`getCarrier(id)`·`repair(vehicle, amount) → number`, `SpawnService.registerSpawnOverride(faction, fn) → 해제 함수`, `SpawnChoiceService.getChoice/setChoice/getCounters`, 순수 `CarrierDeck.{carrierId,yawOf,isStill,worldPads,worldSpawns,occupiedSpawns,pickSpawnIndex,takeoffRun,runToBow}`·`CarrierRepair.{isAlly,amountFor,plan}`·`SpawnChoice.{validate,listChoices,resolve,shouldNotify}`·`SpawnChoiceUiState.{compute,acceptSnapshot,buttonRect,panelRect}`·`VehicleRules.deckStatus`·`VehicleDamage.heal`.

### 통합 단계 점검
- 게이트는 첫 실행에서 통과했다(구현자가 보고한 `vehicle_logic_mutation` 변이 대상 문자열 불일치는 이미 해소돼 있었다).
- 계약 대조: 리모트 이름(`Spawn.GetChoices`·`Spawn.SetChoice`·`Spawn.ChoiceChanged`)이 `Names`·서버 핸들러·클라이언트 호출에서 일치, `SpawnChoiceService` Priority 79·`SpawnChoiceController` 75, `Spawn.GetChoices` 응답 `Seq` 는 응답마다 증가(2초 폴링 변화가 `acceptSnapshot` 에 막히지 않는다), `Spawn.ChoiceChanged` 페이로드 `{ Seq, Current = nil, Reason }`(`Reason` 은 `Strings.SpawnChoice.Notices` 키)를 코드에서 확인했다. `error("미구현")` 스텁 잔존 없음. 계약 §9.2 의 모든 스펙 파일이 `tests/unit/carrier/` 에 있다.

### 계약 구체화(구현자 보고 반영)
- 카운터 `SpawnChoiceService.Fallbacks` = 선택한 항모가 사라져(`CarrierGone`) 서버가 선택을 지운 횟수(이벤트로 지웠든 부활 때 지웠든 선택을 지운 한 번만 센다). 진영 전환으로 지운 것은 세지 않는다.
- `Spawn.GetChoices` 응답·`Spawn.ChoiceChanged` 알림의 `Seq` 는 서비스 전역으로 늘어나기만 한다(`SetChoice` 성공·응답·알림마다 +1). 클라이언트는 알림 `Seq` 를 쓰지 않는다.
- `VehicleService.repair` 는 수리 틱뿐 아니라 직접 호출도 `Repaired`(회복 > 0 인 호출 수)·`RepairedHealth` 에 센다. `RepairTicks` 는 항모가 있던 틱만 센다.
- `CarrierDeck.worldPads` 는 항모 `Position`·`Yaw` 가 비유한이면 빈 목록. `VehicleService.collectPads` 는 `Position.Y`(몸체 중심)를 넘기고 패드 높이는 `Position.y + TopY + PadThickness`. `collectVehiclePoints` 는 항모 선체 점에 `Id = CarrierId`, `playerPoint` 는 `y = root.Position.Y` 를 싣는다(자기 선체가 자기 갑판 패드를 막지 않는다).
- `Oversized` 는 `checkSummon` 이 `pickPad` 를 두 번 부른다(`ExcludeDeck` 한 번, `NoPad` 일 때 갑판 포함 한 번). 스냅샷 `BasePads` = `pickPad(..., { ExcludeDeck = true })` 상태 문자열(`Ready`/`NoPad`/`Busy`), `Deck` = `VehicleRules.deckStatus`.
- `SpawnChoiceUiState.compute` 에는 `DeadPhase` 입력이 있다(`Names` 의 `SpawnFlow` Dead 값). 앉음 = `Humanoid.SeatPart ~= nil`. 기지 줄은 스냅샷이 nil 이어도 항상 있고 이때 `Selected = true`·`CanSelect = false`.
- 시험 지원: `ServiceWorld.new({ carrier = true, patches = ServiceWorld.oversizedAircraft("Mil_Fighter_T1") })` 또는 세계를 만든 뒤 `world.oversizedAircraft(id)`(복원 함수 반환)로 항공기를 `Oversized` 로 만든다.

### 알려진 한계
- 연결부는 가짜 Roblox 환경에서만 시험(위험 ①~⑨ 은 Studio 확인, `PROGRESS.md` 사용자 직접 확인 목록).
- **모바일 겹침(12단계에서 0 으로)**: 360x640 화면에서 스폰 선택 열기 버튼이 왼쪽 가운데 포인트 표시와 약 4910px² 겹친다. 모바일 가로 화면은 터치 배율 1.2 때문에 상점·클랜 버튼과 겹친다(`client_spawnchoice_layout_sim.spec` 의 `KNOWN_OVERLAP.touch`, 12단계에서 허용치를 0 으로 줄일 때 함께 낮출 것). 순수 `spawnchoiceuistate.spec` 의 `KNOWN_OVERLAP["360x640"]` 도 같이.
- 항모가 사라질 때 갑판 위 항공기·사람 처리, 이동 중 갑판 소환·이륙, 선택 영구 저장, 기지 5곳 중 선택은 없다(D-200).
- `CarrierWorld` 가 만드는 가짜 Player 에는 `DisplayName` 기본값이 없어(서버는 비면 `OwnerName = nil`) 시험이 필요하면 `player.DisplayName` 을 직접 넣는다.

## 결과

- **최종 검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 61초). 테스트 7728개·스펙 295개(7a 7135개·270개 대비 +593개·+25 스펙). 리뷰 보류 항목 없음.
- **공개 API 요약**: 서버 `VehicleService.getCarriers()`·`getCarrier(id)`·`repair(vehicle, amount) → 실제 회복량`, `SpawnService.registerSpawnOverride(faction, fn) → 해제 함수`(진영당 여러 개 등록 가능), `SpawnChoiceService.getChoice/setChoice/getCounters`(Priority 79, 리모트 `Spawn.GetChoices`·`Spawn.SetChoice`·`Spawn.ChoiceChanged`). 순수 `CarrierDeck`·`CarrierRepair`·`SpawnChoice`·`SpawnChoiceUiState`·`VehicleRules.deckStatus`·`VehicleDamage.heal`. 클라이언트 `SpawnChoiceController`(75)·`SpawnChoiceView`. 자세한 목록은 위 §13.
- **알려진 한계**: 연결부는 가짜 Roblox 환경(`CarrierWorld`)에서만 시험했다. 모바일 겹침은 허용치로 고정(12단계에서 0). 항모가 사라질 때 갑판 위 항공기·사람 처리, 이동 중 갑판 소환·이륙, 선택 영구 저장, 기지 5곳 중 선택은 없다(D-200).
- **다음 단계(8)에 주는 인수인계**: `SpawnService.registerSpawnOverride` 로 기지 반파·재건 중 부활 위치를 대체할 수 있다(여러 훅 중 먼저 위치를 돌려주는 것이 쓰이는 방식이라 `SpawnChoiceService` 와의 우선순위는 8단계 설계가 정한다). 갑판 항공기·항모는 `VehicleService.damage` 피해자이고, `VehicleService.repair`·`setHealthScale` 을 10단계 개조·수리가 재사용한다. 방공 포탑 피해는 `CombatService.applyDamage` 로만 낸다. 13단계는 `getCounters()` 와 Heartbeat 누적기 4개를 본다.
