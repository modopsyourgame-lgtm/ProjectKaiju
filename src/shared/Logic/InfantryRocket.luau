--!strict
-- [순수] 휴대용 로켓 발사기(D-398, 사용자 C 요청 2단계)의 투사체 규칙. 결정 기록: docs/DECISIONS.md D-398, 탄도 규칙: docs/BALLISTICS.md.
-- 휴대 총기(권총~소총)는 즉시 명중(hitscan)이고, 휴대용 로켓 발사기는 Config.Weapons[무기].Projectile 표가 있어서 **투사체**로 쏜다. 이 모듈은 "투사체로 쏘는 휴대 무기"의 발사 정의를 만든다.
-- 서버(CombatService.onFire → ProjectileService.spawn)와 클라이언트(CombatController 의 로컬 탄)가 같은 입력으로 같은 함수(projectileSpec)를 불러 같은 궤적을 얻는다 → 서버 요청 = 로컬 표시 탄.
-- 벡터는 { x, y, z } 순수 테이블, 길이 studs·시간 초·속도 studs/초. 입력 표는 바꾸지 않는다. 비정상 외부 값(방향 등)은 오류 대신 nil, 설정 실수는 check 의 (false, 이유)로 돌려준다.
--
-- ■ isProjectile(cfg): cfg(Config.Weapons[무기]) 에 Projectile 표가 있는가(= 투사체로 쏘는 무기).
-- ■ range(cfg, combat): 실제 사거리 = min(cfg.Range, combat.MaxRange) (Logic/Ballistics.effectiveRange 와 같은 식).
-- ■ projectileSpec(cfg, combat, origin, dir, gravity) → Logic/Projectile.Spec 모양 표 | nil: Origin = origin, Velocity = dir 의 단위벡터 × Projectile.Speed, Gravity = gravity, Lifetime = Projectile.Lifetime,
--   MaxRange = range(cfg, combat), Explosion = { Radius = ExplosionRadius, FullRadius = ExplosionFullRadius, EdgeRatio = ExplosionEdgeRatio, Damage = cfg.Damage }. 피해량은 무기 설정 Damage 한 곳이다.
--   gravity 는 호출한 쪽이 탄도 규칙의 단 하나의 입구(Logic/BallisticRules.gravityFor — 직선 군은 설정과 상관없이 0)로 정해 넘긴다. dir 이 영벡터·비유한이면, 설정이 투사체가 아니거나 값이 비정상이면 nil.
-- ■ totalRounds(cfg): 한 번의 생에 쏠 수 있는 발수 = 탄창 + 예비 탄(WeaponRules.newSlot 이 채우는 값).
-- ■ hitsToKill(cfg, health): 폭발 전량 피해 반경 안에서 맞혔을 때 체력 health 를 0 으로 만드는 최소 발수 = ceil(health / Damage). health 가 비정상이면 nil.
-- ■ check(cfg, combat): 설정이 말이 되는가 → (true, nil) | (false, 이유). 속도·수명·피해 양수, 중력 0 이상, 수명 안에 사거리에 닿음(Speed × Lifetime >= range), 폭발 반경 Radius 양수·0 <= FullRadius <= Radius,
--   EdgeRatio 0~1, 탄창 1 이상의 정수, 예비 탄 0 이상의 정수.

local InfantryRocket = {}

export type Vec3 = { x: number, y: number, z: number }

export type Spec = {
	Origin: Vec3,
	Velocity: Vec3,
	Gravity: number,
	Lifetime: number,
	MaxRange: number,
	Explosion: { Radius: number, FullRadius: number, EdgeRatio: number, Damage: number },
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isPositive(value: any): boolean
	return isFinite(value) and value > 0
end

local function isVec3(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

function InfantryRocket.isProjectile(cfg: any): boolean
	return type(cfg) == "table" and type(cfg.Projectile) == "table"
end

function InfantryRocket.range(cfg: any, combat: any): number
	return math.min(cfg.Range, combat.MaxRange)
end

function InfantryRocket.projectileSpec(cfg: any, combat: any, origin: Vec3, dir: Vec3, gravity: number): Spec?
	if not InfantryRocket.isProjectile(cfg) or type(combat) ~= "table" or not isVec3(origin) or not isVec3(dir) then
		return nil
	end
	local length = math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z)
	if not (length > 0) or length == math.huge then
		return nil
	end
	local p = cfg.Projectile
	if
		not isPositive(p.Speed)
		or not isPositive(p.Lifetime)
		or not isFinite(gravity)
		or gravity < 0
		or not isPositive(cfg.Range)
		or not isPositive(combat.MaxRange)
		or not isPositive(cfg.Damage)
	then
		return nil
	end
	return {
		Origin = { x = origin.x, y = origin.y, z = origin.z },
		Velocity = { x = dir.x / length * p.Speed, y = dir.y / length * p.Speed, z = dir.z / length * p.Speed },
		Gravity = gravity,
		Lifetime = p.Lifetime,
		MaxRange = InfantryRocket.range(cfg, combat),
		Explosion = {
			Radius = p.ExplosionRadius,
			FullRadius = p.ExplosionFullRadius,
			EdgeRatio = p.ExplosionEdgeRatio,
			Damage = cfg.Damage,
		},
	}
end

function InfantryRocket.totalRounds(cfg: any): number
	return cfg.MagazineSize + cfg.ReserveAmmo
end

function InfantryRocket.hitsToKill(cfg: any, health: number): number?
	if not isPositive(health) or not isPositive(cfg.Damage) then
		return nil
	end
	return math.ceil(health / cfg.Damage)
end

function InfantryRocket.check(cfg: any, combat: any): (boolean, string?)
	if not InfantryRocket.isProjectile(cfg) then
		return false, "Projectile 표가 없다"
	end
	local p = cfg.Projectile
	if not isPositive(p.Speed) then
		return false, "Projectile.Speed 가 양수가 아니다"
	end
	if not isPositive(p.Lifetime) then
		return false, "Projectile.Lifetime 이 양수가 아니다"
	end
	if not isFinite(p.Gravity) or p.Gravity < 0 then
		return false, "Projectile.Gravity 가 0 이상의 유한한 수가 아니다"
	end
	if not isPositive(cfg.Damage) then
		return false, "Damage 가 양수가 아니다"
	end
	if p.Speed * p.Lifetime < InfantryRocket.range(cfg, combat) then
		return false, "수명 안에 사거리에 닿지 못한다(Speed × Lifetime < 사거리)"
	end
	if not isPositive(p.ExplosionRadius) or not isFinite(p.ExplosionFullRadius) or p.ExplosionFullRadius < 0 then
		return false, "폭발 반경이 올바르지 않다"
	end
	if p.ExplosionFullRadius > p.ExplosionRadius then
		return false, "전량 피해 반경이 폭발 반경보다 크다"
	end
	if not isFinite(p.ExplosionEdgeRatio) or p.ExplosionEdgeRatio < 0 or p.ExplosionEdgeRatio > 1 then
		return false, "가장자리 피해 비율이 0~1 이 아니다"
	end
	local magazine, reserve = cfg.MagazineSize, cfg.ReserveAmmo
	if not isFinite(magazine) or magazine < 1 or magazine ~= math.floor(magazine) then
		return false, "MagazineSize 가 1 이상의 정수가 아니다"
	end
	if not isFinite(reserve) or reserve < 0 or reserve ~= math.floor(reserve) then
		return false, "ReserveAmmo 가 0 이상의 정수가 아니다"
	end
	return true, nil
end

return InfantryRocket
