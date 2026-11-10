--!nonstrict
-- 10a단계 farm-client 변이 시험(계약 §9): FarmController 의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   토스트 형식 검증 삭제 · 만료 삭제 · MaxVisible 상한 삭제 · Heartbeat 상시 연결 · 스냅샷 형식 검증 삭제 · Seq 검증 삭제 · 열기 버튼(민간인·살아 있음) 확인 삭제 · G 키의 처리된 입력·글자 입력 확인 삭제 ·
--   진영 변경 시 창 닫기 삭제 · 열자마자 조회 삭제 · 주기 조회 삭제 · 닫을 때 스냅샷 비우기 삭제 · 해금 표 전달 삭제 · 누를 수 없는 줄 확인 삭제 · 중복 클릭 방지 삭제 · 통신 오류 → Error 삭제 · 소환 뒤 재조회 삭제
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다(base_client_mutation.spec 과 같은 도우미).
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Farm = t.load("shared/Config/Farm")

	local FILE = "src/client/Controllers/FarmController.luau"
	local GUI, OPEN_GUI = "FarmGarage", "FarmGarageOpen"
	local CAR1, CAR2 = Names.Item.Civ_Vehicle_1, Names.Item.Civ_Vehicle_2
	local TOAST_SECONDS = Farm.Client.ToastSeconds
	local MAX_VISIBLE = Farm.Client.MaxVisible
	local POLL = Farm.Client.SnapshotPollSeconds
	local GET_STATE, SUMMON = Names.Remote.FarmGetState, Names.Remote.VehicleSummon

	local function loadSource(world, finds)
		local source = fs.readFile(FILE)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, name in { "FarmToastView", "FarmGarageView" } do
			source = Mutate.source(
				source,
				'script.Parent.Parent:WaitForChild("Ui"):WaitForChild("' .. name .. '")',
				'{ __path = "Client/Ui/' .. name .. '" }'
			)
		end
		return world.runSource(source)
	end

	-- 변이를 넣은 컨트롤러가 든 세계. 부팅 순서는 부트스트랩과 같다(Init 그 자리, Start 별도 스레드).
	local function build(finds, faction)
		local world = ClientWorld.new({ controllers = {}, farm = true, screen = { 1280, 720 } })
		world.player.UserId = 7
		local controller = loadSource(world, finds)
		world.controllers.FarmController = controller
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
		world.flush()
		if faction ~= false then
			world.addLocalHuman({ faction = faction or "Civilian" })
		end
		return world
	end

	local function toastCount(world)
		return world.controllers.FarmController.getState().ToastCount
	end

	local function open(world)
		world.click(world.get(OPEN_GUI, "OpenButton"))
	end

	local function backdropOpen(world)
		return world.get(GUI, "Backdrop").Visible
	end

	local function status(world, vehicleId)
		return world.get(GUI, "Row_" .. vehicleId .. ".Status").Text
	end

	local function message(world)
		return world.get(GUI, "Message").Text
	end

	local function failed(checks, finds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function(faction)
				return build(finds, faction)
			end)
			if not ok or result ~= true then
				table.insert(list, check[1])
			end
		end
		return list
	end

	local CHECKS = {
		{
			"형식이 틀린 Farm.Result 는 무시한다(토스트도 Heartbeat 도 없다)",
			function(make)
				local world = make()
				for _, payload in { { Kind = "Nope" }, { Kind = "Weapon" }, { Kind = "Rejected" }, "문자열" } do
					pcall(world.fireFarmResult, payload)
				end
				return toastCount(world) == 0 and world.heartbeatCount() == 0
			end,
		},
		{
			"시간이 지나 만료된 토스트는 목록에서 사라진다",
			function(make)
				local world = make()
				world.fireFarmResult(world.farmResultPayload({ Kind = "Weapon", ItemId = "Wpn_Pistol_T1" }))
				world.stepClient(TOAST_SECONDS + 1)
				return toastCount(world) == 0
			end,
		},
		{
			"동시에 갖는 토스트는 MaxVisible 개까지다",
			function(make)
				local world = make()
				for _ = 1, MAX_VISIBLE + 2 do
					world.fireFarmResult(world.farmResultPayload({ Kind = "Empty" }))
				end
				return toastCount(world) == MAX_VISIBLE
			end,
		},
		{
			"Heartbeat 연결은 토스트·창이 있는 동안만 있고 없으면 끊긴다",
			function(make)
				local world = make()
				local idle = world.heartbeatCount()
				world.fireFarmResult(world.farmResultPayload({ Kind = "Empty" }))
				local active = world.heartbeatCount()
				world.stepClient(TOAST_SECONDS + 1)
				open(world)
				local opened = world.heartbeatCount()
				world.click(world.get(GUI, "Close"))
				return idle == 0 and active == 1 and world.heartbeatCount() == 0 and opened == 1
			end,
		},
		{
			"형식이 틀린 스냅샷은 채택하지 않는다",
			function(make)
				local world = make()
				world.setFarmSnapshot(world.farmSnapshot({ Seq = 5 }))
				open(world)
				world.setFarmSnapshot({ Seq = 12, CooldownEndsAt = 0, Vehicles = {}, Mods = {}, CurrentVehicleId = 5 })
				world.step(POLL + 0.2)
				return message(world) == ""
			end,
		},
		{
			"낡은 Seq 의 스냅샷은 채택하지 않는다",
			function(make)
				local world = make()
				world.setFarmSnapshot(world.farmSnapshot({ Seq = 10, CurrentVehicleId = CAR1 }))
				open(world)
				local before = message(world)
				world.fireFarmState(world.farmSnapshot({ Seq = 9 }))
				return before ~= "" and message(world) == before
			end,
		},
		{
			"민간인·살아 있을 때만 창이 열린다(군인은 G 키로도 못 연다)",
			function(make)
				local world = make("Military")
				world.key("G")
				return not backdropOpen(world) and #world.requestsTo(GET_STATE) == 0
			end,
		},
		{
			"G 키: 처리된 입력·글자 입력 중에는 열지 않는다",
			function(make)
				local world = make()
				world.key("G", true)
				local first = backdropOpen(world)
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.key("G")
				return not first and not backdropOpen(world)
			end,
		},
		{
			"진영이 바뀌면 열린 창이 닫힌다",
			function(make)
				local world = make()
				open(world)
				world.setFaction("Military")
				return not backdropOpen(world) and world.heartbeatCount() == 0
			end,
		},
		{
			"창을 열면 곧바로 Farm.GetState 를 조회한다",
			function(make)
				local world = make()
				open(world)
				return #world.requestsTo(GET_STATE) == 1
			end,
		},
		{
			"창이 열려 있는 동안 SnapshotPollSeconds 마다 다시 조회한다",
			function(make)
				local world = make()
				open(world)
				world.step(POLL + 0.2)
				return #world.requestsTo(GET_STATE) == 2
			end,
		},
		{
			"창을 닫으면 낡은 스냅샷을 비운다(다시 열었을 때 응답이 없으면 '확인 중')",
			function(make)
				local world = make()
				world.setFarmUnlocked({ [CAR1] = true })
				world.setFarmSnapshot(world.farmSnapshot({ CooldownEndsAt = world.serverTime() + 50 }))
				open(world)
				world.click(world.get(GUI, "Close"))
				world.setFarmSnapshot(false)
				open(world)
				return string.find(status(world, CAR1), "50", 1, true) == nil
			end,
		},
		{
			"해금 표(DataController)를 줄 상태에 반영한다",
			function(make)
				local world = make()
				world.setFarmUnlocked({ [CAR1] = true })
				open(world)
				return string.find(status(world, CAR1), "해금", 1, true) == 1
			end,
		},
		{
			"누를 수 없는 줄(미보유)의 버튼은 서버에 보내지 않는다",
			function(make)
				local world = make()
				world.setFarmSnapshot(world.farmSnapshot({ Vehicles = { [CAR1] = 1 } }))
				open(world)
				world.controllers.FarmController.getGarageView().SummonPressed:Fire(CAR2) -- 화면의 비활성 버튼 검사를 거치지 않고 신호를 직접 쏜다(컨트롤러의 검사만 본다)
				world.flush()
				return #world.requestsTo(SUMMON) == 0
			end,
		},
		{
			"꺼내기 응답을 기다리는 동안 다시 눌러도 요청은 하나뿐이다",
			function(make)
				local world = make()
				world.setFarmSnapshot(world.farmSnapshot({ Vehicles = { [CAR1] = 1 } }))
				open(world)
				world.server[SUMMON] = function()
					return coroutine.yield(ClientWorld.PENDING)
				end
				local button = world.get(GUI, "Row_" .. CAR1 .. ".Summon")
				world.click(button)
				world.click(button)
				return #world.requestsTo(SUMMON) == 1
			end,
		},
		{
			"통신이 실패하면 결과는 Error 문구다",
			function(make)
				local world = make()
				world.setFarmSnapshot(world.farmSnapshot({ Vehicles = { [CAR1] = 1 } }))
				open(world)
				world.server[SUMMON] = function()
					error("연결 끊김")
				end
				world.click(world.get(GUI, "Row_" .. CAR1 .. ".Summon"))
				return message(world) == t.load("shared/Config/Strings").Farm.Garage.Results.Error
			end,
		},
		{
			"꺼낸 뒤 곧바로 스냅샷을 다시 조회한다",
			function(make)
				local world = make()
				world.setFarmSnapshot(world.farmSnapshot({ Vehicles = { [CAR1] = 1 } }))
				open(world)
				local before = #world.requestsTo(GET_STATE)
				world.click(world.get(GUI, "Row_" .. CAR1 .. ".Summon"))
				return #world.requestsTo(GET_STATE) == before + 1
			end,
		},
	}

	t.describe("FarmController 변이(10a)", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expect(failed(CHECKS, nil)).toEqual({})
		end)

		for _, case in
			{
				{
					"Farm.Result 형식 검증 삭제",
					{ { "local result = FarmUiState.parseResult(s.clientCfg, raw)", "local result = raw" } },
					"형식이 틀린 Farm.Result 는 무시한다(토스트도 Heartbeat 도 없다)",
				},
				{
					"토스트 만료 삭제",
					{ { "if now - toast.At < s.toastSeconds then", "if true then" } },
					"시간이 지나 만료된 토스트는 목록에서 사라진다",
				},
				{
					"MaxVisible 상한 삭제",
					{ { "while #s.toasts > s.maxVisible do", "while false do" } },
					"동시에 갖는 토스트는 MaxVisible 개까지다",
				},
				{
					"Heartbeat 상시 연결",
					{ { "if s.destroyed or not (s.open or #s.toasts > 0) then", "if s.destroyed then" } },
					"Heartbeat 연결은 토스트·창이 있는 동안만 있고 없으면 끊긴다",
				},
				{
					"스냅샷 형식 검증 삭제",
					{ { "local snapshot = FarmUiState.parseSnapshot(s.clientCfg, raw)", "local snapshot = raw" } },
					"형식이 틀린 스냅샷은 채택하지 않는다",
				},
				{
					"Seq 검증 삭제",
					{
						{
							"if snapshot == nil or not FarmUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then",
							"if snapshot == nil then",
						},
					},
					"낡은 Seq 의 스냅샷은 채택하지 않는다",
				},
				{
					"열기 전 버튼 보임(민간인·살아 있음) 확인 삭제",
					{ { "if not computeGarage(s, serverNow()).ButtonVisible then", "if false then" } },
					"민간인·살아 있을 때만 창이 열린다(군인은 G 키로도 못 연다)",
				},
				{
					"G 키의 처리된 입력·글자 입력 확인 삭제",
					{
						{
							"if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then",
							"if s.destroyed then",
						},
					},
					"G 키: 처리된 입력·글자 입력 중에는 열지 않는다",
				},
				{
					"진영 변경 시 창 닫기 삭제",
					{ { "if s.open and not viewModel.ButtonVisible then", "if false then" } },
					"진영이 바뀌면 열린 창이 닫힌다",
				},
				{
					"열자마자 조회 삭제",
					{ { "task.spawn(fetchSnapshot, s) -- 열자마자 한 번 조회한다", "" } },
					"창을 열면 곧바로 Farm.GetState 를 조회한다",
				},
				{
					"주기 조회 삭제",
					{ { "if s.pollAccumulator >= s.pollSeconds and not s.fetching then", "if false then" } },
					"창이 열려 있는 동안 SnapshotPollSeconds 마다 다시 조회한다",
				},
				{
					"닫을 때 스냅샷 비우기 삭제",
					{ { "s.snapshot = nil", "" } },
					"창을 닫으면 낡은 스냅샷을 비운다(다시 열었을 때 응답이 없으면 '확인 중')",
				},
				{
					"해금 표 전달 삭제",
					{ { 'Unlocked = if type(unlocked) == "table" then unlocked else nil,', "Unlocked = nil," } },
					"해금 표(DataController)를 줄 상태에 반영한다",
				},
				{
					"누를 수 없는 줄 확인 삭제",
					{ { "allowed = row.CanSummon", "allowed = true" } },
					"누를 수 없는 줄(미보유)의 버튼은 서버에 보내지 않는다",
				},
				{
					"중복 클릭 방지 삭제",
					{
						{
							'if s.destroyed or s.busy or not s.open or type(vehicleId) ~= "string" then',
							'if s.destroyed or not s.open or type(vehicleId) ~= "string" then',
						},
					},
					"꺼내기 응답을 기다리는 동안 다시 눌러도 요청은 하나뿐이다",
				},
				{
					"통신 오류 → Error 변환 삭제",
					{ { 'if not called or type(accepted) ~= "boolean" then', "if false then" } },
					"통신이 실패하면 결과는 Error 문구다",
				},
				{
					"꺼낸 뒤 재조회 삭제",
					{
						{
							"fetchSnapshot(s) -- 소환 결과(쿨다운·현재 차량·권리 소모)를 곧바로 다시 보여 준다",
							"",
						},
					},
					"꺼낸 뒤 곧바로 스냅샷을 다시 조회한다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				local list = failed(CHECKS, case[2])
				expect(#list).toBeGreaterThan(0)
				expect(table.find(list, case[3]) ~= nil).toBe(true)
			end)
		end
	end)
end
