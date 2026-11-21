--!nonstrict
-- 탄도 규칙(D-397) 서버 시뮬레이션: 실제 VehicleWeaponService·ProjectileService·VehicleService 소스를 가짜 세계에서 실행한다(D-020).
--   직선(총탄·기관포·전차포): 어떤 조준 각도에서도 낙하 없음(발사 중력 0)이고 위아래 각도가 포탑 한계·기수 원뿔 안에서 그대로 반영된다. 한계 경계는 서버가 같은 한계로 자른다.
--   포물선(미사일·자주포·함포): 발사 중력 = 설정 중력(> 0). 유도 미사일은 낮은 호로 발사하고 중력으로 처지며 steer(선회 한도 그대로)가 표적으로 되돌린다.
--   서버가 위조된 방향(영벡터·NaN·길이 이상·한계 초과 각)을 자르거나 거절한다. 서버의 궤적은 클라이언트가 쓰는 같은 해석식(Logic/Projectile.positionAt)과 같다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")

	local SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}
	local DT = 1 / 60

	local function direction(yawDegrees, pitchDegrees)
		local yaw, pitch = math.rad(yawDegrees), math.rad(pitchDegrees)
		return Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch))
	end

	local function pitchOf(vector)
		return math.deg(math.asin(vector.Y / vector.Magnitude))
	end

	-- kind = "ground" | "air" | "ship". 퍼짐 0, 포탑 회전 시간 없음(각도 검사는 포탑 가동 시간과 독립적으로). opts.config = { 섹션 = 함수 }
	local function scene(kind, vehicleId, opts)
		opts = opts or {}
		local config = {
			-- 좌표 칸 → 거리를 가정한 시험이라 기준 맵 크기(10000, D-382 전 값)로 고정한다: 지도 격자 한 칸 = Size / 1000 studs 라서 15000 에서는 같은 칸이 1.5배 멀다
			Map = function(section)
				section.Size = 10000
			end,
			VehicleDynamics = function(section)
				section.BaseTurretDegrees = 0
			end,
			VehicleWeapons = function(section)
				for _, cfg in section do
					cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
				end
			end,
		}
		for name, fn in opts.config or {} do
			local previous = config[name]
			config[name] = if previous ~= nil
				then function(section)
					previous(section)
					fn(section)
				end
				else fn
		end
		local world = ServiceWorld.new({
			services = SERVICES,
			projectile = if kind == "ground" then true else nil,
			aircraft = kind == "air",
			ship = kind == "ship",
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.Weapon = world.Services.VehicleWeaponService
		world.spy = { calls = {} }
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.spy.calls, req)
			return original(req)
		end
		local driven
		if kind == "air" then
			driven = world.addAircraft({ VehicleId = vehicleId, Position = Vector3.new(0, 120, 0), Yaw = 0 })
		elseif kind == "ship" then
			driven = world.addShip({ VehicleId = vehicleId, Yaw = 0 })
		else
			driven = world.addDrivenVehicle({ VehicleId = vehicleId, Position = Vector3.new(0, 22, 0), Yaw = 0 })
		end
		expect(driven.Seated).toBe(true)
		world.advance(1) -- 장착 대기
		return world, driven
	end

	-- 발사 한 번의 spawn 요청
	local function shoot(kind, vehicleId, slot, vector, opts)
		local world, driven = scene(kind, vehicleId, opts)
		world.fireVehicle(driven.Player, slot, vector)
		return world.spy.calls[1], world, driven
	end

	local function clamp(value, low, high)
		return math.max(low, math.min(high, value))
	end

	----------------------------------------------------------------------
	-- 직선 무기
	----------------------------------------------------------------------
	-- { 차량 종류, 차량 ID, 슬롯, 무기 ID, 고각 하한, 고각 상한 }  한계 = 포탑(Mount.PitchMin/Max) 또는 기수 원뿔(축 ± 반각)
	local STRAIGHT = {
		{ "ground", "Mil_Tank_T1", 1, "VWpn_TankCannon_T1", -8, 35 },
		{ "ground", "Mil_Apc_T1", 1, "VWpn_MachineGun_T1", -12, 55 },
		{ "air", "Mil_Fighter_T1", 1, "VWpn_AutoCannon_T1", -6, 6 },
		{ "air", "Mil_Heli_T1", 2, "VWpn_ChainGun_T1", -28, 8 },
	}

	t.describe("직선 무기(총탄·기관포·전차포): 낙하 없음 + 위아래 각도 반영", function()
		for _, case in STRAIGHT do
			local kind, vehicleId, slot, weaponId, low, high = case[1], case[2], case[3], case[4], case[5], case[6]
			t.test(
				weaponId
					.. ": 어떤 조준 각도에서도 발사 중력 0 이고 고각 = 요청 각(한계 안) 또는 한계",
				function()
					for _, pitch in { -40, -20, -10, -3, 0, 3, 10, 20, 40, 70 } do
						local req = shoot(kind, vehicleId, slot, direction(0, pitch))
						expect(req ~= nil).toBe(true)
						expect(req.WeaponId).toBe(weaponId)
						expect(req.Gravity).toBe(0)
						expect(pitchOf(req.Velocity)).toBeNear(clamp(pitch, low, high), 1e-6)
						-- 방위는 그대로(정면 -Z)
						expect(req.Velocity.X).toBeNear(0, 1e-6)
						expect(req.Velocity.Z).toBeLessThan(0)
					end
				end
			)

			t.test(
				weaponId
					.. ": 한계 경계 — 한계 안쪽·한계 위는 그대로, 한계 밖은 한계로 잘린다",
				function()
					expect(pitchOf(shoot(kind, vehicleId, slot, direction(0, high)).Velocity)).toBeNear(high, 1e-6)
					expect(pitchOf(shoot(kind, vehicleId, slot, direction(0, high - 0.5)).Velocity)).toBeNear(
						high - 0.5,
						1e-6
					)
					expect(pitchOf(shoot(kind, vehicleId, slot, direction(0, high + 0.5)).Velocity)).toBeNear(
						high,
						1e-6
					)
					expect(pitchOf(shoot(kind, vehicleId, slot, direction(0, low)).Velocity)).toBeNear(low, 1e-6)
					expect(pitchOf(shoot(kind, vehicleId, slot, direction(0, low + 0.5)).Velocity)).toBeNear(
						low + 0.5,
						1e-6
					)
					expect(pitchOf(shoot(kind, vehicleId, slot, direction(0, low - 0.5)).Velocity)).toBeNear(low, 1e-6)
				end
			)
		end

		t.test(
			"규칙이 설정보다 우선한다: 설정에 중력이 남아 있어도 직선 무기의 발사 중력은 0 이다",
			function()
				local req = shoot("ground", "Mil_Tank_T1", 1, direction(0, 10), {
					config = {
						VehicleWeapons = function(section)
							section.VWpn_TankCannon_T1.Projectile.Gravity = 50
						end,
					},
				})
				expect(req.Gravity).toBe(0)
				local gun = shoot("ground", "Mil_Apc_T1", 1, direction(0, 10), {
					config = {
						VehicleWeapons = function(section)
							section.VWpn_MachineGun_T1.Projectile.Gravity = 20
						end,
					},
				})
				expect(gun.Gravity).toBe(0)
			end
		)

		t.test(
			"직선 탄은 낙하가 없다: 해석 궤적의 높이 변화가 처음 속도의 수직 성분만큼이다",
			function()
				local req = shoot("ground", "Mil_Tank_T1", 1, direction(0, 12))
				local spec = {
					Origin = { x = req.Origin.X, y = req.Origin.Y, z = req.Origin.Z },
					Velocity = { x = req.Velocity.X, y = req.Velocity.Y, z = req.Velocity.Z },
					Gravity = req.Gravity,
				}
				local later = Projectile.positionAt(spec, 2)
				expect(later.y - req.Origin.Y).toBeNear(req.Velocity.Y * 2, 1e-9)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 포물선 무기
	----------------------------------------------------------------------
	t.describe("포물선 무기(미사일·자주포·함포): 발사 중력 = 설정 중력(> 0)", function()
		-- { 차량 종류, 차량 ID, 슬롯, 무기 ID }
		for _, case in
			{
				{ "ground", "Mil_MissileLauncher_T1", 1, "VWpn_Missile_T1" },
				{ "ground", "Mil_Artillery_T1", 1, "VWpn_Artillery_T1" },
				{ "air", "Mil_Fighter_T1", 2, "VWpn_AirMissile_T1" },
				{ "ship", "Mil_Destroyer_T1", 1, "VWpn_NavalGun_T1" },
				{ "ship", "Mil_Destroyer_T1", 2, "VWpn_ShipMissile_T1" },
				{ "ship", "Mil_Battleship_T1", 1, "VWpn_HeavyNavalGun_T1" },
			}
		do
			local kind, vehicleId, slot, weaponId = case[1], case[2], case[3], case[4]
			t.test(weaponId .. ": 발사 중력이 설정 값이고 0 보다 크다", function()
				local req, world = shoot(kind, vehicleId, slot, direction(0, 4))
				expect(req ~= nil).toBe(true)
				expect(req.WeaponId).toBe(weaponId)
				local gravity = world.Config.VehicleWeapons[weaponId].Projectile.Gravity
				expect(gravity).toBeGreaterThan(world.Config.Ballistics.MinArcGravity - 1e-9)
				expect(req.Gravity).toBe(gravity)
			end)
		end

		t.test(
			"공대공 미사일은 전에 0(직진)이었는데 포물선 규칙으로 중력이 생겼다",
			function()
				local req = shoot("air", "Mil_Fighter_T1", 2, direction(0, 0))
				expect(req.Gravity).toBe(8)
				local spec = {
					Origin = { x = req.Origin.X, y = req.Origin.Y, z = req.Origin.Z },
					Velocity = { x = req.Velocity.X, y = req.Velocity.Y, z = req.Velocity.Z },
					Gravity = req.Gravity,
				}
				expect(Projectile.positionAt(spec, 2).y).toBeLessThan(req.Origin.Y + req.Velocity.Y * 2 - 1)
			end
		)

		t.test(
			"규칙에 없는 탄은 그대로다: 폭격기 폭탄 100·헬기 로켓 12 (현행 유지)",
			function()
				local bomb = shoot("air", "Mil_Bomber_T1", 1, direction(0, 0))
				expect(bomb.Gravity).toBe(100)
				local rocket = shoot("air", "Mil_Heli_T1", 1, direction(0, -5))
				expect(rocket.Gravity).toBe(12)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 위조된 방향
	----------------------------------------------------------------------
	t.describe("서버가 위조된 방향을 자르거나 거절한다", function()
		t.test(
			"영벡터·길이가 이상한 방향은 거절한다(BadDirection) — 발사체가 만들어지지 않는다",
			function()
				local world, driven = scene("ground", "Mil_Tank_T1")
				world.fireVehicle(driven.Player, 1, Vector3.new(0, 0, 0))
				expect(#world.spy.calls).toBe(0)
				expect(world.Weapon.getCounters().Rejected.BadDirection).toBe(1)
				world.advance(5)
				world.fireVehicle(driven.Player, 1, Vector3.new(0, 0.4, -0.5)) -- 길이 0.64: 단위가 아니다
				expect(#world.spy.calls).toBe(0)
				expect(world.Weapon.getCounters().Rejected.BadDirection).toBe(2)
			end
		)

		t.test("NaN·무한대 성분의 방향은 만들어지지 않는다", function()
			local world, driven = scene("ground", "Mil_Tank_T1")
			world.fireVehicle(driven.Player, 1, Vector3.new(0 / 0, 0, -1))
			world.advance(5)
			world.fireVehicle(driven.Player, 1, Vector3.new(0, math.huge, -1))
			world.advance(5)
			expect(#world.spy.calls).toBe(0)
		end)

		t.test(
			"한계를 훨씬 넘는 위·아래 각(±89°)은 포탑 한계로 잘려 발사된다 — 위조해도 한계 밖으로 나가지 않는다",
			function()
				local up = shoot("ground", "Mil_Tank_T1", 1, direction(0, 89))
				expect(pitchOf(up.Velocity)).toBeNear(35, 1e-6)
				local down = shoot("ground", "Mil_Tank_T1", 1, direction(0, -89))
				expect(pitchOf(down.Velocity)).toBeNear(-8, 1e-6)
				local fixed = shoot("air", "Mil_Fighter_T1", 1, direction(0, 89))
				expect(pitchOf(fixed.Velocity)).toBeNear(6, 1e-6)
			end
		)

		t.test(
			"Vehicle.Aim 도 같은 한계로 자른다: 포탑 각도 Attribute 가 한계를 넘지 않는다",
			function()
				local world, driven = scene("ground", "Mil_Tank_T1")
				world.aimVehicle(driven.Player, direction(0, 85))
				world.advance(0.1)
				expect(driven.Vehicle:GetAttribute("TurretPitch")).toBeNear(35, 1e-6)
				world.aimVehicle(driven.Player, direction(0, -85))
				world.advance(0.1)
				expect(driven.Vehicle:GetAttribute("TurretPitch")).toBeNear(-8, 1e-6)
				world.aimVehicle(driven.Player, Vector3.new(0 / 0, 0, 0))
				world.advance(0.1)
				expect(driven.Vehicle:GetAttribute("TurretPitch")).toBeNear(-8, 1e-6) -- 거부: 그대로
			end
		)
	end)

	----------------------------------------------------------------------
	-- 서버·클라이언트가 같은 궤적
	----------------------------------------------------------------------
	t.describe("같은 입력 → 서버와 클라이언트가 같은 궤적", function()
		-- 서버가 날린 투사체의 매 프레임 선분 끝점 = 클라이언트가 쓰는 해석식(Projectile.positionAt, Spawned 의 Origin·Velocity·Gravity)
		for _, case in
			{
				{ "ground", "Mil_Tank_T1", 1, 12, "직선(전차포)" },
				{ "ship", "Mil_Destroyer_T1", 1, 12, "포물선(함포)" },
			}
		do
			t.test("서버 선분 끝점 = Projectile.positionAt(spawn 요청) — " .. case[5], function()
				local world, driven = scene(case[1], case[2])
				world.fireVehicle(driven.Player, case[3], direction(0, case[4]))
				local req = world.spy.calls[1]
				expect(req ~= nil).toBe(true)
				local spec = {
					Origin = { x = req.Origin.X, y = req.Origin.Y, z = req.Origin.Z },
					Velocity = { x = req.Velocity.X, y = req.Velocity.Y, z = req.Velocity.Z },
					Gravity = req.Gravity,
					Lifetime = req.Lifetime,
					MaxRange = req.MaxRange,
					Explosion = req.Explosion,
				}
				local frames = 40
				world.stepFrames(frames, DT)
				-- 첫 Raycast 는 포구 원점 검사(회전축 → 포구)다. 투사체 선분은 원점에서 시작하는 것부터다
				local segments = world.raycastSegments()
				local first = nil
				for position, segment in segments do
					if (segment.From - req.Origin).Magnitude < 1e-6 and segment.Length > 1 then
						first = position
						break
					end
				end
				expect(first ~= nil).toBe(true)
				expect(#segments - first + 1).toBeGreaterThan(frames - 2)
				local checked = 0
				for index = 1, math.min(frames, #segments - first + 1) do
					local expected = Projectile.positionAt(spec, index * DT)
					local actual = segments[first + index - 1].To
					expect(actual.X).toBeNear(expected.x, 1e-6)
					expect(actual.Y).toBeNear(expected.y, 1e-6)
					expect(actual.Z).toBeNear(expected.z, 1e-6)
					checked += 1
				end
				expect(checked).toBeGreaterThan(30)
				-- 중력은 같은 규칙 함수가 정한 값이다
				local rules = t.load("shared/Logic/BallisticRules")
				local info = t.load("shared/Data/VehicleWeapons").Info[req.WeaponId]
				expect(req.Gravity).toBe(
					rules.shotGravity(
						rules.ruleOf(world.Config.Ballistics, info),
						world.Config.VehicleWeapons[req.WeaponId].Projectile.Gravity
					)
				)
			end)
		end

		t.test(
			"서버와 클라이언트의 발사 중력 함수가 같다: 둘 다 Logic/BallisticRules.gravityFor 와 Config.Ballistics 를 쓴다",
			function()
				local server = t.readFile("src/server/Services/VehicleWeaponService.luau")
				local client = t.readFile("src/client/Controllers/VehicleWeaponController.luau")
				for _, source in { server, client } do
					expect(string.find(source, "BallisticRules.gravityFor", 1, true) ~= nil).toBe(true)
					expect(string.find(source, "Ballistics, ", 1, true) ~= nil).toBe(true) -- Config.Ballistics 를 규칙표로 넘긴다
				end
				-- 설정의 투사체 중력(Projectile.Gravity)을 규칙 함수 없이 발사에 쓰는 줄이 없다: 읽는 줄은 gravityFor 의 인자일 때뿐이다(주석 제외)
				for _, source in { server, client } do
					for line in string.gmatch(source, "[^\n]+") do
						if
							string.find(line, "Projectile.Gravity", 1, true) ~= nil
							and string.find(line, "^%s*%-%-") == nil
						then
							expect(string.find(line, "gravityFor", 1, true) ~= nil).toBe(true)
						end
					end
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- 유도 미사일: 낮은 호 + 중력 + steer 보정
	----------------------------------------------------------------------
	t.describe(
		"경로(LaunchPath)가 없는 유도 미사일(전투기 미사일 설정)은 포물선 규칙을 따른다(중력으로 처지고 steer 가 표적으로 되돌린다)",
		function()
			local GUIDED_SERVICES = {
				"FactionService",
				"RelationService",
				"VehicleService",
				"ProjectileService",
				"VehicleWeaponService",
			}

			-- 지상 미사일 발사차가 좌표 (cx, cz) 셀로 유도 미사일을 쏴 터질 때까지 날린다. 반환 { 요청, 도착 시각, 도착 위치, 표적 위치, 고도 기록 }
			local function flyGuided(gravityOverride, turnOverride)
				local world = ServiceWorld.new({
					services = GUIDED_SERVICES,
					aircraft = true,
					config = {
						Map = function(section)
							section.Size = 10000 -- 좌표 칸 → 거리를 가정한 시험이라 기준 맵 크기(D-382 전 10000)로 고정한다
						end,
						VehicleDynamics = function(section)
							section.BaseTurretDegrees = 0
						end,
						VehicleWeapons = function(section)
							for _, cfg in section do
								cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
							end
							section.VWpn_Missile_T1.Targeting.LaunchPath = nil -- 눈에 보이는 호(D-398)가 없는 유도 미사일 = 전투기 미사일과 같은 설정. 호가 있는 쪽은 missile_arc_sim.spec
							if gravityOverride ~= nil then
								section.VWpn_Missile_T1.Projectile.Gravity = gravityOverride
							end
							if turnOverride ~= nil then
								section.VWpn_Missile_T1.Targeting.TurnRate = turnOverride
							end
						end,
					},
				})
				expect(world.init()).toBeNil()
				world.start()
				local projectile = world.Services.ProjectileService
				local requests = {}
				local original = projectile.spawn
				projectile.spawn = function(req)
					table.insert(requests, req)
					return original(req)
				end
				local explosion = nil
				projectile.Exploded:Connect(function(_, position)
					if explosion == nil then
						explosion = { Position = position, Time = world.serverTime }
					end
				end)
				local driver =
					world.addDrivenVehicle({ VehicleId = "Mil_MissileLauncher_T1", Position = Vector3.new(0, 22, 0) })
				expect(driver.Seated).toBe(true)
				world.advance(1)
				local startTime = world.serverTime
				local height = world.Config.Map.GroundY + 20
				world.fireEvent(
					driver.Player,
					"VehicleFire",
					1,
					Vector3.new(0, 0, -1),
					world.serverTime,
					1,
					"Coordinate",
					500,
					300,
					height
				)
				local ground = nil
				for _ = 1, 1200 do
					world.stepFrames(1, DT)
					if projectile.getLiveCount() > 0 and ground == nil then
						ground = true
					end
					if explosion ~= nil then
						break
					end
				end
				local x, z = t.load("shared/Logic/Radar")
					.cellCenter(world.Config.Map.Size, world.Config.Radar.GridScale, 500, 300)
				local trace = {}
				for _, segment in world.raycastSegments() do
					table.insert(trace, segment.To)
				end
				return {
					Request = requests[1],
					Explosion = explosion,
					Target = Vector3.new(x, height, z),
					Start = startTime,
					Trace = trace,
					World = world,
				}
			end

			t.test(
				"좌표 유도 미사일: 발사 중력 = 규칙 중력(> 0), 처음 방향은 표적 직선보다 위(낮은 호)",
				function()
					local shot = flyGuided()
					local req = shot.Request
					expect(req ~= nil).toBe(true)
					expect(req.WeaponId).toBe("VWpn_Missile_T1")
					expect(req.Gravity).toBe(shot.World.Config.VehicleWeapons.VWpn_Missile_T1.Projectile.Gravity)
					expect(req.Gravity).toBeGreaterThan(0)
					expect(req.HomingPosition ~= nil).toBe(true)
					local straight = (shot.Target - req.Origin).Unit
					expect(pitchOf(req.Velocity)).toBeGreaterThan(pitchOf(straight) + 0.5)
				end
			)

			t.test(
				"발사 프로필 경로(순항 Cruise)의 유도탄은 자체 경로식이 있어 중력 0 그대로다(D-397 예외, 현행 유지)",
				function()
					local world = ServiceWorld.new({
						services = {
							"FactionService",
							"RelationService",
							"VehicleService",
							"VehiclePreparationService",
							"ProjectileService",
							"VehicleWeaponService",
						},
						aircraft = true,
					})
					expect(world.init()).toBeNil()
					world.start()
					local requests = {}
					local original = world.Services.ProjectileService.spawn
					world.Services.ProjectileService.spawn = function(req)
						table.insert(requests, req)
						return original(req)
					end
					local driver = world.addDrivenVehicle({
						VehicleId = "Mil_MissileLauncher_T1",
						Position = Vector3.new(0, 22, 0),
					})
					local player = driver.Player
					world.advance(1)
					world.fireEvent(player, "VehiclePrepare", true)
					world.stepFrames(125, 1 / 30)
					world.fireEvent(player, "VehiclePrepare", false)
					local vehicle = world.Services.VehicleService.getVehicleOf(player.Character.Humanoid.SeatPart)
					expect(vehicle:GetAttribute("DeploymentState")).toBe("Deployed")
					expect(world.Config.FirePreparation.Vehicles.Mil_MissileLauncher_T1.Path).toBe("Cruise")
					world.fireEvent(
						player,
						"VehicleFire",
						1,
						Vector3.new(0, 0, -1),
						world.serverTime,
						1,
						"Coordinate",
						500,
						400,
						30
					)
					expect(requests[1] ~= nil).toBe(true)
					expect(requests[1].LaunchPath).toBe("Cruise")
					expect(requests[1].HomingPosition ~= nil).toBe(true)
					expect(requests[1].Gravity).toBe(0) -- 프로필 경로는 자체 경로식(규칙의 예외, 현행 유지)
				end
			)

			t.test(
				"선회 한도(TurnRate)는 그대로 — 표적에 도착해 표적 근처에서 터진다",
				function()
					local shot = flyGuided()
					expect(shot.Explosion ~= nil).toBe(true)
					expect((shot.Explosion.Position - shot.Target).Magnitude).toBeLessThan(
						shot.World.Config.VehicleWeapons.VWpn_Missile_T1.Projectile.ExplosionRadius
					)
					expect(shot.Request.HomingTurnRate).toBe(
						shot.World.Config.VehicleWeapons.VWpn_Missile_T1.Targeting.TurnRate
					)
				end
			)

			t.test(
				"호를 그린다: 표적 직선에서 위로 벗어났다가 돌아온다 — 중력이 0 이면 직선 그대로다(편차 약 1.5 studs: 선회 한도가 호를 억누른다)",
				function()
					-- 표적 직선(원점 → 표적)에서 가장 멀리 벗어난 거리
					local function deviation(shot)
						local origin = shot.Request.Origin
						local line = shot.Target - origin
						local unit = line.Unit
						local widest = 0
						for _, point in shot.Trace do
							local offset = point - origin
							local along = offset.X * unit.X + offset.Y * unit.Y + offset.Z * unit.Z
							if along > 0 and along < line.Magnitude then
								widest = math.max(widest, (offset - unit * along).Magnitude)
							end
						end
						return widest
					end
					local arc = flyGuided()
					local flat = flyGuided(0)
					expect(deviation(flat)).toBeLessThan(1e-3)
					expect(deviation(arc)).toBeGreaterThan(0.5)
					-- 호가 위로 휜다(처짐이 아니라 낮은 호로 쏜 윗쪽 호)
					local highest = -math.huge
					for _, point in arc.Trace do
						local line = arc.Target - arc.Request.Origin
						local along = (point - arc.Request.Origin):Dot(line.Unit)
						local straightY = arc.Request.Origin.Y + line.Unit.Y * along
						highest = math.max(highest, point.Y - straightY)
					end
					expect(highest).toBeGreaterThan(0.5)
				end
			)

			t.test("도달 시간이 눈에 띄게 달라지지 않는다(중력 0 대비 ±15%)", function()
				local arc = flyGuided()
				local flat = flyGuided(0)
				expect(arc.Explosion ~= nil and flat.Explosion ~= nil).toBe(true)
				local arcTime = arc.Explosion.Time - arc.Start
				local flatTime = flat.Explosion.Time - flat.Start
				expect(arcTime / flatTime).toBeGreaterThan(0.85)
				expect(arcTime / flatTime).toBeLessThan(1.15)
			end)

			t.test(
				"steer 가 처짐을 되돌린다: 선회 한도를 거의 없애면(1°/초) 중력으로 처져 표적에 닿지 못한다",
				function()
					local weak = flyGuided(nil, 1)
					local reached = weak.Explosion ~= nil and (weak.Explosion.Position - weak.Target).Magnitude < 10
					expect(reached).toBe(false)
				end
			)
		end
	)
end
