--!strict
-- [Roblox · 클라이언트] 투사체·폭발 표시 컨트롤러 (Priority 70). 계약: docs/stages/stage-6b.md §3.7·§6, 결정 D-150.
-- 사양: "서버 권한: 데미지는 서버에서만 확정" — 이 컨트롤러는 표시만 한다(피해·폭발·충돌은 서버가 정한다). 서버가 보낸 Projectile.Spawned/Ended 를 받아 같은 해석식(Logic/Projectile.positionAt)으로 회색 파트를 움직이고,
--   Ended 의 위치·반경으로 폭발 구를 낸다. 발사자 본인은 Spawned 를 받지 않고 VehicleWeaponController 가 부르는 spawnLocal 로 즉시 표시하며, 그 투사체는 Ended 의 FireSeq 로 짝을 지어 지운다.
-- 하는 일: Spawned 수신(형식 검증 → 파트 생성 → 매 프레임 서버 시각 기준 위치) · Ended 수신(투사체 삭제 + 폭발 구) · 상한(MaxLiveProjectiles)·수명(Lifetime + EndGraceSeconds)으로 정리.
-- 하지 않는 일: 충돌·피해·소리. 서버 값은 믿지 않고 모양만 확인한다(비정상이면 버린다).
-- 수명주기: Init 에서 Ui/ProjectileFx(폴더 Workspace/ProjectileFx)·Janitor 를 만들고(Heartbeat 는 투사체·폭발이 있을 때만 연결), Start 에서 Net.onClientEvent 두 개를 연결한다(Init 대기 금지).
-- 공개: spawnLocal(info) · getFx() · getLiveCount() (시험·점검용 읽기 전용 포함).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Projectile = require(Shared:WaitForChild("Logic"):WaitForChild("Projectile"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local ProjectileFx = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("ProjectileFx"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 살아 있는 투사체 표시 하나
type Live = {
	Order: number, -- 만든 순서(상한일 때 가장 오래된 것을 찾는다)
	Id: number?, -- 서버 투사체 Id(서버가 보낸 것)
	Seq: number?, -- 발사 번호(발사자 로컬 투사체)
	WeaponId: string,
	Spec: Projectile.Spec,
	StartTime: number, -- 궤적 시작 서버 시각(서버가 보낸 것 = ServerTime, 로컬 = 만든 시각)
	FlightTime: number, -- 실제 날아가는 시간(수명·사거리 안, 이 뒤에는 끝 위치에 머문다)
	ExpireAt: number, -- 이 서버 시각이 지나면 Ended 를 못 받아도 지운다(StartTime + Lifetime + EndGraceSeconds)
	Handle: BasePart,
}

type State = {
	janitor: Janitor.Janitor,
	config: any,
	limits: any, -- Config.Projectile.Limits(비정상 값 거르기)
	client: any, -- Config.Projectile.Client
	effectCap: (base: number) -> number, -- 12단계: 기본 상한 → 품질 배율을 곱한 상한(QualityController 가 없으면 그대로)
	weapons: any, -- Config.VehicleWeapons
	fx: ProjectileFx.Fx,
	live: { [Live]: boolean },
	byId: { [number]: Live },
	bySeq: { [number]: Live },
	count: number,
	order: number, -- 마지막으로 준 만든 순서
	heartbeat: RBXScriptConnection?,
	destroyed: boolean,
}

local LOG_TAG = "Projectile"
local MAX_WEAPON_ID_LENGTH = 64 -- 서버 SpawnRequest.WeaponId 규칙(1~64 자)과 같다

local state: State? = nil

----------------------------------------------------------------------
-- 읽기·검증 도우미
----------------------------------------------------------------------

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function toVec(v: Vector3): Projectile.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function requiredNumber(section: any, key: string, minimum: number, label: string): number
	local value = section[key]
	assert(
		Validate.number(value, minimum),
		"ProjectileController: "
			.. label
			.. "."
			.. key
			.. " 는 "
			.. tostring(minimum)
			.. " 이상의 숫자여야 한다"
	)
	return value :: number
end

-- 서버가 보낸 투사체 정의가 표시할 만한 모양인가(비정상이면 false). 서버 상한(Config.Projectile.Limits)을 넘는 값도 버린다.
local function validShape(s: State, weaponId: any, origin: any, velocity: any, gravity: any, lifetime: any): boolean
	if not Validate.string(weaponId, MAX_WEAPON_ID_LENGTH, 1) then
		return false
	end
	if not Validate.vector3(origin) or not Validate.vector3(velocity) then
		return false
	end
	local limits = s.limits
	local o, v = origin :: Vector3, velocity :: Vector3
	for _, component in { o.X, o.Y, o.Z } do
		if math.abs(component) > limits.MaxCoordinate then
			return false
		end
	end
	local speed = v.Magnitude
	if not (speed > 0) or speed > limits.MaxSpeed then
		return false
	end
	return Validate.number(gravity, 0, limits.MaxGravity)
		and Validate.number(lifetime, 0, limits.MaxLifetime)
		and (lifetime :: number) > 0
end

-- 무기 설정에서 사거리를 읽는다(차량 무기 Projectile.MaxRange, 투사체로 쏘는 휴대 무기 min(Range, Config.Combat.MaxRange) — D-398 휴대용 로켓 발사기. 모르는 무기는 서버 상한)
local function rangeOf(s: State, weaponId: string): number
	local cfg: any = s.weapons[weaponId]
	if type(cfg) == "table" and type(cfg.Projectile) == "table" and Validate.number(cfg.Projectile.MaxRange, 0) then
		return cfg.Projectile.MaxRange
	end
	local handheld: any = if type(s.config.Weapons) == "table" then s.config.Weapons[weaponId] else nil
	local combat: any = s.config.Combat
	if
		type(handheld) == "table"
		and type(handheld.Projectile) == "table"
		and Validate.number(handheld.Range, 0)
		and type(combat) == "table"
		and Validate.number(combat.MaxRange, 0)
	then
		return math.min(handheld.Range, combat.MaxRange)
	end
	return s.limits.MaxRange
end

----------------------------------------------------------------------
-- 표시 관리
----------------------------------------------------------------------

local function stopHeartbeat(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		s.heartbeat = nil
		connection:Disconnect()
	end
end

local function forget(s: State, entry: Live)
	if s.live[entry] == nil then
		return
	end
	s.live[entry] = nil
	s.count -= 1
	if entry.Id ~= nil and s.byId[entry.Id] == entry then
		s.byId[entry.Id] = nil
	end
	if entry.Seq ~= nil and s.bySeq[entry.Seq] == entry then
		s.bySeq[entry.Seq] = nil
	end
	s.fx:Remove(entry.Handle)
end

-- 가장 오래 산 표시를 지운다(상한 대응)
local function evictOldest(s: State)
	local oldest: Live? = nil
	for entry in s.live do
		if oldest == nil or entry.Order < oldest.Order then
			oldest = entry
		end
	end
	if oldest ~= nil then
		forget(s, oldest)
	end
end

-- 투사체 하나의 지금 자리를 파트에 적용한다(서버 시각 기준, 음수 경과는 원점)
local function place(s: State, entry: Live, now: number)
	local elapsed = math.min(math.max(0, now - entry.StartTime), entry.FlightTime)
	local position = Projectile.positionAt(entry.Spec, elapsed)
	local velocity = Projectile.velocityAt(entry.Spec, elapsed)
	local here = Vector3.new(position.x, position.y, position.z)
	local ahead = Vector3.new(velocity.x, velocity.y, velocity.z)
	local cframe = CFrame.new(here)
	if ahead.Magnitude > 0 then
		cframe = CFrame.lookAt(here, here + ahead)
	end
	s.fx:Move(entry.Handle, cframe)
end

-- 투사체·폭발이 있는 동안만 Heartbeat 하나를 둔다.
local function syncHeartbeat(s: State)
	local needed = not s.destroyed and (s.count > 0 or s.fx:LiveExplosions() > 0 or s.fx:LingeringSmoke() > 0)
	if needed and s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			if s.destroyed then
				return
			end
			local now = serverNow()
			for entry in table.clone(s.live) do
				if now >= entry.ExpireAt then
					forget(s, entry) -- Ended 를 못 받은 투사체(서버가 퇴장 정리 등으로 조용히 지웠다)
				else
					place(s, entry, now)
				end
			end
			s.fx:Step(dt)
			syncHeartbeat(s)
		end)
	elseif not needed and s.heartbeat ~= nil then
		stopHeartbeat(s)
	end
end

-- 투사체 표시를 하나 등록한다. 같은 Id·Seq 가 이미 있으면 그것을 지우고 바꾼다.
local function register(
	s: State,
	weaponId: string,
	origin: Vector3,
	velocity: Vector3,
	gravity: number,
	lifetime: number,
	startTime: number,
	id: number?,
	seq: number?
)
	local sameId = if id ~= nil then s.byId[id] else nil
	if sameId ~= nil then
		forget(s, sameId)
	end
	local sameSeq = if seq ~= nil then s.bySeq[seq] else nil
	if sameSeq ~= nil then
		forget(s, sameSeq)
	end
	local cap = math.max(1, s.effectCap(s.client.MaxLiveProjectiles)) -- 품질 프리셋 배율(사용 시점마다)
	while s.count >= cap and s.count > 0 do
		evictOldest(s)
	end
	local spec: Projectile.Spec = {
		Origin = toVec(origin),
		Velocity = toVec(velocity),
		Gravity = gravity,
		Lifetime = lifetime,
		MaxRange = rangeOf(s, weaponId),
		Explosion = { Radius = 0, FullRadius = 0, EdgeRatio = 0, Damage = 0 }, -- 표시에는 쓰지 않는다(폭발 모양은 Ended 의 반경)
	}
	s.order += 1
	local entry: Live = {
		Order = s.order,
		Id = id,
		Seq = seq,
		WeaponId = weaponId,
		Spec = spec,
		StartTime = startTime,
		FlightTime = Projectile.flightTime(spec),
		ExpireAt = startTime + lifetime + s.client.EndGraceSeconds,
		Handle = s.fx:Spawn(weaponId),
	}
	s.live[entry] = true
	s.count += 1
	if id ~= nil then
		s.byId[id] = entry
	end
	if seq ~= nil then
		s.bySeq[seq] = entry
	end
	place(s, entry, serverNow())
	syncHeartbeat(s)
end

----------------------------------------------------------------------
-- 서버 이벤트
----------------------------------------------------------------------

-- Projectile.Spawned = { Id, WeaponId, Origin, Velocity, Gravity, Lifetime, ServerTime }
local function onSpawned(s: State, payload: any)
	if s.destroyed then
		return
	end
	if
		type(payload) ~= "table"
		or not Validate.integer(payload.Id, 0)
		or not Validate.finite(payload.ServerTime)
		or not validShape(s, payload.WeaponId, payload.Origin, payload.Velocity, payload.Gravity, payload.Lifetime)
	then
		Log.warn(LOG_TAG, "형식이 이상한 Projectile.Spawned 를 버렸다")
		return
	end
	local entry = if payload.Update == true then s.byId[payload.Id] else nil
	if entry ~= nil then
		entry.Spec.Origin = toVec(payload.Origin)
		entry.Spec.Velocity = toVec(payload.Velocity)
		entry.Spec.Lifetime = payload.Lifetime
		entry.StartTime = payload.ServerTime
		entry.FlightTime = payload.Lifetime
		entry.ExpireAt = payload.ServerTime + payload.Lifetime + s.client.EndGraceSeconds
		place(s, entry, serverNow())
		return
	end
	register(
		s,
		payload.WeaponId,
		payload.Origin,
		payload.Velocity,
		payload.Gravity,
		payload.Lifetime,
		payload.ServerTime,
		payload.Id,
		nil
	)
end

-- Projectile.Ended = { Id, Position, Radius, WeaponId, FireSeq? }
local function onEnded(s: State, payload: any)
	if s.destroyed then
		return
	end
	if
		type(payload) ~= "table"
		or not Validate.integer(payload.Id, 0)
		or not Validate.vector3(payload.Position)
		or not Validate.number(payload.Radius, 0, s.limits.MaxExplosionRadius)
		or (payload.Radius :: number) <= 0
		or not Validate.string(payload.WeaponId, MAX_WEAPON_ID_LENGTH, 1)
		or (payload.FireSeq ~= nil and not Validate.integer(payload.FireSeq, 0))
	then
		Log.warn(LOG_TAG, "형식이 이상한 Projectile.Ended 를 버렸다")
		return
	end
	-- 짝: 서버 Id 로 받은 투사체 → 없으면(발사자 본인) FireSeq 로 로컬 투사체. 다른 사람의 FireSeq 와 번호가 겹쳐도 무기가 다르면 건드리지 않는다.
	local entry = s.byId[payload.Id]
	if entry == nil and payload.FireSeq ~= nil then
		local local_ = s.bySeq[payload.FireSeq]
		if local_ ~= nil and local_.WeaponId == payload.WeaponId then
			entry = local_
		end
	end
	if entry ~= nil then
		forget(s, entry)
	end
	-- 짝이 없어도(스트리밍·늦은 도착) 폭발은 낸다
	s.fx:Explode(payload.Position, payload.Radius)
	syncHeartbeat(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopHeartbeat(s)
	table.clear(s.live)
	table.clear(s.byId)
	table.clear(s.bySeq)
	s.count = 0
	s.janitor:Cleanup()
	if state == s then
		state = nil
	end
end

local ProjectileController = {
	Name = "ProjectileController",
	Priority = 70,
}

function ProjectileController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "ProjectileController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local projectileConfig: any = config.Projectile
	assert(
		type(projectileConfig) == "table"
			and type(projectileConfig.Client) == "table"
			and type(projectileConfig.Limits) == "table",
		"ProjectileController: Config.Projectile.Client·Limits 가 없다"
	)
	local client: any = projectileConfig.Client
	local limits: any = projectileConfig.Limits
	requiredNumber(client, "MaxLiveProjectiles", 1, "Config.Projectile.Client")
	requiredNumber(client, "EndGraceSeconds", 0, "Config.Projectile.Client")
	for _, key in { "MaxSpeed", "MaxGravity", "MaxLifetime", "MaxRange", "MaxExplosionRadius", "MaxCoordinate" } do
		requiredNumber(limits, key, 0, "Config.Projectile.Limits")
	end

	local janitor = Janitor.new()
	local controllers = ctx.Controllers
	local function effectCap(base: number): number
		local quality: any = if controllers ~= nil then controllers.QualityController else nil
		-- Init 실패·teardown 뒤(state == nil)에는 getEffectCap 이 assert 로 터지므로 준비 여부를 먼저 본다
		if quality ~= nil and (quality.isReady == nil or quality.isReady()) then
			return quality.getEffectCap(base)
		end
		return base
	end
	local fx = ProjectileFx.new({ Config = config, EffectCap = effectCap })
	janitor:Add(fx)
	local s: State = {
		janitor = janitor,
		config = config,
		limits = limits,
		client = client,
		effectCap = effectCap,
		weapons = config.VehicleWeapons,
		fx = fx,
		live = {},
		byId = {},
		bySeq = {},
		count = 0,
		order = 0,
		heartbeat = nil,
		destroyed = false,
	}
	state = s
	janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
end

function ProjectileController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	-- 서버 이벤트(Net.* 는 클라이언트에서 리모트가 나타날 때까지 대기하므로 Init 이 아니라 Start 에서 연결한다)
	s.janitor:Add(Net.onClientEvent(Names.Remote.ProjectileSpawned, function(payload: any)
		onSpawned(s, payload)
	end))
	s.janitor:Add(Net.onClientEvent(Names.Remote.ProjectileEnded, function(payload: any)
		onEnded(s, payload)
	end))
end

-- 발사자 본인의 로컬 즉시 표시(서버는 발사자에게 Spawned 를 보내지 않는다). Seq = Vehicle.Fire 의 seq — 나중에 Ended 의 FireSeq 로 지운다.
-- 비정상 값은 무시한다. 반환 = 표시했는가.
function ProjectileController.spawnLocal(info: {
	Seq: number,
	WeaponId: string,
	Origin: Vector3,
	Velocity: Vector3,
	Gravity: number,
	Lifetime: number,
}): boolean
	local s = state
	if s == nil or s.destroyed or type(info) ~= "table" then
		return false
	end
	if
		not Validate.integer(info.Seq, 1)
		or not validShape(s, info.WeaponId, info.Origin, info.Velocity, info.Gravity, info.Lifetime)
	then
		return false
	end
	register(s, info.WeaponId, info.Origin, info.Velocity, info.Gravity, info.Lifetime, serverNow(), nil, info.Seq)
	return true
end

-- 시험·점검용 읽기 전용 접근
function ProjectileController.getFx(): ProjectileFx.Fx?
	local s = state
	return if s ~= nil then s.fx else nil
end

function ProjectileController.getLiveCount(): number
	local s = state
	return if s ~= nil then s.count else 0
end

return ProjectileController
