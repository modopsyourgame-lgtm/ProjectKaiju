# ProjectKaiju 아키텍처·코딩 규약

모든 단계(1~13)가 같은 구조와 규칙을 따르기 위한 기준 문서다. 사양 원문은 `docs/SPEC.md`(수정 금지), 사양의 빈틈에 대한 결정은 `docs/DECISIONS.md`, 진행 상황은 `PROGRESS.md`, 단계별 설계 계약은 `docs/stages/stage-N.md`.

## 1. 폴더 구조와 Roblox 매핑 (`default.project.json`)

| 폴더 | Roblox 위치 | 설명 |
|---|---|---|
| `src/shared/` | `ReplicatedStorage.Shared` | 서버·클라이언트 공용 |
| `src/server/` | `ServerScriptService.Server` (Script) | `init.server.luau` 부트스트랩 + `Services/` |
| `src/client/` | `StarterPlayer.StarterPlayerScripts.Client` (LocalScript) | `init.client.luau` 부트스트랩 + `Controllers/` |
| `models/` | `ServerStorage.Models` | 실제 3D 모델(.rbxm)을 넣는 곳. 에셋 ID와 같은 이름이면 플레이스홀더 대신 사용됨 |
| `tests/` | (동기화 안 됨) | Lune 단위 테스트 |
| `scripts/`, `tools/` | (동기화 안 됨) | 검증 스크립트, 점검·생성 도구, `tools/fracture`(Blender) |
| `assets_raw/` | (동기화 안 됨) | 사용자가 넣는 원본 GLB 등 |
| `data/` | (동기화 안 됨, 필요 시 별도 매핑) | 생성된 데이터·manifest |

`src/shared` 안:
- `Config/` 수치 섹션들(순수 데이터) + `init.luau` 집계(Roblox 전용)
- `Assets/` 에셋 ID → 모델 명세 섹션들 + `init.luau` 집계
- `Logic/` **순수 규칙 모듈**(Lune 테스트 대상)
- `Data/` 레지스트리(식별자·구조적 사실, 순수 데이터)
- `Util/` 범용 헬퍼. 파일 첫 줄 주석에 `[순수]` 또는 `[Roblox]` 표시
- `Names.luau` 이름 상수(진영, Attribute, 태그, 리모트, 폴더), `Net.luau` 리모트 관리, `ModelFactory.luau` 모델 생성

## 2. 계층: 순수 로직 vs Roblox 연결부 (가장 중요한 규칙)

**순수 모듈**(`Logic/`, `Data/`, `Config/*`, `Assets/*`(섹션), 순수 `Util/`)
- 파일 맨 위 `--!strict`.
- **`require` 금지.** Roblox API/전역(`game`, `script`, `workspace`, `Instance`, `Vector3`, `task`, `Enum` 등) **사용 금지**.
- 필요한 설정·데이터·시간·난수·다른 규칙은 **함수 인자로 주입**한다(의존성 주입).
- 난수는 `math.random` 대신 `Util/Rng`(시드 고정), 시간은 `now: number` 인자.
- 위치/벡터는 Roblox `Vector3` 대신 `{ x: number, y: number, z: number }` 같은 순수 테이블을 쓴다(연결부에서 변환).
- Lune 에서 `t.load("shared/Logic/FactionRules")` 로 직접 불러 테스트한다. **`tests/unit` 에 스펙이 없는 순수 모듈은 미완성이다.**

```lua
-- 좋은 예: 설정을 인자로 받는다
function FactionRules.capFor(cfg, faction) ... end        -- cfg = Config.Faction (섹션 테이블)
function FactionRules.canJoin(cfg, counts, faction) ... end
```

**Roblox 연결부**(`Services/`, `Controllers/`, `Net`, `ModelFactory`, `Util/Placeholder` 등)
- 얇게 유지한다: Roblox 이벤트/인스턴스 ↔ 순수 규칙 호출 + 결과 적용.
- 여기서 `require(Config)`(집계본), `require(Logic/...)` 를 하고, 설정 섹션 테이블을 순수 규칙에 넘긴다.
- Config 의 섹션 파일은 순수 데이터이므로 Lune 테스트는 집계본(`Config`)이 아니라 섹션 파일(`t.load("shared/Config/Faction")`)을 직접 읽는다.

## 3. Config (수치)

