--!nonstrict
-- 7b단계 스폰 위치 선택 창(Controllers/SpawnChoiceController + Ui/SpawnChoiceView) 시뮬레이션 스펙. 계약: docs/stages/stage-7b.md §3.5·§3.7·§6·§9.2, 결정 D-192·D-195.
-- 사양: "모든 군인이 항모 갑판을 스폰 지점으로 골라 …" · "서버 권한" · "PC·모바일 모두 지원".
-- 진짜 컨트롤러·View·순수 규칙(SpawnChoiceUiState)을 ClientWorld(opts.carrier)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계, 서버는 world.setChoicesResponse 등의 가짜 응답).
-- 확인하는 것: 열기 버튼(군대·살아 있거나 죽음·앉지 않음)·B 키(채팅 중·처리된 입력 무시)·창 열기/닫기·열 때와 주기마다 조회·줄 구성·선택 요청(항모 식별자 문자열 하나, 기지 줄은 nil)·
--   응답 반영·중복 클릭 방지·오류·nil 응답·서버 알림 문구·낡은 스냅샷 무시·ResetOnSpawn=false·배율·터치 44px·정리·Heartbeat 연결 없음.
-- 확인하지 못하는 것: 실제 렌더링(색·글자·겹침)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local CarrierWorld = require("../../support/CarrierWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local CarrierConfig = t.load("shared/Config/Carrier")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local AllStrings = t.load("shared/Config/Strings")
	local Strings = AllStrings.SpawnChoice

	local GUI, OPEN_GUI = "SpawnChoice", "SpawnChoiceOpen"
	local GET = Names.Remote.SpawnGetChoices
	local POLL = CarrierConfig.Client.PollSeconds
	local CLEAR = CarrierConfig.Client.ResultClearSeconds
	local NOTICE = CarrierConfig.Client.NoticeSeconds
	local TOUCH_MIN = 44

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = o.controllers or { "SpawnChoiceController" },
			carrier = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			noPlayerGui = o.noPlayerGui,
			config = o.config,
		})
		world.player.UserId = 7
		world.boot()
		if o.human ~= false then
			world.addLocalHuman({ faction = o.faction or "Military" })
		end
		return world
	end

	local function openButton(world)
		return world.get(OPEN_GUI, "OpenButton")
	end

	local function backdrop(world)
		return world.get(GUI, "Backdrop")
	end

	local function rowPart(world, rowName, part)
		return world.get(GUI, rowName .. "." .. part)
	end

	local function selectButton(world, rowName)
		return rowPart(world, rowName, "Select")
	end

	local function open(world)
		world.click(openButton(world))
	end

	local function getCount(world)
		return world.getChoicesCalls()
	end

	local function message(world)
		return world.get(GUI, "Message").Text
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.test("F8에서 이전 장비 키 B를 눌러도 스폰 선택창이 열리지 않는다", function()
		local world = buildWorld()
		world.player:SetAttribute(Names.Attr.DevToolsInputActive, true)
		world.key("B")
		expect(backdrop(world).Visible).toBe(false)
		world.player:SetAttribute(Names.Attr.DevToolsInputActive, nil)
		world.key("B")
		expect(backdrop(world).Visible).toBe(true)
	end)

	local function rowNames(world)
		local names = {}
		for _, child in world.get(GUI, "Scroll"):GetChildren() do
			if string.sub(child.Name, 1, 4) == "Row_" then
				table.insert(names, { child.LayoutOrder, child.Name })
			end
		end
		table.sort(names, function(a, b)
			return a[1] < b[1]
		end)
		local out = {}
		for _, entry in names do
			table.insert(out, entry[2])
		end
		return out
	end

	-- 항모 둘(내 것 C1·남의 것 C2)이 있는 응답
	local function twoCarriers(world, current, seq)
		return world.choicesSnapshot({
			Seq = seq,
			Current = current,
			Carriers = {
				world.choiceEntry({ Id = "C1", OwnerName = "Kim", IsMine = true }),
				world.choiceEntry({ Id = "C2", OwnerName = "Lee", DeckUsable = false }),
			},
		})
	end

	t.describe("열기 버튼: 군대 진영이 살아 있거나 죽어 있을 때만, 앉으면 숨김", function()
		t.test(
			"처음(진영 선택 전)에는 숨김, 군대·살아 있음에서 보이고 글자는 '스폰 위치: 기지'",
			function()
				local world = buildWorld({ human = false })
				expect(openButton(world).Visible).toBe(false)
				world.addLocalHuman({ faction = "Military" })
				expect(openButton(world).Visible).toBe(true)
				expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonBase))
				noProblems(world)
			end
		)

		t.test("민간인·괴수·스폰 중에는 숨김, 군대가 죽어 있을 때는 보임", function()
			local world = buildWorld()
			for _, faction in { "Civilian", "Monster" } do
				world.setFaction(faction)
				expect(openButton(world).Visible).toBe(false)
			end
			world.setFaction("Military")
			world.setPhase("Spawning")
			expect(openButton(world).Visible).toBe(false)
			world.setPhase("Dead") -- 사망·부활 대기 중에도 다음 부활 위치를 고를 수 있다
			expect(openButton(world).Visible).toBe(true)
			world.setPhase("Alive")
			expect(openButton(world).Visible).toBe(true)
		end)

		t.test("차량 좌석에 앉으면 숨고 내리면 다시 보인다", function()
			local world = buildWorld()
			local _, seats = world.addVehicleModel(Names.Item.Mil_Tank_T1, { position = Vector3.new(0, 10, 0) })
			world.seatLocal(seats.SeatDriver)
			expect(openButton(world).Visible).toBe(false)
			world.unseatLocal()
			expect(openButton(world).Visible).toBe(true)
		end)

		t.test("앉으면 열린 창이 닫히고 조회가 멈춘다", function()
			local world = buildWorld()
			open(world)
			expect(backdrop(world).Visible).toBe(true)
			local _, seats = world.addVehicleModel(Names.Item.Mil_Tank_T1, { position = Vector3.new(0, 10, 0) })
			world.seatLocal(seats.SeatDriver)
			expect(backdrop(world).Visible).toBe(false)
			local count = getCount(world)
			world.step(POLL * 3)
			expect(getCount(world)).toBe(count)
		end)
	end)

	t.describe("화면 구성(PC·모바일)", function()
		t.test("ScreenGui 둘: ResetOnSpawn=false·표시 순서는 Config·창은 처음에 닫혀 있다", function()
			local world = buildWorld()
			expect(world.gui(GUI).ResetOnSpawn).toBe(false)
			expect(world.gui(GUI).DisplayOrder).toBe(Ui.SpawnChoice.DisplayOrder)
			expect(world.gui(OPEN_GUI).ResetOnSpawn).toBe(false)
			expect(world.gui(OPEN_GUI).DisplayOrder).toBe(Ui.SpawnChoice.OpenButtonDisplayOrder)
			expect(backdrop(world).Visible).toBe(false)
		end)

		t.test("캐릭터가 다시 태어나도(부활) 같은 화면이 남는다", function()
			local world = buildWorld()
			local gui, openGui = world.gui(GUI), world.gui(OPEN_GUI)
			world.addLocalHuman({ faction = "Military" })
			expect(world.gui(GUI) == gui).toBe(true)
			expect(world.gui(OPEN_GUI) == openGui).toBe(true)
			expect(world.isDestroyed(gui)).toBe(false)
		end)

		t.test("UIScale = Config.Platform: PC 1.0·모바일(터치만) 배율, 틀 크기는 1/배율", function()
			local pc = buildWorld()
			expect(pc.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
			local mobile = buildWorld({ touchOnly = true, screen = { 844, 390 } })
			expect(mobile.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(mobile.gui(OPEN_GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(backdrop(mobile).Size.XScale).toBeNear(1 / Platform.Mobile.UiScale, 1e-9)
		end)

		t.test(
			"터치 버튼은 모두 44px 이상: 열기·닫기·선택 버튼과 줄 높이(모바일 화면)",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				world.setChoicesResponse(twoCarriers(world, nil))
				expect(openButton(world).Size.XOffset >= TOUCH_MIN and openButton(world).Size.YOffset >= TOUCH_MIN).toBe(
					true
				)
				open(world)
				expect(world.get(GUI, "Close").Size.YOffset >= TOUCH_MIN).toBe(true)
				for _, name in rowNames(world) do
					expect(selectButton(world, name).Size.YOffset >= TOUCH_MIN).toBe(true)
					expect(selectButton(world, name).Size.XOffset >= TOUCH_MIN).toBe(true)
					expect(world.get(GUI, name).Size.YOffset >= TOUCH_MIN).toBe(true)
				end
			end
		)

		t.test(
			"PlayerGui 가 늦게 생기면 Start 가 기다렸다가 만든다(Init 은 대기하지 않는다)",
			function()
				local world = buildWorld({ noPlayerGui = true, human = false })
				expect(world.playerGui:FindFirstChild(GUI)).toBeNil()
				world.playerGui.Parent = world.player
				world.step(0.5)
				expect(world.gui(GUI)).never.toBeNil()
				expect(world.gui(OPEN_GUI)).never.toBeNil()
			end
		)

		t.test("낡은 SpawnChoice 가 남아 있으면 정리하고 새로 붙인다(하나만)", function()
			local world = ClientWorld.new({ controllers = { "SpawnChoiceController" }, carrier = true })
			local stale = world.newInstance("ScreenGui")
			stale.Name = GUI
			stale.Parent = world.playerGui
			world.boot()
			expect(world.isDestroyed(stale)).toBe(true)
			local count = 0
			for _, child in world.playerGui:GetChildren() do
				if child.Name == GUI then
					count += 1
				end
			end
			expect(count).toBe(1)
		end)

		t.test("Heartbeat 연결이 없다(이벤트가 있을 때만 갱신)", function()
			local world = buildWorld()
			open(world)
			expect(world.heartbeatCount()).toBe(0)
			world.setPhase("Dead")
			world.setPhase("Alive")
			expect(world.heartbeatCount()).toBe(0)
		end)
	end)

	t.describe("창 열기·닫기와 B 키", function()
		t.test(
			"열기 버튼 → 창이 열리고 조회를 한 번 한다. 닫기 버튼·막(바깥)을 누르면 닫힌다",
			function()
				local world = buildWorld()
				expect(getCount(world)).toBe(0) -- 열기 전에는 서버에 묻지 않는다
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				expect(getCount(world)).toBe(1)
				expect(world.get(GUI, "Title").Text).toBe(Strings.WindowTitle)
				expect(world.get(GUI, "Hint").Text).toBe(Strings.Hint)
				world.click(world.get(GUI, "Close"))
				expect(backdrop(world).Visible).toBe(false)
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				world.click(backdrop(world))
				expect(backdrop(world).Visible).toBe(false)
				noProblems(world)
			end
		)

		t.test("Config.Carrier.Client.OpenKey(B) 로 열고 한 번 더 누르면 닫는다", function()
			expect(CarrierConfig.Client.OpenKey).toBe("B")
			local world = buildWorld()
			world.key("B")
			expect(backdrop(world).Visible).toBe(true)
			expect(getCount(world)).toBe(1)
			world.key("B")
			expect(backdrop(world).Visible).toBe(false)
		end)

		t.test("OpenKey 를 바꾸면 그 키가 열고 B 는 열지 않는다", function()
			local world = buildWorld({
				config = function(config)
					config.Carrier.Client.OpenKey = "N"
				end,
			})
			world.key("B")
			expect(backdrop(world).Visible).toBe(false)
			world.key("N")
			expect(backdrop(world).Visible).toBe(true)
		end)

		t.test(
			"처리된 입력(gameProcessed)·글자 입력 중·다른 키(V 는 차량 소환)는 무시한다",
			function()
				local world = buildWorld()
				world.key("B", true)
				expect(backdrop(world).Visible).toBe(false)
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.key("B")
				expect(backdrop(world).Visible).toBe(false)
				world.input.focusTextBox(nil)
				world.key("V")
				expect(backdrop(world).Visible).toBe(false)
				expect(getCount(world)).toBe(0)
			end
		)

		t.test(
			"열기 버튼이 안 보이는 상태(민간인·스폰 중)에서는 B 키도 열지 않는다",
			function()
				local world = buildWorld({ faction = "Civilian" })
				world.key("B")
				expect(backdrop(world).Visible).toBe(false)
				world.setFaction("Military")
				world.setPhase("Spawning")
				world.key("B")
				expect(backdrop(world).Visible).toBe(false)
				expect(getCount(world)).toBe(0)
			end
		)

		t.test("진영이 바뀌거나 스폰 중이 되면 열린 창이 닫히고 조회를 멈춘다", function()
			for _, change in
				{
					function(world)
						world.setFaction("Civilian")
					end,
					function(world)
						world.setPhase("Spawning")
					end,
				}
			do
				local world = buildWorld()
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				change(world)
				expect(backdrop(world).Visible).toBe(false)
				local count = getCount(world)
				world.step(POLL * 3)
				expect(getCount(world)).toBe(count)
			end
		end)

		t.test(
			"죽어 있는 동안에도 창은 열려 있고 조회도 계속한다(부활 위치를 미리 고른다)",
			function()
				local world = buildWorld()
				open(world)
				world.setPhase("Dead")
				expect(backdrop(world).Visible).toBe(true)
				world.step(POLL)
				expect(getCount(world)).toBe(2)
			end
		)
	end)

	t.describe("조회와 줄 구성", function()
		t.test("열려 있는 동안 PollSeconds 마다 다시 조회하고 닫으면 멈춘다", function()
			local world = buildWorld()
			open(world)
			expect(getCount(world)).toBe(1)
			world.step(POLL)
			expect(getCount(world)).toBe(2)
			world.step(POLL)
			expect(getCount(world)).toBe(3)
			world.click(world.get(GUI, "Close"))
			world.step(POLL * 3)
			expect(getCount(world)).toBe(3)
		end)

		t.test("Spawn.GetChoices 는 인자 없이 부른다", function()
			local world = buildWorld()
			open(world)
			expect(world.requestsTo(GET)[1].args.n).toBe(0)
		end)

		t.test(
			"항모가 없으면 기지 줄만 있고 '떠 있는 항공모함이 없습니다'가 보인다(기지 줄은 선택됨)",
			function()
				local world = buildWorld()
				open(world)
				expect(rowNames(world)).toEqual({ "Row_Base" })
				expect(rowPart(world, "Row_Base", "Name").Text).toBe(Strings.BaseRowName)
				expect(rowPart(world, "Row_Base", "Desc").Text).toBe(Strings.BaseRowDesc)
				expect(selectButton(world, "Row_Base").Text).toBe(Strings.SelectedLabel)
				expect(world.get(GUI, "Empty").Visible).toBe(true)
				expect(world.get(GUI, "Empty").Text).toBe(Strings.NoCarriers)
			end
		)

		t.test(
			"줄 = 기지 줄 + 항모 줄들(서버 순서). 이름·내 항모 표시·갑판 상태·선택 표시",
			function()
				local world = buildWorld()
				world.setChoicesResponse(twoCarriers(world, "C1"))
				open(world)
				expect(rowNames(world)).toEqual({ "Row_Base", "Row_C1", "Row_C2" })
				expect(world.get(GUI, "Empty").Visible).toBe(false)
				expect(rowPart(world, "Row_C1", "Name").Text).toBe(string.format(Strings.CarrierRowName, "Kim"))
				expect(rowPart(world, "Row_C1", "Desc").Text).toBe(
					Strings.CarrierRowMine .. " · " .. Strings.DeckReady
				)
				expect(rowPart(world, "Row_C2", "Name").Text).toBe(string.format(Strings.CarrierRowName, "Lee"))
				expect(rowPart(world, "Row_C2", "Desc").Text).toBe(Strings.DeckMoving)
				expect(selectButton(world, "Row_C1").Text).toBe(Strings.SelectedLabel) -- 지금 선택
				expect(selectButton(world, "Row_C2").Text).toBe(Strings.SelectButton)
				expect(selectButton(world, "Row_Base").Text).toBe(Strings.SelectButton)
				expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonCarrier))
			end
		)

		t.test("소유자 이름이 없는 항모 줄은 이름 없는 문구", function()
			local world = buildWorld()
			world.setChoicesResponse(world.choicesSnapshot({
				Carriers = { world.choiceEntry({ Id = "C5", OwnerName = nil }) },
			}))
			open(world)
			expect(rowPart(world, "Row_C5", "Name").Text).toBe(Strings.CarrierRowNameNoOwner)
		end)

		t.test("항모가 사라지면 줄이 지워지고 새 항모가 생기면 줄이 만들어진다", function()
			local world = buildWorld()
			world.setChoicesResponse(twoCarriers(world, nil, 1))
			open(world)
			expect(#rowNames(world)).toBe(3)
			world.setChoicesResponse(world.choicesSnapshot({
				Seq = 2,
				Carriers = { world.choiceEntry({ Id = "C3", OwnerName = "Park" }) },
			}))
			world.step(POLL)
			expect(rowNames(world)).toEqual({ "Row_Base", "Row_C3" })
		end)

		t.test(
			"서버가 nil 을 주거나(군대 아님·호출 제한) 통신이 실패해도 창은 남는다",
			function()
				local world = buildWorld()
				world.setChoicesResponse(false)
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				expect(rowNames(world)).toEqual({ "Row_Base" })
				expect(world.get(GUI, "Empty").Visible).toBe(false) -- 아직 모름(스냅샷 없음)
				world.setChoicesResponse(CarrierWorld.RAISE)
				world.step(POLL)
				expect(world.logCount("Warn", "조회하지 못했다")).toBe(1)
				expect(world.errors[1]).toBeNil()
				world.setChoicesResponse(nil)
				world.step(POLL)
				expect(world.get(GUI, "Empty").Visible).toBe(true)
			end
		)

		t.test(
			"낡은 스냅샷(Seq 가 같거나 작음)·형식이 틀린 응답은 채택하지 않는다",
			function()
				local world = buildWorld()
				world.setChoicesResponse(twoCarriers(world, "C1", 10))
				open(world)
				expect(#rowNames(world)).toBe(3)
				local old = world.choicesSnapshot({ Seq = 9, Carriers = {} })
				for _, stale in
					{
						old,
						world.choicesSnapshot({ Seq = 10, Carriers = {} }),
						world.choicesSnapshot({ Seq = 0 / 0, Carriers = {} }),
						world.choicesSnapshot({ Seq = 11.5, Carriers = {} }),
						{ Seq = 12, Carriers = "x" },
						{ Seq = 12, Current = 5, Carriers = {} },
						"garbage",
					}
				do
					world.setChoicesResponse(stale)
					world.step(POLL)
					expect(#rowNames(world)).toBe(3)
					expect(selectButton(world, "Row_C1").Text).toBe(Strings.SelectedLabel)
				end
				world.setChoicesResponse(world.choicesSnapshot({ Seq = 11, Carriers = {} }))
				world.step(POLL)
				expect(rowNames(world)).toEqual({ "Row_Base" })
			end
		)

		t.test("형식이 틀린 항목은 건너뛰고 나머지만 보인다(표시용 방어)", function()
			local world = buildWorld()
			world.setChoicesResponse({
				Seq = 1,
				Carriers = {
					{ Id = "C1", OwnerName = "Kim", IsMine = true, DeckUsable = true },
					{ Id = 7, IsMine = true, DeckUsable = true },
					{ Id = "C3", IsMine = "yes", DeckUsable = true },
					"junk",
					{ Id = "C4", IsMine = false, DeckUsable = false },
				},
			})
			open(world)
			expect(rowNames(world)).toEqual({ "Row_Base", "Row_C1", "Row_C4" })
		end)
	end)

	t.describe("선택 요청 Spawn.SetChoice", function()
		t.test(
			"항모 줄의 '선택' → 항모 식별자 문자열 하나만 보내고 응답대로 현재 선택이 바뀐다",
			function()
				local world = buildWorld()
				world.setChoicesResponse(function()
					return twoCarriers(world, world.currentChoice, nil)
				end)
				world.setSetChoiceResponse(function(choice)
					world.currentChoice = choice
					return true, "Ok", choice
				end)
				open(world)
				world.click(selectButton(world, "Row_C1"))
				local calls = world.setChoiceCalls()
				expect(#calls).toBe(1)
				expect(calls[1].Args.n).toBe(1)
				expect(calls[1].Choice).toBe("C1")
				expect(selectButton(world, "Row_C1").Text).toBe(Strings.SelectedLabel)
				expect(message(world)).toBe(Strings.Results.Ok)
				expect(world.get(GUI, "Message").TextColor3).toEqual(world.get(GUI, "Title").TextColor3) -- 성공은 오류 색이 아니다
				expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonCarrier))
				noProblems(world)
			end
		)

		t.test(
			"기지 줄의 '선택'은 nil 을 보내 기지로 되돌린다. 이미 선택된 줄은 보내지 않는다",
			function()
				local world = buildWorld()
				world.currentChoice = "C1"
				world.setChoicesResponse(function()
					return twoCarriers(world, world.currentChoice)
				end)
				world.setSetChoiceResponse(function(choice)
					world.currentChoice = choice
					return true, "Ok", choice
				end)
				open(world)
				world.click(selectButton(world, "Row_C1")) -- 이미 선택됨
				expect(#world.setChoiceCalls()).toBe(0)
				world.click(selectButton(world, "Row_Base"))
				local calls = world.setChoiceCalls()
				expect(#calls).toBe(1)
				expect(calls[1].Choice).toBeNil()
				expect(selectButton(world, "Row_Base").Text).toBe(Strings.SelectedLabel)
				expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonBase))
			end
		)

		t.test("선택 뒤 곧바로 다시 조회한다(새 상태를 보여 준다)", function()
			local world = buildWorld()
			world.setChoicesResponse(twoCarriers(world, nil))
			open(world)
			local before = getCount(world)
			world.click(selectButton(world, "Row_C2"))
			expect(getCount(world)).toBe(before + 1)
		end)

		t.test(
			"서버가 거절하면(코드별 문구) 오류 색 메시지, 서버가 알려 준 현재 선택으로 되돌린다",
			function()
				for _, code in { "Invalid", "WrongFaction", "NotFound" } do
					local world = buildWorld()
					world.setChoicesResponse(twoCarriers(world, "C1"))
					world.setSetChoiceResponse({ false, code, "C1" })
					open(world)
					world.click(selectButton(world, "Row_C2"))
					expect(message(world)).toBe(Strings.Results[code])
					expect(world.get(GUI, "Message").TextColor3).never.toEqual(world.get(GUI, "Title").TextColor3) -- 오류 색
					expect(selectButton(world, "Row_C1").Text).toBe(Strings.SelectedLabel)
					expect(selectButton(world, "Row_C2").Text).toBe(Strings.SelectButton)
				end
			end
		)

		t.test(
			"nil 응답(호출 제한)·통신 오류·형식 불량 응답은 '요청에 실패했습니다'",
			function()
				for _, response in { false, CarrierWorld.RAISE, { "yes", "Ok", nil }, { true, 5, nil } } do
					local world = buildWorld()
					world.setChoicesResponse(twoCarriers(world, nil))
					world.setSetChoiceResponse(response)
					open(world)
					world.click(selectButton(world, "Row_C2"))
					expect(message(world)).toBe(Strings.Results.Error)
					expect(selectButton(world, "Row_Base").Text).toBe(Strings.SelectedLabel) -- 현재 선택은 그대로
					expect(world.errors[1]).toBeNil()
				end
			end
		)

		t.test("알 수 없는 코드는 일반 실패 문구", function()
			local world = buildWorld()
			world.setChoicesResponse(twoCarriers(world, nil))
			world.setSetChoiceResponse({ false, "Whatever", nil })
			open(world)
			world.click(selectButton(world, "Row_C1"))
			expect(message(world)).toBe(Strings.Results.Error)
		end)

		t.test(
			"결과 메시지는 ResultClearSeconds 뒤에 지워진다. 창을 다시 열면 비어 있다",
			function()
				local world = buildWorld()
				world.setChoicesResponse(twoCarriers(world, nil))
				open(world)
				world.click(selectButton(world, "Row_C1"))
				expect(message(world)).toBe(Strings.Results.Ok)
				world.step(CLEAR - 0.5)
				expect(message(world)).toBe(Strings.Results.Ok)
				world.step(1)
				expect(message(world)).toBe("")
				world.click(selectButton(world, "Row_C2"))
				expect(message(world)).toBe(Strings.Results.Ok)
				world.click(world.get(GUI, "Close"))
				open(world)
				expect(message(world)).toBe("")
			end
		)

		t.test(
			"응답을 기다리는 동안 다시 눌러도 요청은 하나뿐이고 버튼이 꺼진다",
			function()
				local world = buildWorld()
				world.setChoicesResponse(twoCarriers(world, nil))
				world.setSetChoiceResponse(function()
					return coroutine.yield(ClientWorld.PENDING)
				end)
				open(world)
				local button = selectButton(world, "Row_C1")
				world.click(button)
				world.click(button)
				world.click(selectButton(world, "Row_C2"))
				expect(#world.setChoiceCalls()).toBe(1)
				expect(button.AutoButtonColor).toBe(false) -- 응답 대기 중에는 모든 '선택' 버튼이 꺼진다
				world.respond(true, "Ok", "C1")
				expect(message(world)).toBe(Strings.Results.Ok)
				expect(world.controllers.SpawnChoiceController.getState().Pending).toBe(false)
				world.click(selectButton(world, "Row_C2")) -- 응답 뒤에는 다시 누를 수 있다
				expect(#world.setChoiceCalls()).toBe(2)
			end
		)

		t.test("응답을 기다리는 동안 창이 닫혀도 오류 없이 끝난다", function()
			local world = buildWorld()
			world.setChoicesResponse(twoCarriers(world, nil))
			world.setSetChoiceResponse(function()
				return coroutine.yield(ClientWorld.PENDING)
			end)
			open(world)
			world.click(selectButton(world, "Row_C1"))
			world.click(world.get(GUI, "Close"))
			world.respond(true, "Ok", "C1")
			expect(world.errors[1]).toBeNil()
			expect(world.controllers.SpawnChoiceController.getState().Open).toBe(false)
			expect(world.controllers.SpawnChoiceController.getState().Pending).toBe(false)
		end)

		t.test("창을 닫은 뒤에는 늦게 온 조회 응답을 채택하지 않는다", function()
			local world = buildWorld()
			world.setChoicesResponse(function()
				return coroutine.yield(ClientWorld.PENDING)
			end)
			open(world)
			world.click(world.get(GUI, "Close"))
			world.respond(world.choicesSnapshot({ Seq = 5, Current = "C1", Carriers = {} }))
			expect(world.controllers.SpawnChoiceController.getState().LastSeq).toBeNil()
		end)
	end)

	t.describe("서버 알림 Spawn.ChoiceChanged", function()
		t.test(
			"선택한 항모가 사라졌다는 알림 → 문구가 보이고 현재 선택이 기지로 돌아간다",
			function()
				local world = buildWorld()
				world.setChoicesResponse(twoCarriers(world, "C1"))
				open(world)
				expect(selectButton(world, "Row_C1").Text).toBe(Strings.SelectedLabel)
				-- 서버는 이미 기지로 되돌렸다: 다음 조회 응답은 Current = nil
				world.setChoicesResponse(function()
					return world.choicesSnapshot({ Carriers = { world.choiceEntry({ Id = "C2", OwnerName = "Lee" }) } })
				end)
				local before = getCount(world)
				world.fireChoiceChanged({ Seq = 3, Current = nil, Reason = "CarrierGone" })
				expect(message(world)).toBe(Strings.Notices.CarrierGone)
				expect(getCount(world)).toBe(before + 1) -- 목록도 다시 받는다
				expect(selectButton(world, "Row_Base").Text).toBe(Strings.SelectedLabel)
				expect(rowNames(world)).toEqual({ "Row_Base", "Row_C2" })
				expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonBase))
			end
		)

		t.test(
			"창이 닫혀 있어도 버튼 글자가 기지로 돌아가고, 창을 열면 문구가 NoticeSeconds 동안 보인다",
			function()
				local world = buildWorld()
				world.setChoicesResponse(twoCarriers(world, "C1"))
				open(world)
				world.click(world.get(GUI, "Close"))
				expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonCarrier))
				local before = getCount(world)
				world.fireChoiceChanged({ Seq = 3, Reason = "CarrierGone" })
				expect(getCount(world)).toBe(before) -- 닫혀 있으면 조회하지 않는다
				expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonBase))
				world.step(1)
				open(world)
				expect(message(world)).toBe(Strings.Notices.CarrierGone)
				world.step(NOTICE)
				expect(message(world)).toBe("")
			end
		)

		t.test("문구가 없는 사유·형식이 틀린 알림은 무시한다", function()
			local world = buildWorld()
			open(world)
			for _, payload in { { Seq = 1, Reason = "Unknown" }, { Seq = 1 }, { Reason = 5 }, "x", 7 } do
				world.fireChoiceChanged(payload)
				expect(message(world)).toBe("")
			end
			expect(world.errors[1]).toBeNil()
		end)

		t.test("선택 결과 메시지가 있는 동안에는 결과가 먼저 보인다", function()
			local world = buildWorld()
			world.setChoicesResponse(twoCarriers(world, nil))
			open(world)
			world.click(selectButton(world, "Row_C1"))
			world.fireChoiceChanged({ Seq = 9, Reason = "CarrierGone" })
			expect(message(world)).toBe(Strings.Results.Ok)
			world.step(CLEAR + 0.5)
			expect(message(world)).toBe(Strings.Notices.CarrierGone)
		end)
	end)

	t.describe("정리·진영 변경", function()
		t.test("군대가 아니게 되면 낡은 '현재 선택'을 버린다(버튼 글자가 기지로)", function()
			local world = buildWorld()
			world.setChoicesResponse(twoCarriers(world, "C1"))
			open(world)
			world.click(world.get(GUI, "Close"))
			expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonCarrier))
			world.setFaction("Civilian")
			world.setFaction("Military")
			expect(openButton(world).Text).toBe(string.format(Strings.OpenButton, Strings.ButtonBase))
		end)

		t.test("플레이어가 나가면(Destroying) 화면·폴링이 정리된다", function()
			local world = buildWorld()
			open(world)
			local gui = world.gui(GUI)
			world.player.Destroying:Fire()
			world.flush()
			expect(world.isDestroyed(gui)).toBe(true)
			local count = getCount(world)
			world.step(POLL * 3)
			expect(getCount(world)).toBe(count)
			expect(world.errors[1]).toBeNil()
		end)
	end)
end
