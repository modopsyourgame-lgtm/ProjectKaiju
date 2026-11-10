--!strict
-- [Roblox · 클라이언트] 괴수 선택 컨트롤러 (Priority 63).
-- 하는 일: 서버가 보내는 선택 상태(Monster.State: Selected·PickEndsAt) + 내 진영(Player Attribute) + 해금(DataController 프로필 보기)을 모아
--          순수 규칙 MonsterSelectState.compute 로 화면 상태를 계산하고 View(MonsterSelectView)에 그려 달라고 한다.
--          괴수 진영이 되면 선택 창이 자동으로 뜨고(스폰 전 대기 창), 위쪽 가운데 '괴수 선택' 버튼으로 다시 열 수 있다.
--          카드를 누르면 로컬 강조(Pending)만 하고, 확인을 누르면 서버에 Monster.Select(괴수 ID 문자열 하나)를 보낸다.
-- 하지 않는 일: 해금·진영 판정과 선택 확정(서버 MonsterService 가 한다. 비활성 카드는 편의일 뿐이다), 표시 규칙(Logic/MonsterSelectState).
--          클라이언트는 선택 결과를 신뢰하지 않고 표시만 한다: 화면의 "현재 선택" 은 서버 스냅샷(Selected)이다.
-- 외부에 공개하는 함수는 없다(시험용 getView 만). 계약: docs/stages/stage-5a.md §3.9, §6.
--
-- 수명주기: Init 에서 View 를 만들고 입력·Attribute·프로필 시그널을 연결한다(대기 금지).
--          Start 맨 앞에서 Monster.State 리스너를 연결하고(Net.* 는 클라이언트에서 리모트가 나타날 때까지 대기하므로 Init 이 아니라 Start 에서, 별도 스레드로),
--          PlayerGui 가 아직 없으면 기다려서 View 를 만들고, 첫 상태를 받을 때까지 StateRetrySeconds 간격으로 Monster.GetState 를 재시도한다.
-- 갱신은 이벤트가 있을 때만 한다: 스냅샷·Attribute·프로필 변경은 같은 프레임 안에서 모아서 한 번만(task.defer).
-- 카운트다운은 대기 창이 보이는 동안에만 Heartbeat 로 매 프레임 갱신하고 끝나면 연결을 끊는다(Heartbeat 연결은 이 컨트롤러에 최대 하나).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local UnlockCatalog = require(Shared:WaitForChild("UnlockCatalog"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local MonsterSelectView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("MonsterSelectView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 서버가 보낸 선택 상태(Monster.State / Monster.GetState 응답)
type Snapshot = {
	Seq: number,
	Selected: string,
	PickEndsAt: number,
	ServerTime: number,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모아서 정리한다
	config: any, -- 집계 Config
	strings: any, -- Config.Strings
	data: any, -- DataController (getProfile 만 쓴다. 없으면 nil = 기본 해금만 해금으로 본다)
	messageClearSeconds: number, -- 결과 메시지를 지우는 시간
	waitTimeout: number, -- WaitForChild 대기 한도
	retrySeconds: number, -- 상태 조회 실패 뒤 재시도 간격
	view: MonsterSelectView.View?,
	snapshot: Snapshot?, -- 채택한 가장 새로운 서버 상태(아직 못 받았으면 nil)
	pending: string?, -- 카드를 눌러 로컬로 강조한 괴수(확인 전)
	open: boolean, -- 사용자가 '괴수 선택' 으로 연 상태
	busy: boolean, -- 선택 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	resultMessage: string, -- 마지막 선택 결과 메시지(일정 시간 뒤 비운다)
	messageToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	heartbeat: RBXScriptConnection?, -- 카운트다운이 보이는 동안만 연결
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "MonsterSelect"

-- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil)나 통신 오류일 때 클라이언트가 쓰는 코드. Config.Strings.Monster.Result.Throttled 와 같은 이름.
local CODE_THROTTLED = "Throttled"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- Config.Ui.MonsterSelect 의 수치(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(ui: any, key: string): number
	local value = ui[key]
	assert(
		Validate.number(value, 0),
		"MonsterSelectController: Config.Ui.MonsterSelect." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

-- 내 진영(Player Attribute). 진영 선택 전에는 서버가 설정하지 않으므로 nil.
local function readFaction(player: Player): string?
	local value = player:GetAttribute(Names.Attr.Faction)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 서버가 보낸 값이 스냅샷 형식이면 복사본, 아니면 nil.
local function cleanSnapshot(raw: any): Snapshot?
	if type(raw) ~= "table" then
		return nil
	end
	local fields = raw :: { [string]: any }
	if
		not Validate.finite(fields.Seq)
		or not Validate.string(fields.Selected, nil, 1)
		or not Validate.number(fields.PickEndsAt, 0)
		or not Validate.finite(fields.ServerTime)
	then
		return nil
	end
	return {
		Seq = fields.Seq,
		Selected = fields.Selected,
		PickEndsAt = fields.PickEndsAt,
		ServerTime = fields.ServerTime,
	}
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

-- 화면 상태 입력: 서버 값(스냅샷·내 진영·해금) + 로컬 상태(Pending·Open).
local function currentInput(s: State, now: number): MonsterSelectState.Input
	local snapshot = s.snapshot
	local profile: any = if s.data ~= nil then s.data.getProfile() else nil
	return {
		Catalog = UnlockCatalog :: any,
		Strings = s.strings,
		MonsterFaction = Names.Faction.Monster,
		MyFaction = readFaction(s.player),
		Unlocked = if profile ~= nil then profile.Unlocked else nil,
		Selected = if snapshot ~= nil then snapshot.Selected else nil,
		Pending = s.pending,
		PickEndsAt = if snapshot ~= nil then snapshot.PickEndsAt else nil,
		Now = now,
		Open = s.open,
	}
end

-- 패널 아래 한 줄 메시지: 선택 결과가 있으면 그것, 없고 상태를 아직 못 받았으면 '불러오는 중', 아니면 비움
local function currentMessage(s: State, viewModel: MonsterSelectState.ViewModel): string
	if s.resultMessage ~= "" then
		return s.resultMessage
	end
	if viewModel.Visible and viewModel.Loading then
		local loading = s.strings.Monster.Loading
		return if type(loading) == "string" then loading else ""
	end
	return ""
end

-- 서버 값 + 로컬 상태로 화면 상태를 계산해서 View 에 반영한다.
-- 대기 창(카운트다운)이 보이는 동안에만 Heartbeat 로 이 함수를 매 프레임 부른다(보이지 않으면 연결을 끊는다).
local function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local input = currentInput(s, serverNow())
	if input.MyFaction ~= Names.Faction.Monster and (s.open or s.pending ~= nil) then
		-- 괴수 진영이 아니면 열린 창도 로컬 강조도 있을 수 없다(진영을 바꾸면 처음부터)
		s.open = false
		s.pending = nil
		input.Open = false
		input.Pending = nil
	end
	local viewModel = MonsterSelectState.compute(input)
	view:Render(viewModel)
	view:SetMessage(currentMessage(s, viewModel))

	if viewModel.Holding then
		if s.heartbeat == nil then
			s.heartbeat = RunService.Heartbeat:Connect(function()
				-- 계산 중 오류가 나도 매 프레임 오류가 쏟아지지 않게, 한 번 기록하고 멈춘다.
				local ok, err = pcall(refresh, s)
				if not ok then
					stopTicking(s)
					Log.error(LOG_TAG, "카운트다운 갱신 오류: %s", tostring(err))
				end
			end)
		end
	else
		stopTicking(s)
	end
end

-- 같은 프레임에 여러 번 일어난 변경(스냅샷, Attribute, 프로필 등)을 한 번의 갱신으로 합친다.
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

-- 선택 결과 메시지를 보여 주고 MessageClearSeconds 뒤에 지운다(빈 문자열이면 바로 지운다).
local function setResultMessage(s: State, text: string)
	s.messageToken += 1
	s.resultMessage = text
	refresh(s)
	if text == "" then
		return
	end
	local token = s.messageToken
	task.delay(s.messageClearSeconds, function()
		-- 그 사이 새 메시지가 나왔거나 정리됐다면 낡은 예약이므로 무시한다
		if s.destroyed or s.messageToken ~= token then
			return
		end
		s.resultMessage = ""
		refresh(s)
	end)
end

-- 화면 크기를 View 에 알린다(실제 px. 배율로 나누는 것은 View 가 한다).
local function applyLayout(s: State)
	local view = s.view
	local camera = workspace.CurrentCamera
	if view == nil or camera == nil then
		return
	end
	local size = camera.ViewportSize
	view:SetLayout({ w = size.X, h = size.Y })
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
-- 서버 동기화
----------------------------------------------------------------------

-- 새로 받은 스냅샷(응답이든 푸시든)을 Seq 규칙으로 채택한다. 형식이 틀리거나 낡은(Seq 가 같거나 작은) 값은 무시한다. 채택했으면 true.
local function adopt(s: State, raw: any): boolean
	local snapshot = cleanSnapshot(raw)
	if snapshot == nil or s.destroyed then
		return false
	end
	if s.snapshot ~= nil and snapshot.Seq <= s.snapshot.Seq then
		return false
	end
	s.snapshot = snapshot
	if s.pending == snapshot.Selected then
		s.pending = nil -- 서버가 확정한 선택과 같아졌다: 로컬 강조는 더 필요 없다
	end
	requestRefresh(s)
	return true
end

-- 상태 푸시 구독. 서버가 리모트를 만들 때까지 기다릴 수 있으므로(Net.* 는 나타날 때까지 대기) 별도 스레드에서 호출한다.
local function subscribeState(s: State)
	local ok, connection = pcall(Net.onClientEvent, Names.Remote.MonsterState, function(snapshot: any)
		adopt(s, snapshot)
	end)
	if not ok then
		Log.error(LOG_TAG, "괴수 선택 상태 이벤트를 구독하지 못했다: %s", tostring(connection))
		return
	end
	if s.destroyed then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

-- 첫 상태 조회. 서버가 아직 준비 전이거나(nil) 호출 제한·통신 오류면 StateRetrySeconds 간격으로 다시 묻는다.
-- 그 사이 푸시가 먼저 와서 상태가 채워졌다면 재시도를 멈춘다(Seq 로 순서가 뒤바뀌어도 안전).
local function fetchState(s: State)
	local failures = 0
	while not s.destroyed and s.snapshot == nil do
		local ok, result = pcall(Net.invokeServer, Names.Remote.MonsterGetState)
		if ok then
			adopt(s, result)
		end
		if s.destroyed or s.snapshot ~= nil then
			return
		end
		failures += 1
		if failures == 1 then
			local reason = if not ok
				then tostring(result)
				elseif result == nil then "응답 없음(아직 준비 전이거나 호출 제한)"
				else "형식이 틀린 응답"
			Log.warn(
				LOG_TAG,
				"괴수 선택 상태를 받지 못했다(%s). %.1f초 뒤 다시 시도한다",
				reason,
				s.retrySeconds
			)
		end
		task.wait(s.retrySeconds)
	end
end

----------------------------------------------------------------------
-- 사용자 입력
----------------------------------------------------------------------

-- 카드: 서버에 보내지 않고 로컬로만 강조한다(확인을 눌러야 서버에 간다). 누를 수 없는 카드(잠김·상태 전)는 무시.
local function onCardPressed(s: State, monsterId: any)
	if s.destroyed or type(monsterId) ~= "string" then
		return
	end
	local viewModel = MonsterSelectState.compute(currentInput(s, serverNow()))
	for _, card in viewModel.Cards do
		if card.MonsterId == monsterId then
			if not card.Enabled then
				return
			end
			local snapshot = s.snapshot
			-- 서버가 확정한 선택을 다시 누르면 강조를 풀고 그 선택으로 돌아간다
			s.pending = if snapshot ~= nil and snapshot.Selected == monsterId then nil else monsterId
			setResultMessage(s, "")
			return
		end
	end
end

-- 서버 응답 (ok: boolean, code: string) → 결과 코드. nil(호출 제한)·통신 오류·형식 불량은 코드로 바꾼다.
local function resultCode(called: boolean, accepted: any, code: any): string
	if not called or type(accepted) ~= "boolean" then
		return CODE_THROTTLED -- 응답 없음·통신 오류는 "잠시 후 다시 시도하세요"
	end
	if Validate.string(code, nil, 1) then
		return code :: string
	end
	return if accepted then MonsterSelectState.Code.Ok else MonsterSelectState.Code.Invalid
end

-- 확인: 서버에 괴수 ID 문자열 하나만 보낸다(진영·해금·가격은 서버가 읽는다). 응답을 기다리는 동안 다시 누를 수 없다.
local function onConfirmPressed(s: State)
	if s.destroyed or s.busy then
		return
	end
	local confirmId = MonsterSelectState.compute(currentInput(s, serverNow())).ConfirmMonsterId
	if confirmId == nil then
		return
	end
	s.busy = true

	-- 응답: (ok: boolean, code: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code = pcall(Net.invokeServer, Names.Remote.MonsterSelect, confirmId)
	if not called then
		Log.warn(LOG_TAG, "괴수 선택 요청 실패: %s", tostring(accepted))
	end

	s.busy = false
	if s.destroyed then
		return
	end
	local result = resultCode(called, accepted, code)
	if called and accepted == true then
		s.open = false -- 성공하면 창을 닫는다(대기 창은 서버가 확정 상태를 보내면 닫힌다)
		s.pending = nil
	end
	setResultMessage(s, MonsterSelectState.resultMessage(s.strings, result))
end

local function onOpenPressed(s: State)
	if s.destroyed or readFaction(s.player) ~= Names.Faction.Monster then
		return
	end
	s.open = true
	s.pending = nil
	setResultMessage(s, "")
end

local function onClosePressed(s: State)
	if s.destroyed then
		return
	end
	s.open = false
	s.pending = nil
	setResultMessage(s, "")
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 입력을 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = MonsterSelectView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.CardPressed:Connect(function(monsterId: any)
		onCardPressed(s, monsterId)
	end))
	s.janitor:Add(view.ConfirmPressed:Connect(function()
		onConfirmPressed(s)
	end))
	s.janitor:Add(view.ClosePressed:Connect(function()
		onClosePressed(s)
	end))
	s.janitor:Add(view.OpenPressed:Connect(function()
		onOpenPressed(s)
	end))
	s.janitor:Add(function()
		local connection = s.cameraConnection
		if connection ~= nil then
			connection:Disconnect()
			s.cameraConnection = nil
		end
	end)
	watchCamera(s)
	refresh(s) -- 접속 직후: 진영을 고르기 전에는 아무것도 보이지 않는다
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopTicking(s)
	s.janitor:Cleanup()
	s.view = nil
end

local MonsterSelectController = {
	Name = "MonsterSelectController",
	Priority = 63,
}

function MonsterSelectController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "MonsterSelectController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ui: any = config.Ui.MonsterSelect

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		config = config,
		strings = config.Strings,
		data = ctx.Controllers.DataController,
		messageClearSeconds = requiredSetting(ui, "MessageClearSeconds"),
		waitTimeout = requiredSetting(ui, "WaitForChildTimeout"),
		retrySeconds = requiredSetting(ui, "StateRetrySeconds"),
		view = nil,
		snapshot = nil,
		pending = nil,
		open = false,
		busy = false,
		resultMessage = "",
		messageToken = 0,
		refreshQueued = false,
		heartbeat = nil,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 내 진영이 바뀔 때, 새 프로필 보기(해금)가 채택될 때만 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
		requestRefresh(s)
	end))
	if s.data ~= nil then
		s.janitor:Add(s.data.ProfileChanged:Connect(function()
			requestRefresh(s)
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
		setupView(s, playerGui)
	end
end

function MonsterSelectController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end

	-- 상태 푸시 리스너를 맨 앞에서 연결한다(이미 있는 리모트면 이 줄이 끝나기 전에 연결된다. 없으면 별도 스레드가 나타날 때까지 기다린다).
	task.spawn(subscribeState, s)

	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 괴수 선택 화면을 만들 수 없다")
		elseif not s.destroyed then
			setupView(s, playerGui)
		end
	end
	fetchState(s)
end

-- 시험·점검용 읽기 전용 접근
function MonsterSelectController.getView(): MonsterSelectView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

return MonsterSelectController
