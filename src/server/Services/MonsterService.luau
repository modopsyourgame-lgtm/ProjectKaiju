--!strict
-- [서버 서비스] MonsterService: 괴수 선택·스폰 공급자·능력치 적용·재생/환경/드레인·근접 공격. 계약: docs/stages/stage-5a.md §3.6, 결정 D-103~D-117.
--
-- 이 파일은 얇은 연결부다. 규칙(능력치 공식·환경 판정·드레인·재생·체력 비율·부채꼴·쿨다운·선택 판정)은 순수 모듈
-- Logic/{MonsterStats,Habitat,MonsterMelee,MonsterSelectState} 가 하고, 여기서는 Roblox 사건(리모트·FactionChanged·CharacterSpawned·UpgradeChanged·Heartbeat)
-- ↔ 규칙 호출 + 결과 적용(Humanoid·Attribute·applyDamage·시그널·상태 푸시)만 한다. 몸은 server/Monster/MonsterBody 가 만든다.
--
-- 서버 권한: 선택(해금 확인)·능력치·근접 판정(쿨다운·부채꼴·피아)·데미지는 전부 서버가 정한다. 클라이언트는 방향 의도(Monster.Attack)와 선택 요청(Monster.Select)만 보낸다.
-- 선택은 서버 메모리에만 둔다(D-107, 퇴장하면 사라짐). 살아 있는 몸은 건드리지 않고 다음 스폰부터 적용한다.
--
-- 흐름
--   진영 → 괴수: FactionChanged → 선택 창(Pick) 시작. SpawnService 의 게이트(MonsterPick)가 창이 열려 있는 동안 스폰을 붙잡는다(게이트가 스스로 창을 시작: D-108).
--   스폰: 스폰 공급자(서식지별 점, 선택 잠금) → 캐릭터 공급자(MonsterBody.create) → SpawnService → CharacterSpawned → 환경 재판정 → applyStats → Spawned
--   Heartbeat 한 곳: Regen.TickInterval(재생·선택 창 만료) / EnvTickInterval(환경 판정·바다형 드레인)
--   공격: Monster.Attack(direction) → 검증 순서(접속·몸 → 진영·생존·스폰 보류 → 방향 → 쿨다운 → 수평 투영) → 부채꼴 대상 → applyDamage(Melee) → Attacked
-- 공급자 재등록: MapService 가 Finish 단계에 모든 진영의 공급자를 (나중에 등록해서 덮어쓰며) 등록하므로 MapService.Ready 뒤에 다시 등록한다(D-110, Init·Ready·Start 모두 멱등).
--
-- MonsterBody 는 모듈 로드 시점에 읽는다(서버 폴더의 Monster 아래, 서비스 폴더 밖). 서비스끼리 require 하지 않고 ctx.Services 로 쓴다(없는 서비스는 nil 검사).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local UnlockCatalog = require(Shared:WaitForChild("UnlockCatalog"))
local HabitatsData = require(Shared:WaitForChild("Data"):WaitForChild("Habitats"))
local Logic = Shared:WaitForChild("Logic")
local Catalog = require(Logic:WaitForChild("Catalog"))
local FlightRules = require(Logic:WaitForChild("Flight"))
local HabitatRules = require(Logic:WaitForChild("Habitat"))
local Wading = require(Logic:WaitForChild("Wading"))
local MonsterMelee = require(Logic:WaitForChild("MonsterMelee"))
local MonsterSelectState = require(Logic:WaitForChild("MonsterSelectState"))
local MonsterStats = require(Logic:WaitForChild("MonsterStats"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))
local Validate = require(Util:WaitForChild("Validate"))
-- 서버 폴더의 Monster(서비스 폴더 밖이라 자동 로드되지 않는 도우미 모듈). MapService 의 Map 폴더와 같이 모듈 로드 시점에 읽는다(Init 에서 대기 금지)
local MonsterBody = require(script.Parent.Parent:WaitForChild("Monster"):WaitForChild("MonsterBody"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 살아 있는 괴수 몸의 서버 상태(캐릭터가 확정된 뒤 만들고, 죽음·제거·진영 이탈 때 지운다)
type BodyState = {
	Character: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	MonsterId: string,
	Habitat: string,
	Env: string, -- HabitatRules.Env 값
	Wade: string, -- Wading.State 값(육지형 물 건너기, D-379)
	Safe: CFrame?, -- 마지막으로 깊은 바다가 아니었던 몸 위치(깊은 바다에 들어가면 여기로 되돌린다)
	Stats: MonsterStats.Stats,
	Regen: HabitatRules.RegenState,
	Drain: HabitatRules.DrainState,
	Levels: { [string]: number },
}

-- 플레이어마다 하나(접속 동안). 선택은 괴수 진영 여부와 무관하게 기억한다.
type Record = {
	Selected: string,
	Pick: MonsterSelectState.Pick?, -- 선택 창 대기. 괴수 진영일 때만 있다
	Seq: number, -- 상태 스냅샷 번호(단조)
	Body: BodyState?,
	LockedId: string?, -- 스폰 공급자가 확정한 이번 스폰의 괴수(캐릭터 공급자가 쓴다)
	Attack: MonsterMelee.CooldownState,
	AttackSeq: number,
	Janitor: Janitor.Janitor, -- 현재 몸의 연결
}

type Snapshot = { Seq: number, Selected: string, PickEndsAt: number, ServerTime: number }

local MonsterService = {}
MonsterService.Name = "MonsterService"
MonsterService.Priority = 70

-- 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   Selected: :Connect(function(player: Player, monsterId: string) end)   선택이 바뀔 때(Ok 일 때만, Same 은 발화 안 함)
--   Spawned:  :Connect(function(player: Player, monsterId: string, character: Model) end)   능력치 적용이 끝난 직후
--   Attacked: :Connect(function(player: Player, origin: Vector3, direction: Vector3, range: number, info: { MonsterId: string, AngleDegrees: number, VerticalReach: number, Hits: { Model } }) end)
--     Hits = 맞은 대상 Model(플레이어 캐릭터·더미·6a 차량 Model). direction = 수평 단위벡터, range = 이번 공격의 최종 사거리. 9단계 건물 파괴 훅(이 부채꼴 안의 건물 조각을 부순다). 쿨다운·검증을 통과한 공격마다(대상이 없어도) 발화.
MonsterService.Selected = Signal.new()
MonsterService.Spawned = Signal.new()
MonsterService.Attacked = Signal.new()

local FACTION_MONSTER: string = Names.Faction.Monster
local MAX_ID_LENGTH: number = Catalog.MAX_ID_LENGTH
local PHASE_ALIVE = "Alive"
local LOG_TAG = "Monster"
local PICK_GATE_KEY = "MonsterPick"
local MONSTER_KIND = "Monster"
local SOURCE_DRAIN = "HabitatDrain"
local ROOT_PART = "HumanoidRootPart"
local PLAYER_KEY_DIGITS = 20 -- 후보 Id 의 UserId 자릿수(사전순 정렬이 숫자순이 되게 0 을 채운다, 형식 상수)
local DUMMY_KEY_DIGITS = 10

-- 근접 공격 거절 사유(getCounters().Rejected 의 키)
local REJECT_NO_BODY = "NoBody"
local REJECT_NOT_ALIVE = "NotAlive"
local REJECT_SPAWN_HELD = "SpawnHeld"
local REJECT_BAD_DIRECTION = "BadDirection"
local REJECT_TOO_SOON = "TooSoon"

local DEFAULT_MONSTER = MonsterSelectState.defaultMonster(UnlockCatalog, FACTION_MONSTER)
assert(DEFAULT_MONSTER ~= nil, "MonsterService: 카탈로그에 기본 해금 괴수가 없다")
local DEFAULT_ID: string = DEFAULT_MONSTER :: string

local records: { [Player]: Record } = {}
local serviceJanitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local rng = Random.new()
local regenElapsed = 0
local envElapsed = 0
local counters: { Attacks: number, Rejected: { [string]: number } } = { Attacks = 0, Rejected = {} }
local dummyKeys: { [Model]: string } = setmetatable({}, { __mode = "k" }) :: any
local vehicleKeys: { [Model]: string } = setmetatable({}, { __mode = "k" }) :: any
local nextDummyKey = 0
local warnedForceId = false

-- Init 에서 채운다(없는 서비스는 nil: 시험 세계에 일부만 있을 수 있다)
local services: { [string]: any } = {}
local factionService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.Monster.VerboseLog then
		Log.debug(LOG_TAG, fmt, ...)
	end
end

----------------------------------------------------------------------
-- 상태(record)·선택 창·푸시
----------------------------------------------------------------------

local function ensureRecord(player: Player): Record
	local record = records[player]
	if record == nil then
		record = {
			Selected = DEFAULT_ID,
			Pick = nil,
			Seq = 0,
			Body = nil,
			LockedId = nil,
			Attack = MonsterMelee.newState(),
			AttackSeq = 0,
			Janitor = Janitor.new(),
		}
		records[player] = record
	end
	return record :: Record
end

-- 클라이언트에 보내는 스냅샷(만들 때마다 Seq 가 오른다: 낡은 것은 클라이언트가 버린다). PickEndsAt 0 = 대기 창 없음
local function snapshotOf(record: Record): Snapshot
	record.Seq += 1
	local now = serverNow()
	local pick = record.Pick
	local endsAt = 0
	if pick ~= nil and MonsterSelectState.isHolding(pick, now) then
		endsAt = pick.EndsAt
	end
	return { Seq = record.Seq, Selected = record.Selected, PickEndsAt = endsAt, ServerTime = now }
end

local function pushState(player: Player, record: Record)
	if player.Parent ~= Players then
		return
	end
	Net.fireClient(Names.Remote.MonsterState, player, snapshotOf(record))
end

-- 선택 창이 없으면 지금 시작한다(Debug.SkipPickWindow 면 시작하자마자 확정). 돌려주는 값: (Pick, 이번에 만들었는가)
local function ensurePick(record: Record): (MonsterSelectState.Pick, boolean)
	local existing = record.Pick
	if existing ~= nil then
		return existing, false
	end
	local pick = MonsterSelectState.newPick(serverNow(), Config.Monster.Select.PickSeconds)
	if Config.Debug.Monster.SkipPickWindow then
		pick = MonsterSelectState.confirm(pick)
	end
	record.Pick = pick
	return pick, true
end

-- 선택 창을 확정(= 더 이상 붙잡지 않음)으로 바꾼다. 바뀌었으면 true
local function settlePick(record: Record): boolean
	local pick = record.Pick
	if pick == nil or pick.Confirmed then
		return false
	end
	record.Pick = MonsterSelectState.confirm(pick)
	return true
end

local function recheckSpawns()
	local spawnService = services.SpawnService
	if spawnService ~= nil and spawnService.recheckSpawns ~= nil then
		spawnService.recheckSpawns()
	end
end

----------------------------------------------------------------------
-- 괴수 정의·능력치
----------------------------------------------------------------------

-- 카탈로그에서 괴수 항목(Family·Habitat·Tier 가 있는 것)을 찾는다. 아니면 nil
local function monsterItem(monsterId: any): any
	if type(monsterId) ~= "string" then
		return nil
	end
	local item: any = UnlockCatalog.Items[monsterId]
	if item == nil or item.Kind ~= MONSTER_KIND or item.Faction ~= FACTION_MONSTER then
		return nil
	end
	if item.Family == nil or item.Habitat == nil or item.Tier == nil then
		return nil
	end
	return item
end

-- Debug.Monster.ForceMonsterId: 비어 있지 않고 알려진 괴수면 선택·해금 검사를 무시하고 그 ID 를 쓴다(시험용)
local function forcedId(): string?
	local forced = Config.Debug.Monster.ForceMonsterId
	if type(forced) ~= "string" or forced == "" then
		return nil
	end
	if monsterItem(forced) == nil then
		if not warnedForceId then
			warnedForceId = true
			Log.warn(
				LOG_TAG,
				"Debug.Monster.ForceMonsterId '%s' 는 카탈로그의 괴수가 아니라 무시한다",
				forced
			)
		end
		return nil
	end
	return forced
end

-- 이 괴수의 업그레이드 레벨 3종(괴수마다 따로, 승계 없음)
local function upgradeLevels(player: Player, monsterId: string): { [string]: number }
	local levels: { [string]: number } = {}
	local shopService = services.ShopService
	for _, upgradeId in Names.Upgrade do
		local level = 0
		if shopService ~= nil then
			local value = shopService.getUpgradeLevel(player, monsterId, upgradeId)
			if type(value) == "number" then
				level = value
			end
		end
		levels[upgradeId] = level
	end
	return levels
end

-- 능력치 계산(계열×Tier×서식지×환경×업그레이드). 실패하면 (nil, nil)
local function computeStats(
	player: Player,
	monsterId: string,
	item: any,
	env: string
): (MonsterStats.Stats?, { [string]: number }?)
	local levels = upgradeLevels(player, monsterId)
	local factors = HabitatRules.environmentMultiplier(Config.Monster, item.Habitat, env)
	local kaiju = Config.KaijuAbilities
	if kaiju and env == HabitatRules.Env.Water and item.Family == "NonBio" and item.Habitat == "Sea" then
		factors = table.clone(factors or {})
		factors.RegenPerSecond = (factors.RegenPerSecond or 1) * kaiju.ReefWaterRegen
	end
	if kaiju and player.Character and player.Character:GetAttribute(Names.Attr.KaijuSubmerged) then
		factors = table.clone(factors or {})
		factors.WalkSpeed = (factors.WalkSpeed or 1) * kaiju.Submerge.Speed
	end
	local stats, code = MonsterStats.compute({ Config = Config.Monster, Upgrades = Config.Shop.Upgrades }, {
		Family = item.Family,
		Habitat = item.Habitat,
		Tier = item.Tier,
		Levels = levels :: any,
		EnvMultiplier = factors,
	})
	if stats == nil then
		Log.warn(LOG_TAG, "%s 능력치를 계산하지 못했다: %s", monsterId, tostring(code))
		return nil, nil
	end
	return stats, levels
end

local function setAttribute(character: Model, name: string, value: any)
	if character:GetAttribute(name) ~= value then
		character:SetAttribute(name, value)
	end
end

-- 계산된 능력치를 몸에 쓴다. 값이 같으면 다시 쓰지 않는다. spawning = true 면 체력을 가득 채우고, 아니면 최대 체력이 바뀔 때 체력 비율을 유지한다(살아 있으면 최소 1).
local function writeStats(body: BodyState, stats: MonsterStats.Stats, levels: { [string]: number }, spawning: boolean)
	local humanoid = body.Humanoid
	if spawning then
		if humanoid.MaxHealth ~= stats.MaxHealth then
			humanoid.MaxHealth = stats.MaxHealth
		end
		if humanoid.Health ~= stats.MaxHealth then
			humanoid.Health = stats.MaxHealth
		end
	elseif humanoid.MaxHealth ~= stats.MaxHealth then
		local oldMax, health = humanoid.MaxHealth, humanoid.Health
		local newHealth = health
		if oldMax > 0 and health > 0 then
			newHealth = HabitatRules.rescaleHealth(oldMax, stats.MaxHealth, health)
		end
		humanoid.MaxHealth = stats.MaxHealth
		if humanoid.Health ~= newHealth then
			humanoid.Health = newHealth
		end
	end
	-- 5b: 착륙해 걷는 지상 속도 = 능력치 WalkSpeed × GroundSpeedMultiplier(비행 가능 서식지만). stats.WalkSpeed 자체는 배율이 곱해지지 않은 능력치 그대로다(비행 속도의 근원)
	local habitatInfo = HabitatsData.Info[body.Habitat]
	local groundSpeed = FlightRules.groundWalkSpeed(
		Config.Monster.Flight,
		habitatInfo ~= nil and habitatInfo.CanFly == true,
		stats.WalkSpeed
	)
	local disguised = body.Character:GetAttribute(Names.Attr.KaijuDisguised) == true
	groundSpeed *= Wading.speedFactor(Config.Monster.Wading, body.Wade) -- 물속 속도 감소(D-379)
	if not disguised and humanoid.WalkSpeed ~= groundSpeed then
		humanoid.WalkSpeed = groundSpeed
	end
	if not disguised and humanoid.JumpPower ~= stats.JumpPower then
		humanoid.JumpPower = stats.JumpPower
	end
	local character = body.Character
	setAttribute(character, Names.Attr.DetectionRange, stats.DetectionRange)
	setAttribute(character, Names.Attr.MonsterAttackCooldown, stats.AttackCooldown)
	setAttribute(character, Names.Attr.MonsterOffWater, body.Env == HabitatRules.Env.Land)
	body.Stats = stats
	body.Levels = levels
	-- 서버가 직접 바꾼 체력을 피격으로 오인하지 않게
	body.Regen = HabitatRules.noteHealth(body.Regen, humanoid.Health)
end

-- Spawn·UpgradeChanged·환경 전환에서 같은 함수: 지금 업그레이드 레벨·환경으로 다시 계산해 적용한다
local function applyStats(player: Player, body: BodyState)
	local item = monsterItem(body.MonsterId)
	if item == nil then
		return
	end
	local stats, levels = computeStats(player, body.MonsterId, item, body.Env)
	if stats == nil or levels == nil then
		return
	end
	writeStats(body, stats, levels, false)
end

-- 육지 괴수 물 건너기 상태(D-379): 발 아래 물 격자 클래스·해안 거리·발 높이로 Wading.classify. 규칙이 없는 서식지나 맵 정보가 없으면 Dry.
local function resolveWade(body: BodyState): string
	local cfg = Config.Monster.Wading
	local mapService = services.MapService
	if not Wading.appliesTo(cfg, body.Habitat) or mapService == nil or mapService.isReady() ~= true then
		return Wading.State.Dry
	end
	local position = body.Root.Position
	local waterClass = mapService.waterClassAt(position.X, position.Z)
	local shore = if waterClass == 1 then mapService.shoreDistanceAt(position.X, position.Z) else nil
	local foot =
		Wading.footAboveWater(position.Y, body.Humanoid.HipHeight, body.Root.Size.Y / 2, mapService.getWaterY())
	return Wading.classify(cfg, waterClass, shore, foot)
end

-- 환경(물/육지/중립)을 실제 루트 위치로 판정한다. 맵 정보를 모르면(서비스 없음·미준비·계획 없음) Neutral 이다(바다형이 영구 드레인되지 않게, D-110).
local function resolveEnv(body: BodyState): string
	local mapService = services.MapService
	local mapKnown = mapService ~= nil and mapService.isReady() == true and mapService.getPlan() ~= nil
	local navigable = false
	local info = HabitatsData.Info[body.Habitat]
	if mapKnown and info ~= nil and info.WaterDependent then
		local position = body.Root.Position
		navigable = mapService.isNavigable(position.X, position.Z) == true
	end
	return HabitatRules.environment(HabitatsData, body.Habitat, mapKnown, navigable)
end

----------------------------------------------------------------------
-- 몸 상태 수명
----------------------------------------------------------------------

local function clearBody(record: Record)
	record.Body = nil
	record.Janitor:Cleanup()
end

-- 살아 있는 몸(없거나 죽었거나 제거됐으면 nil). 읽기만 한다
local function liveBody(record: Record?): BodyState?
	if record == nil then
		return nil
	end
	local body = record.Body
	if body == nil or body.Humanoid.Health <= 0 or body.Character.Parent == nil then
		return nil
	end
	return body
end

local function onCharacterSpawned(player: Player, character: Model, faction: string)
	local record = records[player]
	if record == nil then
		return
	end
	clearBody(record)
	record.LockedId = nil
	if faction ~= FACTION_MONSTER then
		return
	end
	local monsterId = character:GetAttribute(Names.Attr.MonsterId)
	local item = monsterItem(monsterId)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild(ROOT_PART)
	if item == nil or humanoid == nil or root == nil or not root:IsA("BasePart") then
		-- 캐릭터 공급자가 실패해 기본 휴머노이드로 대체된 경우(능력치·공격 없음)
		Log.warn(
			LOG_TAG,
			"%s: 괴수 몸이 아닌 캐릭터가 괴수 진영으로 스폰됐다(기본 캐릭터로 대체됨). 능력치를 적용하지 않는다",
			player.Name
		)
		return
	end

	local id = monsterId :: string
	local body: BodyState = {
		Character = character,
		Humanoid = humanoid,
		Root = root :: BasePart,
		MonsterId = id,
		Habitat = item.Habitat,
		Env = HabitatRules.Env.Neutral,
		Wade = Wading.State.Dry,
		Safe = nil,
		Stats = nil :: any,
		Regen = HabitatRules.newRegenState(humanoid.Health, serverNow()),
		Drain = HabitatRules.newDrainState(),
		Levels = {},
	}
	body.Env = resolveEnv(body) -- 공급자가 가정한 환경이 아니라 실제 루트 위치로 다시 판정한다
	body.Wade = resolveWade(body)
	character:SetAttribute(Names.Attr.MonsterWade, body.Wade) -- 클라이언트 물속 걷기 모션용(D-386)
	if not Wading.isForbidden(body.Wade) then
		body.Safe = character:GetPivot()
	end
	local stats, levels = computeStats(player, id, item, body.Env)
	if stats == nil or levels == nil then
		return
	end
	record.Body = body
	record.Attack = MonsterMelee.newState()
	record.AttackSeq = 0
	record.Janitor:Add(humanoid.Died:Connect(function()
		if record.Body == body then
			clearBody(record)
		end
	end))
	writeStats(body, stats, levels, character:GetAttribute(Names.Attr.KaijuBodySwap) ~= true)
	local now = serverNow()
	body.Regen = HabitatRules.newRegenState(humanoid.Health, now)
	-- 육지에 스폰했다면 드레인 누적이 스폰 시각부터 시작한다(첫 판정 틱까지 기다리지 않는다)
	body.Drain = HabitatRules.drainStep(Config.Monster, body.Drain, body.Habitat, body.Env, stats.MaxHealth, now)
	verbose("%s 스폰: %s 환경 %s 체력 %d", player.Name, id, body.Env, stats.MaxHealth)
	MonsterService.Spawned:Fire(player, id, character)
end

local function onCharacterDied(player: Player, character: Model, _faction: string?)
	local record = records[player]
	if record == nil then
		return
	end
	record.LockedId = nil
	local body = record.Body
	if body ~= nil and body.Character == character then
		clearBody(record)
	end
end

----------------------------------------------------------------------
-- 선택
----------------------------------------------------------------------

-- Monster.Select 와 setSelection 의 공통 경로. 반환 (ok, MonsterSelectState.Code)
local function applySelection(player: Player, monsterId: any): (boolean, string)
	local Code = MonsterSelectState.Code
	local record = records[player]
	if record == nil then
		return false, Code.Invalid
	end
	local unlocked = false
	local shopService = services.ShopService
	if type(monsterId) == "string" and shopService ~= nil then
		unlocked = shopService.isUnlocked(player, monsterId) == true
	end
	local code = MonsterSelectState.decide(UnlockCatalog, FACTION_MONSTER, MAX_ID_LENGTH, {
		Faction = factionService.getFaction(player),
		MonsterId = monsterId,
		Unlocked = unlocked,
		Current = record.Selected,
	})
	local ok = code == Code.Ok or code == Code.Same
	if not ok then
		return false, code
	end
	local changed = code == Code.Ok
	if changed then
		record.Selected = monsterId :: string
	end
	-- Ok 와 Same 모두 선택 창 대기를 확정한다(D-107: "이 괴수로 출격" 이 서버 호출 하나로 끝난다)
	if settlePick(record) then
		recheckSpawns()
	end
	pushState(player, record)
	if changed then
		MonsterService.Selected:Fire(player, monsterId)
	end
	return true, code
end

-- Monster.Select (RemoteFunction, C→S). 인자는 괴수 ID 문자열뿐. 반환 (ok, code)
local function onSelect(player: Player, monsterId: any): (boolean, string)
	return applySelection(player, monsterId)
end

-- Monster.GetState (RemoteFunction, C→S). 접속 직후 record 가 없으면 nil
local function onGetState(player: Player): Snapshot?
	local record = records[player]
	if record == nil then
		return nil
	end
	return snapshotOf(record)
end

-- 선택 창 게이트(SpawnService.registerSpawnGate): 괴수 진영이고 창이 열려 있으면 스폰을 붙잡는다.
-- FactionChanged 처리 순서상 SpawnService 가 먼저 tryBegin 하므로 게이트가 스스로 창을 시작한다(D-108).
local function pickGate(player: Player, faction: string): boolean
	if faction ~= FACTION_MONSTER then
		return false
	end
	local record = records[player]
	if record == nil then
		return false
	end
	local pick, created = ensurePick(record)
	if created then
		pushState(player, record)
	end
	return MonsterSelectState.isHolding(pick, serverNow())
end

local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, _reason: string)
	local record = records[player]
	if record == nil then
		return
	end
	record.LockedId = nil
	clearBody(record)
	if newFaction == FACTION_MONSTER then
		ensurePick(record)
		pushState(player, record)
		return
	end
	-- 괴수가 아닌 진영이 되었다: 선택 창을 지운다(괴수였다면 클라이언트에 알린다)
	local had = record.Pick ~= nil
	record.Pick = nil
	if had then
		pushState(player, record)
	end
end

local function onPlayerRemoving(player: Player)
	local record = records[player]
	if record == nil then
		return
	end
	records[player] = nil
	record.Body = nil
	record.Janitor:Cleanup()
end

local function onUpgradeChanged(player: Player, monsterId: string, _upgradeId: string, _newLevel: number)
	local body = liveBody(records[player])
	-- 다른 괴수의 업그레이드는 승계되지 않으므로 무시한다
	if body ~= nil and body.MonsterId == monsterId then
		applyStats(player, body)
	end
end

-- 프로필이 늦게 로드되면(이미 괴수로 스폰한 뒤): 로드 전에 0 으로 읽은 업그레이드 레벨을 지금 값으로 다시 계산한다(체력 비율 유지). UpgradeChanged 는 구매 때만 발화하므로 따로 필요하다.
local function onProfileLoaded(player: Player, _info: any)
	local body = liveBody(records[player])
	if body ~= nil then
		applyStats(player, body)
	end
end

----------------------------------------------------------------------
-- 스폰 공급자(서식지별 점·선택 잠금)
----------------------------------------------------------------------

local function isFiniteNumber(value: any): boolean
	return Validate.finite(value)
end

-- 스폰 위치 공급자: 선택을 잠그고(공급자 둘 사이 선택 변경 경쟁 방지) 서식지 표면의 점을 고른다.
-- 맵이 준비되지 않았으면(플랜이 없거나, 플랜은 있어도 생성이 실패·진행 중이라 isReady() 가 거짓) 맵 서비스가 없을 때와 같이 nil(임시 패드가 남아 있다).
--   MapService.failRun 은 플랜을 지우지 않고 임시 패드를 남기므로 플랜만 보면 지형이 없는 허공 좌표에 스폰해 추락한다(D-079 가 공급자 폴백을 택하지 않은 이유).
-- 맵이 준비됐으면 절대 nil/NaN 이 아니다(D-025): 점이 없으면 MapService.pickSpawn, 그것도 안 되면 폴백 위치(Config.MapBuild.Spawn.FallbackPosition, 경고). 몸 측정·카탈로그 항목이 없어도 기본 높이로 유한한 위치를 준다.
local function provideSpawn(player: Player): CFrame?
	local mapService = services.MapService
	if mapService == nil then
		return nil
	end
	local record = records[player]
	local id: any = forcedId()
	if id == nil and record ~= nil then
		id = record.Selected
	end
	if record ~= nil then
		record.LockedId = id -- 맵이 준비되지 않아 nil 을 돌려줘도 캐릭터 공급자와 같은 괴수를 쓰게 먼저 잠근다
	end
	if mapService.isReady() ~= true then
		return nil
	end
	local plan = mapService.getPlan()
	if plan == nil then
		return nil
	end
	local item = monsterItem(id)
	if item == nil then
		Log.warn(
			LOG_TAG,
			"%s: 선택한 괴수 '%s' 를 카탈로그에서 찾지 못했다(기본 표면·높이로 스폰한다)",
			player.Name,
			tostring(id)
		)
	end
	local geometry = if item ~= nil then MonsterBody.geometryOf(id) else nil
	local lift: number
	if geometry ~= nil then
		lift = geometry.SpawnLift
	else
		-- 몸을 재지 못했다(에셋 오류 등): 캐릭터 공급자도 실패해 기본 휴머노이드로 대체될 것이다. 그래도 위치는 유한해야 한다(임시 패드는 이미 없다)
		local body = Config.Monster.Body
		lift = body.DefaultRootSize[2] / 2 + body.HipClearance + body.SpawnClearance
	end

	local surface = if item ~= nil then HabitatRules.spawnSurface(HabitatsData, item.Habitat) else "Land"
	local points = if plan.Spawn ~= nil then plan.Spawn.Monster else nil
	local regions = if item ~= nil then HabitatRules.spawnRegions(HabitatsData, item.Habitat) else nil -- D-377: 육지형 산지·구릉, 항공형 가장자리, 바다형 바깥 바다
	local point = HabitatRules.pickSpawnPoint(points or {}, surface, function(count: number): number
		return math.floor(rng:NextNumber() * count) + 1 -- 1..count 균등(범위를 벗어나도 pickSpawnPoint 가 맞춘다)
	end, regions)
	-- 마지막 수단의 위치: 새 맵(D-377)의 (0, 0) 은 내해(만)라서 원점이 아니라 설정된 폴백 위치(서쪽 평지 육지)를 쓴다
	local fallback = Config.MapBuild.Spawn.FallbackPosition
	local x, z, yaw, pointSurface = fallback.X, fallback.Z, 0, "Land"
	if point ~= nil then
		x, z, yaw, pointSurface = point.x, point.z, point.Yaw, point.Surface
	else
		local pose = mapService.pickSpawn(FACTION_MONSTER)
		if type(pose) == "table" and isFiniteNumber(pose.x) and isFiniteNumber(pose.z) and isFiniteNumber(pose.Yaw) then
			x, z, yaw = pose.x, pose.z, pose.Yaw
			pointSurface = if pose.Surface == "Sea" then "Sea" else "Land"
		else
			Log.warn(
				LOG_TAG,
				"%s: 괴수 스폰 점이 없고 MapService.pickSpawn 도 쓸 수 없어 폴백 위치(Config.MapBuild.Spawn.FallbackPosition)에 스폰한다",
				player.Name
			)
		end
	end
	-- 점의 표면 높이(바다 점이면 수면, 그 밖은 "그 점의 지면 높이" = 높이 지형 D-377, 산 가장자리·고지 기지 점은 GroundY 보다 훨씬 높다)에 몸이 서는 높이를 더한다.
	-- 다른 표면 점으로 대체돼도 그 점의 높이를 쓴다
	local baseY = if pointSurface == "Sea" then plan.WaterY else mapService.getGroundYAt(x, z)
	return CFrame.new(x, baseY + lift, z) * CFrame.Angles(0, math.rad(yaw), 0)
end

-- 캐릭터 공급자: 잠근 괴수(없으면 선택)의 몸을 만든다(부모 없는 Model). 실패·오류면 nil(SpawnService 가 기본 휴머노이드로 대체)
local function provideCharacter(player: Player): Model?
	local record = records[player]
	if record == nil then
		return nil
	end
	local ok, result = pcall(function(): Model?
		local id = forcedId() or record.LockedId or record.Selected
		local item = monsterItem(id)
		if item == nil then
			error("카탈로그에 없는 괴수: " .. tostring(id))
		end
		-- 공급자는 서식지 표면에 두므로 바다형은 Water, 그 밖은 Neutral 로 가정한다(CharacterSpawned 가 실제 위치로 다시 판정한다)
		local env = HabitatRules.environment(HabitatsData, item.Habitat, true, true)
		local stats = computeStats(player, id, item, env)
		if stats == nil then
			error("능력치를 계산하지 못했다: " .. id)
		end
		local model = MonsterBody.create(id, stats, { Family = item.Family, Habitat = item.Habitat, Tier = item.Tier })
		return model
	end)
	if not ok then
		Log.warn(
			LOG_TAG,
			"%s 괴수 몸 공급 실패, 기본 캐릭터로 대체된다: %s",
			player.Name,
			tostring(result)
		)
		return nil
	end
	return result
end

-- MapService 가 Finish 에서 덮어쓴 뒤에도 괴수 공급자가 이기도록 여러 번(Init·Ready·Start) 등록한다. 같은 진영은 나중 등록이 대체하므로 멱등이다.
local function registerProviders()
	local spawnService = services.SpawnService
	if spawnService == nil then
		return
	end
	spawnService.registerSpawnProvider(FACTION_MONSTER, provideSpawn)
	spawnService.registerCharacterProvider(FACTION_MONSTER, provideCharacter)
end

----------------------------------------------------------------------
-- Heartbeat 한 곳: 재생·선택 창 만료 / 환경 판정·드레인
----------------------------------------------------------------------

-- 선택 창 시간이 끝났으면 확정으로 바꾸고 스폰 대기자를 다시 검사한다(폴링 간격을 기다리지 않는다)
local function expirePick(player: Player, record: Record, now: number)
	local pick = record.Pick
	if pick ~= nil and not pick.Confirmed and not MonsterSelectState.isHolding(pick, now) then
		if settlePick(record) then
			recheckSpawns()
			pushState(player, record)
		end
	end
end

local function regenTick()
	local now = serverNow()
	for player, record in records do
		local body = liveBody(record)
		if body ~= nil then
			local humanoid = body.Humanoid
			local nextState, amount = HabitatRules.regenStep(
				Config.Monster,
				body.Regen,
				humanoid.Health,
				humanoid.MaxHealth,
				body.Stats.RegenPerSecond,
				now
			)
			body.Regen = nextState
			if amount > 0 then
				humanoid.Health = math.min(humanoid.MaxHealth, humanoid.Health + amount)
				body.Regen = HabitatRules.noteHealth(body.Regen, humanoid.Health)
			end
		end
		expirePick(player, record, now)
	end
end

local function envTick()
	local now = serverNow()
	local combatService = services.CombatService
	for player, record in records do
		local body = liveBody(record)
		if body ~= nil then
			-- 육지 괴수 물 건너기(D-379): 상태가 바뀌면 속도를 다시 쓰고, 깊은 바다에 들어가면 마지막 안전 위치로 되돌린다
			local wade = resolveWade(body)
			if Wading.isForbidden(wade) then
				if body.Safe ~= nil then
					body.Character:PivotTo(body.Safe)
					body.Root.AssemblyLinearVelocity = Vector3.zero
					verbose("%s 깊은 바다 진입 → 안전 위치로 되돌림", player.Name)
				end
				wade = resolveWade(body)
			end
			if not Wading.isForbidden(wade) and wade ~= Wading.State.Deep then
				body.Safe = body.Character:GetPivot()
			end
			if wade ~= body.Wade then
				verbose("%s 물 건너기 상태 %s → %s", player.Name, body.Wade, wade)
				body.Wade = wade
				body.Character:SetAttribute(Names.Attr.MonsterWade, wade)
				applyStats(player, body)
			end
			local env = resolveEnv(body)
			if env ~= body.Env then
				verbose("%s 환경 전환 %s → %s", player.Name, body.Env, env)
				body.Env = env
				applyStats(player, body)
			end
			local drain, amount =
				HabitatRules.drainStep(Config.Monster, body.Drain, body.Habitat, body.Env, body.Stats.MaxHealth, now)
			body.Drain = drain
			if amount > 0 and combatService ~= nil then
				verbose("%s 육지 드레인 %d", player.Name, amount)
				-- 공격자 없음: AllowNoAttacker.Environment 가 받는다. 사망·킬 크레딧·포인트는 4단계 경로 그대로
				combatService.applyDamage({
					Victim = player,
					Amount = amount,
					Kind = Names.DamageKind.Environment,
					Source = SOURCE_DRAIN,
				})
			end
		end
	end
end

local function onHeartbeat(deltaTime: number)
	regenElapsed += deltaTime
	envElapsed += deltaTime
	if regenElapsed >= Config.Monster.Regen.TickInterval then
		regenElapsed = 0
		regenTick()
	end
	if envElapsed >= Config.Monster.EnvTickInterval then
		envElapsed = 0
		envTick()
	end
end

----------------------------------------------------------------------
-- 근접 공격
----------------------------------------------------------------------

local function reject(reason: string)
	counters.Rejected[reason] = (counters.Rejected[reason] or 0) + 1
	verbose("공격 거절: %s", reason)
end

local function toVec(vector: Vector3): MonsterMelee.Vec3
	return { x = vector.X, y = vector.Y, z = vector.Z }
end

-- 파트에서 부모 사슬을 올라가 Humanoid 를 가진 Model 을 찾는다(없으면 nil = 세계 파트)
local function humanoidModelOf(part: Instance): Model?
	local current: Instance? = part.Parent
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") and current:FindFirstChildOfClass("Humanoid") ~= nil then
			return current
		end
		current = current.Parent
	end
	return nil
end

-- 플레이어가 아닌 대상(더미)의 정렬용 안정 키(모델마다 유일)
local function dummyKey(model: Model): string
	local key = dummyKeys[model]
	if key == nil then
		nextDummyKey += 1
		key = string.format("D%0" .. DUMMY_KEY_DIGITS .. "d", nextDummyKey)
		dummyKeys[model] = key
	end
	return key
end

-- 차량 Model 의 정렬용 안정 키(모델마다 유일, 6a). 플레이어("P")·더미("D")와 접두사로 구분한다.
local function vehicleKey(model: Model): string
	local key = vehicleKeys[model]
	if key == nil then
		nextDummyKey += 1
		key = string.format("V%0" .. DUMMY_KEY_DIGITS .. "d", nextDummyKey)
		vehicleKeys[model] = key
	end
	return key
end

-- 이 괴수가 그 차량을 때릴 수 있는가(6a, D-134·D-135). CombatService 차량 분기의 피아 판정을 미리 따라 한다(최종 판정은 applyDamage 가 다시 한다):
-- 파괴된 차량은 후보가 아니고, 피해자 플레이어 = 운전자 우선 → 소유자, 있으면 canDamage, 둘 다 없으면 진영(괴수 → 차량 진영)만으로 판정한다.
-- 때릴 수 없는 차량이 CleaveCap 자리를 차지하지 않게 후보에서 뺀다.
local function canHitVehicle(player: Player, vehicle: Model): boolean
	local vehicleService = services.VehicleService
	local relationService = services.RelationService
	if vehicleService == nil or relationService == nil then
		return false
	end
	local ctx = vehicleService.getDamageContext(vehicle)
	if ctx == nil or ctx.Alive ~= true then
		return false
	end
	local victimPlayer: Player? = ctx.DriverPlayer or ctx.OwnerPlayer
	if victimPlayer ~= nil then
		return relationService.canDamage(player, victimPlayer) == true
	end
	return relationService.canDamageFaction(FACTION_MONSTER, ctx.Faction, false) == true
end

-- 공간 질의 한 번으로 모은 후보 중 때릴 수 있는 대상만. 플레이어 캐릭터는 RelationService.canDamage 통과, 플레이어가 아닌 것은 더미만(Studio 확인용),
-- 차량 Model(Humanoid 없음)은 VehicleService.getVehicleOf(파트)로 찾아 canHitVehicle 을 통과한 것만 별도 Id 로(6a, 계약 stage-6a.md §3.7).
-- 차량 안에 앉은 플레이어는 그 차량이 후보일 때 후보에서 뺀다: 차량이 대신 맞는다(탑승자만 맞고 차량 내구도는 그대로인 일을 막는다. 차량이 파괴되면 탑승자 처리는 VehicleService 가 한다).
-- 돌려주는 값: 후보 목록(MonsterMelee.Candidate), Id → 대상 모델·루트 위치
local function gatherCandidates(
	player: Player,
	character: Model,
	origin: Vector3,
	radius: number
): ({ MonsterMelee.Candidate }, { [string]: { Model: Model, Position: Vector3 } })
	local relationService = services.RelationService
	local combatService = services.CombatService
	local vehicleService = services.VehicleService
	local antiAirService = services.AntiAirService
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local parts = workspace:GetPartBoundsInRadius(origin, radius, params)

	local candidates: { MonsterMelee.Candidate } = {}
	local byId: { [string]: { Model: Model, Position: Vector3 } } = {}
	local seen: { [Model]: boolean } = {}
	local hitVehicles: { [Model]: boolean } = {}
	local seatedIn: { [string]: Model } = {} -- 후보 Id → 그 플레이어가 앉은 차량(걸러내기용)
	for _, part in parts do
		local model = humanoidModelOf(part)
		if model ~= nil and model ~= character and not seen[model] then
			seen[model] = true
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			local targetRoot = model:FindFirstChild(ROOT_PART) or model.PrimaryPart
			if humanoid ~= nil and humanoid.Health > 0 and targetRoot ~= nil and targetRoot:IsA("BasePart") then
				local victimPlayer = Players:GetPlayerFromCharacter(model)
				local id: string? = nil
				if victimPlayer ~= nil then
					if relationService ~= nil and relationService.canDamage(player, victimPlayer) == true then
						id = string.format("P%0" .. PLAYER_KEY_DIGITS .. "d", victimPlayer.UserId)
						if vehicleService ~= nil and humanoid.SeatPart ~= nil then
							local seated = vehicleService.getVehicleOf(humanoid.SeatPart)
							if seated ~= nil then
								seatedIn[id] = seated
							end
						end
					end
				elseif combatService ~= nil and combatService.isDummy(model) == true then
					id = dummyKey(model)
				end
				if id ~= nil then
					local position = (targetRoot :: BasePart).Position
					table.insert(candidates, { Id = id, Position = toVec(position), Radius = nil })
					byId[id] = { Model = model, Position = position }
				end
			end
		elseif model == nil then
			local turret: Model? = if antiAirService then antiAirService.getTurretOf(part) else nil
			local vehicle: Model? = turret or (if vehicleService then vehicleService.getVehicleOf(part) else nil)
			if vehicle ~= nil and not hitVehicles[vehicle] then
				hitVehicles[vehicle] = true
				if
					if turret then antiAirService.canDamage(turret, FACTION_MONSTER) else canHitVehicle(player, vehicle)
				then
					-- 위치 = 차량 경계 상자 중심, 반경 = 수평 반대각선의 절반(차량은 사람보다 커서 중심 거리만으로는 가장자리를 못 때린다)
					local boxCFrame, boxSize = ModelFactory.getBounds(vehicle)
					local position = boxCFrame.Position
					local id = vehicleKey(vehicle)
					table.insert(candidates, {
						Id = id,
						Position = toVec(position),
						Radius = Vector3.new(boxSize.X, 0, boxSize.Z).Magnitude / 2,
					})
					byId[id] = { Model = vehicle, Position = position }
				end
			end
		end
	end

	-- 차량이 후보인 차량 안의 탑승자는 뺀다(차량이 대신 맞는다)
	local vehicleCandidate: { [Model]: boolean } = {}
	for _, entry in byId do
		vehicleCandidate[entry.Model] = true
	end
	if next(seatedIn) ~= nil then
		local kept: { MonsterMelee.Candidate } = {}
		for _, candidate in candidates do
			local seated = seatedIn[candidate.Id]
			if seated ~= nil and vehicleCandidate[seated] == true then
				byId[candidate.Id] = nil
			else
				table.insert(kept, candidate)
			end
		end
		candidates = kept
	end
	return candidates, byId
end

local function validateAttack(direction: any): boolean
	return Validate.vector3(direction)
end

-- Monster.Attack (RemoteEvent, C→S). 한 동기 구간. 거절은 조용히 무시하고 카운터만 센다. 순서가 계약이다(§3.6).
local function onAttack(player: Player, direction: Vector3)
	-- 1) 접속 중·record·몸
	local record = records[player]
	local body = if record ~= nil then record.Body else nil
	if player.Parent ~= Players or record == nil or body == nil then
		reject(REJECT_NO_BODY)
		return
	end
	-- 2) 진영·스폰 단계·생존·스폰 보류(맵 생성 중)
	local spawnService = services.SpawnService
	if
		factionService.getFaction(player) ~= FACTION_MONSTER
		or (spawnService ~= nil and spawnService.getPhase(player) ~= PHASE_ALIVE)
		or body.Humanoid.Health <= 0
	then
		reject(REJECT_NOT_ALIVE)
		return
	end
	if spawnService ~= nil and spawnService.isSpawnHeld() == true then
		reject(REJECT_SPAWN_HELD)
		return
	end
	for _, name in
		{ Names.Attr.KaijuPhased, Names.Attr.KaijuSubmerged, Names.Attr.KaijuMotionLocked, Names.Attr.KaijuDisguised }
	do
		if body.Character:GetAttribute(name) == true then
			return
		end
	end
	-- 3) 방향(유한·길이 1 ± 허용)
	local melee = Config.Monster.Melee
	local aim = MonsterMelee.normalizeDirection(toVec(direction), melee.DirectionLengthTolerance)
	if aim == nil then
		reject(REJECT_BAD_DIRECTION)
		return
	end
	-- 4) 쿨다운: 서버가 가진 현재 능력치만 쓴다(클라이언트 값 무시)
	local stats = body.Stats
	local code, cooldownState =
		MonsterMelee.tryAttack(record.Attack, serverNow(), stats.AttackCooldown, melee.CooldownTolerance)
	if code ~= MonsterMelee.Code.Ok then
		reject(REJECT_TOO_SOON)
		return
	end
	record.Attack = cooldownState
	-- 5) 수평 투영(거의 수직이면 캐릭터가 바라보는 방향)
	local root = body.Root
	local look = root.CFrame.LookVector
	local flat = MonsterMelee.horizontalDirection(aim, toVec(look), melee.MinHorizontal)
	if flat == nil then
		reject(REJECT_BAD_DIRECTION)
		return
	end

	-- 6) 후보(공간 질의 1회) 7) 부채꼴 대상 → 피해
	local origin = root.Position
	local range = stats.AttackRange
	local candidates, byId = gatherCandidates(player, body.Character, origin, MonsterMelee.queryRadius(melee, range))
	local chosen = MonsterMelee.selectTargets(melee, range, toVec(origin), flat, candidates)
	local combatService = services.CombatService
	local hits: { Model } = {}
	for _, candidate in chosen do
		local target = byId[candidate.Id]
		if target ~= nil and combatService ~= nil then
			table.insert(hits, target.Model)
			combatService.applyDamage({
				Attacker = player,
				Victim = target.Model,
				Amount = stats.AttackDamage,
				Kind = Names.DamageKind.Melee,
				HitPos = target.Position,
				Source = body.MonsterId,
			})
		end
	end

	-- 8) 서버가 받아들인 공격: 번호를 올려 모든 클라이언트의 이펙트가 반응하게 하고, 9단계 건물 파괴 훅을 알린다
	record.AttackSeq += 1
	body.Character:SetAttribute(Names.Attr.MonsterAttackSeq, record.AttackSeq)
	counters.Attacks += 1
	verbose("%s 공격 %s: 대상 %d", player.Name, body.MonsterId, #hits)
	MonsterService.Attacked:Fire(player, origin, Vector3.new(flat.x, 0, flat.z), range, {
		MonsterId = body.MonsterId,
		AngleDegrees = melee.AngleDegrees,
		VerticalReach = melee.VerticalReach,
		Hits = hits,
	})
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 살아 있는 괴수 몸의 ID. 괴수 몸이 없으면(죽음·대기·다른 진영) nil
function MonsterService.getBodyGeometry(player: Player): MonsterStats.Geometry?
	local body = liveBody(records[player])
	return if body then MonsterBody.geometryOf(body.MonsterId) else nil
end

function MonsterService.refreshKaijuStats(player: Player)
	local body = liveBody(records[player])
	if body then
		applyStats(player, body)
	end
end

function MonsterService.createKaijuBody(player: Player): Model?
	return provideCharacter(player)
end

function MonsterService.confirmSelection(player: Player)
	local record = records[player]
	if record == nil or factionService.getFaction(player) ~= FACTION_MONSTER then
		return
	end
	ensurePick(record)
	if settlePick(record) then
		pushState(player, record)
	end
end

function MonsterService.getMonsterId(player: Player): string?
	local body = liveBody(records[player])
	if body == nil then
		return nil
	end
	return body.MonsterId
end

-- 지금 적용 중인 능력치(복사본). getMonsterId 가 nil 이면 nil
function MonsterService.getStats(player: Player): MonsterStats.Stats?
	local body = liveBody(records[player])
	if body == nil then
		return nil
	end
	return table.clone(body.Stats)
end

-- 다음 스폰에 쓸 선택(괴수 진영 여부와 무관하게 서버가 기억). 접속 중이 아니면 nil
function MonsterService.getSelection(player: Player): string?
	local record = records[player]
	if record == nil then
		return nil
	end
	return record.Selected
end

-- 서버 코드용 선택 변경(리모트와 같은 판정 = MonsterSelectState.decide). 반환 (ok, MonsterSelectState.Code)
function MonsterService.setSelection(player: Player, monsterId: any): (boolean, string)
	return applySelection(player, monsterId)
end

-- Tag.Monster 를 가진 Model(살아 있든 아니든)
function MonsterService.isMonster(instance: Instance?): boolean
	if typeof(instance) ~= "Instance" then
		return false
	end
	local target = instance :: Instance
	return target:IsA("Model") and CollectionService:HasTag(target, Names.Tag.Monster)
end

-- 근접 공격 수와 거절 사유별 카운터(복사본, 13단계 입력)
function MonsterService.getCounters(): { Attacks: number, Rejected: { [string]: number } }
	return { Attacks = counters.Attacks, Rejected = table.clone(counters.Rejected) }
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function MonsterService.Init(ctx: Context)
	services = ctx.Services
	factionService = services.FactionService
	assert(
		factionService ~= nil and factionService.FactionChanged ~= nil,
		"MonsterService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	serviceJanitor:Cleanup()

	-- 클라이언트가 WaitForChild 로 기다리는 이벤트는 첫 푸시 전에 미리 만들어 둔다. 이름마다 핸들러는 하나라 Init 을 다시 불러도 겹치지 않는다
	Net.event(Names.Remote.MonsterState)
	Net.onServerInvoke(Names.Remote.MonsterSelect, onSelect)
	Net.onServerInvoke(Names.Remote.MonsterGetState, onGetState)
	serviceJanitor:Add(Net.onServerEvent(Names.Remote.MonsterAttack, onAttack, validateAttack))

	serviceJanitor:Add(factionService.FactionChanged:Connect(onFactionChanged))
	serviceJanitor:Add(Players.PlayerAdded:Connect(ensureRecord))
	serviceJanitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	serviceJanitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	local spawnService = services.SpawnService
	if spawnService ~= nil then
		serviceJanitor:Add(spawnService.CharacterSpawned:Connect(onCharacterSpawned))
		serviceJanitor:Add(spawnService.CharacterDied:Connect(onCharacterDied))
		if spawnService.registerSpawnGate ~= nil then
			serviceJanitor:Add(spawnService.registerSpawnGate(PICK_GATE_KEY, pickGate))
		end
	end
	local shopService = services.ShopService
	if shopService ~= nil and shopService.UpgradeChanged ~= nil then
		serviceJanitor:Add(shopService.UpgradeChanged:Connect(onUpgradeChanged))
	end
	local dataService = services.DataService
	if dataService ~= nil and dataService.ProfileLoaded ~= nil then
		serviceJanitor:Add(dataService.ProfileLoaded:Connect(onProfileLoaded))
	end
	local mapService = services.MapService
	if mapService ~= nil and mapService.Ready ~= nil then
		serviceJanitor:Add(mapService.Ready:Connect(registerProviders)) -- 3b 가 Finish 에서 덮어쓴 뒤 다시 등록
	end
	registerProviders()

	-- 연결과 같은 동기 구간에서 이미 접속한 플레이어의 record 를 만든다(그 사이 접속이 빠지지 않는다)
	for _, player in Players:GetPlayers() do
		ensureRecord(player)
	end
end

function MonsterService.Start()
	local mapService = services.MapService
	if mapService ~= nil and mapService.isReady() == true then
		registerProviders()
	end
end

return MonsterService
