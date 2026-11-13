--!strict
-- [Roblox · 클라이언트] 스폰 위치 선택 컨트롤러 (Priority 75, ShipController 74 뒤). 계약: docs/stages/stage-7b.md §3.5·§3.7·§6, 결정 D-192·D-195.
-- 사양: "모든 군인이 항모 갑판을 스폰 지점으로 골라 …" / "서버 권한" / "PC·모바일 모두 지원".
-- 하는 일: 군대 진영(살아 있거나 죽어 부활을 기다리는 동안, 차량 좌석에 앉지 않았을 때)에게만 위쪽 가운데 '스폰 위치: …' 열기 버튼(PC 는 Config.Carrier.Client.OpenKey = B 키)을 보이고,
--          창을 열면 서버의 Spawn.GetChoices 스냅샷(내 현재 선택·아군 항모 목록)을 열 때와 Client.PollSeconds 마다 조회해 기지 줄 + 항모 줄을 보인다.
--          줄의 '선택' 버튼을 누르면 Spawn.SetChoice(항모 식별자 문자열, 기지 줄은 nil)를 보내고 서버 응답 (ok, code, current)을 메시지·현재 선택으로 반영한 뒤 다시 조회한다.
--          서버가 선택을 지웠을 때(Spawn.ChoiceChanged — 선택한 항모가 사라짐) 알림 문구를 보이고 현재 선택을 기지로 돌린다.
-- 하지 않는 일: 선택의 검증·확정·폴백(서버 SpawnChoiceService 가 전부 한다. 줄 상태·비활성 버튼은 표시·편의일 뿐이다), 표시 규칙(Logic/SpawnChoiceUiState), 차량 소환(VehicleController).
-- 외부에 공개하는 함수는 없다(시험용 getView·getState 만).
--
-- 수명주기: Init 에서 View·입력·Attribute(Faction·SpawnPhase)·Humanoid.SeatPart 구독을 연결한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
--          Net.onClientEvent(Spawn.ChoiceChanged)는 Start 에서 연결한다(Net.* 는 서버가 리모트를 만들 때까지 대기하므로 Init 에서 부르지 않는다 — CombatController 와 같다).
--          서버 조회(Net.invokeServer)는 창을 열 때부터 별도 스레드·클릭 핸들러에서만 한다.
-- 갱신은 이벤트가 있을 때만 한다(변경은 task.defer 로 모아서 한 번). Heartbeat 연결은 없다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local SpawnChoiceUiState = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnChoiceUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local SpawnChoiceView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("SpawnChoiceView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Snapshot = SpawnChoiceUiState.Snapshot

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터(Humanoid)에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	config: any, -- 집계 Config
	carrierConfig: any, -- Config.Carrier
	waitTimeout: number,
	pollSeconds: number,
	resultClearSeconds: number,
	noticeSeconds: number,
	maxListed: number, -- Config.Carrier.SpawnChoice.MaxListed (서버가 이미 자르지만 표시용 방어)
	openKey: any, -- Enum.KeyCode (Config.Carrier.Client.OpenKey 이름). 이름이 잘못되었으면 nil(키 입력 없음)
	view: SpawnChoiceView.View?,
	snapshot: Snapshot?, -- 채택한 가장 새로운 서버 스냅샷(닫아도 '현재 선택' 표시를 위해 남긴다. 군대가 아니게 되면 비운다)
	lastSeq: number?, -- 채택한 가장 큰 Seq(낡은 스냅샷을 버리는 기준)
	pending: boolean, -- 선택 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	result: { Code: string, At: number }?, -- 마지막 선택 요청 결과(받은 서버 시각)
	resultToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	notice: { Reason: string, At: number }?, -- 서버 알림(받은 서버 시각)
	noticeToken: number,
	open: boolean, -- 선택 창이 열려 있다
	pollToken: number, -- 낡은 폴링 스레드를 멈추기 위한 번호
	mobile: boolean, -- 터치 UI 판정(FlightController.isMobile 과 같은 규칙, D-097)
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "SpawnChoice"

-- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil)나 통신 오류일 때 클라이언트가 쓰는 결과 코드. Config.Strings.SpawnChoice.Results.Error 와 같은 이름.
local CODE_ERROR = "Error"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- Config 수치 읽기(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(section: any, key: string, where: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"SpawnChoiceController: " .. where .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI 를 켤지 판정: 터치가 되고, 키보드와 마우스를 "둘 다" 갖춘 PC 형태가 아닐 때(FlightController.isMobile 과 같은 규칙)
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

-- 내가 어딘가(차량 좌석 등)에 앉아 있는가(Humanoid.SeatPart ~= nil). 운전 HUD 와 겹치지 않게 앉아 있는 동안은 버튼을 숨긴다.
local function isSeated(player: Player): boolean
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	return humanoid ~= nil and humanoid.SeatPart ~= nil
end

-- 서버가 보낸 값이 스냅샷 형식이면 복사본, 아니면 nil. 항목은 형식이 맞는 것만 MaxListed 개까지 받는다(표시용).
local function cleanSnapshot(raw: any, maxListed: number): Snapshot?
	if type(raw) ~= "table" then
		return nil
	end
	local fields = raw :: { [string]: any }
	if
		not Validate.finite(fields.Seq)
		or (fields.Current ~= nil and not Validate.string(fields.Current, nil, 1))
		or type(fields.Carriers) ~= "table"
	then
		return nil
	end
	local carriers: { SpawnChoiceUiState.ChoiceItem } = {}
	for _, entry in fields.Carriers :: { any } do
		if #carriers >= maxListed then
			break
		end
		if
			type(entry) == "table"
			and Validate.string(entry.Id, nil, 1)
			and (entry.OwnerName == nil or type(entry.OwnerName) == "string")
			and type(entry.IsMine) == "boolean"
			and type(entry.DeckUsable) == "boolean"
		then
			table.insert(carriers, {
				Id = entry.Id,
				OwnerName = entry.OwnerName,
				IsMine = entry.IsMine,
				DeckUsable = entry.DeckUsable,
			})
		end
	end
	return { Seq = fields.Seq, Current = fields.Current, Carriers = carriers }
end

----------------------------------------------------------------------
-- 선택 창
----------------------------------------------------------------------

-- 지금 선택 창 상태(SpawnChoiceUiState.compute). 서버 값(진영·스폰 단계·스냅샷)과 로컬 값(좌석·마지막 결과·알림·요청 중)으로 계산한다.
local function computeView(s: State, now: number): SpawnChoiceUiState.ViewModel
	return SpawnChoiceUiState.compute({
		Faction = readString(s.player, Names.Attr.Faction),
		MilitaryFaction = Names.Faction.Military,
		Phase = readString(s.player, Names.Attr.SpawnPhase),
		AlivePhase = SpawnFlow.Phase.Alive,
		DeadPhase = SpawnFlow.Phase.Dead,
		Seated = isSeated(s.player),
		Snapshot = s.snapshot,
		Pending = s.pending,
		Now = now,
		Result = s.result,
		Notice = s.notice,
		Cfg = s.carrierConfig,
		Strings = s.config.Strings,
	})
end

local function stopPolling(s: State)
	s.pollToken += 1
end

-- 창을 닫는다(진영·단계·좌석 변경으로 열기 버튼이 사라졌을 때도). 폴링을 멈춘다. 스냅샷은 버튼의 '현재 선택' 표시용으로 남긴다(낡은 응답은 창이 닫힌 뒤 채택하지 않는다).
local function closeWindow(s: State)
	s.open = false
	stopPolling(s)
	local view = s.view
	if view ~= nil then
		view:SetOpen(false)
	end
end

-- 서버 값 + 로컬 상태로 선택 창 상태를 계산해서 View 에 반영한다.
local function refreshView(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	if s.snapshot ~= nil and readString(s.player, Names.Attr.Faction) ~= Names.Faction.Military then
		s.snapshot = nil -- 군대가 아니게 되면 서버가 선택을 지운다: 낡은 '현재 선택' 을 들고 있지 않는다
	end
	local viewModel = computeView(s, serverNow())
	if s.open and not viewModel.ButtonVisible then
		closeWindow(s) -- 군대가 아니게 되었거나 부활 중이거나 앉았다: 열린 창도 닫는다
	end
	view:Render(viewModel)
end

-- 같은 프레임에 여러 번 일어난 변경(Attribute 여러 개·좌석 등)을 한 번의 갱신으로 합친다.
local function requestRefresh(s: State)
	if s.refreshQueued or s.destroyed then
		return
	end
	s.refreshQueued = true
	task.defer(function()
		s.refreshQueued = false
		refreshView(s)
	end)
end

-- 새로 받은 스냅샷을 Seq 규칙으로 채택한다. 형식이 틀리거나 낡은 값은 무시한다. 채택했으면 true.
local function adoptSnapshot(s: State, raw: any): boolean
	local snapshot = cleanSnapshot(raw, s.maxListed)
	if snapshot == nil or s.destroyed or not s.open then
		return false
	end
	if not SpawnChoiceUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then
		return false
	end
	s.lastSeq = snapshot.Seq
	s.snapshot = snapshot
	return true
end

-- 스냅샷을 한 번 조회해서 채택한다(서버 호출 제한·통신 오류·nil 응답은 조용히 넘긴다 — 다음 폴링이 다시 묻는다). 창이 열린 동안에만 쓴다.
local function fetchSnapshot(s: State)
	local ok, result = pcall(Net.invokeServer, Names.Remote.SpawnGetChoices)
	if not ok then
		Log.warn(LOG_TAG, "스폰 선택 상태를 조회하지 못했다: %s", tostring(result))
		return
	end
	if adoptSnapshot(s, result) then
		refreshView(s)
	end
end

-- 창이 열려 있는 동안 PollSeconds 마다 조회한다(열자마자 한 번). 창을 닫으면(pollToken 이 바뀌면) 멈춘다.
local function startPolling(s: State)
	s.pollToken += 1
	local token = s.pollToken
	task.spawn(function()
		while not s.destroyed and s.open and s.pollToken == token do
			fetchSnapshot(s)
			if s.destroyed or not s.open or s.pollToken ~= token then
				return
			end
			task.wait(s.pollSeconds)
		end
	end)
end

local function openWindow(s: State)
	local view = s.view
	if view == nil or s.destroyed or s.open then
		return
	end
	if not computeView(s, serverNow()).ButtonVisible then
		return -- 군대가 아니거나 부활 중이거나 앉아 있다
	end
	s.open = true
	s.result = nil
	view:SetOpen(true)
	refreshView(s)
	startPolling(s)
end

-- 서버 응답 (ok: boolean, code: string) → 결과 코드. nil(호출 제한)·통신 오류·형식 불량(ok 가 불리언이 아니거나 code 가 문자열이 아님)은 Error 로 바꾼다.
local function resultCode(called: boolean, accepted: any, code: any): string
	if not called or type(accepted) ~= "boolean" or not Validate.string(code, nil, 1) then
		return CODE_ERROR
	end
	return code :: string
end

-- 결과 메시지를 ResultClearSeconds 뒤에 지운다(그때 다시 그린다). 새 결과가 나오면 낡은 예약은 무시된다.
local function scheduleResultClear(s: State)
	s.resultToken += 1
	local token = s.resultToken
	task.delay(s.resultClearSeconds, function()
		if s.destroyed or s.resultToken ~= token then
			return
		end
		refreshView(s)
	end)
end

local function scheduleNoticeClear(s: State)
	s.noticeToken += 1
	local token = s.noticeToken
	task.delay(s.noticeSeconds, function()
		if s.destroyed or s.noticeToken ~= token then
			return
		end
		refreshView(s)
	end)
end

-- 줄의 선택 버튼: 서버에 항모 식별자 문자열 하나(기지 줄은 nil)만 보낸다(진영·항모 존재는 서버가 읽는다). 응답을 기다리는 동안 다시 누를 수 없다.
local function onSelectPressed(s: State, choice: any)
	if s.destroyed or s.pending or not s.open or (choice ~= nil and type(choice) ~= "string") then
		return
	end
	local allowed = false
	for _, row in computeView(s, serverNow()).Rows do
		if row.Id == choice then
			allowed = row.CanSelect -- 누를 수 없는 줄(이미 선택됨)은 보내지 않는다(편의. 서버가 어차피 다시 검증한다)
			break
		end
	end
	if not allowed then
		return
	end
	s.pending = true
	refreshView(s) -- 응답을 기다리는 동안 모든 '선택' 버튼이 꺼진다

	-- 응답: (ok: boolean, code: string, current: string?). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code, current = pcall(Net.invokeServer, Names.Remote.SpawnSetChoice, choice)
	if not called then
		Log.warn(LOG_TAG, "스폰 위치 선택 요청 실패: %s", tostring(accepted))
	end

	s.pending = false
	if s.destroyed then
		return
	end
	local resolved = resultCode(called, accepted, code)
	s.result = { Code = resolved, At = serverNow() }
	-- 서버가 알려 준 현재 선택을 곧바로 반영한다(성공·실패 모두: 실패 응답도 '현재 선택' 을 돌려준다). 형식이 틀린 응답은 건드리지 않는다.
	local snapshot = s.snapshot
	if
		called
		and type(accepted) == "boolean"
		and Validate.string(code, nil, 1)
		and (current == nil or Validate.string(current, nil, 1))
		and snapshot ~= nil
	then
		snapshot.Current = current
	end
	scheduleResultClear(s)
	refreshView(s)
	if s.open then
		fetchSnapshot(s) -- 선택 결과(현재 선택·항모 목록)를 곧바로 다시 보여 준다
	end
end

-- 서버 알림(Spawn.ChoiceChanged): 서버가 선택을 지웠다(선택한 항모가 사라짐). 문구가 없는 사유는 무시한다.
local function onChoiceChanged(s: State, payload: any)
	if s.destroyed or type(payload) ~= "table" then
		return
	end
	local reason: any = (payload :: any).Reason
	local strings: any = s.config.Strings.SpawnChoice
	local notices: any = if type(strings) == "table" then strings.Notices else nil
	if type(reason) ~= "string" or type(notices) ~= "table" or type(notices[reason]) ~= "string" then
		return
	end
	s.notice = { Reason = reason, At = serverNow() }
	scheduleNoticeClear(s)
	if s.snapshot ~= nil then
		s.snapshot.Current = nil -- 서버가 기지로 되돌렸다
	end
	refreshView(s)
	if s.open then
		task.spawn(fetchSnapshot, s) -- 항모 목록도 다시 받는다
	end
end

local function onClosePressed(s: State)
	if s.destroyed then
		return
	end
	closeWindow(s)
	refreshView(s)
end

local function onOpenPressed(s: State)
	openWindow(s)
end

-- PC B 키: 창 열기/닫기. 처리된 입력(채팅·메뉴)·글자 입력 중이면 무시하고, 열기 버튼이 보일 때(군대·앉지 않음)만 동작한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if s.openKey == nil or input.KeyCode ~= s.openKey then
		return
	end
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then
		return
	end
	-- B는 보정 순회 화면이 열려 있는 동안 이전 모델에 쓴다.
	local playerGui = s.player:FindFirstChild("PlayerGui")
	local tools = if playerGui then playerGui:FindFirstChild("DevTools") else nil
	local tour = if tools then tools:FindFirstChild("CalibrationTour") else nil
	if tour and tour:IsA("GuiObject") and tour.Visible then
		return
	end
	if s.open then
		onClosePressed(s)
	else
		openWindow(s)
	end
end

----------------------------------------------------------------------
-- 캐릭터(좌석)
----------------------------------------------------------------------

-- 내 캐릭터가 바뀌었다(또는 처음): 그 Humanoid 의 좌석 변화를 지켜본다(앉으면 버튼을 숨긴다).
local function bindHumanoid(s: State, humanoid: Humanoid)
	s.characterJanitor:Add(humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
		requestRefresh(s)
	end))
	s.characterJanitor:Add(humanoid.Seated:Connect(function()
		requestRefresh(s)
	end))
end

local function bindCharacter(s: State)
	s.characterJanitor:Cleanup()
	local character = s.player.Character
	if character ~= nil then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			bindHumanoid(s, humanoid)
		else
			-- Humanoid 가 아직 복제 전일 수 있다: 별도 스레드에서 기다렸다가 연결한다(Init 은 대기 금지)
			task.spawn(function()
				local found = character:WaitForChild("Humanoid", s.waitTimeout)
				if found ~= nil and found:IsA("Humanoid") and not s.destroyed and s.player.Character == character then
					bindHumanoid(s, found)
					requestRefresh(s)
				end
			end)
		end
	end
	requestRefresh(s)
end

----------------------------------------------------------------------
-- 화면 크기
----------------------------------------------------------------------

-- 화면 크기·터치 여부를 View 에 알린다(실제 px. 배율로 나누는 것은 View 가 한다).
local function applyLayout(s: State)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local size = camera.ViewportSize
	s.mobile = isMobile()
	local view = s.view
	if view ~= nil then
		view:SetLayout({ w = size.X, h = size.Y }, s.mobile)
	end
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
local function setupView(s: State, playerGui: Instance)
	local view = SpawnChoiceView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.OpenPressed:Connect(function()
		onOpenPressed(s)
	end))
	s.janitor:Add(view.ClosePressed:Connect(function()
		onClosePressed(s)
	end))
	s.janitor:Add(view.SelectPressed:Connect(function(choice: any)
		onSelectPressed(s, choice)
	end))
	watchCamera(s)
	refreshView(s) -- 접속 직후: 진영을 고르기 전에는 열기 버튼이 보이지 않는다
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopPolling(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	s.view = nil
end

local SpawnChoiceController = {
	Name = "SpawnChoiceController",
	Priority = 75,
}

function SpawnChoiceController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "SpawnChoiceController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local carrierConfig: any = config.Carrier
	assert(
		type(carrierConfig) == "table"
			and type(carrierConfig.Client) == "table"
			and type(carrierConfig.SpawnChoice) == "table",
		"SpawnChoiceController: Config.Carrier.Client·SpawnChoice 가 없다"
	)
	local client: any = carrierConfig.Client

	-- 열기 키: KeyCode 이름 → Enum.KeyCode. 이름이 잘못되면 키 입력만 끄고(버튼은 그대로) 경고한다.
	local keyName: any = client.OpenKey
	local keyOk, keyCode = pcall(function()
		return (Enum.KeyCode :: any)[keyName]
	end)
	if not keyOk or keyCode == nil then
		Log.warn(LOG_TAG, "Config.Carrier.Client.OpenKey 가 KeyCode 이름이 아니다: %s", tostring(keyName))
		keyCode = nil
	end

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		config = config,
		carrierConfig = carrierConfig,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Carrier.Client"),
		pollSeconds = requiredSetting(client, "PollSeconds", "Config.Carrier.Client"),
		resultClearSeconds = requiredSetting(client, "ResultClearSeconds", "Config.Carrier.Client"),
		noticeSeconds = requiredSetting(client, "NoticeSeconds", "Config.Carrier.Client"),
		maxListed = requiredSetting(carrierConfig.SpawnChoice, "MaxListed", "Config.Carrier.SpawnChoice"),
		openKey = keyCode,
		view = nil,
		snapshot = nil,
		lastSeq = nil,
		pending = false,
		result = nil,
		resultToken = 0,
		notice = nil,
		noticeToken = 0,
		open = false,
		pollToken = 0,
		mobile = isMobile(),
		refreshQueued = false,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 입력(PC B 키). 열기 버튼·선택 버튼·닫기 버튼은 View 신호로 들어온다.
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))

	-- 내 진영·스폰 단계가 바뀔 때만 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			requestRefresh(s)
		end))
	end
	s.janitor:Add(player:GetPropertyChangedSignal("Character"):Connect(function()
		bindCharacter(s)
	end))
	s.janitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(s)
	end))
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	bindCharacter(s) -- 이미 캐릭터가 있다면(접속 직후 재시작 등) 지켜보기 시작한다

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupView(s, playerGui)
	end
