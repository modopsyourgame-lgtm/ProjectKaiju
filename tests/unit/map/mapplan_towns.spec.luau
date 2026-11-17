--!nonstrict
-- 3a단계 plan: 마을 수 보충(예비 후보). 집이 막혀 빠지는 마을을 예비 후보로 채워 여러 시드에서 Count 안팎을 지킨다.
-- 결정적 시드 하나에 기대지 않도록 기본 설정으로 여러 시드를 만든다. 계약: docs/stages/stage-3a.md §3.8·통합 메모.
-- D-377: 섬 마을(Island=true)은 섬을 다리로 잇지 않아 도로 노드가 없다. 그래서 "도로 Town 노드 수 + 섬 마을 수 = 마을 수"이고,
-- 지역별 최소 몫(Config.Map.Towns.MinByRegion: 해안·강가 4 / 섬 2 / 산지·구릉 3)을 모든 시드에서 채운다.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local expect = t.expect
	local cfg = TestConfig.default()

	-- 예전에 마을이 10~12곳까지 줄던 시드 + 기본 시드
	local SEEDS = { 3, 42, 99, 123456, cfg.Seed }

	t.describe("마을 수(여러 시드)", function()
		for _, seed in SEEDS do
			t.test(
				"시드 "
					.. seed
					.. ": 마을 수가 허용 범위이고 육지 마을은 도로 노드와 일대일(섬 마을은 노드 없음)이다",
				function()
					local plan = MapPlan.build(TestConfig.withSeed(cfg, seed), { Kit = Kit })
					expect(#plan.Towns).toBeGreaterThanOrEqual(cfg.Towns.CountMin)
					expect(#plan.Towns).toBeLessThanOrEqual(cfg.Towns.CountMax)

					local townNodes = 0
					local islandTowns = 0
					local landTownIds = {}
					for _, town in plan.Towns do
						if town.Island then
							islandTowns += 1
						else
							landTownIds[town.Id] = true
						end
					end
					for _, node in plan.Roads.Nodes do
						if node.Kind == "Town" then
							townNodes += 1
							expect(landTownIds[string.sub(node.Id, #"Town:" + 1)]).toBe(true) -- 노드는 육지 마을 것
						end
					end
					expect(townNodes + islandTowns).toBe(#plan.Towns)
				end
			)

			t.test(
				"시드 " .. seed .. ": 지역별 최소 몫(해안·강가 / 섬 / 산지·구릉)을 채운다",
				function()
					local plan = MapPlan.build(TestConfig.withSeed(cfg, seed), { Kit = Kit })
					local byRegion = {}
					for _, town in plan.Towns do
						byRegion[town.Region] = (byRegion[town.Region] or 0) + 1
						-- 섬 마을은 실제로 섬 위에 있다(지역 이름표와 섬 판정이 일치)
						expect(Kit.Coast.islandAt(plan.Terrain.Coast, town.Center.x, town.Center.z) ~= nil).toBe(
							town.Island
						)
					end
					for region, minimum in cfg.Towns.MinByRegion do
						expect(byRegion[region] or 0).toBeGreaterThanOrEqual(minimum)
					end
				end
			)
		end

		t.test(
			"기본 시드는 CountMin 에 아슬아슬하지 않다(예비 후보가 빈자리를 채운다)",
			function()
				local plan = MapPlan.build(cfg, { Kit = Kit })
				expect(#plan.Towns).toBeGreaterThan(cfg.Towns.CountMin)
			end
		)
	end)
end
