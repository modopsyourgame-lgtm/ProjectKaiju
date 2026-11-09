--!strict
-- [순수] 탄도: 방향 검증·정규화, 퍼짐 표본, 총구 위치, 거리 감쇠, 부위 배율, 펠릿 피해(4단계 combat-logic). 계약: docs/stages/stage-4.md §3.2.
-- 벡터는 { x, y, z } 순수 테이블. 난수는 주입한다(rand: () -> number, [0, 1) 균등) — 서버는 Random 객체, 시험은 시드 고정 Rng 또는 고정 수열.
-- 사양 연결: "서버가 총구 위치에서 방향에 서버 난수 산탄(무기별 퍼짐, 이동·연사 보정)을 더해 쏜다" "데미지 = 기본 피해 × 거리 감쇠 × 부위 배율 × 펠릿".
--
-- 좌표 규약(Roblox 오른손 좌표계): 앞 = 조준 방향 dir, 오른쪽 = normalize(cross(dir, 세계 위(0,1,0))), 위 = cross(오른쪽, dir). dir 이 거의 수직(|dir.y| >= 1 - 1e-6)이면
--   오른쪽 = (1, 0, 0) 을 쓴다. muzzleOrigin(eye, dir, offset) = eye + 오른쪽 × offset[1] + 위 × offset[2] + dir × offset[3].
--   (예: dir = (0, 0, -1) 북쪽을 보면 오른쪽 = (+1, 0, 0).)
-- sampleCone(dir, spreadDeg, u1, u2): 원뿔 안 균등 표본. 각도 = radians(spreadDeg) × sqrt(u1), 방위 = 2π × u2 로 dir 을 기울인다(결과는 단위 벡터, spreadDeg 0 이면 dir 그대로).
-- pelletDirections: 펠릿마다 rand() 를 **u1, u2 순서로 두 번씩** 부른다(시험이 고정 수열로 결과를 고정한다). pellets 가 1 이어도 같은 규칙.
-- 감쇠: distance <= FalloffStart → 1, >= FalloffEnd → MinDamageRatio, 사이는 선형 보간. FalloffEnd <= FalloffStart 이면 error(설정 실수).
-- 부위: Config.Combat.PartGroups[부위 이름] 의 그룹 → PartMultiplier. 표에 없거나 partName 이 nil 이면 DefaultPartGroup(몸통). 머리 판정 = 그룹이 "Head".
-- pelletDamage = Damage × falloff(거리) × partMultiplier(부위). 결과는 0 이상 유한(비정상 입력은 0).

local Ballistics = {}

export type Vec3 = { x: number, y: number, z: number }

export type CombatCfg = {
	DirectionLengthTolerance: number,
	MaxRange: number,
	MovingSpeedThreshold: number,
	DefaultPartGroup: string,
	PartMultiplier: { [string]: number },
	PartGroups: { [string]: string },
}

export type WeaponCfg = {
	Damage: number,
	Pellets: number,
	Range: number,
	Spread: number,
	MovingSpreadAdd: number,
	MaxSpread: number,
	FalloffStart: number,
	FalloffEnd: number,
	MinDamageRatio: number,
	MuzzleOffset: { number },
}

-- 숫자이고 NaN·±무한대가 아닌가
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isVec3(v: any): boolean
	return type(v) == "table" and isFinite(v.x) and isFinite(v.y) and isFinite(v.z)
end

-- "거의 수직" 판정 한계(|dir.y| >= 1 - 이 값): 오른쪽 벡터가 0 에 가까워지는 특이점을 피하는 기하 상수(게임플레이 수치 아님)
local VERTICAL_EPSILON = 1e-6

-- 조준 방향 기준 (오른쪽, 위). dir 은 단위 벡터. 머리말의 좌표 규약.
local function basis(dir: Vec3): (Vec3, Vec3)
	local right: Vec3
	if math.abs(dir.y) >= 1 - VERTICAL_EPSILON then
		right = { x = 1, y = 0, z = 0 }
	else
		-- cross(dir, (0,1,0)) = (-dir.z, 0, dir.x)
		local length = math.sqrt(dir.z * dir.z + dir.x * dir.x)
		right = { x = -dir.z / length, y = 0, z = dir.x / length }
	end
	-- 위 = cross(오른쪽, dir)
	local up: Vec3 = {
		x = right.y * dir.z - right.z * dir.y,
		y = right.z * dir.x - right.x * dir.z,
		z = right.x * dir.y - right.y * dir.x,
	}
	return right, up
end

-- 방향 검증: 세 성분이 유한하고 길이가 1 ± tolerance 안이면 (true, 정규화한 단위 벡터), 아니면 (false, nil).
function Ballistics.validDirection(dir: Vec3, tolerance: number): (boolean, Vec3?)
	if not isVec3(dir) then
		return false, nil
	end
	local tol = tolerance
	if not isFinite(tol) or tol < 0 then
		tol = 0
	end
	local length = math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z)
	if length ~= length or length == math.huge or math.abs(length - 1) > tol then
		return false, nil
	end
	local unit = Ballistics.normalize(dir)
	if unit == nil then
		return false, nil
	end
	return true, unit
end

-- 정규화. 길이가 0 이거나 성분이 유한하지 않으면 nil.
function Ballistics.normalize(v: Vec3): Vec3?
	if not isVec3(v) then
		return nil
	end
	local length = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
	if length <= 0 or length == math.huge then
		return nil
	end
	return { x = v.x / length, y = v.y / length, z = v.z / length }
end

-- 현재 퍼짐(도) = min(MaxSpread, Spread + (moving 이면 MovingSpreadAdd) + bloom). bloom 은 WeaponRules.currentBloom 의 값(비정상·음수는 0).
function Ballistics.currentSpread(cfg: WeaponCfg, bloom: number, moving: boolean): number
	local extra = if isFinite(bloom) and bloom > 0 then bloom else 0
	local spread = cfg.Spread + (if moving then cfg.MovingSpreadAdd else 0) + extra
	return math.min(cfg.MaxSpread, spread)
