--!strict
-- [순수] 서식지·환경 규칙(5a단계). 계약: docs/stages/stage-5a.md §3.2, 결정 D-105·D-106·D-110. 설정은 Config.Monster(Habitat·Environment·Regen), 레지스트리는 Data/Habitats(인자로 주입).
-- 여기 있는 것: (1) 환경 상태 판정(물/육지/중립) (2) 환경 배율 (3) 육지 체력 감소(드레인) 틱 (4) 재생 틱 (5) 체력 비율 유지 (6) 스폰 점 선택.
-- 물 판정의 입력(MapService.isNavigable 결과)은 호출자가 넘긴다. 이 모듈은 Roblox 도 맵도 모른다. 시간은 now(서버 시각) 인자, 난수는 rand(n) 인자(1~n 정수를 돌려주는 함수).
-- 상태 테이블은 호출자가 소유하고 이 모듈은 새 테이블을 돌려준다(입력 변경 없음).

local Habitat = {}

Habitat.Env = {
	Water = "Water", -- 물(바다 + 항행 기준 폭 이상의 강): 우월 배율
	Land = "Land", -- 육지·항행 불가 강: 불이익 배율 + 드레인
	Neutral = "Neutral", -- 물에 의존하지 않는 서식지, 또는 맵 정보를 모를 때: 배율 1.0, 드레인 없음
}

-- 스폰 점 출처(pickSpawnPoint 의 두 번째 반환값)
Habitat.Source = { Plan = "Plan", Alternate = "Alternate", None = "None" }

export type Registry = {
	Info: { [string]: { SpawnSurface: string, SpawnRegions: { string }?, WaterDependent: boolean, CanFly: boolean } },
} -- Data/Habitats

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 레지스트리에서 서식지 정보를 읽는다. 모르는 서식지는 설정 오류.
local function infoOf(
	registry: Registry,
	habitat: string
): { SpawnSurface: string, SpawnRegions: { string }?, WaterDependent: boolean, CanFly: boolean }
	local info = registry.Info[habitat]
	if info == nil then
		error("Habitat: 모르는 서식지: " .. tostring(habitat), 3)
	end
	return info
end

-- 환경 상태. 서식지가 물 의존이 아니거나 mapKnown == false 면 Neutral(맵이 없거나 실패했을 때 바다형이 영구 드레인되지 않게).
-- 물 의존이고 mapKnown 이면 navigable 이 true 일 때 Water, 아니면 Land. 모르는 서식지는 error(설정 오류).
function Habitat.environment(registry: Registry, habitat: string, mapKnown: boolean, navigable: boolean): string
	local info = infoOf(registry, habitat)
	if not info.WaterDependent or not mapKnown then
		return Habitat.Env.Neutral
	end
	if navigable then
		return Habitat.Env.Water
	end
	return Habitat.Env.Land
end

-- 서식지·환경의 Stat 배율 표(Stat 키 → 배율). config.Environment[서식지][환경] 이 있으면 그 표(숫자 값만)를 복사하고, 없으면 빈 표. 호출자는 없는 키를 1.0 으로 본다(MonsterStats.compute 가 그렇게 한다).
function Habitat.environmentMultiplier(config: any, habitat: string, env: string): { [string]: number }
	local result: { [string]: number } = {}
	local byHabitat = config.Environment[habitat]
	local row = if type(byHabitat) == "table" then byHabitat[env] else nil
	if type(row) == "table" then
		for stat, value in row do
			if type(value) == "number" then
				result[stat] = value
			end
		end
	end
	return result
end

-- 드레인 상태: { Since: 육지 상태가 시작된 시각(육지가 아니면 nil), Next: 다음 드레인 시각(육지가 아니면 nil) }
export type DrainState = { Since: number?, Next: number? }
function Habitat.newDrainState(): DrainState
	return {}
end

-- 드레인 틱. env 가 Land 이고 config.Environment[서식지].DrainInterval/DrainFraction 이 있을 때만 동작한다.
-- Land 가 처음 보이면 Since = now, Next = now + DrainInterval(바로 깎지 않는다). now >= Next 이면 amount = maxHealth × DrainFraction 를 돌려주고
-- Next = now + DrainInterval 로 민다(now 가 여러 간격만큼 지났어도 한 번에 한 번만 깎는다 — 서버가 멈췄다 돌아와도 폭주하지 않는다). Water·Neutral 이면 상태를 비우고 amount 0.
function Habitat.drainStep(
	config: any,
	state: DrainState,
	habitat: string,
	env: string,
	maxHealth: number,
	now: number
): (DrainState, number)
	local rules = config.Environment[habitat]
	local interval = if type(rules) == "table" then rules.DrainInterval else nil
	local fraction = if type(rules) == "table" then rules.DrainFraction else nil
	if env ~= Habitat.Env.Land or interval == nil or fraction == nil then
		return {}, 0
	end
	if not isFinite(interval) or interval <= 0 or not isFinite(fraction) or fraction < 0 then
		error("Habitat.drainStep: DrainInterval 은 양수, DrainFraction 은 0 이상이어야 한다", 2)
	end
	local since, nextAt = state.Since, state.Next
	if since == nil or nextAt == nil then
		return { Since = now, Next = now + interval }, 0
	end
	if now >= nextAt then
		return { Since = since, Next = now + interval }, maxHealth * fraction
	end
	return { Since = since, Next = nextAt }, 0
end

-- 재생 상태: { LastHealth, LastHitAt, LastTickAt }
export type RegenState = { LastHealth: number, LastHitAt: number, LastTickAt: number }
function Habitat.newRegenState(health: number, now: number): RegenState
	return { LastHealth = health, LastHitAt = now, LastTickAt = now }
end

