--!nonstrict
-- 10b단계 BuildLedger(건설물 장부) 스펙. 계약: docs/stages/stage-10b.md §3.1, 결정 D-268·D-269.
-- 사양: "건설(민간인만): 벽, 경보 장치 2종 …" + "벽·경보 장치는 HP, 괴수 근접·중화기만, 소총·방공 포탄·아군 무피해, 부서지면 제거".
-- 규칙 시험은 이 파일의 고정 설정 표로 한다(Config 를 조정해도 깨지지 않게). 실제 Config/Data 와의 연결은 마지막 describe 한 곳에서만 본다.
return function(t)
	local expect = t.expect
	local BuildLedger = t.load("shared/Logic/BuildLedger")
	local Registry = t.load("shared/Data/BuildKinds")
	local RealConfig = t.load("shared/Config/Build")

	local CFG = {
		Structures = { Wall = { Hp = 600 }, PressurePlate = { Hp = 120 }, Tripwire = { Hp = 120.5 }, Refinery = { Hp = 8000 } },
		Limits = {
			PerPlayerKind = { Wall = 2, PressurePlate = 1, Tripwire = 1, Refinery = 1 },
			MaxAlarmTotal = 2,
			MaxTotal = 4,
		},
	}
	-- 상한을 넉넉히 둔 설정: 상한 검사 없이 장부 상태만 만들 때
	local BIG = {
		Structures = CFG.Structures,
		Limits = {
			PerPlayerKind = { Wall = 99, PressurePlate = 99, Tripwire = 99, Refinery = 99 },
			MaxAlarmTotal = 99,
			MaxTotal = 99,
		},
	}

	-- { { id, 소유자, 종류 } } 로 장부를 만든다(상한 없음)
	local function ledgerWith(list)
		local ledger = BuildLedger.new()
		for _, item in list do
			expect(BuildLedger.add(BIG, Registry, ledger, item[1], item[2], item[3])).toBe("Ok")
		end
		return ledger
	end

	t.describe("add·get", function()
		t.test("새 장부는 비어 있고, add 하면 HP = 설정 Hp 로 등록된다", function()
			local ledger = BuildLedger.new()
			expect(BuildLedger.count(ledger)).toBe(0)
			expect(BuildLedger.ids(ledger)).toEqual({})
			expect(BuildLedger.add(CFG, Registry, ledger, "B1", "100", "Tripwire")).toBe("Ok")
			expect(BuildLedger.get(ledger, "B1")).toEqual({
				Id = "B1",
				OwnerKey = "100",
				Kind = "Tripwire",
				Hp = 120.5,
				MaxHp = 120.5,
			})
			expect(BuildLedger.ownerOf(ledger, "B1")).toBe("100")
			expect(BuildLedger.kindOf(ledger, "B1")).toBe("Tripwire")
			local hp, max = BuildLedger.hp(ledger, "B1")
			expect(hp).toBe(120.5)
			expect(max).toBe(120.5)
		end)

		t.test("get 은 복사본이라 고쳐도 장부가 안 바뀐다", function()
			local ledger = ledgerWith({ { "B1", "1", "Wall" } })
			local copy = BuildLedger.get(ledger, "B1")
			copy.Hp = 1
			copy.OwnerKey = "x"
			expect(BuildLedger.hp(ledger, "B1")).toBe(600)
			expect(BuildLedger.ownerOf(ledger, "B1")).toBe("1")
		end)

		t.test("없는 Id·문자열이 아닌 Id 는 nil", function()
			local ledger = ledgerWith({ { "B1", "1", "Wall" } })
			for _, id in { "B2", 1, true, "" } do
				expect(BuildLedger.get(ledger, id)).toBeNil()
				expect(BuildLedger.ownerOf(ledger, id)).toBeNil()
				expect(BuildLedger.kindOf(ledger, id)).toBeNil()
				expect(BuildLedger.ratio(ledger, id)).toBeNil()
				expect(BuildLedger.hp(ledger, id)).toBeNil()
			end
		end)
	end)

	t.describe(
		"add·canAdd 검사 순서: BadId → Duplicate → BadKind → BadOwner → KindLimit → AlarmLimit → TotalLimit → Ok",
		function()
			t.test("BadId · Duplicate 가 종류·소유자 검사보다 먼저", function()
				local ledger = ledgerWith({ { "B1", "1", "Wall" } })
				for _, badId in { "", 5, true } do
					expect(BuildLedger.add(CFG, Registry, ledger, badId, 7, "Nope")).toBe("BadId")
				end
				expect(BuildLedger.add(CFG, Registry, ledger, "B1", 7, "Nope")).toBe("Duplicate")
				expect(BuildLedger.add(CFG, Registry, ledger, "B2", 7, "Nope")).toBe("BadKind")
				expect(BuildLedger.add(CFG, Registry, ledger, "B2", 7, "Wall")).toBe("BadOwner")
				expect(BuildLedger.count(ledger)).toBe(1)
			end)

			t.test(
				"BadKind: 문자열이 아니거나 registry 에 없는 종류, BadOwner: 비어 있지 않은 문자열이 아님",
				function()
					local ledger = BuildLedger.new()
					for _, kind in { "Nope", 3, false } do
						expect(BuildLedger.canAdd(CFG, Registry, ledger, "1", kind)).toBe("BadKind")
					end
					for _, owner in { "", 3, true } do
						expect(BuildLedger.canAdd(CFG, Registry, ledger, owner, "Wall")).toBe("BadOwner")
					end
					expect(BuildLedger.canAdd(CFG, Registry, ledger, nil, "Wall")).toBe("BadOwner")
				end
			)

			t.test(
				"KindLimit 경계: 개수가 상한 미만이면 Ok, 상한에 닿으면 거절(다른 소유자·다른 종류는 영향 없음)",
				function()
					local ledger = BuildLedger.new()
					expect(BuildLedger.add(CFG, Registry, ledger, "B1", "1", "Wall")).toBe("Ok")
					expect(BuildLedger.canAdd(CFG, Registry, ledger, "1", "Wall")).toBe("Ok") -- 1/2
					expect(BuildLedger.add(CFG, Registry, ledger, "B2", "1", "Wall")).toBe("Ok")
					expect(BuildLedger.add(CFG, Registry, ledger, "B3", "1", "Wall")).toBe("KindLimit") -- 2/2
					expect(BuildLedger.canAdd(CFG, Registry, ledger, "2", "Wall")).toBe("Ok")
					expect(BuildLedger.canAdd(CFG, Registry, ledger, "1", "Tripwire")).toBe("Ok")
					expect(BuildLedger.count(ledger, "1", "Wall")).toBe(2)
				end
			)

			-- 경보 2개(소유자 A 감압판, B 트립와이어) + 벽 2개(D) = 전체 4개 = MaxTotal
			local function full()
				return ledgerWith({
					{ "B1", "A", "PressurePlate" },
					{ "B2", "B", "Tripwire" },
					{ "B3", "D", "Wall" },
					{ "B4", "D", "Wall" },
				})
			end

			t.test(
				"AlarmLimit: 경보 장치만 서버 전체 경보 상한을 받고 벽은 받지 않는다(상한 미만이면 Ok)",
				function()
					local ledger = ledgerWith({ { "B1", "A", "PressurePlate" }, { "B3", "D", "Wall" } })
					expect(BuildLedger.canAdd(CFG, Registry, ledger, "B", "Tripwire")).toBe("Ok") -- 경보 1/2
					BuildLedger.add(BIG, Registry, ledger, "B2", "B", "Tripwire")
					expect(BuildLedger.canAdd(CFG, Registry, ledger, "C", "PressurePlate")).toBe("AlarmLimit") -- 경보 2/2
					expect(BuildLedger.canAdd(CFG, Registry, ledger, "C", "Wall")).toBe("Ok")
				end
			)

			t.test("KindLimit 이 AlarmLimit 보다, AlarmLimit 이 TotalLimit 보다 먼저", function()
				local ledger = full()
				expect(BuildLedger.canAdd(CFG, Registry, ledger, "A", "PressurePlate")).toBe("KindLimit")
				expect(BuildLedger.canAdd(CFG, Registry, ledger, "C", "PressurePlate")).toBe("AlarmLimit")
				expect(BuildLedger.canAdd(CFG, Registry, ledger, "C", "Wall")).toBe("TotalLimit")
			end)

			t.test("canAdd 는 장부를 바꾸지 않고, 실패한 add 도 장부를 바꾸지 않는다", function()
				local ledger = full()
				expect(BuildLedger.canAdd(CFG, Registry, ledger, "C", "Wall")).toBe("TotalLimit")
				expect(BuildLedger.add(CFG, Registry, ledger, "B9", "C", "Wall")).toBe("TotalLimit")
				expect(BuildLedger.count(ledger)).toBe(4)
				expect(BuildLedger.get(ledger, "B9")).toBeNil()
				BuildLedger.remove(ledger, "B3")
				expect(BuildLedger.add(CFG, Registry, ledger, "B9", "C", "Wall")).toBe("Ok")
			end)

			t.test("설정에 상한이 없으면 error(설정 오류)", function()
				local ok = pcall(
					BuildLedger.canAdd,
					{ Limits = { PerPlayerKind = {} } },
					Registry,
					BuildLedger.new(),
					"1",
					"Wall"
				)
				expect(ok).toBe(false)
			end)
		end
	)

	t.describe("damage", function()
		t.test("정상 피해: Applied·HpBefore·HpAfter, 소수 가능", function()
			local ledger = ledgerWith({ { "B1", "1", "Tripwire" } })
			local result = BuildLedger.damage(ledger, "B1", 20.25)
			expect(result.Code).toBe("Ok")
			expect(result.Applied).toBe(20.25)
			expect(result.HpBefore).toBe(120.5)
			expect(result.HpAfter).toBe(100.25)
			expect(result.Destroyed).toBe(false)
			expect(result.OwnerKey).toBe("1")
			expect(result.Kind).toBe("Tripwire")
			expect(BuildLedger.ratio(ledger, "B1")).toBeNear(100.25 / 120.5, 1e-9)
		end)

		t.test(
			"HP 이상의 피해는 HP 로 잘리고(0 아래로 안 내려감) Destroyed, 항목은 장부에 남는다",
			function()
				local ledger = ledgerWith({ { "B1", "1", "Wall" } })
				local result = BuildLedger.damage(ledger, "B1", 5000)
				expect(result.Applied).toBe(600)
				expect(result.HpAfter).toBe(0)
				expect(result.Destroyed).toBe(true)
				expect(BuildLedger.get(ledger, "B1")).never.toBeNil()
				expect(BuildLedger.ratio(ledger, "B1")).toBe(0)
			end
		)

		t.test("경계: 정확히 HP 만큼은 Destroyed, 1 모자라면 Destroyed 아님", function()
			local ledger = ledgerWith({ { "B1", "1", "Wall" }, { "B2", "1", "Wall" } })
			expect(BuildLedger.damage(ledger, "B1", 599).Destroyed).toBe(false)
			expect(BuildLedger.damage(ledger, "B1", 1).Destroyed).toBe(true)
			expect(BuildLedger.damage(ledger, "B2", 600).Destroyed).toBe(true)
		end)

		t.test("이미 HP 0 이면 Dead(Applied 0) — 같은 틱의 중복 피해를 거른다", function()
			local ledger = ledgerWith({ { "B1", "1", "Wall" } })
			BuildLedger.damage(ledger, "B1", 600)
			local again = BuildLedger.damage(ledger, "B1", 10)
			expect(again.Code).toBe("Dead")
			expect(again.Applied).toBe(0)
			expect(again.OwnerKey).toBe("1")
			expect(BuildLedger.hp(ledger, "B1")).toBe(0)
		end)

		t.test("Unknown(Id 가 없음·문자열 아님) 이 Invalid(양이 이상함) 보다 먼저", function()
			local ledger = ledgerWith({ { "B1", "1", "Wall" } })
			expect(BuildLedger.damage(ledger, "B2", -1).Code).toBe("Unknown")
			expect(BuildLedger.damage(ledger, 1, 10).Code).toBe("Unknown")
			for _, amount in { 0, -5, 0 / 0, math.huge, -math.huge, "10", true } do
				local result = BuildLedger.damage(ledger, "B1", amount)
				expect(result.Code).toBe("Invalid")
				expect(result.Applied).toBe(0)
			end
			expect(BuildLedger.hp(ledger, "B1")).toBe(600)
		end)
	end)

	t.describe("remove·removeOwner·조회", function()
		t.test("remove 는 마지막 상태를 돌려주고 두 번째는 nil", function()
			local ledger = ledgerWith({ { "B1", "1", "Wall" } })
			BuildLedger.damage(ledger, "B1", 100)
			local entry = BuildLedger.remove(ledger, "B1")
			expect(entry.Hp).toBe(500)
			expect(BuildLedger.remove(ledger, "B1")).toBeNil()
			expect(BuildLedger.remove(ledger, 5)).toBeNil()
			expect(BuildLedger.count(ledger)).toBe(0)
		end)

		t.test(
			"removeOwner 는 그 소유자의 것만 Id 오름차순(문자열 순서)으로 제거한다",
			function()
				local ledger = ledgerWith({
					{ "B2", "1", "Wall" },
					{ "B10", "1", "Tripwire" },
					{ "B3", "2", "Wall" },
					{ "B1", "1", "PressurePlate" },
				})
				local removed = BuildLedger.removeOwner(ledger, "1")
				local ids = {}
				for _, entry in removed do
					table.insert(ids, entry.Id)
				end
				expect(ids).toEqual({ "B1", "B10", "B2" })
				expect(BuildLedger.ids(ledger)).toEqual({ "B3" })
				expect(BuildLedger.removeOwner(ledger, "1")).toEqual({})
				expect(BuildLedger.removeOwner(ledger, 5)).toEqual({})
			end
		)

		t.test("count·alarmCount·idsOf·countsOf", function()
			local ledger = ledgerWith({
				{ "B1", "1", "Wall" },
				{ "B2", "1", "Wall" },
				{ "B3", "1", "PressurePlate" },
				{ "B4", "2", "Tripwire" },
				{ "B5", "2", "Wall" },
			})
			expect(BuildLedger.count(ledger)).toBe(5)
			expect(BuildLedger.count(ledger, "1")).toBe(3)
			expect(BuildLedger.count(ledger, "1", "Wall")).toBe(2)
			expect(BuildLedger.count(ledger, "2", "Wall")).toBe(1)
			expect(BuildLedger.count(ledger, "9")).toBe(0)
			expect(BuildLedger.alarmCount(Registry, ledger)).toBe(2)
			expect(BuildLedger.idsOf(ledger, "1")).toEqual({ "B1", "B2", "B3" })
			expect(BuildLedger.idsOf(ledger, "9")).toEqual({})
			expect(BuildLedger.countsOf(Registry, ledger, "1")).toEqual({ Wall = 2, PressurePlate = 1, Tripwire = 0, Refinery = 0 })
			expect(BuildLedger.countsOf(Registry, ledger, "9")).toEqual({ Wall = 0, PressurePlate = 0, Tripwire = 0, Refinery = 0 })
		end)

		t.test("장부 둘은 서로 독립이다", function()
			local a, b = BuildLedger.new(), BuildLedger.new()
			BuildLedger.add(CFG, Registry, a, "B1", "1", "Wall")
			expect(BuildLedger.count(b)).toBe(0)
		end)
	end)

	t.describe(
		"damageAllowed(D-269): 괴수 근접·중화기만, 소총·방공 포탄·환경·아군은 무피해",
		function()
			t.test("종류 표", function()
				local rules = { Bullet = false, Melee = true, Heavy = true, Explosion = false, Environment = false }
				local cases = {
					{ "Melee", false, true },
					{ "Heavy", false, true },
					{ "Bullet", false, false },
					{ "Explosion", false, false },
					{ "Environment", false, false },
					{ "Laser", false, false }, -- 모르는 종류는 닫는 쪽으로
					{ "Melee", true, false }, -- 아군이면 무피해
					{ "Heavy", true, false },
					{ "Melee", nil, true },
				}
				for _, case in cases do
					expect(BuildLedger.damageAllowed(rules, case[1], case[2])).toBe(case[3])
				end
				for _, kind in { 5, true } do
					expect(BuildLedger.damageAllowed(rules, kind, false)).toBe(false)
				end
				expect(BuildLedger.damageAllowed(rules, nil, false)).toBe(false)
			end)

			t.test("값이 true 가 아니면(문자열 등) 허용하지 않는다", function()
				expect(BuildLedger.damageAllowed({ Melee = "yes" }, "Melee", false)).toBe(false)
			end)
		end
	)

	t.describe("실제 Config.Build·Data/BuildKinds 연결", function()
		t.test(
			"실제 설정으로 등록한 HP 는 Structures[종류].Hp 이고, 실제 DamageKinds 는 Heavy·Melee 만 허용한다",
			function()
				local ledger = BuildLedger.new()
				for index, kind in Registry.List do
					expect(BuildLedger.add(RealConfig, Registry, ledger, "B" .. index, "1", kind)).toBe("Ok")
					expect(BuildLedger.hp(ledger, "B" .. index)).toBe(RealConfig.Structures[kind].Hp)
				end
				local allowed = {}
				for kind in RealConfig.DamageKinds do
					if BuildLedger.damageAllowed(RealConfig.DamageKinds, kind, false) then
						table.insert(allowed, kind)
					end
				end
				table.sort(allowed)
				expect(allowed).toEqual({ "Heavy", "Melee" })
			end
		)
	end)
end
