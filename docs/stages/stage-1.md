# 1단계 설계 계약 — 진영 선택·상한·전환, 15초 부활, 피아 판정 (+ 정적 점검 도구 2종)

이 문서는 1단계 구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 원문은 `docs/SPEC.md`(수정 금지), 구조·규약은 `docs/ARCHITECTURE.md`, 결정 기록은 `docs/DECISIONS.md`(D-010~D-026).
구현자는 자기 소유 파일(§12)만 수정한다. 이 문서의 시그니처·이름·값과 다르게 구현해야 한다면, 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.

> **통합 단계 반영(1단계)**: 구현 패키지들이 모두 합쳐져 전체 게이트(`lune run scripts/check`)를 통과했다. 이 문서는 실제 코드에 맞춰 갱신되었다 — 구현에서 확정된 계약 외 세부는 각 절의 "구현 메모"에, 계약에서 바뀐 것(`LoadCharacter` → `LoadCharacterAsync`(D-019), `Config.Ui.FactionSelect` 시각·기술 수치 키 추가, `CharacterAutoLoads` 자동 해제)은 본문에 적었다. Roblox 연결부를 가짜 환경에서 실행하는 시뮬레이션 스펙은 §9 에 있다.

스캐폴딩(설계자가 이미 만들어 둠, 구현자는 읽기만): `src/shared/Config/{Faction,Relation,Spawn,Ui,Strings}.luau`, `src/shared/Config/Net.luau`(RateLimitOverrides), `src/shared/Data/Factions.luau`, `src/shared/Assets/Spawn.luau`, `src/shared/Names.luau`(항목 추가됨), `src/shared/Logic/*.luau`(시그니처 스텁, `error("미구현")`).
스텁의 **함수 시그니처와 export type 은 계약**이다. 본문만 채운다. (`_` 접두어 인자는 구현 시 `_` 를 떼고 사용한다.)

---

## 1. 범위

### 사양 문장(원문 인용)
- "서버 최대 100명. 진영은 괴수/군대/민간인 3개."
- "괴수 상한 10명(Config). 군대와 민간인은 나머지 인원을 반반 나눈다(각 상한 = (최대인원 - 괴수상한)/2)."
- "접속 시 진영 선택 UI를 띄우고, 꽉 찬 진영은 비활성화한다. 진영은 언제든 바꿀 수 있다(상한 적용). 바꾸면 파밍 아이템은 사라지고 새 진영으로 리스폰한다(전환 대기 시간은 Config, 임시 15초)."
- "사망 페널티 없음. 괴수와 인간 모두 부활 쿨타임 15초."
- "피아 판정(Config 표로 둘 것): 괴수↔인간: 적 / 괴수↔괴수: 항상 데미지 없음 / 인간↔인간(군인끼리, 민간인끼리, 군인↔민간인 모두): 공격 가능. 단 같은 클랜이면 데미지 없음."
- (클랜 섹션) "같은 클랜끼리는 데미지가 없다."
- 공통 규칙: 서버 권한, StreamingEnabled, PC·모바일 모두 지원.

### 이번 단계에서 하는 것
1. 진영 선택·전환 요청의 서버 검증, 인원 상한, 집계 복제, 이탈 시 자리 반환
2. 수동 스폰(`CharacterAutoLoads=false`), 사망 감지, 15초 부활, 전환 대기, 임시 스폰 패드, 스폰 훅(`registerSpawnProvider` / `registerCharacterProvider`)
3. 피아 판정 창구(`RelationService`)와 클랜 판정 주입 훅(`setClanResolver`)
4. 진영 선택 UI(코드로 생성, PC/모바일), 부활·전환 카운트다운
5. 정적 점검 도구 2종: `tools/check/requires`(require 경로·순환·계층·순수성), `tools/check/apinames`(존재하지 않는 API 이름 의심)

### 이번 단계에서 하지 않는 것 (훅·계약만 둔다)
- 클랜 자체(2단계). 클랜 판정은 `setClanResolver` 로 2단계가 주입한다(기본 항상 false).
- 포인트·저장(2단계), 무기·데미지 적용(4단계), 괴수 모델·능력치(5단계), 기지·지도(3단계), 파밍 아이템 시스템(10단계).
- "전환 시 파밍 아이템이 사라진다"의 **실제 소지품 정리**: 10단계가 `FactionChanged` 를 구독해서 한다. 이 단계는 시그널과 `Farmed` 태그 규약(§8)만 정의한다.
- 3D 디자인: 임시 스폰 패드는 회색 박스 + 이름표(`Assets/Spawn.luau`)뿐이다. 괴수는 5단계 전까지 일반 휴머노이드 캐릭터로 임시 스폰한다.

---

## 2. 모듈 표

| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `src/shared/Config/Faction.luau` | 순수(Config) | 괴수 상한, 부활 쿨타임, 전환 대기, 최초 스폰 대기, 재시도, 방송 간격 | 설계자 |
| `src/shared/Config/Relation.luau` | 순수(Config) | 피아 표(진영×진영) | 설계자 |
| `src/shared/Config/Spawn.luau` | 순수(Config) | 폴링 간격, 임시 스폰 패드 좌표, 높이·흩어짐 반경, 스트리밍 대기 | 설계자 |
| `src/shared/Config/Ui.luau` | 순수(Config) | 진영 선택 UI 크기·색 | 설계자 |
| `src/shared/Config/Strings.luau` | 순수(Config) | 한국어 문자열 | 설계자 |
| `src/shared/Data/Factions.luau` | 순수(Data) | 진영 목록·그룹·스폰 패드 에셋 ID | 설계자 |
| `src/shared/Assets/Spawn.luau` | 순수(Assets) | 임시 스폰 패드 3종 명세 | 설계자 |
| `src/shared/Logic/FactionRules.luau` | 순수 | 상한 계산, 집계, 선택 판정 | logic-core |
| `src/shared/Logic/Relation.luau` | 순수 | 피아 판정(표 인자) | logic-core |
| `src/shared/Logic/RespawnTimer.luau` | 순수 | 준비 시각·남은 시간·준비 여부·표시 초 | logic-core |
| `src/shared/Logic/SpawnFlow.luau` | 순수 | 플레이어별 스폰 상태 기계(불변 값) | logic-flow-ui |
| `src/shared/Logic/SpawnPlacement.luau` | 순수 | 패드 위 스폰 좌표(흩어짐) | logic-flow-ui |
| `src/shared/Logic/FactionUiState.luau` | 순수 | UI 상태 계산(버튼, 'n/상한', 카운트다운, 스냅샷 병합) | logic-flow-ui |
| `src/server/Services/FactionService.luau` | Roblox(서버) | 선택/전환 검증·확정, 집계 복제, 이탈 처리, `FactionChanged` | server-faction-relation |
| `src/server/Services/RelationService.luau` | Roblox(서버) | 피아 판정 창구, 클랜 판정 훅 | server-faction-relation |
| `src/server/Services/SpawnService.luau` | Roblox(서버) | 수동 스폰, 사망 감지, 부활/전환 대기, 훅, 임시 패드 | server-spawn |
| `src/client/Controllers/FactionSelectController.luau` | Roblox(클라이언트) | 서버 상태 수신·요청, 카운트다운, `compute` 결과를 View 에 반영 | client-ui |
| `src/client/Ui/FactionSelectView.luau` | Roblox(클라이언트) | ScreenGui 를 코드로 생성·갱신(터치 친화적) | client-ui |
| `tools/check/requires.luau`, `tools/check/lib/RequireGraph.luau` | 도구(Lune) | require 정적 점검 | tool-requires |
| `tools/check/apinames.luau`, `tools/check/lib/ApiNames.luau`, `tools/check/apinames_allow.txt` | 도구(Lune) | 환각 API 이름 탐지 | tool-apinames |

서비스끼리는 `require` 하지 않는다. 다른 서비스는 `ctx.Services.<이름>` 으로만 접근하고 **`Init` 이후에만 호출**한다(단, 시그널 필드는 모듈 로드 시점에 이미 존재하므로 `Init` 에서 `:Connect` 해도 된다).

---

## 3. 공개 API

공통 규칙: 순수 모듈은 `--!strict`, `require` 금지, Roblox 전역 금지, 입력 테이블을 변경하지 않는다. 잘못된 **외부 입력**(진영 문자열 등)은 오류를 던지지 않고 결과 코드/false 로 돌려준다. 내부 불변식 위반(레지스트리 누락 등)만 `error`.
진영 식별자는 `"Monster" | "Military" | "Civilian"`(= `Names.Faction`). 시각 단위는 초, 시간 기준은 `workspace:GetServerTimeNow()`(서버·클라이언트 공통).

### 3.1 `Logic/FactionRules` (순수)
타입과 시그니처는 스텁 파일 그대로. 동작 규칙:

| 함수 | 규칙 |
|---|---|
| `isFaction(registry, value)` | `value` 가 문자열이고 `registry.List` 에 있으면 true. 대소문자 구분("monster" 는 false) |
| `caps(env)` | `monsterCap = clamp(env.Config.MonsterCap, 0, env.MaxPlayers)`. 그룹이 `"Monster"` 인 진영의 상한 = `monsterCap`. 그룹이 `"Human"` 인 진영의 상한 = `max(0, floor((MaxPlayers - monsterCap) / 인간진영수))`. 인간 진영 수 = `registry.Info` 에서 `Group == "Human"` 인 개수(0 이면 인간 상한은 만들지 않는다). 결과 키 = `registry.List` 전부. 기본값 → 괴수 10 / 군대 45 / 민간인 45 (D-010) |
| `emptyCounts(registry)` | `List` 의 모든 진영이 0 |
| `tally(registry, assignments)` | 값이 `List` 의 진영 문자열인 항목만 센다. 결과 키는 항상 `List` 전부(0 포함) |
| `summarize(registry, caps, counts)` | `{ [faction] = { Count, Cap, Full } }`, `Full = Count >= Cap`. `counts[f]`·`caps[f]` 가 nil 이면 0 |
| `canJoin(caps, counts, faction)` | `caps[faction]` 이 있고 `(counts[faction] or 0) < caps[faction]` |
| `decideSelection(registry, caps, counts, current, requested)` | 순서대로: ① `isFaction` 아님 → `{Ok=false, Code="Invalid"}` ② `requested == current` → `{Ok=false, Code="Same"}` ③ `canJoin` 거짓 → `{Ok=false, Code="Full"}` ④ `{Ok=true, Code="Ok", Kind = current==nil and "Initial" or "Switch"}`. `counts` 에는 요청자 본인의 현재 자리가 포함돼 있으므로 `current` 진영은 따로 빼지 않는다(목표 진영 ≠ current 이므로 영향 없음). 같은 진영 재선택은 상한 검사보다 **먼저** 무시된다(자기 진영이 꽉 차도 `Same`) |

### 3.2 `Logic/Relation` (순수)
- `entry(matrix, a, v)`: `matrix[a][v]` 칸. `a`/`v` 가 nil 이거나 표에 없으면 nil.
- `canDamage(matrix, a, v, sameClan)`: 칸이 없으면 false. 있으면 `CanDamage and not (ClanProtected and sameClan)`.
- `isEnemy(matrix, a, v)`: 칸이 없으면 false, 있으면 `IsEnemy`. 클랜과 무관.
- `validate(registry, matrix)`: `registry.List` 의 모든 순서쌍(공격자, 피해자)에 칸이 있고 `CanDamage/ClanProtected/IsEnemy` 가 전부 boolean 이면 `true`. 아니면 `false, "한국어 이유(어느 칸·필드인지 포함)"`.
- 표 칸의 의미(`Config/Relation.luau` 머리말): `CanDamage`=데미지 가능, `ClanProtected`=같은 클랜이면 무효, `IsEnemy`="적"(포인트·감지·적 표시 기준, 공격 가능과 별개).

### 3.3 `Logic/RespawnTimer` (순수)
- `deadline(startedAt, duration) = startedAt + max(0, duration)`
- `remaining(deadline, now) = max(0, deadline - now)`
- `isReady(deadline, now) = now >= deadline` (경계 포함)
- `secondsLeft(deadline, now) = ceil(remaining - 1e-6)`, 최소 0 (예: 남은 14.0000001 → 14, 남은 0.2 → 1, 0 → 0)

### 3.4 `Logic/SpawnFlow` (순수) — 스폰 상태 기계
상태 `State = { Faction: string?, Phase, SpawnAt: number, Gen: number }`, 불변 값(함수는 새 테이블을 돌려준다). 상태 전이:

```
Unselected --선택(최초)--> Joining --(SpawnAt 도달, beginSpawn)--> Spawning --completeSpawn--> Alive
Alive --사망(onDeath)--> Dead --(SpawnAt 도달, beginSpawn)--> Spawning
Alive/Dead/Spawning/Joining/Switching --진영 전환--> Switching --(SpawnAt 도달)--> Spawning
Spawning --failSpawn--> Dead(재시도 대기)
임의 --이탈(newFaction=nil)--> Unselected
```
| 함수 | 규칙 |
|---|---|
| `new()` | `{Faction=nil, Phase="Unselected", SpawnAt=0, Gen=0}` |
| `onFactionChanged(cfg, state, newFaction, now)` | `newFaction == state.Faction` → `(state, {RemoveCharacter=false})`(변화 없음). `newFaction == nil` → `Unselected`, `SpawnAt=0`, `Gen+1`, `RemoveCharacter=true`. `state.Faction == nil`(최초) → `Joining`, `SpawnAt = now + cfg.FirstSpawnDelay`, `Gen+1`, `RemoveCharacter=false`. 그 외(전환) → `Switching`, `SpawnAt = now + cfg.SwitchDelay`(이전이 `Dead` 또는 `Switching` 이었다면 `max(state.SpawnAt, now + cfg.SwitchDelay)` — 아래 "부활 시각 하한" 참고), `Gen+1`, `RemoveCharacter=true`. `Faction = newFaction` |
| `isWaiting(state)` | `Phase` 가 `Joining/Switching/Dead` |
| `isReady(state, now)` | `isWaiting` 이고 `now >= SpawnAt` |
| `beginSpawn(state, now)` | `isReady` 면 `{Phase="Spawning", SpawnAt=0, Gen+1}`, 아니면 nil |
| `completeSpawn(state, gen)` | `Phase=="Spawning"` 이고 `state.Gen == gen` 이면 `Alive`(Gen 그대로), 아니면 nil → 호출자는 만들어 둔 캐릭터를 버린다 |
| `failSpawn(cfg, state, gen, now)` | `Spawning` 이고 Gen 일치 시 `Dead`, `SpawnAt = now + cfg.SpawnRetryDelay`, `Gen+1`. 아니면 nil |
| `onDeath(cfg, state, gen, now)` | `Alive` 이고 Gen 일치 시 `Dead`, `SpawnAt = now + cfg.RespawnCooldown`, `Gen+1`. 아니면 nil(무시) |
- `RespawnCooldown`(사망 후)과 `SwitchDelay`(전환 후)는 **별개 키**다(테스트에서 서로 다른 값으로 검증).
- **부활 시각 하한(D-012)**: 사망(또는 생성 실패 재시도) 중에 전환하면 `Switching` 의 `SpawnAt` 은 `max(사망으로 정해진 시각, now + SwitchDelay)` 이고, **그 대기(`Switching`) 중에 다시 전환해도**(몇 번이든) 같은 하한이 이어진다. 그래서 `SwitchDelay` 가 `RespawnCooldown` 보다 짧거나 0 인 설정에서도 `Dead → Switching → Switching` 연쇄로 부활 쿨타임을 줄일 수 없다(1단계 리뷰에서 발견·수정: 처음에는 `Dead` 에서만 `max` 를 적용해서 두 번째 전환이 하한을 버렸다. 출하 값 15/15 에서는 `now + SwitchDelay` 가 항상 더 늦어 드러나지 않던 잠재 결함). 구현은 `Switching` 에서도 기존 `SpawnAt` 을 하한으로 쓴다. 살아서 전환한 `Switching` 은 `now` 가 줄어들지 않으므로 `now + SwitchDelay` 가 항상 기존 `SpawnAt` 이상이라 결과가 같다(= 전환마다 대기가 새로 시작된다). `Joining`·`Spawning`·`Alive` 에는 이어받을 부활 시각이 없다. 스폰이 시작되면(`beginSpawn`) 하한은 남지 않는다.
- 사망 페널티 없음: 사망은 진영·소지 자격을 바꾸지 않는다(`Faction` 유지). 괴수와 인간 모두 같은 `RespawnCooldown`.
- 반환 nil = "이 사건은 낡았으므로 무시". 호출자(SpawnService)는 nil 이면 상태를 바꾸지 않는다.
- `Gen` 사용법: `beginSpawn` 이 돌려준 `Gen` 을 `doSpawn` 이 기억했다가 `completeSpawn/failSpawn`, 그리고 캐릭터 `Died` 핸들러(`onDeath`)에 넘긴다.

