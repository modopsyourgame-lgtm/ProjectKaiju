# 2a단계 설계 계약 — 데이터 저장(DataStore·세션 잠금·저장 재시도), 포인트 규칙, 상점·해금 공통 구조 [2단계 1/2]

이 문서는 2a단계 구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 원문은 `docs/SPEC.md`(수정 금지), 구조·규약은 `docs/ARCHITECTURE.md`, 결정 기록은 `docs/DECISIONS.md`(D-008 확정, D-027~D-040), 1단계 계약은 `docs/stages/stage-1.md`.
구현자는 자기 소유 파일(§12)만 수정한다. 이 문서의 시그니처·이름·값과 다르게 구현해야 한다면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
클랜(2b)은 다음 워크플로에서 만든다. 이번 단계는 프로필에 클랜 소속 필드(`ClanIds[진영]`, 기본 비어 있음)를 두고 **검증·보존만** 한다.

스캐폴딩(설계자가 이미 만들어 둠, 구현자는 읽기만): `src/shared/Config/{Data,Points,Shop}.luau`(새 섹션), `Config/{Strings,Ui,Debug,Net}.luau`(키 추가), `src/shared/Names.luau`(항목 추가), `src/shared/Data/Unlocks/{Monsters,Military,Civilian}.luau`, `src/shared/UnlockCatalog.luau`(Roblox 전용 집계), `src/shared/Logic/{ProfileSchema,DataSession,DataStoreAdapter,SaveScheduler,Catalog,Points,Shop,ShopUiState}.luau`(시그니처 스텁, `error("미구현")`), `tools/check/apinames_allow.txt`(DataStore 계열 API 사전 등재).
스텁의 **함수 시그니처와 export type 은 계약**이다. 본문만 채운다(`_` 접두어 인자는 구현 시 `_` 를 뗀다). 스텁 주석에 적힌 규칙(검사 순서, 반환 형식, 오류 처리)도 계약이다.

---

## 1. 범위

### 사양 문장(원문 인용)
- "포인트(계정에 영구 저장, DataStore + 세션 잠금 + 저장 재시도)"
- "괴수: 인간을 처치하면 포인트를 얻는다. 군대와 민간인: 적에게 준 데미지에 비례해 포인트를 얻는다."
- "포인트, 해금, 괴수별 업그레이드, 클랜 소속은 서버를 나가도 유지된다."
- (클랜) "플레이어는 진영마다 클랜을 따로 설정할 수 있다 … 현재 진영의 클랜이 자동으로 적용된다." → 이번 단계는 필드만.
- (괴수) "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매한다." / "업그레이드 3종(최대 체력, 감지 범위, 재생력)은 괴수마다 따로 사고 따로 저장한다. 다른 괴수로 승계되지 않는다."
- (군대) "포인트 해금(영구): 전차, 전투기, 헬리콥터, 미사일 발사기, 구축함, 전함, 항공모함."
- (민간인) "포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다." (무기·민간 차량·개조 부품)
- 공통: "서버 권한: 데미지, 포인트, 해금, 구매, 건설, 소환, 개조는 서버에서만 확정한다." / StreamingEnabled / PC·모바일.
- 단계 2: "데이터 저장, 포인트 규칙, 상점·해금 공통 구조, 클랜" 중 앞의 셋.

### 이번 단계에서 하는 것
1. DataStore 저장(세션 잠금, 저장 재시도, 주기·우선·해제·종료 저장), 프로필 스키마·마이그레이션·손상 보존
2. 포인트 적립 규칙(`Logic/Points`)과 서버 전용 지급 창구(`PointsService.awardKill/awardDamage`)
3. 상점·해금 공통 구조: 상품 카탈로그(`Data/Unlocks` + `UnlockCatalog`), 구매·괴수 업그레이드(`Logic/Shop`, `ShopService`), 해금 조회 계약
4. 클라이언트: 프로필 보기 수신(`DataController`), 상점 패널(`ShopController` + `Ui/ShopView`), 포인트 HUD(`Ui/PointsHudView`)
5. 테스트 지원: `FakeDataStore`, `ServiceWorld` 확장

### 이번 단계에서 하지 않는 것 (훅·계약만 둔다)
- 클랜 자체(2b): 프로필 `ClanIds` 필드의 검증·보존만. `RelationService.setClanResolver` 주입, 클랜 DataStore·MessagingService 는 2b.
- 전투·무기 카탈로그(4): `awardKill/awardDamage` 를 **호출하는** 쪽은 4·5단계. 민간인용 무기 상품은 4단계가 `Data/Unlocks/Civilian.luau` 에 `Kind = "Weapon"` 데이터만 추가.
- 괴수 업그레이드의 **능력치 효과**(5): 이번엔 레벨 저장·구매·조회(`ShopService.getUpgradeLevel`)만. 레벨당 효과 수치는 5단계가 `Config.Monster` 에 정의.
- 소환·꺼내 쓰기(6~7, 10): `ShopService.isUnlocked` 로 게이트할 수 있게 계약만. 파밍 아이템(10)은 저장하지 않는다.
- 3D 디자인: 상점·HUD 는 코드로 만든 평면 UI 뿐(모델·에셋 없음). 이번 단계는 `Assets` 섹션을 추가하지 않는다.
- 진영·스폰 상태 저장(저장 안 함 — 접속할 때마다 진영을 다시 고른다).

---

## 2. 모듈 표

| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `src/shared/Config/Data.luau` | 순수(Config) | 저장소 이름·주기·잠금·재시도·크기 한도 | 설계자 |
| `src/shared/Config/Points.luau` | 순수(Config) | 적립 배율·고정 보상·잔액 상한 | 설계자 |
| `src/shared/Config/Shop.luau` | 순수(Config) | 가격표, 업그레이드 곡선, 진영 구매 토글 | 설계자 |
| `src/shared/Config/{Strings,Ui,Debug,Net}.luau` | 순수(Config) | 한국어 문자열, 상점·HUD 배치·크기, `StudioStartPoints`, 요청 제한 | 설계자 |
| `src/shared/Data/Unlocks/{Monsters,Military,Civilian}.luau` | 순수(Data) | 상품 20종(식별자·진영·종류·기본 해금·가격 키·문자열 키) | 설계자 |
| `src/shared/UnlockCatalog.luau` | Roblox(공용) | 섹션 집계 + `Catalog.build` 검증 + 동결 | 설계자 |
| `src/shared/Logic/Catalog.luau` | 순수 | 상품 섹션 검증·색인, 조회 | logic-shop |
| `src/shared/Logic/Points.luau` | 순수 | 적립 규칙(배율, 보상, 소수 누적) | logic-shop |
| `src/shared/Logic/Shop.luau` | 순수 | 구매·업그레이드·해금 조회·비용 | logic-shop |
| `src/shared/Logic/ShopUiState.luau` | 순수 | 상점 행 상태·천 단위 표기·메시지·HUD 문자열 | logic-shop |
| `src/shared/Logic/ProfileSchema.luau` | 순수 | 프로필 모양·sanitize·migrate·직렬화 검사·크기 추정·클라이언트 보기 | logic-data |
| `src/shared/Logic/DataSession.luau` | 순수 | 세션 잠금·불러오기·저장·해제·재시도 규칙(주입 의존) | logic-data |
| `src/shared/Logic/DataStoreAdapter.luau` | 순수 | GlobalDataStore 모양 객체 → 어댑터, 동시 요청 제한, 메모리 저장소 | logic-data |
| `src/shared/Logic/SaveScheduler.luau` | 순수 | 주기·우선 저장 합치기·쓰기 간격 | logic-data |
| `tests/support/FakeDataStore.luau` | 시험 지원 | 가짜 DataStore(서버 여러 대 공유·오류/스로틀/지연 주입·호출 기록) | test-support |
| `tests/support/ServiceWorld.luau` | 시험 지원 | 가짜 Roblox 세계 확장(DataStoreService 등) | test-support |
| `src/server/Services/DataService.luau` | Roblox(서버) | 불러오기·자동 저장·해제·종료 저장·Kick, 변경 창구 | server-data |
| `src/server/Services/ProfileSyncService.luau` | Roblox(서버) | 본인에게만 프로필 보기 전송 | server-data |
| `src/server/Services/PointsService.luau` | Roblox(서버) | 지급 창구, 소수 누적 메모리, Studio 시작 포인트 | server-economy |
| `src/server/Services/ShopService.luau` | Roblox(서버) | 구매·업그레이드 리모트, 해금·레벨 조회 계약 | server-economy |
| `src/client/Controllers/DataController.luau` | Roblox(클라이언트) | 프로필 보기 보관·시그널 | client-shop |
| `src/client/Controllers/ShopController.luau` | Roblox(클라이언트) | 상점·HUD 상태 계산 → View, 구매 요청 | client-shop |
| `src/client/Ui/ShopView.luau`, `Ui/PointsHudView.luau` | Roblox(클라이언트) | ScreenGui 를 코드로 생성·갱신 | client-shop |

서비스끼리 `require` 하지 않는다(`ctx.Services.<이름>`, `Init` 이후에만 호출; 시그널 필드는 모듈 로드 시 생성하므로 `Init` 에서 `:Connect` 가능).

---

## 3. 공개 API

공통: 순수 모듈은 `--!strict`, `require` 금지, Roblox 전역 금지, 입력 테이블 변경 금지(명시된 `mutate` 대상 제외). 외부 입력(리모트 값, 저장소에서 읽은 값)이 이상하면 오류를 던지지 않고 결과 코드로 돌려준다. 내부 불변식 위반만 `error`. 시각: 저장 시계는 **epoch 초**(`os.time()`), 게임 시계는 `workspace:GetServerTimeNow()`.

