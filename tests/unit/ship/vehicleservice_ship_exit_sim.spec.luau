--!nonstrict
-- VehicleService 함선 갑판 하차 시뮬레이션 스펙(실제 VehicleService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-7a.md §3.6 하차, D-183.
-- 지상 하차 위치(차체 옆 땅 위)는 함선에서 물에 빠진다 → 함선은 내리는 좌석 곁 갑판 위(VehicleRules.deckExitCandidates 순서: Right·Left·Back·Front, 높이 = 좌석 + Lift)로 내린다.
--   빈 곳이 있는 첫 후보, 모두 막히면 마지막 후보. 하차 경로(Vehicle.Exit·파괴·강제 정지·소환 교체 디스폰)는 모두 같은 위치 규칙을 쓴다. 지상 차량은 6a 그대로다.
-- 순수 후보 계산(좌표·순서·오류)은 vehiclerules_ship.spec. 여기서는 연결부가 좌석 위치·차체 방향·막힘 검사를 어떻게 넘기고 적용하는가를 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local DESTROYER, BATTLESHIP = "Mil_Destroyer_T1", "Mil_Battleship_T1"

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, ship = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Ship
		world.Rules = world.load("Shared/Logic/VehicleRules")
		return world
	end

	local function rootOf(player)
		return player.Character:FindFirstChild("HumanoidRootPart").Position
	end

	-- 좌석 기준 갑판 후보 위치(서버와 같은 입력: 좌석 위치·차체 앞 방향의 수평 성분)
	local function candidates(world, ship, seatName)
		local seat = ship:FindFirstChild(seatName or "SeatDriver")
		local look = ship.PrimaryPart.CFrame.LookVector
		local out = {}
		for _, candidate in
			world.Rules.deckExitCandidates(
				world.cfg.Exit,
				{ x = seat.Position.X, y = seat.Position.Y, z = seat.Position.Z },
				{ x = look.X, z = look.Z }
			)
		do
			out[candidate.Name] = Vector3.new(candidate.Position.x, candidate.Position.y, candidate.Position.z)
		end
		return out
	end

	local function near(vector, expected)
		expect(vector.X).toBeNear(expected.X, 1e-6)
		expect(vector.Y).toBeNear(expected.Y, 1e-6)
		expect(vector.Z).toBeNear(expected.Z, 1e-6)
	end

	t.describe("갑판 하차 위치", function()
		for _, vehicleId in { DESTROYER, BATTLESHIP } do
			t.test(
				vehicleId
					.. ": 하차 요청(Vehicle.Exit)은 좌석 곁 갑판 위 첫 후보(Right)로 내리고 물 높이 위다",
				function()
					local world = newWorld()
					local ship = world.addShip({ VehicleId = vehicleId })
					local expected = candidates(world, ship.Vehicle)
					world.exitVehicle(ship.Player)
					expect(world.seatOf(ship.Player)).toBeNil()
					local root = rootOf(ship.Player)
					near(root, expected.Right)
					expect(root.Y).toBeGreaterThan(world.waterY())
					expect(root.Y).toBeNear(
						ship.Vehicle:FindFirstChild("SeatDriver").Position.Y + world.cfg.Exit.Lift,
						1e-6
					)
				end
			)
		end

		t.test("승객도 자기 좌석 곁에 내린다(운전석 곁이 아니라)", function()
			local world = newWorld()
			local ship = world.addShip({ Driver = false })
			local rider = world.addTarget({ Kind = "Seated", Vehicle = ship, Seat = "SeatP2", Faction = "Military" })
			expect(rider.Seated).toBe(true)
			local expected = candidates(world, ship.Model, "SeatP2")
			world.exitVehicle(rider.Player)
			near(rootOf(rider.Player), expected.Right)
		end)

		t.test(
			"차체 방향을 따른다: 서쪽을 보는 배(Yaw 90)는 오른쪽 후보가 반대편에 놓인다",
			function()
				local world = newWorld()
				local east = world.addShip({ Yaw = 270 })
				local west = world.addShip({
					Yaw = 90,
					Position = Vector3.new(1000, world.hullCenterY(DESTROYER), 600),
				})
				local eastRight, westRight =
					candidates(world, east.Vehicle).Right, candidates(world, west.Vehicle).Right
				local eastSeat = east.Vehicle:FindFirstChild("SeatDriver").Position
				local westSeat = west.Vehicle:FindFirstChild("SeatDriver").Position
				expect((eastRight - eastSeat).Z * (westRight - westSeat).Z).toBeLessThan(0)
				world.exitVehicle(east.Player)
				world.exitVehicle(west.Player)
				near(rootOf(east.Player), eastRight)
				near(rootOf(west.Player), westRight)
			end
		)

		t.test(
			"첫 후보가 막혀 있으면 다음 후보(Left)로, 둘 다 막히면 Back 으로 내린다",
			function()
				local world = newWorld()
				local ship = world.addShip()
				local expected = candidates(world, ship.Vehicle)
				local blocker = world.addBlocker(expected.Right, Vector3.new(1, 6, 1))
				world.exitVehicle(ship.Player)
				near(rootOf(ship.Player), expected.Left)

				local second = world.addShip({ Position = Vector3.new(1000, world.hullCenterY(DESTROYER), 600) })
				local others = candidates(world, second.Vehicle)
				world.addBlocker(others.Right, Vector3.new(1, 6, 1))
				world.addBlocker(others.Left, Vector3.new(1, 6, 1))
				world.exitVehicle(second.Player)
				near(rootOf(second.Player), others.Back)
				world.removeBlocker(blocker)
			end
		)

		t.test("모든 후보가 막히면 마지막 후보(Front)로 내린다", function()
			local world = newWorld()
			local ship = world.addShip()
			local expected = candidates(world, ship.Vehicle)
			for _, name in world.cfg.Exit.Candidates do
				world.addBlocker(expected[name], Vector3.new(1, 6, 1))
			end
			world.exitVehicle(ship.Player)
			near(rootOf(ship.Player), expected.Front)
		end)

		t.test(
			"자기 배 파트는 막힘으로 보지 않는다(포탑·선체 위에 선 자리도 비어 있다)",
			function()
				local world = newWorld()
				local ship = world.addShip()
				local expected = candidates(world, ship.Vehicle)
				world.exitVehicle(ship.Player)
				near(rootOf(ship.Player), expected.Right)
				expect(#world.partBoundsBoxCalls).toBeGreaterThan(0)
				local call = world.partBoundsBoxCalls[1]
				expect(table.find(call.Filter, ship.Vehicle)).never.toBeNil() -- 자기 배는 제외 목록에 있다
			end
		)
	end)

	t.describe("모든 하차 경로가 같은 위치 규칙을 쓴다", function()
		t.test(
			"파괴(탑승자 Eject 설정)·점검 강제 정지·소환 교체 디스폰 모두 갑판 위로 내린다",
			function()
				-- 파괴
				local destroyed = newWorld({
					Vehicle = function(section)
						section.Destroy.OccupantFate = "Eject"
					end,
				})
				local first = destroyed.addShip()
				local firstSpots = candidates(destroyed, first.Vehicle)
				destroyed.Vehicle.damage(first.Vehicle, 1e9, { Kind = "Explosion", Source = "Test" })
				expect(destroyed.seatOf(first.Player)).toBeNil()
				near(rootOf(first.Player), firstSpots.Right)

				-- 점검 강제 정지(수면 높이 이탈)
				local checked = newWorld()
				local second = checked.addShip()
				local start = second.Vehicle:GetPivot().Position
				checked.moveVehicle(second.Vehicle, start + Vector3.new(0, 100, 0))
				checked.stepShip()
				expect(checked.seatOf(second.Player)).toBeNil()
				near(rootOf(second.Player), candidates(checked, second.Vehicle).Right) -- 되돌린 뒤의 좌석 위치 기준

				-- 소환 교체 디스폰
				local replaced = newWorld({
					Vehicle = function(section)
						section.Summon.Cooldown = 0
					end,
				})
				local captain = replaced.addShipCaptain("C")
				expect(replaced.Vehicle.summon(captain, DESTROYER)).toBe(true)
				local old = replaced.vehicles()[1]
				expect(replaced.boardVehicle(captain, old, "SeatDriver")).toBe(true)
				local oldSpots = candidates(replaced, old)
				expect(replaced.Vehicle.summon(captain, BATTLESHIP)).toBe(true)
				expect(replaced.seatOf(captain)).toBeNil()
				near(rootOf(captain), oldSpots.Right)
			end
		)

		t.test(
			"서버가 위치를 정해 준 경우(at)는 그 위치를 쓴다: 복구 불가 위치의 배는 갑판 규칙을 쓰지 않는다",
			function()
				local world = newWorld()
				local start = Vector3.new(900, world.hullCenterY(DESTROYER), 300)
				local ship = world.addShip({ Position = start })
				world.moveVehicle(ship.Vehicle, Vector3.new(0 / 0, start.Y, start.Z))
				world.stepShip()
				local root = rootOf(ship.Player)
				expect(root.X).toBeNear(start.X, 1e-6) -- 마지막 정상 위치(Invalid 복구) 위
				expect(root.Y).toBeGreaterThan(start.Y)
			end
		)
	end)

	t.describe("지상 차량의 하차는 그대로다(6a)", function()
		t.test("전차에서 내리면 6a 후보 규칙(차체 둘레·땅 위)의 첫 후보로 내린다", function()
			local world = newWorld()
			local tank = world.addDrivenVehicle({ VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, 22, 0) })
			local boxCFrame, boxSize = tank.Vehicle:GetBoundingBox()
			local look = tank.Vehicle.PrimaryPart.CFrame.LookVector
			local expected = world.Rules.exitCandidates(
				world.Config.Vehicle,
				{ x = boxCFrame.Position.X, y = boxCFrame.Position.Y, z = boxCFrame.Position.Z },
				{ x = look.X, z = look.Z },
				{ w = boxSize.X / 2, h = boxSize.Y / 2, l = boxSize.Z / 2 }
			)[1].Position
			world.exitVehicle(tank.Player)
			near(rootOf(tank.Player), Vector3.new(expected.x, expected.y, expected.z))
		end)
	end)
end
