--!nonstrict
-- 5b 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 DetectionService·FlightService 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, monster_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--   감지  1 수신자 거르기(괴수 진영만)를 지운다          → 인간에게도 감지 목록이 간다
--         2 유지 시간을 0 으로 만든다                    → 범위를 벗어나자마자 사라진다
--         3 차량 해석(Tag.Vehicle)을 지운다              → 차량 탑승자가 차량 전체로 합쳐지지 않는다
--         4 감지 배율(Attr.DetectionScale) 읽기를 지운다 → 반사판 차량도 배율이 없다
--         5 살아 있는 괴수 몸 확인을 지운다              → 죽은 괴수도 계속 감지한다
--         6 개별 전송의 진영 재확인을 지운다             → 인간 진영 플레이어에게도 즉시 전송이 간다
--   비행  7 항공 서식지 검사를 지운다                    → 육지형도 이륙한다
--         8 속도 점검 결과(강제 착륙)를 무시한다         → 속도를 넘겨도 계속 난다
--         9 고도 점검 결과를 무시한다                    → 고도 한도를 넘겨도 계속 난다
--        10 전환 시각 기록(쿨다운)을 지운다              → 연속 전환이 모두 받아들여진다
--        11 사망 정리를 지운다                           → 죽어도 비행 상태가 남는다
--        12 진영 전환 정리를 지운다                      → 진영을 바꿔도 비행 상태가 남는다
--        13 강제 착륙 잠금을 지운다                       → 강제 착륙 직후 다시 이륙한다
--        14 위치 되돌림을 지운다                          → 강제 착륙해도 제자리가 그대로다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SOURCE = {
		DetectionService = "src/server/Services/DetectionService.luau",
		FlightService = "src/server/Services/FlightService.luau",
	}
	local RANGE = 100
	local HEIGHT = 20
	local START = Vector3.new(0, 60, 0)

	-- edits = { { 찾을 문자열, 바꿀 문자열 }, ... } 를 serviceName 의 소스에 적용한다(없으면 원본)
	local function newWorld(serviceName, edits)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "MonsterService", "DetectionService", "FlightService" },
			detectflight = true,
			overrides = function(w)
				if edits == nil then
					return {}
				end
				local source = t.readFile(SOURCE[serviceName])
				for _, edit in edits do
					source = Mutate.source(source, edit[1], edit[2])
				end
				return { [serviceName] = w.runSource(source, w.servicesFolder) }
			end,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Detection = world.Services.DetectionService
		world.Flight = world.Services.FlightService
		world.cfg = world.Config.Monster.Flight
		return world
	end

	local function at(x)
		return Vector3.new(x, HEIGHT, 0)
	end

	local function addDetector(world, name)
		local player = world.addPlayer(name or "A")
		local model = world.spawnMonster(player, { monsterId = "Bio_Land_T1", position = at(0) })
		world.setDetectionRange(model, RANGE)
		return player, model
	end

	local function addHuman(world, x, userId)
		local player = world.addPlayer("H" .. userId, userId)
		local model = world.addHuman(player, { faction = "Military", position = at(x) })
		return player, model
	end

	local function takeOff(world, monsterId)
		local player = world.addPlayer("M")
		local model = world.spawnMonster(player, { monsterId = monsterId or "Bio_Air_T1", position = START })
		world.toggleFlight(player)
		return player, model
	end

	-- 속도 한도를 크게 넘는 점검을 ViolationTicks 번 만든다
	local function violateSpeed(world, model)
		for index = 1, world.cfg.ViolationTicks do
			world.moveCharacter(model, START + Vector3.new(100000 * index, 0, 0))
			world.step(world.cfg.CheckInterval)
		end
	end

	local SCENARIOS = {
		humanReceives = {
			expected = 0,
			run = function(world)
				addDetector(world)
				local soldier = addHuman(world, 40, 1001)
				world.step(0.25)
				return #world.firedTo(soldier, "DetectionState")
			end,
		},
		linger = {
			expected = true,
			run = function(world)
				addDetector(world)
				local _, model = addHuman(world, 50, 1001)
				world.step(0.25)
				world.moveCharacter(model, at(900))
				world.step(1)
				return world.Detection.isDetected(model)
			end,
		},
		vehicle = {
			expected = true,
			run = function(world)
				addDetector(world)
				local vehicle, seats = world.addVehicle({ position = at(40) })
				local rider = addHuman(world, 40, 1001)
				world.seat(rider, seats[1])
				world.step(0.25)
				return world.Detection.isDetected(vehicle)
			end,
		},
		scale = {
			expected = false,
			run = function(world)
				addDetector(world)
				local vehicle, seats = world.addVehicle({ position = at(60), scale = 0.5 })
				local rider = addHuman(world, 60, 1001)
				world.seat(rider, seats[1])
				world.step(0.25)
				return world.Detection.isDetected(vehicle)
			end,
		},
		liveBody = {
			expected = 0,
			run = function(world)
				local _, model = addDetector(world)
				addHuman(world, 40, 1001)
				world.setHealth(model, 0)
				world.flush()
				world.step(0.25)
				return #world.Detection.getDetected()
			end,
		},
		spawnedWrongFaction = {
			expected = 0,
			run = function(world)
				addDetector(world)
				local human, model = addHuman(world, 40, 1001)
				world.clearFired()
				world.fakes.SpawnService.spawned(human, model, "Monster") -- 인자의 진영이 틀려도 서버는 실제 진영을 다시 확인한다
				world.flush()
				return #world.firedTo(human, "DetectionState")
			end,
		},
		canFly = {
			expected = "nil",
			run = function(world)
				local _, model = takeOff(world, "Bio_Land_T1")
				return tostring(model:GetAttribute("MonsterFlying"))
			end,
		},
		speed = {
			expected = false,
			run = function(world)
				local _, model = takeOff(world)
				violateSpeed(world, model)
				return model:GetAttribute("MonsterFlying")
			end,
		},
		altitude = {
			expected = false,
			run = function(world)
				local _, model = takeOff(world)
				world.moveCharacter(model, Vector3.new(0, 5000, 0))
				world.step(world.cfg.CheckInterval)
				return model:GetAttribute("MonsterFlying")
			end,
		},
		cooldown = {
			expected = true,
			run = function(world)
				local player, model = takeOff(world)
				world.toggleFlight(player) -- 같은 시각의 두 번째 전환: 쿨다운에 걸려야 한다
				return model:GetAttribute("MonsterFlying")
			end,
		},
		deathCleanup = {
			expected = false,
			run = function(world)
				local player, model = takeOff(world)
				world.setHealth(model, 0)
				world.flush()
				return world.Flight.isFlying(player)
			end,
		},
		factionCleanup = {
			expected = false,
			run = function(world)
				local player = takeOff(world)
				world.select(player, "Military")
				return world.Flight.isFlying(player)
			end,
		},
		lock = {
			expected = false,
			run = function(world)
				local player, model = takeOff(world)
				violateSpeed(world, model)
				world.step(world.cfg.ToggleCooldown)
				world.toggleFlight(player)
				return world.Flight.isFlying(player)
			end,
		},
		returnTo = {
			expected = true,
			run = function(world)
				local _, model = takeOff(world)
				world.clearRootWrites(model)
				violateSpeed(world, model)
				return #world.rootWrites(model, "CFrame") > 0
			end,
		},
	}

	-- { 이름, 서비스, 시나리오, 편집 목록 }
	local MUTANTS = {
		{
			"수신자 거르기(괴수 진영만) 삭제",
			"DetectionService",
			"humanReceives",
			{ { "return Detection.recipients(entries, FACTION_MONSTER)", "return players" } },
		},
		{
			"유지 시간 0",
			"DetectionService",
			"linger",
			{
				{
					"Detection.step(Config.Detection, state, now, sources, subjects)",
					"Detection.step({ Linger = 0, ScaleMin = Config.Detection.ScaleMin, ScaleMax = Config.Detection.ScaleMax }, state, now, sources, subjects)",
				},
			},
		},
		{
			"차량 해석 삭제",
			"DetectionService",
			"vehicle",
			{ { "Tagged = CollectionService:HasTag(current, Names.Tag.Vehicle)", "Tagged = false" } },
		},
		{
			"감지 배율 읽기 삭제",
			"DetectionService",
			"scale",
			{ { "Scale = instance:GetAttribute(Names.Attr.DetectionScale),", "Scale = nil," } },
		},
		{
			"살아 있는 괴수 몸 확인 삭제",
			"DetectionService",
			"liveBody",
			{ { "if monsterService ~= nil and monsterService.getMonsterId(player) ~= nil then", "if true then" } },
		},
		{
			"개별 전송의 진영 재확인 삭제",
			"DetectionService",
			"spawnedWrongFaction",
			{ { "local recipients = monsterRecipients(candidates)", "local recipients = candidates" } },
		},
		{
			"항공 서식지 검사 삭제",
			"FlightService",
			"canFly",
			{ { "canFly = info ~= nil and info.CanFly == true", "canFly = true" } },
		},
		{
			"속도 점검 결과 무시",
			"FlightService",
			"speed",
			{ { "if verdict.ForceLand then", 'if verdict.ForceLand and verdict.Reason ~= "Speed" then' } },
		},
		{
			"고도 점검 결과 무시",
			"FlightService",
			"altitude",
			{ { "if verdict.ForceLand then", 'if verdict.ForceLand and verdict.Reason ~= "Altitude" then' } },
		},
		{
			"전환 시각(쿨다운) 기록 삭제",
			"FlightService",
			"cooldown",
			{
				{
					"record.Flight = nextState\n\t\trecord.BaseY = baseY",
					"record.Flight = { Flying = true }\n\t\trecord.BaseY = baseY",
				},
				{
					"record.Flight = nextState\n\t\trecord.Check = nil",
					"record.Flight = { Flying = false }\n\t\trecord.Check = nil",
				},
			},
		},
		{
			"사망 정리 삭제",
			"FlightService",
			"deathCleanup",
			{ { "\tstopFlying(player, record, REASON_DIED, character, true)\nend", "end" } },
		},
		{
			"진영 전환 정리 삭제",
			"FlightService",
			"factionCleanup",
			{ { "\tstopFlying(player, record, why, player.Character, true)\nend", "end" } },
		},
		{
			"강제 착륙 잠금 삭제",
			"FlightService",
			"lock",
			{
				{
					"record.Flight = Flight.forceLand(Config.Monster.Flight, record.Flight, now)",
					"record.Flight = Flight.newState()",
				},
			},
		},
		{
			"위치 되돌림 삭제",
			"FlightService",
			"returnTo",
			{ { "root.CFrame = target * root.CFrame.Rotation", "local _unused = target" } },
		},
	}

	t.describe("원본은 시나리오의 기대값을 만족한다", function()
		for name, scenario in SCENARIOS do
			t.test(name, function()
				local world = newWorld("FlightService", nil)
				expect(scenario.run(world)).toBe(scenario.expected)
			end)
		end
	end)

	t.describe(
		"망가뜨린 서비스는 시나리오에서 원본과 다르게 동작한다(스펙이 잡는다)",
		function()
			for _, mutant in MUTANTS do
				local name, serviceName, scenarioName, edits = mutant[1], mutant[2], mutant[3], mutant[4]
				t.test(name, function()
					local scenario = SCENARIOS[scenarioName]
					local mutated = scenario.run(newWorld(serviceName, edits))
					expect(mutated ~= scenario.expected).toBe(true)
				end)
			end
		end
	)
end
