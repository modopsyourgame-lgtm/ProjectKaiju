--!strict
-- [순수] 투사체 규칙(6b단계 projectile-logic): 해석적 궤적·시간 진행(선분)·수명/사거리 종료·발사 요청 검증·상한·폭발 반경 거리 감쇠·대상 중복 제거·표시 수신자·고각 보정·폭발 시각.
-- 계약: docs/stages/stage-6b.md §3.1, 결정 D-142~D-155. 서버 ProjectileService 가 시뮬레이션·충돌·피해를 하고(이 모듈은 Roblox 를 모른다), 클라이언트 ProjectileController 가 같은 궤적 식으로 표시한다.
-- 벡터는 { x, y, z } 순수 테이블, 길이 studs·시간 초·각도 도. 입력 표는 바꾸지 않는다(새 값을 돌려준다). 설정(Config.Projectile.*)은 인자로 받는다. 비정상 외부 값은 오류 대신 코드/nil/0, 설정 실수는 error.
-- 사양 연결: "중화기(전차/미사일/함포/항공 무장) 피격" "서버 권한: 데미지는 서버에서만 확정" — 투사체는 서버가 시뮬레이션하고 폭발 반경 안의 대상에게 거리 감쇠 피해를 준다.
--
-- ■ 궤적(해석적, 서버·클라이언트가 같은 식): 위치(t) = Origin + Velocity × t + (0, -Gravity, 0) × t² / 2, 속도(t) = Velocity + (0, -Gravity, 0) × t. Gravity 는 양수 = 아래로(0 = 직진).
-- ■ advance(spec, state, dt, maxStep): state = { Age, Travelled }. dt 가 유한한 양수가 아니면 움직이지 않는다(같은 state, from = to = 현재 위치, ended = nil). dt 는 maxStep 으로 자른다(넘는 시간은 버린다).
--   새 Age = Age + dt. 선분 from = 위치(Age), to = 위치(새 Age). 먼저 Lifetime 을 넘으면 새 Age = Lifetime 으로 자르고(ended = "Lifetime"), 그 선분 길이가 남은 사거리(MaxRange - Travelled)를 넘으면
--   선분을 그 비율로 짧게 잘라(시간도 같은 비율) ended = "Range". 사거리로 잘리면 "Range" 가 우선한다. 이미 Age >= Lifetime 이거나 Travelled >= MaxRange 인 state 는 움직이지 않고 ended 를 바로 돌려준다
--   ("Range" 우선). Travelled 는 선분 길이의 합.
--   (경계: 새 Age 가 정확히 Lifetime 이거나 선분 길이가 정확히 남은 사거리면 그 선분에서 바로 끝난다 — 다음 프레임까지 미루지 않는다. 사거리로 자른 선분은 현이라서 to = from + (to - from) × 비율, Travelled = MaxRange 로 맞춘다.)
-- ■ explosionFactor(ecfg, distance): distance 가 비정상(NaN·음수 아님 — 음수는 0 으로)·무한이면 0. distance <= FullRadius → 1, distance > Radius → 0, 그 사이는 1 에서 EdgeRatio 로 선형(distance = Radius 에서 EdgeRatio).
--   FullRadius > Radius 거나 EdgeRatio 가 0~1 밖이면 error(설정 실수). explosionDamage = damage × explosionFactor.
-- ■ boxDistance(localPoint, halfSize): 폭발 중심을 파트 로컬 좌표로 바꾼 점에서 그 파트(축 정렬 상자, 반 크기)까지의 최단 거리. 점이 상자 안이면 0. 연결부가 part.CFrame:PointToObjectSpace 로 localPoint 를 만든다.
--   (비유한 입력이면 math.huge — pickTargets 가 걸러낸다.)
-- ■ pickTargets(candidates, radius, maxTargets): { Key: any, Distance: number } 목록(같은 Key 가 여러 번 나올 수 있다 — 한 캐릭터의 여러 파트·한 차량의 여러 파트)에서 Distance 가 유한하고 0 <= Distance <= radius 인 것만,
--   Key 마다 가장 작은 Distance 하나로 합치고(대상 중복 제거: 한 폭발이 같은 대상에 두 번 들어가지 않는다), Distance 오름차순(같으면 먼저 나온 Key 순)으로 정렬해 앞에서 maxTargets 개만 돌려준다.
--   maxTargets 가 1 미만이거나 비정상이면 빈 목록.
-- ■ flightTime(spec): 수명·사거리 안에서 실제로 날아가는 시간(초). 고정 64 구간으로 폴리라인 길이를 재서 MaxRange 에 닿는 시각(구간 안은 선형), 못 닿으면 Lifetime.
-- ■ fxRecipients(spec, positions, radius, samples): 궤적을 flightTime 안에서 samples 개 점(t_i = T × i / (samples - 1), samples 가 1 이하면 원점 하나)으로 나눠, 그 점 중 하나라도 반경 radius 이하인 positions 의 인덱스(오름차순)를 돌려준다. nearPoint 는 한 점 기준.
-- ■ launchDirection(speed, gravity, origin, target): 속도 speed 로 쏴서 target 에 닿는 낮은 곡선(low arc)의 단위 방향. 수평 거리 d, 높이 차 h 일 때 tan θ = (v² - sqrt(v⁴ - g(g d² + 2 h v²))) / (g d). 닿을 수 없으면(판별식 < 0)
--   목표 방위 쪽 45° 고각의 단위 방향과 reachable = false. gravity <= 0 이거나 d 가 거의 0 이면 목표로 곧장(reachable = true, d 가 0 이고 h 가 0 이면 위쪽 (0,1,0)). 결과는 항상 단위 벡터. 비정상 입력이면 nil.
-- ■ droop(velocity, gravity, seconds) (D-397): 유도 미사일이 한 스텝 동안 중력으로 처지는 것 — 속도를 아래로 기울이고 속력은 유지한다. steer(선회 한도 안에서 표적으로 되돌림)와 짝이다. gravity·seconds 가 0 이하·비정상이면 그대로.
-- ■ arcPeak(distance, cfg) · arcPosition(origin, goal, peak, t) · arcStartDirection(origin, goal, peak) (D-398): 유도·좌표 미사일의 눈에 보이는 호. peak = clamp(distance x cfg.PeakFraction, cfg.MinPeak, cfg.MaxPeak). arcPosition 은 origin→goal 직선을 t(0~1)만큼 가고 그 위로
--   4 x peak x t x (1 - t) 솟는 점(t = 1 이면 정확히 goal). arcStartDirection 은 t = 0 접선의 단위 방향(길이 0·비정상이면 nil). 서버 ProjectileService 가 스텝마다 부르고 VehicleWeaponService 가 처음 방향을 정한다.
-- ■ explosionVisual(vcfg, age): 폭발 구 표시. age 가 [0, Lifetime) 이면 (scale, transparency) — scale = StartScale 에서 1 로, transparency = Transparency 에서 1 로 선형. 그 밖은 nil.
-- ■ victimAllowed(allowedFactions, victimFaction) (8단계 추가): 아군 오사 필터. allowedFactions 가 nil 이면 항상 true(6b 동작 불변 — 필터를 요청하지 않은 발사). 표이면 victimFaction 이 문자열이고 allowedFactions 의 원소 중 하나일 때만 true
--   (victimFaction 이 nil·비문자열이면 false — 진영을 알 수 없는 대상은 맞히지 않는다, 닫는 쪽으로 실패). 빈 표는 아무도 허용하지 않는다. 계약: docs/stages/stage-8.md §3.7, 결정 D-211.

