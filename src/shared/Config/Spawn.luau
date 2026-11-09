--!strict
-- [Config 섹션: Spawn] 스폰 관련 수치. 지도(3단계)와 기지(3·8단계)·괴수(5단계)가 생기기 전까지의 임시 스폰 설정.
-- 3단계 이후에는 SpawnService.registerSpawnProvider 로 진영별 스폰 위치를 대체한다(패드는 공급자가 없을 때의 기본값).

return {
	-- 부활 대기자(Joining/Switching/Dead)를 확인하는 간격. 스폰 지연의 최대 오차이기도 하다.
	PollInterval = 0.25, -- 임시값 (초)

	-- 임시 스폰 패드 중심 월드 좌표 {x, y, z} (studs). 진영 키는 Names.Faction.
	-- 지도가 없어서 바닥이 없으므로 패드가 곧 바닥이다(패드 크기는 Assets/Spawn.luau).
	-- 3b: 맵 생성이 Terrain 뒤에 실패하면(Instances·Finish 실패, 워치독) 임시 패드가 남은 채 지형이 이미 있다. 그때 패드와 스폰 캐릭터가 지형 속에
	-- 묻히지 않게 패드 윗면을 지면 윗면(Config.Map.GroundY = 20) 이상으로 둔다: 중심 y = GroundY + 패드 두께(2)/2 = 21 → 아랫면이 지면에 닿는다.
	-- (Config 섹션은 require 금지라 숫자로 적는다. GroundY·패드 두께를 바꾸면 같이 고칠 것 — stage1_consistency 스펙이 어긋나면 알려 준다.)
	Pads = {
		Monster = { -100, 21, 0 }, -- 임시값
		Military = { 0, 21, 0 }, -- 임시값
		Civilian = { 100, 21, 0 }, -- 임시값
	},

	-- 패드 윗면에서 캐릭터를 띄우는 높이 (studs). 바닥에 끼지 않게 약간 위에서 떨어뜨린다.
	SpawnHeightOffset = 5, -- 임시값

	-- 패드 중심에서 흩어지는 반경 (studs). 같은 자리에 겹쳐 스폰하지 않게 한다.
	ScatterRadius = 20, -- 임시값

	-- Player:RequestStreamAroundAsync 대기 한도(초). 스트리밍 켜짐 상태에서 스폰 지점 주변을 먼저 불러온다.
	StreamTimeout = 3, -- 임시값
}
