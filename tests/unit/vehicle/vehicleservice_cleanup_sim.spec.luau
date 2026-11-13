--!nonstrict
-- VehicleService 정리 시뮬레이션 스펙(실제 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6a.md §3.6 정리, §7.
-- 사양 문장: 소환 규칙 "플레이어당 ... 차량" 의 반대편 — 소유자가 퇴장하거나 진영을 바꾸면 그 사람의 소환 차량(항공모함 포함)은 사라지고 탑승자는 안전하게 내려온다.
--   맵 기본 차량은 소유자가 없어서 이 정리의 대상이 아니다. Init 을 다시 불러도 연결이 겹치지 않는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local NEAR_SM01 = Vector3.new(100, 21, 120)
	local TANK_AT = Vector3.new(50, 22, 0)

	local function newWorld(vehicleMutate)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
			vehicle = true,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = true
				end,
				Vehicle = vehicleMutate,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function addSoldier(world, name, position, faction)
		local player = world.addPlayer(name)
		local model = world.addHuman(player, { faction = faction or "Military", position = position or NEAR_SM01 })
		return player, model
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 퇴장 정리 사유: 진영 서비스의 Left 알림이 먼저 오면 "Faction", 진영이 없는 사람이 나가면 "OwnerLeft"(둘 다 같은 정리)
	local function leaveReasons(world)
		local counts = world.Vehicle.getCounters().Despawns
		return (counts.OwnerLeft or 0) + (counts.Faction or 0)
	end

	-- 소환한 차량 한 대(소유자 = 새 군인)
	local function summoned(world, vehicleId)
		local player = addSoldier(world, "Owner")
		world.unlock(player, vehicleId or "Mil_Tank_T1")
		local ok = world.Vehicle.summon(player, vehicleId or "Mil_Tank_T1")
		expect(ok).toBe(true)
		return player, world.Vehicle.getOwnedVehicles(player)[1]
	end

	t.describe("퇴장", function()
		t.test(
			"소유자가 나가면 소유 차량이 디스폰되고(OwnerLeft) 탑승자는 안전하게 내려온다",
			function()
				local world = newWorld()
				local owner, vehicle = summoned(world)
				local rider = addSoldier(world, "Rider", vehicle:FindFirstChild("SeatP1").Position)
				world.triggerSeat(rider, vehicle:FindFirstChild("SeatP1"))
				expect(world.seatOf(rider)).never.toBeNil()
				local despawned = record(world.Vehicle.Despawned)
				local exited = record(world.Vehicle.Exited)
				world.removePlayer(owner)
				expect(world.isDestroyed(vehicle)).toBe(true)
				expect(world.Vehicle.isVehicle(vehicle)).toBe(false)
				expect(despawned[1][2]).toBe(owner.UserId)
				expect(world.seatOf(rider)).toBeNil()
				expect(exited[1][4]).toBe("Despawn")
				expect(leaveReasons(world)).toBe(1)
				expect(world.Vehicle.getCounters().Live).toBe(0)
			end
		)

		t.test(
			"진영 알림 없이 나가는 소유자(진영 미선택)의 차량은 OwnerLeft 로 디스폰된다",
			function()
				local world = newWorld()
				local owner = world.addPlayer("Unselected")
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT), { Owner = owner })
				local despawned = record(world.Vehicle.Despawned)
				world.removePlayer(owner)
				expect(world.isDestroyed(vehicle)).toBe(true)
				expect(despawned[1][3]).toBe("OwnerLeft")
				expect(world.Vehicle.getCounters().Despawns.OwnerLeft).toBe(1)
			end
		)

		t.test(
			"항공모함도 소유자가 나가면 사라진다(소환 규칙 예외는 새 소환에만 적용)",
			function()
				local world = newWorld(function(section)
					section.Summon.Cooldown = 0
					section.Summon.EnabledClasses.Ship = true
				end)
				world.fakes.MapService.setSummonPads("BaseA", {
					VehicleWorld.pad("BaseA/SM01", "Ground", 100, 130, 0),
					VehicleWorld.pad("BaseA/SH01", "Ship", 100, 90, 270),
				})
				local owner = addSoldier(world, "Owner")
				world.unlock(owner, "Mil_Carrier_T1")
				world.unlock(owner, "Mil_Tank_T1")
				expect(world.Vehicle.summon(owner, "Mil_Carrier_T1")).toBe(true)
				expect(world.Vehicle.summon(owner, "Mil_Tank_T1")).toBe(true)
				expect(#world.vehicles()).toBe(2)
				world.removePlayer(owner)
				expect(#world.vehicles()).toBe(0)
				expect(leaveReasons(world)).toBe(2)
			end
		)

		t.test(
			"남의 차량(맵 기본 차량 포함)에 앉아 있던 사람이 나가도 차량은 남고 운전석 소유권은 서버로 돌아온다",
			function()
				local world = newWorld()
				local car = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(TANK_AT), { Default = true })
				local driver = addSoldier(world, "D", TANK_AT + Vector3.new(0, 2.5, 0))
				world.triggerSeat(driver, car:FindFirstChild("SeatDriver"))
				expect(world.networkOwnerOf(car.PrimaryPart)).toBe(driver)
				local exited = record(world.Vehicle.Exited)
				world.removePlayer(driver)
				expect(world.isDestroyed(car)).toBe(false)
				expect(world.networkOwnerOf(car.PrimaryPart)).toBeNil()
				expect(car:GetAttribute("VehicleDriver")).toBeNil()
				expect(world.Vehicle.getVehicleInfo(car).DriverUserId).toBeNil()
				expect(exited[1][4]).never.toBeNil()
				expect(#world.Vehicle.getOccupants(car)).toBe(0)
				-- 같은 좌석에 다른 사람이 다시 탈 수 있다
				local next = addSoldier(world, "N", TANK_AT + Vector3.new(0, 2.5, 0))
				world.triggerSeat(next, car:FindFirstChild("SeatDriver"))
				expect(world.seatOf(next)).toBe(car:FindFirstChild("SeatDriver"))
			end
		)
	end)

	t.describe("진영 전환", function()
		t.test(
			"소유자가 진영을 바꾸면(괴수로 전환 포함) 소유 차량이 디스폰된다(Faction)",
			function()
				local world = newWorld()
				local owner, vehicle = summoned(world)
				local despawned = record(world.Vehicle.Despawned)
				local ok, code = world.select(owner, "Monster")
				expect(ok).toBe(true)
				expect(code).toBe("Ok")
				expect(world.isDestroyed(vehicle)).toBe(true)
				expect(despawned[1][3]).toBe("Faction")
				expect(#world.Vehicle.getOwnedVehicles(owner)).toBe(0)
			end
		)

		t.test("차량에 앉은 채 진영을 바꾸면 안전하게 내려놓는다(남의 차량도)", function()
			local world = newWorld()
			local car = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(TANK_AT), { Default = true })
			local rider = addSoldier(world, "R", TANK_AT + Vector3.new(0, 2.5, 0))
			world.triggerSeat(rider, car:FindFirstChild("SeatP1"))
			expect(world.seatOf(rider)).never.toBeNil()
			local exited = record(world.Vehicle.Exited)
			expect(world.select(rider, "Civilian")).toBe(true)
			expect(world.seatOf(rider)).toBeNil()
			expect(exited[1][4]).toBe("Eject")
			expect(world.isDestroyed(car)).toBe(false)
		end)

		t.test("최초 선택(Initial)은 정리 대상이 아니다", function()
			local world = newWorld()
			local despawned = record(world.Vehicle.Despawned)
			addSoldier(world, "A")
			addSoldier(world, "B", nil, "Civilian")
			expect(#despawned).toBe(0)
		end)
	end)

	t.describe("수명주기", function()
		t.test("Init 을 다시 불러도 정리가 한 번만 일어난다(연결이 겹치지 않는다)", function()
			local world = newWorld()
			world.Services.VehicleService.Init(world.ctx)
			local owner = addSoldier(world, "Owner")
			world.unlock(owner, "Mil_Tank_T1")
			world.Vehicle.summon(owner, "Mil_Tank_T1")
			local despawned = record(world.Vehicle.Despawned)
			world.removePlayer(owner)
			expect(#despawned).toBe(1)
			expect(leaveReasons(world)).toBe(1)
		end)

		t.test(
			"밖에서 차량 Model 을 Destroy 해도 장부가 남지 않는다(Despawned Server, 소유 목록에서 빠짐)",
			function()
				local world = newWorld()
				local owner, vehicle = summoned(world)
				local rider = addSoldier(world, "Rider", vehicle:FindFirstChild("SeatP1").Position)
				world.triggerSeat(rider, vehicle:FindFirstChild("SeatP1"))
				local despawned = record(world.Vehicle.Despawned)
				-- 실제 Studio 엔진은 Destroying 중 같은 모델 재삭제를 거부한다.
				local destroy = vehicle.Destroy
				local calls = 0
				rawset(vehicle, "Destroy", function(self)
					calls += 1
					assert(calls == 1, "recursive Destroy while Parent is locked")
					destroy(self)
				end)
				vehicle:Destroy()
				expect(calls).toBe(1)
				expect(#world.taskErrors).toBe(0)
				expect(#despawned).toBe(1)
				expect(despawned[1][3]).toBe("Server")
				expect(world.Vehicle.getCounters().Live).toBe(0)
				expect(#world.Vehicle.getOwnedVehicles(owner)).toBe(0)
				expect(world.Vehicle.isVehicle(vehicle)).toBe(false)
				-- 이후 소환이 정상 동작한다(쿨다운 뒤)
				world.step(world.cfg.Summon.Cooldown)
				expect(world.Vehicle.summon(owner, "Mil_Tank_T1")).toBe(true)
			end
		)

		t.test("VehicleService.despawn: 등록된 차량만 true(reason 기본 Server), 두 번째는 false", function()
			local world = newWorld()
			local _, vehicle = summoned(world)
			local despawned = record(world.Vehicle.Despawned)
			expect(world.Vehicle.despawn(vehicle)).toBe(true)
			expect(despawned[1][3]).toBe("Server")
			expect(world.Vehicle.despawn(vehicle)).toBe(false)
			expect(world.isDestroyed(vehicle)).toBe(true)
		end)

		t.test("사망한 탑승자가 있는 차량이 디스폰되어도 오류가 없다", function()
			local world = newWorld()
			local owner, vehicle = summoned(world)
			local rider, riderModel = addSoldier(world, "Rider", vehicle:FindFirstChild("SeatDriver").Position)
			world.triggerSeat(rider, vehicle:FindFirstChild("SeatDriver"))
			world.setHealth(riderModel, 0)
			world.removePlayer(owner)
			expect(#world.taskErrors).toBe(0)
			expect(world.Vehicle.getCounters().Live).toBe(0)
		end)
	end)
end
