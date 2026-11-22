--!strict
-- [Config 섹션: Map] 맵 계획(3a단계)의 모든 수치. 계약: docs/stages/stage-3a.md, 결정: docs/DECISIONS.md D-054~D-064.
-- 규칙: 순수 데이터만. 좌표는 0~1 정규화(X=서→동, Z=북→남)이고 "고정값(사양)" 표시는 사양이 정한 좌표/개수, 나머지는 임시값(조정 대상)이다.
-- 길이 단위는 studs. 폭·크기·반경은 studs 이고 좌표(X, Z)만 정규화다. 월드 변환은 Logic/MapSpace.
-- 패키지별 조정 가능 구역: geo = 앞쪽(Seed~Rivers·Sea·Nav), layout = Cities·Towns·Forest·Bases·BaseKinds·Spawn, roads = Roads, plan = Budget·Preview.

return {
	-- 계획 형식 버전. 계획 테이블 모양(stage-3a §3)을 바꾸면 올린다(구조적 상수).
	Version = 2, -- 고정값(계획 형식 버전). D-377 에서 1 → 2(해안선 South·Bay·Islands, 물길 5개, 도시 구역·기지·마을 몫)

	-- 모든 무작위의 뿌리 시드(정수). 같은 시드 = 같은 계획, 다른 시드 = 다른 계획. 스트림 파생은 Logic/MapStreams.
	Seed = 6, -- 임시값(D-382: 7340517 → 6. 맵을 15000 으로 키우자 옛 시드는 마을 하나가 서북 봉우리 비탈에 걸려 집 부지 높이 차가 11 studs 였다 — 생성기의 기존 약점이라 시드를 다시 정했다. 시드 1·2·5~10·15·16 이 모두 통과했고 그 중 포 사거리 덮임이 가장 높은 6 을 골랐다)

	-- 맵 한 변(studs). 맵 중심이 월드 원점이다.
	Size = 15000, -- 임시값(D-382: 10000 → 15000, 1.5배)

	-- 지면(평평) 윗면 높이와 수면 낙차. 수면 Y = GroundY - WaterDrop. 지형 기복은 이번 단계에 없다(D-054).
	GroundY = 20, -- 임시값
	WaterDrop = 4, -- 임시값 (3b: 지형 복셀 한 변 4 의 배수 — GroundY·WaterY 가 복셀 경계에 맞아야 수면 점유율 처리가 필요 없다. 3 에서 4 로 바꿈, D-070)

	-- 래스터(항행 마스크·바닥 깊이 격자). 셀 중심 표본으로 분류한다. BedStep = 바닥 깊이 바이트 1 의 studs.
	Raster = {
		CellSize = 20, -- 임시값
		BedStep = 0.5, -- 임시값
	},

	-- 해안선(D-405 새 배치 v3): 바다는 동쪽이다. 동쪽 해안선 East(Points)는 z 오름차순(북 → 남) 꺾은선이고 x 가 해안선보다 크면 바다다. 제어점은 정규화 좌표이고 마지막 점이 맵 남쪽 끝(z 1.0)에 닿는다.
	-- 해안선은 x 약 0.62~0.72 사이에서 들쭉날쭉하다(곶·만·좁은 피오르 2곳: z 0.29 와 z 0.61, 큰 강 A 의 동쪽 만(머리 x 0.60), 큰 강 B 하구). 남동쪽에서는 해안선이 남서쪽으로 꺾여 x 0.42 까지 들어가는 남쪽 만(머리 (0.42, 0.925))을 만든다.
	-- 해안선은 불규칙하다(Jitter): 제어점 사이를 Step 간격으로 쪼개 육지 쪽(서)으로 0 ~ Amplitude 만큼 값 노이즈로 옮긴다. 끝점 둘레 Taper 안에서는 줄어든다.
	-- 남쪽 해안(South)·내해(Bay)는 이 배치에 없다(옵션 키라서 생략): 남쪽 바다는 East 꺾은선이 남서쪽으로 꺾이는 부분이 만든다.
	-- Islands = 동쪽 바다 안의 섬 12개(중심 정규화, Radius studs, Irregular = 반지름 흔들림 비율). 큰 섬 2개(IslandNE (0.75, 0.17), IslandE (0.74, 0.62))는 사양 좌표, 나머지 10개는 x 0.66~0.88 에 흩은 중소형(위치·크기 임시값).
	-- 심해(DeepSea): x >= DeepSea.X 인 바다. 바다형 괴수 스폰이 여기서만 시작한다. 깊이는 기존 규칙(해안에서 멀수록 깊어져 SeaDepth 에서 멈춤) 그대로라 심해는 가장 깊다(깊이 상한은 늘리지 않는다).
	-- SeaDepth = 바다 최대 깊이, ShoreRampWidth = 해안에서 최대 깊이에 이르는 거리.
	Coast = {
		Points = {
			{ X = 0.7, Z = 0.0 }, -- 임시값: 북쪽 끝
			{ X = 0.69, Z = 0.04 }, -- 임시값
			{ X = 0.66, Z = 0.08 }, -- 임시값
			{ X = 0.665, Z = 0.12 }, -- 임시값
			{ X = 0.645, Z = 0.16 }, -- 임시값
			{ X = 0.64, Z = 0.19 }, -- 임시값: 큰 강 B 하구 북쪽 해안
			{ X = 0.635, Z = 0.225 }, -- 임시값: 큰 강 B 하구 남쪽 해안(강 B 가 이 사이로 바다에 든다)
			{ X = 0.66, Z = 0.245 }, -- 임시값
			{ X = 0.685, Z = 0.265 }, -- 임시값
			{ X = 0.69, Z = 0.278 }, -- 임시값: 좁은 피오르 1 (북쪽 해안)
			{ X = 0.64, Z = 0.282 }, -- 임시값
			{ X = 0.625, Z = 0.292 }, -- 임시값: 피오르 1 머리
			{ X = 0.64, Z = 0.302 }, -- 임시값
			{ X = 0.69, Z = 0.306 }, -- 임시값: 피오르 1 (남쪽 해안)
			{ X = 0.715, Z = 0.33 }, -- 임시값
			{ X = 0.7, Z = 0.37 }, -- 임시값
			{ X = 0.67, Z = 0.405 }, -- 임시값: 큰 강 A 동쪽 만의 북쪽 해안
			{ X = 0.625, Z = 0.425 }, -- 임시값
			{ X = 0.603, Z = 0.445 }, -- 임시값
			{ X = 0.598, Z = 0.465 }, -- 임시값: 동쪽 만 머리(큰 강 A 하구 = (0.62, 0.45) 근처에서 만으로 든다)
			{ X = 0.61, Z = 0.49 }, -- 임시값
			{ X = 0.64, Z = 0.505 }, -- 임시값: 동쪽 만의 남쪽 해안
			{ X = 0.668, Z = 0.52 }, -- 임시값: 동쪽 만 해군기지 (0.62, 0.52) 앞 해안(부두가 닿는 곳)
			{ X = 0.65, Z = 0.545 }, -- 임시값
			{ X = 0.63, Z = 0.57 }, -- 임시값
			{ X = 0.625, Z = 0.592 }, -- 임시값: 좁은 피오르 2 (북쪽 해안)
			{ X = 0.575, Z = 0.596 }, -- 임시값
			{ X = 0.56, Z = 0.607 }, -- 임시값: 피오르 2 머리
			{ X = 0.575, Z = 0.618 }, -- 임시값
			{ X = 0.62, Z = 0.622 }, -- 임시값: 피오르 2 (남쪽 해안)
			{ X = 0.62, Z = 0.65 }, -- 임시값
			{ X = 0.6, Z = 0.69 }, -- 임시값: 여기서부터 해안선이 남서쪽으로 꺾여 남쪽 만이 된다
			{ X = 0.58, Z = 0.72 }, -- 임시값
			{ X = 0.55, Z = 0.76 }, -- 임시값
			{ X = 0.52, Z = 0.8 }, -- 임시값
			{ X = 0.49, Z = 0.84 }, -- 임시값
			{ X = 0.455, Z = 0.875 }, -- 임시값
			{ X = 0.43, Z = 0.9 }, -- 임시값: 남쪽 만 북쪽 해안(큰 강 C 하구 (0.46, 0.90) 앞)
			{ X = 0.42, Z = 0.925 }, -- 고정값(사양): 남쪽 만이 x 0.42 부근까지 들어온다(머리)
			{ X = 0.43, Z = 0.95 }, -- 임시값
			{ X = 0.47, Z = 0.975 }, -- 임시값
			{ X = 0.53, Z = 0.992 }, -- 임시값
			{ X = 0.6, Z = 1.0 }, -- 임시값: 맵 남쪽 끝
		},
		Jitter = { Amplitude = 130, Wavelength = 700, Step = 100, Taper = 300 }, -- 임시값 (studs)
		Islands = {
			{ Id = "IslandNE", X = 0.75, Z = 0.17, Radius = 800, Irregular = 0.22, Vertices = 28 }, -- 고정값(사양): 큰 섬 북동 (0.75, 0.17). 반지름은 임시값
			{ Id = "IslandE", X = 0.74, Z = 0.62, Radius = 900, Irregular = 0.2, Vertices = 30 }, -- 고정값(사양): 큰 섬 동쪽 중간 (0.74, 0.62). 반지름은 임시값
			{ Id = "IslandN1", X = 0.84, Z = 0.08, Radius = 420, Irregular = 0.25, Vertices = 20 }, -- 임시값(위치·크기)
			{ Id = "IslandN2", X = 0.86, Z = 0.26, Radius = 560, Irregular = 0.25, Vertices = 22 }, -- 임시값
			{ Id = "IslandN3", X = 0.77, Z = 0.34, Radius = 360, Irregular = 0.25, Vertices = 18 }, -- 임시값
			{ Id = "IslandM1", X = 0.82, Z = 0.44, Radius = 520, Irregular = 0.25, Vertices = 22 }, -- 임시값
			{ Id = "IslandM2", X = 0.88, Z = 0.55, Radius = 300, Irregular = 0.25, Vertices = 16 }, -- 임시값
			{ Id = "IslandS1", X = 0.84, Z = 0.72, Radius = 450, Irregular = 0.25, Vertices = 20 }, -- 임시값
			{ Id = "IslandS2", X = 0.74, Z = 0.8, Radius = 380, Irregular = 0.25, Vertices = 18 }, -- 임시값
			{ Id = "IslandS3", X = 0.8, Z = 0.89, Radius = 520, Irregular = 0.25, Vertices = 22 }, -- 임시값
			{ Id = "IslandS4", X = 0.64, Z = 0.92, Radius = 300, Irregular = 0.25, Vertices = 16 }, -- 임시값: 남쪽 만 입구 앞
			{ Id = "IslandS5", X = 0.9, Z = 0.96, Radius = 340, Irregular = 0.25, Vertices = 18 }, -- 임시값
		},
		DeepSea = { X = 0.88 }, -- 고정값(사양): x 0.88 이상은 심해(바다형 괴수 스폰). 정규화 X
		SeaDepth = 40, -- 임시값 (studs, D-381: 60 → 40. 함선 흘수 4~6·괴수 잠수 12 보다 깊으면 충분)
		ShoreRampWidth = 200, -- 임시값 (studs)
	},

	-- 강·호수: 중심선 제어점(정규화 X, Z)과 그 지점의 폭 Width(studs). 폭은 제어점 사이를 선형 보간한다.
	-- 물길 하나 = River 데이터 하나(호수는 거의 점인 두 제어점에 큰 폭을 준 것이라 원이 된다). Kind: Main 큰 강, Lake 호수·합류 못, Stream 좁은 개울. (Canal 은 이 배치에 없다)
	-- D-405 배치: 큰 강 3개(전 구간 항행 가능) — A(중앙 본류) 동쪽 만 하구 (0.62, 0.45) → 합류점 (0.38, 0.40) → 북쪽 호수 (0.38, 0.15) / B(북부) 북쪽 호수 → 북동 해안 하구 (0.66, 0.21) /
	-- C(남부) 합류점 → 남서 (0.30, 0.65) → 남쪽 만 하구 (0.46, 0.90). 항행 고리 2개: 바다→A→호수→B→바다, 바다→A→합류점→C→바다. 회항 구역: 북쪽 호수·합류점·세 하구.
	-- 좁은 지류 8개(항행 불가, 폭 40~50)는 서쪽 산맥·북쪽 구릉에서 큰 강·호수로 흘러든다(육지 괴수가 걸어서 건넌다).
	-- 이름(키)순이 아니라 Order 순서로 만든다(결정성). 깊이 = clamp(폭 * DepthPerWidth, MinDepth, MaxDepth), 둑 쪽으로 포물선으로 얕아진다.
	Rivers = {
		Order = {
			"RiverA",
			"RiverB",
			"RiverC",
			"LakeNorth",
			"LakeNorthBay",
			"LakeNorthWest",
			"Confluence",
			"StreamW1",
			"StreamW2",
			"StreamW3",
			"StreamW4",
			"StreamW5",
			"StreamN1",
			"StreamN2",
			"StreamN3",
		},
		DepthPerWidth = 0.12, -- 임시값
		MinDepth = 6, -- 임시값 (studs)
		MaxDepth = 40, -- 임시값 (studs, D-381: 60 → 40)
		-- 큰 강 A(중앙 본류): 동쪽 만 하구 → 서쪽 합류점 (0.38, 0.40) → 북쪽 호수. 전 구간 항행 가능(폭 >= NavMinWidth).
		RiverA = {
			Kind = "Main",
			Points = {
				{ X = 0.66, Z = 0.455, Width = 440 }, -- 임시값: 동쪽 만 안(하구 바깥)
				{ X = 0.6, Z = 0.455, Width = 440 }, -- 고정값(사양): 하구 (0.62, 0.45) 근처 / 폭은 임시값
				{ X = 0.55, Z = 0.448, Width = 420 }, -- 임시값
				{ X = 0.5, Z = 0.435, Width = 400 }, -- 임시값
				{ X = 0.45, Z = 0.418, Width = 380 }, -- 임시값
				{ X = 0.41, Z = 0.405, Width = 360 }, -- 임시값
				{ X = 0.38, Z = 0.4, Width = 350 }, -- 고정값(사양): 서쪽 합류점 (0.38, 0.40)
				{ X = 0.375, Z = 0.34, Width = 330 }, -- 임시값
				{ X = 0.38, Z = 0.28, Width = 320 }, -- 임시값
				{ X = 0.385, Z = 0.22, Width = 320 }, -- 임시값
				{ X = 0.385, Z = 0.185, Width = 320 }, -- 임시값: 호수 안
			},
		},
		-- 큰 강 B(북부): 북쪽 호수에서 북동 해안 하구 (0.66, 0.21) 까지. 전 구간 항행 가능.
		RiverB = {
			Kind = "Main",
			Points = {
				{ X = 0.4, Z = 0.16, Width = 320 }, -- 임시값: 호수 안
				{ X = 0.44, Z = 0.175, Width = 320 }, -- 임시값
				{ X = 0.49, Z = 0.19, Width = 340 }, -- 임시값
				{ X = 0.55, Z = 0.2, Width = 380 }, -- 임시값
				{ X = 0.6, Z = 0.205, Width = 420 }, -- 임시값
				{ X = 0.64, Z = 0.21, Width = 460 }, -- 고정값(사양): 하구 (0.66, 0.21) 근처(해안 x 약 0.64) / 폭은 임시값
				{ X = 0.665, Z = 0.215, Width = 480 }, -- 임시값: 바다 안(하구가 바다와 끊김 없이 이어지게)
			},
		},
		-- 큰 강 C(남부): 합류점 → 남서 (0.30, 0.65) → 남쪽 만 하구 (0.46, 0.90). 전 구간 항행 가능.
		RiverC = {
			Kind = "Main",
			Points = {
				{ X = 0.38, Z = 0.4, Width = 340 }, -- 임시값: 합류점
				{ X = 0.355, Z = 0.45, Width = 330 }, -- 임시값
				{ X = 0.33, Z = 0.52, Width = 330 }, -- 임시값
				{ X = 0.305, Z = 0.58, Width = 330 }, -- 임시값
				{ X = 0.3, Z = 0.65, Width = 330 }, -- 고정값(사양): 남서 (0.30, 0.65)
				{ X = 0.31, Z = 0.7, Width = 340 }, -- 임시값
				{ X = 0.335, Z = 0.75, Width = 350 }, -- 임시값
				{ X = 0.36, Z = 0.8, Width = 360 }, -- 임시값
				{ X = 0.395, Z = 0.845, Width = 380 }, -- 임시값
				{ X = 0.43, Z = 0.88, Width = 420 }, -- 임시값
				{ X = 0.46, Z = 0.905, Width = 460 }, -- 고정값(사양): 남쪽 만 하구 (0.46, 0.90) / 폭은 임시값
				{ X = 0.49, Z = 0.92, Width = 500 }, -- 임시값: 바다 안
			},
		},
		-- 북쪽 호수(불규칙한 자연 호안선, D-380 방식): 본체 + 북쪽 만 + 서쪽 만. 중심 (0.38, 0.15). 모두 폭 >= NavMinWidth 라 전부 항행 가능. 호수 안에는 회항 원이 들어간다(불변식).
		LakeNorth = {
			Kind = "Lake",
			Points = {
				{ X = 0.355, Z = 0.15, Width = 1500 }, -- 임시값
				{ X = 0.385, Z = 0.152, Width = 1700 }, -- 고정값(사양): 호수 중심 (0.38, 0.15) 근처 / 폭은 임시값
				{ X = 0.41, Z = 0.15, Width = 1400 }, -- 임시값
			},
		},
		LakeNorthBay = {
			Kind = "Lake",
			Points = {
				{ X = 0.36, Z = 0.105, Width = 700 }, -- 임시값: 북쪽으로 튀어나온 만
				{ X = 0.385, Z = 0.11, Width = 600 }, -- 임시값
			},
		},
		LakeNorthWest = {
			Kind = "Lake",
			Points = {
				{ X = 0.335, Z = 0.165, Width = 600 }, -- 임시값: 서쪽 만
				{ X = 0.34, Z = 0.18, Width = 500 }, -- 임시값
			},
		},
		-- 합류점 못: 큰 강 A·C 가 만나는 곳의 회항 구역(지름 1000 이상)
		Confluence = {
			Kind = "Lake",
			Points = {
				{ X = 0.372, Z = 0.397, Width = 1100 }, -- 임시값
				{ X = 0.388, Z = 0.403, Width = 1000 }, -- 임시값
			},
		},
		-- 좁은 지류 8개(항행 불가): 서쪽 산맥·산록 → 큰 강·호수 6개, 북쪽 구릉 → 큰 강 2개
		StreamW1 = {
			Kind = "Stream",
			Points = {
				{ X = 0.12, Z = 0.3, Width = 40 }, -- 임시값: 서쪽 산맥
				{ X = 0.2, Z = 0.31, Width = 40 }, -- 임시값
				{ X = 0.3, Z = 0.33, Width = 40 }, -- 임시값
				{ X = 0.375, Z = 0.34, Width = 40 }, -- 임시값: 큰 강 A 안
			},
		},
		StreamW2 = {
			Kind = "Stream",
			Points = {
				{ X = 0.1, Z = 0.12, Width = 40 }, -- 임시값: 서쪽 산맥
				{ X = 0.2, Z = 0.13, Width = 40 }, -- 임시값
				{ X = 0.3, Z = 0.14, Width = 40 }, -- 임시값
				{ X = 0.34, Z = 0.15, Width = 40 }, -- 임시값: 호수 안
			},
		},
		StreamW3 = {
			Kind = "Stream",
			Points = {
				{ X = 0.15, Z = 0.55, Width = 40 }, -- 임시값
				{ X = 0.24, Z = 0.53, Width = 40 }, -- 임시값
				{ X = 0.31, Z = 0.52, Width = 40 }, -- 임시값
				{ X = 0.33, Z = 0.52, Width = 40 }, -- 임시값: 큰 강 C 안
			},
		},
		StreamW4 = {
			Kind = "Stream",
			Points = {
				{ X = 0.1, Z = 0.7, Width = 40 }, -- 임시값
				{ X = 0.2, Z = 0.66, Width = 40 }, -- 임시값
				{ X = 0.29, Z = 0.66, Width = 40 }, -- 임시값
				{ X = 0.302, Z = 0.655, Width = 40 }, -- 임시값: 큰 강 C 안
			},
		},
		StreamW5 = {
			Kind = "Stream",
			Points = {
				{ X = 0.15, Z = 0.9, Width = 40 }, -- 임시값
				{ X = 0.25, Z = 0.86, Width = 40 }, -- 임시값
				{ X = 0.33, Z = 0.79, Width = 40 }, -- 임시값
				{ X = 0.355, Z = 0.785, Width = 40 }, -- 임시값: 큰 강 C 안
			},
		},
		StreamN1 = {
			Kind = "Stream",
			Points = {
				{ X = 0.55, Z = 0.03, Width = 50 }, -- 임시값: 북쪽 구릉
				{ X = 0.56, Z = 0.11, Width = 50 }, -- 임시값
				{ X = 0.53, Z = 0.17, Width = 50 }, -- 임시값
				{ X = 0.52, Z = 0.195, Width = 50 }, -- 임시값: 큰 강 B 안
			},
		},
		StreamN2 = {
			Kind = "Stream",
			Points = {
				{ X = 0.6, Z = 0.05, Width = 50 }, -- 임시값: 북쪽 구릉
				{ X = 0.62, Z = 0.14, Width = 50 }, -- 임시값
				{ X = 0.615, Z = 0.206, Width = 50 }, -- 임시값: 큰 강 B 안
			},
		},
		StreamN3 = {
			Kind = "Stream",
			Points = {
				{ X = 0.22, Z = 0.03, Width = 50 }, -- 임시값: 서쪽 산록
				{ X = 0.26, Z = 0.09, Width = 50 }, -- 임시값
				{ X = 0.3, Z = 0.13, Width = 50 }, -- 임시값
				{ X = 0.335, Z = 0.165, Width = 50 }, -- 임시값: 호수 안
			},
		},
	},

	-- 항행 기준 폭(studs). 이 폭 이상인 물길 지점만 함선·바다형 괴수가 항행한다. 바다는 항상 항행 가능, 육지는 불가.
	-- 가장 큰 함선(Ships)의 폭 × ClearanceFactor 이상이어야 한다(시험이 장비 데이터와 비교).
	NavMinWidth = 250, -- 임시값

	-- 가장 큰 함선(장비 데이터 Eq_Ship_15 USS Nimitz 급 항모의 차체 크기, studs). 항행 폭·회항 구역·다리 높이를 이 값에서 정한다(시험이 장비 데이터와 일치를 검사).
	Ships = {
		SizeMargin = 1.25, -- 임시값(D-381): 아래 세 값 = 장비 데이터에서 가장 큰 함선 선체 크기 × 이 값(여유). 시험(tests/unit/map/ships_config.spec)이 일치를 검사한다
		MaxWidth = 121, -- 임시값: Eq_Ship_15 선체 폭 96.68 × SizeMargin
		MaxLength = 484, -- 임시값: 선체 길이 387.47 × SizeMargin
		MaxHeight = 111, -- 임시값: 선체 높이 88.84 × SizeMargin
		ClearanceFactor = 2, -- 임시값: 항행 폭 ≥ 최대 폭 × 이 값(양옆 여유)
		TurnBasinDiameter = 1000, -- 임시값 (studs): 회항 구역 지름. 호수·내해·강 하구에는 이 지름의 원이 들어가는 넓은 물이 있어야 한다
	},

	-- 항행 검증 지점(D-405, 불변식 시험·tools/map/invariants 가 읽는다. 게임은 읽지 않는다). 정규화 좌표.
	--   Mouths = 큰 강 하구(강 쪽의 마지막 항행 지점: 바다로 나가기 직전) / Basins = 회항 구역(지름 Ships.TurnBasinDiameter 의 원이 들어가는 넓은 물)을 확인할 곳 /
	--   Loops = 항행 고리: 하구 두 곳(Mouths)과 사이의 회항 구역(Via)을 강·호수 칸만(바깥 바다 없이) 가장 큰 함선 폭으로 이을 수 있어야 하고, 두 하구는 바다로도 이어진다 /
	--   Channels = 섬 사이 주요 물길: From → To 가 바다(및 강)에서 가장 큰 함선 폭으로 이어져야 한다(From·To 는 바다 위 점).
	Nav = {
		Mouths = {
			A = { X = 0.58, Z = 0.452 }, -- 임시값: 강 A 하구(동쪽 만 머리 바로 안쪽)
			B = { X = 0.62, Z = 0.208 }, -- 임시값: 강 B 하구(북동 해안 바로 안쪽)
			C = { X = 0.415, Z = 0.87 }, -- 임시값: 강 C 하구(남쪽 만 머리 바로 안쪽)
		},
		Basins = {
			Lake = { X = 0.385, Z = 0.152 }, -- 임시값: 북쪽 호수
			Confluence = { X = 0.38, Z = 0.4 }, -- 임시값: 합류점 못
			MouthA = { X = 0.66, Z = 0.455 }, -- 임시값: 하구 앞바다(동쪽 만)
			MouthB = { X = 0.68, Z = 0.215 }, -- 임시값
			MouthC = { X = 0.47, Z = 0.915 }, -- 임시값
		},
		Loops = {
			{ Id = "A-Lake-B", Mouths = { "A", "B" }, Via = "Lake" }, -- 바다 → A → 호수 → B → 바다
			{ Id = "A-Confluence-C", Mouths = { "A", "C" }, Via = "Confluence" }, -- 바다 → A → 합류점 → C → 바다
		},
		Channels = {
			{ Id = "북동 섬 둘레", From = { X = 0.69, Z = 0.12 }, To = { X = 0.92, Z = 0.12 } }, -- 임시값: 북쪽 섬들 사이
			{ Id = "강 B 앞바다 → 심해", From = { X = 0.68, Z = 0.215 }, To = { X = 0.93, Z = 0.215 } }, -- 임시값
			{ Id = "북동 섬과 본토 사이", From = { X = 0.66, Z = 0.09 }, To = { X = 0.66, Z = 0.25 } }, -- 임시값
			{ Id = "동쪽 만 앞바다 → 심해", From = { X = 0.7, Z = 0.46 }, To = { X = 0.93, Z = 0.5 } }, -- 임시값
			{ Id = "중앙 섬들 사이", From = { X = 0.7, Z = 0.56 }, To = { X = 0.93, Z = 0.6 } }, -- 임시값
			{ Id = "남쪽 섬들 사이", From = { X = 0.7, Z = 0.76 }, To = { X = 0.93, Z = 0.8 } }, -- 임시값
			{ Id = "남쪽 만 → 심해", From = { X = 0.48, Z = 0.92 }, To = { X = 0.93, Z = 0.93 } }, -- 임시값
		},
	},

	-- 다리 한 개의 최대 길이(studs). 도로망이 물길을 건널 때의 상한(RoadNetwork). 항행 물길 위 다리는 상판이 수면 + 함선 높이 + BridgeClearance 이상이다(2단계).
	MaxBridgeLength = 420, -- 임시값
	BridgeClearance = 20, -- 임시값 (studs): 가장 큰 함선 높이 위로 더 띄우는 여유. 상판 높이 = WaterY + Ships.MaxHeight + 이 값

	-- 교각(D-380, Logic/BridgePiers): 항행 가능한 물 위 다리마다 단순한 사각 콘크리트 기둥. 물 위 구간 한가운데에 폭 Ships.MaxWidth + ChannelMargin 의 항행 통로를 비우고 그 바깥에만 세운다.
	Piers = {
		Width = 14, -- 임시값 (studs): 다리 폭 방향 크기(다리 폭 20 보다 좁다)
		Thickness = 8, -- 임시값 (studs): 다리 방향 크기
		Spacing = 60, -- 임시값 (studs): 같은 쪽 교각 사이 간격
		EdgeInset = 25, -- 임시값 (studs): 항행 물 가장자리에서 첫 교각까지 거리
		ChannelMargin = 40, -- 임시값 (studs): 항행 통로 폭 = 가장 큰 함선 폭 + 이 값(양쪽 합)
	},

	-- 지역(원): 높낮이(2단계)와 마을 배치·괴수 스폰이 같이 쓴다. Kind: Peak 봉우리 · Mountain 산지 · Hills 구릉. X, Z 정규화, Radius studs. 모양·크기는 사양에 없어 임시값이다.
	-- D-405 새 배치: 서쪽 산맥(x 0 ~ 0.18, 맵 서쪽 벽)은 Mountain 원 10개를 남북으로 이은 띠(WestRange01~10)에 눈 덮인 Peak 5개(WestSummit1~5 — 이름이 WestRange 보다 알파벳 뒤라 산맥 원 위에 얹힌다: 지역은 이름 순서로 적용되고 뒤의 것이 이긴다)를 얹었고,
	-- 산록 구릉(x 0.18 ~ 0.27)은 Hills 원 12개(Foothill01~12), 북쪽 구릉은 북부 육군기지 둘레의 Hills 원 하나다.
	-- 선택 키: TownSites = false 면 마을 "산지·구릉" 몫의 자리로 쓰지 않는다(너무 높고 가파른 산맥) / MonsterLand = "이름" 인 지역이 하나라도 있으면 육지형 괴수 스폰은 그 지역들의 가장자리 띠에서만 뽑고 점의 Region 이름은 그 "이름"이다(Data/Habitats.SpawnRegions 와 같은 이름: 서쪽 산맥 가장자리 = "WestMountains").
	Regions = {
		WestRange01 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.05,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange02 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.15,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange03 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.25,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange04 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.35,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange05 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.45,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange06 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.55,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange07 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.65,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange08 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.75,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange09 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.85,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestRange10 = {
			Kind = "Mountain",
			X = 0.06,
			Z = 0.95,
			Radius = 1800,
			TownSites = false,
			MonsterLand = "WestMountains",
		}, -- 고정값(사양): 서쪽 산맥(x 0 ~ 0.18 높은 산맥). 반지름은 임시값
		WestSummit1 = { Kind = "Peak", X = 0.040, Z = 0.12, Radius = 800, TownSites = false }, -- 고정값(사양): 눈 덮인 봉우리. 위치·반지름은 임시값
		WestSummit2 = { Kind = "Peak", X = 0.050, Z = 0.31, Radius = 800, TownSites = false }, -- 고정값(사양): 눈 덮인 봉우리. 위치·반지름은 임시값
		WestSummit3 = { Kind = "Peak", X = 0.035, Z = 0.50, Radius = 800, TownSites = false }, -- 고정값(사양): 눈 덮인 봉우리. 위치·반지름은 임시값
		WestSummit4 = { Kind = "Peak", X = 0.050, Z = 0.69, Radius = 800, TownSites = false }, -- 고정값(사양): 눈 덮인 봉우리. 위치·반지름은 임시값
		WestSummit5 = { Kind = "Peak", X = 0.040, Z = 0.88, Radius = 800, TownSites = false }, -- 고정값(사양): 눈 덮인 봉우리. 위치·반지름은 임시값
		Foothill01 = { Kind = "Hills", X = 0.225, Z = 0.04, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill02 = { Kind = "Hills", X = 0.225, Z = 0.12, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill03 = { Kind = "Hills", X = 0.225, Z = 0.20, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill04 = { Kind = "Hills", X = 0.225, Z = 0.28, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill05 = { Kind = "Hills", X = 0.225, Z = 0.36, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill06 = { Kind = "Hills", X = 0.225, Z = 0.44, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill07 = { Kind = "Hills", X = 0.225, Z = 0.52, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill08 = { Kind = "Hills", X = 0.225, Z = 0.60, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill09 = { Kind = "Hills", X = 0.225, Z = 0.68, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill10 = { Kind = "Hills", X = 0.225, Z = 0.76, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill11 = { Kind = "Hills", X = 0.225, Z = 0.84, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		Foothill12 = { Kind = "Hills", X = 0.225, Z = 0.92, Radius = 1000 }, -- 고정값(사양): 산록 구릉(x 0.18 ~ 0.27). 반지름은 임시값
		NorthHills = { Kind = "Hills", X = 0.45, Z = 0.07, Radius = 1300 }, -- 임시값: 북부 육군기지 (0.45, 0.06) 둘레의 구릉
	},

	-- 높이 지형(2단계, D-377). 모든 높이는 GroundY 기준 위쪽 studs(0 이상). 물 칸은 바닥 깊이(Coast.SeaDepth·Rivers.MaxDepth)가 따로 정한다. 값 전부 임시값.
	-- 해안 평야·도시는 낮고, 구릉은 중간, 서쪽 산지와 북서 봉우리가 가장 높다. 최고봉은 비행 최대 고도(Config.Aircraft.Altitude.MaxHeight)보다 PeakMargin 이상 낮아야 한다(검증).
	Heights = {
		CellSize = 20, -- 높이 격자 칸(studs). 물 격자(NavMask)와 같아야 한다
		Unit = 0.25, -- 격자 값 단위(studs)
		PlainAmplitude = 10, -- 임시값: 평지 기복 진폭(studs)
		PlainWavelength = 1800, -- 임시값: 평지 기복 파장
		DetailAmplitude = 3, -- 임시값: 잔 기복 진폭
		DetailWavelength = 420, -- 임시값
		CoastRamp = 300, -- 임시값: 물가에서 이 거리 안은 높이가 0 에서 서서히 올라온다(해안 평야·강둑)
		-- 지역 종류별 높이 범위: 지역 원 중심에서 반지름의 절반 안은 [Min, Max] 안이다. Wavelength = 지역 안 기복 파장, ConeWeight = 중심이 높은 정도(0~1).
		Ranges = {
			Hills = { Min = 30, Max = 100, Wavelength = 700, ConeWeight = 0.3 }, -- 산록 구릉·북쪽 구릉(중간). D-405: 산록 원 12개가 끊기지 않는 능선이 되게 원 반지름 700 → 1000·ConeWeight 0.45 → 0.3
			Mountain = { Min = 160, Max = 280, Wavelength = 900, ConeWeight = 0.5 }, -- 서쪽 산맥(높음)
			Peak = { Min = 280, Max = 400, Wavelength = 800, ConeWeight = 0.65 }, -- 산맥의 눈 덮인 봉우리(가장 높음)
		},
		PeakMargin = 100, -- 임시값 (studs): Aircraft.Altitude.MaxHeight - 최고 높이(Ranges 의 Max 중 최대) >= 이 값이어야 한다
		-- 평탄지 높이(복셀 4 의 배수). 큰 강·수로 다리의 상판(수면 + 함선 높이 + 여유 = 127)까지 도로가 경사 한도 안에서 올라가야 한다.
		Cities = { Harbor = 8, Confluence = 8, SouthBay = 8, Lake = 64 }, -- 임시값(D-405: 도시 이름이 새 배치로 바뀌었다. 높이는 도로 경고 0 이 되게 시드 20개로 맞춘다): 도시(Cities.Zones 의 City)별 평탄지 높이. 항구·내해는 낮고(수면 위 몇 studs), 호수 도시만 높다: 큰 강 다리(상판 127)가 허브에서 약 300 studs 라 경사 15% 로 오르려면 64 이상이 필요하다(시드 20개로 확인)
		CityPad = 60, -- 임시값: 도시 구역 사각형 바깥으로 평평하게 넓히는 거리
		CityBlend = 240, -- 임시값: 평탄지 바깥에서 자연 지면으로 이어지는 거리
		Bases = { BaseNorth = 64, BaseNorthwest = 96, BaseAir = 8, BaseSouthwest = 8, BaseNaval = 8 }, -- 임시값: 기지 평탄지 높이(북부 = 구릉 위, 서부 = 산록 구릉, 나머지 = 평지·해안)
		BasePad = 100, -- 임시값: 기지 영역 바깥으로 평평하게 넓히는 거리(정문 점이 평탄지 안에 든다)
		BaseBlend = 240, -- 임시값
		TownPad = 30, -- 임시값: 마을 반경 바깥으로 평평하게 넓히는 거리
		TownBlend = 120, -- 임시값
		TownMax = 300, -- 임시값: 마을 평탄지 높이 상한(마을 입구 도로 높이를 따른다. 산지 범위 최대(270) 이상)
		BuildTolerance = 1, -- 임시값 (studs): 도시 건물 부지 아래 지면 높이 차 허용치(9점). 넘는 부지에는 건물을 짓지 않는다
		HouseTolerance = 6, -- 임시값 (studs, D-405): 마을 집 부지 아래 지면 높이 차 허용치(9점, 도로 단면 때문에 완전히 평평하지는 않다). 마지막 높이에서 이보다 비탈진 집이 하나라도 있는 마을은 계획에서 빼고 예비 후보로 바꾼다(MapPlan). 없으면 검사하지 않는다(옛 배치 설정)
		-- 도로 단면: 경사 제한·정점 간격·옆 비탈
		Roads = {
			MaxSlope = 0.15, -- 임시값: 도로 최대 경사(오름 / 수평 거리). 도로 단면은 어디서나 이 값 이하다
			ProfileStep = 50, -- 임시값 (studs): 도로 정점 간격
			SideSlope = 0.6, -- 임시값: 도로 옆 비탈 경사(깎기·쌓기)
			FlatMargin = 10, -- 임시값 (studs): 도로 폭 바깥으로 더 평평하게 두는 거리(높이 격자 칸 절반)
			CutFillMax = 140, -- 임시값 (studs): 도로 단면과 자연 지면 높이 차의 상한(이 안에서 비탈이 이어진다)
			SmallBridgeClearance = 6, -- 임시값 (studs): 항행 불가 개울 다리 상판 = 수면 + 이 값
			SlopeCost = 12, -- 임시값: 도로 경로 탐색에서 경사(오름 / 수평 거리) 1 당 비용 가산 배율
		},
	},

	-- 대도시 3곳(D-377): 사양의 사각형을 둑마다 나눈 구역들(정규화). 같은 City 의 구역들. 겹치는 영역은 Zones 앞쪽 구역이 차지한다.
	Cities = {
		Zones = {
			-- D-405 대도시 3곳 + 중형 1곳: 사각형(정규화)을 물길이 가르는 곳은 둑마다 구역 하나로 나눈다(도시 거리가 물을 건너지 않아 둑마다 허브가 필요하다). 겹치는 영역은 앞쪽 구역이 차지한다.
			-- 1 항구 도시(큰 강 A 하구, 동쪽 만 양안): 강 A 가 z 0.45 둘레로 흐른다(폭 400~440 = ±0.015). 북쪽 둑·남쪽 둑
			{ Id = "HarborNorth", City = "Harbor", X0 = 0.52, Z0 = 0.335, X1 = 0.635, Z1 = 0.415 }, -- 고정값(사양): 항구 도시(강 A 하구) 북쪽 둑. 사각형은 임시값
			{ Id = "HarborSouth", City = "Harbor", X0 = 0.52, Z0 = 0.475, X1 = 0.6, Z1 = 0.52 }, -- 고정값(사양): 항구 도시 남쪽 둑
			-- 2 합류점 내륙 도시(강 A·C 합류점 (0.38, 0.40), 합류 못 둘레는 물): 못 북동·남동 둑 + 북서 둑
			{ Id = "ConfluenceNE", City = "Confluence", X0 = 0.43, Z0 = 0.29, X1 = 0.5, Z1 = 0.395 }, -- 고정값(사양): 합류점 내륙 도시 북동 둑
			{ Id = "ConfluenceSE", City = "Confluence", X0 = 0.42, Z0 = 0.455, X1 = 0.5, Z1 = 0.545 }, -- 고정값(사양): 합류점 내륙 도시 남동 둑
			{ Id = "ConfluenceNW", City = "Confluence", X0 = 0.27, Z0 = 0.29, X1 = 0.355, Z1 = 0.355 }, -- 고정값(사양): 합류점 내륙 도시 북서 둑
			-- 3 남쪽 만 도시(강 C 하구): 강 C 동쪽 둑(만 북쪽 해안 안쪽)
			{ Id = "SouthBayNorth", City = "SouthBay", X0 = 0.36, Z0 = 0.66, X1 = 0.55, Z1 = 0.745 }, -- 고정값(사양): 남쪽 만 도시 북쪽
			{ Id = "SouthBayEast", City = "SouthBay", X0 = 0.41, Z0 = 0.755, X1 = 0.5, Z1 = 0.845 }, -- 고정값(사양): 남쪽 만 도시(강 C 하구) 동쪽 둑
			-- 중형 도시: 북쪽 호숫가
			{ Id = "LakeCity", City = "Lake", X0 = 0.3, Z0 = 0.02, X1 = 0.42, Z1 = 0.075 }, -- 고정값(사양): 북쪽 호숫가 중형 도시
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
		Count = 25, -- 고정값(사양): 25곳 안팎(D-405: 15 → 25)
		CountMin = 22, -- 임시값(검증 허용 범위: 22~28)
		CountMax = 28, -- 임시값
		HousesMin = 5, -- 고정값(사양): 집 5~15채
		HousesMax = 15, -- 고정값(사양)
		MinSpacing = 700, -- 임시값: 마을 중심 사이 최소 간격
		NoTownFraction = 0.95, -- 임시값(D-405): Regions 중 TownSites = false 인 지역(서쪽 산맥)의 원 안쪽(반지름 × 이 값)에는 마을을 두지 않는다
		CityBuffer = 250, -- 임시값: 도시 구역 사각형과의 최소 간격(마을 반경 포함)
		BaseBuffer = 450, -- 임시값: 군사기지와의 최소 간격
		WaterBuffer = 200, -- 임시값: 바다·강과의 최소 간격
		EdgeMargin = 300, -- 임시값: 맵 가장자리와의 최소 간격
		PoissonTries = 40, -- 임시값: 후보 점 시도 횟수 상한(자리가 없으면 Count 보다 적게 놓일 수 있다)
		SpareCandidates = 24, -- 임시값(D-405: 8 → 14 → 24, 마을 25곳·서쪽 산맥 제외라 시드 8·11 에서 한 곳이 모자랐고, 비탈 마을(Heights.HouseTolerance)을 빼면 시드 14 에서 예비가 모자랐다. 예비는 뒤에 덧붙는 후보라 늘려도 앞의 마을 자리는 그대로다. D-382: 4 → 8. 15000 맵의 시드 13 에서 집이 막혀 마을이 14곳이 되었다): 예비 마을 후보 수. 집이 막혀 빠지는 마을 자리를 예비 후보로 채워 Count 곳을 맞춘다(MapPlan)
		-- D-377 지역별 몫: 앞 Count 곳 중 이 지역 조건을 만족하는 자리에서만 뽑는 마을 수(나머지는 어디든, 예비 후보도 어디든). 사양: 해안·강가 4곳 이상, 섬 2곳 이상, 산지·구릉 3곳 이상.
		-- Waterside = 육지이면서 바다·물길 가장자리에서 WaterBuffer 이상 Band 이하 떨어진 자리, Island = 섬 안, Highland = Config.Map.Regions 원 안(반지름의 HighlandFraction 이내).
		Quotas = {
			{ Id = "Waterside", Kind = "Waterside", Count = 6, Band = 1500 }, -- 고정값(사양): 해안·강가 6곳 이상
			{ Id = "Island", Kind = "Island", Count = 3 }, -- 고정값(사양): 섬 3곳 이상(섬마다 한 곳씩)
			{ Id = "Highland", Kind = "Highland", Count = 4 }, -- 고정값(사양): 산록 4곳 이상
		},
		MinByRegion = { Waterside = 6, Island = 3, Highland = 4 }, -- 고정값(사양): 해안·강가 6곳 이상, 섬 3곳 이상, 산록 4곳 이상(검증이 본다)
		QuotaSpare = 5, -- 임시값(D-382: 3 → 5): 몫마다 더 뽑는 예비 후보 수(집이 막혀 빠진 마을을 같은 지역 예비로 채운다)
		QuotaExtra = 8, -- 임시값(D-405): 몫마다 후보를 뒤에 더 덧붙이는 추가 예비 수(앞의 후보·난수는 그대로). 비탈 마을(Heights.HouseTolerance)이 빠져도 지역 몫이 채워지게 한다. 후보 Id(T00~)가 두 자리를 넘지 않게 몫 3개 × 8 + 나머지 예비를 합쳐 99 개 이하로 둔다
		QuotaTries = 800, -- 임시값: 몫 하나의 자리를 찾는 시도 상한
		IslandWaterBuffer = 40, -- 임시값: 섬 마을의 물과의 최소 간격(섬이 작아 WaterBuffer 를 못 쓴다)
		HighlandFraction = 0.8, -- 임시값: 산지·구릉 원 중심에서 반지름 × 이 값 안쪽만 산지·구릉으로 본다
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
		ClusterCount = 990, -- 임시값(D-382: 440 → 990 = 맵 면적 2.25배에 비례해 숲 밀도를 유지)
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
		MaxTrees = 18000, -- 임시값(D-382: 8000 → 18000, 면적 2.25배)
		MaxHeight = 230, -- 임시값 (studs, GroundY 기준): 이보다 높은 곳(산 정상부)에는 나무가 없다(수목한계선)
		MaxSlope = 0.6, -- 임시값: 이보다 가파른 비탈에는 나무가 없다(오름 / 수평 거리)
		SlopeProbe = 20, -- 임시값 (studs): 경사를 재는 중심 차분 거리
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
		NavBridgeCost = 40, -- 임시값(D-377): 항행 가능한 물길(폭 ≥ NavMinWidth)을 건너는 이동 한 칸에 더하는 비용(셀 비용 배). 상판이 함선 높이 위라 다리를 되도록 적게 놓는다
	},

	-- 군사기지 5곳(D-377). 종류별 구조물은 BaseKinds. GateSide = 정문이 있는 변(N/S/E/W, 도로가 올 방향). Id 는 옛 이름을 유지한다(문자열 표·시험이 쓴다).
	-- 함선 소환은 해군기지 두 곳(BaseSouthwest = 내해 해군, BaseNaval = 동해안 해군·육군)에서 한다(ShipSpawns 를 가진 모든 기지).
	Bases = {
		{ Id = "BaseNorth", Kind = "Ground", X = 0.45, Z = 0.06, Yaw = 0, GateSide = "S" }, -- 고정값(사양): 1. 북부 육군, 구릉 평탄지
		{ Id = "BaseNorthwest", Kind = "Ground", X = 0.22, Z = 0.45, Yaw = 0, GateSide = "E" }, -- 고정값(사양): 2. 서부 산록 육군
		{ Id = "BaseAir", Kind = "Air", X = 0.25, Z = 0.8, Yaw = 0, GateSide = "N" }, -- 고정값(사양): 3. 공군, 평원, 활주로
		{ Id = "BaseSouthwest", Kind = "Naval", X = 0.38, Z = 0.9, Yaw = 0, GateSide = "N" }, -- 고정값(사양): 5. 남쪽 만 해군(Id 는 옛 이름 유지), 부두와 함선 소환 지점
		{ Id = "BaseNaval", Kind = "Naval", X = 0.62, Z = 0.52, Yaw = 0, GateSide = "W" }, -- 고정값(사양): 4. 동쪽 만 해군, 바다 부두와 함선 소환 지점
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
		MonsterSeaShoreDistance = 400, -- 임시값: 바다 괴수 지점이 해안에서 떨어진 최소 거리(바깥 바다만: 내해·섬 둘레 제외)
		MonsterAirPoints = 6, -- 임시값(D-377): 항공형 괴수 스폰 지점 수(맵 가장자리의 육지)
		MonsterEdgeBand = 400, -- 임시값 (studs): 맵 가장자리에서 이 안쪽이 "맵 가장자리"다(항공형)
		MonsterRegionInner = 0.55, -- 임시값: 육지형 지점은 서쪽 산지·북쪽 구릉 원의 가장자리 띠(중심에서 반지름 × 이 값 이상 ~ 반지름)에서 뽑는다
		MonsterBaseDistance = 1200, -- 임시값 (studs): 모든 괴수 지점이 군사기지 영역에서 떨어진 최소 거리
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
		-- 높이 표현(2단계, D-377): 미리보기 그림 전용(게임에는 쓰이지 않는다). 모두 임시값.
		Relief = {
			ContourInterval = 40, -- 임시값 (studs): 등고선 간격
			IndexEvery = 5, -- 임시값: 이 번째 등고선(200 studs 마다)은 굵게(진하게)
			ContourDarken = 0.18, -- 임시값: 등고선 픽셀을 어둡게 하는 비율
			IndexDarken = 0.38, -- 임시값: 굵은 등고선
			ShadeScale = 6, -- 임시값: 음영에서 기울기(rise/run)를 키우는 배수
			ShadeStrength = 0.45, -- 임시값: 음영이 색을 밝게·어둡게 하는 최대 비율
			HighColor = { 235, 232, 225 }, -- 임시값: 가장 높은 곳의 색조
			TintStrength = 0.55, -- 임시값: 높이 색조 비율(꼭대기에서)
			ForestBlend = 0.6, -- 임시값: 숲 색을 육지 음영과 섞는 비율
			DepthScale = 60, -- 임시값 (studs): 이 깊이에서 바다·강 음영이 가장 어둡다
			DepthDarken = 0.45, -- 임시값: 가장 깊은 곳을 어둡게 하는 비율
		},
	},
}
