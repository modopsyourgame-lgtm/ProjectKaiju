--!strict
-- [서버 서비스 · Priority 80] AntiAirService: 기지 방공 자리(AntiAirSlots) 위에 회색 자동 포탑을 만들고, 괴수만 자동 조준·발사한다(반파된 기지의 포탑은 꺼진다).
-- 계약: docs/stages/stage-8.md §3.9·§7, 결정 D-208~D-213. 사양: "기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다."
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈 Logic/AntiAir 가 한다(켜짐·표적 선택·선행 조준·발사 가능·포탄 요청 모양·포신 갱신 스로틀).
-- 여기서는 Roblox 사실(맵 계획·패드 인스턴스·괴수 Model·가시선 Raycast·ProjectileService)을 순수 규칙의 입력으로 바꾸고 결과(포신 CFrame·ProjectileService.spawn)를 적용한다.
--
-- [핵심 불변식]
--   - 표적은 살아 있는 괴수뿐이다(인간·차량·더미는 표적이 아니다 — Tag.Monster + MonsterService.isMonster + Humanoid.Health > 0). 발사는 ProjectileService.spawn 으로만, 항상 TargetFactions(= 괴수 진영)를 담는다.
--     그래서 포탑 폭발이 인간·차량 한가운데서 터져도 피해가 없고 포탄은 인간을 통과한다(아군 오사 금지, D-211).
--   - 포탑은 독립 내구도를 가지며 기지의 구조물 HP 합계에는 들어가지 않는다. 반파된 기지(BaseService.getBaseStatus 의 State)의 포탑은 쏘지 않는다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). 없는 서비스는 그 기능만 건너뛴다. Heartbeat 연결은 하나, 연결은 Janitor 로 모아 Init 재호출에도 겹치지 않는다. 대기 금지.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Assets = require(Shared:WaitForChild("Assets"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local Logic = Shared:WaitForChild("Logic")
local AntiAir = require(Logic:WaitForChild("AntiAir"))
local Projectile = require(Logic:WaitForChild("Projectile"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Counters = {
	Turrets: number,
	MissingPads: number,
	Ticks: number,
	DisabledTicks: number,
	Targeted: number,
	LosChecks: number,
	LosBlocked: number,
	Shots: number,
	ShotRejected: { [string]: number },
	CapBlocked: number,
}

type Turret = {
	Base: any,
	Slot: any,
	Pad: PVInstance,
	Health: number,
	RespawnAt: number?,
	Id: string,
	BaseId: string,
	Model: Model,
	Barrel: BasePart?, -- 포신 파트(없으면 포신 회전만 건너뛴다)
	BarrelLocal: CFrame, -- 회전 중심 기준 포신 중심 오프셋(Assets 의 포신 위치, 회전 없음)
	Pivot: Vector3, -- 포신 회전 중심(월드)
	OwnerKey: string, -- ProjectileService 발사자 키 "AntiAir:<포탑 Id>"
	State: AntiAir.TurretState,
	BarrelState: AntiAir.BarrelState?,
	Enabled: boolean,
}

local LOG_TAG = "AntiAir"
local ROOT_PART = "HumanoidRootPart"
local FACTION_MILITARY: string = Names.Faction.Military
local OWNER_KEY_PREFIX = "AntiAir:"

local AntiAirService = {}
AntiAirService.Name = "AntiAirService"
AntiAirService.Priority = 80

local janitor = Janitor.new()
local services: { [string]: any } = {}

local turrets: { Turret } = {} -- 만든 순서(계획 기지·슬롯 순)
local byModel: { [Instance]: Turret } = {}
local builtPlan: any = nil -- 포탑을 만든 계획(Start 의 중복 rebuild 를 건너뛰는 데 쓴다)
local accumulator = 0
local counters: Counters = {
	Turrets = 0,
	MissingPads = 0,
	Ticks = 0,
	DisabledTicks = 0,
	Targeted = 0,
	LosChecks = 0,
	LosBlocked = 0,
	Shots = 0,
	ShotRejected = {},
	CapBlocked = 0,
}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.AntiAir.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function toVec(v: Vector3): AntiAir.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function fromVec(v: AntiAir.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

----------------------------------------------------------------------
-- 공개 조회
----------------------------------------------------------------------

-- 만든 순서의 포탑 목록(복사본). Enabled = 가장 최근 틱에서 쏠 수 있는 상태였는가(아직 틱이 없으면 true).
function AntiAirService.getTurrets(): { { Id: string, BaseId: string, Model: Model, Enabled: boolean, LastShotAt: number? } }
	local list = {}
	for _, turret in turrets do
		table.insert(list, {
			Id = turret.Id,
			BaseId = turret.BaseId,
			Model = turret.Model,
			Enabled = turret.Enabled,
			LastShotAt = turret.State.LastShotAt,
		})
	end
	return list
end

function AntiAirService.getCounters(): Counters
	local snapshot = table.clone(counters)
	snapshot.ShotRejected = table.clone(counters.ShotRejected)
	return snapshot
end

----------------------------------------------------------------------
-- 포탑 만들기(맵 준비 때)
----------------------------------------------------------------------

-- Workspace.AntiAirTurrets 폴더(없으면 만든다). Workspace.Map 밖이라 맵 재생성(MapBuilder.clear)에 지워지지 않는다.
local function turretFolder(): Instance
	local folder = workspace:FindFirstChild(Names.Folder.AntiAir)
	if folder == nil then
		local created = Instance.new("Folder")
		created.Name = Names.Folder.AntiAir
		created.Parent = workspace
		folder = created
	end
	return folder :: Instance
end

local function clearTurrets()
	local folder = workspace:FindFirstChild(Names.Folder.AntiAir)
	if folder ~= nil then
		folder:ClearAllChildren()
	end
	turrets = {}
	table.clear(byModel)
	builtPlan = nil
	counters.Turrets = 0
end

-- 모든 파트를 앵커하고 포신에 붙은 WeldConstraint 를 지운다(포신만 따로 돌린다).
local function detachBarrel(model: Model, barrel: BasePart)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("WeldConstraint") then
			local weld = descendant :: WeldConstraint
			if weld.Part0 == barrel or weld.Part1 == barrel then
				weld:Destroy()
			end
		end
	end
end

-- 패드 인스턴스(플레이스홀더 단일 Part 또는 실제 Model 로 교체된 것)의 (수평 기준 위치, 윗면 y).
-- Part: 위치 = 피벗, 윗면 = 피벗 y + Assets 의 패드 높이 / 2(플레이스홀더 규약). Model: 위치 = GetPivot().Position, 윗면 = GetBoundingBox 의 윗면(실제 모델 크기를 따른다).
local function padPlacement(pad: PVInstance): (Vector3, number)
	local position = pad:GetPivot().Position
	if pad:IsA("Model") then
		local boxCFrame, boxSize = (pad :: Model):GetBoundingBox()
		return position, boxCFrame.Position.Y + boxSize.Y / 2
	end
	return position, position.Y + Assets.get("MapPad_AntiAir").Size[2] / 2
end

local function buildTurret(base: any, slot: any, pad: PVInstance, folder: Instance): Turret?
	local cfg = Config.AntiAir
	local spec = Assets.get(cfg.Turret.AssetId)
	local model = ModelFactory.create(cfg.Turret.AssetId)
	model.Name = slot.Id
	model:SetAttribute(Names.Attr.BaseId, base.Id)
	model:SetAttribute(Names.Attr.PadId, slot.Id)

	-- 받침 중심 y = 패드 윗면 + 받침 높이 / 2, 방향 = 슬롯 Yaw
	local padPosition, padTop = padPlacement(pad)
	local bodyCenter = Vector3.new(padPosition.X, padTop + spec.Size[2] / 2, padPosition.Z)
	local frame = CFrame.new(bodyCenter) * CFrame.Angles(0, math.rad(slot.Yaw), 0)
	model:PivotTo(frame)

	-- 회전 중심 = 받침 중심 + PivotOffset(받침 방향 기준)
	local offset = cfg.Turret.PivotOffset
	local pivotFrame = frame * CFrame.new(offset[1], offset[2], offset[3])
	local barrelInstance = model:FindFirstChild("Barrel", true)
	local barrel: BasePart? = nil
	local barrelLocal = CFrame.new()
	if barrelInstance ~= nil and barrelInstance:IsA("BasePart") then
		barrel = barrelInstance :: BasePart
		barrelLocal = pivotFrame:ToObjectSpace((barrel :: BasePart).CFrame)
		detachBarrel(model, barrel :: BasePart)
	else
		Log.warn(LOG_TAG, "포탑 %s 에 Barrel 파트가 없다(포신 회전 없이 쏜다)", slot.Id)
	end
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			(descendant :: BasePart).Anchored = true
		end
	end
	CollectionService:AddTag(model, Names.Tag.AntiAirTurret)
	model:SetAttribute(Names.Attr.AntiAirHealth, cfg.Turret.Health)
	model:SetAttribute(Names.Attr.AntiAirMaxHealth, cfg.Turret.Health)
	model:SetAttribute(Names.Attr.Faction, FACTION_MILITARY)
	local turret: Turret = {
		Base = base,
		Slot = slot,
		Pad = pad,
		Health = cfg.Turret.Health,
		Id = slot.Id,
		BaseId = base.Id,
		Model = model,
		Barrel = barrel,
		BarrelLocal = barrelLocal,
		Pivot = pivotFrame.Position,
		OwnerKey = OWNER_KEY_PREFIX .. slot.Id,
		State = {},
		BarrelState = nil,
		Enabled = true,
	}
	byModel[model] = turret
	model.Parent = folder
	return turret
end

function AntiAirService.getTurretOf(instance: Instance): Model?
	local current: Instance? = instance
	while current and current ~= workspace do
		local turret = byModel[current]
		if turret then
			return turret.Model
		end
		current = current.Parent
	end
	return nil
end

function AntiAirService.canDamage(model: Instance, faction: string?): boolean
	local turret = byModel[model]
	return turret ~= nil and turret.Health > 0 and faction ~= nil and faction ~= FACTION_MILITARY
end

function AntiAirService.damage(model: Instance, faction: string?, amount: number): (number, boolean)
	local turret = byModel[model]
	if turret == nil or not AntiAirService.canDamage(model, faction) or not (amount > 0 and amount < math.huge) then
		return 0, false
	end
	local effective = math.min(amount, turret.Health)
	turret.Health -= effective
	turret.Model:SetAttribute(Names.Attr.AntiAirHealth, turret.Health)
	if turret.Health == 0 then
		byModel[model] = nil
		turret.Enabled = false
		turret.RespawnAt = serverNow() + Config.AntiAir.Turret.RespawnSeconds
		turret.Model:Destroy()
		counters.Turrets -= 1
		return effective, true
	end
	return effective, false
end

local function respawn(index: number, turret: Turret)
	if turret.Pad.Parent == nil then
		return
	end
	local rebuilt = buildTurret(turret.Base, turret.Slot, turret.Pad, turretFolder())
	if rebuilt then
		turrets[index] = rebuilt
		counters.Turrets += 1
	end
end

local function onBaseRebuilt(baseId: string)
	for index, turret in turrets do
		if turret.BaseId == baseId then
			if turret.RespawnAt then
				respawn(index, turret)
			else
				turret.Health = Config.AntiAir.Turret.Health
				turret.Model:SetAttribute(Names.Attr.AntiAirHealth, turret.Health)
			end
		end
	end
end

-- 계획의 방공 자리마다 포탑을 만든다(이전 포탑은 지운다). force = false(Start)면 같은 계획으로 이미 만들었을 때 건너뛴다(멱등).
-- force = true(MapService.Ready)면 맵이 다시 만들어진 것이므로 새 패드 인스턴스 위에 새로 만든다.
local function rebuildTurrets(force: boolean)
	local mapService = services.MapService
	if mapService == nil then
		return
	end
	local plan: any = mapService.getPlan()
	if plan == nil or type(plan.Bases) ~= "table" then
		return
	end
	if not force and builtPlan == plan then
		return
	end
	clearTurrets()
	local folder = turretFolder()

	-- 방공 패드 색인(Tag.BasePad + Attr.PadId)
	-- 단일 Part(플레이스홀더)와 Model(실제 모델 교체, D-006) 둘 다 받는다(PVInstance). 위치를 읽을 수 없는 종류는 MissingPads 와 구분되는 경고를 남긴다.
	local padById: { [string]: PVInstance } = {}
	for _, instance in CollectionService:GetTagged(Names.Tag.BasePad) do
		local id = instance:GetAttribute(Names.Attr.PadId)
		if type(id) ~= "string" then
			continue
		end
		if instance:IsA("PVInstance") then
			padById[id] = instance :: PVInstance
		else
			Log.warn(
				LOG_TAG,
				"방공 패드 %s 는 Part·Model 이 아니라(%s) 위치를 읽을 수 없다",
				id,
				instance.ClassName
			)
		end
	end

	builtPlan = plan
	for _, base in plan.Bases do
		for _, slot in base.AntiAirSlots or {} do
			local pad = padById[slot.Id]
			if pad == nil then
				counters.MissingPads += 1
				Log.warn(
					LOG_TAG,
					"방공 패드를 찾지 못했다: %s (그 자리는 건너뛴다)",
					tostring(slot.Id)
				)
				continue
			end
			local turret = buildTurret(base, slot, pad, folder)
			if turret ~= nil then
				table.insert(turrets, turret)
			end
		end
	end
	counters.Turrets = #turrets
	verbose("포탑 %d 대 생성(패드 없음 %d)", #turrets, counters.MissingPads)
end

----------------------------------------------------------------------
-- 틱: 표적 후보 → 켜짐 → 표적 선택(가시선) → 조준 → 포신 → 발사
----------------------------------------------------------------------

-- 살아 있는 괴수 후보를 한 번 모은다. modelOf 로 후보 → Model 을 되짚는다(가시선 Raycast 의 제외 목록).
local function collectCandidates(): ({ AntiAir.Candidate }, { [AntiAir.Candidate]: Model })
	local candidates: { AntiAir.Candidate } = {}
	local modelOf: { [AntiAir.Candidate]: Model } = {}
	local monsterService = services.MonsterService
	for _, instance in CollectionService:GetTagged(Names.Tag.Monster) do
		if not instance:IsA("Model") then
			continue
		end
		if monsterService ~= nil and monsterService.isMonster(instance) ~= true then
			continue
		end
		local model = instance :: Model
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = model:FindFirstChild(ROOT_PART) or model.PrimaryPart
		if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
			continue
		end
		local part = root :: BasePart
		local velocity = part.AssemblyLinearVelocity
		local candidate: AntiAir.Candidate = {
			Id = model.Name,
			Position = toVec(part.Position),
			Velocity = if velocity ~= nil then toVec(velocity) else { x = 0, y = 0, z = 0 },
			Alive = true,
			IsMonster = true,
		}
		table.insert(candidates, candidate)
		modelOf[candidate] = model
	end
	return candidates, modelOf
end

-- 포탄이 통과하는 가림막인가: Humanoid 를 가진 캐릭터(군인·민간인·다른 괴수)와 등록된 차량. 포탄은 TargetFactions 때문에 인간·차량을 통과하고(D-211)
-- 다른 괴수는 맞히면 그만이라, 어느 쪽이든 쏴도 되는 길이다. 그 Model 을 돌려준다(아니면 nil = 세계 파트: 지형·건물·이웃 포탑·구조물).
local function passThroughModelOf(hit: Instance): Model?
	local current: Instance? = hit
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") and current:FindFirstChildOfClass("Humanoid") ~= nil then
			return current :: Model
		end
		current = current.Parent
	end
	local vehicleService = services.VehicleService
	if vehicleService ~= nil then
		return vehicleService.getVehicleOf(hit)
	end
	return nil
end

-- 포신 끝(회전 중심에서 표적 방향으로 MuzzleLength)에서 표적 위치까지 막는 것이 없으면 가시. 포탑 자신과 그 표적 괴수는 무시한다.
-- 가시선 판정은 실제 포탄 경로(ProjectileService.castSegment)와 같아야 한다: 인간·차량은 포탄이 통과하므로 맞아도 그 Model 을 제외하고 다시 쏜다
-- (한 판정에서 Config.Projectile.Collision.MaxPassThrough 회까지 — 포탄의 통과 상한과 같다). 세계 파트만 가림막이다.
local function hasLineOfSight(turret: Turret, candidate: AntiAir.Candidate, target: Model): boolean
	local pivot = turret.Pivot
	local goal = fromVec(candidate.Position)
	local toGoal = goal - pivot
	local distance = toGoal.Magnitude
	local muzzleLength = Config.AntiAir.Weapon.MuzzleLength
	local muzzle = if distance > muzzleLength then pivot + toGoal * (muzzleLength / distance) else pivot
	local excluded: { Instance } = { turret.Model, target }
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded
	params.IgnoreWater = Config.Projectile.Collision.IgnoreWater
	local passes = 0
	while true do
		local result = workspace:Raycast(muzzle, goal - muzzle, params)
		if result == nil then
			return true
		end
		local passable = if passes < Config.Projectile.Collision.MaxPassThrough
			then passThroughModelOf(result.Instance)
			else nil
		if passable == nil then
			counters.LosBlocked += 1
			return false
		end
		passes += 1
		table.insert(excluded, passable)
		params.FilterDescendantsInstances = excluded -- 속성은 복사본을 돌려주므로 다시 대입해야 적용된다
	end
end

-- 모든 포탑이 지금 날려 둔 AntiAir 포탄 수(합계 상한 검사용)
local function totalLive(projectileService: any): number
	local total = 0
	for _, turret in turrets do
		total += projectileService.getLiveCount(turret.OwnerKey)
	end
	return total
end

local function tickTurret(
	turret: Turret,
	now: number,
	candidates: { AntiAir.Candidate },
	modelOf: { [AntiAir.Candidate]: Model },
	liveTotal: number
): number
	local cfg = Config.AntiAir
	local baseService = services.BaseService
	local baseStatus = if baseService ~= nil then baseService.getBaseStatus(turret.BaseId) else nil
	local baseState: string? = if baseStatus ~= nil then baseStatus.State else nil
	local enabled = AntiAir.isEnabled(cfg, baseState, Config.Debug.AntiAir.Disabled)
	turret.Enabled = enabled
	if not enabled then
		counters.DisabledTicks += 1
		return liveTotal
	end

	local target, checks = AntiAir.pickTarget(cfg.Targeting, toVec(turret.Pivot), candidates, function(candidate)
		return hasLineOfSight(turret, candidate, modelOf[candidate])
	end)
	counters.LosChecks += checks
	if target == nil then
		return liveTotal
	end
	counters.Targeted += 1

	local aim = AntiAir.aim(
		cfg.Weapon,
		{ launchDirection = Projectile.launchDirection },
		toVec(turret.Pivot),
		{ Position = target.Position, Velocity = target.Velocity }
	)
	if aim == nil or not aim.Reachable then
		return liveTotal -- 닿을 수 없는 표적은 쏘지도 돌리지도 않는다
	end

	-- 발사 가능 여부를 먼저 보고(발사 직전이면 포신을 항상 맞춰 쓴다) 포신을 갱신한다
	local projectileService = services.ProjectileService
	local canFire, fireCode = false, AntiAir.Code.Ok
	if projectileService ~= nil then
		canFire, fireCode =
			AntiAir.canFire(cfg.Weapon, turret.State, now, projectileService.getLiveCount(turret.OwnerKey), liveTotal)
	end
	local barrelState, write = AntiAir.barrelUpdate(cfg.Barrel, turret.BarrelState, aim.Yaw, aim.Pitch, now, canFire)
	turret.BarrelState = barrelState
	local barrel = turret.Barrel
	if write and barrel ~= nil then
		barrel.CFrame = CFrame.new(turret.Pivot)
			* CFrame.Angles(0, math.rad(aim.Yaw), 0)
			* CFrame.Angles(math.rad(aim.Pitch), 0, 0)
			* turret.BarrelLocal
	end

	if projectileService == nil then
		return liveTotal
	end
	if not canFire then
		if fireCode == AntiAir.Code.TurretCap or fireCode == AntiAir.Code.TotalCap then
			counters.CapBlocked += 1 -- 마지막 발사 시각은 그대로 둔다(다음 틱에 다시 시도)
		end
		return liveTotal
	end

	local spec = AntiAir.spawnSpec(cfg, aim)
	local id, code = projectileService.spawn({
		AttackerFaction = FACTION_MILITARY,
		OwnerKey = turret.OwnerKey,
		WeaponId = spec.WeaponId,
		Kind = spec.Kind,
		Origin = fromVec(spec.Origin),
		Velocity = fromVec(spec.Velocity),
		Gravity = spec.Gravity,
		Lifetime = spec.Lifetime,
		MaxRange = spec.MaxRange,
		Explosion = spec.Explosion,
		TargetFactions = spec.TargetFactions,
		IgnoreInstances = { turret.Model },
	})
	if id == nil then
		counters.ShotRejected[code] = (counters.ShotRejected[code] or 0) + 1
		verbose("포탑 %s 발사 거절: %s", turret.Id, tostring(code))
		return liveTotal
	end
	turret.State = AntiAir.markFired(turret.State, now)
	counters.Shots += 1
	verbose(
		"포탑 %s 발사 → %s (거리 %.0f)",
		turret.Id,
		target.Id,
		(fromVec(target.Position) - turret.Pivot).Magnitude
	)
	return liveTotal + 1
end

local function tick()
	counters.Ticks += 1
	if #turrets == 0 then
		return
	end
	local now = serverNow()
	local candidates, modelOf = collectCandidates()
	local projectileService = services.ProjectileService
	local liveTotal = if projectileService ~= nil then totalLive(projectileService) else 0
	for index, turret in turrets do
		local at = turret.RespawnAt
		if at ~= nil then
			if now >= at then
				respawn(index, turret)
			end
		else
			liveTotal = tickTurret(turret, now, candidates, modelOf, liveTotal)
		end
	end
end

local function onHeartbeat(deltaTime: number)
	accumulator += deltaTime
	local interval = Config.AntiAir.TickInterval
	if accumulator < interval then
		return
	end
	accumulator = accumulator % interval
	tick()
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function AntiAirService.Init(ctx: Context)
	services = ctx.Services
	janitor:Cleanup()
	accumulator = 0
	local mapService = services.MapService
	if mapService ~= nil and mapService.Ready ~= nil then
		janitor:Add(mapService.Ready:Connect(function(ok: any)
			if ok == true then
				rebuildTurrets(true) -- 맵이 (다시) 만들어졌다: 새 포탑
			else
				clearTurrets()
			end
		end))
	end
	local base = services.BaseService
	if base ~= nil and base.BaseRebuilt ~= nil then
		janitor:Add(base.BaseRebuilt:Connect(onBaseRebuilt))
	end
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
end

function AntiAirService.Start(_ctx: Context?)
	local mapService = services.MapService
	if mapService ~= nil and mapService.isReady() then
		rebuildTurrets(false)
	end
end

return AntiAirService
