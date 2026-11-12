--!strict
-- [Roblox · 클라이언트] 무전 컨트롤러 (Priority 81, CamoController 80 뒤). 계약: docs/stages/stage-11.md §3.8·§6·§7, 결정 D-299·D-300.
-- 사양: "음성: ... 무전 송신 키를 누르는 동안만 같은 주파수 전원에게 ...", "PC 와 모바일 모두 지원(무전 송신 버튼 포함)", "서버 권한".
-- 하는 일: (1) 서버가 본인에게만 보내는 무전 스냅샷(Radio.State)과 조회(Radio.GetState)를 받아 Seq 가 더 큰 것만 채택한다(RadioUiState.parseSnapshot·acceptSnapshot).
--          (2) 무전 버튼 하나(짧게 누르면 패널, 길게 누르면 송신)와 PC 키(PanelKey 토글, TalkKey 누르는 동안 송신)를 처리한다. 송신 의도는 Net.fireServer(Radio.Transmit, 불리언)뿐이다.
--          (3) 패널(RadioPanelView)의 요청(튜닝·클랜 채널·송신 대상)을 서버에 pcall 로 보내고 결과 코드를 문구로 보인다. 채팅 대상은 클라이언트만 정한다(ChatMode).
--          (4) 채팅 입력창 대상(TextChatService.ChatInputBarConfiguration.TargetTextChannel)을 일반 채팅(RBXGeneral) 또는 서버가 만든 무전 채널로 바꾼다.
--          (5) 패널이 닫혀 있을 때 서버 안내(송신 끊김·거절)를 StarterGui:SetCore("SendNotification") 로 띄운다(자체 HUD 자리를 쓰지 않는다).
--          창 포커스를 잃으면(UserInputService.WindowFocusReleased: Alt-Tab·모바일 앱 백그라운드) 눌린 키·버튼을 취소하고 송신을 끝낸다(엔진이 뗌 InputEnded 를 안 줄 수 있다).
-- 하지 않는 일: 튜닝·참가·송신·음성 판정(서버 RadioService 가 전부 다시 검증한다 — 비활성 버튼은 표시·편의일 뿐), 표시·배치 규칙(Logic/RadioUiState), 화면 구성(Ui/RadioButtonView·RadioPanelView).
--          클라이언트가 서버에 보내는 값은 번호·채널 ID·대상 종류 문자열·키 눌림 불리언뿐이다(UserId·이름·클랜 ID 는 보내지 않는다). 번호 입력 글자는 '맞추기'를 눌렀을 때만 서버로 간다.
-- 외부에 공개하는 함수는 없다(시험용 getState 만 있다).
--
-- 수명주기: Init 에서 View·입력·Attribute 구독·정리를 연결한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 View 를 만든다.
--          Start 에서 Radio.State 를 먼저 구독하고(별도 스레드: Net.onClientEvent 는 서버가 리모트를 만들 때까지 기다린다) Radio.GetState 로 조회한다(nil·오류면 SnapshotRetrySeconds 뒤 재시도).
-- 갱신: 이벤트가 있을 때만(task.defer 로 같은 프레임의 변경을 한 번에). Heartbeat 연결은 버튼을 누르고 있는(아직 길게 누름으로 판정되기 전) 동안만 하나다.
-- 시계: 누름 길이·결과 메시지 나이는 workspace:GetServerTimeNow() 로 잰다(다른 컨트롤러와 같은 결정).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local BuildUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BuildUiState"))
local CombatUiState = require(Shared:WaitForChild("Logic"):WaitForChild("CombatUiState"))
local HudLayout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local SpawnChoiceUiState = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnChoiceUiState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local RadioFrequency = require(Shared:WaitForChild("Logic"):WaitForChild("RadioFrequency"))
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local RadioAccess = require(Shared:WaitForChild("Data"):WaitForChild("RadioAccess"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local RadioButtonView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("RadioButtonView"))
local RadioPanelView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("RadioPanelView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Rect = RadioUiState.Rect
type Snapshot = RadioUiState.Snapshot
type Result = { Code: string, Ok: boolean, At: number, OkKey: string? }

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	config: any, -- 집계 Config
	hudCtx: any?, -- HudLayout 문맥(처음 버튼 자리를 구할 때 만든다)
	cfg: any, -- Config.Radio
	ui: any, -- Config.Ui.Radio
	keys: { Panel: EnumItem, Talk: EnumItem },
	keyNames: { Panel: string, Talk: string },
	waitTimeout: number,
	retrySeconds: number, -- 스냅샷 조회 재시도 간격
	holdSeconds: number, -- 길게 누름 기준
	resultClearSeconds: number,
	noticeSeconds: number,
	noticeAttempts: number,
	noticeRetrySeconds: number,
	buttonView: RadioButtonView.View?,
	panelView: RadioPanelView.View?,
	snapshot: Snapshot?, -- 채택한 가장 새로운 서버 스냅샷
	lastSeq: number?,
	lastNoticeId: number?, -- 이미 보여 준 서버 안내 번호
	open: boolean, -- 패널이 열려 있다
	chatMode: string, -- "General" | "Radio" (클라이언트만 정한다)
	inputText: string, -- 번호 입력 칸의 현재 글자(서버로 보내지 않는다)
	result: Result?,
	resultToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	noticeMessage: string?, -- 패널이 열려 있을 때 보일 서버 안내 문구
	busy: boolean, -- 패널 요청이 서버 응답을 기다리는 중(중복 방지)
	gesture: RadioUiState.Gesture,
	keyHeld: boolean, -- PC 송신 키를 누르고 있다
	talkSent: boolean, -- 서버에 마지막으로 보낸 송신 의도
	tickConnection: RBXScriptConnection?, -- 버튼을 누르고 있는 동안만 연결하는 Heartbeat
	fetching: boolean, -- 스냅샷 조회 반복이 돌고 있다
	mobile: boolean,
	rectKey: string?, -- 마지막으로 버튼 자리를 구한 조건(화면 크기·터치)
	rect: Rect?,
	chatWatching: boolean, -- TextChatService 자식 감시 연결 완료
	chatFolderHooked: boolean,
	refreshQueued: boolean,
	cameraConnection: RBXScriptConnection?,
	destroyed: boolean,
}

local LOG_TAG = "Radio"

local CODE_OK = "Ok"
local CODE_THROTTLED = "Throttled" -- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil)나 통신 오류. Strings.Radio.Results.Throttled
local CODE_INVALID = "Invalid"
local GENERAL_CHANNEL = "RBXGeneral" -- 엔진 기본 채팅 채널 이름(Roblox 예약)
local TEXT_CHANNELS_FOLDER = "TextChannels" -- 엔진이 채널을 모아 두는 폴더 이름(있으면 거기도 찾는다)
local CHAT_GENERAL = "General"
local CHAT_RADIO = "Radio"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(section: any, key: string, where: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"RadioController: " .. where .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function keyOf(client: any, key: string): (EnumItem, string)
	local name: any = client[key]
	assert(
		Validate.string(name, nil, 1),
		"RadioController: Config.Radio.Client." .. key .. " 는 키 이름 문자열이어야 한다"
	)
	local ok, item = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	assert(
		ok and item ~= nil,
		"RadioController: Config.Radio.Client." .. key .. " 가 Enum.KeyCode 에 없다: " .. tostring(name)
	)
	return item, name :: string
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI 를 켤지 판정: 터치가 되고, 키보드와 마우스를 "둘 다" 갖춘 PC 형태가 아닐 때(다른 컨트롤러와 같은 규칙)
local function isMobile(): boolean
	return UserInputService.TouchEnabled and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
end

local function readString(instance: Instance, attribute: string): string?
	local value = instance:GetAttribute(attribute)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

-- 인스턴스의 이벤트(ChildAdded 같은 것). 이벤트가 아니면(가짜 세계 등) nil.
local function eventOf(instance: Instance, name: string): any?
	local ok, signal = pcall(function()
		return (instance :: any)[name]
	end)
	if ok and signal ~= nil and type(signal) ~= "function" and type((signal :: any).Connect) == "function" then
		return signal
	end
	return nil
end

local function getService(name: string): any?
	local ok, service = pcall(function()
		return game:GetService(name)
	end)
	if ok then
		return service
	end
	return nil
end

-- 서버 값이 어긋난(내 진영과 다른) 스냅샷은 보이지 않는 것으로 본다: 진영이 바뀐 직후 새 스냅샷이 오기 전의 낡은 상태가 버튼을 보이지 않게.
local function effectiveSnapshot(s: State): Snapshot?
	local snapshot = s.snapshot
	if snapshot == nil then
		return nil
	end
	local faction = readString(s.player, Names.Attr.Faction)
	if faction ~= nil and faction ~= snapshot.Faction then
		return nil
	end
	return snapshot
end

----------------------------------------------------------------------
-- 버튼 자리
----------------------------------------------------------------------

-- 무전 버튼 자리(안전 영역 좌표). 12단계: HudLayout.radioRect 가 정한다 — 터치는 왼쪽 아래 열의 설정 버튼 오른쪽 고정 자리, PC 는 고정 HUD(진영 변경·포인트·상점·클랜·설정·열기 버튼들·가운데 조준선)와
-- 점프·이동 스틱 영역을 피한 가장 가까운 빈자리(RadioUiState.buttonRect). 다른 HUD 는 이 자리를 HudLayout.fixedAvoid 로 피한다(그래서 무전 버튼은 항상 같은 자리에 먼저 놓인다). 같은 조건이면 이전 결과를 재사용한다.
local function computeButtonRect(s: State, screen: { w: number, h: number }): Rect
	local key = string.format("%d,%d,%s", screen.w, screen.h, tostring(s.mobile))
	local cached = s.rect
	if cached ~= nil and s.rectKey == key then
		return cached
	end
	local ctx = s.hudCtx
	if ctx == nil then
		ctx = HudLayout.contextFor(s.config, {
			MapLoadingState = MapLoadingState,
			CombatUiState = CombatUiState,
			MonsterSelectState = MonsterSelectState,
			VehicleUiState = VehicleUiState,
			SpawnChoiceUiState = SpawnChoiceUiState,
			BuildUiState = BuildUiState,
			RadioUiState = RadioUiState,
		})
		s.hudCtx = ctx
	end
	local platform: any = s.config.Platform
	local entry: any = if s.mobile then platform.Mobile else platform.Pc
	local rect = if s.mobile
		then MapLoadingState.otherHudRects(s.config.Ui, screen, ctx.FactionCount).RadioSlot
		else nil
	rect = rect or HudLayout.radioRect(ctx, screen, s.mobile, entry.UiScale)
	s.rectKey = key
	s.rect = rect
	return rect
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

local applyChatTarget: (s: State) -> ()
local updateTransmit: (s: State) -> ()
local stopTick: (s: State) -> ()

local function computeViewModel(s: State): RadioUiState.ViewModel
	local vm = RadioUiState.compute({
		Faction = readString(s.player, Names.Attr.Faction),
		Phase = readString(s.player, Names.Attr.SpawnPhase),
		AlivePhase = SpawnFlow.Phase.Alive,
		Snapshot = effectiveSnapshot(s),
		ParsedInput = RadioFrequency.parse(s.cfg.Frequency, s.inputText),
		ChatMode = s.chatMode,
		Strings = s.config.Strings,
		Cfg = s.cfg,
		Ui = s.ui,
		Access = RadioAccess,
		IsTouch = s.mobile,
		Now = serverNow(),
		Result = s.result,
		Keys = s.keyNames,
	})
	-- 결과 메시지가 없을 때만 서버 안내(송신 끊김·거절)를 패널 메시지 줄에 보인다
	local noticeMessage = s.noticeMessage
	if vm.ButtonVisible and vm.Panel.MessageText == nil and noticeMessage ~= nil then
		vm.Panel.MessageText = noticeMessage
		vm.Panel.MessageIsError = true
	end
	return vm
end

-- 상태 + 내 진영·단계 + 입력으로 화면 상태를 계산해서 두 View 에 반영한다.
local function refresh(s: State)
	local buttonView, panelView = s.buttonView, s.panelView
	if buttonView == nil or panelView == nil or s.destroyed then
		return
	end
	local vm = computeViewModel(s)
	if not vm.ButtonVisible then
		-- 서 있지 않거나 무전을 쓸 수 없다: 열린 패널·눌림·송신 의도를 모두 거둔다
		if s.open then
			s.open = false
			panelView:SetOpen(false)
		end
		local gesture, action = RadioUiState.gestureCancel(s.gesture)
		s.gesture = gesture
		stopTick(s)
		if action ~= nil or s.keyHeld then
			s.keyHeld = false
			updateTransmit(s)
		end
	end
	local screen = buttonView:LogicalScreen()
	if screen ~= nil then
		buttonView:Render(vm, computeButtonRect(s, screen))
	else
		buttonView:Render(vm, { x = 0, y = 0, w = 0, h = 0 })
	end
	panelView:Render(vm.Panel)
	panelView:SetOpen(s.open)
end

-- 같은 프레임에 여러 번 일어난 변경(스냅샷, Attribute, 입력 등)을 한 번의 갱신으로 합친다.
local function requestRefresh(s: State)
	if s.refreshQueued or s.destroyed then
		return
	end
	s.refreshQueued = true
	task.defer(function()
		s.refreshQueued = false
		refresh(s)
	end)
end

-- 결과 메시지를 보이고 ResultClearSeconds 뒤에 지운다(낡은 예약은 번호로 무시).
local function setResult(s: State, result: Result?)
	s.resultToken += 1
	s.result = result
	s.noticeMessage = nil
	requestRefresh(s)
	if result == nil then
		return
	end
	local token = s.resultToken
	task.delay(s.resultClearSeconds, function()
		if s.destroyed or s.resultToken ~= token then
			return
		end
		s.result = nil
		requestRefresh(s)
	end)
end

-- 패널이 열려 있을 때 서버 안내를 메시지 줄에 보인다(ResultClearSeconds 뒤에 지운다).
local function setNoticeMessage(s: State, text: string)
	s.resultToken += 1
	s.result = nil
	s.noticeMessage = text
	requestRefresh(s)
	local token = s.resultToken
	task.delay(s.resultClearSeconds, function()
		if s.destroyed or s.resultToken ~= token then
			return
		end
		s.noticeMessage = nil
		requestRefresh(s)
	end)
end

----------------------------------------------------------------------
-- 알림 (패널이 닫혀 있을 때)
----------------------------------------------------------------------

-- StarterGui:SetCore("SendNotification") 를 pcall 로 보낸다. 코어 스크립트가 준비되기 전이면 실패하므로 몇 번 다시 시도한다.
local function sendNotification(s: State, text: string, attempt: number)
	if s.destroyed then
		return
	end
	local gui = getService("StarterGui")
	if gui == nil then
		return
	end
	local ok, err = pcall(function()
		gui:SetCore("SendNotification", {
			Title = s.config.Strings.Radio.NoticeTitle,
			Text = text,
			Duration = s.noticeSeconds,
		})
	end)
	if ok then
		return
	end
	if attempt >= s.noticeAttempts then
		Log.warn(LOG_TAG, "무전 알림을 띄우지 못했다: %s", tostring(err))
		return
	end
	task.delay(s.noticeRetrySeconds, function()
		sendNotification(s, text, attempt + 1)
	end)
end

-- 새 서버 안내(처음 보는 Id)만 보인다: 패널이 열려 있으면 메시지 줄, 닫혀 있으면 SetCore 알림.
local function handleNotice(s: State, snapshot: Snapshot)
	local notice = snapshot.Notice
	if notice == nil or notice.Id == s.lastNoticeId then
		return
	end
	s.lastNoticeId = notice.Id
	local text = RadioUiState.noticeText(s.config.Strings, notice)
	if text == nil then
		return
	end
	if s.open then
		setNoticeMessage(s, text)
	else
		sendNotification(s, text, 1)
	end
end

----------------------------------------------------------------------
-- 서버 상태 수신
----------------------------------------------------------------------

-- 새로 받은 스냅샷(조회 응답이든 이벤트든)을 형식 검증과 Seq 규칙으로 채택한다. 낡거나 형식이 틀린 값은 무시된다.
local function adopt(s: State, payload: any)
	if s.destroyed then
		return
	end
	local snapshot = RadioUiState.parseSnapshot(s.cfg, RadioAccess, payload)
	if snapshot == nil or not RadioUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then
		return
	end
	local previous = s.snapshot
	s.snapshot = snapshot
	s.lastSeq = snapshot.Seq
	-- 무전 채널이 사라졌는데 채팅 대상이 '무전' 이면 일반 채팅으로 돌린다(채널이 다시 생겨도 저절로 무전으로 돌아가지 않는다)
	if
		s.chatMode == CHAT_RADIO
		and snapshot.TargetChannelName == nil
		and previous ~= nil
		and previous.TargetChannelName ~= nil
	then
		s.chatMode = CHAT_GENERAL
	end
	applyChatTarget(s)
	handleNotice(s, snapshot)
	requestRefresh(s)
end

-- 변경 이벤트 구독. 서버가 리모트를 만들 때까지 기다릴 수 있으므로(Net.event 는 나타날 때까지 대기) 별도 스레드에서 호출한다.
local function subscribe(s: State)
	local ok, connection = pcall(Net.onClientEvent, Names.Remote.RadioState, function(payload: any)
		adopt(s, payload)
	end)
	if not ok then
		Log.error(LOG_TAG, "Radio.State 를 구독하지 못했다: %s", tostring(connection))
		return
	end
	if s.destroyed then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

-- 무전을 쓸 수 있는 진영인가(진영을 고르기 전이거나 괴수면 서버가 어차피 nil 을 주므로 재시도해도 소용없다)
local function mayHaveRadio(s: State): boolean
	local faction = readString(s.player, Names.Attr.Faction)
	if faction == nil then
		return false
	end
	local info = RadioAccess.Info[faction]
	return info ~= nil and info.Mode ~= "None"
end

-- 스냅샷 조회. 첫 한 번은 언제나 보내고, 응답이 없으면(서버 미준비·호출 제한·통신 오류) 무전을 쓸 수 있는 진영인 동안 SnapshotRetrySeconds 뒤 다시 시도한다.
-- 그 사이 Radio.State 가 먼저 와서 값이 채워졌다면 멈춘다. 진영이 바뀌면(Attribute) 다시 시작한다.
local function fetch(s: State)
	if s.fetching or s.destroyed then
		return
	end
	s.fetching = true
	local failures = 0
	while not s.destroyed and s.snapshot == nil do
		local ok, result = pcall(Net.invokeServer, Names.Remote.RadioGetState)
		if ok then
			adopt(s, result)
		end
		if s.destroyed or s.snapshot ~= nil then
			break
		end
		failures += 1
		-- 진영 미선택·괴수에게 서버가 돌려주는 nil은 정상이다. 호출 오류와 잘못된 응답은 계속 기록한다.
		if failures == 1 and (not ok or result ~= nil or mayHaveRadio(s)) then
			local reason = if not ok
				then tostring(result)
				elseif
					result == nil
				then "응답 없음(아직 준비 중이거나 호출 제한, 무전을 쓸 수 없는 진영)"
				else "형식이 틀린 응답"
			Log.warn(LOG_TAG, "무전 상태를 받지 못했다(%s)", reason)
		end
		if not mayHaveRadio(s) then
			break -- 진영 Attribute 가 바뀌면 다시 시작한다
		end
		task.wait(s.retrySeconds)
	end
	s.fetching = false
end

----------------------------------------------------------------------
-- 송신 의도 (Radio.Transmit)
----------------------------------------------------------------------

-- 지금 원하는 송신 상태(PC 키를 누르고 있거나 버튼을 길게 누르는 중)를 서버에 알린다. 바뀐 때만 보낸다.
updateTransmit = function(s: State)
	local want = s.keyHeld or s.gesture.Talking
	if want == s.talkSent or s.destroyed then
		return
	end
	s.talkSent = want
	local ok, err = pcall(Net.fireServer, Names.Remote.RadioTransmit, want)
	if not ok then
		Log.warn(LOG_TAG, "송신 의도를 보내지 못했다: %s", tostring(err))
	end
end

stopTick = function(s: State)
	local connection = s.tickConnection
	if connection ~= nil then
		s.tickConnection = nil
		connection:Disconnect()
	end
end

-- 서 있을 때(버튼이 보일 때)만 입력을 받는다
local function canUse(s: State): boolean
	if s.destroyed then
		return false
	end
	local buttonView = s.buttonView
	return RadioUiState.buttonState(
		effectiveSnapshot(s),
		readString(s.player, Names.Attr.SpawnPhase),
		SpawnFlow.Phase.Alive
	) ~= nil and buttonView ~= nil
end

local function setOpen(s: State, open: boolean)
	if s.open == open or s.destroyed then
		return
	end
	if open and not canUse(s) then
		return
	end
	s.open = open
	if open then
		-- 패널이 열리면 눌림을 취소하고 송신 중이었다면 끝낸다
		local gesture = RadioUiState.gestureCancel(s.gesture)
		s.gesture = gesture
		stopTick(s)
		updateTransmit(s)
	else
		s.noticeMessage = nil
	end
	refresh(s)
end

----------------------------------------------------------------------
-- 무전 버튼 제스처
----------------------------------------------------------------------

-- 버튼을 누르는 동안 매 프레임 길게 누름이 됐는지 본다(Heartbeat 는 누르고 있는 동안만 연결한다).
local function startTick(s: State)
	if s.tickConnection ~= nil then
		return
	end
	s.tickConnection = RunService.Heartbeat:Connect(function()
		if s.destroyed then
			return
		end
		local gesture, action = RadioUiState.gestureTick(s.gesture, serverNow(), s.holdSeconds)
		s.gesture = gesture
		if action == "TalkStart" then
			stopTick(s)
			updateTransmit(s)
		elseif not gesture.Down then
			stopTick(s)
		end
	end)
end

local function onButtonPressBegan(s: State)
	if not canUse(s) or s.open then
		return
	end
	s.gesture = RadioUiState.gesturePress(s.gesture, serverNow())
	startTick(s)
end

local function onButtonPressEnded(s: State)
	if s.destroyed then
		return
	end
	local gesture, action = RadioUiState.gestureRelease(s.gesture, serverNow(), s.holdSeconds)
	s.gesture = gesture
	stopTick(s)
	if action == "TalkStop" then
		updateTransmit(s)
	elseif action == "TogglePanel" then
		setOpen(s, not s.open)
	end
end

-- PC 키: PanelKey = 패널 토글, TalkKey = 누르는 동안 송신(제스처 없이 직접). 처리된 입력(채팅 등)·글자 입력 중이면 무시하고, 버튼이 보일 때(서 있을 때)만 동작한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	local keyCode = input.KeyCode
	if keyCode ~= s.keys.Panel and keyCode ~= s.keys.Talk then
		return
	end
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed or not canUse(s) then
		return
	end
	if keyCode == s.keys.Panel then
		setOpen(s, not s.open)
	else
		s.keyHeld = true
		updateTransmit(s)
	end
end

-- 창 포커스를 잃었다(Alt-Tab·모바일 앱 백그라운드): 이때는 눌려 있던 키·터치의 InputEnded 가 오지 않을 수 있으므로 눌림과 송신 의도를 모두 취소한다.
-- 패널이 열려 있는 상태는 그대로 둔다. 서버의 MaxTransmitSeconds 상한만 믿지 않고 클라이언트도 바로 TalkStop 을 보낸다.
local function onFocusLost(s: State)
	if s.destroyed then
		return
	end
	s.gesture = RadioUiState.gestureCancel(s.gesture)
	stopTick(s)
	s.keyHeld = false
	local buttonView = s.buttonView
	if buttonView ~= nil then
		buttonView:CancelPress() -- 버튼 View 가 기억하는 '누르는 중' 입력도 잊어야 돌아온 뒤 다시 누를 수 있다
	end
	updateTransmit(s)
end

-- 송신 키를 뗐다. 처리된 입력이어도 떼기는 언제나 받는다(눌렀다면 반드시 끝낸다).
local function onInputEnded(s: State, input: InputObject)
	if input.UserInputType ~= Enum.UserInputType.Keyboard or input.KeyCode ~= s.keys.Talk then
		return
	end
	if s.keyHeld then
		s.keyHeld = false
		updateTransmit(s)
	end
end

----------------------------------------------------------------------
-- 채팅 입력창 대상
----------------------------------------------------------------------

-- TextChatService 아래(또는 TextChannels 폴더)의 채널을 이름으로 찾는다. 없으면 nil.
local function findChannel(service: any, name: string): Instance?
	local direct = service:FindFirstChild(name)
	if direct ~= nil then
		return direct
	end
	local folder = service:FindFirstChild(TEXT_CHANNELS_FOLDER)
	if folder ~= nil then
		return folder:FindFirstChild(name)
	end
	return nil
end

-- 채팅 입력창 대상을 (스냅샷·ChatMode 로 정한 이름의) 채널로 바꾼다. 채널이 아직 복제되지 않았으면 ChildAdded 가 다시 부른다(이름이 맞을 때까지 일반 채팅 그대로).
applyChatTarget = function(s: State)
	if s.destroyed then
		return
	end
	local service = getService("TextChatService")
	if service == nil then
		return
	end
	local wanted = RadioUiState.chatChannelName(effectiveSnapshot(s), s.chatMode) or GENERAL_CHANNEL
	local config = service:FindFirstChildOfClass("ChatInputBarConfiguration")
	if config == nil then
		return
	end
	local channel = findChannel(service, wanted)
	if channel == nil then
		-- 아직 없거나 사라졌다: 나타나면 ChildAdded 가 다시 부른다. 그때까지 이전 무전 채널에 보내지 않도록 일반 채팅으로 둔다.
		channel = findChannel(service, GENERAL_CHANNEL)
		if channel == nil then
			return
		end
	end
	local ok, err = pcall(function()
		if config.TargetTextChannel ~= channel then
			config.TargetTextChannel = channel
		end
	end)
	if not ok then
		Log.warn(LOG_TAG, "채팅 입력창 대상을 바꾸지 못했다: %s", tostring(err))
	end
end

-- TextChatService 에 채널이 나타나거나 사라질 때 대상을 다시 맞춘다.
local function watchChat(s: State)
	if s.chatWatching then
		return
	end
	local service = getService("TextChatService")
	if service == nil then
		return
	end
	s.chatWatching = true
	local function hookFolder()
		if s.chatFolderHooked then
			return
		end
		local folder = service:FindFirstChild(TEXT_CHANNELS_FOLDER)
		if folder == nil then
			return
		end
		s.chatFolderHooked = true
		local added = eventOf(folder, "ChildAdded")
		if added ~= nil then
			s.janitor:Add(added:Connect(function()
				applyChatTarget(s)
			end))
		end
		local removed = eventOf(folder, "ChildRemoved")
		if removed ~= nil then
			s.janitor:Add(removed:Connect(function()
				applyChatTarget(s)
			end))
		end
	end
	local added = eventOf(service, "ChildAdded")
	if added ~= nil then
		s.janitor:Add(added:Connect(function()
			hookFolder()
			applyChatTarget(s)
		end))
	end
	local removed = eventOf(service, "ChildRemoved")
	if removed ~= nil then
		s.janitor:Add(removed:Connect(function()
			applyChatTarget(s)
		end))
	end
	hookFolder()
end

----------------------------------------------------------------------
-- 패널 요청
----------------------------------------------------------------------

-- 서버 응답 (ok: boolean, code: string) → 결과 코드. nil(호출 제한)·통신 오류·형식 불량은 코드로 바꾼다.
local function resultCode(called: boolean, accepted: any, code: any): string
	if not called or type(accepted) ~= "boolean" then
		return CODE_THROTTLED
	end
	if Validate.string(code, nil, 1) then
		return code :: string
	end
	if accepted then
		return CODE_OK
	end
	return CODE_INVALID
end

-- 요청 하나. 서버에 요청만 보내고(번호·문자열 인자만), 응답 코드를 메시지로 보인다. 응답을 기다리는 동안 다른 요청은 무시한다.
-- 화면(주파수·대상)은 서버가 곧바로 푸시하는 Radio.State 가 오면 바뀐다.
local function sendRequest(s: State, remote: string, okKey: string, clearInput: boolean, ...: any)
	if s.destroyed or s.busy then
		return
	end
	s.busy = true
	local called, accepted, code = pcall(Net.invokeServer, remote, ...)
	if not called then
		Log.warn(LOG_TAG, "요청 실패(%s): %s", remote, tostring(accepted))
	end
	s.busy = false
	if s.destroyed then
		return
	end
	local resolved = resultCode(called, accepted, code)
	local ok = resolved == CODE_OK
	if ok and clearInput then
		s.inputText = ""
		local panelView = s.panelView
		if panelView ~= nil then
			panelView:SetInput("")
		end
	end
	setResult(s, { Code = resolved, Ok = ok, At = serverNow(), OkKey = if ok then okKey else nil })
end

local function currentFrequency(s: State): number?
	local snapshot = effectiveSnapshot(s)
	return if snapshot ~= nil then snapshot.Frequency else nil
end

-- + / - : 처음이면 시작 번호, 이후 한 칸(군 번호는 건너뜀). 결과 번호를 서버에 맞춰 달라고 요청한다.
local function onTuneStep(s: State, delta: number)
	if effectiveSnapshot(s) == nil then
		return
	end
	local target = RadioFrequency.step(s.cfg.Frequency, currentFrequency(s), delta)
	sendRequest(s, Names.Remote.RadioTune, "OkTuned", false, target)
end

local function onTuneSet(s: State, text: any)
	if effectiveSnapshot(s) == nil then
		return
	end
	local number = if type(text) == "string" then RadioFrequency.parse(s.cfg.Frequency, text) else nil
	if number == nil then
		setResult(s, { Code = CODE_INVALID, Ok = false, At = serverNow(), OkKey = nil })
		return
	end
	sendRequest(s, Names.Remote.RadioTune, "OkTuned", true, number)
end

local function onTuneLeave(s: State)
	if effectiveSnapshot(s) == nil then
		return
	end
	sendRequest(s, Names.Remote.RadioTune, "OkLeft", false)
end

local function onJoinRequested(s: State, channelId: any)
	if type(channelId) ~= "string" or effectiveSnapshot(s) == nil then
		return
	end
	sendRequest(s, Names.Remote.RadioJoinClan, "OkClanJoined", false, channelId)
end

local function onLeaveClanRequested(s: State)
	if effectiveSnapshot(s) == nil then
		return
	end
	sendRequest(s, Names.Remote.RadioJoinClan, "OkClanLeft", false)
end

local function onTargetSelected(s: State, target: any)
	if type(target) ~= "string" or effectiveSnapshot(s) == nil then
		return
	end
	sendRequest(s, Names.Remote.RadioSetTarget, "OkTarget", false, target)
end

-- 채팅 대상은 클라이언트만 정한다. '무전' 은 송신 대상 채널이 있을 때만 고를 수 있다.
local function onChatModeSelected(s: State, mode: any)
	if s.destroyed or (mode ~= CHAT_GENERAL and mode ~= CHAT_RADIO) then
		return
	end
	if mode == CHAT_RADIO then
		local snapshot = effectiveSnapshot(s)
		if snapshot == nil or snapshot.TargetChannelName == nil then
			return
		end
	end
	s.chatMode = mode
	applyChatTarget(s)
	requestRefresh(s)
end

-- 입력 칸의 글자가 바뀌었다(서버로 보내지 않는다. 맞추기 버튼 활성화 계산에만 쓴다).
local function onInputChanged(s: State, text: any)
	if s.destroyed or type(text) ~= "string" or s.inputText == text then
		return
	end
	s.inputText = text
	requestRefresh(s)
end

----------------------------------------------------------------------
-- 화면 크기
----------------------------------------------------------------------

-- 화면 크기·터치 여부를 View 둘에 알린다(실제 px. 배율로 나누는 것은 View 가 한다).
local function applyLayout(s: State)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local size = camera.ViewportSize
	local screen = { w = size.X, h = size.Y }
	s.mobile = isMobile()
	s.rectKey = nil -- 화면·터치가 바뀌면 버튼 자리를 다시 구한다
	local buttonView, panelView = s.buttonView, s.panelView
	if buttonView ~= nil then
		buttonView:SetLayout(screen, s.mobile)
	end
	if panelView ~= nil then
		panelView:SetLayout(screen)
	end
	requestRefresh(s)
end

-- 현재 카메라의 화면 크기 변경을 지켜본다(카메라가 바뀌면 다시 연결).
local function watchCamera(s: State)
	local previous = s.cameraConnection
	if previous ~= nil then
		previous:Disconnect()
		s.cameraConnection = nil
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		s.cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			applyLayout(s)
		end)
	end
	applyLayout(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupViews(s: State, playerGui: Instance)
	local buttonView = RadioButtonView.new({ Parent = playerGui, Config = s.config })
	s.buttonView = buttonView
	s.janitor:Add(buttonView)
	s.janitor:Add(buttonView.LayoutChanged:Connect(function()
		requestRefresh(s)
	end))
	s.janitor:Add(buttonView.PressBegan:Connect(function()
		onButtonPressBegan(s)
	end))
	s.janitor:Add(buttonView.PressEnded:Connect(function()
		onButtonPressEnded(s)
	end))

	local panelView = RadioPanelView.new({ Parent = playerGui, Config = s.config })
	s.panelView = panelView
	s.janitor:Add(panelView)
	s.janitor:Add(panelView.TuneDown:Connect(function()
		onTuneStep(s, -1)
	end))
	s.janitor:Add(panelView.TuneUp:Connect(function()
		onTuneStep(s, 1)
	end))
	s.janitor:Add(panelView.TuneSet:Connect(function(text: any)
		onTuneSet(s, text)
	end))
	s.janitor:Add(panelView.TuneLeave:Connect(function()
		onTuneLeave(s)
	end))
	s.janitor:Add(panelView.JoinRequested:Connect(function(channelId: any)
		onJoinRequested(s, channelId)
	end))
	s.janitor:Add(panelView.LeaveClanRequested:Connect(function()
		onLeaveClanRequested(s)
	end))
	s.janitor:Add(panelView.TargetSelected:Connect(function(target: any)
		onTargetSelected(s, target)
	end))
	s.janitor:Add(panelView.ChatModeSelected:Connect(function(mode: any)
		onChatModeSelected(s, mode)
	end))
	s.janitor:Add(panelView.CloseRequested:Connect(function()
		setOpen(s, false)
	end))
	s.janitor:Add(panelView.InputChanged:Connect(function(text: any)
		onInputChanged(s, text)
	end))

	watchCamera(s)
	watchChat(s)
	refresh(s) -- 접속 직후: 스냅샷을 받기 전에는 버튼이 보이지 않는다
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopTick(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		s.cameraConnection = nil
		connection:Disconnect()
	end
	-- 송신 중이었다면 끝났음을 알린다(서버도 MaxTransmitSeconds 로 끊지만 가능하면 바로)
	if s.talkSent then
		s.talkSent = false
		pcall(Net.fireServer, Names.Remote.RadioTransmit, false)
	end
	s.janitor:Cleanup()
	s.buttonView = nil
	s.panelView = nil
end

local RadioController = {
	Name = "RadioController",
	Priority = 81,
}

function RadioController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "RadioController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local cfg: any = config.Radio
	local uiAll: any = config.Ui
	assert(type(cfg) == "table" and type(cfg.Client) == "table", "RadioController: Config.Radio.Client 가 없다")
	assert(type(uiAll) == "table" and type(uiAll.Radio) == "table", "RadioController: Config.Ui.Radio 가 없다")
	local client: any = cfg.Client
	local ui: any = uiAll.Radio
	local panelKey, panelName = keyOf(client, "PanelKey")
	local talkKey, talkName = keyOf(client, "TalkKey")
	local defaultChat: any = client.ChatTargetDefault
	assert(
		defaultChat == CHAT_GENERAL or defaultChat == CHAT_RADIO,
		"RadioController: Config.Radio.Client.ChatTargetDefault 는 General 또는 Radio 여야 한다"
	)

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		config = config,
		cfg = cfg,
		ui = ui,
		keys = { Panel = panelKey, Talk = talkKey },
		keyNames = { Panel = panelName, Talk = talkName },
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Radio.Client"),
		retrySeconds = requiredSetting(client, "SnapshotRetrySeconds", "Config.Radio.Client"),
		holdSeconds = requiredSetting(client, "TouchHoldSeconds", "Config.Radio.Client"),
		resultClearSeconds = requiredSetting(client, "ResultClearSeconds", "Config.Radio.Client"),
		noticeSeconds = requiredSetting(client, "NoticeSeconds", "Config.Radio.Client"),
		noticeAttempts = math.max(1, math.floor(requiredSetting(ui, "NoticeRetryAttempts", "Config.Ui.Radio"))),
		noticeRetrySeconds = requiredSetting(ui, "NoticeRetrySeconds", "Config.Ui.Radio"),
		buttonView = nil,
		panelView = nil,
		snapshot = nil,
		lastSeq = nil,
		lastNoticeId = nil,
		open = false,
		chatMode = defaultChat :: string,
		inputText = "",
		result = nil,
		resultToken = 0,
		noticeMessage = nil,
		busy = false,
		gesture = RadioUiState.gestureNew(),
		keyHeld = false,
		talkSent = false,
		tickConnection = nil,
		fetching = false,
		mobile = isMobile(),
		rectKey = nil,
		rect = nil,
		hudCtx = nil,
		chatWatching = false,
		chatFolderHooked = false,
		refreshQueued = false,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 입력(PC 키). 무전 버튼·패널 버튼은 View 신호로 들어온다.
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))
	s.janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		onInputEnded(s, input)
	end))
	-- 창 포커스 상실 때 눌림 취소(이벤트가 없는 가짜 세계에서는 건너뛴다)
	local focusReleased = eventOf(UserInputService :: any, "WindowFocusReleased")
	if focusReleased ~= nil then
		s.janitor:Add(focusReleased:Connect(function()
			onFocusLost(s)
		end))
	end

	-- 내 진영·스폰 단계가 바뀔 때만 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	-- 진영이 정해졌는데 아직 스냅샷이 없으면(진영 선택 전 조회가 nil 이었다) 다시 조회한다.
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			applyChatTarget(s)
			requestRefresh(s)
			if attribute == Names.Attr.Faction and s.snapshot == nil and mayHaveRadio(s) then
				task.spawn(fetch, s)
			end
		end))
	end
	s.janitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(s)
	end))
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupViews(s, playerGui)
	end