local Projectile = {}

export type Vec3 = { x: number, y: number, z: number }

-- 발사 정의(spawn 요청에서 Roblox 객체를 뺀 순수 부분). 모든 값은 유한해야 한다.
export type Spec = {
	Origin: Vec3,
	Velocity: Vec3,
	Gravity: number, -- 양수 = 아래로
	Lifetime: number,
	MaxRange: number,
	Explosion: { Radius: number, FullRadius: number, EdgeRatio: number, Damage: number },
}

export type State = { Age: number, Travelled: number }

export type Limits = {
	MaxTotal: number,
	MaxPerOwner: number,
	MaxSpeed: number,
	MaxGravity: number,
	MaxLifetime: number,
	MaxRange: number,
	MaxExplosionRadius: number,
	MaxExplosionDamage: number,
	MaxCoordinate: number,
}

export type ExplosionCfg = { Radius: number, FullRadius: number, EdgeRatio: number }
export type Candidate = { Key: any, Distance: number }
export type VisualCfg = { Lifetime: number, StartScale: number, Transparency: number }

-- validate / checkCaps 결과 코드
Projectile.Code = {
	Ok = "Ok",
	Invalid = "Invalid", -- 형식·범위 위반(비유한 좌표·속도 0·한도 초과·FullRadius > Radius 등)
	TotalCap = "TotalCap", -- 서버 전체 동시 투사체 상한
	OwnerCap = "OwnerCap", -- 발사자별 동시 투사체 상한
}

