--!strict
-- [Roblox · 클라이언트] 항공기 조종 컨트롤러 (Priority 67). 계약: docs/stages/stage-6c.md §3.1·§3.8·§7, 결정 D-158~D-161.
-- 사양: "지상 차량과 항공기는 기지에서 소환한다" · "PC 와 모바일 모두 지원" · "서버 권한"(이동은 클라이언트 물리, 서버는 AircraftCheck·AircraftCrash 로 위치·속도를 점검한다).
-- 하는 일: 내 Humanoid.SeatPart 가 "운전석"(좌석 Attribute VehicleSeatRole == "Driver")이고 그 차량(Tag.Vehicle 조상)이 Data/Vehicles 의 항공기(Class "Air", FlightModel 있음)이며
--          Config.Aircraft.Stats[차량 ID] 가 있을 때만, 차량 PrimaryPart 에 로컬 Attachment·LinearVelocity(Vector 모드)·AlignOrientation(OneAttachment)을 붙이고 매 프레임
--          입력(고정익: 좌석·캐릭터 입력 및 상승 버튼 / 헬기: 설정 키와 독립된 두 터치 스틱)과 지면 프로브(Raycast 한 번)로 Logic/AircraftDrive.step 을 불러
--          목표 속도 벡터·목표 자세를 제약에 쓴다. 고정익은 Space·LeftControl, 헬기는 이동 키·Space를 ContextActionService로 받아 점프 하차를 막고 Space를 발사에 연결한다(Config.Aircraft.Client.SinkJumpKeys).
--          내리거나(SeatPart 변경)·사망·진영/스폰 단계 변경·차량 파괴(VehicleHealth <= 0)·차량이 사라지면 제약과 키 바인딩을 전부 정리한다.
--          (D-371) 제약 한도는 기체 질량·관성에 비례한다(AssemblyMass·GetConnectedParts(true) → AircraftDrive.massProperties·constraintLimits), Attachment 는 어셈블리 질량 중심에 둔다.
--          폭격기(Config.Aircraft.Bomber.Bases[EquipmentBase 또는 ID])는 문맥 ctx.Bomber = true 로 AircraftDrive 의 폭격기 규칙을 쓴다: PC 는 전투기와 같은 키(A/D = Bank),
--          터치 기기는 스틱 좌우(좌석 Steer)를 기울임 명령으로 넘긴다(D-372, Input.StickBank, 기수 버튼은 그대로 Lift). 폭격기 규칙이 도는 동안 AlignOrientation.Responsiveness 는
--          Config.Aircraft.Bomber.AlignResponsiveness(전투기·헬기·PC 대체 경로는 Client.AlignResponsiveness).
--          스트리밍: 운전석이 차량 PrimaryPart 보다 먼저 들어오거나 운전 중 차체가 빠지면(Parent = nil) 제약을 놓고, PrimaryPart 신호와 기다리는 동안만의 Heartbeat 로
--          다시 확인해 돌아오는 즉시 다시 맞춘다(같은 파트가 속성 변화 없이 돌아오는 경우 포함, 좌석이 바뀌면 연결을 정리한다).
-- 하지 않는 일: 속도·고도·충돌의 최종 판정(서버 VehicleService 가 클라이언트 값을 믿지 않고 AircraftCheck·AircraftCrash 로 다시 판정한다), 승객석·괴수·지상 차량·함선의 구동, 표시(AircraftController), 하차 요청.
-- 공개: getFlightInfo()(HUD 가 읽는 마지막 계산값, 운전 중이 아니면 nil) · setTouchLift(lift)(터치 상승/하강 버튼의 눌림, -1|0|1) · 시험용 getState.
--
-- 수명주기: Init 에서 입력(Attribute·Humanoid 변화) 구독을 연결한다(대기 금지, View 없음). Heartbeat 연결은 "항공 제약이 있는 동안만" 하나. ContextActionService 바인딩도 그동안만.

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local HelicopterInput = require(Shared:WaitForChild("Logic"):WaitForChild("HelicopterInput"))
local MouseFlight = require(Shared:WaitForChild("Logic"):WaitForChild("MouseFlight"))
local AircraftDrive = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftDrive"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleDrive = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleDrive"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- HUD 가 읽는 마지막 계산값
export type FlightInfo = { Speed: number, Altitude: number?, Grounded: boolean, FlightModel: string }

