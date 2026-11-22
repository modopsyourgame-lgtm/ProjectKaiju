--!strict
-- [Roblox · 클라이언트] 민간인 정제소 컨트롤러 (Priority 80, BuildController 79 뒤). 계약: docs/DECISIONS.md D-403, 설정 Config.Refinery·Config.Ui.Refinery, 판단 Logic/RefineryUiState, 화면 Ui/RefineryView, 서버 Services/RefineryService.
-- 하는 일:
--   (1) 정제소 창 — 서버가 상호작용(ProximityPrompt)을 검증한 뒤 보내는 Refinery.Open 을 받으면 창을 연다(정제소 모드). 열려 있는 동안 Config.Refinery.Client.SnapshotPollSeconds 마다 Refinery.GetState 를 다시 읽고,
--       기부·북마크·소환 버튼을 누르면 Refinery.Donate / Bookmark / Summon 으로 서버에 요청한다. 결과 코드를 문구로 보이고 곧바로 스냅샷을 다시 읽는다.
--   (2) 소환 탭 — 차고 창의 '정제소' 탭을 누르면(FarmController 가 openBookmarks 를 부른다) 같은 창이 북마크 모드로 열려 북마크한 정제소별 해금 차량과 소환 버튼을 보인다. 탭 줄의 차고·개조 탭을 누르면 창을 닫고 차고 창으로 돌아간다.
--   (3) 알림 — 서버가 모든 민간인에게 보내는 Refinery.Changed(새 정제소·모금·해금·파괴)를 건설 알림 줄(BuildController.addNotice)로 보이고, 창이 열려 있으면 스냅샷을 다시 읽는다.
-- 하지 않는 일: 기부·북마크·소환 판정(서버가 거리·진영·해금·잔액·상한을 전부 다시 검증한다 — 버튼 켜짐/꺼짐은 표시·편의일 뿐).
-- 입력: PC·모바일 모두 화면의 버튼(Activated)이다. 정제소 열기 = 서버 ProximityPrompt(PC E 키, 모바일 화면 탭 — TouchActions 행 Refinery.Interact). 새 키는 없다.
-- 모달 규약: 차고·건설·상점 창과 같은 층의 가운데 모달이라 한 번에 하나만 연다. 새로 여는 쪽이 이긴다(이 컨트롤러가 열 때 나머지의 closeWindow/closeAll 을 부르고, 반대로 그쪽이 열릴 때 이 컨트롤러의 closeWindow 를 부른다).
-- 공개: closeWindow() · openBookmarks() · 시험용 getView·getState.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local RefineryUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RefineryUiState"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local RefineryView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("RefineryView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Result = { Code: string, Ok: boolean, At: number }

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	config: any,
	cfg: any, -- Config.Refinery
	client: any, -- Config.Refinery.Client
	controllers: { [string]: any },
	view: RefineryView.View?,
	open: boolean,
	mode: string, -- "Refinery" | "Bookmarks"
	refineryId: string?,
	snapshot: any?,
	lastSeq: number?,
	step: number, -- 선택한 기부 금액
	result: Result?,
	pollAccumulator: number,
	fetching: boolean,
	busy: boolean, -- 요청 하나가 진행 중(연타로 겹치지 않게)
	heartbeat: RBXScriptConnection?,
	camera: RBXScriptConnection?,
	refreshQueued: boolean,
	destroyed: boolean,
}

local LOG_TAG = "Refinery"
local MODE_REFINERY = "Refinery"
local MODE_BOOKMARKS = "Bookmarks"

local state: State? = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function readString(instance: Instance, attribute: string): string?
	local value = instance:GetAttribute(attribute)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

local function canUse(s: State): boolean
	return readString(s.player, Names.Attr.Faction) == Names.Faction.Civilian
		and readString(s.player, Names.Attr.SpawnPhase) == SpawnFlow.Phase.Alive
end

local function vehicleName(s: State, vehicleId: string): string
	local entry: any = s.config.Strings.Items[vehicleId]
	return if type(entry) == "table" and type(entry.Name) == "string" then entry.Name else vehicleId
end

----------------------------------------------------------------------
-- 화면 계산
----------------------------------------------------------------------

