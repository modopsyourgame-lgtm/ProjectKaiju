# 11단계 설계 계약 — 무전(주파수 텍스트 채널 · 클랜 하위 채널 · 음성 무전)

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, 결정 `docs/DECISIONS.md`(**D-292~D-301**, 그리고 D-009·D-042~D-053·D-247~D-291), 이전 계약 `stage-2b.md`(클랜 채널 데이터·`ClanService`), `stage-1.md`(진영·`FactionChanged`), `stage-10b.md`(UI 배치·컨트롤러·`BuildWorld` 패턴).
구현자는 자기 소유 파일(§11)만 수정한다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서의 "요청 사항"에 적는다. 기존 파일은 **추가·호출 지점 교체만**(기존 시험이 그대로 통과해야 한다).
**스캐폴딩(설계자가 이미 만듦, 읽기 전용)**: `Config/Radio.luau`(새, 값까지) · `Config/{Net,Strings(Radio),Ui(Radio),Debug(Radio)}.luau` 추가분 · `Data/RadioAccess.luau`(새) · `Names.luau` 추가분 · `default.project.json`(`VoiceChatService.UseAudioApi = Enabled`) · `tools/check/apinames_allow.txt`(`AddUserAsync`·`IsVoiceEnabledForUserIdAsync`·`SetCore`) · `Logic/{RadioFrequency,RadioRules,RadioLedger,RadioVoice,RadioUiState}.luau`(시그니처 스텁 `error("미구현")` — **스텁의 시그니처·export type·머리말 주석이 계약**이고 안 쓰는 인자의 `_` 는 구현하며 뗀다) · `tests/unit/radio/radio_config.spec.luau`(통과 중). 값이 불변식을 깨면 해당 패키지가 자기 구역 값만 조정할 수 있다(키 추가·삭제는 요청).

## 1. 범위
### 사양 문장(원문)
- "텍스트: TextChatService로 주파수마다 TextChannel을 만든다(Roblox 기본 필터링과 자동 번역이 그대로 적용되게 할 것. 자체 번역 구현 금지)."
- "군대는 공용 군 주파수에 자동 참가한다. 민간인은 무전기를 얻어도 채널이 없고, 주파수 번호를 맞춰야 대화할 수 있다." / "클랜 하위 채널은 클랜 섹션 규칙을 따른다."
- "음성: VoiceChatService UseAudioApi를 사용한다. 근거리 음성은 유지하고, 무전 송신 키를 누르는 동안만 같은 주파수 전원에게 거리 무관하게 전달한다(무전 느낌의 이퀄라이저 적용). 음성 자격이 없는 유저는 텍스트 무전만 쓴다."
- "군대 기본 지급: 소총 + 무전기(군 공용 주파수에 자동 참가)" / "PC 와 모바일 모두 지원(무전 송신 버튼 포함)" / "서버 권한" / "민간인·군대 클랜은 클랜 전용 무전 하위 채널을 여러 개 만들 수 있다"(2b 데이터).
### 하는 것
(1) 주파수 번호 체계·검증(D-293) (2) 장부(`RadioLedger`): 사람당 주파수 ≤ 1 + 클랜 채널 ≤ 1, 대상 `Target`, 송신 상태 (3) 서버 `RadioService`: 진영 연결(군인 자동 참가·전환 정리)·민간인 튜닝·클랜 채널 참가·대상 선택·송신 시작/끝·정리 (4) 텍스트: 활성 키마다 `TextChannel` 1개를 서버가 만들고 멤버를 `AddUserAsync`/`TextSource:Destroy()` 로 조정(D-295) (5) 음성: 자격 조회·캐시, 청취자별 `AudioDeviceOutput`, 송신 중 `AudioEqualizer`+`Wire`(D-298) (6) 클라이언트: 무전 버튼 1개(짧게 = 패널, 길게 = 송신, D-300)·패널(튜닝·클랜 채널·송신 대상·채팅 대상·음성 상태)·PC 키 `H`/`Z`·채팅 입력창 대상 전환(`TargetTextChannel`).
### 하지 않는 것
무전기 3D 모양·소리 에셋(자리표 없음 — 무전 소리 효과는 이퀄라이저뿐) · 음성 설정 영속 저장 · 서버 간 무전 · 채널 만들기·지우기 UI(2b 클랜 패널) · `/` 채팅 명령·전용 채팅 키 · 말하는 사람 표시·참가자 명단 · 자체 필터·번역·`SendAsync` · 성능 튜닝(13) · 탑승 중 HUD 와의 터치 겹침 정리(12) · 새 겹침 허용치(만들지 않는다).

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `Config/Radio` · `Data/RadioAccess` · `Names` · `Config/{Net,Strings,Ui,Debug}` 추가분 | 순수(Config) | 수치·진영별 사용 방식·이름·문구·배치 | 설계자(완료) |
| `Logic/RadioFrequency` | 순수 | 번호 유효성·+/- 이동(군 번호 건너뜀)·입력 파싱 | radio-logic |
| `Logic/RadioRules` | 순수 | 튜닝·클랜 채널 참가·대상 선택·송신 시작의 검증 순서와 코드 | radio-logic |
| `Logic/RadioLedger` | 순수 | 사람별 상태·채널 키 멤버 색인·Change 목록(참가·이탈·대상·송신 끊김)·사망/전환 정책 | radio-logic |
| `Logic/RadioVoice` | 순수 | 음성 자격 캐시·청취자 고르기(상한)·Wire 차이·이퀄라이저 값·시간 초과·객체 이름 | radio-logic |
| `Logic/RadioUiState` | 순수 | 스냅샷 파싱·버튼/패널 모델·문구·버튼 자리(격자 탐색)·누르기 제스처 | radio-logic |
| `tests/support/RadioWorld.luau`(새), `ServiceWorld`·`ClientWorld`(`opts.radio` 최소 확장) | 시험 지원 | 가짜 TextChatService·TextChannel·VoiceChatService·오디오 객체·클랜 연동 | radio-logic |
| `Services/RadioService`(90) + `server/Radio/{TextChannels,AudioRouter}`(새) | Roblox(서버) | 서비스 연결부 / TextChannel 생성·멤버 조정 / 오디오 객체·Wire 조정 | radio-server |
| `Controllers/RadioController`(81) + `Ui/{RadioButtonView,RadioPanelView}`(새) | Roblox(클라) | 스냅샷·입력·채팅 대상·알림 / 버튼 / 패널 | radio-client |

