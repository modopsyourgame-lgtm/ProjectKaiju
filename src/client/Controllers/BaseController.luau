--!strict
-- [Roblox · 클라이언트] 기지 반파·재건 알림 컨트롤러 (Priority 76, SpawnChoiceController 75 뒤). 계약: docs/stages/stage-8.md §3.10·§6·§7, 결정 D-207.
-- 사양: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다." (판정·재건은 서버 BaseService. 이 컨트롤러는 군인에게 보여 주는 알림만 맡는다.)
-- 하는 일: 서버의 Base.StatusChanged 를 받아 형식을 검증하고(BaseUiState.parseEvent)·같은 알림은 한 번만(accept) 토스트로 올린다.
--          내 진영이 알림 대상(Config.Base.Notify.Factions)이 되면(접속·진영 변경) Workspace.Map.Bases 폴더 Attribute(BaseState·BaseRebuildAt)를 한 번 읽어
--          이미 반파인 기지도 알린다(접속 동기화, BaseUiState.eventsFromAttributes). 이벤트와 접속 동기화가 같은 반파를 알려도 한 번만 보인다(dedupKey).
--          Rebuilt 를 받으면 그 기지의 반파 토스트와 이전 중복 제거 키를 정리한다(키가 쌓이지 않고, 다음 반파·재건도 다시 보인다).
-- 하지 않는 일: 반파·재건 판정(서버), 표시 규칙(Logic/BaseUiState), 화면 구성(Ui/BaseToastView). 토스트는 읽기 전용이라 입력을 받지 않는다.
-- 외부에 공개하는 함수는 없다(시험용 getView·getState 만).
--
-- 수명주기: Init 에서 Attribute(Faction)·카메라·정리 연결을 한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 View 를 만든다.
--          Net.onClientEvent 는 서버가 리모트를 만들 때까지 기다리므로 Init 이 아니라 Start 에서 별도 스레드로 연결한다(SpawnChoiceController 와 같다. profile_write_window 가 Init 의 대기를 잡는다).
-- 갱신: 이벤트가 있을 때만(task.defer 로 같은 프레임의 변경을 한 번에). Heartbeat 연결은 "토스트가 하나 이상 있는 동안만" 하나(페이드가 시간에 따라 변하므로)이고 없어지면 끊는다.
-- 시계: 토스트 나이는 workspace:GetServerTimeNow() 로 잰다(계약은 os.clock 이었으나 Lune 시험의 가짜 시계로 결정적으로 시험할 수 있게 서버 시각을 쓴다. 나이(차이)만 쓰므로 결과는 같다).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local HudLayout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local CombatUiState = require(Shared:WaitForChild("Logic"):WaitForChild("CombatUiState"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local VehicleWeaponHudState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeaponHudState"))
local AircraftHudState = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftHudState"))
local ShipHudState = require(Shared:WaitForChild("Logic"):WaitForChild("ShipHudState"))
local BuildUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BuildUiState"))
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehiclesData = require(Shared:WaitForChild("Data"):WaitForChild("Vehicles"))
local Net = require(Shared:WaitForChild("Net"))
local BaseUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BaseUiState"))
local SpawnChoiceUiState = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnChoiceUiState"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local BaseToastView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("BaseToastView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	player: Player,
	hudCtx: any?, -- HudLayout 문맥(처음 쓸 때 만든다)
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	config: any, -- 집계 Config
	clientCfg: any, -- Config.Base.Client
	uiCfg: any, -- Config.Ui.BaseToast
	notifyFactions: { [string]: any }, -- Config.Base.Notify.Factions
	toastSeconds: number,
	maxVisible: number,
	waitTimeout: number, -- Config.Base.Client.WaitForChildTimeout
	joinSync: boolean,
	view: BaseToastView.View?,
	toasts: { BaseUiState.Toast }, -- 오래된 것이 앞
	seen: { [string]: boolean }, -- 이미 올린 알림의 중복 제거 키(BaseUiState.accept 가 채운다)
	keysByBase: { [string]: { [string]: boolean } }, -- 기지별 seen 키(Rebuilt 때 그 기지의 이전 키를 지우려고)
	syncedFor: string?, -- 접속 동기화를 한 진영(알림 대상 진영으로 바뀔 때마다 한 번)
	syncToken: number, -- 낡은 접속 동기화 스레드를 버리기 위한 번호
	heartbeat: RBXScriptConnection?, -- 토스트가 있는 동안만 연결
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "Base"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- Config 수치 읽기(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(section: any, key: string, where: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"BaseController: " .. where .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function nowSeconds(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI 를 켤지 판정: 터치가 되고, 키보드와 마우스를 "둘 다" 갖춘 PC 형태가 아닐 때(SpawnChoiceController 와 같은 규칙)
local function isMobile(): boolean
	return UserInputService.TouchEnabled and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
end

-- 12단계: 토스트가 피할 HUD 를 정하려고 내 상태(살아 있음·좌석에 앉음·항공기/함선·건설 모드)를 읽는다. HudLayout.toastRows 가 이 상태에서 보이는 HUD 를 모두 피한다.
local function liveHudState(player: Player, buildMode: boolean): any
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	local vehicleClass: string? = nil
	if seat ~= nil then
		vehicleClass = "Ground"
		local node: any = seat.Parent
		while node ~= nil and node:GetAttribute(Names.Attr.VehicleId) == nil do
			node = node.Parent
		end
		local vehicleId: any = if node ~= nil then node:GetAttribute(Names.Attr.VehicleId) else nil
		local info: any = if type(vehicleId) == "string" then (VehiclesData.Info :: any)[vehicleId] else nil
		if type(info) == "table" and type(info.Class) == "string" then
			vehicleClass = info.Class
		end
	end
	return {
		Alive = player:GetAttribute(Names.Attr.SpawnPhase) == SpawnFlow.Phase.Alive,
		Seated = seat ~= nil,
		VehicleClass = vehicleClass,
		BuildMode = buildMode,
	}
end

-- HudLayout 문맥(처음 쓸 때 만든다)
local function hudContext(s: State): any
	local ctx = s.hudCtx
	if ctx == nil then
		ctx = HudLayout.contextFor(s.config, {
			MapLoadingState = MapLoadingState,
			CombatUiState = CombatUiState,
			MonsterSelectState = MonsterSelectState,
			VehicleUiState = VehicleUiState,
			VehicleWeaponHudState = VehicleWeaponHudState,
			AircraftHudState = AircraftHudState,
			ShipHudState = ShipHudState,
			SpawnChoiceUiState = SpawnChoiceUiState,
			BuildUiState = BuildUiState,
			RadioUiState = RadioUiState,
			BaseUiState = BaseUiState,
		})
		s.hudCtx = ctx
	end
	return ctx
end

-- 토스트 ScreenGui 가 쓰는 UIScale(터치 판정에 따른 Platform 배율)
local function uiScaleOf(s: State, mobile: boolean): number
	local platform: any = s.config.Platform
	local entry: any = if mobile then platform.Mobile else platform.Pc
	return entry.UiScale
end

local function readFaction(player: Player): string?
	local value = player:GetAttribute(Names.Attr.Faction)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

local refreshView: (s: State) -> () -- 아래에서 정의(Heartbeat 연결이 부른다)

local function stopHeartbeat(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		s.heartbeat = nil
		connection:Disconnect()
	end
end

-- 토스트가 하나 이상 있는 동안만 Heartbeat 를 하나 연결한다(페이드·만료 때문). 없으면 끊는다.
local function syncHeartbeat(s: State)
	if s.destroyed or #s.toasts == 0 then
		stopHeartbeat(s)
		return
	end
	if s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function()
			refreshView(s)
		end)
	end
end

-- 토스트 목록 → ViewModel → View. 만료된 토스트를 목록에서 지우고 Heartbeat 를 맞춘다.
refreshView = function(s: State)
	if s.destroyed then
		return
	end
	local now = nowSeconds()
	local kept: { BaseUiState.Toast } = {}
	for _, toast in s.toasts do
		if toast.At > now then
			toast.At = now -- 시계가 조금 뒤로 갔다: 나이가 음수가 되어 사라지지 않게 맞춘다
		end
		if now - toast.At < s.toastSeconds then
			table.insert(kept, toast)
		end
	end
	s.toasts = kept

	local view = s.view
	if view ~= nil then
		local viewModel = BaseUiState.compute({
			Toasts = s.toasts,
			Now = now,
			ServerNow = now,
			CfgClient = s.clientCfg,
			UiCfg = s.uiCfg,
			Strings = s.config.Strings,
		})
		local rects: { BaseUiState.Rect } = {}
		local screen = view:LogicalScreen()
		if screen ~= nil then
			-- 스폰 위치 열기 버튼(차량 소환 열기 버튼 바로 아래) 아래부터 쌓는다. 기본 자리에 줄이 모자라거나 다른 HUD 와 겹치면(모바일 가로·좁은 화면) 빈자리로 옮긴다:
			-- 지금 상태(살아 있음·앉음·항공기/함선)에서 보이는 모든 HUD 를 피한다(HudLayout.toastRows — 장면 점검과 같은 계산)
			local mobile = isMobile()
			rects = HudLayout.toastRows(
				hudContext(s),
				"BaseToast",
				screen,
				mobile,
				uiScaleOf(s, mobile),
				liveHudState(s.player, false),
				#viewModel.Rows,
				s.maxVisible,
				nil
			)
		end
		view:Render(viewModel.Rows, rects)
	end
	syncHeartbeat(s)
end

-- 같은 프레임에 여러 번 일어난 변경(이벤트 여러 개·Attribute·화면 크기)을 한 번의 갱신으로 합친다.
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

----------------------------------------------------------------------
-- 알림 받기
----------------------------------------------------------------------

local function clearBaseKeys(s: State, baseId: string, keepKey: string?)
	local keys = s.keysByBase[baseId]
	if keys == nil then
		return
	end
	for key in keys do
		if key ~= keepKey then
			keys[key] = nil
			s.seen[key] = nil
		end
	end
end

local function clearAllAlerts(s: State)
	s.toasts = {}
	s.seen = {}
	s.keysByBase = {}
end

-- 서버 이벤트(또는 접속 동기화가 만든 같은 모양의 값) 하나를 처리한다. 형식이 틀리거나 이미 본 알림이면 무시한다. 올렸으면 true.
local function handlePayload(s: State, raw: any): boolean
	if s.destroyed then
		return false
	end
	local event = BaseUiState.parseEvent(s.clientCfg, raw)
	if event == nil then
		return false
	end
	if not BaseUiState.accept(s.seen, event) then
		return false
	end
	local key = BaseUiState.dedupKey(event)
	local keys = s.keysByBase[event.BaseId]
	if keys == nil then
		keys = {}
		s.keysByBase[event.BaseId] = keys
	end

	if event.Event == Names.BaseEvent.Rebuilt then
		-- 재건: 그 기지의 반파 토스트와 이전 키를 정리한다(이 재건 키만 남겨 같은 재건이 또 와도 한 번만 보인다)
		clearBaseKeys(s, event.BaseId, key)
		local remaining: { BaseUiState.Toast } = {}
		for _, toast in s.toasts do
			if not (toast.Event.BaseId == event.BaseId and toast.Event.Event == Names.BaseEvent.HalfDestroyed) then
				table.insert(remaining, toast)
			end
		end
		s.toasts = remaining
	else
		-- 새 반파: 지난 재건 키를 지운다(그래야 이번 반파의 재건 알림이 중복으로 걸러지지 않는다)
		local rebuiltKey = BaseUiState.dedupKey({
			BaseId = event.BaseId,
			Event = Names.BaseEvent.Rebuilt,
			RebuildAt = 0,
			ServerTime = event.ServerTime,
		})
		if keys[rebuiltKey] then
			keys[rebuiltKey] = nil
			s.seen[rebuiltKey] = nil
		end
	end
	keys[key] = true

	table.insert(s.toasts, { Key = key, Event = event, At = nowSeconds() })
	while #s.toasts > s.maxVisible do
		table.remove(s.toasts, 1) -- 동시에 보이는 수를 넘으면 가장 오래된 것부터 지운다
	end
	requestRefresh(s)
	return true
end

-- 접속 동기화: Workspace.Map.Bases 폴더 Attribute 를 한 번 읽어 이미 반파인 기지를 알린다(같은 경로 handlePayload). 별도 스레드에서 부른다(WaitForChild).
local function syncFromAttributes(s: State, token: number)
	local map = workspace:WaitForChild(Names.Folder.Map, s.waitTimeout)
	if map == nil or s.destroyed or s.syncToken ~= token then
		return
	end
	local basesFolder = map:WaitForChild(Names.Folder.MapBases, s.waitTimeout)
	if basesFolder == nil or s.destroyed or s.syncToken ~= token then
		return
	end
	local bases: { BaseUiState.AttributeBase } = {}
	for _, folder in basesFolder:GetChildren() do
		table.insert(bases, {
			BaseId = folder.Name,
			State = folder:GetAttribute(Names.Attr.BaseState),
			RebuildAt = folder:GetAttribute(Names.Attr.BaseRebuildAt),
		})
	end
	for _, event in BaseUiState.eventsFromAttributes(bases, nowSeconds()) do
		handlePayload(s, event)
	end
end

-- 내 진영을 본다: 알림 대상 진영이 되면 한 번 접속 동기화를 하고, 대상이 아니게 되면 알림을 모두 비운다(민간인·괴수는 군대 기지 알림을 보지 않는다).
local function evaluateFaction(s: State)
	if s.destroyed then
		return
	end
	local faction = readFaction(s.player)
	local isTarget = faction ~= nil and s.notifyFactions[faction] == true
	if not isTarget then
		s.syncedFor = nil
		s.syncToken += 1
		if #s.toasts > 0 or next(s.seen) ~= nil then
			clearAllAlerts(s)
		end
		requestRefresh(s)
		return
	end
	if s.syncedFor ~= faction then
		s.syncedFor = faction
		s.syncToken += 1
		if s.joinSync then
			task.spawn(syncFromAttributes, s, s.syncToken)
		end
	end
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
	local view = s.view
	if view ~= nil then
		view:SetLayout({ w = size.X, h = size.Y }, isMobile())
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

-- View 를 만든다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = BaseToastView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	watchCamera(s)
	refreshView(s) -- 접속 직후 이미 쌓인 알림이 있으면 바로 그린다
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	s.syncToken += 1
	stopHeartbeat(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.janitor:Cleanup()
	s.view = nil
end

local BaseController = {
	Name = "BaseController",
	Priority = 76,
}

function BaseController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "BaseController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local baseCfg: any = config.Base
	local uiAll: any = config.Ui
	assert(
		type(baseCfg) == "table" and type(baseCfg.Client) == "table" and type(baseCfg.Notify) == "table",
		"BaseController: Config.Base.Client·Notify 가 없다"
	)
	assert(
		type(uiAll) == "table" and type(uiAll.BaseToast) == "table",
		"BaseController: Config.Ui.BaseToast 가 없다"
	)
	assert(type(baseCfg.Notify.Factions) == "table", "BaseController: Config.Base.Notify.Factions 가 없다")
	assert(
		type(baseCfg.Client.JoinSync) == "boolean",
		"BaseController: Config.Base.Client.JoinSync 는 불리언이어야 한다"
	)
	requiredSetting(baseCfg.Client, "MaxIdLength", "Config.Base.Client")

	local s: State = {
		player = player,
		hudCtx = nil,
		janitor = Janitor.new(),
		config = config,
		clientCfg = baseCfg.Client,
		uiCfg = uiAll.BaseToast,
		notifyFactions = baseCfg.Notify.Factions,
		toastSeconds = requiredSetting(baseCfg.Client, "ToastSeconds", "Config.Base.Client"),
		maxVisible = math.max(1, math.floor(requiredSetting(baseCfg.Client, "MaxVisible", "Config.Base.Client"))),
		waitTimeout = requiredSetting(baseCfg.Client, "WaitForChildTimeout", "Config.Base.Client"),
		joinSync = baseCfg.Client.JoinSync,
		view = nil,
		toasts = {},
		seen = {},
		keysByBase = {},
		syncedFor = nil,
		syncToken = 0,
		heartbeat = nil,
		refreshQueued = false,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 내 진영이 바뀔 때만 다시 본다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
		task.defer(evaluateFaction, s)
	end))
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

-- 서버 알림 구독(별도 스레드: Net.* 는 서버가 리모트를 만들 때까지 기다릴 수 있다)
local function subscribeEvents(s: State)
	local ok, connection = pcall(Net.onClientEvent, Names.Remote.BaseStatusChanged, function(payload: any)
		handlePayload(s, payload)
	end)
	if not ok then
		Log.error(LOG_TAG, "기지 알림을 구독하지 못했다: %s", tostring(connection))
		return
	end
	if s.destroyed then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

function BaseController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	task.spawn(subscribeEvents, s)
	evaluateFaction(s) -- 이미 알림 대상 진영이면(접속 직후 재시작 등) 지금 한 번 접속 동기화

	if s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 기지 알림 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupView(s, playerGui)
end

-- 시험·점검용 읽기 전용 접근
function BaseController.getView(): BaseToastView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function BaseController.getState(): {
	ToastCount: number,
	ToastKeys: { string },
	SeenCount: number,
	SyncedFor: string?,
	Ticking: boolean,
}?
	local s = state
	if s == nil then
		return nil
	end
	local keys: { string } = {}
	for _, toast in s.toasts do
		table.insert(keys, toast.Key)
	end
	local seenCount = 0
	for _ in s.seen do
		seenCount += 1
	end
	return {
		ToastCount = #s.toasts,
		ToastKeys = keys,
		SeenCount = seenCount,
		SyncedFor = s.syncedFor,
		Ticking = s.heartbeat ~= nil,
	}
end

return BaseController
