--!nonstrict
-- ProjectileService 폭발 피해 시뮬레이션 스펙(실제 ProjectileService·CombatService·VehicleService·WeaponService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6b.md §3.4(폭발), D-144·D-153.
-- 사양 문장: "중화기(전차/미사일/함포/항공 무장) 피격" — 폭발 반경 안 대상에게 거리 감쇠 피해(전량 반경 안 1 → 반경 가장자리 EdgeRatio, 밖 0)를 CombatService.applyDamage 로만 준다.
--   한 대상은 한 번만(여러 파트 큰 괴수도), 피아·클랜은 4단계 규칙 그대로, 차량 좌석에 앉은 사람은 직접 맞지 않고 차량이 대신 맞는다. 소총 Bullet 은 투사체가 아니라 Exploded 를 내지 않는다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Ballistics = t.load("shared/Logic/Ballistics")

	local SERVICES =
		{ "FactionService", "RelationService", "WeaponService", "CombatService", "VehicleService", "ProjectileService" }
	local CENTER = Vector3.new(0, 5, 0)
	local REMOVE = {} -- 요청에서 키를 뺀다
	-- 큰 폭발: 전량 5·가장자리 0.25(반경 16)·피해 1000. 더미 몸통(2×4×1)이 x = X 에 있으면 중심에서 파트까지 거리 = X - 1.
	local BLAST = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25, Damage = 1000 }

	local function newWorld(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = opts.services or SERVICES,
			projectile = true,
			config = opts.config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.Combat = world.Services.CombatService
		world.exploded, world.damaged, world.killed = {}, {}, {}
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
		if world.Combat ~= nil then
			world.Combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
				table.insert(world.damaged, { attacker, victim, amount, effective, kind, info })
			end)
			world.Combat.Killed:Connect(function(killer, victim, kind)
				table.insert(world.killed, { killer, victim, kind })
			end)
		end
		return world
	end

	local function request(overrides)
		local req = {
			AttackerFaction = "Military",
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = CENTER,
			Velocity = Vector3.new(0, 0, -1),
			Gravity = 0,
			Lifetime = 0.02,
			MaxRange = 900,
			Explosion = table.clone(BLAST),
		}
		for key, value in overrides or {} do
			req[key] = if value == REMOVE then nil else value
		end
		return req
	end

	-- position 에서 곧바로 터지는 투사체(수명 0.02 초, 원점을 0.02 뒤에 둔다)를 쏘고 한 프레임 진행한다
	local function blast(world, position, overrides)
		local req = request(overrides)
		req.Origin = position + Vector3.new(0, 0, 0.02)
		local id, code = world.Projectile.spawn(req)
		expect(code).toBe("Ok")
		expect(id).never.toBeNil()
		local before = #world.exploded
		world.stepFrames(1, 0.05)
		expect(#world.exploded).toBe(before + 1)
		return world.exploded[#world.exploded]
	end

	local function dummyAt(world, x, health)
		return world.addTarget({ Kind = "Dummy", Position = Vector3.new(x, 5, 0), Health = health or 10000 })
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position })
		return player, model, humanoid
	end

	t.describe("거리 감쇠 피해", function()
		t.test(
			"전량 반경 안은 전량·중간은 선형 감쇠·반경 경계는 EdgeRatio·반경 밖은 0",
			function()
				local world = newWorld()
				local full = dummyAt(world, 4) -- 거리 3
				local edgeOfFull = dummyAt(world, 6) -- 거리 5(= FullRadius, 경계 포함)
				local middle = dummyAt(world, 13) -- 거리 12
				local edge = dummyAt(world, -17) -- 거리 16(= Radius, 경계 포함)
				local outside = dummyAt(world, -18) -- 거리 17
				local event = blast(world, CENTER)
				expect(event.hit).toBeNil()
				expect(full.lost()).toBeNear(1000, 1e-6)
				expect(edgeOfFull.lost()).toBeNear(1000, 1e-6)
				expect(middle.lost()).toBeNear(1000 * (1 + (0.25 - 1) * (12 - 5) / (16 - 5)), 1e-6)
				expect(edge.lost()).toBeNear(250, 1e-6)
				expect(outside.lost()).toBe(0)
				expect(world.Projectile.getCounters().Targets).toBe(4) -- 반경 밖은 후보도 아니다
			end
		)

		t.test("폭발 중심이 대상 안에 있으면 거리 0 → 전량(중심이 파트 상자 안)", function()
			local world = newWorld()
			local inside = dummyAt(world, 0)
			blast(world, CENTER)
			expect(inside.lost()).toBeNear(1000, 1e-6)
		end)

		t.test("공간 질의는 폭발 위치·반경·MaxParts 로 한 번 하고 필터는 비어 있다", function()
			local world = newWorld()
			dummyAt(world, 4)
			blast(world, CENTER)
			local calls = world.partBoundsCalls
			expect(#calls).toBe(1)
			expect(calls[1].Position).toEqual(CENTER)
			expect(calls[1].Radius).toBe(16)
			expect(calls[1].MaxParts).toBe(world.Config.Projectile.Explosion.MaxParts)
			expect(#calls[1].Filter).toBe(0)
		end)

		t.test("감쇠 뒤 피해가 MinDamage 미만이면 그 대상은 건너뛴다", function()
			local world = newWorld({
				config = {
					Projectile = function(section)
						section.Explosion.MinDamage = 600
					end,
				},
			})
			local close = dummyAt(world, 4)
			local far = dummyAt(world, -17) -- 가장자리 250 < 600
			blast(world, CENTER)
			expect(close.lost()).toBeNear(1000, 1e-6)
			expect(far.lost()).toBe(0)
			expect(world.Projectile.getCounters().Targets).toBe(1)
		end)

		t.test("피해 대상은 가까운 순으로 MaxTargets 명까지", function()
			local world = newWorld({
				config = {
					Projectile = function(section)
						section.Explosion.MaxTargets = 2
					end,
				},
			})
			local a, b, c, d = dummyAt(world, 14), dummyAt(world, 3), dummyAt(world, -9), dummyAt(world, 7)
			blast(world, CENTER)
			expect(b.lost()).toBeGreaterThan(0) -- 거리 2
			expect(d.lost()).toBeGreaterThan(0) -- 거리 6
			expect(c.lost()).toBe(0) -- 거리 8 은 셋째
			expect(a.lost()).toBe(0)
		end)
	end)

	t.describe("한 대상은 한 번만(큰 괴수)", function()
		t.test("여러 파트를 가진 괴수는 가장 가까운 파트 거리로 한 번만 맞는다", function()
			local world = newWorld()
			local monster = world.addTarget({
				Kind = "Monster",
				Position = Vector3.new(10, 5, 0),
				Health = 100000,
				BodySize = { 4, 4, 4 }, -- x 8~12: 중심에서 거리 8
				Parts = {
					{ Size = Vector3.new(4, 4, 4), Offset = Vector3.new(-4, 0, 0) }, -- x 4~8: 거리 4(가장 가까움)
					{ Size = Vector3.new(4, 4, 4), Offset = Vector3.new(0, 0, 6) },
					{ Size = Vector3.new(4, 4, 4), Offset = Vector3.new(5, 0, 0) },
				},
			})
			blast(world, CENTER)
			expect(#world.damaged).toBe(1)
			expect(monster.lost()).toBeNear(1000, 1e-6) -- 거리 4 ≤ 전량 반경 5
			expect(#monster.History).toBe(2) -- 체력 변화 한 번
			expect(world.Projectile.getCounters().Targets).toBe(1)
		end)

		t.test(
			"큰 몸은 중심이 반경 밖이어도 가장자리가 반경 안이면 맞는다(파트 상자까지의 거리)",
			function()
				local world = newWorld()
				local monster = world.addTarget({
					Kind = "Monster",
					Position = Vector3.new(30, 5, 0),
					Health = 100000,
					BodySize = { 28, 10, 10 }, -- x 16~44: 중심에서 거리 16(= 반경)
				})
				blast(world, CENTER)
				expect(monster.lost()).toBeNear(250, 1e-6)
			end
		)
	end)

	t.describe("피아·클랜·자해(4단계 규칙 그대로)", function()
		t.test(
			"인간끼리는 같은 진영이어도 맞는다(사양: 인간끼리 공격 가능, 같은 클랜만 안전)",
			function()
				local world = newWorld()
				local _, _, human = addPerson(world, "Buddy", "Military", Vector3.new(4, 5, 0))
				blast(world, CENTER) -- 군대 진영 폭발 → 군대 인간
				expect(human.Health).toBeLessThan(human.MaxHealth)
			end
		)

		t.test("괴수끼리는 맞지 않고 괴수 → 인간은 맞는다", function()
			local world = newWorld()
			local monster = world.addTarget({
				Kind = "Monster",
				Position = Vector3.new(-4, 5, 0),
				Health = 5000,
				BodySize = { 2, 2, 2 },
			})
			local _, _, human = addPerson(world, "Human", "Military", Vector3.new(0, 5, 4))
			blast(world, CENTER, { AttackerFaction = "Monster" })
			expect(monster.lost()).toBe(0)
			expect(human.Health).toBeLessThan(human.MaxHealth)
		end)

		t.test("같은 클랜은 맞지 않고 클랜이 아니면 맞는다", function()
			local world = newWorld()
			local shooter = addPerson(world, "Shooter", "Military", Vector3.new(500, 5, 500))
			local _, _, mate = addPerson(world, "Mate", "Civilian", Vector3.new(4, 5, 0))
			local function sameClan(value)
				world.Services.RelationService.setClanResolver(function()
					return value
				end)
			end
			sameClan(true)
			blast(world, CENTER, { Attacker = shooter, AttackerFaction = REMOVE })
			expect(mate.Health).toBe(mate.MaxHealth)
			sameClan(false)
			world.Projectile.spawn(request({ Attacker = shooter, Origin = CENTER + Vector3.new(0, 0, 0.02) }))
			world.stepFrames(1, 0.05)
			expect(mate.Health).toBeLessThan(mate.MaxHealth)
		end)

		t.test("Heavy 는 발사자 본인을 맞히지 않고 Explosion 은 맞힌다(SelfDamageKinds)", function()
			local world = newWorld()
			local shooter, _, humanoid = addPerson(world, "Shooter", "Military", Vector3.new(4, 5, 0))
			blast(world, CENTER, { Attacker = shooter, AttackerFaction = REMOVE, Kind = "Heavy" })
			expect(humanoid.Health).toBe(humanoid.MaxHealth)
			world.Projectile.spawn(request({
				Attacker = shooter,
				Kind = "Explosion",
				Origin = CENTER + Vector3.new(0, 0, 0.02),
				Explosion = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25, Damage = 30 },
			}))
			world.stepFrames(1, 0.05)
			expect(humanoid.Health).toBeNear(humanoid.MaxHealth - 30, 1e-6)
		end)

		t.test("죽은 대상은 폭발에 맞지 않는다", function()
			local world = newWorld()
			local _, _, humanoid = addPerson(world, "Corpse", "Civilian", Vector3.new(4, 5, 0))
			humanoid.Health = 0
			local before = #world.damaged
			blast(world, CENTER)
			expect(#world.damaged).toBe(before)
			expect(world.Projectile.getCounters().Targets).toBe(0)
		end)
	end)

	t.describe("차량·좌석 탑승자(6a D-134)", function()
		-- 군대 전차(운전자 탑승)와 그 옆(z = -12 는 차체에서 4 studs) 폭발. 괴수 진영 투사체라 군대 차량이 맞는다.
		local TANK_AT = Vector3.new(0, 22, 0)
		local NEXT_TO_TANK = Vector3.new(0, 22, -12)

		t.test("좌석에 앉은 사람은 직접 맞지 않고 차량이 대신 맞는다", function()
			local world = newWorld()
			local driven = world.addDrivenVehicle({ Position = TANK_AT })
			expect(driven.Seated).toBe(true)
			local bystander, _, bystanderHumanoid = addPerson(world, "Bystander", "Military", Vector3.new(6, 22, -12))
			expect(bystander).never.toBeNil()
			blast(world, NEXT_TO_TANK, { AttackerFaction = "Monster" })
			local multiplier = world.Config.Vehicle.DamageMultiplier.Heavy
			local maxHealth = world.Config.Vehicle.Stats.Mil_Tank_T1.MaxHealth
			expect(maxHealth - driven.vehicleHealth()).toBeNear(1000 * multiplier, 1e-6)
			expect(driven.Humanoid.Health).toBe(driven.Humanoid.MaxHealth) -- 운전자는 직접 맞지 않는다
			expect(bystanderHumanoid.Health).toBeLessThan(bystanderHumanoid.MaxHealth) -- 걷는 사람은 맞는다
		end)

		t.test("차량 피해 = 거리 감쇠 × Heavy 배율(1.0), 차량 파트 상자까지의 거리", function()
			local world = newWorld()
			local tank = world.addTarget({ Kind = "Vehicle", Position = TANK_AT })
			blast(world, NEXT_TO_TANK, { AttackerFaction = "Monster" }) -- 차체 앞 면(z = -8)까지 4 → 전량
			local multiplier = world.Config.Vehicle.DamageMultiplier.Heavy
			expect(tank.lost()).toBeNear(1000 * multiplier, 1e-6)
			local second = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(100, 22, 0) })
			blast(world, Vector3.new(100, 22, -19), { AttackerFaction = "Monster" }) -- 앞 면까지 11 → 감쇠
			expect(second.lost()).toBeNear(1000 * multiplier * (1 + (0.25 - 1) * (11 - 5) / (16 - 5)), 1e-6)
		end)

		t.test("차량이 파괴되면 탑승자는 6a 규칙대로 처리된다(운전자 사망)", function()
			local world = newWorld()
			local driven = world.addDrivenVehicle({ Position = TANK_AT })
			blast(world, NEXT_TO_TANK, {
				AttackerFaction = "Monster",
				Explosion = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25, Damage = 5000 },
			})
			expect(world.Services.VehicleService.getCounters().Destroyed).toBe(1)
			expect(driven.vehicleHealth()).toBe(0)
			expect(driven.Humanoid.Health).toBe(0)
		end)

		t.test("발사자 차량(IgnoreInstances)은 폭발에도 빠진다", function()
			local world = newWorld()
			local tank = world.addTarget({ Kind = "Vehicle", Position = TANK_AT })
			local other = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, -24) })
			blast(world, NEXT_TO_TANK, { AttackerFaction = "Monster", IgnoreInstances = { tank.Model } })
			expect(tank.lost()).toBe(0)
			expect(other.lost()).toBeGreaterThan(0)
		end)

		t.test("Explosion.ExcludeSeated 를 끄면 좌석 탑승자도 직접 맞는다(설정 값)", function()
			local world = newWorld({
				config = {
					Projectile = function(section)
						section.Explosion.ExcludeSeated = false
					end,
				},
			})
			local driven = world.addDrivenVehicle({ Position = TANK_AT })
			blast(world, NEXT_TO_TANK, { AttackerFaction = "Monster" })
			expect(driven.Humanoid.Health).toBeLessThan(driven.Humanoid.MaxHealth)
		end)
	end)

	t.describe("거치 무기의 차량 피해", function()
		local function hitTank(world, mountId, distance)
			local tank = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, 0) })
			local spec = world.Config.VehicleWeapons[mountId].Projectile
			local req = request({
				AttackerFaction = "Civilian",
				WeaponId = mountId,
				Kind = "Explosion",
				Origin = Vector3.new(0, 22, -8 - distance),
				Velocity = Vector3.new(0, 0, spec.Speed),
				Lifetime = spec.Lifetime,
				MaxRange = spec.MaxRange,
				Explosion = {
					Radius = spec.ExplosionRadius,
					FullRadius = spec.ExplosionFullRadius,
					EdgeRatio = spec.ExplosionEdgeRatio,
					Damage = spec.ExplosionDamage,
				},
			})
			expect(select(2, world.Projectile.spawn(req))).toBe("Ok")
			world.stepFrames(20, 0.05)
			local event = world.exploded[1]
			expect(event.hit).never.toBeNil()
			expect(event.kind).toBe("Explosion")
			expect(world.damaged[1][2]).toBe(tank.Model)
			expect(world.damaged[1][5]).toBe("Bullet")
			return tank.lost(), (event.position - req.Origin).Magnitude, event.hit.Name
		end

		t.test("네 무기 모두 같은 휴대 무기의 근거리 한 발 피해와 일치한다", function()
			local mod = t.load("shared/Config/Mod")
			for handheldId, mountId in mod.WeaponMount.Allowed do
				local world = newWorld()
				local actual = hitTank(world, mountId, 5)
				local weapon = world.Config.Weapons[handheldId]
				local expected = weapon.Damage
					* weapon.Pellets
					* world.Config.Vehicle.DamageMultiplier.Bullet
					* world.Config.Vehicle.BulletArmorMultiplier.Heavy
				expect(actual).toBeNear(expected, 1e-6)
			end
		end)

		t.test("휴대 소총의 거리 감쇠와 거치 차량 피해 배율 설정을 적용한다", function()
			local world = newWorld({
				config = {
					Mod = function(section)
						section.WeaponMount.VehicleDamageMultiplier = 0.5
					end,
				},
			})
			local actual, distance, partName = hitTank(world, "VWpn_MountRifle_T1", 180)
			local handheld = world.Config.Weapons.Wpn_Rifle_T1
			expect(distance).toBeGreaterThan(handheld.FalloffStart)
			local raw = Ballistics.pelletDamage(handheld, world.Config.Combat, distance, partName)
			local vehicle = world.Config.Vehicle
			expect(actual).toBeNear(
				raw * vehicle.DamageMultiplier.Bullet * vehicle.BulletArmorMultiplier.Heavy * 0.5,
				1e-6
			)
		end)

		t.test("거치탄이 차량 근처에서 끝나면 차량에 빗맞은 피해를 주지 않는다", function()
			local world = newWorld()
			local tank = world.addTarget({ Kind = "Vehicle", Position = Vector3.new(0, 22, 0) })
			local event = blast(world, Vector3.new(0, 22, -9), {
				AttackerFaction = "Civilian",
				WeaponId = "VWpn_MountRifle_T1",
				Kind = "Explosion",
			})
			expect(event.hit).toBeNil()
			expect(tank.lost()).toBe(0)
		end)

		t.test("거치 산탄총 펠릿마다 창문 뒤 탑승자와 차체 프레임을 따로 맞힌다", function()
			local world = newWorld()
			local driven = world.addDrivenVehicle({
				VehicleId = "Civ_Vehicle_1",
				Position = Vector3.new(0, 22, 0),
				Faction = "Civilian",
			})
			expect(driven.Seated).toBe(true)
			local car = driven.Vehicle
			local glass = car:FindFirstChild("Window")
			local torso = driven.Model:FindFirstChild("HumanoidRootPart")
			world.setRaycastHandler(function(origin, delta, params)
				if params.CollisionGroup == "VehicleBullet" then
					local part = if delta.Y < 0 then car.PrimaryPart else glass
					return { Instance = part, Position = origin + delta.Unit * 2 }
				end
				if table.find(params.FilterDescendantsInstances, car) then
					return { Instance = torso, Position = origin + delta.Unit * 3 }
				end
				return false
			end)
			local cfg = world.Config.Weapons.Wpn_Shotgun_T1
			local velocities = {}
			for i = 1, cfg.Pellets do
				velocities[i] = Vector3.new(0, if i <= cfg.Pellets / 2 then 0 else -10, 300)
			end
			local _, code = world.Projectile.spawn(request({
				AttackerFaction = "Military",
				Kind = "Explosion",
				WeaponId = "VWpn_MountShotgun_T1",
				Origin = Vector3.new(0, 26, -10),
				Velocity = velocities[1],
				Lifetime = 1,
				PelletVelocities = velocities,
			}))
			expect(code).toBe("Ok")
			local hp, rider = driven.vehicleHealth(), driven.Humanoid.Health
			world.stepFrames(2, 0.05)
			local halfDamage = cfg.Damage * cfg.Pellets / 2
			expect(rider - driven.Humanoid.Health).toBeNear(halfDamage, 1e-6)
			expect(hp - driven.vehicleHealth()).toBeNear(
				halfDamage * world.Config.Vehicle.DamageMultiplier.Bullet,
				1e-6
			)
			expect(#world.exploded).toBe(1)
		end)
	end)

	t.describe("Exploded·킬 크레딧·Damaged 정보", function()
		t.test("Exploded 는 피해 처리가 끝난 뒤 한 번 나온다", function()
			local world = newWorld()
			local dummy = dummyAt(world, 4)
			local seenLost
			world.Projectile.Exploded:Connect(function()
				seenLost = dummy.lost()
			end)
			blast(world, CENTER)
			expect(#world.exploded).toBe(1)
			expect(seenLost).toBeNear(1000, 1e-6)
			world.stepFrames(5, 0.05)
			expect(#world.exploded).toBe(1)
		end)

		t.test("피해 대상이 없어도(허공) Exploded 는 나온다", function()
			local world = newWorld()
			blast(world, Vector3.new(0, 500, 0))
			expect(#world.exploded).toBe(1)
			expect(#world.damaged).toBe(0)
		end)

		t.test(
			"Damaged 에는 발사자·종류·무기 ID(Source)·폭발 위치(HitPos)가 담기고 킬 크레딧은 발사자에게 간다",
			function()
				local world = newWorld()
				local shooter = addPerson(world, "Shooter", "Military", Vector3.new(500, 5, 500))
				local _, _, victim = addPerson(world, "Victim", "Civilian", Vector3.new(4, 5, 0))
				blast(world, CENTER, { Attacker = shooter, AttackerFaction = REMOVE, WeaponId = "VWpn_Missile_T1" })
				expect(victim.Health).toBe(0) -- 1000 > 체력 100
				local event = world.damaged[1]
				expect(event[1]).toBe(shooter)
				expect(event[5]).toBe("Heavy")
				expect(event[6].Source).toBe("VWpn_Missile_T1")
				expect(event[6].HitPos).toEqual(CENTER)
				expect(#world.killed).toBe(1)
				expect(world.killed[1][1]).toBe(shooter)
				expect(world.killed[1][3]).toBe("Heavy")
			end
		)
	end)

	t.describe("소총 Bullet 은 투사체가 아니다", function()
		t.test(
			"Bullet 종류 spawn 은 거절되고 소총 사격은 투사체도 Exploded 도 만들지 않는다",
			function()
				local world = newWorld()
				local id, code = world.Projectile.spawn(request({ Kind = "Bullet" }))
				expect(id).toBeNil()
				expect(code).toBe("Invalid")
				local shooter = addPerson(world, "Shooter", "Military", Vector3.new(0, 5, 0))
				world.addPart(Vector3.new(0, 5, -20), Vector3.new(20, 20, 2), "Wall")
				world.advance(2)
				world.fireEvent(shooter, "Combat.Fire", 1, Vector3.new(0, 0, -1), world.serverTime, 1)
				world.stepFrames(10, 0.05)
				expect(world.Projectile.getCounters().Spawned).toBe(0)
				expect(#world.exploded).toBe(0)
				expect(world.Combat.getStats().Shots).toBe(1) -- 사격은 일어났다
			end
		)
	end)

	t.describe("시험 세계(CombatService 없음)", function()
		t.test("폭발 피해만 건너뛰고 Exploded·Ended 는 그대로 나온다", function()
			local world = newWorld({ services = { "FactionService", "RelationService", "ProjectileService" } })
			addPerson(world, "Near", "Civilian", Vector3.new(4, 5, 0))
			blast(world, CENTER)
			expect(#world.exploded).toBe(1)
			expect(world.Projectile.getCounters().Targets).toBe(0)
			expect(#world.endedSends()).toBe(1)
		end)
	end)
end