## 3. 공개 API
공통 규칙은 이전 단계와 같다(`--!strict`, 순수 모듈 `require` 금지·입력 불변·결정적, 설정 오류는 `error`, 외부 값은 코드/nil). 시각은 `workspace:GetServerTimeNow()`. 서비스끼리 `require` 금지(`ctx.Services`, 없는 서비스는 nil 검사). **순수 모듈의 규칙은 스텁 머리말이 정본이다**(검사 순서·코드 값·경계). 요점:
### 3.1 `RadioFrequency` / 3.2 `RadioRules`
- `RadioFrequency`: `isValid`(정수·범위·격자) · `isReserved`(군 번호) · `step`(처음이면 `CivilianStart`, 이후 ±칸, `Wrap`, 군 번호 건너뜀) · `parse`(숫자만 1~`MaxDigits` 글자).
- `RadioRules.Code`: `Ok Invalid WrongFaction Fixed Reserved NoClan NoChannel NoTarget NotAlive NoVoice NoMic Congested Failed`(= `Strings.Radio.Results` 키 − `Throttled`/`Error`). `checkTune`: `Invalid → WrongFaction → Fixed → Reserved → Ok` · `checkJoinClan`: `Invalid → WrongFaction → (나가기면 Ok) → NoClan → NoChannel → Ok` · `checkTarget`: `Invalid → WrongFaction → NoTarget → Ok` · `checkTransmit`: `WrongFaction → NotAlive → NoTarget → NoVoice → NoMic → Congested(송신 중이 아닐 때만) → Ok`. 떼기는 항상 허용.
### 3.3 `RadioLedger`
키 = `"F300"` / `"C:<클랜ID>/<채널ID>"`. 변경 함수는 장부를 제자리 수정하고 `Change{ Kind: Joined|Left|Target|TransmitStopped, UserId, Key?, Reason? }` 목록(순서 Left → Joined → TransmitStopped → Target)을 돌려준다. `setFaction`(군인 자동 참가·전환 시 전부 정리) · `tune` · `joinClan` · `syncClan`(활성 클랜·채널 소멸 반영) · `setTarget` · `onDeath`(송신만 풀림, `Config.Radio.Death`) · `beginTransmit/endTransmit` · `remove` · 조회 `get/membersOf/memberCount/keysOf/targetKeyOf/isTransmitting/transmitters/transmittersOn/channelKeys/counts`. 대상 자동 규칙: 유지 → 없으면 주파수 → 클랜 채널 → nil. **송신 대상 키의 멤버십이 사라지거나 대상이 바뀌면 송신은 자동으로 끊긴다.**
### 3.4 `RadioVoice`
`newCache/status/needsCheck/markPending/record/forget/pendingCount`(성공 TTL·실패 재시도 간격. 값이 한 번도 없을 때의 조회 중·실패는 `Unknown`. **TTL 이 지나도 `EligibilityStaleSeconds` 유예 동안은 새 결과가 올 때까지 마지막 성공 값을 계속 쓴다(stale-while-revalidate)** — 만료가 몰려 청취 Wire 가 끊기거나 일시 실패로 송신이 끊기는 것을 막는다. 유예를 넘기면 `Unknown`) · `plan`(대상 채널 멤버 중 본인 제외·`Hearable`·UserId 오름차순·`MaxListeners` 상한, `Dropped`) · `diff` · `equalizer`(범위 검증, 설정 오류만 `error`) · `isExpired` · 이름 함수 4개(`RadioOut_<id>`·`RadioEq_<id>`·`RadioIn_<id>`·`RadioLeg_<talker>_<listener>`).
### 3.5 `RadioUiState`
`parseSnapshot/acceptSnapshot` · `buttonState`(`Talking → NoChannel → TextOnly → Idle`, 보이지 않으면 nil) · `compute`(`ViewModel{ ButtonVisible, ButtonState, ButtonText, Panel }`) · `messageFor/noticeText` · `chatChannelName` · `buttonRect`(격자 탐색, 겹침 0 후보 우선) · `panelRect` · 제스처 `gestureNew/Press/Tick/Release/Cancel`(길게 = `TalkStart`·`TalkStop`, 짧게 = `TogglePanel`).
### 3.6 `RadioService` (서버, Priority 90) — `Services/RadioService.luau`
```lua
RadioService.MembershipChanged: Signal   -- :Connect(function(player: Player, key: string, joined: boolean) end)  장부 변경 직후(텍스트·음성 조정 전)
RadioService.TransmitChanged: Signal     -- :Connect(function(player: Player, transmitting: boolean, targetKey: string?, reason: string) end)  reason = 시작 "Pressed" 또는 끝 사유(RadioLedger Reason | "MaxSeconds" | "Voice" | "Released")
RadioService.tune(player: Player, frequency: any): (boolean, string)             -- 리모트와 같은 경로(서버 코드·시험용). 코드 = RadioRules.Code
RadioService.joinClanChannel(player: Player, channelId: any): (boolean, string)
RadioService.setTarget(player: Player, target: any): (boolean, string)
RadioService.setTransmit(player: Player, active: any): (boolean, string)         -- true = 눌림, false = 뗌(멱등). 거절이면 Radio.State 에 Notice(코드)를 실어 보낸다
RadioService.getFrequency(player: Player): number?                               -- 장부 값(군인 = 군 공용 번호)
RadioService.getClanChannel(player: Player): { ClanId: string, ChannelId: string }?
RadioService.getTarget(player: Player): string?
RadioService.isTransmitting(player: Player): boolean
RadioService.getMembers(key: string): { Player }                                  -- UserId 오름차순, 이 서버의 접속자만
RadioService.getSnapshot(player: Player): RadioUiState.Snapshot?                  -- Radio.GetState 응답과 같다
RadioService.getCounters(): { TextChannels, TextChannelsCreated, TextChannelsDestroyed, TextAdds, TextAddFailed, TextNoChat, TextRemoves, Reconciles, TransmitStarts, TransmitRejected: { [Code]: number }, TransmitEnds: { [reason]: number }, VoiceChecks, VoiceCheckFailures, ListenersDropped, Outputs, Equalizers, Wires, StateSends, Users, Memberships }
```
- **상태**: `ledger`(RadioLedger 1개) · 플레이어별 `{ Player, StateSeq, Dirty, LastSendAt, NoticeId, Notice, Reconciling, ReconcileDirty, TextMember: { [key]: true }, Janitor }` · `voiceCache`(RadioVoice) · 송신 중 청취자 집합(AudioRouter 가 보관) · 빈 채널 정리 시각 `{ [key]: number }` · Heartbeat 누적기 **하나**(`Service.TickInterval`).
- **진영 연결**: `FactionService.FactionChanged(player, new, old, reason)` → `RadioLedger.setFaction(ledger, Config.Radio, RadioAccess, userId, new)`(`reason == "Left"` 면 `remove`) → Change 처리. `SpawnService.CharacterDied` → `onDeath`. `ClanService.ActiveClanChanged(player, new, old)` → `syncClan(…, new, ids(getChannels(new)))`. `ClanService.ClanChannelsChanged(clanId)` → `getOnlineMembers(clanId, true)` 마다 `syncClan`. `Players.PlayerAdded/Removing` → 플레이어 상태 생성·정리(`remove`, 청취자 출력·송신 정리, 음성 캐시 `forget`, 텍스트 멤버 제거는 채널이 사라지거나 플레이어가 나가면 엔진이 정리하므로 장부만 맞춘다).
- **Change 처리(한 곳, `applyChanges`)**: 각 Change → `MembershipChanged:Fire` · 영향받는 플레이어 `Dirty` · `Joined/Left` 면 플레이어 텍스트 조정 예약(`ReconcileDirty`) · 키의 멤버가 달라졌으면 그 키의 모든 멤버 `Dirty`(인원 수 표시)와 그 키를 대상으로 송신 중인 사람의 Wire 조정 · `TransmitStopped` 면 `AudioRouter.stop(talkerId)` + `TransmitChanged:Fire` + 사유가 Notice 대상이면 `Notice` 기록(`Death→"Death"`, `Faction→"Faction"`, `Clan/ChannelGone→"ChannelGone"`, `MaxSeconds`, `Voice`; `Released/Retarget/Tune/Left` 는 Notice 없음).
- **텍스트 조정(`reconcile`, 플레이어별 한 번에 하나의 스레드 + 다시 돌릴 표시)**: 원하는 키 = `RadioLedger.keysOf`. 실제(`TextMember`)에 있고 원하는 것에 없는 키 → `TextChannels.remove(key, userId)`. 원하는데 없는 키 → `TextChannels.ensure(key)` 후 `add`(예외면 `AddUserMaxAttempts`·`AddUserRetryDelay` 로 재시도, `(nil,false)` = `TextNoChat` 카운터 후 재시도 안 함). 모두 실패해 포기하면 `record.TextRetryAt = now + GiveUpRetrySeconds` 를 남기고, 서비스 틱(④-2)이 그 시각이 지난 플레이어의 조정을 다시 예약한다(일시 장애로 장부 멤버가 TextChannel 에서 영구히 빠지지 않게. 조정이 시작될 때 지우고 다시 포기하면 다시 정한다). 스레드는 돌아와서 원하는 것이 바뀌었으면 처음부터 다시 한다(플레이어가 나갔으면 끝). **`SendAsync`·자체 필터·번역을 쓰지 않는다.**
- **송신(`setTransmit`) — 판정부터 객체 만들기까지 한 동기 구간(yield 없음)**: ① 인자 `boolean` 아니면 `(false, "Invalid")` ② `false` 면 `endTransmit(…, "Released")` → Change 처리 → `(true, "Ok")` ③ `RadioRules.checkTransmit`(입력: `FactionService.getFaction`·`SpawnService.getPhase`·`Config.Radio.Voice.Enabled ∧ not Debug.Radio.DisableVoice`·`RadioVoice.status`(`Debug.Radio.ForceVoiceEnabled` 면 `Yes`)·`AudioRouter.findMic(player) ~= nil`·`targetKeyOf`·`isTransmitting`·`#transmitters`·`MaxConcurrentTransmitters`) ④ ≠ Ok → `TransmitRejected[코드] += 1`·`Notice` 기록(코드 그대로)·`Dirty`·`(false, 코드)` ⑤ `beginTransmit` → `RadioVoice.plan`(`MemberIds = membersOf(key)`, `Hearable` = 음성 `Yes` ∧ 출력 있음) → `AudioRouter.start(talker, plan.Listeners)` → `ListenersDropped += Dropped` → `TransmitChanged:Fire(player, true, key, "Pressed")` → `(true, "Ok")`. 객체 생성이 실패하면 장부를 되돌리고 `Failed`.
- **Heartbeat 누적기(`TickInterval`)**: ① `RadioVoice.isExpired` 인 송신 끊기(`"MaxSeconds"`) ② 음성 자격이 `Yes` 가 아니게 된/마이크가 사라진 송신자 끊기(`"Voice"`) ③ `needsCheck` 인 플레이어에게 자격 조회 시작(틱당 `MaxEligibilityChecksPerTick`, `task.spawn` + `pcall(VoiceChatService:IsVoiceEnabledForUserIdAsync, userId)` → `record`; 결과가 바뀌면 `Dirty`, `Yes` 가 되면 `AudioRouter.ensureOutput(player)`, `No` 가 되면 `removeOutput`) ④ 멤버 0 인 텍스트 채널을 `DestroyEmptyDelay` 뒤에 `TextChannels.destroy`(그사이 멤버가 생기면 취소) ⑤ 송신 중인 사람마다 청취자 집합을 `RadioVoice.diff` 로 맞춤(자격 변화·출력 생성 지연 반영) ⑥ `StateSyncInterval` 이상 지난 `Dirty` 플레이어에게 `Net.fireClient(Radio.State, player, getSnapshot(player))`(`Seq` 는 플레이어별 전송마다 +1, `Notice` 는 한 번 보낸 뒤 지운다).
- **`getSnapshot`**: `RadioUiState.Snapshot`(스텁 머리말) — `Mode` = `RadioAccess.Info[진영].Mode`(`None` 이거나 진영 미선택이면 `nil`) · `Frequency/FrequencyCount` · `ClanSupported = Config.Clan.RadioFactions[진영] == true` · `HasClan = ClanService.getActiveClanId ~= nil` · `ClanChannels = ClanService.getChannels(활성 클랜).{Id,Name}` · `ClanChannelId/ClanCount` · `Target` · `TargetChannelName`(= `TextChannels.nameOf(대상 키)`, 대상 없으면 nil) · `Voice = RadioVoice.status`(`Names.RadioVoice`) · `Transmitting` · `Notice`. 다른 사람의 UserId·이름은 넣지 않는다.
### 3.7 `server/Radio/TextChannels` · `AudioRouter` (서비스 아님 — `Services` 폴더 밖)
- `TextChannels.new({ TextChatService, Config, Log })`: `ensure(key): TextChannel`(없으면 `Instance.new("TextChannel")`, `Name = nameOf(key)`, `AddPlayersOnJoin = false`, 모든 속성 설정 뒤 `Parent = TextChatService` 마지막) · `add(key, player): "Added"|"Existing"|"NoChat"|"Error"`(yield, `AddUserAsync`) · `remove(key, userId)`(채널의 `TextSource` 중 `UserId` 가 같은 것을 `Destroy`) · `has(key, userId)` · `destroy(key)` · `nameOf(key): string?`(= `Text` 접두어 + 번호 / 클랜 ID_채널 ID, 채널 객체 이름과 같다) · `count()`. **채널 이름이 `TargetChannelName` 이고 클라이언트가 이 이름으로 `TextChatService` 아래에서 찾는다.**
- `AudioRouter.new({ Workspace, Players, Config, Log })`: `findMic(player): AudioDeviceInput?`(`player:FindFirstChildWhichIsA("AudioDeviceInput")`) · `ensureOutput(player)`/`removeOutput(userId)`/`hasOutput(userId)`(`RadioAudio` 폴더 아래 `AudioDeviceOutput`, `Name = outputName`, `Player = player`, 폴더는 처음 필요할 때 `Workspace` 에 만든다) · `start(talker, listenerIds)`(`AudioEqualizer`(`RadioVoice.equalizer` 값, `Name = equalizerName`)·입력 Wire(`SourceInstance = 마이크`, `TargetInstance = 이퀄라이저`)·청취자별 Wire(`SourceInstance = 이퀄라이저`, `TargetInstance = 그 사람의 AudioDeviceOutput`) 생성, 모두 속성 설정 뒤 `Parent`) · `reconcile(talkerId, desiredListenerIds)`(`RadioVoice.diff`) · `stop(talkerId)`(이퀄라이저·Wire 전부 `Destroy`, 두 번 불러도 안전) · `counts()`. 청취자 출력이 없으면 그 청취자는 건너뛴다. `Wire.SourceName/TargetName` 은 기본값(`Output`/`Input`)을 쓴다. **부모 위치는 이 모듈 한 곳**(`Workspace.RadioAudio`)이라 Studio 에서 안 들리면 `Player` 아래로 한 줄 바꾼다(위험 ①).
### 3.8 클라이언트 — `RadioController`(81)·`Ui/RadioButtonView`·`Ui/RadioPanelView`
- `RadioController`: `Init` 에서 View 생성(PlayerGui 있으면)·Attribute(`Faction`·`SpawnPhase`) 감시·입력(`UserInputService.InputBegan/Ended`, `gameProcessed` 면 무시: `PanelKey` 토글, `TalkKey` 누르는 동안 송신) 연결(대기·서버 통신 금지). `Start` 에서 `Radio.State` 구독(별도 스레드, `Net.onClientEvent` 는 서버 리모트를 기다림) → `Radio.GetState`(nil·오류면 `SnapshotRetrySeconds` 뒤 재시도) → `RadioUiState.parseSnapshot/acceptSnapshot` 로 채택. 화면 갱신은 `task.defer` 로 합친다. 외부 공개 함수 없음.
- **버튼**: `RadioUiState.buttonRect`(avoid = `MapLoadingState.otherHudRects`(`FactionPanel` 제외) + 차고 열기 버튼 `VehicleUiState.openButtonRect` + 건설 열기 버튼 `BuildUiState.openButtonRect` + 터치면 `CombatUiState.touchLayout(Ui.Combat, screen, 그 avoid)` 의 3개 + 건설 모드 막대 `modeBarRects`는 건설 중에만 존재해 제외, reserves = `CombatUiState.reservedRects` 의 `Jump`·`Thumbstick`)로 화면 크기·진영 변경 때마다 다시 구한다. 눌림은 제스처(`gesturePress` → 틱(Heartbeat 누적기, `TouchHoldSeconds` 간격 아님 — 0.05초 이하 간격 아무 값)마다 `gestureTick` → `TalkStart` 에서 `Net.fireServer(Radio.Transmit, true)`, 뗌 → `TalkStop` 이면 `fireServer(…, false)`, `TogglePanel` 이면 패널). 패널이 열리거나 단계가 `Alive` 가 아니게 되면 `gestureCancel`(+ 송신 중이었으면 `false` 전송). PC `TalkKey` 는 제스처 없이 직접 `true/false`. 창 포커스를 잃으면(`UserInputService.WindowFocusReleased`: Alt-Tab·모바일 앱 백그라운드) 엔진이 뗌 `InputEnded` 를 안 줄 수 있으므로 `gestureCancel`·`keyHeld = false`·`RadioButtonView:CancelPress()`(View 가 기억하는 눌린 입력 잊기) 후 송신 중이었다면 `false` 를 보낸다(서버의 `MaxTransmitSeconds` 상한에만 기대지 않는다).
- **패널**: 튜닝(번호 칸은 `RadioFrequency.parse` 결과를 `ParsedInput` 으로 `compute` 에 넘김, `+`/`-` 는 `RadioFrequency.step(cfg.Frequency, snapshot.Frequency, ±1)` 결과를 `Net.invokeServer(Radio.Tune, 번호)`, '끊기' = `invokeServer(Radio.Tune)` 인자 nil)·클랜 채널 줄('참가' = `invokeServer(Radio.JoinClanChannel, id)`, '나가기' = 인자 nil)·송신 대상 줄(`Radio.SetTarget`)·채팅 대상 줄(클라이언트만: `ChatMode`). 요청은 `pcall`, 첫 값이 nil(호출 제한)이거나 오류면 `Throttled`, 결과는 `Result` 로 문구, 곧바로 서버가 `Radio.State` 를 푸시한다. 입력 글자는 버튼을 눌렀을 때만 서버로 간다.
- **채팅 대상**: 스냅샷·`ChatMode` 가 바뀔 때 `RadioUiState.chatChannelName` 결과(문자열이면 `TextChatService:FindFirstChild(이름)`, 없으면 `ChildAdded` 로 기다림, nil 이면 `TextChatService.TextChannels` 가 아니라 **`RBXGeneral`**) 를 `TextChatService.ChatInputBarConfiguration.TargetTextChannel` 에 `pcall` 로 지정한다. `Config.Client.ChatTargetDefault` 가 처음 `ChatMode`.
- **알림**: 패널이 닫혀 있을 때 새 `Notice`(`Id` 가 처음 보는 것)는 `RadioUiState.noticeText` → `StarterGui:SetCore("SendNotification", { Title = Strings.Radio.NoticeTitle, Text, Duration = NoticeSeconds })`(`pcall`·코어 스크립트가 준비되기 전이면 몇 번 재시도). 열려 있으면 패널 메시지 줄. 자체 HUD 자리를 쓰지 않는다.
- **View**: `RadioButtonView.new(opts)`(`ScreenGui "RadioButton"` `ResetOnSpawn = false`·`DisplayOrder = Ui.Radio.ButtonDisplayOrder`·`UIScale`는 `ClanView` 선례) `:Render(vm, rect)`·`:Destroy()`·눌림/뗌 시그널 / `RadioPanelView.new(opts)` `:Render(panelModel)`·`:SetOpen`·`:SetInput`·시그널(`TuneDown/TuneUp/TuneSet(text)/TuneLeave/JoinRequested(id)/LeaveClanRequested/TargetSelected(t)/ChatModeSelected(m)/CloseRequested/InputChanged`)·`ScreenGui "RadioPanel"` `DisplayOrder = Ui.Radio.DisplayOrder`·막(바깥 누르면 닫힘)·화면보다 크면 스크롤. 수치·문구는 전부 Config, 모든 `ScreenGui.ResetOnSpawn = false`.

