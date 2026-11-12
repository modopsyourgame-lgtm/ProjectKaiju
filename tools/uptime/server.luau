local Run = game:GetService("RunService")
if not Run:IsStudio() then
	return
end
local Players = game:GetService("Players")
local Tags = game:GetService("CollectionService")
local Studio = game:GetService("StudioTestService")
local R = game:GetService("ReplicatedStorage")
local S = game.ServerScriptService.Server.Services
local C = require(R.Shared.Config)
local V, A, P = require(S.VehicleService), require(S.RadarService), require(S.ProjectileService)
local D, B, F = require(S.DestructionService), require(S.BaseService), require(S.FarmService)
local Build, Clan = require(S.BuildService), require(S.ClanService)
local Data, Map, Spawn, Perf =
	require(S.DataService), require(S.MapService), require(S.SpawnService), require(S.PerfService)
local bus = Instance.new("RemoteEvent")
bus.Name = "UptimeSoak"
bus.Parent = R
local replies, count, failures = {}, {}, {}
local joins, leaves, serial = 0, 0, 0
Players.PlayerAdded:Connect(function()
	joins += 1
end)
Players.PlayerRemoving:Connect(function()
	leaves += 1
end)
bus.OnServerEvent:Connect(function(player, ticket, ok, value)
	replies[ticket] = { player, ok, value }
end)
local function waitFor(predicate, label, seconds)
	local deadline = os.clock() + (seconds or 12)
	repeat
		local result = predicate()
		if result then
			return result
		end
		task.wait(0.08)
	until os.clock() > deadline
	error("timeout " .. label, 2)
end
local function ask(player, action, ...)
	serial += 1
	local ticket = serial
	bus:FireClient(player, ticket, action, ...)
	local response = waitFor(function()
		return replies[ticket]
	end, action, 12)
	replies[ticket] = nil
	assert(response[1] == player and response[2], tostring(response[3]))
	return response[3]
end
local function run(name, fn)
	local ok, reason = xpcall(fn, debug.traceback)
	if ok then
		count[name] = (count[name] or 0) + 1
	else
		failures[name] = (failures[name] or 0) + 1
		print("[SOAK] FAIL", name, reason)
	end
	return ok
end
local function alive(player, previous)
	return waitFor(function()
		local model = player.Character
		local root = model and model:FindFirstChild("HumanoidRootPart")
		if model and model ~= previous and root and Spawn.getPhase(player) == "Alive" then
			return model
		end
	end, "spawn " .. player.Name, 18)
end
local function move(player, position, anchored)
	local char = assert(player.Character, "missing character")
	local root = char.HumanoidRootPart
	root.Anchored = anchored == true
	char:PivotTo(CFrame.new(position))
end
local function switch(player, faction)
	local old = player.Character
	assert(ask(player, "faction", faction) == "Ok", "faction " .. faction)
	return alive(player, old)
end
local function board(player, car, key)
	local seat = car:FindFirstChild("SeatDriver")
	local offset = car.PrimaryPart.CFrame.RightVector * (car.PrimaryPart.Size.X * 0.5 + 2)
	move(player, seat.Position + offset + Vector3.new(0, 2, 0), true)
	task.wait(0.28)
	ask(player, "seat", key)
	waitFor(function()
		return V.getOccupants(car)[1] and V.getOccupants(car)[1].Player == player
	end, "board", 5)
	player.Character.HumanoidRootPart.Anchored = false
end
local players = waitFor(function()
	local ps = Players:GetPlayers()
	if
		#ps == 2
		and workspace:GetAttribute("MapReady")
		and B.isReady()
		and D.isReady()
		and Data.isLoaded(ps[1])
		and Data.isLoaded(ps[2])
		and #F.getSites() > 0
	then
		return ps
	end
end, "map and clients", 150)
table.sort(players, function(a, b)
	return a.Name < b.Name
end)
local soldier, subject = players[1], players[2]
switch(soldier, "Military")
switch(subject, "Civilian")
assert(
	Data.mutate(soldier, function(profile)
		profile.Points = 100000
		profile.Unlocked.Mil_Tank_T1 = true
		return true
	end),
	"grant tank"
)
local pad, base
for _, candidate in Map.getPlan().Bases do
	for _, spot in candidate.SummonPads do
		if spot.Kind == "Ground" then
			pad, base = spot, candidate
			break
		end
	end
	if pad then
		break
	end