- **모든 수치는 `src/shared/Config/<섹션>.luau` 에 모은다**(스탯, 가격, 반경, 시간, 배율, 한도, 확률, 좌표 등). 코드에 게임플레이 숫자를 직접 쓰지 않는다. (0, 1, -1, 인덱스, 수학 상수, 순수 구조적 숫자는 예외)
- 모든 수치 줄에 `-- 임시값` 주석(또는 사양으로 정해진 상수는 `-- 고정값(사양)`). 같은 덩어리 위쪽 주석 줄에 있어도 된다. `tests/unit/project/config.spec` 가 자동 검사한다.
- 섹션 추가 = 파일 추가(집계 모듈이 자동 포함). 섹션 파일은 순수 데이터(require 금지, Roblox API 금지). 값은 `{x, y, z}` 같은 순수 테이블로.
- 레지스트리(`Data/`)에는 식별자·구조적 사실(ID, 계열/서식지 enum, Tier, Size 분류, 진영 제한, 카테고리)을 두고, 수치는 Config 키를 **참조**한다.
- 진영 식별자: `"Monster"`, `"Military"`, `"Civilian"` (`Names.Faction`). 표시 이름(괴수/군대/민간인)은 Config/Strings 로.
- UI 문자열은 `Config/Strings.luau`(필요한 단계에서 생성)에 한국어로 모은다(자동 번역 대상이 되도록 일반 TextLabel 텍스트로 표시).
- 좌표 규약: 맵 좌표는 0~1 정규화(X=서→동, Z=북→남), 월드 변환은 `Config.Map` 의 크기를 곱한다.

## 4. 서비스 수명주기 (서버/클라이언트 공통 패턴)

- `src/server/Services/*.luau`, `src/client/Controllers/*.luau` 는 부트스트랩이 자동으로 찾아 로드한다(등록 불필요).
- 모듈 형식:
```lua
local Service = { Name = "FactionService", Priority = 100 }   -- Name 생략 시 파일 이름, Priority 작을수록 먼저
function Service.Init(ctx) end    -- 모든 서비스 require 직후. 대기(yield) 금지. 시그널/리모트 연결은 여기서
function Service.Start(ctx) end   -- 모든 Init 완료 후 별도 스레드. 대기 가능
return Service
```
- `ctx.Config`(집계 Config), `ctx.Services.<이름>`(서버) / `ctx.Controllers.<이름>`(클라이언트)로 서로 접근한다. **서비스끼리 `require` 하지 않는다**(순환 방지). 다른 서비스의 함수는 `Init` 이후에만 호출한다.
- Priority 관례: 10~19 기반(저장·데이터), 20~49 코어(진영·스폰·피아), 100 일반.
- 서비스 간 알림은 `Util/Signal` 을 서비스 테이블에 노출한다. 예) `Service.FactionChanged = Signal.new()` → 다른 서비스가 `ctx.Services.FactionService.FactionChanged:Connect(...)`.
- 플레이어별/인스턴스별 자원은 `Util/Janitor` 로 모아 정리한다(PlayerRemoving, 차량 디스폰 시 누수 방지).

## 5. 네트워킹 (`Net`)

- 리모트는 `Net.event(이름)` / `Net.func(이름)` 로만 얻는다(`ReplicatedStorage/Remotes` 아래 자동 생성). 이름은 `Names.Remote` 에 `"영역.동작"` 상수로 등록하고 상수를 쓴다.
- 서버 수신은 `Net.onServerEvent(이름, handler, validate?)` / `Net.onServerInvoke`. 자동으로 레이트 리밋(Config.Net) + pcall 이 적용된다.
- 서버→클라이언트는 이벤트만(`Net.fireClient/fireClients/fireAllClients`). `InvokeClient` 금지.
- **핸들러는 받은 값을 절대 믿지 않는다**: 모든 인자를 `Util/Validate` 로 검사하고(타입·유한수·범위·길이), 권한·거리·쿨타임·소유권은 서버 상태로 판단한다.
- 상태 복제는 가능하면 Attribute(`Names.Attr`)를 쓴다(늦게 접속한 클라이언트에도 자동 전달). 일회성 알림은 이벤트.

## 6. 서버 권한 체크리스트 (모든 단계)

데미지, 포인트, 해금, 구매, 건설, 소환, 개조는 **서버에서만 확정**한다. 클라이언트가 보내는 것은 "의도"(발사 방향, 구매 요청, 소환 요청)뿐이고 결과·수치는 서버가 계산한다.
- 클라이언트가 보낸 데미지 값/위치/대상은 신뢰하지 않는다(서버가 재계산·재검증: 무기 보유, 쿨타임, 사거리, 시선(raycast)).
- 모든 리모트는 레이트 리밋, 인자 타입 검증, 권한(진영·소유·거리) 검증을 거친다.
- 서버 부하가 큰 루프는 `RunService.Heartbeat` 하나에 모아 간격을 두고 돌린다(`while true do task.wait()` 난립 금지).
- `StreamingEnabled` 가 켜져 있다: 클라이언트는 멀리 있는 인스턴스가 없을 수 있다(`WaitForChild` 에 타임아웃, nil 처리). 서버는 스트리밍 영향을 받지 않는다.

