--!nonstrict
-- [도구] 맵 개편(D-377) 불변식 표. 프로젝트 루트(ProjectKaiju)에서 실행한다:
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

local base = TestConfig.shipped()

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
		"| 시드 | validate 위반 | 물 비율 | 항행 고리 | 도로 연결 | 교량 상판 위반 | 최대 연결 육지 | 육로 도달 | 최대 도로 경사 | 경고 |"
	)
	print("|---|---|---|---|---|---|---|---|---|---|")
	local failures = 0
	for seed = 1, count do
		local cfg = TestConfig.withSeed(base, seed)
		local plan = MapPlan.build(cfg, { Kit = Kit })
		local problems = MapPlan.validate(plan, cfg, Kit)
		local water = Inv.waterFraction(plan)
		local loop = Inv.navLoop(plan, Kit, cfg).Connected
		local roads = Inv.roadConnectivity(plan).Connected
		local bridges = Inv.bridgeClearance(plan, Kit, cfg)
		local land = Inv.landConnectivity(plan)
		local slope = Inv.maxRoadSlope(plan)
		local ok = #problems == 0
			and water >= 0.30
			and water <= 0.40
			and loop
			and roads
			and #bridges.Violations == 0
			and land.LargestFraction >= 0.5
			and land.AllCitiesReachable
			and slope <= cfg.Heights.Roads.MaxSlope + 1e-6
			and #plan.Warnings == 0
		if not ok then
			failures += 1
		end
		print(
			string.format(
				"| %d | %d | %.1f%% | %s | %s | %d | %.1f%% | %s | %.3f | %d |",
				seed,
				#problems,
				water * 100,
				mark(loop),
				mark(roads),
				#bridges.Violations,
				land.LargestFraction * 100,
				mark(land.AllCitiesReachable),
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
local loop = Inv.navLoop(plan, Kit, cfg)
local coverage = Inv.cityGunCoverage(plan, cfg, range)
local roads = Inv.roadConnectivity(plan)
local bridges = Inv.bridgeClearance(plan, Kit, cfg)
local land = Inv.landConnectivity(plan)
local slope = Inv.maxRoadSlope(plan)
local flat = Inv.flatness(plan, Kit, 1.0)
local grid = plan.Terrain.Height
local radius = cfg.Ships.TurnBasinDiameter / 2
local function basin(nx: number, nz: number): number
	return Inv.maxClearanceNear(plan, (nx - 0.5) * cfg.Size, (nz - 0.5) * cfg.Size, 900)
end
local lake = cfg.Rivers.Lake.Points[1]

print("| 규칙 | 값 | 기준 | 결과 |")
print("|---|---|---|---|")
print(string.format("| 계획 검증(MapPlan.validate) 위반 | %d | 0 | %s |", #problems, mark(#problems == 0)))
print(string.format("| 물 비율 | %.1f%% | 30~40%% | %s |", water * 100, mark(water >= 0.30 and water <= 0.40)))
print(
	string.format(
		"| 항행 고리(가장 큰 함선 폭으로 한 바퀴) | %s | 연결 | %s |",
		if loop.Connected then "연결" else "끊김",
		mark(loop.Connected)
	)
)
local lakeBasin, bayBasin, mouthBasin = basin(lake.X, lake.Z), basin(0.52, 0.66), basin(0.80, 0.31)
print(
	string.format(
		"| 회항 구역(호수·내해·하구 최대 여유 반경) | %.0f / %.0f / %.0f | >= %.0f | %s |",
		lakeBasin,
		bayBasin,
		mouthBasin,
		radius,
		mark(math.min(lakeBasin, bayBasin, mouthBasin) >= radius)
	)
)
print(string.format(
	"| 구축함 포 사거리(%d studs)가 덮는 도시 건물 면적 | %.1f%% | >= 80%% | %s |",
	range,
	coverage * 100,
	-- D-382: 맵 1.5배 + 무기 사거리 고정 → 사양 80% 미달(알려진 미달, 사용자 결정 대기). 게이트 시험은 바닥(65%) 이상만 지킨다.
	if coverage >= 0.80 then "통과" elseif coverage >= 0.65 then "실패(알려진 미달, D-382)" else "실패"
))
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
