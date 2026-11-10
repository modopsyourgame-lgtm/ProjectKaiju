--!nonstrict
-- 10a단계 FarmLedger(파밍 장부) 스펙. 계약: docs/stages/stage-10a.md §3.3.
-- 사양: "맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다." 세대(Epoch)는 낡은 차량의 파괴가 새 삶의 권리를 지우지 못하게 한다.
return function(t)
	local expect = t.expect
	local FarmLedger = t.load("shared/Logic/FarmLedger")
	local RealFarm = t.load("shared/Config/Farm")

	local CFG = { Loot = { MaxPerItem = 2 } }

	t.describe("newLedger·add·count", function()
		t.test("새 장부는 비어 있고 세대는 1", function()
			local ledger = FarmLedger.newLedger()
			expect(ledger).toEqual({ Vehicles = {}, Mods = {}, Epoch = 1 })
			expect(FarmLedger.count(ledger, "Vehicle", "V")).toBe(0)
			expect(FarmLedger.hasVehicle(ledger, "V")).toBe(false)
		end)

		t.test(
			"add 는 차량 권리·부품을 +1 하고 count·hasVehicle 이 읽는다(둘은 서로 다른 표)",
			function()
				local ledger = FarmLedger.newLedger()
				expect(FarmLedger.add(CFG, ledger, "Vehicle", "X")).toBe("Ok")
				expect(FarmLedger.add(CFG, ledger, "Mod", "X")).toBe("Ok")
				expect(FarmLedger.add(CFG, ledger, "Mod", "X")).toBe("Ok")
				expect(FarmLedger.count(ledger, "Vehicle", "X")).toBe(1)
				expect(FarmLedger.count(ledger, "Mod", "X")).toBe(2)
				expect(FarmLedger.hasVehicle(ledger, "X")).toBe(true)
				expect(FarmLedger.hasVehicle(ledger, "Y")).toBe(false)
			end
		)

		t.test(
			"상한(MaxPerItem)에 닿으면 Full 이고 장부는 그대로(경계: 상한 미만은 Ok)",
			function()
				local ledger = FarmLedger.newLedger()
				expect(FarmLedger.add(CFG, ledger, "Mod", "M")).toBe("Ok")
				expect(FarmLedger.add(CFG, ledger, "Mod", "M")).toBe("Ok") -- 2 = 상한
				expect(FarmLedger.add(CFG, ledger, "Mod", "M")).toBe("Full")
				expect(FarmLedger.count(ledger, "Mod", "M")).toBe(2)
				expect(FarmLedger.add(CFG, ledger, "Mod", "N")).toBe("Ok") -- 다른 항목은 따로 센다
			end
		)

		t.test("검사 순서 BadKind → BadId → Full", function()
			local ledger = FarmLedger.newLedger()
			ledger.Mods.M = 2
			expect(FarmLedger.add(CFG, ledger, "Weapon", "")).toBe("BadKind")
			expect(FarmLedger.add(CFG, ledger, nil, "M")).toBe("BadKind")
			expect(FarmLedger.add(CFG, ledger, "Mod", "")).toBe("BadId")
			expect(FarmLedger.add(CFG, ledger, "Mod", 5)).toBe("BadId")
			expect(FarmLedger.add(CFG, ledger, "Mod", nil)).toBe("BadId")
			expect(FarmLedger.add(CFG, ledger, "Mod", "M")).toBe("Full")
		end)

		t.test("count 는 모르는 kind·문자열이 아닌 id 에 0", function()
			local ledger = FarmLedger.newLedger()
			ledger.Vehicles.V = 1
			expect(FarmLedger.count(ledger, "Weapon", "V")).toBe(0)
			expect(FarmLedger.count(ledger, "Vehicle", 7)).toBe(0)
			expect(FarmLedger.count(ledger, nil, "V")).toBe(0)
		end)

		t.test("MaxPerItem 설정 누락은 error", function()
			expect(function()
				FarmLedger.add({ Loot = {} }, FarmLedger.newLedger(), "Mod", "M")
			end).toThrow("MaxPerItem")
		end)

		t.test("실제 Config.Farm 으로도 상한이 지켜진다", function()
			local ledger = FarmLedger.newLedger()
			for _ = 1, RealFarm.Loot.MaxPerItem do
				expect(FarmLedger.add(RealFarm, ledger, "Vehicle", "Civ_Vehicle_1")).toBe("Ok")
			end
			expect(FarmLedger.add(RealFarm, ledger, "Vehicle", "Civ_Vehicle_1")).toBe("Full")
		end)
	end)

	t.describe("consume: 소모와 세대", function()
		local function withVehicle(count)
			local ledger = FarmLedger.newLedger()
			ledger.Vehicles.V = count
			return ledger
		end

		t.test("개수 1 이상이면 1 줄이고 0 이 되면 키를 지운다", function()
			local ledger = withVehicle(2)
			expect(FarmLedger.consume(ledger, "Vehicle", "V", nil)).toBe(true)
			expect(ledger.Vehicles.V).toBe(1)
			expect(FarmLedger.consume(ledger, "Vehicle", "V", nil)).toBe(true)
			expect(ledger.Vehicles.V).toBeNil()
			expect(FarmLedger.hasVehicle(ledger, "V")).toBe(false)
		end)

		t.test(
			"없는 항목·모르는 kind·문자열이 아닌 id 는 false 이고 장부를 바꾸지 않는다",
			function()
				local ledger = withVehicle(1)
				expect(FarmLedger.consume(ledger, "Vehicle", "Other", nil)).toBe(false)
				expect(FarmLedger.consume(ledger, "Mod", "V", nil)).toBe(false)
				expect(FarmLedger.consume(ledger, "Weapon", "V", nil)).toBe(false)
				expect(FarmLedger.consume(ledger, "Vehicle", 3, nil)).toBe(false)
				expect(ledger.Vehicles.V).toBe(1)
			end
		)

		t.test(
			"epoch 가 현재 세대와 다르면(낡은 세대) false 이고 아무것도 지우지 않는다",
			function()
				local ledger = withVehicle(1)
				expect(FarmLedger.consume(ledger, "Vehicle", "V", ledger.Epoch + 1)).toBe(false)
				expect(FarmLedger.consume(ledger, "Vehicle", "V", ledger.Epoch - 1)).toBe(false)
				expect(ledger.Vehicles.V).toBe(1)
				expect(FarmLedger.consume(ledger, "Vehicle", "V", ledger.Epoch)).toBe(true)
			end
		)

		t.test("epoch 가 nil 이면 세대를 보지 않는다(10b 부품 설치)", function()
			local ledger = FarmLedger.newLedger()
			ledger.Mods.M = 1
			FarmLedger.clear(ledger) -- 세대가 오른 뒤에도
			ledger.Mods.M = 1
			expect(FarmLedger.consume(ledger, "Mod", "M", nil)).toBe(true)
		end)
	end)

	t.describe("clear: 사망·진영 전환·이탈 때 정리", function()
		t.test(
			"모든 항목을 지우고 지운 개수(개수 기준 합)를 돌려주며 세대를 1 올린다",
			function()
				local ledger = FarmLedger.newLedger()
				ledger.Vehicles.V = 2
				ledger.Mods.A = 3
				ledger.Mods.B = 1
				expect(FarmLedger.clear(ledger)).toBe(6)
				expect(ledger).toEqual({ Vehicles = {}, Mods = {}, Epoch = 2 })
			end
		)

		t.test("비어 있어도 세대는 오른다(0 반환)", function()
			local ledger = FarmLedger.newLedger()
			expect(FarmLedger.clear(ledger)).toBe(0)
			expect(FarmLedger.clear(ledger)).toBe(0)
			expect(ledger.Epoch).toBe(3)
		end)

		t.test(
			"사망 전 소환한 파밍 차량(세대 1)이 나중에 파괴돼도 새 삶의 같은 권리는 지워지지 않는다",
			function()
				local ledger = FarmLedger.newLedger()
				FarmLedger.add(CFG, ledger, "Vehicle", "V")
				local summonedEpoch = ledger.Epoch -- 파밍 소환 때 차량에 달린 세대
				FarmLedger.clear(ledger) -- 사망
				FarmLedger.add(CFG, ledger, "Vehicle", "V") -- 새 삶에서 같은 차량 권리를 다시 파밍
				expect(FarmLedger.consume(ledger, "Vehicle", "V", summonedEpoch)).toBe(false)
				expect(FarmLedger.count(ledger, "Vehicle", "V")).toBe(1)
				expect(FarmLedger.consume(ledger, "Vehicle", "V", ledger.Epoch)).toBe(true)
			end
		)
	end)

	t.describe("snapshot·counts: 복사본", function()
		t.test("snapshot 은 깊은 복사이고 Epoch 를 넣지 않는다", function()
			local ledger = FarmLedger.newLedger()
			ledger.Vehicles.V = 1
			ledger.Mods.M = 2
			local snap = FarmLedger.snapshot(ledger)
			expect(snap).toEqual({ Vehicles = { V = 1 }, Mods = { M = 2 } })
			expect(snap.Epoch).toBeNil()
			snap.Vehicles.V = 9
			ledger.Mods.M = 7
			expect(ledger.Vehicles.V).toBe(1)
			expect(snap.Mods.M).toBe(2)
		end)

		t.test("counts 는 (차량 표, 부품 표) 복사본", function()
			local ledger = FarmLedger.newLedger()
			ledger.Vehicles.V = 1
			ledger.Mods.M = 2
			local vehicles, mods = FarmLedger.counts(ledger)
			expect(vehicles).toEqual({ V = 1 })
			expect(mods).toEqual({ M = 2 })
			vehicles.V = 5
			mods.M = 5
			expect(ledger.Vehicles.V).toBe(1)
			expect(ledger.Mods.M).toBe(2)
		end)
	end)
end
