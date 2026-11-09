--!nonstrict
-- CombatService 포인트 연결 시뮬레이션 스펙. 계약: docs/stages/stage-4.md §3.7(applyDamage ⑥⑦), §9.2 / D-008, D-088.
-- 사양 문장: "괴수: 인간을 처치하면 포인트를 얻는다. 군대와 민간인: 적에게 준 데미지에 비례해 포인트를 얻는다."
--   → 피해마다 PointsService.awardDamage(공격자, 피해자, 유효 데미지), 킬마다 awardKill(킬러, 피해자). 둘 다 플레이어이고 서로 다르며
--   RelationService.isEnemy 이거나 Config.Points.NonEnemyMultiplier > 0 일 때만 부른다(양·지급 가능 여부는 PointsService 가 다시 판정한다).
-- 가짜 PointsService 는 호출만 기록한다(tests/support/CombatWorld.newPointsService).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local CombatWorld = require("../../support/CombatWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	-- overrides: nil(기본 가짜 PointsService) | false(없음) | { throwOnCall = true }
	local function newWorld(pointsMode, config)
		local overrides = nil
		if pointsMode == false then
			overrides = { PointsService = false }
		elseif type(pointsMode) == "table" then
			overrides = function(w)
				return { PointsService = CombatWorld.newPointsService(w, pointsMode) }
			end
		end
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService" },
			combat = { fakes = { "SpawnService", "PointsService" } },
			overrides = overrides,
			config = config,
		})
		expect(world.init()).toBeNil()
		world.Combat = world.Services.CombatService
		world.points = world.Services.PointsService
		world.killed = {}
		world.Combat.Killed:Connect(function(killer, victim, kind)
			table.insert(world.killed, { killer, victim, kind })
		end)
		return world
	end

	local function human(world, name, faction)
		local player = world.addPlayer(name)
		local model, humanoid = world.spawnCharacter(player, faction, { position = Vector3.new(0, 5, 0) })
		return player, model, humanoid
	end

	local function hit(world, attacker, victim, amount, kind, extra)
		local request = { Victim = victim, Amount = amount, Kind = kind or "Bullet", Attacker = attacker }
		for key, value in extra or {} do
			request[key] = value
		end
		return world.call(world.Combat.applyDamage, request)
	end

	t.describe("적에게 준 데미지에 비례(awardDamage)와 처치(awardKill)", function()
		t.test(
			"군대가 괴수에게 준 유효 데미지를 awardDamage(공격자, 피해자, 유효 데미지)로 위임한다",
			function()
				local world = newWorld()
				local military = human(world, "M", "Military")
				local monster = human(world, "Mon", "Monster")
				hit(world, military, monster, 30)
				expect(#world.points.calls).toBe(1)
				local call = world.points.calls[1]
				expect(call.Kind).toBe("Damage")
				expect(call.Player == military).toBe(true)
				expect(call.Victim == monster).toBe(true)
				expect(call.Effective).toBe(30)
			end
		)

		t.test("민간인도 같은 규칙이고, 유효 데미지에서 과잉 데미지는 빠진다", function()
			local world = newWorld()
			local civilian = human(world, "C", "Civilian")
			local monster, _, humanoid = human(world, "Mon", "Monster")
			humanoid.Health = 12
			hit(world, civilian, monster, 50)
			expect(world.points.damages[1].Effective).toBe(12)
		end)

		t.test(
			"괴수가 인간을 처치하면 awardKill(킬러, 피해자), 한 번의 일격에서는 awardDamage 가 먼저다",
			function()
				local world = newWorld()
				local monster = human(world, "Mon", "Monster")
				local civilian, _, humanoid = human(world, "C", "Civilian")
				humanoid.Health = 10
				hit(world, monster, civilian, 50, "Melee")
				expect(#world.points.calls).toBe(2)
				expect(world.points.calls[1].Kind).toBe("Damage")
				expect(world.points.calls[2].Kind).toBe("Kill")
				expect(world.points.calls[2].Player == monster).toBe(true)
				expect(world.points.calls[2].Victim == civilian).toBe(true)
				expect(#world.points.kills).toBe(1)
			end
		)

		t.test(
			"applyDamage 를 거치지 않은 사망(환경)도 크레딧 창 안의 괴수에게 awardKill 이 간다",
			function()
				local world = newWorld()
				local monster = human(world, "Mon", "Monster")
				local civilian, _, humanoid = human(world, "C", "Civilian")
				hit(world, monster, civilian, 20, "Melee")
				world.advance(2)
				humanoid.Health = 0
				world.flush()
				expect(#world.points.kills).toBe(1)
				expect(world.points.kills[1].Player == monster).toBe(true)
			end
		)
	end)

	t.describe("포인트가 없는 경우", function()
		t.test(
			"인간↔인간은 NonEnemyMultiplier 가 0 이면 awardDamage·awardKill 을 부르지 않는다(데미지·킬은 그대로)",
			function()
				local world = newWorld()
				local military = human(world, "M", "Military")
				local civilian, _, humanoid = human(world, "C", "Civilian")
				humanoid.Health = 10
				local result = hit(world, military, civilian, 50)
				expect(result.Killed).toBe(true)
				expect(#world.killed).toBe(1)
				expect(#world.points.calls).toBe(0)
			end
		)

		t.test(
			"NonEnemyMultiplier > 0 이면 인간↔인간도 위임한다(양은 PointsService 가 정한다)",
			function()
				local world = newWorld(nil, {
					Points = function(section)
						section.NonEnemyMultiplier = 1
					end,
				})
				local military = human(world, "M", "Military")
				local civilian, _, humanoid = human(world, "C", "Civilian")
				humanoid.Health = 10
				hit(world, military, civilian, 50)
				expect(#world.points.damages).toBe(1)
				expect(#world.points.kills).toBe(1)
			end
		)

		t.test(
			"더미·자해·공격자 없음·AttackerFaction 만 있는 공격(포탑)은 포인트가 없다",
			function()
				local world = newWorld()
				local military = human(world, "M", "Military")
				local civilian = human(world, "C", "Civilian")
				local monster = human(world, "Mon", "Monster")
				local dummy = world.addDummy(Vector3.new(50, 5, 0))
				hit(world, military, dummy, 20)
				hit(world, military, military, 20, "Explosion")
				hit(world, nil, civilian, 20, "Environment")
				hit(world, nil, monster, 20, "Heavy", { AttackerFaction = "Military" })
				expect(#world.points.calls).toBe(0)
			end
		)

		t.test(
			"같은 클랜이라 데미지가 없으면 포인트도 없다. ForceField 로 유효 0 이어도 없다",
			function()
				local world = newWorld(nil, {
					Points = function(section)
						section.NonEnemyMultiplier = 1
					end,
				})
				local a = human(world, "A", "Military")
				local b, bModel = human(world, "B", "Military")
				world.Relation.setClanResolver(function()
					return true
				end)
				expect(hit(world, a, b, 20).Code).toBe("NotAllowed")
				world.Relation.setClanResolver(nil)
				world.setForceField(bModel, true)
				expect(hit(world, a, b, 20).Effective).toBe(0)
				expect(#world.points.calls).toBe(0)
			end
		)

		t.test("킬러가 나간 뒤의 사망은 awardKill 이 없다", function()
			local world = newWorld()
			local monster = human(world, "Mon", "Monster")
			local civilian, _, humanoid = human(world, "C", "Civilian")
			hit(world, monster, civilian, 20, "Melee")
			world.removePlayer(monster)
			humanoid.Health = 0
			world.flush()
			expect(#world.points.kills).toBe(0)
			expect(#world.killed).toBe(1)
		end)
	end)

	t.describe("PointsService 가 없거나 오류가 나도 데미지 처리는 계속한다", function()
		t.test("PointsService 가 ctx.Services 에 없어도 데미지·킬·시그널은 그대로다", function()
			local world = newWorld(false)
			expect(world.points).toBeNil()
			local monster = human(world, "Mon", "Monster")
			local civilian, _, humanoid = human(world, "C", "Civilian")
			humanoid.Health = 10
			local result = hit(world, monster, civilian, 50, "Melee")
			expect(result.Applied).toBe(true)
			expect(result.Killed).toBe(true)
			expect(#world.killed).toBe(1)
			expect(#world.taskErrors).toBe(0)
		end)

		t.test(
			"PointsService 가 오류를 내도 pcall 로 버티고 경고만 남긴다(킬 처리도 이어진다)",
			function()
				local world = newWorld({ throwOnCall = true })
				local monster = human(world, "Mon", "Monster")
				local civilian, _, humanoid = human(world, "C", "Civilian")
				humanoid.Health = 10
				local result = hit(world, monster, civilian, 50, "Melee")
				expect(result.Applied).toBe(true)
				expect(result.Killed).toBe(true)
				expect(#world.killed).toBe(1)
				expect(#world.points.calls).toBe(2) -- awardDamage 가 던져도 awardKill 은 시도한다
				expect(world.warned("PointsService")).toBe(true)
				expect(humanoid.Health).toBe(0)
			end
		)
	end)
end
