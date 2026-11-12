--!strict
-- [서버 서비스] 진영 선택·전환 확정, 인원 집계 복제, 이탈 시 자리 반환. 계약: docs/stages/stage-1.md §3.7, §6
--
-- 이 파일은 얇은 연결부다. 규칙(상한 계산, 선택 판정, 집계)은 Logic/FactionRules 가 하고,
-- 여기서는 Roblox 이벤트(리모트, PlayerRemoving, Heartbeat) ↔ 규칙 호출 + 결과 적용(Attribute, 시그널, 방송)만 한다.
--
-- [핵심 불변식] "판정 → 확정"은 yield 없는 하나의 동기 구간이다. 그래서 마지막 한 자리를 두 명이 동시에 요청해도
-- 정확히 한 명만 성공한다. handleSelect / applyChange 안에는 task.wait, WaitForChild, DataStore 호출 같은
-- 대기를 절대 넣지 않는다. FactionChanged 는 확정이 전부 끝난 뒤 맨 마지막에 발화한다
-- (Signal 이 핸들러를 task.spawn 으로 바로 실행하므로, 핸들러가 읽는 상태는 이미 최신이어야 한다).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local FactionRegistry = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local FactionRules = require(Shared:WaitForChild("Logic"):WaitForChild("FactionRules"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 클라이언트에 방송하는 집계(Logic/FactionUiState.Snapshot 과 같은 모양)
type Snapshot = {
	Seq: number,
	Counts: { [string]: number },
	Caps: { [string]: number },
}

local FactionService = {}
FactionService.Name = "FactionService"
FactionService.Priority = 20

-- 진영이 확정·변경·이탈될 때 알린다. 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   :Connect(function(player: Player, newFaction: string?, oldFaction: string?, reason: string) end)
--   reason: "Initial"(최초 선택) / "Switch"(진영 변경) / "Left"(이탈, newFaction == nil)
-- 발화 시점에는 자리·집계·Player Attribute 가 이미 갱신되어 있다.
FactionService.FactionChanged = Signal.new()

local REASON_INITIAL = "Initial"
local REASON_SWITCH = "Switch"
local REASON_LEFT = "Left"

local registry: FactionRules.Registry = FactionRegistry

-- 상한은 Config 가 얼어 있어서 서버 수명 동안 변하지 않는다. 모듈 로드 때 한 번 계산한다(Init 전에 getCaps 를 불러도 안전).
local caps: FactionRules.Caps = FactionRules.caps({
	Registry = registry,
	Config = Config.Faction,
	MaxPlayers = Config.Game.MaxPlayers,
})

-- 진영 이름의 최대 길이: 클라이언트가 보낸 문자열이 이보다 길면 판정에 올리지 않고 바로 거절한다(Validate.string).
local maxFactionNameLength = 0
for _, factionName in registry.List do
	maxFactionNameLength = math.max(maxFactionNameLength, #factionName)
end

local counts: FactionRules.Counts = FactionRules.emptyCounts(registry)
local assignments: { [Player]: string? } = {} -- 진영을 고른 플레이어 → 진영. 자리 점유의 유일한 근거(이탈하면 항목 제거)
local seq = 0 -- 집계가 바뀔 때마다 1 증가(서버 시작 시 0). 클라이언트는 더 큰 Seq 만 채택한다
local dirty = false -- 아직 방송하지 않은 변경이 있는가
local sinceLastBroadcast = math.huge -- 마지막 방송 이후 흐른 시간(초). 처음엔 무한대라서 첫 변경은 기다리지 않고 바로 방송한다

local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)

local function buildSnapshot(): Snapshot
	return {
		Seq = seq,
		Counts = table.clone(counts),
		Caps = table.clone(caps),
	}
end

-- 플레이어의 진영을 바꾸고(newFaction == nil 이면 자리 반납) 집계·Seq·Attribute 를 갱신한 뒤 마지막에 시그널을 발화한다.
-- yield 금지(파일 머리말의 핵심 불변식).
local function applyChange(player: Player, newFaction: string?, oldFaction: string?, reason: string)
	assignments[player] = newFaction
	counts = FactionRules.tally(registry, assignments)
	seq += 1
	dirty = true
	player:SetAttribute(Names.Attr.Faction, newFaction) -- 이탈이면 nil 로 지워진다
	Log.info("Faction", "%s: %s -> %s (%s)", player.Name, tostring(oldFaction), tostring(newFaction), reason)
	FactionService.FactionChanged:Fire(player, newFaction, oldFaction, reason)
end

-- Faction.Select (RemoteFunction, C→S). 반환: (ok, code), code ∈ "Ok" "Same" "Full" "Invalid".
-- 레이트 리밋은 Net 이 이미 처리했다(걸리면 이 함수는 불리지 않고 클라이언트는 nil 을 받는다).
local function handleSelect(player: Player, faction: any): (boolean, string)
	if not Validate.string(faction, maxFactionNameLength) then
		Log.debug("Faction", "%s: 잘못된 진영 인자(%s)", player.Name, typeof(faction))
		return false, FactionRules.Code.Invalid
	end
	-- 이미 나가는 중인 플레이어의 요청은 받지 않는다(자리가 영영 반환되지 않는 유령 항목 방지)
	if player.Parent ~= Players then
		return false, FactionRules.Code.Invalid
	end

	local current = assignments[player]
	local decision = FactionRules.decideSelection(registry, caps, counts, current, faction)
	if not decision.Ok then
		return false, decision.Code
	end

	local reason = REASON_SWITCH
	if decision.Kind == FactionRules.Kind.Initial then
		reason = REASON_INITIAL
	end
	applyChange(player, faction, current, reason)
	return true, decision.Code
end

-- 서버 내부에서 진영을 직접 지정한다.
function FactionService.assign(player: Player, faction: any): boolean
	if player.Parent ~= Players or type(faction) ~= "string" or caps[faction] == nil then
		return false
	end
	local current = assignments[player]
	if current ~= faction then
		applyChange(player, faction, current, if current == nil then REASON_INITIAL else REASON_SWITCH)
	end
	return true
end

-- Faction.GetState (RemoteFunction, C→S). 접속 직후 클라이언트가 현재 집계를 한 번 받아 간다. 인자는 무시한다.
local function handleGetState(_player: Player): Snapshot
	return buildSnapshot()
end

-- 이탈: 자리를 반납하고 집계를 갱신한다. 진영을 고르지 않은 채 나간 플레이어는 할 일이 없다.
local function onPlayerRemoving(player: Player)
	local old = assignments[player]
	if old == nil then
		return
	end
	applyChange(player, nil, old, REASON_LEFT)
end

-- 변경을 모아서 방송한다: 접속이 몰려도 CountsBroadcastInterval 마다 최대 한 번만 보낸다.
-- 시간은 Heartbeat 의 deltaTime(직전 프레임 이후 흐른 초)을 누적해서 잰다(시계 종류에 기대지 않는다).
-- 변경이 없어도 계속 누적하므로, 한동안 조용했다면 다음 변경은 기다리지 않고 바로 나간다.
local function onHeartbeat(deltaTime: number)
	sinceLastBroadcast += deltaTime
	if not dirty or sinceLastBroadcast < Config.Faction.CountsBroadcastInterval then
		return
	end
	dirty = false
	sinceLastBroadcast = 0
	Net.fireAllClients(Names.Remote.FactionCountsChanged, buildSnapshot())
end

-- 플레이어의 현재 진영. 아직 고르지 않았거나 나간 플레이어는 nil
function FactionService.getFaction(player: Player): string?
	return assignments[player]
end

-- 진영별 인원(복사본). 모든 진영 키를 포함한다
function FactionService.getCounts(): { [string]: number }
	return table.clone(counts)
end

-- 진영별 상한(복사본)
function FactionService.getCaps(): { [string]: number }
	return table.clone(caps)
end

-- 클라이언트에 방송하는 것과 같은 값(복사본)
function FactionService.getSnapshot(): Snapshot
	return buildSnapshot()
end

-- 그 진영 플레이어 목록. Players:GetPlayers() 순서를 따른다(해시 순서인 assignments 를 직접 도는 것보다 결과 순서가 안정적).
function FactionService.getPlayersIn(faction: string): { Player }
	local result: { Player } = {}
	-- nil 은 "진영 미선택"과 같아 보이므로(assignments[player] == nil) 미선택자 전부가 딸려 오지 않게 먼저 거른다
	if type(faction) ~= "string" then
		return result
	end
	for _, player in Players:GetPlayers() do
		if assignments[player] == faction then
			table.insert(result, player)
		end
	end
	return result
end

-- 그 진영에 더 들어갈 수 없는가. 알 수 없는 진영도 들어갈 수 없으므로 true
function FactionService.isFull(faction: string): boolean
	return not FactionRules.canJoin(caps, counts, faction)
end

function FactionService.Init(_ctx: Context)
	janitor:Cleanup()

	-- 클라이언트가 WaitForChild 로 기다리는 이벤트는 첫 방송 전에 미리 만들어 둔다(없으면 컨트롤러가 첫 변경까지 멈춘다)
	Net.event(Names.Remote.FactionCountsChanged)
	Net.onServerInvoke(Names.Remote.FactionSelect, handleSelect)
	Net.onServerInvoke(Names.Remote.FactionGetState, handleGetState)
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	local capTexts: { string } = {}
	for _, faction in registry.List do
		table.insert(capTexts, string.format("%s %d", faction, caps[faction] or 0))
	end
	Log.info("Faction", "진영 상한: %s", table.concat(capTexts, " / "))
end

return FactionService