### 3.5 `Logic/SpawnPlacement` (순수)
- `scatter(radius, u, v)`: `radius <= 0` → `(0, 0)`. 아니면 `r = radius * sqrt(u)`, `θ = 2π * v`, `(r*cos θ, r*sin θ)`. `u = 0` → 중심, `u → 1` → 경계(`|offset| <= radius`).
- `padSpawnPosition(padCenter, padHeight, heightOffset, radius, u, v)`: `y = padCenter.y + padHeight / 2 + heightOffset`, `x/z = padCenter + scatter(...)`. `{x,y,z}` 테이블 반환.
- **구현 메모(통합 단계에서 확정)**: `padCenter` 는 `Config.Spawn.Pads[진영]` 의 배열 `{ x, y, z }` 가 **아니라 이름 필드 테이블 `{ x = , y = , z = }`** 이다. 호출하는 쪽(SpawnService `createPad`)이 `{ x = p[1], y = p[2], z = p[3] }` 로 바꿔서 넘긴다. 좌표·높이·오프셋이 유한한 숫자가 아니면 어디가 틀렸는지 알리며 `error`(Config·서비스 버그를 빨리 드러낸다). `scatter` 는 안전한 기본값을 쓴다: 반경이 비유한이면 중심, `u` 는 `[0, 1]` 로 제한(NaN → 중심), `v` 가 NaN/무한대이면 0.

### 3.6 `Logic/FactionUiState` (순수)
| 함수 | 규칙 |
|---|---|
| `countText(count, cap)` | `"3/45"` (정수 문자열 두 개를 `/` 로) |
| `mergeSnapshot(current, incoming)` | `incoming` 이 `{Seq:number(유한), Counts:{[string]:number}, Caps:{[string]:number}}` 형식이고 (`current == nil` 또는 `incoming.Seq > current.Seq`)면 `incoming` 의 **복사본**을 돌려준다. 그 외(형식 불량, 같거나 낡은 Seq)는 `current` 그대로 |
| `countdownText(strings, phase, seconds)` | `seconds > 0` 이고 phase 가 `Dead` → `Countdown.Respawn`, `Switching` → `Countdown.Switching`, `Joining` → `Countdown.Joining` 을 `string.format(…, seconds)` 로. 그 외 `""` |
| `messageFor(strings, code)` | `strings.SelectResult[code]`, 없거나 nil 이면 `""` |
| `compute(input)` | 아래 표 |

`compute` 규칙(입력 `Input`, 출력 `ViewModel`):

| 출력 | 규칙 |
|---|---|
| `MenuVisible` | `MyFaction == nil` 또는 `MenuOpen` (접속 시 진영 선택 화면) |
| `CanClose` | `MyFaction ~= nil` (진영 선택 전에는 닫을 수 없다) |
| `Title` | `Strings.FactionSelect.Title` |
| `ShowWarning` / `WarningText` | `MyFaction ~= nil and MenuVisible` / `Strings.FactionSelect.SwitchWarning` |
| `Buttons` | `Registry.List` 순서로 진영마다 1개. `Label = Strings.Faction[f]`, `Desc = Strings.FactionDesc[f]`. `Snapshot` 이 nil 이거나 `Caps[f]` 가 nil 이면 `CountText="-"`, `IsFull=false`, `Enabled=false`. 아니면 `CountText=countText(Counts[f] or 0, Caps[f])`, `IsFull = Count >= Cap`, `IsCurrent = (f == MyFaction)`, `Enabled = not IsCurrent and not IsFull`. `Hint`: `IsCurrent` → `FactionSelect.CurrentMarker`, 아니면 `IsFull` → `FactionSelect.FullMarker`, 아니면 `""` |
| `ChangeButtonVisible` | `MyFaction ~= nil and not MenuOpen` |
| `ChangeButtonText` | `Strings.FactionSelect.ChangeButton` |
| `CountdownVisible` / `CountdownText` | `seconds = ceil(max(0, SpawnAt - Now) - 1e-6)`(`RespawnTimer.secondsLeft` 와 같은 값; 순수 모듈끼리 require 할 수 없어서 직접 계산). `Phase == nil` 이면 `""`. `CountdownText = countdownText(Strings, Phase, seconds)`, `CountdownVisible = CountdownText ~= ""` |

**구현 메모(통합 단계에서 확정 — 위 표가 말하지 않은 경우)**
- 스냅샷이 없거나 `Caps[f]` 가 nil 이어도 `IsCurrent = (f == MyFaction)` 는 **항상** 계산하고, 현재 진영 버튼은 `Hint = CurrentMarker` 를 보인다. 표의 "아니면" 조건에 묶이는 것은 `CountText`("-"), `IsFull`(false), `Enabled`(false) 뿐이다. (접속 직후 집계를 받기 전에도 '현재 진영' 표시가 사라지지 않게.)
- `mergeSnapshot` 은 입력을 무시할 때 `current` 를 **같은 테이블 그대로**(복사 아님) 돌려준다. 그래서 호출자는 `merged ~= current` 로 "바뀌었는가"를 판정해 불필요한 화면 갱신을 피한다. 채택할 때는 `Seq/Counts/Caps` 만 깊게 복사한 새 테이블이다.
- `Strings` 표가 불완전해도(Config 실수) 화면 전체가 오류로 멈추지 않는다: 문자열은 `""`(진영 이름은 식별자)로 대체한다. 누락은 `stage1_consistency.spec` 가 잡는다.
- 숫자가 아니거나 유한하지 않은 `SpawnAt`/`Now`(Attribute 가 아직 복제되지 않았을 때)는 카운트다운을 숨기는 쪽(0초)으로 처리한다.

### 3.7 `FactionService` (서버, Priority 20)
```lua
FactionService.FactionChanged: Signal        -- :Connect(function(player: Player, newFaction: string?, oldFaction: string?, reason: string) end)
FactionService.getFaction(player: Player): string?
FactionService.getCounts(): { [string]: number }     -- 진영별 인원(복사본, 모든 진영 키 포함)
FactionService.getCaps(): { [string]: number }       -- 진영별 상한(복사본)
FactionService.getSnapshot(): { Seq: number, Counts: {...}, Caps: {...} }   -- 클라이언트에 방송하는 것과 같은 값(복사본)
FactionService.getPlayersIn(faction: string): { Player }
FactionService.isFull(faction: string): boolean
```
- `FactionChanged` 는 **모듈 로드 시점에 생성**한다(`Signal.new()`). `reason`: `"Initial"`(최초 선택) / `"Switch"`(진영 변경) / `"Left"`(이탈, `newFaction == nil`). 발화 시점에는 자리·Attribute·집계가 **이미 갱신**되어 있어야 한다.
- 진영 미선택 플레이어: `getFaction` = nil, Player Attribute `Names.Attr.Faction` 도 설정하지 않는다(nil).
- 자리 점유: 선택이 확정되는 순간 새 진영 자리를 차지하고 이전 진영 자리를 반납한다(전환 대기 중·사망 중에도 점유). D-011.
- **동시성**: 요청 처리(검증 → 확정)는 **하나의 동기 구간**이다. 그 안에서 `task.wait`, `WaitForChild`, `InvokeClient`, DataStore 호출 등 어떤 yield 도 하지 않는다. `FactionChanged:Fire` 의 핸들러는 `Signal` 이 `task.spawn` 으로 즉시 실행하므로(첫 yield 까지) 확정 이후에 호출한다.
- 요청 검증 순서(`Net.onServerInvoke(Names.Remote.FactionSelect)`):
  1. 레이트 리밋은 `Net` 이 처리(`Config.Net.RateLimitOverrides["Faction.Select"]`). 걸리면 응답 없이 nil 이 반환된다.
  2. `type(faction) == "string"` 아니면 `false, "Invalid"`. 이후 `FactionRules.decideSelection(...)` 결과로 판정.
  3. `Ok` 면 확정: `assignments[player] = faction` → `counts = tally(...)` → `Seq += 1` → 방송 예약(dirty) → `player:SetAttribute(Names.Attr.Faction, faction)` → `FactionChanged:Fire(player, faction, old, kind == "Initial" and "Initial" or "Switch")`.
  4. 반환값은 `(ok: boolean, code: string)`. `Same` 은 `ok=false, code="Same"`(상태 변화 없음, 오류 아님).
- 이탈(`Players.PlayerRemoving`): 자리 반납 → 집계 갱신·방송 → `FactionChanged:Fire(player, nil, old, "Left")`(진영이 있었던 경우만). 서비스 `Init` 에서 `PlayerRemoving` 을 연결한다.
- 방송: dirty 플래그 + `RunService.Heartbeat` 에서 `Config.Faction.CountsBroadcastInterval` 마다 변경이 있었으면 `Net.fireAllClients(Names.Remote.FactionCountsChanged, snapshot)`.
- 초기 상태: `Net.onServerInvoke(Names.Remote.FactionGetState, ...)` 가 `getSnapshot()` 을 반환한다.
- **구현 메모(통합 단계에서 확정 — 계약 외 세부)**
  - 이탈하는 중(`player.Parent ~= Players`)인 플레이어의 요청은 `false, "Invalid"` 로 거절한다(자리가 영영 반환되지 않는 유령 항목 방지).
  - 요청 인자는 `Validate.string(faction, 가장 긴 진영 이름의 글자 수)` 로 먼저 거른다. 긴 문자열·잘못된 UTF-8 은 판정에 올리지 않고 `Invalid`.
  - `Net.event(Names.Remote.FactionCountsChanged)` 를 `Init` 에서 **미리 만든다**(클라이언트가 `WaitForChild` 로 기다리므로 첫 방송 전에도 리모트가 있어야 컨트롤러가 멈추지 않는다).
  - 방송 간격은 `Heartbeat` 의 `deltaTime` 을 누적해서 잰다. 누적값은 처음에 무한대라서, 처음(또는 한동안 조용했던 뒤)의 첫 변경은 기다리지 않고 곧바로 나가고 그 뒤 변경은 `CountsBroadcastInterval` 마다 합쳐서 나간다. 한 프레임의 여러 변경은 최신 `Seq` 한 번으로 나간다.
  - 이탈하면 Player Attribute `Faction` 은 nil 로 지워진다. 상한은 `Config` 가 얼어 있어 서버 수명 동안 변하지 않으므로 모듈 로드 시 한 번 계산한다(`Init` 전에 `getCaps()` 를 불러도 안전).
  - `getPlayersIn(faction)` 은 문자열이 아니면 빈 목록(nil 이 "진영 미선택자 전부"로 읽히지 않게), `isFull(faction)` 은 알 수 없는 진영도 true(들어갈 수 없으므로).
  - `Init` 을 다시 불러도 연결이 겹치지 않는다(서비스 Janitor 를 먼저 정리한다).

### 3.8 `RelationService` (서버, Priority 25)
```lua
RelationService.canDamage(attacker: Player, victim: Player): boolean
RelationService.canDamageFaction(attackerFaction: string?, victimFaction: string?, sameClan: boolean): boolean
RelationService.isEnemy(attacker: Player, victim: Player): boolean
RelationService.isEnemyFaction(attackerFaction: string?, victimFaction: string?): boolean
RelationService.areSameClan(a: Player, b: Player): boolean
RelationService.setClanResolver(fn: ((a: Player, b: Player) -> boolean)?)   -- nil 이면 기본(항상 false)으로 되돌림
```
- 진영은 `ctx.Services.FactionService.getFaction` 으로 얻는다. 표는 `Config.Relation.Matrix`, 규칙은 `Logic/Relation`.
- `canDamage(a, a)`(자기 자신) = **false**(D-014). 둘 중 하나가 진영 미선택이면 false.
- `areSameClan`: 같은 플레이어면 true, 아니면 resolver 호출. resolver 는 `pcall` 로 감싸고 오류/비불리언 결과는 `false` + `Log.warn`(D-017). resolver 는 **둘의 현재 진영의 클랜**을 비교한다(클랜은 진영별 분리 — 2단계 책임).
- 등록은 한 번에 하나(마지막 등록이 이긴다, 덮어쓰면 `Log.info`).
- 클랜이 있어도 `ClanProtected = false` 인 칸(괴수↔인간)은 같은 클랜이어도 데미지가 들어간다(표가 결정).
- **구현 메모(통합 단계에서 확정 — 계약 외 세부)**
  - `isEnemy(a, a)`(자기 자신)도 false 다(`canDamage` 와 같은 규칙). 진영이 없는 쪽이 있으면 false.
  - `Init` 에서 `Logic/Relation.validate(Data.Factions, Config.Relation.Matrix)` 로 표를 검사한다. 칸이 빠졌거나 boolean 이 아니면 조용히 "데미지 없음"이 되어 버리므로 `error` 로 서비스 `Init` 실패(부팅 로그에 크게)로 알린다.
  - 클랜 판정 함수의 문제는 `Log.warn` 으로 알리되 **같은 문제가 연속되면 한 번만** 찍는다(타격마다 불려서 로그가 폭주하지 않게). 함수를 새로 등록하거나 해제하면 기록을 초기화한다.
  - 플레이어를 받는 판정(`canDamage`, `isEnemy`)을 `Init` 이전에 부르면 `assert` 로 실패한다(프로그래밍 실수를 빨리 드러낸다). 진영 문자열을 받는 판정(`canDamageFaction`, `isEnemyFaction`)은 `FactionService` 가 필요 없다. `setClanResolver` 는 `Init` 이전에 불러도 안전하다(`Init` 이 지우지 않는다).

