--!strict
-- [서버 서비스 · Priority 78] VehicleWeaponService: 차량 무기 발사 검증·재장전·포탑 조준(Attribute)·차량별 탄약·상태 스냅샷.
-- 계약: docs/stages/stage-6b.md §3.5, §6, §7, 결정 D-146·D-147·D-149.
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈이 한다: 운전자 게이팅·발사 번호·포탑 가동 범위 자르기·포구·투사체 정의 = Logic/VehicleWeapon,
-- 발사 간격·탄창·재장전 = 4단계 Logic/WeaponRules(그대로 재사용), 방향 검증·퍼짐 = Logic/Ballistics. 투사체 시뮬레이션·폭발·피해는 ProjectileService 가 한다.
--
-- [핵심 불변식]
--   - 클라이언트는 (슬롯, 조준 단위 방향, 시각, 발사 번호)만 보낸다. 원점·난수·탄속·피해·폭발 반경·탄약·사거리는 전부 서버가 정한다(원점 = 차체 CFrame × 포구 오프셋. 회전축 → 포구 선분이 장애물에 막히면 회전축을 원점으로 쓴다).
--   - 운전석 탑승자만 쏜다(Config.Projectile.Vehicle.DriverOnly). 탄약은 차량 한 대에 붙는다(운전자가 바뀌어도 유지, 차량이 사라지면 함께 사라진다).
--   - 포탑 각도 Attribute(TurretYaw/TurretPitch)는 이 서비스만 쓴다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). Vehicle.Fire 는 한 동기 구간이고 yield 가 없다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local VehicleWeaponsData = require(Shared:WaitForChild("EquipmentData")).Weapons
local Projectile = require(Shared:WaitForChild("Logic"):WaitForChild("Projectile"))
local VehicleGeometry = require(Shared:WaitForChild("Util"):WaitForChild("VehicleGeometry"))
local Radar = require(Shared:WaitForChild("Logic"):WaitForChild("Radar"))
local Preparation = require(Shared:WaitForChild("Logic"):WaitForChild("FirePreparation"))
local Logic = Shared:WaitForChild("Logic")
local Ballistics = require(Logic:WaitForChild("Ballistics"))
local BallisticRules = require(Logic:WaitForChild("BallisticRules"))
local VehicleWeapon = require(Logic:WaitForChild("VehicleWeapon"))
local VehicleDynamics = require(Logic:WaitForChild("VehicleDynamics"))
local WeaponRules = require(Logic:WaitForChild("WeaponRules"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))
local Validate = require(Util:WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

export type SlotView = VehicleWeapon.SlotView

export type WeaponSnapshot = {
	Seq: number,
	VehicleId: string,
	LastFireSeq: number,
	Slots: { SlotView },
	ServerTime: number,
}

type VehicleRecord = {
	Id: string, -- 차량 ID(Data/Vehicles 키)
	Weapons: { VehicleWeapon.WeaponSlotInfo }, -- 기록을 만든 시점의 무기 슬롯 목록(정적 무기 또는 10b 거치 무기. 거치는 탑승자 없는 차량에만 설치돼 낡을 일이 없다)
	Slots: { [number]: WeaponRules.Slot },
	LastTurretAt: number?,
	Dirty: boolean, -- 마지막 전송 뒤 슬롯 상태가 바뀌었다
}

type PlayerRecord = {
	LastFireSeq: number,
	LastAimAt: number,
	SnapshotSeq: number,
	LastSentAt: number,
	LastLogAt: { [string]: number },
}

-- 운전석 탑승 맥락(발사·조준·재장전이 공통으로 읽는다)
type Operator = {
	Humanoid: Humanoid,
	Character: Model,
	Vehicle: Model?,
	Role: string?,
	Alive: boolean,
}

local VehicleWeaponService = {}
VehicleWeaponService.Name = "VehicleWeaponService"
VehicleWeaponService.Priority = 78

-- 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   Fired: :Connect(function(player: Player, vehicle: Model, weaponId: string, projectileId: number) end)   발사 확정(투사체 spawn 성공) 뒤
VehicleWeaponService.Fired = Signal.new()

local LOG_TAG = "VehicleWeapon"
local PHASE_ALIVE = "Alive"
local ROLE_DRIVER = "Driver"
local FIRST_SLOT = 1 -- 포탑 조준은 슬롯 1 무기 기준(D-149)

local REJECT_BAD_SEQ = "BadSeq"
local REJECT_NOT_ALIVE = "NotAlive"
local REJECT_BAD_TIME = "BadTime"
local REJECT_BAD_DIRECTION = "BadDirection"
local REJECT_NOT_READY = "NotReady"
type QueuedShot = {
	Vehicle: Model,
	Character: Model?,
	Slot: number,
	Seq: number,
	Mode: string?,
	First: any,
	Second: number?,
	Height: number?,
	Direction: Vector3,
	At: number,
	AlignedAt: number?,
}
local queuedShots: { [Player]: QueuedShot } = {}

local function cancelQueued(player: Player)
	local shot = queuedShots[player]
	if shot and shot.Vehicle.Parent then
		shot.Vehicle:SetAttribute("CoordinateFirePending", nil)
	end
	queuedShots[player] = nil
end

local vehicles: { [Model]: VehicleRecord } = {}
local players: { [Player]: PlayerRecord } = {}
local counters = {
	Shots = 0,
	Rejected = {} :: { [string]: number },
	Reloads = 0,
	AimUpdates = 0,
	States = 0,
}
local rng = Random.new()
local janitor = Janitor.new()
local tickElapsed = 0

-- Init 에서 채운다. 나머지 서비스는 없을 수 있다(시험 세계).
local services: { [string]: any } = {}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function toVec(v: Vector3): Ballistics.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function fromVec(v: Ballistics.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

local function weaponCfg(weaponId: string): any
	return (Config.VehicleWeapons :: any)[weaponId]
end

-- D-397 탄도 규칙: 이 무기가 발사에 쓰는 중력. 클라이언트(VehicleWeaponController.shotGravityOf)가 같은 함수(Logic/BallisticRules.gravityFor)·같은 규칙표(Config.Ballistics)로 조준 고각과 포신 탄도를 정한다.
-- 직선 군(총탄·기관포·전차포·보병 로켓)은 설정 값과 상관없이 0, 포물선 군(미사일·자주포·함포)과 규칙에 없는 군은 Config.VehicleWeapons[무기].Projectile.Gravity. 클라이언트가 보낸 값은 쓰지 않는다.
local function gravityOf(weaponId: string, wcfg: any): number
	local info = (VehicleWeaponsData.Info :: any)[weaponId]
	return BallisticRules.gravityFor(Config.Ballistics, info, wcfg.Projectile.Gravity)
end

-- 전체 차량 중 가장 많은 무기 슬롯 수(리모트 인자 검증 상한). 최소 1.
local function maxSlotCount(): number
	local most = 1
	for _, info in VehiclesData.Info do
		local weapons = (info :: any).Weapons
		if weapons ~= nil then
			most = math.max(most, #weapons)
		end
	end
	return most
end

local function playerRecord(player: Player): PlayerRecord
	local record = players[player]
	if record == nil then
		record = { LastFireSeq = 0, LastAimAt = -math.huge, SnapshotSeq = 0, LastSentAt = -math.huge, LastLogAt = {} }
		players[player] = record
	end
	return record
end

function VehicleWeaponService.getCounters(): {
	Shots: number,
	Rejected: { [string]: number },
	Reloads: number,
	AimUpdates: number,
	States: number,
}
	return {
		Shots = counters.Shots,
		Rejected = table.clone(counters.Rejected),
		Reloads = counters.Reloads,
		AimUpdates = counters.AimUpdates,
		States = counters.States,
	}
end

-- 거절은 응답 없이 카운터만 올리고, 경고 로그는 (플레이어, 사유)별로 SuspicionLogInterval 마다 한 줄.
local function reject(player: Player, reason: string, now: number)
	if Config.FirePreparation.Text[reason] then
		player:SetAttribute("VehicleFireNotice", reason)
		player:SetAttribute("VehicleFireNoticeUntil", now + Config.FirePreparation.NoticeSeconds)
	end
	counters.Rejected[reason] = (counters.Rejected[reason] or 0) + 1
	local record = players[player]
	if record == nil then
		return
	end
	local last = record.LastLogAt[reason]
	if last == nil or now - last >= Config.Projectile.Vehicle.SuspicionLogInterval then
		record.LastLogAt[reason] = now
		Log.warn(LOG_TAG, "%s: 차량 무기 요청 거절(%s)", player.Name, reason)
	end
end

----------------------------------------------------------------------
-- 차량 기록(탄약은 차량에 붙는다)
----------------------------------------------------------------------

local function hasTurret(weapons: { VehicleWeapon.WeaponSlotInfo }): boolean
	for _, entry in weapons do
		local info = (VehicleWeaponsData.Info :: any)[entry.WeaponId]
		if info ~= nil and info.Turret == true then
			return true
		end
	end
	return false
end

-- 그 차량의 기록. 없으면 만든다(처음 운전자가 앉을 때 — 슬롯은 가득 찬 탄창 + 예비 탄 + 장착 대기). 무기 없는 차량·모르는 차량은 nil.
local function ensureVehicle(vehicle: Instance?): VehicleRecord?
	local vehicleService = services.VehicleService
	if vehicle == nil or vehicleService == nil then
		return nil
	end
	local existing = vehicles[vehicle :: Model]
	if existing ~= nil then
		return existing
	end
	local info = vehicleService.getVehicleInfo(vehicle)
	if info == nil then
		return nil
	end
	-- 10b: 무기 없는 차량은 Attr MountedWeapon(차량 위 무기 거치)이 슬롯 1 이 된다
	local weapons =
		VehicleWeapon.weaponsOfMounted(VehiclesData, info.Id, (vehicle :: Model):GetAttribute(Names.Attr.MountedWeapon))
	if #weapons == 0 then
		return nil
	end
	local now = serverNow()
	local slots: { [number]: WeaponRules.Slot } = {}
	for _, entry in weapons do
		local cfg = weaponCfg(entry.WeaponId)
		slots[entry.Slot] = WeaponRules.onEquip(cfg, WeaponRules.newSlot(cfg, entry.WeaponId, now), now)
	end
	local record: VehicleRecord = { Id = info.Id, Weapons = weapons, Slots = slots, LastTurretAt = now, Dirty = false }
	vehicles[vehicle :: Model] = record
	-- 포탑이 있는 차량은 각도 Attribute 를 0/0 으로 시작한다(이미 값이 있으면 건드리지 않는다)
	if hasTurret(weapons) then
		local model = vehicle :: Model
		if model:GetAttribute(Names.Attr.TurretYaw) == nil then
			model:SetAttribute(Names.Attr.TurretYaw, 0)
		end
		if model:GetAttribute(Names.Attr.TurretPitch) == nil then
			model:SetAttribute(Names.Attr.TurretPitch, 0)
		end
	end
	return record
end

-- 슬롯 상태(재장전 완료 같은 시간 경과 반영). 저장은 하지 않는다.
local function settled(record: VehicleRecord, slotIndex: number, now: number): WeaponRules.Slot?
	local slot = record.Slots[slotIndex]
	if slot == nil then
		return nil
	end
	return WeaponRules.update(weaponCfg(slot.WeaponId), slot, now)
end

local function slotViews(record: VehicleRecord, now: number): { SlotView }
	local views: { SlotView } = {}
	for _, entry in record.Weapons do
		local slot = settled(record, entry.Slot, now)
		if slot ~= nil then
			table.insert(views, VehicleWeapon.slotView(slot))
		end
	end
	return views
end

function VehicleWeaponService.getWeaponState(vehicle: Instance?): { SlotView }?
	local record = ensureVehicle(vehicle)
	if record == nil then
		return nil
	end
	return slotViews(record, serverNow())
end

----------------------------------------------------------------------
-- 운전석 맥락
----------------------------------------------------------------------

local function humanoidOf(character: Model?): Humanoid?
	if character == nil then
		return nil
	end
	return character:FindFirstChildOfClass("Humanoid")
end

-- 그 플레이어가 앉은 좌석·차량·역할. 캐릭터·Humanoid 가 없으면 nil.
local function operatorOf(player: Player): Operator?
	local character = player.Character
	local humanoid = humanoidOf(character)
	if character == nil or humanoid == nil then
		return nil
	end
	local operator: Operator = { Humanoid = humanoid, Character = character, Vehicle = nil, Role = nil, Alive = false }
	local vehicleService = services.VehicleService
	local seat = humanoid.SeatPart
	if seat == nil or vehicleService == nil then
		return operator
	end
	local vehicle: Model? = vehicleService.getVehicleOf(seat)
	if vehicle == nil then
		return operator
	end
	for _, entry in vehicleService.getSeats(vehicle) do
		if entry.Part == seat then
			operator.Role = entry.Role
		end
	end
	if operator.Role == nil then
		return operator
	end
	operator.Vehicle = vehicle
	local info = vehicleService.getVehicleInfo(vehicle)
	operator.Alive = info ~= nil and info.Alive == true
	return operator
end

-- VehicleWeapon.checkOperator 를 현재 사실로 부른다. 반환 (코드, 무기 ID?)
local function checkOperator(operator: Operator, slot: number): (string, string?)
	local weaponId: string? = nil
	local vehicle = operator.Vehicle
	if vehicle ~= nil and services.VehicleService ~= nil then
		local info = services.VehicleService.getVehicleInfo(vehicle)
		if info ~= nil then
			weaponId = VehicleWeapon.weaponAtMounted(
				VehiclesData,
				info.Id,
				vehicle:GetAttribute(Names.Attr.MountedWeapon),
				slot
			)
		end
	end
	local code = VehicleWeapon.checkOperator({
		SeatRole = operator.Role,
		VehicleAlive = operator.Alive,
		WeaponId = weaponId,
		DriverOnly = Config.Projectile.Vehicle.DriverOnly,
	})
	return code, weaponId
end

-- 그 차량의 현재 운전자(없으면 nil)
local function driverOf(vehicle: Model): Player?
	local vehicleService = services.VehicleService
	if vehicleService == nil then
		return nil
	end
	for _, occupant in vehicleService.getOccupants(vehicle) do
		if occupant.Role == ROLE_DRIVER then
			return occupant.Player
		end
	end
	return nil
end

----------------------------------------------------------------------
-- 스냅샷
----------------------------------------------------------------------

local function buildSnapshot(player: Player, record: VehicleRecord, now: number): WeaponSnapshot
	local playerRec = playerRecord(player)
	playerRec.SnapshotSeq += 1
	return {
		Seq = playerRec.SnapshotSeq,
		VehicleId = record.Id,
		LastFireSeq = playerRec.LastFireSeq,
		Slots = slotViews(record, now),
		ServerTime = now,
	}
end

-- 그 플레이어가 운전 중인 차량의 스냅샷. 운전 중이 아니거나 무기 없는 차량이면 nil.
function VehicleWeaponService.getSnapshot(player: Player): WeaponSnapshot?
	local operator = operatorOf(player)
	if operator == nil or operator.Role ~= ROLE_DRIVER or operator.Vehicle == nil then
		return nil
	end
	local record = ensureVehicle(operator.Vehicle)
	if record == nil then
		return nil
	end
	return buildSnapshot(player, record, serverNow())
end

-- 현재 운전자에게만 보낸다
local function sendState(player: Player, record: VehicleRecord, now: number)
	local snapshot = buildSnapshot(player, record, now)
	playerRecord(player).LastSentAt = now
	counters.States += 1
	Net.fireClient(Names.Remote.VehicleWeaponState, player, snapshot)
end

----------------------------------------------------------------------
-- 포탑 Attribute
----------------------------------------------------------------------

local function writeTurret(vehicle: Model, yaw: number, pitch: number): boolean
	local epsilon = Config.Projectile.Vehicle.TurretAttrEpsilon
	local currentYaw = vehicle:GetAttribute(Names.Attr.TurretYaw)
	local currentPitch = vehicle:GetAttribute(Names.Attr.TurretPitch)
	local oldYaw = if type(currentYaw) == "number" then currentYaw else 0
	local oldPitch = if type(currentPitch) == "number" then currentPitch else 0
	local changed = false
	if VehicleWeapon.angleChanged(yaw, oldYaw, epsilon) then
		vehicle:SetAttribute(Names.Attr.TurretYaw, yaw)
		changed = true
	end
	if math.abs(pitch - oldPitch) > epsilon then
		vehicle:SetAttribute(Names.Attr.TurretPitch, pitch)
		changed = true
	end
	return changed
end

local function turnTurret(
	vehicle: Model,
	record: VehicleRecord,
	mount: VehicleWeapon.Mount,
	goal: VehicleWeapon.Aim,
	now: number
): (VehicleWeapon.Aim, boolean)
	local rate = VehicleDynamics.turretRate(Config.VehicleDynamics, record.Id)
	local aim = goal
	if rate then
		local elapsed = math.clamp(now - (record.LastTurretAt or now), 0, Config.VehicleDynamics.MaxTurretStep)
		record.LastTurretAt = now
		local oldYaw = vehicle:GetAttribute(Names.Attr.TurretYaw)
		local oldPitch = vehicle:GetAttribute(Names.Attr.TurretPitch)
		aim = VehicleWeapon.approachAim(
			mount,
			if type(oldYaw) == "number" then oldYaw else 0,
			if type(oldPitch) == "number" then oldPitch else 0,
			goal,
			rate * elapsed
		)
	end
	return aim, writeTurret(vehicle, aim.Yaw, aim.Pitch)
end

local function isTurretWeapon(weaponId: string): boolean
	local info = (VehicleWeaponsData.Info :: any)[weaponId]
	return info ~= nil and info.Turret == true
end

----------------------------------------------------------------------
-- 포구 원점 검사
----------------------------------------------------------------------

-- 차체 로컬의 포탑 회전축 위치(Mount.PivotOffset)
local function pivotLocal(mount: any): Vector3
	local pivot = mount.PivotOffset
	return Vector3.new(pivot[1], pivot[2], pivot[3])
end

-- 포구 점이 벽·지형 너머(또는 안)에 놓이지 않게 회전축 → 포구 선분을 한 번 쏴 본다(차량·탑승자 제외, 발사당 Raycast +1).
-- 막히면 회전축을 원점으로 쓴다: 거기서 쏜 탄은 바로 그 장애물에 맞아 그 자리에서 폭발한다(4단계 CombatService.muzzleOriginChecked 와 같은 규칙).
-- 포구가 회전축과 같은 점이면 쏘지 않는다.
local function muzzleOriginChecked(pivot: Vector3, muzzle: Vector3, ignore: { Instance }): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = Config.Projectile.Collision.IgnoreWater
	params.FilterDescendantsInstances = ignore
	return VehicleGeometry.clearMuzzle(pivot, muzzle, params)
end

----------------------------------------------------------------------
-- Vehicle.Fire (한 동기 구간, 순서가 계약 — D-146)
----------------------------------------------------------------------

-- 맵 계획의 (x, z) 지면 월드 높이(높이 지형, D-377: 평야 0~13·구릉 40~96·산지 150~270·봉우리 최대 약 375, GroundY 기준). 맵 서비스가 없으면 평지 GroundY.
local function plannedGroundY(x: number, z: number): number
	local map = services.MapService
	if map ~= nil then
		return map.getGroundYAt(x, z)
	end
	return Config.Map.GroundY
end

-- 좌표 조준의 목표 지면: 지형 위에서 아래로 레이를 쏜다. 시작 높이 = 그 자리 계획 지면 + CoordinateProbeHeight 라서 봉우리 위에서도 항상 지형 밖(위)에서 시작한다(평지 GroundY 기준이면 산 속에서 시작할 수 있다).
-- 레이가 빗나가면(지형이 없거나 맵 밖) 계획 지면 높이를 쓴다.
local function coordinateGround(x: number, z: number): Vector3
	local cfg = Config.Radar
	local planned = plannedGroundY(x, z)
	local origin = Vector3.new(x, planned + cfg.CoordinateProbeHeight, z)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }
	local hit = workspace:Raycast(origin, Vector3.new(0, -cfg.CoordinateProbeDepth, 0), params)
	return if hit then hit.Position else Vector3.new(x, planned, z)
end

local function targetOf(mode: string, first: number?, second: number?, height: number?): (Vector3?, Model?)
	if mode == "Radar" then
		local radar = services.RadarService
		local model = if radar and first then radar.getLockedTarget(first) else nil
		local root = if model then model:FindFirstChild("HumanoidRootPart") else nil
		return if root then root.Position else nil, model
	end
	local x, z = Radar.cellCenter(Config.Map.Size, Config.Radar.GridScale, first, second)
	if x == nil or z == nil then
		return nil, nil
	end
	return if height ~= nil then Vector3.new(x, height, z) else coordinateGround(x, z), nil
end

local function coordinateAim(
	vehicle: Model,
	weaponId: string,
	cfg: any,
	target: Vector3,
	direct: boolean?
): (VehicleWeapon.Aim?, number?)
	local root = vehicle.PrimaryPart
	if not root then
		return nil
	end
	local origin = root.CFrame:PointToWorldSpace(VehicleGeometry.point(vehicle, pivotLocal(cfg.Mount)))
	local result: any = nil
	local gravity = Projectile.artilleryGravity(
		gravityOf(weaponId, cfg),
		toVec(root.Position),
		toVec(target),
		cfg.Targeting.StraightRange
	)
	for _ = 1, 3 do
		local direction, reachable =
			Projectile.launchDirection(cfg.Projectile.Speed, gravity, toVec(origin), toVec(target), not direct)
		result = if reachable and direction
			then VehicleWeapon.clamp(true, cfg.Mount, toVec(root.CFrame:VectorToObjectSpace(fromVec(direction))))
			else nil
		if not result or result.Clamped then
			return nil
		end
		local _, muzzle = VehicleGeometry.muzzle(
			vehicle,
			pivotLocal(cfg.Mount),
			fromVec(VehicleWeapon.muzzleLocal(cfg.Mount, result.Dir)),
			result.Yaw,
			result.Pitch
		)
		origin = root.CFrame:PointToWorldSpace(muzzle)
	end
	return result, gravity
end

local function onFire(
	player: Player,
	slot: number,
	direction: Vector3,
	clientTime: number,
	seq: number,
	mode: string?,
	first: any,
	second: number?,
	height: number?,
	fromQueue: boolean?,
	viewOrigin: Vector3?
)
	-- ① 접속 중·record
	if player.Parent ~= Players then
		return
	end
	local playerRec = playerRecord(player)
	local now = serverNow()

	-- ② 발사 번호 단조(통과하면 기록한다)
	if
		not fromQueue
		and not VehicleWeapon.acceptSeq(playerRec.LastFireSeq, seq, Config.Projectile.Vehicle.MaxFireSeqGap)
	then
		reject(player, REJECT_BAD_SEQ, now)
		return
	end
	if not fromQueue then
		playerRec.LastFireSeq = seq
		cancelQueued(player)
	end

	-- ③ 생존·진영·스폰 게이트
	local operator = operatorOf(player)
	if
		(player.Character and player.Character:GetAttribute(Names.Attr.KaijuDisguised))
		or (
			operator
			and operator.Vehicle
			and (
				operator.Vehicle:GetAttribute(Names.Attr.KaijuEmpUntil)
				or operator.Vehicle:GetAttribute(Names.Attr.KaijuMimicVehicle)
			)
		)
	then
		return
	end
	local spawnService = services.SpawnService
	local factionService = services.FactionService
	if
		operator == nil
		or operator.Humanoid.Health <= 0
		or (factionService ~= nil and factionService.getFaction(player) == nil)
		or (spawnService ~= nil and (spawnService.getPhase(player) ~= PHASE_ALIVE or spawnService.isSpawnHeld()))
	then
		reject(player, REJECT_NOT_ALIVE, now)
		return
	end

	-- ④ 좌석·차량 생존·무기 슬롯
	local operatorCode, weaponId = checkOperator(operator, slot)
	if operatorCode ~= VehicleWeapon.Code.Ok or weaponId == nil then
		reject(player, operatorCode, now)
		return
	end
	local vehicle = operator.Vehicle :: Model
	local vehicleRecord = ensureVehicle(vehicle)
	local primary = vehicle.PrimaryPart
	local projectileService = services.ProjectileService
	if vehicleRecord == nil or primary == nil or projectileService == nil then
		reject(player, REJECT_NOT_READY, now)
		return
	end

	-- ⑤ 시각·방향
	if math.abs(clientTime - now) > Config.Combat.MaxClientTimeSkew then
		reject(player, REJECT_BAD_TIME, now)
		return
	end
	local directionOk, unit = Ballistics.validDirection(toVec(direction), Config.Combat.DirectionLengthTolerance)
	if not directionOk or unit == nil then
		reject(player, REJECT_BAD_DIRECTION, now)
		return
	end

	-- ⑥ WeaponRules.tryFire(간격·탄창·재장전). 실패해도 시간 경과(재장전 완료)는 반영한다.
	local wcfg = weaponCfg(weaponId)
	local targeting = wcfg.Targeting
	local prep = services.VehiclePreparationService
	local launchProfile = if prep then prep.profile(vehicle) else nil
	if prep and not prep.canFire(vehicle) then
		vehicleRecord.Dirty = true
		reject(player, "LauncherNotReady", now)
		return
	end
	local target: Vector3? = nil
	local homingTarget: Model? = nil
	if mode ~= nil and mode ~= "Direct" then
		vehicleRecord.Dirty = true
		if
			targeting == nil
			or (mode == "Radar" and targeting.TurnRate == nil)
			or factionService == nil
			or factionService.getFaction(player) ~= Names.Faction.Military
		then
			reject(player, "UnsupportedMode", now)
			return
		end
		if mode == "Pointer" then
			if not targeting.HighArc and launchProfile == nil then
				reject(player, "UnsupportedMode", now)
				return
			end
			target = first
		else
			target, homingTarget = targetOf(mode, first, second, height)
		end
		if target == nil or (target - primary.Position).Magnitude > targeting.Range then
			reject(player, "InvalidTarget", now)
			return
		end
	end
	-- D-400: 공중 표적 유도탄(Config.VehicleWeapons[무기].AirLock)은 서버가 고정한 표적(AirLockService.lockedTarget)을 쫓는다. 고정하지 못했으면 직접 발사(앞으로, 중력 처짐만).
	-- 표적은 클라이언트가 보내지 않는다(Vehicle.Fire 인자는 방향뿐) — 서버 고정 상태만 읽는다.
	local airLockCfg = wcfg.AirLock
	local airLockService = services.AirLockService
	local airLocked = false
	if airLockCfg ~= nil and homingTarget == nil and target == nil and airLockService ~= nil then
		homingTarget = airLockService.lockedTarget(vehicle)
		airLocked = homingTarget ~= nil
	end
	if launchProfile and not target and targeting then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { vehicle, operator.Character }
		local offset = fromVec(unit) * wcfg.Projectile.MaxRange
		local hit = workspace:Raycast(primary.Position, offset, params)
		target = if hit then hit.Position else primary.Position + offset
	end
	if target and mode == "Coordinate" and not fromQueue then
		local prepConfig = Config.FirePreparation
		local angled = launchProfile and launchProfile.Mode == "Angled"
		local info = (VehiclesData.Info :: any)[vehicleRecord.Id]
		local needsAim = angled or targeting.HighArc or (info and info.Class == "Air")
		local origin = viewOrigin or primary.Position
		if
			needsAim
			and (
				(origin - primary.Position).Magnitude > prepConfig.MaxAimCameraOffset
				or not Preparation.inView(unit, toVec(target - origin), prepConfig.FacingTolerance)
			)
		then
			reject(player, "CenterTarget", now)
			return
		end
		if angled then
			local offset = primary.CFrame:VectorToObjectSpace(target - primary.Position)
			if not Preparation.facing(offset.X, offset.Z, prepConfig.FacingTolerance) then
				reject(player, "FaceTarget", now)
				return
			end
		end
	end
	local before = vehicleRecord.Slots[slot]
	local settledBefore = WeaponRules.update(wcfg, before, now)
	local code, after = WeaponRules.tryFire(wcfg, before, now, Config.Combat.FireIntervalTolerance)
	if code ~= WeaponRules.Code.Ok then
		vehicleRecord.Slots[slot] = after
		vehicleRecord.Dirty = true -- 거절돼도 클라이언트가 예측을 정정할 수 있게 스냅샷을 보낸다
		reject(player, code, now)
		return
	end

	-- ⑦ 방향을 차체 로컬로 바꿔 포탑 가동 범위 안으로 자른다
	local bodyFrame = primary.CFrame
	local release = (VehicleWeaponsData.Info :: any)[weaponId].Release
	local localDirection = if release == "Drop"
		then VehicleWeapon.dirOf(0, wcfg.Mount.ConeAxisPitch)
		elseif target ~= nil and (target - primary.Position).Magnitude > 0 then toVec(
			bodyFrame:VectorToObjectSpace((target - primary.Position).Unit)
		)
		else toVec(bodyFrame:VectorToObjectSpace(fromVec(unit)))
	local turret = isTurretWeapon(weaponId)
	local aim = VehicleWeapon.clamp(turret, wcfg.Mount, localDirection)
	local shotGravity = gravityOf(weaponId, wcfg)
	if target and targeting and targeting.HighArc then
		local targetAim, gravity = coordinateAim(vehicle, weaponId, wcfg, target, mode == "Pointer")
		aim = targetAim
		shotGravity = gravity or shotGravity
	end
	if aim == nil then
		vehicleRecord.Slots[slot] = settledBefore
		reject(player, if target ~= nil then "OutOfRange" else REJECT_BAD_DIRECTION, now)
		return
	end

	local waitForAlignment = wcfg.WaitForAlignment
		and VehicleDynamics.turretRate(Config.VehicleDynamics, vehicleRecord.Id) ~= nil
	local coordinateArtillery = mode == "Coordinate" and targeting and targeting.HighArc
	if not fromQueue and turret and (waitForAlignment or coordinateArtillery) then
		local currentYaw = vehicle:GetAttribute(Names.Attr.TurretYaw) or 0
		local currentPitch = vehicle:GetAttribute(Names.Attr.TurretPitch) or 0
		local tolerance = Config.FirePreparation.AimTolerance
		if
			coordinateArtillery
			or VehicleWeapon.angleChanged(aim.Yaw, currentYaw, tolerance)
			or math.abs(aim.Pitch - currentPitch) > tolerance
		then
			queuedShots[player] = {
				Vehicle = vehicle,
				Character = player.Character,
				Slot = slot,
				Seq = seq,
				Mode = mode,
				First = first,
				Second = second,
				Height = height,
				Direction = direction,
				At = now,
			}
			vehicle:SetAttribute("CoordinateFirePending", true)
			vehicleRecord.Dirty = true
			return
		end
	end

	if launchProfile then
		local angles = Config.FirePreparation
		local pitch = if launchProfile.Mode == "Vertical" then angles.VerticalPitch else angles.AngledPitch
		aim = { Dir = VehicleWeapon.dirOf(0, pitch), Yaw = 0, Pitch = pitch, Clamped = false }
	elseif turret then
		aim = turnTurret(vehicle, vehicleRecord, wcfg.Mount, aim, now)
	end

	-- ⑧ 서버 원점(클라이언트 원점은 받지도 쓰지도 않는다)·퍼짐
	-- 투사체가 맞지 않을 대상: 차량 Model 과 모든 탑승자 캐릭터(원점 검사와 ProjectileService 가 같은 목록을 쓴다)
	local ignore: { Instance } = { vehicle }
	for _, occupant in services.VehicleService.getOccupants(vehicle) do
		local character = occupant.Player.Character
		if character ~= nil then
			table.insert(ignore, character)
		end
	end
	local pivot, muzzle = VehicleGeometry.muzzle(
		vehicle,
		pivotLocal(wcfg.Mount),
		fromVec(VehicleWeapon.muzzleLocal(wcfg.Mount, aim.Dir)),
		aim.Yaw,
		aim.Pitch
	)
	-- 회전축 → 포구가 장애물에 가려지면 그 장애물 앞에서 충돌시킨다.
	local origin = muzzleOriginChecked(bodyFrame:PointToWorldSpace(pivot), bodyFrame:PointToWorldSpace(muzzle), ignore)
	local worldDir = toVec(bodyFrame:VectorToWorldSpace(fromVec(aim.Dir)))
	local spread = Ballistics.currentSpread(wcfg, WeaponRules.currentBloom(wcfg, settledBefore, now), false)
	local shotDir = Ballistics.sampleCone(worldDir, spread, rng:NextNumber(), rng:NextNumber())
	local targetedLifetime: number? = nil
	local launchSpeed = wcfg.Projectile.Speed
	local guidedPosition = if target and targeting and targeting.TurnRate and not homingTarget then target else nil
	-- D-398: 유도·좌표 발사의 경로 = 발사 프로필(순항·탄도)이 있으면 그것, 없으면 무기의 Targeting.LaunchPath("Lofted" = 거리 비례 높이의 눈에 보이는 호). 경로가 있으면 위치는 경로식이 정하므로 중력을 주지 않는다.
	local guided = homingTarget ~= nil or guidedPosition ~= nil
	-- D-401: 공중 표적 유도탄(AirLock)은 발사 프로필이 있어도(지상 발사차 Patriot 경사·S-400 수직) 순항·탄도 경로를 쓰지 않는다 — 발사관 방향으로 나간 뒤 AirLock.TurnRate 로 표적 쪽으로 방향을 튼다.
	local launchPath: string? = if airLockCfg ~= nil
		then nil
		elseif launchProfile then launchProfile.Path
		elseif guided and targeting ~= nil then targeting.LaunchPath
		else nil
	local lofted = guided and launchPath == "Lofted"
	if target ~= nil then
		-- D-397: 유도 미사일도 포물선 규칙이라 중력을 준다(낮은 호로 발사 → ProjectileService 가 중력으로 처지게 하고 steer 가 표적으로 되돌린다). 호가 닿지 못하는 거리면 표적으로 곧장 겨눈다.
		local gravity = shotGravity
		local targeted, reachable
		if lofted then
			-- 눈에 보이는 호: 처음 방향 = 호의 출발 접선(Projectile.arcStartDirection). 이후 위치는 ProjectileService 가 Projectile.arcPosition 으로 정한다.
			local peak = Projectile.arcPeak((target - origin).Magnitude, Config.FirePreparation.LaunchPaths.Lofted)
			targeted, reachable = Projectile.arcStartDirection(toVec(origin), toVec(target), peak), true
		else
			targeted, reachable = Projectile.launchDirection(
				launchSpeed,
				gravity,
				toVec(origin),
				toVec(target),
				targeting.HighArc and mode ~= "Pointer"
			)
			if (homingTarget or guidedPosition) and not reachable then
				targeted = Projectile.launchDirection(launchSpeed, 0, toVec(origin), toVec(target), false)
			end
		end
		if targeted == nil then
			vehicleRecord.Slots[slot] = settledBefore
			vehicleRecord.Dirty = true
			reject(player, "OutOfRange", now)
			return
		end
		shotDir = targeted
		if homingTarget or guidedPosition then
			targetedLifetime = targeting.Lifetime
		else
			local flight = Projectile.timeToTarget(launchSpeed, gravity, toVec(origin), toVec(target), targeted)
			if flight == nil or flight <= 0 or flight > targeting.Lifetime then
				vehicleRecord.Slots[slot] = settledBefore
				vehicleRecord.Dirty = true
				reject(player, "OutOfRange", now)
				return
			end
			targetedLifetime = flight
		end
	end
	if airLocked then
		targetedLifetime = airLockCfg.Lifetime
	end
	if launchProfile and not lofted then
		shotDir = worldDir
	end

	-- ⑨ 투사체 spawn(실패하면 ⑥ 의 소비를 되돌리고 그 코드로 거절)
	local inheritedVelocity = if release == "Drop" then toVec(primary.AssemblyLinearVelocity) else nil
	local spec = VehicleWeapon.projectileSpec(wcfg, toVec(origin), shotDir, inheritedVelocity)
	if spec == nil then
		vehicleRecord.Slots[slot] = settledBefore
		reject(player, REJECT_BAD_DIRECTION, now)
		return
	end
	local pelletVelocities: { Vector3 }? = nil
	if weaponId == Config.Mod.WeaponMount.Allowed.Wpn_Shotgun_T1 then
		local pellets = { fromVec(spec.Velocity) }
		for index = 2, Config.Weapons.Wpn_Shotgun_T1.Pellets do
			local pelletDir = Ballistics.sampleCone(worldDir, spread, rng:NextNumber(), rng:NextNumber())
			pellets[index] = fromVec(pelletDir) * pellets[1].Magnitude
		end
		pelletVelocities = pellets
	end
	local projectileId, spawnCode = projectileService.spawn({
		Attacker = player,
		WeaponId = weaponId,
		Kind = wcfg.Kind,
		Origin = origin,
		Velocity = fromVec(spec.Velocity),
		-- 경로가 있는 유도탄(Cruise 순항·Ballistic 탄도 프로필, Lofted 눈에 보이는 호)은 자체 경로식이 위치를 정한다: 중력을 또 주지 않는다(D-397 예외·D-398).
		Gravity = if guided and launchPath ~= nil then 0 else shotGravity,
		Lifetime = targetedLifetime or spec.Lifetime,
		MaxRange = if target then targeting.PathRange elseif airLocked then airLockCfg.PathRange else spec.MaxRange,
		ServerVisual = waitForAlignment or target ~= nil or launchProfile ~= nil or release == "Drop" or airLocked,
		HomingTarget = homingTarget,
		HomingPosition = guidedPosition,
		HomingTurnRate = if airLocked
			then airLockCfg.TurnRate
			elseif homingTarget or guidedPosition then targeting.TurnRate
			else nil,
		LaunchPath = if guided then launchPath else nil,
		VerticalLaunch = if launchProfile ~= nil and airLockCfg == nil then launchProfile.Mode == "Vertical" else nil,
		Explosion = spec.Explosion,
		IgnoreInstances = ignore,
		FireSeq = seq,
		PelletVelocities = pelletVelocities,
	})
	if projectileId == nil then
		vehicleRecord.Slots[slot] = settledBefore
		vehicleRecord.Dirty = true
		reject(player, spawnCode, now)
		return
	end

	-- ⑩ 확정: 탄약·자동 재장전·더러움 표시
	local confirmed = after
	if Config.Debug.Projectile.ForceUnlimitedAmmo then
		confirmed = table.clone(after)
		confirmed.Mag = settledBefore.Mag
	end
	if Config.Projectile.Vehicle.AutoReloadWhenEmpty and WeaponRules.needsAutoReload(confirmed) then
		local _, reloading = WeaponRules.startReload(wcfg, confirmed, now)
		confirmed = reloading
	end
	vehicleRecord.Slots[slot] = confirmed
	vehicleRecord.Dirty = true
	counters.Shots += 1

	VehicleWeaponService.Fired:Fire(player, vehicle, weaponId, projectileId)
end

----------------------------------------------------------------------
-- Vehicle.Aim / Vehicle.Reload
----------------------------------------------------------------------

local function onAim(player: Player, direction: Vector3)
	if queuedShots[player] then
		return
	end
	if player.Parent ~= Players then
		return
	end
	local operator = operatorOf(player)
	if operator == nil or operator.Role ~= ROLE_DRIVER then
		return
	end
	local code, weaponId = checkOperator(operator, FIRST_SLOT)
	if code ~= VehicleWeapon.Code.Ok or weaponId == nil or not isTurretWeapon(weaponId) then
		return
	end
	local playerRec = playerRecord(player)
	local now = serverNow()
	if now - playerRec.LastAimAt < Config.Projectile.Vehicle.AimSendIntervalMin then
		return -- 너무 잦은 조준 방향은 버린다
	end
	local directionOk, unit = Ballistics.validDirection(toVec(direction), Config.Combat.DirectionLengthTolerance)
	local primary = if operator.Vehicle ~= nil then operator.Vehicle.PrimaryPart else nil
	if not directionOk or unit == nil or primary == nil then
		return
	end
	playerRec.LastAimAt = now
	local vehicle = operator.Vehicle :: Model
	local wcfg = weaponCfg(weaponId)
	local aim = VehicleWeapon.clampAim(wcfg.Mount, toVec(primary.CFrame:VectorToObjectSpace(fromVec(unit))))
	local record = ensureVehicle(vehicle)
	if aim == nil or record == nil then
		return
	end
	local _, changed = turnTurret(vehicle, record, wcfg.Mount, aim, now)
	if changed then
		counters.AimUpdates += 1
	end
end

local function onReload(player: Player, slot: number)
	if player.Parent ~= Players then
		return
	end
	local operator = operatorOf(player)
	if operator == nil or operator.Humanoid.Health <= 0 then
		return
	end
	local code, weaponId = checkOperator(operator, slot)
	if code ~= VehicleWeapon.Code.Ok or weaponId == nil then
		return
	end
	local vehicleRecord = ensureVehicle(operator.Vehicle)
	local current = if vehicleRecord ~= nil then vehicleRecord.Slots[slot] else nil
	if vehicleRecord == nil or current == nil then
		return
	end
	local now = serverNow()
	local startCode, after = WeaponRules.startReload(weaponCfg(weaponId), current, now)
	vehicleRecord.Slots[slot] = after
	if startCode == WeaponRules.Code.Ok then
		counters.Reloads += 1
		vehicleRecord.Dirty = true
	end
	-- Full / NoReserve / Reloading 은 조용히 무시한다
end

----------------------------------------------------------------------
-- 수명주기·Heartbeat
----------------------------------------------------------------------

local function onEntered(player: Player, vehicle: Model, role: string)
	if role ~= ROLE_DRIVER then
		return
	end
	local record = ensureVehicle(vehicle)
	if record ~= nil then
		sendState(player, record, serverNow())
		record.Dirty = false
	end
end

-- 재장전 완료 반영·자동 재장전·더러워진 차량의 운전자에게 스냅샷(최소 간격)
local function onHeartbeat(deltaTime: number)
	tickElapsed += deltaTime
	if tickElapsed < Config.Projectile.Vehicle.TickInterval then
		return
	end
	tickElapsed = 0
	local now = serverNow()
	for player, shot in queuedShots do
		local operator = operatorOf(player)
		local vehicle = shot.Vehicle
		local record = vehicles[vehicle]
		if
			player.Parent ~= Players
			or player.Character ~= shot.Character
			or not operator
			or operator.Vehicle ~= vehicle
			or operator.Role ~= "Driver"
			or not operator.Alive
			or operator.Humanoid.Health <= 0
			or not record
			or now - shot.At > Config.FirePreparation.QueueTimeout
			or vehicle:GetAttribute(Names.Attr.KaijuEmpUntil)
		then
			cancelQueued(player)
			continue
		end
		local weapon = VehicleWeapon.weaponAtMounted(
			VehiclesData,
			record.Id,
			vehicle:GetAttribute(Names.Attr.MountedWeapon),
			shot.Slot
		)
		local cfg = if weapon then weaponCfg(weapon) else nil
		local root = vehicle.PrimaryPart
		local target = if shot.Mode == "Coordinate"
			then targetOf("Coordinate", shot.First, shot.Second, shot.Height)
			elseif shot.Mode == "Pointer" then shot.First
			else nil
		local aim = if cfg and target
			then coordinateAim(vehicle, weapon :: string, cfg, target, shot.Mode == "Pointer")
			elseif
				cfg
				and root
				and not target
				and shot.Mode ~= "Coordinate"
				and shot.Mode ~= "Pointer"
			then VehicleWeapon.clamp(
				true,
				cfg.Mount,
				toVec(root.CFrame:VectorToObjectSpace(shot.Direction))
			)
			else nil
		if not aim then
			cancelQueued(player)
			reject(player, "OutOfRange", now)
			continue
		end
		local actual = turnTurret(vehicle, record, cfg.Mount, aim, now)
		if
			math.abs(VehicleWeapon.normalizeYaw(actual.Yaw - aim.Yaw)) <= Config.FirePreparation.AimTolerance
			and math.abs(actual.Pitch - aim.Pitch) <= Config.FirePreparation.AimTolerance
		then
			if shot.AlignedAt == nil then
				shot.AlignedAt = now
				vehicle:SetAttribute(Names.Attr.TurretYaw, aim.Yaw)
				vehicle:SetAttribute(Names.Attr.TurretPitch, aim.Pitch)
			end
			if now - (shot.AlignedAt or now) >= Config.FirePreparation.AimSettleSeconds then
				cancelQueued(player)
				onFire(
					player,
					shot.Slot,
					shot.Direction,
					now,
					shot.Seq,
					shot.Mode,
					shot.First,
					shot.Second,
					shot.Height,
					true
				)
			end
		else
			shot.AlignedAt = nil
		end
	end
	for vehicle, record in vehicles do
		for slotIndex, slot in record.Slots do
			local cfg = weaponCfg(slot.WeaponId)
			local current = WeaponRules.update(cfg, slot, now)
			if Config.Projectile.Vehicle.AutoReloadWhenEmpty and WeaponRules.needsAutoReload(current) then
				local _, reloading = WeaponRules.startReload(cfg, current, now)
				current = reloading
			end
			if current ~= slot then
				record.Slots[slotIndex] = current
				record.Dirty = true
			end
		end
		if record.Dirty then
			local driver = driverOf(vehicle)
			if driver == nil then
				record.Dirty = false -- 받을 사람이 없다(운전석에 앉을 때 새로 보낸다)
			elseif now - playerRecord(driver).LastSentAt >= Config.Projectile.Vehicle.StateSendInterval then
				sendState(driver, record, now)
				record.Dirty = false
			end
		end
	end
end

function VehicleWeaponService.Init(ctx: Context)
	services = ctx.Services
	local vehicleService = services.VehicleService
	assert(
		vehicleService ~= nil and vehicleService.Entered ~= nil,
		"VehicleWeaponService: VehicleService 가 필요하다(Priority 76 이 먼저 로드되어야 한다)"
	)

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.VehicleWeaponState)

	janitor:Cleanup()
	tickElapsed = 0
	local slotMax = maxSlotCount()
	-- 내부 자동 발사 표시를 RemoteEvent의 추가 인자로 위조할 수 없게 인자를 제한한다.
	janitor:Add(
		Net.onServerEvent(
			Names.Remote.VehicleFire,
			function(player, slot, direction, time, seq, mode, x, z, y, viewOrigin)
				onFire(player, slot, direction, time, seq, mode, x, z, y, nil, viewOrigin)
			end,
			function(...: any): boolean
				local slot, direction, clientTime, seq, mode, first, second, height, viewOrigin = ...
				return Validate.integer(slot, 1, slotMax)
					and Validate.vector3(direction)
					and Validate.finite(clientTime)
					and Validate.integer(seq, 1)
					and (
						mode == nil
						or mode == "Direct"
						or (mode == "Pointer" and Validate.vector3(first))
						or (mode == "Radar" and Validate.integer(first))
						or (
							mode == "Coordinate"
							and (viewOrigin == nil or Validate.vector3(viewOrigin))
							and Validate.integer(first, 0, Config.Radar.GridScale - 1)
							and Validate.integer(second, 0, Config.Radar.GridScale - 1)
							and (
								height == nil
								or Validate.integer(height, Config.ClanCoordination.MinY, Config.ClanCoordination.MaxY)
							)
						)
					)
			end
		)
	)
	janitor:Add(Net.onServerEvent(Names.Remote.VehicleReload, onReload, function(...: any): boolean
		local slot = ...
		return Validate.integer(slot, 1, slotMax)
	end))
	janitor:Add(Net.onServerEvent(Names.Remote.VehicleAim, onAim, function(...: any): boolean
		local direction = ...
		return Validate.vector3(direction)
	end))
	-- 클라이언트 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다
	Net.onServerInvoke(Names.Remote.VehicleWeaponGetState, function(player: Player): any?
		return VehicleWeaponService.getSnapshot(player)
	end)

	janitor:Add(vehicleService.Entered:Connect(onEntered))
	janitor:Add(vehicleService.Despawned:Connect(function(vehicle: Model)
		vehicles[vehicle] = nil
	end))
	janitor:Add(vehicleService.Destroyed:Connect(function(vehicle: Model)
		local record = vehicles[vehicle]
		if record ~= nil then
			record.Dirty = false -- 파괴된 차량은 더 보낼 것이 없다(탑승자는 VehicleService 가 내보낸다)
		end
	end))
	janitor:Add(Players.PlayerRemoving:Connect(function(player: Player)
		cancelQueued(player)
		players[player] = nil
	end))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
end

return VehicleWeaponService
