--!strict
-- [Roblox · 클라이언트] 함선 조종 컨트롤러 (Priority 73). 계약: docs/stages/stage-7a.md §3.1·§3.8·§7, 결정 D-173~D-177.
-- 사양: "함선은 해군기지 앞바다에서 소환한다" · "함선과 바다형 괴수는 바다와, 폭이 기준값 이상인 강 구간만 항행할 수 있다. 함선은 기준 미만 구간에 진입할 수 없다." · "PC 와 모바일 모두 지원" · "서버 권한"(이동은 클라이언트 물리, 서버는 ShipCheck 로 위치·속도·수면 높이·항행 가능 여부를 점검한다).
-- 하는 일: (1) 내 Humanoid.SeatPart 가 "운전석"(좌석 Attribute VehicleSeatRole == "Driver")이고 그 차량(Tag.Vehicle 조상)이 Data/Vehicles 의 함선(Class "Ship")이며 Config.Ship.Stats[차량 ID] 가 있을 때만,
--          차량 PrimaryPart 에 로컬 Attachment·LinearVelocity(Vector 모드)·AlignOrientation(OneAttachment)을 붙이고 매 프레임 입력(VehicleSeat 의 ThrottleFloat/SteerFloat 또는 Humanoid.MoveDirection 분해)으로
--          Logic/ShipDrive.step 을 불러 목표 속도 벡터(수면 유지 수직 속도 포함)·목표 방위를 제약에 쓴다. 키를 먹지 않는다(ContextActionService 없음 — 하차 = 기본 점프).
--          (2) 항행 마스크: Start 에서 Workspace Attribute MapReady 가 true 가 되면 한 번 Net.invokeServer(Names.Remote.ShipGetNavMask)로 받아 NavPack.decode 로 형식 검사한 값만 캐시한다.
--          실패(오류·nil·형식 불량)면 Config.Ship.Client.NavFetchRetrySeconds 뒤(task.delay) 다시 부르고 NavFetchMaxAttempts 번에서 포기한다. 마스크가 없으면 탐침 없이 달리고(서버 ShipCheck 가 막는다) 조회 중에도 멈추지 않는다.
--          내리거나(SeatPart 변경)·사망·진영/스폰 단계 변경·차량 파괴(VehicleHealth <= 0)·차량이 사라지면 제약을 전부 정리한다.
-- 하지 않는 일: 속도·수면 높이·항행 가능 여부의 최종 판정(서버 VehicleService 가 ShipCheck 로 다시 판정한다), 승객석·괴수·지상 차량·항공기의 구동, 표시(VehicleController 운전 HUD·ShipController), 하차 요청.
-- 공개: getShipInfo(): { Speed, Blocked, NavReady }?(운전 중이 아니거나 아직 한 프레임도 계산하지 않았으면 nil. Blocked 는 막힘을 Nav.BlockedClearSeconds 동안 유지한다) · isNavMaskReady() · 시험용 getState.
--
-- 수명주기: Init 에서 입력(Attribute·Humanoid 변화) 구독을 연결한다(대기 금지, 서버 통신 없음). Heartbeat 연결은 "함선 제약이 있는 동안만" 하나. 항행 마스크 조회는 Start 가 이벤트로 기다렸다가(대기 금지) 별도 스레드에서 한다.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local NavPack = require(Shared:WaitForChild("Logic"):WaitForChild("NavPack"))
local ShipDrive = require(Shared:WaitForChild("Logic"):WaitForChild("ShipDrive"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleDrive = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleDrive"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- HUD(운전 HUD)가 읽는 마지막 계산값
export type ShipInfo = { Speed: number, Blocked: boolean, NavReady: boolean }

-- 지금 붙어 있는 함선 제약 한 벌(내가 앉은 함선 하나에 대한 것)
type Rig = {
	Vehicle: Model,
	Seat: BasePart, -- 운전석(VehicleSeat)
	Root: BasePart, -- 차량 PrimaryPart
	Humanoid: Humanoid,
	Stats: any, -- Config.Ship.Stats[ID]
	Attachment: Attachment,
	Linear: LinearVelocity,
	Align: AlignOrientation,
	Input: string, -- "VehicleSeat" | "MoveDirection" (Config.Vehicle.Client.InputSource)
	State: ShipDrive.State, -- 조종 상태(매 프레임 실제 속도로 Speed 를 다시 맞춘다)
	VelocityLead: number,
	BlockedHold: number, -- 막힘 문구를 더 유지할 시간(초)
	Info: ShipInfo?, -- 마지막 계산값
	Janitor: Janitor.Janitor, -- 이 차량에만 붙은 연결(체력 변화)
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러의 연결
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	ship: any, -- Config.Ship
	client: any, -- Config.Ship.Client
	vehicleClient: any, -- Config.Vehicle.Client (InputSource 를 6a 와 같이 쓴다)
	groundY: number, -- Config.Map.GroundY
	waterDrop: number, -- Config.Map.WaterDrop (수면 높이 = GroundY - WaterDrop. 서버 MapService.getWaterY() 와 같은 식. 높이 지형(D-377)은 육지 윗면만 올릴 뿐 수면은 어디서나 이 한 값이라 함선 규칙은 그대로다)
	waitTimeout: number,
	deadzone: number,
	rig: Rig?, -- 함선 제약(없으면 운전 중이 아니다)
	heartbeat: RBXScriptConnection?, -- 함선 제약이 있는 동안만 연결
	mask: NavPack.Mask?, -- 서버에서 받아 형식 검사를 통과한 항행 마스크(없으면 탐침 없음)
	fetchStarted: boolean, -- 조회 흐름을 시작했다(Start 가 한 번만)
	fetchAttempts: number, -- 지금까지 서버를 부른 횟수
	fetchThread: thread?, -- 재시도 대기 중인 task.delay 스레드
	destroyed: boolean,
}

-- 로컬 제약 이름(차량 PrimaryPart 아래에만 있고 복제되지 않는다)
local ATTACHMENT_NAME = "ShipAttachment"
local VELOCITY_NAME = "ShipVelocity"
local ALIGN_NAME = "ShipAlign"

local INPUT_SEAT = "VehicleSeat" -- Config.Vehicle.Client.InputSource 의 값 이름
local INPUT_MOVE = "MoveDirection"

local LOG_TAG = "Ship"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(section: any, key: string, label: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"ShipDriveController: " .. label .. "." .. key .. " 는 0 이상의 숫자여야 한다"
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

-- 차체의 현재 방위(라디안). CFrame.Angles(0, yaw, 0) 의 앞 = (-sin, -cos) 이라 yaw = atan2(-look.X, -look.Z)
local function yawOf(frame: CFrame): number
	local look = frame.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	if not Validate.finite(yaw) then
		return 0
	end
	return yaw
end

----------------------------------------------------------------------
-- 항행 마스크 조회 (Start 가 시작: MapReady 뒤 한 번, 실패하면 재시도)
----------------------------------------------------------------------

-- 서버를 한 번 부르고 결과를 검사한다. 통과하면 캐시, 아니면 상한까지 NavFetchRetrySeconds 뒤 다시. (task.spawn/task.delay 안에서만 부른다: Net.invokeServer 는 대기한다)
local function attemptFetch(s: State)
	if s.destroyed or s.mask ~= nil then
		return
	end
	s.fetchAttempts += 1
	local called, packed = pcall(Net.invokeServer, Names.Remote.ShipGetNavMask)
	if s.destroyed then
		return
	end
	local mask: NavPack.Mask? = nil
	if called and packed ~= nil then
		local decoded, result = pcall(NavPack.decode, packed, s.ship.NavMaskNet.MaxPayloadChars)
		if decoded then
			mask = result
		end
	end
	if mask ~= nil then
		s.mask = mask
		s.fetchThread = nil
		return
	end
	if s.fetchAttempts < s.client.NavFetchMaxAttempts then
		s.fetchThread = task.delay(s.client.NavFetchRetrySeconds, function()
			s.fetchThread = nil
			attemptFetch(s)
		end)
	else
		Log.warn(LOG_TAG, "항행 마스크를 받지 못해 탐침 없이 달린다(서버 점검이 막는다)")
	end
end

-- MapReady 가 true 가 되면 조회를 시작한다(이미 true 면 바로). 대기하지 않고 속성 변경 신호로 기다린다.
local function beginFetchWhenReady(s: State)
	local function ready(): boolean
		return workspace:GetAttribute(Names.Attr.MapReady) == true
	end
	local function begin()
		task.spawn(attemptFetch, s)
	end
	if ready() then
		begin()
		return
	end
	local connection: RBXScriptConnection? = nil
	connection = workspace:GetAttributeChangedSignal(Names.Attr.MapReady):Connect(function()
		if not s.destroyed and ready() then
			if connection ~= nil then
				connection:Disconnect()
			end
			begin()
		end
	end)
	s.janitor:Add(connection)
end

----------------------------------------------------------------------
-- 함선 제약 (만들기·파괴하기. 멱등)
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

-- 함선 제약을 전부 정리한다. 제약이 없으면 아무 일도 없다.
local function releaseDrive(s: State)
	local rig = s.rig
	if rig == nil then
		return
	end
	s.rig = nil
	rig.Janitor:Cleanup()
	rig.Linear:Destroy()
	rig.Align:Destroy()
	rig.Attachment:Destroy()
	stopTicking(s)
end

local function createDrive(
	s: State,
	vehicle: Model,
	seat: BasePart,
	root: BasePart,
	humanoid: Humanoid,
	stats: any
): Rig
	local client = s.client
	local size = root.Size
	-- The local rig can be created before the server's unanchor and weld updates arrive.
	local properties = root.CurrentPhysicalProperties
	local hullMass = if properties then size.X * size.Y * size.Z * properties.Density else root.AssemblyMass
	local highForce, highTorque =
		ShipDrive.largeHullConstraints(client, hullMass, { x = size.X, y = size.Y, z = size.Z }, workspace.Gravity)

	local attachment = Instance.new("Attachment")
	attachment.Name = ATTACHMENT_NAME
	attachment.Parent = root

	-- 목표 속도 벡터를 월드 기준으로 구동한다(관성을 이기고 따라간다). 처음에는 지금 속도를 유지한다.
	local linear = Instance.new("LinearVelocity")
	linear.Name = VELOCITY_NAME
	linear.Attachment0 = attachment
	linear.RelativeTo = Enum.ActuatorRelativeTo.World
	linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	linear.ForceLimitMode = Enum.ForceLimitMode.Magnitude
	linear.ForceLimitsEnabled = not highForce
	linear.MaxForce = client.VelocityMaxForce
	linear.VectorVelocity = root.AssemblyLinearVelocity
	linear.Parent = root

	-- 목표 방위를 따라간다(처음에는 지금 방위 — 앉는 순간 뒤틀리지 않는다)
	local yaw = yawOf(root.CFrame)
	local align = Instance.new("AlignOrientation")
	align.Name = ALIGN_NAME
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = highTorque
	align.MaxTorque = client.AlignMaxTorque
	align.Responsiveness = client.AlignResponsiveness
	align.CFrame = CFrame.Angles(0, yaw, 0)
	align.Parent = root

	local actual = root.AssemblyLinearVelocity
	local initial = ShipDrive.newState(yaw, 0)
	initial.Speed = ShipDrive.measuredSpeed(initial, actual.X, actual.Z)

	return {
		Vehicle = vehicle,
		Seat = seat,
		Root = root,
		Humanoid = humanoid,
		Stats = stats,
		Attachment = attachment,
		Linear = linear,
		Align = align,
		Input = if s.vehicleClient.InputSource == INPUT_MOVE then INPUT_MOVE else INPUT_SEAT,
		State = initial,
		VelocityLead = if highForce then client.VelocityFeedbackLead else 0,
		BlockedHold = 0,
		Info = nil,
		Janitor = Janitor.new(),
	}
end

local onHeartbeat -- 아래에서 정의(applyDrive 가 연결한다)
local applyDrive -- 아래에서 정의(체력 변화 연결이 부른다)

-- 지금 구동해야 하는 상태면 (차량, 운전석, 루트, Humanoid, 능력치 표), 아니면 nil 들.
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
	local info: any = if vehicleId ~= nil then (VehiclesData.Info :: any)[vehicleId] else nil
	local stats: any = if vehicleId ~= nil then s.ship.Stats[vehicleId] else nil
	if type(info) ~= "table" or info.Class ~= "Ship" or type(stats) ~= "table" then
		return nil, nil, nil, nil, nil -- 함선이 아니거나 모르는 차량·능력치 표가 없는 함선
	end
	local health = readNumber(vehicle, Names.Attr.VehicleHealth)
	if health ~= nil and health <= 0 then
		return nil, nil, nil, nil, nil -- 파괴된 차량
	end
	local root = vehicle.PrimaryPart
	if root == nil then
		return nil, nil, nil, nil, nil
	end
	return vehicle, seat, root, humanoid, stats
end

-- 함선 제약이 있어야 하는 상태인지 보고 만들거나 파괴한다(멱등). 좌석 변경·사망·진영/스폰 단계 변경·캐릭터 교체·차량 파괴·Destroy 에서 부른다.
function applyDrive(s: State)
	local vehicle, seat, root, humanoid, stats = wantedDrive(s)
	local rig = s.rig
	if rig ~= nil and (vehicle == nil or rig.Vehicle ~= vehicle or rig.Seat ~= seat or rig.Humanoid ~= humanoid) then
		releaseDrive(s) -- 더 이상 필요 없거나 다른 차량·좌석이다
		rig = nil
	end
	if rig == nil and vehicle ~= nil and seat ~= nil and root ~= nil and humanoid ~= nil then
		local created = createDrive(s, vehicle, seat, root, humanoid, stats)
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
-- 매 프레임(함선 제약이 있는 동안만)
----------------------------------------------------------------------

-- 이번 프레임의 추력·선회 입력(데드존 전의 값). InputSource 는 6a 와 같다.
local function readThrottleSteer(rig: Rig, look: Vector3): (any, any)
	if rig.Input == INPUT_MOVE then
		local move = rig.Humanoid.MoveDirection
		return VehicleDrive.inputFromMove(move.X, move.Z, look.X, look.Z)
	end
	local seat: any = rig.Seat
	return seat.ThrottleFloat, seat.SteerFloat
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
	local wanted = wantedDrive(s)
	if wanted ~= rig.Vehicle then
		applyDrive(s)
		return
	end

	local root = rig.Root
	local look = root.CFrame.LookVector
	local rawThrottle, rawSteer = readThrottleSteer(rig, look)
	local throttle, steer = VehicleDrive.sanitizeInput(rawThrottle, rawSteer, s.deadzone)

	-- 실제 속도로 상태를 다시 맞춘다(벽·해안에 막혀 멈추면 가속이 이어지지 않는다). 투영 방향은 직전 목표 방위다(ShipDrive.measuredSpeed).
	local actual = root.AssemblyLinearVelocity
	local previous = rig.State
	local measuredSpeed = ShipDrive.measuredSpeed(previous, actual.X, actual.Z)
	local measured: ShipDrive.State = {
		Speed = ShipDrive.trackSpeed(previous.Speed, measuredSpeed, rig.VelocityLead),
		Yaw = previous.Yaw,
	}

	-- 문맥: 선체 중심·목표 높이(수면 - 흘수 + 반높이)·반길이·항행 판정(마스크가 있을 때만)
	local position = root.Position
	local mask = s.mask
	local navigable: ((number, number) -> boolean)? = nil
	if mask ~= nil then
		navigable = function(x: number, z: number): boolean
			return NavPack.isNavigable(mask, x, z)
		end
	end
	local context: ShipDrive.Context = {
		X = position.X,
		Z = position.Z,
		Y = position.Y,
		SurfaceY = ShipDrive.hullCenterY(s.groundY - s.waterDrop, rig.Stats, root.Size.Y / 2),
		HalfLength = root.Size.Z / 2,
		Navigable = navigable,
	}

	local newState, output = ShipDrive.step(
		s.ship,
		rig.Stats,
		readNumber(rig.Vehicle, Names.Attr.VehicleSpeedScale),
		measured,
		{ Throttle = throttle, Steer = steer },
		context,
		dt
	)
	rig.State = newState

	-- 막힘 문구는 풀린 뒤에도 잠깐 유지한다(깜빡임 방지)
	if output.Blocked then
		rig.BlockedHold = s.ship.Nav.BlockedClearSeconds
	else
		rig.BlockedHold = math.max(0, rig.BlockedHold - dt)
	end
	rig.Info = { Speed = output.Speed, Blocked = output.Blocked or rig.BlockedHold > 0, NavReady = mask ~= nil }

	local velocity = output.Velocity
	rig.Linear.VectorVelocity = Vector3.new(velocity.x, velocity.y, velocity.z)
	rig.Align.CFrame = CFrame.Angles(0, output.Yaw, 0)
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
	local thread = s.fetchThread
	if thread ~= nil then
		s.fetchThread = nil
		task.cancel(thread)
	end
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	if state == s then
		state = nil
	end
end

local ShipDriveController = {
	Name = "ShipDriveController",
	Priority = 73,
}

function ShipDriveController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "ShipDriveController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ship: any = config.Ship
	assert(
		type(ship) == "table"
			and type(ship.Client) == "table"
			and type(ship.Stats) == "table"
			and type(ship.Nav) == "table"
			and type(ship.NavMaskNet) == "table",
		"ShipDriveController: Config.Ship(Client·Stats·Nav·NavMaskNet)이 없다"
	)
	local client: any = ship.Client
	local vehicleConfig: any = config.Vehicle
	assert(
		type(vehicleConfig) == "table" and type(vehicleConfig.Client) == "table",
		"ShipDriveController: Config.Vehicle.Client 가 없다"
	)
	local mapConfig: any = config.Map
	assert(
		type(mapConfig) == "table" and Validate.finite(mapConfig.GroundY) and Validate.finite(mapConfig.WaterDrop),
		"ShipDriveController: Config.Map(GroundY·WaterDrop)가 없다"
	)
	for _, key in
		{
			"VelocityMaxForce",
			"AlignMaxTorque",
			"AlignResponsiveness",
			"NavFetchRetrySeconds",
			"NavFetchMaxAttempts",
		}
	do
		requiredSetting(client, key, "Config.Ship.Client")
	end
	requiredSetting(ship.NavMaskNet, "MaxPayloadChars", "Config.Ship.NavMaskNet")
	requiredSetting(ship.Nav, "BlockedClearSeconds", "Config.Ship.Nav")

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		ship = ship,
		client = client,
		vehicleClient = vehicleConfig.Client,
		groundY = mapConfig.GroundY,
		waterDrop = mapConfig.WaterDrop,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Ship.Client"),
		deadzone = requiredSetting(client, "InputDeadzone", "Config.Ship.Client"),
		rig = nil,
		heartbeat = nil,
		mask = nil,
		fetchStarted = false,
		fetchAttempts = 0,
		fetchThread = nil,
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

-- 항행 마스크 조회를 시작한다(MapReady 뒤 한 번). 한 번만 시작한다.
function ShipDriveController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.fetchStarted then
		return
	end
	s.fetchStarted = true
	beginFetchWhenReady(s)
end

-- 운전 HUD 가 읽는 마지막 계산값(속도·항행 불가 막힘·마스크를 받았는가). 운전 중이 아니거나 아직 한 프레임도 계산하지 않았으면 nil.
function ShipDriveController.getShipInfo(): ShipInfo?
	local s = state
	if s == nil or s.rig == nil then
		return nil
	end
	local info = s.rig.Info
	if info == nil then
		return nil
	end
	return { Speed = info.Speed, Blocked = info.Blocked, NavReady = info.NavReady }
end

-- 항행 마스크를 받아 탐침이 켜졌는가
function ShipDriveController.isNavMaskReady(): boolean
	local s = state
	return s ~= nil and s.mask ~= nil
end

-- 시험·점검용 읽기 전용 접근
function ShipDriveController.getState(): {
	Driving: boolean,
	Ticking: boolean,
	NavReady: boolean,
	FetchAttempts: number,
	FetchPending: boolean,
}?
	local s = state
	if s == nil then
		return nil
	end
	return {
		Driving = s.rig ~= nil,
		Ticking = s.heartbeat ~= nil,
		NavReady = s.mask ~= nil,
		FetchAttempts = s.fetchAttempts,
		FetchPending = s.fetchThread ~= nil,
	}
end

return ShipDriveController
