--!strict
-- [서버 서비스 · Priority 60] CombatService: 발사 검증·서버 히트스캔·applyDamage 단일 경로·킬 크레딧·포인트 연결·인간 자동 회복·Fx.
-- 계약: docs/stages/stage-4.md §3.7, §6, §7, §8 (D-082~D-084, D-086~D-089).
-- (D-398) 휴대 무기 설정에 Projectile 표가 있으면(휴대용 로켓 발사기) 같은 검증(1~5)을 거친 뒤 히트스캔 대신 ProjectileService.spawn 으로 투사체를 날린다. 원점·방향·피해·속도·사거리·중력은 서버가 정한다.
--
-- 이 파일은 얇은 연결부다. 규칙은 순수 모듈이 한다: 탄도 = Logic/Ballistics·Logic/InfantryRocket·Logic/BallisticRules, 데미지·킬 크레딧·회복 = Logic/DamageRules.
-- 여기서는 Roblox 사실(Player·Humanoid·태그·Raycast·RelationService 결과)을 순수 규칙의 입력으로 바꾸고, 결과를 적용(TakeDamage·시그널·리모트)한다.
--
-- [핵심 불변식]
--   - 데미지는 applyDamage 로만 들어간다(5·6·7·8·9단계 공용). 발사 → 레이캐스트 → applyDamage 도 같은 길이다. 한 동기 구간이라 yield 가 없다.
--   - 클라이언트는 (슬롯, 조준 단위 방향, 시각, 발사 번호)만 보낸다. 원점·난수·맞은 대상·피해량은 전부 서버가 정한다.
--   - 유효 데미지 = 적용 전후 Humanoid 체력 차(ForceField·과잉 데미지 제외). 포인트·킬 크레딧·히트 마커는 유효 데미지가 있을 때만.
--   - 사망은 같은 Humanoid 에서 한 번만 처리한다(applyDamage 가 먼저, Humanoid.Died 는 task.defer 로 미뤄 중복이면 건너뜀).
--   - 서비스끼리 require 하지 않는다. PointsService 가 없거나 오류가 나도 데미지 처리는 계속한다(pcall + 경고).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Ballistics = require(Shared:WaitForChild("Logic"):WaitForChild("Ballistics"))
local BallisticRules = require(Shared:WaitForChild("Logic"):WaitForChild("BallisticRules"))
local DamageRules = require(Shared:WaitForChild("Logic"):WaitForChild("DamageRules"))
local InfantryRocket = require(Shared:WaitForChild("Logic"):WaitForChild("InfantryRocket"))
local VehicleDamage = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleDamage"))
local WeaponData = require(Shared:WaitForChild("EquipmentData")).Rifles
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

export type DamageResult = {
	Applied: boolean,
	Code: string,
	Effective: number,
	Killed: boolean,
}

type Stats = {
	Shots: number,
	Hits: number,
	Kills: number,
	Rejected: { [string]: number },
}

type PlayerRecord = {
	LastLogAt: { [string]: number }, -- 거절 사유 → 마지막 경고 로그 시각
	Janitor: Janitor.Janitor, -- 캐릭터 하나의 수명 동안 유지되는 연결
	Regen: { State: DamageRules.RegenState, Humanoid: Humanoid }?, -- 인간만(살아 있는 동안)
}

-- 한 발(펠릿 묶음)에서 피해자 한 명이 받는 합계
type HitTally = {
	Victim: Player | Model,
	Amount: number,
	Head: boolean,
	HitPos: Vector3,
}

local CombatService = {}
CombatService.Name = "CombatService"
CombatService.Priority = 60

-- 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   Damaged: :Connect(function(attacker: Player?, victim: Player | Model, amount: number, effective: number, kind: string, info: { Source: string?, HitPos: Vector3?, Headshot: boolean }) end)
--     amount = 배율 적용 후 최종 피해량, effective = 실제로 깎인 체력(0 이면 발화하지 않는다)
--   Killed: :Connect(function(killer: Player?, victim: Player | Model, kind: string) end)   killer = 킬 크레딧 창 안의 마지막 가해자(없으면 nil)
--   BulletBlocked: :Connect(function(attacker: Player, hit: Instance, position: Vector3, normal: Vector3, weaponId: string) end)   Bullet 이 데미지 없이 막힌 곳(9단계 훅)
CombatService.Damaged = Signal.new()
CombatService.Killed = Signal.new()
CombatService.BulletBlocked = Signal.new()

local CODE_INVALID = "Invalid"
local CODE_NO_HUMANOID = "NoHumanoid"
local CODE_NO_EFFECT = "NoEffect"
local CODE_OK = DamageRules.Code.Ok

-- 발사 거절 사유(getStats().Rejected 의 키). WeaponService.tryConsumeShot 의 코드는 그대로 센다.
local REJECT_BAD_SEQ = "BadSeq"
local REJECT_NOT_ALIVE = "NotAlive"
local REJECT_BAD_TIME = "BadTime"
local REJECT_BAD_DIRECTION = "BadDirection"
local REJECT_SEATED = "Seated" -- 6a: 차량 좌석에 앉아 있으면 소지품 무기 사격 금지(D-137)
local REJECT_NOT_READY = "NotReady" -- D-398: 투사체 서비스가 없거나 발사 정의가 이상해 로켓을 날리지 못했다(동시 상한은 ProjectileService 가 돌려준 코드 그대로 센다)

local DEFAULT_KILL_KIND = Names.DamageKind.Environment
local PHASE_ALIVE = "Alive"
local ROOT_PART = "HumanoidRootPart"
local HEAD_PART = "Head"

local records: { [Player]: PlayerRecord } = {}
local credits: DamageRules.CreditBook = DamageRules.newCreditBook()
local victimKeys: { [Humanoid]: string } = setmetatable({}, { __mode = "k" }) :: any
local processedDeaths: { [Humanoid]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local nextVictimKey = 0
local stats: Stats = { Shots = 0, Hits = 0, Kills = 0, Rejected = {} }
local rng = Random.new()
local serviceJanitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)
local regenElapsed = 0

