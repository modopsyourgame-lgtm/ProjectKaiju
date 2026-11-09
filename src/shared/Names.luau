--!strict
-- [순수 데이터] 서버/클라이언트가 같이 쓰는 이름 상수. 문자열 오타를 막으려고 한 곳에 모은다.
-- 새 이름은 해당 섹션에 추가한다. 같은 섹션 안에서 값이 중복되면 tests/unit/names.spec 가 실패한다.

return {
	-- 진영 식별자. Config/Logic 의 표 키와 같은 문자열을 쓴다.
	Faction = {
		Monster = "Monster",
		Military = "Military",
		Civilian = "Civilian",
	},

	-- Player / Character / Instance 에 설정하는 Attribute 이름
	Attr = {
		Faction = "Faction", -- Player, Character: 현재 진영(string). 진영 미선택이면 Player 에는 설정되지 않는다(nil)
		SpawnPhase = "SpawnPhase", -- Player: 스폰 단계(string, Logic/SpawnFlow.Phase 값). 서버만 설정, 클라이언트는 읽기만
		SpawnAt = "SpawnAt", -- Player: 스폰 가능 시각(number, workspace:GetServerTimeNow() 기준). 대기 중이 아니면 0
		OwnerUserId = "OwnerUserId", -- 플레이어 소유 Instance(차량·건설물 등)의 소유자 UserId(number). 10단계 파밍 정리가 사용
	},

	-- CollectionService 태그
	Tag = {
		Farmed = "Farmed", -- 파밍으로 얻은 아이템/차량/부품. 진영 전환·사망 시 10단계가 정리한다(docs/stages/stage-1.md §8)
	},

	-- 리모트 이름(Net.event / Net.func 에 사용). "영역.동작" 형식.
	Remote = {
		FactionSelect = "Faction.Select", -- RemoteFunction, 클라이언트→서버: 진영 선택/전환 요청
		FactionGetState = "Faction.GetState", -- RemoteFunction, 클라이언트→서버: 인원 집계 초기 상태 조회
		FactionCountsChanged = "Faction.CountsChanged", -- RemoteEvent, 서버→모든 클라이언트: 인원 집계 방송
	},

	-- Workspace 등에 만드는 폴더 이름
	Folder = {
		SpawnPads = "SpawnPads", -- Workspace: 임시 스폰 패드(SpawnService 가 생성)
	},
}
