--!nonstrict
-- Tu-160(Eq_Bomber_14) 항목 확인: 제트 폭격기·Oversized(항모 갑판 소환 불가)·실제 속도 칸·임시 외형 칸·기준 기종 설정·상점 상세.
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local expect = t.expect
	local Roster = t.load("shared/Data/EquipmentRoster")
	local data = ItemDetailData.new(t)
	local ID = "Eq_Bomber_14"

	local function entry(id)
		for _, e in Roster do
			if e.Id == id then
				return e
			end
		end
		return nil
	end

	t.test("명부: 폭격기·Tier 5·Mil_Bomber_T1 기반·실제 속도 2220·임시 외형 칸", function()
		local e = entry(ID)
		expect(e.Group).toBe("Bomber")
		expect(e.Tier).toBe(5)
		expect(e.Base).toBe("Mil_Bomber_T1")
		expect(e.SpeedKmh).toBe(2220)
		expect(e.Appearance).toBe("Eq_Bomber_15")
		expect(entry(e.Appearance).Group).toBe("Bomber")
	end)

	t.test("Oversized: 기본 폭격기가 Oversized 라 갑판 소환 불가", function()
		expect(data.Registry.Vehicles.Info[ID].Size).toBe("Oversized")
		expect(data.Registry.Vehicles.Info[ID].Class).toBe("Air")
	end)

	t.test(
		"체력·가격·무장은 같은 5단계 대형 제트 폭격기(B-2·B-21)와 같고 B-1(4단계)보다 강하다",
		function()
			local c = data.Config
			expect(c.Vehicle.Stats[ID].MaxHealth).toBe(c.Vehicle.Stats.Eq_Bomber_15.MaxHealth)
			expect(c.Vehicle.Stats[ID].MaxHealth > c.Vehicle.Stats.Eq_Bomber_13.MaxHealth).toBe(true)
			expect(c.Shop.Prices[ID]).toBe(c.Shop.Prices.Eq_Bomber_16)
			expect(c.Shop.Prices[ID] > c.Shop.Prices.Eq_Bomber_13).toBe(true)
			expect(data.Registry.Vehicles.Info[ID].Weapons[1].WeaponId).toBe("VWpn_Bomb_T1_Bomber_5")
		end
	)

	t.test("상점 상세: 이름·실제 최고 속도(환산 표시 없음)·폭탄 무장이 나온다", function()
		local text = data.Logic.toText(data.Env, data.Detail("Vehicle", ID))
		expect(string.find(text, "Tu-160", 1, true) ~= nil).toBe(true)
		expect(string.find(text, "최대 이동 속도: 2,220 km/h", 1, true) ~= nil).toBe(true)
		expect(string.find(text, "폭탄", 1, true) ~= nil).toBe(true)
	end)
end
