--!strict
-- [서버 서비스 · Priority 72] DetectionService: 감지 공유(괴수 감지 범위 안의 인간 → 모든 괴수 화면의 빨간 Highlight 대상). 계약: docs/stages/stage-5b.md §3.5, 결정 D-120·D-121.
--
-- 이 파일은 얇은 연결부다. 규칙(범위·배율·유지 시간·변경 감지·전송 시점·수신자 거르기·차량 해석)은 순수 모듈 Logic/Detection 이 하고,
-- 여기서는 Roblox 사실(플레이어·캐릭터·Humanoid.SeatPart·태그·Attribute) ↔ 순수 규칙 호출 + 결과 적용(상태·시그널·리모트 전송)만 한다.
-- 표시(Highlight)는 클라이언트(DetectionController)가 한다. 서버는 "무엇이 감지됐는가"와 "누구에게 알리는가"만 정한다.
--
-- 서버 권한: 감지 집합은 서버가 계산한다. 클라이언트가 보내는 값은 없다. 전송 수신자는 괴수 진영뿐이다("인간 화면에는 보이지 않는다").
-- 수신자는 만들 때와 전송 직전에 각각 최신 진영을 다시 읽어 Detection.recipients 로 두 번 거른다. 개별 전송(새 괴수)도 보내기 직전에 진영을 확인한다.
--
-- 한 틱(Heartbeat 한 곳, Config.Detection.TickInterval 누적기, 동기 구간):
--   1) Players:GetPlayers() 한 번 → 2) Sources(살아 있는 괴수 몸) → 3) Subjects(적 진영 인간·차량 해석·더미) → 4) Detection.step → targets·시그널 → 5) 전송
-- 서비스끼리 require 하지 않고 ctx.Services 로 쓴다(FactionService·RelationService 필수, MonsterService·SpawnService 는 없으면 건너뛴다).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Detection = require(Shared:WaitForChild("Logic"):WaitForChild("Detection"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 감지 대상 한 칸(Changed·getDetected 의 원소). Id = 감지 Key, Instance = 차량 Model 또는 캐릭터/더미 Model
export type Target = { Id: string, Instance: Instance, IsVehicle: boolean }

type TargetInfo = { Instance: Instance, IsVehicle: boolean }

type Counters = {
	Ticks: number,
	Sends: number,
	Resends: number,
	LastSources: number,
	LastSubjects: number,
	LastActive: number,
}

local DetectionService = {}
DetectionService.Name = "DetectionService"
DetectionService.Priority = 72

-- 감지 집합이 바뀔 때(전송과 무관, 틱 안에서 상태가 확정된 뒤). 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   :Connect(function(targets: { Target }) end)   Id 사전순 복사본
DetectionService.Changed = Signal.new()

local FACTION_MONSTER: string = Names.Faction.Monster
local ROOT_PART = "HumanoidRootPart"
local LOG_TAG = "Detection"
local KEY_PLAYER = "P" -- 걸어 다니는 인간 Key 접두사("P" .. UserId)
local KEY_VEHICLE = "V" -- 차량 Key 접두사("V<n>")
local KEY_DUMMY = "D" -- 더미 Key 접두사("D<n>")

local state: Detection.State = Detection.newState()
local targets: { [string]: TargetInfo } = {} -- Active 키 → 최신 Instance
local seq = 0 -- Detection.State 전송 번호(서버 전역 단조)
local keys: { [Instance]: string } = setmetatable({}, { __mode = "k" }) :: any -- 차량·더미 Instance → Key(같은 Instance 는 같은 Key)
local nextKeyNumber = 0
local elapsed = 0
local counters: Counters = { Ticks = 0, Sends = 0, Resends = 0, LastSources = 0, LastSubjects = 0, LastActive = 0 }

local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local factionService: any = nil
local relationService: any = nil
local monsterService: any = nil -- 없을 수 있다(그러면 감지하는 괴수도 없다)

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Detection.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

-- 차량·더미 Instance 의 Key("V<n>" / "D<n>"). 처음 보는 Instance 에 증가 번호를 준다
local function keyOf(instance: Instance, prefix: string): string
	local existing = keys[instance]
	if existing ~= nil then
		return existing
	end
	nextKeyNumber += 1
	local key = prefix .. tostring(nextKeyNumber)
	keys[instance] = key
	return key
end

local function rootOf(model: Model): BasePart?
	local root = model:FindFirstChild(ROOT_PART)
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return model.PrimaryPart
end

local function toVec(vector: Vector3): Detection.Vec3
	return { x = vector.X, y = vector.Y, z = vector.Z }
end

local function factionOf(player: Player): string?
	return factionService.getFaction(player)
end

-- 좌석에서 바깥으로 올라가는 조상 Model 사슬(가까운 것부터, workspace 직전까지)에서 Tag.Vehicle 첫 Model. 없으면 nil
local function vehicleOf(seatPart: BasePart): Model?
	local chain: { Detection.Ancestor } = {}
	local current: Instance? = seatPart.Parent
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") then
			table.insert(chain, { Id = current, Tagged = CollectionService:HasTag(current, Names.Tag.Vehicle) })
		end
		current = current.Parent
	end
	return Detection.firstTagged(chain)
end

-- 감지하는 괴수 한 마리(살아 있는 몸). 루트가 없으면 nil
local function collectSource(player: Player, sources: { Detection.Source })
	local character = player.Character
	if character == nil or character:GetAttribute(Names.Attr.KaijuDisguised) then
		return
	end
	local root = rootOf(character)
	if root == nil then
		return
	end
	table.insert(sources, {
		Position = toVec(root.Position),
		Range = character:GetAttribute(Names.Attr.DetectionRange),
	})
end

-- 감지될 수 있는 인간 한 명. 살아 있고 루트가 있어야 한다. 차량에 앉았으면 차량이 대상(같은 차량의 탑승자는 같은 Key 의 Subject 여러 개)
local function collectHuman(player: Player, subjects: { Detection.Subject }, latest: { [string]: TargetInfo })
	local character = player.Character
	if character == nil or character:GetAttribute(Names.Attr.KaijuDisguised) then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return
	end
	local root = rootOf(character)
	if root == nil then
		return
	end

	local seatPart = humanoid.SeatPart
	local vehicle = if seatPart ~= nil then vehicleOf(seatPart) else nil
	local key: string
	local instance: Model
	if vehicle ~= nil then
		key = keyOf(vehicle, KEY_VEHICLE)
		instance = vehicle
	else
		key = KEY_PLAYER .. tostring(player.UserId)
		instance = character
	end
	table.insert(subjects, {
		Key = key,
		Position = toVec(root.Position),
		Scale = instance:GetAttribute(Names.Attr.DetectionScale), -- 차량이면 차량 Model, 아니면 캐릭터(10단계 반사판이 서버에서 설정)
	})
	latest[key] = { Instance = instance, IsVehicle = vehicle ~= nil }
end

-- Studio 확인용 전투 더미(Debug.Detection.IncludeDummies). 모든 진영의 적이고 배율은 1
local function collectDummies(subjects: { Detection.Subject }, latest: { [string]: TargetInfo })
	for _, instance in CollectionService:GetTagged(Names.Tag.CombatDummy) do
		if not instance:IsA("Model") then
			continue
		end
		local humanoid = instance:FindFirstChildOfClass("Humanoid")
		local root = rootOf(instance)
		if humanoid == nil or humanoid.Health <= 0 or root == nil then
			continue
		end
		local key = keyOf(instance, KEY_DUMMY)
		table.insert(subjects, { Key = key, Position = toVec(root.Position), Scale = 1 })
		latest[key] = { Instance = instance, IsVehicle = false }
	end
end

-- 지금 감지 집합(Active 순서 = Id 사전순)
local function buildTargets(): { Target }
	local list: { Target } = {}
	for _, key in state.Active do
		local info = targets[key]
		if info ~= nil then
			table.insert(list, { Id = key, Instance = info.Instance, IsVehicle = info.IsVehicle })
		end
	end
	return list
end

-- 수신자 한 번 거르기: 최신 진영을 읽어 괴수 진영만 남긴다(인간·진영 없음은 절대 안 들어간다)
local function monsterRecipients(players: { Player }): { Player }
	local entries: { Detection.Recipient } = {}
	for _, player in players do
		table.insert(entries, { Id = player, Faction = factionOf(player) })
	end
	return Detection.recipients(entries, FACTION_MONSTER)
end

-- 같은 페이로드를 수신자에게 보낸다. 전송 직전에 한 번 더 진영을 읽어 거른다. 돌려주는 값: 실제로 보냈는가
local function transmit(candidates: { Player }, list: { Target }): boolean
	local recipients = monsterRecipients(candidates)
	if #recipients == 0 then
		return false
	end
	seq += 1
	Net.fireClients(Names.Remote.DetectionState, recipients, { Seq = seq, Targets = list })
	return true
end

-- 새 괴수 한 명에게 지금 전체를 즉시 한 번(전역 Seq 증가). 진영을 다시 확인하고 괴수가 아니면 보내지 않는다
local function sendTo(player: Player)
	if player.Parent ~= Players then
		return
	end
	if transmit({ player }, buildTargets()) then
		counters.Sends += 1
		verbose("%s 에게 감지 목록 즉시 전송(Seq %d, 대상 %d)", player.Name, seq, #state.Active)
	end
end

-- 5) 전송: 변경 시(SendInterval 이상 간격) 또는 대상이 있으면 ResendInterval 마다. 수신자가 0 명이면 보내지 않고 기록도 하지 않는다
local function broadcastIfDue(now: number, players: { Player })
	local cfg = Config.Detection
	if not Detection.dueToSend(cfg, state, now) then
		return
	end
	local resend = state.Version == state.SentVersion
	local candidates = monsterRecipients(players)
	if #candidates == 0 then
		return
	end
	if not transmit(candidates, buildTargets()) then
		return
	end
	state = Detection.markSent(state, now)
	if resend then
		counters.Resends += 1
	else
		counters.Sends += 1
	end
	verbose("감지 목록 전송(Seq %d, 대상 %d, %s)", seq, #state.Active, if resend then "재전송" else "변경")
end

local function runTick()
	local now = serverNow()
	counters.Ticks += 1

	-- 1) 플레이어 한 번 읽기
	local players = Players:GetPlayers()
	local sources: { Detection.Source } = {}
	local subjects: { Detection.Subject } = {}
	local latest: { [string]: TargetInfo } = {}
	for _, player in players do
		local faction = factionOf(player)
		if faction == nil then
			continue
		end
		if faction == FACTION_MONSTER then
			-- 2) Sources: 살아 있는 괴수 몸
			if monsterService ~= nil and monsterService.getMonsterId(player) ~= nil then
				collectSource(player, sources)
			end
		elseif relationService.isEnemyFaction(FACTION_MONSTER, faction) then
			-- 3) Subjects: 괴수의 적 진영 인간
			collectHuman(player, subjects, latest)
		end
	end
	if Config.Debug.Detection.IncludeDummies then
		collectDummies(subjects, latest)
	end
	counters.LastSources = #sources
	counters.LastSubjects = #subjects

	-- 4) 감지 갱신 → targets → 시그널
	local nextState, result = Detection.step(Config.Detection, state, now, sources, subjects)
	state = nextState
	local nextTargets: { [string]: TargetInfo } = {}
	for _, key in result.Active do
		nextTargets[key] = latest[key]
	end
	targets = nextTargets
	counters.LastActive = #result.Active
	if result.Changed then
		verbose("감지 집합 변화: +%d -%d (대상 %d)", #result.Added, #result.Removed, #result.Active)
		DetectionService.Changed:Fire(buildTargets())
	end

	-- 5) 전송(Changed 핸들러가 진영을 바꿨을 수 있으니 진영은 여기서 다시 읽는다)
	broadcastIfDue(now, players)
