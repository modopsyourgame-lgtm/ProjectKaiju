--!strict
-- [Roblox · 클라이언트] 함선 HUD·입력 컨트롤러 (Priority 74). 계약: docs/stages/stage-7a.md §3.8·§7, 결정 D-184.
-- 사양: "PC 와 모바일 모두 지원." "서버 권한: 발사의 확정은 서버에서만."
-- 하는 일: (1) 함선 운전석에 앉은 동안 함선 HUD(PC 조종 안내 알약 · 터치 무기 전환 버튼)를 ShipHudState.compute 결과대로 보인다.
--          갱신 = 좌석 변화(이벤트) + 운전 중 Heartbeat 누적기(Config.Ship.Client.HudRefreshInterval).
--          (2) 무기 슬롯 키(Config.Ship.Client.Keys.Slot[1..2] 직접, Keys.CycleSlot 순환)와 터치 전환 버튼 → VehicleWeaponController.setActiveSlot/cycleSlot(함선 운전석에서만).
-- 하지 않는 일: 조종·제약·항행 마스크(ShipDriveController), 6a 운전 HUD(속도·내구도·하차·'항행 불가 구간' 경고 = VehicleController), 6b 무기 HUD·발사(VehicleWeaponController),
--          하차(기본 점프 = 좌석에서 내려옴. 함선은 Space 를 쓰지 않아 키를 먹지 않는다).
-- 외부에 공개하는 함수는 없다(시험용 getView·getState 만). 컨트롤러끼리 require 하지 않고 ctx.Controllers 로 부른다(없으면 건너뛴다).
--
-- 수명주기: Init 에서 View·입력·Attribute 구독을 연결한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
-- Heartbeat 연결은 "함선 운전석에 앉아 있는 동안만" 하나다(HUD 갱신·입력 장치 변경 감지). 그 밖에는 연결이 없다.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local VehiclesData = require(Shared:WaitForChild("Data"):WaitForChild("Vehicles"))
local ShipHudState = require(Shared:WaitForChild("Logic"):WaitForChild("ShipHudState"))
local VehicleWeapon = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeapon"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local ShipHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("ShipHudView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 내가 앉은 함선 좌석
type SeatInfo = {
	Seat: BasePart,
	Vehicle: Model,
	VehicleId: string,
	Role: string?, -- "Driver" | "Passenger"
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터(Humanoid)에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	config: any, -- 집계 Config
	ship: any, -- Config.Ship
	controllers: { [string]: any }, -- 다른 컨트롤러(VehicleWeaponController 를 이름으로 부른다. 없으면 건너뛴다)
	waitTimeout: number,
	hudInterval: number,
	slotKeys: { any }, -- Enum.KeyCode 목록(Keys.Slot[1..])
	cycleKey: any, -- Enum.KeyCode (Keys.CycleSlot)
	view: ShipHudView.View?,
	driving: boolean, -- 함선 운전석에 앉아 있다(HUD·Heartbeat 가 켜진 상태)
	heartbeat: RBXScriptConnection?, -- 운전 중에만 연결
	hudAccumulator: number, -- 마지막 HUD 갱신 뒤 흐른 시간
	mobile: boolean, -- 터치 UI 판정(D-097 과 같은 규칙)
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "Ship"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(section: any, key: string, label: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"ShipController: " .. label .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function keyCodeOf(name: any, label: string): any
	assert(type(name) == "string", "ShipController: " .. label .. " 는 키 이름이어야 한다")
	local found, code = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	assert(found and code ~= nil, "ShipController: " .. label .. " 가 Enum.KeyCode 이름이 아니다")
	return code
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

-- 내가 앉은 좌석이 함선(Data/Vehicles 의 Class "Ship")의 것이면 그 정보, 아니면 nil.
local function seatedShip(player: Player): SeatInfo?
	local character = player.Character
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
	if vehicleId == nil or type(info) ~= "table" or info.Class ~= "Ship" then
		return nil
	end
	local role = readString(seat, Names.Attr.VehicleSeatRole)
	if role ~= "Driver" and role ~= "Passenger" then
		role = nil
	end
	return { Seat = seat, Vehicle = vehicle, VehicleId = vehicleId, Role = role }
end

-- 이 함선의 무기 슬롯 수(Data/Vehicles.Info[ID].Weapons 길이, 없으면 0)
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

-- 지금 HUD 상태(ShipHudState.compute). 내 좌석(역할)·Data(무기 슬롯 수)로 만든다.
local function computeHud(s: State): ShipHudState.ViewModel
	local info = seatedShip(s.player)
	return ShipHudState.compute({
		Role = if info ~= nil then info.Role else nil,
		IsShip = info ~= nil,
		SlotCount = if info ~= nil then slotCountOf(info.VehicleId) else 0,
		IsTouch = s.mobile,
		Cfg = s.ship,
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

-- 함선 운전석에 앉아 있는 동안만 Heartbeat 하나(HUD 갱신)
local function onHeartbeat(s: State, dt: number)
	if s.destroyed then
		stopTicking(s)
		return
	end
	local info = seatedShip(s.player)
	if info == nil or info.Role ~= "Driver" then
		onSeatChanged(s) -- 이벤트를 놓쳤을 때의 안전장치
		return
	end
	-- 운전 중 키보드·마우스를 연결/뗀 경우(해상도 변화 없음)에도 터치/PC 판정을 따라간다(6b VehicleWeaponController 와 같은 방식)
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
	local info = seatedShip(s.player)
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

-- PC 키: 무기 슬롯(함선 운전석만). 다른 UI 가 처리한 입력·글자 입력 중이면 무시한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if s.destroyed or input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	local code = input.KeyCode
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end
	local info = seatedShip(s.player)
	if info == nil or info.Role ~= "Driver" then
		return -- 무기 슬롯은 운전석에서만(승객은 사격하지 않는다 — 서버도 거절)
	end
	if code == s.cycleKey then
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
	local view = ShipHudView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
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

local ShipController = {
	Name = "ShipController",
	Priority = 74,
}

function ShipController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "ShipController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ship: any = config.Ship
	assert(
		type(ship) == "table" and type(ship.Client) == "table" and type(ship.Client.Keys) == "table",
		"ShipController: Config.Ship.Client.Keys 가 없다"
	)
	local client: any = ship.Client
	local keys: any = client.Keys
	assert(
		type(config.Ui) == "table"
			and type(config.Ui.ShipHud) == "table"
			and type(config.Strings) == "table"
			and type(config.Strings.Ship) == "table",
		"ShipController: Config.Ui.ShipHud·Strings.Ship 이 없다"
	)
	assert(type(keys.Slot) == "table", "ShipController: Config.Ship.Client.Keys.Slot 이 없다")
	local slotKeys: { any } = {}
	for index, name in keys.Slot do
		slotKeys[index] = keyCodeOf(name, "Config.Ship.Client.Keys.Slot[" .. tostring(index) .. "]")
	end

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		config = config,
		ship = ship,
		controllers = ctx.Controllers,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Ship.Client"),
		hudInterval = requiredSetting(client, "HudRefreshInterval", "Config.Ship.Client"),
		slotKeys = slotKeys,
		cycleKey = keyCodeOf(keys.CycleSlot, "Config.Ship.Client.Keys.CycleSlot"),
		view = nil,
		driving = false,
		heartbeat = nil,
		hudAccumulator = 0,
		mobile = isMobile(),
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 입력(PC 무기 슬롯 키). 터치 버튼은 View 신호로 들어온다.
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

function ShipController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 함선 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupView(s, playerGui)
end

-- 시험·점검용 읽기 전용 접근
function ShipController.getView(): ShipHudView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function ShipController.getState(): { Driving: boolean, Ticking: boolean }?
	local s = state
	if s == nil then
		return nil
	end
	return { Driving = s.driving, Ticking = s.heartbeat ~= nil }
end

return ShipController
