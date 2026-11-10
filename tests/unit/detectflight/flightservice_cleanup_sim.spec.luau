--!nonstrict
-- FlightService 정리·서버 코드용 API 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.6(정리), D-123.
-- 사망·재스폰·진영 전환·퇴장 때 서버 상태와 Attribute 를 정리하고(FlightChanged reason = Died/Respawn/Faction/Left), forceLand 는 서버 코드가 쓴다(위치 되돌림·잠금 없음).
-- 실제 FlightService·MonsterService·FactionService 소스를 ServiceWorld 의 가짜 세계에서 돌린다(D-020).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local FLYING = "MonsterFlying"
	local START = Vector3.new(0, 60, 0)

	local function newWorld(detectflight)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "MonsterService", "FlightService" },
			detectflight = detectflight or true,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Flight = world.Services.FlightService
		world.cfg = world.Config.Monster.Flight
		return world
	end

	-- 이륙해 있는 괴수. 돌려주는 값: player, model, humanoid, FlightChanged 기록(문자열 "flying:reason")
	local function takeOff(world, name)
		local player = world.addPlayer(name or "M")
		local model, humanoid = world.spawnMonster(player, { monsterId = "Bio_Air_T1", position = START })
		world.toggleFlight(player)
		expect(world.Flight.isFlying(player)).toBe(true)
		local events = {}
		world.Flight.FlightChanged:Connect(function(who, flying, reason)
			if who == player then
				table.insert(events, tostring(flying) .. ":" .. reason)
			end
		end)
		return player, model, humanoid, events
	end

	t.describe("사망", function()
		t.test(
			"비행 중 죽으면 즉시 정리된다: Attribute false·isFlying false·FlightChanged(Died)",
			function()
				local world = newWorld()
				local player, model, _, events = takeOff(world)
				world.setHealth(model, 0)
				world.flush()
				expect(world.Flight.isFlying(player)).toBe(false) -- 다음 점검을 기다리지 않는다
				expect(model:GetAttribute(FLYING)).toBe(false)
				expect(events).toEqual({ "false:Died" })
			end
		)

		t.test(
			"죽은 뒤 새 몸으로 스폰하면 상태가 새로다(쿨다운·잠금 없음, Respawn 알림도 없다)",
			function()
				local world = newWorld()
				local player, model, _, events = takeOff(world)
				world.setHealth(model, 0)
				world.flush()
				local newModel = world.spawnMonster(player, { monsterId = "Bio_Air_T1", position = START })
				expect(events).toEqual({ "false:Died" })
				expect(newModel:GetAttribute(FLYING)).toBeNil()
				world.toggleFlight(player) -- 쿨다운이 지나지 않았어도(상태가 새로) 바로 이륙
				expect(newModel:GetAttribute(FLYING)).toBe(true)
			end
		)

		t.test("죽은 몸의 강제 착륙 잠금도 새 몸에는 이어지지 않는다", function()
			local world = newWorld()
			local player, model = takeOff(world)
			world.Flight.forceLand(player) -- 서버 코드용: 잠금 없음
			world.step(world.cfg.ToggleCooldown)
			world.toggleFlight(player)
			expect(model:GetAttribute(FLYING)).toBe(true)
		end)
	end)

	t.describe("재스폰·진영 전환·퇴장", function()
		t.test(
			"죽음 알림 없이 새 캐릭터가 스폰되면 Respawn 으로 정리한다(이전에 비행 중이었을 때만)",
			function()
				local world = newWorld()
				local player, _, _, events = takeOff(world)
				local replacement = world.addMonster(player, { monsterId = "Bio_Air_T1", position = START })
				world.fakes.SpawnService.spawned(player, replacement, "Monster")
				world.flush()
				expect(events).toEqual({ "false:Respawn" })
				expect(world.Flight.isFlying(player)).toBe(false)
				expect(replacement:GetAttribute(FLYING)).toBeNil() -- 새 캐릭터에는 Attribute 자체가 없다
				-- 비행 중이 아니었던 사람의 스폰은 알림이 없다
				local idle = world.addPlayer("Idle")
				local idleEvents = {}
				world.Flight.FlightChanged:Connect(function(who, _, reason)
					if who == idle then
						table.insert(idleEvents, reason)
					end
				end)
				world.spawnMonster(idle, { monsterId = "Bio_Air_T1", position = START })
				expect(idleEvents).toEqual({})
			end
		)

		t.test("진영을 바꾸면 비행이 정리된다(Faction): Attribute false·상태 초기화", function()
			local world = newWorld()
			local player, model, _, events = takeOff(world)
			expect(world.select(player, "Military")).toBe(true)
			expect(world.Flight.isFlying(player)).toBe(false)
			expect(model:GetAttribute(FLYING)).toBe(false)
			expect(events).toEqual({ "false:Faction" })
		end)

		t.test("퇴장하면 정리되고 이후 점검은 아무 일도 없다(Left)", function()
			local world = newWorld()
			local player, model, _, events = takeOff(world)
			world.removePlayer(player)
			expect(events).toEqual({ "false:Left" })
			expect(world.Flight.isFlying(player)).toBe(false)
			expect(model:GetAttribute(FLYING)).toBe(false)
			world.step(2 * world.cfg.CheckInterval)
			expect(world.Flight.getCounters().Checks).toBe(0)
			world.toggleFlight(player) -- 나간 사람의 요청은 거절(오류 없음)
			expect(world.Flight.getCounters().Rejected.NoBody).toBe(1)
		end)

		t.test("비행 중이 아니었던 사람의 사망·전환·퇴장은 알림이 없다", function()
			local world = newWorld()
			local player = world.addPlayer("M")
			local model = world.spawnMonster(player, { monsterId = "Bio_Air_T1", position = START })
			local fired = 0
			world.Flight.FlightChanged:Connect(function()
				fired += 1
			end)
			world.setHealth(model, 0)
			world.flush()
			world.select(player, "Civilian")
			world.removePlayer(player)
			expect(fired).toBe(0)
		end)
	end)

	t.describe("forceLand(서버 코드용)", function()
		t.test(
			"비행 중이었으면 true: Attribute false·FlightChanged(기본 Server)·위치 되돌림·잠금 없음",
			function()
				local world = newWorld()
				local player, model, _, events = takeOff(world)
				world.clearRootWrites(model)
				expect(world.Flight.forceLand(player)).toBe(true)
				expect(model:GetAttribute(FLYING)).toBe(false)
				expect(world.Flight.isFlying(player)).toBe(false)
				expect(events).toEqual({ "false:Server" })
				expect(#world.rootWrites(model)).toBe(0) -- 위치 되돌림·속도 0 쓰기 없음
				expect(next(world.Flight.getCounters().Forced)).toBeNil()
				world.step(world.cfg.ToggleCooldown) -- 잠금 없음: 쿨다운만 지나면 다시 이륙
				world.toggleFlight(player)
				expect(model:GetAttribute(FLYING)).toBe(true)
			end
		)

		t.test("reason 을 줄 수 있다. 비행 중이 아니거나 모르는 플레이어는 false", function()
			local world = newWorld()
			local player, _, _, events = takeOff(world)
			expect(world.Flight.forceLand(player, "Server")).toBe(true)
			expect(world.Flight.forceLand(player)).toBe(false)
			world.step(world.cfg.ToggleCooldown)
			world.toggleFlight(player)
			expect(world.Flight.forceLand(player, "Faction")).toBe(true)
			expect(events[#events]).toBe("false:Faction")
			local stranger = world.addPlayer("S")
			expect(world.Flight.forceLand(stranger)).toBe(false)
		end)
	end)

	t.describe("수명주기", function()
		t.test("Init 을 다시 불러도 정리 알림이 한 번만 나간다", function()
			local world = newWorld()
			world.Services.FlightService.Init(world.ctx)
			local player, _, _, events = takeOff(world)
			world.removePlayer(player)
			expect(events).toEqual({ "false:Left" })
		end)

		t.test("Heartbeat 연결은 하나(Init 재호출에도 겹치지 않는다)", function()
			local world = newWorld()
			local before = world.RunService.Heartbeat:Count()
			world.Services.FlightService.Init(world.ctx)
			expect(world.RunService.Heartbeat:Count()).toBe(before)
			local without = ServiceWorld.new({
				services = { "FactionService", "RelationService", "MonsterService" },
				detectflight = true,
			})
			expect(without.init()).toBeNil()
			expect(before - without.RunService.Heartbeat:Count()).toBe(1)
		end)
	end)
end
