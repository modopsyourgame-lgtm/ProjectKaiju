--!strict
-- [순수] 스폰 위치 규칙(3b단계 build-logic). 계약: docs/stages/stage-3b.md §3.3, 결정 D-073.
--
-- 3a SpawnPlan.pick 이 고른 점(x, z, Yaw, Surface)을 "캐릭터 루트의 월드 위치"(Pose)로 바꾼다. 높이는 Surface 로 정한다:
--   Land / Road = plan.GroundY + spawnHeightOffset(= Config.Spawn.SpawnHeightOffset, 이미 5), Sea = plan.WaterY + cfg.SeaHeightOffset(= Config.MapBuild.Spawn.SeaHeightOffset).
-- 안전장치(D-025): 스폰 공급자는 nil 이나 NaN 을 돌려주면 안 된다(그러면 SpawnService 가 옛 임시 패드 좌표로 대체해 캐릭터가 허공에 떨어진다).
--   그래서 pick 은 (1) 요청 진영의 점 → (2) 점이 없거나 값이 유한하지 않으면 다른 진영 점(순서: 요청 진영 → Civilian → Military → Monster, 중복 제외)
--   → (3) 그래도 없으면 fallbackPose(Config.MapBuild.Spawn.FallbackPosition, 높이에 FallbackExtraHeight 가산) 순서로 항상 Pose 를 돌려준다.
--   두 번째 반환값 = 출처 "Plan" | "Alternate" | "Fallback"(MapService 가 Alternate/Fallback 이면 경고 로그).
-- 순수 모듈이라 require 금지: SpawnPlan 모듈과 난수 객체는 인자로 받는다(deps = { SpawnPlan = Logic/SpawnPlan }). 난수 rng 는 Util/Rng 객체(int 메서드).

local SpawnRules = {}

export type Pose = {
	x: number,
	y: number,
	z: number,
	Yaw: number, -- 도, 0 = 북(-Z). CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(Yaw), 0)
	Surface: string, -- "Land" | "Road" | "Sea"
	PointId: string?, -- 계획 점 Id(Fallback 이면 nil)
}

local FULL_TURN = 360 -- Yaw 한 바퀴(도)
local FALLBACK_SURFACE = "Land"
-- 진영 문자열은 Names.Faction 값과 같다. 요청 진영이 실패했을 때의 대체 순서(요청 진영이 맨 앞에 붙는다)
local KNOWN_FACTIONS = { Military = true, Civilian = true, Monster = true }
local ALTERNATE_ORDER = { "Civilian", "Military", "Monster" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function finiteOr(value: any, default: number): number
	if isFinite(value) then
		return value :: number
	end
	return default
end

-- point = SpawnPlan.SpawnPoint 모양 { Id, x, z, Yaw, Surface }. plan = { GroundY, WaterY }. 값이 유한하지 않거나 Surface 를 모르면 nil.
function SpawnRules.poseFor(spawnCfg: any, spawnHeightOffset: number, plan: any, point: any): Pose?
	if type(point) ~= "table" then
		return nil
	end
	local surface = point.Surface
	local y: number
	if surface == "Land" or surface == "Road" then
		y = plan.GroundY + spawnHeightOffset
	elseif surface == "Sea" then
		y = plan.WaterY + spawnCfg.SeaHeightOffset
	else
		return nil
	end
	if not (isFinite(point.x) and isFinite(point.z) and isFinite(point.Yaw) and isFinite(y)) then
		return nil
	end
	return {
		x = point.x,
		y = y,
		z = point.z,
		Yaw = point.Yaw % FULL_TURN,
		Surface = surface,
		PointId = point.Id,
	}
end

-- 마지막 수단(항상 유한한 Pose). Surface = "Land", y = GroundY + spawnHeightOffset + FallbackExtraHeight, x/z = FallbackPosition.
-- 설정·계획 값이 유한하지 않아도(설정 오류) 0 으로 대체해 유한한 값만 돌려준다(공급자가 NaN 을 돌려주면 안 된다).
function SpawnRules.fallbackPose(spawnCfg: any, spawnHeightOffset: number, plan: any): Pose
	local position = spawnCfg.FallbackPosition
	return {
		x = finiteOr(position.X, 0),
		y = finiteOr(plan.GroundY, 0) + finiteOr(spawnHeightOffset, 0) + finiteOr(spawnCfg.FallbackExtraHeight, 0),
		z = finiteOr(position.Z, 0),
		Yaw = 0,
		Surface = FALLBACK_SURFACE,
		PointId = nil,
	}
end

-- faction = Names.Faction 값(모르는 값이면 error). state = SpawnPlan.newState() 결과(Military 라운드로빈 상태).
function SpawnRules.pick(
	deps: any,
	spawnCfg: any,
	spawnHeightOffset: number,
	plan: any,
	faction: string,
	state: any,
	rng: any
): (Pose, string)
	if not KNOWN_FACTIONS[faction] then
		error("SpawnRules.pick: 알 수 없는 진영: " .. tostring(faction), 2)
	end
	-- 계획에 Spawn 이 없거나 진영 목록이 빠져 있어도 "후보 없음"으로 보고 폴백까지 간다
	local planSpawn = plan.Spawn or {}
	local spawn = {
		Military = planSpawn.Military or {},
		Civilian = planSpawn.Civilian or {},
		Monster = planSpawn.Monster or {},
		Vehicles = planSpawn.Vehicles or {},
	}

	local tried: { [string]: boolean } = {}
	local function attempt(candidate: string): Pose?
		if tried[candidate] then
			return nil
		end
		tried[candidate] = true
		local point = deps.SpawnPlan.pick(spawn, candidate, state, rng)
		if point == nil then
			return nil
		end
		return SpawnRules.poseFor(spawnCfg, spawnHeightOffset, plan, point)
	end

	local pose = attempt(faction)
	if pose ~= nil then
		return pose, "Plan"
	end
	for _, candidate in ALTERNATE_ORDER do
		pose = attempt(candidate)
		if pose ~= nil then
			return pose, "Alternate"
		end
	end
	return SpawnRules.fallbackPose(spawnCfg, spawnHeightOffset, plan), "Fallback"
end

return SpawnRules
