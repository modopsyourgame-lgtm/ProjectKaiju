--!nonstrict
-- MonsterService 환경(물/육지) 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.6(Heartbeat 환경 판정·드레인), 결정 D-105·D-106·D-110.
-- 사양: "바다형 = 물에서는 속도·체력·공격속도가 모두 우월하다. 육지(그리고 항행 불가 폭의 강)에 오르면 체력이 주기적으로 감소하고 공격속도가 크게 느려진다."
--   → 물 판정(MapService.isNavigable)이 바뀌면 능력치 배율이 바뀌고(체력 비율 유지), 육지에서는 DrainInterval 마다 최대 체력 × DrainFraction 이
--   applyDamage(Kind = Environment, 공격자 없음)로 깎인다. 맵 정보를 모르면 중립(영구 드레인 금지). 육지·항공형은 영향 없음.
-- 실제 MonsterService·MonsterBody·CombatService 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020). 주의: MonsterBody 폴더는 Map 폴더 자리에 올린 뒤 이름을 Monster 로 바꾼다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local FAKES = { "SpawnService", "ShopService", "MapService", "PointsService" }

	local function newWorld(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "MonsterService" },
			monster = { fakes = opts.fakes or FAKES, spawnPoints = "default" },
			config = {
				Monster = function(section)
					-- 체력 비율·드레인 양을 정확히 보려고 재생을 끈다(재생은 monsterservice_stats_sim 이 본다)
					section.Family.Bio.RegenPerSecond = 0
					section.Family.NonBio.RegenPerSecond = 0
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Monster = world.Services.MonsterService
		world.Combat = world.Services.CombatService
		world.spawnFake = world.fakes.SpawnService
		world.mapFake = world.fakes.MapService
		world.drains = {} -- 환경 피해 기록
		world.Combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
			if kind == "Environment" then
				table.insert(
					world.drains,
					{ attacker = attacker, victim = victim, amount = amount, effective = effective, info = info }
				)
			end
		end)
		return world
	end

	local function spawnReal(world, monsterId, name, position)
		local player = world.addPlayer(name or ("P" .. tostring(world.nextUserId)))
		expect(world.select(player, "Monster")).toBe(true)
		world.fakes.ShopService.setUnlocked(player, monsterId)
		expect(world.Monster.setSelection(player, monsterId)).toBe(true)
		local fake = world.spawnFake
		local cframe = fake.provider("Spawn", "Monster")(player)
		local model = fake.provider("Character", "Monster")(player)
		model.Name = player.Name
		model:PivotTo(cframe or CFrame.new(position or Vector3.new(0, 30, 0)))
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

	-- 시간을 envTick 걸음으로 흘린다
	local function run(world, seconds)
		local envTick = world.Config.Monster.EnvTickInterval
		local elapsed = 0
		while elapsed + 1e-9 < seconds do
			local dt = math.min(envTick, seconds - elapsed)
			step(world, dt)
			elapsed += dt
		end
	end

	local function expectedStats(world, monsterId, env)
		local item = world.load("Shared/UnlockCatalog").Items[monsterId]
		local config = world.Config.Monster
		return world
			.load("Shared/Logic/MonsterStats")
			.compute({ Config = config, Upgrades = world.Config.Shop.Upgrades }, {
				Family = item.Family,
				Habitat = item.Habitat,
				Tier = item.Tier,
				EnvMultiplier = world.load("Shared/Logic/Habitat").environmentMultiplier(config, item.Habitat, env),
			})
	end

	-- 물 판정: x < 0 이 물
	local function waterWest(world)
		world.mapFake.setNavigable(function(x)
			return x < 0
		end)
	end

	local function placeAt(world, model, x)
		world.moveCharacter(model, Vector3.new(x, 30, 0))
	end

	t.describe("물 ↔ 육지 전환: 배율·MonsterOffWater·체력 비율", function()
		t.test(
			"물에서 육지로: 체력·속도·공격속도 배율이 불이익으로 바뀌고 MonsterOffWater 가 켜진다. 체력 비율은 유지",
			function()
				local world = newWorld()
				waterWest(world)
				local player, model, humanoid = spawnReal(world, "Bio_Sea_T1")
				placeAt(world, model, -50)
				step(world, world.Config.Monster.EnvTickInterval)
				local water = expectedStats(world, "Bio_Sea_T1", "Water")
				local land = expectedStats(world, "Bio_Sea_T1", "Land")
				expect(humanoid.MaxHealth).toBeNear(water.MaxHealth, 1e-6)
				expect(model:GetAttribute("MonsterOffWater")).toBe(false)
				humanoid.Health = humanoid.MaxHealth / 2
				placeAt(world, model, 50) -- 육지
				step(world, world.Config.Monster.EnvTickInterval)
				expect(humanoid.MaxHealth).toBeNear(land.MaxHealth, 1e-6)
				expect(humanoid.Health / humanoid.MaxHealth).toBeNear(0.5, 1e-9)
				expect(humanoid.WalkSpeed).toBeNear(land.WalkSpeed, 1e-9)
				expect(model:GetAttribute("MonsterOffWater")).toBe(true)
				expect(model:GetAttribute("MonsterAttackCooldown")).toBeNear(land.AttackCooldown, 1e-9)
				expect(land.AttackCooldown).toBeGreaterThan(water.AttackCooldown) -- 공격속도가 크게 느려진다
				expect(world.Monster.getStats(player).AttackRate).toBeNear(land.AttackRate, 1e-9)
				placeAt(world, model, -50) -- 다시 물: 우월 배율이 돌아오고 비율은 계속 유지
				step(world, world.Config.Monster.EnvTickInterval)
				expect(humanoid.MaxHealth).toBeNear(water.MaxHealth, 1e-6)
				expect(humanoid.Health / humanoid.MaxHealth).toBeNear(0.5, 1e-9)
				expect(humanoid.WalkSpeed).toBeNear(water.WalkSpeed, 1e-9)
				expect(model:GetAttribute("MonsterOffWater")).toBe(false)
			end
		)

		t.test(
			"EnvTickInterval 보다 짧은 시간에는 판정하지 않는다(Heartbeat 한 곳의 누적기)",
			function()
				local world = newWorld()
				waterWest(world)
				local _, model, humanoid = spawnReal(world, "Bio_Sea_T1")
				placeAt(world, model, -50)
				step(world, world.Config.Monster.EnvTickInterval)
				local water = humanoid.MaxHealth
				placeAt(world, model, 50)
				step(world, world.Config.Monster.EnvTickInterval / 2)
				expect(humanoid.MaxHealth).toBe(water) -- 아직
				step(world, world.Config.Monster.EnvTickInterval / 2)
				expect(humanoid.MaxHealth).never.toBe(water)
			end
		)

		t.test("해안을 오가도 체력 비율이 그대로라 이득이 없다(왕복 후 같은 값)", function()
			local world = newWorld()
			waterWest(world)
			local _, model, humanoid = spawnReal(world, "NonBio_Sea_T1")
			placeAt(world, model, -50)
			step(world, world.Config.Monster.EnvTickInterval)
			humanoid.Health = humanoid.MaxHealth * 0.3
			local before = humanoid.Health
			for index = 1, 6 do
				placeAt(world, model, if index % 2 == 1 then 50 else -50)
				step(world, world.Config.Monster.EnvTickInterval)
			end
			expect(humanoid.Health).toBeNear(before, 1e-6)
		end)
	end)

	t.describe("육지 드레인(Kind = Environment, 공격자 없음)", function()
		t.test(
			"육지가 DrainInterval 지속될 때마다 최대 체력 × DrainFraction 이 applyDamage 로 깎인다",
			function()
				local world = newWorld()
				world.mapFake.setNavigable(false)
				local player, _, humanoid = spawnReal(world, "Bio_Sea_T1")
				local rules = world.Config.Monster.Environment.Sea
				local land = expectedStats(world, "Bio_Sea_T1", "Land")
				local expectedAmount = land.MaxHealth * rules.DrainFraction
				-- 육지에 스폰했으므로 육지 누적이 스폰 시각부터 시작한다: 한 간격이 지나기 전에는 깎지 않는다
				run(world, rules.DrainInterval - world.Config.Monster.EnvTickInterval)
				expect(#world.drains).toBe(0)
				run(world, world.Config.Monster.EnvTickInterval)
				expect(#world.drains).toBe(1)
				local drain = world.drains[1]
				expect(drain.attacker).toBeNil() -- 공격자 없음
				expect(drain.victim == player).toBe(true)
				expect(drain.info.Source).toBe("HabitatDrain")
				expect(drain.amount).toBeNear(expectedAmount, 1e-6)
				local afterFirst = humanoid.Health
				expect(afterFirst).toBeLessThan(humanoid.MaxHealth)
				run(world, rules.DrainInterval)
				expect(#world.drains).toBe(2)
			end
		)

		t.test("물에 들어가면 중단되고 누적 시간이 0 으로 돌아간다", function()
			local world = newWorld()
			waterWest(world)
			local _, model = spawnReal(world, "Bio_Sea_T1")
			local rules = world.Config.Monster.Environment.Sea
			placeAt(world, model, 50)
			run(world, rules.DrainInterval - world.Config.Monster.EnvTickInterval)
			expect(#world.drains).toBe(0)
			placeAt(world, model, -50) -- 간격이 차기 직전에 물에 들어간다
			run(world, rules.DrainInterval * 2)
			expect(#world.drains).toBe(0)
			placeAt(world, model, 50) -- 다시 육지: 처음부터 한 간격을 기다려야 한다(첫 판정 틱에 누적 시작)
			run(world, rules.DrainInterval)
			expect(#world.drains).toBe(0)
			run(world, world.Config.Monster.EnvTickInterval)
			expect(#world.drains).toBe(1)
		end)

		t.test("서버가 멈췄다 돌아와도 한 번에 한 번만 깎는다(폭주 없음)", function()
			local world = newWorld()
			world.mapFake.setNavigable(false)
			spawnReal(world, "Bio_Sea_T1")
			step(world, world.Config.Monster.EnvTickInterval) -- 육지 상태 시작
			step(world, 100 * world.Config.Monster.Environment.Sea.DrainInterval)
			expect(#world.drains).toBe(1)
		end)

		t.test(
			"육지에서 죽으면 킬 크레딧 창 안의 마지막 가해 인간에게 킬이 간다(4단계 경로 그대로)",
			function()
				local world = newWorld()
				world.mapFake.setNavigable(false)
				local monster, _, humanoid = spawnReal(world, "Bio_Sea_T1")
				local killer = world.addPlayer("Killer")
				world.spawnCharacter(killer, "Military", { position = Vector3.new(500, 30, 500) })
				humanoid.Health = 10
				expect(
					world.call(
						world.Combat.applyDamage,
						{ Attacker = killer, Victim = monster, Amount = 1, Kind = "Bullet" }
					).Applied
				).toBe(true)
				local killed = {}
				world.Combat.Killed:Connect(function(who, victim, kind)
					table.insert(killed, { who, victim, kind })
				end)
				run(world, world.Config.Monster.Environment.Sea.DrainInterval + world.Config.Monster.EnvTickInterval)
				expect(humanoid.Health).toBe(0)
				expect(#killed).toBe(1)
				expect(killed[1][1] == killer).toBe(true)
				expect(killed[1][2] == monster).toBe(true)
				expect(killed[1][3]).toBe("Environment")
				expect(#world.fakes.PointsService.kills).toBe(1) -- 포인트는 4단계 경로(awardKill)
				expect(world.Monster.getMonsterId(monster)).toBeNil() -- 죽은 몸은 정리된다
			end
		)

		t.test(
			"가해자가 없으면 킬러 없이 죽는다(자연사). 이후 틱은 오류 없이 지나간다",
			function()
				local world = newWorld()
				world.mapFake.setNavigable(false)
				local monster, _, humanoid = spawnReal(world, "Bio_Sea_T1")
				humanoid.Health = 10
				local killed = {}
				world.Combat.Killed:Connect(function(who)
					table.insert(killed, { killer = who })
				end)
				run(world, 10)
				expect(humanoid.Health).toBe(0)
				expect(#killed).toBe(1)
				expect(killed[1].killer).toBeNil()
				expect(world.Monster.getMonsterId(monster)).toBeNil()
				expect(world.taskErrors).toEqual({})
				expect(#world.drains).toBe(1)
			end
		)
	end)

	t.describe("맵 정보가 없을 때는 중립(영구 드레인 금지)", function()
		t.test("플랜이 없으면 바다형도 중립: 배율·드레인 없음, MonsterOffWater false", function()
			local world = newWorld()
			world.mapFake.setNavigable(false)
			world.mapFake.plan = nil
			local _, model, humanoid = spawnReal(world, "Bio_Sea_T1", nil, Vector3.new(0, 30, 0)) -- 공급자는 nil 을 주므로 위치를 직접 정한다
			local neutral = expectedStats(world, "Bio_Sea_T1", "Neutral")
			expect(humanoid.MaxHealth).toBeNear(neutral.MaxHealth, 1e-6)
			run(world, 10)
			expect(#world.drains).toBe(0)
			expect(model:GetAttribute("MonsterOffWater")).toBe(false)
			expect(humanoid.MaxHealth).toBeNear(neutral.MaxHealth, 1e-6)
		end)

		t.test(
			"맵이 아직 준비되지 않았으면 중립이고, 준비되면 실제 위치로 판정한다",
			function()
				local world = newWorld()
				world.mapFake.setNavigable(false)
				local _, _, humanoid = spawnReal(world, "Bio_Sea_T1")
				world.mapFake.ready = false
				run(world, 5)
				expect(#world.drains).toBe(0)
				world.mapFake.ready = true
				run(world, world.Config.Monster.Environment.Sea.DrainInterval + world.Config.Monster.EnvTickInterval)
				expect(#world.drains).toBe(1)
				expect(humanoid.MaxHealth).toBeNear(expectedStats(world, "Bio_Sea_T1", "Land").MaxHealth, 1e-6)
			end
		)

		t.test("MapService 자체가 없어도 중립이다", function()
			local world = newWorld({ fakes = { "SpawnService", "ShopService", "PointsService" } })
			local player = world.addPlayer("A")
			world.select(player, "Monster")
			world.Monster.setSelection(player, "Bio_Sea_T1")
			local model = world.spawnFake.provider("Character", "Monster")(player)
			model.Parent = world.workspace
			player.Character = model
			model:SetAttribute("Faction", "Monster")
			world.spawnFake.spawned(player, model, "Monster")
			run(world, 10)
			expect(#world.drains).toBe(0)
			expect(world.Monster.getMonsterId(player)).toBe("Bio_Sea_T1")
		end)
	end)

	t.describe("육지형·항공형은 환경 영향이 없다", function()
		for _, monsterId in { "Bio_Land_T1", "NonBio_Land_T1", "Bio_Air_T1", "NonBio_Air_T1" } do
			t.test(
				monsterId
					.. ": 물이든 육지든 능력치가 그대로이고 드레인이 없다(물 판정을 부르지도 않는다)",
				function()
					local world = newWorld()
					waterWest(world)
					local player, model, humanoid = spawnReal(world, monsterId)
					local base = expectedStats(world, monsterId, "Neutral")
					local calls = world.mapFake.navigableCalls
					for _, x in { -50, 50, -50, 50 } do
						placeAt(world, model, x)
						run(world, 3)
					end
					expect(#world.drains).toBe(0)
					expect(humanoid.MaxHealth).toBeNear(base.MaxHealth, 1e-6)
					expect(world.Monster.getStats(player).AttackCooldown).toBeNear(base.AttackCooldown, 1e-9)
					expect(model:GetAttribute("MonsterOffWater")).toBe(false)
					expect(world.mapFake.navigableCalls).toBe(calls)
				end
			)
		end
	end)
end
