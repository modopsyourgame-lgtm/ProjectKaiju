--!strict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Radar = require(Shared:WaitForChild("Logic"):WaitForChild("Radar"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

type Source = { Player: Player, Vehicle: Model, Kind: string, Position: Vector3, Radius: number }
type Lock = { Vehicle: Model, Target: number, Character: Model }

local RadarService = { Name = "RadarService", Priority = 105 }
local cfg = Config.Radar
local military, monster = Names.Faction.Military, Names.Faction.Monster
local services: { [string]: any } = {}
local locks: { [Player]: Lock } = {}
local janitor = Janitor.new()
local lastScan = 0
local sent: { [Player]: string } = {}

local function faction(player: Player): string?
	return services.FactionService.getFaction(player)
end

local function root(player: Player): BasePart?
	local character = player.Character
	if player.Parent ~= Players or character == nil then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local part = character:FindFirstChild("HumanoidRootPart")
	return if humanoid and humanoid.Health > 0 and part and part:IsA("BasePart") then part else nil
end

local function point(v: Vector3): Radar.Vec
	return { x = v.X, y = v.Y, z = v.Z }
end

local function sources(): { Source }
	local result: { Source } = {}
	local seen: { [Model]: boolean } = {}
	local vehicleService = services.VehicleService
	for _, player in Players:GetPlayers() do
		if faction(player) ~= military or root(player) == nil then
			continue
		end
		local vehicle: Model? = vehicleService.seatedVehicleOf(player.Character)
		local primary = if vehicle then vehicle.PrimaryPart else nil
		if vehicle == nil or primary == nil or seen[vehicle] or vehicle:GetAttribute(Names.Attr.KaijuEmpUntil) then
			continue
		end
		seen[vehicle] = true
		local info: any = Vehicles.Info[vehicle:GetAttribute(Names.Attr.VehicleId) :: string]
		local kind = if info then info.Radar else nil
		local radius = if kind then (cfg.Radius :: any)[kind] else nil
		if radius ~= nil and info.EquipmentTier ~= nil then
			radius *= Config.Equipment.RadarRange[info.EquipmentTier]
		end
		local health = vehicle:GetAttribute(Names.Attr.VehicleHealth)
		if radius == nil or type(health) ~= "number" or health <= 0 then
			continue
		end
		-- VehicleService 는 운전석을 먼저, 이후 승객석을 좌석 순서대로 반환한다.
		for _, occupant in vehicleService.getOccupants(vehicle) do
			if faction(occupant.Player) == military and root(occupant.Player) ~= nil then
				table.insert(result, {
					Player = occupant.Player,
					Vehicle = vehicle,
					Kind = kind,
					Position = primary.Position,
					Radius = radius,
				})
				break
			end
		end
	end
	return result
end

local function detects(source: Source, target: BasePart): boolean
	local model = target.Parent
	if model and model:GetAttribute(Names.Attr.KaijuDisguised) then
		return false
	end
	local range = source.Radius
	if model and model:GetAttribute(Names.Attr.KaijuSubmerged) then
		range *= Config.KaijuAbilities.Submerge.RadarRange
	end
	return Radar.detects(point(source.Position), point(target.Position), range)
end

local function targetAt(id: number): (Model?, BasePart?)
	local player = Players:GetPlayerByUserId(id)
	if player ~= nil then
		if faction(player) == monster then
			return player.Character, root(player)
		end
		return nil, nil
	end
	local tools = services.DevTools
	local model: Model? = if tools then tools.getTarget(id) else nil
	return model, if model then model.PrimaryPart else nil
end

-- 발사 시점에도 실제로 탑승하고 같은 괴수 캐릭터를 포착하는 락온만 사용한다.
function RadarService.getLockedTarget(userId: number): Model?
	local target, targetRoot = targetAt(userId)
	if target == nil or targetRoot == nil then
		return nil
	end
	for _, source in sources() do
		local lock = locks[source.Player]
		if
			lock
			and lock.Vehicle == source.Vehicle
			and lock.Target == userId
			and lock.Character == target
			and detects(source, targetRoot)
		then
			return lock.Character
		end
	end
	return nil
end

function RadarService.onDamageAward(attacker: Player, victim: Player, paid: number)
	if paid <= 0 or faction(attacker) ~= military or faction(victim) ~= monster then
		return
	end
	-- CombatService 는 치명타가 반영된 뒤 지급하므로 이 경로는 0 HP 위치도 읽는다.
	local character = victim.Character
	local target = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if target == nil or not target:IsA("BasePart") then
		return
	end
	local operators = {}
	for _, source in sources() do
		if source.Player ~= attacker and detects(source, target) then
			table.insert(operators, source.Player)
		end
	end
	local reward = Radar.damageShare(paid, cfg.DamageBonusFraction, #operators)
	for _, player in operators do
		services.PointsService.awardRadar(player, reward)
	end
end

local function scan(dt: number)
	for player in sent do
		if player.Parent ~= Players then
			sent[player] = nil
		end
	end
	local active = sources()
	local contacts = {}
	local catching: { [Player]: boolean } = {}
	local activeLocks: { [Player]: boolean } = {}
	local roster = Players:GetPlayers()
	local function scanTarget(id: number, name: string, character: Model?, targetRoot: BasePart?, reward: boolean)
		local warnings = {}
		local locked = false
		if targetRoot ~= nil then
			for _, source in active do
				if detects(source, targetRoot) then
					if reward then
						catching[source.Player] = true
					end
					table.insert(
						warnings,
						{ Id = source.Player.UserId, Kind = source.Kind, Position = source.Position }
					)
					local lock = locks[source.Player]
					if
						lock
						and lock.Vehicle == source.Vehicle
						and lock.Target == id
						and lock.Character == character
					then
						activeLocks[source.Player] = true
						locked = true
					end
				end
			end
			if #warnings > 0 then
				table.insert(contacts, { Id = id, Name = name, Position = targetRoot.Position, Locked = locked })
			end
		end
		return warnings
	end
	for _, target in roster do
		if faction(target) == monster then
			local warnings = scanTarget(target.UserId, target.DisplayName, target.Character, root(target), true)
			Net.fireClient(Names.Remote.RadarState, target, { Sources = warnings })
			sent[target] = monster
		end
	end
	local tools = services.DevTools
	if tools ~= nil then
		for id, model in tools.getTargets() do
			scanTarget(id, model.Name, model, model.PrimaryPart, false)
		end
	end
	for player in locks do
		if not activeLocks[player] then
			locks[player] = nil
		end
	end
	local operatorIds = {}
	for _, source in active do
		operatorIds[source.Player.UserId] = true
		if catching[source.Player] and dt > 0 then
			services.PointsService.awardRadar(source.Player, cfg.PointsPerSecond * dt)
		end
	end
	for _, player in roster do
		local team = faction(player)
		if team == military then
			Net.fireClient(
				Names.Remote.RadarState,
				player,
				{ Contacts = contacts, Operator = operatorIds[player.UserId] == true }
			)
			sent[player] = military
		elseif team ~= monster and sent[player] ~= nil then
			sent[player] = nil
			Net.fireClient(Names.Remote.RadarState, player, {})
		end
	end
end

function RadarService.getStateCounts(): { Locks: number, Recipients: number }
	local lockCount, recipientCount = 0, 0
	for _ in locks do
		lockCount += 1
	end
	for _ in sent do
		recipientCount += 1
	end
	return { Locks = lockCount, Recipients = recipientCount }
end

local function onLock(player: Player, id: number)
	local character, targetRoot = targetAt(id)
	if character == nil or targetRoot == nil then
		return
	end
	for _, source in sources() do
		if source.Player == player and detects(source, targetRoot) then
			locks[player] = { Vehicle = source.Vehicle, Target = id, Character = character }
			scan(0)
			return
		end
	end
end

function RadarService.Init(ctx: { Services: { [string]: any } })
	services = ctx.Services
	janitor:Cleanup()
	table.clear(locks)
	table.clear(sent)
	lastScan = 0
	Net.event(Names.Remote.RadarState)
	janitor:Add(Net.onServerEvent(Names.Remote.RadarLock, onLock, function(id: any): boolean
		return type(id) == "number" and math.abs(id) < math.huge and id == math.floor(id)
	end))
	janitor:Add(RunService.Heartbeat:Connect(function(dt: number)
		lastScan += dt
		if lastScan >= cfg.ScanInterval then
			scan(lastScan)
			lastScan = 0
		end
	end))
	janitor:Add(services.VehicleService.Exited:Connect(function(player: Player)
		locks[player] = nil
		scan(0)
	end))
	janitor:Add(Players.PlayerRemoving:Connect(function(player: Player)
		for operator, lock in locks do
			if operator == player or lock.Target == player.UserId then
				locks[operator] = nil
			end
		end
		sent[player] = nil
	end))
end

return RadarService
