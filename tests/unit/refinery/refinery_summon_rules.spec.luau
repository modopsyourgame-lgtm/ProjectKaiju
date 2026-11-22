--!nonstrict
-- D-403 정제소 소환 권리(Logic/FarmSummon.check 의 RefineryRight): 민간인이 해금·파밍 권리 없이 군 차량을 소환하는 경로이고, 쿨다운·차량 상한·생존·준비 규칙은 그대로다.
return function(t)
	local expect = t.expect
	local FarmSummon = t.load("shared/Logic/FarmSummon")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local ItemDetailData = require("../../support/ItemDetailData")
	local registry = ItemDetailData.new(t).Registry.Vehicles

	local function input(patch)
		local base = {
			VehicleId = "Eq_Tank_01",
			Faction = "Civilian",
			Alive = true,
			Ready = true,
			Unlocked = false,
			HasFarmRight = false,
			RefineryRight = true,
			Now = 100,
			LastSummonAt = nil,
			LiveCount = 0,
			ReplacedCount = 0,
		}
		for key, value in patch or {} do
			base[key] = value
		end
		return base
	end

	local function check(patch)
		return FarmSummon.check(VehicleConfig, registry, input(patch))
	end

	t.test(
		"정제소 권리가 있으면 해금·파밍 권리 없이 군 차량을 소환할 수 있고 출처는 Refinery 다",
		function()
			local code, source = check({})
			expect({ code, source }).toEqual({ "Ok", "Refinery" })
			expect(FarmSummon.SourceKind.Refinery).toBe("Refinery")
			for _, id in { "Eq_Helicopter_03", "Eq_Fighter_06", "Eq_Bomber_01", "Eq_Launcher_01", "Eq_Radar_06" } do
				expect({ id, (check({ VehicleId = id })) }).toEqual({ id, "Ok" })
			end
		end
	)

	t.test(
		"권리가 없으면 예전 그대로다(군 차량은 WrongFaction, 해금 없는 민간 차량은 NotUnlocked)",
		function()
			expect((check({ RefineryRight = false }))).toBe("WrongFaction")
			expect((check({ RefineryRight = "yes" }))).toBe("WrongFaction")
			expect((check({ RefineryRight = false, VehicleId = "Civ_Vehicle_1" }))).toBe("NotUnlocked")
			expect({ check({ RefineryRight = false, VehicleId = "Civ_Vehicle_1", Unlocked = true }) }).toEqual({
				"Ok",
				"Unlocked",
			})
		end
	)

	t.test("권리는 민간인에게만 군 차량을 열어 준다(괴수·진영 없음 거절)", function()
		expect((check({ Faction = "Monster" }))).toBe("WrongFaction")
		expect((check({ Faction = false }))).toBe("WrongFaction")
	end)

	t.test(
		"알 수 없는 차량은 Invalid, 쿨다운·차량 상한·생존·준비 규칙은 그대로 적용된다",
		function()
			expect((check({ VehicleId = "Nope" }))).toBe("Invalid")
			expect((check({ Alive = false }))).toBe("NotAlive")
			expect((check({ Ready = false }))).toBe("NotReady")
			expect((check({ LastSummonAt = 100 - VehicleConfig.Summon.Cooldown + 0.5 }))).toBe("Cooldown")
			expect((check({ LastSummonAt = 100 - VehicleConfig.Summon.Cooldown }))).toBe("Ok")
			expect((check({ LiveCount = VehicleConfig.Summon.MaxTotalVehicles }))).toBe("LimitReached")
			expect((check({ LiveCount = VehicleConfig.Summon.MaxTotalVehicles, ReplacedCount = 1 }))).toBe("Ok")
		end
	)
end
