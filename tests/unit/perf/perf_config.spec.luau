--!nonstrict
-- 13단계 Config.Perf 일관성 스펙. 계약: docs/stages/stage-12-13.md §4·§9.
-- 계약 문장: "예산 ≥ 기존 상한과 일관: PartsPieces == MaxLivePieces, Levels.Over ≥ Warn" · "Debug.Perf.{ServerLog, ClientLog}(라이브 기본 false)" ·
--   "Config.Perf.Budgets 키가 PerfReport 예산 키이고 경고 문구 라벨(Config.Strings.Perf.Labels)이 있다" · "Sources 는 ctx.Services 이름(서비스끼리 require 하지 않는다)" · "모든 수치는 Config".
local fs = require("@lune/fs")

return function(t)
	local expect = t.expect
	local Perf = t.load("shared/Config/Perf")
	local Debug = t.load("shared/Config/Debug")
	local Destruction = t.load("shared/Config/Destruction")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Strings = t.load("shared/Config/Strings")
	local Names = t.load("shared/Names")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	t.describe("예산", function()
		t.test("조각 예산 == Destruction.Fracture.MaxLivePieces (분할 건물 조각 상한과 같다)", function()
			expect(Perf.Budgets.PartsPieces).toBe(Destruction.Fracture.MaxLivePieces)
		end)

		t.test("맵 + 건물 예산은 3b 맵 파트 상한(MapBuild.Budget.MaxParts)을 넘지 않는다", function()
			expect(Perf.Budgets.PartsMap + Perf.Budgets.PartsBuildings <= MapBuild.Budget.MaxParts).toBe(true)
		end)

		t.test("범주별 파트 예산의 합은 전체 파트 예산 이하다", function()
			local B = Perf.Budgets
			local sum = B.PartsMap + B.PartsBuildings + B.PartsPieces + B.PartsVehicles + B.PartsBuilds + B.PartsOther
			expect(sum <= B.PartsTotal).toBe(true)
		end)

		t.test(
			"모든 예산은 0 보다 큰 유한한 수이고, 경고 라벨이 있다(라벨만 있고 예산이 없는 키도 없다)",
			function()
				for key, value in Perf.Budgets do
					expect(isPositive(value)).toBe(true)
					expect(type(Strings.Perf.Labels[key])).toBe("string")
				end
				for key in Strings.Perf.Labels do
					expect(Perf.Budgets[key]).never.toBeNil()
				end
			end
		)

		t.test(
			"모바일 프레임 예산은 PC 보다 느슨하고(시간이 더 길다), 최대 프레임은 평균보다 크다",
			function()
				expect(Perf.Budgets.ClientFrameMobileAvgMs > Perf.Budgets.ClientFrameAvgMs).toBe(true)
				expect(Perf.Budgets.ClientFrameMaxMs > Perf.Budgets.ClientFrameMobileAvgMs).toBe(true)
				expect(Perf.Budgets.ServerHeartbeatMaxMs > Perf.Budgets.ServerHeartbeatAvgMs).toBe(true)
			end
		)
	end)

	t.describe("경고 단계", function()
		t.test("0 < Warn <= Over (Warn 이 Over 보다 크면 주의 단계가 사라진다)", function()
			expect(Perf.Levels.Warn > 0).toBe(true)
			expect(Perf.Levels.Over >= Perf.Levels.Warn).toBe(true)
		end)

		t.test("경고 문구 서식이 인자 4개(이름·값·예산·비율)를 받는다", function()
			for _, key in { "WarnLine", "OverLine" } do
				local ok = pcall(string.format, Strings.Perf[key], "a", "b", "c", 50)
				expect(ok).toBe(true)
			end
		end)
	end)

	t.describe("기본 꺼짐과 측정 간격", function()
		t.test(
			"라이브 기본은 서버·클라이언트 로그 모두 꺼짐(Heartbeat 연결을 만들지 않는다)",
			function()
				expect(Debug.Perf.ServerLog).toBe(false)
				expect(Debug.Perf.ClientLog).toBe(false)
			end
		)

		t.test("머리표는 [PERF] 고정, 간격·상한은 0 보다 큰 수", function()
			expect(Perf.LogPrefix).toBe("[PERF]")
			for _, value in
				{
					Perf.Server.LogIntervalSeconds,
					Perf.Server.PartCountIntervalSeconds,
					Perf.Server.SlowHeartbeatMs,
					Perf.Server.NominalHeartbeatMs,
					Perf.Server.TopCounters,
					Perf.Client.LogIntervalSeconds,
					Perf.Client.SlowFrameMs,
				}
			do
				expect(isPositive(value)).toBe(true)
			end
			expect(Perf.Server.TopCounters).toBe(math.floor(Perf.Server.TopCounters))
		end)

		t.test(
			"고정 길이 배열이 로그 창(60Hz 기준)보다 크다: 창 안 표본이 덮어써지지 않는다",
			function()
				expect(Perf.Server.MaxHeartbeatSamples >= Perf.Server.LogIntervalSeconds * 60).toBe(true)
				expect(Perf.Client.MaxFrameSamples >= Perf.Client.LogIntervalSeconds * 60).toBe(true)
			end
		)

		t.test(
			"느린 프레임 기준은 최대 프레임 예산 이하(그 이상은 항상 느린 프레임이다)",
			function()
				expect(Perf.Server.SlowHeartbeatMs <= Perf.Budgets.ServerHeartbeatMaxMs).toBe(true)
				expect(Perf.Client.SlowFrameMs <= Perf.Budgets.ClientFrameMaxMs).toBe(true)
			end
		)
	end)

	t.describe("서비스 카운터 목록(Sources)·잔해 폴더·로그 필드", function()
		t.test(
			"Sources 의 서비스 이름은 실제 서비스 파일이고, 값은 함수 이름 글자다",
			function()
				local services = {}
				for _, file in fs.readDir("src/server/Services") do
					local name = string.match(file, "^(.+)%.luau$")
					if name ~= nil then
						services[name] = true
					end
				end
				for serviceName, functionName in Perf.Sources do
					expect(services[serviceName]).toBe(true)
					expect(type(functionName) == "string" and functionName ~= "").toBe(true)
				end
			end
		)

		t.test("GaugeKeys 는 중복 없는 비어 있지 않은 글자들", function()
			local seen = {}
			for _, key in Perf.GaugeKeys do
				expect(type(key) == "string" and key ~= "").toBe(true)
				expect(seen[key]).toBeNil()
				seen[key] = true
			end
			expect(#Perf.GaugeKeys).toBeGreaterThan(0)
		end)

		t.test("Client.DebrisFolders 는 Names.Folder 에 있는 폴더 이름이다", function()
			local values = {}
			for _, name in Names.Folder do
				values[name] = true
			end
			for _, folder in Perf.Client.DebrisFolders do
				expect(values[folder]).toBe(true)
			end
		end)

		t.test("LogFields: 공백·= 없는 중복 없는 이름이고 첫 필드는 t", function()
			for _, scope in { "Server", "Client" } do
				local fields = Perf.LogFields[scope]
				expect(fields[1]).toBe("t")
				local seen = {}
				for _, name in fields do
					expect(string.find(name, "[%s=]")).toBeNil()
					expect(seen[name]).toBeNil()
					seen[name] = true
				end
			end
		end)

		t.test("서버 LogFields 의 파트 필드는 Budgets 의 파트 예산 범주와 1:1 이다", function()
			local fields = {}
			for _, name in Perf.LogFields.Server do
				fields[name] = true
			end
			for key in Perf.Budgets do
				local category = string.match(key, "^Parts(%a+)$")
				if category ~= nil and category ~= "Total" then
					expect(fields["parts" .. category]).toBe(true)
				end
			end
		end)
	end)
end
