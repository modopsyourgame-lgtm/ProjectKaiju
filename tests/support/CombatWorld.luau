--!nonstrict
-- 4단계 전투 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-4.md §9.1, §12.
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 옵션을 켜면 이 모듈이 그 세계에 아래를 설치한다(기본 동작은 그대로다).
--   · 가짜 workspace:Raycast(축 정렬 박스 표적) + RaycastParams.new() + Enum.RaycastFilterType (호출 기록·주입 핸들러)
--   · 가짜 캐릭터(R15/R6 파트·Humanoid·HumanoidRootPart)·더미·벽 파트, Humanoid(Health/MaxHealth/TakeDamage/Died/HealthChanged/RigType, ForceField)
--   · (서버) 가짜 서비스 팩토리 5종, 서버 이벤트 흉내(world.fireEvent), 진짜 task.defer 처럼 "호출한 동기 구간이 끝난 뒤" 실행되는 지연 큐(world.flush)
--   · (클라이언트) UserInputService 이벤트·입력 도우미, 카메라(ViewportPointToRay), RenderStepped/BindToRenderStep, Net.fireServer 기록, 로컬 캐릭터
-- 흉내 내지 않는 것: 물리·충돌·회전한 파트(박스는 항상 축 정렬, CFrame 의 위치만 쓴다)·실제 Humanoid 의 상태 기계·네트워크 지연.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService" },  -- 파일에서 읽는 진짜 서비스
--         combat = true,                       -- 이 모듈의 서버 부품 설치. 또는 { fakes = { "SpawnService", ... } | "all", diedMode = "immediate" }
--         overrides = { PointsService = CombatWorld.newPointsService(...) },   -- 표 또는 function(world) → 표. 파일 대신 주입(값 false = 이 서비스는 없다)
--     })
--     world.init(); world.start()
--     local player = world.addPlayer("A")
--     local model, humanoid = world.spawnCharacter(player, "Military", { position = Vector3.new(0, 5, 0) })
--     local wall = world.addPart(Vector3.new(0, 5, -20), Vector3.new(10, 10, 1), "Wall")
--     world.fireEvent(player, "Combat.Fire", 1, Vector3.new(0, 0, -1), world.serverTime, 1)   -- OnServerEvent 경로(Net 의 제한·검증·pcall 그대로)
--     world.raycastCalls[1].Origin ...                                                        -- 서비스가 workspace:Raycast 를 부른 기록
-- combat.fakes 로 만든 가짜 서비스는 world.fakes[이름] 으로도 접근한다. 가짜 서비스가 서비스 목록의 진짜 파일을 대신한다.
--
-- ■ 서버 지연 큐(중요): combat 를 켜면 world.task.defer 가 즉시 실행되지 않고 큐에 쌓인다(진짜 Roblox 의 task.defer 처럼 현재 동기 구간이 끝난 뒤 실행).
--   world.fireEvent · world.heartbeat · world.advance · world.spawnCharacter 등은 끝에서 world.flush() 를 자동으로 부른다.
--   스펙이 서비스 함수를 직접 부르면(예: CombatService.applyDamage(req)) 끝난 뒤 world.flush() 를 불러야 지연 호출(Humanoid.Died 처리 등)이 돈다.
--   world.call(fn, ...) = fn(...) 을 부르고 flush 한 뒤 반환값을 돌려준다.
--
-- ■ Died 타이밍: world.diedMode(기본 "immediate") 또는 캐릭터별 opts.diedMode.
--     "immediate" = 체력이 0 이 되는 순간 Died 를 그 자리에서 발화(핸들러가 즉시 실행). "deferred" = 큐에 넣어 동기 구간이 끝난 뒤 발화.
--     "manual" = world.fireDied(model) 을 부를 때까지 발화하지 않는다.
--
-- ■ Raycast: 결과 { Instance, Position, Normal, Distance, Material }. 규칙은 진짜와 같다 — direction 의 길이가 최대 거리, 시작점이 박스 안이면 그 박스는 맞지 않는다,
--   CanQuery == false 는 무시, 필터(Exclude/Include, FilterDescendantsInstances 는 후손 포함), workspace 아래에 붙은 파트만.
--   world.setRaycastHandler(fn): fn(origin, direction, params, callIndex) → 표(그 결과를 쓴다) | false(맞는 것 없음) | nil(박스 표적으로 계속).
--   표적은 world.addTarget(part) 로 등록한다(캐릭터·더미·addPart 는 자동). 호출 기록: world.raycastCalls[i] = { Index, Origin, Direction, FilterType, Filter(호출 시점의 사본), IgnoreWater, Hit }.
--
-- ■ 캐릭터 파트 배치(루트 위치 P 기준, 축 정렬). R15: HumanoidRootPart 2x2x1 @P, UpperTorso 2x1.6x1 @P+(0,0.2,0), LowerTorso, Head 1.2^3 @P+(0,1.6,0), 팔·다리 3마디.
--   R6: Torso 2x2x1 @P, Head 2x1x1 @P+(0,1.5,0), Left/Right Arm·Leg. HumanoidRootPart 는 몸통과 겹쳐서 기본으로 CanQuery=false(opts.rootCanQuery = true 로 켠다).

local MapWorld = require("./MapWorld")
local MapHeight = require("../../src/shared/Logic/MapHeight")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local CombatWorld = {}

local INFINITY = math.huge
local PARALLEL_EPSILON = 1e-12 -- 레이가 축과 평행하다고 보는 한계(수치 안정용 상수)
local DEFAULT_DUMMY_HEALTH = 500 -- addDummy 에 체력을 안 줬을 때(시험 편의 값)
local DEFAULT_CHARACTER_HEALTH = 100 -- addCharacter 에 체력을 안 줬을 때(시험 편의 값)
local DEFAULT_CAMERA_FOV = 70

----------------------------------------------------------------------
-- 캐릭터 파트 배치(이름, 크기, 루트 기준 오프셋)
----------------------------------------------------------------------
CombatWorld.RigLayouts = {
	R15 = {
		{ "HumanoidRootPart", { 2, 2, 1 }, { 0, 0, 0 } },
		{ "LowerTorso", { 2, 0.4, 1 }, { 0, -0.8, 0 } },
		{ "UpperTorso", { 2, 1.6, 1 }, { 0, 0.2, 0 } },
		{ "Head", { 1.2, 1.2, 1.2 }, { 0, 1.6, 0 } },
		{ "LeftUpperArm", { 1, 1.2, 1 }, { -1.5, 0.4, 0 } },
		{ "LeftLowerArm", { 1, 1.1, 1 }, { -1.5, -0.75, 0 } },
		{ "LeftHand", { 1, 0.3, 1 }, { -1.5, -1.45, 0 } },
		{ "RightUpperArm", { 1, 1.2, 1 }, { 1.5, 0.4, 0 } },
		{ "RightLowerArm", { 1, 1.1, 1 }, { 1.5, -0.75, 0 } },
		{ "RightHand", { 1, 0.3, 1 }, { 1.5, -1.45, 0 } },
		{ "LeftUpperLeg", { 1, 1.2, 1 }, { -0.5, -1.6, 0 } },
		{ "LeftLowerLeg", { 1, 1.2, 1 }, { -0.5, -2.8, 0 } },
		{ "LeftFoot", { 1, 0.3, 1 }, { -0.5, -3.55, 0 } },
		{ "RightUpperLeg", { 1, 1.2, 1 }, { 0.5, -1.6, 0 } },
		{ "RightLowerLeg", { 1, 1.2, 1 }, { 0.5, -2.8, 0 } },
		{ "RightFoot", { 1, 0.3, 1 }, { 0.5, -3.55, 0 } },
	},
	R6 = {
		{ "HumanoidRootPart", { 2, 2, 1 }, { 0, 0, 0 } },
		{ "Torso", { 2, 2, 1 }, { 0, 0, 0 } },
		{ "Head", { 2, 1, 1 }, { 0, 1.5, 0 } },
		{ "Left Arm", { 1, 2, 1 }, { -1.5, 0, 0 } },
		{ "Right Arm", { 1, 2, 1 }, { 1.5, 0, 0 } },
		{ "Left Leg", { 1, 2, 1 }, { -0.5, -2, 0 } },
		{ "Right Leg", { 1, 2, 1 }, { 0.5, -2, 0 } },
	},
}