## 4. Config 섹션과 키 (값은 이미 스캐폴딩에 있음 — 전부 임시값)
| 섹션 | 키(요지) | 패키지 |
|---|---|---|
| `Radio`(새) | `Frequency{Min Max Step Military CivilianStart Wrap MaxDigits}` `Text{FrequencyNamePrefix ClanNamePrefix DestroyEmptyDelay AddUserMaxAttempts AddUserRetryDelay GiveUpRetrySeconds}` `Death{KeepFrequency KeepClanChannel}` `Voice{Enabled Equalizer{LowGain MidGain HighGain MidRangeMin MidRangeMax} MaxListeners MaxConcurrentTransmitters MaxTransmitSeconds EligibilityCacheSeconds EligibilityRetrySeconds MaxEligibilityChecksPerTick}` `Service{TickInterval StateSyncInterval MaxIdLength}` `Client{PanelKey TalkKey TouchHoldSeconds SnapshotRetrySeconds ResultClearSeconds NoticeSeconds ChatTargetDefault WaitForChildTimeout}` | logic·server·client(읽음) |
| `Ui.Radio` | `DisplayOrder ButtonDisplayOrder TouchButtonSize PcButtonSize ButtonMargin ScanStep PreferredAnchorTouch/Pc` + 패널 크기·색·글자 | client(자기 구역 값만 조정) |
| `Strings.Radio` | 버튼·패널·음성 상태·힌트·`Notices`·`Results`(코드 → 문구)·`OkTuned` 등 | logic·client |
| `Net.RateLimitOverrides` | `Radio.GetState 1/3`·`Radio.Tune 2/6`·`Radio.JoinClanChannel 2/4`·`Radio.SetTarget 2/4`·`Radio.Transmit 6/10`(눌림만, 뗌은 제외)(`Radio.State` 는 서버→클라이언트라 없음) | server |
| `Debug.Radio` | `VerboseLog DisableVoice ForceVoiceEnabled`(라이브 기본 전부 false) | server |
관계(`radio_config.spec` 이 검사): 주파수 격자·군 번호·`MaxDigits` / 텍스트 접두어 `RBX` 금지·서로 다름 / 이퀄라이저 범위(-80~10 dB·200~20000 Hz) / `MaxListeners` ≥ 한 진영 상한 / 키가 기존 키와 안 겹침 / `Results` 키 = `RadioRules.Code`(Ok 제외) + `Throttled`·`Error` / `Voice`·`Targets` 키 = `Names.RadioVoice`·`RadioTarget` / 터치 크기 ≥ 44 / 선호점 0~1 / `Data/RadioAccess` 진영 키 = `Names.Faction`.

