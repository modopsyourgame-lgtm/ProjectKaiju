--!strict
-- [서버 서비스 · Priority 77] ProjectileService: 서버 권위 투사체 시뮬레이션·선분 충돌·폭발 반경 거리 감쇠 피해·Exploded 훅·표시용 Spawned/Ended 전송.
-- 계약: docs/stages/stage-6b.md §3.4, §6, §7, 결정 D-142~D-145·D-150·D-153.
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈 Logic/Projectile 이 한다(검증·상한·궤적 진행·감쇠·박스 거리·대상 중복 제거·수신자).
-- 여기서는 Roblox 사실(Raycast·공간 질의·캐릭터/차량 해석·CombatService)을 순수 규칙의 입력으로 바꾸고 결과를 적용한다.
--
-- [핵심 불변식]
--   - 투사체는 점으로 취급한다. Heartbeat 한 곳에서 투사체마다 이전 위치 → 새 위치 선분을 workspace:Raycast 한다.
--   - 맞으면 그 지점에서, 수명·사거리에 닿으면 그 자리에서 폭발한다. 폭발 피해는 반드시 CombatService.applyDamage 로만 들어간다(피아·클랜·킬 크레딧·차량 분기는 4·6a 경로 그대로).
--   - 클라이언트 값은 받지 않는다: spawn 은 서버 서비스(VehicleWeaponService·6c 이후의 무장·8단계 포탑)만 부른다. Projectile.Spawned/Ended 는 표시용일 뿐이다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). CombatService 가 없으면(시험 세계) 폭발 피해만 건너뛴다.
--   - Heartbeat 연결은 하나다. 프레임당 처리하는 투사체·폭발 수에 상한이 있고 넘는 것은 다음 프레임으로 미룬다.
--   - (D-394 플레어) 유도탄의 Guidance.Target 은 괴수 캐릭터뿐 아니라 살아 있는 차량 Model(VehicleHealth > 0)도 쫓는다. getChasers(targets)·diverge(id, goal)는 FlareService 가 쓰는 창구다: 추적 끊기 = Target 비움 + Goal = 플레어 지점(판단은 Logic/Flare).
--   - (8단계, D-211) 요청에 선택 필드 TargetFactions 가 있으면 그 진영의 대상만 맞힌다: 선분 충돌(classifyHit)은 그 밖의 대상을 "데미지 불가 → 통과"로, 폭발 후보(blastTargetOf)는 후보에서 뺀다.
--     진영을 모르는 대상(nil)은 맞히지 않는다. TargetFactions 가 없는 요청(6b·6c·7a 의 모든 기존 호출)은 동작이 그대로다. 계약: docs/stages/stage-8.md §3.7.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Logic = Shared:WaitForChild("Logic")
local Ballistics = require(Logic:WaitForChild("Ballistics"))
local Projectile = require(Logic:WaitForChild("Projectile"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

export type SpawnRequest = {
	Attacker: Player?,
	AttackerFaction: string?,
	WeaponId: string,
	Kind: string,
	Origin: Vector3,
	Velocity: Vector3,
	Gravity: number,
	Lifetime: number,
	MaxRange: number,
	Explosion: { Radius: number, FullRadius: number, EdgeRatio: number, Damage: number },
	IgnoreInstances: { Instance }?,
	FireSeq: number?,
	ServerVisual: boolean?,
	HomingTarget: Model?,
	HomingPosition: Vector3?,
	HomingTurnRate: number?,
	LaunchPath: string?,
	VerticalLaunch: boolean?,
	OwnerKey: string?,
	PelletVelocities: { Vector3 }?, -- 거치 산탄총의 차량 피격용 펠릿. 시각 효과는 대표 투사체 하나를 쓴다.
	TargetFactions: { string }?, -- 8단계: 이 진영(Names.Faction 값)의 대상만 맞힌다(아군 오사 필터). nil 이면 필터 없음(6b 동작 그대로)
}

type Blast = { Position: Vector3, Hit: Instance?, Contact: RaycastResult? }
type PelletPath = { Spec: Projectile.Spec, State: Projectile.State, Passed: { Instance }, PassCount: number }

type ProjectileRecord = {
	Id: number,
	Spec: Projectile.Spec,
	State: Projectile.State,
	Guidance: {
		Target: Model?,
		Goal: Vector3?,
		Position: Projectile.Vec3,
		Velocity: Projectile.Vec3,
		TurnRate: number,
		LastUpdate: number,
		Path: string?,
		PathDistance: number?, -- D-398: Lofted 경로의 처음 직선 거리(꼭대기 높이·비행 시간을 이 값으로 고정한다)
		Vertical: boolean?,
		PathGoal: Vector3?,
	}?,
	Attacker: Player?,
	AttackerFaction: string?,
	WeaponId: string,
	Kind: string,
	Ignore: { Instance },
	HandheldWeapon: any?, -- 거치 무기에 대응하는 휴대 무기의 Config.Weapons 설정
	Pellets: { PelletPath }?,
	VisualEnded: boolean,
	IgnoreSet: { [Instance]: boolean },
	Passed: { Instance }, -- 데미지 불가라 통과한 모델(그 뒤 프레임에서도 계속 통과한다)
	PassCount: number,
	FireSeq: number?,
	Recipients: { Player },
	OwnerKey: any,
	TargetFactions: { string }?, -- 8단계 아군 오사 필터(요청에서 복사). nil 이면 6b 와 똑같이 동작한다
	Accum: number, -- 아직 진행하지 못한 Heartbeat 시간(프레임당 처리 수 상한으로 미뤄진 경우)
	Blast: Blast?, -- 폭발이 정해졌지만 프레임당 폭발 수 상한 때문에 미뤄진 경우
	EndedBy: string?, -- Blast 가 수명·사거리 종료로 정해졌을 때 그 이유("Lifetime" | "Range")
}

type Counters = {
	Spawned: number,
	SpawnRejected: { [string]: number },
	Exploded: number,
	ExplodedBy: { Hit: number, Lifetime: number, Range: number },
	Targets: number,
	PassThrough: number,
	Dropped: number,
}

local ProjectileService = {}
ProjectileService.Name = "ProjectileService"
ProjectileService.Priority = 77

-- 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   Exploded: :Connect(function(attacker: Player?, position: Vector3, radius: number, kind: string, weaponId: string, hitInstance: Instance?, attackerFaction: string?) end)
--     폭발마다 한 번, 피해(applyDamage) 처리가 끝난 뒤. 9단계 건물 파괴 훅(6b 는 건물에 아무것도 하지 않는다). hitInstance = 맞은 파트(수명·사거리 종료면 nil)
ProjectileService.Exploded = Signal.new()

local CODE_OK = Projectile.Code.Ok
local CODE_INVALID = Projectile.Code.Invalid
local CODE_NOT_READY = "NotReady"
local KIND_HEAVY = Names.DamageKind.Heavy
local KIND_EXPLOSION = Names.DamageKind.Explosion
local ROOT_PART = "HumanoidRootPart"
local MAX_WEAPON_ID_LENGTH = 64 -- WeaponId 문자열 길이 상한(Fx 표시용 이름이라 짧다)
local MAX_FACTION_NAME_LENGTH = 32 -- TargetFactions 원소(진영 이름) 문자열 길이 상한(8단계)
local LOG_TAG = "Projectile"

-- TargetFactions 개수 상한 = 진영 종류 수(Names.Faction). 진영은 서로 다른 이름이라 그보다 많을 이유가 없다(8단계)
local MAX_TARGET_FACTIONS = 0
for _ in Names.Faction do
	MAX_TARGET_FACTIONS += 1
end

local live: { [number]: ProjectileRecord } = {}
local order: { ProjectileRecord } = {} -- Id 오름차순(Id 는 단조라 넣은 순서가 곧 오름차순)
local ownerCounts: { [any]: number } = {}
local liveTotal = 0
local nextId = 0
local cursor = 1 -- 프레임당 상한으로 잘릴 때 다음 프레임이 이어받을 위치
local counters: Counters = {
	Spawned = 0,
	SpawnRejected = {},
	Exploded = 0,
	ExplodedBy = { Hit = 0, Lifetime = 0, Range = 0 },
	Targets = 0,
	PassThrough = 0,
	Dropped = 0,
}
local janitor = Janitor.new()
local ready = false

local services: { [string]: any } = {}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function toVec(v: Vector3): Projectile.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function fromVec(v: Projectile.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

local function isInstance(value: any): boolean
	return typeof(value) == "Instance"
end

local function isPlayer(value: any): boolean
	return isInstance(value) and (value :: Instance):IsA("Player")
end

local function reject(code: string): (nil, string)
	counters.SpawnRejected[code] = (counters.SpawnRejected[code] or 0) + 1
	return nil, code
end

function ProjectileService.getLiveCount(ownerKey: any?): number
	if ownerKey == nil then
		return liveTotal
	end
	return ownerCounts[ownerKey] or 0
end

function ProjectileService.getCounters(): {
	Spawned: number,
	SpawnRejected: { [string]: number },
	Live: number,
	Exploded: number,
	ExplodedBy: { Hit: number, Lifetime: number, Range: number },
	Targets: number,
	PassThrough: number,
	Dropped: number,
}
	return {
		Spawned = counters.Spawned,
		SpawnRejected = table.clone(counters.SpawnRejected),
		Live = liveTotal,
		Exploded = counters.Exploded,
		ExplodedBy = table.clone(counters.ExplodedBy),
		Targets = counters.Targets,
		PassThrough = counters.PassThrough,
		Dropped = counters.Dropped,
	}
end

----------------------------------------------------------------------
-- 대상 해석(파트 → 캐릭터 Model | 차량 Model)
----------------------------------------------------------------------

-- 맞은 Instance 에서 부모 사슬을 올라가 Humanoid 를 가진 Model 을 찾는다(없으면 nil = 세계 파트 또는 차량).
local function characterModelOf(instance: Instance): Model?
	local current: Instance? = instance
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") and current:FindFirstChildOfClass("Humanoid") ~= nil then
			return current :: Model
		end
		current = current.Parent
	end
	return nil
end

-- 8단계 아군 오사 필터용: 피해 후보 Model(캐릭터 | 차량)의 진영. 플레이어 캐릭터 = FactionService, 그 밖의 Humanoid Model = Attr.Faction(문자열),
-- 차량 = VehicleService.getDamageContext().Faction. 모르면 nil(Projectile.victimAllowed 가 nil 을 거절한다 — 진영을 모르는 대상은 맞히지 않는다).
local function turretOf(instance: Instance): Model?
	local service = services.AntiAirService
	return if service then service.getTurretOf(instance) else nil
end

local function victimFactionOf(victim: Model): string?
	if turretOf(victim) ~= nil then
		return Names.Faction.Military
	end
	if victim:FindFirstChildOfClass("Humanoid") ~= nil then
		local player = Players:GetPlayerFromCharacter(victim)
		if player ~= nil then
			local factionService = services.FactionService
			if factionService == nil then
				return nil
			end
			return factionService.getFaction(player)
		end
		local attribute = victim:GetAttribute(Names.Attr.Faction)
		return if type(attribute) == "string" then attribute else nil
	end
	local vehicleService = services.VehicleService
	if vehicleService ~= nil then
		local context = vehicleService.getDamageContext(victim)
		if context ~= nil and type(context.Faction) == "string" then
			return context.Faction
		end
	end
	return nil
end

-- 이 투사체가 이 피해 후보를 맞힐 수 있는가(진영 필터). TargetFactions 가 없으면 항상 true(6b 동작 그대로).
local function factionAllows(record: ProjectileRecord, victim: Model): boolean
	local allowed = record.TargetFactions
	if allowed == nil then
		return true
	end
	return Projectile.victimAllowed(allowed, victimFactionOf(victim))
end

-- 선분이 맞은 파트의 피해 후보 Model(캐릭터 또는 차량)과 데미지를 줄 수 있는가. 둘 다 아니면 (nil, false) = 세계.
local function classifyHit(record: ProjectileRecord, instance: Instance): (Model?, boolean)
	local victim: Model? = characterModelOf(instance) or turretOf(instance)
	local isVehicleHit = victim == nil and services.VehicleService ~= nil
	if isVehicleHit then
		victim = services.VehicleService.getVehicleOf(instance)
	end
	if victim == nil then
		return nil, false
	end
	if not factionAllows(record, victim) then
		return victim, false -- 8단계: 진영 필터 밖이면 데미지 불가 → 통과(CombatService 가 없는 시험 세계의 조기 반환보다 먼저 본다)
	end
	local combatService = services.CombatService
	if combatService == nil then
		return victim, true -- 시험 세계: 피해를 주지 않으므로 맞은 곳에서 그냥 폭발한다
	end
	local damageable = combatService.canDamage({
		Attacker = record.Attacker,
		AttackerFaction = record.AttackerFaction,
		Victim = victim,
		Kind = if isVehicleHit and record.HandheldWeapon ~= nil then Names.DamageKind.Bullet else record.Kind,
	}) == true
	return victim, damageable
end

-- 폭발 반경 안 파트의 피해 대상 Model(살아 있는 캐릭터 | 차량). 없으면 nil.
local function blastTargetOf(record: ProjectileRecord, part: Instance): Model?
	local character = characterModelOf(part)
	if character ~= nil then
		if record.IgnoreSet[character] then
			return nil
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid == nil or humanoid.Health <= 0 then
			return nil
		end
		if Config.Projectile.Explosion.ExcludeSeated and humanoid.SeatPart ~= nil then
			return nil -- 차량 좌석에 앉은 사람은 직접 맞지 않는다(차량이 대신 맞는다)
		end
		if not factionAllows(record, character) then
			return nil -- 8단계: 진영 필터 밖(아군·진영 모름)은 폭발 후보에서 뺀다
		end
		return character
	end
	local turret = turretOf(part)
	if turret ~= nil and not record.IgnoreSet[turret] and factionAllows(record, turret) then
		return turret
	end

	local vehicleService = services.VehicleService
	if vehicleService ~= nil then
		local vehicle: Model? = vehicleService.getVehicleOf(part)
		if vehicle ~= nil and not record.IgnoreSet[vehicle] then
			if not factionAllows(record, vehicle) then
				return nil -- 8단계: 진영 필터 밖 차량은 폭발 후보에서 뺀다
			end
			return vehicle
		end
	end
	return nil
end

----------------------------------------------------------------------
-- 레코드 수명
----------------------------------------------------------------------

local function removeRecord(record: ProjectileRecord)
	if live[record.Id] == nil then
		return
	end
	live[record.Id] = nil
	liveTotal -= 1
	local owned = (ownerCounts[record.OwnerKey] or 1) - 1
	ownerCounts[record.OwnerKey] = if owned > 0 then owned else nil
	local index = table.find(order, record)
	if index ~= nil then
		table.remove(order, index)
		if index < cursor then
			cursor -= 1
		end
	end
end

local function playerPositions(): ({ Player }, { Projectile.Vec3 })
	local owners: { Player } = {}
	local positions: { Projectile.Vec3 } = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild(ROOT_PART) else nil
		if root ~= nil and root:IsA("BasePart") then
			table.insert(owners, player)
			table.insert(positions, toVec((root :: BasePart).Position))
		end
	end
	return owners, positions
end

----------------------------------------------------------------------
-- spawn
----------------------------------------------------------------------

local function validInstanceList(list: any): boolean
	if list == nil then
		return true
	end
	if type(list) ~= "table" then
		return false
	end
	for _, entry in list do
		if not isInstance(entry) then
			return false
		end
	end
	return true
end

local function handheldWeaponOf(kind: string, weaponId: string): any?
	if kind == Names.DamageKind.Explosion then
		for handheldId, mountedId in Config.Mod.WeaponMount.Allowed do
			if mountedId == weaponId then
				return Config.Weapons[handheldId]
			end
		end
	end
	return nil
end

-- 8단계 TargetFactions: nil 이거나 문자열 배열(원소 1~MAX_FACTION_NAME_LENGTH 자, 개수 <= 진영 종류 수). 비어 있는 배열은 "아무도 안 맞힌다"로 받아들인다.
local function validTargetFactions(list: any): boolean
	if list == nil then
		return true
	end
	if type(list) ~= "table" then
		return false
	end
	local count = 0
	for key, entry in list do
		if type(key) ~= "number" or not Validate.string(entry, MAX_FACTION_NAME_LENGTH, 1) then
			return false
		end
		count += 1
	end
	return count == #list and count <= MAX_TARGET_FACTIONS
end

-- 요청 형식(Roblox 값) 검사. 순수 수치 검증은 Projectile.validate 가 한다.
local function requestShapeOk(req: any): boolean
	if type(req) ~= "table" then
		return false
	end
	if req.Kind ~= KIND_HEAVY and req.Kind ~= KIND_EXPLOSION then
		return false
	end
	if not Validate.string(req.WeaponId, MAX_WEAPON_ID_LENGTH, 1) then
		return false
	end
	if req.Attacker ~= nil and not isPlayer(req.Attacker) then
		return false
	end
	if req.AttackerFaction ~= nil and type(req.AttackerFaction) ~= "string" then
		return false
	end
	if req.OwnerKey ~= nil and type(req.OwnerKey) ~= "string" then
		return false
	end
	if req.FireSeq ~= nil and not Validate.finite(req.FireSeq) then
		return false
	end
	if
		req.HomingTarget ~= nil
		and (
			not isInstance(req.HomingTarget)
			or not req.HomingTarget:IsA("Model")
			or not Validate.finite(req.HomingTurnRate)
			or req.HomingTurnRate <= 0
		)
	then
		return false
	end
	if not validInstanceList(req.IgnoreInstances) then
		return false
	end
	if
		req.HomingPosition ~= nil
		and (
			not Validate.vector3(req.HomingPosition)
			or not Validate.finite(req.HomingTurnRate)
			or req.HomingTurnRate <= 0
		)
	then
		return false
	end
	if not validTargetFactions(req.TargetFactions) then
		return false
	end
	-- 둘 다 없으면 누구의 피해인지 알 수 없다(Heavy/Explosion 은 AllowNoAttacker 가 아니다)
	if req.Attacker == nil and req.AttackerFaction == nil then
		return false
	end
	return Validate.vector3(req.Origin) and Validate.vector3(req.Velocity)
end

-- 서버 서비스 전용 발사 창구. 동기(yield 없음). 반환 (Id | nil, "Ok" | "Invalid" | "TotalCap" | "OwnerCap" | "NotReady")
function ProjectileService.spawn(req: SpawnRequest): (number?, string)
	if not ready then
		return reject(CODE_NOT_READY)
	end
	-- ① 형식·수치 검증
	if not requestShapeOk(req) then
		return reject(CODE_INVALID)
	end
	local spec: Projectile.Spec = {
		Origin = toVec(req.Origin),
		Velocity = toVec(req.Velocity),
		Gravity = req.Gravity,
		Lifetime = req.Lifetime,
		MaxRange = req.MaxRange,
		Explosion = req.Explosion,
	}
	local valid, reason = Projectile.validate(Config.Projectile.Limits, spec)
	if valid ~= CODE_OK then
		if Config.Debug.Projectile.VerboseLog then
			Log.debug(LOG_TAG, "spawn 거절(%s): %s", valid, tostring(reason))
		end
		return reject(valid)
	end
	local handheld = handheldWeaponOf(req.Kind, req.WeaponId)
	local pellets: { PelletPath }? = nil
	local velocities = req.PelletVelocities
	if velocities ~= nil then
		if handheld == nil or type(velocities) ~= "table" or #velocities ~= handheld.Pellets then
			return reject(CODE_INVALID)
		end
		local paths = {}
		for _, velocity in velocities do
			if not Validate.vector3(velocity) then
				return reject(CODE_INVALID)
			end
			local pelletSpec = table.clone(spec)
			pelletSpec.Velocity = toVec(velocity)
			if Projectile.validate(Config.Projectile.Limits, pelletSpec) ~= CODE_OK then
				return reject(CODE_INVALID)
			end
			table.insert(paths, { Spec = pelletSpec, State = Projectile.newState(), Passed = {}, PassCount = 0 })
		end
		if #paths ~= handheld.Pellets then
			return reject(CODE_INVALID)
		end
		pellets = paths
	end
	-- 발사자가 있으면 진영은 서버가 다시 읽는다(호출자가 준 값을 믿지 않는다)
	local attackerFaction: string? = req.AttackerFaction
	local attacker: Player? = req.Attacker
	if attacker ~= nil and services.FactionService ~= nil then
		attackerFaction = services.FactionService.getFaction(attacker)
	end

	-- ② 동시 상한(전체 먼저)
	local ownerKey: any = attacker or req.OwnerKey or attackerFaction
	local capCode = Projectile.checkCaps(Config.Projectile.Limits, liveTotal, ownerCounts[ownerKey] or 0)
	if capCode ~= CODE_OK then
		return reject(capCode)
	end

	-- ③ 레코드 등록
	nextId += 1
	local ignore: { Instance } = if req.IgnoreInstances ~= nil then table.clone(req.IgnoreInstances) else {}
	local ignoreSet: { [Instance]: boolean } = {}
	for _, instance in ignore do
		ignoreSet[instance] = true
	end
	local record: ProjectileRecord = {
		Id = nextId,
		Spec = spec,
		State = Projectile.newState(),
		Guidance = if (req.HomingTarget or req.HomingPosition) and req.HomingTurnRate
			then {
				Target = req.HomingTarget,
				Goal = req.HomingPosition,
				Position = spec.Origin,
				Velocity = spec.Velocity,
				TurnRate = req.HomingTurnRate,
				LastUpdate = 0,
				Path = req.LaunchPath,
				Vertical = req.VerticalLaunch,
				PathGoal = req.HomingPosition,
			}
			else nil,
		Attacker = attacker,
		AttackerFaction = attackerFaction,
		WeaponId = req.WeaponId,
		Kind = req.Kind,
		HandheldWeapon = handheld,
		Pellets = pellets,
		VisualEnded = false,
		Ignore = ignore,
		IgnoreSet = ignoreSet,
		Passed = {},
		PassCount = 0,
		FireSeq = req.FireSeq,
		Recipients = {},
		OwnerKey = ownerKey,
		TargetFactions = if req.TargetFactions ~= nil then table.clone(req.TargetFactions) else nil,
		Accum = 0,
		Blast = nil,
		EndedBy = nil,
	}
	live[record.Id] = record
	table.insert(order, record)
	liveTotal += 1
	ownerCounts[ownerKey] = (ownerCounts[ownerKey] or 0) + 1
	counters.Spawned += 1

	-- ④ Projectile.Spawned: 궤적 주변 플레이어(발사자 본인은 로컬 즉시 표시라 제외)
	local owners, positions = playerPositions()
	local fx = Config.Projectile.Fx
	for _, index in Projectile.fxRecipients(spec, positions, fx.Radius, fx.PathSamples) do
		local player = owners[index]
		if player ~= attacker or req.ServerVisual then
			table.insert(record.Recipients, player)
		end
	end
	if req.ServerVisual and attacker ~= nil and not table.find(record.Recipients, attacker) then
		table.insert(record.Recipients, attacker)
	end
	if #record.Recipients > 0 then
		Net.fireClients(Names.Remote.ProjectileSpawned, record.Recipients, {
			Id = record.Id,
			WeaponId = record.WeaponId,
			Origin = req.Origin,
			Velocity = req.Velocity,
			Gravity = spec.Gravity,
			Lifetime = spec.Lifetime,
			ServerTime = serverNow(),
		})
	end
	return record.Id, CODE_OK
end

----------------------------------------------------------------------
-- 폭발
----------------------------------------------------------------------

-- 거치탄의 차량 접촉은 직격 처리한다. 창문은 탑승자까지 같은 직선을 잇고 차체 피해를 소모하지 않는다.
local function applyMountedVehicle(
	record: ProjectileRecord,
	hit: RaycastResult,
	velocity: Vector3,
	pellets: number
): boolean
	local vehicleService = services.VehicleService
	local handheld = record.HandheldWeapon
	if handheld == nil or vehicleService == nil then
		return false
	end
	local vehicle = vehicleService.getVehicleOf(hit.Instance)
	if vehicle == nil then
		return false
	end
	local combat = services.CombatService
	if combat == nil then
		return true
	end
	local range = math.min(handheld.Range, Config.Combat.MaxRange, record.Spec.MaxRange)
	local distance = (hit.Position - fromVec(record.Spec.Origin)).Magnitude
	if distance > range then
		return true
	end
	local victim: Player | Model = vehicle
	local scale = Config.Mod.WeaponMount.VehicleDamageMultiplier
	if vehicleService.windowVehicleOf(hit.Instance) ~= nil then
		local occupant, occupantHit = vehicleService.traceWindow(
			vehicle,
			hit.Position,
			velocity.Unit * (range - distance),
			record.Ignore,
			Config.Projectile.Collision.IgnoreWater
		)
		if occupant == nil or occupantHit == nil then
			return true
		end
		victim, hit, scale = occupant, occupantHit, 1
		distance += occupantHit.Distance
	end
	local targetModel = if victim:IsA("Player") then (victim :: Player).Character else vehicle
	if targetModel == nil or not factionAllows(record, targetModel) then
		return true
	end
	local amount = Ballistics.pelletDamage(handheld, Config.Combat, distance, hit.Instance.Name) * pellets * scale
	if amount > 0 then
		counters.Targets += 1
		combat.applyDamage({
			Attacker = record.Attacker,
			AttackerFaction = record.AttackerFaction,
			Victim = victim,
			Amount = amount,
			Kind = Names.DamageKind.Bullet,
			HitPos = hit.Position,
			Headshot = Ballistics.isHead(Config.Combat, hit.Instance.Name),
			Source = record.WeaponId,
		})
	end
	return true
end

-- 반경 안 대상에게 거리 감쇠 피해(CombatService.applyDamage 로만). 시험 세계처럼 CombatService 가 없으면 건너뛴다.
local function applyBlastDamage(record: ProjectileRecord, blast: Blast)
	local combatService = services.CombatService
	if combatService == nil then
		return
	end
	local ecfg = record.Spec.Explosion
	local cfg = Config.Projectile.Explosion
	local position = blast.Position
	local handheld = record.HandheldWeapon
	local contact = blast.Contact
	if
		handheld ~= nil
		and contact ~= nil
		and services.VehicleService ~= nil
		and services.VehicleService.getVehicleOf(contact.Instance) ~= nil
	then
		if record.Pellets == nil then
			applyMountedVehicle(record, contact, fromVec(record.Spec.Velocity), handheld.Pellets)
		end
		return
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {}
	params.MaxParts = cfg.MaxParts
	local candidates: { Projectile.Candidate } = {}
	for _, part in workspace:GetPartBoundsInRadius(position, ecfg.Radius, params) do
		local target = blastTargetOf(record, part)
		if
			target ~= nil
			and (handheld == nil or target:FindFirstChildOfClass("Humanoid") ~= nil or turretOf(target) ~= nil)
		then
			local distance =
				Projectile.boxDistance(toVec(part.CFrame:PointToObjectSpace(position)), toVec(part.Size / 2))
			table.insert(candidates, { Key = target, Distance = distance })
		end
	end
	for _, target in Projectile.pickTargets(candidates, ecfg.Radius, cfg.MaxTargets) do
		local amount = Projectile.explosionDamage(ecfg, ecfg.Damage, target.Distance)
		if amount > 0 and amount >= cfg.MinDamage then
			counters.Targets += 1
			combatService.applyDamage({
				Attacker = record.Attacker,
				AttackerFaction = record.AttackerFaction,
				Victim = target.Key,
				Amount = amount,
				Kind = record.Kind,
				HitPos = position,
				Source = record.WeaponId,
			})
		end
	end
end

-- Projectile.Ended: Spawned 받은 사람 + 폭발 지점 주변 + 발사자 본인(중복 없이)
local function sendEnded(record: ProjectileRecord, position: Vector3)
	local recipients: { Player } = {}
	local seen: { [Player]: boolean } = {}
	local function add(player: Player?)
		if player ~= nil and not seen[player] and player.Parent == Players then
			seen[player] = true
			table.insert(recipients, player)
		end
	end
	for _, player in record.Recipients do
		add(player)
	end
	local owners, positions = playerPositions()
	for _, index in Projectile.nearPoint(toVec(position), positions, Config.Projectile.Fx.EndRadius) do
		add(owners[index])
	end
	local attacker = record.Attacker
	add(attacker)
	local payload = {
		Id = record.Id,
		Position = position,
		Radius = record.Spec.Explosion.Radius,
		WeaponId = record.WeaponId,
		FireSeq = nil :: number?,
	}
	-- FireSeq 는 발사자 본인 사본에만 넣는다(다른 사람 클라이언트의 로컬 투사체 번호와 우연히 겹쳐 잘못 지우는 일을 막는다).
	if record.FireSeq == nil or attacker == nil or not seen[attacker] then
		if #recipients > 0 then
			Net.fireClients(Names.Remote.ProjectileEnded, recipients, payload)
		end
		return
	end
	local others: { Player } = {}
	for _, player in recipients do
		if player ~= attacker then
			table.insert(others, player)
		end
	end
	if #others > 0 then
		Net.fireClients(Names.Remote.ProjectileEnded, others, payload)
	end
	local own = table.clone(payload)
	own.FireSeq = record.FireSeq
	Net.fireClients(Names.Remote.ProjectileEnded, { attacker }, own)
end

local function explode(record: ProjectileRecord, blast: Blast, endedBy: string?)
	record.VisualEnded = true
	if record.Pellets == nil or #record.Pellets == 0 then
		removeRecord(record)
	end
	local ok, err = pcall(applyBlastDamage, record, blast)
	if not ok then
		Log.error(LOG_TAG, "폭발 피해 처리 오류(%s): %s", record.WeaponId, tostring(err))
	end
	sendEnded(record, blast.Position)
	counters.Exploded += 1
	if blast.Hit ~= nil then
		counters.ExplodedBy.Hit += 1
	elseif endedBy == Projectile.Ended.Range then
		counters.ExplodedBy.Range += 1
	else
		counters.ExplodedBy.Lifetime += 1
	end
	ProjectileService.Exploded:Fire(
		record.Attacker,
		blast.Position,
		record.Spec.Explosion.Radius,
		record.Kind,
		record.WeaponId,
		blast.Hit,
		record.AttackerFaction
	)
end

----------------------------------------------------------------------
-- 비행(Heartbeat 한 곳)
----------------------------------------------------------------------

-- 선분 [from, from + delta] 를 쏴서 폭발할 곳을 찾는다. 데미지 불가 대상(같은 진영·같은 클랜·죽은 대상)은 통과한다(4단계 firePellet 과 같은 규칙).
-- 반환: 맞은 RaycastResult(세계·데미지 가능 대상·통과 상한 초과) 또는 nil(아무것도 안 맞음)
local function castSegment(record: ProjectileRecord, from: Vector3, delta: Vector3, pellet: PelletPath?): RaycastResult?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = Config.Projectile.Collision.IgnoreWater
	local vehicleService = if record.HandheldWeapon ~= nil then services.VehicleService else nil
	if vehicleService ~= nil then
		vehicleService.useBulletRaycast(params)
	end
	local passState = if pellet ~= nil then pellet else record
	while true do
		local filter: { Instance } = table.clone(record.Ignore)
		for _, model in passState.Passed do
			table.insert(filter, model)
		end
		params.FilterDescendantsInstances = filter
		local result = workspace:Raycast(from, delta, params)
		if result == nil then
			return nil
		end
		if vehicleService ~= nil and vehicleService.windowVehicleOf(result.Instance) ~= nil then
			return result
		end
		local victim, damageable = classifyHit(record, result.Instance)
		if vehicleService ~= nil and victim ~= nil and vehicleService.seatedVehicleOf(victim) ~= nil then
			damageable = false
		end
		if victim == nil or damageable then
			return result
		end
		if passState.PassCount >= Config.Projectile.Collision.MaxPassThrough then
			return result -- 통과 상한 초과: 거기서 폭발
		end
		passState.PassCount += 1
		counters.PassThrough += 1
		table.insert(passState.Passed, victim)
	end
end

local function stepPellets(record: ProjectileRecord, dt: number)
	local pellets = record.Pellets
	if pellets == nil then
		return
	end
	for index = #pellets, 1, -1 do
		local pellet = pellets[index]
		local state, from, to, ended =
			Projectile.advance(pellet.Spec, pellet.State, dt, Config.Projectile.Step.MaxStepSeconds)
		pellet.State = state
		local fromV = fromVec(from)
		local delta = fromVec(to) - fromV
		local hit = if delta.Magnitude > 0 then castSegment(record, fromV, delta, pellet) else nil
		if hit ~= nil then
			applyMountedVehicle(record, hit, fromVec(pellet.Spec.Velocity), 1)
		end
		if hit ~= nil or ended ~= nil then
			table.remove(pellets, index)
		end
	end
end

local function advanceRecord(
	record: ProjectileRecord,
	dt: number
): (Projectile.State, Projectile.Vec3, Projectile.Vec3, string?)
	local guidance = record.Guidance
	local maxStep = Config.Projectile.Step.MaxStepSeconds
	if guidance == nil then
		return Projectile.advance(record.Spec, record.State, dt, maxStep)
	end
	local model = guidance.Target
	local target = if model and model.Parent ~= nil then model:FindFirstChild(ROOT_PART) else nil
	local player = if model then Players:GetPlayerFromCharacter(model) else nil
	local humanoid = if model then model:FindFirstChildOfClass("Humanoid") else nil
	local targetPoint = guidance.Goal
	if
		target
		and target:IsA("BasePart")
		and humanoid
		and humanoid.Health > 0
		and player
		and services.FactionService.getFaction(player) == Names.Faction.Monster
	then
		targetPoint = target.Position
	elseif target == nil and model ~= nil and model.Parent ~= nil and model.PrimaryPart ~= nil then
		-- D-394: 차량 Model(항공기 등)을 쫓는 유도탄. 살아 있는 차량의 차체 위치를 따라간다(파괴되면 그 자리에서 직진). 플레어가 Target 을 비우면(diverge) 이 줄은 건너뛴다.
		local health = model:GetAttribute(Names.Attr.VehicleHealth)
		if type(health) == "number" and health > 0 then
			targetPoint = model.PrimaryPart.Position
		end
	end
	local previous = record.State
	local duration = math.min(dt, maxStep)
	local fromPoint = fromVec(guidance.Position)
	local launch = Config.FirePreparation.LaunchPaths
	local spec = record.Spec
	local start = fromVec(spec.Origin)
	if targetPoint ~= nil and guidance.Path == "Ballistic" and duration > 0 then
		guidance.PathGoal = guidance.PathGoal or targetPoint
		local goal = guidance.PathGoal
		local distance = (goal - start).Magnitude
		local initial = fromVec(spec.Velocity)
		local flight =
			math.clamp(distance / initial.Magnitude * launch.Ballistic.DurationFactor, maxStep, spec.Lifetime)
		local pathStep = math.min(duration, math.max(0, flight - previous.Age))
		local t = (previous.Age + pathStep) / flight
		local nextPoint =
			Projectile.loftedPosition(spec.Origin, toVec(initial.Unit), toVec(goal), distance, t, launch.Ballistic)
		if pathStep > 0 then
			guidance.Velocity = toVec((fromVec(nextPoint) - fromPoint) / pathStep)
		end
		spec = table.clone(spec)
		spec.Lifetime = flight
	elseif targetPoint ~= nil and guidance.Path == "Lofted" and duration > 0 then
		-- D-398 눈에 보이는 호: 처음 직선 거리의 15%(Config.FirePreparation.LaunchPaths.Lofted) 높이로 솟았다가 표적으로 내려온다. 표적이 움직이면(레이더 락온 괴수·차량) 끝점이 매 스텝 현재 표적 위치를 따라가
		-- 정확히 도달한다. 위치는 Projectile.arcPosition(클라이언트가 그리는 것도 서버가 보낸 이 위치·속도)이라 중력·선회 한도가 개입하지 않는다(spec.Gravity 는 0).
		local lofted = launch.Lofted
		guidance.PathDistance = guidance.PathDistance or (targetPoint - start).Magnitude
		local speed = fromVec(spec.Velocity).Magnitude
		local flight = math.clamp(guidance.PathDistance / speed * lofted.DurationFactor, maxStep, spec.Lifetime)
		local pathStep = math.min(duration, math.max(0, flight - previous.Age))
		local t = (previous.Age + pathStep) / flight
		local peak = Projectile.arcPeak(guidance.PathDistance, lofted)
		local nextPoint = Projectile.arcPosition(spec.Origin, toVec(targetPoint), peak, t)
		if pathStep > 0 then
			guidance.Velocity = toVec((fromVec(nextPoint) - fromPoint) / pathStep)
		end
		spec = table.clone(spec)
		spec.Lifetime = flight
	elseif targetPoint ~= nil then
		local cruise = if guidance.Path == "Cruise" then launch.Cruise else nil
		local ascending = cruise
			and guidance.Vertical
			and fromPoint.Y - start.Y < cruise.BoostHeight
			and guidance.Velocity.y > 0
		local toward = targetPoint
		if cruise and not ascending then
			local flat = Vector3.new(targetPoint.X - fromPoint.X, 0, targetPoint.Z - fromPoint.Z)
			if flat.Magnitude > cruise.TerminalDistance then
				local probeAt = fromPoint + flat.Unit * cruise.ProbeAhead
				local params = RaycastParams.new()
				params.FilterType = Enum.RaycastFilterType.Include
				params.FilterDescendantsInstances = { workspace.Terrain }
				params.IgnoreWater = Config.Projectile.Collision.IgnoreWater
				local probe = Config.Radar
				local hit = workspace:Raycast(
					probeAt + Vector3.new(0, probe.CoordinateProbeHeight, 0),
					Vector3.new(0, -probe.CoordinateProbeDepth, 0),
					params
				)
				-- 지형 밖(레이가 빗나감, 예: 물을 무시하는 바다 위)이면 맵 계획의 그 자리 지면(높이 지형, D-377). 맵 서비스가 없으면 평지 GroundY
				local map = services.MapService
				local planned = if map ~= nil then map.getGroundYAt(probeAt.X, probeAt.Z) else Config.Map.GroundY
				local ground = if hit then hit.Position.Y else planned
				toward = Vector3.new(probeAt.X, ground + cruise.Clearance, probeAt.Z)
			end
		end
		if not ascending then
			guidance.Velocity =
				Projectile.steer(guidance.Velocity, guidance.Position, toVec(toward), guidance.TurnRate * duration)
		end
	end
	local segment = table.clone(spec)
	segment.Origin = guidance.Position
	segment.Velocity = guidance.Velocity
	segment.Lifetime -= previous.Age
	-- D-397: 유도 미사일도 포물선 규칙의 중력을 받는다(spec.Gravity = VehicleWeaponService 가 Logic/BallisticRules.gravityFor 로 정한 값). 한 스텝은 해석적 호로 나아가고, 스텝이 끝나면
	-- Projectile.droop 으로 속도가 처지며 다음 스텝의 steer(선회 한도 그대로)가 표적 쪽으로 되돌린다. 발사 프로필 경로(Cruise·Ballistic)의 유도탄은 spec.Gravity 가 0 이라 그대로다.
	if targetPoint and guidance.Path ~= "Ballistic" and guidance.Path ~= "Lofted" and duration > 0 then
		local velocity = fromVec(guidance.Velocity)
		local offset = targetPoint - fromPoint
		if offset.Magnitude <= velocity.Magnitude * duration and velocity:Dot(offset) > 0 then
			segment.Velocity = toVec(offset / duration)
			segment.Lifetime = math.min(segment.Lifetime, duration)
			segment.Gravity = 0 -- 표적에 닿는 마지막 스텝은 표적을 향해 곧장
		end
	end
	local step, from, to, ended = Projectile.advance(segment, { Age = 0, Travelled = previous.Travelled }, dt, maxStep)
	local flown = step.Age
	step.Age += previous.Age
	guidance.Position = to
	if segment.Gravity > 0 and flown > 0 then
		guidance.Velocity = Projectile.droop(guidance.Velocity, segment.Gravity, flown)
	end
	if ended == nil and step.Age - guidance.LastUpdate >= Config.Projectile.Fx.GuidanceUpdateInterval then
		guidance.LastUpdate = step.Age
		Net.fireClients(Names.Remote.ProjectileSpawned, record.Recipients, {
			Id = record.Id,
			WeaponId = record.WeaponId,
			Origin = fromVec(to),
			Velocity = fromVec(guidance.Velocity),
			Gravity = segment.Gravity,
			Lifetime = record.Spec.Lifetime - step.Age,
			ServerTime = serverNow(),
			Update = true,
		})
	end
	return step, from, to, ended
end

local function stepRecord(record: ProjectileRecord, explosionsLeft: number): number
	local dt = record.Accum
	record.Accum = 0
	if record.VisualEnded then
		stepPellets(record, dt)
		if record.Pellets ~= nil and #record.Pellets == 0 then
			removeRecord(record)
		end
		return explosionsLeft
	end
	if record.Blast == nil then
		local newState, from, to, ended = advanceRecord(record, dt)
		record.State = newState
		local fromV, toV = fromVec(from), fromVec(to)
		local delta = toV - fromV
		local result: RaycastResult? = nil
		if delta.Magnitude > 0 then
			result = castSegment(record, fromV, delta)
		end
		if result ~= nil then
			record.Blast = { Position = result.Position, Hit = result.Instance, Contact = result }
		elseif ended ~= nil then
			record.Blast = { Position = toV, Hit = nil }
			record.EndedBy = ended
		end
	end
	stepPellets(record, dt)
	local blast = record.Blast
	if blast ~= nil and explosionsLeft > 0 then
		explode(record, blast, record.EndedBy)
		return explosionsLeft - 1
	end
	return explosionsLeft
end

local function onHeartbeat(deltaTime: number)
	local total = #order
	if total == 0 then
		return
	end
	for _, record in order do
		record.Accum += deltaTime
	end
	local step = Config.Projectile.Step
	local limit = math.min(total, step.MaxProjectilesPerStep)
	local start = if cursor > total then 1 else cursor
	local batch: { ProjectileRecord } = {}
	for offset = 0, limit - 1 do
		table.insert(batch, order[(start - 1 + offset) % total + 1])
	end
	cursor = if limit < total then (start - 1 + limit) % total + 1 else 1

	local explosionsLeft = step.MaxExplosionsPerStep
	for _, record in batch do
		if live[record.Id] == record then
			explosionsLeft = stepRecord(record, explosionsLeft)
		end
	end
end

----------------------------------------------------------------------
-- 유도 대응책(D-394 플레어): 쫓는 미사일 찾기·추적 끊기. 판단(반경·확률·탐색기 종류)은 순수 모듈 Logic/Flare 가 하고 여기는 기록을 읽고 고치기만 한다.
----------------------------------------------------------------------

export type Chaser = { Id: number, Position: Vector3, WeaponId: string }

-- 아직 날아가는 유도 투사체 중 Guidance.Target 이 targets(Model 목록: 기체와 탑승자 캐릭터) 중 하나인 것. 입력 순서(Id 오름차순)대로.
-- 폭발이 정해졌거나 표시가 끝난 투사체는 제외한다(이미 끝난 미사일은 속일 이유가 없다).
function ProjectileService.getChasers(targets: { Model }): { Chaser }
	local list: { Chaser } = {}
	if #targets == 0 then
		return list
	end
	for _, record in order do
		local guidance = record.Guidance
		if
			guidance ~= nil
			and guidance.Target ~= nil
			and record.Blast == nil
			and not record.VisualEnded
			and table.find(targets, guidance.Target) ~= nil
		then
			table.insert(list, { Id = record.Id, Position = fromVec(guidance.Position), WeaponId = record.WeaponId })
		end
	end
	return list
end

-- 한 발의 추적을 끊고 goal 지점을 향하게 한다(그 뒤로는 좌표 유도탄처럼 goal 로 휘다가 도착하면 거기서 터진다).
-- 살아 있고 아직 쫓는 중인 유도탄일 때만 true. 탄도(Ballistic)·순항(Cruise) 경로 정보는 지운다(플레어를 향해 직접 휜다).
function ProjectileService.diverge(id: number, goal: Vector3): boolean
	local record = live[id]
	local guidance = if record ~= nil then record.Guidance else nil
	if record == nil or guidance == nil or guidance.Target == nil or record.Blast ~= nil or record.VisualEnded then
		return false
	end
	if not Validate.vector3(goal) then
		return false
	end
	guidance.Target = nil
	guidance.Goal = goal
	guidance.PathGoal = goal
	guidance.Path = nil
	guidance.PathDistance = nil
	guidance.Vertical = nil
	return true
end

----------------------------------------------------------------------
-- 정리·수명주기
----------------------------------------------------------------------

-- 발사자가 나가면 그 사람의 투사체를 조용히 지운다(이벤트 없음 — 클라이언트는 EndGraceSeconds 뒤 스스로 지운다)
local function onPlayerRemoving(player: Player)
	local doomed: { ProjectileRecord } = {}
	for _, record in order do
		if record.Attacker == player then
			table.insert(doomed, record)
		end
	end
	for _, record in doomed do
		removeRecord(record)
		counters.Dropped += 1
	end
end

function ProjectileService.Init(ctx: Context)
	services = ctx.Services
	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.ProjectileSpawned)
	Net.event(Names.Remote.ProjectileEnded)

	janitor:Cleanup()
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
	ready = true
end

return ProjectileService
