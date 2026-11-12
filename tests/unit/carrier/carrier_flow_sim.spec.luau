--!nonstrict
-- 항모 갑판 종단 흐름 시뮬레이션 스펙(진짜 SpawnService·FactionService·VehicleService·SpawnChoiceService 소스를 ServiceWorld 의 가짜 세계에서 함께 실행). 계약: docs/stages/stage-7b.md §9.2, D-188~D-199.
-- 사양 문장: "항공모함: 모든 군인이 항모 갑판을 스폰 지점으로 골라 항공 유닛(전투기, 헬기)을 소환할 수 있다. … 항모는 반경 안의 아군 함선 체력을 주기적으로 수리·회복한다."
-- 시나리오: 항모 소환(소유자) → 다른 군인이 선택 → 사망 → 갑판 부활 → 갑판에서 전투기 소환 → 부상 함선 수리 → 항모 파괴 → 선택 해제(알림) → 사망 → 기지 폴백 부활.
-- 세부 규칙은 vehicleservice_deck_*·spawnchoiceservice_sim·spawnservice_override_sim 이 본다. 여기서는 서비스끼리 이어서 한 번에 돌 때 약속이 지켜지는지만 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ShipWorld = require("../../support/ShipWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local MILITARY = "Military"
	local CARRIER, FIGHTER = "Mil_Carrier_T1", "Mil_Fighter_T1"
	local BASE_SPAWN = CFrame.new(-100, 25, -100)

	local function newWorld()
		local world = ServiceWorld.new({
			services = {
				"FactionService",
				"RelationService",
				"CombatService",
				"SpawnService",
				"VehicleService",
				"SpawnChoiceService",
			},
			carrier = { fakes = { "ShopService", "PointsService", "MapService" } },
			config = {
				Debug = function(cfg)
					cfg.TestSpawn.Enabled = false
				end,
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.Choice = world.Services.SpawnChoiceService
		world.Services.SpawnService.registerSpawnProvider(MILITARY, function()
			return BASE_SPAWN -- 기지(기존 스폰 흐름)
		end)
		return world
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	t.test(
		"항모 소환 → 다른 군인 선택 → 사망 → 갑판 부활 → 전투기 소환 → 수리 → 항모 파괴 → 폴백 부활",
		function()
			local world = newWorld()
			local groundY = world.Config.Map.GroundY

			-- 1) 소유자가 해군기지 부두 끝에서 항모를 소환한다(기존 7a 경로)
			local owner = world.addPlayer("Owner")
			world.spawnPlayer(owner, MILITARY)
			world.unlock(owner, CARRIER)
			world.moveVehicle(owner.Character, Vector3.new(ShipWorld.PIER_STAND.x, groundY + 1, ShipWorld.PIER_STAND.z))
			expect({ world.summonVehicle(owner, CARRIER) }).toEqual({ true, "Ok" })
			local carriers = world.Vehicle.getCarriers()
			expect(#carriers).toBe(1)
			local carrier = carriers[1]
			expect(carrier.OwnerUserId).toBe(owner.UserId)

			-- 2) 다른 군인이 기지에서 스폰했다가 항모 갑판을 고른다(소유자가 아니어도 된다)
			local soldier = world.addPlayer("Soldier")
			near(world.spawnPlayer(soldier, MILITARY).Position, -100, 25, -100) -- 처음에는 기지
			world.advance(1.1)
			local snapshot = world.invoke(soldier, "Spawn.GetChoices")
			expect(#snapshot.Carriers).toBe(1)
			expect(snapshot.Carriers[1].Id).toBe(carrier.Id)
			expect(snapshot.Carriers[1].IsMine).toBe(false)
			expect(snapshot.Carriers[1].DeckUsable).toBe(true)
			expect(snapshot.Current).toBeNil()
			world.advance(0.6)
			expect({ world.invoke(soldier, "Spawn.SetChoice", carrier.Id) }).toEqual({ true, "Ok", carrier.Id })

			-- 3) 사망 → 부활 쿨타임 → 갑판 부활 지점(항모 현재 자세의 월드 좌표)에 놓인다
			local cframe, character = world.respawn(soldier)
			local spawn = world.deckSpawnWorld(carrier.Model, 1)
			near(cframe.Position, spawn.Position.X, spawn.Position.Y, spawn.Position.Z)
			expect(character).toBe(soldier.Character)
			expect(soldier:GetAttribute("SpawnPhase")).toBe("Alive")
			-- 선택하지 않은 소유자는 기지로 부활한다
			near(world.respawn(owner).Position, -100, 25, -100)
			expect(world.Choice.getCounters().DeckSpawns).toBe(1)

			-- 4) 갑판에서 전투기를 소환한다(해금은 서버 확인)
			expect({ world.summonVehicle(soldier, FIGHTER) }).toEqual({ false, "NotUnlocked" })
			world.unlock(soldier, FIGHTER)
			expect({ world.summonVehicle(soldier, FIGHTER) }).toEqual({ true, "Ok" })
			expect(world.Vehicle.getCounters().DeckSummons).toBe(1)
			local fighter = world.Vehicle.getOwnedVehicles(soldier)[1]
			expect(fighter:GetAttribute("VehicleId")).toBe(FIGHTER)
			local pads = { world.deckPadWorld(carrier.Model, 1), world.deckPadWorld(carrier.Model, 2) }
			local position = fighter:GetPivot().Position
			local onDeck = false
			for _, pad in pads do
				if math.abs(position.X - pad.x) < 1e-6 and math.abs(position.Z - pad.z) < 1e-6 then
					onDeck = true
				end
			end
			expect(onDeck).toBe(true)
			expect(world.Vehicle.isVehicle(carrier.Model)).toBe(true) -- 갑판 소환이 항모를 디스폰하지 않는다

			-- 5) 항모 곁의 부상 함선이 수리 틱마다 회복한다
			local destroyer = world.addShip({
				Driver = false,
				Position = carrier.Model:GetPivot().Position + Vector3.new(0, 0, 120),
				Health = 1000,
			})
			local ticksBefore = world.Vehicle.getCounters().RepairTicks
			world.stepRepair()
			local perTick = world.Config.Vehicle.Stats.Mil_Destroyer_T1.MaxHealth
				* world.Config.Carrier.Repair.AmountRatio
			expect(destroyer.vehicleHealth()).toBeNear(1000 + perTick, 1e-6)
			expect(world.Vehicle.getCounters().RepairTicks).toBe(ticksBefore + 1)

			-- 6) 항모가 파괴되면 선택이 지워지고 본인에게만 알린다(수리도 멈춘다)
			world.Vehicle.damage(carrier.Model, 1e9, { Kind = "Heavy" })
			expect(world.Choice.getChoice(soldier)).toBeNil()
			local sent = world.firedTo(soldier, "Spawn.ChoiceChanged")
			expect(#sent).toBe(1)
			expect(sent[1].args[1].Reason).toBe("CarrierGone")
			expect(#world.firedTo(owner, "Spawn.ChoiceChanged")).toBe(0)
			local ticks = world.Vehicle.getCounters().RepairTicks
			world.stepRepair(3)
			expect(world.Vehicle.getCounters().RepairTicks).toBe(ticks) -- 살아 있는 항모가 없다
			expect(destroyer.vehicleHealth()).toBeNear(1000 + perTick, 1e-6)

			-- 7) 다시 사망하면 기지(기존 스폰 흐름)로 부활한다
			near(world.respawn(soldier).Position, -100, 25, -100)
			expect(world.Choice.getCounters().DeckSpawns).toBe(1) -- 늘지 않았다
			expect(world.taskErrors).toEqual({})

			-- 8) 오버라이드 호출 기록: 선택이 있던 부활은 CFrame, 없던 부활은 nil
			local results = {}
			for _, call in world.spawnChoiceCalls do
				if call.Player == soldier then
					table.insert(results, call.Result ~= nil)
				end
			end
			expect(results).toEqual({ false, true, false }) -- 첫 스폰(선택 전) · 갑판 부활 · 폴백 부활
		end
	)

	t.test(
		"항모가 두 척이면 고른 쪽 갑판에 부활하고, 사람마다 다른 지점에 놓인다",
		function()
			local world = newWorld()
			local first = world.addCarrier({ Position = Vector3.new(900, 20, 300) })
			local second = world.addCarrier({ Position = Vector3.new(900, 20, -600) })
			local players = {}
			for index = 1, 3 do
				local player = world.addPlayer("P" .. index)
				world.spawnPlayer(player, MILITARY)
				world.advance(0.6)
				expect(select(1, world.invoke(player, "Spawn.SetChoice", second.CarrierId))).toBe(true)
				players[index] = player
			end
			local positions = {}
			for index, player in players do
				local cframe = world.respawn(player)
				positions[index] = cframe.Position
				-- 두 번째 항모(z = -600 근처) 갑판 위
				expect(math.abs(cframe.Position.Z + 600)).toBeLessThan(150)
			end
			expect(positions[1]).never.toEqual(positions[2])
			for index = 1, 3 do
				for other = index + 1, 3 do
					local dx = positions[index].X - positions[other].X
					local dz = positions[index].Z - positions[other].Z
					expect(math.sqrt(dx * dx + dz * dz)).toBeGreaterThan(world.Config.Carrier.Spawn.OccupyRadius)
				end
			end
			expect(first.CarrierId).never.toBe(second.CarrierId)
			expect(world.taskErrors).toEqual({})
		end
	)
end
