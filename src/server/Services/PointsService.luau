--!strict
-- [서버 서비스] PointsService: 포인트 지급 창구. 계약: docs/stages/stage-2a.md §3.6, §7 (D-008, D-027, D-028, D-037)
--
-- 이 파일은 얇은 연결부다. 적립 규칙(배율·보상·소수 누적)은 Logic/Points 가, 잔액을 바꾸는 일은 ProfileSchema.creditPoints 가 하고,
-- 여기서는 "누가 누구에게 무엇을 했나"를 규칙의 입력(진영·적 판정)으로 번역해서 DataService.mutate 안에서 결과를 적용할 뿐이다.
--   - 지급 창구는 서버 전용이다. 호출하는 쪽(4·5단계 전투)이 데미지·처치를 서버에서 확정한 뒤 부른다. 클라이언트가 부르는 길은 없다.
--   - 프로필이 아직 없으면(로드 전·실패·해제 후) 지급을 무시하고 로그만 남긴다(D-037). 소수 잔여분(carry)도 쌓지 않는다.
--   - 소수 잔여분은 세션 메모리에만 둔다(D-027). 프로필 해제(ProfileReleasing)·이탈(PlayerRemoving) 때 지우고 저장하지 않는다.
--   - 잔액 변경은 DataService.mutate 하나로만 한다. 전투 중에는 지급이 잦아서 우선 저장을 요청하지 않고 주기 저장에 맡긴다
--     (저장소 요청 큐를 채우지 않으려는 것이다. 구매·업그레이드는 반대로 우선 저장한다: ShopService).
--   - 다른 서비스는 ctx.Services 로 받는다(서비스끼리 require 하지 않는다). Init 이후에만 호출한다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local FactionRegistry = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local Points = require(Shared:WaitForChild("Logic"):WaitForChild("Points"))
local ProfileSchema = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

local PointsService = {}
PointsService.Name = "PointsService"
PointsService.Priority = 40

-- DataService.mutate 에 넘기는 이유 문자열(ProfileChanged 시그널·로그에 나온다)
local REASON_POINTS = "Points"
local REASON_STUDIO_START = "StudioStartPoints"

local registry: Points.Registry = FactionRegistry :: any

-- Init 에서 채운다. 그 전에 지급 창구를 부르면 오류(프로그래밍 실수를 빨리 드러낸다)
local dataService: any = nil
local factionService: any = nil
local relationService: any = nil
local radarService: any = nil

-- 플레이어별 소수 잔여분(0 이상 1 미만). 세션 메모리에만 둔다. 약한 키라서 해제 경로를 놓쳐도 새지 않는다.
local carries: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)

local function assertReady()
	assert(dataService ~= nil, "PointsService: Init 이전에 호출됐다")
end

-- 값이 접속 중인 Player 인가. Roblox 의 Instance 는 Parent 와 IsA 를 가지고, 그 밖의 값(nil·숫자·문자열·테이블)은 pcall 이 거른다.
-- (typeof 로 가르지 않는 것은 시험용 가짜 Player 도 같은 방식으로 판별하려는 것이다.)
local function readsAsConnectedPlayer(value: any): boolean
	return value.Parent == Players and value:IsA("Player")
end

local function isConnectedPlayer(value: any): boolean
	local ok, result = pcall(readsAsConnectedPlayer, value)
	return ok and result == true
end

-- 지급 대상 쌍이 올바른가: 서로 다른 두 접속 중인 Player. 아니면 지급하지 않는다(오류도 아니다).
local function isValidPair(attacker: any, victim: any): boolean
	return attacker ~= victim and isConnectedPlayer(attacker) and isConnectedPlayer(victim)
end

-- 보상을 소수 누적을 거쳐 정수로 지급한다. 반환: 실제로 더해진 정수 포인트(잔액 상한에 잘리면 요청보다 작을 수 있다).
-- reward 는 소수일 수 있는 0 이상의 값(Logic/Points 가 계산). 프로필이 없으면 carry 도 쌓지 않고 로그만 남긴다(D-037).
local function payOut(player: Player, reward: number, label: string): number
	if not (reward > 0) then
		return 0 -- 적이 아닌 쌍·보상이 없는 진영·비정상 값(NaN 포함)
	end
	if not dataService.isLoaded(player) then
		Log.debug("Points", "%s: 프로필이 아직 없어서 %s 포인트 지급을 무시한다", player.Name, label)
		return 0
	end

	local whole, remainder = Points.accumulate(carries[player] or 0, reward)
	if whole <= 0 then
		carries[player] = remainder -- 아직 정수 한 칸이 안 됐다. 잔여분만 쌓는다
		return 0
	end

	local ok, changedOrCode, credited = dataService.mutate(player, function(profile: any): (boolean, number)
		local added = ProfileSchema.creditPoints(profile, whole, Config.Points.MaxBalance)
		return added > 0, added
	end, { Reason = REASON_POINTS, Priority = false, Transactional = false })
	if not ok then
		-- 그 사이 프로필을 쓸 수 없게 됐다(해제 중 등). 이 지급은 버리고 carry 도 건드리지 않는다.
		Log.warn(
			"Points",
			"%s: %s 포인트를 반영하지 못했다(%s)",
			player.Name,
			label,
			tostring(changedOrCode)
		)
		return 0
	end
	carries[player] = remainder
	if type(credited) ~= "number" then
		return 0
	end
	if credited > 0 then
		Log.debug("Points", "%s +%d P (%s)", player.Name, credited, label)
	end
	return credited
end