## 5. Names (추가됨)
`Remote`: `RadioGetState "Radio.GetState"`(RF) · `RadioState "Radio.State"`(RE, 본인에게만) · `RadioTune "Radio.Tune"`(RF) · `RadioJoinClan "Radio.JoinClanChannel"`(RF) · `RadioSetTarget "Radio.SetTarget"`(RF) · `RadioTransmit "Radio.Transmit"`(RE, C→S). `Folder.RadioAudio`(Workspace). `RadioTarget{Frequency, Clan}`·`RadioVoice{Yes, No, Unknown}`. **새 Attribute·Tag 없음**(무전 상태는 본인 전용 이벤트로만 복제한다 — 다른 사람의 주파수·클랜 채널을 알려 주지 않는다).

## 6. 리모트 프로토콜 (모두 `Net` 으로)
| 이름 | 종류·방향 | 인자 → 서버 검증 / 반환 |
|---|---|---|
| `Radio.GetState` | RF C→S | 인자 없음(있어도 무시) → `Snapshot?`. 괴수·진영 미선택·접속 아님이면 nil. 호출 제한 1/3 |
| `Radio.State` | RE S→본인 | `Snapshot`(`Seq` 플레이어별 단조). 변경이 있을 때만, `StateSyncInterval` 로 합침. 클라이언트는 `parseSnapshot`+`acceptSnapshot` 통과분만 채택 |
| `Radio.Tune` | RF C→S | `(frequency: number?)`(nil = 끊기) → `(ok, code)`. 서버: `Validate` 모양 → `checkTune`(`Fixed` 군인·`Reserved` 군 번호·`WrongFaction` 괴수) → `tune`. 2/6 |
| `Radio.JoinClanChannel` | RF C→S | `(channelId: string?)`(길이 ≤ `Service.MaxIdLength`, `ClanName.isChannelId`, nil = 나가기) → `(ok, code)`. 서버: `checkJoinClan`(채널 목록은 `ClanService.getChannels(getActiveClanId(player))` — 클라이언트가 보낸 클랜 ID 는 없다) → `joinClan`. 2/4 |
| `Radio.SetTarget` | RF C→S | `(target: string)` → `(ok, code)`. 서버: `checkTarget` → `setTarget`(송신 중이면 끊기고 새 대상으로 다시 눌러야 함). 2/4 |
| `Radio.Transmit` | RE C→S | `(active: boolean)`. 서버: 모양이 `boolean` 아니면 버림 → `setTransmit`. 응답 없음(결과 = `Radio.State` 의 `Transmitting`·`Notice`). 눌림(true)만 6/10 제한, 뗌(false)은 `Net.onServerEvent` 의 `limitExempt` 로 제한 제외(연타 중 마지막 뗌이 버려져 송신이 최대 `MaxTransmitSeconds` 남는 것을 막는다) |
**서버가 정하는 것**: 멤버십·대상·송신 상태·청취자·음성 자격·채널 이름·Wire. 클라이언트가 보내는 의도는 번호·채널 ID·대상 종류·키 눌림뿐이다.

