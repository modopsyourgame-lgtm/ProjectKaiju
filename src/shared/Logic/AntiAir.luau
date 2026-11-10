--!strict
-- [순수] 기지 방공 포탑 판단(8단계 base-logic): 켜짐 조건·표적 선택·선행 조준·발사 가능·포탄 요청 모양·포신 갱신 스로틀·합계 DPS. 계약: docs/stages/stage-8.md §3.4, 결정 D-207~D-212.
-- 사양: "기지마다 기본 방공시설(자동 포탑, 괴수를 자동 조준)이 있다." 서버 AntiAirService 가 Roblox 사실(괴수 후보·Raycast·ProjectileService)을 이 모듈의 입력으로 바꿔 부르고 결과를 적용한다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 벡터는 { x, y, z } 순수 테이블, 길이 studs·시간 초·각도 도. cfg = Config.AntiAir(또는 하위 표). 설정 오류(키 누락·비유한)는 error, 외부 값이 이상하면 후보/표/false 로 돌려준다.
-- 좌표 규약(Roblox 오른손): 방위 yaw(도) = atan2(-dx, -dz) — 0 = 북(-Z), 양수 = 서쪽(-X)으로(CFrame.Angles(0, rad(yaw), 0) 이 앞(-Z)을 (-sin, -cos) 로 돌린다). 고각 pitch(도) = asin(dy), 양수 = 위쪽.
--   포신 자세 = CFrame.new(회전 중심) * CFrame.Angles(0, rad(yaw), 0) * CFrame.Angles(rad(pitch), 0, 0) (앞 = -Z 가 방향 벡터와 같다). 포구 = 회전 중심 + 방향 × Weapon.MuzzleLength.
--
-- ■ isEnabled(cfg, baseState, debugDisabled) → boolean: 포탑이 쏠 수 있는가. debugDisabled == true 면 false(Debug.AntiAir.Disabled). cfg.DisableWhenHalfDestroyed == true 이고 baseState == "HalfDestroyed" 이면 false(반파 중 꺼짐, 사양 외 결정 D-208).
--   그 밖(baseState 가 "Intact"·nil·모르는 문자열)은 true — 기지 상태를 모를 때는 쏜다(꺼짐은 정확히 "HalfDestroyed" 일 때만).
-- ■ pickTarget(tcfg, origin, candidates, hasLineOfSight) → (Candidate?, checks: number): tcfg = Config.AntiAir.Targeting. Candidate = { Id: string, Position: Vec3, Velocity: Vec3, Alive: boolean, IsMonster: boolean }.
--     후보 조건(전부): IsMonster == true(**정확히 true — 아니면 후보가 아니다. 인간·차량·더미는 표적이 아니다**) ∧ Alive == true ∧ 위치가 유한 ∧ MinRange <= 거리(3D) <= Range(둘 다 경계 포함).
--     정렬: 거리 오름차순, 같으면 Id 오름차순(결정적). tcfg.RequireLineOfSight ~= true 면 정렬 맨 앞 후보를 돌려주고 checks = 0.
--     RequireLineOfSight == true 면 정렬 순서대로 앞에서 tcfg.MaxLosChecks 개까지 hasLineOfSight(후보)를 부르고(checks = 부른 횟수) 처음 true 를 돌려준다. 모두 false 이거나 후보가 없으면 nil.
--     RequireLineOfSight == true 인데 hasLineOfSight 가 nil 이면 error(호출 실수). hasLineOfSight 가 오류를 던지면 그 후보는 가려진 것으로 본다(pcall, 다음 후보).
-- ■ aim(wcfg, deps, pivot, target) → Aim?: wcfg = Config.AntiAir.Weapon, deps = { launchDirection: (speed, gravity, origin, targetPoint) -> (dir: Vec3?, reachable: boolean) } (6b Logic/Projectile.launchDirection 을 연결부가 넘긴다 — 순수 모듈 require 금지),
--     pivot = 포신 회전 중심(월드), target = { Position: Vec3, Velocity: Vec3 }. 이동 표적 선행 조준: t = 0, wcfg.LeadIterations 번 반복 { 예상점 = Position + Velocity × t; t = min(wcfg.MaxLeadSeconds, |예상점 - pivot| / wcfg.Speed) }, 마지막 예상점으로
--     launchDirection(wcfg.Speed, wcfg.Gravity, pivot, 예상점). Aim = { Direction (단위), Velocity = Direction × wcfg.Speed, Yaw, Pitch (도), Muzzle = pivot + Direction × wcfg.MuzzleLength, Reachable, LeadSeconds = t, AimPoint = 예상점 }.
--     Velocity 가 0 이면 예상점 = Position. 입력이 비유한이거나 launchDirection 이 nil 을 돌려주면 nil. Reachable == false(닿을 수 없는 45° 대체 방향)면 서비스는 쏘지 않는다.
-- ■ canFire(wcfg, state, now, liveForTurret, liveTotal) → (boolean, code): TurretState = { LastShotAt: number? }. 순서: now 비유한 → "BadTime" / liveForTurret >= wcfg.MaxLivePerTurret → "TurretCap" / liveTotal >= wcfg.MaxLiveTotal → "TotalCap" /
--     LastShotAt ~= nil 이고 now - LastShotAt < wcfg.FireInterval → "Cooldown" / 아니면 true, "Ok". (경계: 간격이 정확히 FireInterval 이면 쏜다.) 상한에 걸린 틱은 LastShotAt 을 바꾸지 않는다(다음 틱에 다시 시도).
-- ■ markFired(state, now) → TurretState: LastShotAt = now 인 새 상태.
-- ■ spawnSpec(cfg, aim) → table: ProjectileService.spawn 요청 중 순수 부분 { WeaponId = cfg.Weapon.Id, Kind = cfg.Weapon.Kind, Gravity, Lifetime, MaxRange, Explosion = 복사본{Radius, FullRadius, EdgeRatio, Damage}, Speed = cfg.Weapon.Speed,
--     Direction = aim.Direction, Velocity = aim.Velocity, Origin = aim.Muzzle, TargetFactions = cfg.Targeting.TargetFactions 복사본(**아군 오사 필터 — 항상 담는다**, D-211) }. 서비스가 Vector3·IgnoreInstances·OwnerKey·AttackerFaction 을 더한다. cfg = Config.AntiAir 전체.
-- ■ barrelUpdate(bcfg, state, yaw, pitch, now, force) → (BarrelState, write: boolean): bcfg = Config.AntiAir.Barrel, BarrelState = { Yaw, Pitch, At }. state == nil(한 번도 안 씀)·force == true 면 write = true 이고 next = { yaw, pitch, now }.
--     아니면 방위 차(angleDiff, 360° 순환)나 고각 차 중 하나가 bcfg.AngleEpsilon 이상이고 now - state.At >= bcfg.MinInterval 일 때만 write = true(next = 새 값), 아니면 write = false 이고 next = state(변화 없음). 비유한 입력은 write = false·state 그대로(state 가 nil 이면 write = false·{0,0,0}).
-- ■ angleDiff(a, b) → number: 두 방위의 최소 각도 차(0~180, 도, 360 순환).
-- ■ sustainedDps(wcfg, hitRatio, turrets) → number: 밸런스 계산용 = wcfg.Explosion.Damage × hitRatio / wcfg.FireInterval × turrets(실제 코드 경로에서는 쓰지 않는다 — 스펙이 '한 기지 합계 DPS 로는 가장 약한 괴수를 MinSeconds 안에 못 잡는다'를 못 박는다).

