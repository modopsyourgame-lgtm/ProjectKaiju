--!nonstrict
-- 13-나 Logic/PerfBudget(정적 예산) + tools/perf/lib(Preserve·AssetParts) 스펙. 계약: docs/stages/stage-12-13.md §3.6.
-- 사양: "13. 성능 점검: 파트 수와 스크립트 부하를 로그로 측정하고 상위 병목을 보고" / 계약 문장:
--   "정적 예산: 범주별 파트 표(맵·건물·조각·차량·건설물·기타: 예상·예산·근거) — 3a 예상 파트 수·MaxLivePieces·MaxFracturedBuildings·기지 구조물 조각 수 추정" ·
--   "스크립트 부하: Heartbeat 누적기 목록, 리모트 호출 제한 합계(리모트별 RateLimitOverrides 또는 기본)" · "점수 내림차순 순위" · "같은 입력이면 같은 출력(날짜 없음)" ·
--   "수치는 Config 에서 읽고 문서에 직접 쓰지 않은 값은 만들지 않는다" · "5절 Studio 실측 붙여넣기 칸".
-- 도구 실행(lune run tools/perf/budget)은 수동이다(게이트에 넣지 않는다). 여기서는 작은 가짜 입력으로 순수 규칙만 확인한다.
local PerfBudget = require("../../../src/shared/Logic/PerfBudget")
local Preserve = require("../../../tools/perf/lib/Preserve")
local AssetParts = require("../../../tools/perf/lib/AssetParts")

