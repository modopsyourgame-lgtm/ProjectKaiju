--!strict
-- [서버 서비스 · Priority 73] FlightService: 항공형 괴수의 비행·착륙 허가와 속도·고도 점검. 계약: docs/stages/stage-5b.md §3.6, 결정 D-123~D-125.
--
-- 이 파일은 얇은 연결부다. 규칙(토글 판정·속도 한도·점검·강제 착륙 상태)은 순수 모듈 Logic/Flight 가 하고,
-- 여기서는 Roblox 사건(Monster.ToggleFlight 리모트·SpawnService/FactionService 시그널·Heartbeat) ↔ 규칙 호출 + 결과 적용(Attribute·루트 되돌림·시그널·로그)만 한다.
--
-- 서버 권한: 서버가 믿는 것은 "허가 비트"(Character Attribute MonsterFlying)뿐이다. 이동 자체는 클라이언트 물리(네트워크 소유권)라서 서버의 유일한 방어는
-- CheckInterval 마다 하는 속도·고도 점검이다. 클라이언트가 보낸 값은 토글 요청 한 가지(인자 없음)뿐이고, 허가 조건·속도·고도는 전부 서버 상태로 판단한다.
-- 비행 허가는 이 서비스만 바꾼다(Attr.MonsterFlying 직접 쓰기 금지, 다른 서비스는 forceLand 를 쓴다).
--
-- 이륙 때 Attribute 를 쓰는 순서: MonsterFlightSpeed → MonsterFlightBaseY → MonsterFlying(클라이언트가 세 값을 함께 본다).
-- 서비스끼리 require 하지 않고 ctx.Services 로 쓴다(FactionService·MonsterService 필수, SpawnService·MapService 는 없으면 건너뛴다).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local HabitatsData = require(Shared:WaitForChild("Data"):WaitForChild("Habitats"))
local Flight = require(Shared:WaitForChild("Logic"):WaitForChild("Flight"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 플레이어마다 하나(접속 동안). Flight = 순수 상태(비행 여부·마지막 전환·잠금), Check = 비행 중일 때만 있는 점검 상태, BaseY = 이륙 때 쓴 고도 기준 높이
type Record = {
	Flight: Flight.State,
	Check: Flight.Check?,
	BaseY: number?,
}

type Counters = {
	Toggles: number,
	Checks: number,
	Rejected: { [string]: number },
	Forced: { [string]: number },
}

local FlightService = {}
FlightService.Name = "FlightService"
FlightService.Priority = 73

-- 비행 상태가 바뀔 때(이륙·착륙·강제 착륙·정리). 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   :Connect(function(player: Player, flying: boolean, reason: string) end)
--   reason: "Toggle" | "Speed" | "Altitude" | "Invalid" | "Died" | "Respawn" | "Faction" | "Left" | "Server"
FlightService.FlightChanged = Signal.new()

local FACTION_MONSTER: string = Names.Faction.Monster
local PHASE_ALIVE = "Alive"
local ROOT_PART = "HumanoidRootPart"
local LOG_TAG = "Flight"
local REASON_TOGGLE = "Toggle"
local REASON_DIED = "Died"
local REASON_RESPAWN = "Respawn"
local REASON_FACTION = "Faction"
local REASON_LEFT = "Left"
local REASON_SERVER = "Server"

local records: { [Player]: Record } = {}
local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local elapsed = 0
local counters: Counters = { Toggles = 0, Checks = 0, Rejected = {}, Forced = {} }

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local factionService: any = nil
local monsterService: any = nil
local spawnService: any = nil
local mapService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Flight.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function toVec(vector: Vector3): Flight.Vec3
	return { x = vector.X, y = vector.Y, z = vector.Z }
end

local function rootOf(character: Model): BasePart?
	local root = character:FindFirstChild(ROOT_PART)
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return character.PrimaryPart
end

local function ensureRecord(player: Player): Record
	local record = records[player]
	if record == nil then
		record = { Flight = Flight.newState(), Check = nil, BaseY = nil }
		records[player] = record
	end
	return record
end

local function bump(map: { [string]: number }, key: string)
	map[key] = (map[key] or 0) + 1
end

-- 비행 중이었다면 끝낸다(Attribute·Check·BaseY 초기화, FlightChanged 발화). character 를 주면 그 Model 의 MonsterFlying 을 false 로 쓴다.
-- resetState = true 면 비행 상태 전체(쿨다운·잠금)를 새로 만든다(사망·재스폰·진영 전환·퇴장). 돌려주는 값: 비행 중이었는가
local function stopFlying(
	player: Player,
	record: Record,
	reason: string,
	character: Model?,
	resetState: boolean
): boolean
	local wasFlying = record.Flight.Flying
	if resetState then
		record.Flight = Flight.newState()
	elseif wasFlying then
		record.Flight = {
			Flying = false,
			LastToggleAt = record.Flight.LastToggleAt,
			LockedUntil = record.Flight.LockedUntil,
		}
	end
	record.Check = nil
	record.BaseY = nil
	if not wasFlying then
		return false
	end
	if character ~= nil and character:GetAttribute(Names.Attr.MonsterFlying) ~= false then
		character:SetAttribute(Names.Attr.MonsterFlying, false)
	end
	verbose("%s 비행 종료(%s)", player.Name, reason)
	FlightService.FlightChanged:Fire(player, false, reason)
	return true
end

----------------------------------------------------------------------
-- Monster.ToggleFlight
----------------------------------------------------------------------

local function reject(code: string)
	bump(counters.Rejected, code)
end

-- 서버 상태에서 토글 판정 입력을 만든다(클라이언트가 준 값은 없다)
local function buildToggleInput(player: Player, character: Model?, humanoid: Humanoid?, now: number): Flight.ToggleInput
	local hasBody = character ~= nil and monsterService.getMonsterId(player) ~= nil
	local alive = humanoid ~= nil and humanoid.Health > 0
	if spawnService ~= nil and spawnService.getPhase(player) ~= PHASE_ALIVE then
		alive = false
	end
	local canFly = false
	if character ~= nil then
		local habitat = character:GetAttribute(Names.Attr.MonsterHabitat)
		local info = if type(habitat) == "string" then HabitatsData.Info[habitat] else nil
		canFly = info ~= nil and info.CanFly == true
	end
	return {
		HasBody = hasBody,
		Faction = factionService.getFaction(player),
		MonsterFaction = FACTION_MONSTER,
		Alive = alive,
		SpawnHeld = spawnService ~= nil and spawnService.isSpawnHeld() == true,
		CanFly = canFly,
		Now = now,
	}
end

-- 이륙 때 고도 기준 높이: 맵 계획이 있으면 "이륙 자리의 지면 월드 높이"(MapService.getGroundYAt, 높이 지형 D-377), 없으면 이륙 순간 루트 높이.
-- 지면은 평평하지 않다: 서쪽 산지(150~270)·고지 기지(176)에서 이륙하는 괴수의 고도(= 루트 Y - 기준)·최대 고도 한계(MaxAltitude)는 그 자리 지면 대비여야 한다.
-- 평지 기준(planeBase = true)은 가장 낮은 평지 GroundY 를 쓴다: 베일(Mech_Veil_T1)은 기준 높이가 비행 "바닥"(이보다 내려가지 못한다)이라서
-- 산에서 이륙한 베일이 평야·도시로 내려오지 못하는 일이 없게 한다(이륙 자리 높이를 바닥으로 삼으면 갇힌다).
local function baseYFor(root: BasePart, planeBase: boolean): number
	if mapService ~= nil and mapService.isReady() == true then
		local plan = mapService.getPlan()
		if plan ~= nil then
			if planeBase then
				return plan.GroundY
			end
			local position = root.Position
			return mapService.getGroundYAt(position.X, position.Z)
		end
	end
	return root.Position.Y
end

-- 이 함수 전체가 yield 없는 하나의 동기 구간이다(판정 → 확정).
local function onToggle(player: Player, automatic: boolean?)
	local cfg = Config.Monster.Flight
	local record = records[player]
	local character = player.Character
	if record == nil or player.Parent ~= Players or character == nil then
		reject(Flight.Code.NoBody)
		return
	end
	local veil = character:GetAttribute(Names.Attr.MonsterId) == "Mech_Veil_T1"
	if character:GetAttribute(Names.Attr.KaijuMotionLocked) or (veil and not automatic) then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = rootOf(character)
	local now = serverNow()

	local code, nextState = Flight.tryToggle(cfg, record.Flight, buildToggleInput(player, character, humanoid, now))
	if code ~= Flight.Code.Ok then
		reject(code)
		return
	end

	if nextState.Flying then
		-- 이륙: 능력치·루트가 있어야 한다(몸이 있다고 했어도 한 번 더 확인)
		local stats = monsterService.getStats(player)
		if stats == nil or root == nil then
			reject(Flight.Code.NoBody)
			return
		end
		local limits = Flight.limits(cfg, stats.WalkSpeed)
		local baseY = baseYFor(root, veil)
		if veil then
			local geometry = monsterService.getBodyGeometry(player)
			baseY += (if geometry then geometry.SpawnLift else 0) + Config.KaijuAbilities.VeilClearance
		end
		record.Flight = nextState
		record.BaseY = baseY
		record.Check = Flight.newCheck(toVec(root.Position), now)
		-- 클라이언트가 세 값을 함께 보도록 비행 비트를 맨 마지막에 쓴다
		character:SetAttribute(Names.Attr.MonsterFlightSpeed, limits.Horizontal)
		character:SetAttribute(Names.Attr.MonsterFlightBaseY, baseY)
		character:SetAttribute(Names.Attr.MonsterFlying, true)
	else
		-- 착륙
		record.Flight = nextState
		record.Check = nil
		record.BaseY = nil
		character:SetAttribute(Names.Attr.MonsterFlying, false)
	end
	counters.Toggles += 1
	verbose("%s %s", player.Name, if nextState.Flying then "이륙" else "착륙")
	FlightService.FlightChanged:Fire(player, nextState.Flying, REASON_TOGGLE)
end

local function validateToggle(...: any): boolean
	return select("#", ...) == 0
end

----------------------------------------------------------------------
-- 속도·고도 점검(Heartbeat 한 곳)
----------------------------------------------------------------------

-- 강제 착륙: 마지막 정상 위치로 되돌리고(회전 유지) 속도를 0 으로, 이륙을 잠근다
local function forceLandAt(
	player: Player,
	record: Record,
	character: Model,
	root: BasePart,
	verdict: Flight.Verdict,
	now: number
)
	local reason = verdict.Reason or REASON_SERVER
	local returnTo = verdict.ReturnTo
	record.Flight = Flight.forceLand(Config.Monster.Flight, record.Flight, now)
	record.Check = nil
	record.BaseY = nil
	character:SetAttribute(Names.Attr.MonsterFlying, false)
	if returnTo ~= nil then
		local target = CFrame.new(Vector3.new(returnTo.x, returnTo.y, returnTo.z))
		-- 회전은 유지한다. 위치가 유한하지 않은(Invalid) 루트의 회전은 믿을 수 없으니 이때만 회전 없이 되돌린다
		if reason == Flight.Reason.Invalid then
			root.CFrame = target
		else
			root.CFrame = target * root.CFrame.Rotation
		end
	end
	root.AssemblyLinearVelocity = Vector3.zero
	bump(counters.Forced, reason)
	Log.warn(
		LOG_TAG,
		"%s 강제 착륙(%s): 속도 %.1f studs/초, 고도 %s, 연속 위반 %d",
		player.Name,
		reason,
		verdict.Speed,
		if verdict.Altitude ~= nil then string.format("%.1f", verdict.Altitude) else "?",
		verdict.Violations
	)
	FlightService.FlightChanged:Fire(player, false, reason)
end

local function checkPlayer(player: Player, record: Record, now: number)
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local root = if character ~= nil then rootOf(character) else nil
	local stats = monsterService.getStats(player)
	if
		character == nil
		or character.Parent == nil
		or humanoid == nil
		or humanoid.Health <= 0
		or root == nil
		or stats == nil
	then
		-- 몸이 사라졌거나 죽었다
		stopFlying(player, record, REASON_DIED, character, true)
		return
	end
	local check = record.Check
	if check == nil then
		-- 비행 중인데 점검 상태가 없다(일어나면 안 되는 상태): 지금 위치로 다시 시작한다
		record.Check = Flight.newCheck(toVec(root.Position), now)
		return
	end
	if
		character:GetAttribute(Names.Attr.MonsterId) == "Mech_Veil_T1"
		and record.BaseY
		and root.Position.Y < record.BaseY
	then
		root.CFrame += Vector3.yAxis * (record.BaseY - root.Position.Y)
		root.AssemblyLinearVelocity = Vector3.new(root.AssemblyLinearVelocity.X, 0, root.AssemblyLinearVelocity.Z)
	end

	counters.Checks += 1
	local nextCheck, verdict = Flight.checkStep(Config.Monster.Flight, check, {
		Position = toVec(root.Position),
		Now = now,
		WalkSpeed = stats.WalkSpeed,
		BaseY = record.BaseY,
	})
	if verdict.ForceLand then
		forceLandAt(player, record, character, root, verdict, now)
		if character:GetAttribute(Names.Attr.MonsterId) == "Mech_Veil_T1" and root.Parent then
			record.Flight = Flight.newState()
			onToggle(player, true)
		end
		return
	end
	record.Check = nextCheck
	verbose(
		"%s 점검 정상: 속도 %.1f 고도 %s 위반 %d",
		player.Name,
		verdict.Speed,
		if verdict.Altitude ~= nil then string.format("%.1f", verdict.Altitude) else "?",
		verdict.Violations
	)
end

local function onHeartbeat(deltaTime: number)
	elapsed += deltaTime
	if elapsed < Config.Monster.Flight.CheckInterval then
		return
	end
	elapsed = 0
	local now = serverNow()
	for player, record in records do
		if record.Flight.Flying then
			checkPlayer(player, record, now)
		end
	end
end

----------------------------------------------------------------------
-- 정리
----------------------------------------------------------------------

local function onCharacterDied(player: Player, character: Model, _faction: string?)
	local record = records[player]
	if record == nil then
		return
	end
	stopFlying(player, record, REASON_DIED, character, true)
end

local function onCharacterSpawned(player: Player, _character: Model, _faction: string?)
	local record = records[player]
	if record == nil then
		return
	end
	-- 새 캐릭터에는 MonsterFlying Attribute 가 없다(nil = false). 이전에 비행 중이었을 때만 알린다
	stopFlying(player, record, REASON_RESPAWN, nil, true)
	if _character:GetAttribute(Names.Attr.MonsterId) == "Mech_Veil_T1" then
		task.defer(function()
			if player.Character == _character then
				onToggle(player, true)
			end
		end)
	end
end

local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, reason: string)
	local record = records[player]
	if record == nil then
		return
	end
	local why = if newFaction == nil or reason == REASON_LEFT then REASON_LEFT else REASON_FACTION
	stopFlying(player, record, why, player.Character, true)
end

local function onPlayerRemoving(player: Player)
	local record = records[player]
	if record == nil then
		return
	end
	records[player] = nil
	stopFlying(player, record, REASON_LEFT, player.Character, true)
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

function FlightService.isFlying(player: Player): boolean
	local record = records[player]
	return record ~= nil and record.Flight.Flying
end

-- 서버 코드용 강제 착륙(비행 중이었으면 true). 위치 되돌림·이륙 잠금 없음. reason 기본 "Server"
function FlightService.forceLand(player: Player, reason: string?): boolean
	local record = records[player]
	if record == nil or not record.Flight.Flying then
		return false
	end
	return stopFlying(player, record, reason or REASON_SERVER, player.Character, false)
end

-- 진단 카운터(복사본, 13단계 입력). Rejected 키 = Flight.Code(Ok 제외), Forced 키 = Flight.Reason
function FlightService.getCounters(): Counters
	return {
		Toggles = counters.Toggles,
		Checks = counters.Checks,
		Rejected = table.clone(counters.Rejected),
		Forced = table.clone(counters.Forced),
	}
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function FlightService.Init(ctx: Context)
	local services = ctx.Services
	factionService = services.FactionService
	monsterService = services.MonsterService
	spawnService = services.SpawnService
	mapService = services.MapService
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"FlightService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	assert(
		monsterService ~= nil and type(monsterService.getStats) == "function",
		"FlightService: MonsterService 가 필요하다(Priority 70 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	elapsed = 0

	-- 클라이언트 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다
	janitor:Add(Net.onServerEvent(Names.Remote.MonsterToggleFlight, onToggle, validateToggle))
	janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	if spawnService ~= nil then
		janitor:Add(spawnService.CharacterDied:Connect(onCharacterDied))
		janitor:Add(spawnService.CharacterSpawned:Connect(onCharacterSpawned))
	end
	janitor:Add(Players.PlayerAdded:Connect(ensureRecord))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 record 를 만든다
	for _, player in Players:GetPlayers() do
		ensureRecord(player)
	end
end

return FlightService
