--!nonstrict
-- VehicleService 서버 항공 충돌 추정 시뮬레이션 스펙(실제 VehicleService·CombatService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6c.md §3.6 항공 점검 틱 ②, D-164.
-- 사양 문장: "서버 권한: 데미지는 서버에서만 확정" / 차량 파괴는 6a(내구도 0 → Destroyed·탑승자 처리). 충돌은 클라이언트 물리라서 서버가 점검 틱 사이의 속도 급감으로 추정하고
--   피해는 CombatService.applyDamage(Kind = Environment)로만 준다 → 지면 직격 속도 급감은 내구도를 깎고(Damaged 시그널), 안전 한도 안의 착륙·제동은 무피해, 치명 충돌은 파괴와 탑승자 처리, 운전자 없는 기체는 추정하지 않는다.
-- 순수 충돌 계산(허용 변화량·손실·쿨다운)은 aircraftcrash.spec. 여기서는 연결부가 서버가 본 속도 표본을 어떻게 넘기고 결과를 적용하는가를 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local START = Vector3.new(0, 120, 0)
	local LOW = Vector3.new(0, 24, 0) -- 지면(20) 위 낮은 곳(활주·착륙)
	local FIGHTER = "Mil_Fighter_T1"

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
			aircraft = true,
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.Combat = world.Services.CombatService
		world.cfg = world.Config.Aircraft
		world.damaged, world.destroyedLog = {}, {}
		world.Combat.Damaged:Connect(function(...)
			table.insert(world.damaged, { ... })
		end)
		world.Vehicle.Destroyed:Connect(function(...)
			table.insert(world.destroyedLog, { ... })
		end)
		return world
	end

	-- 전투기 한 대(운전자 포함)가 속도 velocity 로 날고 있는 상태(표본 하나를 쌓는다)
	local function flying(world, velocity, position)
		local jet = world.addAircraft({ VehicleId = FIGHTER, Position = position or START })
		world.flyAircraft(jet.Vehicle, velocity, world.cfg.Check.CheckInterval)
		return jet
	end

	-- 한 점검 구간 동안의 예상 피해(순수 규칙을 따로 풀어 쓴 독립 계산): 이전 속도 → 현재 속도
	local function expectedDamage(world, from, to)
		local stats = world.cfg.Stats[FIGHTER]
		local crash = world.cfg.Crash
		local dt = world.cfg.Check.CheckInterval
		local maxDecel = math.max(stats.Brake, stats.Deceleration, stats.GroundFriction)
		local turn = math.rad(math.max(stats.PitchRate, stats.TurnRate))
		local allow = crash.AllowanceFactor * dt * (maxDecel + from.Magnitude * turn)
		local horizontalFrom = Vector3.new(from.X, 0, from.Z).Magnitude
		local horizontalTo = Vector3.new(to.X, 0, to.Z).Magnitude
		local lossH = math.max(0, horizontalFrom - horizontalTo - allow)
		local rawV = 0
		if from.Y < 0 then
			rawV = math.max(0, -from.Y - math.max(0, -to.Y))
		elseif from.Y > 0 then
			rawV = math.max(0, from.Y - math.max(0, to.Y))
		end
		local lossV = math.max(0, rawV - allow)
		local severity = math.max(0, lossH - crash.SafeHorizontalLoss) + math.max(0, lossV - crash.SafeVerticalLoss)
		return severity * crash.DamagePerSpeed
	end

	t.describe("피해가 없는 경우(오탐 없음)", function()
		t.test(
			"정상 제동 착륙: 활주 속도를 브레이크 한도로 줄이고 접지해도 피해가 없다",
			function()
				local world = newWorld()
				local jet = flying(world, Vector3.new(0, 0, -100), LOW)
				local brake = world.cfg.Stats[FIGHTER].Brake * world.cfg.Check.CheckInterval
				local speed = 100
				while speed > 0 do
					speed = math.max(0, speed - brake)
					world.setVelocity(jet.Vehicle, Vector3.new(0, 0, -speed))
					world.stepAircraft()
				end
				world.crashAircraft(jet.Vehicle) -- 완전히 멈춤(이미 0)
				world.stepAircraft()
				expect(world.Vehicle.getCounters().Crashes).toBe(0)
				expect(#world.damaged).toBe(0)
				expect(jet.vehicleHealth()).toBe(world.Config.Vehicle.Stats[FIGHTER].MaxHealth)
			end
		)

		t.test(
			"정상 착륙: 하강 속도(안전 한도 안)에서 접지해 수직 속도가 0 이 되어도 피해가 없다",
			function()
				local world = newWorld()
				local down = world.cfg.Crash.SafeVerticalLoss * 0.8
				local jet = flying(world, Vector3.new(0, -down, -60), LOW)
				world.setVelocity(jet.Vehicle, Vector3.new(0, 0, -60))
				world.stepAircraft()
				expect(world.Vehicle.getCounters().Crashes).toBe(0)
				expect(#world.damaged).toBe(0)
			end
		)

		t.test(
			"급강하 회복: 아래로 빠르게 가던 기체가 기수를 들어도(아직 아래로 가는 중) 피해가 없다",
			function()
				local world = newWorld()
				local jet = flying(world, Vector3.new(0, -180, -100))
				world.setVelocity(jet.Vehicle, Vector3.new(0, -120, -100)) -- 수직 속도가 줄었지만 여전히 아래
				world.stepAircraft()
				expect(world.Vehicle.getCounters().Crashes).toBe(0)
			end
		)

		t.test("이륙 활주: 속도가 늘기만 하는 구간은 충돌이 아니다", function()
			local world = newWorld()
			local jet = world.addAircraft({ Position = LOW })
			for speed = 20, 140, 20 do
				world.setVelocity(jet.Vehicle, Vector3.new(0, 0, -speed))
				world.stepAircraft()
			end
			expect(world.Vehicle.getCounters().Crashes).toBe(0)
			expect(#world.damaged).toBe(0)
		end)

		t.test(
			"운전자가 없는 기체는 충돌을 추정하지 않는다(피해 없음·카운터 없음)",
			function()
				local world = newWorld()
				local empty = world.addAircraft({ Driver = false, Position = START })
				world.flyAircraft(empty.Model, Vector3.new(0, 0, -150), 1)
				world.crashAircraft(empty.Model)
				world.stepAircraft(1)
				expect(world.Vehicle.getCounters().Crashes).toBe(0)
				expect(world.Vehicle.getCounters().AirChecks).toBe(0)
				expect(empty.vehicleHealth()).toBe(world.Config.Vehicle.Stats[FIGHTER].MaxHealth)
			end
		)
	end)

	t.describe("충돌 피해(Environment)", function()
		t.test(
			"지면 직격으로 속도가 한 번에 0 이 되면 내구도가 예상 피해만큼 깎이고 Damaged 시그널이 온다(Kind Environment)",
			function()
				local world = newWorld()
				local velocity = Vector3.new(0, 0, -150)
				local jet = flying(world, velocity, LOW)
				local before = jet.vehicleHealth()
				world.crashAircraft(jet.Vehicle)
				world.stepAircraft()
				local damage = expectedDamage(world, velocity, Vector3.zero)
				expect(damage).toBeGreaterThan(0)
				expect(damage).toBeLessThan(before) -- 이 시나리오는 파괴 직전이 아니라 중상
				expect(jet.vehicleHealth()).toBeNear(before - damage, 1e-6)
				local counters = world.Vehicle.getCounters()
				expect(counters.Crashes).toBe(1)
				expect(counters.CrashDamage).toBeNear(damage, 1e-6)
				expect(#world.damaged).toBe(1)
				local signal = world.damaged[1]
				expect(signal[2]).toBe(jet.Vehicle)
				expect(signal[5]).toBe("Environment")
				expect(signal[6].Source).toBe(world.cfg.Crash.Source)
				expect(world.seatOf(jet.Player)).never.toBeNil() -- 살아 있으니 운전자는 그대로
			end
		)

		t.test("피해는 속도 손실에 비례한다: 더 빠른 직격이 더 큰 피해", function()
			local damages = {}
			for _, speed in { 110, 130, 150 } do
				local world = newWorld()
				local jet = flying(world, Vector3.new(0, 0, -speed), LOW)
				world.crashAircraft(jet.Vehicle)
				world.stepAircraft()
				table.insert(damages, world.Vehicle.getCounters().CrashDamage)
			end
			expect(damages[1]).toBeGreaterThan(0)
			expect(damages[2]).toBeGreaterThan(damages[1])
			expect(damages[3]).toBeGreaterThan(damages[2])
		end)

		t.test("수직 직격(아래로 빠르게 가다 지면에 멈춤)도 피해가 있다", function()
			local world = newWorld()
			local velocity = Vector3.new(0, -200, 0)
			local jet = flying(world, velocity)
			world.crashAircraft(jet.Vehicle)
			world.stepAircraft()
			expect(world.Vehicle.getCounters().CrashDamage).toBeNear(
				expectedDamage(world, velocity, Vector3.zero),
				1e-6
			)
			expect(world.Vehicle.getCounters().Crashes).toBe(1)
		end)

		t.test(
			"반복 쿨다운(RepeatCooldown) 안의 추가 충돌은 무시하고 그 뒤에는 다시 센다",
			function()
				local world = newWorld()
				local velocity = Vector3.new(0, 0, -120)
				local jet = flying(world, velocity, LOW)
				world.crashAircraft(jet.Vehicle)
				world.stepAircraft() -- 첫 충돌
				expect(world.Vehicle.getCounters().Crashes).toBe(1)
				world.setVelocity(jet.Vehicle, velocity)
				world.stepAircraft()
				world.crashAircraft(jet.Vehicle)
				world.stepAircraft() -- 쿨다운(0.75 초) 안의 두 번째 충돌 = 0.5 초 뒤
				expect(world.Vehicle.getCounters().Crashes).toBe(1)
				world.setVelocity(jet.Vehicle, velocity)
				world.stepAircraft()
				world.crashAircraft(jet.Vehicle)
				world.stepAircraft() -- 쿨다운이 지난 뒤
				expect(world.Vehicle.getCounters().Crashes).toBe(2)
				expect(#world.damaged).toBe(2)
			end
		)
	end)

	t.describe("치명 충돌 → 파괴(6a 파괴 경로)", function()
		t.test(
			"속도가 가장 빠른 직격은 내구도 0 으로 파괴되고 운전자는 6a 규칙대로 처리된다",
			function()
				local world = newWorld()
				local velocity = Vector3.new(0, -80, -210)
				local jet = flying(world, velocity)
				local exits = {}
				world.Vehicle.Exited:Connect(function(...)
					table.insert(exits, { ... })
				end)
				world.crashAircraft(jet.Vehicle)
				world.stepAircraft()
				expect(jet.vehicleHealth()).toBe(0)
				expect(world.Vehicle.getVehicleInfo(jet.Vehicle).Alive).toBe(false)
				expect(#world.destroyedLog).toBe(1)
				expect(world.destroyedLog[1][1]).toBe(jet.Vehicle)
				expect(world.destroyedLog[1][2]).toBeNil() -- 공격자 없음(환경)
				expect(world.Vehicle.getCounters().Destroyed).toBe(1)
				expect(jet.lost()).toBeGreaterThan(0) -- 운전자도 6a 파괴 규칙(Kill)으로 피해를 받았다
				expect(world.seatOf(jet.Player)).toBeNil()
				expect(#exits).toBe(1)
				expect(exits[1][3]).toBe("Driver")
			end
		)

		t.test("파괴된 기체는 더 이상 점검·충돌 추정하지 않는다", function()
			local world = newWorld()
			local jet = flying(world, Vector3.new(0, -80, -210))
			world.crashAircraft(jet.Vehicle)
			world.stepAircraft()
			local checks = world.Vehicle.getCounters().AirChecks
			local crashes = world.Vehicle.getCounters().Crashes
			world.stepAircraft(2)
			expect(world.Vehicle.getCounters().AirChecks).toBe(checks)
			expect(world.Vehicle.getCounters().Crashes).toBe(crashes)
		end)
	end)

	t.describe("끄는 스위치", function()
		t.test("Debug.Aircraft.DisableCrashDamage = true 면 치명 충돌도 피해가 없다", function()
			local world = newWorld({
				Debug = function(section)
					section.Aircraft.DisableCrashDamage = true
				end,
			})
			local jet = flying(world, Vector3.new(0, -80, -210))
			world.crashAircraft(jet.Vehicle)
			world.stepAircraft()
			expect(jet.vehicleHealth()).toBe(world.Config.Vehicle.Stats[FIGHTER].MaxHealth)
			expect(world.Vehicle.getCounters().Crashes).toBe(0)
			expect(world.Vehicle.getCounters().CrashDamage).toBe(0)
			expect(#world.damaged).toBe(0)
		end)

		t.test("Config.Aircraft.Crash.Enabled = false 면 충돌을 추정하지 않는다", function()
			local world = newWorld({
				Aircraft = function(section)
					section.Crash.Enabled = false
				end,
			})
			local jet = flying(world, Vector3.new(0, -80, -210))
			world.crashAircraft(jet.Vehicle)
			world.stepAircraft()
			expect(world.Vehicle.getCounters().Crashes).toBe(0)
			expect(jet.vehicleHealth()).toBe(world.Config.Vehicle.Stats[FIGHTER].MaxHealth)
		end)
	end)
end