-- Init 에서 채운다. 그 전에 부르면 오류(프로그래밍 실수를 빨리 드러낸다). 나머지 서비스는 없을 수 있다(시험 세계).
local services: { [string]: any } = {}
local factionService: any = nil
local relationService: any = nil

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function assertReady()
	assert(factionService ~= nil and relationService ~= nil, "CombatService: Init 이전에 호출됐다")
end

local function isInstance(value: any): boolean
	return typeof(value) == "Instance"
end

local function isPlayer(value: any): boolean
	return isInstance(value) and (value :: Instance):IsA("Player")
end

local function ensureRecord(player: Player): PlayerRecord
	local record = records[player]
	if record == nil then
		record = { LastLogAt = {}, Janitor = Janitor.new(), Regen = nil }
		records[player] = record
	end
	return record
end

-- 피해자 Humanoid 의 킬 크레딧 키(Humanoid 마다 유일, 새 캐릭터는 새 키)
local function victimKeyOf(humanoid: Humanoid): string
	local key = victimKeys[humanoid]
	if key == nil then
		nextVictimKey += 1
		key = "v" .. tostring(nextVictimKey)
		victimKeys[humanoid] = key
	end
	return key
end

local function humanoidOf(model: Instance?): Humanoid?
	if model == nil then
		return nil
	end
	return model:FindFirstChildOfClass("Humanoid")
end

-- 더미 표적: Tag.CombatDummy 이고 Humanoid 를 가진 Model
function CombatService.isDummy(model: Instance): boolean
	if not isInstance(model) or not model:IsA("Model") then
		return false
	end
	return CollectionService:HasTag(model, Names.Tag.CombatDummy) and humanoidOf(model) ~= nil
end

function CombatService.getStats(): { Shots: number, Hits: number, Kills: number, Rejected: { [string]: number } }
	return {
		Shots = stats.Shots,
		Hits = stats.Hits,
		Kills = stats.Kills,
		Rejected = table.clone(stats.Rejected),
	}
end

-- 거절은 조용히 무시하고 카운터만 올린다. 경고 로그는 (플레이어, 사유)별로 SuspicionLogInterval 마다 한 줄.
local function reject(player: Player, reason: string, now: number)
	stats.Rejected[reason] = (stats.Rejected[reason] or 0) + 1
	local record = records[player]
	if record == nil then
		return
	end
	local last = record.LastLogAt[reason]
	if last == nil or now - last >= Config.Combat.SuspicionLogInterval then
		record.LastLogAt[reason] = now
		Log.warn("Combat", "%s: 발사 거절(%s)", player.Name, reason)
	end
end

----------------------------------------------------------------------
-- 포인트 위임(PointsService 가 없거나 오류가 나도 데미지 처리는 계속한다)
----------------------------------------------------------------------

-- 둘 다 접속 중인 서로 다른 플레이어이고 포인트 대상(적이거나 NonEnemyMultiplier > 0)인가
local function pointsEligible(attacker: Player?, victim: Player?): boolean
	if attacker == nil or victim == nil or attacker == victim then
		return false
	end
	return DamageRules.shouldAwardPoints(relationService.isEnemy(attacker, victim), Config.Points.NonEnemyMultiplier)
end

local function delegatePoints(method: string, label: string, attacker: Player, victim: Player, effective: number?)
	local pointsService = services.PointsService
	if pointsService == nil or type(pointsService[method]) ~= "function" then
		return
	end
	local ok, err = pcall(pointsService[method], attacker, victim, effective)
	if not ok then
		Log.warn(
			"Combat",
			"PointsService.%s 오류(%s), 데미지 처리는 계속한다: %s",
			method,
			label,
			tostring(err)
		)
	end
end

----------------------------------------------------------------------
-- 사망 처리(한 Humanoid 에서 한 번)
----------------------------------------------------------------------

-- UserId 로 접속 중인 플레이어를 찾는다(없으면 nil). 킬러가 나갔는지 보는 용도라 GetPlayers 로 충분하다.
local function connectedPlayerById(userId: number): Player?
	for _, player in Players:GetPlayers() do
		if player.UserId == userId then
			return player
		end
	end
	return nil
end

-- kindOverride: applyDamage 경로는 마지막 일격의 종류. Died 경로는 nil(킬 크레딧 기록의 종류, 없으면 "Environment").
-- 반환: 이번 호출에서 처리했는가(이미 처리했으면 false).
local function resolveDeath(humanoid: Humanoid, victim: Player | Model, kindOverride: string?): boolean
	if processedDeaths[humanoid] then
		return false
	end
	processedDeaths[humanoid] = true

	local key = victimKeyOf(humanoid)
	local killerId, creditKind = DamageRules.creditResolve(Config.Combat, credits, key, serverNow())
	local killer: Player? = nil
	if killerId ~= nil then
		killer = connectedPlayerById(killerId) -- 킬러가 나갔으면 nil: 귀속하지 않는다
	end
	local kind = kindOverride or creditKind or DEFAULT_KILL_KIND

	stats.Kills += 1
	CombatService.Killed:Fire(killer, victim, kind)

	local victimPlayer: Player? = if isPlayer(victim) then victim :: Player else nil
	if killer ~= nil and victimPlayer ~= nil and pointsEligible(killer, victimPlayer) then
		delegatePoints("awardKill", "킬", killer, victimPlayer, nil)
	end
	DamageRules.creditClear(credits, key)
	return true
end

----------------------------------------------------------------------
-- applyDamage
----------------------------------------------------------------------

local function failure(code: string): DamageResult
	return { Applied = false, Code = code, Effective = 0, Killed = false }
end

----------------------------------------------------------------------
-- 차량 피해(6a, D-134·D-135): Humanoid 가 없는 차량 Model 이 피해자일 때의 분기. 내구도·파괴는 VehicleService 가 하고 여기서는 피아·배율만 정한다.
-- 킬 크레딧 기록·포인트·회복 지연은 하지 않는다(D-134). 규칙은 순수 모듈 Logic/VehicleDamage·DamageRules 가 한다.
----------------------------------------------------------------------

