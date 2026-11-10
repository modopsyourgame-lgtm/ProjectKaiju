--!nonstrict
-- SpawnService 플레이어별 스폰 게이트 시뮬레이션 스펙(5a, D-108, 계약 stage-5a §3.7): registerSpawnGate / recheckSpawns.
-- "게이트 콜백이 true 면 그 플레이어의 스폰을 시작하지 않는다(상태 불변). 열리면 시작한다. 오류는 열림. 기존 동작·3b 전역 열쇠는 그대로."
-- 실제 SpawnService·FactionService·SpawnFlow 소스를 ServiceWorld 의 가짜 세계에서 그대로 돌린다(spawngate_sim 과 같은 가짜 플레이어). 마지막 절은 진짜 MonsterService 와 함께
-- "첫 선택에서 스폰이 시작되지 않는다"(FactionChanged 처리 순서 경쟁)를 직접 확인한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	-- opts: monster(MonsterService 와 함께), config
	local function newWorld(opts)
		opts = opts or {}
		local worldOpts = {
			services = if opts.monster
				then { "FactionService", "SpawnService", "MonsterService" }
				else { "FactionService", "SpawnService" },
			scheduler = true,
			config = opts.config,
		}
		if opts.monster then
			worldOpts.monster = { fakes = { "ShopService", "MapService" }, spawnPoints = "default" }
		end
		local world = ServiceWorld.new(worldOpts)
		world.spawn = world.Services.SpawnService
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	-- 가짜 플레이어(Character·CharacterAdded·LoadCharacterAsync·RequestStreamAroundAsync). world.addPlayer 는 PlayerAdded 를 먼저 내서 못 쓴다.
	local function addPlayer(world, name)
		local player = world.newInstance("Player", name)
		world.nextUserId += 1
		player.UserId = world.nextUserId
		player.CharacterAdded = world.newSignal()
		player.loadCalls = 0
		player.RequestStreamAroundAsync = function()
			world.task.wait(0.2)
		end
		player.LoadCharacterAsync = function(self)
			self.loadCalls += 1
			world.task.wait(0.5)
			local character = world.newInstance("Model", self.Name)
			local humanoid = world.newInstance("Humanoid", "Humanoid")
			humanoid.Died = world.newSignal()
			humanoid.Health = 100
			humanoid.Parent = character
			local root = world.newInstance("Part", "HumanoidRootPart")
			root.Parent = character
			character.PrimaryPart = root
			character.AncestryChanged = world.newSignal()
			character.Parent = world.workspace
			self.Character = character
			self.CharacterAdded:Fire(character)
		end
		player.Parent = world.Players
		world.Players.PlayerAdded:Fire(player)
		return player
	end

	local function phase(player)
		return player:GetAttribute("SpawnPhase")
	end

	t.describe("registerSpawnGate: 게이트가 true 면 스폰을 시작하지 않는다(상태 불변)", function()
		t.test(
			"게이트가 닫혀 있는 동안 대기 단계·SpawnAt 이 그대로고 캐릭터를 만들지 않는다. 열리면 시작한다",
			function()
				local world = newWorld()
				local closed = true
				world.spawn.registerSpawnGate("Test", function()
					return closed
				end)
				local player = addPlayer(world, "A")
				expect(world.select(player, "Military")).toBe(true)
				expect(phase(player)).toBe("Joining")
				local joiningAt = player:GetAttribute("SpawnAt")
				world.advance(10)
				expect(phase(player)).toBe("Joining")
				expect(player:GetAttribute("SpawnAt")).toBe(joiningAt) -- 게이트는 상태를 바꾸지 않는다
				expect(player.loadCalls).toBe(0)
				expect(player.Character).toBeNil()
				closed = false
				world.advance(2)
				expect(phase(player)).toBe("Alive")
				expect(player.loadCalls).toBe(1)
				expect(world.taskErrors).toEqual({})
			end
		)

		t.test(
			"게이트에는 (player, faction) 이 넘어가고 대기자가 준비될 때마다(폴링마다) 다시 평가된다",
			function()
				local world = newWorld()
				local calls = {}
				world.spawn.registerSpawnGate("Test", function(player, faction)
					table.insert(calls, { player, faction })
					return true
				end)
				local player = addPlayer(world, "A")
				world.select(player, "Civilian")
				expect(#calls).toBeGreaterThanOrEqual(1)
				expect(calls[1][1] == player).toBe(true)
				expect(calls[1][2]).toBe("Civilian")
				local before = #calls
				world.advance(2)
				expect(#calls).toBeGreaterThan(before + 3) -- PollInterval(0.25초)마다
			end
		)

		t.test(
			"recheckSpawns: 폴링 간격을 기다리지 않고 다음 Heartbeat 에 대기자를 다시 검사한다",
			function()
				local world = newWorld({
					config = {
						Spawn = function(section)
							section.PollInterval = 30 -- 폴링을 사실상 끈다
						end,
					},
				})
				local closed = true
				world.spawn.registerSpawnGate("Test", function()
					return closed
				end)
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				closed = false
				world.heartbeat(0.01)
				expect(phase(player)).toBe("Joining") -- 알리지 않으면 폴링 간격 전에는 모른다
				world.spawn.recheckSpawns()
				world.heartbeat(0.01)
				expect(phase(player)).toBe("Spawning") -- 같은 Heartbeat 에 시작
				world.advance(2)
				expect(phase(player)).toBe("Alive")
			end
		)

		t.test(
			"게이트 안의 오류는 경고 뒤 열림으로 취급한다(스폰이 영원히 막히지 않는다)",
			function()
				local world = newWorld()
				world.spawn.registerSpawnGate("Broken", function()
					error("게이트 고장")
				end)
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				world.advance(2)
				expect(phase(player)).toBe("Alive")
				expect(world.warned("게이트 고장")).toBe(true)
			end
		)

		t.test("불리언이 아닌 결과(nil·문자열·숫자)는 열림이다", function()
			local world = newWorld()
			local results = { nil, "yes", 1 }
			for index = 1, 3 do
				world.spawn.registerSpawnGate("G" .. index, function()
					return results[index]
				end)
			end
			local player = addPlayer(world, "A")
			world.select(player, "Military")
			world.advance(2)
			expect(phase(player)).toBe("Alive")
		end)

		t.test("같은 게이트의 오류 경고는 폴링마다 찍지 않고 한 번만 찍는다", function()
			local world = newWorld()
			world.spawn.registerSpawnGate("A_broken", function()
				error("고장")
			end)
			world.spawn.registerSpawnGate("B_closed", function()
				return true -- 계속 붙잡아서 폴링이 이어진다
			end)
			local player = addPlayer(world, "A")
			world.select(player, "Military")
			world.advance(3)
			local count = 0
			for _, text in world.warnings do
				if string.find(text, "고장", 1, true) ~= nil then
					count += 1
				end
			end
			expect(count).toBe(1)
			expect(phase(player)).toBe("Joining")
		end)

		t.test(
			"게이트가 여러 개면 하나라도 true 면 보류한다. 키 순서로 평가한다(결정적)",
			function()
				local world = newWorld()
				local order = {}
				local open = { B = true, A = false }
				for _, key in { "B", "A" } do
					world.spawn.registerSpawnGate(key, function()
						table.insert(order, key)
						return not open[key]
					end)
				end
				local player = addPlayer(world, "P")
				world.select(player, "Military")
				expect(order[1]).toBe("A") -- 등록 순서가 아니라 키 순서
				expect(phase(player)).toBe("Joining") -- A 가 true(= 닫힘 표시)
				open.A = true
				world.spawn.recheckSpawns()
				world.advance(2)
				expect(phase(player)).toBe("Alive")
			end
		)

		t.test(
			"해제 함수: 게이트가 사라진다. 같은 key 는 교체되고 낡은 해제 함수는 새 게이트를 지우지 않는다",
			function()
				local world = newWorld()
				local undoFirst = world.spawn.registerSpawnGate("K", function()
					return true
				end)
				local undoSecond = world.spawn.registerSpawnGate("K", function()
					return true
				end)
				undoFirst() -- 이미 교체된 것: 새 게이트는 남는다
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				world.advance(2)
				expect(phase(player)).toBe("Joining")
				undoSecond()
				world.advance(2)
				expect(phase(player)).toBe("Alive")
			end
		)

		t.test("key 는 비어 있지 않은 문자열, fn 은 함수여야 한다(error)", function()
			local world = newWorld()
			for _, bad in { "", 5, true } do
				expect(function()
					world.spawn.registerSpawnGate(bad, function() end)
				end).toThrow("key")
			end
			expect(function()
				world.spawn.registerSpawnGate(nil, function() end)
			end).toThrow("key")
			expect(function()
				world.spawn.registerSpawnGate("K", "함수 아님")
			end).toThrow("fn")
		end)

		t.test("다른 진영 플레이어는 게이트가 faction 으로 거르면 영향이 없다", function()
			local world = newWorld()
			world.spawn.registerSpawnGate("OnlyMonster", function(_, faction)
				return faction == "Monster"
			end)
			local soldier = addPlayer(world, "S")
			local monster = addPlayer(world, "M")
			world.select(soldier, "Military")
			world.select(monster, "Monster")
			world.advance(2)
			expect(phase(soldier)).toBe("Alive")
			expect(phase(monster)).toBe("Joining")
		end)

		t.test("진행 중인 스폰은 막지 않는다(게이트는 새 스폰 시작만 본다)", function()
			local world = newWorld()
			local early = addPlayer(world, "Early")
			world.select(early, "Military")
			expect(phase(early)).toBe("Spawning")
			world.spawn.registerSpawnGate("Late", function()
				return true
			end)
			world.advance(3)
			expect(phase(early)).toBe("Alive")
		end)

		t.test(
			"전역 열쇠(holdSpawns)와 독립이다: 게이트만 있으면 isSpawnHeld 는 false, 열쇠가 있으면 게이트가 열려 있어도 보류",
			function()
				local world = newWorld()
				world.spawn.registerSpawnGate("Open", function()
					return false
				end)
				expect(world.spawn.isSpawnHeld()).toBe(false)
				world.spawn.registerSpawnGate("Closed", function()
					return true
				end)
				expect(world.spawn.isSpawnHeld()).toBe(false) -- 플레이어별 게이트는 전역 열쇠가 아니다
				world.spawn.holdSpawns("Map")
				expect(world.spawn.isSpawnHeld()).toBe(true)
			end
		)

		t.test("게이트가 없으면 이전과 같다(기본은 열림)", function()
			local world = newWorld()
			local player = addPlayer(world, "A")
			world.select(player, "Monster")
			world.advance(2)
			expect(phase(player)).toBe("Alive")
			expect(player.loadCalls).toBe(1)
		end)
	end)

	t.describe(
		"진짜 MonsterService 와 함께: 첫 선택에서 스폰이 시작되지 않는다(FactionChanged 순서)",
		function()
			-- MonsterService 의 캐릭터 공급자를 호출 횟수를 세는 것으로 바꿔 둔다(nil 을 돌려줘 가짜 기본 캐릭터로 대체된다)
			local function countProviderCalls(world)
				local counter = { calls = 0 }
				world.spawn.registerCharacterProvider("Monster", function()
					counter.calls += 1
					return nil
				end)
				return counter
			end

			t.test(
				"괴수 진영 첫 선택은 선택 창 동안 스폰을 시작하지 않는다. 확인하면 곧바로 시작한다",
				function()
					local world = newWorld({ monster = true })
					local counter = countProviderCalls(world)
					local player = addPlayer(world, "A")
					expect(world.select(player, "Monster")).toBe(true)
					expect(phase(player)).toBe("Joining") -- SpawnService(30)가 먼저 tryBegin 해도 게이트가 붙잡는다
					local joiningAt = player:GetAttribute("SpawnAt")
					world.advance(world.Config.Monster.Select.PickSeconds - 1)
					expect(phase(player)).toBe("Joining")
					expect(player:GetAttribute("SpawnAt")).toBe(joiningAt) -- 보류는 상태를 바꾸지 않는다
					expect(player.loadCalls).toBe(0)
					expect(counter.calls).toBe(0)
					expect(world.invoke(player, "Monster.Select", "Bio_Sea_T1")).toBe(true)
					world.heartbeat(0.01) -- recheckSpawns: 폴링 간격을 기다리지 않는다
					expect(phase(player)).toBe("Spawning")
					world.advance(2)
					expect(phase(player)).toBe("Alive")
					expect(counter.calls).toBe(1)
					expect(player.loadCalls).toBe(1)
				end
			)

			t.test("확인하지 않아도 시간이 끝나면 현재 선택으로 스폰한다", function()
				local world = newWorld({ monster = true })
				local counter = countProviderCalls(world)
				local player = addPlayer(world, "A")
				world.select(player, "Monster")
				world.advance(world.Config.Monster.Select.PickSeconds + 1)
				expect(counter.calls).toBe(1)
				expect(phase(player)).toBe("Alive")
			end)

			t.test(
				"군대·민간인은 영향이 없다(곧바로 스폰). 사망 후 괴수 부활은 선택 창을 다시 열지 않는다",
				function()
					local world = newWorld({ monster = true })
					countProviderCalls(world)
					local soldier = addPlayer(world, "S")
					world.select(soldier, "Military")
					expect(phase(soldier)).toBe("Spawning")
					local monster = addPlayer(world, "M")
					world.select(monster, "Monster")
					world.invoke(monster, "Monster.Select", "Bio_Land_T1") -- Same: 확정
					world.advance(2)
					expect(phase(monster)).toBe("Alive")
					monster.Character.Humanoid.Health = 0
					monster.Character.Humanoid.Died:Fire()
					expect(phase(monster)).toBe("Dead")
					world.advance(world.Config.Faction.RespawnCooldown + 3)
					expect(phase(monster)).toBe("Alive") -- 선택 창 없이 부활
					expect(monster.loadCalls).toBe(2)
				end
			)
		end
	)
end