local function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local now = serverNow()
	if s.open and not canUse(s) then
		-- 민간인이 아니게 되었거나 죽었다: 열린 창도 닫는다(아래 closeWindow 가 정리)
		s.open = false
		s.snapshot = nil
		s.lastSeq = nil
		view:SetOpen(false)
	end
	if not s.open then
		return
	end
	if s.mode == MODE_BOOKMARKS then
		view:RenderBookmarks(RefineryUiState.bookmarksCompute({
			Snapshot = s.snapshot,
			Strings = s.config.Strings,
			Now = now,
			Result = s.result,
			ResultClearSeconds = s.client.ResultClearSeconds,
		}))
	else
		view:RenderWindow(RefineryUiState.windowCompute({
			Snapshot = s.snapshot,
			RefineryId = s.refineryId,
			Registry = VehiclesData,
			Strings = s.config.Strings,
			Cfg = s.cfg,
			Step = s.step,
			Now = now,
			Result = s.result,
			ResultClearSeconds = s.client.ResultClearSeconds,
		}))
	end
end

local syncHeartbeat: (s: State) -> ()

local function adoptSnapshot(s: State, raw: any): boolean
	if s.destroyed or not s.open then
		return false
	end
	local snapshot = RefineryUiState.parseSnapshot(s.client, raw)
	if snapshot == nil or not RefineryUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then
		return false
	end
	s.lastSeq = snapshot.Seq
	s.snapshot = snapshot
	return true
end

-- 스냅샷을 한 번 조회해서 채택한다(호출 제한·통신 오류·nil 응답은 조용히 넘긴다 — 다음 폴링이 다시 묻는다). 대기(yield)하므로 별도 스레드에서 부른다.
local function fetchSnapshot(s: State)
	if s.fetching or s.destroyed then
		return
	end
	s.fetching = true
	local ok, result =
		pcall(Net.invokeServer, Names.Remote.RefineryGetState, if s.mode == MODE_REFINERY then s.refineryId else nil)
	s.fetching = false
	if not ok then
		Log.warn(LOG_TAG, "정제소 상태를 조회하지 못했다: %s", tostring(result))
		return
	end
	if adoptSnapshot(s, result) then
		refresh(s)
	end
end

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
-- 열고 닫기
----------------------------------------------------------------------

local function closeWindow(s: State)
	if not s.open then
		return
	end
	s.open = false
	s.snapshot = nil
	s.lastSeq = nil
	s.result = nil
	s.refineryId = nil
	local view = s.view
	if view ~= nil then
		view:SetOpen(false)
	end
	syncHeartbeat(s)
end

local function closeOthers(s: State)
	for _, name in { "FarmController", "ShopController" } do
		local controller: any = s.controllers[name]
		if type(controller) == "table" and type(controller.closeWindow) == "function" then
			controller.closeWindow()
		end
	end
	local build: any = s.controllers.BuildController
	if type(build) == "table" and type(build.closeAll) == "function" then
		build.closeAll()
	end
end

local function openWindow(s: State, mode: string, refineryId: string?)
	local view = s.view
	if view == nil or s.destroyed or not canUse(s) then
		return
	end
	closeOthers(s)
	s.open = true
	s.mode = mode
	s.refineryId = refineryId
	s.snapshot = nil
	s.lastSeq = nil
	s.result = nil
	s.pollAccumulator = 0
	view:SetMode(mode)
	view:SetOpen(true)
	refresh(s)
	syncHeartbeat(s)
	task.spawn(fetchSnapshot, s) -- 열자마자 한 번 조회한다
end

local function showResult(s: State, code: string, ok: boolean)
	s.result = { Code = code, Ok = ok, At = serverNow() }
end

-- 서버 요청 하나(기부·북마크·소환). 끝나면 결과 문구를 보이고 스냅샷을 다시 읽는다. 연타로 겹치지 않는다.
local function request(s: State, remote: string, onDone: ((boolean, string, any) -> ())?, ...: any)
	if s.busy or s.destroyed then
		return
	end
	s.busy = true
	local args = table.pack(...)
	task.spawn(function()
		local ok, success, code, extra = pcall(function()
			return Net.invokeServer(remote, table.unpack(args, 1, args.n))
		end)
		s.busy = false
		if s.destroyed then
			return
		end
		if not ok then
			Log.warn(LOG_TAG, "요청에 실패했다(%s): %s", remote, tostring(success))
			showResult(s, "Error", false)
			refresh(s)
			return
		end
		local good = success == true
		local text = if type(code) == "string" then code else "Error"
		showResult(s, if good then "Ok" else text, good)
		if onDone ~= nil then
			onDone(good, text, extra)
		end
		refresh(s)
		if s.open then
			s.pollAccumulator = 0
			task.spawn(fetchSnapshot, s)
		end
	end)