### 3.9 `SpawnService` (서버, Priority 30)
```lua
SpawnService.CharacterSpawned: Signal   -- :Connect(function(player: Player, character: Model, faction: string) end)
SpawnService.CharacterDied: Signal      -- :Connect(function(player: Player, character: Model, faction: string) end)
SpawnService.registerSpawnProvider(faction: string, fn: (player: Player) -> CFrame?): () -> ()
SpawnService.registerCharacterProvider(faction: string, fn: (player: Player) -> Model?): () -> ()
SpawnService.getPhase(player: Player): string        -- SpawnFlow.Phase 값. 알 수 없는 플레이어는 "Unselected"
SpawnService.getSpawnAt(player: Player): number      -- 대기 중이면 스폰 가능 시각, 아니면 0
```
- `registerSpawnProvider(faction, fn)`: 그 진영 플레이어가 스폰할 때마다 `fn(player)` 를 호출해 **캐릭터 루트의 월드 CFrame** 을 받는다. nil 반환·오류(pcall, `Log.warn`)면 임시 패드 위치로 대체한다. 진영당 하나(나중 등록이 이전 것을 대체, `Log.info`). 반환값은 등록 해제 함수. 3단계(기지)가 군대/민간인에, 5단계가 괴수에 등록한다.
- `registerCharacterProvider(faction, fn)`: `fn(player)` 가 **부모 없는 `Model`**(`Humanoid` 와 `HumanoidRootPart` 필수)을 돌려주면 SpawnService 가 `model.Name = player.Name` → `model:PivotTo(스폰 CFrame)` → `player.Character = model` → `model.Parent = workspace` 로 투입한다. nil·오류·`Humanoid`/`HumanoidRootPart` 없음이면 `Log.warn` 후 기본 휴머노이드(`player:LoadCharacterAsync()`, D-019)로 대체한다. 괴수는 5단계 전까지 기본 휴머노이드. 등록 규칙은 위와 같다.
- 스폰 위치/캐릭터 제작 함수는 **yield 하지 않는 것을 권장**하지만, yield 해도 `Gen` 검사로 안전해야 한다(구현 규칙 아래).
- `Players.CharacterAutoLoads == true` 면 `Init` 에서 `Log.warn` 을 남기고 **코드가 직접 `false` 로 바꾼다**(project.json 이 `false` 로 설정하며 `rojo build` 결과의 `Players` 에서 확인했지만, Studio 의 Rojo 실시간 동기화가 그 속성을 적용하지 못해도 부활이 이 서비스의 대기 규칙대로 동작하도록. 이미 붙은 캐릭터는 무단 캐릭터로 정리한다).
- 임시 스폰 패드: `Start`(또는 `Init`)에서 `Workspace/<Names.Folder.SpawnPads>` 폴더를 만들고, `Data.Factions.List` 의 진영마다 `ModelFactory.create(Data.Factions.Info[f].SpawnPadAssetId)` 를 `Config.Spawn.Pads[f]` 위치로 `PivotTo`, 모든 `BasePart.Anchored = true`. 이미 폴더가 있으면 재사용하지 않고 오류 로그. 지도 단계에서 공급자가 등록되면 패드는 쓰이지 않지만 지우지는 않는다(3단계가 정리).
- 기본 스폰 위치: `SpawnPlacement.padSpawnPosition(패드중심, 패드 PrimaryPart.Size.Y, Config.Spawn.SpawnHeightOffset, Config.Spawn.ScatterRadius, rng:NextNumber(), rng:NextNumber())` → `CFrame.new(Vector3)`. 난수는 `Random.new()` 한 개를 서비스가 보유.

**내부 구현 규칙(구현자 필독)**
1. 플레이어마다 `record = { State = SpawnFlow.State, Janitor }`. 상태가 바뀔 때마다 `setState(record, newState)` 로 Player Attribute `SpawnAt` → `SpawnPhase` 순서로 갱신한다(Attribute 이름은 `Names.Attr`). 값이 같으면 다시 쓰지 않는다. 이 순서는 계약이다: 클라이언트가 `SpawnPhase` 변경 신호에서 `SpawnAt` 을 읽어도 이미 새 값이어야 한다(`spawnservice_sim.spec` 가 `SpawnPhase` 를 쓰는 순간마다 확인한다). `PlayerAdded`(그리고 `Start` 시점에 이미 접속한 `Players:GetPlayers()` 전부)에서 `record` 를 만들고 `SpawnPhase="Unselected"`, `SpawnAt=0` 으로 초기화한다. `PlayerRemoving` 에서 Janitor 정리 + record 삭제(FactionService 의 `Left` 처리와 순서가 뒤바뀌어도 안전해야 한다).
2. `FactionService.FactionChanged` 를 구독(`Init`): `SpawnFlow.onFactionChanged(Config.Faction, record.State, newFaction, now)` → `setState` → `effects.RemoveCharacter` 이면 현재 `player.Character` 를 `Destroy()` 하고 `player.Character = nil`(Gen 이 이미 올라갔으므로 `Died`/`AncestryChanged` 핸들러는 무시된다). 그다음 `tryBegin(player)`(최초 선택은 `FirstSpawnDelay=0` 이므로 곧바로 스폰).
3. 부활/전환 대기 확인은 **`RunService.Heartbeat` 하나**에서 `Config.Spawn.PollInterval` 마다 `record` 들을 돌며 `tryBegin` 호출(대기 중인 플레이어만 검사). `PollInterval` 은 서버 부하를 제어하는 Config 키라서, Heartbeat 를 잘게 쪼개도 이 간격마다만 도는지 `spawnservice_sim.spec` 가 확인한다. `tryBegin` = `SpawnFlow.beginSpawn` 이 상태를 돌려주면 `setState` 후 `task.spawn(doSpawn, player, record, gen, faction)`.
4. `doSpawn` 순서 — **yield 지점마다 `record` 가 아직 유효하고 `record.State.Gen == gen` 인지 확인**하고, 아니면 만든 것을 버리고(`Destroy`) 조용히 종료한다.
   1) 스폰 CFrame 결정(공급자 → 실패 시 패드). 2) `pcall(player.RequestStreamAroundAsync, player, cframe.Position, Config.Spawn.StreamTimeout)`(StreamingEnabled 용, 실패 무시) → 검사. 3) 캐릭터 제작: 공급자가 모델을 주면 위 규칙대로 투입, 아니면 `player:LoadCharacterAsync()`(yield) 후 `character:PivotTo(cframe)` — `pcall` 로 감싼다 → 검사. 4) 실패(오류/캐릭터 nil)면 `SpawnFlow.failSpawn` 으로 재시도 대기. 5) 성공이면 `SpawnFlow.completeSpawn`(nil 이면 캐릭터 `Destroy` 후 종료) → `setState` → `character:SetAttribute(Names.Attr.Faction, faction)` → `Humanoid.Died` 와 `character.AncestryChanged`(부모가 nil 이 되면)를 연결(둘 다 `onDeath(cfg, record.State, gen, now)` 를 호출하고 nil 이면 무시; 이미 죽어 있으면(`Humanoid.Health <= 0`) 즉시 처리) → `CharacterSpawned:Fire`.
5. 사망 처리: `onDeath` 가 상태를 돌려주면 `setState` 후 `CharacterDied:Fire(player, character, faction)`. 캐릭터는 다음 스폰 때까지 그대로 둔다(`LoadCharacterAsync` 가 교체).
6. SpawnService 가 만들지 않은 캐릭터가 `Player.CharacterAdded` 로 나타나면(`Phase ~= "Spawning"`) 제거한다. 대기 단계(Joining/Switching/Dead)에서 낡은 생성 결과가 도착한 경우는 `Log.debug`, 그 밖은 `Log.warn`. **캐릭터 생성(`LoadCharacterAsync`)은 SpawnService 만 호출한다**(다른 단계는 `registerCharacterProvider` 를 쓴다).
7. 시각은 전부 `workspace:GetServerTimeNow()`.

**구현 메모(통합 단계에서 확정 — 계약 외 세부)**
- `Player:LoadCharacter` 는 공식 문서에서 Deprecated 이고 같은 일을 하는 `Player:LoadCharacterAsync()`(yield)가 있다(D-019, 2026-11-09 공식 문서로 확인). 이 서비스는 후자만 쓴다. 문서: "새 캐릭터를 만들면서 이전 캐릭터를 제거하고, `Backpack` 과 `PlayerGui` 를 정리한다". `PlayerGui` 는 `ResetOnSpawn = true` 인 `ScreenGui` 가 다시 만들어지는 동작이므로, **이 프로젝트의 모든 UI(`ScreenGui`)는 `ResetOnSpawn = false`** 로 만든다(진영 선택 화면은 그렇게 한다).
- 문서는 같은 플레이어에게 `CharacterAppearanceLoaded` 가 오기 전에 `LoadCharacterAsync` 를 다시 부르지 말라고 권고한다. 스폰 사이의 간격(`RespawnCooldown` 15초, `SwitchDelay` 15초, `SpawnRetryDelay` 1초)이 그 사이를 벌려 준다. 이 값들을 아주 작게 바꿀 때는 겹치지 않는지 Studio 에서 확인한다.
- 구조: `Record = { State, Janitor(플레이어 수명 연결), CharacterJanitor(현재 캐릭터의 Died/AncestryChanged 연결), Character(마지막으로 확정한 캐릭터) }`. 한 번의 스폰 작업은 `Ticket = { Player, Record, Gen, Faction }` 이고 `isStale(ticket)`(= record 가 바뀌었거나 `Record.State.Gen ~= Gen`)이면 결과를 버린다. `runSpawn` 이 `doSpawn` 을 `xpcall` 로 감싸서, 예기치 않은 오류가 나도 플레이어가 `Spawning` 에 갇히지 않고 재시도 대기(`failSpawn`)로 간다.
- 무단 캐릭터 판별: 이 서비스가 만들었거나 만드는 중인 캐릭터는 약한 키 표(`ownCharacters`)에 표시한다. `CharacterAdded` 가 지연(Deferred)되어 뒤늦게 도착해도 자기 캐릭터를 지우지 않는다. `addRecord` 는 이미 `Player.Character` 가 붙어 있는 플레이어(`CharacterAutoLoads` 가 켜져 있었던 경우)도 같은 규칙으로 정리한다.
- 낡은 생성 결과(`discardStaleCharacter`): 같은 플레이어의 다른 스폰이 진행 중(`Spawning`)이면 지금 보이는 캐릭터가 그쪽 것일 수 있어 건드리지 않고, 이미 확정된 캐릭터(`Record.Character`)도 건드리지 않는다. `LoadCharacterAsync` 가 오류 없이 돌아왔지만 캐릭터를 교체하지 못했다면(여전히 이전 시체) 새 캐릭터로 확정하지 않고 실패로 본다. 생성 도중 전환·이탈·파괴가 있을 때 `LoadCharacterAsync` 가 어떻게 끝나는지(조용히 종료 / 오류 / 취소를 모르고 새 캐릭터를 붙임)는 공식 문서에 없어서, 어느 경우에도 낡은 캐릭터를 파괴하도록 썼고 `spawnservice_sim.spec` 가 세 경우를 모두 시험한다(§9).
- 공급자 방어: 스폰 공급자가 돌려준 CFrame 의 **위치가 유한하지 않으면**(NaN·무한대) 경고 후 패드로 대체한다. 캐릭터 공급자가 **부모가 있는 인스턴스**를 돌려주면(공급자가 계속 쓰는 원본일 수 있어) 건드리지 않고 거부한다. `Model` 이 아니거나 `Humanoid`/`HumanoidRootPart` 가 없으면 그 인스턴스를 `Destroy` 하고 기본 휴머노이드로 대체한다.
- 직접 투입(`installModel`)은 `LoadCharacterAsync` 와 달리 이전 캐릭터(시체)를 스스로 치우지 않으므로 이 서비스가 먼저 `Destroy` 한다. 이 경로는 `Backpack` 도 비우지 않는다(10단계 참고, §8).
- 같은 폴링 틱에 여러 명이 부활하면 `LoadCharacterAsync` 가 한꺼번에 불린다. 계약에 상한 Config 키가 없어서 제한을 두지 않았다(13단계에서 부하가 보이면 틱당 스폰 수 상한 키를 추가).

### 3.10 클라이언트: `FactionSelectController` + `Ui/FactionSelectView`
- `FactionSelectController = { Name = "FactionSelectController", Priority = 50 }`, `Init(ctx)` 에서 View 생성·입력 연결, `Start(ctx)` 에서 서버와 동기화. 외부 공개 함수는 없다(다른 컨트롤러가 의존하지 않는다).
- View(`Ui/FactionSelectView.luau`)는 `FactionSelectView.new(options): View`, `View:Render(viewModel: FactionUiState.ViewModel)`, `View:SetMessage(text: string)`, `View:SetBusy(busy: boolean)`(요청 중 진영 버튼 잠금), `View:Destroy()`, 시그널(`Util/Signal`) `View.SelectRequested(faction)`, `View.ChangeRequested()`, `View.CloseRequested()` 를 제공한다(같은 패키지 안의 약속이므로 구현자가 조정 가능).
- 동작:
  1. `Players.LocalPlayer.PlayerGui` 아래에 `ScreenGui`(이름 `FactionSelect`, `ResetOnSpawn=false`, `DisplayOrder=Config.Ui.FactionSelect.DisplayOrder`)를 코드로 만든다. 에셋 불필요.
  2. 모바일 판정: `UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled` → `Config.Platform.Mobile.UiScale`, 아니면 `Config.Platform.Pc.UiScale` 를 `UIScale.Scale` 로 적용. 버튼은 `Config.Ui.FactionSelect.ButtonHeight` 이상(터치 친화적). 모든 입력은 `TextButton.Activated`(마우스·터치 공통). 모바일 안전 영역(노치)을 고려해 가장자리 여백을 둔다.
  3. 상태 수집: `Players.LocalPlayer` 의 Attribute `Faction`, `SpawnPhase`, `SpawnAt`(`GetAttributeChangedSignal` 로 구독) + 서버 집계 스냅샷. 스냅샷은 `Net.invokeServer(Names.Remote.FactionGetState)`(실패 시 잠시 후 재시도) + `Net.onClientEvent(Names.Remote.FactionCountsChanged, ...)` 를 `FactionUiState.mergeSnapshot` 으로 합친다(먼저 도착한 이벤트와 응답의 순서가 뒤바뀌어도 `Seq` 로 안전).
  4. `FactionUiState.compute({...})` → `View:Render`. 카운트다운이 보이는 동안(또는 대기 단계)에만 `RunService.Heartbeat`(또는 RenderStepped)에서 갱신하고, 그 외에는 이벤트가 있을 때만 갱신한다(상시 매 프레임 재구성 금지).
  5. 버튼 `Activated` → `Net.invokeServer(Names.Remote.FactionSelect, faction)` → `(ok, code)`. 첫 반환값이 nil 이면(서버가 레이트 리밋으로 응답 안 함) `code = "Throttled"`. `View:SetMessage(FactionUiState.messageFor(Strings, code))`(`MessageClearSeconds` 뒤 비움). 성공이면 패널을 닫는다(`MenuOpen=false`). 중복 클릭 방지로 요청 중에는 버튼을 잠근다.
  6. '진영 변경' 버튼은 항상(진영이 있고 패널이 닫혀 있을 때) **화면 위쪽 가운데**에 작게 표시(우상단이 아니다: Roblox 기본 플레이어 목록 같은 CoreGui 가 같은 자리에 더 위로 그려져 가린다. 아래 구현 메모). 누르면 `MenuOpen=true`. 닫기 버튼은 `CanClose` 일 때만.
  7. 카운트다운 문구는 화면 위쪽 가운데에 큼직하게(`Config.Ui.FactionSelect.CountdownTextSize`): '진영 변경' 버튼이 보이는 동안에는 그 **바로 아래 줄**(같은 줄이면 좁은 화면에서 버튼을 가린다), 버튼이 숨겨지는 패널 열림 중에는 맨 위. 알약 폭은 글자만큼 자라되 화면 너비(양쪽 여백 제외)를 넘지 못하고, 넘치면 줄바꿈한다.
  8. 서버 값은 신뢰한다(표시 전용). 클라이언트는 어떤 판정도 확정하지 않는다 — 비활성 버튼은 편의일 뿐이고 서버가 다시 검증한다.
  9. 모든 연결은 Janitor 로 관리. `WaitForChild` 에는 타임아웃을 둔다.
