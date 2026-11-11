# 12·13단계 설계 계약 — 모바일 터치 점검·품질 설정 + 성능 측정 도구

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-303~D-312**, 사양에 없어 정한 것은 사용자가 바꿀 수 있음), 직전 단계 `docs/stages/stage-11.md`.
구현자는 자기 소유 파일(§11)만 수정한다. 계약과 다르게 해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다. 새 Roblox API 는 공식 문서로 확인한다(이 문서의 API 는 설계자가 확인했다 — §10 근거).
**스캐폴딩(설계자가 이미 만듦)**: `Config/{Hud,Quality,Perf}.luau`(새, 값까지) · `Config/{Platform(Quality 표),Ui(Settings),Debug(Perf),Strings(Quality·Perf)}.luau` 추가분 · `Data/TouchActions.luau`(새, 표 채움) · `Logic/{HudAudit,HudLayout,TouchParity,QualityRules,QualityUiState,PerfReport,PerfBudget}.luau`(시그니처 스텁 `error("미구현")`). `Names` 추가 없음(리모트·Attribute·Tag·Folder 신규 없음).

## 1. 범위
### 사양 문장(원문)
- "12. 모바일 터치 조작 전체 점검과 모바일 품질 설정" / "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고"
- 공통 규칙: "PC와 모바일을 모두 지원한다. 모바일 터치 조작(이동, 조준·사격, 차량·항공기·함선 조종, 건설, 무전 송신 버튼)을 PC 조작과 함께 만든다. 모바일은 그래픽 품질과 표시 거리를 낮추는 설정을 Config로 둔다." / "모든 수치는 … Config" / "서버 권한" / "StreamingEnabled" / "3D 모델 디자인을 만들지 마라".
### 하는 것
(12-가) 4개 화면 × 9개 장면에서 모든 HUD 영역을 한 곳에 모아 겹침 0·버튼 44px 이상·화면 안을 검사하는 순수 모듈+스펙, 기존 `KNOWN_OVERLAP_*` 허용 표 전부 삭제(0), 겹침은 배치(`Config.Ui` 값·`*UiState` 배치 함수)로 해소(기능 불변) (12-나) PC 조작 ↔ 터치 요소 대응표(`Data/TouchActions`) 정적 스펙, 빠진 것만 최소 보완 (12-다) 품질 프리셋(Low/Medium/High)+`QualityController`+설정 UI (13-가) 서버 `PerfService`·클라이언트 `PerfController`·순수 `PerfReport`([PERF] 한 줄 로그, Debug 플래그로만 켜짐) (13-나) `lune run tools/perf/budget` → `docs/PERF_REPORT.md` (13-다) `tests/run.luau` `COST_HINTS` 실측 갱신.
### 하지 않는 것
새 게임플레이 기능·밸런스 변경(거치 무기 피해 배율은 PERF_REPORT 에 권고만)·품질 설정 영속 저장·3D 디자인·스펙 분할/대규모 리팩터·서버 권한 상태 변경·새 리모트.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Logic/HudAudit` | 순수 | 요소 목록 → 위반(화면 밖·겹침·버튼 크기·잘못된 영역·중복 ID) | hud-layout |
| `Logic/HudLayout` | 순수 | 장면별 모든 HUD 요소 영역 수집(각 `*UiState` 를 View 와 같은 순서로 호출, 모듈은 인자 주입) | hud-layout |
| `Logic/TouchParity` + `Data/TouchActions` | 순수 | PC 조작 ↔ 터치 대응 정적 점검 | hud-layout |
| 기존 `Logic/*UiState·*HudState·MapLoadingState` 배치 함수, `Config/Ui`, `Ui/*View`, 토스트 배치 컨트롤러 | 순수/Roblox | 겹침 해소(기능 불변) + `otherHudRects.SettingsButton` 추가 | hud-layout |
| `Logic/QualityRules`·`Logic/QualityUiState` | 순수 | 프리셋 검증·기본 레벨·바뀐 키·상한 배율 / 설정 UI 모델·패널 배치 | quality-client |
| `Controllers/QualityController`(Priority 12)·`Ui/QualitySettingsView` | Roblox(클라) | 프리셋 적용(Lighting·Terrain·로컬 배율)·설정 버튼·패널 | quality-client |
| `DebrisController`·`Ui/CombatFx`·`Ui/ProjectileFx`·`Controllers/ProjectileController` | Roblox(클라) | 프리셋 배율을 읽어 곱하는 최소 수정 | quality-client |
| `Logic/PerfReport`·`Logic/PerfBudget` | 순수 | 측정값→비율·순위·경고·한 줄 로그 / 정적 예산 계산·Markdown | perf |
| `Services/PerfService`(Priority 200)·`Controllers/PerfController`(Priority 200)·`Net.luau`(호출 카운터) | Roblox | 주기 측정·[PERF] 로그 | perf |
| `tools/perf/budget(.luau, lib/)`·`docs/PERF_REPORT.md`·`tests/run.luau`(COST_HINTS) | 도구/문서 | 정적 예산 보고·검사 속도 힌트 | perf |

## 3. 공개 API
### 3.1 `HudAudit` (타입·시그니처는 스텁 머리말이 정본)
`virtualScreen(raw, scale)`·`overlapArea(a,b)`·`check(elements, screen, opts) → { Violation }`·`describe(violations) → string`. 요소 `{ Id, Rect, Kind("Button"|"Panel"|"Label"|"Bar"|"Marker"|"Reserved"), Group, Parent? }`.
- 규칙: ① `Reserved` 외 요소가 화면 안(`0 ≤ x, x+w ≤ screen.w` …) ② 쌍마다 겹침 면적 ≤ `Hud.OverlapTolerance`(부모–자식, `ExemptKindPairs` 제외) ③ `Button` 은 `min(w,h) × Scale ≥ Hud.MinButtonPx` ④ 너비·높이가 유한 양수, ID 유일. 위반은 Code→A→B 순 정렬.
### 3.2 `HudLayout`
`collect(ctx, groups, screenSpec) → { Element }`·`modals(ctx, screenSpec)`·`scaleOf`·`virtualScreen`·`GROUPS` 표. **요소 ID = `"<묶음>.<이름>"`**:
| 묶음 | 요소(Kind) | 계산 원천 |
|---|---|---|
| Core | Points·ShopButton·ClanButton·SettingsButton(Button, Points 는 Label)·ChangeButton(Button)·Countdown(Label) | `MapLoadingState.otherHudRects`(**구현 결과 — D-306·D-313**: 왼쪽 아래 한 열 `ChangeButton → Points → ShopButton → ClanButton → SettingsButton`(`MapLoadingState.coreStack`, `Config.Ui.PointsHud.AnchorY = 1` 이면 아래 가장자리), `SettingsButton` 은 열의 마지막 칸(`Config.Ui.Settings` 크기, 클랜 버튼 바로 아래), 진영 변경 버튼은 위쪽 가운데에서 이 열의 첫 칸으로 이동, `Countdown` 은 위쪽 가운데 열기 버튼 줄 아래로 분리, 터치 무전 버튼 자리 `RadioSlot` 은 설정 버튼 오른쪽. 12단계 전에 있던 'Quality 묶음'은 Core 에 흡수되어 없다) |
| Combat | Ammo·SlotBar(Button)·ReloadBar(Bar)·Crosshair(Marker), 터치만 Fire·Reload·Switch(Button) | `CombatUiState.hudLayout/touchLayout` |
| MonsterHud | Attack(터치 Button)·CooldownBar(Bar)·Warning(Label) | `MonsterHudState.attackButtonRect/warningRect` + 쿨다운 막대 식 |
| FlightHud | Toggle·Up·Down(터치 Button)·Status(Label) | `FlightHudState.layout` |
| VehicleHud | Status(Label)·Exit(터치 Button) | `VehicleUiState.hudLayout` |
| VehicleWeaponHud | Ammo·Hint·LimitLabel(Label)·ReloadBar(Bar)·Crosshair(Marker), 터치 Fire·Reload | `VehicleWeaponHudState.layout` |
| AircraftHud / ShipHud | Up·Down·Switch(터치 Button)·Status·State·Hint / Switch(터치)·Hint | `AircraftHudState.layout` / `ShipHudState.layout` |
| MonsterSelectOpen·VehicleSummonOpen·SpawnChoiceOpen·FarmGarageOpen·BuildOpen | Open(Button) | 각 `openButtonRect/buttonRect` |
| BuildModeBar | Rotate·Place·Demolish·Cancel(Button) | `BuildUiState.modeBarRects` |
| Radio | Button | `RadioUiState.buttonRect`(빈자리 탐색 — 마지막에 놓임) |
| BaseToast·BuildToast·FarmToast | Row1..RowN(Label) | `BaseUiState.toastRects`(컨트롤러가 넘기는 `Avoid` 와 같게) |
| Reserved | Jump·Thumbstick·PlayerList·Chat·TopLeft·TopRight | `CombatUiState.reservedRects`·`HudLayout.reservedRects`(`Config.Hud.ReservedTouch/ReservedPc` 만). **구현 결과(D-314)**: 터치는 `Jump`·`TopLeft`·`TopRight` 만 검사하고 이동 스틱은 뺀다(DynamicThumbstick 은 터치한 곳에 나타나고 GUI 버튼이 먼저 입력을 받음 — 사용자 확인), PC 는 `PlayerList`·`Chat` |
- **일관성**: `collect` 가 View 와 어긋나면 검사가 틀린 자리를 본다. 그래서 `client_hud_consistency_sim.spec` 이 `ClientWorld` 로 대표 View(Combat 터치 버튼·VehicleHud Exit·AircraftHud·Radio 버튼·SettingsButton·토스트)의 실제 배치와 `collect` 결과를 비교한다.
- 안전 영역(D-305): `GROUPS[이름].SafeInset == true` 인 묶음(View 머리말에 `ScreenInsets=CoreUISafeInsets` 라 적힌 ScreenGui)은 `y += Hud.TopInsetPx[Touch|Pc] ÷ 배율` 로 보정해서 하나의 좌표계로 비교한다. 서로 다른 원점 때문에 생기는 진짜 겹침도 잡는다(해결은 배치 값 조정 또는 ScreenInsets 통일 — 구현자 판단, 기능 불변).
### 3.3 `TouchParity` + `Data/TouchActions`
`audit(actions, ctx) → { string }`(빈 배열 = 통과)·`waivers(actions)`·`collectConfigKeys(config)`·`missingKeys(actions, keys, ignore)`·`resolve(config, path)`. 표 형식은 `Data/TouchActions` 머리말. 새 PC 키를 Config 에 만들면 표에 없어 `missingKeys` 가 잡는다(역방향). `Touch.Kind = "None"` 은 목표 0(있으면 사유를 PROGRESS.md 에 보고). 터치에 빠진 조작이 나오면 **새 기능이 아니라 기존 동작을 부르는 버튼/제스처만** 보완한다.
### 3.4 품질 (`QualityRules`·`QualityUiState`·`QualityController`)
> Studio 점검 후 D-323에서 지형 장식을 프리셋과 스크립트에서 제거했다. 아래 지형 장식 항목은 당시 계약이며, 현재 기본값과 수동 설정은 README를 따른다.

- 프리셋은 `Config.Platform.Quality`(`Order`·`Default.{Mobile,Pc}`·`Presets.<레벨>.{ShadowsEnabled, TerrainDecoration, FogEnd, DebrisScale, EffectCapScale}`·`MinEffectCap`). **서버 권한 상태는 건드리지 않는다**(클라이언트 로컬 렌더 설정, 영속 저장 없음).
- `QualityController`: `{ Name = "QualityController", Priority = 12 }`(DataController 10 다음, 다른 컨트롤러 Init 전). 공개: `getLevel() → string`·`getPreset() → Preset`·`setLevel(level) → boolean`(유효하지 않으면 false)·`getEffectCap(base:number) → number`(= `QualityRules.scaledCap`)·`getDebrisScale() → number`·`Changed: Signal(level, preset)`.
  - Init: 모바일 판정(`TouchEnabled and not (KeyboardEnabled and MouseEnabled)`, 다른 View 와 같은 식)으로 `defaultLevel` 결정, `QualityRules.validate(Config.Platform.Quality)` 가 문제면 `Log.warn` 후 High 로. Start: 프리셋 적용 = `Lighting.GlobalShadows`·`Lighting.FogEnd`(0 이면 원래 값 유지 — 처음 읽은 값을 저장했다가 High 에서 복원)·`workspace.Terrain.Decoration` 를 **각각 pcall 로 감싸** 쓴다(실패 시 `Config.Quality.ApplyRetrySeconds`·`ApplyRetryAttempts` 만큼 재시도 후 `Log.warn` 한 번). 적용은 `QualityRules.changedKeys` 로 바뀐 키만.
  - 소비자: `DebrisController` 는 `ctx.Controllers.QualityController.getDebrisScale()`(없으면 구 `Platform.Mobile/Pc.DebrisScale` 대체) · `Ui/CombatFx` 의 `MaxLiveParts`·`Ui/ProjectileFx`/`ProjectileController` 의 `MaxLiveProjectiles`·`MaxLiveExplosions` 는 **사용 시점마다** `getEffectCap(기본값)` 으로 계산(레벨 변경이 바로 반영되게. 컨트롤러가 없거나 `isReady()` 가 false 면 기본값 그대로).
- `QualitySettingsView`: `ScreenGui "QualitySettingsButton"`(`ButtonDisplayOrder` 43, `ScreenInsets=CoreUISafeInsets`, 자리 = `otherHudRects.SettingsButton`) + `"QualitySettings"`(모달 `DisplayOrder` 52, 가운데 패널·막). 줄 = 프리셋 3개(탭하면 `setLevel`), 닫기 버튼, 막 탭하면 닫기. 모든 문구 `Config.Strings.Quality`. `ResetOnSpawn=false`. 캐릭터가 없어도(진영 선택 중) 버튼은 보이지만 진영 선택 패널(50) 아래다.
### 3.5 `PerfReport` (시그니처는 스텁 머리말이 정본)
`flatten`·`rates`·`summarize`·`rank`·`top`·`warnings`·`formatLine`. 측정값 표의 키 = `Config.Perf.Budgets` 키(예산 있는 항목) + 임의 참고 키.
### 3.6 `PerfBudget` + `tools/perf/budget` + `docs/PERF_REPORT.md`
`estimate(inputs) → Estimate`·`renderMarkdown(estimate) → string`. 도구는 `tests/support/MapKit`+`MapPlan.build`(`tools/map/preview` 와 같은 방식)로 계획을 만들고 Config 섹션을 모아 `docs/PERF_REPORT.md` 를 쓴다(`--out` 경로 인자, 게이트에는 넣지 않는다). 보고서 구성:
1. 요약(상위 병목 순위 표: 순위·병목·점수·근거·권고).
2. 정적 예산: 범주별 파트 표(맵·건물·조각·차량·건설물·기타: 예상·예산·근거) — 3a 예상 파트 수(`Plan.Stats.Buildings.EstimatedParts`, 전부 분할 가정 약 43만)와 `Destruction.Fracture.MaxLivePieces`(12000)·`MaxFracturedBuildings`(30)·기지 구조물 조각 수 추정·`MapBuild.Budget.MaxParts`·`Vehicle.Budget`·10b 건설물 상한.
3. 스크립트 부하: Heartbeat 누적기 목록(이름·간격·근거: Destruction 3개·Vehicle 2개·Radio·Build·Mod·Detection·Flight·Farm·Base·AntiAir 등 소스에서 찾는다), 리모트 호출 제한 합계(리모트별 `RateLimitOverrides` 또는 기본 20/초).
4. 권고(수치를 바꾸지 않는다): 예) 거치 무기 피해 배율·`MaxLivePieces`·모바일 파트 부담·Heartbeat 누적기 간격. 밸런스는 "권고만".
5. **Studio 실측 붙여넣기 표**(빈 칸): `[PERF]` 서버/클라 한 줄의 필드(§6)별 칸(측정 시각·장면·인원·값) — 사용자가 로그를 붙이고 Claude 가 `PerfReport.rank` 로 순위를 갱신한다.
같은 입력이면 같은 출력(날짜 없음). 수치는 Config 에서 읽고 문서에 직접 쓰지 않은 값은 만들지 않는다.

## 4. Config 섹션과 키
- `Hud`(`Screens`·`MinButtonPx`·`OverlapTolerance`·`ExemptKindPairs`·`TopInsetPx`·`ReservedTouch/Pc`·`Scenes`·`ModalRowCounts`) — 값은 스캐폴딩에 있다. hud-layout 이 값(예: `TopInsetPx` 확인 후)을 조정할 수 있다.
- `Platform.Quality`(위 §3.4)·`Quality`(`DisplayOrder` 52·`ButtonDisplayOrder` 43·패널·색·재시도)·`Ui.Settings`(`OpenButtonSize` 56×56·`OpenButtonGap`).
- `Perf`(`LogPrefix`·`Server.*`·`Client.*`·`Budgets`·`Levels`·`Sources`·`GaugeKeys`)·`Debug.Perf.{ServerLog, ClientLog}`(라이브 기본 false).
- 모든 수치는 "임시값". 새 키는 구현자가 같은 섹션에 같은 규칙으로 추가한다(`config.spec` 가 검사).

## 5. Names
추가 없음. `Names.Folder.{DebrisFx,ProjectileFx,CombatFx,BuildingPieces,PlayerBuilds,Vehicles,Map,MapBuildings}`·`Names.Tag.{BuildingPiece,Vehicle,PlayerBuild,MapBuilding}` 를 재사용한다.

## 6. 리모트 프로토콜
**새 리모트 없음.** 클라이언트→서버 요청이 없고 서버 상태를 바꾸는 것이 없다(품질·측정은 로컬). `Net.luau` 에 서버 호출 카운터만 더한다:
`Net.getCallCounts() → { [리모트이름]: { Calls: number, Limited: number, Invalid: number } }`(서버 전용, 호출 수·레이트 리밋으로 버려진 수·검증 실패로 버려진 수. 증가는 `onServerEvent`/`onServerInvoke` 안에서 표 필드 +1 뿐이라 부하 무시. 읽으면 복사본). 증가는 `Config.Debug.Perf.ServerLog` 와 무관하게 항상 하되 표 하나(해시 접근 1회)로만 한다.
### [PERF] 로그 형식(한 줄, `PerfReport.formatLine("[PERF]", scope, fields)`)
- 서버(`scope = "server"`): `t`(서버 시각 초)·`players`·`hbAvgMs`·`hbMaxMs`·`hbSlow`·`primitives`·`instances`·`memMb`·`partsMap`·`partsBuildings`·`partsPieces`·`partsVehicles`·`partsBuilds`·`partsOther`·`remotePerSec`, 이어서 `c.<서비스>.<키>=초당 증가량`(또는 GaugeKeys 는 값) 상위 `Server.TopCounters` 개.
- 클라이언트(`scope = "client"`): `t`·`quality`(현재 레벨)·`frameAvgMs`·`frameMaxMs`·`frameP95Ms`·`slow`·`primitives`·`instances`·`memMb`·`recvKbps`(`Stats.DataReceiveKbps`)·`debrisParts`(`Config.Perf.Client.DebrisFolders` 폴더 자식 수 합).
- 경고: 별도 `Log.warn` 줄(`PerfReport.warnings`), 예산 비율이 `Levels.Warn` 이상일 때만. 로그 태그 `Config.Perf.LogTag`.

## 7. 수명주기 / Priority
- `PerfService`(서버, **200**), `PerfController`(클라, **200**): `Config.Debug.Perf.*Log == false` 면 `Init`/`Start` 가 **연결을 하나도 만들지 않고** 끝난다(`Enabled = false`). 켜지면 Heartbeat 연결 **하나**(dt 를 고정 길이 배열에 기록, `Server.LogIntervalSeconds` 마다 한 번 집계).
- `PerfService.getReport() → Report`(Enabled 와 무관하게 호출 즉시 집계 가능: `{ Heartbeat = Samples, Stats, Parts, Remote, Counters(rates), Ranked }`)는 Studio 명령줄·스펙용 공개 API. 측정 자체의 부하: 파트 수는 정적 범주(맵·건물)를 맵 준비 때 한 번만 세고(`MapService.Ready` 연결 + 이미 준비됐으면 즉시, `MapService.getReport().Phases.Instances.Parts` 와 교차 확인), 동적 범주는 `CollectionService:GetTagged` 로 `PartCountIntervalSeconds` 마다(조각 = 태그 파트 수, 차량·건설물 = 모델의 BasePart 후손 수), 기타 = `max(0, Stats.PrimitivesCount − 합)`. `GetDescendants` 전체 순회 금지.
- 서비스 카운터 수집: `ctx.Services[이름][함수]()` 를 `pcall` 로 부른다(`Config.Perf.Sources`). 서비스 간 `require` 금지. 없는 서비스·함수는 건너뜀.
- Heartbeat 시간은 **자체 dt 측정**(`Stats.HeartbeatTimeMs` 는 deprecated). 메모리 `Stats:GetTotalMemoryUsageMb()`.
- `QualityController`(클라, **12**): §3.4. `QualitySettingsView` 는 `Start` 에서 만든다.

## 8. 최종 확인이 의존하는 계약
- 12·13 이 마지막 구현 단계다. 사용자 확인 목록에 들어갈 것: Studio 에서 `Lighting.GlobalShadows`·`FogEnd`·`Terrain.Decoration` 클라이언트 쓰기가 실제로 먹는지, `TopInsetPx`(ScreenInsets) 추정, 설정 버튼 배치 육안, 터치 버튼 44px 하한(D-314)과 왼쪽 아래 열 배치(D-313)의 실제 손가락 조작감·이동 스틱과의 겹침, 낮은 가로 화면(667x375)에서 설정 패널이 줄 높이를 줄여 안내 문구 없이 표시됨, 실제 [PERF] 로그 수집(`Config.Debug.Perf.ServerLog`·`ClientLog` 를 켜고 `[PERF]` 줄을 `docs/PERF_REPORT.md` 5절에 붙여넣기 — 도구를 다시 돌려도 5절은 보존됨, 갱신은 `lune run tools/perf/budget`). **열린 문제**: `Config.Perf` 의 `ClientFrameAvgMs`(20)·`Levels.Warn`(0.7) 조합이 PC 60fps 에서 경고를 낸다 — 값을 조정할지 사용자에게 묻는다. `PerfService.getReport()`·`PerfReport` 가 PERF_REPORT 갱신 절차의 기반이다.
- `HudLayout.GROUPS`·`Config.Hud.Scenes` 는 앞으로 새 HUD 가 생길 때 갱신해야 하는 단일 목록이다(`hud_scenes.spec` 이 `Config.Hud.Scenes` 의 모든 묶음 이름이 `GROUPS` 에 있는지, `TouchActions` 의 모든 터치 요소 ID 가 수집되는지 검사).

## 9. 테스트 계획 (사양 문장 → 스펙)
| 사양·결정 문장 | 스펙 |
|---|---|
| 12-가 "모든 장면×화면 겹침 0·버튼 44px·화면 안" | `tests/unit/hud/hud_scenes.spec`(9장면×4화면 전부, `HudAudit.describe` 로 실패 설명) · `hudaudit.spec`(겹침·경계·Parent·ExemptKindPairs·배율·정렬·NaN) |
| "KNOWN_OVERLAP 표 전부 삭제" | `hud_scenes.spec` 이 소스 전체에서 `KNOWN_` + `OVERLAP` 문자열이 없음을 정적으로 검사 + 기존 레이아웃 스펙 15개(`aircraft/aircrafthudstate`·`client_aircraft_hud_sim`·`carrier/client_spawnchoice_layout_sim`·`spawnchoiceuistate`·`detectflight/flighthudstate`·`client_flighthud_sim`·`projectile/client_vehicleweapon_hud_sim`·`vehicleweaponhudstate`·`ship/client_ship_hud_sim`·`shiphudstate`·`vehicle/client_vehicle_hud_sim`·`vehicleuistate`, `build/client_build_layout_sim`, `farm/client_farm_layout_sim`, `base/client_basetoast_layout_sim`)의 허용치를 0 으로 |
| 모달 패널 화면 안 | `hud_modals.spec` |
| View ↔ 수집기 일치 | `hud_consistency_sim.spec`(`ClientWorld`) |
| 같은 `DisplayOrder` HUD 는 겹치지 않는다(D-306) | `hud_scenes.spec` 안 쌍 검사(층이 같은 묶음끼리 겹침 0 을 이름으로 명시) |
| 12-나 "PC 키 ↔ 터치 요소" | `touchparity.spec`(순수: 정상·ConfigPath 누락·Marker 누락·Waiver·중복·역방향) · `touch_actions_static.spec`(실제 `TouchActions.List`+실제 소스 파일+`HudLayout` 요소 ID) |
| 12-다 "모바일 기본 Low, PC High" | `quality/qualityrules.spec`(`defaultLevel`·`validate`·`resolve`·`changedKeys`·`scaledCap` 경계) · `quality_config.spec`(Config.Platform.Quality 와 소비자 키 존재) |
| 설정 UI | `quality/qualityuistate.spec`(`compute`·`panelRect`·`rowRects`, 4화면 안) · `quality/client_quality_sim.spec`(ClientWorld: 모바일이면 Low 적용·`setLevel` 로 값 변경·pcall 실패 재시도·버튼이 `otherHudRects.SettingsButton`·소비자 상한 배율) |
| 13-가 "[PERF] 한 줄·Debug 로 켜짐·기본 꺼짐" | `perf/perfreport.spec` · `perf/perfservice_sim.spec`(ServiceWorld: 꺼짐이면 연결 0·켜짐이면 한 줄 로그·한 줄에 개행 없음·카운터 pcall) · `perf/perfcontroller_sim.spec` · `perf/net_counters.spec` |
| 13-나 "정적 예산" | `perf/perfbudget.spec`(작은 가짜 입력) · `perf/perf_config.spec`(예산 ≥ 기존 상한과 일관: `PartsPieces == MaxLivePieces`, `Levels.Over ≥ Warn`) · 도구 실행은 수동(`lune run tools/perf/budget`) |
| 13-다 | 스펙 없음(실측 갱신) |
모든 신규 스펙 상단에 사양/결정 문장을 주석으로 옮긴다. Roblox 연결부는 시뮬레이션 스펙(D-020), 렌더·실제 터치·엔진 쓰기 가능 여부는 사용자 확인.

## 10. 결정·위험·미결
결정은 `docs/DECISIONS.md` D-303~D-312. 근거 확인(공식 문서): `Stats.PrimitivesCount`·`InstanceCount`·`DataReceiveKbps`(읽기 전용 숫자), `Stats:GetTotalMemoryUsageMb()`, `Stats.HeartbeatTimeMs`(deprecated), `Workspace.StreamingTargetRadius`(PluginOrOpenCloud → 클라이언트 변경 불가), `Terrain.Decoration`·`Lighting.GlobalShadows/FogEnd`(Environment capability, 클라이언트 쓰기는 문서가 명시하지 않아 pcall+Studio 확인).
| 위험 | 대응 |
|---|---|
| ① 360x640 에서 Core 4칸+Combat 터치+무전 버튼이 한 장면에 안 들어갈 수 있다 | 배치 값·크기 조정·`SettingsButton` 가로 배치. 마지막 수단: 버튼 크기를 `MinButtonPx` 근처로 줄임(기능 불변). 그래도 불가하면 보고서 "요청 사항"(어떤 요소를 어느 장면에서 접을지 사용자 결정) |
| ② `TopInsetPx` 추정이 틀리면 검사가 맞지 않는다 | 사용자 Studio 확인 후 값만 바꾼다(Config) |
| ③ View 가 수집기와 어긋남 | 일관성 스펙 + 장면 추가 시 GROUPS 갱신 |
| ④ 클라이언트에서 Lighting·Terrain 쓰기가 안 먹을 수 있다 | pcall + 경고 1회, 나머지 키(Debris·EffectCap)는 항상 동작. 사용자 확인 |
| ⑤ `Net.luau` 카운터가 모든 서비스에 영향 | 표 +1 만, 기존 `net` 스펙·서비스 스펙 통과 확인 |
| ⑥ 구 `Platform` 키 미적용 | 주석으로 명시(D-308). 필요하면 후속에서 삭제 |
미결: 스트리밍 반경 클라이언트 조정(불가 — 서버 설정 권고만), 이름표 거리(대상 없음 — Placeholder 이름표는 서버 생성이라 권고만), 설정 영속 저장(없음).

## 11. 작업 패키지·소유 파일
| 패키지 | 소유(수정 가능) |
|---|---|
| **hud-layout** | `Logic/{HudAudit,HudLayout,TouchParity}`·`Data/TouchActions`·`Config/{Hud,Ui}`·기존 배치 순수 모듈(`CombatUiState`·`MonsterHudState`·`MonsterSelectState`·`FlightHudState`·`VehicleUiState`·`VehicleWeaponHudState`·`AircraftHudState`·`ShipHudState`·`BuildUiState`·`FarmUiState`·`ModUiState`·`SpawnChoiceUiState`·`BaseUiState`·`RadioUiState`·`MapLoadingState`의 **배치 함수**만)·`Ui/*View`(Quality 제외, 배치·ScreenInsets 만)·`BaseController`·`BuildController`·`FarmController`·`RadioController`(avoid·토스트·열기 버튼 배치 코드만)·`tests/unit/hud/*`·§9 의 기존 레이아웃 스펙 15개 |
| **quality-client** | `Config/{Platform,Quality}`·`Logic/{QualityRules,QualityUiState}`·`Controllers/QualityController`·`Ui/QualitySettingsView`·`DebrisController`·`Ui/{CombatFx,ProjectileFx}`·`Controllers/ProjectileController`(상한 배율만)·`tests/support/ClientWorld.luau`(Lighting·Terrain 가짜 확장만)·`tests/unit/quality/*` |
| **perf** | `Config/Perf`·`Logic/{PerfReport,PerfBudget}`·`Services/PerfService`·`Controllers/PerfController`·`Net.luau`(카운터만)·`tools/perf/**`·`docs/PERF_REPORT.md`·`tests/run.luau`(COST_HINTS)·`tests/unit/perf/*`·`tests/support/PerfWorld.luau`(새) |
`Config/{Strings,Debug}`·`Names` 는 설계자 완료(구현자는 문구/키가 더 필요하면 요청 사항). 서로의 파일은 읽기만. 의존 순서: hud-layout 이 `otherHudRects.SettingsButton` 을 **먼저** 넣는다(quality-client 뷰가 읽는다; 없으면 뷰는 `assert`). 서비스끼리 `require` 금지(`ctx.Services`).

## 12. 결과 (마무리 단계)
- **검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 130초, 첫 실행에 통과). 스텁(`error("미구현")`) 잔존 없음. 리뷰 보류 항목 없음.
- **테스트 수**: 테스트 11273개·스펙 446개(11단계 이후 +290개·+16 스펙, 전체 `lune run tests/run` 약 141초). `KNOWN_` + `OVERLAP` 허용 표는 소스 전체에서 사라졌다(정적 스펙이 검사).
- **공개 API 요약(구현된 그대로)**
  - 12-가 `Logic/HudAudit`(`virtualScreen`·`overlapArea`·`check`·`describe`: 화면 밖·겹침·버튼 44px·잘못된 영역·중복 ID 위반) · `Logic/HudLayout`(`contextFor`·`scaleOf`·`virtualScreen`·`topInset`·`collect(ctx, 묶음들, 화면)`·`modals`·`combatRects`·`monsterRects`·`buildBarRects`·`toastRows` 등: 각 `*UiState` 를 View 와 같은 순서로 불러 장면별 모든 HUD 영역 수집, 의존성은 인자 주입) · `Config.Hud`(화면 4종·장면 9종·`MinButtonPx` 44·예약 영역·`TopInsetPx`). 겹침은 검사 쪽 허용이 아니라 배치(`Config.Ui` 값·`MapLoadingState.coreStack`/`otherHudRects`·`CombatUiState`·`VehicleUiState`·`AircraftHudState`·`ShipHudState`·`FlightHudState`·`BuildUiState`·`SpawnChoiceUiState`·`BaseUiState`·`RadioUiState` 등)를 고쳐 0 으로 만들었다(D-304·D-313·D-314).
  - 12-나 `Data/TouchActions`(PC 키·마우스·프롬프트 조작 ↔ 터치 요소/Waiver 표) · `Logic/TouchParity`(`resolve`·`audit`·`waivers`·`collectConfigKeys`·`missingKeys`: 대응이 빠진 조작을 정적으로 찾는다).
  - 12-다 `Config.Platform.Quality`(Low/Medium/High 프리셋, 기본 모바일 Low·PC High; 그림자·지형 장식·안개 끝·잔해 배율·이펙트 상한 배율) · `Logic/QualityRules`(`validate`·`defaultLevel`·`isValidLevel`·`resolve`·`levels`·`changedKeys`·`scaledCap`) · `Logic/QualityUiState`(`compute`·`panelRect`·`rowRects`) · 클라이언트 `QualityController`(Priority 12: `getLevel`·`getPreset`·`setLevel`·`getEffectCap`·`getDebrisScale`·`isReady`·`getState`·`getView`; Lighting·Terrain 쓰기는 `pcall`, 실패 시 재시도 후 경고 1회) · `Ui/QualitySettingsView`(왼쪽 아래 설정 버튼 + 가운데 모달) · `DebrisController`·`CombatFx`·`ProjectileFx`·`ProjectileController` 가 프리셋 배율을 곱한다. 선택은 세션 한정(영속 저장 없음).
  - 13 `Config.Perf`·`Config.Debug.Perf.{ServerLog,ClientLog}`(라이브 기본 false) · `Logic/PerfReport`(`flatten`·`rates`·`summarize`·`rank`·`top`·`warnings`·`formatLine`) · `Logic/PerfBudget`(`estimate`·`renderMarkdown`) · 서버 `PerfService`(Priority 200: `getReport`·`isEnabled`)·클라이언트 `PerfController`(200: `getReport`·`isEnabled`): 꺼져 있으면 연결을 만들지 않고, 켜면 주기적으로 `[PERF]` 한 줄 로그(경고는 별도 줄). `Net.luau` 는 리모트 호출 카운터만 더했다. 도구 `lune run tools/perf/budget` 이 `docs/PERF_REPORT.md` 1~4절(정적 예산·순위·권고)을 다시 쓰고 5절(Studio 실측 붙여넣기)은 보존한다.
  - 시험 지원: `tests/support/PerfWorld`·`ClientWorld` 확장. 스펙: `hud/{hudaudit,hud_scenes,hud_modals,hud_consistency_sim,touchparity,touch_actions_static}`·`quality/{qualityrules,quality_config,qualityuistate,client_quality_sim}`·`perf/{perfreport,perfbudget,perf_config,perfservice_sim,perfcontroller_sim,net_counters}`. 기존 레이아웃 스펙 15개의 허용 표는 0 으로 바뀌었다. `tests/run.luau` 의 `COST_HINTS` 만 실측으로 고쳤다(D-311).
- **알려진 한계**
  1. 겹침 0·버튼 44px 는 **가상 화면 4종 × 장면 9종**(수식)으로 증명한 것이다. 실제 기기 `ScreenInsets`(노치·홈 바)·Roblox 기본 UI 크기가 추정(`Config.Hud.TopInsetPx`·`ReservedTouch`/`ReservedPc`)과 다르면 Studio 에서만 알 수 있다(D-305). 이동 스틱(`DynamicThumbstick`)은 터치한 곳에 나타나 검사에서 뺐다(D-314).
  2. 터치 버튼 짧은 변 하한을 100px 에서 44px(×배율)로 낮췄다(D-314) — 손가락으로 누르기 편한지는 사용자 확인이다. Core 고정 버튼은 왼쪽 아래 한 열로 모였다(D-313).
  3. `Lighting.GlobalShadows`·`FogEnd`·`Terrain.Decoration` 의 클라이언트 쓰기가 실제 엔진에서 먹는지(가짜 환경은 `pcall` 경로만 시험), 프리셋 체감(그림자·프레임)은 Studio/기기에서만 확인된다. 스트리밍 반경·이름표 거리는 클라이언트에서 못 바꿔 적용하지 않는다(D-308). 구 `Platform` 키(`GraphicsQualityLevel`·`ViewDistanceScale`·`NameplateMaxDistance`)는 적용되지 않는다.
  4. `docs/PERF_REPORT.md` 1~4절은 설정·맵 계획에서 계산한 **정적 상한**이다(측정값 아님). 현재 상위 병목은 '분할 건물 조각' 110%(13150/12000 — 기지 구조물 전부 분할 가정 1150 이 `MaxLivePieces` 에 세지 않기 때문), 이어서 차량 파트 69%·전체 파트 64%. 5절 실측 표는 비어 있다(사용자가 Studio 에서 `[PERF]` 로그를 붙인 뒤 Claude 가 `PerfReport.rank` 로 순위 갱신). 수치는 하나도 바꾸지 않았고 권고만 했다.
  5. 전체 게이트는 약 2분(테스트가 대부분). 스펙 분할·대규모 리팩터는 하지 않았다.
- **다음 단계에 주는 인수인계**: 12·13 이 마지막 구현 단계다(0~13 완료). 다음은 사용자 직접 확인 체크리스트(PROGRESS.md)이고, 선택 개선 = ① 거치 무기(`Explosion` 종류) 차량 상대 피해 배율 밸런스 ② 경보 알림 소리 에셋 ID(`Config.Build.Alarm.Sounds[종류].SoundId`) ③ 실제 건물 GLB 를 `lune run scripts/fracture run` 으로 처리 ④ 검사 속도 추가 개선(항공 client·map 스펙). 새 HUD 가 생기면 `HudLayout.GROUPS`·`Config.Hud.Scenes`·`TouchActions` 를 같이 갱신해야 `hud_scenes.spec`·`touch_actions_static.spec` 이 통과한다.
