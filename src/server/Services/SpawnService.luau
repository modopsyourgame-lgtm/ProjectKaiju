--!strict
-- [Roblox · 서버] SpawnService: 수동 스폰(Players.CharacterAutoLoads = false), 사망 감지, 부활/전환 대기, 스폰 훅, 임시 스폰 패드.
-- 계약: docs/stages/stage-1.md §3.9. 상태 전이 규칙은 순수 모듈 Logic/SpawnFlow, 스폰 좌표 계산은 Logic/SpawnPlacement 에 있고,
-- 이 파일은 Roblox 사건(진영 변경, 사망, 캐릭터 생성 완료)을 그 함수들로 번역해서 결과를 적용하는 얇은 연결부다.
--
-- 흐름
--   FactionService.FactionChanged → SpawnFlow.onFactionChanged → (전환·이탈이면 현재 캐릭터 제거) → tryBegin
--   Heartbeat(Config.Spawn.PollInterval 마다) → 대기 중이고 준비된 플레이어 → tryBegin → doSpawn(별도 스레드)
--   doSpawn: 스폰 위치(오버라이드(7b, 진영당 여러 개) → 공급자 → 임시 패드) → 스트리밍 요청 → 캐릭터 제작(공급자 모델 → 기본 휴머노이드) → completeSpawn → CharacterSpawned
--   캐릭터 사망(Humanoid.Died / 캐릭터가 사라짐) → SpawnFlow.onDeath → Dead(부활 쿨타임) → CharacterDied
--
-- 낡은 사건: doSpawn 은 yield 할 수 있는 호출(공급자, RequestStreamAroundAsync, LoadCharacterAsync)마다 플레이어 record 가
-- 아직 유효하고 Gen 이 같은지 다시 확인한다. 그 사이에 진영 전환·이탈이 있었다면 만든 것을 버리고 조용히 끝낸다.
-- 캐릭터 생성은 이 서비스만 한다. 다른 단계는 registerSpawnProvider / registerCharacterProvider 로 끼어들고, 7b 부터는 registerSpawnOverride(스폰 위치만 먼저 정할 기회, 진영당 여러 개)도 있다.
-- 스폰 시작 보류: 전역 열쇠(holdSpawns, 3b 맵 준비)와 플레이어별 게이트(registerSpawnGate, 5a 괴수 선택 창)가 있다. 둘 다 tryBegin 에서 평가하고 상태를 바꾸지 않는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local Names = require(Shared:WaitForChild("Names"))
local FactionsData = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local SpawnPlacement = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnPlacement"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 플레이어마다 하나. 스폰 상태와 정리 도구를 묶는다.
type Record = {
	State: SpawnFlow.State,
	Janitor: Janitor.Janitor, -- 플레이어가 서버에 있는 동안 유지되는 연결(CharacterAdded 등)
	CharacterJanitor: Janitor.Janitor, -- 현재 캐릭터의 Died/AncestryChanged 연결. 캐릭터가 바뀔 때마다 비운다
	Character: Model?, -- 마지막으로 확정한 캐릭터(살아 있거나 시체). 낡은 생성 결과와 구별하는 데 쓴다
}

-- SpawnFlow.beginSpawn 이 발급한 한 번의 스폰 작업. record.State.Gen 이 Gen 과 다르면 낡은 작업이다.
type Ticket = {
	Player: Player,
	Record: Record,
	Gen: number,
	Faction: string,
	AdjustProviderHeight: boolean?,
}

type ProviderEntry = { Fn: any }
type GateEntry = { Fn: (player: Player, faction: string) -> boolean }
type OverrideEntry = { Fn: (player: Player) -> CFrame? }

type PadInfo = {
	Center: SpawnPlacement.Vec3,
	Height: number, -- 패드 윗면 높이 계산에 쓰는 PrimaryPart.Size.Y
}

local factionList: { string } = FactionsData.List
local factionInfo: { [string]: { SpawnPadAssetId: string } } = FactionsData.Info :: any

local records: { [Player]: Record } = {}
local spawnProviders: { [string]: ProviderEntry } = {}
local characterProviders: { [string]: ProviderEntry } = {}
-- 스폰 위치 오버라이드(7b, D-193): 진영당 여러 개, 등록 순서. 공급자(진영당 하나)보다 먼저 불린다. 공급자와 같이 Init 이 지우지 않는다.
local spawnOverrides: { [string]: { OverrideEntry } } = {}
local padInfos: { [string]: PadInfo } = {}
-- 이 서비스가 만든(만드는 중인) 캐릭터. 약한 키라서 사라진 캐릭터는 알아서 정리된다.
local ownCharacters: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local rng = Random.new()
local pollElapsed = 0
local serviceJanitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
-- 스폰 게이트(3b, D-073): 열쇠가 하나라도 있으면 새 스폰을 시작하지 않는다(진행 중인 스폰은 막지 않는다). 기본은 열림(열쇠 없음).
-- MapService 가 맵이 준비될 때까지 닫아 둔다. Init 은 열쇠를 지우지 않는다(다른 서비스의 Init 이 먼저 닫을 수 있다).
local spawnHolds: { [string]: boolean } = {}
-- 플레이어별 스폰 게이트(5a, D-108): fn(player, faction) 이 true 면 그 플레이어의 이번 스폰 시작을 보류한다(전역 열쇠와 독립).
-- 게이트는 tryBegin 이 대기자를 처리할 때마다 다시 평가한다(pull 방식이라 FactionChanged 처리 순서와 무관하다). Init 은 지우지 않는다.
local spawnGates: { [string]: GateEntry } = {}
local gateWarned: { [string]: boolean } = {} -- 같은 게이트의 오류 경고를 계속 찍지 않으려는 기록(성공하면 지운다)