type VehicleDecision = {
	Id: string,
	Allowed: boolean,
	Code: string,
	Faction: string,
	AttackerFaction: string?,
}

-- 차량 피해 적용 가능 판정. 피해자 플레이어 = 운전자 우선, 없으면 소유자, 없으면 진영만으로 판정한다. 차량 맥락이 없으면(차량이 아니다) nil.
local function decideVehicle(
	attackerPlayer: Player?,
	attackerFactionArg: string?,
	kind: string,
	vehicle: Model
): VehicleDecision?
	local ctx = services.VehicleService.getDamageContext(vehicle)
	if ctx == nil then
		return nil
	end
	local attackerFaction: string? = attackerFactionArg
	if attackerPlayer ~= nil then
		attackerFaction = factionService.getFaction(attackerPlayer)
	end
	local driverPlayer: Player? = ctx.DriverPlayer
	local ownerPlayer: Player? = ctx.OwnerPlayer
	local targetKind = VehicleDamage.relationTarget(
		if driverPlayer ~= nil then driverPlayer.UserId else nil,
		if ownerPlayer ~= nil then ownerPlayer.UserId else nil
	)
	local victimPlayer: Player? = nil
	if targetKind == "Driver" then
		victimPlayer = driverPlayer
	elseif targetKind == "Owner" then
		victimPlayer = ownerPlayer
	end
	local relationAllows = false
	if attackerPlayer ~= nil and victimPlayer ~= nil then
		relationAllows = relationService.canDamage(attackerPlayer :: Player, victimPlayer :: Player) == true
	elseif attackerFaction ~= nil then
		relationAllows = relationService.canDamageFaction(attackerFaction, ctx.Faction, false) == true
	end
	local allowed, code = DamageRules.decide(Config.Combat, {
		Kind = kind,
		AttackerIsPlayer = attackerPlayer ~= nil,
		AttackerFaction = attackerFaction,
		VictimIsPlayer = false,
		VictimIsDummy = false,
		VictimAlive = ctx.Alive == true,
		IsSelf = attackerPlayer ~= nil and attackerPlayer == victimPlayer,
		RelationAllows = relationAllows,
	})
	return { Id = ctx.Id, Allowed = allowed, Code = code, Faction = ctx.Faction, AttackerFaction = attackerFaction }
end

-- 사격 레이가 맞은 차량에 피해를 줄 수 있는가(사격자 본인의 소유·탑승 차량 포함 — 자해 종류가 아니면 막힌다). 불가이면 탄은 통과한다.
local function vehicleDamageAllowed(shooter: Player, vehicle: Model): boolean
	local decision = decideVehicle(shooter, nil, Names.DamageKind.Bullet, vehicle)
	return decision ~= nil and decision.Allowed
end

local function applyVehicleDamage(req: any, vehicle: Model): DamageResult
	local kind: string = req.Kind
	local attackerPlayer: Player? = req.Attacker
	local decision = decideVehicle(attackerPlayer, req.AttackerFaction, kind, vehicle)
	if decision == nil then
		return failure(CODE_INVALID)
	end
	if not decision.Allowed then
		return failure(decision.Code)
	end
	local final = VehicleDamage.finalAmount(
		Config.Vehicle,
		DamageRules.sanitizeAmount(Config.Combat, req.Amount),
		kind,
		DamageRules.versusMultiplier(Config.Combat, decision.AttackerFaction, decision.Faction, false),
		decision.Id
	)
	if final <= 0 then
		return failure(CODE_NO_EFFECT)
	end
	local result = services.VehicleService.damage(vehicle, final, {
		Attacker = attackerPlayer,
		AttackerFaction = decision.AttackerFaction,
		Kind = kind,
		Source = req.Source,
		HitPos = req.HitPos,
	})
	if not result.Applied then
		return failure(CODE_NO_EFFECT)
	end
	if result.Effective > 0 then
		local info = { Source = req.Source, HitPos = req.HitPos, Headshot = false }
		CombatService.Damaged:Fire(attackerPlayer, vehicle, final, result.Effective, kind, info)
	end
	if result.Destroyed then
		CombatService.Killed:Fire(attackerPlayer, vehicle, kind)
	end
	return { Applied = true, Code = CODE_OK, Effective = result.Effective, Killed = result.Destroyed }
end

local function turretOf(instance: Instance): Model?
	local service = services.AntiAirService
	return if service then service.getTurretOf(instance) else nil
end

local function attackFaction(attacker: Player?, fallback: string?): string?
	return if attacker then factionService.getFaction(attacker) else fallback
end

local function blocksDamage(attacker: Player?, victim: Model?): boolean
	local source = if attacker then attacker.Character else nil
	return (
		source ~= nil
		and (
			source:GetAttribute(Names.Attr.KaijuPhased) == true
			or source:GetAttribute(Names.Attr.KaijuDisguised) == true
			or source:GetAttribute(Names.Attr.KaijuSubmerged) == true
		)
	) or (victim ~= nil and victim:GetAttribute(Names.Attr.KaijuPhased) == true)
end