### 3.1 상품 카탈로그 — `Data/Unlocks` + `Logic/Catalog` + `UnlockCatalog`
- 섹션 파일 3개(`Monsters`, `Military`, `Civilian`)가 `{ [상품ID] = ItemDef }` 를 반환(순수 데이터). 후속 단계는 파일에 항목만 추가(예: 4단계 `Kind = "Weapon"`).
- 상품 20종과 ID 는 `Names.Item`(스캐폴딩에 있음). 기본 해금 = `Bio_*_T1` 3종뿐.
- `ItemDef` = `{ Kind, Faction, DefaultUnlocked, PriceKey?, StringKey, Sort, Family?, Habitat?, Tier? }` (타입은 `Logic/Catalog.luau`). `Kind ∈ Monster | Vehicle | Aircraft | Ship | Mod | Weapon`.
- `Catalog.build(sections, registry, prices) → (Catalog?, reason?)`: 검증 규칙은 스텁 머리말. `UnlockCatalog` 는 실패 시 `error` 로 부팅 로그에 드러난다. 결과(`Items`, `Order`, `ByFaction`)는 얼려서 서버·클라이언트가 공유한다.
- `Catalog.get/has/listForFaction/listMonsters/defaultUnlocked`: 외부 값(문자열 아님 등)은 nil/false/빈 배열(오류 아님).

### 3.2 `Logic/ProfileSchema`
프로필 모양(전부 JSON 직렬화 가능):
```
Profile = { Version = 1, Points = 0, Unlocked = { [id] = true }, MonsterUpgrades = { [괴수ID] = { [업그레이드ID] = 레벨 } },
            ClanIds = { [진영] = 클랜ID }, Stats = { Sessions, FirstJoinAt, LastSeenAt, PointsEarned, PointsSpent }, Recovered = { [경로] = 원본 } }
```
| 함수 | 규칙(자세한 것은 스텁 머리말) |
|---|---|
| `new(now)` | 기본 프로필 |
| `migrate(raw, steps?, target?)` | `Version = n → Steps[n]` 을 목표 버전까지 순서대로. 입력 불변. `Steps[0]` = Version 없는 옛 데이터 → 1. 빠진 단계는 `error`. 새 버전 데이터는 실행 안 함 |
| `sanitize(raw, opts)` | 항상 새 Profile + Report. **보존 원칙(D-032)**: 알 수 없는 최상위 필드·알 수 없는 상품/괴수/진영 ID 는 올바른 형식이면 보존, 알려진 필드의 손상값은 안전한 값으로 대체하고 원본을 `Recovered` 에 보존(개수·크기 상한), 미래 버전 데이터는 다운그레이드하지 않음. 오류를 던지지 않음 |
| `isSerializable(v)` / `estimateSize(v)` | JSON 직렬화 가능성(배열 구멍·정수 키 맵·혼합 키·함수·NaN·무한대·순환 거부), 크기 추정(실제보다 작게 잡지 않음) |
| `creditPoints / spendPoints / ensureMinPoints` | 프로필 포인트의 **유일한 수정 함수**(서비스가 필드를 직접 대입하지 않는다). 정수만, `MaxBalance` 로 잘라 냄, `NaN·음수·무한대` 거부 |
| `clientView(profile, seq)` / `mergeClientView(cur, incoming)` | 클라이언트 보기(깊은 복사)와 `Seq` 병합(`FactionUiState.mergeSnapshot` 과 같은 규약: 무시하면 `current` 를 같은 테이블로 반환) |

### 3.3 `Logic/DataSession` — 세션 잠금·저장 규칙 (핵심)
저장소 어댑터·시계·sleep·난수·Config·스키마를 전부 인자(`Deps`)로 받는다. 상세 계약은 스텁 머리말(레코드 봉투, 변환 함수 규칙, 상태, 각 메서드의 시도 루프). 요점:

- **레코드 봉투**: `{ Format = 1, Rev, Profile, Lock = { JobId, SessionId, RefreshedAt } | nil, SavedAt }`. 잠금은 **세션(GUID) 단위**(같은 서버·같은 플레이어의 재접속도 구분), 낡은 서버의 덮어쓰기는 `Rev` 불일치로 막는다.
- **불러오기** `session:load()`: `Adapter.update(key, decideLoad 변환, userIds)`. 결정 = 비어 있음(`New`) / 내 잠금·무잠금(`Acquired`) / 오래된 잠금 탈취(`Stole`, `Now - RefreshedAt > LockTimeout`) / 다른 세션의 신선한 잠금(`Locked` → `LockRetryInterval` 대기 후 재시도, `LoadMaxWait` 초과 시 `Locked` 로 실패). 일시 오류는 `MaxRetries` 까지 백오프+지터, `ApiDisabled`·`Fatal` 은 즉시 중단. `ShouldCancel()`(로딩 중 이탈)이면 `Cancelled`(이미 잠금을 얻었다면 해제).
- **저장** `session:save(snapshot)`: `Loaded` 상태에서만. `decideSave` 가 `LockLost`(다른 세션의 잠금 또는 `Rev` 불일치)이면 상태를 `LockLost` 로 바꾸고 이후 어떤 쓰기도 하지 않는다(호출자가 Kick). 크기 초과 `TooLarge`, 직렬화 불가 `Invalid` 는 쓰지 않는다.
- **해제** `session:release(snapshot, opts?)`: 마지막 프로필 + `Lock = nil`. 이중 해제 무해(`Skipped`). 진행 중인 저장을 `BusyPollInterval` 로 기다림 — 단 `release` 가 불리는 순간 그 저장은 재시도(대기 포함)를 멈추고 `Superseded` 로 끝나므로 쓰기 호출 하나만 기다리면 되고(최대 `ReleaseBusyWait`), 해제가 더 새 스냅샷을 쓴다. `opts.Deadline` 지나면 `Timeout`. 스냅샷이 `TooLarge`/`Invalid` 여도 프로필은 쓰지 않고 잠금만 푼다(결과는 거부 코드 그대로, 상태 `Released`).
- **응답 유실**: 쓰기가 저장소에 반영됐는데 응답만 오류일 수 있다. 저장·해제는 "내 SessionId 의 잠금(해제면 잠금 없음)을 단 `Rev == 내 Rev + 1`"을 내가 쓴 것으로 알아본다 — 같은 호출 안의 재시도면 성공으로 치고, 앞선 호출의 마지막 시도가 유실된 것이면(재시도 소진 `StoreError` 뒤 다음 저장·해제) 그 `Rev` 를 이어받아 이번 스냅샷을 쓴다(`LockLost` 로 오판해 Kick 하지 않는다).
- **불러오기 실패·`LockLost`·`Released` 에서는 절대 쓰지 않는다**(기존 데이터를 기본값으로 덮어쓰기 금지, D-031). 유일한 예외 `abandon()`: 내 세션이 잠금을 보유한 것으로 **확인될 때만** `Lock` 만 지운다(프로필 데이터는 그대로).
- 변환 함수는 yield·오류 없음, 여러 번 불려도 부작용 없음, 현재 값을 변경하지 않음. `decideLoad/decideSave/decideUnlock` 은 순수 함수로 export 해서 저장소 없이도 시험한다.
- `classifyError(err)`: `Throttle`(`Throttled`·`queue`·301~306) / `ApiDisabled`(`StudioAccessToApisNotAllowed`·`must publish`·403) / `Fatal`(101~107) / `Transient`(그 밖의 모든 것). `retryDelay(cfg, kind, attempt, random)`: 지수 백오프 + `RetryJitter`.

### 3.4 `Logic/DataStoreAdapter`
- `wrap(globalStore) → Adapter{update, get}`: `UpdateAsync` 래퍼. 변환 함수의 **마지막 호출 결과를 직접 기록**(취소 시 `UpdateAsync` 의 반환값이 문서에 없다 → D-039). 기존 `keyInfo:GetUserIds()/GetMetadata()` 를 합쳐서 돌려준다(문서: 안 돌려주면 지워진다). `pcall` 로 감싸 `(ok, 값/오류)`.
- `limit(adapter, maxConcurrent, sleep, pollInterval)`: 동시 호출 수 제한(`Config.Data.MaxConcurrentRequests` = 20 < 큐 30).
- `memory()`: GlobalDataStore 모양의 메모리 저장소(Studio 대체용 · `UpdateAsync/GetAsync/SetAsync/RemoveAsync`).

### 3.5 `Logic/SaveScheduler`
`new/markDirty/requestPriority/decide/onWriteStarted/onWriteFinished`(스텁 머리말). 주기 저장은 변경이 없어도 `AutoSaveInterval` 마다(잠금 갱신 겸용), 우선 저장은 `PriorityCoalesceDelay` 동안 합치고, 어떤 저장이든 `MinWriteInterval` 보다 자주 쓰지 않는다. 해제·종료 저장은 거치지 않는다.

### 3.6 `Logic/Points` + `PointsService`
- 순수: `sanitizeAmount`, `multiplier`, `killReward`, `damageReward`, `accumulate`(스텁 머리말). 적립 대상 = `isEnemy` 가 true 인 쌍(괴수↔인간). 인간↔인간은 `Config.Points.NonEnemyMultiplier`(기본 0, D-008). 소수 이하는 `carry` 로 누적해 정수 단위로 지급, 잔여분은 저장하지 않는다.
- 서버 `PointsService`(Priority 40):
```lua
PointsService.awardKill(killer: Player, victim: Player): number          -- 지급한 정수 포인트(0 이상). 괴수가 인간을 처치했을 때 4·5단계가 호출
PointsService.awardDamage(attacker: Player, victim: Player, effectiveDamage: number): number  -- 유효 데미지(남은 체력을 넘는 과잉분 제외)
PointsService.getPoints(player: Player): number?                          -- 프로필 미로드면 nil
```
  - 인자 검증: `attacker`/`victim` 이 `Player` 인스턴스이고 서로 다르며 접속 중(`Parent == Players`), `effectiveDamage` 는 `Points.sanitizeAmount`. 이상하면 0 반환(오류 아님).
  - 진영은 `FactionService.getFaction`, 적 판정은 `RelationService.isEnemy(attacker, victim)`.
  - 프로필 미로드(`DataService.getState ~= Loaded`)면 **지급을 무시하고 `Log.debug` 만**(D-037), carry 도 쌓지 않는다.
  - 변경은 `DataService.mutate(player, fn, { Reason = "Points", Priority = false, Transactional = false })` 안에서 `Schema.creditPoints` 로만 한다. 우선 저장하지 않는다(주기 저장).
  - Studio 시작 포인트: `RunService:IsStudio()` 이고 `Config.Debug.StudioStartPoints > 0` 이면 `ProfileLoaded` 에서 `Schema.ensureMinPoints`. 라이브에서는 절대 지급하지 않는다.
  - `ProfileReleasing`/`PlayerRemoving` 에서 그 플레이어의 carry 를 지운다.

