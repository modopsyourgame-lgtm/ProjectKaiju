--!nonstrict
-- FlightService 서버 점검(Heartbeat 한 곳, CheckInterval) 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.6, 결정 D-123.
-- 사양: 이동은 클라이언트 물리라 서버의 유일한 방어가 속도·고도 점검이다 → 정상 비행은 착륙시키지 않고, 속도 한도를 연속 ViolationTicks 번 넘기거나 고도가
--   MaxAltitude + AltitudeMargin 을 넘기거나 위치가 유한하지 않으면 강제 착륙(Attribute 해제·마지막 정상 위치로 되돌림·속도 0·이륙 잠금·카운터·로그).
-- 실제 FlightService·MonsterService 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020). 순수 점검 규칙은 flight.spec.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local FLYING = "MonsterFlying"
	local START = Vector3.new(0, 60, 0)

	local function newWorld(config, detectflight)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "MonsterService", "FlightService" },
			detectflight = detectflight or true,
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Flight = world.Services.FlightService
		world.Monster = world.Services.MonsterService
		world.cfg = world.Config.Monster.Flight
		return world
	end

	local function flightConfig(mutate)
		return {
			Monster = function(section)
				mutate(section.Flight)
			end,
		}
	end

	-- 이륙한 항공형 괴수. 돌려주는 값: player, model, 총 속도 한도(점검 한도, 허용 오차 포함)
	local function takeOff(world)
		local player = world.addPlayer("M")
		local model = world.spawnMonster(player, { monsterId = "Bio_Air_T1", position = START })
		world.toggleFlight(player)
		expect(model:GetAttribute(FLYING)).toBe(true)
		local limits = world.load("Shared/Logic/Flight").limits(world.cfg, world.Monster.getStats(player).WalkSpeed)
		world.clearRootWrites(model)
		return player, model, limits.Total * world.cfg.SpeedTolerance
	end

	-- 한 점검 구간(CheckInterval)만큼 시간을 흘리고 직전에 위치를 정한다
	local function checkAt(world, model, position)
		world.moveCharacter(model, position)
		world.step(world.cfg.CheckInterval)
	end

	local function reasons(world)
		local list = {}
		world.Flight.FlightChanged:Connect(function(_, flying, reason)
			table.insert(list, tostring(flying) .. ":" .. reason)
		end)
		return list
	end

	t.describe("정상 비행은 착륙시키지 않는다", function()
		t.test("한도 안의 속도로 오래 날아도 계속 비행 중이고 점검만 쌓인다", function()
			local world = newWorld()
			local player, model, limit = takeOff(world)
			local perCheck = limit * 0.5 * world.cfg.CheckInterval -- 한도의 절반 속도
			for index = 1, 20 do
				checkAt(world, model, START + Vector3.new(perCheck * index, 0, 0))
			end
			expect(world.Flight.isFlying(player)).toBe(true)
			expect(model:GetAttribute(FLYING)).toBe(true)
			expect(world.Flight.getCounters().Checks).toBe(20)
			expect(next(world.Flight.getCounters().Forced)).toBeNil()
		end)

		t.test(
			"제자리 정지·연속 한 번의 순간 끊김(위반 1~2회)은 착륙시키지 않는다",
			function()
				local world = newWorld()
				local player, model, limit = takeOff(world)
				local jump = limit * world.cfg.CheckInterval * 3
				checkAt(world, model, START + Vector3.new(jump, 0, 0)) -- 위반 1
				checkAt(world, model, START + Vector3.new(jump, 0, 0)) -- 위반 2(같은 자리, 경과 시간이 쌓여 속도가 내려간다)
				expect(world.Flight.isFlying(player)).toBe(true)
				checkAt(world, model, START + Vector3.new(jump, 0, 0))
				expect(world.Flight.isFlying(player)).toBe(true)
			end
		)

		t.test(
			"지연으로 위치가 몰려 한 번 위반이 찍혀도 다음 점검의 누적 시간으로 풀린다(착륙 없음)",
			function()
				local world = newWorld()
				local player, model, limit = takeOff(world)
				local perCheck = limit * world.cfg.CheckInterval
				checkAt(world, model, START + Vector3.new(perCheck * 2.5, 0, 0)) -- 한도의 2.5 배 속도(예산 1 구간분 초과): 위반
				checkAt(world, model, START + Vector3.new(perCheck * 2.6, 0, 0)) -- 누적 1.0 초 동안 2.6 × perCheck: 예산 2 구간분 안, 정상
				for _ = 1, 4 do
					checkAt(world, model, START + Vector3.new(perCheck * 2.6, 0, 0))
				end
				expect(world.Flight.isFlying(player)).toBe(true)
				expect(next(world.Flight.getCounters().Forced)).toBeNil()
			end
		)

		t.test(
			"정지 후 따라잡기: 클라이언트 패킷이 StallAllowanceSeconds 이내로 멈췄다 따라붙는 정상 순항은 착륙시키지 않는다",
			function()
				for _, freezeChecks in { 1, 2, 3 } do -- 정지 0.5·1·1.5초(점검 간격 0.5초, 허용 시간 2초 이내)
					local world = newWorld()
					local player, model, limit = takeOff(world)
					local perCheck = 0.64 * limit * world.cfg.CheckInterval -- 한도의 64% 속도(Config 기준 약 100 studs/초)
					for index = 1, 4 do
						checkAt(world, model, START + Vector3.new(perCheck * index, 0, 0))
					end
					for _ = 1, freezeChecks do
						checkAt(world, model, START + Vector3.new(perCheck * 4, 0, 0)) -- 위치 정지
					end
					for index = 1, 8 do -- 따라붙은 뒤 계속 순항(정지 동안의 이동분이 한꺼번에 반영된다)
						checkAt(world, model, START + Vector3.new(perCheck * (4 + freezeChecks + index), 0, 0))
					end
					expect(world.Flight.isFlying(player)).toBe(true)
					expect(next(world.Flight.getCounters().Forced)).toBeNil()
				end
			end
		)

		t.test(
			"정지 후 따라잡기: 허용 시간보다 오래(예: 4초) 멈췄다 한꺼번에 따라붙으면 강제 착륙(순간 이동 상한)",
			function()
				local world = newWorld()
				local player, model, limit = takeOff(world)
				local perCheck = 0.64 * limit * world.cfg.CheckInterval
				for index = 1, 4 do
					checkAt(world, model, START + Vector3.new(perCheck * index, 0, 0))
				end
				for _ = 1, 8 do -- 4초 정지
					checkAt(world, model, START + Vector3.new(perCheck * 4, 0, 0))
				end
				for index = 1, 6 do
					checkAt(world, model, START + Vector3.new(perCheck * (12 + index), 0, 0))
				end
				expect(world.Flight.isFlying(player)).toBe(false)
				expect(world.Flight.getCounters().Forced).toEqual({ Speed = 1 })
			end
		)

		t.test(
			"비행 중이 아니면 점검하지 않는다(착륙한 괴수는 마음대로 움직여도 된다)",
			function()
				local world = newWorld()
				local player = world.addPlayer("M")
				local model = world.spawnMonster(player, { monsterId = "Bio_Air_T1", position = START })
				checkAt(world, model, Vector3.new(5000, 5000, 5000))
				expect(world.Flight.getCounters().Checks).toBe(0)
				expect(model:GetAttribute(FLYING)).toBeNil()
			end
		)

		t.test("점검은 CheckInterval 마다(그 전의 Heartbeat 는 무시)", function()
			local world = newWorld()
			takeOff(world)
			world.heartbeat(world.cfg.CheckInterval / 2)
			expect(world.Flight.getCounters().Checks).toBe(0)
			world.heartbeat(world.cfg.CheckInterval / 2)
			expect(world.Flight.getCounters().Checks).toBe(1)
		end)
	end)

	t.describe("속도 위반이 연속 ViolationTicks 번이면 강제 착륙", function()
		t.test(
			"Attribute 해제·마지막 정상 위치로 되돌림(회전 유지)·속도 0·이륙 잠금·카운터·FlightChanged·경고 로그",
			function()
				local world = newWorld()
				local player, model, limit = takeOff(world)
				local events = reasons(world)
				-- 정상 한 번(마지막 정상 위치 = LastGood), 그 뒤로 매번 크게 벗어난다
				local good = START + Vector3.new(limit * 0.25 * world.cfg.CheckInterval, 0, 0)
				checkAt(world, model, good)
				world.setVelocity(model, Vector3.new(500, 0, 0))
				for index = 1, world.cfg.ViolationTicks do
					expect(model:GetAttribute(FLYING)).toBe(true)
					checkAt(world, model, good + Vector3.new(limit * 20 * index, 0, 0))
				end
				expect(model:GetAttribute(FLYING)).toBe(false)
				expect(world.Flight.isFlying(player)).toBe(false)
				local back = world.lastRootWrite(model, "CFrame")
				expect(back.Position.X).toBeNear(good.X, 1e-6)
				expect(back.Position.Y).toBeNear(good.Y, 1e-6)
				local velocity = world.lastRootWrite(model, "AssemblyLinearVelocity")
				expect(velocity.X == 0 and velocity.Y == 0 and velocity.Z == 0).toBe(true)
				expect(world.Flight.getCounters().Forced).toEqual({ Speed = 1 })
				expect(events).toEqual({ "false:Speed" })
				local warned = false
				for _, line in world.warnings do
					if string.find(line, "강제 착륙", 1, true) and string.find(line, "Speed", 1, true) then
						warned = true
					end
				end
				expect(warned).toBe(true)
			end
		)

		t.test(
			"위반이 한 번이라도 끊기면(정상 구간) 연속이 아니다: 3번째가 오기 전에 정상이면 착륙 없음",
			function()
				local world = newWorld()
				local player, model, limit = takeOff(world)
				local jump = limit * world.cfg.CheckInterval * 20
				checkAt(world, model, START + Vector3.new(jump, 0, 0)) -- 위반 1
				checkAt(world, model, START + Vector3.new(jump * 2, 0, 0)) -- 위반 2
				checkAt(world, model, START) -- 마지막 정상 위치로 돌아옴: 정상(위반 초기화)
				checkAt(world, model, START + Vector3.new(jump, 0, 0)) -- 위반 1
				checkAt(world, model, START + Vector3.new(jump * 2, 0, 0)) -- 위반 2
				expect(world.Flight.isFlying(player)).toBe(true)
				checkAt(world, model, START + Vector3.new(jump * 3, 0, 0)) -- 위반 3
				expect(world.Flight.isFlying(player)).toBe(false)
			end
		)

		t.test(
			"강제 착륙 뒤 ForcedLockSeconds 동안은 이륙할 수 없다(Locked). 시간이 지나면 다시 이륙",
			function()
				local world = newWorld()
				local player, model, limit = takeOff(world)
				for index = 1, world.cfg.ViolationTicks do
					checkAt(world, model, START + Vector3.new(limit * 50 * index, 0, 0))
				end
				expect(world.Flight.isFlying(player)).toBe(false)
				world.step(world.cfg.ToggleCooldown) -- 쿨다운은 지났지만 잠금 안
				world.toggleFlight(player)
				expect(model:GetAttribute(FLYING)).toBe(false)
				expect(world.Flight.getCounters().Rejected.Locked).toBe(1)
				world.step(world.cfg.ForcedLockSeconds)
				world.toggleFlight(player)
				expect(model:GetAttribute(FLYING)).toBe(true)
			end
		)
	end)

	t.describe("고도·유효하지 않은 위치", function()
		-- 속도 위반이 섞이지 않게 허용 배율을 크게 한다
		local function altitudeWorld()
			return newWorld(flightConfig(function(flight)
				flight.SpeedTolerance = 100000
			end))
		end

		t.test(
			"고도가 MaxAltitude + AltitudeMargin 을 넘으면 즉시(위반 누적 없이) 강제 착륙. 경계는 허용",
			function()
				local world = altitudeWorld()
				local player, model = takeOff(world)
				local events = reasons(world)
				local baseY = model:GetAttribute("MonsterFlightBaseY")
				local limitY = baseY + world.cfg.MaxAltitude + world.cfg.AltitudeMargin
				checkAt(world, model, Vector3.new(0, limitY, 0)) -- 경계 = 허용
				expect(world.Flight.isFlying(player)).toBe(true)
				checkAt(world, model, Vector3.new(0, limitY + 1, 0))
				expect(world.Flight.isFlying(player)).toBe(false)
				expect(model:GetAttribute(FLYING)).toBe(false)
				expect(events).toEqual({ "false:Altitude" })
				expect(world.Flight.getCounters().Forced).toEqual({ Altitude = 1 })
				-- 마지막 정상 위치(경계 높이)로 되돌린다
				expect(world.lastRootWrite(model, "CFrame").Position.Y).toBeNear(limitY, 1e-6)
			end
		)

		t.test(
			"높이 지형(D-377): 최대 고도 한계는 이륙 자리의 지면 대비다(고지에서 이륙하면 평지 기준보다 높이까지 난다)",
			function()
				local world = altitudeWorld()
				-- 이륙 자리(START = x 0, z 0)의 지면이 GroundY 위 100 인 고지
				world.fakes.MapService.setTerrainRelief(function()
					return 100
				end)
				local plan = world.fakes.MapService.getPlan()
				local player, model = takeOff(world)
				local baseY = model:GetAttribute("MonsterFlightBaseY")
				expect(baseY).toBeNear(plan.GroundY + 100, 1e-6) -- 기준 = 그 자리 지면
				local limitY = baseY + world.cfg.MaxAltitude + world.cfg.AltitudeMargin
				local flatLimitY = plan.GroundY + world.cfg.MaxAltitude + world.cfg.AltitudeMargin
				expect(limitY > flatLimitY + 50).toBe(true)
				checkAt(world, model, Vector3.new(0, flatLimitY + 50, 0)) -- 평지 기준이면 강제 착륙이지만 고지 기준에서는 정상
				expect(world.Flight.isFlying(player)).toBe(true)
				checkAt(world, model, Vector3.new(0, limitY, 0)) -- 경계 = 허용
				expect(world.Flight.isFlying(player)).toBe(true)
				checkAt(world, model, Vector3.new(0, limitY + 1, 0))
				expect(world.Flight.isFlying(player)).toBe(false)
				expect(world.Flight.getCounters().Forced).toEqual({ Altitude = 1 })
			end
		)

		t.test("되돌릴 때 몸의 회전은 유지한다(위치만 마지막 정상 위치로)", function()
			local world = altitudeWorld()
			local _, model = takeOff(world)
			local root = model.PrimaryPart
			world.silently(function()
				root.CFrame = MapWorld.CFrame.Angles(0, 1, 0) + START
			end)
			local look = root.CFrame.LookVector
			world.step(world.cfg.CheckInterval) -- 회전만 바뀐 정상 구간
			local limitY = model:GetAttribute("MonsterFlightBaseY") + world.cfg.MaxAltitude + world.cfg.AltitudeMargin
			checkAt(world, model, Vector3.new(0, limitY + 1, 0))
			local back = world.lastRootWrite(model, "CFrame")
			expect(back.LookVector.X).toBeNear(look.X, 1e-6)
			expect(back.LookVector.Z).toBeNear(look.Z, 1e-6)
			expect(back.Position.Y).toBeNear(START.Y, 1e-6)
		end)

		t.test("위치가 유한하지 않으면(NaN) 즉시 강제 착륙(Invalid)", function()
			local world = newWorld()
			local player, model = takeOff(world)
			world.moveCharacter(model, Vector3.new(0 / 0, 60, 0))
			world.step(world.cfg.CheckInterval)
			expect(world.Flight.isFlying(player)).toBe(false)
			expect(world.Flight.getCounters().Forced.Invalid).toBe(1)
			local back = world.lastRootWrite(model, "CFrame").Position
			expect(back.X).toBeNear(START.X, 1e-6)
			expect(back.Y).toBeNear(START.Y, 1e-6)
		end)
	end)

	t.describe("몸이 사라졌거나 죽었으면 점검에서 정리한다", function()
		t.test(
			"죽음 알림 없이 체력이 0 이 된 비행 중 괴수는 다음 점검에서 정리된다(Died)",
			function()
				local world = newWorld(nil, { diedMode = "manual" })
				local player, model = takeOff(world)
				local events = reasons(world)
				world.setHealth(model, 0) -- manual: Died 가 나가지 않아 SpawnService 알림도 없다
				world.step(world.cfg.CheckInterval)
				expect(world.Flight.isFlying(player)).toBe(false)
				expect(model:GetAttribute(FLYING)).toBe(false)
				expect(events).toEqual({ "false:Died" })
				expect(next(world.Flight.getCounters().Forced)).toBeNil()
			end
		)
	end)

	t.describe("진단 로그", function()
		t.test("Debug.Flight.VerboseLog 가 켜지면 정상 점검도 Debug 로그에 남는다", function()
			local world = newWorld({
				Debug = function(section)
					section.Flight.VerboseLog = true
				end,
			})
			world.load("Shared/Util/Log").setLevel("Debug")
			local _, model = takeOff(world)
			checkAt(world, model, START)
			local found = false
			for _, line in world.logs do
				if string.find(line, "점검 정상", 1, true) then
					found = true
				end
			end
			expect(found).toBe(true)
		end)

		t.test("기본(꺼짐)에서는 정상 점검을 로그에 남기지 않는다", function()
			local world = newWorld()
			world.load("Shared/Util/Log").setLevel("Debug")
			local _, model = takeOff(world)
			checkAt(world, model, START)
			for _, line in world.logs do
				expect(string.find(line, "점검 정상", 1, true)).toBeNil()
			end
		end)
	end)
end