-- advance 의 종료 이유
Projectile.Ended = { Lifetime = "Lifetime", Range = "Range" }

-- 폴리라인 길이를 재는 고정 구간 수(flightTime 의 계산 정밀도이지 게임플레이 수치가 아니다)
local PATH_SEGMENTS = 64
-- "거의 0" 판정(길이 studs) — 계산 안정성용 알고리즘 상수
local EPSILON = 1e-9
-- 낮은 곡선이 없을 때의 대체 고각(도) — 사양 머리말 규칙(45°)
local FALLBACK_PITCH_DEGREES = 45

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function finiteVec(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local function distanceBetween(a: Vec3, b: Vec3): number
	local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- 발사 정의 검증(any 를 받는다 — 외부 요청). 반환 (Code.Ok | Code.Invalid, 이유 문자열?).
-- 규칙: Origin·Velocity 는 유한한 {x,y,z}(절댓값 <= MaxCoordinate), 속도 크기 > 0 이고 <= MaxSpeed, 0 <= Gravity <= MaxGravity, 0 < Lifetime <= MaxLifetime, 0 < MaxRange <= Limits.MaxRange,
--   Explosion.Radius 는 0 초과 <= MaxExplosionRadius, 0 <= FullRadius <= Radius, 0 <= EdgeRatio <= 1, 0 <= Damage <= MaxExplosionDamage.
function Projectile.validate(limits: Limits, spec: any): (string, string?)
	local invalid = Projectile.Code.Invalid
	if type(spec) ~= "table" then
		return invalid, "spec 이 표가 아니다"
	end
	for _, name in { "Origin", "Velocity" } do
		local vec = spec[name]
		if not finiteVec(vec) then
			return invalid, name .. " 가 유한한 {x,y,z} 가 아니다"
		end
		if
			math.abs(vec.x) > limits.MaxCoordinate
			or math.abs(vec.y) > limits.MaxCoordinate
			or math.abs(vec.z) > limits.MaxCoordinate
		then
			return invalid, name .. " 성분이 MaxCoordinate 를 넘는다"
		end
	end
	local velocity: Vec3 = spec.Velocity
	local speed = math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y + velocity.z * velocity.z)
	if not (speed > 0) or speed > limits.MaxSpeed then
		return invalid, "속도 크기가 0 이하이거나 MaxSpeed 를 넘는다"
	end
	local gravity = spec.Gravity
	if not isFinite(gravity) or gravity < 0 or gravity > limits.MaxGravity then
		return invalid, "Gravity 범위 위반"
	end
	local lifetime = spec.Lifetime
	if not isFinite(lifetime) or lifetime <= 0 or lifetime > limits.MaxLifetime then
		return invalid, "Lifetime 범위 위반"
	end
	local range = spec.MaxRange
	if not isFinite(range) or range <= 0 or range > limits.MaxRange then
		return invalid, "MaxRange 범위 위반"
	end
	local explosion = spec.Explosion
	if type(explosion) ~= "table" then
		return invalid, "Explosion 이 표가 아니다"
	end
	local radius, full, edge, damage = explosion.Radius, explosion.FullRadius, explosion.EdgeRatio, explosion.Damage
	if not isFinite(radius) or radius <= 0 or radius > limits.MaxExplosionRadius then
		return invalid, "Explosion.Radius 범위 위반"
	end
	if not isFinite(full) or full < 0 or full > radius then
		return invalid, "Explosion.FullRadius 범위 위반"
	end
	if not isFinite(edge) or edge < 0 or edge > 1 then
		return invalid, "Explosion.EdgeRatio 범위 위반"
	end
	if not isFinite(damage) or damage < 0 or damage > limits.MaxExplosionDamage then
		return invalid, "Explosion.Damage 범위 위반"
	end
	return Projectile.Code.Ok, nil