local SpawnService = {}
SpawnService.Name = "SpawnService"
SpawnService.Priority = 30

-- :Connect(function(player: Player, character: Model, faction: string) end)
-- 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 연결해도 된다. 캐릭터가 확정(Alive)된 직후에 발화한다.
SpawnService.CharacterSpawned = Signal.new()
-- 같은 형식. 살아 있던 캐릭터가 죽었을 때 발화한다(진영 전환·이탈로 제거한 경우는 사망이 아니므로 발화하지 않는다).
SpawnService.CharacterDied = Signal.new()

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 낡았는가: 플레이어가 나갔거나(record 삭제), 그 뒤 상태가 바뀌어서(Gen 증가) 이 작업의 결과를 쓰면 안 된다.
local function isStale(ticket: Ticket): boolean
	return records[ticket.Player] ~= ticket.Record or ticket.Record.State.Gen ~= ticket.Gen
end

-- 상태를 바꾸고 클라이언트가 읽는 Attribute(SpawnAt → SpawnPhase 순서)에 복제한다. 값이 같으면 다시 쓰지 않는다.
-- 순서는 계약이다(stage-1 §3.9 규칙 1): 클라이언트가 SpawnPhase 변경 신호에서 SpawnAt 을 읽어도 이미 새 값이어야 카운트다운이 틀리지 않는다.
-- spawnservice_sim.spec 가 SpawnPhase 를 쓰는 순간마다 SpawnAt 이 새 값인지 확인한다.
local function setState(player: Player, record: Record, newState: SpawnFlow.State)
	local old = record.State
	record.State = newState
	if newState.SpawnAt ~= old.SpawnAt then
		player:SetAttribute(Names.Attr.SpawnAt, newState.SpawnAt)
	end
	if newState.Phase ~= old.Phase then
		player:SetAttribute(Names.Attr.SpawnPhase, newState.Phase)
	end
end

-- 이 서비스가 만든 캐릭터로 표시한다. 이벤트가 지연(Deferred)되어 뒤늦게 도착해도 무단 캐릭터로 오인하지 않기 위해서다.
local function claimCharacter(character: Model)
	ownCharacters[character] = true
end

-- 이 서비스가 만들지 않은 캐릭터가 나타나면 제거한다(캐릭터 생성은 SpawnService 만 한다).
-- 만드는 중(Spawning)인 캐릭터와 우리가 이미 표시해 둔 캐릭터는 통과시킨다.
-- 겹치는 방어가 둘 있다(그래서 시험으로 하나씩은 구분되지 않는다): 첫 줄의 records 검사는 심층 방어다. Roblox 문서(Events → Deferred events)상
-- Disconnect() 는 대기 중인 핸들러 호출을 버리므로 record 가 지워진 뒤에는 닿지 않아야 하지만, 그 내용이 어긋날 때를 대비한다
-- (spawnservice_sim 의 "심층 방어" 시험이 고정). Spawning 단계의 claimCharacter 는 loadDefaultCharacter 의 표시와 같은 일을 한다.
local function onCharacterAdded(player: Player, record: Record, character: Model)
	if records[player] ~= record or ownCharacters[character] then
		return
	end
	local phase = record.State.Phase
	if phase == SpawnFlow.Phase.Spawning then
		-- LoadCharacterAsync 는 만드는 도중에 이 이벤트를 낸다. 지금 우리가 만들고 있는 캐릭터다.
		claimCharacter(character)
		return
	end
	if SpawnFlow.isWaiting(record.State) then
		-- 생성 도중에 진영을 바꾸는 등 낡아 버린 결과가 뒤늦게 도착했다. 정상적인 경쟁 상태다.
		Log.debug("Spawn", "%s: 대기 단계(%s)에 도착한 낡은 캐릭터를 제거한다", player.Name, phase)
	else
		Log.warn(
			"Spawn",
			"%s: 허가되지 않은 캐릭터를 제거한다(단계 %s). 캐릭터 생성은 SpawnService 만 해야 한다",
			player.Name,
			phase
		)
	end
	character:Destroy()
	if player.Character == character then
		player.Character = nil
	end
end

-- 진영 전환·이탈로 현재 캐릭터를 즉시 제거한다(D-013). 사망이 아니므로 사망 감지 연결부터 끊는다.
local function removeCurrentCharacter(player: Player, record: Record)
	record.CharacterJanitor:Cleanup()
	record.Character = nil
	local character = player.Character
	if character ~= nil then
		character:Destroy()
		player.Character = nil
	end
end

local function addRecord(player: Player)
	if records[player] ~= nil then
		return
	end
	local record: Record = {
		State = SpawnFlow.new(),
		Janitor = Janitor.new(),
		CharacterJanitor = Janitor.new(),
		Character = nil,
	}
	records[player] = record

	-- 클라이언트가 읽는 초기값(SpawnAt 먼저, SpawnPhase 나중)
	player:SetAttribute(Names.Attr.SpawnAt, record.State.SpawnAt)
	player:SetAttribute(Names.Attr.SpawnPhase, record.State.Phase)

	record.Janitor:Add(record.CharacterJanitor)
	record.Janitor:Add(player.CharacterAdded:Connect(function(character: Model)
		onCharacterAdded(player, record, character)
	end))

	-- 이미 캐릭터가 붙어 있는 플레이어(CharacterAutoLoads 가 true 였던 경우)도 무단 캐릭터로 정리한다.
	local existing = player.Character
	if existing ~= nil then
		onCharacterAdded(player, record, existing)
	end
