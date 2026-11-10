--!nonstrict
-- 6c 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 VehicleService·VehicleWeaponService 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, projectile_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--    1 Air 패드 검사 삭제(지상 패드를 Air 로 취급)   → 지상 기지에서도 항공기가 소환된다
--    2 고도 한계 삭제(BaseY 를 안 넘김)               → 최고 고도 초과가 강제 정지되지 않는다
--    3 3차원 속도 점검 삭제(한도 무한대)              → 순간 이동이 강제 정지되지 않는다
--    4 탑승 때 점검 시작 삭제                          → 앉은 운전자가 점검을 받지 않는다
--    5 충돌 피해 삭제                                  → 지면 직격도 내구도가 그대로다
--    6 강제 정지 뒤 운전자 해제 삭제                   → 강제 정지된 운전자가 계속 앉아 있다
--    7 해금 검사 삭제                                  → 해금하지 않은 항공기도 소환된다
--    8 승객 사격 허용                                  → 승객도 쏜다
--    9 고정 포 조준 원뿔 자르기 삭제(clamp 가 자르지 않음) → 원뿔 밖 방향이 그대로 발사된다
--   10 clamp 가 항상 포탑 분기                         → 고정 무기가 포탑 가동 범위(상자)로 잘린다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local AircraftWorld = require("../../support/AircraftWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SOURCE = {
		VehicleService = "src/server/Services/VehicleService.luau",
		VehicleWeaponService = "src/server/Services/VehicleWeaponService.luau",
	}
	local SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}
	local START = Vector3.new(0, 120, 0)
	local FORWARD = Vector3.new(0, 0, -1)
	local FIGHTER = "Mil_Fighter_T1"

	-- mutations = { { Service = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } }, ... } 를 소스에 적용한다(없으면 원본)
	local function newWorld(mutations)
		local world = ServiceWorld.new({
			services = SERVICES,
			aircraft = true,
			overrides = function(w)
				local overrides = {}
				for _, mutation in mutations or {} do
					local source = t.readFile(SOURCE[mutation.Service])
					for _, edit in mutation.Edits do
						source = Mutate.source(source, edit[1], edit[2])
					end
					overrides[mutation.Service] = w.runSource(source, w.servicesFolder)
				end
				return overrides
			end,
			config = {
				VehicleWeapons = function(section)
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.Weapon = world.Services.VehicleWeaponService
		world.Projectile = world.Services.ProjectileService
		world.spy = { calls = {} }
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.spy.calls, req)
			return original(req)
		end
		return world
	end

	local function ticks(world)
		return world.Config.Aircraft.Check.ViolationTicks
	end

	local function angleFromAxis(world, weaponId, velocity)
		local mount = world.Config.VehicleWeapons[weaponId].Mount
		local pitch = math.rad(mount.ConeAxisPitch)
		local axis = Vector3.new(0, math.sin(pitch), -math.cos(pitch))
		return math.deg(math.acos(math.clamp(velocity.Unit:Dot(axis), -1, 1)))
	end

	local scenarios = {
		groundPad = function(world)
			local pilot = world.addAirPilot("G", {
				position = Vector3.new(AircraftWorld.GROUND_STAND.x, 21, AircraftWorld.GROUND_STAND.z),
			})
			local _, code = world.Vehicle.summon(pilot, FIGHTER)
			return code
		end,
		unlock = function(world)
			local pilot = world.addAirPilot("U", { unlock = false })
			local _, code = world.Vehicle.summon(pilot, FIGHTER)
			return code
		end,
		altitude = function(world)
			local jet = world.addAircraft({ Position = START })
			world.moveVehicle(jet.Vehicle, Vector3.new(0, 20 + 900, 0)) -- 한 틱에 최고 고도 + 여유 초과
			world.stepAircraft()
			return world.Vehicle.getCounters().Forced.Altitude or 0
		end,
		speed = function(world)
			local jet = world.addAircraft({ Position = START })
			world.moveVehicle(jet.Vehicle, START + Vector3.new(0, 0, -3000)) -- 순간 이동
			for _ = 1, ticks(world) do
				world.stepAircraft()
			end
			return world.Vehicle.getCounters().Forced.Speed or 0
		end,
		crash = function(world)
			local jet = world.addAircraft({ Position = Vector3.new(0, 24, 0) })
			world.flyAircraft(jet.Vehicle, Vector3.new(0, 0, -150), 0.25)
			world.crashAircraft(jet.Vehicle)
			world.stepAircraft()
			return world.Vehicle.getCounters().Crashes
		end,
		release = function(world)
			local jet = world.addAircraft({ Position = START })
			world.moveVehicle(jet.Vehicle, START + Vector3.new(0, 0, -3000))
			for _ = 1, ticks(world) do
				world.stepAircraft()
			end
			return world.seatOf(jet.Player) == nil
		end,
		passenger = function(world)
			local driven = world.addAircraft({ VehicleId = "Mil_Heli_T1", Position = START })
			world.advance(1)
			local rider = world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
			world.fireVehicle(rider.Player, 1, FORWARD)
			return #world.spy.calls
		end,
		-- 전투기 기관포를 방위 30°·고각 30° 로 쏜 방향이 원뿔 축에서 몇 도인가(반올림)
		cone = function(world)
			local driven = world.addAircraft({ Position = START })
			world.advance(1)
			local yaw, pitch = math.rad(30), math.rad(30)
			world.fireVehicle(
				driven.Player,
				1,
				Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch))
			)
			return math.floor(angleFromAxis(world, "VWpn_AutoCannon_T1", world.spy.calls[1].Velocity) + 0.5)
		end,
	}

	-- { 이름, 시나리오, 원본 기대값, 변이 목록 }
	local mutants = {
		{
			"Air 패드 검사 삭제",
			"groundPad",
			"NoPad",
			{
				{
					Service = "VehicleService",
					Edits = { { "Kind = pad.Kind,", 'Kind = "Air",' } },
				},
			},
		},
		{
			"해금 검사 삭제",
			"unlock",
			"NotUnlocked",
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"local unlocked = vehicleId ~= nil and shopService ~= nil and shopService.isUnlocked(player, vehicleId) == true",
							"local unlocked = true",
						},
					},
				},
			},
		},
		{
			"고도 한계 삭제",
			"altitude",
			1,
			{
				{
					Service = "VehicleService",
					Edits = { { "BaseY = groundY,\n\t\t\t\tHalf = half,", "Half = half," } },
				},
			},
		},
		{
			"3차원 속도 점검 삭제",
			"speed",
			1,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"MaxSpeed = AircraftDrive.maxSpeed3D(air.Model, air.Stats, scale),",
							"MaxSpeed = 1e9,",
						},
					},
				},
			},
		},
		{
			"탑승 때 점검 시작 삭제",
			"speed",
			1,
			{
				{
					Service = "VehicleService",
					Edits = { { "\t\tstartAirSamples(record, serverNow())\n", "" } },
				},
			},
		},
		{
			"충돌 피해 삭제",
			"crash",
			1,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"if result.Impact and not Config.Debug.Aircraft.DisableCrashDamage then",
							"if false then",
						},
					},
				},
			},
		},
		{
			"강제 정지 뒤 운전자 해제 삭제",
			"release",
			true,
			{
				{
					Service = "VehicleService",
					Edits = { { "if not ejectPlayer(driver, EXIT_CHECK) then", "if false then" } },
				},
			},
		},
		{
			"승객 사격 허용",
			"passenger",
			0,
			{
				{
					Service = "VehicleWeaponService",
					Edits = { { "DriverOnly = Config.Projectile.Vehicle.DriverOnly,", "DriverOnly = false," } },
				},
			},
		},
		{
			"고정 포 조준 원뿔 자르기 삭제",
			"cone",
			6,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"VehicleWeapon.clamp(isTurretWeapon(weaponId), wcfg.Mount,",
							"(function(_turret, _mount, dir) local yaw, pitch = VehicleWeapon.anglesOf(dir) return { Dir = dir, Yaw = yaw, Pitch = pitch, Clamped = false } end)(isTurretWeapon(weaponId), wcfg.Mount,",
						},
					},
				},
			},
		},
		{
			"clamp 가 항상 포탑 분기",
			"cone",
			6,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"VehicleWeapon.clamp(isTurretWeapon(weaponId), wcfg.Mount,",
							"VehicleWeapon.clamp(true, wcfg.Mount,",
						},
					},
				},
			},
		},
	}

	t.describe("원본은 기대값을 만든다(변이 시험의 기준선)", function()
		for _, mutant in mutants do
			local name, scenario, expected = table.unpack(mutant, 1, 3)
			t.test(name .. ": " .. scenario, function()
				expect(scenarios[scenario](newWorld())).toBe(expected)
			end)
		end
	end)

	t.describe("핵심 줄을 망가뜨린 변이체는 다른 결과를 낸다(스펙이 잡는다)", function()
		for _, mutant in mutants do
			local name, scenario, expected, mutations = table.unpack(mutant, 1, 4)
			t.test(name, function()
				expect(scenarios[scenario](newWorld(mutations))).never.toBe(expected)
			end)
		end
	end)
end