end

-- 동시 상한 검사. liveTotal = 지금 살아 있는 전체 수, liveOwner = 그 발사자의 수(둘 다 새 투사체를 세기 전 값). 반환 Code.Ok | TotalCap | OwnerCap(전체 먼저).
function Projectile.checkCaps(limits: Limits, liveTotal: number, liveOwner: number): string
	if liveTotal >= limits.MaxTotal then
		return Projectile.Code.TotalCap
	end
	if liveOwner >= limits.MaxPerOwner then
		return Projectile.Code.OwnerCap
	end
	return Projectile.Code.Ok
end

function Projectile.newState(): State
	return { Age = 0, Travelled = 0 }
end

-- t 초 뒤의 위치(해석식). t 가 비정상이면 원점(음수 시간도 원점).
function Projectile.positionAt(spec: Spec, t: number): Vec3
	local origin, velocity = spec.Origin, spec.Velocity
	if not isFinite(t) or t <= 0 then
		return { x = origin.x, y = origin.y, z = origin.z }
	end
	return {
		x = origin.x + velocity.x * t,
		y = origin.y + velocity.y * t - spec.Gravity * t * t / 2,
		z = origin.z + velocity.z * t,
	}
end

-- t 초 뒤의 속도(해석식). t 가 비정상이면 처음 속도.
function Projectile.velocityAt(spec: Spec, t: number): Vec3
	local velocity = spec.Velocity
	if not isFinite(t) or t <= 0 then
		return { x = velocity.x, y = velocity.y, z = velocity.z }
	end
	return { x = velocity.x, y = velocity.y - spec.Gravity * t, z = velocity.z }
end

-- 시간 진행(머리말 규칙). 반환 (새 State, 선분 시작, 선분 끝, 종료 이유 | nil)
function Projectile.advance(spec: Spec, state: State, dt: number, maxStep: number): (State, Vec3, Vec3, string?)
	if type(maxStep) ~= "number" or not (maxStep > 0) then
		error("Projectile.advance: maxStep 은 0 보다 큰 수여야 한다")
	end
	local age, travelled = state.Age, state.Travelled
	local here = Projectile.positionAt(spec, age)
	-- 이미 끝난 상태: 움직이지 않고 종료 이유만(사거리 우선)
	if travelled >= spec.MaxRange then
		return { Age = age, Travelled = travelled }, here, here, Projectile.Ended.Range
	end
	if age >= spec.Lifetime then
		return { Age = age, Travelled = travelled }, here, here, Projectile.Ended.Lifetime
	end
	if not isFinite(dt) or dt <= 0 then
		return { Age = age, Travelled = travelled }, here, here, nil
	end

	local step = math.min(dt, maxStep)
	local newAge = age + step
	local ended: string? = nil
	if newAge >= spec.Lifetime then
		newAge = spec.Lifetime
		ended = Projectile.Ended.Lifetime
	end
	local to = Projectile.positionAt(spec, newAge)
	local length = distanceBetween(here, to)
	local remaining = spec.MaxRange - travelled
	if length >= remaining then
		-- 사거리 도달: 선분(현)을 비율만큼 자르고 시간도 같은 비율로 자른다
		local ratio = if length > 0 then remaining / length else 0
		newAge = age + (newAge - age) * ratio
		to = {
			x = here.x + (to.x - here.x) * ratio,
			y = here.y + (to.y - here.y) * ratio,
			z = here.z + (to.z - here.z) * ratio,
		}
		return { Age = newAge, Travelled = spec.MaxRange }, here, to, Projectile.Ended.Range
	end
	return { Age = newAge, Travelled = travelled + length }, here, to, ended
