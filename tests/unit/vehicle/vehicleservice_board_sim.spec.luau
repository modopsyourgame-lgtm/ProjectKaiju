--!nonstrict
-- VehicleService 탑승·하차 시뮬레이션 스펙(실제 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6a.md §3.6 탑승·좌석 점유 변화·하차, §6 Vehicle.Exit, §9.2.
-- 사양 문장: "군 차량에 민간인이 탈 수 있고, 민간 차량에 군인이 탈 수 있다."(괴수는 불가) / "서버 권한 ... 클라이언트 요청은 전부 서버에서 검증한다."
-- 탑승 요청은 서버에서 검증하며, 좌석은 비어 있는 동안 늘 Disabled = true(접촉 앉기 차단), 승인 없는 점유는 즉시 내려놓는다.
-- 운전자에게 네트워크 소유권이 가고 하차하면 서버로 돌아온다. 하차는 안전한 위치로(후보 순서·막힘·Top), 방금 내려놓은 사람은 ReseatLockSeconds 동안 못 앉는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local TANK_AT = Vector3.new(50, 22, 0)
	local NEAR_SEAT = Vector3.new(50, 24.5, 0) -- 전차 좌석(운전석 (50,24.5,-4), 승객석 (50,24.5,3))에서 4 이내

	local function newWorld(extra, vehicleOpts)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "VehicleService" },
			vehicle = vehicleOpts or true,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = true
				end,
				Vehicle = extra,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid =
			world.addHuman(player, { faction = faction or "Military", position = position or NEAR_SEAT })
		return player, model, humanoid
	end

	local function seatOf(vehicle, name)
		return vehicle:FindFirstChild(name)
	end

	local function rejected(world, code)
		return world.Vehicle.getCounters().BoardRejected[code] or 0
	end

	local function record(world)
		local events = { Entered = {}, Exited = {} }
		for name, list in events do
			world.Vehicle[name]:Connect(function(...)
				table.insert(list, { ... })
			end)
		end
		return events
	end

	t.test("밀폐 차량은 탑승자 외형과 추가 장비를 숨기고 하차 시 복구한다", function()
		local world = newWorld()
		local player, character, humanoid = addPerson(world, "Driver")
		local part = character.PrimaryPart
		part.Transparency = 0.25
		humanoid.DisplayDistanceType = world.Enum.HumanoidDisplayDistanceType.Viewer
		local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
		world.triggerSeat(player, seatOf(vehicle, "SeatDriver"))
		expect(part.Transparency).toBe(1)
		expect(humanoid.DisplayDistanceType).toBe(world.Enum.HumanoidDisplayDistanceType.None)
		local extra = world.newInstance("Part", "Extra")
		extra.Transparency = 0.5
		extra.Parent = character
		expect(extra.Transparency).toBe(1)
		extra.Parent = nil
		expect(extra.Transparency).toBe(0.5)
		expect(world.Vehicle.eject(player)).toBe(true)
		expect(part.Transparency).toBe(0.25)
		expect(humanoid.DisplayDistanceType).toBe(world.Enum.HumanoidDisplayDistanceType.Viewer)
	end)

	t.test("민간 차량과 숨김을 끈 군 차량에서 캐릭터는 그대로 보인다", function()
		local world = newWorld(function(cfg)
			cfg.Occupants.HiddenByBase.Mil_Tank_T1 = false
		end)
		for i, id in { "Civ_Vehicle_1", "Eq_Tank_04" } do
			local player, character = addPerson(world, "Person" .. i)
			local vehicle = world.Vehicle.summonForTest(id, CFrame.new(TANK_AT))
			world.triggerSeat(player, seatOf(vehicle, "SeatDriver"))
			expect(world.seatOf(player)).toBe(seatOf(vehicle, "SeatDriver"))
			expect(character.PrimaryPart.Transparency).toBe(0)
			world.Vehicle.despawn(vehicle)
		end
	end)

	t.describe("탑승(교차 탑승 허용, 괴수 불가)", function()
		t.test("장갑차는 Config 인원까지만 좌석을 등록한다", function()
			local id = "Mil_Apc_T1"
			local world = newWorld(function(cfg)
				cfg.Stats[id].SeatCapacity = 2
			end)
			local vehicle = world.Vehicle.summonForTest(id, CFrame.new(TANK_AT))
			local seats = world.Vehicle.getSeats(vehicle)
			expect(#seats).toBe(2)
			expect(seats[1].Role).toBe("Driver")
			expect(seats[2].Role).toBe("Passenger")
			expect(seatOf(vehicle, "SeatP2").Disabled).toBe(true)
		end)

		t.test("군인이 민간 차량에, 민간인이 군 차량에 탈 수 있다(운전석·승객석)", function()
			for _, case in
				{
					{ faction = "Military", vehicle = "Civ_Vehicle_1" },
					{ faction = "Civilian", vehicle = "Mil_Tank_T1" },
				}
			do
				local world = newWorld()
				local events = record(world)
				local player = addPerson(world, "A", case.faction)
				local vehicle = world.Vehicle.summonForTest(case.vehicle, CFrame.new(TANK_AT))
				local driverSeat = seatOf(vehicle, "SeatDriver")
				world.triggerSeat(player, driverSeat)
				expect(world.seatOf(player)).toBe(driverSeat)
				expect(#events.Entered).toBe(1)
				expect(events.Entered[1][1]).toBe(player)
				expect(events.Entered[1][2]).toBe(vehicle)
				expect(events.Entered[1][3]).toBe("Driver")
				expect(events.Entered[1][4]).toBe(driverSeat)
				expect(world.Vehicle.getCounters().Boards).toBe(1)
				-- 승객석에도 다른 진영 사람이 탄다
				local other = addPerson(world, "B", if case.faction == "Military" then "Civilian" else "Military")
				local passengerSeat = seatOf(vehicle, "SeatP1")
				world.triggerSeat(other, passengerSeat)
				expect(world.seatOf(other)).toBe(passengerSeat)
				expect(events.Entered[2][3]).toBe("Passenger")
				local occupants = world.Vehicle.getOccupants(vehicle)
				expect(#occupants).toBe(2)
				expect(occupants[1].Player).toBe(player) -- 운전자 먼저
				expect(occupants[1].Role).toBe("Driver")
				expect(occupants[2].Seat).toBe(passengerSeat)
				local seats = world.Vehicle.getSeats(vehicle)
				expect(seats[1].Name).toBe("SeatDriver")
				expect(seats[1].Occupant).toBe(player)
				expect(seats[2].Occupant).toBe(other)
			end
		end)

		t.test("괴수는 탈 수 없다(WrongFaction, 좌석은 비어 있고 잠긴 채)", function()
			local world = newWorld()
			local monster = world.addPlayer("M")
			world.spawnMonster(monster, { monsterId = "Bio_Land_T1", position = NEAR_SEAT })
			local vehicle = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(TANK_AT))
			local seat = seatOf(vehicle, "SeatDriver")
			world.triggerSeat(monster, seat)
			expect(world.seatOf(monster)).toBeNil()
			expect(seat.Occupant).toBeNil()
			expect(seat.Disabled).toBe(true)
			expect(rejected(world, "WrongFaction")).toBe(1)
			expect(world.Vehicle.getCounters().Boards).toBe(0)
		end)

		t.test(
			"거절 사유마다 카운터가 세고 아무도 앉지 않는다(NoBody·NotAlive·SpawnHeld·TooFar·Occupied·AlreadySeated)",
			function()
				local world = newWorld()
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
				local other = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(Vector3.new(50, 22, 40)))
				local driver = seatOf(vehicle, "SeatDriver")

				local ghost = world.addPlayer("Ghost") -- 캐릭터 없음
				world.triggerSeat(ghost, driver)
				expect(rejected(world, "NoBody")).toBe(1)

				local dead = addPerson(world, "Dead")
				world.setPhase(dead, "Dead")
				world.triggerSeat(dead, driver)
				expect(rejected(world, "NotAlive")).toBe(1)
				world.setPhase(dead, "Alive")

				world.setSpawnHeld(true)
				world.triggerSeat(dead, driver)
				expect(rejected(world, "SpawnHeld")).toBe(1)
				world.setSpawnHeld(false)

				local far = addPerson(world, "Far", "Military", NEAR_SEAT + Vector3.new(0, 0, 200))
				world.triggerSeat(far, driver)
				expect(rejected(world, "TooFar")).toBe(1)
				-- 경계: 좌석에서 MaxDistance 이내는 통과한다
				local edge = addPerson(
					world,
					"Edge",
					"Military",
					driver.Position + Vector3.new(world.cfg.Board.MaxDistance - 0.5, 0, 0)
				)
				world.triggerSeat(edge, driver)
				expect(world.seatOf(edge)).toBe(driver)

				local late = addPerson(world, "Late")
				world.triggerSeat(late, driver)
				expect(rejected(world, "Occupied")).toBe(1)
				expect(world.seatOf(late)).toBeNil()

				-- 이미 어떤 좌석에 앉은 사람이 다른 좌석을 요청
				world.moveCharacter(edge.Character, other:FindFirstChild("SeatDriver").Position)
				world.triggerSeat(edge, other:FindFirstChild("SeatDriver"))
				expect(rejected(world, "AlreadySeated")).toBe(1)
				expect(world.seatOf(edge)).toBe(driver)
				expect(world.Vehicle.getCounters().Boards).toBe(1)
			end
		)

		t.test("파괴된 차량(내구도 0)은 탈 수 없다(Destroyed)", function()
			local world = newWorld()
			local player = addPerson(world, "A")
			local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
			world.Vehicle.damage(vehicle, 1e9, { Kind = "Environment" })
			world.triggerSeat(player, seatOf(vehicle, "SeatDriver")) -- 프롬프트가 꺼져 있어도 서버가 다시 판정한다
			expect(rejected(world, "Destroyed")).toBe(1)
			expect(world.seatOf(player)).toBeNil()
		end)

		t.test(
			"DriverOwnerOnly 가 켜지면 소유자 있는 차량의 운전석은 소유자만(DriverReserved), 승객석은 누구나",
			function()
				local world = newWorld(function(section)
					section.Board.DriverOwnerOnly = true
				end)
				local owner = addPerson(world, "Owner", "Military", NEAR_SEAT + Vector3.new(30, 0, 0))
				local stranger = addPerson(world, "Stranger")
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT), { Owner = owner })
				world.triggerSeat(stranger, seatOf(vehicle, "SeatDriver"))
				expect(rejected(world, "DriverReserved")).toBe(1)
				world.triggerSeat(stranger, seatOf(vehicle, "SeatP1"))
				expect(world.seatOf(stranger)).toBe(seatOf(vehicle, "SeatP1"))
			end
		)
	end)

	t.describe("접촉 앉기 차단·승인 없는 점유", function()
		t.test("좌석은 비어 있는 동안 늘 Disabled 라서 걸어가 닿아도 앉지 못한다", function()
			local world = newWorld()
			local player = addPerson(world, "A")
			local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
			for _, name in { "SeatDriver", "SeatP1" } do
				expect(seatOf(vehicle, name).Disabled).toBe(true)
				expect(world.touchSit(player, seatOf(vehicle, name))).toBe(false)
			end
			expect(world.seatOf(player)).toBeNil()
			-- 탑승 뒤 하차하면 다시 잠긴다
			world.triggerSeat(player, seatOf(vehicle, "SeatDriver"))
			world.leaveSeat(player)
			expect(seatOf(vehicle, "SeatDriver").Disabled).toBe(true)
			expect(world.touchSit(player, seatOf(vehicle, "SeatDriver"))).toBe(false)
		end)

		t.test(
			"엔진이 Disabled 를 무시하고 앉혀도(승인 없음) 즉시 내려놓고 Entered 는 없다",
			function()
				local world = newWorld(nil, { sitIgnoresDisabled = true })
				local events = record(world)
				local player, _, humanoid = addPerson(world, "A")
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
				local seat = seatOf(vehicle, "SeatDriver")
				seat:Sit(humanoid) -- 접촉 앉기·클라이언트 우회를 흉내(Triggered 를 거치지 않음)
				expect(world.seatOf(player)).toBeNil()
				expect(seat.Occupant).toBeNil()
				expect(#events.Entered).toBe(0)
				expect(#events.Exited).toBe(0)
				expect(rejected(world, "Unauthorized")).toBe(1)
				expect(world.Vehicle.getCounters().Boards).toBe(0)
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil()
				expect(seat.Disabled).toBe(true)
			end
		)
	end)

	t.describe("앉히기가 늦게 처리되는 경우", function()
		t.test(
			"seat:Sit 가 그 구간에서 끝나지 않으면 잠시 뒤 승인을 거두고 좌석을 다시 잠근다",
			function()
				local world = newWorld()
				local player = addPerson(world, "A")
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
				local seat = seatOf(vehicle, "SeatDriver")
				seat.Sit = function() end -- 엔진이 아직 앉히지 않았다
				world.triggerSeat(player, seat)
				expect(seat.Disabled).toBe(false) -- 승인 직후에는 풀려 있다
				expect(world.Vehicle.getCounters().Boards).toBe(0)
				world.step(world.cfg.Board.ReseatLockSeconds + 0.5)
				expect(seat.Disabled).toBe(true)
				expect(world.seatOf(player)).toBeNil()
			end
		)
	end)

	t.describe("앉는 중인 좌석에 두 번째 요청(승인 덮어쓰기 방지)", function()
		t.test(
			"승인된 A 가 앉는 중이면 B 의 요청은 Occupied 로 거절되고, 뒤늦게 A 의 점유가 오면 A 가 정상 탑승한다",
			function()
				local world = newWorld()
				local events = record(world)
				local a, _, humanoidA = addPerson(world, "A")
				local b = addPerson(world, "B")
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
				local seat = seatOf(vehicle, "SeatDriver")
				local realSit = seat.Sit
				seat.Sit = function() end -- 엔진이 점유를 한 프레임 늦게 반영한다
				world.triggerSeat(a, seat)
				world.triggerSeat(b, seat) -- 같은 구간의 두 번째 요청
				world.triggerSeat(a, seat) -- 본인의 연타도 승인을 다시 쓰지 않는다
				expect(rejected(world, "Occupied")).toBe(1)
				expect(rejected(world, "Locked")).toBe(1)
				seat.Sit = realSit
				realSit(seat, humanoidA) -- 엔진이 뒤늦게 A 를 앉힌다
				expect(world.seatOf(a)).toBe(seat)
				expect(world.seatOf(b)).toBeNil()
				expect(rejected(world, "Unauthorized")).toBe(0)
				expect(#events.Entered).toBe(1)
				expect(events.Entered[1][1]).toBe(a)
				expect(#events.Exited).toBe(0)
				expect(world.Vehicle.getCounters().Boards).toBe(1)
			end
		)

		t.test(
			"앉히기가 끝내 안 되면 승인이 만료되어 다른 사람이 다시 탈 수 있다",
			function()
				local world = newWorld()
				local a = addPerson(world, "A")
				local b = addPerson(world, "B")
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
				local seat = seatOf(vehicle, "SeatDriver")
				local realSit = seat.Sit
				seat.Sit = function() end
				world.triggerSeat(a, seat)
				world.step(world.cfg.Board.ReseatLockSeconds + 0.5)
				expect(seat.Disabled).toBe(true)
				seat.Sit = realSit
				world.triggerSeat(b, seat)
				expect(world.seatOf(b)).toBe(seat)
				expect(rejected(world, "Occupied")).toBe(0)
			end
		)
	end)

	t.describe("운전자 네트워크 소유권·Attribute", function()
		t.test(
			"운전석에 앉으면 소유권이 운전자에게, 승객은 그대로, 내리면 서버로 돌아온다",
			function()
				local world = newWorld()
				local events = record(world)
				local driver = addPerson(world, "D")
				local passenger = addPerson(world, "P")
				local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
				world.triggerSeat(passenger, seatOf(vehicle, "SeatP1"))
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil()
				expect(vehicle:GetAttribute("VehicleDriver")).toBeNil()
				world.triggerSeat(driver, seatOf(vehicle, "SeatDriver"))
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBe(driver)
				expect(vehicle:GetAttribute("VehicleDriver")).toBe(driver.UserId)
				expect(world.Vehicle.getVehicleInfo(vehicle).DriverUserId).toBe(driver.UserId)
				world.leaveSeat(driver)
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil()
				expect(vehicle:GetAttribute("VehicleDriver")).toBeNil()
				expect(world.Vehicle.getVehicleInfo(vehicle).DriverUserId).toBeNil()
				-- 스스로 내린 것 = "Left", 승객은 그대로 앉아 있다
				expect(events.Exited[1][1]).toBe(driver)
				expect(events.Exited[1][3]).toBe("Driver")
				expect(events.Exited[1][4]).toBe("Left")
				expect(world.seatOf(passenger)).toBe(seatOf(vehicle, "SeatP1"))
				expect(seatOf(vehicle, "SeatDriver").Disabled).toBe(true)
			end
		)

		t.test("운전자가 죽으면 Exited 사유는 Died, 소유권도 서버로", function()
			local world = newWorld()
			local events = record(world)
			local driver, model = addPerson(world, "D")
			local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
			world.triggerSeat(driver, seatOf(vehicle, "SeatDriver"))
			world.setHealth(model, 0)
			expect(events.Exited[1][4]).toBe("Died")
			expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil()
			expect(vehicle:GetAttribute("VehicleDriver")).toBeNil()
			expect(world.Vehicle.getCounters().Boards).toBe(1)
		end)

		t.test("소유권 부여 실패(오류)가 나도 탑승은 확정된다", function()
			local world = newWorld(nil, { strictNetworkOwner = true })
			local driver = addPerson(world, "D")
			local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
			vehicle.PrimaryPart.Anchored = true -- 앵커된 파트는 SetNetworkOwner 가 오류를 던진다
			world.triggerSeat(driver, seatOf(vehicle, "SeatDriver"))
			expect(world.seatOf(driver)).toBe(seatOf(vehicle, "SeatDriver"))
			expect(world.Vehicle.getVehicleInfo(vehicle).DriverUserId).toBe(driver.UserId)
			expect(#world.taskErrors).toBe(0)
		end)
	end)

	t.describe("하차(Vehicle.Exit·eject)", function()
		-- 전차 중심·방향·반 크기로 순수 후보를 다시 계산한다(서비스가 같은 입력으로 부른다)
		local function candidates(world, vehicle)
			local rules = world.load("Shared/Logic/VehicleRules")
			local box, size = vehicle:GetBoundingBox()
			local look = vehicle.PrimaryPart.CFrame.LookVector
			return rules.exitCandidates(
				world.cfg,
				{ x = box.Position.X, y = box.Position.Y, z = box.Position.Z },
				{ x = look.X, z = look.Z },
				{ w = size.X / 2, h = size.Y / 2, l = size.Z / 2 }
			)
		end

		local function boardedDriver(world)
			local player = addPerson(world, "D")
			local vehicle = world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT))
			world.triggerSeat(player, seatOf(vehicle, "SeatDriver"))
			return player, vehicle
		end

		t.test(
			"Vehicle.Exit: 안전한 위치(첫 후보)로 내려놓고, 순서는 SeatWeld 제거 → Sit false → 이동, 사유 Eject",
			function()
				local world = newWorld()
				local events = record(world)
				local player, vehicle = boardedDriver(world)
				world.clearVehicleLog()
				world.exitVehicle(player)
				expect(world.seatOf(player)).toBeNil()
				local expected = candidates(world, vehicle)[1].Position
				local root = player.Character:FindFirstChild("HumanoidRootPart").Position
				expect(root.X).toBeNear(expected.x, 1e-6)
				expect(root.Y).toBeNear(expected.y, 1e-6)
				expect(root.Z).toBeNear(expected.z, 1e-6)
				expect(events.Exited[1][4]).toBe("Eject")
				local kinds = {}
				for _, entry in world.vehicleLog do
					if entry.Kind == "SeatWeldRemoved" or entry.Kind == "SitSet" or entry.Kind == "Pivot" then
						table.insert(kinds, entry.Kind)
					end
				end
				expect(kinds).toEqual({ "SeatWeldRemoved", "SitSet", "Pivot" })
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil()
			end
		)

		t.test("후보가 막혀 있으면 다음 후보, 모두 막히면 Top(차체 위)", function()
			local world = newWorld()
			local player, vehicle = boardedDriver(world)
			local list = candidates(world, vehicle)
			world.addBlocker(Vector3.new(list[1].Position.x, list[1].Position.y, list[1].Position.z))
			world.exitVehicle(player)
			local root = player.Character:FindFirstChild("HumanoidRootPart").Position
			expect(root.X).toBeNear(list[2].Position.x, 1e-6) -- Left
			-- 모든 후보 막힘 → Top
			local world2 = newWorld()
			local player2, vehicle2 = boardedDriver(world2)
			for _, candidate in candidates(world2, vehicle2) do
				world2.addBlocker(Vector3.new(candidate.Position.x, candidate.Position.y, candidate.Position.z))
			end
			world2.exitVehicle(player2)
			local top = candidates(world2, vehicle2)[5]
			expect(top.Name).toBe("Top")
			local root2 = player2.Character:FindFirstChild("HumanoidRootPart").Position
			expect(root2.Y).toBeNear(top.Position.y, 1e-6)
			-- 후보 검사는 차량과 그 캐릭터를 제외한다
			local call = world2.partBoundsBoxCalls[1]
			expect(call.FilterType).toBe(world2.Enum.RaycastFilterType.Exclude)
			expect(call.Filter[1]).toBe(vehicle2)
		end)

		t.test(
			"Vehicle.Exit 에 인자가 있으면 무시하고, 좌석에 안 앉았으면 아무 일도 없다",
			function()
				local world = newWorld()
				local player, vehicle = boardedDriver(world)
				world.exitVehicle(player, "extra")
				expect(world.seatOf(player)).toBe(seatOf(vehicle, "SeatDriver"))
				local idle = addPerson(world, "Idle")
				world.exitVehicle(idle)
				expect(world.seatOf(idle)).toBeNil()
				expect(#world.taskErrors).toBe(0)
				-- 차량이 아닌 좌석(예: 벤치)에 앉은 사람은 서버가 내려놓지 않는다
				local bench = world.addSeat(Vector3.new(0, 5, 0))
				world.seat(idle, bench)
				world.exitVehicle(idle)
				expect(world.seatOf(idle)).toBe(bench)
			end
		)

		t.test(
			"방금 내려놓은 사람은 ReseatLockSeconds 동안 어떤 좌석에도 못 앉는다(Locked)",
			function()
				local world = newWorld()
				local player, vehicle = boardedDriver(world)
				world.exitVehicle(player)
				world.moveCharacter(player.Character, NEAR_SEAT)
				world.triggerSeat(player, seatOf(vehicle, "SeatP1"))
				expect(world.seatOf(player)).toBeNil()
				expect(rejected(world, "Locked")).toBe(1)
				world.step(world.cfg.Board.ReseatLockSeconds + 0.5)
				world.triggerSeat(player, seatOf(vehicle, "SeatP1"))
				expect(world.seatOf(player)).toBe(seatOf(vehicle, "SeatP1"))
			end
		)

		t.test("밀폐 장비에서 점프로 내려도 차체 옆으로 이동한다", function()
			local world = newWorld()
			local player, vehicle = boardedDriver(world)
			world.leaveSeat(player)
			expect(world.seatOf(player)).toBeNil()
			expect(player.Character.PrimaryPart.Position.X > TANK_AT.X + vehicle.PrimaryPart.Size.X / 2).toBe(true)
		end)

		t.test("민간 차량에서 점프로 내리면 재탑승 잠금이 없다", function()
			local world = newWorld()
			local player = addPerson(world, "Driver")
			local vehicle = world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(TANK_AT))
			local driver = seatOf(vehicle, "SeatDriver")
			world.triggerSeat(player, driver)
			expect(world.seatOf(player)).toBe(driver)
			world.leaveSeat(player)
			world.triggerSeat(player, driver)
			expect(world.seatOf(player)).toBe(driver)
		end)

		t.test("VehicleService.eject: 앉아 있으면 true(사유 전달), 아니면 false", function()
			local world = newWorld()
			local events = record(world)
			local player = boardedDriver(world)
			expect(world.Vehicle.eject(player, "Check")).toBe(true)
			expect(events.Exited[1][4]).toBe("Check")
			expect(world.Vehicle.eject(player)).toBe(false)
		end)
	end)
end