- **구현 메모(통합 단계에서 확정 — 계약 외 세부)**
  - 컨트롤러는 `Init` 에서 View 를 만들고(PlayerGui 가 이미 있으면; 없으면 `Start` 가 `WaitForChildTimeout` 동안 기다려서 만든다) 입력·Attribute 를 연결한다. `Start` 는 방송 구독(`Net.onClientEvent`, 별도 스레드: 서버가 리모트를 만들 때까지 대기할 수 있다)을 먼저 하고 `GetState` 를 조회한다. 조회가 실패(응답 없음·오류)하면 `StateRetrySeconds` 뒤에 다시 시도하고(경고 로그는 한 번만), 그 사이 방송이 먼저 와서 집계가 채워졌다면 재시도를 멈춘다.
  - 갱신은 이벤트가 있을 때만 한다: Attribute·집계 변경은 `task.defer` 로 같은 프레임 안에서 한 번에 합치고, 카운트다운이 보이는 동안에만 `Heartbeat` 에 연결해서 매 프레임 갱신하며 끝나면 연결을 끊는다.
  - 진영 요청 응답 처리: 첫 반환값이 nil(서버 호출 제한)이거나 호출 자체가 오류이면 `Throttled`, `ok == true` 면 `Ok`(패널을 닫는다), `false` 와 문자열 코드면 그 코드, 그 밖은 `Invalid`. 모르는 코드는 빈 메시지. 요청 중에는 컨트롤러(`busy`)와 View(`SetBusy`) 양쪽에서 진영 버튼을 잠근다.
  - 안전 영역: `ScreenGui.ScreenInsets = CoreUISafeInsets`(노치·Roblox 상단 바를 피한다). 막(Backdrop)은 `UIScale` 로 같이 커지므로 `1/배율` 로 줄여서 화면을 덮고, 패널 크기는 `(화면 크기 / 배율) - 여백` 으로 맞춘다. 내용이 화면보다 길면 안쪽 `ScrollingFrame` 이 스크롤한다(모바일 가로 화면). 패널 바깥(막)을 누르면 닫히지만 진영을 고르기 전에는 닫히지 않는다.
  - **위쪽 가운데 배치(리뷰 지적 2건을 함께 고침)**: ① 카운트다운 알약(상단 중앙, 폭 무제한)과 '진영 변경' 버튼(우상단)이 같은 줄에 있어서 서로 가렸다 — 모바일 배율 1.2 의 세로 폰(폭 360~430)은 버튼의 왼쪽 끝이 화면 가운데보다 왼쪽이라 글자가 아무리 짧아도 겹쳤고(알약이 나중에 그려져 버튼 위를 덮음), 가로 폰도 글자 폭에 따라 겹쳤다. 부활·전환 대기 중에는 진영이 있고 패널이 닫혀 있어서 둘이 항상 함께 보인다. ② 우상단 버튼은 PC 의 Roblox 기본 플레이어 목록(CoreGui, 상단 바 바로 아래 우측)과 같은 자리라서 접속자가 몇 명만 돼도 가려지고 입력도 CoreGui 가 먼저 받는다(`CoreUISafeInsets` 는 상단 바 버튼·노치만 피한다). 해결: '진영 변경' 버튼을 **위쪽 가운데**로 옮기고(좌상단은 채팅 창, 아래쪽은 핫바·터치 조작과 겹칠 수 있어서 위쪽 가운데만 기본 UI 와 안 겹친다), 카운트다운은 그 **아래 줄**에 둔다(`placeCountdown`: 위쪽 여백 + 버튼 높이 + `ButtonSpacing`, 올림. 버튼이 숨겨지는 패널 열림 중에는 맨 위로 올라가 패널 안의 전환 경고문을 덮지 않는다). 알약에는 `TextWrapped` 와 `UISizeConstraint`(최대 폭 = 화면 너비 / 배율 - 양쪽 여백, `relayout` 이 화면 크기·회전·배율이 바뀔 때마다 갱신)를 달아 좁은 화면에서는 두 줄로 줄바꿈한다. 세로로 떨어져 있어서 화면 폭·글자 길이와 무관하게 겹칠 수 없고, 글자 폭을 추정할 필요도 없다. 새 Config 키는 없다(`ButtonSpacing`, `ChangeButtonMargin`, `ChangeButtonSize` 재사용, 주석만 바꿈). 시험: `client_ui_sim.spec` 의 "위쪽 가운데 배치" 블록(휴대폰 세로·가로와 PC 화면 6종).
  - **Hud 틀**: 두 요소는 `ScreenGui` 직속이 아니라 새 투명 틀 `Hud`(`Frame`, 입력을 막지 않는다: `Active=false`) 안에 있다. `UIScale` 이 `ScreenGui` 직속 요소의 위치(가운데 `0.5` 같은 비율)까지 곱하는지는 공식 문서에 없다(문서는 부모의 `AbsoluteSize` 를 곱하고 부모와 모든 자식을 비례해서 키운다고만 한다). 그래서 막(Backdrop)과 같은 방식으로 `Hud` 를 `1/배율` 로 줄여 화면과 정확히 같게 맞추고 그 안에 두 요소를 두었다 — 틀 안에서는 위치·크기가 한꺼번에 같은 배율로 커지므로 가운데 정렬·세로 쌓기·폭 제한이 어느 쪽 해석에서도 맞고, 위치 계산에 배율을 섞지 않는다(막 다음에 만들어서 막 위에 그려진다). 우상단 고정 배치는 그 해석에 따라 모바일 배율 1.2 에서 화면 오른쪽 밖으로 밀릴 수도 있었다. 시험의 `world.get("ChangeButton")` 같은 이름 조회는 직계 자식에 없으면 후손에서 찾는다.
  - 기본 플레이어 목록(CoreGui `PlayerList`)을 계속 쓸지는 정하지 않았다(지금은 켜 둔 채 겹치지 않게 배치만 했다). 끄려면 `StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)` 를 12단계에서 결정한다. 실제 모양(가운데 정렬·줄바꿈·겹침, 모바일 배율에서의 정확한 위치)은 가짜 환경이 흉내 내지 못하므로 PROGRESS.md 의 Studio 확인 목록에 있다.
  - 시각·기술 수치는 전부 `Config.Ui.FactionSelect` 에 있다(§4). 코드에는 수치 기본값을 두지 않으며, 키가 빠지면 `Init` 이 `assert` 로 멈춘다(`stage1_consistency.spec` 가 키 존재를 검사).
  - 후속(선택, 12단계에서 함께): 지금 Roblox 전용 파일 안에 있는 순수 규칙(서버 응답 `(accepted, code)` → 메시지 코드, 모바일 판정 → UI 배율, 패널 크기 맞춤)을 `Logic/` 으로 옮기고 Lune 스펙을 붙일 수 있다. 현재는 `tests/unit/faction/client_ui_sim.spec` 가 가짜 GUI 환경에서 그대로 시험한다.

---

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)

| 섹션 | 키 | 값 | 의미 |
|---|---|---|---|
| `Faction` | `MonsterCap` | 10 | 괴수 상한 |
| | `RespawnCooldown` | 15 | 사망 후 부활 대기(초) — 괴수·인간 공통 |
| | `SwitchDelay` | 15 | 진영 전환 후 스폰 대기(초). `RespawnCooldown` 과 별개 키 |
| | `FirstSpawnDelay` | 0 | 최초 선택 후 스폰 대기(초) |
| | `SpawnRetryDelay` | 1 | 캐릭터 생성 실패 후 재시도 간격(초) |
| | `CountsBroadcastInterval` | 0.2 | 집계 방송 합치기 간격(초) |
| `Relation` | `Matrix[공격자][피해자] = {CanDamage, ClanProtected, IsEnemy}` | 사양대로 | 피아 표(§3.2) |
| `Spawn` | `PollInterval` | 0.25 | 대기자 확인 간격(초) |
| | `Pads[진영] = {x,y,z}` | 괴수 {-100,21,0} / 군대 {0,21,0} / 민간인 {100,21,0} (3b: 지면 GroundY 20 위로 올림) | 임시 스폰 패드 중심 |
| | `SpawnHeightOffset` | 5 | 패드 윗면 위 스폰 높이 |
| | `ScatterRadius` | 20 | 패드 위 흩어짐 반경 |
| | `StreamTimeout` | 3 | `RequestStreamAroundAsync` 대기 한도(초) |
| `Ui` | `FactionSelect.*` | 크기·색(§Config/Ui.luau) | UI 수치 |
| | `FactionSelect.CornerRadius` `TitleTextSize` `LabelTextSize` `DescTextSize` `ButtonTextSize` `BackdropTransparency` `ScrollBarThickness` `RowExtra` | 10 / 30 / 28 / 20 / 24 / 0.35 / 8 / 6 | 시각 보조 수치(통합 단계에서 View 의 코드 상수를 Config 로 옮김) |
| | `FactionSelect.ColumnNameWidth` `ColumnCountWidth` `ColumnDescWidth` `ColumnHintWidth` | 0.6 / 0.4 / 0.62 / 0.36 | 진영 버튼 안 가로 배분(이름+인원 = 1, 설명+힌트 < 1; 스펙이 검사) |
| | `FactionSelect.WaitForChildTimeout` `StateRetrySeconds` | 10 / 2 | 클라이언트 기술 수치(PlayerGui 대기 한도 초, 집계 조회 재시도 간격 초 — 서버 호출 제한 1/초보다 길게) |
| `Strings` | `Faction`, `FactionDesc`, `FactionSelect`, `Countdown`, `SelectResult` | 한국어 | UI 문자열 |
| `Net` | `RateLimitOverrides["Faction.Select"]`, `["Faction.GetState"]` | {PerSecond=1, Burst=3} | 요청 제한 |
| `Game` | `MaxPlayers` | 100 | (기존) 서버 최대 인원 |

- 상한 공식은 코드(Logic)에 있고 수치(10, 100)는 Config 에만 있다. 코드에 15, 10, 45 같은 게임플레이 숫자를 직접 쓰지 않는다.
- 새 Config 키가 필요하면 직접 추가하지 말고 요청 사항으로 보고한다(스캐폴딩은 설계자 소유).

## 5. Names (이미 `src/shared/Names.luau` 에 추가됨)

| 구분 | 이름 | 값 | 설명 |
|---|---|---|---|
| `Attr` | `Faction` | `"Faction"` | Player(진영 미선택이면 nil), Character(스폰 시 SpawnService 가 설정). 값은 `Names.Faction` 문자열 |
| `Attr` | `SpawnPhase` | `"SpawnPhase"` | Player. `SpawnFlow.Phase` 값. 서버가 설정, 클라이언트는 읽기만 |
| `Attr` | `SpawnAt` | `"SpawnAt"` | Player. 스폰 가능 시각(`GetServerTimeNow` 기준), 대기 중이 아니면 0 |
| `Attr` | `OwnerUserId` | `"OwnerUserId"` | 플레이어 소유 Instance(차량·건설물)의 소유자 UserId — 10단계 파밍 정리 규약 |
| `Tag` | `Farmed` | `"Farmed"` | 파밍으로 얻은 아이템/부품/차량(§8) |
| `Remote` | `FactionSelect` | `"Faction.Select"` | RemoteFunction C→S |
| `Remote` | `FactionGetState` | `"Faction.GetState"` | RemoteFunction C→S |
| `Remote` | `FactionCountsChanged` | `"Faction.CountsChanged"` | RemoteEvent S→모든 클라이언트 |
| `Folder` | `SpawnPads` | `"SpawnPads"` | Workspace, 임시 스폰 패드 |

`Names.luau` 는 공용 파일이다. 구현 중 **새 이름이 꼭 필요하면** 자기 항목만 `Edit` 로 추가해도 된다(기존 값 변경 금지, 같은 섹션 안에서 값 중복 금지).

## 6. 리모트 프로토콜

공통: `Net.func / Net.event` 로만 접근(이름은 `Names.Remote`). 서버 수신은 `Net.onServerInvoke`, 서버→클라이언트는 이벤트만(`InvokeClient` 금지).

| 이름 | 종류·방향 | 인자 | 반환/페이로드 | 서버 검증 |
|---|---|---|---|---|
| `Faction.Select` | RemoteFunction, C→S | `faction: string` | `(ok: boolean, code: string)`. `code` ∈ `"Ok" "Same" "Full" "Invalid"`. 레이트 리밋에 걸리면 서버가 응답하지 않아 **nil** | 레이트 리밋(`Config.Net`, 1/초·버스트 3) → `type(faction)=="string"` → `FactionRules.isFaction` → 상한(`canJoin`) → 확정 시 `Faction` Attribute·집계·`FactionChanged`. 클라이언트가 보낸 다른 값(플레이어, 인원 수 등)은 없다 |
| `Faction.GetState` | RemoteFunction, C→S | 없음 | `Snapshot` | 레이트 리밋. 인자 무시 |
| `Faction.CountsChanged` | RemoteEvent, S→모든 클라이언트 | `Snapshot` | — | 서버만 발화. 변경이 있을 때 `CountsBroadcastInterval` 로 합쳐서 |

`Snapshot` 형식(`FactionUiState.Snapshot`): `{ Seq: number, Counts: { Monster: number, Military: number, Civilian: number }, Caps: { 같은 키: number } }`. `Seq` 는 서버가 집계가 바뀔 때마다 1씩 올리는 정수(서버 시작 시 0). 클라이언트는 `Seq` 가 더 큰 것만 채택한다(늦은 접속·순서 뒤바뀜 대응).
클라이언트가 Attribute 로 받는 값(별도 리모트 없음): Player `Faction`, `SpawnPhase`, `SpawnAt`.

## 7. 수명주기·Priority