-- 더미(Assets/Combat 의 Combat_Dummy 와 같은 치수): 몸통 Body 2x4x1 @P, 머리 Head 1.6^3 @P+(0,2.9,0)
CombatWorld.DummyLayout = {
	{ "Body", { 2, 4, 1 }, { 0, 0, 0 } },
	{ "Head", { 1.6, 1.6, 1.6 }, { 0, 2.9, 0 } },
}

local function isVector3(value)
	return MapWorld.isVector3(value)
end

-- dir 방향을 보는 CFrame(위치 position). 요(Y축)·피치(X축)만 쓰고 롤은 없다(MapWorld 의 CFrame 에 lookAt 이 없어서 직접 만든다).
function CombatWorld.lookCFrame(position, direction)
	local unit = direction.Unit
	local yaw = math.atan2(-unit.X, -unit.Z)
	local pitch = math.asin(math.clamp(unit.Y, -1, 1))
	return CFrame.new(position) * CFrame.fromOrientation(pitch, yaw, 0)
end

----------------------------------------------------------------------
-- 파트가 workspace 아래에 붙어 있는가 / 필터 목록에 걸리는가 (.Parent 만 쓴다: 서버·클라이언트 가짜 Instance 공통)
----------------------------------------------------------------------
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
			error("CombatWorld: 부모 사슬이 너무 길다(순환?)")
		end
	end
	return false
end

local function matchesFilter(part, list)
	for _, entry in list do
		if part == entry or isUnder(part, entry) then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------
-- 레이캐스터: 축 정렬 박스 표적 + 주입 핸들러 + 호출 기록. cfg = { workspace, includeValue, excludeValue, materialValue }
----------------------------------------------------------------------
local AXES = { "X", "Y", "Z" }

-- 레이 origin + dir × t (t ∈ [0, 1]) 와 박스(center, size)의 첫 교차. 못 맞으면 nil. 돌려주는 값: t, 법선 축 이름, 법선 부호
local function intersectBox(origin, dir, center, size)
	local tMin, tMax = -INFINITY, INFINITY
	local normalAxis, normalSign = nil, 0
	for _, axis in AXES do
		local o = origin[axis] - center[axis]
		local d = dir[axis]
		local half = size[axis] / 2
		if math.abs(d) < PARALLEL_EPSILON then
			if math.abs(o) > half then
				return nil
			end
		else
			local t1 = (-half - o) / d
			local t2 = (half - o) / d
			local sign = d > 0 and -1 or 1 -- 들어가는 면의 바깥쪽 방향
			if t1 > t2 then
				t1, t2 = t2, t1
			end
			if t1 > tMin then
				tMin = t1
				normalAxis = axis
				normalSign = sign
			end
			if t2 < tMax then
				tMax = t2
			end
			if tMin > tMax then
				return nil
			end
		end
	end
	if normalAxis == nil or tMin < 0 or tMin > 1 then
		return nil -- 박스가 뒤에 있거나, 시작점이 박스 안이거나(진짜도 맞지 않는다), 길이를 넘는다
	end
	return tMin, normalAxis, normalSign
end

function CombatWorld.newRaycaster(cfg)
	local caster = {
		targets = {}, -- 등록한 파트(등록 순서)
		calls = {}, -- 호출 기록
		handler = nil,
	}
	local rootWorkspace = cfg.workspace

	function caster.addTarget(part)
		if table.find(caster.targets, part) == nil then
			table.insert(caster.targets, part)
		end
		if part.Parent == nil then
			part.Parent = rootWorkspace
		end
		return part
	end

	function caster.removeTarget(part)
		local index = table.find(caster.targets, part)
		if index ~= nil then
			table.remove(caster.targets, index)
		end
	end

	function caster.setHandler(fn)
		caster.handler = fn
	end

	function caster.clearCalls()
		table.clear(caster.calls)
	end

	local function boxResult(origin, direction, params)
		local filterType = params.FilterType
		local list = params.FilterDescendantsInstances or {}
		local length = direction.Magnitude
		local best, bestT, bestAxis, bestSign = nil, INFINITY, nil, 0
		for _, part in caster.targets do
			if
				isUnder(part, rootWorkspace)
				and part.CanQuery ~= false
				and (part.CollisionGroup ~= "VehicleWindow" or params.CollisionGroup == "VehicleBullet")
			then
				local listed = matchesFilter(part, list)
				local pass
				if filterType == cfg.includeValue then
					pass = listed
				else
					pass = not listed
				end
				if pass then
					local cf, size = part.CFrame, part.Size
					if cf ~= nil and size ~= nil then
						local t, axis, sign = intersectBox(origin, direction, cf.Position, size)
						if t ~= nil and t < bestT then
							best, bestT, bestAxis, bestSign = part, t, axis, sign
						end
					end
				end
			end
		end
		if best == nil then
			return nil
		end
		local normal = Vector3.new(
			bestAxis == "X" and bestSign or 0,
			bestAxis == "Y" and bestSign or 0,
			bestAxis == "Z" and bestSign or 0
		)
		return {
			Instance = best,
			Position = origin + direction * bestT,
			Normal = normal,
			Distance = bestT * length,
			Material = cfg.materialValue,
		}
	end

	-- 핸들러가 준 표의 빠진 필드를 채운다(Position 만 있어도 된다)
	local function completeResult(result, origin)
		local filled = table.clone(result)
		if filled.Normal == nil then
			filled.Normal = Vector3.new(0, 1, 0)
		end
		if filled.Distance == nil and filled.Position ~= nil then
			filled.Distance = (filled.Position - origin).Magnitude
		end
		if filled.Material == nil then
			filled.Material = cfg.materialValue
		end
		return filled
	end

	function caster.raycast(origin, direction, params)
		if not isVector3(origin) or not isVector3(direction) then
			error("가짜 workspace:Raycast: origin 과 direction 은 Vector3 여야 한다", 3)
		end
		params = params or caster.newParams()
		local index = #caster.calls + 1
		local record = {
			Index = index,
			Origin = origin,
			Direction = direction,
			FilterType = params.FilterType,
			Filter = params.FilterDescendantsInstances or {}, -- 읽기가 사본이라 호출 시점의 목록이 그대로 남는다
			IgnoreWater = params.IgnoreWater,
			Hit = nil,
		}
		table.insert(caster.calls, record)
		local result = nil
		local decided = false
		if caster.handler ~= nil then
			local answer = caster.handler(origin, direction, params, index)
			if answer == false then
				decided = true
			elseif answer ~= nil then
				result = completeResult(answer, origin)
				decided = true
			end
		end
		if not decided and direction.Magnitude > 0 then
			result = boxResult(origin, direction, params)
		end
		record.Hit = result
		return result
	end

	-- RaycastParams.new() 가 돌려주는 표. FilterType 의 기본은 Exclude(진짜와 같다).
	-- FilterDescendantsInstances 는 진짜처럼 읽을 때마다 사본을 주고 쓸 때 사본을 저장한다(읽은 목록을 제자리에서 고쳐도 params 는 안 바뀐다).
	function caster.newParams()
		local store = {}
		local params = {
			FilterType = cfg.excludeValue,
			IgnoreWater = false,
			CollisionGroup = "Default",
			RespectCanCollide = false,
			BruteForceAllSlow = false,
		}
		setmetatable(params, {
			__index = function(_, key)
				if key == "FilterDescendantsInstances" then
					return table.clone(store)
				end
				return nil
			end,
			__newindex = function(self, key, value)
				if key == "FilterDescendantsInstances" then
					store = table.clone(value or {})
				else
					rawset(self, key, value)
				end
			end,
		})
		function params.AddToFilter(self, instances)
			if MapWorld.typeof(instances) == "Instance" or type(instances) ~= "table" then
				instances = { instances } -- 가짜 Instance 도 표라서 typeof 로 구별한다
			end
			local merged = table.clone(self.FilterDescendantsInstances)
			for _, instance in instances do
				table.insert(merged, instance)
			end
			self.FilterDescendantsInstances = merged
		end
		return params
	end

	-- 전역 RaycastParams 흉내
	caster.RaycastParams = {
		new = function()
			return caster.newParams()
		end,
	}

	return caster