end
assert(pad and base, "ground pad")
local home = Map.getGroundY()
local farm = Tags:GetTagged("FarmSite")[1]
assert(farm and farm:IsA("BasePart"), "farm site")
farm:SetAttribute("SoakFarm", true)
local houseId = farm:GetAttribute("BuildingId")
local far = Vector3.new(farm.Position.X, home + 55, farm.Position.Z + 95)
local missileId = "VWpn_Missile_T1"
local function snapshot(label, since)
	local sample = Perf.getUptimeSample()
	local d, b, r = D.getPendingCounts(), D.getFracturedCount(), A.getStateCounts()
	local elapsed = workspace:GetServerTimeNow() - since
	print(
		string.format(
			"[SOAK] SNAP %s wall=%.2f gameHours=%.2f memory=%.2f instances=%d parts=%d connections=%s players=%d fractures=%d jobs=%d debris=%d contact=%d locks=%d missiles=%d builds=%d vehicles=%d",
			label,
			elapsed,
			elapsed * C.Debug.Uptime.SoakTimeScale / 3600,
			sample.MemoryMb,
			sample.Instances,
			sample.Parts,
			tostring(sample.Connections),
			#Players:GetPlayers(),
			b,
			d.Jobs,
			d.Debris,
			d.ContactCache,
			r.Locks,
			P.getLiveCount(),
			#Tags:GetTagged("PlayerBuild"),
			V.getCounters().Live
		)
	)
end
local function churn()
	local beforeJoins, beforeLeaves = joins, leaves
	Studio:AddPlayers(1)
	local visitor = waitFor(function()
		for _, player in Players:GetPlayers() do
			if player ~= soldier and player ~= subject and Data.isLoaded(player) then
				return player
			end
		end
	end, "new client", 45)
	switch(visitor, "Civilian")
	bus:FireClient(visitor, 0, "leave")
	waitFor(function()
		return visitor.Parent ~= Players and joins > beforeJoins and leaves > beforeLeaves
	end, "departing client", 25)
