--!strict
-- [Roblox · 클라이언트] 진영 선택 컨트롤러 (Priority 50).
-- 하는 일: 서버가 확정한 값(내 Player Attribute + 인원 집계 스냅샷)을 모아 순수 규칙 FactionUiState.compute 로 화면 상태를 계산하고
--          View 에 그려 달라고 한다. 사용자가 고른 진영은 서버에 "요청"만 보내고, 화면은 서버 값이 돌아와야 바뀐다.
-- 하지 않는 일: 상한·가득 참 판정(서버가 한다. 비활성 버튼은 편의일 뿐이고 서버가 다시 검증한다), 표시 규칙(Logic/FactionUiState).
-- 외부에 공개하는 함수는 없다(다른 컨트롤러가 의존하지 않는다). 계약: docs/stages/stage-1.md §3.10.
--
-- 수명주기: Init 에서 화면(View)을 만들고 입력·Attribute 를 연결한다(대기 금지). Start 에서 서버와 동기화한다(대기 가능).
-- 갱신은 이벤트가 있을 때만 한다: Attribute/집계 변경은 같은 프레임 안에서 모아서 한 번만(task.defer),
-- 카운트다운이 보이는 동안에만 Heartbeat 로 매 프레임 갱신하고 끝나면 연결을 끊는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Factions = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local FactionRules = require(Shared:WaitForChild("Logic"):WaitForChild("FactionRules"))
local FactionUiState = require(Shared:WaitForChild("Logic"):WaitForChild("FactionUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local FactionSelectView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("FactionSelectView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모아서 정리한다
	config: any, -- 집계 Config
	strings: any, -- Config.Strings
	loadingText: string, -- 집계를 받기 전에 보여 줄 문구
	messageClearSeconds: number, -- 선택 결과 메시지를 지우는 시간
	waitTimeout: number, -- WaitForChild 대기 한도
	retrySeconds: number, -- 집계 조회 실패 뒤 재시도 간격
	view: FactionSelectView.View?,
	snapshot: FactionUiState.Snapshot?, -- 서버 인원 집계(아직 못 받았으면 nil)
	menuOpen: boolean, -- 사용자가 '진영 변경' 으로 패널을 연 상태
	busy: boolean, -- 선택 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	resultMessage: string, -- 마지막 선택 결과 메시지(일정 시간 뒤 비운다)
	messageToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	heartbeat: RBXScriptConnection?, -- 카운트다운이 보이는 동안만 연결
	destroyed: boolean,
}

local LOG_TAG = "FactionSelect"

-- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil) 클라이언트가 쓰는 코드. Config.Strings.SelectResult.Throttled 와 같은 이름.
local CODE_THROTTLED = "Throttled"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- Config.Ui.FactionSelect 의 수치(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(ui: any, key: string): number
	local value = ui[key]
	assert(
		Validate.number(value, 0),
		"FactionSelectController: Config.Ui.FactionSelect." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function lookupString(strings: any, section: string, key: string): string
	local group = if type(strings) == "table" then strings[section] else nil
	local value = if type(group) == "table" then group[key] else nil
	if type(value) == "string" then
		return value
	end
	return ""
end

-- 내 진영(Player Attribute). 진영 선택 전에는 서버가 설정하지 않으므로 nil.
local function readFaction(player: Player): string?
	local value = player:GetAttribute(Names.Attr.Faction)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

-- 내 스폰 단계(SpawnFlow.Phase 값). 서버가 아직 설정하지 않았으면 nil.
local function readPhase(player: Player): string?
	local value = player:GetAttribute(Names.Attr.SpawnPhase)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

-- 스폰 가능 시각(서버 시간). 값이 없거나 비정상이면 0(= 카운트다운 없음).
local function readSpawnAt(player: Player): number
	local value = player:GetAttribute(Names.Attr.SpawnAt)
	if Validate.finite(value) then
		return value :: number
	end
	return 0
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

-- 패널 아래 한 줄 메시지: 선택 결과가 있으면 그것, 없고 집계를 아직 못 받았으면 '불러오는 중', 아니면 비움
local function currentMessage(s: State): string
	if s.resultMessage ~= "" then
		return s.resultMessage
	end
	if s.snapshot == nil then
		return s.loadingText
	end
	return ""
end

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

-- 서버 값(Attribute·집계) + 로컬 상태(패널 열림)로 화면 상태를 계산해서 View 에 반영한다.
-- 카운트다운이 보이는 동안에만 Heartbeat 로 이 함수를 매 프레임 부른다(보이지 않으면 연결을 끊는다).
local function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local faction = readFaction(s.player)
	local viewModel = FactionUiState.compute({
		Registry = Factions,
		Strings = s.strings,
		Snapshot = s.snapshot,
		MyFaction = faction,
		Phase = readPhase(s.player),
		SpawnAt = readSpawnAt(s.player),
		Now = workspace:GetServerTimeNow(),
		MenuOpen = s.menuOpen,
	})
	view:Render(viewModel, faction == Names.Faction.Monster)
	view:SetMessage(currentMessage(s))

	if viewModel.CountdownVisible then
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

-- 같은 프레임에 여러 번 일어난 변경(Attribute 여러 개, 집계 등)을 한 번의 갱신으로 합친다.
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

----------------------------------------------------------------------
-- 서버 동기화
----------------------------------------------------------------------

-- 새로 받은 집계(응답이든 방송이든)를 Seq 규칙으로 합친다. 낡거나 형식이 틀린 값은 무시된다.
local function applySnapshot(s: State, incoming: any)
	local merged = FactionUiState.mergeSnapshot(s.snapshot, incoming)
	if merged ~= s.snapshot then
		s.snapshot = merged
		requestRefresh(s)
	end
end

-- 변경 방송 구독. 서버가 리모트를 만들 때까지 기다릴 수 있으므로(Net.event 는 나타날 때까지 대기) 별도 스레드에서 호출한다.
local function subscribeCounts(s: State)
	local ok, connection = pcall(Net.onClientEvent, Names.Remote.FactionCountsChanged, function(snapshot: any)
		applySnapshot(s, snapshot)
	end)
	if not ok then
		Log.error(LOG_TAG, "인원 변경 방송을 구독하지 못했다: %s", tostring(connection))
		return
	end
	if s.destroyed then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

-- 초기 집계 조회. 실패(호출 제한으로 응답 없음·통신 오류)하면 잠시 뒤 다시 시도한다.
-- 그 사이 방송이 먼저 와서 집계가 채워졌다면 재시도를 멈춘다(Seq 로 순서가 뒤바뀌어도 안전).
local function fetchSnapshot(s: State)
	local failures = 0
	while not s.destroyed and s.snapshot == nil do
		local ok, result = pcall(Net.invokeServer, Names.Remote.FactionGetState)
		if ok then
			applySnapshot(s, result)
		end
		if s.destroyed or s.snapshot ~= nil then
			return
		end
		failures += 1
		if failures == 1 then
			local reason = if not ok
				then tostring(result)
				elseif result == nil then "응답 없음"
				else "형식이 틀린 응답"
			Log.warn(
				LOG_TAG,
				"인원 집계를 받지 못했다(%s). %.1f초 뒤 다시 시도한다",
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

-- 진영 버튼. 서버에 요청만 보내고, 응답 코드를 메시지로 보여 준다. 화면(Attribute)은 서버 값이 오면 바뀐다.
local function onSelectRequested(s: State, faction: any)
	local view = s.view
	if view == nil or s.destroyed or s.busy or type(faction) ~= "string" then
		return
	end
	s.busy = true
	view:SetBusy(true)

	-- 응답: (ok: boolean, code: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code = pcall(Net.invokeServer, Names.Remote.FactionSelect, faction)
	if not called then
		Log.warn(LOG_TAG, "진영 선택 요청 실패: %s", tostring(accepted))
	end

	s.busy = false
	if s.destroyed then
		return
	end
	view:SetBusy(false)

	local result = CODE_THROTTLED -- nil·통신 오류는 "잠시 후 다시 시도하세요"
	if called and type(accepted) == "boolean" then
		if accepted then
			result = FactionRules.Code.Ok
		elseif Validate.string(code) then
			result = code :: string
		else
			result = FactionRules.Code.Invalid
		end
	end
	if result == FactionRules.Code.Ok then
		s.menuOpen = false -- 성공하면 패널을 닫는다(진영 Attribute 는 서버 값이 복제되면 바뀐다)
	end
	setResultMessage(s, FactionUiState.messageFor(s.strings, result))
end

local function onChangeRequested(s: State)
	if s.destroyed then
		return
	end
	s.menuOpen = true
	setResultMessage(s, "")
end

local function onCloseRequested(s: State)
	if s.destroyed then
		return
	end
	s.menuOpen = false
	setResultMessage(s, "")
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 입력을 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = FactionSelectView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.SelectRequested:Connect(function(faction: any)
		onSelectRequested(s, faction)
	end))
	s.janitor:Add(view.ChangeRequested:Connect(function()
		onChangeRequested(s)
	end))
	s.janitor:Add(view.CloseRequested:Connect(function()
		onCloseRequested(s)
	end))
	refresh(s) -- 접속 직후 진영 선택 화면이 바로 보이게(집계는 아직 '-' 이고 버튼은 잠겨 있다)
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

local FactionSelectController = {
	Name = "FactionSelectController",
	Priority = 50,
}

function FactionSelectController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "FactionSelectController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ui: any = config.Ui.FactionSelect

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		config = config,
		strings = config.Strings,
		loadingText = lookupString(config.Strings, "FactionSelect", "Loading"),
		messageClearSeconds = requiredSetting(ui, "MessageClearSeconds"),
		waitTimeout = requiredSetting(ui, "WaitForChildTimeout"),
		retrySeconds = requiredSetting(ui, "StateRetrySeconds"),
		view = nil,
		snapshot = nil,
		menuOpen = false,
		busy = false,
		resultMessage = "",
		messageToken = 0,
		refreshQueued = false,
		heartbeat = nil,
		destroyed = false,
	}
	state = s

	-- 내 진영·스폰 단계·스폰 시각이 바뀔 때만 다시 계산한다(Player Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase, Names.Attr.SpawnAt } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			requestRefresh(s)
		end))
	end
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupView(s, playerGui)
	end
end

function FactionSelectController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end

	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 진영 선택 화면을 만들 수 없다")
			return
		end
		if s.destroyed then
			return
		end
		setupView(s, playerGui)
	end

	-- 방송을 먼저 연결하고(이미 있는 리모트면 이 줄이 끝나기 전에 연결된다) 그다음 초기 집계를 조회한다.
	task.spawn(subscribeCounts, s)
	fetchSnapshot(s)
end

return FactionSelectController
