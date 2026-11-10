--!nonstrict
-- MonsterService 근접 공격 → 차량 시뮬레이션 스펙(실제 MonsterService·CombatService·VehicleService·RelationService·FactionService 소스를 가짜 세계에서 실행, D-020).
-- 계약: docs/stages/stage-6a.md §3.7, 결정 D-134·D-135. 사양 문장: "괴수 근접은 중간"(차량 피해 배율). 괴수가 차량을 때리는 길(onAttack → gatherCandidates → applyDamage(Victim = 차량 Model, Kind = Melee))이
--   실제로 이어지는지 본다(CombatService 차량 분기만 applyDamage 로 직접 부르는 시험은 combatservice_vehicle_sim 에 있다).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local MONSTER_AT = Vector3.new(0, 30, 0)
	local FORWARD = Vector3.new(0, 0, -1)

	local function newWorld()
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService", "MonsterService" },
			vehicle = true,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = true
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.Combat = world.Services.CombatService
		world.Vehicle = world.Services.VehicleService
		world.damaged, world.killed = {}, {}
		world.Combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
			table.insert(world.damaged, { attacker, victim, amount, effective, kind, info })
		end)
		world.Combat.Killed:Connect(function(killer, victim, kind)
			table.insert(world.killed, { killer, victim, kind })
		end)
		world.hits = nil
		world.Monster.Attacked:Connect(function(_, _, _, _, info)
			world.hits = info.Hits
		end)
		return world
	end

	-- 5a 근접 시험과 같은 방식으로 실제 MonsterService 의 스폰 공급자 경로를 거쳐 괴수를 둔다
	local function spawnMonster(world)
		local player = world.addPlayer("M")
		expect(world.select(player, "Monster")).toBe(true)
		world.fakes.ShopService.setUnlocked(player, "Bio_Land_T1")
		expect(world.Monster.setSelection(player, "Bio_Land_T1")).toBe(true)
		local fake = world.fakes.SpawnService
		fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
		model.Name = player.Name
		model:PivotTo(CFrame.new(MONSTER_AT))
		model.Parent = world.workspace
		player.Character = model
		model:SetAttribute("Faction", "Monster")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		humanoid.Died:Connect(function()
			fake.died(player, model, "Monster")
		end)
		fake.spawned(player, model, "Monster")
		world.flush()
		return player
	end

	local function attack(world, player)
		world.fireEvent(player, "Monster.Attack", FORWARD)
	end

	local function health(vehicle)
		return vehicle:GetAttribute("VehicleHealth")
	end

	local function carAt(world, z, id)
		return world.Vehicle.summonForTest(id or "Civ_Vehicle_1", CFrame.new(Vector3.new(0, 30, z)))
	end

	local function contains(list, value)
		for _, item in list do
			if item == value then
				return true
			end
		end
		return false
	end

	t.describe("괴수 근접 → 차량 Model 이 피해자", function()
		t.test(
			"앞의 차량을 때리면 applyDamage(Victim = 차량, Kind = Melee)가 닿아 내구도가 줄고 Hits 에 차량이 든다(포인트·킬 크레딧 없음)",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local vehicle = carAt(world, -15)
				local max = health(vehicle)
				attack(world, monster)
				expect(health(vehicle)).toBeLessThan(max)
				expect(#world.damaged).toBe(1)
				local event = world.damaged[1]
				expect(event[1] == monster).toBe(true)
				expect(event[2] == vehicle).toBe(true)
				expect(event[5]).toBe("Melee")
				expect(event[6].Source).toBe("Bio_Land_T1")
				expect(max - health(vehicle)).toBeNear(event[4], 1e-6)
				-- 배율: 요청 피해(능력치 × 진영 배율) × 차량 Melee 배율
				local stats = world.Monster.getStats(monster)
				local versus = world.Config.Combat.VersusMultiplier.Monster.Civilian
				expect(event[3]).toBeNear(
					stats.AttackDamage * versus * world.Config.Vehicle.DamageMultiplier.Melee,
					1e-6
				)
				expect(contains(world.hits, vehicle)).toBe(true)
				expect(#world.fakes.PointsService.calls).toBe(0)
			end
		)

		t.test(
			"사거리 밖·뒤쪽 차량은 맞지 않는다. 한 차량은 파트가 여럿이어도 한 번만 맞는다",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local range = world.Monster.getStats(monster).AttackRange
				local far = carAt(world, -(range + 60))
				local behind = carAt(world, 40)
				local front = carAt(world, -10)
				attack(world, monster)
				expect(health(far)).toBe(world.Config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth)
				expect(health(behind)).toBe(world.Config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth)
				expect(health(front)).toBeLessThan(world.Config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth)
				expect(#world.damaged).toBe(1) -- 파트가 여러 개여도 피해는 한 번
			end
		)

		t.test(
			"차량은 경계 상자 반경만큼 가장자리까지 맞는다(중심이 사거리 밖이어도 몸이 닿으면)",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local range = world.Monster.getStats(monster).AttackRange
				local probe = carAt(world, -300)
				local _, size = probe:GetBoundingBox()
				world.Vehicle.despawn(probe)
				local radius = Vector3.new(size.X, 0, size.Z).Magnitude / 2
				local reachable = carAt(world, -(range + radius - 0.5))
				attack(world, monster)
				expect(health(reachable)).toBeLessThan(world.Config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth)
				world.Vehicle.despawn(reachable)
				world.advance(world.Monster.getStats(monster).AttackCooldown + 0.5)
				local unreachable = carAt(world, -(range + radius + 2))
				attack(world, monster)
				expect(health(unreachable)).toBe(world.Config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth)
			end
		)

		t.test(
			"파괴된 차량(잔해)은 후보가 아니다: 피해도 Hits 도 없고 CleaveCap 자리도 쓰지 않는다",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local wreck = carAt(world, -8)
				world.Vehicle.damage(wreck, 1e9, { Kind = "Environment" })
				local live = carAt(world, -25)
				attack(world, monster)
				expect(health(wreck)).toBe(0)
				expect(contains(world.hits, wreck)).toBe(false)
				expect(contains(world.hits, live)).toBe(true)
				expect(#world.damaged).toBe(1)
				expect(world.damaged[1][2] == live).toBe(true)
			end
		)

		t.test("내구도를 다 깎으면 Killed 가 한 번(킬러 = 괴수 플레이어)", function()
			local world = newWorld()
			local monster = spawnMonster(world)
			local vehicle = carAt(world, -15)
			world.Vehicle.damage(vehicle, health(vehicle) - 1, { Kind = "Environment" })
			attack(world, monster)
			expect(health(vehicle)).toBe(0)
			expect(#world.killed).toBe(1)
			expect(world.killed[1][1] == monster).toBe(true)
			expect(world.killed[1][2] == vehicle).toBe(true)
			expect(world.killed[1][3]).toBe("Melee")
		end)

		t.test(
			"차량 안에 앉은 탑승자는 따로 맞지 않는다: 차량이 대신 맞아 내구도가 줄고 탑승자 체력은 그대로다",
			function()
				local world = newWorld()
				local monster = spawnMonster(world)
				local vehicle = carAt(world, -15)
				local driver = world.addPlayer("Driver")
				local _, driverHumanoid =
					world.addHuman(driver, { faction = "Military", position = Vector3.new(0, 30, -15) })
				local seat = vehicle:FindFirstChild("SeatDriver")
				world.moveCharacter(driver.Character, seat.Position)
				world.triggerSeat(driver, seat)
				expect(world.seatOf(driver)).never.toBeNil()
				local max = world.Config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth
				attack(world, monster)
				expect(health(vehicle)).toBeLessThan(max)
				expect(driverHumanoid.Health).toBe(driverHumanoid.MaxHealth)
				expect(contains(world.hits, vehicle)).toBe(true)
				expect(contains(world.hits, driver.Character)).toBe(false)
			end
		)

		t.test("차량에서 내린 사람은 다시 직접 맞는다", function()
			local world = newWorld()
			local monster = spawnMonster(world)
			local person = world.addPlayer("Person")
			local _, humanoid = world.addHuman(person, { faction = "Military", position = Vector3.new(0, 30, -15) })
			attack(world, monster)
			expect(humanoid.Health).toBeLessThan(humanoid.MaxHealth)
		end)

		t.test(
			"VehicleService 가 없는 세계에서는 기존 동작 그대로다(차량 후보 없음, 오류 없음)",
			function()
				local world = ServiceWorld.new({
					services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
					monster = {
						fakes = { "SpawnService", "ShopService", "MapService", "PointsService" },
						spawnPoints = "default",
					},
				})
				expect(world.init()).toBeNil()
				world.start()
				local monster = world.addPlayer("M")
				expect(world.select(monster, "Monster")).toBe(true)
				world.fakes.ShopService.setUnlocked(monster, "Bio_Land_T1")
				world.Services.MonsterService.setSelection(monster, "Bio_Land_T1")
				local fake = world.fakes.SpawnService
				fake.provider("Spawn", "Monster")(monster)
				local model = fake.provider("Character", "Monster")(monster)
				model:PivotTo(CFrame.new(MONSTER_AT))
				model.Parent = world.workspace
				monster.Character = model
				model:SetAttribute("Faction", "Monster")
				fake.spawned(monster, model, "Monster")
				world.flush()
				local part = world.addPart(Vector3.new(0, 30, -10), Vector3.new(4, 4, 4), "Crate")
				expect(part).never.toBeNil()
				world.fireEvent(monster, "Monster.Attack", FORWARD)
				expect(world.Services.MonsterService.getCounters().Attacks).toBe(1)
			end
		)
	end)
end