end

-- FactionService 의 Left 처리와 순서가 뒤바뀌어도 안전하다: 여기서 먼저 지워지면 뒤늦은 FactionChanged 는 record 가 없어서 무시된다.
local function removeRecord(player: Player)
	local record = records[player]
	if record == nil then
		return
	end
	records[player] = nil
	record.Janitor:Cleanup()
end

----------------------------------------------------------------------
-- 스폰 훅(공급자)
----------------------------------------------------------------------

-- 진영당 하나. 나중 등록이 이전 것을 대체한다. 반환값은 등록 해제 함수(그 사이 다른 공급자가 대체했다면 지우지 않는다).
local function registerProvider(
	registry: { [string]: ProviderEntry },
	label: string,
	faction: string,
	fn: any
): () -> ()
	if factionInfo[faction] == nil then
		error(
			string.format("SpawnService: 알 수 없는 진영 '%s' (%s 공급자 등록)", tostring(faction), label),
			3
		)
	end
	if type(fn) ~= "function" then
		error(string.format("SpawnService: %s 공급자는 함수여야 한다(진영 %s)", label, faction), 3)
	end
	local replaced = registry[faction] ~= nil
	local entry: ProviderEntry = { Fn = fn }
	registry[faction] = entry
	if replaced then
		Log.info("Spawn", "%s %s 공급자를 새로 등록한 것으로 교체했다", faction, label)
	else
		Log.debug("Spawn", "%s %s 공급자 등록", faction, label)
	end
	return function()
		if registry[faction] == entry then
			registry[faction] = nil
		end
	end
end

-- 그 진영 플레이어가 스폰할 때마다 fn(player) 를 호출해 "캐릭터 루트의 월드 CFrame" 을 받는다.
-- nil 이나 오류(pcall, 경고 로그)면 임시 패드 위치로 대체한다. yield 하지 않는 것을 권장하지만 해도 안전하다.
-- 3단계(기지)가 군대/민간인에, 5단계가 괴수에 등록한다. 반환값: 등록 해제 함수.
function SpawnService.registerSpawnProvider(faction: string, fn: (player: Player) -> CFrame?): () -> ()
	return registerProvider(spawnProviders, "스폰 위치", faction, fn)
end

