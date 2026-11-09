--!nonstrict
-- SpawnService 스폰 게이트 시뮬레이션 스펙(3b, D-073, 계약 stage-3b §3.7). "맵이 준비되기 전에는 스폰하지 않고, 준비되면 기다리던 플레이어를 한꺼번에 처리한다."
-- 실제 SpawnService·FactionService·SpawnFlow 소스를 ServiceWorld 의 가짜 세계에서 그대로 돌린다(D-020). 플레이어·캐릭터는 이 스펙이 만든 가짜
-- (LoadCharacterAsync 가 0.5초 기다린 뒤 Humanoid 가 있는 Model 을 붙이고 CharacterAdded 를 낸다 — spawnservice_sim 의 가짜와 같은 가정).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local CFrame = MapWorld.CFrame

	local GATE = "Map"

	local function newWorld(beforeInit)
		local world = ServiceWorld.new({ services = { "FactionService", "SpawnService" }, scheduler = true })
		world.spawn = world.Services.SpawnService
		if beforeInit ~= nil then
			beforeInit(world)
		end
		local err = world.init()
		t.expect(err).toBeNil()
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

	local function rootPosition(player)
		return player.Character.PrimaryPart.Position
	end

	t.describe("스폰 게이트: 닫혀 있는 동안", function()
		t.test(
			"준비 전에는 스폰하지 않는다 — 진영을 골라도 대기 단계·SpawnAt 이 그대로고 캐릭터를 만들지 않는다",
			function()
				local world = newWorld()
				world.spawn.holdSpawns(GATE)
				local player = addPlayer(world, "A")
				local spawnAtBefore = player:GetAttribute("SpawnAt")
				t.expect(world.select(player, "Military")).toBe(true)
				t.expect(phase(player)).toBe("Joining")
				local joiningAt = player:GetAttribute("SpawnAt")
				world.advance(10)
				t.expect(phase(player)).toBe("Joining") -- 10초가 지나도 시작하지 않는다
				t.expect(player:GetAttribute("SpawnAt")).toBe(joiningAt) -- 게이트가 상태를 바꾸지 않았다
				t.expect(spawnAtBefore).toBe(0)
				t.expect(player.loadCalls).toBe(0)
				t.expect(player.Character).toBeNil()
				t.expect(world.spawn.isSpawnHeld()).toBe(true)
				t.expect(world.taskErrors).toEqual({})
			end
		)

		t.test(
			"게이트는 진행 중인 스폰을 막지 않는다 — 이미 Spawning 인 플레이어는 끝까지 간다",
			function()
				local world = newWorld()
				local early = addPlayer(world, "Early")
				world.select(early, "Military")
				t.expect(phase(early)).toBe("Spawning") -- FirstSpawnDelay 0 이라 선택 즉시 시작
				world.spawn.holdSpawns(GATE) -- 스폰 도중에 닫는다
				local late = addPlayer(world, "Late")
				world.select(late, "Civilian")
				world.advance(3)
				t.expect(phase(early)).toBe("Alive")
				t.expect(early.loadCalls).toBe(1)
				t.expect(phase(late)).toBe("Joining") -- 새 스폰은 보류
				t.expect(late.loadCalls).toBe(0)
			end
		)

		t.test(
			"Init 은 열쇠를 지우지 않는다(Init 전에 닫아 둔 게이트가 그대로 닫혀 있다)",
			function()
				local world = newWorld(function(w)
					w.spawn.holdSpawns("Early")
				end)
				t.expect(world.spawn.isSpawnHeld()).toBe(true)
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				world.advance(2)
				t.expect(phase(player)).toBe("Joining")
			end
		)
	end)

	t.describe("스폰 게이트: 열리면", function()
		t.test(
			"기다리던 플레이어를 다음 Heartbeat 에 한꺼번에 처리한다(폴링 간격을 기다리지 않는다)",
			function()
				local world = newWorld()
				world.spawn.holdSpawns(GATE)
				local players = {}
				for index, faction in { "Military", "Military", "Civilian", "Monster" } do
					local player = addPlayer(world, "P" .. index)
					world.select(player, faction)
					table.insert(players, player)
				end
				world.advance(5)
				for _, player in players do
					t.expect(phase(player)).toBe("Joining")
				end
				world.spawn.releaseSpawns(GATE)
				t.expect(world.spawn.isSpawnHeld()).toBe(false)
				world.heartbeat(0.01) -- 폴링 간격(0.25초)보다 훨씬 짧은 Heartbeat 한 번
				for _, player in players do
					t.expect(phase(player)).toBe("Spawning") -- 전원이 같은 Heartbeat 에 시작
				end
				world.advance(2)
				for _, player in players do
					t.expect(phase(player)).toBe("Alive")
					t.expect(player.loadCalls).toBe(1)
				end
				t.expect(world.taskErrors).toEqual({})
			end
		)

		t.test(
			"열쇠가 둘이면 둘 다 풀려야 열리고, 같은 열쇠를 두 번 닫아도 한 번 풀면 열린다",
			function()
				local world = newWorld()
				world.spawn.holdSpawns("A")
				world.spawn.holdSpawns("A") -- 중복은 하나
				world.spawn.releaseSpawns("A")
				t.expect(world.spawn.isSpawnHeld()).toBe(false)

				world.spawn.holdSpawns("A")
				world.spawn.holdSpawns("B")
				local player = addPlayer(world, "P")
				world.select(player, "Military")
				world.spawn.releaseSpawns("A")
				t.expect(world.spawn.isSpawnHeld()).toBe(true) -- B 가 남았다
				world.advance(3)
				t.expect(phase(player)).toBe("Joining")
				world.spawn.releaseSpawns("B")
				world.advance(3)
				t.expect(phase(player)).toBe("Alive")
			end
		)

		t.test(
			"모르는 열쇠를 풀어도 아무 일이 없고, 닫을 때 key 가 문자열이 아니면 error 다",
			function()
				local world = newWorld()
				world.spawn.releaseSpawns("없는 열쇠")
				world.spawn.releaseSpawns(nil)
				t.expect(world.spawn.isSpawnHeld()).toBe(false)
				world.spawn.holdSpawns(GATE)
				world.spawn.releaseSpawns("없는 열쇠")
				t.expect(world.spawn.isSpawnHeld()).toBe(true)
				for _, bad in { "", 5, true } do
					t.expect(function()
						world.spawn.holdSpawns(bad)
					end).toThrow("key")
				end
				t.expect(function()
					world.spawn.holdSpawns(nil)
				end).toThrow("key")
				t.expect(world.spawn.isSpawnHeld()).toBe(true)
			end
		)

		t.test(
			"기본은 열림이다 — 열쇠를 한 번도 닫지 않으면 기존처럼 곧바로 스폰한다(임시 패드 위)",
			function()
				local world = newWorld()
				t.expect(world.spawn.isSpawnHeld()).toBe(false)
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				world.advance(2)
				t.expect(phase(player)).toBe("Alive")
				local position = rootPosition(player)
				t.expect(math.abs(position.X) <= world.Config.Spawn.ScatterRadius).toBe(true) -- Military 패드는 (0, ·, 0) 근처
			end
		)
	end)

	t.describe("임시 패드 제거(removeTempPads)", function()
		t.test("폴더를 지우고, 두 번 불러도 안전하다(멱등)", function()
			local world = newWorld()
			t.expect(world.workspace:FindFirstChild("SpawnPads")).never.toBeNil()
			world.spawn.removeTempPads()
			t.expect(world.workspace:FindFirstChild("SpawnPads")).toBeNil()
			world.spawn.removeTempPads()
			t.expect(world.workspace:FindFirstChild("SpawnPads")).toBeNil()
		end)

		t.test(
			"패드를 지운 뒤 공급자가 없으면 허공에 스폰하지 않고 실패·재시도로 간다",
			function()
				local world = newWorld()
				world.spawn.removeTempPads()
				local player = addPlayer(world, "A")
				world.select(player, "Military")
				world.advance(0.5)
				t.expect(phase(player)).toBe("Dead") -- 재시도 대기
				t.expect(player.loadCalls).toBe(0) -- 캐릭터를 만들지 않았다
				t.expect(world.warned("스폰 실패")).toBe(true)
			end
		)

		t.test("공급자가 있으면 패드가 없어도 공급자의 위치에서 스폰한다", function()
			local world = newWorld()
			world.spawn.registerSpawnProvider("Military", function()
				return CFrame.new(300, 25, -400)
			end)
			world.spawn.removeTempPads()
			local player = addPlayer(world, "A")
			world.select(player, "Military")
			world.advance(2)
			t.expect(phase(player)).toBe("Alive")
			local position = rootPosition(player)
			t.expect(position.X).toBeNear(300)
			t.expect(position.Y).toBeNear(25)
			t.expect(position.Z).toBeNear(-400)
		end)
	end)
end