end

----------------------------------------------------------------------
-- 리그(파트 모음). newInstance(className, name) 는 세계의 가짜 Instance 생성자
----------------------------------------------------------------------
local function buildParts(newInstance, model, layout, position, rootCanQuery, anchored)
	local parts = {}
	for _, row in layout do
		local part = newInstance("Part", row[1])
		part.Size = Vector3.new(row[2][1], row[2][2], row[2][3])
		part.CFrame = CFrame.new(position + Vector3.new(row[3][1], row[3][2], row[3][3]))
		part.Anchored = anchored == true
		part.CanQuery = true
		if row[1] == "HumanoidRootPart" then
			part.CanQuery = rootCanQuery == true
			part.AssemblyLinearVelocity = Vector3.zero
		end
		part.Parent = model
		parts[row[1]] = part
	end
	return parts
end

-- 모델의 모든 BasePart(후손 포함)
local function partsOf(model)
	local out = {}
	for _, descendant in model:GetDescendants() do
		if descendant.Size ~= nil and descendant.CFrame ~= nil then
			table.insert(out, descendant)
		end
	end
	return out
end

----------------------------------------------------------------------
-- 서버 가짜 서비스 팩토리 5종. world = ServiceWorld 의 world(트리가 올라간 뒤 불러야 한다: Util/Signal 을 읽는다)
----------------------------------------------------------------------
local function newSignal(world)
	return world.load("Shared/Util/Signal").new()
end

-- SpawnService: 시그널·getPhase·isSpawnHeld·holdSpawns/releaseSpawns·provider 등록 무시. 시험이 spawned/died/setPhase 로 몰아 준다.
function CombatWorld.newSpawnService(world)
	local fake = {
		Name = "SpawnService",
		Priority = 30,
		CharacterSpawned = newSignal(world),
		CharacterDied = newSignal(world),
		phases = {}, -- player → phase
		holds = {}, -- key → true
		providers = {}, -- registerSpawnProvider/registerCharacterProvider 호출 기록 { kind, faction, fn }
	}

	function fake.getPhase(player)
		return fake.phases[player] or "Unselected"
	end

	function fake.getSpawnAt(_player)
		return 0
	end

	function fake.holdSpawns(key)
		fake.holds[key] = true
	end

	function fake.releaseSpawns(key)
		fake.holds[key] = nil
	end

	function fake.isSpawnHeld()
		return next(fake.holds) ~= nil
	end

	function fake.registerSpawnProvider(faction, fn)
		table.insert(fake.providers, { kind = "Spawn", faction = faction, fn = fn })
		return function() end
	end

	function fake.registerCharacterProvider(faction, fn)
		table.insert(fake.providers, { kind = "Character", faction = faction, fn = fn })
		return function() end
	end

	function fake.removeTempPads() end

	-- 시험 쪽 구동: 단계를 바꾼다
	function fake.setPhase(player, phase)
		fake.phases[player] = phase
	end

	-- 캐릭터가 확정(Alive)된 것처럼: 단계 = Alive, CharacterSpawned 발화
	function fake.spawned(player, character, faction)
		fake.phases[player] = "Alive"
		fake.CharacterSpawned:Fire(player, character, faction)
	end

	-- 캐릭터가 죽은 것처럼: 단계 = Dead, CharacterDied 발화
	function fake.died(player, character, faction)
		fake.phases[player] = "Dead"
		fake.CharacterDied:Fire(player, character, faction)
	end

	return fake
end

-- ShopService: isUnlocked 와 UnlockChanged(player, itemId). setUnlocked 는 조용히, unlock 은 신호까지.
function CombatWorld.newShopService(world)
	local fake = {
		Name = "ShopService",
		Priority = 45,
		UnlockChanged = newSignal(world),
		UpgradeChanged = newSignal(world),
		unlocked = {}, -- player → { [itemId] = true }
		purchases = {}, -- purchase 호출 기록 { player, itemId }
	}

	function fake.isUnlocked(player, itemId)
		local items = fake.unlocked[player]
		return items ~= nil and items[itemId] == true
	end

	function fake.setUnlocked(player, itemId, on)
		local items = fake.unlocked[player]
		if items == nil then
			items = {}
			fake.unlocked[player] = items
		end
		items[itemId] = on ~= false or nil
	end

	function fake.unlock(player, itemId)
		fake.setUnlocked(player, itemId, true)
		fake.UnlockChanged:Fire(player, itemId)
	end

	function fake.purchase(player, itemId)
		table.insert(fake.purchases, { player = player, itemId = itemId })
		fake.unlock(player, itemId)
		return true, "Ok"
	end

	function fake.getUpgradeLevel(_player, _monsterId, _upgradeId)
		return 0
	end

	return fake
end

