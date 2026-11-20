--!nonstrict
-- D-395 AircraftWarningService(항공기 미사일 접근 경고, 서버) 시뮬레이션 스펙: 실제 AircraftWarningService·ProjectileService·VehicleService·FlareService 소스를 가짜 세계에서 실행한다.
-- 사용자 요청(2026-11-21, 4단계): 미사일 접근 경고는 조종석 본인에게만 보이고 들린다. 서버는 이미 있는 데이터(ProjectileService.getChasers = 기체를 쫓는 유도탄)만 읽어 그 운전자에게만 알린다.
-- 확인하는 것: 켜짐/꺼짐·반경·개수 변화·다시 알림 간격·운전자 본인에게만(승객·걷는 사람·다른 조종사에게는 안 감)·하차/파괴/퇴장 시 해제·지상 차량은 대상 아님·플레어로 속이면 해제·
--   탑승자 캐릭터를 겨눈 추적탄·Enabled 끄기·클라이언트→서버 입력이 없음.
-- 확인하지 못하는 것: 실제 엔진의 미사일 비행·네트워크 전달 → PROGRESS.md 의 사용자 직접 확인 목록. 지금 게임에는 기체를 쫓는 유도 미사일이 없어(군 유도 미사일은 괴수만 쫓는다) 시험은 직접 만든 추적탄을 쓴다.
local ServiceWorld = require("../../support/ServiceWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local WarningConfig = t.load("shared/Config/AircraftWarning")

	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"FlareService",
		"AircraftWarningService",
	}
	local FIGHTER, HELI, TANK = "Mil_Fighter_T1", "Mil_Heli_T1", "Mil_Tank_T1"
	local REMOTE = Names.Remote.AircraftWarningMissile
	local AIR_MISSILE = "VWpn_AirMissile_T1"
	local START = Vector3.new(0, 120, 0)

	local function newWorld(patchWarning, patchFlare)
		local world = ServiceWorld.new({
			services = SERVICES,
			aircraft = true,
			config = {
				AircraftWarning = function(section)
					for key, value in patchWarning or {} do
						section[key] = value
					end
				end,
				Flare = function(section)
					for key, value in patchFlare or {} do
						section[key] = value
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Warning = world.Services.AircraftWarningService
		world.Projectile = world.Services.ProjectileService
		world.Vehicles = world.Services.VehicleService
		world.Flare = world.Services.FlareService
		return world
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

	-- 기체를 쫓는 유도탄 한 발(느리게 날아 시험 동안 오래 남는다)
	local function chaser(world, target, o)
		o = o or {}
		local id, code = world.Projectile.spawn({
			AttackerFaction = "Monster",
			OwnerKey = o.owner or "Chaser",
			WeaponId = o.weapon or AIR_MISSILE,
			Kind = "Heavy",
			Origin = o.origin or Vector3.new(0, 120, -600),
			Velocity = o.velocity or Vector3.new(0, 0, 4),
			Gravity = 0,
			Lifetime = 19,
			MaxRange = 5000,
			Explosion = { Radius = 14, FullRadius = 4, EdgeRatio = 0.25, Damage = 2000 },
			HomingTarget = target,
			HomingTurnRate = 105,
		})
		expect(code).toBe("Ok")
		return id
	end

	local function sends(world)
		return world.fireClientLog(REMOTE)
	end

	local function lastPayload(world)
		local list = sends(world)
		return list[#list].Args[1]
	end

	local function scan(world)
		world.step(WarningConfig.Missile.ScanInterval + 0.02)
	end

	t.describe("미사일 접근 경고: 조종사 본인에게만", function()
		t.test(
			"쫓는 미사일이 없으면 아무것도 보내지 않는다(조종사 목록에는 들어 있다)",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				world.step(2)
				expect(#sends(world)).toBe(0)
				expect(world.Warning.getPilots()[driven.Player]).toBe(driven.Vehicle)
			end
		)

		t.test(
			"기체를 쫓는 유도탄이 반경 안에 생기면 그 운전자에게만 개수·가장 가까운 거리를 보낸다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				-- 같은 세계의 다른 사람들: 걷는 군인, 다른 항공기 조종사
				local walker =
					world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(30, 4, 0) })
				local other = aircraft(world, { position = Vector3.new(500, 120, 0) })
				chaser(world, driven.Vehicle)
				scan(world)
				local list = sends(world)
				expect(#list).toBe(1)
				expect(#list[1].Recipients).toBe(1)
				expect(list[1].Recipients[1]).toBe(driven.Player) -- 본인에게만
				local payload = list[1].Args[1]
				expect(payload.Count).toBe(1)
				expect(payload.Nearest).toBeNear(600, 5)
				expect(payload.ServerTime).toBeNear(world.serverTime, 1)
				-- 걷는 사람·다른 조종사에게는 한 번도 가지 않는다
				for _, entry in list do
					for _, player in entry.Recipients do
						expect(player ~= walker.Player).toBe(true)
						expect(player ~= other.Player).toBe(true)
					end
				end
				expect(world.Warning.getCounters().Sent).toBe(1)
			end
		)

		t.test("반경 밖의 추적탄은 알리지 않고, 반경 안으로 들어오면 알린다", function()
			local world = newWorld()
			local driven = aircraft(world)
			local radius = WarningConfig.Missile.Radius
			chaser(world, driven.Vehicle, { origin = Vector3.new(0, 120, -(radius + 300)) })
			scan(world)
			expect(#sends(world)).toBe(0)
			chaser(world, driven.Vehicle, { origin = Vector3.new(0, 120, -(radius - 300)), owner = "Second" })
			scan(world)
			expect(#sends(world)).toBe(1)
			expect(lastPayload(world).Count).toBe(1) -- 반경 밖 한 발은 세지 않는다
		end)

		t.test(
			"개수가 바뀌면 다시 보내고, 같은 상태에서는 ResendSeconds 마다만 다시 보낸다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				chaser(world, driven.Vehicle)
				scan(world)
				expect(#sends(world)).toBe(1)
				-- 켜진 채 ResendSeconds 안: 더 보내지 않는다
				world.step(WarningConfig.Missile.ResendSeconds - 0.4)
				expect(#sends(world)).toBe(1)
				-- ResendSeconds 가 지나면 한 번 다시
				world.step(0.6)
				expect(#sends(world)).toBe(2)
				expect(lastPayload(world).Count).toBe(1)
				-- 두 발째: 바로 보낸다
				chaser(world, driven.Vehicle, { owner = "Second" })
				scan(world)
				expect(#sends(world)).toBe(3)
				expect(lastPayload(world).Count).toBe(2)
			end
		)

		t.test(
			"승객(헬기 승객석)과 다른 플레이어는 받지 않고, 헬기 조종사는 받는다",
			function()
				local world = newWorld()
				local driven = aircraft(world, { vehicle = HELI })
				local passenger =
					world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
				chaser(world, driven.Vehicle)
				scan(world)
				local list = sends(world)
				expect(#list).toBe(1)
				expect(list[1].Recipients[1]).toBe(driven.Player)
				for _, entry in list do
					for _, player in entry.Recipients do
						expect(player ~= passenger.Player).toBe(true)
					end
				end
				expect(world.Warning.getPilots()[passenger.Player]).toBeNil()
			end
		)

		t.test("조종사 캐릭터를 겨눈 추적탄도 센다(기체와 탑승자는 같은 일이다)", function()
			local world = newWorld()
			local driven = aircraft(world)
			chaser(world, driven.Model)
			scan(world)
			expect(#sends(world)).toBe(1)
			expect(lastPayload(world).Count).toBe(1)
		end)

		t.test("다른 기체를 쫓는 추적탄은 이 조종사에게 알리지 않는다", function()
			local world = newWorld()
			local first = aircraft(world)
			local second = aircraft(world, { position = Vector3.new(500, 120, 0) })
			chaser(world, second.Vehicle, { origin = Vector3.new(500, 120, -600) })
			scan(world)
			local list = sends(world)
			expect(#list).toBe(1)
			expect(list[1].Recipients[1]).toBe(second.Player)
			expect(list[1].Recipients[1] ~= first.Player).toBe(true)
		end)
	end)

	t.describe("해제: 하차·파괴·플레어·미사일 소멸", function()
		t.test(
			"하차하면 해제(Count 0)를 보내고 조종사 목록에서 빠지며 그 뒤로는 보내지 않는다",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				chaser(world, driven.Vehicle)
				scan(world)
				expect(#sends(world)).toBe(1)
				expect(world.Vehicles.eject(driven.Player, "Test")).toBe(true)
				expect(world.Warning.getPilots()[driven.Player]).toBeNil()
				local list = sends(world)
				expect(#list).toBe(2)
				expect(list[2].Recipients[1]).toBe(driven.Player)
				expect(list[2].Args[1].Count).toBe(0)
				world.step(5)
				expect(#sends(world)).toBe(2)
				expect(world.Warning.getCounters().Cleared).toBe(1)
			end
		)

		t.test("경고가 켜져 있지 않았다면 하차해도 아무것도 보내지 않는다", function()
			local world = newWorld()
			local driven = aircraft(world)
			world.step(1)
			world.Vehicles.eject(driven.Player, "Test")
			expect(#sends(world)).toBe(0)
		end)

		t.test("기체가 파괴되면 해제를 보내고 더는 보내지 않는다", function()
			local world = newWorld()
			local driven = aircraft(world)
			chaser(world, driven.Vehicle)
			scan(world)
			expect(#sends(world)).toBe(1)
			world.Vehicles.damage(driven.Vehicle, 99999, { Source = "Test" })
			world.step(1)
			local list = sends(world)
			expect(list[#list].Args[1].Count).toBe(0)
			local before = #list
			world.step(5)
			expect(#sends(world)).toBe(before)
		end)

		t.test("플레어가 추적을 끊으면(확률 1) 다음 확인에서 해제를 보낸다", function()
			local world = newWorld(nil, { Effect = { Radius = 1500, BreakChance = 1, DecoyDrop = 30 } })
			world.Flare.setRandom(function()
				return 0
			end)
			local driven = aircraft(world)
			chaser(world, driven.Vehicle)
			scan(world)
			expect(#sends(world)).toBe(1)
			world.fireEvent(driven.Player, Names.Remote.FlareLaunch)
			expect(world.Flare.getCounters().Broken).toBe(1)
			scan(world)
			local list = sends(world)
			expect(#list).toBe(2)
			expect(list[2].Args[1].Count).toBe(0)
			expect(list[2].Recipients[1]).toBe(driven.Player)
		end)

		t.test("미사일이 사라지면(수명 끝) 해제를 보낸다", function()
			local world = newWorld()
			local driven = aircraft(world)
			local id = world.Projectile.spawn({
				AttackerFaction = "Monster",
				OwnerKey = "Short",
				WeaponId = AIR_MISSILE,
				Kind = "Heavy",
				Origin = Vector3.new(0, 120, -600),
				Velocity = Vector3.new(0, 0, 4),
				Gravity = 0,
				Lifetime = 3,
				MaxRange = 5000,
				Explosion = { Radius = 14, FullRadius = 4, EdgeRatio = 0.25, Damage = 10 },
				HomingTarget = driven.Vehicle,
				HomingTurnRate = 105,
			})
			expect(id ~= nil).toBe(true)
			scan(world)
			expect(#sends(world)).toBe(1)
			world.step(12) -- 수명이 끝나 폭발하면 getChasers 에서 빠진다(느린 탄이라 수 초 걸린다)
			local list = sends(world)
			expect(list[#list].Args[1].Count).toBe(0)
		end)
	end)

	t.describe("대상 밖·설정·입력", function()
		t.test(
			"지상 차량(전차) 운전자는 조종사가 아니다: 목록에도 없고 아무것도 받지 않는다",
			function()
				local world = newWorld()
				local driven = world.addDrivenVehicle({ VehicleId = TANK, Position = Vector3.new(0, 22, 0) })
				chaser(world, driven.Vehicle, { origin = Vector3.new(0, 22, -600) })
				scan(world)
				expect(#sends(world)).toBe(0)
				expect(world.Warning.getPilots()[driven.Player]).toBeNil()
			end
		)

		t.test("Enabled 를 끄면 아무도 받지 않는다", function()
			local world = newWorld({ Enabled = false })
			local driven = aircraft(world)
			chaser(world, driven.Vehicle)
			world.step(3)
			expect(#sends(world)).toBe(0)
		end)

		t.test(
			"클라이언트가 이 리모트를 서버로 보내도 아무 일도 없다(클라이언트→서버 입력이 없다)",
			function()
				local world = newWorld()
				local driven = aircraft(world)
				world.fireEvent(driven.Player, REMOTE, { Count = 5, Nearest = 10, ServerTime = 1 })
				world.fireEvent(driven.Player, REMOTE)
				world.step(2)
				expect(#sends(world)).toBe(0)
				expect(world.Warning.getCounters().Sent).toBe(0)
			end
		)

		t.test(
			"민간 진영 조종사도 조종사이므로 경고를 받는다(진영 검사 없음: 조종 중인 사람에게 보인다)",
			function()
				local world = newWorld()
				local driven = aircraft(world, { faction = "Civilian" })
				chaser(world, driven.Vehicle)
				scan(world)
				expect(#sends(world)).toBe(1)
				expect(sends(world)[1].Recipients[1]).toBe(driven.Player)
			end
		)

		t.test("Init 을 다시 불러도 조종사 목록·연결이 겹치지 않는다", function()
			local world = newWorld()
			local driven = aircraft(world)
			chaser(world, driven.Vehicle)
			scan(world)
			expect(#sends(world)).toBe(1)
			expect(world.init()).toBeNil()
			expect(next(world.Warning.getPilots())).toBeNil() -- 다시 시작하면 비어 있다
			world.step(3)
			expect(#sends(world)).toBe(1)
		end)
	end)
end