-- (7b) 스폰 위치 오버라이드: 진영당 **여러 개**를 등록 순서대로 부르고, 처음으로 유효한 CFrame(위치가 유한한 CFrame)을 돌려준 것을 그 스폰 위치로 쓴다.
-- nil·오류(pcall, 경고 로그)·잘못된 값은 다음 오버라이드로, 모두 실패하면 기존 흐름(진영 공급자 → 임시 패드)으로 이어진다. 오버라이드가 하나도 없으면 1단계·3b 동작 그대로다.
-- 공급자(registerSpawnProvider)와 달리 대체하지 않고 쌓는다(항모 갑판 선택, 8단계 기지 반파 대체 같은 서로 다른 서비스가 끼어든다). yield 하지 않는 것을 권장하지만 해도 안전하다.
-- 반환값: 등록 해제 함수(자기 항목만 지운다). 알 수 없는 진영·함수 아님은 registerProvider 와 같은 error.
function SpawnService.registerSpawnOverride(faction: string, fn: (player: Player) -> CFrame?): () -> ()
	if factionInfo[faction] == nil then
		error(
			string.format(
				"SpawnService: 알 수 없는 진영 '%s' (스폰 위치 오버라이드 등록)",
				tostring(faction)
			),
			2
		)
	end
	if type(fn) ~= "function" then
		error(
			string.format("SpawnService: 스폰 위치 오버라이드는 함수여야 한다(진영 %s)", faction),
			2
		)
	end
	local list = spawnOverrides[faction]
	if list == nil then
		list = {}
		spawnOverrides[faction] = list
	end
	local entry: OverrideEntry = { Fn = fn }
	table.insert(list, entry)
	Log.debug("Spawn", "%s 스폰 위치 오버라이드 등록(%d번째)", faction, #list)
	return function()
		local index = table.find(list, entry)
		if index ~= nil then
			table.remove(list, index)
		end
	end
end

-- fn(player) 가 부모 없는 Model(Humanoid 와 HumanoidRootPart 필수)을 돌려주면 그것을 캐릭터로 투입한다.
-- nil·오류·계약 위반이면 경고 로그 후 기본 휴머노이드로 대체한다. 5단계가 괴수에 등록한다. 반환값: 등록 해제 함수.
function SpawnService.registerCharacterProvider(faction: string, fn: (player: Player) -> Model?): () -> ()
	return registerProvider(characterProviders, "캐릭터", faction, fn)
end

----------------------------------------------------------------------
-- 임시 스폰 패드(지도 3단계 전까지의 기본 스폰 위치)
----------------------------------------------------------------------

local function createPad(folder: Folder, faction: string)
	local center = Config.Spawn.Pads[faction]
	if center == nil then
		error(string.format("Config.Spawn.Pads 에 '%s' 가 없다", faction))
	end
	local pad = ModelFactory.create(factionInfo[faction].SpawnPadAssetId)
	pad:PivotTo(CFrame.new(center[1], center[2], center[3]))
	for _, descendant in pad:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Anchored = true
		end
	end
	local body = pad.PrimaryPart
	padInfos[faction] = {
		Center = { x = center[1], y = center[2], z = center[3] },
		Height = if body ~= nil then body.Size.Y else pad:GetExtentsSize().Y,
	}
	pad.Parent = folder
end

-- Workspace/<Names.Folder.SpawnPads> 에 진영별 회색 박스 패드를 만든다. 이미 폴더가 있으면 재사용하지 않고 오류만 남긴다.
-- 공급자가 등록되어도 패드는 지우지 않는다(3단계가 지도를 만들 때 정리한다).
local function createSpawnPads()
	if workspace:FindFirstChild(Names.Folder.SpawnPads) ~= nil then
		Log.error(
			"Spawn",
			"Workspace.%s 폴더가 이미 있어서 임시 스폰 패드를 만들지 않는다(재사용하지 않음)",
			Names.Folder.SpawnPads
		)
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = Names.Folder.SpawnPads
	for _, faction in factionList do
		local ok, err = pcall(createPad, folder, faction)
		if not ok then
			Log.error("Spawn", "%s 임시 스폰 패드 생성 실패: %s", faction, tostring(err))
		end
	end
	folder.Parent = workspace
	Log.info("Spawn", "임시 스폰 패드 %d개 생성", #folder:GetChildren())
end

-- 임시 스폰 패드를 지운다(3b, D-073). 폴더를 파괴하고 메모리에 남은 옛 패드 좌표도 비운다 — 공급자가 nil 을 돌려줄 때 허공에 스폰하는
-- 대신 실패·재시도로 가게 한다. 폴더가 없거나 이미 지웠으면 아무 일도 하지 않는다(멱등). MapService 가 공급자를 등록한 "뒤에" 부른다(D-025).
function SpawnService.removeTempPads()
	local folder = workspace:FindFirstChild(Names.Folder.SpawnPads)
	if folder ~= nil then
		folder:Destroy()
		Log.info("Spawn", "임시 스폰 패드를 제거했다")
	end
	table.clear(padInfos)
end

-- 패드 위 흩어진 스폰 CFrame. 패드 정보가 없으면 nil.
local function padSpawnCFrame(faction: string): CFrame?
	local info = padInfos[faction]
	if info == nil then
		return nil
	end
	local position = SpawnPlacement.padSpawnPosition(
		info.Center,
		info.Height,
		Config.Spawn.SpawnHeightOffset,
		Config.Spawn.ScatterRadius,
		rng:NextNumber(),
		rng:NextNumber()
	)
	return CFrame.new(position.x, position.y, position.z)
end

----------------------------------------------------------------------
-- 스폰 작업(doSpawn)과 그 부품들
----------------------------------------------------------------------

-- 오버라이드를 등록 순서대로 불러 처음 유효한 CFrame 을 돌려준다(nil·오류·잘못된 값은 다음으로, 모두 실패하면 nil). 오버라이드가 yield 하는 사이 낡아졌으면 더 부르지 않는다.
local function resolveOverrideCFrame(ticket: Ticket): CFrame?
	local list = spawnOverrides[ticket.Faction]
	if list == nil then
		return nil
	end
	for _, entry in table.clone(list) do
		if isStale(ticket) then
			return nil
		end
		local ok, result = pcall(entry.Fn, ticket.Player)
		if not ok then
			Log.warn(
				"Spawn",
				"%s 스폰 위치 오버라이드 오류, 다음으로 넘어간다: %s",
				ticket.Faction,
				tostring(result)
			)
		elseif typeof(result) == "CFrame" and Validate.vector3((result :: CFrame).Position) then
			return result
		elseif result ~= nil then
			Log.warn(
				"Spawn",
				"%s 스폰 위치 오버라이드가 위치가 유한한 CFrame 이 아닌 값(%s)을 돌려줌, 다음으로 넘어간다",
				ticket.Faction,
				typeof(result)
			)
		end
	end
	return nil
end

local spawnPlacementOverride: ((Player) -> CFrame?)? = nil

-- 스폰 CFrame 결정: 오버라이드(7b) → 공급자 → 실패(nil, 오류, 잘못된 값)하면 임시 패드. 오버라이드·공급자가 yield 할 수 있다.
local function resolveSpawnCFrame(ticket: Ticket): CFrame?
	local placement = if spawnPlacementOverride then spawnPlacementOverride(ticket.Player) else nil
	if placement ~= nil then
		ticket.AdjustProviderHeight = true
		return placement
	end
	local overridden = resolveOverrideCFrame(ticket)
	if overridden ~= nil then
		return overridden
	end
	local entry = spawnProviders[ticket.Faction]
	if entry ~= nil then
		local ok, result = pcall(entry.Fn, ticket.Player)
		if not ok then
			Log.warn(
				"Spawn",
				"%s 스폰 공급자 오류, 임시 패드로 대체: %s",
				ticket.Faction,
				tostring(result)
			)
		elseif typeof(result) == "CFrame" and Validate.vector3((result :: CFrame).Position) then
			return result
		elseif result == nil then
			-- 공급자가 "이번에는 줄 위치가 없다"고 답한 것일 수 있어서 경고까지는 아니다
			Log.debug("Spawn", "%s 스폰 공급자가 nil 을 돌려줌, 임시 패드로 대체", ticket.Faction)
		else
			Log.warn(
				"Spawn",
				"%s 스폰 공급자가 위치가 유한한 CFrame 이 아닌 값(%s)을 돌려줌, 임시 패드로 대체",
				ticket.Faction,
				typeof(result)
			)
		end
	end
	return padSpawnCFrame(ticket.Faction)
end

-- 캐릭터 공급자가 만든 모델을 받는다. 공급자가 없으면 nil(조용히), 오류·계약 위반이면 경고 후 nil(= 기본 휴머노이드로 대체).
-- 공급자가 yield 할 수 있다.
local function requestProviderModel(ticket: Ticket): Model?
	local entry = characterProviders[ticket.Faction]
	if entry == nil then
		return nil
	end
	local faction = ticket.Faction
	local ok, result = pcall(entry.Fn, ticket.Player)
	if not ok then
		Log.warn("Spawn", "%s 캐릭터 공급자 오류, 기본 캐릭터로 대체: %s", faction, tostring(result))
		return nil
	end
	if typeof(result) ~= "Instance" then
		Log.warn(
			"Spawn",
			"%s 캐릭터 공급자가 Model 을 돌려주지 않음(%s), 기본 캐릭터로 대체",
			faction,
			typeof(result)
		)
		return nil
	end
	local instance = result :: Instance
	if instance.Parent ~= nil then
		-- 부모가 있으면 공급자가 계속 쓰는 원본일 수 있다. 건드리지 않고 거부한다.
		Log.warn(
			"Spawn",
			"%s 캐릭터 공급자가 부모가 있는 인스턴스를 돌려줌, 기본 캐릭터로 대체",
			faction
		)
		return nil
	end
	if
		not instance:IsA("Model")
		or instance:FindFirstChildOfClass("Humanoid") == nil
		or instance:FindFirstChild("HumanoidRootPart") == nil
	then
		Log.warn(
			"Spawn",
			"%s 캐릭터 공급자의 모델에 Humanoid/HumanoidRootPart 가 없음, 기본 캐릭터로 대체",
			faction
		)
		instance:Destroy()
		return nil
	end
	return instance :: Model
end

-- 공급자가 준 모델을 캐릭터로 투입한다(yield 없음). LoadCharacterAsync 는 이전 캐릭터를 스스로 교체하지만
-- 직접 투입은 그렇지 않으므로 이전 캐릭터(시체)를 먼저 치운다.
local function installModel(player: Player, model: Model, cframe: CFrame)
	model.Name = player.Name
	model:PivotTo(cframe)
	local previous = player.Character
	if previous ~= nil then
		previous:Destroy()
	end
	claimCharacter(model)
	player.Character = model
	model.Parent = workspace
end

-- 기본 휴머노이드 캐릭터를 만든다(yield). 돌려주는 값: 새로 생긴 캐릭터(없으면 nil), 오류 메시지(없으면 nil).
-- Player:LoadCharacter 는 문서상 Deprecated 이고 후속이 LoadCharacterAsync 다(같은 동작, Studio 설치본에서 존재 확인).
local function loadDefaultCharacter(player: Player, record: Record): (Model?, string?)
	local ok, err = pcall(player.LoadCharacterAsync, player)
	local made = player.Character
	if made == record.Character then
		made = nil -- 교체되지 않았다(여전히 이전 캐릭터)
	end
	if made ~= nil then
		claimCharacter(made) -- 낡은 결과로 버려지더라도 뒤늦게 도착하는 CharacterAdded 가 무단 캐릭터로 오인되지 않게
	end
	if ok then
		return made, nil
	end
	return made, tostring(err)
end

-- 낡은 생성 결과를 버린다. 같은 플레이어의 다른 스폰이 진행 중이면(Spawning) 지금 보이는 캐릭터가 그쪽 것일 수 있어서
-- 건드리지 않고, 이미 확정된 캐릭터도 건드리지 않는다.
-- 생성 도중 전환·이탈·파괴가 있을 때 LoadCharacterAsync 가 어떻게 끝나는지는 공식 문서에 없다(조용히 종료 / 오류 / 취소를 모르고
-- 새 캐릭터를 붙임). 어느 경우에도 낡은 캐릭터가 남지 않도록 여기서 파괴한다(spawnservice_sim 이 세 경우를 모두 시험한다).
local function discardStaleCharacter(player: Player, record: Record, made: Model?)
	if made == nil or made == record.Character then
		return
	end
	local current = records[player] == record
	if current and record.State.Phase == SpawnFlow.Phase.Spawning then
		return
	end
	made:Destroy()
	if current and player.Character == made then
		player.Character = nil
	end
end

-- 스폰 실패: 재시도 대기(Dead, SpawnRetryDelay)로 보낸다. 낡은 작업이면 아무것도 하지 않는다.
local function failAttempt(ticket: Ticket, reason: string)
	if records[ticket.Player] ~= ticket.Record then
		return
	end
	local nextState = SpawnFlow.failSpawn(Config.Faction, ticket.Record.State, ticket.Gen, serverNow())
	if nextState == nil then
		return
	end
	setState(ticket.Player, ticket.Record, nextState)
	Log.warn(
		"Spawn",
		"%s 스폰 실패: %s (%s초 뒤 다시 시도)",
		ticket.Player.Name,
		reason,
		tostring(Config.Faction.SpawnRetryDelay)
	)
end

-- 캐릭터 사망 처리. Humanoid.Died 와 캐릭터 제거(AncestryChanged)가 모두 여기로 오며, 먼저 온 쪽만 상태를 바꾼다.
local function handleDeath(ticket: Ticket, character: Model)
	if records[ticket.Player] ~= ticket.Record then
		return
	end
	local nextState = SpawnFlow.onDeath(Config.Faction, ticket.Record.State, ticket.Gen, serverNow())
	if nextState == nil then
		return -- 이미 처리했거나, 전환·이탈로 낡은 사건
	end
	setState(ticket.Player, ticket.Record, nextState)
	ticket.Record.CharacterJanitor:Cleanup()
	SpawnService.CharacterDied:Fire(ticket.Player, character, ticket.Faction)
end

local function hookCharacter(ticket: Ticket, character: Model, humanoid: Humanoid)
	local janitor = ticket.Record.CharacterJanitor
	janitor:Cleanup() -- 이전 캐릭터의 연결이 남아 있지 않게
	janitor:Add(humanoid.Died:Connect(function()
		handleDeath(ticket, character)
	end))
	janitor:Add(character.AncestryChanged:Connect(function(_child: Instance, parent: Instance?)
		if parent == nil then
			handleDeath(ticket, character)
		end
	end))
end

-- 캐릭터 제작. 돌려주는 값 nil = 낡았거나 실패해서 이미 처리했다는 뜻(호출자는 그냥 끝낸다).
local function createCharacter(ticket: Ticket, cframe: CFrame): Model?
	local player = ticket.Player

	-- 캐릭터 공급자가 있으면 그 모델을 쓴다(yield 가능)
	local model = requestProviderModel(ticket)
	if isStale(ticket) then
		if model ~= nil then
			model:Destroy()
		end
		return nil
	end
	if model ~= nil then
		if ticket.AdjustProviderHeight then
			local box, size = model:GetBoundingBox()
			local lift = model:GetPivot().Position.Y - (box.Position.Y - size.Y / 2)
			cframe += Vector3.new(0, lift, 0)
		end
		installModel(player, model, cframe)
		return model
	end

	-- 기본 휴머노이드(yield). 5단계 전까지는 괴수도 여기를 쓴다.
	local made, loadError = loadDefaultCharacter(player, ticket.Record)
	if isStale(ticket) then
		discardStaleCharacter(player, ticket.Record, made)
		return nil
	end
	if made == nil or loadError ~= nil then
		if made ~= nil then
			made:Destroy()
		end
		failAttempt(ticket, loadError or "LoadCharacterAsync 가 캐릭터를 만들지 못했다")
		return nil
	end
	made:PivotTo(cframe)
	return made
end

-- 만든 캐릭터를 확정한다(yield 없음): completeSpawn → Attribute → 사망 감지 연결 → CharacterSpawned.
local function finishSpawn(ticket: Ticket, character: Model)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		character:Destroy()
		failAttempt(ticket, "캐릭터에 Humanoid 가 없다")
		return
	end
	local completed = SpawnFlow.completeSpawn(ticket.Record.State, ticket.Gen)
	if completed == nil then
		character:Destroy() -- 낡은 결과
		return
	end
	setState(ticket.Player, ticket.Record, completed)
	ticket.Record.Character = character
	character:SetAttribute(Names.Attr.Faction, ticket.Faction)
	hookCharacter(ticket, character, humanoid)
	Log.debug("Spawn", "%s 스폰 완료(%s)", ticket.Player.Name, ticket.Faction)
	SpawnService.CharacterSpawned:Fire(ticket.Player, character, ticket.Faction)
	-- 만드는 사이에 이미 죽었다면 지금 처리한다. Spawned 보다 Died 가 먼저 나가지 않도록 Spawned 를 먼저 발화했다.
	if humanoid.Health <= 0 then
		handleDeath(ticket, character)
	end
end

-- 생존 중인 같은 진영의 몸 교체. 기존 스폰 세대와 부활 시간을 유지한다.
function SpawnService.replaceLivingCharacter(player: Player, old: Model, model: Model, frame: CFrame): boolean
	local record = records[player]
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not record or player.Character ~= old or not humanoid or record.Character ~= old then
		return false
	end
	local state = record.State
	if state.Phase ~= "Alive" or state.Faction == nil then
		return false
	end
	local previous = old:FindFirstChildOfClass("Humanoid")
	if not previous or previous.Health <= 0 then
		return false
	end
	local maximum, health = previous.MaxHealth, previous.Health
	local ticket: Ticket = {
		Player = player,
		Record = record,
		Faction = state.Faction,
		Gen = state.Gen,
	}
	record.CharacterJanitor:Cleanup()
	installModel(player, model, frame)
	humanoid.MaxHealth = maximum
	humanoid.Health = health
	record.Character = model
	hookCharacter(ticket, model, humanoid)
	SpawnService.CharacterSpawned:Fire(player, model, ticket.Faction)
	return true
end

local function doSpawn(ticket: Ticket)
	-- 1) 스폰 위치. 공급자가 yield 했을 수 있으니 끝나면 낡았는지 본다.
	local cframe = resolveSpawnCFrame(ticket)
	if isStale(ticket) then
		return
	end
	if cframe == nil then
		failAttempt(ticket, "스폰 위치를 정하지 못했다(임시 패드 없음)")
		return
	end

	-- 2) StreamingEnabled: 스폰 지점 주변을 먼저 불러오게 한다(yield). 실패해도 스폰은 진행한다.
	local streamed, streamError =
		pcall(ticket.Player.RequestStreamAroundAsync, ticket.Player, cframe.Position, Config.Spawn.StreamTimeout)
	if not streamed then
		Log.debug("Spawn", "%s: RequestStreamAroundAsync 실패(무시): %s", ticket.Player.Name, tostring(streamError))
	end
	if isStale(ticket) then
		return
	end

	-- 3) 캐릭터 제작(공급자 모델 → 기본 휴머노이드). 낡았거나 실패했으면 nil.
	local character = createCharacter(ticket, cframe)
	if character == nil then
		return
	end

	-- 4) 확정
	finishSpawn(ticket, character)