## 7. 수명주기·Priority
서버 `RadioService` **90**(`FactionService` 20·`SpawnService` 30·`ClanService` 48 접근, 없으면 그 기능만 건너뜀). 클라이언트 `RadioController` **81**(`CamoController` 80 뒤). `Init`: 시그널은 모듈 로드 시점, 리모트 핸들러(`Net.onServerInvoke`×4·`Net.onServerEvent(Radio.Transmit)`)·`Net.event(Radio.State)` 미리 생성·시그널 연결·Heartbeat 누적기 하나·플레이어 상태 생성, **대기 금지**(`profile_write_window` 가 잡는다). `Start`(대기 가능): 이미 접속한 플레이어의 장부 채우기(`getFaction`)·`TextChannels`·`AudioRouter` 생성. `Init` 을 다시 불러도 연결이 겹치지 않는다(Janitor). 클라이언트 `Init` 은 대기·서버 통신 금지(`Start` 가 기다린다).

## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 12(모바일) | `Ui.Radio`(버튼 `TouchButtonSize` 56x56 한 개 — 길게 누르면 송신)·패널 배치 최종 점검. 서 있을 때 HUD 겹침 0 을 유지, 탑승 중 HUD(`VehicleHud·VehicleWeaponHud·AircraftHud·ShipHud`) 와의 겹침 정리와 필요하면 버튼 분리(패널 열기/송신) |
| 13(성능) | `RadioService.getCounters()`(`Outputs·Equalizers·Wires` ≤ `MaxConcurrentTransmitters × (MaxListeners + 2) + 청취자 수`, `TextChannels`, `Reconciles`, `VoiceChecks`), Heartbeat 누적기 서비스당 1개, `AddUserAsync` 호출 수 |
| 모든 단계 | 무전 상태는 `RadioService` 공개 함수·`MembershipChanged/TransmitChanged` 로만 조회·구독(장부·`TextChannel` 을 직접 건드리지 않는다). 새 서비스가 인간에게 안내 문구를 줄 때 무전 알림 채널을 재사용하지 않는다 |

