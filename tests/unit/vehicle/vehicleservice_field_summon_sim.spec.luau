--!nonstrict
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect
	local origin = Vector3.new(440, 23, -580)

	local function setup(id, faction)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService", "FarmService" },
			farm = true,
			config = {
				Vehicle = function(cfg)
					cfg.Summon.Cooldown = 0
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.setFarmGround(20)
		local player = world.addPlayer("Player")
		local model = world.addHuman(player, { faction = faction or "Military", position = origin })
		world.unlock(player, id)
		return world, player, model
	end

	local function field(world, player, id)
		return { world.Services.VehicleService.summon(player, id, true) }
	end

	t.test("현장 리모트는 군 전차를 시선 앞에 소환하고 실제 비용을 뺀다", function()
		local id = "Mil_Tank_T1"
		local world, player = setup(id)
		local before = world.getSummonPoints(player)
		expect({ world.invoke(player, "Vehicle.Summon", id, "Nearby") }).toEqual({ true, "Ok" })
		local car = world.Services.VehicleService.getOwnedVehicles(player)[1]
		expect(car:GetPivot().Position.Z).toBeLessThan(origin.Z)
		expect(before - world.getSummonPoints(player)).toBe(math.floor(world.Config.Shop.Prices[id] * 0.05 + 0.5))
		expect(field(world, player, id)).toEqual({ true, "Ok" })
		expect(world.isDestroyed(car)).toBe(true)
	end)

	t.test("민간 차량은 물·경사에서 거절하고 평평한 곳에서 성공한다", function()
		local id = "Civ_Vehicle_1"
		local world, player = setup(id, "Civilian")
		world.setFarmGround({ Y = 20, Material = "Water" })
		expect(field(world, player, id)).toEqual({ false, "Water" })
		world.setFarmGround({ Y = 20, Normal = Vector3.new(0.8, 0.6, 0) })
		expect(field(world, player, id)).toEqual({ false, "Steep" })
		world.setFarmGround(20)
		expect(field(world, player, id)).toEqual({ true, "Ok" })
	end)

	t.test(
		"헬기 차체 위쪽을 막으면 거절하며 앞쪽에 활주로가 없어도 뜰 공간이면 소환된다",
		function()
			local id = "Mil_Heli_T1"
			local world, player = setup(id)
			local roof = world.addPart(Vector3.new(origin.X, 40, origin.Z - 18), Vector3.new(120, 2, 95), "Roof")
			roof.CanCollide = true
			expect(field(world, player, id)).toEqual({ false, "NoAirClearance" })
			roof:Destroy()
			expect(field(world, player, id)).toEqual({ true, "Ok" })
		end
	)

	t.test(
		"고정익의 기체 앞 이륙로가 짧으면 비용 없이 거절하고, 충분하면 소환한다",
		function()
			local id = "Mil_Fighter_T1"
			local world, player = setup(id)
			local before = world.getSummonPoints(player)
			local wall = world.addPart(Vector3.new(origin.X, 30, origin.Z - 100), Vector3.new(120, 20, 2), "Wall")
			wall.CanCollide = true
			expect(field(world, player, id)).toEqual({ false, "ShortRunway" })
			expect(world.getSummonPoints(player)).toBe(before)
			wall:Destroy()
			expect(field(world, player, id)).toEqual({ true, "Ok" })
		end
	)

	t.test("활주로의 장축을 따라 기체를 놓는다", function()
		local id = "Mil_PatrolPlane_T1"
		local world, player = setup(id)
		world.fakes.MapService.setBases({
			{
				Id = "Air",
				SummonPads = {},
				Structures = {
					{ Kind = "Runway", Center = { x = origin.X, z = origin.Z }, Size = { w = 600, d = 60 }, Yaw = 0 },
				},
			},
		})
		expect(field(world, player, id)).toEqual({ true, "Ok" })
		local plane = world.Services.VehicleService.getOwnedVehicles(player)[1]
		expect(math.abs(plane.PrimaryPart.CFrame.LookVector.X)).toBeNear(1, 1e-6)
		expect(plane:GetPivot().Position.Z).toBeNear(origin.Z, 1e-6)
	end)

	t.test("함선은 항행 가능한 가장 가까운 빈 셀을 쓰고 수역이 없으면 거절한다", function()
		local id = "Mil_Destroyer_T1"
		local world, player = setup(id)
		local map = world.fakes.MapService
		local plan = table.clone(map.plan)
		expect(field(world, player, id)).toEqual({ false, "NoNavigableWater" })
		plan.Terrain = {
			Water = {
				OriginX = origin.X - 300,
				OriginZ = origin.Z - 300,
				CellSize = 20,
				Cols = 30,
				Rows = 30,
				Class = string.rep(string.char(1), 900),
				Bed = string.rep(string.char(200), 900),
				BedStep = 0.5,
			},
		}
		map.plan = plan
		expect(field(world, player, id)).toEqual({ true, "Ok" })
		local ship = world.Services.VehicleService.getOwnedVehicles(player)[1]
		local at = ship:GetPivot().Position
		expect(at.X).toBe(origin.X - 10)
		expect(at.Z).toBe(origin.Z - 10)
	end)
end
