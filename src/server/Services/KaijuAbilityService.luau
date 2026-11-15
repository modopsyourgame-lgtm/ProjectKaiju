--!nonstrict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local Debris = game:GetService("Debris")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Names = require(Shared.Names)
local Net = require(Shared.Net)
local Design = require(Shared.Data.KaijuDesign)
local Rules = require(Shared.Logic.KaijuAbility)
local Janitor = require(Shared.Util.Janitor)

local Service = { Name = "KaijuAbilityService", Priority = 98 }
local settings = Config.KaijuAbilities
local attr = Names.Attr
local phaseGroup, buildingGroup = "KaijuPhase", "KaijuBuilding"
local janitor = Janitor.new()
local states, emp, held = {}, {}, {}
local services

local function now()
	return workspace:GetServerTimeNow()
end

local function body(player)
	local model = player.Character
	local root = model and model:FindFirstChild("HumanoidRootPart")
	local humanoid = model and model:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 or not model.Parent then
		return nil
	end
	return model, root, humanoid
end

local function query(model, origin, radius)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { model }
	return workspace:GetPartBoundsInRadius(origin, radius, params)
end

local function targetOf(part)
	local vehicle = services.VehicleService.getVehicleOf(part)
	if vehicle then
		return vehicle
	end
	local turret = services.AntiAirService and services.AntiAirService.getTurretOf(part)
	if turret then
		return turret
	end
	local model = part:FindFirstAncestorOfClass("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") then
			return model
		end
		model = model:FindFirstAncestorOfClass("Model")
	end
	return nil
end

local function hit(state, target, damage, position)
	services.CombatService.applyDamage({
		Attacker = state.Player,
		Victim = target,
		Amount = damage,
		Kind = Names.DamageKind.Melee,
		HitPos = position,
		Source = state.Id,
	})
end

local function area(state, origin, radius, damage, seen)
	for _, part in query(state.Model, origin, radius) do
		local target = targetOf(part)
		if target and not seen[target] then
			seen[target] = true
			hit(state, target, damage, part.Position)
		end
	end
end

local function pieces(state, origin, direction, radius, cap)
	services.DestructionService.damageKaijuPath(state.Player, origin, direction, radius, {
		AngleDegrees = 360,
		VerticalReach = radius,
		Pieces = cap,
	})
end

local function effect(position, radius)
	local plate = Instance.new("Part")
	plate.Name = "KaijuAbilityFx"
	plate.Shape = Enum.PartType.Cylinder
	plate.Size = Vector3.new(settings.Fx.Thickness, radius * 2, radius * 2)
	plate.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.pi / 2)
	plate.Anchored, plate.CanCollide, plate.CanTouch, plate.CanQuery = true, false, false, false
	plate.Transparency = settings.Phase.Transparency
	plate.Parent = workspace
	Debris:AddItem(plate, settings.Fx.Duration)
end

local function hold(root)
	local entry = held[root]
	if not entry then
		entry = { Count = 0, Anchored = root.Anchored }
		held[root] = entry
	end
	entry.Count += 1
	root.Anchored = true
	return function()
		entry.Count -= 1
		if entry.Count == 0 then
			held[root] = nil
			if root.Parent then
				root.Anchored = entry.Anchored
			end
		end
	end
end

local function lock(state)
	local release = hold(state.Root)
	state.Model:SetAttribute(attr.KaijuMotionLocked, true)
	state.Restore = function()
		release()
		if state.Root.Parent then
			state.Model:SetAttribute(attr.KaijuMotionLocked, nil)
		end
	end
end

local function finish(state)
	state.Update, state.ActiveUntil = nil, nil
	if state.Restore then
		state.Restore()
		state.Restore = nil
	end
end

local function schedule(state, time, update)
	state.ActiveUntil, state.Update = now() + time, update
end

local function ground(state)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { state.Model }
	local maxAltitude = Config.Monster.Flight.MaxAltitude
	return workspace:Raycast(state.Root.Position, -Vector3.yAxis * maxAltitude, params)
end

local function horizontal(root)
	local look = root.CFrame.LookVector
	local projected = Vector3.new(look.X, 0, look.Z)
	return if projected.Magnitude > 0 then projected.Unit else -Vector3.zAxis
end