end

----------------------------------------------------------------------
-- 입력(버튼)
----------------------------------------------------------------------

local function onDonate(s: State, vehicleId: any)
	local refineryId = s.refineryId
	if s.mode ~= MODE_REFINERY or refineryId == nil or type(vehicleId) ~= "string" or s.step <= 0 then
		return
	end
	request(s, Names.Remote.RefineryDonate, nil, refineryId, vehicleId, s.step)
end

local function onBookmark(s: State)
	local refineryId = s.refineryId
	local snapshot = s.snapshot
	if s.mode ~= MODE_REFINERY or refineryId == nil or snapshot == nil then
		return
	end
	local saved = false
	for _, entry in snapshot.Refineries do
		if entry.Id == refineryId then
			saved = entry.Saved
		end
	end
	request(s, Names.Remote.RefineryBookmark, nil, refineryId, not saved)
end

local function onUnbookmark(s: State, refineryId: any)
	if s.mode ~= MODE_BOOKMARKS or type(refineryId) ~= "string" then
		return
	end
	request(s, Names.Remote.RefineryBookmark, nil, refineryId, false)
end

local function onSummon(s: State, refineryId: any, vehicleId: any)
	local id: any = if s.mode == MODE_REFINERY then s.refineryId else refineryId
	if type(id) ~= "string" or type(vehicleId) ~= "string" then
		return
	end
	request(s, Names.Remote.RefinerySummon, function(good: boolean)
		if good then
			closeWindow(s) -- 소환했으면 창을 닫아 바로 탈 수 있게 한다
		end
	end, id, vehicleId)
end

local function onStep(s: State, amount: any)
	if type(amount) == "number" and amount > 0 then
		s.step = amount
		requestRefresh(s)
	end
end

local function onTab(s: State, tab: any)
	if tab ~= "Garage" and tab ~= "Mods" then
		return
	end
	closeWindow(s)
	local farm: any = s.controllers.FarmController
	if type(farm) == "table" and type(farm.openGarage) == "function" then
		farm.openGarage(tab)
	end
end

----------------------------------------------------------------------
-- 서버 이벤트
----------------------------------------------------------------------

local function onOpen(s: State, payload: any)
	if s.destroyed or type(payload) ~= "table" or not Validate.string(payload.Id, s.client.MaxIdLength, 1) then
		return
	end
	openWindow(s, MODE_REFINERY, payload.Id)
end

local function onChanged(s: State, payload: any)
	if s.destroyed or type(payload) ~= "table" or not canUse(s) then
		return
	end
	local text = RefineryUiState.toastText(s.config.Strings, payload, function(vehicleId: string): string
		return vehicleName(s, vehicleId)
	end)
	local build: any = s.controllers.BuildController
	if text ~= nil and type(build) == "table" and type(build.addNotice) == "function" then
		build.addNotice(text)
	end
	if s.open and payload.Kind ~= nil then
		s.pollAccumulator = s.client.SnapshotPollSeconds -- 다음 Heartbeat 에서 바로 다시 읽는다
	end
end

----------------------------------------------------------------------
-- Heartbeat(창이 열려 있는 동안만)
----------------------------------------------------------------------

local function stopHeartbeat(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		s.heartbeat = nil
		connection:Disconnect()
	end
end

syncHeartbeat = function(s: State)
	if s.destroyed or not s.open then
		stopHeartbeat(s)
		return
	end
	if s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			if s.destroyed or not s.open then
				stopHeartbeat(s)
				return
			end
			s.pollAccumulator += dt
			if s.pollAccumulator >= s.client.SnapshotPollSeconds and not s.fetching then
				s.pollAccumulator = 0
				task.spawn(fetchSnapshot, s)
			end
			refresh(s) -- 쿨다운 남은 초·메시지 만료를 매 프레임 맞춘다(바뀐 값만 대입한다)
		end)
	end
end

----------------------------------------------------------------------
-- 화면 만들기·수명주기
----------------------------------------------------------------------

local function applyLayout(s: State)
	local view = s.view
	local camera = workspace.CurrentCamera
	if view == nil or camera == nil then
		return
	end
	local size = camera.ViewportSize
	view:SetLayout({ w = size.X, h = size.Y }, UserInputService.TouchEnabled)
end

