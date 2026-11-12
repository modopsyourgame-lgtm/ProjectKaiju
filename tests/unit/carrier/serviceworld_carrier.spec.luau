--!nonstrict
-- 시험 지원 ServiceWorld 의 7단계(7b) 확장 스펙: opts.carrier(7a 함선·6c 항공 부품 자동 켜기·기본 동작 불변)·opts.patches·항모 핸들(addCarrier)·갑판 기준 좌표(deckPadWorld·deckSpawnWorld)·
-- 갑판에 서기(standOnDeck)·항모 속도·수리 시계(stepRepair)·Oversized 주입·스폰 흐름(가짜 SpawnService 의 오버라이드 호출·진짜 SpawnService 의 사망→부활 CFrame 기록).
-- 갑판 서버 시뮬레이션 스펙(vehicleservice_deck_*·spawnchoiceservice_sim·carrier_flow_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-7b.md §9.1. 세계와 무관한 부분은 carrierworld.spec, 클라이언트는 clientworld_carrier.spec.)
-- 이 스펙은 VehicleService 의 갑판 구현(deck-server)에 기대지 않는다: 소환 흐름은 deck-server 스펙이 본다(여기서는 갑판 지원 도우미만). carrierId 처럼 서버 구현이 있어야 값이 나오는 것은 있을 때만 확인한다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local CarrierWorld = require("../../support/CarrierWorld")
	local ShipWorld = require("../../support/ShipWorld")
	local AircraftWorld = require("../../support/AircraftWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local CARRIER, FIGHTER = "Mil_Carrier_T1", "Mil_Fighter_T1"
	local HELPERS = {
		"addCarrier",
		"carrierId",
		"deckPadWorld",
		"deckSpawnWorld",
		"standOnDeck",
		"setCarrierSpeed",
		"stepRepair",
		"oversizedAircraft",
		"spawnOverride",
		"spawnPlayer",
		"respawn",
		"spawnChoiceCalls",
		"carrierOpts",
	}

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(extra)
		local opts = { services = SERVICES, carrier = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function baseIds(world)
		local out = {}
		for _, base in world.fakes.MapService.plan.Bases do
			table.insert(out, base.Id)
		end
		return out
	end

	local function hasGetCarriers(world)
		return type(world.Services.VehicleService.getCarriers) == "function"
	end

	t.describe("opts.carrier 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("7b 도우미가 없다(6a·6b·6c·7a 부품만 켠 세계 포함)", function()
			for _, opts in
				{
					{ services = {} },
					{ services = {}, vehicle = true },
					{ services = {}, projectile = true },
					{ services = {}, aircraft = true },
					{ services = {}, ship = true },
					{ services = {}, ship = true, aircraft = true },
					{ services = {}, carrier = false },
				}
			do
				local world = ServiceWorld.new(opts)
				for _, key in HELPERS do
					expect(world[key]).toBeNil()
				end
			end
		end)

		t.test(
			"가짜 SpawnService 에 registerSpawnOverride 가 없고 addPlayer 는 스폰용 플레이어를 만들지 않는다",
			function()
				local world = ServiceWorld.new({ services = SERVICES, aircraft = true })
				expect(world.fakes.SpawnService.registerSpawnOverride).toBeNil()
				expect(world.addPlayer("P").LoadCharacterAsync).toBeNil()
			end
		)

		t.test(
			"opts.patches 는 모듈 경로로 읽은 직후의 반환 표를 고친다(7b 와 무관하게 쓸 수 있다)",
			function()
				local world = ServiceWorld.new({
					services = {},
					patches = {
						["Shared/Names"] = function(module)
							module.PatchMarker = "x"
						end,
					},
				})
				expect(world.load("Shared/Names").PatchMarker).toBe("x")
				expect(world.load("Shared/Config/Carrier").PatchMarker).toBeNil() -- 다른 모듈은 그대로
				expect(ServiceWorld.new({ services = {} }).load("Shared/Names").PatchMarker).toBeNil()
			end
		)
	end)

	t.describe("opts.carrier 옵션 해석", function()
		t.test(
			"함선·항공·6b·6a·5b·5a·4단계 부품을 같이 켜고 기본 기지는 지상·공군·해군 기지다",
			function()
				local world = newWorld()
				expect(world.addShip).toBeType("function") -- 7a
				expect(world.addAirPilot).toBeType("function") -- 6c
				expect(world.addGround).toBeType("function") -- 6b
				expect(world.summonVehicle).toBeType("function") -- 6a
				expect(world.addHuman).toBeType("function") -- 5b
				for _, key in HELPERS do
					expect(world[key]).never.toBeNil()
				end
				expect(baseIds(world)).toEqual({ "GroundBase", "AirBase", "BaseNaval" })
				expect(#world.fakes.MapService.plan.Bases[3].ShipSpawns).toBe(3)
			end
		)

		t.test("opts.ship·opts.aircraft·opts.projectile = false 와는 함께 못 쓴다", function()
			for _, opts in { { ship = false }, { aircraft = false }, { projectile = false } } do
				opts.carrier = true
				expect(function()
					ServiceWorld.new(opts)
				end).toThrow("opts.carrier")
			end
		end)

		t.test("carrier.vehicle.bases 로 기지를 바꿀 수 있다", function()
			local world =
				newWorld({ carrier = { vehicle = { bases = { AircraftWorld.groundBase(), ShipWorld.navalBase() } } } })
			expect(baseIds(world)).toEqual({ "GroundBase", "BaseNaval" })
		end)

		t.test("opts.ship 을 직접 주면 그 옵션이 우선한다(carrier 가 덮어쓰지 않는다)", function()
			local world = newWorld({
				ship = { vehicle = { bases = { ShipWorld.navalBase() } } },
				carrier = true,
			})
			expect(baseIds(world)[1]).toBe("BaseNaval")
		end)
	end)

	t.describe("addCarrier: 항모 핸들", function()
		t.test("기본: 운전자 없는 빈 항모(Kind Vehicle)가 바다 한가운데에 놓인다", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local model = carrier.Vehicle
			expect(carrier.Kind).toBe("Vehicle")
			expect(carrier.Seat).toBeNil()
			expect(carrier.CarrierModel).toBe(model)
			expect(carrier.Model).toBe(model)
			expect(model:GetAttribute("VehicleId")).toBe(CARRIER)
			expect(carrier.vehicleHealth()).toBe(world.Config.Vehicle.Stats[CARRIER].MaxHealth)
			expect(world.Services.VehicleService.isVehicle(model)).toBe(true)
			near(model:GetPivot().Position, ShipWorld.SEA_STAND.x, world.hullCenterY(CARRIER), ShipWorld.SEA_STAND.z)
			local look = model.PrimaryPart.CFrame.LookVector
			expect(look.X).toBeNear(1, 1e-6) -- 기본 Yaw 270 = 동쪽
			expect(look.Z).toBeNear(0, 1e-6)
		end)

		t.test("Owner 는 차량 소유자, Position·Yaw·Health 옵션이 그대로 적용된다", function()
			local world = newWorld()
			local player = world.addAirPilot("Owner")
			local carrier = world.addCarrier({
				Owner = player,
				Position = Vector3.new(700, 20, 100),
				Yaw = 90,
				Health = 5000,
			})
			expect(world.Services.VehicleService.getOwner(carrier.Vehicle)).toBe(player.UserId)
			near(carrier.Vehicle:GetPivot().Position, 700, 20, 100)
			expect(carrier.Vehicle.PrimaryPart.CFrame.LookVector.X).toBeNear(-1, 1e-6) -- Yaw 90 = 서쪽
			expect(carrier.vehicleHealth()).toBe(5000)
		end)

		t.test("Speed 옵션은 setCarrierSpeed 와 같다(앞 방향 수평 속도)", function()
			local world = newWorld()
			local carrier = world.addCarrier({ Yaw = 270, Speed = 12 })
			local velocity = carrier.Vehicle.PrimaryPart.AssemblyLinearVelocity
			near(velocity, 12, 0, 0)
		end)

		t.test("Driver = true 는 Owner 를 운전석에 앉힌다(Owner 가 없으면 오류)", function()
			local world = newWorld()
			expect(function()
				world.addCarrier({ Driver = true })
			end).toThrow("Owner")
			local player = world.addAirPilot("Captain")
			local carrier = world.addCarrier({ Owner = player, Driver = true })
			expect(carrier.Kind).toBe("Seated")
			expect(carrier.Seat.Name).toBe("SeatDriver")
			expect(carrier.Player).toBe(player)
			expect(carrier.Seated).toBe(true)
		end)

		t.test(
			"carrierId: 서버가 getCarriers 를 제공하면 그 식별자, 아니면 nil(핸들·모델 모두 받는다)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				if hasGetCarriers(world) then
					local info = world.Services.VehicleService.getCarriers()[1]
					expect(info.Model).toBe(carrier.Vehicle)
					expect(carrier.CarrierId).toBe(info.Id)
					expect(world.carrierId(carrier)).toBe(info.Id)
					expect(world.carrierId(carrier.Vehicle)).toBe(info.Id)
				else
					expect(carrier.CarrierId).toBeNil()
					expect(world.carrierId(carrier.Vehicle)).toBeNil()
				end
				expect(function()
					world.carrierId(42)
				end).toThrow("항모")
			end
		)
	end)

	t.describe("갑판 기준 좌표·갑판에 서기", function()
		-- 항모 (900, y, 300), Yaw 270 도(동쪽): 패드 1 로컬 (-10.5, 5) → 월드 (895, 289.5)
		t.test("deckPadWorld 는 항모의 지금 위치·방향으로 계산한다(Yaw 270)", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local y = carrier.Vehicle:GetPivot().Position.Y
			local deck = world.Config.Carrier.Deck
			local pad = world.deckPadWorld(carrier, 1)
			expect(pad.Id).toBe("DeckPad1")
			expect(pad.x).toBeNear(895, 1e-6)
			expect(pad.z).toBeNear(289.5, 1e-6)
			expect(pad.Y).toBeNear(y + 7 + deck.PadThickness, 1e-6)
			expect(pad.Yaw).toBeNear(270, 1e-6)
			local second = world.deckPadWorld(carrier.Vehicle, 2) -- 모델도 받는다. 로컬 (10.5, 45) → (855, 310.5)
			expect(second.x).toBeNear(855, 1e-6)
			expect(second.z).toBeNear(310.5, 1e-6)
			expect(world.deckPadWorld(carrier).Id).toBe("DeckPad1") -- 번호를 안 주면 1
		end)

		t.test("항모를 옮기고 돌리면 기준 좌표가 따라간다", function()
			local world = newWorld()
			local carrier = world.addCarrier({ Yaw = 0, Position = Vector3.new(100, 20, 200) })
			local pad = world.deckPadWorld(carrier, 2) -- Yaw 0: 로컬 (10.5, 45) 그대로 더한다
			expect(pad.x).toBeNear(110.5, 1e-6)
			expect(pad.z).toBeNear(245, 1e-6)
			expect(pad.Yaw).toBeNear(0, 1e-6)
			world.moveVehicle(carrier.Vehicle, Vector3.new(500, 30, -50))
			local moved = world.deckPadWorld(carrier, 2)
			expect(moved.x).toBeNear(510.5, 1e-6)
			expect(moved.z).toBeNear(-5, 1e-6)
			expect(moved.Y).toBeNear(30 + 7 + world.Config.Carrier.Deck.PadThickness, 1e-6)
		end)

		t.test(
			"deckSpawnWorld: 루트 높이 = 갑판 윗면 + HeightOffset, 방향(라디안) = 항모 방위",
			function()
				local world = newWorld()
				local carrier = world.addCarrier({ Yaw = 180, Position = Vector3.new(0, 10, 0) })
				local spawn = world.deckSpawnWorld(carrier, 1) -- 로컬 (-14, 66) → Yaw 180 이면 (14, -66)
				expect(spawn.Id).toBe("DeckSpawn1")
				near(spawn.Position, 14, 10 + 7 + world.Config.Carrier.Spawn.HeightOffset, -66)
				expect(math.abs(spawn.Yaw)).toBeNear(math.pi, 1e-6)
				expect(function()
					world.deckSpawnWorld(carrier, 99)
				end).toThrow("부활 지점")
			end
		)

		t.test(
			"standOnDeck: 번호를 주면 그 패드 위, 안 주면 항모 중심 위(루트 = 갑판 윗면 + STAND_RISE)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = world.addAirPilot("Soldier")
				local center = carrier.Vehicle:GetPivot().Position
				local target = world.standOnDeck(player, carrier, 1)
				near(target, 895, center.Y + 7 + CarrierWorld.STAND_RISE, 289.5)
				near(player.Character:GetPivot().Position, target.X, target.Y, target.Z)
				world.standOnDeck(player, carrier)
				near(player.Character:GetPivot().Position, center.X, center.Y + 7 + CarrierWorld.STAND_RISE, center.Z)
			end
		)

		t.test(
			"standOnDeck 는 두 패드 모두 소환 범위 안·높이 차 한도 안에 세우고 쓰기 기록에 남지 않는다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = world.addAirPilot("Soldier")
				local cfg = world.Config.Carrier.Deck
				local before = #world.rootWrites(player.Character)
				local stand = world.standOnDeck(player, carrier, 2)
				expect(#world.rootWrites(player.Character)).toBe(before)
				for index = 1, 2 do
					local pad = world.deckPadWorld(carrier, index)
					expect(math.sqrt((stand.X - pad.x) ^ 2 + (stand.Z - pad.z) ^ 2)).toBeLessThanOrEqual(
						cfg.SummonRange
					)
					expect(math.abs(stand.Y - pad.Y)).toBeLessThanOrEqual(cfg.MaxVerticalGap)
				end
			end
		)

		t.test("standOnDeck: 캐릭터가 없는 플레이어에게는 군대 캐릭터를 만든다", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = world.addPlayer("Fresh")
			expect(player.Character).toBeNil()
			local target = world.standOnDeck(player, carrier, 1)
			expect(world.Services.FactionService.getFaction(player)).toBe("Military")
			near(player.Character:GetPivot().Position, target.X, target.Y, target.Z)
		end)

		t.test("항모가 아닌 값·없는 패드 번호는 오류다", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = world.addAirPilot("Soldier")
			expect(function()
				world.standOnDeck(player, carrier, 3)
			end).toThrow("갑판 패드")
			expect(function()
				world.standOnDeck(player, nil, 1)
			end).toThrow("항모")
			local destroyer = world.addShip({ Driver = false }) -- 갑판이 없는 함선
			expect(function()
				world.deckPadWorld(destroyer, 1)
			end).toThrow("갑판")
		end)
	end)

	t.describe("setCarrierSpeed·stepRepair", function()
		t.test(
			"setCarrierSpeed: 앞 방향 수평 속력(Yaw 0 이면 -Z)·0 은 정지·기록에 안 남는다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier({ Yaw = 0 })
				local writes = #world.rootWrites(carrier.Vehicle)
				local velocity = world.setCarrierSpeed(carrier, 20)
				near(velocity, 0, 0, -20)
				near(carrier.Vehicle.PrimaryPart.AssemblyLinearVelocity, 0, 0, -20)
				near(world.setCarrierSpeed(carrier.Vehicle, 0), 0, 0, 0)
				expect(#world.rootWrites(carrier.Vehicle)).toBe(writes)
			end
		)

		t.test("setCarrierSpeed: 음수·비유한은 오류", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			for _, bad in { -1, math.huge, 0 / 0, "5" } do
				expect(function()
					world.setCarrierSpeed(carrier, bad)
				end).toThrow("속력")
			end
		end)

		t.test(
			"stepRepair: 기본은 수리 간격만큼 시계를 흘리고 Heartbeat 한 번(dt = 간격)",
			function()
				local world = newWorld()
				local interval = world.Config.Carrier.Repair.Interval
				local beats = {}
				world.RunService.Heartbeat:Connect(function(dt)
					table.insert(beats, dt)
				end)
				local before = world.serverTime
				world.stepRepair()
				expect(beats).toEqual({ interval })
				expect(world.serverTime - before).toBeNear(interval, 1e-9)
			end
		)

		t.test(
			"stepRepair(초): 간격 단위 걸음으로 그 시간만큼, 0 은 아무 일도 없다, 잘못된 값은 오류",
			function()
				local world = newWorld({
					config = {
						Carrier = function(section)
							section.Repair.Interval = 2
						end,
					},
				})
				local beats = 0
				world.RunService.Heartbeat:Connect(function()
					beats += 1
				end)
				world.stepRepair(6)
				expect(beats).toBe(3) -- 바꾼 간격 2 초 단위
				world.stepRepair(0)
				expect(beats).toBe(3)
				for _, bad in { -1, math.huge, "2" } do
					expect(function()
						world.stepRepair(bad)
					end).toThrow("시간")
				end
			end
		)
	end)

	t.describe("Oversized 주입", function()
		local function sizeOf(world, id)
			return world.load("Shared/Data/Vehicles").Info[id].Size
		end

		t.test("world.oversizedAircraft 는 그 세계만 바꾸고 되돌리는 함수를 준다", function()
			local world, other = newWorld(), newWorld()
			expect(sizeOf(world, FIGHTER)).toBe("Normal")
			local restore = world.oversizedAircraft(FIGHTER)
			expect(sizeOf(world, FIGHTER)).toBe("Oversized")
			expect(sizeOf(other, FIGHTER)).toBe("Normal")
			restore()
			expect(sizeOf(world, FIGHTER)).toBe("Normal")
			expect(function()
				world.oversizedAircraft("Nope")
			end).toThrow("Nope")
		end)

		t.test(
			"opts.patches = ServiceWorld.oversizedAircraft(ID) 는 모듈을 읽을 때 주입한다(세계를 만들 때부터)",
			function()
				local world = newWorld({ patches = ServiceWorld.oversizedAircraft({ FIGHTER, "Mil_Heli_T1" }) })
				expect(sizeOf(world, FIGHTER)).toBe("Oversized")
				expect(sizeOf(world, "Mil_Heli_T1")).toBe("Oversized")
				expect(sizeOf(world, "Mil_Tank_T1")).toBeNil() -- 항공기가 아닌 차량은 Size 가 없다
				expect(sizeOf(newWorld(), FIGHTER)).toBe("Normal")
			end
		)
	end)

	t.describe("스폰 흐름: 가짜 SpawnService", function()
		local function military(world, name)
			local player = world.addAirPilot(name or "Soldier")
			return player
		end

		t.test("registerSpawnOverride 가 더해진다: 알 수 없는 진영·함수 아님은 오류", function()
			local world = newWorld()
			local spawn = world.Services.SpawnService
			expect(spawn.registerSpawnOverride).toBeType("function")
			expect(function()
				spawn.registerSpawnOverride("Nope", function() end)
			end).toThrow("알 수 없는 진영")
			expect(function()
				spawn.registerSpawnOverride("Military", "x")
			end).toThrow("함수")
		end)

		t.test(
			"spawnOverride: 등록 순서대로 불러 처음 유효한 CFrame 을 돌려준다(nil·오류·잘못된 값은 다음으로)",
			function()
				local world = newWorld()
				local spawn = world.Services.SpawnService
				local player = military(world)
				local calls = {}
				local good = CFrame.new(1, 2, 3)
				spawn.registerSpawnOverride("Military", function()
					table.insert(calls, "nil")
					return nil
				end)
				spawn.registerSpawnOverride("Military", function()
					table.insert(calls, "error")
					error("boom")
				end)
				spawn.registerSpawnOverride("Military", function()
					table.insert(calls, "vector")
					return Vector3.new(1, 1, 1)
				end)
				spawn.registerSpawnOverride("Military", function()
					table.insert(calls, "nan")
					return CFrame.new(0 / 0, 0, 0)
				end)
				spawn.registerSpawnOverride("Military", function()
					table.insert(calls, "good")
					return good
				end)
				spawn.registerSpawnOverride("Military", function()
					table.insert(calls, "late")
					return CFrame.new(9, 9, 9)
				end)
				expect(world.spawnOverride(player)).toBe(good)
				expect(calls).toEqual({ "nil", "error", "vector", "nan", "good" })
			end
		)

		t.test("모두 실패하면 nil, 등록이 없거나 다른 진영 오버라이드만 있으면 nil", function()
			local world = newWorld()
			local spawn = world.Services.SpawnService
			local player = military(world)
			expect(world.spawnOverride(player)).toBeNil()
			spawn.registerSpawnOverride("Civilian", function()
				return CFrame.new(5, 5, 5)
			end)
			expect(world.spawnOverride(player)).toBeNil()
			spawn.registerSpawnOverride("Military", function()
				return nil
			end)
			expect(world.spawnOverride(player)).toBeNil()
		end)

		t.test("해제 함수는 자기 항목만 지운다", function()
			local world = newWorld()
			local spawn = world.Services.SpawnService
			local player = military(world)
			local first = CFrame.new(1, 1, 1)
			local second = CFrame.new(2, 2, 2)
			local unregisterFirst = spawn.registerSpawnOverride("Military", function()
				return first
			end)
			spawn.registerSpawnOverride("Military", function()
				return second
			end)
			expect(world.spawnOverride(player)).toBe(first)
			unregisterFirst()
			unregisterFirst() -- 두 번 불러도 다른 항목을 지우지 않는다
			expect(world.spawnOverride(player)).toBe(second)
		end)

		t.test(
			"spawnChoiceCalls 는 오버라이드가 불린 기록(플레이어·진영·결과·오류)을 남긴다",
			function()
				local world = newWorld()
				local spawn = world.Services.SpawnService
				local player = military(world)
				local cframe = CFrame.new(4, 5, 6)
				spawn.registerSpawnOverride("Military", function()
					error("boom")
				end)
				spawn.registerSpawnOverride("Military", function()
					return cframe
				end)
				expect(#world.spawnChoiceCalls).toBe(0)
				world.spawnOverride(player)
				expect(#world.spawnChoiceCalls).toBe(2)
				local failed, passed = world.spawnChoiceCalls[1], world.spawnChoiceCalls[2]
				expect(failed.Player).toBe(player)
				expect(failed.Faction).toBe("Military")
				expect(failed.Ok).toBe(false)
				expect(failed.Error).toContain("boom")
				expect(passed.Ok).toBe(true)
				expect(passed.Result).toBe(cframe)
			end
		)

		t.test("진짜 SpawnService 가 아니므로 spawnPlayer·respawn 은 오류다", function()
			local world = newWorld()
			local player = military(world)
			expect(function()
				world.respawn(player)
			end).toThrow("진짜 SpawnService")
			expect(function()
				world.spawnPlayer(player)
			end).toThrow("진짜 SpawnService")
		end)
	end)

	t.describe("스폰 흐름: 진짜 SpawnService", function()
		local function newSpawnWorld(extra)
			local opts = {
				services = { "FactionService", "SpawnService" },
				carrier = { fakes = { "ShopService", "PointsService", "MapService" } },
				config = {
					Debug = function(cfg)
						cfg.TestSpawn.Enabled = false
					end,
				},
			}
			for key, value in extra or {} do
				opts[key] = value
			end
			local world = ServiceWorld.new(opts)
			expect(world.init()).toBeNil()
			world.start()
			return world
		end

		t.test("addPlayer 가 스폰용 플레이어를 만든다(LoadCharacterAsync·CharacterAdded)", function()
			local world = newSpawnWorld()
			local player = world.addPlayer("A")
			expect(player.LoadCharacterAsync).toBeType("function")
			expect(player.RequestStreamAroundAsync).toBeType("function")
			expect(player.CharacterAdded).never.toBeNil()
			expect(player.UserId).toBeGreaterThan(0)
			expect(world.addPlayer("B", 4242).UserId).toBe(4242)
		end)

		t.test("spawnPlayer: 진영을 고르고 스폰 공급자가 준 CFrame 에 캐릭터가 놓인다", function()
			local world = newSpawnWorld()
			local spawn = world.Services.SpawnService
			local wanted = CFrame.new(300, 40, -80) * CFrame.Angles(0, math.rad(90), 0)
			spawn.registerSpawnProvider("Military", function()
				return wanted
			end)
			local player = world.addPlayer("A")
			local cframe, character = world.spawnPlayer(player, "Military")
			expect(character).toBe(player.Character)
			expect(player:GetAttribute("SpawnPhase")).toBe("Alive")
			near(cframe.Position, 300, 40, -80)
			expect(cframe.LookVector.X).toBeNear(wanted.LookVector.X, 1e-6)
			expect(cframe.LookVector.Z).toBeNear(wanted.LookVector.Z, 1e-6)
			expect(world.Services.FactionService.getFaction(player)).toBe("Military")
			expect(world.taskErrors).toEqual({})
		end)

		t.test(
			"respawn: 죽이고 쿨타임이 지난 뒤 새 캐릭터가 공급자의 CFrame 에 놓인다(옛 캐릭터는 치워진다)",
			function()
				local world = newSpawnWorld()
				local spawn = world.Services.SpawnService
				local target = CFrame.new(10, 20, 30)
				spawn.registerSpawnProvider("Military", function()
					return CFrame.new(1, 2, 3)
				end)
				local player = world.addPlayer("A")
				local _, first = world.spawnPlayer(player)
				spawn.registerSpawnProvider("Military", function()
					return target
				end)
				local before = world.serverTime
				local cframe, second = world.respawn(player)
				expect(second).never.toBe(first)
				expect(world.isDestroyed(first)).toBe(true)
				near(cframe.Position, 10, 20, 30)
				expect(world.serverTime - before).toBeGreaterThanOrEqual(world.Config.Faction.RespawnCooldown)
				expect(player.loadCalls).toBe(2)
				expect(world.taskErrors).toEqual({})
			end
		)

		t.test(
			"진영을 바꾸지 않아도 이미 그 진영이면 선택을 건너뛰고, 시간 안에 Alive 가 안 되면 오류다",
			function()
				local world = newSpawnWorld()
				local player = world.addPlayer("A")
				world.spawnPlayer(player, "Civilian")
				expect(world.Services.FactionService.getFaction(player)).toBe("Civilian")
				world.Services.SpawnService.holdSpawns("test") -- 새 스폰 시작을 막는다
				expect(function()
					world.respawn(player, { timeout = 20 })
				end).toThrow("Alive")
			end
		)

		t.test("spawnOverride 는 가짜 SpawnService 용이라 오류다", function()
			local world = newSpawnWorld()
			expect(function()
				world.spawnOverride(world.addPlayer("A"))
			end).toThrow("가짜 SpawnService")
		end)

		t.test("차량·전투 서비스와 같이 올려도 스폰이 끝까지 간다", function()
			local world = newSpawnWorld({
				services = { "FactionService", "RelationService", "CombatService", "SpawnService", "VehicleService" },
			})
			local player = world.addPlayer("A")
			local _, character = world.spawnPlayer(player, "Military")
			expect(player.Character).toBe(character)
			world.respawn(player)
			expect(player:GetAttribute("SpawnPhase")).toBe("Alive")
			expect(world.taskErrors).toEqual({})
		end)

		t.test(
			"서비스가 registerSpawnOverride 를 가지면(deck-server) 불린 기록이 spawnChoiceCalls 에 남는다",
			function()
				local world = newSpawnWorld()
				local spawn = world.Services.SpawnService
				if type(spawn.registerSpawnOverride) ~= "function" then
					return -- 아직 서버 구현이 없다(통합 뒤에는 이 시험이 돈다)
				end
				local wanted = CFrame.new(50, 60, 70)
				spawn.registerSpawnOverride("Military", function()
					return wanted
				end)
				local player = world.addPlayer("A")
				local cframe = world.spawnPlayer(player, "Military")
				near(cframe.Position, 50, 60, 70)
				expect(#world.spawnChoiceCalls).toBe(1)
				expect(world.spawnChoiceCalls[1].Player).toBe(player)
				expect(world.spawnChoiceCalls[1].Result).toBe(wanted)
			end
		)
	end)
end
