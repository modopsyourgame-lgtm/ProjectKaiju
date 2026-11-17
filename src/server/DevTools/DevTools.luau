--!nonstrict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local CollectionService = game:GetService("CollectionService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Rules = require(Shared:WaitForChild("DevTools"):WaitForChild("Rules"))
local SpawnPlacement = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnPlacement"))
local Radar = require(Shared:WaitForChild("Logic"):WaitForChild("Radar"))
local Profile = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local Catalog = require(Shared:WaitForChild("UnlockCatalog"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Assets = require(Shared:WaitForChild("Assets"))
local FieldPlacement = require(script.Parent.Parent:WaitForChild("Vehicle"):WaitForChild("FieldPlacement"))

local DevTools = { Priority = 115 }
local cfg = Config.Debug.DevTools
local services
local ownerUserId
local free, invulnerable, targets, characterConnections = {}, {}, {}, {}
local acceleration = 1
local spawnSlots = {}

function DevTools.getSpawnPlacement(player)
	local spawn = Config.Debug.TestSpawn
	local map = services.MapService
	if not cfg.Enabled or not spawn.Enabled or not map.isReady() then
		return nil
	end
	local slot = Rules.spawnSlot(spawnSlots, player)
	-- 슬롯 위치(x, z)를 먼저 정하고 높이는 "그 자리의 지면 높이"(높이 지형 D-377)에서 구한다: 슬롯은 한 줄로 수백 studs 퍼지므로 평탄지 가장자리·비탈에서도 땅에 묻히지 않게 한다
	local position =
		SpawnPlacement.testSpawnPosition({ x = spawn.X, y = 0, z = spawn.Z }, slot, spawn.Spacing, spawn.Columns)
	return CFrame.new(position.x, map.getGroundYAt(position.x, position.z) + Config.Spawn.SpawnHeightOffset, position.z)
end
local nextTarget = cfg.FirstTargetId

local function allowed(player)
	return player.Parent == Players and Rules.allowed(cfg, RunService:IsStudio(), player.UserId, ownerUserId)
end

local function rootOf(player)
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- (x, z) 위쪽에서 아래로 쏴서 찾은 지면(건물·다리 윗면 포함) 월드 Y. 못 찾으면 계획의 그 자리 지면 높이.
-- 레이 시작 높이 = 그 자리의 지면 높이 + CoordinateProbeHeight(높이 지형 D-377: 산 정상은 GroundY 보다 375 이상 높아 고정 시작점으로는 모자랄 수 있다).
local function surface(x, z, excluded)
	local probe = Config.Radar
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = excluded
	local planned = services.MapService.getGroundYAt(x, z)
	local hit = workspace:Raycast(
		Vector3.new(x, planned + probe.CoordinateProbeHeight, z),
		Vector3.new(0, -probe.CoordinateProbeDepth, 0),
		params
	)
	return if hit then hit.Position.Y else planned
end

local function move(player, point)
	local root = rootOf(player)
	if not root then
		return false, "캐릭터가 없습니다"
	end
	services.VehicleService.eject(player)
	local character = player.Character
	local bounds, size = character:GetBoundingBox()
	local currentFoot = bounds.Position - Vector3.new(0, size.Y / 2, 0)
	character:PivotTo(character:GetPivot() + (point - currentFoot))
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	return true, "이동 완료"
end

local function moveToGrid(player, x, z)
	local worldX, worldZ = Radar.cellCenter(Config.Map.Size, Config.Radar.GridScale, x, z)
	if worldX == nil or worldZ == nil then
		return false, "좌표는 000~999로 입력하세요"
	end
	return move(player, Vector3.new(worldX, surface(worldX, worldZ, { player.Character }), worldZ))
end

local function syncGod(player, character)
	local old = character:FindFirstChild("DevToolsProtection")
	if invulnerable[player] then
		if not old then
			local force = Instance.new("ForceField")
			force.Name = "DevToolsProtection"
			force.Visible = false
			force.Parent = character
		end
	elseif old then
		old:Destroy()
	end
end

function DevTools.hasFreeSummon(player)
	return free[player] == true and allowed(player)
end

function DevTools.timeScale()
	return 1 / acceleration
end

function DevTools.getTarget(id)
	local model = targets[id]
	local humanoid = model and model:FindFirstChildOfClass("Humanoid")
	return if humanoid and humanoid.Health > 0 and model.Parent ~= nil then model else nil
end

function DevTools.getTargets()
	local active = {}
	for id in targets do
		active[id] = DevTools.getTarget(id)
	end
	return active
end

function DevTools.summon(player, id)
	if not DevTools.hasFreeSummon(player) then
		return false, "Invalid"
	end
	local info = if type(id) == "string" and #id <= 100 then Vehicles.Info[id] else nil
	local root = rootOf(player)
	if not info or not root then
		return false, "Invalid"
	end
	local size = Assets.get(id).Size
	local x, z = root.CFrame.LookVector.X, root.CFrame.LookVector.Z
	local heading = CFrame.Angles(0, math.atan2(-x, -z), 0)
	local lift = Config.Vehicle.Summon.SpawnClearance
	local bottom
	if info.FlightModel == "FixedWing" then
		local plan = services.MapService.getPlan()
		if not plan then
			return false, "NotReady"
		end
		bottom = FieldPlacement.find({
			Root = root,
			Character = player.Character,
			Size = size,
			Replaced = services.VehicleService.getOwnedVehicles(player),
			Plan = plan,
			-- 서 있는 자리의 지면 높이(높이 지형 D-377: 활주로가 있는 공군기지 평탄지는 평지 GroundY 보다 높다)
			RunwayDirection = FieldPlacement.runwayDirection(
				plan,
				root,
				services.MapService.getGroundYAt(root.Position.X, root.Position.Z)
			),
			TakeoffDistance = Config.Aircraft.Stats[id].MinTakeoffDistance,
		})
		if not bottom then
			return false, "ShortRunway"
		end
	else
		local point = (CFrame.new(root.Position) * heading * CFrame.new(0, 0, -size[3] / 2 - cfg.NearbyOffset)).Position
		local y = surface(point.X, point.Z, { player.Character })
		local ship = Config.Ship.Stats[id]
		if ship then
			y = math.max(y, services.MapService.getWaterY()) - ship.Draft
			lift = 0
		end
		bottom = CFrame.new(point.X, y, point.Z) * heading
	end
	local model = services.VehicleService.summonForTest(id, bottom, { Owner = player, Lift = lift })
	return model ~= nil, if model then "Ok" else "Failed"
end

local function spawnTarget(player)
	local root = rootOf(player)
	if not root then
		return false, "캐릭터가 없습니다"
	end
	local count = 0
	for _ in targets do
		count += 1
	end
	if count >= cfg.MaxTargets then
		return false, "표적 상한에 도달했습니다"
	end
	local id = nextTarget
	nextTarget -= 1
	local model = Instance.new("Model")
	model.Name = "시험용 괴수 표적 " .. tostring(-id + cfg.FirstTargetId + 1)
	local part = Instance.new("Part")
	part.Name = "HumanoidRootPart"
	part.Anchored = true
	part.Size = Vector3.new(table.unpack(cfg.TargetSize))
	local point = (root.CFrame * CFrame.new(0, 0, -cfg.NearbyOffset)).Position
	part.Position = Vector3.new(point.X, surface(point.X, point.Z, { player.Character }) + part.Size.Y / 2, point.Z)
	part.Parent = model
	model.PrimaryPart = part
	local hp = Instance.new("Humanoid")
	hp.RequiresNeck = false
	hp.MaxHealth, hp.Health = cfg.TargetHealth, cfg.TargetHealth
	hp.Parent = model
	targets[id] = model
	CollectionService:AddTag(model, Names.Tag.CombatDummy)
	model.Parent = workspace
	hp.Died:Once(function()
		targets[id] = nil
		model:Destroy()
	end)
	return true, model.Name
end

local function nearby(model, point)
	return model:IsA("Model") and (model:GetPivot().Position - point).Magnitude <= cfg.CleanupRadius
end

local function cleanup(player)
	local root = rootOf(player)
	if not root then
		return false, "캐릭터가 없습니다"
	end
	local center = root.Position
	local count = 0
	for _, vehicle in CollectionService:GetTagged(Names.Tag.Vehicle) do
		if nearby(vehicle, center) and services.VehicleService.despawn(vehicle, "Server") then
			count += 1
		end
	end
	local builds = workspace:FindFirstChild(Names.Folder.PlayerBuilds)
	if builds then
		for _, model in builds:GetChildren() do
			local id = model:GetAttribute(Names.Attr.BuildId)
			if
				type(id) == "string"
				and nearby(model, center)
				and services.BuildService.removeStructure(id, "Server")
			then
				count += 1
			end
		end
	end
	Net.fireAllClients("DevTools.ClearDebris", center)
	return true, string.format("차량·건설물 %d개와 근처 잔해 정리", count)
end

local function modifyProfile(player, command, value)
	local points = Rules.integer(value, 1, cfg.MaxPointGrant)
	if command == "Points" and not points then
		return false, "지급할 포인트를 확인하세요"
	end
	local changedIds = {}
	local ok, changedOrCode, message = services.DataService.mutate(player, function(profile)
		if command == "Points" then
			local added = Profile.creditPoints(profile, points, Config.Points.MaxBalance)
			return added > 0, string.format("%dP 지급", added)
		end
		for id, item in Catalog.Items do
			if not item.DefaultUnlocked then
				local unlock = if command == "Unlock" then true else nil
				if profile.Unlocked[id] ~= unlock then
					profile.Unlocked[id] = unlock
					table.insert(changedIds, id)
				end
			end
		end
		return #changedIds > 0, string.format("해금 %d개 변경", #changedIds)
	end, { Reason = "DevTools" })
	if not ok then
		return false,
			if changedOrCode == "NotLoaded"
				then "프로필을 불러오는 중입니다"
				else "잠시 후 다시 시도하세요"
	end
	if changedOrCode then
		for _, id in changedIds do
			services.ShopService.UnlockChanged:Fire(player, id)
		end
	end
	return true, message
end

local function execute(player, command, first, second)
	if not allowed(player) then
		warn(string.format("[DevTools] 권한 없는 요청 거부 UserId=%d", player.UserId))
		return false, "권한 없음"
	end
	if command == "Access" then
		return true, ""
	end
	if command == "Visit" or command == "Bring" then
		local target = if type(first) == "number"
				and math.abs(first) < math.huge
				and first == math.floor(first)
			then Players:GetPlayerByUserId(first)
			else nil
		if not target or target == player then
			return false, "다른 플레이어를 선택하세요"
		end
		local moved, anchor = player, target
		if command == "Bring" then
			moved, anchor = target, player
		end
		local root = rootOf(anchor)
		if not root then
			return false, "대상의 캐릭터가 없습니다"
		end
		local point = (root.CFrame * CFrame.new(cfg.NearbyOffset, 0, 0)).Position
		return move(
			moved,
			Vector3.new(point.X, surface(point.X, point.Z, { anchor.Character, moved.Character }), point.Z)
		)
	elseif command == "Grid" then
		local max = Config.Radar.GridScale - 1
		return moveToGrid(player, Rules.integer(first, 0, max), Rules.integer(second, 0, max))
	elseif command == "Landmark" then
		local index = Rules.integer(first, 1, #cfg.Landmarks)
		local landmark = index and cfg.Landmarks[index]
		if not landmark then
			return false, "지점을 선택하세요"
		end
		return moveToGrid(player, landmark[2], landmark[3])
	elseif command == "Faction" then
		local previous = services.FactionService.getFaction(player)
		local ok = services.FactionService.assign(player, first)
		if ok and previous ~= first and services.SpawnService.getPhase(player) ~= "Spawning" then
			services.MonsterService.confirmSelection(player)
			services.SpawnService.respawnNow(player)
		end
		return ok, if ok then "진영 변경 완료" else "잘못된 진영"
	elseif command == "Respawn" then
		services.MonsterService.confirmSelection(player)
		return services.SpawnService.respawnNow(player), "부활 요청"
	elseif command == "Points" or command == "Unlock" or command == "Reset" then
		return modifyProfile(player, command, first)
	elseif command == "God" then
		invulnerable[player] = not invulnerable[player]
		if player.Character then
			syncGod(player, player.Character)
		end
		return true, if invulnerable[player] then "무적 켬" else "무적 끔"
	elseif command == "Heal" then
		local character = player.Character
		local hp = character and character:FindFirstChildOfClass("Humanoid")
		if not hp or hp.Health <= 0 then
			return false, "살아 있는 캐릭터가 없습니다"
		end
		hp.Health = hp.MaxHealth
		local vehicle = services.VehicleService.seatedVehicleOf(character)
		local info = services.VehicleService.getVehicleInfo(vehicle)
		if info then
			services.VehicleService.repair(vehicle, info.MaxHealth)
		end
		return true, "내 체력과 탑승 차량 체력 회복"
	elseif command == "Free" then
		free[player] = not free[player]
		return true, if free[player] then "무료 소환 켬" else "무료 소환 끔"
	elseif command == "Summon" then
		local ok, code = DevTools.summon(player, first)
		return ok,
			if code == "ShortRunway"
				then "이륙 거리 부족"
				elseif ok then "차량 소환 완료"
				else "무료 소환 토글 또는 차량을 확인하세요"
	elseif command == "Target" then
		return spawnTarget(player)
	elseif command == "ClearTargets" then
		for _, model in targets do
			model:Destroy()
		end
		table.clear(targets)
		return true, "시험 표적 제거"
	elseif command == "Speed" then
		local value = Rules.integer(first, 1, cfg.MaxSpeedup)
		if not value then
			return false, "시간 배율 범위를 확인하세요"
		end
		local previous = acceleration
		acceleration = value
		services.BaseService.rescaleRebuilds(previous / value)
		services.FarmService.rescaleRefills(previous / value)
		services.DestructionService.rescaleRestores(1 / previous, 1 / value)
		return true, string.format("서버 타이머 %d배", value)
	elseif command == "Cleanup" then
		return cleanup(player)
	elseif command == "Info" then
		return true, Stats:GetTotalMemoryUsageMb()
	end
	return false, "알 수 없는 명령"
end

local function grantPanel(player)
	if not allowed(player) or characterConnections[player] then
		return
	end
	characterConnections[player] = player.CharacterAdded:Connect(function(character)
		syncGod(player, character)
	end)
	player:SetAttribute("DevToolsAllowed", true)
end

function DevTools.Init(ctx)
	services = ctx.Services
	ownerUserId = if game.CreatorType == Enum.CreatorType.User and game.CreatorId > 0 then game.CreatorId else nil
	Net.event("DevTools.ClearDebris")
	Net.onServerInvoke("DevTools.Command", execute)
	Players.PlayerAdded:Connect(grantPanel)
	Players.PlayerRemoving:Connect(function(player)
		free[player], invulnerable[player], spawnSlots[player] = nil, nil, nil
		local connection = characterConnections[player]
		if connection then
			connection:Disconnect()
		end
		characterConnections[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		grantPanel(player)
	end
end

function DevTools.Start()
	if RunService:IsStudio() or game.CreatorType ~= Enum.CreatorType.Group or game.CreatorId <= 0 then
		return
	end
	local ok, group = pcall(function()
		return game:GetService("GroupService"):GetGroupInfoAsync(game.CreatorId)
	end)
	if not ok then
		warn("[DevTools] 그룹 소유자 UserId 조회 실패: " .. tostring(group))
		return
	end
	local owner = if type(group) == "table" then group.Owner else nil
	if type(owner) == "table" and type(owner.Id) == "number" and owner.Id > 0 and owner.Id % 1 == 0 then
		ownerUserId = owner.Id
		for _, player in Players:GetPlayers() do
			grantPanel(player)
		end
	end
end

return DevTools