-- PointsService: awardKill/awardDamage 호출 기록. o = { killReward, damageRate, throwOnCall }
--   fake.calls = { { Kind = "Kill"|"Damage", Player, Victim, Effective? }, ... }(호출 순서), fake.kills / fake.damages = 종류별 목록.
--   fake.throwOnCall = true 면 호출마다 오류(서비스가 pcall 로 버티는지 시험). 반환값 = 지급한 정수 포인트(damageRate × 유효 데미지 내림).
function CombatWorld.newPointsService(_world, o)
	o = o or {}
	local fake = {
		Name = "PointsService",
		Priority = 40,
		killReward = o.killReward or 50, -- 시험용 값(게임플레이 수치 아님)
		damageRate = o.damageRate or 1, -- 시험용 값
		throwOnCall = o.throwOnCall == true,
		calls = {},
		kills = {},
		damages = {},
		balances = {},
	}

	local function pay(player, amount)
		fake.balances[player] = (fake.balances[player] or 0) + amount
		return amount
	end

	function fake.awardKill(killer, victim)
		table.insert(fake.calls, { Kind = "Kill", Player = killer, Victim = victim })
		table.insert(fake.kills, { Player = killer, Victim = victim })
		if fake.throwOnCall then
			error("가짜 PointsService 오류(throwOnCall)")
		end
		return pay(killer, fake.killReward)
	end

	function fake.awardDamage(attacker, victim, effective)
		table.insert(fake.calls, { Kind = "Damage", Player = attacker, Victim = victim, Effective = effective })
		table.insert(fake.damages, { Player = attacker, Victim = victim, Effective = effective })
		if fake.throwOnCall then
			error("가짜 PointsService 오류(throwOnCall)")
		end
		return pay(attacker, math.floor(effective * fake.damageRate))
	end

	function fake.getPoints(player)
		return fake.balances[player] or 0
	end

	function fake.getCarry(_player)
		return 0
	end

	return fake
end

-- 기본 맵 계획(Config 의 모양만 닮은 작은 고정 표: 기지 2개, 민간 점 6개). 점 = { Id, Faction, BaseId?, PadId?, x, z, Yaw, Surface }
function CombatWorld.defaultMapPlan(groundY)
	local function point(id, faction, baseId, x, z, yaw)
		return table.freeze({
			Id = id,
			Faction = faction,
			BaseId = baseId,
			PadId = baseId ~= nil and (id .. "-pad") or nil,
			x = x,
			z = z,
			Yaw = yaw,
			Surface = "Land",
		})
	end
	return table.freeze({
		GroundY = groundY or 20,
		WaterY = (groundY or 20) - 4,
		Bases = table.freeze({ table.freeze({ Id = "BaseA" }), table.freeze({ Id = "BaseB" }) }),
		Spawn = table.freeze({
			Military = table.freeze({
				point("MA1", "Military", "BaseA", 100, 100, 0),
				point("MA2", "Military", "BaseA", 110, 100, 0),
				point("MA3", "Military", "BaseA", 120, 100, 0),
				point("MB1", "Military", "BaseB", -100, -100, 90),
				point("MB2", "Military", "BaseB", -110, -100, 90),
			}),
			Civilian = table.freeze({
				point("C1", "Civilian", nil, 0, 0, 0),
				point("C2", "Civilian", nil, 30, 0, 180),
				point("C3", "Civilian", nil, 60, 0, 270),
				point("C4", "Civilian", nil, -30, 0, 0),
				point("C5", "Civilian", nil, -60, 0, 90),
				point("C6", "Civilian", nil, 0, 60, 0),
			}),
			Monster = table.freeze({}),
			Vehicles = table.freeze({}),
		}),
	})
end

-- MapService: isReady/hasFailed/Ready/getPlan/getBase/getGroundY/getGroundYAt/getHeightGrid/getWaterY. o = { ready = true, plan = 표|false, failed, relief = 함수|격자|nil }
--   plan 을 안 주면 defaultMapPlan(), plan = false 면 계획 없음(getPlan() = nil). setReady(true) 는 Ready 를 발화한다.
function CombatWorld.newMapService(world, o)
	o = o or {}
	local fake = {
		Name = "MapService",
		Priority = 35,
		Ready = newSignal(world),
		ready = o.ready ~= false,
		failed = o.failed == true,
		plan = nil,
	}
	if o.plan == false then
		fake.plan = nil
	elseif o.plan ~= nil then
		fake.plan = o.plan
	else
		fake.plan = CombatWorld.defaultMapPlan()
	end

	function fake.isReady()
		return fake.ready
	end

	function fake.hasFailed()
		return fake.failed
	end

	function fake.getPlan()
		return fake.plan
	end

	function fake.getBase(baseId)
		if fake.plan == nil then
			return nil
		end
		for _, base in fake.plan.Bases do
			if base.Id == baseId then
				return base
			end
		end
		return nil
	end

	function fake.getGroundY()
		if fake.plan ~= nil then
			return fake.plan.GroundY
		end
		return world.Config.Map.GroundY
	end

	function fake.getWaterY()
		if fake.plan ~= nil then
			return fake.plan.WaterY
		end
		return world.Config.Map.GroundY - world.Config.Map.WaterDrop
	end

	-- 육지 괴수 물 건너기(D-379) 조회: 진짜 MapService.waterClassAt / shoreDistanceAt 와 같은 이름. 기본은 전부 육지(클래스 0)·해안 거리 0.
	--   fake.setWater(classFn(x, z) → 0..3, shoreFn(x, z) → 거리 | nil): 시험이 물 모양을 주입한다.
	local waterClassFn, shoreFn = nil, nil
	function fake.setWater(classFn, distanceFn)
		waterClassFn, shoreFn = classFn, distanceFn
	end
	function fake.waterClassAt(x, z)
		if fake.plan == nil then
			return nil
		end
		if waterClassFn ~= nil then
			return waterClassFn(x, z)
		end
		return 0
	end
	function fake.shoreDistanceAt(x, z)
		if fake.plan == nil then
			return nil
		end
		if shoreFn ~= nil then
			return shoreFn(x, z)
		end
		return 0
	end

	-- 높이 지형(D-377 2단계) 조회: 진짜 MapService.getHeightGrid / getGroundYAt 와 같은 이름·같은 규칙. 기본은 평지(계획에 Terrain.Height 가 없으면 높이 0 → getGroundYAt = getGroundY()).
	--   o.relief / fake.setTerrainRelief(값): nil = 계획의 격자(없으면 평지) · function(x, z) → GroundY 위 높이(studs) · 표 = MapHeight 격자(진짜 MapHeight.at 으로 질의).
	--   (BaseWorld.setRelief · VehicleWorld.setHeightField 는 이 위에 겹쳐 붙는다. 이름이 달라 서로 부딪히지 않는다.)
	local relief = o.relief
	function fake.setTerrainRelief(value)
		relief = value
	end

	function fake.getHeightGrid()
		if type(relief) == "table" then
			return relief
		end
		if fake.plan ~= nil and fake.plan.Terrain ~= nil then
			return fake.plan.Terrain.Height
		end
		return nil
	end

	function fake.getGroundYAt(x, z)
		local base = fake.getGroundY()
		if type(relief) == "function" then
			return base + relief(x, z)
		end
		local grid = fake.getHeightGrid()
		if grid ~= nil then
			return base + MapHeight.at(grid, x, z)
		end
		return base
	end

	-- 맵이 준비된 것처럼(Ready 발화). ready = false 로 되돌리려면 fake.ready = false.
	function fake.setReady(on)
		fake.ready = on ~= false
		if fake.ready then
			fake.Ready:Fire()
		end
	end

	return fake