local activate = {}
function activate.Charge(state, values)
	local start = state.Root.CFrame
	local direction = horizontal(state.Root)
	local floor = ground(state)
	local impact = if floor then floor.Position else start.Position
	local seen, traveled = {}, 0
	lock(state)
	schedule(state, values.Duration, function(alpha)
		local distance = values.Distance * alpha
		local count = math.max(1, math.ceil((distance - traveled) / values.Radius))
		for i = 1, count do
			local position = impact + direction * (traveled + (distance - traveled) * i / count)
			area(state, position, values.Radius, values.Damage, seen)
		end
		traveled = distance
		state.Model:PivotTo(start + direction * distance)
	end)
	services.DestructionService.damageKaijuPath(state.Player, impact, direction, values.Distance, {
		AngleDegrees = Config.Monster.Melee.AngleDegrees,
		VerticalReach = values.Radius,
		Pieces = values.Pieces,
	})
	return true
end

function activate.Wrap(state, values)
	local origin = state.Root.Position
	local target, distance = nil, math.huge
	for _, part in query(state.Model, origin, values.Range) do
		local model = services.VehicleService.getVehicleOf(part)
		local info = model and services.VehicleService.getDamageContext(model)
		local vehicle = model and services.VehicleService.getVehicleInfo(model)
		if info and vehicle and vehicle.Class == "Ship" and model.PrimaryPart then
			local gap = (part.Position - origin).Magnitude
			if
				gap < distance
				and services.CombatService.canDamage({
					Attacker = state.Player,
					Victim = model,
					Kind = Names.DamageKind.Melee,
				})
			then
				target, distance = model, gap
			end
		end
	end
	if not target then
		return false
	end
	local nextHit = now() + values.Interval
	lock(state)
	local releaseTarget = hold(target.PrimaryPart)
	local restore = state.Restore
	state.Restore = function()
		releaseTarget()
		restore()
	end
	schedule(state, values.Duration, function()
		if not target.Parent or not target.PrimaryPart then
			finish(state)
		elseif now() >= nextHit then
			nextHit += values.Interval
			hit(state, target, values.Damage, target.PrimaryPart.Position)
		end
	end)
	return true
end

local function mimicFrame(state, replacement)
	local ray = ground(state)
	local pivot = state.Root.CFrame
	if ray then
		local bounds, size = replacement:GetBoundingBox()
		local lift = replacement:GetPivot().Position.Y - (bounds.Position.Y - size.Y / 2)
		pivot += Vector3.yAxis * (ray.Position.Y + lift - pivot.Position.Y)
	end
	return pivot
end

function activate.Mimic(state, values)
	local disguise = state.Model:GetAttribute(attr.KaijuDisguised) ~= true
	local original = state.Model
	local player = state.Player
	local transitionEnd = now() + values.Transition
	lock(state)
	schedule(state, values.Transition)
	task.spawn(function()
		local replacement
		if disguise then
			local ok, model = pcall(function()
				local description = if player.UserId > 0
					then Players:GetHumanoidDescriptionFromUserIdAsync(player.UserId)
					else Instance.new("HumanoidDescription")
				description:SetAccessories({}, true)
				description.Shirt, description.Pants, description.GraphicTShirt = values.Shirt, values.Pants, 0
				local avatar = Players:CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
				description:Destroy()
				return avatar
			end)
			if ok then
				replacement = model
			end
		else
			replacement = services.MonsterService.createKaijuBody(player)
		end
		task.wait(math.max(0, transitionEnd - now()))
		if not replacement then
			return
		end
		local current = body(player)
		if current ~= original or states[player] ~= state then
			replacement:Destroy()
			return
		end
		replacement.Name = player.Name
		replacement:SetAttribute(attr.MonsterId, state.Id)
		replacement:SetAttribute(attr.MonsterTier, original:GetAttribute(attr.MonsterTier))
		replacement:SetAttribute(attr.KaijuAbilityEndsAt, original:GetAttribute(attr.KaijuAbilityEndsAt))
		replacement:SetAttribute(attr.KaijuDisguised, if disguise then true else nil)
		replacement:SetAttribute(attr.KaijuBodySwap, true)
		local apparent = if disguise then Names.Faction.Civilian else Names.Faction.Monster
		replacement:SetAttribute(attr.Faction, apparent)
		if not disguise then
			services.VehicleService.clearMimicVehicles(player)
		end
		local frame = mimicFrame(state, replacement)
		finish(state)
		if services.SpawnService.replaceLivingCharacter(player, original, replacement, frame) then
			player:SetAttribute(attr.Faction, apparent)
			if services.RadioService then
				services.RadioService.setMimicDisguise(player, disguise)
			end
		else
			replacement:Destroy()
		end
	end)
	return true