end

-- 서버와 같은 운동과 수명·사거리 제한으로 첫 충돌점을 예측한다.
function Projectile.loftedPosition(origin: Vec3, forward: Vec3, goal: Vec3, distance: number, t: number, cfg: any): Vec3
	local lift = math.clamp(distance * cfg.ArcHeightFraction, cfg.MinArcHeight, cfg.MaxArcHeight)
	local boost = math.max(distance * cfg.BoostFraction, lift)
	local u = 1 - t
	local a, b, c, d = u ^ 3, 3 * u * u * t, 3 * u * t * t, t ^ 3
	return {
		x = (a + b) * origin.x + b * boost * forward.x + (c + d) * goal.x,
		y = (a + b) * origin.y + b * boost * forward.y + (c + d) * goal.y + c * lift,
		z = (a + b) * origin.z + b * boost * forward.z + (c + d) * goal.z,
	}
end

-- 눈에 보이는 호(D-398). 표적 직선 위로 솟는 포물선 모양 호의 꼭대기 높이 = 거리 x PeakFraction 을 [MinPeak, MaxPeak] 로 자른 값. 거리가 비정상이면 MinPeak.
function Projectile.arcPeak(distance: number, cfg: any): number
	if not isFinite(distance) or distance < 0 then
		return cfg.MinPeak
	end
	return math.clamp(distance * cfg.PeakFraction, cfg.MinPeak, cfg.MaxPeak)
end

-- 호 위의 점: origin 에서 goal 로 가는 직선을 t(0~1, 범위 밖은 잘린다)만큼 가고, 그 위로 4 x peak x t x (1 - t) 만큼 솟는다(t = 0.5 에서 peak). t = 1 이면 정확히 goal.
function Projectile.arcPosition(origin: Vec3, goal: Vec3, peak: number, t: number): Vec3
	local s = math.clamp(t, 0, 1)
	local lift = 4 * peak * s * (1 - s)
	return {
		x = origin.x + (goal.x - origin.x) * s,
		y = origin.y + (goal.y - origin.y) * s + lift,
		z = origin.z + (goal.z - origin.z) * s,
	}
end

-- 호의 출발 방향(단위): t = 0 에서의 접선 = (goal - origin) + 위쪽 x 4 x peak. 비정상 입력이거나 길이가 0 이면 nil.
function Projectile.arcStartDirection(origin: Vec3, goal: Vec3, peak: number): Vec3?
	if not finiteVec(origin) or not finiteVec(goal) or not isFinite(peak) then
		return nil
	end
	local x, y, z = goal.x - origin.x, goal.y - origin.y + 4 * peak, goal.z - origin.z
	local length = math.sqrt(x * x + y * y + z * z)
	if length < EPSILON then
		return nil
	end
	return { x = x / length, y = y / length, z = z / length }
end

function Projectile.firstContact(spec: Spec, maxStep: number, cast: (Vec3, Vec3) -> Vec3?): Vec3?
	local state = Projectile.newState()
	while true do
		local nextState, start, finish, ended = Projectile.advance(spec, state, maxStep, maxStep)
		local hit = cast(start, finish)
		if hit ~= nil or ended ~= nil then
			return hit
		end
		state = nextState
	end
