--!nonstrict
-- 맵 기본 차량(DefaultVehicles + VehicleService) 시뮬레이션 스펙(실제 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6a.md §3.6 "기본 차량".
-- 사양 문장: "차량은 도시와 마을에 기본 스폰된다." / "맵에 기본 스폰된 차량은 소환 규칙과 무관하다." — MapService.Ready 뒤 계획의 차량 점에서 MaxVehicles 대를 두 모델이 번갈아 만들고(배치마다 양보),
--   방치되면 제자리로 되돌려 수리하고(가까우면 그대로), 파괴되면 RespawnSeconds 뒤 같은 자리에 새로 만든다. 순수 상태 기계(타이머 경계)는 vehiclerules_misc.spec.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	-- start = false 면 world.start() 를 부르지 않는다(맵 준비 시점을 시험이 정한다)
	local function newWorld(vehicleMutate, o)
		o = o or {}
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
			vehicle = o.vehicle or true,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = o.skip == true
				end,
				Vehicle = vehicleMutate,
			},
		})
		expect(world.init()).toBeNil()
		if o.mapReady == false then
			world.fakes.MapService.ready = false
		end
		if o.start ~= false then
			world.start()
		end
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function atPoint(vehicle, point)
		local position = vehicle:GetPivot().Position
		return math.abs(position.X - point.x) < 1e-6 and math.abs(position.Z - point.z) < 1e-6
	end

	local function findAt(world, point)
		for _, vehicle in world.vehicles() do
			if atPoint(vehicle, point) then
				return vehicle
			end
		end
		return nil
	end

	local function plan(world)
		return world.fakes.MapService.getPlan()
	end

	t.describe("스폰", function()
		t.test(
			"MapService 가 준비된 뒤 계획의 차량 점마다 두 모델이 번갈아 만들어지고 소유자가 없다",
			function()
				local world = newWorld()
				local points = plan(world).Spawn.Vehicles
				expect(#points).toBe(6)
				expect(#world.vehicles()).toBe(#points)
				local groundY = world.fakes.MapService.getGroundY()
				local models = world.cfg.Default.Models
				local seen = {}
				for index, point in points do
					local vehicle = findAt(world, point)
					expect(vehicle).never.toBeNil()
					expect(vehicle:GetAttribute("VehicleId")).toBe(models[(index - 1) % #models + 1]) -- 번갈아
					seen[vehicle:GetAttribute("VehicleId")] = true
					expect(vehicle:GetAttribute("VehicleDefault")).toBe(true)
					expect(vehicle:GetAttribute("OwnerUserId")).toBeNil()
					expect(world.Vehicle.getOwner(vehicle)).toBeNil()
					expect(world.Vehicle.getVehicleInfo(vehicle).Default).toBe(true)
					expect(world.CollectionService:HasTag(vehicle, "Vehicle")).toBe(true)
					expect(vehicle.Parent.Name).toBe("Vehicles")
					-- 높이 = 지면(도로면이면 + 도로 윗면 오프셋) + HomeLift + 바닥 오프셋(몸체 반 높이)
					local spec = world.load("Shared/Assets/Vehicles")[vehicle:GetAttribute("VehicleId")]
					local surface = if point.Surface == "Road" then world.Config.MapBuild.Parts.RoadTopOffset else 0
					local expectedY = groundY + surface + world.cfg.Default.HomeLift + spec.Size[2] / 2
					expect(vehicle:GetPivot().Position.Y).toBeNear(expectedY, 1e-6)
					local expectedLook = CFrame.Angles(0, math.rad(point.Yaw), 0).LookVector
					local look = vehicle:GetPivot().LookVector
					expect(look.X).toBeNear(expectedLook.X, 1e-6)
					expect(look.Z).toBeNear(expectedLook.Z, 1e-6)
				end
				expect(seen.Civ_Vehicle_1).toBe(true)
				expect(seen.Civ_Vehicle_2).toBe(true)
				expect(world.Vehicle.getCounters().Defaults).toBe(6)
				expect(world.Vehicle.getCounters().Live).toBe(6)
				expect(world.Vehicle.getCounters().Summons).toBe(0) -- 소환이 아니다
			end
		)

		-- D-377 2단계 높이 지형: 도시·마을은 높이가 다른 평탄지다(도시 40~88, 마을 입구 도로 높이를 따른다). 기본 차량은 점 자리의 지면 높이에서 생겨야 한다(평지 GroundY 면 땅속에 묻힌다).
		t.test("높이 지형: 차량 점의 지면 높이(점마다 다르다) 위에 만들어진다", function()
			local world = newWorld(nil, { start = false })
			local points = plan(world).Spawn.Vehicles
			local function heightOf(x, z)
				return 40 + (x % 7) * 6 + (z % 5) * 4 -- 점마다 다른 지면 높이
			end
			world.fakes.MapService.setHeightField(heightOf)
			world.start()
			expect(#world.vehicles()).toBe(#points)
			local groundY = world.fakes.MapService.getGroundY()
			local distinct = {}
			for _, point in points do
				local vehicle = findAt(world, point)
				expect(vehicle).never.toBeNil()
				local spec = world.load("Shared/Assets/Vehicles")[vehicle:GetAttribute("VehicleId")]
				local surface = if point.Surface == "Road" then world.Config.MapBuild.Parts.RoadTopOffset else 0
				local expectedY = groundY
					+ heightOf(point.x, point.z)
					+ surface
					+ world.cfg.Default.HomeLift
					+ spec.Size[2] / 2
				expect(vehicle:GetPivot().Position.Y).toBeNear(expectedY, 1e-6)
				distinct[heightOf(point.x, point.z)] = true
			end
			local kinds = 0
			for _ in distinct do
				kinds += 1
			end
			expect(kinds).toBeGreaterThan(1) -- 점마다 지면 높이가 달랐다(한 값이 아니다)
		end)

		t.test("MaxVehicles 가 점보다 적으면 점을 고르게 뽑는다(결정적)", function()
			local world = newWorld(function(section)
				section.Default.MaxVehicles = 3
			end)
			local points = plan(world).Spawn.Vehicles
			expect(#world.vehicles()).toBe(3)
			for _, index in { 1, 3, 5 } do -- floor((k - 1) × 6 / 3) + 1
				expect(findAt(world, points[index])).never.toBeNil()
			end
			expect(findAt(world, points[2])).toBeNil()
		end)

		t.test(
			"배치(SpawnBatch)마다 양보한다: 한 번에 다 만들지 않고 시간이 흐르며 이어서 만든다",
			function()
				local world = newWorld(function(section)
					section.Default.SpawnBatch = 2
				end)
				expect(#world.vehicles()).toBe(2)
				world.step(world.stepSize)
				expect(#world.vehicles()).toBe(4)
				world.step(world.stepSize)
				expect(#world.vehicles()).toBe(6)
				world.step(world.stepSize * 4)
				expect(#world.vehicles()).toBe(6)
			end
		)

		t.test(
			"한 번만 스폰한다(멱등): Ready 를 다시 쏘거나 Start 를 다시 불러도 늘지 않는다",
			function()
				local world = newWorld()
				world.fakes.MapService.setReady(true)
				world.Vehicle.Start(world.ctx)
				world.step(1)
				expect(#world.vehicles()).toBe(6)
			end
		)

		t.test(
			"맵이 준비되기 전에는 만들지 않고, Ready(true) 에서 만든다(Ready(false) 는 무시)",
			function()
				local world = newWorld(nil, { mapReady = false })
				expect(#world.vehicles()).toBe(0)
				world.fakes.MapService.Ready:Fire(false)
				world.step(1)
				expect(#world.vehicles()).toBe(0)
				world.fakes.MapService.setReady(true)
				world.step(1)
				expect(#world.vehicles()).toBe(6)
			end
		)

		t.test(
			"Default.Enabled = false 이거나 Debug.Vehicle.SkipDefaultVehicles 이면 만들지 않는다",
			function()
				local disabled = newWorld(function(section)
					section.Default.Enabled = false
				end)
				expect(#disabled.vehicles()).toBe(0)
				expect(disabled.Vehicle.getPartEstimate().DefaultVehicles).toBe(0)
				local skipped = newWorld(nil, { skip = true })
				expect(#skipped.vehicles()).toBe(0)
				expect(skipped.Vehicle.getPartEstimate().Total).toBe(0)
			end
		)

		t.test(
			"소환 규칙과 무관: 기본 차량은 getOwnedVehicles 에 없고 퇴장·진영 정리에도 남는다",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				world.addHuman(player, { faction = "Military", position = Vector3.new(100, 21, 120) })
				expect(#world.Vehicle.getOwnedVehicles(player)).toBe(0)
				world.removePlayer(player)
				expect(#world.vehicles()).toBe(6)
			end
		)
	end)

	t.describe("방치 → 제자리 복귀·수리", function()
		-- 6 대 중 첫 기본 차량을 pointIndex 번째 점 기준 offset 만큼 밀어 놓는다(복귀 거리 이상)
		local function displaced(world, offset)
			local point = plan(world).Spawn.Vehicles[1]
			local vehicle = findAt(world, point)
			local home = vehicle:GetPivot()
			vehicle:PivotTo(home + Vector3.new(offset, 0, 0))
			for _, part in vehicle:GetDescendants() do
				if part.ClassName == "Part" then
					part.AssemblyLinearVelocity = Vector3.new(0, 0, 30)
				end
			end
			world.Vehicle.damage(vehicle, 100, { Kind = "Environment" })
			return vehicle, home
		end

		t.test(
			"빈 채로 AbandonSeconds 가 지나고 제자리에서 ReturnMinDistance 이상 떨어져 있으면 제자리 복귀·속도 0·내구도 최대",
			function()
				local world = newWorld()
				local vehicle, home = displaced(world, world.cfg.Default.ReturnMinDistance + 20)
				local max = vehicle:GetAttribute("VehicleMaxHealth")
				world.step(world.cfg.Default.AbandonSeconds - 10, 1)
				expect(vehicle:GetPivot().Position.X).never.toBeNear(home.Position.X, 1)
				world.step(30, 1)
				expect(vehicle:GetPivot().Position.X).toBeNear(home.Position.X, 1e-6)
				expect(vehicle:GetAttribute("VehicleHealth")).toBe(max)
				expect(vehicle.PrimaryPart.AssemblyLinearVelocity.Z).toBe(0)
				expect(world.isDestroyed(vehicle)).toBe(false)
			end
		)

		t.test("제자리에서 가까우면(ReturnMinDistance 미만) 그대로 둔다", function()
			local world = newWorld()
			local vehicle, home = displaced(world, world.cfg.Default.ReturnMinDistance - 10)
			local moved = vehicle:GetPivot().Position.X
			world.step(world.cfg.Default.AbandonSeconds * 3, 1)
			expect(vehicle:GetPivot().Position.X).toBeNear(moved, 1e-6)
			expect(moved).never.toBeNear(home.Position.X, 1)
			expect(vehicle:GetAttribute("VehicleHealth")).toBeLessThan(vehicle:GetAttribute("VehicleMaxHealth")) -- 수리도 안 한다
		end)

		t.test(
			"누가 타 있는 동안은 방치가 아니고, 내린 뒤 다시 AbandonSeconds 를 센다",
			function()
				local world = newWorld()
				local vehicle, home = displaced(world, world.cfg.Default.ReturnMinDistance + 20)
				local player = world.addPlayer("Rider")
				world.addHuman(player, { faction = "Military", position = vehicle.SeatDriver.Position })
				world.triggerSeat(player, vehicle:FindFirstChild("SeatDriver"))
				expect(world.seatOf(player)).never.toBeNil()
				world.step(world.cfg.Default.AbandonSeconds * 2, 1)
				expect(vehicle:GetPivot().Position.X).never.toBeNear(home.Position.X, 1) -- 타 있는 동안은 안 돌아간다
				world.leaveSeat(player)
				world.step(world.cfg.Default.AbandonSeconds - 20, 1)
				expect(vehicle:GetPivot().Position.X).never.toBeNear(home.Position.X, 1) -- 내린 뒤 아직 시간이 덜 됐다
				world.step(40, 1)
				expect(vehicle:GetPivot().Position.X).toBeNear(home.Position.X, 1e-6)
			end
		)
	end)

	t.describe("파괴 → 리스폰", function()
		t.test(
			"파괴되면 잔해는 WreckSeconds 뒤 사라지고 RespawnSeconds 뒤(파괴 순간부터) 같은 점에 새 차량이 생긴다",
			function()
				local world = newWorld()
				local point = plan(world).Spawn.Vehicles[2]
				local old = findAt(world, point)
				local modelId = old:GetAttribute("VehicleId")
				world.Vehicle.damage(old, 1e9, { Kind = "Heavy", AttackerFaction = "Monster" })
				world.step(world.cfg.Destroy.WreckSeconds, 1)
				expect(world.isDestroyed(old)).toBe(true)
				expect(#world.vehicles()).toBe(5)
				world.step(world.cfg.Default.RespawnSeconds - world.cfg.Destroy.WreckSeconds - 10, 1)
				expect(findAt(world, point)).toBeNil() -- 아직 새 차량 없음
				world.step(20, 1)
				local fresh = findAt(world, point)
				expect(fresh).never.toBeNil()
				expect(fresh).never.toBe(old)
				expect(fresh:GetAttribute("VehicleId")).toBe(modelId)
				expect(fresh:GetAttribute("VehicleHealth")).toBe(fresh:GetAttribute("VehicleMaxHealth"))
				expect(fresh:GetAttribute("VehicleDefault")).toBe(true)
				expect(#world.vehicles()).toBe(6)
				expect(world.Vehicle.getCounters().Defaults).toBe(6)
			end
		)

		t.test(
			"다른 이유로 사라진 기본 차량(Despawned Server)도 같은 방식으로 다시 생긴다",
			function()
				local world = newWorld()
				local point = plan(world).Spawn.Vehicles[3]
				local old = findAt(world, point)
				expect(world.Vehicle.despawn(old, "Server")).toBe(true)
				expect(#world.vehicles()).toBe(5)
				world.step(world.cfg.Default.RespawnSeconds + world.cfg.Default.CheckInterval * 2, 1)
				expect(#world.vehicles()).toBe(6)
				expect(findAt(world, point)).never.toBeNil()
			end
		)

		t.test("생성이 실패해도(에셋 오류) 오류 없이 다음 주기에 다시 시도한다", function()
			local world = newWorld()
			local point = plan(world).Spawn.Vehicles[4]
			local old = findAt(world, point)
			world.Vehicle.damage(old, 1e9, { Kind = "Heavy", AttackerFaction = "Monster" })
			world.failVehicleCreate(true)
			world.step(world.cfg.Default.RespawnSeconds + 10, 1)
			expect(#world.taskErrors).toBe(0)
			expect(findAt(world, point)).toBeNil()
			world.failVehicleCreate(nil)
			world.step(world.cfg.Default.RespawnSeconds + 10, 1)
			expect(findAt(world, point)).never.toBeNil()
		end)
	end)

	t.describe("예산 보고와 수명주기", function()
		t.test("getPartEstimate: 기본 차량 수 × 가장 큰 모델의 파트 수(13단계 예산)", function()
			local world = newWorld()
			local rules = world.load("Shared/Logic/VehicleRules")
			local assets = world.load("Shared/Assets/Vehicles")
			local per = 0
			for _, id in world.cfg.Default.Models do
				per = math.max(per, rules.partCount(assets[id]))
			end
			local estimate = world.Vehicle.getPartEstimate()
			expect(estimate.DefaultVehicles).toBe(6)
			expect(estimate.PartsPerDefaultVehicle).toBe(per)
			expect(estimate.Total).toBe(6 * per)
			expect(estimate.Total).toBeLessThanOrEqual(world.cfg.Budget.MaxDefaultVehicleParts)
			-- 스폰 전(맵 준비 전)에는 계획의 점 수와 MaxVehicles 중 작은 값으로 추정한다
			local early = newWorld(nil, { mapReady = false })
			expect(early.Vehicle.getPartEstimate().DefaultVehicles).toBe(6)
		end)

		t.test("Heartbeat 연결은 서비스당 하나(Init 재호출에도 겹치지 않는다)", function()
			local world = newWorld()
			local before = world.RunService.Heartbeat:Count()
			world.Services.VehicleService.Init(world.ctx)
			expect(world.RunService.Heartbeat:Count()).toBe(before)
			local without = ServiceWorld.new({
				services = { "FactionService", "RelationService", "CombatService" },
				vehicle = true,
			})
			expect(without.init()).toBeNil()
			expect(before - without.RunService.Heartbeat:Count()).toBe(1)
			world.step(world.cfg.Default.CheckInterval * 2, 1)
			expect(#world.vehicles()).toBe(6)
		end)
	end)

	t.test(
		"가짜 세계의 점 목록을 바꾸면 그대로 따른다(점이 없으면 기본 차량 없음)",
		function()
			local world = newWorld(nil, { mapReady = false })
			world.fakes.MapService.setVehicleSpawns({ VehicleWorld.vehiclePoint("V:X", 7, 8, 0, "Land") })
			world.fakes.MapService.setReady(true)
			world.step(1)
			expect(#world.vehicles()).toBe(1)
			expect(findAt(world, { x = 7, z = 8 })).never.toBeNil()
		end
	)
end
