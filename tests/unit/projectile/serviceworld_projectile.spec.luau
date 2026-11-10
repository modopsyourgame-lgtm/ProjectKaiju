--!nonstrict
-- 시험 지원 ServiceWorld 의 6단계(6b) 확장 스펙: opts.projectile(6a·5b·5a·4 부품 자동 켜기·기본 동작 불변)·회전을 아는 선분 Raycast·GetPartBoundsInRadius·폭발 대상 만들기·
-- 좌석 탑승자·차량 CFrame·발송 기록·고정 수열 Random·시계·리모트 도우미.
-- 투사체·차량 무기 서버 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로(그리고 실제 엔진과 어긋나지 않게) 도는지 확인한다.
-- (계약: docs/stages/stage-6b.md §9.1. 세계와 무관한 부분은 projectileworld.spec, 클라이언트는 clientworld_projectile.spec.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- 전투·차량 진짜 서비스까지 올린 세계(기본 차량 스폰은 건너뛴다)
	local function newWorld(extra)
		local opts = { services = SERVICES, projectile = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function cast(world, origin, direction, mutate)
		local params = world.newRaycastParams()
		if mutate ~= nil then
			mutate(params)
		end
		return world.workspace:Raycast(origin, direction, params)
	end

	local function wall(world, x, y, z, sx, sy, sz, name)
		local part = world.newInstance("Part", name or "Wall")
		part.Size = Vector3.new(sx, sy, sz)
		part.CFrame = CFrame.new(x, y, z)
		part.Anchored = true
		part.Parent = world.workspace
		return part
	end

	t.describe("opts.projectile 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("6b 도우미가 없고 가짜 Random 은 시드 결정적 그대로다", function()
			for _, opts in { { services = {} }, { services = {}, vehicle = true }, { services = {}, combat = true } } do
				local world = ServiceWorld.new(opts)
				for _, key in
					{
						"addGround",
						"addBlastTarget",
						"addDrivenVehicle",
						"boardVehicle",
						"stepFrames",
						"fireClientLog",
						"setRandomSequence",
						"fireVehicle",
						"raycastSegments",
						"randomHook",
						"projectileOpts",
					}
				do
					expect(world[key]).toBeNil()
				end
			end
			-- 6a·4단계 world.addTarget(파트 등록)은 그대로다
			local world = ServiceWorld.new({ services = {}, vehicle = true })
			local part = world.newInstance("Part", "P")
			expect(world.addTarget(part)).toBe(part)
			expect(part.Parent).toBe(world.workspace)
		end)

		t.test(
			"옵션을 안 켠 세계의 Random.new(시드)는 켠 세계의 기본(수열 없음)과 같은 값을 낸다",
			function()
				local plain = ServiceWorld.new({ services = {} })
				local world = ServiceWorld.new({ services = {}, projectile = true })
				local a = plain.runSource("return Random.new(7)")
				local b = world.runSource("return Random.new(7)")
				for _ = 1, 4 do
					expect(b:NextNumber()).toBe(a:NextNumber())
				end
				expect(a:NextInteger(1, 6)).toBe(b:NextInteger(1, 6))
				expect(a:NextNumber(10, 20)).toBe(b:NextNumber(10, 20))
			end
		)
	end)

	t.describe("opts.projectile 옵션 해석", function()
		t.test("6a 차량·5b·5a·4단계 부품을 같이 켠다", function()
			local world = ServiceWorld.new({ services = {}, projectile = true })
			expect(world.vehicleOpts).toBeType("table")
			expect(world.detectOpts).toBeType("table")
			expect(world.monsterOpts).toBeType("table")
			expect(world.raycastCalls).toBeType("table")
			expect(world.projectileOpts).toBeType("table")
			expect(world.scheduler).toBe(true)
			expect(world.workspace.GetPartBoundsInRadius).toBeType("function")
		end)

		t.test("opts.vehicle = false 와는 함께 못 쓴다", function()
			expect(function()
				ServiceWorld.new({ services = {}, projectile = true, vehicle = false })
			end).toThrow("opts.vehicle = false")
		end)

		t.test(
			"opts.vehicle 을 직접 주면 그것을 쓰고, projectile.vehicle 이면 그 표가 바탕이다",
			function()
				local direct = ServiceWorld.new({ services = {}, projectile = true, vehicle = { trackRoots = false } })
				expect(direct.vehicleOpts.trackRoots).toBe(false)
				local nested = ServiceWorld.new({ services = {}, projectile = { vehicle = { plan = false } } })
				expect(nested.vehicleOpts.plan).toBe(false)
			end
		)

		t.test(
			"기본 차량 스폰은 건너뛴다(skipDefaultVehicles = false 로 끄고, 원래 Debug 설정 함수도 불린다)",
			function()
				local skipped = ServiceWorld.new({ services = {}, projectile = true })
				expect(skipped.Config.Debug.Vehicle.SkipDefaultVehicles).toBe(true)
				local kept = ServiceWorld.new({ services = {}, projectile = { skipDefaultVehicles = false } })
				expect(kept.Config.Debug.Vehicle.SkipDefaultVehicles).toBe(false)
				local both = ServiceWorld.new({
					services = {},
					projectile = true,
					config = {
						Debug = function(section)
							section.Projectile.VerboseLog = true
						end,
					},
				})
				expect(both.Config.Debug.Projectile.VerboseLog).toBe(true)
				expect(both.Config.Debug.Vehicle.SkipDefaultVehicles).toBe(true)
			end
		)
	end)

	t.describe("선분 Raycast(workspace:Raycast)", function()
		t.test(
			"방향 벡터 전체가 선분이다: 닿으면 위치·거리·법선, 모자라면 nil, 호출은 선분으로 기록된다",
			function()
				local world = newWorld()
				local target = wall(world, 0, 5, -20, 10, 10, 2) -- 앞 면 z = -19
				local hit = cast(world, Vector3.new(0, 5, 0), Vector3.new(0, 0, -30))
				expect(hit.Instance).toBe(target)
				near(hit.Position, 0, 5, -19)
				expect(hit.Distance).toBeNear(19, 1e-9)
				near(hit.Normal, 0, 0, 1)
				expect(cast(world, Vector3.new(0, 5, 0), Vector3.new(0, 0, -18))).toBeNil()
				local segments = world.raycastSegments()
				expect(#segments).toBe(2)
				near(segments[1].From, 0, 5, 0)
				near(segments[1].To, 0, 5, -30)
				expect(segments[1].Length).toBeNear(30, 1e-9)
				expect(segments[1].Hit.Instance).toBe(target)
				expect(segments[2].Hit).toBeNil()
			end
		)

		t.test(
			"등록하지 않은 파트도 막고(workspace 아래 CanQuery 파트 전부), CanQuery = false 는 무시, 시작점이 안이면 안 맞는다",
			function()
				local world = newWorld()
				local blocker = wall(world, 0, 5, -10, 4, 4, 2, "Unregistered")
				expect(cast(world, Vector3.new(0, 5, 0), Vector3.new(0, 0, -30)).Instance).toBe(blocker)
				blocker.CanQuery = false
				expect(cast(world, Vector3.new(0, 5, 0), Vector3.new(0, 0, -30))).toBeNil()
				blocker.CanQuery = true
				expect(cast(world, Vector3.new(0, 5, -10), Vector3.new(0, 0, -30))).toBeNil() -- 시작점이 상자 안
			end
		)

		t.test("회전한 파트는 방향 있는 상자로 맞힌다", function()
			local world = newWorld()
			local beam = wall(world, 0, 5, -20, 2, 4, 10, "Beam") -- 축 정렬: x ±1, z -25~-15
			beam.CFrame = CFrame.new(0, 5, -20) * CFrame.Angles(0, math.rad(90), 0) -- 돌리면 x ±5, z -21~-19
			expect(cast(world, Vector3.new(4, 5, 0), Vector3.new(0, 0, -30)).Instance).toBe(beam)
			expect(cast(world, Vector3.new(0, 5, 0), Vector3.new(0, 0, -30)).Distance).toBeNear(19, 1e-9)
			expect(cast(world, Vector3.new(6, 5, 0), Vector3.new(0, 0, -30))).toBeNil()
		end)

		t.test("Exclude 는 후손까지 빼서 뒤의 것이 맞고, Include 는 목록만 맞힌다", function()
			local world = newWorld()
			local near1 = wall(world, 0, 5, -10, 4, 4, 2, "Near")
			local far1 = wall(world, 0, 5, -20, 4, 4, 2, "Far")
			local direction = Vector3.new(0, 0, -30)
			local origin = Vector3.new(0, 5, 0)
			expect(cast(world, origin, direction).Instance).toBe(near1)
			local excluded = cast(world, origin, direction, function(params)
				params.FilterDescendantsInstances = { near1 }
			end)
			expect(excluded.Instance).toBe(far1)
			local included = cast(world, origin, direction, function(params)
				params.FilterType = world.Enum.RaycastFilterType.Include
				params.FilterDescendantsInstances = { far1 }
			end)
			expect(included.Instance).toBe(far1)
			local group = world.newInstance("Model", "Group")
			group.Parent = world.workspace
			near1.Parent = group
			local viaModel = cast(world, origin, direction, function(params)
				params.FilterDescendantsInstances = { group }
			end)
			expect(viaModel.Instance).toBe(far1)
		end)

		t.test(
			"주입 핸들러: false = 맞는 것 없음, 표 = 그 결과, nil = 기본 판정으로 계속",
			function()
				local world = newWorld()
				local target = wall(world, 0, 5, -10, 4, 4, 2)
				local origin, direction = Vector3.new(0, 5, 0), Vector3.new(0, 0, -30)
				world.setRaycastHandler(function()
					return false
				end)
				expect(cast(world, origin, direction)).toBeNil()
				world.setRaycastHandler(function()
					return { Position = Vector3.new(1, 2, 3) }
				end)
				local injected = cast(world, origin, direction)
				near(injected.Position, 1, 2, 3)
				local seen = {}
				world.setRaycastHandler(function(_origin, _direction, _params, index)
					table.insert(seen, index)
					return nil
				end)
				expect(cast(world, origin, direction).Instance).toBe(target)
				expect(seen).toEqual({ 3 }) -- 핸들러는 호출 번호를 받는다
				world.setRaycastHandler(nil)
				expect(cast(world, origin, direction).Instance).toBe(target)
				expect(#world.raycastCalls).toBe(4)
			end
		)

		t.test("IgnoreWater 와 필터는 호출 기록에 남는다", function()
			local world = newWorld()
			local params = world.newRaycastParams()
			params.IgnoreWater = true
			world.workspace:Raycast(Vector3.zero, Vector3.new(0, 0, -1), params)
			local segment = world.raycastSegments()[1]
			expect(segment.IgnoreWater).toBe(true)
			expect(#segment.Filter).toBe(0)
		end)

		t.test("addGround: 윗면이 y 인 바닥이 아래로 쏜 선분을 막는다", function()
			local world = newWorld()
			world.addGround(3)
			local hit = cast(world, Vector3.new(10, 20, 10), Vector3.new(0, -30, 0))
			expect(hit.Position.Y).toBeNear(3, 1e-9)
			near(hit.Normal, 0, 1, 0)
		end)
	end)

	t.describe("공간 질의(workspace:GetPartBoundsInRadius)", function()
		local function query(world, position, radius, mutate)
			local params = world.OverlapParams.new()
			if mutate ~= nil then
				mutate(params)
			end
			return world.workspace:GetPartBoundsInRadius(position, radius, params)
		end

		t.test("구와 상자의 경계(닿기만 해도)를 포함한다", function()
			local world = newWorld()
			local box = wall(world, 10, 0, 0, 2, 2, 2) -- 면 x = 9
			expect(query(world, Vector3.zero, 9)[1]).toBe(box)
			expect(#query(world, Vector3.zero, 8.99)).toBe(0)
		end)

		t.test("회전한 파트는 방향 있는 상자로 센다", function()
			local world = newWorld()
			local beam = wall(world, 8, 0, 0, 10, 2, 2, "Beam") -- 축 정렬이면 x 3~13
			beam.CFrame = CFrame.new(8, 0, 0) * CFrame.Angles(0, math.rad(90), 0) -- 돌리면 x 7~9, z ±5
			expect(#query(world, Vector3.zero, 5)).toBe(0)
			expect(query(world, Vector3.zero, 7)[1]).toBe(beam)
			expect(query(world, Vector3.new(8, 0, 6), 1)[1]).toBe(beam)
		end)

		t.test("MaxParts 는 workspace 순회 순서의 앞에서 자른다", function()
			local world = newWorld()
			local first = wall(world, 1, 0, 0, 1, 1, 1, "A")
			local second = wall(world, 2, 0, 0, 1, 1, 1, "B")
			wall(world, 3, 0, 0, 1, 1, 1, "C")
			local found = query(world, Vector3.zero, 10, function(params)
				params.MaxParts = 2
			end)
			expect(#found).toBe(2)
			expect(found[1]).toBe(first)
			expect(found[2]).toBe(second)
			expect(#query(world, Vector3.zero, 10)).toBe(3) -- 기본 MaxParts = 0 은 제한 없음
		end)

		t.test("Exclude·Include 필터와 CanQuery = false", function()
			local world = newWorld()
			local a = wall(world, 1, 0, 0, 1, 1, 1, "A")
			local b = wall(world, 2, 0, 0, 1, 1, 1, "B")
			local hidden = wall(world, 3, 0, 0, 1, 1, 1, "Hidden")
			hidden.CanQuery = false
			local excluded = query(world, Vector3.zero, 10, function(params)
				params.FilterDescendantsInstances = { a }
			end)
			expect(#excluded).toBe(1)
			expect(excluded[1]).toBe(b)
			local included = query(world, Vector3.zero, 10, function(params)
				params.FilterType = world.Enum.RaycastFilterType.Include
				params.FilterDescendantsInstances = { a }
			end)
			expect(#included).toBe(1)
			expect(included[1]).toBe(a)
		end)

		t.test("호출은 world.partBoundsCalls 에 남고 잘못된 인자는 오류", function()
			local world = newWorld()
			wall(world, 1, 0, 0, 1, 1, 1)
			query(world, Vector3.new(1, 2, 3), 3)
			query(world, Vector3.new(1, 2, 3), 1)
			expect(#world.partBoundsCalls).toBe(2)
			local call = world.partBoundsCalls[1]
			near(call.Position, 1, 2, 3)
			expect(call.Radius).toBe(3)
			expect(#call.Result).toBe(1) -- 거리 √(1.5² + 2.5²) ≈ 2.9 ≤ 3
			expect(#world.partBoundsCalls[2].Result).toBe(0)
			expect(function()
				query(world, Vector3.zero, -1)
			end).toThrow("radius")
			expect(function()
				world.workspace:GetPartBoundsInRadius(1, 1)
			end).toThrow("Vector3")
		end)
	end)

	t.describe("폭발 대상 만들기(world.addTarget(표))", function()
		t.test(
			"인간 캐릭터: 진영·체력·위치가 정해지고 체력 변화가 History 에 남는다",
			function()
				local world = newWorld()
				local target = world.addTarget({
					Kind = "Character",
					Faction = "Civilian",
					Position = Vector3.new(5, 6, 7),
					Health = 80,
				})
				expect(target.Kind).toBe("Character")
				expect(world.Services.FactionService.getFaction(target.Player)).toBe("Civilian")
				expect(target.InitialHealth).toBe(80)
				near(target.Model.PrimaryPart.Position, 5, 6, 7)
				expect(target.alive()).toBe(true)
				target.Humanoid.Health = 50
				expect(target.health()).toBe(50)
				expect(target.lost()).toBe(30)
				expect(#target.History).toBe(2)
				expect(target.History[2].Health).toBe(50)
				expect(#target.Parts).toBeGreaterThan(5)
				expect(world.blastTargets[1]).toBe(target)
				target.Humanoid.Health = 0
				expect(target.alive()).toBe(false)
			end
		)

		t.test("더미: Tag.CombatDummy·지정 체력", function()
			local world = newWorld()
			local target = world.addTarget({ Kind = "Dummy", Position = Vector3.new(0, 5, -30), Health = 250 })
			expect(world.CollectionService:HasTag(target.Model, "CombatDummy")).toBe(true)
			expect(target.health()).toBe(250)
			expect(#target.Parts).toBe(2)
		end)

		t.test(
			"괴수: 진영 Monster·몸 크기·여분 파트(MonsterBody 태그)·Notify = false 면 진영을 안 고른다",
			function()
				local world = newWorld()
				local target = world.addTarget({
					Kind = "Monster",
					Position = Vector3.new(0, 30, -40),
					Health = 9000,
					Parts = { { Size = Vector3.new(4, 4, 4), Offset = Vector3.new(20, 0, 0) } },
				})
				expect(world.Services.FactionService.getFaction(target.Player)).toBe("Monster")
				expect(target.health()).toBe(9000)
				expect(world.CollectionService:HasTag(target.Model, "Monster")).toBe(true)
				local extra = target.Model:FindFirstChild("BodyExtra1")
				expect(extra).never.toBeNil()
				expect(world.CollectionService:HasTag(extra, "MonsterBody")).toBe(true)
				near(extra.Position, 20, 30, -40)
				expect(#target.Parts).toBe(3) -- 루트·Body·여분
				local quiet = world.addTarget({ Kind = "Monster", Notify = false })
				expect(world.Services.FactionService.getFaction(quiet.Player)).never.toBe("Monster")
			end
		)

		t.test(
			"차량(진짜 VehicleService): 등록된 차량이고 Turret 파트가 있고 Yaw 만큼 돌아 있다",
			function()
				local world = newWorld()
				local target = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, 0), Yaw = 90 })
				local vehicle = target.Model
				local service = world.Services.VehicleService
				expect(service.isVehicle(vehicle)).toBe(true)
				local turret = vehicle:FindFirstChild("Turret")
				expect(turret).never.toBeNil()
				expect(service.getVehicleOf(turret)).toBe(vehicle)
				near(vehicle.PrimaryPart.CFrame.LookVector, -1, 0, 0)
				local max = world.Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth
				expect(target.health()).toBe(max)
				service.damage(vehicle, 100, { Kind = "Heavy" })
				expect(target.lost()).toBe(100)
				expect(target.History[#target.History].Health).toBe(max - 100)
				expect(#world.vehicles()).toBe(1) -- 기본 차량 스폰은 건너뛴다
			end
		)

		t.test("차량: Health 를 지정하면 VehicleHealth 가 그 값이고 다른 차량 ID 도 된다", function()
			local world = newWorld()
			local target = world.addTarget({ Kind = "Vehicle", VehicleId = "Mil_MissileLauncher_T1", Health = 50 })
			expect(target.Model:GetAttribute("VehicleId")).toBe("Mil_MissileLauncher_T1")
			expect(target.health()).toBe(50)
			expect(target.Model:FindFirstChild("Turret")).never.toBeNil()
		end)

		t.test(
			"VehicleService 가 없으면 명세 모델에 태그·Attribute 를 붙여 Workspace/Vehicles 에 둔다",
			function()
				local world = ServiceWorld.new({ services = {}, projectile = true })
				local target = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, 0) })
				expect(world.vehiclesFolder()).never.toBeNil()
				expect(target.Model.Parent).toBe(world.vehiclesFolder())
				expect(world.CollectionService:HasTag(target.Model, "Vehicle")).toBe(true)
				expect(target.health()).toBe(world.Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth)
				expect(target.Model:FindFirstChild("Turret")).never.toBeNil()
			end
		)

		t.test(
			"좌석 탑승자: 운전석·승객석에 진짜 탑승 경로로 앉고 캐릭터와 차량 체력을 따로 본다",
			function()
				local world = newWorld()
				local driven = world.addDrivenVehicle({ Position = Vector3.new(0, 22, 0) })
				expect(driven.Kind).toBe("Seated")
				expect(driven.Seated).toBe(true)
				expect(driven.Humanoid.SeatPart).toBe(driven.Seat)
				expect(driven.Seat.Name).toBe("SeatDriver")
				expect(world.Services.FactionService.getFaction(driven.Player)).toBe("Military")
				local occupants = world.Services.VehicleService.getOccupants(driven.Vehicle)
				expect(#occupants).toBe(1)
				expect(occupants[1].Role).toBe("Driver")
				expect(driven.vehicleHealth()).toBe(world.Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth)
				expect(#driven.VehicleHistory).toBe(1)
				local rider = world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1" })
				expect(rider.Seated).toBe(true)
				expect(rider.Vehicle).toBe(driven.Vehicle)
				expect(rider.VehicleHandle).toBe(driven)
				expect(#world.Services.VehicleService.getOccupants(driven.Vehicle)).toBe(2)
				expect(#rider.Parts).toBeGreaterThan(#driven.Vehicle:GetChildren()) -- 사람 파트 + 차량 파트
			end
		)

		t.test(
			"boardVehicle: force = true 는 접촉 앉기를 쓰고(서비스가 승인 없는 점유를 내려놓는다), 없는 좌석은 오류",
			function()
				local world = newWorld()
				local vehicle = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, 0) }).Model
				local player = world.addPlayer("Rider")
				world.addHuman(player, { faction = "Military", position = Vector3.new(0, 30, 0) })
				expect(world.boardVehicle(player, vehicle, "SeatP1", { force = true })).toBe(false)
				expect(world.boardVehicle(player, vehicle, "SeatP1")).toBe(true)
				expect(function()
					world.boardVehicle(player, vehicle, "Nope")
				end).toThrow("그 좌석이 없다")
				local plain = ServiceWorld.new({ services = {}, projectile = true })
				local solo = plain.addPlayer("Solo")
				plain.addHuman(solo, { faction = "Military" })
				local model = plain.addTarget({ Kind = "Vehicle" }).Model
				expect(plain.boardVehicle(solo, model, "SeatP1")).toBe(true) -- 서비스가 없으면 접촉 앉기
			end
		)

		t.test(
			"setVehicleCFrame: 차체를 그 자세로 두고 포탑·좌석이 상대 자세 그대로 따라간다(루트 쓰기 기록은 안 남는다)",
			function()
				local world = newWorld()
				local vehicle = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, 0) }).Model
				local body, turret = vehicle.PrimaryPart, vehicle:FindFirstChild("Turret")
				local offset = body.CFrame:PointToObjectSpace(turret.Position)
				world.setVehicleCFrame(vehicle, CFrame.new(100, 30, 50) * CFrame.Angles(0, math.rad(90), 0))
				near(body.Position, 100, 30, 50)
				near(body.CFrame:PointToObjectSpace(turret.Position), offset.X, offset.Y, offset.Z)
				near(turret.CFrame.LookVector, -1, 0, 0)
				expect(#world.rootWrites(vehicle, "CFrame")).toBe(0)
			end
		)

		t.test("알 수 없는 Kind 는 오류, 파트(Instance)를 주면 4단계 등록 그대로", function()
			local world = newWorld()
			expect(function()
				world.addTarget({ Kind = "Tree" })
			end).toThrow("Kind 는")
			expect(function()
				world.addBlastTarget("Character")
			end).toThrow("Kind 는")
		end)
	end)

	t.describe("시계·발송 기록", function()
		t.test(
			"stepFrames: dt 걸음으로 횟수만큼 Heartbeat 를 쏘고 서버 시계도 같이 간다",
			function()
				local world = newWorld()
				local steps = {}
				world.RunService.Heartbeat:Connect(function(dt)
					table.insert(steps, dt)
				end)
				local before = world.serverTime
				world.stepFrames(3, 1 / 60)
				expect(#steps).toBe(3)
				for _, dt in steps do
					expect(dt).toBeNear(1 / 60, 1e-12)
				end
				expect(world.serverTime - before).toBeNear(3 / 60, 1e-9)
			end
		)

		t.test(
			"fireClientLog: 보낸 순간의 시각·수신자·페이로드(리모트 이름·Names 키 모두)",
			function()
				local world = newWorld()
				local Net = world.load("Shared/Net")
				local a, b = world.addPlayer("A"), world.addPlayer("B")
				world.addHuman(a, { faction = "Military" })
				world.addHuman(b, { faction = "Civilian" })
				local payload = { Id = 1 }
				world.step(0.5, 0.5)
				local sentAt = world.serverTime
				Net.fireClients("Projectile.Spawned", { a, b }, payload)
				Net.fireClient("Projectile.Ended", b, { Id = 1 })
				Net.fireClient("Vehicle.WeaponState", a, { Seq = 1 })
				local log = world.fireClientLog("Projectile.Spawned")
				expect(#log).toBe(1)
				expect(log[1].Payload).toBe(payload)
				expect(#log[1].Recipients).toBe(2)
				expect(log[1].Players).toBe(log[1].Recipients)
				expect(log[1].Time).toBe(sentAt)
				expect(#world.fireClientLog("ProjectileSpawned")).toBe(1)
				expect(#world.fireClientLog()).toBeGreaterThanOrEqual(3) -- 진영 인원 방송 등 다른 발송도 섞여 있다
				expect(#world.spawnedSends()).toBe(1)
				expect(#world.endedSends()).toBe(1)
				expect(world.endedSends()[1].Recipients[1]).toBe(b)
				expect(#world.weaponStateSends(a)).toBe(1)
				expect(#world.weaponStateSends(b)).toBe(0)
				expect(#world.weaponStateSends()).toBe(1)
			end
		)
	end)

	t.describe("고정 수열 Random", function()
		t.test(
			"수열을 정하면 NextNumber·NextNumber(a, b)·NextInteger 가 순서대로 쓰고 순환한다(이미 만든 객체도 따른다)",
			function()
				local world = newWorld()
				local random = world.runSource("return Random.new()")
				world.setRandomSequence({ 0.25, 0.75 })
				expect(random:NextNumber()).toBe(0.25)
				expect(random:NextNumber(10, 20)).toBe(17.5)
				expect(random:NextInteger(1, 4)).toBe(2) -- 0.25 → floor(0.25 × 4) + 1
				expect(random:NextInteger(1, 4)).toBe(4) -- 0.75
				expect(#world.randomLog).toBe(4)
				expect(world.randomLog[1]).toEqual({ Source = "RunSource", Value = 0.25 })
			end
		)

		t.test(
			"출처를 정하면 그 모듈의 Random 만 쓰고, 지우면 원래 수열로 돌아간다",
			function()
				local world = newWorld()
				local random = world.runSource("return Random.new(3)")
				local reference = ServiceWorld.new({ services = {} }).runSource("return Random.new(3)")
				world.setRandomSequence({ 0.5 }, "SomeOtherService")
				expect(random:NextNumber()).toBe(reference:NextNumber()) -- 다른 출처의 수열은 영향 없음
				world.setRandomSequence({ 0.5 }, "RunSource")
				expect(random:NextNumber()).toBe(0.5)
				world.clearRandomSequence("RunSource")
				expect(random:NextNumber()).toBe(reference:NextNumber())
			end
		)

		t.test("opts.projectile.randomSequence 는 처음부터 적용되고, 잘못된 수열은 오류", function()
			local world = ServiceWorld.new({ services = {}, projectile = { randomSequence = { 0.1, 0.9 } } })
			local random = world.runSource("return Random.new()")
			expect(random:NextNumber()).toBe(0.1)
			expect(random:NextNumber()).toBe(0.9)
			expect(function()
				world.setRandomSequence({ 1 })
			end).toThrow("[0, 1)")
		end)
	end)

	t.describe("차량 무기 리모트 도우미", function()
		t.test(
			"fireVehicle: 시각 기본 = 서버 시각, seq 는 플레이어마다 자동 증가, 직접 준 seq 는 그다음 기준",
			function()
				local world = newWorld()
				local Net = world.load("Shared/Net")
				local received = {}
				Net.onServerEvent("Vehicle.Fire", function(player, slot, direction, clientTime, seq)
					table.insert(
						received,
						{ player = player, slot = slot, direction = direction, time = clientTime, seq = seq }
					)
				end)
				local a, b = world.addPlayer("A"), world.addPlayer("B")
				expect(world.fireVehicle(a, 1, Vector3.new(0, 0, -1))).toBe(1)
				expect(world.fireVehicle(a, 2, Vector3.new(0, 1, 0), { time = 12.5 })).toBe(2)
				expect(world.fireVehicle(b, nil, Vector3.new(1, 0, 0))).toBe(1)
				expect(world.fireVehicle(a, 1, Vector3.new(0, 0, -1), { seq = 10 })).toBe(10)
				expect(world.fireVehicle(a, 1, Vector3.new(0, 0, -1))).toBe(11)
				expect(world.fireVehicle(a, 1, Vector3.new(0, 0, -1), { seq = 5 })).toBe(5)
				expect(world.fireVehicle(a, 1, Vector3.new(0, 0, -1))).toBe(12) -- 낮은 seq 를 보내도 기준은 가장 큰 값
				expect(received[1].time).toBe(world.serverTime)
				expect(received[2].time).toBe(12.5)
				expect(received[2].slot).toBe(2)
				expect(received[3].slot).toBe(1) -- slot 기본 1
				expect(received[3].player).toBe(b)
				expect(#received).toBe(7)
			end
		)

		t.test("aimVehicle·reloadVehicle·weaponState 는 각 리모트로 간다", function()
			local world = newWorld()
			local Net = world.load("Shared/Net")
			local log = {}
			Net.onServerEvent("Vehicle.Aim", function(_, direction)
				table.insert(log, { "Aim", direction })
			end)
			Net.onServerEvent("Vehicle.Reload", function(_, slot)
				table.insert(log, { "Reload", slot })
			end)
			Net.onServerInvoke("Vehicle.WeaponGetState", function()
				return { Seq = 9 }
			end)
			local player = world.addPlayer("A")
			world.aimVehicle(player, Vector3.new(0, 0, -1))
			world.reloadVehicle(player)
			world.reloadVehicle(player, 2)
			expect(log[1][1]).toBe("Aim")
			expect(log[2]).toEqual({ "Reload", 1 })
			expect(log[3]).toEqual({ "Reload", 2 })
			expect(world.weaponState(player).Seq).toBe(9)
		end)
	end)
end
