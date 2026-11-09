--!strict
-- [순수] 피아 판정. 표(Config.Relation.Matrix)는 인자로 받는다. 계약: docs/stages/stage-1.md §3.2
-- 표 칸의 의미(CanDamage / ClanProtected / IsEnemy)는 Config/Relation.luau 머리말 참고.
-- 알 수 없는 진영·nil(진영 미선택)은 항상 "데미지 없음 / 적 아님" 으로 안전하게 처리한다.

local Relation = {}

export type Entry = { CanDamage: boolean, ClanProtected: boolean, IsEnemy: boolean }
export type Matrix = { [string]: { [string]: Entry } }

-- 표 칸이 가져야 하는 boolean 필드(validate 가 이 순서로 검사한다)
local ENTRY_FIELDS = { "CanDamage", "ClanProtected", "IsEnemy" }

-- 표에서 한 칸을 찾는다. 공격자나 피해자 진영이 nil 이거나 표에 없으면 nil
function Relation.entry(matrix: Matrix, attackerFaction: string?, victimFaction: string?): Entry?
	if attackerFaction == nil or victimFaction == nil then
		return nil
	end
	local row = matrix[attackerFaction]
	if type(row) ~= "table" then
		return nil
	end
	local cell = row[victimFaction]
	if type(cell) ~= "table" then
		return nil
	end
	return cell
end

-- 데미지 가능 여부 = 칸이 있고 CanDamage 이고, (ClanProtected 이면 sameClan 이 아닐 것)
-- 칸 필드는 boolean 이 "true" 일 때만 참으로 본다(표가 망가져도 데미지를 열어 주지 않는 쪽으로 기운다).
function Relation.canDamage(
	matrix: Matrix,
	attackerFaction: string?,
	victimFaction: string?,
	sameClan: boolean
): boolean
	local cell = Relation.entry(matrix, attackerFaction, victimFaction)
	if cell == nil or cell.CanDamage ~= true then
		return false
	end
	if cell.ClanProtected == true and sameClan then
		return false
	end
	return true
end

-- 적 관계 여부(칸이 있고 IsEnemy). 클랜과 무관 — 포인트·감지·적 표시의 기준이며 공격 가능 여부와 별개다.
function Relation.isEnemy(matrix: Matrix, attackerFaction: string?, victimFaction: string?): boolean
	local cell = Relation.entry(matrix, attackerFaction, victimFaction)
	return cell ~= nil and cell.IsEnemy == true
end

-- validate 의 실패 결과(false, 한국어 이유)를 만든다
local function invalid(format: string, ...: any): (boolean, string?)
	return false, string.format(format, ...)
end

-- 표가 올바른지 검사: registry.List 의 모든 (공격자, 피해자) 쌍에 칸이 있고, 세 필드가 모두 boolean 이어야 한다.
-- 올바르면 true, 아니면 false 와 이유(한국어 문자열: 어느 칸·필드인지 포함)
function Relation.validate(registry: { List: { string } }, matrix: any): (boolean, string?)
	if type(matrix) ~= "table" then
		return invalid("피아 표가 테이블이 아니다(실제 타입: %s)", type(matrix))
	end
	for _, attacker in registry.List do
		local row = matrix[attacker]
		if type(row) ~= "table" then
			return invalid("피아 표에 공격자 진영 '%s' 의 행이 없다", attacker)
		end
		for _, victim in registry.List do
			local cell = row[victim]
			if type(cell) ~= "table" then
				return invalid("피아 표에 칸 [%s][%s](공격자 → 피해자)이 없다", attacker, victim)
			end
			for _, field in ENTRY_FIELDS do
				local value = cell[field]
				if type(value) ~= "boolean" then
					return invalid(
						"피아 표 칸 [%s][%s].%s 는 boolean 이어야 한다(실제 타입: %s)",
						attacker,
						victim,
						field,
						type(value)
					)
				end
			end
		end
	end
	return true, nil
end

return Relation
