--!nonstrict
-- VehicleService 항공 소환 시뮬레이션 스펙(실제 VehicleService·VehicleBody·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6c.md §3.6·§9.2, D-157.
-- 사양 문장: "포인트 해금(영구) = 전차, 전투기, 헬리콥터, … 지상 차량과 항공기는 기지에서, 함선은 해군기지 앞바다에서 소환한다." / "플레이어당 가장 최근 소환 1대만 유지" / "서버 권한: 소환은 서버에서만 확정한다."
-- 항공 소환은 Config.Vehicle.Summon.EnabledClasses.Air = true 한 값으로 켜졌고 규칙은 6a 그대로다 →
--   항공 해금(서버 ShopService 확인)·Air 패드에서만(지상 패드만 있으면 NoPad)·패드 위 위치와 방향·Tag.Vehicle·Attribute·플레이어당 1대(전차 소환이 전투기를 디스폰)·함선은 여전히 Disabled.
-- 순수 소환 검증 순서·경계는 vehiclerules_summon.spec. 여기서는 연결부가 항공기에 대해서도 같은 규칙을 서버 사실로 부르는지 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local AircraftWorld = require("../../support/AircraftWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local FIGHTER = "Mil_Fighter_T1"
	local HELI = "Mil_Heli_T1"
	local TANK = "Mil_Tank_T1"

	local function newWorld(vehicleMutate)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
			aircraft = true,
			config = {
				Vehicle = vehicleMutate,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function noCooldown(section)
		section.Summon.Cooldown = 0
	end

	-- 종류별 패드 중심 목록({ x, z, yaw })
	local function padsOf(world, kind)
		local out = {}
		for _, base in world.fakes.MapService.plan.Bases do
			for _, pad in base.SummonPads do
				if pad.Kind == kind then
					table.insert(out, { x = pad.Center.x, z = pad.Center.z, yaw = pad.Yaw })
				end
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

	t.describe("항공 소환(Air 패드)", function()
		for _, vehicleId in { FIGHTER, HELI } do
			t.test(
				vehicleId
					.. ": 해금한 군인이 공군기지에서 소환하면 Air 패드 위·패드 방향으로 생기고 Tag.Vehicle·Attribute 가 붙는다",
				function()
					local world = newWorld()
					local player = world.addAirPilot("P")
					expect({ world.Vehicle.summon(player, vehicleId) }).toEqual({ true, "Ok" })
					local vehicles = world.vehicles()
					expect(#vehicles).toBe(1)
					local vehicle = vehicles[1]
					local pad = padUnder(vehicle, padsOf(world, "Air"))
					expect(pad).never.toBeNil() -- 지상 패드가 아니라 Air 패드
					expect(world.Vehicle.isVehicle(vehicle)).toBe(true)
					expect(vehicle:GetAttribute("VehicleId")).toBe(vehicleId)
					expect(vehicle:GetAttribute("VehicleHealth")).toBe(world.cfg.Stats[vehicleId].MaxHealth)
					expect(vehicle:GetAttribute("VehicleMaxHealth")).toBe(world.cfg.Stats[vehicleId].MaxHealth)
					expect(world.Vehicle.getOwner(vehicle)).toBe(player.UserId)
					expect(vehicle:GetPivot().Position.Y).toBeGreaterThan(world.fakes.MapService.getGroundY())
					local look = vehicle:GetPivot().LookVector
					expect(look.X).toBeNear(-math.sin(math.rad(pad.yaw)), 1e-6)
					expect(look.Z).toBeNear(-math.cos(math.rad(pad.yaw)), 1e-6)
					expect(world.Vehicle.getVehicleInfo(vehicle).Class).toBe("Air")
					expect(world.Vehicle.getCounters().Summons).toBe(1)
				end
			)
		end

		-- D-377 2단계 높이 지형: 공군기지는 GroundY 위 8 의 평탄지(활주로 높이 = 8)다. 항공기는 패드 윗면(= 자리의 지면 높이 + 패드 두께) 위에서 생겨야 한다(묻히지도 뜨지도 않는다).
		for _, vehicleId in { FIGHTER, HELI } do
			t.test(
				vehicleId .. ": 높이 지형 — 평탄지 높이(8)만큼 패드 위 높이가 올라간다",
				function()
					local function summonedY(raise)
						local world = newWorld()
						if raise ~= nil then
							world.fakes.MapService.setHeightField(function()
								return raise
							end)
						end
						local player = world.addAirPilot("P")
						expect({ world.Vehicle.summon(player, vehicleId) }).toEqual({ true, "Ok" })
						return world.vehicles()[1]:GetPivot().Position.Y
					end
					expect(summonedY(8) - summonedY(nil)).toBeNear(8, 1e-6)
					expect(summonedY(176) - summonedY(nil)).toBeNear(176, 1e-6) -- 고지 기지여도 같은 식
				end
			)
		end

		t.test("Summoned 시그널이 항공기에도 발화한다(플레이어·차량·ID)", function()
			local world = newWorld()
			local player = world.addAirPilot("P")
			local log = {}
			world.Vehicle.Summoned:Connect(function(...)
				table.insert(log, { ... })
			end)
			world.Vehicle.summon(player, HELI)
			expect(#log).toBe(1)
			expect(log[1][1]).toBe(player)
			expect(log[1][2]).toBe(world.vehicles()[1])
			expect(log[1][3]).toBe(HELI)
		end)

		t.test("지상 기지(Air 패드 없음)에서는 NoPad 이고 차량이 생기지 않는다", function()
			local world = newWorld()
			local player = world.addAirPilot("G", {
				position = Vector3.new(AircraftWorld.GROUND_STAND.x, 21, AircraftWorld.GROUND_STAND.z),
			})
			expect({ world.Vehicle.summon(player, FIGHTER) }).toEqual({ false, "NoPad" })
			expect({ world.Vehicle.summon(player, HELI) }).toEqual({ false, "NoPad" })
			expect(#world.vehicles()).toBe(0)
			expect(world.Vehicle.getCounters().SummonRejected.NoPad).toBe(2)
		end)

		t.test("공군기지에서도 전차는 Air 패드가 아니라 지상 패드를 쓴다", function()
			local world = newWorld()
			local player = world.addAirPilot("P", { unlock = { TANK } })
			expect({ world.Vehicle.summon(player, TANK) }).toEqual({ true, "Ok" })
			expect(padUnder(world.vehicles()[1], padsOf(world, "Ground"))).never.toBeNil()
			expect(padUnder(world.vehicles()[1], padsOf(world, "Air"))).toBeNil()
		end)
	end)

	t.describe("서버가 정하는 것(해금·진영·함선)", function()
		t.test(
			"해금은 서버(ShopService.isUnlocked)가 확인한다: 해금 전 NotUnlocked, 해금 뒤 성공",
			function()
				local world = newWorld()
				local player = world.addAirPilot("P", { unlock = false })
				local asked = {}
				local shop = world.fakes.ShopService
				local baseIsUnlocked = shop.isUnlocked
				shop.isUnlocked = function(who, itemId)
					table.insert(asked, { who, itemId })
					return baseIsUnlocked(who, itemId)
				end
				expect({ world.Vehicle.summon(player, FIGHTER) }).toEqual({ false, "NotUnlocked" })
				expect(#asked).toBe(1)
				expect(asked[1][1]).toBe(player)
				expect(asked[1][2]).toBe(FIGHTER)
				expect(#world.vehicles()).toBe(0)
				world.unlock(player, FIGHTER)
				expect({ world.Vehicle.summon(player, FIGHTER) }).toEqual({ true, "Ok" })
				-- 전투기를 해금해도 헬기가 해금되는 것은 아니다
				world.step(world.cfg.Summon.Cooldown)
				expect({ world.Vehicle.summon(player, HELI) }).toEqual({ false, "NotUnlocked" })
			end
		)

		t.test("민간인은 항공기를 소환할 수 없다(WrongFaction)", function()
			local world = newWorld()
			local civilian = world.addAirPilot("C", { faction = "Civilian" })
			expect({ world.Vehicle.summon(civilian, FIGHTER) }).toEqual({ false, "WrongFaction" })
			expect(#world.vehicles()).toBe(0)
		end)

		t.test(
			"함선은 7a 가 켰다: 공군기지에는 함선 소환 지점이 없으니 NoPad, 종류 스위치를 끄면 Disabled",
			function()
				local world = newWorld()
				local player = world.addAirPilot("P", { unlock = { "Mil_Destroyer_T1" } })
				expect({ world.Vehicle.summon(player, "Mil_Destroyer_T1") }).toEqual({ false, "NoPad" })
				expect(#world.vehicles()).toBe(0)
				local off = newWorld(function(section)
					section.Summon.EnabledClasses.Ship = false
				end)
				local other = off.addAirPilot("P", { unlock = { "Mil_Destroyer_T1" } })
				expect({ off.Vehicle.summon(other, "Mil_Destroyer_T1") }).toEqual({ false, "Disabled" })
			end
		)

		t.test(
			"Config.Vehicle.Summon.EnabledClasses.Air = false 로 되돌리면 항공은 Disabled 다(한 값 스위치)",
			function()
				local world = newWorld(function(section)
					section.Summon.EnabledClasses.Air = false
				end)
				local player = world.addAirPilot("P")
				expect({ world.Vehicle.summon(player, FIGHTER) }).toEqual({ false, "Disabled" })
			end
		)
	end)

	t.describe("플레이어당 가장 최근 소환 1대", function()
		t.test("전차를 소환하면 이전 전투기가 디스폰된다(이유 Resummon)", function()
			local world = newWorld(noCooldown)
			local player = world.addAirPilot("P", { unlock = { FIGHTER, TANK } })
			expect(world.Vehicle.summon(player, FIGHTER)).toBe(true)
			local fighter = world.vehicles()[1]
			local despawned = {}
			world.Vehicle.Despawned:Connect(function(...)
				table.insert(despawned, { ... })
			end)
			expect(world.Vehicle.summon(player, TANK)).toBe(true)
			expect(#world.vehicles()).toBe(1)
			expect(world.Vehicle.isVehicle(fighter)).toBe(false)
			expect(world.isDestroyed(fighter)).toBe(true)
			expect(#despawned).toBe(1)
			expect(despawned[1][1]).toBe(fighter)
			expect(despawned[1][3]).toBe("Resummon")
			expect(world.Vehicle.getCounters().Despawns.Resummon).toBe(1)
			expect(#world.Vehicle.getOwnedVehicles(player)).toBe(1)
		end)

		t.test("전투기 → 헬기도 마찬가지로 새 차량 하나만 남는다", function()
			local world = newWorld(noCooldown)
			local player = world.addAirPilot("P")
			expect(world.Vehicle.summon(player, FIGHTER)).toBe(true)
			expect(world.Vehicle.summon(player, HELI)).toBe(true)
			local owned = world.Vehicle.getOwnedVehicles(player)
			expect(#owned).toBe(1)
			expect(owned[1]:GetAttribute("VehicleId")).toBe(HELI)
		end)

		t.test("다른 플레이어의 항공기는 건드리지 않는다", function()
			local world = newWorld(noCooldown)
			local first = world.addAirPilot("A")
			local second = world.addAirPilot("B")
			expect(world.Vehicle.summon(first, FIGHTER)).toBe(true)
			expect(world.Vehicle.summon(second, HELI)).toBe(true)
			expect(#world.vehicles()).toBe(2)
			expect(#world.Vehicle.getOwnedVehicles(first)).toBe(1)
			expect(#world.Vehicle.getOwnedVehicles(second)).toBe(1)
		end)
	end)

	t.describe("소환한 항공기는 항공 점검 대상이다", function()
		t.test("운전석에 타면 AirChecks 가 세고 지상 점검(Checks)은 세지 않는다", function()
			local world = newWorld()
			local player = world.addAirPilot("P")
			expect(world.Vehicle.summon(player, FIGHTER)).toBe(true)
			local fighter = world.vehicles()[1]
			expect(world.boardVehicle(player, fighter, "SeatDriver")).toBe(true)
			world.stepAircraft()
			world.stepAircraft()
			local counters = world.Vehicle.getCounters()
			expect(counters.AirChecks).toBe(2)
			expect(counters.Checks).toBe(0)
			expect(world.seatOf(player)).never.toBeNil()
		end)
	end)
end
