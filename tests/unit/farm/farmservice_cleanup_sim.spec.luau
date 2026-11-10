--!nonstrict
-- FarmService 장부 정리 시뮬레이션 스펙(실제 FarmService·WeaponService·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10a.md §3.6 정리 책임·§9, 결정 D-249.
-- 사양 문장: "맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다. 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다."
--   사망(SpawnService.CharacterDied)·진영 전환(FactionChanged Switch)·이탈(FactionChanged Left·PlayerRemoving)에 장부(차량 권리·부품)를 정리하고 세대(Epoch)를 올린다.
--   무기는 4단계 WeaponService 가 같은 신호로 이미 지운다 — FarmService 는 그 훅을 건드리지도 clearFarmed 를 다시 부르지도 않는다(이중 정리 없음). 포인트 해금품은 정리 대상이 아니다.
-- 차량 파괴로 인한 권리 소멸은 farmservice_vehicle_sim.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local expect = t.expect

	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local HOUSE_A = FarmWorld.IDS.A
	local CAR1, HEALTH, PISTOL = "Civ_Vehicle_1", "Mod_Health", "Wpn_Pistol_T1"

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, farm = true })
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 장부에 차량 권리 1·부품 2·파밍 무기 1 을 쌓은 민간인
	local function loadedCivilian(world, name)
		local player, model = world.addCivilianAt(name or "A", HOUSE_A)
		expect({ world.grantFarm(player, "Vehicle", CAR1) }).toEqual({ true, "Ok" })
		world.grantFarm(player, "Mod", HEALTH)
		world.grantFarm(player, "Mod", HEALTH)
		world.grantFarm(player, "Weapon", PISTOL)
		return player, model
	end

	local function respawn(world, player)
		return world.addHuman(player, { faction = "Civilian", position = world.nearHouse(HOUSE_A) })
	end

	local function weaponIds(world, player)
		local out = {}
		for _, slot in world.Services.WeaponService.getLoadout(player).Slots do
			out[slot.WeaponId] = slot.Source
		end
		return out
	end

	-- WeaponService.clearFarmed 호출 수를 세는 감시(FarmService 가 부르면 센다)
	local function spyClearFarmed(world)
		local weapon = world.Services.WeaponService
		local spy = { calls = 0 }
		local real = weapon.clearFarmed
		weapon.clearFarmed = function(...)
			spy.calls += 1
			return real(...)
		end
		return spy
	end

	t.describe("사망: 장부를 비우고 세대를 올린다(무기는 WeaponService 가 지운다)", function()
		t.test(
			"차량 권리·부품이 사라지고 Cleared(Died, 개수)·LedgerChanged(Clear)·빈 Farm.State 가 나간다",
			function()
				local world = newWorld()
				local player, model = loadedCivilian(world)
				local farm = world.farmService()
				expect(farm.getEpoch(player)).toBe(1)
				local cleared, changed = record(farm.Cleared), record(farm.LedgerChanged)
				world.clearFarmSends()
				model:FindFirstChildOfClass("Humanoid").Health = 0
				expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
				expect(farm.hasVehicleRight(player, CAR1)).toBe(false)
				expect(farm.getEpoch(player)).toBe(2)
				expect(cleared).toEqual({ { player, "Died", 3 } }) -- 차량 1 + 부품 2(무기는 장부가 아니다)
				expect(changed).toEqual({ { player, "Clear" } })
				local states = world.farmStatesTo(player)
				expect(#states).toBe(1)
				expect(states[1].Vehicles).toEqual({})
				expect(states[1].Mods).toEqual({})
				expect(world.farmCounters().Cleared).toBe(1)
			end
		)

		t.test(
			"무기는 WeaponService 가 지운다: FarmService 는 clearFarmed 를 다시 부르지 않는다(이중 정리 없음)",
			function()
				local world = newWorld()
				local spy = spyClearFarmed(world)
				local player, model = loadedCivilian(world)
				expect(weaponIds(world, player)[PISTOL]).toBe("Farmed")
				model:FindFirstChildOfClass("Humanoid").Health = 0
				respawn(world, player)
				expect(weaponIds(world, player)[PISTOL]).toBeNil() -- 4단계 훅이 이미 지웠다
				expect(spy.calls).toBe(0)
			end
		)

		t.test(
			"항목이 없어도 세대는 오르고 Cleared(…, 0)는 나가지만 Farm.State 는 보내지 않는다",
			function()
				local world = newWorld()
				local player, model = world.addCivilianAt("A", HOUSE_A)
				local farm = world.farmService()
				local cleared, changed = record(farm.Cleared), record(farm.LedgerChanged)
				world.clearFarmSends()
				model:FindFirstChildOfClass("Humanoid").Health = 0
				expect(farm.getEpoch(player)).toBe(2)
				expect(cleared).toEqual({ { player, "Died", 0 } })
				expect(changed).toEqual({}) -- 장부는 바뀌지 않았다
				expect(#world.farmStatesTo(player)).toBe(0)
			end
		)

		t.test("다시 태어나면 빈 새 장부로 시작하고 새 파밍은 새 세대에 쌓인다", function()
			local world = newWorld()
			local player, model = loadedCivilian(world)
			model:FindFirstChildOfClass("Humanoid").Health = 0
			respawn(world, player)
			expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
			expect(world.grantFarm(player, "Vehicle", CAR1)).toBe(true)
			expect(world.farmService().getEpoch(player)).toBe(2)
			expect(world.farmInventory(player).Vehicles).toEqual({ [CAR1] = 1 })
		end)

		t.test("한 사람의 사망은 다른 사람의 장부에 영향이 없다", function()
			local world = newWorld()
			local victim, model = loadedCivilian(world, "V")
			local bystander = loadedCivilian(world, "B")
			model:FindFirstChildOfClass("Humanoid").Health = 0
			expect(world.farmInventory(bystander)).toEqual({ Vehicles = { [CAR1] = 1 }, Mods = { [HEALTH] = 2 } })
			expect(world.farmService().getEpoch(bystander)).toBe(1)
			expect(world.farmService().getEpoch(victim)).toBe(2)
		end)

		t.test(
			"포인트로 해금한 것은 정리 대상이 아니다(해금은 ShopService 가 쥐고 있고 그대로다)",
			function()
				local world = newWorld()
				local player, model = loadedCivilian(world)
				world.unlock(player, CAR1)
				model:FindFirstChildOfClass("Humanoid").Health = 0
				expect(world.Services.ShopService.isUnlocked(player, CAR1)).toBe(true)
				respawn(world, player)
				expect(world.Services.ShopService.isUnlocked(player, CAR1)).toBe(true)
			end
		)
	end)

	t.describe("진영 전환: 장부를 비운다(최초 선택은 정리하지 않는다)", function()
		t.test("Switch 에 Cleared(Faction, 개수)·빈 Farm.State·무기는 WeaponService 가 지운다", function()
			local world = newWorld()
			local spy = spyClearFarmed(world)
			local player = loadedCivilian(world)
			local farm = world.farmService()
			local cleared = record(farm.Cleared)
			world.clearFarmSends()
			expect({ world.select(player, "Military") }).toEqual({ true, "Ok" })
			expect(cleared).toEqual({ { player, "Faction", 3 } })
			expect(farm.getEpoch(player)).toBe(2)
			expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
			expect(#world.farmStatesTo(player)).toBe(1)
			expect(spy.calls).toBe(0)
			expect(world.Services.WeaponService.getLoadout(player)).toBeNil() -- 전환하면 소지품이 비워진다(4단계)
		end)

		t.test("최초 진영 선택(Initial)은 장부·세대를 건드리지 않는다", function()
			local world = newWorld()
			local player = world.addPlayer("New")
			world.select(player, "Civilian")
			expect(world.farmService().getEpoch(player)).toBe(1)
			expect(world.farmCounters().Cleared).toBe(0)
		end)
	end)

	t.describe("서버 이탈: 장부를 정리하고 기록을 버린다(한 번만)", function()
		t.test(
			"진영을 고른 사람이 나가면 Left 한 번(진영 서비스의 Left 알림 + PlayerRemoving 이중 정리 없음)",
			function()
				local world = newWorld()
				local spy = spyClearFarmed(world)
				local player = loadedCivilian(world)
				local farm = world.farmService()
				local cleared = record(farm.Cleared)
				world.clearFarmSends()
				world.removePlayer(player)
				expect(cleared).toEqual({ { player, "Left", 3 } })
				expect(farm.getInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
				expect(farm.getEpoch(player)).toBe(0) -- 기록이 없다
				expect(farm.hasVehicleRight(player, CAR1)).toBe(false)
				expect(#world.farmStatesTo(player)).toBe(0) -- 나간 사람에게는 보내지 않는다
				expect(world.farmCounters().Cleared).toBe(1)
				expect(spy.calls).toBe(0)
			end
		)

		t.test("진영을 고르지 않은 채 나가도 정리한다(PlayerRemoving)", function()
			local world = newWorld()
			local player = world.addPlayer("Unselected")
			local farm = world.farmService()
			farm.grantForTest(player, "Mod", HEALTH)
			local cleared = record(farm.Cleared)
			world.removePlayer(player)
			expect(cleared).toEqual({ { player, "Left", 1 } })
			expect(farm.getModCount(player, HEALTH)).toBe(0)
		end)

		t.test("같은 사용자가 다시 들어오면 빈 새 장부(세대 1)로 시작한다", function()
			local world = newWorld()
			local first = world.addPlayer("Same", 4242)
			world.select(first, "Civilian")
			world.farmService().grantForTest(first, "Vehicle", CAR1)
			world.removePlayer(first)
			local again = world.addPlayer("Same", 4242)
			expect(world.farmService().hasVehicleRight(again, CAR1)).toBe(false)
			expect(world.farmService().getEpoch(again)).toBe(1)
		end)
	end)

	t.describe("Init 을 다시 불러도 정리 연결이 겹치지 않는다", function()
		t.test("재호출 뒤 사망 한 번 = Cleared 한 번(세대 +1)", function()
			local world = newWorld()
			local farm = world.farmService()
			farm.Init(world.ctx)
			farm.Start(world.ctx)
			local player, model = loadedCivilian(world)
			local cleared = record(farm.Cleared)
			model:FindFirstChildOfClass("Humanoid").Health = 0
			expect(#cleared).toBe(1)
			expect(farm.getEpoch(player)).toBe(2)
		end)
	end)
end
