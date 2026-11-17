--!strict
-- [Roblox · 클라이언트] 항공 HUD·입력 컨트롤러 (Priority 72). 계약: docs/stages/stage-6c.md §3.4·§3.8·§7, 결정 D-161·D-165·D-167.
-- 사양: "PC 와 모바일 모두 지원." "서버 권한: 하차·발사의 확정은 서버에서만."
-- 하는 일: (1) 항공기 운전석에 앉은 동안 항공 HUD(고도·대기 속도·지상/비행 중·고도 한계 경고·PC 조종 안내·터치 기수 올림/내림·무기 전환 버튼)를 AircraftHudState.compute 결과대로 보인다.
--          갱신 = 좌석 변화(이벤트) + 운전 중 Heartbeat 누적기(Config.Aircraft.Client.HudRefreshInterval). 숫자(고도·속도·지상 여부)는 AircraftDriveController.getFlightInfo() 가 준다.
--          (2) 하차 키(Config.Aircraft.Client.Keys.Exit): 항공기 좌석에 앉아 있고 다른 UI 가 처리한 입력이 아니며 글자 입력 중이 아닐 때 Vehicle.Exit 를 서버에 보낸다(서버가 좌석을 다시 확인한다).
--          (3) 무기 슬롯 키(Keys.Slot[1..2] 직접, Keys.CycleSlot 순환)와 터치 전환 버튼 → VehicleWeaponController.setActiveSlot/cycleSlot(운전석에서만).
--          (4) 터치 기수 올림(상승)·내림(하강) 버튼: 누르고 있는 동안 AircraftDriveController.setTouchLift(+1 / -1)(둘 다 누르면 0).
-- 하지 않는 일: 조종·제약(AircraftDriveController), 6a 운전 HUD(VehicleController), 6b 무기 HUD·발사(VehicleWeaponController), 하차의 확정(서버가 좌석을 비운다 — 결과는 Humanoid.SeatPart 로 보인다).
-- 외부에 공개하는 함수는 없다(시험용 getView·getState 만). 컨트롤러끼리 require 하지 않고 ctx.Controllers 로 부른다(없으면 건너뛴다).
--
-- 수명주기: Init 에서 View·입력·Attribute 구독을 연결한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
-- Heartbeat 연결은 "항공기 운전석에 앉아 있는 동안만" 하나다(HUD 숫자 갱신). 그 밖에는 연결이 없다.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local AircraftHudState = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftHudState"))
local VehicleWeapon = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeapon"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local AircraftHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("AircraftHudView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 내가 앉은 항공기 좌석
type SeatInfo = {
	Seat: BasePart,
	Vehicle: Model,
	VehicleId: string,
	Role: string?, -- "Driver" | "Passenger"
	Fighter: boolean,
	Bomber: boolean, -- Config.Aircraft.Bomber.Bases(PC 키는 전투기와 같고 자세 규칙·안내가 다르다, D-371)
	FlightModel: string?, -- Data/Vehicles.Info[ID].FlightModel
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터(Humanoid)에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	config: any, -- 집계 Config
	aircraft: any, -- Config.Aircraft
	controllers: { [string]: any }, -- 다른 컨트롤러(AircraftDriveController·VehicleWeaponController 를 이름으로 부른다. 없으면 건너뛴다)
	waitTimeout: number,
	hudInterval: number,
	exitKey: any, -- Enum.KeyCode (Keys.Exit)
	slotKeys: { any }, -- Enum.KeyCode 목록(Keys.Slot[1..])
	cycleKey: any, -- Enum.KeyCode (Keys.CycleSlot)
	view: AircraftHudView.View?,
	driving: boolean, -- 항공기 운전석에 앉아 있다(HUD·Heartbeat 가 켜진 상태)
	heartbeat: RBXScriptConnection?, -- 운전 중에만 연결
	hudAccumulator: number, -- 마지막 HUD 갱신 뒤 흐른 시간
	mobile: boolean, -- 터치 UI 판정(FlightController.isMobile 과 같은 규칙, D-097)
	upHeld: boolean, -- 터치 상승 버튼을 누르고 있다
	downHeld: boolean,
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "Aircraft"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(section: any, key: string, label: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"AircraftController: " .. label .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function keyCodeOf(name: any, label: string): any
	assert(type(name) == "string", "AircraftController: " .. label .. " 는 키 이름이어야 한다")
	local found, code = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	assert(found and code ~= nil, "AircraftController: " .. label .. " 가 Enum.KeyCode 이름이 아니다")
	return code
end

-- 터치 UI 를 켤지 판정: 터치가 가능하면 키보드·마우스 연결 여부와 관계없이 표시(FlightController.isMobile 과 같은 규칙)
local function isMobile(): boolean
	return UserInputService.TouchEnabled
end

local function readString(instance: Instance, attribute: string): string?
	local value = instance:GetAttribute(attribute)
	if Validate.string(value, nil, 1) then
		return value :: string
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

-- 내가 앉은 좌석이 항공기(Data/Vehicles 의 Class "Air")의 것이면 그 정보, 아니면 nil.
local function seatedAircraft(s: State): SeatInfo?
	local character = s.player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	if seat == nil or not seat:IsA("BasePart") then
		return nil
	end
	local vehicle = vehicleOf(seat)
	if vehicle == nil then
		return nil
	end
	local vehicleId = readString(vehicle, Names.Attr.VehicleId)
	local info: any = if vehicleId ~= nil then (VehiclesData.Info :: any)[vehicleId] else nil
	if vehicleId == nil or type(info) ~= "table" or info.Class ~= "Air" then
		return nil
	end
	local role = readString(seat, Names.Attr.VehicleSeatRole)
	if role ~= "Driver" and role ~= "Passenger" then
		role = nil
	end
	local flightModel: any = info.FlightModel
	return {
		Seat = seat,
		Vehicle = vehicle,
		VehicleId = vehicleId,
		Fighter = s.aircraft.Fighter.Bases[info.EquipmentBase or vehicleId] == true,
		Bomber = s.aircraft.Bomber.Bases[info.EquipmentBase or vehicleId] == true,
		Role = role,
		FlightModel = if type(flightModel) == "string" then flightModel else nil,
	}
end

-- 이 항공기의 무기 슬롯 수(Data/Vehicles.Info[ID].Weapons 길이, 없으면 0)
local function slotCountOf(vehicleId: string): number
	return #VehicleWeapon.weaponsOf(VehiclesData, vehicleId)
end

----------------------------------------------------------------------
-- 화면
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

-- 다른 컨트롤러의 함수를 이름으로 부른다(컨트롤러나 함수가 없으면 nil)
local function callController(s: State, controllerName: string, functionName: string, ...: any): any
	local controller: any = s.controllers[controllerName]
	if controller ~= nil and type(controller[functionName]) == "function" then
		return controller[functionName](...)
	end
	return nil
end

-- 터치 상승/하강 눌림을 운전 컨트롤러에 전한다(둘 다 누르면 0)
local function applyTouchLift(s: State)
	local lift = (if s.upHeld then 1 else 0) - (if s.downHeld then 1 else 0)
	callController(s, "AircraftDriveController", "setTouchLift", lift)
end

-- 지금 HUD 상태(AircraftHudState.compute). 내 좌석(역할)·Data(기종·무기 슬롯 수)·운전 컨트롤러의 계산값(고도·속도·지상)으로 만든다.
local function computeHud(s: State): AircraftHudState.ViewModel
	local info = seatedAircraft(s)
	local flight: any = if info ~= nil and info.Role == "Driver"
		then callController(s, "AircraftDriveController", "getFlightInfo")
		else nil
	local vehicleClient: any = s.config.Vehicle.Client
	return AircraftHudState.compute({
		Role = if info ~= nil then info.Role else nil,
		FlightModel = if info ~= nil then info.FlightModel else nil,
		Speed = if flight ~= nil then flight.Speed else nil,
		Altitude = if flight ~= nil then flight.Altitude else nil,
		Grounded = if flight ~= nil then flight.Grounded else nil,
		FighterKeys = info
			and info.Fighter
			and s.config.DesktopControls.Enabled
			and s.config.DesktopControls.FighterKeys,
		Bomber = info ~= nil and info.Bomber,
		GearDown = if info and (info.FlightModel == "Rotary" or info.Fighter)
			then info.Vehicle:GetAttribute(s.config.Helicopter.Gear.Attribute) ~= false
			else nil,
		IsTouch = s.mobile,
		SlotCount = if info ~= nil then slotCountOf(info.VehicleId) else 0,
		SpeedDisplayScale = vehicleClient.SpeedDisplayScale,
		Cfg = s.aircraft,
		Strings = s.config.Strings,
	})
end

local function refreshHud(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	view:Render(computeHud(s))
end

local onSeatChanged -- 아래에서 정의(Heartbeat 가 이벤트를 놓쳤을 때 다시 부른다)
local applyLayout -- 아래에서 정의(Heartbeat 가 입력 장치 변경을 감지하면 다시 부른다)

-- 항공기 운전석에 앉아 있는 동안만 Heartbeat 하나(고도·속도 글자 갱신)
local function onHeartbeat(s: State, dt: number)
	if s.destroyed then
		stopTicking(s)
		return
	end
	local info = seatedAircraft(s)
	if info == nil or info.Role ~= "Driver" then
		onSeatChanged(s) -- 이벤트를 놓쳤을 때의 안전장치
		return
	end
	-- 비행 중 키보드·마우스를 연결/뗀 경우(해상도 변화 없음)에도 터치/PC 판정을 따라간다(6b VehicleWeaponController 와 같은 방식)
	if isMobile() ~= s.mobile then
		applyLayout(s)
	end
	s.hudAccumulator += dt
	if s.hudAccumulator >= s.hudInterval then
		s.hudAccumulator = 0
		refreshHud(s)
	end
end

-- 앉은 자리가 바뀌었다(또는 내렸다): 운전 중 여부·Heartbeat 를 맞추고 HUD 를 다시 그린다.
function onSeatChanged(s: State)
	if s.destroyed then
		return
	end
	local info = seatedAircraft(s)
	local driving = info ~= nil and info.Role == "Driver"
	if driving then
		if s.heartbeat == nil then
			s.hudAccumulator = 0
			s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
				onHeartbeat(s, dt)
			end)
		end
	else
		stopTicking(s)
		-- 내리면 눌려 있던 터치 버튼은 끝난다(버튼이 사라져 뗌 신호가 안 올 수 있다)
		if s.upHeld or s.downHeld then
			s.upHeld, s.downHeld = false, false
			applyTouchLift(s)
		end
	end
	s.driving = driving
	refreshHud(s)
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

-- 화면 크기·터치 여부를 View 에 알린다(실제 px. 배율로 나누고 다른 HUD 자리를 모아 겹침 없이 배치하는 것은 View 가 한다).
function applyLayout(s: State)
	local view = s.view
	local camera = workspace.CurrentCamera
	if view == nil or camera == nil then
		return
	end
	local size = camera.ViewportSize
	local mobile = isMobile()
	local mobileChanged = mobile ~= s.mobile
	s.mobile = mobile
	view:SetLayout({ w = size.X, h = size.Y }, mobile, nil)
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
-- 입력
----------------------------------------------------------------------

-- PC 키: 하차(항공기 좌석이면 운전석·승객석 모두)·무기 슬롯(운전석만). 다른 UI 가 처리한 입력·글자 입력 중이면 무시한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if s.destroyed or input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	local code = input.KeyCode
	if
		gameProcessed
		or UserInputService:GetFocusedTextBox() ~= nil
		or GuiService.MenuIsOpen
		or s.player:GetAttribute(Names.Attr.DevToolsInputActive) == true
	then
		return
	end
	local info = seatedAircraft(s)
	if info == nil then
		return
	end
	if code == s.exitKey then
		Net.fireServer(Names.Remote.VehicleExit) -- 인자 없음. 서버가 좌석이 있을 때만 내려놓는다
		return
	end
	if info.Role ~= "Driver" then
		return -- 무기 슬롯은 운전석에서만(승객은 사격하지 않는다 — 서버도 거절)
	end
	if info.Fighter and code == Enum.KeyCode[s.aircraft.Fighter.Keys.Gear] then
		Net.fireServer(Names.Remote.VehicleGear)
		return
	end
	local keyboardFighter = info.Fighter and s.config.DesktopControls.Enabled and s.config.DesktopControls.FighterKeys
	if code == s.cycleKey and info.FlightModel ~= "Rotary" and not keyboardFighter then
		callController(s, "VehicleWeaponController", "cycleSlot", 1)
		return
	end
	for index, key in s.slotKeys do
		if code == key then
			callController(s, "VehicleWeaponController", "setActiveSlot", index)
			return
		end
	end
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = AircraftHudView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.UpPressed:Connect(function()
		if not s.destroyed and s.driving then
			s.upHeld = true
			applyTouchLift(s)
		end
	end))
	s.janitor:Add(view.UpReleased:Connect(function()
		if not s.destroyed then
			s.upHeld = false
			applyTouchLift(s)
		end
	end))
	s.janitor:Add(view.DownPressed:Connect(function()
		if not s.destroyed and s.driving then
			s.downHeld = true
			applyTouchLift(s)
		end
	end))
	s.janitor:Add(view.DownReleased:Connect(function()
		if not s.destroyed then
			s.downHeld = false
			applyTouchLift(s)
		end
	end))
	s.janitor:Add(view.SwitchPressed:Connect(function()
		if not s.destroyed and s.driving then
			callController(s, "VehicleWeaponController", "cycleSlot", 1)
		end
	end))
	watchCamera(s)
	refreshHud(s) -- 접속 직후: 숨김 상태(또는 이미 탄 상태)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopTicking(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	s.view = nil
	if state == s then
		state = nil
	end
end

local AircraftController = {
	Name = "AircraftController",
	Priority = 72,
}

function AircraftController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "AircraftController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local aircraft: any = config.Aircraft
	assert(
		type(aircraft) == "table" and type(aircraft.Client) == "table" and type(aircraft.Client.Keys) == "table",
		"AircraftController: Config.Aircraft.Client.Keys 가 없다"
	)
	local client: any = aircraft.Client
	local keys: any = client.Keys
	assert(
		type(config.Ui) == "table"
			and type(config.Ui.AircraftHud) == "table"
			and type(config.Strings) == "table"
			and type(config.Strings.Aircraft) == "table"
			and type(config.Vehicle) == "table"
			and type(config.Vehicle.Client) == "table",
		"AircraftController: Config.Ui.AircraftHud·Strings.Aircraft·Vehicle.Client 가 없다"
	)
	assert(type(keys.Slot) == "table", "AircraftController: Config.Aircraft.Client.Keys.Slot 이 없다")
	local slotKeys: { any } = {}
	for index, name in keys.Slot do
		slotKeys[index] = keyCodeOf(name, "Config.Aircraft.Client.Keys.Slot[" .. tostring(index) .. "]")
	end

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		config = config,
		aircraft = aircraft,
		controllers = ctx.Controllers,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Aircraft.Client"),
		hudInterval = requiredSetting(client, "HudRefreshInterval", "Config.Aircraft.Client"),
		exitKey = keyCodeOf(keys.Exit, "Config.Aircraft.Client.Keys.Exit"),
		slotKeys = slotKeys,
		cycleKey = keyCodeOf(keys.CycleSlot, "Config.Aircraft.Client.Keys.CycleSlot"),
		view = nil,
		driving = false,
		heartbeat = nil,
		hudAccumulator = 0,
		mobile = isMobile(),
		upHeld = false,
		downHeld = false,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 입력(PC 하차·무기 슬롯 키). 터치 버튼은 View 신호로 들어온다.
	s.janitor:Add(UserInputService.InputChanged:Connect(function(input: InputObject, gameProcessed: boolean)
		if
			s.destroyed
			or gameProcessed
			or input.UserInputType ~= Enum.UserInputType.MouseWheel
			or UserInputService:GetFocusedTextBox() ~= nil
			or GuiService.MenuIsOpen
			or s.player:GetAttribute(Names.Attr.DevToolsInputActive) == true
		then
			return
		end
		local info = seatedAircraft(s)
		local step = math.sign(input.Position.Z)
		if info and info.Role == "Driver" and slotCountOf(info.VehicleId) > 1 and step ~= 0 then
			callController(s, "VehicleWeaponController", "cycleSlot", step)
		end
	end))
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))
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

function AircraftController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 항공 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupView(s, playerGui)
end

-- 시험·점검용 읽기 전용 접근
function AircraftController.getView(): AircraftHudView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function AircraftController.getState(): { Driving: boolean, Ticking: boolean, UpHeld: boolean, DownHeld: boolean }?
	local s = state
	if s == nil then
		return nil
	end
	return { Driving = s.driving, Ticking = s.heartbeat ~= nil, UpHeld = s.upHeld, DownHeld = s.downHeld }
end

return AircraftController