end

-- 폭발 감쇠 비율 0~1(머리말)
function Projectile.explosionFactor(ecfg: ExplosionCfg, distance: number): number
	local radius, full, edge = ecfg.Radius, ecfg.FullRadius, ecfg.EdgeRatio
	if not isFinite(radius) or not isFinite(full) or not isFinite(edge) or full > radius or edge < 0 or edge > 1 then
		error(
			"Projectile.explosionFactor: 폭발 설정이 올바르지 않다(FullRadius <= Radius, 0 <= EdgeRatio <= 1)"
		)
	end
	if not isFinite(distance) then
		return 0
	end
	local d = math.max(0, distance)
	if d <= full then
		return 1
	end
	if d > radius then
		return 0
	end
	return 1 + (edge - 1) * (d - full) / (radius - full)
end

function Projectile.explosionDamage(ecfg: ExplosionCfg, damage: number, distance: number): number
	return damage * Projectile.explosionFactor(ecfg, distance)
end

-- 파트 로컬 점 → 상자까지 거리(머리말)
function Projectile.boxDistance(localPoint: Vec3, halfSize: Vec3): number
	if not finiteVec(localPoint) or not finiteVec(halfSize) then
		return math.huge
	end
	local dx = math.max(0, math.abs(localPoint.x) - halfSize.x)
	local dy = math.max(0, math.abs(localPoint.y) - halfSize.y)
	local dz = math.max(0, math.abs(localPoint.z) - halfSize.z)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- 대상 후보 중복 제거·정렬·상한(머리말)
