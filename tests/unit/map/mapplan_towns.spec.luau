--!nonstrict
-- 3a단계 plan: 마을 수 보충(예비 후보). 집이 막혀 빠지는 마을을 예비 후보로 채워 여러 시드에서 Count 안팎을 지킨다.
-- 결정적 시드 하나에 기대지 않도록 기본 설정으로 여러 시드를 만든다. 계약: docs/stages/stage-3a.md §3.8·통합 메모.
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
				"시드 " .. seed .. ": 마을 수가 허용 범위이고 도로 노드와 일대일이다",
				function()
					local plan = MapPlan.build(TestConfig.withSeed(cfg, seed), { Kit = Kit })
					expect(#plan.Towns).toBeGreaterThanOrEqual(cfg.Towns.CountMin)
					expect(#plan.Towns).toBeLessThanOrEqual(cfg.Towns.CountMax)

					local townNodes = 0
					local townIds = {}
					for _, town in plan.Towns do
						townIds[town.Id] = true
					end
					for _, node in plan.Roads.Nodes do
						if node.Kind == "Town" then
							townNodes += 1
							expect(townIds[string.sub(node.Id, #"Town:" + 1)]).toBe(true)
						end
					end
					expect(townNodes).toBe(#plan.Towns)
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
