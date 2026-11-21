--!nonstrict
-- D-400 서버 연결부 변이 시험: 핵심 줄을 일부러 망가뜨린 AirLockService·VehicleWeaponService(공중 표적 유도탄 발사)·AircraftWarningService(락온 경고) 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, air_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--    1 피아 검사 삭제(같은 클랜도 고정)                     → 같은 클랜 조종사가 고정된다
--    2 탄 검사 삭제                                          → 공중 표적 유도탄이 없는 기종도 선택이 먹힌다
--    3 선택 만료 삭제                                        → 클라이언트가 끊겨도 고정이 남는다
--    4 고정 완료 검사 삭제(고정 중도 발사 표적)               → 고정 중인 표적이 발사 표적이 된다
--    5 비행 중 검사 삭제                                      → 땅 위 괴수도 고정된다
--    6 하차 해제 삭제                                         → 내려도 고정 기록이 남는다
--    7 인자 검증 삭제                                         → 표적을 끼워 보낸 선택 알림도 받는다
--    8 경고가 고정 완료를 안 본다                             → 고정 중에도 락온 경고가 간다
--    9 발사가 고정 표적을 안 읽는다 / 선회 한도·수명·경로 길이·서버 연출을 안 쓴다 → 유도탄이 표적을 안 쫓거나 설정 값이 빠진다
--   10 락온 경고를 안 보낸다                                  → 표적 조종사가 경고를 못 받는다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local LockConfig = t.load("shared/Config/AirLock")

	local SOURCE = {
		AirLockService = "src/server/Services/AirLockService.luau",
		VehicleWeaponService = "src/server/Services/VehicleWeaponService.luau",
		AircraftWarningService = "src/server/Services/AircraftWarningService.luau",
	}
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
		"FlareService",
		"AirLockService",
		"AircraftWarningService",
	}
	local HUNTER, PLAIN = "Eq_Fighter_11", "Mil_Fighter_T1"
	local SELECT = "AirLockSelect"
	local WARN = Names.Remote.AircraftWarningLock
	local START = Vector3.new(0, 120, 0)
	local AHEAD = Vector3.new(0, 120, -1000)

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
		world.Lock = world.Services.AirLockService
		world.requests = {}
		local projectile = world.Services.ProjectileService
		local original = projectile.spawn
		projectile.spawn = function(req)
			table.insert(world.requests, req)
			return original(req)
		end
		return world
	end

	local function aircraft(world, vehicleId, position)
		local driven = world.addAircraft({ VehicleId = vehicleId or HUNTER, Position = position or START })
		expect(driven.Seated).toBe(true)
		return driven
	end

	-- 선택 알림을 SendInterval 마다 보내며 seconds 만큼 흘린다
	local function hold(world, pilot, seconds)
		local elapsed, sinceSend = 0, math.huge
		while elapsed < seconds do
			if sinceSend >= LockConfig.Ui.SendInterval then
				world.fireEvent(pilot.Player, SELECT, true)
				sinceSend = 0
			end
			local step = LockConfig.ScanInterval + 0.01
			world.step(step)
			elapsed += step
			sinceSend += step
		end
	end

	local function locked(world, pilot)
		hold(world, pilot, LockConfig.LockSeconds + 0.6)
		return pilot
	end

	local function fire(world, pilot)
		world.fireEvent(pilot.Player, "VehicleFire", 3, Vector3.new(0, 0, -1), world.serverTime, 1)
		return world.requests[#world.requests]
	end

	local scenarios = {
		-- 같은 클랜 적: 고정되는가
		ally = function(world)
			world.Services.RelationService.setClanResolver(function()
				return true
			end)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			return world.Lock.lockedTarget(pilot.Vehicle) ~= nil
		end,
		-- 공중 표적 유도탄이 없는 기종: 선택이 기록되는가
		noAmmo = function(world)
			local pilot = aircraft(world, PLAIN)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			return world.Lock.getState(pilot.Player) ~= nil
		end,
		-- 선택 알림을 한 번만 보내고 끊김: 고정이 남는가
		expiry = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			world.fireEvent(pilot.Player, SELECT, true)
			world.step(LockConfig.SelectExpireSeconds + 1.5)
			return world.Lock.getState(pilot.Player) ~= nil
		end,
		-- 고정 중(아직 완료 전): 발사 표적이 되는가
		acquiringIsTarget = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds * 0.5)
			return world.Lock.lockedTarget(pilot.Vehicle) ~= nil
		end,
		-- 날지 않는 괴수: 고정되는가
		walkingMonster = function(world)
			local pilot = aircraft(world)
			world.addTarget({ Kind = "Monster", Position = AHEAD, Health = 20000, BodySize = { 6, 6, 6 } })
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			return world.Lock.lockedTarget(pilot.Vehicle) ~= nil
		end,
		-- 하차 직후(스캔 전): 기록이 남는가
		eject = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			world.Services.VehicleService.eject(pilot.Player, "Test")
			return world.Lock.getState(pilot.Player) ~= nil
		end,
		-- 표적을 끼워 보낸 선택 알림: 받는가
		validator = function(world)
			local pilot = aircraft(world)
			world.fireEvent(pilot.Player, SELECT, true, aircraft(world, PLAIN, AHEAD).Vehicle)
			return world.Lock.getCounters().Selected
		end,
		-- 고정 중(완료 전)에 표적 조종사에게 락온 경고가 가는가
		warnWhileAcquiring = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds * 0.5)
			world.step(0.4)
			return #world.fireClientLog(WARN)
		end,
		-- 고정 완료 뒤 표적 조종사가 락온 경고를 받는가
		warnWhenLocked = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			world.step(0.4)
			return #world.fireClientLog(WARN) >= 1
		end,
		-- 고정 뒤 발사 요청의 표적·선회·수명·경로 길이·서버 연출
		homing = function(world)
			local pilot = locked(world, aircraft(world))
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			return fire(world, pilot).HomingTarget ~= nil
		end,
		turnRate = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			local request = fire(world, pilot)
			return request.HomingTurnRate == world.Config.VehicleWeapons[request.WeaponId].AirLock.TurnRate
		end,
		lifetime = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			local request = fire(world, pilot)
			return request.Lifetime == world.Config.VehicleWeapons[request.WeaponId].AirLock.Lifetime
		end,
		pathRange = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			local request = fire(world, pilot)
			return request.MaxRange == world.Config.VehicleWeapons[request.WeaponId].AirLock.PathRange
		end,
		serverVisual = function(world)
			local pilot = aircraft(world)
			aircraft(world, PLAIN, AHEAD)
			hold(world, pilot, LockConfig.LockSeconds + 0.6)
			return fire(world, pilot).ServerVisual == true
		end,
	}

	-- { 이름, 시나리오, 원본 기대값, 변이 목록 }
	local mutants = {
		{
			"피아 검사 삭제(같은 클랜도 고정)",
			"ally",
			false,
			{
				{
					Service = "AirLockService",
					Edits = {
						{
							"local allowed = if relation ~= nil then relation.canDamage(player, target.Owner) else true",
							"local allowed = true",
						},
					},
				},
			},
		},
		{
			"탄 검사 삭제",
			"noAmmo",
			false,
			{
				{
					Service = "AirLockService",
					Edits = {
						{ "if weaponId == nil then", "if false then" },
						{ "or weaponId == nil", "or false" },
					},
				},
			},
		},
		{
			"선택 만료 삭제",
			"expiry",
			false,
			{
				{
					Service = "AirLockService",
					Edits = {
						{
							"or now - record.SelectedAt > Config.AirLock.SelectExpireSeconds",
							"or false",
						},
					},
				},
			},
		},
		{
			"고정 완료 검사 삭제(고정 중도 발사 표적)",
			"acquiringIsTarget",
			false,
			{
				{
					Service = "AirLockService",
					Edits = { { "\t\t\tand record.State.Locked\n", "" } },
				},
			},
		},
		{
			"비행 중 검사 삭제(땅 위 괴수도 고정)",
			"walkingMonster",
			false,
			{
				{
					Service = "AirLockService",
					Edits = {
						{
							"if character:GetAttribute(Names.Attr.MonsterFlying) == true then",
							"if true then",
						},
					},
				},
			},
		},
		{
			"하차 해제 삭제",
			"eject",
			false,
			{
				{
					Service = "AirLockService",
					Edits = {
						{
							"if role == ROLE_DRIVER and record ~= nil and record.Vehicle == vehicle then",
							"if false then",
						},
					},
				},
			},
		},
		{
			"인자 검증 삭제",
			"validator",
			0,
			{
				{
					Service = "AirLockService",
					Edits = {
						{
							'return select("#", ...) == 1 and type((...)) == "boolean"',
							"return true",
						},
					},
				},
			},
		},
		{
			"경고가 고정 완료를 안 본다",
			"warnWhileAcquiring",
			0,
			{
				{
					Service = "AirLockService",
					Edits = {
						{
							"if record.State.Locked and record.Target == target then",
							"if record.Target == target then",
						},
					},
				},
			},
		},
		{
			"락온 경고를 안 보낸다",
			"warnWhenLocked",
			true,
			{
				{
					Service = "AircraftWarningService",
					Edits = {
						{
							"local lockers = if lockService ~= nil then lockService.getLockersOf(vehicle) else 0",
							"local lockers = 0",
						},
					},
				},
			},
		},
		{
			"발사가 고정 표적을 안 읽는다",
			"homing",
			true,
			{
				{
					Service = "VehicleWeaponService",
					Edits = { { "homingTarget = airLockService.lockedTarget(vehicle)", "homingTarget = nil" } },
				},
			},
		},
		{
			"발사가 선회 한도를 안 쓴다",
			"turnRate",
			true,
			{
				{
					Service = "VehicleWeaponService",
					Edits = { { "then airLockCfg.TurnRate", "then airLockCfg.Lifetime" } },
				},
			},
		},
		{
			"발사가 수명을 안 쓴다",
			"lifetime",
			true,
			{
				{
					Service = "VehicleWeaponService",
					Edits = { { "\tif airLocked then\n\t\ttargetedLifetime = airLockCfg.Lifetime\n\tend\n", "" } },
				},
			},
		},
		{
			"발사가 경로 길이를 안 쓴다",
			"pathRange",
			true,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{ "elseif airLocked then airLockCfg.PathRange else spec.MaxRange", "else spec.MaxRange" },
					},
				},
			},
		},
		{
			"발사가 서버 연출을 안 쓴다",
			"serverVisual",
			true,
			{
				{
					Service = "VehicleWeaponService",
					Edits = { { 'release == "Drop" or airLocked,', 'release == "Drop",' } },
				},
			},
		},
	}

	t.describe("원본: 모든 시나리오가 기대값과 같다", function()
		for _, case in mutants do
			t.test(case[1] .. " — 원본", function()
				local world = newWorld(nil)
				expect(scenarios[case[2]](world)).toBe(case[3])
			end)
		end
	end)

	t.describe("변이체: 같은 시나리오에서 원본과 달라진다", function()
		for _, case in mutants do
			t.test("변이를 잡는다: " .. case[1], function()
				local world = newWorld(case[4])
				expect(scenarios[case[2]](world) ~= case[3]).toBe(true)
			end)
		end
	end)
end
