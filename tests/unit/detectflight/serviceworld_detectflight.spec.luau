--!nonstrict
-- 시험 지원 ServiceWorld 의 5단계(5b) 확장 스펙: opts.detectflight(괴수 부품 자동 켜기·기본 동작 불변)·가짜 인간·차량·좌석·world.fired·world.step·루트 쓰기 기록·가짜 RelationService.
-- 감지·비행 서버 서비스의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-5b.md §9.1. 세계와 무관한 부분은 detectflightworld.spec, 클라이언트는 clientworld_detectflight.spec.)
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3

	local FACTION_SERVICES = { "FactionService", "RelationService" }

	local function newWorld(opts)
		opts = opts or {}
		opts.services = opts.services or {}
		if opts.detectflight == nil then
			opts.detectflight = true
		end
		return ServiceWorld.new(opts)
	end

	local function newFactionWorld(extra)
		local opts = { services = FACTION_SERVICES }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = newWorld(opts)
		t.expect(world.init()).toBeNil()
		return world
	end

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	t.describe("opts.detectflight 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test(
			"5b 도우미가 없고 world.step 은 걸음 크기 숫자, world.fired 는 평범한 표다",
			function()
				local world = ServiceWorld.new({})
				for _, key in
					{
						"addHuman",
						"addVehicle",
						"addSeat",
						"seat",
						"unseat",
						"destroyVehicle",
						"rootWrites",
						"trackRoot",
						"toggleFlight",
						"setDetectionScale",
						"setPhase",
						"setSpawnHeld",
						"clearFired",
						"silently",
						"teleport",
					}
				do
					t.expect(world[key]).toBeNil()
				end
				t.expect(world.step).toBe(0.25)
				t.expect(world.stepSize).toBe(0.25)
				t.expect(getmetatable(world.fired)).toBeNil()
				t.expect(world.sendLog).toBeNil()
				t.expect(world.detectOpts).toBeNil()
			end
		)

		t.test("opts.step 은 걸음 크기로 남는다(켜지 않으면 world.step 도 같은 숫자)", function()
			local world = ServiceWorld.new({ step = 0.5 })
			t.expect(world.step).toBe(0.5)
			t.expect(world.stepSize).toBe(0.5)
		end)

		t.test("괴수 부품만 켜도 5b 도우미는 없다(5a 시험 불변)", function()
			local world = ServiceWorld.new({ services = {}, monster = true })
			t.expect(world.addHuman).toBeNil()
			t.expect(world.rootWrites).toBeNil()
			t.expect(world.step).toBe(0.25)
			t.expect(world.runSource("return Instance.new('RemoteEvent').FireClient")).toBeType("function")
		end)

		t.test("detectflight = false 는 켜지 않은 것과 같다", function()
			local world = ServiceWorld.new({ services = {}, detectflight = false })
			t.expect(world.addHuman).toBeNil()
			t.expect(world.addMonster).toBeNil()
		end)

		t.test("scheduler 모드의 advance 는 그대로 걸음 크기를 쓴다", function()
			local world = ServiceWorld.new({ services = {}, scheduler = true, step = 0.5 })
			local beats = 0
			world.RunService.Heartbeat:Connect(function()
				beats += 1
			end)
			world.advance(2)
			t.expect(beats).toBe(4)
		end)
	end)

	t.describe("옵션: 괴수 부품 자동 켜기", function()
		t.test(
			"detectflight = true 는 괴수·전투 부품과 기본 가짜 서비스 4종을 같이 켠다",
			function()
				local world = newWorld()
				t.expect(world.addMonster).toBeType("function")
				t.expect(world.flush).toBeType("function")
				t.expect(world.detectOpts ~= nil).toBe(true)
				for _, name in { "SpawnService", "ShopService", "PointsService", "MapService" } do
					t.expect(world.fakes[name] ~= nil).toBe(true)
				end
				t.expect(world.fakes.DataService).toBeNil()
				t.expect(#world.fakes.MapService.plan.Spawn.Monster).toBe(4) -- 기본 괴수 스폰 점
			end
		)

		t.test("detectflight = { fakes, diedMode, spawnPoints } 가 괴수 부품 옵션이 된다", function()
			local world =
				newWorld({ detectflight = { fakes = { "SpawnService" }, diedMode = "manual", spawnPoints = {} } })
			t.expect(world.fakes.SpawnService ~= nil).toBe(true)
			t.expect(world.fakes.MapService).toBeNil()
			t.expect(world.diedMode).toBe("manual")
		end)

		t.test(
			"opts.monster 를 직접 주면 그것이 이긴다. 호출자의 옵션 표는 바뀌지 않는다",
			function()
				local opts = { services = {}, detectflight = true, monster = { fakes = { "PointsService" } } }
				local world = ServiceWorld.new(opts)
				t.expect(world.fakes.PointsService ~= nil).toBe(true)
				t.expect(world.fakes.SpawnService).toBeNil()
				local plain = { services = {}, detectflight = true }
				ServiceWorld.new(plain)
				t.expect(plain.monster).toBeNil()
				t.expect(plain.combat).toBeNil()
			end
		)

		t.test("opts.monster = false 와는 함께 쓸 수 없다", function()
			t.expect(function()
				ServiceWorld.new({ services = {}, detectflight = true, monster = false })
			end).toThrow("monster")
		end)
	end)

	t.describe("world.step: 서버 시계", function()
		t.test(
			"걸음마다 시계를 흘리고 Heartbeat 를 쏜다(deltaTime = 걸음). stepSize 가 기본 걸음",
			function()
				local world = newWorld({ step = 0.5 })
				local beats = {}
				world.RunService.Heartbeat:Connect(function(dt)
					table.insert(beats, dt)
				end)
				local startedAt = world.serverTime
				world.step(2)
				t.expect(#beats).toBe(4)
				t.expect(beats[1]).toBe(0.5)
				t.expect(world.serverTime - startedAt).toBeNear(2, 1e-9)
				world.step(1, 0.25)
				t.expect(#beats).toBe(8)
				t.expect(world.serverTime - startedAt).toBeNear(3, 1e-9)
			end
		)

		t.test(
			"마지막 걸음은 남은 시간만큼만. workspace:GetServerTimeNow 와 os.clock 이 같이 흐른다",
			function()
				local world = newWorld()
				local beats = {}
				world.RunService.Heartbeat:Connect(function(dt)
					table.insert(beats, dt)
				end)
				local clock = world.clock
				local serverNow = world.workspace:GetServerTimeNow()
				world.step(0.6, 0.25)
				t.expect(#beats).toBe(3)
				t.expect(beats[3]).toBeNear(0.1, 1e-9)
				t.expect(world.clock - clock).toBeNear(0.6, 1e-9)
				t.expect(world.workspace:GetServerTimeNow() - serverNow).toBeNear(0.6, 1e-9)
			end
		)

		t.test("Heartbeat 끝에서 지연 큐(task.defer)도 처리한다", function()
			local world = newWorld()
			local ran = false
			world.RunService.Heartbeat:Connect(function()
				world.task.defer(function()
					ran = true
				end)
			end)
			world.step(0.25)
			t.expect(ran).toBe(true)
		end)

		t.test("0 초는 아무 일도 없고, 음수·숫자 아님은 오류", function()
			local world = newWorld()
			local beats = 0
			world.RunService.Heartbeat:Connect(function()
				beats += 1
			end)
			world.step(0)
			t.expect(beats).toBe(0)
			t.expect(function()
				world.step(-1)
			end).toThrow("0 이상")
			t.expect(function()
				world.step("1")
			end).toThrow("숫자")
		end)
	end)

	t.describe("가짜 인간 world.addHuman", function()
		t.test(
			"FactionService 가 있으면 진영을 고르고 캐릭터·Humanoid·진영 Attribute 를 만든다",
			function()
				local world = newFactionWorld()
				local player = world.addPlayer("H")
				local model, humanoid =
					world.addHuman(player, { faction = "Civilian", position = Vector3.new(10, 20, 30), health = 80 })
				local attr = world.load("Shared/Names").Attr
				t.expect(world.Services.FactionService.getFaction(player)).toBe("Civilian")
				t.expect(player.Character == model).toBe(true)
				t.expect(model.Parent == world.workspace).toBe(true)
				t.expect(model:GetAttribute(attr.Faction)).toBe("Civilian")
				t.expect(humanoid.Health).toBe(80)
				t.expect(humanoid.SeatPart).toBeNil()
				near(model:FindFirstChild("HumanoidRootPart").Position, 10, 20, 30)
				t.expect(model:GetAttribute(attr.MonsterId)).toBeNil() -- 인간에게는 괴수 Attribute 가 없다
			end
		)

		t.test(
			"기본 진영은 Military. 가짜 SpawnService 에 스폰을 알려 단계가 Alive 가 되고 CharacterSpawned 가 나간다",
			function()
				local world = newFactionWorld()
				local spawned = {}
				world.fakes.SpawnService.CharacterSpawned:Connect(function(player, character, faction)
					table.insert(spawned, { player, character, faction })
				end)
				local player = world.addPlayer("H")
				local model = world.addHuman(player)
				t.expect(world.Services.FactionService.getFaction(player)).toBe("Military")
				t.expect(world.fakes.SpawnService.getPhase(player)).toBe("Alive")
				t.expect(#spawned).toBe(1)
				t.expect(spawned[1][2] == model).toBe(true)
				t.expect(spawned[1][3]).toBe("Military")
			end
		)

		t.test("체력이 0 이 되면 가짜 SpawnService 가 죽음을 받는다(단계 Dead)", function()
			local world = newFactionWorld()
			local player = world.addPlayer("H")
			local model = world.addHuman(player, { health = 50 })
			world.setHealth(model, 0)
			world.flush()
			t.expect(world.fakes.SpawnService.getPhase(player)).toBe("Dead")
		end)

		t.test(
			"notify = false: 스폰 알림·진영 선택 없이 몸만(모델 진영 Attribute 는 쓴다)",
			function()
				local world = newFactionWorld()
				local player = world.addPlayer("H")
				local model = world.addHuman(player, { faction = "Military", notify = false })
				t.expect(world.fakes.SpawnService.getPhase(player)).toBe("Unselected")
				t.expect(world.Services.FactionService.getFaction(player)).toBeNil()
				t.expect(model:GetAttribute(world.load("Shared/Names").Attr.Faction)).toBe("Military")
			end
		)

		t.test("다시 만들면 이전 캐릭터는 사라진다", function()
			local world = newFactionWorld()
			local player = world.addPlayer("H")
			local first = world.addHuman(player)
			local second = world.addHuman(player)
			t.expect(first ~= second).toBe(true)
			t.expect(world.isDestroyed(first)).toBe(true)
			t.expect(player.Character == second).toBe(true)
		end)

		t.test("FactionService 가 없으면 Player Attribute Faction 만 쓴다", function()
			local world = newWorld()
			local player = world.addPlayer("H")
			world.addHuman(player, { faction = "Civilian" })
			t.expect(player:GetAttribute(world.load("Shared/Names").Attr.Faction)).toBe("Civilian")
		end)

		t.test("인간이 아닌 진영은 오류", function()
			local world = newWorld()
			local player = world.addPlayer("H")
			for _, faction in { "Monster", "Bogus" } do
				t.expect(function()
					world.addHuman(player, { faction = faction })
				end).toThrow("Military 또는 Civilian")
			end
		end)
	end)

	t.describe("가짜 차량·좌석", function()
		t.test(
			"addVehicle: Model + 차량 태그 + 몸통(PrimaryPart) + Seat 파트, 맵에 붙고 GetTagged 로 찾는다",
			function()
				local world = newWorld()
				local names = world.load("Shared/Names")
				local model, seats = world.addVehicle({ position = Vector3.new(0, 20, 60) })
				t.expect(model.ClassName).toBe("Model")
				t.expect(model.Parent == world.workspace).toBe(true)
				t.expect(world.CollectionService:HasTag(model, names.Tag.Vehicle)).toBe(true)
				t.expect(model:HasTag(names.Tag.Vehicle)).toBe(true)
				t.expect(world.CollectionService:GetTagged(names.Tag.Vehicle)[1] == model).toBe(true)
				t.expect(model.PrimaryPart.Name).toBe("Body")
				near(model:GetPivot().Position, 0, 20, 60)
				t.expect(#seats).toBe(1)
				t.expect(seats[1].ClassName).toBe("Seat")
				t.expect(seats[1].Parent == model).toBe(true)
				t.expect(model:GetAttribute(names.Attr.DetectionScale)).toBeNil()
			end
		)

		t.test("옵션: 좌석 수·VehicleSeat·scale·nested(좌석이 하위 모델 안)·tagged = false", function()
			local world = newWorld()
			local names = world.load("Shared/Names")
			local model, seats = world.addVehicle({ seats = 3, seatClass = "VehicleSeat", scale = 0.5, nested = true })
			t.expect(#seats).toBe(3)
			t.expect(seats[2].ClassName).toBe("VehicleSeat")
			t.expect(model:GetAttribute(names.Attr.DetectionScale)).toBe(0.5)
			t.expect(seats[1].Parent.Name).toBe("Chassis")
			t.expect(seats[1].Parent.Parent == model).toBe(true)
			t.expect(seats[1]:IsDescendantOf(model)).toBe(true)
			t.expect(seats[1].Position.X ~= seats[2].Position.X).toBe(true)
			local plain = world.addVehicle({ tagged = false })
			t.expect(plain:HasTag(names.Tag.Vehicle)).toBe(false)
			t.expect(#world.CollectionService:GetTagged(names.Tag.Vehicle)).toBe(1)
			t.expect(function()
				world.addVehicle({ seatClass = "Part" })
			end).toThrow("seatClass")
		end)

		t.test("addSeat: 차량이 아닌 독립 좌석(조상 Model 없음, 차량 태그 없음)", function()
			local world = newWorld()
			local seat = world.addSeat(Vector3.new(5, 6, 7), { class = "VehicleSeat" })
			t.expect(seat.ClassName).toBe("VehicleSeat")
			t.expect(seat.Parent == world.workspace).toBe(true)
			near(seat.Position, 5, 6, 7)
			t.expect(world.addSeat().ClassName).toBe("Seat")
		end)

		t.test(
			"seat: Humanoid.SeatPart 와 Seat.Occupant 를 쓴다. unseat 로 비운다. 다른 좌석으로 옮기면 이전 좌석은 빈다",
			function()
				local world = newWorld()
				local player = world.addPlayer("H")
				local _, humanoid = world.addHuman(player)
				local _, seats = world.addVehicle({ seats = 2 })
				world.seat(player, seats[1])
				t.expect(humanoid.SeatPart == seats[1]).toBe(true)
				t.expect(seats[1].Occupant == humanoid).toBe(true)
				world.seat(player, seats[2])
				t.expect(humanoid.SeatPart == seats[2]).toBe(true)
				t.expect(seats[1].Occupant).toBeNil()
				world.unseat(player)
				t.expect(humanoid.SeatPart).toBeNil()
				t.expect(seats[2].Occupant).toBeNil()
			end
		)

		t.test(
			"seat 의 move 옵션: 캐릭터 루트를 좌석 위로 옮긴다(기본은 옮기지 않는다)",
			function()
				local world = newWorld()
				local player = world.addPlayer("H")
				local model = world.addHuman(player, { position = Vector3.new(100, 20, 0) })
				local _, seats = world.addVehicle({ position = Vector3.new(0, 20, 0) })
				world.seat(player, seats[1])
				near(model.PrimaryPart.Position, 100, 20, 0)
				world.seat(player, seats[1], { move = true })
				near(model.PrimaryPart.Position, seats[1].Position.X, seats[1].Position.Y + 2, seats[1].Position.Z)
			end
		)

		t.test(
			"SeatPart 가 바뀌면 속성 변경 시그널이 나간다(서비스가 구독해도 된다)",
			function()
				local world = newWorld()
				local player = world.addPlayer("H")
				local _, humanoid = world.addHuman(player)
				local _, seats = world.addVehicle()
				local changes = 0
				humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
					changes += 1
				end)
				world.seat(player, seats[1])
				world.unseat(player)
				t.expect(changes).toBe(2)
			end
		)

		t.test("캐릭터가 없으면 seat/unseat 는 오류", function()
			local world = newWorld()
			local player = world.addPlayer("H")
			local _, seats = world.addVehicle()
			t.expect(function()
				world.seat(player, seats[1])
			end).toThrow("Humanoid")
		end)

		t.test(
			"destroyVehicle: 탑승자를 먼저 내리고 차량을 없앤다. keepSeated 면 내리지 않는다",
			function()
				local world = newWorld()
				local rider = world.addPlayer("R")
				local bystander = world.addPlayer("B")
				local _, riderHumanoid = world.addHuman(rider)
				local _, otherHumanoid = world.addHuman(bystander)
				local model, seats = world.addVehicle()
				local other, otherSeats = world.addVehicle()
				world.seat(rider, seats[1])
				world.seat(bystander, otherSeats[1])
				world.destroyVehicle(model)
				t.expect(world.isDestroyed(model)).toBe(true)
				t.expect(riderHumanoid.SeatPart).toBeNil()
				t.expect(otherHumanoid.SeatPart == otherSeats[1]).toBe(true) -- 다른 차량의 탑승자는 그대로
				world.destroyVehicle(other, { keepSeated = true })
				t.expect(otherHumanoid.SeatPart == otherSeats[1]).toBe(true)
			end
		)
	end)

	t.describe("값 도우미", function()
		t.test("setDetectionScale / setDetectionRange 는 Names.Attr 에 쓴다", function()
			local world = newWorld()
			local attr = world.load("Shared/Names").Attr
			local model = world.addVehicle()
			world.setDetectionScale(model, 0.4)
			t.expect(model:GetAttribute(attr.DetectionScale)).toBe(0.4)
			local monster = world.spawnMonster(world.addPlayer("M"), { monsterId = "Bio_Land_T1" })
			world.setDetectionRange(monster, 123)
			t.expect(monster:GetAttribute(attr.DetectionRange)).toBe(123)
		end)

		t.test("setPhase / setSpawnHeld 는 가짜 SpawnService 의 getPhase / isSpawnHeld 에 반영된다", function()
			local world = newWorld()
			local player = world.addPlayer("H")
			local spawnFake = world.fakes.SpawnService
			t.expect(spawnFake.getPhase(player)).toBe("Unselected")
			world.setPhase(player, "Alive")
			t.expect(spawnFake.getPhase(player)).toBe("Alive")
			t.expect(spawnFake.isSpawnHeld()).toBe(false)
			world.setSpawnHeld(true)
			t.expect(spawnFake.isSpawnHeld()).toBe(true)
			world.setSpawnHeld(false)
			t.expect(spawnFake.isSpawnHeld()).toBe(false)
		end)

		t.test("가짜 SpawnService 가 없으면 setPhase / setSpawnHeld 는 오류", function()
			local world = newWorld({ detectflight = { fakes = { "MapService" } } })
			local player = world.addPlayer("H")
			t.expect(function()
				world.setPhase(player, "Alive")
			end).toThrow("SpawnService")
			t.expect(function()
				world.setSpawnHeld(true)
			end).toThrow("SpawnService")
		end)

		t.test(
			"toggleFlight: Monster.ToggleFlight 서버 이벤트를 부른다(Net 검증 포함 — 인자를 주면 버려진다)",
			function()
				local world = newWorld()
				local names = world.load("Shared/Names")
				local Net = world.load("Shared/Net")
				local calls = 0
				Net.onServerEvent(names.Remote.MonsterToggleFlight, function()
					calls += 1
				end, function(...)
					return select("#", ...) == 0
				end)
				local player = world.addPlayer("H")
				world.toggleFlight(player)
				t.expect(calls).toBe(1)
				world.toggleFlight(player, "x")
				t.expect(calls).toBe(1)
			end
		)
	end)

	t.describe("world.fired: 서버→클라이언트 이벤트 기록", function()
		local function setup()
			local world = newFactionWorld()
			local names = world.load("Shared/Names")
			local monster = world.addPlayer("M")
			local soldier = world.addPlayer("S")
			world.select(monster, "Monster")
			world.select(soldier, "Military")
			return world, names, monster, soldier, world.load("Shared/Net")
		end

		t.test(
			"Net.fireClients 는 한 번 보낸 것으로 묶이고 수신자와 보낸 순간의 진영이 남는다",
			function()
				local world, names, monster, soldier, Net = setup()
				local payload = { Seq = 1, Targets = {} }
				Net.fireClients(names.Remote.DetectionState, { monster, soldier }, payload)
				local sends = world.fired(names.Remote.DetectionState)
				t.expect(#sends).toBe(1)
				t.expect(sends[1].Recipients[1] == monster).toBe(true)
				t.expect(sends[1].Recipients[2] == soldier).toBe(true)
				t.expect(sends[1].Factions).toEqual({ "Monster", "Military" })
				t.expect(rawequal(sends[1].Payload, payload)).toBe(true)
				t.expect(sends[1].Remote).toBe(names.Remote.DetectionState)
			end
		)

		t.test(
			"리모트는 Names.Remote 키(DetectionState)로도 찾는다. 다른 리모트는 섞이지 않는다",
			function()
				local world, names, monster, _, Net = setup()
				Net.fireClient(names.Remote.DetectionState, monster, { Seq = 1 })
				Net.fireClient("Other.Remote", monster, { Seq = 1 })
				t.expect(#world.fired("DetectionState")).toBe(1)
				t.expect(#world.fired("Other.Remote")).toBe(1)
				t.expect(#world.fired()).toBeGreaterThanOrEqual(2)
			end
		)

		t.test("FireAllClients 는 All 이고 그 순간의 접속자 전원", function()
			local world, names, monster, soldier, Net = setup()
			Net.fireAllClients(names.Remote.DetectionState, { Seq = 1 })
			local send = world.fired("DetectionState")[1]
			t.expect(send.All).toBe(true)
			t.expect(#send.Recipients).toBe(2)
			t.expect(send.FactionSet).toEqual({ Monster = 1, Military = 1 })
			t.expect(table.find(send.Recipients, monster) ~= nil).toBe(true)
			t.expect(table.find(send.Recipients, soldier) ~= nil).toBe(true)
		end)

		t.test("원래 기록 표와 firedTo 는 그대로 쓸 수 있다", function()
			local world, names, monster, _, Net = setup()
			Net.fireClient(names.Remote.DetectionState, monster, { Seq = 7 })
			t.expect(#world.firedTo(monster, "DetectionState")).toBe(1)
			t.expect(world.firedTo(monster, "DetectionState")[1].args[1].Seq).toBe(7)
			local count = 0
			for _, record in world.fired do
				if record.remote == names.Remote.DetectionState then
					count += 1
				end
			end
			t.expect(count).toBe(1)
		end)

		t.test("clearFired 가 두 기록을 모두 비운다", function()
			local world, names, monster, _, Net = setup()
			Net.fireClient(names.Remote.DetectionState, monster, { Seq = 1 })
			world.clearFired()
			t.expect(#world.fired("DetectionState")).toBe(0)
			t.expect(#world.fired).toBe(0)
			Net.fireClient(names.Remote.DetectionState, monster, { Seq = 2 })
			t.expect(#world.fired("DetectionState")).toBe(1)
		end)
	end)

	t.describe("루트 쓰기 기록(rootWrites)", function()
		local function spawnMonster(world)
			local player = world.addPlayer("M")
			local model = world.spawnMonster(player, { monsterId = "Bio_Air_T1", position = Vector3.new(0, 30, 0) })
			return model, model.PrimaryPart
		end

		t.test(
			"서비스 쪽 쓰기(CFrame·Position·AssemblyLinearVelocity)는 기록되고 값은 그대로 저장된다",
			function()
				local world = newWorld()
				local model, root = spawnMonster(world)
				root.CFrame = MapWorld.CFrame.new(1, 2, 3)
				root.AssemblyLinearVelocity = Vector3.new(4, 5, 6)
				root.Position = Vector3.new(7, 8, 9)
				local writes = world.rootWrites(model)
				t.expect(#writes).toBe(3)
				t.expect(writes[1].Name).toBe("CFrame")
				t.expect(writes[2].Name).toBe("AssemblyLinearVelocity")
				t.expect(writes[3].Name).toBe("Position")
				near(root.Position, 7, 8, 9)
				near(root.AssemblyLinearVelocity, 4, 5, 6)
				near(model:GetPivot().Position, 7, 8, 9) -- 피벗도 같은 값을 본다
				near(world.lastRootWrite(model, "AssemblyLinearVelocity"), 4, 5, 6)
				t.expect(#world.rootWrites(model, "CFrame")).toBe(1)
				t.expect(writes[1].Time).toBe(world.serverTime)
			end
		)

		t.test(
			"시험 쪽 이동·속도 도우미(moveCharacter·teleport·setVelocity)는 기록하지 않는다",
			function()
				local world = newWorld()
				local model, root = spawnMonster(world)
				world.moveCharacter(model, Vector3.new(50, 30, 0))
				world.teleport(model, Vector3.new(60, 30, 0))
				world.setVelocity(model, Vector3.new(1, 0, 0))
				t.expect(#world.rootWrites(model)).toBe(0)
				near(root.Position, 60, 30, 0)
				near(root.AssemblyLinearVelocity, 1, 0, 0)
			end
		)

		t.test("처음 읽는 AssemblyLinearVelocity 는 0 벡터(기록 없음)", function()
			local world = newWorld()
			local model, root = spawnMonster(world)
			near(root.AssemblyLinearVelocity, 0, 0, 0)
			t.expect(#world.rootWrites(model)).toBe(0)
		end)

		t.test("clearRootWrites 로 비우고, 인간 캐릭터도 자동으로 추적한다", function()
			local world = newWorld()
			local human = world.addPlayer("H")
			local model = world.addHuman(human)
			model.PrimaryPart.CFrame = MapWorld.CFrame.new(1, 1, 1)
			t.expect(#world.rootWrites(model)).toBe(1)
			world.clearRootWrites(model)
			t.expect(#world.rootWrites(model)).toBe(0)
		end)

		t.test("silently: 그 안의 서비스 쓰기를 기록에서 뺀다", function()
			local world = newWorld()
			local model, root = spawnMonster(world)
			world.silently(function()
				root.CFrame = MapWorld.CFrame.new(1, 1, 1)
			end)
			t.expect(#world.rootWrites(model)).toBe(0)
		end)

		t.test(
			"trackRoot: 직접 만든 모델도 추적한다(여러 번 불러도 한 번). 루트가 없으면 오류",
			function()
				local world = newWorld()
				local vehicle = world.addVehicle()
				world.trackRoot(vehicle)
				world.trackRoot(vehicle)
				vehicle.PrimaryPart.CFrame = MapWorld.CFrame.new(1, 1, 1)
				t.expect(#world.rootWrites(vehicle)).toBe(1)
				t.expect(function()
					world.trackRoot(world.newInstance("Model", "Empty"))
				end).toThrow("루트")
			end
		)

		t.test("추적은 속성 변경 시그널을 막지 않는다", function()
			local world = newWorld()
			local _, root = spawnMonster(world)
			local fired = 0
			root:GetPropertyChangedSignal("CFrame"):Connect(function()
				fired += 1
			end)
			root.CFrame = MapWorld.CFrame.new(1, 1, 1)
			t.expect(fired).toBe(1)
		end)
	end)

	t.describe("가짜 RelationService(fakeRelation)", function()
		t.test("진짜 피아 표로 진영끼리 적인가만 답한다(FactionService 없이)", function()
			local world = newWorld({ services = { "MonsterService" }, detectflight = { fakeRelation = true } })
			local relation = world.fakes.RelationService
			t.expect(world.Services.RelationService == relation).toBe(true)
			t.expect(relation.isEnemyFaction("Monster", "Military")).toBe(true)
			t.expect(relation.isEnemyFaction("Monster", "Civilian")).toBe(true)
			t.expect(relation.isEnemyFaction("Monster", "Monster")).toBe(false)
			t.expect(relation.isEnemyFaction(nil, "Military")).toBe(false)
		end)

		t.test("켜지 않으면 가짜 RelationService 는 없다", function()
			t.expect(newWorld().fakes.RelationService).toBeNil()
		end)
	end)

	t.describe("괴수 부품과 함께: 5a 도우미가 그대로 돈다", function()
		t.test(
			"spawnMonster 는 감지 범위 Attribute 가 있는 괴수 몸을 만든다(detectionRange 지정 가능)",
			function()
				local world = newWorld()
				local model =
					world.spawnMonster(world.addPlayer("M"), { monsterId = "Bio_Land_T1", detectionRange = 77 })
				t.expect(model:GetAttribute(world.load("Shared/Names").Attr.DetectionRange)).toBe(77)
				t.expect(world.fakes.SpawnService.getPhase(world.Players:GetPlayers()[1])).toBe("Alive")
			end
		)

		t.test("더미(Tag.CombatDummy)는 GetTagged 로 찾고 루트는 PrimaryPart 다", function()
			local world = newWorld()
			local model = world.addDummy(Vector3.new(0, 5, 0), 100)
			local names = world.load("Shared/Names")
			t.expect(world.CollectionService:GetTagged(names.Tag.CombatDummy)[1] == model).toBe(true)
			t.expect(model.PrimaryPart ~= nil).toBe(true)
		end)
	end)
end