end

function activate.Dive(state, values)
	if state.Model:GetAttribute(attr.MonsterFlying) ~= true then
		return false
	end
	local floor = ground(state)
	if not floor or floor.Distance < values.MinAltitude then
		return false
	end
	local start = state.Root.CFrame
	local height = services.MonsterService.getBodyGeometry(state.Player)
	if not height then
		return false
	end
	local goal = floor.Position + Vector3.yAxis * height.SpawnLift
	services.FlightService.forceLand(state.Player, "Dive")
	lock(state)
	schedule(state, values.Duration, function(alpha)
		local y = start.Position:Lerp(goal, alpha)
		state.Model:PivotTo(start + (y - start.Position))
		if alpha == 1 then
			area(state, floor.Position, values.Radius, values.Damage, {})
			pieces(state, floor.Position, horizontal(state.Root), values.Radius, values.Pieces)
			effect(floor.Position, values.Radius)
		end
	end)
	return true
end

function activate.Slam(state, values)
	local floor = ground(state)
	if not floor then
		return false
	end
	local origin = floor.Position
	area(state, origin, values.Radius, values.Damage, {})
	pieces(state, origin, horizontal(state.Root), values.Radius, values.Pieces)
	effect(origin, values.Radius)
	local nextHit = now() + values.Interval
	schedule(state, values.Duration, function()
		if now() >= nextHit then
			nextHit += values.Interval
			area(state, origin, values.Radius, values.Burn, {})
			effect(origin, values.Radius)
		end
	end)
	return true
end

function activate.Spikes(state, values)
	local origin, forward = state.Root.Position, horizontal(state.Root)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { state.Model }
	for i = 1, values.Shots do
		local step = (i - 1) / math.max(1, values.Shots - 1) - 0.5
		local direction = CFrame.Angles(0, math.rad(values.ConeDegrees * step), 0):VectorToWorldSpace(forward)
		local result = workspace:Raycast(origin, direction * values.Range, params)
		if result then
			local target = targetOf(result.Instance)
			if target then
				hit(state, target, values.Damage, result.Position)
			end
			effect(result.Position, settings.Fx.Thickness)
		end
	end
	return true
end

function activate.Emp(state, values)
	local origin = state.Root.Position
	for _, part in query(state.Model, origin, values.Radius) do
		local vehicle = services.VehicleService.getVehicleOf(part)
		local root = vehicle and vehicle.PrimaryPart
		if vehicle and root then
			if not emp[vehicle] then
				emp[vehicle] = { Release = hold(root) }
			end
			local ends = now() + values.Duration
			emp[vehicle].Ends = ends
			vehicle:SetAttribute(attr.KaijuEmpUntil, ends)
		end
	end
	effect(origin, values.Radius)
	return true
end

function activate.Phase(state, values)
	local original = {}
	for _, part in state.Model:GetDescendants() do
		if part:IsA("BasePart") then
			original[part] = { part.CollisionGroup, part.Transparency }
			part.CollisionGroup = phaseGroup
			part.Transparency = math.max(part.Transparency, values.Transparency)
		end
	end
	state.Model:SetAttribute(attr.KaijuPhased, true)
	state.Restore = function()
		for part, data in original do
			if part.Parent then
				part.CollisionGroup, part.Transparency = data[1], data[2]
			end
		end
		state.Model:SetAttribute(attr.KaijuPhased, nil)
	end
	schedule(state, values.Duration)
	return true
end

local function toggleSubmerge(state)
	local map = services.MapService
	local time = now()
	local values = settings.Submerge
	if state.Id ~= "Bio_Sea_T1" and state.Id ~= "Bio_Sea_T2" then
		return
	end
	if state.ActiveUntil or (state.SubmergeAt or 0) > time then
		return
	end
	local p = state.Root.Position
	if not map.isReady() or not map.isNavigable(p.X, p.Z) then
		return
	end
	local down = not state.Model:GetAttribute(attr.KaijuSubmerged)
	state.SubmergeAt = time + values.Cooldown
	state.Model:SetAttribute(attr.KaijuSubmerged, down)
	local y = map.getWaterY() + (if down then -values.Depth else values.Depth)
	state.Model:PivotTo(state.Model:GetPivot() + Vector3.yAxis * (y - p.Y))
	services.MonsterService.refreshKaijuStats(state.Player)