-- 5·6·7·8·9단계 공용 데미지 창구. 동기(yield 없음).
--   req = { Attacker: Player?, AttackerFaction: string?, Victim: Player | Model, Amount: number, Kind: string, HitPos: Vector3?, Source: string?, Headshot: boolean? }
function CombatService.applyDamage(req: any): DamageResult
	assertReady()
	-- ① 형식 검증
	if type(req) ~= "table" then
		return failure(CODE_INVALID)
	end
	local victim: any = req.Victim
	local kind: any = req.Kind
	local attacker: any = req.Attacker
	local attackerFactionArg: any = req.AttackerFaction
	if
		type(req.Amount) ~= "number"
		or type(kind) ~= "string"
		or Names.DamageKind[kind] == nil
		or (attacker ~= nil and not isPlayer(attacker))
		or (attackerFactionArg ~= nil and type(attackerFactionArg) ~= "string")
		or not isInstance(victim)
	then
		return failure(CODE_INVALID)
	end

	if blocksDamage(attacker, if victim:IsA("Player") then victim.Character else victim) then
		return failure(CODE_NO_EFFECT)
	end
	local turret = turretOf(victim)
	if turret ~= nil then
		local faction = attackFaction(attacker, attackerFactionArg)
		local effective, destroyed =
			services.AntiAirService.damage(turret, faction, DamageRules.sanitizeAmount(Config.Combat, req.Amount))
		if effective <= 0 then
			return failure(CODE_NO_EFFECT)
		end
		CombatService.Damaged:Fire(
			attacker,
			turret,
			req.Amount,
			effective,
			kind,
			{ Source = req.Source, HitPos = req.HitPos }
		)
		if destroyed then
			CombatService.Killed:Fire(attacker, turret, kind)
		end
		return { Applied = true, Code = CODE_OK, Effective = effective, Killed = destroyed }
	end

	-- 6a: Humanoid 없는 차량 Model 은 차량 분기로(VehicleService 가 있을 때만, 기존 동작 불변)
	local vehicleService = services.VehicleService
	if
		vehicleService ~= nil
		and (victim :: Instance):IsA("Model")
		and humanoidOf(victim :: Instance) == nil
		and vehicleService.isVehicle(victim) == true
	then
		return applyVehicleDamage(req, victim :: Model)
	end

	-- ② 피해자 Humanoid·플레이어·더미·진영 조회
	local victimPlayer: Player? = nil
	local victimModel: Model
	if (victim :: Instance):IsA("Player") then
		victimPlayer = victim :: Player
		local character = victimPlayer.Character
		if character == nil then
			return failure(CODE_NO_HUMANOID)
		end
		victimModel = character
	elseif (victim :: Instance):IsA("Model") then
		victimModel = victim :: Model
		-- 플레이어 캐릭터 Model 을 넘겨도 Player 와 같은 길(클랜·자해·포인트·회복 지연·Killed 인자)을 타게 Player 로 되돌린다.
		-- 5~9단계(근접·기관포·폭발 범위 검색)는 파트에서 올라가 찾은 Model 을 그대로 넘기기 쉽다.
		victimPlayer = Players:GetPlayerFromCharacter(victimModel)
	else
		return failure(CODE_INVALID)
	end
	local humanoid = humanoidOf(victimModel)
	if humanoid == nil then
		return failure(if victimPlayer ~= nil then CODE_NO_HUMANOID else CODE_INVALID)
	end

	local victimIsDummy = victimPlayer == nil and CombatService.isDummy(victimModel)
	local victimFaction: string? = nil
	if victimPlayer ~= nil then
		victimFaction = factionService.getFaction(victimPlayer)
	elseif not victimIsDummy then
		local attribute = victimModel:GetAttribute(Names.Attr.Faction)
		victimFaction = if type(attribute) == "string" then attribute else nil
	end
	local attackerPlayer: Player? = attacker
	local attackerFaction: string? = attackerFactionArg
	if attackerPlayer ~= nil then
		attackerFaction = factionService.getFaction(attackerPlayer)
	end

	-- ③ 적용 판정(피아·자해·종류·생존)
	local relationAllows = false
	if attackerPlayer ~= nil and victimPlayer ~= nil then
		relationAllows = relationService.canDamage(attackerPlayer, victimPlayer) == true
	elseif attackerFaction ~= nil and not victimIsDummy then
		relationAllows = relationService.canDamageFaction(attackerFaction, victimFaction, false) == true
	end
	local allowed, code = DamageRules.decide(Config.Combat, {
		Kind = kind,
		AttackerIsPlayer = attackerPlayer ~= nil,
		AttackerFaction = attackerFaction,
		VictimIsPlayer = victimPlayer ~= nil,
		VictimIsDummy = victimIsDummy,
		VictimAlive = humanoid.Health > 0,
		IsSelf = attackerPlayer ~= nil and attackerPlayer == victimPlayer,
		RelationAllows = relationAllows,
	})
	if not allowed then
		return failure(code)
	end

	-- ④ 최종 피해량
	local amount = DamageRules.finalAmount(Config.Combat, req.Amount, attackerFaction, victimFaction, victimIsDummy)
	if amount <= 0 then
		return failure(CODE_NO_EFFECT)
	end

	-- ⑤ 적용: 유효 데미지 = 적용 전후 체력 차
	local before = humanoid.Health
	humanoid:TakeDamage(amount)
	local effective = DamageRules.effective(before, humanoid.Health)

	-- ⑥ 유효 데미지가 있을 때만: 회복 지연·킬 크레딧·시그널·포인트
	if effective > 0 then
		local now = serverNow()
		if victimPlayer ~= nil then
			local victimRecord = records[victimPlayer]
			local regen = if victimRecord ~= nil then victimRecord.Regen else nil
			if regen ~= nil and regen.Humanoid == humanoid then
				regen.State = DamageRules.regenNoteHit(regen.State, now)
			end
		end
		if attackerPlayer ~= nil and attackerPlayer ~= victimPlayer then
			DamageRules.creditRecord(
				Config.Combat,
				credits,
				victimKeyOf(humanoid),
				attackerPlayer.UserId,
				effective,
				now,
				kind
			)
		end
		local info = { Source = req.Source, HitPos = req.HitPos, Headshot = req.Headshot == true }
		CombatService.Damaged:Fire(attackerPlayer, victimPlayer or victimModel, amount, effective, kind, info)
		if attackerPlayer ~= nil and pointsEligible(attackerPlayer, victimPlayer) then
			delegatePoints("awardDamage", "데미지", attackerPlayer, victimPlayer :: Player, effective)
		end
	end

	-- ⑦ 체력이 0 이하이고 아직 처리하지 않은 Humanoid 이면 사망 처리
	local killed = false
	if humanoid.Health <= 0 then
		killed = resolveDeath(humanoid, victimPlayer or victimModel, kind)
	end
	return { Applied = true, Code = CODE_OK, Effective = effective, Killed = killed }
end

