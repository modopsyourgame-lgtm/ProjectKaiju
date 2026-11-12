# 2b단계 설계 계약 — 클랜(진영별 슬롯 · 서버 간 공유 저장 · 같은 클랜 데미지 무효 · 무전 하위 채널 데이터) [2단계 2/2]

> 초기 구현 기록입니다. 현재 클랜과 무전 하위 채널의 수명은 `docs/DECISIONS.md`의 D-327을 따릅니다.

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 원문은 `docs/SPEC.md`(수정 금지), 구조·규약은 `docs/ARCHITECTURE.md`, 결정은 `docs/DECISIONS.md`(D-009, D-042~D-053), 2a 계약은 `docs/stages/stage-2a.md`(아래 "2a §N" 으로 참조), 1단계는 `docs/stages/stage-1.md`.
구현자는 자기 소유 파일(§12)만 수정한다. 이 문서와 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다.
스캐폴딩(설계자가 이미 만듦, 읽기 전용): `Config/{Clan,Strings,Ui,Net,Debug}.luau`, `Names.luau`(Attr·Remote), `Logic/{ClanName,ClanRules,ClanOps,ClanSync,ClanUiState}.luau`(시그니처 스텁 `error("미구현")`), `ProfileSchema.setClanId`·`DataStoreAdapter.newGate/gated`(스텁), `tools/check/apinames_allow.txt`(5개 등재). **스텁의 시그니처·export type·머리말 주석의 규칙이 계약이다**(안 쓰는 인자의 `_` 접두어는 구현하며 뗀다).

