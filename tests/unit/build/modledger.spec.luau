--!nonstrict
-- 10b단계 ModLedger(차량 개조 장부) 스펙. 계약: docs/stages/stage-10b.md §3.4, 결정 D-273.
-- 사양: "개조는 그 차량 인스턴스에 붙고, 차량이 사라지면 함께 사라진다." (한 차량에 종류별 1개)
return function(t)
	local expect = t.expect
	local ModLedger = t.load("shared/Logic/ModLedger")
	local Registry = t.load("shared/Data/Mods")
	local FarmSummon = t.load("shared/Logic/FarmSummon")

	local UNLOCKED = { Source = "Unlocked" }

	t.describe("add 검사 순서: BadKey → BadMod → BadSource → Already → Ok", function()
		t.test(
			"모든 조건이 어긋난 입력을 하나씩 고쳐 가며 순서대로 코드가 바뀐다",
			function()
				local ledger = ModLedger.new()
				expect(ModLedger.add(Registry, ledger, "V1", "Mod_Health", UNLOCKED)).toBe("Ok")
				local steps = {
					{ "BadKey", { "", "Nope", { Source = "x" } } },
					{ "BadMod", { "V1", "Nope", { Source = "x" } } },
					{ "BadSource", { "V1", "Mod_Health", { Source = "x" } } },
					{ "Already", { "V1", "Mod_Health", UNLOCKED } },
					{ "Ok", { "V1", "Mod_Speed", UNLOCKED } },
				}
				for _, step in steps do
					local args = step[2]
					expect(ModLedger.add(Registry, ledger, args[1], args[2], args[3])).toBe(step[1])
				end
			end
		)

		t.test(
			"BadKey: 비어 있지 않은 문자열이 아님 / BadMod: 문자열이 아니거나 registry 에 없음 / BadSource: 둘 중 하나가 아님",
			function()
				local ledger = ModLedger.new()
				for _, key in { "", 1, true } do
					expect(ModLedger.add(Registry, ledger, key, "Mod_Health", UNLOCKED)).toBe("BadKey")
				end
				expect(ModLedger.add(Registry, ledger, nil, "Mod_Health", UNLOCKED)).toBe("BadKey")
				for _, mod in { "Wpn_Pistol_T1", 5 } do
					expect(ModLedger.add(Registry, ledger, "V1", mod, UNLOCKED)).toBe("BadMod")
				end
				for _, entry in { { Source = "unlocked" }, { Source = 1 }, {}, "Unlocked" } do
					expect(ModLedger.add(Registry, ledger, "V1", "Mod_Health", entry)).toBe("BadSource")
				end
				expect(ModLedger.add(Registry, ledger, "V1", "Mod_Health", nil)).toBe("BadSource")
				expect(ModLedger.modCount(ledger)).toBe(0)
			end
		)

		t.test("Source 문자열은 FarmSummon.SourceKind 와 같다", function()
			expect(ModLedger.Source.Unlocked).toBe(FarmSummon.SourceKind.Unlocked)
			expect(ModLedger.Source.Farmed).toBe(FarmSummon.SourceKind.Farmed)
		end)
	end)

	t.describe("한 차량에 종류별 1개, 차량마다 독립", function()
		t.test("같은 개조를 두 번 달 수 없고(Already), 다른 차량에는 달 수 있다", function()
			local ledger = ModLedger.new()
			expect(ModLedger.add(Registry, ledger, "V1", "Mod_Camo", UNLOCKED)).toBe("Ok")
			expect(ModLedger.add(Registry, ledger, "V1", "Mod_Camo", { Source = "Farmed" })).toBe("Already")
			expect(ModLedger.get(ledger, "V1", "Mod_Camo")).toEqual({ Source = "Unlocked" }) -- 기존 기록 그대로
			expect(ModLedger.add(Registry, ledger, "V2", "Mod_Camo", { Source = "Farmed" })).toBe("Ok")
			expect(ModLedger.has(ledger, "V1", "Mod_Camo")).toBe(true)
			expect(ModLedger.has(ledger, "V2", "Mod_Camo")).toBe(true)
			expect(ModLedger.has(ledger, "V3", "Mod_Camo")).toBe(false)
			expect(ModLedger.has(ledger, "V1", "Mod_Speed")).toBe(false)
			expect(ModLedger.has(ledger, 5, "Mod_Camo")).toBe(false)
		end)

		t.test("get 은 복사본이고 Option(무기 거치의 차량 무기 ID)을 담는다", function()
			local ledger = ModLedger.new()
			ModLedger.add(Registry, ledger, "V1", "Mod_WeaponMount", { Source = "Farmed", Option = "VWpn_MountSmg_T1" })
			local entry = ModLedger.get(ledger, "V1", "Mod_WeaponMount")
			expect(entry).toEqual({ Source = "Farmed", Option = "VWpn_MountSmg_T1" })
			entry.Source = "Unlocked"
			expect(ModLedger.get(ledger, "V1", "Mod_WeaponMount").Source).toBe("Farmed")
			expect(ModLedger.get(ledger, "V1", "Mod_Camo")).toBeNil()
			expect(ModLedger.get(ledger, "V9", "Mod_Camo")).toBeNil()
		end)

		t.test("입력 entry 를 나중에 고쳐도 장부는 안 바뀐다", function()
			local ledger = ModLedger.new()
			local entry = { Source = "Unlocked", Option = "VWpn_MountSmg_T1" }
			ModLedger.add(Registry, ledger, "V1", "Mod_WeaponMount", entry)
			entry.Source = "Farmed"
			expect(ModLedger.get(ledger, "V1", "Mod_WeaponMount").Source).toBe("Unlocked")
		end)
	end)

	t.describe("list·remove·집계", function()
		t.test("list 는 registry.List 순서(설치 순서와 무관)", function()
			local ledger = ModLedger.new()
			for _, mod in { "Mod_Camo", "Mod_Health", "Mod_Reflector" } do
				ModLedger.add(Registry, ledger, "V1", mod, UNLOCKED)
			end
			expect(ModLedger.list(Registry, ledger, "V1")).toEqual({ "Mod_Health", "Mod_Reflector", "Mod_Camo" })
			expect(ModLedger.list(Registry, ledger, "V9")).toEqual({})
			expect(ModLedger.list(Registry, ledger, 5)).toEqual({})
		end)

		t.test(
			"remove 는 그 차량의 기록을 통째로 지우고 지운 ID 를 사전순으로 돌려주며, 두 번 불러도 안전하다",
			function()
				local ledger = ModLedger.new()
				for _, mod in { "Mod_Speed", "Mod_Camo", "Mod_Health" } do
					ModLedger.add(Registry, ledger, "V1", mod, UNLOCKED)
				end
				ModLedger.add(Registry, ledger, "V2", "Mod_Camo", UNLOCKED)
				expect(ModLedger.remove(ledger, "V1")).toEqual({ "Mod_Camo", "Mod_Health", "Mod_Speed" })
				expect(ModLedger.remove(ledger, "V1")).toEqual({}) -- 멱등
				expect(ModLedger.remove(ledger, "V9")).toEqual({})
				expect(ModLedger.remove(ledger, 5)).toEqual({})
				expect(ModLedger.has(ledger, "V1", "Mod_Camo")).toBe(false)
				expect(ModLedger.has(ledger, "V2", "Mod_Camo")).toBe(true) -- 다른 차량은 그대로
				-- 사라진 차량 키로 다시 달 수 있다(새 개조)
				expect(ModLedger.add(Registry, ledger, "V1", "Mod_Camo", UNLOCKED)).toBe("Ok")
			end
		)

		t.test("vehicleCount·modCount·keys", function()
			local ledger = ModLedger.new()
			expect(ModLedger.vehicleCount(ledger)).toBe(0)
			expect(ModLedger.modCount(ledger)).toBe(0)
			expect(ModLedger.keys(ledger)).toEqual({})
			ModLedger.add(Registry, ledger, "V2", "Mod_Camo", UNLOCKED)
			ModLedger.add(Registry, ledger, "V2", "Mod_Speed", UNLOCKED)
			ModLedger.add(Registry, ledger, "V10", "Mod_Health", UNLOCKED)
			expect(ModLedger.vehicleCount(ledger)).toBe(2)
			expect(ModLedger.modCount(ledger)).toBe(3)
			expect(ModLedger.keys(ledger)).toEqual({ "V10", "V2" }) -- 사전순
			ModLedger.remove(ledger, "V2")
			expect(ModLedger.vehicleCount(ledger)).toBe(1)
			expect(ModLedger.modCount(ledger)).toBe(1)
		end)

		t.test("장부 둘은 서로 독립이다", function()
			local a, b = ModLedger.new(), ModLedger.new()
			ModLedger.add(Registry, a, "V1", "Mod_Camo", UNLOCKED)
			expect(ModLedger.vehicleCount(b)).toBe(0)
		end)
	end)
end
