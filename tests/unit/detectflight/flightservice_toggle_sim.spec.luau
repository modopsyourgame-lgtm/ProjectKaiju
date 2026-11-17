--!nonstrict
-- FlightService 비행 허가(Monster.ToggleFlight) 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.6·§3.7, 결정 D-123·D-125.
-- 사양: "항공형: 속도 위주. 비행과 착륙(지상 이동)을 전환할 수 있다." → 서버가 접속·괴수 몸·진영·생존·스폰 보류·Enabled·항공 서식지·잠금·쿨다운 순으로 검사하고,
--   통과하면 Attribute MonsterFlightSpeed → MonsterFlightBaseY → MonsterFlying 을 쓴다. 클라이언트가 보내는 값은 없다(인자 있는 호출은 Net 이 버린다).
-- 실제 FlightService·MonsterService·FactionService 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020). 점검은 flightservice_check_sim, 정리는 flightservice_cleanup_sim.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local ATTR = { Flying = "MonsterFlying", Speed = "MonsterFlightSpeed", BaseY = "MonsterFlightBaseY" }
	local START_Y = 60 -- 괴수 시작 높이(맵 계획 GroundY 보다 위)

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
		return world
	end

	local function addMonster(world, monsterId, name)
		local player = world.addPlayer(name or "M")
		local model, humanoid =
			world.spawnMonster(player, { monsterId = monsterId or "Bio_Air_T1", position = Vector3.new(0, START_Y, 0) })
		return player, model, humanoid
	end

	local function flightConfig(mutate)
		return {
			Monster = function(section)
				mutate(section.Flight)
			end,
		}
	end

	t.describe("이륙·착륙", function()
		t.test(
			"항공형 괴수가 토글하면 Attribute 3개가 쓰이고(속도 = 능력치 × 배율, 기준 높이 = 맵 GroundY) FlightChanged(Toggle)",
			function()
				local world = newWorld()
				local player, model = addMonster(world)
				local events = {}
				world.Flight.FlightChanged:Connect(function(p, flying, reason)
					table.insert(events, { p, flying, reason })
				end)
				world.toggleFlight(player)
				local cfg = world.Config.Monster.Flight
				local stats = world.Monster.getStats(player)
				expect(model:GetAttribute(ATTR.Flying)).toBe(true)
				expect(model:GetAttribute(ATTR.Speed)).toBeNear(
					math.min(stats.WalkSpeed * cfg.SpeedMultiplier, cfg.MaxSpeed),
					1e-9
				)
				expect(model:GetAttribute(ATTR.BaseY)).toBe(world.fakes.MapService.getPlan().GroundY)
				expect(world.Flight.isFlying(player)).toBe(true)
				expect(#events).toBe(1)
				expect(events[1][1] == player and events[1][2] == true and events[1][3] == "Toggle").toBe(true)
				expect(world.Flight.getCounters().Toggles).toBe(1)
			end
		)

		t.test(
			"속성은 속도 → 기준 높이 → 비행 비트 순서로 쓰인다(비행 비트가 켜질 때 나머지가 이미 있다)",
			function()
				local world = newWorld()
				local player, model = addMonster(world)
				local order, seenAtFlying = {}, nil
				for name, key in { Speed = ATTR.Speed, BaseY = ATTR.BaseY, Flying = ATTR.Flying } do
					model:GetAttributeChangedSignal(key):Connect(function()
						table.insert(order, name)
						if name == "Flying" then
							seenAtFlying = { model:GetAttribute(ATTR.Speed), model:GetAttribute(ATTR.BaseY) }
						end
					end)
				end
				world.toggleFlight(player)
				expect(order).toEqual({ "Speed", "BaseY", "Flying" })
				expect(seenAtFlying[1] ~= nil and seenAtFlying[2] ~= nil).toBe(true)
			end
		)

		t.test("속도는 MaxSpeed 로 잘린다", function()
			local world = newWorld(flightConfig(function(flight)
				flight.MaxSpeed = 30
			end))
			local player, model = addMonster(world)
			world.toggleFlight(player)
			expect(model:GetAttribute(ATTR.Speed)).toBe(30)
		end)

		t.test("맵 계획이 없으면 기준 높이는 이륙 순간 루트 높이", function()
			local world = newWorld()
			world.fakes.MapService.plan = nil
			local player, model = addMonster(world)
			world.toggleFlight(player)
			expect(model:GetAttribute(ATTR.BaseY)).toBe(START_Y)
			-- 맵이 준비되지 않았어도 같다
			local other = newWorld()
			other.fakes.MapService.ready = false
			local otherPlayer, otherModel = addMonster(other)
			other.toggleFlight(otherPlayer)
			expect(otherModel:GetAttribute(ATTR.BaseY)).toBe(START_Y)
		end)

		-- D-377 2단계(높이 지형): 고도 기준 = 이륙 자리의 지면 높이. 서쪽 산지·고지 기지에서 이륙하면 그 자리가 기준이다(평지 GroundY 가 아니다).
		t.describe("높이 지형: 기준 높이 = 이륙 자리의 지면 월드 높이", function()
			-- 동쪽으로 갈수록 높아지는 비탈(GroundY 위 높이 = 0.2 × x, x = 500 → 100). 서쪽(x <= 0)은 평지(0)
			local function relief(x, _z)
				return math.max(0, 0.2 * x)
			end

			t.test(
				"이륙 자리마다 다르다: 산비탈에서 이륙하면 그 자리 지면, 평지에서 이륙하면 GroundY",
				function()
					local world = newWorld()
					world.fakes.MapService.setTerrainRelief(relief)
					local groundY = world.fakes.MapService.getPlan().GroundY
					local high = world.addPlayer("High")
					local highModel =
						world.spawnMonster(high, { monsterId = "Bio_Air_T1", position = Vector3.new(500, 260, 40) })
					local low = world.addPlayer("Low")
					local lowModel =
						world.spawnMonster(low, { monsterId = "Bio_Air_T1", position = Vector3.new(-200, 60, 0) })
					world.toggleFlight(high)
					world.toggleFlight(low)
					expect(highModel:GetAttribute(ATTR.BaseY)).toBeNear(groundY + 100, 1e-6)
					expect(lowModel:GetAttribute(ATTR.BaseY)).toBeNear(groundY, 1e-6)
					expect(highModel:GetAttribute(ATTR.Flying)).toBe(true)
				end
			)

			t.test(
				"베일(Mech_Veil_T1)의 기준 높이는 비행 바닥이라 이륙 자리가 아니라 평지 GroundY 기준이다(산에서 이륙해도 내려올 수 있다)",
				function()
					local world = newWorld()
					world.fakes.MapService.setTerrainRelief(relief)
					local plan = world.fakes.MapService.getPlan()
					local player = world.addPlayer("Veil")
					local model =
						world.spawnMonster(player, { monsterId = "Mech_Veil_T1", position = Vector3.new(500, 260, 40) })
					world.toggleFlight(player)
					world.flush()
					expect(model:GetAttribute(ATTR.Flying)).toBe(true)
					local body = world.Config.Monster.Body
					local size = world.load("Shared/Assets/Monsters").Mech_Veil_T1.Size
					local lift = size[2] / 2 + body.HipClearance + body.SpawnClearance
					expect(model:GetAttribute(ATTR.BaseY)).toBeNear(
						plan.GroundY + lift + world.Config.KaijuAbilities.VeilClearance,
						1e-6
					)
				end
			)
		end)

		t.test(
			"이륙 → 착륙 → 다시 이륙(쿨다운마다). 착륙은 MonsterFlying = false 만 쓰고 점검을 멈춘다",
			function()
				local world = newWorld()
				local player, model = addMonster(world)
				local cooldown = world.Config.Monster.Flight.ToggleCooldown
				local events = {}
				world.Flight.FlightChanged:Connect(function(_, flying, reason)
					table.insert(events, tostring(flying) .. ":" .. reason)
				end)
				world.toggleFlight(player)
				world.step(cooldown)
				world.toggleFlight(player)
				expect(model:GetAttribute(ATTR.Flying)).toBe(false)
				expect(world.Flight.isFlying(player)).toBe(false)
				local checks = world.Flight.getCounters().Checks
				world.step(cooldown)
				world.toggleFlight(player)
				expect(model:GetAttribute(ATTR.Flying)).toBe(true)
				expect(events).toEqual({ "true:Toggle", "false:Toggle", "true:Toggle" })
				expect(world.Flight.getCounters().Toggles).toBe(3)
				expect(world.Flight.getCounters().Checks).toBe(checks)
			end
		)
	end)

	t.describe("서버가 거절한다(조용히 무시, 카운터만)", function()
		local function expectRejected(world, player, model, code)
			world.toggleFlight(player)
			expect(model:GetAttribute(ATTR.Flying)).toBeNil()
			expect(model:GetAttribute(ATTR.Speed)).toBeNil()
			expect(world.Flight.isFlying(player)).toBe(false)
			expect(world.Flight.getCounters().Rejected[code]).toBe(1)
			expect(world.Flight.getCounters().Toggles).toBe(0)
		end

		t.test("육지형·바다형은 NotFlyer", function()
			for _, monsterId in { "Bio_Land_T1", "Bio_Sea_T1" } do
				local world = newWorld()
				local player, model = addMonster(world, monsterId)
				expectRejected(world, player, model, "NotFlyer")
			end
		end)

		t.test("Flight.Enabled = false 이면 항공형도 Disabled", function()
			local world = newWorld(flightConfig(function(flight)
				flight.Enabled = false
			end))
			local player, model = addMonster(world)
			expectRejected(world, player, model, "Disabled")
		end)

		t.test("스폰 보류(맵 생성 중 전역 열쇠)면 SpawnHeld", function()
			local world = newWorld()
			local player, model = addMonster(world)
			world.setSpawnHeld(true)
			expectRejected(world, player, model, "SpawnHeld")
			world.setSpawnHeld(false)
			world.toggleFlight(player)
			expect(model:GetAttribute(ATTR.Flying)).toBe(true)
		end)

		t.test("살아 있는 단계(Alive)가 아니면 NotAlive", function()
			local world = newWorld()
			local player, model = addMonster(world)
			world.setPhase(player, "Dead")
			expectRejected(world, player, model, "NotAlive")
		end)

		t.test("인간 진영(괴수 몸이 없는 사람)·캐릭터가 없는 사람은 NoBody", function()
			local world = newWorld()
			local human = world.addPlayer("H")
			local _, humanModel = world.addHuman(human, { faction = "Military" })
			local ghost = world.addPlayer("G")
			world.toggleFlight(human)
			world.toggleFlight(ghost)
			expect(humanModel:GetAttribute(ATTR.Flying)).toBeNil()
			expect(world.Flight.getCounters().Rejected.NoBody).toBe(2)
			expect(world.Flight.isFlying(human) or world.Flight.isFlying(ghost)).toBe(false)
		end)

		t.test("쿨다운 안의 전환은 Cooldown(이륙·착륙 모두). 지나면 된다", function()
			local world = newWorld()
			local player, model = addMonster(world)
			local cooldown = world.Config.Monster.Flight.ToggleCooldown
			world.toggleFlight(player)
			world.step(cooldown - 0.25)
			world.toggleFlight(player) -- 착륙 시도: 쿨다운
			expect(model:GetAttribute(ATTR.Flying)).toBe(true)
			expect(world.Flight.getCounters().Rejected.Cooldown).toBe(1)
			world.step(0.25)
			world.toggleFlight(player)
			expect(model:GetAttribute(ATTR.Flying)).toBe(false)
		end)

		t.test("인자가 있는 호출은 Net 이 버린다(서버 핸들러가 불리지 않는다)", function()
			local world = newWorld()
			local player, model = addMonster(world)
			world.toggleFlight(player, true)
			world.toggleFlight(player, "takeoff", 1)
			expect(model:GetAttribute(ATTR.Flying)).toBeNil()
			local counters = world.Flight.getCounters()
			expect(counters.Toggles).toBe(0)
			expect(next(counters.Rejected)).toBeNil()
		end)

		t.test("거절은 FlightChanged 를 내지 않는다", function()
			local world = newWorld()
			local player = addMonster(world, "Bio_Land_T1")
			local fired = 0
			world.Flight.FlightChanged:Connect(function()
				fired += 1
			end)
			world.toggleFlight(player)
			expect(fired).toBe(0)
		end)
	end)

	t.describe("MonsterService 지상 속도 배율(항공형만, 한 곳)", function()
		t.test("기본(배율 1)은 5a 와 같다: Humanoid.WalkSpeed = 능력치 WalkSpeed", function()
			local world = newWorld()
			local player, _, humanoid = addMonster(world)
			expect(humanoid.WalkSpeed).toBe(world.Monster.getStats(player).WalkSpeed)
		end)

		t.test(
			"GroundSpeedMultiplier 는 항공형의 Humanoid.WalkSpeed 에만 곱해진다. Stats.WalkSpeed 는 그대로",
			function()
				local world = newWorld(flightConfig(function(flight)
					flight.GroundSpeedMultiplier = 0.5
				end))
				local airPlayer, _, airHumanoid = addMonster(world, "Bio_Air_T1", "Air")
				local landPlayer, _, landHumanoid = addMonster(world, "Bio_Land_T1", "Land")
				local airStats = world.Monster.getStats(airPlayer)
				expect(airHumanoid.WalkSpeed).toBeNear(airStats.WalkSpeed * 0.5, 1e-9)
				expect(landHumanoid.WalkSpeed).toBe(world.Monster.getStats(landPlayer).WalkSpeed)
				-- 비행 속도는 배율과 무관한 능력치에서 나온다
				world.toggleFlight(airPlayer)
				local cfg = world.Config.Monster.Flight
				expect(airPlayer.Character:GetAttribute(ATTR.Speed)).toBeNear(
					math.min(airStats.WalkSpeed * cfg.SpeedMultiplier, cfg.MaxSpeed),
					1e-9
				)
			end
		)

		t.test("Flight.Enabled = false 면 배율이 곱해지지 않는다", function()
			local world = newWorld(flightConfig(function(flight)
				flight.Enabled = false
				flight.GroundSpeedMultiplier = 0.5
			end))
			local player, _, humanoid = addMonster(world)
			expect(humanoid.WalkSpeed).toBe(world.Monster.getStats(player).WalkSpeed)
		end)
	end)

	t.describe("Heartbeat·Init", function()
		t.test(
			"Init 을 다시 불러도 요청 한 번은 전환 한 번(핸들러·Heartbeat 가 겹치지 않는다)",
			function()
				local world = newWorld()
				local before = world.RunService.Heartbeat:Count()
				world.Services.FlightService.Init(world.ctx)
				world.Services.FlightService.Init(world.ctx)
				expect(world.RunService.Heartbeat:Count()).toBe(before)
				local player = addMonster(world)
				world.toggleFlight(player)
				expect(world.Flight.getCounters().Toggles).toBe(1)
			end
		)

		t.test("FactionService·MonsterService 가 없으면 Init 이 분명한 오류를 낸다", function()
			local world = ServiceWorld.new({ services = { "FlightService" }, detectflight = true })
			local err = world.init()
			expect(err ~= nil and string.find(err, "FactionService", 1, true) ~= nil).toBe(true)
		end)

		t.test(
			"Init 전에 이미 접속한 플레이어도 토글할 수 있다(record 를 Init 이 만든다)",
			function()
				local world = ServiceWorld.new({
					services = { "FactionService", "RelationService", "MonsterService", "FlightService" },
					detectflight = true,
				})
				local early = world.addPlayer("Early")
				expect(world.init()).toBeNil()
				world.start()
				local model =
					world.spawnMonster(early, { monsterId = "Bio_Air_T1", position = Vector3.new(0, START_Y, 0) })
				world.toggleFlight(early)
				expect(model:GetAttribute(ATTR.Flying)).toBe(true)
			end
		)
	end)
end
