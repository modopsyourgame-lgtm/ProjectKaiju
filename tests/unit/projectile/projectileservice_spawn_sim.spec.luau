--!nonstrict
-- ProjectileService.spawn 시뮬레이션 스펙(실제 ProjectileService·CombatService·VehicleService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6b.md §3.4, D-145·D-150.
-- 사양 문장: "서버 권한: 데미지는 서버에서만 확정한다." — 투사체 요청은 서버가 형식·상한으로 거르고(Invalid/TotalCap/OwnerCap/NotReady),
--   표시용 Projectile.Spawned 는 발사자 본인을 뺀 궤적 주변 사람에게만 보낸다. 발사자 진영은 서버가 다시 읽는다. Attacker 와 AttackerFaction 이 둘 다 없으면 Invalid.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }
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
		return world
	end

	local function request(overrides)
		local req = {
			AttackerFaction = "Military",
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = Vector3.new(0, 10, 0),
			Velocity = Vector3.new(0, 0, -300),
			Gravity = 0,
			Lifetime = 6,
			MaxRange = 900,
			Explosion = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25, Damage = 2400 },
		}
		for key, value in overrides or {} do
			if value == REMOVE then
				req[key] = nil
			else
				req[key] = value
			end
		end
		return req
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		world.addHuman(player, { faction = faction or "Military", position = position or Vector3.new(0, 5, 0) })
		return player
	end

	t.describe("요청 검증(Invalid)", function()
		t.test("정상 요청은 (Id, Ok) 이고 Id 는 1 부터 단조 증가한다", function()
			local world = newWorld()
			local a, codeA = world.Projectile.spawn(request())
			local b, codeB = world.Projectile.spawn(request())
			expect(codeA).toBe("Ok")
			expect(codeB).toBe("Ok")
			expect(a).toBe(1)
			expect(b).toBe(2)
			expect(world.Projectile.getLiveCount()).toBe(2)
			local counters = world.Projectile.getCounters()
			expect(counters.Spawned).toBe(2)
			expect(counters.Live).toBe(2)
			expect(counters.Exploded).toBe(0)
		end)

		t.test("Heavy 와 Explosion 만 받는다(Bullet·Melee·Environment·모르는 종류는 Invalid)", function()
			local world = newWorld()
			for _, kind in { "Heavy", "Explosion" } do
				expect(select(2, world.Projectile.spawn(request({ Kind = kind })))).toBe("Ok")
			end
			for _, kind in { "Bullet", "Melee", "Environment", "Laser", "", 5, false } do
				local id, code = world.Projectile.spawn(request({ Kind = kind }))
				expect(id).toBeNil()
				expect(code).toBe("Invalid")
			end
		end)

		t.test("형식 위반은 모두 Invalid 이고 아무것도 등록되지 않는다", function()
			local world = newWorld()
			local limits = world.Config.Projectile.Limits
			local player = addPerson(world, "A")
			local bad = {
				{ "요청이 표가 아니다", "nope" },
				{ "WeaponId 빈 문자열", request({ WeaponId = "" }) },
				{ "WeaponId 65 자", request({ WeaponId = string.rep("a", 65) }) },
				{ "WeaponId 숫자", request({ WeaponId = 7 }) },
				{ "Origin 이 Vector3 가 아니다", request({ Origin = { x = 0, y = 0, z = 0 } }) },
				{ "Origin NaN", request({ Origin = Vector3.new(0 / 0, 1, 1) }) },
				{ "Origin 좌표 상한 초과", request({ Origin = Vector3.new(limits.MaxCoordinate + 1, 0, 0) }) },
				{ "Velocity 0", request({ Velocity = Vector3.zero }) },
				{ "Velocity 탄속 상한 초과", request({ Velocity = Vector3.new(0, 0, -(limits.MaxSpeed + 1)) }) },
				{ "Gravity 음수", request({ Gravity = -1 }) },
				{ "Gravity 상한 초과", request({ Gravity = limits.MaxGravity + 1 }) },
				{ "Lifetime 0", request({ Lifetime = 0 }) },
				{ "Lifetime 상한 초과", request({ Lifetime = limits.MaxLifetime + 1 }) },
				{ "MaxRange 상한 초과", request({ MaxRange = limits.MaxRange + 1 }) },
				{
					"Explosion.Radius 0",
					request({ Explosion = { Radius = 0, FullRadius = 0, EdgeRatio = 0, Damage = 1 } }),
				},
				{
					"Explosion.FullRadius > Radius",
					request({ Explosion = { Radius = 5, FullRadius = 6, EdgeRatio = 0.5, Damage = 1 } }),
				},
				{
					"Explosion.EdgeRatio > 1",
					request({ Explosion = { Radius = 5, FullRadius = 1, EdgeRatio = 1.5, Damage = 1 } }),
				},
				{
					"Explosion.Damage 상한 초과",
					request({
						Explosion = {
							Radius = 5,
							FullRadius = 1,
							EdgeRatio = 0.5,
							Damage = limits.MaxExplosionDamage + 1,
						},
					}),
				},
				{ "Explosion 이 표가 아니다", request({ Explosion = 3 }) },
				{
					"Attacker 가 Player 가 아니다",
					request({ Attacker = world.workspace, AttackerFaction = REMOVE }),
				},
				{ "AttackerFaction 이 문자열이 아니다", request({ AttackerFaction = 5 }) },
				{ "OwnerKey 가 문자열이 아니다", request({ OwnerKey = 5 }) },
				{ "FireSeq 가 NaN", request({ FireSeq = 0 / 0, Attacker = player }) },
				{ "IgnoreInstances 에 Instance 가 아닌 값", request({ IgnoreInstances = { "x" } }) },
				{ "IgnoreInstances 가 표가 아니다", request({ IgnoreInstances = 4 }) },
			}
			for _, case in bad do
				local id, code = world.Projectile.spawn(case[2])
				expect(id).toBeNil()
				expect({ case[1], code }).toEqual({ case[1], "Invalid" })
			end
			expect(world.Projectile.getLiveCount()).toBe(0)
			expect(world.Projectile.getCounters().SpawnRejected.Invalid).toBe(#bad)
			expect(world.Projectile.getCounters().Spawned).toBe(0)
		end)

		t.test(
			"한도 경계값은 받는다(속도 = MaxSpeed·사거리 = MaxRange·피해 = MaxExplosionDamage)",
			function()
				local world = newWorld()
				local limits = world.Config.Projectile.Limits
				local id, code = world.Projectile.spawn(request({
					Velocity = Vector3.new(0, 0, -limits.MaxSpeed),
					Gravity = limits.MaxGravity,
					Lifetime = limits.MaxLifetime,
					MaxRange = limits.MaxRange,
					Explosion = {
						Radius = limits.MaxExplosionRadius,
						FullRadius = limits.MaxExplosionRadius,
						EdgeRatio = 1,
						Damage = limits.MaxExplosionDamage,
					},
				}))
				expect(code).toBe("Ok")
				expect(id).toBe(1)
			end
		)

		t.test("Attacker 와 AttackerFaction 이 둘 다 없으면 Invalid, 하나만 있으면 된다", function()
			local world = newWorld()
			local player = addPerson(world, "A")
			local none, noneCode = world.Projectile.spawn(request({ AttackerFaction = REMOVE }))
			expect(none).toBeNil()
			expect(noneCode).toBe("Invalid")
			expect(select(2, world.Projectile.spawn(request({ Attacker = player, AttackerFaction = REMOVE })))).toBe(
				"Ok"
			)
			expect(select(2, world.Projectile.spawn(request({ AttackerFaction = "Monster" })))).toBe("Ok")
		end)

		t.test("Init 전에는 NotReady", function()
			local world = ServiceWorld.new({ services = SERVICES, projectile = true })
			local id, code = world.Services.ProjectileService.spawn(request())
			expect(id).toBeNil()
			expect(code).toBe("NotReady")
			expect(world.Services.ProjectileService.getCounters().SpawnRejected.NotReady).toBe(1)
		end)
	end)

	t.describe("동시 상한(TotalCap·OwnerCap)", function()
		local function capped(section)
			section.Limits.MaxTotal = 3
			section.Limits.MaxPerOwner = 2
		end

		t.test(
			"발사자별 상한은 그 사람만 막고, 전체 상한이 발사자 상한보다 먼저 검사된다",
			function()
				local world = newWorld(capped)
				local a, b, c = addPerson(world, "A"), addPerson(world, "B"), addPerson(world, "C")
				local function shoot(player)
					return select(2, world.Projectile.spawn(request({ Attacker = player, AttackerFaction = REMOVE })))
				end
				expect(shoot(a)).toBe("Ok")
				expect(shoot(a)).toBe("Ok")
				expect(shoot(a)).toBe("OwnerCap") -- A 는 2 발이 한도
				expect(world.Projectile.getLiveCount(a)).toBe(2)
				expect(shoot(b)).toBe("Ok") -- 다른 발사자는 영향 없음
				expect(world.Projectile.getLiveCount()).toBe(3)
				expect(shoot(a)).toBe("TotalCap") -- A 도 한도지만 전체가 먼저
				expect(shoot(c)).toBe("TotalCap")
				local rejected = world.Projectile.getCounters().SpawnRejected
				expect(rejected.OwnerCap).toBe(1)
				expect(rejected.TotalCap).toBe(2)
				expect(world.Projectile.getLiveCount(c)).toBe(0)
			end
		)

		t.test("발사자가 없으면 OwnerKey(없으면 AttackerFaction)로 센다", function()
			local world = newWorld(capped)
			local function shoot(overrides)
				return select(2, world.Projectile.spawn(request(overrides)))
			end
			expect(shoot({ OwnerKey = "Turret1" })).toBe("Ok")
			expect(shoot({ OwnerKey = "Turret1" })).toBe("Ok")
			expect(shoot({ OwnerKey = "Turret1" })).toBe("OwnerCap")
			expect(world.Projectile.getLiveCount("Turret1")).toBe(2)
			expect(shoot({})).toBe("Ok") -- 키 = "Military"
			expect(world.Projectile.getLiveCount("Military")).toBe(1)
			expect(world.Projectile.getLiveCount()).toBe(3)
		end)

		t.test("투사체가 끝나면 상한이 풀린다", function()
			local world = newWorld(capped)
			world.addGround(0)
			local overrides = { Origin = Vector3.new(0, 5, 0), Velocity = Vector3.new(0, -100, 0), OwnerKey = "T" }
			expect(select(2, world.Projectile.spawn(request(overrides)))).toBe("Ok")
			expect(select(2, world.Projectile.spawn(request(overrides)))).toBe("Ok")
			expect(select(2, world.Projectile.spawn(request(overrides)))).toBe("OwnerCap")
			world.stepFrames(10, 1 / 30) -- 바닥에 닿아 둘 다 폭발
			expect(world.Projectile.getLiveCount("T")).toBe(0)
			expect(select(2, world.Projectile.spawn(request(overrides)))).toBe("Ok")
		end)
	end)

	t.describe("발사자 진영은 서버가 다시 읽는다", function()
		t.test(
			"Attacker 가 있으면 요청의 AttackerFaction 은 무시하고 FactionService 값을 쓴다",
			function()
				local world = newWorld()
				world.addGround(0)
				local civilian = addPerson(world, "C", "Civilian", Vector3.new(500, 5, 500))
				local seen = {}
				world.Projectile.Exploded:Connect(
					function(attacker, _position, _radius, _kind, _weaponId, _hit, faction)
						table.insert(seen, { attacker = attacker, faction = faction })
					end
				)
				world.Projectile.spawn(request({
					Attacker = civilian,
					AttackerFaction = "Military", -- 거짓 신고
					Origin = Vector3.new(0, 5, 0),
					Velocity = Vector3.new(0, -100, 0),
				}))
				world.Projectile.spawn(request({ Origin = Vector3.new(0, 5, 0), Velocity = Vector3.new(0, -100, 0) }))
				world.stepFrames(10, 1 / 30)
				expect(#seen).toBe(2)
				expect(seen[1].attacker).toBe(civilian)
				expect(seen[1].faction).toBe("Civilian")
				expect(seen[2].attacker).toBeNil()
				expect(seen[2].faction).toBe("Military") -- 발사자가 없으면 요청 값 그대로
			end
		)
	end)

	t.describe("Projectile.Spawned 수신자", function()
		local function nearFx(section)
			section.Fx.Radius = 100
		end

		t.test(
			"발사자 본인은 빼고 궤적 주변 사람에게만 간다(페이로드는 서버가 정한 값)",
			function()
				local world = newWorld(nearFx)
				local shooter = addPerson(world, "Shooter", "Military", Vector3.new(0, 5, 0))
				local nearby = addPerson(world, "Near", "Civilian", Vector3.new(30, 5, 0)) -- 원점 근처
				local midway = addPerson(world, "Mid", "Civilian", Vector3.new(0, 5, -450)) -- 궤적 중간(원점·끝에서는 멀다)
				local farAside = addPerson(world, "Far", "Civilian", Vector3.new(500, 5, 0))
				local noBody = world.addPlayer("NoBody") -- 캐릭터 없음
				world.Projectile.spawn(request({ Attacker = shooter, AttackerFaction = REMOVE, FireSeq = 9 }))
				local sends = world.spawnedSends()
				expect(#sends).toBe(1)
				local recipients = sends[1].Recipients
				expect(#recipients).toBe(2)
				expect(table.find(recipients, nearby) ~= nil).toBe(true)
				expect(table.find(recipients, midway) ~= nil).toBe(true)
				expect(table.find(recipients, shooter)).toBeNil()
				expect(table.find(recipients, farAside)).toBeNil()
				expect(table.find(recipients, noBody)).toBeNil()
				local payload = sends[1].Payload
				expect(payload.Id).toBe(1)
				expect(payload.WeaponId).toBe("VWpn_TankCannon_T1")
				expect(payload.Origin).toEqual(Vector3.new(0, 10, 0))
				expect(payload.Velocity).toEqual(Vector3.new(0, 0, -300))
				expect(payload.Gravity).toBe(0)
				expect(payload.Lifetime).toBe(6)
				expect(payload.ServerTime).toBe(world.serverTime)
			end
		)

		t.test("받을 사람이 없으면 보내지 않는다", function()
			local world = newWorld(nearFx)
			addPerson(world, "Far", "Civilian", Vector3.new(5000, 5, 5000))
			world.Projectile.spawn(request())
			expect(#world.spawnedSends()).toBe(0)
			expect(world.Projectile.getLiveCount()).toBe(1)
		end)

		t.test("거절된 요청은 아무것도 보내지 않는다", function()
			local world = newWorld(nearFx)
			addPerson(world, "Near", "Civilian", Vector3.new(30, 5, 0))
			world.Projectile.spawn(request({ Kind = "Bullet" }))
			expect(#world.spawnedSends()).toBe(0)
		end)
	end)

	t.describe("수명주기", function()
		t.test("Heartbeat 연결은 하나이고 Init 을 다시 불러도 겹치지 않는다", function()
			local world = newWorld()
			local before = world.RunService.Heartbeat:Count()
			world.Projectile.Init(world.ctx)
			world.Projectile.Init(world.ctx)
			expect(world.RunService.Heartbeat:Count()).toBe(before)
			local without = ServiceWorld.new({
				services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
				projectile = true,
			})
			expect(without.init()).toBeNil()
			expect(before - without.RunService.Heartbeat:Count()).toBe(1)
		end)

		t.test("Exploded 시그널은 모듈 로드 시점에 있어서 Init 전에도 연결된다", function()
			local world = ServiceWorld.new({ services = SERVICES, projectile = true })
			local connection = world.Services.ProjectileService.Exploded:Connect(function() end)
			expect(connection.Connected).toBe(true)
		end)

		t.test("getLiveCount 는 모르는 발사자에 0 을 준다", function()
			local world = newWorld()
			expect(world.Projectile.getLiveCount("nobody")).toBe(0)
			expect(world.Projectile.getLiveCount(nil)).toBe(0)
		end)
	end)
end
