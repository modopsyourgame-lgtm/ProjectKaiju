--!strict
-- [Roblox · 클라이언트] 차량 소환 창·운전 HUD 컨트롤러 (Priority 69). 계약: docs/stages/stage-6a.md §3.9·§6, 결정 D-136·D-139.
-- 사양: "지상 차량과 항공기는 기지에서 소환한다." "서버 권한: 소환은 서버에서만 확정한다." "PC 와 모바일 모두 지원."
-- 하는 일: (1) 군대 진영(살아 있을 때)에게만 위쪽 가운데 '차량 소환' 열기 버튼(PC 는 V 키)을 보이고, 소환 창을 열면 서버의 Vehicle.GetState 스냅샷(패드 상태·쿨다운·현재 소환 차량)을
--              열 때와 SnapshotPollSeconds 마다 조회해서 줄마다 상태를 보여 준다. 줄의 소환 버튼을 누르면 Vehicle.Summon(차량 ID 문자열 하나)을 보내고 (ok, code) 결과를 메시지로 보인다.
--          (2) 내가 차량 좌석에 앉아 있는 동안 운전 HUD(역할·속도·내구도, 터치 하차 버튼 → Vehicle.Exit, PC 안내)를 보인다.
-- 하지 않는 일: 소환 가능 여부·해금·패드·쿨다운의 최종 판정(서버 VehicleService 가 전부 다시 검증한다. 줄 상태·비활성 버튼은 표시·편의일 뿐이다), 표시 규칙(Logic/VehicleUiState),
--          탑승·하차의 확정(탑승은 서버 ProximityPrompt, 하차는 서버가 좌석을 비운다 — 결과는 Humanoid.SeatPart 로 보인다), 주행(VehicleDriveController).
-- 외부에 공개하는 함수는 없다(시험용 getSummonView·getHudView·getState 만).
--
-- 수명주기: Init 에서 View 둘·입력·Attribute 구독을 연결한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
--          Names.Remote 이벤트 수신은 없다(상태는 Attribute·Humanoid.SeatPart). 서버 조회(Net.invokeServer)는 창을 열 때부터 별도 스레드에서만 한다.
-- 갱신은 이벤트가 있을 때만 한다(변경은 task.defer 로 모아서 한 번). Heartbeat 연결은 "차량에 앉아 있는 동안만" 하나(속도·내구도 글자 갱신, HudRefreshInterval 누적기).
-- (6c 추가 — 동작 보존) 항공기 운전석이면 운전 HUD 의 PC 하차 안내를 Config.Aircraft.Client.Keys.Exit(X)로 바꿔 보인다(VehicleUiState.hudCompute 의 ExitKey). 그 밖은 6a 와 같다.
-- (7a 추가 — 동작 보존) 함선 운전 중 항행 불가 구간에 막히면(ctx.Controllers.ShipDriveController.getShipInfo().Blocked) 운전 HUD 속도 문구 뒤에 경고를 붙인다(VehicleUiState.hudCompute 의 NavBlocked).
--   같은 HUD 갱신 누적기를 쓴다(새 Heartbeat 연결 없음). 컨트롤러가 없으면 6a 와 같다.
-- (7b 추가 — 동작 보존) 서버 스냅샷의 BasePads(갑판 패드를 뺀 패드 상태)·Deck(갑판 상태)을 형식 검사해 summonCompute 입력에 그대로 담는다(소환 창의 Oversized·DeckMoving 줄 상태용). 없거나 형식 불량이면 nil(7a 와 같다).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local VehicleHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("VehicleHudView"))
local VehicleSummonView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("VehicleSummonView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Snapshot = VehicleUiState.Snapshot

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터(Humanoid)에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	vehicleJanitor: Janitor.Janitor, -- 지금 앉은 차량의 Attribute 연결(차량이 바뀔 때마다 새로)
	config: any, -- 집계 Config
	vehicleConfig: any, -- Config.Vehicle
	data: any, -- DataController (getProfile 만 쓴다. 없으면 nil = 해금을 모른다)
	controllers: { [string]: any }, -- 다른 컨트롤러(CombatController.refreshAlive 만 부른다. 없으면 건너뛴다)
	waitTimeout: number,
	pollSeconds: number,
	resultClearSeconds: number,
	hudInterval: number,
	summonView: VehicleSummonView.View?,
	hudView: VehicleHudView.View?,
	snapshot: Snapshot?, -- 채택한 가장 새로운 서버 스냅샷(창이 닫히면 비운다)
	lastSeq: number?, -- 채택한 가장 큰 Seq(낡은 스냅샷을 버리는 기준)
	result: { Code: string, At: number }?, -- 마지막 소환 요청 결과(받은 서버 시각)
	resultToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	open: boolean, -- 소환 창이 열려 있다
	busy: boolean, -- 소환 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	pollToken: number, -- 낡은 폴링 스레드를 멈추기 위한 번호
	mobile: boolean, -- 터치 UI 판정(FlightController.isMobile 과 같은 규칙, D-097)
	hudVehicle: Model?, -- 지금 앉아 있는 차량(없으면 nil)
	heartbeat: RBXScriptConnection?, -- 차량에 앉아 있는 동안만 연결
	hudAccumulator: number, -- 마지막 HUD 갱신 뒤 흐른 시간
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "Vehicle"

-- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil)나 통신 오류일 때 클라이언트가 쓰는 결과 코드. Config.Strings.Vehicle.Results.Error 와 같은 이름.
local CODE_ERROR = "Error"
local CODE_OK = "Ok"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- Config 수치 읽기(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(section: any, key: string, where: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"VehicleController: " .. where .. "." .. key .. " 는 0 이상의 숫자여야 한다"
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

local function readNumber(instance: Instance, attribute: string): number?
	local value = instance:GetAttribute(attribute)
	if Validate.finite(value) then
		return value :: number
	end
	return nil
end

-- 좌석의 조상 중 Tag.Vehicle 이 붙은 Model(차량). 없으면 nil.
local function vehicleOf(seat: Instance): Model?
	local current = seat.Parent
	while current ~= nil do
		if current:IsA("Model") and CollectionService:HasTag(current, Names.Tag.Vehicle) then
			return current
		end
		current = current.Parent
	end
	return nil
end

-- 내가 앉은 좌석과 그 차량. 앉아 있지 않거나 차량 좌석이 아니면 (nil, nil).
local function seatedVehicle(player: Player): (BasePart?, Model?)
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	if seat == nil or not seat:IsA("BasePart") then
		return nil, nil
	end
	local vehicle = vehicleOf(seat)
	if vehicle == nil then
		return nil, nil
	end
	return seat, vehicle
end

-- (7b) BasePads(문자열 표: 패드 종류 → "Ready" | "NoPad" | "Busy")를 복사해 돌려준다. 표가 아니거나 키가 문자열이 아니거나 값이 그 셋이 아니면 nil(= 7a 와 같다).
local BASE_PAD_STATES: { [string]: boolean } = { Ready = true, NoPad = true, Busy = true }
local function cleanBasePads(raw: any): { [string]: string }?
	if type(raw) ~= "table" then
		return nil
	end
	local pads: { [string]: string } = {}
	for kind, status in raw :: { [any]: any } do
		if type(kind) ~= "string" or type(status) ~= "string" or BASE_PAD_STATES[status] ~= true then
			return nil
		end
		pads[kind] = status
	end
	return pads
end

-- (7b) Deck(갑판 상태): "None" | "Moving" | "Ready" 만 받는다. 아니면 nil(= 7a 와 같다).
local DECK_STATES: { [string]: boolean } = { None = true, Moving = true, Ready = true }
local function cleanDeck(raw: any): string?
	if type(raw) == "string" and DECK_STATES[raw] == true then
		return raw
	end
	return nil
end

-- 서버가 보낸 값이 스냅샷 형식이면 복사본, 아니면 nil. Pads 는 문자열 값만 받는다.
local function cleanSnapshot(raw: any): Snapshot?
	if type(raw) ~= "table" then
		return nil
	end
	local fields = raw :: { [string]: any }
	if
		not Validate.finite(fields.Seq)
		or type(fields.Pads) ~= "table"
		or not Validate.number(fields.CooldownEndsAt, 0)
		or (fields.CurrentVehicleId ~= nil and not Validate.string(fields.CurrentVehicleId, nil, 1))
	then
		return nil
	end
	local pads: { [string]: string } = {}
	for kind, status in fields.Pads :: { [any]: any } do
		if type(kind) == "string" and type(status) == "string" then
			pads[kind] = status
		end
	end
	return {
		Seq = fields.Seq,
		Pads = pads,
		CooldownEndsAt = fields.CooldownEndsAt,
		CurrentVehicleId = fields.CurrentVehicleId,
		BasePads = cleanBasePads(fields.BasePads),
		Deck = cleanDeck(fields.Deck),
		Field = fields.Field == true,
	}
end

----------------------------------------------------------------------
-- 소환 창
----------------------------------------------------------------------

-- 지금 소환 창 상태(VehicleUiState.summonCompute). 서버 값(진영·스폰 단계·스냅샷·해금 표)과 로컬 값(마지막 결과)으로 계산한다.
local function computeSummon(s: State, now: number): VehicleUiState.SummonViewModel
	local profile: any = if s.data ~= nil then s.data.getProfile() else nil
	return VehicleUiState.summonCompute({
		Faction = readString(s.player, Names.Attr.Faction),
		MilitaryFaction = Names.Faction.Military,
		Phase = readString(s.player, Names.Attr.SpawnPhase),
		AlivePhase = SpawnFlow.Phase.Alive,
		Registry = VehiclesData,
		Cfg = s.vehicleConfig,
		Strings = s.config.Strings,
		Unlocked = if profile ~= nil then profile.Unlocked else nil,
		Snapshot = s.snapshot,
		Now = now,
		Result = s.result,
	})
end

local function stopPolling(s: State)
	s.pollToken += 1
end

-- 창을 닫는다(진영·단계 변경으로 열기 버튼이 사라졌을 때도). 폴링을 멈추고 낡은 스냅샷을 비운다.
local function closeWindow(s: State)
	s.open = false
	s.snapshot = nil
	stopPolling(s)
	local view = s.summonView
	if view ~= nil then
		view:SetOpen(false)
	end
end

-- 서버 값 + 로컬 상태로 소환 창 상태를 계산해서 View 에 반영한다.
local function refreshSummon(s: State)
	local view = s.summonView
	if view == nil or s.destroyed then
		return
	end
	local viewModel = computeSummon(s, serverNow())
	if s.open and not viewModel.ButtonVisible then
		closeWindow(s) -- 군대가 아니게 되었거나 죽었다: 열린 창도 닫는다
	end
	view:Render(viewModel)
end

-- 새로 받은 스냅샷을 Seq 규칙으로 채택한다. 형식이 틀리거나 낡은 값은 무시한다. 채택했으면 true.
local function adoptSnapshot(s: State, raw: any): boolean
	local snapshot = cleanSnapshot(raw)
	if snapshot == nil or s.destroyed or not s.open then
		return false
	end
	if not VehicleUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then
		return false
	end
	s.lastSeq = snapshot.Seq
	s.snapshot = snapshot
	return true
end

-- 스냅샷을 한 번 조회해서 채택한다(서버 호출 제한·통신 오류·nil 응답은 조용히 넘긴다 — 다음 폴링이 다시 묻는다). 창이 열린 동안에만 쓴다.
local function fetchSnapshot(s: State)
	local ok, result = pcall(Net.invokeServer, Names.Remote.VehicleGetState)
	if not ok then
		Log.warn(LOG_TAG, "차량 상태를 조회하지 못했다: %s", tostring(result))
		return
	end
	if adoptSnapshot(s, result) then
		refreshSummon(s)
	end
end

-- 창이 열려 있는 동안 SnapshotPollSeconds 마다 조회한다(열자마자 한 번). 창을 닫으면(pollToken 이 바뀌면) 멈춘다.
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
	local view = s.summonView
	if view == nil or s.destroyed or s.open then
		return
	end
	if not computeSummon(s, serverNow()).ButtonVisible then
		return -- 군대가 아니거나 죽었다
	end
	local shop = s.controllers.ShopController
	if shop ~= nil and type(shop.openVehicles) == "function" and shop.openVehicles() then
		return
	end
	s.open = true
	s.result = nil
	view:SetOpen(true)
	refreshSummon(s)
	startPolling(s)
end

-- 같은 프레임에 여러 번 일어난 변경(Attribute 여러 개·프로필 등)을 한 번의 갱신으로 합친다.
local function requestRefresh(s: State)
	if s.refreshQueued or s.destroyed then
		return
	end
	s.refreshQueued = true
	task.defer(function()
		s.refreshQueued = false
		refreshSummon(s)
	end)
end

-- 서버 응답 (ok: boolean, code: string) → 결과 코드. nil(호출 제한)·통신 오류·형식 불량은 Error 로 바꾼다.
local function resultCode(called: boolean, accepted: any, code: any): string
	if not called or type(accepted) ~= "boolean" then
		return CODE_ERROR
	end
	if Validate.string(code, nil, 1) then
		return code :: string
	end
	return if accepted then CODE_OK else CODE_ERROR
end

-- 결과 메시지를 ResultClearSeconds 뒤에 지운다(그때 다시 그린다). 새 결과가 나오면 낡은 예약은 무시된다.
local function scheduleResultClear(s: State)
	s.resultToken += 1
	local token = s.resultToken
	task.delay(s.resultClearSeconds, function()
		if s.destroyed or s.resultToken ~= token then
			return
		end
		refreshSummon(s)
	end)
end

-- 줄의 소환 버튼: 서버에 차량 ID 문자열 하나만 보낸다(진영·해금·패드·쿨다운은 서버가 읽는다). 응답을 기다리는 동안 다시 누를 수 없다.
local function onSummonPressed(s: State, vehicleId: any)
	if s.destroyed or s.busy or not s.open or type(vehicleId) ~= "string" then
		return
	end
	local allowed = false
	for _, row in computeSummon(s, serverNow()).Rows do
		if row.VehicleId == vehicleId then
			allowed = row.CanSummon -- 누를 수 없는 줄은 보내지 않는다(편의. 서버가 어차피 다시 검증한다)
			break
		end
	end
	if not allowed then
		return
	end
	s.busy = true

	-- 응답: (ok: boolean, code: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code
	if s.snapshot ~= nil and s.snapshot.Field then
		called, accepted, code = pcall(Net.invokeServer, Names.Remote.VehicleSummon, vehicleId, "Nearby")
	else
		called, accepted, code = pcall(Net.invokeServer, Names.Remote.VehicleSummon, vehicleId)
	end
	if not called then
		Log.warn(LOG_TAG, "차량 소환 요청 실패: %s", tostring(accepted))
	end

	s.busy = false
	if s.destroyed then
		return
	end
	s.result = { Code = resultCode(called, accepted, code), At = serverNow() }
	scheduleResultClear(s)
	refreshSummon(s)
	if s.open then
		fetchSnapshot(s) -- 소환 결과(쿨다운·현재 차량·패드 점유)를 곧바로 다시 보여 준다
	end
end

local function onClosePressed(s: State)
	if s.destroyed then
		return
	end
	closeWindow(s)
	refreshSummon(s)
end

local function onOpenPressed(s: State)
	openWindow(s)
end

-- PC V 키: 창 열기/닫기. 처리된 입력(채팅·메뉴)·글자 입력 중이면 무시하고, 열기 버튼이 보일 때(군대·살아 있음)만 동작한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if input.KeyCode ~= Enum.KeyCode.V then
		return
	end
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then
		return
	end
	if s.open then
		onClosePressed(s)
	else
		openWindow(s)
	end
end

----------------------------------------------------------------------
-- 운전 HUD
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

-- 항공기 운전석이면 PC 하차 안내에 보일 키 이름(Config.Aircraft.Client.Keys.Exit). 항공기는 운전 중 Space 를 상승에 쓰고 기본 점프(= 하차)는 막히므로(6c, AircraftDriveController)
-- 6a 기본 안내(Space) 대신 이 키를 보인다. 항공기 운전석이 아니면 nil(6a 와 같다).
local function aircraftExitKey(s: State, role: string?, vehicle: Model): string?
	if role ~= "Driver" then
		return nil
	end
	local vehicleId = readString(vehicle, Names.Attr.VehicleId)
	local info: any = if vehicleId ~= nil then (VehiclesData.Info :: any)[vehicleId] else nil
	if type(info) ~= "table" or info.Class ~= "Air" then
		return nil
	end
	local aircraft: any = s.config.Aircraft
	local client: any = if type(aircraft) == "table" then aircraft.Client else nil
	local keys: any = if type(client) == "table" then client.Keys else nil
	local key: any = if type(keys) == "table" then keys.Exit else nil
	if Validate.string(key, nil, 1) then
		return key :: string
	end
	return nil
end

-- (7a 추가) 함선 운전 중 항행 불가 구간에 막혀 있는가(ShipDriveController.getShipInfo().Blocked). 컨트롤러·함수가 없거나 운전 중이 아니면 false.
local function shipNavBlocked(s: State): boolean
	local ship: any = s.controllers.ShipDriveController
	if ship == nil or type(ship.getShipInfo) ~= "function" then
		return false
	end
	local info: any = ship.getShipInfo()
	return type(info) == "table" and info.Blocked == true
end

-- 지금 HUD 상태(VehicleUiState.hudCompute). 내 좌석(역할)·차량 Attribute(내구도)·차량 속도로 계산한다.
local function computeHud(s: State): VehicleUiState.HudViewModel
	local seat, vehicle = seatedVehicle(s.player)
	local role: string? = nil
	local speed: number? = nil
	local health: number? = nil
	local maxHealth: number? = nil
	local exitKey: string? = nil
	if seat ~= nil and vehicle ~= nil then
		local seatRole = readString(seat, Names.Attr.VehicleSeatRole)
		if seatRole == "Driver" or seatRole == "Passenger" then
			role = seatRole
		end
		exitKey = aircraftExitKey(s, role, vehicle)
		local root = vehicle.PrimaryPart
		if root ~= nil then
			local velocity: any = root.AssemblyLinearVelocity
			if typeof(velocity) == "Vector3" then
				local x, z = velocity.X, velocity.Z
				if Validate.finite(x) and Validate.finite(z) then
					speed = math.sqrt(x * x + z * z)
				end
			end
		end
		health = readNumber(vehicle, Names.Attr.VehicleHealth)
		maxHealth = readNumber(vehicle, Names.Attr.VehicleMaxHealth)
	end
	return VehicleUiState.hudCompute({
		Role = role,
		SpeedStuds = speed,
		Health = health,
		MaxHealth = maxHealth,
		IsTouch = s.mobile,
		Cfg = s.vehicleConfig,
		Ui = s.config.Ui.VehicleHud,
		Strings = s.config.Strings,
		ExitKey = exitKey,
		NavBlocked = shipNavBlocked(s),
	})
end

local function refreshHud(s: State)
	local view = s.hudView
	if view == nil or s.destroyed then
		return
	end
	view:Render(computeHud(s))
end

local onSeatChanged -- 아래에서 정의(Heartbeat 가 이벤트를 놓쳤을 때 다시 부른다)

-- 차량에 앉아 있는 동안만 Heartbeat 하나(속도·내구도 글자 갱신)
local function onHeartbeat(s: State, dt: number)
	if s.destroyed then
		stopTicking(s)
		return
	end
	local _, vehicle = seatedVehicle(s.player)
	if vehicle ~= s.hudVehicle then
		onSeatChanged(s) -- 이벤트를 놓쳤을 때의 안전장치
		return
	end
	s.hudAccumulator += dt
	if s.hudAccumulator >= s.hudInterval then
		s.hudAccumulator = 0
		refreshHud(s)
	end
end

-- 앉은 차량이 바뀌었다(또는 내렸다): 차량 Attribute 구독·Heartbeat 를 맞추고 HUD 를 다시 그린다.
function onSeatChanged(s: State)
	if s.destroyed then
		return
	end
	local _, vehicle = seatedVehicle(s.player)
	if vehicle ~= s.hudVehicle then
		s.hudVehicle = vehicle
		s.vehicleJanitor:Cleanup()
		if vehicle ~= nil then
			for _, attribute in { Names.Attr.VehicleHealth, Names.Attr.VehicleMaxHealth } do
				s.vehicleJanitor:Add(vehicle:GetAttributeChangedSignal(attribute):Connect(function()
					refreshHud(s)
				end))
			end
		end
	end
	if vehicle ~= nil then
		if s.heartbeat == nil then
			s.hudAccumulator = 0
			s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
				onHeartbeat(s, dt)
			end)
		end
	else
		stopTicking(s)
	end
	refreshHud(s)

	-- 탑승 중에는 4단계 전투 HUD·입력이 막힌다: 좌석 변화(Attribute 가 아니다)를 전투 컨트롤러에 알린다(없으면 건너뛴다)
	local combat: any = s.controllers.CombatController
	if combat ~= nil and type(combat.refreshAlive) == "function" then
		combat.refreshAlive()
	end
end

-- 내 캐릭터가 바뀌었다(또는 처음): 그 Humanoid 의 좌석 변화를 지켜본다.
local function bindHumanoid(s: State, humanoid: Humanoid)
	s.characterJanitor:Add(humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
		onSeatChanged(s)
	end))
	s.characterJanitor:Add(humanoid.Seated:Connect(function()
		onSeatChanged(s)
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
					onSeatChanged(s)
				end
			end)
		end
	end
	onSeatChanged(s)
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
	local mobile = isMobile()
	local mobileChanged = mobile ~= s.mobile
	s.mobile = mobile
	local summon = s.summonView
	if summon ~= nil then
		summon:SetLayout(screen, mobile)
	end
	local hud = s.hudView
	if hud ~= nil then
		hud:SetLayout(screen, mobile)
	end
	if mobileChanged then
		refreshHud(s)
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

-- View 둘을 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupViews(s: State, playerGui: Instance)
	local summon = VehicleSummonView.new({ Parent = playerGui, Config = s.config })
	s.summonView = summon
	s.janitor:Add(summon)
	s.janitor:Add(summon.OpenPressed:Connect(function()
		onOpenPressed(s)
	end))
	s.janitor:Add(summon.ClosePressed:Connect(function()
		onClosePressed(s)
	end))
	s.janitor:Add(summon.SummonPressed:Connect(function(vehicleId: any)
		onSummonPressed(s, vehicleId)
	end))

	local hud = VehicleHudView.new({ Parent = playerGui, Config = s.config })
	s.hudView = hud
	s.janitor:Add(hud)
	s.janitor:Add(hud.ExitPressed:Connect(function()
		if not s.destroyed then
			Net.fireServer(Names.Remote.VehicleExit) -- 인자 없음. 서버가 좌석이 있을 때만 내려놓는다
		end
	end))

	watchCamera(s)
	refreshSummon(s) -- 접속 직후: 진영을 고르기 전에는 열기 버튼이 보이지 않는다
	refreshHud(s)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopPolling(s)
	stopTicking(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.vehicleJanitor:Cleanup()
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	s.summonView = nil
	s.hudView = nil
end

local VehicleController = {
	Name = "VehicleController",
	Priority = 69,
}

function VehicleController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "VehicleController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local vehicleConfig: any = config.Vehicle
	assert(
		type(vehicleConfig) == "table" and type(vehicleConfig.Client) == "table",
		"VehicleController: Config.Vehicle.Client 가 없다"
	)
	local client: any = vehicleConfig.Client

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		vehicleJanitor = Janitor.new(),
		config = config,
		vehicleConfig = vehicleConfig,
		data = ctx.Controllers.DataController,
		controllers = ctx.Controllers,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Vehicle.Client"),
		pollSeconds = requiredSetting(client, "SnapshotPollSeconds", "Config.Vehicle.Client"),
		resultClearSeconds = requiredSetting(client, "ResultClearSeconds", "Config.Vehicle.Client"),
		hudInterval = requiredSetting(client, "HudRefreshInterval", "Config.Vehicle.Client"),
		summonView = nil,
		hudView = nil,
		snapshot = nil,
		lastSeq = nil,
		result = nil,
		resultToken = 0,
		open = false,
		busy = false,
		pollToken = 0,
		mobile = isMobile(),
		hudVehicle = nil,
		heartbeat = nil,
		hudAccumulator = 0,
		refreshQueued = false,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 입력(PC V 키). 열기 버튼·소환 버튼·하차 버튼은 View 신호로 들어온다.
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))

	-- 내 진영·스폰 단계가 바뀔 때, 새 프로필 보기(해금)가 채택될 때만 소환 창을 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			requestRefresh(s)
		end))
	end
	if s.data ~= nil then
		s.janitor:Add(s.data.ProfileChanged:Connect(function()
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
		setupViews(s, playerGui)
	end
end

function VehicleController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.summonView ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 차량 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupViews(s, playerGui)
end

-- 시험·점검용 읽기 전용 접근
function VehicleController.getSummonView(): VehicleSummonView.View?
	local s = state
	return if s ~= nil then s.summonView else nil
end

function VehicleController.getHudView(): VehicleHudView.View?
	local s = state
	return if s ~= nil then s.hudView else nil
end

function VehicleController.getState(): { Open: boolean, Ticking: boolean, Seated: boolean, LastSeq: number? }?
	local s = state
	if s == nil then
		return nil
	end
	return { Open = s.open, Ticking = s.heartbeat ~= nil, Seated = s.hudVehicle ~= nil, LastSeq = s.lastSeq }
end

return VehicleController