| 이름 | Priority | Init(대기 금지) | Start |
|---|---|---|---|
| `FactionService` | 20 | `Signal.new()`(모듈 로드 시), `Net.onServerInvoke` 2개 연결, `PlayerRemoving` 연결, Heartbeat 방송 연결 | (없음) |
| `RelationService` | 25 | 기본 resolver 설정 | (없음) |
| `SpawnService` | 30 | `FactionChanged` 구독, `PlayerAdded`/`PlayerRemoving`/Heartbeat 연결, 이미 접속한 플레이어 record 생성 | 임시 패드 생성(순서상 Init 에서 해도 무방) |
| `FactionSelectController` | 50 | View 생성 | 서버와 동기화(`GetState` 재시도) |

순서: `FactionService.Init` → `RelationService.Init` → `SpawnService.Init`. SpawnService 는 `Init` 에서 `ctx.Services.FactionService.FactionChanged:Connect` 를 호출한다(시그널이 모듈 로드 시 이미 있으므로 안전). 접속해 있던 플레이어에 대해서는 `FactionService` 가 별도 처리할 것이 없다(진영 미선택 상태).

## 8. 다음 단계가 의존하는 계약

| 의존하는 단계 | 계약 |
|---|---|
| 2단계(저장·클랜) | `RelationService.setClanResolver(fn(a, b) -> boolean)` 주입. `FactionService.FactionChanged`(진영 전환 시 "현재 진영의 클랜 자동 적용"). 인간↔인간 데미지의 포인트는 `RelationService.isEnemy` 가 false 이므로 기본 0(D-008) |
| 3단계(기지·지도) | `SpawnService.registerSpawnProvider(Military/Civilian/…)`. 임시 패드(`Workspace.SpawnPads`)를 지도 생성 시 정리하되, **군대/민간인(그리고 5단계 전까지 괴수)의 스폰 공급자를 반드시 등록**하고 nil 을 돌려주지 않는다(패드를 지운 뒤 nil 이 나오면 서비스는 메모리에 남은 옛 패드 좌표로 스폰해서 캐릭터가 허공에 떨어진다). 공급자가 돌려주는 CFrame 은 **캐릭터 루트(`HumanoidRootPart`)의 월드 CFrame** 이다 |
| 4단계(전투) | 데미지 적용 직전 `RelationService.canDamage(attacker, victim)`(서버). `SpawnService.CharacterSpawned`(기본 장비 지급 훅), `CharacterDied` |
| 5단계(괴수) | `SpawnService.registerCharacterProvider("Monster", fn)`, `registerSpawnProvider("Monster", fn)`. `RelationService.isEnemy`/`getCounts` 로 인간 목록(감지). 괴수 선택 단계의 "어느 괴수로 스폰할지" 선택 UI는 5단계가 추가. `registerCharacterProvider` 의 `fn` 은 **부모 없는 `Model`**(`Humanoid` 와 `HumanoidRootPart` 필수)을 돌려주고, SpawnService 가 `Name = 플레이어 이름` → `PivotTo(스폰 CFrame)` → 이전 시체 `Destroy` → `Player.Character` 지정 → `workspace` 부모 지정을 한다. 부모가 있는 인스턴스는 거부된다. 공급자는 yield 해도 안전하지만 가급적 즉시 반환할 것 |
| 6~8단계 | `FactionService.getFaction`, `getPlayersIn`, `CharacterSpawned` |
| 10단계(파밍) | `FactionService.FactionChanged` 를 구독하고 `reason == "Switch"`(그리고 필요하면 `"Left"`)일 때 `oldFaction == "Civilian"` 이던 플레이어의 파밍 소지품을 제거한다. 규약: ① 파밍으로 얻은 **Tool/부품/차량/설치물 Instance 에 `CollectionService` 태그 `Names.Tag.Farmed`** 를 붙인다. ② 플레이어 소유 월드 Instance(차량·설치물)에는 Attribute `Names.Attr.OwnerUserId = player.UserId` 도 붙인다. ③ 정리 대상 = `Player.Backpack`·`Player.Character`·`StarterGear` 안의 Farmed 태그 Instance + `OwnerUserId` 가 일치하는 Farmed 월드 Instance. 포인트로 해금한 것(태그 없음)은 건드리지 않는다. 1단계는 태그·Attribute 이름만 정의하고 정리 로직은 만들지 않는다. 시그널은 전환 확정 직후(캐릭터 제거 직전/직후 모두 가능, 같은 프레임)에 발화한다. 주의: 기본 휴머노이드 경로의 `LoadCharacterAsync` 는 `Backpack` 을 비우지만 **캐릭터 공급자 경로(커스텀 모델)는 비우지 않는다** — 사망 시 파밍 아이템 삭제는 `SpawnService.CharacterDied` 로 직접 처리할 것 |
| 11단계(무전) | `FactionService.FactionChanged`(군대 진입 시 공용 주파수 자동 참가), `getFaction` |
| 12단계(모바일) | `Config.Ui` 와 `Config.Platform` 배율 사용 방식을 `FactionSelectView` 가 선례로 제공(모바일 판정 = 터치 가능 + 키보드 없음). **모든 UI `ScreenGui` 는 `ResetOnSpawn = false`**(`LoadCharacterAsync` 가 스폰마다 `PlayerGui` 를 정리한다). 후속: 지금 Roblox 전용 파일 안에 있는 순수 규칙(서버 응답 → 메시지 코드, 모바일 판정 → UI 배율, 패널 크기 맞춤)을 `Logic/` 으로 옮기고 Lune 스펙을 붙일 수 있다(§3.10 구현 메모). **모바일 점검 항목(1단계에서 이월)**: '진영 변경' 버튼(위쪽 가운데)과 그 아래 카운트다운의 배치를 에뮬레이터의 가로·세로 해상도별로 확인하고(겹침·화면 밖 잘림·줄바꿈), Roblox 기본 CoreGui(플레이어 목록·채팅·핫바·터치 조작)와의 충돌 여부와 플레이어 목록을 끌지(`SetCoreGuiEnabled`)를 정할 것(§3.10 구현 메모) |
| 13단계(성능) | 같은 폴링 틱에 여러 명이 부활하면 `LoadCharacterAsync` 가 한꺼번에 불린다(계약에 상한 키가 없어 제한을 두지 않았다). 부하가 보이면 `Config.Spawn` 에 틱당 스폰 수 상한 키를 추가할 것 |
| 공통 | Player Attribute `Faction`(문자열, 클라이언트에서도 읽기 가능), Character Attribute `Faction`. **캐릭터 생성은 `SpawnService` 만 한다.** 데미지/포인트 확정은 서버만 |

시그널 규약: `FactionChanged(player, newFaction, oldFaction, reason)`. `reason ∈ {"Initial","Switch","Left"}`. 핸들러는 `Signal` 이 `task.spawn` 으로 실행하므로 오류가 다른 핸들러에 영향을 주지 않고, 핸들러에서 yield 해도 요청 처리는 막히지 않는다.

---

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름)

스펙 위치: `tests/unit/faction/*.spec.luau`(순수 로직), `tests/unit/tools/*.spec.luau`(도구). 시간은 숫자로 주입, 난수는 값으로 주입한다. 스펙 형식은 `tests/framework.luau` 머리말. Roblox 연결부(서비스·컨트롤러·View)는 Lune 에서 그대로 `require` 할 수 없으므로, 아래 "시뮬레이션 스펙"이 **실제 소스를 가짜 Roblox 환경에서 실행**해서 §3 의 내부 규칙(동기 구간, 낡은 사건 무시, 방송 합치기, 화면 갱신 등)을 확인한다. 가짜 환경이 흉내 내지 못하는 것(실제 렌더링·복제 타이밍·터치 입력·엔진의 `LoadCharacterAsync` 세부)은 `PROGRESS.md` 의 "사용자 직접 확인 목록"으로 남긴다.

| 사양 문장 | 스펙 파일 | 테스트 이름(대표) |
|---|---|---|
| "서버 최대 100명 … 괴수 상한 10명 … 각 상한 = (최대인원-괴수상한)/2" | `factionrules.spec` | "최대 100명·괴수 상한 10이면 괴수 10, 군대 45, 민간인 45" / "군대와 민간인 상한은 (최대인원-괴수상한)/2 이다(최대 60, 괴수 10 → 25)" / "나누어떨어지지 않으면 내림한다(최대 91, 괴수 10 → 40, D-010)" / "괴수 상한이 최대 인원보다 크면 최대 인원으로 제한되고 인간 상한은 0" |
| "진영은 3개" | `factionrules.spec`, `stage1_consistency.spec` | "isFaction 은 세 진영만 참이고 소문자·nil·숫자·테이블은 거짓" / "Data.Factions.List 가 Names.Faction 과 일치" |
| "꽉 찬 진영은 비활성화한다" | `factionrules.spec`, `factionui.spec` | "summarize 는 Count == Cap 이면 Full" / "canJoin 은 가득 찬 진영에 거짓" / "꽉 찬 진영 버튼은 비활성" |
| "진영은 언제든 바꿀 수 있다(상한 적용)" | `factionrules.spec` | "다른 진영으로 전환하면 Ok(Kind=Switch)" / "가득 찬 진영으로 전환하면 Full" / "마지막 한 자리: 44/45 는 Ok, 45/45 는 Full" |
| 최초 선택 / 같은 진영 재선택 무시 | `factionrules.spec`, `spawnflow.spec` | "최초 선택은 Kind=Initial" / "같은 진영 재선택은 Same(자기 진영이 꽉 차도)" / "같은 진영 재선택은 상태를 바꾸지 않는다" |
| 알 수 없는 입력 | `factionrules.spec` | "알 수 없는 값은 Invalid" |
| "접속 시 진영 선택 UI … 인원 n/상한" | `factionui.spec` | "진영이 없으면 선택 화면이 열려 있고 닫을 수 없다" / "countText 는 'n/상한' 문자열" / "스냅샷이 없으면 모든 버튼 비활성, 인원은 '-'" / "현재 진영 버튼은 비활성이고 현재 표시" / "진영 변경 버튼은 진영이 있고 패널이 닫혀 있을 때만" / "버튼은 Data.Factions 순서" / "전환 경고는 이미 진영이 있을 때만" |
| 스냅샷 복제(늦게 접속) | `factionui.spec` | "mergeSnapshot: 더 큰 Seq 만 채택" / "낡은·같은 Seq 무시" / "형식이 틀린 값 무시" / "현재가 nil 이면 채택" |
| 카운트다운 | `factionui.spec`, `respawntimer.spec` | "부활 대기 중 '부활까지 n초'" / "전환 중 '진영 전환 중… n초'" / "살아 있으면 카운트다운 없음" / "남은 시간이 0 이면 숨김" |
| "사망 페널티 없음. … 부활 쿨타임 15초" | `respawntimer.spec`, `spawnflow.spec` | "사망 시각 + 쿨타임 = 준비 시각(15초)" / "경계 시각에 준비됨(now == deadline)" / "남은 시간은 0 미만이 되지 않는다" / "secondsLeft 는 올림(14.0000001 → 14)" / "사망 후 Dead, SpawnAt = now + RespawnCooldown(괴수·인간 같음)" / "사망해도 진영은 유지된다(페널티 없음)" |
| "바꾸면 … 새 진영으로 리스폰한다(전환 대기 시간은 Config, 임시 15초)" | `spawnflow.spec`, `spawnservice_sim.spec` | "최초 선택은 대기 없이 즉시 스폰(Joining, SpawnAt = now)" / "전환하면 SwitchDelay 뒤에 스폰(Switching)" / "전환 시 현재 캐릭터 제거 효과" / "부활 쿨타임과 전환 대기는 서로 다른 키(값을 다르게 설정해 검증)" / "사망 중 전환하면 둘 중 늦은 시각(D-012)" / "사망 중 연속으로 전환해도 사망으로 정해진 부활 시각이 하한으로 남는다(SwitchDelay < RespawnCooldown)" / "SwitchDelay 가 0 이어도 연속 전환으로 부활 쿨타임을 줄일 수 없다(D-012 악용 방지)" / "전수 탐색: SwitchDelay 와 전환 시각이 어떤 조합이어도 연속 전환은 부활 시각을 앞당기지 못한다" / "사망·생성 실패로 정해진 스폰 가능 시각은 연속 전환을 포함한 어떤 사건열에서도 앞당겨지지 않는다(D-012)" / (`spawnservice_sim.spec`) "사망 중 전환한 뒤 그 대기 중에 다시 전환해도 부활 쿨타임이 끝나기 전에는 스폰하지 않는다(SwitchDelay 2 / 0)" / "사망 중에 진영을 두 번 바꿔도(전환 → 대기 중 재전환) 남은 부활 시각이 유지되고 자리·집계는 마지막 선택을 따른다(D-012)" / "이탈하면 Unselected 와 캐릭터 제거" |
| (경쟁 상태) | `spawnflow.spec` | "낡은 Gen 의 completeSpawn/onDeath/failSpawn 은 무시(nil)" / "스폰 중 진영을 바꾸면 completeSpawn 이 nil" / "준비되지 않으면 beginSpawn nil" / "beginSpawn 은 한 번만 성공" / "입력 상태를 변경하지 않는다(freeze 한 입력 허용)" / "RespawnTimer.isReady 와 SpawnFlow.isReady 가 같은 판정" |
| 스폰 흩어짐 | `spawnplacement.spec` | "radius 0 이면 중심" / "u=0 은 중심, 오프셋은 항상 반경 이내" / "y = 패드 중심 + 높이/2 + 오프셋" / "같은 입력은 같은 결과" |
| "괴수↔인간: 적" | `relation.spec` | "괴수↔인간은 양방향 적이고 데미지 가능(같은 클랜 여부 무관)" |
| "괴수↔괴수: 항상 데미지 없음" | `relation.spec` | "괴수↔괴수는 sameClan 값과 무관하게 데미지 없음, 적도 아님" |
| "인간↔인간 … 공격 가능. 단 같은 클랜이면 데미지 없음" | `relation.spec` | "군인↔군인, 민간인↔민간인, 군인↔민간인(양방향)은 공격 가능" / "같은 클랜이면 인간끼리 데미지 없음" / "인간끼리는 적이 아니다(포인트 기준, D-008)" |
| 안전한 기본 | `relation.spec` | "nil·알 수 없는 진영은 데미지 없음/적 아님" / "validate: 모든 쌍·세 필드 boolean, 칸 누락·비불리언 검출" / "실제 Config.Relation.Matrix 가 validate 통과" |
| 사양 표가 Config 에 있다 | `stage1_consistency.spec` | "Config.Relation 이 Names.Faction × Names.Faction 전부를 덮는다" / "Config.Faction 에 RespawnCooldown 과 SwitchDelay 가 별개 키, 모두 0 이상 숫자" / "기본 Config 로 상한이 10/45/45" |
| 스캐폴딩 정합 | `stage1_consistency.spec` | "Strings.Faction/FactionDesc 가 모든 진영을 덮는다" / "Strings.SelectResult 가 FactionRules.Code 전부 + Throttled 를 덮는다" / "Config.Spawn.Pads 가 모든 진영을 덮고 {x,y,z}" / "Data.Factions 의 SpawnPadAssetId 가 Assets/Spawn 에 있다" / "Net.RateLimitOverrides 키가 모두 Names.Remote 값" / "Names.Remote 의 Faction 리모트 이름 형식" |
| 도구 | `requires.spec`, `apinames.spec` | §11 의 항목 |

