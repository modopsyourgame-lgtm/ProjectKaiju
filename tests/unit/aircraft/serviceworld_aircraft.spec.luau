--!nonstrict
-- 시험 지원 ServiceWorld 의 6단계(6c) 확장 스펙: opts.aircraft(6b·6a·5b·5a·4 부품 자동 켜기·기본 동작 불변)·공군기지 Air 패드 플랜(진짜 VehicleService 소환 경로)·조종사·운전자가 앉은 항공기·
-- 속도·위치 주입(쓰기 기록에 안 남음)·점검 시계(stepAircraft)·충돌 주입·정상 비행 흉내·지면 높이.
-- 항공 서버 시뮬레이션 스펙(vehicleservice_air_*·vehicleweaponservice_air_sim·air_flow_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-6c.md §9.1. 세계와 무관한 부분은 aircraftworld.spec, 클라이언트는 clientworld_aircraft.spec.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local AircraftWorld = require("../../support/AircraftWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local FIGHTER = "Mil_Fighter_T1"
	local HELI = "Mil_Heli_T1"

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(extra)
		local opts = { services = SERVICES, aircraft = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	-- 플랜에서 종류별 패드 중심 목록({ x, z })
	local function padCenters(world, kind)
		local out = {}
		for _, base in world.fakes.MapService.plan.Bases do
			for _, pad in base.SummonPads do
				if pad.Kind == kind then
					table.insert(out, { x = pad.Center.x, z = pad.Center.z })
				end
			end
		end
		return out
	end

	local function onSomePad(position, centers)
		for _, center in centers do
			if math.abs(position.X - center.x) < 1e-6 and math.abs(position.Z - center.z) < 1e-6 then
				return true
			end
		end
		return false
	end

	t.describe("opts.aircraft 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("6c 도우미가 없다", function()
			for _, opts in
				{ { services = {} }, { services = {}, vehicle = true }, { services = {}, projectile = true } }
			do
				local world = ServiceWorld.new(opts)
				for _, key in
					{
						"addAirPilot",
						"addAircraft",
						"setAircraftGroundY",
						"moveVehicle",
						"stepAircraft",
						"crashAircraft",
						"flyAircraft",
						"aircraftOpts",
					}
				do
					expect(world[key]).toBeNil()
				end
			end
		end)

		t.test(
			"6a·6b 의 기본 기지 계획은 그대로다(켜도 직접 projectile 을 주면 건드리지 않는다)",
			function()
				local world = newWorld({ aircraft = false, projectile = true })
				expect(world.fakes.MapService.plan.Bases[1].Id).toBe("BaseA")
				local direct = newWorld({ projectile = true }) -- aircraft = true + projectile 직접
				expect(direct.fakes.MapService.plan.Bases[1].Id).toBe("BaseA")
				expect(direct.stepAircraft).toBeType("function")
			end
		)
	end)

	t.describe("opts.aircraft 옵션 해석", function()
		t.test("6b·6a·5b·5a·4단계 부품을 같이 켜고 기본 기지는 공군기지 플랜이다", function()
			local world = newWorld()
			expect(world.addGround).toBeType("function") -- 6b
			expect(world.summonVehicle).toBeType("function") -- 6a
			expect(world.addHuman).toBeType("function") -- 5b
			expect(world.projectileOpts).never.toBeNil()
			expect(world.aircraftOpts).never.toBeNil()
			local bases = world.fakes.MapService.plan.Bases
			expect(bases[1].Id).toBe("GroundBase")
			expect(bases[2].Id).toBe("AirBase")
			expect(#padCenters(world, "Air")).toBe(4)
		end)

		t.test("opts.projectile = false 와는 함께 못 쓴다", function()
			expect(function()
				ServiceWorld.new({ aircraft = true, projectile = false })
			end).toThrow("opts.projectile = false")
		end)

		t.test("aircraft.vehicle.bases 로 기지를 바꿀 수 있다", function()
			local world = newWorld({ aircraft = { vehicle = { bases = { AircraftWorld.groundBase() } } } })
			expect(#world.fakes.MapService.plan.Bases).toBe(1)
			expect(#padCenters(world, "Air")).toBe(0)
		end)

		t.test("기본 차량 스폰은 건너뛴다(6b 와 같다)", function()
			local world = newWorld()
			expect(#world.vehicles()).toBe(0)
		end)
	end)

	t.describe("조종사와 소환(진짜 VehicleService 경로)", function()
		t.test(
			"addAirPilot: 공군기지 가운데에 선 군인이고 전투기·헬기가 해금돼 있다",
			function()
				local world = newWorld()
				local player, model = world.addAirPilot("P")
				expect(player.Name).toBe("P")
				expect(player:GetAttribute("Faction")).toBe("Military")
				near(model:GetPivot().Position, AircraftWorld.AIR_STAND.x, 21, AircraftWorld.AIR_STAND.z)
				expect(world.Services.ShopService.isUnlocked(player, FIGHTER)).toBe(true)
				expect(world.Services.ShopService.isUnlocked(player, HELI)).toBe(true)
				expect(world.Services.ShopService.isUnlocked(player, "Mil_Tank_T1")).toBe(false)
			end
		)

		t.test("addAirPilot 옵션: 해금 끄기·목록·위치·진영", function()
			local world = newWorld()
			local none = world.addAirPilot("N", { unlock = false })
			expect(world.Services.ShopService.isUnlocked(none, FIGHTER)).toBe(false)
			local tank = world.addAirPilot("T", { unlock = { "Mil_Tank_T1" }, position = Vector3.new(3, 30, 4) })
			expect(world.Services.ShopService.isUnlocked(tank, "Mil_Tank_T1")).toBe(true)
			expect(world.Services.ShopService.isUnlocked(tank, FIGHTER)).toBe(false)
			near(tank.Character:GetPivot().Position, 3, 30, 4)
			local civilian = world.addAirPilot("C", { faction = "Civilian", unlock = false })
			expect(civilian:GetAttribute("Faction")).toBe("Civilian")
		end)

		t.test("공군기지에서 항공기를 소환하면 Air 패드 위에 생긴다(Tag.Vehicle)", function()
			local world = newWorld()
			local player = world.addAirPilot("P")
			expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ true, "Ok" })
			local vehicles = world.vehicles()
			expect(#vehicles).toBe(1)
			expect(vehicles[1]:GetAttribute("VehicleId")).toBe(FIGHTER)
			expect(onSomePad(vehicles[1]:GetPivot().Position, padCenters(world, "Air"))).toBe(true)
		end)

		t.test("지상 기지에서는 NoPad 이고, 공군기지에서 전차는 지상 패드를 쓴다", function()
			local world = newWorld()
			local grounded = world.addAirPilot("G", {
				position = Vector3.new(AircraftWorld.GROUND_STAND.x, 21, AircraftWorld.GROUND_STAND.z),
			})
			expect({ world.summonVehicle(grounded, FIGHTER) }).toEqual({ false, "NoPad" })
			expect(#world.vehicles()).toBe(0)
			local pilot = world.addAirPilot("P", { unlock = { "Mil_Tank_T1" } })
			expect({ world.summonVehicle(pilot, "Mil_Tank_T1") }).toEqual({ true, "Ok" })
			expect(onSomePad(world.vehicles()[1]:GetPivot().Position, padCenters(world, "Ground"))).toBe(true)
		end)
	end)

	t.describe("운전자가 앉은 항공기(addAircraft)", function()
		t.test("기본은 전투기이고 운전석에 앉은 군인이 운전자다(Attr VehicleDriver)", function()
			local world = newWorld()
			local jet = world.addAircraft()
			expect(jet.Kind).toBe("Seated")
			expect(jet.Vehicle:GetAttribute("VehicleId")).toBe(FIGHTER)
			expect(jet.Seated).toBe(true)
			expect(world.seatOf(jet.Player).Name).toBe("SeatDriver")
			expect(jet.Vehicle:GetAttribute("VehicleDriver")).toBe(jet.Player.UserId)
			near(jet.Vehicle:GetPivot().Position, 0, 20 + 100, 0) -- 기본 높이 = 지면 + 100
		end)

		t.test("차량 ID·위치·방향·체력을 정할 수 있다(헬기)", function()
			local world = newWorld()
			local heli = world.addAircraft({
				VehicleId = HELI,
				Position = Vector3.new(10, 200, -30),
				Yaw = 90,
				VehicleHealth = 300,
			})
			expect(heli.Vehicle:GetAttribute("VehicleId")).toBe(HELI)
			near(heli.Vehicle:GetPivot().Position, 10, 200, -30)
			expect(heli.vehicleHealth()).toBe(300)
			-- Yaw 90: 앞(-Z)이 -X 를 향한다
			near(heli.Vehicle:GetPivot().LookVector, -1, 0, 0)
		end)

		t.test("Driver = false 면 운전자 없는 차량만 만든다", function()
			local world = newWorld()
			local empty = world.addAircraft({ Driver = false, Position = Vector3.new(0, 150, 0) })
			expect(empty.Kind).toBe("Vehicle")
			expect(empty.Model:GetAttribute("VehicleId")).toBe(FIGHTER)
			expect(empty.Model:GetAttribute("VehicleDriver")).toBeNil()
			near(empty.Model:GetPivot().Position, 0, 150, 0)
			expect(empty.alive()).toBe(true)
		end)
	end)

	t.describe("속도·위치 주입은 쓰기 기록에 남지 않는다", function()
		t.test(
			"setVelocity·moveVehicle·crashAircraft 는 world.rootWrites 에 안 남고 값은 읽힌다",
			function()
				local world = newWorld()
				local jet = world.addAircraft({ Position = Vector3.new(0, 120, 0) })
				world.clearRootWrites(jet.Vehicle)
				world.setVelocity(jet.Vehicle, Vector3.new(0, 0, -150))
				near(jet.Vehicle.PrimaryPart.AssemblyLinearVelocity, 0, 0, -150)
				local at = world.moveVehicle(jet.Vehicle, Vector3.new(5, 130, -40))
				near(at, 5, 130, -40)
				near(jet.Vehicle:GetPivot().Position, 5, 130, -40)
				near(jet.Vehicle.PrimaryPart.Position, 5, 130, -40)
				world.crashAircraft(jet.Vehicle)
				near(jet.Vehicle.PrimaryPart.AssemblyLinearVelocity, 0, 0, 0)
				expect(#world.rootWrites(jet.Vehicle)).toBe(0)
			end
		)

		t.test("날개 같은 다른 파트도 같은 변위로 따라온다", function()
			local world = newWorld()
			local jet = world.addAircraft({ Position = Vector3.new(0, 120, 0) })
			local wing = jet.Vehicle:FindFirstChild("Wing")
			local before = wing.Position - jet.Vehicle.PrimaryPart.Position
			world.moveVehicle(jet.Vehicle, Vector3.new(50, 200, 60))
			local after = wing.Position - jet.Vehicle.PrimaryPart.Position
			near(after, before.X, before.Y, before.Z)
		end)

		t.test("crashAircraft 는 속도와 위치를 줄 수 있다", function()
			local world = newWorld()
			local jet = world.addAircraft({ Position = Vector3.new(0, 120, 0) })
			world.crashAircraft(jet.Vehicle, { velocity = Vector3.new(0, 30, 0), position = Vector3.new(0, 21, 0) })
			near(jet.Vehicle.PrimaryPart.AssemblyLinearVelocity, 0, 30, 0)
			near(jet.Vehicle:GetPivot().Position, 0, 21, 0)
		end)
	end)

	t.describe("점검 시계(stepAircraft)와 정상 비행 흉내(flyAircraft)", function()
		local function heartbeats(world)
			local log = {}
			world.RunService.Heartbeat:Connect(function(dt)
				table.insert(log, { Dt = dt, Time = world.serverTime })
			end)
			return log
		end

		t.test("기본은 점검 간격(CheckInterval)만큼, Heartbeat 한 번이다", function()
			local world = newWorld()
			local log = heartbeats(world)
			local interval = world.Config.Aircraft.Check.CheckInterval
			local start = world.serverTime
			world.stepAircraft()
			expect(#log).toBe(1)
			expect(log[1].Dt).toBeNear(interval, 1e-9)
			expect(world.serverTime - start).toBeNear(interval, 1e-9)
		end)

		t.test("초를 주면 점검 간격 걸음으로 흐르고 나머지는 마지막 걸음이다", function()
			local world = newWorld()
			local log = heartbeats(world)
			local interval = world.Config.Aircraft.Check.CheckInterval
			world.stepAircraft(interval * 4)
			expect(#log).toBe(4)
			world.stepAircraft(interval * 1.5)
			expect(#log).toBe(6)
			expect(log[6].Dt).toBeNear(interval * 0.5, 1e-9)
			world.stepAircraft(0)
			expect(#log).toBe(6)
		end)

		t.test("잘못된 시간은 오류다", function()
			local world = newWorld()
			for _, bad in { -1, 0 / 0, math.huge, "1" } do
				expect(function()
					world.stepAircraft(bad)
				end).toThrow("시간")
			end
		end)

		t.test(
			"flyAircraft: 표본마다 위치가 속도 × 간격만큼 가고 속도가 놓인 채 한 틱이 돈다",
			function()
				local world = newWorld()
				local jet = world.addAircraft({ Position = Vector3.new(0, 120, 0) })
				local interval = world.Config.Aircraft.Check.CheckInterval
				local velocity = Vector3.new(0, 0, -100)
				local samples = {}
				world.RunService.Heartbeat:Connect(function()
					table.insert(samples, {
						Position = jet.Vehicle.PrimaryPart.Position,
						Velocity = jet.Vehicle.PrimaryPart.AssemblyLinearVelocity,
					})
				end)
				local finish = world.flyAircraft(jet.Vehicle, velocity, interval * 3)
				expect(#samples).toBe(3)
				for index, sample in samples do
					near(sample.Position, 0, 120, -100 * interval * index)
					near(sample.Velocity, 0, 0, -100)
				end
				near(finish, 0, 120, -100 * interval * 3)
				expect(#world.rootWrites(jet.Vehicle, "AssemblyLinearVelocity")).toBe(0)
			end
		)

		t.test("flyAircraft 는 간격으로 나누어떨어지지 않는 시간도 끝까지 간다", function()
			local world = newWorld()
			local jet = world.addAircraft({ Position = Vector3.new(0, 120, 0) })
			local finish = world.flyAircraft(jet.Vehicle, Vector3.new(80, 0, 0), 0.6)
			near(finish, 48, 120, 0)
			expect(function()
				world.flyAircraft(jet.Vehicle, Vector3.zero, -1)
			end).toThrow("시간")
		end)
	end)

	t.describe("지면 높이(setAircraftGroundY)", function()
		t.test("가짜 MapService.getGroundY 가 새 값을 돌려주고 수면도 같이 내려간다", function()
			local world = newWorld()
			local map = world.fakes.MapService
			expect(map.getGroundY()).toBe(20)
			world.setAircraftGroundY(100)
			expect(map.getGroundY()).toBe(100)
			expect(map.getWaterY()).toBe(100 - world.Config.Map.WaterDrop)
			expect(function()
				world.setAircraftGroundY(0 / 0)
			end).toThrow("유한")
		end)

		t.test("addAirPilot 기본 위치와 addAircraft 기본 높이가 새 지면 높이를 따른다", function()
			local world = newWorld()
			world.setAircraftGroundY(50)
			local _, model = world.addAirPilot("P")
			near(model:GetPivot().Position, AircraftWorld.AIR_STAND.x, 51, AircraftWorld.AIR_STAND.z)
			near(world.addAircraft().Vehicle:GetPivot().Position, 0, 150, 0)
		end)
	end)
end
