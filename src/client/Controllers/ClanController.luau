--!strict
-- [Roblox · 클라이언트] 클랜 화면 컨트롤러 (Priority 62).
-- 하는 일: 서버가 "본인에게만" 보내 주는 클랜 상태(ClientState: 진영별 슬롯·이 서버의 클랜 목록)를 받아 보관하고(Seq 가 더 큰 것만 채택),
--          내 진영(Player Attribute)과 합쳐 순수 규칙 ClanUiState.compute 로 화면 상태를 계산해 View(ClanView)에 그려 달라고 한다.
--          만들기·가입·탈퇴·삭제·채널 버튼은 서버에 "요청"만 보내고, 화면은 서버 값(ClanStateChanged)이 돌아와야 바뀐다.
-- 하지 않는 일: 이름·권한·인원 판정(서버가 한다. 비활성 버튼은 편의일 뿐이고 서버가 다시 검증한다), 표시 규칙(Logic/ClanUiState).
-- 클라이언트가 서버에 보내는 값은 진영 문자열과 이름·클랜 ID·채널 ID 문자열뿐이다(UserId·클랜장 여부는 보내지 않는다).
-- 이름 입력은 버튼을 눌렀을 때만 서버로 간다(타자마다 보내지 않는다). 입력 칸의 글자는 버튼 활성화 계산에만 쓴다.
-- 외부에 공개하는 함수는 없다(다른 컨트롤러가 의존하지 않는다). 계약: docs/stages/stage-2b.md §3.8, §6.
--
-- 수명주기: Init 에서 View 를 만들고 입력·Attribute 를 연결한다(대기 금지). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
--          Start 에서 ClanStateChanged 이벤트를 먼저 구독하고 ClanGetState 로 조회한다(서버가 아직 로드 전이면 nil → 재시도).
-- 갱신은 이벤트가 있을 때만 한다: 상태·Attribute·입력 변경은 같은 프레임 안에서 모아서 한 번만(task.defer). 매 프레임 갱신은 없다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local ClanState = require(Shared:WaitForChild("Logic"):WaitForChild("ClanState"))
local ClanUiState = require(Shared:WaitForChild("Logic"):WaitForChild("ClanUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local ClanView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("ClanView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모아서 정리한다
	config: any, -- 집계 Config
	factions: { string }, -- 탭 순서(사양 순서: 민간인 / 군대 / 괴수)
	messageClearSeconds: number, -- 결과 메시지를 지우는 시간
	confirmSeconds: number, -- 삭제 확인 단계를 유지하는 시간
	retrySeconds: number, -- 상태 조회 실패 뒤 재시도 간격
	waitTimeout: number, -- WaitForChild 대기 한도
	view: ClanView.View?,
	clanState: ClanState.ClientState?, -- 채택한 가장 새로운 상태(아직 못 받았으면 nil)
	open: boolean, -- 패널이 열려 있다
	selected: string?, -- 사용자가 고른 탭(nil = 현재 진영을 따라간다)
	confirmingDelete: boolean, -- 삭제 버튼이 확인 단계
	confirmToken: number, -- 낡은 '확인 단계 해제' 예약을 무시하기 위한 번호
	busy: boolean, -- 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	messageToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	inputs: { [string]: string }, -- 입력 칸 종류("Create"/"Join"/"Channel") → 현재 글자
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	destroyed: boolean,
}

local LOG_TAG = "Clan"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- 내 진영(Player Attribute). 진영 선택 전에는 서버가 설정하지 않으므로 nil.
local function readFaction(player: Player): string?
	local value = player:GetAttribute(Names.Attr.Faction)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

-- Config.Ui.Clan 의 수치(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(ui: any, key: string): number
	local value = ui[key]
	assert(
		Validate.number(value, 0),
		"ClanController: Config.Ui.Clan." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

-- 지금 보고 있는 진영(탭). 사용자가 고른 탭이 없으면 현재 진영, 그것도 없으면 첫 탭.
local function selectedFaction(s: State): string
	return ClanUiState.resolveSelected(s.factions, readFaction(s.player), s.selected)
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

-- 상태 + 내 진영 + 입력으로 화면 상태를 계산해서 View 에 반영한다. 진영을 고르기 전에는 열기 버튼을 숨긴다(그때는 진영 선택 화면이 덮고 있다).
local function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local faction = readFaction(s.player)
	local viewModel = ClanUiState.compute({
		Strings = s.config.Strings,
		Cfg = s.config.Clan,
		State = s.clanState,
		Factions = s.factions,
		CurrentFaction = faction,
		SelectedFaction = s.selected,
		ConfirmingDelete = s.confirmingDelete,
		Busy = s.busy,
		CreateInput = s.inputs[ClanView.KIND_CREATE] or "",
		JoinInput = s.inputs[ClanView.KIND_JOIN] or "",
		ChannelInput = s.inputs[ClanView.KIND_CHANNEL] or "",
	})
	local hasFaction = faction ~= nil
	if not hasFaction and s.open then
		s.open = false -- 진영이 없는데 패널이 열려 있을 수는 없다
	end
	view:Render(viewModel)
	view:SetOpenButtonVisible(hasFaction)
	view:SetOpen(s.open)
end

-- 같은 프레임에 여러 번 일어난 변경(상태, Attribute, 입력 등)을 한 번의 갱신으로 합친다.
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

-- 결과 메시지를 보여 주고 MessageClearSeconds 뒤에 지운다(빈 문자열이면 바로 지운다).
local function setResultMessage(s: State, text: string)
	s.messageToken += 1
	local view = s.view
	if view ~= nil then
		view:SetMessage(text)
	end
	if text == "" then
		return
	end
	local token = s.messageToken
	task.delay(s.messageClearSeconds, function()
		-- 그 사이 새 메시지가 나왔거나 정리됐다면 낡은 예약이므로 무시한다
		if s.destroyed or s.messageToken ~= token then
			return
		end
		local current = s.view
		if current ~= nil then
			current:SetMessage("")
		end
	end)
end

-- 삭제 확인 단계를 켜거나 끈다. 켜면 ConfirmSeconds 뒤에 저절로 꺼진다(낡은 예약은 번호로 무시).
local function setConfirmingDelete(s: State, confirming: boolean)
	s.confirmToken += 1
	s.confirmingDelete = confirming
	if confirming then
		local token = s.confirmToken
		task.delay(s.confirmSeconds, function()
			if s.destroyed or s.confirmToken ~= token or not s.confirmingDelete then
				return
			end
			s.confirmingDelete = false
			requestRefresh(s)
		end)
	end
	requestRefresh(s)
end

----------------------------------------------------------------------
-- 서버 상태 수신
----------------------------------------------------------------------

-- 새로 받은 상태(조회 응답이든 이벤트든)를 Seq 규칙으로 합친다. 낡거나 형식이 틀린 값은 무시된다(mergeClientState 가 current 를 그대로 돌려준다).
local function adopt(s: State, incoming: any)
	if s.destroyed then
		return
	end
	local merged = ClanState.mergeClientState(s.clanState, incoming)
	if merged ~= s.clanState then
		s.clanState = merged
		requestRefresh(s)
	end
end

-- 변경 이벤트 구독. 서버가 리모트를 만들 때까지 기다릴 수 있으므로(Net.event 는 나타날 때까지 대기) 별도 스레드에서 호출한다.
local function subscribe(s: State)
	local ok, connection = pcall(Net.onClientEvent, Names.Remote.ClanStateChanged, function(incoming: any)
		adopt(s, incoming)
	end)
	if not ok then
		Log.error(LOG_TAG, "클랜 상태 이벤트를 구독하지 못했다: %s", tostring(connection))
		return
	end
	if s.destroyed then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

-- 최초 조회. 서버가 아직 프로필을 불러오지 못했거나(nil) 호출 제한으로 응답하지 않거나 통신 오류면 잠시 뒤 다시 시도한다.
-- 그 사이 이벤트가 먼저 와서 값이 채워졌다면 재시도를 멈춘다.
local function fetch(s: State)
	local failures = 0
	while not s.destroyed and s.clanState == nil do
		local ok, result = pcall(Net.invokeServer, Names.Remote.ClanGetState)
		if ok then
			adopt(s, result)
		end
		if s.destroyed or s.clanState ~= nil then
			return
		end
		failures += 1
		if failures == 1 then
			local reason = if not ok
				then tostring(result)
				elseif result == nil then "응답 없음(아직 불러오는 중이거나 호출 제한)"
				else "형식이 틀린 응답"
			Log.warn(
				LOG_TAG,
				"클랜 상태를 받지 못했다(%s). %.1f초 뒤 다시 시도한다",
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

-- 서버 응답 (ok: boolean, code: string) → 결과 코드. nil(호출 제한)·통신 오류·형식 불량은 코드로 바꾼다.
local function resultCode(called: boolean, accepted: any, code: any): string
	if not called or type(accepted) ~= "boolean" then
		return ClanUiState.THROTTLED -- 응답 없음·통신 오류는 "잠시 후 다시 시도하세요"
	end
	if Validate.string(code, nil, 1) then
		return code :: string
	end
	if accepted then
		return "Ok"
	end
	return "Invalid"
end

-- 요청 하나. 서버에 요청만 보내고(문자열 인자만), 응답 코드를 메시지로 보여 준다. 응답을 기다리는 동안 모든 버튼이 잠긴다.
-- 화면(슬롯·목록)은 서버가 보내는 상태(ClanStateChanged)가 오면 바뀐다. 성공하면 clearKinds 의 입력 칸을 비운다.
local function sendRequest(s: State, remote: string, clearKinds: { string }, ...: string)
	local view = s.view
	if view == nil or s.destroyed or s.busy then
		return
	end
	s.busy = true
	view:SetBusy(true)
	requestRefresh(s)

	-- 응답: (ok: boolean, code: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code = pcall(Net.invokeServer, remote, ...)
	if not called then
		Log.warn(LOG_TAG, "요청 실패(%s): %s", remote, tostring(accepted))
	end

	s.busy = false
	if s.destroyed then
		return
	end
	view:SetBusy(false)
	if called and accepted == true then
		for _, kind in clearKinds do
			view:SetInputText(kind, "")
		end
	end
	requestRefresh(s)
	setResultMessage(s, ClanUiState.messageFor(s.config.Strings, resultCode(called, accepted, code)))
end

local function onCreateRequested(s: State, name: any)
	if type(name) ~= "string" or ClanUiState.isBlank(name) then
		return
	end
	sendRequest(s, Names.Remote.ClanCreate, { ClanView.KIND_CREATE }, selectedFaction(s), name :: string)
end

local function onJoinByNameRequested(s: State, name: any)
	if type(name) ~= "string" or ClanUiState.isBlank(name) then
		return
	end
	sendRequest(s, Names.Remote.ClanJoinByName, { ClanView.KIND_JOIN }, selectedFaction(s), name :: string)
end

local function onJoinRequested(s: State, clanId: any)
	if type(clanId) ~= "string" then
		return
	end
	sendRequest(s, Names.Remote.ClanJoin, {}, selectedFaction(s), clanId :: string)
end

local function onLeaveRequested(s: State)
	setConfirmingDelete(s, false)
	sendRequest(s, Names.Remote.ClanLeave, {}, selectedFaction(s))
end

-- 삭제 버튼: 첫 누름은 확인 단계로 바꾸기만 하고, 확인 단계에서의 두 번째 누름이 요청을 보낸다.
local function onDeleteRequested(s: State)
	if s.destroyed or s.busy then
		return
	end
	if not s.confirmingDelete then
		setConfirmingDelete(s, true)
		return
	end
	setConfirmingDelete(s, false)
	sendRequest(s, Names.Remote.ClanDelete, {}, selectedFaction(s))
end

local function onAddChannelRequested(s: State, name: any)
	if type(name) ~= "string" or ClanUiState.isBlank(name) then
		return
	end
	sendRequest(s, Names.Remote.ClanAddChannel, { ClanView.KIND_CHANNEL }, selectedFaction(s), name :: string)
end

local function onRemoveChannelRequested(s: State, channelId: any)
	if type(channelId) ~= "string" then
		return
	end
	sendRequest(s, Names.Remote.ClanRemoveChannel, {}, selectedFaction(s), channelId :: string)
end

local function onTabSelected(s: State, faction: any)
	if s.destroyed or type(faction) ~= "string" or table.find(s.factions, faction) == nil then
		return
	end
	s.selected = faction
	setConfirmingDelete(s, false)
	setResultMessage(s, "")
	requestRefresh(s)
end

-- 입력 칸의 글자가 바뀌었다(서버로 보내지 않는다. 버튼 활성화 계산에만 쓴다).
local function onInputChanged(s: State, kind: any, text: any)
	if s.destroyed or type(kind) ~= "string" or type(text) ~= "string" then
		return
	end
	if kind ~= ClanView.KIND_CREATE and kind ~= ClanView.KIND_JOIN and kind ~= ClanView.KIND_CHANNEL then
		return
	end
	s.inputs[kind] = text
	requestRefresh(s)
end

local function onOpenRequested(s: State)
	if s.destroyed or readFaction(s.player) == nil then
		return
	end
	s.open = true
	s.selected = nil -- 열 때마다 현재 진영의 탭에서 시작한다
	setConfirmingDelete(s, false)
	setResultMessage(s, "")
	refresh(s)
end

local function onCloseRequested(s: State)
	if s.destroyed then
		return
	end
	s.open = false
	setConfirmingDelete(s, false)
	setResultMessage(s, "")
	refresh(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 입력을 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = ClanView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.OpenRequested:Connect(function()
		onOpenRequested(s)
	end))
	s.janitor:Add(view.CloseRequested:Connect(function()
		onCloseRequested(s)
	end))
	s.janitor:Add(view.TabSelected:Connect(function(faction: any)
		onTabSelected(s, faction)
	end))
	s.janitor:Add(view.CreateRequested:Connect(function(name: any)
		onCreateRequested(s, name)
	end))
	s.janitor:Add(view.JoinByNameRequested:Connect(function(name: any)
		onJoinByNameRequested(s, name)
	end))
	s.janitor:Add(view.JoinRequested:Connect(function(clanId: any)
		onJoinRequested(s, clanId)
	end))
	s.janitor:Add(view.LeaveRequested:Connect(function()
		onLeaveRequested(s)
	end))
	s.janitor:Add(view.DeleteRequested:Connect(function()
		onDeleteRequested(s)
	end))
	s.janitor:Add(view.AddChannelRequested:Connect(function(name: any)
		onAddChannelRequested(s, name)
	end))
	s.janitor:Add(view.RemoveChannelRequested:Connect(function(channelId: any)
		onRemoveChannelRequested(s, channelId)
	end))
	s.janitor:Add(view.InputChanged:Connect(function(kind: any, text: any)
		onInputChanged(s, kind, text)
	end))
	refresh(s) -- 접속 직후: 불러오는 중(상태를 받으면 requestRefresh 가 다시 그린다)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	s.janitor:Cleanup()
	s.view = nil
end

local ClanController = {
	Name = "ClanController",
	Priority = 62,
}

function ClanController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "ClanController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ui: any = config.Ui.Clan

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		config = config,
		-- 탭 순서는 사양 문장 순서(민간인 클랜 / 군대 클랜 / 괴수 클랜)
		factions = { Names.Faction.Civilian, Names.Faction.Military, Names.Faction.Monster },
		messageClearSeconds = requiredSetting(ui, "MessageClearSeconds"),
		confirmSeconds = requiredSetting(ui, "ConfirmSeconds"),
		retrySeconds = requiredSetting(ui, "StateRetrySeconds"),
		waitTimeout = requiredSetting(ui, "WaitForChildTimeout"),
		view = nil,
		clanState = nil,
		open = false,
		selected = nil,
		confirmingDelete = false,
		confirmToken = 0,
		busy = false,
		messageToken = 0,
		inputs = {},
		refreshQueued = false,
		destroyed = false,
	}
	state = s

	-- 내 진영이 바뀔 때 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	-- 삭제 확인 단계는 "그때 보던 진영의 클랜"에 대한 것이므로, 탭을 고르지 않아 보는 탭이 진영을 따라가는 경우를 포함해 진영이 바뀌면 확인을 푼다
	-- (확인하지 않은 다른 진영의 클랜 삭제 요청이 한 번 누름으로 나가지 않게).
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
		if s.confirmingDelete then
			setConfirmingDelete(s, false) -- 안에서 requestRefresh 도 한다
		end
		requestRefresh(s)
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

function ClanController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 클랜 화면을 만들 수 없다")
			return
		end
		if s.destroyed then
			return
		end
		setupView(s, playerGui)
	end
	-- 이벤트를 먼저 연결하고(이미 있는 리모트면 이 줄이 끝나기 전에 연결된다) 그다음 조회한다.
	task.spawn(subscribe, s)
	fetch(s)
end

return ClanController