**시뮬레이션 스펙(통합 단계에서 추가 — Roblox 연결부를 가짜 환경에서 실행)**

| 스펙 | 실행하는 진짜 소스 | 확인하는 것 |
|---|---|---|
| `services.spec` (+ `tests/support/ServiceWorld.luau`) | `FactionService`, `RelationService`, `Net`, `Config` 집계 등 | 선택·전환·이탈이 yield 없는 한 번의 동기 구간에서 확정되고 `FactionChanged` 가 모든 갱신 뒤에 발화됨, 마지막 한 자리 경쟁, 상한, 잘못된 입력, 레이트 리밋(`Net`), `Seq` 와 방송 합치기, 복사본 반환, 이탈 자리 반납, 피아 판정 창구(표·자기 자신·진영 미선택·클랜 판정 훅 오류 처리) |
| `spawnservice_sim.spec` | `SpawnService` + `SpawnFlow`/`SpawnPlacement` 등 (+ 통합 블록은 진짜 `FactionService`) | 최초 선택 즉시 스폰, 사망·부활 쿨타임, 전환 대기·캐릭터 제거, 사망 중 전환과 그 대기 중 재전환에도 남은 부활 시각 유지(D-012, `SwitchDelay` 2·0), 이탈(순서가 뒤바뀌어도 안전), 낡은 사건 무시(Gen), 생성 실패·재시도, 무단 캐릭터 제거, 스폰 공급자·캐릭터 공급자, Deferred 이벤트 전달, **낡은 생성 결과 폐기**(엔진이 생성 도중의 취소를 조용히 끝냄·오류·"취소를 모르고 새 캐릭터를 붙임" 중 무엇으로 다루든 전환·이탈 뒤 낡은 캐릭터가 남지 않고 Spawned/Died 도 나가지 않음, 양보 없는 `LoadCharacterAsync` + Deferred 에서도 자기 캐릭터를 지우지 않음, `CharacterSpawned` 핸들러 안의 이탈, workspace 에 올린 뒤 오류로 끝난 캐릭터 폐기, 스트리밍·공급자 대기 중 전환·이탈), **복제 계약**(`SpawnPhase` 를 쓰는 순간 `SpawnAt` 이 이미 새 값 = `SpawnAt → SpawnPhase` 순서, `PollInterval` 간격 제한), 여러 명 동시 처리. **통합 블록(`1단계 통합: 진짜 FactionService 와 SpawnService`)**: 진영 선택 리모트 → 확정 → 스폰 → 사망·부활·전환·이탈이 두 서비스의 시그널 인자·Attribute 이름·`Init` 순서로 실제로 맞물림, 방송 합치기, 무작위 진영 이동에서 상한·집계 불변식 |
| `client_ui_sim.spec` | `FactionSelectController`, `FactionSelectView`, `FactionUiState` 등 | 화면 구성(`ResetOnSpawn=false`, 안전 영역, 버튼 3개), 집계·Attribute 반영(`Faction`·`SpawnPhase`·`SpawnAt` 은 하나씩만 바뀌어도 갱신이 예약됨), 낡은 `Seq` 무시, 조회 재시도, 버튼 요청과 응답 코드 메시지, 중복 요청 잠금, 카운트다운 갱신과 `Heartbeat` 연결 정리, PC/모바일 배율, 화면 크기에 맞춘 패널, 위쪽 가운데 배치(휴대폰 세로·가로·PC 화면 6종에서 '진영 변경' 버튼과 카운트다운이 같은 `Hud` 틀 안에서 세로로 떨어져 겹칠 수 없는 구조, 알약 최대 폭 = 화면 너비 - 양쪽 여백, `Hud` 는 `1/배율` 로 화면을 정확히 덮고 입력을 막지 않음, 회전·배율 변경 시 재계산), 정리(teardown) |

이 스펙들은 변이 시험(핵심 줄을 일부러 망가뜨려 스펙이 잡는지 확인)을 통과했다. 가짜 환경은 스펙 파일 안(또는 `tests/support`)에 있으며 실제 소스는 수정 없이 그대로 읽는다.

**낡은 생성 결과 방어와 변이 시험(1단계 리뷰 후 보강)**: 처음의 가짜 엔진은 "`LoadCharacterAsync` 가 도중에 파괴되면 조용히 끝난다"고만 가정해서, 서비스의 폐기 줄(`discardStaleCharacter` 의 `made:Destroy()` 등)을 지워도 모든 스펙이 통과했다(방어가 막으려는 바로 그 가정을 시험이 박아 둔 셈). 공식 문서는 생성 도중의 파괴·이탈 시 동작을 적지 않았으므로 `spawnservice_sim.spec` 의 `buildWorld` 옵션이 엔진의 가능한 동작을 가정한다: `loadOnCancel`(`"silent"` 기본 / `"error"` / `"deliver"` = 취소를 모르고 새 캐릭터를 붙여 끝까지 진행), `leaveKeepsInflight`(나가도 부모 없는 생성 중 모델을 엔진이 치우지 않음), `loadNoYield`(양보 없이 반환), `loadErrorsAfterAttach`(workspace 에 올린 뒤 오류), `keepQueuedAfterDisconnect`(Disconnect 뒤에도 대기열 호출이 실행됨 — 문서(Events → Deferred events)는 `Disconnect()` 가 대기 중인 호출을 버리고 `Destroy()` 로 끊긴 연결만 실행한다고 하므로 문서와 다른 가정이고, 가짜 엔진의 기본 동작은 문서와 같다). 서비스는 어느 경우에도 낡은 캐릭터를 남기면 안 된다.
- **지우면 스펙이 실패하는 줄**(변이 시험으로 확인): `discardStaleCharacter` 의 `made:Destroy()`·`player.Character = nil`·Spawning 단계 보호 / `loadDefaultCharacter` 의 `claimCharacter(made)`(양보 없는 `LoadCharacterAsync` + Deferred) / `createCharacter` 의 오류 시 `made:Destroy()` / `isStale` 의 두 조건 / `doSpawn` 의 yield 뒤 낡음 검사 / `handleDeath` 의 records 검사(`CharacterSpawned` 핸들러 안의 이탈) / `onCharacterAdded` 의 records 검사(엔진이 `Disconnect` 뒤에도 대기열 호출을 전달한다고 가정한 "심층 방어" 시험) / `setState`·`addRecord` 의 `SpawnAt → SpawnPhase` 기록 순서 / `onHeartbeat` 의 `PollInterval` 제한. (클라이언트 쪽은 `FactionSelectController` 가 `Faction`·`SpawnPhase`·`SpawnAt` 을 각각 구독하는지 `client_ui_sim.spec` 가 속성 하나씩만 바꿔서 본다.)
- **스펙으로 구분되지 않는 줄**(다른 줄과 겹치거나 현재 구조에서는 닿을 수 없는 이중 방어 = 동등 변이): `onCharacterAdded` 의 Spawning 단계 `claimCharacter`(`loadDefaultCharacter` 의 표시와 같은 일), `discardStaleCharacter` 의 `made == record.Character` 검사(`loadDefaultCharacter` 가 이미 nil 로 바꿈), `failAttempt` 의 records 검사(`isStale` 를 통과한 뒤에만 불려서 `runSpawn` 의 예기치 않은 오류 경로에서만 닿음), `finishSpawn` 의 `completeSpawn == nil` 분기(직전 `isStale` 검사와의 사이에 양보가 없음), `removeCurrentCharacter` 의 `CharacterJanitor:Cleanup()`·`record.Character = nil`(Gen 검사와 `player.Character = nil` 이 같은 일을 함). 이 줄들을 지워도 동작은 같거나 심층 방어만 사라진다.
- 실제 엔진이 어느 동작인지는 Studio 에서 확인한다(§10, `PROGRESS.md` 의 "사용자 직접 확인 목록").

---

## 10. 결정·위험·미결

### 결정 (`docs/DECISIONS.md` D-010~D-026 에 기록됨)
- **D-010** 인간 상한 = `floor((MaxPlayers - 괴수상한) / 인간 진영 수)`. 나머지는 버린다(예: 91명이면 40/40, 1자리 미사용). 최대 인원은 `Config.Game.MaxPlayers`(Roblox `Players.MaxPlayers` 가 아님).
- **D-011** 자리는 "진영 소속" 기준: 선택 확정 즉시 새 진영 자리를 차지하고 옛 자리를 반납한다. 사망·전환 대기 중에도 점유한다(대기 중 다른 사람이 가로채지 못하게).
- **D-012** 최초 선택은 대기 0(`FirstSpawnDelay`), 전환은 `SwitchDelay`. 사망 중 전환하면 `max(남은 부활 시각, 지금 + SwitchDelay)`(전환으로 부활 쿨타임을 단축하는 악용 방지). 이 하한은 전환 대기(`Switching`) 중의 재전환에도 이어진다(§3.4 "부활 시각 하한"). 같은 진영 재선택은 무시(`Same`).
- **D-013** 진영 전환 시 현재 캐릭터는 `Destroy()` 로 즉시 제거한다(사망으로 취급하지 않음 → 부활 쿨타임이 아니라 전환 대기 적용).
- **D-014** 피아 표는 세 필드(`CanDamage`, `ClanProtected`, `IsEnemy`). 군인↔민간인은 공격 가능하지만 `IsEnemy=false`(포인트 농사 방지, D-008과 일치). 자기 자신·진영 미선택·알 수 없는 진영은 데미지 없음. 자기 폭발 등 자해는 4단계가 별도 규칙으로 다룬다.
- **D-015** 임시 스폰: 진영별 임시 패드 3개(회색 박스, 월드 좌표 Config). 괴수는 5단계 전까지 일반 휴머노이드.
- **D-016** 집계 복제: `RemoteFunction`(초기 상태) + `RemoteEvent`(변경 방송, `Seq` 로 순서 보장). 스폰 상태는 Player Attribute(`SpawnPhase`, `SpawnAt`)로 복제.
- **D-017** 클랜 판정 훅의 오류는 "클랜 아님"으로 처리(피해를 막지 않는 쪽)하고 경고 로그.
- **D-018** 정적 점검 도구의 한계와 예외 규칙(§11).
- **D-019** 캐릭터 생성은 `Player:LoadCharacterAsync()` 를 쓴다(`Player:LoadCharacter` 는 공식 문서에서 Deprecated).
- **D-020** Roblox 연결부(서비스·컨트롤러·View)도 가짜 Roblox 환경에서 실제 소스를 실행하는 시뮬레이션 스펙으로 시험한다(§9).
- **D-021** 진영 선택 전에는 화면을 닫을 수 없다(관전 없음). 선택 뒤 '진영 변경' 버튼은 위쪽 가운데, 카운트다운은 그 아래 줄(투명 `Hud` 틀 안). 기본 플레이어 목록을 끌지는 12단계에서 정한다.
- **D-022** D-012 보강: 사망으로 정해진 부활 시각 하한은 전환 대기 중의 재전환에도 이어진다(몇 번을 바꿔도 쿨타임을 줄일 수 없다). 부활 확인은 `PollInterval` 간격이라 최대 그만큼 늦을 수 있다.
- **D-023** `Players.CharacterAutoLoads = false`(프로젝트 설정이 안 먹으면 `SpawnService.Init` 이 경고 후 코드로 끈다). 서비스가 만들지 않은 캐릭터는 제거한다.
- **D-024** 낡은 캐릭터 생성 결과(생성 도중 전환·이탈·파괴)는 엔진이 어떻게 끝내든 파괴하고 시그널도 내보내지 않는다. 실제 엔진 동작은 Studio 에서 확인한다.
- **D-025** 스폰 공급자(캐릭터 루트의 월드 CFrame)와 캐릭터 공급자(부모 없는 `Model`)는 진영당 하나, 실패하면 임시 패드·기본 휴머노이드로 대체한다. 부모 있는 인스턴스는 거부한다.
- **D-026** 진영 전환 연타는 별도 쿨다운 없이 요청 제한(초당 1회, 버스트 3)만 둔다. 악용이 보이면 쿨다운 키를 추가한다.

### 위험
- **서버 인원과 상한 불일치**: Creator Dashboard 의 최대 인원이 100 이 아니면 상한 합계가 실제 수용 인원과 달라진다(PROGRESS 의 수동 확인 항목).
- **`LoadCharacterAsync` 와 StreamingEnabled**: 캐릭터가 원점에 생성됐다가 `PivotTo` 로 이동하므로 클라이언트가 순간적으로 다른 위치를 스트리밍할 수 있다 → `RequestStreamAroundAsync` 로 완화(실패해도 진행). Studio 육안 확인 항목.
- **임시 패드 좌표가 지도와 겹칠 수 있음**: 3단계가 지도를 만들 때 패드를 정리해야 한다(§8).
- **커스텀 캐릭터(5단계 공급자)**: `Player.Character` 를 직접 설정하는 방식이라 `Humanoid`/`HumanoidRootPart` 계약을 지키지 않으면 스폰이 실패→기본 캐릭터로 대체된다(경고 로그).
- **`roblox.yml` 의 메서드 정보 부족**(도구 B): `structs` 에 메서드가 있는 클래스는 `BasePart, Camera, DataModel, EnumItem, Event, Instance, Plugin, RunService, Script, Terrain, Workspace` 뿐이다. `Player:LoadCharacterAsync`, `Players:GetPlayers`, `RemoteEvent:FireClient` 같은 대부분의 메서드 이름은 파일에 없다 → 허용 목록 의존도가 크다(§11).
- 부활 폴링 간격(0.25초)만큼 실제 부활이 늦을 수 있다(`PollInterval` 로 조정).
- **생성 도중 전환·이탈·파괴 때 `LoadCharacterAsync` 가 어떻게 끝나는지는 공식 문서에 없다**: 조용히 끝나거나, 오류를 내거나(예: "player not in world"), 취소를 모르고 끝까지 진행할 수 있다. 서비스는 어느 경우에도 낡은 캐릭터를 남기지 않게 쓰였고 가짜 엔진이 세 경우를 모두 시험하지만(§9), 실제 엔진이 어느 쪽인지는 Studio 에서 확인한다(`PROGRESS.md` 의 "사용자 직접 확인 목록").
- **Roblox 연결부는 가짜 환경에서만 검증했다**: 시뮬레이션 스펙은 실제 엔진을 쓰지 않는다. 화면의 실제 모양·겹침·터치 조작, `Rojo` 가 `Players.CharacterAutoLoads = false` 를 적용하는지, `LoadCharacterAsync` 반환 직후 `PivotTo` 로 옮겼을 때 원점에서 튀지 않는지는 사람이 Studio 에서 확인한다(`PROGRESS.md` 의 "사용자 직접 확인 목록").

