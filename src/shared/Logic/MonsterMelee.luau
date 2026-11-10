--!strict
-- [순수] 괴수 근접 공격 규칙(5a단계). 계약: docs/stages/stage-5a.md §3.3, 결정 D-112·D-113. 수치는 Config.Monster.Melee(인자 melee 로 주입).
-- 여기 있는 것: (1) 조준 방향 검증·수평 투영 (2) 부채꼴 대상 선택(결정적 순서, CleaveCap) (3) 공격 쿨다운 상태기계 (4) 공간 질의 반경.
-- 좌표는 {x, y, z} 순수 테이블(Roblox Vector3 아님). 후보 목록은 서버가 workspace 공간 질의 결과에서 만들어 넘긴다(이 모듈은 Roblox 를 모른다).
-- 입력 테이블은 바꾸지 않는다. 외부 값(리모트 방향)이 이상하면 nil/코드로 돌려준다(오류 없음). 설정 오류만 error.

local MonsterMelee = {}

MonsterMelee.Code = {
	Ok = "Ok",
	TooSoon = "TooSoon", -- 쿨다운이 아직 지남 아님
	BadDirection = "BadDirection", -- 방향이 유한하지 않거나 길이가 1 ± 허용 오차 밖
}

export type Vec3 = { x: number, y: number, z: number }
export type Candidate = {
	Id: string, -- 대상 식별(서버가 Model 의 안정된 키를 만든다. 정렬 동률의 두 번째 기준)
	Position: Vec3, -- 대상 루트(HumanoidRootPart) 위치
	Radius: number?, -- 대상 몸 반경. nil = melee.TargetRadius
}
export type Melee = {
	Range: number, -- (참고) 실제 사거리는 selectTargets 의 range 인자(= Config.Monster.Melee.Range × AttackRange 배율)
	AngleDegrees: number,
	CleaveCap: number,
	VerticalReach: number,
	TargetRadius: number,
	CooldownTolerance: number,
	DirectionLengthTolerance: number,
	MinHorizontal: number,
}