### 3.7 `Logic/Shop` + `ShopService`
- 순수: `Shop.Code`(`Ok NotFound AlreadyOwned NotEnough WrongFaction MaxLevel NotLoaded NotUnlocked Invalid Busy`), `isUnlocked`, `getUpgradeLevel`, `upgradeCost`, `purchase`, `upgrade`(검사 순서·반환 형식은 스텁 머리말). **모든 검사를 먼저 하고 통과했을 때만 프로필을 바꾼다**(실패 코드는 프로필을 전혀 바꾸지 않는다). 업그레이드는 괴수별로 따로 저장되고 다른 괴수로 승계되지 않는다. 업그레이드 레벨 읽기는 최대 레벨로 잘라 돌려준다.
- 서버 `ShopService`(Priority 45):
```lua
ShopService.UnlockChanged: Signal    -- :Connect(function(player: Player, itemId: string) end)               구매 성공 직후(프로필 갱신 뒤)
ShopService.UpgradeChanged: Signal   -- :Connect(function(player: Player, monsterId: string, upgradeId: string, newLevel: number) end)
ShopService.isUnlocked(player: Player, itemId: string): boolean            -- 기본 해금은 로드 전에도 true, 그 외는 로드 후 프로필 기준. 카탈로그에 없으면 false
ShopService.getUpgradeLevel(player: Player, monsterId: string, upgradeId: string): number   -- 미로드·모르는 ID 는 0, 최대 레벨 이내
ShopService.purchase(player: Player, itemId: string): (boolean, string)      -- 리모트 핸들러가 부르는 같은 경로: (ok, code)
ShopService.upgrade(player: Player, monsterId: string, upgradeId: string): (boolean, string)
```
  - 구매·업그레이드는 **하나의 동기 구간**(yield 없음): `DataService.mutate(player, function(profile) return Shop.purchase(env, profile, faction, itemId) end, { Priority = true, Reason = "Purchase", Transactional = true })`. 같은 틱에 같은 상품을 두 번 요청해도 한 번만 성공(두 번째는 `AlreadyOwned`/`NotEnough`), 이중 차감·이중 해금 없음.
  - 프로필 미로드면 `(false, "NotLoaded")`. 진영은 `FactionService.getFaction(player)`. 가격·진영·레벨 상한은 전부 `Config.Shop`/`UnlockCatalog` 에서 읽는다.
  - 구매 성공 로그: `Log.info("Shop", "%s 구매 %s (%d P)")`.

### 3.8 `Logic/ShopUiState`
`formatThousands`, `pointsHudText`, `messageFor`, `itemRowState`, `compute`(스텁 머리말에 ViewModel 전체 모양). 행 상태: `Owned`(해금됨) / `Available`(구매 가능) / `Short`(포인트 부족) / `Locked`(잠김). 업그레이드 행 상태: `Locked`(괴수 미해금) / `Maxed` / `Available` / `Short`. 규칙은 서버 판정(`Logic/Shop`)과 같은 결과여야 한다(일관성 스펙이 두 모듈을 함께 불러 검사). 서버 값은 표시용이고 확정은 서버가 다시 검증한다.

### 3.9 `DataService` (서버, Priority 10)
```lua
DataService.State = { None = "None", Loading = "Loading", Loaded = "Loaded", Failed = "Failed", Released = "Released" }
DataService.ProfileLoaded: Signal     -- :Connect(function(player: Player, info: { WasNew: boolean, Stole: boolean, Sessions: number }) end)  불러오기 성공 직후(상태 Loaded)
DataService.ProfileChanged: Signal    -- :Connect(function(player: Player, reason: string) end)       mutate 가 changed == true 로 끝난 직후
DataService.ProfileReleasing: Signal  -- :Connect(function(player: Player) end)                        해제 저장 직전(상태를 바꾸기 전). 핸들러는 yield 하기 전에 mutate 를 끝낼 것
DataService.LoadFailed: Signal        -- :Connect(function(player: Player, code: string) end)         불러오기 최종 실패(Kick 직전)
DataService.getState(player: Player): string
DataService.isLoaded(player: Player): boolean
DataService.mutate(player: Player, fn: (profile: Profile) -> (boolean, ...any), opts: { Reason: string?, Priority: boolean?, Transactional: boolean? }?): (boolean, ...any)
DataService.query(player: Player, fn: (profile: Profile) -> any): (boolean, any)
DataService.getProfileCopy(player: Player): Profile?
DataService.requestSave(player: Player)        -- 우선 저장 요청(Dirty 일 때만 효과)
DataService.saveNow(player: Player): any?      -- 스케줄러를 무시하고 즉시 저장(yield). 시험·운영용
DataService.getStoreMode(): string             -- "Pending" | "DataStore" | "Memory"
```
- **`mutate` 가 프로필을 바꾸는 유일한 창구다**(D-030). 상태가 `Loaded` 가 아니면 `(false, "NotLoaded")`. `fn` 은 **yield 하지 않는다**(동기 구간). 실행 중 다시 `mutate` 를 부르면(중첩) `(false, "Busy")`. `fn` 이 오류를 던지면 `Transactional == true`(기본)일 때 프로필을 깊은 복사본으로 되돌리고 `(false, "Error")` + `Log.error`. `fn` 은 `(changed: boolean, ...)` 를 반환해야 하고 `mutate` 는 `(true, changed, ...)` 를 돌려준다. `changed == true` 면 스케줄러에 dirty 표시(`Priority` 면 우선 저장 요청), `ProfileChanged:Fire(player, reason or "Mutate")`.
- `query` 의 `fn` 은 **읽기만** 하고 결과로 프로필 내부 테이블을 돌려주지 않는다(스칼라나 새 테이블만). 상태가 `Loaded` 가 아니면 `(false, nil)`. `getProfileCopy` 는 깊은 복사본(변경해도 저장되지 않음).
- 프로필을 직접 수정하는 다른 서비스는 없다 — `tests/unit/data/profile_write_window.spec`(정적 스펙)이 `Services/*` 에서 `profile.필드 = …` 대입, `table.insert(profile…)` 같은 패턴과 `DataStoreService` 직접 사용을 검사한다(DataService 만 허용).
- 저장 방식과 수명주기는 §7.

### 3.10 `ProfileSyncService` (서버, Priority 12) — 본인에게만 프로필 보기 전송
- `Net.func(Names.Remote.DataGetProfile)`: 호출한 본인의 `ClientView` 또는 nil(로드 전·실패). `Net.event(Names.Remote.DataProfileChanged)` 는 `Init` 에서 미리 만든다(클라이언트가 `WaitForChild` 로 기다린다).
- `DataService.ProfileLoaded`/`ProfileChanged` 를 구독해 그 플레이어를 dirty 로 표시하고, `Heartbeat` 에서 `ClientSyncInterval` 마다 dirty 플레이어에게 `Net.fireClient(DataProfileChanged, player, view)`(본인에게만. `Seq` 는 플레이어별로 전송마다 1 증가). Player Attribute·`FireAllClients` 로 복제하지 **않는다**(다른 플레이어에게 보인다, D-035).

### 3.11 클라이언트 `DataController` (Priority 10)
```lua
DataController.ProfileChanged: Signal        -- :Connect(function(view: ClientView) end)  새 보기를 채택했을 때
DataController.getProfile(): ClientView?      -- 아직 못 받았으면 nil. 읽기 전용(변경 금지)
```
`Start` 에서 `Net.onClientEvent(DataProfileChanged)` 를 먼저 구독하고 `Net.invokeServer(DataGetProfile)` 로 조회한다(nil·오류면 `Config.Ui.Shop.ProfileRetrySeconds` 뒤 재시도, 그 사이 이벤트가 먼저 와서 값이 채워졌으면 중단). `ProfileSchema.mergeClientView` 로 `Seq` 가 더 큰 것만 채택한다.

### 3.12 클라이언트 `ShopController` (Priority 60) + `Ui/ShopView` + `Ui/PointsHudView`
- 컨트롤러가 `ctx.Controllers.DataController` 에서 프로필 보기를, Player Attribute `Faction` 에서 내 진영을 읽어 `ShopUiState.compute` 로 ViewModel 을 만들고 View 에 그리게 한다. 갱신은 이벤트가 있을 때만(변경은 `task.defer` 로 합침).
- View(`ShopView.new(options)`, `:Render(viewModel)`, `:SetMessage(text)`, `:SetBusy(busy)`, `:SetOpen(open)`, `:Destroy()`, 시그널 `PurchaseRequested(itemId)`, `UpgradeRequested(monsterId, upgradeId)`, `OpenRequested()`, `CloseRequested()`)와 `PointsHudView.new(options)`, `:Render(text)`, `:Destroy()` 는 같은 패키지 안의 약속이다(조정 가능).
- 구매 요청: `Net.invokeServer(Names.Remote.ShopPurchase, itemId)` → `(ok, code)`. 첫 반환값이 nil(서버 호출 제한 — 응답 없음)이거나 호출 오류면 `code = "Throttled"`. `View:SetMessage(ShopUiState.messageFor(Strings, code))`(`MessageClearSeconds` 뒤 비움). 요청 중 버튼 잠금. 서버 값은 신뢰한다(표시 전용).
- **배치(겹침 방지, `Config.Ui.PointsHud/Shop` 주석 참고)**: 포인트 HUD 와 '상점' 열기 버튼은 **화면 왼쪽 가운데**(세로 위치 `PointsHud.AnchorY`)에 위아래로 쌓는다. 위쪽 가운데는 1단계 '진영 변경'+카운트다운, 우상단은 Roblox 기본 플레이어 목록, 좌상단은 메뉴·채팅, 모바일 좌하단은 이동 스틱·우하단은 점프, 아래 가운데는 핫바다. 상점 패널은 가운데에 열고(막 `Backdrop` 포함, 바깥 누르면 닫힘) 화면보다 크면 스크롤. `Shop.DisplayOrder`(45)는 포인트 HUD(40)보다 위, 진영 선택(50)보다 **아래**다(진영 선택 모달 막 위로 '상점' 열기 버튼이 뚫고 나와 눌리지 않게). 모든 `ScreenGui` 는 `ResetOnSpawn = false`, `ScreenInsets = CoreUISafeInsets`, `DisplayOrder = Config.Ui.*.DisplayOrder`. `UIScale` 은 `FactionSelectView` 선례대로(모바일 판정 = 터치 가능 + 키보드 없음 → `Config.Platform.Mobile.UiScale`) 하고, 화면 크기에 정확히 맞춘 투명 틀(`1/배율`)에 요소를 둬서 위치 계산에 배율을 섞지 않는다. 터치 버튼은 `Config.Ui.Shop` 의 크기 이상(구매 버튼 150×64, 행 100px). 입력은 전부 `TextButton.Activated`. 수치는 전부 `Config.Ui` 에서(코드에 두지 않음).

