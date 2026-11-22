--!nonstrict
-- [도구] 맵 불변식 표(D-377, D-405 새 배치 v3). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run tools/map/invariants                 기본 시드 하나의 검증 표(사양 규칙별 값·기준·통과 여부)
--     lune run tools/map/invariants -- --seeds 20   시드 1~20 의 요약 표(시드마다 위반 수)
--
-- 계산은 tests/support/MapInvariants 와 MapPlan.validate 를 그대로 쓴다(스펙 tests/unit/map/map_invariants.spec 과 같은 값).
local process = require("@lune/process")

local MapPlan = require("../../src/shared/Logic/MapPlan")
local Kit = require("../../tests/support/MapKit")
local TestConfig = require("../../tests/support/MapTestConfig")
local Inv = require("../../tests/support/MapInvariants")
local VehicleWeapons = require("../../src/shared/Config/VehicleWeapons")
local Aircraft = require("../../src/shared/Config/Aircraft")
local Monster = require("../../src/shared/Config/Monster")

local base = TestConfig.shipped()

local WATER_MIN, WATER_MAX = 0.35, 0.45 -- D-405: 물 비율 35~45%
local GUN_COVERAGE_MIN = 0.80

local function seedCount(): number?
	local args = process.args
	for i = 1, #args do
		if args[i] == "--seeds" then
			return tonumber(args[i + 1])
		end
	end
	return nil
end

local function mark(ok: boolean): string
	return if ok then "통과" else "실패"
end

local count = seedCount()
if count ~= nil then
	print(
		"| 시드 | validate 위반 | 물 비율 | 항행 고리 2개 | 섬 물길 | 도로 연결 | 교량 상판 위반 | 최대 연결 육지 | 육로 도달 | 도보 도달 | 최대 도로 경사 | 경고 |"
	)
	print("|---|---|---|---|---|---|---|---|---|---|---|---|")
	local failures = 0
	for seed = 1, count do
		local cfg = TestConfig.withSeed(base, seed)
		local plan = MapPlan.build(cfg, { Kit = Kit })
		local problems = MapPlan.validate(plan, cfg, Kit)
		local water = Inv.waterFraction(plan)
		local loops = Inv.navLoops(plan, cfg).Connected
		local channels = Inv.channels(plan, cfg).Connected and Inv.islandAccess(plan, cfg, 600).Connected
		local roads = Inv.roadConnectivity(plan).Connected
		local bridges = Inv.bridgeClearance(plan, Kit, cfg)
		local land = Inv.landConnectivity(plan)
		local wade = Inv.wadePaths(plan, Kit, Monster.Wading)
		local slope = Inv.maxRoadSlope(plan)
		local ok = #problems == 0
			and water >= WATER_MIN
			and water <= WATER_MAX
			and loops
			and channels
			and roads
			and #bridges.Violations == 0
			and land.LargestFraction >= 0.5
			and land.AllCitiesReachable
			and wade.AllCitiesReachable
			and slope <= cfg.Heights.Roads.MaxSlope + 1e-6
			and #plan.Warnings == 0
		if not ok then
			failures += 1
		end
		print(
			string.format(
				"| %d | %d | %.1f%% | %s | %s | %s | %d | %.1f%% | %s | %s | %.3f | %d |",
				seed,
				#problems,
				water * 100,
				mark(loops),
				mark(channels),
				mark(roads),
				#bridges.Violations,
				land.LargestFraction * 100,
				mark(land.AllCitiesReachable),
				mark(wade.AllCitiesReachable),
				slope,
				#plan.Warnings
			)
		)
	end
	print(string.format("\n시드 %d 개 중 위반이 있는 시드: %d", count, failures))
	process.exit(if failures == 0 then 0 else 1)
end

local cfg = base
local plan = MapPlan.build(cfg, { Kit = Kit })
local problems = MapPlan.validate(plan, cfg, Kit)
local range = VehicleWeapons.VWpn_NavalGun_T1.Projectile.MaxRange
local water = Inv.waterFraction(plan)
local loops = Inv.navLoops(plan, cfg)
local channels = Inv.channels(plan, cfg)
local access = Inv.islandAccess(plan, cfg, 600)
local gaps = Inv.islandGaps(plan)
local coverage = Inv.cityGunCoverage(plan, cfg, range)
local roads = Inv.roadConnectivity(plan)
local bridges = Inv.bridgeClearance(plan, Kit, cfg)
local land = Inv.landConnectivity(plan)
local wade = Inv.wadePaths(plan, Kit, Monster.Wading)
local slope = Inv.maxRoadSlope(plan)
local flat = Inv.flatness(plan, Kit, 1.0)
local grid = plan.Terrain.Height
local radius = cfg.Ships.TurnBasinDiameter / 2

