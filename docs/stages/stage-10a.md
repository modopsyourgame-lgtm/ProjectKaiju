# 10a단계 설계 계약 — 민간인 획득 체계: 파밍·해금·민간 차량 소환 [10단계 1/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-247~D-257**, 그리고 D-027~D-041·D-082~D-102·D-129~D-141·D-218~D-229), 이전 계약 `stage-1.md`(§8 파밍 정리 규약), `stage-2a.md`(상점·해금), `stage-4.md`(Loadout·WeaponService), `stage-6a.md`(§3.6 소환·§8), `stage-3b.md`(집 프록시), `stage-9a.md`(§3.7 `getSite`), `stage-8.md`(토스트 패턴).
구현자는 자기 소유 파일(§12)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다. **10b(건설·경보·차량 개조 5종)가 이 단계의 `FarmService` 공개 API·`Attr.VehicleFarmed`·장부에 의존하므로** 이름·형식을 바꾸지 않는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/Farm.luau`(새, 값 채움) · `Config/{Net(Farm.GetState),Strings(Farm),Ui(FarmGarage·FarmToast),Debug(Farm),Vehicle(SummonFactions.Civilian = true)}.luau` · `Names.luau` 추가분(Attr 1·Tag 1·Remote 3·`FarmResult` 섹션) · `Logic/{FarmSite,FarmLoot,FarmLedger,FarmSummon,FarmUiState}.luau`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다) · `tests/unit/farm/farm_config.spec.luau`(통과 중) · `tests/unit/vehicle/vehicle_config.spec.luau` 한 줄(`SummonFactions.Civilian` 기대값 true). 값이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- "무기는 권총~소총 등 총기류까지만 있다. 무기, 민간 차량(임시 2종), 개조 부품은 두 가지 방법으로 얻는다. 맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다. 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다. 파밍 지점은 일정 시간 뒤 다시 채워진다(Config)."
- "소환 규칙: 플레이어마다 가장 최근에 소환한 차량 1대만 남고 이전 소환 차량은 디스폰된다." / "군 차량에 민간인이 탈 수 있고, 민간 차량에 군인이 탈 수 있다." / "군대는 건설과 개조를 할 수 없다." / "서버 권한: 소환은 서버에서만 확정한다." / "PC 와 모바일 모두 지원." / "3D 디자인 추측 금지."
### 하는 것
(1) 파밍 지점 = 마을 집(Kind `House`) 하나당 1곳(집 프록시 파트에 `ProximityPrompt`, 민간인만, 서버가 진영·거리·지점 상태·플레이어 쿨다운 검증, 비면 프롬프트 끔·`Config` 시간 뒤 재충전, 9a 로 부서진 집은 불가, 맵 재생성 시 새로 만듦) (2) 획득 표 굴림(`FarmLoot`, 주입 난수): 무기 4종·민간 차량 2종·개조 부품 5종, 무기는 `WeaponService.giveWeapon(…, "Farmed")`, 차량 권리·부품은 서버 메모리 장부(`FarmLedger`, 영속 저장 안 함) (3) 잃는 규칙: 사망·진영 전환·서버 이탈 → 장부 정리(무기는 4단계 훅이 이미 지운다), 파밍 차량 권리는 그 차량이 파괴되면 소멸 (4) 민간 차량 소환(해금했거나 파밍 권리가 있는 `Civ_Vehicle_1/2`): 기존 `Vehicle.Summon` 창구, 플레이어 앞 지면의 빈자리에 배치(`FarmSummon`) (5) 클라이언트: 파밍 토스트·차고 창(내 파밍 부품·차량 권리·소환 버튼, PC `G` 키·모바일 버튼).
### 하지 않는 것
건설·경보 장치·차량 개조 설치(10b — 부품은 장부에 쌓이기만 한다) · 무전(11) · 파밍품 영속 저장(프로필 스키마 불변, `DataService` 에 쓰지 않는다) · 실제 3D 아이템 모양(파밍 지점은 기존 집 프록시, 새 파트 없음) · 소리 · 파밍 지점 상호작용 애니메이션 · 군인의 파밍 · 개조 부품 상점 UI 변경.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `tests/support/FarmWorld.luau`(새), `ServiceWorld`·`ClientWorld`(`opts.farm` 최소 확장) | 시험 지원 | 마을 집 프록시가 있는 가짜 플랜·지면 Raycast·가짜 `DestructionService`·난수 주입·파밍 도우미·클라이언트 파밍 리모트 | test-support |
| `Logic/FarmSite` | 순수 | 지점 목록(플랜→지점)·상태(Ready/Empty)·재충전 시각·`check`(검사 순서·코드)·플레이어 쿨다운·안내 간격 | farm-logic |
| `Logic/FarmLoot` | 순수 | 획득 표(가중치) 항목 목록·굴림 제외 규칙(해금·보유 무기·상한)·가중 추첨(주입 난수) | farm-logic |
| `Logic/FarmLedger` | 순수 | 장부(차량 권리·부품 개수·세대 `Epoch`) 추가·소모·정리·스냅샷 | farm-logic |
| `Logic/FarmSummon` | 순수 | 민간 소환 검사(`check`)·플레이어 앞 후보 위치·점검 상자·지면 판정(`evaluate`) | farm-logic |
| `Logic/FarmUiState` | 순수 | 서버 스냅샷·결과 파싱·토스트 문구·차고 창 상태·창 배치 | farm-logic |
| `Services/FarmService`(86) | Roblox(서버) | 지점 생성·프롬프트·상호작용·굴림 적용·재충전·장부·정리·`Farm.*` 리모트·공개 API | farm-server |
| `server/Farm/FarmSites`·`FarmPlacement`(새) | Roblox(서버) | 집 프록시 찾기·프롬프트 만들기 / 후보별 Raycast·`GetPartBoundsInBox` 점검 | farm-server |
| `Services/VehicleService`(**추가만**)·`server/Vehicle/VehicleBody`(**추가만**) | Roblox(서버) | 민간 소환 분기(`summonCivilian`)·`getSummonInfo`·파밍 차량 표식 | farm-server |
| `Controllers/FarmController`(78) + `Ui/FarmToastView`·`Ui/FarmGarageView` | Roblox(클라) | 토스트·차고 열기 버튼(G 키)·창·소환 버튼·스냅샷 조회 | farm-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 시각은 `workspace:GetServerTimeNow()`. 서비스끼리 `require` 금지(`ctx.Services`, 없는 서비스는 nil 검사 — 시험 세계에 일부만 있다).

### 3.1~3.5 순수 모듈 — **규칙은 스텁 머리말·주석이 계약**(검사 순서·코드 값·경계 포함 여부). 요점
- **`FarmSite`**: `sitesFromPlan(cfg, buildings) → { {Id,x,z} }`(Kind == `Site.Kind`, Id 순, `MaxSites` 상한) · `newState/take/refill/dueIds`(재충전은 `Refill.Seconds × timeScale`, 시계 되감김 보정) · `check(cfg, input) → Code` 순서 `Invalid → WrongFaction → NotAlive → NotReady → TooFar → Cooldown → Damaged → Empty → Ok` · `cooldownLeft` · `shouldNotify`. 서비스 전용 코드 `NoLoot`·`Failed` 도 `Code` 에 있다(지점을 소모하지 않는 실패).
- **`FarmLoot`**: `entries(Config.Farm.Loot, UnlockCatalog.Items)`(Kind 순서 Weapon→Vehicle→Mod, Sort, Id) · `excludedIds`(해금한 상품·보유 무기·슬롯 가득·장부 상한 `MaxPerItem` 도달분 제외) · `roll(entries, rand, excluded) → Entry?`(rand 는 항목이 있을 때 정확히 1회) · `force`(Debug).
- **`FarmLedger`**: 제자리 변경 상태 `{ Vehicles, Mods, Epoch }`. `add`(`BadKind → BadId → Full → Ok`)·`count`·`hasVehicle`·`consume(ledger, kind, id, epoch?)`(낡은 세대면 false)·`clear`(Epoch + 1, 지운 개수 반환)·`snapshot`·`counts`. 세대는 "사망 전 소환한 파밍 차량이 나중에 파괴되어 새 삶의 같은 권리를 지우는" 일을 막는다.
- **`FarmSummon`**: `check(Config.Vehicle, Data/Vehicles, input) → (Code, Source?)` 순서 `Invalid → Disabled → WrongFaction → NotAlive → NotReady → NotUnlocked(해금도 권리도 없음) → Cooldown → LimitReached → Ok`, `Source` = 해금이 있으면 항상 `"Unlocked"`(파밍 권리를 아낀다), 해금이 없고 권리가 있으면 `"Farmed"`. 배치: `candidates`(시선 기준 Forward/Right, 오른쪽 = `(-f.z, f.x)`)·`yawDegrees`·`probeBox`·`evaluate`(`NoGround → Water → Steep → StepUp → StepDown → Blocked → Ok`). `NoSpace` 는 연결부가 후보를 모두 점검해 실패했을 때의 코드(`check` 뒤 9번째 자리).
- **`FarmUiState`**: `parseSnapshot/acceptSnapshot/parseResult`(외부 값 방어) · `toastMessage/toastCompute`(최신 `MaxVisible` 줄, 페이드) · `resultMessage` · `garageCompute`(열기 버튼 보임 = 민간인 ∧ 살아 있음, 차량 줄 상태 `NotOwned → Unknown → Cooldown → Ready`, 부품 줄, 메시지) · `panelRect`. 열기 버튼 자리는 `VehicleUiState.openButtonRect` 를, 토스트 줄 자리는 `BaseUiState.toastRects(Config.Ui.FarmToast, …)` 를 연결부가 그대로 쓴다(중복 구현 금지).

### 3.6 `FarmService` (서버, Priority 86) — `Services/FarmService.luau`
```lua
-- 시그널: 모듈 로드 시점에 만든다
FarmService.Farmed: Signal         -- :Connect(function(player: Player, kind: string, itemId: string, siteId: string) end)  kind = Names.FarmResult 의 Weapon|Vehicle|Mod. 파밍 성공(지점 소모 직후)
FarmService.LedgerChanged: Signal  -- :Connect(function(player: Player, reason: string) end)  reason = "Add"|"Consume"|"Clear"
FarmService.Cleared: Signal        -- :Connect(function(player: Player, reason: string, removed: number) end)  reason = "Died"|"Faction"|"Left". 장부 정리(항목 0개여도 세대는 오른다)
FarmService.hasVehicleRight(player: Player, vehicleId: any): boolean     -- 장부에 그 차량 권리가 1개 이상. VehicleService 가 부른다
FarmService.getEpoch(player: Player): number                            -- 장부 세대(접속 전이면 0). 파밍 소환 때 Attr.VehicleFarmed 에 쓴다
FarmService.getInventory(player: Player): { Vehicles: { [string]: number }, Mods: { [string]: number } }   -- 복사본(없으면 빈 표). 10b 가 읽는다
FarmService.getModCount(player: Player, modId: any): number
FarmService.consumeMod(player: Player, modId: any): boolean             -- 10b 설치용(서버 전용): 장부 부품 1개 소모. LedgerChanged("Consume")
FarmService.grantForTest(player: Player, kind: string, itemId: string): (boolean, string)   -- 시험·Studio 전용: kind "Vehicle"|"Mod" 장부 추가(FarmLedger.Code), "Weapon" 은 giveWeapon(Farmed)
FarmService.setRandom(fn: (() -> number)?)                              -- 시험용 난수 주입(nil = 기본 Random). 반환 [0,1)
FarmService.getSites(): { { Id: string, Phase: string, RefillAt: number?, Enabled: boolean } }   -- Id 순 복사본(진단·시험)
FarmService.forceRefill(siteId: string): boolean                        -- 시험용: 즉시 재충전
FarmService.getCounters(): { Sites, Interactions, Rejected: { [Code]: number }, Loots: { Weapon, Vehicle, Mod }, Empty, Refills, Cleared, Notices }
```
- **상태**: `sites: { [Id]: { State: FarmSite.SiteState, Part: BasePart, Prompt: ProximityPrompt, X, Z } }`, `players: { [Player]: { Ledger: FarmLedger.Ledger, LastFarmAt: number?, LastNoticeAt: number?, StateSeq: number } }`, 입력 어댑터(난수 함수), Heartbeat 누적기 1개, Janitor.
- **지점 만들기(`MapService.Ready(true)` 와 `Start` 에서 이미 준비면; 멱등)**: 이전 지점·프롬프트·연결 전부 정리 → `FarmSite.sitesFromPlan(Config.Farm, plan.Buildings)` → `Tag.MapBuilding` 인스턴스 중 `Attr.BuildingId` 가 지점 Id 인 것(없으면 경고 한 번 후 건너뜀) → `Tag.FarmSite` 부여 + `ProximityPrompt`(이름 `FarmPrompt`, `ActionText/ObjectText = Strings.Farm.Prompt`, `HoldDuration`·`MaxActivationDistance`·`KeyboardKeyCode`·`RequiresLineOfSight` 는 `Config.Farm.Site`, `Enabled = true`, `Parent` 마지막) + `Triggered` 연결. 새 파트를 만들지 않는다(파트 예산). 한 동기 구간(지점 ≤ `MaxSites`).
- **상호작용(`Triggered(player)`) — 한 동기 구간(yield 없음), 순서가 계약**: ① 입력 모으기: `Site`, `Faction = FactionService.getFaction`, `Alive = SpawnService.getPhase == "Alive" ∧ Humanoid.Health > 0`, `Ready = MapService 계획 있음 ∧ not SpawnService.isSpawnHeld()`, `Now`, `LastFarmAt`, `Distance`(루트와 프록시 `Position` 의 수평 거리)·`HeightGap`(Y 차 절댓값), `Intact = (DestructionService.getSite(Id) == nil) or State == "Intact"` ② `FarmSite.check` ≠ Ok → `Rejected[코드] += 1`, `FarmSite.shouldNotify` 이면 `Farm.Result { Kind = Rejected, Code }`(`Empty` 코드는 `Kind = Empty`) ③ 굴림: `excluded = FarmLoot.excludedIds(Config.Farm.Loot, entries, { Unlocked = ShopService.isUnlocked 로 만든 표, WeaponIds = WeaponService.getLoadout(player).Slots 의 WeaponId, WeaponSlotsFull = #Slots >= Config.Combat.MaxSlots, VehicleCounts/ModCounts = FarmLedger.counts })`, `Debug.Farm.ForceItemId ~= ""` 이면 `FarmLoot.force`(제외되면 정상 굴림), 아니면 `FarmLoot.roll`. `nil` 이면 `NoLoot` 거절(지점·플레이어 쿨다운 소모 없음) ④ 적용: Weapon → `WeaponService.giveWeapon(player, id, Names.WeaponSource.Farmed)`(실패하면 `Failed` 거절·소모 없음), Vehicle/Mod → `FarmLedger.add`(`Full` 이면 `Failed`) ⑤ 확정: 지점 `FarmSite.take`(`Debug.Farm.RefillTimeScale`)·프롬프트 `Enabled = false`·`LastFarmAt = now`·카운터·`Farm.Result { Kind, ItemId, Code = "Ok" }`·장부가 바뀌었으면 `Farm.State`·`Farmed:Fire`(+ `LedgerChanged("Add")`).
- **재충전(Heartbeat 한 곳, `Refill.CheckInterval` 누적기)**: `FarmSite.dueIds` → 각 지점 `refill` → 프롬프트 `Enabled = (집이 Intact)`. 상태가 Empty 인 지점만 본다(빈 표면 즉시 반환).
- **9a 연동**: `DestructionService.PiecesRemoved(siteId, …)` → 그 지점 프롬프트 `Enabled = false`, `SiteRestored(siteId)` → `Enabled = (Phase == Ready)`. 지점 상태(`Phase`)는 부서짐과 무관하게 유지된다(복구되면 비운 상태도 그대로 이어진다). 판정은 항상 상호작용 시 `getSite` 가 정본이고 프롬프트는 표시용.
- **정리 책임(한 곳, 이중 정리 없음)**: 무기 = **4단계 `WeaponService` 가 `CharacterDied`·`FactionChanged(Switch|Left)`·`PlayerRemoving` 에서 이미 `clearAll`(Farmed 포함)로 지운다 — 이번 단계는 그 훅을 건드리지도 `clearFarmed` 를 다시 부르지도 않는다.** 장부(차량 권리·부품) = `FarmService` 가 같은 신호(`SpawnService.CharacterDied`·`FactionService.FactionChanged` `Switch`/`Left`·`Players.PlayerRemoving`)를 구독해 `FarmLedger.clear` + `Farm.State` 푸시 + `Cleared:Fire`. 소환 차량의 처리는 6a 규칙 그대로(전환·이탈은 `VehicleService` 가 디스폰, 사망은 차량이 남는다 — 권리만 사라진다). 포인트 해금품은 정리 대상이 아니다.
- **차량 권리 소멸**: `VehicleService.Destroyed(vehicle, attacker, ownerUserId)` → `vehicle:GetAttribute(Names.Attr.VehicleFarmed)` 가 숫자(세대)이면 `FarmLedger.consume(owner 장부, "Vehicle", Attr.VehicleId, 세대)`(세대가 다르거나 장부가 없으면 아무 일 없음) + `Farm.State`. `Resummon`·`Server` 디스폰은 권리를 지우지 않는다(차량을 거두었을 뿐 — 다시 꺼낼 수 있다).
- **Net**: `Init` 에서 `Net.onServerInvoke(Farm.GetState, handler)` — 민간인·살아 있음·접속이 아니면 nil, 맞으면 `{ Seq, Vehicles, Mods, CooldownEndsAt, CurrentVehicleId }`(`FarmLedger.snapshot` + `VehicleService.getSummonInfo`). `Seq` 는 서버 전역 단조 증가(`Farm.State` 푸시도 같은 카운터). 클라이언트 입력은 없다(인자 무시).

### 3.7 `VehicleService` 민간 소환 확장 — **추가만, 군·괴수 경로와 기존 시험 불변**(소유 = farm-server, 6a 파일)
1. **`summon(player, itemId)` 맨 앞 분기**: `FactionService.getFaction(player) == Names.Faction.Civilian` 이면 `return summonCivilian(player, itemId)`(지역 함수). 그 밖의 진영은 지금 코드 그대로.
2. **`summonCivilian`(한 동기 구간, 순서가 계약)**: ① `FarmSummon.check(Config.Vehicle, VehiclesData, { VehicleId = itemId, Faction, Alive, Ready, Unlocked = ShopService.isUnlocked(player, id), HasFarmRight = FarmService.hasVehicleRight(player, id), Now, LastSummonAt, LiveCount = liveCount(), ReplacedCount = #planResummon(…) })` 코드 ≠ Ok → `rejectSummon(코드)` ② 배치(서버 내부 모듈 `server/Farm/FarmPlacement` 를 `VehicleService` 가 `require` 한다 — `VehicleBody` 선례, 서비스 사이 `require` 가 아니다): `FarmSummon.candidates(Config.Farm.Summon, 루트 위치, 루트 `LookVector` 수평)` 순서대로 — 후보마다 `workspace:Raycast((x, 루트Y + RayStartHeight, z), (0, -RayLength, 0), RaycastParams{ Exclude = { Workspace/Vehicles 폴더, 소환자 캐릭터 }, IgnoreWater = false })` → `FarmSummon.evaluate`(Overlaps 0)로 지면 단계 판정 → 통과하면 `workspace:GetPartBoundsInBox(CFrame(x, groundY + Lift + Size.y/2, z) * Angles(0, rad(Yaw), 0), Size, OverlapParams{ Exclude = { 소환자 캐릭터 }, RespectCanCollide = true })` 의 `CanCollide` 파트 수 → `evaluate` 다시 → 첫 성공 후보. `Size` = `FarmSummon.probeBox(farm, Assets/Vehicles[id].Size)`. 모두 실패하면 `rejectSummon("NoSpace")` ③ `createVehicle(id, CFrame.new(x, groundY, z) * Angles(0, rad(Yaw), 0), { Owner = player, Lift = Summon.SpawnClearance, Farmed = (Source == "Farmed") and FarmService.getEpoch(player) or nil })`(`VehicleBody.create` 가 `Farmed` 옵션이 있으면 `Attr.VehicleFarmed` 와 `Tag.Farmed` 를 `Parent` 전에 단다) ④ 이전 소환 차량 디스폰(`"Resummon"`) ⑤ `LastSummonAt = now`·`counters.Summons += 1`(별도 새 카운터 키 없음 — `getCounters` 모양 불변)·`Summoned:Fire` ⑥ `(true, "Ok")`. 기본 차량·군 경로의 코드·`getSnapshot`(민간 = nil)·`getCounters`·`getVehicleInfo` 는 불변.
3. **`VehicleService.getSummonInfo(player: Player): { CooldownEndsAt: number, CurrentVehicleId: string? }?`**(새): 접속 중이 아니면 nil. `CooldownEndsAt` = `getSnapshot` 과 같은 식(쿨다운이 끝났으면 0). `CurrentVehicleId` = 소유 목록의 마지막 살아 있는 차량 ID. `FarmService` 의 `Farm.GetState` 가 쓴다.
4. 민간인은 군 차량·기지 패드를 소환할 수 없다(`FarmSummon.check` 가 `WrongFaction`), 군인은 군 소환 그대로(민간 차량은 `WrongFaction`).

### 3.8 클라이언트 — `Controllers/FarmController`(78)·`Ui/FarmToastView`·`Ui/FarmGarageView`
- **`FarmController`**: `Init` 에서 Attribute(`Faction`·`SpawnPhase`) 구독·입력·정리 연결(대기·서버 통신 금지). **`Net.onClientEvent` 는 서버가 리모트를 만들 때까지 기다리므로 `Start` 에서 별도 스레드로 연결**(`BaseController` 와 같다 — `profile_write_window` 가 `Init` 의 대기를 잡는다). `Farm.Result` → `FarmUiState.parseResult` 통과분만 토스트에 쌓는다(`Key` = 단조 증가 번호, `At` = `os.clock()`). `Farm.State` → `parseSnapshot`·`acceptSnapshot`(Seq 순서) 통과분만 채택해 창이 열려 있으면 다시 그린다.
- **차고 창**: 열기 버튼(`garageCompute.ButtonVisible`)·PC `G` 키(`Config.Farm.Client.OpenKey`; `gameProcessed` 아님 ∧ `GetFocusedTextBox() == nil` ∧ 버튼 보임)로 연다. 열릴 때와 `SnapshotPollSeconds` 마다 `Net.invokeServer(Names.Remote.FarmGetState)`(pcall, `acceptSnapshot` 통과분만). 줄의 '꺼내기' → `Net.invokeServer(Names.Remote.VehicleSummon, vehicleId)`(pcall, `(ok, code)` → `Result = { Code, At }`, 곧바로 스냅샷 다시 조회). 해금 표 = `DataController.getProfile().Unlocked`(프로필이 없으면 nil = 모두 미해금으로 계산, 서버가 최종 판정). 진영·단계 변경으로 열기 버튼이 사라지면 창을 닫고 폴링을 멈춘다. 폴링·토스트 갱신 Heartbeat 는 **창이 열려 있거나 토스트가 있는 동안만** 하나(누적기).
- **배치(겹침 허용 목록을 늘리지 않는다)**: 열기 버튼 = `VehicleUiState.openButtonRect(Config.Ui, screen)` **그대로**(군인 '차량 소환' 버튼과 같은 자리 — 민간인 전용·군인 전용이라 동시에 보이지 않고, 6a·6b·6c·7a HUD 의 `avoid` 에 이미 이 영역이 들어 있다). 토스트 = `BaseUiState.toastRects(Config.Ui.FarmToast, screen, 열기 버튼 영역, count, { Avoid = MapLoadingState.otherHudRects 에서 FactionPanel 제외 + 민간 전투 HUD 추정 영역 없음 })`. 새 겹침이 생기면 허용치를 늘리지 말고 배치를 고친다(`client_farm_layout_sim` 이 PC 1280x720·360x640·667x375·844x390 에서 열기 버튼↔`otherHudRects`·토스트↔`otherHudRects` 겹침 0 을 확인).
- `Ui/FarmToastView.new({ Parent, Config }) → View`: `ScreenGui "FarmToast"`(`ResetOnSpawn=false`, `DisplayOrder = Ui.FarmToast.DisplayOrder`, `UIScale = Config.Platform`). `View:Render(vm, rects)`·`View:Destroy()`. `Ui/FarmGarageView.new({ Parent, Config }) → View`: `ScreenGui "FarmGarage"`(+ 열기 버튼 전용 `ScreenGui`, `OpenButtonDisplayOrder`) 열기 버튼·막·창·차량 줄(이름·설명·출처·상태·꺼내기 버튼)·부품 줄·닫기. `View:Render(vm)`·`View:SetOpen(boolean)`·`View:SetLayout(screen, isTouch)`·`View:Destroy()`, 신호 `OpenPressed`·`ClosePressed`·`SummonPressed(vehicleId)`. 문구는 전부 `Config.Strings.Farm`.

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Farm`(새) | `Site{Kind MaxSites PromptKey PromptHoldSeconds PromptActivationDistance PromptRequiresLineOfSight MaxDistance MaxHeightGap}` `Refill{Seconds CheckInterval}` `Player{Cooldown NoticeInterval}` `Loot{Weights[상품 ID] MaxPerItem}` `Summon{Candidates[{Forward,Right}] RayStartHeight RayLength RootToFoot MaxStepUp MaxStepDown MinNormalY BoxClearance BoxLift BoxExtraHeight}` `Client{OpenKey SnapshotPollSeconds ResultClearSeconds ToastSeconds MaxVisible MaxIdLength WaitForChildTimeout}` | logic·server·client(읽음) |
| `Vehicle` | `Summon.SummonFactions.Civilian = true`(다른 키 불변) | server |
| `Ui.FarmGarage`·`Ui.FarmToast` | 표시 순서(47/43, 49)·창·줄·버튼 크기(≥ 44px)·글자·색 | client(자기 구역 값만 조정) |
| `Strings.Farm` | `Prompt Toast{Weapon Vehicle Mod Empty Rejected{FarmSite.Code…+Unknown}} Garage{… Results{FarmSummon.Code…+Error} OkMessage}` | client·server(프롬프트) |
| `Net.RateLimitOverrides` | `Farm.GetState 1/3`(소환은 기존 `Vehicle.Summon 1/3`) | server |
| `Debug.Farm` | `VerboseLog ForceItemId RefillTimeScale` | server |
관계(설계자의 `farm_config.spec` 이 검사): 획득 표 = 민간 상품 무기 4·차량 2·부품 5 전부·가중치 양의 정수 · `PromptActivationDistance ≤ MaxDistance` · 첫 후보 `Forward ≥ 민간 차량 몸체 최대 변/2` · `OpenKey` ≠ V/B/R/E·항모 선택 키 · `Farm.GetState` 호출 제한 ≥ 1/`SnapshotPollSeconds` · 거절 문구가 `FarmSite.Code`, 소환 결과 문구가 `FarmSummon.Code` 를 덮음 · `FarmToast` 가 `BaseToast` 와 같은 배치 키.

## 5. Names (추가됨)
`Attr.VehicleFarmed`(차량 Model, **number = 소유자 장부 세대**, 서버(VehicleService)만 쓴다. 파밍 권리로 소환한 차량에만; 해금 소환·기본 차량은 nil) · `Tag.FarmSite`(집 프록시 파트) · `Tag.Farmed`(기존 — 파밍 권리로 소환한 차량 Model 에 부여) · `Remote.FarmGetState`(`"Farm.GetState"`)·`FarmState`(`"Farm.State"`)·`FarmResult`(`"Farm.Result"`) · `FarmResult`(새 섹션: `Weapon Vehicle Mod Empty Rejected`). 기존 `Attr.OwnerUserId`(소환 차량)·`Attr.BuildingId`(집 프록시)·`WeaponSource.Farmed` 를 그대로 쓴다.

## 6. 리모트 프로토콜 (모두 `Net` 으로)
| 이름 | 종류·방향 | 인자 → 서버 검증 / 반환 |
|---|---|---|
| `Farm.GetState` | RemoteFunction C→S | 인자 없음(있어도 무시) → `Snapshot?` = `{ Seq: number, Vehicles: { [id]: number }, Mods: { [id]: number }, CooldownEndsAt: number, CurrentVehicleId: string? }`. 접속·민간인·살아 있음이 아니면 nil. 호출 제한 1/3 |
| `Farm.State` | RemoteEvent S→해당 본인 | 장부가 바뀔 때(획득·소모·정리) `Snapshot`(같은 모양, `Seq` 단조). 클라이언트는 `Seq` 순서·형식을 검증한다 |
| `Farm.Result` | RemoteEvent S→해당 본인 | `{ Kind, ItemId?, Code }`(토스트). 응답 없음. 거절은 `Player.NoticeInterval` 이상 간격으로만 보낸다. `WrongFaction`(민간인이 아닌 사람이 집 프롬프트를 누름)은 카운터만 올리고 보내지 않는다(군인 HUD 를 가리지 않게) |
| `Vehicle.Summon`(기존) | RemoteFunction C→S | 인자·호출 제한 6a 그대로. 민간인이면 §3.7 경로, 반환 `(ok, code)` 의 `code` = `FarmSummon.Code` 값 |
**파밍 지점 상호작용은 리모트가 아니라 `ProximityPrompt.Triggered`(서버 이벤트)다**(6a 탑승과 같은 방식). 서버가 진영·거리·지점 상태·쿨다운을 판정하고 클라이언트는 어떤 결과도 확정하지 않는다. 클라이언트 → 서버로 새로 보내는 것은 `Farm.GetState`(조회)와 기존 `Vehicle.Summon`(소환 요청)뿐이다.

## 7. 수명주기·Priority
서버 `FarmService` **86**(`DestructionService` 85 뒤 — `ctx.Services` 로 `FactionService`·`SpawnService`·`MapService`·`ShopService`·`WeaponService`·`VehicleService`·`DestructionService` 접근, 없는 서비스는 nil 검사). 클라이언트 `FarmController` **78**(`DebrisController` 77 뒤). `Init`: 시그널은 모듈 로드 시점, 리모트 핸들러·시그널 연결(`MapService.Ready`·`FactionChanged`·`CharacterDied`·`PlayerRemoving`·`VehicleService.Destroyed`·`DestructionService.PiecesRemoved/SiteRestored`)·Heartbeat 누적기 하나·플레이어 장부 생성, **대기 금지**; 지점 생성은 `MapService.Ready` 핸들러와 `Start`(이미 준비됨). `Init` 을 다시 불러도 연결이 겹치지 않는다(Janitor). `VehicleService` 는 `FarmService` 를 `ctx.Services.FarmService` 로 호출 시점에 꺼낸다(Init 순서에 의존하지 않는다).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 10b(건설·개조) | **`FarmService.getInventory/getModCount/consumeMod`**(파밍 부품 장부 — 포인트 해금한 부품은 `ShopService.isUnlocked` 로 영구, 파밍 부품은 개수 소모), `FarmService.LedgerChanged`, `Attr.VehicleFarmed`·`Tag.Farmed`(파밍 소환 차량), `VehicleService.getOwnedVehicles/setHealthScale/setSpeedScale/Despawned`(6a, 개조는 차량 인스턴스에 붙고 `Despawned` 에서 정리), `FarmSummon`(민간 소환 규칙), 군대는 건설·개조 불가(10b 서버 검증: `Faction == Civilian`) |
| 11(무전) | 영향 없음 |
| 12(모바일) | `Config.Ui.FarmGarage`·`FarmToast` 최종 배치(열기 버튼은 `VehicleUiState.openButtonRect` 와 같은 자리) — 허용치 0 유지 |
| 13(성능) | `FarmService.getCounters()`·`getSites()`, Heartbeat 누적기 1개(`Refill.CheckInterval`), 지점 프롬프트 ≤ `MaxSites`, `FarmPlacement` 후보당 Raycast 1 + 상자 질의 1(최대 `#Candidates` 회, 소환 1회당) |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름)
순수 스펙은 `tests/unit/farm/`, 시뮬레이션은 `ServiceWorld({ farm = true, … })`·`ClientWorld({ farm = true })`.
| 사양·결정 문장 | 스펙 · 테스트 이름(요지) |
|---|---|
| "맵의 집에서 파밍한다" / 집 하나당 1곳 | `farmsite.spec`: 플랜의 House 만·Id 순·`MaxSites` 상한 / `farmservice_site_sim`: 집마다 프롬프트 하나·`Tag.FarmSite`·새 파트 없음·맵 재생성 시 이전 지점 정리 |
| "파밍은 민간인만"·서버가 진영·거리·쿨다운 검증 | `farmsite.spec`: `check` 순서·경계(거리·높이·쿨다운 포함 여부) / `farmservice_site_sim`: 군인·괴수·죽은 사람·먼 거리·쿨다운 중 거절(지점 소모 없음) |
| "파밍 지점은 일정 시간 뒤 다시 채워진다(Config)" | `farmsite.spec`: `take`·`dueIds`(경계·시계 되감김) / `farmservice_site_sim`: 비면 프롬프트 꺼짐 → `Refill.Seconds` 뒤 켜짐·`RefillTimeScale` |
| 9a 로 부서진 집은 불가 | `farmservice_destruction_sim`: `PiecesRemoved` → 프롬프트 꺼짐·상호작용 `Damaged` 거절 / 복구 → 가능 |
| "무기, 민간 차량, 개조 부품은 … 얻는다" | `farmloot.spec`: 표 전체 11종·가중치·결정적 굴림·제외 규칙(해금·보유·상한) / `farmservice_loot_sim`: 무기 → 로드아웃 `Farmed`, 차량·부품 → 장부(`Farm.State`·`Farm.Result`) |
| "해금이 파밍을 승격" | `farmservice_loot_sim`: 해금한 상품은 굴림에서 빠짐 / 파밍 무기를 나중에 해금하면 정리 후에도 남음(4단계 규칙 재확인) |
| "파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다" | `farmledger.spec`: `clear`·세대 / `farmservice_cleanup_sim`: 사망·전환(Switch/Left)·이탈에 장부 정리·무기는 `WeaponService` 가 지움(이중 `clearFarmed` 없음) / `farmservice_vehicle_sim`: 파밍 차량 파괴 시 권리 1개 소멸·낡은 세대 무시·`Resummon` 은 유지 |
| "포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다" | `farmsummon.spec`: 해금 우선 `Source`·정리 대상 아님 / `vehicleservice_civilian_summon_sim`: 해금 차량은 사망·전환 뒤에도 소환 |
| "플레이어마다 가장 최근에 소환한 차량 1대만 남는다" | `vehicleservice_civilian_summon_sim`: 민간 차량 두 번째 소환 시 이전 차량 `Resummon` 디스폰·쿨다운·`LimitReached` |
| "군 차량에 민간인이…" / 소환 창구 | `vehicleservice_civilian_summon_sim`: 민간인의 군 차량·군인의 민간 차량 소환 `WrongFaction`·군 경로 불변(기존 `vehicleservice_summon_sim` 전부 통과) |
| 소환 위치(플레이어 앞 빈자리) | `farmsummon.spec`: 후보 순서·`yawDegrees`·`evaluate` 경계 / `vehicleservice_civilian_placement_sim`: 앞이 막히면 다음 후보·모두 막히면 `NoSpace`·물·급경사·계단 거절·소환자 본인 캐릭터 무시 |
| 서버 권한 | `farm_flow_sim`: 클라이언트가 보낸 어떤 값도 결과를 정하지 못함(소환은 `itemId` 만, `Farm.GetState` 인자 무시)·`profile_write_window` 통과(Init 대기 없음) |
| 클라이언트(PC·모바일) | `farmuistate.spec`: 스냅샷·결과 파싱 방어·토스트 페이드·차고 상태·`panelRect` / `client_farm_toast_sim`·`client_farm_garage_sim`: G 키·열기 버튼·소환 버튼·낡은 Seq 무시 / `client_farm_layout_sim`: 겹침 0 |
| 변이 시험 | `farm_logic_mutation`(검사 순서·경계·세대·제외 규칙 변이)·`farm_server_mutation`·`farm_client_mutation` — `tests/support/Mutate` 패턴(`vehicle_logic_mutation` 참고) |
기존 시험은 모두 그대로 통과해야 한다(`vehicle_config.spec` 한 줄만 설계자가 이미 갱신).

## 10. 결정·위험·미결
### 결정 (`docs/DECISIONS.md` D-247~D-257 에 기록됨 — 사양에 없어 정한 것은 사용자가 바꿀 수 있음)
파밍 지점 = 집 1곳당 1(D-247) · 획득 표·장부(D-248) · 잃는 규칙과 정리 책임(D-249) · 파밍 차량 권리 수명·세대(D-250) · 민간 소환 창구·해금 우선(D-251) · 배치 규칙(D-252) · 진영 토글·군 경로 불변(D-253) · 리모트·ProximityPrompt(D-254) · 클라이언트 배치·재사용(D-255) · 하지 않는 것·10b 인계(D-256) · 설계 기록(D-257).
### 위험
① `ProximityPrompt` 를 집 프록시에 붙이면 9a 가 프록시를 숨겨도(`Transparency`·`CanQuery` 끔) 프롬프트가 계속 보이는지, `MaxActivationDistance` 가 부모 파트 중심 기준인지는 공식 문서 본문에 명시가 없다 → Studio 확인 목록(안 되면 `Config.Farm.Site.PromptActivationDistance` 조정). ② `GetPartBoundsInBox` 가 `Terrain` 을 겹침으로 세는지 문서에 없다 → 점검 상자를 지면에서 `BoxLift` 띄우고 `RespectCanCollide = true`(안 되면 `BoxLift` 조정), 실제 거동은 Studio 확인. ③ 같은 `KeyboardKeyCode`(E)의 프롬프트가 겹칠 때(집 옆 차량 좌석) 엔진이 가까운 하나만 보이는지(`Exclusivity` 기본) — Studio 확인. ④ 파밍 지점 ≤ 300개의 프롬프트·`Triggered` 연결 부하(13단계 실측). ⑤ 사망한 민간인의 파밍 차량은 월드에 남는다(권리만 사라짐, 6a 규칙) — 사용자가 다르게 원하면 D-250 번복. ⑥ 새 API 이름(`Random:NextNumber`·`RaycastResult.Material`·`Enum.Material.Water`·`OverlapParams.RespectCanCollide`)은 `tools/check/apinames` 허용 목록 확인(`farm-server`가 필요한 것만 이유와 함께 추가). ⑦ 민간 소환 배치는 클라이언트 시선이 아니라 서버가 아는 루트 `LookVector` 를 쓴다(카메라 방향과 다를 수 있음).
### 미결(이번 단계에서 결정하지 않음)
파밍 지점 시각 표시(열린 문·소리)·지점별 희귀도·파밍 아이템 줍기/버리기·군인의 파밍·파밍 차량의 사망 시 즉시 디스폰 여부·장부 영속 저장·개조 부품 설치 UI(10b).

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **test-support**(먼저, farm-logic 과 병렬) | 이 문서 §3.6·§3.7·§9, `tests/support/{ServiceWorld,ClientWorld,VehicleWorld,DestructionWorld,CombatWorld}`(`opts.vehicle`·`opts.destruction` 패턴·헤더 사용법), `tests/unit/destruction/{destructionworld,serviceworld_destruction}.spec`(패턴), `Services/{MapService,VehicleService,WeaponService,DestructionService}`(가짜가 흉내 낼 계약) | `tests/support/FarmWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(`opts.farm` 최소 확장만), `tests/unit/farm/{farmworld,serviceworld_farm,clientworld_farm}.spec.luau` |
| **farm-logic**(test-support 와 병렬) | 이 문서 §3.1~3.5, 스텁 5개 머리말(정본), `Logic/{VehicleRules,Loadout,BaseUiState,VehicleUiState,MapLoadingState}`(선례), `Config/{Farm,Vehicle,Strings,Ui}`, `tests/support/Mutate`, `tests/unit/vehicle/{vehicle_logic_mutation,vehiclerules_summon,vehicleuistate}.spec`(패턴) | `src/shared/Logic/{FarmSite,FarmLoot,FarmLedger,FarmSummon,FarmUiState}.luau`, `tests/unit/farm/{farmsite,farmloot,farmledger,farmsummon,farmuistate,farm_logic_mutation}.spec.luau` |
| **farm-server**(test-support·farm-logic 뒤) | 이 문서 §3.6·§3.7·§6·§7, `Services/{VehicleService,WeaponService,ShopService,FactionService,MapService,DestructionService,SpawnService,BaseService}`(선례: 서비스 구조·Janitor·카운터·Heartbeat 누적기), `server/Vehicle/{VehicleBody,DefaultVehicles}`, `Logic/{Farm*,VehicleRules}`(**실제 구현**), `Config/{Farm,Vehicle,Debug,Net,Strings}`, `tests/support/*`, D-247~D-257 | `src/server/Services/FarmService.luau`(새), `src/server/Farm/{FarmSites,FarmPlacement}.luau`(새), `src/server/Services/VehicleService.luau`(**추가만**), `src/server/Vehicle/VehicleBody.luau`(**`Farmed` 옵션 추가만**), `tools/check/apinames_allow.txt`(필요한 이름만), `tests/unit/farm/{farmservice_site_sim,farmservice_loot_sim,farmservice_cleanup_sim,farmservice_destruction_sim,farmservice_vehicle_sim,vehicleservice_civilian_summon_sim,vehicleservice_civilian_placement_sim,farm_flow_sim,farm_server_mutation}.spec.luau` |
| **farm-client**(test-support·farm-logic 뒤, farm-server 와 병렬) | 이 문서 §3.8·§6, `Controllers/{BaseController,VehicleController,SpawnChoiceController,DataController}`·`Ui/{BaseToastView,VehicleSummonView,SpawnChoiceView}`(선례), `Logic/{Farm*,BaseUiState,VehicleUiState,MapLoadingState}`, `Config/{Farm,Ui,Strings,Platform}`, `tests/support/ClientWorld`, `tests/unit/{base,vehicle,carrier}/client_*_sim.spec`(패턴) | `src/client/Controllers/FarmController.luau`, `src/client/Ui/{FarmToastView,FarmGarageView}.luau`, `tests/unit/farm/{client_farm_toast_sim,client_farm_garage_sim,client_farm_layout_sim,farm_client_mutation}.spec.luau` |
`Names.luau`·`Config/*` 는 설계자 스캐폴딩(구현자는 자기 구역 값만 조정, 새 `Names` 항목이 필요하면 `Edit` 로 자기 항목만 추가). 통합 단계(오케스트레이터)가 `lune run scripts/check fix` 전체를 돌린다.

## 13. 결과 (통합 단계)
- 게이트 `lune run scripts/check fix` 모두 통과(stylua·selene·tests·requires·apinames·build). `tests/unit/farm` 스펙 23개 593 테스트 통과, 기존 변이 스펙(vehicle·air·ship server_mutation) 변경 없이 통과.
- 구현자 보고 반영: 서버 결정 D-258~D-263 과 12단계 인계 D-264 를 `docs/DECISIONS.md` 에 기록. `FarmWorld` 의 가짜 `getSite` 는 계획이 없으면 nil 을 돌려준다(이미 방어됨).
- 계약과 코드 대조 결과: 리모트 3종(`Farm.GetState`·`Farm.State`·`Farm.Result`)·Attr `VehicleFarmed`·Tag `Farmed`/`FarmSite`·`FarmService` 공개 API(`getInventory/getModCount/consumeMod`·`LedgerChanged`)·Priority(서버 86·클라이언트 78)가 일치한다.
- 알려진 열린 문제: 차고 열기 버튼이 터치 3개 화면에서 왼쪽 가운데 포인트·상점·클랜 버튼과 겹친다(6a 부터 있던 겹침, 12단계에서 해결, `client_farm_layout_sim` 허용 상한 0 으로).

## 14. 결과 (마무리 단계)
- **검증**: 게이트 `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 110초). 전체 테스트 9307개 통과·실패 0·스펙 369개(9b 이후 +601개·+23 스펙, `tests/unit/farm` 스펙 23개). 기존 군·괴수 소환·변이 시험은 변경 없이 통과. 리뷰에서 보류된 항목은 없다.
- **실제 구현된 공개 API**
  - `FarmService`(서버, Priority 86): `hasVehicleRight(player, vehicleId)`·`getEpoch(player)`·`getInventory(player)`(`{ Vehicles, Mods }` 개수 표)·`getModCount(player, modId)`·`consumeMod(player, modId) -> boolean`(10b 용), 시그널 `Farmed`·`LedgerChanged`·`Cleared`, 진단 `getSites()`·`getCounters()`, 시험용 `grantForTest`·`setRandom`·`forceRefill`.
  - `VehicleService`: `Vehicle.Summon` 맨 앞에서 진영이 민간인이면 `summonCivilian`(해금 우선·파밍 권리·`FarmPlacement.find` 배치·`NoSpace` 코드)으로 분기. 파밍 차량에는 `Attr.VehicleFarmed`(장부 세대)·`Tag.Farmed`. 군·괴수 경로·`getSnapshot`·`getCounters`·`getVehicleInfo` 불변.
  - 순수 로직(`src/shared/Logic`): `FarmSite`(검사 순서·`take`·`dueIds`)·`FarmLoot`(획득 표·결정적 굴림·제외 규칙)·`FarmLedger`(권리·부품·세대·`clear`)·`FarmSummon`(소환 검사·후보 위치·점검 상자)·`FarmUiState`(스냅샷 파싱·토스트·차고 상태·`panelRect`).
  - 리모트: `Farm.GetState`(RemoteFunction)·`Farm.State`(장부 변경 푸시, `Seq`)·`Farm.Result`(토스트 1건). 클라이언트 `FarmController`(78)·`FarmToastView`·`FarmGarageView`(PC `G`·열기 버튼은 군인 소환 버튼과 같은 자리).
  - 시험 지원: `tests/support/FarmWorld` + `ServiceWorld({ farm = true })`·`ClientWorld({ farm = true })`.
- **테스트 구성**: 순수 5종 + 변이(`farm_logic_mutation`), 서버 시뮬레이션 8종(지점·획득·정리·파괴·차량·민간 소환·배치·흐름)과 `farm_server_mutation`, 클라이언트 3종(토스트·차고·배치)과 `farm_client_mutation`, 시험 지원 3종.
- **알려진 한계**: ① 연결부는 가짜 Roblox 환경에서만 시험(프롬프트 표시·`GetPartBoundsInBox` 와 Terrain·소환 높이는 Studio 확인, §10 위험 ①~③) ② 차고 열기 버튼이 터치 3개 화면에서 왼쪽 가운데 버튼들과 겹침(D-264, 12단계) ③ 장부 영속 저장 없음(재접속하면 사라짐), 사망한 민간인의 파밍 차량은 월드에 남음(D-250) ④ 파밍 지점 시각 표시·소리·희귀도·줍기/버리기·군인 파밍 없음 ⑤ 개조 부품은 장부에 쌓이기만 함(10b) ⑥ 프롬프트·질의 부하는 13단계 실측.
- **10b 에 주는 인수인계**: 건설·개조 서버 검증은 `Faction == Civilian` 으로 한다(군대 불가). 파밍 부품은 `FarmService.getModCount/consumeMod`, 포인트 해금 부품은 `ShopService.isUnlocked`(영구). 개조는 차량 인스턴스에 붙이고 `VehicleService.Despawned` 에서 정리, 체력·속도는 `VehicleService.setHealthScale/setSpeedScale`, 반사판은 `Attr.DetectionScale`(1 미만), 무기 거치는 6b `VehicleWeaponService` 재사용(민간인이 얻을 수 있는 무기만). 경보 수신자는 `ClanService.getOnlineMembers`(같은 클랜의 온라인 멤버). 미결: 벽 건설물의 HP·괴수 파괴 여부와 9a 건물 파괴와의 관계(D-266). 결정 번호는 D-267 부터.
