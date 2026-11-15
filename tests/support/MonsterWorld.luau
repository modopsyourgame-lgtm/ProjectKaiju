--!nonstrict
-- 5단계(5a) 괴수 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-5a.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.monster 를 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
--   · 가짜 괴수 캐릭터: 루트(HumanoidRootPart)·Body·Humanoid·Attribute 8개+Faction·태그(Monster, 파트마다 MonsterBody). Assets/Monsters 의 몸 크기를 쓴다.
--   · (서버) 가짜 workspace:GetPartBoundsInRadius + 전역 OverlapParams (workspace 아래 CanQuery 파트의 축 정렬 박스와 구 교차, 필터·MaxParts, 호출 기록)
--   · (서버) 가짜 Humanoid: Instance.new("Humanoid") 가 체력 규칙(Health 범위·MaxHealth·TakeDamage·Died)을 가진 가짜가 된다. 몸 관련 속성(HipHeight·WalkSpeed·JumpPower
--     등)을 쓴 기록이 남는다(world.humanoidWrites). 체력 규칙은 CombatWorld 의 Humanoid 를 그대로 쓴다(world.humanoidCalls·fireDied 도 같다).
--   · (서버·클라이언트) 모델 GetBoundingBox/GetExtentsSize(축 정렬 합집합), CollectionService:GetInstanceAddedSignal/GetInstanceRemovedSignal
--     (태그를 가진 인스턴스가 workspace 에 들어오거나 태그가 붙으면 Added, 나가거나 태그가 떨어지면 Removed — 인스턴스·태그 쌍마다 한 번씩)
--   · (서버) 가짜 서비스 확장: ShopService(getUpgradeLevel·setUpgradeLevel·UpgradeChanged·기본 해금 괴수 3종), MapService(isNavigable 주입·괴수 스폰 점·pickSpawn 주입·Ready),
--     SpawnService(registerSpawnGate·recheckSpawns 기록, 등록한 공급자 호출 도우미)
--   · (클라이언트) Player.CameraMaxZoomDistance/CameraMinZoomDistance(기본 128/0.5)와 변경 기록, 마우스 왼쪽 입력, 카메라 방향, 로컬/원격 괴수 캐릭터, CollectionService
-- 흉내 내지 않는 것: 물리·충돌·회전한 파트(박스는 항상 축 정렬, CFrame 의 위치만 쓴다)·Humanoid 의 이동·수영·점프·HipHeight 가 만드는 실제 높이.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
--         monster = { fakes = { "SpawnService", "ShopService", "MapService", "PointsService" }, spawnPoints = "default" },   -- 또는 monster = true
--     })
--     world.init(); world.start()
--     local player = world.addPlayer("A")
--     local model, humanoid = world.spawnMonster(player, "Bio_Sea_T1")       -- 진영 선택(FactionService 가 있으면) + 괴수 몸 + 가짜 SpawnService 에 스폰 알림
--     local model2 = world.addMonster(player, { monsterId = "Bio_Land_T1", position = Vector3.new(0, 30, 0), health = 500 })   -- 몸만 만든다(알림 없음)
--     world.fakes.MapService.setNavigable(function(x, z) return x > 0 end)   -- 물 판정 주입
--     world.fakes.ShopService.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 3)   -- UpgradeChanged 발화(조용히: 마지막 인자 true)
--     world.partBoundsCalls[1].Position ...                                   -- 서비스가 workspace:GetPartBoundsInRadius 를 부른 기록
-- opts.monster = true | { fakes = 이름 목록 | "all", diedMode = "immediate"|"deferred"|"manual", spawnPoints = 점 목록 | "default" }.
--     opts.combat 를 안 주면 { fakes, diedMode } 로 전투 부품을 같이 켠다. 전투 부품의 지연 큐 규칙(world.flush 등)이 그대로 적용된다.
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "MonsterController" }, monster = true })
--     local model = world.addLocalMonster({ monsterId = "Bio_Land_T1" })    -- 내 캐릭터 = 괴수 몸(Player.Character). world.setAlive(true) 는 4단계 것을 그대로 쓴다
--     world.mouse1Down(); world.step(0.5); world.mouse1Up()                 -- 마우스 왼쪽(= world.input.press("MouseButton1"))
--     world.aimCamera(Vector3.new(0, 0, -1))                                -- 카메라가 그 방향을 본다(CFrame.LookVector)
--     world.zoomLog                                                          -- Player 줌 거리를 바꾼 기록 { { Name, Value }, ... }