end

-- 서버 알림 구독(별도 스레드: Net.* 는 서버가 리모트를 만들 때까지 기다릴 수 있다)
local function subscribeNotice(s: State)
	local ok, connection = pcall(Net.onClientEvent, Names.Remote.SpawnChoiceChanged, function(payload: any)
		onChoiceChanged(s, payload)
	end)
	if not ok then
		Log.error(LOG_TAG, "스폰 선택 알림을 구독하지 못했다: %s", tostring(connection))
		return
	end
	if s.destroyed then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

function SpawnChoiceController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	-- 서버 알림(Net.* 는 클라이언트에서 리모트가 나타날 때까지 대기하므로 Init 이 아니라 Start 에서 연결한다)
	task.spawn(subscribeNotice, s)

	if s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 스폰 선택 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupView(s, playerGui)
end

-- 시험·점검용 읽기 전용 접근
function SpawnChoiceController.getView(): SpawnChoiceView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function SpawnChoiceController.getState(): {
	Open: boolean,
	Pending: boolean,
	LastSeq: number?,
	Current: string?,
	Seated: boolean,
}?
	local s = state
	if s == nil then
		return nil
	end
	local snapshot = s.snapshot
	return {
		Open = s.open,
		Pending = s.pending,
		LastSeq = s.lastSeq,
		Current = if snapshot ~= nil then snapshot.Current else nil,
		Seated = isSeated(s.player),
	}
end

return SpawnChoiceController
