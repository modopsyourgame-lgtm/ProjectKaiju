# 5b단계 설계 계약 — 감지 공유(빨간 Highlight)와 항공형 비행·착륙 [5단계 2/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-120~D-127**, 그리고 D-014·D-020·D-097·D-103~D-119), 이전 계약 `stage-5a.md`(§3.6~3.9·§8), `stage-4.md`(§8 `applyDamage`), `stage-3b.md`(§8), `stage-1.md`(§3.9 스폰).
구현자는 자기 소유 파일(§12)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/Detection.luau`(새 섹션) · `Config/Monster.luau` 의 `Flight`(값 채움) · `Config/{Strings(Flight),Ui(FlightHud),Net,Debug(Detection·Flight)}.luau` 추가 키 · `Names.luau` 추가분(Attr 4·Tag 1·Remote 2) · `Data/Habitats.luau`(주석만) · `Logic/{Detection,DetectionUiState,Flight,FlightHudState}.luau`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**, 안 쓰는 인자의 `_` 는 구현하며 뗀다) · `tools/check/apinames_allow.txt`(`RightVector`·`IsKeyDown`) · `tests/unit/detectflight/detectflight_config.spec.luau`(통과 중) · **5a 시험 한 줄 갱신**: `tests/unit/monster/monster_config.spec` 의 `Flight.Enabled == false` 단언을 "불리언이다"로 바꿨다(5b 가 켠다. 값 `true` 는 위 새 스펙이 검사). 값(`Config`)이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- "감지 공유: 어떤 괴수든 감지 범위 안에 인간이 들어오면 그 인간(차량에 타고 있으면 차량 전체)에 빨간 테두리(Highlight)가 생기고, 접속 중인 모든 괴수 화면에 보인다. 인간 화면에는 보이지 않는다. 어떤 괴수의 감지 범위에도 없게 되면 유지 시간(Config, 임시 3초) 뒤 사라진다. 벽 너머로도 보인다(Config 토글). 반사판 개조 차량은 감지 거리 배율이 적용된다. Roblox의 동시 Highlight 표시 한도(약 31개)를 넘으면 각 괴수 기준 가까운 순으로 우선 표시한다."
- "항공형: 속도 위주. 비행과 착륙(지상 이동)을 전환할 수 있다." / "반사판(차량 개조 — 10단계): 그 차량과 탑승자가 괴수 감지에 걸리는 거리를 줄임, 배율은 Config." / "PC 와 모바일 모두 지원."
### 하는 것
(1) 감지 공유 서버 계산·전송·클라이언트 Highlight (2) 항공형 비행·착륙(서버 권한 토글 + 클라이언트 비행 조종 + 서버 속도·고도 점검) (3) 비행 조작 UI(PC·모바일) (4) 훅: `Tag.Vehicle`(이름 예약)·`Attr.DetectionScale`(읽기만).
### 하지 않는 것
차량 자체(6) · 반사판 개조 자체(10 — 배율 속성 읽기만) · 건물 파괴(9) · 소리 · 비행 시각 연출·애니메이션(디자인 추측 금지) · 감지 위치 기반 대체 표시(스트리밍 한계는 알려진 한계) · 강제 착륙 안내 문구 · 괴수끼리의 감지 표시.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Config/{Detection,Monster(Flight),Strings,Ui,Net,Debug}`, `Names`, `Data/Habitats`, 스텁 4개, `detectflight_config.spec` | 순수/프로젝트 | 수치·이름·시그니처 | 설계자(완료) |
| `tests/support/DetectFlightWorld.luau`(새), `ServiceWorld`·`ClientWorld`(`opts.detectflight` 최소 확장) | 시험 지원 | 가짜 Highlight·제약·Attachment·좌석·차량·키보드·UserInputService, 가짜 서비스 확장 | test-support |
| `Logic/Detection` | 순수 | 범위·배율·유지 시간·대상 해석·변경 감지·수신자 거르기 | detect-flight-logic |
| `Logic/DetectionUiState` | 순수 | 진영 활성·낡은 Seq 버리기·페이로드 정규화·가까운 순 선택·표시 집합 계획·스타일 | detect-flight-logic |
| `Logic/Flight` | 순수 | 토글 판정·속도 한도·목표 속도·고도·서버 점검·지상 속도 | detect-flight-logic |
| `Logic/FlightHudState` | 순수 | HUD 표시 규칙·문자열·터치 버튼/알약 배치 | detect-flight-logic |
| `Services/DetectionService`(72) | Roblox(서버) | 감지 계산(Heartbeat 한 곳)·대상 해석·전송 | detect-flight-server |
| `Services/FlightService`(73) | Roblox(서버) | 비행 토글 검사·Attribute·속도/고도 점검·강제 착륙·정리 | detect-flight-server |
| `Services/MonsterService`(**한 줄 수정**) | Roblox(서버) | `writeStats` 의 `Humanoid.WalkSpeed` 에 지상 속도 배율(§3.7) | detect-flight-server |
| `Controllers/DetectionController`(66) | Roblox(클라) | 괴수일 때만 Highlight 생성·정리 | detect-flight-client |
| `Controllers/FlightController`(65) + `Ui/FlightHudView` | Roblox(클라) | 비행 입력·로컬 제약·HUD | detect-flight-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 오류 대신 코드/nil). 벡터는 순수 모듈에서 `{x,y,z}`, 연결부에서 `Vector3`. 시각은 `workspace:GetServerTimeNow()`.

### 3.1~3.4 순수 모듈 `Logic/{Detection,DetectionUiState,Flight,FlightHudState}`
**규칙은 스텁 머리말·주석이 계약이다**(검사 순서·코드 값·경계 포함 여부). 요점:
- **감지(`Detection`)**: `step(cfg, state, now, sources, subjects)` = ① 존재하지 않는 Key 즉시 삭제(죽음·퇴장·차량 파괴에 유지 시간 없음) ② 어떤 괴수의 3차원 거리 ≤ `Range × scale(Subject.Scale)`인 Subject 가 하나라도 있는 Key 는 `LastSeen = now`(같은 Key = 한 대상) ③ `now - LastSeen >= Linger` 면 삭제(경계에서 사라짐) ④ `Active` 사전순·`Version` 증가·`Added/Removed`. `scale` = 숫자·유한이면 `[ScaleMin, ScaleMax]` 로 자름, 아니면 1(`ScaleMax ≤ 1` 이라 감지를 더 쉽게 만드는 배율은 없다). `dueToSend` = (바뀜 ∧ 간격 `SendInterval`) ∨ (대상 있음 ∧ 간격 `ResendInterval`). `firstTagged(chain)` = 좌석의 조상 사슬에서 `Tag.Vehicle` 첫 칸. `recipients(entries, monsterFaction)` = 진영이 `Monster` 인 Id 만(인간·nil 절대 제외).
- **감지 표시(`DetectionUiState`)**: `enabled`(괴수 진영만) · `accept`(낡은 Seq 버림: 유한한 정수 ∧ `> lastSeq`) · `normalize`(외부 페이로드 방어, `Instance == nil` 대상 건너뜀) · `rank`(거리 제곱·Id 사전순·최대 N) · `plan`(Create/Destroy/Keep, Instance 가 바뀌면 교체) · `style`(DepthMode 이름 `AlwaysOnTop|Occluded`) · `limit`(= `min(MaxHighlights, HardLimit)`).
- **비행(`Flight`)**: `tryToggle` 코드 순서 `NoBody → WrongFaction → NotAlive → SpawnHeld → Disabled → NotFlyer → Locked → Cooldown → Ok`. `limits` = 수평 `min(WalkSpeed × SpeedMultiplier, MaxSpeed)`·수직 `VerticalSpeed`·합 `hypot`. `targetVelocity`(수평 길이 ≤ 1 정규화·고도 `MaxAltitude` 에서 상승 0). `checkStep`: 마지막 **정상** 위치 기준 **거리 예산**(토큰 버킷) — 예산 = `min(Budget + 한도 × (Now − LastGoodAt), 한도 × StallAllowanceSeconds)`, 거리 > 예산이면 위반, 정상이면 `Budget = 예산 − 거리`. 위반해도 기준(`LastGood`·`LastGoodAt`·`Budget`)을 갱신하지 않아 순간 이동이 사라지지 않는다. 서버가 본 위치가 멈췄다가(클라이언트 패킷 지연) 몰려도 `StallAllowanceSeconds`(2초) 이하로 멈췄다면 정지 중 모인 예산으로 받아 주고(최고 속도 직진 기본 설정에서 정지 2초까지 확인), 그보다 오래 멈췄다 몰리면 위반이 이어져 강제 착륙될 수 있다(알려진 한계, `flight.spec` 가 경계 고정). 같은 상한이 오래 얌전히 날다가 한 번에 순간 이동할 수 있는 최대 거리(한도 × `StallAllowanceSeconds`, 약 300 studs)이기도 하다. 위반 연속 `ViolationTicks` → `Speed`, 고도 > `MaxAltitude + AltitudeMargin` 즉시 `Altitude`, 위치 비유한 `Invalid`. `groundWalkSpeed` = 비행 가능 서식지만 `× GroundSpeedMultiplier`. `shouldBeFlying`(클라이언트: `true` 불리언 ∧ 생존 ∧ 몸).
- **HUD(`FlightHudState`)**: `compute`(Visible = 괴수 ∧ 생존 ∧ 몸 ∧ `CanFly` ∧ `Enabled`; 터치 버튼은 `IsTouch`, 상승·하강은 비행 중에만, 상태 알약은 비행 중 PC·모바일 모두, PC 안내는 `Visible ∧ not IsTouch`) · `layout`(터치 버튼 3개 + 상태 알약, 점프·이동 스틱 영역과는 절대 겹치지 않음, 다른 HUD 와는 최소 겹침).

