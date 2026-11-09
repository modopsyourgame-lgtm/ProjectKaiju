--!strict
-- [Config 섹션: Points] 포인트 적립 규칙 수치. 순수 규칙은 Logic/Points, 지급 창구는 PointsService (docs/stages/stage-2a.md §3).
-- 포인트는 계정당 하나(진영별로 나누지 않음), 정수, 0 ~ MaxBalance. 진영 키는 Names.Faction.
-- 적립 대상은 RelationService.isEnemy 가 true 인 쌍(괴수↔인간)이다. 인간↔인간은 NonEnemyMultiplier(기본 0)로만 켠다(D-008 확정).

return {
	MaxBalance = 1000000000, -- 임시값 (포인트): 잔액 상한. NaN·음수·무한대는 잔액에 들어갈 수 없고 상한을 넘으면 잘라 낸다

	-- 괴수가 인간을 처치하면 받는 고정 포인트(공격자 진영별). 괴수는 데미지로는 포인트를 받지 않는다.
	KillReward = {
		Monster = 100, -- 임시값 (포인트/처치)
		Military = 0, -- 임시값: 군인이 누군가를 처치해도 처치 보상은 없다(데미지 보상만)
		Civilian = 0, -- 임시값
	},

	-- 적에게 준 유효 데미지 1당 포인트(공격자 진영별). 유효 데미지 = 남은 체력을 넘는 과잉분을 뺀 값(4·5단계가 넘긴다).
	DamageRate = {
		Monster = 0, -- 임시값: 괴수는 인간 처치로만 번다
		Military = 0.05, -- 임시값 (포인트/데미지)
		Civilian = 0.05, -- 임시값 (포인트/데미지)
	},

	-- "적이 아닌 인간끼리"(군인↔민간인, 군인↔군인, 민간인↔민간인) 배율. 0 이면 포인트 없음(부계정 포인트 농사 방지, D-008).
	NonEnemyMultiplier = 0, -- 임시값 (0 = 끔, 1 = 적과 같은 비율)

	-- 한 번의 award 호출에 반영하는 유효 데미지 상한(버그·악용으로 큰 값이 들어와도 잔액이 폭주하지 않게)
	MaxDamagePerAward = 100000, -- 임시값 (데미지)
}
