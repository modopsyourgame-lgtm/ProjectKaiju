--!nonstrict
-- 시험 지원 ServiceWorld 의 7단계(7a) 확장 스펙: opts.ship(6b·6a·5b·5a·4 부품 자동 켜기·6c 와 함께 켜기·기본 동작 불변)·해군기지 플랜·가짜 MapService 수면·항행 판정·Terrain.Water·
-- 선장·운전자가 앉은 함선·시계(stepShip)·항해 흉내(sailShip)·함선 지점 교체·PrimaryPart.Anchored 기록.
-- 함선 서버 시뮬레이션 스펙(vehicleservice_ship_*·vehicleweaponservice_ship_sim·ship_flow_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-7a.md §9.1. 세계와 무관한 부분은 shipworld.spec, 클라이언트는 clientworld_ship.spec.)
-- 이 스펙은 VehicleService 의 함선 구현(ship-server)에 기대지 않는다: Anchored 기록은 시험이 직접 쓴 값으로 확인하고, 소환 흐름은 ship-server 스펙이 본다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ShipWorld = require("../../support/ShipWorld")
	local AircraftWorld = require("../../support/AircraftWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local GRID = ShipWorld.GRID
	local HELPERS = {
		"addShipCaptain",
		"addShip",
		"setNavigable",
		"setWaterY",
		"waterY",
		"hullCenterY",
		"setShipSpawns",
		"stepShip",
		"sailShip",
		"anchoredWrites",
		"isAnchored",
		"shipOpts",
	}

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(extra)
		local opts = { services = SERVICES, ship = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function classAt(grid, col, row)
		return string.byte(grid.Class, row * grid.Cols + col + 1)
	end

	local function baseIds(world)
		local out = {}
		for _, base in world.fakes.MapService.plan.Bases do
			table.insert(out, base.Id)
		end
		return out
	end

	t.describe("opts.ship 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("7a 도우미가 없다(6a·6b·6c 부품만 켠 세계 포함)", function()
			for _, opts in
				{
					{ services = {} },
					{ services = {}, vehicle = true },
					{ services = {}, projectile = true },
					{ services = {}, aircraft = true },
				}
			do
				local world = ServiceWorld.new(opts)
				for _, key in HELPERS do
					expect(world[key]).toBeNil()
				end
			end
		end)

		t.test("6c 의 기본 기지 계획은 그대로다(공군기지, 해군기지·Terrain 없음)", function()
			local world = newWorld({ ship = false, aircraft = true })
			expect(baseIds(world)).toEqual({ "GroundBase", "AirBase" })
			expect(world.fakes.MapService.plan.Terrain).toBeNil()
			expect(world.fakes.MapService.isNavigable(900, 300)).toBe(false) -- 항행 주입 없음 = 전부 육지(5a 그대로)
		end)

		t.test("opts.ship = false 는 켜지 않은 것과 같다", function()
			local world = ServiceWorld.new({ services = {}, ship = false })
			expect(world.addShip).toBeNil()
		end)
	end)

	t.describe("opts.ship 옵션 해석", function()
		t.test(
			"6b·6a·5b·5a·4단계 부품을 같이 켜고 기본 기지는 지상 기지 + 해군기지다",
			function()
				local world = newWorld()
				expect(world.addGround).toBeType("function") -- 6b
				expect(world.summonVehicle).toBeType("function") -- 6a
				expect(world.addHuman).toBeType("function") -- 5b
				expect(world.projectileOpts).never.toBeNil()
				expect(world.shipOpts).never.toBeNil()
				expect(baseIds(world)).toEqual({ "GroundBase", "BaseNaval" })
				expect(#world.fakes.MapService.plan.Bases[2].ShipSpawns).toBe(3)
				expect(world.addAirPilot).toBeNil() -- 항공 부품은 따로 켜야 한다
			end
		)

		t.test("opts.projectile = false 와는 함께 못 쓴다", function()
			expect(function()
				ServiceWorld.new({ ship = true, projectile = false })
			end).toThrow("opts.projectile = false")
		end)

		t.test(
			"ship.vehicle.bases 로 기지를 바꿀 수 있고 plan = false 면 차량 시험용 기지를 안 채운다(5a 기본 계획)",
			function()
				local world = newWorld({ ship = { vehicle = { bases = { AircraftWorld.groundBase() } } } })
				expect(baseIds(world)).toEqual({ "GroundBase" })
				local plain = newWorld({ ship = { vehicle = { plan = false } } })
				expect(baseIds(plain)).toEqual({ "BaseA", "BaseB" })
				expect(plain.fakes.MapService.plan.Terrain.Water).never.toBeNil() -- 항행 격자는 계획이 있으면 늘 붙는다
			end
		)

		t.test(
			"계획이 없으면(plan = nil) 항행 판정은 false 이고 setNavigable 은 오류 없이 지나간다",
			function()
				local world = newWorld()
				world.fakes.MapService.plan = nil
				expect(world.fakes.MapService.getPlan()).toBeNil()
				expect(world.fakes.MapService.isNavigable(900, 300)).toBe(false) -- 진짜와 같다
				world.setNavigable(true)
				expect(world.fakes.MapService.getPlan()).toBeNil()
			end
		)

		t.test("projectile 을 직접 주면 기지를 건드리지 않는다(6b 기본 BaseA)", function()
			local world = newWorld({ projectile = true })
			expect(world.fakes.MapService.plan.Bases[1].Id).toBe("BaseA")
			expect(world.stepShip).toBeType("function")
		end)

		t.test(
			"aircraft 와 함께 켜면 항공·함선 도우미가 모두 있고 기지는 지상·공군·해군 셋이다",
			function()
				local world = newWorld({ aircraft = true })
				expect(baseIds(world)).toEqual({ "GroundBase", "AirBase", "BaseNaval" })
				expect(world.addAirPilot).toBeType("function")
				expect(world.addShipCaptain).toBeType("function")
				-- 같은 정의를 공유하는 도우미: 항공 쪽이 놓은 moveVehicle 을 덮어쓰지 않는다
				local ship = world.addShip()
				local jet = world.addAircraft({ Position = Vector3.new(0, 120, 0) })
				near(world.moveVehicle(ship.Vehicle, Vector3.new(700, 30, 0)), 700, 30, 0)
				near(world.moveVehicle(jet.Vehicle, Vector3.new(0, 130, 0)), 0, 130, 0)
				world.stepAircraft()
				world.stepShip()
			end
		)
	end)

	t.describe("수면 높이와 항행 판정(가짜 MapService)", function()
		t.test("waterY 는 계획의 WaterY = GroundY - WaterDrop 이고 getWaterY 와 같다", function()
			local world = newWorld()
			local map = world.fakes.MapService
			expect(world.waterY()).toBe(map.getWaterY())
			expect(world.waterY()).toBe(world.Config.Map.GroundY - world.Config.Map.WaterDrop)
		end)

		t.test("hullCenterY = 수면 - 흘수 + 선체 반높이(세 척)", function()
			local world = newWorld()
			local assets = world.load("Shared/Assets/Vehicles")
			for _, id in { DESTROYER, BATTLESHIP, CARRIER } do
				local expected = world.waterY() - world.Config.Ship.Stats[id].Draft + assets[id].Size[2] / 2
				expect(world.hullCenterY(id)).toBeNear(expected, 1e-9)
			end
			expect(world.hullCenterY(DESTROYER, 100)).toBeNear(100 - world.Config.Ship.Stats[DESTROYER].Draft + 5, 1e-9)
		end)

		t.test("함선이 아닌 ID 는 hullCenterY 오류", function()
			local world = newWorld()
			expect(function()
				world.hullCenterY("Mil_Tank_T1")
			end).toThrow("함선이 아니다")
		end)

		t.test("setWaterY 가 getWaterY·hullCenterY 에 반영되고 잘못된 값은 오류다", function()
			local world = newWorld()
			local before = world.hullCenterY(DESTROYER)
			world.setWaterY(30)
			expect(world.fakes.MapService.getWaterY()).toBe(30)
			expect(world.waterY()).toBe(30)
			expect(world.hullCenterY(DESTROYER)).toBeNear(before + 14, 1e-9)
			for _, bad in { 0 / 0, math.huge, "30" } do
				expect(function()
					world.setWaterY(bad)
				end).toThrow("유한")
			end
		end)

		t.test(
			"기본 항행 가능 = 해안선 동쪽 바다: 함선 지점·SEA_STAND 는 되고 기지·부두 앞은 안 된다",
			function()
				local world = newWorld()
				local map = world.fakes.MapService
				for _, spawn in map.getPlan().Bases[2].ShipSpawns do
					expect(map.isNavigable(spawn.Center.x, spawn.Center.z)).toBe(true)
				end
				expect(map.isNavigable(ShipWorld.SEA_STAND.x, ShipWorld.SEA_STAND.z)).toBe(true)
				expect(map.isNavigable(ShipWorld.SOLDIER_STAND.x, ShipWorld.SOLDIER_STAND.z)).toBe(false)
				expect(map.isNavigable(ShipWorld.SEA_MIN_X - 1, 300)).toBe(false)
			end
		)

		t.test(
			"계획에 Terrain.Water 가 있고 NavPack.encode 가 읽는 필드를 가졌다(얼림, 판정과 같은 셀 값)",
			function()
				local world = newWorld()
				local water = world.fakes.MapService.getPlan().Terrain.Water
				expect(table.isfrozen(water)).toBe(true)
				expect(water.Cols).toBe(GRID.Cols)
				expect(water.Rows).toBe(GRID.Rows)
				expect(water.CellSize).toBe(GRID.CellSize)
				expect(water.OriginX).toBe(GRID.OriginX)
				expect(water.OriginZ).toBe(GRID.OriginZ)
				expect(#water.Class).toBe(GRID.Cols * GRID.Rows)
				local shoreCol = (ShipWorld.SEA_MIN_X - GRID.OriginX) / GRID.CellSize
				expect(classAt(water, shoreCol - 1, 20)).toBe(0)
				expect(classAt(water, shoreCol, 20)).toBe(1)
			end
		)

		t.test(
			"setNavigable(사각형 목록·함수·불리언·nil)이 판정과 격자를 함께 바꾼다",
			function()
				local world = newWorld()
				local map = world.fakes.MapService
				world.setNavigable({ { minX = 0, maxX = 100, minZ = 0, maxZ = 100 } })
				expect(map.isNavigable(50, 50)).toBe(true)
				expect(map.isNavigable(900, 300)).toBe(false)
				local water = map.getPlan().Terrain.Water
				local col = (50 - GRID.OriginX) / GRID.CellSize
				local row = (50 - GRID.OriginZ) / GRID.CellSize
				expect(classAt(water, math.floor(col), math.floor(row))).toBe(1)
				expect(classAt(water, GRID.Cols - 1, 0)).toBe(0)
				world.setNavigable(function(x)
					return x < 0
				end)
				expect(map.isNavigable(-5, 0)).toBe(true)
				expect(map.isNavigable(5, 0)).toBe(false)
				expect(classAt(map.getPlan().Terrain.Water, 0, 0)).toBe(1)
				world.setNavigable(false)
				expect(map.isNavigable(900, 300)).toBe(false)
				expect(classAt(map.getPlan().Terrain.Water, GRID.Cols - 1, 0)).toBe(0)
				world.setNavigable(nil)
				expect(map.isNavigable(900, 300)).toBe(true)
				expect(classAt(map.getPlan().Terrain.Water, GRID.Cols - 1, 0)).toBe(1)
			end
		)

		t.test(
			"격자의 모든 셀 중심이 가짜 isNavigable 과 일치한다(셀 경계에 맞춘 사각형)",
			function()
				local world = newWorld()
				local map = world.fakes.MapService
				world.setNavigable({ minX = 400, maxX = 1000, minZ = 100, maxZ = 600 })
				local water = map.getPlan().Terrain.Water
				for row = 0, GRID.Rows - 1 do
					for col = 0, GRID.Cols - 1 do
						local x = water.OriginX + (col + 0.5) * water.CellSize
						local z = water.OriginZ + (row + 0.5) * water.CellSize
						expect(classAt(water, col, row)).toBe(map.isNavigable(x, z) and 1 or 0)
					end
				end
			end
		)

		t.test("잘못된 source 는 오류이고 이전 판정이 그대로 남는다", function()
			local world = newWorld()
			local map = world.fakes.MapService
			expect(function()
				world.setNavigable(5)
			end).toThrow("받는다")
			expect(map.isNavigable(900, 300)).toBe(true)
		end)

		t.test(
			"기지·함선 지점 교체(setBases)·지상 높이 변경 뒤에도 Terrain 이 남는다",
			function()
				local world = newWorld({ aircraft = true })
				world.fakes.MapService.setBases({ AircraftWorld.groundBase() })
				expect(world.fakes.MapService.getPlan().Terrain.Water).never.toBeNil()
				world.setAircraftGroundY(50)
				expect(world.fakes.MapService.getPlan().Terrain.Water).never.toBeNil()
			end
		)
	end)

	t.describe("함선 지점 교체(setShipSpawns)", function()
		t.test("그 기지의 ShipSpawns 만 바뀌고 나머지 기지·Terrain 은 그대로다", function()
			local world = newWorld()
			local map = world.fakes.MapService
			local before = map.getPlan().Bases[1]
			local spawn = require("../../support/VehicleWorld").shipSpawn("BaseNaval/SH01", 800, 300, 270)
			world.setShipSpawns("BaseNaval", { spawn })
			local plan = map.getPlan()
			expect(#plan.Bases[2].ShipSpawns).toBe(1)
			expect(plan.Bases[2].ShipSpawns[1]).toBe(spawn)
			expect(plan.Bases[1]).toBe(before)
			expect(plan.Terrain.Water).never.toBeNil()
			world.setShipSpawns("BaseNaval", {})
			expect(#map.getPlan().Bases[2].ShipSpawns).toBe(0)
		end)

		t.test("없는 기지는 오류, 계획이 없으면 오류", function()
			local world = newWorld()
			expect(function()
				world.setShipSpawns("Nowhere", {})
			end).toThrow("계획에 없는 기지")
			local none = newWorld()
			none.fakes.MapService.plan = nil
			expect(function()
				none.setShipSpawns("BaseNaval", {})
			end).toThrow("계획이 없다")
		end)
	end)

	t.describe("선장(addShipCaptain)", function()
		t.test("부두 끝(PIER_STAND)에 선 군인이고 세 척이 해금돼 있다", function()
			local world = newWorld()
			local player, model = world.addShipCaptain("C")
			expect(player.Name).toBe("C")
			expect(player:GetAttribute("Faction")).toBe("Military")
			near(model:GetPivot().Position, ShipWorld.PIER_STAND.x, 21, ShipWorld.PIER_STAND.z)
			for _, id in { DESTROYER, BATTLESHIP, CARRIER } do
				expect(world.Services.ShopService.isUnlocked(player, id)).toBe(true)
			end
			expect(world.Services.ShopService.isUnlocked(player, "Mil_Tank_T1")).toBe(false)
		end)

		t.test("옵션: 해금 끄기·목록·위치·진영", function()
			local world = newWorld()
			local none = world.addShipCaptain("N", { unlock = false })
			expect(world.Services.ShopService.isUnlocked(none, DESTROYER)).toBe(false)
			local only = world.addShipCaptain("O", { unlock = { CARRIER }, position = Vector3.new(3, 30, 4) })
			expect(world.Services.ShopService.isUnlocked(only, CARRIER)).toBe(true)
			expect(world.Services.ShopService.isUnlocked(only, DESTROYER)).toBe(false)
			near(only.Character:GetPivot().Position, 3, 30, 4)
			local civilian = world.addShipCaptain("C", { faction = "Civilian", unlock = false })
			expect(civilian:GetAttribute("Faction")).toBe("Civilian")
		end)

		t.test("기본 위치가 새 지면 높이를 따른다", function()
			local world = newWorld({ aircraft = true })
			world.setAircraftGroundY(50)
			local _, model = world.addShipCaptain("C")
			near(model:GetPivot().Position, ShipWorld.PIER_STAND.x, 51, ShipWorld.PIER_STAND.z)
		end)
	end)

	t.describe("운전자가 앉은 함선(addShip)", function()
		t.test(
			"기본은 구축함이고 SEA_STAND 의 수면 중심 높이에 동쪽을 보며 운전석에 앉은 군인이 운전자다",
			function()
				local world = newWorld()
				local ship = world.addShip()
				expect(ship.Kind).toBe("Seated")
				expect(ship.Vehicle:GetAttribute("VehicleId")).toBe(DESTROYER)
				expect(ship.Seated).toBe(true)
				expect(world.seatOf(ship.Player).Name).toBe("SeatDriver")
				expect(ship.Vehicle:GetAttribute("VehicleDriver")).toBe(ship.Player.UserId)
				near(
					ship.Vehicle:GetPivot().Position,
					ShipWorld.SEA_STAND.x,
					world.hullCenterY(DESTROYER),
					ShipWorld.SEA_STAND.z
				)
				near(ship.Vehicle:GetPivot().LookVector, 1, 0, 0) -- Yaw 270: 앞(-Z)이 +X(동쪽)를 향한다
			end
		)

		t.test(
			"차량 ID·위치·방향·체력을 정할 수 있다(전함·항모, 기본 높이는 그 선체의 값)",
			function()
				local world = newWorld()
				local battleship = world.addShip({
					VehicleId = BATTLESHIP,
					Position = Vector3.new(1000, 40, 500),
					Yaw = 90,
					VehicleHealth = 300,
				})
				expect(battleship.Vehicle:GetAttribute("VehicleId")).toBe(BATTLESHIP)
				near(battleship.Vehicle:GetPivot().Position, 1000, 40, 500)
				near(battleship.Vehicle:GetPivot().LookVector, -1, 0, 0)
				expect(battleship.vehicleHealth()).toBe(300)
				local carrier = world.addShip({ VehicleId = CARRIER, Driver = false })
				expect(carrier.Model:GetPivot().Position.Y).toBeNear(world.hullCenterY(CARRIER), 1e-6)
			end
		)

		t.test("Driver = false 면 운전자 없는 차량만 만든다", function()
			local world = newWorld()
			local empty = world.addShip({ Driver = false })
			expect(empty.Kind).toBe("Vehicle")
			expect(empty.Model:GetAttribute("VehicleId")).toBe(DESTROYER)
			expect(empty.Model:GetAttribute("VehicleDriver")).toBeNil()
			expect(empty.alive()).toBe(true)
		end)

		t.test("함선이 아닌 ID 는 높이를 못 구해 오류다", function()
			local world = newWorld()
			expect(function()
				world.addShip({ VehicleId = "Mil_Tank_T1" })
			end).toThrow("함선이 아니다")
		end)
	end)

	t.describe("속도·위치 주입은 쓰기 기록에 남지 않는다", function()
		t.test(
			"setVelocity·moveVehicle 은 world.rootWrites 에 안 남고 값은 읽힌다(포탑 같은 다른 파트도 따라온다)",
			function()
				local world = newWorld()
				local ship = world.addShip({ Driver = false })
				world.clearRootWrites(ship.Model)
				world.setVelocity(ship.Model, Vector3.new(40, 0, 0))
				near(ship.Model.PrimaryPart.AssemblyLinearVelocity, 40, 0, 0)
				local turret = ship.Model:FindFirstChild("Turret")
				local before = turret.Position - ship.Model.PrimaryPart.Position
				local at = world.moveVehicle(ship.Model, Vector3.new(850, 17, 310))
				near(at, 850, 17, 310)
				near(ship.Model.PrimaryPart.Position, 850, 17, 310)
				local after = turret.Position - ship.Model.PrimaryPart.Position
				near(after, before.X, before.Y, before.Z)
				expect(#world.rootWrites(ship.Model)).toBe(0)
			end
		)
	end)

	t.describe("점검 시계(stepShip)와 항해 흉내(sailShip)", function()
		local function heartbeats(world)
			local log = {}
			world.RunService.Heartbeat:Connect(function(dt)
				table.insert(log, { Dt = dt, Time = world.serverTime })
			end)
			return log
		end

		t.test(
			"기본은 점검 간격(Config.Aircraft.Check.CheckInterval, 항공과 공용)만큼 Heartbeat 한 번이다",
			function()
				local world = newWorld()
				local log = heartbeats(world)
				local interval = world.Config.Aircraft.Check.CheckInterval
				local start = world.serverTime
				world.stepShip()
				expect(#log).toBe(1)
				expect(log[1].Dt).toBeNear(interval, 1e-9)
				expect(world.serverTime - start).toBeNear(interval, 1e-9)
			end
		)

		t.test("초를 주면 점검 간격 걸음으로 흐르고 나머지는 마지막 걸음이다", function()
			local world = newWorld()
			local log = heartbeats(world)
			local interval = world.Config.Aircraft.Check.CheckInterval
			world.stepShip(interval * 4)
			expect(#log).toBe(4)
			world.stepShip(interval * 1.5)
			expect(#log).toBe(6)
			expect(log[6].Dt).toBeNear(interval * 0.5, 1e-9)
			world.stepShip(0)
			expect(#log).toBe(6)
		end)

		t.test("잘못된 시간은 오류다", function()
			local world = newWorld()
			for _, bad in { -1, 0 / 0, math.huge, "1" } do
				expect(function()
					world.stepShip(bad)
				end).toThrow("시간")
			end
		end)

		t.test(
			"sailShip(숫자): 차체 앞 방향(동쪽 Yaw 270)으로 표본마다 속력 × 간격만큼 가고 속도가 놓인 채 한 틱이 돈다",
			function()
				local world = newWorld()
				local ship = world.addShip({ Position = Vector3.new(900, 17, 300) })
				local interval = world.Config.Aircraft.Check.CheckInterval
				local samples = {}
				world.RunService.Heartbeat:Connect(function()
					table.insert(samples, {
						Position = ship.Vehicle.PrimaryPart.Position,
						Velocity = ship.Vehicle.PrimaryPart.AssemblyLinearVelocity,
					})
				end)
				local finish = world.sailShip(ship.Vehicle, 40, interval * 3)
				expect(#samples).toBe(3)
				for index, sample in samples do
					near(sample.Position, 900 + 40 * interval * index, 17, 300)
					near(sample.Velocity, 40, 0, 0)
				end
				near(finish, 900 + 40 * interval * 3, 17, 300)
				expect(#world.rootWrites(ship.Vehicle, "AssemblyLinearVelocity")).toBe(0)
			end
		)

		t.test(
			"sailShip: 방향이 다르면(Yaw 0 = -Z) 그 앞으로 가고, 음수 속력은 후진이고, Vector3 는 그대로의 속도다",
			function()
				local world = newWorld()
				local north = world.addShip({ Yaw = 0, Position = Vector3.new(900, 17, 300), Driver = false })
				near(world.sailShip(north.Model, 50, 1), 900, 17, 250)
				near(world.sailShip(north.Model, -10, 1), 900, 17, 260)
				near(world.sailShip(north.Model, Vector3.new(0, 0, 30), 1), 900, 17, 290)
			end
		)

		t.test(
			"sailShip 는 간격으로 나누어떨어지지 않는 시간도 끝까지 가고 잘못된 입력은 오류다",
			function()
				local world = newWorld()
				local ship = world.addShip({ Position = Vector3.new(900, 17, 300), Driver = false })
				near(world.sailShip(ship.Model, 20, 0.6), 912, 17, 300)
				expect(function()
					world.sailShip(ship.Model, 20, -1)
				end).toThrow("시간")
				expect(function()
					world.sailShip(ship.Model, 0 / 0, 1)
				end).toThrow("속력")
			end
		)

		t.test("차체가 수평 방향을 보지 않으면 숫자 속력은 오류다", function()
			local world = newWorld()
			local ship = world.addShip({ Position = Vector3.new(900, 17, 300), Driver = false })
			world.silently(function()
				ship.Model.PrimaryPart.CFrame = ship.Model.PrimaryPart.CFrame
					* MapWorld.CFrame.Angles(math.rad(90), 0, 0)
			end)
			expect(function()
				world.sailShip(ship.Model, 10, 1)
			end).toThrow("수평")
		end)
	end)

	t.describe("PrimaryPart.Anchored 기록(함선만, world.vehicleLog 의 Kind = Anchored)", function()
		local function anchoredValues(world, model)
			local out = {}
			for _, entry in world.anchoredWrites(model) do
				table.insert(out, entry.Value)
			end
			return out
		end

		t.test(
			"함선 모델은 추적을 시작할 때의 값이 첫 기록(Initial)이고 isAnchored 와 마지막 기록이 같다",
			function()
				local world = newWorld()
				local ship = world.addShip({ Driver = false })
				local writes = world.anchoredWrites(ship.Model)
				expect(#writes).toBeGreaterThan(0)
				expect(writes[1].Initial).toBe(true)
				expect(writes[1].Kind).toBe("Anchored")
				expect(writes[#writes].Value).toBe(world.isAnchored(ship.Model))
			end
		)

		t.test("그 뒤 쓴 값이 순서대로 쌓이고(번호 증가) 값은 그대로 읽힌다", function()
			local world = newWorld()
			local ship = world.addShip({ Driver = false })
			local root = ship.Model.PrimaryPart
			local start = #world.anchoredWrites(ship.Model)
			root.Anchored = true
			expect(world.isAnchored(ship.Model)).toBe(true)
			root.Anchored = false
			expect(world.isAnchored(ship.Model)).toBe(false)
			root.Anchored = true
			local writes = world.anchoredWrites(ship.Model)
			expect(#writes).toBe(start + 3)
			local values = anchoredValues(world, ship.Model)
			expect({ values[start + 1], values[start + 2], values[start + 3] }).toEqual({ true, false, true })
			expect(writes[start + 1].Initial).toBeNil()
			expect(writes[start + 3].Index > writes[start + 2].Index).toBe(true)
			expect(world.isAnchored(ship.Model)).toBe(true)
		end)

		t.test(
			"NetworkOwner 기록과 같은 목록이라 '풀고 → 소유권 이전' 순서를 비교할 수 있다",
			function()
				local world = newWorld()
				local ship = world.addShip({ Driver = false })
				local player = world.addPlayer("Owner")
				local root = ship.Model.PrimaryPart
				root.Anchored = true
				expect(function()
					root:SetNetworkOwner(player) -- 6a 엄격 모드: 앵커된 파트는 오류
				end).toThrow()
				world.clearVehicleLog()
				root.Anchored = false
				root:SetNetworkOwner(player)
				local kinds = {}
				for _, entry in world.vehicleLog do
					if entry.Kind == "Anchored" or entry.Kind == "NetworkOwner" then
						table.insert(kinds, entry.Kind)
					end
				end
				expect(kinds).toEqual({ "Anchored", "NetworkOwner" })
			end
		)

		t.test("함선이 아닌 차량(전차)과 다른 모델은 기록하지 않는다", function()
			local world = newWorld()
			local tank =
				world.addTarget({ Kind = "Vehicle", VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, 22, 0) })
			tank.Model.PrimaryPart.Anchored = true
			expect(#world.anchoredWrites(tank.Model)).toBe(0)
			expect(#world.vehicleLogOf("Anchored")).toBe(0)
		end)

		t.test("함선마다 따로 기록한다", function()
			local world = newWorld()
			local first = world.addShip({ Driver = false })
			local second = world.addShip({ Driver = false, Position = Vector3.new(1000, 17, 500) })
			local before = #world.anchoredWrites(first.Model)
			second.Model.PrimaryPart.Anchored = true
			expect(#world.anchoredWrites(first.Model)).toBe(before)
			expect(world.anchoredWrites(second.Model)[#world.anchoredWrites(second.Model)].Value).toBe(true)
		end)
	end)
end
