--!nonstrict
-- 7b단계 deck-client 변이 시험(계약 §9.2): 컨트롤러의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   SpawnChoiceController: 앉아도 버튼 보임 · 서버 응답 무시 · 응답 대기 중 중복 요청(pending) · 이미 선택된 줄에도 요청 · 낡은 스냅샷 채택(Seq 검사) ·
--                          처리된 입력에도 B 키 · 창을 닫아도 폴링 계속 · 서버 알림이 와도 현재 선택 유지
--   VehicleController    : 스냅샷 BasePads 통과 삭제 · Deck 통과 삭제 · BasePads 값 형식 검사 삭제
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다(vehicle_client_mutation.spec 과 같은 도우미).
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local CarrierConfig = t.load("shared/Config/Carrier")
	local Strings = t.load("shared/Config/Strings")

	local SPAWN_FILE = "src/client/Controllers/SpawnChoiceController.luau"
	local VEHICLE_FILE = "src/client/Controllers/VehicleController.luau"
	local GUI, OPEN_GUI = "SpawnChoice", "SpawnChoiceOpen"
	local POLL = CarrierConfig.Client.PollSeconds
	local TANK, FIGHTER = Names.Item.Mil_Tank_T1, Names.Item.Mil_Fighter_T1

	local function loadSource(world, file, finds, viewNames)
		local source = fs.readFile(file)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, viewName in viewNames or {} do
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
		local world = ClientWorld.new({ controllers = {}, carrier = true, screen = { 1280, 720 } })
		world.player.UserId = 7
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		return world
	end

	local function failed(checks, build, finds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function(...)
				return build(finds, ...)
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

	local function expectOriginalPasses(checks, build)
		expect(failed(checks, build, nil)).toEqual({})
	end

	----------------------------------------------------------------------
	-- SpawnChoiceController
	----------------------------------------------------------------------
	local SPAWN_VIEWS = { "SpawnChoiceView" }

	local function buildSpawn(finds)
		local world = baseWorld()
		local controller = loadSource(world, SPAWN_FILE, finds, SPAWN_VIEWS)
		world.controllers.SpawnChoiceController = controller
		start(world, controller)
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 11, 0) })
		return world
	end

	local function twoCarriers(world, current, seq)
		return world.choicesSnapshot({
			Seq = seq,
			Current = current,
			Carriers = {
				world.choiceEntry({ Id = "C1", OwnerName = "Kim", IsMine = true }),
				world.choiceEntry({ Id = "C2", OwnerName = "Lee" }),
			},
		})
	end

	local function openSpawn(world)
		world.click(world.get(OPEN_GUI, "OpenButton"))
	end

	local function backdropVisible(world)
		return world.get(GUI, "Backdrop").Visible == true
	end

	local function rowCount(world)
		local count = 0
		for _, child in world.get(GUI, "Scroll"):GetChildren() do
			if string.sub(child.Name, 1, 4) == "Row_" then
				count += 1
			end
		end
		return count
	end

	local SPAWN_CHECKS = {
		{
			"차량 좌석에 앉으면 열기 버튼이 숨는다",
			function(make)
				local world = make()
				local _, seats = world.addVehicleModel(TANK, { position = Vector3.new(0, 10, 0) })
				local shown = world.get(OPEN_GUI, "OpenButton").Visible == true
				world.seatLocal(seats.SeatDriver)
				return shown and world.get(OPEN_GUI, "OpenButton").Visible == false
			end,
		},
		{
			"서버 응답 코드대로 결과 문구가 나온다(성공·거절)",
			function(make)
				local world = make()
				world.setChoicesResponse(twoCarriers(world, nil))
				openSpawn(world)
				world.click(world.get(GUI, "Row_C1.Select"))
				local okText = world.get(GUI, "Message").Text == Strings.SpawnChoice.Results.Ok
				world.setSetChoiceResponse({ false, "NotFound", nil })
				world.click(world.get(GUI, "Row_C2.Select"))
				return okText and world.get(GUI, "Message").Text == Strings.SpawnChoice.Results.NotFound
			end,
		},
		{
			"응답을 기다리는 동안 다시 눌러도 선택 요청은 하나뿐이다",
			function(make)
				local world = make()
				world.setChoicesResponse(twoCarriers(world, nil))
				world.setSetChoiceResponse(function()
					return coroutine.yield(ClientWorld.PENDING)
				end)
				openSpawn(world)
				local button = world.get(GUI, "Row_C1.Select")
				world.click(button)
				world.click(button)
				world.click(world.get(GUI, "Row_C2.Select"))
				return #world.setChoiceCalls() == 1
			end,
		},
		{
			"이미 선택된 줄은 서버에 보내지 않는다",
			function(make)
				local world = make()
				world.setChoicesResponse(twoCarriers(world, "C1"))
				openSpawn(world)
				world.click(world.get(GUI, "Row_C1.Select"))
				-- View 의 비활성 버튼 검사를 거치지 않고 신호를 직접 보내도(컨트롤러의 두 번째 방어선) 요청이 없어야 한다
				world.controllers.SpawnChoiceController.getView().SelectPressed:Fire("C1")
				world.flush()
				return #world.setChoiceCalls() == 0
			end,
		},
		{
			"기지 줄은 nil, 항모 줄은 식별자 문자열 하나를 보낸다",
			function(make)
				local world = make()
				world.setChoicesResponse(twoCarriers(world, "C1"))
				openSpawn(world)
				world.click(world.get(GUI, "Row_Base.Select"))
				local calls = world.setChoiceCalls()
				return #calls == 1 and calls[1].Args.n == 1 and calls[1].Choice == nil
			end,
		},
		{
			"낡은 스냅샷(Seq 가 작음)은 채택하지 않는다",
			function(make)
				local world = make()
				world.setChoicesResponse(twoCarriers(world, "C1", 10))
				openSpawn(world)
				world.setChoicesResponse(world.choicesSnapshot({ Seq = 3, Carriers = {} }))
				world.step(POLL)
				return rowCount(world) == 3
			end,
		},
		{
			"처리된 입력(gameProcessed)의 B 키는 창을 열지 않는다",
			function(make)
				local world = make()
				world.key("B", true)
				return not backdropVisible(world)
			end,
		},
		{
			"창을 닫으면 조회를 멈춘다",
			function(make)
				local world = make()
				openSpawn(world)
				world.click(world.get(GUI, "Close"))
				local count = world.getChoicesCalls()
				world.step(POLL * 3)
				return world.getChoicesCalls() == count
			end,
		},
		{
			"서버 알림(선택한 항모가 사라짐)이 오면 현재 선택이 기지로 돌아간다",
			function(make)
				local world = make()
				world.setChoicesResponse(twoCarriers(world, "C1"))
				openSpawn(world)
				world.click(world.get(GUI, "Close"))
				local before = world.get(OPEN_GUI, "OpenButton").Text
				world.fireChoiceChanged({ Seq = 5, Reason = "CarrierGone" })
				local after = world.get(OPEN_GUI, "OpenButton").Text
				return before ~= after
					and after == string.format(Strings.SpawnChoice.OpenButton, Strings.SpawnChoice.ButtonBase)
			end,
		},
	}

	t.describe("SpawnChoiceController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(SPAWN_CHECKS, buildSpawn)
		end)

		for _, case in
			{
				{
					"앉아도 버튼 보임",
					{ { "Seated = isSeated(s.player),", "Seated = false," } },
					"차량 좌석에 앉으면 열기 버튼이 숨는다",
				},
				{
					"서버 응답 무시",
					{ { "local resolved = resultCode(called, accepted, code)", 'local resolved = "Error"' } },
					"서버 응답 코드대로 결과 문구가 나온다(성공·거절)",
				},
				{
					"pending 삭제(중복 요청)",
					{ { "s.pending = true", "s.pending = false" } },
					"응답을 기다리는 동안 다시 눌러도 선택 요청은 하나뿐이다",
				},
				{
					"이미 선택된 줄에도 요청",
					{ { "allowed = row.CanSelect", "allowed = true" } },
					"이미 선택된 줄은 서버에 보내지 않는다",
				},
				{
					"Seq 검사 삭제",
					{ { "if not SpawnChoiceUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then", "if false then" } },
					"낡은 스냅샷(Seq 가 작음)은 채택하지 않는다",
				},
				{
					"처리된 입력에도 B 키",
					{
						{
							"if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then",
							"if s.destroyed then",
						},
					},
					"처리된 입력(gameProcessed)의 B 키는 창을 열지 않는다",
				},
				{
					"창을 닫아도 폴링 계속",
					{
						{ "while not s.destroyed and s.open and s.pollToken == token do", "while not s.destroyed do" },
						{ "if s.destroyed or not s.open or s.pollToken ~= token then", "if s.destroyed then" },
					},
					"창을 닫으면 조회를 멈춘다",
				},
				{
					"서버 알림이 와도 현재 선택 유지",
					{ { "s.snapshot.Current = nil -- 서버가 기지로 되돌렸다", "" } },
					"서버 알림(선택한 항모가 사라짐)이 오면 현재 선택이 기지로 돌아간다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(SPAWN_CHECKS, buildSpawn, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- VehicleController(7b 추가: 스냅샷 BasePads·Deck 통과)
	----------------------------------------------------------------------
	local VEHICLE_VIEWS = { "VehicleHudView", "VehicleSummonView" }
	local VEHICLE_STRINGS = Strings.Vehicle

	local function buildVehicle(finds)
		local world = baseWorld()
		local Signal = world.loadShared("Util/Signal")
		world.controllers.DataController = {
			getProfile = function()
				return { Unlocked = { [TANK] = true, [FIGHTER] = true } }
			end,
			ProfileChanged = Signal.new(),
		}
		world.loadShared("Data/Vehicles").Info[FIGHTER].Size = "Oversized"
		start(world, loadSource(world, VEHICLE_FILE, finds, VEHICLE_VIEWS))
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 11, 0) })
		return world
	end

	local function fighterStatus(world, snapshot)
		world.setSnapshot(snapshot)
		world.click(world.get("VehicleSummonOpen", "OpenButton"))
		return world.get("VehicleSummon", "Row_" .. FIGHTER .. ".Status").Text
	end

	local VEHICLE_CHECKS = {
		{
			"스냅샷 BasePads 가 통과해 대형 기체 줄이 Oversized 가 된다",
			function(make)
				local world = make()
				local text = fighterStatus(
					world,
					world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "NoPad" }, Deck = "Ready" })
				)
				return text == VEHICLE_STRINGS.StatusOversized
			end,
		},
		{
			"스냅샷 Deck 이 통과해 항공 줄이 '항모가 움직이는 중'이 된다",
			function(make)
				local world = make()
				local text = fighterStatus(world, world.vehicleSnapshot({ Pads = { Air = "NoPad" }, Deck = "Moving" }))
				return text == VEHICLE_STRINGS.StatusDeckMoving
			end,
		},
		{
			"형식이 틀린 BasePads 는 버려서 7a 와 똑같이 판정한다",
			function(make)
				local world = make()
				local snapshot = world.vehicleSnapshot({ Pads = { Air = "Ready" } })
				snapshot.BasePads = { Air = "Weird" }
				return fighterStatus(world, snapshot) == VEHICLE_STRINGS.StatusReady
			end,
		},
	}

	t.describe("VehicleController 변이(7b 추가)", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(VEHICLE_CHECKS, buildVehicle)
		end)

		for _, case in
			{
				{
					"BasePads 통과 삭제",
					{ { "BasePads = cleanBasePads(fields.BasePads),", "" } },
					"스냅샷 BasePads 가 통과해 대형 기체 줄이 Oversized 가 된다",
				},
				{
					"Deck 통과 삭제",
					{ { "Deck = cleanDeck(fields.Deck),", "" } },
					"스냅샷 Deck 이 통과해 항공 줄이 '항모가 움직이는 중'이 된다",
				},
				{
					"BasePads 값 형식 검사 삭제",
					{ { " or BASE_PAD_STATES[status] ~= true then", " then" } },
					"형식이 틀린 BasePads 는 버려서 7a 와 똑같이 판정한다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(VEHICLE_CHECKS, buildVehicle, case[2], case[3])
			end)
		end
	end)
end