end

-- doSpawn 이 예기치 않게 오류를 내도 플레이어가 Spawning 에 영원히 갇히지 않게 재시도 대기로 보낸다.
local function runSpawn(ticket: Ticket)
	local ok, err = xpcall(doSpawn, debug.traceback, ticket)
	if not ok then
		Log.error("Spawn", "%s 스폰 중 예기치 않은 오류: %s", ticket.Player.Name, tostring(err))
		failAttempt(ticket, "예기치 않은 오류")
	end
end

-- 플레이어별 게이트(registerSpawnGate)가 이 플레이어의 스폰을 붙잡는가. 키 순서로 평가해 결정적이다. 상태를 바꾸지 않는다.
-- 게이트 안의 오류는 경고 뒤 "열림"으로 취급한다(스폰이 영원히 막히지 않게). 불리언이 아닌 값도 열림이다. 같은 게이트의 오류 경고는 한 번만 찍는다.
local function isGateHolding(player: Player, faction: string): boolean
	if next(spawnGates) == nil then
		return false
	end
	local keys: { string } = {}
	for key in spawnGates do
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, key in keys do
		local entry = spawnGates[key]
		if entry ~= nil then
			local ok, result = pcall(entry.Fn, player, faction)
			if not ok then
				if not gateWarned[key] then
					gateWarned[key] = true
					Log.warn(
						"Spawn",
						"%s 스폰 게이트 오류, 열림으로 취급한다: %s",
						key,
						tostring(result)
					)
				end
			else
				gateWarned[key] = nil
				if result == true then
					return true
				end
			end
		end
	end
	return false