-- 6b: applyDamage ①~③(형식·차량 분기·피해자 조회·DamageRules.decide)의 예행 판정(투사체가 데미지 불가 대상을 통과할지 정할 때 쓴다).
-- 상태를 바꾸지 않는다(체력·킬 크레딧·시그널·포인트 없음). Applied 가 될 수 있으면 true. 피해량(NoEffect)은 보지 않는다.
--   req = { Attacker: Player?, AttackerFaction: string?, Victim: Player | Model, Kind: string }
function CombatService.canDamage(req: any): boolean
	assertReady()
	-- ① 형식 검증(applyDamage 와 같다. Amount 는 보지 않는다)
	if type(req) ~= "table" then
		return false
	end
	local victim: any = req.Victim
	local kind: any = req.Kind
	local attacker: any = req.Attacker
	local attackerFactionArg: any = req.AttackerFaction
	if
		type(kind) ~= "string"
		or Names.DamageKind[kind] == nil
		or (attacker ~= nil and not isPlayer(attacker))
		or (attackerFactionArg ~= nil and type(attackerFactionArg) ~= "string")
		or not isInstance(victim)
	then
		return false
	end

	local turret = turretOf(victim)
	if blocksDamage(attacker, if victim:IsA("Player") then victim.Character else victim) then
		return false
	end
	if turret ~= nil then
		return services.AntiAirService.canDamage(turret, attackFaction(attacker, attackerFactionArg))
	end

	-- 차량 분기
	local vehicleService = services.VehicleService
	if
		vehicleService ~= nil
		and (victim :: Instance):IsA("Model")
		and humanoidOf(victim :: Instance) == nil
		and vehicleService.isVehicle(victim) == true
	then
		local decision = decideVehicle(attacker, attackerFactionArg, kind, victim :: Model)
		if decision == nil then
			return false
		end
		return decision.Allowed
	end

	-- ② 피해자 Humanoid·플레이어·더미·진영 조회
	local victimPlayer: Player? = nil
	local victimModel: Model
	if (victim :: Instance):IsA("Player") then
		victimPlayer = victim :: Player
		local character = victimPlayer.Character
		if character == nil then
			return false
		end
		victimModel = character
	elseif (victim :: Instance):IsA("Model") then
		victimModel = victim :: Model
		victimPlayer = Players:GetPlayerFromCharacter(victimModel :: Model)
	else
		return false
	end
	local humanoid = humanoidOf(victimModel)
	if humanoid == nil then
		return false
	end
	local victimIsDummy = victimPlayer == nil and CombatService.isDummy(victimModel)
	local victimFaction: string? = nil
	if victimPlayer ~= nil then
		victimFaction = factionService.getFaction(victimPlayer)
	elseif not victimIsDummy then
		local attribute = victimModel:GetAttribute(Names.Attr.Faction)
		victimFaction = if type(attribute) == "string" then attribute else nil
	end
	local attackerPlayer: Player? = attacker
	local attackerFaction: string? = attackerFactionArg
	if attackerPlayer ~= nil then
		attackerFaction = factionService.getFaction(attackerPlayer)
	end

	-- ③ 적용 판정(피아·자해·종류·생존)
	local relationAllows = false
	if attackerPlayer ~= nil and victimPlayer ~= nil then
		relationAllows = relationService.canDamage(attackerPlayer :: Player, victimPlayer :: Player) == true
	elseif attackerFaction ~= nil and not victimIsDummy then
		relationAllows = relationService.canDamageFaction(attackerFaction, victimFaction, false) == true
	end
	local allowed = DamageRules.decide(Config.Combat, {
		Kind = kind,
		AttackerIsPlayer = attackerPlayer ~= nil,
		AttackerFaction = attackerFaction,
		VictimIsPlayer = victimPlayer ~= nil,
		VictimIsDummy = victimIsDummy,
		VictimAlive = humanoid.Health > 0,
		IsSelf = attackerPlayer ~= nil and attackerPlayer == victimPlayer,
		RelationAllows = relationAllows,
	})
	return allowed
end

----------------------------------------------------------------------
-- 발사 처리
----------------------------------------------------------------------

-- 맞은 Instance 에서 부모 사슬을 올라가 Humanoid 를 가진 Model 을 찾는다(없으면 nil = 세계 파트).
local function characterModelOf(instance: Instance): Model?
	local current: Instance? = instance
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") and current:FindFirstChildOfClass("Humanoid") ~= nil then
			return current :: Model
		end
		current = current.Parent
	end
	return nil
end

-- 눈 위치: Head 위치, 없으면 루트 + EyeHeightFallback
local function eyePosition(character: Model, root: BasePart): Vector3
	local head = character:FindFirstChild(HEAD_PART)
	if head ~= nil and head:IsA("BasePart") then
		return (head :: BasePart).Position
	end
	return root.Position + Vector3.new(0, Config.Combat.EyeHeightFallback, 0)
end

-- 총구 점이 벽 너머(또는 안)에 놓이지 않게 눈 → 총구 선분을 한 번 쏴 본다(사격자 캐릭터 제외, Raycast +1).
-- 막히면 눈을 원점으로 쓴다: 거기서 쏜 탄은 바로 그 벽에 맞아 BulletBlocked 로 끝난다(총구 오프셋을 벽 반대편으로 밀어 넣는 우회 차단).
-- 오프셋이 0 이라 눈 = 총구이면 쏘지 않는다.
local function muzzleOriginChecked(character: Model, eye: Vector3, muzzle: Vector3): Vector3
	local offset = muzzle - eye
	if offset.Magnitude <= 0 then
		return muzzle
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = Config.Combat.IgnoreWater
	params.FilterDescendantsInstances = { character }
	if workspace:Raycast(eye, offset, params) ~= nil then
		return eye
	end
	return muzzle
end

