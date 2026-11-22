--!strict
-- [서버 서비스 · Priority 76] VehicleService: 차량 소환·소유 규칙·좌석 탑승/하차(교차 탑승)·내구도/파괴·맵 기본 차량·서버 속도 점검·정리. 계약: docs/stages/stage-6a.md §3.6·§6·§7, 결정 D-129~D-140.
--
-- 이 파일은 얇은 연결부다. 규칙(소환 검증 순서·패드 선택·플레이어당 1대·탑승 판정·하차 후보·내구도·속도 점검)은 순수 모듈 Logic/Vehicle* 가 하고,
-- 여기서는 Roblox 사건(Vehicle.* 리모트·Vehicle.Board·좌석 Occupant 변화·FactionChanged·PlayerRemoving·Heartbeat) ↔ 규칙 호출 + 결과 적용(좌석·소유권·Attribute·시그널·로그)만 한다.
-- 차량 몸은 server/Vehicle/VehicleBody(ModelFactory 모델 → 좌석·충돌·Attribute·태그)가, 맵 기본 차량의 스폰·방치·리스폰은 server/Vehicle/DefaultVehicles 가 맡는다(둘 다 서비스 폴더 밖이라 모듈 로드 시점에 읽는다).
--
-- 서버 권한: 클라이언트가 보내는 것은 소환 요청(itemId)·하차 요청(인자 없음)·상태 조회뿐이다. 소환 가능 여부·해금·패드·쿨다운·탑승·내구도·속도 판정은 전부 서버 상태로 정한다.
-- 탑승 요청은 Vehicle.Board 리모트에서 거리·조준·좌석 상태를 검증한다. 좌석은 비어 있는 동안 늘 Disabled = true 라서 접촉으로는 앉지 못하고, 승인된 탑승만 잠깐 풀고 seat:Sit 한다.
-- 주행은 클라이언트 물리(운전자에게 네트워크 소유권)라서 서버의 방어는 Heartbeat 한 곳의 속도·높이 점검(VehicleCheck)뿐이다.
-- 차량 Attribute·소유 규칙은 이 서비스만 바꾼다. 차량 피해는 CombatService.applyDamage 가 차량 분기에서 VehicleService.damage 로 넘긴다(직접 VehicleHealth 쓰기 금지).
-- 서비스끼리 require 하지 않고 ctx.Services 로 쓴다(FactionService 필수, 나머지는 없으면 건너뛴다: ShopService 없으면 NotUnlocked, MapService 없으면 NotReady).
-- 7a 함선(계약 docs/stages/stage-7a.md §3.6, D-172~D-183): 해군기지 ShipSpawns 를 Ship 패드로 편다 · 소환 자세 = 수면 - 흘수 · 빈 배는 Anchored(운전석 점유 때 풀고 소유권 이전) ·
-- 갑판 하차 · 공용 고속 점검 틱에서 runShipChecks(수평 속도·수면 대역·항행 불가) · Ship.GetNavMask(캐시된 NavPack).
-- 7b 항모 갑판(계약 docs/stages/stage-7b.md §3.4, D-188~D-199): 차량마다 일련번호(Serial)·항모 식별자(CarrierId) · collectPads 가 살아 있고 정지한 군 항모의 갑판 항공 패드를 더함 ·
-- 갑판 소환 자세 · 스냅샷 BasePads/Deck · getCarriers/getCarrier(스폰 선택 서비스가 씀) · repair + 네 번째 누적기의 수리 틱(반경 안 아군 함선 회복).
-- 갑판 필드가 없는 상황(항모 없음)에서는 7a 와 똑같이 동작한다(추가만).
-- 10a 민간 소환(계약 docs/stages/stage-10a.md §3.7, D-251~D-253): summon 맨 앞에서 진영이 민간인이면 summonCivilian(기지 패드 없이 플레이어 앞 지면의 빈자리, 해금 또는 파밍 권리 필요)으로 분기한다.
-- 군·괴수 경로·getSnapshot·getCounters·getVehicleInfo 는 그대로다(추가만). 파밍 권리로 소환한 차량에는 Attr VehicleFarmed(소유자 장부 세대)·Tag Farmed 를 단다. getSummonInfo = 민간인 차고 창용 쿨다운·현재 차량.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local DataFolder = Shared:WaitForChild("Data")
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local MapKinds = require(DataFolder:WaitForChild("MapKinds"))
local Logic = Shared:WaitForChild("Logic")
local AircraftCheck = require(Logic:WaitForChild("AircraftCheck"))
local AircraftCrash = require(Logic:WaitForChild("AircraftCrash"))
local AircraftDrive = require(Logic:WaitForChild("AircraftDrive"))
local BridgeDeck = require(Logic:WaitForChild("BridgeDeck"))
local CarrierDeck = require(Logic:WaitForChild("CarrierDeck"))
local CarrierRepair = require(Logic:WaitForChild("CarrierRepair"))
local NavPack = require(Logic:WaitForChild("NavPack"))
local ShipCheck = require(Logic:WaitForChild("ShipCheck"))
local ShipDrive = require(Logic:WaitForChild("ShipDrive"))
local VehicleCheck = require(Logic:WaitForChild("VehicleCheck"))
local VehicleDamage = require(Logic:WaitForChild("VehicleDamage"))
local VehicleDrive = require(Logic:WaitForChild("VehicleDrive"))
local VehicleRules = require(Logic:WaitForChild("VehicleRules"))
local Boarding = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleBoarding"))
local BoardingUtil = require(Shared:WaitForChild("Util"):WaitForChild("VehicleBoardingUtil"))

