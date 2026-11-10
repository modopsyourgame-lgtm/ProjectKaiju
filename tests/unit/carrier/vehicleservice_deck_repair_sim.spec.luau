--!nonstrict
-- VehicleService 항모 수리 시뮬레이션 스펙(실제 VehicleService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-7b.md §3.2·§3.4·§9.2, D-196~D-199.
-- 사양 문장: "항모는 반경 안의 아군 함선 체력을 주기적으로 수리·회복한다(반경과 회복량은 Config)."
-- 순수 계획(반경·아군·상한·자기 제외·스태킹)은 carrierrepair.spec. 여기서는 연결부가 차량 장부(일련번호 순)를 계획 입력으로 만들고 주문을 VehicleService.repair 로 적용하는지,
-- 수리 틱이 네 번째 누적기로 Config.Carrier.Repair.Interval 마다 도는지, repair 가 VehicleHealth 만 바꾸는지(포인트·시그널·파괴 불변) 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local DESTROYER, CARRIER, TANK = "Mil_Destroyer_T1", "Mil_Carrier_T1", "Mil_Tank_T1"

	-- carrierMutate = function(section)(Config.Carrier 사본을 고친다), 기본 수리 설정은 Config 그대로
	local function newWorld(carrierMutate)
		local opts = { services = SERVICES, carrier = true }
		if carrierMutate ~= nil then
			opts.config = { Carrier = carrierMutate }
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.repairCfg = world.Config.Carrier.Repair
		world.destroyerMax = world.Config.Vehicle.Stats[DESTROYER].MaxHealth
		world.perTick = world.destroyerMax * world.repairCfg.AmountRatio -- 구축함 한 틱 회복량
		return world
	end

	-- 항모(주인 없음, 기본 위치) 옆 dx·dz 만큼 떨어진 곳의 구축함(운전자 없음). o = { Health, Owner, Driver }
	local function shipBeside(world, carrier, dx, dz, o)
		o = o or {}
		local base = carrier.Vehicle:GetPivot().Position
		local options = { Position = base + Vector3.new(dx or 0, 0, dz or 0), Driver = o.Driver, Owner = o.Owner }
		if o.Driver == nil then
			options.Driver = false
		end
		if o.Health ~= nil then
			options[options.Driver == false and "Health" or "VehicleHealth"] = o.Health
		end
		return world.addShip(options)
	end

	local function healthOf(handle)
		return handle.vehicleHealth()
	end

	t.describe(
		"주기마다 반경 안 아군 함선의 체력을 최대 체력 × AmountRatio 만큼 회복한다",
		function()
			t.test(
				"반경 안 부상 함선: 틱마다 회복량만큼 오르고 최대 체력에서 멈춘다(초과 없음)",
				function()
					local world = newWorld()
					local carrier = world.addCarrier()
					local missing = world.perTick * 2 + world.perTick / 2 -- 두 틱 반
					local ship = shipBeside(world, carrier, 100, 0, { Health = world.destroyerMax - missing })
					world.stepRepair()
					expect(healthOf(ship)).toBeNear(world.destroyerMax - missing + world.perTick, 1e-6)
					world.stepRepair()
					world.stepRepair() -- 남은 부족분은 한 틱 회복량의 절반이라 그만큼만 오른다
					expect(healthOf(ship)).toBe(world.destroyerMax)
					world.stepRepair() -- 가득이면 더 오르지 않는다
					expect(healthOf(ship)).toBe(world.destroyerMax)
				end
			)

			t.test(
				"회복량은 함선마다 그 함선의 최대 체력 비율(전함 140·항모 200 — 최대 체력이 다르면 양도 다르다)",
				function()
					local world = newWorld()
					local carrier = world.addCarrier()
					local battleship = world.addShip({
						VehicleId = "Mil_Battleship_T1",
						Driver = false,
						Position = carrier.Vehicle:GetPivot().Position + Vector3.new(0, 0, 150),
						Health = 1000,
					})
					world.stepRepair()
					local maxHealth = world.Config.Vehicle.Stats.Mil_Battleship_T1.MaxHealth
					expect(healthOf(battleship)).toBeNear(1000 + maxHealth * world.repairCfg.AmountRatio, 1e-6)
				end
			)

			t.test(
				"반경 경계: 정확히 Radius 면 회복(경계 포함), 조금이라도 밖이면 그대로",
				function()
					local world = newWorld()
					local carrier = world.addCarrier()
					local radius = world.repairCfg.Radius
					local inside = shipBeside(world, carrier, 0, radius, { Health = 1000 })
					local outside = shipBeside(world, carrier, 0, -(radius + 0.01), { Health = 1000 })
					world.stepRepair(3)
					expect(healthOf(inside)).toBeNear(1000 + world.perTick * 3, 1e-6)
					expect(healthOf(outside)).toBe(1000)
				end
			)

			t.test(
				"항모가 움직여도 지금 위치 기준이다: 항모가 다가오면 그때부터 회복, 이동 중이어도 수리한다",
				function()
					local world = newWorld()
					local carrier = world.addCarrier()
					local ship = shipBeside(world, carrier, 1000, 0, { Health = 1000 })
					world.stepRepair(2)
					expect(healthOf(ship)).toBe(1000)
					local position = ship.Vehicle:GetPivot().Position
					world.moveVehicle(carrier.Vehicle, position + Vector3.new(-100, 0, 0))
					world.setCarrierSpeed(carrier, world.Config.Carrier.Deck.MaxSummonSpeed + 10) -- 갑판 소환은 못 해도 수리는 한다
					world.stepRepair()
					expect(healthOf(ship)).toBeNear(1000 + world.perTick, 1e-6)
				end
			)

			t.test(
				"운전자 유무와 무관하다: 운전자가 앉은 함선도 빈 함선도 회복한다",
				function()
					local world = newWorld()
					local carrier = world.addCarrier()
					local empty = shipBeside(world, carrier, 80, 0, { Health = 1000 })
					local driven = shipBeside(world, carrier, -80, 0, { Health = 1000, Driver = true })
					expect(driven.Seated).toBe(true)
					world.stepRepair()
					expect(healthOf(empty)).toBeNear(1000 + world.perTick, 1e-6)
					expect(healthOf(driven)).toBeNear(1000 + world.perTick, 1e-6)
				end
			)
		end
	)

	t.describe(
		"대상이 되지 않는 것: 파괴된 함선·항모 자신·아군이 아닌 함선·함선이 아닌 차량",
		function()
			t.test(
				"파괴된 함선은 회복하지 않는다(체력 0 유지, 시그널·포인트 불변)",
				function()
					local world = newWorld()
					local carrier = world.addCarrier()
					local ship = shipBeside(world, carrier, 100, 0, { Health = 1000 })
					local destroyedCount = 0
					world.Vehicle.Destroyed:Connect(function()
						destroyedCount += 1
					end)
					world.Vehicle.damage(ship.Vehicle, 1e9, { Kind = "Heavy" })
					expect(destroyedCount).toBe(1)
					expect(healthOf(ship)).toBe(0)
					world.stepRepair(3)
					expect(healthOf(ship)).toBe(0)
					expect(world.Vehicle.getVehicleInfo(ship.Vehicle).Alive).toBe(false)
					expect(destroyedCount).toBe(1) -- 파괴 판정·시그널 불변
					expect(#world.fakes.PointsService.calls).toBe(0)
					expect(world.Vehicle.getCounters().Repaired).toBe(0)
				end
			)

			t.test("항모 자신은 제외(IncludeSelf = false), 설정을 켜면 자기도 수리한다", function()
				local world = newWorld()
				local alone = world.addCarrier({ Health = 15000 })
				world.stepRepair(2)
				expect(alone.vehicleHealth()).toBe(15000)
				local inclusive = newWorld(function(section)
					section.Repair.IncludeSelf = true
				end)
				local own = inclusive.addCarrier({ Health = 15000 })
				inclusive.stepRepair()
				expect(own.vehicleHealth()).toBeNear(
					15000 + inclusive.Config.Vehicle.Stats[CARRIER].MaxHealth * inclusive.repairCfg.AmountRatio,
					1e-6
				)
			end)

			t.test(
				"다른 항모는 수리 대상이다(서로 상대를 고친다, 자기는 못 고친다)",
				function()
					local world = newWorld()
					local first = world.addCarrier({ Health = 15000 })
					local second = world.addCarrier({
						Position = first.Vehicle:GetPivot().Position + Vector3.new(0, 0, 100),
						Health = 12000,
					})
					world.stepRepair()
					local amount = world.Config.Vehicle.Stats[CARRIER].MaxHealth * world.repairCfg.AmountRatio
					expect(first.vehicleHealth()).toBeNear(15000 + amount, 1e-6)
					expect(second.vehicleHealth()).toBeNear(12000 + amount, 1e-6)
				end
			)

			t.test("진영이 다른 함선은 아군이 아니다(AllyMode = Faction)", function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local ship = shipBeside(world, carrier, 100, 0, { Health = 1000 })
				local info = world.load("Shared/Data/Vehicles").Info[DESTROYER]
				info.Faction = "Civilian"
				world.stepRepair(2)
				expect(healthOf(ship)).toBe(1000)
				info.Faction = "Military"
				world.stepRepair()
				expect(healthOf(ship)).toBeNear(1000 + world.perTick, 1e-6)
			end)

			t.test(
				"AllyMode = Owner 면 항모 소유자의 함선만 회복한다(주인 없는 항모는 아무도 안 고친다)",
				function()
					local world = newWorld(function(section)
						section.Repair.AllyMode = "Owner"
					end)
					local captain = world.addAirPilot("Captain")
					local stranger = world.addAirPilot("Stranger")
					local carrier = world.addCarrier({ Owner = captain })
					local mine = shipBeside(world, carrier, 60, 0, { Health = 1000, Owner = captain })
					local theirs = shipBeside(world, carrier, -60, 0, { Health = 1000, Owner = stranger })
					local nobody = shipBeside(world, carrier, 0, 60, { Health = 1000 })
					world.stepRepair()
					expect(healthOf(mine)).toBeNear(1000 + world.perTick, 1e-6)
					expect(healthOf(theirs)).toBe(1000)
					expect(healthOf(nobody)).toBe(1000)
					local ownerless =
						world.addCarrier({ Position = carrier.Vehicle:GetPivot().Position + Vector3.new(0, 0, -700) })
					local near = shipBeside(world, ownerless, 0, 50, { Health = 1000, Owner = captain })
					world.stepRepair()
					expect(healthOf(near)).toBe(1000)
				end
			)

			t.test("함선이 아닌 차량(전차)은 수리 틱 대상이 아니다", function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local tank = world.addTarget({
					Kind = "Vehicle",
					VehicleId = TANK,
					Position = carrier.Vehicle:GetPivot().Position + Vector3.new(0, 0, 60),
				})
				world.Vehicle.damage(tank.Model, 500, { Kind = "Bullet" })
				local before = tank.Model:GetAttribute("VehicleHealth")
				world.stepRepair(3)
				expect(tank.Model:GetAttribute("VehicleHealth")).toBe(before)
			end)
		end
	)

	t.describe("반경이 겹치는 항모·상한(결정적 순서)", function()
		-- 항모 둘 사이(각각 150 떨어진 곳)에 있는 함선 한 척
		local function twoCarriers(world)
			local first = world.addCarrier()
			local position = first.Vehicle:GetPivot().Position
			local second = world.addCarrier({ Position = position + Vector3.new(0, 0, 300) })
			local ship = world.addShip({ Driver = false, Position = position + Vector3.new(0, 0, 150), Health = 1000 })
			return first, second, ship
		end

		t.test("AllowStacking = false(기본): 한 함선은 한 틱에 한 번만 회복", function()
			local world = newWorld()
			local _, _, ship = twoCarriers(world)
			world.stepRepair()
			expect(healthOf(ship)).toBeNear(1000 + world.perTick, 1e-6)
		end)

		t.test("AllowStacking = true: 항모마다 한 번씩 회복(두 배)", function()
			local world = newWorld(function(section)
				section.Repair.AllowStacking = true
			end)
			local _, _, ship = twoCarriers(world)
			world.stepRepair()
			expect(healthOf(ship)).toBeNear(1000 + world.perTick * 2, 1e-6)
		end)

		t.test(
			"MaxRepairsPerTick: 생성 순서(일련번호) 앞쪽 함선부터 상한까지만 이번 틱에 회복한다",
			function()
				local world = newWorld(function(section)
					section.Repair.MaxRepairsPerTick = 2
				end)
				local carrier = world.addCarrier()
				local ships = {}
				for index = 1, 3 do
					ships[index] = shipBeside(world, carrier, 40 * index, 0, { Health = 1000 })
				end
				world.stepRepair()
				expect(healthOf(ships[1])).toBeNear(1000 + world.perTick, 1e-6)
				expect(healthOf(ships[2])).toBeNear(1000 + world.perTick, 1e-6)
				expect(healthOf(ships[3])).toBe(1000)
			end
		)

		t.test(
			"MaxShipsConsidered: 후보로 보는 함선은 앞쪽(일련번호 순)에서 상한까지만",
			function()
				local world = newWorld(function(section)
					section.Repair.MaxShipsConsidered = 2 -- 항모 자신이 일련번호 1번이라 부상 함선 하나만 후보에 든다
				end)
				local carrier = world.addCarrier()
				local ships = {}
				for index = 1, 3 do
					ships[index] = shipBeside(world, carrier, 40 * index, 0, { Health = 1000 })
				end
				world.stepRepair()
				expect(healthOf(ships[1])).toBeNear(1000 + world.perTick, 1e-6)
				expect(healthOf(ships[2])).toBe(1000)
				expect(healthOf(ships[3])).toBe(1000)
			end
		)

		t.test(
			"MaxShipsConsidered: 파괴돼 잔해로 남은 함선은 후보 창을 차지하지 않는다",
			function()
				local world = newWorld(function(section)
					section.Repair.MaxShipsConsidered = 2 -- 항모 자신 1번 + 후보 1척
				end)
				local carrier = world.addCarrier()
				local wreck = shipBeside(world, carrier, 40, 0, { Health = 1000 })
				local alive = shipBeside(world, carrier, 80, 0, { Health = 1000 })
				world.Vehicle.damage(wreck.Vehicle, 1e9, { Kind = "Heavy" })
				expect(world.Vehicle.getVehicleInfo(wreck.Vehicle).Alive).toBe(false)
				world.stepRepair()
				expect(healthOf(wreck)).toBe(0)
				expect(healthOf(alive)).toBeNear(1000 + world.perTick, 1e-6)
			end
		)

		t.test("MaxCarriersPerTick: 앞쪽 항모만 이번 틱에 수리한다", function()
			local world = newWorld(function(section)
				section.Repair.MaxCarriersPerTick = 1
			end)
			local first = world.addCarrier()
			local position = first.Vehicle:GetPivot().Position
			local second = world.addCarrier({ Position = position + Vector3.new(0, 0, -1000) })
			local nearFirst = shipBeside(world, first, 60, 0, { Health = 1000 })
			local nearSecond = shipBeside(world, second, 60, 0, { Health = 1000 })
			world.stepRepair()
			expect(healthOf(nearFirst)).toBeNear(1000 + world.perTick, 1e-6)
			expect(healthOf(nearSecond)).toBe(1000)
		end)
	end)

	t.describe("VehicleService.repair: 직접 호출(10단계 파밍 등이 쓴다)", function()
		t.test("실제 회복량을 돌려주고 VehicleHealth 만 바꾼다(최대 체력 클램프)", function()
			local world = newWorld()
			local ship = world.addShip({ Driver = false, Health = world.destroyerMax - 30 })
			local deckHandle = ship.Vehicle
			expect(world.Vehicle.repair(deckHandle, 100)).toBe(30)
			expect(healthOf(ship)).toBe(world.destroyerMax)
			expect(world.Vehicle.repair(deckHandle, 100)).toBe(0) -- 가득이면 0
			expect(deckHandle:GetAttribute("VehicleMaxHealth")).toBe(world.destroyerMax)
		end)

		t.test("함선이 아닌 차량도 회복한다(전차). 운전자 무관", function()
			local world = newWorld()
			local tank = world.addTarget({ Kind = "Vehicle", VehicleId = TANK })
			world.Vehicle.damage(tank.Model, 400, { Kind = "Bullet" })
			local before = tank.Model:GetAttribute("VehicleHealth")
			expect(world.Vehicle.repair(tank.Model, 150)).toBe(150)
			expect(tank.Model:GetAttribute("VehicleHealth")).toBe(before + 150)
		end)

		t.test(
			"차량이 아니거나 파괴됐거나 양이 비정상이면 0 이고 아무것도 바뀌지 않는다",
			function()
				local world = newWorld()
				local ship = world.addShip({ Driver = false, Health = 1000 })
				expect(world.Vehicle.repair(world.newInstance("Model", "Plain"), 50)).toBe(0)
				expect(world.Vehicle.repair(nil, 50)).toBe(0)
				expect(world.Vehicle.repair("ship", 50)).toBe(0)
				for _, bad in { 0, -5, 0 / 0, math.huge, -math.huge, "50", true } do
					expect(world.Vehicle.repair(ship.Vehicle, bad)).toBe(0)
				end
				expect(healthOf(ship)).toBe(1000)
				world.Vehicle.damage(ship.Vehicle, 1e9, { Kind = "Heavy" })
				expect(world.Vehicle.repair(ship.Vehicle, 500)).toBe(0) -- 파괴된 차량은 되살리지 않는다
				expect(healthOf(ship)).toBe(0)
			end
		)

		t.test("포인트·킬 크레딧·Destroyed 시그널·디스폰을 건드리지 않는다", function()
			local world = newWorld()
			local ship = world.addShip({ Driver = false, Health = 1000 })
			local events = 0
			world.Vehicle.Destroyed:Connect(function()
				events += 1
			end)
			world.Vehicle.Despawned:Connect(function()
				events += 1
			end)
			expect(world.Vehicle.repair(ship.Vehicle, 500)).toBe(500)
			expect(events).toBe(0)
			expect(#world.fakes.PointsService.calls).toBe(0)
			expect(world.Vehicle.isVehicle(ship.Vehicle)).toBe(true)
		end)
	end)

	t.describe("수리 틱: 네 번째 누적기·카운터·Init", function()
		t.test("항모가 없으면 아무 일도 하지 않는다(RepairTicks 0, 함선 그대로)", function()
			local world = newWorld()
			local ship = world.addShip({ Driver = false, Health = 1000 })
			world.stepRepair(3)
			expect(healthOf(ship)).toBe(1000)
			expect(world.Vehicle.getCounters().RepairTicks).toBe(0)
		end)

		t.test(
			"카운터: RepairTicks = 항모가 있던 틱, Repaired = 회복 > 0 인 호출, RepairedHealth = 합계",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local a = shipBeside(world, carrier, 50, 0, { Health = world.destroyerMax - world.perTick / 2 })
				local b = shipBeside(world, carrier, -50, 0, { Health = 1000 })
				world.stepRepair()
				local counters = world.Vehicle.getCounters()
				expect(counters.RepairTicks).toBe(1)
				expect(counters.Repaired).toBe(2)
				expect(counters.RepairedHealth).toBeNear(world.perTick / 2 + world.perTick, 1e-6)
				world.stepRepair()
				counters = world.Vehicle.getCounters()
				expect(counters.RepairTicks).toBe(2)
				expect(counters.Repaired).toBe(3) -- a 는 가득 차서 이번에는 b 만
				expect(healthOf(a)).toBe(world.destroyerMax)
				expect(healthOf(b)).toBeNear(1000 + world.perTick * 2, 1e-6)
			end
		)

		t.test(
			"Config.Carrier.Repair.Interval 마다 한 번: 간격 미만은 쌓이기만 하고 틱 뒤 누적기는 0 으로 돌아간다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local ship = shipBeside(world, carrier, 50, 0, { Health = 1000 })
				local interval = world.repairCfg.Interval
				world.heartbeat(interval * 0.4)
				world.heartbeat(interval * 0.4)
				expect(healthOf(ship)).toBe(1000)
				world.heartbeat(interval * 0.3) -- 1.1 간격: 틱
				expect(healthOf(ship)).toBeNear(1000 + world.perTick, 1e-6)
				world.heartbeat(interval * 0.9)
				expect(healthOf(ship)).toBeNear(1000 + world.perTick, 1e-6) -- 누적기가 0 부터 다시 쌓는다
				world.heartbeat(interval * 0.1)
				expect(healthOf(ship)).toBeNear(1000 + world.perTick * 2, 1e-6)
			end
		)

		t.test(
			"간격을 바꾸면 그 간격을 따른다(2 초면 두 번째 1 초 Heartbeat 에 한 번)",
			function()
				local world = newWorld(function(section)
					section.Repair.Interval = 2
				end)
				local carrier = world.addCarrier()
				local ship = shipBeside(world, carrier, 50, 0, { Health = 1000 })
				world.heartbeat(1)
				expect(healthOf(ship)).toBe(1000)
				world.heartbeat(1)
				expect(healthOf(ship)).toBeNear(1000 + world.perTick, 1e-6)
				expect(world.Vehicle.getCounters().RepairTicks).toBe(1)
			end
		)

		t.test(
			"Init 을 다시 불러도 연결이 겹치지 않고(한 틱에 한 번만 회복) 누적기는 0 에서 다시 시작한다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local ship = shipBeside(world, carrier, 50, 0, { Health = 1000 })
				world.heartbeat(world.repairCfg.Interval * 0.9)
				expect(world.init()).toBeNil()
				expect(world.init()).toBeNil()
				world.heartbeat(world.repairCfg.Interval * 0.2) -- 리셋되지 않았다면 여기서 틱이 돈다
				expect(healthOf(ship)).toBe(1000)
				world.heartbeat(world.repairCfg.Interval)
				expect(healthOf(ship)).toBeNear(1000 + world.perTick, 1e-6) -- 연결이 하나라 한 번만
				expect(world.Vehicle.getCounters().RepairTicks).toBe(1)
			end
		)

		t.test(
			"수리는 다른 누적기(지상·고속 점검·기본 차량)와 독립이다: 아주 잘게 쪼갠 Heartbeat 도 간격마다 한 번",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local ship = shipBeside(world, carrier, 50, 0, { Health = 1000 })
				for _ = 1, 16 do
					world.heartbeat(world.repairCfg.Interval / 8) -- 2 간격(2 의 거듭제곱 분할이라 부동소수 오차가 없다)
				end
				expect(world.Vehicle.getCounters().RepairTicks).toBe(2)
				expect(healthOf(ship)).toBeNear(1000 + world.perTick * 2, 1e-6)
			end
		)
	end)
end