local function toVec(v: Vector3): Ballistics.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function fromVec(v: Ballistics.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

-- 맞은 캐릭터가 피해자 후보인가: 플레이어이거나 더미. 반환 (피해자, 데미지를 줄 수 있는가). 그 밖의 Humanoid 모델은 nil(세계 취급).
local function resolveVictim(shooter: Player, model: Model): (Player | Model | nil, boolean)
	local humanoid = humanoidOf(model)
	if humanoid == nil then
		return nil, false
	end
	local alive = humanoid.Health > 0
	local victimPlayer = Players:GetPlayerFromCharacter(model)
	if victimPlayer ~= nil then
		return victimPlayer, alive and relationService.canDamage(shooter, victimPlayer) == true
	end
	if CombatService.isDummy(model) then
		return model, alive
	end
	return nil, false
end

-- 펠릿 한 발을 쏜다. 맞은 피해자 합계를 tallies 에 더하고 탄도 끝점을 돌려준다.
local function firePellet(
	shooter: Player,
	character: Model,
	weaponId: string,
	cfg: any,
	origin: Vector3,
	direction: Vector3,
	range: number,
	tallies: { [any]: HitTally },
	order: { HitTally }
): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = Config.Combat.IgnoreWater
	local vehicleService = services.VehicleService
	if vehicleService ~= nil then
		vehicleService.useBulletRaycast(params)
	end
	local filter: { Instance } = { character }
	local passes = 0
	while true do
		params.FilterDescendantsInstances = filter
		local result = workspace:Raycast(origin, direction * range, params)
		if result == nil then
			return origin + direction * range
		end
		local windowVehicle = if vehicleService ~= nil then vehicleService.windowVehicleOf(result.Instance) else nil
		local model: Model? = nil
		local victim: (Player | Model)? = nil
		local damageable = false
		local distance = result.Distance
		if windowVehicle ~= nil then
			local player, occupantHit = vehicleService.traceWindow(
				windowVehicle,
				result.Position,
				direction * (range - result.Distance),
				filter,
				params.IgnoreWater
			)
			if
				player == nil
				or occupantHit == nil
				or not CombatService.canDamage({
					Attacker = shooter,
					Victim = player,
					Kind = Names.DamageKind.Bullet,
				})
			then
				return result.Position
			end
			victim, damageable = player, true
			distance += occupantHit.Distance
			result = occupantHit
		else
			model = characterModelOf(result.Instance)
			if model ~= nil then
				if vehicleService ~= nil and vehicleService.seatedVehicleOf(model) ~= nil then
					victim = model -- 창문을 먼저 통과한 탄만 탑승자를 직접 맞힐 수 있다
				else
					victim, damageable = resolveVictim(shooter, model)
				end
			else
				local turret = turretOf(result.Instance)
				if turret ~= nil then
					model, victim = turret, turret
					damageable = services.AntiAirService.canDamage(turret, attackFaction(shooter, nil))
				elseif vehicleService ~= nil then
					-- 6a: 캐릭터가 아니면 차량 파트인지 본다(차량 Model 이 피해자 후보. 데미지 불가 차량은 아래 통과 규칙을 그대로 탄다)
					local vehicle = vehicleService.getVehicleOf(result.Instance)
					if vehicle ~= nil then
						model, victim, damageable = vehicle, vehicle, vehicleDamageAllowed(shooter, vehicle)
					end
				end
			end
		end
		if victim == nil then
			-- 세계 파트·건물·지형·그 밖: 거기서 끝(데미지 없음)
			CombatService.BulletBlocked:Fire(shooter, result.Instance, result.Position, result.Normal, weaponId)
			return result.Position
		end
		if damageable then
			local damage = Ballistics.pelletDamage(cfg, Config.Combat, distance, result.Instance.Name)
			local tally = tallies[victim]
			if tally == nil then
				tally = { Victim = victim, Amount = 0, Head = false, HitPos = result.Position }
				tallies[victim] = tally
				table.insert(order, tally)
			end
			tally.Amount += damage
			if Ballistics.isHead(Config.Combat, result.Instance.Name) then
				tally.Head = true
			end
			return result.Position
		end
		-- 데미지 불가 대상(같은 클랜·괴수↔괴수·죽은 대상 등): 그 캐릭터를 필터에 넣고 다시 쏜다(탄당 MaxPassThrough 회까지)
		if passes >= Config.Combat.MaxPassThrough then
			return result.Position
		end
		passes += 1
		table.insert(filter, model :: Model)
	end
end

-- D-398 휴대용 로켓 발사기: 탄은 이미 tryConsumeShot 으로 확정했다. 서버가 정한 원점·방향·중력(탄도 규칙의 단 하나의 입구 BallisticRules.gravityFor)으로 ProjectileService.spawn 을 부른다.
-- 사격자 본인의 캐릭터는 투사체가 맞지 않는 대상(IgnoreInstances)이다. 폭발 피해는 ProjectileService 가 CombatService.applyDamage(종류 Heavy)로만 넣는다 — 같은 진영·같은 클랜·죽은 대상은 기존 규칙대로 통과한다.
-- 투사체를 못 만들면(동시 투사체 상한·서비스 없음) 쓴 탄을 되돌리고 거절로 센다. 반환: 날렸는가.
local function launchRocket(
	player: Player,
	character: Model,
	slot: number,
	shot: any,
	origin: Vector3,
	direction: Ballistics.Vec3,
	seq: number,
	now: number
): boolean
	local projectileService = services.ProjectileService
	local info = WeaponData.Info[shot.WeaponId]
	local gravity = BallisticRules.gravityFor(Config.Ballistics, info, shot.Cfg.Projectile.Gravity)
	local spec = InfantryRocket.projectileSpec(shot.Cfg, Config.Combat, toVec(origin), direction, gravity)
	local code = REJECT_NOT_READY
	if projectileService ~= nil and spec ~= nil then
		local id, spawnCode = projectileService.spawn({
			Attacker = player,
			WeaponId = shot.WeaponId,
			Kind = Names.DamageKind.Heavy,
			Origin = origin,
			Velocity = fromVec(spec.Velocity),
			Gravity = spec.Gravity,
			Lifetime = spec.Lifetime,
			MaxRange = spec.MaxRange,
			Explosion = spec.Explosion,
			IgnoreInstances = { character },
			FireSeq = seq,
		})
		if id ~= nil then
			return true
		end
		code = spawnCode
	end
	if services.WeaponService ~= nil then
		services.WeaponService.refundShot(player, slot, shot)
	end
	stats.Shots -= 1
	reject(player, code, now)
	return false
end

-- 로켓이 피해를 주면 사격자 본인에게 히트 마커를 보낸다(투사체는 발사 순간에 맞고 안 맞고를 모르므로 Combat.Hit 을 폭발 피해 쪽에서 보낸다). 즉시 명중 무기는 onFire 가 보낸다.
local function onRocketDamage(
	attacker: Player?,
	victim: any,
	_amount: number,
	effective: number,
	_kind: string,
	info: any
)
	local source = if type(info) == "table" then info.Source else nil
	if attacker == nil or type(source) ~= "string" or not InfantryRocket.isProjectile(Config.Weapons[source]) then
		return
	end
	local model: Instance? = if isPlayer(victim) then (victim :: Player).Character else victim
	local dead = false
	if model ~= nil then
		local humanoid = humanoidOf(model)
		if humanoid ~= nil then
			dead = humanoid.Health <= 0
		else
			local health = model:GetAttribute(Names.Attr.VehicleHealth)
			dead = type(health) == "number" and health <= 0
		end
	end
	stats.Hits += 1
	Net.fireClient(Names.Remote.CombatHit, attacker, { Seq = 0, Effective = effective, Killed = dead, Head = false })
end

-- 사격자 외 플레이어 중 사격자 루트에서 Fx.Radius 안에 있는 사람에게 총구 섬광·탄도 선 정보를 보낸다.
local function broadcastFx(shooter: Player, root: BasePart, weaponId: string, origin: Vector3, ends: { Vector3 })
	local fx = Config.Combat.Fx
	local payloadEnds: { Vector3 } = {}
	for index = 1, math.min(#ends, fx.MaxEnds) do
		payloadEnds[index] = ends[index]
	end
	local payload = { Shooter = shooter.UserId, Weapon = weaponId, Origin = origin, Ends = payloadEnds }
	for _, other in Players:GetPlayers() do
		if other ~= shooter then
			local otherRoot = other.Character and other.Character:FindFirstChild(ROOT_PART)
			if otherRoot ~= nil and otherRoot:IsA("BasePart") then
				if ((otherRoot :: BasePart).Position - root.Position).Magnitude <= fx.Radius then
					Net.fireClient(Names.Remote.CombatFx, other, payload)
				end
			end
		end
	end
end

-- Combat.Fire: (slot, direction, clientTime, seq). 한 동기 구간이고 순서가 계약이다(위 머리말, §3.7 1~9).
local function onFire(player: Player, slot: number, direction: Vector3, clientTime: number, seq: number)
	-- 1) 접속 중·record 있음
	if player.Parent ~= Players or records[player] == nil then
		return
	end
	local weaponService = services.WeaponService
	if weaponService == nil then
		return
	end
	local now = serverNow()

	-- 2) 발사 번호 단조(실패해도 이후 거절과 달리 seq 는 소비되지 않는다)
	if not weaponService.noteFireSeq(player, seq) then
		reject(player, REJECT_BAD_SEQ, now)
		return
	end

	-- 3) 생존·진영·스폰 게이트
	local spawnService = services.SpawnService
	local character = player.Character
	local humanoid = humanoidOf(character)
	local root = if character ~= nil then character:FindFirstChild(ROOT_PART) else nil
	if
		factionService.getFaction(player) == nil
		or (spawnService ~= nil and (spawnService.getPhase(player) ~= PHASE_ALIVE or spawnService.isSpawnHeld()))
		or character == nil
		or humanoid == nil
		or humanoid.Health <= 0
		or root == nil
		or not root:IsA("BasePart")
	then
		reject(player, REJECT_NOT_ALIVE, now)
		return
	end
	-- 6a: 차량 좌석에 앉아 있으면 소지품 무기를 쏠 수 없다(차량 무기는 6b 의 별도 경로)
	if (humanoid :: Humanoid).SeatPart ~= nil then
		reject(player, REJECT_SEATED, now)
		return
	end

	-- 4) 시각·방향
	if math.abs(clientTime - now) > Config.Combat.MaxClientTimeSkew then
		reject(player, REJECT_BAD_TIME, now)
		return
	end
	local directionOk, unit = Ballistics.validDirection(toVec(direction), Config.Combat.DirectionLengthTolerance)
	if not directionOk or unit == nil then
		reject(player, REJECT_BAD_DIRECTION, now)
		return
	end

	-- 5) 보유·장착·탄창·재장전·장착 대기·간격(탄 소모 확정)
	local code, shot = weaponService.tryConsumeShot(player, slot, now)
	if code ~= CODE_OK or shot == nil then
		reject(player, code, now)
		return
	end
	stats.Shots += 1

	-- 6) 서버 원점·퍼짐·펠릿 방향(클라이언트 원점은 받지도 쓰지도 않는다)
	local cfg = shot.Cfg
	local rootPart = root :: BasePart
	local eye = eyePosition(character, rootPart)
	local origin =
		muzzleOriginChecked(character, eye, fromVec(Ballistics.muzzleOrigin(toVec(eye), unit, cfg.MuzzleOffset)))
	local velocity = rootPart.AssemblyLinearVelocity
	local speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
	local moving = Ballistics.isMoving(Config.Combat, speed)
	local spread = Ballistics.currentSpread(cfg, shot.Bloom, moving)
	if InfantryRocket.isProjectile(cfg) then
		-- D-398: 투사체 무기(휴대용 로켓 발사기)는 즉시 명중 판정·탄도 선 Fx 가 없다. 퍼짐이 0 이면 난수를 쓰지 않고 조준 방향 그대로 날린다(다른 사람에게는 ProjectileService 가 Projectile.Spawned 를 보낸다).
		local flightDirection = unit
		if spread > 0 then
			flightDirection = Ballistics.sampleCone(unit, spread, rng:NextNumber(), rng:NextNumber())
		end
		launchRocket(player, character, slot, shot, origin, flightDirection, seq, now)
		return
	end
	local pellets = Ballistics.pelletDirections(unit, spread, cfg.Pellets, function(): number
		return rng:NextNumber()
	end)

	-- 7) 펠릿마다 레이캐스트
	local range = Ballistics.effectiveRange(cfg, Config.Combat)
	local tallies: { [any]: HitTally } = {}
	local order: { HitTally } = {}
	local ends: { Vector3 } = {}
	for _, pellet in pellets do
		table.insert(
			ends,
			firePellet(player, character, shot.WeaponId, cfg, origin, fromVec(pellet), range, tallies, order)
		)
	end

	-- 8) 피해자마다 applyDamage 1번, 유효 데미지가 있으면 사격자에게 히트 마커
	for _, tally in order do
		local result = CombatService.applyDamage({
			Attacker = player,
			Victim = tally.Victim,
			Amount = tally.Amount,
			Kind = Names.DamageKind.Bullet,
			HitPos = tally.HitPos,
			Source = shot.WeaponId,
			Headshot = tally.Head,
		})
		if result.Applied and result.Effective > 0 then
			stats.Hits += 1
			Net.fireClient(
				Names.Remote.CombatHit,
				player,
				{ Seq = seq, Effective = result.Effective, Killed = result.Killed, Head = tally.Head }
			)
		end
	end

	-- 9) 사격자 외 주변 플레이어에게 Fx
	broadcastFx(player, rootPart, shot.WeaponId, origin, ends)
