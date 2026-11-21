--!nonstrict
-- 탄도 규칙(D-397) 클라이언트 시뮬레이션: 진짜 VehicleWeaponController·순수 규칙을 ClientWorld 가짜 세계에서 실행한다.
--   직선 무기(총탄·기관포·전차포): 화면 조준점의 위아래 각도가 그대로 방향에 실린다(포탑 한계·기수 원뿔 안에서) — 중력 낙하를 메우는 고각 보정이 없다.
--   포물선 무기(미사일): 낮은 호로 고각을 더한다. 한계 경계: 한계 안쪽은 그대로, 한계 밖은 한계로 잘린다.
--   서버와 같은 식: 같은 방향이면 클라이언트가 만드는 로컬 탄의 중력·속도 방향이 서버의 spawn 요청과 같다(둘 다 Logic/BallisticRules.gravityFor 와 Config.Ballistics).
-- 확인하지 못하는 것: 실제 마우스·카메라 감각·화면 모양 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local ServiceWorld = require("../../support/ServiceWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local FIRE = Names.Remote.VehicleFire
	local EQUIP_WAIT = 1

	local function pitchOf(v)
		return math.deg(math.asin(v.Y / v.Magnitude))
	end

	local function clamp(value, low, high)
		return math.max(low, math.min(high, value))
	end

	-- 클라이언트 한 발: kind = "ground" | "air". 화면 가운데(마우스 포인터와 같은 점)가 pitchDegrees 만큼 위를 본다(지면에 안 닿는 위쪽·수평).
	-- 돌려주는 값 { Direction = Vehicle.Fire 로 보낸 방향, Local = 로컬 탄 { Origin, Velocity, Gravity }, World }
	local function clientShot(kind, vehicleId, slot, pitchDegrees, options)
		options = options or {}
		local function configure(config)
			config.VehicleDynamics.BaseTurretDegrees = 0 -- 포탑 회전 시간 없음(발사 방향 = 조준 방향)
			config.FirePreparation.Vehicles[vehicleId] = nil
			if options.config ~= nil then
				options.config(config)
			end
		end
		local world
		if kind == "air" then
			world = ClientWorld.new({
				controllers = { "ProjectileController", "VehicleWeaponController", "AircraftController" },
				aircraft = true,
				config = configure,
			})
		else
			world = ClientWorld.new({
				controllers = { "ProjectileController", "VehicleWeaponController" },
				projectile = true,
				screen = { 1280, 720 },
				config = configure,
			})
		end
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, if kind == "air" then 104 else 4, 0) })
		world.addGround(0)
		world.boot()
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = vehicleId })
		end)
		local rad = math.rad(pitchDegrees)
		local eye = if kind == "air" then Vector3.new(0, 105, 30) else Vector3.new(0, 10, 0)
		world.aimCameraAt(eye + Vector3.new(0, math.sin(rad), -math.cos(rad)) * 300, eye)
		if kind == "air" then
			world.addDrivenAircraft(vehicleId, { position = Vector3.new(0, 100, 0) })
		else
			world.addDrivenVehicle(vehicleId, { position = Vector3.new(0, 3, 0) })
		end
		if slot == 2 then
			world.input.tap("Two")
		end
		local locals = {}
		local projectileController = world.controllers.ProjectileController
		local original = projectileController.spawnLocal
		projectileController.spawnLocal = function(info)
			table.insert(locals, info)
			return original(info)
		end
		world.step(EQUIP_WAIT)
		world.mouse1Down()
		world.mouse1Up()
		local list = world.firedServer(FIRE)
		expect(list[1] ~= nil).toBe(true)
		return { Direction = list[1].args[2], Local = locals[1], World = world }
	end

	----------------------------------------------------------------------
	-- 직선 무기: 화면 조준점의 위아래 각도 그대로
	----------------------------------------------------------------------
	-- { 종류, 차량, 슬롯, 무기, 고각 하한, 고각 상한 }
	local STRAIGHT = {
		{ "ground", "Mil_Tank_T1", 1, "VWpn_TankCannon_T1", -8, 35 },
		{ "ground", "Mil_Apc_T1", 1, "VWpn_MachineGun_T1", -12, 55 },
		{ "air", "Mil_Fighter_T1", 1, "VWpn_AutoCannon_T1", -6, 6 },
		{ "air", "Mil_Heli_T1", 2, "VWpn_ChainGun_T1", -28, 8 },
	}

	t.describe("직선 무기: 화면 조준점의 위아래 각도가 방향에 그대로 실린다", function()
		for _, case in STRAIGHT do
			local kind, vehicleId, slot, weaponId, low, high = case[1], case[2], case[3], case[4], case[5], case[6]
			t.test(
				weaponId
					.. ": 한계 안은 조준 각 그대로(고각 보정 없음), 한계 밖은 한계로 잘린다",
				function()
					for _, pitch in { 0, 3, 10, 20, 30, 45, 60 } do
						local shot = clientShot(kind, vehicleId, slot, pitch)
						local sent = pitchOf(shot.Direction)
						-- 포구가 눈보다 낮거나 높아서 생기는 0.6도 안의 차이는 허용(먼 점을 겨눈다)
						expect(math.abs(sent - clamp(pitch, low, high))).toBeLessThan(0.6)
						-- 방위는 정면(화면 가운데가 정면 -Z)
						expect(math.abs(shot.Direction.X)).toBeLessThan(1e-6)
					end
				end
			)
		end

		t.test(
			"전차포는 먼 점을 겨눠도 고각 보정으로 들리지 않는다(전에는 수평 조준이 +16.9도로 들렸다)",
			function()
				local shot = clientShot("ground", "Mil_Tank_T1", 1, 0)
				expect(math.abs(pitchOf(shot.Direction))).toBeLessThan(0.6)
			end
		)

		t.test(
			"설정 중력이 남아 있어도 직선 무기는 보정 없이 곧장 겨눈다(규칙이 설정보다 우선)",
			function()
				local shot = clientShot("ground", "Mil_Tank_T1", 1, 0, {
					config = function(config)
						config.VehicleWeapons.VWpn_TankCannon_T1.Projectile.Gravity = 50
					end,
				})
				expect(math.abs(pitchOf(shot.Direction))).toBeLessThan(0.6)
			end
		)

		t.test("직선 무기의 로컬 탄은 중력 0 이다", function()
			local shot = clientShot("ground", "Mil_Apc_T1", 1, 10)
			expect(shot.Local ~= nil).toBe(true)
			expect(shot.Local.Gravity).toBe(0)
			local fighter = clientShot("air", "Mil_Fighter_T1", 1, 3)
			expect(fighter.Local.Gravity).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	-- 포물선 무기: 고각 보정(낮은 호)
	----------------------------------------------------------------------
	t.describe("포물선 무기(미사일): 낮은 호로 고각을 더한다", function()
		t.test("지상 미사일 발사차: 수평 조준이 위로 들린다(중력 보정)", function()
			local shot = clientShot("ground", "Mil_MissileLauncher_T1", 1, 0)
			expect(pitchOf(shot.Direction)).toBeGreaterThan(5)
			expect(shot.Local.Gravity).toBe(8)
		end)

		t.test(
			"공대공 미사일: 전에는 직진(중력 0)이었다 — 이제 원뿔 안에서 위로 들리고 로컬 탄 중력 8",
			function()
				local shot = clientShot("air", "Mil_Fighter_T1", 2, 0)
				expect(pitchOf(shot.Direction)).toBeGreaterThan(2)
				expect(pitchOf(shot.Direction)).toBeLessThan(10 + 1e-6)
				expect(shot.Local.Gravity).toBe(8)
			end
		)

		t.test(
			"포물선 군인데 설정 중력이 0 이면(설정 오류) 클라이언트는 곧장 겨눈다 — 그런 설정은 ballistics_rules.spec 이 잡는다",
			function()
				local shot = clientShot("ground", "Mil_MissileLauncher_T1", 1, 0, {
					config = function(config)
						config.VehicleWeapons.VWpn_Missile_T1.Projectile.Gravity = 0
					end,
				})
				expect(math.abs(pitchOf(shot.Direction))).toBeLessThan(0.6) -- 중력이 없으면 곧장
			end
		)
	end)

	----------------------------------------------------------------------
	-- 서버와 같은 식
	----------------------------------------------------------------------
	local SERVER_SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}

	-- 서버 한 발(같은 방향). 돌려주는 값 = ProjectileService.spawn 요청
	local function serverShot(kind, vehicleId, slot, direction)
		local world = ServiceWorld.new({
			services = SERVER_SERVICES,
			projectile = if kind == "ground" then true else nil,
			aircraft = kind == "air",
			config = {
				VehicleDynamics = function(section)
					section.BaseTurretDegrees = 0
				end,
				VehicleWeapons = function(section)
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end,
				FirePreparation = function(section)
					section.Vehicles[vehicleId] = nil
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		local calls = {}
		local original = world.Services.ProjectileService.spawn
		world.Services.ProjectileService.spawn = function(req)
			table.insert(calls, req)
			return original(req)
		end
		local driven
		if kind == "air" then
			driven = world.addAircraft({ VehicleId = vehicleId, Position = Vector3.new(0, 120, 0), Yaw = 0 })
		else
			driven = world.addDrivenVehicle({ VehicleId = vehicleId, Position = Vector3.new(0, 22, 0), Yaw = 0 })
		end
		world.advance(1)
		world.fireVehicle(driven.Player, slot, direction)
		expect(calls[1] ~= nil).toBe(true)
		return calls[1]
	end

	t.describe("같은 입력 → 서버와 클라이언트가 같은 탄도(중력·방향)", function()
		for _, case in
			{
				{ "ground", "Mil_Apc_T1", 1, "VWpn_MachineGun_T1", 10 },
				{ "ground", "Mil_MissileLauncher_T1", 1, "VWpn_Missile_T1", 0 },
				{ "air", "Mil_Fighter_T1", 1, "VWpn_AutoCannon_T1", 3 },
				{ "air", "Mil_Fighter_T1", 2, "VWpn_AirMissile_T1", 0 },
			}
		do
			local kind, vehicleId, slot, weaponId, pitch = case[1], case[2], case[3], case[4], case[5]
			t.test(
				weaponId
					.. ": 클라이언트 로컬 탄의 중력·방향 = 같은 방향을 받은 서버 spawn 요청",
				function()
					local client = clientShot(kind, vehicleId, slot, pitch)
					expect(client.Local ~= nil).toBe(true)
					local request = serverShot(kind, vehicleId, slot, client.Direction)
					expect(request.WeaponId).toBe(weaponId)
					expect(request.Gravity).toBe(client.Local.Gravity)
					local server = request.Velocity.Unit
					local mine = client.Local.Velocity.Unit
					expect(server.X).toBeNear(mine.X, 1e-4)
					expect(server.Y).toBeNear(mine.Y, 1e-4)
					expect(server.Z).toBeNear(mine.Z, 1e-4)
					expect(request.Velocity.Magnitude).toBeNear(client.Local.Velocity.Magnitude, 1e-6)
				end
			)
		end

		t.test(
			"궤적 계산은 같은 순수 함수다: 서버 ProjectileService 와 클라이언트 ProjectileController 가 둘 다 Logic/Projectile 을 쓴다",
			function()
				local server = t.readFile("src/server/Services/ProjectileService.luau")
				local client = t.readFile("src/client/Controllers/ProjectileController.luau")
				expect(string.find(server, 'WaitForChild("Projectile")', 1, true) ~= nil).toBe(true)
				expect(string.find(client, 'WaitForChild("Projectile")', 1, true) ~= nil).toBe(true)
				expect(string.find(server, "Projectile.advance", 1, true) ~= nil).toBe(true)
				expect(string.find(client, "Projectile.positionAt", 1, true) ~= nil).toBe(true)
			end
		)
	end)
end