### 미결(이번 단계에서 결정하지 않음)
- 괴수 진영 안에서 "어느 괴수(6종)를 고를지" 선택 UI: 5단계.
- 서버 시작 직후/종료 시 자리 정리: 서버 단위 상태라 저장하지 않는다(필요 없음).
- 진영 전환 쿨다운(연타 방지)은 레이트 리밋(초당 1회, 버스트 3)으로만 막는다. 전환 자체가 `SwitchDelay` 만큼 불이익이라 별도 쿨다운은 두지 않았다. 악용이 보이면 별도 키로 추가.
- 기본 플레이어 목록(CoreGui `PlayerList`)을 계속 쓸지: 지금은 켜 둔 채 '진영 변경' 버튼을 위쪽 가운데로 옮겨 겹침만 피했다(§3.10 구현 메모). 쓰지 않을 거면 `StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)` 를 12단계(모바일·UI 점검)에서 결정한다.

---

## 11. 점검 도구 계약 (패키지 tool-requires, tool-apinames)

공통: Lune 스크립트(`--!nonstrict` 허용, `@lune/fs`, `@lune/process`, `@lune/serde` 사용 가능). 프로젝트 루트에서 `lune run tools/check/<이름>` 으로 실행, `scripts/check.luau` 가 파일이 있으면 자동 실행한다(이미 연결됨). 순수 로직은 `tools/check/lib/*.luau`(파일 시스템·프로세스 접근 없음, 문자열·테이블 입력만), 실행 스크립트는 파일 읽기·출력·종료 코드만 담당한다. `lib` 는 스펙에서 `require("../../../tools/check/lib/RequireGraph")` 형태(스펙 파일 기준 상대 경로)로 불러온다. 출력은 `파일:줄 메시지`(프로젝트 루트 기준 `/` 경로) 한 줄씩 + 마지막에 한 줄 요약. 성공 시 종료 코드 0, 문제가 하나라도 있으면 1. `tools/` 와 `tests/` 도 StyLua/Selene 검사 대상이다(`--!nonstrict` 사용, 미사용 변수 금지).

### 11.1 `tools/check/requires` (tool-requires)
1. `default.project.json` 의 `$path` 매핑을 읽어 **가상 인스턴스 트리**를 만든다(`$className` 만 있는 노드는 컨테이너, `$path` 는 디스크 폴더/파일). Rojo 규칙: 디렉터리 → Folder, 디렉터리 안에 `init.luau`/`init.server.luau`/`init.client.luau` 가 있으면 폴더 자체가 ModuleScript/Script/LocalScript(나머지 파일은 그 자식), `*.server.luau` → Script, `*.client.luau` → LocalScript, `*.luau` → ModuleScript, `*.json`(메타 파일 `*.meta.json`·`init.meta.json` 제외) → ModuleScript, `.gitkeep` 등 점 파일·기타 무시. `.lua` 도 같은 규칙.
2. 각 Luau 소스(트리에 매핑된 것만)에서 `require(<식>)` 를 찾아(주석·문자열 안은 제외) 인자를 간이 평가해 대상 ModuleScript 를 해석한다. 지원 표현: `script`, `script.Parent(.Parent…)`, `:WaitForChild("X"[, t])`, `:FindFirstChild("X")`, `.X`, `["X"]`, `game:GetService("S")`, `game.S`, 그리고 파일 위쪽의 `local V = <경로식>` 지역 변수 별칭(별칭 체인 지원, 예: `local ReplicatedStorage = game:GetService("ReplicatedStorage")`, `local Shared = ReplicatedStorage:WaitForChild("Shared")`). 여러 줄 호출은 공백·개행을 정규화해서 처리. 평가할 수 없는 식은 오류로 보고한다(오탐을 만들지 않도록 위 지원 범위를 정확히 구현).
3. 오류로 보고: **(1)** 해석 불가 또는 존재하지 않는 require 경로 **(2)** 순환 require(Tarjan SCC, 순환에 포함된 파일들을 함께 표시) **(3)** `Services` 폴더의 모듈끼리, `Controllers` 폴더의 모듈끼리 직접 require **(4)** 순수 파일 규칙 위반: `src/shared/Logic`, `src/shared/Data`, `src/shared/Config`(init 제외), `src/shared/Assets`(init 제외), 그리고 첫 줄(~5줄) 안에 `[순수]` 표시가 있는 `src/shared/Util` 파일은 `require` 호출과 Roblox 전역 사용 금지(`game`, `script`, `workspace`, `Instance`, `Vector3`, `Vector2`, `CFrame`, `Color3`, `UDim2`, `Enum`, `task`, `Random`, `RaycastParams` 등 — 값 사용 기준. `::` 타입 표기나 필드 이름(`.Name`, `:Foo`)은 전역 사용이 아님. 주석·문자열은 제외하고 검사).
4. 의도적 예외: 해당 줄의 `-- requires:ignore` 주석. 현재 저장소에서 필요한 예외(예: `Util/Signal.luau` 의 `task`, `Util/Validate.luau` 의 `Vector3` 타입 표기)는 **해당 줄 끝에 주석만 추가**해도 된다(이 패키지에 한해 `src/shared/Util/*.luau` 의 주석 추가를 허용; 코드 변경 금지).
5. 현재 저장소 전체(및 1단계 구현 후의 서비스·컨트롤러)에서 오탐 없이 통과해야 한다. 스펙(`tests/unit/tools/requires.spec.luau`): 트리 구성(init/server/client/json/gitkeep), 경로 평가(각 지원 표현·별칭 체인), 존재하지 않는 경로, 순환 검출, 계층 위반(Services↔Services), 순수성 검사(require/전역 검출, 주석·문자열 제외, ignore 주석)를 **가짜 입력(문자열로 만든 가상 파일 목록)** 으로 검증. 실제 저장소 점검은 실행 스크립트가 한다.

**구현 결과(통합 단계에서 확정 — 위 계약과 다르거나 덧붙인 것)**
- (a) **계약 외 추가 점검 `serverOnly`**: 서버 전용 모듈(`ServerScriptService`/`ServerStorage` 아래)을 공용·클라이언트 코드가 `require` 하면 클라이언트에서 실패하므로 오류로 본다.
- (b) **`Services`/`Controllers` 규칙은 "서비스(컨트롤러) 소유" 개념**으로 구현했다: 폴더 바로 아래의 모듈이 소유자이고, 그 모듈의 내부 모듈(자식 스크립트)은 그 소유자의 것으로 본다. **서로 다른 소유자 사이**의 직접 `require` 만 오류이고, 서비스가 자기 내부 모듈을 쓰는 것은 허용한다.
- (c) `for _, v in <폴더식>:GetChildren() do require(v) end` 형태의 반복 `require`(부트스트랩 `init.server.luau`·`init.client.luau`, `Config`/`Assets` 집계)는 **그 폴더의 모든 `ModuleScript` 를 `require` 한 것**으로 해석한다(해석 불가 오류를 내지 않고 의존 관계에 넣는다).
- (d) `-- requires:ignore` 가 필요한 곳은 **`src/shared/Util/Signal.luau:26` 한 줄**(`task` 를 값으로 쓰는 곳; Lune 에는 `task` 가 없어 있을 때만 쓴다)뿐이다. 계약이 예로 든 `Util/Validate.luau` 의 `Vector3` 는 타입 표기(`::`)라서 예외가 필요 없다.
- (e) **도구의 한계**(`lib/RequireGraph.luau` 머리말에 전부 있다): `require` 를 다른 이름에 담아 부르거나 `pcall(require, x)` 로 부르는 것은 의존 관계에 넣지 않는다(순수 파일에서는 값 사용으로 잡는다). 경로는 정적으로 따라갈 수 있는 것만 평가하고(런타임에 정해지는 이름·함수 결과는 "해석 불가"), Rojo 의 `*.meta.json`(className 재정의)과 `$properties` 는 반영하지 않으며, 조건 분기에 따라 달라지는 지역 변수 별칭은 분기를 구분하지 않아 다시 대입되는 별칭은 "해석 불가"다.
- 다른 코드가 새 `require` 패턴을 쓰다가 점검이 실패하면 `lune run tools/check/requires -v` 로 해석된 의존 관계를 보고, 도구가 지원하지 않는 표현이면 코드를 정적 경로로 바꾸거나 그 줄에 `-- requires:ignore` 를 단다.

### 11.2 `tools/check/apinames` (tool-apinames)
1. `roblox.yml`(프로젝트 루트, git 무시·Selene 생성)이 없으면 `selene generate-roblox-std 를 먼저 실행하세요` 라고 안내하고 종료 코드 1(도구는 `scripts/check` 가 selene 단계에서 이미 생성한다). 파일이 크다(약 800KB): `serde.decode("yaml", …)` 로 충분히 빠른지 측정하고(목표 수 초 이내), 느리면 줄 단위 스캐너로 필요한 부분만 읽는다(스펙은 작은 가짜 yml 문자열로 어느 경로든 검증).
2. **알려진 멤버 이름 집합**: `structs` 의 모든 키(멤버 이름, `'*'` 제외)와 각 멤버의 이름, `roblox_classes` 의 `events`·`properties` 이름, `globals` 의 점(`.`) 뒤 이름(`Enum.X.Y` 의 `X`, `Y` 포함), Enum 이름 + Luau 표준 라이브러리 이름(`string/table/math/os/utf8/bit32/coroutine/buffer/debug` 의 멤버와 전역 함수) 을 더한다.
3. `src/` 의 모든 Luau 에서 **주석·문자열을 제거한 뒤** `:이름(` 메서드 호출과 `.이름` 멤버 접근을 모은다. 다음에 있으면 정상: (알려진 멤버) ∪ (저장소에서 **정의된 이름**: `function X.y`/`X:y`, 테이블 필드 `y =`, 타입 필드 `y:`, `local y`, 함수 인자 이름, `export type` 이름 등 — 넓게 잡아 오탐을 피한다) ∪ `tools/check/apinames_allow.txt` 의 이름. 그 밖의 이름은 `파일:줄 존재하지 않는 API 의심: .이름` 형식으로 보고하고 종료 코드 1. 숫자 리터럴(`1.5`)·`..`·`...` 는 멤버 접근이 아니다.
4. **중요한 한계(설계자가 확인함)**: 현재 `roblox.yml` 의 `structs` 는 `BasePart, Camera, DataModel, EnumItem, Event, Instance, Plugin, RunService, Script, Terrain, Workspace` 만 담고 있어서, 대부분의 클래스 메서드(`Players:GetPlayers`, `Player:LoadCharacter`, `RemoteEvent:FireClient/FireAllClients/FireServer`, `RemoteFunction:InvokeServer`, `Humanoid:…`, `TextButton`/`UIScale` 등 GUI 메서드)가 없다. 그래서 **정당한 실제 API 이름이 `apinames_allow.txt` 에 상당수 들어간다.** 허용 파일은 `이름  # 이유(어느 클래스의 실제 API, 출처)` 형식(줄 단위, `#` 이후는 주석, 빈 줄 무시)으로 클래스별로 묶어서 적는다. 도구의 가치는 "허용 목록에도 저장소에도 알려진 멤버에도 없는 이름"을 잡는 것이므로, 허용 목록은 **실제로 쓰이는 이름만** 최소로 추가한다(추측으로 한꺼번에 늘리지 않는다). 새 이름이 의심스러우면 `https://create.roblox.com/docs/reference/engine` 로 실재 여부를 확인하고 이유를 남긴다.
5. 1단계 설계자가 이미 아는 실제 API(이 코드가 도입되면 허용 파일에 이유와 함께 필요): `LoadCharacter`, `RequestStreamAroundAsync`(Player), `GetPlayers`, `GetPlayerFromCharacter`(Players), `FireClient`, `FireAllClients`, `FireServer`(RemoteEvent), `InvokeServer`(RemoteFunction), `PlayerAdded`/`PlayerRemoving`(Players 이벤트 — 클래스 events 에 있으면 불필요), `NextNumber`(Random), `Activated`(GuiButton), `TouchEnabled`/`KeyboardEnabled`(UserInputService). 실제로 필요한 것은 도구를 돌려 보고 결정한다.
6. 현재 저장소 코드(Net, Placeholder, ModelFactory, Config/Assets 집계, 부트스트랩, Util)에서 오탐 0 이 되도록 조정한다. 1단계 구현물(서비스·컨트롤러·View)은 통합 단계에서 통과시킨다 — 이때 필요한 허용 이름 추가는 오케스트레이터가 이 파일을 수정한다.
7. 스펙(`tests/unit/tools/apinames.spec.luau`): 작은 가짜 `roblox.yml` 구조와 가짜 소스 문자열로 — 멤버 집합 구성(structs/classes/globals/Enum), 주석·문자열 제거(문자열 안의 `.foo` 무시, `--[[ ]]` 블록 주석, `[=[ ]=]` 문자열), 메서드/멤버 수집(줄 번호), 정의된 이름 수집, 허용 파일 파싱, 의심 이름 보고(알려진/정의된/허용된 이름은 통과, 오타는 보고), 숫자·`..` 오탐 방지.

