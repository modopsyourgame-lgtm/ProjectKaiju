--!nonstrict
-- CombatService 인간 자동 회복 시뮬레이션 스펙. 계약: docs/stages/stage-4.md §3.7(자동 회복), §7(기본 회복 제거) / D-087.
-- 사양 문장: Roblox 기본 회복(캐릭터 Health 스크립트)을 끄고, 인간(군대·민간인)만 "마지막 피격 뒤 RegenDelay 초가 지나면 초당 RegenPerSecond"로 회복한다.
--   외부 피해(applyDamage 가 아닌 경로로 깎인 체력)도 피격으로 감지해 지연을 다시 건다. 괴수 회복은 5단계이고 이 서비스는 건드리지 않는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService" },
			combat = { fakes = { "SpawnService", "PointsService" } },
			config = config,
		})
		expect(world.init()).toBeNil()
		world.Combat = world.Services.CombatService
		return world
	end

	local function human(world, name, faction, opts)
		local player = world.addPlayer(name)
		opts = opts or {}
		opts.position = Vector3.new(0, 5, 0)
		local model, humanoid = world.spawnCharacter(player, faction, opts)
		return player, model, humanoid
	end

	-- 시간을 seconds 만큼 흘리고 Heartbeat 를 그만큼의 dt 로 한 번 발화한다(RegenTickInterval 이상이어야 처리된다)
	local function step(world, seconds)
		world.advance(seconds)
		world.heartbeat(seconds)
	end

	local function damage(world, attacker, victim, amount)
		return world.call(
			world.Combat.applyDamage,
			{ Victim = victim, Amount = amount, Kind = "Bullet", Attacker = attacker }
		)
	end

	local function newDuel(config)
		local world = newWorld(config)
		local attacker = human(world, "Attacker", "Military")
		local victim, model, humanoid = human(world, "Victim", "Civilian")
		return world, attacker, victim, model, humanoid
	end

	t.describe("스폰 때 체력 설정과 기본 회복 제거(방어)", function()
		t.test(
			"군대·민간인은 MaxHealth = Health = HumanMaxHealth 로 설정되고 괴수 체력은 건드리지 않는다",
			function()
				local world = newWorld({
					Combat = function(section)
						section.HumanMaxHealth = 150
					end,
				})
				for _, faction in { "Military", "Civilian" } do
					local _, _, humanoid = human(world, "P" .. faction, faction)
					expect(humanoid.MaxHealth).toBe(150)
					expect(humanoid.Health).toBe(150)
				end
				local _, _, monster = human(world, "Mon", "Monster")
				expect(monster.MaxHealth).toBe(100) -- 시험 세계 기본값 그대로(5단계가 정한다)
			end
		)

		t.test(
			"스폰한 캐릭터에 기본 Health 스크립트가 있으면 지운다(서버가 직접 만든 캐릭터 방어)",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				world.select(player, "Military")
				local model = world.addCharacter(player, {})
				local script = world.newInstance("Script", "Health")
				script.Parent = model
				local other = world.newInstance("Script", "Animate")
				other.Parent = model
				world.fakes.SpawnService.spawned(player, model, "Military")
				expect(world.isDestroyed(script)).toBe(true)
				expect(world.isDestroyed(other)).toBe(false)
			end
		)
	end)

	t.describe("회복 규칙: 피격 뒤 RegenDelay, 그 뒤 초당 RegenPerSecond, 상한까지", function()
		t.test(
			"피격 뒤 RegenDelay 가 지나기 전에는 회복하지 않고, 지난 뒤부터 초당 RegenPerSecond 씩 오른다",
			function()
				local world, attacker, victim, _, humanoid = newDuel()
				local combat = world.Config.Combat
				damage(world, attacker, victim, 30)
				expect(humanoid.Health).toBe(70)
				local elapsed = 0
				while elapsed + combat.RegenTickInterval <= combat.RegenDelay do
					step(world, combat.RegenTickInterval)
					elapsed += combat.RegenTickInterval
					expect(humanoid.Health).toBe(70) -- 지연 중(정확히 RegenDelay 에 도달한 틱도 아직 0)
				end
				step(world, combat.RegenTickInterval)
				expect(humanoid.Health).toBeNear(70 + combat.RegenPerSecond * combat.RegenTickInterval, 1e-9)
				step(world, combat.RegenTickInterval)
				expect(humanoid.Health).toBeNear(70 + combat.RegenPerSecond * combat.RegenTickInterval * 2, 1e-9)
			end
		)

		t.test("MaxHealth 를 넘어 오르지 않는다", function()
			local world, attacker, victim, _, humanoid = newDuel()
			damage(world, attacker, victim, 10)
			step(world, world.Config.Combat.RegenDelay + 100)
			expect(humanoid.Health).toBe(humanoid.MaxHealth)
			step(world, 10)
			expect(humanoid.Health).toBe(humanoid.MaxHealth)
		end)

		t.test("다시 맞으면 지연이 새로 시작된다(applyDamage 의 유효 데미지)", function()
			local world, attacker, victim, _, humanoid = newDuel()
			local combat = world.Config.Combat
			damage(world, attacker, victim, 20)
			step(world, combat.RegenDelay - 1)
			damage(world, attacker, victim, 20)
			local lowest = humanoid.Health
			step(world, combat.RegenDelay - 1) -- 두 번째 피격 기준으로는 아직 지연 중
			expect(humanoid.Health).toBe(lowest)
			step(world, 2)
			expect(humanoid.Health).toBeGreaterThan(lowest)
		end)

		t.test(
			"applyDamage 를 거치지 않은 피해(낙하·다른 스크립트)도 다음 틱에 피격으로 감지해 지연을 건다",
			function()
				local world, _, _, _, humanoid = newDuel()
				local combat = world.Config.Combat
				humanoid.Health = 60 -- 직접 대입(외부 피해)
				step(world, combat.RegenTickInterval) -- 이 틱에서 감지
				step(world, combat.RegenDelay - combat.RegenTickInterval)
				expect(humanoid.Health).toBe(60)
				step(world, 2 * combat.RegenTickInterval)
				expect(humanoid.Health).toBeGreaterThan(60)
			end
		)

		t.test("Heartbeat 는 RegenTickInterval 이 쌓일 때만 처리한다(잔틱은 건너뛴다)", function()
			local world, attacker, victim, _, humanoid = newDuel()
			local combat = world.Config.Combat
			damage(world, attacker, victim, 30)
			world.advance(combat.RegenDelay + 3)
			world.heartbeat(combat.RegenTickInterval / 5)
			expect(humanoid.Health).toBe(70) -- 아직 한 틱이 안 찼다
			world.heartbeat(combat.RegenTickInterval)
			expect(humanoid.Health).toBeGreaterThan(70)
		end)

		t.test(
			"회복량은 시계 기준이라 Heartbeat 가 늦어져도 지연이 끝난 뒤의 시간만큼만 오른다(과잉 회복 없음)",
			function()
				local world, attacker, victim, _, humanoid = newDuel()
				local combat = world.Config.Combat
				damage(world, attacker, victim, 50)
				step(world, combat.RegenDelay + 2) -- 한 번의 큰 틱: 지연 뒤 2 초 분량
				expect(humanoid.Health).toBeNear(50 + combat.RegenPerSecond * 2, 1e-9)
			end
		)
	end)

	t.describe("회복하지 않는 경우", function()
		t.test("괴수는 회복하지 않는다(RegenFactions.Monster = false)", function()
			local world = newWorld()
			local attacker = human(world, "Attacker", "Military")
			local monster, _, humanoid = human(world, "Mon", "Monster")
			damage(world, attacker, monster, 30)
			step(world, world.Config.Combat.RegenDelay + 20)
			expect(humanoid.Health).toBe(70)
		end)

		t.test("죽은 캐릭터는 회복하지 않고 틱이 오류를 내지 않는다", function()
			local world, attacker, victim, _, humanoid = newDuel()
			damage(world, attacker, victim, 500)
			expect(humanoid.Health).toBe(0)
			step(world, world.Config.Combat.RegenDelay + 20)
			expect(humanoid.Health).toBe(0)
			expect(#world.taskErrors).toBe(0)
		end)

		t.test("리스폰하면 새 캐릭터는 가득 찬 체력에서 새 회복 상태로 시작한다", function()
			local world, attacker, victim, _, humanoid = newDuel()
			damage(world, attacker, victim, 500)
			world.flush()
			local _, fresh = world.spawnCharacter(victim, "Civilian", { skipSelect = true })
			expect(fresh.Health).toBe(fresh.MaxHealth)
			step(world, world.Config.Combat.RegenDelay + 20)
			expect(fresh.Health).toBe(fresh.MaxHealth)
			expect(humanoid.Health).toBe(0)
		end)

		t.test("플레이어가 나가도 Heartbeat 는 오류 없이 돌고 연결은 늘지 않는다", function()
			local world = newWorld()
			local baseline = world.RunService.Heartbeat:Count()
			for index = 1, 3 do
				local player = human(world, "P" .. index, "Military")
				world.removePlayer(player)
			end
			step(world, 5)
			expect(world.RunService.Heartbeat:Count()).toBe(baseline)
			expect(#world.taskErrors).toBe(0)
		end)
	end)
end
