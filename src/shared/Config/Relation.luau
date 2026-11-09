--!strict
-- [Config 섹션: Relation] 피아 판정 표(진영 × 진영). 사양의 "피아 판정(Config 표로 둘 것)".
-- 판정 로직은 Logic/Relation.luau, Roblox 창구는 RelationService.
--
-- 행 = 공격자(attacker) 진영, 열 = 피해자(victim) 진영. 각 칸의 의미:
--   CanDamage     이 조합에서 데미지를 줄 수 있는가(false 면 항상 데미지 없음. 클랜과 무관)
--   ClanProtected true 면 "같은 클랜(sameClan)" 일 때 CanDamage 가 true 여도 데미지 없음
--   IsEnemy       "적" 관계인가(포인트 적립·괴수 감지 대상·적 표시의 기준). 공격 가능과 별개다.
--                 인간끼리는 공격은 가능하지만 적이 아니다(2단계 D-008: 인간↔인간 데미지 포인트는 기본 0).
-- 진영 키는 Names.Faction 과 같은 문자열이어야 한다(tests/unit/faction/stage1_consistency.spec 가 검사).
-- 불리언 값은 사양으로 정해진 것이다(수치가 아니므로 "임시값" 표시 대상 아님).

return {
	Matrix = {
		Monster = {
			Monster = { CanDamage = false, ClanProtected = false, IsEnemy = false }, -- 사양: 괴수↔괴수 항상 데미지 없음
			Military = { CanDamage = true, ClanProtected = false, IsEnemy = true }, -- 사양: 괴수↔인간 = 적
			Civilian = { CanDamage = true, ClanProtected = false, IsEnemy = true },
		},
		Military = {
			Monster = { CanDamage = true, ClanProtected = false, IsEnemy = true },
			Military = { CanDamage = true, ClanProtected = true, IsEnemy = false }, -- 사양: 인간끼리 공격 가능, 같은 클랜이면 없음
			Civilian = { CanDamage = true, ClanProtected = true, IsEnemy = false },
		},
		Civilian = {
			Monster = { CanDamage = true, ClanProtected = false, IsEnemy = true },
			Military = { CanDamage = true, ClanProtected = true, IsEnemy = false },
			Civilian = { CanDamage = true, ClanProtected = true, IsEnemy = false },
		},
	},
}