-- 부동소수 비교 여유(기하·시각 경계가 계산 오차 때문에 한 끗 차이로 뒤집히지 않게 하는 수치 안정용 상수, 게임플레이 수치 아님)
local EPSILON = 1e-9

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isVec3(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

-- 리모트로 받은 방향 검증. x/y/z 가 유한하고 길이가 1 ± tolerance 안이면 길이 1 로 정규화한 새 벡터, 아니면 nil.
function MonsterMelee.normalizeDirection(direction: Vec3, tolerance: number): Vec3?
	if not isVec3(direction) then
		return nil
	end
	local allowed = tolerance
	if not isFinite(allowed) or allowed < 0 then
		allowed = 0
	end
	local length = math.sqrt(direction.x * direction.x + direction.y * direction.y + direction.z * direction.z)
	if not (length > 0) or math.abs(length - 1) > allowed + EPSILON then
		return nil
	end
	return { x = direction.x / length, y = direction.y / length, z = direction.z / length }
end

-- 벡터를 수평(XZ)으로 투영해 단위화. 수평 성분 길이가 minHorizontal 보다 작거나 0 이면 nil.
local function project(vector: any, minHorizontal: number): Vec3?
	if not isVec3(vector) then
		return nil
	end
	local length = math.sqrt(vector.x * vector.x + vector.z * vector.z)
	if not (length > 0) or length < minHorizontal then
		return nil
	end
	return { x = vector.x / length, y = 0, z = vector.z / length }
end

-- 조준 방향(단위벡터)을 수평(XZ)으로 투영해 단위화. 수평 성분 길이가 minHorizontal 보다 작으면(거의 수직) fallback(캐릭터가 바라보는 방향, 단위 아님 가능)을 같은 방식으로 투영해 쓴다.
-- 둘 다 쓸 수 없으면 nil. 결과 y = 0.
function MonsterMelee.horizontalDirection(direction: Vec3, fallback: Vec3?, minHorizontal: number): Vec3?
	local floorValue = if isFinite(minHorizontal) and minHorizontal > 0 then minHorizontal else 0
	return project(direction, floorValue) or project(fallback, floorValue)
end

-- 공간 질의 반경(구) = sqrt((range + melee.TargetRadius)^2 + melee.VerticalReach^2). 후보를 한 번에 넉넉히 모으는 데 쓴다(실제 판정은 selectTargets).
function MonsterMelee.queryRadius(melee: Melee, range: number): number
	local reach = range + melee.TargetRadius
	return math.sqrt(reach * reach + melee.VerticalReach * melee.VerticalReach)
end

-- 부채꼴 안의 대상. direction 은 수평 단위벡터(horizontalDirection 결과). 후보가 들어가려면 전부 만족:
--   수평 거리 d = hypot(dx, dz) <= range + (후보 Radius 또는 melee.TargetRadius)
--   |dy| <= melee.VerticalReach
--   수평 각도: d <= 후보 반경이면(겹침) 통과, 아니면 각도(direction 과 (dx, dz) 사이) <= AngleDegrees / 2
-- 결과는 수평 거리 오름차순(같으면 Id 사전순), 최대 melee.CleaveCap 개. 입력 순서와 무관하게 결정적. 후보의 좌표가 유한하지 않으면 건너뛴다.
-- (방향이 0 벡터이거나 range 가 유한한 값이 아니면 판정할 수 없어 빈 목록.)
function MonsterMelee.selectTargets(
	melee: Melee,
	range: number,
	origin: Vec3,
	direction: Vec3,
	candidates: { Candidate }
): { Candidate }
	local result: { Candidate } = {}
	local dirLength = if isVec3(direction) then math.sqrt(direction.x * direction.x + direction.z * direction.z) else 0
	if not isFinite(range) or not isVec3(origin) or not (dirLength > 0) then
		return result
	end
	local dirX, dirZ = direction.x / dirLength, direction.z / dirLength
	local halfAngle = melee.AngleDegrees / 2

	local entries: { { Candidate: Candidate, Distance: number } } = {}
	for _, candidate in candidates do
		local position = candidate.Position
		if isVec3(position) then
			local radius = candidate.Radius
			if not isFinite(radius) or (radius :: number) < 0 then
				radius = melee.TargetRadius
			end
			local dx, dy, dz = position.x - origin.x, position.y - origin.y, position.z - origin.z
			local distance = math.sqrt(dx * dx + dz * dz)
			local inside = distance <= range + (radius :: number) and math.abs(dy) <= melee.VerticalReach
			if inside and distance > (radius :: number) then
				-- 겹치지 않았으면 부채꼴 각도 안이어야 한다
				local cosine = math.clamp((dx * dirX + dz * dirZ) / distance, -1, 1)
				inside = math.deg(math.acos(cosine)) <= halfAngle + EPSILON
			end
			if inside then
				table.insert(entries, { Candidate = candidate, Distance = distance })
			end
		end
	end
	table.sort(entries, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return a.Candidate.Id < b.Candidate.Id
	end)
	for index = 1, math.min(#entries, math.max(0, math.floor(melee.CleaveCap))) do
		table.insert(result, entries[index].Candidate)
	end
	return result
end

-- 공격 간격 = 기본 쿨다운 ÷ 공격속도 배율(MonsterStats 가 AttackCooldown 으로 이미 계산해 주므로 서버는 보통 그 값을 쓴다). rate <= 0 이면 error.
function MonsterMelee.cooldown(baseCooldown: number, attackRate: number): number
	if not isFinite(attackRate) or attackRate <= 0 then
		error("MonsterMelee.cooldown: attackRate 는 양의 유한한 숫자여야 한다", 2)
	end
	return baseCooldown / attackRate
end

-- 공격 쿨다운 상태: { LastAttackAt: number? } (nil = 아직 공격한 적 없음)
export type CooldownState = { LastAttackAt: number? }
function MonsterMelee.newState(): CooldownState
	return {}
end

-- 공격 가능 판정. 마지막 공격이 없으면 Ok. now - LastAttackAt >= cooldown × (1 - tolerance) 이면 Ok 이고 LastAttackAt = now 인 새 상태, 아니면 (TooSoon, 같은 상태).
-- tolerance 는 0~1 로 자른다. cooldown 이 유한한 양수가 아니면 error.
function MonsterMelee.tryAttack(
	state: CooldownState,
	now: number,
	cooldown: number,
	tolerance: number
): (string, CooldownState)
	if not isFinite(cooldown) or cooldown <= 0 then
		error("MonsterMelee.tryAttack: cooldown 은 양의 유한한 숫자여야 한다", 2)
	end
	local allowed = if isFinite(tolerance) then math.clamp(tolerance, 0, 1) else 0
	local last = state.LastAttackAt
	if last ~= nil and now - last < cooldown * (1 - allowed) - EPSILON then
		return MonsterMelee.Code.TooSoon, state
	end
	return MonsterMelee.Code.Ok, { LastAttackAt = now }
end

return MonsterMelee