## 7. 저장 (2단계에서 DataService 제공)

- 영구 저장은 `DataService` 만 쓴다(DataStore + 세션 잠금 + 재시도). 다른 서비스가 DataStore 를 직접 호출하지 않는다.
- 저장되는 것: 포인트, 해금, 괴수별 업그레이드, 클랜 소속. 클랜 자체는 서버 간 공유(DataStore + MessagingService).
- 저장 로직의 순수 부분(세션 잠금 판정, 재시도 스케줄, 데이터 마이그레이션, 병합)은 `Logic/` 에 두고 가짜 DataStore 로 테스트한다.

## 8. 에셋·플레이스홀더·이름 규칙

- 3D 디자인은 만들지 않는다. 모든 모델은 `Assets/*.luau` 의 명세(Spec)로 정의된 **회색 박스/원기둥 + 이름표(BillboardGui)**. 명세에 없는 모양·장식을 추가하지 않는다.
- 게임 코드는 모델이 필요하면 `ModelFactory.create(에셋ID)` 만 호출한다. 실제 모델 교체는 `models/<에셋ID>.rbxm` 로 하며 게임 코드 수정이 필요 없어야 한다(`docs/ASSET_GUIDE.md`).
- 모델이 게임 로직에 필요한 하위 파트(좌석, 총구 부착점, 포탑 등)는 `Spec.Parts` 에 이름·종류·위치를 적어서 계약으로 만든다. 로직은 이 이름으로 찾는다(`FindFirstChild`, 없으면 경고 후 안전하게 건너뜀).
- 에셋 ID 는 영문/숫자/_ 만(`Vehicle_Tank`, `Bio_Land_T1` 형식). 괴수는 `Bio_Land_T1`, `Bio_Sea_T1`, `Bio_Air_T1`, `Nonbio_Land_T1`, `Nonbio_Sea_T1`, `Nonbio_Air_T1` 같은 임시 ID만. **기존 영화·게임 괴수(고질라 등)를 닮은 이름·디자인 금지**(`ip_names.spec` 가 자동 검사).
- 플레이스홀더로 임시 표현하는 것(예: 괴수 몸, 건물 조각, 차량)은 모두 `Assets` 에 등록한다. 코드 안에서 `Instance.new("Part")` 로 즉석 모양을 만들어 게임 오브젝트로 쓰지 않는다(이펙트·충돌용 보조 파트·UI 는 예외).

## 9. 테스트 (Lune)

- 스펙 위치: `tests/unit/<영역>/<이름>.spec.luau` (영역: `util`, `logic`, `project`, 또는 단계 영역). 형식은 `tests/framework.luau` 머리말 참고(`t.describe / t.test / t.expect / t.load`).
- 순수 모듈마다 스펙 필수: 정상 경로 + 경계값 + 오류 경로. 사양에 적힌 규칙은 **사양 문장 그대로 테스트 이름**으로 옮긴다(예: "군대와 민간인 상한은 (최대인원-괴수상한)/2").
- 시간·난수·저장소는 주입해서 결정적으로 테스트한다(가짜 시계, `Rng.new(시드)`, 가짜 DataStore).
- 정적 검사 테스트(파일을 읽어서 규칙 검사)도 환영: Config 임시값, 에셋 명세, 금지 이름 등이 이미 있다.
- **Roblox 연결부(서비스·컨트롤러·UI)는 시뮬레이션 스펙으로 시험한다(D-020)**: 실제 소스를 읽어서(`luau.load`) 가짜 Roblox 환경(Instance·GUI·Net·task·시계·Players 등)에서 그대로 실행한다. 서비스는 `tests/support/ServiceWorld.luau`(진짜 `Net` 포함)나 `tests/unit/faction/spawnservice_sim.spec.luau` 의 세계를, 클라이언트 UI 는 `tests/unit/faction/client_ui_sim.spec.luau` 의 세계를 참고해서 같은 방식으로 스펙을 붙인다(동기 구간·낡은 사건 무시·시그널 인자·Attribute 이름·화면 갱신 같은 "맞물림"을 본다). 렌더링·복제 타이밍·터치 입력은 흉내 내지 못하므로 PROGRESS.md 의 "사용자 직접 확인 목록"에 적는다.
- **맵(3b) 시험 지원**: `tests/support/MapWorld.luau`(Vector3·Region3·CFrame·Color3·Enum·CollectionService 등 불변 값 가짜), `FakeTerrain.luau`(Clear·FillBlock·WriteVoxels·CountCells·MaxExtents, 지연·실패 주입), `VoxelSim.luau`(연산 목록을 복셀 격자로 재생해 `TerrainPlan.columnDepth` 정답과 비교). `ServiceWorld`(`scheduler`·`terrain`·`services` 옵션)·`ClientWorld` 가 이들을 쓴다. 맵 스펙은 `luau.load` 로 실제 코드를 돌려 느리므로(전체 게이트 약 3.5분), 맵을 건드리지 않았다면 `lune run tests/run <필터>` 로 제외해 확인한다.
- 실행: `lune run tests/run` (필터: `lune run tests/run util/rng`, 자세히: `lune run tests/run -v`).