---

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)

| 섹션 | 키 | 값 | 의미 |
|---|---|---|---|
| `Data` | `StoreName` `StudioStoreSuffix` `KeyPrefix` `ProbeKey` | "PlayerData" "_Studio" "User_" "__StudioProbe" | 저장소 이름(Studio 는 접미사로 분리)·키 접두사·Studio API 접근 프로브 키 |
| | `MaxKeyLength` `MaxValueBytes` `MaxKickMessageBytes` | 50 / 4194304 / 500 | Roblox 한도(고정값) |
| | `AutoSaveInterval` `SchedulerTick` `MinWriteInterval` `PriorityCoalesceDelay` | 60 / 1 / 6 / 1.5 | 주기 저장(잠금 갱신 겸용), 스케줄러 점검 간격, 같은 키 최소 쓰기 간격, 우선 저장 합치기 |
| | `LockTimeout` `LockRetryInterval` `LoadMaxWait` | 150 / 3 / 45 | 오래된 잠금 기준, 잠금 대기 재시도 간격, 불러오기 최대 대기 |
| | `MaxRetries` `RetryBaseDelay` `RetryMaxDelay` `RetryJitter` `ThrottleBaseDelay` `ThrottleMaxDelay` | 5 / 1 / 16 / 0.25 / 7 / 30 | 일시 오류·스로틀 재시도 |
| | `MaxConcurrentRequests` | 20 | 동시 저장소 요청 상한(공식 큐 30) |
| | `BusyPollInterval` `ReleaseBusyWait` `BindToCloseBudget` | 0.25 / 15 / 25 | 해제·종료 |
| | `ClientSyncInterval` | 0.5 | 클라이언트 보기 전송 합치기 |
| | `MaxProfileBytes` `MaxRecoveredEntries` `MaxRecoveredBytes` | 3000000 / 10 / 2048 | 크기·보존 한도 |
| | `StudioMemoryFallback` | true | Studio 한정 메모리 대체 |
| `Points` | `MaxBalance` `KillReward[진영]` `DamageRate[진영]` `NonEnemyMultiplier` `MaxDamagePerAward` | 1e9 / 괴수 100 / 군·민 0.05 / **0** / 100000 | 적립(D-008 확정) |
| `Shop` | `AllowCrossFactionPurchase` `ShowOtherFactionRows` | false / false | 타 진영 구매·표시 토글 |
| | `Prices[상품ID]` | 17종 | 포인트 가격(기본 해금 상품은 가격 없음) |
| | `UpgradeOrder` `Upgrades[ID] = {MaxLevel, BaseCost, CostGrowth}` | 3종 | 괴수 업그레이드 곡선 |
| `Debug` | `StudioStartPoints` | 100000 | Studio 에서만 시작 포인트 |
| `Strings` | `Data.Kick*` `Points` `Shop` `Shop.Result` `Items` `Upgrade` | 한국어 | UI·Kick 문구 |
| `Ui` | `PointsHud.*`, `Shop.*` | 크기·위치·색 | 배치(왼쪽 가운데) |
| `Net` | `RateLimitOverrides["Shop.Purchase" / "Shop.Upgrade" / "Data.GetProfile"]` | 2/4, 2/4, 1/3 | 요청 제한 |

- 수치를 코드에 쓰지 않는다(0·1·-1·배열 인덱스 제외). 새 Config 키가 필요하면 직접 추가하지 말고 요청 사항으로 보고한다(스캐폴딩은 설계자 소유).
- 관계(스펙이 검사): `LockTimeout > 2 × AutoSaveInterval`, `BindToCloseBudget < 30`, `MaxProfileBytes < MaxValueBytes`, `MaxConcurrentRequests < 30`, `StoreName .. StudioStoreSuffix` 길이 ≤ 50, `KeyPrefix .. 20자리 숫자` ≤ 50, `Kick` 문구 ≤ 500 바이트(전부 `Strings.Data.*`).

## 5. Names (이미 `src/shared/Names.luau` 에 추가됨)

| 구분 | 이름 | 값 | 설명 |
|---|---|---|---|
| `Remote` | `ShopPurchase` | `"Shop.Purchase"` | RemoteFunction C→S |
| `Remote` | `ShopUpgrade` | `"Shop.Upgrade"` | RemoteFunction C→S |
| `Remote` | `DataGetProfile` | `"Data.GetProfile"` | RemoteFunction C→S |
| `Remote` | `DataProfileChanged` | `"Data.ProfileChanged"` | RemoteEvent S→본인 클라이언트만 |
| `Item` | 상품 ID 20종 | 키 = 값 | `Bio_Land_T1` … `Mod_Camo`(§3.1). 후속 단계의 소환 게이트·Assets 가 사용 |
| `Upgrade` | `MaxHealth` `DetectionRange` `Regen` | 키 = 값 | 업그레이드 식별자 |
| `Attr` | (추가 없음) | — | **포인트·해금·업그레이드는 Attribute 로 복제하지 않는다**(다른 플레이어에게 보임) |

`Names.luau` 는 공용 파일이다. 새 이름이 꼭 필요하면 자기 항목만 `Edit` 로 추가해도 된다(기존 값 변경 금지).

## 6. 리모트 프로토콜

| 이름 | 종류·방향 | 인자 | 반환/페이로드 | 서버 검증 |
|---|---|---|---|---|
| `Shop.Purchase` | RemoteFunction, C→S | `itemId: string` | `(ok: boolean, code: string)`. `code` ∈ `Shop.Code`. 레이트 리밋에 걸리면 응답 없이 **nil** | `Net` 레이트 리밋(2/s, 버스트 4) → `Validate.string(itemId, Catalog.MAX_ID_LENGTH, 1)` 아니면 `(false, "Invalid")` → 진영(`FactionService.getFaction`) → `DataService.mutate` 안에서 `Shop.purchase`. 클라이언트가 보내는 값은 상품 ID 문자열뿐(가격·진영·레벨은 서버가 읽는다) |
| `Shop.Upgrade` | RemoteFunction, C→S | `monsterId: string, upgradeId: string` | 같음 | 같음(+ `upgradeId` 문자열 검증, 길이는 `Catalog.MAX_ID_LENGTH`) |
| `Data.GetProfile` | RemoteFunction, C→S | 없음 | `ClientView` 또는 nil | 레이트 리밋(1/s, 버스트 3). 인자 무시. 호출자 본인의 것만 반환 |
| `Data.ProfileChanged` | RemoteEvent, S→본인 | `ClientView` | — | 서버만 발화, `ClientSyncInterval` 로 합쳐서, **본인에게만**(`FireClient`) |

`ClientView` 형식: `{ Seq: number, Points: number, Unlocked: {[id]: true}, MonsterUpgrades: {[괴수ID]: {[업그레이드ID]: 레벨}}, ClanIds: {[진영]: 클랜ID} }`. 클라이언트는 `Seq` 가 더 큰 것만 채택한다(순서 뒤바뀜 대응).

## 7. 수명주기·Priority

| 이름 | Priority | Init(대기 금지) | Start |
|---|---|---|---|
| `DataService` | 10 | 시그널 생성(로드 시), `Players.PlayerAdded/PlayerRemoving` 연결, `Heartbeat` 스케줄러 연결, `game:BindToClose` 등록, 저장소 이름·키 길이 검증(`assert`) | DataStore 준비(Studio 라면 API 접근 프로브), 이미 접속한 `Players:GetPlayers()` 전부 불러오기 시작 |
| `ProfileSyncService` | 12 | 리모트 2개 연결/생성, `DataService` 시그널 구독, `Heartbeat` 연결 | (없음) |
| `FactionService`/`RelationService`/`SpawnService` | 20/25/30 | (1단계 그대로) | |
| `PointsService` | 40 | `DataService.ProfileLoaded/ProfileReleasing` 구독, `PlayerRemoving` | (없음) |
| `ShopService` | 45 | 시그널 생성(로드 시), `Net.onServerInvoke` 2개 연결 | (없음) |
| `DataController` | 10 | 시그널 생성 | 이벤트 구독 + 조회 재시도 |
| `ShopController` | 60 | View 생성(PlayerGui 가 이미 있으면; 없으면 `Start` 가 대기해서 생성), 입력·Attribute 연결 | 프로필 동기화 대기 |