end

-- DataService: ProfileLoaded(player, info) 등 시그널과 isLoaded/getState 만. loadProfile 은 불러온 것처럼 신호를 쏜다.
function CombatWorld.newDataService(world)
	local fake = {
		Name = "DataService",
		Priority = 10,
		ProfileLoaded = newSignal(world),
		ProfileChanged = newSignal(world),
		ProfileReleasing = newSignal(world),
		LoadFailed = newSignal(world),
		loaded = {}, -- player → true
	}

	function fake.isLoaded(player)
		return fake.loaded[player] == true
	end

	function fake.getState(player)
		if fake.loaded[player] then
			return "Loaded"
		end
		return "None"
	end

	fake.profiles = {}
	function fake.query(player, fn)
		if not fake.loaded[player] then
			return false, "NotLoaded"
		end
		return true, fn(fake.profiles[player])
	end
	function fake.mutate(player, fn)
		if not fake.loaded[player] then
			return false, "NotLoaded"
		end
		return true, fn(fake.profiles[player])
	end

	function fake.loadProfile(player, info)
		fake.profiles[player] = fake.profiles[player] or {}
		fake.loaded[player] = true
		fake.ProfileLoaded:Fire(player, info or { WasNew = false, Stole = false, Sessions = 1 })
	end

	function fake.releaseProfile(player)
		fake.loaded[player] = nil
		fake.ProfileReleasing:Fire(player)
	end

	return fake
end

CombatWorld.FakeFactories = {
	SpawnService = CombatWorld.newSpawnService,
	ShopService = CombatWorld.newShopService,
	PointsService = CombatWorld.newPointsService,
	MapService = CombatWorld.newMapService,
	DataService = CombatWorld.newDataService,
}