## 9. 테스트 계획 (사양 문장 → 스펙/테스트 이름)
스펙 위치 `tests/unit/radio/`. 시간·난수·저장소·음성 조회는 주입. 순수 모듈은 `Mutate` 변이 시험(`farm_logic_mutation` 패턴). 연결부는 `RadioWorld`(§9.1) + `ServiceWorld({ radio = true, … })`·`ClientWorld({ radio = true })`.
### 9.1 시험 지원 (radio-logic 이 가장 먼저 완성 — radio-server·radio-client 는 이 API 를 가정하고 병렬로 시작)
**`RadioWorld`**: 가짜 `TextChatService`(`TextChannel` 객체: `Name`·`AddPlayersOnJoin`·`AddUserAsync(userId)` → 새 멤버 `(TextSource, true)`·이미 멤버 `(TextSource, false)`·채팅 꺼짐 `(nil, false)`·`TextSource{UserId}` 자식·`Destroy` 가 멤버 제거, `ChatInputBarConfiguration.TargetTextChannel`, `TextChannels` 열거) · 가짜 `VoiceChatService`(`IsVoiceEnabledForUserIdAsync(userId)` — 사용자별 `true/false/오류`·지연 주입) · 오디오 객체(`AudioDeviceInput`(Player 의 자식, `world.voice.addMic(player)`)·`AudioDeviceOutput{Player}`·`AudioEqualizer{LowGain…}`·`Wire{SourceInstance,TargetInstance}`) · 도우미 `world.text.channels()`/`membersOf(name)`/`failAddFor(userId, "nochat"|"error", count)`, `world.voice.setEnabled(userId, true|false|"error")`, `world.audio.wires()`/`audibleTo(listenerId)`(마이크 → 이퀄라이저 → 출력 Wire 그래프를 따라 들리는 송신자 UserId 목록)/`objects()`, `world.radioCall(player, remoteName, ...)`·`world.radioState(player)`·`world.firedTo`(`Radio.State` 기록). 클랜 연동은 기존 `ServiceWorld` 의 클랜 서비스(진짜 `ClanService` + 가짜 저장소)를 쓴다. 가짜 `Instance` 가 `AudioEqualizer`·`Wire` 클래스를 받는지(`roblox.yml` 클래스 목록 기준) 먼저 확인.
### 9.2 사양 문장 → 스펙
| 사양·결정 문장 | 스펙 · 테스트 이름(요지) |
|---|---|
| "군대는 공용 군 주파수에 자동 참가한다" | `radioledger.spec`: `setFaction` Military → `Joined(F150)`·`FrequencyFixed` / `radioservice_membership_sim`: 군대 선택 → 군 주파수 `TextChannel` 에 `TextSource` 생성·군인의 `tune` 은 `Fixed` |
| "민간인은 … 주파수 번호를 맞춰야 대화할 수 있다" | `radiorules.spec`: `checkTune` 순서·경계(`Invalid → WrongFaction → Fixed → Reserved`) / `radiofrequency.spec`: `isValid`·`step`(처음 `CivilianStart`·군 번호 건너뜀·`Wrap`)·`parse` / `radioservice_membership_sim`: 처음엔 채널 없음·번호 맞추면 `TextChannel` 생성·같은 번호끼리만 멤버·군 번호 `Reserved`·끊기 |
| "TextChannel 을 만든다(필터링·자동 번역 그대로)" | `radioservice_text_sim`: 채널 이름 규칙·`AddPlayersOnJoin = false`·`TextChatService` 아래·`SendAsync`/필터 호출 없음·멤버 0 이 `DestroyEmptyDelay` 뒤 삭제(그사이 재참가면 유지)·채팅 꺼진 사용자 `(nil,false)` 는 오류 아님·예외 재시도·낡은 사건에도 장부와 일치(조정) |
| "클랜 하위 채널은 클랜 섹션 규칙을 따른다" | `radiorules.spec`: `checkJoinClan` / `radioledger.spec`: `joinClan`·`syncClan` / `radioservice_clan_sim`: 활성 클랜 구성원만·괴수/클랜 없음 거절·채널 삭제(`ClanChannelsChanged`)·클랜 탈퇴/교체(`ActiveClanChanged`) 시 정리·다른 클랜원 못 들어옴 |
| "송신 키를 누르는 동안만 같은 주파수 전원에게 거리 무관하게(이퀄라이저)" | `radiovoice.spec`: `plan`·`diff`·`equalizer`·`isExpired` / `radioservice_voice_sim`: 눌림 → 이퀄라이저 + 입력 Wire + 청취자별 Wire(`audibleTo` 가 같은 채널의 자격 있는 사람만, 본인 제외)·뗌 → 전부 `Destroy`·청취자 합류/이탈 반영·상한 `MaxListeners`·`Congested`·`MaxTransmitSeconds` |
| "음성 자격이 없는 유저는 텍스트 무전만 쓴다" | `radiovoice.spec`: 캐시(TTL·유예(stale)·실패 재시도·값 없이 조회 중 `Unknown`) / `radioservice_voice_sim`: 자격 없음·확인 중·조회 예외 → `NoVoice`(텍스트 멤버십은 정상)·마이크 없음 `NoMic`·`Debug.Radio.ForceVoiceEnabled` |
| 사망·진영 전환·이탈(D-296) | `radioledger.spec`: `onDeath`·`setFaction`·`remove` / `radioservice_lifecycle_sim`: 사망 → 송신만 끊김(`Notice Death`)·민간인 주파수 유지·재스폰 후에도 멤버·전환 → 전부 정리·이탈 → 객체 정리 |
| "서버 권한" | `radioservice_remote_sim`: 모양 검증(`boolean`·number/nil·string)·호출 제한·클라이언트가 보낸 대상 키/사람 없음·남의 상태 조회 불가·괴수 `WrongFaction`·`profile_write_window` 통과 |
| 클라이언트 PC·모바일 | `radiouistate.spec`: 파싱 방어·`buttonState`·`compute`·제스처·`buttonRect` / `client_radio_button_sim`: 짧게 = 패널·길게 = 송신 시작/뗌 정지·취소·포커스 상실 때 키·버튼 송신 취소(`world.loseFocus()`) / `client_radio_panel_sim`: 튜닝·클랜 채널·대상·채팅 대상 요청·낡은 `Seq` 무시 / `client_radio_chat_sim`: `TargetTextChannel` 전환·채널이 늦게 나타남 / `client_radio_layout_sim`: PC 1280x720·터치 360x640·667x375·844x390 에서 버튼이 서 있을 때의 모든 HUD 와 겹침 0·`ResetOnSpawn = false` |
| 정합 | `radio_config.spec`(통과 중) + `radio_flow_sim`(서버·클라이언트 통합: 군인·민간인·클랜원 시나리오) |
| 변이 시험 | `radio_logic_mutation`(검사 순서·`Fixed`/`Reserved`·송신 자동 끊김·청취자 상한·자격 캐시 만료·누름 길이 경계)·`radio_server_mutation`(조정 누락·장부 불일치·`Destroy` 누락·객체 누수·사망 시 송신 유지)·`radio_client_mutation` |
기존 시험은 모두 그대로 통과해야 한다.