### DataService 동작(구현자 필독)
1. **저장소 준비(Start)**: 이름 = `Config.Data.StoreName .. (IsStudio and StudioStoreSuffix or "")`. 어댑터 = `DataStoreAdapter.limit(DataStoreAdapter.wrap(DataStoreService:GetDataStore(이름)), MaxConcurrentRequests, task.wait, BusyPollInterval)`. **Studio 에서만**(`RunService:IsStudio()`) `adapter.get(ProbeKey)` 프로브가 `ApiDisabled`(`classifyError`)로 실패하고 `StudioMemoryFallback` 이면 `DataStoreAdapter.memory()` 를 감싼 어댑터로 대체하고 한국어 경고 로그(Studio 의 'Enable Studio Access to API Services' 안내). **라이브에서는 어떤 경우에도 대체하지 않는다**(프로브 자체를 하지 않는다 — 실패는 불러오기 실패 → Kick). 준비가 끝나기 전의 불러오기는 `getStoreMode() == "Pending"` 동안 대기한다.
2. **불러오기**: `PlayerAdded`(그리고 `Start` 시점에 이미 접속한 플레이어 전부)에서 `beginLoad(player)`(같은 플레이어에게 두 번 시작하지 않는다). 상태 `Loading`. 같은 `UserId` 의 이전 세션이 아직 해제 중이면 끝나길 기다린다(최대 `LoadMaxWait`). `DataSession.new({ Key = KeyPrefix .. UserId, UserIds = { UserId }, JobId = game.JobId(Studio 처럼 빈 문자열이면 무작위 GUID), SessionId = HttpService:GenerateGUID(false), Now = os.time, Sleep = task.wait, Random = Random.new():NextNumber, ShouldCancel = 플레이어가 나갔는가 })` → `load()`. 성공: `Stats.Sessions += 1`, `LastSeenAt = Now`(프로필 수정은 로드 직후에만, `Schema` 함수로), 상태 `Loaded`, `ProfileLoaded:Fire`. 실패: 상태 `Failed`, `LoadFailed:Fire`, `Log.error`, `session:abandon()`(응답 유실로 잠금을 얻었을 수 있으므로), `player:Kick(Strings.Data["Kick" .. 코드])`(코드 → `Locked/StoreError/ApiDisabled/Fatal`). 로딩 중 나간 플레이어는 `Cancelled` → 상태 `Released`.
3. **자동 저장**: `Heartbeat` 한 곳에서 `SchedulerTick` 마다 `Loaded` 플레이어를 훑어 `SaveScheduler.decide` → `Save` 면 `task.spawn` 으로 `session:save(스냅샷)`(`onWriteStarted/Finished` 호출). 스냅샷은 호출 시점 프로필의 깊은 복사. `LockLost` 결과면 상태 `Failed`, `Strings.Data.KickLockLost` 로 Kick, 더 쓰지 않음. 일시 실패는 상태를 유지하고 다음 틱에 다시. 프로필 크기가 `MaxProfileBytes` 를 넘으면 저장 거부 + `Log.error`(Kick 하지 않는다).
4. **해제**: `PlayerRemoving` 에서 `ProfileReleasing:Fire` → 상태를 `Released` 로 바꾸기 전 마지막 스냅샷 → `session:release(snapshot)`(스레드에서). 로딩 중이면 `ShouldCancel` 이 참이 되어 `Cancelled`. `Failed` 상태에서는 쓰지 않는다.
5. **종료**: `game:BindToClose`: `Deadline = Now + BindToCloseBudget`. 모든 `Loaded` 세션을 **병렬**로(동시 요청은 `MaxConcurrentRequests` 로 제한됨) `release(snapshot, { Deadline })`, 모두 끝나거나 `os.clock` 예산이 지나면 반환(남은 것은 `Log.warn` — 잠금은 `LockTimeout` 뒤 만료).
6. **불변식**: `mutate` 의 `fn` 은 동기, 프로필은 `DataService` 밖으로 나가지 않는다(복사본만), `Init` 에 yield 없음, 상태가 `Loaded` 가 아닌 세션은 어떤 쓰기도 하지 않는다.

## 8. 다음 단계가 의존하는 계약

| 의존하는 단계 | 계약 |
|---|---|
| 2b(클랜) | 프로필 `ClanIds[진영]`(문자열, 기본 없음)을 `DataService.mutate` 로만 변경(`ProfileSchema` 에 `setClanId` 류 창구를 추가할 것). `DataService.ProfileLoaded` 시점부터 사용 가능. 클랜 판정은 `RelationService.setClanResolver(fn(a, b))` 로 주입(1단계 계약, `FactionChanged` 로 현재 진영의 클랜 자동 적용). 클랜 자체의 DataStore·MessagingService 는 2b 가 `DataService` 와 같은 규약(세션 잠금·재시도, `DataSession` 재사용 가능)으로 구현 |
| 4(전투) | 데미지 적용·처치 확정 후 `PointsService.awardKill(killer, victim)`(괴수가 인간 처치) / `awardDamage(attacker, victim, effectiveDamage)`(**유효 데미지**: 남은 체력을 넘는 과잉분 제외). 호출은 서버에서 `RelationService.canDamage` 통과 후. 민간인 무기 상품은 `Data/Unlocks/Civilian.luau` 에 `Kind = "Weapon"` 항목과 `Config.Shop.Prices`·`Strings.Items` 키만 추가 |
| 5(괴수) | 업그레이드 레벨 `ShopService.getUpgradeLevel(player, monsterId, Names.Upgrade.*)`(0~최대, 괴수별) + `ShopService.UpgradeChanged`. 어느 괴수로 스폰할지는 `ShopService.isUnlocked(player, Names.Item.NonBio_*_T1)` 로 게이트. 괴수 ID 는 `Names.Item` 과 같은 문자열(`Bio_Land_T1` …). 능력치 효과 수치는 5단계가 `Config.Monster` 에 정의(레벨당 배율) |
| 6~7(차량·함선·항모) | 소환 게이트 `ShopService.isUnlocked(player, Names.Item.Mil_*_T1)`. 항공기 Size(Normal/Oversized) 등 추가 데이터는 `Data/Unlocks/Military.luau` 항목에 필드를 덧붙임(`Catalog.build` 는 알 수 없는 필드를 거부하지 않음) |
| 10(민간인) | 포인트로 해금한 차량·개조 부품·무기는 `ShopService.isUnlocked(player, Names.Item.Civ_*/Mod_*)` 로 확인해 언제든 꺼내 쓰기(파밍 아이템은 `Farmed` 태그, 저장 안 함) |
| 11(무전)·12(모바일) | UI 배치 선례는 §3.12(왼쪽 가운데 HUD). 12단계에서 `Config.Ui.PointsHud/Shop` 위치를 기기별로 점검 |
| 모든 단계 | **프로필·저장 변경은 `DataService.mutate` 로만**(다른 서비스는 `Profile` 필드를 직접 대입하지 않는다). DataStore 는 `DataService` 만 부른다. 새 서비스의 `Init` 에서는 대기 금지 |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름)

스펙 위치: `tests/unit/data/*.spec.luau`. 시간·난수·저장소는 주입한다(가짜 시계, `Rng.new(시드)`, `FakeDataStore`). Roblox 연결부는 D-020 방식(실제 소스를 가짜 환경에서 실행)으로 시험한다.

### 9.1 테스트 지원 (test-support — 가장 먼저 완성)
**`tests/support/FakeDataStore.luau`** — GlobalDataStore 의 공식 문서 의미를 따르는 가짜 저장소.
```lua
local backend = FakeDataStore.newBackend({ now = function() return epoch end, cancelReturns = "nil" | "current", sleep = function(seconds) end?, keyThrottleSeconds = number? })
local storeA = backend:connect("A", "PlayerData")      -- 서버 "A" 가 보는 저장소(같은 이름이면 서버끼리 같은 저장소 공유)
storeA:GetAsync(key, options?) -> value, keyInfo         -- 로컬 4초 캐시(서버 연결별·키별, options.UseCache == false 면 우회, 같은 연결의 쓰기는 캐시를 즉시 갱신하고 타이머 재시작)
storeA:SetAsync(key, value, userIds?, options?)          -- 덮어쓰기(userIds 생략하면 지워짐)
storeA:UpdateAsync(key, transform) -> newValue, keyInfo  -- transform(current, keyInfo) → (newValue, userIds, metadata); nil 이면 취소; yield 하면 오류; 안 돌려준 userIds/metadata 는 지워짐; 쓰기 전에 다른 서버가 값을 바꾸면 transform 을 다시 호출
storeA:RemoveAsync(key) -> oldValue, keyInfo
-- 주입: backend:failNext(op?, count, message, server?), backend:failWhen(fn(call) -> message?), backend:throttleNext(op?, count, server?), backend:setLatency(seconds | fn(call) -> seconds),
--       backend:onRead(fn(call))   -- UpdateAsync 가 값을 읽은 직후·쓰기 직전(다른 서버의 쓰기를 끼워 넣는 경쟁 시험), backend:poke(name, key, value, userIds?)  -- 검사 없이 값 주입(손상 데이터)
-- 검사: backend:raw(name, key), backend:keyInfo(name, key), backend.calls = { {server, store, op, key, ok, error?, time, transformCalls?} }, backend:writes(name, key)
```
검증 규칙(입력 검증은 실제와 같은 코드 번호를 흉내 내되 메시지 문구는 문서에 없으므로 임의다): 키 비어 있음·50자 초과, 값에 함수/NaN/무한대/정수 키 맵/배열 구멍/혼합 키 거부, 직렬화 4MB 초과는 `105`, 스로틀은 `304` + `Throttled` 문구, Studio API 차단은 `403: StudioAccessToApisNotAllowed`. 값·keyInfo 는 항상 깊은 복사. `tests/unit/data/fakedatastore.spec.luau` 가 위 의미를 모두 시험(두 `cancelReturns` 모드 포함).

