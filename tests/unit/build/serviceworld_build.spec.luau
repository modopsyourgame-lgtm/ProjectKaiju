--!nonstrict
-- 시험 지원 ServiceWorld 의 10b단계 확장 스펙: opts.build·opts.mod 가 10a 파밍 부품을 같이 켜고 기본 동작은 그대로인지 ·
-- 건설 자리·캐릭터·지면 주입·계획 읽기·가짜 클랜(진짜 RelationService 훅)·괴수·경보 점검 시계·리모트 도우미(호출 기록·호출 제한)·알림 읽기·건설물/서비스 읽기.
-- (개조 도우미 — 자리·차량·부품·리모트·위장막 지면·거치 무기 — 는 modworld.spec, 순수 도우미는 buildworld.spec, 클라이언트는 clientworld_build.spec.)
-- 건설 서버 시뮬레이션 스펙(buildservice_*·build_flow_sim)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다. (계약: docs/stages/stage-10b.md §3.7·§9.)
-- 이 스펙은 BuildService 구현에 기대지 않는다(서비스 없이 훅만 본다. 서비스가 하는 일은 Net 으로 손으로 만든 핸들러·가짜로 흉내 낸다).
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")

	local BUILD_SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }
	local MOD_SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local DOWN = Vector3.new(0, -100, 0)
	local INTERVAL = BuildCfg.Alarm.CheckInterval

	local BUILD_HELPERS = string.split(
		"buildOpts buildSite buildRoot addBuilder addSoldier standAt rootXZ crossPath addBuildMonster setBuildGround setBuildRelief buildGroundAt buildGroundY baseEdge spawnXZ fakeClan setClan clanOf buildService buildCounters structures buildFolder buildModels buildModel buildGetState buildPlace buildRemove placeAhead buildCalls clearBuildCalls buildSends buildAlarmsTo clearBuildSends stepBuild stepBuildTime",
		" "
	)
	local MOD_HELPERS = string.split(
		"modOpts modSite addModder addModSoldier addModVehicle addDefaultVehicle moveVehicleTo boardDriver boardPassenger despawnModVehicle wreckVehicle grantMod modParts unlockMod unlockWeapon giveLoadoutWeapon modInstall modGetState modCalls clearModCalls modService modCounters modsOf mountedWeapon camoOf mountVisuals fireMounted mountedShots setCamoSurface setTerrainColor stepCamo stepModTime modList",
		" "
	)

	local function newWorld(extra)
		local opts = { services = BUILD_SERVICES, build = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function ray(world, origin, direction)
		return world.workspace:Raycast(origin, direction, world.newRaycastParams())
	end

	local function countHeartbeats(world)
		local counter = { count = 0, total = 0 }
		world.RunService.Heartbeat:Connect(function(dt)
			counter.count += 1
			counter.total += dt
		end)
		return counter
	end

	-- 리모트 핸들러를 Net 으로 손으로 단다(서비스 Init 이 하는 일). 받은 호출을 모아 돌려준다.
	local function handle(world, remote, ...)
		local Net = world.load("Shared/Net")
		local results = table.pack(...)
		local received = {}
		Net.onServerInvoke(remote, function(player, ...)
			table.insert(received, table.pack(player, ...))
			return table.unpack(results, 1, results.n)
		end)
		return received
	end

	t.describe("opts.build·opts.mod 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("10b 도우미·가짜 ClanService 가 없다(10a 만 켠 세계 포함)", function()
			for _, opts in
				{
					{ services = {} },
					{ services = BUILD_SERVICES, farm = true },
					{ services = BUILD_SERVICES, build = false },
					{ services = BUILD_SERVICES, mod = false },
				}
			do
				local world = ServiceWorld.new(opts)
				for _, name in BUILD_HELPERS do
					expect(world[name]).toBeNil()
				end
				for _, name in MOD_HELPERS do
					expect(world[name]).toBeNil()
				end
				expect(world.Services.ClanService).toBeNil()
			end
		end)

		t.test("build 만 켜면 mod 도우미가, mod 만 켜면 build 도우미가 없다", function()
			local buildOnly = ServiceWorld.new({ services = BUILD_SERVICES, build = true })
			for _, name in MOD_HELPERS do
				expect(buildOnly[name]).toBeNil()
			end
			local modOnly = ServiceWorld.new({ services = MOD_SERVICES, mod = true })
			for _, name in BUILD_HELPERS do
				expect(modOnly[name]).toBeNil()
			end
			expect(modOnly.Services.ClanService).toBeNil() -- 가짜 클랜은 건설이 켠다
		end)

		t.test("둘 다 켜면 두 도우미 모음이 함께 있다", function()
			local world = ServiceWorld.new({ services = MOD_SERVICES, build = true, mod = true })
			for _, name in BUILD_HELPERS do
				expect(world[name]).never.toBeNil()
			end
			for _, name in MOD_HELPERS do
				expect(world[name]).never.toBeNil()
			end
		end)
	end)

	t.describe("10a 파밍 부품을 같이 켠다", function()
		t.test(
			"farm 옵션을 자동으로 켜고(world.farmOpts) 옵션 표는 그대로 world.buildOpts·modOpts 로 남는다",
			function()
				local build, mod = { fakeClan = false }, { camoGround = false }
				local world = ServiceWorld.new({ services = BUILD_SERVICES, build = build, mod = mod })
				expect(world.farmOpts).toBeType("table")
				expect(world.destructionOpts).never.toBeNil()
				expect(world.proxy).toBeType("function")
				expect(world.buildOpts).toBe(build)
				expect(world.modOpts).toBe(mod)
			end
		)

		t.test("opts.farm 을 직접 준 표는 그대로 쓴다", function()
			local farm = { fakeDestruction = false }
			local world = ServiceWorld.new({ services = BUILD_SERVICES, build = true, farm = farm })
			expect(world.farmOpts).toBe(farm)
		end)

		t.test("opts.farm = false 와는 함께 쓸 수 없다(오류 메시지에 이유)", function()
			expect(function()
				ServiceWorld.new({ services = BUILD_SERVICES, build = true, farm = false })
			end).toThrow("opts.farm")
			expect(function()
				ServiceWorld.new({ services = BUILD_SERVICES, mod = true, farm = false })
			end).toThrow("opts.farm")
		end)
	end)

	t.describe("건설 자리·캐릭터", function()
		t.test(
			"addBuilder: 진영 Civilian·살아 있는 캐릭터가 건설 시험 자리 지면 위(RootToFoot)에 선다",
			function()
				local world = newWorld()
				local player, model = world.addBuilder("A")
				expect(world.Faction.getFaction(player)).toBe(Names.Faction.Civilian)
				expect(world.Services.SpawnService.getPhase(player)).toBe("Alive")
				expect(model:FindFirstChildOfClass("Humanoid").Health).toBeGreaterThan(0)
				near(
					model.PrimaryPart.Position,
					BuildWorld.SITE[1],
					world.farmGroundY() + BuildCfg.Place.RootToFoot,
					BuildWorld.SITE[2]
				)
			end
		)

		t.test(
			"addBuilder·addSoldier 는 자리에서 (dx, dz) 만큼 떨어져 선다 / addSoldier 는 Military",
			function()
				local world = newWorld()
				local _, model = world.addBuilder("A", 5, -7)
				near(
					model.PrimaryPart.Position,
					BuildWorld.SITE[1] + 5,
					world.farmGroundY() + BuildCfg.Place.RootToFoot,
					BuildWorld.SITE[2] - 7
				)
				local soldier, soldierModel = world.addSoldier("S", 2, 3)
				expect(world.Faction.getFaction(soldier)).toBe(Names.Faction.Military)
				near(
					soldierModel.PrimaryPart.Position,
					BuildWorld.SITE[1] + 2,
					world.farmGroundY() + BuildCfg.Place.RootToFoot,
					BuildWorld.SITE[2] + 3
				)
			end
		)

		t.test("buildSite = 그 자리 지면 위 점, buildRoot = 그 (x, z) 의 서 있는 루트 위치", function()
			local world = newWorld()
			near(world.buildSite(), BuildWorld.SITE[1], world.farmGroundY(), BuildWorld.SITE[2])
			near(world.buildSite(10, 20), BuildWorld.SITE[1] + 10, world.farmGroundY(), BuildWorld.SITE[2] + 20)
			near(world.buildRoot(4, 5), 4, world.farmGroundY() + BuildCfg.Place.RootToFoot, 5)
		end)

		t.test(
			"standAt: 루트를 옮기고(높이 기본 = 지면 + RootToFoot, y 를 주면 그 높이) 옮긴 위치를 돌려준다",
			function()
				local world = newWorld()
				local player, model = world.addBuilder("A")
				local moved = world.standAt(player, 10, 20)
				near(moved, 10, world.farmGroundY() + BuildCfg.Place.RootToFoot, 20)
				near(model.PrimaryPart.Position, 10, world.farmGroundY() + BuildCfg.Place.RootToFoot, 20)
				world.standAt(player, 1, 2, 99)
				near(model.PrimaryPart.Position, 1, 99, 2)
				local x, z = world.rootXZ(player)
				expect(x).toBeNear(1, 1e-9)
				expect(z).toBeNear(2, 1e-9)
			end
		)

		t.test("캐릭터가 없는 플레이어에게 standAt·rootXZ 는 이유를 말하며 오류", function()
			local world = newWorld()
			local player = world.addPlayer("NoBody")
			expect(function()
				world.standAt(player, 0, 0)
			end).toThrow("world.standAt")
			expect(function()
				world.rootXZ(player)
			end).toThrow("world.rootXZ")
		end)
	end)

	t.describe("지면 주입(setBuildGround = 10a setFarmGround)", function()
		t.test("기본: 건설 자리 위에서 아래로 쏘면 계획 GroundY 평면에 맞는다", function()
			local world = newWorld()
			local site = world.buildSite()
			local hit = ray(world, Vector3.new(site.X, site.Y + BuildCfg.Place.RayStartHeight, site.Z), DOWN)
			near(hit.Position, site.X, world.farmGroundY(), site.Z)
			expect(hit.Normal.Y).toBeNear(1, 1e-9)
		end)

		t.test("setBuildGround: 높이·경사 법선·물·함수·끄기·되돌리기(nil)", function()
			local world = newWorld()
			local origin = Vector3.new(0, 90, 0)
			world.setBuildGround(50)
			near(ray(world, origin, DOWN).Position, 0, 50, 0)
			world.setBuildGround({ Y = 40, Material = "Water" })
			expect(ray(world, origin, DOWN).Material).toBe(world.Enum.Material.Water)
			world.setBuildGround({ Y = 40, Normal = Vector3.new(0.6, 0.8, 0) })
			expect(ray(world, origin, DOWN).Normal.Y).toBeNear(0.8, 1e-9)
			world.setBuildGround(function(x, _z)
				if x < 0 then
					return false
				end
				return 30
			end)
			expect(ray(world, Vector3.new(-5, 90, 0), DOWN)).toBeNil()
			near(ray(world, Vector3.new(5, 90, 0), DOWN).Position, 5, 30, 0)
			world.setBuildGround(false)
			expect(ray(world, origin, DOWN)).toBeNil()
			world.setBuildGround(nil)
			near(ray(world, origin, DOWN).Position, 0, world.farmGroundY(), 0)
		end)

		-- 높이 지형(D-377 2단계): setBuildRelief 는 가짜 MapService 의 높이와 지면 Raycast 주입을 같은 지형으로 맞춘다.
		t.test(
			"setBuildRelief: 가짜 MapService 높이·Raycast 지면·캐릭터 자리·괴수 높이가 같은 지형을 따른다",
			function()
				local world = newWorld()
				local base = world.buildGroundY()
				world.setBuildRelief(function(x, _z)
					return if x >= 0 then 60 else 0
				end)
				local site = world.buildSite() -- 건설 자리 x = 600 → 고지대
				expect(site.Y).toBe(base + 60)
				expect(world.buildGroundAt(site.X, site.Z)).toBe(base + 60)
				expect(world.fakes.MapService.getGroundYAt(site.X, site.Z)).toBe(base + 60)
				near(ray(world, Vector3.new(site.X, site.Y + 30, site.Z), DOWN).Position, site.X, base + 60, site.Z)
				-- 낮은 쪽(x < 0)은 평지
				near(ray(world, Vector3.new(-50, base + 30, 0), DOWN).Position, -50, base, 0)
				expect(world.buildRoot(site.X, site.Z).Y).toBe(base + 60 + BuildCfg.Place.RootToFoot)
				expect(world.buildRoot(-50, 0).Y).toBe(base + BuildCfg.Place.RootToFoot)
				local player, character = world.addBuilder("A")
				expect(character.PrimaryPart.Position.Y).toBe(base + 60 + BuildCfg.Place.RootToFoot)
				expect(player.Character).toBe(character)
				local monster = world.addBuildMonster(site.X + 20, site.Z)
				expect(monster.PrimaryPart.Position.Y).toBe(base + 60 + BuildWorld.MONSTER_RISE)
				world.setBuildRelief(nil)
				expect(world.buildGroundAt(site.X, site.Z)).toBe(base)
				near(ray(world, Vector3.new(site.X, base + 30, site.Z), DOWN).Position, site.X, base, site.Z)
			end
		)

		t.test("buildGroundY = 가짜 계획의 GroundY", function()
			local world = newWorld()
			expect(world.buildGroundY()).toBe(world.fakes.MapService.getPlan().GroundY)
		end)

		t.test(
			"build.ground 옵션이 처음 지면을 정한다(farm.ground 를 직접 줬으면 그쪽이 먼저)",
			function()
				local viaBuild = newWorld({ build = { ground = 33 } })
				near(ray(viaBuild, Vector3.new(0, 90, 0), DOWN).Position, 0, 33, 0)
				local viaFarm = newWorld({ build = { ground = 33 }, farm = { ground = 44 } })
				near(ray(viaFarm, Vector3.new(0, 90, 0), DOWN).Position, 0, 44, 0)
			end
		)
	end)

	t.describe("계획 읽기(baseEdge·spawnXZ)", function()
		t.test(
			"baseEdge: 기본 기지의 Footprint 바깥 gap 만큼(기본 BuildWorld.EDGE_GAP, 방향 East)",
			function()
				local world = newWorld()
				local base = world.fakes.MapService.getBase("BaseA")
				local x, z = world.baseEdge("BaseA")
				expect(x).toBeNear(base.Center.x + base.Footprint.w / 2 + BuildWorld.EDGE_GAP, 1e-9)
				expect(z).toBeNear(base.Center.z, 1e-9)
				x, z = world.baseEdge("BaseA", 3, "North")
				expect(x).toBeNear(base.Center.x, 1e-9)
				expect(z).toBeNear(base.Center.z - base.Footprint.d / 2 - 3, 1e-9)
			end
		)

		t.test("installBases 로 바꾼 기지도 읽고 모르는 기지는 오류", function()
			local world = newWorld()
			world.installBases({ BuildWorld.simpleBase("Mine", 100, 100, { w = 20, d = 20 }) })
			local x, z = world.baseEdge("Mine", 5, "West")
			expect(x).toBeNear(100 - 10 - 5, 1e-9)
			expect(z).toBeNear(100, 1e-9)
			expect(function()
				world.baseEdge("BaseA")
			end).toThrow("계획에 없는 기지")
		end)

		t.test("spawnXZ: 가짜 계획 plan.Spawn[진영][번호] 의 (x, z)", function()
			local world = newWorld()
			local plan = world.fakes.MapService.getPlan()
			local x, z = world.spawnXZ("Civilian")
			expect(x).toBe(plan.Spawn.Civilian[1].x)
			expect(z).toBe(plan.Spawn.Civilian[1].z)
			x, z = world.spawnXZ("Military", 2)
			expect(x).toBe(plan.Spawn.Military[2].x)
			expect(z).toBe(plan.Spawn.Military[2].z)
			expect(function()
				world.spawnXZ("Civilian", 99)
			end).toThrow("스폰 점")
			expect(function()
				world.spawnXZ("Nobody")
			end).toThrow("스폰 점")
		end)

		t.test(
			"기지 곁에 선 캐릭터가 서버 금지 반경 판정에 걸리는 위치다(기본 gap < BaseKeepOut)",
			function()
				expect(BuildWorld.EDGE_GAP).toBeLessThan(BuildCfg.Place.BaseKeepOut)
			end
		)
	end)

	t.describe("가짜 클랜(진짜 RelationService 에 훅)", function()
		t.test("기본: Name ClanService 의 가짜가 ctx.Services 에 들어가고 world.fakeClan 이다", function()
			local world = newWorld()
			expect(world.fakeClan.Name).toBe("ClanService")
			expect(world.Services.ClanService).toBe(world.fakeClan)
			expect(world.ctx.Services.ClanService).toBe(world.fakeClan)
		end)

		t.test("setClan·clanOf + 진짜 RelationService.areSameClan: 같은 클랜끼리만 true", function()
			local world = newWorld()
			local a = world.addBuilder("A")
			local b = world.addBuilder("B", 2, 0)
			local c = world.addBuilder("C", 4, 0)
			expect(world.Relation.areSameClan(a, b)).toBe(false) -- 아직 클랜 없음
			world.setClan(a, "ClanA")
			world.setClan(b, "ClanA")
			world.setClan(c, "ClanB")
			expect(world.clanOf(a)).toBe("ClanA")
			expect(world.Relation.areSameClan(a, b)).toBe(true)
			expect(world.Relation.areSameClan(a, c)).toBe(false)
			world.setClan(b, nil)
			expect(world.clanOf(b)).toBeNil()
			expect(world.Relation.areSameClan(a, b)).toBe(false)
		end)

		t.test(
			"getOnlineMembers: 접속 중인 그 클랜 사람만 접속 순서로(서비스가 쓰는 입구)",
			function()
				local world = newWorld()
				local a = world.addBuilder("A")
				local b = world.addBuilder("B", 2, 0)
				local c = world.addBuilder("C", 4, 0)
				world.setClan(a, "X")
				world.setClan(c, "X")
				world.setClan(b, "Y")
				local members =
					world.Services.ClanService.getOnlineMembers(world.Services.ClanService.getActiveClanId(a), true)
				expect(#members).toBe(2)
				expect(members[1]).toBe(a)
				expect(members[2]).toBe(c)
			end
		)

		t.test("build.fakeClan = false 면 가짜가 없고 setClan·clanOf 는 이유를 말하며 오류", function()
			local world = newWorld({ build = { fakeClan = false } })
			expect(world.fakeClan).toBeNil()
			expect(world.Services.ClanService).toBeNil()
			local player = world.addBuilder("A")
			expect(function()
				world.setClan(player, "X")
			end).toThrow("ClanService")
			expect(function()
				world.clanOf(player)
			end).toThrow("ClanService")
			local other = world.addBuilder("B", 2, 0)
			expect(world.Relation.areSameClan(player, other)).toBe(false) -- 훅이 없으면 기본 "같은 클랜 아님"
		end)

		t.test("opts.services 에 ClanService 가 있으면(진짜·주입) 가짜를 만들지 않는다", function()
			local own = { Name = "ClanService", Priority = 48 }
			local services = table.clone(BUILD_SERVICES)
			table.insert(services, "ClanService")
			local world = newWorld({ services = services, overrides = { ClanService = own } })
			expect(world.Services.ClanService).toBe(own)
			expect(world.fakeClan).toBeNil()
		end)
	end)

	t.describe("괴수(addBuildMonster)", function()
		t.test(
			"Tag.Monster 모델이 (x, z)·지면 위 MONSTER_RISE 에 선다 / 모델·Humanoid·플레이어를 돌려준다",
			function()
				local world = newWorld()
				local model, humanoid, player = world.addBuildMonster(40, -30)
				expect(world.CollectionService:HasTag(model, Names.Tag.Monster)).toBe(true)
				near(model.PrimaryPart.Position, 40, world.farmGroundY() + BuildWorld.MONSTER_RISE, -30)
				expect(humanoid.ClassName).toBe("Humanoid")
				expect(player.Character).toBe(model)
				expect(model:GetAttribute(Names.Attr.MonsterFlying)).toBeNil()
			end
		)

		t.test("rise 로 높이를, flying = true 로 Attr MonsterFlying 을 정한다", function()
			local world = newWorld()
			local model = world.addBuildMonster(0, 0, { rise = 40, flying = true })
			near(model.PrimaryPart.Position, 0, world.farmGroundY() + 40, 0)
			expect(model:GetAttribute(Names.Attr.MonsterFlying)).toBe(true)
		end)
	end)

	t.describe("경보 점검 시계(stepBuild·stepBuildTime·crossPath)", function()
		t.test(
			"stepBuild: Heartbeat 를 횟수(기본 1)만큼, 걸음마다 Alarm.CheckInterval 초 흘린다",
			function()
				local world = newWorld()
				local counter = countHeartbeats(world)
				local before = world.workspace:GetServerTimeNow()
				world.stepBuild()
				expect(counter.count).toBe(1)
				world.stepBuild(3)
				expect(counter.count).toBe(4)
				expect(counter.total).toBeNear(INTERVAL * 4, 1e-9)
				expect(world.workspace:GetServerTimeNow() - before).toBeNear(INTERVAL * 4, 1e-6)
			end
		)

		t.test(
			"stepBuildTime: 걸음 기본값은 CheckInterval, 걸음을 줄 수 있고 음수·NaN 시간은 오류",
			function()
				local world = newWorld()
				local counter = countHeartbeats(world)
				world.stepBuildTime(INTERVAL * 5)
				expect(counter.count).toBe(5)
				world.stepBuildTime(3, 1)
				expect(counter.count).toBe(8)
				expect(function()
					world.stepBuildTime(-1)
				end).toThrow("world.stepBuildTime")
				expect(function()
					world.stepBuildTime(0 / 0)
				end).toThrow("world.stepBuildTime")
			end
		)

		t.test(
			"crossPath: 점검 사이에 위치를 바꾼다 — 첫 점검은 (x1, z1), 다음 점검은 (x2, z2)(steps 로 점검 횟수를 늘린다)",
			function()
				local world = newWorld()
				local player, model = world.addBuilder("A")
				local seen = {}
				world.RunService.Heartbeat:Connect(function()
					table.insert(seen, model.PrimaryPart.Position)
				end)
				world.crossPath(player, 10, 20, 30, 40)
				expect(#seen).toBe(2)
				near(seen[1], 10, world.farmGroundY() + BuildCfg.Place.RootToFoot, 20)
				near(seen[2], 30, world.farmGroundY() + BuildCfg.Place.RootToFoot, 40)
				table.clear(seen)
				world.crossPath(player, 1, 2, 3, 4, { steps = 2 })
				expect(#seen).toBe(4)
				near(seen[2], 1, world.farmGroundY() + BuildCfg.Place.RootToFoot, 2)
				near(seen[3], 3, world.farmGroundY() + BuildCfg.Place.RootToFoot, 4)
			end
		)
	end)

	t.describe("건설 리모트 도우미(buildPlace·buildRemove·buildGetState·placeAhead)", function()
		t.test("buildPlace: Build.Place 서버 콜백을 부르고 인자·반환값을 그대로 전한다", function()
			local world = newWorld()
			local received = handle(world, Names.Remote.BuildPlace, true, "Ok", "B7")
			local player = world.addBuilder("A")
			local ok, code, id = world.buildPlace(player, "Wall", 1, 2, 3)
			expect(ok).toBe(true)
			expect(code).toBe("Ok")
			expect(id).toBe("B7")
			expect(#received).toBe(1)
			expect(received[1][1]).toBe(player)
			expect(received[1][2]).toBe("Wall")
			expect(received[1][3]).toBe(1)
			expect(received[1][4]).toBe(2)
			expect(received[1][5]).toBe(3)
			world.buildPlace(player, "Wall", "이상한", nil, 5)
			expect(received[2].n).toBe(5) -- 잘못된 모양도 그대로 넘긴다(서비스가 거절할 일)
		end)

		t.test("buildRemove·buildGetState 도 같은 방식이다(추가 인자 그대로)", function()
			local world = newWorld()
			local removed = handle(world, Names.Remote.BuildRemove, true, "Ok")
			local states = handle(world, Names.Remote.BuildGetState, { Seq = 9 })
			local player = world.addBuilder("A")
			expect({ world.buildRemove(player, "B1") }).toEqual({ true, "Ok" })
			expect(removed[1][2]).toBe("B1")
			expect(world.buildGetState(player, "무시될 인자").Seq).toBe(9)
			expect(states[1].n).toBe(2)
		end)

		t.test(
			"호출 기록: Index·Remote·Player·Args·Results·Time, remote 로 거르고 clearBuildCalls 로 비운다",
			function()
				local world = newWorld()
				handle(world, Names.Remote.BuildPlace, false, "Blocked")
				handle(world, Names.Remote.BuildRemove, true, "Ok")
				local player = world.addBuilder("A")
				world.buildPlace(player, "Wall", 5, 6, 0)
				world.buildRemove(player, "B3")
				local all = world.buildCalls()
				expect(#all).toBe(2)
				expect(all[1].Index).toBe(1)
				expect(all[1].Remote).toBe("Build.Place")
				expect(all[1].Player).toBe(player)
				expect(all[1].Args[2]).toBe(5)
				expect(all[1].Results[2]).toBe("Blocked")
				expect(all[1].Time).toBe(world.serverTime)
				expect(all[2].Remote).toBe("Build.Remove")
				expect(#world.buildCalls("Build.Place")).toBe(1)
				expect(#world.buildCalls("BuildRemove")).toBe(1) -- Names.Remote 의 키도 된다
				world.clearBuildCalls()
				expect(#world.buildCalls()).toBe(0)
			end
		)

		t.test("placeAhead: 루트 x, z 에서 -Z 방향으로 AHEAD(또는 준 거리)만큼·yaw 기본 0", function()
			local world = newWorld()
			local received = handle(world, Names.Remote.BuildPlace, true, "Ok", "B1")
			local player = world.addBuilder("A", 3, 4)
			world.placeAhead(player, "PressurePlate")
			expect(received[1][2]).toBe("PressurePlate")
			expect(received[1][3]).toBeNear(BuildWorld.SITE[1] + 3, 1e-9)
			expect(received[1][4]).toBeNear(BuildWorld.SITE[2] + 4 - BuildWorld.AHEAD, 1e-9)
			expect(received[1][5]).toBe(0)
			world.placeAhead(player, "Wall", 10, 45)
			expect(received[2][4]).toBeNear(BuildWorld.SITE[2] + 4 - 10, 1e-9)
			expect(received[2][5]).toBe(45)
			expect(BuildWorld.AHEAD).toBeLessThan(BuildCfg.Place.MaxDistance)
		end)

		t.test("핸들러가 아직 없으면(서비스를 안 올린 세계) 시험 오류", function()
			local world = newWorld()
			local player = world.addBuilder("A")
			expect(function()
				world.buildPlace(player, "Wall", 0, 0, 0)
			end).toThrow("원격 호출 대상 없음")
		end)

		t.test(
			"진짜 Net 의 호출 제한이 적용된다: 같은 시각 Build.Place 5번째는 nil, 시간이 흐르면 다시 된다",
			function()
				local world = newWorld()
				handle(world, Names.Remote.BuildPlace, true, "Ok", "B1")
				local player = world.addBuilder("A")
				for _ = 1, 4 do
					expect(world.buildPlace(player, "Wall", 0, 0, 0)).toBe(true)
				end
				expect(world.buildPlace(player, "Wall", 0, 0, 0)).toBeNil()
				world.step(1)
				expect(world.buildPlace(player, "Wall", 0, 0, 0)).toBe(true)
			end
		)
	end)

	t.describe("알림 읽기(buildAlarmsTo·buildSends·clearBuildSends)", function()
		t.test(
			"buildAlarmsTo: 본인에게 간 Build.Alarm 페이로드만 보낸 순서대로, clearBuildSends 로 비운다",
			function()
				local world = newWorld()
				local Net = world.load("Shared/Net")
				local a = world.addBuilder("A")
				local b = world.addBuilder("B", 2, 0)
				Net.fireClient(
					Names.Remote.BuildAlarm,
					a,
					{ DeviceId = "B1", Kind = "PressurePlate", X = 1, Z = 2, ServerTime = 3 }
				)
				Net.fireClient(
					Names.Remote.BuildAlarm,
					b,
					{ DeviceId = "B2", Kind = "Tripwire", X = 4, Z = 5, ServerTime = 6 }
				)
				Net.fireClient(
					Names.Remote.BuildAlarm,
					a,
					{ DeviceId = "B3", Kind = "Tripwire", X = 7, Z = 8, ServerTime = 9 }
				)
				expect(#world.buildAlarmsTo(a)).toBe(2)
				expect(world.buildAlarmsTo(a)[1].DeviceId).toBe("B1")
				expect(world.buildAlarmsTo(a)[2].DeviceId).toBe("B3")
				expect(#world.buildAlarmsTo(b)).toBe(1)
				world.clearBuildSends()
				expect(#world.buildAlarmsTo(a)).toBe(0)
				expect(#world.buildSends()).toBe(0)
			end
		)

		t.test(
			"buildSends: 같은 페이로드를 여러 명에게 보내면 수신자 목록이 한 묶음이다",
			function()
				local world = newWorld()
				local Net = world.load("Shared/Net")
				local a = world.addBuilder("A")
				local b = world.addBuilder("B", 2, 0)
				local payload = { DeviceId = "B1", Kind = "Tripwire", X = 0, Z = 0, ServerTime = 1 }
				Net.fireClients(Names.Remote.BuildAlarm, { a, b }, payload)
				Net.fireClient(Names.Remote.FarmResult, a, { Kind = "Weapon", Code = "Ok" }) -- 다른 리모트는 섞이지 않는다
				local sends = world.buildSends()
				expect(#sends).toBe(1)
				expect(#sends[1].Recipients).toBe(2)
				expect(sends[1].Payload).toBe(payload)
			end
		)
	end)

	t.describe("건설물 읽기(buildFolder·buildModels·buildModel)와 서비스 읽기", function()
		local function addModel(world, folder, id)
			local model = world.newInstance("Model", "Wall")
			model:SetAttribute(Names.Attr.BuildId, id)
			model.Parent = folder
			return model
		end

		t.test("폴더가 없으면 buildFolder·buildModel 은 nil, buildModels 는 빈 목록", function()
			local world = newWorld()
			expect(world.buildFolder()).toBeNil()
			expect(world.buildModels()).toEqual({})
			expect(world.buildModel("B1")).toBeNil()
		end)

		t.test(
			"buildModels: PlayerBuilds 아래 Model 을 BuildId 번호순으로(B2 가 B10 앞) 돌려주고 buildModel 이 Id 로 찾는다",
			function()
				local world = newWorld()
				local folder = world.newInstance("Folder", Names.Folder.PlayerBuilds)
				folder.Parent = world.workspace
				local ten = addModel(world, folder, "B10")
				local two = addModel(world, folder, "B2")
				local one = addModel(world, folder, "B1")
				local part = world.newInstance("Part", "Stray") -- Model 이 아닌 자식은 제외
				part.Parent = folder
				expect(world.buildFolder()).toBe(folder)
				local models = world.buildModels()
				expect(#models).toBe(3)
				expect(models[1]).toBe(one)
				expect(models[2]).toBe(two)
				expect(models[3]).toBe(ten)
				expect(world.buildModel("B2")).toBe(two)
				expect(world.buildModel("B99")).toBeNil()
			end
		)

		t.test(
			"서비스가 없으면 buildService·buildCounters·structures 는 BuildService 가 없다고 말하며 오류",
			function()
				local world = newWorld()
				for _, call in
					{
						function()
							world.buildService()
						end,
						function()
							world.buildCounters()
						end,
						function()
							world.structures()
						end,
					}
				do
					expect(call).toThrow("BuildService")
				end
			end
		)

		t.test(
			"buildCounters·structures 는 서비스 공개 API 를 그대로 부른다(structures 는 소유자 UserId 로 거른다)",
			function()
				local asked = {}
				local fake = {
					Name = "BuildService",
					Priority = 88,
					getCounters = function()
						return { Placed = 3 }
					end,
					getStructures = function(owner)
						table.insert(asked, owner or "전체")
						return { { Id = "B1" } }
					end,
				}
				local services = table.clone(BUILD_SERVICES)
				table.insert(services, "BuildService")
				local world = newWorld({ services = services, overrides = { BuildService = fake } })
				local player = world.addBuilder("A")
				expect(world.buildService()).toBe(fake)
				expect(world.buildCounters().Placed).toBe(3)
				expect(world.structures()[1].Id).toBe("B1")
				world.structures(player)
				expect(asked[1]).toBe("전체")
				expect(asked[2]).toBe(player.UserId)
			end
		)
	end)
end