local AntiAir = {}

export type Vec3 = { x: number, y: number, z: number }
export type Candidate = { Id: string, Position: Vec3, Velocity: Vec3, Alive: boolean, IsMonster: boolean }
export type Aim = {
	Direction: Vec3,
	Velocity: Vec3,
	Yaw: number,
	Pitch: number,
	Muzzle: Vec3,
	Reachable: boolean,
	LeadSeconds: number,
	AimPoint: Vec3,
}
export type TurretState = { LastShotAt: number? }
export type BarrelState = { Yaw: number, Pitch: number, At: number }

AntiAir.Code = { Ok = "Ok", BadTime = "BadTime", TurretCap = "TurretCap", TotalCap = "TotalCap", Cooldown = "Cooldown" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isVec3(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("AntiAir: " .. where .. "." .. key .. " 는 유한한 수여야 한다")
	end
	return value
end

-- 반파 상태 문자열(= Names.BaseState.HalfDestroyed, 순수 모듈은 require 금지라 문자열로 비교한다)
local HALF_DESTROYED = "HalfDestroyed"

function AntiAir.isEnabled(cfg: any, baseState: string?, debugDisabled: boolean): boolean
	if debugDisabled == true then
		return false
	end
	if cfg.DisableWhenHalfDestroyed == true and baseState == HALF_DESTROYED then
		return false
	end
	return true
end

function AntiAir.pickTarget(
	tcfg: any,
	origin: Vec3,
	candidates: { Candidate },
	hasLineOfSight: ((Candidate) -> boolean)?
): (Candidate?, number)
	local range = numberOf(tcfg, "Range", "Targeting")
	local minRange = numberOf(tcfg, "MinRange", "Targeting")
	local requireLos = tcfg.RequireLineOfSight == true
	if requireLos and hasLineOfSight == nil then
		error("AntiAir.pickTarget: RequireLineOfSight 인데 hasLineOfSight 가 없다")
	end
	if not isVec3(origin) then
		return nil, 0
	end
	local entries: { { Candidate: Candidate, Distance: number, Key: string } } = {}
	for _, candidate in candidates do
		if
			type(candidate) == "table"
			and candidate.IsMonster == true -- 정확히 true: 인간·차량·더미는 표적이 아니다
			and candidate.Alive == true
			and isVec3(candidate.Position)
		then
			local dx = candidate.Position.x - origin.x
			local dy = candidate.Position.y - origin.y
			local dz = candidate.Position.z - origin.z
			local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
			if distance >= minRange and distance <= range then
				table.insert(entries, { Candidate = candidate, Distance = distance, Key = tostring(candidate.Id) })
			end
		end
	end
	table.sort(entries, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return a.Key < b.Key
	end)
	if not requireLos then
		local first = entries[1]
		return if first ~= nil then first.Candidate else nil, 0
	end
	local maxChecks = math.floor(numberOf(tcfg, "MaxLosChecks", "Targeting"))
	local los = hasLineOfSight :: (Candidate) -> boolean
	local checks = 0
	for _, entry in entries do
		if checks >= maxChecks then
			break
		end
		checks += 1
		local ok, visible = pcall(los, entry.Candidate)
		if ok and visible == true then
			return entry.Candidate, checks
		end
	end
	return nil, checks
end

function AntiAir.aim(
	wcfg: any,
	deps: { launchDirection: (number, number, Vec3, Vec3) -> (Vec3?, boolean) },
	pivot: Vec3,
	target: { Position: Vec3, Velocity: Vec3 }
): Aim?
	local speed = numberOf(wcfg, "Speed", "Weapon")
	local gravity = numberOf(wcfg, "Gravity", "Weapon")
	local muzzleLength = numberOf(wcfg, "MuzzleLength", "Weapon")
	local iterations = math.floor(numberOf(wcfg, "LeadIterations", "Weapon"))
	local maxLead = numberOf(wcfg, "MaxLeadSeconds", "Weapon")
	if speed <= 0 then
		error("AntiAir.aim: Weapon.Speed 는 양수여야 한다")
	end
	if not isVec3(pivot) or type(target) ~= "table" or not isVec3(target.Position) or not isVec3(target.Velocity) then
		return nil
	end
	local position, velocity = target.Position, target.Velocity
	local t = 0
	local point: Vec3 = { x = position.x, y = position.y, z = position.z }
	for _ = 1, iterations do
		point = { x = position.x + velocity.x * t, y = position.y + velocity.y * t, z = position.z + velocity.z * t }
		local dx, dy, dz = point.x - pivot.x, point.y - pivot.y, point.z - pivot.z
		t = math.min(maxLead, math.sqrt(dx * dx + dy * dy + dz * dz) / speed)
	end
	local direction, reachable = deps.launchDirection(speed, gravity, pivot, point)
	if direction == nil or not isVec3(direction) then
		return nil
	end
	local length = math.sqrt(direction.x * direction.x + direction.y * direction.y + direction.z * direction.z)
	if length < 1e-9 then
		return nil
	end
	local unit: Vec3 = { x = direction.x / length, y = direction.y / length, z = direction.z / length }
	return {
		Direction = unit,
		Velocity = { x = unit.x * speed, y = unit.y * speed, z = unit.z * speed },
		Yaw = math.deg(math.atan2(-unit.x, -unit.z)),
		Pitch = math.deg(math.asin(math.clamp(unit.y, -1, 1))),
		Muzzle = {
			x = pivot.x + unit.x * muzzleLength,
			y = pivot.y + unit.y * muzzleLength,
			z = pivot.z + unit.z * muzzleLength,
		},
		Reachable = reachable == true,
		LeadSeconds = t,
		AimPoint = point,
	}
end

function AntiAir.canFire(
	wcfg: any,
	state: TurretState,
	now: number,
	liveForTurret: number,
	liveTotal: number
): (boolean, string)
	if not isFinite(now) then
		return false, AntiAir.Code.BadTime
	end
	if liveForTurret >= numberOf(wcfg, "MaxLivePerTurret", "Weapon") then
		return false, AntiAir.Code.TurretCap
	end
	if liveTotal >= numberOf(wcfg, "MaxLiveTotal", "Weapon") then
		return false, AntiAir.Code.TotalCap
	end
	local last = state.LastShotAt
	if last ~= nil and now - last < numberOf(wcfg, "FireInterval", "Weapon") then
		return false, AntiAir.Code.Cooldown
	end
	return true, AntiAir.Code.Ok
end

function AntiAir.markFired(_state: TurretState, now: number): TurretState
	return { LastShotAt = now }
end

local function cloneVec(v: Vec3): Vec3
	return { x = v.x, y = v.y, z = v.z }
end

function AntiAir.spawnSpec(cfg: any, aim: Aim): { [string]: any }
	local weapon = cfg.Weapon
	local explosion = weapon.Explosion
	local factions = cfg.Targeting.TargetFactions
	if type(factions) ~= "table" then
		error("AntiAir.spawnSpec: Targeting.TargetFactions 가 필요하다(아군 오사 필터)")
	end
	return {
		WeaponId = weapon.Id,
		Kind = weapon.Kind,
		Gravity = weapon.Gravity,
		Lifetime = weapon.Lifetime,
		MaxRange = weapon.MaxRange,
		Explosion = {
			Radius = explosion.Radius,
			FullRadius = explosion.FullRadius,
			EdgeRatio = explosion.EdgeRatio,
			Damage = explosion.Damage,
		},
		Speed = weapon.Speed,
		Direction = cloneVec(aim.Direction),
		Velocity = cloneVec(aim.Velocity),
		Origin = cloneVec(aim.Muzzle),
		TargetFactions = table.clone(factions), -- 아군 오사 필터: 항상 담는다
	}
end

function AntiAir.angleDiff(a: number, b: number): number
	if not isFinite(a) or not isFinite(b) then
		return 180
	end
	local diff = math.abs(a - b) % 360
	if diff > 180 then
		diff = 360 - diff
	end
	return diff
end

function AntiAir.barrelUpdate(
	bcfg: any,
	state: BarrelState?,
	yaw: number,
	pitch: number,
	now: number,
	force: boolean
): (BarrelState, boolean)
	if not isFinite(yaw) or not isFinite(pitch) or not isFinite(now) then
		return state or { Yaw = 0, Pitch = 0, At = 0 }, false
	end
	if state == nil or force == true then
		return { Yaw = yaw, Pitch = pitch, At = now }, true
	end
	local epsilon = numberOf(bcfg, "AngleEpsilon", "Barrel")
	local minInterval = numberOf(bcfg, "MinInterval", "Barrel")
	local moved = AntiAir.angleDiff(yaw, state.Yaw) >= epsilon or math.abs(pitch - state.Pitch) >= epsilon
	if moved and now - state.At >= minInterval then
		return { Yaw = yaw, Pitch = pitch, At = now }, true
	end
	return state, false
end

function AntiAir.sustainedDps(wcfg: any, hitRatio: number, turrets: number): number
	return numberOf(wcfg.Explosion, "Damage", "Weapon.Explosion")
		* hitRatio
		/ numberOf(wcfg, "FireInterval", "Weapon")
		* turrets
end

return AntiAir
