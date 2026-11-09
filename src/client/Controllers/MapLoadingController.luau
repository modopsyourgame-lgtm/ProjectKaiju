--!strict
-- [Roblox · 클라이언트] 맵 생성 중 문구 컨트롤러 (Priority 55).
-- 하는 일: 서버가 Workspace Attribute 로 알리는 맵 생성 상태(MapProgress 0~1 · MapReady · MapFailed)를 읽어, 순수 규칙 MapLoadingState.compute 로
--          화면 상태를 계산하고 MapLoadingView 에 그려 달라고 한다. 값은 표시 전용이다(클라이언트가 확정하는 것은 없고, 서버로 보내는 요청도 없다).
-- 갱신은 Attribute 가 바뀔 때만 한다(같은 프레임의 변경은 task.defer 로 한 번에 합친다). 매 프레임 갱신·Heartbeat 연결은 없다.
-- 완료·실패 뒤 문구를 숨기는 것은 task.delay 한 번이다(그 시각에 다시 계산하면 규칙이 숨김으로 바꾼다).
-- 외부에 공개하는 함수는 없다(다른 컨트롤러가 의존하지 않는다). 계약: docs/stages/stage-3b.md §3.9, 리모트 프로토콜 §6.
--
-- 수명주기: Init 에서 View 를 만들고 Attribute 를 구독한다(대기 금지). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local MapLoadingView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("MapLoadingView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View·예약을 모아서 정리한다
	ui: any, -- Config.Ui.MapLoading
	strings: any, -- Config.Strings.MapLoading
	config: any, -- 집계 Config
	waitTimeout: number, -- WaitForChild 대기 한도
	failedShowSeconds: number, -- 실패 안내를 보여 주는 시간(초)
	readyHideDelay: number, -- 준비 완료 뒤 숨기기까지의 지연(초)
	view: MapLoadingView.View?,
	shownPercent: number, -- 지금까지 화면에 보인 퍼센트(줄어들지 않게 compute 에 넘긴다)
	doneAt: number?, -- 완료(MapReady)나 실패(MapFailed)를 처음 본 서버 시각. 아직 아니면 nil
	hideTimer: thread?, -- 숨김 시각에 다시 계산하려고 예약한 task.delay(하나만 둔다)
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	destroyed: boolean,
}

local LOG_TAG = "MapLoading"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function readInput(doneAt: number?, now: number): MapLoadingState.Input
	local progress = Workspace:GetAttribute(Names.Attr.MapProgress)
	local ready = Workspace:GetAttribute(Names.Attr.MapReady)
	local failed = Workspace:GetAttribute(Names.Attr.MapFailed)
	return {
		Progress = if type(progress) == "number" then progress else nil,
		Ready = if type(ready) == "boolean" then ready else nil,
		Failed = if Validate.string(failed, nil, 1) then failed :: string else nil,
		SinceDone = if doneAt ~= nil then math.max(0, now - doneAt) else 0,
	}
end

-- Config.Ui.MapLoading 의 수치(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(ui: any, key: string): number
	local value = ui[key]
	assert(
		Validate.number(value, 0),
		"MapLoadingController: Config.Ui.MapLoading." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

local refresh -- 앞서 선언(숨김 예약이 다시 부른다)

local function cancelHideTimer(s: State)
	local timer = s.hideTimer
	if timer ~= nil then
		s.hideTimer = nil
		task.cancel(timer)
	end
end

-- 완료·실패 문구가 아직 보이면, 숨겨질 시각에 한 번만 다시 계산하도록 예약한다.
local function scheduleHide(s: State, viewModel: MapLoadingState.ViewModel, now: number)
	local doneAt = s.doneAt
	if doneAt == nil or not viewModel.Visible or s.hideTimer ~= nil then
		return
	end
	local limit = if viewModel.IsFailure then s.failedShowSeconds else s.readyHideDelay
	local remaining = limit - (now - doneAt)
	if remaining <= 0 then
		return
	end
	s.hideTimer = task.delay(remaining, function()
		s.hideTimer = nil
		if not s.destroyed then
			refresh(s)
		end
	end)
end

-- Attribute 를 읽고 화면 상태를 계산해서 View 에 반영한다.
function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local now = Workspace:GetServerTimeNow()

	-- 완료·실패를 처음 본 시각을 기억한다(숨김 시각의 기준). 둘 다 아니면 지운다(서버가 다시 닫은 경우).
	local probe = readInput(nil, now)
	if probe.Ready == true or probe.Failed ~= nil then
		if s.doneAt == nil then
			s.doneAt = now
		end
	else
		s.doneAt = nil
		cancelHideTimer(s)
	end

	local viewModel = MapLoadingState.compute(s.ui, s.strings, readInput(s.doneAt, now), s.shownPercent)
	s.shownPercent = viewModel.Percent
	view:Render(viewModel)
	scheduleHide(s, viewModel, now)
end

-- 같은 프레임에 여러 번 일어난 변경(진행률·완료 등)을 한 번의 갱신으로 합친다.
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

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만든다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = MapLoadingView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	refresh(s) -- 접속 직후 이미 있는 값으로 한 번 그린다(속성이 하나도 없으면 숨김)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	cancelHideTimer(s)
	s.janitor:Cleanup()
	s.view = nil
end

local MapLoadingController = {
	Name = "MapLoadingController",
	Priority = 55,
}

function MapLoadingController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "MapLoadingController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ui: any = config.Ui.MapLoading
	local strings: any = config.Strings.MapLoading
	assert(type(ui) == "table", "MapLoadingController: Config.Ui.MapLoading 이 없다")
	assert(type(strings) == "table", "MapLoadingController: Config.Strings.MapLoading 이 없다")

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		ui = ui,
		strings = strings,
		config = config,
		waitTimeout = requiredSetting(ui, "WaitForChildTimeout"),
		failedShowSeconds = requiredSetting(ui, "FailedShowSeconds"),
		readyHideDelay = requiredSetting(ui, "ReadyHideDelay"),
		view = nil,
		shownPercent = 0,
		doneAt = nil,
		hideTimer = nil,
		refreshQueued = false,
		destroyed = false,
	}
	state = s

	-- 서버가 바꾸는 세 Attribute 가 변할 때만 다시 계산한다(읽기만 한다).
	for _, name in { Names.Attr.MapProgress, Names.Attr.MapReady, Names.Attr.MapFailed } do
		s.janitor:Add(Workspace:GetAttributeChangedSignal(name):Connect(function()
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

function MapLoadingController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 맵 생성 문구를 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupView(s, playerGui)
end

return MapLoadingController