**`tests/support/ServiceWorld.luau` 확장**(기존 1단계 시험이 깨지면 안 된다 — 추가만, 기본 동작 불변):
- `opts.services = { "DataService", ... }`(기본 `{"FactionService","RelationService"}` — 1단계 그대로): 이름 목록의 서비스를 로드, `world.Services[이름]`(기존 `world.Faction/Relation` 별칭 유지), `world.ctx.Services` 에 포함, `world.init()` 은 Priority 오름차순.
- `opts.dataBackend`(FakeDataStore 백엔드), `opts.serverName`("A"), `opts.jobId`(기본 `"JOB-" .. serverName`), `opts.isStudio`(기본 false), `opts.epoch`(시작 epoch 초) → 가짜 `game:GetService("DataStoreService"):GetDataStore(name)`(`backend:connect(serverName, name)`), `"HttpService":GenerateGUID(wrap)`(결정적 `"GUID-서버-n"`), `RunService:IsStudio()`, `game.JobId`, `game:BindToClose(fn)`(`world.bindToCloseCallbacks`; `world.shutdown(budgetSeconds?)` 가 모두 병렬 스레드로 실행하고 끝났는지/멈췄는지 돌려줌), `Players:GetPlayerByUserId`, `Player:Kick(message)` → `world.kicks = { { player, message } }`, `os.time()` → `world.epoch`.
- `opts.scheduler = true`: `task.wait/delay` 가 가짜 시계 기반으로 동작(대기 스레드를 기록, `world.advance(초)` 가 시계를 작은 걸음(기본 0.25초)으로 흘리며 도래한 대기 스레드를 깨우고 매 걸음 `Heartbeat` 발화). 기본(false)은 1단계 동작 그대로. `world.advance` 의 시간은 `world.epoch`·`workspace:GetServerTimeNow()`·`os.clock` 에 함께 반영. 서버 여러 대는 `ServiceWorld.stepAll({worldA, worldB}, 초, 걸음)` 으로 같은 걸음씩 흘린다(`opts.sharedClock` 로 시계 공유).
- 새 리모트 호출 도우미: `world.shopPurchase(player, itemId)`, `world.shopUpgrade(player, monsterId, upgradeId)`, `world.getProfile(player)`(전부 `world.invoke` 로 **동기 구간 위반 감시**), `world.firedTo(player, remoteName)`(본인에게 간 이벤트 기록).
- FactionService 등 기존 서비스와 같은 세계에서 함께 돌아야 한다(진영 선택 `world.select`).
- **통합 때 확인된 추가 API(소유 파일 머리말 주석에 전체 목록)**: `world.start()`(Init 성공 서비스의 Start 실행 — 반드시 `world.init()` 뒤에 호출, scheduler 모드에서는 `world.advance` 로 시간을 흘려 진행), `world.shutdown(budget?)` 반환 `{ finished, pending, elapsed }`, `world.firedTo(player, remoteName)`, `world.addPlayer(name, userId)`, `ServiceWorld.newClock()`/`ServiceWorld.stepAll`, `opts.isStudio`(Start 전이면 `world.isStudio` 로도 변경). FakeDataStore 는 `failAfterWriteNext`(쓰기는 반영되고 응답만 실패), `blockApi(server?)`, `clearInjections`, `keys`, `countCalls`, `clearHistory` 추가. 저장소 지연(`backend:setLatency`)이나 `task.wait` 를 쓰는 스레드는 `world.task.spawn`(또는 시계의 `spawn`)으로 시작해야 하며, 지연이 있는 저장소는 `FakeDataStore.newBackend({ now = clock.now, sleep = clock.wait })` + `sharedClock = clock` 조합을 쓴다.

### 9.2 사양 문장 → 스펙
| 사양 문장 | 스펙 파일 | 테스트 이름(대표) |
|---|---|---|
| "포인트는 계정에 영구 저장(DataStore + 세션 잠금 + 저장 재시도)" | `datasession.spec`, `datasession_scenarios.spec` | 시나리오: "새 플레이어는 기본 프로필로 시작하고 잠금을 얻는다" / "다른 서버의 신선한 잠금이면 기다렸다가 해제 뒤 불러온다" / "오래된 잠금은 탈취한다(LockTimeout)" / "저장 중 잠금을 잃은 것을 감지하면 더 쓰지 않는다" / "일시 오류는 백오프 뒤 재시도해서 성공한다" / "스로틀 오류는 더 오래 기다린다" / "최대 재시도를 넘으면 StoreError" / "불러오기에 실패하면 저장소를 한 번도 쓰지 않는다(덮어쓰기 금지)" / "해제 저장이 잠금을 지우고 이중 해제는 무해하다" / "서버가 해제 없이 죽어도 LockTimeout 뒤 다른 서버가 접속할 수 있다" / "저장 값은 서버 A 에서 쓰고 B 에서 그대로 읽힌다" / "같은 서버에서 같은 플레이어가 재접속해도 세션이 구분된다" / "UpdateAsync 변환 함수는 여러 번 불려도 같은 결과(부작용 없음)" / "변환 함수는 yield 하지 않는다" / "응답 유실 뒤 재시도는 내 잠금을 알아본다" / "abandon 은 내 잠금일 때만 Lock 을 지운다" |
| "서버를 나가도 유지된다" | `datasession_scenarios.spec`, `dataservice_sim.spec` | "구매한 상품·포인트·업그레이드가 해제 뒤 다시 접속하면 그대로다(서버 A 종료 → B 접속)" |
| 스키마·손상 보존 | `profileschema.spec` | "알 수 없는 필드와 알 수 없는 해금 ID 를 지우지 않는다" / "손상된 Points 는 0 으로 대체하고 원본을 Recovered 에 보존한다" / "NaN·무한대·음수는 잔액에 들어갈 수 없다" / "Version 없는 옛 데이터를 마이그레이션한다" / "미래 버전 데이터는 다운그레이드하지 않는다" / "isSerializable: 배열 구멍·정수 키 맵·함수·NaN 거부" / "estimateSize 는 실제보다 작지 않다" / "sanitize 결과는 항상 직렬화 가능하다(무작위 입력 전수)" / "ClanIds 는 형식이 맞으면 보존한다" |
| 어댑터 | `datastoreadapter.spec` | "변환 함수의 마지막 호출 결과를 기록한다(취소 시 반환값에 의존하지 않음, 두 cancelReturns 모드)" / "기존 UserIds·메타데이터를 합쳐서 돌려준다" / "오류는 (false, 오류)로 바뀐다" / "limit 은 동시 호출을 maxConcurrent 로 제한하고 자리를 반납한다" / "memory 는 UpdateAsync 의미를 따른다" |
| 저장 합치기 | `savescheduler.spec` | "우선 저장은 PriorityCoalesceDelay 동안 합쳐서 한 번만 쓴다" / "어떤 저장도 MinWriteInterval 보다 자주 쓰지 않는다" / "변경이 없어도 AutoSaveInterval 마다 잠금을 갱신한다" / "쓰는 중에는 새 저장을 시작하지 않는다" / "실패하면 Dirty 가 되돌아온다" |
| "괴수: 인간을 처치하면 포인트" | `points.spec` | "괴수가 인간을 처치하면 고정 포인트" / "괴수는 데미지로는 포인트를 받지 않는다" |
| "군대와 민간인: 적에게 준 데미지에 비례해 포인트" | `points.spec` | "군인·민간인이 괴수에게 준 유효 데미지 × 배율" / "비례한다(2배 데미지 = 2배 포인트)" / "과잉 데미지는 호출자가 빼서 넘긴다(상한 MaxDamagePerAward)" |
| 인간↔인간(D-008) | `points.spec` | "인간↔인간은 기본 0, 배율을 켜면 지급" / "괴수↔괴수·알 수 없는 진영은 0" |
| 소수 누적 | `points.spec` | "소수 이하는 누적해 정수로 지급하고 잔여분은 저장하지 않는다" / "0.1 을 30번 더하면 정확히 3" / "비정상 보상은 무시" |
| 잔액 | `points.spec`, `profileschema.spec` | "잔액은 MaxBalance 로 잘린다" / "NaN·음수·무한대는 잔액에 들어갈 수 없다" |
| "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매" | `catalog.spec`, `shop.spec` | "기본 해금은 Bio_*_T1 3종뿐" / "NonBio_*_T1 3종은 구매 전에는 해금 아님" / "구매하면 해금되고 포인트가 차감된다" |
| "포인트 해금(영구): 전차, 전투기, 헬리콥터, 미사일 발사기, 구축함, 전함, 항공모함" | `catalog.spec`, `stage2a_consistency.spec` | "군 상품 7종이 사양 순서의 ID 로 있다" / "민간 차량 2종·개조 5종" |
| "업그레이드 3종은 괴수마다 따로 사고 따로 저장한다. 승계되지 않는다" | `shop.spec` | "한 괴수의 업그레이드는 다른 괴수에 영향이 없다" / "최대 레벨 이상은 MaxLevel" / "미해금 괴수는 NotUnlocked" / "비용 곡선: 레벨이 오를수록 비싸다" / "업그레이드 레벨 읽기는 최대 레벨로 잘린다" |
| 구매 결과 코드 | `shop.spec` | "NotFound / AlreadyOwned / NotEnough / WrongFaction / MaxLevel / NotLoaded / NotUnlocked" 각각 + "검사 순서(NotFound → WrongFaction → AlreadyOwned → NotEnough)" / "실패 코드는 프로필을 바꾸지 않는다(깊은 비교)" / "기본은 현재 진영의 상품만, 토글을 켜면 타 진영도" |
| "서버 권한: 구매는 서버에서만 확정" | `shopservice_sim.spec` | "같은 틱에 같은 상품 두 번 요청 → 한 번만 성공(이중 차감·이중 해금 없음)" / "포인트가 한 번 분만 있을 때 서로 다른 두 상품 동시 요청 → 하나만 성공" / "클라이언트가 보낸 가격·진영은 쓰지 않는다(인자는 상품 ID 문자열뿐)" / "문자열이 아닌 인자·긴 문자열은 Invalid" / "프로필 로드 전 구매는 NotLoaded" / "레이트 리밋에 걸리면 응답 없음(nil)" / "구매·업그레이드는 yield 하지 않는 한 동기 구간" |
| 포인트 창구 | `pointsservice_sim.spec` | "awardKill/awardDamage 는 isEnemy 인 쌍만 지급" / "프로필 로드 전 지급은 무시(로그만)" / "자기 자신·접속 중이 아닌 대상은 0" / "소수 잔여분이 세션 메모리에 쌓이고 해제 때 사라진다" / "Studio 에서만 시작 포인트(라이브 서버는 지급 없음)" / "DataService 창구로만 변경" |
| DataService 연결부 | `dataservice_sim.spec` | "PlayerAdded 마다 불러오고 이미 접속한 플레이어도 처리" / "Init 에 yield 없음" / "자동 저장 간격" / "우선 저장 합치기(여러 번 구매해도 한 번의 쓰기 + MinWriteInterval)" / "잠금 상실 시 Kick" / "불러오기 최종 실패 시 Kick(한국어 안내, 저장소 무쓰기)" / "로딩 중 나간 플레이어" / "PlayerRemoving 해제 저장·잠금 제거" / "BindToClose 일괄 병렬 저장(예산 안)" / "예산 초과 시 로그" / "Studio: 저장소 이름 접미사" / "Studio: API 차단이면 메모리로 대체해서 동작" / "**라이브: API 차단이어도 메모리로 대체하지 않고 Kick**" / "mutate: NotLoaded·중첩 Busy·오류 시 복구(Transactional)" / "query 는 상태가 Loaded 가 아니면 (false, nil)" / "JobId 가 비어 있으면(Studio) 무작위 ID" / "같은 UserId 재접속은 이전 해제를 기다림" / "저장에 UserIds 가 붙는다" |
| DataService 연결부 보강 | `datasession_scenarios.spec`("DataService 시나리오") | "**라이브·Studio 모두 `GetDataStore` 가 오류를 던지면 메모리로 대체하지 않고 Kick(`StoreError`), 저장소에 한 번도 닿지 않음**" / "BindToClose 해제 저장은 `Deadline` 을 받아 예산 안에서 재시도를 멈춘다(`Timeout`)" / "종료 때 잠금을 기다리는 로딩은 취소되고 아무것도 쓰지 않음" / "종료 때 잠금을 얻는 중인 로딩은 얻은 잠금을 풀고 `ProfileLoaded` 없음" / "이전 세션 정리가 안 끝나도 `LoadMaxWait` 뒤 불러오기를 이어 감" / "스케줄러 결정은 `SchedulerTick` 사이에 불리지 않음(저장은 틱 경계에서만)" / "저장 재시도 중 나가도 마지막 값 저장 + 잠금 해제(재시도 중이던 저장은 `Superseded`)" |
| 클라이언트 복제 | `profilesync_sim.spec` | "본인에게만 전송(FireAllClients 아님, Attribute 아님)" / "변경을 ClientSyncInterval 로 합친다" / "Seq 가 증가한다" / "GetProfile 은 로드 전 nil" |
| 정적 규칙 | `profile_write_window.spec` | "DataService 밖의 서비스는 프로필 필드를 직접 대입하지 않는다" / "DataStoreService 는 DataService 만 쓴다" / "서비스·컨트롤러의 Init 에 대기 호출이 없다" |
| 상점 화면 | `shopuistate.spec`, `client_shop_sim.spec` | "행 상태: 잠김·해금됨·구매 가능·포인트 부족" / "가격 천 단위 표기" / "결과 코드 → 한국어 메시지(Shop.Code 전부 + Throttled)" / "포인트 HUD 문자열(미수신 '-')" / "괴수 진영이면 업그레이드 행" / "화면의 행 상태와 서버 판정이 일치(두 모듈 함께)" / (시뮬레이션) "ScreenGui ResetOnSpawn=false·안전 영역" / "왼쪽 가운데 쌓기, 다른 UI 와 같은 틀 안에서 겹치지 않음" / "구매 요청 → 응답 코드 메시지, 중복 클릭 잠금, nil 응답은 Throttled" / "낡은 Seq 무시" / "PC·모바일 배율" / "정리(teardown)" |
| 정합 | `stage2a_consistency.spec` | "Names.Item == 카탈로그 상품 ID 집합" / "Config.Shop.Prices 가 모든 비기본 상품을 덮고 양의 정수" / "Strings.Items 가 모든 StringKey, Strings.Upgrade 가 Names.Upgrade, Shop.Result 가 Shop.Code 전부 + Throttled" / "Data 관계(LockTimeout > 2×AutoSaveInterval …, Kick 문구 500바이트 이하)" / "Net.RateLimitOverrides 가 새 리모트 이름과 일치" / "Config.Points 의 모든 진영 키" / "Config.Shop.Upgrades 가 Names.Upgrade 전부, UpgradeOrder 일치" / "상품 ID 가 기존 작품 이름과 무관" |

