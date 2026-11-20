--!strict
return {
	MaxTrianglesPerMesh = 19000, -- 임시값: Studio에 넘기는 개별 메시 상한
	MaxTriangles = { Vehicle = 15000, Ship = 30000 }, -- 임시값: Meshy 생성 예산
	StudioYaw = 180, -- 임시값: Studio 3D Importer는 GLB의 -Z 전방을 +Z로 가져온다.
	-- Blender에서 원본을 위·옆에서 확인한 전방과 포탑 경계. 경계는 차체 크기 대비 비율.
	ForwardPositiveX = {}, -- 임시값: 이번 입력 파일의 앞은 Blender -X
	-- D-389: 포탑과 포신이 한 메시로 붙은 기존 부품(원본 파일이 없어 Studio 에서 OBJ 로 내려받아 자른다, docs/BARREL_SPLIT.md). 키 = 외형 모델 ID.
	BarrelSplit = {
		Eq_Apc_09 = { Group = "Apc", Part = "p006" }, -- 임시값: BTR-80 포탑(MeshPart)
		Eq_Apc_11 = { Group = "Apc", Part = "p002" }, -- 임시값: LAV-25 포탑(MeshPart), Stryker 도 같은 외형
	},
	-- D-391 후속: 통짜 메시 발사 차량(원본 GLB 있음)에서 발사관을 차체에서 자른다(`lune run scripts/split_barrel --launcher`). 구역 = 앞뒤 비율 f <= FMax 이고
	-- 높이 비율 h >= H0 + Slope * f 인 경사 평면 위(원본 GLB 를 옆에서 보고 정한 값). 애매하면(면 비율·경계 걸침) 자르지 않고 보고한다.
	LauncherSplit = {
		Eq_Launcher_01 = { H0 = 0.66, Slope = 0.33, FMax = 1.0 }, -- 임시값: BM-13 발사 레일 묶음
		Eq_Launcher_02 = { H0 = 0.54, Slope = 0.63, FMax = 0.45 }, -- 임시값: BM-21 발사관 묶음(운전석 제외)
	},
	LauncherSplitLimits = {
		MinFraction = 0.05, -- 임시값: 발사관 면 / 전체 면의 최소 비율
		MaxFraction = 0.3, -- 임시값: 최대 비율
		MaxSeamFraction = 0.2, -- 임시값: 경계를 가로지르는 면 / 발사관 면 의 최대 비율
	},
	BarrelSplitSizeTolerance = 0.05, -- 임시값: OBJ·올린 메시 크기가 부품·보고와 다를 수 있는 최대 비율(회전·배율이 달라졌는지 확인)
	-- D-388: 포탑 면 묶음 안에 같이 들어 있는 포신(앞으로 길게 튀어나온 가는 부분)을 포탑 앞면에서 잘라 포신으로 보낸다. 자르기만 하고 형상을 새로 만들지 않는다.
	BarrelCut = {
		Bins = 40, -- 임시값: 포탑 앞뒤를 쪼개는 구간 수
		WidthRatio = 0.45, -- 임시값: 가는 부분 = 반폭이 포탑 최대 반폭의 이 비율 이하
		HeightRatio = 0.6, -- 임시값: 가는 부분 = 높이가 포탑 최대 높이의 이 비율 이하
		MinLength = 0.2, -- 임시값: 가는 부분이 포탑 앞뒤 길이에서 차지하는 최소 비율
		MinStep = 1.6, -- 임시값: 가는 부분 바로 뒤 포탑 반폭이 가는 부분 반폭의 이 배수 이상이어야 자른다(흐릿하면 자르지 않고 보고)
	},
	Turrets = { -- 임시값: {포탑 뒤/앞/반폭/높이, 포신 시작/끝/반폭/높이}
		Eq_Artillery_06 = { { 0.04, 0.44, 0.43, 0.66, 0.42, 1, 0.05, 0.63 } },
		Eq_Artillery_15 = { { 0.00, 0.43, 0.45, 0.49, 0.43, 1, 0.10, 0.49 } },
		Eq_Tank_01 = { { 0.60, 0.86, 0.31, 0.68, 0.83, 0.89, 0.06, 0.69 } },
		Eq_Tank_14 = { { 0.00, 0.65, 0.46, 0.56, 0.64, 1, 0.09, 0.52 } },
		Eq_Ship_02 = { { 0.73, 0.83, 0.19, 0.43, 0.81, 0.92, 0.15, 0.43 } },
		Eq_Ship_08 = { { 0.69, 0.77, 0.24, 0.38, 0.76, 0.84, 0.16, 0.36 } },
		Eq_Ship_16 = { { 0.62, 0.70, 0.25, 0.30, 0.69, 0.74, 0.16, 0.30 } },
	},
}
