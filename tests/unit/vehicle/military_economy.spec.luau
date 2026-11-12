--!nonstrict
return function(t)
	local shop = require("../../../src/shared/Config/Shop")
	local vehicle = require("../../../src/shared/Config/Vehicle")
	local rules = require("../../../src/shared/Logic/VehicleRules")
	local vehicles = require("../../../src/shared/Data/Vehicles")
	local prices = shop.Prices

	t.test(
		"군 해금 가격대의 하한은 지정 순서를 따르고 같은 가격대는 하한을 공유한다",
		function()
			local tiers = {
				{ { "Wpn_Rifle_T1" }, { "Mil_Binoculars_T1" } },
				{ { "Mil_Apc_T1" } },
				{ { "Mil_Tank_T1" }, { "Mil_Artillery_T1" } },
				{ { "Mil_Heli_T1" } },
				{
					{ "Mil_MissileLauncher_T1" },
					{ "Mil_RadarTruck_T1", "Mil_PatrolPlane_T1" },
					{ "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1" },
				},
				{ { "Mil_Bomber_T1" } },
				{ { "Mil_Fighter_T1" } },
			}
			local previous = 0
			for _, tier in tiers do
				local base = prices[tier[1][1]]
				t.expect(base >= previous).toBe(true)
				for _, category in tier do
					t.expect(prices[category[1]]).toBe(base)
					for i = 2, #category do
						t.expect(prices[category[i]]).toBeGreaterThan(prices[category[i - 1]])
					end
				end
				previous = base
			end
		end
	)

	t.test("모든 차량의 소환비는 해금가의 5%다", function()
		local fraction = vehicle.Summon.CostFraction
		t.expect(fraction).toBe(0.05)
		for _, id in vehicles.List do
			t.expect(rules.summonCost(prices[id], fraction)).toBe(prices[id] / 20)
		end
		t.expect(rules.summonCost(110, fraction)).toBe(6)
	end)
end
