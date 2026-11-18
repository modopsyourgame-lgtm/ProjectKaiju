--!strict
-- [Data 레지스트리: MapKinds] 맵 계획(3a단계)의 식별자와 구조적 사실. 수치는 두지 않고 Config.Map 을 참조한다.
-- 계획 데이터 형식과 이 표의 의미: docs/stages/stage-3a.md §3. 새 종류를 늘릴 때는 여기 + Assets/Map.luau + Config.Map 을 같이 고친다.

return {
	-- 항행 마스크(Terrain.Water.Class)의 바이트 값. 숫자는 저장 형식의 일부라서 바꾸면 Config.Map.Version 을 올린다.
	WaterClass = {
		Land = 0, -- 육지(항행 불가)
		Sea = 1, -- 바다(항상 항행 가능)
		RiverNavigable = 2, -- 폭 >= Config.Map.NavMinWidth 인 강(항행 가능)
		RiverNarrow = 3, -- 폭이 기준 미만인 강(항행 불가)
	},

	-- 건물 종류. Asset = Assets/Map.luau 의 에셋 ID. Urban = 도시 건물인가(House 는 마을 집).
	BuildingKinds = {
		CityLow = { Asset = "MapBuilding_CityLow", Urban = true },
		CityMid = { Asset = "MapBuilding_CityMid", Urban = true },
		CityHigh = { Asset = "MapBuilding_CityHigh", Urban = true },
		House = { Asset = "MapBuilding_House", Urban = false },
	},
	-- 도시 건물 종류의 선택 순서(가중치 표의 순서, 결정성)
	UrbanKindOrder = { "CityLow", "CityMid", "CityHigh" },

	-- 도로 선분 종류와 에셋. Arterial = 노드 사이 간선(RoadNetwork), CityStreet = 도시 격자 거리, TownStreet = 마을 거리.
	RoadKinds = {
		Arterial = { Asset = "MapRoad_Segment" },
		CityStreet = { Asset = "MapRoad_Segment" },
		TownStreet = { Asset = "MapRoad_Segment" },
	},
	BridgeAsset = "MapRoad_Bridge",
	PierAsset = "MapRoad_Pier", -- 교각(D-380): 단순한 사각 콘크리트 기둥
	TreeAsset = "MapTree",

	-- 도로 노드 종류: Hub = 도시 허브, Town = 마을 입구, Gate = 기지 정문
	NodeKinds = { "Hub", "Town", "Gate" },

	-- 기지 종류(Config.Map.BaseKinds 의 키)
	BaseKinds = { "Ground", "Air", "Naval" },

	-- 기지 구조물 종류 → 에셋 ID (회색 박스 플레이스홀더)
	StructureKinds = {
		Hq = { Asset = "MapBase_Hq" },
		Barracks = { Asset = "MapBase_Barracks" },
		Garage = { Asset = "MapBase_Garage" },
		Depot = { Asset = "MapBase_Depot" },
		Hangar = { Asset = "MapBase_Hangar" },
		Tower = { Asset = "MapBase_Tower" },
		Runway = { Asset = "MapBase_Runway" },
		Pier = { Asset = "MapBase_Pier" },
	},

	-- 패드 종류 → 에셋 ID. Soldier = 군인 스폰, Ground/Air = 차량·항공기 소환, Ship = 함선 소환 지점(바다 위 표식), AntiAir = 방공 포탑 자리(8단계)
	PadKinds = {
		Soldier = { Asset = "MapPad_Soldier" },
		Ground = { Asset = "MapPad_Ground" },
		Air = { Asset = "MapPad_Air" },
		Ship = { Asset = "MapPad_Ship" },
		AntiAir = { Asset = "MapPad_AntiAir" },
	},

	-- 스폰 계획의 점 표면: 3b 가 높이를 정할 때 쓴다(Land/Road = 지면, Sea = 수면)
	SpawnSurfaces = { "Land", "Road", "Sea" },
}
