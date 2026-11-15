--!nonstrict
-- 방공 포탑 아군 오사 금지 시뮬레이션 스펙(실제 AntiAirService·ProjectileService·CombatService·FactionService·VehicleService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.7·§9.2, 결정 D-211.
-- 배경: AttackerFaction = Military 폭발은 CombatService 의 피아 표로는 군인·민간인을 그대로 맞힌다(공격자 플레이어가 없어 같은 클랜 보호가 작동하지 않는다).
--   그래서 포탑 포탄은 TargetFactions = { "Monster" } 를 달고 나가고, ProjectileService 가 폭발 후보와 선분 충돌에서 그 밖의 진영을 뺀다.
--   스펙: 군인·민간인·군 차량·민간 차량이 포탑 폭발 반경 한가운데에 있어도 피해 0(CombatService.applyDamage 호출 없음)·괴수만 피해(Applied)·
--   포탑 포탄이 인간을 통과(PassThrough)·TargetFactions 없는 6b 호출은 인간에게 피해(동작 보존)·진영을 모르는 대상은 안 맞힘.
-- 한 포탑 시험용 기지 "Solo"(회전 중심 (0, 26, 0)). 괴수 몸은 14×26×10 상자(루트 중심 기준).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local AntiAirCfg = t.load("shared/Config/AntiAir")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"AntiAirService",
	}
	local GROUND = 20
	local PIVOT_Y = 26
	local MONSTER_HEALTH = 60000
	local WEAPON = AntiAirCfg.Weapon
	local BLAST = WEAPON.Explosion

	-- manualShotOnly = true: 포탑을 꺼 두고(Debug.AntiAir.Disabled) 손으로 쏜 포탄만 본다. 가시선이 인간·차량을 통과하게 된 뒤로는 줄 선 사람 너머의 괴수를 포탑이 직접 쏘기 때문이다.
	local function newWorld(manualShotOnly)
		local solo = BaseWorld.base("Solo", "Ground", 0, 0, 0, {
			{ Id = "Hq", Kind = "Hq", X = 300, Z = 0, W = 10, D = 10, H = 4, Hp = 1000 },
		}, { { X = 0, Z = 0 } })
		local config = nil
		if manualShotOnly then
			config = {
				Debug = function(section)
					section.AntiAir.Disabled = true
				end,
			}
		end
		local world = ServiceWorld.new({ services = SERVICES, base = { bases = { solo } }, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.addGround(GROUND)
		world.Projectile = world.Services.ProjectileService
		world.Combat = world.Services.CombatService
		-- CombatService.applyDamage 호출 기록(결과는 그대로 돌려준다)
		world.applyCalls = {}
		local inner = world.Combat.applyDamage
		world.Combat.applyDamage = function(request)
			table.insert(world.applyCalls, request)
			return inner(request)
		end
		world.exploded = {}
		world.Projectile.Exploded:Connect(function(_, position, _, kind, weaponId, hit, faction)
			table.insert(
				world.exploded,
				{ position = position, kind = kind, weaponId = weaponId, hit = hit, faction = faction }
			)
		end)
		return world
	end

	local function person(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position })
		return { Player = player, Model = model, Humanoid = humanoid }
	end

	-- 포탑이 그 괴수를 향해 한 발 쏘고 포탄이 터질 때까지 흘린다
	local function fireUntilExploded(world)
		world.stepAntiAir()
		expect(#world.shots()).toBe(1)
		for _ = 1, 40 do
			if #world.exploded > 0 then
				break
			end
			world.stepFrames(1, 0.05)
		end
		expect(#world.exploded).toBe(1)
	end

	-- 괴수(동쪽 150, 서쪽 면 x = 143)의 폭발 자리 둘레에 둘 수 있는 모든 종류의 비표적
	local function surround(world)
		local around = {
			Soldier = person(world, "Soldier", "Military", Vector3.new(143, PIVOT_Y - 2, 7)),
			Civilian = person(world, "Civilian", "Civilian", Vector3.new(143, PIVOT_Y - 2, -7)),
			NoFaction = person(world, "NoFaction", nil, Vector3.new(146, PIVOT_Y - 2, 9)),
			MilVehicle = world.addTarget({
				Kind = "Vehicle",
				VehicleId = "Mil_Tank_T1",
				Position = Vector3.new(140, PIVOT_Y + 4, 14),
			}),
			CivVehicle = world.addTarget({
				Kind = "Vehicle",
				VehicleId = "Civ_Vehicle_1",
				Position = Vector3.new(140, PIVOT_Y + 4, -14),
			}),
			Dummy = world.addTarget({ Kind = "Dummy", Position = Vector3.new(146, PIVOT_Y - 2, -9) }),
		}
		return around
	end

	t.describe("포탑 폭발은 괴수만 다치게 한다(종단: 포탑이 쏘고 포탄이 터진다)", function()
		t.test(
			"군인·민간인·군 차량·민간 차량·더미·진영 없는 사람이 폭발 한가운데 있어도 피해 0, 괴수만 피해",
			function()
				local world = newWorld()
				local monster, _, monsterPlayer = world.addMonster({
					Position = Vector3.new(
						143 + world.load("Shared/Assets").get("Bio_Land_T1").Size[1] / 2,
						PIVOT_Y,
						0
					),
					MonsterId = "Bio_Land_T1",
					Health = MONSTER_HEALTH,
				})
				local around = surround(world)
				fireUntilExploded(world)

				-- 폭발은 괴수 몸에서 났고 포탑 포탄의 신호 값이다
				local event = world.exploded[1]
				expect(event.weaponId).toBe(WEAPON.Id)
				expect(event.kind).toBe(WEAPON.Kind)
				expect(event.faction).toBe(Names.Faction.Military)
				expect(event.hit:IsDescendantOf(monster)).toBe(true)
				-- 모두 폭발 반경 안(공간 질의 결과)에 있었다: 보호가 거리 때문이 아니라는 증거
				local queried = world.partBoundsCalls[#world.partBoundsCalls].Result
				for name, entry in around do
					local found = false
					for _, part in queried do
						if part:IsDescendantOf(entry.Model) then
							found = true
							break
						end
					end
					expect(found).toBe(true)
					expect(name).never.toBeNil()
				end

				-- 괴수는 피해를 받았다(Applied)
				expect(monster:FindFirstChildOfClass("Humanoid").Health).toBeLessThan(MONSTER_HEALTH)
				-- 나머지는 전부 0
				expect(around.Soldier.Humanoid.Health).toBe(around.Soldier.Humanoid.MaxHealth)
				expect(around.Civilian.Humanoid.Health).toBe(around.Civilian.Humanoid.MaxHealth)
				expect(around.NoFaction.Humanoid.Health).toBe(around.NoFaction.Humanoid.MaxHealth)
				expect(around.MilVehicle.lost()).toBe(0)
				expect(around.CivVehicle.lost()).toBe(0)
				expect(around.Dummy.lost()).toBe(0)
				-- CombatService.applyDamage 는 괴수에게만 불렸다(필터는 호출 전에 있다)
				expect(#world.applyCalls).toBeGreaterThan(0)
				for _, call in world.applyCalls do
					expect(call.Victim == monster or call.Victim == monsterPlayer).toBe(true)
					expect(call.AttackerFaction).toBe(Names.Faction.Military)
				end
				for _, entry in world.damageLog() do
					expect(entry.Victim == monsterPlayer or entry.Victim == monster).toBe(true)
				end
				expect(world.Projectile.getCounters().Targets).toBe(1) -- 폭발 대상은 괴수 하나
			end
		)

		t.test(
			"같은 폭발에서 TargetFactions 만 빼면(6b 호출) 인간·차량도 맞는다 — 보호는 필터 한 곳에서 온다",
			function()
				local world = newWorld()
				world.addMonster({ Position = Vector3.new(150, PIVOT_Y, 0), Health = MONSTER_HEALTH })
				local soldier = person(world, "Soldier", "Military", Vector3.new(143, PIVOT_Y - 2, 7))
				local civilian = person(world, "Civilian", "Civilian", Vector3.new(143, PIVOT_Y - 2, -7))
				local tank = world.addTarget({
					Kind = "Vehicle",
					VehicleId = "Mil_Tank_T1",
					Position = Vector3.new(140, PIVOT_Y + 4, 14),
				})
				-- 포탑 포탄과 같은 요청에서 TargetFactions 만 뺀다. 수명 0.02 초라 원점 자리에서 터진다.
				local request = {
					AttackerFaction = Names.Faction.Military,
					OwnerKey = "AntiAir:test",
					WeaponId = WEAPON.Id,
					Kind = WEAPON.Kind,
					Origin = Vector3.new(143, PIVOT_Y, 0.02),
					Velocity = Vector3.new(0, 0, -1),
					Gravity = 0,
					Lifetime = 0.02,
					MaxRange = WEAPON.MaxRange,
					Explosion = table.clone(BLAST),
				}
				local id, code = world.Projectile.spawn(request)
				expect(code).toBe("Ok")
				expect(id).never.toBeNil()
				world.stepFrames(2, 0.05)
				expect(soldier.Humanoid.Health).toBeLessThan(soldier.Humanoid.MaxHealth)
				expect(civilian.Humanoid.Health).toBeLessThan(civilian.Humanoid.MaxHealth)
				expect(tank.lost()).toBeGreaterThan(0)
			end
		)

		t.test(
			"진영을 모르는 대상(진영 없는 플레이어·Faction Attribute 없는 NPC)은 맞히지 않는다",
			function()
				local world = newWorld()
				local nobody = person(world, "Nobody", nil, Vector3.new(143, PIVOT_Y - 2, 5))
				local npc = world.addTarget({ Kind = "Dummy", Position = Vector3.new(143, PIVOT_Y - 2, -5) })
				world.Projectile.spawn({
					AttackerFaction = Names.Faction.Military,
					OwnerKey = "AntiAir:test",
					WeaponId = WEAPON.Id,
					Kind = WEAPON.Kind,
					Origin = Vector3.new(143, PIVOT_Y, 0.02),
					Velocity = Vector3.new(0, 0, -1),
					Gravity = 0,
					Lifetime = 0.02,
					MaxRange = WEAPON.MaxRange,
					Explosion = table.clone(BLAST),
					TargetFactions = { Names.Faction.Monster },
				})
				world.stepFrames(2, 0.05)
				expect(#world.exploded).toBe(1)
				expect(nobody.Humanoid.Health).toBe(nobody.Humanoid.MaxHealth)
				expect(npc.lost()).toBe(0)
				expect(#world.applyCalls).toBe(0)
			end
		)
	end)

	t.describe("포탑 포탄은 인간·차량을 통과한다(데미지 불가로 보고 PassThrough)", function()
		-- 서쪽에서 동쪽(+X)으로 곧게 나가는 포탄(중력 0): 앞에 사람·탱크가 있고 그 뒤에 괴수
		local function straightShot(factions)
			return {
				AttackerFaction = Names.Faction.Military,
				OwnerKey = "AntiAir:test",
				WeaponId = WEAPON.Id,
				Kind = WEAPON.Kind,
				Origin = Vector3.new(10, PIVOT_Y, 0),
				Velocity = Vector3.new(200, 0, 0),
				Gravity = 0,
				Lifetime = 3,
				MaxRange = WEAPON.MaxRange,
				Explosion = table.clone(BLAST),
				TargetFactions = factions,
			}
		end

		local function lineUp(world)
			local line = {
				Soldier = person(world, "Soldier", "Military", Vector3.new(40, PIVOT_Y, 0)),
				Civilian = person(world, "Civilian", "Civilian", Vector3.new(60, PIVOT_Y, 0)),
				Tank = world.addTarget({
					Kind = "Vehicle",
					VehicleId = "Mil_Tank_T1",
					Position = Vector3.new(85, PIVOT_Y, 0),
				}),
			}
			line.Monster = world.addMonster({ Position = Vector3.new(160, PIVOT_Y, 0), Health = MONSTER_HEALTH })
			return line
		end

		t.test(
			"TargetFactions = 괴수: 앞의 군인·민간인·군 차량을 지나 괴수 몸에서 터진다",
			function()
				local world = newWorld(true)
				local line = lineUp(world)
				local id = world.Projectile.spawn(straightShot({ Names.Faction.Monster }))
				expect(id).never.toBeNil()
				world.stepFrames(60, 0.05)
				expect(#world.exploded).toBe(1)
				expect(world.exploded[1].hit:IsDescendantOf(line.Monster)).toBe(true)
				expect(world.Projectile.getCounters().PassThrough).toBe(3)
				expect(line.Soldier.Humanoid.Health).toBe(line.Soldier.Humanoid.MaxHealth)
				expect(line.Civilian.Humanoid.Health).toBe(line.Civilian.Humanoid.MaxHealth)
				expect(line.Tank.lost()).toBe(0)
			end
		)

		t.test(
			"TargetFactions 가 없으면(6b) 첫 군인에게서 터진다 — 통과 규칙이 필터 때문임",
			function()
				local world = newWorld(true)
				local line = lineUp(world)
				world.Projectile.spawn(straightShot(nil))
				world.stepFrames(60, 0.05)
				expect(#world.exploded).toBe(1)
				expect(world.exploded[1].hit:IsDescendantOf(line.Soldier.Model)).toBe(true)
				expect(world.Projectile.getCounters().PassThrough).toBe(0)
				expect(line.Soldier.Humanoid.Health).toBeLessThan(line.Soldier.Humanoid.MaxHealth)
			end
		)

		t.test(
			"통과 상한(MaxPassThrough)을 넘으면 그 자리에서 터지지만 폭발 후보에서는 여전히 빠진다",
			function()
				local world = newWorld(true)
				local limit = world.Config.Projectile.Collision.MaxPassThrough
				local crowd = {}
				for index = 1, limit + 1 do
					table.insert(
						crowd,
						person(world, "Crowd" .. index, "Civilian", Vector3.new(30 + index * 12, PIVOT_Y, 0))
					)
				end
				world.addMonster({ Position = Vector3.new(300, PIVOT_Y, 0), Health = MONSTER_HEALTH })
				world.Projectile.spawn(straightShot({ Names.Faction.Monster }))
				world.stepFrames(60, 0.05)
				expect(world.Projectile.getCounters().PassThrough).toBe(limit)
				expect(#world.exploded).toBe(1)
				expect(world.exploded[1].hit:IsDescendantOf(crowd[limit + 1].Model)).toBe(true)
				for _, member in crowd do
					expect(member.Humanoid.Health).toBe(member.Humanoid.MaxHealth) -- 터진 자리 바로 옆이어도 후보가 아니다
				end
				expect(#world.applyCalls).toBe(0)
			end
		)
	end)
end