end

-- 준비된 대기자를 Spawning 으로 올리고 스폰 작업을 별도 스레드에서 시작한다.
-- 게이트(전역 열쇠 spawnHolds, 플레이어별 spawnGates)가 닫혀 있으면 상태를 바꾸지 않고 돌아간다:
-- 대기 단계·SpawnAt·Gen 이 그대로라서 열리면 곧바로 같은 경로로 시작한다.
local function tryBegin(player: Player, record: Record)
	if next(spawnHolds) ~= nil then
		return
	end
	local faction = record.State.Faction
	if faction == nil then
		return
	end
	if isGateHolding(player, faction) then
		return
	end
	local nextState = SpawnFlow.beginSpawn(record.State, serverNow())
	if nextState == nil then
		return
	end
	setState(player, record, nextState)
	local ticket: Ticket = { Player = player, Record = record, Gen = nextState.Gen, Faction = faction }
	task.spawn(runSpawn, ticket)
end

----------------------------------------------------------------------
-- 이벤트 연결
----------------------------------------------------------------------

-- FactionService.FactionChanged: 최초 선택(Joining), 전환(Switching, 현재 캐릭터 제거), 이탈(Unselected, 캐릭터 제거).
local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, _reason: string)
	local record = records[player]
	if record == nil then
		return -- 이미 나간 플레이어(이탈 처리 순서가 뒤바뀐 경우)
	end
	local nextState, effects = SpawnFlow.onFactionChanged(Config.Faction, record.State, newFaction, serverNow())
	setState(player, record, nextState)
	if effects.RemoveCharacter then
		removeCurrentCharacter(player, record)
	end
	tryBegin(player, record) -- 최초 선택은 FirstSpawnDelay 가 0 이라 곧바로 스폰한다