### 9.3 변이 시험(핵심 줄을 일부러 망가뜨려 스펙이 잡는지 확인 — 각 패키지가 자기 파일에 대해 수행하고 보고)
임시 사본(스크래치패드)에서 한 줄씩 망가뜨려 해당 스펙이 **실패**하는지 확인한다(원본 파일은 수정하지 않는다). 최소 대상:
- `DataSession`: `decideLoad` 의 신선한 잠금 판정(`>` ↔ `>=`, 항상 탈취, 항상 대기) / `decideSave` 의 세션·`Rev` 검사 삭제 / `LockLost` 후 쓰기 허용 / 불러오기 실패 상태에서 저장 허용 / 이중 해제 허용 / 재시도 횟수·백오프 / 스로틀 구분 삭제 / `ShouldCancel` 무시 / 변환 함수가 외부 상태를 변경하도록 수정
- `DataStoreAdapter`: 기존 UserIds·메타데이터 합치기 삭제 / 반환값 의존으로 변경 / `limit` 자리 반납 삭제
- `ProfileSchema`: 알 수 없는 필드 삭제 / `Recovered` 보존 삭제 / NaN 통과 / 미래 버전 다운그레이드
- `SaveScheduler`: 합치기 창 삭제 / `MinWriteInterval` 무시
- `Shop`: 검사 순서 바꾸기 / 차감 전 해금 / 차감 누락 / 진영 검사 삭제 / 최대 레벨 검사 삭제 / 괴수 간 업그레이드 공유
- `Points`: `NonEnemyMultiplier` 무시 / 과잉 데미지 상한 삭제 / carry 삭제
- `DataService`: `mutate` 의 `Loaded` 검사 / Transactional 복구 / 해제 후 쓰기 / BindToClose 병렬 / 라이브 메모리 대체 허용 / `Init` 의 yield
- `ShopService`: 동기 구간에 yield 삽입 / 서버가 클라이언트 가격을 쓰도록 / 인자 검증 삭제
- `PointsService`: 로드 전 지급 허용 / `isEnemy` 검사 삭제 / carry 해제 누락

## 10. 결정·위험·미결

### 결정 (`docs/DECISIONS.md` D-008 확정, D-027~D-040)
- **D-008 확정** 인간↔인간 포인트 배율 `Config.Points.NonEnemyMultiplier = 0`(켤 수 있게만 둠).
- **D-027** 잔액은 계정당 하나·정수·`MaxBalance` 로 클램프, 소수 잔여분은 세션 메모리에만(저장 안 함). **D-028** 적립 규칙과 지급 창구(`awardKill/awardDamage`, 유효 데미지 계약). **D-029** 구매는 하나의 동기 구간, 서버가 가격·진영·레벨을 읽음, 진영 구매 토글. **D-030** 프로필 변경 단일 창구 `DataService.mutate` + 정적 스펙, 우선 저장 합치기, **같은 키 쓰기 간격은 공식 문서에 6초가 명시돼 있지 않다**(키당 처리량 4MB/분, `KeyThrottled`) → `MinWriteInterval = 6`(보수값). **D-031** 세션 잠금 설계(봉투·`Rev`·세션 GUID·만료 탈취·`abandon`). **D-032** 스키마·손상 보존·직렬화 규칙. **D-033** Studio 저장소 분리·메모리 대체(Studio 한정)·`StudioStartPoints`·불러오기 실패 Kick. **D-034** 상품 ID·카탈로그 구조·`Names.Item`(괴수 ID 는 사용자 지시대로 `NonBio_*`). **D-035** 클라이언트 복제 방식과 HUD 배치. **D-036** 구매 결과 코드·업그레이드 규칙. **D-037** 프로필 로드 전 정책. **D-038** 저장 스케줄·종료 저장·동시 요청 제한. **D-039** `UpdateAsync` 취소 반환값 미문서 → 변환 함수 기록 방식. **D-040** 시계·서버 식별자.

### 위험
- **같은 키 쓰기 간격**: 공식 문서에 6초가 없다. 값은 보수적 임시값. 실제 `KeyThrottled` 가 보이면 `MinWriteInterval` 을 늘리고 `classifyError` 의 `Throttle` 경로(재시도)가 받는다.
- **큐 한도 30**: 100명이 동시에 접속·종료 저장하면 큐가 가득 차 요청이 버려진다(301~306). `limit()`(동시 20)과 재시도로 완화하지만 실제 부하는 라이브에서만 확인 가능.
- **서버 시계 차이**: 잠금 만료는 epoch 초 비교라 서버 간 시계가 몇 초 어긋나도 `LockTimeout`(150초)이 흡수한다. 미래 시각의 잠금은 신선한 것으로 본다(시계가 크게 앞선 서버가 만든 잠금은 그 시각이 지나고 `LockTimeout` 뒤 만료).
- **`BindToClose` 30초**: 예산 25초. 병렬 처리라도 `Deadline` 을 넘기면 일부 해제가 누락될 수 있다(잠금은 `LockTimeout` 뒤 만료되어 재접속 지연만 생긴다). Studio 종료도 같은 경로.
- **불러오기 실패 = 접속 불가(Kick)**: 저장소 장애 때 신규·기존 모든 플레이어가 입장하지 못한다(안전 우선). 한국어 안내가 나간다.
- **`UpdateAsync` 취소 반환값·`keyInfo` nil 여부·입력 검증 오류 문구**는 공식 문서에 없다 → 코드가 이 값들에 의존하지 않게 썼다(D-039). 가짜 저장소의 문구는 임의다.
- **Roblox 연결부는 가짜 환경에서만 시험**: 실제 DataStore·Studio API 접근·복제 타이밍·화면 모양·터치는 사용자 확인 목록에 있다.
- **미래 버전 레코드의 알려진 필드(잠재 위험, 미결)**: `sanitize` 는 `Version > CURRENT_VERSION` 이어도 알려진 필드를 현재(v1) 규칙으로 정리하고 `decideLoad` 가 그 결과를 로드 즉시 쓴다. 지금은 `CURRENT_VERSION = 1` 이라 발생하지 않는다. v2 에서 알려진 필드의 모양을 **바꾸는** 변경(추가만 하는 변경은 안전)이 생기면 옛 서버가 그 필드를 v1 규칙으로 덮어쓸 수 있다. 그런 v2 를 만들 때는 (a) 미래 버전 레코드의 불러오기를 거부(Kick)하거나 (b) 읽기 전용 세션으로 여는 정책을 `DataSession`/`DataService` 에 함께 넣는다(모양 변경 없이 추가만 하면 불필요).
- 포인트 적립의 호출 쪽(4·5단계)이 아직 없으므로 실제 적립은 이 단계에서 자동 시험만 한다(Studio 에서는 `StudioStartPoints` 로 상점을 시험).

### 미결(이번 단계에서 결정하지 않음)
- 클랜 소속 변경 창구(2b), 레벨당 업그레이드 효과 수치(5), 소환 게이트에서의 진영 제한(6~10), 포인트 HUD 의 최종 위치(12단계 점검), 서버 간 포인트 이동·거래는 없음.

---

## 12. 작업 패키지와 파일 소유권 (겹침 없음)

