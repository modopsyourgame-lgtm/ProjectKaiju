--!strict
-- [Config 섹션: Fracture] 9b단계 건물 조각 분할 도구(tools/fracture, Blender 헤드리스) 설정. 계약: docs/stages/stage-9b.md, 결정 D-231~D-240.
-- 사양: "내가 3D AI로 만든 건물 GLB를 파괴용 조각으로 자동 분할하는 도구 … 전체 삼각형을 Config 목표치까지 줄인다 … 층 높이 × 벽 구간 폭(Config) 격자로 bisect … 부피가 기준 미만인 조각은 인접 조각에 합친다. 조각당 삼각형은 Config 상한(임시 2000) 이하."
-- 이 섹션은 게임 런타임이 읽지 않는다(도구 전용). scripts/fracture.luau 가 이 표를 **그대로 JSON 으로 직렬화**해 Blender 에 넘긴다(Python 쪽에 숫자 복제 금지).
-- 길이 studs(1 stud = 0.28 m, Blender 장면 단위 1 = 1 stud), 부피 studs³, 면적 studs², 시간 초, 각도 도(degree). 전부 임시값이다(실제 건물로 돌려 보며 조정).
-- 게임과 공유하는 값(Manifest·Grid.PieceWidth)은 Config.Destruction 과 같아야 한다 — tests/unit/tools/fracture_config.spec 이 검사한다.

