--!strict
-- [순수] 파밍 지점(마을 집) 규칙(10a단계 farm-logic). 계약: docs/stages/stage-10a.md §3.1, 결정 D-247~D-252.
-- 사양: "맵의 집에서 파밍한다 … 파밍 지점은 일정 시간 뒤 다시 채워진다(Config)." 파밍은 민간인만 한다. 서버 권한: 진영·거리·지점 상태·플레이어 쿨다운은 서버가 판정한다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 설정은 cfg = Config.Farm(섹션 전체)를 인자로 받는다. 설정 오류(키 누락·유한한 숫자 아님)는 error, 외부 값은 오류 없이 코드/nil.
--
-- ■ SiteState = { Id: string, Phase: "Ready" | "Empty", RefillAt: number? }  — 서버 메모리 한 지점. Ready = 뒤질 수 있음, Empty = 비어 있음(RefillAt = 서버 시각, 이때 다시 Ready).
-- ■ sitesFromPlan(cfg, buildings) → { Site }: buildings = 맵 계획의 Buildings 표({ Id, Kind, Center = { x, z } } 이상). Kind == cfg.Site.Kind 인 것만, Id 오름차순(사전순), 앞에서 cfg.Site.MaxSites 개까지.
--     Site = { Id: string, x: number, z: number }(Center 를 편 것). Id 가 문자열이 아니거나 Center 가 유한하지 않은 항목은 건너뛴다. 입력 표는 바꾸지 않는다.
-- ■ newState(id) → SiteState: Ready, RefillAt nil.
-- ■ take(cfg, state, now, timeScale) → SiteState: 지점을 비운다 — 새 표 { Id, Phase = "Empty", RefillAt = now + cfg.Refill.Seconds × timeScale }(timeScale = Config.Debug.Farm.RefillTimeScale, 양의 유한수가 아니면 error). 이미 Empty 여도 새 시각으로 덮어쓴다(호출자가 Ready 일 때만 부른다).
-- ■ refill(state) → SiteState: Ready 로 되돌린 새 표(RefillAt nil).
-- ■ dueIds(cfg, states, now, timeScale) → { string }: states = { [Id] = SiteState }. Phase == "Empty" 이고 (RefillAt == nil 이거나 RefillAt <= now(경계 포함) 이거나 RefillAt > now + cfg.Refill.Seconds × timeScale(시계가 뒤로 갔거나 값이 이상함 — 즉시 되살린다)) 인 Id 를 사전순으로.
-- ■ check(cfg, input) → Code: 첫 실패에서 멈춘다. 순서(계약):
--     1) Invalid        input.Site == nil(모르는 지점) 이거나 input.Now 가 유한하지 않다
--     2) WrongFaction   input.Faction ~= "Civilian"(nil 포함)
--     3) NotAlive       input.Alive ~= true
--     4) NotReady       input.Ready ~= true(맵 준비 전·스폰 게이트 닫힘)
--     5) TooFar         input.Distance 가 유한하지 않거나 > cfg.Site.MaxDistance, 또는 input.HeightGap 이 유한하지 않거나 > cfg.Site.MaxHeightGap(둘 다 절댓값 아닌 '비음수 거리' 값을 받는다. 경계 포함 = 통과)
--     6) Cooldown       input.LastFarmAt ~= nil 이고 input.Now - input.LastFarmAt < cfg.Player.Cooldown
--     7) Damaged        input.Intact ~= true(집이 부서지는 중·부서짐 — DestructionService.getSite(id).State ~= "Intact". 복구되면 Intact 로 돌아와 다시 가능)
--     8) Empty          input.Site.Phase ~= "Ready"
--     통과하면 Ok.
-- ■ cooldownLeft(cfg, now, lastFarmAt) → number: 남은 초(0 이상). lastFarmAt 이 nil·비유한이면 0.
-- ■ shouldNotify(cfg, now, lastNoticeAt) → boolean: lastNoticeAt 이 nil 이거나 now - lastNoticeAt >= cfg.Player.NoticeInterval 이면 true(거절 안내 연타 방어).

local FarmSite = {}

export type Phase = "Ready" | "Empty"
export type SiteState = { Id: string, Phase: string, RefillAt: number? }
export type Site = { Id: string, x: number, z: number }

-- 결과 코드. Config.Strings.Farm.Toast.Rejected 가 Ok 를 뺀 전부 + Unknown 을 덮어야 한다(farm_config.spec 이 검사).
FarmSite.Code = {
	Ok = "Ok",
	Invalid = "Invalid",
	WrongFaction = "WrongFaction",
	NotAlive = "NotAlive",
	NotReady = "NotReady",
	TooFar = "TooFar",
	Cooldown = "Cooldown",
	Damaged = "Damaged",
	Empty = "Empty",
	-- 서버 연결부가 쓰는 코드(규칙 check 는 돌려주지 않는다)
	NoLoot = "NoLoot", -- 굴림에서 고를 수 있는 아이템이 하나도 없다(지점은 소모하지 않는다)
	Failed = "Failed", -- 아이템을 실제로 주지 못했다(WeaponService.giveWeapon 실패·장부 상한 등. 지점은 소모하지 않는다)
}

FarmSite.Phase = { Ready = "Ready", Empty = "Empty" }
FarmSite.FACTION = "Civilian" -- Names.Faction.Civilian 과 같은 문자열(farm_config.spec 가 일치를 검사)

