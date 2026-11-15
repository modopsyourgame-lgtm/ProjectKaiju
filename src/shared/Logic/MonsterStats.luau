--!strict
-- [순수] 괴수 능력치 계산(5a단계). 계약: docs/stages/stage-5a.md §3.1, 결정 D-103·D-104·D-108. 수치는 전부 Config.Monster(인자 ctx 로 주입), 최대 레벨은 Config.Shop.Upgrades.
-- 공식: 값 = Family[계열] × Tier[번호] × Habitat[서식지] × 환경 배율(Habitat.environmentMultiplier 결과를 호출자가 넘긴다 — 이 모듈은 환경 판정을 모른다) × 업그레이드 배율.
--   Stat 키: MaxHealth WalkSpeed RegenPerSecond DetectionRange AttackDamage AttackRate AttackRange. AttackCooldown = Family[계열].AttackCooldown ÷ 최종 AttackRate.
--   업그레이드 배율 = 1 + PerLevel × 레벨(ctx.Config.UpgradeEffect[업그레이드ID].Stat 에 곱한다). 레벨은 0 ~ ctx.Upgrades[업그레이드ID].MaxLevel 로 자른다(문자열·NaN·음수 = 0, 소수는 내림).
-- 외부 값(괴수 정의·레벨)이 이상해도 오류를 던지지 않고 (nil, 코드)로 돌려준다. 설정(ctx)이 틀리면 error(빨리 드러낸다). 입력 테이블은 바꾸지 않는다. 결정적(같은 입력 → 같은 출력).
-- 요구: 표에 없는 Stat 키의 배율은 1.0. 결과는 전부 유한한 양수(MaxHealth·WalkSpeed·AttackCooldown·AttackRange·DetectionRange > 0, RegenPerSecond·AttackDamage >= 0).
-- 밸런스 보조(humanDps·timeToKill): 스펙(monsterstats_balance)이 Config.Monster.BalanceTarget 을 검사하는 데 쓴다. 게임 코드는 부르지 않는다.

local MonsterStats = {}

-- 결과 코드(두 번째 반환값). 계약의 코드 집합
MonsterStats.Code = {
	UnknownFamily = "UnknownFamily", -- Family 표에 없음
	UnknownHabitat = "UnknownHabitat", -- Habitat 표에 없음
	UnknownTier = "UnknownTier", -- Tier 표에 없음(정수가 아니거나 행이 없음)
	BadInput = "BadInput", -- 입력이 테이블이 아니거나 문자열 필드가 문자열이 아님
}

export type Levels = { MaxHealth: number?, DetectionRange: number?, Regen: number? } -- 키 = Names.Upgrade 값
export type Context = {
	Config: any, -- Config.Monster 섹션
	Upgrades: any, -- Config.Shop.Upgrades (MaxLevel 만 읽는다)
}
export type Input = {
	Family: string, -- "Bio" | "NonBio"
	Habitat: string, -- "Land" | "Sea" | "Air"
	Tier: number, -- 1~
	Levels: Levels?, -- 업그레이드 레벨. nil = 전부 0
	EnvMultiplier: { [string]: number }?, -- Habitat.environmentMultiplier 결과(Stat 키 → 배율). nil = 전부 1.0
}
export type Stats = {
	MaxHealth: number,
	WalkSpeed: number,
	RegenPerSecond: number,
	DetectionRange: number,
	AttackDamage: number,
	AttackRate: number, -- 최종 공격속도 배율(서식지·환경·Tier 곱)
	AttackCooldown: number, -- 초 = Family 기본 쿨다운 ÷ AttackRate
	AttackRange: number, -- studs = Config.Monster.Melee.Range × 배율
	JumpPower: number, -- Config.Monster.Body.JumpPower
}

-- 몸 측정값(서버가 만든 Model 에서 잰 것). 실제 모델로 교체돼도 같은 계산이 되도록 Assets 명세가 아니라 측정값을 받는다.
export type Measure = {
	ModelHeight: number, -- 몸 전체 높이(studs)
	RootHeight: number, -- HumanoidRootPart 높이
	RootBottomAboveModelBottom: number, -- 루트 아랫면이 몸 아랫면보다 위로 얼마나 올라가 있나(0 이상)
}
export type Geometry = {
	HipHeight: number, -- Humanoid.HipHeight = max(0, RootBottomAboveModelBottom) + Config.Monster.Body.HipClearance
	SpawnLift: number, -- 스폰 때 루트 중심의 지면(수면) 위 높이 = HipHeight + RootHeight / 2 + Body.SpawnClearance
	CameraOffsetY: number, -- Humanoid.CameraOffset.Y = ModelHeight × Camera.OffsetPerBodyHeight
}
export type CameraDistances = { Max: number, Min: number } -- Player.CameraMaxZoomDistance / MinZoomDistance.