end

local function clear(player)
	local state = states[player]
	if state then
		states[player] = nil
		finish(state)
	end
end

local function onAbility(player, action)
	if player.Parent ~= Players or services.FactionService.getFaction(player) ~= Names.Faction.Monster then
		return
	end
	local model, root = body(player)
	if not model or services.SpawnService.getPhase(player) ~= "Alive" then
		return
	end
	local id = model:GetAttribute(attr.MonsterId)
	local design = Design[id]
	if not design then
		return
	end
	local state = states[player]
	if not state or state.Model ~= model then
		clear(player)
		state = { Player = player, Model = model, Root = root, Id = id, ActiveUntil = nil, SubmergeAt = nil }
		states[player] = state
	end
	if action == "Submerge" then
		toggleSubmerge(state)
		return
	end
	local time = now()
	local ends = model:GetAttribute(attr.KaijuAbilityEndsAt)
	if not Rules.canActivate(state.ActiveUntil ~= nil, ends, time) or model:GetAttribute(attr.KaijuSubmerged) then
		return
	end
	local activateAbility = activate[design.Ability]
	local values = Rules.tuned(settings[design.Ability], model:GetAttribute(attr.MonsterTier), settings.Tier2Reach)
	if activateAbility and activateAbility(state, values) then
		state.Started = time
		model:SetAttribute(attr.KaijuAbilityEndsAt, time + values.Cooldown)
		model:SetAttribute(attr.KaijuAbilitySeq, (model:GetAttribute(attr.KaijuAbilitySeq) or 0) + 1)
	end
end

local function tick()
	local time = now()
	for player, state in states do
		if body(player) ~= state.Model then
			clear(player)
			continue
		end
		if state.ActiveUntil then
			if state.Update then
				state.Update(math.clamp((time - state.Started) / (state.ActiveUntil - state.Started), 0, 1))
			end
			if state.ActiveUntil and time >= state.ActiveUntil then
				finish(state)
			end
		end
		if state.Model:GetAttribute(attr.KaijuSubmerged) then
			local p = state.Root.Position
			if not services.MapService.isNavigable(p.X, p.Z) then
				state.Model:SetAttribute(attr.KaijuSubmerged, nil)
				services.MonsterService.refreshKaijuStats(player)
			end
		end
	end
	for vehicle, entry in emp do
		if not vehicle.Parent or time >= entry.Ends then
			emp[vehicle] = nil
			entry.Release()
			if vehicle.Parent then
				vehicle:SetAttribute(attr.KaijuEmpUntil, nil)
			end
		end
	end
end

function Service.Init(ctx)
	services = ctx.Services
	for _, group in { phaseGroup, buildingGroup } do
		if not PhysicsService:IsCollisionGroupRegistered(group) then
			PhysicsService:RegisterCollisionGroup(group)
		end
	end
	PhysicsService:CollisionGroupSetCollidable(phaseGroup, buildingGroup, false)
	local function mark(part)
		if part:IsA("BasePart") then
			part.CollisionGroup = buildingGroup
		end
	end
	for _, tag in { Names.Tag.MapBuilding, Names.Tag.BaseStructure, Names.Tag.BuildingPiece } do
		for _, part in CollectionService:GetTagged(tag) do
			mark(part)
		end
		janitor:Add(CollectionService:GetInstanceAddedSignal(tag):Connect(mark))
	end
	janitor:Add(Net.onServerEvent(Names.Remote.KaijuAbility, onAbility, function(action, ...): boolean
		return select("#", ...) == 0 and (action == "Activate" or action == "Submerge")
	end))
	janitor:Add(Players.PlayerRemoving:Connect(clear))
	janitor:Add(services.SpawnService.CharacterDied:Connect(function(player, model)
		clear(player)
		if model:GetAttribute(attr.KaijuDisguised) then
			services.VehicleService.clearMimicVehicles(player)
			player:SetAttribute(attr.Faction, services.FactionService.getFaction(player))
			if services.RadioService then
				services.RadioService.setMimicDisguise(player, false)
			end
		end
	end))
	janitor:Add(services.FactionService.FactionChanged:Connect(clear))
	local elapsed = 0
	janitor:Add(RunService.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed >= settings.Tick then
			elapsed %= settings.Tick
			tick()
		end
	end))
end

return Service
