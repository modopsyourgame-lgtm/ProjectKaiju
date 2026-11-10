--!strict
-- [Roblox · 클라이언트] 지상 차량 주행 컨트롤러 (Priority 68). 계약: docs/stages/stage-6a.md §3.9, 결정 D-131·D-132.
-- 사양: "PC 와 모바일 모두 지원." 평평한 지면 → 바퀴 시뮬레이션 대신 목표 속도·각속도를 구동하는 아케이드 주행(클라이언트 물리, 운전자가 네트워크 소유권을 가진다).
-- 하는 일: 내 Humanoid.SeatPart 가 "운전석"(좌석 Attribute VehicleSeatRole == "Driver")이고 그 차량(Tag.Vehicle 조상)이 Data/Vehicles 에 알려졌고 Config.Vehicle.Stats[차량 ID].Drive 가 있을 때만,
--          차량 PrimaryPart 에 로컬 Attachment·LinearVelocity·AngularVelocity 를 붙이고 매 프레임 입력(VehicleSeat 의 ThrottleFloat/SteerFloat 또는 Humanoid.MoveDirection)을 Logic/VehicleDrive.step 으로
--          목표 속도·각속도로 바꿔 쓴다. 내리거나(SeatPart 변경)·사망·진영/스폰 단계 변경·차량 파괴(VehicleHealth <= 0)·차량이 사라지면 제약을 전부 파괴한다.
-- 하지 않는 일: 속도·높이의 최종 판정(서버 VehicleService 의 속도 점검이 클라이언트의 속도를 믿지 않고 전부 다시 검증한다), 승객석·괴수·항공/함선(Drive 표 없음)의 구동, 표시(VehicleController).
-- 외부에 공개하는 함수는 없다(시험용 getState 만).
--
-- 수명주기: Init 에서 입력(Attribute·Humanoid 변화) 구독을 연결한다(대기 금지, View 없음). Heartbeat 연결은 "주행 제약이 있는 동안만" 하나. 그 밖에는 연결이 없다.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local VehiclesData = require(Shared:WaitForChild("Data"):WaitForChild("Vehicles"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleDrive = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleDrive"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 지금 붙어 있는 주행 제약 한 벌(내가 앉은 차량 하나에 대한 것)
type Rig = {
	Vehicle: Model,
	Seat: BasePart, -- 운전석(VehicleSeat)
	Root: BasePart, -- 차량 PrimaryPart
	Humanoid: Humanoid,
	Drive: any, -- Config.Vehicle.Stats[차량 ID].Drive
	Attachment: Attachment,
	Linear: LinearVelocity,
	Angular: AngularVelocity,
	Mode: string, -- "Plane" | "Vector" (Config.Vehicle.Client.ConstraintMode)
	Input: string, -- "VehicleSeat" | "MoveDirection" (Config.Vehicle.Client.InputSource)
	State: VehicleDrive.State, -- 앞쪽 속도 상태(매 프레임 실제 속도로 다시 맞춘다)
	Janitor: Janitor.Janitor, -- 이 차량에만 붙은 연결(체력 변화)
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러의 연결
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	config: any, -- 집계 Config
	vehicleConfig: any, -- Config.Vehicle
	client: any, -- Config.Vehicle.Client
	waitTimeout: number,
	deadzone: number,
	rig: Rig?, -- 주행 제약(없으면 운전 중이 아니다)
	heartbeat: RBXScriptConnection?, -- 주행 제약이 있는 동안만 연결
	destroyed: boolean,
}

-- 로컬 제약 이름(차량 PrimaryPart 아래에만 있고 복제되지 않는다)
local ATTACHMENT_NAME = "DriveAttachment"
local VELOCITY_NAME = "DriveVelocity"
local ANGULAR_NAME = "DriveAngular"

local MODE_PLANE = "Plane" -- Config.Vehicle.Client.ConstraintMode / InputSource 의 값 이름
local MODE_VECTOR = "Vector"
local INPUT_SEAT = "VehicleSeat"
local INPUT_MOVE = "MoveDirection"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(section: any, key: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"VehicleDriveController: Config.Vehicle.Client." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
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

-- 살아 있는가: 서버가 알려 준 스폰 단계가 Alive 이고 Humanoid 체력이 남아 있다
local function isAlive(player: Player, humanoid: Humanoid): boolean
	return readString(player, Names.Attr.SpawnPhase) == SpawnFlow.Phase.Alive and humanoid.Health > 0
end

----------------------------------------------------------------------
-- 주행 제약 (만들기·파괴하기. 멱등)
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

-- 주행 제약을 전부 파괴한다. 제약이 없으면 아무 일도 없다.
local function releaseDrive(s: State)
	local rig = s.rig
	if rig == nil then
		return
	end
	s.rig = nil
	rig.Janitor:Cleanup()
	rig.Linear:Destroy()
	rig.Angular:Destroy()
	rig.Attachment:Destroy()
	stopTicking(s)
end

local function createDrive(
	s: State,
	vehicle: Model,
	seat: BasePart,
	root: BasePart,
	humanoid: Humanoid,
	drive: any
): Rig
	local client = s.client

	local attachment = Instance.new("Attachment")
	attachment.Name = ATTACHMENT_NAME
	attachment.Parent = root

	local mode: string = if client.ConstraintMode == MODE_VECTOR then MODE_VECTOR else MODE_PLANE
	local linear = Instance.new("LinearVelocity")
	linear.Name = VELOCITY_NAME
	linear.Attachment0 = attachment
	linear.RelativeTo = Enum.ActuatorRelativeTo.World
	if mode == MODE_PLANE then
		-- 수평면(X·Z) 속도만 구동한다: 수직은 자유(중력·경사 유지)
		linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		linear.PrimaryTangentAxis = Vector3.xAxis
		linear.SecondaryTangentAxis = Vector3.zAxis
		linear.PlaneVelocity = Vector2.new(0, 0)
	else
		linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
		linear.VectorVelocity = Vector3.zero
	end
	linear.ForceLimitMode = Enum.ForceLimitMode.Magnitude
	linear.MaxForce = client.VelocityMaxForce
	linear.Parent = root

	local angular = Instance.new("AngularVelocity")
	angular.Name = ANGULAR_NAME
	angular.Attachment0 = attachment
	angular.RelativeTo = Enum.ActuatorRelativeTo.World
	angular.MaxTorque = client.AngularMaxTorque
	angular.AngularVelocity = Vector3.zero
	angular.Parent = root

	return {
		Vehicle = vehicle,
		Seat = seat,
		Root = root,
		Humanoid = humanoid,
		Drive = drive,
		Attachment = attachment,
		Linear = linear,
		Angular = angular,
		Mode = mode,
		Input = if client.InputSource == INPUT_MOVE then INPUT_MOVE else INPUT_SEAT,
		State = VehicleDrive.newState(),
		Janitor = Janitor.new(),
	}
end

local onHeartbeat -- 아래에서 정의(applyDrive 가 연결한다)
local applyDrive -- 아래에서 정의(체력 변화 연결이 부른다)

-- 지금 구동해야 하는 상태면 (차량, 운전석, 루트, Humanoid, Drive 표), 아니면 nil.
local function wantedDrive(s: State): (Model?, BasePart?, BasePart?, Humanoid?, any)
	if s.destroyed then
		return nil, nil, nil, nil, nil
	end
	local player = s.player
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid == nil or not isAlive(player, humanoid) then
		return nil, nil, nil, nil, nil
	end
	local faction = readString(player, Names.Attr.Faction)
	if faction == nil or faction == Names.Faction.Monster then
		return nil, nil, nil, nil, nil -- 괴수는 차량을 구동하지 않는다
	end
	local seat: any = humanoid.SeatPart
	if seat == nil or not seat:IsA("BasePart") or readString(seat, Names.Attr.VehicleSeatRole) ~= "Driver" then
		return nil, nil, nil, nil, nil -- 앉지 않았거나 승객석
	end
	local vehicle = vehicleOf(seat)
	if vehicle == nil then
		return nil, nil, nil, nil, nil
	end
	local vehicleId = readString(vehicle, Names.Attr.VehicleId)
	local stats: any = if vehicleId ~= nil then s.vehicleConfig.Stats[vehicleId] else nil
	local drive: any = if type(stats) == "table" then stats.Drive else nil
	if vehicleId == nil or (VehiclesData.Info :: any)[vehicleId] == nil or type(drive) ~= "table" then
		return nil, nil, nil, nil, nil -- 모르는 차량·Drive 표가 없는 차량(항공·함선)
	end
	local health = readNumber(vehicle, Names.Attr.VehicleHealth)
	if health ~= nil and health <= 0 then
		return nil, nil, nil, nil, nil -- 파괴된 차량
	end
	local root = vehicle.PrimaryPart
	if root == nil then
		return nil, nil, nil, nil, nil
	end
	return vehicle, seat, root, humanoid, drive
end

-- 주행 제약이 있어야 하는 상태인지 보고 만들거나 파괴한다(멱등). 좌석 변경·사망·진영/스폰 단계 변경·캐릭터 교체·차량 파괴·Destroy 에서 부른다.
function applyDrive(s: State)
	local vehicle, seat, root, humanoid, drive = wantedDrive(s)
	local rig = s.rig
	if rig ~= nil and (vehicle == nil or rig.Vehicle ~= vehicle or rig.Seat ~= seat or rig.Humanoid ~= humanoid) then
		releaseDrive(s) -- 더 이상 필요 없거나 다른 차량·좌석이다
		rig = nil
	end
	if rig == nil and vehicle ~= nil and seat ~= nil and root ~= nil and humanoid ~= nil then
		local created = createDrive(s, vehicle, seat, root, humanoid, drive)
		s.rig = created
		-- 차량이 부서지면(VehicleHealth <= 0) 바로 놓는다
		created.Janitor:Add(vehicle:GetAttributeChangedSignal(Names.Attr.VehicleHealth):Connect(function()
			applyDrive(s)
		end))
	end
	if s.rig ~= nil and s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			onHeartbeat(s, dt)
		end)
	end
end

----------------------------------------------------------------------
-- 매 프레임(주행 제약이 있는 동안만)
----------------------------------------------------------------------

-- 이번 프레임의 입력 (throttle, steer). 이미 데드존을 거친 값.
local function readInput(s: State, rig: Rig, lookX: number, lookZ: number): (number, number)
	local throttle: any, steer: any
	if rig.Input == INPUT_MOVE then
		local move = rig.Humanoid.MoveDirection
		throttle, steer = VehicleDrive.inputFromMove(move.X, move.Z, lookX, lookZ)
	else
		local seat: any = rig.Seat
		throttle, steer = seat.ThrottleFloat, seat.SteerFloat
	end
	return VehicleDrive.sanitizeInput(throttle, steer, s.deadzone)
end

function onHeartbeat(s: State, dt: number)
	local rig = s.rig
	if s.destroyed or rig == nil then
		stopTicking(s)
		return
	end
	-- 내렸거나 죽었거나 차량이 사라졌거나 부서졌다면 여기서 정리한다(이벤트를 놓쳤을 때의 안전장치)
	if rig.Root.Parent == nil or rig.Vehicle.Parent == nil then
		releaseDrive(s)
		return
	end
	local vehicle = wantedDrive(s)
	if vehicle ~= rig.Vehicle then
		applyDrive(s)
		return
	end

	local look = rig.Root.CFrame.LookVector
	local throttle, steer = readInput(s, rig, look.X, look.Z)

	-- 실제 앞쪽 속도로 상태를 다시 맞춘다(벽에 막혀 멈추면 가속이 이어지지 않는다)
	local actual = rig.Root.AssemblyLinearVelocity
	rig.State = { Speed = VehicleDrive.forwardSpeed(actual.X, actual.Z, look.X, look.Z) }

	local newState, output =
		VehicleDrive.step(rig.Drive, readNumber(rig.Vehicle, Names.Attr.VehicleSpeedScale), rig.State, {
			Throttle = throttle,
			Steer = steer,
		}, dt)
	rig.State = newState

	local velocity = VehicleDrive.velocity(output.Speed, look.X, look.Z)
	if rig.Mode == MODE_PLANE then
		rig.Linear.PlaneVelocity = Vector2.new(velocity.x, velocity.z)
	else
		rig.Linear.VectorVelocity = Vector3.new(velocity.x, actual.Y, velocity.z) -- 수직 성분은 현재 속도를 유지한다
	end
	rig.Angular.AngularVelocity = Vector3.new(0, output.YawRate, 0)
end

----------------------------------------------------------------------
-- 내 캐릭터
----------------------------------------------------------------------

local function onStateChanged(s: State)
	if not s.destroyed then
		applyDrive(s)
	end
end

local function bindHumanoid(s: State, humanoid: Humanoid)
	s.characterJanitor:Add(humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
		onStateChanged(s)
	end))
	s.characterJanitor:Add(humanoid.Seated:Connect(function()
		onStateChanged(s)
	end))
	s.characterJanitor:Add(humanoid.Died:Connect(function()
		onStateChanged(s)
	end))
end

-- 내 캐릭터가 바뀌었다(또는 처음): 그 Humanoid 의 좌석·사망 변화를 지켜보고 제약을 다시 맞춘다.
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
					onStateChanged(s)
				end
			end)
		end
	end
	onStateChanged(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function teardown(s: State)
	if s.destroyed then
		return
	end
	releaseDrive(s)
	s.destroyed = true
	stopTicking(s)
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
end

local VehicleDriveController = {
	Name = "VehicleDriveController",
	Priority = 68,
}

function VehicleDriveController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "VehicleDriveController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local vehicleConfig: any = config.Vehicle
	assert(
		type(vehicleConfig) == "table"
			and type(vehicleConfig.Client) == "table"
			and type(vehicleConfig.Stats) == "table",
		"VehicleDriveController: Config.Vehicle(Client·Stats)가 없다"
	)
	local client: any = vehicleConfig.Client

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		config = config,
		vehicleConfig = vehicleConfig,
		client = client,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout"),
		deadzone = requiredSetting(client, "InputDeadzone"),
		rig = nil,
		heartbeat = nil,
		destroyed = false,
	}
	state = s

	-- 내 진영·스폰 단계가 바뀔 때, 내 캐릭터가 바뀔 때만 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			onStateChanged(s)
		end))
	end
	s.janitor:Add(player:GetPropertyChangedSignal("Character"):Connect(function()
		bindCharacter(s)
	end))
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	bindCharacter(s) -- 이미 캐릭터가 있다면(접속 직후 재시작 등) 지켜보기 시작한다
end

-- 연결은 전부 Init 에서 끝난다(View 도 서버 통신도 없다). Start 는 부트스트랩·시험 세계가 모든 컨트롤러에 있다고 보고 부를 수 있어서 비워 둔다.
function VehicleDriveController.Start(_ctx: Context) end

-- 시험·점검용 읽기 전용 접근
function VehicleDriveController.getState(): { Driving: boolean, Ticking: boolean, Speed: number? }?
	local s = state
	if s == nil then
		return nil
	end
	local rig = s.rig
	return { Driving = rig ~= nil, Ticking = s.heartbeat ~= nil, Speed = if rig ~= nil then rig.State.Speed else nil }
end

return VehicleDriveController