-- 계열 기본값 표에서 그대로 읽는 Stat(AttackRate 는 기준 1.0, AttackRange 는 Melee.Range 가 기준값이다)
local FAMILY_STATS = { "MaxHealth", "WalkSpeed", "RegenPerSecond", "DetectionRange", "AttackDamage" }
-- 배율 곱의 시작점(1.0 = 효과 없음). 게임플레이 수치가 아니라 곱셈의 항등원
local UNIT = 1
-- 분 → 초 환산(단위 상수, 게임플레이 수치 아님)
local SECONDS_PER_MINUTE = 60

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isPositive(value: any): boolean
	return isFinite(value) and value > 0
end

-- 설정 표 읽기: 없거나 틀리면 error(설정 오류는 빨리 드러낸다)
local function needTable(parent: any, key: string, path: string): any
	local value = if type(parent) == "table" then parent[key] else nil
	if type(value) ~= "table" then
		error("MonsterStats: " .. path .. "." .. key .. " 는 표여야 한다", 3)
	end
	return value
end

local function needNumber(parent: any, key: string, path: string): number
	local value = if type(parent) == "table" then parent[key] else nil
	if not isFinite(value) then
		error("MonsterStats: " .. path .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

-- 업그레이드 레벨 정규화: 숫자가 아니거나 NaN·음수 = 0, 소수는 내림, maxLevel 로 자른다
local function clampLevel(level: any, maxLevel: number): number
	if type(level) ~= "number" or level ~= level then
		return 0
	end
	return math.max(0, math.min(maxLevel, math.floor(level)))
end

-- 레벨 하나의 효과 배율(업그레이드 ID = Names.Upgrade 값). 모르는 업그레이드는 1.0.
function MonsterStats.upgradeMultiplier(ctx: Context, upgradeId: string, level: any): number
	local effects = needTable(ctx.Config, "UpgradeEffect", "Config.Monster")
	local effect = effects[upgradeId]
	if effect == nil then
		return UNIT
	end
	local perLevel = needNumber(effect, "PerLevel", "Config.Monster.UpgradeEffect." .. upgradeId)
	local upgrade = needTable(ctx.Upgrades, upgradeId, "Config.Shop.Upgrades")
	local maxLevel = needNumber(upgrade, "MaxLevel", "Config.Shop.Upgrades." .. upgradeId)
	return UNIT + perLevel * clampLevel(level, maxLevel)
end

-- 표의 키 목록(이름순 — 결정적 순서)
local function sortedKeys(map: { [any]: any }): { string }
	local keys: { string } = {}
	for key in map do
		table.insert(keys, tostring(key))
	end
	table.sort(keys)
	return keys
end

-- 표에서 Stat 배율을 읽는다(없으면 1.0)
local function factor(row: any, stat: string, path: string): number
	local value = row[stat]
	if value == nil then
		return UNIT
	end
	if not isPositive(value) then
		error("MonsterStats: " .. path .. "." .. stat .. " 는 양의 유한한 숫자여야 한다", 3)
	end
	return value
end

-- 능력치 계산. 실패하면 (nil, MonsterStats.Code 값).
function MonsterStats.compute(ctx: Context, input: Input): (Stats?, string?)
	local config: any = ctx.Config
	local families = needTable(config, "Family", "Config.Monster")
	local tiers = needTable(config, "Tier", "Config.Monster")
	local habitats = needTable(config, "Habitat", "Config.Monster")
	local effects = needTable(config, "UpgradeEffect", "Config.Monster")
	local melee = needTable(config, "Melee", "Config.Monster")
	local body = needTable(config, "Body", "Config.Monster")

	local raw: any = input
	if type(raw) ~= "table" then
		return nil, MonsterStats.Code.BadInput
	end
	local familyId, habitatId, tierId = raw.Family, raw.Habitat, raw.Tier
	if type(familyId) ~= "string" or type(habitatId) ~= "string" then
		return nil, MonsterStats.Code.BadInput
	end
	if raw.Levels ~= nil and type(raw.Levels) ~= "table" then
		return nil, MonsterStats.Code.BadInput
	end
	if raw.EnvMultiplier ~= nil and type(raw.EnvMultiplier) ~= "table" then
		return nil, MonsterStats.Code.BadInput
	end
	local familyRow = families[familyId]
	if type(familyRow) ~= "table" then
		return nil, MonsterStats.Code.UnknownFamily
	end
	local habitatRow = habitats[habitatId]
	if type(habitatRow) ~= "table" then
		return nil, MonsterStats.Code.UnknownHabitat
	end
	local tierRow = nil
	if isFinite(tierId) and tierId == math.floor(tierId) then
		tierRow = tiers[tierId]
	end
	if type(tierRow) ~= "table" then
		return nil, MonsterStats.Code.UnknownTier
	end

	local levels: any = raw.Levels or {}
	local env: any = raw.EnvMultiplier or {}

	-- 업그레이드 배율을 Stat 별로 모은다(업그레이드 ID 이름순 — 결정적)
	local upgradeFactor: { [string]: number } = {}
	for _, upgradeId in sortedKeys(effects) do
		local stat = needTable(effects, upgradeId, "Config.Monster.UpgradeEffect").Stat
		if type(stat) ~= "string" then
			error(
				"MonsterStats: Config.Monster.UpgradeEffect." .. upgradeId .. ".Stat 는 문자열이어야 한다",
				2
			)
		end
		upgradeFactor[stat] = (upgradeFactor[stat] or UNIT)
			* MonsterStats.upgradeMultiplier(ctx, upgradeId, levels[upgradeId])
	end

	local function value(stat: string, base: number): number
		return base
			* factor(tierRow, stat, "Config.Monster.Tier")
			* factor(habitatRow, stat, "Config.Monster.Habitat." .. habitatId)
			* factor(env, stat, "EnvMultiplier")
			* (upgradeFactor[stat] or UNIT)
	end

	local out: { [string]: number } = {}
	for _, stat in FAMILY_STATS do
		out[stat] = value(stat, needNumber(familyRow, stat, "Config.Monster.Family." .. familyId))
	end
	out.AttackRate = value("AttackRate", UNIT)
	out.AttackRange = value("AttackRange", needNumber(melee, "Range", "Config.Monster.Melee"))
	out.AttackCooldown = needNumber(familyRow, "AttackCooldown", "Config.Monster.Family." .. familyId) / out.AttackRate
	out.JumpPower = needNumber(body, "JumpPower", "Config.Monster.Body")

	-- 결과 불변식(설정이 이를 깨면 빨리 드러낸다)
	for _, stat in { "MaxHealth", "WalkSpeed", "DetectionRange", "AttackRate", "AttackCooldown", "AttackRange" } do
		if not isPositive(out[stat]) then
			error(
				"MonsterStats: "
					.. familyId
					.. "/"
					.. habitatId
					.. " 의 "
					.. stat
					.. " 가 양의 유한한 숫자가 아니다",
				2
			)
		end
	end
	for _, stat in { "RegenPerSecond", "AttackDamage" } do
		if not isFinite(out[stat]) or out[stat] < 0 then
			error(
				"MonsterStats: "
					.. familyId
					.. "/"
					.. habitatId
					.. " 의 "
					.. stat
					.. " 가 음수이거나 유한하지 않다",
				2
			)
		end
	end

	local stats: Stats = {
		MaxHealth = out.MaxHealth,
		WalkSpeed = out.WalkSpeed,
		RegenPerSecond = out.RegenPerSecond,
		DetectionRange = out.DetectionRange,
		AttackDamage = out.AttackDamage,
		AttackRate = out.AttackRate,
		AttackCooldown = out.AttackCooldown,
		AttackRange = out.AttackRange,
		JumpPower = out.JumpPower,
	}
	return stats, nil
end

local function needPositiveMeasure(measure: any, key: string): number
	local value = if type(measure) == "table" then measure[key] else nil
	if not isPositive(value) then
		error("MonsterStats.geometry: Measure." .. key .. " 는 양의 유한한 숫자여야 한다", 3)
	end
	return value
end

-- 몸 측정값 → HipHeight·스폰 높이·카메라 오프셋. 측정값이 유한한 양수가 아니면 error(서버 버그).
function MonsterStats.geometry(config: any, measure: Measure): Geometry
	local body = needTable(config, "Body", "Config.Monster")
	local camera = needTable(config, "Camera", "Config.Monster")
	local modelHeight = needPositiveMeasure(measure, "ModelHeight")
	local rootHeight = needPositiveMeasure(measure, "RootHeight")
	local raised = (measure :: any).RootBottomAboveModelBottom
	if not isFinite(raised) then
		error("MonsterStats.geometry: Measure.RootBottomAboveModelBottom 는 유한한 숫자여야 한다", 2)
	end
	local hipHeight = math.max(0, raised) + needNumber(body, "HipClearance", "Config.Monster.Body")
	return {
		HipHeight = hipHeight,
		SpawnLift = hipHeight + rootHeight / 2 + needNumber(body, "SpawnClearance", "Config.Monster.Body"),
		CameraOffsetY = modelHeight * needNumber(camera, "OffsetPerBodyHeight", "Config.Monster.Camera"),
	}
end

-- 몸 높이와 실제 외형 대각선 길이(studs) → 카메라 줌 거리.
function MonsterStats.cameraDistances(config: any, bodyHeight: number, bodyDiagonal: number?): CameraDistances
	if not isPositive(bodyHeight) then
		error("MonsterStats.cameraDistances: 몸 높이는 양의 유한한 숫자여야 한다", 2)
	end
	local camera = needTable(config, "Camera", "Config.Monster")
	local maxZoom = bodyHeight * needNumber(camera, "MaxZoomPerBodyHeight", "Config.Monster.Camera")
	local minZoom = bodyHeight * needNumber(camera, "MinZoomPerBodyHeight", "Config.Monster.Camera")
	if bodyDiagonal and isPositive(bodyDiagonal) then
		local radius = bodyDiagonal / 2
			+ bodyHeight * math.abs(needNumber(camera, "OffsetPerBodyHeight", "Config.Monster.Camera"))
		maxZoom = math.max(maxZoom, radius * needNumber(camera, "RealModelMaxZoomPerRadius", "Config.Monster.Camera"))
		minZoom = math.max(minZoom, radius * needNumber(camera, "RealModelMinZoomPerRadius", "Config.Monster.Camera"))
	end
	maxZoom = math.min(maxZoom, needNumber(camera, "MaxZoomCap", "Config.Monster.Camera"))
	return { Max = maxZoom, Min = math.min(maxZoom, minZoom) }
end

-- 거리 감쇠 비율: FalloffStart 이하 1, FalloffEnd 이상 MinDamageRatio, 사이는 선형(Ballistics 와 같은 공식)
local function falloff(weapon: any, distance: number): number
	local startAt = needNumber(weapon, "FalloffStart", "Weapon")
	local endAt = needNumber(weapon, "FalloffEnd", "Weapon")
	local minRatio = needNumber(weapon, "MinDamageRatio", "Weapon")
	if endAt <= startAt then
		error("MonsterStats.humanDps: FalloffEnd 는 FalloffStart 보다 커야 한다", 3)
	end
	if distance <= startAt then
		return UNIT
	end
	if distance >= endAt then
		return minRatio
	end
	return UNIT + (minRatio - UNIT) * ((distance - startAt) / (endAt - startAt))
end

-- 인간 1명이 지속적으로 주는 DPS(밸런스 목표용). target = Config.Monster.BalanceTarget, weapon = Config.Weapons[target.Weapon], combat = Config.Combat.
-- = Damage × 거리감쇠(FalloffStart~End 선형, MinDamageRatio) × Pellets × 부위배율(PartGroups[target.HitPart] 없으면 DefaultPartGroup)
--   × VersusMultiplier[target.Faction].Monster × HitRatio × (RoundsPerMinute/60) × 사격비율,  사격비율 = 탄창 소진 시간 / (탄창 소진 시간 + ReloadTime), 탄창 소진 시간 = MagazineSize × 60 / RoundsPerMinute.
function MonsterStats.humanDps(weapon: any, combat: any, target: any): number
	local group = combat.PartGroups[target.HitPart] or combat.DefaultPartGroup
	local partMultiplier = needNumber(combat.PartMultiplier, group, "Config.Combat.PartMultiplier")
	local versusRow = needTable(combat.VersusMultiplier, target.Faction, "Config.Combat.VersusMultiplier")
	local versus = needNumber(versusRow, "Monster", "Config.Combat.VersusMultiplier." .. target.Faction)
	local perMinute = needNumber(weapon, "RoundsPerMinute", "Weapon")
	local emptyTime = needNumber(weapon, "MagazineSize", "Weapon") * SECONDS_PER_MINUTE / perMinute
	local fireRatio = emptyTime / (emptyTime + needNumber(weapon, "ReloadTime", "Weapon"))
	return needNumber(weapon, "Damage", "Weapon")
		* falloff(weapon, target.Distance)
		* needNumber(weapon, "Pellets", "Weapon")
		* partMultiplier
		* versus
		* needNumber(target, "HitRatio", "BalanceTarget")
		* (perMinute / SECONDS_PER_MINUTE)
		* fireRatio
end

-- 괴수를 DPS 로 계속 쏠 때 죽기까지 걸리는 시간(초). 순 피해 = dps - regenPerSecond <= 0 이면 math.huge(못 잡는다).
function MonsterStats.timeToKill(maxHealth: number, regenPerSecond: number, dps: number): number
	local net = dps - regenPerSecond
	if not (net > 0) then
		return math.huge
	end
	return maxHealth / net
end

return MonsterStats