local MapWorld = require("./MapWorld")
local CombatWorld = require("./CombatWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local MonsterWorld = {}

local DEFAULT_MONSTER_ID = "Bio_Land_T1" -- addMonster 에 괴수 ID 를 안 줬을 때(시험 편의 값)
local DEFAULT_FAMILY = "Bio" -- 데이터에 없는 ID 일 때의 기본(시험 편의 값)
local DEFAULT_HABITAT = "Land"
local DEFAULT_TIER = 1
local DEFAULT_BODY_SIZE = { 14, 26, 10 } -- Assets/Monsters 에 없는 ID 일 때의 몸 크기(시험 편의 값)
local DEFAULT_START_POSITION = { 0, 30, 0 } -- addMonster 의 기본 위치(시험 편의 값)
local ENGINE_DEFAULT_HEALTH = 100 -- Instance.new("Humanoid") 의 엔진 기본 체력(MaxHealth = Health = 100)
local ENGINE_DEFAULT_MAX_ZOOM = 128 -- 엔진 기본 Player.CameraMaxZoomDistance
local ENGINE_DEFAULT_MIN_ZOOM = 0.5 -- 엔진 기본 Player.CameraMinZoomDistance
local DEFAULT_POSE_X = 0 -- 가짜 MapService.pickSpawn 의 기본 위치(시험 편의 값)
local DEFAULT_POSE_Z = 0

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

----------------------------------------------------------------------
-- 순수 도우미
----------------------------------------------------------------------

-- 3a 계획의 괴수 스폰 점 모양({ Id, Faction, x, z, Yaw, Surface })을 얼려서 만든다.
function MonsterWorld.spawnPoint(id, x, z, yaw, surface)
	return table.freeze({
		Id = id,
		Faction = "Monster",
		x = x,
		z = z,
		Yaw = yaw or 0,
		Surface = surface or "Land",
	})
end

-- 기본 괴수 스폰 점(육지 2개 + 바다 2개, 시험용 좌표)
function MonsterWorld.defaultSpawnPoints()
	return {
		MonsterWorld.spawnPoint("K:0001", 200, 200, 0, "Land"),
		MonsterWorld.spawnPoint("K:0002", 240, 200, 90, "Land"),
		MonsterWorld.spawnPoint("K:0003", -300, -300, 180, "Sea"),
		MonsterWorld.spawnPoint("K:0004", -340, -300, 270, "Sea"),
	}
end

-- 파트 목록 → 축 정렬 합집합 박스. 돌려주는 값: CFrame(중심, 회전 없음), Vector3(크기). 파트가 없으면 (항등, 0 벡터).
function MonsterWorld.boundingBox(parts)
	if #parts == 0 then
		return CFrame.identity, Vector3.zero
	end
	local minX, minY, minZ = math.huge, math.huge, math.huge
	local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
	for _, part in parts do
		local center, size = part.CFrame.Position, part.Size
		minX = math.min(minX, center.X - size.X / 2)
		maxX = math.max(maxX, center.X + size.X / 2)
		minY = math.min(minY, center.Y - size.Y / 2)
		maxY = math.max(maxY, center.Y + size.Y / 2)
		minZ = math.min(minZ, center.Z - size.Z / 2)
		maxZ = math.max(maxZ, center.Z + size.Z / 2)
	end
	return CFrame.new((minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2),
		Vector3.new(maxX - minX, maxY - minY, maxZ - minZ)
end

-- 구(center, radius)와 축 정렬 박스(boxCenter, size)가 닿는가(경계 포함)
function MonsterWorld.sphereTouchesBox(center, radius, boxCenter, size)
	local sum = 0
	for _, axis in { "X", "Y", "Z" } do
		local gap = math.abs(center[axis] - boxCenter[axis]) - size[axis] / 2
		if gap > 0 then
			sum += gap * gap
		end
	end
	return sum <= radius * radius
end

local function isUnder(instance, root)
	local current = instance
	local guard = 0
	while current ~= nil do
		if current == root then
			return true
		end
		current = current.Parent
		guard += 1
		if guard > 1000 then
			error("MonsterWorld: 부모 사슬이 너무 길다(순환?)")
		end
	end
	return false
end

local function matchesFilter(part, list)
	for _, entry in list do
		if isUnder(part, entry) then
			return true
		end
	end
	return false
end

-- deps = { names, config(Config.Monster 를 가진 표), monsters(Data/Unlocks/Monsters), assets(Assets/Monsters) }
-- o = { monsterId, family, habitat, tier, bodySize, rootSize, detectionRange, attackCooldown, faction, attrs = { [Attr 이름] = 값 } }
-- 돌려주는 값: { MonsterId, Family, Habitat, Tier, BodySize = {x,y,z}, RootSize = {x,y,z}, Attrs = { [Attr 이름] = 값 } }
-- 감지 범위·공격 간격은 "계열 × Tier × 서식지" 의 단순 곱(환경·업그레이드 없음)이다. 정확한 값이 필요한 시험은 o 로 직접 준다.
function MonsterWorld.describe(deps, o)
	o = o or {}
	local id = o.monsterId or DEFAULT_MONSTER_ID
	local def = deps.monsters[id]
	local family = o.family or (def and def.Family) or DEFAULT_FAMILY
	local habitat = o.habitat or (def and def.Habitat) or DEFAULT_HABITAT
	local tier = o.tier or (def and def.Tier) or DEFAULT_TIER
	local asset = deps.assets[id]
	local body = o.bodySize or (asset and asset.Size) or DEFAULT_BODY_SIZE
	local root = o.rootSize
	if root == nil and asset ~= nil and asset.Parts ~= nil and asset.Parts[1] ~= nil then
		root = asset.Parts[1].Size
	end
	root = root or deps.config.Monster.Body.DefaultRootSize

	local monsterConfig = deps.config.Monster
	local detection = o.detectionRange
	local cooldown = o.attackCooldown
	if detection == nil or cooldown == nil then
		local familyRow = monsterConfig.Family[family]
		local tierRow = monsterConfig.Tier[tier]
		local habitatRow = monsterConfig.Habitat[habitat]
		if familyRow == nil or tierRow == nil or habitatRow == nil then
			error(
				string.format(
					"MonsterWorld.describe: Config.Monster 에 없는 계열·Tier·서식지(%s, %s, %s). detectionRange/attackCooldown 을 직접 주거나 있는 값을 쓴다",
					tostring(family),
					tostring(tier),
					tostring(habitat)
				),
				2
			)
		end
		detection = detection or (familyRow.DetectionRange * tierRow.DetectionRange * habitatRow.DetectionRange)
		cooldown = cooldown or (familyRow.AttackCooldown / (tierRow.AttackRate * habitatRow.AttackRate))
	end

	local attr = deps.names.Attr
	local attrs = {
		[attr.MonsterId] = id,
		[attr.MonsterFamily] = family,
		[attr.MonsterHabitat] = habitat,
		[attr.MonsterTier] = tier,
		[attr.DetectionRange] = detection,
		[attr.MonsterAttackCooldown] = cooldown,
		[attr.MonsterOffWater] = false,
		[attr.MonsterAttackSeq] = 0,
		[attr.Faction] = o.faction or "Monster",
	}
	for name, value in o.attrs or {} do
		attrs[name] = value
	end
	return {
		MonsterId = id,
		Family = family,
		Habitat = habitat,
		Tier = tier,
		BodySize = body,
		RootSize = root,
		Attrs = attrs,
	}
end

----------------------------------------------------------------------
-- CollectionService 확장: GetInstanceAddedSignal / GetInstanceRemovedSignal
-- service = MapWorld.newCollectionService 로 만든 것(자리에서 덧입힌다). opts = { isLive(instance), newSignal() }
-- 돌려주는 값: { sync(root) } — 부모가 바뀔 때(root 와 그 자손의 태그가 세계에 들어왔는지·나갔는지) 세계가 부른다.
----------------------------------------------------------------------
function MonsterWorld.wrapCollectionService(service, opts)
	local original = {
		AddTag = service.AddTag,
		RemoveTag = service.RemoveTag,
		GetTags = service.GetTags,
	}
	local announced = setmetatable({}, { __mode = "k" }) -- 인스턴스 → { [태그] = true } (Added 를 이미 알렸다)
	local addedSignals, removedSignals = {}, {}

	local function lazy(map, tag)
		local signal = map[tag]
		if signal == nil then
			signal = opts.newSignal()
			map[tag] = signal
		end
		return signal
	end

	local function syncOne(instance)
		local live = opts.isLive(instance)
		local seen = announced[instance]
		for _, tag in original.GetTags(service, instance) do
			local known = seen ~= nil and seen[tag] == true
			if live and not known then
				if seen == nil then
					seen = {}
					announced[instance] = seen
				end
				seen[tag] = true
				if addedSignals[tag] ~= nil then
					addedSignals[tag]:Fire(instance)
				end
			elseif not live and known then
				seen[tag] = nil
				if removedSignals[tag] ~= nil then
					removedSignals[tag]:Fire(instance)
				end
			end
		end
	end

	local function sync(root)
		syncOne(root)
		for _, descendant in root:GetDescendants() do
			syncOne(descendant)
		end
	end

	function service.AddTag(self, instance, tag)
		original.AddTag(self, instance, tag)
		syncOne(instance)
	end

	function service.RemoveTag(self, instance, tag)
		original.RemoveTag(self, instance, tag)
		local seen = announced[instance]
		if seen ~= nil and seen[tag] == true then
			seen[tag] = nil
			if removedSignals[tag] ~= nil then
				removedSignals[tag]:Fire(instance)
			end
		end
	end

	function service.GetInstanceAddedSignal(_self, tag)
		if type(tag) ~= "string" then
			error("CollectionService:GetInstanceAddedSignal: 태그는 문자열이어야 한다", 2)
		end
		return lazy(addedSignals, tag)
	end

	function service.GetInstanceRemovedSignal(_self, tag)
		if type(tag) ~= "string" then
			error("CollectionService:GetInstanceRemovedSignal: 태그는 문자열이어야 한다", 2)
		end
		return lazy(removedSignals, tag)
	end

	return { sync = sync }
end

-- 인스턴스 하나와 그 자손 중 BasePart 처럼 보이는 것(Size·CFrame 이 있고 Terrain 이 아닌 것)
local function partsUnder(instance)
	local out = {}
	local function consider(candidate)
		if candidate.ClassName ~= "Terrain" and candidate.Size ~= nil and candidate.CFrame ~= nil then
			table.insert(out, candidate)
		end
	end
	consider(instance)
	for _, descendant in instance:GetDescendants() do
		consider(descendant)
	end
	return out
end

-- 모델에 GetBoundingBox/GetExtentsSize 를 붙인다(methods = 세계의 Instance 메서드 표)
local function installBoundingBox(methods)
	function methods.GetBoundingBox(self)
		return MonsterWorld.boundingBox(partsUnder(self))
	end
	function methods.GetExtentsSize(self)
		local _, size = MonsterWorld.boundingBox(partsUnder(self))
		return size
	end
	function methods.GetScale(self)
		return self._kaijuScale or 1
	end
	function methods.ScaleTo(self, scale)
		local factor = scale / methods.GetScale(self)
		local center = MonsterWorld.boundingBox(partsUnder(self))
		for _, part in partsUnder(self) do
			part.Size *= factor
			part.CFrame += (part.CFrame.Position - center.Position) * (factor - 1)
		end
		self._kaijuScale = scale
	end
end

----------------------------------------------------------------------
-- 서버 가짜 서비스 확장(world.fakes 의 가짜들을 자리에서 넓힌다)
----------------------------------------------------------------------
function MonsterWorld.extendFakes(world, fakes, monsterOpts)
	local spawnFake = fakes.SpawnService
	if spawnFake ~= nil then
		spawnFake.gates = {} -- key → fn(player, faction) → boolean
		spawnFake.gateRegistrations = {} -- { key, fn } 등록 순서
		spawnFake.recheckCalls = 0 -- recheckSpawns 호출 횟수

		function spawnFake.registerSpawnGate(key, fn)
			if type(key) ~= "string" or key == "" then
				error("registerSpawnGate: key 는 비어 있지 않은 문자열이어야 한다", 2)
			end
			if type(fn) ~= "function" then
				error("registerSpawnGate: fn 은 함수여야 한다", 2)
			end
			spawnFake.gates[key] = fn
			table.insert(spawnFake.gateRegistrations, { key = key, fn = fn })
			return function()
				if spawnFake.gates[key] == fn then
					spawnFake.gates[key] = nil
				end
			end
		end

		function spawnFake.recheckSpawns()
			spawnFake.recheckCalls += 1
		end

		-- 진짜 tryBegin 과 같은 평가: 게이트마다 pcall, true 면 보류. 오류·비불리언은 "열림"이다. 키 순서로 평가한다(결정적).
		function spawnFake.gatesHold(player, faction)
			local keys = {}
			for key in spawnFake.gates do
				table.insert(keys, key)
			end
			table.sort(keys)
			for _, key in keys do
				local ok, result = pcall(spawnFake.gates[key], player, faction)
				if ok and result == true then
					return true
				end
			end
			return false
		end

		-- 등록된 공급자 중 가장 나중 것(같은 faction·kind 는 교체되므로). kind = "Spawn" | "Character". 없으면 nil.
		function spawnFake.provider(kind, faction)
			for index = #spawnFake.providers, 1, -1 do
				local entry = spawnFake.providers[index]
				if entry.kind == kind and entry.faction == faction then
					return entry.fn
				end
			end
			return nil
		end

		function spawnFake.providerCount(kind, faction)
			local count = 0
			for _, entry in spawnFake.providers do
				if entry.kind == kind and entry.faction == faction then
					count += 1
				end
			end
			return count
		end
	end

	local shopFake = fakes.ShopService
	if shopFake ~= nil then
		local monsters = world.load("Shared/Data/Unlocks/Monsters")
		shopFake.levels = {} -- player → { [monsterId] = { [upgradeId] = level } }
		local baseIsUnlocked = shopFake.isUnlocked

		-- 기본 해금 괴수는 처음부터 해금(진짜 ShopService 와 같다). 그 밖은 setUnlocked/unlock 으로만.
		function shopFake.isUnlocked(player, itemId)
			if baseIsUnlocked(player, itemId) then
				return true
			end
			local def = type(itemId) == "string" and monsters[itemId] or nil
			return def ~= nil and def.DefaultUnlocked == true
		end

		function shopFake.getUpgradeLevel(player, monsterId, upgradeId)
			local byMonster = shopFake.levels[player]
			local byUpgrade = byMonster ~= nil and byMonster[monsterId] or nil
			return byUpgrade ~= nil and byUpgrade[upgradeId] or 0
		end

		-- 레벨을 정한다. silent 가 true 가 아니면 UpgradeChanged(player, monsterId, upgradeId, level) 를 발화한다(진짜는 구매가 끝난 맨 마지막에 발화).
		function shopFake.setUpgradeLevel(player, monsterId, upgradeId, level, silent)
			local byMonster = shopFake.levels[player]
			if byMonster == nil then
				byMonster = {}
				shopFake.levels[player] = byMonster
			end
			local byUpgrade = byMonster[monsterId]
			if byUpgrade == nil then
				byUpgrade = {}
				byMonster[monsterId] = byUpgrade
			end
			byUpgrade[upgradeId] = level
			if silent ~= true then
				shopFake.UpgradeChanged:Fire(player, monsterId, upgradeId, level)
			end
		end
	end

	local mapFake = fakes.MapService
	if mapFake ~= nil then
		mapFake.navigableFn = nil
		mapFake.navigableCalls = 0 -- isNavigable 호출 횟수
		mapFake.pickSpawnFn = nil
		mapFake.pickSpawnCalls = {} -- pickSpawn(faction) 호출 기록(faction 문자열, 호출 순서)

		-- 물 판정(MapService.isNavigable)을 주입한다. 불리언(전부 그 값) | 함수 fn(x, z) | 박스 { minX, maxX, minZ, maxZ }(안이면 true). nil 이면 주입을 지운다(전부 false).
		function mapFake.setNavigable(source)
			if source == nil or type(source) == "function" then
				mapFake.navigableFn = source
			elseif type(source) == "boolean" then
				mapFake.navigableFn = function()
					return source
				end
			elseif type(source) == "table" then
				mapFake.navigableFn = function(x, z)
					return x >= source.minX and x <= source.maxX and z >= source.minZ and z <= source.maxZ
				end
			else
				error("setNavigable: 불리언·함수·박스 표만 받는다", 2)
			end
		end

		-- 진짜처럼 계획이 없으면 false. 주입이 없으면 false(전부 육지).
		function mapFake.isNavigable(x, z)
			mapFake.navigableCalls += 1
			if mapFake.plan == nil or mapFake.navigableFn == nil then
				return false
			end
			return mapFake.navigableFn(x, z) == true
		end

		-- 괴수 스폰 점 목록(plan.Spawn.Monster)을 바꾼다. 계획 표는 얼어 있어서 얕은 복사로 새로 만든다. 계획이 없으면 오류.
		function mapFake.setMonsterSpawns(points)
			if mapFake.plan == nil then
				error("setMonsterSpawns: 가짜 MapService 에 계획이 없다", 2)
			end
			local spawn = table.clone(mapFake.plan.Spawn)
			spawn.Monster = table.freeze(table.clone(points))
			local plan = table.clone(mapFake.plan)
			plan.Spawn = table.freeze(spawn)
			mapFake.plan = table.freeze(plan)
		end

		-- pickSpawn 주입: fn(faction) → Pose({ x, y, z, Yaw, Surface }) | nil. nil 이면 기본으로 돌아간다.
		function mapFake.setPickSpawn(fn)
			mapFake.pickSpawnFn = fn
		end

		-- 진짜 MapService.pickSpawn 처럼 계획이 없으면 nil, 있으면 항상 유한한 Pose(기본 = 폴백 위치 한 점. 시험 값).
		function mapFake.pickSpawn(faction)
			table.insert(mapFake.pickSpawnCalls, faction)
			if mapFake.plan == nil then
				return nil
			end
			if mapFake.pickSpawnFn ~= nil then
				return mapFake.pickSpawnFn(faction)
			end
			return {
				x = DEFAULT_POSE_X,
				y = mapFake.plan.GroundY + world.Config.Spawn.SpawnHeightOffset,
				z = DEFAULT_POSE_Z,
				Yaw = 0,
				Surface = "Land",
			}
		end

		local points = monsterOpts.spawnPoints
		if points == "default" then
			points = MonsterWorld.defaultSpawnPoints()
		end
		if points ~= nil and mapFake.plan ~= nil then
			mapFake.setMonsterSpawns(points)
		end
	end
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.monster 일 때 전투 부품 설치 직후 한 번 부른다). hooks = { methods, isLive }
----------------------------------------------------------------------
local HUMANOID_DEFAULTS = {
	-- 엔진 기본값. 몸 관련 속성만 쓰기를 기록한다(체력은 CombatWorld 의 Humanoid 규칙을 그대로 쓴다).
	HipHeight = 0,
	AutoRotate = true,
	RequiresNeck = true,
	BreakJointsOnDeath = true,
	UseJumpPower = true,
	JumpPower = 50,
	JumpHeight = 7.2,
	WalkSpeed = 16,
	DisplayName = "",
	NameDisplayDistance = 100,
	HealthDisplayDistance = 100,
}

function MonsterWorld.installServer(world, monsterOpts, hooks)
	local Enum = world.Enum
	world.monsterOpts = monsterOpts

	----- 태그 시그널 + 모델 경계 상자 -----
	local events = MonsterWorld.wrapCollectionService(world.CollectionService, {
		isLive = hooks.isLive,
		newSignal = function()
			return world.newSignal()
		end,
	})
	world.parentHook = events.sync
	installBoundingBox(hooks.methods)

	----- OverlapParams + workspace:GetPartBoundsInRadius -----
	world.partBoundsCalls = {} -- { Index, Position, Radius, FilterType, Filter(호출 시점 사본), MaxParts, Result(파트 목록) }
	world.OverlapParams = {
		new = function()
			local params = world.newRaycastParams() -- FilterType(기본 Exclude)·FilterDescendantsInstances(사본 규칙) 를 그대로 쓴다
			params.MaxParts = 0 -- 0 = 제한 없음(엔진 기본)
			return params
		end,
	}

	local function collectQueryParts(root, out)
		for _, child in root:GetChildren() do
			if child.ClassName ~= "Terrain" and child.Size ~= nil and child.CFrame ~= nil then
				table.insert(out, child)
			end
			collectQueryParts(child, out)
		end
	end

	world.workspace.GetPartBoundsInRadius = function(_self, position, radius, params)
		if not MapWorld.isVector3(position) then
			error("가짜 GetPartBoundsInRadius: position 은 Vector3 여야 한다", 2)
		end
		if type(radius) ~= "number" or radius ~= radius or radius < 0 then
			error("가짜 GetPartBoundsInRadius: radius 는 0 이상의 숫자여야 한다", 2)
		end
		params = params or world.OverlapParams.new()
		local list = params.FilterDescendantsInstances or {}
		local includeMode = params.FilterType == Enum.RaycastFilterType.Include
		local candidates = {}
		collectQueryParts(world.workspace, candidates)
		local found = {}
		for _, part in candidates do
			if part.CanQuery ~= false then
				local listed = matchesFilter(part, list)
				if listed == includeMode then
					if MonsterWorld.sphereTouchesBox(position, radius, part.CFrame.Position, part.Size) then
						table.insert(found, part)
					end
				end
			end
		end
		local maxParts = params.MaxParts
		if type(maxParts) == "number" and maxParts > 0 and #found > maxParts then
			found = table.move(found, 1, maxParts, 1, {})
		end
		table.insert(world.partBoundsCalls, {
			Index = #world.partBoundsCalls + 1,
			Position = position,
			Radius = radius,
			FilterType = params.FilterType,
			Filter = list,
			MaxParts = maxParts,
			Result = table.clone(found),
		})
		return found
	end

	function world.clearPartBoundsCalls()
		table.clear(world.partBoundsCalls)
	end

	----- Humanoid: 체력 규칙(CombatWorld) + 몸 속성 쓰기 기록 -----
	local writes = setmetatable({}, { __mode = "k" }) -- Humanoid → { { Name, Value }, ... }
	local scratch = world.newInstance("Folder", "MonsterWorldScratch") -- 부모 없는 폴더(세계 밖). Humanoid 하나를 얻는 데만 쓴다

	-- 체력 규칙을 가진 가짜 Humanoid(부모 없음). health = MaxHealth = Health(생략하면 엔진 기본 100).
	function world.newFakeHumanoid(health, diedMode)
		local model, humanoid = world.addDummy(Vector3.zero, health or ENGINE_DEFAULT_HEALTH, {
			parent = scratch,
			diedMode = diedMode,
		})
		for _, part in model:GetChildren() do
			if part ~= humanoid then
				world.removeTarget(part) -- 더미 파트는 레이캐스트 표적이 아니다
			end
		end
		world.CollectionService:RemoveTag(model, world.load("Shared/Names").Tag.CombatDummy)
		humanoid.Parent = nil

		local log = {}
		writes[humanoid] = log
		for name, default in HUMANOID_DEFAULTS do
			local value = default
			world.defineGetter(humanoid, name, function()
				return value
			end)
			world.defineSetter(humanoid, name, function(newValue)
				value = newValue
				table.insert(log, { Name = name, Value = newValue })
			end)
		end
		local cameraOffset = Vector3.zero
		local distanceType = Enum.HumanoidDisplayDistanceType.Viewer
		local healthType = Enum.HumanoidHealthDisplayType.DisplayWhenDamaged
		local function track(name, get, set)
			world.defineGetter(humanoid, name, get)
			world.defineSetter(humanoid, name, function(newValue)
				set(newValue)
				table.insert(log, { Name = name, Value = newValue })
			end)
		end
		track("CameraOffset", function()
			return cameraOffset
		end, function(newValue)
			cameraOffset = newValue
		end)
		track("DisplayDistanceType", function()
			return distanceType
		end, function(newValue)
			distanceType = newValue
		end)
		track("HealthDisplayType", function()
			return healthType
		end, function(newValue)
			healthType = newValue
		end)
		return humanoid
	end

	-- 그 Humanoid 에 속성을 쓴 기록(쓴 순서). 시험이 훑는 용도라서 사본을 준다.
	function world.humanoidWrites(humanoid)
		return table.clone(writes[humanoid] or {})
	end

	-- 가장 최근에 쓴 값(쓴 적이 없으면 nil)
	function world.lastHumanoidWrite(humanoid, name)
		local log = writes[humanoid] or {}
		for index = #log, 1, -1 do
			if log[index].Name == name then
				return log[index].Value
			end
		end
		return nil
	end

	local originalNew = world.InstanceLib.new
	function world.InstanceLib.new(className, parent)
		if className == "Humanoid" and parent == nil then
			return world.newFakeHumanoid()
		end
		return originalNew(className, parent)
	end

	----- 괴수 캐릭터 -----
	local function deps()
		return {
			names = world.load("Shared/Names"),
			config = world.Config,
			monsters = world.load("Shared/Data/Unlocks/Monsters"),
			assets = world.load("Shared/Assets/Monsters"),
		}
	end

	-- 가짜 괴수 캐릭터를 만든다(진영·스폰 알림 없이 몸만). o = MonsterWorld.describe 의 옵션 + { position, health, maxHealth, diedMode, noTags }.
	-- 몸: HumanoidRootPart(Config.Monster.Body 의 충돌·투명 설정) + Body(Assets 크기) + Humanoid + Attribute + 태그(Monster 는 Model, MonsterBody 는 파트마다).
	-- Attribute·태그를 먼저 붙인 뒤 workspace 에 둔다(진짜 MonsterBody 가 부모 없이 만들고 SpawnService 가 두는 순서). player.Character = 모델. 돌려주는 값: 모델, Humanoid
	function world.addMonster(player, o)
		o = o or {}
		local d = deps()
		local info = MonsterWorld.describe(d, o)
		local bodyConfig = d.config.Monster.Body
		local position = o.position
			or Vector3.new(DEFAULT_START_POSITION[1], DEFAULT_START_POSITION[2], DEFAULT_START_POSITION[3])

		local model = world.newInstance("Model", player.Name)
		local function newPart(name, size, isRoot)
			local part = world.newInstance("Part", name)
			part.Size = Vector3.new(size[1], size[2], size[3])
			part.CFrame = CFrame.new(position)
			part.Anchored = false
			part.CanQuery = true
			if isRoot then
				part.CanCollide = bodyConfig.RootCanCollide
				part.Transparency = bodyConfig.RootTransparency
			else
				part.CanCollide = bodyConfig.BodyCanCollide
				part.Massless = bodyConfig.BodyMassless
			end
			part.Parent = model
			return part
		end
		local root = newPart("HumanoidRootPart", info.RootSize, true)
		local body = newPart("Body", info.BodySize, false)
		model.PrimaryPart = root

		local maxHealth = o.maxHealth or o.health
		local humanoid = world.newFakeHumanoid(maxHealth, o.diedMode)
		if o.health ~= nil and o.maxHealth ~= nil then
			humanoid.Health = o.health
		end
		humanoid.Name = "Humanoid"
		humanoid.Parent = model

		for name, value in info.Attrs do
			model:SetAttribute(name, value)
		end
		if not o.noTags then
			local tag = d.names.Tag
			world.CollectionService:AddTag(model, tag.Monster)
			world.CollectionService:AddTag(root, tag.MonsterBody)
			world.CollectionService:AddTag(body, tag.MonsterBody)
		end
		model.Parent = world.workspace
		world.addTarget(root)
		world.addTarget(body)
		player.Character = model
		return model, humanoid
	end

	-- 진영을 괴수로 고르고(FactionService 가 있으면 Faction.Select) 괴수 몸을 만든 뒤 가짜 SpawnService 에 스폰됐다고 알린다.
	-- 가짜 SpawnService 가 없으면 몸만 만든다. 죽으면 가짜 SpawnService.died 가 자동으로 불린다. o 는 괴수 ID 문자열이거나 addMonster 의 옵션 표.
	function world.spawnMonster(player, o)
		if type(o) == "string" then
			o = { monsterId = o }
		end
		o = o or {}
		local factionService = world.Services.FactionService
		if factionService ~= nil and not o.skipSelect and factionService.getFaction(player) ~= "Monster" then
			local ok, code = world.select(player, "Monster")
			if not ok then
				error("world.spawnMonster: 진영 선택 실패: " .. tostring(code), 2)
			end
		end
		if player.Character ~= nil then
			world.removeCharacter(player)
		end
		local model, humanoid = world.addMonster(player, o)
		local spawnFake = world.Services.SpawnService
		if spawnFake ~= nil and spawnFake.spawned ~= nil then
			humanoid.Died:Connect(function()
				spawnFake.died(player, model, "Monster")
			end)
			spawnFake.spawned(player, model, "Monster")
		end
		world.flush()
		return model, humanoid
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.monster 일 때 CombatWorld.installClient 직후 한 번 부른다).
-- hooks = { newInstance, newSignal, flush, workspace, services(GetService 표), instanceMethods, isDestroyed(instance), player, loadShared(name) }
----------------------------------------------------------------------
function MonsterWorld.installClient(world, hooks)
	local player = hooks.player
	local workspaceInstance = hooks.workspace

	----- CollectionService(클라이언트에는 없던 것) -----
	local function isLive(instance)
		return not hooks.isDestroyed(instance) and instance:IsDescendantOf(workspaceInstance)
	end
	local collection = MapWorld.newCollectionService({ isLive = isLive })
	local events = MonsterWorld.wrapCollectionService(collection, { isLive = isLive, newSignal = hooks.newSignal })
	world.parentHook = events.sync
	world.CollectionService = collection
	hooks.services.CollectionService = collection

	local methods = hooks.instanceMethods
	function methods.AddTag(self, tag)
		collection:AddTag(self, tag)
	end
	function methods.RemoveTag(self, tag)
		collection:RemoveTag(self, tag)
	end
	function methods.HasTag(self, tag)
		return collection:HasTag(self, tag)
	end
	function methods.GetTags(self)
		return collection:GetTags(self)
	end
	installBoundingBox(methods)

	----- Player 줌 거리(엔진 기본값 + 바뀐 기록) -----
	player.CameraMaxZoomDistance = ENGINE_DEFAULT_MAX_ZOOM
	player.CameraMinZoomDistance = ENGINE_DEFAULT_MIN_ZOOM
	world.zoomLog = {} -- { { Name, Value }, ... } 값이 실제로 바뀐 때만(같은 값을 다시 쓰면 엔진처럼 기록하지 않는다)
	for _, name in { "CameraMaxZoomDistance", "CameraMinZoomDistance" } do
		player:GetPropertyChangedSignal(name):Connect(function()
			table.insert(world.zoomLog, { Name = name, Value = player[name] })
		end)
	end

	----- 마우스 왼쪽 · 카메라 -----
	function world.mouse1Down(gameProcessed)
		world.input.press("MouseButton1", gameProcessed)
	end

	function world.mouse1Up(gameProcessed)
		world.input.release("MouseButton1", gameProcessed)
	end

	function world.mouse1Click(gameProcessed)
		world.input.tap("MouseButton1", gameProcessed)
	end

	-- 카메라가 현재 위치에서 direction 을 본다(CFrame.LookVector)
	function world.aimCamera(direction)
		world.camera.CFrame = CombatWorld.lookCFrame(world.camera.CFrame.Position, direction)
	end

	function world.cameraLook()
		return world.camera.CFrame.LookVector
	end

	----- 괴수 캐릭터 -----
	-- o = MonsterWorld.describe 의 옵션 + { name, position, health, isLocal, noTags }. isLocal 이면 Player.Character = 모델.
	-- 파트(루트·Body)·Humanoid 는 workspace 아래에 있고 Attribute·태그가 붙는다. 돌려주는 값: 모델
	function world.addMonster(o)
		o = o or {}
		local info = MonsterWorld.describe({
			names = hooks.loadShared("Names"),
			config = world.config,
			monsters = hooks.loadShared("Data/Unlocks/Monsters"),
			assets = hooks.loadShared("Assets/Monsters"),
		}, o)
		local position = o.position
			or Vector3.new(DEFAULT_START_POSITION[1], DEFAULT_START_POSITION[2], DEFAULT_START_POSITION[3])
		local model = hooks.newInstance("Model")
		model.Name = o.name or (o.isLocal and player.Name) or "Monster"
		local function newPart(name, size)
			local part = hooks.newInstance("Part")
			part.Name = name
			part.Size = Vector3.new(size[1], size[2], size[3])
			part.CFrame = CFrame.new(position)
			part.Anchored = false
			part.CanQuery = true
			part.Parent = model
			return part
		end
		local root = newPart("HumanoidRootPart", info.RootSize)
		local body = newPart("Body", info.BodySize)
		model.PrimaryPart = root
		local humanoid = hooks.newInstance("Humanoid")
		humanoid.Name = "Humanoid"
		humanoid.MaxHealth = o.health or ENGINE_DEFAULT_HEALTH
		humanoid.Health = o.health or ENGINE_DEFAULT_HEALTH
		humanoid.CameraOffset = Vector3.zero
		humanoid.Parent = model
		for name, value in info.Attrs do
			model:SetAttribute(name, value)
		end
		if not o.noTags then
			local tag = hooks.loadShared("Names").Tag
			collection:AddTag(model, tag.Monster)
			collection:AddTag(root, tag.MonsterBody)
			collection:AddTag(body, tag.MonsterBody)
		end
		model.Parent = workspaceInstance
		world.addTarget(root)
		world.addTarget(body)
		if o.isLocal then
			player.Character = model
		end
		hooks.flush()
		return model
	end

	-- 내 캐릭터 = 괴수 몸
	function world.addLocalMonster(o)
		local options = table.clone(o or {})
		options.isLocal = true
		return world.addMonster(options)
	end

	-- 괴수 몸을 없앤다(내 캐릭터였다면 Player.Character 도 비운다)
	function world.removeMonster(model)
		if player.Character == model then
			player.Character = nil
		end
		model:Destroy()
		hooks.flush()
	end

	-- 서버가 괴수 캐릭터의 Attribute 를 바꾼 것처럼(같은 프레임의 갱신까지 처리한다)
	function world.setMonsterAttr(model, name, value)
		model:SetAttribute(name, value)
		hooks.flush()
	end
end

MonsterWorld.isFinite = isFinite

return MonsterWorld