end
local function cycle()
	local restoreBefore = D.getCounters().Restores
	local rebuildBefore = B.getCounters().Rebuilt
	run("building", function()
		P.Exploded:Fire(nil, farm.Position, 11, "Heavy", missileId, nil, "Military")
		waitFor(function()
			return D.getSite(houseId).RestoreAt
		end, "damaged house", 4)
	end)
	run("base", function()
		for _, entry in B.getStructures(base.Id) do
			B.damageStructure(entry.Id, entry.MaxHp * 0.6, { Kind = "Heavy" })
		end
		assert(B.getBaseStatus(base.Id).State == "HalfDestroyed", "base threshold")
	end)
	run("vehicle", function()
		move(soldier, Vector3.new(pad.Center.x, home + 5, pad.Center.z + 6))
		local ok, code = V.summon(soldier, "Mil_Tank_T1")
		assert(ok, tostring(code))
		local car = assert(V.getOwnedVehicles(soldier)[1], "summoned tank")
		assert(V.damage(car, 100000, { Kind = "Heavy" }).Destroyed, "tank destruction")
		waitFor(function()
			return car.Parent == nil
		end, "wreck removed", 6)
	end)
	local radar
	run("faction_in", function()
		switch(subject, "Monster")
	end)
	run("radar_missile", function()
		radar = assert(V.summonForTest("Mil_RadarTruck_T1", CFrame.new(far)), "radar")
		radar.PrimaryPart.Anchored = true
		radar:SetAttribute("SoakRadar", true)
		move(subject, far + Vector3.new(0, 10, -55), true)
		board(soldier, radar, "SoakRadar")
		ask(soldier, "lock", subject.UserId)
		local target = waitFor(function()
			return A.getLockedTarget(subject.UserId)
		end, "lock", 5)
		local id, code = P.spawn({
			Attacker = soldier,
			WeaponId = missileId,
			Kind = "Heavy",
			Origin = far + Vector3.new(0, 30, -15),
			Velocity = Vector3.new(0, 0, -110),
			Gravity = 0,
			Lifetime = 0.7,
			MaxRange = 100,
			Explosion = { Radius = 4, FullRadius = 2, EdgeRatio = 0.3, Damage = 1 },
			IgnoreInstances = { radar, soldier.Character },
			HomingTarget = target,
			HomingTurnRate = 95,
		})
		assert(id, tostring(code))
		V.eject(soldier)
		waitFor(function()
			return A.getStateCounts().Locks == 0 and P.getLiveCount(soldier) == 0
		end, "missile/lock cleanup", 5)
	end)
	if radar then
		V.despawn(radar)
	end
	run("respawn", function()
		local old = subject.Character
		old.Humanoid.Health = 0
		alive(subject, old)
	end)
	run("faction_out", function()
		switch(subject, "Civilian")
	end)
	run("restore", function()
		waitFor(function()
			return D.getSite(houseId).RestoreAt == nil
				and D.getPendingCounts().Jobs == 0
				and D.getCounters().Restores > restoreBefore
				and B.getBaseStatus(base.Id).State == "Intact"
		end, "house and base restoration", 7)
		assert(B.getCounters().Rebuilt > rebuildBefore, "rebuild count")
	end)
	run("farm", function()
		local point = farm.Position + Vector3.new(4, 0, 0)
		move(subject, point, true)
		task.wait(0.6)
		local before = F.getCounters()
		ask(subject, "farm")
		local done = pcall(waitFor, function()
			return F.getCounters().Refills > before.Refills and farm.FarmPrompt.Enabled
		end, "farm refill", 4)
		local after = F.getCounters()
		assert(
			done,
			"farm refill: prompt calls="
				.. (after.Interactions - before.Interactions)
				.. " rejected="
				.. game:GetService("HttpService"):JSONEncode(after.Rejected)
		)
		subject.Character.HumanoidRootPart.Anchored = false
	end)
	run("build", function()
		local found, code
		for _, step in { 12, -12, 17, -17, 21, -21 } do
			local point = Vector3.new(farm.Position.X + step, home + 4, farm.Position.Z + 11)
			move(subject, point + Vector3.new(0, 0, 5), true)
			local ok, why, id = Build.place(subject, "Wall", point.X, point.Z, 0)
			code = why
			if ok then
				found = id
				break
			end
		end
		assert(found, tostring(code))
		assert(Build.remove(subject, found), "remove wall")
		subject.Character.HumanoidRootPart.Anchored = false
	end)
end
cycle()
task.wait(4)
local start = workspace:GetServerTimeNow()
snapshot("start", start)
for i = 1, 48 do
	cycle()
	if i % 8 == 0 then
		run("churn", churn)
		local created = false
		run("clan", function()
			local ok, code = Clan.create(subject, "Civilian", "Soak Group")
			assert(ok, tostring(code))
			created = true
			local added, addCode = Clan.addChannel(subject, "Civilian", "Squad")
			assert(added, tostring(addCode))
			assert(Clan.delete(subject, "Civilian"), "clan deletion")
			created = false
		end)
		if created then
			Clan.delete(subject, "Civilian")
		end
		print("[SOAK] CYCLE", i)
	end
	if i == 24 then
		task.wait(4)
		snapshot("middle", start)
	end
end
waitFor(function()
	return (workspace:GetServerTimeNow() - start) * C.Debug.Uptime.SoakTimeScale >= 86400
end, "24 hours equivalent", 150)
task.wait(4)
snapshot("end", start)
for name, number in count do
	print("[SOAK] COUNT", name, number, failures[name] or 0)
end
for name, number in failures do
	if not count[name] then
		print("[SOAK] COUNT", name, 0, number)
	end
end
print("[SOAK] COMPLETE", joins, leaves)
task.wait(1)
Studio:EndTest("Uptime soak complete")
