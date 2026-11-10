--!nonstrict
-- 10a단계 FarmLoot(획득 표 굴림) 스펙. 계약: docs/stages/stage-10a.md §3.2.
-- 사양: "무기, 민간 차량(임시 2종), 개조 부품은 … 맵의 집에서 파밍한 것은 …", 해금이 파밍을 승격한다. 난수는 주입한다.
return function(t)
	local expect = t.expect
	local FarmLoot = t.load("shared/Logic/FarmLoot")
	local RealFarm = t.load("shared/Config/Farm")
	local Civilian = t.load("shared/Data/Unlocks/Civilian")

	-- 고정 표(Config 조정에 흔들리지 않게). 정렬 시험을 위해 일부러 섞인 Sort
	local ITEMS = {
		W1 = { Kind = "Weapon", Sort = 20 },
		W2 = { Kind = "Weapon", Sort = 10 },
		V1 = { Kind = "Vehicle", Sort = 5 },
		M1 = { Kind = "Mod", Sort = 1 },
		M2 = { Kind = "Mod", Sort = 1 },
		Other = { Kind = "Weapon", Sort = 99 },
	}
	local LOOT = { Weights = { W1 = 3, W2 = 2, V1 = 1, M1 = 4, M2 = 5 }, MaxPerItem = 2 }

	local function ids(entries)
		local list = {}
		for _, entry in entries do
			table.insert(list, entry.Id)
		end
		return list
	end
	local function owned(extra)
		local base = { Unlocked = {}, WeaponIds = {}, WeaponSlotsFull = false, VehicleCounts = {}, ModCounts = {} }
		for key, value in extra or {} do
			base[key] = value
		end
		return base
	end
	local function fixed(value)
		local calls = 0
		local function rand()
			calls += 1
			return value
		end
		return rand, function()
			return calls
		end
	end

	t.describe("entries: 획득 표 항목 목록", function()
		t.test(
			"Kind 순서(Weapon → Vehicle → Mod) → Sort 오름차순 → Id 사전순, Weights 에 없는 상품은 나오지 않는다",
			function()
				local entries = FarmLoot.entries(LOOT, ITEMS)
				expect(ids(entries)).toEqual({ "W2", "W1", "V1", "M1", "M2" })
				expect(entries[1]).toEqual({ Id = "W2", Kind = "Weapon", Weight = 2, Sort = 10 })
			end
		)

		t.test(
			"설정 오류는 error: 모르는 상품·모르는 Kind·가중치가 양의 정수가 아님",
			function()
				expect(function()
					FarmLoot.entries({ Weights = { Nope = 1 } }, ITEMS)
				end).toThrow("Nope")
				expect(function()
					FarmLoot.entries({ Weights = { X = 1 } }, { X = { Kind = "Monster", Sort = 1 } })
				end).toThrow("X")
				for _, bad in { 0, -1, 1.5, 0 / 0, math.huge, "2" } do
					expect(function()
						FarmLoot.entries({ Weights = { W1 = bad } }, ITEMS)
					end).toThrow("W1")
				end
				expect(function()
					FarmLoot.entries({}, ITEMS)
				end).toThrow("Weights")
			end
		)

		t.test(
			"실제 Config.Farm.Loot 의 표 전체 11종(무기 4·차량 2·부품 5)이 Weapon → Vehicle → Mod 순서로 나온다",
			function()
				local entries = FarmLoot.entries(RealFarm.Loot, Civilian)
				expect(#entries).toBe(11)
				local kinds = {}
				for _, entry in entries do
					table.insert(kinds, entry.Kind)
				end
				expect(table.concat(kinds, ",")).toBe("Weapon,Weapon,Weapon,Weapon,Vehicle,Vehicle,Mod,Mod,Mod,Mod,Mod")
			end
		)
	end)

	t.describe("excludedIds: 굴림에서 뺄 상품", function()
		local entries = FarmLoot.entries(LOOT, ITEMS)

		t.test("아무것도 없으면 빈 표", function()
			expect(next(FarmLoot.excludedIds(LOOT, entries, owned()))).toBeNil()
		end)

		t.test("해금한 상품은 Kind 와 무관하게 뺀다(해금이 파밍을 승격)", function()
			local excluded = FarmLoot.excludedIds(
				LOOT,
				entries,
				owned({ Unlocked = { W1 = true, V1 = true, M2 = true, M1 = false } })
			)
			expect(excluded).toEqual({ W1 = true, V1 = true, M2 = true })
		end)

		t.test(
			"무기: 이미 가진 것은 빼고, 슬롯이 가득이면 무기 전부 뺀다(차량·부품은 그대로)",
			function()
				expect(FarmLoot.excludedIds(LOOT, entries, owned({ WeaponIds = { "W2" } }))).toEqual({ W2 = true })
				expect(FarmLoot.excludedIds(LOOT, entries, owned({ WeaponSlotsFull = true }))).toEqual({
					W1 = true,
					W2 = true,
				})
			end
		)

		t.test("차량·부품: 장부 개수가 MaxPerItem 이상이면 뺀다(미만이면 남는다)", function()
			local excluded = FarmLoot.excludedIds(
				LOOT,
				entries,
				owned({ VehicleCounts = { V1 = 2 }, ModCounts = { M1 = 1, M2 = 3 } })
			)
			expect(excluded).toEqual({ V1 = true, M2 = true })
		end)

		t.test("차량 개수는 부품 표에, 부품 개수는 차량 표에 영향을 주지 않는다", function()
			expect(
				next(FarmLoot.excludedIds(LOOT, entries, owned({ VehicleCounts = { M1 = 9 }, ModCounts = { V1 = 9 } })))
			).toBeNil()
		end)

		t.test("입력을 바꾸지 않는다·MaxPerItem 누락은 error", function()
			local state = owned({ WeaponIds = { "W1" } })
			FarmLoot.excludedIds(LOOT, entries, state)
			expect(#state.WeaponIds).toBe(1)
			expect(function()
				FarmLoot.excludedIds({}, entries, owned())
			end).toThrow("MaxPerItem")
		end)
	end)

	t.describe("roll: 가중 추첨(주입 난수)", function()
		local entries = FarmLoot.entries(LOOT, ITEMS) -- W2(2) W1(3) V1(1) M1(4) M2(5), 합 15

		t.test(
			"rand × 합 으로 앞에서부터 누적해 고른다(가중치가 다르면 칸 폭이 다르다)",
			function()
				local cases = {
					{ 0, "W2" },
					{ 1.99 / 15, "W2" },
					{ 2.01 / 15, "W1" },
					{ 4.99 / 15, "W1" },
					{ 5.01 / 15, "V1" },
					{ 6.01 / 15, "M1" },
					{ 10.01 / 15, "M2" },
					{ 14.99 / 15, "M2" },
				}
				for _, case in cases do
					local pick = FarmLoot.roll(entries, function()
						return case[1]
					end, nil)
					expect(pick.Id).toBe(case[2])
				end
			end
		)

		t.test(
			"값이 정확히 누적합이면 다음 항목(경계, 2 의 거듭제곱 합으로 정확히 계산)",
			function()
				local even = FarmLoot.entries({ Weights = { W2 = 2, W1 = 2, V1 = 2, M1 = 2 } }, ITEMS) -- 합 8
				local cases = { { 0.25, "W1" }, { 0.5, "V1" }, { 0.75, "M1" }, { 0.2499, "W2" }, { 0.4999, "W1" } }
				for _, case in cases do
					local pick = FarmLoot.roll(even, function()
						return case[1]
					end, nil)
					expect(pick.Id).toBe(case[2])
				end
			end
		)

		t.test("같은 난수 열은 같은 결과(결정적)", function()
			local function run()
				local out = {}
				for _, value in { 0.1, 0.5, 0.9, 0.33 } do
					table.insert(
						out,
						FarmLoot.roll(entries, function()
							return value
						end).Id
					)
				end
				return out
			end
			expect(run()).toEqual(run())
		end)

		t.test("제외한 항목은 가중치 합에서도 빠진다", function()
			local excluded = { W2 = true, M2 = true } -- 남는 합 = 3 + 1 + 4 = 8
			expect(FarmLoot.roll(entries, function()
				return 0
			end, excluded).Id).toBe("W1")
			expect(FarmLoot.roll(entries, function()
				return 3 / 8
			end, excluded).Id).toBe("V1")
			expect(FarmLoot.roll(entries, function()
				return 0.999
			end, excluded).Id).toBe("M1")
		end)

		t.test(
			"rand 는 항목이 있을 때 정확히 한 번, 모두 제외됐거나 표가 비면 부르지 않고 nil",
			function()
				local rand, calls = fixed(0.5)
				expect(FarmLoot.roll(entries, rand, nil)).never.toBeNil()
				expect(calls()).toBe(1)

				local all = {}
				for _, entry in entries do
					all[entry.Id] = true
				end
				local rand2, calls2 = fixed(0.5)
				expect(FarmLoot.roll(entries, rand2, all)).toBeNil()
				expect(FarmLoot.roll({}, rand2, nil)).toBeNil()
				expect(calls2()).toBe(0)
			end
		)

		t.test("rand 가 [0, 1) 밖이면 가까운 끝으로 자르고, NaN 이면 error", function()
			expect(FarmLoot.roll(entries, function()
				return -3
			end, nil).Id).toBe("W2")
			expect(FarmLoot.roll(entries, function()
				return 1
			end, nil).Id).toBe("M2")
			expect(FarmLoot.roll(entries, function()
				return 7
			end, { M2 = true }).Id).toBe("M1")
			expect(function()
				FarmLoot.roll(entries, function()
					return 0 / 0
				end, nil)
			end).toThrow("NaN")
		end)

		t.test("항목 수가 많은 표에서도 가중치 비율대로 나온다(전수 스캔)", function()
			local counts = {}
			local steps = 15000
			for index = 0, steps - 1 do
				local pick = FarmLoot.roll(entries, function()
					return (index + 0.5) / steps
				end, nil)
				counts[pick.Id] = (counts[pick.Id] or 0) + 1
			end
			expect(counts.W2).toBe(2000)
			expect(counts.W1).toBe(3000)
			expect(counts.V1).toBe(1000)
			expect(counts.M1).toBe(4000)
			expect(counts.M2).toBe(5000)
		end)
	end)

	t.describe("force: Debug.Farm.ForceItemId", function()
		local entries = FarmLoot.entries(LOOT, ITEMS)

		t.test("표에 있고 제외되지 않았으면 그 항목", function()
			expect(FarmLoot.force(entries, "V1", nil).Id).toBe("V1")
			expect(FarmLoot.force(entries, "V1", { W1 = true }).Kind).toBe("Vehicle")
		end)

		t.test("표에 없거나 제외되면 nil", function()
			expect(FarmLoot.force(entries, "Other", nil)).toBeNil()
			expect(FarmLoot.force(entries, "V1", { V1 = true })).toBeNil()
		end)
	end)
end
