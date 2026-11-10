--!nonstrict
-- 8단계 base-logic: Logic/BaseLedger 구조물 HP 장부. 계약: docs/stages/stage-8.md §3.1·§9.2, 결정 D-203·D-206.
-- 사양 문장: "기지 구조물 HP 합계가 50% 이하가 되면 반파" 의 입력(합계 비율) · "소총은 파괴하지 못한다".
-- 시험이 쓰는 기지 정의·설정은 이 파일 안의 고정값이다(Config 를 조정해도 깨지지 않게).
return function(t)
	local expect = t.expect
	local Ledger = t.load("shared/Logic/BaseLedger")

	local function newLedger()
		return Ledger.new({
			{ Id = "A", Structures = { { Id = "A/a1", MaxHp = 100 }, { Id = "A/a2", MaxHp = 300 } } },
			{ Id = "B", Structures = { { Id = "B/b1", MaxHp = 50 } } },
		})
	end

	t.describe("장부 만들기(설정 오류는 error)", function()
		t.test("기지·구조물 순서가 입력 순서이고 합계는 구조물에서 다시 센다", function()
			local ledger = newLedger()
			expect(Ledger.baseIds(ledger)).toEqual({ "A", "B" })
			expect(Ledger.structureIds(ledger, "A")).toEqual({ "A/a1", "A/a2" })
			local current, max = Ledger.totals(ledger, "A")
			expect({ current, max }).toEqual({ 400, 400 })
			expect(Ledger.ratio(ledger, "A")).toBe(1)
			expect(Ledger.baseOf(ledger, "B/b1")).toBe("B")
			local hp, maxHp = Ledger.hp(ledger, "A/a2")
			expect({ hp, maxHp }).toEqual({ 300, 300 })
		end)

		t.test("남는 필드(TotalMaxHp 등)는 무시한다", function()
			local ledger =
				Ledger.new({ { Id = "A", TotalMaxHp = 9999, Structures = { { Id = "x", MaxHp = 10, Kind = "k" } } } })
			local _, max = Ledger.totals(ledger, "A")
			expect(max).toBe(10)
		end)

		t.test("중복 Id·비양수·비유한 MaxHp·빈 기지·빈 Id 는 오류다", function()
			local bad = {
				{
					{ Id = "A", Structures = { { Id = "x", MaxHp = 1 } } },
					{ Id = "A", Structures = { { Id = "y", MaxHp = 1 } } },
				},
				{
					{ Id = "A", Structures = { { Id = "x", MaxHp = 1 } } },
					{ Id = "B", Structures = { { Id = "x", MaxHp = 1 } } },
				},
				{ { Id = "A", Structures = { { Id = "x", MaxHp = 0 } } } },
				{ { Id = "A", Structures = { { Id = "x", MaxHp = -5 } } } },
				{ { Id = "A", Structures = { { Id = "x", MaxHp = 0 / 0 } } } },
				{ { Id = "A", Structures = { { Id = "x", MaxHp = math.huge } } } },
				{ { Id = "A", Structures = {} } },
				{ { Id = "", Structures = { { Id = "x", MaxHp = 1 } } } },
				{ { Id = "A", Structures = { { Id = "", MaxHp = 1 } } } },
			}
			for index, bases in bad do
				local ok = pcall(Ledger.new, bases)
				expect({ index, ok }).toEqual({ index, false })
			end
		end)
	end)

	t.describe("damage: 피해·클램프·코드", function()
		t.test("피해는 그 구조물 HP 만 깎고 기지 합계 비율을 돌려준다", function()
			local ledger = newLedger()
			local result = Ledger.damage(ledger, "A/a2", 100)
			expect(result).toEqual({
				Code = "Ok",
				Applied = 100,
				HpBefore = 300,
				HpAfter = 200,
				BaseId = "A",
				BaseRatio = 0.75,
			})
			expect(Ledger.hp(ledger, "A/a1")).toBe(100)
			expect(Ledger.ratio(ledger, "B")).toBe(1)
		end)

		t.test("HP 는 0 아래로 내려가지 않는다(클램프): Applied = min(피해, 현재 HP)", function()
			local ledger = newLedger()
			local result = Ledger.damage(ledger, "A/a1", 1e9)
			expect({ result.Code, result.Applied, result.HpBefore, result.HpAfter }).toEqual({ "Ok", 100, 100, 0 })
			expect(Ledger.hp(ledger, "A/a1")).toBe(0)
			expect(Ledger.ratio(ledger, "A")).toBe(0.75)
		end)

		t.test("피해량은 소수도 된다(올림·내림 없음)", function()
			local ledger = newLedger()
			local result = Ledger.damage(ledger, "B/b1", 0.25)
			expect(result.Applied).toBe(0.25)
			expect(result.HpAfter).toBe(49.75)
		end)

		t.test("이미 HP 0 인 구조물은 Dead(Applied 0, 기지 비율은 돌려준다)", function()
			local ledger = newLedger()
			Ledger.damage(ledger, "A/a1", 100)
			local result = Ledger.damage(ledger, "A/a1", 5)
			expect({ result.Code, result.Applied, result.HpBefore, result.HpAfter, result.BaseId, result.BaseRatio }).toEqual({
				"Dead",
				0,
				0,
				0,
				"A",
				0.75,
			})
		end)

		t.test("알 수 없는 구조물(비문자열 포함)은 Unknown, 장부는 그대로", function()
			local ledger = newLedger()
			for _, id in { "nope", 5, false, {} } do
				local result = Ledger.damage(ledger, id, 10)
				expect({ result.Code, result.Applied, result.HpBefore, result.HpAfter, result.BaseId }).toEqual({
					"Unknown",
					0,
					0,
					0,
					nil,
				})
			end
			expect(Ledger.ratio(ledger, "A")).toBe(1)
			expect(Ledger.damage(ledger, nil, 10).Code).toBe("Unknown")
		end)

		t.test("비양수·비유한·비숫자 피해는 Invalid(Unknown 이 먼저)", function()
			local ledger = newLedger()
			for _, amount in { 0, -1, 0 / 0, math.huge, -math.huge, "10", false } do
				local result = Ledger.damage(ledger, "A/a1", amount)
				expect({ result.Code, result.Applied, result.BaseId }).toEqual({ "Invalid", 0, nil })
			end
			expect(Ledger.damage(ledger, "nope", -1).Code).toBe("Unknown")
			expect(Ledger.hp(ledger, "A/a1")).toBe(100)
		end)
	end)

	t.describe("restoreBase: 기지 전체를 원상 재건", function()
		t.test(
			"그 기지의 모든 구조물을 최대로 되돌리고 다른 기지는 건드리지 않는다",
			function()
				local ledger = newLedger()
				Ledger.damage(ledger, "A/a1", 100)
				Ledger.damage(ledger, "A/a2", 250)
				Ledger.damage(ledger, "B/b1", 10)
				expect(Ledger.restoreBase(ledger, "A")).toBe(true)
				expect(Ledger.ratio(ledger, "A")).toBe(1)
				expect(Ledger.hp(ledger, "B/b1")).toBe(40)
			end
		)

		t.test("모르는 기지는 false 이고 장부는 그대로", function()
			local ledger = newLedger()
			Ledger.damage(ledger, "A/a1", 10)
			expect(Ledger.restoreBase(ledger, "Z")).toBe(false)
			expect(Ledger.restoreBase(ledger, 5)).toBe(false)
			expect(Ledger.hp(ledger, "A/a1")).toBe(90)
		end)
	end)

	t.describe("조회는 모르는 값에 nil", function()
		t.test("hp·baseOf·ratio·totals·structureIds 모두 nil 이고 복사본을 돌려준다", function()
			local ledger = newLedger()
			expect(Ledger.hp(ledger, "x")).toBeNil()
			expect(Ledger.baseOf(ledger, "x")).toBeNil()
			expect(Ledger.ratio(ledger, "x")).toBeNil()
			expect(Ledger.totals(ledger, "x")).toBeNil()
			expect(Ledger.structureIds(ledger, "x")).toBeNil()
			local ids = Ledger.structureIds(ledger, "A")
			table.insert(ids, "junk")
			table.insert(Ledger.baseIds(ledger), "junk")
			expect(Ledger.structureIds(ledger, "A")).toEqual({ "A/a1", "A/a2" })
			expect(Ledger.baseIds(ledger)).toEqual({ "A", "B" })
		end)
	end)

	t.describe("kindAllowed: 소총은 파괴하지 못한다(닫는 쪽 실패)", function()
		local kinds = { Bullet = false, Melee = true, Heavy = true, Environment = false }

		t.test("Bullet·Environment 는 거짓, Melee·Heavy 는 참", function()
			expect(Ledger.kindAllowed(kinds, "Bullet")).toBe(false)
			expect(Ledger.kindAllowed(kinds, "Environment")).toBe(false)
			expect(Ledger.kindAllowed(kinds, "Melee")).toBe(true)
			expect(Ledger.kindAllowed(kinds, "Heavy")).toBe(true)
		end)

		t.test("모르는 종류·비문자열·true 가 아닌 값은 거짓", function()
			expect(Ledger.kindAllowed(kinds, "Nope")).toBe(false)
			expect(Ledger.kindAllowed(kinds, nil)).toBe(false)
			expect(Ledger.kindAllowed(kinds, 5)).toBe(false)
			expect(Ledger.kindAllowed({ X = 1 }, "X")).toBe(false)
		end)
	end)

	t.describe("quantize: 복제용 비율(0·1 은 정말 0·1 일 때만)", function()
		t.test("step 의 배수로 반올림하고 0.5 는 위로", function()
			expect(Ledger.quantize(0.5, 0.05)).toBeNear(0.5, 1e-9)
			expect(Ledger.quantize(0.52, 0.05)).toBeNear(0.5, 1e-9)
			expect(Ledger.quantize(0.526, 0.05)).toBeNear(0.55, 1e-9)
			expect(Ledger.quantize(0.375, 0.25)).toBeNear(0.5, 1e-9)
			expect(Ledger.quantize(0.125, 0.25)).toBeNear(0.25, 1e-9)
		end)

		t.test("0 과 1 은 정말 0·1 일 때만: 0 초과는 최소 step, 1 미만은 최대 1 - step", function()
			expect(Ledger.quantize(0, 0.05)).toBe(0)
			expect(Ledger.quantize(1, 0.05)).toBe(1)
			expect(Ledger.quantize(0.001, 0.05)).toBeNear(0.05, 1e-9)
			expect(Ledger.quantize(0.024, 0.05)).toBeNear(0.05, 1e-9)
			expect(Ledger.quantize(0.999, 0.05)).toBeNear(0.95, 1e-9)
			expect(Ledger.quantize(0.976, 0.05)).toBeNear(0.95, 1e-9)
		end)

		t.test(
			"같은 칸은 부동소수 오차 없이 정확히 같은 값(0.97475 와 0.975 모두 0.95)",
			function()
				expect(Ledger.quantize(0.97475, 0.05)).toBe(0.95)
				expect(Ledger.quantize(0.975, 0.05)).toBe(0.95)
				expect(Ledger.quantize(0.999, 0.05)).toBe(0.95)
				expect(Ledger.quantize(0.001, 0.05)).toBe(0.05)
				for k = 1, 19 do
					local lo = Ledger.quantize((k - 0.4) / 20, 0.05)
					local hi = Ledger.quantize((k + 0.4) / 20, 0.05)
					expect(lo).toBe(hi)
				end
			end
		)

		t.test("범위 밖은 [0, 1] 로 자르고 비유한은 1", function()
			expect(Ledger.quantize(-3, 0.05)).toBe(0)
			expect(Ledger.quantize(7, 0.05)).toBe(1)
			expect(Ledger.quantize(0 / 0, 0.05)).toBe(1)
			expect(Ledger.quantize(math.huge, 0.05)).toBe(1)
			expect(Ledger.quantize(-math.huge, 0.05)).toBe(1)
		end)

		t.test("step 이 0 < step <= 1 인 유한한 수가 아니면 오류(설정 오류)", function()
			for _, step in { 0, -0.1, 1.5, 0 / 0, math.huge } do
				expect(pcall(Ledger.quantize, 0.5, step)).toBe(false)
			end
			expect(pcall(Ledger.quantize, 0.5, 1)).toBe(true)
		end)
	end)

	t.describe("publishDecision: 복제 Attribute 스로틀", function()
		local cfg = { RatioStep = 0.05, MinInterval = 1 }

		t.test("처음(last = nil)은 항상 쓴다", function()
			local publish, nextState, value = Ledger.publishDecision(cfg, nil, 1, 10, false)
			expect(publish).toBe(true)
			expect(nextState).toEqual({ Value = 1, At = 10 })
			expect(value).toBe(1)
		end)

		t.test("값이 그대로면 쓰지 않고 상태·시각도 그대로", function()
			local last = { Value = 0.5, At = 10 }
			local publish, nextState = Ledger.publishDecision(cfg, last, 0.51, 99, false)
			expect(publish).toBe(false)
			expect(nextState).toBe(last)
		end)

		t.test(
			"값이 바뀌어도 MinInterval 안이면 미루고(상태 그대로), 경계(정확히 MinInterval)에는 쓴다",
			function()
				local last = { Value = 0.5, At = 10 }
				local early, earlyState, earlyValue = Ledger.publishDecision(cfg, last, 0.3, 10.5, false)
				expect(early).toBe(false)
				expect(earlyState).toBe(last)
				expect(earlyValue).toBeNear(0.3, 1e-9)
				local publish, nextState = Ledger.publishDecision(cfg, last, 0.3, 11, false)
				expect(publish).toBe(true)
				expect(nextState.At).toBe(11)
				expect(nextState.Value).toBeNear(0.3, 1e-9)
			end
		)

		t.test("force 는 간격·같은 값과 무관하게 쓴다", function()
			local last = { Value = 0.5, At = 10 }
			local publish, nextState = Ledger.publishDecision(cfg, last, 0.5, 10.1, true)
			expect(publish).toBe(true)
			expect(nextState).toEqual({ Value = 0.5, At = 10.1 })
		end)

		t.test("now 가 비유한이면 처음 값만 쓰고(At = 0) 그 밖에는 안 쓴다", function()
			local publish, nextState = Ledger.publishDecision(cfg, nil, 0.4, 0 / 0, false)
			expect(publish).toBe(true)
			expect(nextState.At).toBe(0)
			local last = { Value = 0.5, At = 10 }
			local again, againState = Ledger.publishDecision(cfg, last, 0.1, math.huge, true)
			expect(again).toBe(false)
			expect(againState).toBe(last)
		end)

		t.test("설정 오류(MinInterval 음수·비유한, RatioStep 이상)는 오류", function()
			expect(pcall(Ledger.publishDecision, { RatioStep = 0.05, MinInterval = -1 }, nil, 1, 0, false)).toBe(false)
			expect(pcall(Ledger.publishDecision, { RatioStep = 0, MinInterval = 1 }, nil, 1, 0, false)).toBe(false)
		end)
	end)
end
