--!nonstrict
-- MonsterService 업그레이드 효과·재생 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.6(UpgradeChanged·Heartbeat 재생·정리), 결정 D-103·D-105.
-- 사양: "업그레이드 3종(최대 체력, 감지 범위, 재생력)은 괴수마다 따로 사고 따로 저장하며 다른 괴수로 승계되지 않는다"(이번 단계는 효과 적용) /
--   "체력이 매우 높고 재생도 있어서" → 업그레이드는 살아 있는 몸에 즉시 반영되고(체력 비율 유지), 재생은 Heartbeat 한 곳에서 틱마다 오른다.
-- 실제 MonsterService·MonsterBody 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020). 주의: MonsterBody 폴더는 Map 폴더 자리에 올린 뒤 이름을 Monster 로 바꾼다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local FAKES = { "SpawnService", "ShopService", "MapService", "PointsService" }

	local function newWorld(config, services)
		local world = ServiceWorld.new({
			services = services or { "FactionService", "RelationService", "CombatService", "MonsterService" },
			monster = { fakes = FAKES, spawnPoints = "default" },
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.spawnFake = world.fakes.SpawnService
		world.shop = world.fakes.ShopService
		return world
	end

	local function spawnReal(world, monsterId)
		local player = world.addPlayer("P" .. tostring(world.nextUserId))
		expect(world.select(player, "Monster")).toBe(true)
		world.shop.setUnlocked(player, monsterId)
		expect(world.Monster.setSelection(player, monsterId)).toBe(true)
		local fake = world.spawnFake
		local cframe = fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
		model.Name = player.Name
		model:PivotTo(cframe)
		model.Parent = world.workspace
		player.Character = model
		model:SetAttribute("Faction", "Monster")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		humanoid.Died:Connect(function()
			fake.died(player, model, "Monster")
		end)
		fake.spawned(player, model, "Monster")
		world.flush()
		return player, model, humanoid
	end

	local function step(world, seconds)
		world.advance(seconds)
		world.heartbeat(seconds)
	end

	local function expectedStats(world, monsterId, levels)
		local item = world.load("Shared/UnlockCatalog").Items[monsterId]
		return world.load("Shared/Logic/MonsterStats").compute(
			{ Config = world.Config.Monster, Upgrades = world.Config.Shop.Upgrades },
			{ Family = item.Family, Habitat = item.Habitat, Tier = item.Tier, Levels = levels }
		)
	end

	local function writeCount(world, humanoid)
		return #world.humanoidWrites(humanoid)
	end

	t.describe("UpgradeChanged: 살아 있는 몸에 즉시 재계산", function()
		t.test(
			"최대 체력 업그레이드: MaxHealth 가 레벨 효과만큼 오르고 체력 비율은 그대로(가득이면 가득)",
			function()
				local world = newWorld()
				local player, _, humanoid = spawnReal(world, "Bio_Land_T1")
				local base = humanoid.MaxHealth
				world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 5)
				local stats = expectedStats(world, "Bio_Land_T1", { MaxHealth = 5 })
				expect(humanoid.MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
				expect(humanoid.MaxHealth).toBeGreaterThan(base)
				expect(humanoid.Health).toBeNear(humanoid.MaxHealth, 1e-6)
				expect(world.Monster.getStats(player).MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
			end
		)

		t.test(
			"피해를 입은 상태에서도 체력 비율을 유지한다(절반이면 새 최대 체력의 절반)",
			function()
				local world = newWorld()
				local player, _, humanoid = spawnReal(world, "Bio_Land_T1")
				humanoid.Health = humanoid.MaxHealth / 2
				world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 10)
				expect(humanoid.Health / humanoid.MaxHealth).toBeNear(0.5, 1e-9)
				world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 0) -- 내려도 비율 유지
				expect(humanoid.Health / humanoid.MaxHealth).toBeNear(0.5, 1e-9)
			end
		)

		t.test(
			"체력이 1 에 가까워도 업그레이드 때문에 죽지 않는다(살아 있으면 최소 1)",
			function()
				local world = newWorld()
				local player, _, humanoid = spawnReal(world, "Bio_Land_T1")
				humanoid.Health = 0.01
				world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 3)
				expect(humanoid.Health).toBeGreaterThanOrEqual(1)
				expect(world.Monster.getMonsterId(player)).toBe("Bio_Land_T1")
			end
		)

		t.test(
			"감지 범위 업그레이드는 Attribute DetectionRange 를 즉시 갱신한다(5b 가 읽는다)",
			function()
				local world = newWorld()
				local player, model = spawnReal(world, "Bio_Land_T1")
				local before = model:GetAttribute("DetectionRange")
				world.shop.setUpgradeLevel(player, "Bio_Land_T1", "DetectionRange", 5)
				local stats = expectedStats(world, "Bio_Land_T1", { DetectionRange = 5 })
				expect(model:GetAttribute("DetectionRange")).toBeNear(stats.DetectionRange, 1e-6)
				expect(model:GetAttribute("DetectionRange")).toBeGreaterThan(before)
			end
		)

		t.test("재생력 업그레이드는 재생량(getStats().RegenPerSecond)을 즉시 올린다", function()
			local world = newWorld()
			local player = spawnReal(world, "Bio_Land_T1")
			local before = world.Monster.getStats(player).RegenPerSecond
			world.shop.setUpgradeLevel(player, "Bio_Land_T1", "Regen", 4)
			local stats = expectedStats(world, "Bio_Land_T1", { Regen = 4 })
			expect(world.Monster.getStats(player).RegenPerSecond).toBeNear(stats.RegenPerSecond, 1e-9)
			expect(stats.RegenPerSecond).toBeGreaterThan(before)
		end)

		t.test("최대 레벨을 넘는 레벨은 최대 레벨 효과로 자른다", function()
			local world = newWorld()
			local player, _, humanoid = spawnReal(world, "Bio_Land_T1")
			local maxLevel = world.Config.Shop.Upgrades.MaxHealth.MaxLevel
			world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", maxLevel + 50)
			local stats = expectedStats(world, "Bio_Land_T1", { MaxHealth = maxLevel })
			expect(humanoid.MaxHealth).toBeNear(stats.MaxHealth, 1e-6)
		end)

		t.test(
			"다른 괴수의 업그레이드는 무시한다(승계 없음): 살아 있는 몸의 값·쓰기 기록이 그대로",
			function()
				local world = newWorld()
				local player, model, humanoid = spawnReal(world, "Bio_Land_T1")
				local writes = writeCount(world, humanoid)
				local attrWrites = #world.attrLog(model)
				world.shop.setUpgradeLevel(player, "Bio_Sea_T1", "MaxHealth", 10)
				world.shop.setUpgradeLevel(player, "NonBio_Land_T1", "Regen", 10)
				expect(writeCount(world, humanoid)).toBe(writes)
				expect(#world.attrLog(model)).toBe(attrWrites)
				expect(humanoid.MaxHealth).toBeNear(expectedStats(world, "Bio_Land_T1", {}).MaxHealth, 1e-6)
			end
		)

		t.test("효과가 같으면 다시 쓰지 않는다(같은 레벨 재통지)", function()
			local world = newWorld()
			local player, model, humanoid = spawnReal(world, "Bio_Land_T1")
			world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 2)
			local writes = writeCount(world, humanoid)
			local attrWrites = #world.attrLog(model)
			world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 2)
			expect(writeCount(world, humanoid)).toBe(writes)
			expect(#world.attrLog(model)).toBe(attrWrites)
		end)

		t.test(
			"죽은 몸·괴수 몸이 없는 플레이어의 업그레이드 통지는 아무 일도 하지 않는다",
			function()
				local world = newWorld()
				local player, _, humanoid = spawnReal(world, "Bio_Land_T1")
				humanoid.Health = 0
				world.flush()
				world.shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 3) -- 오류 없이 무시
				local other = world.addPlayer("O")
				world.shop.setUpgradeLevel(other, "Bio_Land_T1", "MaxHealth", 3)
				expect(world.taskErrors).toEqual({})
				expect(world.Monster.getStats(player)).toBeNil()
			end
		)
	end)

	t.describe("재생(Heartbeat 한 곳, Regen.TickInterval)", function()
		t.test("지연 없이(Delay 0) 틱마다 RegenPerSecond × 경과만큼 오른다", function()
			local world = newWorld()
			local player, _, humanoid = spawnReal(world, "Bio_Land_T1")
			local tick = world.Config.Monster.Regen.TickInterval
			local regen = world.Monster.getStats(player).RegenPerSecond
			humanoid.Health = 1000
			step(world, tick) -- 첫 틱: 직전 틱에서 체력이 줄어든 것을 피격으로 보지만 Delay 0 이라 바로 회복
			expect(humanoid.Health).toBeNear(1000 + regen * tick, 1e-6)
			step(world, tick)
			expect(humanoid.Health).toBeNear(1000 + regen * tick * 2, 1e-6)
		end)

		t.test(
			"틱 간격보다 짧은 Heartbeat 는 모아서 처리한다(Heartbeat 쪼개기에 강하다)",
			function()
				local world = newWorld()
				local _, _, humanoid = spawnReal(world, "Bio_Land_T1")
				local tick = world.Config.Monster.Regen.TickInterval
				humanoid.Health = 1000
				world.advance(tick / 2)
				world.heartbeat(tick / 2)
				expect(humanoid.Health).toBe(1000)
				world.advance(tick / 2)
				world.heartbeat(tick / 2)
				expect(humanoid.Health).toBeGreaterThan(1000)
			end
		)

		t.test("MaxHealth 를 넘어 오르지 않는다. 가득이면 변화 없음", function()
			local world = newWorld()
			local _, _, humanoid = spawnReal(world, "Bio_Land_T1")
			humanoid.Health = humanoid.MaxHealth - 1
			step(world, 1)
			expect(humanoid.Health).toBe(humanoid.MaxHealth)
			step(world, 1)
			expect(humanoid.Health).toBe(humanoid.MaxHealth)
		end)

		t.test("서버가 멈췄다 돌아와도 MaxStep 이상은 한꺼번에 회복하지 않는다", function()
			local world = newWorld()
			local player, _, humanoid = spawnReal(world, "Bio_Land_T1")
			local config = world.Config.Monster
			local regen = world.Monster.getStats(player).RegenPerSecond
			humanoid.Health = 1000
			step(world, config.Regen.MaxStep * 100)
			expect(humanoid.Health).toBeNear(1000 + regen * config.Regen.MaxStep, 1e-6)
		end)

		t.test(
			"Regen.Delay 가 있으면 마지막 피격(체력이 줄어든 것)으로부터 그 시간이 지나야 회복한다",
			function()
				local world = newWorld({
					Monster = function(section)
						section.Regen.Delay = 2
					end,
				})
				local _, _, humanoid = spawnReal(world, "Bio_Land_T1")
				local tick = world.Config.Monster.Regen.TickInterval
				humanoid.Health = 1000 -- applyDamage 가 아닌 경로의 감소도 피격으로 감지한다
				step(world, tick)
				step(world, 1)
				expect(humanoid.Health).toBe(1000) -- 지연 중
				step(world, 1.5)
				expect(humanoid.Health).toBeGreaterThan(1000)
				local healed = humanoid.Health
				humanoid.Health = healed - 500 -- 다시 맞으면 지연이 새로 시작된다
				step(world, 1)
				expect(humanoid.Health).toBe(healed - 500)
			end
		)

		t.test("죽은 뒤에는 재생하지 않는다(Health 0 유지, 오류 없음)", function()
			local world = newWorld()
			local _, _, humanoid = spawnReal(world, "Bio_Land_T1")
			humanoid.Health = 0
			world.flush()
			step(world, 5)
			expect(humanoid.Health).toBe(0)
			expect(world.taskErrors).toEqual({})
		end)

		t.test(
			"스폰 직후 체력이 가득이라 첫 틱에 이상이 없다. 인간 진영 체력은 건드리지 않는다",
			function()
				local world = newWorld()
				local _, _, humanoid = spawnReal(world, "Bio_Land_T1")
				step(world, 1)
				expect(humanoid.Health).toBe(humanoid.MaxHealth)
				local soldier = world.addPlayer("S")
				local _, soldierHumanoid = world.spawnCharacter(soldier, "Military", {})
				soldierHumanoid.Health = 10
				step(world, 0.1) -- 괴수 서비스 틱은 인간을 건드리지 않는다(인간 회복은 4단계)
				expect(soldierHumanoid.Health).toBe(10)
			end
		)
	end)

	t.describe("Heartbeat 연결 수와 정리", function()
		t.test(
			"MonsterService 는 Heartbeat 연결을 정확히 하나 더한다. Init 을 다시 불러도 겹치지 않는다",
			function()
				local without = newWorld(nil, { "FactionService", "RelationService", "CombatService" })
				local world = newWorld()
				local baseline = without.RunService.Heartbeat:Count()
				expect(world.RunService.Heartbeat:Count()).toBe(baseline + 1)
				expect(world.Monster.Init(world.ctx)).toBeNil()
				expect(world.RunService.Heartbeat:Count()).toBe(baseline + 1)
				-- 다시 Init 해도 플레이어 상태(선택)는 남는다
				local player = world.addPlayer("A")
				world.select(player, "Monster")
				world.Monster.setSelection(player, "Bio_Sea_T1")
				world.Monster.Init(world.ctx)
				expect(world.Monster.getSelection(player)).toBe("Bio_Sea_T1")
			end
		)

		t.test(
			"플레이어가 나가면 선택·몸 상태를 지우고 이후 틱에서 오류가 나지 않는다",
			function()
				local world = newWorld()
				local player = spawnReal(world, "Bio_Land_T1")
				world.removePlayer(player)
				expect(world.Monster.getSelection(player)).toBeNil()
				expect(world.Monster.getMonsterId(player)).toBeNil()
				expect(world.Monster.getStats(player)).toBeNil()
				step(world, 2)
				expect(world.taskErrors).toEqual({})
			end
		)

		t.test("Init 을 다시 불러도 Select 처리가 겹치지 않는다(Selected 시그널 한 번)", function()
			local world = newWorld()
			world.Monster.Init(world.ctx)
			local player = world.addPlayer("A")
			world.select(player, "Monster")
			local count = 0
			world.Monster.Selected:Connect(function()
				count += 1
			end)
			world.invoke(player, "Monster.Select", "Bio_Sea_T1")
			expect(count).toBe(1)
		end)
	end)
end