| 패키지 | 소유 파일 |
|---|---|
| **test-support**(최우선) | `tests/support/FakeDataStore.luau`, `tests/support/ServiceWorld.luau`, `tests/unit/data/fakedatastore.spec.luau` |
| **logic-data** | `src/shared/Logic/ProfileSchema.luau`, `DataSession.luau`, `DataStoreAdapter.luau`, `SaveScheduler.luau`; `tests/unit/data/profileschema.spec.luau`, `datasession.spec.luau`, `datasession_scenarios.spec.luau`, `datastoreadapter.spec.luau`, `savescheduler.spec.luau` |
| **logic-shop** | `src/shared/Logic/Catalog.luau`, `Points.luau`, `Shop.luau`, `ShopUiState.luau`; `tests/unit/data/catalog.spec.luau`, `points.spec.luau`, `shop.spec.luau`, `shopuistate.spec.luau`, `stage2a_consistency.spec.luau` |
| **server-data** | `src/server/Services/DataService.luau`, `ProfileSyncService.luau`; `tests/unit/data/dataservice_sim.spec.luau`, `profilesync_sim.spec.luau`, `profile_write_window.spec.luau` |
| **server-economy** | `src/server/Services/PointsService.luau`, `ShopService.luau`; `tests/unit/data/pointsservice_sim.spec.luau`, `shopservice_sim.spec.luau` |
| **client-shop** | `src/client/Controllers/DataController.luau`, `ShopController.luau`; `src/client/Ui/ShopView.luau`, `PointsHudView.luau`; `tests/support/ClientWorld.luau`(새 파일: `tests/unit/faction/client_ui_sim.spec.luau` 의 가짜 GUI 세계를 **복사·일반화**한다 — 원본 스펙은 수정하지 않는다), `tests/unit/data/client_shop_sim.spec.luau` |
| **통합(integration)** | 그 밖의 모든 파일(설계자 스캐폴딩 조정, `docs/**`, `PROGRESS.md`, `tools/check/apinames_allow.txt`) |

설계자 소유(구현자는 읽기 전용, 변경 필요 시 요청): `Config/*`, `Data/*`, `UnlockCatalog.luau`, `Names.luau`(자기 항목 추가만 예외), `docs/**`, `PROGRESS.md`, `tools/check/apinames_allow.txt`(새 API 이름이 걸리면 공식 문서 확인 후 이유와 함께 등재를 요청).
각 구현자는 자기 파일에만 `stylua <파일>`, `selene <파일>` 을 돌린다. 전체 게이트는 통합 단계에서. git 명령 금지.

의존 순서: **test-support → (logic-data ∥ logic-shop ∥ client-shop) → server-data → server-economy → 통합**. server-*, client-shop 은 Logic 스텁의 **시그니처**에 맞춰 먼저 작성할 수 있으나 시험은 해당 Logic 이 구현된 뒤에 돌린다. `FakeDataStore` 는 `logic-data` 의 시나리오 스펙과 `server-*` 의 시뮬레이션 스펙이 모두 쓰므로 가장 먼저 끝낸다.

---

## 결과

2a단계(2단계 1/2)는 구현·통합·리뷰를 마쳤고 `lune run scripts/check` 가 전부 통과했다(StyLua → Selene → Lune 테스트 → requires → apinames → rojo build). 설계 결정은 D-027~D-041, D-008 은 '확정'이다.

### 실제 구현된 공개 API 요약
- **순수 규칙(`src/shared/Logic/`, Roblox 없이 Lune 으로 시험)**: `ProfileSchema`(스키마·마이그레이션·손상 보존·`creditPoints/spendPoints/ensureMinPoints` 등 프로필 수정 창구·`ClientView` 변환), `DataSession`(세션 잠금·`Rev`·`decideLoad`·`abandon`·저장 판정), `DataStoreAdapter`(오류 분류·재시도·`UpdateAsync` 변환 함수 규약), `SaveScheduler`(주기·우선 저장 합치기·`MinWriteInterval`), `Catalog`(상품 정의 검증·집계), `Points`(적립 규칙·소수 잔여분), `Shop`(구매·업그레이드의 검사→차감→기록), `ShopUiState`(상점 화면 상태). 상품 데이터는 `src/shared/Data/Unlocks/*` + `UnlockCatalog`, 수치는 `Config.Data/Points/Shop`.
- **서버 서비스**: `DataService`(Priority 10) — `ProfileLoaded/ProfileChanged/ProfileReleasing/LoadFailed`, `getState/isLoaded/getStoreMode/mutate/query/getProfileCopy/requestSave/saveNow`. `ProfileSyncService`(12) — 본인에게만 `ClientView` 전송. `PointsService` — `awardKill(killer, victim)` / `awardDamage(attacker, victim, effectiveDamage)` / `getPoints` / `getCarry`. `ShopService` — `purchase/upgrade/isUnlocked/getUpgradeLevel` + `UnlockChanged/UpgradeChanged`.
- **클라이언트**: `DataController.getProfile()`, `ShopController`(Priority 60) + `Ui/ShopView`·`Ui/PointsHudView`(왼쪽 가운데 포인트 알약·'상점' 버튼, 가운데 상품 패널, PC·모바일).
- **리모트**: `Data.ProfileChanged`(RemoteEvent, `Seq`), `Data.GetProfile`(RemoteFunction), `Shop.Purchase`·`Shop.Upgrade`(RemoteFunction, 서버가 `(ok, code)` 반환). 클라이언트가 보내는 것은 상품 ID 문자열뿐이다.

### 테스트 수
합계 **1377개**(스펙 42개). 이번 단계에서 스펙 17개·562개를 추가했다(1단계 815개).

| 구분 | 개수 | 스펙(개수) |
|---|---|---|
| 테스트 지원 | 62 | `fakedatastore`(62) |
| 데이터·상점 순수 로직 | 334 | `profileschema`(45), `datasession`(29), `datasession_scenarios`(47), `datastoreadapter`(22), `savescheduler`(15), `catalog`(47), `points`(24), `shop`(45), `shopuistate`(32), `stage2a_consistency`(28) |
| Roblox 연결부 시뮬레이션(D-020) | 166 | `dataservice_sim`(34), `profilesync_sim`(11), `profile_write_window`(14, 정적 소스 검사), `pointsservice_sim`(40), `shopservice_sim`(29), `client_shop_sim`(38) |

(`lune run tests/run <필터>` 는 이름 일부가 겹치면 함께 실행되므로 스펙별 개수는 겹침을 뺀 값이다. 합계 562 = 위 표 합.) 시험 방식: 순수 모듈은 시계·난수·저장소를 주입해 결정적으로, 가짜 DataStore(`tests/support/FakeDataStore.luau`)로 서버 두 대 잠금·재시도·응답 유실·`UpdateAsync` 의미를 재현, 연결부는 실제 소스를 가짜 Roblox 환경에서 그대로 실행, 핵심 줄을 일부러 망가뜨리는 변이 시험으로 스펙이 잡는지 확인했다.

### 알려진 한계
1. **Roblox 연결부는 가짜 환경에서만 검증했다.** 실제 DataStore·세션 잠금(서버 두 대)·Studio API 접근 허용·복제 타이밍·화면 모양·터치는 PROGRESS.md 사용자 직접 확인 목록에서 확인한다.
2. **미래 버전 프로필의 알려진 필드 훼손(잠재 위험, 리뷰 보류)**: 위 §10 "위험" 참조. `CURRENT_VERSION = 1` 이라 지금은 발생하지 않는다. 알려진 필드의 모양을 바꾸는 v2 를 도입할 때는 불러오기 거부(Kick) 또는 읽기 전용 세션 정책을 `DataSession.decideLoad`/`DataService` 에 함께 넣는다(D-041).
3. **같은 키 쓰기 간격 6초(`MinWriteInterval`)는 공식 문서에 없는 보수적 임시값**이다. `KeyThrottled` 가 보이면 늘린다(D-030).
4. **100명 동시 접속·종료 시 DataStore 요청 큐(종류별 30)가 가득 찰 수 있다.** 동시 20 제한과 재시도로 완화했으나 실제 부하는 게시 후에만 확인된다.
5. **불러오기 실패 = 입장 불가(Kick)**: 저장소 장애 때 모든 플레이어가 들어오지 못한다(데이터 보호 우선, D-031/D-033).
6. **소수 포인트 잔여분은 저장하지 않는다**(서버를 나가면 사라짐, D-027). 포인트 적립의 호출 쪽(전투 4·5단계)이 아직 없어 실제 적립은 자동 시험으로만 확인했다.
7. **클랜 소속 변경 창구는 아직 없다**(2b). 업그레이드 레벨당 효과 수치도 5단계가 정한다. 포인트 HUD 최종 위치는 12단계 점검에서 확정한다.

### 다음 단계에 주는 인수인계 (전체 표는 §8)
- **2b(클랜)**: 프로필에 `ClanIds[진영]`(문자열) 필드와 `ProfileSchema` 수정 창구(`setClanId` 류)를 추가하고 `DataService.mutate` 로만 바꾼다. `DataService.ProfileLoaded` 시점부터 사용 가능. `RelationService.setClanResolver(fn(a, b))` 로 클랜 판정을 주입하고 `FactionService.FactionChanged` 로 현재 진영의 클랜을 자동 적용한다. 클랜 자체 데이터(서버 간 공유)는 `DataSession`/`DataStoreAdapter`/`SaveScheduler` 의 규약(세션 잠금·재시도)을 재사용하고 MessagingService 는 2b 가 추가한다. 무전 하위 채널 데이터는 11단계가 쓰도록 클랜 레코드에 둔다(D-009).
- **4·5단계(전투·괴수)**: 데미지 확정 후 `PointsService.awardKill/awardDamage`(유효 데미지) 호출, `ShopService.getUpgradeLevel`·`isUnlocked` 로 능력치·괴수 선택 게이트.
- **6~10단계**: 소환·건설·개조는 `ShopService.isUnlocked(player, Names.Item.*)` 로 확인, 상품은 `Data/Unlocks/*` 에 데이터만 추가.
- **모든 단계**: 프로필 변경은 `DataService.mutate` 로만(정적 스펙 `profile_write_window` 가 지킨다), DataStore 는 `DataService` 만 호출.