### 3.5 `DetectionService` (서버, Priority 72)
```lua
DetectionService.Changed: Signal                                  -- :Connect(function(targets: { Target }) end)  감지 집합이 바뀔 때(전송과 무관). Target = { Id: string, Instance: Instance, IsVehicle: boolean }
DetectionService.getDetected(): { Target }                        -- 지금 감지 집합(복사본, Id 사전순)
DetectionService.isDetected(instance: Instance?): boolean         -- 그 Model(차량 또는 캐릭터)이 지금 감지 집합에 있는가(8단계 방공 등이 참고할 수 있다)
DetectionService.getCounters(): { Ticks: number, Sends: number, Resends: number, LastSources: number, LastSubjects: number, LastActive: number }
```
- `getCounters` 의미: `Sends` = 집합이 바뀌었거나 새 괴수에게 즉시 보낸 전송 수, `Resends` = 변경 없이 `ResendInterval` 로 다시 보낸 수. `LastSources`/`LastSubjects`/`LastActive` = 마지막 틱의 괴수 수·인간 Subject 수·감지 대상 수.
- **상태**: `state: Detection.State`(서비스 전역 하나), `targets: { [Id]: { Instance, IsVehicle } }`(Active 키 기준 최신 인스턴스), `seq: number`, `keys`(약한 키 `Instance → Id`: 차량 `"V<n>"`·더미 `"D<n>"` 증가 번호, 캐릭터 `"P" .. UserId`).
- **Heartbeat 한 곳**, `Config.Detection.TickInterval` 누적기. 한 틱(동기 구간, 순서가 계약):
  1. `Players:GetPlayers()` 한 번. 진영 = `FactionService.getFaction(player)`.
  2. **Sources**: 진영이 `Monster` 이고 `MonsterService.getMonsterId(player) ~= nil`(살아 있는 몸)인 플레이어의 캐릭터 루트(`HumanoidRootPart`, 없으면 `PrimaryPart`) 위치 + `character:GetAttribute(Names.Attr.DetectionRange)` 원본.
  3. **Subjects**: `RelationService.isEnemyFaction(Names.Faction.Monster, 진영)` 가 true 인 플레이어(Military·Civilian)의 캐릭터 중 Humanoid `Health > 0` 이고 루트가 있는 것. 대상 해석: `humanoid.SeatPart ~= nil` 이면 그 파트의 조상 Model 사슬(가까운 것부터, `workspace` 직전까지)을 `{ Id = model, Tagged = CollectionService:HasTag(model, Names.Tag.Vehicle) }` 로 만들어 `Detection.firstTagged` → 차량 Model 이 있으면 Key = 차량 Key·`IsVehicle = true`·Scale = **차량** Model 의 `Attr.DetectionScale`, 없으면(좌석이 차량이 아니거나 `SeatPart == nil`) Key = `"P"..UserId`·Instance = 캐릭터·Scale = **캐릭터**의 `Attr.DetectionScale`. 같은 차량의 여러 탑승자는 같은 Key 의 Subject 여러 개. `Debug.Detection.IncludeDummies` 면 `CollectionService:GetTagged(Names.Tag.CombatDummy)` Model 도 Subject(Humanoid `Health > 0`, 루트 = `HumanoidRootPart` 또는 `PrimaryPart`, Scale 1).
  4. `Detection.step(Config.Detection, state, now, sources, subjects)` → 상태 갱신, `targets` 를 Subject 의 최신 Instance 로 갱신·Active 가 아닌 키 삭제, `Changed` 이면 시그널 발화.
  5. 전송: `Detection.dueToSend` 이면 수신자 = 진영을 **다시 읽어** 만든 `entries` → `Detection.recipients(entries, "Monster")`. 수신자가 0 명이면 보내지 않고 `markSent` 도 하지 않는다. 있으면 페이로드 `{ Seq = 다음 번호, Targets = Active 순서의 { Id, Instance, IsVehicle } }` 를 `Net.fireClients(Names.Remote.DetectionState, 수신자들, payload)` → `markSent`.
- **새 괴수에게 즉시 한 번**: `FactionService.FactionChanged(→ Monster)` 와 `SpawnService.CharacterSpawned(faction == Monster)` 때 그 플레이어에게만(진영 재확인 후) 현재 전체를 같은 형식으로 보낸다(Seq 는 전역 증가). `Init` 에서 `Net.event(Names.Remote.DetectionState)` 를 미리 만든다(클라이언트가 `WaitForChild`). 서비스는 `ctx.Services`(`FactionService`·`RelationService` 필수, `MonsterService`·`SpawnService` 는 nil 검사)로 쓴다. 연결은 Janitor, `Init` 를 다시 불러도 겹치지 않는다. 인간에게는 어떤 경로로도 보내지 않는다(수신자 두 번 거르기 + 개별 전송도 진영 재확인).

