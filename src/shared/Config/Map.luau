--!strict
-- [Config 섹션: Map] 맵 계획(3a단계)의 모든 수치. 계약: docs/stages/stage-3a.md, 결정: docs/DECISIONS.md D-054~D-064.
-- 규칙: 순수 데이터만. 좌표는 0~1 정규화(X=서→동, Z=북→남)이고 "고정값(사양)" 표시는 사양이 정한 좌표/개수, 나머지는 임시값(조정 대상)이다.
-- 길이 단위는 studs. 폭·크기·반경은 studs 이고 좌표(X, Z)만 정규화다. 월드 변환은 Logic/MapSpace.
-- 패키지별 조정 가능 구역: geo = 앞쪽(Seed~Rivers·Sea·Nav), layout = Cities·Towns·Forest·Bases·BaseKinds·Spawn, roads = Roads, plan = Budget·Preview.

return {
	-- 계획 형식 버전. 계획 테이블 모양(stage-3a §3)을 바꾸면 올린다(구조적 상수).
	Version = 1, -- 고정값(계획 형식 버전)

	-- 모든 무작위의 뿌리 시드(정수). 같은 시드 = 같은 계획, 다른 시드 = 다른 계획. 스트림 파생은 Logic/MapStreams.
	Seed = 7340517, -- 임시값

	-- 맵 한 변(studs). 맵 중심이 월드 원점이다.
	Size = 10000, -- 임시값(사양: 한 변 10000 studs 임시)

	-- 지면(평평) 윗면 높이와 수면 낙차. 수면 Y = GroundY - WaterDrop. 지형 기복은 이번 단계에 없다(D-054).
	GroundY = 20, -- 임시값
	WaterDrop = 4, -- 임시값 (3b: 지형 복셀 한 변 4 의 배수 — GroundY·WaterY 가 복셀 경계에 맞아야 수면 점유율 처리가 필요 없다. 3 에서 4 로 바꿈, D-070)

	-- 래스터(항행 마스크·바닥 깊이 격자). 셀 중심 표본으로 분류한다. BedStep = 바닥 깊이 바이트 1 의 studs.
	Raster = {
		CellSize = 20, -- 임시값
		BedStep = 0.5, -- 임시값
	},

	-- 해안선: 동쪽이 바다. 제어점은 z 오름차순(정규화). x=0.77 로 내려오다 z>0.85 에서 동쪽 x=0.98 로 휘어진다.
	-- SeaDepth = 바다 최대 깊이, ShoreRampWidth = 해안에서 최대 깊이에 이르는 거리.
	Coast = {
		Points = {
			{ X = 0.77, Z = 0.0 }, -- 고정값(사양): 해안선 x≈0.77
			{ X = 0.77, Z = 0.85 }, -- 고정값(사양): z>0.85 부터 동쪽으로 휜다
			{ X = 0.8, Z = 0.87 }, -- 임시값
			{ X = 0.86, Z = 0.89 }, -- 임시값
			{ X = 0.93, Z = 0.91 }, -- 임시값
			{ X = 0.98, Z = 0.93 }, -- 고정값(사양): 남쪽 해안 x≈0.98
			{ X = 0.98, Z = 1.0 }, -- 고정값(사양)
		},
		SeaDepth = 60, -- 임시값 (studs)
		ShoreRampWidth = 200, -- 임시값 (studs)
	},

	-- 강: 중심선 제어점(정규화 X, Z)과 그 지점의 폭 Width(studs). 폭은 제어점 사이를 선형 보간한다.
	-- 하류(동쪽)가 가장 넓고 상류로 갈수록 좁다. 하구 폭 1100 = 0.11 * Size (z 0.39~0.50 전체). 지류는 좁다(기본 항행 불가).
	-- 이름(키)순이 아니라 Order 순서로 만든다(결정성). 깊이 = clamp(폭 * DepthPerWidth, MinDepth, MaxDepth), 둑 쪽으로 포물선으로 얕아진다.
	Rivers = {
		Order = { "Main", "Tributary" },
		DepthPerWidth = 0.12, -- 임시값
		MinDepth = 6, -- 임시값 (studs)
		MaxDepth = 60, -- 임시값 (studs)
		Main = {
			Kind = "Main",
			Points = {
				{ X = 0.02, Z = 0.08, Width = 40 }, -- 고정값(사양): 시작 좌표 / 폭은 임시값
				{ X = 0.12, Z = 0.18, Width = 70 }, -- 임시값
				{ X = 0.22, Z = 0.28, Width = 110 }, -- 임시값
				{ X = 0.3, Z = 0.35, Width = 160 }, -- 임시값
				{ X = 0.37, Z = 0.39, Width = 220 }, -- 고정값(사양): 남동 끝 좌표 / 폭은 임시값
				{ X = 0.45, Z = 0.41, Width = 330 }, -- 임시값
				{ X = 0.55, Z = 0.43, Width = 500 }, -- 임시값
				{ X = 0.66, Z = 0.445, Width = 800 }, -- 임시값
				{ X = 0.77, Z = 0.445, Width = 1100 }, -- 고정값(사양): 하구(바다 접점) z 0.39~0.50 = 폭 0.11 * Size
			},
		},
		-- 남쪽 지류: 본류 합류점에서 시작해 (0.35,0.45) 근처를 지나 (0.38,0.70) 까지. 합류점은 사양에 없는 임시 결정(D-056).
		Tributary = {
			Kind = "Tributary",
			Points = {
				{ X = 0.37, Z = 0.4, Width = 60 }, -- 임시값: 본류 합류점
				{ X = 0.35, Z = 0.45, Width = 50 }, -- 고정값(사양): 지류가 (0.35,0.45) 근처를 지난다 / 폭은 임시값
				{ X = 0.355, Z = 0.55, Width = 45 }, -- 임시값
				{ X = 0.365, Z = 0.63, Width = 40 }, -- 임시값
				{ X = 0.38, Z = 0.7, Width = 40 }, -- 고정값(사양): 지류 끝 좌표 / 폭은 임시값
			},
		},
	},

	-- 항행 기준 폭(studs). 이 폭 이상인 강 지점만 함선·바다형 괴수가 항행한다. 바다는 항상 항행 가능, 육지는 불가.
	NavMinWidth = 250, -- 임시값

	-- 다리 한 개의 최대 길이(studs). 도로망이 강을 건널 때의 상한(RoadNetwork).
	MaxBridgeLength = 420, -- 임시값

	-- 대도시: 사양의 사각형 4개(정규화). 같은 City 의 구역들. 겹치는 영역은 Zones 앞쪽 구역이 차지한다.
	Cities = {
		Zones = {
			{ Id = "City1North", City = "City1", X0 = 0.23, Z0 = 0.21, X1 = 0.77, Z1 = 0.39 }, -- 고정값(사양): 강 북쪽
			{ Id = "City1South", City = "City1", X0 = 0.37, Z0 = 0.5, X1 = 0.77, Z1 = 0.63 }, -- 고정값(사양): 강 남쪽
			{ Id = "City1West", City = "City1", X0 = 0.18, Z0 = 0.33, X1 = 0.27, Z1 = 0.6 }, -- 고정값(사양): 지류 서쪽
			{ Id = "City2", City = "City2", X0 = 0.04, Z0 = 0.73, X1 = 0.32, Z1 = 0.97 }, -- 고정값(사양): 대도시2
		},
		-- 격자 블록(도로 중심선 간격)과 도로 폭, 블록 안 부지(Lot) 설정.
		BlockSize = 200, -- 임시값
		RoadWidth = 24, -- 임시값
		LotsPerAxisMin = 2, -- 임시값
		LotsPerAxisMax = 3, -- 임시값
		LotMargin = 6, -- 임시값: 건물과 부지 가장자리(또는 도로 가장자리) 사이 여유
		LotFillChance = 0.9, -- 임시값: 부지에 건물을 지을 확률
		RoadClearance = 6, -- 임시값: 간선도로·다리 가장자리와 건물 사이 최소 간격
		-- 중심에서 가까운 정도(구역 사각형 기준 0~1)로 나눈 고리: 이 값 미만이면 코어, 다음 값 미만이면 중간, 그 밖은 가장자리.
		CoreRing = 0.3, -- 임시값
		MidRing = 0.65, -- 임시값
		-- 층 높이(studs)와 종류별 층수·한 변 길이 범위·고리별 선택 가중치. 전부 직육면체 플레이스홀더(디자인 추측 없음).
		FloorHeight = 12, -- 임시값
		Kinds = {
			CityLow = {
				-- 임시값
				FloorsMin = 2,
				FloorsMax = 4,
				SideMin = 24,
				SideMax = 44,
				CoreWeight = 15,
				MidWeight = 40,
				EdgeWeight = 80,
			}, -- 임시값
			CityMid = {
				-- 임시값
				FloorsMin = 5,
				FloorsMax = 10,
				SideMin = 30,
				SideMax = 54,
				CoreWeight = 45,
				MidWeight = 45,
				EdgeWeight = 18,
			}, -- 임시값
			CityHigh = {
				-- 임시값
				FloorsMin = 12,
				FloorsMax = 30,
				SideMin = 40,
				SideMax = 70,
				CoreWeight = 40,
				MidWeight = 15,
				EdgeWeight = 2,
			}, -- 임시값
		},
		-- 도시 허브(간선도로 연결점): 구역 중심에서 가장 가까운, 육지인 격자 교차점. 탐색 반경.
		HubSearchRadius = 1200, -- 임시값
	},

	-- 작은 마을. 숲 영역에 포아송 원판 방식으로 놓는다. 집 = Kind House 건물. 마을 거리(Street) 양옆에 두 줄로 선다.
	Towns = {
		Count = 15, -- 고정값(사양): 15곳 안팎
		CountMin = 13, -- 임시값(검증 허용 범위: 13~17)
		CountMax = 17, -- 임시값
		HousesMin = 5, -- 고정값(사양): 집 5~15채
		HousesMax = 15, -- 고정값(사양)
		MinSpacing = 700, -- 임시값: 마을 중심 사이 최소 간격
		CityBuffer = 250, -- 임시값: 도시 구역 사각형과의 최소 간격(마을 반경 포함)
		BaseBuffer = 450, -- 임시값: 군사기지와의 최소 간격
		WaterBuffer = 200, -- 임시값: 바다·강과의 최소 간격
		EdgeMargin = 300, -- 임시값: 맵 가장자리와의 최소 간격
		PoissonTries = 40, -- 임시값: 후보 점 시도 횟수 상한(자리가 없으면 Count 보다 적게 놓일 수 있다)
		SpareCandidates = 4, -- 임시값: 예비 마을 후보 수. 집이 막혀 빠지는 마을 자리를 예비 후보로 채워 Count 곳을 맞춘다(MapPlan)
		StreetWidth = 14, -- 임시값
		HouseSpacing = 26, -- 임시값: 같은 줄 집 중심 간격
		HouseOffset = 20, -- 임시값: 거리 중심선에서 집 중심까지
		StreetPad = 20, -- 임시값: 거리 양 끝 여유
		HouseSideMin = 10, -- 임시값
		HouseSideMax = 16, -- 임시값
		HouseFloorsMin = 1, -- 임시값
		HouseFloorsMax = 2, -- 임시값
		HouseFloorHeight = 10, -- 임시값
	},

	-- 숲: 도시·마을·기지·도로·물이 아닌 육지. 나무는 회색 원기둥 군집. MaxTrees 는 서버 메모리 상한(반드시 지킨다).
	Forest = {
		ClusterCount = 440, -- 임시값
		TreesPerClusterMin = 8, -- 임시값
		TreesPerClusterMax = 18, -- 임시값
		ClusterRadius = 120, -- 임시값
		MaxAttemptsPerTree = 6, -- 임시값
		HeightMin = 14, -- 임시값 (studs)
		HeightMax = 28, -- 임시값
		DiameterMin = 3, -- 임시값
		DiameterMax = 6, -- 임시값
		CityBuffer = 40, -- 임시값: 도시 구역·건물과의 간격
		TownBuffer = 60, -- 임시값: 마을 반경 밖 간격
		BaseBuffer = 60, -- 임시값
		RoadBuffer = 20, -- 임시값: 도로 가장자리와의 간격
		WaterBuffer = 30, -- 임시값
		MaxTrees = 8000, -- 임시값
	},

	-- 도로망: 노드(도시 허브·마을 입구·기지 정문)를 잇는 연결 그래프. 격자 위 결정적 A*.
	-- 바다는 불가, 강은 다리로만(MaxBridgeLength 이하), 폭 WideRiverWidth 이상인 강 셀은 건너지 않는다(하류 회피).
	Roads = {
		CellSize = 100, -- 임시값: 경로 탐색 격자
		ArterialWidth = 20, -- 임시값
		BridgeWidth = 20, -- 임시값
		NeighborLinks = 5, -- 임시값: 노드마다 후보로 시도하는 가까운 노드 수
		ExtraLinks = 6, -- 임시값: 연결된 뒤 추가로 놓는 순환(우회) 도로 수 상한
		LandCost = 1, -- 임시값
		RiverCost = 8, -- 임시값: 다리 셀 비용 배율(다리는 되도록 짧게)
		WideRiverWidth = 400, -- 임시값: 이 폭 이상인 강 셀은 건너지 않는다
	},

	-- 군사기지 5곳(임시 배치). 종류별 구조물은 BaseKinds. GateSide = 정문이 있는 변(N/S/E/W, 도로가 올 방향).
	Bases = {
		{ Id = "BaseNorth", Kind = "Ground", X = 0.55, Z = 0.07, Yaw = 0, GateSide = "S" }, -- 고정값(사양): 북부
		{ Id = "BaseNorthwest", Kind = "Ground", X = 0.08, Z = 0.45, Yaw = 0, GateSide = "E" }, -- 고정값(사양): 북서
		{ Id = "BaseSouthwest", Kind = "Ground", X = 0.42, Z = 0.8, Yaw = 0, GateSide = "N" }, -- 고정값(사양): 남서
		{ Id = "BaseAir", Kind = "Air", X = 0.6, Z = 0.93, Yaw = 0, GateSide = "N" }, -- 고정값(사양): 남부 공군기지·활주로
		{ Id = "BaseNaval", Kind = "Naval", X = 0.74, Z = 0.72, Yaw = 0, GateSide = "N" }, -- 고정값(사양): 해군기지(해안 부두)
	},

	-- 종류별 기지 템플릿. 모든 오프셋은 기지 로컬 좌표(X=기지 오른쪽(동), Z=기지 아래(남), Yaw=0 기준)이고 단위 studs.
	-- Structure: Id 는 기지 안에서 유일, Kind ∈ Data/MapKinds.StructureKinds, W×D×H 크기, Hp = 최대 HP(8단계 반파 판정 합계).
	BaseKinds = {
		Ground = {
			Footprint = { W = 420, D = 360 }, -- 임시값
			GateOutset = 20, -- 임시값: 정문 점이 사각형 변 바깥으로 나가는 거리
			Structures = {
				{ Id = "Hq", Kind = "Hq", X = 0, Z = 0, W = 40, D = 40, H = 16, Hp = 4000 }, -- 임시값
				{ Id = "BarracksA", Kind = "Barracks", X = -110, Z = -80, W = 50, D = 24, H = 10, Hp = 2000 }, -- 임시값
				{ Id = "BarracksB", Kind = "Barracks", X = 110, Z = -80, W = 50, D = 24, H = 10, Hp = 2000 }, -- 임시값
				{ Id = "Garage", Kind = "Garage", X = -110, Z = 70, W = 60, D = 36, H = 12, Hp = 2500 }, -- 임시값
				{ Id = "Depot", Kind = "Depot", X = 110, Z = 70, W = 44, D = 36, H = 12, Hp = 1800 }, -- 임시값
			},
			PadSize = { W = 20, D = 20 }, -- 임시값
			SoldierPads = { { X = -40, Z = 110 }, { X = 0, Z = 110 }, { X = 40, Z = 110 }, { X = 80, Z = 110 } }, -- 임시값
			SummonPads = {
				-- 임시값
				{ Kind = "Ground", X = -170, Z = 20 },
				{ Kind = "Ground", X = -170, Z = 70 },
				{ Kind = "Ground", X = 170, Z = 20 },
			}, -- 임시값
			AntiAirSlots = {
				-- 임시값
				{ X = -190, Z = -150 },
				{ X = 190, Z = -150 },
				{ X = -190, Z = 150 },
				{ X = 190, Z = 150 },
			}, -- 임시값
		},
		Air = {
			Footprint = { W = 1300, D = 420 }, -- 임시값
			GateOutset = 20, -- 임시값
			Structures = {
				{ Id = "Runway", Kind = "Runway", X = 0, Z = 120, W = 1200, D = 60, H = 2, Hp = 3000 }, -- 임시값: 활주로(긴 박스)
				{ Id = "HangarA", Kind = "Hangar", X = -250, Z = -120, W = 120, D = 60, H = 24, Hp = 3500 }, -- 임시값
				{ Id = "HangarB", Kind = "Hangar", X = 250, Z = -120, W = 120, D = 60, H = 24, Hp = 3500 }, -- 임시값
				{ Id = "Tower", Kind = "Tower", X = 0, Z = -120, W = 24, D = 24, H = 40, Hp = 2500 }, -- 임시값
				{ Id = "Hq", Kind = "Hq", X = -520, Z = -100, W = 40, D = 40, H = 16, Hp = 4000 }, -- 임시값
				{ Id = "Depot", Kind = "Depot", X = 520, Z = -100, W = 44, D = 36, H = 12, Hp = 1800 }, -- 임시값
			},
			PadSize = { W = 40, D = 40 }, -- 임시값
			SoldierPads = { { X = -100, Z = -60 }, { X = -60, Z = -60 }, { X = 60, Z = -60 }, { X = 100, Z = -60 } }, -- 임시값
			SummonPads = {
				-- 임시값
				{ Kind = "Air", X = -150, Z = 40 },
				{ Kind = "Air", X = -50, Z = 40 },
				{ Kind = "Air", X = 50, Z = 40 },
				{ Kind = "Air", X = 150, Z = 40 },
				{ Kind = "Ground", X = -430, Z = -40 },
				{ Kind = "Ground", X = 430, Z = -40 },
			}, -- 임시값
			AntiAirSlots = {
				-- 임시값
				{ X = -600, Z = -180 },
				{ X = 600, Z = -180 },
				{ X = -600, Z = 180 },
				{ X = 600, Z = 180 },
				{ X = 0, Z = -190 },
				{ X = 0, Z = 190 },
			}, -- 임시값
		},
		Naval = {
			Footprint = { W = 420, D = 360 }, -- 임시값
			GateOutset = 20, -- 임시값
			Structures = {
				{ Id = "Hq", Kind = "Hq", X = -60, Z = 0, W = 40, D = 40, H = 16, Hp = 4000 }, -- 임시값
				{ Id = "Barracks", Kind = "Barracks", X = -120, Z = -90, W = 50, D = 24, H = 10, Hp = 2000 }, -- 임시값
				{ Id = "Depot", Kind = "Depot", X = -120, Z = 90, W = 44, D = 36, H = 12, Hp = 1800 }, -- 임시값
				{ Id = "Garage", Kind = "Garage", X = 40, Z = -100, W = 60, D = 36, H = 12, Hp = 2500 }, -- 임시값
			},
			-- 부두: 기지 오른쪽(동)으로 뻗어 해안을 넘어 바다로 들어간다. 길이는 BaseLayout 이 해안까지 거리에서 계산한다:
			-- 시작 X = PierStartX, 끝 = 해안 + PierOvershoot. 함선 소환 지점 = 부두 끝 기준 ShipSpawnOffsets(로컬).
			Pier = { Width = 28, StartX = 150, Overshoot = 150, Height = 2, Hp = 2500 }, -- 임시값
			ShipSpawnOffsets = { { X = 140, Z = -90 }, { X = 140, Z = 0 }, { X = 140, Z = 90 } }, -- 임시값
			PadSize = { W = 20, D = 20 }, -- 임시값
			SoldierPads = { { X = -60, Z = 110 }, { X = -20, Z = 110 }, { X = 20, Z = 110 }, { X = 60, Z = 110 } }, -- 임시값
			SummonPads = { { Kind = "Ground", X = -170, Z = 20 }, { Kind = "Ground", X = -170, Z = 70 } }, -- 임시값
			AntiAirSlots = {
				-- 임시값
				{ X = -190, Z = -150 },
				{ X = -190, Z = 150 },
				{ X = 100, Z = -150 },
				{ X = 100, Z = 150 },
			}, -- 임시값
		},
	},

	-- 스폰 계획(사양에 없어 정한 것, D-063). 군대 = 기지 스폰 패드 라운드로빈, 민간인 = 도시·마을 거리 위 안전 지점,
	-- 괴수 = 임시로 숲 외곽(사람이 사는 곳에서 먼 육지)·바다 지점(5단계가 서식지 규칙으로 대체).
	Spawn = {
		CivilianPointsPerZone = 14, -- 임시값
		CivilianPointsPerTown = 3, -- 임시값
		MonsterLandPoints = 12, -- 임시값
		MonsterSeaPoints = 8, -- 임시값
		MonsterMinHumanDistance = 700, -- 임시값: 육지 괴수 지점이 도시·마을·기지에서 떨어진 최소 거리
		MonsterSeaShoreDistance = 400, -- 임시값: 바다 괴수 지점이 해안에서 떨어진 최소 거리
		MaxVehicleSpawns = 160, -- 임시값: 차량 기본 스폰 지점 총 상한
		VehicleSpacing = 220, -- 임시값: 도시 거리에서 차량 지점 간 최소 간격
		VehiclesPerTown = 2, -- 임시값
		VehicleSideOffset = 3, -- 임시값: 도로 중심선에서 가장자리 쪽으로 더 나간 거리(도로 반폭 + 이 값). 건물·집과 겹치지 않도록 도로 가장자리 여유(LotMargin 6, 집 간격) 안쪽으로 잡는다
	},

	-- 예산·상한(계획 통계로 보고하고 MapPlan.validate 가 검사한다).
	Budget = {
		MaxBuildings = 6000, -- 임시값: 도시 건물 + 집
		MaxEstimatedParts = 500000, -- 임시값: 예상 파트 수 = Σ 층수 × (ceil(둘레 / PieceWidth) + 1)
		PieceWidth = 8, -- 임시값: 9단계 조각 격자 벽 구간 폭 가정
		MaxRoadSegments = 5000, -- 임시값
		MaxBridges = 40, -- 임시값
		MaxBuildSeconds = 20, -- 임시값: Lune 스펙이 검사하는 계획 생성 시간 상한(초)
		YieldEvery = 200, -- 임시값: ctx.Step() 호출 N 번마다 opts.Yield 한 번
	},

	-- PNG 미리보기(tools/map). 1픽셀 = StudsPerPixel studs. 색은 {r, g, b} 0~255. 범례는 docs/map/README.md.
	Preview = {
		StudsPerPixel = 10, -- 임시값
		Colors = {
			Land = { 196, 190, 160 }, -- 임시값
			Sea = { 40, 90, 160 }, -- 임시값
			RiverNavigable = { 60, 130, 210 }, -- 임시값: 항행 가능한 강
			RiverNarrow = { 120, 190, 230 }, -- 임시값: 항행 불가한 강
			Forest = { 80, 130, 70 }, -- 임시값
			CityZone = { 150, 150, 150 }, -- 임시값
			Building = { 90, 90, 90 }, -- 임시값
			Town = { 220, 140, 60 }, -- 임시값
			Road = { 60, 60, 60 }, -- 임시값
			Bridge = { 230, 230, 80 }, -- 임시값
			BaseGround = { 200, 50, 50 }, -- 임시값
			BaseAir = { 160, 60, 200 }, -- 임시값
			BaseNaval = { 40, 170, 170 }, -- 임시값
		},
	},
}