-- 지금 붙어 있는 항공 제약 한 벌(내가 앉은 항공기 하나에 대한 것)
type Rig = {
	Vehicle: Model,
	Seat: BasePart, -- 운전석(VehicleSeat)
	Root: BasePart, -- 차량 PrimaryPart
	Humanoid: Humanoid,
	Fighter: boolean,
	Bomber: boolean, -- Config.Aircraft.Bomber.Bases(폭격기 자세 규칙: PC 키·터치 스틱, AircraftDrive 문맥 Bomber)
	FlightModel: string, -- Data/Vehicles.Info[ID].FlightModel
	Stats: any, -- Config.Aircraft.Stats[ID]
	Seats: { BasePart }, -- 이 차량의 모든 좌석(탑승자 캐릭터를 지면 프로브에서 빼려고)
	Attachment: Attachment,
	Linear: LinearVelocity,
	Align: AlignOrientation,
	Input: string, -- "VehicleSeat" | "MoveDirection" (Config.Vehicle.Client.InputSource)
	State: AircraftDrive.State, -- 조종 상태(매 프레임 실제 속도로 Speed·Vy 를 다시 맞춘다)
	Info: FlightInfo?, -- 마지막 계산값
	SinkBound: boolean, -- ContextActionService 키 먹기를 걸었다
	Janitor: Janitor.Janitor, -- 이 차량에만 붙은 연결(체력 변화)
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러의 연결
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	helicopter: any,
	desktop: any,
	controllers: any,
	leftStick: { number },
	rightStick: { number },
	aircraft: any, -- Config.Aircraft
	client: any, -- Config.Aircraft.Client
	vehicleClient: any, -- Config.Vehicle.Client (InputSource 를 6a 와 같이 쓴다)
	groundY: number, -- Config.Map.GroundY: 고도 기준면(datum). 높이 지형(D-377)에서도 지형 높이가 아니라 이 고정 값에서 잰다(고도 한계는 최고봉 위로 날 수 있게 정해져 있다). 지면 접촉·이착륙 판정은 이 값이 아니라 아래로 쏘는 지면 프로브(Clearance)가 한다
	half: number, -- Config.Map.Size / 2
	waitTimeout: number,
	deadzone: number,
	ascendKey: any, -- Enum.KeyCode (Config.Aircraft.Client.Keys.Ascend)
	descendKey: any,
	rayParams: RaycastParams,
	touchLift: number, -- 터치 상승/하강 버튼(-1 | 0 | 1)
	rig: Rig?, -- 항공 제약(없으면 운전 중이 아니다)
	heartbeat: RBXScriptConnection?, -- 항공 제약이 있는 동안만 연결
	rootWait: Janitor.Janitor, -- 차체(PrimaryPart)를 기다리는 연결(스트리밍: 운전석이 먼저 들어왔을 때만)
	rootWaitVehicle: Model?, -- 지금 PrimaryPart 를 기다리는 차량
	-- 같은 운전석에 앉은 채 차체만 스트리밍으로 빠져 제약을 놓았을 때 다시 붙으면 이어 쓸 것(터치 눌림은 s 에 그대로 두고 엔진 회전만 여기 남긴다).
	-- 다른 차량·좌석이 되거나 내리면 버리고 터치 눌림도 푼다.
	resume: { Vehicle: Model, Seat: BasePart, Spool: number? }?,
	destroyed: boolean,
}

-- 로컬 제약 이름(차량 PrimaryPart 아래에만 있고 복제되지 않는다)
local ATTACHMENT_NAME = "AircraftAttachment"
local VELOCITY_NAME = "AircraftVelocity"
local ALIGN_NAME = "AircraftAlign"