end

local function validateFire(slot: any, direction: any, clientTime: any, seq: any): boolean
	return Validate.integer(slot, 1, Config.Combat.MaxSlots)
		and Validate.vector3(direction)
		and Validate.finite(clientTime)
		and Validate.integer(seq, 1)
end

----------------------------------------------------------------------
-- 캐릭터 수명: 체력 설정·기본 회복 제거·Died 감지·회복 상태
----------------------------------------------------------------------

local function onCharacterSpawned(player: Player, character: Model, faction: string)
	if player.Parent ~= Players or typeof(character) ~= "Instance" then
		return
	end
	local record = ensureRecord(player)
	record.Janitor:Cleanup()
	record.Regen = nil

	local humanoid = humanoidOf(character)
	if humanoid == nil then
		return
	end

	-- 기본 자동 회복(Health 스크립트) 방어 제거(D-087): 서버가 직접 만든 캐릭터에는 StarterCharacterScripts 의 빈 Script 가 안 들어갈 수 있다
	local healthScript = character:FindFirstChild("Health")
	if healthScript ~= nil and healthScript:IsA("Script") then
		healthScript:Destroy()
	end

	if Config.Combat.RegenFactions[faction] == true then
		humanoid.MaxHealth = Config.Combat.HumanMaxHealth
		humanoid.Health = Config.Combat.HumanMaxHealth
		record.Regen = { State = DamageRules.newRegenState(humanoid.Health, serverNow()), Humanoid = humanoid }
	end

	-- applyDamage 를 거치지 않은 사망(낙하·환경)도 킬 크레딧 창 안의 가해자에게 귀속한다. defer 로 미뤄 applyDamage 가 먼저 처리하게 한다.
	record.Janitor:Add(humanoid.Died:Connect(function()
		task.defer(function()
			resolveDeath(humanoid, player, nil)
			local current = records[player]
			if current ~= nil and current.Regen ~= nil and current.Regen.Humanoid == humanoid then
				current.Regen = nil
			end
		end)
	end))
