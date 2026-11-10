--!nonstrict
-- FarmService 획득 굴림·지급 시뮬레이션 스펙(실제 FarmService·WeaponService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10a.md §3.6 상호작용 ③④⑤·§9, 결정 D-248·D-249.
-- 사양 문장: "무기, 민간 차량(임시 2종), 개조 부품은 두 가지 방법으로 얻는다." / "맵의 집에서 파밍한 것은 잃으면 사라진다. 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다."(해금이 파밍을 승격)
--   무기 → 4단계 로드아웃(출처 Farmed), 차량 권리·개조 부품 → 서버 메모리 장부(Farm.State·Farm.Result). 굴림 규칙(가중·제외)은 farmloot.spec, 장부 규칙은 farmledger.spec. 여기서는 연결부의 적용 순서를 본다.
-- 파밍 한 번 = 난수 하나·아이템 하나·지점 하나. 해금한 상품·보유 무기·슬롯 가득·장부 상한은 굴림에서 빠지고, 고를 것이 없거나 지급이 실패하면 지점·쿨다운을 쓰지 않는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local expect = t.expect

	local FarmCfg = t.load("shared/Config/Farm")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local HOUSE_A, HOUSE_B = FarmWorld.IDS.A, FarmWorld.IDS.B
	local PISTOL, SMG = "Wpn_Pistol_T1", "Wpn_Smg_T1"
	local CAR1, CAR2 = "Civ_Vehicle_1", "Civ_Vehicle_2"
	local HEALTH = "Mod_Health"

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, farm = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function kindOf(itemId)
		if string.sub(itemId, 1, 4) == "Wpn_" then
			return "Weapon"
		elseif string.sub(itemId, 1, 12) == "Civ_Vehicle_" then
			return "Vehicle"
		end
		return "Mod"
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- itemId 가 뽑히는 난수로 집 하나를 뒤진다. 돌려주는 값: 그 사람에게 새로 간 Farm.Result 목록
	local function farmItem(world, player, houseId, itemId, excluded)
		world.clearFarmSends()
		world.setFarmRandom({ world.farmRandomFor(itemId, excluded) })
		world.triggerFarm(player, houseId or HOUSE_A)
		return world.farmResultsTo(player)
	end

	local function weaponsOf(world, player)
		local loadout = world.Services.WeaponService.getLoadout(player)
		local out = {}
		for _, slot in loadout.Slots do
			out[slot.WeaponId] = slot.Source
		end
		return out
	end

	t.describe(
		"획득 표의 모든 상품(무기 4·민간 차량 2·개조 부품 5)을 얻을 수 있다",
		function()
			local ids = {}
			for id in FarmCfg.Loot.Weights do
				table.insert(ids, id)
			end
			table.sort(ids)

			t.test("표에 11종 전부가 있다(무기 4·차량 2·부품 5)", function()
				expect(#ids).toBe(11)
				local counts = { Weapon = 0, Vehicle = 0, Mod = 0 }
				for _, id in ids do
					counts[kindOf(id)] += 1
				end
				expect(counts).toEqual({ Weapon = 4, Vehicle = 2, Mod = 5 })
			end)

			for _, id in ids do
				t.test(
					string.format(
						"%s: Farm.Result·Farmed 시그널·종류별 적용(무기 = 로드아웃 Farmed, 차량·부품 = 장부)",
						id
					),
					function()
						local world = newWorld()
						local player = world.addCivilianAt("A", HOUSE_A)
						local farmed = record(world.farmService().Farmed)
						local changed = record(world.farmService().LedgerChanged)
						local results = farmItem(world, player, HOUSE_A, id)
						local kind = kindOf(id)
						expect(results).toEqual({ { Kind = kind, ItemId = id, Code = "Ok" } })
						expect(farmed).toEqual({ { player, kind, id, HOUSE_A } })
						local inventory = world.farmInventory(player)
						if kind == "Weapon" then
							expect(weaponsOf(world, player)[id]).toBe("Farmed")
							expect(inventory).toEqual({ Vehicles = {}, Mods = {} })
							expect(changed).toEqual({}) -- 장부는 바뀌지 않았다
							expect(#world.farmStatesTo(player)).toBe(0) -- Farm.State 는 장부가 바뀔 때만
						elseif kind == "Vehicle" then
							expect(inventory).toEqual({ Vehicles = { [id] = 1 }, Mods = {} })
							expect(world.farmService().hasVehicleRight(player, id)).toBe(true)
							expect(changed).toEqual({ { player, "Add" } })
							expect(world.farmStatesTo(player)[1].Vehicles).toEqual({ [id] = 1 })
						else
							expect(inventory).toEqual({ Vehicles = {}, Mods = { [id] = 1 } })
							expect(world.farmService().getModCount(player, id)).toBe(1)
							expect(changed).toEqual({ { player, "Add" } })
							expect(world.farmStatesTo(player)[1].Mods).toEqual({ [id] = 1 })
						end
						expect(world.farmCounters().Loots[kind]).toBe(1)
						expect(world.farmCounters().Interactions).toBe(1)
					end
				)
			end
		end
	)

	t.describe("한 번 뒤지면 난수 하나·아이템 하나·지점 하나", function()
		t.test(
			"난수는 정확히 한 번 부르고(제외 항목 때문에 다시 굴리지 않는다) 지점 하나만 비운다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.unlock(player, PISTOL)
				world.setFarmRandom({ world.farmRandomFor(CAR1, { [PISTOL] = true }) })
				world.triggerFarm(player, HOUSE_A)
				expect(world.farmRandomCalls()).toBe(1)
				expect(world.farmInventory(player).Vehicles).toEqual({ [CAR1] = 1 })
				local sites = world.farmSites()
				expect(sites[1].Phase).toBe("Empty")
				expect(sites[2].Phase).toBe("Ready")
				expect(sites[3].Phase).toBe("Ready")
			end
		)

		t.test(
			"Farm.State 푸시는 장부가 바뀔 때마다 한 번이고 번호는 단조 증가, 쿨다운·현재 차량이 담긴다",
			function()
				local world = newWorld()
				local player, model = world.addCivilianAt("A", HOUSE_A)
				farmItem(world, player, HOUSE_A, CAR1)
				local first = world.farmStatesTo(player)
				world.moveCharacter(model, world.nearHouse(HOUSE_B))
				world.advance(FarmCfg.Player.Cooldown)
				farmItem(world, player, HOUSE_B, HEALTH)
				local second = world.farmStatesTo(player)
				expect(#first).toBe(1) -- 장부가 한 번 바뀔 때마다 푸시 한 번
				expect(#second).toBe(1)
				expect(second[1].Seq).toBeGreaterThan(first[1].Seq)
				expect(first[1]).toEqual({
					Seq = first[1].Seq,
					Vehicles = { [CAR1] = 1 },
					Mods = {},
					CooldownEndsAt = 0,
					CurrentVehicleId = nil,
				})
				expect(second[1].Vehicles).toEqual({ [CAR1] = 1 })
				expect(second[1].Mods).toEqual({ [HEALTH] = 1 })
			end
		)

		t.test("같은 부품·차량은 쌓인다(개수)", function()
			local world = newWorld()
			local player, model = world.addCivilianAt("A", HOUSE_A)
			farmItem(world, player, HOUSE_A, HEALTH)
			world.moveCharacter(model, world.nearHouse(HOUSE_B))
			world.advance(FarmCfg.Player.Cooldown)
			farmItem(world, player, HOUSE_B, HEALTH)
			expect(world.farmService().getModCount(player, HEALTH)).toBe(2)
			expect(world.farmInventory(player).Mods).toEqual({ [HEALTH] = 2 })
		end)

		t.test("getInventory 는 복사본이다(돌려받은 표를 바꿔도 장부는 그대로)", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			world.grantFarm(player, "Vehicle", CAR1)
			local copy = world.farmInventory(player)
			copy.Vehicles[CAR1] = 99
			copy.Mods[HEALTH] = 5
			expect(world.farmInventory(player)).toEqual({ Vehicles = { [CAR1] = 1 }, Mods = {} })
		end)
	end)

	t.describe("굴림에서 빠지는 것: 해금한 상품·보유 무기·슬롯 가득·장부 상한", function()
		t.test(
			"해금한 상품은 굴림에서 빠진다(해금이 파밍을 승격 — 같은 난수가 다른 상품을 낸다)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				local roll = world.farmRandomFor(CAR1)
				world.unlock(player, CAR1)
				world.clearFarmSends()
				world.setFarmRandom({ roll })
				world.triggerFarm(player, HOUSE_A)
				local result = world.farmResultsTo(player)[1]
				expect(result.Code).toBe("Ok")
				expect(result.ItemId ~= CAR1).toBe(true)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(false)
			end
		)

		t.test(
			"이미 가진 무기는 굴림에서 빠지고(Duplicate 로 거절될 것이므로) 다른 무기는 나온다",
			function()
				local world = newWorld()
				local player, model = world.addCivilianAt("A", HOUSE_A)
				farmItem(world, player, HOUSE_A, PISTOL)
				world.moveCharacter(model, world.nearHouse(HOUSE_B))
				world.advance(FarmCfg.Player.Cooldown)
				local roll = world.farmRandomFor(PISTOL)
				world.clearFarmSends()
				world.setFarmRandom({ roll })
				world.triggerFarm(player, HOUSE_B)
				expect(world.farmResultsTo(player)[1].ItemId ~= PISTOL).toBe(true)
				expect(world.farmCounters().Rejected.Failed).toBeNil()
				expect(world.farmCounters().Interactions).toBe(2)
			end
		)

		t.test(
			"무기 슬롯이 가득 차면 무기는 굴림에서 빠진다(차량·부품만 나온다)",
			function()
				local world = newWorld({
					Combat = function(section)
						section.MaxSlots = 1
					end,
				})
				local player, model = world.addCivilianAt("A", HOUSE_A)
				farmItem(world, player, HOUSE_A, PISTOL)
				world.moveCharacter(model, world.nearHouse(HOUSE_B))
				world.advance(FarmCfg.Player.Cooldown)
				local roll = world.farmRandomFor(SMG)
				world.clearFarmSends()
				world.setFarmRandom({ roll })
				world.triggerFarm(player, HOUSE_B)
				local result = world.farmResultsTo(player)[1]
				expect(result.Code).toBe("Ok")
				expect(kindOf(result.ItemId)).never.toBe("Weapon")
				expect(weaponsOf(world, player)[SMG]).toBeNil()
			end
		)

		t.test("장부 상한(MaxPerItem)에 닿은 차량·부품은 굴림에서 빠진다", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			for _ = 1, FarmCfg.Loot.MaxPerItem do
				expect({ world.grantFarm(player, "Mod", HEALTH) }).toEqual({ true, "Ok" })
			end
			expect({ world.grantFarm(player, "Mod", HEALTH) }).toEqual({ false, "Full" })
			local roll = world.farmRandomFor(HEALTH)
			world.clearFarmSends()
			world.setFarmRandom({ roll })
			world.triggerFarm(player, HOUSE_A)
			expect(world.farmResultsTo(player)[1].ItemId ~= HEALTH).toBe(true)
			expect(world.farmService().getModCount(player, HEALTH)).toBe(FarmCfg.Loot.MaxPerItem)
		end)

		t.test(
			"고를 수 있는 상품이 하나도 없으면 NoLoot 로 거절하고 지점·쿨다운을 쓰지 않는다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				for id in FarmCfg.Loot.Weights do
					world.unlock(player, id)
				end
				world.clearFarmSends()
				world.setFarmRandom({ 0.5 })
				world.triggerFarm(player, HOUSE_A)
				expect(world.farmRandomCalls()).toBe(0) -- 항목이 없으면 난수를 부르지 않는다
				expect(world.farmCounters().Rejected.NoLoot).toBe(1)
				expect(world.farmResultsTo(player)).toEqual({ { Kind = "Rejected", Code = "NoLoot" } })
				expect(world.farmSites()[1].Phase).toBe("Ready")
				-- 쿨다운도 쓰지 않았다: 상품 하나를 다시 잠그면 곧바로 성공한다
				world.lock(player, HEALTH)
				world.setFarmRandom({ 0 })
				world.advance(FarmCfg.Player.NoticeInterval)
				world.triggerFarm(player, HOUSE_A)
				expect(world.farmCounters().Loots.Mod).toBe(1)
			end
		)

		t.test(
			"지급이 실패하면(WeaponService 가 거절) Failed 로 거절하고 지점·쿨다운·장부를 쓰지 않는다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				local weapon = world.Services.WeaponService
				local realGive = weapon.giveWeapon
				weapon.giveWeapon = function()
					return false, "Full"
				end
				local results = farmItem(world, player, HOUSE_A, PISTOL)
				expect(results).toEqual({ { Kind = "Rejected", Code = "Failed" } })
				expect(world.farmCounters().Rejected.Failed).toBe(1)
				expect(world.farmSites()[1].Phase).toBe("Ready")
				expect(world.farmCounters().Loots.Weapon).toBe(0)
				weapon.giveWeapon = realGive
				world.advance(FarmCfg.Player.NoticeInterval)
				farmItem(world, player, HOUSE_A, PISTOL)
				expect(weaponsOf(world, player)[PISTOL]).toBe("Farmed")
			end
		)
	end)

	t.describe("Debug.Farm.ForceItemId(Studio 확인용)", function()
		local function forced(id)
			return {
				Debug = function(section)
					section.Farm.ForceItemId = id
				end,
			}
		end

		t.test("정해 두면 난수와 상관없이 그 상품이 나온다(난수를 부르지 않는다)", function()
			local world = newWorld(forced(CAR2))
			local player = world.addCivilianAt("A", HOUSE_A)
			local results = farmItem(world, player, HOUSE_A, PISTOL)
			expect(results[1].ItemId).toBe(CAR2)
			expect(world.farmRandomCalls()).toBe(0)
		end)

		t.test("그 상품이 제외된 굴림(해금함)이면 정상 굴림으로 돌아간다", function()
			local world = newWorld(forced(CAR2))
			local player = world.addCivilianAt("A", HOUSE_A)
			world.unlock(player, CAR2)
			local results = farmItem(world, player, HOUSE_A, PISTOL, { [CAR2] = true })
			expect(results[1].ItemId).toBe(PISTOL)
			expect(world.farmRandomCalls()).toBe(1)
		end)
	end)

	t.describe("해금이 파밍을 승격한다: 파밍 무기는 잃어도 해금한 무기는 남는다", function()
		t.test(
			"파밍한 무기를 나중에 해금하면 사망 뒤 다시 태어나도 해금 출처로 남는다",
			function()
				local world = newWorld()
				local player, model = world.addCivilianAt("A", HOUSE_A)
				farmItem(world, player, HOUSE_A, PISTOL)
				expect(weaponsOf(world, player)[PISTOL]).toBe("Farmed")
				world.unlock(player, PISTOL)
				model:FindFirstChildOfClass("Humanoid").Health = 0 -- 사망: 파밍 무기는 4단계 WeaponService 가 지운다
				world.addHuman(player, { faction = "Civilian", position = world.nearHouse(HOUSE_A) })
				expect(weaponsOf(world, player)[PISTOL]).toBe("Unlocked")
			end
		)

		t.test("해금하지 않은 파밍 무기는 사망하면 사라진다(다시 태어나면 빈손)", function()
			local world = newWorld()
			local player, model = world.addCivilianAt("A", HOUSE_A)
			farmItem(world, player, HOUSE_A, PISTOL)
			model:FindFirstChildOfClass("Humanoid").Health = 0
			world.addHuman(player, { faction = "Civilian", position = world.nearHouse(HOUSE_A) })
			expect(weaponsOf(world, player)[PISTOL]).toBeNil()
		end)
	end)

	t.describe("공개 API: consumeMod·grantForTest", function()
		t.test(
			"consumeMod: 1개 소모하고 LedgerChanged(Consume)·Farm.State 를 보낸다(없으면 false)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				local farm = world.farmService()
				expect(farm.consumeMod(player, HEALTH)).toBe(false)
				world.grantFarm(player, "Mod", HEALTH)
				world.grantFarm(player, "Mod", HEALTH)
				local changed = record(farm.LedgerChanged)
				world.clearFarmSends()
				expect(farm.consumeMod(player, HEALTH)).toBe(true)
				expect(changed).toEqual({ { player, "Consume" } })
				expect(farm.getModCount(player, HEALTH)).toBe(1)
				expect(world.farmStatesTo(player)[1].Mods).toEqual({ [HEALTH] = 1 })
				expect(farm.consumeMod(player, HEALTH)).toBe(true)
				expect(farm.consumeMod(player, HEALTH)).toBe(false)
				expect(farm.consumeMod(player, 123)).toBe(false) -- 문자열이 아닌 ID
				expect(farm.getModCount(player, HEALTH)).toBe(0)
			end
		)

		t.test(
			"grantForTest: Vehicle·Mod 는 장부에(FarmLedger.Code), Weapon 은 giveWeapon(Farmed), 그 밖은 BadKind",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				expect({ world.grantFarm(player, "Vehicle", CAR1) }).toEqual({ true, "Ok" })
				expect({ world.grantFarm(player, "Weapon", SMG) }).toEqual({ true, "Ok" })
				expect(weaponsOf(world, player)[SMG]).toBe("Farmed")
				expect({ world.grantFarm(player, "Nope", CAR1) }).toEqual({ false, "BadKind" })
				expect({ world.grantFarm(player, "Mod", "") }).toEqual({ false, "BadId" })
				local stranger = world.addPlayer("Stranger")
				world.removePlayer(stranger)
				expect({ world.grantFarm(stranger, "Vehicle", CAR1) }).toEqual({ false, "Invalid" })
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
				expect(world.farmService().hasVehicleRight(player, CAR2)).toBe(false)
				expect(world.farmService().hasVehicleRight(player, 7)).toBe(false)
			end
		)
	end)
end
