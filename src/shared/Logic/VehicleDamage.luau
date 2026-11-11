--!strict
-- [순수] 차량 내구도·피해 규칙(6a단계 vehicle-logic). 계약: docs/stages/stage-6a.md §3.4, 결정 D-134·D-135. CombatService 의 차량 분기와 VehicleService 가 쓴다.
-- 사양: 서버 권한(피해는 CombatService.applyDamage 만), 피아 판정은 4단계 규칙(RelationService)이 한다 — 이 모듈은 "누구를 피해자 플레이어로 볼지", "종류별 배율", "내구도 적용", "파괴 시 탑승자 처리 계획"만 안다.
-- 이 모듈은 Roblox 를 모른다. vcfg = Config.Vehicle(섹션 전체). 입력을 바꾸지 않고, 외부 값(피해량·내구도)이 유한하지 않으면 0 으로 안전하게 처리한다. 설정 오류는 error.

local VehicleDamage = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 피아 판정에 쓸 "피해자 플레이어" 고르기(D-134): 운전자가 있으면 운전자, 없으면 소유자, 둘 다 없으면 None(진영만으로 판정).
-- 반환 (종류, UserId?): 종류 = "Driver" | "Owner" | "None".
function VehicleDamage.relationTarget(driverUserId: number?, ownerUserId: number?): (string, number?)
	if driverUserId ~= nil then
		return "Driver", driverUserId
	end
	if ownerUserId ~= nil then
		return "Owner", ownerUserId
	end
	return "None", nil
end

-- 종류별 피해 배율 = vcfg.DamageMultiplier[kind]. 종류가 문자열이 아니거나 표에 없거나 값이 음수·유한하지 않으면 0.
function VehicleDamage.multiplier(vcfg: any, kind: any): number
	local table_: any = if type(vcfg) == "table" then vcfg.DamageMultiplier else nil
	if type(table_) ~= "table" then
		error("VehicleDamage.multiplier: vcfg.DamageMultiplier 표가 없다", 2)
	end
	if type(kind) ~= "string" then
		return 0
	end
	local value = table_[kind]
	if not isFinite(value) or value < 0 then
		return 0
	end
	return value
end

-- 차량 ID가 있으면 총기 피해에 해당 차량의 장갑 배율을 적용한다. 등록되지 않은 차량이나 장갑 등급은 총기 피해 0.
-- 결과는 항상 0 이상 유한(아니면 0).
function VehicleDamage.finalAmount(
	vcfg: any,
	sanitizedAmount: number,
	kind: any,
	versus: number,
	vehicleId: string?
): number
	if not isFinite(sanitizedAmount) or not isFinite(versus) then
		return 0
	end
	local result = sanitizedAmount * VehicleDamage.multiplier(vcfg, kind) * versus
	if kind == "Bullet" and vehicleId ~= nil then
		local stats = vcfg.Stats[vehicleId]
		local armor = if stats ~= nil then vcfg.BulletArmorMultiplier[stats.ArmorClass] else nil
		if not isFinite(armor) or armor < 0 then
			return 0
		end
		result *= armor
	end
	if not isFinite(result) or result < 0 then
		return 0
	end
	return result
end

-- 내구도 적용. health 를 [0, maxHealth] 로 자른 뒤 amount(0 이상 유한, 아니면 0)를 뺀다. 반환 { Health, Effective(실제로 깎인 양), Destroyed(이번에 0 이 되었는가 — 이미 0 이었으면 false) }.
-- health 가 이미 0 이하면 Effective = 0, Destroyed = false.
export type Applied = { Health: number, Effective: number, Destroyed: boolean }
function VehicleDamage.apply(maxHealth: number, health: number, amount: number): Applied
	local max = if isFinite(maxHealth) and maxHealth > 0 then maxHealth else 0
	local current = if isFinite(health) then math.clamp(health, 0, max) else 0
	local damage = if isFinite(amount) and amount > 0 then amount else 0
	if current <= 0 then
		return { Health = 0, Effective = 0, Destroyed = false }
	end
	local effective = math.min(damage, current)
	local remaining = current - effective
	return { Health = remaining, Effective = effective, Destroyed = remaining <= 0 }
end

-- (7b 추가, 계약: docs/stages/stage-7b.md §3.4·D-197) 내구도 회복(항모 수리). apply 와 대칭: health 를 [0, maxHealth] 로 자른 뒤 amount(0 초과 유한, 아니면 0)를 더하되 maxHealth 를 넘지 않는다.
--   반환 { Health(새 내구도), Healed(실제로 늘어난 양, 0 이상) }. health 가 이미 0 이하(파괴됨)면 되살리지 않는다: { Health = 0, Healed = 0 }. 이미 가득이면 Healed = 0. maxHealth 가 유한한 양수가 아니면 { Health = 0, Healed = 0 }.
--   외부 값(maxHealth·health·amount)이 유한하지 않으면 안전한 값으로 처리한다(오류 없음). 입력을 바꾸지 않는다. 파괴 판정은 하지 않는다(회복은 파괴를 만들지 않는다).
export type Healed = { Health: number, Healed: number }
function VehicleDamage.heal(maxHealth: number, health: number, amount: number): Healed
	if not isFinite(maxHealth) or maxHealth <= 0 then
		return { Health = 0, Healed = 0 }
	end
	if not isFinite(health) or health <= 0 then
		return { Health = 0, Healed = 0 } -- 파괴된 차량은 되살리지 않는다
	end
	local current = math.min(health, maxHealth)
	local gain = if isFinite(amount) and amount > 0 then amount else 0
	local healed = math.min(gain, maxHealth - current)
	return { Health = current + healed, Healed = healed }
end

-- 최대 내구도를 바꿀 때(10단계 체력 개조) 현재 내구도를 비율로 유지: newHealth = health / oldMax × newMax. health 가 0 이하면 0(되살리지 않는다), 살아 있으면 최소 1. 비정상 값은 0.
function VehicleDamage.rescaleHealth(oldMax: number, health: number, newMax: number): number
	if
		not (isFinite(oldMax) and isFinite(health) and isFinite(newMax))
		or oldMax <= 0
		or newMax <= 0
		or health <= 0
	then
		return 0
	end
	local ratio = math.min(health, oldMax) / oldMax
	return math.min(math.max(1, ratio * newMax), newMax)
end

-- 파괴될 때 탑승자 처리 계획. occupants = { { UserId, Role } }(운전자 먼저). fate = vcfg.Destroy.OccupantFate("Kill" | "Eject", 그 밖의 값은 error).
-- 반환 { { UserId, Action } } — 입력과 같은 순서·같은 길이, Action = fate 그대로("Kill" | "Eject"). 연결부가 Kill 이 거절(NotAllowed 등)되면 그 사람을 Eject 로 바꾼다.
export type Fate = { UserId: number, Action: string }
function VehicleDamage.destroyPlan(vcfg: any, occupants: { { UserId: number, Role: string } }): { Fate }
	local destroy: any = if type(vcfg) == "table" then vcfg.Destroy else nil
	local fate = if type(destroy) == "table" then destroy.OccupantFate else nil
	if fate ~= "Kill" and fate ~= "Eject" then
		error('VehicleDamage.destroyPlan: Destroy.OccupantFate 는 "Kill" 또는 "Eject" 여야 한다', 2)
	end
	local plan: { Fate } = {}
	for _, occupant in occupants do
		table.insert(plan, { UserId = occupant.UserId, Action = fate })
	end
	return plan
end

return VehicleDamage