## 10. 결정·위험·미결
### 결정 (`docs/DECISIONS.md` D-292~D-301 에 기록됨 — 사양에 없어 정한 것은 사용자가 바꿀 수 있음)
범위·무전기는 아이템 아님·D-009 확정 유지(D-292) · 주파수 번호 체계(D-293) · 참가 규칙(D-294) · 텍스트 채널 수명·조정(D-295) · 사망·전환(D-296) · 클랜 하위 채널(D-297) · 음성(D-298) · 송신·채팅 대상(D-299) · UI(D-300) · 설계 기록(D-301).
### 위험
① **음성 연결의 실제 동작은 Studio·단독 시험으로 확인할 수 없다**(게시 후 계정 2개): `Workspace.RadioAudio` 아래 `AudioDeviceOutput`/`Wire` 가 청취자에게 들리는지, `AudioDeviceInput` 이 `Player` 아래에서 `FindFirstChildWhichIsA` 로 잡히는 시점(자격 확인 후 늦게 생길 수 있음 → `NoMic` 안내), 기본 근거리 배선과 중복해 들리는지, 이퀄라이저 값의 무전 느낌 ② 채팅창이 사용자 정의 `TextChannel` 이름을 접두어로 보이는지·이름이 길면(클랜 채널 `RadioClan_Clan_<GUID>_Ch1`) 어색한지 — 표시 이름 개선은 12단계 이후(`OnIncomingMessage`) ③ `TextChannel:AddUserAsync` 의 yield·`ShouldDeliverCallback` 미사용(멤버십이 곧 청취권) ④ 100명 서버에서 동시 송신 ≤ `MaxConcurrentTransmitters`, 청취자 ≤ `MaxListeners` 로 Wire 수를 묶었지만 실측은 13단계 ⑤ 주파수는 같은 서버 안에서만 통한다(서버 간 무전 없음) ⑥ 터치 버튼 1개(길게 = 송신)는 송신 시작이 `TouchHoldSeconds` 만큼 늦고 짧은 탭을 길게 누른 것으로 오해할 수 있다 — 12단계에서 분리 검토 ⑦ 탑승 중 HUD 와의 터치 겹침은 시험하지 않는다(서 있을 때만) ⑧ 새 API(`AddUserAsync`·`IsVoiceEnabledForUserIdAsync`·`SetCore`·`AudioEqualizer` 속성·`Wire`·`ChatInputBarConfiguration.TargetTextChannel`)는 설계자가 문서·`roblox.yml` 로 확인했다 — `RemoveUserAsync` 는 문서에 없어 쓰지 않는다 ⑨ `UseAudioApi` 는 프로젝트 파일 속성이라 Rojo 가 Studio 에 반영하는지(토큰 값) 사용자가 한 번 확인.
### 미결(이번 단계에서 결정하지 않음)
`/` 채팅 명령·말하는 사람 표시·참가자 명단·무전 소리 효과(교신음)·서버 간 무전·음성 설정 저장.