end

local function onCharacterDied(player: Player, _character: Model, _faction: string?)
	local record = records[player]
	if record ~= nil then
		record.Regen = nil
	end
end

local function onPlayerAdded(player: Player)
	ensureRecord(player)
end

local function onPlayerRemoving(player: Player)
	local record = records[player]
	if record == nil then
		return
	end
	records[player] = nil
	record.Janitor:Cleanup()
	local humanoid = humanoidOf(player.Character)
	if humanoid ~= nil then
		DamageRules.creditClear(credits, victimKeyOf(humanoid))
	end
end

-- Heartbeat 한 곳(RegenTickInterval): 인간 자동 회복 + 창을 넘긴 킬 크레딧 정리
local function onHeartbeat(deltaTime: number)
	regenElapsed += deltaTime
	if regenElapsed < Config.Combat.RegenTickInterval then
		return
	end
	regenElapsed = 0
	local now = serverNow()
	for _, record in records do
		local regen = record.Regen
		if regen ~= nil then
			local humanoid = regen.Humanoid
			if humanoid.Health <= 0 or humanoid.Parent == nil then
				record.Regen = nil
			else
				local newState, amount =
					DamageRules.regenStep(Config.Combat, regen.State, humanoid.Health, humanoid.MaxHealth, now)
				regen.State = newState
				if amount > 0 then
					humanoid.Health = math.min(humanoid.MaxHealth, humanoid.Health + amount)
				end
			end
		end
	end
	DamageRules.creditPrune(Config.Combat, credits, now)
end

function CombatService.Init(ctx: Context)
	services = ctx.Services
	factionService = services.FactionService
	relationService = services.RelationService
	assert(
		factionService ~= nil and type(factionService.getFaction) == "function",
		"CombatService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	assert(
		relationService ~= nil and type(relationService.canDamage) == "function",
		"CombatService: RelationService 가 필요하다(Priority 25 가 먼저 로드되어야 한다)"
	)

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.CombatFx)
	Net.event(Names.Remote.CombatHit)
	Net.onServerEvent(Names.Remote.CombatFire, onFire, validateFire)

	serviceJanitor:Cleanup()
	for _, record in records do
		record.Janitor:Cleanup()
	end
	local spawnService = services.SpawnService
	if spawnService ~= nil then
		serviceJanitor:Add(spawnService.CharacterSpawned:Connect(onCharacterSpawned))
		serviceJanitor:Add(spawnService.CharacterDied:Connect(onCharacterDied))
	end
	serviceJanitor:Add(Players.PlayerAdded:Connect(onPlayerAdded))
	serviceJanitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	serviceJanitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
	serviceJanitor:Add(CombatService.Damaged:Connect(onRocketDamage)) -- D-398: 로켓 폭발 피해 → 사격자 히트 마커

	for _, player in Players:GetPlayers() do
		ensureRecord(player)
	end
end

return CombatService
