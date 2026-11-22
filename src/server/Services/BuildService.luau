--!strict
-- [서버 서비스 · Priority 88] BuildService: 민간인 건설물(벽·감압판·레이저 트립와이어) 배치·철거·수명·HP·피해 입력·경보 점검·알림·Build.* 리모트·공개 API.
-- 계약: docs/stages/stage-10b.md §3.7·§6·§7, 결정 D-267~D-272. 사양: "건설(민간인만): 벽, 경보 장치 2종(밟으면 울리는 감압판, 지나가면 울리는 레이저 트립와이어). 경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다." / "서버 권한: 건설은 서버에서만 확정한다."
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈이 한다: Logic/BuildLedger(장부·상한·HP·피해 허용), Logic/BuildPlacement(검사 순서·기하), Logic/AlarmTrigger(선분 판정·쿨다운·수신자), Logic/StructureMelee(괴수 근접 부채꼴 재사용),
-- Logic/Projectile(폭발 거리 감쇠), Logic/SpatialGrid(겹침·피해 후보 격자), Logic/BaseLedger(복제 비율 반올림). 지면 Raycast·맵 정적 상자는 server/Build/PlacementProbe, 경보 후보 만들기는 server/Build/AlarmScan(서비스 폴더 밖 도우미).
-- 여기서는 Roblox 사건(리모트·PlayerRemoving·FactionChanged·MapService.Ready·MonsterService.Attacked·ProjectileService.Exploded·Heartbeat) ↔ 규칙 호출 + 결과 적용(모델·Attribute·알림·신호)만 한다.
--
-- [핵심 불변식]
--   - 건설물의 정본은 서버 메모리다(장부 + structures 표). 영속 저장 없음. 클라이언트는 종류·(x, z)·yaw·철거 Id 만 보낸다: y 는 서버가 지면 Raycast 로 정하고 HP·크기·소유자·쿨다운·개수·경보 발동·수신자는 전부 서버가 정한다.
--   - 설치(place)는 한 동기 구간이다(yield 없음). 순서 = 인자 모양 → BuildPlacement.precheck → 지면 Raycast → 겹침·금지 반경 → BuildPlacement.evaluate → 장부 → 모델 → 격자·신호. 어느 단계에서 거절돼도 장부·월드는 그대로다.
--   - 건설물 모델은 Workspace.PlayerBuilds 아래(Workspace.Map 밖이라 맵 재생성에 지워지지 않는다 — 맵 재생성 때는 우리가 지운다). Tag.MapBuilding·BaseStructure 가 아니라서 9a 건물 파괴 대상이 아니다.
--   - 피해는 damageStructure 한 곳으로만 들어온다: 괴수 근접(MonsterService.Attacked → StructureMelee 재사용)·중화기 폭발(ProjectileService.Exploded 의 Heavy 만). 소총(Bullet)·방공 포탄·거치 무기(Explosion)·환경·아군(설치자·같은 클랜원)은 무피해. HP 0 이면 그냥 제거.
--   - 경보 점검은 Heartbeat 누적기 하나(Alarm.CheckInterval). 장치가 없으면 직전 위치만 갱신하고 점검하지 않는다. 후보 질의는 격자라서 장치 × 캐릭터 전수 비교가 없다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). FactionService 만 필수고, 나머지가 없으면 그 기능만 건너뛴다. 연결은 Janitor 로 모아 Init 재호출에도 겹치지 않는다. Init 은 대기하지 않는다.
--
-- 시그널(모듈 로드 시점에 만든다 — 다른 서비스가 Init 에서 바로 :Connect 해도 된다):
--   Placed:  :Connect(function(player, id, kind, position) end)                    설치 성공 직후
--   Removed: :Connect(function(id, kind, ownerUserId, reason) end)                 reason = "Demolished"|"Destroyed"|"OwnerLeft"|"Faction"|"Map"|"Server"
--   Alarmed: :Connect(function(ownerUserId, deviceId, kind, position, triggeredBy) end)   경보 발동(알림 전송 직전)
--   Damaged: :Connect(function(id, kind, applied, hpAfter, attacker) end)          실제로 HP 가 줄 때마다
--
-- getCounters(): Placed · Removed · Rejected({ [Code] = 수 }, 설치 거절) · RemoveRejected({ [RemoveCode] = 수 }, 철거 거절) · Damaged · DamageTotal · Ignored({ [이유] = 수 }) ·
--   AlarmScans(장치가 있어서 실제로 점검한 틱 수) · AlarmChecked(AlarmTrigger.hit 을 부른 (장치, 후보) 쌍 수) · AlarmTriggers · AlarmNotices(실제로 보낸 Build.Alarm 수, 수신자마다 1) · AlarmThrottled(NotifyMinInterval 로 건너뛴 수신자 수) ·
--   AttrWrites(Attr.BuildHpRatio 를 쓴 횟수) · Devices(지금 경보 장치 수) · Structures(지금 건설물 수).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local BuildKinds = require(Shared:WaitForChild("Data"):WaitForChild("BuildKinds"))
local Logic = Shared:WaitForChild("Logic")
local AlarmTrigger = require(Logic:WaitForChild("AlarmTrigger"))
local BaseLedger = require(Logic:WaitForChild("BaseLedger"))
local BuildLedger = require(Logic:WaitForChild("BuildLedger"))
local BuildPlacement = require(Logic:WaitForChild("BuildPlacement"))
local Refinery = require(Logic:WaitForChild("Refinery"))
local Projectile = require(Logic:WaitForChild("Projectile"))
local SpatialGrid = require(Logic:WaitForChild("SpatialGrid"))
local StructureMelee = require(Logic:WaitForChild("StructureMelee"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))
local Validate = require(Util:WaitForChild("Validate"))