local function setupView(s: State, playerGui: Instance)
	local view = RefineryView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.ClosePressed:Connect(function()
		closeWindow(s)
	end))
	s.janitor:Add(view.BookmarkPressed:Connect(function()
		onBookmark(s)
	end))
	s.janitor:Add(view.StepPressed:Connect(function(amount: any)
		onStep(s, amount)
	end))
	s.janitor:Add(view.DonatePressed:Connect(function(vehicleId: any)
		onDonate(s, vehicleId)
	end))
	s.janitor:Add(view.SummonPressed:Connect(function(refineryId: any, vehicleId: any)
		onSummon(s, refineryId, vehicleId)
	end))
	s.janitor:Add(view.UnbookmarkPressed:Connect(function(refineryId: any)
		onUnbookmark(s, refineryId)
	end))
	s.janitor:Add(view.TabPressed:Connect(function(tab: any)
		onTab(s, tab)
	end))
	applyLayout(s)
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		s.camera = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			applyLayout(s)
		end)
		s.janitor:Add(s.camera)
	end
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopHeartbeat(s)
	s.janitor:Cleanup()
	s.view = nil
	if state == s then
		state = nil
	end
end

local RefineryController = {
	Name = "RefineryController",
	Priority = 80,
}

function RefineryController.Init(ctx: Context)
	if state ~= nil then
		teardown(state)
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "RefineryController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local cfg: any = config.Refinery
	assert(
		type(cfg) == "table" and type(cfg.Client) == "table" and type(cfg.Unlock) == "table",
		"RefineryController: Config.Refinery(Client·Unlock 포함)가 없다"
	)
	assert(
		type(config.Ui) == "table" and type(config.Ui.Refinery) == "table",
		"RefineryController: Config.Ui.Refinery 가 없다"
	)
	local steps: any = cfg.Unlock.DonationSteps
	assert(
		type(steps) == "table" and type(steps[1]) == "number",
		"RefineryController: Config.Refinery.Unlock.DonationSteps 가 없다"
	)
	local s: State = {
		player = player,
		janitor = Janitor.new(),
		config = config,
		cfg = cfg,
		client = cfg.Client,
		controllers = ctx.Controllers or {},
		view = nil,
		open = false,
		mode = MODE_REFINERY,
		refineryId = nil,
		snapshot = nil,
		lastSeq = nil,
		step = steps[1],
		result = nil,
		pollAccumulator = 0,
		fetching = false,
		busy = false,
		heartbeat = nil,
		camera = nil,
		refreshQueued = false,
		destroyed = false,
	}
	state = s
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
		requestRefresh(s)
	end))
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.SpawnPhase):Connect(function()
		requestRefresh(s)
	end))
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupView(s, playerGui)
	end
end

function RefineryController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.client.WaitForChildTimeout)
		if s.destroyed then
			return
		end
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 정제소 창을 만들 수 없다")
		else
			setupView(s, playerGui)
		end
	end
	local openConnection = Net.onClientEvent(Names.Remote.RefineryOpen, function(payload: any)
		onOpen(s, payload)
	end)
	local changedConnection = Net.onClientEvent(Names.Remote.RefineryChanged, function(payload: any)
		onChanged(s, payload)
	end)
	if s.destroyed then
		openConnection:Disconnect()
		changedConnection:Disconnect()
		return
	end
	s.janitor:Add(openConnection)
	s.janitor:Add(changedConnection)
end

-- 정제소 창이 열려 있으면 닫는다(없으면 아무것도 하지 않는다). 차고·건설·상점 창이 열릴 때 그쪽 컨트롤러가 부른다.
function RefineryController.closeWindow()
	local s = state
	if s == nil or s.destroyed then
		return
	end
	closeWindow(s)
end

-- 차고 창의 '정제소' 탭: 북마크 모드로 연다(FarmController 가 부른다).
function RefineryController.openBookmarks()
	local s = state
	if s == nil or s.destroyed then
		return
	end
	openWindow(s, MODE_BOOKMARKS, nil)
end

-- 시험·점검용 읽기 전용 접근
function RefineryController.getView(): RefineryView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function RefineryController.getState(): {
	Open: boolean,
	Mode: string,
	RefineryId: string?,
	Step: number,
	HasSnapshot: boolean,
}?
	local s = state
	if s == nil then
		return nil
	end
	return { Open = s.open, Mode = s.mode, RefineryId = s.refineryId, Step = s.step, HasSnapshot = s.snapshot ~= nil }
end

return RefineryController
