--!nonstrict
-- BuildService 피해 시뮬레이션 스펙(실제 BuildService·FactionService·RelationService·ProjectileService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10b.md §3.7 피해·§9, 결정 D-269.
-- 사양 문장: "벽·경보 장치는 HP 가 있고 괴수 근접(MonsterService.Attacked 부채꼴, StructureMelee 재사용)·중화기 폭발(ProjectileService.Exploded, Kind Heavy 만)로만 깎인다. 소총·방공 포탄·거치 무기·환경·아군(설치자·같은 클랜원)은 무피해. HP 0 이면 그냥 제거(조각·잔해 없음)."
--   피해는 BuildService.damageStructure 한 곳으로 들어오고(종류·아군 규칙 입구), Attr.BuildHpRatio 는 RatioStep 칸이 바뀔 때만 쓴다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local PLACE = BuildCfg.Place

	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BuildService" }
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local BIG = 100000 -- 부서지지 않는 시험용 HP(피해 수치를 그대로 보려는 용도)
	local WALL_HALF_D = BuildCfg.Structures.Wall.Footprint.d / 2
	-- 시험용 중화기(전차포): 폭발 반경 16·전량 반경 5·가장자리 비율 0.25·전량 피해 2400(Config.VehicleWeapons 의 값. 아래 수치는 이 값에서 손으로 계산했다)
	local TANK = t.load("shared/Config/VehicleWeapons").VWpn_TankCannon_T1.Projectile

	local function newWorld(opts)
		opts = opts or {}
		local world = ServiceWorld.new({
			services = SERVICES,
			build = true,
			config = {
				Build = function(section)
					if opts.big ~= false then
						for _, kind in { "Wall", "PressurePlate", "Tripwire" } do
							section.Structures[kind].Hp = BIG
							section.Limits.PerPlayerKind[kind] = 10
						end
					end
					if opts.config ~= nil then
						opts.config(section)
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function wait(world)
		world.stepBuildTime(PLACE.Cooldown + 0.5)
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	-- 설치자가 (x, z + 8) 에 서서 (x, z) 에 짓는다. 돌려주는 값: 건설물 Id
	local function put(world, player, kind, x, z)
		wait(world)
		world.standAt(player, x, z + 8)
		local ok, code, id = world.buildPlace(player, kind, x, z, 0)
		expect({ ok, code }).toEqual({ true, "Ok" })
		return id
	end

	local function hp(world, id)
		local info = world.buildService().getStructure(id)
		return info ~= nil and info.Hp or nil
	end

	-- 벽 중심 (cx, cz) 의 +Z 쪽 면에서 d 만큼 떨어진 지면 위 1 높이의 폭발
	local function blastAtFace(world, cx, cz, d, o)
		o = o or {}
		return world.explode({
			Position = Vector3.new(cx, world.buildGroundY() + 1, cz + WALL_HALF_D + d),
			Attacker = o.Attacker,
			Kind = o.Kind,
			Radius = o.Radius,
		})
	end

	local CX, CZ = SX + 6, SZ

	t.describe("중화기 폭발(ProjectileService.Exploded, Heavy 만): 거리 감쇠 피해", function()
		t.test("전량 반경 안은 무기 폭발 피해 전량(전차포 2400), HeavyDamageMultiplier 1", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local shooter = world.addBuilder("S", 0, 300)
			local id = put(world, player, "Wall", CX, CZ)
			local damaged = record(world.buildService().Damaged)
			blastAtFace(world, CX, CZ, 3, { Attacker = shooter })
			expect(hp(world, id)).toBe(BIG - TANK.ExplosionDamage)
			expect(#damaged).toBe(1)
			expect(damaged[1][1]).toBe(id)
			expect(damaged[1][2]).toBe("Wall")
			expect(damaged[1][3]).toBe(TANK.ExplosionDamage)
			expect(damaged[1][4]).toBe(BIG - TANK.ExplosionDamage)
			expect(damaged[1][5]).toBe(shooter)
			expect(world.buildCounters().Damaged).toBe(1)
			expect(world.buildCounters().DamageTotal).toBe(TANK.ExplosionDamage)
		end)

		t.test(
			"거리 감쇠: 전량 반경 5 → 전량, 반경 16 → 가장자리 비율 0.25, 그 사이는 선형, 반경 밖은 무피해",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local expected = {
					{ 5, 2400 }, -- 전량 반경 경계
					{ 10.5, 1500 }, -- 1 - 0.75 × (10.5 - 5) / (16 - 5) = 0.625
					{ 16, 600 }, -- 반경 경계 = 가장자리 비율 0.25
					{ 16.5, 0 }, -- 반경 밖
				}
				for _, case in expected do
					local id = put(world, player, "Wall", CX, CZ)
					blastAtFace(world, CX, CZ, case[1])
					expect(BIG - hp(world, id)).toBeNear(case[2], 1e-6)
					world.buildRemove(player, id)
				end
				expect(TANK.ExplosionRadius).toBe(16)
				expect(TANK.ExplosionFullRadius).toBe(5)
				expect(TANK.ExplosionEdgeRatio).toBe(0.25)
			end
		)

		t.test(
			"수직 거리도 센다: 상자 높이 구간 밖은 3 차원 최단 거리로(위 17 이면 반경 밖)",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local id = put(world, player, "Wall", CX, CZ)
				local top = world.buildGroundY() + BuildCfg.Structures.Wall.Footprint.h
				world.explode({ Position = Vector3.new(CX, top + 16, CZ), Radius = 16 }) -- 위로 16 = 반경 경계
				expect(BIG - hp(world, id)).toBeNear(600, 1e-6)
				world.explode({ Position = Vector3.new(CX, top + 16.5, CZ), Radius = 16 })
				expect(BIG - hp(world, id)).toBeNear(600, 1e-6) -- 밖이라 그대로
				-- 수평 12 + 수직 5 → 거리 13: 1 - 0.75 × 8 / 11
				world.explode({ Position = Vector3.new(CX, top + 5, CZ + WALL_HALF_D + 12), Radius = 16 })
				expect(BIG - hp(world, id)).toBeNear(600 + 2400 * (1 - 0.75 * 8 / 11), 1e-6)
			end
		)

		t.test(
			"무기를 모르면 Config.Build.Blast.Fallback* 로 계산한다(전량 반경 = 반경 × 0.3)",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local id = put(world, player, "Wall", CX, CZ)
				world.explode({
					Position = Vector3.new(CX, world.buildGroundY() + 1, CZ + WALL_HALF_D + 2),
					Radius = 10,
					WeaponId = "VWpn_Unknown_T9",
				})
				local fallback = BuildCfg.Blast
				expect(BIG - hp(world, id)).toBeNear(fallback.FallbackExplosionDamage, 1e-6) -- 거리 2 ≤ 전량 반경 3
				world.explode({
					Position = Vector3.new(CX, world.buildGroundY() + 1, CZ + WALL_HALF_D + 10),
					Radius = 10,
					WeaponId = "VWpn_Unknown_T9",
				})
				expect(BIG - hp(world, id)).toBeNear(
					fallback.FallbackExplosionDamage * (1 + fallback.FallbackEdgeRatio),
					1e-6
				)
			end
		)

		t.test("HeavyDamageMultiplier 를 곱한다", function()
			local world = newWorld({
				config = function(section)
					section.Blast.HeavyDamageMultiplier = 0.5
				end,
			})
			local player = world.addBuilder("A")
			local id = put(world, player, "Wall", CX, CZ)
			blastAtFace(world, CX, CZ, 3)
			expect(BIG - hp(world, id)).toBeNear(TANK.ExplosionDamage * 0.5, 1e-6)
		end)

		t.test("한 폭발은 가까운 순 MaxStructuresPerBlast 개만 깎는다(나머지는 그대로)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local cap = BuildCfg.Blast.MaxStructuresPerBlast
			local ids = {}
			for index = 1, cap + 2 do
				ids[index] = put(world, player, "PressurePlate", SX + index * 6, SZ + 8)
			end
			world.explode({ Position = Vector3.new(SX + 6, world.buildGroundY() + 1, SZ + 8), Radius = 60 })
			for index, id in ids do
				if index <= cap then
					expect(hp(world, id)).toBeLessThan(BIG)
				else
					expect(hp(world, id)).toBe(BIG)
				end
			end
			expect(world.buildCounters().Damaged).toBe(cap)
		end)

		t.test(
			"Heavy 가 아닌 폭발(방공 포탄·거치 무기 = Explosion, Bullet, Environment)은 무피해 — BlastKind 로 센다",
			function()
				local world = newWorld()
				local player = world.addBuilder("A")
				local id = put(world, player, "Wall", CX, CZ)
				for _, kind in { "Explosion", "Bullet", "Environment", "Melee", "Whatever" } do
					blastAtFace(world, CX, CZ, 0, { Kind = kind })
				end
				expect(hp(world, id)).toBe(BIG)
				expect(world.buildCounters().Damaged).toBe(0)
				expect(world.buildCounters().Ignored.BlastKind).toBe(5)
			end
		)

		t.test(
			"Config.Build.DamageKinds.Heavy = false 면 중화기도 건설물을 깎지 못한다(설정이 규칙을 닫는다)",
			function()
				local world = newWorld({
					config = function(section)
						section.DamageKinds.Heavy = false
					end,
				})
				local player = world.addBuilder("A")
				local id = put(world, player, "Wall", CX, CZ)
				blastAtFace(world, CX, CZ, 0)
				expect(hp(world, id)).toBe(BIG)
			end
		)

		t.test("건설물이 없을 때나 먼 폭발은 아무 일도 없다", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			blastAtFace(world, CX, CZ, 0) -- 건설물 0
			local id = put(world, player, "Wall", CX, CZ)
			world.explode({ Position = Vector3.new(CX + 500, world.buildGroundY(), CZ), Radius = 16 })
			expect(hp(world, id)).toBe(BIG)
			expect(world.buildCounters().Damaged).toBe(0)
		end)

		t.test("잘못된 폭발 값(NaN 위치·음수 반경)은 건너뛴다(Invalid)", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			local id = put(world, player, "Wall", CX, CZ)
			local projectile = world.Services.ProjectileService
			projectile.Exploded:Fire(nil, Vector3.new(0 / 0, 0, 0), 16, "Heavy", "VWpn_TankCannon_T1", nil, nil)
			projectile.Exploded:Fire(nil, Vector3.new(CX, 0, CZ), -1, "Heavy", "VWpn_TankCannon_T1", nil, nil)
			world.flush()
			expect(hp(world, id)).toBe(BIG)
			expect(world.buildCounters().Ignored.Invalid).toBe(2)
		end)
	end)

	t.describe("아군 무피해: 설치자·같은 클랜원의 폭발은 깎지 못한다", function()
		t.test("설치자 본인은 Ally 로 무시되고, 남은 깎는다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local stranger = world.addBuilder("S", 0, 300)
			local id = put(world, owner, "Wall", CX, CZ)
			blastAtFace(world, CX, CZ, 3, { Attacker = owner })
			expect(hp(world, id)).toBe(BIG)
			expect(world.buildCounters().Ignored.Ally).toBe(1)
			blastAtFace(world, CX, CZ, 3, { Attacker = stranger })
			expect(hp(world, id)).toBe(BIG - TANK.ExplosionDamage)
		end)

		t.test("같은 클랜원은 무시, 다른 클랜·클랜 없는 사람은 깎는다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local friend = world.addBuilder("F", 0, 300)
			local rival = world.addBuilder("R", 0, 330)
			world.setClan(owner, "ClanA")
			world.setClan(friend, "ClanA")
			world.setClan(rival, "ClanB")
			local id = put(world, owner, "Wall", CX, CZ)
			blastAtFace(world, CX, CZ, 3, { Attacker = friend })
			expect(hp(world, id)).toBe(BIG)
			blastAtFace(world, CX, CZ, 3, { Attacker = rival })
			expect(hp(world, id)).toBe(BIG - TANK.ExplosionDamage)
		end)

		t.test("공격자 없는(환경·시스템) Heavy 폭발은 아군 판정 없이 깎는다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local id = put(world, owner, "Wall", CX, CZ)
			blastAtFace(world, CX, CZ, 3)
			expect(hp(world, id)).toBe(BIG - TANK.ExplosionDamage)
		end)

		t.test("괴수 근접도 설치자 쪽이 아니면 깎는다(괴수는 아군이 아니다)", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local id = put(world, owner, "Wall", CX, CZ)
			local monster = world.addBuildMonster(CX, CZ + 30)
			world.monsterAttack(monster, {
				Origin = Vector3.new(CX, world.buildGroundY() + 15, CZ + 20),
				Range = 30,
				AttackDamage = 100,
			})
			expect(hp(world, id)).toBe(BIG - 100 * BuildCfg.Melee.DamageMultiplier)
		end)
	end)

	t.describe(
		"괴수 근접(MonsterService.Attacked): StructureMelee 부채꼴, 공격력 × DamageMultiplier",
		function()
			-- 괴수를 벽 앞(+Z)에 세우고 -Z(벽 쪽)로 친다. y 는 괴수 몸 높이(지면 + 15)
			local function strike(world, monster, o)
				o = o or {}
				return world.monsterAttack(monster, {
					Origin = o.Origin or Vector3.new(CX, world.buildGroundY() + 15, CZ + (o.back or 10)),
					Direction = o.Direction or Vector3.new(0, 0, -1),
					Range = o.Range or 30,
					AttackDamage = o.AttackDamage or 100,
				})
			end

			t.test(
				"앞에 있는 벽은 공격력 × 1.5 만큼 깎이고 Damaged(Melee 공격자 = 괴수 플레이어)가 나간다",
				function()
					local world = newWorld()
					local owner = world.addBuilder("A")
					local id = put(world, owner, "Wall", CX, CZ)
					local monster, _, monsterPlayer = world.addBuildMonster(CX, CZ + 30)
					local damaged = record(world.buildService().Damaged)
					strike(world, monster)
					expect(hp(world, id)).toBe(BIG - 100 * BuildCfg.Melee.DamageMultiplier)
					expect(damaged[1][3]).toBe(150)
					expect(damaged[1][5]).toBe(monsterPlayer)
				end
			)

			t.test("뒤쪽·사거리 밖·높이 밖은 맞지 않는다", function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local id = put(world, owner, "Wall", CX, CZ)
				local monster = world.addBuildMonster(CX, CZ + 30)
				strike(world, monster, { Direction = Vector3.new(0, 0, 1) }) -- 반대쪽을 본다
				strike(world, monster, { back = 100 }) -- 사거리 30 밖
				world.monsterAttack(monster, {
					Origin = Vector3.new(CX, world.buildGroundY() + 15 + 100, CZ + 10), -- VerticalReach 밖
					Direction = Vector3.new(0, 0, -1),
					Range = 30,
				})
				expect(hp(world, id)).toBe(BIG)
				expect(world.buildCounters().Damaged).toBe(0)
			end)

			t.test("한 번에 가까운 순 MaxStructuresPerAttack 개만(나머지는 그대로)", function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local ids = {}
				for index, offset in { -18, -9, 0, 9, 18 } do
					ids[index] = put(world, owner, "Wall", CX + offset, CZ)
				end
				local monster = world.addBuildMonster(CX, CZ + 80)
				strike(world, monster, { back = 40, Range = 60 })
				local hit = 0
				for _, id in ids do
					if hp(world, id) < BIG then
						hit += 1
					end
				end
				expect(hit).toBe(BuildCfg.Melee.MaxStructuresPerAttack)
				expect(hp(world, ids[3])).toBe(BIG - 150) -- 가운데는 반드시 맞는다
				expect(hp(world, ids[1])).toBe(BIG) -- 가장 바깥은 남는다
				expect(hp(world, ids[5])).toBe(BIG)
			end)

			t.test("경보 장치도 같은 규칙으로 깎인다(감압판·트립와이어)", function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local plate = put(world, owner, "PressurePlate", CX, CZ)
				local monster = world.addBuildMonster(CX, CZ + 30)
				strike(world, monster, { back = 8 })
				expect(hp(world, plate)).toBe(BIG - 150)
			end)

			t.test("스탯이 없는 괴수(getStats = nil)는 건설물을 깎지 못한다", function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local id = put(world, owner, "Wall", CX, CZ)
				local monster = world.addBuildMonster(CX, CZ + 30)
				world.setMonsterStats(monster, nil)
				world.monsterAttack(
					monster,
					{ Origin = Vector3.new(CX, world.buildGroundY() + 15, CZ + 10), Range = 30 }
				)
				expect(hp(world, id)).toBe(BIG)
			end)

			t.test("건설물이 없으면 아무 일도 없다", function()
				local world = newWorld()
				local monster = world.addBuildMonster(CX, CZ + 30)
				strike(world, monster)
				expect(world.buildCounters().Damaged).toBe(0)
				expect(world.buildCounters().Structures).toBe(0)
			end)
		end
	)

	t.describe("damageStructure(입구): 종류·아군·피해량 규칙", function()
		t.test(
			"Melee·Heavy 만 깎인다(Bullet·Explosion·Environment·모르는 종류는 Kind 로 무시)",
			function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local id = put(world, owner, "Wall", CX, CZ)
				local service = world.buildService()
				expect(service.damageStructure(id, 10, { Kind = "Melee" })).toBe(10)
				expect(service.damageStructure(id, 10, { Kind = "Heavy" })).toBe(10)
				for _, kind in { "Bullet", "Explosion", "Environment", "Nope" } do
					expect(service.damageStructure(id, 10, { Kind = kind })).toBe(0)
				end
				expect(hp(world, id)).toBe(BIG - 20)
				expect(world.buildCounters().Ignored.Kind).toBe(4)
			end
		)

		t.test("잘못된 피해량·모르는 건설물·잘못된 source 는 0(이유별 카운터)", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local id = put(world, owner, "Wall", CX, CZ)
			local service = world.buildService()
			for _, amount in { 0, -5, 0 / 0, math.huge, "10" } do
				expect(service.damageStructure(id, amount, { Kind = "Melee" })).toBe(0)
			end
			expect(service.damageStructure("B99", 10, { Kind = "Melee" })).toBe(0)
			expect(service.damageStructure(42, 10, { Kind = "Melee" })).toBe(0)
			expect(service.damageStructure(id, 10, nil)).toBe(0)
			expect(hp(world, id)).toBe(BIG)
			local ignored = world.buildCounters().Ignored
			expect(ignored.Invalid).toBe(6)
			expect(ignored.Unknown).toBe(2)
		end)

		t.test("피해량은 남은 HP 를 넘지 않게 잘려서 돌려준다(HP 40 에 100 → 40)", function()
			local world = newWorld({
				big = false,
				config = function(section)
					section.Structures.Wall.Hp = 40
				end,
			})
			local owner = world.addBuilder("A")
			local id = put(world, owner, "Wall", CX, CZ)
			expect(world.buildService().damageStructure(id, 100, { Kind = "Melee" })).toBe(40)
			expect(world.buildCounters().DamageTotal).toBe(40)
		end)
	end)

	t.describe(
		"HP 0 이면 그냥 제거(조각·잔해 없음): 모델·격자·장부·경보 장치에서 사라진다",
		function()
			t.test(
				"벽이 부서지면 Damaged → Removed(Destroyed) 순으로 나가고 모델이 사라진다",
				function()
					local world = newWorld({ big = false })
					local owner = world.addBuilder("A")
					local shooter = world.addBuilder("S", 0, 300)
					local id = put(world, owner, "Wall", CX, CZ)
					local model = world.buildModel(id)
					local order = {}
					world.buildService().Damaged:Connect(function()
						table.insert(order, "Damaged")
					end)
					local removed = {}
					world.buildService().Removed:Connect(function(...)
						table.insert(order, "Removed")
						table.insert(removed, { ... })
					end)
					blastAtFace(world, CX, CZ, 3, { Attacker = shooter }) -- 2400 > 벽 HP 600
					expect(order).toEqual({ "Damaged", "Removed" })
					expect(removed).toEqual({ { id, "Wall", owner.UserId, "Destroyed" } })
					expect(world.isDestroyed(model)).toBe(true)
					expect(world.buildService().getStructure(id)).toBeNil()
					expect(world.buildCounters().DamageTotal).toBe(BuildCfg.Structures.Wall.Hp) -- 실제로 깎인 양(600)
					expect(world.buildCounters().Structures).toBe(0)
				end
			)

			t.test("경보 장치가 부서지면 장치 목록에서도 빠진다", function()
				local world = newWorld({ big = false })
				local owner = world.addBuilder("A")
				local plate = put(world, owner, "PressurePlate", CX, CZ)
				expect(world.buildCounters().Devices).toBe(1)
				world.buildService().damageStructure(plate, BuildCfg.Structures.PressurePlate.Hp, { Kind = "Melee" })
				expect(world.buildCounters().Devices).toBe(0)
				expect(world.buildModel(plate)).toBeNil()
			end)

			t.test(
				"부서진 건설물에는 다시 피해가 들어가지 않는다(같은 틱 중복 폭발)",
				function()
					local world = newWorld({ big = false })
					local owner = world.addBuilder("A")
					local id = put(world, owner, "Wall", CX, CZ)
					blastAtFace(world, CX, CZ, 3)
					blastAtFace(world, CX, CZ, 3)
					expect(world.buildCounters().Damaged).toBe(1)
					expect(world.buildCounters().Ignored.Unknown).toBe(nil) -- 폭발 후보에서 이미 빠져 입구까지 오지 않는다
					expect(world.buildService().damageStructure(id, 10, { Kind = "Melee" })).toBe(0)
					expect(world.buildCounters().Ignored.Unknown).toBe(1)
				end
			)

			t.test(
				"한 번에 부서져도 소유자의 개수·쿨다운 장부가 맞다(다시 지을 수 있다)",
				function()
					local world = newWorld({ big = false })
					local owner = world.addBuilder("A")
					put(world, owner, "Wall", CX, CZ)
					blastAtFace(world, CX, CZ, 3)
					expect(world.buildGetState(owner).Counts.Wall).toBe(0)
					expect(put(world, owner, "Wall", CX, CZ)).toBe("B2")
				end
			)
		end
	)

	t.describe("Attr.BuildHpRatio: RatioStep 칸이 바뀔 때만 쓴다(복제 억제)", function()
		t.test("같은 칸 안의 피해는 쓰지 않고 칸을 넘으면 쓴다", function()
			local world = newWorld({
				big = false,
				config = function(section)
					section.Structures.Wall.Hp = 1000
				end,
			})
			local owner = world.addBuilder("A")
			local id = put(world, owner, "Wall", CX, CZ)
			local model = world.buildModel(id)
			local service = world.buildService()
			local function hit(amount)
				service.damageStructure(id, amount, { Kind = "Melee" })
			end
			expect(model:GetAttribute(Names.Attr.BuildHpRatio)).toBe(1)
			hit(10) -- 0.99 → 1 에서 벗어난 첫 칸(0.9)
			expect(model:GetAttribute(Names.Attr.BuildHpRatio)).toBeNear(0.9, 1e-9)
			expect(world.buildCounters().AttrWrites).toBe(1)
			hit(10)
			hit(100) -- 0.88 → 아직 0.9 칸
			expect(model:GetAttribute(Names.Attr.BuildHpRatio)).toBeNear(0.9, 1e-9)
			expect(world.buildCounters().AttrWrites).toBe(1)
			hit(40) -- 0.84 → 0.8 칸
			expect(model:GetAttribute(Names.Attr.BuildHpRatio)).toBeNear(0.8, 1e-9)
			expect(world.buildCounters().AttrWrites).toBe(2)
		end)
	end)
end