-- 공격자·피해자의 진영과 "적" 판정. 진영은 FactionService, 적 판정은 RelationService 가 한다(표는 Config.Relation).
local function describePair(attacker: Player, victim: Player): (string?, string?, boolean)
	local attackerFaction: string? = factionService.getFaction(attacker)
	local victimFaction: string? = factionService.getFaction(victim)
	local enemy: boolean = relationService.isEnemy(attacker, victim)
	return attackerFaction, victimFaction, enemy
end

-- 괴수가 인간을 처치했을 때 호출한다(4·5단계). 지급한 정수 포인트(0 이상)를 돌려준다.
-- 적이 아닌 쌍이거나 처치 보상이 없는 진영이면 0. 인자가 이상하면(Player 아님·같은 사람·접속 중 아님) 오류 없이 0.
function PointsService.awardKill(killer: Player, victim: Player): number
	assertReady()
	if not isValidPair(killer, victim) then
		return 0
	end
	local killerFaction, victimFaction, enemy = describePair(killer, victim)
	local reward = Points.killReward(Config.Points, registry, killerFaction, victimFaction, enemy)
	return payOut(killer, reward, "처치")
end

-- 군대·민간인이 적에게 준 "유효 데미지"(남은 체력을 넘는 과잉분 제외 — 호출하는 쪽이 계산해서 넘긴다)만큼 지급한다.
-- 한 번의 호출에 반영하는 양은 Config.Points.MaxDamagePerAward 로 제한된다. 비정상 값(NaN·음수·무한대·숫자 아님)은 0.
function PointsService.awardDamage(attacker: Player, victim: Player, effectiveDamage: number): number
	assertReady()
	local amount = Points.sanitizeAmount(effectiveDamage, Config.Points.MaxDamagePerAward)
	if amount <= 0 or not isValidPair(attacker, victim) then
		return 0
	end
	local attackerFaction, victimFaction, enemy = describePair(attacker, victim)
	local reward = Points.damageReward(Config.Points, registry, attackerFaction, victimFaction, enemy, amount)
	local paid = payOut(attacker, reward, "데미지")
	if radarService ~= nil and paid > 0 then
		radarService.onDamageAward(attacker, victim, paid)
	end
	return paid
end

function PointsService.awardRadar(player: Player, reward: number): number
	if not isConnectedPlayer(player) or factionService.getFaction(player) ~= Names.Faction.Military then
		return 0
	end
	return payOut(player, reward, "레이더")
end

-- 현재 포인트 잔액. 프로필이 아직 없으면(로드 전·실패·해제 후) nil
function PointsService.getPoints(player: Player): number?
	assertReady()
	local ok, points = dataService.query(player, function(profile: any): number
		return profile.Points
	end)
	if ok and type(points) == "number" then
		return points
	end
	return nil
end

-- 아직 정수 한 칸이 안 된 소수 잔여분(0 이상 1 미만). 시험·진단용: 해제·이탈 때 지워지는지 본다.
function PointsService.getCarry(player: Player): number
	return carries[player] or 0
end

-- 프로필을 불러온 직후: Studio 에서만 시작 포인트를 채운다(상점 시험용). 라이브 서버에서는 절대 지급하지 않는다.
-- 이미 그만큼 있으면 아무것도 하지 않는다(ensureMinPoints 는 모자란 만큼만 채우고 평생 적립 통계는 올리지 않는다).
local function onProfileLoaded(player: Player, _info: any)
	local startPoints: any = Config.Debug.StudioStartPoints
	if not RunService:IsStudio() or type(startPoints) ~= "number" or startPoints <= 0 then
		return
	end
	local ok, changed, granted = dataService.mutate(player, function(profile: any): (boolean, number)
		local added = ProfileSchema.ensureMinPoints(profile, startPoints, Config.Points.MaxBalance)
		return added > 0, added
	end, { Reason = REASON_STUDIO_START, Priority = false, Transactional = false })
	if ok and changed == true then
		Log.info(
			"Points",
			"%s: Studio 시작 포인트 +%d P (시험용, 라이브 서버에서는 지급하지 않는다)",
			player.Name,
			granted
		)
	end
end

-- 해제 저장 직전·이탈: 소수 잔여분은 저장하지 않으므로 여기서 사라진다(D-027)
local function onProfileReleasing(player: Player)
	carries[player] = nil
end

local function onPlayerRemoving(player: Player)
	carries[player] = nil
end

function PointsService.Init(ctx: Context)
	local data = ctx.Services.DataService
	local factions = ctx.Services.FactionService
	local relations = ctx.Services.RelationService
	assert(
		data ~= nil
			and data.ProfileLoaded ~= nil
			and data.ProfileReleasing ~= nil
			and type(data.mutate) == "function"
			and type(data.isLoaded) == "function"
			and type(data.query) == "function",
		"PointsService: DataService 가 필요하다(Priority 10 이 먼저 로드되어야 한다)"
	)
	assert(
		factions ~= nil and type(factions.getFaction) == "function",
		"PointsService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	assert(
		relations ~= nil and type(relations.isEnemy) == "function",
		"PointsService: RelationService 가 필요하다(Priority 25 가 먼저 로드되어야 한다)"
	)
	dataService = data
	factionService = factions
	relationService = relations
	radarService = ctx.Services.RadarService

	janitor:Cleanup()
	janitor:Add(data.ProfileLoaded:Connect(onProfileLoaded))
	janitor:Add(data.ProfileReleasing:Connect(onProfileReleasing))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
end

return PointsService
