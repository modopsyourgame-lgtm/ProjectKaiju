--!nonstrict
-- D-394 FlareService(전투기·폭격기 플레어) 시뮬레이션 스펙: 실제 FlareService·ProjectileService·VehicleService·CombatService 소스를 가짜 세계에서 실행한다.
-- 사양(사용자 요청 2026-11-20): 키 하나(모바일 버튼)로 플레어를 쏜다. 기체당 개수·재사용 대기·남은 개수 표시. 재소환·재보급 때 채워진다. 기체를 쫓는 유도 미사일의 추적을 확률로 끊고 플레어 쪽으로 빗나가게 한다.
-- 서버가 모든 것을 정한다: 클라이언트는 인자 없이 '쏴라'만 보낸다(목표·확률·위치를 보낼 수 없다). 운전석의 살아 있는 군인 + 전투기·폭격기 + 개수 + 재사용 대기만 통과한다.
-- 확인하는 것: 성공(개수·Attribute·연출 수신자)·거절(걷는 중·승객·지상 차량·헬기·초계기·민간·사망·EMP·개수 0·재사용 대기)·인자 위조·확률 0/1·반경·탑승자 캐릭터 겨냥·탐색기 종류·난수 주입·재보급/재소환·차량 사라짐·차량 Model 추적탄.
-- 확인하지 못하는 것: 실제 엔진의 미사일 비행 감각·화면 연출 → PROGRESS.md 의 사용자 직접 확인 목록.
local ServiceWorld = require("../../support/ServiceWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local FlareConfig = t.load("shared/Config/Flare")

	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"FlareService",
	}
	local FIGHTER, BOMBER, HELI = "Mil_Fighter_T1", "Mil_Bomber_T1", "Mil_Heli_T1"
	local LAUNCH = Names.Remote.FlareLaunch
	local LAUNCHED = Names.Remote.FlareLaunched
	local AIR_MISSILE = "VWpn_AirMissile_T1"
	local DT = 1 / 60
	local START = Vector3.new(0, 120, 0)

	-- 설정 패치: 확률·반경·탐색기 종류 같은 Config.Flare 의 일부를 시험별로 고친다(얼리지 않은 새 사본)
	local function newWorld(patchFlare)
		local world = ServiceWorld.new({
			services = SERVICES,
			aircraft = true,
			config = {
				Flare = function(section)
					section.Cooldown = 1.5
					for key, value in patchFlare or {} do
						section[key] = value
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Flare = world.Services.FlareService
		world.Projectile = world.Services.ProjectileService
		world.Vehicles = world.Services.VehicleService
		world.exploded = {}
		world.Projectile.Exploded:Connect(function(_attacker, position, _radius, _kind, weaponId)
			table.insert(world.exploded, { position = position, weaponId = weaponId })
		end)
		return world
	end

	local function effect(extra)
		local patch = table.clone(FlareConfig.Effect)
		for key, value in extra or {} do
			patch[key] = value
		end
		return patch
	end

	local function aircraft(world, o)
		o = o or {}
		local driven = world.addAircraft({
			VehicleId = o.vehicle or FIGHTER,
			Position = o.position or START,
			Faction = o.faction,
		})
		expect(driven.Seated).toBe(true)
		return driven
	end

	local function launch(world, driven)
		world.fireEvent(driven.Player, LAUNCH)
	end

	local function rejected(world, code)
		return world.Flare.getCounters().Rejected[code] or 0
	end

	local function launches(world)
		return world.Flare.getCounters().Launches
	end

	local function count(driven)
		return driven.Vehicle:GetAttribute(Names.Attr.FlareCount)
	end

	local function near(vector, x, y, z, tolerance)
		expect(vector.X).toBeNear(x, tolerance or 1e-6)
		expect(vector.Y).toBeNear(y, tolerance or 1e-6)
		expect(vector.Z).toBeNear(z, tolerance or 1e-6)
	end

	-- 기체를 쫓는 유도탄 한 발(요청 모양은 공대공 미사일과 같다)
	local function chaser(world, target, o)
		o = o or {}
		local id, code = world.Projectile.spawn({
			AttackerFaction = "Monster",
			OwnerKey = o.owner or "Chaser",
			WeaponId = o.weapon or AIR_MISSILE,
			Kind = "Heavy",
			Origin = o.origin or Vector3.new(0, 120, -600),
			Velocity = o.velocity or Vector3.new(0, 0, 300),
			Gravity = 0,
			Lifetime = 17,
			MaxRange = 4400,
			Explosion = { Radius = 14, FullRadius = 4, EdgeRatio = 0.25, Damage = 2000 },
			HomingTarget = target,
			HomingTurnRate = 105,
		})
		expect(code).toBe("Ok")
		return id
	end

	local function chasing(world, driven)
		return world.Projectile.getChasers({ driven.Vehicle })
	end

	t.describe("성공: 개수·재사용 대기·표시용 Attribute·연출", function()
		t.test(
			"운전자가 쏘면 개수 -1, 재사용 시각이 Attribute 로 알려지고 연출이 본인에게 간다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				local max = FlareConfig.Counts[FIGHTER]
				-- 운전자가 앉는 순간 개수가 정해져 화면이 쏘기 전부터 남은 개수를 본다
				expect(count(driven)).toBe(max)
				expect(driven.Vehicle:GetAttribute(Names.Attr.FlareReadyAt)).toBe(0)
				local before = world.serverTime
				launch(world, driven)
				expect(count(driven)).toBe(max - 1)
				expect(driven.Vehicle:GetAttribute(Names.Attr.FlareReadyAt)).toBeNear(
					before + world.Config.Flare.Cooldown,
					1e-6
				)
				expect(launches(world)).toBe(1)
				local sends = world.fireClientLog(LAUNCHED)
				expect(#sends).toBe(1)
				expect(sends[1].Recipients[1]).toBe(driven.Player)
				local payload = sends[1].Args[1]
				near(payload.Position, START.X, START.Y, START.Z, 1e-6)
				expect(payload.ServerTime).toBeNear(before, 1e-6)
				expect(world.Flare.getState(driven.Vehicle)).toEqual({
					Count = max - 1,
					Max = max,
					ReadyAt = before + world.Config.Flare.Cooldown,
				})
			end
		)

		t.test("폭격기도 쏜다(기종별 개수)", function()
			local world = newWorld()
			local driven = aircraft(world, { vehicle = BOMBER })
			expect(count(driven)).toBe(FlareConfig.Counts[BOMBER])
			launch(world, driven)
			expect(count(driven)).toBe(FlareConfig.Counts[BOMBER] - 1)
		end)

		t.test(
			"재사용 대기 중이면 거절하고 개수는 그대로, 대기가 끝나면 다시 쏜다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				local max = FlareConfig.Counts[FIGHTER]
				launch(world, driven)
				launch(world, driven)
				expect(count(driven)).toBe(max - 1)
				expect(rejected(world, "Cooldown")).toBe(1)
				world.step(world.Config.Flare.Cooldown - 0.2)
				launch(world, driven)
				expect(count(driven)).toBe(max - 1)
				expect(rejected(world, "Cooldown")).toBe(2)
				world.step(0.25)
				launch(world, driven)
				expect(count(driven)).toBe(max - 2)
				expect(launches(world)).toBe(2)
			end
		)

		t.test("개수만큼 쏘면 정확히 그만큼 성공하고 그 뒤는 Empty 로 거절한다", function()
			local world = newWorld()
			local driven = aircraft(world)
			local max = FlareConfig.Counts[FIGHTER]
			for _ = 1, max + 2 do
				launch(world, driven)
				world.step(world.Config.Flare.Cooldown + 0.01)
			end
			expect(launches(world)).toBe(max)
			expect(count(driven)).toBe(0)
			expect(rejected(world, "Empty")).toBe(2)
			expect(#world.fireClientLog(LAUNCHED)).toBe(max)
		end)

		t.test(
			"연출은 기체 주변 Fx.Radius 안 플레이어와 본인만 받는다(먼 사람은 못 받는다)",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				local nearby = world.addTarget({
					Kind = "Character",
					Faction = "Civilian",
					Position = START + Vector3.new(FlareConfig.Fx.Radius - 5, 0, 0),
				})
				local far = world.addTarget({
					Kind = "Character",
					Faction = "Civilian",
					Position = START + Vector3.new(FlareConfig.Fx.Radius + 50, 0, 0),
				})
				launch(world, driven)
				local sends = world.fireClientLog(LAUNCHED)
				expect(#sends).toBe(1)
				local got = {}
				for _, player in sends[1].Recipients do
					got[player] = true
				end
				expect(got[driven.Player]).toBe(true)
				expect(got[nearby.Player]).toBe(true)
				expect(got[far.Player]).toBeNil()
			end
		)
	end)

	t.describe("거절: 운전석의 살아 있는 군인 + 전투기·폭격기만", function()
		t.test("걷는 중(좌석 없음)이면 거절한다", function()
			local world = newWorld()
			local human = world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(0, 4, 0) })
			world.fireEvent(human.Player, LAUNCH)
			expect(launches(world)).toBe(0)
			expect(rejected(world, "NotDriver")).toBe(1)
		end)

		t.test("승객석 탑승자는 쏠 수 없다(개수는 그대로)", function()
			local world = newWorld()
			-- 전투기·폭격기 기본 기체에는 승객석이 없어 승객석이 있는 헬기에서 확인한다(운전석 역할 검사가 기종 검사보다 앞선다)
			local driven = aircraft(world, { vehicle = HELI })
			local passenger =
				world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
			world.fireEvent(passenger.Player, LAUNCH)
			expect(launches(world)).toBe(0)
			expect(rejected(world, "NotDriver")).toBe(1)
		end)

		t.test("전차(지상 차량)·헬기는 대상 기종이 아니다", function()
			local world = newWorld()
			local tank = world.addDrivenVehicle({ VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, 22, 0) })
			world.fireEvent(tank.Player, LAUNCH)
			local heli = aircraft(world, { vehicle = HELI, position = Vector3.new(300, 120, 0) })
			launch(world, heli)
			expect(launches(world)).toBe(0)
			expect(rejected(world, "Unsupported")).toBe(2)
			expect(heli.Vehicle:GetAttribute(Names.Attr.FlareCount)).toBeNil()
			expect(tank.Vehicle:GetAttribute(Names.Attr.FlareCount)).toBeNil()
			expect(#world.fireClientLog(LAUNCHED)).toBe(0)
		end)

		t.test("초계기(Mil_PatrolPlane_T1)는 대상이 아니다", function()
			local world = newWorld()
			local patrol = aircraft(world, { vehicle = "Mil_PatrolPlane_T1" })
			launch(world, patrol)
			expect(launches(world)).toBe(0)
			expect(rejected(world, "Unsupported")).toBe(1)
		end)

		t.test("군 진영이 아니면(민간 운전자) 거절한다", function()
			local world = newWorld()
			local driven = aircraft(world, { faction = "Civilian" })
			launch(world, driven)
			expect(launches(world)).toBe(0)
			expect(rejected(world, "WrongFaction")).toBe(1)
		end)

		t.test("죽은 운전자·파괴된 기체는 쏘지 못한다", function()
			local world = newWorld()
			local dead = aircraft(world)
			dead.Humanoid.Health = 0
			launch(world, dead)
			expect(launches(world)).toBe(0)
			expect(rejected(world, "NotAlive") + rejected(world, "NotDriver")).toBe(1)
			local wrecked = aircraft(world, { position = Vector3.new(400, 120, 0) })
			world.Vehicles.damage(wrecked.Vehicle, 99999, { Source = "Test" })
			launch(world, wrecked)
			expect(launches(world)).toBe(0)
		end)

		t.test("괴수 EMP 로 멈춘 기체는 쏘지 못한다", function()
			local world = newWorld()
			local driven = aircraft(world)
			driven.Vehicle:SetAttribute(Names.Attr.KaijuEmpUntil, world.serverTime + 30)
			launch(world, driven)
			expect(launches(world)).toBe(0)
			expect(rejected(world, "Disabled")).toBe(1)
			expect(count(driven)).toBe(FlareConfig.Counts[FIGHTER])
		end)

		t.test("Enabled 를 끄면 아무도 쏘지 못한다", function()
			local world = newWorld({ Enabled = false })
			local driven = aircraft(world)
			launch(world, driven)
			expect(launches(world)).toBe(0)
		end)

		t.test(
			"클라이언트가 인자(목표·확률·위치)를 끼워 보내면 호출 전체를 버린다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				world.fireEvent(driven.Player, LAUNCH, Vector3.new(1, 2, 3))
				world.fireEvent(driven.Player, LAUNCH, driven.Vehicle)
				world.fireEvent(driven.Player, LAUNCH, { Chance = 1 })
				expect(launches(world)).toBe(0)
				expect(count(driven)).toBe(FlareConfig.Counts[FIGHTER])
				world.step(2) -- 호출 제한 버킷이 다시 찬다
				launch(world, driven)
				expect(launches(world)).toBe(1)
			end
		)

		t.test(
			"호출 제한: 짧은 시간에 몰아 보내도 서버가 막는다(Burst 이상은 버린다)",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				local burst = world.Config.Net.RateLimitOverrides["Flare.Launch"].Burst
				for _ = 1, burst + 6 do
					launch(world, driven)
				end
				expect(launches(world)).toBe(1) -- 어차피 재사용 대기가 먼저 막는다
				expect(rejected(world, "Cooldown")).toBeLessThanOrEqual(burst)
			end
		)
	end)

	t.describe("효과: 쫓는 미사일의 추적을 확률로 끊는다", function()
		t.test(
			"확률 1: 반경 안에서 기체를 쫓던 미사일은 추적이 끊기고 플레어 지점으로 날아가 거기서 터진다",
			function()
				local world = newWorld({ Effect = effect({ BreakChance = 1 }) })
				local driven = aircraft(world)
				chaser(world, driven.Vehicle)
				expect(#chasing(world, driven)).toBe(1)
				launch(world, driven)
				expect(#chasing(world, driven)).toBe(0) -- Guidance.Target 이 비었다
				local counters = world.Flare.getCounters()
				expect(counters.Rolled).toBe(1)
				expect(counters.Broken).toBe(1)
				-- 기체가 멀리 달아나도 속은 미사일은 플레어 지점(쏜 자리 아래 DecoyDrop)으로 간다
				world.moveVehicle(driven.Vehicle, Vector3.new(1500, 120, 0))
				world.stepFrames(160, DT)
				expect(#world.exploded).toBe(1)
				near(world.exploded[1].position, 0, START.Y - FlareConfig.Effect.DecoyDrop, 0, 0.5)
			end
		)

		t.test(
			"확률 0: 미사일은 계속 기체를 쫓는다(옆으로 달아난 기체를 향해 휜다)",
			function()
				local world = newWorld({ Effect = effect({ BreakChance = 0 }) })
				local driven = aircraft(world)
				chaser(world, driven.Vehicle)
				launch(world, driven)
				expect(launches(world)).toBe(1)
				expect(#chasing(world, driven)).toBe(1)
				world.moveVehicle(driven.Vehicle, Vector3.new(900, 120, -300))
				world.stepFrames(40, DT)
				local list = chasing(world, driven)
				expect(#list).toBe(1)
				expect(list[1].Position.X).toBeGreaterThan(20) -- 달아난 쪽(+x)으로 휘었다
				expect(#world.exploded).toBe(0)
				expect(world.Flare.getCounters().Broken).toBe(0)
				expect(world.Flare.getCounters().Kept).toBe(1)
			end
		)

		t.test(
			"속지 않은 미사일과 속은 미사일은 서로 다른 곳으로 간다(굴림은 미사일마다 한 번)",
			function()
				local world = newWorld({ Effect = effect({ BreakChance = 0.5 }) })
				world.Flare.setRandom((function()
					local values = { 0.2, 0.8 }
					local index = 0
					return function()
						index += 1
						return values[index]
					end
				end)())
				local driven = aircraft(world)
				local fooled = chaser(world, driven.Vehicle, { owner = "A" })
				local kept = chaser(world, driven.Vehicle, { owner = "B", origin = Vector3.new(0, 120, -700) })
				expect(fooled).never.toBe(kept)
				launch(world, driven)
				local left = chasing(world, driven)
				expect(#left).toBe(1)
				expect(left[1].Id).toBe(kept) -- 첫 굴림 0.2 < 0.5 → 먼저 만든 미사일만 끊긴다
				expect(world.Flare.getCounters().Broken).toBe(1)
				expect(world.Flare.getCounters().Kept).toBe(1)
			end
		)

		t.test("반경 밖 미사일은 굴리지도 않고 계속 쫓는다", function()
			local world = newWorld({ Effect = effect({ BreakChance = 1, Radius = 400 }) })
			local driven = aircraft(world)
			chaser(world, driven.Vehicle, { origin = Vector3.new(0, 120, -401) })
			chaser(world, driven.Vehicle, { owner = "B", origin = Vector3.new(0, 120, -399) })
			launch(world, driven)
			local left = chasing(world, driven)
			expect(#left).toBe(1)
			expect(left[1].Position.Z).toBeLessThan(-400)
			expect(world.Flare.getCounters().Rolled).toBe(1)
		end)

		t.test(
			"다른 기체나 다른 대상을 쫓는 미사일, 무유도 투사체는 건드리지 않는다",
			function()
				local world = newWorld({ Effect = effect({ BreakChance = 1 }) })
				local mine = aircraft(world)
				local other = aircraft(world, { position = Vector3.new(500, 120, 0) })
				chaser(world, other.Vehicle, { origin = Vector3.new(500, 120, -600) })
				world.Projectile.spawn({
					AttackerFaction = "Monster",
					OwnerKey = "Dumb",
					WeaponId = "VWpn_TankCannon_T1",
					Kind = "Heavy",
					Origin = Vector3.new(0, 120, -300),
					Velocity = Vector3.new(0, 0, 100),
					Gravity = 0,
					Lifetime = 10,
					MaxRange = 2000,
					Explosion = { Radius = 4, FullRadius = 2, EdgeRatio = 0.25, Damage = 500 },
				})
				launch(world, mine)
				expect(#chasing(world, other)).toBe(1)
				expect(world.Flare.getCounters().Rolled).toBe(0)
			end
		)

		t.test("조종사 캐릭터를 겨눈 추적탄도 같은 기체의 일이라 끊긴다", function()
			local world = newWorld({ Effect = effect({ BreakChance = 1 }) })
			local driven = aircraft(world)
			chaser(world, driven.Model)
			expect(#world.Projectile.getChasers({ driven.Model })).toBe(1)
			launch(world, driven)
			expect(#world.Projectile.getChasers({ driven.Model })).toBe(0)
			expect(world.Flare.getCounters().Broken).toBe(1)
		end)

		t.test("데이터에 탐색기 종류가 없으면 모든 유도 미사일 무기가 속는다", function()
			local world = newWorld({ Effect = effect({ BreakChance = 1 }) })
			local driven = aircraft(world)
			chaser(world, driven.Vehicle, { weapon = AIR_MISSILE })
			chaser(world, driven.Vehicle, { owner = "B", weapon = "VWpn_Missile_T1" })
			chaser(world, driven.Vehicle, { owner = "C", weapon = "VWpn_ShipMissile_T1" })
			launch(world, driven)
			expect(#chasing(world, driven)).toBe(0)
			expect(world.Flare.getCounters().Broken).toBe(3)
		end)

		t.test(
			"탐색기 종류가 데이터에 적히면 적외선만 속는다(레이더 유도는 계속 쫓는다)",
			function()
				local world = newWorld({
					Effect = effect({ BreakChance = 1 }),
					SeekerKinds = { VWpn_AirMissile_T1 = "Infrared", VWpn_Missile_T1 = "Radar" },
				})
				local driven = aircraft(world)
				chaser(world, driven.Vehicle, { weapon = AIR_MISSILE })
				chaser(world, driven.Vehicle, { owner = "B", weapon = "VWpn_Missile_T1" })
				launch(world, driven)
				local left = chasing(world, driven)
				expect(#left).toBe(1)
				expect(left[1].WeaponId).toBe("VWpn_Missile_T1")
			end
		)

		t.test("플레어를 쏘지 못하면(대기·개수) 미사일은 건드리지 않는다", function()
			local world = newWorld({ Effect = effect({ BreakChance = 1 }) })
			local driven = aircraft(world)
			launch(world, driven)
			chaser(world, driven.Vehicle)
			launch(world, driven) -- 재사용 대기
			expect(#chasing(world, driven)).toBe(1)
			expect(world.Flare.getCounters().Rolled).toBe(0)
		end)

		t.test("플레어는 이미 터졌거나 끝난 미사일을 속이지 않는다", function()
			local world = newWorld({ Effect = effect({ BreakChance = 1 }) })
			local driven = aircraft(world)
			chaser(world, driven.Vehicle, { origin = Vector3.new(0, 120, -20), velocity = Vector3.new(0, 0, 400) })
			world.stepFrames(60, DT) -- 기체에 닿거나 수명이 끝난다
			launch(world, driven)
			expect(#chasing(world, driven)).toBe(0)
			expect(world.Flare.getCounters().Rolled).toBe(0)
		end)

		t.test(
			"ProjectileService.diverge 는 쫓는 중인 유도탄에만 true 이고 잘못된 지점은 거절한다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				local id = chaser(world, driven.Vehicle)
				expect(world.Projectile.diverge(id, Vector3.new(0, 0, 0 / 0))).toBe(false)
				expect(world.Projectile.diverge(99999, Vector3.new(0, 0, 0))).toBe(false)
				expect(world.Projectile.diverge(id, Vector3.new(10, 20, 30))).toBe(true)
				expect(world.Projectile.diverge(id, Vector3.new(10, 20, 30))).toBe(false) -- 이미 끊겼다
			end
		)
	end)

	t.describe("차량 Model 을 쫓는 유도탄(플레어가 의미를 갖는 경로)", function()
		t.test("살아 있는 기체의 차체 위치를 따라 휜다", function()
			local world = newWorld()
			local driven = aircraft(world)
			chaser(world, driven.Vehicle)
			world.moveVehicle(driven.Vehicle, Vector3.new(700, 120, -300))
			world.stepFrames(40, DT)
			local list = chasing(world, driven)
			expect(#list).toBe(1)
			expect(list[1].Position.X).toBeGreaterThan(20)
		end)

		t.test("기체가 파괴되면 더 따라가지 않고 직진한다", function()
			local world = newWorld()
			local driven = aircraft(world)
			chaser(world, driven.Vehicle)
			driven.Vehicle:SetAttribute(Names.Attr.VehicleHealth, 0)
			world.moveVehicle(driven.Vehicle, Vector3.new(700, 120, -300))
			world.stepFrames(40, DT)
			local list = chasing(world, driven)
			expect(#list).toBe(1)
			expect(math.abs(list[1].Position.X)).toBeLessThan(1)
		end)
	end)

	t.describe("재소환·재보급·차량 사라짐", function()
		t.test(
			"새로 소환된(새 Model) 기체는 가득 차 있고 이전 기체의 개수와 무관하다",
			function()
				local world = newWorld()
				local first = aircraft(world)
				launch(world, first)
				expect(count(first)).toBe(FlareConfig.Counts[FIGHTER] - 1)
				local second = aircraft(world, { position = Vector3.new(600, 120, 0) })
				expect(second.Vehicle).never.toBe(first.Vehicle)
				expect(count(second)).toBe(FlareConfig.Counts[FIGHTER])
				expect(count(first)).toBe(FlareConfig.Counts[FIGHTER] - 1)
			end
		)

		t.test(
			"재보급(FlareService.refill)은 개수를 가득 채우고 재사용 대기는 그대로 둔다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				launch(world, driven)
				local readyAt = driven.Vehicle:GetAttribute(Names.Attr.FlareReadyAt)
				expect(world.Flare.refill(driven.Vehicle)).toBe(true)
				expect(count(driven)).toBe(FlareConfig.Counts[FIGHTER])
				expect(driven.Vehicle:GetAttribute(Names.Attr.FlareReadyAt)).toBe(readyAt)
				launch(world, driven) -- 대기 중이라 아직 못 쏜다
				expect(launches(world)).toBe(1)
			end
		)

		t.test(
			"재보급은 대상 기종이 아니거나 차량이 아니거나 파괴된 기체에는 false",
			function()
				local world = newWorld()
				local tank = world.addDrivenVehicle({ VehicleId = "Mil_Tank_T1", Position = Vector3.new(0, 22, 0) })
				expect(world.Flare.refill(tank.Vehicle)).toBe(false)
				expect(world.Flare.refill(nil)).toBe(false)
				expect(world.Flare.refill(world.workspace)).toBe(false)
			end
		)

		t.test("차량이 사라지면(Despawn) 상태도 함께 사라진다", function()
			local world = newWorld()
			local driven = aircraft(world)
			launch(world, driven)
			expect(world.Flare.getState(driven.Vehicle)).never.toBeNil()
			world.Vehicles.despawn(driven.Vehicle, "test")
			expect(world.Flare.getState(driven.Vehicle)).toBeNil()
		end)

		t.test("운전자가 바뀌어도 개수는 차량에 남는다", function()
			local world = newWorld()
			local driven = aircraft(world)
			launch(world, driven)
			world.exitVehicle(driven.Player)
			expect(count(driven)).toBe(FlareConfig.Counts[FIGHTER] - 1)
			expect(world.Flare.getState(driven.Vehicle).Count).toBe(FlareConfig.Counts[FIGHTER] - 1)
		end)
	end)
end
