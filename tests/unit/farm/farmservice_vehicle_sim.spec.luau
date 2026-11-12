--!nonstrict
-- FarmService 파밍 차량 권리 수명 시뮬레이션 스펙(실제 FarmService·VehicleService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10a.md §3.6 차량 권리 소멸·§9, 결정 D-250.
-- 사양 문장: "맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다."
--   권리 1개 = 그 차량 1대를 꺼낼 열쇠. 꺼낸 뒤에도 차량이 살아 있는 동안 유지되고 **그 차량이 파괴되면 권리 1개가 소멸**한다(VehicleService.Destroyed → 장부 consume).
--   차량에 단 장부 세대(Attr VehicleFarmed)가 지금 세대와 다르면(죽기 전에 꺼낸 차량이 나중에 파괴됐다) 아무 일도 없다. Resummon·서버 디스폰은 파괴가 아니라서 권리를 지우지 않는다. 해금 소환 차량은 표식이 없어 영향이 없다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local CFrame = MapWorld.CFrame
	local expect = t.expect

	local Names = t.load("shared/Names")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local CAR1, CAR2 = "Civ_Vehicle_1", "Civ_Vehicle_2"

	local function newWorld()
		local world = ServiceWorld.new({
			services = SERVICES,
			farm = true,
			config = {
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		return world
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 집 A 곁이 아니라 빈 평지(원점)에 선 민간인(차량 배치가 집에 걸리지 않게)
	local function civilian(world, name, x)
		local ground = world.farmGroundY() + world.Config.Farm.Summon.RootToFoot
		return world.addCivilian(name or "A", MapWorld.Vector3.new(x or 0, ground, 0))
	end

	-- 파밍 권리로 차량을 꺼낸다. 돌려주는 값: 그 차량
	local function farmedVehicle(world, player, vehicleId)
		world.grantFarm(player, "Vehicle", vehicleId)
		expect({ world.Vehicle.summon(player, vehicleId) }).toEqual({ true, "Ok" })
		return world.Vehicle.getOwnedVehicles(player)[1]
	end

	local function destroy(world, vehicle)
		local result = world.Vehicle.damage(vehicle, 1e9, { Kind = "Environment" })
		expect(result.Destroyed).toBe(true)
	end

	t.test("파밍 권리로 꺼낸 차량도 소환 비용을 내고 권리는 유지한다", function()
		local world = newWorld()
		local player = civilian(world)
		local fee = world.Config.Shop.Prices[CAR1] * world.Config.Vehicle.Summon.CostFraction
		world.grantFarm(player, "Vehicle", CAR1)
		world.setSummonPoints(player, fee - 1)
		expect({ world.Vehicle.summon(player, CAR1) }).toEqual({ false, "NotEnoughPoints" })
		expect(world.farmInventory(player).Vehicles[CAR1]).toBe(1)
		world.setSummonPoints(player, fee)
		expect({ world.Vehicle.summon(player, CAR1) }).toEqual({ true, "Ok" })
		expect(world.getSummonPoints(player)).toBe(0)
		expect(world.farmInventory(player).Vehicles[CAR1]).toBe(1)
	end)

	t.describe("파밍 차량이 파괴되면 권리 1개가 사라진다", function()
		t.test("권리 1개 소멸 + LedgerChanged(Consume) + 새 Farm.State(권리 개수 반영)", function()
			local world = newWorld()
			local player = civilian(world)
			world.grantFarm(player, "Vehicle", CAR1) -- 권리 2개(같은 차량)
			local vehicle = farmedVehicle(world, player, CAR1)
			expect(world.farmInventory(player).Vehicles).toEqual({ [CAR1] = 2 })
			local changed = record(world.farmService().LedgerChanged)
			world.clearFarmSends()
			destroy(world, vehicle)
			expect(world.farmInventory(player).Vehicles).toEqual({ [CAR1] = 1 })
			expect(changed).toEqual({ { player, "Consume" } })
			local states = world.farmStatesTo(player)
			expect(#states).toBe(1)
			expect(states[1].Vehicles).toEqual({ [CAR1] = 1 })
		end)

		t.test("마지막 권리가 사라지면 다시 꺼낼 수 없다(NotUnlocked)", function()
			local world = newWorld()
			local player = civilian(world)
			local vehicle = farmedVehicle(world, player, CAR2)
			destroy(world, vehicle)
			expect(world.farmService().hasVehicleRight(player, CAR2)).toBe(false)
			expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
			expect({ world.Vehicle.summon(player, CAR2) }).toEqual({ false, "NotUnlocked" })
		end)

		t.test("그 차량 ID 의 권리만 지운다(다른 차량·부품은 그대로)", function()
			local world = newWorld()
			local player = civilian(world)
			world.grantFarm(player, "Vehicle", CAR1)
			world.grantFarm(player, "Mod", "Mod_Health")
			local vehicle = farmedVehicle(world, player, CAR2)
			destroy(world, vehicle)
			expect(world.farmInventory(player)).toEqual({ Vehicles = { [CAR1] = 1 }, Mods = { Mod_Health = 1 } })
		end)

		t.test("다른 사람의 장부는 건드리지 않는다(소유자 것만)", function()
			local world = newWorld()
			local owner = civilian(world, "Owner")
			local other = civilian(world, "Other", 100)
			world.grantFarm(other, "Vehicle", CAR1)
			local vehicle = farmedVehicle(world, owner, CAR1)
			destroy(world, vehicle)
			expect(world.farmService().hasVehicleRight(other, CAR1)).toBe(true)
			expect(world.farmService().hasVehicleRight(owner, CAR1)).toBe(false)
		end)

		t.test("파괴된 차량은 소유한 차량이 아니고 차고에는 현재 차량이 없다", function()
			local world = newWorld()
			local player = civilian(world)
			destroy(world, farmedVehicle(world, player, CAR1))
			expect(world.Vehicle.getSummonInfo(player).CurrentVehicleId).toBeNil()
		end)
	end)

	t.describe("권리가 사라지지 않는 경우", function()
		t.test(
			"낡은 세대: 사망 전에 꺼낸 차량이 나중에 파괴돼도 새 삶의 같은 권리는 그대로다",
			function()
				local world = newWorld()
				local player, model = civilian(world)
				local oldVehicle = farmedVehicle(world, player, CAR1) -- 세대 1 에 단 차량
				expect(oldVehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBe(1)
				model:FindFirstChildOfClass("Humanoid").Health = 0 -- 사망: 권리 정리·세대 2 (차량은 월드에 남는다 — 6a 규칙)
				expect(world.isDestroyed(oldVehicle)).toBe(false)
				world.addHuman(player, { faction = "Civilian", position = model.PrimaryPart.Position })
				world.grantFarm(player, "Vehicle", CAR1) -- 새 삶의 같은 권리(세대 2)
				expect(world.farmService().getEpoch(player)).toBe(2)
				local changed = record(world.farmService().LedgerChanged)
				destroy(world, oldVehicle)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
				expect(changed).toEqual({}) -- 아무 일도 없었다
			end
		)

		t.test("새 차량을 꺼내 이전 차량을 거둬도(Resummon) 권리는 남는다", function()
			local world = newWorld()
			local player = civilian(world)
			local first = farmedVehicle(world, player, CAR1)
			world.Vehicle.summon(player, CAR1)
			expect(world.isDestroyed(first)).toBe(true) -- Resummon 디스폰
			expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
		end)

		t.test(
			"서버가 거둬도(Despawn Server) 권리는 남는다 — 차량을 거두었을 뿐 파괴가 아니다",
			function()
				local world = newWorld()
				local player = civilian(world)
				local vehicle = farmedVehicle(world, player, CAR1)
				expect(world.Vehicle.despawn(vehicle, "Server")).toBe(true)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
				expect({ world.Vehicle.summon(player, CAR1) }).toEqual({ true, "Ok" }) -- 다시 꺼낼 수 있다
			end
		)

		t.test(
			"해금 소환 차량(표식 없음)이 파괴돼도 같은 차량의 파밍 권리는 그대로다",
			function()
				local world = newWorld()
				local player = civilian(world)
				world.grantFarm(player, "Vehicle", CAR1)
				world.unlock(player, CAR1)
				expect({ world.Vehicle.summon(player, CAR1) }).toEqual({ true, "Ok" })
				local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
				expect(vehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBeNil()
				destroy(world, vehicle)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
			end
		)

		t.test(
			"소유자 없는 차량(맵 기본·시험 소환)이나 표식이 숫자가 아닌 차량이 파괴돼도 무시한다",
			function()
				local world = newWorld()
				local player = civilian(world)
				world.grantFarm(player, "Vehicle", CAR1)
				local pivot = CFrame.new(50, world.farmGroundY() + 5, 50)
				local free = world.Vehicle.summonForTest(CAR1, pivot, { Default = true })
				destroy(world, free)
				local bad =
					world.Vehicle.summonForTest(CAR1, CFrame.new(90, world.farmGroundY() + 5, 50), { Owner = player })
				bad:SetAttribute(Names.Attr.VehicleFarmed, "1")
				destroy(world, bad)
				local bare =
					world.Vehicle.summonForTest(CAR1, CFrame.new(130, world.farmGroundY() + 5, 50), { Owner = player })
				bare:SetAttribute(Names.Attr.VehicleFarmed, 1)
				bare:SetAttribute(Names.Attr.VehicleId, nil)
				destroy(world, bare)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
			end
		)

		t.test(
			"진영을 바꾸면 차량은 디스폰되고(6a) 권리도 정리된다 — 파괴 신호는 없고 이중 소멸도 없다",
			function()
				local world = newWorld()
				local player = civilian(world)
				local vehicle = farmedVehicle(world, player, CAR1)
				local changed = record(world.farmService().LedgerChanged)
				world.select(player, "Military")
				expect(world.isDestroyed(vehicle)).toBe(true)
				expect(world.Vehicle.getCounters().Destroyed).toBe(0)
				expect(world.farmInventory(player)).toEqual({ Vehicles = {}, Mods = {} })
				expect(changed).toEqual({ { player, "Clear" } }) -- 정리 한 번(Consume 아님)
			end
		)
	end)
end