end

local function onHeartbeat(deltaTime: number)
	elapsed += deltaTime
	if elapsed < Config.Detection.TickInterval then
		return
	end
	elapsed = 0
	runTick()
end

local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, _reason: string)
	if newFaction == FACTION_MONSTER then
		sendTo(player)
	end
end

local function onCharacterSpawned(player: Player, _character: Model, faction: string?)
	if faction == FACTION_MONSTER then
		sendTo(player)
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 지금 감지 집합(복사본, Id 사전순)
function DetectionService.getDetected(): { Target }
	return buildTargets()
end

-- 그 Model(차량 또는 캐릭터)이 지금 감지 집합에 있는가
function DetectionService.isDetected(instance: Instance?): boolean
	if instance == nil then
		return false
	end
	for _, info in targets do
		if info.Instance == instance then
			return true
		end
	end
	return false
end

-- 진단 카운터(복사본, 13단계 입력). Sends = 변경·새 괴수로 보낸 전송 수, Resends = 변경 없이 ResendInterval 로 다시 보낸 수
function DetectionService.getCounters(): Counters
	return table.clone(counters)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function DetectionService.Init(ctx: Context)
	local services = ctx.Services
	factionService = services.FactionService
	relationService = services.RelationService
	monsterService = services.MonsterService
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"DetectionService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	assert(
		relationService ~= nil and type(relationService.isEnemyFaction) == "function",
		"DetectionService: RelationService 가 필요하다(Priority 25 가 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	elapsed = 0

	-- 클라이언트가 WaitForChild 로 기다리는 이벤트는 첫 전송 전에 미리 만들어 둔다
	Net.event(Names.Remote.DetectionState)

	janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	local spawnService = services.SpawnService
	if spawnService ~= nil and spawnService.CharacterSpawned ~= nil then
		janitor:Add(spawnService.CharacterSpawned:Connect(onCharacterSpawned))
	end
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
end

return DetectionService