-- 도우미 모듈은 서버 폴더의 Build 아래(서비스 폴더 밖)에 있다. 서비스 ↔ 자기 도우미라서 require 해도 된다(FarmService 와 같은 규약).
local BuildFolder = script.Parent.Parent:WaitForChild("Build")
local PlacementProbe = require(BuildFolder:WaitForChild("PlacementProbe"))
local AlarmScan = require(BuildFolder:WaitForChild("AlarmScan"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

export type DamageSource = { Kind: string, Attacker: Player?, Detail: string? }

type StructureRecord = {
	Id: string,
	Kind: string,
	OwnerUserId: number,
	Model: Model,
	Box: BuildPlacement.Box, -- 설치 때 정한 상자(회전 포함). Id 는 건설물 Id
}

type PlayerRecord = {
	LastPlaceAt: number?, -- 마지막 "성공한" 설치 시각(설치 쿨다운)
	LastNoticeAt: number?, -- 마지막으로 Build.Alarm 을 받은 시각(수신자별 도배 방지)
}

export type Snapshot = {
	Seq: number,
	Counts: { [string]: number },
	CooldownEndsAt: number,
}

type Counters = {
	Placed: number,
	Removed: number,
	Rejected: { [string]: number },
	RemoveRejected: { [string]: number },
	Damaged: number,
	DamageTotal: number,
	Ignored: { [string]: number },
	AlarmScans: number,
	AlarmChecked: number,
	AlarmTriggers: number,
	AlarmNotices: number,
	AlarmThrottled: number,
	AttrWrites: number,
	Devices: number,
	Structures: number,
}

local BuildService = {}
BuildService.Name = "BuildService"
BuildService.Priority = 88

BuildService.Placed = Signal.new()
BuildService.Removed = Signal.new()
BuildService.Alarmed = Signal.new()
BuildService.Damaged = Signal.new()

local LOG_TAG = "Build"
local PHASE_ALIVE = "Alive"
local ROOT_PART = "HumanoidRootPart"
local FACTION_CIVILIAN: string = Names.Faction.Civilian
local KIND_MELEE: string = Names.DamageKind.Melee
local KIND_HEAVY: string = Names.DamageKind.Heavy
local CLASS_ALARM = "Alarm"
local CLASS_FACILITY = "Facility" -- D-403 정제소: 포인트로 짓고, 철거할 수 없고, 설치자가 나가도 남는다(상태는 RefineryService)
local FACTION_SWITCH_REASON = "Switch"
local FACTION_LEFT_REASON = "Left"
local REMOVE_DEMOLISHED = "Demolished"
local REMOVE_DESTROYED = "Destroyed"
local REMOVE_OWNER_LEFT = "OwnerLeft"
local REMOVE_FACTION = "Faction"
local REMOVE_MAP = "Map"
local REMOVE_SERVER = "Server"
local IGNORED_KIND = "Kind"
local IGNORED_ALLY = "Ally"
local IGNORED_UNKNOWN = "Unknown"
local IGNORED_INVALID = "Invalid"
local IGNORED_DEAD = "Dead"
local IGNORED_BLAST_KIND = "BlastKind"
local CODE = BuildPlacement.Code
local REMOVE_CODE = BuildPlacement.RemoveCode

local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local services: { [string]: any } = {}
local ledger: BuildLedger.Ledger = BuildLedger.new()
local structures: { [string]: StructureRecord } = {}
local buildGrid = SpatialGrid.new(Config.Build.Place.GridCellSize) -- 건설물 격자(겹침·괴수 근접·폭발 후보). 키 = 건설물 Id
local staticGrid = SpatialGrid.new(Config.Build.Place.GridCellSize) -- 맵 건물·기지 구조물 격자(겹침 후보). 맵이 준비될 때 한 번 채운다
local staticBoxes: { [string]: BuildPlacement.Box } = {}
local keepOutBases: { BuildPlacement.Box } = {}
local keepOutPoints: { PlacementProbe.Point } = {}
local builtPlan: any = nil -- 정적 자료를 만든 계획(같은 계획이면 건너뛴다)
local builtHash: any = nil -- 그 계획의 Hash(제자리 변경도 알아챈다)
local players: { [Player]: PlayerRecord } = {}
local lastPositions: { [Player]: Vector3 } = {} -- 경보 점검의 직전 위치(swept 선분의 시작점)
local devices: { [string]: AlarmTrigger.Device } = {} -- 경보 장치 캐시(건설물 Id → 장치)
local deviceCount = 0
local deviceList: { AlarmTrigger.Device }? = nil -- devices 의 배열 복사(바뀔 때만 다시 만든다)
local lastTriggerAt: { [string]: number } = {}
local publishedRatio: { [string]: number } = {} -- 마지막으로 Attr.BuildHpRatio 에 쓴 값
local idCounter = 0 -- 건설물 Id 번호(서버 전역 단조 증가, 맵 재생성·정리 뒤에도 이어진다)
local snapshotSeq = 0 -- Build.GetState 응답 번호(서버 전역 단조 증가)
local accumulator = 0 -- 경보 점검 누적기
local counters: Counters = {
	Placed = 0,
	Removed = 0,
	Rejected = {},
	RemoveRejected = {},
	Damaged = 0,
	DamageTotal = 0,
	Ignored = {},
	AlarmScans = 0,
	AlarmChecked = 0,
	AlarmTriggers = 0,
	AlarmNotices = 0,
	AlarmThrottled = 0,
	AttrWrites = 0,
	Devices = 0,
	Structures = 0,
}

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local factionService: any = nil
local spawnService: any = nil
local mapService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Build.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function bump(map: { [string]: number }, key: string)
	map[key] = (map[key] or 0) + 1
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

-- 경보 쿨다운 배율(Debug). 0 이상의 유한수가 아니면 1(진단 값이 규칙을 깨지 않게)
local function cooldownScale(): number
	local scale: any = Config.Debug.Build.AlarmCooldownScale
	if type(scale) ~= "number" or scale ~= scale or scale < 0 or scale == math.huge then
		return 1
	end
	return scale
end

local function horizontalDistance(a: Vector3, x: number, z: number): number
	local dx, dz = a.X - x, a.Z - z
	return math.sqrt(dx * dx + dz * dz)
end

-- 건설물 Id "B<번호>" 를 번호 순으로(B2 가 B10 앞). 번호가 없는 값은 뒤에 문자열 순
local function idNumber(id: string): number
	local digits = string.match(id, "^B(%d+)$")
	return if digits ~= nil then tonumber(digits) or math.huge else math.huge
end

local function idLess(a: string, b: string): boolean
	local numberA, numberB = idNumber(a), idNumber(b)
	if numberA ~= numberB then
		return numberA < numberB
	end
	return a < b
end

local function ensurePlayer(player: Player): PlayerRecord
	local record = players[player]
	if record == nil then
		record = { LastPlaceAt = nil, LastNoticeAt = nil }
		players[player] = record
	end
	return record
end

-- Workspace.PlayerBuilds(없으면 만든다)
local function buildsFolder(): Instance
	local folder = workspace:FindFirstChild(Names.Folder.PlayerBuilds)
	if folder == nil then
		local made = Instance.new("Folder")
		made.Name = Names.Folder.PlayerBuilds
		made.Parent = workspace
		folder = made
	end
	return folder :: Instance
end

----------------------------------------------------------------------
-- 정적 자료(맵 건물·기지 구조물 격자, 기지 금지 영역, 스폰 점) — 맵이 준비될 때 한 번(멱등)
----------------------------------------------------------------------

local function clearStatic()
	SpatialGrid.clear(staticGrid)
	staticBoxes = {}
	keepOutBases = {}
	keepOutPoints = {}
	builtPlan = nil
	builtHash = nil
end

-- force = false 면 같은 계획(Hash 포함)으로 이미 만들었을 때 건너뛴다. 계획이 없으면 비운다.
local function buildStatic(force: boolean)
	local plan: any = if mapService ~= nil then mapService.getPlan() else nil
	if plan == nil then
		clearStatic()
		return
	end
	if not force and builtPlan == plan and builtHash == plan.Hash then
		return
	end
	clearStatic()
	-- 맵 건물·기지 구조물은 자기 자리의 지면 높이 위에 선다(D-377 2단계 높이 지형). 설치할 건설물의 지면은 Raycast 로 따로 구한다.
	local data = PlacementProbe.collectStatic(plan, mapService.getGroundYAt)
	for _, obstacle in data.Obstacles do
		local bounds = BuildPlacement.bounds(obstacle.Box)
		SpatialGrid.insert(staticGrid, obstacle.Key, bounds.MinX, bounds.MinZ, bounds.MaxX, bounds.MaxZ)
		staticBoxes[obstacle.Key] = obstacle.Box
	end
	keepOutBases = data.Bases
	keepOutPoints = data.Points
	builtPlan = plan
	builtHash = plan.Hash
	verbose("정적 자료: 장애물 %d, 기지 %d, 스폰 점 %d", #data.Obstacles, #data.Bases, #data.Points)
end

----------------------------------------------------------------------
-- 제거(모델·격자·장부·경보 캐시에서 한 번에) / 정리
----------------------------------------------------------------------

local function removeStructure(id: string, reason: string): boolean
	local record = structures[id]
	if record == nil then
		return false
	end
	structures[id] = nil
	BuildLedger.remove(ledger, id)
	SpatialGrid.remove(buildGrid, id)
	if devices[id] ~= nil then
		devices[id] = nil
		deviceCount -= 1
		deviceList = nil
	end
	lastTriggerAt[id] = nil
	publishedRatio[id] = nil
	record.Model:Destroy()
	counters.Removed += 1
	verbose("제거 %s %s(%s)", id, record.Kind, reason)
	BuildService.Removed:Fire(id, record.Kind, record.OwnerUserId, reason)
	return true
end

function BuildService.removeStructure(id: string, reason: string): boolean
	return removeStructure(id, reason)
end

-- 한 소유자의 건설물을 전부 제거한다. 제거한 수를 돌려준다.
function BuildService.clearOwner(ownerUserId: number, reason: string): number
	local ids = BuildLedger.idsOf(ledger, tostring(ownerUserId))
	table.sort(ids, idLess)
	local removed = 0
	for _, id in ids do
		local record = structures[id]
		-- D-403: 정제소는 설치자가 나가거나 진영을 바꿔도 남는다(여러 민간인이 모금한 공용 시설 — 부서져야만 사라진다)
		if record ~= nil and BuildKinds.Info[record.Kind].Class == CLASS_FACILITY then
			continue
		end
		if removeStructure(id, reason) then
			removed += 1
		end
	end
	return removed
end

local function clearAll(reason: string)
	local ids = BuildLedger.ids(ledger)
	table.sort(ids, idLess)
	for _, id in ids do
		removeStructure(id, reason)
	end
end

----------------------------------------------------------------------
-- 설치 · 철거 · 스냅샷
----------------------------------------------------------------------

local function reject(code: string): (boolean, string, string?)
	bump(counters.Rejected, code)
	return false, code, nil
end

-- 겹침 개수: 맵 건물·기지 구조물·다른 건설물 중 box 와 겹치는 것 + (벽만) 끼임 캐릭터 수
local function countOverlaps(box: BuildPlacement.Box, class: string): number
	local margin: number = Config.Build.Place.OverlapMargin
	local reach = margin * 2 -- 두 상자가 각각 margin 만큼 부풀려 비교되므로 질의 범위는 그 두 배
	local bounds = BuildPlacement.bounds(box)
	local overlaps = 0
	for _, key in
		SpatialGrid.queryBox(
			staticGrid,
			bounds.MinX - reach,
			bounds.MinZ - reach,
			bounds.MaxX + reach,
			bounds.MaxZ + reach
		)
	do
		local other = staticBoxes[key]
		if other ~= nil and BuildPlacement.overlaps(box, other, margin) then
			overlaps += 1
		end
	end
	for _, id in
		SpatialGrid.queryBox(
			buildGrid,
			bounds.MinX - reach,
			bounds.MinZ - reach,
			bounds.MaxX + reach,
			bounds.MaxZ + reach
		)
	do
		local other = structures[id]
		if other ~= nil and BuildPlacement.overlaps(box, other.Box, margin) then
			overlaps += 1
		end
	end
	if class ~= CLASS_ALARM then
		local roots: { Vector3 } = {}
		for _, other in Players:GetPlayers() do
			local character = other.Character
			local root = if character ~= nil then rootOf(character) else nil
			if root ~= nil then
				table.insert(roots, root.Position)
			end
		end
		overlaps += PlacementProbe.countCharactersWithin(box, Config.Build.Place.CharacterClearance, roots)
	end
	return overlaps
end

-- 모델을 만들어 놓는다(회색 박스 플레이스홀더, ModelFactory). 모든 파트 Anchored, 경보 장치는 충돌 없음. Parent 는 마지막. 실패하면 nil(만든 것은 지운다)
local function createModel(
	id: string,
	kind: string,
	ownerUserId: number,
	x: number,
	z: number,
	groundY: number,
	yaw: number
): Model?
	local info = BuildKinds.Info[kind]
	local created: Model? = nil
	local ok = pcall(function()
		local model = ModelFactory.create(info.AssetId)
		created = model
		model:PivotTo(
			CFrame.new(x, groundY + Config.Build.Structures[kind].PivotHeight, z) * CFrame.Angles(0, math.rad(yaw), 0)
		)
		for _, descendant in model:GetDescendants() do
			if descendant:IsA("BasePart") then
				descendant.Anchored = true
				if info.Class == CLASS_ALARM then
					descendant.CanCollide = false
				end
			end
		end
		model:SetAttribute(Names.Attr.BuildId, id)
		model:SetAttribute(Names.Attr.BuildKind, kind)
		model:SetAttribute(Names.Attr.OwnerUserId, ownerUserId)
		model:SetAttribute(Names.Attr.BuildHpRatio, 1)
		CollectionService:AddTag(model, Names.Tag.PlayerBuild)
		model.Parent = buildsFolder()
	end)
	if not ok then
		if created ~= nil then
			(created :: Model):Destroy()
		end
		return nil
	end
	return created
end

local function registerDevice(record: StructureRecord)
	local info = BuildKinds.Info[record.Kind]
	if info.Class ~= CLASS_ALARM then
		return
	end
	local box = record.Box
	local device: AlarmTrigger.Device = {
		Id = record.Id,
		Mode = info.Alarm,
		X = box.X,
		Z = box.Z,
		Yaw = box.Yaw,
		W = box.W,
		D = box.D,
		MinY = box.MinY,
		MaxY = box.MaxY,
		Wire = nil,
	}
	if info.Alarm == AlarmTrigger.Mode.Wire then
		local x1, z1, x2, z2 = BuildPlacement.wireEnds(Config.Build, box)
		device.Wire = { x1 = x1, z1 = z1, x2 = x2, z2 = z2 }
	end
	devices[record.Id] = device
	deviceCount += 1
	deviceList = nil
end

-- 개수 상한 단계의 코드: 기존 장부 상한(BuildLedger.canAdd) → (정제소만) 서버 전체 개수·건설비 포인트(RefineryService.checkBuild). RefineryService 가 없으면 정제소는 지을 수 없다(Failed → Invalid).
local function limitCodeFor(player: Player, kind: any, ownerKey: string): string
	local code = BuildLedger.canAdd(Config.Build, BuildKinds, ledger, ownerKey, kind)
	local info = if type(kind) == "string" then BuildKinds.Info[kind] else nil
	if code ~= BuildLedger.Code.Ok or info == nil or info.Class ~= CLASS_FACILITY then
		return code
	end
	local facility = services.RefineryService
	if facility == nil then
		return CODE.Failed
	end
	return facility.checkBuild(player)
end

-- 정제소 부지 점검(D-403): 기지에서의 거리·다른 정제소와의 간격·평탄도(중심과 네 모서리 표본의 지면 높이 차). 규칙은 순수 Refinery.checkSite, 여기서는 Roblox 사실(기지 상자·건설물·지면 Raycast)을 입력으로 바꾼다.
local function facilitySiteCode(x: number, z: number, yaw: number, rootY: number, characters: { Instance }): string
	local baseDistance = math.huge
	for _, base in keepOutBases do
		baseDistance = math.min(baseDistance, BuildPlacement.distanceToBox(base, x, z))
	end
	local refineryDistance = math.huge
	for _, record in structures do
		if BuildKinds.Info[record.Kind].Class == CLASS_FACILITY then
			refineryDistance =
				math.min(refineryDistance, horizontalDistance(Vector3.new(x, 0, z), record.Box.X, record.Box.Z))
		end
	end
	local offset: number = Config.Refinery.Build.FlatSampleOffset
	local heights: { number } = {}
	local radians = math.rad(yaw)
	local cosine, sine = math.cos(radians), math.sin(radians)
	for _, corner in { { 0, 0 }, { offset, offset }, { offset, -offset }, { -offset, offset }, { -offset, -offset } } do
		-- 로컬 (x, z) 를 월드로(로컬 X = (cos, -sin), 로컬 Z = (sin, cos) — BuildPlacement 와 같은 규약)
		local wx = x + corner[1] * cosine + corner[2] * sine
		local wz = z - corner[1] * sine + corner[2] * cosine
		local ground = PlacementProbe.ground(Config.Build.Place, wx, wz, rootY, characters)
		table.insert(heights, if ground.HitGround and ground.GroundY ~= nil then ground.GroundY else 0 / 0)
	end
	return Refinery.checkSite(
		Config.Refinery,
		{ BaseDistance = baseDistance, RefineryDistance = refineryDistance, Heights = heights }
	)
end

function BuildService.place(player: Player, kind: any, x: any, z: any, yaw: any): (boolean, string, string?)
	-- ① 인자 모양(클라이언트가 보낸 값은 믿지 않는다)
	if
		not Validate.string(kind, Config.Build.Client.MaxIdLength)
		or not Validate.finite(x)
		or not Validate.finite(z)
		or not Validate.finite(yaw)
	then
		return reject(CODE.Invalid)
	end
	local record = ensurePlayer(player)
	local ownerKey = tostring(player.UserId)

	-- ② 값싼 검사(BuildPlacement.precheck): 진영·생존·준비·쿨다운·개수 상한·사거리
	local now = serverNow()
	local character = player.Character
	local humanoid = humanoidOf(character)
	local root = if character ~= nil then rootOf(character) else nil
	local rootPosition: Vector3? = if root ~= nil then root.Position else nil
	local plan: any = if mapService ~= nil then mapService.getPlan() else nil
	local code = BuildPlacement.precheck(Config.Build, BuildKinds, {
		Kind = kind,
		X = x,
		Z = z,
		Yaw = yaw,
		Faction = factionService.getFaction(player),
		Alive = isAlive(player, humanoid),
		Ready = plan ~= nil and not (spawnService ~= nil and spawnService.isSpawnHeld() == true),
		Now = now,
		LastPlaceAt = record.LastPlaceAt,
		LimitCode = limitCodeFor(player, kind, ownerKey),
		Distance = if rootPosition ~= nil then horizontalDistance(rootPosition, x, z) else math.huge,
	})
	if code ~= CODE.Ok then
		return reject(code)
	end
	if rootPosition == nil then
		return reject(CODE.TooFar) -- precheck 가 거리로 걸러서 여기에 오지 않는다(닫는 쪽 방어)
	end

	-- ③ 지면 Raycast(서버가 y 를 정한다) → ④ 겹침·금지 반경 → ⑤ evaluate. 비싼 질의는 지면 검사를 통과한 뒤에만(2단계)
	local place = Config.Build.Place
	local characters: { Instance } = {}
	for _, other in Players:GetPlayers() do
		if other.Character ~= nil then
			table.insert(characters, other.Character)
		end
	end
	local ground = PlacementProbe.ground(place, x, z, rootPosition.Y, characters)
	local snapped = BuildPlacement.snapYaw(Config.Build, yaw) :: number
	local probe: BuildPlacement.Probe = {
		HitGround = ground.HitGround,
		GroundY = ground.GroundY,
		NormalY = ground.NormalY,
		IsWater = ground.IsWater,
		OriginFootY = rootPosition.Y - place.RootToFoot,
		KeepOutHit = false,
		Overlaps = 0,
	}
	local info = BuildKinds.Info[kind]
	local evaluated = BuildPlacement.evaluate(Config.Build, probe)
	local groundY = ground.GroundY :: number
	local box: BuildPlacement.Box? = nil
	if evaluated == CODE.Ok then
		buildStatic(false) -- 계획이 바뀌었으면 다시(멱등)
		box = BuildPlacement.footprint(Config.Build, kind, x, z, snapped, groundY)
		probe.KeepOutHit = Config.Debug.Build.IgnoreKeepOut ~= true
			and BuildPlacement.keepOutHit(Config.Build, box :: BuildPlacement.Box, keepOutBases, keepOutPoints)
		probe.Overlaps = countOverlaps(box :: BuildPlacement.Box, info.Class)
		evaluated = BuildPlacement.evaluate(Config.Build, probe)
		if evaluated == CODE.Ok and info.Class == CLASS_FACILITY then
			evaluated = facilitySiteCode(x, z, snapped, rootPosition.Y, characters)
		end
	end
	if evaluated ~= CODE.Ok or box == nil then
		return reject(if evaluated ~= CODE.Ok then evaluated else CODE.NoGround)
	end

	-- ⑥ 확정: 장부 → 모델. 모델이 실패하면 장부를 되돌린다
	local id = "B" .. (idCounter + 1)
	if BuildLedger.add(Config.Build, BuildKinds, ledger, id, ownerKey, kind) ~= BuildLedger.Code.Ok then
		return reject(CODE.Failed)
	end
	local model = createModel(id, kind, player.UserId, x, z, groundY, snapped)
	if model == nil then
		BuildLedger.remove(ledger, id)
		Log.warn(LOG_TAG, "건설물 모델을 만들지 못했다: %s", tostring(info.AssetId))
		return reject(CODE.Failed)
	end
	if info.Class == CLASS_FACILITY then
		-- D-403: 건설비는 마지막에 낸다(모든 검사를 통과하고 모델도 만든 뒤). 못 내면 모델과 장부를 되돌린다
		local facility = services.RefineryService
		if facility == nil or facility.charge(player) ~= true then
			model:Destroy()
			BuildLedger.remove(ledger, id)
			return reject(CODE.NotEnoughPoints)
		end
	end
	idCounter += 1
	box.Id = id
	local structure: StructureRecord = { Id = id, Kind = kind, OwnerUserId = player.UserId, Model = model, Box = box }
	structures[id] = structure
	publishedRatio[id] = 1

	-- ⑦ 격자·경보 장치·쿨다운·카운터·신호
	local bounds = BuildPlacement.bounds(box)
	SpatialGrid.insert(buildGrid, id, bounds.MinX, bounds.MinZ, bounds.MaxX, bounds.MaxZ)
	registerDevice(structure)
	record.LastPlaceAt = now
	counters.Placed += 1
	verbose("%s 설치 %s %s (%.1f, %.1f, %.1f) yaw %.1f", player.Name, id, kind, x, groundY, z, snapped)
	BuildService.Placed:Fire(player, id, kind, Vector3.new(x, groundY, z))

	-- ⑧
	return true, CODE.Ok, id
end

function BuildService.remove(player: Player, id: any): (boolean, string)
	local function refuse(code: string): (boolean, string)
		bump(counters.RemoveRejected, code)
		return false, code
	end
	if not Validate.string(id, Config.Build.Client.MaxIdLength) then
		return refuse(REMOVE_CODE.Invalid)
	end
	local structure = structures[id]
	local character = player.Character
	local root = if character ~= nil then rootOf(character) else nil
	local code = BuildPlacement.checkRemove(Config.Build, {
		Id = id,
		Faction = factionService.getFaction(player),
		Alive = isAlive(player, humanoidOf(character)),
		Exists = structure ~= nil,
		OwnerKey = if structure ~= nil then tostring(structure.OwnerUserId) else nil,
		RequesterKey = tostring(player.UserId),
		Distance = if root ~= nil and structure ~= nil
			then horizontalDistance(root.Position, structure.Box.X, structure.Box.Z)
			else math.huge,
		Protected = structure ~= nil and BuildKinds.Info[structure.Kind].Class == CLASS_FACILITY,
	})
	if code ~= REMOVE_CODE.Ok then
		return refuse(code)
	end
	removeStructure(id, REMOVE_DEMOLISHED)
	return true, REMOVE_CODE.Ok
end

-- Build.GetState 응답: 접속 중인 살아 있는 민간인만(아니면 nil). 클라이언트가 보낸 인자는 받지도 않는다.
function BuildService.getSnapshot(player: Player): Snapshot?
	if player.Parent ~= Players or factionService.getFaction(player) ~= FACTION_CIVILIAN then
		return nil
	end
	if not isAlive(player, humanoidOf(player.Character)) then
		return nil
	end
	local record = ensurePlayer(player)
	snapshotSeq += 1
	return {
		Seq = snapshotSeq,
		Counts = BuildLedger.countsOf(BuildKinds, ledger, tostring(player.UserId)),
		CooldownEndsAt = if record.LastPlaceAt ~= nil then record.LastPlaceAt + Config.Build.Place.Cooldown else 0,
	}
end

----------------------------------------------------------------------
-- 공개 조회(복사본)
----------------------------------------------------------------------

local function describe(record: StructureRecord): any
	local hp, maxHp = BuildLedger.hp(ledger, record.Id)
	return {
		Id = record.Id,
		Kind = record.Kind,
		OwnerUserId = record.OwnerUserId,
		Hp = hp or 0,
		MaxHp = maxHp or 0,
		Instance = record.Model,
		Box = table.clone(record.Box),
	}
end

function BuildService.getStructure(id: string): any?
	local record = if type(id) == "string" then structures[id] else nil
	if record == nil then
		return nil
	end
	return describe(record)
end

-- 건설물 목록(Id 번호 순 — B2 가 B10 앞). ownerUserId 를 주면 그 소유자의 것만
function BuildService.getStructures(ownerUserId: number?): { any }
	local ids: { string } = {}
	for id, record in structures do
		if ownerUserId == nil or record.OwnerUserId == ownerUserId then
			table.insert(ids, id)
		end
	end
	table.sort(ids, idLess)
	local list: { any } = {}
	for _, id in ids do
		table.insert(list, describe(structures[id]))
	end
	return list
end

function BuildService.getCounters(): Counters
	local snapshot = table.clone(counters)
	snapshot.Rejected = table.clone(counters.Rejected)
	snapshot.RemoveRejected = table.clone(counters.RemoveRejected)
	snapshot.Ignored = table.clone(counters.Ignored)
	snapshot.Devices = deviceCount
	snapshot.Structures = SpatialGrid.count(buildGrid)
	return snapshot
end

----------------------------------------------------------------------
-- 피해(유일한 입구, 동기·yield 없음)
----------------------------------------------------------------------

local function ignore(reason: string)
	bump(counters.Ignored, reason)
end

-- 공격자가 설치자 본인이거나 같은 클랜원인가(아군 무피해)
local function isAlly(record: StructureRecord, attacker: Player?): boolean
	if attacker == nil then
		return false
	end
	if attacker.UserId == record.OwnerUserId then
		return true
	end
	local relationService = services.RelationService
	if relationService == nil then
		return false
	end
	local owner = Players:GetPlayerByUserId(record.OwnerUserId)
	return owner ~= nil and relationService.areSameClan(owner, attacker) == true
end

-- Attr.BuildHpRatio 를 RatioStep 칸이 바뀌었을 때만 쓴다(복제 억제)
local function publishRatio(record: StructureRecord)
	local ratio = BuildLedger.ratio(ledger, record.Id)
	if ratio == nil then
		return
	end
	local value = BaseLedger.quantize(ratio, Config.Build.Publish.RatioStep)
	if publishedRatio[record.Id] == value then
		return
	end
	publishedRatio[record.Id] = value
	record.Model:SetAttribute(Names.Attr.BuildHpRatio, value)
	counters.AttrWrites += 1
end

-- 반환: 실제로 깎인 HP(0 이상). 규칙: source 가 표가 아니거나 모르는 건설물이면 0 / 종류 허용·아군 규칙(BuildLedger.damageAllowed)에 걸리면 0(이유별 Ignored) /
-- 비정상 피해량·이미 0 이면 0 / 성공이면 신호·Attribute, HP 0 이면 그 자리에서 제거("Destroyed").
function BuildService.damageStructure(id: string, amount: number, source: DamageSource): number
	if type(source) ~= "table" then
		ignore(IGNORED_INVALID)
		return 0
	end
	local record = if type(id) == "string" then structures[id] else nil
	if record == nil then
		ignore(IGNORED_UNKNOWN)
		return 0
	end
	local attacker = source.Attacker
	local ally = isAlly(record, attacker)
	if not BuildLedger.damageAllowed(Config.Build.DamageKinds, source.Kind, ally) then
		ignore(
			if BuildLedger.damageAllowed(Config.Build.DamageKinds, source.Kind, false)
				then IGNORED_ALLY
				else IGNORED_KIND
		)
		return 0
	end
	local result = BuildLedger.damage(ledger, id, amount)
	if result.Code ~= BuildLedger.DamageCode.Ok then
		ignore(if result.Code == BuildLedger.DamageCode.Dead then IGNORED_DEAD else IGNORED_INVALID)
		return 0
	end
	counters.Damaged += 1
	counters.DamageTotal += result.Applied
	verbose("피해 %s: %.1f → %.1f (%s)", id, result.HpBefore, result.HpAfter, source.Kind)
	publishRatio(record)
	BuildService.Damaged:Fire(id, record.Kind, result.Applied, result.HpAfter, attacker)
	if result.Destroyed then
		removeStructure(id, REMOVE_DESTROYED)
	end
	return result.Applied
end

-- 괴수 근접 → 건설물(MonsterService.Attacked 구독). 8단계 StructureMelee 를 Config.Build.Melee 로 재사용한다(후보 = 건설물 격자 질의).
local function onMonsterAttacked(player: Player, origin: Vector3, direction: Vector3, range: number, info: any)
	if next(structures) == nil or type(info) ~= "table" then
		return
	end
	local monsterService = services.MonsterService
	if monsterService == nil then
		return
	end
	local stats = monsterService.getStats(player)
	if stats == nil then
		return
	end
	local melee = Config.Build.Melee
	local boxes: { BuildPlacement.Box } = {}
	for _, id in SpatialGrid.queryCircle(buildGrid, origin.X, origin.Z, range + melee.RangePadding) do
		local record = structures[id]
		if record ~= nil then
			table.insert(boxes, record.Box)
		end
	end
	if #boxes == 0 then
		return
	end
	local hits = StructureMelee.select(melee, {
		Origin = { x = origin.X, y = origin.Y, z = origin.Z },
		Direction = { x = direction.X, y = 0, z = direction.Z },
		Range = range,
		AngleDegrees = info.AngleDegrees,
		VerticalReach = info.VerticalReach,
	}, boxes)
	if #hits == 0 then
		return
	end
	local damage = StructureMelee.damageFor(melee, stats.AttackDamage)
	for _, hit in hits do
		BuildService.damageStructure(hit.Id, damage, { Kind = KIND_MELEE, Attacker = player, Detail = info.MonsterId })
	end
	verbose("%s 근접 → 건설물 %d 개", player.Name, #hits)
end

-- 폭발 한 번의 무기 설정: (전량 피해, 전량 반경, 가장자리 비율). 무기를 못 찾으면 Config.Build.Blast.Fallback*
local function blastProfile(weaponId: any, radius: number): (number, number, number)
	local cfg = Config.Build.Blast
	local weaponDamage: number = cfg.FallbackExplosionDamage
	local fullRadius: number = radius * cfg.FallbackFullRadiusRatio
	local edgeRatio: number = cfg.FallbackEdgeRatio
	local weapon: any = if type(weaponId) == "string" then Config.VehicleWeapons[weaponId] else nil
	local projectile: any = if type(weapon) == "table" then weapon.Projectile else nil
	if
		type(projectile) == "table"
		and Validate.finite(projectile.ExplosionDamage)
		and Validate.finite(projectile.ExplosionFullRadius)
		and Validate.finite(projectile.ExplosionEdgeRatio)
	then
		weaponDamage = projectile.ExplosionDamage
		fullRadius = projectile.ExplosionFullRadius
		edgeRatio = projectile.ExplosionEdgeRatio
	end
	-- 폭발 이벤트의 반경이 무기 기준보다 작아도 설정 오류(FullRadius > Radius)로 터지지 않게 맞춘다
	return weaponDamage, math.clamp(fullRadius, 0, radius), math.clamp(edgeRatio, 0, 1)
end

-- 중화기 폭발 → 건설물(ProjectileService.Exploded 구독). Heavy 만(방공 포탄·거치 무기·소총은 무시). 가까운 순 MaxStructuresPerBlast 개,
-- 거리 = 상자까지의 수평 거리 + 높이 구간 밖 수직 거리(3차원 최단 거리)가 반경 이하일 때만. 피해 = 무기 폭발 피해 × 거리 감쇠 × HeavyDamageMultiplier(DestructionService.blastStructure 와 같은 계산)
local function onExploded(
	attacker: Player?,
	position: Vector3,
	radius: number,
	kind: string,
	weaponId: string,
	_hitInstance: Instance?,
	_attackerFaction: string?
)
	if kind ~= KIND_HEAVY or Config.Build.DamageKinds[kind] ~= true then
		ignore(IGNORED_BLAST_KIND) -- 방공 포탄·민간 거치 무기(Explosion)·소총(Bullet)·환경은 건설물을 부수지 않는다
		return
	end
	if next(structures) == nil then
		return
	end
	if not Validate.vector3(position) or not Validate.finite(radius) or radius < 0 then
		ignore(IGNORED_INVALID)
		return
	end
	local blast = Config.Build.Blast
	local reached: { { Id: string, Distance: number } } = {}
	for _, id in SpatialGrid.queryCircle(buildGrid, position.X, position.Z, radius) do
		local record = structures[id]
		if record ~= nil then
			local box = record.Box
			local flat = BuildPlacement.distanceToBox(box, position.X, position.Z)
			local vertical = math.max(box.MinY - position.Y, 0, position.Y - box.MaxY)
			local distance = math.sqrt(flat * flat + vertical * vertical)
			if distance <= radius then
				table.insert(reached, { Id = id, Distance = distance })
			end
		end
	end
	if #reached == 0 then
		return
	end
	table.sort(reached, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return idLess(a.Id, b.Id)
	end)
	local weaponDamage, fullRadius, edgeRatio = blastProfile(weaponId, radius)
	for index, entry in reached do
		if index > blast.MaxStructuresPerBlast then
			break
		end
		local damage = Projectile.explosionDamage(
			{ Radius = radius, FullRadius = fullRadius, EdgeRatio = edgeRatio },
			weaponDamage,
			entry.Distance
		) * blast.HeavyDamageMultiplier
		if damage > 0 then
			BuildService.damageStructure(entry.Id, damage, { Kind = kind, Attacker = attacker, Detail = weaponId })
		end
	end
end

----------------------------------------------------------------------
-- 알림(설치자 + 같은 클랜 온라인 멤버, 수신자별 간격)
----------------------------------------------------------------------

local function notify(record: StructureRecord, now: number)
	local ownerKey = tostring(record.OwnerUserId)
	local owner = Players:GetPlayerByUserId(record.OwnerUserId)
	local memberKeys: { string }? = nil
	local clanService = services.ClanService
	if owner ~= nil and clanService ~= nil then
		local clanId = clanService.getActiveClanId(owner)
		if clanId ~= nil then
			memberKeys = {}
			for _, member in clanService.getOnlineMembers(clanId, true) do
				table.insert(memberKeys :: { string }, tostring(member.UserId))
			end
		end
	end
	local payload = {
		DeviceId = record.Id,
		Kind = record.Kind,
		X = record.Box.X,
		Z = record.Box.Z,
		ServerTime = now,
	}
	for _, key in AlarmTrigger.recipients(ownerKey, memberKeys) do
		local userId = tonumber(key)
		local recipient = if userId ~= nil then Players:GetPlayerByUserId(userId) else nil
		if recipient == nil then
			continue
		end
		local playerRecord = ensurePlayer(recipient)
		if AlarmTrigger.notifyDue(playerRecord.LastNoticeAt, now, Config.Build.Alarm.NotifyMinInterval) then
			playerRecord.LastNoticeAt = now
			counters.AlarmNotices += 1
			Net.fireClient(Names.Remote.BuildAlarm, recipient, table.clone(payload))
		else
			counters.AlarmThrottled += 1
		end
	end
end

----------------------------------------------------------------------
-- 경보 점검(Heartbeat 누적기 하나)
----------------------------------------------------------------------

local function currentDevices(): { AlarmTrigger.Device }
	local list = deviceList
	if list == nil then
		list = {}
		for _, device in devices do
			table.insert(list :: { AlarmTrigger.Device }, device)
		end
		deviceList = list
	end
	return list :: { AlarmTrigger.Device }
end

local function alarmTick()
	local now = serverNow()
	local wantCandidates = deviceCount > 0
	local scan = AlarmScan.collect({
		Players = Players:GetPlayers(),
		FactionOf = function(player: Player): string?
			return factionService.getFaction(player)
		end,
		Last = lastPositions,
		Alarm = Config.Build.Alarm,
		CellSize = Config.Build.Place.GridCellSize,
		WantCandidates = wantCandidates,
	})
	if not wantCandidates then
		return -- 장치가 없으면 직전 위치만 갱신하고 점검을 건너뛴다
	end
	counters.AlarmScans += 1
	local relationService = services.RelationService
	local result = AlarmTrigger.scan(Config.Build, {
		Devices = currentDevices(),
		Candidates = scan.Candidates,
		Query = scan.Query,
		Excluded = function(deviceId: string, candidateKey: string): boolean
			local record = structures[deviceId]
			if record == nil then
				return true
			end
			if tostring(record.OwnerUserId) == candidateKey then
				return true -- 설치자 본인은 발동시키지 않는다
			end
			local candidate = scan.Players[candidateKey]
			if relationService == nil or candidate == nil then
				return false
			end
			local owner = Players:GetPlayerByUserId(record.OwnerUserId)
			return owner ~= nil and relationService.areSameClan(owner, candidate) == true
		end,
		Now = now,
		LastTriggerAt = lastTriggerAt,
		Cooldown = Config.Build.Alarm.DeviceCooldown * cooldownScale(),
	})
	counters.AlarmChecked += result.Checked
	for _, trigger in result.Triggers do
		local record = structures[trigger.DeviceId]
		if record == nil then
			continue
		end
		lastTriggerAt[record.Id] = now
		counters.AlarmTriggers += 1
		local triggeredBy = scan.Players[trigger.CandidateKey]
		verbose("경보 %s %s ← %s", record.Id, record.Kind, if triggeredBy ~= nil then triggeredBy.Name else "?")
		BuildService.Alarmed:Fire(
			record.OwnerUserId,
			record.Id,
			record.Kind,
			Vector3.new(record.Box.X, record.Box.MinY, record.Box.Z),
			triggeredBy
		)
		notify(record, now)
	end
end

local function onHeartbeat(deltaTime: number)
	accumulator += deltaTime
	local interval: number = Config.Build.Alarm.CheckInterval
	if accumulator < interval then
		return
	end
	accumulator %= interval
	alarmTick()
end

----------------------------------------------------------------------
-- 수명 이벤트: 이탈·진영 전환·맵 재생성
----------------------------------------------------------------------

-- 진영 확정·변경·이탈. Switch 이거나 새 진영이 민간인이 아니면 "Faction"(사망은 유지 — CharacterDied 를 구독하지 않는다).
-- Left(FactionService 가 PlayerRemoving 에서 보낸다)는 서버를 나간 것이라 "OwnerLeft" 로 기록한다(PlayerRemoving 연결보다 먼저 오므로 그쪽 정리는 대개 비어 있다).
local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, reason: string)
	if reason == FACTION_LEFT_REASON then
		BuildService.clearOwner(player.UserId, REMOVE_OWNER_LEFT)
	elseif reason == FACTION_SWITCH_REASON or newFaction ~= FACTION_CIVILIAN then
		BuildService.clearOwner(player.UserId, REMOVE_FACTION)
	end
end

local function onPlayerRemoving(player: Player)
	BuildService.clearOwner(player.UserId, REMOVE_OWNER_LEFT)
	players[player] = nil
	lastPositions[player] = nil
end

-- 맵이 (다시) 만들어졌다: 모든 건설물을 "Map" 으로 지우고 정적 자료를 새로 만든다. 맵 생성 실패(false)면 정적 자료도 비운다.
local function onMapReady(ok: any)
	clearAll(REMOVE_MAP)
	if ok == false then
		clearStatic()
	else
		buildStatic(true)
	end
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function BuildService.Init(ctx: Context)
	services = ctx.Services
	factionService = services.FactionService
	spawnService = services.SpawnService
	mapService = services.MapService
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"BuildService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	clearAll(REMOVE_SERVER) -- Init 을 다시 부르면 이전 모델을 치운다
	clearStatic()
	table.clear(lastTriggerAt)
	table.clear(lastPositions)
	accumulator = 0

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다. 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다.
	Net.event(Names.Remote.BuildAlarm)
	Net.onServerInvoke(Names.Remote.BuildGetState, function(player: Player): any?
		return BuildService.getSnapshot(player)
	end)
	Net.onServerInvoke(
		Names.Remote.BuildPlace,
		function(player: Player, kind: any, x: any, z: any, yaw: any): (boolean, string, string?)
			return BuildService.place(player, kind, x, z, yaw)
		end
	)
	Net.onServerInvoke(Names.Remote.BuildRemove, function(player: Player, id: any): (boolean, string)
		return BuildService.remove(player, id)
	end)

	janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	if mapService ~= nil and mapService.Ready ~= nil then
		janitor:Add(mapService.Ready:Connect(onMapReady))
	end
	local monsterService = services.MonsterService
	if monsterService ~= nil and monsterService.Attacked ~= nil then
		janitor:Add(monsterService.Attacked:Connect(onMonsterAttacked))
	end
	local projectileService = services.ProjectileService
	if projectileService ~= nil and projectileService.Exploded ~= nil then
		janitor:Add(projectileService.Exploded:Connect(onExploded))
	end
	janitor:Add(Players.PlayerAdded:Connect(ensurePlayer))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 기록을 만든다
	for _, player in Players:GetPlayers() do
		ensurePlayer(player)
	end
end

-- 맵이 이미 준비돼 있으면 지금 정적 자료를 만든다(아니면 MapService.Ready 가 부른다). 멱등.
function BuildService.Start(_ctx: Context?)
	if mapService ~= nil and type(mapService.isReady) == "function" and mapService.isReady() == true then
		buildStatic(false)
	end
end

return BuildService