end

-- 서버에서 권한을 확인한 게임 좌표를 기존 채널에 표시한다.
local function showGrid(s: State, name: string, x: number, z: number)
	local service = getService("TextChatService")
	local channel = if service then findChannel(service, name) else nil
	if channel ~= nil and channel:IsA("TextChannel") then
		local label = string.format(s.config.Strings.Targeting.CoordinateText, x, z)
		local textChannel = channel :: TextChannel
		textChannel:DisplaySystemMessage(label, "")
	end
end

function RadioController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	if s.buttonView == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 무전 화면을 만들 수 없다")
			return
		end
		if s.destroyed then
			return
		end
		setupViews(s, playerGui)
	end
	-- 이벤트를 먼저 연결하고(이미 있는 리모트면 이 줄이 끝나기 전에 연결된다) 그다음 조회한다.
	task.spawn(subscribe, s)
	task.spawn(function()
		local ok, connection = pcall(
			Net.onClientEvent,
			Names.Remote.RadioGrid,
			function(name: string, x: number, z: number)
				showGrid(s, name, x, z)
			end
		)
		if ok then
			if s.destroyed then
				connection:Disconnect()
			else
				s.janitor:Add(connection)
			end
		end
	end)
	fetch(s)
end

-- 시험·점검용 읽기 전용 접근
function RadioController.getButtonView(): RadioButtonView.View?
	local s = state
	return if s ~= nil then s.buttonView else nil
end

function RadioController.getPanelView(): RadioPanelView.View?
	local s = state
	return if s ~= nil then s.panelView else nil
end

function RadioController.sendGrid(x: number, z: number): boolean
	local ok, sent = pcall(Net.invokeServer, Names.Remote.RadioSendGrid, x, z)
	return ok and sent == true
end

function RadioController.getState(): {
	Open: boolean,
	ChatMode: string,
	LastSeq: number?,
	Transmitting: boolean,
	Ticking: boolean,
	Busy: boolean,
	InputText: string,
}?
	local s = state
	if s == nil then
		return nil
	end
	return {
		Open = s.open,
		ChatMode = s.chatMode,
		LastSeq = s.lastSeq,
		Transmitting = s.talkSent,
		Ticking = s.tickConnection ~= nil,
		Busy = s.busy,
		InputText = s.inputText,
	}
end

return RadioController