-- opts.combat.fakes 가 가리키는 가짜 서비스를 만든다. fakes = "all" 이면 5종 전부, 목록이면 그 이름들. 이름 → 가짜 표.
function CombatWorld.makeFakes(world, combatOpts)
	local fakes = {}
	if type(combatOpts) ~= "table" or combatOpts.fakes == nil then
		return fakes
	end
	local names = combatOpts.fakes
	if names == "all" then
		names = { "SpawnService", "ShopService", "PointsService", "MapService", "DataService" }
	end
	for _, name in names do
		local factory = CombatWorld.FakeFactories[name]
		if factory == nil then
			error("CombatWorld: 가짜 서비스 팩토리가 없다: " .. tostring(name), 3)
		end
		fakes[name] = factory(world)
	end
	return fakes
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.combat 가 있을 때 한 번 부른다). 세계의 트리·서비스 로드보다 먼저다.
----------------------------------------------------------------------
function CombatWorld.installServer(world, combatOpts)
	combatOpts = type(combatOpts) == "table" and combatOpts or {}
	local Enum = world.Enum
	local timeline = world.timeline

	world.diedMode = combatOpts.diedMode or "immediate"
	world.humanoidCalls = {} -- Humanoid:TakeDamage 호출 기록 { Model, Amount, Before, After, ForceField }
	world.fakes = {} -- 이름 → 가짜 서비스(ServiceWorld 가 makeFakes 로 채운다)

	----- 레이캐스트 -----
	local caster = CombatWorld.newRaycaster({
		workspace = world.workspace,
		includeValue = Enum.RaycastFilterType.Include,
		excludeValue = Enum.RaycastFilterType.Exclude,
		materialValue = Enum.Material.Plastic,
	})
	world.RaycastParams = caster.RaycastParams
	world.raycastCalls = caster.calls
	world.workspace.Raycast = function(_self, origin, direction, params)
		return caster.raycast(origin, direction, params)
	end

	function world.addTarget(part)
		return caster.addTarget(part)
	end

	function world.removeTarget(part)
		caster.removeTarget(part)
	end

	function world.setRaycastHandler(fn)
		caster.setHandler(fn)
	end

	function world.clearRaycastCalls()
		caster.clearCalls()
	end

	-- 스펙이 레이캐스트를 직접 시험할 때(서비스를 거치지 않고)
	function world.raycast(origin, direction, params)
		return caster.raycast(origin, direction, params)
	end

	function world.newRaycastParams()
		return caster.newParams()
	end

	----- 지연 큐(진짜 task.defer: 현재 동기 구간이 끝난 뒤 실행) -----
	local deferQueue = {}

	function world.task.defer(fn, ...)
		local thread = coroutine.create(fn)
		timeline.owners[thread] = world.taskErrors
		table.insert(deferQueue, { thread = thread, args = table.pack(...) })
		return thread
	end

	local MAX_FLUSH = 100000 -- 무한 지연 루프 안전 상한(게임플레이 수치 아님)
	function world.flush()
		local count = 0
		while #deferQueue > 0 do
			count += 1
			if count > MAX_FLUSH then
				error("world.flush: 지연 호출이 끝나지 않는다(무한 task.defer 루프?)", 2)
			end
			local item = table.remove(deferQueue, 1)
			if coroutine.status(item.thread) == "suspended" then
				local ok, err = coroutine.resume(item.thread, table.unpack(item.args, 1, item.args.n))
				if not ok then
					table.insert(world.taskErrors, tostring(err))
				end
			end
		end
	end

	function world.pendingDeferred()
		return #deferQueue
	end

	function world.call(fn, ...)
		local packed = table.pack(fn(...))
		world.flush()
		return table.unpack(packed, 1, packed.n)
	end

	----- 서버 이벤트(OnServerEvent) 흉내 -----
	-- remoteName 은 "Combat.Fire" 도 "CombatFire"(Names.Remote 의 키)도 된다.
	function world.resolveRemoteName(name)
		if world.remote(name) ~= nil then
			return name
		end
		local names = world.load("Shared/Names")
		return names.Remote[name] or name
	end

	function world.fireEvent(player, remoteName, ...)
		local name = world.resolveRemoteName(remoteName)
		local remote = world.remote(name)
		if remote == nil then
			error("원격 이벤트 대상 없음(Init 전이거나 이름이 틀렸다): " .. tostring(remoteName), 2)
		end
		local signal = remote.OnServerEvent
		if signal == nil then
			error("RemoteEvent 가 아니다(OnServerEvent 없음): " .. name, 2)
		end
		local yieldsBefore = world.yieldAttempts
		signal:Fire(player, ...)
		world.flush()
		if world.yieldAttempts ~= yieldsBefore then
			error("서버 이벤트 핸들러가 yield 했다(동기 구간 위반): " .. name, 2)
		end
	end

	----- Humanoid -----
	local function hasForceField(humanoid)
		local model = humanoid.Parent
		return model ~= nil and model:FindFirstChildOfClass("ForceField") ~= nil
	end

	local function newHumanoid(model, rig, o)
		local humanoid = world.newInstance("Humanoid", "Humanoid")
		local maxHealth = o.maxHealth or o.health or DEFAULT_CHARACTER_HEALTH
		local state = {
			health = math.min(o.health or maxHealth, maxHealth),
			max = maxHealth,
			reachedZero = false, -- 체력이 0 이 된 적이 있다(Died 는 한 번만)
			signaled = false, -- Died 를 발화했다
			diedMode = o.diedMode,
		}
		humanoid.RigType = rig == "R6" and Enum.HumanoidRigType.R6 or Enum.HumanoidRigType.R15
		humanoid.Died = world.newSignal()
		humanoid.HealthChanged = world.newSignal()

		local function fireDiedNow()
			if state.signaled then
				return
			end
			state.signaled = true
			humanoid.Died:Fire()
		end

		local function setHealth(value)
			if type(value) ~= "number" or value ~= value then
				error("가짜 Humanoid.Health: 숫자가 아니다", 3)
			end
			value = math.clamp(value, 0, state.max)
			if value == state.health then
				return
			end
			state.health = value
			humanoid.HealthChanged:Fire(value)
			humanoid:GetPropertyChangedSignal("Health"):Fire()
			if value <= 0 and not state.reachedZero then
				state.reachedZero = true
				local mode = state.diedMode or world.diedMode
				if mode == "immediate" then
					fireDiedNow()
				elseif mode == "deferred" then
					world.task.defer(fireDiedNow)
				end
				-- "manual": world.fireDied(model) 가 부를 때까지 기다린다
			end
		end

		world.defineGetter(humanoid, "Health", function()
			return state.health
		end)
		world.defineSetter(humanoid, "Health", setHealth)
		world.defineGetter(humanoid, "MaxHealth", function()
			return state.max
		end)
		world.defineSetter(humanoid, "MaxHealth", function(value)
			if type(value) ~= "number" or value ~= value then
				error("가짜 Humanoid.MaxHealth: 숫자가 아니다", 3)
			end
			state.max = math.max(value, 0)
			if state.health > state.max then
				setHealth(state.max)
			end
		end)

		humanoid.TakeDamage = function(_self, amount)
			local record = {
				Model = humanoid.Parent,
				Amount = amount,
				Before = state.health,
				ForceField = hasForceField(humanoid),
			}
			table.insert(world.humanoidCalls, record)
			if type(amount) == "number" and amount > 0 and state.health > 0 and not record.ForceField then
				setHealth(state.health - amount)
			end
			record.After = state.health
		end

		humanoid.state = state
		humanoid.fireDiedNow = fireDiedNow
		humanoid.Parent = model
		return humanoid
	end

	function world.humanoidOf(model)
		return model:FindFirstChildOfClass("Humanoid")
	end

	-- 체력을 시험이 정한다(Died 규칙은 같다)
	function world.setHealth(model, health)
		world.humanoidOf(model).Health = health
	end

	function world.healthOf(model)
		return world.humanoidOf(model).Health
	end

	function world.setForceField(model, on)
		local existing = model:FindFirstChildOfClass("ForceField")
		if on and existing == nil then
			local field = world.newInstance("ForceField", "ForceField")
			field.Parent = model
		elseif not on and existing ~= nil then
			existing:Destroy()
		end
	end

	-- "manual" 모드에서 대기 중인 Died 를 발화한다. 체력이 0 이 아니면 오류(시험 실수).
	function world.fireDied(model)
		local humanoid = world.humanoidOf(model)
		if not humanoid.state.reachedZero then
			error("world.fireDied: 체력이 0 이 아니다", 2)
		end
		humanoid.fireDiedNow()
		world.flush()
	end

	----- 캐릭터·더미·파트 -----
	local playersService = world.Players
	playersService.GetPlayerFromCharacter = function(_self, model)
		for _, player in playersService:GetPlayers() do
			if player.Character == model and model ~= nil then
				return player
			end
		end
		return nil
	end

	local function registerModelParts(model)
		for _, part in partsOf(model) do
			caster.addTarget(part)
		end
	end

	-- o = { rig = "R15"|"R6", position, health, maxHealth, diedMode, rootCanQuery }. 돌려주는 값: 모델, Humanoid
	function world.addCharacter(player, o)
		o = o or {}
		local rig = o.rig or "R15"
		local layout = CombatWorld.RigLayouts[rig]
		if layout == nil then
			error("world.addCharacter: rig 는 R15 또는 R6 여야 한다: " .. tostring(rig), 2)
		end
		local position = o.position or Vector3.new(0, 5, 0)
		local model = world.newInstance("Model", player.Name)
		local parts = buildParts(world.newInstance, model, layout, position, o.rootCanQuery, false)
		model.PrimaryPart = parts.HumanoidRootPart
		local humanoid = newHumanoid(model, rig, o)
		model.Parent = world.workspace
		player.Character = model
		registerModelParts(model)
		return model, humanoid
	end

	-- 더미 표적(Tag.CombatDummy): 몸통 Body + 머리 Head(앵커, HumanoidRootPart 없음 — 계약 §10). 돌려주는 값: 모델, Humanoid
	function world.addDummy(position, health, o)
		o = o or {}
		local model = world.newInstance("Model", o.name or "Combat_Dummy")
		local parts = buildParts(world.newInstance, model, CombatWorld.DummyLayout, position, false, true)
		model.PrimaryPart = parts.Body
		local humanoid = newHumanoid(model, "R15", {
			health = health or world.Config.Debug.CombatDummies.Health or DEFAULT_DUMMY_HEALTH,
			diedMode = o.diedMode,
		})
		world.CollectionService:AddTag(model, world.load("Shared/Names").Tag.CombatDummy)
		model.Parent = o.parent or world.workspace
		registerModelParts(model)
		return model, humanoid
	end

	-- 벽·건물 같은 단순 파트(앵커). o = { canQuery = false, parent, building = "건물ID" }
	function world.addPart(position, size, name, o)
		o = o or {}
		local part = world.newInstance("Part", name or "Wall")
		part.Size = size
		part.CFrame = CFrame.new(position)
		part.Anchored = true
		part.CanQuery = o.canQuery ~= false
		if o.building ~= nil then
			local names = world.load("Shared/Names")
			world.CollectionService:AddTag(part, names.Tag.MapBuilding)
			part:SetAttribute(names.Attr.BuildingId, o.building)
		end
		part.Parent = o.parent or world.workspace
		caster.addTarget(part)
		return part
	end

	function world.moveCharacter(model, position)
		local root = model.PrimaryPart
		local delta = position - root.CFrame.Position
		for _, part in partsOf(model) do
			part.CFrame = part.CFrame + delta
		end
	end

	function world.setVelocity(model, velocity)
		model.PrimaryPart.AssemblyLinearVelocity = velocity
	end

	function world.removeCharacter(player)
		local model = player.Character
		if model ~= nil then
			model:Destroy()
		end
		player.Character = nil
	end

	-- 진영을 고르고(FactionService 가 있으면 Faction.Select 로) 캐릭터를 만든 뒤 SpawnService(가짜)에게 스폰됐다고 알린다.
	-- 가짜 SpawnService 가 없으면(진짜를 쓰거나 아예 없으면) 캐릭터만 만든다. 캐릭터가 죽으면 가짜 SpawnService.died 가 자동으로 불린다.
	-- o = addCharacter 의 옵션 + { skipSelect = true }
	function world.spawnCharacter(player, faction, o)
		o = o or {}
		local factionService = world.Services.FactionService
		if
			factionService ~= nil
			and faction ~= nil
			and not o.skipSelect
			and factionService.getFaction(player) ~= faction
		then
			local ok, code = world.select(player, faction)
			if not ok then
				error("world.spawnCharacter: 진영 선택 실패: " .. tostring(code), 2)
			end
		end
		if player.Character ~= nil then
			world.removeCharacter(player)
		end
		local model, humanoid = world.addCharacter(player, o)
		if faction ~= nil then
			model:SetAttribute(world.load("Shared/Names").Attr.Faction, faction)
		end
		local spawnFake = world.Services.SpawnService
		if spawnFake ~= nil and spawnFake.spawned ~= nil then
			humanoid.Died:Connect(function()
				spawnFake.died(player, model, faction)
			end)
			spawnFake.spawned(player, model, faction)
		end
		world.flush()
		return model, humanoid
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 한 번 부른다).
-- hooks = { newInstance, newSignal, spawn(fn, ...), flush, workspace, uis, runService, playersService, player, Vector2, Enum,
--           screen() → { w, h }, loadShared(name) }
----------------------------------------------------------------------
-- 입력 이름 → (UserInputType 이름, KeyCode 이름). UserInputType 에 있는 이름이면 KeyCode 는 Unknown, 아니면 키보드 키.
local INPUT_TYPE_NAMES = {
	MouseButton1 = true,
	MouseButton2 = true,
	MouseButton3 = true,
	MouseWheel = true,
	MouseMovement = true,
	Touch = true,
	Keyboard = true,
}