## 10. 검증 게이트

프로젝트 루트에서:
```
lune run scripts/check            # StyLua 검사 → Selene → 테스트 → (정적 점검) → rojo build
lune run scripts/check fix        # 먼저 StyLua 로 자동 포맷
lune run scripts/check fast       # rojo build 생략
lune run scripts/check only selene
```
- 단계 완료 조건: **모든 게이트 통과**(selene 경고 0, StyLua 포맷, 테스트, rojo build).
- 도구 경로(PATH): Rokit 이 `~/.rokit/bin` 에 설치한다. 새 터미널에는 PATH 가 자동 적용되지만, 이미 열려 있던 셸에는 없을 수 있다.
  - Bash: `export PATH="$PATH:/c/Users/jongh/.rokit/bin"`
  - PowerShell: `$env:PATH = "$env:USERPROFILE\.rokit\bin;$env:PATH"`
  - 도구는 프로젝트 폴더(rokit.toml 이 있는 곳) 안에서만 실행된다. 항상 프로젝트 루트(`C:\roblox\ProjectKaiju`)에서 실행.
- Selene 은 `roblox.yml`(생성물, git 무시)이 필요하다: 없으면 `scripts/check` 가 자동 생성한다.

## 11. 코딩 스타일

- Luau, 모든 파일 `--!strict`(테스트·스크립트는 `--!nonstrict` 허용). 들여쓰기 탭, 폭 120(StyLua 가 강제 — 직접 맞추지 말고 `check fix`).
- 이름: 모듈/타입/클래스/Config 키 `PascalCase`, 함수·지역변수 `camelCase`, 파일 안 상수 `UPPER_SNAKE`. 순수 함수는 `Module.fn(...)` 형태(메서드 `:` 는 객체 상태가 있을 때만).
- 주석은 한국어로 **왜**를 설명한다(무엇은 코드가 말한다). 공개 함수에는 한 줄 설명. 식별자는 영어.
- `wait()`, `spawn()`, `delay()`, `tick()` 금지 → `task.wait/spawn/delay/defer`, `workspace:GetServerTimeNow()`, `os.clock()`(경과 시간) 사용.
- `Instance.new(class, parent)` 의 두 번째 인자 금지(속성을 다 설정한 뒤 `.Parent` 를 마지막에 지정).
- 이벤트 연결은 해제 경로를 만든다(Janitor / `PlayerRemoving` / `Destroying`). `while true do` 루프는 종료 조건 또는 Heartbeat 구독으로.
- 예외: 외부 입력(리모트, DataStore, 사용자 데이터)은 `pcall`/검증으로 감싼다. 내부 불변식 위반은 `assert`/`error` 로 빨리 드러낸다. 오류를 삼키는 빈 `pcall` 금지(`Log.warn` 으로 남긴다).
- 로그는 `Util/Log`(`Log.info("태그", "형식", ...)`). 성능 로그는 13단계에서 전용 모듈.
- 모든 UI(`ScreenGui`)는 `ResetOnSpawn = false` 로 만든다: `Player:LoadCharacterAsync` 가 스폰마다 `PlayerGui` 를 정리하므로 기본값(true)이면 화면이 사라진다(D-019).
- 캐릭터 생성은 `SpawnService` 만 한다(`LoadCharacterAsync`). 다른 단계는 `registerSpawnProvider`/`registerCharacterProvider` 훅을 쓴다.

## 12. 단계 산출물 규칙

각 단계는 아래를 만든다:
1. 코드: `Logic/`(순수) + `Services/`·`Controllers/`(연결부) + Config 섹션 + Data 레지스트리 + Assets 섹션
2. 테스트: 순수 로직 전부
3. `docs/stages/stage-N.md`: 설계 계약(공개 API, 리모트, Attribute, Config 키, 다음 단계가 의존하는 것) + 결과 요약
4. `docs/DECISIONS.md` 에 사양의 빈틈에 대한 결정 추가(번호 이어서)
5. `PROGRESS.md` 의 "사용자 직접 확인 목록(누적)" 에 **사람만 확인 가능한 것**을 추가(로그/테스트로 확인되는 것은 넣지 않는다)
- 에이전트는 **git 명령을 실행하지 않는다**(커밋은 오케스트레이터가 한다). 다른 에이전트가 소유한 파일은 수정하지 않는다.