return {
	----------------------------------------------------------------------
	-- manifest 규칙 = Config.Destruction.Manifest 와 같은 값(spec 이 일치를 검사). Python 자체 검증(manifest.validate_manifest)이 쓴다.
	----------------------------------------------------------------------
	Manifest = {
		Version = 1, -- 고정값: manifest 형식 버전(Config.Destruction.Manifest.Version 과 같다)
		MaxPieces = 4000, -- 임시값 (개): 건물 하나의 조각 수 상한(Config.Destruction.Manifest.MaxPieces 와 같다)
		MaxNameLength = 64, -- 임시값 (글자): 건물·조각 이름 최대 길이(Destruction 과 같다)
		BoundsTolerance = 0.5, -- 임시값 (studs): 조각 상자가 건물 경계 밖으로 나가도 허용하는 여유(Destruction 과 같다)
		VolumeTolerance = 1e-6, -- 임시값 (비율): Volume 이 상자 부피를 넘어도 허용하는 비율(Destruction 과 같다)
		MaxErrors = 20, -- 임시값 (개): 자체 검증이 모으는 오류 문구 상한(Destruction 과 같다)
	},

	----------------------------------------------------------------------
	-- 입력(assets_raw/buildings/<건물명>.glb + <건물명>.json). 건물명 = 파일 이름(확장자 제외).
	-- .json = { "HeightStuds": 숫자(필수), "Floors": 정수(선택) }. .json 이 없으면 처리하지 않고 '건너뜀 목록'에 올린다.
	----------------------------------------------------------------------
	Input = {
		Directory = "assets_raw/buildings", -- 입력 폴더(프로젝트 루트 기준). 없거나 비었으면 '입력 없음'으로 정상 종료
		MinHeightStuds = 4, -- 임시값 (studs): HeightStuds 하한
		MaxHeightStuds = 600, -- 임시값 (studs): HeightStuds 상한
		MinFloors = 1, -- 임시값 (층): Floors 하한
		MaxFloors = 60, -- 임시값 (층): Floors 상한(조각 이름의 층 자리 = 2자리)
		DefaultFloorHeight = 12, -- 임시값 (studs): .json 에 Floors 가 없을 때 층 수 = max(1, round(HeightStuds / 이 값))
		NameReserve = 8, -- 임시값 (글자): 건물명 뒤에 붙는 '_FF_SSS' 몫(건물명 길이 <= MaxNameLength - 이 값)
		MaxGlbBytes = 200000000, -- 임시값 (바이트): GLB 파일 크기 상한(넘으면 오류 보고)
	},

	----------------------------------------------------------------------
	-- 단위·정리(처리 1단계). 임포트 → 중복 정점 병합 → 바닥 중심 원점·위쪽 축 정렬 → 목표 높이 스케일.
	----------------------------------------------------------------------
	Scale = {
		MetersPerStud = 0.28, -- 고정값(사양): 1 stud = 0.28 m. Blender 장면 단위 1 = 1 stud, scene.unit_settings.scale_length = 이 값(표시용)
		MergeDistanceRatio = 0.00001, -- 임시값 (비율): 정점 병합 거리 = 원본 경계 상자 대각선 × 이 값
	},

	----------------------------------------------------------------------
	-- 삼각형 감소(처리 2단계). 전체 삼각형이 TargetTriangles 를 넘을 때만 Decimate(COLLAPSE)로 줄인다(실루엣 유지, 새 디테일 없음).
	----------------------------------------------------------------------
	Decimate = {
		TargetTriangles = 24000, -- 임시값 (개): 전체 삼각형 목표(자르기 전, 건물 하나)
		TargetTolerance = 0.05, -- 임시값 (비율): 검증 TriangleTarget 이 허용하는 초과 비율(감소 결과가 목표 × (1 + 이 값) 이하)
		MinRatio = 0.02, -- 임시값 (비율): 한 번의 Decimate ratio 하한(그 이하로 더 줄이지 않는다)
	},

	----------------------------------------------------------------------
	-- 격자(처리 3단계). 층 높이 = HeightStuds / Floors(균등), 가로·세로는 PieceWidth 로 올림 균등 분할(BuildingManifest.generateBox 와 같은 방식).
	----------------------------------------------------------------------
	Grid = {
		PieceWidth = 8, -- 임시값 (studs): 벽 구간 폭(Config.Destruction.Grid.PieceWidth 와 같은 값 — spec 이 검사)
		MaxCellsPerFloor = 400, -- 임시값 (개): 한 층의 격자 칸 수(nx × nz) 상한(넘으면 오류 — PieceWidth 를 키우라고 안내). 구간 번호 자리 = max(2, 자릿수)
		MaxCells = 12000, -- 임시값 (개): 전체 격자 칸 수(층 × nx × nz) 상한(Blender 실행 시간 보호)
	},

	----------------------------------------------------------------------
	-- 자르기·단면 막기. 자르는 평면은 격자선에서 PlaneNudge 만큼 비켜 둔다(원본 면과 평면이 정확히 겹치는 퇴화 방지).
	----------------------------------------------------------------------
	Cut = {
		CapMaterialName = "Interior", -- 단면 재질 이름(사양). 원래 재질·UV 는 그대로 둔다
		PlaneNudge = 0.0137, -- 임시값 (studs): 자르는 평면을 격자선에서 비키는 거리
		CoplanarEpsilon = 0.0005, -- 임시값 (studs): 점이 평면 위에 있다고 보는 허용치(단면 면적·열린 가장자리 판정)
		EmptyMinTriangles = 4, -- 임시값 (개): 자른 칸의 삼각형이 이보다 적으면 빈 칸(조각으로 만들지 않는다)
		EmptyVolume = 0.01, -- 임시값 (studs³): 자른 칸의 부피가 이보다 작으면 빈 칸
		ContactMinArea = 0.5, -- 임시값 (studs²): 두 칸의 맞닿은 단면 면적이 이 이상이면 이웃(Neighbors)으로 본다
	},

	----------------------------------------------------------------------
	-- 병합(처리 4단계). 작은 조각은 가장 넓게 맞닿은 인접 조각에 합친다(같은 층 우선 → 아래층 → 위층). 합칠 때 맞닿은 단면 쌍은 지워서 다시 막힌 덩어리로 만든다.
	----------------------------------------------------------------------
	Merge = {
		MinVolumeRatio = 0.1, -- 임시값 (비율): 칸 부피(가로 칸 × 세로 칸 × 층 높이)의 이 비율 미만이면 작은 조각
		MaxIterations = 8, -- 임시값 (회): 병합 반복 상한(합친 결과가 다시 작을 수 있어서)
	},

	----------------------------------------------------------------------
	-- 조각 상한. 조각당 삼각형 <= MaxTriangles(사양: 임시 2000). 넘으면 그 조각만 Decimate 를 다시 한다(단면은 지킨다).
	----------------------------------------------------------------------
	Piece = {
		MaxTriangles = 2000, -- 임시값 (개): 조각당 삼각형 상한(사양)
		MaxDecimateRetries = 4, -- 임시값 (회): 상한을 못 맞췄을 때 조각 Decimate 재시도 상한(넘으면 TriangleCap 실패로 보고)
		RetryRatioStep = 0.7, -- 임시값 (비율): 재시도마다 ratio 에 곱하는 값
		MinExtent = 0.001, -- 임시값 (studs): 조각 상자 한 변 하한(납작한 조각 방지 — 이보다 얇으면 빈 조각으로 센다)
	},

	----------------------------------------------------------------------
	-- manifest 조립(순수 Python 핵심). SupportedBy = 바로 아래 층에서 발자국이 겹치는 조각 + 같은 층 이웃 SupportSpread 칸(권장 규칙, docs/MANIFEST_FORMAT.md §3).
	----------------------------------------------------------------------
	Support = {
		SupportSpread = 1, -- 임시값 (칸): 발자국 겹치는 받침에서 같은 층 이웃을 몇 번까지 더 받침에 넣는가(Config.Destruction.Grid.SupportSpread 와 같은 뜻)
		FootprintOverlapMin = 0.01, -- 임시값 (studs²): XZ 발자국이 이 이상 겹쳐야 '아래에서 받친다'
	},

	----------------------------------------------------------------------
	-- 자체 검증(리포트 checks).
	----------------------------------------------------------------------
	Checks = {
		BoundsErrorRatio = 0.01, -- 고정값(사양): 조각 경계 합집합이 원본 경계와 이 비율(1%) 이내로 일치(축마다 |차이| / 건물 크기)
		VolumeTolerance = 0.05, -- 임시값 (비율): 조각 부피 합 ≈ 감소 직후 메시 부피(원본이 막힌 메시일 때만) 허용 오차
		CenterTolerance = 1, -- 임시값 (studs): FBX 다시 읽은 조각 상자 중심 vs manifest Center, 크기 vs Size 허용 오차(docs/MANIFEST_FORMAT.md §4)
		FbxRoundTrip = true, -- 임시값(불리언): 건물마다 FBX 를 다시 임포트해 개수·이름·치수를 확인한다(selftest 는 항상 켠다)
	},

	----------------------------------------------------------------------
	-- 출력. 건물마다 <Directory>/<건물명>/{<건물명>.fbx, manifest.json, report.json, report.md}. FBX 는 Y-up, 좌표 숫자 = stud 값, 오브젝트 원점 = 건물 로컬 원점.
	----------------------------------------------------------------------
	Output = {
		Directory = "tools/fracture/out", -- 출력 폴더(git 무시)
		DecimalPlaces = 4, -- 임시값 (자리): manifest 숫자를 반올림하는 소수 자리(Volume 은 반올림 뒤 상자 부피로 다시 제한)
		Fbx = {
			AxisForward = "-Z", -- 고정값: Roblox 가 읽는 FBX 의 앞 축(Blender 기본 내보내기 설정)
			AxisUp = "Y", -- 고정값: Roblox 는 Y 가 위
			GlobalScale = 1, -- 임시값 (배): FBX 내보내기 global_scale(좌표 숫자 = stud 값이 되게 1. 단위 적용(apply_unit_scale)은 끈다)
		},
	},

	----------------------------------------------------------------------
	-- 미리보기 PNG(건물마다 원본 1장 + 분해도 1장 → <Directory>/<건물명>_original.png · _exploded.png). 샘플 것은 커밋한다.
	----------------------------------------------------------------------
	Preview = {
		Directory = "tools/fracture/preview", -- 미리보기 폴더(커밋 대상)
		Width = 960, -- 임시값 (px): 렌더 가로
		Height = 720, -- 임시값 (px): 렌더 세로
		Samples = 16, -- 임시값 (회): Cycles 폴백일 때 샘플 수(낮게)
		EngineOrder = { "BLENDER_WORKBENCH", "BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES" }, -- 헤드리스에서 되는 첫 엔진을 쓴다(없는 이름은 건너뜀. Blender 4.2 ~ 5.x 이름 차이 흡수)
		AzimuthDegrees = 35, -- 임시값 (도): 카메라 방위각
		ElevationDegrees = 28, -- 임시값 (도): 카메라 고도각
		FitMargin = 1.15, -- 임시값 (배): 건물이 화면에 들어오도록 카메라 거리에 곱하는 여유
		ExplodeRadialRatio = 0.35, -- 임시값 (비율): 분해도에서 조각을 건물 중심축에서 바깥쪽으로 미는 비율(수평 거리 × 이 값)
		ExplodeFloorLiftRatio = 0.5, -- 임시값 (비율): 분해도에서 층마다 위로 띄우는 높이 = 층 번호 × 층 높이 × 이 값
	},

	----------------------------------------------------------------------
	-- 시간 제한(초). 모든 Blender 실행에 건다: Lune 이 이 시간이 지나면 프로세스를 강제 종료하고 실패로 보고, Blender 쪽도 건물마다 BuildingSeconds 를 단계 사이에 확인한다.
	----------------------------------------------------------------------
	Timeouts = {
		BlenderSeconds = 900, -- 임시값 (초): run 한 번의 전체 제한
		BuildingSeconds = 300, -- 임시값 (초): 건물 하나 처리 제한(Blender 쪽 협조적 확인)
		SelftestSeconds = 1200, -- 임시값 (초): selftest 전체 제한
		VersionSeconds = 30, -- 임시값 (초): blender --version 확인 제한
		InstallSeconds = 1200, -- 임시값 (초): winget 설치 제한
	},

	----------------------------------------------------------------------
	-- 샘플 박스 건물(selftest 가 Blender 안에서 만들어 GLB 로 내보내고 같은 입력 경로로 파이프라인을 돌린다). 새 디자인이 아니라 시험용 입력이다.
	-- 공통: 속이 빈 건물(둘레 벽 + 층 슬래브 + 지붕), 슬래브 윗면이 층 경계선(k × 층 높이)에 정확히 놓인다(평면 겹침 시험), 맨 아래 슬래브는 0 ~ SlabThickness.
	----------------------------------------------------------------------
	Samples = {
		Directory = "tools/fracture/samples", -- 샘플 manifest 폴더(커밋 대상): <이름>.manifest.json
		Box = {
			Name = "SampleBox", -- 건물명(= GLB·json 파일 이름)
			HeightStuds = 60, -- 임시값 (studs): 건물 높이(층 높이 12)
			Floors = 5, -- 임시값 (층): 층 수
			Width = 48, -- 임시값 (studs): 가로(X)
			Depth = 40, -- 임시값 (studs): 세로(Z)
			WallThickness = 4, -- 임시값 (studs): 둘레 벽 두께
			SlabThickness = 1.5, -- 임시값 (studs): 층 슬래브 두께
		},
		LTower = {
			Name = "SampleLTower", -- 건물명. L 자 본체(아래 층들) + 그 위에 좁은 탑(위 층들)
			HeightStuds = 72, -- 임시값 (studs): 건물 높이(층 높이 12)
			Floors = 6, -- 임시값 (층): 층 수
			WingAWidth = 56, -- 임시값 (studs): L 의 긴 날개 가로(X)
			WingADepth = 20, -- 임시값 (studs): L 의 긴 날개 세로(Z)
			WingBWidth = 20, -- 임시값 (studs): L 의 짧은 날개 가로(X, 긴 날개 서쪽 끝에서 남쪽으로 뻗는다)
			WingBDepth = 48, -- 임시값 (studs): L 의 짧은 날개 세로(Z, 긴 날개와 겹친 부분 포함)
			BodyFloors = 4, -- 임시값 (층): L 본체 층 수(나머지 층은 탑)
			TowerSize = 16, -- 임시값 (studs): 탑의 한 변(정사각형, 짧은 날개 바닥 면 안에 완전히 올라앉는다)
			WallThickness = 3, -- 임시값 (studs): 벽 두께
			SlabThickness = 1.5, -- 임시값 (studs): 층 슬래브 두께
		},
	},
}