function Projectile.pickTargets(candidates: { Candidate }, radius: number, maxTargets: number): { Candidate }
	local result: { Candidate } = {}
	if not isFinite(radius) or not isFinite(maxTargets) or maxTargets < 1 then
		return result
	end
	local limit = math.floor(maxTargets)
	-- Key → { 가장 가까운 거리, 처음 나온 순서 }
	local best: { [any]: { Distance: number, Order: number } } = {}
	local order = 0
	local keys: { any } = {}
	for _, candidate in candidates do
		local key, distance = candidate.Key, candidate.Distance
		if key ~= nil and key == key and isFinite(distance) and distance >= 0 and distance <= radius then
			local entry = best[key]
			if entry == nil then
				order += 1
				best[key] = { Distance = distance, Order = order }
				table.insert(keys, key)
			elseif distance < entry.Distance then
				entry.Distance = distance
			end
		end
	end
	table.sort(keys, function(a, b)
		local ea, eb = best[a], best[b]
		if ea.Distance ~= eb.Distance then
			return ea.Distance < eb.Distance
		end
		return ea.Order < eb.Order
	end)
	for index = 1, math.min(limit, #keys) do
		local key = keys[index]
		table.insert(result, { Key = key, Distance = best[key].Distance })
	end
	return result
end

-- 실제 비행 시간(머리말)
function Projectile.flightTime(spec: Spec): number
	local lifetime = spec.Lifetime
	local travelled = 0
	local previous = Projectile.positionAt(spec, 0)
	for index = 1, PATH_SEGMENTS do
		local tStart = lifetime * (index - 1) / PATH_SEGMENTS
		local tEnd = lifetime * index / PATH_SEGMENTS
		local current = Projectile.positionAt(spec, tEnd)
		local length = distanceBetween(previous, current)
		if travelled + length >= spec.MaxRange then
			local ratio = if length > 0 then (spec.MaxRange - travelled) / length else 0
			return tStart + (tEnd - tStart) * ratio
		end
		travelled += length
		previous = current
	end
	return lifetime
end

-- 한 점 주변 수신자 인덱스(오름차순, 거리 <= radius)
function Projectile.nearPoint(center: Vec3, positions: { Vec3 }, radius: number): { number }
	local result: { number } = {}
	if not isFinite(radius) or not finiteVec(center) then
		return result
	end
	for index, position in positions do
		if finiteVec(position) and distanceBetween(center, position) <= radius then
			table.insert(result, index)
		end
	end
	return result
end

-- 궤적 주변 수신자(머리말). positions 는 플레이어 루트 위치 목록(서버가 만든다) → 인덱스 목록
function Projectile.fxRecipients(spec: Spec, positions: { Vec3 }, radius: number, samples: number): { number }
	local result: { number } = {}
	if not isFinite(radius) then
		return result
	end
	local points: { Vec3 } = {}
	local count = if isFinite(samples) then math.floor(samples) else 1
	if count <= 1 then
		table.insert(points, Projectile.positionAt(spec, 0))
	else
		local total = Projectile.flightTime(spec)
		for index = 0, count - 1 do
			table.insert(points, Projectile.positionAt(spec, total * index / (count - 1)))
		end
	end
	for index, position in positions do
		if finiteVec(position) then
			for _, point in points do
				if distanceBetween(point, position) <= radius then
					table.insert(result, index)
					break
				end
			end
		end
	end
	return result
end

-- 고각 보정 방향(머리말). 반환 (단위 방향, reachable) 또는 nil
function Projectile.launchDirection(
	speed: number,
	gravity: number,
	origin: Vec3,
	target: Vec3,
	highArc: boolean?
): (Vec3?, boolean)
	if not isFinite(speed) or speed <= 0 or not isFinite(gravity) or not finiteVec(origin) or not finiteVec(target) then
		return nil, false
	end
	local dx, dy, dz = target.x - origin.x, target.y - origin.y, target.z - origin.z
	local horizontal = math.sqrt(dx * dx + dz * dz)
	if gravity <= 0 or horizontal < EPSILON then
		local total = math.sqrt(dx * dx + dy * dy + dz * dz)
		if total < EPSILON then
			return { x = 0, y = 1, z = 0 }, true
		end
		return { x = dx / total, y = dy / total, z = dz / total }, true
	end

	local dirX, dirZ = dx / horizontal, dz / horizontal
	local v2 = speed * speed
	local discriminant = v2 * v2 - gravity * (gravity * horizontal * horizontal + 2 * dy * v2)
	local pitch: number
	local reachable = true
	if discriminant < 0 then
		pitch = math.rad(FALLBACK_PITCH_DEGREES)
		reachable = false
	else
		local offset = math.sqrt(discriminant)
		pitch = math.atan((v2 + (if highArc then offset else -offset)) / (gravity * horizontal))
	end
	local cosPitch = math.cos(pitch)
	return { x = dirX * cosPitch, y = math.sin(pitch), z = dirZ * cosPitch }, reachable
end

function Projectile.artilleryGravity(gravity: number, origin: Vec3, target: Vec3, straightRange: number): number
	return if distanceBetween(origin, target) <= straightRange then 0 else gravity
end

function Projectile.timeToTarget(speed: number, gravity: number, origin: Vec3, target: Vec3, dir: Vec3): number?
	local dx, dy, dz = target.x - origin.x, target.y - origin.y, target.z - origin.z
	local horizontalSpeed = speed * math.sqrt(dir.x * dir.x + dir.z * dir.z)
	if horizontalSpeed >= EPSILON then
		return math.sqrt(dx * dx + dz * dz) / horizontalSpeed
	end
	local verticalSpeed = speed * dir.y
	if gravity <= 0 then
		return if math.abs(verticalSpeed) >= EPSILON then dy / verticalSpeed else nil
	end
	local discriminant = verticalSpeed * verticalSpeed - 2 * gravity * dy
	if discriminant < 0 then
		return nil
	end
	local delta = math.sqrt(discriminant)
	local first = (verticalSpeed - delta) / gravity
	return if first > EPSILON then first else (verticalSpeed + delta) / gravity
end

-- 속력은 유지하고 목표 방향으로 한 스텝의 최대 회전각만큼 향한다.
function Projectile.steer(velocity: Vec3, origin: Vec3, target: Vec3, maxDegrees: number): Vec3
	local dx, dy, dz = target.x - origin.x, target.y - origin.y, target.z - origin.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
	local speed = math.sqrt(velocity.x ^ 2 + velocity.y ^ 2 + velocity.z ^ 2)
	if distance < EPSILON or speed < EPSILON then
		return velocity
	end
	local vx, vy, vz = velocity.x / speed, velocity.y / speed, velocity.z / speed
	dx, dy, dz = dx / distance, dy / distance, dz / distance
	local dot = math.clamp(vx * dx + vy * dy + vz * dz, -1, 1)
	local angle = math.acos(dot)
	local step = math.min(angle, math.rad(maxDegrees))
	if step >= angle then
		return { x = dx * speed, y = dy * speed, z = dz * speed }
	end
	local px, py, pz = dx - vx * dot, dy - vy * dot, dz - vz * dot
	local length = math.sqrt(px * px + py * py + pz * pz)
	if length < EPSILON then
		px, py, pz =
			if math.abs(vy) < 0.5 then -vz else vy,
			if math.abs(vy) < 0.5 then 0 else -vx,
			if math.abs(vy) < 0.5 then vx else 0
		length = math.sqrt(px * px + py * py + pz * pz)
	end
	local forward, side = speed * math.cos(step), speed * math.sin(step) / length
	return { x = vx * forward + px * side, y = vy * forward + py * side, z = vz * forward + pz * side }
end

-- 유도 미사일의 중력(D-397, 포물선 규칙). seconds 동안 중력만큼 속도를 아래로 기울이되 속력은 그대로 둔다(로켓 모터가 속력을 유지한다고 본다 — 도달 시간이 달라지지 않는다).
-- steer 가 이어서 표적 쪽으로 되돌리므로 유도 미사일은 '낮은 호로 발사 → 중력으로 처지며 → 선회 한도 안에서 표적으로 보정'하는 포물선을 그린다. 비정상 입력이면 속도 그대로.
function Projectile.droop(velocity: Vec3, gravity: number, seconds: number): Vec3
	if not finiteVec(velocity) or not isFinite(gravity) or not isFinite(seconds) or gravity <= 0 or seconds <= 0 then
		return velocity
	end
	local speed = math.sqrt(velocity.x ^ 2 + velocity.y ^ 2 + velocity.z ^ 2)
	local y = velocity.y - gravity * seconds
	local length = math.sqrt(velocity.x ^ 2 + y ^ 2 + velocity.z ^ 2)
	if speed < EPSILON or length < EPSILON then
		return velocity
	end
	local scale = speed / length
	return { x = velocity.x * scale, y = y * scale, z = velocity.z * scale }
end

-- 폭발 구 시각(머리말)
function Projectile.explosionVisual(vcfg: VisualCfg, age: number): (number?, number?)
	local lifetime = vcfg.Lifetime
	if not isFinite(age) or not isFinite(lifetime) or lifetime <= 0 or age < 0 or age >= lifetime then
		return nil, nil
	end
	local progress = age / lifetime
	return vcfg.StartScale + (1 - vcfg.StartScale) * progress, vcfg.Transparency + (1 - vcfg.Transparency) * progress
end

-- 8단계 추가: 아군 오사 필터(머리말). ProjectileService 가 spawn 요청의 TargetFactions 로 부른다.
function Projectile.victimAllowed(allowedFactions: { string }?, victimFaction: any): boolean
	if allowedFactions == nil then
		return true -- 필터를 요청하지 않은 발사: 6b 동작 그대로
	end
	if type(victimFaction) ~= "string" then
		return false -- 진영을 알 수 없는 대상은 맞히지 않는다(닫는 쪽으로 실패)
	end
	for _, faction in allowedFactions do
		if faction == victimFaction then
			return true
		end
	end
	return false
end

return Projectile
