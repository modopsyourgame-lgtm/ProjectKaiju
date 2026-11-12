--!nonstrict
-- SpawnService.registerSpawnOverride 시뮬레이션 스펙(실제 SpawnService·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-7b.md §3.5, D-193.
-- 훅은 "기존 동작 보존 추가"다: 오버라이드가 없으면 1단계·3b 흐름(스폰 공급자 → 임시 패드 폴백, Gen 낡은 작업 폐기, 전역·플레이어별 스폰 게이트)이 그대로여야 한다 — 이 스펙이 그 불변을 고정한다.
-- 오버라이드가 있으면: 진영당 여러 개를 등록 순서대로 불러 처음 유효한 CFrame 을 쓰고, nil·오류·잘못된 값은 다음으로, 모두 실패하면 기존 흐름(공급자 → 임시 패드)으로 이어진다.
-- 세계: tests/support/CarrierWorld 의 "진짜 SpawnService" 세계(world.spawnPlayer·world.respawn·world.spawnChoiceCalls 가 오버라이드 호출을 기록한다).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local MILITARY, CIVILIAN = "Military", "Civilian"

	local function newWorld()
		local world = ServiceWorld.new({
			services = { "FactionService", "SpawnService" },
			carrier = { fakes = { "ShopService", "PointsService", "MapService" } },
			config = {
				Debug = function(cfg)
					cfg.TestSpawn.Enabled = false
				end,
			},
		})
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.Spawn = world.Services.SpawnService
		return world
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- 오버라이드 하나를 등록하고 호출 기록을 돌려준다
	local function register(world, faction, result, log, label)
		return world.Spawn.registerSpawnOverride(faction, function()
			if log ~= nil then
				table.insert(log, label or "call")
			end
			if type(result) == "function" then
				return result()
			end
			return result
		end)
	end

	t.describe("오버라이드가 없으면 1단계·3b 동작 그대로다", function()
		t.test("공급자가 있으면 공급자의 CFrame 에 스폰한다", function()
			local world = newWorld()
			world.Spawn.registerSpawnProvider(MILITARY, function()
				return CFrame.new(300, 40, -80)
			end)
			local player = world.addPlayer("A")
			local cframe = world.spawnPlayer(player, MILITARY)
			near(cframe.Position, 300, 40, -80)
			expect(#world.spawnChoiceCalls).toBe(0)
			expect(world.taskErrors).toEqual({})
		end)

		t.test(
			"공급자도 오버라이드도 없으면 임시 스폰 패드로 스폰한다(폴백 불변)",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				local cframe = world.spawnPlayer(player, MILITARY)
				local pad = world.Config.Spawn.Pads[MILITARY]
				local horizontal = math.sqrt((cframe.Position.X - pad[1]) ^ 2 + (cframe.Position.Z - pad[3]) ^ 2)
				expect(horizontal).toBeLessThanOrEqual(world.Config.Spawn.ScatterRadius + 1e-6)
				expect(cframe.Position.Y).toBeGreaterThan(pad[2])
				expect(world.taskErrors).toEqual({})
			end
		)

		t.test(
			"진영 전환으로 낡은 스폰 작업의 결과는 버려진다(Gen) — 오버라이드가 있어도 다른 진영에는 불리지 않는다",
			function()
				local world = newWorld()
				local calls = {}
				register(world, MILITARY, CFrame.new(5, 6, 7), calls)
				local player = world.addPlayer("A")
				expect(select(1, world.select(player, MILITARY))).toBe(true) -- Spawning 시작(오버라이드가 불린다)
				world.advance(0.1) -- 스트리밍·캐릭터 생성 대기 도중
				expect(player:GetAttribute("SpawnPhase")).toBe("Spawning")
				expect(select(1, world.select(player, CIVILIAN))).toBe(true) -- 전환: 이전 작업은 낡았다
				world.advance(60)
				expect(player:GetAttribute("SpawnPhase")).toBe("Alive")
				expect(world.Services.FactionService.getFaction(player)).toBe(CIVILIAN)
				expect(calls).toEqual({ "call" }) -- 군대 오버라이드는 군대 스폰 때 한 번뿐
				expect(world.taskErrors).toEqual({})
				local characters = 0
				for _, child in world.workspace:GetChildren() do
					if child.Name == player.Name then
						characters += 1
					end
				end
				expect(characters).toBe(1) -- 낡은 군대 캐릭터는 남지 않는다
			end
		)

		t.test(
			"전역 스폰 게이트(holdSpawns)와 플레이어별 게이트가 닫혀 있는 동안 오버라이드도 불리지 않는다",
			function()
				local world = newWorld()
				local calls = {}
				register(world, MILITARY, CFrame.new(5, 6, 7), calls)
				world.Spawn.holdSpawns("test")
				local player = world.addPlayer("A")
				world.select(player, MILITARY)
				world.advance(10)
				expect(calls).toEqual({})
				expect(player:GetAttribute("SpawnPhase")).never.toBe("Alive")
				world.Spawn.releaseSpawns("test")
				local unregisterGate = world.Spawn.registerSpawnGate("g", function()
					return true
				end)
				world.advance(10)
				expect(calls).toEqual({}) -- 플레이어별 게이트도 같다
				unregisterGate()
				world.Spawn.recheckSpawns()
				world.advance(10)
				expect(calls).toEqual({ "call" })
				expect(player:GetAttribute("SpawnPhase")).toBe("Alive")
			end
		)
	end)

	t.describe("오버라이드가 있으면 그 CFrame 에 스폰한다", function()
		t.test("공급자보다 먼저 불리고 유효한 CFrame 이면 공급자는 불리지 않는다", function()
			local world = newWorld()
			local calls = {}
			world.Spawn.registerSpawnProvider(MILITARY, function()
				table.insert(calls, "provider")
				return CFrame.new(1, 2, 3)
			end)
			register(world, MILITARY, CFrame.new(300, 40, -80), calls, "override")
			local player = world.addPlayer("A")
			local cframe = world.spawnPlayer(player, MILITARY)
			near(cframe.Position, 300, 40, -80)
			expect(calls).toEqual({ "override" })
			expect(#world.spawnChoiceCalls).toBe(1)
			expect(world.spawnChoiceCalls[1].Player).toBe(player)
			expect(world.spawnChoiceCalls[1].Faction).toBe(MILITARY)
		end)

		t.test("방향(회전)도 오버라이드의 CFrame 그대로 쓴다", function()
			local world = newWorld()
			register(world, MILITARY, CFrame.new(10, 20, 30) * CFrame.Angles(0, math.rad(90), 0))
			local player = world.addPlayer("A")
			local cframe = world.spawnPlayer(player, MILITARY)
			near(cframe.Position, 10, 20, 30)
			expect(cframe.LookVector.X).toBeNear(-1, 1e-6)
		end)

		t.test("부활할 때마다 다시 불린다(그때의 값을 쓴다)", function()
			local world = newWorld()
			local next = 0
			register(world, MILITARY, function()
				next += 1
				return CFrame.new(next * 100, 20, 0)
			end)
			local player = world.addPlayer("A")
			near(world.spawnPlayer(player, MILITARY).Position, 100, 20, 0)
			near(world.respawn(player).Position, 200, 20, 0)
			near(world.respawn(player).Position, 300, 20, 0)
		end)

		t.test(
			"다른 진영의 오버라이드는 영향이 없다(민간인은 군대 오버라이드를 쓰지 않는다)",
			function()
				local world = newWorld()
				local calls = {}
				register(world, MILITARY, CFrame.new(300, 40, -80), calls)
				world.Spawn.registerSpawnProvider(CIVILIAN, function()
					return CFrame.new(7, 8, 9)
				end)
				local civilian = world.addPlayer("C")
				near(world.spawnPlayer(civilian, CIVILIAN).Position, 7, 8, 9)
				expect(calls).toEqual({})
			end
		)

		t.test(
			"오버라이드가 양보(wait)해도 안전하고, 그 사이 진영을 바꾸면 그 결과는 버려진다",
			function()
				local world = newWorld()
				register(world, MILITARY, function()
					world.task.wait(1)
					return CFrame.new(300, 40, -80)
				end)
				local player = world.addPlayer("A")
				world.select(player, MILITARY) -- 오버라이드가 기다리는 중
				world.advance(0.5)
				expect(player:GetAttribute("SpawnPhase")).toBe("Spawning")
				world.select(player, CIVILIAN)
				world.advance(60)
				expect(world.Services.FactionService.getFaction(player)).toBe(CIVILIAN)
				expect(player:GetAttribute("SpawnPhase")).toBe("Alive")
				local position = player.Character:GetPivot().Position
				expect(math.abs(position.X - 300)).toBeGreaterThan(1) -- 군대 오버라이드의 자리가 아니다
				expect(world.taskErrors).toEqual({})
			end
		)
	end)

	t.describe(
		"실패한 오버라이드는 다음 오버라이드 → 공급자 → 임시 패드로 이어진다",
		function()
			t.test(
				"nil → 다음 오버라이드, 오류 → 경고 + 다음, 잘못된 값(Vector3·NaN CFrame) → 경고 + 다음, 처음 유효한 값이 이긴다",
				function()
					local world = newWorld()
					local calls = {}
					register(world, MILITARY, nil, calls, "nil")
					world.Spawn.registerSpawnOverride(MILITARY, function()
						table.insert(calls, "error")
						error("boom")
					end)
					register(world, MILITARY, Vector3.new(1, 1, 1), calls, "vector")
					register(world, MILITARY, CFrame.new(0 / 0, 0, 0), calls, "nan")
					register(world, MILITARY, CFrame.new(11, 22, 33), calls, "good")
					register(world, MILITARY, CFrame.new(99, 99, 99), calls, "late")
					local player = world.addPlayer("A")
					near(world.spawnPlayer(player, MILITARY).Position, 11, 22, 33)
					expect(calls).toEqual({ "nil", "error", "vector", "nan", "good" })
					expect(world.warned("boom")).toBe(true)
					expect(world.warned("Vector3")).toBe(true)
					expect(world.taskErrors).toEqual({})
				end
			)

			t.test("모두 실패하면 공급자, 공급자도 nil 이면 임시 패드로 스폰한다", function()
				local world = newWorld()
				register(world, MILITARY, nil)
				world.Spawn.registerSpawnOverride(MILITARY, function()
					error("boom")
				end)
				world.Spawn.registerSpawnProvider(MILITARY, function()
					return CFrame.new(41, 42, 43)
				end)
				local player = world.addPlayer("A")
				near(world.spawnPlayer(player, MILITARY).Position, 41, 42, 43)
				local fallback = newWorld()
				register(fallback, MILITARY, nil)
				fallback.Spawn.registerSpawnProvider(MILITARY, function()
					return nil
				end)
				local other = fallback.addPlayer("B")
				local cframe = fallback.spawnPlayer(other, MILITARY)
				local pad = fallback.Config.Spawn.Pads[MILITARY]
				expect(math.sqrt((cframe.Position.X - pad[1]) ^ 2 + (cframe.Position.Z - pad[3]) ^ 2)).toBeLessThanOrEqual(
					fallback.Config.Spawn.ScatterRadius + 1e-6
				)
			end)
		end
	)

	t.describe("등록·해제 규칙", function()
		t.test("알 수 없는 진영·함수가 아닌 값은 error(공급자 등록과 같다)", function()
			local world = newWorld()
			expect(function()
				world.Spawn.registerSpawnOverride("Nope", function() end)
			end).toThrow("알 수 없는 진영")
			expect(function()
				world.Spawn.registerSpawnOverride(MILITARY, "x")
			end).toThrow("함수")
			expect(function()
				world.Spawn.registerSpawnOverride(MILITARY, nil)
			end).toThrow("함수")
		end)

		t.test(
			"해제 함수는 자기 항목만 지운다(두 번 불러도 다른 항목을 지우지 않는다)",
			function()
				local world = newWorld()
				local first = register(world, MILITARY, CFrame.new(1, 1, 1))
				register(world, MILITARY, CFrame.new(2, 2, 2))
				local player = world.addPlayer("A")
				near(world.spawnPlayer(player, MILITARY).Position, 1, 1, 1)
				first()
				first()
				near(world.respawn(player).Position, 2, 2, 2)
			end
		)

		t.test("진영당 여러 개를 쌓는다: 나중 등록이 이전 것을 대체하지 않는다", function()
			local world = newWorld()
			local calls = {}
			register(world, MILITARY, nil, calls, "first")
			register(world, MILITARY, CFrame.new(5, 5, 5), calls, "second")
			local player = world.addPlayer("A")
			near(world.spawnPlayer(player, MILITARY).Position, 5, 5, 5)
			expect(calls).toEqual({ "first", "second" })
		end)

		t.test("Init 을 다시 불러도 등록이 지워지지 않는다(공급자와 같다)", function()
			local world = newWorld()
			register(world, MILITARY, CFrame.new(5, 6, 7))
			expect(world.init()).toBeNil()
			local player = world.addPlayer("A")
			near(world.spawnPlayer(player, MILITARY).Position, 5, 6, 7)
		end)
	end)
end
