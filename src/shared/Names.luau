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
	-- (포인트·해금·업그레이드는 Attribute 로 복제하지 않는다: 다른 플레이어에게도 보인다. 2a단계 D-035)
	Attr = {
		Faction = "Faction", -- Player, Character: 현재 진영(string). 진영 미선택이면 Player 에는 설정되지 않는다(nil)
		SpawnPhase = "SpawnPhase", -- Player: 스폰 단계(string, Logic/SpawnFlow.Phase 값). 서버만 설정, 클라이언트는 읽기만
		SpawnAt = "SpawnAt", -- Player: 스폰 가능 시각(number, workspace:GetServerTimeNow() 기준). 대기 중이 아니면 0
		OwnerUserId = "OwnerUserId", -- 플레이어 소유 Instance(차량·건설물 등)의 소유자 UserId(number). 10단계 파밍 정리가 사용
		ClanId = "ClanId", -- Player: 활성 클랜 ID(string, 현재 진영의 슬롯 클랜 — 검증된 것만). 없으면 설정되지 않는다(nil). 서버만 설정(2b, 공개 정보)
		ClanName = "ClanName", -- Player: 활성 클랜 이름(string, 필터 통과본). ClanId 와 함께 설정·삭제된다(2b, 공개 정보)
		MapReady = "MapReady", -- Workspace: 맵 생성이 끝났고 스폰 공급자가 등록되었는가(boolean). 3b 가 서버 시작 시 설정(준비 완료 게이트)
		MapPlanHash = "MapPlanHash", -- Workspace: 사용한 맵 계획의 Hash(string, 3a MapPlan). 3b 가 설정
		BuildingId = "BuildingId", -- 맵 건물 인스턴스: 계획의 Building.Id(string). 9단계 manifest 의 건물 이름과 연결(3b 가 설정)
		BaseId = "BaseId", -- 기지 구조물·패드 인스턴스: 계획의 Base.Id(string). 8단계가 기지별 HP·방공을 묶는 키(3b 가 설정)
		PadId = "PadId", -- 기지 패드 인스턴스: 계획의 패드 Id(string)(3b 가 설정)
		MapProgress = "MapProgress", -- Workspace: 맵 생성 진행률(number 0~1). 서버가 Config.MapBuild.Run.ProgressPublishInterval 이상 간격으로 갱신, 클라이언트는 읽기만(3b)
		MapFailed = "MapFailed", -- Workspace: 맵 생성이 실패한 단계 이름(string: "Plan"|"Terrain"|"Instances"|"Timeout"|"Finish"). 성공이면 설정되지 않는다(nil). 이때 임시 패드가 유지된다(3b)
		StructureId = "StructureId", -- 기지 구조물 인스턴스: 계획의 Structure.Id("<BaseId>/<이름>", string). 8단계가 구조물 HP 를 이 키로 묶는다(3b 가 설정)
	},

	-- CollectionService 태그
	Tag = {
		Farmed = "Farmed", -- 파밍으로 얻은 아이템/차량/부품. 진영 전환·사망 시 10단계가 정리한다(docs/stages/stage-1.md §8)
		MapBuilding = "MapBuilding", -- 맵 건물(도시 건물·집) 인스턴스(3b 가 부여, 9단계 파괴 대상 수집용)
		BaseStructure = "BaseStructure", -- 기지 구조물 인스턴스(3b 가 부여, 8단계 HP 합계·9단계 파괴 대상 수집용)
		BasePad = "BasePad", -- 기지 패드·함선 소환 표식·방공 자리 인스턴스(3b 가 부여, 6·7·8단계 수집용)
	},

	-- 리모트 이름(Net.event / Net.func 에 사용). "영역.동작" 형식.
	Remote = {
		FactionSelect = "Faction.Select", -- RemoteFunction, 클라이언트→서버: 진영 선택/전환 요청
		FactionGetState = "Faction.GetState", -- RemoteFunction, 클라이언트→서버: 인원 집계 초기 상태 조회
		FactionCountsChanged = "Faction.CountsChanged", -- RemoteEvent, 서버→모든 클라이언트: 인원 집계 방송
		ShopPurchase = "Shop.Purchase", -- RemoteFunction, 클라이언트→서버: 상품 구매 요청 (itemId) → (ok, code)
		ShopUpgrade = "Shop.Upgrade", -- RemoteFunction, 클라이언트→서버: 괴수 업그레이드 요청 (monsterId, upgradeId) → (ok, code)
		DataGetProfile = "Data.GetProfile", -- RemoteFunction, 클라이언트→서버: 내 프로필 보기(ClientView) 조회. 로드 전이면 nil
		DataProfileChanged = "Data.ProfileChanged", -- RemoteEvent, 서버→해당 본인 클라이언트만: 프로필 보기 갱신(ClientView)
		ClanGetState = "Clan.GetState", -- RemoteFunction, 클라이언트→서버: 내 클랜 상태(ClanState) 조회. 로드 전이면 nil
		ClanStateChanged = "Clan.StateChanged", -- RemoteEvent, 서버→해당 본인 클라이언트만: 클랜 상태 갱신(ClanState, Seq)
		ClanCreate = "Clan.Create", -- RemoteFunction, 클라이언트→서버: (faction, name) → (ok, code)
		ClanJoin = "Clan.Join", -- RemoteFunction, 클라이언트→서버: (faction, clanId) → (ok, code)
		ClanJoinByName = "Clan.JoinByName", -- RemoteFunction, 클라이언트→서버: (faction, name) → (ok, code)
		ClanLeave = "Clan.Leave", -- RemoteFunction, 클라이언트→서버: (faction) → (ok, code)
		ClanDelete = "Clan.Delete", -- RemoteFunction, 클라이언트→서버: (faction) → (ok, code). 클랜장만
		ClanAddChannel = "Clan.AddChannel", -- RemoteFunction, 클라이언트→서버: (faction, name) → (ok, code)
		ClanRemoveChannel = "Clan.RemoveChannel", -- RemoteFunction, 클라이언트→서버: (faction, channelId) → (ok, code)
	},

	-- Workspace 등에 만드는 폴더 이름
	Folder = {
		SpawnPads = "SpawnPads", -- Workspace: 임시 스폰 패드(SpawnService 가 생성)
		Map = "Map", -- Workspace: 맵 루트 폴더(3b). 아래 폴더들이 이 안에 생긴다
		MapBuildings = "Buildings", -- Workspace.Map: 도시 건물·집(3b)
		MapRoads = "Roads", -- Workspace.Map: 도로 조각·다리(3b)
		MapTrees = "Trees", -- Workspace.Map: 나무(3b)
		MapBases = "Bases", -- Workspace.Map: 기지 구조물·패드(기지마다 하위 폴더, 3b)
	},

	-- 상품 ID(2a단계 D-034). 후속 단계의 Assets/Data/소환 게이트가 이 문자열을 그대로 쓴다. Data/Unlocks 섹션의 키와 같아야 한다
	-- (tests/unit/data/stage2a_consistency.spec 가 검사). 괴수 ID 는 임시 ID 만(기존 작품 이름 금지).
	Item = {
		Bio_Land_T1 = "Bio_Land_T1", -- 괴수 생물형 육지 Tier1 (기본 해금)
		Bio_Sea_T1 = "Bio_Sea_T1", -- 괴수 생물형 바다 Tier1 (기본 해금)
		Bio_Air_T1 = "Bio_Air_T1", -- 괴수 생물형 항공 Tier1 (기본 해금)
		NonBio_Land_T1 = "NonBio_Land_T1", -- 괴수 비생물형 육지 Tier1 (포인트 구매)
		NonBio_Sea_T1 = "NonBio_Sea_T1", -- 괴수 비생물형 바다 Tier1 (포인트 구매)
		NonBio_Air_T1 = "NonBio_Air_T1", -- 괴수 비생물형 항공 Tier1 (포인트 구매)
		Mil_Tank_T1 = "Mil_Tank_T1", -- 군: 전차
		Mil_Fighter_T1 = "Mil_Fighter_T1", -- 군: 전투기
		Mil_Heli_T1 = "Mil_Heli_T1", -- 군: 헬리콥터
		Mil_MissileLauncher_T1 = "Mil_MissileLauncher_T1", -- 군: 미사일 발사기
		Mil_Destroyer_T1 = "Mil_Destroyer_T1", -- 군: 구축함
		Mil_Battleship_T1 = "Mil_Battleship_T1", -- 군: 전함
		Mil_Carrier_T1 = "Mil_Carrier_T1", -- 군: 항공모함
		Civ_Vehicle_1 = "Civ_Vehicle_1", -- 민간 차량(임시 2종) 1
		Civ_Vehicle_2 = "Civ_Vehicle_2", -- 민간 차량(임시 2종) 2
		Mod_Health = "Mod_Health", -- 개조 부품: 체력 증가
		Mod_Speed = "Mod_Speed", -- 개조 부품: 속도 증가
		Mod_WeaponMount = "Mod_WeaponMount", -- 개조 부품: 차량 위 무기 거치
		Mod_Reflector = "Mod_Reflector", -- 개조 부품: 반사판
		Mod_Camo = "Mod_Camo", -- 개조 부품: 위장막
	},

	-- 괴수 업그레이드 3종의 식별자(종류·최대 레벨·비용 곡선은 Config.Shop.Upgrades)
	Upgrade = {
		MaxHealth = "MaxHealth", -- 최대 체력
		DetectionRange = "DetectionRange", -- 감지 범위
		Regen = "Regen", -- 재생력
	},
}
