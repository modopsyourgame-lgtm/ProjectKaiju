--!nonstrict
-- 시험 지원 ServiceWorld 의 4단계 확장 스펙: opts.overrides(파일 대신 주입)·opts.combat(전투 부품)·world.fireEvent(서버 이벤트 흉내)·
-- 진짜 같은 지연 큐(task.defer → flush)·가짜 서비스 5종(SpawnService·ShopService·PointsService·MapService·DataService)·world.spawnCharacter.
-- 전투 서비스(WeaponService·CombatService·CombatDummyService)의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로, 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-4.md §9.1. 기존 서비스 시험이 그대로 통과하는지는 기존 스펙들이 확인한다.)
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local CombatWorld = require("../../support/CombatWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3

	local function newWorld(opts)
		opts = opts or {}
		opts.services = opts.services or {}
		return ServiceWorld.new(opts)
	end

	t.describe("opts.overrides: 파일 대신 서비스를 주입한다", function()
		t.test(
			"표를 주면 그 서비스는 파일을 읽지 않고 그 표가 world.Services·ctx.Services 에 들어간다",
			function()
				local marker = { Name = "RelationService", Priority = 25 }
				local world = newWorld({
					services = { "FactionService", "RelationService" },
					overrides = { RelationService = marker },
				})
				t.expect(world.Services.RelationService == marker).toBe(true)
				t.expect(world.ctx.Services.RelationService == marker).toBe(true)
				t.expect(world.Services.FactionService ~= nil).toBe(true)
				t.expect(world.Faction == world.Services.FactionService).toBe(true)
			end
		)

		t.test(
			"함수 형태: world 를 받아서 표를 돌려준다(world.load 로 공용 모듈을 쓸 수 있다)",
			function()
				local received
				local world = newWorld({
					overrides = function(w)
						received = w
						return { ExtraService = { Name = "ExtraService", Signal = w.load("Shared/Util/Signal") } }
					end,
				})
				t.expect(received == world).toBe(true)
				t.expect(world.Services.ExtraService.Signal.new).toBeType("function")
			end
		)

		t.test(
			'opts.services 에 없는 이름의 override 는 추가된다. 값 false 는 "그 서비스는 없다"',
			function()
				local world = newWorld({
					services = { "FactionService", "RelationService" },
					overrides = { Extra = { Name = "Extra" }, RelationService = false },
				})
				t.expect(world.Services.Extra ~= nil).toBe(true)
				t.expect(world.Services.RelationService).toBeNil()
				t.expect(world.ctx.Services.RelationService).toBeNil()
				t.expect(world.Services.FactionService ~= nil).toBe(true)
			end
		)

		t.test("주입한 서비스도 Priority 순서(같으면 이름순)로 Init·Start 된다", function()
			local order = {}
			local function service(name, priority)
				return {
					Name = name,
					Priority = priority,
					Init = function(ctx)
						table.insert(order, "Init:" .. name)
						t.expect(ctx.Services[name] ~= nil).toBe(true)
					end,
					Start = function()
						table.insert(order, "Start:" .. name)
					end,
				}
			end
			local world = newWorld({
				overrides = { B = service("B", 20), A = service("A", 20), Early = service("Early", 5) },
			})
			t.expect(world.init()).toBeNil()
			t.expect(world.start()).toBeNil()
			t.expect(order).toEqual({ "Init:Early", "Init:A", "Init:B", "Start:Early", "Start:A", "Start:B" })
		end)

		t.test(
			"overrides 를 쓰지 않으면 기존 동작 그대로(world.fakes 도 world.flush 도 없다)",
			function()
				local world = ServiceWorld.new({})
				t.expect(world.Services.FactionService ~= nil).toBe(true)
				t.expect(world.flush).toBeNil()
				t.expect(world.fireEvent).toBeNil()
			end
		)
	end)

	t.describe("opts.combat.fakes: 가짜 서비스 5종", function()
		t.test('fakes = "all" 이면 5종이 world.fakes 와 world.Services 에 있다', function()
			local world = newWorld({ combat = { fakes = "all" } })
			for _, name in { "SpawnService", "ShopService", "PointsService", "MapService", "DataService" } do
				t.expect(world.fakes[name] ~= nil).toBe(true)
				t.expect(world.Services[name] == world.fakes[name]).toBe(true)
				t.expect(world.fakes[name].Name).toBe(name)
			end
		end)

		t.test("목록을 주면 그 이름만 만든다. combat = true 면 가짜 서비스는 없다", function()
			local world = newWorld({ combat = { fakes = { "PointsService" } } })
			t.expect(world.fakes.PointsService ~= nil).toBe(true)
			t.expect(world.fakes.SpawnService).toBeNil()
			t.expect(world.Services.SpawnService).toBeNil()
			local bare = newWorld({ combat = true })
			t.expect(next(bare.fakes)).toBeNil()
		end)

		t.test(
			"overrides 가 fakes 보다 세다(같은 이름이면 override 가 이긴다, false 면 없앤다)",
			function()
				local mine = { Name = "PointsService" }
				local world = newWorld({
					combat = { fakes = "all" },
					overrides = { PointsService = mine, MapService = false },
				})
				t.expect(world.Services.PointsService == mine).toBe(true)
				t.expect(world.Services.MapService).toBeNil()
				t.expect(world.Services.SpawnService ~= nil).toBe(true)
			end
		)

		t.test("모르는 가짜 서비스 이름이면 오류", function()
			t.expect(function()
				newWorld({ combat = { fakes = { "NoSuchService" } } })
			end).toThrow()
		end)

		t.test(
			"SpawnService: 기본 단계 Unselected, spawned → Alive + CharacterSpawned, died → Dead + CharacterDied",
			function()
				local world = newWorld({ combat = { fakes = { "SpawnService" } } })
				local spawn = world.fakes.SpawnService
				local player = world.addPlayer("P")
				local events = {}
				spawn.CharacterSpawned:Connect(function(p, character, faction)
					table.insert(events, { "Spawned", p, character, faction })
				end)
				spawn.CharacterDied:Connect(function(p, character, faction)
					table.insert(events, { "Died", p, character, faction })
				end)
				t.expect(spawn.getPhase(player)).toBe("Unselected")
				t.expect(spawn.getSpawnAt(player)).toBe(0)
				spawn.spawned(player, "모델", "Military")
				t.expect(spawn.getPhase(player)).toBe("Alive")
				spawn.died(player, "모델", "Military")
				t.expect(spawn.getPhase(player)).toBe("Dead")
				t.expect(#events).toBe(2)
				t.expect(events[1][1]).toBe("Spawned")
				t.expect(events[1][4]).toBe("Military")
				t.expect(events[2][1]).toBe("Died")
				spawn.setPhase(player, "Joining")
				t.expect(spawn.getPhase(player)).toBe("Joining")
			end
		)

		t.test(
			"SpawnService: 게이트는 열쇠 집합(holdSpawns/releaseSpawns/isSpawnHeld), provider 등록은 기록만",
			function()
				local world = newWorld({ combat = { fakes = { "SpawnService" } } })
				local spawn = world.fakes.SpawnService
				t.expect(spawn.isSpawnHeld()).toBe(false)
				spawn.holdSpawns("map")
				spawn.holdSpawns("map")
				spawn.holdSpawns("other")
				t.expect(spawn.isSpawnHeld()).toBe(true)
				spawn.releaseSpawns("map")
				t.expect(spawn.isSpawnHeld()).toBe(true)
				spawn.releaseSpawns("other")
				t.expect(spawn.isSpawnHeld()).toBe(false)
				local undo = spawn.registerSpawnProvider("Military", function() end)
				spawn.registerCharacterProvider("Monster", function() end)
				t.expect(undo).toBeType("function")
				t.expect(#spawn.providers).toBe(2)
				t.expect(spawn.providers[1].kind).toBe("Spawn")
				t.expect(spawn.providers[2].faction).toBe("Monster")
			end
		)

		t.test("ShopService: setUnlocked 는 조용히, unlock 은 UnlockChanged(player, itemId) 까지", function()
			local world = newWorld({ combat = { fakes = { "ShopService" } } })
			local shop = world.fakes.ShopService
			local player = world.addPlayer("P")
			local seen = {}
			shop.UnlockChanged:Connect(function(p, itemId)
				table.insert(seen, { p, itemId })
			end)
			t.expect(shop.isUnlocked(player, "Wpn_Pistol_T1")).toBe(false)
			shop.setUnlocked(player, "Wpn_Pistol_T1", true)
			t.expect(shop.isUnlocked(player, "Wpn_Pistol_T1")).toBe(true)
			t.expect(#seen).toBe(0)
			shop.setUnlocked(player, "Wpn_Pistol_T1", false)
			t.expect(shop.isUnlocked(player, "Wpn_Pistol_T1")).toBe(false)
			shop.unlock(player, "Wpn_Smg_T1")
			t.expect(shop.isUnlocked(player, "Wpn_Smg_T1")).toBe(true)
			t.expect(#seen).toBe(1)
			t.expect(seen[1][1] == player).toBe(true)
			t.expect(seen[1][2]).toBe("Wpn_Smg_T1")
			local ok, code = shop.purchase(player, "Wpn_Rifle_T1")
			t.expect(ok).toBe(true)
			t.expect(code).toBe("Ok")
			t.expect(#seen).toBe(2)
		end)

		t.test(
			"PointsService: awardKill/awardDamage 를 호출 순서대로 기록하고 지급량을 돌려준다",
			function()
				local points = CombatWorld.newPointsService(newWorld(), { killReward = 7, damageRate = 0.5 })
				local a, b = { Name = "A" }, { Name = "B" }
				t.expect(points.awardDamage(a, b, 9)).toBe(4) -- 내림(0.5 × 9)
				t.expect(points.awardKill(a, b)).toBe(7)
				t.expect(points.getPoints(a)).toBe(11)
				t.expect(points.getPoints(b)).toBe(0)
				t.expect(#points.calls).toBe(2)
				t.expect(points.calls[1].Kind).toBe("Damage")
				t.expect(points.calls[1].Effective).toBe(9)
				t.expect(points.calls[2].Kind).toBe("Kill")
				t.expect(#points.kills).toBe(1)
				t.expect(#points.damages).toBe(1)
				t.expect(points.kills[1].Victim == b).toBe(true)
			end
		)

		t.test("PointsService: throwOnCall = true 면 호출마다 오류(그래도 호출은 기록된다)", function()
			local points = CombatWorld.newPointsService(newWorld(), { throwOnCall = true })
			t.expect(function()
				points.awardKill({}, {})
			end).toThrow()
			t.expect(function()
				points.awardDamage({}, {}, 5)
			end).toThrow()
			t.expect(#points.calls).toBe(2)
		end)

		t.test(
			"MapService: 기본 계획(기지 2·민간 점·Yaw·x/z)과 getGroundY, Ready 는 setReady(true) 때 발화",
			function()
				local world = newWorld({ combat = { fakes = { "MapService" } } })
				local map = world.fakes.MapService
				t.expect(map.isReady()).toBe(true)
				t.expect(map.hasFailed()).toBe(false)
				local plan = map.getPlan()
				t.expect(#plan.Bases).toBe(2)
				t.expect(#plan.Spawn.Military).toBeGreaterThan(0)
				t.expect(#plan.Spawn.Civilian).toBeGreaterThan(0)
				local point = plan.Spawn.Military[1]
				t.expect(point.BaseId).toBe("BaseA")
				t.expect(point.x).toBeType("number")
				t.expect(point.z).toBeType("number")
				t.expect(point.Yaw).toBeType("number")
				t.expect(map.getBase("BaseB").Id).toBe("BaseB")
				t.expect(map.getBase("Nope")).toBeNil()
				t.expect(map.getGroundY()).toBe(plan.GroundY)
				t.expect(map.getWaterY()).toBe(plan.WaterY)
				t.expect(function()
					plan.GroundY = 1
				end).toThrow() -- 진짜처럼 얼려 있다

				local readyCount = 0
				local late = newWorld({ combat = { fakes = { "MapService" } }, overrides = nil })
				late.fakes.MapService.ready = false
				late.fakes.MapService.Ready:Connect(function()
					readyCount += 1
				end)
				t.expect(late.fakes.MapService.isReady()).toBe(false)
				late.fakes.MapService.setReady(true)
				t.expect(late.fakes.MapService.isReady()).toBe(true)
				t.expect(readyCount).toBe(1)
			end
		)

		t.test(
			"MapService: ready = false · plan = false 이면 준비 전·계획 없음, getGroundY 는 Config 값",
			function()
				local world = newWorld({
					overrides = function(w)
						return { MapService = CombatWorld.newMapService(w, { ready = false, plan = false }) }
					end,
				})
				local map = world.Services.MapService
				t.expect(map.isReady()).toBe(false)
				t.expect(map.getPlan()).toBeNil()
				t.expect(map.getGroundY()).toBe(world.Config.Map.GroundY)
			end
		)

		t.test("DataService: loadProfile 이 isLoaded 와 ProfileLoaded(player, info) 를 만든다", function()
			local world = newWorld({ combat = { fakes = { "DataService" } } })
			local data = world.fakes.DataService
			local player = world.addPlayer("P")
			local seen = {}
			data.ProfileLoaded:Connect(function(p, info)
				table.insert(seen, { p, info })
			end)
			t.expect(data.isLoaded(player)).toBe(false)
			t.expect(data.getState(player)).toBe("None")
			data.loadProfile(player)
			t.expect(data.isLoaded(player)).toBe(true)
			t.expect(data.getState(player)).toBe("Loaded")
			t.expect(seen[1][1] == player).toBe(true)
			t.expect(seen[1][2].WasNew).toBe(false)
			data.releaseProfile(player)
			t.expect(data.isLoaded(player)).toBe(false)
		end)
	end)

	t.describe("지연 큐: task.defer 는 동기 구간이 끝난 뒤 실행된다", function()
		t.test(
			"combat 를 켜면 defer 는 flush 전에는 실행되지 않는다. flush 는 중첩 defer 까지 비운다",
			function()
				local world = newWorld({ combat = true })
				local log = {}
				world.task.defer(function()
					table.insert(log, "outer")
					world.task.defer(function()
						table.insert(log, "nested")
					end)
				end)
				table.insert(log, "sync")
				t.expect(world.pendingDeferred()).toBe(1)
				t.expect(log).toEqual({ "sync" })
				world.flush()
				t.expect(log).toEqual({ "sync", "outer", "nested" })
				t.expect(world.pendingDeferred()).toBe(0)
			end
		)

		t.test("defer 에 넘긴 인자가 전달되고, task.cancel 로 취소할 수 있다", function()
			local world = newWorld({ combat = true })
			local got = {}
			world.task.defer(function(a, b)
				table.insert(got, a + b)
			end, 2, 3)
			local cancelled = world.task.defer(function()
				table.insert(got, "취소돼야 함")
			end)
			world.task.cancel(cancelled)
			world.flush()
			t.expect(got).toEqual({ 5 })
		end)

		t.test("defer 안의 오류는 world.taskErrors 에 모이고 다음 defer 는 계속 돈다", function()
			local world = newWorld({ combat = true })
			local ran = false
			world.task.defer(function()
				error("일부러")
			end)
			world.task.defer(function()
				ran = true
			end)
			world.flush()
			t.expect(ran).toBe(true)
			t.expect(#world.taskErrors).toBe(1)
		end)

		t.test("world.call(fn, ...) 는 fn 을 부르고 flush 한 뒤 반환값을 돌려준다", function()
			local world = newWorld({ combat = true })
			local log = {}
			local a, b = world.call(function(x)
				world.task.defer(function()
					table.insert(log, "deferred")
				end)
				table.insert(log, "body")
				return x, x * 2
			end, 21)
			t.expect(a).toBe(21)
			t.expect(b).toBe(42)
			t.expect(log).toEqual({ "body", "deferred" })
		end)

		t.test("world.heartbeat 와 world.advance 도 flush 한다", function()
			local world = newWorld({ combat = true })
			local count = 0
			world.task.defer(function()
				count += 1
			end)
			world.heartbeat(0.1)
			t.expect(count).toBe(1)
			world.task.defer(function()
				count += 1
			end)
			world.advance(1)
			t.expect(count).toBe(2)
		end)

		t.test("combat 를 안 켜면 기존대로 defer 는 즉시 실행된다", function()
			local world = newWorld()
			local ran = false
			world.task.defer(function()
				ran = true
			end)
			t.expect(ran).toBe(true)
		end)

		t.test("flush 가 끝나지 않는 defer 루프는 오류로 드러낸다", function()
			local world = newWorld({ combat = true })
			local function again()
				world.task.defer(again)
			end
			world.task.defer(again)
			t.expect(function()
				world.flush()
			end).toThrow()
		end)
	end)

	-- Net.onServerEvent 를 거치는 핸들러를 하나 세운다(진짜 Net: 제한·검증·pcall). 서비스 파일 없이 시험한다.
	local function newEventWorld(handlerFn, validateFn, opts)
		opts = opts or {}
		opts.combat = opts.combat or true
		local world = newWorld(opts)
		local Net = world.load("Shared/Net")
		Net.onServerEvent("Combat.Fire", handlerFn, validateFn)
		return world, Net
	end

	t.describe("world.fireEvent: OnServerEvent 를 기존 Net 경로 그대로 흉내", function()
		t.test(
			"핸들러가 (player, ...인자) 를 받는다. 이름은 Names.Remote 키(CombatFire)도 된다",
			function()
				local seen = {}
				local world = newEventWorld(function(player, ...)
					table.insert(seen, { player, ... })
				end)
				local player = world.addPlayer("P")
				world.fireEvent(player, "Combat.Fire", 1, Vector3.new(0, 0, -1), 5, 9)
				world.fireEvent(player, "CombatFire", 2)
				t.expect(#seen).toBe(2)
				t.expect(seen[1][1] == player).toBe(true)
				t.expect(seen[1][2]).toBe(1)
				t.expect(seen[1][3].Z).toBe(-1)
				t.expect(seen[1][5]).toBe(9)
				t.expect(seen[2][2]).toBe(2)
			end
		)

		t.test("validate 가 false 면 핸들러는 불리지 않는다(Net 의 검증 경로)", function()
			local calls = 0
			local world = newEventWorld(function()
				calls += 1
			end, function(slot)
				return type(slot) == "number"
			end)
			local player = world.addPlayer("P")
			world.fireEvent(player, "Combat.Fire", "문자열")
			t.expect(calls).toBe(0)
			t.expect(world.warned("잘못된 인자")).toBe(true)
			world.fireEvent(player, "Combat.Fire", 3)
			t.expect(calls).toBe(1)
		end)

		t.test(
			"레이트 리밋(Net 의 토큰 버킷): 버스트를 넘긴 호출은 버려지고, 시간이 흐르면 다시 받는다",
			function()
				local calls = 0
				local world = newEventWorld(function()
					calls += 1
				end)
				local burst = world.Config.Net.RateLimitOverrides["Combat.Fire"].Burst
				local player = world.addPlayer("P")
				for _ = 1, burst + 10 do
					world.fireEvent(player, "Combat.Fire", 1)
				end
				t.expect(calls).toBe(burst)
				world.advance(1)
				world.fireEvent(player, "Combat.Fire", 1)
				t.expect(calls).toBe(burst + 1)
			end
		)

		t.test(
			"핸들러 오류는 pcall 로 삼켜져 경고에 남고 fireEvent 는 오류를 던지지 않는다",
			function()
				local world = newEventWorld(function()
					error("핸들러 폭발")
				end)
				world.fireEvent(world.addPlayer("P"), "Combat.Fire", 1)
				t.expect(world.warned("핸들러 오류")).toBe(true)
			end
		)

		t.test("핸들러가 yield 하면(동기 구간 위반) 오류로 드러낸다", function()
			local world
			world = newEventWorld(function()
				world.task.wait(1)
			end)
			t.expect(function()
				world.fireEvent(world.addPlayer("P"), "Combat.Fire", 1)
			end).toThrow()
		end)

		t.test("없는 리모트·RemoteFunction 에 쏘면 오류", function()
			local world = newEventWorld(function() end)
			local player = world.addPlayer("P")
			t.expect(function()
				world.fireEvent(player, "Nope.Nothing")
			end).toThrow()
			world.load("Shared/Net").onServerInvoke("Combat.GetState", function()
				return nil
			end)
			t.expect(function()
				world.fireEvent(player, "Combat.GetState")
			end).toThrow()
		end)

		t.test(
			"핸들러가 defer 한 일은 fireEvent 가 돌아오기 전에(끝에서 flush) 실행되고 동기 부분이 먼저다",
			function()
				local log = {}
				local world
				world = newEventWorld(function()
					world.task.defer(function()
						table.insert(log, "deferred")
					end)
					table.insert(log, "sync")
				end)
				world.fireEvent(world.addPlayer("P"), "Combat.Fire", 1)
				t.expect(log).toEqual({ "sync", "deferred" })
			end
		)

		t.test(
			"Net.fireClient 로 나간 이벤트는 world.firedTo(player, 이름 또는 Names.Remote 키) 로 읽는다",
			function()
				local world, Net = newEventWorld(function() end)
				local a, b = world.addPlayer("A"), world.addPlayer("B")
				Net.fireClient("Combat.Hit", a, { Seq = 1 })
				Net.fireClient("Combat.Hit", b, { Seq = 2 })
				Net.fireClient("Combat.State", a, { Seq = 3 })
				t.expect(#world.firedTo(a, "Combat.Hit")).toBe(1)
				t.expect(world.firedTo(a, "CombatHit")[1].args[1].Seq).toBe(1)
				t.expect(#world.firedTo(a)).toBe(2)
				t.expect(world.firedTo(b, "Combat.Hit")[1].args[1].Seq).toBe(2)
				t.expect(#world.firedTo(b, "Combat.Fx")).toBe(0)
			end
		)
	end)

	t.describe("defineSetter", function()
		t.test(
			"쓰기는 setter 로 가고 props 에는 저장되지 않는다. 읽기는 getter 가 맡는다",
			function()
				local world = newWorld()
				local part = world.newInstance("Part", "P")
				local stored = 0
				local writes = {}
				world.defineGetter(part, "Charge", function()
					return stored
				end)
				world.defineSetter(part, "Charge", function(value)
					table.insert(writes, value)
					stored = math.min(value, 10)
				end)
				part.Charge = 50
				t.expect(stored).toBe(10)
				t.expect(part.Charge).toBe(10)
				t.expect(writes).toEqual({ 50 })
			end
		)
	end)

	t.describe("world.spawnCharacter: 진영 선택 + 캐릭터 + 가짜 SpawnService", function()
		local function spawnWorld(opts)
			opts = opts or {}
			opts.services = { "FactionService", "RelationService" }
			opts.combat = opts.combat or { fakes = { "SpawnService" } }
			local world = ServiceWorld.new(opts)
			t.expect(world.init()).toBeNil()
			return world
		end

		t.test(
			"진영이 정해지고 캐릭터 Attribute·SpawnService 단계·CharacterSpawned 가 맞는다",
			function()
				local world = spawnWorld()
				local player = world.addPlayer("P")
				local spawned = {}
				world.fakes.SpawnService.CharacterSpawned:Connect(function(p, character, faction)
					table.insert(spawned, { p, character, faction })
				end)
				local model, humanoid = world.spawnCharacter(player, "Military", { position = Vector3.new(0, 5, 0) })
				t.expect(world.Faction.getFaction(player)).toBe("Military")
				t.expect(model:GetAttribute("Faction")).toBe("Military")
				t.expect(world.fakes.SpawnService.getPhase(player)).toBe("Alive")
				t.expect(#spawned).toBe(1)
				t.expect(spawned[1][2] == model).toBe(true)
				t.expect(spawned[1][3]).toBe("Military")
				t.expect(player.Character == model).toBe(true)
				t.expect(humanoid.Health).toBe(humanoid.MaxHealth)
			end
		)

		t.test("죽으면 가짜 SpawnService 가 CharacterDied 를 발화하고 단계가 Dead 가 된다", function()
			local world = spawnWorld()
			local player = world.addPlayer("P")
			local died = {}
			world.fakes.SpawnService.CharacterDied:Connect(function(p, character, faction)
				table.insert(died, { p, character, faction })
			end)
			local model, humanoid = world.spawnCharacter(player, "Civilian")
			humanoid:TakeDamage(1000)
			t.expect(#died).toBe(1)
			t.expect(died[1][2] == model).toBe(true)
			t.expect(died[1][3]).toBe("Civilian")
			t.expect(world.fakes.SpawnService.getPhase(player)).toBe("Dead")
		end)

		t.test(
			"다시 부르면 옛 캐릭터를 파괴하고 새로 만든다(진영 선택은 같으면 다시 하지 않는다)",
			function()
				local world = spawnWorld()
				local player = world.addPlayer("P")
				local first = world.spawnCharacter(player, "Military")
				local second = world.spawnCharacter(player, "Military")
				t.expect(first ~= second).toBe(true)
				t.expect(world.isDestroyed(first)).toBe(true)
				t.expect(player.Character == second).toBe(true)
			end
		)

		t.test(
			"진영 선택이 거절되면(상한 등) 오류로 드러낸다. skipSelect 는 선택을 건너뛴다",
			function()
				local world = spawnWorld({
					config = {
						Faction = function(section)
							section.MonsterCap = 1
						end,
					},
				})
				local first, second = world.addPlayer("A"), world.addPlayer("B")
				world.spawnCharacter(first, "Monster")
				t.expect(function()
					world.spawnCharacter(second, "Monster")
				end).toThrow()
				local model = world.spawnCharacter(second, nil, { skipSelect = true })
				t.expect(model:GetAttribute("Faction")).toBeNil()
			end
		)

		t.test(
			"가짜 SpawnService 가 없으면 캐릭터만 만든다(진영 서비스가 없어도 된다)",
			function()
				local world = newWorld({ combat = true })
				local player = world.addPlayer("P")
				local model = world.spawnCharacter(player, "Military")
				t.expect(player.Character == model).toBe(true)
				t.expect(model:GetAttribute("Faction")).toBe("Military")
			end
		)

		t.test(
			"진짜 FactionService·RelationService 와 함께 피아 판정이 돈다(같은 진영 사이 canDamage)",
			function()
				local world = spawnWorld()
				local a, b, c = world.addPlayer("A"), world.addPlayer("B"), world.addPlayer("C")
				world.spawnCharacter(a, "Military")
				world.spawnCharacter(b, "Civilian")
				world.spawnCharacter(c, "Monster")
				t.expect(world.Relation.canDamage(a, b)).toBe(true) -- 인간끼리
				t.expect(world.Relation.canDamage(c, a)).toBe(true) -- 괴수 ↔ 인간
				t.expect(world.Relation.canDamage(a, a)).toBe(false)
			end
		)
	end)
end
