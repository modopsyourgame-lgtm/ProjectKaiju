--!nonstrict
-- VehicleService 함선 소환 시뮬레이션 스펙(실제 VehicleService·VehicleBody·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-7a.md §3.6·§9.2, D-172·D-177·D-179.
-- 사양 문장: "지상 차량과 항공기는 기지에서, 함선은 해군기지 앞바다에서 소환한다." / "플레이어마다 가장 최근에 소환한 차량 1대만 남고 이전 소환 차량은 디스폰된다.
--   예외로 항공모함은 이 규칙으로 사라지지 않는다(플레이어당 항모 1척, 새 항모를 소환하면 이전 항모만 교체)." / "서버 권한: 소환은 서버에서만 확정한다."
-- 순수 규칙(범위·패드 선택·교체 목록)은 vehiclerules_*.spec. 여기서는 연결부가 함선을 서버 사실(해군기지 지점·해금·수면 높이)로 부르고 결과를 적용하는지 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ShipWorld = require("../../support/ShipWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local DESTROYER, BATTLESHIP, CARRIER, TANK =
		"Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1", "Mil_Tank_T1"
	local SHIPS = { DESTROYER, BATTLESHIP, CARRIER }

	local function noCooldown(section)
		section.Summon.Cooldown = 0
	end

	local function newWorld(vehicleMutate, extra)
		local opts = { services = SERVICES, ship = true, config = { Vehicle = vehicleMutate } }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function shipPads(world)
		local out = {}
		for _, base in world.fakes.MapService.plan.Bases do
			for _, spawn in base.ShipSpawns do
				table.insert(out, { id = spawn.Id, x = spawn.Center.x, z = spawn.Center.z, yaw = spawn.Yaw })
			end
		end
		return out
	end

	local function padUnder(vehicle, pads)
		local position = vehicle:GetPivot().Position
		for _, pad in pads do
			if math.abs(position.X - pad.x) < 1e-6 and math.abs(position.Z - pad.z) < 1e-6 then
				return pad
			end
		end
		return nil
	end

	local function idsOf(world, player)
		local out = {}
		for _, model in world.Vehicle.getOwnedVehicles(player) do
			table.insert(out, model:GetAttribute("VehicleId"))
		end
		table.sort(out)
		return out
	end

	t.describe("함선은 해군기지 앞바다(ShipSpawns)에서 소환한다", function()
		for _, vehicleId in SHIPS do
			t.test(
				vehicleId
					.. ": 부두 끝의 군인이 소환하면 함선 지점 위·수면 중심 높이·지점 방향으로 생기고 Tag.Vehicle·Attribute 가 붙는다",
				function()
					local world = newWorld()
					local player = world.addShipCaptain("C")
					expect({ world.summonVehicle(player, vehicleId) }).toEqual({ true, "Ok" })
					local vehicle = world.vehicles()[1]
					local pad = padUnder(vehicle, shipPads(world))
					expect(pad).never.toBeNil()
					local position = vehicle:GetPivot().Position
					expect(position.Y).toBeNear(world.hullCenterY(vehicleId), 1e-6) -- 수면 - 흘수 + 반높이(Lift 0)
					local look = vehicle:GetPivot().LookVector
					expect(look.X).toBeNear(-math.sin(math.rad(pad.yaw)), 1e-6)
					expect(look.Z).toBeNear(-math.cos(math.rad(pad.yaw)), 1e-6)
					expect(look.X).toBeNear(1, 1e-6) -- 지점 Yaw 270 = 동쪽 앞바다
					expect(world.Vehicle.isVehicle(vehicle)).toBe(true)
					expect(vehicle:GetAttribute("VehicleId")).toBe(vehicleId)
					expect(vehicle:GetAttribute("VehicleHealth")).toBe(world.cfg.Stats[vehicleId].MaxHealth)
					expect(world.Vehicle.getOwner(vehicle)).toBe(player.UserId)
					expect(world.Vehicle.getVehicleInfo(vehicle).Class).toBe("Ship")
					expect(world.Vehicle.getCounters().Summons).toBe(1)
				end
			)
		end

		-- D-377 2단계 높이 지형: 높이는 육지 윗면만 올린다. 수면은 어디서나 GroundY - WaterDrop 한 값이라 함선 소환 자세는 지형 높이와 무관하다(해군기지 평탄지 8 위에 있는 부두도 마찬가지).
		t.test("높이 지형: 함선 소환 자세는 지형 높이와 무관하게 수면 - 흘수다", function()
			local world = newWorld()
			world.fakes.MapService.setHeightField(function()
				return 300 -- 지형이 어떤 높이여도(물 칸은 격자 0 이지만 시험은 일부러 높게) 수면 규칙은 그대로다
			end)
			local player = world.addShipCaptain("C")
			expect({ world.summonVehicle(player, DESTROYER) }).toEqual({ true, "Ok" })
			expect(world.vehicles()[1]:GetPivot().Position.Y).toBeNear(world.hullCenterY(DESTROYER), 1e-6)
		end)

		t.test("소환 자세는 수면 높이를 따른다(수면이 바뀌면 선체 중심도 같이)", function()
			local world = newWorld()
			world.setWaterY(30)
			local player = world.addShipCaptain("C")
			expect(world.summonVehicle(player, DESTROYER)).toBe(true)
			expect(world.vehicles()[1]:GetPivot().Position.Y).toBeNear(world.hullCenterY(DESTROYER, 30), 1e-6)
		end)

		t.test("Summoned 시그널이 함선에도 발화한다(플레이어·차량·ID)", function()
			local world = newWorld()
			local player = world.addShipCaptain("C")
			local log = {}
			world.Vehicle.Summoned:Connect(function(...)
				table.insert(log, { ... })
			end)
			world.summonVehicle(player, BATTLESHIP)
			expect(#log).toBe(1)
			expect(log[1][1]).toBe(player)
			expect(log[1][2]).toBe(world.vehicles()[1])
			expect(log[1][3]).toBe(BATTLESHIP)
		end)

		t.test(
			"해군기지 지점이 없으면(지상 패드만 있으면) 부두 끝에서도 NoPad 이고 차량이 생기지 않는다",
			function()
				local world = newWorld()
				world.setShipSpawns("BaseNaval", {})
				local player = world.addShipCaptain("C")
				for _, vehicleId in SHIPS do
					expect({ world.summonVehicle(player, vehicleId) }).toEqual({ false, "NoPad" })
				end
				expect(#world.vehicles()).toBe(0)
				expect(world.Vehicle.getCounters().SummonRejected.NoPad).toBe(3)
			end
		)

		t.test(
			"부두 끝(PIER_STAND)에서는 소환되고 기지 군인 스폰 패드·지상 기지 위치에서는 NoPad 다(종류별 범위)",
			function()
				local world = newWorld(noCooldown)
				local pier = world.addShipCaptain("P")
				expect({ world.summonVehicle(pier, DESTROYER) }).toEqual({ true, "Ok" })
				local soldier = world.addShipCaptain("S", {
					position = Vector3.new(ShipWorld.SOLDIER_STAND.x, 21, ShipWorld.SOLDIER_STAND.z),
				})
				expect({ world.summonVehicle(soldier, DESTROYER) }).toEqual({ false, "NoPad" })
				local ground = world.addShipCaptain("G", {
					position = Vector3.new(ShipWorld.GROUND_STAND.x, 21, ShipWorld.GROUND_STAND.z),
				})
				expect({ world.summonVehicle(ground, DESTROYER) }).toEqual({ false, "NoPad" })
				expect(#world.vehicles()).toBe(1)
			end
		)

		t.test(
			"큰 범위는 함선에만 적용된다: 같은 부두 끝에서 지상 차량은 지상 패드가 90 안에 없어 NoPad",
			function()
				local world = newWorld()
				local player = world.addShipCaptain("C", { unlock = { TANK } })
				expect({ world.summonVehicle(player, TANK) }).toEqual({ false, "NoPad" })
			end
		)

		t.test(
			"소환 창 스냅샷의 Pads.Ship 도 같은 지점·범위로 계산한다(부두 Ready, 군인 패드 NoPad)",
			function()
				local world = newWorld()
				local pier = world.addShipCaptain("P")
				expect(world.vehicleState(pier).Pads.Ship).toBe("Ready")
				expect(world.vehicleState(pier).Pads.Ground).toBe("NoPad")
				local soldier = world.addShipCaptain("S", {
					position = Vector3.new(ShipWorld.SOLDIER_STAND.x, 21, ShipWorld.SOLDIER_STAND.z),
				})
				expect(world.vehicleState(soldier).Pads.Ship).toBe("NoPad")
				local ground = world.addShipCaptain("G", {
					position = Vector3.new(ShipWorld.GROUND_STAND.x, 21, ShipWorld.GROUND_STAND.z),
				})
				expect(world.vehicleState(ground).Pads.Ground).toBe("Ready")
				expect(world.vehicleState(ground).Pads.Ship).toBe("NoPad")
			end
		)

		t.test("세 지점이 모두 차면 네 번째 소환은 PadBusy 다(각자 한 척씩)", function()
			local world = newWorld()
			for index = 1, #shipPads(world) do
				local captain = world.addShipCaptain("C" .. index)
				expect(world.summonVehicle(captain, DESTROYER)).toBe(true)
			end
			local late = world.addShipCaptain("Late")
			expect({ world.summonVehicle(late, DESTROYER) }).toEqual({ false, "PadBusy" })
			expect(#world.vehicles()).toBe(3)
			expect(world.Vehicle.getCounters().SummonRejected.PadBusy).toBe(1)
			expect(world.vehicleState(late).Pads.Ship).toBe("Busy")
		end)

		t.test(
			"주차한 긴 함선: 중심이 지점에서 멀어도 선체가 지점에 걸쳐 있으면 PadBusy(스냅샷도 Busy)",
			function()
				local world = newWorld(noCooldown)
				local pad = shipPads(world)[1]
				world.setShipSpawns("BaseNaval", { VehicleWorld.shipSpawn(pad.id, pad.x, pad.z, pad.yaw) })
				local owner = world.addShipCaptain("Owner")
				expect(world.summonVehicle(owner, CARRIER)).toBe(true)
				local carrier = world.vehicles()[1]
				-- 항모(길이 200)를 지점에서 길이 방향(동쪽)으로 60 옮겨 세운다: 중심은 PadOccupyRadius 밖, 선체는 지점 위
				local position = carrier:GetPivot().Position
				world.moveVehicle(carrier, Vector3.new(position.X + 60, position.Y, position.Z))
				local other = world.addShipCaptain("Other")
				expect({ world.summonVehicle(other, DESTROYER) }).toEqual({ false, "PadBusy" })
				expect(world.vehicleState(other).Pads.Ship).toBe("Busy")
				-- 선체 끝(중심 ± 100)을 넘어 PadOccupyRadius 까지 벗어나면 자유
				world.moveVehicle(
					carrier,
					Vector3.new(position.X + 100 + world.cfg.Summon.PadOccupyRadius + 1, position.Y, position.Z)
				)
				expect(world.summonVehicle(other, DESTROYER)).toBe(true)
			end
		)
	end)

	t.describe("서버가 정하는 것(해금·진영·종류 스위치)", function()
		t.test(
			"세 척 모두 서버 해금(ShopService.isUnlocked)을 확인하고, 하나 해금이 다른 함선을 열지 않는다",
			function()
				local world = newWorld(noCooldown)
				local player = world.addShipCaptain("C", { unlock = false })
				local asked = {}
				local shop = world.fakes.ShopService
				local baseIsUnlocked = shop.isUnlocked
				shop.isUnlocked = function(who, itemId)
					table.insert(asked, { who, itemId })
					return baseIsUnlocked(who, itemId)
				end
				for _, vehicleId in SHIPS do
					expect({ world.Vehicle.summon(player, vehicleId) }).toEqual({ false, "NotUnlocked" })
				end
				expect(#asked).toBe(3)
				expect(asked[3][2]).toBe(CARRIER)
				expect(#world.vehicles()).toBe(0)
				world.unlock(player, DESTROYER)
				expect({ world.Vehicle.summon(player, DESTROYER) }).toEqual({ true, "Ok" })
				expect({ world.Vehicle.summon(player, BATTLESHIP) }).toEqual({ false, "NotUnlocked" })
				expect({ world.Vehicle.summon(player, CARRIER) }).toEqual({ false, "NotUnlocked" })
			end
		)

		t.test("민간인은 함선을 소환할 수 없다(WrongFaction)", function()
			local world = newWorld()
			local civilian = world.addShipCaptain("C", { faction = "Civilian" })
			expect({ world.summonVehicle(civilian, DESTROYER) }).toEqual({ false, "WrongFaction" })
		end)

		t.test(
			"Config.Vehicle.Summon.EnabledClasses.Ship = false(설정 사본)이면 Disabled 다(한 값 스위치)",
			function()
				local world = newWorld(function(section)
					section.Summon.EnabledClasses.Ship = false
				end)
				local player = world.addShipCaptain("C")
				for _, vehicleId in SHIPS do
					expect({ world.summonVehicle(player, vehicleId) }).toEqual({ false, "Disabled" })
				end
				expect(#world.vehicles()).toBe(0)
			end
		)
	end)

	t.describe("플레이어당 가장 최근 소환 1대(항공모함 예외)", function()
		t.test("구축함을 소환하면 이전 전함이 디스폰된다(이유 Resummon)", function()
			local world = newWorld(noCooldown)
			local player = world.addShipCaptain("C")
			expect(world.summonVehicle(player, BATTLESHIP)).toBe(true)
			local battleship = world.vehicles()[1]
			local despawned = {}
			world.Vehicle.Despawned:Connect(function(...)
				table.insert(despawned, { ... })
			end)
			expect(world.summonVehicle(player, DESTROYER)).toBe(true)
			expect(#world.vehicles()).toBe(1)
			expect(world.Vehicle.isVehicle(battleship)).toBe(false)
			expect(world.isDestroyed(battleship)).toBe(true)
			expect(despawned[1][1]).toBe(battleship)
			expect(despawned[1][3]).toBe("Resummon")
			expect(idsOf(world, player)).toEqual({ DESTROYER })
		end)

		t.test(
			"항모를 소환해도 전차는 디스폰되지 않고, 전차를 소환해도 항모는 사라지지 않는다",
			function()
				local world = newWorld(noCooldown)
				local player = world.addShipCaptain("C", { unlock = { CARRIER, TANK } })
				local function moveTo(stand)
					world.moveCharacter(player.Character, Vector3.new(stand.x, 21, stand.z))
				end
				moveTo(ShipWorld.GROUND_STAND)
				expect(world.summonVehicle(player, TANK)).toBe(true)
				moveTo(ShipWorld.PIER_STAND)
				expect(world.summonVehicle(player, CARRIER)).toBe(true)
				expect(idsOf(world, player)).toEqual({ CARRIER, TANK }) -- 항모 소환이 전차를 디스폰하지 않는다
				moveTo(ShipWorld.GROUND_STAND)
				local carrier = world.Vehicle.getOwnedVehicles(player)[2]
				expect(carrier:GetAttribute("VehicleId")).toBe(CARRIER)
				expect(world.summonVehicle(player, TANK)).toBe(true) -- 전차 소환이 항모를 디스폰하지 않고 이전 전차만 교체
				expect(world.Vehicle.isVehicle(carrier)).toBe(true)
				expect(idsOf(world, player)).toEqual({ CARRIER, TANK })
				expect(world.Vehicle.getCounters().Despawns.Resummon).toBe(1)
			end
		)

		t.test(
			"새 항모를 소환하면 이전 항모만 교체되고 함께 가진 구축함은 남는다",
			function()
				local world = newWorld(noCooldown)
				local player = world.addShipCaptain("C")
				expect(world.summonVehicle(player, CARRIER)).toBe(true)
				local first = world.vehicles()[1]
				expect(world.summonVehicle(player, DESTROYER)).toBe(true) -- 구축함 소환도 항모를 건드리지 않는다
				expect(world.Vehicle.isVehicle(first)).toBe(true)
				expect(world.summonVehicle(player, CARRIER)).toBe(true)
				expect(world.Vehicle.isVehicle(first)).toBe(false) -- 이전 항모만 교체
				expect(idsOf(world, player)).toEqual({ CARRIER, DESTROYER })
				expect(#world.Vehicle.getOwnedVehicles(player)).toBe(2)
			end
		)

		t.test("다른 플레이어의 함선은 건드리지 않는다", function()
			local world = newWorld(noCooldown)
			local first = world.addShipCaptain("A")
			local second = world.addShipCaptain("B")
			expect(world.summonVehicle(first, DESTROYER)).toBe(true)
			expect(world.summonVehicle(second, CARRIER)).toBe(true)
			expect(world.summonVehicle(second, BATTLESHIP)).toBe(true)
			expect(#world.Vehicle.getOwnedVehicles(first)).toBe(1)
			expect(idsOf(world, second)).toEqual({ BATTLESHIP, CARRIER })
		end)
	end)

	t.describe("소환한 함선은 함선 상태를 가진다", function()
		t.test(
			"운전석에 타면 ShipChecks 가 세고 항공(AirChecks)·지상(Checks) 점검은 세지 않는다",
			function()
				local world = newWorld()
				local player = world.addShipCaptain("C")
				expect(world.summonVehicle(player, DESTROYER)).toBe(true)
				local ship = world.vehicles()[1]
				expect(world.boardVehicle(player, ship, "SeatDriver")).toBe(true)
				world.stepShip()
				world.stepShip()
				local counters = world.Vehicle.getCounters()
				expect(counters.ShipChecks).toBe(2)
				expect(counters.AirChecks).toBe(0)
				expect(counters.Checks).toBe(0)
				expect(world.seatOf(player)).never.toBeNil()
			end
		)

		t.test("VehicleWorld.shipSpawn 으로 바꾼 지점에도 소환된다(위치 = 지점 x·z)", function()
			local world = newWorld()
			world.setShipSpawns("BaseNaval", { VehicleWorld.shipSpawn("BaseNaval/SH01", 800, 300, 90) })
			local player = world.addShipCaptain("C")
			expect(world.summonVehicle(player, DESTROYER)).toBe(true)
			local position = world.vehicles()[1]:GetPivot().Position
			expect(position.X).toBeNear(800, 1e-6)
			expect(position.Z).toBeNear(300, 1e-6)
			expect(world.vehicles()[1]:GetPivot().LookVector.X).toBeNear(-1, 1e-6) -- Yaw 90 = 서쪽
		end)
	end)
end