print("| 규칙 | 값 | 기준 | 결과 |")
print("|---|---|---|---|")
print(string.format("| 계획 검증(MapPlan.validate) 위반 | %d | 0 | %s |", #problems, mark(#problems == 0)))
print(
	string.format(
		"| 물 비율 | %.1f%% | %d~%d%% | %s |",
		water * 100,
		WATER_MIN * 100,
		WATER_MAX * 100,
		mark(water >= WATER_MIN and water <= WATER_MAX)
	)
)
for _, loop in loops.Loops do
	print(
		string.format(
			"| 항행 고리 %s (강·호수만 / 바다로도) | %s / %s | 연결 | %s |",
			loop.Id,
			if loop.Inland and loop.ViaReached then "연결" else "끊김",
			if loop.Sea then "연결" else "끊김",
			mark(loop.Connected)
		)
	)
end
local basinText, basinMin = {}, math.huge
for id, point in cfg.Nav.Basins do
	local clearance = Inv.maxClearanceNear(plan, (point.X - 0.5) * cfg.Size, (point.Z - 0.5) * cfg.Size, 900)
	table.insert(basinText, string.format("%s %.0f", id, clearance))
	basinMin = math.min(basinMin, clearance)
end
table.sort(basinText)
print(
	string.format(
		"| 회항 구역(여유 반경: %s) | 최소 %.0f | >= %.0f | %s |",
		table.concat(basinText, " / "),
		basinMin,
		radius,
		mark(basinMin >= radius)
	)
)
local channelOk = 0
for _, channel in channels.Channels do
	if channel.Connected then
		channelOk += 1
	end
end
print(
	string.format(
		"| 섬 사이 주요 물길 %d개 통과 / 모든 섬 둘레 접근(%d개 섬) | %d / %d · 접근 %s | 전부 통과 | %s |",
		#channels.Channels,
		#plan.Terrain.Coast.Islands,
		channelOk,
		#channels.Channels,
		if access.Connected then "전부" else table.concat(access.Unreached, ","),
		mark(channels.Connected and access.Connected)
	)
)
print(
	string.format(
		"| 섬·본토 사이 가장 좁은 물길 | %.0f studs | >= 항행 기준 폭 %d | %s |",
		gaps.Min,
		cfg.NavMinWidth,
		mark(gaps.Min >= cfg.NavMinWidth)
	)
)
print(
	string.format(
		"| 구축함 포 사거리(%d studs)가 덮는 대도시 건물 면적 | %.1f%% | >= 80%% | %s |",
		range,
		coverage * 100,
		mark(coverage >= GUN_COVERAGE_MIN)
	)
)
print(
	string.format(
		"| 기지 정문 %d곳 + 허브 도로 연결 덩어리 수 | %d | 1 | %s |",
		roads.GateCount,
		roads.Components,
		mark(roads.Connected)
	)
)
print(
	string.format(
		"| 항행 물길 다리 %d개 중 상판 최저 높이 | %.1f (필요 %.1f) | 위반 0 | %s |",
		bridges.Navigable,
		bridges.MinDeck,
		bridges.Required,
		mark(#bridges.Violations == 0)
	)
)
print(
	string.format(
		"| 가장 큰 연결 육지(다리 포함 / 다리 없이) | %.1f%% / %.1f%% | >= 50%% | %s |",
		land.LargestFraction * 100,
		land.LargestWithoutBridges * 100,
		mark(land.LargestFraction >= 0.5)
	)
)
print(
	string.format(
		"| 육지형 괴수 스폰 %d점에서 모든 도시 허브 육로 도달 | %s | 도달 | %s |",
		land.LandSpawns,
		if land.AllCitiesReachable then "도달" else "못 닿음",
		mark(land.AllCitiesReachable)
	)
)
print(
	string.format(
		"| 다리를 모두 없애도 육지형 괴수가 모든 도시 허브에 걸어서 도달(D-379) | %s | 도달 | %s |",
		if wade.AllCitiesReachable then "도달" else "못 닿음: " .. table.concat(wade.UnreachableHubs, ","),
		mark(wade.AllCitiesReachable)
	)
)
print(
	string.format(
		"| 도로 단면 최대 경사 | %.3f | <= %.2f | %s |",
		slope,
		cfg.Heights.Roads.MaxSlope,
		mark(slope <= cfg.Heights.Roads.MaxSlope + 1e-6)
	)
)
print(
	string.format(
		"| 최고 높이(+여유 %d) vs 비행 최대 고도 | %.1f + %d = %.1f | <= %d | %s |",
		cfg.Heights.PeakMargin,
		grid.Max,
		cfg.Heights.PeakMargin,
		grid.Max + cfg.Heights.PeakMargin,
		Aircraft.Altitude.MaxHeight,
		mark(grid.Max + cfg.Heights.PeakMargin <= Aircraft.Altitude.MaxHeight)
	)
)
print(
	string.format(
		"| 기지·활주로·도시 구역 평탄도(최대 높이 범위, 도로 단면 제외 안 함) | %.2f | 참고 | 참고 |",
		flat.Worst
	)
)
print(string.format("\n계획 경고 %d건", #plan.Warnings))
for _, warning in plan.Warnings do
	print("  - " .. warning)
end