-- 재생 틱. 체력이 직전 틱의 LastHealth 보다 줄었으면 피격으로 보고(applyDamage 가 아닌 경로도) LastHitAt = now.
-- now - LastHitAt >= config.Regen.Delay 이면 amount = regenPerSecond × min(now - LastTickAt, config.Regen.MaxStep), 아니면 0. 체력이 0 이하(죽음)이거나 maxHealth 이상이면 0.
-- 상태의 LastHealth 는 이번 틱에 본 체력, LastTickAt = now. 호출자가 amount 를 더해 체력을 올린 뒤 noteHealth 로 LastHealth 를 갱신한다.
function Habitat.regenStep(
	config: any,
	state: RegenState,
	health: number,
	maxHealth: number,
	regenPerSecond: number,
	now: number
): (RegenState, number)
	local regen = config.Regen
	local lastHitAt = state.LastHitAt
	if health < state.LastHealth then
		lastHitAt = now
	end
	local updated: RegenState = { LastHealth = health, LastHitAt = lastHitAt, LastTickAt = now }
	if not (health > 0) or health >= maxHealth or not (regenPerSecond > 0) then
		return updated, 0
	end
	if now - lastHitAt < regen.Delay then
		return updated, 0
	end
	local elapsed = math.max(0, now - state.LastTickAt)
	return updated, regenPerSecond * math.min(elapsed, regen.MaxStep)
end

-- 서버가 직접 체력을 바꾼 뒤(회복·MaxHealth 재조정) 피격으로 오인하지 않게 LastHealth 를 맞춘다.
function Habitat.noteHealth(state: RegenState, health: number): RegenState
	return { LastHealth = health, LastHitAt = state.LastHitAt, LastTickAt = state.LastTickAt }
end

-- 최대 체력이 바뀔 때 체력 비율을 유지한 새 체력. health <= 0 이면 0, 그 밖에는 (0, newMax] — 비율이 0 보다 크면 최소 1(또는 newMax 가 1 보다 작으면 newMax)로 올려 바뀌다가 죽지 않게 한다.
-- oldMax/newMax 가 유한한 양수가 아니면 error.
function Habitat.rescaleHealth(oldMax: number, newMax: number, health: number): number
	if not isFinite(oldMax) or oldMax <= 0 or not isFinite(newMax) or newMax <= 0 then
		error("Habitat.rescaleHealth: oldMax·newMax 는 양의 유한한 숫자여야 한다", 2)
	end
	if not (health > 0) then
		return 0
	end
	local scaled = health / oldMax * newMax
	-- 살아 있으면 최소 1(최대 체력이 1 보다 작으면 최대 체력)
	local floorValue = math.min(1, newMax)
	return math.min(newMax, math.max(floorValue, scaled))
end

-- 서식지 → 스폰 점 표면("Land" | "Sea"). 모르는 서식지는 error.
function Habitat.spawnSurface(registry: Registry, habitat: string): string
	return infoOf(registry, habitat).SpawnSurface
end

-- 서식지 → 선호하는 스폰 지역 이름 목록(plan.Spawn.Monster 점의 Region, D-377). 없으면 nil(표면만 본다).
function Habitat.spawnRegions(registry: Registry, habitat: string): { string }?
	return infoOf(registry, habitat).SpawnRegions
end

export type SpawnPoint = { x: number, z: number, Yaw: number, Surface: string, Id: string?, Region: string? }

local function usablePoint(point: any): boolean
	return type(point) == "table" and isFinite(point.x) and isFinite(point.z) and isFinite(point.Yaw)
end

-- 3a 계획의 괴수 점 목록(plan.Spawn.Monster)에서 surface 와 같은 점을 균등 선택(rand(n) → 1..n). 결과 (점, 출처):
--   "Plan" = 같은 표면 점에서 선택, "Alternate" = 같은 표면 점이 없어 다른 표면 점에서 선택, "None" = 점이 하나도 없다(점 = nil).
-- 값이 유한하지 않은 점(x·z·Yaw)은 후보에서 뺀다. 후보 순서는 입력 순서(결정적).
-- regions(선택, D-377): 있으면 같은 표면 점 중 Region 이 이 목록에 드는 점을 먼저 쓴다(육지형 = 서쪽 산지·북쪽 구릉, 항공형 = 맵 가장자리,
--   바다형 = 바깥 바다). 그런 점이 하나도 없으면 같은 표면의 다른 점으로 물러난다("Plan" 으로 센다).
function Habitat.pickSpawnPoint(
	points: { SpawnPoint },
	surface: string,
	rand: (number) -> number,
	regions: { string }?
): (SpawnPoint?, string)
	local preferred: { SpawnPoint } = {}
	local same: { SpawnPoint } = {}
	local other: { SpawnPoint } = {}
	local wanted: { [string]: boolean } = {}
	for _, name in regions or {} do
		wanted[name] = true
	end
	if type(points) == "table" then
		for _, point in points do
			if usablePoint(point) then
				if point.Surface ~= surface then
					table.insert(other, point)
				elseif point.Region ~= nil and wanted[point.Region] then
					table.insert(preferred, point)
					table.insert(same, point)
				else
					table.insert(same, point)
				end
			end
		end
	end
	local pool, source = if #preferred > 0 then preferred else same, Habitat.Source.Plan
	if #pool == 0 then
		pool, source = other, Habitat.Source.Alternate
	end
	if #pool == 0 then
		return nil, Habitat.Source.None
	end
	-- rand 가 범위를 벗어나거나 정수가 아니어도 안전하게 1..n 으로 맞춘다
	local index = rand(#pool)
	if not isFinite(index) then
		index = 1
	end
	return pool[math.clamp(math.floor(index), 1, #pool)], source
end

return Habitat
