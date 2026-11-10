--!nonstrict
-- 7b단계 deck-logic: Logic/CarrierRepair 아군 함선 수리 계획. 계약: docs/stages/stage-7b.md §3.2·§9.2, 결정 D-196~D-199.
-- 사양 문장: "항모는 반경 안의 아군 함선 체력을 주기적으로 수리·회복한다(반경과 회복량은 Config)."
-- 시험이 쓰는 설정은 이 파일 안의 고정값이다(Config 를 조정해도 깨지지 않게). 실제 Config 와의 관계는 carrier_config.spec 이 본다.
return function(t)
	local expect = t.expect
	local Repair = t.load("shared/Logic/CarrierRepair")
	local TableUtil = t.load("shared/Util/TableUtil")

	local function cfgWith(extra)
		local cfg = {
			Interval = 1,
			Radius = 250,
			AmountRatio = 0.01,
			IncludeSelf = false,
			AllyMode = "Faction",
			AllowStacking = false,
			MaxCarriersPerTick = 50,
			MaxShipsConsidered = 100,
			MaxRepairsPerTick = 100,
		}
		for key, value in extra or {} do
			cfg[key] = if value == "<nil>" then nil else value
		end
		return cfg
	end

	local function carrier(key, x, z, extra)
		local value = { Key = key, Faction = "Military", OwnerUserId = 1, X = x, Z = z }
		for k, v in extra or {} do
			value[k] = if v == "<nil>" then nil else v
		end
		return value
	end
	local function ship(key, x, z, health, extra)
		local value = {
			Key = key,
			Faction = "Military",
			OwnerUserId = 2,
			X = x,
			Z = z,
			Health = health,
			MaxHealth = 8000,
			Alive = true,
		}
		for k, v in extra or {} do
			value[k] = if v == "<nil>" then nil else v
		end
		return value
	end

	local function keysOf(orders)
		local keys = {}
		for _, order in orders do
			table.insert(keys, order.Key)
		end
		return keys
	end

	t.describe("amountFor: 한 번의 회복량 = 최대 체력 x AmountRatio", function()
		t.test("함선마다 최대 체력의 같은 비율(구축함 8000 → 80, 항모 20000 → 200)", function()
			expect(Repair.amountFor(cfgWith(), 8000)).toBeNear(80, 1e-9)
			expect(Repair.amountFor(cfgWith(), 20000)).toBeNear(200, 1e-9)
			expect(Repair.amountFor(cfgWith({ AmountRatio = 0.5 }), 8000)).toBeNear(4000, 1e-9)
		end)

		t.test("최대 체력이 유한한 양수가 아니면 0", function()
			for _, bad in { 0, -10, 0 / 0, math.huge } do
				expect(Repair.amountFor(cfgWith(), bad)).toBe(0)
			end
		end)

		t.test("AmountRatio 가 유한한 양수가 아니면 설정 오류(error)", function()
			for _, bad in { 0, -0.1, 0 / 0, math.huge, "<nil>" } do
				expect(function()
					Repair.amountFor(cfgWith({ AmountRatio = bad }), 8000)
				end).toThrow("AmountRatio")
			end
		end)
	end)

	t.describe("isAlly: 아군 판정(군대 진영 전체 / 같은 소유자)", function()
		t.test("Faction 모드: 진영이 같으면 소유자·소유자 유무와 무관하게 아군", function()
			expect(Repair.isAlly("Faction", carrier("A", 0, 0), ship("S", 0, 0, 1))).toBe(true)
			expect(
				Repair.isAlly(
					"Faction",
					carrier("A", 0, 0, { OwnerUserId = "<nil>" }),
					ship("S", 0, 0, 1, { OwnerUserId = "<nil>" })
				)
			).toBe(true)
			expect(Repair.isAlly("Faction", carrier("A", 0, 0), ship("S", 0, 0, 1, { Faction = "Civilian" }))).toBe(
				false
			)
		end)

		t.test(
			"Owner 모드: 둘 다 소유자가 있고 같을 때만, 소유자 없는 항모는 아무도 안 고친다",
			function()
				expect(Repair.isAlly("Owner", carrier("A", 0, 0), ship("S", 0, 0, 1, { OwnerUserId = 1 }))).toBe(true)
				expect(Repair.isAlly("Owner", carrier("A", 0, 0), ship("S", 0, 0, 1, { OwnerUserId = 2 }))).toBe(false)
				expect(Repair.isAlly("Owner", carrier("A", 0, 0), ship("S", 0, 0, 1, { OwnerUserId = "<nil>" }))).toBe(
					false
				)
				expect(
					Repair.isAlly(
						"Owner",
						carrier("A", 0, 0, { OwnerUserId = "<nil>" }),
						ship("S", 0, 0, 1, { OwnerUserId = "<nil>" })
					)
				).toBe(false)
			end
		)

		t.test("모르는 mode 는 error", function()
			expect(function()
				Repair.isAlly("Clan", carrier("A", 0, 0), ship("S", 0, 0, 1))
			end).toThrow("AllyMode")
		end)
	end)

	t.describe("plan: 반경 안의 아군 함선만, 부족분 이내로", function()
		t.test(
			"반경 안의 부상 함선은 AmountRatio 만큼 주문, 반경 밖은 주문 없음(경계 포함)",
			function()
				local orders = Repair.plan(cfgWith(), { carrier("A", 0, 0) }, {
					ship("in", 100, 0, 4000),
					ship("edge", 250, 0, 4000),
					ship("diag", 150, 200, 4000), -- 거리 정확히 250
					ship("out", 250.001, 0, 4000),
					ship("far", 1000, 1000, 4000),
				})
				expect(keysOf(orders)).toEqual({ "in", "edge", "diag" })
				for _, order in orders do
					expect(order.Amount).toBeNear(80, 1e-9)
					expect(order.Carrier).toBe("A")
				end
			end
		)

		t.test("거리는 수평이다(높이는 입력에 없다) — 항모를 중심으로 모든 방향", function()
			local orders = Repair.plan(cfgWith(), { carrier("A", 500, -300) }, {
				ship("east", 740, -300, 1),
				ship("west", 260, -300, 1),
				ship("north", 500, -540, 1),
				ship("south", 500, -59, 1),
			})
			expect(#orders).toBe(4)
		end)

		t.test(
			"회복량은 최대 체력을 넘지 않게 부족분으로 자른다, 가득 찬 함선은 주문 없음",
			function()
				local orders = Repair.plan(cfgWith(), { carrier("A", 0, 0) }, {
					ship("almost", 10, 0, 7990),
					ship("full", 10, 0, 8000),
					ship("over", 10, 0, 9000),
					ship("exact", 10, 0, 7920),
				})
				expect(keysOf(orders)).toEqual({ "almost", "exact" })
				expect(orders[1].Amount).toBeNear(10, 1e-9)
				expect(orders[2].Amount).toBeNear(80, 1e-9)
			end
		)

		t.test("파괴된 함선(Alive = false 또는 Health <= 0)은 회복 불가", function()
			local orders = Repair.plan(cfgWith(), { carrier("A", 0, 0) }, {
				ship("dead", 10, 0, 100, { Alive = false }),
				ship("zero", 10, 0, 0),
				ship("negative", 10, 0, -50),
				ship("alive", 10, 0, 100),
			})
			expect(keysOf(orders)).toEqual({ "alive" })
		end)

		t.test("진영이 다른 함선은 제외(Faction 모드), 같은 소유자만(Owner 모드)", function()
			local ships = {
				ship("ally", 10, 0, 1),
				ship("civilian", 10, 0, 1, { Faction = "Civilian" }),
				ship("mine", 10, 0, 1, { OwnerUserId = 1 }),
			}
			expect(keysOf(Repair.plan(cfgWith(), { carrier("A", 0, 0) }, ships))).toEqual({ "ally", "mine" })
			expect(keysOf(Repair.plan(cfgWith({ AllyMode = "Owner" }), { carrier("A", 0, 0) }, ships))).toEqual({
				"mine",
			})
		end)

		t.test("항모 자신은 제외(IncludeSelf = false), 켜면 포함, 다른 항모는 항상 포함", function()
			local carriers = { carrier("A", 0, 0), carrier("B", 100, 0) }
			local ships = { ship("A", 0, 0, 100), ship("B", 100, 0, 100) }
			local base = Repair.plan(cfgWith(), carriers, ships)
			expect(#base).toBe(2)
			expect(base[1]).toEqual({ Key = "B", Amount = base[1].Amount, Carrier = "A" }) -- A 가 B 를
			expect(base[2]).toEqual({ Key = "A", Amount = base[2].Amount, Carrier = "B" }) -- B 가 A 를
			local withSelf = Repair.plan(cfgWith({ IncludeSelf = true, AllowStacking = true }), carriers, ships)
			expect(#withSelf).toBe(4)
			local single = Repair.plan(
				cfgWith({ IncludeSelf = true }),
				{ carrier("A", 0, 0) },
				{ ship("A", 0, 0, 100) }
			)
			expect(keysOf(single)).toEqual({ "A" })
		end)

		t.test("항모가 없거나 함선이 없으면 빈 목록", function()
			expect(Repair.plan(cfgWith(), {}, { ship("S", 0, 0, 1) })).toEqual({})
			expect(Repair.plan(cfgWith(), { carrier("A", 0, 0) }, {})).toEqual({})
		end)

		t.test("위치·체력이 유한하지 않은 항목은 건너뛴다(오류 없음)", function()
			local orders = Repair.plan(cfgWith(), { carrier("N", 0 / 0, 0), carrier("A", 0, 0) }, {
				ship("nanX", 0 / 0, 0, 1),
				ship("nanHealth", 10, 0, 0 / 0),
				ship("nanMax", 10, 0, 1, { MaxHealth = 0 / 0 }),
				ship("infZ", 10, math.huge, 1),
				ship("ok", 10, 0, 1),
			})
			expect(keysOf(orders)).toEqual({ "ok" })
			expect(orders[1].Carrier).toBe("A")
		end)
	end)

	t.describe("plan: 겹치는 항모(AllowStacking)와 틱당 상한", function()
		local twoCarriers = { carrier("A", 0, 0), carrier("B", 100, 0) }

		t.test(
			"AllowStacking = false: 반경이 겹쳐도 함선은 한 틱에 한 번, 먼저 닿은 항모의 주문만",
			function()
				local orders = Repair.plan(cfgWith(), twoCarriers, { ship("S", 50, 0, 100) })
				expect(#orders).toBe(1)
				expect(orders[1].Carrier).toBe("A")
			end
		)

		t.test("AllowStacking = true: 항모마다 주문하되 합이 부족분을 넘지 않는다", function()
			local cfg = cfgWith({ AllowStacking = true })
			local both = Repair.plan(cfg, twoCarriers, { ship("S", 50, 0, 7900) }) -- 부족 100: 80 + 20
			expect(#both).toBe(2)
			expect(both[1].Amount).toBeNear(80, 1e-9)
			expect(both[2].Amount).toBeNear(20, 1e-9)
			expect(both[1].Carrier).toBe("A")
			expect(both[2].Carrier).toBe("B")
			local nearlyFull = Repair.plan(cfg, twoCarriers, { ship("S", 50, 0, 7990) }) -- 부족 10: 한 번으로 끝
			expect(#nearlyFull).toBe(1)
			expect(nearlyFull[1].Amount).toBeNear(10, 1e-9)
		end)

		t.test("MaxCarriersPerTick: 입력 순서 앞의 항모만 처리한다", function()
			local cfg = cfgWith({ MaxCarriersPerTick = 1, AllowStacking = true })
			local orders = Repair.plan(cfg, twoCarriers, { ship("S", 50, 0, 1) })
			expect(#orders).toBe(1)
			expect(orders[1].Carrier).toBe("A")
			expect(#Repair.plan(cfgWith({ MaxCarriersPerTick = 0 }), twoCarriers, { ship("S", 50, 0, 1) })).toBe(0)
		end)

		t.test("MaxShipsConsidered: 입력 순서 앞의 함선 후보만 본다", function()
			local cfg = cfgWith({ MaxShipsConsidered = 2 })
			local orders = Repair.plan(
				cfg,
				{ carrier("A", 0, 0) },
				{ ship("s1", 10, 0, 1), ship("s2", 20, 0, 1), ship("s3", 30, 0, 1) }
			)
			expect(keysOf(orders)).toEqual({ "s1", "s2" })
		end)

		t.test(
			"MaxRepairsPerTick: 주문이 상한에 닿으면 거기서 멈춘다(항모 순서 → 함선 순서)",
			function()
				local cfg = cfgWith({ MaxRepairsPerTick = 3 })
				local orders = Repair.plan(cfg, twoCarriers, {
					ship("s1", 10, 0, 1),
					ship("s2", 20, 0, 1),
					ship("s3", 30, 0, 1),
					ship("s4", 40, 0, 1),
				})
				expect(keysOf(orders)).toEqual({ "s1", "s2", "s3" })
				expect(#Repair.plan(cfgWith({ MaxRepairsPerTick = 0 }), twoCarriers, { ship("s1", 10, 0, 1) })).toBe(0)
			end
		)
	end)

	t.describe("plan: 입력 불변·결정성·설정 오류", function()
		t.test("입력을 바꾸지 않고 같은 입력에 같은 결과", function()
			local cfg = cfgWith({ AllowStacking = true })
			local carriers = { carrier("A", 0, 0), carrier("B", 100, 0) }
			local ships = { ship("S", 50, 0, 7900), ship("T", 400, 0, 100) }
			local copies = { TableUtil.deepCopy(cfg), TableUtil.deepCopy(carriers), TableUtil.deepCopy(ships) }
			local first = Repair.plan(cfg, carriers, ships)
			expect(Repair.plan(cfg, carriers, ships)).toEqual(first)
			expect(cfg).toEqual(copies[1])
			expect(carriers).toEqual(copies[2])
			expect(ships).toEqual(copies[3])
		end)

		t.test("설정 키 누락·비유한·모르는 AllyMode 는 대상이 없어도 error", function()
			for _, key in { "Radius", "AmountRatio", "MaxCarriersPerTick", "MaxShipsConsidered", "MaxRepairsPerTick" } do
				expect(function()
					Repair.plan(cfgWith({ [key] = "<nil>" }), {}, {})
				end).toThrow(key)
				expect(function()
					Repair.plan(cfgWith({ [key] = 0 / 0 }), {}, {})
				end).toThrow(key)
			end
			expect(function()
				Repair.plan(cfgWith({ AllyMode = "Clan" }), {}, {})
			end).toThrow("AllyMode")
		end)
	end)
end
