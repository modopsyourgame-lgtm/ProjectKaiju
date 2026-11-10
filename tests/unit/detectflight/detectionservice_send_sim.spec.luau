--!nonstrict
-- DetectionService 전송 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.5(전송·새 괴수 즉시 전송), §6(Detection.State 프로토콜), 결정 D-121.
-- 사양: "접속 중인 모든 괴수 화면에 보인다. 인간 화면에는 보이지 않는다." → 수신자는 괴수 진영 전원, 인간에게는 어떤 경로로도 가지 않는다.
-- 전송 규약: 전체 목록·변경 시 SendInterval 이상 간격·변화 없어도 대상이 있으면 ResendInterval·Seq 서버 전역 단조·새 괴수에게 즉시·수신자 0 명이면 기록하지 않는다.
-- 감지 계산은 detectionservice_sim.spec.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local REMOTE = "DetectionState"
	local RANGE = 100
	local HEIGHT = 20

	local function newWorld(config)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "MonsterService", "DetectionService" },
			detectflight = true,
			config = config,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Detection = world.Services.DetectionService
		return world
	end

	local function at(x)
		return Vector3.new(x, HEIGHT, 0)
	end

	local function addMonster(world, name, x)
		local player = world.addPlayer(name)
		local model = world.spawnMonster(player, { monsterId = "Bio_Land_T1", position = at(x or 0) })
		world.setDetectionRange(model, RANGE)
		return player, model
	end

	local function addHuman(world, name, x, faction, userId)
		local player = world.addPlayer(name, userId)
		local model = world.addHuman(player, { faction = faction, position = at(x) })
		return player, model
	end

	local function sends(world)
		return world.fired(REMOTE)
	end

	local function ids(send)
		local out = {}
		for _, target in send.Payload.Targets do
			table.insert(out, target.Id)
		end
		return out
	end

	t.describe("수신자 = 괴수 진영 전원, 인간에게는 가지 않는다", function()
		t.test(
			"괴수 둘 + 군인 + 민간인: 수신자는 괴수 둘뿐이다(보낸 순간의 진영도 모두 Monster)",
			function()
				local world = newWorld()
				local monsterA = addMonster(world, "A")
				local monsterB = addMonster(world, "B", 10)
				local soldier = addHuman(world, "S", 40, "Military", 1001)
				local civilian = addHuman(world, "C", 50, "Civilian", 1002)
				world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
				world.step(0.25)
				local all = sends(world)
				expect(#all).toBe(1)
				expect(#all[1].Recipients).toBe(2)
				expect(table.find(all[1].Recipients, monsterA) ~= nil).toBe(true)
				expect(table.find(all[1].Recipients, monsterB) ~= nil).toBe(true)
				expect(table.find(all[1].Recipients, soldier)).toBeNil()
				expect(table.find(all[1].Recipients, civilian)).toBeNil()
				expect(all[1].FactionSet).toEqual({ Monster = 2 })
				expect(#world.firedTo(soldier, REMOTE)).toBe(0)
				expect(#world.firedTo(civilian, REMOTE)).toBe(0)
			end
		)

		t.test(
			"전송 직전에 진영이 바뀐 사람은 받지 않는다(Changed 핸들러가 괴수를 인간으로 바꾼다)",
			function()
				local world = newWorld()
				addMonster(world, "A")
				local switcher = addMonster(world, "B", 10)
				addHuman(world, "H", 40, "Military", 1001)
				world.Detection.Changed:Connect(function()
					expect(world.select(switcher, "Civilian")).toBe(true) -- 틱 안: 감지 집합이 바뀐 뒤, 전송 직전
				end)
				world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
				world.step(0.25)
				local all = sends(world)
				expect(#all).toBe(1)
				expect(#all[1].Recipients).toBe(1)
				expect(all[1].FactionSet).toEqual({ Monster = 1 })
				expect(table.find(all[1].Recipients, switcher)).toBeNil()
			end
		)

		t.test("진영을 고르지 않은 사람에게도 가지 않는다", function()
			local world = newWorld()
			addMonster(world, "A")
			local nobody = world.addPlayer("N")
			addHuman(world, "H", 40, "Military", 1001)
			world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
			world.step(0.25)
			expect(#world.firedTo(nobody, REMOTE)).toBe(0)
			expect(#sends(world)[1].Recipients).toBe(1)
		end)
	end)

	t.describe("페이로드와 전송 시점", function()
		t.test(
			"{ Seq, Targets = { { Id, Instance, IsVehicle } } } 전체 목록(Active 순서 = Id 사전순)",
			function()
				local world = newWorld()
				addMonster(world, "A")
				local _, model2 = addHuman(world, "H2", 20, "Military", 1002)
				local _, model1 = addHuman(world, "H1", 10, "Civilian", 1001)
				local vehicle, seats = world.addVehicle({ position = at(30) })
				local rider = addHuman(world, "R", 30, "Military", 1003)
				world.seat(rider, seats[1])
				world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
				world.step(0.25)
				local payload = sends(world)[1].Payload
				expect(payload.Seq).toBeGreaterThan(0)
				expect(#payload.Targets).toBe(3)
				local byId = {}
				for _, target in payload.Targets do
					byId[target.Id] = target
				end
				expect(byId.P1001.Instance == model1 and byId.P1001.IsVehicle == false).toBe(true)
				expect(byId.P1002.Instance == model2).toBe(true)
				local vehicleEntry
				for _, target in payload.Targets do
					if target.IsVehicle then
						vehicleEntry = target
					end
				end
				expect(vehicleEntry.Instance == vehicle).toBe(true)
				local sorted = ids(sends(world)[1])
				local copy = table.clone(sorted)
				table.sort(copy)
				expect(sorted).toEqual(copy)
			end
		)

		t.test(
			"변경이 없으면 ResendInterval(2초)이 지나야 같은 목록을 다시 보낸다. Seq 는 늘어난다",
			function()
				local world = newWorld()
				addMonster(world, "A")
				addHuman(world, "H", 40, "Military", 1001)
				world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
				world.step(0.25)
				expect(#sends(world)).toBe(1)
				world.step(world.Config.Detection.ResendInterval - 0.25)
				expect(#sends(world)).toBe(1)
				world.step(0.25) -- 마지막 전송 뒤 정확히 ResendInterval
				expect(#sends(world)).toBe(2)
				expect(sends(world)[2].Payload.Seq).toBe(sends(world)[1].Payload.Seq + 1)
				expect(ids(sends(world)[2])).toEqual(ids(sends(world)[1]))
				local counters = world.Detection.getCounters()
				expect(counters.Resends).toBe(1)
			end
		)

		t.test("대상이 없으면 아무것도 보내지 않는다", function()
			local world = newWorld()
			addMonster(world, "A")
			addHuman(world, "Far", 900, "Military", 1001)
			world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
			local before = world.Detection.getCounters()
			world.step(5)
			expect(#sends(world)).toBe(0)
			local after = world.Detection.getCounters()
			expect(after.Sends).toBe(before.Sends)
			expect(after.Resends).toBe(0)
		end)

		t.test(
			"변경은 SendInterval 이상 간격으로 모아서 보낸다(그 사이의 변경은 한 번에)",
			function()
				local world = newWorld({
					Detection = function(section)
						section.SendInterval = 1
					end,
				})
				addMonster(world, "A")
				addHuman(world, "H1", 10, "Military", 1001)
				world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
				world.step(0.25)
				expect(#sends(world)).toBe(1) -- 처음은 바로
				addHuman(world, "H2", 20, "Military", 1002) -- 0.25 초 뒤 변경: 간격 안
				world.step(0.25) -- 경과 0.25
				expect(#sends(world)).toBe(1)
				addHuman(world, "H3", 30, "Military", 1003)
				world.step(0.25) -- 경과 0.5
				expect(#sends(world)).toBe(1)
				world.step(0.25) -- 경과 0.75
				expect(#sends(world)).toBe(1)
				world.step(0.25) -- 경과 1.0 = SendInterval
				expect(#sends(world)).toBe(2)
				expect(ids(sends(world)[2])).toEqual({ "P1001", "P1002", "P1003" })
			end
		)

		t.test(
			"제거도 변경으로 보내서 클라이언트가 Highlight 를 지우게 한다(빈 목록 포함)",
			function()
				local world = newWorld()
				addMonster(world, "A")
				local _, model = addHuman(world, "H", 40, "Military", 1001)
				world.step(0.25)
				world.moveCharacter(model, at(900))
				world.step(world.Config.Detection.Linger)
				expect(world.Detection.isDetected(model)).toBe(false)
				local all = sends(world)
				expect(#all[#all].Payload.Targets).toBe(0)
			end
		)

		t.test(
			"Seq 는 보낸 순서대로 하나씩 늘어난다(변경·재전송·새 괴수 즉시 전송 모두 같은 번호표)",
			function()
				local world = newWorld()
				addMonster(world, "A")
				addHuman(world, "H", 40, "Military", 1001)
				world.step(0.25)
				local newcomer = world.addPlayer("New")
				expect(world.select(newcomer, "Monster")).toBe(true) -- 즉시 한 번
				world.step(world.Config.Detection.ResendInterval) -- 재전송
				local seqs = {}
				for _, send in sends(world) do
					table.insert(seqs, send.Payload.Seq)
				end
				for index = 2, #seqs do
					expect(seqs[index]).toBe(seqs[index - 1] + 1)
				end
				expect(#seqs).toBeGreaterThanOrEqual(3)
			end
		)
	end)

	t.describe("새 괴수에게는 즉시 한 번", function()
		t.test("진영을 괴수로 바꾸면 그 플레이어에게만 현재 전체가 바로 간다", function()
			local world = newWorld()
			local oldMonster = addMonster(world, "A")
			addHuman(world, "H", 40, "Military", 1001)
			world.step(0.25)
			world.clearFired()
			local newcomer = world.addPlayer("New")
			expect(world.select(newcomer, "Monster")).toBe(true)
			local all = sends(world)
			expect(#all).toBe(1) -- 시간이 흐르지 않았다
			expect(all[1].Recipients).toEqual({ newcomer })
			expect(ids(all[1])).toEqual({ "P1001" })
			expect(#world.firedTo(oldMonster, REMOTE)).toBe(0)
		end)

		t.test(
			"괴수로 스폰한(CharacterSpawned) 사람에게도 즉시. 인간으로 스폰한 사람에게는 가지 않는다",
			function()
				local world = newWorld()
				addMonster(world, "A")
				addHuman(world, "H", 40, "Military", 1001)
				world.step(0.25)
				world.clearFired()
				local respawning = world.addPlayer("R")
				expect(world.select(respawning, "Monster")).toBe(true)
				world.clearFired()
				world.fakes.SpawnService.spawned(
					respawning,
					world.addMonster(respawning, { monsterId = "Bio_Land_T1" }),
					"Monster"
				)
				expect(#world.firedTo(respawning, REMOTE)).toBe(1)
				world.clearFired()
				local human = addHuman(world, "H2", 60, "Civilian", 1002)
				expect(#world.firedTo(human, REMOTE)).toBe(0)
				expect(#sends(world)).toBe(0)
			end
		)

		t.test("대상이 없어도 새 괴수에게 현재 상태(빈 목록)를 한 번 보낸다", function()
			local world = newWorld()
			local newcomer = world.addPlayer("New")
			expect(world.select(newcomer, "Monster")).toBe(true)
			local all = sends(world)
			expect(#all).toBe(1)
			expect(#all[1].Payload.Targets).toBe(0)
		end)

		t.test(
			"진영을 괴수에서 인간으로 바꾸는 사람·나가는 사람에게는 보내지 않는다",
			function()
				local world = newWorld()
				local monster = addMonster(world, "A")
				world.step(0.25)
				world.clearFired()
				expect(world.select(monster, "Military")).toBe(true)
				expect(#sends(world)).toBe(0)
				world.removePlayer(monster)
				expect(#sends(world)).toBe(0)
			end
		)
	end)

	t.describe("수신자가 0 명이면 보내지 않고 보냈다고 기록하지 않는다", function()
		t.test(
			"괴수가 모두 사라진 동안의 재전송 시점은 건너뛰고, 새 괴수가 오면 즉시 + 다음 틱에 밀린 재전송",
			function()
				local world = newWorld()
				local monster = addMonster(world, "A")
				addHuman(world, "H", 40, "Military", 1001)
				world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
				world.step(0.25) -- 전송 1
				world.removePlayer(monster)
				world.step(2) -- 남은 대상(유지 시간 3초 안) 재전송 시점이 지났지만 받을 괴수가 없다
				expect(#sends(world)).toBe(1)
				local newcomer = world.addPlayer("New")
				expect(world.select(newcomer, "Monster")).toBe(true)
				expect(#sends(world)).toBe(2) -- 즉시 전송
				world.step(0.25)
				-- 건너뛴 재전송을 기록하지 않았으므로 아직 밀려 있다 → 이번 틱에 바로 나간다
				expect(#sends(world)).toBe(3)
				expect(sends(world)[3].Recipients).toEqual({ newcomer })
			end
		)
	end)

	t.describe("준비", function()
		t.test("Init 에서 Detection.State 이벤트를 미리 만든다(클라이언트가 WaitForChild)", function()
			local world = newWorld()
			expect(world.remote(world.load("Shared/Names").Remote.DetectionState) ~= nil).toBe(true)
		end)

		t.test("Init 을 다시 불러도 같은 전송이 두 번 나가지 않는다", function()
			local world = newWorld()
			world.Services.DetectionService.Init(world.ctx)
			addMonster(world, "A")
			addHuman(world, "H", 40, "Military", 1001)
			world.clearFired() -- 괴수 합류로 나간 즉시 전송은 이 시험의 관심사가 아니다
			world.step(0.25)
			expect(#sends(world)).toBe(1)
			local newcomer = world.addPlayer("New")
			world.clearFired()
			expect(world.select(newcomer, "Monster")).toBe(true)
			expect(#sends(world)).toBe(1)
		end)

		t.test("DataService 없이도(SpawnService 가 없어도) 서비스는 동작한다", function()
			local world = ServiceWorld.new({
				services = { "FactionService", "RelationService", "MonsterService", "DetectionService" },
				detectflight = { fakes = { "ShopService", "PointsService", "MapService" } },
			})
			expect(world.init()).toBeNil()
			expect(world.Services.SpawnService).toBeNil()
		end)
	end)
end
