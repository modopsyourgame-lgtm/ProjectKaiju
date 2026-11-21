--!strict
-- [Roblox · 클라이언트] 항공기 경고 컨트롤러 (Priority 109). 계약: docs/DECISIONS.md D-395, 설정 Config.AircraftWarning, 판단 Logic/AircraftWarning, 화면·소리 Ui/AircraftWarningView, 서버 Services/AircraftWarningService.
-- 하는 일: 항공기 운전석에 앉은 본인에게만 경고 문구(빨강)와 소리를 낸다. 경고 5가지의 원천은 모두 이미 있는 상태다(새 게임 규칙 없음):
--   (1) 미사일 접근 — 서버가 그 운전자에게만 보내는 AircraftWarning.Missile(개수·가장 가까운 거리). 만료 시간이 지나도록 새 알림이 없으면 끈다.
--   (1b) 고정 경고(D-400) — 적이 이 기체를 공중 표적 유도탄으로 고정했다. 서버가 그 운전자에게만 보내는 AircraftWarning.Lock(수). 같은 만료 규칙. 소리는 이어서 반복하는 연속음(Looped)이다.
--   (2) 지형 접근 풀업 — 고정익이 지금 속도로 계속 날 때 앞쪽 지점마다 실제 지면 높이를 위에서 아래로 쏜 레이캐스트로 읽는다(하드코딩 고도 없음. 높이 지형·건물·나무 윗면이 그대로 반영된다).
--       표시 전용이라 서버 검증이 필요 없다: 틀려도 문구·소리만 틀릴 뿐 어떤 판정·피해·포인트도 이 값에 기대지 않는다(충돌 피해는 서버 AircraftCrash 가 따로 추정한다).
--   (3) 기체 손상 — 서버가 쓰는 차량 Attribute VehicleHealth·VehicleMaxHealth.  (4) 플레어 소진 — 서버가 쓰는 차량 Attribute FlareCount(플레어를 쓰는 군 전투기·폭격기만).
-- 하지 않는 일: 판정·피해 확정·서버로 보내기 — 이 컨트롤러는 아무것도 서버에 보내지 않는다(클라이언트가 "경고 켜짐"을 알리는 구조가 없다). 입력도 받지 않는다(키·버튼 없음).
-- 대상 = Data/Vehicles Class "Air" 의 운전석(군·민간 진영 모두. 괴수 제외). 승객석·걷는 중·다른 사람의 기체에서는 아무것도 보이지도 들리지도 않는다.
-- 수명주기: Init 에서 상태·Heartbeat 를 연결하고 PlayerGui 가 있으면 화면도 만든다(대기 금지·서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다. Start 는 서버 이벤트를 연결한다.
-- Heartbeat 연결은 하나이고 Ui.RefreshSeconds 마다 판단한다(지형 읽기는 Terrain.ScanInterval 마다, 조종 중에만).
-- 공개: 시험·점검용 getState() 하나뿐이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Logic = Shared:WaitForChild("Logic")
local AircraftWarning = require(Logic:WaitForChild("AircraftWarning"))
local Flare = require(Logic:WaitForChild("Flare"))
local SpawnFlow = require(Logic:WaitForChild("SpawnFlow"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

local Ui = script.Parent.Parent:WaitForChild("Ui")
local AircraftWarningView = require(Ui:WaitForChild("AircraftWarningView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 내가 앉은 항공기(운전석)
type Seat = {
	Vehicle: Model,
	VehicleId: string,
	FlightModel: string,
	FlareSupported: boolean,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	config: any, -- 집계 Config
	cfg: any, -- Config.AircraftWarning
	controllers: { [string]: any },
	view: AircraftWarningView.View?,
	logic: AircraftWarning.State,
	vehicle: Model?, -- 지금 판단 중인 기체
	seats: { BasePart }, -- 그 기체의 좌석들(탑승자 캐릭터를 레이에서 빼려고)
	rayParams: RaycastParams,
	missileCount: number?, -- 서버가 마지막으로 알린 쫓는 미사일 수
	missileAt: number?, -- 그 알림을 받은 시각(서버 시계)
	lockCount: number?, -- 서버가 마지막으로 알린 나를 고정한 상대 수(D-400)
	lockAt: number?, -- 그 알림을 받은 시각(서버 시계)
	nextTerrainAt: number, -- 다음 지형 읽기 시각
	terrainThreat: boolean, -- 마지막으로 읽은 지형 위협
	terrainScans: number, -- 지형을 읽은 횟수(시험·점검용)
	rays: number, -- 쏜 레이 수(시험·점검용)
	accumulator: number,
	lines: { string }, -- 지금 보이는 경고 종류(시험·점검용)
	owner: string?,
	received: number, -- 받아들인 미사일 알림 수(시험·점검용)
	lockReceived: number, -- 받아들인 고정 경고 알림 수(시험·점검용)
	destroyed: boolean,
}

local LOG_TAG = "AircraftWarning"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function finiteNumber(value: any): number?
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

local function toVec(v: Vector3): AircraftWarning.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

-- 내가 앉은 좌석이 항공기 운전석이면 그 정보, 아니면 nil. (진행 중인 조종 = 괴수가 아니고 살아 있고 파괴되지 않은 기체의 운전석)
local function seatedAircraft(s: State): Seat?
	local faction: any = s.player:GetAttribute(Names.Attr.Faction)
	if faction == nil or faction == Names.Faction.Monster then
		return nil
	end
	-- 스폰 단계가 알려져 있고 살아 있음이 아니면(죽음·전환 중) 숨긴다. 단계가 아직 복제되지 않았으면(nil) 좌석·체력으로만 본다.
	local phase = s.player:GetAttribute(Names.Attr.SpawnPhase)
	if phase ~= nil and phase ~= SpawnFlow.Phase.Alive then
		return nil
	end
	local character = s.player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	if humanoid == nil or humanoid.Health <= 0 or seat == nil then
		return nil
	end
	if seat:GetAttribute(Names.Attr.VehicleSeatRole) ~= "Driver" then
		return nil -- 승객석: 경고는 조종사 본인에게만
	end
	local node: any = seat
	while node ~= nil and node ~= workspace and node:GetAttribute(Names.Attr.VehicleId) == nil do
		node = node.Parent
	end
	if node == nil or node == workspace or not node:IsA("Model") then
		return nil
	end
	local vehicleId: any = node:GetAttribute(Names.Attr.VehicleId)
	if type(vehicleId) ~= "string" then
		return nil
	end
	local info: any = (VehiclesData.Info :: any)[vehicleId]
	if type(info) ~= "table" or info.Class ~= "Air" then
		return nil
	end
	local flightModel: any = info.FlightModel
	if flightModel ~= "FixedWing" and flightModel ~= "Rotary" then
		return nil
	end
	local health: any = node:GetAttribute(Names.Attr.VehicleHealth)
	if type(health) == "number" and health <= 0 then
		return nil -- 파괴된 기체
	end
	local base: string? = info.EquipmentBase
	return {
		Vehicle = node :: Model,
		VehicleId = vehicleId,
		FlightModel = flightModel :: string,
		-- 플레어 알약은 군 진영에게만 보이고 서버도 군만 쏘게 하므로 소진 경고도 군만
		FlareSupported = faction == Names.Faction.Military and Flare.supports(s.config.Flare, vehicleId, base),
	}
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

----------------------------------------------------------------------
-- 지형: 앞쪽 지점의 실제 지면 높이를 읽는다
----------------------------------------------------------------------

-- 지금 지형 위협이 있는가(읽은 지면 높이로 Logic/AircraftWarning.terrainThreat 가 판단). 검사 대상이 아니면(지상·느림·착륙 접근·헬기) 레이를 쏘지 않고 false.
local function evaluateTerrain(s: State, seat: Seat): boolean
	local vehicle = seat.Vehicle
	local root = vehicle.PrimaryPart
	if root == nil or root.Parent == nil then
		return false
	end
	local velocity = root.AssemblyLinearVelocity
	local drive: any = s.controllers.AircraftDriveController
	local flight: any = if drive ~= nil and drive.getFlightInfo ~= nil then drive.getFlightInfo() else nil
	local gear: any = vehicle:GetAttribute(s.config.Helicopter.Gear.Attribute)
	if
		not AircraftWarning.terrainEligible(s.cfg, {
			FlightModel = seat.FlightModel,
			Grounded = if flight ~= nil then flight.Grounded == true else nil,
			Speed = velocity.Magnitude,
			GearDown = gear == true, -- 값이 true = 운전자가 G 로 직접 내렸다(처음 소환 때 기본 상태는 값 없음)
		})
	then
		return false
	end
	s.terrainScans += 1
	local samples = AircraftWarning.terrainSamples(s.cfg, toVec(root.Position), toVec(velocity))
	local extent = AircraftWarning.rayExtent(s.cfg, s.config.Aircraft.Altitude, s.config.Map.GroundY)
	-- 탑승자 캐릭터도 레이에서 뺀다(승객 캐릭터는 차량 Model 의 자식이 아니라 따로 있다)
	local excluded: { Instance } = { vehicle }
	local character = s.player.Character
	if character ~= nil then
		table.insert(excluded, character)
	end
	for _, seatPart in s.seats do
		local occupant: any = (seatPart :: any).Occupant
		local occupantCharacter = if occupant ~= nil then occupant.Parent else nil
		if occupantCharacter ~= nil and occupantCharacter ~= character then
			table.insert(excluded, occupantCharacter)
		end
	end
	s.rayParams.FilterDescendantsInstances = excluded
	local grounds: { AircraftWarning.GroundSample } = {}
	for _, sample in samples do
		-- 비행 한계보다 위에서 아래로 쏜다: 그 자리의 가장 높은 지면·구조물 윗면이 맞는다(레이가 못 맞춘 곳 = 스트리밍 밖·바다는 비행 최저 높이를 지면으로 본다)
		s.rays += 1
		local hit = workspace:Raycast(
			Vector3.new(sample.X, extent.TopY, sample.Z),
			Vector3.new(0, -extent.Length, 0),
			s.rayParams
		)
		table.insert(grounds, { T = sample.T, Y = sample.Y, Ground = if hit ~= nil then hit.Position.Y else nil })
	end
	local threat = AircraftWarning.terrainThreat(s.cfg, {
		HalfHeight = root.Size.Y / 2,
		FloorY = extent.FloorY,
		Samples = grounds,
	})
	return threat.Threat
end

----------------------------------------------------------------------
-- 판단·화면
----------------------------------------------------------------------

local function stopSounds(s: State)
	local view = s.view
	if view ~= nil then
		view:StopAllSounds()
	end
end

-- 조종석이 아니게 됐을 때: 화면·소리·판단 상태를 모두 치운다
local function clearAll(s: State)
	local view = s.view
	if view ~= nil then
		view:Render({})
		view:StopAllSounds()
	end
	s.logic = AircraftWarning.newState()
	s.vehicle = nil
	table.clear(s.seats)
	s.missileCount = nil
	s.missileAt = nil
	s.lockCount = nil
	s.lockAt = nil
	s.terrainThreat = false
	s.nextTerrainAt = 0
	table.clear(s.lines)
	s.owner = nil
end

local function bindVehicle(s: State, seat: Seat)
	-- 다른 기체로 옮겼으면 판단 상태(플레어 소진 순간 검출·지형 유지 시간·소리 소유)를 새로 시작한다. 미사일 알림은 서버가 해제를 보내므로 지우지 않는다.
	s.vehicle = seat.Vehicle
	s.logic = AircraftWarning.newState()
	s.seats = seatsOf(seat.Vehicle)
	s.terrainThreat = false
	s.nextTerrainAt = 0
	stopSounds(s)
end

local function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local seat = if s.cfg.Enabled then seatedAircraft(s) else nil
	if seat == nil then
		if s.vehicle ~= nil or #s.lines > 0 or s.missileCount ~= nil or s.lockCount ~= nil then
			clearAll(s)
		end
		return
	end
	if s.vehicle ~= seat.Vehicle then
		bindVehicle(s, seat)
	end
	local now = serverNow()
	local threat: boolean? = nil
	if now >= s.nextTerrainAt then
		s.terrainThreat = evaluateTerrain(s, seat)
		threat = s.terrainThreat
		s.nextTerrainAt = now + s.cfg.Terrain.ScanInterval
	end
	local vehicle = seat.Vehicle
	local newLogic, result = AircraftWarning.step(s.cfg, s.logic, {
		Now = now,
		FlightModel = seat.FlightModel,
		FlareSupported = seat.FlareSupported,
		MissileCount = s.missileCount,
		MissileAt = s.missileAt,
		LockCount = s.lockCount,
		LockAt = s.lockAt,
		TerrainThreat = threat,
		Health = finiteNumber(vehicle:GetAttribute(Names.Attr.VehicleHealth)),
		MaxHealth = finiteNumber(vehicle:GetAttribute(Names.Attr.VehicleMaxHealth)),
		FlareCount = finiteNumber(vehicle:GetAttribute(Names.Attr.FlareCount)),
	})
	s.logic = newLogic

	local strings: any = s.config.Strings.AircraftWarning
	local texts: { string } = {}
	table.clear(s.lines)
	for _, line in result.Lines do
		table.insert(texts, strings[line.TextId])
		table.insert(s.lines, line.Kind)
	end
	view:Render(texts)
	s.owner = result.Owner
	-- 소리는 하나: 멈춘 뒤 낸다(소유자가 바뀔 때 두 소리가 겹치지 않게)
	if result.Stop ~= nil then
		view:StopSound(result.Stop)
	end
	if result.Play ~= nil then
		view:PlaySound(result.Play)
	end
end

----------------------------------------------------------------------
-- 서버 이벤트
----------------------------------------------------------------------

-- AircraftWarning.Missile = { Count, Nearest?, ServerTime }. 모양이 틀리면 버린다. Count 0 = 해제.
local function onMissile(s: State, payload: any)
	if s.destroyed then
		return
	end
	local count = AircraftWarning.parseMissile(s.cfg, payload)
	if count == nil then
		return
	end
	s.received += 1
	if count == 0 then
		s.missileCount = nil
		s.missileAt = nil
	else
		s.missileCount = count
		s.missileAt = serverNow()
	end
end

-- AircraftWarning.Lock = { Count, ServerTime }. 모양이 틀리면 버린다. Count 0 = 해제. (D-400)
local function onLock(s: State, payload: any)
	if s.destroyed then
		return
	end
	local count = AircraftWarning.parseLock(s.cfg, payload)
	if count == nil then
		return
	end
	s.lockReceived += 1
	if count == 0 then
		s.lockCount = nil
		s.lockAt = nil
	else
		s.lockCount = count
		s.lockAt = serverNow()
	end
end

----------------------------------------------------------------------
-- 화면
----------------------------------------------------------------------

local function buildView(s: State, playerGui: Instance)
	local view = AircraftWarningView.new({ Parent = playerGui, Config = s.config })
	s.janitor:Add(function()
		view:Destroy()
	end)
	s.view = view
	refresh(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	s.janitor:Cleanup()
	if state == s then
		state = nil
	end
end

local AircraftWarningController = {
	Name = "AircraftWarningController",
	Priority = 109,
}

function AircraftWarningController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "AircraftWarningController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local cfg: any = config.AircraftWarning
	assert(
		type(cfg) == "table" and type(cfg.Ui) == "table" and type(cfg.Kinds) == "table",
		"AircraftWarningController: Config.AircraftWarning(Ui·Kinds 포함)가 없다"
	)
	assert(
		type(config.Strings) == "table" and type(config.Strings.AircraftWarning) == "table",
		"AircraftWarningController: Config.Strings.AircraftWarning 이 없다"
	)

	local janitor = Janitor.new()
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true -- 수면은 지면으로 보지 않는다(물은 충돌이 없다)
	rayParams.RespectCanCollide = true -- 충돌하지 않는 장식 파트는 지면이 아니다
	local s: State = {
		player = player,
		janitor = janitor,
		config = config,
		cfg = cfg,
		controllers = ctx.Controllers or {},
		view = nil,
		logic = AircraftWarning.newState(),
		vehicle = nil,
		seats = {},
		rayParams = rayParams,
		missileCount = nil,
		missileAt = nil,
		lockCount = nil,
		lockAt = nil,
		nextTerrainAt = 0,
		terrainThreat = false,
		terrainScans = 0,
		rays = 0,
		accumulator = 0,
		lines = {},
		owner = nil,
		received = 0,
		lockReceived = 0,
		destroyed = false,
	}
	state = s
	janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
	local interval = cfg.Ui.RefreshSeconds
	janitor:Add(RunService.Heartbeat:Connect(function(dt: number)
		if s.destroyed then
			return
		end
		s.accumulator += dt
		if s.accumulator >= interval then
			s.accumulator = 0
			refresh(s)
		end
	end))
	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		buildView(s, playerGui)
	end
end

function AircraftWarningController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.config.Aircraft.Client.WaitForChildTimeout)
		if s.destroyed then
			return
		end
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 항공기 경고 화면을 만들 수 없다")
		else
			buildView(s, playerGui)
		end
	end
	local connection = Net.onClientEvent(Names.Remote.AircraftWarningMissile, function(payload: any)
		onMissile(s, payload)
	end)
	if s.destroyed then
		connection:Disconnect() -- 리모트를 기다리는 사이 정리됐다
		return
	end
	s.janitor:Add(connection)
	local lockConnection = Net.onClientEvent(Names.Remote.AircraftWarningLock, function(payload: any)
		onLock(s, payload)
	end)
	if s.destroyed then
		lockConnection:Disconnect()
		return
	end
	s.janitor:Add(lockConnection)
end

-- 시험·점검용 읽기 전용 접근
function AircraftWarningController.getState(): {
	Seated: boolean,
	Lines: { string },
	Owner: string?,
	MissileCount: number?,
	LockCount: number?,
	TerrainScans: number,
	Rays: number,
	Received: number,
	LockReceived: number,
	HasSound: { [string]: boolean },
}?
	local s = state
	if s == nil then
		return nil
	end
	local hasSound: { [string]: boolean } = {}
	if s.view ~= nil then
		for kind in s.cfg.Kinds do
			hasSound[kind] = s.view:HasSound(kind)
		end
	end
	return {
		Seated = s.vehicle ~= nil,
		Lines = table.clone(s.lines),
		Owner = s.owner,
		MissileCount = s.missileCount,
		LockCount = s.lockCount,
		TerrainScans = s.terrainScans,
		Rays = s.rays,
		Received = s.received,
		LockReceived = s.lockReceived,
		HasSound = hasSound,
	}
end

return AircraftWarningController
