--!strict
-- [Config 섹션: Perf] 13단계 성능 측정(서버 PerfService·클라이언트 PerfController·Logic/PerfReport·tools/perf/budget) 수치. 계약 docs/stages/stage-12-13.md §3~§4.
-- 켜짐 조건은 Config.Debug.Perf(ServerLog·ClientLog)뿐이다(라이브 기본 꺼짐). 이 섹션은 "켜졌을 때 어떻게 재는가"와 "무엇을 예산으로 보는가"만 정한다.
-- 측정 자체의 부하를 최소로: 간격이 긴 Heartbeat 누적기 하나만 쓰고, 파트 수는 태그·Stats 로 싸게 구한다(전체 GetDescendants 반복 금지).

return {
	LogPrefix = "[PERF]", -- 고정값: 한 줄 로그의 머리표(사용자가 Output 에서 이 글자로 걸러 붙여 넣는다)
	LogTag = "Perf", -- 임시값(문자열): Util/Log 태그([Kaiju][Info][Perf] ...)

	Server = {
		LogIntervalSeconds = 30, -- 임시값 (초): [PERF] 한 줄을 남기는 간격(= 카운터 증가량을 초당으로 환산하는 창)
		PartCountIntervalSeconds = 60, -- 임시값 (초): 동적 범주(조각·차량·건설물)의 파트 수를 다시 세는 간격(태그 목록 기반, 가볍다)
		MapPartRecountOnReady = true, -- 임시값(불리언): 맵 준비 완료 때 맵·건물 파트 수를 한 번 센다(정적이라 이후 다시 세지 않는다)
		TopCounters = 6, -- 임시값 (개): 한 줄에 싣는 "초당 증가량이 큰 카운터" 개수 상한(한 줄이 너무 길어지지 않게)
		SlowHeartbeatMs = 33, -- 임시값 (ms): 이 값보다 긴 Heartbeat 간격을 '느린 프레임'으로 센다
		NominalHeartbeatMs = 16.7, -- 임시값 (ms): 서버 Heartbeat 의 정상 간격(60Hz). 예산 비교 때 ServerHeartbeatAvgMs 는 '평균 간격 - 이 값'(= 정상보다 늘어난 시간)으로 잰다(정상 간격 자체가 예산 8ms 를 넘어서 항상 초과로 나오는 것을 막는다)
		MaxHeartbeatSamples = 2400, -- 임시값 (개): Heartbeat 간격을 담는 고정 길이 배열 크기(창 = LogIntervalSeconds × 60Hz 보다 크게. 넘치면 오래된 것부터 덮어쓴다)
	},

	Client = {
		LogIntervalSeconds = 30, -- 임시값 (초): 클라이언트 [PERF] 한 줄 간격
		SlowFrameMs = 50, -- 임시값 (ms): 이 값보다 긴 프레임을 '느린 프레임'으로 센다
		MaxFrameSamples = 2400, -- 임시값 (개): 프레임 시간을 담는 고정 길이 배열 크기(넘치면 오래된 것부터 덮어쓴다)
		DebrisFolders = { "DebrisFx", "ProjectileFx", "CombatFx" }, -- 임시값: 잔해·이펙트 수를 셀 Workspace 폴더 이름(Names.Folder 의 값과 같다)
	},

	-- [PERF] 한 줄의 고정 필드 이름과 순서(계약 §6). 서버는 이어서 c.<서비스>.<키> 상위 Server.TopCounters 개가 붙는다. docs/PERF_REPORT.md 의 붙여넣기 양식이 이 목록을 쓴다(스펙이 PerfService·PerfController 와 같은지 검사).
	LogFields = {
		Server = {
			"t",
			"players",
			"hbAvgMs",
			"hbMaxMs",
			"hbSlow",
			"primitives",
			"instances",
			"memMb",
			"partsMap",
			"partsBuildings",
			"partsPieces",
			"partsVehicles",
			"partsBuilds",
			"partsOther",
			"remotePerSec",
		}, -- 고정값
		Client = {
			"t",
			"quality",
			"frameAvgMs",
			"frameMaxMs",
			"frameP95Ms",
			"slow",
			"primitives",
			"instances",
			"memMb",
			"recvKbps",
			"debrisParts",
		}, -- 고정값
	},

	-- 예산(= 100%로 보는 기준). PerfReport.rank 가 측정값 ÷ 예산으로 상위 병목을 정한다. 근거는 docs/PERF_REPORT.md.
	Budgets = {
		ServerHeartbeatAvgMs = 8, -- 임시값 (ms): 서버 Heartbeat 간격 평균 상한이 아니라 "프레임 안에서 스크립트가 쓰는 시간" 근사 = 60Hz 한 프레임(16.7)의 절반
		ServerHeartbeatMaxMs = 33, -- 임시값 (ms): 한 창 안 최대 Heartbeat 간격
		ClientFrameAvgMs = 20, -- 임시값 (ms): PC 평균 프레임 시간 상한(약 50 fps)
		ClientFrameMobileAvgMs = 33.3, -- 임시값 (ms): 모바일 평균 프레임 시간 상한(약 30 fps)
		ClientFrameMaxMs = 100, -- 임시값 (ms): 창 안 최대 프레임 시간
		MemoryMb = 2000, -- 임시값 (MB): 서버 메모리(Stats:GetTotalMemoryUsageMb)
		ClientMemoryMb = 1500, -- 임시값 (MB): 모바일 기준 클라이언트 메모리
		RemoteCallsPerSecond = 400, -- 임시값 (회/초): 서버가 받는 클라이언트 리모트 호출 합계
		-- 파트 수 예산(범주별). Map·Buildings 는 3b 예산(Config.MapBuild.Budget.MaxParts 20000)을 둘로 나눈 근사, Pieces 는 Config.Destruction.Fracture.MaxLivePieces.
		PartsMap = 15000, -- 임시값 (개, D-382: 10000 → 15000): 도로·다리·나무·기지(Workspace.Map 에서 Buildings 폴더 제외). 맵 15000 에서 나무가 12888그루(밀도 유지)라 예상 13223
		PartsBuildings = 5000, -- 임시값 (개, D-382: 10000 → 5000): 도시 건물·집 프록시(Workspace.Map.Buildings). 평소 건물당 프록시 1파트라 15000 맵에서도 약 2442(49%). 범주 예산 합을 전체 예산 40000 안에 두려고 PartsMap 이 늘어난 만큼 줄였다
		PartsPieces = 12000, -- 임시값 (개): 분할된 건물·기지 구조물 조각(Workspace.BuildingPieces). Destruction.Fracture.MaxLivePieces 와 같아야 한다(스펙이 검사)
		PartsVehicles = 3000, -- 임시값 (개): 맵 기본 차량 + 소환 차량(Tag.Vehicle 모델의 파트 합)
		PartsBuilds = 1500, -- 임시값 (개): 민간인 건설물(Tag.PlayerBuild 모델의 파트 합)
		PartsOther = 3000, -- 임시값 (개): 나머지(Stats.PrimitivesCount − 위 범주 합: 캐릭터·방공 포탑·더미·잔해 등)
		PartsTotal = 40000, -- 임시값 (개): 전체 파트 수(Stats.PrimitivesCount)
		ClientDebrisParts = 200, -- 임시값 (개): 클라이언트 잔해·이펙트 파트 수 합(DebrisFx·ProjectileFx·CombatFx 폴더 자식 수)
	},

	-- 경고 단계(예산 대비 비율). Warn ≤ 비율 < Over 이면 "주의", 비율 ≥ Over 이면 "초과".
	Levels = {
		Warn = 0.7, -- 임시값 (비율)
		Over = 1.0, -- 임시값 (비율)
	},

	-- PerfService 가 [PERF] 한 줄에 싣는 서비스 카운터 모음(이름 → getCounters/getStats/getReport 를 가진 서비스). 서비스가 없거나 함수가 없으면 건너뛴다.
	-- 서비스 이름은 ctx.Services 의 이름이다. 값은 { 함수 이름 }. 중첩 표는 "서비스.키.하위키" 로 펼쳐 숫자만 쓴다(PerfReport.flatten).
	Sources = {
		MapService = "getReport",
		CombatService = "getStats",
		VehicleService = "getCounters",
		VehicleWeaponService = "getCounters",
		ProjectileService = "getCounters",
		BaseService = "getCounters",
		AntiAirService = "getCounters",
		DestructionService = "getCounters",
		DetectionService = "getCounters",
		FlightService = "getCounters",
		MonsterService = "getCounters",
		FarmService = "getCounters",
		BuildService = "getCounters",
		ModService = "getCounters",
		RadioService = "getCounters",
		SpawnChoiceService = "getCounters",
	},
	-- "지금 값"(현재 개수·상태)이라 초당 증가량이 아니라 값 그대로 보이는 카운터 키(마지막 경로 요소 기준)
	GaugeKeys = {
		"Live",
		"Defaults",
		"Sites",
		"Fractured",
		"Devices",
		"Structures",
		"CamoVehicles",
		"Mounted",
		"Users",
		"Memberships",
		"TextChannels",
		"Outputs",
		"Equalizers",
		"Wires",
	}, -- 임시값
}
