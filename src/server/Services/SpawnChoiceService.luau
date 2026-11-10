--!strict
-- [서버 서비스 · Priority 79] SpawnChoiceService: 군인의 부활 위치 선택('기지(자동)' 또는 아군 항공모함 갑판)의 상태·검증·폴백·갑판 부활 위치·리모트.
-- 계약: docs/stages/stage-7b.md §3.5·§6·§7, 결정 D-192~D-195.
--
-- 이 파일은 얇은 연결부다. 규칙(선택 검증·목록·폴백·알림 사유)은 순수 모듈 Logic/SpawnChoice 가, 갑판 부활 지점 계산(월드 좌표·사용 중 지점 피하기·순환)은 Logic/CarrierDeck 가 한다.
-- 여기서는 Roblox 사건(Spawn.GetChoices/SetChoice 리모트·SpawnService 의 스폰 위치 오버라이드 호출·FactionChanged·PlayerRemoving·VehicleService.Despawned/Destroyed) ↔ 규칙 호출 + 결과 적용(상태·알림)만 한다.
--
-- [핵심 불변식]
--   - 선택은 서버가 확정한다. 클라이언트가 보내는 것은 항모 식별자 문자열(또는 nil = 기지)뿐이고, 식별자는 서버의 항모 목록(VehicleService.getCarriers)과 대조한다. 응답·부활 위치에 클라이언트 값이 들어가지 않는다.
--   - 선택 가능 = 군대(Military) 진영이 살아 있는 아군 항모를 고른 경우(소유자 무관 — 사양 "모든 군인"). 사망·부활 대기 중에도 다음 부활 위치를 고를 수 있다.
--   - 폴백: 부활 시점에 선택한 항모가 없어졌거나 죽었으면 오류 없이 선택을 지우고 기지(기존 스폰 흐름)로 보낸다. 항모가 사라지는 순간(Despawned/Destroyed)에도 같은 정리를 한다. 진영 전환·이탈이면 지운다.
--   - 선택은 접속 동안만 메모리에 있다(프로필 저장 없음). 이 서비스는 Heartbeat 연결이 없다(이벤트·오버라이드 호출만).
--   - 서비스끼리 require 하지 않는다(ctx.Services). 리모트 핸들러·오버라이드는 한 동기 구간이다(yield 없음).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("Data"):WaitForChild("Vehicles"))
local Logic = Shared:WaitForChild("Logic")
local CarrierDeck = require(Logic:WaitForChild("CarrierDeck"))
local SpawnChoice = require(Logic:WaitForChild("SpawnChoice"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Counters = {
	Sets: number,
	SetRejected: number,
	Fallbacks: number, -- 선택한 항모가 사라져(CarrierGone) 서버가 선택을 지운 횟수
	DeckSpawns: number, -- 갑판 부활 위치를 돌려준 횟수
}

local LOG_TAG = "SpawnChoice"
local ROOT_PART = "HumanoidRootPart"
local FACTION_MILITARY: string = Names.Faction.Military
local CODE = SpawnChoice.Code
local REASON = SpawnChoice.Reason

local SpawnChoiceService = {}
SpawnChoiceService.Name = "SpawnChoiceService"
SpawnChoiceService.Priority = 79

local choices: { [Player]: string } = {} -- 플레이어 → 고른 항모 식별자(없으면 기지). 접속 동안만
local cursors: { [string]: number } = {} -- 항모 식별자 → 갑판 부활 지점 순환 커서(CarrierDeck.pickSpawnIndex 의 nextCursor)
local seq = 0 -- 응답·알림 번호(늘어나기만 한다: 클라이언트 SpawnChoiceUiState.acceptSnapshot 이 더 큰 번호만 받는다)
local janitor = Janitor.new() -- 서비스 수명 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local counters: Counters = { Sets = 0, SetRejected = 0, Fallbacks = 0, DeckSpawns = 0 }

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local factionService: any = nil
local spawnService: any = nil
local vehicleService: any = nil

local function verbose(fmt: string, ...: any)
	if Config.Debug.Carrier.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function nextSeq(): number
	seq += 1
	return seq
end

local function factionOf(player: Player): string?
	if factionService == nil then
		return nil
	end
	return factionService.getFaction(player)
end

local function isMilitary(player: Player): boolean
	return player.Parent == Players and factionOf(player) == FACTION_MILITARY
end

-- 서버가 아는 항모 목록(SpawnChoice.CarrierEntry): 살아 있는 항모만(VehicleService.getCarriers), 생성 순서. OwnerName = 접속 중인 소유자의 DisplayName(없으면 nil)
local function carrierEntries(): { SpawnChoice.CarrierEntry }
	local entries: { SpawnChoice.CarrierEntry } = {}
	if vehicleService == nil then
		return entries
	end
	for _, info in vehicleService.getCarriers() do
		local ownerName: string? = nil
		if info.OwnerUserId ~= nil then
			local owner = Players:GetPlayerByUserId(info.OwnerUserId)
			if owner ~= nil then
				local displayName: any = (owner :: any).DisplayName
				if type(displayName) == "string" and displayName ~= "" then
					ownerName = displayName
				end
			end
		end
		table.insert(entries, {
			Id = info.Id,
			Faction = info.Faction,
			Alive = true,
			OwnerUserId = info.OwnerUserId,
			OwnerName = ownerName,
			Speed = info.Speed,
		})
	end
	return entries
end

-- 이 플레이어의 지금 선택(살아 있는 아군 항모를 가리킬 때만). 지우지 않는다(조회용)
local function currentOf(player: Player, carriers: { SpawnChoice.CarrierEntry }): string?
	local effective = SpawnChoice.resolve(choices[player], carriers, FACTION_MILITARY)
	return effective
end

-- 서버가 선택을 지운다. 선택이 있었고 알림 사유가 켜져 있으면 그 플레이어에게만 알린다(Spawn.ChoiceChanged)
local function clearChoice(player: Player, reason: string)
	if choices[player] == nil then
		return
	end
	choices[player] = nil
	if reason == REASON.CarrierGone then
		counters.Fallbacks += 1 -- 선택한 항모가 사라져 기지로 되돌린 횟수(이벤트 때든 부활 때든 선택을 지운 한 번만 센다)
	end
	verbose("%s 스폰 선택을 지웠다(%s)", player.Name, reason)
	if SpawnChoice.shouldNotify(Config.Carrier, reason) and player.Parent == Players then
		Net.fireClient(Names.Remote.SpawnChoiceChanged, player, { Seq = nextSeq(), Current = nil, Reason = reason })
	end
end

----------------------------------------------------------------------
-- 갑판 부활 위치(SpawnService 오버라이드)
----------------------------------------------------------------------

-- 다른 접속자 캐릭터 루트(살아 있는 Humanoid)의 월드 위치들: 갑판 부활 지점이 이미 사람으로 차 있는지 보는 데 쓴다
local function otherCharacterPositions(player: Player): { CarrierDeck.Vec3 }
	local positions: { CarrierDeck.Vec3 } = {}
	for _, other in Players:GetPlayers() do
		if other ~= player then
			local character = other.Character
			local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
			if character ~= nil and humanoid ~= nil and humanoid.Health > 0 then
				local root = character:FindFirstChild(ROOT_PART)
				if root == nil or not root:IsA("BasePart") then
					root = character.PrimaryPart
				end
				if root ~= nil and root:IsA("BasePart") then
					local position = (root :: BasePart).Position
					table.insert(positions, { x = position.X, y = position.Y, z = position.Z })
				end
			end
		end
	end
	return positions
end

-- SpawnService.registerSpawnOverride(Military) 에 등록하는 함수. 선택이 없거나 쓸 수 없으면 nil(= 기존 기지 스폰 흐름), 아니면 선택한 항모 갑판 위 부활 지점의 CFrame.
local function spawnOverride(player: Player): CFrame?
	local current = choices[player]
	if current == nil then
		return nil
	end
	if factionOf(player) ~= FACTION_MILITARY then
		clearChoice(player, REASON.Faction)
		return nil
	end
	local carriers = carrierEntries()
	local effective, reason = SpawnChoice.resolve(current, carriers, FACTION_MILITARY)
	local info = if effective ~= nil and vehicleService ~= nil then vehicleService.getCarrier(effective) else nil
	if effective == nil or info == nil then
		-- 폴백: 항모가 없어졌거나 죽었다. 오류 없이 선택을 지우고 기지로 스폰한다(알림 여부는 Config)
		clearChoice(player, reason or REASON.CarrierGone)
		return nil
	end

	local vehicleInfo = vehicleService.getVehicleInfo(info.Model)
	local data = if vehicleInfo ~= nil then VehiclesData.Info[vehicleInfo.Id] else nil
	local deck = if data ~= nil then data.Deck else nil
	if deck == nil then
		return nil
	end
	local position = info.Position
	local spawns = CarrierDeck.worldSpawns(Config.Carrier, deck, {
		Id = info.Id,
		Position = { x = position.X, y = position.Y, z = position.Z },
		Yaw = info.Yaw,
		Speed = info.Speed,
	})
	local occupied = CarrierDeck.occupiedSpawns(Config.Carrier, spawns, otherCharacterPositions(player))
	local index, nextCursor = CarrierDeck.pickSpawnIndex(#spawns, cursors[effective], occupied)
	if index == nil then
		return nil -- 갑판 지점을 계산하지 못했다(항모 위치가 유한하지 않음 등): 이번에는 기지로
	end
	cursors[effective] = nextCursor
	local spawn = spawns[index]
	counters.DeckSpawns += 1
	verbose("%s 갑판 부활: %s(%s)", player.Name, effective, spawn.Id)
	return CFrame.new(spawn.Position.x, spawn.Position.y, spawn.Position.z) * CFrame.Angles(0, spawn.Yaw, 0)
end

----------------------------------------------------------------------
-- 이벤트 처리
----------------------------------------------------------------------

-- 항모가 사라지거나 파괴됐을 수 있다(어떤 차량이 사라졌든): 선택한 항모가 더는 살아 있지 않은 플레이어의 선택을 지우고 알린다.
-- 사라진 모델 → 식별자 대응이 필요 없게 "지금 살아 있는 항모 목록"과 다시 대조한다(Destroyed 는 Destroyed 표시 뒤·Despawned 는 장부에서 뺀 뒤에 발화한다).
local function onCarrierGone()
	if next(choices) == nil and next(cursors) == nil then
		return
	end
	local carriers = carrierEntries()
	local alive: { [string]: boolean } = {}
	for _, entry in carriers do
		alive[entry.Id] = true
	end
	for id in table.clone(cursors) do
		if not alive[id] then
			cursors[id] = nil
		end
	end
	for player, current in table.clone(choices) do
		local effective, reason = SpawnChoice.resolve(current, carriers, FACTION_MILITARY)
		if effective == nil and reason ~= nil then
			clearChoice(player, reason)
		end
	end
end

local function onFactionChanged(player: Player, _newFaction: string?, _oldFaction: string?, _reason: string)
	clearChoice(player, REASON.Faction)
end

local function onPlayerRemoving(player: Player)
	choices[player] = nil
end

----------------------------------------------------------------------
-- 리모트 처리와 공개 API
----------------------------------------------------------------------

-- 선택을 바꾼다(리모트 Spawn.SetChoice 와 같은 검증). choice = nil(기지) 또는 항모 식별자 문자열. 돌려주는 값: (성공 여부, SpawnChoice.Code 값)
function SpawnChoiceService.setChoice(player: Player, choice: any): (boolean, string)
	local code, validated = SpawnChoice.validate(Config.Carrier, {
		Choice = choice,
		Faction = if player.Parent == Players then factionOf(player) else nil,
		MilitaryFaction = FACTION_MILITARY,
		Carriers = carrierEntries(),
	})
	if code ~= CODE.Ok then
		counters.SetRejected += 1
		return false, code
	end
	choices[player] = validated
	nextSeq()
	counters.Sets += 1
	verbose("%s 스폰 선택: %s", player.Name, tostring(validated))
	return true, code
end

-- 지금 저장된 선택(항모 식별자, 없으면 nil = 기지). 폴백 전의 값이라 항모가 막 사라졌어도 그대로 나온다
function SpawnChoiceService.getChoice(player: Player): string?
	return choices[player]
end

function SpawnChoiceService.getCounters(): Counters
	return table.clone(counters)
end

-- Spawn.GetChoices: 군대가 아니거나 접속이 아니면 nil. 인자는 무시한다. Seq 는 응답마다 늘어난다
local function getChoices(player: Player): any?
	if not isMilitary(player) then
		return nil
	end
	local carriers = carrierEntries()
	return {
		Seq = nextSeq(),
		Current = currentOf(player, carriers),
		Carriers = SpawnChoice.listChoices(Config.Carrier, carriers, player.UserId, FACTION_MILITARY),
	}
end

-- Spawn.SetChoice: (choice: string?) → (ok, code, current)
local function handleSetChoice(player: Player, choice: any): (boolean, string, string?)
	local ok, code = SpawnChoiceService.setChoice(player, choice)
	return ok, code, currentOf(player, carrierEntries())
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function SpawnChoiceService.Init(ctx: Context)
	local services = ctx.Services
	factionService = services.FactionService
	spawnService = services.SpawnService
	vehicleService = services.VehicleService
	if factionService == nil then
		Log.warn(LOG_TAG, "FactionService 가 없다: 스폰 선택은 모두 WrongFaction 으로 거절된다")
	end
	janitor:Cleanup()

	-- 스폰 위치 오버라이드(해제 함수는 Janitor 가 부른다 → Init 을 다시 불러도 하나만 남는다)
	if spawnService ~= nil and type(spawnService.registerSpawnOverride) == "function" then
		janitor:Add(spawnService.registerSpawnOverride(FACTION_MILITARY, spawnOverride))
	end

	-- 클라이언트가 WaitForChild 로 기다리는 이벤트는 첫 방송 전에 미리 만들어 둔다(없으면 컨트롤러가 첫 항모 소멸까지 멈추고, 첫 알림이 구독 전에 사라질 수 있다). Init 을 다시 불러도 안전하다
	Net.event(Names.Remote.SpawnChoiceChanged)

	-- 클라이언트 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다. 인자는 서버 검증(SpawnChoice.validate)이 거른다
	Net.onServerInvoke(Names.Remote.SpawnGetChoices, function(player: Player): any?
		return getChoices(player)
	end)
	Net.onServerInvoke(Names.Remote.SpawnSetChoice, function(player: Player, choice: any): (boolean, string, string?)
		return handleSetChoice(player, choice)
	end)

	if factionService ~= nil and factionService.FactionChanged ~= nil then
		janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	end
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	if vehicleService ~= nil then
		if vehicleService.Despawned ~= nil then
			janitor:Add(vehicleService.Despawned:Connect(onCarrierGone))
		end
		if vehicleService.Destroyed ~= nil then
			janitor:Add(vehicleService.Destroyed:Connect(onCarrierGone))
		end
	end
end

return SpawnChoiceService
