--!strict
-- [순수] 정적 예산 계산(13-나, Studio 없이 지금 측정 가능한 것). 계약: docs/stages/stage-12-13.md §3.6. 구현: perf 패키지.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고"
-- tools/perf/budget 이 3a 맵 계획(MapPlan.Stats)과 Config 를 이 함수에 넣고 결과를 Markdown 으로 쓴다. 결과는 "측정이 아니라 설정에서 계산한 상한·예상"이다(Studio 실측 [PERF] 로그로 바로잡는다).
-- Roblox 를 모르고 require 도 없다. 밸런스·수치를 바꾸지 않고 보고·권고만 만든다. 같은 입력이면 같은 출력(날짜·시간 없음).
--
-- 플레이스홀더 조각과 물리 파트 수를 계산할 때 런타임과 같은 BuildingManifest 규칙을 주입받는다.

local PerfBudget = {}

export type PartFacts = {
	VehicleMaxParts: number?, -- 차량 에셋 한 대의 최대 파트 수(몸체 + Kind 가 Part·Seat·VehicleSeat 인 자식). 도구가 Assets 에서 센다
	VehiclePartsByCategory: { [string]: number }?, -- 지상·일반 항공·대형 항공·함선의 최대 서버 차체 파트 수
	BuildKindParts: { [string]: number }?, -- 건설물 종류별 파트 수(몸체 + Part 자식). 도구가 Assets 에서 센다
}

export type Inputs = {
	Plan: any, -- MapPlan.Plan (또는 { Stats = MapPlan.Stats, Buildings, Trees, Roads, Bases } 최소 모양). 파트 수 계산에 Stats·Buildings·Bases 를 읽는다
	Config: any, -- { Map, MapBuild, Destruction, Vehicle, Build, Mod, Farm, Net, Perf, Base, AntiAir, Projectile, Combat, Platform } 섹션 모음
	Remotes: { string }, -- Names.Remote 의 값 목록(리모트 호출 제한 합계 계산용)
	PartFacts: PartFacts?, -- 에셋에서 센 파트 수(없으면 1 로 가정)
	Manifest: any, -- Logic/BuildingManifest
}

export type PartRow = { Category: string, Estimate: number, Budget: number, Basis: string } -- Category = Map|Buildings|Pieces|Vehicles|Builds|Other
export type Accumulator = { Name: string, Interval: number, Basis: string } -- Heartbeat 누적기 한 개(이름·간격(초)·근거)
export type Bottleneck = { Rank: number, Title: string, Score: number, Evidence: string, Recommendation: string }

export type Estimate = {
	Parts: { PartRow }, -- 범주별 예상 파트 수(최악·상한 기준)와 예산
	PartsTotal: { Estimate: number, Budget: number },
	PiecesPerBase: number, -- 기지 구조물 조각 수 추정(구조물 크기·층 높이·PieceWidth 로 BuildingManifest 격자 가정). 기지 한 곳 평균(올림)
	FullyFracturedPieces: number, -- 건물이 전부 분할된다고 가정한 조각 수(= Plan.Stats.Buildings.EstimatedParts). MaxLivePieces 와 비교용
	MaxLivePieces: number,
	Accumulators: { Accumulator }, -- Heartbeat 누적기 목록(Config 의 *Interval 키에서 계산)
	RemoteLimitPerSecond: { Total: number, ByRemote: { { Name: string, PerSecond: number } } }, -- 리모트별 제한(초당, 플레이어 한 명 기준) 합계. 기본값을 쓰는 리모트는 DefaultPerSecond
	Bottlenecks: { Bottleneck }, -- 점수 내림차순 순위(점수 = 예상 ÷ 예산 등 근거를 Evidence 에 적는다)
	Facts: { [string]: number }, -- 보고서 본문이 쓰는 계산 근거 숫자(이름은 renderMarkdown 참고)
	LogFields: { Server: { string }, Client: { string } }, -- Config.Perf.LogFields (붙여넣기 양식용)
}

----------------------------------------------------------------------
-- 입력 읽기
----------------------------------------------------------------------