### 3.6 `FlightService` (서버, Priority 73)
```lua
FlightService.FlightChanged: Signal                               -- :Connect(function(player: Player, flying: boolean, reason: string) end)   reason = "Toggle" | "Speed" | "Altitude" | "Invalid" | "Died" | "Respawn" | "Faction" | "Left" | "Server"
FlightService.isFlying(player: Player): boolean
FlightService.forceLand(player: Player, reason: string?): boolean -- 서버 코드용(비행 중이었으면 true). 위치 되돌림·이륙 잠금 없음, reason 기본 "Server"
FlightService.getCounters(): { Toggles: number, Checks: number, Rejected: { [string]: number }, Forced: { [string]: number } }   -- Rejected 키 = Flight.Code(Ok 제외), Forced 키 = Flight.Reason
```
- **상태**(플레이어마다): `{ Flight: Flight.State, Check: Flight.Check?, BaseY: number?, Janitor }`. `PlayerAdded`(및 `Init` 때 이미 접속한 사람)에서 만들고 `PlayerRemoving` 에서 지운다.
- **`Monster.ToggleFlight` 수신**(`Net.onServerEvent`, validate = 인자 없음 `select("#", ...) == 0`; 한 동기 구간): ① 접속 중·record·`player.Character`(없으면 `NoBody`) ② `ToggleInput`: `HasBody = MonsterService.getMonsterId(player) ~= nil`, `Faction`, `Alive = SpawnService.getPhase(player) == "Alive"(서비스 없으면 생략) ∧ Humanoid.Health > 0`, `SpawnHeld = SpawnService.isSpawnHeld() == true`, `CanFly = Data/Habitats.Info[character:GetAttribute(MonsterHabitat)].CanFly == true`, `Now` ③ `Flight.tryToggle(Config.Monster.Flight, record.Flight, input)` — 거절이면 `Rejected[코드] += 1` 후 조용히 무시(응답 없음, 클라이언트 값은 없다) ④ **이륙**: `stats = MonsterService.getStats(player)`(nil 이면 거절 `NoBody`) → `Flight.limits(cfg, stats.WalkSpeed).Horizontal` 을 `Attr.MonsterFlightSpeed`, 고도 기준 높이를 `Attr.MonsterFlightBaseY`(= `MapService.isReady() ∧ getPlan() ~= nil` 이면 `plan.GroundY`, 아니면 이륙 순간 루트 Y)에 쓰고 **그 다음** `Attr.MonsterFlying = true`(클라이언트가 세 값을 함께 본다), `Check = Flight.newCheck(루트 위치, now)`; **착륙**: `Attr.MonsterFlying = false`, `Check = nil` ⑤ `FlightChanged` 발화(reason `"Toggle"`), `Toggles += 1`.
- **Heartbeat 한 곳**, `CheckInterval` 누적기, 비행 중인 사람만: 몸이 사라졌거나 죽었으면 정리(`"Died"`). 그 밖에는 `Flight.checkStep(cfg, Check, { Position = 루트 위치, Now, WalkSpeed = stats.WalkSpeed, BaseY })`. `ForceLand` 이면: `record.Flight = Flight.forceLand(cfg, …)`, `Attr.MonsterFlying = false`, 루트 `CFrame = CFrame.new(ReturnTo) * 루트.CFrame.Rotation`(회전 유지)·`AssemblyLinearVelocity = Vector3.zero`, `Forced[reason] += 1`, `Log.warn("Flight", …플레이어·reason·속도·고도…)`, `FlightChanged`(reason = Verdict.Reason). `Debug.Flight.VerboseLog` 면 정상 점검도 Debug 로그.
- **정리(`Attr.MonsterFlying` 을 `false` 로, `Check`·상태 초기화)**: `SpawnService.CharacterDied`(`"Died"`), `SpawnService.CharacterSpawned`(새 캐릭터: 상태 새로, `"Respawn"` — 이전에 비행 중이었을 때만 발화), `FactionService.FactionChanged`(`"Faction"`), `PlayerRemoving`(`"Left"`). 새 캐릭터는 `MonsterFlying` Attribute 자체가 없으므로(nil = false) 별도 쓰기는 필요 없다.
- 이륙 후 `MonsterService.applyStats`(업그레이드·환경 전환)가 `Humanoid.WalkSpeed` 를 다시 써도 비행에는 영향이 없다(비행 속도는 `MonsterFlightSpeed`).

### 3.7 `MonsterService` 수정(한 곳만)
`writeStats` 의 `Humanoid.WalkSpeed` 대입을 `Flight.groundWalkSpeed(Config.Monster.Flight, HabitatsData.Info[body.Habitat].CanFly == true, stats.WalkSpeed)` 로 바꾼다(`Logic/Flight` 를 모듈 맨 위에서 `require`). `Config.Monster.Flight.GroundSpeedMultiplier = 1` 이므로 5a 시험은 그대로 통과해야 한다. **그 밖의 동작·시그니처 불변**(`Stats.WalkSpeed` 는 지상 배율이 곱해지지 않은 능력치 그대로).