**구현 결과(통합 단계에서 확정 — 위 계약과 다르거나 덧붙인 것)**
- **`player:LoadCharacter()` → `LoadCharacterAsync`**: 5번 항목의 `LoadCharacter` 는 공식 문서에서 Deprecated 이고 후속이 `Player:LoadCharacterAsync()` 다(D-019). 허용 파일에는 `LoadCharacterAsync` 가 올라가 있다.
- 알려진 이름에는 클래스 이름도 포함한다(`game.Players`, `character.Humanoid` 처럼 서비스·자식 이름으로 접근하는 경우가 오탐이 되지 않게).
- 허용 파일은 줄마다 `이름  # 이유`(이름은 영문·숫자·`_` 한 단어)이고 **이유 주석이 없으면 점검이 실패**한다.
- 출력에 `참고:` 안내 줄이 나올 수 있다(**실패 사유 아님**): 코드가 더 이상 쓰지 않는 허용 이름, `roblox.yml`/표준 라이브러리가 이미 아는 허용 이름, 허용 파일에 중복된 이름 — 지워도 된다는 정리 안내다.
- `roblox.yml`(약 780KB)을 `serde.decode("yaml")` 로 읽는 데 약 0.07초라서 줄 단위 스캐너 같은 우회는 만들지 않았다(느려지면 요약 줄의 "roblox.yml 읽기" 시간으로 알 수 있다).
- **알려진 한계**: 값의 타입을 모르므로 "이 이름이 어딘가에는 존재한다"까지만 확인한다. `Players:LoadCharacter` 처럼 클래스가 틀린 경우는 못 잡고, 저장소 안의 지역 변수·매개변수 이름도 "정의된 이름"으로 치므로 같은 이름이 있으면 소문자 오타가 가려진다(오탐 0 이 목표라서 일부러 넓게 잡았다).
- 이후 단계 코드에서 새 이름이 보고되면 먼저 오타·환각인지 확인하고, 정당한 API 면 공식 문서(https://create.roblox.com/docs/reference/engine)로 실재를 확인한 뒤 `tools/check/apinames_allow.txt` 에 **클래스·출처를 이유로** 적어 추가한다(이름만 적으면 형식 오류로 실패한다).

---

## 12. 작업 패키지와 파일 소유권 (겹침 없음)

| 패키지 | 소유 파일 |
|---|---|
| **logic-core** | `src/shared/Logic/FactionRules.luau`, `src/shared/Logic/Relation.luau`, `src/shared/Logic/RespawnTimer.luau`, `tests/unit/faction/factionrules.spec.luau`, `tests/unit/faction/relation.spec.luau`, `tests/unit/faction/respawntimer.spec.luau`, `tests/unit/faction/stage1_consistency.spec.luau` |
| **logic-flow-ui** | `src/shared/Logic/SpawnFlow.luau`, `src/shared/Logic/SpawnPlacement.luau`, `src/shared/Logic/FactionUiState.luau`, `tests/unit/faction/spawnflow.spec.luau`, `tests/unit/faction/spawnplacement.spec.luau`, `tests/unit/faction/factionui.spec.luau` |
| **server-faction-relation** | `src/server/Services/FactionService.luau`, `src/server/Services/RelationService.luau` |
| **server-spawn** | `src/server/Services/SpawnService.luau` |
| **client-ui** | `src/client/Controllers/FactionSelectController.luau`, `src/client/Ui/FactionSelectView.luau` |
| **tool-requires** | `tools/check/requires.luau`, `tools/check/lib/RequireGraph.luau`, `tests/unit/tools/requires.spec.luau` (+ `src/shared/Util/*.luau` 의 `-- requires:ignore` 주석 추가만) |
| **tool-apinames** | `tools/check/apinames.luau`, `tools/check/lib/ApiNames.luau`, `tools/check/apinames_allow.txt`, `tests/unit/tools/apinames.spec.luau` |
| **통합(integration)** | 그 밖의 모든 파일. 통합 단계에서 추가한 시험: `tests/support/ServiceWorld.luau`, `tests/unit/faction/services.spec.luau`, `tests/unit/faction/spawnservice_sim.spec.luau`, `tests/unit/faction/client_ui_sim.spec.luau`. 통합 단계에서 `Config/Ui.luau`(시각·기술 수치 키 추가)와 `Ui/FactionSelectView.luau`·`Controllers/FactionSelectController.luau`(그 키를 읽도록)를 고쳤다 |

설계자 소유(구현자는 읽기 전용, 변경 필요 시 요청): `Config/*`, `Data/*`, `Assets/*`, `Names.luau`(자기 항목 추가만 예외), `docs/**`, `PROGRESS.md`.
각 구현자는 자기 파일에만 `stylua <파일>`, `selene <파일>` 을 돌린다. 전체 게이트(`lune run scripts/check`)는 통합 단계에서.

의존 순서: 서버/클라이언트 패키지는 Logic 스텁의 **시그니처**에 맞춰 병렬로 작성할 수 있다(본문이 구현되기 전에는 Lune 에서 실행되지 않으므로, 연결부는 통합 단계에서 실제로 맞물려 검증한다). 도구 패키지는 서로·나머지와 독립이다.

---

## 결과

1단계 완료(2026-11-09). 전체 게이트 `lune run scripts/check fix` 가 한 번에 통과했다(StyLua 자동 정리·포맷 검사, Selene, 테스트, requires, apinames, rojo build — 7단계, 약 4초). **테스트 815개 통과 / 실패 0**(스펙 25개). 리뷰에서 보류된 항목은 없다(보류 목록 비어 있음).

### 구현된 공개 API 요약 (규칙은 §3, 계약에서 달라진 세부는 각 절의 "구현 메모")

| 모듈 | 공개 API |
|---|---|
| `Logic/FactionRules` | `isFaction`, `caps`, `emptyCounts`, `tally`, `summarize`, `canJoin`, `decideSelection` (`Code`: `Ok/Same/Full/Invalid`, `Kind`: `Initial/Switch`) |
| `Logic/Relation` | `entry`, `canDamage`, `isEnemy`, `validate` |
| `Logic/RespawnTimer` | `deadline`, `remaining`, `isReady`, `secondsLeft` |
| `Logic/SpawnFlow` | `new`, `onFactionChanged`, `isWaiting`, `isReady`, `beginSpawn`, `completeSpawn`, `failSpawn`, `onDeath` (불변 상태, `Phase`: `Unselected/Joining/Switching/Dead/Spawning/Alive`, `Gen` 으로 낡은 사건 무시) |
| `Logic/SpawnPlacement` | `scatter`, `padSpawnPosition` |
| `Logic/FactionUiState` | `countText`, `mergeSnapshot`, `countdownText`, `messageFor`, `compute` |
| `FactionService` (서버, 20) | `FactionChanged:Connect(player, newFaction, oldFaction, reason)` (`reason`: `Initial/Switch/Left`), `getFaction`, `getCounts`, `getCaps`, `getSnapshot`, `getPlayersIn`, `isFull` |
| `RelationService` (서버, 25) | `canDamage(attacker, victim)`, `canDamageFaction(a, v, sameClan)`, `isEnemy`, `isEnemyFaction`, `areSameClan`, `setClanResolver` |
| `SpawnService` (서버, 30) | `CharacterSpawned`·`CharacterDied:Connect(player, character, faction)`, `registerSpawnProvider`, `registerCharacterProvider`, `getPhase`, `getSpawnAt` |
| `FactionSelectController` (클라이언트, 50) + `Ui/FactionSelectView` | 컨트롤러는 외부 공개 함수 없음. View: `new`, `Render`, `SetMessage`, `SetBusy`, `Destroy`, 시그널 `SelectRequested`·`ChangeRequested`·`CloseRequested` |
| 점검 도구 | `lune run tools/check/requires [-v]`, `lune run tools/check/apinames` (둘 다 `scripts/check` 가 자동 실행) |

- 리모트: `Faction.Select`(RemoteFunction → `(ok, code)`, 요청 제한에 걸리면 응답 없이 nil), `Faction.GetState`(RemoteFunction → 스냅샷), `Faction.CountsChanged`(RemoteEvent, 스냅샷 방송).
- Attribute: Player `Faction`·`SpawnPhase`·`SpawnAt`, Character `Faction`. 이름 상수: `Names.Attr.OwnerUserId`, `Names.Tag.Farmed`, `Names.Folder.SpawnPads`.
- Config 섹션: `Faction`, `Relation`, `Spawn`, `Ui.FactionSelect`, `Strings`, `Net.RateLimitOverrides`(값은 전부 임시값). 상한 공식은 코드에, 수치(10, 100, 15 등)는 Config 에만 있다.
- 점검 도구 결과: `requires` — 스크립트 39개·`require` 48건·의존 관계 57개에서 오류 0(`-- requires:ignore` 예외는 `Util/Signal.luau` 한 줄뿐). `apinames` — 파일 39개에서 의심 0건(허용 목록 11개, 전부 이유 주석이 있다).
- 그 밖의 변경: `README.md`(게이트 설명), `docs/ARCHITECTURE.md`(시뮬레이션 스펙 규칙, UI `ResetOnSpawn=false`, 캐릭터 생성은 `SpawnService` 만), `tools/orchestration/`(단계 수행 자동화 스크립트 — 사용자는 신경 쓰지 않아도 된다).

### 테스트 수

| 구분 | 개수 | 스펙(개수) |
|---|---|---|
| 순수 로직 | 287 | `factionrules`(56), `relation`(29), `respawntimer`(20), `spawnflow`(67), `spawnplacement`(23), `factionui`(61), `stage1_consistency`(31) |
| Roblox 연결부 시뮬레이션(D-020) | 184 | `services`(55), `spawnservice_sim`(72), `client_ui_sim`(57) |
| 정적 점검 도구 | 283 | `requires`(197), `apinames`(86) |
| 기존 스펙(변경 없음) | 61 | `util/*`(45), `project/*`(10), `logic/assetspec`(6) |

이번 단계에서 추가한 것은 스펙 12개·754개이고 합계는 815개다. 시험 방식: 순수 모듈은 시계·난수를 값으로 넣어 결정적으로, 연결부는 실제 소스를 가짜 Roblox 환경에서 그대로 실행해서(§9), 그리고 핵심 줄을 일부러 망가뜨려 스펙이 잡는지 보는 변이 시험으로 확인했다.

### 리뷰에서 확정되어 고친 주요 항목 (보류 없음)
- 부활 시각 하한이 전환 대기 중의 재전환에도 이어지도록 수정(D-022, §3.4).
- '진영 변경' 버튼과 카운트다운이 겹치고 우상단 버튼이 Roblox 기본 플레이어 목록에 가려지던 문제 → 위쪽 가운데 배치와 투명 `Hud` 틀(D-021, §3.10).
- 낡은 캐릭터 생성 결과 방어와 그 시험: 처음 가짜 엔진은 "조용히 끝난다"고만 가정해서 폐기 줄을 지워도 스펙이 통과했다. 엔진의 가능한 동작(조용히 종료 / 오류 / 취소를 모르고 새 캐릭터를 붙임 등)으로 넓히고 변이 시험으로 고정했다(D-024, §9).
- 통합 단계: `LoadCharacter` → `LoadCharacterAsync`(D-019)와 모든 UI `ResetOnSpawn=false`, `CharacterAutoLoads` 자동 해제(D-023), View 의 시각·기술 수치를 `Config.Ui.FactionSelect` 로 이동.

### 알려진 한계
1. **Roblox 연결부는 가짜 환경에서만 검증했다.** 실제 엔진에서만 알 수 있는 것은 사람이 Studio 에서 확인한다: Rojo 가 `Players.CharacterAutoLoads = false` 를 적용하는지, `LoadCharacterAsync` 도중 진영 전환·이탈 때 엔진이 어떻게 끝내는지, 반환 직후 `PivotTo` 로 옮길 때 원점에서 튀는지, 화면의 실제 모양·겹침·터치 조작, 접속자가 많을 때의 기본 플레이어 목록과의 겹침(`PROGRESS.md` 의 "사용자 직접 확인 목록").
2. **`apinames` 는 허용 목록에 의존한다.** `roblox.yml` 에 메서드 정보가 있는 클래스가 일부뿐이라 정당한 API 이름도 목록에 올려야 한다. 값의 타입을 모르므로 클래스가 틀린 이름(`Players:LoadCharacter` 같은)과 저장소의 지역 변수와 같은 이름의 소문자 오타는 못 잡는다. `requires` 는 `pcall(require, x)`·다른 이름에 담은 `require`·런타임에 정해지는 경로는 해석하지 못한다(머리말 `tools/check/lib/RequireGraph.luau`).
3. **한 폴링 틱에 여러 명이 부활하면 `LoadCharacterAsync` 가 한꺼번에 불린다**(틱당 스폰 수 상한 키 없음). 부하가 보이면 13단계에서 `Config.Spawn` 에 키를 추가한다.
4. **기본 플레이어 목록(CoreGui)은 켜 둔 채 버튼 배치만 겹치지 않게 했다.** 끌지는 12단계에서 정한다(D-021).
5. **순수 규칙 일부가 Roblox 전용 파일(View·Controller)에 남아 있다**(서버 응답 → 메시지 코드, 모바일 판정 → UI 배율, 패널 크기 맞춤). 12단계에서 `Logic/` 으로 옮기고 Lune 스펙을 붙일 수 있다.
6. **진영 전환·이탈 때 파밍 소지품 정리는 아직 없다**(10단계 책임). 기본 휴머노이드 경로의 `LoadCharacterAsync` 는 `Backpack` 을 비우지만 캐릭터 공급자 경로는 비우지 않는다.
7. **괴수는 5단계 전까지 일반 휴머노이드**이고 스폰은 임시 회색 패드 3개다(`Config.Spawn.Pads`). 괴수 종류(6종) 선택 UI 는 5단계.
8. **진영·스폰 상태는 서버 메모리에만 있다**(저장 안 함). 접속할 때마다 진영을 다시 고른다. 클랜 판정은 2단계가 주입하기 전까지 항상 "같은 클랜 아님"이다.
9. 최대 인원은 `Config.Game.MaxPlayers`(100) 기준이다. Creator Dashboard 의 서버 최대 인원이 다르면 실제 수용 인원과 상한 합계가 어긋난다(사용자 확인 목록). 최대 인원이 인간 진영 수로 나누어떨어지지 않으면 남는 자리는 쓰지 않는다(D-010).

### 다음 단계에 주는 인수인계 (전체 표는 §8)
- **2단계(저장·포인트·클랜)**: `RelationService.setClanResolver(fn(a, b) -> boolean)` 로 클랜 판정을 주입한다(둘의 **현재 진영의 클랜**을 비교, 오류·비불리언은 "아님"+경고, D-017). `FactionService.FactionChanged`(`Initial/Switch/Left`)로 "현재 진영의 클랜 자동 적용"을 한다. 인간↔인간 데미지의 포인트는 `isEnemy` 가 false 라서 기본 0(D-008, 2단계에서 확정), 괴수↔인간만 `IsEnemy=true`. 저장 서비스는 Priority 10~19 로 `FactionService`(20)보다 먼저 올린다. 진영 자체는 저장하지 않는다.
- **3단계(지도·기지)**: `registerSpawnProvider` 로 군대·민간인(5단계 전까지 괴수도)을 **임시 패드를 지우기 전에** 등록하고 nil 을 돌려주지 않는다. 반환 CFrame 은 캐릭터 루트의 월드 CFrame(D-025). 임시 패드(`Workspace.SpawnPads`)는 3단계가 정리한다.
- **4단계(전투)**: 데미지 직전 서버에서 `RelationService.canDamage(attacker, victim)`. `SpawnService.CharacterSpawned`(기본 장비 지급)·`CharacterDied`. 자해(자기 폭발 등)는 `canDamage(a, a) == false` 라서 4단계가 별도 규칙으로 다룬다(D-014).
- **5단계(괴수)**: `registerCharacterProvider("Monster", fn)`(부모 없는 `Model`)·`registerSpawnProvider("Monster", fn)`. 감지는 `RelationService.isEnemy`·`FactionService.getPlayersIn`. 괴수 종류 선택 UI 는 5단계가 추가한다.
- **10단계(파밍)**: `FactionChanged` 의 `reason == "Switch"`(필요하면 `"Left"`)이고 `oldFaction == "Civilian"` 일 때 `Farmed` 태그·`OwnerUserId` 규약(§8)으로 소지품을 정리한다. 캐릭터 공급자 경로는 `Backpack` 을 비우지 않으므로 사망 시 삭제는 `CharacterDied` 로 직접 한다.
- **11단계(무전)**: `FactionChanged` 로 군대 진입 시 공용 주파수에 자동 참가한다.
- **12단계(모바일·UI)**: 새 `ScreenGui` 는 `ResetOnSpawn=false`, 배율은 `Config.Platform`(모바일 판정 = 터치 가능 + 키보드 없음)을 `FactionSelectView` 선례대로. 1단계에서 이월된 점검(위쪽 가운데 버튼·카운트다운의 가로·세로 해상도별 배치, 기본 플레이어 목록 처리)을 한다.
- **13단계(성능)**: 틱당 스폰 수 상한 키(한계 3번)와 `Config.Spawn.PollInterval` 부하를 확인한다.
- **모든 단계 공통**: 캐릭터 생성은 `SpawnService` 만, 새 서비스의 `Init` 에서는 대기(yield) 금지, 새 Roblox API 이름이 `apinames` 에 걸리면 먼저 오타·환각인지 보고 정당하면 공식 문서로 실재를 확인한 뒤 이유와 함께 허용 목록에 등재한다. `requires`·`apinames` 는 `lune run scripts/check` 가 자동으로 실행한다.
