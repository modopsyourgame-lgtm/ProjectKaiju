--!nonstrict
-- VehicleService 민간 소환 시뮬레이션 스펙(실제 VehicleService·VehicleBody·FarmService·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10a.md §3.7·§9, 결정 D-250~D-253.
-- 사양 문장: "소환 규칙: 플레이어마다 가장 최근에 소환한 차량 1대만 남고 이전 소환 차량은 디스폰된다." / "군 차량에 민간인이 탈 수 있고, 민간 차량에 군인이 탈 수 있다." /
--   "포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다. 맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다." / "서버 권한: 소환은 서버에서만 확정한다."
-- 민간인의 소환 = 해금 또는 파밍 권리(FarmService 장부)가 있는 Civ_Vehicle_1/2 를 플레이어 앞 지면에(배치는 vehicleservice_civilian_placement_sim). 군인·괴수 경로는 기존 vehicleservice_summon_sim 이 지킨다.
-- 순수 검사 순서·경계는 farmsummon.spec. 여기서는 "연결부가 규칙을 어떤 서버 사실로 부르고 결과를 어떻게 적용하는가"를 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local HOUSE_A = FarmWorld.IDS.A
	local CAR1, CAR2 = "Civ_Vehicle_1", "Civ_Vehicle_2"
	local TANK = "Mil_Tank_T1"

	local function newWorld(vehicleMutate, extra)
		local config = {
			Vehicle = function(section)
				if vehicleMutate ~= nil then
					vehicleMutate(section)
				end
			end,
		}
		local opts = { services = SERVICES, farm = true, config = config }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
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

	local function summon(world, player, itemId)
		return world.Vehicle.summon(player, itemId)
	end

	t.describe(
		"소환 거절(서버가 서버 사실로 정한다) — 거절은 차량도 쿨다운도 쓰지 않는다",
		function()
			t.test(
				"규칙 코드마다 (false, 코드)이고 차량이 생기지 않으며 거절 카운터가 센다",
				function()
					local world = newWorld()
					local player = world.addCivilianAt("A", HOUSE_A)
					world.unlock(player, CAR1)
					for _, bad in { 123, "Nope", {}, true } do
						expect({ summon(world, player, bad) }).toEqual({ false, "Invalid" })
					end
					expect({ summon(world, player, nil) }).toEqual({ false, "Invalid" })
					expect({ summon(world, player, TANK) }).toEqual({ false, "WrongFaction" }) -- 민간인은 군 차량을 못 부른다(해금해도)
					expect({ summon(world, player, CAR2) }).toEqual({ false, "NotUnlocked" }) -- 해금도 파밍 권리도 없다
					world.setPhase(player, "Dead")
					expect({ summon(world, player, CAR1) }).toEqual({ false, "NotAlive" })
					world.setPhase(player, "Alive")
					world.setSpawnHeld(true)
					expect({ summon(world, player, CAR1) }).toEqual({ false, "NotReady" })
					world.setSpawnHeld(false)
					expect(#world.vehicles()).toBe(0)
					local rejected = world.Vehicle.getCounters().SummonRejected
					expect(rejected.Invalid).toBe(5)
					for _, code in { "WrongFaction", "NotUnlocked", "NotAlive", "NotReady" } do
						expect(rejected[code]).toBe(1)
					end
					expect(world.Vehicle.getCounters().Summons).toBe(0)
					expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" }) -- 거절은 쿨다운을 쓰지 않았다
				end
			)

			t.test(
				"군인은 민간 차량을 이 경로로 못 부른다(군 소환 경로 그대로: WrongFaction)",
				function()
					local world = newWorld()
					local soldier = world.addPlayer("S")
					world.addHuman(soldier, { faction = "Military", position = world.nearHouse(HOUSE_A) })
					world.unlock(soldier, CAR1)
					expect({ summon(world, soldier, CAR1) }).toEqual({ false, "WrongFaction" })
					expect(#world.vehicles()).toBe(0)
					expect(world.Vehicle.getSummonInfo(soldier).CurrentVehicleId).toBeNil()
				end
			)

			t.test("진영이 없는 사람은 거절된다(WrongFaction, 6a 경로)", function()
				local world = newWorld()
				local nobody = world.addPlayer("N")
				world.addCharacter(nobody, { position = world.nearHouse(HOUSE_A) })
				expect({ summon(world, nobody, CAR1) }).toEqual({ false, "WrongFaction" })
			end)

			t.test("종류 스위치(EnabledClasses)를 끈 차량은 해금해도 Disabled", function()
				local world = newWorld(function(section)
					section.Summon.EnabledClasses.Ground = false
				end)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.unlock(player, CAR1)
				expect({ summon(world, player, CAR1) }).toEqual({ false, "Disabled" })
			end)

			t.test(
				"쿨다운: 마지막 성공 소환 뒤 Cooldown 초 전에는 Cooldown·정확히 그 초에는 통과(경계 포함)",
				function()
					local world = newWorld(function(section)
						section.Summon.Cooldown = 10
					end)
					local player = world.addCivilianAt("A", HOUSE_A)
					world.unlock(player, CAR1)
					world.unlock(player, CAR2)
					expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" })
					expect({ summon(world, player, CAR2) }).toEqual({ false, "Cooldown" })
					world.advance(9.99)
					expect({ summon(world, player, CAR2) }).toEqual({ false, "Cooldown" })
					world.advance(0.01)
					expect({ summon(world, player, CAR2) }).toEqual({ true, "Ok" })
				end
			)

			t.test(
				"서버 전체 차량 수 상한(MaxTotalVehicles)이 차면 LimitReached(대체될 이전 차량 몫은 뺀다)",
				function()
					local world = newWorld(function(section)
						section.Summon.MaxTotalVehicles = 1
						section.Summon.Cooldown = 0
					end)
					local first = world.addCivilianAt("A", HOUSE_A)
					local second = world.addCivilianAt("B", HOUSE_A)
					world.unlock(first, CAR1)
					world.unlock(second, CAR1)
					expect({ summon(world, first, CAR1) }).toEqual({ true, "Ok" })
					expect({ summon(world, second, CAR1) }).toEqual({ false, "LimitReached" })
					expect({ summon(world, first, CAR1) }).toEqual({ true, "Ok" }) -- 자기 이전 차량을 대체하므로 상한을 넘지 않는다
					expect(#world.vehicles()).toBe(1)
				end
			)

			t.test(
				"차량을 만들지 못하면(생성 실패) Failed 이고 쿨다운·이전 차량은 그대로다",
				function()
					local world = newWorld(function(section)
						section.Summon.Cooldown = 0
					end)
					local player = world.addCivilianAt("A", HOUSE_A)
					world.unlock(player, CAR1)
					expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" })
					local before = world.Vehicle.getOwnedVehicles(player)[1]
					world.failVehicleCreate(true)
					expect({ summon(world, player, CAR1) }).toEqual({ false, "Failed" })
					world.failVehicleCreate(nil)
					expect(world.Vehicle.getOwnedVehicles(player)[1]).toBe(before)
					expect(world.isDestroyed(before)).toBe(false)
				end
			)
		end
	)

	t.describe("소환 성공: 해금 또는 파밍 권리", function()
		t.test("포인트 해금 차량: (true, Ok)·소유자·Summoned 시그널·Farmed 표식 없음", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			world.unlock(player, CAR1)
			local summoned = record(world.Vehicle.Summoned)
			expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" })
			local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
			expect(summoned).toEqual({ { player, vehicle, CAR1 } })
			expect(vehicle:GetAttribute(Names.Attr.VehicleId)).toBe(CAR1)
			expect(vehicle:GetAttribute(Names.Attr.OwnerUserId)).toBe(player.UserId)
			expect(vehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBeNil()
			expect(world.CollectionService:HasTag(vehicle, Names.Tag.Farmed)).toBe(false)
			expect(world.CollectionService:HasTag(vehicle, Names.Tag.Vehicle)).toBe(true)
			expect(vehicle.Parent).toBe(world.vehiclesFolder())
			expect(world.Vehicle.getCounters().Summons).toBe(1)
		end)

		t.test(
			"파밍 권리 차량: Attr VehicleFarmed = 장부 세대·Tag Farmed 를 Parent 전에 달고 권리는 남는다",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.grantFarm(player, "Vehicle", CAR2)
				expect({ summon(world, player, CAR2) }).toEqual({ true, "Ok" })
				local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
				expect(vehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBe(world.farmService().getEpoch(player))
				expect(world.CollectionService:HasTag(vehicle, Names.Tag.Farmed)).toBe(true)
				expect(world.farmService().hasVehicleRight(player, CAR2)).toBe(true) -- 꺼낸 뒤에도 차량이 살아 있는 동안 권리는 유지(D-250)
				local add = nil
				for _, entry in world.vehicleAdds do
					if entry.Model == vehicle then
						add = entry
					end
				end
				expect(add.Tagged).toBe(true)
				expect(add.Attrs[Names.Attr.VehicleFarmed]).toBe(1) -- 부모에 붙는 시점에 이미 달려 있다
			end
		)

		t.test(
			"해금과 파밍 권리가 둘 다 있으면 해금을 쓴다(표식 없음 — 파밍 권리를 아낀다)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.grantFarm(player, "Vehicle", CAR1)
				world.unlock(player, CAR1)
				expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" })
				local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
				expect(vehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBeNil()
				expect(world.CollectionService:HasTag(vehicle, Names.Tag.Farmed)).toBe(false)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
			end
		)

		t.test(
			"FarmService 가 없는 세계에서는 해금한 차량만 소환된다(파밍 권리는 없는 것)",
			function()
				local world = newWorld(
					nil,
					{ services = { "FactionService", "RelationService", "CombatService", "VehicleService" } }
				)
				local player = world.addCivilianAt("A", HOUSE_A)
				expect({ summon(world, player, CAR1) }).toEqual({ false, "NotUnlocked" })
				world.unlock(player, CAR1)
				expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" })
			end
		)
	end)

	t.describe("플레이어마다 가장 최근에 소환한 차량 1대만 남는다", function()
		t.test(
			"두 번째 소환 시 이전 차량이 Resummon 으로 디스폰된다(새 차량은 남는다)",
			function()
				local world = newWorld(function(section)
					section.Summon.Cooldown = 0
				end)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.unlock(player, CAR1)
				world.unlock(player, CAR2)
				summon(world, player, CAR1)
				local first = world.Vehicle.getOwnedVehicles(player)[1]
				local despawned = record(world.Vehicle.Despawned)
				expect({ summon(world, player, CAR2) }).toEqual({ true, "Ok" })
				expect(world.isDestroyed(first)).toBe(true)
				expect(despawned[1][3]).toBe("Resummon")
				expect(despawned[1][2]).toBe(player.UserId)
				local owned = world.Vehicle.getOwnedVehicles(player)
				expect(#owned).toBe(1)
				expect(owned[1]:GetAttribute(Names.Attr.VehicleId)).toBe(CAR2)
				expect(#world.vehicles()).toBe(1)
				expect(world.Vehicle.getCounters().Despawns.Resummon).toBe(1)
			end
		)

		t.test("다른 사람의 차량은 건드리지 않는다", function()
			local world = newWorld(function(section)
				section.Summon.Cooldown = 0
			end)
			local a = world.addCivilianAt("A", HOUSE_A)
			local b = world.addCivilianAt("B", HOUSE_A, { 0, 20 })
			world.unlock(a, CAR1)
			world.unlock(b, CAR1)
			summon(world, a, CAR1)
			summon(world, b, CAR1)
			expect(#world.vehicles()).toBe(2)
			expect(#world.Vehicle.getOwnedVehicles(a)).toBe(1)
			expect(#world.Vehicle.getOwnedVehicles(b)).toBe(1)
		end)

		t.test(
			"파밍 차량도 같은 규칙이고 Resummon 은 권리를 지우지 않는다(다시 꺼낼 수 있다)",
			function()
				local world = newWorld(function(section)
					section.Summon.Cooldown = 0
				end)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.grantFarm(player, "Vehicle", CAR1)
				summon(world, player, CAR1)
				local first = world.Vehicle.getOwnedVehicles(player)[1]
				expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" })
				expect(world.isDestroyed(first)).toBe(true)
				expect(world.farmService().hasVehicleRight(player, CAR1)).toBe(true)
				expect(world.Vehicle.getOwnedVehicles(player)[1]:GetAttribute(Names.Attr.VehicleFarmed)).toBe(1)
			end
		)
	end)

	t.describe("해금한 것은 언제든 다시 꺼내 쓴다·파밍한 것은 잃으면 사라진다", function()
		t.test(
			"해금 차량은 사망 뒤 다시 태어나도 소환되고, 파밍 권리는 사망으로 사라져 소환되지 않는다",
			function()
				local world = newWorld(function(section)
					section.Summon.Cooldown = 0
				end)
				local player, model = world.addCivilianAt("A", HOUSE_A)
				world.unlock(player, CAR1)
				world.grantFarm(player, "Vehicle", CAR2)
				expect({ summon(world, player, CAR2) }).toEqual({ true, "Ok" })
				model:FindFirstChildOfClass("Humanoid").Health = 0
				world.addHuman(player, { faction = "Civilian", position = world.nearHouse(HOUSE_A) })
				expect({ summon(world, player, CAR2) }).toEqual({ false, "NotUnlocked" }) -- 파밍 권리는 사망에 사라졌다
				expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" }) -- 해금은 그대로
			end
		)

		t.test("진영을 바꿨다 돌아와도 해금은 남고 파밍 권리는 사라진다", function()
			local world = newWorld(function(section)
				section.Summon.Cooldown = 0
			end)
			local player = world.addCivilianAt("A", HOUSE_A)
			world.unlock(player, CAR1)
			world.grantFarm(player, "Vehicle", CAR2)
			world.select(player, "Military")
			world.select(player, "Civilian")
			world.addHuman(player, { faction = "Civilian", position = world.nearHouse(HOUSE_A) })
			expect({ summon(world, player, CAR2) }).toEqual({ false, "NotUnlocked" })
			expect({ summon(world, player, CAR1) }).toEqual({ true, "Ok" })
		end)
	end)

	t.describe("서버 권한: 클라이언트는 itemId 만 보낸다", function()
		t.test("Vehicle.Summon 리모트도 같은 경로(true, Ok)이고 추가 인자는 소용없다", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			world.unlock(player, CAR1)
			expect({ world.summonVehicle(player, CAR1, Vector3.new(0, 500, 0), "Farmed") }).toEqual({ true, "Ok" })
			local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
			expect(vehicle:GetAttribute(Names.Attr.VehicleFarmed)).toBeNil()
			expect((vehicle:GetPivot().Position - world.nearHouse(HOUSE_A)).Magnitude).toBeLessThan(40) -- 서버가 아는 플레이어 앞
		end)

		t.test(
			"Vehicle.GetState(군 소환 창 스냅샷)는 민간인에게 nil 이다(차고 창은 Farm.GetState)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				expect(world.vehicleState(player)).toBeNil()
			end
		)
	end)

	t.describe("getSummonInfo: 차고 창용 쿨다운·현재 차량", function()
		t.test("접속 중이 아니면 nil, 처음엔 쿨다운 0·현재 차량 없음", function()
			local world = newWorld()
			local player = world.addCivilianAt("A", HOUSE_A)
			expect(world.Vehicle.getSummonInfo(player)).toEqual({ CooldownEndsAt = 0, CurrentVehicleId = nil })
			local stranger = world.addPlayer("Gone")
			world.removePlayer(stranger)
			expect(world.Vehicle.getSummonInfo(stranger)).toBeNil()
		end)

		t.test(
			"소환하면 쿨다운 끝 시각(소환 시각 + Cooldown)과 현재 차량 ID 를 준다·쿨다운이 끝나면 0",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.unlock(player, CAR2)
				local now = world.workspace:GetServerTimeNow()
				summon(world, player, CAR2)
				local info = world.Vehicle.getSummonInfo(player)
				expect(info.CurrentVehicleId).toBe(CAR2)
				expect(info.CooldownEndsAt).toBeNear(now + world.Config.Vehicle.Summon.Cooldown, 1e-6)
				world.advance(world.Config.Vehicle.Summon.Cooldown)
				expect(world.Vehicle.getSummonInfo(player).CooldownEndsAt).toBe(0)
				expect(world.Vehicle.getSummonInfo(player).CurrentVehicleId).toBe(CAR2)
			end
		)

		t.test(
			"차량이 파괴되면 현재 차량이 비어 있게 된다(잔해는 소유한 차량이 아니다)",
			function()
				local world = newWorld()
				local player = world.addCivilianAt("A", HOUSE_A)
				world.unlock(player, CAR1)
				summon(world, player, CAR1)
				world.Vehicle.damage(world.Vehicle.getOwnedVehicles(player)[1], 1e9, { Kind = "Environment" })
				expect(world.Vehicle.getSummonInfo(player).CurrentVehicleId).toBeNil()
			end
		)
	end)

	t.describe("군·괴수 경로와 공개 모양은 그대로다(추가만)", function()
		t.test("getCounters 의 키는 10a 전과 같다(새 카운터 키 없음)", function()
			local world = newWorld()
			local expected = {}
			for _, key in
				{
					"Summons",
					"SummonRejected",
					"Boards",
					"BoardRejected",
					"Despawns",
					"Destroyed",
					"Forced",
					"Checks",
					"AirChecks",
					"ShipChecks",
					"Crashes",
					"CrashDamage",
					"DeckSummons",
					"RepairTicks",
					"Repaired",
					"RepairedHealth",
					"Live",
					"Defaults",
				}
			do
				expected[key] = true
			end
			local seen = 0
			for key in world.Vehicle.getCounters() do
				seen += 1
				expect(expected[key]).toBe(true)
			end
			expect(seen).toBe(18)
		end)
	end)
end
