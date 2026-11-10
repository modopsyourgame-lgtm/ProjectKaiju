--!nonstrict
-- VehicleService 갑판 항공 소환 시뮬레이션 스펙(실제 VehicleService·VehicleBody·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-7b.md §3.4·§9.2, D-188~D-191.
-- 사양 문장: "항공모함: 모든 군인이 항모 갑판을 스폰 지점으로 골라 항공 유닛(전투기, 헬기)을 소환할 수 있다." / "플레이어마다 가장 최근에 소환한 차량 1대만 남고 …
--   예외로 항공모함은 이 규칙으로 사라지지 않는다." / "서버 권한: 소환은 서버에서만 확정한다."
-- 순수 규칙(후보 조건·Size·deckStatus)은 vehiclerules_deck.spec. 여기서는 연결부가 항모의 "현재" 자세에서 갑판 패드를 만들어 소환 규칙에 넘기고 결과(위치·높이·방향·장부·스냅샷)를 적용하는지 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local CARRIER, FIGHTER, HELI = "Mil_Carrier_T1", "Mil_Fighter_T1", "Mil_Heli_T1"

	local function noCooldown(section)
		section.Summon.Cooldown = 0
	end

	-- extra.cooldown = true 면 쿨다운을 그대로 둔다(기본은 0 으로 줄여 여러 번 소환한다)
	local function newWorld(extra)
		extra = extra or {}
		local opts = { services = SERVICES, carrier = true }
		if not extra.cooldown then
			opts.config = { Vehicle = noCooldown }
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.cfg = world.Config.Vehicle
		world.deckCfg = world.Config.Carrier.Deck
		return world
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

	-- 갑판 패드 번호의 소환 요청을 하려는 군인(갑판 위에 선다)
	local function soldierOnDeck(world, carrier, name, padIndex)
		local player = world.addAirPilot(name)
		world.standOnDeck(player, carrier, padIndex)
		return player
	end

	t.describe("정지한 아군 항모 갑판 위에서 항공기를 소환한다", function()
		for _, vehicleId in { FIGHTER, HELI } do
			t.test(
				vehicleId
					.. ": 갑판 패드 1 위의 군인이 소환하면 패드 월드 위치·항모 방향·갑판 윗면 + 패드 두께 + 여유 높이에 생긴다",
				function()
					local world = newWorld()
					local carrier = world.addCarrier()
					local player = soldierOnDeck(world, carrier, "Soldier", 1)
					expect({ world.summonVehicle(player, vehicleId) }).toEqual({ true, "Ok" })
					local vehicle = vehiclesOf(world, vehicleId)[1]
					local pad = world.deckPadWorld(carrier, 1)
					local pivot = vehicle:GetPivot()
					expect(pivot.Position.X).toBeNear(pad.x, 1e-6)
					expect(pivot.Position.Z).toBeNear(pad.z, 1e-6)
					-- 차체 바닥 = 패드 윗면(항모 중심 + TopY + 두께) + 소환 여유
					local box, size = vehicle:GetBoundingBox()
					expect(box.Position.Y - size.Y / 2).toBeNear(pad.Y + world.cfg.Summon.SpawnClearance, 1e-6)
					expect(pad.Y).toBeNear(carrier.Vehicle:GetPivot().Position.Y + 7 + world.deckCfg.PadThickness, 1e-6)
					-- 방향 = 항모 방위(Yaw 270 = 동쪽) + 패드 Yaw
					expect(pivot.LookVector.X).toBeNear(-math.sin(math.rad(pad.Yaw)), 1e-6)
					expect(pivot.LookVector.Z).toBeNear(-math.cos(math.rad(pad.Yaw)), 1e-6)
					expect(pivot.LookVector.X).toBeNear(1, 1e-6)
					expect(world.Vehicle.isVehicle(vehicle)).toBe(true)
					expect(world.Vehicle.getOwner(vehicle)).toBe(player.UserId)
					expect(world.Vehicle.getCounters().DeckSummons).toBe(1)
				end
			)
		end

		t.test("항모를 돌리고 옮기면 패드가 항모를 따라간다(Yaw 90·임의 위치)", function()
			local world = newWorld()
			local carrier = world.addCarrier({ Yaw = 90, Position = Vector3.new(300, 25, -400) })
			local player = soldierOnDeck(world, carrier, "Soldier", 2)
			expect(world.summonVehicle(player, FIGHTER)).toBe(true)
			local pad = world.deckPadWorld(carrier, 2)
			local pivot = vehiclesOf(world, FIGHTER)[1]:GetPivot()
			expect(pivot.Position.X).toBeNear(pad.x, 1e-6)
			expect(pivot.Position.Z).toBeNear(pad.z, 1e-6)
			expect(pivot.LookVector.X).toBeNear(-1, 1e-6) -- 서쪽
		end)

		t.test(
			"항모 소유자가 아닌 군인도, 주인 없는 항모에서도 소환할 수 있다(사양: 모든 군인)",
			function()
				local world = newWorld()
				local owner = world.addAirPilot("Owner")
				local owned = world.addCarrier({ Owner = owner })
				local stranger = soldierOnDeck(world, owned, "Stranger", 1)
				expect({ world.summonVehicle(stranger, FIGHTER) }).toEqual({ true, "Ok" })
				local ownerless =
					world.addCarrier({ Position = Vector3.new(900, owned.Vehicle:GetPivot().Position.Y, -300) })
				local other = soldierOnDeck(world, ownerless, "Other", 1)
				expect({ world.summonVehicle(other, HELI) }).toEqual({ true, "Ok" })
				expect(world.Vehicle.getCounters().DeckSummons).toBe(2)
			end
		)

		t.test(
			"항모는 한 번 소환해도 사라지지 않고 같은 항모 갑판에서 두 명이 각자 한 대씩 소환한다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local first = soldierOnDeck(world, carrier, "First", 1)
				local second = soldierOnDeck(world, carrier, "Second", 2)
				expect(world.summonVehicle(first, FIGHTER)).toBe(true)
				expect(world.summonVehicle(second, HELI)).toBe(true)
				expect(#vehiclesOf(world, CARRIER)).toBe(1)
				expect(world.Vehicle.isVehicle(carrier.Vehicle)).toBe(true)
				local pads = { world.deckPadWorld(carrier, 1), world.deckPadWorld(carrier, 2) }
				local placed = {}
				for _, vehicle in { vehiclesOf(world, FIGHTER)[1], vehiclesOf(world, HELI)[1] } do
					local position = vehicle:GetPivot().Position
					for index, pad in pads do
						if math.abs(position.X - pad.x) < 1e-6 and math.abs(position.Z - pad.z) < 1e-6 then
							placed[index] = true
						end
					end
				end
				expect(placed[1]).toBe(true) -- 서로 다른 패드에 놓인다
				expect(placed[2]).toBe(true)
			end
		)
	end)

	t.describe("갑판 패드를 못 쓰는 경우는 NoPad 다", function()
		local function expectNoPad(world, player, vehicleId)
			expect({ world.summonVehicle(player, vehicleId or FIGHTER) }).toEqual({ false, "NoPad" })
			expect(#vehiclesOf(world, vehicleId or FIGHTER)).toBe(0)
		end

		t.test("갑판에서 멀리 떨어진 군인: 소환 범위(SummonRange) 밖", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldierOnDeck(world, carrier, "Far", 1)
			local pad = world.deckPadWorld(carrier, 1)
			local range = world.deckCfg.SummonRange
			-- 두 패드 모두에서 멀게(패드 1 에서 range + 1 만큼 선수 반대쪽, 높이는 갑판 위)
			world.moveVehicle(player.Character, Vector3.new(pad.x - range - 50, pad.Y + 3, pad.z))
			expectNoPad(world, player)
			expectNoPad(world, player, HELI)
		end)

		t.test(
			"바다 위(높이 차가 MaxVerticalGap 을 넘음)에서는 갑판 위가 아니다(경계 포함)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldierOnDeck(world, carrier, "Swimmer", 1)
				local pad = world.deckPadWorld(carrier, 1)
				local gap = world.deckCfg.MaxVerticalGap
				world.moveVehicle(player.Character, Vector3.new(pad.x, pad.Y - gap - 0.01, pad.z))
				expectNoPad(world, player)
				world.moveVehicle(player.Character, Vector3.new(pad.x, pad.Y - gap + 0.01, pad.z))
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ true, "Ok" })
			end
		)

		t.test(
			"항모가 이동 중(수평 속력 > MaxSummonSpeed)이면 NoPad, 한도 이하이면 된다(경계 포함)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldierOnDeck(world, carrier, "Soldier", 1)
				local limit = world.deckCfg.MaxSummonSpeed
				world.setCarrierSpeed(carrier, limit + 0.01)
				expectNoPad(world, player)
				expect(world.Vehicle.getCounters().SummonRejected.NoPad).toBe(1)
				world.setCarrierSpeed(carrier, limit)
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ true, "Ok" })
			end
		)

		t.test("파괴된 항모(잔해가 아직 남아 있어도)의 갑판에서는 소환할 수 없다", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldierOnDeck(world, carrier, "Soldier", 1)
			world.Vehicle.damage(carrier.Vehicle, 1e9, { Kind = "Heavy" })
			expect(world.Vehicle.getVehicleInfo(carrier.Vehicle).Alive).toBe(false)
			expectNoPad(world, player)
		end)

		t.test("민간 진영 항모(군 항모가 아님)는 갑판 패드를 만들지 않는다", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldierOnDeck(world, carrier, "Soldier", 1)
			local info = world.load("Shared/Data/Vehicles").Info[CARRIER]
			local before = info.Faction
			info.Faction = "Civilian"
			expect(#world.Vehicle.getCarriers()).toBe(1) -- 항모 목록은 진영과 무관하다
			expectNoPad(world, player)
			info.Faction = before
			expect(world.summonVehicle(player, FIGHTER)).toBe(true)
		end)

		t.test("항모가 없으면 갑판 필드 없는 7a 와 같다: 갑판이 있던 자리에서 NoPad", function()
			local world = newWorld()
			local player = world.addAirPilot("Soldier", { position = Vector3.new(895, 30, 289.5) })
			expectNoPad(world, player)
			expect(world.Vehicle.getCarriers()).toEqual({})
		end)
	end)

	t.describe("패드 점유·플레이어당 1대·항모 보존", function()
		t.test("두 패드가 모두 차면 세 번째 군인은 PadBusy(스냅샷 Pads.Air = Busy)", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local first = soldierOnDeck(world, carrier, "First", 1)
			local second = soldierOnDeck(world, carrier, "Second", 2)
			local third = soldierOnDeck(world, carrier, "Third") -- 갑판 가운데: 두 패드 모두 범위 안
			expect(world.summonVehicle(first, FIGHTER)).toBe(true)
			expect(world.summonVehicle(second, HELI)).toBe(true)
			expect({ world.summonVehicle(third, FIGHTER) }).toEqual({ false, "PadBusy" })
			expect(world.vehicleState(third).Pads.Air).toBe("Busy")
			expect(world.Vehicle.getCounters().SummonRejected.PadBusy).toBe(1)
			expect(world.Vehicle.getCounters().DeckSummons).toBe(2)
		end)

		t.test(
			"자기 선체가 자기 갑판 패드를 막지 않는다(항모 선체 점의 식별자로 제외)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldierOnDeck(world, carrier, "Soldier", 1)
				-- 항모 선체(길이 200)는 두 패드 위에 걸쳐 있다 — 그래도 Ready
				expect(world.vehicleState(player).Pads.Air).toBe("Ready")
				expect(world.summonVehicle(player, FIGHTER)).toBe(true)
			end
		)

		t.test(
			"다른 항모의 선체가 걸쳐 있는 갑판 패드는 막힌다(자기 항모만 제외)",
			function()
				local world = newWorld()
				local y = world.addCarrier({ Position = Vector3.new(900, 20, 300) }).Vehicle:GetPivot().Position.Y
				-- 같은 자리에 항모를 하나 더 둔다: 위쪽 항모의 패드 위에 아래쪽 항모 선체가 겹친다
				local lower = world.addCarrier({ Position = Vector3.new(900, y, 300) })
				local carriers = world.Vehicle.getCarriers()
				expect(#carriers).toBe(2)
				local player = world.addAirPilot("Soldier")
				world.standOnDeck(player, lower, 1)
				-- 두 항모가 같은 자리이므로 서로의 선체가 패드를 점유 → 어느 패드도 자유롭지 않다
				expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "PadBusy" })
			end
		)

		t.test(
			"같은 군인이 다시 소환하면 이전 항공기만 교체되고 항모·다른 사람의 차량은 남는다",
			function()
				local world = newWorld()
				local owner = world.addAirPilot("Owner")
				local carrier = world.addCarrier({ Owner = owner })
				local neighbor = world.addAirPilot("Neighbor") -- 공군기지에서 소환한 이웃의 헬기
				expect(world.summonVehicle(neighbor, HELI)).toBe(true)
				local helicopter = vehiclesOf(world, HELI)[1]
				world.standOnDeck(owner, carrier, 1)
				expect(world.summonVehicle(owner, FIGHTER)).toBe(true)
				local first = vehiclesOf(world, FIGHTER)[1]
				local despawned = {}
				world.Vehicle.Despawned:Connect(function(vehicle, _, reason)
					table.insert(despawned, { vehicle, reason })
				end)
				-- 이전 전투기가 아직 패드 1 을 차지한 채 새 헬기는 패드 2 에 놓이고, 그 뒤 전투기가 교체된다
				expect(world.summonVehicle(owner, HELI)).toBe(true)
				expect(world.Vehicle.isVehicle(first)).toBe(false)
				expect(#despawned).toBe(1)
				expect(despawned[1][1]).toBe(first)
				expect(despawned[1][2]).toBe("Resummon")
				expect(world.Vehicle.isVehicle(carrier.Vehicle)).toBe(true) -- 소유자의 항모는 남는다
				expect(world.Vehicle.isVehicle(helicopter)).toBe(true) -- 이웃의 헬기도 남는다
				expect(#world.Vehicle.getOwnedVehicles(owner)).toBe(2) -- 항모 + 새 헬기
				expect(#vehiclesOf(world, HELI)).toBe(2)
			end
		)
	end)

	t.describe("소환 검증은 6a 그대로다(해금·쿨다운·진영·살아 있음)", function()
		t.test("해금하지 않은 항공기는 갑판에서도 NotUnlocked", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = world.addAirPilot("Locked", { unlock = false })
			world.standOnDeck(player, carrier, 1)
			expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ false, "NotUnlocked" })
			world.unlock(player, FIGHTER)
			expect({ world.summonVehicle(player, FIGHTER) }).toEqual({ true, "Ok" })
		end)

		t.test("쿨다운 중에는 Cooldown(갑판 패드가 있어도 쿨다운이 먼저)", function()
			local world = newWorld({ cooldown = true })
			local carrier = world.addCarrier()
			local player = soldierOnDeck(world, carrier, "Soldier", 1)
			expect(world.summonVehicle(player, FIGHTER)).toBe(true)
			expect({ world.summonVehicle(player, HELI) }).toEqual({ false, "Cooldown" })
			world.advance(world.cfg.Summon.Cooldown + 1)
			expect(world.summonVehicle(player, HELI)).toBe(true)
		end)

		t.test("민간인은 WrongFaction, 사망한 군인은 NotAlive", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local civilian = world.addAirPilot("Civilian", { faction = "Civilian" })
			world.standOnDeck(civilian, carrier, 1)
			expect({ world.summonVehicle(civilian, FIGHTER) }).toEqual({ false, "WrongFaction" })
			local soldier = soldierOnDeck(world, carrier, "Dead", 1)
			soldier.Character:FindFirstChildOfClass("Humanoid").Health = 0
			expect({ world.summonVehicle(soldier, FIGHTER) }).toEqual({ false, "NotAlive" })
		end)
	end)

	t.describe("Vehicle.GetState 스냅샷: Pads(기지 + 갑판)·BasePads(갑판 제외)·Deck", function()
		t.test("갑판 위: Pads.Air = Ready · BasePads.Air = NoPad · Deck = Ready", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldierOnDeck(world, carrier, "Soldier", 1)
			local state = world.vehicleState(player)
			expect(state.Pads.Air).toBe("Ready")
			expect(state.BasePads.Air).toBe("NoPad")
			expect(state.Deck).toBe("Ready")
			expect(state.BasePads.Ground).toBe(state.Pads.Ground) -- 갑판 패드는 Air 종류뿐이라 다른 종류는 같다
			expect(state.BasePads.Ship).toBe(state.Pads.Ship)
		end)

		t.test("항모가 움직이면 Deck = Moving 이고 Pads.Air 는 NoPad, 멀어지면 None", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldierOnDeck(world, carrier, "Soldier", 1)
			world.setCarrierSpeed(carrier, world.deckCfg.MaxSummonSpeed + 1)
			local state = world.vehicleState(player)
			expect(state.Deck).toBe("Moving")
			expect(state.Pads.Air).toBe("NoPad")
			world.setCarrierSpeed(carrier, 0)
			local pad = world.deckPadWorld(carrier, 1)
			world.moveVehicle(player.Character, Vector3.new(pad.x - 400, pad.Y + 3, pad.z))
			expect(world.vehicleState(player).Deck).toBe("None")
		end)

		t.test("공군기지(갑판 아님): Pads.Air = BasePads.Air = Ready · Deck = None", function()
			local world = newWorld()
			world.addCarrier()
			local player = world.addAirPilot("Pilot")
			local state = world.vehicleState(player)
			expect(state.Pads.Air).toBe("Ready")
			expect(state.BasePads.Air).toBe("Ready")
			expect(state.Deck).toBe("None")
			expect(world.summonVehicle(player, FIGHTER)).toBe(true)
			expect(world.Vehicle.getCounters().DeckSummons).toBe(0) -- 기지 소환은 갑판 소환이 아니다
		end)

		t.test("항모가 없는 세계의 스냅샷은 Deck = None · BasePads = Pads", function()
			local world = newWorld()
			local player = world.addAirPilot("Pilot")
			local state = world.vehicleState(player)
			expect(state.Deck).toBe("None")
			expect(state.BasePads).toEqual(state.Pads)
		end)
	end)

	t.describe("항모 목록(getCarriers·getCarrier): 살아 있는 항모만, 일련번호 순", function()
		t.test(
			"식별자는 C 숫자, 생성 순서대로 늘고 소유자·진영·위치·방위·속력을 담는다",
			function()
				local world = newWorld()
				local owner = world.addAirPilot("Owner")
				local first =
					world.addCarrier({ Owner = owner, Position = Vector3.new(900, 20, 300), Yaw = 90, Speed = 3 })
				local second = world.addCarrier({ Position = Vector3.new(900, 20, -300), Yaw = 270 })
				local list = world.Vehicle.getCarriers()
				expect(#list).toBe(2)
				local firstSerial = tonumber(string.match(list[1].Id, "^C(%d+)$"))
				local secondSerial = tonumber(string.match(list[2].Id, "^C(%d+)$"))
				expect(firstSerial).never.toBeNil()
				expect(secondSerial).toBeGreaterThan(firstSerial)
				expect(list[1].Model).toBe(first.Vehicle)
				expect(list[2].Model).toBe(second.Vehicle)
				expect(list[1].OwnerUserId).toBe(owner.UserId)
				expect(list[2].OwnerUserId).toBeNil()
				expect(list[1].Faction).toBe("Military")
				expect(list[1].Yaw).toBeNear(math.rad(90), 1e-6)
				expect(list[2].Yaw).toBeNear(math.rad(270) - 2 * math.pi, 1e-6) -- atan2 범위 (-pi, pi]
				expect(list[1].Speed).toBeNear(3, 1e-6)
				expect(list[2].Speed).toBeNear(0, 1e-6)
				expect(list[1].Position.X).toBeNear(900, 1e-6)
				expect(world.Vehicle.getCarrier(list[2].Id).Model).toBe(second.Vehicle)
				expect(world.carrierId(first)).toBe(list[1].Id)
			end
		)

		t.test(
			"파괴됐거나 디스폰된 항모는 목록에서 빠지고 getCarrier 는 nil, 항모가 아닌 차량은 목록에 없다",
			function()
				local world = newWorld()
				local first = world.addCarrier()
				local second = world.addCarrier({ Position = Vector3.new(900, 20, -300) })
				world.addShip({ Driver = false, Position = Vector3.new(900, 20, 900) }) -- 구축함
				local ids = { world.carrierId(first), world.carrierId(second) }
				expect(#world.Vehicle.getCarriers()).toBe(2)
				world.Vehicle.damage(first.Vehicle, 1e9, { Kind = "Heavy" })
				expect(#world.Vehicle.getCarriers()).toBe(1)
				expect(world.Vehicle.getCarrier(ids[1])).toBeNil()
				world.Vehicle.despawn(second.Vehicle, "Server")
				expect(world.Vehicle.getCarriers()).toEqual({})
				expect(world.Vehicle.getCarrier(ids[2])).toBeNil()
				expect(world.Vehicle.getCarrier("없는 식별자")).toBeNil()
				expect(world.Vehicle.getCarrier(42)).toBeNil()
			end
		)

		t.test(
			"식별자는 Init 을 다시 불러도 재사용되지 않는다(일련번호는 서버 수명 동안 늘기만 한다)",
			function()
				local world = newWorld()
				local first = world.addCarrier()
				local firstId = world.carrierId(first)
				world.Vehicle.despawn(first.Vehicle, "Server")
				expect(world.init()).toBeNil()
				local second = world.addCarrier()
				expect(world.carrierId(second)).never.toBe(firstId)
			end
		)
	end)
end
