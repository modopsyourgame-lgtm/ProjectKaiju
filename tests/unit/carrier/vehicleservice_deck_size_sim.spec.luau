--!nonstrict
-- VehicleService Size 규칙 시뮬레이션 스펙(실제 VehicleService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-7b.md §3.3·§3.4·§9.2, D-191.
-- 사양 문장: "항공기 데이터의 Size 필드(Normal/Oversized) 중 Oversized는 갑판 소환을 거부한다."
-- 지금 모든 항공기가 Normal 이라 시험은 opts.patches(ServiceWorld.oversizedAircraft)로 Data/Vehicles.Info[ID].Size 를 주입한다.
-- 순수 규칙(checkSummon 8번째 자리·ExcludeDeck)은 vehiclerules_deck.spec. 여기서는 연결부가 Size 를 서버 데이터에서 읽어 규칙이 구분하는 세 경우를 그대로 적용하는지 본다:
--   갑판만 범위 안 → Oversized / 기지 패드도 범위 안 → 기지에서 성공 / 기지 패드가 모두 사용 중 → PadBusy.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local AircraftWorld = require("../../support/AircraftWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local FIGHTER, HELI = "Mil_Fighter_T1", "Mil_Heli_T1"

	local function noCooldown(section)
		section.Summon.Cooldown = 0
	end

	-- oversized = 항공기 ID 목록(Size = "Oversized" 주입). nil 이면 주입 없음
	local function newWorld(oversized, extraConfig)
		local opts = { services = SERVICES, carrier = true, config = { Vehicle = extraConfig or noCooldown } }
		if oversized ~= nil then
			opts.patches = ServiceWorld.oversizedAircraft(oversized)
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		return world
	end

	-- 갑판 위에만 서 있는 군인(공군기지에서 멀리 떨어진 바다 위 항모)
	local function deckOnly(world)
		local carrier = world.addCarrier()
		local player = world.addAirPilot("Soldier")
		world.standOnDeck(player, carrier, 1)
		return player, carrier
	end

	-- 공군기지 위(Air 패드 네 곳이 범위 안)에 놓인 항모 갑판 위의 군인
	local function deckOverBase(world)
		local base = AircraftWorld.AIR_STAND
		local carrier = world.addCarrier({ Position = Vector3.new(base.x, 20, base.z) })
		local player = world.addAirPilot("Soldier")
		world.standOnDeck(player, carrier)
		return player, carrier
	end

	local function airPadsOfBase(world)
		local pads = {}
		for _, base in world.fakes.MapService.plan.Bases do
			for _, pad in base.SummonPads do
				if pad.Kind == "Air" then
					table.insert(pads, { x = pad.Center.x, z = pad.Center.z })
				end
			end
		end
		return pads
	end

	local function vehiclesOf(world, vehicleId)
		local out = {}
		for _, vehicle in world.vehicles() do
			if vehicle:GetAttribute("VehicleId") == vehicleId then
				table.insert(out, vehicle)
			end
		end
		return out
	end

	t.describe("Oversized 항공기는 갑판 소환을 거부한다", function()
		t.test("실제 폭격기는 갑판에서 거절되고 초계기는 소환된다", function()
			local world = newWorld()
			local player = deckOnly(world)
			world.unlock(player, "Mil_Bomber_T1")
			world.unlock(player, "Mil_PatrolPlane_T1")
			expect({ world.summonVehicle(player, "Mil_Bomber_T1") }).toEqual({ false, "Oversized" })
			local fee = world.Config.Shop.Prices.Mil_PatrolPlane_T1 * world.Config.Vehicle.Summon.CostFraction
			world.setSummonPoints(player, fee)
			expect({ world.summonVehicle(player, "Mil_PatrolPlane_T1") }).toEqual({ true, "Ok" })
			expect(world.getSummonPoints(player)).toBe(0)
		end)
		t.test(
			"갑판 패드만 소환 범위 안이면 Oversized 코드(차량 없음·갑판 소환 아님)",
			function()
				local world = newWorld({ FIGHTER })
				local player = deckOnly(world)
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "Oversized" })
				expect(#vehiclesOf(world, FIGHTER)).toBe(0)
				expect(world.Vehicle.getCounters().SummonRejected.Oversized).toBe(1)
				expect(world.Vehicle.getCounters().DeckSummons).toBe(0)
				expect(world.Vehicle.getCounters().Summons).toBe(0)
			end
		)

		t.test("Normal 항공기는 같은 자리에서 갑판 소환이 된다(Size 가 구분한다)", function()
			local world = newWorld({ FIGHTER })
			local player = deckOnly(world)
			expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "Oversized" })
			expect({ world.summonVehicle(player, HELI) }).toEqual({ true, "Ok" })
			expect(world.Vehicle.getCounters().DeckSummons).toBe(1)
			local control = newWorld()
			local controlPlayer = deckOnly(control)
			expect({ control.summonVehicle(controlPlayer, FIGHTER) }).toEqual({ true, "Ok" })
		end)

		t.test(
			"거절된 Oversized 요청은 쿨다운을 쓰지 않는다(실패한 요청은 쿨다운 없음)",
			function()
				local world = newWorld({ FIGHTER }, function() end) -- 쿨다운 기본값 유지
				local player = deckOnly(world)
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "Oversized" })
				expect({ world.summonVehicle(player, HELI) }).toEqual({ true, "Ok" })
			end
		)

		t.test(
			"스냅샷: 갑판만 가까우면 Pads.Air = Ready 이지만 BasePads.Air = NoPad(클라이언트가 Oversized 줄을 가려낸다)",
			function()
				local world = newWorld({ FIGHTER })
				local player = deckOnly(world)
				local state = world.vehicleState(player)
				expect(state.Pads.Air).toBe("Ready")
				expect(state.BasePads.Air).toBe("NoPad")
				expect(state.Deck).toBe("Ready")
			end
		)
	end)

	t.describe("기지 패드가 있으면 Oversized 도 기지에서 소환된다", function()
		t.test(
			"갑판과 기지 Air 패드가 모두 범위 안이면 기지 패드에 놓이고 갑판 소환이 아니다",
			function()
				local world = newWorld({ FIGHTER })
				local player = deckOverBase(world)
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ true, "Ok" })
				local position = vehiclesOf(world, FIGHTER)[1]:GetPivot().Position
				local onBasePad = false
				for _, pad in airPadsOfBase(world) do
					if math.abs(position.X - pad.x) < 1e-6 and math.abs(position.Z - pad.z) < 1e-6 then
						onBasePad = true
					end
				end
				expect(onBasePad).toBe(true)
				expect(world.Vehicle.getCounters().DeckSummons).toBe(0)
				expect(world.Vehicle.getCounters().SummonRejected.Oversized).toBeNil()
			end
		)

		t.test(
			"기지 패드가 모두 사용 중이면 Oversized 가 아니라 PadBusy(헬기는 갑판에 소환된다)",
			function()
				local world = newWorld({ FIGHTER })
				local player = deckOverBase(world)
				for _, pad in airPadsOfBase(world) do
					world.addAircraft({ Driver = false, Position = Vector3.new(pad.x, 25, pad.z) }) -- 패드 위에 선 주인 없는 항공기
				end
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "PadBusy" })
				expect(world.Vehicle.getCounters().SummonRejected.Oversized).toBeNil()
				expect({ world.summonVehicle(player, HELI) }).toEqual({ true, "Ok" })
				expect(world.Vehicle.getCounters().DeckSummons).toBe(1)
			end
		)
	end)

	t.describe("Oversized 검사는 패드 검사 자리에서만 한다(6a 검증 순서 그대로)", function()
		t.test("해금하지 않았으면 NotUnlocked, 진영이 다르면 WrongFaction 이 먼저다", function()
			local world = newWorld({ FIGHTER })
			local carrier = world.addCarrier()
			local locked = world.addAirPilot("Locked", { unlock = false })
			world.standOnDeck(locked, carrier, 1)
			expect({ world.summonVehicle(locked, FIGHTER) }).toEqual({ false, "NotUnlocked" })
			local civilian = world.addAirPilot("Civilian", { faction = "Civilian" })
			world.standOnDeck(civilian, carrier, 1)
			expect({ world.summonVehicle(civilian, FIGHTER) }).toEqual({ false, "WrongFaction" })
		end)

		t.test(
			"범위 밖이면 Oversized 가 아니라 NoPad, 항모가 움직이면(갑판 패드가 후보가 아님) NoPad",
			function()
				local world = newWorld({ FIGHTER })
				local player, carrier = deckOnly(world)
				world.setCarrierSpeed(carrier, world.Config.Carrier.Deck.MaxSummonSpeed + 1)
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "NoPad" })
				world.setCarrierSpeed(carrier, 0)
				local pad = world.deckPadWorld(carrier, 1)
				world.moveVehicle(player.Character, Vector3.new(pad.x, pad.Y + 200, pad.z)) -- 높이 차 밖
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "NoPad" })
			end
		)

		t.test(
			"전투기·헬기가 모두 Oversized 이면 둘 다 거절되고 거절 횟수가 코드별 카운터에 쌓인다",
			function()
				local world = newWorld({ FIGHTER, HELI })
				local player = deckOnly(world)
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "Oversized" })
				expect({ world.summonVehicle(player, HELI) }).toEqual({ false, "Oversized" })
				expect(world.Vehicle.getCounters().SummonRejected.Oversized).toBe(2)
			end
		)
	end)
end