## 11. 작업 패키지와 파일 소유권 (겹침 없음)
`Names.luau`·`tools/check/apinames_allow.txt` 는 공용(구현자가 `Edit` 로 자기 항목/이름만 추가, 이유 주석 필수). 통합 단계(오케스트레이터)가 `lune run scripts/check fix` 전체를 돌린다.
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **radio-logic**(가장 먼저, 시험 지원을 우선 끝낸다) | 이 문서 §3.1~3.5·§9, 스텁 5개 머리말(정본), `Config/{Radio,Strings(Radio),Ui(Radio)}`, `Data/RadioAccess`, `Logic/{BuildUiState,ClanUiState,BuildLedger,CombatUiState(touchLayout 탐색),BaseUiState}`(선례), `tests/support/{ServiceWorld,ClientWorld,BuildWorld,Mutate}`·`tests/unit/build/{buildledger,builduistate,build_logic_mutation,buildworld,serviceworld_build,clientworld_build}.spec`(패턴) | `src/shared/Logic/{RadioFrequency,RadioRules,RadioLedger,RadioVoice,RadioUiState}.luau`, `tests/support/RadioWorld.luau`(새), `tests/support/{ServiceWorld,ClientWorld}.luau`(`opts.radio` 최소 확장만), `tests/unit/radio/{radiofrequency,radiorules,radioledger,radiovoice,radiouistate,radioworld,serviceworld_radio,clientworld_radio,radio_logic_mutation}.spec.luau` |
| **radio-server**(radio-logic 의 Logic 과 `RadioWorld` 뒤) | 이 문서 §3.6·3.7·§6·§7·§9, `Services/{FactionService,SpawnService,ClanService,BuildService(구조·Janitor·카운터·누적기 선례),FarmService}`, `Logic/Radio*`(**실제 구현**), `Config/{Radio,Debug,Net}`, `tests/support/*`, D-292~D-299 | `src/server/Services/RadioService.luau`(새), `src/server/Radio/{TextChannels,AudioRouter}.luau`(새), `tests/unit/radio/{radioservice_membership_sim,radioservice_text_sim,radioservice_clan_sim,radioservice_voice_sim,radioservice_lifecycle_sim,radioservice_remote_sim,radio_server_mutation}.spec.luau` |
| **radio-client**(radio-logic 뒤, radio-server 와 병렬) | 이 문서 §3.5·3.8·§6·§9, `Controllers/{ClanController,BuildController(버튼·입력·avoid 선례),FarmController}`·`Ui/{ClanView,BuildMenuView,BuildToastView}`(선례), `Logic/{RadioUiState,RadioFrequency,CombatUiState,MapLoadingState,VehicleUiState,BuildUiState}`, `Config/{Radio,Ui,Strings,Platform}`, `tests/support/ClientWorld`·`RadioWorld`, `tests/unit/build/client_*_sim.spec`(패턴), D-299·D-300 | `src/client/Controllers/RadioController.luau`(새), `src/client/Ui/{RadioButtonView,RadioPanelView}.luau`(새), `tests/unit/radio/{client_radio_button_sim,client_radio_panel_sim,client_radio_chat_sim,client_radio_layout_sim,radio_flow_sim,radio_client_mutation}.spec.luau` |

## 12. 결과 (마무리 단계)
- **검증**: `lune run scripts/check fix` 전체 통과(stylua·selene·tests·requires·apinames·build, 약 130초). 스텁(`error("미구현")`) 잔존 없음, 리뷰 보류 항목 없음.
- **테스트 수**: 테스트 10983개·스펙 430개(10b 이후 +596개·+23 스펙; 무전 스펙만 `lune run tests/run radio` 로 돌리면 596개·23 스펙).
- **공개 API 요약(구현된 그대로)**
  - 서버 `RadioService`(Priority 90): 시그널 `MembershipChanged(player, key, joined)`·`TransmitChanged(player, transmitting, targetKey, reason)`, 함수 `tune`·`joinClanChannel`·`setTarget`·`setTransmit`(리모트와 같은 경로)·`getFrequency`·`getClanChannel`·`getTarget`·`isTransmitting`·`getMembers`·`getSnapshot`·`getCounters`. 리모트 `Radio.GetState`·`Radio.State`·`Radio.Tune`·`Radio.JoinClanChannel`·`Radio.SetTarget`·`Radio.Transmit`(모두 `Net` 경유, 서버가 멤버십·대상·송신·청취자·음성 자격·채널 이름·Wire 를 확정).
  - 서버 보조 `src/server/Radio/TextChannels`(주파수·클랜 채널마다 `TextChannel` 생성·`AddUserAsync`·`TextSource:Destroy()` 로 멤버 관리, 빈 채널 지연 삭제)·`AudioRouter`(`RadioAudio` 폴더의 `AudioDeviceOutput`·`AudioEqualizer`·`Wire`). 순수 로직 `Logic/{RadioFrequency,RadioRules,RadioLedger,RadioVoice,RadioUiState}`, 데이터 `Data/RadioAccess`, 설정 `Config/Radio`(전부 임시값).
  - 클라이언트 `RadioController`(Priority 81)·`Ui/RadioButtonView`(버튼 한 개: 짧게 = 패널, 길게 = 송신)·`Ui/RadioPanelView`(가운데 모달: 번호 칸·+/-·끊기·클랜 채널·송신 대상·채팅 대상 토글). PC 키 `H`(패널)·`Z`(누르는 동안 송신). 채팅 입력창 대상은 `ChatInputBarConfiguration.TargetTextChannel` 을 클라이언트가 바꾼다(기본은 일반 채팅).
  - 시험 지원: `tests/support/RadioWorld`(가짜 `TextChatService`·`VoiceChatService`·오디오 객체)·`ServiceWorld`/`ClientWorld` 의 무전 연결. 변이 시험 3종(`radio_logic_mutation`·`radio_server_mutation`·`radio_client_mutation`)과 서버·클라이언트 통합 `radio_flow_sim`.
- **알려진 한계**
  1. **음성 무전의 실제 동작은 Studio 에서 확인되지 않는다**(`Workspace.RadioAudio` 의 `Wire`·`AudioDeviceOutput` 이 청취자에게 실제로 들리는지, 이퀄라이저 느낌, `UseAudioApi` 반영). 게시 후 계정 2개로만 확인(PROGRESS 사용자 확인 목록).
  2. 근거리 음성은 엔진 기본 배선 그대로라 송신자 가까이 있는 청취자는 근거리와 무전이 겹쳐 들린다(D-298).
  3. 텍스트·음성 연결부는 전부 가짜 Roblox 환경(`RadioWorld`)에서만 시험했다. 실제 `TextChatService` 의 `AddUserAsync` 동작·`TextSource:Destroy()` 의 멤버 제거·채팅 입력창 대상 전환 표시는 Studio 에서만 확인된다.
  4. 서 있을 때 HUD 와의 겹침은 0 이지만 차량·항공기·함선 탑승 중 HUD(운전 HUD·항공 HUD·함선 HUD·6b 무기 HUD)와는 터치 화면에서 겹칠 수 있다(허용 목록을 늘리지 않았다 — D-300). 12단계가 정리한다.
  5. 무전 설정(주파수·클랜 채널 선택)은 영속 저장하지 않는다. `/` 채팅 명령·말하는 사람 표시·참가자 명단·교신음·서버 간 무전은 없다(§10 미결).
- **다음 단계(12·13)에 주는 인수인계**: 12단계는 `Ui.Radio`(버튼 `TouchButtonSize` 56x56 한 개·패널)의 터치 배치를 최종 점검하고 탑승 중 HUD 와의 겹침을 정리한다. 13단계는 `RadioService.getCounters()`(`Outputs·Equalizers·Wires`·`TextChannels`·`Reconciles`·`VoiceChecks`)와 Heartbeat 누적기를 성능 점검에 쓴다. 건설·개조·클랜 데이터는 건드리지 않았다(D-009 확정 유지).