### 3.8 클라이언트
- **`Controllers/DetectionController`**(Priority 66): 인간이 아닌 **괴수 진영일 때만** 동작한다. `Init` 에서 Player Attribute `Faction` 변경을 구독, **`Net.onClientEvent(Names.Remote.DetectionState)` 는 `Start` 맨 앞**(Init 금지 — `profile_write_window.spec` 이 잡는다). 수신: `typeof(Instance)` 가 아닌 값은 `nil` 처리 → `DetectionUiState.normalize` → `accept(lastSeq, Seq)` 통과분만 `targets = { [Id] = Instance }` 로 교체하고 즉시 한 번 갱신. 진영이 괴수가 아니게 되면 `targets`·`lastSeq` 를 비우고 **모든 Highlight 를 즉시 파괴**(진영 전환·사망 후 인간으로 부활 등). **갱신**(`ClientRefreshInterval` 누적, Heartbeat 는 "괴수 ∧ 대상 있음 ∧ 켜짐"일 때만 하나 연결): 기준점 = 내 캐릭터 루트(없으면 `workspace.CurrentCamera.CFrame.Position`), 후보 = `targets` 중 `instance:IsDescendantOf(workspace)` 인 것의 `instance:GetPivot().Position`(스트리밍에서 빠졌거나 파괴된 것은 제외) → `DetectionUiState.rank(origin, 후보, DetectionUiState.limit(Config.Detection))` → `plan(shown, 선택)` → Destroy 의 Highlight 파괴 / Create 의 Highlight 생성: `Instance.new("Highlight")` 속성을 다 정한 뒤 `Parent`(클라이언트 로컬 폴더 `Workspace/DetectionHighlights`, 처음 필요할 때 만들고 복제되지 않는다) — `Name = "DetectionHighlight"`, `Adornee = Instance`, `FillColor/OutlineColor = Color3.fromRGB(...)`, `FillTransparency/OutlineTransparency`, `DepthMode = Enum.HighlightDepthMode[style.DepthMode]`, `Enabled = true`. 존재하는 Highlight 수가 `limit` 를 넘는 순간이 없어야 한다(삭제 먼저). 외부에 공개하는 함수 없음(시험용 `getState` 만).
- **`Ui/FlightHudView.new({ Parent, Config }) → View`**: `ScreenGui "FlightHud"`(`ResetOnSpawn=false`, `DisplayOrder = Ui.FlightHud.DisplayOrder`, `UIScale = Config.Platform`) 안에 화면 크기 틀(입력을 막지 않음)·터치 버튼 3개(전환·상승·하강, `Active=true`)·상태/안내 알약(`TextLabel`). `View:Render(vm)`(`FlightHudState.compute` 결과)·`View:SetLayout(screen, isTouch, avoid)`(실제 화면 크기, View 가 배율로 나눈다)·`View:Destroy()`, 신호 `TogglePressed`·`AscendPressed/AscendReleased`·`DescendPressed/DescendReleased`(`Util/Signal`). 버튼 ≥ 100px. 배치는 `FlightHudState.layout`, `avoid` = 5a 공격 버튼(`MonsterHudState.attackButtonRect(Ui.MonsterHud, screen, JumpReserve, otherHudRects)`)·쿨다운 막대·`MapLoadingState.otherHudRects`(FactionPanel 제외)·`MonsterSelectState.openButtonRect`·경고 알약(`MonsterHudState.warningRect`)을 View 가 모아 넘긴다(5a `MonsterHudView` 가 같은 값을 만드는 방식 참고, 5a 파일은 수정하지 않는다).
- **`Controllers/FlightController`**(Priority 65): `Init` 에서 View·입력·Attribute 구독 연결(대기 금지, `PlayerGui` 가 아직 없으면 `Start` 가 기다려 만든다). 갱신은 변경이 있을 때만(`task.defer` 로 같은 프레임 합치기), **Heartbeat 는 비행 제약이 있는 동안만 하나**. ① **토글 입력**: PC `Enum.KeyCode[Keys.Toggle]`(`InputBegan`, `gameProcessed` 아님 ∧ `GetFocusedTextBox() == nil` ∧ `compute.Visible`)·터치 `TogglePressed` → `compute.ToggleEnabled` 이면 `Net.fireServer(Names.Remote.MonsterToggleFlight)` + `lastToggleAt = now`(서버가 다시 검증). ② **비행 제약 수명**(`applyFlight`, 멱등): `Flight.shouldBeFlying(내 캐릭터 Attr.MonsterFlying, 생존, 몸)` ∧ `Attr.MonsterFlightSpeed` 가 유한한 양수이면 로컬로 `Attachment`(이름 `FlightAttachment`)·`LinearVelocity`(`Attachment0`, `RelativeTo = Enum.ActuatorRelativeTo.World`, `VelocityConstraintMode = Enum.VelocityConstraintMode.Vector`, `ForceLimitMode = Enum.ForceLimitMode.Magnitude`, `MaxForce = Client.VelocityMaxForce`, `VectorVelocity = Vector3.zero`)·`AlignOrientation`(`Mode = Enum.OrientationAlignmentMode.OneAttachment`, `Attachment0`, `RigidityEnabled = false`, `MaxTorque`, `Responsiveness`)를 루트에 붙이고 `Humanoid.PlatformStand = true`·`AutoRotate = false`(원래 값을 저장), 아니면 전부 파괴하고 원래 값으로 복원. 사망(`Humanoid.Died`·`Health <= 0`)·진영/스폰 단계 변경·캐릭터 교체·`MonsterFlying` 변경·`Destroy` 에서 호출한다. ③ **매 프레임**: `Flight.targetVelocity(cfg, { MoveX/MoveZ = humanoid.MoveDirection, Up = (Ascend 입력 ? 1 : 0) − (Descend 입력 ? 1 : 0), Speed = Attr.MonsterFlightSpeed, Altitude = Flight.altitude(루트 Y, Attr.MonsterFlightBaseY) })` → `VectorVelocity`. Ascend/Descend 입력 = PC `UserInputService:IsKeyDown(Enum.KeyCode[Keys.Ascend/Descend])`(텍스트 입력 중이면 무시) 또는 터치 버튼 누름 상태. 방향 = `Flight.flatDirection(카메라 LookVector.X/Z, Client.MinFlatLength)`(nil 이면 이전 방향 유지)로 `AlignOrientation.CFrame = CFrame.lookAt(Vector3.zero, Vector3.new(x, 0, z))`. HUD 고도는 `Client.AltitudeRefreshSeconds` 마다 갱신. 로컬 전환 쿨다운(HUD `ToggleEnabled`·버튼 재활성 `task.delay`) = `ToggleCooldown + Client.ToggleCooldownMargin`(임시값 0.15초): 서버는 요청을 "받은" 시각 간격으로 쿨다운을 재므로 같은 값이면 네트워크 지터로 경계 근처의 정상 입력이 서버에서 조용히 거절될 수 있다(응답이 없어 클라이언트가 모른다). ④ HUD: `FlightHudState.compute` → `View:Render`(입력: 진영·스폰 단계·`MonsterId` 유무·`Data/Habitats.Info[Attr.MonsterHabitat].CanFly`·`Config.Monster.Flight`·터치 판정(5a `isMobile` 과 같은 식)). 하는 일의 밖: 허가·속도·고도 판정(서버).

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Detection`(새) | `TickInterval SendInterval ResendInterval Linger SeeThroughWalls ScaleMin ScaleMax HardLimit(고정 31) MaxHighlights ClientRefreshInterval Highlight{FillColor OutlineColor FillTransparency OutlineTransparency}` | logic·server·client(읽음) |
| `Monster.Flight` | `Enabled SpeedMultiplier VerticalSpeed MaxSpeed MaxAltitude AltitudeMargin ToggleCooldown GroundSpeedMultiplier CheckInterval SpeedTolerance ViolationTicks StallAllowanceSeconds ForcedLockSeconds Keys{Toggle Ascend Descend} Client{VelocityMaxForce AlignMaxTorque AlignResponsiveness MinFlatLength AltitudeRefreshSeconds ToggleCooldownMargin}` | logic·server·client(읽음) |
| `Ui.FlightHud` | `DisplayOrder ToggleButtonSize UpDownButtonSize TouchMargin TouchGap StatusSize StatusOffsetY 글자 크기·색·투명도·CornerRadius WaitForChildTimeout` | client(자기 구역 값만 조정) |
| `Strings.Flight` | `ToggleTakeoff ToggleLand Ascend Descend Status StatusNoAltitude HintPc KeyNames` | client |
| `Net.RateLimitOverrides["Monster.ToggleFlight"]` | `PerSecond 3, Burst 4`(≥ 1/쿨다운 × 1.2) | server |
| `Debug.Detection`·`Debug.Flight` | `VerboseLog IncludeDummies` / `VerboseLog` | server |
관계(설계자의 `detectflight_config.spec` 가 검사): `MaxHighlights ≤ HardLimit(31)`, `0 < ScaleMin ≤ ScaleMax ≤ 1`, `SendInterval ≥ TickInterval`, `ResendInterval ≥ SendInterval`, 항공형 6종의 `WalkSpeed × SpeedMultiplier ≤ MaxSpeed`·비행이 지상보다 빠름, `MaxAltitude > 맵 최고 건물(360)`, `SpeedTolerance > 1`·`CheckInterval × ViolationTicks ≥ 1`, 호출 제한 ≥ 1/쿨다운 × 1.2, 터치 버튼 ≥ 100px, 표시 순서(`PointsHud 40 < FlightHud 41 ≤ Combat 42 < Shop 45`).

## 5. Names (추가됨)
`Attr`(Character, 서버만 설정·모두 읽기): **`MonsterFlying`**(boolean) **`MonsterFlightSpeed`**(number studs/초, 수평 최고 속도) **`MonsterFlightBaseY`**(number studs, 고도 기준 높이) / **`DetectionScale`**(차량 Model 또는 캐릭터 Model, number, 서버만 읽음·쓰기 = 10단계). `Tag`: **`Vehicle`**(차량 Model, 6단계가 부여). `Remote`: `MonsterToggleFlight`(`"Monster.ToggleFlight"`)·`DetectionState`(`"Detection.State"`). `Folder` 추가 없음(클라이언트 로컬 폴더 `DetectionHighlights` 는 `DetectionController` 안의 로컬 상수).

## 6. 리모트 프로토콜 (모두 `Net` 으로)
| 이름 | 종류·방향 | 인자 → 서버 검증 / 페이로드 |
|---|---|---|
| `Monster.ToggleFlight` | RemoteEvent C→S | **인자 없음**(`select("#", ...) == 0` 아니면 `Net` 이 버림). 서버 검증 순서 = `Flight.Code` 순서(§3.6). 응답 없음(결과 = Character Attribute `MonsterFlying`). 호출 제한 3/4 |
| `Detection.State` | RemoteEvent S→**괴수 진영 클라이언트만** | `{ Seq: number, Targets: { { Id: string, Instance: Instance?, IsVehicle: boolean } } }` **전체 목록**. 변경 시 `SendInterval` 이상 간격·변화 없어도 대상이 있으면 `ResendInterval`·새 괴수에게 즉시. `Seq` 서버 전역 단조(낡은 것은 클라이언트가 버림). `Instance` 가 그 클라이언트에 스트리밍되지 않았으면 nil 로 도착 → 클라이언트가 건너뜀 |
서버→클라이언트는 이벤트만. 클라이언트가 보낸 것은 토글 요청뿐이고, 감지 집합·허가·속도·고도는 전부 서버가 정한다.

## 7. 수명주기·Priority
`DetectionService` **72**·`FlightService` **73**(`MonsterService` 70 뒤); 클라이언트 `FlightController` **65**·`DetectionController` **66**(`MonsterController` 64 뒤). `Init`: 시그널은 모듈 로드 시점에 만들고, 리모트(`Net.event`·`onServerEvent`)·시그널 연결·Heartbeat 연결·record 만들기, **대기 금지**. 클라이언트 `Net.onClientEvent` 는 `Start` 맨 앞. 서비스끼리 `require` 하지 않고 `ctx.Services` 로 쓴다(`FactionService`·`RelationService`·`MonsterService`·`SpawnService`·`MapService`, 없는 서비스는 nil 검사 — 시험 세계에 일부만 있을 수 있다). Heartbeat 누적기는 서비스마다 하나, 연결은 Janitor.

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 6(차량) | **`Names.Tag.Vehicle` 을 차량 Model(맵 기본·소환 모두)에 부여**하고 좌석(`Seat`/`VehicleSeat`)이 그 Model 의 후손이면 탑승자는 차량 전체로 감지된다. 감지 대상 Instance 는 부여한 Model 자신 |
| 7(함선)·6(항공기) | 같은 `Tag.Vehicle`. 항공 차량도 좌석 해석이 같다 |
| 8(방공) | `DetectionService.isDetected(model)`·`getDetected()`·`Changed` 로 "괴수에게 노출된 인간"을 알 수 있다(8단계는 포탑 표적이 괴수라 직접 필요하지 않을 수 있음). 괴수 표적은 5a 계약 그대로(`Tag.Monster`) |
| 9(건물 파괴) | 비행 중 괴수의 공격은 5a `MonsterService.Attacked` 를 그대로 쓴다(부채꼴은 수평 투영 + `VerticalReach`). `Attr.MonsterFlying` 로 비행 중임을 알 수 있다 |
| 10(개조) | **반사판**은 차량 Model(또는 캐릭터)의 `Attr.DetectionScale`(number, 1 미만 = 감지 거리 감소, `Config.Detection.ScaleMin~ScaleMax` 로 잘린다)을 서버에서 설정하면 된다. 5b 는 읽기만 한다 |
| 12(모바일) | `Config.Ui.FlightHud`·`FlightHudState.layout` 의 최종 배치·터치 점검(알려진 겹침 허용치를 0 으로) |
| 13(성능) | `DetectionService.getCounters()`(틱·전송·재전송 수·괴수×인간 쌍), `FlightService.getCounters()`, Heartbeat 누적기 2개, Highlight 31개 |
| 모든 단계 | 비행 허가는 `FlightService` 만 바꾼다(`Attr.MonsterFlying` 직접 쓰기 금지). 괴수 데미지·선택·능력치는 5a 계약 |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름, `tests/unit/detectflight/`; 스펙 파일 800줄 제한)
연결부는 D-020 방식의 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행). 가짜 인스턴스 규칙은 5a `MonsterWorld` 선례를 따른다.
**9.1 test-support(가장 먼저)** — `detectflightworld.spec`·`serviceworld_detectflight.spec`·`clientworld_detectflight.spec`: `tests/support/DetectFlightWorld.luau` 가 `opts.detectflight`(= `opts.monster` 부품 위에 추가)를 켠 세계에 설치한다. 서버: ① 가짜 인간 캐릭터 `world.addHuman(player, { faction, position, health })`(루트·Humanoid·`SeatPart` 쓰기) ② 가짜 차량 `world.addVehicle({ position, scale? })`(Model + `Tag.Vehicle` + `Seat`/`VehicleSeat` 파트, `world.seat(player, seat)`/`unseat`로 `Humanoid.SeatPart` 설정) ③ `Attr.DetectionScale` 쓰기 도우미 ④ 가짜 `CollectionService:HasTag/GetTagged`(차량·더미) ⑤ 가짜 `RelationService.isEnemyFaction`(실제 소스도 가능)·`SpawnService`(`getPhase`·`isSpawnHeld` 주입) ⑥ `world.fired(remote)` = 서버→클라이언트 이벤트의 수신자·페이로드 기록(진영별 확인) ⑦ 루트 `CFrame`·`AssemblyLinearVelocity` 쓰기 기록, 서버 시계 진행(`world.step(dt)`). 클라이언트: ⑧ 가짜 `Instance.new("Highlight"/"LinearVelocity"/"AlignOrientation"/"Attachment")`(속성 기록·`Destroy`·`Parent`·`Enum.HighlightDepthMode`·`ActuatorRelativeTo`·`VelocityConstraintMode`·`ForceLimitMode`·`OrientationAlignmentMode`) ⑨ 가짜 `Workspace` 로컬 폴더·`GetPivot`·`IsDescendantOf` ⑩ `UserInputService:IsKeyDown`·키 입력(`world.keyDown("Space")`·`keyUp`·`world.key("F")`) ⑪ `Humanoid.MoveDirection`·`PlatformStand`·`AutoRotate` 쓰기 기록 ⑫ 카메라 시선 `world.aimCamera`(5a). 기존 시험의 기본 동작은 그대로(옵션을 켰을 때만).
**9.2 사양 문장 → 스펙**
| 사양 문장 / 불변식 | 스펙(패키지) |
|---|---|
| "범위 안에 인간이 들어오면 감지", "차량에 타고 있으면 차량 전체"(여러 탑승자 한 대상), "반사판 개조 차량은 감지 거리 배율이 적용된다"(배율 < 1 이면 가까워야 걸림·잘림·잘못된 값 = 1), 경계 포함, 여러 괴수 공유, 괴수 범위 무효 값 | `detection.spec`(logic) |
| "어떤 괴수의 감지 범위에도 없게 되면 유지 시간 3초 뒤 사라진다"(경계 `>=`), 범위 안으로 다시 들어오면 유지 갱신, 대상 소멸은 즉시, 변경 감지·`Version`·`dueToSend`(간격·재전송)·`markSent`, `firstTagged`, "**인간 화면에는 보이지 않는다**" = `recipients` | `detection.spec`(logic) |
| "벽 너머로도 보인다(Config 토글)", "한도를 넘으면 각 괴수 기준 가까운 순으로 우선 표시"(`rank` 동순위 Id, 31 상한·`limit`), 낡은 `Seq` 버림, 페이로드 정규화(nil 대상 건너뜀), 표시 집합 계획(교체 포함) | `detectionuistate.spec`(logic) |
| "비행과 착륙을 전환할 수 있다": 코드 순서(접속·진영·생존·스폰 게이트·항공 서식지·잠금·쿨다운), 토글 뒤집기, 속도 한도·목표 속도(대각선 정규화·고도 제한·유한하지 않은 입력), 서버 점검(속도 연속 위반·고도·순간 이동·지연 몰림 면제·`Invalid`·경계), 지상 속도 배율 | `flight.spec`(logic) |
| HUD 표시 규칙(진영·생존·서식지·터치/PC·비행 중·고도 문자열·쿨다운)·배치(360x640·667x375·844x390·932x430·1280x720·1920x1080: 화면 안·`reserves`·서로 겹치지 않음·다른 HUD 겹침 허용치 고정) | `flighthudstate.spec`(logic) |
| 변이 시험(순수, `tests/support/Mutate`): 유지 시간 삭제, 배율 무시, 인간에게 전송(`recipients` 진영 검사 삭제), Highlight 상한 무시, 낡은 Seq 채택, 속도 점검 삭제, 토글 코드 순서·검사 삭제, 고도 점검 삭제 | `detectflight_logic_mutation.spec`(logic) |
| 서버 감지: 범위 안 인간 = 대상·차량 탑승자 = 차량 Model 한 대상·`DetectionScale` 반영·죽은/퇴장 즉시 제거·유지 시간 3초·여러 괴수 공유·괴수끼리 제외·더미(`IncludeDummies`)·`Changed`/`getDetected`/`isDetected`·Heartbeat 연결 1개·`Init` 재호출 | `detectionservice_sim.spec`(server) |
| 서버 전송: **수신자 = 괴수 진영 전원, 인간에게는 가지 않는다**(전송 직전 진영 전환 포함)·변경 시에만·`SendInterval` 간격·재전송·`Seq` 단조·새 괴수 즉시 전송·수신자 0 명이면 `markSent` 안 함·페이로드 형식 | `detectionservice_send_sim.spec`(server) |
| 서버 비행 허가: `Monster.ToggleFlight` 검증(비괴수·죽음·스폰 보류·육지/바다형·`Enabled` 끔·쿨다운·잠금·인자 있음) → `Attr.MonsterFlying`·`MonsterFlightSpeed`·`MonsterFlightBaseY`(쓰기 순서), 이륙/착륙/다시 이륙, `FlightChanged`, `MonsterService` 지상 속도 배율(항공형만) | `flightservice_toggle_sim.spec`(server) |
| 서버 점검: 정상 비행은 착륙시키지 않음·속도 연속 위반·순간 이동·고도 초과 → 강제 착륙(Attribute 해제·위치 되돌림·속도 0·잠금·카운터·로그)·지연 몰림 면제·비행 중이 아니면 점검 없음 | `flightservice_check_sim.spec`(server) |
| 서버 정리: 사망·진영 전환·재스폰·퇴장 때 상태·Attribute 초기화, `Init` 재호출·Heartbeat 연결 수 | `flightservice_cleanup_sim.spec`(server) |
| 변이 시험(서버): 감지 인간 전송, 유지 시간, 토글 권한 검사 삭제, 속도 점검 삭제, 고도 점검 삭제, 쿨다운 검사 삭제, 정리 삭제 | `detectflight_server_mutation.spec`(server) |
| 클라이언트 감지: 괴수일 때만 Highlight·가까운 순 31개·벽 너머 토글(`DepthMode`)·낡은 Seq 무시·nil 대상 건너뜀·진영이 괴수가 아니게 되면 즉시 전부 정리·대상 사라지면 삭제·리스폰 교체·로컬 폴더·Heartbeat 연결 수·정리 | `client_detection_sim.spec`(client) |
| 클라이언트 비행: 키/버튼 → `Monster.ToggleFlight`(쿨다운·채팅 중·괴수/항공 아닐 때 무시)·`MonsterFlying` 로 제약 생성/파괴(속성값·`PlatformStand`·`AutoRotate` 복원)·매 프레임 `VectorVelocity`(대각선·상승/하강·고도 제한)·카메라 방향 정렬·사망·진영 전환 시 제약 파괴·HUD(PC 안내·터치 버튼·고도)·`ResetOnSpawn=false`·모바일 배율·Heartbeat 연결 수 | `client_flight_sim.spec`, `client_flighthud_sim.spec`(client) |
| 변이 시험(클라): 인간에게 Highlight 생성, 낡은 Seq 채택, 상한 무시, 사망 시 제약 유지, 쿨다운 무시 | `detectflight_client_mutation.spec`(client) |
| 정합(이미 통과 중·읽기 전용) | `detectflight_config.spec`(설계자) |
기존 1~5a 스펙을 깨지 않는다(`monsterservice_*`·`client_monster*`·`names.spec`·`config.spec`·`project_sync.spec`·정적 점검 포함).

## 10. 결정·위험·미결
결정: D-120~D-127(`DECISIONS.md`). 요점: 감지 = 서버 한 곳·3차원 거리·차량 전체·배율 클램프·유지 시간, 전송 = 전체 목록·변경 시 + 재전송·괴수 진영에게만, Highlight = 클라이언트 로컬·가까운 순 31개, 비행 = **허가 비트만 서버·이동은 클라이언트 물리·점검이 유일한 방어**, 입력 = `MoveDirection` + 키/버튼, 지상 속도 배율은 `MonsterService` 한 줄.
위험:
- **비행 이동은 클라이언트가 정한다**: 서버는 점검 주기(0.5초) 사이의 이동을 못 막는다(거리 예산만큼 순간 이동 가능: 오래 얌전히 날면 예산이 상한 한도 × `StallAllowanceSeconds` ≈ 300 studs 까지 찬다). 연속 3회 위반이 아니면 착륙시키지 않으므로 악용자는 속도 한도 안에서만 움직여야 하고(최대 `hypot(수평, 수직) × 1.4`, 단발 순간 이동은 예산 상한까지), 고도는 `MaxAltitude + 25` 에서 끊긴다. 지연이 심한 정상 플레이어가 잘못 강제 착륙될 수 있다: 서버가 본 위치가 멈췄다 몰리는 경우 정지가 `StallAllowanceSeconds`(2초) 이하이면 예산으로 받아 주지만(최고 속도 직진 기준), 그보다 오래 멈췄다 몰리면 착륙된다(`StallAllowanceSeconds`·`SpeedTolerance`·`ViolationTicks` 로 조정, 안내 문구 없음). 상한을 키우면 순간 이동 허용 거리도 같이 는다.
- **스트리밍**: Instance 참조는 클라이언트에 스트리밍되지 않은 대상이면 nil → 감지 범위가 반경(1024)을 넘는 비생물형(최대 1200×1.5)은 먼 대상에 Highlight 가 없다. 위치 기반 대체 표시는 만들지 않는다. `PROGRESS` 알려진 문제에 기록, 완화 = 재전송(들어온 대상은 ≤ 2초 안에 붙음)·`Config.Game.Streaming.TargetRadius` 조정·후속 `ModelStreamingMode`(공식 문서 확인 필요).
- **`Humanoid.MoveDirection` 이 `PlatformStand` 중에도 갱신되는지**·`LinearVelocity`+`PlatformStand` 로 거대한 몸이 중력·충돌에서 자연스럽게 뜨는지는 가짜 환경이 흉내 내지 못한다 → 사용자 직접 확인. 안 되면 `PlatformStand` 를 쓰지 않는 대체를 후속에서.
- **괴수 몸 충돌**(5a 알려진 한계): 비행 중 건물·나무에 걸리거나 끼일 수 있다(충돌 그룹 분리는 9·12단계). 강제 착륙 위치 되돌림이 건물 안일 수 있다(마지막 정상 위치라 보통 공중).
- **Highlight 31개 한도**: 괴수 여러 명이 있어도 각자 가까운 순 31개만 그린다(감지 집합은 공유). 대상이 많은 전투에서 먼 대상은 안 보일 수 있다(사양).
- **서버 부하**: 괴수 10 × 인간 약 90 = 900 쌍을 `TickInterval` 마다 계산(13단계 측정). 전송은 변화 시 + 2초 재전송이라 괴수 10명 × 대상 수십 개.
- **`Attr.DetectionScale` 은 서버만 읽는다**: 클라이언트가 자기 캐릭터에 로컬로 써도 서버로 복제되지 않는다. 10단계는 서버에서 설정해야 한다.
- 선택 창·5a HUD 와의 버튼 겹침은 12단계에서 정리(좁은 폰 화면 허용치를 스펙이 고정).
미결(이번에 정하지 않음): 강제 착륙 안내 문구·소리, 비행 애니메이션·연출, 비행 전용 공격 규칙, 괴수끼리 감지 표시, 위치 기반 대체 표시, `DetectionScale` 클램프 외의 반사판 세부.

## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio Play 에서(혼자 접속, 더미가 대상): ① 괴수로 접속해 군인/민간인 진영의 더미(또는 다른 계정 인간) 근처로 가면 빨간 테두리가 생기고 벽 너머로도 보이는지, 멀어지면 약 3초 뒤 사라지는지, 인간 계정 화면에는 안 보이는지(계정 2개) ② 감지 대상이 31개를 넘을 때 가까운 쪽만 그려지는지 ③ 비생물형 항공(감지 1200)에서 먼 대상(스트리밍 반경 밖)이 안 보이는 것이 허용 가능한지 ④ `Bio_Air_T1` 로 스폰 → `F`(PC)/버튼(모바일)으로 이륙·착륙, `Space`/`Ctrl`(또는 상승·하강 버튼. Shift 잠금을 켠 채 Ctrl 로 내려도 잠금이 풀리지 않는지)로 고도, WASD·스틱으로 카메라 기준 수평 이동, 몸이 카메라 방향을 보는지 ⑤ 거대한 몸이 비행 중 중력·충돌 없이 자연스럽게 뜨는지, `PlatformStand` 상태에서 이동 입력이 먹는지(`Humanoid.MoveDirection`) ⑥ 속도·고도 한계에 닿으면 상승이 멈추는지, 일부러 한도를 넘기면 강제 착륙되는지(Studio 에서는 `Config.Monster.Flight` 를 낮춰서) ⑦ HUD: PC 키 안내·'비행 중 · 고도' 알약, 모바일 버튼 3개(≥100px)가 점프·공격·이동 스틱과 겹치지 않는지(좁은 화면 목록은 알려진 겹침) ⑧ 육지형·바다형 괴수에서는 비행 버튼·키가 아무 일도 안 하는지 ⑨ 수치(속도·고도·유지 시간·색)는 임시값이므로 `Config.Detection`·`Config.Monster.Flight` 를 취향대로 조정.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
`Names.luau`·`Config/*`·`Data/*`·`Assets/*` 는 공용(구현자는 자기 구역 키의 **값만** 조정, 필요한 새 키는 요청). 스텁 4개의 **시그니처·머리말은 detect-flight-logic 이 구현하며 바꾸지 않는다**(바꿔야 하면 요청). `tools/check/apinames_allow.txt` 는 설계자가 미리 등재했다(새 API 이름이 더 필요하면 요청 사항에 이유·문서 링크와 함께 적는다 — 통합 단계가 등재). 같은 파일을 두 패키지가 소유하지 않는다.
| 패키지 | 소유 파일 | 읽을 범위 |
|---|---|---|
| **test-support**(먼저) | `tests/support/DetectFlightWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(확장: `opts.detectflight` 최소 변경), `tests/unit/detectflight/{detectflightworld,serviceworld_detectflight,clientworld_detectflight}.spec.luau` | 이 문서 §3.5~3.8·9.1, `tests/support/{MonsterWorld,ServiceWorld,ClientWorld,CombatWorld,MapWorld,Mutate}.luau`, `tests/unit/monster/{monsterworld,serviceworld_monster,clientworld_monster}.spec.luau`(선례), `Util/{Janitor,Signal,Validate}`, `Net.luau` |
| **detect-flight-logic** | `Logic/{Detection,DetectionUiState,Flight,FlightHudState}.luau`; `tests/unit/detectflight/{detection,detectionuistate,flight,flighthudstate,detectflight_logic_mutation}.spec.luau` | 이 문서 §3.1~3.4·4·9, 각 스텁 머리말, `Config/{Detection,Monster,Ui,Strings,Relation}.luau`, `Data/{Habitats,Unlocks/Monsters}.luau`, `Logic/{MonsterHudState(attackButtonRect·warningRect·overlapArea 선례),MonsterSelectState(openButtonRect),MapLoadingState(otherHudRects),CombatUiState(touchLayout·overlaps),Relation}.luau`, `tests/support/Mutate.luau`, `tests/unit/detectflight/detectflight_config.spec.luau`, `tests/unit/monster/{monsterhudstate,monster_logic_mutation}.spec.luau`(스타일 선례) |
| **detect-flight-server**(test-support·detect-flight-logic 뒤) | `Services/DetectionService.luau`, `Services/FlightService.luau`, `Services/MonsterService.luau`(**§3.7 한 곳만**); `tests/unit/detectflight/{detectionservice_sim,detectionservice_send_sim,flightservice_toggle_sim,flightservice_check_sim,flightservice_cleanup_sim,detectflight_server_mutation}.spec.luau` | 이 문서 전체, `stage-5a.md` §3.6·§8, `stage-4.md` §8, D-014·D-020·D-120~D-127, `Services/{MonsterService,SpawnService,FactionService,RelationService,MapService,CombatDummyService}.luau`(API 읽기), `Util/{Janitor,Signal,Log,Validate}`, `Net.luau`, **detect-flight-logic 의 실제 구현**, `tests/support/*`, `tests/unit/monster/{monsterservice_spawn_sim,monsterservice_stats_sim}.spec.luau`(세계 사용 선례, 깨지 않는다) |
| **detect-flight-client**(test-support·detect-flight-logic 뒤) | `Controllers/{DetectionController,FlightController}.luau`, `Ui/FlightHudView.luau`; `tests/unit/detectflight/{client_detection_sim,client_flight_sim,client_flighthud_sim,detectflight_client_mutation}.spec.luau` | 이 문서 §3.8·4·5·6·9, `Logic/{DetectionUiState,Flight,FlightHudState,MonsterHudState,MonsterSelectState,MapLoadingState}` 구현, `Config/{Detection,Monster,Ui,Strings,Platform}.luau`, `Ui/{MonsterHudView,CombatHudView}.luau`·`Controllers/{MonsterController,CombatController}.luau`(구조·UIScale·터치 판정 D-097·`Net` 연결 시점 선례), `tests/support/ClientWorld.luau`, `tests/unit/monster/{client_monster_sim,client_monsterselect_sim}.spec.luau`(깨지 않는다) |
의존 순서: **test-support ∥ detect-flight-logic → (detect-flight-server ∥ detect-flight-client)**. 통합 단계가 그 밖의 모든 파일(`docs/**`·`PROGRESS.md`·`README.md`·`tools/check/apinames_allow.txt` 정리)을 맡고 전체 게이트(`lune run scripts/check`, 약 30초)를 통과시킨다. 각 구현자는 자기 파일에만 `stylua`/`selene` 를 돌린다. git 명령 금지.

## 13. 통합 결과 — 구현 중 계약에서 달라진 점·인수인계 (통합 단계 기록)
게이트(`lune run scripts/check fix`) 전체 통과. 아래는 계약 본문(§3)과 구현이 **다르거나 구체화된** 곳이다(코드가 정본). 리모트·Attribute·Names 이름과 공개 API 시그니처는 통합 단계가 서버·클라이언트·순수 모듈 사이에서 대조했고 계약과 같다.
- **`DetectionService.getCounters` 의미**: `Sends` = 집합이 바뀌었거나 새 괴수에게 즉시 보낸 전송 수, `Resends` = 변경 없이 `ResendInterval` 로 다시 보낸 수, `Ticks` = 감지 틱 수, `LastSources`/`LastSubjects`/`LastActive` = 마지막 틱의 괴수 수·인간 Subject 수·감지 대상 수.
- **새 괴수 즉시 전송**: 대상이 하나도 없어도 `Targets = {}` 인 페이로드를 한 번 보낸다(클라이언트가 빈 목록을 처리해 Highlight 를 모두 지운다). `Seq` 는 즉시 전송에서도 전역으로 증가하고, 여러 클라이언트에게 같은 `Seq` 가 나갈 수 있다(클라이언트는 자기가 받은 `Seq` 끼리만 비교한다).
- **`Detection.State` 가 `Faction` Attribute 복제보다 먼저 도착하면 클라이언트가 한 번 버린다**: 서버가 대상이 있는 동안 `ResendInterval`(2초)마다 다시 보내므로 최대 2초 늦게 보인다. 이 설계는 서버의 재전송 유지에 기댄다(`PROGRESS.md` 알려진 문제).
- **`FlightService` 점검**: `Flight.checkStep` 의 첫 반환값(Check)을 정상 점검마다 `record.Check` 로 저장한다. 위반 중에는 `LastGood`·`LastGoodAt`·`Budget` 이 의도적으로 갱신되지 않는다. `ForceLand` 면 `Verdict.ReturnTo`(마지막 정상 위치)로 되돌리고 `Flight.forceLand` 로 상태를 갱신한다(회전은 유지, 위치가 비유한 `Invalid` 일 때만 회전 없이 되돌림). `Detection.step` 은 입력 상태를 바꾸지 않고 `(새 상태, 결과)` 를 반환하므로 서비스가 반환값으로 `state` 를 교체한다.
- **`FlightService` 정리 reason**: `FactionChanged` 는 새 진영이 `nil` 이거나 FactionService 의 reason 이 `"Left"` 면 `"Left"`, 그 밖에는 `"Faction"` 으로 알린다. 사망·재스폰·진영 전환·퇴장은 비행 상태 전체(쿨다운·이륙 잠금)를 새로 만든다.
- **`FlightHudView.SetLayout(screen, isTouch, avoid?)`**: `avoid` 를 넘기지 않으면 View 가 5a HUD(공격 버튼·쿨다운 막대·`MapLoadingState.otherHudRects`·선택 열기 버튼·경고 알약)의 자리를 모아서 계산한다(`FlightController` 는 화면 크기와 터치 여부만 넘긴다). `screen` 은 UIScale 적용 전 px(실제 크기 ÷ `Config.Platform` 배율)로 `FlightHudState.layout` 에 전달된다.
- **서버 시계 시험 도구**: 서버 시험의 시계는 `world.step(초, 걸음?)` 이다(감지 `TickInterval` 0.25·비행 `CheckInterval` 0.5 를 시험하려면 `world.step(0.5, 0.25)`). 클라이언트 시험의 비행 Attribute 는 `world.setFlight(model, { flying, speed, baseY })` 로 서버 순서대로 쓴다.
- **정적 점검 허용 목록**: `IsKeyDown` 은 `FlightController` 가 쓴다. `RightVector` 는 어느 코드도 쓰지 않아 `tools/check/apinames_allow.txt` 에서 지웠다.
- **시험 지원 보강**: `DetectFlightWorld` 가 가짜 `CFrame` 에 `lookAt`·`.Rotation` 을 모듈 로드 때 덧붙인다(idempotent). MapWorld 에 정식으로 옮기면 이 보강 블록을 지운다.
- **알려진 허용치**: `client_flighthud_sim` 의 `KNOWN_PILL_OVERLAP`·`KNOWN_ATTACK_OVERLAP` 은 좁은 폰 화면(667x375)에서 UIScale(1.2) 적용 뒤 겹침을 고정한 값이다. 12단계가 배치 규칙을 손볼 때 0 으로 낮춘다.
- **사용자 직접 확인**은 §11 항목에 "괴수가 `DetectionRange` 업그레이드를 올리면 Highlight 대상이 바뀌는지, 다른 계정(인간) 화면에 빨간 테두리가 보이지 않는지"를 더해 `PROGRESS.md` 에 옮겼다.

## 결과
게이트(`lune run scripts/check fix`) 전체 통과: StyLua·Selene·테스트·requires·apinames·rojo build. **테스트 4625개 통과, 스펙 169개**(5a 4065개 대비 +560개, 이번 단계 `tests/unit/detectflight/` 19개 스펙, 전체 게이트 약 31초). 최종(마무리) 단계에서 게이트를 다시 돌려 확정한 수치다. 리뷰에서 보류된 항목은 없다.

### 인수인계 (6단계 이후가 알아야 할 것)
- 차량(6단계)은 차량 Model 에 `Names.Tag.Vehicle` 을 붙이고 좌석(`Seat`/`VehicleSeat`)이 그 Model 의 후손이면 탑승자가 차량 전체로 감지된다. 감지 대상 Instance 는 태그를 부여한 Model 자신이다. 감지 배율(반사판 개조, 10단계)은 `Attr.DetectionScale` 을 서버에서 설정하기만 하면 된다(5b 는 읽기만).
- 비행 허가는 `FlightService` 만 바꾼다(`Attr.MonsterFlying` 직접 쓰기 금지). 9단계는 비행 중에도 `MonsterService.Attacked` 를 그대로 쓴다(수평 투영 + `VerticalReach`).
- 8단계가 "괴수에게 노출된 인간"이 필요하면 `DetectionService.isDetected`·`getDetected`·`Changed` 를 쓴다. 13단계 성능 로그는 `DetectionService.getCounters()`·`FlightService.getCounters()`.
- 12단계는 `FlightHudState.layout` 의 배치와 `client_flighthud_sim` 의 `KNOWN_PILL_OVERLAP`·`KNOWN_ATTACK_OVERLAP` 허용치를 0 으로 낮춘다.

### 실제 구현된 공개 API 요약
- **순수 로직(`src/shared/Logic/`)**: `Detection`(범위·배율·유지 시간·변경 감지·전송 시점·수신자 거르기·차량 태그 해석), `DetectionUiState`(진영 활성·낡은 Seq 버리기·정규화·가까운 순 선택·표시 계획·스타일), `Flight`(토글 판정·한도·목표 속도·고도·서버 점검·강제 착륙·지상 속도), `FlightHudState`(표시 규칙·문자열·터치 배치).
- **서버**: `DetectionService`(Priority 72) — `Changed`·`getDetected`·`isDetected`·`getCounters`; `FlightService`(73) — `FlightChanged`·`isFlying`·`forceLand`·`getCounters`; `MonsterService.writeStats` 의 `Humanoid.WalkSpeed` 에 `Flight.groundWalkSpeed` 한 곳.
- **클라이언트**: `DetectionController`(66, 괴수일 때만 로컬 Highlight), `FlightController`(65) + `Ui/FlightHudView`(비행 제약·입력·HUD).
- **리모트·Attribute**: 계약(§5·§6)과 같다(`Monster.ToggleFlight` C→S 인자 없음, `Detection.State` S→괴수 진영만, `MonsterFlying`·`MonsterFlightSpeed`·`MonsterFlightBaseY`·`DetectionScale`, `Tag.Vehicle`).
- **시험 지원**: `tests/support/DetectFlightWorld.luau`(+ `ServiceWorld`·`ClientWorld` 의 `opts.detectflight`).

### 알려진 한계
- 스트리밍 반경(1024) 밖 대상은 Instance 가 nil 로 도착해 Highlight 가 없다(위치 기반 대체 표시는 만들지 않음). 새 괴수에게 즉시 보낸 전송은 `Faction` 복제보다 먼저 와서 버려질 수 있다(최대 2초 지연).
- 비행 이동은 클라이언트 물리라 서버 점검(0.5초)이 유일한 방어다. 가짜 환경은 `PlatformStand` 중 `MoveDirection`·큰 몸의 중력/충돌을 흉내 내지 못한다(사용자 직접 확인).
- 좁은 폰 화면(667x375)에서 하강 버튼·상태 알약과 5a 공격 버튼의 겹침 허용치가 남아 있다(12단계).
