--!strict
-- [서버 서비스 · Priority 89] ModService: 민간 차량 개조 5종(체력·속도·무기 거치·반사판·위장막)의 설치 검증·효과 적용·장부(ModLedger)·거치대·위장막 샘플링·정리·Mod.* 리모트.
-- 계약: docs/stages/stage-10b.md §3.8·§6·§7, 결정 D-273~D-276. 사양: "차량 개조(민간인만, 대상은 맵 기본 스폰 차량과 민간인이 소환한 차량) ... 개조는 그 차량 인스턴스에 붙고, 차량이 사라지면 함께 사라진다."
-- "군대는 건설과 개조를 할 수 없다." / "서버 권한: 개조는 서버에서만 확정한다."
--
-- 이 파일은 얇은 연결부다. 규칙(검사 순서·대상 고르기·효과 값·Attribute 직렬화)은 Logic/ModRules, 장부는 Logic/ModLedger, 위장막 색·재질·샘플링 대상 고르기는 Logic/CamoSample 이 한다.
-- 여기서는 Roblox 사실 모으기(진영·생존·차량 등록·탑승자·거리·해금·파밍 부품·소지품) → 규칙 호출 → 결과 적용(차량 서비스 호출·Attribute·거치대 용접·장부·부품 소모·시그널)만 한다.
--
-- [핵심 불변식]
--   - 클라이언트가 보내는 것은 (차량 참조, 개조 ID, 무기 선택)뿐이다. 차량이 등록된 차량인지·진영·소유·탑승자·사거리·부품 보유는 전부 서버가 다시 검증한다(참조는 참고일 뿐).
--   - 설치(install)는 한 동기 구간이다(yield 없음). 순서: 입력 모으기 → ModRules.check → 효과 적용 → (파밍이면) FarmService.consumeMod → ModLedger.add → Attr.VehicleMods → 시그널.
--     부품 소모가 실패하면 효과를 되돌리고 Failed. 해금이 있으면 해금을 우선(소모 없음). 소모한 파밍 부품은 차량이 사라져도 돌려주지 않는다.
--   - 개조 기록은 서버 메모리의 ModLedger(차량 인스턴스마다 서버 내부 키 "V<번호>")뿐이다: 영속 저장 없음. VehicleService.Despawned·Destroyed 에서 정리한다(두 번 와도 안전).
--     맵 기본 차량의 방치 복귀(같은 인스턴스)는 Despawned 를 내지 않으므로 개조가 유지된다(D-273).
--   - 위장막은 시각 효과뿐이다. 서버는 Attr CamoColor·CamoMaterial 만 쓰고 차체 파트의 색·재질·충돌은 건드리지 않는다(클라이언트가 로컬에서 칠한다).
--   - 서비스끼리 require 하지 않는다(ctx.Services). 없는 서비스는 그 입력만 건너뛴다. Heartbeat 연결은 하나(위장막 누적기), 연결은 Janitor. Init 은 대기하지 않는다.
--
-- 시그널(모듈 로드 시점에 만든다):
--   Installed: :Connect(function(player, vehicle, modId, source) end)    설치 확정 직후. source = "Unlocked"|"Farmed"
--   Cleared:   :Connect(function(vehicle, modIds, reason) end)           reason = "Despawned"|"Destroyed". 개조가 하나라도 있던 차량만
--
-- getCounters(): Installs(성공) · Rejected({ [Code] = 수 }) · Consumed(소모한 파밍 부품) · Cleared(정리한 차량 수) · CamoSamples(위장막 Raycast 수) · CamoWrites(Attribute 를 다시 쓴 수) ·
--   CamoVehicles(지금 위장막 샘플링 대상 차량 수, 현재값) · Mounted(지금 거치대가 붙은 차량 수, 현재값).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local ModsData = require(Shared:WaitForChild("Data"):WaitForChild("Mods"))
local Logic = Shared:WaitForChild("Logic")
local CamoSample = require(Logic:WaitForChild("CamoSample"))
local ModLedger = require(Logic:WaitForChild("ModLedger"))
local ModRules = require(Logic:WaitForChild("ModRules"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))
local Validate = require(Util:WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type PlayerRecord = {
	LastInstallAt: number?, -- 마지막 "성공한" 설치 시각(플레이어 쿨다운)
}

-- 위장막 샘플링 대상 한 대. Written = 마지막으로 Attribute 에 쓴 샘플, LastAt/LastPos = 마지막으로 Raycast 한 시각·위치(쓰지 않았어도 갱신)
type CamoEntry = {
	Vehicle: Model,
	Key: string,
	Written: CamoSample.Sample?,
	LastAt: number?,
	LastPos: CamoSample.Vec3?,
}

export type Snapshot = {
	Seq: number,
	Target: Model?,
	TargetVehicleId: string?,
	Installed: { [string]: boolean },
	CooldownEndsAt: number,
	OwnedWeapons: { [string]: boolean },
}

type Counters = {
	Installs: number,
	Rejected: { [string]: number },
	Consumed: number,
	Cleared: number,
	CamoSamples: number,
	CamoWrites: number,
	CamoVehicles: number,
	Mounted: number,
}

local ModService = {}
ModService.Name = "ModService"
ModService.Priority = 89

ModService.Installed = Signal.new()
ModService.Cleared = Signal.new()

local LOG_TAG = "Mod"
local PHASE_ALIVE = "Alive"
local ROOT_PART = "HumanoidRootPart"
local KEY_PREFIX = "V"
local FACTION_CIVILIAN: string = Names.Faction.Civilian
local CODE = ModRules.Code
local SOURCE = ModRules.Source
local REASON_DESPAWNED = "Despawned"
local REASON_DESTROYED = "Destroyed"
local EFFECT_HEALTH = "HealthScale"
local EFFECT_SPEED = "SpeedScale"
local EFFECT_DETECTION = "DetectionScale"
local EFFECT_MOUNT = "WeaponMount"
local EFFECT_CAMO = "Camo"
local VEHICLE_CLASS = "Model"
local CANDIDATE_KEY_FORMAT = "%06d" -- findTarget 후보 임시 키(등록 순서 그대로 사전순이 되도록 자리를 채운다)

local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local services: { [string]: any } = {}
local players: { [Player]: PlayerRecord } = {}
local ledger = ModLedger.new()
local vehicleKeys: { [Model]: string } = {} -- 개조가 붙은 차량 → 서버 내부 키("V<번호>". 클라이언트에는 노출하지 않는다)
local keyCounter = 0
local camoEntries: { [Model]: CamoEntry } = {}
local camoCount = 0
local mounts: { [Model]: Model } = {} -- 차량 → 거치대 Model
local mountCount = 0
local snapshotSeq = 0 -- 서버 전역 단조 증가(Mod.GetState 응답)
local camoElapsed = 0 -- 위장막 샘플링 누적기(주기 = Config.Mod.Camo.TickInterval)
local counters: Counters = {
	Installs = 0,
	Rejected = {},
	Consumed = 0,
	Cleared = 0,
	CamoSamples = 0,
	CamoWrites = 0,
	CamoVehicles = 0,
	Mounted = 0,
}

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local factionService: any = nil
local spawnService: any = nil
local mapService: any = nil
local vehicleService: any = nil
local shopService: any = nil
local farmService: any = nil
local weaponService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Mod.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function bump(map: { [string]: number }, key: string)
	map[key] = (map[key] or 0) + 1
end

local function ensurePlayer(player: Player): PlayerRecord
	local record = players[player]
	if record == nil then
		record = { LastInstallAt = nil }
		players[player] = record
	end
	return record
end

local function humanoidOf(character: Instance?): Humanoid?
	if character == nil then
		return nil
	end
	return character:FindFirstChildOfClass("Humanoid")
end

local function rootOf(character: Model): BasePart?
	local root = character:FindFirstChild(ROOT_PART)
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return character.PrimaryPart
end

-- 서버 사실로 본 "살아 있는 상태": Humanoid 가 살아 있고 스폰 단계가 Alive(SpawnService 가 있을 때)
local function isAlive(player: Player, humanoid: Humanoid?): boolean
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	return spawnService == nil or spawnService.getPhase(player) == PHASE_ALIVE
end

local function horizontalDistance(a: Vector3, b: Vector3): number
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function color3ToRgb(color: Color3): CamoSample.Color
	return { r = color.R * 255, g = color.G * 255, b = color.B * 255 }
end

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

----------------------------------------------------------------------
-- 차량 사실 모으기
----------------------------------------------------------------------

-- 개조 대상 검사용 차량 사실(등록된 차량이 아니면 nil)
local function targetOf(vehicle: Model): ModRules.TargetInput?
	if vehicleService == nil or vehicleService.getVehicleOf(vehicle) ~= vehicle then
		return nil
	end
	local info = vehicleService.getVehicleInfo(vehicle)
	if info == nil then
		return nil
	end
	return {
		Alive = info.Alive == true,
		-- D-403: 정제소에서 소환한 군 차량은 "민간인이 소환한 차량"이라 개조 규칙이 그대로 적용된다(소유자 규칙 NotYours 도 그대로)
		VehicleFaction = if vehicle:GetAttribute(Names.Attr.RefineryVehicle) == true
			then FACTION_CIVILIAN
			else info.Faction,
		IsDefault = info.Default == true,
		OwnerUserId = info.OwnerUserId,
		Occupied = #vehicleService.getOccupants(vehicle) > 0,
	}
end

-- 플레이어 루트와 차량 PrimaryPart 의 수평 거리(어느 쪽이든 없으면 무한대)
local function distanceTo(player: Player, vehicle: Model): number
	local character = player.Character
	local root = if character ~= nil then rootOf(character) else nil
	local primary = vehicle.PrimaryPart
	if root == nil or primary == nil then
		return math.huge
	end
	return horizontalDistance(root.Position, primary.Position)
end

-- 거치 허용 무기 4종 중 그 사람이 해금했거나 지금 소지품(로드아웃)에 가진 것 { [Wpn 상품 ID] = true }
local function ownedWeapons(player: Player): { [string]: boolean }
	local owned: { [string]: boolean } = {}
	local loadoutIds: { [string]: boolean } = {}
	if weaponService ~= nil then
		local loadout = weaponService.getLoadout(player)
		if loadout ~= nil then
			for _, slot in loadout.Slots do
				loadoutIds[slot.WeaponId] = true
			end
		end
	end
	for itemId in Config.Mod.WeaponMount.Allowed do
		if loadoutIds[itemId] == true or (shopService ~= nil and shopService.isUnlocked(player, itemId) == true) then
			owned[itemId] = true
		end
	end
	return owned
end

local function unlockedBy(player: Player, modId: any): boolean
	return type(modId) == "string" and shopService ~= nil and shopService.isUnlocked(player, modId) == true
end

local function farmCountOf(player: Player, modId: any): number
	if type(modId) ~= "string" or farmService == nil then
		return 0
	end
	local count = farmService.getModCount(player, modId)
	return if isFiniteNumber(count) then count else 0
end

local function vehicleKeyOf(vehicle: Instance?): string?
	if vehicle == nil then
		return nil
	end
	return vehicleKeys[vehicle :: Model]
end

local function newVehicleKey(vehicle: Model): string
	local existing = vehicleKeys[vehicle]
	if existing ~= nil then
		return existing
	end
	keyCounter += 1
	local key = KEY_PREFIX .. tostring(keyCounter)
	vehicleKeys[vehicle] = key
	return key
end

----------------------------------------------------------------------
-- 위장막 샘플링(Raycast 1회 → Attribute)
----------------------------------------------------------------------

-- 차량 아래 지면을 한 번 쏴서 CamoSample.Hit 으로 바꾼다. 물·허공은 nil(마지막 값 유지)
local function groundHitUnder(vehicle: Model, excluded: { Instance }): CamoSample.Hit?
	local primary = vehicle.PrimaryPart
	if primary == nil then
		return nil
	end
	local camo = Config.Mod.Camo
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local filter: { Instance } = table.clone(excluded)
	table.insert(filter, vehicle)
	params.FilterDescendantsInstances = filter
	params.IgnoreWater = false
	local origin = primary.Position + Vector3.new(0, camo.RayStartHeight, 0)
	local result = workspace:Raycast(origin, Vector3.new(0, -camo.RayLength, 0), params)
	counters.CamoSamples += 1
	if result == nil or result.Material == Enum.Material.Water then
		return nil
	end
	local terrain = workspace.Terrain
	if result.Instance == terrain then
		return {
			Material = result.Material.Name,
			IsTerrain = true,
			TerrainColor = color3ToRgb(terrain:GetMaterialColor(result.Material)),
		}
	end
	local hitColor: CamoSample.Color? = nil
	if result.Instance:IsA("BasePart") then
		local partColor: Color3? = (result.Instance :: BasePart).Color
		if partColor ~= nil then -- 색을 못 읽으면 허용 재질 표의 대체 색을 쓴다(CamoSample.sample)
			hitColor = color3ToRgb(partColor)
		end
	end
	return { Material = result.Material.Name, IsTerrain = false, Color = hitColor }
end

-- 한 대를 샘플링한다(위치·시각 기록 + 바뀐 만큼만 Attribute). 서버는 차체 파트를 건드리지 않는다.
local function sampleCamo(entry: CamoEntry, excluded: { Instance }, now: number)
	local vehicle = entry.Vehicle
	local primary = vehicle.PrimaryPart
	if primary == nil then
		return
	end
	local position = primary.Position
	entry.LastAt = now
	entry.LastPos = { x = position.X, y = position.Y, z = position.Z }
	local sample = CamoSample.sample(Config.Mod.Camo, groundHitUnder(vehicle, excluded))
	if sample == nil then
		return -- 물·허공: 마지막 값을 유지한다
	end
	local write, nextSample = CamoSample.decide(Config.Mod.Camo, entry.Written, sample)
	if not write then
		return
	end
	entry.Written = nextSample
	counters.CamoWrites += 1
	vehicle:SetAttribute(
		Names.Attr.CamoColor,
		Color3.fromRGB(nextSample.Color.r, nextSample.Color.g, nextSample.Color.b)
	)
	vehicle:SetAttribute(Names.Attr.CamoMaterial, nextSample.Material)
	verbose("위장막 %s: %s", entry.Key, nextSample.Material)
end

-- 캐릭터 전부·건설물 폴더(지면이 아니다)
local function excludedForCamo(): { Instance }
	local list: { Instance } = {}
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil then
			table.insert(list, player.Character)
		end
	end
	local builds = workspace:FindFirstChild(Names.Folder.PlayerBuilds)
	if builds ~= nil then
		table.insert(list, builds)
	end
	return list
end

local function registerCamo(vehicle: Model, key: string)
	if camoEntries[vehicle] ~= nil then
		return
	end
	local entry: CamoEntry = { Vehicle = vehicle, Key = key, Written = nil, LastAt = nil, LastPos = nil }
	camoEntries[vehicle] = entry
	camoCount += 1
	sampleCamo(entry, excludedForCamo(), serverNow()) -- 설치되면 즉시 한 번
end

local function unregisterCamo(vehicle: Model)
	if camoEntries[vehicle] ~= nil then
		camoEntries[vehicle] = nil
		camoCount -= 1
	end
end

-- Heartbeat 한 곳: 누적기가 Camo.TickInterval 을 넘을 때만 점검한다. 대상이 없으면 즉시 반환.
local function onHeartbeat(deltaTime: number)
	if camoCount == 0 then
		camoElapsed = 0
		return
	end
	camoElapsed += deltaTime
	if camoElapsed < Config.Mod.Camo.TickInterval then
		return
	end
	camoElapsed = 0
	local now = serverNow()
	local dueEntries: { CamoSample.DueEntry } = {}
	local gone: { Model } = {}
	for vehicle, entry in camoEntries do
		local primary = vehicle.PrimaryPart
		if vehicle.Parent == nil or primary == nil then
			table.insert(gone, vehicle) -- 신호 없이 사라진 차량
		else
			local position = primary.Position
			table.insert(dueEntries, {
				Key = entry.Key,
				LastAt = entry.LastAt,
				LastPos = entry.LastPos,
				Position = { x = position.X, y = position.Y, z = position.Z },
			})
		end
	end
	for _, vehicle in gone do
		ModService._clearVehicle(vehicle, REASON_DESPAWNED)
	end
	if #dueEntries == 0 then
		return
	end
	local picked = CamoSample.pickDue(Config.Mod.Camo, dueEntries, now)
	if #picked == 0 then
		return
	end
	local byKey: { [string]: CamoEntry } = {}
	for _, entry in camoEntries do
		byKey[entry.Key] = entry
	end
	local excluded = excludedForCamo()
	for _, key in picked do
		local entry = byKey[key]
		if entry ~= nil then
			sampleCamo(entry, excluded, now)
		end
	end
end

----------------------------------------------------------------------
-- 거치대(차량 위 무기 거치)
----------------------------------------------------------------------

-- 회색 박스 거치대를 만들어 차량 PrimaryPart 에 용접한다(충돌·질량 없음). 만들지 못하면 nil
local function attachMount(vehicle: Model): Model?
	local primary = vehicle.PrimaryPart
	if primary == nil then
		return nil
	end
	local cfg = Config.Mod.WeaponMount
	local ok, made = pcall(ModelFactory.create, cfg.VisualAsset)
	if not ok or made == nil then
		return nil
	end
	local mount = made :: Model
	local body = mount.PrimaryPart
	if body == nil then
		mount:Destroy()
		return nil
	end
	local offset = cfg.VisualOffset
	mount:PivotTo(primary.CFrame * CFrame.new(offset[1], offset[2], offset[3]))
	for _, descendant in mount:GetDescendants() do
		if descendant:IsA("BasePart") then
			local part = descendant :: BasePart
			part.Anchored = false
			part.CanCollide = false
			part.Massless = true
		end
	end
	local weld = Instance.new("WeldConstraint")
	weld.Name = "MountWeld"
	weld.Part0 = primary
	weld.Part1 = body
	weld.Parent = body
	mount.Parent = vehicle
	return mount
end

local function removeMount(vehicle: Model)
	local mount = mounts[vehicle]
	if mount ~= nil then
		mounts[vehicle] = nil
		mountCount -= 1
		mount:Destroy()
	end
end

----------------------------------------------------------------------
-- 효과 적용·되돌리기
----------------------------------------------------------------------

-- 새 개조 하나의 효과를 차량에 적용한다. 반환 = 성공 여부(실패하면 아무것도 남기지 않는다)
local function applyEffect(vehicle: Model, modId: string, key: string, resolved: string?): boolean
	local info = ModsData.Info[modId]
	if info == nil then
		return false
	end
	local effects = ModRules.effects(Config.Mod, ModsData, { modId }, resolved)
	local effect = info.Effect
	if effect == EFFECT_HEALTH then
		return vehicleService ~= nil and vehicleService.setHealthScale(vehicle, effects.HealthScale) == true
	elseif effect == EFFECT_SPEED then
		return vehicleService ~= nil and vehicleService.setSpeedScale(vehicle, effects.SpeedScale) == true
	elseif effect == EFFECT_DETECTION then
		vehicle:SetAttribute(Names.Attr.DetectionScale, effects.DetectionScale)
		return true
	elseif effect == EFFECT_MOUNT then
		local weaponId = effects.MountedWeapon
		if weaponId == nil then
			return false
		end
		local mount = attachMount(vehicle)
		if mount == nil then
			return false
		end
		mounts[vehicle] = mount
		mountCount += 1
		vehicle:SetAttribute(Names.Attr.MountedWeapon, weaponId)
		return true
	elseif effect == EFFECT_CAMO then
		registerCamo(vehicle, key)
		return true
	end
	return false
end

-- applyEffect 를 되돌린다(부품 소모 실패 시). 체력·속도는 기본 배율 1 로 돌린다.
local function revertEffect(vehicle: Model, modId: string)
	local info = ModsData.Info[modId]
	if info == nil then
		return
	end
	local effect = info.Effect
	if effect == EFFECT_HEALTH and vehicleService ~= nil then
		vehicleService.setHealthScale(vehicle, 1)
	elseif effect == EFFECT_SPEED and vehicleService ~= nil then
		vehicleService.setSpeedScale(vehicle, 1)
	elseif effect == EFFECT_DETECTION then
		vehicle:SetAttribute(Names.Attr.DetectionScale, nil)
	elseif effect == EFFECT_MOUNT then
		removeMount(vehicle)
		vehicle:SetAttribute(Names.Attr.MountedWeapon, nil)
	elseif effect == EFFECT_CAMO then
		unregisterCamo(vehicle)
		vehicle:SetAttribute(Names.Attr.CamoColor, nil)
		vehicle:SetAttribute(Names.Attr.CamoMaterial, nil)
	end
end

----------------------------------------------------------------------
-- 설치
----------------------------------------------------------------------

-- 아직 개조가 하나도 없는 차량의 임시 키를 돌려둔다(설치 실패 때)
local function releaseKeyIfEmpty(vehicle: Model, key: string)
	if #ModLedger.list(ModsData, ledger, key) == 0 then
		vehicleKeys[vehicle] = nil
	end
end

local function reject(code: string): (boolean, string)
	bump(counters.Rejected, code)
	return false, code
end

function ModService.install(player: Player, vehicle: any, modId: any, option: any): (boolean, string)
	local maxLength = Config.Mod.Client.MaxIdLength
	-- ① 인자 모양(리모트 인자는 무엇이든 올 수 있다)
	if
		typeof(player) ~= "Instance"
		or not Validate.instanceOf(vehicle, VEHICLE_CLASS)
		or not Validate.string(modId, maxLength, 1)
		or (option ~= nil and not Validate.string(option, maxLength, 1))
	then
		return reject(CODE.Invalid)
	end
	local car = vehicle :: Model
	local record = ensurePlayer(player)

	-- ② 입력 모으기(서버 사실만)
	local now = serverNow()
	local character = player.Character
	local humanoid = humanoidOf(character)
	local plan = if mapService ~= nil then mapService.getPlan() else nil
	local key = vehicleKeyOf(car)
	local freeInstall = Config.Debug.Mod.FreeInstall == true
	local code, source, resolved = ModRules.check(Config.Mod, ModsData, {
		ModId = modId,
		Faction = if factionService ~= nil then factionService.getFaction(player) else nil,
		Alive = isAlive(player, humanoid),
		Ready = plan ~= nil and not (spawnService ~= nil and spawnService.isSpawnHeld() == true),
		UserId = player.UserId,
		Target = targetOf(car),
		Seated = humanoid ~= nil and humanoid.SeatPart ~= nil,
		Distance = distanceTo(player, car),
		Now = now,
		LastInstallAt = record.LastInstallAt,
		Installed = key ~= nil and ModLedger.has(ledger, key, modId),
		Unlocked = unlockedBy(player, modId),
		FarmCount = farmCountOf(player, modId),
		Option = option,
		Owned = ownedWeapons(player),
		FreeInstall = freeInstall,
	})

	-- ③ 거절
	if code ~= CODE.Ok or source == nil then
		verbose("%s 개조 거절: %s(%s)", player.Name, code, tostring(modId))
		return reject(code)
	end

	-- ④ 적용(순서가 계약): 효과 → 부품 소모 → 장부 → Attribute
	local id = modId :: string
	local vehicleKey = newVehicleKey(car)
	if not applyEffect(car, id, vehicleKey, resolved) then
		releaseKeyIfEmpty(car, vehicleKey)
		return reject(CODE.Failed)
	end
	if source == SOURCE.Farmed then
		if farmService == nil or farmService.consumeMod(player, id) ~= true then
			revertEffect(car, id)
			releaseKeyIfEmpty(car, vehicleKey)
			return reject(CODE.Failed)
		end
		counters.Consumed += 1
	end
	local addCode = ModLedger.add(ModsData, ledger, vehicleKey, id, { Source = source, Option = resolved })
	if addCode ~= ModLedger.Code.Ok then
		revertEffect(car, id)
		releaseKeyIfEmpty(car, vehicleKey)
		return reject(CODE.Failed)
	end
	car:SetAttribute(Names.Attr.VehicleMods, ModRules.modsAttr(ModsData, ModLedger.list(ModsData, ledger, vehicleKey)))
	record.LastInstallAt = now
	counters.Installs += 1
	counters.CamoVehicles = camoCount
	counters.Mounted = mountCount
	verbose("%s 개조 설치: %s → %s (%s)", player.Name, id, vehicleKey, source)
	ModService.Installed:Fire(player, car, id, source)
	return true, CODE.Ok
end

----------------------------------------------------------------------
-- 정리(차량이 사라지면 개조도 함께)
----------------------------------------------------------------------

-- 그 차량의 개조 기록·Attribute·거치대·위장막 항목을 지운다(개조가 없던 차량은 아무 일도 없다 — 두 번 와도 안전).
-- 내부용으로 서비스 표에 노출하지만 시험·다른 서비스가 부르는 API 가 아니다(이름 앞 밑줄).
function ModService._clearVehicle(vehicle: Model, reason: string)
	local key = vehicleKeys[vehicle]
	if key == nil then
		return
	end
	vehicleKeys[vehicle] = nil
	local removed = ModLedger.remove(ledger, key)
	unregisterCamo(vehicle)
	removeMount(vehicle)
	vehicle:SetAttribute(Names.Attr.VehicleMods, nil)
	vehicle:SetAttribute(Names.Attr.MountedWeapon, nil)
	vehicle:SetAttribute(Names.Attr.CamoColor, nil)
	vehicle:SetAttribute(Names.Attr.CamoMaterial, nil)
	vehicle:SetAttribute(Names.Attr.DetectionScale, nil)
	counters.CamoVehicles = camoCount
	counters.Mounted = mountCount
	if #removed == 0 then
		return
	end
	counters.Cleared += 1
	verbose("개조 정리 %s(%s): %d 개", key, reason, #removed)
	ModService.Cleared:Fire(vehicle, removed, reason)
end

local function onDespawned(vehicle: Model, _ownerUserId: any, _reason: any)
	ModService._clearVehicle(vehicle, REASON_DESPAWNED)
end

local function onDestroyed(vehicle: Model, _attacker: any, _ownerUserId: any)
	ModService._clearVehicle(vehicle, REASON_DESTROYED)
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 그 차량의 개조 ID(registry 순서 복사본). 차량이 아니거나 개조가 없으면 빈 목록
function ModService.getMods(vehicle: Instance?): { string }
	local key = vehicleKeyOf(vehicle)
	if key == nil then
		return {}
	end
	return ModLedger.list(ModsData, ledger, key)
end

-- 가장 가까운 개조 가능 차량(ModRules.pickTarget 과 같은 규칙). 없으면 nil
function ModService.findTarget(player: Player): Model?
	if typeof(player) ~= "Instance" or vehicleService == nil then
		return nil
	end
	local candidates: { ModRules.Candidate } = {}
	local byKey: { [string]: Model } = {}
	for index, instance in CollectionService:GetTagged(Names.Tag.Vehicle) do
		if instance:IsA(VEHICLE_CLASS) then
			local vehicle = instance :: Model
			local target = targetOf(vehicle)
			if target ~= nil then
				local key = string.format(CANDIDATE_KEY_FORMAT, index)
				byKey[key] = vehicle
				table.insert(candidates, {
					Key = key,
					Distance = distanceTo(player, vehicle),
					Eligible = ModRules.vehicleCheck(Config.Mod, target, player.UserId) == CODE.Ok,
				})
			end
		end
	end
	local picked = ModRules.pickTarget(Config.Mod, candidates)
	return if picked ~= nil then byKey[picked] else nil
end

-- Mod.GetState 응답: 접속 중인 살아 있는 민간인만(아니면 nil). 클라이언트가 보낸 인자는 받지도 않는다.
function ModService.getSnapshot(player: Player): Snapshot?
	if typeof(player) ~= "Instance" or player.Parent ~= Players then
		return nil
	end
	if factionService == nil or factionService.getFaction(player) ~= FACTION_CIVILIAN then
		return nil
	end
	if not isAlive(player, humanoidOf(player.Character)) then
		return nil
	end
	local record = ensurePlayer(player)
	local target = ModService.findTarget(player)
	local info = if target ~= nil and vehicleService ~= nil then vehicleService.getVehicleInfo(target) else nil
	local installed: { [string]: boolean } = {}
	for _, modId in ModService.getMods(target) do
		installed[modId] = true
	end
	snapshotSeq += 1
	local lastAt = record.LastInstallAt
	return {
		Seq = snapshotSeq,
		Target = target,
		TargetVehicleId = if info ~= nil then info.Id else nil,
		Installed = installed,
		CooldownEndsAt = if lastAt ~= nil then lastAt + Config.Mod.Install.Cooldown else 0,
		OwnedWeapons = ownedWeapons(player),
	}
end

function ModService.getCounters(): Counters
	return {
		Installs = counters.Installs,
		Rejected = table.clone(counters.Rejected),
		Consumed = counters.Consumed,
		Cleared = counters.Cleared,
		CamoSamples = counters.CamoSamples,
		CamoWrites = counters.CamoWrites,
		CamoVehicles = camoCount,
		Mounted = mountCount,
	}
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function ModService.Init(ctx: Context)
	services = ctx.Services
	factionService = services.FactionService
	spawnService = services.SpawnService
	mapService = services.MapService
	vehicleService = services.VehicleService
	shopService = services.ShopService
	farmService = services.FarmService
	weaponService = services.WeaponService
	assert(
		vehicleService ~= nil and vehicleService.Despawned ~= nil and vehicleService.Destroyed ~= nil,
		"ModService: VehicleService 가 필요하다(Priority 76 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	camoElapsed = 0

	-- 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다. 인자는 install 안에서 검증한다.
	Net.onServerInvoke(Names.Remote.ModGetState, function(player: Player): any?
		return ModService.getSnapshot(player)
	end)
	Net.onServerInvoke(
		Names.Remote.ModInstall,
		function(player: Player, vehicle: any, modId: any, option: any): (boolean, string)
			return ModService.install(player, vehicle, modId, option)
		end
	)

	janitor:Add(vehicleService.Despawned:Connect(onDespawned))
	janitor:Add(vehicleService.Destroyed:Connect(onDestroyed))
	janitor:Add(Players.PlayerAdded:Connect(ensurePlayer))
	janitor:Add(Players.PlayerRemoving:Connect(function(player: Player)
		players[player] = nil
	end))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 기록을 만든다
	for _, player in Players:GetPlayers() do
		ensurePlayer(player)
	end
end

function ModService.Start(_ctx: Context?) end

return ModService