end

function SpawnService.respawnNow(player: Player): boolean
	local record = records[player]
	if record == nil or record.State.Faction == nil then
		return false
	end
	local state = record.State
	if state.Phase == SpawnFlow.Phase.Spawning then
		return true
	end
	if not SpawnFlow.isWaiting(state) then
		setState(player, record, {
			Faction = state.Faction,
			Phase = "Dead",
			Gen = state.Gen + 1,
			SpawnAt = serverNow(),
		})
		removeCurrentCharacter(player, record)
	else
		local nextState = table.clone(state)
		nextState.SpawnAt = serverNow()
		setState(player, record, nextState)
	end
	tryBegin(player, record)
	return true
end

-- 부활/전환 대기 확인은 Heartbeat 하나에서 PollInterval 마다 한다(대기 중인 플레이어만 검사).
-- PollInterval 은 서버 부하를 제어하는 Config 키라서 spawnservice_sim 이 Heartbeat 를 잘게 쪼개도 이 간격이 지켜지는지 확인한다.
local function onHeartbeat(deltaTime: number)
	pollElapsed += deltaTime
	if pollElapsed < Config.Spawn.PollInterval then
		return
	end
	pollElapsed = 0

	local current = serverNow()
	local ready: { Player } = {}
	for player, record in records do
		if SpawnFlow.isReady(record.State, current) then
			table.insert(ready, player)
		end
	end
	-- 스폰 작업을 시작하면(공급자 호출 등) 바깥 코드가 돌 수 있으므로, records 를 순회하는 중에는 시작하지 않는다.
	for _, player in ready do
		local record = records[player]
		if record ~= nil then
			tryBegin(player, record)
		end
	end
