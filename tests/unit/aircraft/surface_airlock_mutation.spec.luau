--!nonstrict
-- D-401 지대공 유도탄 변이 시험 + 순수 규칙 시험(Logic/GroundWeaponSwitch·Logic/AirLock.configFor).
-- 핵심 줄을 일부러 망가뜨린 서비스·순수 모듈 사본이 같은 시나리오에서 원본과 달라지는지 확인한다(원본은 기대값과 같아야 한다).
--   1 원뿔 축이 포탑 방향이 아니라 차체 앞                    → 포탑을 돌려 겨눈 표적이 고정되지 않는다
--   2 무기별 고정 조건(거리 등)을 무시                          → 전투기 거리(2200)를 넘는 표적이 고정되지 않는다
--   3 표적 후보에서 항공기 검사 삭제                            → 땅 위 지상 차량도 고정된다
--   4 발사 프로필 경로(순항)를 지대공 유도탄에도 씀            → 유도탄이 순항 경로로 나간다
--   5 순수: 무기 전환이 운전석·지상·슬롯 조건을 안 본다 / configFor 가 덮어쓰지 않는다
local ServiceWorld = require("../../support/ServiceWorld")
local Mutate = require("../../support/Mutate")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local LockConfig = t.load("shared/Config/AirLock")
	local AirLock = t.load("shared/Logic/AirLock")
	local GroundWeaponSwitch = t.load("shared/Logic/GroundWeaponSwitch")
	local SwitchConfig = t.load("shared/Config/GroundWeaponSwitch")
	local Strings = t.load("shared/Config/Strings")

	local SOURCE = {
		AirLockService = "src/server/Services/AirLockService.luau",
		VehicleWeaponService = "src/server/Services/VehicleWeaponService.luau",
	}
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehiclePreparationService",
		"VehicleWeaponService",
		"FlareService",
		"AirLockService",
		"AircraftWarningService",
	}
	local PATRIOT, PLAIN, TANK = "Eq_Launcher_07", "Mil_Fighter_T1", "Mil_Tank_T1"
	local SELECT = "AirLockSelect"
	local START = Vector3.new(0, 22, 0)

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

	local function vehicle(world, vehicleId, position)
		local driven = world.addAircraft({ VehicleId = vehicleId, Position = position })
		expect(driven.Seated).toBe(true)
		return driven
	end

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

	local function lockSeconds()
		return LockConfig.LockSeconds + 0.6
	end

	local function aimTurret(world, pilot, yaw)
		local y = math.rad(yaw)
		local direction = Vector3.new(math.sin(y), 0, -math.cos(y))
		for _ = 1, 120 do
			world.step(world.Config.Projectile.Vehicle.AimSendIntervalMin + 0.05)
			world.fireEvent(pilot.Player, Names.Remote.VehicleAim, direction)
			if math.abs((pilot.Vehicle:GetAttribute(Names.Attr.TurretYaw) or 0) - yaw) < 0.5 then
				break
			end
		end
	end

	local scenarios = {
		-- 포탑을 40° 돌려 겨눈 표적(옆 40°): 고정되는가
		turretAxis = function(world)
			local pilot = vehicle(world, PATRIOT, START)
			local radians = math.rad(40)
			vehicle(world, PLAIN, Vector3.new(math.sin(radians) * 1500, 120, -math.cos(radians) * 1500))
			aimTurret(world, pilot, 40)
			hold(world, pilot, lockSeconds())
			return world.Lock.lockedTarget(pilot.Vehicle) ~= nil
		end,
		-- 전투기 거리(2200)를 넘는 2800 의 정면 표적: 고정되는가
		range = function(world)
			local pilot = vehicle(world, PATRIOT, START)
			vehicle(world, PLAIN, Vector3.new(0, 120, -2800))
			hold(world, pilot, lockSeconds())
			return world.Lock.lockedTarget(pilot.Vehicle) ~= nil
		end,
		-- 정면 1000 의 지상 차량(전차, 사람이 탐): 고정되는가(항공기가 아니라서 고정되면 안 된다)
		groundTarget = function(world)
			local pilot = vehicle(world, PATRIOT, START)
			vehicle(world, TANK, Vector3.new(0, 22, -1000))
			hold(world, pilot, lockSeconds())
			return world.Lock.lockedTarget(pilot.Vehicle) ~= nil
		end,
		-- 전개한 뒤 고정하고 쏜 지대공 유도탄의 경로 종류
		launchPath = function(world)
			local pilot = vehicle(world, PATRIOT, START)
			vehicle(world, PLAIN, Vector3.new(0, 120, -1000))
			world.advance(1)
			world.fireEvent(pilot.Player, "VehiclePrepare", true)
			world.stepFrames(125, 1 / 30)
			world.fireEvent(pilot.Player, "VehiclePrepare", false)
			hold(world, pilot, lockSeconds())
			world.fireEvent(pilot.Player, "VehicleFire", 2, Vector3.new(0, 0, -1), world.serverTime, 1)
			local request = world.requests[#world.requests]
			return request ~= nil and request.LaunchPath == nil and request.HomingTarget ~= nil
		end,
	}

	-- { 이름, 시나리오, 원본 기대값, 변이 목록 }
	local mutants = {
		{
			"원뿔 축이 포탑이 아니라 차체 앞",
			"turretAxis",
			true,
			{
				{
					Service = "AirLockService",
					Edits = { { "if info ~= nil and info.Turret == true then", "if false then" } },
				},
			},
		},
		{
			"무기별 고정 조건을 무시(기본 Config.AirLock 만 씀)",
			"range",
			true,
			{
				{
					Service = "AirLockService",
					Edits = {
						{
							"AirLock.configFor(Config.AirLock, if weaponCfg ~= nil then weaponCfg.AirLock else nil)",
							"Config.AirLock",
						},
					},
				},
			},
		},
		{
			"표적 후보에서 항공기 검사 삭제",
			"groundTarget",
			false,
			{
				{
					Service = "AirLockService",
					Edits = { { "pilotVehicleOf(other, true)", "pilotVehicleOf(other, false)" } },
				},
			},
		},
		{
			"지대공 유도탄에도 발사 프로필 경로를 씀",
			"launchPath",
			true,
			{
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"local launchPath: string? = if airLockCfg ~= nil\n\t\tthen nil\n\t\telseif",
							"local launchPath: string? = if false\n\t\tthen nil\n\t\telseif",
						},
					},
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

	----------------------------------------------------------------------
	-- 순수 규칙
	----------------------------------------------------------------------

	local function switchBattery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			local cfg = { Enabled = true }
			local good = { Role = "Driver", Class = "Ground", SlotCount = 2, Touch = false }
			local function with(patch)
				local copy = table.clone(good)
				for key, value in patch do
					copy[key] = value
				end
				return copy
			end
			check("조건이 맞으면 동작", module.available(cfg, good) == true)
			check("꺼진 설정", module.available({ Enabled = false }, good) == false)
			check("설정 없음", module.available(nil, good) == false)
			check("승객석", module.available(cfg, with({ Role = "Passenger" })) == false)
			check("좌석 없음", module.available(cfg, { Class = "Ground", SlotCount = 2 }) == false)
			check("항공기", module.available(cfg, with({ Class = "Air" })) == false)
			check("함선", module.available(cfg, with({ Class = "Ship" })) == false)
			check("슬롯 하나", module.available(cfg, with({ SlotCount = 1 })) == false)
			check("슬롯 셋은 동작", module.available(cfg, with({ SlotCount = 3 })) == true)
			check("슬롯 수가 숫자가 아님", module.available(cfg, with({ SlotCount = "2" })) == false)
			check("슬롯 수 NaN", module.available(cfg, with({ SlotCount = 0 / 0 })) == false)
			check("PC 에서는 버튼 없음", module.buttonVisible(cfg, good) == false)
			check("터치 + 조건 → 버튼", module.buttonVisible(cfg, with({ Touch = true })) == true)
			check(
				"터치여도 조건이 안 맞으면 숨김",
				module.buttonVisible(cfg, with({ Touch = true, SlotCount = 1 })) == false
			)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	local function configBattery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			local base = {
				Range = 2200,
				KeepRange = 2500,
				ConeHalfAngle = 8,
				KeepConeHalfAngle = 14,
				LockSeconds = 1.5,
				LossGraceSeconds = 0.5,
				ScanInterval = 0.1,
			}
			local merged = module.configFor(base, { Range = 3200, KeepRange = 3500, TurnRate = 80, Lifetime = 16 })
			check("덮어쓰는 칸", merged.Range == 3200 and merged.KeepRange == 3500)
			check(
				"덮어쓰지 않는 칸은 기본",
				merged.ConeHalfAngle == 8 and merged.LockSeconds == 1.5 and merged.ScanInterval == 0.1
			)
			check(
				"고정 조건이 아닌 칸(선회·수명)은 가져오지 않는다",
				merged.TurnRate == nil and merged.Lifetime == nil
			)
			check("기본 표는 바뀌지 않는다", base.Range == 2200)
			check("표가 아니면 기본 복사", module.configFor(base, nil).Range == 2200)
			check("숫자가 아닌 값은 무시", module.configFor(base, { Range = "far" }).Range == 2200)
			check("NaN 은 무시", module.configFor(base, { Range = 0 / 0 }).Range == 2200)
			check("무한대는 무시", module.configFor(base, { Range = math.huge }).Range == 2200)
			check("복사본이다", module.configFor(base, nil) ~= base)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	t.describe("순수 규칙(원본)", function()
		t.test("Logic/GroundWeaponSwitch 점검 묶음 통과", function()
			expect(switchBattery(GroundWeaponSwitch)).toEqual({})
		end)
		t.test("Logic/AirLock.configFor 점검 묶음 통과", function()
			expect(configBattery(AirLock)).toEqual({})
		end)
		t.test(
			"설정: 무기 전환 키는 Enum.KeyCode 이름이고 항공 키·함선 키와 같은 Q 이며 문구가 있다",
			function()
				expect(type(SwitchConfig.Key)).toBe("string")
				expect(SwitchConfig.Key).toBe("Q")
				expect(SwitchConfig.Ui.TouchWidth >= 44 and SwitchConfig.Ui.Height >= 44).toBe(true)
				expect(type(Strings.GroundWeaponSwitch.Button)).toBe("string")
			end
		)
	end)

	t.describe("순수 규칙 변이를 잡는다", function()
		local SWITCH = "src/shared/Logic/GroundWeaponSwitch.luau"
		local LOCK = "src/shared/Logic/AirLock.luau"
		for _, case in
			{
				{ "운전석 검사 삭제", 'input.Role == "Driver"', "true" },
				{ "지상 차량 검사 삭제", 'input.Class == "Ground"', "true" },
				{
					"슬롯 수 검사를 1 이상으로",
					"(input.SlotCount :: number) >= 2",
					"(input.SlotCount :: number) >= 1",
				},
				{ "꺼진 설정을 무시", "cfg.Enabled ~= true then", "false then" },
				{ "터치 검사 삭제", "input.Touch == true and", "true and" },
			}
		do
			t.test(case[1], function()
				local module = Mutate.load(SWITCH, case[2], case[3])
				expect(#switchBattery(module)).toBeGreaterThan(0)
			end)
		end
		for _, case in
			{
				{ "덮어쓰기 삭제", "merged[key] = value", "merged[key] = merged[key]" },
				{ "유한 검사 삭제", "if isFinite(value) then", "if value ~= nil then" },
				{
					"기본 표를 복사하지 않고 그대로 씀",
					"local merged = table.clone(base)",
					"local merged = base",
				},
			}
		do
			t.test(case[1], function()
				local module = Mutate.load(LOCK, case[2], case[3])
				expect(#configBattery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