local ProfileSchema = require(Logic:WaitForChild("ProfileSchema"))
local FarmSummon = require(Logic:WaitForChild("FarmSummon"))
local Assets = require(Shared:WaitForChild("Assets"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

-- 도우미 모듈은 서버 폴더의 Vehicle 아래(서비스 폴더 밖)에 있다. 서비스끼리가 아니라 서비스 ↔ 자기 도우미라서 require 해도 된다(MonsterService 와 같은 규약).
local VehicleFolder = script.Parent.Parent:WaitForChild("Vehicle")
local VehicleBody = require(VehicleFolder:WaitForChild("VehicleBody"))
local OccupantVisibility = require(VehicleFolder:WaitForChild("OccupantVisibility"))
local FieldPlacement = require(VehicleFolder:WaitForChild("FieldPlacement"))
local DefaultVehicles = require(VehicleFolder:WaitForChild("DefaultVehicles"))
-- 10a: 민간 소환 자리 점검 도우미(src/server/Farm). 같은 규약(서비스 폴더 밖 도우미 모듈).
local FarmFolder = script.Parent.Parent:WaitForChild("Farm")
local FarmPlacement = require(FarmFolder:WaitForChild("FarmPlacement"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 좌석 한 칸의 서버 상태
type SeatRecord = {
	Part: BasePart,
	Name: string,
	Role: string,
	Occupant: Player?, -- 승인되어 앉은 사람
	Humanoid: Humanoid?,
	RestoreVisibility: (() -> ())?,
}

-- 항공기 상태(6c). 운전자가 앉은 동안만 Check·Crash 가 있다(내리면 nil).
type AirState = {
	Model: string, -- Data/Vehicles.Info[ID].FlightModel
	Stats: any, -- Config.Aircraft.Stats[ID]
	Check: AircraftCheck.Check?,
	Crash: AircraftCrash.State?,
}

-- 함선 상태(7a). 운전자가 앉은 동안만 Check 가 있다(내리면 nil).
type ShipState = {
	Stats: any, -- Config.Ship.Stats[ID]
	HalfHeight: number, -- 선체 반높이(Primary.Size.Y / 2): 수면 높이 점검이 쓴다
	Check: ShipCheck.Check?,
}

-- 등록된 차량 하나. 약한 키가 아니다: 제거·파괴 때 직접 지운다.
type VehicleRecord = {
	Id: string,
	Info: VehicleRules.VehicleInfo,
	Model: Model,
	Primary: BasePart,
	Owner: number?, -- 소유자 UserId(맵 기본 차량·summonForTest 소유자 없음이면 nil)
	Default: boolean, -- 맵 기본 차량 표시(Attr VehicleDefault)
	Seats: { [BasePart]: SeatRecord },
	SeatOrder: { SeatRecord }, -- 운전석 먼저
	Driver: Player?,
	Check: VehicleCheck.Check?,
	Air: AirState?, -- 항공기(Info.Class == "Air" 이고 Config.Aircraft.Stats[ID] 가 있을 때)만
	Ship: ShipState?, -- 함선(Info.Class == "Ship" 이고 Config.Ship.Stats[ID] 가 있을 때)만
	Serial: number, -- (7b) 차량 생성마다 +1 하는 일련번호(결정적 순서: 갑판 패드·수리 틱·항모 목록). Init 에서 리셋하지 않는다
	CarrierId: string?, -- (7b) 항모(Info.Deck ~= nil)의 식별자 "C" .. Serial. 클라이언트가 스폰 선택 때 그대로 되돌려 보낸다
	Destroyed: boolean,
	Janitor: Janitor.Janitor,
}

type PlayerState = {
	LastSummonAt: number?,
	DriveLockedUntil: number?,
	ReseatLockedUntil: number?,
}

type Counters = {
	Summons: number,
	SummonRejected: { [string]: number },
	Boards: number,
	BoardRejected: { [string]: number },
	Despawns: { [string]: number },
	Destroyed: number,
	Forced: { [string]: number },
	Checks: number,
	AirChecks: number,
	ShipChecks: number,
	Crashes: number,
	CrashDamage: number,
	DeckSummons: number, -- (7b) 갑판 패드로 성공한 소환
	RepairTicks: number, -- (7b) 항모가 하나 이상 있던 수리 틱
	Repaired: number, -- (7b) 회복 > 0 인 repair 호출 수(수리 틱·직접 호출 모두)
	RepairedHealth: number, -- (7b) 실제 회복량 합계
}

-- (7b) 살아 있는 항모 한 척의 공개 정보(SpawnChoiceService 가 선택 목록·갑판 부활 위치에 쓴다)
export type CarrierInfo = {
	Id: string,
	Model: Model,
	OwnerUserId: number?,
	Faction: string,
	Position: Vector3,
	Yaw: number, -- 라디안(CarrierDeck.yawOf)
	Speed: number, -- 수평 속력(studs/초)
}

export type VehicleInfo = {
	Id: string,
	Class: string,
	Faction: string,
	OwnerUserId: number?,
	DriverUserId: number?,
	Health: number,
	MaxHealth: number,
	Alive: boolean,
	Default: boolean,
	SpeedScale: number,
}

export type DamageInfo = {
	Attacker: Player?,
	AttackerFaction: string?,
	Kind: string,
	Source: string?,
	HitPos: Vector3?,
}

local VehicleService = {}
VehicleService.Name = "VehicleService"
VehicleService.Priority = 76

-- 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   Summoned:  :Connect(function(player: Player, vehicle: Model, vehicleId: string) end)   소환 성공(맵 기본·summonForTest 는 발화하지 않는다)
--   Destroyed: :Connect(function(vehicle: Model, attacker: Player?, ownerUserId: number?) end)   내구도 0(모든 차량). 10단계 파밍 차량 상실 훅
--   Despawned: :Connect(function(vehicle: Model, ownerUserId: number?, reason: string) end)   reason = "Resummon"|"OwnerLeft"|"Faction"|"Server"|"Wreck". 발화 시점에 차량은 이미 등록에서 빠졌다(Model 은 아직 살아 있다)
--   Entered:   :Connect(function(player: Player, vehicle: Model, role: string, seat: BasePart) end)   role = "Driver"|"Passenger"
--   Exited:    :Connect(function(player: Player, vehicle: Model, role: string, reason: string) end)   reason = "Left"|"Eject"|"Despawn"|"Destroyed"|"Check"|"Died"
VehicleService.Summoned = Signal.new()
VehicleService.Destroyed = Signal.new()
VehicleService.Despawned = Signal.new()
VehicleService.Entered = Signal.new()
VehicleService.Exited = Signal.new()

local LOG_TAG = "Vehicle"
local PHASE_ALIVE = "Alive"
local ROOT_PART = "HumanoidRootPart"
local SEAT_WELD = "SeatWeld"
local ROLE_DRIVER = "Driver"
local FACTION_MILITARY: string = Names.Faction.Military
local FACTION_CIVILIAN: string = Names.Faction.Civilian

local CODE = VehicleRules.Code
local BOARD_CODE = VehicleRules.BoardCode
local REASON_RESUMMON = "Resummon"
local REASON_OWNER_LEFT = "OwnerLeft"
local REASON_FACTION = "Faction"
local REASON_SERVER = "Server"
local REASON_WRECK = "Wreck"
local PAD_KIND_SHIP = "Ship" -- Data/Vehicles.PadKinds 의 함선 지점 종류(기지 ShipSpawns 를 이 종류 패드로 편다)
local EXIT_EJECT = "Eject"
local EXIT_DESPAWN = "Despawn"
local EXIT_DESTROYED = "Destroyed"
local EXIT_CHECK = "Check"
local EXIT_DIED = "Died"
local EXIT_LEFT = "Left"
local REJECT_UNAUTHORIZED = "Unauthorized" -- BoardRejected 키: 승인 없이 좌석에 앉은 경우(접촉 앉기 등 우회)
local FACTION_LEFT_REASON = "Left"
local FACTION_SWITCH_REASON = "Switch"

local vehicles: { [Instance]: VehicleRecord } = {}
local owned: { [number]: { Model } } = {} -- UserId → 소유한 살아 있는 차량(소환 순서)
local players: { [Player]: PlayerState } = {}
local pendingBoard: { [BasePart]: Player } = {} -- 탑승 승인 표시(탑승 검증을 통과해 seat:Sit 를 부른 좌석)
local pendingExit: { [BasePart]: string } = {} -- 서버가 시작한 하차의 사유(좌석 점유 변화 처리기가 읽는다)
local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local checkElapsed = 0
local fastElapsed = 0 -- 공용 고속 점검 누적기(항공 + 함선, 주기 = Config.Aircraft.Check.CheckInterval)
local defaultElapsed = 0
local repairElapsed = 0 -- (7b) 네 번째 누적기: 항모 수리 틱(주기 = Config.Carrier.Repair.Interval)
local nextSerial = 0 -- (7b) 차량 일련번호 발급기. 서버 수명 동안 계속 늘어난다(Init 에서 리셋하지 않는다: 항모 식별자가 재사용되지 않게)
local snapshotSeq = 0
local navMaskPlan: any = nil -- 항행 마스크 캐시를 만든 계획(참조가 바뀌면 다시 만든다)
local navMaskPacked: NavPack.Packed? = nil
local deckPlan: any = nil -- 다리 상판 색인을 만든 계획(참조가 바뀌면 다시 만든다)
local deckIndex: BridgeDeck.Index? = nil
local counters: Counters = {
	Summons = 0,
	SummonRejected = {},
	Boards = 0,
	BoardRejected = {},
	Despawns = {},
	Destroyed = 0,
	Forced = {},
	Checks = 0,
	AirChecks = 0,
	ShipChecks = 0,
	Crashes = 0,
	CrashDamage = 0,
	DeckSummons = 0,
	RepairTicks = 0,
	Repaired = 0,
	RepairedHealth = 0,
}
local defaults: DefaultVehicles.Controller? = nil

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local factionService: any = nil
local spawnService: any = nil
local shopService: any = nil
local mapService: any = nil
local combatService: any = nil
local serviceTable: { [string]: any } = {} -- (10a) ctx.Services. FarmService 는 호출 시점에 꺼낸다(Init 순서에 의존하지 않는다)

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Vehicle.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function bump(map: { [string]: number }, key: string)
	map[key] = (map[key] or 0) + 1
end

local function toVec(vector: Vector3): VehicleCheck.Vec3
	return { x = vector.X, y = vector.Y, z = vector.Z }
end

local function isInstance(value: any): boolean
	return typeof(value) == "Instance"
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

local function ensurePlayerState(player: Player): PlayerState
	local state = players[player]
	if state == nil then
		state = { LastSummonAt = nil, DriveLockedUntil = nil, ReseatLockedUntil = nil }
		players[player] = state
	end
	return state
end

-- 서버 사실로 본 "살아 있는 상태": Humanoid 가 살아 있고 스폰 단계가 Alive(SpawnService 가 있을 때)
local function isAlive(player: Player, humanoid: Humanoid?): boolean
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	return spawnService == nil or spawnService.getPhase(player) == PHASE_ALIVE
end

local function setSeatDisabled(seat: BasePart, value: boolean)
	(seat :: any).Disabled = value
end

-- 차량의 모든 파트 속도를 0 으로(되돌림·방치 복귀)
local function zeroVelocity(model: Model)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			(descendant :: BasePart).AssemblyLinearVelocity = Vector3.zero;
			(descendant :: BasePart).AssemblyAngularVelocity = Vector3.zero
		end
	end
end

local function liveCount(): number
	local count = 0
	for _ in vehicles do
		count += 1
	end
	return count
end

local function categoryFull(id: string, replaced: { any }): boolean
	local info = VehiclesData.Info[id]
	if info == nil then
		return false
	end
	local category = VehicleRules.capacityCategory(info)
	local count = 0
	for model, record in vehicles do
		if VehicleRules.capacityCategory(record.Info) == category and table.find(replaced, model) == nil then
			count += 1
		end
	end
	return VehicleRules.categoryFull(Config.Vehicle.Summon.MaxByCategory, category, count)
end

----------------------------------------------------------------------
-- 좌석 점유 해제(장부)와 서버 하차
----------------------------------------------------------------------

-- 좌석 점유자의 장부를 비운다(멱등: 이미 비어 있으면 아무것도 안 한다). 운전석이면 운전자·소유권·점검도 정리하고 Exited 를 발화한다.
local function releaseSeat(record: VehicleRecord, seatRec: SeatRecord, reason: string)
	local player = seatRec.Occupant
	if player == nil then
		return
	end
	seatRec.Occupant = nil
	seatRec.Humanoid = nil
	if seatRec.RestoreVisibility then
		seatRec.RestoreVisibility()
		seatRec.RestoreVisibility = nil
	end
	setSeatDisabled(seatRec.Part, true)
	if seatRec.Role == ROLE_DRIVER then
		record.Driver = nil
		record.Check = nil
		if record.Air ~= nil then
			record.Air.Check = nil
			record.Air.Crash = nil
		end
		if record.Ship ~= nil then
			record.Ship.Check = nil
		end
		record.Model:SetAttribute(Names.Attr.VehicleDriver, nil)
		pcall(function()
			record.Primary:SetNetworkOwner(nil)
		end)
		-- 빈 배는 고정한다(D-177): 소유권을 서버로 돌린 뒤에 고정(앵커된 파트는 SetNetworkOwner 가 오류)
		if record.Ship ~= nil then
			record.Primary.Anchored = true
		end
	end
	verbose("%s 하차(%s, %s)", player.Name, seatRec.Role, reason)
	VehicleService.Exited:Fire(player, record.Model, seatRec.Role, reason)
end

-- 하차 위치: 후보 순서대로 GetPartBoundsInBox 로 비어 있는지 보고 첫 빈 후보, 모두 막혔으면 Top(없으면 마지막 후보).
-- 지상·항공은 VehicleRules.exitCandidates(차체 둘레), 함선(7a, D-183)은 VehicleRules.deckExitCandidates(내리는 좌석 곁 갑판 위 — 물에 빠지지 않게)
local function pickExitPosition(record: VehicleRecord, character: Model, seat: BasePart): Vector3
	local cfg = Config.Vehicle
	local boxCFrame, boxSize = VehicleBody.bounds(record.Model)
	local look = record.Primary.CFrame.LookVector
	local candidates: { VehicleRules.ExitCandidate }
	if record.Ship ~= nil then
		local deck = Config.Ship.Exit
		local origin = seat.Position
		if record.Model:GetAttribute(Names.Attr.VehicleHideOccupants) then
			deck = table.clone(deck)
			deck.SideOffset = boxSize.X * cfg.Occupants.DeckSideRatio
			origin = boxCFrame.Position + Vector3.new(0, boxSize.Y / 2, 0)
		end
		candidates = VehicleRules.deckExitCandidates(deck, toVec(origin), { x = look.X, z = look.Z })
	else
		candidates = VehicleRules.exitCandidates(
			cfg,
			toVec(boxCFrame.Position),
			{ x = look.X, z = look.Z },
			{ w = boxSize.X / 2, h = boxSize.Y / 2, l = boxSize.Z / 2 }
		)
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { record.Model, character }
	local floorClearance = if record.Model:GetAttribute(Names.Attr.VehicleHideOccupants)
		then cfg.Occupants.ExitFloorClearance
		else 0
	local checkSize = Vector3.new(cfg.Exit.CheckSize[1], cfg.Exit.CheckSize[2] - floorClearance, cfg.Exit.CheckSize[3])
	local checkOffset = Vector3.new(0, floorClearance / 2, 0)
	local fallback: Vector3? = nil
	for _, candidate in candidates do
		local position = Vector3.new(candidate.Position.x, candidate.Position.y, candidate.Position.z)
		local blocked = false
		for _, part in workspace:GetPartBoundsInBox(CFrame.new(position + checkOffset), checkSize, params) do
			if part.CanCollide then
				blocked = true
				break
			end
		end
		if not blocked then
			return position
		end
		-- 모두 막혔을 때의 자리: 지상은 Top(없으면 첫 후보), 함선은 마지막 후보(D-183)
		if candidate.Name == "Top" or fallback == nil or record.Ship ~= nil then
			fallback = position
		end
	end
	return fallback or (boxCFrame.Position + Vector3.new(0, boxSize.Y / 2 + cfg.Exit.TopLift, 0))
end

-- 그 사람이 등록 차량 좌석에 앉아 있으면 안전한 위치로 내려놓는다(at 을 주면 그 위치로 — 차량 위치를 믿을 수 없을 때). 돌려주는 값: 내려놓았는가
local function ejectPlayer(player: Player, reason: string, at: Vector3?): boolean
	local character = player.Character
	local humanoid = humanoidOf(character)
	if character == nil or humanoid == nil then
		return false
	end
	local seat = humanoid.SeatPart
	if seat == nil then
		return false
	end
	local record: VehicleRecord? = nil
	local current: Instance? = seat
	while current ~= nil and record == nil do
		record = vehicles[current]
		current = current.Parent
	end
	local seatRec = if record ~= nil then record.Seats[seat] else nil
	if record == nil or seatRec == nil then
		return false
	end

	local position = at or pickExitPosition(record, character, seat)
	pendingExit[seat] = reason
	-- 순서: SeatWeld 제거 → Sit = false → 같은 구간에서 안전 위치로 이동
	local weld = seat:FindFirstChild(SEAT_WELD)
	if weld ~= nil then
		weld:Destroy()
	end
	humanoid.Sit = false
	character:PivotTo(CFrame.new(position))
	ensurePlayerState(player).ReseatLockedUntil = serverNow() + Config.Vehicle.Board.ReseatLockSeconds
	-- 엔진이 점유 변화를 늦게 알려도 장부는 지금 정리한다(처리기는 이미 비어 있으면 무시)
	releaseSeat(record, seatRec, reason)
	pendingExit[seat] = nil
	return true
end

----------------------------------------------------------------------
-- 차량 등록·제거
----------------------------------------------------------------------

local function forget(record: VehicleRecord)
	vehicles[record.Model] = nil
	local owner = record.Owner
	if owner ~= nil then
		local list = owned[owner]
		if list ~= nil then
			local index = table.find(list, record.Model)
			if index ~= nil then
				table.remove(list, index)
			end
			if #list == 0 then
				owned[owner] = nil
			end
		end
	end
end

-- 등록된 차량이면 탑승자를 내려놓고 제거한다. 돌려주는 값: 제거했는가
local function despawnVehicle(vehicle: Instance, reason: string, alreadyDestroying: boolean?): boolean
	local record = vehicles[vehicle]
	if record == nil then
		return false
	end
	for _, seatRec in record.SeatOrder do
		pendingBoard[seatRec.Part] = nil -- 승인 대기도 같이 거둔다(제거된 좌석 파트가 장부에 남지 않게)
		local occupant = seatRec.Occupant
		if occupant ~= nil and not ejectPlayer(occupant, EXIT_DESPAWN) then
			releaseSeat(record, seatRec, EXIT_DESPAWN)
		end
	end
	forget(record)
	bump(counters.Despawns, reason)
	verbose("%s 디스폰(%s)", record.Id, reason)
	VehicleService.Despawned:Fire(record.Model, record.Owner, reason)
	record.Janitor:Cleanup()
	-- Destroying 이벤트에서는 엔진이 이미 삭제 중이다. 재호출하면 잠긴 Parent 오류가 난다.
	if not alreadyDestroying then
		record.Model:Destroy()
	end
	return true
end

----------------------------------------------------------------------
-- 탑승(Vehicle.Board)과 좌석 점유 변화
----------------------------------------------------------------------

local function seatAvailable(seat: BasePart): boolean
	return (seat :: any).Occupant == nil
end

-- 차량 Model 의 지금 내구도 Attribute(없거나 숫자가 아니면 0)
local function healthOf(model: Model): number
	local health = model:GetAttribute(Names.Attr.VehicleHealth)
	return if type(health) == "number" then health else 0
end

-- 탑승 요청 한 건. 한 동기 구간이다(판정 → seat:Sit).
local function onSeatTriggered(record: VehicleRecord, seatRec: SeatRecord, player: Player, transfer: boolean?): string
	local state = players[player]
	local character = player.Character
	local humanoid = humanoidOf(character)
	local root = if character ~= nil then rootOf(character) else nil
	local seat = seatRec.Part
	local previous = if humanoid then humanoid.SeatPart else nil
	local canTransfer = transfer == true and previous ~= nil and record.Seats[previous] ~= nil and previous ~= seat
	if state == nil or player.Parent ~= Players or character == nil or humanoid == nil or root == nil then
		bump(counters.BoardRejected, BOARD_CODE.NoBody)
		return BOARD_CODE.NoBody
	end
	for _, applicant in pendingBoard do
		if applicant == player then
			bump(counters.BoardRejected, BOARD_CODE.Locked)
			return BOARD_CODE.Locked
		end
	end
	local boardingFaction = factionService.getFaction(player)
	if character:GetAttribute(Names.Attr.KaijuDisguised) and record.Info.Faction == FACTION_CIVILIAN then
		boardingFaction = FACTION_CIVILIAN
	end
	local code = VehicleRules.canBoard(Config.Vehicle, {
		HasBody = true,
		Faction = boardingFaction,
		Alive = isAlive(player, humanoid),
		SpawnHeld = spawnService ~= nil and spawnService.isSpawnHeld() == true,
		VehicleAlive = not record.Destroyed and healthOf(record.Model) > 0,
		Distance = if canTransfer then 0 else BoardingUtil.distance(record.Model, root.Position),
		Role = seatRec.Role,
		-- 이미 승인되어 앉는 중인 사람이 있는 좌석(엔진이 Occupant 를 아직 못 채운 구간)도 점유로 본다(승인 덮어쓰기·탑승 방해 방지)
		SeatOccupied = not seatAvailable(seat) or pendingBoard[seat] ~= nil,
		AlreadySeated = humanoid.SeatPart ~= nil and not canTransfer,
		DriveLockedUntil = state.DriveLockedUntil,
		ReseatLockedUntil = state.ReseatLockedUntil,
		Now = serverNow(),
		PlayerUserId = player.UserId,
		OwnerUserId = record.Owner,
	})
	if code ~= BOARD_CODE.Ok then
		bump(counters.BoardRejected, code)
		return code
	end

	if canTransfer and previous then
		pendingExit[previous] = "Transfer"
		local weld = previous:FindFirstChild(SEAT_WELD)
		if weld then
			weld:Destroy()
		end
		humanoid.Sit = false
		releaseSeat(record, record.Seats[previous], "Transfer")
		pendingExit[previous] = nil
	end
	-- 승인: 좌석을 잠깐 풀고 앉힌다. 점유 변화 처리기가 승인 표시를 보고 탑승을 확정한다.
	pendingBoard[seat] = player
	setSeatDisabled(seat, false);
	(seat :: any):Sit(humanoid)
	if pendingBoard[seat] == player then
		-- 앉히기가 이 구간에서 끝나지 않았다(엔진이 늦게 처리하는 경우): 잠시 뒤에도 승인이 남아 있으면 거두고, 좌석이 비어 있으면 다시 막는다
		-- (남은 승인이 좌석을 계속 점유로 보이게 하지 않도록 좌석이 찼든 비었든 승인은 거둔다)
		task.delay(Config.Vehicle.Board.ReseatLockSeconds, function()
			if pendingBoard[seat] == player then
				pendingBoard[seat] = nil
				if seatAvailable(seat) then
					setSeatDisabled(seat, true)
				end
			end
		end)
	end
	return BOARD_CODE.Ok
end

-- 서버 내부에서도 같은 거리·진영·점유 검사를 사용한다.
function VehicleService.boardSeat(player: Player, vehicle: Model, seatName: string): (boolean, string)
	local record = vehicles[vehicle]
	if not record then
		return false, "Invalid"
	end
	for _, seat in record.SeatOrder do
		if seat.Name == seatName then
			local code = onSeatTriggered(record, seat, player)
			return code == BOARD_CODE.Ok, code
		end
	end
	return false, "Invalid"
end

function VehicleService.board(player: Player, vehicle: any, role: any, point: any): (boolean, string)
	if typeof(vehicle) ~= "Instance" or not vehicle:IsA("Model") then
		return false, "Invalid"
	end
	local record = vehicles[vehicle]
	local character = player.Character
	local humanoid = humanoidOf(character)
	local root = if character then rootOf(character) else nil
	if not record or not character or not humanoid or not root then
		return false, "NoBody"
	end
	local current, seats = nil, {}
	for index, seat in record.SeatOrder do
		if humanoid.SeatPart == seat.Part then
			current = index
		end
		table.insert(
			seats,
			{ Role = seat.Role, Occupied = not seatAvailable(seat.Part) or pendingBoard[seat.Part] ~= nil }
		)
	end
	if not current and not BoardingUtil.aimAllowed(vehicle, character, root, point, Config.Vehicle.Board) then
		return false, "Blocked"
	end
	local index, code = Boarding.choose(seats, role, current)
	if not index then
		return false, code
	end
	code = onSeatTriggered(record, record.SeatOrder[index], player, role == "Passenger" and current ~= nil)
	return code == BOARD_CODE.Ok, code
end

-- 항공기 점검·충돌 표본을 지금 상태로 새로 시작한다(운전자가 앉은 순간·강제 정지 뒤). 항공기가 아니면 아무것도 안 한다.
local function startAirSamples(record: VehicleRecord, now: number)
	local air = record.Air
	if air == nil then
		return
	end
	air.Check = AircraftCheck.newCheck(toVec(record.Primary.Position), now)
	air.Crash = AircraftCrash.newState(toVec(record.Primary.AssemblyLinearVelocity), now)
end

-- 함선 점검 표본을 지금 상태로 새로 시작한다(운전자가 앉은 순간·강제 정지 뒤). 함선이 아니면 아무것도 안 한다.
local function startShipSamples(record: VehicleRecord, now: number)
	local ship = record.Ship
	if ship == nil then
		return
	end
	ship.Check = ShipCheck.newCheck(toVec(record.Primary.Position), now)
end

-- 승인된 탑승 확정(운전석이면 운전자·네트워크 소유권·점검 시작)
local function enterSeat(record: VehicleRecord, seatRec: SeatRecord, player: Player, humanoid: Humanoid)
	seatRec.Occupant = player
	seatRec.Humanoid = humanoid
	local character = player.Character
	if character and record.Model:GetAttribute(Names.Attr.VehicleHideOccupants) then
		seatRec.RestoreVisibility = OccupantVisibility.hide(character, humanoid)
	end
	counters.Boards += 1
	if seatRec.Role == ROLE_DRIVER then
		record.Driver = player
		record.Model:SetAttribute(Names.Attr.VehicleDriver, player.UserId)
		-- 함선은 빈 배일 때 고정이라(D-177) 먼저 풀고 소유권을 넘긴다(앵커된 파트는 SetNetworkOwner 가 오류)
		if record.Ship ~= nil then
			record.Primary.Anchored = false
		end
		pcall(function()
			record.Primary:SetNetworkOwner(player)
		end)
		if VehicleRules.driveStats(Config.Vehicle, record.Id) ~= nil then
			record.Check = VehicleCheck.newCheck(toVec(record.Primary.Position), serverNow())
		end
		startAirSamples(record, serverNow())
		startShipSamples(record, serverNow())
	end
	verbose("%s 탑승(%s, %s)", player.Name, record.Id, seatRec.Role)
	VehicleService.Entered:Fire(player, record.Model, seatRec.Role, seatRec.Part)
end

local function onOccupantChanged(record: VehicleRecord, seatRec: SeatRecord)
	local seat = seatRec.Part
	local occupantHumanoid: Humanoid? = (seat :: any).Occupant
	if occupantHumanoid ~= nil then
		local character = occupantHumanoid.Parent
		local player = if character ~= nil then Players:GetPlayerFromCharacter(character) else nil
		if
			player ~= nil
			and pendingBoard[seat] == player
			and seatRec.Occupant == nil
			and not record.Destroyed
			and vehicles[record.Model] == record
		then
			pendingBoard[seat] = nil
			enterSeat(record, seatRec, player, occupantHumanoid)
			return
		end
		-- 승인 없는 점유(접촉 앉기 등 우회): 즉시 내려놓는다
		bump(counters.BoardRejected, REJECT_UNAUTHORIZED)
		Log.warn(LOG_TAG, "%s: 승인 없이 좌석 %s 에 앉았다(내려놓는다)", record.Id, seatRec.Name)
		if player == nil or not ejectPlayer(player, EXIT_EJECT) then
			local weld = seat:FindFirstChild(SEAT_WELD)
			if weld ~= nil then
				weld:Destroy()
			end
			occupantHumanoid.Sit = false
		end
		return
	end

	-- 점유자 없음
	setSeatDisabled(seat, true)
	if seatRec.Occupant == nil then
		return
	end
	local previous = seatRec.Humanoid
	local reason = pendingExit[seat] or (if previous ~= nil and previous.Health <= 0 then EXIT_DIED else EXIT_LEFT)
	local player = seatRec.Occupant
	local character = player.Character
	if
		pendingExit[seat] == nil
		and seatRec.RestoreVisibility
		and player.Parent == Players
		and character
		and previous
		and previous.Parent == character
		and previous.Health > 0
		and previous.SeatPart == nil
	then
		character:PivotTo(CFrame.new(pickExitPosition(record, character, seat)))
		ensurePlayerState(player).ReseatLockedUntil = serverNow() + Config.Vehicle.Board.ReseatLockSeconds
	end
	releaseSeat(record, seatRec, reason)
end

----------------------------------------------------------------------
-- 차량 만들기·등록
----------------------------------------------------------------------

type CreateOptions = { Owner: Player?, Default: boolean?, Lift: number?, Farmed: number? }

-- 항공기 상태: 항공 차량이고 조종 수치(Config.Aircraft.Stats)와 기종(FlightModel)이 있을 때만(6c)
local function airStateOf(vehicleId: string, info: VehicleRules.VehicleInfo): AirState?
	local stats = Config.Aircraft.Stats[vehicleId]
	local model = (info :: any).FlightModel
	if info.Class ~= "Air" or stats == nil or type(model) ~= "string" then
		return nil
	end
	return { Model = model, Stats = stats, Check = nil, Crash = nil }
end

-- 함선 상태: 함선 차량이고 조종 수치(Config.Ship.Stats)가 있을 때만(7a)
local function shipStateOf(vehicleId: string, info: VehicleRules.VehicleInfo, primary: BasePart): ShipState?
	local stats = Config.Ship.Stats[vehicleId]
	if info.Class ~= "Ship" or stats == nil then
		return nil
	end
	return { Stats = stats, HalfHeight = primary.Size.Y / 2, Check = nil }
end

-- VehicleBody.create 로 몸을 만들고 서비스 장부에 등록한다. 실패하면 nil(경고 로그).
local function createVehicle(vehicleId: string, cframe: CFrame, opts: CreateOptions): Model?
	local info = VehiclesData.Info[vehicleId]
	if info == nil then
		return nil
	end
	local owner = opts.Owner
	local ok, modelOrError, seats = pcall(VehicleBody.create, nil, vehicleId, cframe, {
		Owner = if owner ~= nil then owner.UserId else nil,
		Default = opts.Default,
		Lift = opts.Lift,
		Farmed = opts.Farmed,
	})
	if not ok then
		Log.warn(LOG_TAG, "%s 차량을 만들지 못했다: %s", vehicleId, tostring(modelOrError))
		return nil
	end
	local model = modelOrError :: Model
	local primary = model.PrimaryPart :: BasePart
	nextSerial += 1 -- (7b) 일련번호: 차량 생성마다 +1. 항모(Info.Deck)는 그 번호로 식별자를 만든다
	local record: VehicleRecord = {
		Id = vehicleId,
		Info = info,
		Model = model,
		Primary = primary,
		Owner = if owner ~= nil then owner.UserId else nil,
		Default = opts.Default == true,
		Seats = {},
		SeatOrder = {},
		Driver = nil,
		Check = nil,
		Air = airStateOf(vehicleId, info),
		Ship = shipStateOf(vehicleId, info, primary),
		Serial = nextSerial,
		CarrierId = if info.Deck ~= nil then CarrierDeck.carrierId(nextSerial) else nil,
		Destroyed = false,
		Janitor = Janitor.new(),
	}
	-- 빈 배는 고정한다(D-177): 운전석에 앉을 때 풀린다
	if record.Ship ~= nil then
		primary.Anchored = true
	end
	for _, entry in seats :: { VehicleBody.SeatEntry } do
		local seatRec: SeatRecord = {
			Part = entry.Part,
			Name = entry.Name,
			Role = entry.Role,
			Occupant = nil,
			Humanoid = nil,
		}
		record.Seats[entry.Part] = seatRec
		table.insert(record.SeatOrder, seatRec)
		record.Janitor:Add(entry.Part:GetPropertyChangedSignal("Occupant"):Connect(function()
			onOccupantChanged(record, seatRec)
		end))
	end
	-- 밖에서 모델을 지워도(Destroy) 장부가 남지 않게 한다
	record.Janitor:Add(model.Destroying:Connect(function()
		despawnVehicle(model, REASON_SERVER, true)
	end))
	vehicles[model] = record
	if owner ~= nil then
		local list = owned[owner.UserId]
		if list == nil then
			list = {}
			owned[owner.UserId] = list
		end
		table.insert(list, model)
	end
	return model
end

----------------------------------------------------------------------
-- 소환
----------------------------------------------------------------------

-- (7b) 조건을 만족하는 등록 차량을 일련번호(생성 순서) 순으로 모은다 — 갑판 패드·수리 틱·항모 목록이 같은 결정적 순서를 쓴다(vehicles 는 해시 표라 순회 순서가 불안정하다)
local function recordsBySerial(include: (VehicleRecord) -> boolean): { VehicleRecord }
	local list: { VehicleRecord } = {}
	for _, record in vehicles do
		if include(record) then
			table.insert(list, record)
		end
	end
	table.sort(list, function(a: VehicleRecord, b: VehicleRecord): boolean
		return a.Serial < b.Serial
	end)
	return list
end

-- (7b) 살아 있는(파괴되지 않은) 항모. 일련번호 순
local function aliveCarriers(): { VehicleRecord }
	return recordsBySerial(function(record: VehicleRecord): boolean
		return record.CarrierId ~= nil and not record.Destroyed
	end)
end

-- (7b) 항모의 지금 자세(CarrierDeck.Carrier): 몸체 중심·방위(LookVector 수평 성분)·수평 속력(AssemblyLinearVelocity 의 x·z)
local function carrierStateOf(record: VehicleRecord): CarrierDeck.Carrier
	local primary = record.Primary
	local look = primary.CFrame.LookVector
	local velocity = primary.AssemblyLinearVelocity
	return {
		Id = record.CarrierId :: string,
		Position = toVec(primary.Position),
		Yaw = CarrierDeck.yawOf(look.X, look.Z),
		Speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z),
	}
end

-- 3b 계획의 모든 기지 SummonPads 를 규칙이 읽는 모양으로 편다. (7b) 그 뒤에 살아 있는 군 항모의 갑판 항공 패드를 일련번호 순으로 더한다(항모 "현재" 자세에서 계산, D-190)
local function collectPads(): { VehicleRules.Pad }
	local pads: { VehicleRules.Pad } = {}
	local plan = if mapService ~= nil then mapService.getPlan() else nil
	if plan ~= nil then
		for _, base in plan.Bases do
			for _, pad in base.SummonPads do
				table.insert(pads, { Id = pad.Id, Kind = pad.Kind, x = pad.Center.x, z = pad.Center.z, Yaw = pad.Yaw })
			end
			-- 해군기지 앞바다의 함선 소환 지점(D-172·D-179)
			for _, spawn in base.ShipSpawns or {} do
				table.insert(
					pads,
					{ Id = spawn.Id, Kind = PAD_KIND_SHIP, x = spawn.Center.x, z = spawn.Center.z, Yaw = spawn.Yaw }
				)
			end
		end
	end
	for _, record in aliveCarriers() do
		if record.Info.Faction == FACTION_MILITARY and record.Info.Deck ~= nil then
			for _, deckPad in CarrierDeck.worldPads(Config.Carrier, record.Info.Deck, carrierStateOf(record)) do
				table.insert(pads, deckPad :: any)
			end
		end
	end
	return pads
end

-- 지금 있는 모든 차량(파괴 뒤 잔해 포함 — 패드 위에 실제로 놓여 있다)의 수평 위치. 함선은 선체가 길어 중심이 멀어도 다른 지점에 걸치므로 선체 상자(Hull)를 함께 넘긴다.
local function collectVehiclePoints(): { VehicleRules.Point }
	local points: { VehicleRules.Point } = {}
	for _, record in vehicles do
		local cframe = record.Primary.CFrame
		local position = cframe.Position
		local hull: VehicleRules.Hull? = nil
		if record.Info.Class == "Ship" then
			local size = record.Primary.Size
			local right = cframe.RightVector
			hull = { HalfX = size.X / 2, HalfZ = size.Z / 2, AxisX = right.X, AxisZ = right.Z }
		end
		-- (7b) 항모 선체 점에는 항모 식별자를 단다: 자기 갑판 패드를 점유로 세지 않게 하려는 것(VehicleRules.pickPad)
		table.insert(points, { x = position.X, z = position.Z, Hull = hull, Id = record.CarrierId })
	end
	return points
end

local function ownedEntries(userId: number): { VehicleRules.Owned }
	local entries: { VehicleRules.Owned } = {}
	for _, model in owned[userId] or {} do
		local record = vehicles[model]
		if record ~= nil then
			table.insert(entries, { Key = model, VehicleId = record.Id })
		end
	end
	return entries
end

local function playerPoint(character: Model?): VehicleRules.Point?
	local root = if character ~= nil then rootOf(character) else nil
	if root == nil then
		return nil
	end
	-- (7b) y = 플레이어 루트 높이: 갑판 패드의 높이 검사(바다에서 헤엄치는 사람·낮은 배 위의 사람은 갑판 패드를 못 쓴다)
	return { x = root.Position.X, z = root.Position.Z, y = root.Position.Y }
end

local function rejectSummon(code: string): (boolean, string)
	bump(counters.SummonRejected, code)
	return false, code
end

-- 배치가 가능한지 검사한 뒤 같은 동기 구간에서 차감한다. 모델 생성이 실패하면 청구하지 않는다.
local function checkSummonFee(player: Player, vehicleId: string, feeOverride: number?): (string, number)
	local price = Config.Shop.Prices[vehicleId]
	local data = serviceTable.DataService
	if price == nil or data == nil then
		return CODE.NotReady, 0
	end
	-- D-403: 정제소 소환은 군인 소환비(해금가의 5%) 대신 RefineryService 가 계산한 소환비(feeOverride)를 낸다
	local cost = if feeOverride ~= nil
		then feeOverride
		else VehicleRules.summonCost(price, Config.Vehicle.Summon.CostFraction)
	local ok, balance = data.query(player, function(profile: any): number
		return profile.Points
	end)
	if not ok then
		return CODE.NotReady, 0
	end
	return if balance >= cost then CODE.Ok else CODE.NotEnoughPoints, cost
end

local function paySummonFee(player: Player, model: Model, cost: number): string
	if cost == 0 then
		return CODE.Ok
	end
	local ok, paid = serviceTable.DataService.mutate(player, function(profile: any): boolean
		return ProfileSchema.spendPoints(profile, cost)
	end, { Reason = "VehicleSummon", Priority = true })
	if not ok or not paid then
		despawnVehicle(model, REASON_SERVER)
		return if ok then CODE.NotEnoughPoints else CODE.NotReady
	end
	return CODE.Ok
end

-- (10a) 민간인의 소환(D-251·D-252). 한 동기 구간(yield 없음), 순서가 계약이다(입력 모으기 → 규칙 → 자리 점검 → 모델 → 이전 차량 디스폰 → 쿨다운 → 시그널).
-- 소환 가능 = 포인트 해금(ShopService) 또는 파밍 권리(FarmService 장부). 해금이 있으면 항상 해금을 쓴다(파밍 권리를 아낀다) — 파밍 권리로 소환했을 때만 차량에 장부 세대를 단다.
local function summonCivilian(
	player: Player,
	itemId: any,
	nearby: boolean?,
	refinery: { Fee: number }?
): (boolean, string)
	local state = players[player]
	if state == nil or player.Parent ~= Players then
		return rejectSummon(CODE.Invalid)
	end
	local character = player.Character
	local humanoid = humanoidOf(character)
	local now = serverNow()
	local carId: string? = if type(itemId) == "string" then itemId else nil

	-- ① 서버 사실 모으기(클라이언트 값은 itemId 뿐)
	local replaced: { any } = {}
	if carId ~= nil then
		replaced = VehicleRules.planResummon(VehiclesData, ownedEntries(player.UserId), carId)
	end
	local plan = if mapService ~= nil then mapService.getPlan() else nil
	local farmService: any = serviceTable.FarmService
	local disguised = character ~= nil and character:GetAttribute(Names.Attr.KaijuDisguised) == true
	local pointUnlocked = disguised
		or (carId ~= nil and shopService ~= nil and shopService.isUnlocked(player, carId) == true)
	local hasRight = carId ~= nil and farmService ~= nil and farmService.hasVehicleRight(player, carId) == true
	local code, source = FarmSummon.check(Config.Vehicle, VehiclesData, {
		VehicleId = itemId,
		Faction = if disguised then FACTION_CIVILIAN else factionService.getFaction(player),
		Alive = isAlive(player, humanoid),
		Ready = plan ~= nil and not (spawnService ~= nil and spawnService.isSpawnHeld() == true),
		Unlocked = pointUnlocked,
		HasFarmRight = hasRight,
		RefineryRight = refinery ~= nil, -- D-403: RefineryService 가 해금·거리·북마크를 이미 검증했다
		Now = now,
		LastSummonAt = state.LastSummonAt,
		LiveCount = liveCount(),
		ReplacedCount = #replaced,
	})
	if code ~= CODE.Ok or carId == nil then
		return rejectSummon(if code == CODE.Ok then CODE.Failed else code)
	end
	if categoryFull(carId, replaced) then
		return rejectSummon(CODE.CategoryLimit)
	end
	local root = if character ~= nil then rootOf(character) else nil
	if character == nil or root == nil then
		return rejectSummon(CODE.NotAlive) -- 살아 있는 몸(루트)이 없다
	end

	local feeCode, cost = CODE.Ok, 0
	if not disguised then
		feeCode, cost = checkSummonFee(player, carId, if refinery ~= nil then refinery.Fee else nil)
	end
	if feeCode ~= CODE.Ok then
		return rejectSummon(feeCode)
	end

	-- ② 자리 점검(플레이어 앞 지면의 첫 빈 후보). 시선은 서버가 아는 루트의 수평 시선이다
	local bottom: CFrame
	if nearby or refinery ~= nil then
		-- D-403: 정제소 소환은 내 위치에 나온다(기존 제자리 소환 규칙 FieldPlacement 그대로). 고정익 항공기는 이착륙 거리 규칙(활주 방향·MinTakeoffDistance), 헬기는 회전익 규칙을 적용한다
		local info = VehiclesData.Info[carId]
		local runwayDirection = if refinery ~= nil
				and plan ~= nil
				and info ~= nil
				and info.FlightModel == "FixedWing"
			then FieldPlacement.runwayDirection(plan, root, mapService.getGroundYAt(root.Position.X, root.Position.Z))
			else nil
		local airStats = if refinery ~= nil
				and info ~= nil
				and info.FlightModel == "FixedWing"
			then Config.Aircraft.Stats[carId]
			else nil
		local field, fieldCode = FieldPlacement.find({
			Character = character,
			Root = root,
			Size = Assets.get(carId).Size,
			Replaced = replaced,
			Plan = plan,
			RunwayDirection = runwayDirection,
			TakeoffDistance = if airStats ~= nil then airStats.MinTakeoffDistance else nil,
			Helicopter = refinery ~= nil and info ~= nil and info.FlightModel == "Rotary",
		})
		if field == nil then
			return rejectSummon(fieldCode)
		end
		bottom = field
	else
		local placement = FarmPlacement.find({
			Farm = Config.Farm.Summon,
			Origin = root.Position,
			Look = root.CFrame.LookVector,
			BodySize = Assets.get(carId).Size,
			Character = character,
			Replaced = replaced,
		})
		if placement == nil then
			return rejectSummon(FarmSummon.Code.NoSpace)
		end
		bottom = CFrame.new(placement.X, placement.GroundY, placement.Z) * CFrame.Angles(0, math.rad(placement.Yaw), 0)
	end

	-- ③ 모델 만들기(지면 접점 + 여유, 방향 = 소환자 시선). 파밍 권리로 소환한 차량만 장부 세대를 단다
	local farmed: number? = nil
	if source == FarmSummon.SourceKind.Farmed and farmService ~= nil then
		farmed = farmService.getEpoch(player)
	end
	local model =
		createVehicle(carId, bottom, { Owner = player, Lift = Config.Vehicle.Summon.SpawnClearance, Farmed = farmed })
	if model == nil then
		return rejectSummon(CODE.Failed)
	end
	if refinery ~= nil then
		model:SetAttribute(Names.Attr.RefineryVehicle, true) -- 개조 대상 판정(ModService)이 "민간인이 소환한 차량"으로 읽는다
	end
	if disguised then
		model:SetAttribute(Names.Attr.KaijuMimicVehicle, true)
	end

	feeCode = paySummonFee(player, model, cost)
	if feeCode ~= CODE.Ok then
		return rejectSummon(feeCode)
	end

	-- ④ 이전 소환 차량 디스폰(새 차량은 목록에 없다) ⑤ 쿨다운 시작·시그널 ⑥ 성공
	for _, key in replaced do
		despawnVehicle(key, REASON_RESUMMON)
	end
	local startedAt = now -- 쿨다운은 입력을 모은 시각부터 센다
	state.LastSummonAt = startedAt
	counters.Summons += 1
	verbose("%s 민간 소환 %s (%s)", player.Name, carId, tostring(source))
	VehicleService.Summoned:Fire(player, model, carId)
	return true, CODE.Ok
end

-- D-403: 정제소에서 해금된 군 차량의 소환. RefineryService 가 해금·거리·북마크·소환비를 계산해 부른다(여기서는 소환 규칙·자리·포인트 차감만).
-- 지정 민간인만 쓸 수 있다(위장 괴수는 불가). 쿨다운·차량 상한·최근 1대 규칙은 다른 소환과 같다.
function VehicleService.summonRefinery(player: Player, vehicleId: any, fee: any): (boolean, string)
	if
		factionService.getFaction(player) ~= FACTION_CIVILIAN
		or (player.Character ~= nil and player.Character:GetAttribute(Names.Attr.KaijuDisguised) == true)
		or type(fee) ~= "number"
		or fee ~= fee
		or fee < 0
		or fee == math.huge
	then
		return rejectSummon(CODE.WrongFaction)
	end
	return summonCivilian(player, vehicleId, true, { Fee = fee })
end

-- Vehicle.Summon 핸들러가 부른다. 한 동기 구간(yield 없음), 순서가 계약이다(입력 모으기 → 규칙 → 모델 → 이전 차량 디스폰 → 쿨다운 → 시그널).
function VehicleService.summon(player: Player, itemId: any, nearby: boolean?): (boolean, string)
	local tools = serviceTable.DevTools
	if tools ~= nil and tools.hasFreeSummon(player) then
		local ok, code = tools.summon(player, itemId)
		if not ok then
			return rejectSummon(code)
		end
		return true, code
	end
	-- (10a) 민간인은 기지 패드가 없다: 플레이어 앞 지면에 소환하는 별도 경로. 그 밖의 진영은 아래 6a 경로 그대로
	local designatedCivilian = factionService.getFaction(player) == FACTION_CIVILIAN
	local disguised = player.Character and player.Character:GetAttribute(Names.Attr.KaijuDisguised)
	if designatedCivilian or disguised then
		return summonCivilian(player, itemId, nearby)
	end
	local state = players[player]
	if state == nil or player.Parent ~= Players then
		return rejectSummon(CODE.Invalid)
	end
	local character = player.Character
	local humanoid = humanoidOf(character)
	local now = serverNow()
	local vehicleId: string? = if type(itemId) == "string" then itemId else nil

	-- ① 서버 사실 모으기(클라이언트 값은 itemId 뿐)
	local replaced: { any } = {}
	if vehicleId ~= nil then
		replaced = VehicleRules.planResummon(VehiclesData, ownedEntries(player.UserId), vehicleId)
	end
	local plan = if mapService ~= nil then mapService.getPlan() else nil
	local unlocked = vehicleId ~= nil and shopService ~= nil and shopService.isUnlocked(player, vehicleId) == true
	local info = if vehicleId ~= nil then VehiclesData.Info[vehicleId] else nil
	local root = if character ~= nil then rootOf(character) else nil
	local runwayDirection = if nearby
			and plan ~= nil
			and root ~= nil
			and info ~= nil
			and info.FlightModel == "FixedWing"
		then FieldPlacement.runwayDirection(plan, root, mapService.getGroundYAt(root.Position.X, root.Position.Z))
		else nil
	local code, pad = VehicleRules.checkSummon(Config.Vehicle, VehiclesData, {
		VehicleId = itemId,
		Faction = factionService.getFaction(player),
		Alive = isAlive(player, humanoid),
		Ready = plan ~= nil and not (spawnService ~= nil and spawnService.isSpawnHeld() == true),
		Unlocked = unlocked,
		Now = now,
		LastSummonAt = state.LastSummonAt,
		PlayerPos = playerPoint(character),
		Pads = collectPads(),
		Vehicles = collectVehiclePoints(),
		LiveCount = liveCount(),
		ReplacedCount = #replaced,
		AllowField = nearby,
		PreferField = runwayDirection ~= nil,
	})

	-- ② 거절
	if code ~= CODE.Ok or vehicleId == nil or info == nil then
		return rejectSummon(if code == CODE.Ok then CODE.Failed else code)
	end
	if categoryFull(vehicleId, replaced) then
		return rejectSummon(CODE.CategoryLimit)
	end

	local feeCode, cost = checkSummonFee(player, vehicleId)
	if feeCode ~= CODE.Ok then
		return rejectSummon(feeCode)
	end

	-- ③ 모델 만들기(패드 중심·패드 방향, 윗면 + 여유 + 바닥 오프셋)
	local summon = Config.Vehicle.Summon
	local lift = summon.SpawnClearance
	local bottom: CFrame
	local shipStats = if info.Class == "Ship" then Config.Ship.Stats[vehicleId] else nil
	if pad == nil then
		if not nearby or character == nil or root == nil then
			return rejectSummon(CODE.NoPad)
		end
		local airStats = if info.FlightModel == "FixedWing" then Config.Aircraft.Stats[vehicleId] else nil
		local field, fieldCode = FieldPlacement.find({
			Character = character,
			Root = root,
			Size = Assets.get(vehicleId).Size,
			Replaced = replaced,
			Plan = plan,
			RunwayDirection = runwayDirection,
			TakeoffDistance = if airStats ~= nil then airStats.MinTakeoffDistance else nil,
			Helicopter = info.FlightModel == "Rotary",
			Draft = if shipStats ~= nil then shipStats.Draft else nil,
		})
		if field == nil then
			return rejectSummon(fieldCode)
		end
		bottom = field
		if shipStats ~= nil then
			lift = 0
		end
	elseif pad.Deck == true then
		-- 항모 갑판 패드(7b, D-190): 바닥 = 패드의 월드 높이(갑판 윗면 + 패드 두께), 방향 = 항모 방위 + 패드 Yaw(둘 다 패드 계산이 담았다). 지면 식은 쓰지 않는다
		bottom = CFrame.new(pad.x, pad.Y :: number, pad.z) * CFrame.Angles(0, math.rad(pad.Yaw), 0)
	else
		-- 패드 윗면 = 패드 자리의 지면 높이(기지 평탄지 높이 8~176, MapBuildPlan 이 패드를 놓는 높이와 같은 식) + 패드 두께. 평지 GroundY 가 아니다(D-377)
		bottom = CFrame.new(pad.x, mapService.getGroundYAt(pad.x, pad.z) + summon.PadTopThickness, pad.z)
			* CFrame.Angles(0, math.rad(pad.Yaw), 0)
	end
	if shipStats ~= nil and pad ~= nil then
		-- 함선(D-172·D-177): 바닥 = 수면 - 흘수, 띄우지 않는다(Lift 0) → 선체 중심 높이 = ShipDrive.hullCenterY
		bottom = CFrame.new(pad.x, mapService.getWaterY() - shipStats.Draft, pad.z)
			* CFrame.Angles(0, math.rad(pad.Yaw), 0)
		lift = 0
	end
	local model = createVehicle(vehicleId, bottom, { Owner = player, Lift = lift })
	if model == nil then
		return rejectSummon(CODE.Failed)
	end

	feeCode = paySummonFee(player, model, cost)
	if feeCode ~= CODE.Ok then
		return rejectSummon(feeCode)
	end

	-- ④ 이전 소환 차량 디스폰(새 차량은 목록에 없다)
	for _, key in replaced do
		despawnVehicle(key, REASON_RESUMMON)
	end

	-- ⑤ 쿨다운 시작 ⑥ 시그널 ⑦ 성공
	state.LastSummonAt = now
	counters.Summons += 1
	if pad ~= nil and pad.Deck == true then
		counters.DeckSummons += 1
		if Config.Debug.Carrier.VerboseLog then
			Log.debug(
				LOG_TAG,
				"%s 갑판 소환 %s (패드 %s, 높이 %.1f)",
				player.Name,
				vehicleId,
				pad.Id,
				pad.Y or 0
			)
		end
	end
	verbose("%s 소환 %s (%s)", player.Name, vehicleId, if pad then pad.Id else "현장")
	VehicleService.Summoned:Fire(player, model, vehicleId)
	return true, CODE.Ok
end

-- Ship.GetNavMask: 맵 계획의 항행 격자를 NavPack 으로 압축한 값. 첫 요청 때 한 번 만들어 캐시하고 계획 참조가 바뀌면 다시 만든다. 계획(또는 항행 격자)이 없으면 nil.
local function getNavMask(): NavPack.Packed?
	local plan = if mapService ~= nil then mapService.getPlan() else nil
	if plan == nil or plan.Terrain == nil or plan.Terrain.Water == nil then
		return nil
	end
	if navMaskPacked == nil or navMaskPlan ~= plan then
		navMaskPacked =
			NavPack.encode(plan.Terrain.Water, { MapKinds.WaterClass.Sea, MapKinds.WaterClass.RiverNavigable })
		navMaskPlan = plan
		if Config.Debug.Ship.VerboseLog then
			Log.debug(
				LOG_TAG,
				"항행 마스크 압축: %d x %d 셀, %d 글자",
				navMaskPacked.Cols,
				navMaskPacked.Rows,
				#navMaskPacked.Data
			)
		end
	end
	return navMaskPacked
end

-- Vehicle.GetState: 소환 창용 스냅샷. 접속·진영 Military·살아 있음이 아니면 nil.
local function getSnapshot(player: Player): any?
	local state = players[player]
	local character = player.Character
	local humanoid = humanoidOf(character)
	if
		state == nil
		or player.Parent ~= Players
		or factionService.getFaction(player) ~= FACTION_MILITARY
		or not isAlive(player, humanoid)
	then
		return nil
	end
	local pads = collectPads()
	local points = collectVehiclePoints()
	local position = playerPoint(character)
	local padStates: { [string]: string } = {}
	local basePadStates: { [string]: string } = {} -- (7b) 갑판 패드를 뺀 상태: 클라이언트가 Oversized 줄(갑판만 가까움)을 가려내는 데 쓴다
	for _, kind in VehiclesData.PadKinds do
		local status = VehicleRules.pickPad(Config.Vehicle, kind, pads, position, points)
		padStates[kind] = status
		local baseStatus = VehicleRules.pickPad(Config.Vehicle, kind, pads, position, points, { ExcludeDeck = true })
		basePadStates[kind] = baseStatus
	end
	local now = serverNow()
	local cooldownEndsAt = 0
	if state.LastSummonAt ~= nil and VehicleRules.cooldownLeft(Config.Vehicle, now, state.LastSummonAt) > 0 then
		cooldownEndsAt = state.LastSummonAt + Config.Vehicle.Summon.Cooldown
	end
	local currentId: string? = nil
	local list = owned[player.UserId]
	if list ~= nil and #list > 0 then
		local record = vehicles[list[#list]]
		currentId = if record ~= nil then record.Id else nil
	end
	snapshotSeq += 1
	return {
		Seq = snapshotSeq,
		Pads = padStates,
		BasePads = basePadStates,
		Field = true,
		Deck = VehicleRules.deckStatus(Config.Vehicle, pads, position),
		CooldownEndsAt = cooldownEndsAt,
		CurrentVehicleId = currentId,
	}
end

-- (10a) 민간인 차고 창용 소환 정보: 쿨다운 끝 시각(getSnapshot 과 같은 식, 끝났으면 0)과 가장 최근에 소환한 살아 있는 차량 ID. 접속 중이 아니면 nil.
-- FarmService 의 Farm.GetState 가 쓴다. 진영·생존 판정은 하지 않는다(그건 호출자의 일).
function VehicleService.getSummonInfo(player: Player): { CooldownEndsAt: number, CurrentVehicleId: string? }?
	local state = players[player]
	if state == nil or player.Parent ~= Players then
		return nil
	end
	local cooldownEndsAt = 0
	if state.LastSummonAt ~= nil and VehicleRules.cooldownLeft(Config.Vehicle, serverNow(), state.LastSummonAt) > 0 then
		cooldownEndsAt = state.LastSummonAt + Config.Vehicle.Summon.Cooldown
	end
	local currentId: string? = nil
	local list = owned[player.UserId]
	if list ~= nil and #list > 0 then
		local record = vehicles[list[#list]]
		currentId = if record ~= nil then record.Id else nil
	end
	return { CooldownEndsAt = cooldownEndsAt, CurrentVehicleId = currentId }
end

----------------------------------------------------------------------
-- 내구도·파괴
----------------------------------------------------------------------

-- 파괴 처리(이번에 내구도 0). 순서가 계약이다: 시그널 → 탑승자 처리 → 폭발 이펙트 → 잔해 제거 예약.
local function destroyVehicle(record: VehicleRecord, info: DamageInfo)
	record.Destroyed = true
	counters.Destroyed += 1
	local model = record.Model
	local list = if record.Owner ~= nil then owned[record.Owner] else nil
	if record.Owner ~= nil and list ~= nil then
		-- 잔해는 "소유한 살아 있는 차량"이 아니다(소환 교체·getOwnedVehicles 에서 빠진다)
		local index = table.find(list, model)
		if index ~= nil then
			table.remove(list, index)
		end
		if #list == 0 then
			owned[record.Owner] = nil
		end
	end
	verbose("%s 파괴", record.Id)
	VehicleService.Destroyed:Fire(model, info.Attacker, record.Owner)

	for _, seatRec in record.SeatOrder do
		setSeatDisabled(seatRec.Part, true)
	end

	-- 탑승자(운전자 먼저)
	local occupants: { { UserId: number, Role: string } } = {}
	local byUserId: { [number]: Player } = {}
	for _, seatRec in record.SeatOrder do
		local occupant = seatRec.Occupant
		if occupant ~= nil then
			table.insert(occupants, { UserId = occupant.UserId, Role = seatRec.Role })
			byUserId[occupant.UserId] = occupant
		end
	end
	for _, fate in VehicleDamage.destroyPlan(Config.Vehicle, occupants) do
		local occupant = byUserId[fate.UserId]
		if occupant ~= nil then
			local killed = false
			if fate.Action == "Kill" and combatService ~= nil then
				local kind = if info.Attacker ~= nil or info.AttackerFaction ~= nil
					then Names.DamageKind.Explosion
					else Names.DamageKind.Environment
				local result = combatService.applyDamage({
					Attacker = info.Attacker,
					AttackerFaction = info.AttackerFaction,
					Victim = occupant,
					Amount = Config.Vehicle.Destroy.OccupantDamage,
					Kind = kind,
					Source = "VehicleDestroyed",
				})
				killed = result.Applied == true
			end
			if not killed then
				ejectPlayer(occupant, EXIT_DESTROYED)
			end
		end
	end

	-- 폭발 이펙트(보기만: 압력 0·조인트 파괴 0). Parent 는 마지막.
	local destroy = Config.Vehicle.Destroy
	if destroy.ExplosionEnabled then
		local explosion = Instance.new("Explosion")
		explosion.BlastRadius = destroy.ExplosionRadius
		explosion.BlastPressure = 0
		explosion.DestroyJointRadiusPercent = 0
		explosion.ExplosionType = Enum.ExplosionType.NoCraters
		explosion.Position = record.Primary.Position
		explosion.Parent = workspace
	end

	-- 잔해 제거 예약(그 사이 다른 이유로 사라졌으면 아무 일도 없다)
	local wreckTimer: thread? = nil
	wreckTimer = task.delay(destroy.WreckSeconds, function()
		wreckTimer = nil
		if vehicles[model] == record then
			despawnVehicle(model, REASON_WRECK)
		end
	end)
	record.Janitor:Add(function()
		if wreckTimer then
			task.cancel(wreckTimer)
			wreckTimer = nil
		end
	end)
end

----------------------------------------------------------------------
-- 속도 점검(Heartbeat 한 곳)
----------------------------------------------------------------------

local function isFiniteVector(vector: Vector3): boolean
	for _, value in { vector.X, vector.Y, vector.Z } do
		if value ~= value or value == math.huge or value == -math.huge then
			return false
		end
	end
	return true
end

-- 지상(6a, Config.Vehicle.Check)·항공(6c, Config.Aircraft.Check)·함선(7a, Config.Ship.Check)이 같이 쓴다. cfg = { StopOnViolation, ForcedLockSeconds }, verdict = 세 점검의 Verdict(필드 이름이 같다)
local function forceStop(
	record: VehicleRecord,
	driver: Player,
	verdict: VehicleCheck.Verdict | AircraftCheck.Verdict | ShipCheck.Verdict,
	now: number,
	cfg: { StopOnViolation: boolean, ForcedLockSeconds: number }
)
	local reason = verdict.Reason or REASON_SERVER
	bump(counters.Forced, reason)
	Log.warn(
		LOG_TAG,
		"%s 차량 강제 정지(%s): %s, 속도 %.1f studs/초, 연속 위반 %d",
		driver.Name,
		reason,
		record.Id,
		verdict.Speed,
		verdict.Violations
	)
	local returnTo = verdict.ReturnTo
	if cfg.StopOnViolation and returnTo ~= nil then
		local target = Vector3.new(returnTo.x, returnTo.y, returnTo.z)
		if reason == VehicleCheck.Reason.Invalid then
			-- 위치가 유한하지 않은 차량의 회전은 믿을 수 없다: 회전 없이 되돌린다
			record.Model:PivotTo(CFrame.new(target))
		else
			record.Model:PivotTo(record.Model:GetPivot() + (target - record.Primary.Position))
		end
		zeroVelocity(record.Model)
		if not isFiniteVector(record.Primary.Position) then
			-- 되돌려도 차체 위치가 유한하지 않다(복구 불가): 탑승자를 마지막 정상 위치 위에 내려놓고 차량을 제거한다
			ensurePlayerState(driver).DriveLockedUntil = now + cfg.ForcedLockSeconds
			local safe = target + Vector3.new(0, Config.Vehicle.Exit.TopLift, 0)
			for _, seatRec in record.SeatOrder do
				local occupant = seatRec.Occupant
				if occupant ~= nil and not ejectPlayer(occupant, EXIT_CHECK, safe) then
					releaseSeat(record, seatRec, EXIT_CHECK)
				end
			end
			despawnVehicle(record.Model, REASON_SERVER)
			return
		end
	end
	ensurePlayerState(driver).DriveLockedUntil = now + cfg.ForcedLockSeconds
	if not ejectPlayer(driver, EXIT_CHECK) then
		releaseSeat(record, record.SeatOrder[1], EXIT_CHECK)
	end
end

-- 다리 상판 색인을 계획에 맞춘다(계획 참조가 바뀌면 다시 만든다). 계획이 없으면 비운다.
local function refreshDeckIndex()
	local plan = if mapService ~= nil then mapService.getPlan() else nil
	if plan == nil then
		deckPlan = nil
		deckIndex = nil
	elseif deckPlan ~= plan or deckIndex == nil then
		deckIndex = BridgeDeck.build(plan.Roads, plan.GroundY, Config.Vehicle.Check.DeckMargin)
		deckPlan = plan
	end
end

-- (x, z) 의 차량 받침 월드 높이 = 높이 격자 지면(언덕·산·고지 기지)과 다리 상판 중 높은 쪽(D-377 2단계). 격자는 물 칸을 0 으로 담아 다리 위를 모르므로 상판을 따로 본다.
-- 지상 차량 높이 점검(VehicleCheck 의 GroundAt)이 쓴다. 평지 GroundY 로 재면 산·언덕·다리 위의 정상 주행이 '공중에 뜸' 위반으로 강제 하차된다.
local function supportHeightAt(x: number, z: number): number?
	if mapService == nil then
		return nil
	end
	local ground: number = mapService.getGroundYAt(x, z)
	local index = deckIndex
	if index ~= nil then
		local deck = BridgeDeck.heightAt(index, x, z)
		if deck ~= nil and deck > ground then
			return deck
		end
	end
	return ground
end

local function runChecks(now: number)
	local cfg = Config.Vehicle
	local groundY: number? = if mapService ~= nil then mapService.getGroundY() else nil
	refreshDeckIndex()
	local targets: { VehicleRecord } = {}
	for _, record in vehicles do
		if record.Driver ~= nil and record.Check ~= nil and not record.Destroyed then
			table.insert(targets, record)
		end
	end
	for _, record in targets do
		local driver = record.Driver
		local check = record.Check
		local drive = VehicleRules.driveStats(cfg, record.Id)
		if driver ~= nil and check ~= nil and drive ~= nil then
			counters.Checks += 1
			local speedScale = record.Model:GetAttribute(Names.Attr.VehicleSpeedScale)
			local nextCheck, verdict = VehicleCheck.checkStep(cfg.Check, check, {
				Position = toVec(record.Primary.Position),
				Now = now,
				MaxSpeed = VehicleDrive.topSpeed(drive, speedScale),
				BaseY = groundY,
				GroundAt = supportHeightAt,
			})
			if verdict.Stop then
				forceStop(record, driver, verdict, now, cfg.Check)
			else
				record.Check = nextCheck
			end
		end
	end
end

-- 항공 점검 틱(6c): 운전자 있는 살아 있는 항공기마다 ① 3차원 점검(위반이면 강제 정지) ② 아니면 충돌 추정(피해는 CombatService 로만)
local function runAirChecks(now: number)
	local aircraftCfg = Config.Aircraft
	local groundY: number? = if mapService ~= nil then mapService.getGroundY() else nil
	local half = Config.Map.Size / 2
	local targets: { VehicleRecord } = {}
	for _, record in vehicles do
		if record.Air ~= nil and record.Driver ~= nil and record.Air.Check ~= nil and not record.Destroyed then
			table.insert(targets, record)
		end
	end
	for _, record in targets do
		local driver = record.Driver
		local air = record.Air
		local check = if air ~= nil then air.Check else nil
		if driver ~= nil and air ~= nil and check ~= nil then
			counters.AirChecks += 1
			local scale = record.Model:GetAttribute(Names.Attr.VehicleSpeedScale)
			local nextCheck, verdict = AircraftCheck.checkStep(aircraftCfg, check, {
				Position = toVec(record.Primary.Position),
				Now = now,
				MaxSpeed = AircraftDrive.maxSpeed3D(air.Model, air.Stats, scale),
				BaseY = groundY,
				Half = half,
			})
			if verdict.Stop == true then
				forceStop(record, driver, verdict, now, aircraftCfg.Check)
				-- 서버가 기체를 직접 되돌리고 속도를 0 으로 만들었으니 표본을 새로 시작한다(거짓 충돌 방지).
				-- 운전자가 내렸다면 releaseSeat 가 이미 비웠으므로 다음에 앉을 때 새로 시작한다.
				if vehicles[record.Model] == record and record.Driver ~= nil then
					startAirSamples(record, now)
				end
			else
				air.Check = nextCheck
				local crash = air.Crash or AircraftCrash.newState(toVec(record.Primary.AssemblyLinearVelocity), now)
				local nextCrash, result = AircraftCrash.step(aircraftCfg.Crash, crash, {
					Velocity = toVec(record.Primary.AssemblyLinearVelocity),
					Now = now,
					Dynamics = AircraftDrive.dynamics(air.Model, air.Stats, scale),
				})
				air.Crash = nextCrash
				if result.Impact and not Config.Debug.Aircraft.DisableCrashDamage then
					counters.Crashes += 1
					counters.CrashDamage += result.Damage
					if Config.Debug.Aircraft.VerboseLog then
						Log.debug(
							LOG_TAG,
							"%s 충돌 추정: 수평 손실 %.1f, 수직 손실 %.1f, 피해 %.1f",
							record.Id,
							result.LossH,
							result.LossV,
							result.Damage
						)
					end
					if combatService ~= nil then
						combatService.applyDamage({
							Victim = record.Model,
							Amount = result.Damage,
							Kind = Names.DamageKind.Environment,
							Source = aircraftCfg.Crash.Source,
							HitPos = record.Primary.Position,
						})
					end
				end
			end
		end
	end
end

-- 함선 점검 틱(7a, D-180): 운전자 있는 살아 있는 함선마다 수평 속도·수면 높이·항행 가능 점검(위반이면 강제 정지). 충돌 추정은 없다(D-181).
local function runShipChecks(now: number)
	local shipCfg = Config.Ship
	local planned = mapService ~= nil and mapService.getPlan() ~= nil
	local checkNav = planned and not Config.Debug.Ship.DisableNavCheck
	local waterY: number? = if mapService ~= nil then mapService.getWaterY() else nil
	local targets: { VehicleRecord } = {}
	for _, record in vehicles do
		if record.Ship ~= nil and record.Driver ~= nil and record.Ship.Check ~= nil and not record.Destroyed then
			table.insert(targets, record)
		end
	end
	for _, record in targets do
		local driver = record.Driver
		local ship = record.Ship
		local check = if ship ~= nil then ship.Check else nil
		if driver ~= nil and ship ~= nil and check ~= nil then
			counters.ShipChecks += 1
			local position = record.Primary.Position
			local scale = record.Model:GetAttribute(Names.Attr.VehicleSpeedScale)
			local navigable: boolean? = nil
			if checkNav then
				navigable = mapService.isNavigable(position.X, position.Z) == true
			end
			local nextCheck, verdict = ShipCheck.checkStep(shipCfg, check, {
				Position = toVec(position),
				Now = now,
				MaxSpeed = ShipDrive.maxSpeed(ship.Stats, scale),
				SurfaceY = if waterY ~= nil then ShipDrive.hullCenterY(waterY, ship.Stats, ship.HalfHeight) else nil,
				Navigable = navigable,
			})
			if verdict.Stop == true then
				forceStop(record, driver, verdict, now, shipCfg.Check)
				-- 서버가 배를 되돌리고 속도를 0 으로 만들었으니 표본을 새로 시작한다. 운전자가 내렸다면 releaseSeat 가 비웠으므로 다음에 앉을 때 새로 시작한다.
				if vehicles[record.Model] == record and record.Driver ~= nil then
					startShipSamples(record, now)
				end
			else
				ship.Check = nextCheck
			end
		end
	end
end

-- 항모 수리 틱(7b, D-196~D-199): 살아 있는 항모(Carrier)와 Class == "Ship" 인 모든 함선(Ship)을 일련번호 순으로 모아 CarrierRepair.plan 에 넘기고, 나온 주문마다 VehicleService.repair.
-- 항모가 없으면 아무 일도 하지 않는다. 운전자 유무와 무관하다(차량 장부만 본다).
local function runCarrierRepair()
	local carriers = aliveCarriers()
	if #carriers == 0 then
		return
	end
	counters.RepairTicks += 1
	local carrierInputs: { CarrierRepair.Carrier } = {}
	for _, record in carriers do
		local position = record.Primary.Position
		table.insert(carrierInputs, {
			Key = record.Model,
			Faction = record.Info.Faction,
			OwnerUserId = record.Owner,
			X = position.X,
			Z = position.Z,
		})
	end
	local ships = recordsBySerial(function(candidate: VehicleRecord): boolean
		return candidate.Info.Class == "Ship"
	end)
	local shipInputs: { CarrierRepair.Ship } = {}
	for _, record in ships do
		-- 파괴돼 잔해로 남은 함선은 건너뛴다: 어차피 수리 대상이 아니고, 넣으면 MaxShipsConsidered 창을 차지해
		-- 일련번호가 큰 살아 있는 함선이 창 밖으로 밀릴 수 있다
		if record.Destroyed then
			continue
		end
		local position = record.Primary.Position
		local maxHealth = record.Model:GetAttribute(Names.Attr.VehicleMaxHealth)
		table.insert(shipInputs, {
			Key = record.Model,
			Faction = record.Info.Faction,
			OwnerUserId = record.Owner,
			X = position.X,
			Z = position.Z,
			Health = healthOf(record.Model),
			MaxHealth = if type(maxHealth) == "number" then maxHealth else 0,
			Alive = true, -- 파괴된 함선은 위에서 걸렀다
		})
	end
	for _, order in CarrierRepair.plan(Config.Carrier.Repair, carrierInputs, shipInputs) do
		local healed = VehicleService.repair(order.Key, order.Amount)
		if healed > 0 and Config.Debug.Carrier.VerboseLog then
			Log.debug(LOG_TAG, "수리: %s +%.1f", tostring(order.Key), healed)
		end
	end
end

local function onHeartbeat(deltaTime: number)
	checkElapsed += deltaTime
	if checkElapsed >= Config.Vehicle.Check.CheckInterval then
		checkElapsed = 0
		runChecks(serverNow())
	end
	-- 항공·함선은 같은 누적기·같은 틱을 쓴다(D-180)
	fastElapsed += deltaTime
	if fastElapsed >= Config.Aircraft.Check.CheckInterval then
		fastElapsed = 0
		local now = serverNow()
		runAirChecks(now)
		runShipChecks(now)
	end
	defaultElapsed += deltaTime
	if defaultElapsed >= Config.Vehicle.Default.CheckInterval then
		defaultElapsed = 0
		if defaults ~= nil then
			defaults.step(serverNow())
		end
	end
	-- 네 번째 누적기(7b): 항모 수리(낮은 빈도)
	repairElapsed += deltaTime
	if repairElapsed >= Config.Carrier.Repair.Interval then
		repairElapsed = 0
		runCarrierRepair()
	end
end

----------------------------------------------------------------------
-- 정리
----------------------------------------------------------------------

local function despawnOwned(userId: number, reason: string)
	local list = owned[userId]
	if list == nil then
		return
	end
	for _, model in table.clone(list) do
		despawnVehicle(model, reason)
	end
end

local function onPlayerRemoving(player: Player)
	despawnOwned(player.UserId, REASON_OWNER_LEFT)
	-- 남의 차량에 앉아 있었다면 장부를 정리한다(운전자였다면 소유권도 서버로)
	for _, record in table.clone(vehicles) do
		for _, seatRec in record.SeatOrder do
			if seatRec.Occupant == player then
				releaseSeat(record, seatRec, EXIT_LEFT)
			end
		end
	end
	players[player] = nil
end

local function onFactionChanged(player: Player, _newFaction: string?, _oldFaction: string?, reason: string)
	if reason ~= FACTION_SWITCH_REASON and reason ~= FACTION_LEFT_REASON then
		return
	end
	despawnOwned(player.UserId, REASON_FACTION)
	ejectPlayer(player, EXIT_EJECT)
end

----------------------------------------------------------------------
-- 맵 기본 차량 연결
----------------------------------------------------------------------

local function getDefaults(): DefaultVehicles.Controller
	local controller = defaults
	if controller == nil then
		controller = DefaultVehicles.new({
			Create = function(vehicleId: string, bottom: CFrame, lift: number): Model?
				if liveCount() >= Config.Vehicle.Summon.MaxTotalVehicles or categoryFull(vehicleId, {}) then
					return nil
				end
				return createVehicle(vehicleId, bottom, { Default = true, Lift = lift })
			end,
			IsOccupied = function(vehicle: Model): boolean
				local record = vehicles[vehicle]
				if record == nil then
					return false
				end
				for _, seatRec in record.SeatOrder do
					if seatRec.Occupant ~= nil then
						return true
					end
				end
				return false
			end,
			IsRegistered = function(vehicle: Model): boolean
				return vehicles[vehicle] ~= nil
			end,
			Repair = function(vehicle: Model)
				local record = vehicles[vehicle]
				if record ~= nil and not record.Destroyed then
					local max = vehicle:GetAttribute(Names.Attr.VehicleMaxHealth)
					if type(max) == "number" then
						vehicle:SetAttribute(Names.Attr.VehicleHealth, max)
					end
				end
			end,
			Despawn = despawnVehicle,
			Stop = zeroVelocity,
			GetPlan = function(): any
				return if mapService ~= nil then mapService.getPlan() else nil
			end,
			GetGroundYAt = function(x: number, z: number): number
				return mapService.getGroundYAt(x, z)
			end,
		})
		defaults = controller
	end
	return controller :: DefaultVehicles.Controller
end

-- 별도 스레드에서 부른다(배치마다 양보한다). 멱등.
local function spawnDefaultsAsync()
	if mapService == nil then
		return
	end
	task.spawn(function()
		local ok, err = pcall(function()
			getDefaults().spawnAll()
		end)
		if not ok then
			Log.error(LOG_TAG, "맵 기본 차량 스폰 오류: %s", tostring(err))
		end
	end)
end

local function onMapReady(ok: boolean)
	if ok == true then
		spawnDefaultsAsync()
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 검증·패드·쿨다운 없이 만든다(시험·Studio 전용). cframe = 모델 피벗. 이전 차량 디스폰·Summoned 발화 없음.
function VehicleService.summonForTest(
	vehicleId: string,
	cframe: CFrame,
	opts: { Owner: Player?, Default: boolean?, Lift: number? }?
): Model?
	local options = opts or {}
	return createVehicle(vehicleId, cframe, options)
end

function VehicleService.despawn(vehicle: Instance, reason: string?): boolean
	if not isInstance(vehicle) then
		return false
	end
	return despawnVehicle(vehicle, reason or REASON_SERVER)
end

function VehicleService.isVehicle(instance: Instance?): boolean
	return isInstance(instance)
		and vehicles[instance :: Instance] ~= nil
		and CollectionService:HasTag(instance :: Instance, Names.Tag.Vehicle)
end

-- 그 인스턴스(파트·좌석·Model)의 조상 사슬에서 등록된 차량 Model
function VehicleService.getVehicleOf(instance: Instance?): Model?
	if not isInstance(instance) then
		return nil
	end
	local current: Instance? = instance
	while current ~= nil do
		local record = vehicles[current]
		if record ~= nil then
			return record.Model
		end
		current = current.Parent
	end
	return nil
end

local function recordOf(vehicle: Instance?): VehicleRecord?
	if not isInstance(vehicle) then
		return nil
	end
	return vehicles[vehicle :: Instance]
end

function VehicleService.getVehicleInfo(vehicle: Instance?): VehicleInfo?
	local record = recordOf(vehicle)
	if record == nil then
		return nil
	end
	local health = record.Model:GetAttribute(Names.Attr.VehicleHealth)
	local maxHealth = record.Model:GetAttribute(Names.Attr.VehicleMaxHealth)
	local scale = record.Model:GetAttribute(Names.Attr.VehicleSpeedScale)
	return {
		Id = record.Id,
		Class = record.Info.Class,
		Faction = record.Info.Faction,
		OwnerUserId = record.Owner,
		DriverUserId = if record.Driver ~= nil then record.Driver.UserId else nil,
		Health = if type(health) == "number" then health else 0,
		MaxHealth = if type(maxHealth) == "number" then maxHealth else 0,
		Alive = not record.Destroyed,
		Default = record.Default,
		SpeedScale = if type(scale) == "number" then scale else 1,
	}
end

function VehicleService.getOwner(vehicle: Instance?): number?
	local record = recordOf(vehicle)
	return if record ~= nil then record.Owner else nil
end

function VehicleService.getSeats(
	vehicle: Instance?
): { { Part: BasePart, Name: string, Role: string, Occupant: Player? } }
	local seats = {}
	local record = recordOf(vehicle)
	if record == nil then
		return seats
	end
	for _, seatRec in record.SeatOrder do
		table.insert(
			seats,
			{ Part = seatRec.Part, Name = seatRec.Name, Role = seatRec.Role, Occupant = seatRec.Occupant }
		)
	end
	return seats
end

function VehicleService.getOccupants(vehicle: Instance?): { { Player: Player, Role: string, Seat: BasePart } }
	local occupants = {}
	local record = recordOf(vehicle)
	if record == nil then
		return occupants
	end
	for _, seatRec in record.SeatOrder do
		if seatRec.Occupant ~= nil then
			table.insert(occupants, { Player = seatRec.Occupant, Role = seatRec.Role, Seat = seatRec.Part })
		end
	end
	return occupants
end

function VehicleService.useBulletRaycast(params: RaycastParams)
	params.CollisionGroup = VehicleBody.BulletGroup
end

-- 실제 모델의 이름·태그와 플레이스홀더 태그를 같은 방식으로 판정한다.
function VehicleService.windowVehicleOf(part: Instance): Model?
	if
		not part:IsA("BasePart")
		or (part.Name ~= Names.Tag.Window and not CollectionService:HasTag(part, Names.Tag.Window))
	then
		return nil
	end
	local vehicle = VehicleService.getVehicleOf(part)
	local record = recordOf(vehicle)
	return if record ~= nil
			and not record.Destroyed
			and Config.Vehicle.Windows[record.Info.Faction]
		then vehicle
		else nil
end

function VehicleService.seatedVehicleOf(character: Model): Model?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return if humanoid ~= nil then VehicleService.getVehicleOf(humanoid.SeatPart) else nil
end

-- 차량 외피는 제외하고 같은 직선을 잇는다. 첫 피격 파트가 이 차량의 현재 탑승자일 때만 반환한다.
function VehicleService.traceWindow(
	vehicle: Model,
	entry: Vector3,
	ray: Vector3,
	ignore: { Instance },
	ignoreWater: boolean
): (Player?, RaycastResult?)
	local occupants = VehicleService.getOccupants(vehicle)
	if #occupants == 0 or ray.Magnitude <= 0 then
		return nil, nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = ignoreWater
	local filter = table.clone(ignore)
	table.insert(filter, vehicle)
	params.FilterDescendantsInstances = filter
	local hit = workspace:Raycast(entry, ray, params)
	if hit ~= nil then
		for _, occupant in occupants do
			local character = occupant.Player.Character
			if character ~= nil and hit.Instance:IsDescendantOf(character) then
				return occupant.Player, hit
			end
		end
	end
	return nil, nil
end

function VehicleService.toggleGear(player: Player): boolean
	local character = player.Character
	local humanoid = humanoidOf(character)
	if not humanoid or not isAlive(player, humanoid) then
		return false
	end
	local seat = humanoid.SeatPart
	local vehicle = if character then VehicleService.seatedVehicleOf(character) else nil
	local record = if vehicle then vehicles[vehicle] else nil
	local info = if record then VehiclesData.Info[record.Id] else nil
	local seatRecord = if record and seat then record.Seats[seat] else nil
	if
		not record
		or record.Destroyed
		or not seatRecord
		or seatRecord.Occupant ~= player
		or seatRecord.Role ~= "Driver"
		or not info
		or (info.FlightModel ~= "Rotary" and not Config.Aircraft.Fighter.Bases[info.EquipmentBase or record.Id])
	then
		return false
	end
	local attribute = Config.Helicopter.Gear.Attribute
	record.Model:SetAttribute(attribute, record.Model:GetAttribute(attribute) == false)
	return true
end

function VehicleService.getOwnedVehicles(player: Player): { Model }
	return table.clone(owned[player.UserId] or {})
end

function VehicleService.clearMimicVehicles(player: Player)
	for _, model in VehicleService.getOwnedVehicles(player) do
		if model:GetAttribute(Names.Attr.KaijuMimicVehicle) then
			despawnVehicle(model, REASON_SERVER)
		end
	end
end

-- 서버 코드용 하차(그 플레이어가 차량 좌석에 앉아 있으면 안전한 위치로). reason 기본 "Eject"
function VehicleService.eject(player: Player, reason: string?): boolean
	if not isInstance(player) then
		return false
	end
	return ejectPlayer(player, reason or EXIT_EJECT)
end

local function isPositiveFinite(value: any): boolean
	return type(value) == "number" and value == value and value > 0 and value < math.huge
end

-- 10단계 체력 개조: MaxHealth = 기본 × scale, 현재 체력은 비율 유지
function VehicleService.setHealthScale(vehicle: Instance, scale: number): boolean
	local record = recordOf(vehicle)
	if record == nil or record.Destroyed or not isPositiveFinite(scale) then
		return false
	end
	local baseMax = VehicleRules.maxHealth(Config.Vehicle, record.Id)
	local oldMax = record.Model:GetAttribute(Names.Attr.VehicleMaxHealth)
	local health = record.Model:GetAttribute(Names.Attr.VehicleHealth)
	if baseMax == nil or type(oldMax) ~= "number" or type(health) ~= "number" then
		return false
	end
	local newMax = baseMax * scale
	record.Model:SetAttribute(Names.Attr.VehicleMaxHealth, newMax)
	record.Model:SetAttribute(Names.Attr.VehicleHealth, VehicleDamage.rescaleHealth(oldMax, health, newMax))
	return true
end

-- 10단계 속도 개조: Attr VehicleSpeedScale(서버 점검·클라이언트 주행이 곱한다)
function VehicleService.setSpeedScale(vehicle: Instance, scale: number): boolean
	local record = recordOf(vehicle)
	if record == nil or not isPositiveFinite(scale) then
		return false
	end
	record.Model:SetAttribute(Names.Attr.VehicleSpeedScale, scale)
	return true
end

-- CombatService 용 피해 맥락. 차량이 아니면 nil.
function VehicleService.getDamageContext(vehicle: Instance?): {
	Id: string,
	Faction: string,
	Alive: boolean,
	DriverPlayer: Player?,
	OwnerPlayer: Player?,
	DriverUserId: number?,
	OwnerUserId: number?,
}?
	local record = recordOf(vehicle)
	if record == nil then
		return nil
	end
	local ownerPlayer: Player? = nil
	if record.Owner ~= nil then
		ownerPlayer = Players:GetPlayerByUserId(record.Owner)
	end
	return {
		Id = record.Id,
		Faction = record.Info.Faction,
		Alive = not record.Destroyed,
		DriverPlayer = record.Driver,
		OwnerPlayer = ownerPlayer,
		DriverUserId = if record.Driver ~= nil then record.Driver.UserId else nil,
		OwnerUserId = record.Owner,
	}
end

-- 내구도·파괴 처리의 유일한 입구. amount 는 CombatService 가 이미 최종 배율을 적용한 값이다. 피아 판정은 하지 않는다.
function VehicleService.damage(
	vehicle: Instance,
	amount: number,
	info: DamageInfo
): { Applied: boolean, Effective: number, Destroyed: boolean }
	local record = recordOf(vehicle)
	if record == nil or record.Destroyed then
		return { Applied = false, Effective = 0, Destroyed = false }
	end
	local maxHealth = record.Model:GetAttribute(Names.Attr.VehicleMaxHealth)
	local health = record.Model:GetAttribute(Names.Attr.VehicleHealth)
	local applied = VehicleDamage.apply(
		if type(maxHealth) == "number" then maxHealth else 0,
		if type(health) == "number" then health else 0,
		amount
	)
	record.Model:SetAttribute(Names.Attr.VehicleHealth, applied.Health)
	if applied.Destroyed then
		destroyVehicle(record, info)
	end
	return { Applied = true, Effective = applied.Effective, Destroyed = applied.Destroyed }
end

-- 내구도 회복(7b, D-197): damage 와 대칭. VehicleHealth Attribute 만 바꾼다 — 포인트·킬 크레딧·Damaged/Destroyed 시그널·파괴 판정은 건드리지 않고, 운전자 유무와 무관하다.
-- 차량이 아니거나 파괴됐거나(내구도 0 이하 포함) amount 가 비정상(유한한 양수가 아님)이면 0. 아니면 VehicleDamage.heal 로 최대 체력을 넘지 않게 올리고 실제 회복량을 돌려준다.
function VehicleService.repair(vehicle: Instance, amount: number): number
	local record = recordOf(vehicle)
	if record == nil or record.Destroyed or not isPositiveFinite(amount) then
		return 0
	end
	local maxHealth = record.Model:GetAttribute(Names.Attr.VehicleMaxHealth)
	local health = record.Model:GetAttribute(Names.Attr.VehicleHealth)
	if type(health) ~= "number" or health <= 0 then
		return 0
	end
	local healed = VehicleDamage.heal(if type(maxHealth) == "number" then maxHealth else 0, health, amount)
	if healed.Healed <= 0 then
		return 0
	end
	record.Model:SetAttribute(Names.Attr.VehicleHealth, healed.Health)
	counters.Repaired += 1
	counters.RepairedHealth += healed.Healed
	return healed.Healed
end

-- 살아 있는(파괴되지 않은) 항모의 공개 정보(7b). 일련번호 순
local function carrierInfoOf(record: VehicleRecord): CarrierInfo
	local state = carrierStateOf(record)
	return {
		Id = state.Id,
		Model = record.Model,
		OwnerUserId = record.Owner,
		Faction = record.Info.Faction,
		Position = record.Primary.Position,
		Yaw = state.Yaw,
		Speed = state.Speed,
	}
end

function VehicleService.getCarriers(): { CarrierInfo }
	local list: { CarrierInfo } = {}
	for _, record in aliveCarriers() do
		table.insert(list, carrierInfoOf(record))
	end
	return list
end

-- 항모 식별자로 찾는다. 없거나 파괴됐으면 nil
function VehicleService.getCarrier(id: string): CarrierInfo?
	if type(id) ~= "string" then
		return nil
	end
	for _, record in aliveCarriers() do
		if record.CarrierId == id then
			return carrierInfoOf(record)
		end
	end
	return nil
end

function VehicleService.getCounters(): {
	Summons: number,
	SummonRejected: { [string]: number },
	Boards: number,
	BoardRejected: { [string]: number },
	Despawns: { [string]: number },
	Destroyed: number,
	Forced: { [string]: number },
	Checks: number,
	AirChecks: number,
	ShipChecks: number,
	Crashes: number,
	CrashDamage: number,
	DeckSummons: number,
	RepairTicks: number,
	Repaired: number,
	RepairedHealth: number,
	Live: number,
	Defaults: number,
}
	return {
		Summons = counters.Summons,
		SummonRejected = table.clone(counters.SummonRejected),
		Boards = counters.Boards,
		BoardRejected = table.clone(counters.BoardRejected),
		Despawns = table.clone(counters.Despawns),
		Destroyed = counters.Destroyed,
		Forced = table.clone(counters.Forced),
		Checks = counters.Checks,
		AirChecks = counters.AirChecks,
		ShipChecks = counters.ShipChecks,
		Crashes = counters.Crashes,
		CrashDamage = counters.CrashDamage,
		DeckSummons = counters.DeckSummons,
		RepairTicks = counters.RepairTicks,
		Repaired = counters.Repaired,
		RepairedHealth = counters.RepairedHealth,
		Live = liveCount(),
		Defaults = if defaults ~= nil then defaults.getCount() else 0,
	}
end

-- 13단계 예산 보고(MapBuild.Budget 과 합산)
function VehicleService.getPartEstimate(): { DefaultVehicles: number, PartsPerDefaultVehicle: number, Total: number }
	return getDefaults().getPartEstimate()
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function VehicleService.Init(ctx: Context)
	VehicleBody.initBulletGroups()
	local services = ctx.Services
	serviceTable = services
	factionService = services.FactionService
	spawnService = services.SpawnService
	shopService = services.ShopService
	mapService = services.MapService
	combatService = services.CombatService
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"VehicleService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	checkElapsed = 0
	fastElapsed = 0
	defaultElapsed = 0
	repairElapsed = 0
	navMaskPlan = nil
	navMaskPacked = nil
	deckPlan = nil
	deckIndex = nil
	getDefaults()

	-- 클라이언트 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다
	Net.onServerInvoke(Names.Remote.VehicleSummon, function(player: Player, itemId: any, mode: any): (boolean, string)
		if mode ~= nil and mode ~= "Nearby" then
			return rejectSummon(CODE.Invalid)
		end
		return VehicleService.summon(player, itemId, mode == "Nearby")
	end)

	Net.onServerInvoke(Names.Remote.VehicleBoard, function(player: Player, vehicle: any, role: any, point: any)
		return VehicleService.board(player, vehicle, role, point)
	end)
	Net.onServerInvoke(Names.Remote.VehicleGetState, function(player: Player): any?
		return getSnapshot(player)
	end)
	-- 항행 마스크(7a, D-175): 인자 무시, 응답에 클라이언트 값 없음, 동기 구간(대기 금지)
	Net.onServerInvoke(Names.Remote.ShipGetNavMask, function(_player: Player): NavPack.Packed?
		return getNavMask()
	end)
	janitor:Add(Net.onServerEvent(Names.Remote.VehicleGear, function(player: Player)
		VehicleService.toggleGear(player)
	end, function(...: any): boolean
		return select("#", ...) == 0
	end))
	janitor:Add(Net.onServerEvent(Names.Remote.VehicleExit, function(player: Player)
		ejectPlayer(player, EXIT_EJECT)
	end, function(...: any): boolean
		return select("#", ...) == 0
	end))

	janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	janitor:Add(Players.PlayerAdded:Connect(ensurePlayerState))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(VehicleService.Destroyed:Connect(function(vehicle: Model)
		getDefaults().onDestroyed(vehicle, serverNow())
	end))
	if mapService ~= nil and mapService.Ready ~= nil then
		janitor:Add(mapService.Ready:Connect(onMapReady))
	end
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 상태를 만든다
	for _, player in Players:GetPlayers() do
		ensurePlayerState(player)
	end
end

-- 맵이 이미 준비돼 있으면 기본 차량을 지금 스폰한다(아니면 MapService.Ready 가 부른다). 별도 스레드·멱등.
function VehicleService.Start(_ctx: Context?)
	if mapService ~= nil and type(mapService.isReady) == "function" and mapService.isReady() == true then
		spawnDefaultsAsync()
	end
end

return VehicleService
