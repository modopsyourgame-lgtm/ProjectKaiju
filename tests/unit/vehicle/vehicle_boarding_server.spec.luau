--!nonstrict
return function(t)
	local World = require("../../support/ServiceWorld")
	local math3d = require("../../support/MapWorld")
	local V, C = math3d.Vector3, math3d.CFrame
	local function setup()
		local world = World.new({
			services = { "FactionService", "RelationService", "VehicleService" },
			vehicle = true,
			config = {
				Debug = function(c)
					c.Vehicle.SkipDefaultVehicles = true
				end,
			},
		})
		assert(world.init() == nil, "탑승 시험 세계 초기화 실패")
		world.start()
		local service = world.Services.VehicleService
		local vehicle = service.summonForTest("Mil_Heli_T1", C.new(0, 20, 0))
		local point = vehicle.PrimaryPart.Position + V.new(0, 0, -vehicle.PrimaryPart.Size.Z / 2)
		local function person(name)
			local p = world.addPlayer(name)
			world.addHuman(p, { faction = "Military", position = point + V.new(0, 0, -3) })
			return p
		end
		return world, service, vehicle, point, person
	end
	t.test("좌석 점유 확정 전 중복 요청은 다른 빈 좌석도 예약하지 않는다", function()
		local world, service, vehicle, point, person = setup()
		local a = person("A")
		vehicle.SeatP1.Sit = function() end
		t.expect({ service.board(a, vehicle, "Passenger", point) }).toEqual({ true, "Ok" })
		t.expect({ service.board(a, vehicle, "Passenger", point) }).toEqual({ false, "Locked" })
		world.advance(world.Config.Vehicle.Board.ReseatLockSeconds + 0.1)
		t.expect({ service.board(a, vehicle, "Driver", point) }).toEqual({ true, "Ok" })
	end)
	t.test(
		"차체 끝을 조준해 탑승하고, 사용 중 운전석을 거부하며 F는 다음 빈 좌석으로 옮긴다",
		function()
			local world, service, vehicle, point, person = setup()
			local a, b = person("A"), person("B")
			t.expect({ service.board(a, vehicle, "Driver", point) }).toEqual({ true, "Ok" })
			t.expect({ service.board(b, vehicle, "Driver", point) }).toEqual({ false, "Occupied" })
			t.expect({ service.board(b, vehicle, "Passenger", point) }).toEqual({ true, "Ok" })
			local humanoid = b.Character:FindFirstChildOfClass("Humanoid")
			local before = humanoid.SeatPart
			t.expect({ service.board(b, vehicle, "Passenger", nil) }).toEqual({ true, "Ok" })
			t.expect(humanoid.SeatPart == before).toBe(false)
			t.expect(humanoid.SeatPart.Parent).toBe(vehicle)
			t.expect(humanoid.SeatPart.Name).toBe("SeatP2")
			t.expect(service.getVehicleInfo(vehicle).DriverUserId).toBe(a.UserId)
			t.expect(#world.taskErrors).toBe(0)
		end
	)
	t.test("서버가 먼 거리·벽·잘못된 조준점·괴수의 요청을 거부한다", function()
		local world, service, vehicle, point, person = setup()
		local a = person("A")
		world.moveCharacter(a.Character, point + V.new(0, 0, -100))
		t.expect({ service.board(a, vehicle, "Driver", point) }).toEqual({ false, "TooFar" })
		world.moveCharacter(a.Character, point + V.new(0, 0, -3))
		local wall = world.newInstance("Part", "Wall")
		world.setRaycastHandler(function()
			return { Instance = wall, Position = point }
		end)
		t.expect({ service.board(a, vehicle, "Driver", point) }).toEqual({ false, "Blocked" })
		world.setRaycastHandler(function()
			return false
		end)
		t.expect({ service.board(a, vehicle, "Driver", V.new(0 / 0, 0, 0)) }).toEqual({ false, "Blocked" })
		t.expect({ service.board(a, vehicle, "Driver", point + V.new(0, 0, -100)) }).toEqual({ false, "Blocked" })
		local monster = world.addPlayer("Monster")
		world.spawnMonster(monster, { monsterId = "Bio_Land_T1", position = point })
		t.expect({ service.board(monster, vehicle, "Driver", point) }).toEqual({ false, "WrongFaction" })
	end)
end
