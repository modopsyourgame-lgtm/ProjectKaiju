--!strict
-- [Config 섹션: MapBuild] 맵 생성의 Roblox 연결부(3b단계) 수치. 계약: docs/stages/stage-3b.md, 결정: docs/DECISIONS.md D-070~D-076.
-- 이 섹션은 "계획(Config.Map, 3a)을 Roblox 세계로 옮기는 방법"만 정한다. 맵의 모양·좌표는 Config.Map 이 정한다.
-- 길이 단위 studs, 시간 단위 초. 전부 임시값이다(Studio 에서 측정하며 조정). Terrain API 의 최대 영역 크기·처리 속도·yield 여부는
-- 공식 문서에 없어서(2026-11-10 확인) 모든 크기·배치 단위를 여기서 줄이고 늘릴 수 있게 했고, 단계별 소요 시간을 로그로 남긴다.

return {
	-- 실행 방식(MapService). 서버 시작 때 런타임 생성: 계획 → 지형 → 인스턴스 → 스폰 공급자 → 임시 패드 제거 → 준비 완료.
	Run = {
		SpawnGateKey = "Map", -- 스폰 게이트 열쇠 이름(SpawnService.holdSpawns/releaseSpawns). 식별자라서 수치가 아니다
		SliceBudgetSeconds = 0.008, -- 임시값: 한 번에 연속으로 일하는 시간. 넘기면 task.wait() 로 양보(한 프레임 약 0.016초의 절반)
		ProgressPublishInterval = 0.5, -- 임시값: Workspace Attr.MapProgress 를 갱신하는 최소 간격(복제 부하 제한)
		TimeoutSeconds = 900, -- 임시값: 이 시간 안에 못 끝내면 실패로 보고 게이트를 연다(Terrain 호출이 멈추는 경우의 안전장치)
		ValidatePlan = false, -- 임시값(불리언): true 면 MapPlan.build 에 Validate 를 켠다(불변식 위반 시 error — 느리다, 시드·설정을 바꿀 때만)
		SkipTerrainIfHashMatches = true, -- 임시값(불리언, D-407: false → true): true 면 Workspace Attr.MapPlanHash 가 이번 계획 Hash 와 같고 Attr.TerrainBakeKey 가 이번 열쇠(계획 Hash + 지형 설정)와 같고 Terrain 이 비어 있지 않을 때 지형 단계를 건너뛴다(scripts/bake_map 으로 미리 구운 장소 파일). 구운 지형이 없거나 맞지 않으면 예전처럼 실시간으로 만든다(대비 경로, 약 2분)
		LogPhaseTimes = true, -- 임시값(불리언): 단계별 소요 시간·연산 수·파트 수를 [Kaiju][Map] 로그로 남긴다(13단계 성능 보고의 입력)
	},

	-- 진행률 가중치(MapProgress). 합계 1. 각 단계 안에서는 완료 수/전체 수로 선형.
	Progress = {
		Weights = {
			Plan = 0.2, -- 임시값: MapKit + MapPlan.build
			Terrain = 0.45, -- 임시값: TerrainPlan + Terrain 쓰기
			Instances = 0.3, -- 임시값: MapBuildPlan + 인스턴스 생성
			Finish = 0.05, -- 임시값: 공급자 등록·패드 제거·준비 완료
		},
	},

	-- 지형(Logic/TerrainPlan). 복셀 = 4 studs 정육면체(엔진 고정). 지면 윗면 GroundY 와 수면 WaterY 는 VoxelSize 의 배수여야 한다
	-- (아니면 TerrainPlan 이 어느 Config.Map 키를 고칠지 알려 주며 error — 부분 점유 수면 처리를 피하려는 결정, D-071).
	Terrain = {
		VoxelSize = 4, -- 고정값(엔진): Terrain 복셀 한 변(studs). 4 이외 값은 지원하지 않는다
		ClearBeforeBuild = true, -- 임시값(불리언): 시작할 때 Terrain:Clear() (멱등. false 면 기존 지형 위에 덮어쓴다)
		LandThickness = 80, -- 임시값: 지면 아래로 채우는 두께. GroundY - 이 값이 지형 바닥. Rivers.MaxDepth·Coast.SeaDepth + 2 × VoxelSize 이상이어야 한다
		BlockTile = 512, -- 임시값: 지도를 나누는 최상위 타일 한 변. 균일한 타일은 FillBlock 1~2개로 끝낸다(VoxelSize 의 배수)
		MaxBlockSize = 512, -- 임시값: FillBlock 한 번의 한 변 상한(문서에 한계가 없어 보수적으로). BlockTile 이하여야 한다
		ChunkColumns = 32, -- 임시값: 경계 타일을 쪼개는 마지막 단위 = 복셀 열 ChunkColumns × ChunkColumns(= 128 studs). 여기까지 쪼갠 뒤에도 균일하지 않으면 WriteVoxels
		ClassifyMargin = 8, -- 임시값: 타일이 "전부 육지/전부 깊은 바다"인지 판정할 때 더하는 안전 여유(studs)
		LandMaterial = "Grass", -- 임시값: 육지 재질(Enum.Material 항목 이름). 색은 바꾸지 않는다(SetMaterialColor 쓰지 않음)
		BedMaterial = "Sand", -- 임시값: 바다·강 바닥 재질(Enum.Material 항목 이름)
		DeepSeaBedMaterial = "Basalt", -- 임시값(D-408, Enum.Material 항목 이름): 심해(Config.Map.Coast.DeepSea.X 이상)의 바다 바닥 층 재질 — 어두운 암석. 로블록스 물 색은 맵 전체에 하나뿐이라 구역별로 못 바꾸므로, 위에서 볼 때 심해가 짙어 보이게 바닥을 어둡게 깐다. 색은 바꾸지 않는다. 없으면(nil) 심해 바닥은 BedMaterial 그대로
		DeepSeaBlendWidth = 400, -- 임시값(D-408, studs, VoxelSize 의 배수, 0 보다 큼): 심해 시작 x 앞쪽으로 이 폭의 띠에서 어두운 바닥이 흩뿌려져 0 에서 100% 로 섞인다(얕은 바다 바닥과의 경계를 부드럽게)
		SnowLine = 240, -- 임시값(D-405, studs, GroundY 위 높이, VoxelSize 의 배수): 이 높이 이상의 육지 고체는 눈 재질이다(서쪽 산맥의 눈 덮인 봉우리). 숲 수목한계선(Config.Map.Forest.MaxHeight 230)보다 조금 위. 없으면 눈이 없다
		SnowMaterial = "Snow", -- 임시값: 눈 재질(Enum.Material 항목 이름). 색은 바꾸지 않는다
		BedThickness = 8, -- 임시값(D-377): 물 바닥 아래 Bed(모래) 층 두께. 그 아래는 Land 고체다(VoxelSize 의 배수). Voxels 연산이 깊은 고체 부분을 Block 으로 덜어 내는 데 쓴다
		MaxBandCells = 16, -- 임시값(D-377): 기복이 있는 육지 타일을 한 Voxels 연산으로 쓸 수 있는 세로 칸 수(밴드 높이 / VoxelSize). 넘으면 타일을 쪼갠다
		OpOverheadCells = 3000, -- 임시값(D-377): 타일을 한 번에 낼지 4등분할지 비교할 때 연산 하나의 비용을 이 칸 수로 환산한다(WriteVoxels·FillBlock 호출 오버헤드 가정)
		MaxOpCells = 400000, -- 임시값(D-377): Voxels 연산 하나의 칸 수 상한(밴드 타일). 넘으면 타일을 쪼갠다
		MaxOps = 16000, -- 임시값(D-405: 12000 → 16000, 새 맵 v3 연산 13,434 + 약 19% 여유. D-382: 8000 → 12000, 옛 15000 맵 연산 8657): 연산(Block + Voxels) 개수 상한. 넘으면 계획 생성이 error
		MaxVoxelCells = 88000000, -- 임시값(D-405: 5600만 → 8800만, 새 맵 v3 약 7381만 칸 + 약 19% 여유. D-382: 옛 15000 맵 약 4656만 칸 → 5600만. Studio 에서 생성 시간을 재서 조정한다): WriteVoxels 로 쓰는 복셀 칸 수 합계 상한. 넘으면 error
		VoxelChunkTimeWarnSeconds = 2, -- 임시값: WriteVoxels 한 번이 이보다 오래 걸리면 경고 로그(측정용)
		VoxelCostCells = 4096, -- 임시값: 진행률·시간 분할에서 Voxels 연산 하나의 비용 = 칸 수 / 이 값(Block 한 개 = 비용 1)
	},

	-- 인스턴스(Logic/MapBuildPlan → Services/MapBuilder). 맵 파트는 전부 Anchored. 건물·도로·나무는 이름표 없음(AssetSpec.ShowLabel = false).
	Parts = {
		RoadTopOffset = 0.3, -- 임시값: 도로 윗면 = GroundY + 도로 단면 높이 + 이 값(지형 윗면과의 z-파이팅 방지)
		PierEmbed = 2, -- 임시값 (studs, D-380): 교각이 물 바닥 아래로 박히는 깊이(Config.Map.Piers.Embed 와 같은 값을 쓴다)
		ProfileTolerance = 0.4, -- 임시값 (studs, D-377 2단계): 도로·다리 단면 정점을 이 높이 오차 안에서 직선으로 합쳐 파트 수를 줄인다
		BridgeTopOffset = 0.8, -- 임시값: 다리 윗면 = GroundY + 이 값(도로 끝과 겹치는 곳의 z-파이팅 방지로 도로보다 높게)
		RoadEndExtend = 0.5, -- 임시값: 도로 선분 양 끝을 폭 × 이 값 만큼 늘려 꺾이는 곳의 틈을 메운다(같은 색·같은 높이라 겹쳐도 보이지 않는다)
		MaxPartLength = 2000, -- 임시값: 파트 한 변 상한(studs). Roblox Part.Size 는 축마다 2048 로 잘리므로 여유를 두고, 도로 선분이 이보다 길면 같은 Yaw 의 조각으로 나눈다
		ShipMarkerRaise = 0.2, -- 임시값: 함선 소환 표식(MapPad_Ship) 밑면 = WaterY + 이 값
		TreeGroupSize = 500, -- 임시값: 나무를 묶는 정사각 격자 한 변(폴더 하나 = 한 칸). 군집 폴더 이름 "G<열>_<행>"
		MaxPartsPerSlice = 400, -- 임시값: 한 번의 시간 분할 조각에서 만드는 인스턴스 상한(시계와 별개의 안전 상한)
		CastShadowBuildings = true, -- 임시값(불리언)
		CastShadowRoads = false, -- 임시값(불리언): 얇은 도로 파트의 그림자는 비용만 든다
		CastShadowTrees = true, -- 임시값(불리언)
		CollideShipMarkers = false, -- 임시값(불리언): 바다 위 표식은 부딪히지 않는다(함선·캐릭터가 통과)
		CollidePads = true, -- 임시값(불리언): 군인·차량·항공기 패드와 방공 자리는 밟고 설 수 있다
	},

	-- 예산(스펙이 계획 결과로 검사). 총 파트 수 = 건물 + 도로·다리 + 나무 + 기지 구조물·패드.
	Budget = {
		MaxParts = 30000, -- 임시값(D-382: 20000 → 30000, 면적 2.25배): 맵 파트 총수 상한(기본 계획 약 9.4천: 건물 3451 + 도로 222 + 다리 5 + 나무 5661 + 기지 88)
		MaxFolders = 1500, -- 임시값: 폴더 수 상한
		MaxRecordsPerFolder = 8000, -- 임시값: 폴더 하나의 자식 수 상한
	},

	-- 스폰 높이·안전장치(Logic/SpawnRules). Land/Road 높이는 그 점의 지면 높이(높이 격자) + 기존 Config.Spawn.SpawnHeightOffset(= 5) 를 쓴다.
	Spawn = {
		SeaHeightOffset = 3, -- 임시값: Sea 점의 높이 = WaterY + 이 값(수면 위에서 떨어져 물에 들어간다)
		-- 임시값(D-377 2단계): 후보가 하나도 없을 때(그리고 공급자가 nil 을 돌려줄 수 없을 때)의 마지막 위치. 새 맵의 (0, 0) 은 내해(만)라서
		-- 서쪽 평지(남서 공군기지 북쪽 공터, 육지·물과 400 이상·건물 1900 이상·기지 영역 390 떨어짐, 높이 약 4 의 평탄한 곳)로 옮겼다. 시험이 육지·기지 밖·건물 밖을 지킨다.
		FallbackPosition = { X = -3700, Z = 1950 }, -- D-405: 새 맵(v3)의 서쪽 평지(강 C 서쪽 둑 가까운 평탄한 풀밭, 높이 약 7, 물 400·건물 800·도로 300·기지 500 이상 떨어짐). 옛 (-5000, 3300) 은 새 서쪽 산맥 기슭이다(시험이 육지·물과 200 이상·기지·건물·도로 밖을 지킨다). D-382: 맵 15000 에서 옛 (-3000, 2200)×1.5 = (-4500, 3300) 은 기지 정문 도로 위여서 서쪽으로 옮겼었다
		FallbackExtraHeight = 40, -- 임시값: 마지막 위치일 때 SpawnHeightOffset 에 더하는 높이(건물 위에 겹치지 않게)
	},
}
