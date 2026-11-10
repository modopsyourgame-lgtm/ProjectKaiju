--!nonstrict
-- 시험 지원 ServiceWorld 의 5단계(5a) 확장 스펙: opts.monster(전투 부품 자동 켜기·기본 동작 불변)·가짜 서비스 확장(SpawnService 게이트 기록·ShopService 업그레이드 레벨/기본 해금·
-- MapService isNavigable 주입/괴수 스폰 점/pickSpawn)·world.spawnMonster. 괴수 서버 서비스의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-5a.md §9.1. 가짜 괴수 캐릭터·공간 질의 자체는 monsterworld.spec, 클라이언트는 clientworld_monster.spec.)
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MonsterWorld = require("../../support/MonsterWorld")

	local ALL_FAKES = { "SpawnService", "ShopService", "PointsService", "MapService", "DataService" }

	local function newWorld(opts)
		opts = opts or {}
		opts.services = opts.services or {}
		if opts.monster == nil then
			opts.monster = { fakes = ALL_FAKES }
		end
		return ServiceWorld.new(opts)
	end

	t.describe("opts.monster 를 켜는 방법과 기본 동작 불변", function()
		t.test("opts.monster 가 없으면 괴수 부품이 하나도 없다(기존 시험은 그대로)", function()
			local world = ServiceWorld.new({})
			t.expect(world.addMonster).toBeNil()
			t.expect(world.spawnMonster).toBeNil()
			t.expect(world.newFakeHumanoid).toBeNil()
			t.expect(world.OverlapParams).toBeNil()
			t.expect(world.partBoundsCalls).toBeNil()
			t.expect(world.parentHook).toBeNil()
			t.expect(world.workspace.GetPartBoundsInRadius).toBeNil()
			t.expect(world.CollectionService.GetInstanceAddedSignal).toBeNil()
			t.expect(world.flush).toBeNil()
			t.expect(world.runSource("return Instance.new('Humanoid').TakeDamage")).toBeNil()
			t.expect(world.runSource("return OverlapParams")).toBeNil()
		end)

		t.test("combat 만 켜도 괴수 부품은 없다(4단계 시험 불변)", function()
			local world = ServiceWorld.new({ services = {}, combat = true })
			t.expect(world.addMonster).toBeNil()
			t.expect(world.workspace.GetPartBoundsInRadius).toBeNil()
			t.expect(world.CollectionService.GetInstanceAddedSignal).toBeNil()
			t.expect(world.runSource("return Instance.new('Humanoid').Health")).toBeNil() -- 일반 인스턴스
		end)

		t.test("monster = true 는 전투 부품(지연 큐·fireEvent·world.fakes)을 같이 켠다", function()
			local world = newWorld({ monster = true })
			t.expect(world.flush).toBeType("function")
			t.expect(world.fireEvent).toBeType("function")
			t.expect(next(world.fakes)).toBeNil()
			t.expect(world.addMonster).toBeType("function")
			t.expect(world.spawnMonster).toBeType("function")
			t.expect(world.monsterOpts ~= nil).toBe(true)
		end)

		t.test("monster = { fakes, diedMode } 는 combat 옵션으로 전달된다. fakes = all 이면 5종", function()
			local world = newWorld({ monster = { fakes = "all", diedMode = "manual" } })
			for _, name in ALL_FAKES do
				t.expect(world.fakes[name] ~= nil).toBe(true)
				t.expect(world.Services[name] == world.fakes[name]).toBe(true)
			end
			t.expect(world.diedMode).toBe("manual")
		end)

		t.test(
			"opts.combat 를 직접 주면 그것이 이긴다. 호출자의 옵션 표는 바뀌지 않는다",
			function()
				local opts =
					{ services = {}, monster = { fakes = ALL_FAKES }, combat = { fakes = { "PointsService" } } }
				local world = ServiceWorld.new(opts)
				t.expect(world.fakes.PointsService ~= nil).toBe(true)
				t.expect(world.fakes.SpawnService).toBeNil()
				local plain = { services = {}, monster = true }
				ServiceWorld.new(plain)
				t.expect(plain.combat).toBeNil()
			end
		)

		t.test("opts.combat = false 와는 함께 쓸 수 없다", function()
			t.expect(function()
				ServiceWorld.new({ services = {}, monster = true, combat = false })
			end).toThrow("combat")
		end)

		t.test("monster = false 는 켜지 않은 것과 같다", function()
			local world = ServiceWorld.new({ services = {}, monster = false })
			t.expect(world.addMonster).toBeNil()
		end)
	end)

	t.describe("가짜 SpawnService 확장: 게이트·recheck 기록", function()
		local function spawnFake()
			return newWorld().fakes.SpawnService
		end

		t.test("registerSpawnGate: 등록 기록·해제 함수·같은 key 는 교체", function()
			local fake = spawnFake()
			local first = function()
				return true
			end
			local second = function()
				return false
			end
			local undoFirst = fake.registerSpawnGate("Pick", first)
			t.expect(fake.gates.Pick == first).toBe(true)
			fake.registerSpawnGate("Pick", second)
			t.expect(fake.gates.Pick == second).toBe(true)
			t.expect(#fake.gateRegistrations).toBe(2)
			undoFirst() -- 이미 교체된 함수의 해제는 새 게이트를 지우지 않는다
			t.expect(fake.gates.Pick == second).toBe(true)
			local undoSecond = fake.registerSpawnGate("Other", first)
			undoSecond()
			t.expect(fake.gates.Other).toBeNil()
		end)

		t.test("registerSpawnGate: key 는 비어 있지 않은 문자열, fn 은 함수여야 한다", function()
			local fake = spawnFake()
			t.expect(function()
				fake.registerSpawnGate("", function() end)
			end).toThrow("key")
			t.expect(function()
				fake.registerSpawnGate(5, function() end)
			end).toThrow("key")
			t.expect(function()
				fake.registerSpawnGate("K", "함수 아님")
			end).toThrow("fn")
		end)

		t.test("recheckSpawns: 호출 횟수를 센다", function()
			local fake = spawnFake()
			t.expect(fake.recheckCalls).toBe(0)
			fake.recheckSpawns()
			fake.recheckSpawns()
			t.expect(fake.recheckCalls).toBe(2)
		end)

		t.test(
			"gatesHold: true 가 하나라도 있으면 보류. 오류·비불리언은 열림(진짜 tryBegin 규칙). 인자를 그대로 받는다",
			function()
				local fake = spawnFake()
				t.expect(fake.gatesHold("p", "Monster")).toBe(false) -- 게이트 없음
				local seen
				fake.registerSpawnGate("A", function(player, faction)
					seen = { player, faction }
					return false
				end)
				t.expect(fake.gatesHold("p", "Monster")).toBe(false)
				t.expect(seen[1]).toBe("p")
				t.expect(seen[2]).toBe("Monster")
				fake.registerSpawnGate("Boom", function()
					error("게이트 오류")
				end)
				fake.registerSpawnGate("Weird", function()
					return "yes"
				end)
				t.expect(fake.gatesHold("p", "Monster")).toBe(false)
				fake.registerSpawnGate("Holder", function(_, faction)
					return faction == "Monster"
				end)
				t.expect(fake.gatesHold("p", "Monster")).toBe(true)
				t.expect(fake.gatesHold("p", "Civilian")).toBe(false)
			end
		)

		t.test(
			"provider/providerCount: 가장 나중에 등록한 공급자를 종류·진영별로 찾는다",
			function()
				local fake = spawnFake()
				local older = function()
					return "old"
				end
				local newer = function()
					return "new"
				end
				t.expect(fake.provider("Spawn", "Monster")).toBeNil()
				fake.registerSpawnProvider("Monster", older)
				fake.registerSpawnProvider("Civilian", older)
				fake.registerSpawnProvider("Monster", newer) -- 3b 가 덮어쓴 뒤 괴수 서비스가 다시 등록하는 모양
				fake.registerCharacterProvider("Monster", older)
				t.expect(fake.provider("Spawn", "Monster")()).toBe("new")
				t.expect(fake.provider("Character", "Monster")()).toBe("old")
				t.expect(fake.provider("Spawn", "Civilian")()).toBe("old")
				t.expect(fake.providerCount("Spawn", "Monster")).toBe(2)
				t.expect(fake.providerCount("Character", "Civilian")).toBe(0)
			end
		)

		t.test("기존 가짜 동작(holdSpawns·getPhase)은 그대로", function()
			local fake = spawnFake()
			fake.holdSpawns("map")
			t.expect(fake.isSpawnHeld()).toBe(true)
			t.expect(fake.gatesHold("p", "Monster")).toBe(false) -- 전역 열쇠는 게이트가 아니다
			t.expect(fake.getPhase("p")).toBe("Unselected")
		end)
	end)

	t.describe("가짜 ShopService 확장: 업그레이드 레벨·기본 해금", function()
		local function shopWorld()
			local world = newWorld()
			return world, world.fakes.ShopService, world.addPlayer("P")
		end

		t.test(
			"getUpgradeLevel 기본 0, setUpgradeLevel 은 UpgradeChanged(player, monsterId, upgradeId, level) 를 발화",
			function()
				local _, shop, player = shopWorld()
				local seen = {}
				shop.UpgradeChanged:Connect(function(...)
					table.insert(seen, table.pack(...))
				end)
				t.expect(shop.getUpgradeLevel(player, "Bio_Land_T1", "MaxHealth")).toBe(0)
				shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 3)
				t.expect(shop.getUpgradeLevel(player, "Bio_Land_T1", "MaxHealth")).toBe(3)
				t.expect(#seen).toBe(1)
				t.expect(seen[1][1] == player).toBe(true)
				t.expect(seen[1][2]).toBe("Bio_Land_T1")
				t.expect(seen[1][3]).toBe("MaxHealth")
				t.expect(seen[1][4]).toBe(3)
			end
		)

		t.test("silent = true 면 조용히(신호 없음)", function()
			local _, shop, player = shopWorld()
			local count = 0
			shop.UpgradeChanged:Connect(function()
				count += 1
			end)
			shop.setUpgradeLevel(player, "Bio_Land_T1", "Regen", 2, true)
			t.expect(count).toBe(0)
			t.expect(shop.getUpgradeLevel(player, "Bio_Land_T1", "Regen")).toBe(2)
		end)

		t.test("괴수마다·업그레이드마다·플레이어마다 따로(승계 없음)", function()
			local world, shop, player = shopWorld()
			local other = world.addPlayer("Q")
			shop.setUpgradeLevel(player, "Bio_Land_T1", "MaxHealth", 4, true)
			t.expect(shop.getUpgradeLevel(player, "Bio_Sea_T1", "MaxHealth")).toBe(0)
			t.expect(shop.getUpgradeLevel(player, "Bio_Land_T1", "Regen")).toBe(0)
			t.expect(shop.getUpgradeLevel(other, "Bio_Land_T1", "MaxHealth")).toBe(0)
		end)

		t.test(
			"기본 해금 괴수(생물형 3종)는 처음부터 해금, 비생물형은 setUnlocked/unlock 해야 해금",
			function()
				local _, shop, player = shopWorld()
				for _, id in { "Bio_Land_T1", "Bio_Sea_T1", "Bio_Air_T1" } do
					t.expect(shop.isUnlocked(player, id)).toBe(true)
				end
				for _, id in { "NonBio_Land_T1", "NonBio_Sea_T1", "NonBio_Air_T1" } do
					t.expect(shop.isUnlocked(player, id)).toBe(false)
				end
				t.expect(shop.isUnlocked(player, "Wpn_Pistol_T1")).toBe(false) -- 괴수가 아닌 것은 4단계 가짜 규칙 그대로
				t.expect(shop.isUnlocked(player, 5)).toBe(false) -- 문자열이 아니어도 오류 없이 false
				shop.setUnlocked(player, "NonBio_Land_T1", true)
				t.expect(shop.isUnlocked(player, "NonBio_Land_T1")).toBe(true)
				t.expect(shop.isUnlocked(player, "NonBio_Sea_T1")).toBe(false)
			end
		)
	end)

	t.describe("가짜 MapService 확장: isNavigable 주입·괴수 스폰 점·pickSpawn", function()
		local function mapWorld(monsterOpts)
			local world = newWorld({ monster = monsterOpts or { fakes = ALL_FAKES } })
			return world, world.fakes.MapService
		end

		t.test("isNavigable 기본은 전부 육지(false). 호출 횟수를 센다", function()
			local _, map = mapWorld()
			t.expect(map.isNavigable(0, 0)).toBe(false)
			t.expect(map.isNavigable(1000, -1000)).toBe(false)
			t.expect(map.navigableCalls).toBe(2)
		end)

		t.test(
			"setNavigable: 불리언·함수·박스를 받는다. nil 이면 주입을 지운다. 그 밖은 오류",
			function()
				local _, map = mapWorld()
				map.setNavigable(true)
				t.expect(map.isNavigable(5, 5)).toBe(true)
				map.setNavigable(function(x)
					return x > 0
				end)
				t.expect(map.isNavigable(1, 0)).toBe(true)
				t.expect(map.isNavigable(-1, 0)).toBe(false)
				map.setNavigable({ minX = 0, maxX = 10, minZ = -5, maxZ = 5 })
				t.expect(map.isNavigable(10, 5)).toBe(true) -- 경계 포함
				t.expect(map.isNavigable(10.01, 5)).toBe(false)
				t.expect(map.isNavigable(5, -5.01)).toBe(false)
				map.setNavigable(nil)
				t.expect(map.isNavigable(5, 0)).toBe(false)
				t.expect(function()
					map.setNavigable("물")
				end).toThrow("setNavigable")
			end
		)

		t.test("함수가 true 가 아닌 값을 돌려주면 false(진짜처럼 불리언만)", function()
			local _, map = mapWorld()
			map.setNavigable(function()
				return 1
			end)
			t.expect(map.isNavigable(0, 0)).toBe(false)
		end)

		t.test(
			"계획이 없으면(plan = false) isNavigable 은 false, pickSpawn 은 nil, setMonsterSpawns 는 오류",
			function()
				local world = newWorld({ monster = { fakes = ALL_FAKES } })
				local map = world.fakes.MapService
				map.setNavigable(true)
				map.plan = nil
				t.expect(map.getPlan()).toBeNil()
				t.expect(map.isNavigable(0, 0)).toBe(false)
				t.expect(map.pickSpawn("Monster")).toBeNil()
				t.expect(function()
					map.setMonsterSpawns({})
				end).toThrow("계획")
			end
		)

		t.test(
			"기본 계획의 괴수 점은 비어 있다. setMonsterSpawns 는 새 얼린 계획을 만들고 다른 진영은 그대로",
			function()
				local _, map = mapWorld()
				local before = map.getPlan()
				t.expect(#before.Spawn.Monster).toBe(0)
				map.setMonsterSpawns({ MonsterWorld.spawnPoint("K:1", 1, 2, 0, "Land") })
				local plan = map.getPlan()
				t.expect(#plan.Spawn.Monster).toBe(1)
				t.expect(plan.Spawn.Monster[1].x).toBe(1)
				t.expect(#before.Spawn.Monster).toBe(0) -- 옛 계획은 그대로
				t.expect(#plan.Spawn.Military).toBe(#before.Spawn.Military)
				t.expect(plan.GroundY).toBe(before.GroundY)
				t.expect(table.isfrozen(plan)).toBe(true)
				t.expect(table.isfrozen(plan.Spawn)).toBe(true)
				t.expect(table.isfrozen(plan.Spawn.Monster)).toBe(true)
			end
		)

		t.test('monster.spawnPoints = "default" 이거나 목록이면 처음부터 괴수 점이 있다', function()
			local _, withDefault = mapWorld({ fakes = ALL_FAKES, spawnPoints = "default" })
			t.expect(#withDefault.getPlan().Spawn.Monster).toBe(#MonsterWorld.defaultSpawnPoints())
			local _, withList = mapWorld({ fakes = ALL_FAKES, spawnPoints = { MonsterWorld.spawnPoint("K:9", 9, 9) } })
			t.expect(withList.getPlan().Spawn.Monster[1].Id).toBe("K:9")
		end)

		t.test(
			"pickSpawn: 호출 기록·계획이 있으면 항상 유한한 Pose(높이 = GroundY + SpawnHeightOffset)·주입 가능",
			function()
				local world, map = mapWorld()
				local pose = map.pickSpawn("Monster")
				t.expect(
					MonsterWorld.isFinite(pose.x) and MonsterWorld.isFinite(pose.y) and MonsterWorld.isFinite(pose.z)
				)
					.toBe(true)
				t.expect(MonsterWorld.isFinite(pose.Yaw)).toBe(true)
				t.expect(pose.y).toBe(map.getPlan().GroundY + world.Config.Spawn.SpawnHeightOffset)
				map.setPickSpawn(function(faction)
					return { x = 7, y = 8, z = 9, Yaw = 10, Surface = "Sea", Faction = faction }
				end)
				t.expect(map.pickSpawn("Civilian").x).toBe(7)
				map.setPickSpawn(nil)
				t.expect(map.pickSpawn("Monster").x).toBe(pose.x)
				t.expect(map.pickSpawnCalls).toEqual({ "Monster", "Civilian", "Monster" })
			end
		)

		t.test("Ready: setReady(true) 는 Ready 를 발화한다(4단계 가짜 그대로)", function()
			local _, map = mapWorld()
			local fired = 0
			map.Ready:Connect(function()
				fired += 1
			end)
			map.setReady(true)
			t.expect(fired).toBe(1)
			t.expect(map.isReady()).toBe(true)
		end)
	end)

	t.describe("world.spawnMonster: 진영 선택 + 괴수 몸 + 가짜 SpawnService", function()
		local function spawnWorld(monsterOpts)
			local world = ServiceWorld.new({
				services = { "FactionService", "RelationService" },
				monster = monsterOpts or { fakes = { "SpawnService" } },
			})
			t.expect(world.init()).toBeNil()
			return world
		end

		t.test(
			"진영이 Monster 가 되고 몸·Attribute·SpawnService 단계·CharacterSpawned 가 맞는다. 괴수 ID 문자열을 받는다",
			function()
				local world = spawnWorld()
				local player = world.addPlayer("P")
				local spawned = {}
				world.fakes.SpawnService.CharacterSpawned:Connect(function(p, character, faction)
					table.insert(spawned, { p, character, faction })
				end)
				local model, humanoid = world.spawnMonster(player, "Bio_Air_T1")
				t.expect(world.Faction.getFaction(player)).toBe("Monster")
				t.expect(model:GetAttribute("MonsterId")).toBe("Bio_Air_T1")
				t.expect(model:GetAttribute("Faction")).toBe("Monster")
				t.expect(world.fakes.SpawnService.getPhase(player)).toBe("Alive")
				t.expect(#spawned).toBe(1)
				t.expect(spawned[1][2] == model).toBe(true)
				t.expect(spawned[1][3]).toBe("Monster")
				t.expect(player.Character == model).toBe(true)
				t.expect(humanoid.Health).toBe(humanoid.MaxHealth)
			end
		)

		t.test(
			"죽으면 가짜 SpawnService 가 CharacterDied(Monster) 를 발화하고 단계가 Dead 가 된다",
			function()
				local world = spawnWorld()
				local player = world.addPlayer("P")
				local died = {}
				world.fakes.SpawnService.CharacterDied:Connect(function(p, character, faction)
					table.insert(died, { p, character, faction })
				end)
				local model, humanoid = world.spawnMonster(player, { monsterId = "Bio_Land_T1", health = 50 })
				humanoid:TakeDamage(50)
				t.expect(#died).toBe(1)
				t.expect(died[1][2] == model).toBe(true)
				t.expect(died[1][3]).toBe("Monster")
				t.expect(world.fakes.SpawnService.getPhase(player)).toBe("Dead")
			end
		)

		t.test(
			"다시 부르면 옛 몸을 파괴하고 새로 만든다(진영 선택은 다시 하지 않는다)",
			function()
				local world = spawnWorld()
				local player = world.addPlayer("P")
				local first = world.spawnMonster(player, "Bio_Land_T1")
				local second = world.spawnMonster(player, "Bio_Sea_T1")
				t.expect(first ~= second).toBe(true)
				t.expect(world.isDestroyed(first)).toBe(true)
				t.expect(player.Character == second).toBe(true)
				t.expect(second:GetAttribute("MonsterId")).toBe("Bio_Sea_T1")
			end
		)

		t.test("skipSelect 는 진영 선택을 건너뛴다. 선택이 거절되면(괴수 상한) 오류", function()
			local world = ServiceWorld.new({
				services = { "FactionService", "RelationService" },
				monster = { fakes = { "SpawnService" } },
				config = {
					Faction = function(section)
						section.MonsterCap = 1
					end,
				},
			})
			world.init()
			local first, second = world.addPlayer("A"), world.addPlayer("B")
			world.spawnMonster(first, "Bio_Land_T1")
			t.expect(function()
				world.spawnMonster(second, "Bio_Land_T1")
			end).toThrow("진영 선택 실패")
			world.spawnMonster(second, { monsterId = "Bio_Land_T1", skipSelect = true })
			t.expect(second.Character ~= nil).toBe(true)
		end)

		t.test("가짜 SpawnService 가 없으면 몸만 만든다(오류 없음)", function()
			local world = ServiceWorld.new({ services = {}, monster = true })
			local player = world.addPlayer("P")
			local model = world.spawnMonster(player, "Bio_Land_T1")
			t.expect(player.Character == model).toBe(true)
		end)

		t.test(
			"서비스 코드가 읽는 환경에서 OverlapParams·GetPartBoundsInRadius 로 다른 괴수의 몸을 찾는다(내 몸은 Exclude)",
			function()
				local world = spawnWorld()
				local attacker, victim = world.addPlayer("P"), world.addPlayer("V")
				world.spawnMonster(attacker, "Bio_Land_T1")
				world.spawnMonster(victim, "Bio_Land_T1")
				local count = world.runSource([[
				local params = OverlapParams.new()
				params.FilterDescendantsInstances = { workspace:FindFirstChild("P") }
				local list = workspace:GetPartBoundsInRadius(Vector3.new(0, 30, 0), 3, params)
				local names = {}
				for _, part in list do
					table.insert(names, part.Parent.Name .. "." .. part.Name)
				end
				table.sort(names)
				return table.concat(names, ",")
			]])
				t.expect(count).toBe("V.Body,V.HumanoidRootPart")
			end
		)
	end)
end
