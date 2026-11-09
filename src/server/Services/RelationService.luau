--!strict
-- [서버 서비스] 피아 판정 창구. 계약: docs/stages/stage-1.md §3.8
--
-- 규칙은 Logic/Relation(순수)이 하고 표는 Config.Relation.Matrix 에 있다. 이 파일은 얇은 연결부로
--   1) 플레이어 → 진영 변환(FactionService.getFaction),
--   2) "같은 클랜" 판정 훅(setClanResolver) 호출
-- 만 한다. 데미지 적용·포인트 확정은 이 서비스를 부르는 쪽(4단계 전투 등)이 서버에서 한다.
-- 서비스끼리 require 하지 않는다: FactionService 는 Init 에서 ctx.Services 로 받아 두고 Init 이후에만 호출한다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local FactionRegistry = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local RelationLogic = require(Shared:WaitForChild("Logic"):WaitForChild("Relation"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 두 플레이어가 같은 클랜인가. 2단계(클랜)가 주입한다. 두 사람의 "현재 진영의 클랜"을 비교하면 된다.
-- 데미지 판정 도중에 불리므로 yield(대기)하지 않아야 한다.
type ClanResolver = (a: Player, b: Player) -> boolean

local RelationService = {}
RelationService.Name = "RelationService"
RelationService.Priority = 25

local matrix: RelationLogic.Matrix = Config.Relation.Matrix

local factionService: any = nil -- Init 에서 채운다. 그 전에 판정을 부르면 오류(프로그래밍 실수를 빨리 드러낸다)
local clanResolver: ClanResolver? = nil -- nil = 기본(항상 "같은 클랜 아님"). Init 이 지우지 않는다(2단계가 먼저 등록해도 안전)
local lastReportedProblem: string? = nil -- 같은 문제를 연속해서 계속 찍지 않으려는 기록(타격마다 불려서 로그가 폭주하지 않게)

local function factionOf(player: Player): string?
	assert(factionService ~= nil, "RelationService: Init 이전에 호출됐다")
	return factionService.getFaction(player)
end

-- 클랜 판정 함수의 오류/이상한 결과는 "같은 클랜 아님"으로 처리하고(피해를 막지 않는 쪽, D-017) 경고만 남긴다.
local function reportResolverProblem(message: string)
	if message == lastReportedProblem then
		return
	end
	lastReportedProblem = message
	Log.warn("Relation", "클랜 판정 함수 문제, 같은 클랜 아님으로 처리: %s", message)
end

-- 클랜 판정 함수를 등록한다. 한 번에 하나만 둔다(마지막 등록이 이긴다). nil 이면 기본(항상 false)으로 되돌린다.
function RelationService.setClanResolver(fn: ClanResolver?)
	assert(fn == nil or type(fn) == "function", "RelationService.setClanResolver: 함수 또는 nil 이어야 한다")
	local previous = clanResolver
	if fn == nil then
		if previous ~= nil then
			Log.info("Relation", "클랜 판정 함수를 해제했다(기본: 항상 같은 클랜 아님)")
		end
	elseif previous ~= nil then
		Log.info("Relation", "클랜 판정 함수를 교체했다")
	else
		Log.info("Relation", "클랜 판정 함수를 등록했다")
	end
	clanResolver = fn
	lastReportedProblem = nil
end

-- 같은 플레이어면 true, 아니면 주입된 클랜 판정 함수의 답(함수가 없거나 문제가 있으면 false)
function RelationService.areSameClan(a: Player, b: Player): boolean
	if a == nil or b == nil then
		return false
	end
	if a == b then
		return true
	end
	local resolver = clanResolver
	if resolver == nil then
		return false
	end
	local ok, result = pcall(resolver, a, b)
	if not ok then
		reportResolverProblem("오류 " .. tostring(result))
		return false
	end
	if type(result) ~= "boolean" then
		reportResolverProblem("불리언이 아닌 결과 " .. typeof(result))
		return false
	end
	return result
end

-- a 가 b 에게 데미지를 줄 수 있는가. 자기 자신과 진영 미선택은 항상 false(D-014), 그 외는 표가 결정한다.
-- 같은 클랜이어도 표의 ClanProtected 가 false 인 칸(괴수↔인간)은 데미지가 들어간다.
function RelationService.canDamage(attacker: Player, victim: Player): boolean
	-- 자해(자기 폭발 등)는 이 표의 대상이 아니다. 4단계가 별도 규칙으로 다룬다.
	if attacker == victim then
		return false
	end
	local attackerFaction = factionOf(attacker)
	local victimFaction = factionOf(victim)
	if attackerFaction == nil or victimFaction == nil then
		return false
	end
	return RelationLogic.canDamage(
		matrix,
		attackerFaction,
		victimFaction,
		RelationService.areSameClan(attacker, victim)
	)
end

-- 진영만 알 때의 데미지 판정(UI·미리보기·테스트용). sameClan 은 호출하는 쪽이 이미 알고 있는 값
function RelationService.canDamageFaction(attackerFaction: string?, victimFaction: string?, sameClan: boolean): boolean
	return RelationLogic.canDamage(matrix, attackerFaction, victimFaction, sameClan == true)
end

-- 적 관계인가(포인트·감지·적 표시의 기준). 공격 가능 여부와 별개이며 클랜과 무관하다.
function RelationService.isEnemy(attacker: Player, victim: Player): boolean
	if attacker == victim then
		return false
	end
	return RelationLogic.isEnemy(matrix, factionOf(attacker), factionOf(victim))
end

function RelationService.isEnemyFaction(attackerFaction: string?, victimFaction: string?): boolean
	return RelationLogic.isEnemy(matrix, attackerFaction, victimFaction)
end

function RelationService.Init(ctx: Context)
	local service = ctx.Services.FactionService
	assert(
		service ~= nil and type(service.getFaction) == "function",
		"RelationService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	factionService = service

	-- 표에 빠진 칸이 있으면 조용히 "데미지 없음"이 되어 버리므로 시작할 때 크게 알린다
	local ok, reason = RelationLogic.validate(FactionRegistry, matrix)
	if not ok then
		error("피아 표(Config.Relation.Matrix)가 올바르지 않다: " .. tostring(reason), 0)
	end
end

return RelationService