export type CheckInput = {
	Site: SiteState?,
	Faction: string?,
	Alive: boolean,
	Ready: boolean,
	Now: number,
	LastFarmAt: number?,
	Distance: number, -- 플레이어 루트와 집 중심의 수평 거리(0 이상)
	HeightGap: number, -- 플레이어 루트와 집 중심의 높이 차 절댓값
	Intact: boolean, -- DestructionService.getSite(id) 가 nil(모름)이거나 State == "Intact"
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function sectionOf(cfg: any, name: string): any
	local section = if type(cfg) == "table" then cfg[name] else nil
	if type(section) ~= "table" then
		error("FarmSite: cfg." .. name .. " 표가 없다", 3)
	end
	return section
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("FarmSite: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function scaleOf(timeScale: any): number
	if not isFinite(timeScale) or timeScale <= 0 then
		error("FarmSite: timeScale 은 양의 유한수여야 한다", 3)
	end
	return timeScale
end

-- 지점을 비운 뒤 다시 채워지기까지의 (배율 적용된) 초
local function refillSeconds(cfg: any, timeScale: number): number
	return numberOf(sectionOf(cfg, "Refill"), "Seconds", "cfg.Refill") * scaleOf(timeScale)
end

function FarmSite.sitesFromPlan(cfg: any, buildings: { any }): { Site }
	local siteCfg = sectionOf(cfg, "Site")
	local kind = siteCfg.Kind
	if type(kind) ~= "string" then
		error("FarmSite: cfg.Site.Kind 는 문자열이어야 한다", 2)
	end
	local maxSites = numberOf(siteCfg, "MaxSites", "cfg.Site")

	local seen: { [string]: boolean } = {}
	local found: { Site } = {}
	for _, building in buildings do
		if type(building) ~= "table" or building.Kind ~= kind then
			continue
		end
		local id = building.Id
		local center = building.Center
		if type(id) ~= "string" or seen[id] or type(center) ~= "table" then
			continue
		end
		if not isFinite(center.x) or not isFinite(center.z) then
			continue
		end
		seen[id] = true
		table.insert(found, { Id = id, x = center.x, z = center.z })
	end
	table.sort(found, function(a, b)
		return a.Id < b.Id
	end)
	local sites: { Site } = {}
	for index = 1, math.min(#found, math.max(0, math.floor(maxSites))) do
		sites[index] = found[index]
	end
	return sites
end

function FarmSite.newState(id: string): SiteState
	return { Id = id, Phase = FarmSite.Phase.Ready, RefillAt = nil }
end

function FarmSite.take(cfg: any, state: SiteState, now: number, timeScale: number): SiteState
	return { Id = state.Id, Phase = FarmSite.Phase.Empty, RefillAt = now + refillSeconds(cfg, timeScale) }
end

function FarmSite.refill(state: SiteState): SiteState
	return { Id = state.Id, Phase = FarmSite.Phase.Ready, RefillAt = nil }
end

function FarmSite.dueIds(cfg: any, states: { [string]: SiteState }, now: number, timeScale: number): { string }
	local window = refillSeconds(cfg, timeScale)
	local due: { string } = {}
	for id, state in states do
		if state.Phase ~= FarmSite.Phase.Empty then
			continue
		end
		local at = state.RefillAt
		-- 시계가 뒤로 갔거나 값이 이상하면(at > now + window, 비유한) 즉시 되살린다
		if at == nil or not isFinite(at) or at <= now or at > now + window then
			table.insert(due, id)
		end
	end
	table.sort(due)
	return due
end

function FarmSite.check(cfg: any, input: CheckInput): string
	local code = FarmSite.Code
	local siteCfg = sectionOf(cfg, "Site")
	local maxDistance = numberOf(siteCfg, "MaxDistance", "cfg.Site")
	local maxHeightGap = numberOf(siteCfg, "MaxHeightGap", "cfg.Site")
	local cooldown = numberOf(sectionOf(cfg, "Player"), "Cooldown", "cfg.Player")

	-- 1) Invalid
	local site = input.Site
	if site == nil or not isFinite(input.Now) then
		return code.Invalid
	end
	-- 2) WrongFaction
	if input.Faction ~= FarmSite.FACTION then
		return code.WrongFaction
	end
	-- 3) NotAlive
	if input.Alive ~= true then
		return code.NotAlive
	end
	-- 4) NotReady
	if input.Ready ~= true then
		return code.NotReady
	end
	-- 5) TooFar(경계 포함 = 통과)
	local distance: any = input.Distance
	local gap: any = input.HeightGap
	if not isFinite(distance) or distance > maxDistance or not isFinite(gap) or gap > maxHeightGap then
		return code.TooFar
	end
	-- 6) Cooldown
	local last = input.LastFarmAt
	if last ~= nil and input.Now - last < cooldown then
		return code.Cooldown
	end
	-- 7) Damaged
	if input.Intact ~= true then
		return code.Damaged
	end
	-- 8) Empty
	if site.Phase ~= FarmSite.Phase.Ready then
		return code.Empty
	end
	return code.Ok
end

function FarmSite.cooldownLeft(cfg: any, now: number, lastFarmAt: number?): number
	local cooldown = numberOf(sectionOf(cfg, "Player"), "Cooldown", "cfg.Player")
	if lastFarmAt == nil or not isFinite(lastFarmAt) or not isFinite(now) then
		return 0
	end
	return math.max(0, cooldown - (now - lastFarmAt))
end

function FarmSite.shouldNotify(cfg: any, now: number, lastNoticeAt: number?): boolean
	local interval = numberOf(sectionOf(cfg, "Player"), "NoticeInterval", "cfg.Player")
	if lastNoticeAt == nil then
		return true
	end
	return now - lastNoticeAt >= interval
end

return FarmSite