local INPUT_SEAT = "VehicleSeat" -- Config.Vehicle.Client.InputSource 의 값 이름
local INPUT_MOVE = "MoveDirection"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(section: any, key: string, label: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"AircraftDriveController: " .. label .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function keyCodeOf(keys: any, key: string): any
	local name = if type(keys) == "table" then keys[key] else nil
	assert(
		type(name) == "string",
		"AircraftDriveController: Config.Aircraft.Client.Keys." .. key .. " 는 키 이름이어야 한다"
	)
	local found, code = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	assert(
		found and code ~= nil,
		"AircraftDriveController: Config.Aircraft.Client.Keys." .. key .. " 가 Enum.KeyCode 이름이 아니다"
	)
	return code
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

-- 목표 자세 = CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.Angles(0, 0, -roll) (AircraftDrive 머리말의 조립식)
local function attitudeFrame(yaw: number, pitch: number, roll: number): CFrame
	return CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.Angles(0, 0, -roll)
end

-- 운전석에 앉은 순간 기체의 실제 자세(라디안). 앞(LookVector) = (-sin(yaw)cos(pitch), sin(pitch), -cos(yaw)cos(pitch)), 오른쪽 날개가 내려간 각 = roll
local function attitudeOf(frame: CFrame): (number, number, number)
	local look = frame.LookVector
	local right = frame:VectorToWorldSpace(Vector3.xAxis) -- 기체 오른쪽(RightVector 와 같다)
	local up = frame:VectorToWorldSpace(Vector3.yAxis) -- 기체 위쪽(UpVector 와 같다)
	local yaw = math.atan2(-look.X, -look.Z)
	local pitch = math.asin(math.clamp(look.Y, -1, 1))
	local roll = math.atan2(-right.Y, up.Y)
	if not (Validate.finite(yaw) and Validate.finite(pitch) and Validate.finite(roll)) then
		return 0, 0, 0
	end
	return yaw, pitch, roll
end

----------------------------------------------------------------------
-- 키 먹기 (Space·LeftControl 이 기본 점프 = 좌석 하차가 되지 않게)
----------------------------------------------------------------------

local function sinkHandler(): any
	return (Enum.ContextActionResult :: any).Sink
end

local function bindSink(s: State, rig: Rig)
	if s.client.SinkJumpKeys ~= true or rig.SinkBound then
		return
	end
	rig.SinkBound = true
	if rig.FlightModel == AircraftDrive.Model.Rotary then
		local inputs = { Enum.KeyCode[s.helicopter.Keys.Fire] }
		for _, names in s.helicopter.Keys do
			if type(names) == "table" then
				for _, name in names do
					local key = Enum.KeyCode[name]
					if not table.find(inputs, key) then
						table.insert(inputs, key)
					end
				end
			end
		end
		ContextActionService:BindActionAtPriority(s.client.SinkActionName, function(_, inputState, input)
			if input.KeyCode == Enum.KeyCode[s.helicopter.Keys.Fire] then
				local weapons = s.controllers.VehicleWeaponController
				if weapons and weapons.setFiring then
					weapons.setFiring(
						inputState == Enum.UserInputState.Begin
							and UserInputService:GetFocusedTextBox() == nil
							and not GuiService.MenuIsOpen
					)
				end
			end
			return Enum.ContextActionResult.Sink
		end, false, s.client.SinkPriority, table.unpack(inputs))
		return
	end
	if rig.Fighter and not UserInputService.TouchEnabled then
		local inputs = { s.ascendKey }
		for _, names in s.aircraft.Fighter.Keys do
			if type(names) == "table" then
				for _, name in names do
					table.insert(inputs, Enum.KeyCode[name])
				end
			end
		end
		ContextActionService:BindActionAtPriority(
			s.client.SinkActionName,
			sinkHandler,
			false,
			s.client.SinkPriority,
			table.unpack(inputs)
		)
		return
	end
	ContextActionService:BindActionAtPriority(
		s.client.SinkActionName,
		sinkHandler,
		false,
		s.client.SinkPriority,
		s.ascendKey,
		s.descendKey
	)
end

local function unbindSink(s: State, rig: Rig)
	if not rig.SinkBound then
		return
	end
	rig.SinkBound = false
	ContextActionService:UnbindAction(s.client.SinkActionName)
end

----------------------------------------------------------------------
-- 항공 제약 (만들기·파괴하기. 멱등)
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

-- 터치 상승/하강 버튼과 헬기 두 스틱의 눌림을 푼다(내린 뒤 남지 않게)
local function clearTouchInput(s: State)
	s.touchLift = 0
	s.leftStick, s.rightStick = { 0, 0 }, { 0, 0 }
end

-- 항공 제약과 키 바인딩을 전부 정리한다. 제약이 없으면 아무 일도 없다.
-- suspend = true: 같은 운전석에 앉은 채 차체만 스트리밍으로 빠졌다. 터치 눌림(버튼·스틱은 바뀔 때만 알려 준다)과 엔진 회전(Spool)을 남겨
-- 다시 붙을 때 이어 쓴다(s.resume). 사격은 차체가 없는 동안 멈춘다(다시 눌러야 한다).
local function releaseDrive(s: State, suspend: boolean?)
	local rig = s.rig
	if rig == nil then
		return
	end
	s.rig = nil
	s.resume = if suspend then { Vehicle = rig.Vehicle, Seat = rig.Seat, Spool = rig.State.Spool } else nil
	unbindSink(s, rig)
	rig.Janitor:Cleanup()
	rig.Linear:Destroy()
	rig.Align:Destroy()
	rig.Attachment:Destroy()
	if not suspend then
		clearTouchInput(s)
	end
	local weapons = s.controllers.VehicleWeaponController
	if weapons and weapons.setFiring then
		weapons.setFiring(false)
	end
	stopTicking(s)
end

local function seatsOf(vehicle: Model): { BasePart }
	local list: { BasePart } = {}
	for _, descendant in vehicle:GetDescendants() do
		if descendant:IsA("Seat") or descendant:IsA("VehicleSeat") then
			table.insert(list, descendant :: BasePart)
		end
	end
	return list
end

local function vecOf(vector: Vector3): AircraftDrive.Vec3
	return { x = vector.X, y = vector.Y, z = vector.Z }
end

-- 질량·관성 비례 제약 한도와 질량 중심(D-371). 루트와 같은 어셈블리(GetConnectedParts(true): 용접·Motor6D 로 묶인 파트, 앉은 탑승자 포함)에서
-- Massless 가 아닌 파트(어셈블리 루트는 Massless 여도 질량이 있다)를 상자로 보고 질량 중심 둘레 최대 주축 관성을 잰다.
-- 질량은 엔진 값 AssemblyMass(없으면 파트 합). 돌려주는 값: LinearVelocity.MaxForce, AlignOrientation.MaxTorque, 질량 중심(루트 로컬 위치).
local function assemblyLimits(s: State, root: BasePart): (number, number, Vector3)
	local frame = root.CFrame
	local assemblyRoot = root.AssemblyRootPart
	local parts = root:GetConnectedParts(true)
	table.insert(parts, root) -- 결과에 자기 자신이 드는지 문서가 정하지 않는다: 직접 넣고 중복은 뺀다
	local seen: { [BasePart]: boolean } = {}
	local entries: { AircraftDrive.MassPart } = {}
	for _, part in parts do
		if seen[part] then
			continue
		end
		seen[part] = true
		if part.Massless and part ~= assemblyRoot then
			continue
		end
		local relative = frame:ToObjectSpace(part.CFrame)
		table.insert(entries, {
			Mass = part.Mass,
			Size = vecOf(part.Size),
			Offset = vecOf(relative.Position),
			X = vecOf(relative.RightVector),
			Y = vecOf(relative.UpVector),
			Z = vecOf(relative.LookVector), -- 파트 -Z 축(축 부호는 관성에 영향이 없다)
		})
	end
	local properties = AircraftDrive.massProperties(entries)
	local engineMass: any = root.AssemblyMass
	local mass = if Validate.finite(engineMass) then engineMass :: number else properties.Mass
	local force, torque = AircraftDrive.constraintLimits(s.client, mass, properties.Max)
	local center: any = root.AssemblyCenterOfMass
	return force, torque, if typeof(center) == "Vector3" then frame:PointToObjectSpace(center) else Vector3.zero
end

local function createDrive(
	s: State,
	vehicle: Model,
	seat: BasePart,
	root: BasePart,
	humanoid: Humanoid,
	flightModel: string,
	stats: any
): Rig
	local client = s.client
	local maxForce, maxTorque, center = assemblyLimits(s, root)

	-- 질량 중심에 둔다: 속도 제약의 힘이 기체를 돌리지 않고, 자세 제약이 그 둘레로 돌린다
	local attachment = Instance.new("Attachment")
	attachment.Name = ATTACHMENT_NAME
	attachment.Position = center
	attachment.Parent = root

	-- 목표 속도 벡터를 월드 기준으로 구동한다(중력·관성을 이기고 따라간다). 처음에는 지금 속도를 유지한다.
	local linear = Instance.new("LinearVelocity")
	linear.Name = VELOCITY_NAME
	linear.Attachment0 = attachment
	linear.RelativeTo = Enum.ActuatorRelativeTo.World
	linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	linear.ForceLimitMode = Enum.ForceLimitMode.Magnitude
	linear.MaxForce = maxForce
	linear.VectorVelocity = root.AssemblyLinearVelocity
	linear.Parent = root

	local id = vehicle:GetAttribute(Names.Attr.VehicleId) :: string
	local info = (VehiclesData.Info :: any)[id]
	local base = info.EquipmentBase or id
	local fighter = s.desktop and s.desktop.Enabled and s.desktop.FighterKeys and s.aircraft.Fighter.Bases[base] == true
	local bomber = s.aircraft.Bomber.Bases[base] == true
	-- 폭격기 규칙이 도는 경우(PC 전투기 키 = Bank 입력, 터치 = StickBank 입력 — onHeartbeat 와 같은 조건)만 폭격기 반응 속도를 쓴다.
	-- PC 에서 전투기 키를 끈 대체 경로(좌석·마우스 비행)의 폭격기는 예전 규칙(Stats 의 RollRate·BankAngle)이라 반응 속도도 예전 값이다(D-371·D-372).
	local bomberRule = bomber and (fighter == true or UserInputService.TouchEnabled)

	-- 목표 자세를 따라간다(처음에는 지금 자세 — 앉는 순간 뒤틀리지 않는다)
	local yaw, pitch, roll = attitudeOf(root.CFrame)
	local align = Instance.new("AlignOrientation")
	align.Name = ALIGN_NAME
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false
	align.MaxTorque = maxTorque
	-- 폭격기 규칙(PC 키·터치 스틱)은 느린 자세 목표를 5도 안에서 따라가도록 반응을 따로 둔다(Studio 실측: 18 이면 45도 선회 중 방위가 약 5도 늦었다)
	align.Responsiveness = if bomberRule then s.aircraft.Bomber.AlignResponsiveness else client.AlignResponsiveness
	align.CFrame = attitudeFrame(yaw, pitch, roll)
	align.Parent = root

	local actual = root.AssemblyLinearVelocity
	local look = root.CFrame.LookVector
	local speed = if flightModel == AircraftDrive.Model.FixedWing
		then actual.X * look.X + actual.Y * look.Y + actual.Z * look.Z
		else VehicleDrive.forwardSpeed(actual.X, actual.Z, look.X, look.Z)

	return {
		Vehicle = vehicle,
		Seat = seat,
		Root = root,
		Humanoid = humanoid,
		Fighter = fighter,
		Bomber = bomber,
		FlightModel = flightModel,
		Stats = stats,
		Seats = seatsOf(vehicle),
		Attachment = attachment,
		Linear = linear,
		Align = align,
		Input = if s.vehicleClient.InputSource == INPUT_MOVE then INPUT_MOVE else INPUT_SEAT,
		State = AircraftDrive.newState(flightModel, yaw, pitch, roll, speed),
		Info = nil,
		SinkBound = false,
		Janitor = Janitor.new(),
	}
end

local onHeartbeat -- 아래에서 정의(applyDrive 가 연결한다)
local applyDrive -- 아래에서 정의(체력 변화 연결이 부른다)

-- 지금 구동해야 하는 상태면 (차량, 운전석, 루트, Humanoid, FlightModel, 능력치 표), 아니면 nil 들.
-- 루트(차량 PrimaryPart)만 nil 일 수 있다: 스트리밍으로 운전석이 차체보다 먼저 들어온 경우(applyDrive 가 제약 없이 기다린다).
local function wantedDrive(s: State): (Model?, BasePart?, BasePart?, Humanoid?, string?, any)
	if s.destroyed then
		return nil, nil, nil, nil, nil, nil
	end
	local player = s.player
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid == nil or not isAlive(player, humanoid) then
		return nil, nil, nil, nil, nil, nil
	end
	local faction = readString(player, Names.Attr.Faction)
	if faction == nil or faction == Names.Faction.Monster then
		return nil, nil, nil, nil, nil, nil -- 괴수는 차량을 구동하지 않는다
	end
	local seat: any = humanoid.SeatPart
	if seat == nil or not seat:IsA("BasePart") or readString(seat, Names.Attr.VehicleSeatRole) ~= "Driver" then
		return nil, nil, nil, nil, nil, nil -- 앉지 않았거나 승객석
	end
	local vehicle = vehicleOf(seat)
	if vehicle == nil then
		return nil, nil, nil, nil, nil, nil
	end
	local vehicleId = readString(vehicle, Names.Attr.VehicleId)
	local info: any = if vehicleId ~= nil then (VehiclesData.Info :: any)[vehicleId] else nil
	local stats: any = if vehicleId ~= nil then s.aircraft.Stats[vehicleId] else nil
	if type(info) ~= "table" or info.Class ~= "Air" or type(stats) ~= "table" then
		return nil, nil, nil, nil, nil, nil -- 항공기가 아니거나 모르는 차량·능력치 표가 없는 항공기
	end
	local flightModel: any = info.FlightModel
	if flightModel ~= AircraftDrive.Model.FixedWing and flightModel ~= AircraftDrive.Model.Rotary then
		return nil, nil, nil, nil, nil, nil
	end
	local health = readNumber(vehicle, Names.Attr.VehicleHealth)
	if health ~= nil and health <= 0 then
		return nil, nil, nil, nil, nil, nil -- 파괴된 차량
	end
	-- 스트리밍으로 빠진 차체(Parent = nil)나 모델째 빠진 차량(모델 Parent = nil)은 아직 없는 것과 같다: 제약을 놓고 돌아오기를 기다린다
	-- (Studio 실측: 탑승 직후 B-2 차체가 잠깐 빠졌다 돌아왔고, 모델째 빠졌을 때 기다리지 않고 놓아 버리면 전투기 구동이 끝내 붙지 않았다).
	-- 차량이 정말 없어지면 좌석이 사라져 SeatPart 가 비므로(위에서 nil) 기다림도 끝난다. 빠진 모델에는 제약을 달지 않는다.
	local root = vehicle.PrimaryPart
	if root ~= nil and (root.Parent == nil or vehicle.Parent == nil) then
		root = nil
	end
	return vehicle, seat, root, humanoid, flightModel :: string, stats
end

-- 스트리밍(StreamingEnabled): 운전석은 왔는데 차체(PrimaryPart)가 아직 없거나 스트리밍으로 빠져 있으면, 준비될 때까지 applyDrive 를 다시 부른다.
-- PrimaryPart 속성 변화만으로는 같은 파트가 빠졌다 돌아오는 경우를 놓치므로 기다리는 동안만 Heartbeat 로도 확인한다(운전석에 앉아 있는 동안만, 준비되면 바로 끊는다).
-- vehicle = 기다릴 차량(nil = 기다리지 않는다). 같은 차량이면 연결을 그대로 두고, 바뀌거나 nil 이면 이전 연결을 정리한다(좌석 변경·하차·사망·Destroy).
local function waitForRoot(s: State, vehicle: Model?)
	if s.rootWaitVehicle == vehicle then
		return
	end
	s.rootWait:Cleanup()
	s.rootWaitVehicle = vehicle
	if vehicle ~= nil then
		s.rootWait:Add(vehicle:GetPropertyChangedSignal("PrimaryPart"):Connect(function()
			applyDrive(s)
		end))
		s.rootWait:Add(RunService.Heartbeat:Connect(function()
			if s.rootWaitVehicle == vehicle then
				applyDrive(s)
			end
		end))
	end
end

-- 항공 제약이 있어야 하는 상태인지 보고 만들거나 파괴한다(멱등). 좌석 변경·사망·진영/스폰 단계 변경·캐릭터 교체·차량 파괴·PrimaryPart 도착·Destroy 에서 부른다.
function applyDrive(s: State)
	local vehicle, seat, root, humanoid, flightModel, stats = wantedDrive(s)
	local rig = s.rig
	if rig ~= nil and (vehicle == nil or rig.Vehicle ~= vehicle or rig.Seat ~= seat or rig.Humanoid ~= humanoid) then
		releaseDrive(s) -- 더 이상 필요 없거나 다른 차량·좌석이다
		rig = nil
	end
	if rig ~= nil and vehicle ~= nil and rig.Root ~= root then
		-- 같은 차량·좌석인데 차체(PrimaryPart)가 바뀌었거나 스트리밍으로 빠졌다: 터치 눌림·엔진 회전은 남겨 다시 붙을 때 이어 쓴다
		releaseDrive(s, true)
		rig = nil
	end
	local resume = s.resume
	if resume ~= nil and (resume.Vehicle ~= vehicle or resume.Seat ~= seat) then
		-- 기다리는 사이 내렸거나 다른 차량·좌석으로 옮겼다: 남겨 둔 것을 버리고 터치 눌림을 푼다(보통 하차와 같다)
		s.resume = nil
		resume = nil
		clearTouchInput(s)
	end
	waitForRoot(s, if vehicle ~= nil and root == nil then vehicle else nil)
	if rig == nil and vehicle ~= nil and seat ~= nil and root ~= nil and humanoid ~= nil and flightModel ~= nil then
		local created = createDrive(s, vehicle, seat, root, humanoid, flightModel, stats)
		if resume ~= nil then
			created.State.Spool = resume.Spool -- 같은 운전석: 엔진 회전을 이어 쓴다(헬기 목표 속도·고정익 추력이 0 부터 다시 오르지 않게)
			s.resume = nil
		end
		s.rig = created
		bindSink(s, created)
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
-- 매 프레임(항공 제약이 있는 동안만)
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

-- 상승·하강 = 키(글자 입력 중이면 무시) ± 터치 버튼. +1 = 기수 올림·상승
local function readLift(s: State): number
	local up = s.touchLift > 0
	local down = s.touchLift < 0
	if UserInputService:GetFocusedTextBox() == nil then
		up = up or UserInputService:IsKeyDown(s.ascendKey)
		down = down or UserInputService:IsKeyDown(s.descendKey)
	end
	return (if up then 1 else 0) - (if down then 1 else 0)
end

-- 지면 프로브: 기체 중심에서 아래로 한 번. 맞은 거리 - 몸체 반높이 = 기체 바닥에서 지면·구조물까지 거리, 못 맞으면 nil(프로브 안에 없음).
local function probeClearance(s: State, rig: Rig, halfHeight: number): number?
	local excluded: { Instance } = { rig.Vehicle }
	local character = s.player.Character
	if character ~= nil then
		table.insert(excluded, character)
	end
	for _, seat in rig.Seats do
		local occupant: any = (seat :: any).Occupant
		local occupantCharacter = if occupant ~= nil then occupant.Parent else nil
		if occupantCharacter ~= nil and occupantCharacter ~= character then
			table.insert(excluded, occupantCharacter) -- 승객 캐릭터도 차량 Model 의 자식이 아니라 따로 있다
		end
	end
	s.rayParams.FilterDescendantsInstances = excluded
	local result = workspace:Raycast(
		rig.Root.Position,
		Vector3.new(0, -(halfHeight + s.client.GroundProbeDistance), 0),
		s.rayParams
	)
	if result == nil then
		return nil
	end
	return result.Distance - halfHeight
end

function onHeartbeat(s: State, dt: number)
	local rig = s.rig
	if s.destroyed or rig == nil then
		stopTicking(s)
		return
	end
	-- 내렸거나 죽었거나 차량이 사라졌거나 부서졌다면 여기서 정리한다(이벤트를 놓쳤을 때의 안전장치)
	if rig.Root.Parent == nil or rig.Vehicle.Parent == nil then
		-- 차량이 사라졌으면 해제, 차체만 스트리밍으로 빠졌으면 해제 후 돌아올 때까지 기다린다(applyDrive 가 판단)
		applyDrive(s)
		return
	end
	local wanted, _, wantedRoot = wantedDrive(s)
	if wanted ~= rig.Vehicle or wantedRoot ~= rig.Root then
		applyDrive(s)
		return
	end

	local root = rig.Root
	local look = root.CFrame.LookVector
	local throttle, steer = readThrottleSteer(rig, look)
	local raw = { Throttle = throttle, Steer = steer, Lift = readLift(s) }
	if rig.FlightModel == AircraftDrive.Model.Rotary then
		local down = {}
		if UserInputService:GetFocusedTextBox() == nil and not GuiService.MenuIsOpen then
			for _, keys in s.helicopter.Keys do
				if type(keys) == "table" then
					for _, key in keys do
						down[key] = UserInputService:IsKeyDown(Enum.KeyCode[key])
					end
				end
			end
		end
		raw = HelicopterInput.axes(
			s.helicopter.Keys,
			down,
			if GuiService.MenuIsOpen then nil else s.leftStick,
			if GuiService.MenuIsOpen then nil else s.rightStick
		)
	end
	local camera = workspace.CurrentCamera
	local desktop = s.desktop
	local blocked = UserInputService:GetFocusedTextBox() ~= nil
		or GuiService.MenuIsOpen
		or s.player:GetAttribute(Names.Attr.DevToolsInputActive) == true
	if blocked then
		raw = {
			Throttle = 0,
			Steer = 0,
			Lift = 0,
			Bank = if rig.Fighter and not UserInputService.TouchEnabled then 0 else nil,
		}
	end
	if
		desktop
		and desktop.Enabled
		and desktop.MouseFlight
		and not rig.Fighter
		and rig.FlightModel == AircraftDrive.Model.FixedWing
		and camera
		and not UserInputService.TouchEnabled
		and not blocked
		and not UserInputService:IsKeyDown(Enum.KeyCode[desktop.CursorKey])
	then
		local direction = camera.CFrame.LookVector
		local mouseSteer, targetPitch = MouseFlight.axes(
			rig.State.Yaw,
			direction.X,
			direction.Y,
			direction.Z,
			rig.Stats.TurnRate,
			desktop.TurnResponse
		)
		raw.Steer, raw.TargetPitch = mouseSteer, targetPitch
	end
	if not blocked and rig.Fighter and not UserInputService.TouchEnabled then
		local keys = s.aircraft.Fighter.Keys
		local function held(names: { string }): number
			for _, name in names do
				if UserInputService:IsKeyDown(Enum.KeyCode[name]) then
					return 1
				end
			end
			return 0
		end
		raw = {
			Throttle = held(keys.Accelerate) - held(keys.Brake),
			Steer = held(keys.TurnRight) - held(keys.TurnLeft),
			Lift = held(keys.NoseUp) - held(keys.NoseDown),
			Bank = held(keys.BankRight) - held(keys.BankLeft),
			Level = held(keys.Level) > 0,
		}
	end
	if rig.Bomber and UserInputService.TouchEnabled then
		-- 터치 폭격기(D-372): 스틱 좌우(좌석 Steer)가 PC 의 A/D 처럼 기울임 명령이다(공중만. 지상 활주는 그대로 방향 전환). 기수 버튼은 Lift 그대로.
		raw.StickBank = true
	end
	local input = AircraftDrive.sanitizeInput(raw, s.deadzone)

	-- 문맥: 지면 프로브(Raycast 라 높이 지형의 산·언덕·고지 기지 활주로도 그대로 잰다)·고도(GroundY 고정 기준면 대비 기체 바닥 — 지형 높이가 아니다)·위치·맵 반변
	local position = root.Position
	local halfHeight = root.Size.Y / 2
	local altitude = position.Y - halfHeight - s.groundY
	local context: AircraftDrive.Context = {
		Clearance = probeClearance(s, rig, halfHeight),
		Altitude = altitude,
		X = position.X,
		Z = position.Z,
		Half = s.half,
		IdleSinkSpeed = if rig.FlightModel == AircraftDrive.Model.Rotary then s.helicopter.IdleSinkSpeed else nil,
		Bomber = rig.Bomber, -- 폭격기 자세 규칙(PC 키 Bank·터치 StickBank 입력일 때 AircraftDrive 가 쓴다)
	}

	-- 실제 속도로 상태를 다시 맞춘다(벽·지면에 막혀 멈추면 가속이 이어지지 않는다).
	-- 투영 방향은 실제 자세(LookVector, AlignOrientation 으로 늦게 따라옴)가 아니라 직전 목표 자세다(AircraftDrive.measuredSpeed): 선회·기수 조작 중에 추력 없이 속도가 줄지 않게.
	local actual = root.AssemblyLinearVelocity
	local previous = rig.State
	local speed = AircraftDrive.measuredSpeed(rig.FlightModel, previous, actual.X, actual.Y, actual.Z)
	local actualState: AircraftDrive.State = {
		Speed = speed,
		Yaw = previous.Yaw,
		Pitch = previous.Pitch,
		Roll = previous.Roll,
		Vy = actual.Y,
		Grounded = previous.Grounded,
		Spool = previous.Spool,
		Side = actual.X * math.cos(previous.Yaw) - actual.Z * math.sin(previous.Yaw),
	}

	local newState, output = AircraftDrive.step(
		s.aircraft,
		rig.FlightModel,
		rig.Stats,
		readNumber(rig.Vehicle, Names.Attr.VehicleSpeedScale),
		actualState,
		input,
		context,
		dt
	)
	rig.State = newState
	rig.Info =
		{ Speed = output.Speed, Altitude = output.Altitude, Grounded = output.Grounded, FlightModel = rig.FlightModel }

	local velocity = output.Velocity
	rig.Linear.VectorVelocity = Vector3.new(velocity.x, velocity.y, velocity.z)
	rig.Align.CFrame = attitudeFrame(output.Yaw, output.Pitch, output.Roll)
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
	s.rootWait:Cleanup()
	s.rootWaitVehicle = nil
	s.resume = nil
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	if state == s then
		state = nil
	end
end

local AircraftDriveController = {
	Name = "AircraftDriveController",
	Priority = 67,
}

function AircraftDriveController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "AircraftDriveController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local aircraft: any = config.Aircraft
	assert(
		type(aircraft) == "table"
			and type(aircraft.Client) == "table"
			and type(aircraft.Client.Keys) == "table"
			and type(aircraft.Stats) == "table",
		"AircraftDriveController: Config.Aircraft(Client·Keys·Stats)가 없다"
	)
	local client: any = aircraft.Client
	local vehicleConfig: any = config.Vehicle
	assert(
		type(vehicleConfig) == "table" and type(vehicleConfig.Client) == "table",
		"AircraftDriveController: Config.Vehicle.Client 가 없다"
	)
	local mapConfig: any = config.Map
	assert(
		type(mapConfig) == "table" and Validate.finite(mapConfig.GroundY) and Validate.number(mapConfig.Size, 0),
		"AircraftDriveController: Config.Map(GroundY·Size)가 없다"
	)
	for _, key in
		{
			"VelocityMaxForce",
			"ForcePerMass",
			"AlignMaxTorque",
			"TorquePerInertia",
			"AlignResponsiveness",
			"GroundProbeDistance",
			"SinkPriority",
		}
	do
		requiredSetting(client, key, "Config.Aircraft.Client")
	end
	assert(
		type(aircraft.Bomber) == "table" and type(aircraft.Bomber.Bases) == "table",
		"AircraftDriveController: Config.Aircraft.Bomber.Bases 가 없다"
	)
	assert(
		requiredSetting(aircraft.Bomber, "AlignResponsiveness", "Config.Aircraft.Bomber") > 0,
		"AircraftDriveController: Config.Aircraft.Bomber.AlignResponsiveness 는 0 보다 커야 한다"
	)
	assert(
		type(client.SinkActionName) == "string" and client.SinkActionName ~= "",
		"AircraftDriveController: Config.Aircraft.Client.SinkActionName 이 없다"
	)

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true -- 수면은 지면으로 보지 않는다(물은 충돌이 없다)

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		helicopter = config.Helicopter,
		desktop = config.DesktopControls,
		controllers = ctx.Controllers,
		leftStick = { 0, 0 },
		rightStick = { 0, 0 },
		aircraft = aircraft,
		client = client,
		vehicleClient = vehicleConfig.Client,
		groundY = mapConfig.GroundY,
		half = mapConfig.Size / 2,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Aircraft.Client"),
		deadzone = requiredSetting(client, "InputDeadzone", "Config.Aircraft.Client"),
		ascendKey = keyCodeOf(client.Keys, "Ascend"),
		descendKey = keyCodeOf(client.Keys, "Descend"),
		rayParams = rayParams,
		touchLift = 0,
		rig = nil,
		heartbeat = nil,
		rootWait = Janitor.new(),
		rootWaitVehicle = nil,
		resume = nil,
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
function AircraftDriveController.Start(_ctx: Context) end

-- 터치 상승/하강 버튼의 눌림(AircraftController 가 전달). +1 = 상승·기수 올림, -1 = 하강·기수 내림, 0 = 뗌. 유한하지 않은 값은 0 으로 본다.
function AircraftDriveController.setTouchLift(lift: number)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	s.touchLift = if Validate.finite(lift) then math.clamp(lift, -1, 1) else 0
end

-- HUD 가 읽는 마지막 계산값(대기 속도·지면 대비 고도·지상 여부·기종). 운전 중이 아니거나 아직 한 프레임도 계산하지 않았으면 nil.
function AircraftDriveController.getFlightInfo(): FlightInfo?
	local s = state
	if s == nil or s.rig == nil then
		return nil
	end
	local info = s.rig.Info
	if info == nil then
		return nil
	end
	return { Speed = info.Speed, Altitude = info.Altitude, Grounded = info.Grounded, FlightModel = info.FlightModel }
end

-- 시험·점검용 읽기 전용 접근
function AircraftDriveController.getState(): {
	Driving: boolean,
	Ticking: boolean,
	Sinking: boolean,
	TouchLift: number,
	FlightModel: string?,
	Bomber: boolean,
	WaitingForRoot: boolean,
	Spool: number?,
}?
	local s = state
	if s == nil then
		return nil
	end
	local rig = s.rig
	return {
		Driving = rig ~= nil,
		Ticking = s.heartbeat ~= nil,
		Sinking = rig ~= nil and rig.SinkBound,
		TouchLift = s.touchLift,
		FlightModel = if rig ~= nil then rig.FlightModel else nil,
		Bomber = rig ~= nil and rig.Bomber,
		WaitingForRoot = s.rootWaitVehicle ~= nil, -- 운전석에 앉았지만 차체(PrimaryPart)가 아직 스트리밍되지 않아 기다리는 중
		Spool = if rig ~= nil then rig.State.Spool else nil, -- 엔진 회전(0~1, 시동 시간이 있는 기종만)
	}
end

function AircraftDriveController.setTouchRotary(stick: string, x: number, y: number)
	local s = state
	if not s or not Validate.finite(x) or not Validate.finite(y) then
		return
	end
	local values = { math.clamp(x, -1, 1), math.clamp(y, -1, 1) }
	if stick == "Left" then
		s.leftStick = values
	elseif stick == "Right" then
		s.rightStick = values
	end
end

return AircraftDriveController