function PerfBudget.vehiclePartUpperBound(
	total: number,
	limits: { [string]: number },
	maxima: { [string]: number }
): number
	local ordered = {}
	for category, parts in maxima do
		table.insert(ordered, { Parts = parts, Capacity = limits[category] or total })
	end
	table.sort(ordered, function(a, b)
		return a.Parts > b.Parts
	end)
	local remaining, count = total, 0
	for _, category in ordered do
		local occupied = math.min(remaining, category.Capacity)
		count += occupied * category.Parts
		remaining -= occupied
	end
	return count
end

local function listOf(tbl: any, key: string): { any }
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) == "table" then
		return value
	end
	return {}
end

local function numberAt(root: any, path: { string }, fallback: number): number
	local node: any = root
	for _, key in path do
		if type(node) ~= "table" then
			return fallback
		end
		node = node[key]
	end
	if type(node) == "number" and node == node then
		return node
	end
	return fallback
end

local function requireNumber(root: any, path: { string }): number
	local value = numberAt(root, path, -1)
	if value < 0 then
		error("PerfBudget: Config." .. table.concat(path, ".") .. " 가 없거나 음수다")
	end
	return value
end

local function sumLargest(counts: { number }, limit: number): number
	table.sort(counts, function(a, b)
		return a > b
	end)
	local total = 0
	for i = 1, math.min(limit, #counts) do
		total += counts[i]
	end
	return total
end

----------------------------------------------------------------------
-- Heartbeat 누적기 목록(소스에서 찾은 것. 간격은 Config 값을 읽는다)
----------------------------------------------------------------------

type AccumulatorSpec = { Name: string, Section: string, Path: { string }, Basis: string }

local ACCUMULATOR_SPECS: { AccumulatorSpec } = {
	{
		Name = "Destruction.Check",
		Section = "Destruction",
		Path = { "CheckInterval" },
		Basis = "건물·구조물 복구 시각 확인",
	},
	{
		Name = "Destruction.Contact",
		Section = "Destruction",
		Path = { "Contact", "TickInterval" },
		Basis = "괴수 몸 접촉 점검(틱당 조각 상한 Contact.MaxPiecesPerTick)",
	},
	{
		Name = "Destruction.DebrisFlush",
		Section = "Destruction",
		Path = { "Debris", "FlushInterval" },
		Basis = "떼어낸 조각을 모아 잔해 이벤트로 보내기",
	},
	{
		Name = "Vehicle.Default",
		Section = "Vehicle",
		Path = { "Default", "CheckInterval" },
		Basis = "기본 차량 방치·리스폰 타이머",
	},
	{
		Name = "Vehicle.Check",
		Section = "Vehicle",
		Path = { "Check", "CheckInterval" },
		Basis = "운전자 있는 차량 속도·위치 점검",
	},
	{
		Name = "Aircraft.Check",
		Section = "Aircraft",
		Path = { "Check", "CheckInterval" },
		Basis = "항공·함선 공용 점검·충돌 표본(같은 누적기)",
	},
	{
		Name = "Carrier.Repair",
		Section = "Carrier",
		Path = { "Repair", "Interval" },
		Basis = "항공모함 주변 아군 함선 수리 틱(틱당 MaxCarriersPerTick·MaxRepairsPerTick 상한)",
	},
	{
		Name = "Projectile.Vehicle",
		Section = "Projectile",
		Path = { "Vehicle", "TickInterval" },
		Basis = "차량 무기 재장전 완료 감지·상태 전송",
	},
	{
		Name = "Combat.Weapon",
		Section = "Combat",
		Path = { "WeaponTickInterval" },
		Basis = "무기 재장전 완료 감지·상태 전송",
	},
	{
		Name = "Combat.Regen",
		Section = "Combat",
		Path = { "RegenTickInterval" },
		Basis = "체력 회복·피격 감지",
	},
	{
		Name = "Detection",
		Section = "Detection",
		Path = { "TickInterval" },
		Basis = "괴수 × 인간 쌍 거리 비교(최대 약 900 쌍)",
	},
	{
		Name = "AntiAir",
		Section = "AntiAir",
		Path = { "TickInterval" },
		Basis = "방공 포탑 표적 선택·조준·발사 판단",
	},
	{
		Name = "Build.Alarm",
		Section = "Build",
		Path = { "Alarm", "CheckInterval" },
		Basis = "건설 경보 장치 점검",
	},
	{
		Name = "Monster.Regen",
		Section = "Monster",
		Path = { "Regen", "TickInterval" },
		Basis = "괴수 체력 회복 틱",
	},
	{
		Name = "Monster.Env",
		Section = "Monster",
		Path = { "EnvTickInterval" },
		Basis = "괴수 환경(바다·육지) 점검",
	},
	{
		Name = "Monster.Flight",
		Section = "Monster",
		Path = { "Flight", "CheckInterval" },
		Basis = "비행 괴수 속도·고도 점검",
	},
	{
		Name = "Radio.Service",
		Section = "Radio",
		Path = { "Service", "TickInterval" },
		Basis = "송신 시간 초과·빈 채널 정리·자격 조회·상태 푸시",
	},
	{
		Name = "Mod.Camo",
		Section = "Mod",
		Path = { "Camo", "TickInterval" },
		Basis = "위장막 샘플링 틱(틱당 MaxPerTick 대)",
	},
	{
		Name = "Farm.Refill",
		Section = "Farm",
		Path = { "Refill", "CheckInterval" },
		Basis = "파밍 지점 재충전 확인",
	},
	{ Name = "Base.Check", Section = "Base", Path = { "CheckInterval" }, Basis = "반파 기지 재건 시각 확인" },
	{
		Name = "Clan.Tick",
		Section = "Clan",
		Path = { "TickInterval" },
		Basis = "클랜 재조회·발행·복제 점검",
	},
	{ Name = "Data.Scheduler", Section = "Data", Path = { "SchedulerTick" }, Basis = "저장 스케줄러 점검" },
}

----------------------------------------------------------------------
-- 권고 문구(수치를 바꾸지 않는다: 밸런스는 사용자가 정한다)
----------------------------------------------------------------------

local RECOMMENDATIONS: { [string]: string } = {
	Map = "나무·도로 조각 수가 대부분이다. 모바일에서 문제면 나무 파트를 합치거나(MeshPart 하나로) 표시 거리 밖은 스트리밍에 맡기는 쪽을 검토한다(수치는 바꾸지 않았다).",
	Buildings = "건물은 평소 프록시 파트 하나라서 수가 적다. 늘리기 전에 PartsBuildings 예산과 MapBuild.Budget.MaxParts 를 함께 본다.",
	Pieces = "맞닿은 플레이스홀더 조각은 파트를 공유한다. 파괴가 집중되는 장면의 partsPieces 로 실제 파트 수를 확인한다.",
	Vehicles = "서버 소환 상한과 종류별 차체 파트 수, 클라이언트 한 명의 상세/간략 외형 파트 상한을 함께 확인한다.",
	Builds = "건설물 상한(Limits.MaxTotal)이 파트 수의 상한이다. 트립와이어는 기둥 파트가 더 붙는다.",
	Other = "정적으로 계산할 수 없다(캐릭터·방공 포탑·잔해 등). Studio 실측 PartsOther 로 확인한다.",
	Total = "전체 파트 수는 범주 합이다. 초과하면 가장 점수가 높은 범주부터 본다.",
}

local CATEGORY_TITLES: { [string]: string } = {
	Map = "맵 파트(도로·나무·기지)",
	Buildings = "건물 프록시 파트",
	Pieces = "분할 건물 조각",
	Vehicles = "차량 파트",
	Builds = "민간인 건설물 파트",
	Other = "기타 파트",
}

local CATEGORY_ORDER: { string } = { "Map", "Buildings", "Pieces", "Vehicles", "Builds", "Other" }

----------------------------------------------------------------------
-- estimate
----------------------------------------------------------------------

function PerfBudget.estimate(inputs: Inputs): Estimate
	local config: any = inputs.Config
	local plan: any = inputs.Plan
	local perf: any = config.Perf
	local budgets: any = perf.Budgets
	local grid: any = config.Destruction.Grid
	local fracture: any = config.Destruction.Fracture
	local manifest = inputs.Manifest
	local maxMergedHeight = requireNumber(fracture, { "MaxMergedPartHeight" })
	local stats: any = if type(plan) == "table" then plan.Stats else nil
	local facts: { [string]: number } = {}

	-- 맵(도로 선분·다리·나무·기지 파트), 건물 프록시
	local roads = numberAt(stats, { "Roads", "Segments" }, 0)
		+ numberAt(stats, { "Roads", "Bridges" }, 0)
		+ numberAt(stats, { "Roads", "Piers" }, 0)
	local trees = numberAt(stats, { "Trees" }, #listOf(plan, "Trees"))
	local baseParts, basePieces, basePieceParts = 0, 0, 0
	local bases = listOf(plan, "Bases")
	for _, base in bases do
		local structures = listOf(base, "Structures")
		baseParts += #structures + #listOf(base, "SpawnPads") + #listOf(base, "SummonPads")
		for _, structure in structures do
			local spec = manifest.specOfStructure(grid, structure)
			local count = manifest.pieceCount(grid, spec)
			basePieces += count
			basePieceParts += count - manifest.pairedPieceCount(maxMergedHeight, count, spec.Floors, spec.FloorHeight) / 2
		end
	end
	local buildings = listOf(plan, "Buildings")
	local buildingProxies = numberAt(stats, { "Buildings", "Total" }, #buildings)
	local fullyFractured = numberAt(stats, { "Buildings", "EstimatedParts" }, 0)

	-- 물리 파트 상한 = 짝(두 조각이 한 파트) + 짝 없는 조각. 둘을 합치면 (논리 조각 + 짝 없는 조각) / 2.
	-- 두 상한을 독립적으로 잡으면 어떤 건물이 분할되거나 각 짝의 일부가 파괴되어도 넘지 않는다.
	local maxLive = requireNumber(fracture, { "MaxLivePieces" })
	local maxBuildings = requireNumber(fracture, { "MaxFracturedBuildings" })
	local generalWorst = maxLive
	local generalPieceParts = maxLive
	if #buildings > 0 then
		local counts: { number } = {}
		local unpaired: { number } = {}
		for _, building in buildings do
			local spec = manifest.specOfBuilding(building)
			local count = manifest.pieceCount(grid, spec)
			table.insert(counts, count)
			table.insert(
				unpaired,
				count - manifest.pairedPieceCount(maxMergedHeight, count, spec.Floors, spec.FloorHeight)
			)
		end
		local topSum = sumLargest(counts, maxBuildings)
		-- RestorePlan 은 방금 피해를 입은 건물 하나가 상한보다 커도 분할을 유지한다.
		generalWorst = math.min(math.max(maxLive, counts[1]), topSum)
		generalPieceParts = math.min(generalWorst, math.floor((generalWorst + sumLargest(unpaired, maxBuildings)) / 2))
	end
	local piecesWorst = generalPieceParts + basePieceParts

	-- 차량·건설물(에셋에서 센 파트 수. 없으면 1 로 가정)
	local partFacts: PartFacts = inputs.PartFacts or {}
	local vehicleMaxParts = partFacts.VehicleMaxParts or 1
	local maxVehicles = requireNumber(config.Vehicle, { "Summon", "MaxTotalVehicles" })
	local serverVehicleParts = maxVehicles * vehicleMaxParts
	local localVehicleParts = 0
	local vehicleBasis = string.format("차량 상한 %d대 × 최대 %d 파트", maxVehicles, vehicleMaxParts)
	if partFacts.VehiclePartsByCategory then
		serverVehicleParts = PerfBudget.vehiclePartUpperBound(
			maxVehicles,
			config.Vehicle.Summon.MaxByCategory or {},
			partFacts.VehiclePartsByCategory
		)
		localVehicleParts = requireNumber(config.Equipment, { "Detail", "MaxLiveParts" })
		vehicleBasis = string.format(
			"서버 차체 %d 파트(전체 %d대 및 종류별 상한) + 클라이언트 상세/간략 외형 %d 파트",
			serverVehicleParts,
			maxVehicles,
			localVehicleParts
		)
	end
	local buildMaxParts = 1
	for _, count in partFacts.BuildKindParts or {} do
		buildMaxParts = math.max(buildMaxParts, count)
	end
	local maxBuilds = requireNumber(config.Build, { "Limits", "MaxTotal" })

	local mapBuildBudget = numberAt(config.MapBuild, { "Budget", "MaxParts" }, 0)
	local rowsByCategory: { [string]: PartRow } = {
		Map = {
			Category = "Map",
			Estimate = roads + trees + baseParts,
			Budget = budgets.PartsMap,
			Basis = string.format(
				"도로 선분·다리·교각 %d + 나무 %d + 기지 구조물·패드 %d (계획 통계)",
				roads,
				trees,
				baseParts
			),
		},
		Buildings = {
			Category = "Buildings",
			Estimate = buildingProxies,
			Budget = budgets.PartsBuildings,
			Basis = string.format(
				"건물 %d채 × 프록시 1파트(평소). 전부 분할되면 %d 조각(MaxLivePieces 가 막는다). MapBuild.Budget.MaxParts %d",
				buildingProxies,
				fullyFractured,
				mapBuildBudget
			),
		},
		Pieces = {
			Category = "Pieces",
			Estimate = piecesWorst,
			Budget = budgets.PartsPieces,
			Basis = string.format(
				"일반 건물 최대 %d 파트 + 기지 구조물 최대 %d 파트 (인접 층의 조각 쌍은 파트 하나를 공유)",
				generalPieceParts,
				basePieceParts
			),
		},
		Vehicles = {
			Category = "Vehicles",
			Estimate = serverVehicleParts + localVehicleParts,
			Budget = budgets.PartsVehicles,
			Basis = vehicleBasis,
		},
		Builds = {
			Category = "Builds",
			Estimate = maxBuilds * buildMaxParts,
			Budget = budgets.PartsBuilds,
			Basis = string.format("건설물 상한 %d개 × 종류별 최대 %d 파트", maxBuilds, buildMaxParts),
		},
		Other = {
			Category = "Other",
			Estimate = 0,
			Budget = budgets.PartsOther,
			Basis = "정적으로 계산하지 않는다(캐릭터·방공 포탑·잔해 등) — Studio 실측으로 확인",
		},
	}
	local rows: { PartRow } = {}
	local totalEstimate = 0
	for _, category in CATEGORY_ORDER do
		local row = rowsByCategory[category]
		table.insert(rows, row)
		totalEstimate += row.Estimate
	end

	-- Heartbeat 누적기
	local accumulators: { Accumulator } = {}
	for _, spec in ACCUMULATOR_SPECS do
		local interval = numberAt(config[spec.Section], spec.Path, -1)
		if interval > 0 then
			table.insert(accumulators, {
				Name = spec.Name,
				Interval = interval,
				Basis = string.format("Config.%s.%s — %s", spec.Section, table.concat(spec.Path, "."), spec.Basis),
			})
		end
	end
	table.sort(accumulators, function(a: Accumulator, b: Accumulator)
		if a.Interval ~= b.Interval then
			return a.Interval < b.Interval
		end
		return a.Name < b.Name
	end)

	-- 리모트 호출 제한(플레이어 한 명 기준, 초당)
	local defaultPerSecond = requireNumber(config.Net, { "RateLimit", "DefaultPerSecond" })
	local overrides: any = config.Net.RateLimitOverrides or {}
	local remoteNames = table.clone(inputs.Remotes)
	table.sort(remoteNames)
	local byRemote: { { Name: string, PerSecond: number } } = {}
	local remoteTotal = 0
	for _, name in remoteNames do
		local override: any = overrides[name]
		local perSecond = if type(override) == "table" and type(override.PerSecond) == "number"
			then override.PerSecond
			else defaultPerSecond
		table.insert(byRemote, { Name = name, PerSecond = perSecond })
		remoteTotal += perSecond
	end

	-- 병목 순위(점수 = 예상 ÷ 예산)
	local candidates: { Bottleneck } = {}
	for _, row in rows do
		if row.Budget > 0 and row.Estimate > 0 then
			table.insert(candidates, {
				Rank = 0,
				Title = CATEGORY_TITLES[row.Category],
				Score = row.Estimate / row.Budget,
				Evidence = string.format("예상 %d / 예산 %d — %s", row.Estimate, row.Budget, row.Basis),
				Recommendation = RECOMMENDATIONS[row.Category],
			})
		end
	end
	if budgets.PartsTotal > 0 then
		table.insert(candidates, {
			Rank = 0,
			Title = "전체 파트 수",
			Score = totalEstimate / budgets.PartsTotal,
			Evidence = string.format("범주 예상 합 %d / 예산 %d", totalEstimate, budgets.PartsTotal),
			Recommendation = RECOMMENDATIONS.Total,
		})
	end
	table.sort(candidates, function(a: Bottleneck, b: Bottleneck)
		if a.Score ~= b.Score then
			return a.Score > b.Score
		end
		return a.Title < b.Title
	end)
	for index, candidate in candidates do
		candidate.Rank = index
	end

	facts.MaxFracturedBuildings = maxBuildings
	facts.GeneralPiecesWorst = generalWorst
	facts.BasePiecesTotal = basePieces
	facts.BasePieceParts = basePieceParts
	facts.BaseCount = #bases
	facts.BuildingCount = buildingProxies
	facts.MapBuildMaxParts = mapBuildBudget
	facts.MaxTotalVehicles = maxVehicles
	facts.VehicleMaxParts = vehicleMaxParts
	facts.MaxTotalBuilds = maxBuilds
	facts.BuildMaxParts = buildMaxParts
	facts.DefaultPerSecond = defaultPerSecond
	facts.RemoteBudget = budgets.RemoteCallsPerSecond

	local logFields: any = perf.LogFields or {}
	return {
		Parts = rows,
		PartsTotal = { Estimate = totalEstimate, Budget = budgets.PartsTotal },
		PiecesPerBase = if #bases > 0 then math.ceil(basePieces / #bases) else 0,
		FullyFracturedPieces = fullyFractured,
		MaxLivePieces = maxLive,
		Accumulators = accumulators,
		RemoteLimitPerSecond = { Total = remoteTotal, ByRemote = byRemote },
		Bottlenecks = candidates,
		Facts = facts,
		LogFields = { Server = table.clone(logFields.Server or {}), Client = table.clone(logFields.Client or {}) },
	}
end

----------------------------------------------------------------------
-- renderMarkdown
----------------------------------------------------------------------

local function percent(estimate: number, budget: number): string
	if budget <= 0 then
		return "-"
	end
	return string.format("%.0f%%", estimate / budget * 100)
end

local function cell(text: string): string
	local replaced = string.gsub(text, "|", "/")
	replaced = string.gsub(replaced, "\n", " ")
	return replaced
end

-- 붙여넣기 칸을 다시 찾을 수 있게 하는 표지(tools/perf/lib/Preserve 가 이 사이의 내용을 보존한다)
PerfBudget.PASTE_BEGIN = "<!-- PERF-PASTE-BEGIN -->"
PerfBudget.PASTE_END = "<!-- PERF-PASTE-END -->"

local function pasteTable(label: string, fields: { string }): { string }
	local lines: { string } = {}
	table.insert(lines, "### " .. label)
	table.insert(lines, "")
	table.insert(
		lines,
		"| 측정 시각 | 장면 | 인원 | " .. table.concat(fields, " | ") .. " | c.* (상위 카운터) |"
	)
	local separator = "|---|---|---|"
	for _ = 1, #fields + 1 do
		separator ..= "---|"
	end
	table.insert(lines, separator)
	table.insert(lines, "| | | |" .. string.rep(" |", #fields + 1))
	table.insert(lines, "")
	return lines
end

function PerfBudget.renderMarkdown(estimate: Estimate): string
	local out: { string } = {}
	local function add(line: string)
		table.insert(out, line)
	end
	local facts = estimate.Facts

	add("# 성능 보고 (13단계)")
	add("")
	add(
		"> 이 문서의 1~4절은 `lune run tools/perf/budget` 이 **설정(Config)과 맵 계획에서 계산한 상한·예상**을 쓴 것이다(측정값이 아니다). 같은 설정이면 같은 문서가 나온다(날짜 없음)."
	)
	add(
		"> 차량 파트 예상치는 월드에 배치되는 서버 차체와 클라이언트 한 명의 상세/간략 외형 상한을 합산한다. 보관용 Rojo 모델과 상점 미리보기는 월드 차량 합계와 별도로 존재한다. 도구를 다시 돌려도 5절의 Studio 실측 내용은 보존된다."
	)
	add("")

	add("## 1. 요약: 상위 병목 순위")
	add("")
	add(
		"점수 = 예상 ÷ 예산(1.0 이상이면 예산 초과 가능). 최악·상한 가정이라 실제 플레이에서는 이보다 낮다."
	)
	add("")
	add("| 순위 | 병목 | 점수 | 근거 | 권고 |")
	add("|---|---|---|---|---|")
	for _, bottleneck in estimate.Bottlenecks do
		add(
			string.format(
				"| %d | %s | %.2f | %s | %s |",
				bottleneck.Rank,
				cell(bottleneck.Title),
				bottleneck.Score,
				cell(bottleneck.Evidence),
				cell(bottleneck.Recommendation)
			)
		)
	end
	add("")

	add("## 2. 정적 예산: 파트 수")
	add("")
	add("| 범주 | 예상(최악) | 예산 | 비율 | 근거 |")
	add("|---|---|---|---|---|")
	for _, row in estimate.Parts do
		add(
			string.format(
				"| %s | %d | %d | %s | %s |",
				CATEGORY_TITLES[row.Category] or row.Category,
				row.Estimate,
				row.Budget,
				percent(row.Estimate, row.Budget),
				cell(row.Basis)
			)
		)
	end
	add(
		string.format(
			"| **전체** | %d | %d | %s | 범주 예상의 합 |",
			estimate.PartsTotal.Estimate,
			estimate.PartsTotal.Budget,
			percent(estimate.PartsTotal.Estimate, estimate.PartsTotal.Budget)
		)
	)
	add("")
	add(
		string.format(
			"- 건물이 전부 분할된다고 가정한 조각 수(3a 예상 파트 수): **%d**. 분할 건물 조각 상한(`Destruction.Fracture.MaxLivePieces`): **%d** (전체 분할 조각의 %s). 상한이 없으면 예산을 크게 넘으므로 이 상한은 필수다.",
			estimate.FullyFracturedPieces,
			estimate.MaxLivePieces,
			percent(estimate.MaxLivePieces, estimate.FullyFracturedPieces)
		)
	)
	add(
		string.format(
			"- 동시에 분할되는 일반 건물 수 상한(`MaxFracturedBuildings`): %d채. 조각이 가장 많은 건물부터 그만큼 분할돼도 합은 %d 조각이다.",
			facts.MaxFracturedBuildings or 0,
			facts.GeneralPiecesWorst or 0
		)
	)
	add(
		string.format(
			"- 기지 %d곳의 구조물은 논리 조각 %d개, 파트 최대 %d개(기지 한 곳당 논리 조각 평균 약 %d개)다. 기지 구조물은 `MaxLivePieces` 에 세지 않는다.",
			facts.BaseCount or 0,
			facts.BasePiecesTotal or 0,
			facts.BasePieceParts or 0,
			estimate.PiecesPerBase
		)
	)
	add(
		string.format(
			"- 맵 파트 상한(`MapBuild.Budget.MaxParts`): %d. 맵·건물 예상 합 %d.",
			facts.MapBuildMaxParts or 0,
			(estimate.Parts[1] and estimate.Parts[1].Estimate or 0)
				+ (estimate.Parts[2] and estimate.Parts[2].Estimate or 0)
		)
	)
	add("")

	add("## 3. 스크립트 부하")
	add("")
	add("### Heartbeat 누적기(서버)")
	add("")
	add(
		"간격이 짧은 순서. 초당 실행 = 1 ÷ 간격. 한 누적기는 간격마다 한 번 일하고 나머지 프레임은 덧셈만 한다."
	)
	add("")
	add("| 이름 | 간격(초) | 초당 실행 | 근거 |")
	add("|---|---|---|---|")
	for _, accumulator in estimate.Accumulators do
		add(
			string.format(
				"| %s | %s | %s | %s |",
				accumulator.Name,
				string.format("%g", accumulator.Interval),
				string.format("%g", 1 / accumulator.Interval),
				cell(accumulator.Basis)
			)
		)
	end
	add("")
	add("### 리모트 호출 제한(플레이어 한 명이 한도까지 부를 때, 초당)")
	add("")
	add(
		string.format(
			"합계 **%g** 회/초 (Names.Remote 전체 %d개 — 서버→클라이언트 방송 리모트도 기본값으로 들어 있어 과대 추정이다. 개별 설정이 없으면 기본 %g). 서버 전체 예산 `Perf.Budgets.RemoteCallsPerSecond` = %g 와 비교하려면 이 값에 접속 인원을 곱해 보아야 하지만, 실제 호출은 한도보다 훨씬 적다(실측 `remotePerSec` 로 확인).",
			estimate.RemoteLimitPerSecond.Total,
			#estimate.RemoteLimitPerSecond.ByRemote,
			facts.DefaultPerSecond or 0,
			facts.RemoteBudget or 0
		)
	)
	add("")
	add("| 리모트 | 초당 한도 |")
	add("|---|---|")
	for _, entry in estimate.RemoteLimitPerSecond.ByRemote do
		add(string.format("| %s | %g |", entry.Name, entry.PerSecond))
	end
	add("")

	add("## 4. 권고")
	add("")
	local seen: { [string]: boolean } = {}
	for _, bottleneck in estimate.Bottlenecks do
		if not seen[bottleneck.Recommendation] then
			seen[bottleneck.Recommendation] = true
			add(string.format("- **%s**: %s", bottleneck.Title, bottleneck.Recommendation))
		end
	end
	add(
		"- **Heartbeat 누적기 간격**: 간격이 0.25초 이하인 누적기가 여럿이면 같은 간격끼리 한 틱에 모으는 것을 검토한다(동작은 그대로, 틱 수만 줄인다). 실측에서 `hbAvgMs` 가 문제일 때만."
	)
	add(
		"- **스트리밍·이름표 거리**: 스트리밍 반경은 클라이언트가 바꿀 수 없다(서버 설정). 이름표(BillboardGui)는 서버가 만드는 플레이스홀더라 거리 제한 대상이 없다 — 필요하면 서버 쪽 `StreamingTargetRadius` 조정을 검토한다."
	)
	add("")

	add("## 5. Studio 실측 붙여넣기")
	add("")
	add(
		"Studio 에서 `Config.Debug.Perf.ServerLog`·`ClientLog` 를 `true` 로 켜고 플레이한 뒤 Output 에서 `[PERF]` 로 걸러 아래 표에 붙여 넣는다. Claude 가 `PerfReport.rank` 로 순위를 다시 계산한다."
	)
	add("")
	add(PerfBudget.PASTE_BEGIN)
	add("")
	for _, line in pasteTable("서버 `[PERF] server` 한 줄", estimate.LogFields.Server) do
		add(line)
	end
	for _, line in pasteTable("클라이언트 `[PERF] client` 한 줄", estimate.LogFields.Client) do
		add(line)
	end
	add(PerfBudget.PASTE_END)
	add("")
	return table.concat(out, "\n")
end

return PerfBudget
