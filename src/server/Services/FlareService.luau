--!strict
-- [서버 서비스 · Priority 79] FlareService: 전투기·폭격기 플레어(D-394). 설정 Config.Flare, 순수 규칙 Logic/Flare.
--
-- 이 파일은 얇은 연결부다. 개수·재사용 대기·미사일 고르기·확률은 순수 모듈 Logic/Flare 가 하고, 여기는 Roblox 사실(좌석·운전자·진영·위치·투사체 기록·리모트)을 그 입력으로 바꿔 결과를 적용한다.
--
-- [핵심 불변식]
--   - 클라이언트는 인자 없이 '쏴라'(Flare.Launch)만 보낸다. 누가 쏠 수 있는지(살아 있는 군인 운전자·고정익 전투기/폭격기)·남은 개수·재사용 대기·쫓는 미사일·확률·플레어 위치는 전부 서버가 정한다.
--   - 개수는 차량 Model 한 대에 붙는다(운전자가 바뀌어도 유지, 차량이 사라지면 함께 사라진다). 새로 소환·재소환된 기체는 새 Model 이라 가득 차고, FlareService.refill 이 재보급 창구다.
--     (이 게임에는 탄약 재보급 지점이 따로 없다 — 차량 무기 탄약도 차량 한 대에 붙고 재소환 때만 채워진다. 같은 규칙을 따른다.)
--   - 효과: 쏜 기체(Model)나 그 탑승자 캐릭터를 Guidance.Target 으로 쫓는 유도 투사체 중 Effect.Radius 안의 것마다 BreakChance 로 한 번 굴려, 통과하면 ProjectileService.diverge 로 추적을 끊고 플레어 지점으로 보낸다.
--     지금 게임에는 항공기를 쫓는 유도 미사일을 쏘는 무기가 없다(군 유도 미사일은 괴수만 쫓는다) — 그런 무기가 생기면 이 경로가 그대로 작동한다(시험은 직접 만든 추적탄으로 확인).
--   - 서버 → 클라이언트 연출(Flare.Launched)은 표시 전용이다(기체 주변 Fx.Radius 안 플레이어 + 쏜 본인).
--   - 서비스끼리 require 하지 않는다(ctx.Services). 핸들러는 한 동기 구간이고 yield 가 없다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Flare = require(Shared:WaitForChild("Logic"):WaitForChild("Flare"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

local FlareService = {}
FlareService.Name = "FlareService"
FlareService.Priority = 79

-- 플레어 발사 확정 뒤: :Connect(function(player: Player, vehicle: Model, brokenCount: number) end)
FlareService.Launched = Signal.new()

local LOG_TAG = "Flare"
local PHASE_ALIVE = "Alive"
local ROLE_DRIVER = "Driver"
local ROOT_PART = "HumanoidRootPart"

local REJECT_NOT_DRIVER = "NotDriver" -- 운전석에 앉은 항공기 운전자가 아니다(걷는 중·승객석·지상 차량·함선 포함)
local REJECT_NOT_ALIVE = "NotAlive" -- 죽었거나 진영·스폰 단계가 살아 있는 군인이 아니거나 기체가 파괴됐다
local REJECT_FACTION = "WrongFaction" -- 군 진영이 아니다
local REJECT_UNSUPPORTED = "Unsupported" -- 전투기·폭격기가 아니다(헬기·초계기 등)
local REJECT_DISABLED = "Disabled" -- 기체가 괴수 EMP 로 멈춰 있다
local REJECT_NOT_READY = "NotReady" -- 차체 파트가 없다

local states: { [Model]: Flare.State } = {}
local lastLogAt: { [Player]: { [string]: number } } = {}
local counters = {
	Launches = 0,
	Rejected = {} :: { [string]: number },
	Rolled = 0,
	Broken = 0,
	Kept = 0,
	Notified = 0,
}
local janitor = Janitor.new()
local services: { [string]: any } = {}
local random: () -> number = function()
	return 0
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function toVec(v: Vector3): Flare.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function fromVec(v: Flare.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

function FlareService.getCounters(): {
	Launches: number,
	Rejected: { [string]: number },
	Rolled: number,
	Broken: number,
	Kept: number,
	Notified: number,
}
	return {
		Launches = counters.Launches,
		Rejected = table.clone(counters.Rejected),
		Rolled = counters.Rolled,
		Broken = counters.Broken,
		Kept = counters.Kept,
		Notified = counters.Notified,
	}
end

-- 난수 주입(시험용). 인자 없이 [0, 1) 를 돌려주는 함수. nil 이면 Random 으로 되돌린다.
function FlareService.setRandom(fn: (() -> number)?)
	if fn ~= nil then
		random = fn
		return
	end
	local source = Random.new()
	random = function()
		return source:NextNumber()
	end
end

-- 거절은 응답 없이 카운터만 올리고, 경고 로그는 (플레어를 쏜 사람, 사유)별로 SuspicionLogInterval 마다 한 줄. 정상 클라이언트는 운전석에서 개수·대기를 보고 보내므로
-- 사유가 Empty·Cooldown 이어도(화면 갱신 지연) 드물게 생길 수 있어 그 둘은 로그를 남기지 않는다.
local function reject(player: Player, reason: string, now: number)
	counters.Rejected[reason] = (counters.Rejected[reason] or 0) + 1
	if reason == Flare.Code.Empty or reason == Flare.Code.Cooldown then
		return
	end
	local log = lastLogAt[player]
	if log == nil then
		log = {}
		lastLogAt[player] = log
	end
	local last = log[reason]
	if last == nil or now - last >= Config.Projectile.Vehicle.SuspicionLogInterval then
		log[reason] = now
		Log.warn(LOG_TAG, "%s: 플레어 요청 거절(%s)", player.Name, reason)
	end
end

local function equipmentBaseOf(vehicleId: string): string?
	local info: any = (VehiclesData.Info :: any)[vehicleId]
	return if type(info) == "table" then info.EquipmentBase else nil
end

local function writeAttributes(vehicle: Model, state: Flare.State)
	vehicle:SetAttribute(Names.Attr.FlareCount, state.Count)
	vehicle:SetAttribute(Names.Attr.FlareReadyAt, state.ReadyAt)
end

-- 그 차량의 플레어 상태. 없으면 가득 채워 만든다(대상 기종이 아니면 nil). 만들 때 Attribute 도 쓴다.
local function ensureState(vehicle: Model, vehicleId: string): Flare.State?
	local existing = states[vehicle]
	if existing ~= nil then
		return existing
	end
	local state = Flare.newState(Config.Flare, vehicleId, equipmentBaseOf(vehicleId))
	if state == nil then
		return nil
	end
	states[vehicle] = state
	writeAttributes(vehicle, state)
	return state
end

-- 시험·진단용: 그 차량의 플레어 상태 복사본(없으면 nil)
function FlareService.getState(vehicle: Instance?): Flare.State?
	local state = if vehicle ~= nil then states[vehicle :: Model] else nil
	return if state ~= nil then table.clone(state) else nil
end

-- 재보급 창구: 개수를 가득 채운다(재사용 대기는 그대로). 대상 기종의 살아 있는 차량이 아니면 false.
function FlareService.refill(vehicle: Instance?): boolean
	local vehicleService = services.VehicleService
	local info = if vehicleService ~= nil and vehicle ~= nil then vehicleService.getVehicleInfo(vehicle) else nil
	if info == nil or not info.Alive then
		return false
	end
	local model = vehicle :: Model
	local state = ensureState(model, info.Id)
	if state == nil then
		return false
	end
	state = Flare.refill(state)
	states[model] = state
	writeAttributes(model, state)
	return true
end

-- 운전석 운전자의 차량. 걷는 중·승객석·좌석 없음이면 nil.
local function driverVehicleOf(player: Player): (Model?, Humanoid?)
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
	for _, entry in vehicleService.getSeats(vehicle) do
		if entry.Part == seat and entry.Role == ROLE_DRIVER and entry.Occupant == player then
			return vehicle, humanoid
		end
	end
	return nil, humanoid
end

-- 연출 수신자: 기체에서 Fx.Radius 안의 플레이어 + 쏜 본인(항상)
local function fxRecipients(origin: Vector3, pilot: Player): { Player }
	local owners: { Player } = {}
	local positions: { Flare.Vec3 } = {}
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local root = if character ~= nil then character:FindFirstChild(ROOT_PART) else nil
		if root ~= nil and root:IsA("BasePart") then
			table.insert(owners, other)
			table.insert(positions, toVec(root.Position))
		end
	end
	local recipients: { Player } = {}
	for _, index in Flare.recipients(toVec(origin), positions, Config.Flare.Fx.Radius) do
		table.insert(recipients, owners[index])
	end
	if table.find(recipients, pilot) == nil then
		table.insert(recipients, pilot)
	end
	return recipients
end

-- 쫓는 미사일의 추적을 확률로 끊는다. 끊은 개수를 돌려준다.
local function breakLocks(vehicle: Model, origin: Vector3): number
	local projectileService = services.ProjectileService
	local vehicleService = services.VehicleService
	if projectileService == nil or vehicleService == nil then
		return 0
	end
	-- 쫓는 대상 = 기체 Model 과 모든 탑승자 캐릭터(조종사를 겨눈 추적탄도 같은 기체의 일이다)
	local targets: { Model } = { vehicle }
	for _, occupant in vehicleService.getOccupants(vehicle) do
		local character = occupant.Player.Character
		if character ~= nil then
			table.insert(targets, character)
		end
	end
	local missiles: { Flare.Missile } = {}
	for _, chaser in projectileService.getChasers(targets) do
		table.insert(missiles, { Id = chaser.Id, Position = toVec(chaser.Position), WeaponId = chaser.WeaponId })
	end
	if #missiles == 0 then
		return 0
	end
	local result = Flare.pickBroken(Config.Flare, toVec(origin), missiles, random)
	local decoy = fromVec(Flare.decoyPoint(Config.Flare, toVec(origin)))
	local broken = 0
	for _, id in result.Broken do
		if projectileService.diverge(id, decoy) then
			broken += 1
		end
	end
	counters.Rolled += result.Rolled
	counters.Broken += broken
	counters.Kept += result.Rolled - broken
	return broken
end

----------------------------------------------------------------------
-- Flare.Launch (한 동기 구간, 순서가 계약)
----------------------------------------------------------------------

local function onLaunch(player: Player)
	-- ① 접속 중
	if player.Parent ~= Players or not Config.Flare.Enabled then
		return
	end
	local now = serverNow()

	-- ② 운전석 운전자
	local vehicle, humanoid = driverVehicleOf(player)
	local vehicleService = services.VehicleService
	if vehicle == nil or humanoid == nil or vehicleService == nil then
		reject(player, REJECT_NOT_DRIVER, now)
		return
	end
	local info = vehicleService.getVehicleInfo(vehicle)
	if info == nil then
		reject(player, REJECT_NOT_DRIVER, now)
		return
	end

	-- ③ 생존·진영·스폰 단계
	local factionService = services.FactionService
	local spawnService = services.SpawnService
	if
		humanoid.Health <= 0
		or not info.Alive
		or (spawnService ~= nil and (spawnService.getPhase(player) ~= PHASE_ALIVE or spawnService.isSpawnHeld()))
	then
		reject(player, REJECT_NOT_ALIVE, now)
		return
	end
	if factionService ~= nil and factionService.getFaction(player) ~= Names.Faction.Military then
		reject(player, REJECT_FACTION, now)
		return
	end

	-- ④ 대상 기종(전투기·폭격기)·정지 상태
	if not Flare.supports(Config.Flare, info.Id, equipmentBaseOf(info.Id)) then
		reject(player, REJECT_UNSUPPORTED, now)
		return
	end
	if vehicle:GetAttribute(Names.Attr.KaijuEmpUntil) then
		reject(player, REJECT_DISABLED, now)
		return
	end
	local primary = vehicle.PrimaryPart
	local state = ensureState(vehicle, info.Id)
	if primary == nil or state == nil then
		reject(player, REJECT_NOT_READY, now)
		return
	end

	-- ⑤ 개수·재사용 대기(Flare.tryLaunch). 거절이면 상태는 그대로다.
	local code, after = Flare.tryLaunch(Config.Flare, state, now)
	if code ~= Flare.Code.Ok then
		reject(player, code, now)
		return
	end
	states[vehicle] = after
	writeAttributes(vehicle, after)
	counters.Launches += 1

	-- ⑥ 쫓는 미사일 추적 끊기
	local origin = primary.Position
	local broken = breakLocks(vehicle, origin)

	-- ⑦ 연출(표시 전용)
	local recipients = fxRecipients(origin, player)
	Net.fireClients(Names.Remote.FlareLaunched, recipients, {
		Position = origin,
		Velocity = primary.AssemblyLinearVelocity,
		ServerTime = now,
	})
	counters.Notified += #recipients

	FlareService.Launched:Fire(player, vehicle, broken)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function FlareService.Init(ctx: Context)
	services = ctx.Services
	assert(
		services.VehicleService ~= nil,
		"FlareService: VehicleService 가 필요하다(Priority 76 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	table.clear(states)
	table.clear(lastLogAt)
	FlareService.setRandom(nil)

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.FlareLaunched)
	-- 인자를 하나도 받지 않는다: 목표·확률·위치를 클라이언트가 끼워 보낼 수 없다.
	janitor:Add(Net.onServerEvent(Names.Remote.FlareLaunch, onLaunch, function(...: any): boolean
		return select("#", ...) == 0
	end))

	-- 운전자가 앉으면 개수를 정해 Attribute 로 알린다(화면이 쏘기 전부터 남은 개수를 보여 준다). 대상 기종이 아니면 아무것도 하지 않는다.
	janitor:Add(services.VehicleService.Entered:Connect(function(_player: Player, vehicle: Model, role: string)
		if role ~= ROLE_DRIVER then
			return
		end
		local info = services.VehicleService.getVehicleInfo(vehicle)
		if info ~= nil and info.Alive then
			ensureState(vehicle, info.Id)
		end
	end))
	janitor:Add(services.VehicleService.Despawned:Connect(function(vehicle: Model)
		states[vehicle] = nil
	end))
	janitor:Add(services.VehicleService.Destroyed:Connect(function(vehicle: Model)
		states[vehicle] = nil
	end))
	janitor:Add(Players.PlayerRemoving:Connect(function(player: Player)
		lastLogAt[player] = nil
	end))
end

return FlareService