end

-- 수평 속도(studs/초)가 Config.Combat.MovingSpeedThreshold 보다 크면 "이동 중".
function Ballistics.isMoving(combat: CombatCfg, horizontalSpeed: number): boolean
	return isFinite(horizontalSpeed) and horizontalSpeed > combat.MovingSpeedThreshold
end

-- 원뿔 표본(위 머리말). u1, u2 ∈ [0, 1).
function Ballistics.sampleCone(dir: Vec3, spreadDeg: number, u1: number, u2: number): Vec3
	local unit = Ballistics.normalize(dir)
	if unit == nil or not isFinite(spreadDeg) or spreadDeg <= 0 then
		return dir
	end
	local angle = math.rad(spreadDeg) * math.sqrt(math.clamp(u1, 0, 1))
	local azimuth = 2 * math.pi * u2
	local right, up = basis(unit)
	local sideCos = math.sin(angle) * math.cos(azimuth)
	local sideSin = math.sin(angle) * math.sin(azimuth)
	local forward = math.cos(angle)
	local result: Vec3 = {
		x = unit.x * forward + right.x * sideCos + up.x * sideSin,
		y = unit.y * forward + right.y * sideCos + up.y * sideSin,
		z = unit.z * forward + right.z * sideCos + up.z * sideSin,
	}
	return Ballistics.normalize(result) or unit
end

-- 펠릿 수만큼 방향을 만든다(펠릿마다 rand() 두 번: u1, u2 순서). pellets 는 1 이상의 정수여야 한다(설정 실수는 error).
function Ballistics.pelletDirections(dir: Vec3, spreadDeg: number, pellets: number, rand: () -> number): { Vec3 }
	if not isFinite(pellets) or pellets < 1 or pellets ~= math.floor(pellets) then
		error("Ballistics.pelletDirections: pellets 는 1 이상의 정수여야 한다")
	end
	local directions: { Vec3 } = {}
	for _ = 1, pellets do
		local u1 = rand()
		local u2 = rand()
		table.insert(directions, Ballistics.sampleCone(dir, spreadDeg, u1, u2))
	end
	return directions
end

-- 총구 위치(위 머리말). offset = { 오른쪽, 위, 앞 }. dir 은 단위 벡터. 서버는 자기가 아는 눈 위치(eye)만 쓴다(클라이언트가 보낸 원점은 없다).
function Ballistics.muzzleOrigin(eye: Vec3, dir: Vec3, offset: { number }): Vec3
	local sideOffset, upOffset, forwardOffset = offset[1], offset[2], offset[3]
	if not isFinite(sideOffset) or not isFinite(upOffset) or not isFinite(forwardOffset) then
		error("Ballistics.muzzleOrigin: offset 은 { 오른쪽, 위, 앞 } 세 개의 유한한 수여야 한다")
	end
	local right, up = basis(dir)
	return {
		x = eye.x + right.x * sideOffset + up.x * upOffset + dir.x * forwardOffset,
		y = eye.y + right.y * sideOffset + up.y * upOffset + dir.y * forwardOffset,
		z = eye.z + right.z * sideOffset + up.z * upOffset + dir.z * forwardOffset,
	}
end

-- 이 무기의 실제 사거리 = min(Range, Config.Combat.MaxRange).
function Ballistics.effectiveRange(cfg: WeaponCfg, combat: CombatCfg): number
	return math.min(cfg.Range, combat.MaxRange)
end

-- 거리 감쇠 비율(위 머리말).
function Ballistics.falloff(cfg: WeaponCfg, distance: number): number
	if cfg.FalloffEnd <= cfg.FalloffStart then
		error("Ballistics.falloff: FalloffEnd 는 FalloffStart 보다 커야 한다")
	end
	if distance ~= distance then
		return cfg.MinDamageRatio
	end
	if distance <= cfg.FalloffStart then
		return 1
	end
	if distance >= cfg.FalloffEnd then
		return cfg.MinDamageRatio
	end
	local t = (distance - cfg.FalloffStart) / (cfg.FalloffEnd - cfg.FalloffStart)
	return 1 + (cfg.MinDamageRatio - 1) * t
end

-- 부위 이름 → 그룹("Head" | "Torso" | "Limb" | 설정이 정한 다른 그룹). 모르면 DefaultPartGroup.
function Ballistics.partGroup(combat: CombatCfg, partName: string?): string
	if partName == nil then
		return combat.DefaultPartGroup
	end
	return combat.PartGroups[partName] or combat.DefaultPartGroup
end

-- 부위 배율. 그룹이 PartMultiplier 에 없으면 1.
function Ballistics.partMultiplier(combat: CombatCfg, partName: string?): number
	return combat.PartMultiplier[Ballistics.partGroup(combat, partName)] or 1
end

-- 머리 판정(그룹 == "Head").
function Ballistics.isHead(combat: CombatCfg, partName: string?): boolean
	return Ballistics.partGroup(combat, partName) == "Head"
end

-- 펠릿 하나의 피해 = Damage × falloff × partMultiplier. 거리가 비정상이면 0, 결과는 항상 0 이상 유한.
function Ballistics.pelletDamage(cfg: WeaponCfg, combat: CombatCfg, distance: number, partName: string?): number
	if not isFinite(distance) then
		return 0
	end
	local damage = cfg.Damage * Ballistics.falloff(cfg, distance) * Ballistics.partMultiplier(combat, partName)
	if not isFinite(damage) or damage < 0 then
		return 0
	end
	return damage
end

return Ballistics
