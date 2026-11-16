--!nonstrict
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Radar = require("../../../src/shared/Logic/Radar")
	local Projectile = require("../../../src/shared/Logic/Projectile")
	local V = MapWorld.Vector3
	local expect = t.expect
	local forward = V.new(0, 0, -1)

	local function scene()
		local awards = {}
		local world = ServiceWorld.new({
			services = {
				"FactionService",
				"RelationService",
				"VehicleService",
				"ProjectileService",
				"VehicleWeaponService",
				"RadarService",
			},
			aircraft = true,
			overrides = {
				PointsService = {
					awardRadar = function(player, reward)
						awards[player] = (awards[player] or 0) + reward
					end,
				},
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		local radar = world.Services.RadarService
		local function driven(id, x, y, z)
			local driver = world.addDrivenVehicle({ VehicleId = id, Position = V.new(x, y, z) })
			expect(driver.Seated).toBe(true)
			return driver
		end
		local function human(name, faction, x, y, z)
			local player = world.addPlayer(name)
			local position = V.new(x, y, z)
			local model = if faction == "Monster"
				then world.addTarget({ Kind = "Monster", Player = player, Position = position }).Model
				else world.addHuman(player, { faction = faction, position = position })
			return player, model
		end
		local function snapshot(player)
			local sent = world.firedTo(player, "RadarState")
			return sent[#sent].args[1]
		end
		return world, radar, awards, driven, human, snapshot
	end

	t.test("망원경 휠은 1~20배로 제한하고 광학 배율을 시야각으로 바꾼다", function()
		local cfg = t.load("shared/Config/Radar").Binoculars
		local zoom = Radar.zoomStep(cfg.InitialZoom, 1, cfg)
		expect(zoom).toBeGreaterThan(cfg.InitialZoom)
		expect(Radar.zoomStep(zoom, -1, cfg)).toBeNear(cfg.InitialZoom)
		expect(Radar.zoomStep(zoom, 100, cfg)).toBe(20)
		expect(Radar.zoomStep(zoom, -100, cfg)).toBe(1)
		expect(math.tan(math.rad(70) / 2) / math.tan(math.rad(Radar.zoomFov(70, 20)) / 2)).toBeNear(20)
	end)

	t.test("자주포 직접 조준은 가까운 지점에도 필요한 장약으로 정확히 도착한다", function()
		local world, _, _, driven = scene()
		local artillery = driven("Mil_Artillery_T1", 0, 22, 0)
		world.advance(1)
		local target = V.new(0, 22, -120)
		world.fireEvent(artillery.Player, "VehicleFire", 1, forward, world.serverTime, 1, "Pointer", target)
		local shot = world.firedTo(artillery.Player, "ProjectileSpawned")[1].args[1]
		local expected = shot.Origin
			+ shot.Velocity * shot.Lifetime
			+ V.new(0, -shot.Gravity * shot.Lifetime ^ 2 / 2, 0)
		expect((expected - target).Magnitude).toBeNear(0, 1e-4)
		local config = world.Config.VehicleWeapons.VWpn_Artillery_T1
		expect(shot.Velocity.Magnitude).toBeLessThan(config.Projectile.Speed)
		local pitch = math.deg(math.asin(shot.Velocity.Y / shot.Velocity.Magnitude))
		expect(pitch).toBeNear(config.Targeting.ShortShotPitch, 1e-4)
	end)

	t.test("지상과 항공 레이더는 괴수만 포착하고 포인트와 락온을 갱신한다", function()
		local world, radar, awards, driven, human, snapshot = scene()
		local ground = driven("Mil_RadarTruck_T1", 0, 22, 0)
		local air = driven("Mil_PatrolPlane_T1", 0, 110, 0)
		local monster, model = human("Kaiju", "Monster", 0, 30, -500)
		local distant = human("Distant", "Monster", 0, 30, -1100)
		local soldier = human("Soldier", "Military", 0, 30, -510)
		local civilian = human("Civilian", "Civilian", 0, 30, -490)
		world.heartbeat(world.Config.Radar.ScanInterval)
		expect(#snapshot(soldier).Contacts).toBe(2)
		expect(snapshot(soldier).Operator).toBe(false)
		expect(#snapshot(monster).Sources).toBe(2)
		expect(snapshot(distant).Sources[1].Kind).toBe("Air")
		expect(#world.firedTo(civilian, "RadarState")).toBe(0)
		local presence = world.Config.Radar.PointsPerSecond * world.Config.Radar.ScanInterval
		expect(awards[ground.Player]).toBe(presence)
		expect(awards[air.Player]).toBe(presence)
		radar.onDamageAward(soldier, monster, 100)
		expect(awards[ground.Player]).toBe(presence + 5)
		expect(awards[air.Player]).toBe(presence + 5)
		expect(awards[soldier]).toBeNil()
		world.fireEvent(soldier, "RadarLock", monster.UserId)
		expect(radar.getLockedTarget(monster.UserId)).toBeNil()
		world.fireEvent(ground.Player, "RadarLock", monster.UserId)
		expect(radar.getLockedTarget(monster.UserId)).toBe(model)
		world.leaveSeat(ground.Player)
		expect(radar.getLockedTarget(monster.UserId)).toBeNil()
		expect(#snapshot(monster).Sources).toBe(1)
		world.moveCharacter(model, V.new(0, 30, -3000))
		world.heartbeat(world.Config.Radar.ScanInterval)
		expect(#snapshot(monster).Sources).toBe(0)
	end)

	t.test(
		"락온 미사일은 다른 군인의 락온으로 시야 밖에서 발사되고 날아가는 중 움직이는 표적으로 향한다",
		function()
			local world, _, _, driven, human = scene()
			local ground = driven("Mil_RadarTruck_T1", 0, 22, 1400)
			local launcher = driven("Mil_MissileLauncher_T1", 0, 22, 0)
			local monster, model = human("Kaiju", "Monster", 0, 35, 1600)
			local projectile = world.Services.ProjectileService
			local weapon = world.Services.VehicleWeaponService
			world.advance(1)
			world.fireEvent(launcher.Player, "VehicleFire", 1, forward, world.serverTime, 1, "Radar", monster.UserId)
			expect(projectile.getLiveCount()).toBe(0)
			expect(weapon.getCounters().Rejected.InvalidTarget).toBe(1)
			world.fireEvent(ground.Player, "RadarLock", monster.UserId)
			world.fireEvent(launcher.Player, "VehicleFire", 1, forward, world.serverTime, 2, "Radar", monster.UserId)
			expect(projectile.getLiveCount()).toBe(1)
			local shots = world.firedTo(launcher.Player, "ProjectileSpawned")
			local initial = shots[#shots].args[1]
			expect(initial.Velocity.Z).toBeGreaterThan(0)
			world.moveCharacter(model, V.new(200, 35, 1600))
			world.stepFrames(15, 1 / 30)
			shots = world.firedTo(launcher.Player, "ProjectileSpawned")
			local update = shots[#shots].args[1]
			expect(update.Update).toBe(true)
			expect(update.Velocity.X).toBeGreaterThan(initial.Velocity.X)
		end
	)

	t.test(
		"자주포 좌표 사격은 높은 궤적으로 셀 중앙에 도착하고 레이더 방식은 거절한다",
		function()
			local world, _, _, driven = scene()
			local artillery = driven("Mil_Artillery_T1", 0, 22, 0)
			local projectile = world.Services.ProjectileService
			local weapon = world.Services.VehicleWeaponService
			world.advance(1)
			world.fireEvent(artillery.Player, "VehicleFire", 1, forward, world.serverTime, 1, "Radar", 1)
			expect(weapon.getCounters().Rejected.UnsupportedMode).toBe(1)
			local targetHeight = world.Config.Map.GroundY + 40
			world.fireEvent(
				artillery.Player,
				"VehicleFire",
				1,
				forward,
				world.serverTime,
				2,
				"Coordinate",
				500,
				440,
				targetHeight
			)
			expect(projectile.getLiveCount()).toBe(0) -- 포탑·포신이 맞춰지기 전에는 발사하지 않는다.
			for _ = 1, 240 do
				world.stepFrames(1, 1 / 30)
				if projectile.getLiveCount() > 0 then
					break
				end
			end
			expect(projectile.getLiveCount()).toBe(1)
			local shot = world.firedTo(artillery.Player, "ProjectileSpawned")[1].args[1]
			expect(shot.Velocity.Y).toBeGreaterThan(100)
			local x, z = Radar.cellCenter(world.Config.Map.Size, world.Config.Radar.GridScale, 500, 440)
			local point = Projectile.positionAt({
				Origin = { x = shot.Origin.X, y = shot.Origin.Y, z = shot.Origin.Z },
				Velocity = { x = shot.Velocity.X, y = shot.Velocity.Y, z = shot.Velocity.Z },
				Gravity = shot.Gravity,
			}, shot.Lifetime)
			expect(point.x).toBeNear(x, 1e-4)
			expect(point.y).toBeNear(targetHeight, 1e-4)
			expect(point.z).toBeNear(z, 1e-4)
			expect({ Radar.mapCell(world.Config.Map.Size, world.Config.Radar.GridScale, x, z) }).toEqual({ 500, 440 })
			expect(Radar.cellCenter(10000, 1000, 1000, 440)).toBeNil()
		end
	)
end
