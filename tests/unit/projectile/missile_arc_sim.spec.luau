--!nonstrict
-- 눈에 보이는 미사일 호(D-398) 서버 시뮬레이션: 진짜 VehicleWeaponService·ProjectileService·VehicleService 소스를 가짜 세계에서 실행한다.
--   지상 발사차·함대지 미사일의 유도·좌표 발사는 거리 15%(Config) 높이로 솟았다가 표적으로 내려온다. 전투기 미사일(경로 없음)은 그대로다.
--   확인하는 것: 꼭대기 높이(거리 비례·최소·최대 자르기)·도달(표적 오차 0)·도달 시간(직선의 DurationFactor 배)·움직이는 표적 추적·플레어가 경로를 끊음·프로필 차량(순항)은 그대로·설정 한 줄로 프로필 차량도 호.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")

	local DT = 1 / 60
	local SERVICES = {
		"FactionService",
		"RelationService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}

	local function pitchOf(vector)
		return math.deg(math.asin(vector.Y / vector.Magnitude))
	end

	-- 월드: opts.config = { 섹션 = 함수 }, opts.services = 서비스 목록, opts.ship = true(함선 세계)
	local function newWorld(opts)
		opts = opts or {}
		local sections = {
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
			FirePreparation = function(section)
				if not opts.keepProfile then
					section.Vehicles.Mil_MissileLauncher_T1 = nil
				end
			end,
		}
		for name, fn in opts.config or {} do
			local previous = sections[name]
			sections[name] = function(section)
				previous(section)
				fn(section)
			end
		end
		local world = ServiceWorld.new({
			services = opts.services or SERVICES,
			aircraft = if opts.ship then nil else true,
			ship = opts.ship,
			config = sections,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.requests = {}
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.requests, req)
			return original(req)
		end
		world.explosion = nil
		world.Projectile.Exploded:Connect(function(_, position)
			if world.explosion == nil then
				world.explosion = { Position = position, Time = world.serverTime }
			end
		end)
		return world
	end

	local function launcher(world)
		local driver =
			world.addDrivenVehicle({ VehicleId = "Mil_MissileLauncher_T1", Position = Vector3.new(0, 22, 0) })
		expect(driver.Seated).toBe(true)
		world.advance(1)
		return driver
	end

	-- 좌표 칸 (cx, cz) 의 목표 위치(서버가 쓰는 같은 변환)
	local function cellTarget(world, cx, cz, height)
		local x, z = t.load("shared/Logic/Radar")
			.cellCenter(world.Config.Map.Size, world.Config.Radar.GridScale, cx, cz)
		return Vector3.new(x, height, z)
	end

	-- 좌표 유도 한 발을 터질 때까지 날린다. 반환 { Request, Target, Explosion, Start, Trace }
	local function flyCoordinate(world, driver, cx, cz)
		local height = world.Config.Map.GroundY + 20
		local startTime = world.serverTime
		world.fireEvent(
			driver.Player,
			"VehicleFire",
			1,
			Vector3.new(0, 0, -1),
			world.serverTime,
			1,
			"Coordinate",
			cx,
			cz,
			height
		)
		for _ = 1, 2400 do
			world.stepFrames(1, DT)
			if world.explosion ~= nil then
				break
			end
		end
		local trace = {}
		for _, segment in world.raycastSegments() do
			table.insert(trace, segment.To)
		end
		return {
			Request = world.requests[1],
			Target = cellTarget(world, cx, cz, height),
			Explosion = world.explosion,
			Start = startTime,
			Trace = trace,
		}
	end

	-- 표적 직선 위로 가장 높이 솟은 높이(수직 성분)와 직선에서 가장 멀리 벗어난 거리
	local function rise(shot)
		local origin = shot.Request.Origin
		local line = shot.Target - origin
		local unit = line.Unit
		local highest, widest = 0, 0
		for _, point in shot.Trace do
			local offset = point - origin
			local along = offset.X * unit.X + offset.Y * unit.Y + offset.Z * unit.Z
			if along > 0 and along < line.Magnitude then
				local onLineY = origin.Y + unit.Y * along
				highest = math.max(highest, point.Y - onLineY)
				widest = math.max(widest, (offset - unit * along).Magnitude)
			end
		end
		return highest, widest
	end

	t.describe("지상 발사차 좌표 유도: 위로 솟았다가 표적으로 내려온다", function()
		t.test(
			"요청: 경로 Lofted·중력 0·처음 방향은 호의 출발 접선(위로 크게 든다)",
			function()
				local world = newWorld()
				local shot = flyCoordinate(world, launcher(world), 500, 300)
				local req = shot.Request
				expect(req ~= nil).toBe(true)
				expect(req.WeaponId).toBe("VWpn_Missile_T1")
				expect(req.LaunchPath).toBe("Lofted")
				expect(req.Gravity).toBe(0)
				expect(req.HomingPosition ~= nil).toBe(true)
				expect(req.HomingTurnRate).toBe(world.Config.VehicleWeapons.VWpn_Missile_T1.Targeting.TurnRate) -- 선회 한도 설정은 그대로
				local cfg = world.Config.FirePreparation.LaunchPaths.Lofted
				local distance = (shot.Target - req.Origin).Magnitude
				local peak = Projectile.arcPeak(distance, cfg)
				local expected = Projectile.arcStartDirection(
					{ x = req.Origin.X, y = req.Origin.Y, z = req.Origin.Z },
					{ x = shot.Target.X, y = shot.Target.Y, z = shot.Target.Z },
					peak
				)
				local unit = req.Velocity.Unit
				expect(unit.X).toBeNear(expected.x, 1e-6)
				expect(unit.Y).toBeNear(expected.y, 1e-6)
				expect(unit.Z).toBeNear(expected.z, 1e-6)
				expect(pitchOf(req.Velocity)).toBeGreaterThan(20)
			end
		)

		t.test(
			"꼭대기 높이 = 거리의 15%(Config): 표적 직선 위로 솟은 높이가 약 0.15 x 거리다",
			function()
				local world = newWorld()
				local shot = flyCoordinate(world, launcher(world), 500, 300)
				local distance = (shot.Target - shot.Request.Origin).Magnitude
				local cfg = world.Config.FirePreparation.LaunchPaths.Lofted
				expect(cfg.PeakFraction).toBe(0.15)
				expect(distance).toBeGreaterThan(1500)
				local highest = rise(shot)
				local expected = distance * cfg.PeakFraction
				expect(math.abs(highest - expected)).toBeLessThan(expected * 0.03)
				-- 눈에 보인다: 전에는 약 1.5 studs 였다
				expect(highest).toBeGreaterThan(100)
			end
		)

		t.test("표적 오차 0 으로 도달하고 비행 시간은 직선 시간의 DurationFactor 배다", function()
			local world = newWorld()
			local shot = flyCoordinate(world, launcher(world), 500, 300)
			expect(shot.Explosion ~= nil).toBe(true)
			expect((shot.Explosion.Position - shot.Target).Magnitude).toBeLessThan(1)
			local cfg = world.Config.FirePreparation.LaunchPaths.Lofted
			local distance = (shot.Target - shot.Request.Origin).Magnitude
			local straight = distance / world.Config.VehicleWeapons.VWpn_Missile_T1.Projectile.Speed
			local actual = shot.Explosion.Time - shot.Start
			expect(actual / (straight * cfg.DurationFactor)).toBeGreaterThan(0.97)
			expect(actual / (straight * cfg.DurationFactor)).toBeLessThan(1.03)
			-- 기존 기준(D-397 시험): 직선 도달 시간의 ±15% 안
			expect(actual / straight).toBeGreaterThan(0.85)
			expect(actual / straight).toBeLessThan(1.15)
			-- 수명·경로 길이 한도 안
			expect(actual).toBeLessThan(world.Config.VehicleWeapons.VWpn_Missile_T1.Targeting.Lifetime)
		end)

		t.test(
			"꼭대기 높이 최소·최대: 가까운 표적은 MinPeak, 먼 표적은 MaxPeak 으로 자른다",
			function()
				local function peakWith(minimum, maximum)
					local world = newWorld({
						config = {
							FirePreparation = function(section)
								section.LaunchPaths.Lofted.MinPeak = minimum
								section.LaunchPaths.Lofted.MaxPeak = maximum
							end,
						},
					})
					local shot = flyCoordinate(world, launcher(world), 500, 300)
					return (rise(shot)), (shot.Target - shot.Request.Origin).Magnitude
				end
				-- 거리의 15%(약 300 studs)가 [1, 100] 범위를 넘으면 최대 100 으로 자른다
				local capped, distance = peakWith(1, 100)
				expect(distance * 0.15).toBeGreaterThan(250)
				expect(math.abs(capped - 100)).toBeLessThan(3)
				-- 거리의 15% 가 [500, 600] 범위에 못 미치면 최소 500 으로 올린다
				local floored = peakWith(500, 600)
				expect(math.abs(floored - 500)).toBeLessThan(15)
			end
		)

		t.test(
			"설정 한 줄로 끈다: 무기의 LaunchPath 를 지우면 호가 없다(중력·선회만)",
			function()
				local world = newWorld({
					config = {
						VehicleWeapons = function(section)
							section.VWpn_Missile_T1.Targeting.LaunchPath = nil
						end,
					},
				})
				local shot = flyCoordinate(world, launcher(world), 500, 300)
				expect(shot.Request.LaunchPath).toBeNil()
				expect(shot.Request.Gravity).toBe(8)
				local _, widest = rise(shot)
				expect(widest).toBeLessThan(10)
			end
		)
	end)

	t.describe("구성 검사: 어느 무기가 호를 쓰는가", function()
		t.test(
			"호(LaunchPath)는 지상 발사차·함대지 미사일만 쓰고 전투기 미사일은 쓰지 않는다",
			function()
				local config = ServiceWorld.new({ services = {} }).Config
				local withPath = {}
				for id, weapon in config.VehicleWeapons do
					local targeting = weapon.Targeting
					if targeting ~= nil and targeting.LaunchPath ~= nil then
						table.insert(withPath, id)
						expect(targeting.LaunchPath).toBe("Lofted")
						expect(config.FirePreparation.LaunchPaths[targeting.LaunchPath] ~= nil).toBe(true)
					end
				end
				-- 장비 확장 ID 는 기본 무기의 Targeting 을 그대로 쓰므로 기본 무기 둘(+ 확장 ID)만 나온다
				for _, id in withPath do
					expect(string.find(id, "^VWpn_Missile_T1") ~= nil or string.find(id, "^VWpn_ShipMissile_T1") ~= nil).toBe(
						true
					)
				end
				expect(table.find(withPath, "VWpn_Missile_T1") ~= nil).toBe(true)
				expect(table.find(withPath, "VWpn_ShipMissile_T1") ~= nil).toBe(true)
				expect(config.VehicleWeapons.VWpn_AirMissile_T1.Targeting.LaunchPath).toBeNil()
			end
		)

		t.test(
			"Lofted 설정 수치는 사용자 규칙 그대로다: 거리의 15%, 최소·최대가 있다",
			function()
				local config = ServiceWorld.new({ services = {} }).Config
				local cfg = config.FirePreparation.LaunchPaths.Lofted
				expect(cfg.PeakFraction).toBe(0.15)
				expect(cfg.MinPeak).toBeGreaterThan(0)
				expect(cfg.MaxPeak).toBeGreaterThan(cfg.MinPeak)
				expect(cfg.DurationFactor).toBeGreaterThan(1)
			end
		)
	end)

	t.describe("움직이는 표적·플레어·프로필 차량", function()
		-- 지상 표적 차량 하나(괴수 대신 차량 Model: ProjectileService 가 살아 있는 차량의 위치를 따라간다, D-394)
		local function target(world, position)
			local driven = world.addDrivenVehicle({ VehicleId = "Mil_Tank_T1", Position = position })
			world.advance(1)
			return driven
		end

		local function spawnLofted(world, model, origin)
			local id, code = world.Projectile.spawn({
				AttackerFaction = "Monster",
				OwnerKey = "Arc",
				WeaponId = "VWpn_Missile_T1",
				Kind = "Heavy",
				Origin = origin,
				Velocity = Vector3.new(0, 150, -150),
				Gravity = 0,
				Lifetime = 17,
				MaxRange = 4200,
				Explosion = { Radius = 14, FullRadius = 4, EdgeRatio = 0.25, Damage = 10 },
				HomingTarget = model,
				HomingTurnRate = 95,
				LaunchPath = "Lofted",
			})
			expect(code).toBe("Ok")
			return id
		end

		t.test(
			"움직이는 표적: 끝점이 매 스텝 현재 표적 위치를 따라가 표적 근처에서 터진다",
			function()
				local world = newWorld()
				local driven = target(world, Vector3.new(0, 22, -1500))
				local body = driven.Vehicle.PrimaryPart
				spawnLofted(world, driven.Vehicle, Vector3.new(0, 30, 0))
				local x = 0
				for _ = 1, 2400 do
					x += 25 * DT -- 옆으로 25 studs/초
					body.CFrame = body.CFrame - body.CFrame.Position + Vector3.new(x, 22, -1500)
					world.stepFrames(1, DT)
					if world.explosion ~= nil then
						break
					end
				end
				expect(world.explosion ~= nil).toBe(true)
				expect((world.explosion.Position - body.Position).Magnitude).toBeLessThan(30)
				expect(world.explosion.Position.X).toBeGreaterThan(100) -- 처음 위치(0)가 아니라 움직인 위치를 따라갔다
			end
		)

		t.test(
			"플레어가 경로를 끊는다: diverge 뒤에는 플레어 지점으로 휘고 호의 경로 정보가 지워진다",
			function()
				local world = newWorld()
				local driven = target(world, Vector3.new(0, 22, -1500))
				local id = spawnLofted(world, driven.Vehicle, Vector3.new(0, 30, 0))
				world.stepFrames(30, DT)
				local flare = Vector3.new(500, 200, -600)
				expect(world.Projectile.diverge(id, flare)).toBe(true)
				for _ = 1, 1500 do
					world.stepFrames(1, DT)
					if world.explosion ~= nil then
						break
					end
				end
				expect(world.explosion ~= nil).toBe(true)
				expect((world.explosion.Position - flare).Magnitude).toBeLessThan(
					(world.explosion.Position - driven.Vehicle.PrimaryPart.Position).Magnitude
				)
			end
		)

		t.test(
			"순항(Cruise) 프로필 차량은 그대로다: 프로필 경로가 호보다 우선한다(전개 뒤 발사 요청의 LaunchPath = Cruise, 중력 0)",
			function()
				local services = {
					"FactionService",
					"RelationService",
					"VehicleService",
					"VehiclePreparationService",
					"ProjectileService",
					"VehicleWeaponService",
				}
				local world = newWorld({ services = services, keepProfile = true })
				local driver = launcher(world)
				world.fireEvent(driver.Player, "VehiclePrepare", true)
				world.stepFrames(125, 1 / 30)
				world.fireEvent(driver.Player, "VehiclePrepare", false)
				world.fireEvent(
					driver.Player,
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
				expect(world.requests[1] ~= nil).toBe(true)
				expect(world.requests[1].LaunchPath).toBe("Cruise")
				expect(world.requests[1].Gravity).toBe(0)
			end
		)

		t.test('프로필 차량도 설정 한 줄(Vehicles[].Path = "Lofted")이면 호를 그린다', function()
			local services = {
				"FactionService",
				"RelationService",
				"VehicleService",
				"VehiclePreparationService",
				"ProjectileService",
				"VehicleWeaponService",
			}
			local world = newWorld({
				services = services,
				keepProfile = true,
				config = {
					FirePreparation = function(section)
						section.Vehicles.Mil_MissileLauncher_T1.Path = "Lofted"
					end,
				},
			})
			local driver = launcher(world)
			world.fireEvent(driver.Player, "VehiclePrepare", true)
			world.stepFrames(125, 1 / 30)
			world.fireEvent(driver.Player, "VehiclePrepare", false)
			world.fireEvent(
				driver.Player,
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
			expect(world.requests[1] ~= nil).toBe(true)
			expect(world.requests[1].LaunchPath).toBe("Lofted")
			expect(world.requests[1].Gravity).toBe(0)
			expect(pitchOf(world.requests[1].Velocity)).toBeGreaterThan(20) -- 호의 출발 접선(프로필 차량의 조준 방향이 아니라)
		end)
	end)

	t.describe("함대지 미사일(함선): 같은 호", function()
		t.test("구축함 함대지 미사일 좌표 유도의 요청: 경로 Lofted·중력 0", function()
			local ShipWorld = require("../../support/ShipWorld")
			local world = newWorld({ ship = true })
			local driven = world.addShip({ VehicleId = "Mil_Destroyer_T1", Yaw = 0 })
			expect(driven.Seated).toBe(true)
			world.advance(2)
			local height = world.Config.Map.GroundY + 20
			world.fireEvent(
				driven.Player,
				"VehicleFire",
				2,
				Vector3.new(0, 0, -1),
				world.serverTime,
				1,
				"Coordinate",
				500,
				300,
				height
			)
			local request = nil
			for _, req in world.requests do
				if req.WeaponId == "VWpn_ShipMissile_T1" then
					request = req
				end
			end
			expect(ShipWorld ~= nil).toBe(true)
			expect(request ~= nil).toBe(true)
			expect(request.LaunchPath).toBe("Lofted")
			expect(request.Gravity).toBe(0)
			expect(request.HomingPosition ~= nil).toBe(true)
		end)
	end)
end