## 1. 범위
### 사양 문장(원문)
- "클랜은 진영별로 분리된다: 민간인 클랜 / 군대 클랜 / 괴수 클랜. 다른 진영끼리는 같은 클랜에 있을 수 없다."
- "플레이어는 진영마다 클랜을 따로 설정할 수 있다(민간인 클랜 1개, 군대 클랜 1개, 괴수 클랜 1개). 현재 진영의 클랜이 자동으로 적용된다."
- "가입과 탈퇴는 자유(승인 없음). 클랜장은 클랜을 삭제할 수 있다." / "같은 클랜끼리는 데미지가 없다."
- "민간인 클랜과 군대 클랜은 클랜 전용 무전 하위 채널을 여러 개 만들 수 있다(클랜과 함께 영구 저장)." / "클랜 소속은 서버를 나가도 유지된다"(공통) / "영구, 서버 간 공유"
### 하는 것
클랜 레코드(DataStore, 세션 잠금 없음, UpdateAsync 원자 변경), 이름 규칙·필터·유일성, 진영별 슬롯(프로필 포인터 + 검증), 만들기·가입·탈퇴·삭제·클랜장 이양(탈퇴 시), 서버 간 동기화(TTL + MessagingService 가속), 같은 클랜 판정을 `RelationService.setClanResolver` 로 주입, 무전 하위 채널 **데이터**(추가·삭제·조회), 복제(Attribute + 본인 전용 상태), 클랜 UI.
### 하지 않는 것(계약만)
전투 데미지 적용(4), 무전 TextChannel·채널 소속·송수신(11: `getChannels/getOnlineMembers/areSameClan/ActiveClanChanged/ClanChannelsChanged` 만 제공), 경보 알림(10: `getOnlineMembers/areSameClan` 사용), 멤버 강제 퇴출·초대·승인(사양 없음), 전체 클랜 순위(OrderedDataStore, 알려진 한계), 클랜장 이양 UI·리모트(규칙만), 3D(코드로 만든 평면 UI 뿐, `Assets` 섹션 없음), UI 최종 배치(12).

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Config/Clan.luau` + `Config/{Strings,Ui,Net,Debug}.luau` 추가 키, `Names.luau` | 순수(Config) | 수치·문구·배치·요청 제한·이름 | 설계자(완료) |
| `Logic/ClanName.luau` | 순수 | 이름 검증·정규화 키·해시·DataStore 키·클랜/채널 ID 형식 | clan-rules |
| `Logic/ClanRules.luau` | 순수 | 클랜·선점 레코드 변경 규칙(UpdateAsync 변환 본체), 코드 표 | clan-rules |
| `Logic/ProfileSchema.setClanId`, `Logic/DataStoreAdapter.newGate/gated` | 순수(2a 파일에 추가) | 포인터 CAS 창구, 공유 동시 요청 제한 | clan-rules |
| `Logic/ClanOps.luau` | 순수(대기 가능) | 만들기·가입·탈퇴·삭제·채널의 순서·보상·재시도(주입 의존) | clan-ops |
| `Logic/ClanSync.luau` | 순수 | 캐시·재조회 시점·메시지 합치기·발행 제한·포인터 검증·활성 클랜·클라이언트 상태 | clan-ops |
| `Logic/ClanUiState.luau` | 순수 | 탭·행·버튼 활성화·메시지 | clan-client |
| `Services/ClanService.luau`, `Services/DataService.luau`(`openStore` 추가) | Roblox(서버) | 연결부 | clan-server |
| `Controllers/ClanController.luau`, `Ui/ClanView.luau`, `tests/support/ClientWorld.luau`(확장) | Roblox(클라이언트) | 화면 | clan-client |
| `tests/support/{FakeMessagingService,FakeTextService,ServiceWorld}.luau` | 시험 지원 | §9.1 | test-support |

## 3. 공개 API
공통: 2a §3 의 공통 규칙(`--!strict`, 순수 모듈 `require` 금지·입력 불변, 외부 입력은 결과 코드로 돌려주고 오류를 던지지 않음, 내부 불변식 위반만 `error`). **코드 표는 `ClanRules.Code` 하나**(24개, `ClanRules.Code` 참조): UI 메시지·서비스 반환·스펙이 공유한다(`Strings.Clan.Result` 는 이 키 전부 + `Throttled`).

### 3.1 `Logic/ClanName` (D-043)
`validate(cfg, raw, "Clan"|"Channel") → (ok, 정리된 이름?, 코드)`, `key`, `hash`, `claimKey`, `recordKey`, `newClanId`, `isClanId`, `isChannelId`. 규칙·검사 순서·허용 문자는 스텁 머리말. 요점: 허용 목록 방식(한글 음절·영문·숫자·공백·`-`·`_`), 앞뒤 공백 제거·연속 공백 1개, 글자 수는 utf8, 비교 키는 소문자·공백·`-`·`_` 제거, DataStore 키는 `Name_<진영>_<16자리 해시>`(한글이어도 길이 고정), 클랜 ID = `Clan_<GUID 36자>`(레코드 키).
### 3.2 `Logic/ClanRules` (D-044)
변환 함수 본체: `create/join/leave/delete/transferOwner/addChannel/removeChannel`(클랜 레코드), `claimName/releaseName`(이름 선점), 읽기 도우미 `isLive/memberCount/isMember/listChannels/pickSuccessor/summarize/worstCaseSize/isStaleClaim`. 모두 `(newValue?, decision)` 를 돌려주고 `newValue == nil` 은 "쓰지 않음"(멱등 성공 또는 거부). 사유는 `decision.Code`·`Outcome`(`Left/Transferred/Deleted/NotMember/Already`). 규칙 요약(상세는 스텁): 가입은 인원 상한 `Full`, 이미 멤버면 멱등 성공; 탈퇴는 클랜장이면 가장 먼저 가입한 남은 멤버(동률 UserId 작은 쪽)에게 이양, 마지막 멤버면 삭제 표시(Deleted 레코드를 남김 — 이름·진영·NameKey 는 보존, 멤버 비움, 채널 지움); 삭제는 레코드의 `OwnerUserId` 와 대조(`NotOwner`); 채널은 `RadioFactions` 진영만(`Unsupported`), 기본 클랜장만(`ChannelManageOwnerOnly`), 상한 `MaxChannels`, 같은 정규화 이름 중복 거부(같은 작성자의 재시도는 멱등), ID 는 `NextChannelSeq` 증가 카운터; 이름 선점은 `Released` 이거나 없을 때만, `TakeoverFrom` 이 현재 선점자와 정확히 같을 때만 인계, 반납은 선점 값의 ClanId 가 내 클랜일 때만, NameKey 불일치는 해시 충돌 `NameUnavailable`.
### 3.3 `Logic/ClanOps` (D-046, D-047)
`ClanOps.new(deps) → Ops{ create, join, joinByName, leave, delete, addChannel, removeChannel, fetch }`, 문맥 `Context{ UserId, Faction, GetPointer, SetPointer(expected, new), Peek?(clanId) }`, 결과 `Result{ Ok, Code, ClanId?, Record?, Outcome?, ChannelId?, Changes[] }`. 순서·보상은 스텁 머리말이 계약이다(생성: 포인터 확인 → 이름 검증 → 필터 1회 → 선점(낡은 선점 인계) → 레코드 → 선점 확인 → 포인터, 실패 시 역순 되돌림 / 가입: 포인터 먼저 → 레코드, 실패 시 포인터 되돌림 / 탈퇴: 레코드 먼저(권위) → 포인터). 재시도: `ClassifyError` 가 `Throttle/Transient` 면 `RetryDelay` 만큼 `Sleep` 하고 최대 `OpMaxRetries` 회·전체 `OpDeadline` 초, 소진·`ApiDisabled/Fatal` 은 `StoreError`. 필터는 작업당 **한 번**, 결과 ≠ 입력이거나 실패면 `NameFiltered`(fail closed).
**남용 방지(저장소·필터 예산은 프로필 저장과 공유한다, D-048)**: ① *메모리 사전 점검* — 저장소·TextService 를 부르기 전에 메모리만으로 아는 거절을 낸다: `addChannel`/`removeChannel` 은 `RadioFactions[ctx.Faction]` 아니면 `Unsupported`; `ctx.Peek(clanId)`(서비스 캐시의 살아 있는 요약 `{Faction, OwnerUserId, Members}`, 없으면 nil = 점검 생략)가 있으면 `delete` 는 클랜장이 아닐 때 `NotOwner`, 채널 변경은 `NotMember`/`NotOwner`(레코드 규칙과 같은 순서), `join` 은 진영 불일치 `WrongFaction`. 사전 점검은 거절만 앞당길 뿐 허가하지 않는다(쓰기는 항상 레코드 규칙이 판정). `addChannel` 은 이 점검을 통과한 뒤에만 필터를 부른다. ② *플레이어별 토큰 버킷* — `Config.Clan.StoreOpBurst` 개(충전 `StoreOpRefill` 초에 1개). 사전 점검을 통과해 저장소를 부르게 될 `join/joinByName/leave/delete/addChannel/removeChannel` 이 1개씩 쓰고(만들기는 `CreateCooldown`), 비면 `Cooldown`. 서로 다른 리모트를 번갈아 보내도 한 사람이 쓸 수 있는 UpdateAsync 총량이 제한된다(서버 메모리, 가득 찬 버킷은 지운다).
### 3.4 `Logic/ClanSync` (D-042, D-047)
메시지 `encode/decode/estimateSize`(페이로드 `{K,C,R}`), 캐시 `newState/track/untrack/untrackUser/get/applyRecord/onMessage/due`, 발행 `queuePublish/takePublishes`, 검증 `reconcilePointer`(Keep/Clear/Unknown), `activeClanId`, 클라이언트 상태 `buildClientState/mergeClientState`(`Seq` 규약은 2a `mergeClientView` 와 같다). 시각은 호출자가 넘기는 **단조 시계 하나**(`workspace:GetServerTimeNow()`). 정확성은 TTL(`RefreshInterval`)이, 메시지는 가속(받으면 `Want` 만 올리고 `MessageRefreshDelay` 뒤 재조회; 낡은 읽기는 `MessageRetryDelay` 뒤 재시도; 소속 접속자 0 이면 캐시 버림; Deleted 는 되돌아가지 않음).
### 3.5 `ProfileSchema.setClanId(profile, faction, expected, new) → (ok, changed)` (D-042)
`ClanIds[faction]` 의 유일한 수정 함수(CAS). 서비스는 `DataService.mutate(player, function(profile) local ok, changed = ProfileSchema.setClanId(...); return changed, ok end, ...)` 로만 부른다(`mutate` 결과 `(true, changed, ok)`). 2a 정적 스펙(`profile_write_window`)을 깨지 않는다.
### 3.6 `DataService.openStore(baseName, studioSuffix) → (adapter, mode)` + `DataStoreAdapter.newGate/gated` (D-048)
`DataService`(clan-server 소유)가 공유 `gate = newGate(Config.Data.MaxConcurrentRequests, task.wait, BusyPollInterval)` 를 만들고 **프로필 어댑터도 `gated(wrap(store), gate)` 로 바꾼다**(2a 동작 불변: 동시 20 제한은 합계로 적용). `openStore` 는 `getStoreMode() == "Pending"` 인 동안 대기(yield)한 뒤 `name = baseName .. (IsStudio and studioSuffix or "")`: 모드 `DataStore` 면 `gated(wrap(GetDataStore(name)), gate)`(`GetDataStore` 가 오류면 모든 호출이 같은 오류로 실패하는 어댑터 — 라이브에서 메모리 대체 금지), 모드 `Memory`(Studio 대체)면 이름별로 한 번 만든 `memory()` 를 같은 방식으로 감싼다. 같은 이름은 캐시. 반환 `mode ∈ "DataStore"|"Memory"`. DataStoreService 는 계속 DataService 만 만진다.
### 3.7 `ClanService` (서버, Priority 48)
```lua
ClanService.ActiveClanChanged: Signal   -- :Connect(function(player, newClanId: string?, oldClanId: string?) end)  활성 클랜(현재 진영 슬롯의 검증된 클랜)이 바뀔 때(이탈 포함, new == nil)
ClanService.ClanChanged: Signal         -- :Connect(function(clanId: string) end)           캐시된 클랜의 이름·클랜장·멤버·삭제 상태가 바뀜(로컬 변경·원격 갱신 모두)
ClanService.ClanChannelsChanged: Signal -- :Connect(function(clanId: string) end)           채널 목록이 바뀜
ClanService.areSameClan(a: Player, b: Player): boolean         -- 두 활성 클랜 ID 가 같고 nil 아님. 메모리만 조회 O(1), yield 없음
ClanService.getActiveClanId(player: Player): string?
ClanService.getClanId(player: Player, faction: string): string?   -- 검증된 슬롯만(미검증·없음은 nil)
ClanService.getClanInfo(clanId: string): ClanRules.Summary?        -- 캐시 사본(읽기 전용 복사). 접속자가 속하지 않은 클랜은 nil
ClanService.getChannels(clanId: string): { { Id: string, Name: string, CreatedBy: number } }   -- 생성 순, 없으면 {}
ClanService.getOnlineMembers(clanId: string, activeOnly: boolean?): { Player }   -- 이 서버에서 그 클랜을 (검증된) 슬롯으로 가진 접속자. activeOnly 면 현재 진영이 그 클랜의 진영인 사람만
ClanService.create(player, faction, name) / join(player, faction, clanId) / joinByName(player, faction, name) / leave(player, faction) / delete(player, faction)
ClanService.addChannel(player, faction, name) / removeChannel(player, faction, channelId)   -- 전부 (boolean, code: string), yield 가능. 리모트 핸들러가 부르는 같은 경로
```
- 서비스 자원: `ctx.Services.{DataService, FactionService, RelationService}`. 클랜 저장소 = `DataService.openStore(Config.Clan.StoreName, Config.Clan.StudioStoreSuffix)`(Start 에서). 열기 전의 요청은 `(false, "NotLoaded")`.
- **플레이어 상태**: `{ Slots = { [진영] = { ClanId, Verified } }, Active, Busy, StateSeq, StateDirty }`. 슬롯은 `ProfileLoaded` 때 `DataService.query` 로 `ClanIds` 를 읽어 만든다(미검증). 형식이 틀린 ID(`ClanName.isClanId` 아님)·모르는 진영 키는 무시(프로필은 보존 원칙 D-032 에 따라 건드리지 않는다). 포인터 검증: 슬롯이 가리키는 클랜을 `ClanSync.track` → 첫 재조회 결과로 `reconcilePointer`: Keep → `Verified = true`, Clear → (Deleted 표시가 아니면) **신선한 읽기 `ops.fetch(clanId, true)` 로 한 번 더 확인한 뒤에만** `mutate` 로 `setClanId(profile, faction, clanId, nil)` + 슬롯 제거 + `untrack`(캐시는 최대 `RefreshInterval` + GetAsync 4초 낡을 수 있어서, 다른 서버에서 방금 가입한 사람이 접속 직후 낡은 캐시로 소속을 잃고 유령 멤버가 되는 것을 막는다. 확인 읽기 실패는 지우지 않는다. 확인 스레드는 돌아와 같은 슬롯이고 `Busy` 가 아닐 때만 적용), Unknown → 그대로(다음 재조회). **검증은 모든 재조회 결과마다 다시** 한다(탈퇴·삭제된 것을 지우고 클라이언트에 알림). `Busy` 인 플레이어는 검증에서 건너뛰고 작업이 끝나면 다시 검증한다(가입 도중 포인터를 지우는 경쟁 방지).
- **활성 클랜** = `ClanSync.activeClanId(Slots, FactionService.getFaction(player))`. `FactionChanged`(Initial/Switch/Left)·`ProfileLoaded`·검증·작업 어느 것이 먼저 와도 갖춰진 시점에 재계산하고 바뀌면 `ActiveClanChanged` + Attribute(`Names.Attr.ClanId/ClanName`, 이름은 필터 통과본)를 설정·삭제한다. 활성 클랜의 이름이 바뀌면(`ClanChanged`) Attribute 이름을 갱신한다.
- **작업 공통(리모트·공개 함수)**: 인자 검증(진영은 `Names.Faction` 3값 중 하나, 이름은 문자열·`MaxInputBytes` 이하, 클랜 ID 는 `ClanName.isClanId`, 채널 ID 는 `isChannelId`; 틀리면 `Invalid`) → 접속 중·프로필 `Loaded` 아니면 `NotLoaded` → 이미 진행 중이면 `Busy`(플레이어별 직렬화) → 만들기는 `CreateCooldown`(UserId 별, 메모리, 검증 통과 직후 시작 — 실패도 센다)이면 `Cooldown` → `ClanOps` 호출(그 안에서 사전 점검·`StoreOpBurst` 토큰 버킷, §3.3)(문맥 `GetPointer` = `query`, `Peek` = 캐시된 살아 있는 요약(메모리만), `SetPointer` = `mutate`(`Priority = true, Transactional = true, Reason = "Clan"`)) → `Result.Changes` 마다 `track`+`applyRecord`(즉시 로컬 반영)·`queuePublish`·시그널 → 슬롯·활성 재계산·상태 dirty. 클라이언트가 보낸 UserId 는 없다(서버가 `Player` 로 안다). 같은 클랜 이름·채널 이름은 `ClanOps` 가 필터한다(`Filter` = TextService, 아래).
- **필터 주입**: `Filter(text, userId)` = `pcall` 안에서 `TextService:FilterStringAsync(text, userId, Enum.TextFilterContext.PublicChat)` → `result:GetNonChatStringForBroadcastAsync()`(둘 다 yield), `Config.Clan.FilterTimeout` 초 안에 못 끝나면 `(false, nil)`(스레드를 따로 띄우고 `task.delay` 로 경쟁시킨다, 늦게 끝난 결과는 버림). 작성자가 서버에 없으면(이탈) 호출이 실패하므로 `(false, nil)`.
- **Heartbeat 한 곳**: `TickInterval` 마다 (1) `ClanSync.due` 로 재조회 시작(`task.spawn` + `ops.fetch(clanId, false)` → `applyRecord` → 시그널·검증·복제 표시) (2) `takePublishes` 로 발행(`task.spawn` + `pcall(PublishAsync)`, 실패는 `Log.warn` 만) (3) `ClientSyncInterval` 마다 dirty 플레이어에게 `Net.fireClient(ClanStateChanged, player, state)`. 수신: `Start` 에서 `pcall(SubscribeAsync(Config.Clan.MessagingTopic, cb))`(실패는 로그만, `Debug.ClanDisableMessaging` 이면 안 함), `cb` 는 `ClanSync.decode` → `onMessage`.
- **정리**: `ProfileReleasing`/`PlayerRemoving` 에서 `untrackUser`, 활성 클랜이 있었으면 `ActiveClanChanged(player, nil, old)`, 플레이어 상태 삭제. 소속 접속자가 없는 캐시는 `ClanSync` 가 버린다.
- **같은 클랜 판정**: `Init` 에서 `RelationService.setClanResolver(ClanService.areSameClan)`(오류=같은 클랜 아님, D-017). 괴수↔인간 칸은 `ClanProtected = false` 라 클랜과 무관하게 데미지가 들어간다(1단계 표 그대로).
### 3.8 `Logic/ClanUiState` + 클라이언트
`ClanUiState.compute(args) → ViewModel{ Title, CloseText, OpenText, Tabs, Panel }`(패널 모드 `Loading/Verifying/Member/NoClan`, 버튼 활성화 규칙은 스텁 머리말), `messageFor(strings, code)`, `resolveSelected`, `isBlank`. `ClanController`(Priority 62): `Start` 에서 `Net.onClientEvent(ClanStateChanged)` 를 먼저 구독하고 `Net.invokeServer(ClanGetState)` 로 조회(nil·오류면 `Ui.Clan.StateRetrySeconds` 뒤 재시도), `ClanSync.mergeClientState` 로 `Seq` 병합, Attribute `Faction` 감시, `ClanUiState.compute` → `ClanView:Render`(변경은 `task.defer` 로 합침). View: `ClanView.new(options)`, `:Render(vm)`, `:SetMessage(text)`, `:SetBusy(bool)`, `:SetOpen(bool)`, `:Destroy()`, 시그널 `OpenRequested/CloseRequested/TabSelected(faction)/CreateRequested(name)/JoinByNameRequested(name)/JoinRequested(clanId)/LeaveRequested/DeleteRequested/AddChannelRequested(name)/RemoveChannelRequested(channelId)/InputChanged(kind, text)`(같은 패키지 안의 약속, 조정 가능). 요청 → `Net.invokeServer(Names.Remote.Clan*, ...)` → `(ok, code)`, 첫 값이 nil(서버 호출 제한)이거나 오류면 `Throttled`; 요청 중 `SetBusy`; 이름 입력은 **버튼을 눌렀을 때만** 서버로 보낸다(타자마다 보내지 않는다). 삭제 버튼은 첫 누름에서 `ConfirmingDelete = true`(`Ui.Clan.ConfirmSeconds` 뒤 해제), 확인 단계의 두 번째 누름이 요청을 보낸다.
- **배치**: '클랜' 열기 버튼은 왼쪽 가운데 2a 상점 버튼 **바로 아래**(Config.Ui.Clan 머리말의 식: `화면높이×PointsHud.AnchorY + PointsHud.Size[2] + Shop.OpenButtonGap + Shop.OpenButtonSize[2] + Clan.OpenButtonGap`, 가로 `PointsHud.Margin`). 휴대폰 가로 화면에서는 같은 줄 상점 버튼 오른쪽으로 옮기는 대체 배치가 `ClanView` 에 있다(12단계에서 확정). 패널은 가운데(막 포함, 바깥을 누르면 닫힘, 화면보다 크면 스크롤). 진영 탭 3개(`Strings.Faction`, 현재 진영 `TabCurrentOutlineColor` 강조 + `CurrentMarker`), 선택 탭의 내용. 입력은 `TextButton.Activated`·`TextBox`, 터치 크기는 `Config.Ui.Clan`(버튼 150×64, 행 84, 탭 64, 입력 64), `ScreenGui`: `ResetOnSpawn = false`, `ScreenInsets = CoreUISafeInsets`, `DisplayOrder = Ui.Clan.DisplayOrder(46)`(패널·막). 열기 버튼은 별도 `ScreenGui "ClanOpen"`(`DisplayOrder = Ui.Clan.OpenButtonDisplayOrder(44)`, 상점 모달 45 보다 아래)에 둬서 상점 막 위로 뚫고 나오지 않게 한다(클랜 패널이 열리면 46 막이 상점 버튼을 덮으므로 양쪽 대칭), `UIScale` 는 `ShopView` 선례(모바일 판정 → `Config.Platform.Mobile.UiScale`, 투명 틀 `1/배율`). 수치·문구는 전부 Config.

## 4. Config (값은 스캐폴딩에 있음 — 전부 임시값, 관계는 스펙이 검사)
| 섹션 | 키(요지) |
|---|---|
| `Clan` | 저장: `StoreName StudioStoreSuffix RecordKeyPrefix NameKeyPrefix MaxKeyLength GuidLength NameHashLength` / 이름: `Name{Min,Max} ChannelName{Min,Max} MaxInputBytes` / 한도: `MaxMembers MaxChannels MaxListedClans MaxRecordBytes RadioFactions ChannelManageOwnerOnly ChannelIdPrefix` / 동기화: `RefreshInterval TickInterval MaxRefreshPerTick MessagingTopic MessageRefreshDelay MessageRetryDelay PublishMinInterval PublishMaxPerMinute MaxMessageBytes TopicMaxLength DataStoreReadCacheSeconds ClientSyncInterval` / 작업: `ClaimGrace OpDeadline OpMaxRetries CreateCooldown StoreOpBurst StoreOpRefill FilterTimeout` |
| `Strings.Clan` | 화면 문구 + `Result`(`ClanRules.Code` 전부 + `Throttled`) |
| `Ui.Clan` | 배치·크기·색(터치 친화, `TabOutlineThickness` 포함) |
| `Net.RateLimitOverrides` | `Clan.GetState/Create/Join/JoinByName/Leave/Delete/AddChannel/RemoveChannel` |
| `Debug` | `ClanVerboseLog ClanDisableMessaging` |
관계: `MessagingTopic` 길이 1~80 / `RecordKeyPrefix + GuidLength ≤ MaxKeyLength` / `NameKeyPrefix + 가장 긴 진영 + "_" + NameHashLength ≤ MaxKeyLength` / `ClanSync.estimateSize(최악) ≤ MaxMessageBytes` / `PublishMaxPerMinute ≤ 600` / `ClaimGrace > OpDeadline` / `MessageRetryDelay > DataStoreReadCacheSeconds` / `RefreshInterval ≥ MessageRefreshDelay` / `ClanRules.worstCaseSize ≤ MaxRecordBytes < Data.MaxValueBytes` / `RadioFactions` 키 ⊂ `Names.Faction`, `Monster` 없음 / `StoreName + StudioStoreSuffix` ≤ 50 / `Strings.Clan.Result` 키 = `ClanRules.Code` 키 + `Throttled` / `Ui.Clan` 터치 크기 하한 / `Net` 새 리모트 키 일치. 수치는 코드에 쓰지 않는다(0·1·-1·인덱스 제외). 새 키가 필요하면 요청 사항으로 보고한다.

## 5. Names
`Attr.ClanId`(`"ClanId"`, string, Player, 활성 클랜 — 공개 정보, 서버만 설정), `Attr.ClanName`(`"ClanName"`, 필터 통과본). `Remote`: `ClanGetState "Clan.GetState"`(RF), `ClanStateChanged "Clan.StateChanged"`(RE, 본인에게만), `ClanCreate/ClanJoin/ClanJoinByName/ClanLeave/ClanDelete/ClanAddChannel/ClanRemoveChannel`(RF). 슬롯 전체·멤버 수·채널·서버 목록은 Attribute 로 복제하지 **않는다**(본인 전용 이벤트, 2a D-035 와 같은 원칙).

## 6. 리모트 프로토콜
| 이름 | 방향 | 인자 | 반환 | 서버 검증(순서) |
|---|---|---|---|---|
| `Clan.GetState` | RF C→S | 없음 | `ClientState` 또는 nil(로드 전) | 레이트 리밋 1/s(버스트 3). 인자 무시, 호출자 본인 것만 |
| `Clan.StateChanged` | RE S→본인 | `ClientState` | — | 서버만 발화, `ClientSyncInterval` 로 합침, `Seq` 는 플레이어별 전송마다 +1 |
| `Clan.Create` | RF | `faction: string, name: string` | `(ok, code)`, 제한에 걸리면 nil | 레이트 리밋 → 진영 3값 → 이름 문자열·`MaxInputBytes` → 로드·`Busy`·`Cooldown` → `ClanOps.create`(검증·필터·선점·레코드·포인터) |
| `Clan.Join` | RF | `faction, clanId` | 같음 | 진영 → `isClanId` → 로드·`Busy` → `ClanOps.join`(레코드의 진영 ≠ 요청 진영이면 `WrongFaction`) |
| `Clan.JoinByName` | RF | `faction, name` | 같음 | 진영 → 이름 문자열 → `ClanOps.joinByName`(정규화 키로 선점 레코드 조회) |
| `Clan.Leave` / `Clan.Delete` | RF | `faction` | 같음 | 진영 → 로드·`Busy` → `ClanOps.leave/delete`(삭제는 서버가 레코드의 `OwnerUserId` 와 대조, 클라이언트 값 불신) |
| `Clan.AddChannel` / `Clan.RemoveChannel` | RF | `faction, name` / `faction, channelId` | 같음 | 진영 → 이름·`isChannelId` → `ClanOps.addChannel/removeChannel`(`RadioFactions`·권한·상한은 레코드 규칙) |
`ClientState`: `{ Seq, Slots = { [진영] = SlotInfo }, Lists = { [진영] = { ListEntry } } }`(`ClanSync` 스텁의 타입). 다른 사람의 UserId·클랜 ID 가 아닌 것은 넣지 않는다(목록의 클랜 ID 는 가입 요청용 공개 값).

## 7. 수명주기·Priority
| 이름 | Priority | Init(대기 금지) | Start |
|---|---|---|---|
| `DataService` | 10 | (2a 그대로) | (2a 그대로) |
| `ClanService` | 48 | 시그널·리모트 9개 연결, `DataService.ProfileLoaded/ProfileReleasing`·`FactionService.FactionChanged`·`PlayerRemoving` 구독, `Heartbeat` 연결, `RelationService.setClanResolver`, 설정 `assert`(키 길이 등) | `openStore`(yield) → 구독(`SubscribeAsync`, pcall) → 이미 `Loaded` 인 플레이어의 슬롯 불러오기 |
| `ClanController` | 62 | View 생성(PlayerGui 가 이미 있으면) | 이벤트 구독 → 조회 재시도 |
순서의 근거: 활성 클랜은 `ProfileLoaded` 와 `FactionChanged` 중 늦게 오는 쪽에서 계산하므로 어느 순서든 같은 결과다.

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 4(전투) | 데미지 판정은 `RelationService.canDamage`(같은 클랜 + `ClanProtected` 칸이면 불가). 클랜 쪽 추가 호출 없음. 활성 클랜이 TTL 만큼 늦게 바뀔 수 있다(탈퇴 직후 로컬은 즉시, 원격 서버의 다른 멤버 관점은 최악 `RefreshInterval + TickInterval`) |
| 10(경보) | 설치자와 같은 클랜원 = `ClanService.getOnlineMembers(getActiveClanId(설치자))` 또는 `areSameClan`. 클랜원 변동은 `ActiveClanChanged`/`ClanChanged` |
| 11(무전) | 하위 채널 목록 `getChannels(clanId)`(Civilian·Military 클랜만 비어 있지 않음), 변경 `ClanChannelsChanged(clanId)`, 채널 소속 후보 `getOnlineMembers(clanId, true)`, 생성·삭제 권한은 기본 클랜장만(`ChannelManageOwnerOnly`, D-009 는 11단계에서 확정 유지). 채널 ID 는 클랜 안에서만 유일(`Ch1`…, 삭제 후 재사용 안 함) |
| 12(모바일) | 클랜 열기 버튼·패널 배치 최종 점검(§3.8 식) |
| 모든 단계 | 클랜 소속·포인터 변경은 `ClanService` 의 공개 함수로만(프로필 `ClanIds` 를 직접 건드리지 않는다). 프로필 변경은 `DataService.mutate` 로만 |

## 9. 테스트 계획
스펙 위치 `tests/unit/clan/*.spec.luau`. 시간·난수·저장소·메시징·필터는 주입한다. 연결부는 D-020 방식(실제 소스를 가짜 환경에서 실행).
### 9.1 테스트 지원 (test-support — 가장 먼저 완성)
**`FakeMessagingService`**: `local hub = FakeMessagingService.newHub({ schedule = function(seconds, fn) end, selfDelivery = true|false, maxMessageBytes = 1024 })`, `hub:connect("A") → MessagingService 모양 객체`: `SubscribeAsync(topic, cb) → 연결 { Disconnect, Connected }`(cb 는 `{ Data, Sent }` 메시지를 별도 스레드로 받음), `PublishAsync(topic, message)`. 공식 한도 흉내: 토픽 1~80자 아니면 오류, 직렬화 1kB 초과 오류. 자기 서버 수신은 문서에 없으므로 `selfDelivery` 로 설정. 주입: `hub:dropNext(count, topic?)`, `hub:dropWhen(fn)`, `hub:setDelay(seconds | fn(msg)->seconds)`, `hub:duplicateNext(count)`, `hub:reorderNext(count)`(다음 count 개를 역순 전달), `hub:failNext(op, count, message, server?)`(발행·구독 오류), `hub:clearInjections()`. 검사: `hub.published`(서버·토픽·Data·시각), `hub:subscriptionCount(server, topic)`, `hub:deliveredCount(server)`. `tests/unit/clan/fakemessagingservice.spec` 가 위 의미 전부를 시험.
**`FakeTextService`**: `FakeTextService.new({ bannedWords = { "..." }, presence = function(userId)->boolean })`, `:FilterStringAsync(text, userId, context) → 결과 객체`(`GetNonChatStringForBroadcastAsync()`, `GetNonChatStringForUserAsync(toUserId)`; 금지어의 글자를 `#` 로 치환; `userId` 가 서버에 없으면(`presence` false) 오류 — 문서 확인 사항 재현; 컨텍스트가 `Enum.TextFilterContext` 값이 아니면 오류). 주입: `failNext(count, message)`, `nilNext(count)`(결과 nil), `failResultNext(count, message)`(결과 메서드 오류), `setLatency(seconds)`(시계 주입 필요), `calls = { { text, userId, context } }`. 스펙 `faketextservice.spec`.
**`ServiceWorld` 확장(추가만, 1단계·2a 시험 불변)**: `opts.messagingHub`(서버들이 공유, 없으면 세계 전용) → `game:GetService("MessagingService")` = `hub:connect(serverName)`, `world.messaging`; `opts.textService`(`FakeTextService`, 없으면 세계 전용 기본) → `game:GetService("TextService")`, `world.text`(기본 presence = 그 세계의 `Players`); 전역 `Enum.TextFilterContext = { PublicChat = {Name, Value}, PrivateChat = ... }`; 리모트 호출 도우미 `world.clanCall(player, remoteName, ...)`(동기 구간 감시는 `world.invoke` 와 같은 규약), `world.clanState(player)`, `world.firedTo` 로 `ClanStateChanged` 기록. 서비스 목록 `{ "DataService", "FactionService", "RelationService", "ClanService" }` 가 로드·Init·Start 순서대로 동작해야 한다(`ShopService` 등 기존 서비스와도 함께).
### 9.2 사양 문장 → 스펙
| 사양 문장 / 항목 | 스펙 | 테스트 이름(대표) |
|---|---|---|
| "클랜은 진영별로 분리", "진영마다 클랜 1개" | `clanops`, `clanservice_sim` | "진영 슬롯에 클랜이 있으면 만들기·가입은 AlreadyInClan" / "슬롯은 현재 진영과 무관하게 관리" / "다른 진영의 클랜 ID 로 가입하면 WrongFaction" / "진영 문자열은 3값만(그 밖은 Invalid)" |
| "현재 진영의 클랜이 자동으로 적용" | `clanservice_sim`, `clansync` | "활성 클랜 = 현재 진영 슬롯의 클랜(FactionChanged·ProfileLoaded 순서와 무관)" / "진영 전환 시 활성 클랜 교체 + ActiveClanChanged + Attribute" / "미검증 슬롯은 활성이 아니다" |
| "가입과 탈퇴는 자유(승인 없음)" | `clanrules`, `clanops` | "가입은 승인 없이 즉시" / "이미 멤버면 멱등 성공" / "인원 상한 Full" / "탈퇴 후 포인터 지움" |
| "클랜장은 클랜을 삭제할 수 있다" | `clanrules`, `clanops_scenarios` | "삭제는 클랜장만(레코드의 OwnerUserId 대조, 클라이언트 값 불신)" / "삭제 뒤 이름 선점 반납" / "삭제 표시 레코드는 되살아나지 않음" / "클랜장 탈퇴 → 가장 먼저 가입한 멤버에게 이양(동률은 UserId 작은 쪽)" / "마지막 멤버 탈퇴 → 삭제" |
| "같은 클랜끼리는 데미지가 없다" | `clanservice_sim` | "areSameClan: 활성 클랜 ID 가 같고 nil 아님" / "RelationService.canDamage 가 같은 클랜 인간끼리 false, 괴수↔인간은 클랜과 무관하게 true" / "탈퇴·삭제 직후 로컬 areSameClan false" / "다른 서버의 탈퇴·삭제는 최악 TTL 이내에 반영" / "resolver 오류는 같은 클랜 아님" |
| "무전 하위 채널을 여러 개(민간인·군대, 영구 저장)" | `clanrules`, `clanservice_sim` | "괴수 클랜은 Unsupported" / "채널 상한 ChannelsFull" / "채널 이름 중복 거부" / "기본 클랜장만 추가·삭제" / "채널 ID 증가 카운터는 삭제 후 재사용 안 함" / "채널 이름도 필터를 통과" / "getChannels 는 생성 순" / "ClanChannelsChanged" |
| "클랜 소속은 서버를 나가도 유지·서버 간 공유" | `clanservice_scenarios` | "서버 A 에서 가입 → 나감 → 서버 B 에서 접속하면 같은 클랜" / "A 의 가입이 B 의 다른 멤버 캐시에 메시지로 즉시, 메시지 유실이면 TTL 로 반영" |
| 이름 규칙(D-043) | `clanname` | "길이·허용 문자·공백 정리·제어/보이지 않는/양방향 제어 문자 거부" / "비교 키: 대소문자·공백·-·_ 무시" / "한글 이름의 키 길이 ≤ 50" / "해시는 결정적·고정 길이" |
| 필터(fail closed) | `clanops`, `clanservice_sim` | "필터 결과가 입력과 다르면 NameFiltered" / "필터 오류·nil·시간 초과는 거절, 재시도 없음" / "같은 이름은 한 작업에서 한 번만 필터" / "작성자가 서버에 없으면 거절" |
| 이름 유일·낡은 선점 | `clanrules`, `clanops_scenarios` | "같은 이름 동시 생성은 한 명만 성공" / "낡은 선점 인계(삭제된 레코드, 레코드 없음 + ClaimGrace 경과), 진행 중인 생성은 가로채지 않는다" / "해시 충돌은 NameUnavailable" / "조건부 반납은 내 클랜일 때만" |
| 경쟁·치유(D-046) | `clanops_scenarios` | "동시 가입으로 인원 상한 초과 불가" / "가입과 삭제 경쟁" / "클랜장 탈퇴와 가입 경쟁" / "생성 도중 서버 종료(포인터만 남음·선점만 남음) 후 치유" / "응답 유실 뒤 재시도는 멱등" / "저장소 오류 뒤 보상(롤백)" |
| 포인터 검증(D-042) | `clansync`, `clanservice_scenarios` | "삭제된 클랜의 포인터가 불러오기 때 지워진다" / "내가 멤버 목록에 없으면 지운다" / "읽기 실패면 지우지 않고 미검증 유지" / "서버 B 캐시가 낡은 상태(메시지 전달·유실 모두)에서 A 가입 직후 B 접속해도 포인터 유지(신선한 읽기 확인)" |
| 동기화(D-047) | `clansync`, `clanservice_scenarios` | "TTL 재조회" / "메시지는 합쳐서 한 번만 재조회" / "낡은 Rev 무시" / "메시지 유실·중복·순서 뒤바뀜에도 수렴" / "발행 분당 제한·같은 클랜 합치기" / "소속 접속자 0 이면 캐시 버림" / "구독·발행 실패는 게임을 막지 않는다" |
| 공유 요청 제한(D-048) | `datastoreadapter_gate`, `dataservice_openstore` | "gate 를 공유한 두 어댑터의 동시 호출 합 ≤ 최대" / "openStore 는 Pending 동안 대기, Studio 접미사, Memory 대체, 라이브는 대체 없음" / "프로필 저장 동작 불변(2a 스펙 전부 통과)" |
| 복제·남용 방지(D-050) | `clanservice_sim`, `client_clan_sim` | "Attribute 는 활성 클랜만, 슬롯·목록은 본인에게만" / "Seq 병합" / "레이트 리밋 nil" / "Busy" / "Cooldown" / "프로필 미로드·이탈 중 요청은 NotLoaded" |
| 클랜 화면 | `clanuistate`, `client_clan_sim` | "탭·현재 진영 강조" / "슬롯 없음 → 가입·만들기·목록, 있음 → 탈퇴(+클랜장 삭제 확인 단계)" / "결과 코드 → 한국어(Result 전부)" / "열기 버튼이 상점 버튼 아래, 다른 UI 와 겹치지 않음" / "ResetOnSpawn=false·안전 영역" / "이름 입력은 버튼에서만 전송" / "PC·모바일 배율" / "teardown" |
| 정합 | `stage2b_consistency` | §4 관계 전부 + "Names/Strings/Net/Ui 키 정합" + "코드 표 ↔ Strings" + "ClanName·ClanRules 코드 일치" |
| 정적 규칙 | (2a) `profile_write_window` | "ClanService 가 프로필 필드를 직접 대입하지 않고 DataStoreService 를 쓰지 않는다"(기존 스펙이 그대로 지킨다) |
### 9.3 변이 시험(각 패키지가 자기 파일에 수행·보고, 원본 수정 금지)
- `ClanRules`: 인원 상한 검사 삭제 / 소유자 대조 삭제 / 이양 규칙(정렬·동률) / 마지막 멤버 삭제 누락 / 삭제 레코드 부활 허용 / 선점 조건부 반납의 ClanId 검사 삭제 / `TakeoverFrom` 검사 삭제 / NameKey(해시 충돌) 검사 삭제 / `RadioFactions` 검사 삭제 / 채널 ID 재사용
- `ClanName`: 보이지 않는/양방향 문자 거부 삭제 / 정규화 키의 소문자·구분자 제거 삭제 / 해시 길이 / 길이 검사 경계
- `ClanOps`: 필터를 두 번 부름 / 필터 실패를 통과로 처리 / 포인터-레코드 순서 뒤집기 / 롤백 삭제 / 선점 확인 삭제 / 낡은 선점의 "진행 중 가로채기 금지" 삭제 / 재시도 소진 후 성공 처리
- `ClanSync`: `Rev` 비교 삭제(낡은 읽기 채택) / Deleted 되돌림 허용 / 발행 합치기·분당 제한 삭제 / 관심 0 캐시 유지 / `reconcilePointer` 의 Clear 조건 삭제 / 미검증을 활성으로 인정
- `ClanService`: `Busy` 직렬화 삭제 / 쿨다운 삭제 / 진영 검증 삭제 / 포인터 검증에서 `Busy` 건너뛰기 삭제 / 활성 클랜 재계산 누락(FactionChanged 쪽) / 시그널 누락 / 구독 실패 시 오류 전파 / Attribute 에 미검증 값 설정
- `DataService.openStore`·`gated`: 자리 반납 삭제 / gate 비공유 / 라이브에서 메모리 대체 허용

## 10. 결정·위험·미결
### 결정(`docs/DECISIONS.md` D-042~D-053)
D-042 소속의 권위=클랜 레코드·프로필 포인터는 검증되는 포인터·검증된 슬롯만 활성 / D-043 이름 규칙·키·필터 / D-044 레코드 모양·삭제 표시(Deleted 유지)·선점 레코드 / D-045 진영당 슬롯 1개·진영 무관 관리·활성 클랜 계산 / D-046 생성·가입·탈퇴 순서와 보상(자가 치유) / D-047 서버 간 동기화(TTL 이 정확성, 메시지는 가속) / D-048 공유 요청 제한(`openStore`·`gate`) / D-049 같은 클랜 판정 / D-050 복제·남용 방지 / D-051 무전 하위 채널 데이터 / D-052 탐색(이름 + 이 서버 목록) / D-053 클랜장 규칙·UserIds 메타데이터. D-009(채널 생성 권한)는 11단계에서 확정 유지.
### 위험
- **공식 문서에 없는 것(가정)**: MessagingService 가 Studio 에서 동작하는지·자기 서버 수신 여부(→ 코드는 둘 다에 의존하지 않음), 메시지 한도 숫자(주어진 값 1kB·분당 한도를 Config 고정값으로 두고 실제 값은 라이브에서 확인), `UserIds` 개수 한도(오류 512, 숫자 없음 → 클랜장 한 명만 새로 붙임: 만들 때 만든 사람, 탈퇴로 이양되면 새 클랜장), `UpdateAsync` 취소 반환값(D-039). `TextFilterResult:GetNonChatStringForBroadcastAsync`·`TextFilterContext.PublicChat` 은 문서로 확인됨. "작성자가 서버에 없으면 호출 불가"는 문서에 명시가 없어 보수적으로 가정(이탈하면 거절).
- **두 저장소 사이 원자성 없음**: 서버가 중간에 죽으면 포인터만/선점만/유령 멤버(응답 유실 보상 실패)가 남는다 → 포인터는 검증이 지우고 선점은 낡은 선점 인계가 치유한다. **유령 멤버**(레코드에는 있으나 포인터 없음)는 멤버 수만 차지하고 자동으로는 지워지지 않는다(알려진 한계; 본인이 다시 가입하면 멱등 성공으로 정리, 클랜장 탈퇴 후보에는 포함될 수 있음).
- **보호 지연**: 다른 서버에서 일어난 탈퇴·삭제는 최악 `RefreshInterval + TickInterval` 동안 낡은 `areSameClan` 이 남는다(보호가 길어지는 쪽 — 위험하지 않음). 미검증 슬롯은 활성이 아니므로 접속 직후 몇 초는 보호가 없다.
- **DataStore 비용**: 접속자가 속한 클랜 수 × (1 읽기 / `RefreshInterval`) + 작업별 UpdateAsync. 100명이 서로 다른 클랜이어도 분당 약 200 읽기 — `MaxRefreshPerTick`·공유 gate(동시 20)로 억제. 실제 한도 확인은 라이브.
- **필터 지연·실패 = 만들기 불가**(fail closed). 필터를 거친 저장된 이름은 표시할 때 다시 거르지 않는다(작성자가 오프라인이면 다시 걸 수 없음). 사용자 신고·검토 도구는 없다.
- **알려진 한계**: 전체 클랜 순위·검색 없음(이름 정확 일치 + 이 서버 목록), 클랜장 이양 UI 없음(탈퇴 시 자동만), 멤버 강제 퇴출 없음, 클랜 이름 변경 없음, 같은 UserId 의 두 서버 동시 작업은 레코드 규칙의 멱등성으로만 안전.
- Roblox 연결부(메시징·필터·화면·터치)는 가짜 환경에서만 시험 → PROGRESS.md 사용자 확인 목록(통합 단계가 추가).
### 미결
11단계의 채널 생성 권한 최종 확정(D-009), 12단계의 클랜 버튼 최종 위치, 클랜 이름 신고·검토 정책.

## 12. 작업 패키지와 파일 소유권 (겹침 없음)
| 패키지 | 소유 파일 | 읽을 범위 |
|---|---|---|
| **test-support**(최우선) | `tests/support/FakeMessagingService.luau`, `FakeTextService.luau`, `ServiceWorld.luau`; `tests/unit/clan/fakemessagingservice.spec.luau`, `faketextservice.spec.luau`, `serviceworld_clan.spec.luau` | 이 문서 §9.1, `tests/support/{FakeDataStore,ServiceWorld}.luau`, `tests/unit/data/fakedatastore.spec.luau`(스타일), stage-2a §9.1 |
| **clan-rules** | `src/shared/Logic/ClanName.luau`, `ClanRules.luau`, `ProfileSchema.luau`(`setClanId` 만), `DataStoreAdapter.luau`(`newGate/gated` 만); `tests/unit/clan/clanname.spec.luau`, `clanrules.spec.luau`, `clanrules_channel_claim.spec.luau`(800줄 제한으로 분할: 채널·이름 선점 규칙), `profileschema_clan.spec.luau`, `datastoreadapter_gate.spec.luau`, `stage2b_consistency.spec.luau` | 이 문서 §3.1·3.2·3.5·3.6·4, 두 스텁 머리말, `ProfileSchema`·`DataStoreAdapter` 기존 코드, `tests/unit/data/stage2a_consistency.spec.luau`(스타일), `Config/Clan.luau` |
| **clan-ops** | `src/shared/Logic/ClanOps.luau`, `ClanSync.luau`; `tests/unit/clan/clanops.spec.luau`, `clanops_scenarios.spec.luau`, `clansync.spec.luau` | 이 문서 §3.3·3.4·9, `ClanRules`·`ClanName` 스텁(+구현), `DataSession.classifyError/retryDelay`, `tests/support/FakeDataStore.luau`, `tests/unit/data/datasession_scenarios.spec.luau`(두 서버 시나리오 스타일) |
| **clan-server** | `src/server/Services/ClanService.luau`, `DataService.luau`(`openStore`·공유 gate 만); `tests/unit/clan/clanservice_sim.spec.luau`, `clanservice_scenarios.spec.luau`, `dataservice_openstore.spec.luau` | 이 문서 §3.6·3.7·6·7, 모든 Logic 스텁, `DataService`·`ProfileSyncService`·`ShopService`·`FactionService`·`RelationService`, `tests/support/ServiceWorld.luau`(확장 후), `tests/unit/data/{dataservice_sim,shopservice_sim,profilesync_sim}.spec.luau`(스타일) |
| **clan-client** | `src/client/Controllers/ClanController.luau`, `src/client/Ui/ClanView.luau`, `src/shared/Logic/ClanUiState.luau`, `tests/support/ClientWorld.luau`(추가만); `tests/unit/clan/clanuistate.spec.luau`, `client_clan_sim.spec.luau` | 이 문서 §3.8·5·6, `ClanSync`(타입·`mergeClientState`), `ShopController`·`ShopView`·`PointsHudView`·`DataController`, `tests/support/ClientWorld.luau`, `tests/unit/data/client_shop_sim.spec.luau`(스타일) |
| **통합(integration)** | 그 밖의 모든 파일(스캐폴딩 조정, `docs/**`, `PROGRESS.md`, `tools/check/apinames_allow.txt`) | 전체 |
설계자 소유(구현자는 읽기만, 변경 필요 시 요청): `Config/*`, `Names.luau`(자기 항목 추가만 예외), `docs/**`, `tools/check/apinames_allow.txt`(새 API 이름은 공식 문서 확인 후 이유와 함께 등재를 요청). 각 구현자는 자기 파일에만 `stylua`/`selene` 를 돌린다. 전체 게이트는 통합 단계. git 명령 금지.
의존 순서: **test-support → clan-rules → (clan-ops ∥ clan-client) → clan-server → 통합**. 뒤 패키지는 앞 패키지의 **시그니처**에 맞춰 먼저 쓸 수 있으나 시험은 해당 Logic 이 구현된 뒤에 돌린다.

## 결과 (2b 완료)

게이트 `lune run scripts/check` 전체 통과(StyLua·Selene·Lune 테스트·requires·apinames·rojo build). 구현은 §3 의 계약과 같은 시그니처로 완료되었다.

### 구현된 것(공개 API 요약)
- **순수 규칙(`src/shared/Logic/`, Roblox 없이 Lune 으로 시험)**: `ClanName`(이름 검증·정규화 키·DataStore 키·클랜/채널 ID 형식), `ClanRules`(클랜 레코드 변환 `create/join/leave/delete/transferOwner/addChannel/removeChannel`, 이름 선점 `claimName/releaseName/isStaleClaim`, 읽기 도우미, 결과 코드 표 `Code` 24개), `ClanOps`(`ClanOps.new(deps)` → `create/join/joinByName/leave/delete/addChannel/removeChannel/fetch`, 재시도·필터 1회·보상 순서), `ClanSync`(캐시·TTL `due`·메시지 `encode/decode`·발행 합치기·`reconcilePointer`·`activeClanId`·클라이언트 상태 `buildClientState/mergeClientState`), `ClanUiState`(`compute/messageFor/resolveSelected/isBlank`), `ProfileSchema.setClanId`(프로필 `ClanIds[진영]` 의 유일한 수정 창구, CAS), `DataStoreAdapter.newGate/gated`(프로필·클랜 공유 요청 제한).
- **서버**: `ClanService`(Priority 48) — `ActiveClanChanged/ClanChanged/ClanChannelsChanged` 시그널, `areSameClan/getActiveClanId/getClanId/getClanInfo/getChannels/getOnlineMembers`, `create/join/joinByName/leave/delete/addChannel/removeChannel`(전부 `(boolean, code)`). Init 에서 `RelationService.setClanResolver(areSameClan)` 주입, Heartbeat 한 곳에서 TTL 재조회·MessagingService 발행, 플레이어 Attribute `ClanId`/`ClanName`(활성 클랜) 설정. `DataService.openStore(baseName, studioSuffix)` 추가(프로필·클랜이 같은 gate 공유).
- **클라이언트**: `ClanController`(Priority 60대, `Clan.GetState`/`Clan.StateChanged` 수신) + `Ui/ClanView`(왼쪽 가운데 상점 버튼 바로 아래 '클랜' 버튼, 진영 탭 3개, 가입·만들기·이 서버 클랜 목록·탈퇴·클랜장 삭제 확인 2단계·채널 추가/삭제, PC·모바일 배율).
- **리모트**: `Clan.GetState`·`Clan.Create/Join/JoinByName/Leave/Delete/AddChannel/RemoveChannel`(RemoteFunction, 서버가 `(ok, code)` 반환), `Clan.StateChanged`(RemoteEvent, 본인에게만). 클라이언트가 보내는 값은 진영·이름·ID 문자열뿐이고 소속·권한·같은 클랜 여부는 전부 서버가 정한다.
- **테스트 지원**: `FakeMessagingService`(유실·중복·지연·순서 뒤바뀜 주입), `FakeTextService`(금지어·작성자 부재 오류·nil·지연 주입), `ServiceWorld` 확장(클랜 서비스 구동), `ClientWorld` 확장(클랜 화면 구동).

### 테스트 수
합계 **1806개**(스펙 59개). 이번 단계에서 스펙 17개·429개를 추가했다(2a 종료 시 1377개·스펙 42개).

| 구분 | 개수 | 스펙(개수) |
|---|---|---|
| 테스트 지원 | 47 | `fakemessagingservice`(19), `faketextservice`(12), `serviceworld_clan`(16) |
| 순수 규칙 | 257 | `clanname`(37), `clanrules`(31), `clanrules_channel_claim`(28), `profileschema_clan`(14), `datastoreadapter_gate`(12), `clanops`(43), `clanops_scenarios`(24), `clansync`(36), `clanuistate`(32) |
| 일관성(Config·Names·Strings·표 교차검사) | 40 | `stage2b_consistency`(40) |
| Roblox 연결부 시뮬레이션(D-020) | 85 | `clanservice_sim`(22), `clanservice_scenarios`(20), `dataservice_openstore`(8), `client_clan_sim`(35) |

(스펙별 개수는 `lune run tests/run clan/<이름>` 으로 확인한 값에서 접두사가 같은 스펙(`clanops`/`clanops_scenarios`, `clanrules`/`clanrules_channel_claim`)의 겹침을 뺀 것이다. 합계 429 = 47 + 257 + 40 + 85.) 시험 방식은 2a 와 같다: 순수 모듈은 시계·난수·저장소·필터를 주입하고, 서버·클라이언트 연결부는 가짜 Roblox 환경에서 **실제 소스**를 실행하며(서버 두 대·메시지 유실·중복·순서 뒤바뀜·필터 실패·세션 종료 도중 경쟁 포함), 변이 시험으로 시험이 실제로 규칙을 잡는지 확인했다.

### 알려진 한계
1. **Roblox 연결부는 가짜 환경에서만 검증했다.** 실제 MessagingService(Studio 동작·자기 서버 수신 여부는 문서에 없음 — 코드는 둘 다에 의존하지 않고 TTL 재조회가 정확성을 보장), 실제 `TextService:FilterStringAsync`(작성자가 서버에 없을 때 오류라는 가정), 실제 DataStore 요청 한도, 화면 모양·터치는 PROGRESS.md 사용자 확인 목록으로 확인한다.
2. **두 저장소(클랜 레코드·프로필 포인터) 사이에 원자성이 없다.** 서버가 중간에 죽으면 포인터만/선점만 남을 수 있고 포인터 검증·낡은 선점 인계가 치유한다. **유령 멤버**(레코드에는 있고 포인터는 없음)는 자동으로 지워지지 않는다(본인이 다시 가입하면 정리).
3. **보호 지연**: 다른 서버에서 일어난 탈퇴·삭제는 최악 `RefreshInterval + TickInterval` 동안 낡은 `areSameClan` 이 남는다(보호가 길어지는 쪽). 미검증 슬롯은 활성이 아니므로 접속 직후 몇 초는 같은 클랜 보호가 없다.
4. **기능 한계**: 전체 클랜 순위·검색 없음(이름 정확 일치 + 이 서버 목록), 클랜장 이양 UI 없음(탈퇴 시 자동 이양만), 멤버 강제 퇴출 없음, 클랜 이름 변경 없음, 신고·검토 도구 없음. 필터 지연·실패 = 클랜 만들기 불가(fail closed).
5. **DataStore 비용**: 접속자가 속한 클랜 수 × (1 읽기 / `RefreshInterval`). `MaxRefreshPerTick`·공유 gate(동시 20)로 억제했으나 100명 규모의 실제 부하는 라이브에서만 확인된다. 메시지 한도(1kB·분당)는 주어진 값을 Config 임시값으로 두었다.
6. **UI 겹침**: 상점 창이 열려 있을 때 클랜 열기 버튼이 위에 보인다(DisplayOrder 46 > 45) → 12단계에서 확정. '같은 클랜 데미지 없음'은 전투(4단계)가 있어야 확인 가능하다.
7. 리뷰에서 보류된 항목은 없다.

### 다음 단계에 주는 인수인계 (전체 표는 §8)
- **3단계(맵)**: 클랜과 직접 관련은 없다. 스폰 공급자 계약(D-025, `stage-1.md`)을 따른다.
- **4단계(전투)**: 데미지 판정은 `RelationService.canDamage`(같은 클랜 + `ClanProtected` 칸이면 불가)를 그대로 쓴다. 클랜 쪽 추가 호출 없음. 클랜 보호는 괴수↔인간 칸에는 적용되지 않는다(1단계 표).
- **10단계(경보)**: 설치자와 같은 클랜원 = `ClanService.areSameClan` 또는 `getOnlineMembers(getActiveClanId(설치자))`. 변동은 `ActiveClanChanged`/`ClanChanged`.
- **11단계(무전)**: 하위 채널 목록 `getChannels(clanId)`, 변경 `ClanChannelsChanged(clanId)`, 채널 소속 후보 `getOnlineMembers(clanId, true)`. 생성·삭제 권한은 기본 클랜장만(`Config.Clan.ChannelManageOwnerOnly`, D-009 는 11단계에서 확정). 채널 ID 는 클랜 안에서만 유일(`Ch1`…, 삭제 후 재사용 없음). Civilian·Military 클랜만 채널을 가진다(`RadioFactions`).
- **12단계(모바일)**: 클랜 열기 버튼·패널 배치 최종 점검(§3.8 식), 상점 창과의 DisplayOrder 정리.
- **모든 단계**: 클랜 소속·포인터 변경은 `ClanService` 공개 함수로만, 프로필 변경은 `DataService.mutate` 로만, DataStore 는 `DataService.openStore` 로만 연다.
