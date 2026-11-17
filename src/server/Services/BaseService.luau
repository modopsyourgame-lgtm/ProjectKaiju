--!strict
-- [서버 서비스 · Priority 71] BaseService: 기지 구조물 HP 장부·반파/30분 재건 상태 기계·괴수 근접 → 구조물 피해·복제 Attribute·군인 알림·신호.
-- 계약: docs/stages/stage-8.md §3.8·§6·§7, 결정 D-202~D-208·D-214. 사양: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다." / "소총은 파괴하지 못한다."
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈이 한다: Logic/BaseLedger(HP 장부·클램프·종류 거름·복제 스로틀), Logic/BaseStatus(반파·재건 상태 기계), Logic/StructureMelee(근접 부채꼴 ∩ 구조물 상자).
-- 여기서는 Roblox 사실(MapService 계획·구조물 인스턴스·MonsterService.Attacked·서버 시각·접속자)을 순수 규칙의 입력으로 바꾸고 결과(Attribute·알림·신호)를 적용한다.
--
-- [핵심 불변식]
--   - 구조물 HP 는 서버 메모리 장부가 정본이다. 피해는 damageStructure 한 곳으로만 들어온다(클라이언트 리모트 없음). Attribute 는 표시·접속 늦은 군인용이다.
--   - 소총(Bullet)·환경(Environment) 피해 종류는 damageStructure 입구에서 막힌다(Config.Base.DamageKinds). 구조물 HP 0 이어도 인스턴스는 그대로 있다(조각 파괴는 9단계).
--   - 반파는 합계 비율 <= HalfDestroyedRatio 가 되는 순간 한 번만(반파 중 추가 피해는 타이머를 늘리지 않는다). 재건은 RebuildAt 도래 때 Heartbeat 누적기 하나(CheckInterval)가 확인해 장부를 전부 복구한다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). 없는 서비스(MapService·MonsterService·FactionService)는 그 기능만 건너뛴다. Heartbeat 연결은 하나, 연결은 Janitor 로 모아 Init 재호출에도 겹치지 않는다. 대기 금지.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Logic = Shared:WaitForChild("Logic")
local BaseLedger = require(Logic:WaitForChild("BaseLedger"))
local BaseStatus = require(Logic:WaitForChild("BaseStatus"))
local StructureMelee = require(Logic:WaitForChild("StructureMelee"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

export type DamageSource = { Kind: string, Attacker: Player?, Detail: string? }

type Counters = {
	Damaged: number,
	DamageTotal: number,
	Ignored: { [string]: number },
	HalfDestroyed: number,
	Rebuilt: number,
	MeleeAttacks: number,
	MeleeHits: number,
	Notified: number,
	AttrWrites: number,
	Ticks: number,
}

local LOG_TAG = "Base"
local KIND_MELEE: string = Names.DamageKind.Melee
local EVENT_HALF_DESTROYED: string = Names.BaseEvent.HalfDestroyed
local EVENT_REBUILT: string = Names.BaseEvent.Rebuilt
local STATE_HALF_DESTROYED: string = Names.BaseState.HalfDestroyed
local IGNORED_NOT_READY = "NotReady"
local IGNORED_KIND = "Kind"
local IGNORED_UNKNOWN = "Unknown"
local IGNORED_INVALID = "Invalid"
local IGNORED_DEAD = "Dead"

local BaseService = {}
BaseService.Name = "BaseService"
BaseService.Priority = 71

-- 모듈 로드 시점에 만들어 두므로 다른 서비스(9단계 건물 파괴 등)가 Init 에서 바로 :Connect 해도 된다.
--   StructureDamaged: :Connect(function(structureId: string, hpBefore: number, hpAfter: number, source: DamageSource) end)   실제로 HP 가 줄 때마다(피해 > 0)
--   BaseHalfDestroyed: :Connect(function(baseId: string) end)   반파 진입 순간 한 번(StructureDamaged 뒤)
--   BaseRebuilt: :Connect(function(baseId: string) end)   재건 시각 도래 → 장부를 전부 복구한 뒤 한 번(9단계가 조각을 복원한다)
BaseService.StructureDamaged = Signal.new()
BaseService.BaseHalfDestroyed = Signal.new()
BaseService.BaseRebuilt = Signal.new()

type StructureEntry = {
	Id: string,
	BaseId: string,
	Box: StructureMelee.Box, -- 계획(Center·Yaw·Size)과 지면 높이로 만든 근접 판정 상자(Alive 는 공격마다 HP 로 갱신)
	Instance: Instance?, -- Tag.BaseStructure + Attr.StructureId 로 찾은 인스턴스(없어도 장부는 동작한다)
}

local janitor = Janitor.new()
local services: { [string]: any } = {}

local ledger: BaseLedger.Ledger? = nil
local builtPlan: any = nil -- 장부를 만든 계획(Start 의 중복 build 를 건너뛰는 데 쓴다)
local statuses: { [string]: BaseStatus.Status } = {}
local entries: { [string]: StructureEntry } = {} -- 구조물 Id → 항목
local entryOrder: { StructureEntry } = {} -- 계획 순서(근접 판정 상자 목록)
local baseFolders: { [string]: Instance } = {} -- 기지 Id → Workspace.Map.Bases.<BaseId>
local structurePublished: { [string]: BaseLedger.PublishState } = {} -- 마지막으로 쓴 StructureHpRatio
local basePublished: { [string]: BaseLedger.PublishState } = {} -- 마지막으로 쓴 BaseHpRatio
local structureDirty: { [string]: boolean } = {} -- 비율 Attribute 가 밀린 구조물(틱이 마저 쓴다)
local baseDirty: { [string]: boolean } = {}
local accumulator = 0
local counters: Counters = {
	Damaged = 0,
	DamageTotal = 0,
	Ignored = {},
	HalfDestroyed = 0,
	Rebuilt = 0,
	MeleeAttacks = 0,
	MeleeHits = 0,
	Notified = 0,
	AttrWrites = 0,
	Ticks = 0,
}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Base.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

local function ignore(reason: string)
	counters.Ignored[reason] = (counters.Ignored[reason] or 0) + 1
end

-- 반파·재건 상태 기계 설정(Config.Base + Debug.Base.RebuildTimeScale). 재건 시간 배율은 Studio 에서 30분을 줄여 보려는 진단 값이다(비정상 값은 1 로 본다).
local function statusConfig(): BaseStatus.Cfg
	local scale: any = Config.Debug.Base.RebuildTimeScale
	local tools = services.DevTools

	if type(scale) ~= "number" or scale ~= scale or scale <= 0 or scale == math.huge then
		scale = 1
	end
	return {
		HalfDestroyedRatio = Config.Base.HalfDestroyedRatio,
		RebuildSeconds = Config.Base.RebuildSeconds * scale * (if tools ~= nil then tools.timeScale() else 1),
	}
end

local function setAttribute(instance: Instance?, name: string, value: any)
	if instance == nil then
		return
	end
	instance:SetAttribute(name, value)
	counters.AttrWrites += 1
end

----------------------------------------------------------------------
-- 복제 Attribute(D-206): 비율은 RatioStep 단위·MinInterval 스로틀, 상태 전환은 즉시
----------------------------------------------------------------------

-- 복제 Attribute 를 지금 써도 되는가(BaseLedger.publishDecision). 반환: (쓸 것인가, 다음 쓰기 상태, 쓸 값, 마지막으로 쓴 값과 같은 칸인가).
-- BaseLedger.quantize 는 같은 5% 칸을 항상 정확히 같은 값으로 돌려주므로 값 비교만으로 같은 칸을 안다.
local function decidePublish(
	last: BaseLedger.PublishState?,
	ratio: number,
	now: number,
	force: boolean
): (boolean, BaseLedger.PublishState, number, boolean)
	local publish, nextState, value = BaseLedger.publishDecision(Config.Base.Publish, last, ratio, now, force)
	return publish, nextState, value, last ~= nil and value == last.Value
end

-- 구조물 StructureHpRatio 를 허락되면 쓴다(force 면 무조건). 못 쓰고 값이 달라 보이면 틱이 마저 쓰게 표시한다.
local function publishStructure(entry: StructureEntry, now: number, force: boolean)
	local ledgerNow = ledger
	if ledgerNow == nil then
		return
	end
	local hp, maxHp = BaseLedger.hp(ledgerNow, entry.Id)
	if hp == nil or maxHp == nil then
		return
	end
	local publish, nextState, value, sameBucket = decidePublish(structurePublished[entry.Id], hp / maxHp, now, force)
	if publish then
		structurePublished[entry.Id] = nextState
		structureDirty[entry.Id] = nil
		setAttribute(entry.Instance, Names.Attr.StructureHpRatio, value)
	elseif sameBucket then
		structureDirty[entry.Id] = nil -- 마지막으로 쓴 값과 같은 칸이다: 밀린 것이 없다
	else
		structureDirty[entry.Id] = true
	end
end

local function publishBaseRatio(baseId: string, now: number, force: boolean)
	local ledgerNow = ledger
	if ledgerNow == nil then
		return
	end
	local ratio = BaseLedger.ratio(ledgerNow, baseId)
	if ratio == nil then
		return
	end
	local publish, nextState, value, sameBucket = decidePublish(basePublished[baseId], ratio, now, force)
	if publish then
		basePublished[baseId] = nextState
		baseDirty[baseId] = nil
		setAttribute(baseFolders[baseId], Names.Attr.BaseHpRatio, value)
	elseif sameBucket then
		baseDirty[baseId] = nil
	else
		baseDirty[baseId] = true
	end
end

-- 기지 폴더의 상태 Attribute(BaseState·BaseRebuildAt)를 스로틀 없이 즉시 쓴다.
local function writeStateAttributes(baseId: string, status: BaseStatus.Status)
	local folder = baseFolders[baseId]
	setAttribute(folder, Names.Attr.BaseState, status.State)
	setAttribute(
		folder,
		Names.Attr.BaseRebuildAt,
		if status.State == STATE_HALF_DESTROYED then status.RebuildAt or 0 else 0
	)
end

----------------------------------------------------------------------
-- 알림(D-207): 군인(Config.Base.Notify.Factions)에게만, 받는 사람이 없으면 보내지 않는다
----------------------------------------------------------------------

local function notify(baseId: string, event: string, rebuildAt: number)
	local factionService = services.FactionService
	if factionService == nil then
		return
	end
	local recipients: { Player } = {}
	for _, player in Players:GetPlayers() do
		local faction = factionService.getFaction(player)
		if faction ~= nil and Config.Base.Notify.Factions[faction] == true then
			table.insert(recipients, player)
		end
	end
	if #recipients == 0 then
		return
	end
	counters.Notified += 1
	Net.fireClients(Names.Remote.BaseStatusChanged, recipients, {
		BaseId = baseId,
		Event = event,
		RebuildAt = if event == EVENT_REBUILT then 0 else rebuildAt,
		ServerTime = serverNow(),
	})
end

----------------------------------------------------------------------
-- 장부 만들기(맵 준비 때)
----------------------------------------------------------------------

local function clearLedger()
	ledger = nil
	builtPlan = nil
	statuses = {}
	entries = {}
	entryOrder = {}
	baseFolders = {}
	structurePublished = {}
	basePublished = {}
	structureDirty = {}
	baseDirty = {}
end

-- force = false(Start)면 같은 계획으로 이미 만들었을 때 건너뛴다(멱등). force = true(MapService.Ready)면 맵이 다시 만들어진 것이므로
-- 계획이 같아도 이전 장부·상태·타이머를 버리고 새 인스턴스에 연결해 새로 시작한다.
local function build(force: boolean)
	local mapService = services.MapService
	if mapService == nil then
		return
	end
	local plan: any = mapService.getPlan()
	if plan == nil or type(plan.Bases) ~= "table" then
		return
	end
	if not force and ledger ~= nil and builtPlan == plan then
		return
	end
	clearLedger()
	local ok, created = pcall(BaseLedger.new, plan.Bases)
	if not ok then
		Log.error(LOG_TAG, "구조물 장부를 만들지 못했다: %s", tostring(created))
		return
	end
	local newLedger: BaseLedger.Ledger = created
	local now = serverNow()

	-- 구조물 인스턴스 색인(Tag.BaseStructure + Attr.StructureId)
	local instanceById: { [string]: Instance } = {}
	for _, instance in CollectionService:GetTagged(Names.Tag.BaseStructure) do
		local id = instance:GetAttribute(Names.Attr.StructureId)
		if type(id) == "string" then
			instanceById[id] = instance
		end
	end
	local mapFolder = workspace:FindFirstChild(Names.Folder.Map)
	local basesFolder = if mapFolder ~= nil then mapFolder:FindFirstChild(Names.Folder.MapBases) else nil

	local newEntries: { [string]: StructureEntry } = {}
	local newOrder: { StructureEntry } = {}
	local missing = 0
	for _, base in plan.Bases do
		for _, structure in base.Structures do
			local instance = instanceById[structure.Id]
			if instance == nil then
				missing += 1
			end
			-- 기지는 고지대 평탄지에 선다(D-377 2단계): 구조물은 그 자리의 지면 높이 위에 있다(MapBuildPlan 의 중심 y = 자리 지면 + h/2 와 같다)
			local entry: StructureEntry = {
				Id = structure.Id,
				BaseId = base.Id,
				Box = StructureMelee.boxOf(structure, mapService.getGroundYAt(structure.Center.x, structure.Center.z)),
				Instance = instance,
			}
			newEntries[structure.Id] = entry
			table.insert(newOrder, entry)
		end
	end
	if missing > 0 then
		Log.warn(
			LOG_TAG,
			"구조물 인스턴스 %d 개를 찾지 못했다(장부는 계획만으로 동작한다)",
			missing
		)
	end

	ledger = newLedger
	builtPlan = plan
	entries = newEntries
	entryOrder = newOrder

	-- 초기 Attribute: 기지 폴더(상태·비율·재건 시각)와 구조물(비율 1)
	for _, base in plan.Bases do
		statuses[base.Id] = BaseStatus.new()
		local folder = if basesFolder ~= nil then basesFolder:FindFirstChild(base.Id) else nil
		if folder ~= nil then
			baseFolders[base.Id] = folder
		end
		writeStateAttributes(base.Id, statuses[base.Id])
		publishBaseRatio(base.Id, now, true)
		for _, structure in base.Structures do
			publishStructure(newEntries[structure.Id], now, true)
		end
	end
	verbose("장부 생성: 기지 %d 곳, 구조물 %d 개", #plan.Bases, #newOrder)
end

----------------------------------------------------------------------
-- 공개 조회
----------------------------------------------------------------------

function BaseService.isReady(): boolean
	return ledger ~= nil
end

-- 기지 상태 복사본. 모르는 기지·준비 전이면 nil. RebuildAt 은 반파일 때만 있다.
function BaseService.rescaleRebuilds(ratio: number)
	local now = serverNow()
	for baseId, status in statuses do
		local at = status.RebuildAt
		if at ~= nil and BaseStatus.isHalfDestroyed(status) then
			local updated = table.clone(status)
			updated.RebuildAt = now + math.max(0, at - now) * ratio
			statuses[baseId] = updated
			writeStateAttributes(baseId, updated)
		end
	end
end

function BaseService.getBaseStatus(baseId: string): { Ratio: number, State: string, RebuildAt: number? }?
	local ledgerNow = ledger
	if ledgerNow == nil then
		return nil
	end
	local ratio = BaseLedger.ratio(ledgerNow, baseId)
	local status = statuses[baseId]
	if ratio == nil or status == nil then
		return nil
	end
	return {
		Ratio = ratio,
		State = status.State,
		RebuildAt = if BaseStatus.isHalfDestroyed(status) then status.RebuildAt else nil,
	}
end

-- 구조물의 (현재 HP, 최대 HP). 없으면 nil
function BaseService.getStructureHp(structureId: string): (number?, number?)
	local ledgerNow = ledger
	if ledgerNow == nil then
		return nil, nil
	end
	return BaseLedger.hp(ledgerNow, structureId)
end

-- 기지의 구조물 목록(계획 순서). 모르는 기지면 nil
function BaseService.getStructures(baseId: string): { { Id: string, Hp: number, MaxHp: number, Instance: Instance? } }?
	local ledgerNow = ledger
	if ledgerNow == nil then
		return nil
	end
	local ids = BaseLedger.structureIds(ledgerNow, baseId)
	if ids == nil then
		return nil
	end
	local list = {}
	for _, id in ids do
		local hp, maxHp = BaseLedger.hp(ledgerNow, id)
		local entry = entries[id]
		table.insert(
			list,
			{ Id = id, Hp = hp or 0, MaxHp = maxHp or 0, Instance = if entry ~= nil then entry.Instance else nil }
		)
	end
	return list
end

function BaseService.getCounters(): Counters
	local snapshot = table.clone(counters)
	snapshot.Ignored = table.clone(counters.Ignored)
	return snapshot
end

----------------------------------------------------------------------
-- 구조물 피해(유일한 입구, 동기·yield 없음)
----------------------------------------------------------------------

-- 반환: 실제로 깎인 HP(0 이상). 규칙: 준비 전 → 0 / source 가 표가 아니거나 Kind 가 허용 종류가 아니면(소총 Bullet 포함) 0 /
-- amount × Debug.Base.StructureDamageMultiplier 를 장부에 / 모르는 구조물·비정상 피해량·이미 0 이면 0 / 성공이면 신호·Attribute·반파 판정.
function BaseService.damageStructure(structureId: string, amount: number, source: DamageSource): number
	local ledgerNow = ledger
	if ledgerNow == nil then
		ignore(IGNORED_NOT_READY)
		return 0
	end
	if type(source) ~= "table" or not BaseLedger.kindAllowed(Config.Base.DamageKinds, source.Kind) then
		ignore(IGNORED_KIND)
		return 0
	end
	local scaled: any = amount
	if type(amount) == "number" then
		scaled = amount * Config.Debug.Base.StructureDamageMultiplier
	end
	local result = BaseLedger.damage(ledgerNow, structureId, scaled)
	if result.Code ~= BaseLedger.Code.Ok then
		if result.Code == BaseLedger.Code.Unknown then
			ignore(IGNORED_UNKNOWN)
		elseif result.Code == BaseLedger.Code.Invalid then
			ignore(IGNORED_INVALID)
		else
			ignore(IGNORED_DEAD)
		end
		return 0
	end

	local baseId = result.BaseId :: string
	local applied = result.Applied
	counters.Damaged += 1
	counters.DamageTotal += applied
	verbose("구조물 피해 %s: %.1f → %.1f (%s)", structureId, result.HpBefore, result.HpAfter, source.Kind)
	BaseService.StructureDamaged:Fire(structureId, result.HpBefore, result.HpAfter, {
		Kind = source.Kind,
		Attacker = source.Attacker,
		Detail = source.Detail,
	})

	-- 복제 Attribute: 허락되면 바로, 아니면 틱이 마저 쓴다
	local now = serverNow()
	local entry = entries[structureId]
	if entry ~= nil then
		publishStructure(entry, now, false)
	end
	publishBaseRatio(baseId, now, false)

	-- 반파 판정(한 번만 진입)
	local status = statuses[baseId]
	if status ~= nil then
		local newStatus, event = BaseStatus.onRatio(statusConfig(), status, result.BaseRatio :: number, now)
		if event == EVENT_HALF_DESTROYED then
			statuses[baseId] = newStatus
			counters.HalfDestroyed += 1
			writeStateAttributes(baseId, newStatus)
			verbose("기지 %s 반파: 재건 시각 %.1f", baseId, newStatus.RebuildAt or 0)
			notify(baseId, EVENT_HALF_DESTROYED, newStatus.RebuildAt or 0)
			BaseService.BaseHalfDestroyed:Fire(baseId)
		end
	end
	return applied
end

----------------------------------------------------------------------
-- 괴수 근접 → 구조물(MonsterService.Attacked 구독, D-204)
----------------------------------------------------------------------

local function onMonsterAttacked(player: Player, origin: Vector3, direction: Vector3, range: number, info: any)
	if ledger == nil or type(info) ~= "table" then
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
	counters.MeleeAttacks += 1

	local boxes: { StructureMelee.Box } = {}
	for _, entry in entryOrder do
		local hp = BaseLedger.hp(ledger :: BaseLedger.Ledger, entry.Id)
		entry.Box.Alive = hp ~= nil and hp > 0
		table.insert(boxes, entry.Box)
	end
	local hits = StructureMelee.select(Config.Base.Melee, {
		Origin = { x = origin.X, y = origin.Y, z = origin.Z },
		Direction = { x = direction.X, y = 0, z = direction.Z },
		Range = range,
		AngleDegrees = info.AngleDegrees,
		VerticalReach = info.VerticalReach,
	}, boxes)
	if #hits == 0 then
		return
	end
	local damage = StructureMelee.damageFor(Config.Base.Melee, stats.AttackDamage)
	for _, hit in hits do
		local applied = BaseService.damageStructure(hit.Id, damage, {
			Kind = KIND_MELEE,
			Attacker = player,
			Detail = info.MonsterId,
		})
		if applied > 0 then
			counters.MeleeHits += 1
		end
	end
	verbose("%s 근접 → 구조물 %d 개", player.Name, #hits)
end

----------------------------------------------------------------------
-- 틱(Heartbeat 누적기 하나): 재건 시각 확인 + 밀린 Attribute 쓰기
----------------------------------------------------------------------

local function rebuildBase(baseId: string, now: number)
	local ledgerNow = ledger
	if ledgerNow == nil then
		return
	end
	BaseLedger.restoreBase(ledgerNow, baseId) -- 기지 전체를 원상(모든 구조물 HP 최대)
	statuses[baseId] = BaseStatus.new()
	counters.Rebuilt += 1
	writeStateAttributes(baseId, statuses[baseId])
	publishBaseRatio(baseId, now, true)
	for _, id in BaseLedger.structureIds(ledgerNow, baseId) or {} do
		local entry = entries[id]
		if entry ~= nil then
			publishStructure(entry, now, true)
		end
	end
	verbose("기지 %s 재건", baseId)
	notify(baseId, EVENT_REBUILT, 0)
	BaseService.BaseRebuilt:Fire(baseId) -- 장부를 전부 복구한 뒤(9단계가 조각을 복원한다)
end

local function tick()
	local ledgerNow = ledger
	if ledgerNow == nil then
		return
	end
	counters.Ticks += 1
	local now = serverNow()
	local cfg = statusConfig()
	for _, baseId in BaseLedger.baseIds(ledgerNow) do
		local status = statuses[baseId]
		if status ~= nil and BaseStatus.isHalfDestroyed(status) then
			local newStatus, event = BaseStatus.check(cfg, status, now)
			if event == EVENT_REBUILT then
				rebuildBase(baseId, now)
			elseif newStatus ~= status then
				statuses[baseId] = newStatus -- 시계 이상으로 재건 시각이 앞당겨졌다
				writeStateAttributes(baseId, newStatus)
			end
		end
	end
	for id in structureDirty do
		local entry = entries[id]
		if entry ~= nil then
			publishStructure(entry, now, false)
		else
			structureDirty[id] = nil
		end
	end
	for baseId in baseDirty do
		publishBaseRatio(baseId, now, false)
	end
end

local function onHeartbeat(deltaTime: number)
	accumulator += deltaTime
	local interval = Config.Base.CheckInterval
	if accumulator < interval then
		return
	end
	accumulator = accumulator % interval
	tick()
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function BaseService.Init(ctx: Context)
	services = ctx.Services
	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.BaseStatusChanged)

	janitor:Cleanup()
	accumulator = 0
	local mapService = services.MapService
	if mapService ~= nil and mapService.Ready ~= nil then
		janitor:Add(mapService.Ready:Connect(function(ok: any)
			if ok == true then
				build(true) -- 맵이 (다시) 만들어졌다: 새 장부
			else
				clearLedger()
			end
		end))
	end
	local monsterService = services.MonsterService
	if monsterService ~= nil and monsterService.Attacked ~= nil then
		janitor:Add(monsterService.Attacked:Connect(onMonsterAttacked))
	end
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
end

function BaseService.Start(_ctx: Context?)
	local mapService = services.MapService
	if mapService ~= nil and mapService.isReady() then
		build(false)
	end
end

return BaseService
