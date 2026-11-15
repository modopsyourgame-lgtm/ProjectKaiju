--!nonstrict
-- 5b단계 detect-flight-client 변이 시험(계약 §9.2): 컨트롤러의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   DetectionController: 인간(괴수가 아님)에게 Highlight 생성 · 낡은 Seq 채택 · Highlight 상한 무시 · 진영이 바뀌어도 Highlight 유지 · Instance 가 아닌 값 방어 삭제
--   FlightController   : 사망 시 비행 제약 유지 · 전환 쿨다운 무시 · 처리된 입력(gameProcessed) 허용 · 항공형이 아닌데 전환 허용 · 진영이 바뀌어도 제약 유지 ·
--                        착륙 때 Humanoid 원래 값 복원 삭제 · 카메라 방향 정렬 삭제 · 착륙 뒤에도 Heartbeat 유지
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다.
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 한 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local FlightConfig = t.load("shared/Config/Monster").Flight

	local DETECTION_FILE = "src/client/Controllers/DetectionController.luau"
	local FLIGHT_FILE = "src/client/Controllers/FlightController.luau"
	local TOGGLE = Names.Remote.MonsterToggleFlight
	local AIR, LAND = Names.Item.Bio_Air_T1, Names.Item.Bio_Land_T1
	local COOLDOWN = FlightConfig.ToggleCooldown + FlightConfig.Client.ToggleCooldownMargin -- 클라이언트 로컬 쿨다운(서버 쿨다운 + 여유)

	-- finds = { { 찾을 문자열, 바꿀 문자열 }, ... } (nil 이면 원본). 컨트롤러 모듈을 돌려준다.
	-- runSource 가 형제 모듈을 찾을 수 있게 View require 경로를 모듈 경로 표로 바꾼다(변이와 무관한 시험 장치)
	local function loadSource(world, file, finds, viewName)
		local source = fs.readFile(file)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		if viewName ~= nil then
			source = Mutate.source(
				source,
				string.format('script.Parent.Parent:WaitForChild("Ui"):WaitForChild("%s")', viewName),
				string.format('{ __path = "Client/Ui/%s" }', viewName)
			)
		end
		return world.runSource(source)
	end

	local function start(world, controller)
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
	end

	local function baseWorld()
		local world = ClientWorld.new({
			controllers = {},
			detectflight = true,
			config = function(config)
				config.DesktopControls.Enabled = false
			end,
			screen = { 1280, 720 },
		})
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		return world
	end

	local function failed(checks, build, finds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function()
				return build(finds)
			end)
			if not ok or result ~= true then
				table.insert(list, check[1])
			end
		end
		return list
	end

	local function expectCaught(checks, build, finds, name)
		local list = failed(checks, build, finds)
		expect(#list).toBeGreaterThan(0)
		expect(table.find(list, name) ~= nil).toBe(true)
	end

	----------------------------------------------------------------------
	-- DetectionController
	----------------------------------------------------------------------
	local function buildDetection(finds)
		local world = baseWorld()
		start(world, loadSource(world, DETECTION_FILE, finds, nil))
		return world
	end

	local function target(world, name, x)
		return world.addTargetModel({ name = name, position = Vector3.new(x or 10, 5, 0) })
	end

	local function entry(id, model)
		return { Id = id, Instance = model, IsVehicle = false }
	end

	local CHECK_HUMAN =
		"인간(괴수가 아님)의 화면에는 Highlight 가 생기지 않는다(괴수일 때는 생긴다)"
	local CHECK_STALE = "낡은 Seq(같거나 작은 번호)의 목록은 버린다"
	local CHECK_LIMIT = "Highlight 는 한도(31개)를 넘지 않는다"
	local CHECK_FACTION = "진영이 괴수가 아니게 되면 Highlight 를 즉시 전부 파괴한다"
	local CHECK_EXTERNAL = "Instance 가 아닌 외부 값은 건너뛰고 오류 없이 나머지를 그린다"

	local detectionChecks = {
		{
			CHECK_HUMAN,
			function(build)
				local world = build()
				world.setFaction("Military")
				world.sendDetection({ entry("P1", target(world, "H1")) })
				if #world.createdInstances("Highlight") ~= 0 then
					return false
				end
				world.setFaction("Monster")
				world.sendDetection({ entry("P1", target(world, "H2")) })
				return #world.liveHighlights() == 1
			end,
		},
		{
			CHECK_STALE,
			function(build)
				local world = build()
				world.setFaction("Monster")
				world.sendDetection({ entry("A", target(world, "A")) }, 5)
				world.sendDetection({ entry("B", target(world, "B")) }, 3)
				world.sendDetection({ entry("B", target(world, "B2")) }, 5)
				local live = world.liveHighlights()
				return #live == 1 and live[1].Adornee.Name == "A"
			end,
		},
		{
			CHECK_LIMIT,
			function(build)
				local world = build()
				world.setFaction("Monster")
				local list = {}
				for index = 1, 40 do
					table.insert(list, entry("P" .. index, target(world, "T" .. index, index * 10)))
				end
				world.sendDetection(list)
				return #world.liveHighlights() == 31 and world.peakLive("Highlight") == 31
			end,
		},
		{
			CHECK_FACTION,
			function(build)
				local world = build()
				world.setFaction("Monster")
				world.sendDetection({ entry("A", target(world, "A")), entry("B", target(world, "B", 20)) })
				if #world.liveHighlights() ~= 2 then
					return false
				end
				world.setFaction("Military")
				return world.liveCount("Highlight") == 0
			end,
		},
		{
			CHECK_EXTERNAL,
			function(build)
				local world = build()
				world.setFaction("Monster")
				world.sendDetection({
					{ Id = "X", Instance = "not an instance", IsVehicle = false },
					entry("OK", target(world, "OK")),
				})
				return world.errors[1] == nil and #world.liveHighlights() == 1
			end,
		},
	}

	t.describe("변이 시험(감지 클라이언트): 원본은 모든 검사를 통과한다", function()
		t.test("원본 DetectionController 는 검사 다섯 개를 모두 통과", function()
			expect(failed(detectionChecks, buildDetection, nil)).toEqual({})
		end)
	end)

	t.describe("변이 시험(감지 클라이언트): 핵심 줄을 망가뜨리면 잡힌다", function()
		t.test("인간에게 Highlight 생성: 괴수 진영 판정을 항상 참으로", function()
			expectCaught(detectionChecks, buildDetection, {
				{
					"enabled = DetectionUiState.enabled(readFaction(player), Names.Faction.Monster),",
					"enabled = true,",
				},
				{
					"local enabled = DetectionUiState.enabled(readFaction(s.player), Names.Faction.Monster)",
					"local enabled = true",
				},
			}, CHECK_HUMAN)
		end)

		t.test("낡은 Seq 채택: 비교를 없앤다", function()
			expectCaught(
				detectionChecks,
				buildDetection,
				{ { "or not DetectionUiState.accept(s.lastSeq, normalized.Seq)", "or false" } },
				CHECK_STALE
			)
		end)

		t.test("Highlight 상한 무시: 가까운 순 개수를 크게 준다", function()
			expectCaught(detectionChecks, buildDetection, { { "DetectionUiState.limit(s.cfg)", "1000" } }, CHECK_LIMIT)
		end)

		t.test("진영이 바뀌어도 Highlight 유지: 즉시 파괴를 없앤다", function()
			expectCaught(
				detectionChecks,
				buildDetection,
				{ { "		s.lastSeq = nil\n		destroyAll(s)\n", "		s.lastSeq = nil\n" } },
				CHECK_FACTION
			)
		end)

		t.test("Instance 가 아닌 외부 값 방어 삭제", function()
			expectCaught(detectionChecks, buildDetection, {
				{ 'Instance = if typeof(instance) == "Instance" then instance else nil,', "Instance = instance," },
			}, CHECK_EXTERNAL)
		end)
	end)

	----------------------------------------------------------------------
	-- FlightController
	----------------------------------------------------------------------
	local function buildFlight(finds)
		local world = baseWorld()
		start(world, loadSource(world, FLIGHT_FILE, finds, "FlightHudView"))
		return world
	end

	local function spawnMonster(world, monsterId)
		world.setFaction("Monster")
		local model = world.addLocalMonster({ monsterId = monsterId or AIR, position = Vector3.new(0, 50, 0) })
		world.setAlive(true)
		return model
	end

	local function takeoff(world, model)
		world.setFlight(model, { flying = true, speed = 100, baseY = 20 })
	end

	local function constraintCount(world)
		return world.liveCount("LinearVelocity") + world.liveCount("AlignOrientation") + world.liveCount("Attachment")
	end

	local function toggles(world)
		return #world.firedServer(TOGGLE)
	end

	local CHECK_DEATH = "사망하면 비행 제약을 파괴한다(살아 있는 동안은 유지)"
	local CHECK_COOLDOWN = "전환 쿨다운 안에는 다시 보내지 않는다(끝나면 보낸다)"
	local CHECK_PROCESSED = "다른 UI 가 처리한 입력(gameProcessed)으로는 전환하지 않는다"
	local CHECK_AIR = "항공형이 아닌 괴수는 전환 요청을 보내지 않는다(항공형은 보낸다)"
	local CHECK_FLIGHT_FACTION = "진영이 괴수가 아니게 되면 비행 제약을 파괴한다"
	local CHECK_RESTORE = "착륙하면 Humanoid 의 PlatformStand·AutoRotate 를 원래 값으로 되돌린다"
	local CHECK_ALIGN = "몸은 카메라가 보는 수평 방향을 향한다"
	local CHECK_HEARTBEAT = "착륙하면 Heartbeat 연결을 바로 끊는다(비행 중에만 하나)"

	local flightChecks = {
		{
			CHECK_DEATH,
			function(build)
				local world = build()
				local model = spawnMonster(world)
				takeoff(world, model)
				if constraintCount(world) ~= 3 then
					return false
				end
				world.killHumanoid(world.localHumanoid())
				if constraintCount(world) ~= 0 then
					return false
				end
				-- 스폰 단계로 죽음을 알리는 경로(Dead)도 같다
				local other = build()
				takeoff(other, spawnMonster(other))
				other.setAlive(false)
				return constraintCount(other) == 0
			end,
		},
		{
			CHECK_COOLDOWN,
			function(build)
				local world = build()
				spawnMonster(world)
				world.key("F")
				world.step(COOLDOWN * 0.5)
				world.key("F")
				if toggles(world) ~= 1 then
					return false
				end
				world.step(COOLDOWN)
				world.key("F")
				return toggles(world) == 2
			end,
		},
		{
			CHECK_PROCESSED,
			function(build)
				local world = build()
				spawnMonster(world)
				world.key("F", true)
				if toggles(world) ~= 0 then
					return false
				end
				world.key("F")
				return toggles(world) == 1
			end,
		},
		{
			CHECK_AIR,
			function(build)
				local land = build()
				spawnMonster(land, LAND)
				land.key("F")
				if toggles(land) ~= 0 then
					return false
				end
				local air = build()
				spawnMonster(air)
				air.key("F")
				return toggles(air) == 1
			end,
		},
		{
			CHECK_FLIGHT_FACTION,
			function(build)
				local world = build()
				takeoff(world, spawnMonster(world))
				world.setFaction("Civilian")
				return constraintCount(world) == 0
			end,
		},
		{
			CHECK_RESTORE,
			function(build)
				local world = build()
				local model = spawnMonster(world)
				takeoff(world, model)
				local humanoid = world.localHumanoid()
				if humanoid.PlatformStand ~= true or humanoid.AutoRotate ~= false then
					return false
				end
				world.setFlight(model, { flying = false })
				return humanoid.PlatformStand == false and humanoid.AutoRotate == true
			end,
		},
		{
			CHECK_ALIGN,
			function(build)
				local world = build()
				takeoff(world, spawnMonster(world))
				world.aimCamera(Vector3.new(1, 0.3, 0))
				world.step(0.1)
				local look = world.liveInstances("AlignOrientation")[1].CFrame.LookVector
				return math.abs(look.X - 1) < 1e-6 and math.abs(look.Z) < 1e-6
			end,
		},
		{
			CHECK_HEARTBEAT,
			function(build)
				local world = build()
				local model = spawnMonster(world)
				if world.heartbeatCount() ~= 0 then
					return false
				end
				takeoff(world, model)
				if world.heartbeatCount() ~= 1 then
					return false
				end
				world.setFlight(model, { flying = false })
				return world.heartbeatCount() == 0
			end,
		},
	}

	t.describe("변이 시험(비행 클라이언트): 원본은 모든 검사를 통과한다", function()
		t.test("원본 FlightController 는 검사 여덟 개를 모두 통과", function()
			expect(failed(flightChecks, buildFlight, nil)).toEqual({})
		end)
	end)

	t.describe("변이 시험(비행 클라이언트): 핵심 줄을 망가뜨리면 잡힌다", function()
		t.test("사망 시 제약 유지: 생존 판정을 항상 참으로", function()
			expectCaught(flightChecks, buildFlight, {
				{
					"if Flight.shouldBeFlying(flag, isAlive(s.player), hasBody) and",
					"if Flight.shouldBeFlying(flag, true, hasBody) and",
				},
				{
					"Flight.shouldBeFlying(character:GetAttribute(Names.Attr.MonsterFlying), isAlive(s.player), true)",
					"Flight.shouldBeFlying(character:GetAttribute(Names.Attr.MonsterFlying), true, true)",
				},
			}, CHECK_DEATH)
		end)

		t.test("전환 쿨다운 무시: 전송 직전 검사를 없앤다", function()
			expectCaught(flightChecks, buildFlight, {
				{ "if not computeViewModel(s, now).ToggleEnabled then", "if false then" },
			}, CHECK_COOLDOWN)
		end)

		t.test("처리된 입력(gameProcessed) 허용", function()
			expectCaught(
				flightChecks,
				buildFlight,
				{ { "if gameProcessed or textBoxFocused() then", "if textBoxFocused() then" } },
				CHECK_PROCESSED
			)
		end)

		t.test(
			"항공형이 아닌 괴수도 전환 허용: 서식지 판정을 항상 참으로(입력·HUD 양쪽)",
			function()
				expectCaught(
					flightChecks,
					buildFlight,
					{ { "CanFly = canFly(character),", "CanFly = true," } },
					CHECK_AIR
				)
			end
		)

		t.test("진영이 바뀌어도 제약 유지: 괴수 진영 판정 삭제", function()
			expectCaught(flightChecks, buildFlight, {
				{
					"local hasBody = isMonsterFaction(s.player) and monsterBody(s.player) ~= nil",
					"local hasBody = monsterBody(s.player) ~= nil",
				},
			}, CHECK_FLIGHT_FACTION)
		end)

		t.test("착륙 때 Humanoid 원래 값 복원 삭제", function()
			expectCaught(flightChecks, buildFlight, {
				{ "rig.Humanoid.PlatformStand = rig.SavedPlatformStand", "local _ = rig.SavedPlatformStand" },
			}, CHECK_RESTORE)
		end)

		t.test("카메라 방향 정렬 삭제", function()
			expectCaught(flightChecks, buildFlight, {
				{ "rig.Align.CFrame = alignFrame(direction)", "local _ = alignFrame(direction)" },
			}, CHECK_ALIGN)
		end)

		t.test("착륙 뒤에도 Heartbeat 유지: 정리에서 연결 끊기를 없앤다", function()
			expectCaught(
				flightChecks,
				buildFlight,
				{ { "	s.touchDescend = false\n	stopTicking(s)\nend", "	s.touchDescend = false\nend" } },
				CHECK_HEARTBEAT
			)
		end)
	end)
end
