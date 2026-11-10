--!nonstrict
-- ProjectileService 비행 시뮬레이션 스펙(실제 ProjectileService·CombatService·VehicleService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6b.md §3.4(Heartbeat 한 곳), D-143.
-- 사양 문장: "중화기(전차/미사일/함포/항공 무장) 피격" — 투사체는 점으로 Heartbeat 마다 이전 위치 → 새 위치 선분을 Raycast 하고, 맞으면 그 지점에서·수명/사거리에 닿으면 그 자리에서 폭발한다.
--   데미지 불가 대상(같은 진영·같은 클랜·죽은 대상)은 통과해 뒤의 대상을 맞히고(MaxPassThrough 초과면 거기서 폭발), 발사자 차량·탑승자는 필터로 통과한다.
--   프레임당 투사체·폭발 처리 수에는 상한이 있고 나머지는 다음 프레임에 처리한다. 발사자가 나가면 그 사람의 투사체는 조용히 지워진다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }
	local DT = 1 / 60
	local REMOVE = {} -- 요청에서 키를 뺀다

	local function newWorld(projectileSection)
		local world = ServiceWorld.new({
			services = SERVICES,
			projectile = true,
			config = projectileSection ~= nil and { Projectile = projectileSection } or nil,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.exploded = {}
		world.Projectile.Exploded:Connect(function(attacker, position, radius, kind, weaponId, hit, faction)
			table.insert(world.exploded, {
				attacker = attacker,
				position = position,
				radius = radius,
				kind = kind,
				weaponId = weaponId,
				hit = hit,
				faction = faction,
			})
		end)
		return world
	end

	local function request(overrides)
		local req = {
			AttackerFaction = "Military",
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = Vector3.new(0, 10, 0),
			Velocity = Vector3.new(0, 0, -120),
			Gravity = 0,
			Lifetime = 6,
			MaxRange = 900,
			Explosion = { Radius = 4, FullRadius = 2, EdgeRatio = 0.25, Damage = 500 },
		}
		for key, value in overrides or {} do
			req[key] = if value == REMOVE then nil else value
		end
		return req
	end

	local function wall(world, x, y, z, sx, sy, sz, name)
		local part = world.newInstance("Part", name or "Wall")
		part.Size = Vector3.new(sx, sy, sz)
		part.CFrame = MapWorld.CFrame.new(x, y, z)
		part.Anchored = true
		part.Parent = world.workspace
		return part
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position })
		return player, model, humanoid
	end

	local function under(instance, model)
		local current = instance
		while current ~= nil do
			if current == model then
				return true
			end
			current = current.Parent
		end
		return false
	end

	local function near(vector, x, y, z, tolerance)
		expect(vector.X).toBeNear(x, tolerance or 1e-6)
		expect(vector.Y).toBeNear(y, tolerance or 1e-6)
		expect(vector.Z).toBeNear(z, tolerance or 1e-6)
	end

	t.describe("Heartbeat 진행·선분 Raycast", function()
		t.test(
			"Heartbeat 마다 선분을 한 번 쏜다: 길이 = 탄속 × dt, 다음 선분의 시작 = 이전 선분의 끝",
			function()
				local world = newWorld()
				world.Projectile.spawn(request())
				world.stepFrames(3, DT)
				local segments = world.raycastSegments()
				expect(#segments).toBe(3)
				near(segments[1].From, 0, 10, 0)
				near(segments[1].To, 0, 10, -2)
				for index = 2, 3 do
					near(
						segments[index].From,
						segments[index - 1].To.X,
						segments[index - 1].To.Y,
						segments[index - 1].To.Z
					)
				end
				for _, segment in segments do
					expect(segment.Length).toBeNear(2, 1e-9)
					expect(segment.IgnoreWater).toBe(world.Config.Projectile.Collision.IgnoreWater)
				end
				expect(world.Projectile.getLiveCount()).toBe(1)
			end
		)

		t.test(
			"프레임이 길게 튀어도 MaxStepSeconds 만큼만 나아간다(넘는 시간은 버린다)",
			function()
				local world = newWorld()
				world.Projectile.spawn(request())
				world.stepFrames(1, 1.0)
				local maxStep = world.Config.Projectile.Step.MaxStepSeconds
				expect(world.raycastSegments()[1].Length).toBeNear(120 * maxStep, 1e-9)
			end
		)

		t.test("맞으면 그 지점에서 폭발하고 hitInstance 는 맞은 파트다", function()
			local world = newWorld()
			local target = wall(world, 0, 10, -50, 20, 20, 2) -- 앞 면 z = -49
			world.Projectile.spawn(request())
			world.stepFrames(40, DT)
			expect(#world.exploded).toBe(1)
			expect(world.exploded[1].hit).toBe(target)
			near(world.exploded[1].position, 0, 10, -49, 1e-6)
			expect(world.Projectile.getLiveCount()).toBe(0)
			local counters = world.Projectile.getCounters()
			expect(counters.Exploded).toBe(1)
			expect(counters.ExplodedBy.Hit).toBe(1)
			expect(counters.ExplodedBy.Lifetime).toBe(0)
			-- 폭발한 투사체는 더 쏘지 않는다
			local calls = #world.raycastCalls
			world.stepFrames(5, DT)
			expect(#world.raycastCalls).toBe(calls)
			expect(#world.exploded).toBe(1)
		end)

		t.test("중력: 포물선으로 떨어져 바닥에 닿으면 그 높이에서 폭발한다", function()
			local world = newWorld()
			world.addGround(0)
			world.Projectile.spawn(request({
				Origin = Vector3.new(0, 100, 0),
				Velocity = Vector3.new(0, 0, -100),
				Gravity = 50, -- 100 = 25 t² → t = 2 초
				MaxRange = 2000,
			}))
			world.stepFrames(150, DT)
			expect(#world.exploded).toBe(1)
			expect(world.exploded[1].position.Y).toBeNear(0, 1e-6)
			expect(world.exploded[1].position.Z).toBeNear(-200, 1.5)
			expect(world.exploded[1].hit).never.toBeNil()
		end)

		t.test("Exploded 인자: 발사자·위치·반경·종류·무기 ID·진영", function()
			local world = newWorld()
			wall(world, 0, 10, -20, 20, 20, 2)
			local shooter = addPerson(world, "Shooter", "Military", Vector3.new(500, 5, 500))
			world.Projectile.spawn(request({
				Attacker = shooter,
				AttackerFaction = REMOVE,
				WeaponId = "VWpn_Missile_T1",
				Kind = "Explosion",
			}))
			world.stepFrames(20, DT)
			local event = world.exploded[1]
			expect(event.attacker).toBe(shooter)
			expect(event.radius).toBe(4)
			expect(event.kind).toBe("Explosion")
			expect(event.weaponId).toBe("VWpn_Missile_T1")
			expect(event.faction).toBe("Military")
		end)
	end)

	t.describe("수명·사거리 종료", function()
		t.test("수명이 다하면 그 자리에서 폭발한다(hitInstance 없음)", function()
			local world = newWorld()
			world.Projectile.spawn(request({ Velocity = Vector3.new(0, 0, -10), Lifetime = 1 }))
			world.stepFrames(59, DT)
			expect(#world.exploded).toBe(0)
			world.stepFrames(2, DT)
			expect(#world.exploded).toBe(1)
			near(world.exploded[1].position, 0, 10, -10, 1e-6)
			expect(world.exploded[1].hit).toBeNil()
			expect(world.Projectile.getCounters().ExplodedBy.Lifetime).toBe(1)
		end)

		t.test("사거리에 닿으면 그 거리에서 폭발한다", function()
			local world = newWorld()
			world.Projectile.spawn(request({ Velocity = Vector3.new(0, 0, -100), MaxRange = 30, Lifetime = 5 }))
			world.stepFrames(30, DT)
			expect(#world.exploded).toBe(1)
			near(world.exploded[1].position, 0, 10, -30, 1e-6)
			expect(world.Projectile.getCounters().ExplodedBy.Range).toBe(1)
		end)

		t.test("수명과 사거리가 같은 프레임에 닿으면 사거리가 우선이다", function()
			local world = newWorld()
			world.Projectile.spawn(request({ Velocity = Vector3.new(0, 0, -100), MaxRange = 30, Lifetime = 0.3 }))
			world.stepFrames(30, DT)
			local counters = world.Projectile.getCounters()
			expect(counters.ExplodedBy.Range).toBe(1)
			expect(counters.ExplodedBy.Lifetime).toBe(0)
		end)
	end)

	t.describe("데미지 불가 대상 통과", function()
		local function shootAlong(world, overrides)
			world.Projectile.spawn(request(overrides or { Origin = Vector3.new(0, 5, 0) }))
			world.stepFrames(60, DT)
		end

		local function monsterAt(world, z)
			return world.addTarget({ Kind = "Monster", Position = Vector3.new(0, 5, z), BodySize = { 4, 4, 4 } })
		end

		t.test(
			"같은 진영(괴수끼리) 앞 대상은 통과하고 뒤의 적을 맞힌다(통과한 대상은 필터로 빠진다)",
			function()
				local world = newWorld()
				local ally = monsterAt(world, -20)
				local _, enemy, enemyHumanoid = addPerson(world, "Enemy", "Military", Vector3.new(0, 5, -50))
				shootAlong(world, {
					AttackerFaction = "Monster",
					Origin = Vector3.new(0, 5, 0),
					Explosion = { Radius = 2, FullRadius = 1, EdgeRatio = 0.5, Damage = 50 },
				})
				expect(#world.exploded).toBe(1)
				expect(under(world.exploded[1].hit, enemy)).toBe(true)
				expect(ally.lost()).toBe(0)
				expect(enemyHumanoid.Health).toBeLessThan(enemyHumanoid.MaxHealth)
				expect(world.Projectile.getCounters().PassThrough).toBe(1)
				local second = nil
				for _, segment in world.raycastSegments() do
					if segment.Hit ~= nil and table.find(segment.Filter, ally.Model) ~= nil then
						second = segment
						break
					end
				end
				expect(second).never.toBeNil() -- 통과한 대상을 필터에 더해 다시 쏜 선분
				expect(under(second.Hit.Instance, enemy)).toBe(true)
			end
		)

		t.test(
			"인간끼리는 같은 진영이어도 맞는다(사양: 인간끼리 공격 가능, 같은 클랜만 안전)",
			function()
				local world = newWorld()
				local _, buddy = addPerson(world, "Buddy", "Military", Vector3.new(0, 5, -20))
				shootAlong(world, { Origin = Vector3.new(0, 5, 0) })
				expect(under(world.exploded[1].hit, buddy)).toBe(true)
				expect(world.Projectile.getCounters().PassThrough).toBe(0)
			end
		)

		t.test("같은 대상은 몇 프레임에 걸쳐 지나가도 통과 횟수를 한 번만 센다", function()
			local world = newWorld()
			monsterAt(world, -20)
			local far = wall(world, 0, 5, -80, 20, 20, 2)
			world.Projectile.spawn(request({
				AttackerFaction = "Monster",
				Origin = Vector3.new(0, 5, 0),
				Velocity = Vector3.new(0, 0, -40),
			}))
			world.stepFrames(150, DT)
			expect(world.exploded[1].hit).toBe(far)
			expect(world.Projectile.getCounters().PassThrough).toBe(1)
		end)

		t.test("죽은 대상은 통과한다", function()
			local world = newWorld()
			local _, corpse, corpseHumanoid = addPerson(world, "Corpse", "Civilian", Vector3.new(0, 5, -20))
			local far = wall(world, 0, 5, -60, 20, 20, 2)
			corpseHumanoid.Health = 0
			shootAlong(world)
			expect(world.exploded[1].hit).toBe(far)
			expect(corpseHumanoid.Health).toBe(0)
			expect(world.Projectile.getCounters().PassThrough).toBe(1)
			expect(corpse).never.toBeNil()
		end)

		t.test(
			"같은 클랜 사람은 적 진영이어도 통과한다(발사자 플레이어 기준 판정)",
			function()
				local world = newWorld()
				local shooter = addPerson(world, "Shooter", "Military", Vector3.new(500, 5, 500))
				local _, victim, victimHumanoid = addPerson(world, "Clanmate", "Civilian", Vector3.new(0, 5, -20))
				local far = wall(world, 0, 5, -60, 20, 20, 2)
				local function sameClan(value)
					world.Services.RelationService.setClanResolver(function()
						return value
					end)
				end
				sameClan(true)
				shootAlong(world, { Attacker = shooter, AttackerFaction = REMOVE, Origin = Vector3.new(0, 5, 0) })
				expect(world.exploded[1].hit).toBe(far)
				expect(victimHumanoid.Health).toBe(victimHumanoid.MaxHealth)
				-- 클랜이 아니면 같은 자리에서 그 사람을 맞힌다
				sameClan(false)
				shootAlong(world, { Attacker = shooter, AttackerFaction = REMOVE, Origin = Vector3.new(0, 5, 0) })
				expect(under(world.exploded[2].hit, victim)).toBe(true)
			end
		)

		t.test("통과 상한(MaxPassThrough)을 넘으면 그 대상 위치에서 폭발한다", function()
			local world = newWorld(function(section)
				section.Collision.MaxPassThrough = 2
			end)
			local monsters = {}
			for index = 1, 4 do
				monsters[index] = monsterAt(world, -10 * index)
			end
			addPerson(world, "Enemy", "Military", Vector3.new(0, 5, -80))
			shootAlong(world, { AttackerFaction = "Monster", Origin = Vector3.new(0, 5, 0) })
			expect(#world.exploded).toBe(1)
			expect(under(world.exploded[1].hit, monsters[3].Model)).toBe(true) -- 둘을 지나고 셋째에서 멈춘다
			expect(world.Projectile.getCounters().PassThrough).toBe(2)
			for _, monster in monsters do
				expect(monster.lost()).toBe(0)
			end
		end)
	end)

	t.describe("발사자 차량·탑승자는 통과한다(IgnoreInstances)", function()
		t.test(
			"차량 Model 을 무시 목록에 주면 그 차량을 맞히지 않고 뒤의 벽에서 폭발한다",
			function()
				local world = newWorld()
				local tank = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, -20) })
				local back = wall(world, 0, 22, -80, 40, 40, 2)
				-- 적 진영(괴수) 투사체는 군대 차량을 맞힐 수 있다
				world.Projectile.spawn(request({
					AttackerFaction = "Monster",
					Origin = Vector3.new(0, 22, 0),
					IgnoreInstances = { tank.Model },
				}))
				world.stepFrames(60, DT)
				expect(world.exploded[1].hit).toBe(back)
				expect(tank.lost()).toBe(0)
				world.Projectile.spawn(request({ AttackerFaction = "Monster", Origin = Vector3.new(0, 22, 0) }))
				world.stepFrames(60, DT)
				expect(under(world.exploded[2].hit, tank.Model)).toBe(true)
				expect(tank.lost()).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("프레임당 처리 수 상한", function()
		-- 바닥 가까이에서 아래로 쏘아 첫 프레임에 모두 닿는 투사체 count 발(x = 10 × index)
		local function volley(world, count)
			world.addGround(0)
			for index = 1, count do
				world.Projectile.spawn(request({
					Origin = Vector3.new(10 * index, 0.5, 0),
					Velocity = Vector3.new(0, -100, 0),
					OwnerKey = "V" .. index,
				}))
			end
		end

		t.test(
			"폭발은 프레임당 MaxExplosionsPerStep 건까지, 나머지는 다음 프레임에 제 자리에서 터진다",
			function()
				local world = newWorld(function(section)
					section.Step.MaxExplosionsPerStep = 2
				end)
				volley(world, 5)
				world.stepFrames(1, DT)
				expect(#world.exploded).toBe(2)
				world.stepFrames(1, DT)
				expect(#world.exploded).toBe(4)
				world.stepFrames(1, DT)
				expect(#world.exploded).toBe(5)
				local xs = {}
				for _, event in world.exploded do
					table.insert(xs, event.position.X)
					expect(event.position.Y).toBeNear(0, 1e-6)
				end
				table.sort(xs)
				expect(xs).toEqual({ 10, 20, 30, 40, 50 }) -- 미뤄진 폭발도 맞은 자리에서 터진다
			end
		)

		t.test(
			"진행은 프레임당 MaxProjectilesPerStep 발까지, 나머지는 다음 프레임이 이어받는다",
			function()
				local world = newWorld(function(section)
					section.Step.MaxProjectilesPerStep = 2
				end)
				volley(world, 5)
				world.stepFrames(1, DT)
				expect(#world.raycastCalls).toBe(2)
				expect(#world.exploded).toBe(2)
				world.stepFrames(1, DT)
				expect(#world.exploded).toBe(4)
				world.stepFrames(1, DT)
				expect(#world.exploded).toBe(5)
				expect(world.Projectile.getLiveCount()).toBe(0)
			end
		)
	end)

	t.describe("발사자 퇴장", function()
		t.test(
			"그 사람의 투사체만 조용히 지워진다(Ended·Exploded 없음, Dropped 로 센다)",
			function()
				local world = newWorld()
				local leaver = addPerson(world, "Leaver", "Military", Vector3.new(0, 5, 0))
				local stayer = addPerson(world, "Stayer", "Military", Vector3.new(500, 5, 500))
				world.Projectile.spawn(request({ Attacker = leaver, AttackerFaction = REMOVE }))
				world.Projectile.spawn(request({ Attacker = leaver, AttackerFaction = REMOVE }))
				world.Projectile.spawn(request({ Attacker = stayer, AttackerFaction = REMOVE }))
				world.removePlayer(leaver)
				expect(world.Projectile.getLiveCount(leaver)).toBe(0)
				expect(world.Projectile.getLiveCount(stayer)).toBe(1)
				expect(world.Projectile.getLiveCount()).toBe(1)
				world.stepFrames(5, DT)
				expect(world.Projectile.getCounters().Dropped).toBe(2)
				expect(world.Projectile.getCounters().Exploded).toBe(0)
				expect(#world.exploded).toBe(0)
				expect(#world.endedSends()).toBe(0)
			end
		)
	end)
end
