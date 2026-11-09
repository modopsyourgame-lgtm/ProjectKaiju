--!strict
-- [Config 섹션: Faction] 진영 인원 상한, 부활·전환 대기 시간. 모든 값은 임시값이며 플레이 테스트하며 조정한다.
-- 서버 최대 인원은 Config.Game.MaxPlayers 를 쓴다(여기에 중복해서 두지 않는다).
-- 군대·민간인 상한 = floor((Game.MaxPlayers - MonsterCap) / 인간 진영 수) — 계산은 Logic/FactionRules.caps (D-010).

return {
	MonsterCap = 10, -- 임시값 (명): 괴수 진영 상한

	-- 사양: "괴수와 인간 모두 부활 쿨타임 15초". 사망 시각 + RespawnCooldown 에 부활한다.
	RespawnCooldown = 15, -- 임시값 (초)

	-- 사양: "전환 대기 시간은 Config, 임시 15초". RespawnCooldown 과 값이 같아도 반드시 별개 키로 둔다.
	SwitchDelay = 15, -- 임시값 (초): 진영 전환 후 새 진영으로 스폰하기까지

	-- 최초 진영 선택 후 스폰까지 대기(사양: 최초 선택은 즉시 스폰이므로 0)
	FirstSpawnDelay = 0, -- 임시값 (초)

	-- 캐릭터 생성에 실패했을 때 다시 시도하기까지의 간격
	SpawnRetryDelay = 1, -- 임시값 (초)

	-- 인원 집계를 모든 클라이언트에 방송할 때 변경을 모아서 보내는 최소 간격(접속 폭주 시 트래픽 완화)
	CountsBroadcastInterval = 0.2, -- 임시값 (초)
}
