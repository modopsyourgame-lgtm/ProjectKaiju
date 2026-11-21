--!strict
-- [서버 서비스 · Priority 80] AirLockService: 공중 표적 고정(D-400). 설정 Config.AirLock, 순수 규칙 Logic/AirLock.
--
-- 이 파일은 얇은 연결부다. 고정 규칙(원뿔·거리·고정 시간·유지·유예)은 순수 모듈 Logic/AirLock 이 하고, 여기는 Roblox 사실(운전석·기체 방향·표적 후보·피아·생존·탄약)을 규칙의 입력으로 바꾸고
-- 결과(고정 상태)를 조종사에게 알리고 발사·경고가 읽을 수 있게 보관한다.
--
-- [핵심 불변식]
--   - 클라이언트는 "공중 표적 유도탄을 골랐다/해제했다"(AirLock.Select, boolean 하나)만 보낸다. 어떤 표적을 고정할지·고정됐는지·시간은 전부 서버가 정한다(표적·위치·시간을 보낼 수 없다).
--     선택 알림은 Config.AirLock.SelectExpireSeconds 안에 갱신되지 않으면 서버가 스스로 끈다(클라이언트가 끊겨도 고정이 남지 않는다).
--   - 고정은 운전석의 살아 있는 운전자(전투기, D-401: 지상 발사차 Patriot·S-400)가 공중 표적 유도탄 슬롯(Config.VehicleWeapons[무기].AirLock 이 있는 무기)을 싣고 탄이 남아 있을 때만 계산한다.
--     고정 조건은 Config.AirLock 에 무기 설정의 AirLock 표 값을 덮어쓴 것(Logic/AirLock.configFor)이다. 원뿔 축은 포탑 무기(지상 발사차)면 포탑(발사관) 조준 방향(Attr TurretYaw/TurretPitch), 아니면 기수(차체 앞)다.
--   - 표적 후보 = 사람이 조종하는 적 항공기(Class Air 운전석의 살아 있는 플레이어 + 살아 있는 기체) + 비행 중인(MonsterFlying) 살아 있는 항공형 괴수. 아군·같은 클랜 판정은 기존 피아 규칙
--     RelationService.canDamage(조종사, 표적 주인) 그대로다(아군·같은 클랜은 후보가 아니다). 자기 기체는 후보가 아니다.
--   - 발사(VehicleWeaponService.onFire)는 lockedTarget(기체)로 고정된 표적을 읽어 투사체의 HomingTarget 으로 넘긴다. 표적이 된 쪽의 경고(AircraftWarningService)는 getLockersOf(표적)로 읽는다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). 핸들러는 한 동기 구간이고 yield 가 없다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local AirLock = require(Shared:WaitForChild("Logic"):WaitForChild("AirLock"))
local VehicleWeapon = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeapon"))
local VehicleWeaponsData = require(Shared:WaitForChild("EquipmentData")).Weapons
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Signal = require(Util:WaitForChild("Signal"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Record = {
	Vehicle: Model,
	State: AirLock.State,
	SelectedAt: number,
	Target: Model?,
	LastSentAt: number,
	LastPhase: string,
	LockSeconds: number, -- 이 조종사가 쓰는 무기의 고정 시간(알림에 실어 화면의 진행률을 맞춘다)
}

local AirLockService = {}
AirLockService.Name = "AirLockService"
AirLockService.Priority = 80

-- 고정됐을 때: :Connect(function(player: Player, vehicle: Model, target: Model) end)
AirLockService.Locked = Signal.new()
-- 고정(또는 고정 중)을 놓았을 때: :Connect(function(player: Player, vehicle: Model) end)
AirLockService.Released = Signal.new()

local PHASE_ALIVE = "Alive"
local ROLE_DRIVER = "Driver"
local CLASS_AIR = "Air"
local ROOT_PART = "HumanoidRootPart"

local records: { [Player]: Record } = {}
local counters = {
	Scans = 0,
	Selected = 0,
	Locks = 0,
	Released = 0,
	Sent = 0,
	Rejected = 0,
}
local janitor = Janitor.new()
local services: { [string]: any } = {}
local accumulator = 0

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function toVec(v: Vector3): AirLock.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

function AirLockService.getCounters(): {
	Scans: number,
	Selected: number,
	Locks: number,
	Released: number,
	Sent: number,
	Rejected: number,
}
	return table.clone(counters)
end

-- 시험·진단용: 그 조종사의 고정 상태 복사본(없으면 nil)
function AirLockService.getState(player: Player): AirLock.State?
	local record = records[player]
	return if record ~= nil then table.clone(record.State) else nil
end

-- 운전석 운전자의 차량. 걷는 중·승객석·좌석 없음이면 nil. requireAir 이면 항공기만(표적 후보용 — 고정을 거는 쪽은 D-401 부터 지상 발사차도 된다).
local function pilotVehicleOf(player: Player, requireAir: boolean?): (Model?, Humanoid?)
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local vehicleService = services.VehicleService
	local seat = if humanoid ~= nil then humanoid.SeatPart else nil
	if humanoid == nil or seat == nil or vehicleService == nil then
		return nil, humanoid
	end
	local vehicle: Model? = vehicleService.getVehicleOf(seat)
	if vehicle == nil then
		return nil, humanoid
	end
	local info = vehicleService.getVehicleInfo(vehicle)
	if info == nil or (requireAir == true and info.Class ~= CLASS_AIR) then
		return nil, humanoid
	end
	for _, entry in vehicleService.getSeats(vehicle) do
		if entry.Part == seat and entry.Role == ROLE_DRIVER and entry.Occupant == player then
			return vehicle, humanoid
		end
	end
	return nil, humanoid
end

-- 이 차량이 공중 표적 유도탄을 싣고 아직 탄이 남았는가(Config.VehicleWeapons[무기].AirLock 이 있는 슬롯). 있으면 (무기 ID, 무기 설정).
local function airLockWeaponOf(vehicle: Model): (string?, any?)
	local weaponService = services.VehicleWeaponService
	if weaponService == nil then
		return nil, nil
	end
	local views = weaponService.getWeaponState(vehicle)
	if views == nil then
		return nil, nil
	end
	for _, view in views do
		local cfg = (Config.VehicleWeapons :: any)[view.WeaponId]
		if type(cfg) == "table" and cfg.AirLock ~= nil and (view.Mag > 0 or view.Reserve > 0) then
			return view.WeaponId, cfg
		end
	end
	return nil, nil
end

-- 원뿔의 축(월드 방향): 포탑 무기(지상 발사차)는 포탑(발사관) 조준 방향 — 차체 기준 TurretYaw/TurretPitch(서버가 Vehicle.Aim 을 가동 범위로 잘라 쓴 값) —, 그 밖(전투기)은 기수.
local function lockForward(vehicle: Model, primary: BasePart, weaponId: string): Vector3
	local info = (VehicleWeaponsData.Info :: any)[weaponId]
	if info ~= nil and info.Turret == true then
		local yaw = vehicle:GetAttribute(Names.Attr.TurretYaw)
		local pitch = vehicle:GetAttribute(Names.Attr.TurretPitch)
		local local3 =
			VehicleWeapon.dirOf(if type(yaw) == "number" then yaw else 0, if type(pitch) == "number" then pitch else 0)
		return primary.CFrame:VectorToWorldSpace(Vector3.new(local3.x, local3.y, local3.z))
	end
	return primary.CFrame.LookVector
end

-- 조종사가 지금 계산 대상인가: 접속 중·운전석 운전자·살아 있음·같은 차량·진영(군)·탄 남음. 맞으면 (true, 차량, 무기 ID, 무기 설정).
local function validPilot(player: Player, record: Record): (boolean, Model?, string?, any?)
	if player.Parent ~= Players then
		return false, nil
	end
	local vehicle, humanoid = pilotVehicleOf(player)
	local vehicleService = services.VehicleService
	local info = if vehicle ~= nil and vehicleService ~= nil then vehicleService.getVehicleInfo(vehicle) else nil
	if vehicle == nil or humanoid == nil or info == nil or vehicle ~= record.Vehicle then
		return false, nil
	end
	if humanoid.Health <= 0 or not info.Alive or vehicle.PrimaryPart == nil then
		return false, nil
	end
	local spawnService = services.SpawnService
	if spawnService ~= nil and (spawnService.getPhase(player) ~= PHASE_ALIVE or spawnService.isSpawnHeld()) then
		return false, nil
	end
	local factionService = services.FactionService
	if factionService ~= nil and factionService.getFaction(player) ~= Names.Faction.Military then
		return false, nil
	end
	local weaponId, weaponCfg = airLockWeaponOf(vehicle)
	if weaponId == nil then
		return false, nil
	end
	return true, vehicle, weaponId, weaponCfg
end

type Target = { Model: Model, Owner: Player, Position: Vector3 }

-- 표적 후보 목록(한 번의 계산마다 한 번): 사람이 조종하는 살아 있는 항공기 + 비행 중인 살아 있는 항공형 괴수. 피아·자기 자신은 조종사마다 아래에서 거른다.
local function collectTargets(): { Target }
	local targets: { Target } = {}
	local vehicleService = services.VehicleService
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		if character ~= nil and humanoid ~= nil and humanoid.Health > 0 then
			if character:GetAttribute(Names.Attr.MonsterFlying) == true then
				local root = character:FindFirstChild(ROOT_PART)
				if root ~= nil and root:IsA("BasePart") then
					table.insert(targets, { Model = character, Owner = other, Position = (root :: BasePart).Position })
				end
			else
				local vehicle, _ = pilotVehicleOf(other, true)
				local info = if vehicle ~= nil and vehicleService ~= nil
					then vehicleService.getVehicleInfo(vehicle)
					else nil
				if vehicle ~= nil and info ~= nil and info.Alive and vehicle.PrimaryPart ~= nil then
					table.insert(targets, { Model = vehicle, Owner = other, Position = vehicle.PrimaryPart.Position })
				end
			end
		end
	end
	return targets
end

-- 이 조종사의 후보: 자기 기체·같은 사람 제외, 기존 피아 규칙(canDamage)을 통과하는 것만, 가까운 순으로 MaxCandidates 개
local function candidatesFor(
	player: Player,
	vehicle: Model,
	origin: Vector3,
	targets: { Target }
): ({ AirLock.Candidate }, { [any]: Target })
	local relation = services.RelationService
	local picked: { Target } = {}
	for _, target in targets do
		if target.Model ~= vehicle and target.Owner ~= player then
			local allowed = if relation ~= nil then relation.canDamage(player, target.Owner) else true
			if allowed then
				table.insert(picked, target)
			end
		end
	end
	table.sort(picked, function(a: Target, b: Target)
		return (a.Position - origin).Magnitude < (b.Position - origin).Magnitude
	end)
	local candidates: { AirLock.Candidate } = {}
	local byId: { [any]: Target } = {}
	for index = 1, math.min(#picked, Config.AirLock.MaxCandidates) do
		local target = picked[index]
		table.insert(candidates, { Id = target.Model, Position = toVec(target.Position) })
		byId[target.Model] = target
	end
	return candidates, byId
end

local function send(player: Player, record: Record, phase: string, now: number)
	Net.fireClient(Names.Remote.AirLockState, player, {
		Phase = phase,
		Target = record.Target,
		Since = record.State.Since,
		LockSeconds = record.LockSeconds,
		ServerTime = now,
	})
	record.LastSentAt = now
	record.LastPhase = phase
	counters.Sent += 1
end

-- 기록을 지운다(조종사가 내렸거나 선택을 껐거나 기체가 사라졌을 때). 고정(중)이었으면 해제를 알린다.
local function release(player: Player, notify: boolean)
	local record = records[player]
	if record == nil then
		return
	end
	records[player] = nil
	if record.State.TargetId ~= nil then
		counters.Released += 1
		AirLockService.Released:Fire(player, record.Vehicle)
	end
	if notify and record.LastPhase ~= AirLock.Phase.None and player.Parent == Players then
		record.Target = nil
		record.State = AirLock.newState()
		send(player, record, AirLock.Phase.None, serverNow())
	end
end

-- AirLock.Select: 공중 표적 유도탄을 골랐다(true)/해제했다(false)
local function onSelect(player: Player, on: boolean)
	if player.Parent ~= Players or not Config.AirLock.Enabled then
		return
	end
	if on ~= true then
		release(player, true)
		return
	end
	local vehicle = pilotVehicleOf(player)
	if vehicle == nil then
		counters.Rejected += 1
		release(player, true)
		return
	end
	local now = serverNow()
	local record = records[player]
	if record ~= nil and record.Vehicle ~= vehicle then
		release(player, true)
		record = nil
	end
	if record == nil then
		records[player] = {
			Vehicle = vehicle,
			State = AirLock.newState(),
			SelectedAt = now,
			Target = nil,
			LastSentAt = -math.huge,
			LastPhase = AirLock.Phase.None,
			LockSeconds = Config.AirLock.LockSeconds,
		}
		counters.Selected += 1
	else
		record.SelectedAt = now
	end
end

-- 시험·진단용: 선택 알림과 같은 효과(리모트를 거치지 않고 서버 안에서 호출). 시험이 쓴다.
AirLockService.select = onSelect

local function scan()
	counters.Scans += 1
	local now = serverNow()
	local targets: { Target }? = nil
	for player, record in table.clone(records) do
		local ok, vehicle, weaponId, weaponCfg = validPilot(player, record)
		if
			not ok
			or vehicle == nil
			or weaponId == nil
			or now - record.SelectedAt > Config.AirLock.SelectExpireSeconds
		then
			release(player, true)
			continue
		end
		if targets == nil then
			targets = collectTargets()
		end
		local primary = vehicle.PrimaryPart :: BasePart
		local candidates, byId = candidatesFor(player, vehicle, primary.Position, targets :: { Target })
		local lockCfg = AirLock.configFor(Config.AirLock, if weaponCfg ~= nil then weaponCfg.AirLock else nil)
		record.LockSeconds = lockCfg.LockSeconds
		local state, result = AirLock.step(lockCfg, record.State, {
			Now = now,
			Selected = true,
			Origin = toVec(primary.Position),
			Forward = toVec(lockForward(vehicle, primary, weaponId)),
			Candidates = candidates,
		})
		record.State = state
		local target = if state.TargetId ~= nil then byId[state.TargetId] else nil
		record.Target = if target ~= nil then target.Model else nil
		if result.Phase == AirLock.Phase.Locked and result.Changed then
			counters.Locks += 1
			if record.Target ~= nil then
				AirLockService.Locked:Fire(player, vehicle, record.Target)
			end
		end
		if result.Lost and result.Phase == AirLock.Phase.None then
			counters.Released += 1
			AirLockService.Released:Fire(player, vehicle)
		end
		if
			result.Changed
			or (result.Phase ~= AirLock.Phase.None and now - record.LastSentAt >= Config.AirLock.StateResendSeconds)
		then
			send(player, record, result.Phase, now)
		end
	end
end

-- 그 기체의 조종사가 지금 고정한 표적(Model: 적 항공기 Model 또는 항공형 괴수 캐릭터). 고정되지 않았거나 표적이 이미 사라졌으면 nil. 발사(VehicleWeaponService)가 읽는다.
function AirLockService.lockedTarget(vehicle: Instance?): Model?
	if vehicle == nil then
		return nil
	end
	for _, record in records do
		if
			record.Vehicle == vehicle
			and record.State.Locked
			and record.Target ~= nil
			and record.Target.Parent ~= nil
		then
			return record.Target
		end
	end
	return nil
end

-- 이 표적(항공기 Model 또는 괴수 캐릭터)을 지금 고정한 조종사 수(고정 중은 세지 않는다). 표적이 된 조종사의 "고정 경고"가 읽는다(AircraftWarningService).
function AirLockService.getLockersOf(target: Instance?): number
	if target == nil then
		return 0
	end
	local count = 0
	for _, record in records do
		if record.State.Locked and record.Target == target then
			count += 1
		end
	end
	return count
end

function AirLockService.Init(ctx: Context)
	services = ctx.Services
	assert(
		services.VehicleService ~= nil,
		"AirLockService: VehicleService 가 필요하다(Priority 76 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	table.clear(records)
	accumulator = 0

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.AirLockState)
	-- boolean 하나만 받는다: 표적·위치·시간을 클라이언트가 끼워 보낼 수 없다.
	janitor:Add(Net.onServerEvent(Names.Remote.AirLockSelect, onSelect, function(...: any): boolean
		return select("#", ...) == 1 and type((...)) == "boolean"
	end))

	janitor:Add(
		services.VehicleService.Exited:Connect(function(player: Player, vehicle: Model, role: string, _reason: string)
			local record = records[player]
			if role == ROLE_DRIVER and record ~= nil and record.Vehicle == vehicle then
				release(player, true)
			end
		end)
	)
	janitor:Add(services.VehicleService.Destroyed:Connect(function(vehicle: Model)
		for player, record in table.clone(records) do
			if record.Vehicle == vehicle then
				release(player, true)
			end
		end
	end))
	janitor:Add(services.VehicleService.Despawned:Connect(function(vehicle: Model)
		for player, record in table.clone(records) do
			if record.Vehicle == vehicle then
				release(player, true)
			end
		end
	end))
	janitor:Add(Players.PlayerRemoving:Connect(function(player: Player)
		release(player, false)
	end))
	janitor:Add(RunService.Heartbeat:Connect(function(dt: number)
		if not Config.AirLock.Enabled then
			return
		end
		accumulator += dt
		if accumulator < Config.AirLock.ScanInterval then
			return
		end
		accumulator = 0
		if next(records) ~= nil then
			scan()
		end
	end))
end

return AirLockService
