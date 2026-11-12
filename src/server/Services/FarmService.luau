--!strict
-- [서버 서비스 · Priority 86] FarmService: 민간인 파밍 — 집 프록시의 ProximityPrompt·상호작용 굴림·재충전·9a 건물 파괴 연동·장부(차량 권리·개조 부품) 정리·Farm.* 리모트·공개 API.
-- 계약: docs/stages/stage-10a.md §3.6·§6·§7, 결정 D-247~D-250·D-253·D-254. 사양: "맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다. 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다. 파밍 지점은 일정 시간 뒤 다시 채워진다(Config)."
--
-- 이 파일은 얇은 연결부다. 규칙(지점 상태·검사 순서·획득 표 굴림·장부)은 순수 모듈 Logic/{FarmSite,FarmLoot,FarmLedger} 가 한다. 집 프록시 찾기·프롬프트 만들기는 server/Farm/FarmSites(서비스 폴더 밖 도우미).
-- 여기서는 Roblox 사건(Triggered·Heartbeat·MapService.Ready·SpawnService.CharacterDied·FactionChanged·PlayerRemoving·VehicleService.Destroyed·DestructionService 신호) ↔ 규칙 호출 + 결과 적용(무기 지급·장부·프롬프트·리모트·시그널)만 한다.
--
-- [핵심 불변식]
--   - 파밍 지점 = 마을 집(Config.Farm.Site.Kind) 하나당 1곳. 새 파트를 만들지 않는다: 3b 집 프록시 파트(Tag.MapBuilding + Attr.BuildingId)에 ProximityPrompt 를 붙이고 Tag.FarmSite 를 단다(파트 예산).
--   - 상호작용(Triggered)은 한 동기 구간이다(yield 없음): 입력 모으기 → FarmSite.check → 굴림 → 지급 → 지점 소모 → Farm.Result/Farm.State. 클라이언트는 어떤 결과도 정하지 못한다(리모트가 아니라 서버 이벤트).
--     프롬프트의 Enabled 는 표시용이다. 판정은 항상 상호작용 시점의 서버 사실(진영·거리·지점 상태·쿨다운·DestructionService.getSite)이 정본이다.
--   - 무기는 WeaponService.giveWeapon(…, Farmed) 로 4단계 로드아웃에 들어가고 사망·전환·이탈 정리는 WeaponService 가 이미 한다(여기서 clearFarmed 를 다시 부르지 않는다 — 이중 정리 금지).
--     차량 권리·부품은 이 서비스의 서버 메모리 장부(FarmLedger)에만 있다: 영속 저장 안 함, DataService 를 쓰지 않는다. 정리(사망·진영 전환·이탈)는 이 서비스 한 곳이 한다.
--   - 파밍 차량 권리는 그 차량(Attr VehicleFarmed = 장부 세대)이 파괴되면 1개 소멸한다. Resummon·서버 디스폰은 권리를 지우지 않는다(차량을 거두었을 뿐).
--   - 서비스끼리 require 하지 않는다(ctx.Services). 없는 서비스는 그 입력만 건너뛴다. Heartbeat 연결은 하나(재충전 누적기), 연결은 Janitor. Init 은 대기하지 않는다.
--
-- 시그널(모듈 로드 시점에 만든다 — 다른 서비스가 Init 에서 바로 :Connect 해도 된다):
--   Farmed:        :Connect(function(player, kind, itemId, siteId) end)   kind = Names.FarmResult 의 Weapon|Vehicle|Mod. 파밍 성공(지점 소모 직후)
--   LedgerChanged: :Connect(function(player, reason) end)                 reason = "Add"|"Consume"|"Clear"
--   Cleared:       :Connect(function(player, reason, removed) end)        reason = "Died"|"Faction"|"Left". 장부 정리(항목 0개여도 세대는 오른다)
--
-- getCounters(): Sites(지금 지점 수) · Interactions(처리한 Triggered 수) · Rejected({ [Code] = 수 }, 모든 거절 코드 — Empty·NoLoot·Failed 포함) · Loots({ Weapon, Vehicle, Mod }, 성공한 획득) ·
--   Empty(빈 지점에 건 상호작용 수, Rejected.Empty 와 같은 값) · Refills(재충전 수) · Cleared(장부 정리 수) · Notices(본인에게 보낸 거절 안내 수).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local UnlockCatalog = require(Shared:WaitForChild("UnlockCatalog"))
local Logic = Shared:WaitForChild("Logic")
local FarmLedger = require(Logic:WaitForChild("FarmLedger"))
local FarmLoot = require(Logic:WaitForChild("FarmLoot"))
local FarmSite = require(Logic:WaitForChild("FarmSite"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

-- 도우미 모듈은 서버 폴더의 Farm 아래(서비스 폴더 밖)에 있다. 서비스 ↔ 자기 도우미라서 require 해도 된다(VehicleService 와 같은 규약).
local FarmFolder = script.Parent.Parent:WaitForChild("Farm")
local FarmSites = require(FarmFolder:WaitForChild("FarmSites"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type SiteRecord = {
	State: FarmSite.SiteState,
	Part: BasePart,
	Prompt: ProximityPrompt,
	X: number,
	Z: number,
}

type PlayerRecord = {
	Ledger: FarmLedger.Ledger,
	LastFarmAt: number?, -- 마지막 파밍 성공 시각(플레이어 쿨다운)
	LastNoticeAt: number?, -- 마지막 거절 안내 시각(연타 방어)
	StateSeq: number, -- 이 플레이어에게 마지막으로 발급한 Farm.State·Farm.GetState 번호(진단용)
	Left: boolean, -- 진영 서비스의 Left 알림으로 이미 이탈 정리를 했다(뒤따르는 PlayerRemoving 이 다시 정리하지 않는다)
}

export type Snapshot = {
	Seq: number,
	Vehicles: { [string]: number },
	Mods: { [string]: number },
	CooldownEndsAt: number,
	CurrentVehicleId: string?,
}

type Counters = {
	Sites: number,
	Interactions: number,
	Rejected: { [string]: number },
	Loots: { [string]: number }, -- 키 = Weapon|Vehicle|Mod
	Empty: number,
	Refills: number,
	Cleared: number,
	Notices: number,
}

local FarmService = {}
FarmService.Name = "FarmService"
FarmService.Priority = 86

FarmService.Farmed = Signal.new()
FarmService.LedgerChanged = Signal.new()
FarmService.Cleared = Signal.new()

local LOG_TAG = "Farm"
local PHASE_ALIVE = "Alive"
local ROOT_PART = "HumanoidRootPart"
local STATE_INTACT = "Intact" -- DestructionService.getSite(id).State 의 정상 상태 이름
local FACTION_CIVILIAN: string = Names.Faction.Civilian
local KIND_WEAPON: string = Names.FarmResult.Weapon
local LEDGER_ADD = "Add"
local LEDGER_CONSUME = "Consume"
local LEDGER_CLEAR = "Clear"
local CLEAR_DIED = "Died"
local CLEAR_FACTION = "Faction"
local CLEAR_LEFT = "Left"
local FACTION_SWITCH_REASON = "Switch"
local FACTION_LEFT_REASON = "Left"
local CODE = FarmSite.Code

local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local siteJanitor = Janitor.new() -- 지점의 프롬프트·연결·태그(맵 재생성·Init 재호출 때 통째로 비운다)
local services: { [string]: any } = {}
local sites: { [string]: SiteRecord } = {}
local siteOrder: { string } = {} -- 지점 Id 순(getSites 가 이 순서로 돌려준다)
local emptyStates: { [string]: FarmSite.SiteState } = {} -- Empty 인 지점의 상태만(재충전 틱이 이것만 본다 — 비어 있으면 즉시 반환)
local players: { [Player]: PlayerRecord } = {}
local builtPlan: any = nil -- 지점을 만든 계획(Start 의 중복 생성을 건너뛰는 데 쓴다)
local stateSeq = 0 -- 서버 전역 단조 증가 번호(Farm.State 푸시·Farm.GetState 응답이 같은 카운터를 쓴다)
local refillElapsed = 0 -- 재충전 확인 누적기(주기 = Config.Farm.Refill.CheckInterval)
local entries: { FarmLoot.Entry } = {} -- 획득 표(Init 에서 한 번 만든다)
local randomFn: (() -> number)? = nil -- 시험이 주입한 난수(nil = 기본 Random)
local defaultRandom: Random? = nil
local counters: Counters = {
	Sites = 0,
	Interactions = 0,
	Rejected = {},
	Loots = { Weapon = 0, Vehicle = 0, Mod = 0 },
	Empty = 0,
	Refills = 0,
	Cleared = 0,
	Notices = 0,
}

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local factionService: any = nil
local spawnService: any = nil
local mapService: any = nil
local shopService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Farm.VerboseLog then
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

-- 재충전 시각 배율(Debug). 양의 유한수가 아니면 1(진단 값이 규칙을 깨지 않게)
local function refillTimeScale(): number
	local scale: any = Config.Debug.Farm.RefillTimeScale
	local tools = services.DevTools
	if type(scale) ~= "number" or scale ~= scale or scale <= 0 or scale == math.huge then
		return 1
	end
	return scale * (if tools ~= nil then tools.timeScale() else 1)
end

-- 집이 온전한가: 9a 가 모르는 건물(nil)이거나 State == "Intact" 면 true. 부서지는 중·부서짐이면 false(복구되면 다시 true)
local function isIntact(siteId: string): boolean
	local destruction = services.DestructionService
	if destruction == nil or type(destruction.getSite) ~= "function" then
		return true
	end
	local info = destruction.getSite(siteId)
	return info == nil or info.State == STATE_INTACT
end

local function nextRandom(): number
	local injected = randomFn
	if injected ~= nil then
		return injected()
	end
	local random = defaultRandom
	if random == nil then
		random = Random.new()
		defaultRandom = random
	end
	return (random :: Random):NextNumber()
end

----------------------------------------------------------------------
-- 플레이어 장부·리모트
----------------------------------------------------------------------

local function ensurePlayer(player: Player): PlayerRecord
	local record = players[player]
	if record == nil then
		record = { Ledger = FarmLedger.newLedger(), LastFarmAt = nil, LastNoticeAt = nil, StateSeq = 0, Left = false }
		players[player] = record
	end
	return record
end

-- 스냅샷 한 장(Farm.GetState 응답·Farm.State 푸시 공용). 번호는 서버 전역 단조 증가다. 쿨다운·현재 차량은 VehicleService.getSummonInfo(없으면 0·nil)
local function buildSnapshot(player: Player, record: PlayerRecord): Snapshot
	stateSeq += 1
	record.StateSeq = stateSeq
	local view = FarmLedger.snapshot(record.Ledger)
	local vehicleService = services.VehicleService
	local info = if vehicleService ~= nil and type(vehicleService.getSummonInfo) == "function"
		then vehicleService.getSummonInfo(player)
		else nil
	return {
		Seq = stateSeq,
		Vehicles = view.Vehicles,
		Mods = view.Mods,
		CooldownEndsAt = if info ~= nil then info.CooldownEndsAt else 0,
		CurrentVehicleId = if info ~= nil then info.CurrentVehicleId else nil,
	}
end

local function pushState(player: Player, record: PlayerRecord)
	Net.fireClient(Names.Remote.FarmState, player, buildSnapshot(player, record))
end

local function sendResult(player: Player, payload: { Kind: string, ItemId: string?, Code: string })
	Net.fireClient(Names.Remote.FarmResult, player, payload)
end

-- Farm.GetState 응답: 접속 중인 살아 있는 민간인만(아니면 nil). 클라이언트가 보낸 인자는 받지도 않는다.
local function getStateFor(player: Player): Snapshot?
	local record = players[player]
	if record == nil or player.Parent ~= Players then
		return nil
	end
	if factionService.getFaction(player) ~= FACTION_CIVILIAN then
		return nil
	end
	if not isAlive(player, humanoidOf(player.Character)) then
		return nil
	end
	return buildSnapshot(player, record)
end

----------------------------------------------------------------------
-- 상호작용(ProximityPrompt.Triggered) — 한 동기 구간
----------------------------------------------------------------------

-- 거절 한 건: 카운터 + (안내 간격이 지났으면) 본인에게 Farm.Result. 지점·플레이어 쿨다운은 건드리지 않는다.
-- WrongFaction(군인·괴수·진영 없는 사람이 집 프롬프트를 누름)은 카운터만 올리고 안내를 보내지 않는다 — 집 프롬프트는 모든 진영에게 보이지만
-- 파밍 토스트는 민간인 HUD 용이라, 군인에게 가면 '스폰 위치' 버튼·기지 알림 토스트를 가린다(10a 리뷰).
local function reject(player: Player, record: PlayerRecord, code: string)
	bump(counters.Rejected, code)
	if code == CODE.Empty then
		counters.Empty += 1
	end
	if code == CODE.WrongFaction then
		verbose("%s 파밍 거절: %s(안내 없음)", player.Name, code)
		return
	end
	local now = serverNow()
	if FarmSite.shouldNotify(Config.Farm, now, record.LastNoticeAt) then
		record.LastNoticeAt = now
		counters.Notices += 1
		sendResult(player, {
			Kind = if code == CODE.Empty then Names.FarmResult.Empty else Names.FarmResult.Rejected,
			ItemId = nil,
			Code = code,
		})
	end
	verbose("%s 파밍 거절: %s", player.Name, code)
end

-- 이번 굴림에서 뺄 상품을 정하고 굴린다(FarmLoot). 해금한 상품·보유 무기·슬롯 가득·장부 상한 도달분이 빠진다. 고를 것이 없으면 nil.
local function rollLoot(player: Player, record: PlayerRecord): FarmLoot.Entry?
	local weaponIds: { string } = {}
	local slotCount = 0
	local weaponService = services.WeaponService
	if weaponService ~= nil then
		local loadout = weaponService.getLoadout(player)
		if loadout ~= nil then
			for _, slot in loadout.Slots do
				table.insert(weaponIds, slot.WeaponId)
			end
			slotCount = #loadout.Slots
		end
	end
	local unlocked: { [string]: boolean } = {}
	if shopService ~= nil then
		for _, entry in entries do
			if shopService.isUnlocked(player, entry.Id) == true then
				unlocked[entry.Id] = true
			end
		end
	end
	local vehicleCounts, modCounts = FarmLedger.counts(record.Ledger)
	local excluded = FarmLoot.excludedIds(Config.Farm.Loot, entries, {
		Unlocked = unlocked,
		WeaponIds = weaponIds,
		WeaponSlotsFull = slotCount >= Config.Combat.MaxSlots,
		VehicleCounts = vehicleCounts,
		ModCounts = modCounts,
	})
	local forced: any = Config.Debug.Farm.ForceItemId
	if type(forced) == "string" and forced ~= "" then
		local entry = FarmLoot.force(entries, forced, excluded)
		if entry ~= nil then
			return entry
		end -- 제외됐으면 정상 굴림으로
	end
	return FarmLoot.roll(entries, nextRandom, excluded)
end

local function onTriggered(siteId: string, player: Player)
	local site = sites[siteId]
	if site == nil or player.Parent ~= Players then
		return
	end
	local record = ensurePlayer(player)
	counters.Interactions += 1

	-- ① 입력 모으기(서버 사실만)
	local now = serverNow()
	local character = player.Character
	local humanoid = humanoidOf(character)
	local root = if character ~= nil then rootOf(character) else nil
	local distance = math.huge
	local heightGap = math.huge
	if root ~= nil then
		local position = root.Position
		local center = site.Part.Position
		local dx, dz = position.X - center.X, position.Z - center.Z
		distance = math.sqrt(dx * dx + dz * dz)
		heightGap = math.abs(position.Y - center.Y)
	end
	local plan = if mapService ~= nil then mapService.getPlan() else nil
	local code = FarmSite.check(Config.Farm, {
		Site = site.State,
		Faction = factionService.getFaction(player),
		Alive = isAlive(player, humanoid),
		Ready = plan ~= nil and not (spawnService ~= nil and spawnService.isSpawnHeld() == true),
		Now = now,
		LastFarmAt = record.LastFarmAt,
		Distance = distance,
		HeightGap = heightGap,
		Intact = isIntact(siteId),
	})

	-- ② 거절
	if code ~= CODE.Ok then
		reject(player, record, code)
		return
	end

	-- ③ 굴림(고를 것이 없으면 지점·쿨다운을 쓰지 않고 거절)
	local entry = rollLoot(player, record)
	if entry == nil then
		reject(player, record, CODE.NoLoot)
		return
	end

	-- ④ 적용(실패하면 지점·쿨다운을 쓰지 않는다)
	local ledgerChanged = false
	if entry.Kind == KIND_WEAPON then
		local weaponService = services.WeaponService
		local given = false
		if weaponService ~= nil then
			given = weaponService.giveWeapon(player, entry.Id, Names.WeaponSource.Farmed) == true
		end
		if not given then
			reject(player, record, CODE.Failed)
			return
		end
	else
		if FarmLedger.add(Config.Farm, record.Ledger, entry.Kind, entry.Id) ~= FarmLedger.Code.Ok then
			reject(player, record, CODE.Failed)
			return
		end
		ledgerChanged = true
	end

	-- ⑤ 확정: 지점 소모·프롬프트 끄기·쿨다운·카운터·Farm.Result·(장부가 바뀌었으면) Farm.State·시그널
	site.State = FarmSite.take(Config.Farm, site.State, now, refillTimeScale())
	emptyStates[siteId] = site.State
	site.Prompt.Enabled = false
	record.LastFarmAt = now
	bump(counters.Loots, entry.Kind)
	sendResult(player, { Kind = entry.Kind, ItemId = entry.Id, Code = CODE.Ok })
	if ledgerChanged then
		pushState(player, record)
	end
	verbose("%s 파밍 %s %s (지점 %s)", player.Name, entry.Kind, entry.Id, siteId)
	FarmService.Farmed:Fire(player, entry.Kind, entry.Id, siteId)
	if ledgerChanged then
		FarmService.LedgerChanged:Fire(player, LEDGER_ADD)
	end
end

----------------------------------------------------------------------
-- 지점 만들기·정리·재충전
----------------------------------------------------------------------

-- 이전 지점의 프롬프트·연결·태그를 전부 비운다(맵 재생성·Init 재호출). 멱등.
local function clearSites()
	siteJanitor:Cleanup()
	sites = {}
	siteOrder = {}
	emptyStates = {}
	builtPlan = nil
	counters.Sites = 0
end

-- force = false(Start)면 같은 계획으로 이미 만들었을 때 건너뛴다(멱등). force = true(MapService.Ready)면 맵이 다시 만들어진 것이므로 새로 만든다.
local function buildSites(force: boolean)
	if mapService == nil then
		return
	end
	local plan: any = mapService.getPlan()
	if plan == nil then
		return
	end
	if not force and builtPlan == plan then
		return
	end
	clearSites()
	local list = FarmSite.sitesFromPlan(Config.Farm, plan.Buildings or {})
	local proxies = FarmSites.collectProxies()
	local missing = 0
	local firstMissing: string? = nil
	for _, entry in list do
		local part = proxies[entry.Id]
		if part == nil then
			missing += 1
			firstMissing = firstMissing or entry.Id
			continue
		end
		local siteId = entry.Id
		FarmSites.mark(part)
		siteJanitor:Add(function()
			FarmSites.unmark(part)
		end)
		local prompt = FarmSites.createPrompt(part, isIntact(siteId))
		siteJanitor:Add(prompt.Triggered:Connect(function(player: Player)
			onTriggered(siteId, player)
		end))
		siteJanitor:Add(prompt)
		sites[siteId] = { State = FarmSite.newState(siteId), Part = part, Prompt = prompt, X = entry.x, Z = entry.z }
		table.insert(siteOrder, siteId)
	end
	builtPlan = plan
	counters.Sites = #siteOrder
	if missing > 0 then
		Log.warn(
			LOG_TAG,
			"집 프록시가 없는 파밍 지점 %d 곳을 건너뛴다(예: %s)",
			missing,
			tostring(firstMissing)
		)
	end
	verbose("지점 생성: %d 곳(프록시 없음 %d)", #siteOrder, missing)
end

-- 한 지점을 다시 채운다(재충전 틱·forceRefill 공용). 프롬프트는 집이 온전할 때만 켠다. 다시 채운 적이 있으면 true
local function refillSite(siteId: string): boolean
	local site = sites[siteId]
	emptyStates[siteId] = nil
	if site == nil or site.State.Phase ~= FarmSite.Phase.Empty then
		return false
	end
	site.State = FarmSite.refill(site.State)
	site.Prompt.Enabled = isIntact(siteId)
	counters.Refills += 1
	verbose("지점 %s 재충전", siteId)
	return true
end

-- Heartbeat 한 곳: 누적기가 Refill.CheckInterval 을 넘을 때만 확인한다. 빈 지점이 없으면 즉시 반환.
local function onHeartbeat(deltaTime: number)
	refillElapsed += deltaTime
	local interval = Config.Farm.Refill.CheckInterval
	if refillElapsed < interval then
		return
	end
	refillElapsed %= interval
	if next(emptyStates) == nil then
		return
	end
	for _, siteId in FarmSite.dueIds(Config.Farm, emptyStates, serverNow(), refillTimeScale()) do
		refillSite(siteId)
	end
end

local function onMapReady(ok: any)
	if ok == false then
		clearSites() -- 맵 생성 실패: 지점도 없다
	else
		buildSites(true) -- 맵이 (다시) 만들어졌다: 새 지점
	end
end

-- 9a: 집이 부서지면 프롬프트를 끈다(표시용 — 판정은 상호작용 시 getSite 가 정본). 지점 상태(Phase)는 부서짐과 무관하게 유지된다.
local function onPiecesRemoved(siteId: any)
	local site = if type(siteId) == "string" then sites[siteId] else nil
	if site ~= nil then
		site.Prompt.Enabled = false
	end
end

-- 9a: 복구되면 비어 있지 않은 지점의 프롬프트를 다시 켠다(비운 지점은 재충전 때 켜진다).
local function onSiteRestored(siteId: any)
	local site = if type(siteId) == "string" then sites[siteId] else nil
	if site ~= nil then
		site.Prompt.Enabled = site.State.Phase == FarmSite.Phase.Ready
	end
end

----------------------------------------------------------------------
-- 장부 정리(사망·진영 전환·이탈)와 파밍 차량 권리 소멸
----------------------------------------------------------------------

-- 장부를 비운다(항목이 없어도 세대는 오른다). 무기는 4단계 WeaponService 가 같은 신호로 이미 지운다(여기서 건드리지 않는다).
-- push = 지금도 접속 중인 사람에게 장부가 비었음을 알린다(이탈이면 보낼 곳이 없다).
local function clearLedger(player: Player, reason: string, push: boolean)
	local record = players[player]
	if record == nil then
		return
	end
	local removed = FarmLedger.clear(record.Ledger)
	counters.Cleared += 1
	if removed > 0 and push then
		pushState(player, record)
	end
	verbose("%s 장부 정리(%s): %d 개", player.Name, reason, removed)
	if removed > 0 then
		FarmService.LedgerChanged:Fire(player, LEDGER_CLEAR)
	end
	FarmService.Cleared:Fire(player, reason, removed)
end

local function onCharacterDied(player: Player)
	clearLedger(player, CLEAR_DIED, true)
end

local function onFactionChanged(player: Player, _newFaction: string?, _oldFaction: string?, reason: string)
	if reason == FACTION_SWITCH_REASON then
		clearLedger(player, CLEAR_FACTION, true)
	elseif reason == FACTION_LEFT_REASON then
		clearLedger(player, CLEAR_LEFT, false)
		local record = players[player]
		if record ~= nil then
			record.Left = true
		end
	end
end

local function onPlayerRemoving(player: Player)
	local record = players[player]
	if record == nil then
		return
	end
	if not record.Left then
		clearLedger(player, CLEAR_LEFT, false)
	end
	players[player] = nil
end

-- 파밍 권리로 소환한 차량(Attr VehicleFarmed = 세대)이 파괴되면 그 소유자 장부에서 권리 1개를 지운다. 세대가 다르거나(이미 정리됨)·장부가 없으면 아무 일도 없다.
local function onVehicleDestroyed(vehicle: Instance, _attacker: any, ownerUserId: any)
	local epoch = vehicle:GetAttribute(Names.Attr.VehicleFarmed)
	if type(epoch) ~= "number" then
		return
	end
	local vehicleId = vehicle:GetAttribute(Names.Attr.VehicleId)
	local userId = if type(ownerUserId) == "number" then ownerUserId else vehicle:GetAttribute(Names.Attr.OwnerUserId)
	if type(vehicleId) ~= "string" or type(userId) ~= "number" then
		return
	end
	local owner = Players:GetPlayerByUserId(userId)
	local record = if owner ~= nil then players[owner] else nil
	if owner == nil or record == nil then
		return
	end
	if FarmLedger.consume(record.Ledger, FarmLedger.Kind.Vehicle, vehicleId, epoch) then
		verbose("%s 파밍 차량 파괴: 권리 1개 소멸(%s)", owner.Name, vehicleId)
		pushState(owner, record)
		FarmService.LedgerChanged:Fire(owner, LEDGER_CONSUME)
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 장부에 그 차량 권리가 1개 이상 있는가. VehicleService 가 민간 소환 때 부른다.
function FarmService.hasVehicleRight(player: Player, vehicleId: any): boolean
	local record = players[player]
	return record ~= nil and FarmLedger.hasVehicle(record.Ledger, vehicleId)
end

-- 장부 세대(접속 전이면 0). 파밍 소환 때 차량의 Attr VehicleFarmed 에 쓴다.
function FarmService.getEpoch(player: Player): number
	local record = players[player]
	return if record ~= nil then record.Ledger.Epoch else 0
end

-- 장부 복사본(없으면 빈 표). 10b 가 읽는다.
function FarmService.getInventory(player: Player): { Vehicles: { [string]: number }, Mods: { [string]: number } }
	local record = players[player]
	if record == nil then
		return { Vehicles = {}, Mods = {} }
	end
	return FarmLedger.snapshot(record.Ledger)
end

function FarmService.getModCount(player: Player, modId: any): number
	local record = players[player]
	if record == nil then
		return 0
	end
	return FarmLedger.count(record.Ledger, FarmLedger.Kind.Mod, modId)
end

-- 10b 설치용(서버 전용): 장부 부품 1개를 소모한다. 없으면 false. 성공하면 Farm.State 푸시 + LedgerChanged("Consume").
function FarmService.consumeMod(player: Player, modId: any): boolean
	local record = players[player]
	if record == nil then
		return false
	end
	if not FarmLedger.consume(record.Ledger, FarmLedger.Kind.Mod, modId, nil) then
		return false
	end
	pushState(player, record)
	FarmService.LedgerChanged:Fire(player, LEDGER_CONSUME)
	return true
end

-- 시험·Studio 전용: kind "Vehicle"|"Mod" 는 장부에 더하고(FarmLedger.Code), "Weapon" 은 WeaponService.giveWeapon(Farmed). 접속 전이면 (false, "Invalid").
function FarmService.grantForTest(player: Player, kind: string, itemId: string): (boolean, string)
	local record = players[player]
	if record == nil then
		return false, CODE.Invalid
	end
	if kind == KIND_WEAPON then
		local weaponService = services.WeaponService
		if weaponService == nil then
			return false, CODE.Failed
		end
		return weaponService.giveWeapon(player, itemId, Names.WeaponSource.Farmed)
	end
	local code = FarmLedger.add(Config.Farm, record.Ledger, kind, itemId)
	if code ~= FarmLedger.Code.Ok then
		return false, code
	end
	pushState(player, record)
	FarmService.LedgerChanged:Fire(player, LEDGER_ADD)
	return true, code
end

-- 시험용 난수 주입(nil = 기본 Random). 반환은 [0, 1) 이어야 한다. 굴림은 한 번에 난수 하나를 쓴다.
function FarmService.setRandom(fn: (() -> number)?)
	randomFn = fn
end

-- 지점 목록(Id 순 복사본, 진단·시험). Enabled = 지금 프롬프트가 켜져 있는가
function FarmService.rescaleRefills(ratio: number)
	local now = serverNow()
	for id, state in emptyStates do
		local at = state.RefillAt
		if at ~= nil then
			local updated = table.clone(state)
			updated.RefillAt = now + math.max(0, at - now) * ratio
			emptyStates[id] = updated
			sites[id].State = updated
		end
	end
end

function FarmService.getSites(): { { Id: string, Phase: string, RefillAt: number?, Enabled: boolean } }
	local list: { { Id: string, Phase: string, RefillAt: number?, Enabled: boolean } } = {}
	for _, siteId in siteOrder do
		local site = sites[siteId]
		if site ~= nil then
			table.insert(
				list,
				{ Id = siteId, Phase = site.State.Phase, RefillAt = site.State.RefillAt, Enabled = site.Prompt.Enabled }
			)
		end
	end
	return list
end

-- 시험용: 그 지점을 즉시 다시 채운다. 비어 있던 지점을 채웠으면 true(모르는 지점·이미 찬 지점은 false)
function FarmService.forceRefill(siteId: string): boolean
	return refillSite(siteId)
end

function FarmService.getCounters(): Counters
	return {
		Sites = counters.Sites,
		Interactions = counters.Interactions,
		Rejected = table.clone(counters.Rejected),
		Loots = table.clone(counters.Loots),
		Empty = counters.Empty,
		Refills = counters.Refills,
		Cleared = counters.Cleared,
		Notices = counters.Notices,
	}
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function FarmService.Init(ctx: Context)
	services = ctx.Services
	factionService = services.FactionService
	spawnService = services.SpawnService
	mapService = services.MapService
	shopService = services.ShopService
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"FarmService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	clearSites()
	refillElapsed = 0
	entries = FarmLoot.entries(Config.Farm.Loot, UnlockCatalog.Items)

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다. 요청은 이름마다 핸들러가 하나라 Init 을 다시 불러도 겹치지 않는다.
	Net.event(Names.Remote.FarmState)
	Net.event(Names.Remote.FarmResult)
	Net.onServerInvoke(Names.Remote.FarmGetState, function(player: Player): any?
		return getStateFor(player)
	end)

	janitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	if spawnService ~= nil and spawnService.CharacterDied ~= nil then
		janitor:Add(spawnService.CharacterDied:Connect(onCharacterDied))
	end
	if mapService ~= nil and mapService.Ready ~= nil then
		janitor:Add(mapService.Ready:Connect(onMapReady))
	end
	local vehicleService = services.VehicleService
	if vehicleService ~= nil and vehicleService.Destroyed ~= nil then
		janitor:Add(vehicleService.Destroyed:Connect(onVehicleDestroyed))
	end
	local destruction = services.DestructionService
	if destruction ~= nil then
		if destruction.PiecesRemoved ~= nil then
			janitor:Add(destruction.PiecesRemoved:Connect(onPiecesRemoved))
		end
		if destruction.SiteRestored ~= nil then
			janitor:Add(destruction.SiteRestored:Connect(onSiteRestored))
		end
	end
	janitor:Add(Players.PlayerAdded:Connect(ensurePlayer))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 장부를 만든다
	for _, player in Players:GetPlayers() do
		ensurePlayer(player)
	end
end

-- 맵이 이미 준비돼 있으면 지금 지점을 만든다(아니면 MapService.Ready 가 부른다). 멱등.
function FarmService.Start(_ctx: Context?)
	if mapService ~= nil and type(mapService.isReady) == "function" and mapService.isReady() == true then
		buildSites(false)
	end
end

return FarmService