return function(t)
	local expect = t.expect
	local Manifest = t.load("shared/Logic/BuildingManifest")
	local PERF = t.load("shared/Config/Perf")

	local GRID = { PieceWidth = 8, WallThickness = 4, SupportSpread = 1, StructureFloorHeight = 12 } -- 시험용 격자(게임 수치 아님)

	local function building(w, d, floors)
		return { Kind = "Building", Size = { w = w, d = d }, Floors = floors, FloorHeight = 4 }
	end

	local function piecesOfBuilding(b)
		return Manifest.pieceCount(
			GRID,
			Manifest.specOfBuilding({ Kind = "K", Size = b.Size, Floors = b.Floors, FloorHeight = b.FloorHeight })
		)
	end

	-- 작은 가짜 입력. extra(inputs) 로 덮어쓴다.
	local function newInputs(extra)
		local inputs = {
			Manifest = Manifest,
			Plan = {
				Stats = {
					Roads = { Segments = 10, Bridges = 2 },
					Trees = 100,
					Buildings = { Total = 3, EstimatedParts = 999 },
				},
				Buildings = { building(20, 20, 2), building(40, 30, 3), building(10, 10, 1) },
				Bases = {
					{
						Structures = {
							{ Kind = "S", Size = { w = 20, d = 10, h = 24 } },
							{ Kind = "S", Size = { w = 8, d = 8, h = 5 } },
						},
						SpawnPads = { {} },
						SummonPads = { {}, {} },
					},
					{
						Structures = { { Kind = "S", Size = { w = 30, d = 30, h = 12 } } },
						SpawnPads = {},
						SummonPads = {},
					},
				},
			},
			Config = {
				Perf = PERF,
				Destruction = {
					Grid = GRID,
					Fracture = { MaxLivePieces = 100000, MaxFracturedBuildings = 2, MaxMergedPartHeight = 0 },
					CheckInterval = 1,
					Contact = { TickInterval = 0.25 },
				},
				Vehicle = { Summon = { MaxTotalVehicles = 10 } },
				Build = { Limits = { MaxTotal = 5 } },
				Net = {
					RateLimit = { DefaultPerSecond = 20 },
					RateLimitOverrides = { ["Slow.Call"] = { PerSecond = 1 } },
				},
				MapBuild = { Budget = { MaxParts = 1000 } },
				Detection = { TickInterval = 0.25 },
				Base = { CheckInterval = 1 },
			},
			Remotes = { "Slow.Call", "Other.Call", "Third.Call" },
			PartFacts = { VehicleMaxParts = 6, BuildKindParts = { Wall = 1, Tripwire = 3 } },
		}
		if extra ~= nil then
			extra(inputs)
		end
		return inputs
	end

	local function rowOf(estimate, category)
		for _, row in estimate.Parts do
			if row.Category == category then
				return row
			end
		end
		return nil
	end

	t.describe("파트 예상(범주별)", function()
		t.test("6개 범주가 정해진 순서로 나오고 예산은 Config.Perf.Budgets 에서 읽는다", function()
			local estimate = PerfBudget.estimate(newInputs())
			local names = {}
			for _, row in estimate.Parts do
				table.insert(names, row.Category)
			end
			expect(names).toEqual({ "Map", "Buildings", "Pieces", "Vehicles", "Builds", "Other" })
			expect(rowOf(estimate, "Map").Budget).toBe(PERF.Budgets.PartsMap)
			expect(rowOf(estimate, "Pieces").Budget).toBe(PERF.Budgets.PartsPieces)
			expect(rowOf(estimate, "Other").Budget).toBe(PERF.Budgets.PartsOther)
		end)

		t.test(
			"맵 = 도로 선분 + 다리 + 나무 + 기지 구조물·패드, 건물 = 평소 프록시 1파트씩",
			function()
				local estimate = PerfBudget.estimate(newInputs())
				expect(rowOf(estimate, "Map").Estimate).toBe(10 + 2 + 100 + (2 + 1 + 2) + (1 + 0 + 0))
				expect(rowOf(estimate, "Buildings").Estimate).toBe(3)
				expect(estimate.FullyFracturedPieces).toBe(999) -- Plan.Stats.Buildings.EstimatedParts 그대로
			end
		)

		t.test(
			"차량 = 상한 대수 × 최대 파트 수, 건설물 = 상한 × 종류별 최대 파트 수(에셋 정보가 없으면 1)",
			function()
				local estimate = PerfBudget.estimate(newInputs())
				expect(rowOf(estimate, "Vehicles").Estimate).toBe(10 * 6)
				expect(rowOf(estimate, "Builds").Estimate).toBe(5 * 3)
				local bare = PerfBudget.estimate(newInputs(function(i)
					i.PartFacts = nil
				end))
				expect(rowOf(bare, "Vehicles").Estimate).toBe(10)
				expect(rowOf(bare, "Builds").Estimate).toBe(5)
			end
		)

		t.test("기타는 정적으로 계산하지 않는다(0), 전체 = 범주 합", function()
			local estimate = PerfBudget.estimate(newInputs())
			expect(rowOf(estimate, "Other").Estimate).toBe(0)
			local sum = 0
			for _, row in estimate.Parts do
				sum += row.Estimate
			end
			expect(estimate.PartsTotal.Estimate).toBe(sum)
			expect(estimate.PartsTotal.Budget).toBe(PERF.Budgets.PartsTotal)
		end)

		t.test(
			"조각 수 식이 실제 BuildingManifest.pieceCount 와 같다(구조물: 층 수 = ceil(높이 / 층 높이))",
			function()
				local sizes =
					{ { 8, 8, 12 }, { 20, 10, 24 }, { 31, 17, 5 }, { 90, 12, 40 }, { 3, 40, 7 }, { 8, 8, 0.5 } }
				for _, size in sizes do
					local w, d, h = size[1], size[2], size[3]
					local estimate = PerfBudget.estimate(newInputs(function(i)
						i.Plan.Bases = { { Structures = { { Kind = "S", Size = { w = w, d = d, h = h } } } } }
					end))
					local expected = Manifest.pieceCount(
						GRID,
						Manifest.specOfStructure(GRID, { Kind = "S", Size = { w = w, d = d, h = h } })
					)
					expect(estimate.Facts.BasePiecesTotal).toBe(expected)
					expect(estimate.PiecesPerBase).toBe(expected)
				end
			end
		)

		t.test(
			"건물 조각 수도 실제 pieceCount 와 같다: 조각이 많은 MaxFracturedBuildings 채의 합",
			function()
				local inputs = newInputs()
				local counts = {}
				for _, b in inputs.Plan.Buildings do
					table.insert(counts, piecesOfBuilding(b))
				end
				table.sort(counts, function(a, b)
					return a > b
				end)
				local estimate = PerfBudget.estimate(inputs)
				expect(estimate.Facts.GeneralPiecesWorst).toBe(counts[1] + counts[2]) -- MaxFracturedBuildings = 2
			end
		)

		t.test("MaxLivePieces 가 더 작으면 그 값이 상한이다(경계: 같으면 같은 값)", function()
			local inputs = newInputs()
			local total = piecesOfBuilding(inputs.Plan.Buildings[2]) + piecesOfBuilding(inputs.Plan.Buildings[1])
			local capped = PerfBudget.estimate(newInputs(function(i)
				i.Config.Destruction.Fracture.MaxLivePieces = total - 1
			end))
			expect(capped.Facts.GeneralPiecesWorst).toBe(total - 1)
			local equal = PerfBudget.estimate(newInputs(function(i)
				i.Config.Destruction.Fracture.MaxLivePieces = total
			end))
			expect(equal.Facts.GeneralPiecesWorst).toBe(total)
			expect(equal.MaxLivePieces).toBe(total)
		end)

		t.test(
			"파트 예산은 인접 층 조각 쌍을 한 번만 세고 홀수 층과 기지 구조물도 포함한다",
			function()
				local estimate = PerfBudget.estimate(newInputs(function(i)
					i.Plan.Buildings = { building(20, 20, 2), building(20, 20, 3), building(20, 20, 1) }
					i.Plan.Bases = { { Structures = { { Kind = "S", Size = { w = 20, d = 20, h = 24 } } } } }
					i.Config.Destruction.Fracture.MaxLivePieces = 44
					i.Config.Destruction.Fracture.MaxMergedPartHeight = 24
				end))
				local floor = piecesOfBuilding(building(20, 20, 1))
				expect(estimate.Facts.GeneralPiecesWorst).toBe(44)
				expect(estimate.Facts.BasePiecesTotal).toBe(2 * floor)
				expect(estimate.Facts.BasePieceParts).toBe(floor)
				expect(rowOf(estimate, "Pieces").Estimate).toBe(math.floor(44 / 2) + 2 * floor)
			end
		)

		t.test("복구 규칙이 보존하는 한도보다 큰 단일 건물도 예산에 반영한다", function()
			local estimate = PerfBudget.estimate(newInputs(function(i)
				i.Plan.Buildings = { building(20, 20, 3) }
				i.Config.Destruction.Fracture.MaxLivePieces = 1
				i.Config.Destruction.Fracture.MaxMergedPartHeight = 8
			end))
			local floor = piecesOfBuilding(building(20, 20, 1))
			expect(estimate.Facts.GeneralPiecesWorst).toBe(3 * floor)
			expect(rowOf(estimate, "Pieces").Estimate).toBe(2 * floor + estimate.Facts.BasePieceParts)
		end)

		t.test(
			"조각 행 = 일반 건물 최악 + 기지 구조물 전부 분할(기지 구조물은 MaxLivePieces 에 세지 않는다)",
			function()
				local estimate = PerfBudget.estimate(newInputs())
				expect(rowOf(estimate, "Pieces").Estimate).toBe(
					estimate.Facts.GeneralPiecesWorst + estimate.Facts.BasePiecesTotal
				)
				expect(estimate.PiecesPerBase).toBe(math.ceil(estimate.Facts.BasePiecesTotal / 2))
			end
		)

		t.test(
			"건물 목록이 없으면 MaxLivePieces, 기지가 없으면 PiecesPerBase 0(0 으로 나누지 않는다)",
			function()
				local estimate = PerfBudget.estimate(newInputs(function(i)
					i.Plan.Buildings = nil
					i.Plan.Bases = nil
				end))
				expect(estimate.Facts.GeneralPiecesWorst).toBe(100000)
				expect(estimate.PiecesPerBase).toBe(0)
				expect(rowOf(estimate, "Map").Estimate).toBe(10 + 2 + 100)
			end
		)

		t.test("필수 Config 키가 없으면 키 이름이 든 오류", function()
			local ok, err = pcall(
				PerfBudget.estimate,
				newInputs(function(i)
					i.Config.Destruction.Fracture.MaxLivePieces = nil
				end)
			)
			expect(ok).toBe(false)
			expect(string.find(tostring(err), "MaxLivePieces", 1, true)).never.toBeNil()
			local ok2, err2 = pcall(
				PerfBudget.estimate,
				newInputs(function(i)
					i.Config.Vehicle.Summon.MaxTotalVehicles = nil
				end)
			)
			expect(ok2).toBe(false)
			expect(string.find(tostring(err2), "MaxTotalVehicles", 1, true)).never.toBeNil()
		end)
	end)

	t.describe("병목 순위", function()
		t.test(
			"점수 = 예상 ÷ 예산, 내림차순, 순위는 1 부터 연속, 예상 0 인 범주는 제외",
			function()
				local estimate = PerfBudget.estimate(newInputs())
				local ranks = estimate.Bottlenecks
				expect(#ranks).toBeGreaterThan(2)
				for index, bottleneck in ranks do
					expect(bottleneck.Rank).toBe(index)
					if index > 1 then
						expect(ranks[index - 1].Score >= bottleneck.Score).toBe(true)
					end
					expect(bottleneck.Evidence ~= "").toBe(true)
					expect(bottleneck.Recommendation ~= "").toBe(true)
				end
				for _, bottleneck in ranks do
					expect(string.find(bottleneck.Title, "기타", 1, true)).toBeNil()
				end
			end
		)

		t.test("예산을 줄이면 그 범주 점수가 올라 순위가 바뀐다", function()
			local before = PerfBudget.estimate(newInputs())
			local after = PerfBudget.estimate(newInputs(function(i)
				i.Config.Perf = table.clone(PERF)
				i.Config.Perf.Budgets = table.clone(PERF.Budgets)
				i.Config.Perf.Budgets.PartsBuilds = 1
			end))
			expect(after.Bottlenecks[1].Title).toBe("민간인 건설물 파트")
			expect(after.Bottlenecks[1].Score).toBe(15)
			expect(before.Bottlenecks[1].Title).never.toBe("민간인 건설물 파트")
		end)
	end)

	t.describe("스크립트 부하", function()
		t.test("Heartbeat 누적기: Config 에 있는 간격만, 간격이 짧은 순(같으면 이름순)", function()
			local estimate = PerfBudget.estimate(newInputs())
			local names, intervals = {}, {}
			for _, accumulator in estimate.Accumulators do
				table.insert(names, accumulator.Name)
				table.insert(intervals, accumulator.Interval)
				expect(string.find(accumulator.Basis, "Config.", 1, true)).never.toBeNil()
			end
			expect(names).toEqual({ "Destruction.Contact", "Detection", "Base.Check", "Destruction.Check" })
			expect(intervals).toEqual({ 0.25, 0.25, 1, 1 })
		end)

		t.test("0 이하 간격은 누적기가 아니다", function()
			local estimate = PerfBudget.estimate(newInputs(function(i)
				i.Config.Detection.TickInterval = 0
				i.Config.Base.CheckInterval = -1
			end))
			expect(#estimate.Accumulators).toBe(2)
		end)

		t.test("리모트 제한 합계: 개별 설정이 있으면 그 값, 없으면 기본값. 이름순", function()
			local estimate = PerfBudget.estimate(newInputs())
			expect(estimate.RemoteLimitPerSecond.Total).toBe(1 + 20 + 20)
			expect(estimate.RemoteLimitPerSecond.ByRemote).toEqual({
				{ Name = "Other.Call", PerSecond = 20 },
				{ Name = "Slow.Call", PerSecond = 1 },
				{ Name = "Third.Call", PerSecond = 20 },
			})
		end)

		t.test("입력(Remotes)을 바꾸지 않는다", function()
			local inputs = newInputs()
			PerfBudget.estimate(inputs)
			expect(inputs.Remotes).toEqual({ "Slow.Call", "Other.Call", "Third.Call" })
		end)
	end)

	t.describe("renderMarkdown", function()
		t.test("같은 입력이면 같은 출력이고 날짜·시각이 없다", function()
			local a = PerfBudget.renderMarkdown(PerfBudget.estimate(newInputs()))
			local b = PerfBudget.renderMarkdown(PerfBudget.estimate(newInputs()))
			expect(a).toBe(b)
			expect(string.find(a, "%d%d%d%d[-/.]%d%d[-/.]%d%d")).toBeNil()
		end)

		t.test(
			"1~5절 제목과 붙여넣기 표지가 있고, 5절 표에 로그 필드가 전부 열로 있다",
			function()
				local text = PerfBudget.renderMarkdown(PerfBudget.estimate(newInputs()))
				for _, heading in { "## 1. ", "## 2. ", "## 3. ", "## 4. ", "## 5. " } do
					expect(string.find(text, heading, 1, true)).never.toBeNil()
				end
				expect(string.find(text, PerfBudget.PASTE_BEGIN, 1, true)).never.toBeNil()
				expect(string.find(text, PerfBudget.PASTE_END, 1, true)).never.toBeNil()
				for _, field in PERF.LogFields.Server do
					expect(string.find(text, " " .. field .. " ", 1, true)).never.toBeNil()
				end
				for _, field in PERF.LogFields.Client do
					expect(string.find(text, " " .. field .. " ", 1, true)).never.toBeNil()
				end
			end
		)

		t.test("표의 모든 줄은 같은 표 안에서 열 수가 같다(근거 글의 | 는 바뀐다)", function()
			local estimate = PerfBudget.estimate(newInputs(function(i)
				i.Plan.Stats.Trees = 100
			end))
			estimate.Bottlenecks[1].Evidence = "a | b"
			local text = PerfBudget.renderMarkdown(estimate)
			local columns = nil
			for line in string.gmatch(text .. "\n", "(.-)\n") do
				if string.sub(line, 1, 1) == "|" then
					local count = select(2, string.gsub(line, "|", "|"))
					if columns ~= nil then
						expect(count).toBe(columns)
					end
					columns = count
				else
					columns = nil
				end
			end
		end)

		t.test("순위 표의 첫 줄이 점수가 가장 큰 병목이다", function()
			local estimate = PerfBudget.estimate(newInputs())
			local text = PerfBudget.renderMarkdown(estimate)
			local firstRow = string.match(text, "\n(| 1 | [^\n]*)\n")
			expect(string.find(firstRow, "| 1 | " .. estimate.Bottlenecks[1].Title, 1, true)).never.toBeNil()
		end)
	end)

	t.describe("tools/perf/lib", function()
		local BEGIN, END = PerfBudget.PASTE_BEGIN, PerfBudget.PASTE_END

		t.test(
			"Preserve.merge: 새 문서의 붙여넣기 구간을 기존 문서의 것으로 바꾼다(앞뒤 본문은 새 것)",
			function()
				local old = "옛 본문\n" .. BEGIN .. "\n사용자가 붙인 로그\n" .. END .. "\n옛 꼬리"
				local new = "새 본문\n" .. BEGIN .. "\n빈 양식\n" .. END .. "\n새 꼬리"
				expect(Preserve.merge(old, new, BEGIN, END)).toBe(
					"새 본문\n" .. BEGIN .. "\n사용자가 붙인 로그\n" .. END .. "\n새 꼬리"
				)
			end
		)

		t.test(
			"Preserve.merge: 기존 문서가 없거나 표지가 없거나 순서가 틀리면 새 문서 그대로",
			function()
				local new = "새 본문\n" .. BEGIN .. "\n빈 양식\n" .. END
				expect(Preserve.merge(nil, new, BEGIN, END)).toBe(new)
				expect(Preserve.merge("표지 없음", new, BEGIN, END)).toBe(new)
				expect(Preserve.merge(END .. "\n" .. BEGIN, new, BEGIN, END)).toBe(new)
				expect(Preserve.merge("x " .. BEGIN .. " 끝 표지 없음", new, BEGIN, END)).toBe(new)
				expect(Preserve.merge("x " .. BEGIN .. " " .. END, "새 문서에는 표지 없음", BEGIN, END)).toBe(
					"새 문서에는 표지 없음"
				)
			end
		)

		t.test("Preserve.merge: 실제 renderMarkdown 문서 두 번 → 붙인 내용이 남는다", function()
			local doc = PerfBudget.renderMarkdown(PerfBudget.estimate(newInputs()))
			local edited = string.gsub(doc, "(| | | |)", "| 12:00 | 시가지 | 3 |", 1)
			local merged = Preserve.merge(edited, doc, BEGIN, END)
			expect(merged).toBe(edited)
			expect(string.find(merged, "시가지", 1, true)).never.toBeNil()
		end)

		t.test("AssetParts.partsOf: 몸체 1 + Part·Seat·VehicleSeat, Attachment 는 세지 않는다", function()
			local spec = {
				Parts = {
					{ Kind = "VehicleSeat" },
					{ Kind = "Seat" },
					{ Kind = "Part" },
					{ Kind = "Attachment" },
				},
			}
			expect(AssetParts.partsOf(spec)).toBe(4)
			expect(AssetParts.partsOf({})).toBe(1)
			expect(AssetParts.partsOf(nil)).toBe(1)
		end)

		t.test("AssetParts.maxParts·byBuildKind", function()
			local assets = { A = { Parts = { { Kind = "Part" }, { Kind = "Part" } } }, B = {} }
			expect(AssetParts.maxParts(assets)).toBe(3)
			expect(AssetParts.maxParts({})).toBe(1)
			expect(AssetParts.byBuildKind({ Wall = { AssetId = "B" }, Wire = { AssetId = "A" } }, assets)).toEqual({
				Wall = 1,
				Wire = 3,
			})
		end)
	end)
end