function CombatWorld.installClient(world, hooks)
	local Enum = hooks.Enum
	local Vector2 = hooks.Vector2
	local workspaceInstance = hooks.workspace

	----- 레이캐스트(클라이언트 workspace:Raycast) -----
	local caster = CombatWorld.newRaycaster({
		workspace = workspaceInstance,
		includeValue = Enum.RaycastFilterType.Include,
		excludeValue = Enum.RaycastFilterType.Exclude,
		materialValue = Enum.Material.Plastic,
	})
	world.RaycastParams = caster.RaycastParams
	world.raycastCalls = caster.calls
	workspaceInstance.Raycast = function(_self, origin, direction, params)
		return caster.raycast(origin, direction, params)
	end

	function world.addTarget(part)
		return caster.addTarget(part)
	end

	function world.removeTarget(part)
		caster.removeTarget(part)
	end

	function world.setRaycastHandler(fn)
		caster.setHandler(fn)
	end

	function world.clearRaycastCalls()
		caster.clearCalls()
	end

	function world.raycast(origin, direction, params)
		return caster.raycast(origin, direction, params)
	end

	-- 벽 같은 단순 파트(앵커). o = { canQuery = false, parent }
	function world.addPart(position, size, name, o)
		o = o or {}
		local part = hooks.newInstance("Part")
		part.Name = name or "Wall"
		part.Size = size
		part.CFrame = CFrame.new(position)
		part.Anchored = true
		part.CanQuery = o.canQuery ~= false
		part.Parent = o.parent or workspaceInstance
		caster.addTarget(part)
		return part
	end

	----- 카메라 -----
	local camera = hooks.newInstance("Camera")
	camera.Name = "Camera"
	camera.CFrame = CFrame.new(0, 10, 0)
	camera.FieldOfView = DEFAULT_CAMERA_FOV
	local screen = hooks.screen()
	camera.ViewportSize = Vector2.new(screen[1], screen[2])
	camera.ViewportPointToRay = function(self, x, y, _depth)
		local size = self.ViewportSize
		local aspect = size.X / size.Y
		local tanHalf = math.tan(math.rad(self.FieldOfView) / 2)
		local nx = (x / size.X) * 2 - 1
		local ny = 1 - (y / size.Y) * 2
		local inCamera = Vector3.new(nx * tanHalf * aspect, ny * tanHalf, -1).Unit
		local direction = self.CFrame:VectorToWorldSpace(inCamera)
		local ray = { Origin = self.CFrame.Position, Direction = direction }
		ray.Unit = ray
		return ray
	end
	camera.ScreenPointToRay = camera.ViewportPointToRay
	-- ViewportPointToRay 의 역: 월드 점 → (화면 x, 화면 y, 깊이 = 카메라 앞쪽 거리), 화면 안에 있는지. 카메라 뒤(깊이 <= 0)의 점은 실제 Roblox 처럼 가운데를 중심으로 뒤집힌 좌표가 나온다(D-393 포신 표시 시험용).
	camera.WorldToViewportPoint = function(self, point)
		local size = self.ViewportSize
		local aspect = size.X / size.Y
		local tanHalf = math.tan(math.rad(self.FieldOfView) / 2)
		local relative = self.CFrame:PointToObjectSpace(point)
		local depth = -relative.Z
		local scale = if math.abs(depth) < 1e-9 then 1e-9 else depth
		local nx = relative.X / (scale * tanHalf * aspect)
		local ny = relative.Y / (scale * tanHalf)
		local x = (nx + 1) / 2 * size.X
		local y = (1 - ny) / 2 * size.Y
		local onScreen = depth > 0 and x >= 0 and x <= size.X and y >= 0 and y <= size.Y
		return Vector3.new(x, y, depth), onScreen
	end
	camera.Parent = workspaceInstance
	workspaceInstance.CurrentCamera = camera
	world.camera = camera

	-- 카메라를 position 에서 target 을 보게 한다
	function world.lookCamera(position, target)
		camera.CFrame = CombatWorld.lookCFrame(position, target - position)
	end

	-- 화면 크기를 바꾼다(카메라 ViewportSize 와 world.screen)
	function world.setViewport(width, height)
		world.screen = { width, height }
		for _, gui in world.playerGui:GetChildren() do
			if gui:IsA("ScreenGui") then
				gui.AbsoluteSize = world.Vector2.new(width, height)
			end
		end
		camera.ViewportSize = Vector2.new(width, height)
	end

	----- 로컬 캐릭터 -----
	hooks.playersService.GetPlayerFromCharacter = function(_self, model)
		if model ~= nil and hooks.player.Character == model then
			return hooks.player
		end
		return nil
	end

	-- 내 캐릭터(Head·HumanoidRootPart·몸 파트 + 단순 Humanoid). o = { rig, position, rootCanQuery, health }. 파트는 레이캐스트 표적이다.
	function world.addLocalCharacter(o)
		o = o or {}
		local rig = o.rig or "R15"
		local layout = CombatWorld.RigLayouts[rig]
		if layout == nil then
			error("world.addLocalCharacter: rig 는 R15 또는 R6 여야 한다: " .. tostring(rig), 2)
		end
		local position = o.position or Vector3.new(0, 5, 0)
		local model = hooks.newInstance("Model")
		model.Name = hooks.player.Name
		local parts = buildParts(function(className, name)
			local instance = hooks.newInstance(className)
			instance.Name = name
			return instance
		end, model, layout, position, o.rootCanQuery, false)
		model.PrimaryPart = parts.HumanoidRootPart
		local humanoid = hooks.newInstance("Humanoid")
		humanoid.Name = "Humanoid"
		humanoid.Health = o.health or DEFAULT_CHARACTER_HEALTH
		humanoid.MaxHealth = o.health or DEFAULT_CHARACTER_HEALTH
		humanoid.Parent = model
		model.Parent = workspaceInstance
		hooks.player.Character = model
		for _, part in model:GetDescendants() do
			if part.Size ~= nil then
				caster.addTarget(part)
			end
		end
		return model
	end

	-- 서버가 내 SpawnPhase 를 바꾼 것처럼(살아 있음 = "Alive")
	function world.setAlive(alive)
		local names = hooks.loadShared("Names")
		world.setAttr(names.Attr.SpawnPhase, alive and "Alive" or "Dead")
	end

	----- 입력 -----
	local uis = hooks.uis
	uis.InputBegan = hooks.newSignal()
	uis.InputEnded = hooks.newSignal()
	uis.InputChanged = hooks.newSignal()
	uis.MouseBehavior = Enum.MouseBehavior.Default

	local input = { focusedTextBox = nil, down = {} }
	world.input = input

	function uis.GetFocusedTextBox(_self)
		return input.focusedTextBox
	end

	function uis.GetMouseDelta(_self)
		return input.mouseDelta or Vector2.new(0, 0)
	end

	function uis.GetMouseLocation(_self)
		return input.mousePosition or Vector2.new(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
	end

	function uis.IsKeyDown(_self, keyCode)
		return input.down[keyCode] == true
	end

	function uis.IsMouseButtonPressed(_self, inputType)
		return input.down[inputType] == true
	end

	local function newInputObject(name, state, position, delta)
		local inputType, keyCode
		if INPUT_TYPE_NAMES[name] then
			inputType = Enum.UserInputType[name]
			keyCode = Enum.KeyCode.Unknown
		else
			inputType = Enum.UserInputType.Keyboard
			keyCode = Enum.KeyCode[name]
		end
		local mouse = uis:GetMouseLocation()
		return {
			UserInputType = inputType,
			KeyCode = keyCode,
			UserInputState = Enum.UserInputState[state],
			Position = position or Vector3.new(mouse.X, mouse.Y, 0),
			Delta = delta or Vector3.zero,
		}
	end

	local function downKey(name)
		if INPUT_TYPE_NAMES[name] then
			return Enum.UserInputType[name]
		end
		return Enum.KeyCode[name]
	end

	-- name = "R" · "One" · "LeftShift"(KeyCode 이름) 또는 "MouseButton1" · "Touch"(UserInputType 이름). gameProcessed 기본 false.
	-- position(선택, {x, y})은 Touch·마우스 입력의 화면 위치.
	function input.press(name, gameProcessed, position)
		local pos = position and Vector3.new(position[1], position[2], 0) or nil
		input.down[downKey(name)] = true
		uis.InputBegan:Fire(newInputObject(name, "Begin", pos), gameProcessed == true)
		hooks.flush()
	end

	function input.release(name, gameProcessed, position)
		local pos = position and Vector3.new(position[1], position[2], 0) or nil
		input.down[downKey(name)] = nil
		uis.InputEnded:Fire(newInputObject(name, "End", pos), gameProcessed == true)
		hooks.flush()
	end

	-- 누르고 바로 뗀다
	function input.tap(name, gameProcessed)
		input.press(name, gameProcessed)
		input.release(name, gameProcessed)
	end

	-- 마우스 휠(진짜는 InputChanged 의 MouseWheel 이고 Position.Z = ±1). delta > 0 = 앞으로(위로) 굴림.
	function input.scroll(delta, gameProcessed)
		local mouse = uis:GetMouseLocation()
		local object = newInputObject("MouseWheel", "Change", Vector3.new(mouse.X, mouse.Y, delta))
		uis.InputChanged:Fire(object, gameProcessed == true)
		hooks.flush()
	end

	function input.moveMouse(x, y, gameProcessed)
		local old = uis:GetMouseLocation()
		input.mousePosition = Vector2.new(x, y)
		local object =
			newInputObject("MouseMovement", "Change", Vector3.new(x, y, 0), Vector3.new(x - old.X, y - old.Y, 0))
		uis.InputChanged:Fire(object, gameProcessed == true)
		hooks.flush()
	end

	-- 채팅창 같은 텍스트 입력 칸에 포커스가 있는 것처럼(nil 이면 해제)
	function input.focusTextBox(box)
		input.focusedTextBox = box
	end

	----- RunService: RenderStepped · BindToRenderStep -----
	local runService = hooks.runService
	runService.RenderStepped = hooks.newSignal()
	runService.PreSimulation = hooks.newSignal()
	hooks.playersService.PlayerRemoving = hooks.playersService.PlayerRemoving or hooks.newSignal()
	hooks.playersService.GetPlayers = hooks.playersService.GetPlayers or function()
		return { hooks.player }
	end
	runService.IsClient = function()
		return true
	end
	runService.IsServer = function()
		return false
	end
	runService.IsStudio = function()
		return false
	end

	local bindings = {} -- { name, priority, fn }
	world.renderBindings = bindings

	function runService.BindToRenderStep(_self, name, priority, fn)
		for _, binding in bindings do
			if binding.name == name then
				error("BindToRenderStep: 이미 쓰는 이름이다: " .. tostring(name), 2)
			end
		end
		table.insert(bindings, { name = name, priority = priority, fn = fn })
	end

	function runService.UnbindFromRenderStep(_self, name)
		for index, binding in bindings do
			if binding.name == name then
				table.remove(bindings, index)
				return
			end
		end
	end

	-- 프레임마다 ClientWorld.step 이 부른다: RenderStepped → 바인딩(우선순위 낮은 것부터)
	function world.renderStep(dt)
		runService.PreSimulation:Fire(dt)
		runService.RenderStepped:Fire(dt)
		local ordered = table.clone(bindings)
		table.sort(ordered, function(a, b)
			return a.priority < b.priority
		end)
		for _, binding in ordered do
			if table.find(bindings, binding) ~= nil then
				hooks.spawn(binding.fn, dt)
			end
		end
	end

	function world.renderSteppedCount()
		return runService.RenderStepped:Count()
	end

	function world.renderBindCount()
		return #bindings
	end

	----- Net.fireServer 기록 -----
	world.firedServerCalls = {} -- { name, args(table.pack), time }
	world.serverEvents = {} -- 서버 흉내: 리모트 이름 → 함수(받은 인자들). 없으면 기록만 한다.

	function world.fireServerFromNet(name, ...)
		local args = table.pack(...)
		table.insert(world.firedServerCalls, { name = name, args = args, time = world.now })
		local handler = world.serverEvents[name]
		if handler ~= nil then
			handler(...)
		end
	end

	-- 그 리모트로 클라이언트가 보낸 기록(보낸 순서). name 은 "Combat.Fire" 도 "CombatFire"(Names.Remote 키)도 된다. 생략하면 전부.
	function world.firedServer(name)
		local resolved = name
		if name ~= nil then
			resolved = hooks.loadShared("Names").Remote[name] or name
		end
		local list = {}
		for _, record in world.firedServerCalls do
			if resolved == nil or record.name == resolved then
				table.insert(list, record)
			end
		end
		return list
	end

	function world.clearFiredServer()
		table.clear(world.firedServerCalls)
	end
end

return CombatWorld