end

----------------------------------------------------------------------
-- 공개 조회
----------------------------------------------------------------------

-- SpawnFlow.Phase 값. 알 수 없는 플레이어는 "Unselected".
function SpawnService.getPhase(player: Player): string
	local record = records[player]
	if record == nil then
		return SpawnFlow.Phase.Unselected
	end
	return record.State.Phase
end

-- 대기 중이면 스폰 가능 시각(workspace:GetServerTimeNow 기준), 아니면 0.
function SpawnService.getSpawnAt(player: Player): number
	local record = records[player]
	if record == nil or not SpawnFlow.isWaiting(record.State) then
		return 0
	end
	return record.State.SpawnAt
end

----------------------------------------------------------------------
-- 스폰 게이트(3b, D-073)
----------------------------------------------------------------------

-- 게이트를 닫는다(열쇠 추가). 같은 열쇠를 여러 번 불러도 하나로 친다. key 가 비어 있지 않은 문자열이 아니면 error.
function SpawnService.holdSpawns(key: string)
	if type(key) ~= "string" or key == "" then
		error(
			"SpawnService.holdSpawns: key 는 비어 있지 않은 문자열이어야 한다(" .. typeof(key) .. ")",
			2
		)
	end
	spawnHolds[key] = true
end

-- 열쇠를 제거한다. 모르는 열쇠는 무시한다. 마지막 열쇠였다면 다음 Heartbeat 에 곧바로 대기자를 처리한다(폴링 간격을 기다리지 않는다).
function SpawnService.releaseSpawns(key: string)
	if type(key) ~= "string" or spawnHolds[key] == nil then
		return
	end
	spawnHolds[key] = nil
	if next(spawnHolds) == nil then
		pollElapsed = Config.Spawn.PollInterval
	end
end

-- 게이트가 닫혀 있는가(열쇠가 하나라도 있는가). 플레이어별 게이트(registerSpawnGate)는 보지 않는다(전역 열쇠만).
function SpawnService.isSpawnHeld(): boolean
	return next(spawnHolds) ~= nil
end

----------------------------------------------------------------------
-- 플레이어별 스폰 게이트(5a, D-108)
----------------------------------------------------------------------

-- 플레이어별 스폰 보류 게이트를 등록한다. fn(player, faction) 이 true 면 그 플레이어의 스폰을 시작하지 않는다(대기 상태는 그대로).
-- 같은 key 는 교체한다. 반환 = 해제 함수(그 사이 같은 key 가 교체됐다면 새 게이트를 지우지 않는다). key 가 비어 있지 않은 문자열이 아니거나
-- fn 이 함수가 아니면 error. 괴수 서비스(5a)가 선택 창 동안 괴수 스폰을 붙잡는 데 쓴다.
function SpawnService.registerSpawnGate(key: string, fn: (player: Player, faction: string) -> boolean): () -> ()
	if type(key) ~= "string" or key == "" then
		error(
			"SpawnService.registerSpawnGate: key 는 비어 있지 않은 문자열이어야 한다("
				.. typeof(key)
				.. ")",
			2
		)
	end
	if type(fn) ~= "function" then
		error("SpawnService.registerSpawnGate: fn 은 함수여야 한다(" .. typeof(fn) .. ")", 2)
	end
	local entry: GateEntry = { Fn = fn }
	spawnGates[key] = entry
	gateWarned[key] = nil
	return function()
		if spawnGates[key] == entry then
			spawnGates[key] = nil
			gateWarned[key] = nil
		end
	end
end

-- 게이트가 열렸을 수 있다고 알린다: 다음 Heartbeat 에 폴링 간격을 기다리지 않고 대기자를 다시 검사한다.
function SpawnService.recheckSpawns()
	pollElapsed = Config.Spawn.PollInterval
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function SpawnService.Init(ctx: Context)
	local factionService = ctx.Services.FactionService
	local tools = ctx.Services.DevTools
	spawnPlacementOverride = if tools ~= nil then tools.getSpawnPlacement else nil
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"SpawnService: FactionService.FactionChanged 가 필요하다(Priority 20 이 먼저 Init 되어야 한다)"
	)

	if Players.CharacterAutoLoads then
		-- default.project.json 이 false 로 설정해 두지만(Rojo 로 만든 장소 파일에서 확인함), 동기화가 그 속성을 적용하지 못한 경우에도
		-- 부활이 이 서비스의 대기 규칙대로 동작하도록 코드가 직접 끈다(Script 에서 쓸 수 있는 속성이다). 이미 붙은 캐릭터는 addRecord 가 정리한다.
		Log.warn(
			"Spawn",
			"Players.CharacterAutoLoads 가 true 다. false 여야 해서 코드가 false 로 바꾼다(default.project.json 설정이 적용되지 않았다)"
		)
		Players.CharacterAutoLoads = false
	end

	-- 서비스 수명 연결은 serviceJanitor, 플레이어별 연결은 record.Janitor 가 정리한다.
	serviceJanitor:Cleanup()
	serviceJanitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	serviceJanitor:Add(Players.PlayerAdded:Connect(addRecord))
	serviceJanitor:Add(Players.PlayerRemoving:Connect(removeRecord))
	serviceJanitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 record 를 만든다(그 사이 접속이 빠지지 않는다).
	for _, player in Players:GetPlayers() do
		addRecord(player)
	end
end

function SpawnService.Start()
	createSpawnPads()
end

return SpawnService
