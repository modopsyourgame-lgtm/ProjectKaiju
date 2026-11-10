--!nonstrict
-- ProjectileService 표시 전송 시뮬레이션 스펙(실제 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6b.md §3.4(Spawned·Ended 전송), §6, D-150.
-- 표시 규칙: Projectile.Ended 는 Projectile.Spawned 를 받은 사람 + 폭발 지점 EndRadius 안의 사람 + 발사자 본인에게(중복 없이) 가고, FireSeq 로 발사자 로컬 표시와 짝을 짓는다.
--   서버→클라이언트 Spawned/Ended 는 표시용일 뿐이다(피해·폭발은 서버가 정한다).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" }

	local function newWorld(withCombat)
		local world = ServiceWorld.new({
			services = if withCombat == false
				then { "FactionService", "RelationService", "ProjectileService" }
				else SERVICES,
			projectile = true,
			config = {
				Projectile = function(section)
					section.Fx.Radius = 100
					section.Fx.EndRadius = 50
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		return world
	end

	-- 원점 (0,5,0)에서 -Z 로 초속 100, 수명 3 초 → 3 초 뒤 (0,5,-300) 에서 수명 종료 폭발
	local function request(overrides)
		local req = {
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = Vector3.new(0, 5, 0),
			Velocity = Vector3.new(0, 0, -100),
			Gravity = 0,
			Lifetime = 3,
			MaxRange = 900,
			Explosion = { Radius = 8, FullRadius = 2, EdgeRatio = 0.25, Damage = 100 },
		}
		for key, value in overrides or {} do
			req[key] = value
		end
		return req
	end

	local function addPerson(world, name, position)
		local player = world.addPlayer(name)
		local model = world.addHuman(player, { faction = "Civilian", position = position })
		return player, model
	end

	local function has(list, value)
		return table.find(list, value) ~= nil
	end

	-- Ended 는 FireSeq 때문에 발사자 사본이 따로 나갈 수 있다 → 투사체(Id)마다 수신자를 합쳐 한 항목으로 본다(Payload.FireSeq = 발사자 사본의 값).
	local function endedMerged(world)
		local merged, byId = {}, {}
		for _, send in world.endedSends() do
			local entry = byId[send.Payload.Id]
			if entry == nil then
				entry = { Recipients = {}, Payload = table.clone(send.Payload), Time = send.Time }
				entry.Payload.FireSeq = nil
				byId[send.Payload.Id] = entry
				table.insert(merged, entry)
			end
			for _, player in send.Recipients do
				table.insert(entry.Recipients, player)
			end
			if send.Payload.FireSeq ~= nil then
				entry.Payload.FireSeq = send.Payload.FireSeq
			end
		end
		return merged
	end

	t.describe("Projectile.Ended 수신자", function()
		t.test(
			"Spawned 를 받은 사람 + 폭발 지점 EndRadius 안(나중에 온 사람) + 발사자 본인, 중복 없음",
			function()
				local world = newWorld()
				local shooter = addPerson(world, "Shooter", Vector3.new(0, 5, 800)) -- 멀리 있어도 발사자는 받는다
				local seen = addPerson(world, "Seen", Vector3.new(30, 5, 0)) -- Spawned 받음
				local middle = addPerson(world, "Middle", Vector3.new(60, 5, -150)) -- Spawned 받음(폭발 지점에서 160)
				local latecomer, lateModel = addPerson(world, "Late", Vector3.new(2000, 5, 2000)) -- Spawned 못 받음
				local bystander = addPerson(world, "Bystander", Vector3.new(-2000, 5, -2000))
				world.Projectile.spawn(request({ Attacker = shooter, FireSeq = 7 }))
				local spawned = world.spawnedSends()[1].Recipients
				expect(has(spawned, seen)).toBe(true)
				expect(has(spawned, middle)).toBe(true)
				expect(has(spawned, latecomer)).toBe(false)
				world.stepFrames(30, 1 / 30)
				world.moveCharacter(lateModel, Vector3.new(30, 5, -300)) -- 폭발 지점 근처로 이동
				world.stepFrames(70, 1 / 30)
				local sends = endedMerged(world)
				expect(#sends).toBe(1)
				local recipients = sends[1].Recipients

				expect(#recipients).toBe(4)
				for _, player in { shooter, seen, middle, latecomer } do
					expect(has(recipients, player)).toBe(true)
				end
				expect(has(recipients, bystander)).toBe(false)
				-- Spawned 가 먼저, Ended 가 나중
				expect(sends[1].Time).toBeGreaterThan(world.spawnedSends()[1].Time)
			end
		)

		t.test("페이로드: Id·폭발 위치·반경·무기 ID·FireSeq(서버가 정한 값)", function()
			local world = newWorld()
			local shooter = addPerson(world, "Shooter", Vector3.new(0, 5, 10))
			world.Projectile.spawn(request({ Attacker = shooter, FireSeq = 42, WeaponId = "VWpn_Missile_T1" }))
			world.stepFrames(100, 1 / 30)
			local payload = endedMerged(world)[1].Payload
			expect(payload.Id).toBe(1)
			expect(payload.Position.X).toBeNear(0, 1e-6)
			expect(payload.Position.Y).toBeNear(5, 1e-6)
			expect(payload.Position.Z).toBeNear(-300, 1e-6)
			expect(payload.Radius).toBe(8)
			expect(payload.WeaponId).toBe("VWpn_Missile_T1")
			expect(payload.FireSeq).toBe(42)
		end)

		t.test(
			"FireSeq 는 발사자 본인에게 가는 사본에만 들어 있다(다른 사람 사본은 nil)",
			function()
				local world = newWorld()
				local shooter = addPerson(world, "Shooter", Vector3.new(0, 5, 10))
				local watcher = addPerson(world, "Watcher", Vector3.new(30, 5, 0))
				world.Projectile.spawn(request({ Attacker = shooter, FireSeq = 9 }))
				world.stepFrames(100, 1 / 30)
				local sends = world.endedSends()
				expect(#sends).toBe(2)
				for _, send in sends do
					if has(send.Recipients, shooter) then
						expect(#send.Recipients).toBe(1)
						expect(send.Payload.FireSeq).toBe(9)
					else
						expect(has(send.Recipients, watcher)).toBe(true)
						expect(send.Payload.FireSeq).toBeNil()
					end
				end
			end
		)

		t.test("FireSeq 가 없는 투사체(서버 포탑 등)는 nil 이다", function()
			local world = newWorld()
			local watcher = addPerson(world, "Watcher", Vector3.new(30, 5, 0))
			world.Projectile.spawn(request({ AttackerFaction = "Military" }))
			world.stepFrames(100, 1 / 30)
			local sends = endedMerged(world)
			expect(#sends).toBe(1)
			expect(sends[1].Payload.FireSeq).toBeNil()
			expect(has(sends[1].Recipients, watcher)).toBe(true)
		end)

		t.test("벽에 맞으면 맞은 자리가 Ended 위치이고 폭발 주변 사람이 받는다", function()
			local world = newWorld()
			local shooter = addPerson(world, "Shooter", Vector3.new(0, 5, 900))
			world.addPart(Vector3.new(0, 5, -50), Vector3.new(20, 20, 2), "Wall") -- 앞 면 z = -49
			local near = addPerson(world, "Near", Vector3.new(0, 5, -80))
			world.Projectile.spawn(request({ Attacker = shooter, FireSeq = 1 }))
			world.stepFrames(60, 1 / 30)
			local send = endedMerged(world)[1]
			expect(send.Payload.Position.Z).toBeNear(-49, 1e-6)
			expect(has(send.Recipients, near)).toBe(true)
			expect(has(send.Recipients, shooter)).toBe(true)
		end)

		t.test("나간 사람은 받지 않는다", function()
			local world = newWorld()
			local shooter = addPerson(world, "Shooter", Vector3.new(0, 5, 10))
			local leaver = addPerson(world, "Leaver", Vector3.new(30, 5, 0))
			world.Projectile.spawn(request({ Attacker = shooter }))
			expect(has(world.spawnedSends()[1].Recipients, leaver)).toBe(true)
			world.removePlayer(leaver)
			world.stepFrames(100, 1 / 30)
			local recipients = endedMerged(world)[1].Recipients
			expect(has(recipients, leaver)).toBe(false)
			expect(has(recipients, shooter)).toBe(true)
		end)

		t.test(
			"받을 사람이 없으면 Ended 를 보내지 않는다(발사자 없음·주변에 아무도 없음)",
			function()
				local world = newWorld()
				addPerson(world, "Far", Vector3.new(5000, 5, 5000))
				world.Projectile.spawn(request({ AttackerFaction = "Military" }))
				world.stepFrames(100, 1 / 30)
				expect(world.Projectile.getCounters().Exploded).toBe(1)
				expect(#endedMerged(world)).toBe(0)
			end
		)

		t.test("폭발 한 번에 Ended 는 한 번이다", function()
			local world = newWorld(false)
			local shooter = addPerson(world, "Shooter", Vector3.new(0, 5, 10))
			world.Projectile.spawn(request({ Attacker = shooter }))
			world.Projectile.spawn(request({ Attacker = shooter, Origin = Vector3.new(0, 5, 5) }))
			world.stepFrames(100, 1 / 30)
			expect(#endedMerged(world)).toBe(2)
			world.stepFrames(10, 1 / 30)
			expect(#endedMerged(world)).toBe(2)
		end)
	end)
end
