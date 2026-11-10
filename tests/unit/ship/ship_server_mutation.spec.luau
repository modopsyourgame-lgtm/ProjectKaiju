--!nonstrict
-- 7a 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 VehicleService·VehicleWeaponService 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, air_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--    1 Ship 지점 Pads 추가 삭제                 → 부두 끝에서도 함선이 소환되지 않는다(NoPad)
--    2 종류별 범위 삭제(범위가 기본값만 남음)   → 부두 끝에서 닿지 않는다(NoPad)
--    3 항행 불가 점검 삭제                      → 해안에 걸쳐도 강제 정지되지 않는다
--    4 수면 높이 대역 점검 삭제                 → 날아오른 배가 강제 정지되지 않는다
--    5 수평 속도 점검 삭제                      → 순간 이동이 강제 정지되지 않는다
--    6 항모 예외 삭제(모든 이전 차량 교체)      → 전차 소환이 항모를 디스폰한다
--    7 승객 사격 허용                           → 승객도 쏜다
--    8 빈 배 고정 삭제(소환 직후)               → 소환한 빈 배가 고정되지 않는다
--    9 빈 배 고정 삭제(내린 뒤)                 → 내린 배가 고정되지 않는다
--   10 탑승 때 고정 해제 삭제                   → 운전자가 앉아도 배가 고정된 채다
--   11 갑판 하차를 지상 규칙으로 되돌림         → 하차 위치가 물 높이 아래다
--   12 해금 검사 삭제                           → 해금하지 않은 함선도 소환된다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ShipWorld = require("../../support/ShipWorld")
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
	local DESTROYER, CARRIER, TANK = "Mil_Destroyer_T1", "Mil_Carrier_T1", "Mil_Tank_T1"
	local FORWARD = Vector3.new(0, 0, -1)

	-- mutations = { { Service = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } }, ... } 를 소스에 적용한다(없으면 원본)
	local function newWorld(mutations)
		local world = ServiceWorld.new({
			services = SERVICES,
			ship = true,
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
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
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

	local function seaAt(world, x, z)
		return Vector3.new(x, world.hullCenterY(DESTROYER), z)
	end

	local scenarios = {
		-- 부두 끝 선장의 구축함 소환 코드
		pier = function(world)
			local captain = world.addShipCaptain("C")
			local _, code = world.Vehicle.summon(captain, DESTROYER)
			return code
		end,
		unlock = function(world)
			local captain = world.addShipCaptain("U", { unlock = false })
			local _, code = world.Vehicle.summon(captain, DESTROYER)
			return code
		end,
		-- 해안(항행 불가) 연속 틱
		nav = function(world)
			local start = seaAt(world, 560, 300)
			local ship = world.addShip({ Position = start })
			for _ = 1, world.Config.Ship.Check.NavViolationTicks do
				world.moveVehicle(ship.Vehicle, Vector3.new(300, start.Y, 300))
				world.stepShip()
			end
			return world.Vehicle.getCounters().Forced.Nav or 0
		end,
		water = function(world)
			local start = seaAt(world, 900, 300)
			local ship = world.addShip({ Position = start })
			world.moveVehicle(ship.Vehicle, start + Vector3.new(0, 100, 0))
			world.stepShip()
			return world.Vehicle.getCounters().Forced.Water or 0
		end,
		speed = function(world)
			world.setNavigable(true)
			local start = seaAt(world, 900, 300)
			local ship = world.addShip({ Position = start })
			world.moveVehicle(ship.Vehicle, start + Vector3.new(3000, 0, 0))
			for _ = 1, world.Config.Ship.Check.ViolationTicks do
				world.stepShip()
			end
			return world.Vehicle.getCounters().Forced.Speed or 0
		end,
		-- 전차 → 항모 → 전차 소환 뒤 남은 소유 차량 수(항모 예외가 있으면 2)
		carrier = function(world)
			local captain = world.addShipCaptain("C", { unlock = { CARRIER, TANK } })
			local function moveTo(stand)
				world.moveCharacter(captain.Character, Vector3.new(stand.x, 21, stand.z))
			end
			moveTo(ShipWorld.GROUND_STAND)
			world.Vehicle.summon(captain, TANK)
			moveTo(ShipWorld.PIER_STAND)
			world.Vehicle.summon(captain, CARRIER)
			moveTo(ShipWorld.GROUND_STAND)
			world.Vehicle.summon(captain, TANK)
			return #world.Vehicle.getOwnedVehicles(captain)
		end,
		passenger = function(world)
			local driven = world.addShip()
			world.advance(1)
			local rider = world.addTarget({ Kind = "Seated", Vehicle = driven, Seat = "SeatP1", Faction = "Military" })
			world.fireVehicle(rider.Player, 1, FORWARD)
			return #world.spy.calls
		end,
		-- 소환 직후 빈 배의 고정 여부
		anchoredSummon = function(world)
			local captain = world.addShipCaptain("C")
			world.Vehicle.summon(captain, DESTROYER)
			return world.isAnchored(world.vehicles()[1])
		end,
		-- 운전자가 하차한 뒤 배의 고정 여부
		anchoredExit = function(world)
			local ship = world.addShip()
			world.exitVehicle(ship.Player)
			return world.isAnchored(ship.Vehicle)
		end,
		-- 운전석에 앉은 뒤 배의 고정 여부
		anchoredBoard = function(world)
			local captain = world.addShipCaptain("C")
			world.Vehicle.summon(captain, DESTROYER)
			local ship = world.vehicles()[1]
			world.boardVehicle(captain, ship, "SeatDriver")
			return world.isAnchored(ship)
		end,
		-- 하차 위치가 수면 위인가
		deckExit = function(world)
			local ship = world.addShip()
			world.exitVehicle(ship.Player)
			return ship.Player.Character:FindFirstChild("HumanoidRootPart").Position.Y > world.waterY()
		end,
	}

	-- { 이름, 시나리오, 원본 기대값, 변이 목록 }
	local mutants = {
		{
			"Ship 지점 Pads 추가 삭제",
			"pier",
			"Ok",
			{
				{
					Service = "VehicleService",
					Edits = { { "for _, spawn in base.ShipSpawns or {} do", "for _, spawn in {} do" } },
				},
			},
		},
		{
			"종류별 범위 삭제",
			"pier",
			"Ok",
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"VehicleRules.checkSummon(Config.Vehicle, VehiclesData, {",
							"VehicleRules.checkSummon((function() local cfg = table.clone(Config.Vehicle); cfg.Summon = table.clone(cfg.Summon); cfg.Summon.RangeByKind = nil; return cfg end)(), VehiclesData, {",
						},
					},
				},
			},
		},
		{
			"항행 불가 점검 삭제",
			"nav",
			1,
			{
				{
					Service = "VehicleService",
					Edits = {
						{ "navigable = mapService.isNavigable(position.X, position.Z) == true", "navigable = true" },
					},
				},
			},
		},
		{
			"수면 높이 대역 점검 삭제",
			"water",
			1,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"SurfaceY = if waterY ~= nil then ShipDrive.hullCenterY(waterY, ship.Stats, ship.HalfHeight) else nil,",
							"SurfaceY = nil,",
						},
					},
				},
			},
		},
		{
			"수평 속도 점검 삭제",
			"speed",
			1,
			{
				{
					Service = "VehicleService",
					Edits = { { "MaxSpeed = ShipDrive.maxSpeed(ship.Stats, scale),", "MaxSpeed = 1e12," } },
				},
			},
		},
		{
			"항모 예외 삭제",
			"carrier",
			2,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"replaced = VehicleRules.planResummon(VehiclesData, ownedEntries(player.UserId), vehicleId)",
							"for _, entry in ownedEntries(player.UserId) do table.insert(replaced, entry.Key) end",
						},
					},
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
			"빈 배 고정 삭제(소환 직후)",
			"anchoredSummon",
			true,
			{
				{
					Service = "VehicleService",
					Edits = { { "\t\tprimary.Anchored = true", "\t\tprimary.Anchored = false" } },
				},
			},
		},
		{
			"빈 배 고정 삭제(내린 뒤)",
			"anchoredExit",
			true,
			{
				{
					Service = "VehicleService",
					Edits = { { "\t\t\trecord.Primary.Anchored = true", "\t\t\trecord.Primary.Anchored = false" } },
				},
			},
		},
		{
			"탑승 때 고정 해제 삭제",
			"anchoredBoard",
			false,
			{
				{
					Service = "VehicleService",
					Edits = { { "\t\t\trecord.Primary.Anchored = false", "\t\t\trecord.Primary.Anchored = true" } },
				},
			},
		},
		{
			"갑판 하차를 지상 규칙으로 되돌림",
			"deckExit",
			true,
			{
				{
					Service = "VehicleService",
					Edits = { { "\tif record.Ship ~= nil then\n\t\tcandidates", "\tif false then\n\t\tcandidates" } },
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
