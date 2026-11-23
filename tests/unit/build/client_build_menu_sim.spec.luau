--!nonstrict
-- 10b단계 건설 열기 버튼·메뉴 창·건설 모드 막대(Controllers/BuildController + Ui/BuildMenuView) 시뮬레이션 스펙. 계약: docs/stages/stage-10b.md §3.6·§3.9·§6·§9, 결정 D-277.
-- 사양: "건설(민간인만)" "서버 권한: 건설은 서버에서만 확정한다." "PC 와 모바일 모두 지원(건설 버튼 포함)."
-- 진짜 컨트롤러·View·순수 규칙(BuildUiState)을 ClientWorld(opts.build)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계, 서버 응답은 world.setBuildSnapshot).
-- 확인하는 것: 열기 버튼(민간인·살아 있을 때만, 차고 열기 버튼 바로 아래 자리)·F 키(채팅 중·처리된 입력 무시)·창 열기/닫기·열 때와 주기마다 Build.GetState 조회·종류 줄 글자(개수/상한)와 상한에 찬 종류의 선택 불가·
--   낡은 Seq·형식 불량 스냅샷 무시·종류 선택 → 건설 모드(막대 버튼·창 닫힘)·진영 변경 시 모든 것이 닫히고 Heartbeat 가 멈춤·F 로 건설 모드 끝내기·모바일 안내 문구·ResetOnSpawn=false·모바일 배율·정리.
-- 확인하지 못하는 것: 실제 렌더링(색·글자 모양)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Build = t.load("shared/Config/Build")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local BuildKinds = t.load("shared/Data/BuildKinds")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")

	local GUI, OPEN_GUI = "BuildMenu", "BuildMenuOpen"
	local TEXT = Strings.Build
	local GET_STATE = Names.Remote.BuildGetState
	local POLL = Build.Client.SnapshotPollSeconds
	local BAR = BuildUiState.ModeButtons

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "BuildController" },
			build = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			noPlayerGui = o.noPlayerGui,
		})
		world.player.UserId = 7
		world.boot()
		if o.human ~= false then
			world.addLocalHuman({ faction = o.faction or "Civilian" })
		end
		return world
	end

	local function openButton(world)
		return world.get(OPEN_GUI, "OpenButton")
	end

	local function backdrop(world)
		return world.get(GUI, "Backdrop")
	end

	local function open(world)
		world.click(openButton(world))
	end

	local function getStateCount(world)
		return #world.requestsTo(GET_STATE)
	end

	local function barVisible(world)
		local out = {}
		for _, name in BAR do
			if world.get(OPEN_GUI, "Mode_" .. name).Visible then
				table.insert(out, name)
			end
		end
		return out
	end

	local function controller(world)
		return world.controllers.BuildController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("열기 버튼: 민간인이 살아 있을 때만", function()
		t.test(
			"처음(진영 선택 전)에는 숨김, 민간인·살아 있음에서 보이고 글자는 Strings.Build.OpenButton",
			function()
				local world = buildWorld({ human = false })
				expect(openButton(world).Visible).toBe(false)
				world.addLocalHuman({ faction = "Civilian" })
				expect(openButton(world).Visible).toBe(true)
				expect(openButton(world).Text).toBe(TEXT.OpenButton)
				noProblems(world)
			end
		)

		t.test("군인·괴수·죽었을 때·스폰 중에는 숨김", function()
			local world = buildWorld()
			for _, faction in { "Military", "Monster" } do
				world.setFaction(faction)
				expect(openButton(world).Visible).toBe(false)
			end
			world.setFaction("Civilian")
			expect(openButton(world).Visible).toBe(true)
			for _, phase in { "Dead", "Spawning" } do
				world.setPhase(phase)
				expect(openButton(world).Visible).toBe(false)
			end
			world.setPhase("Alive")
			expect(openButton(world).Visible).toBe(true)
		end)

		t.test(
			"자리는 차고 열기 버튼 바로 아래(BuildUiState.openButtonRect), 높이는 터치 최소 44px 이상",
			function()
				for _, screen in { { 1280, 720 }, { 360, 640 }, { 844, 390 } } do
					local world = buildWorld({ screen = screen })
					local scale = world.gui(GUI):FindFirstChild("UIScale").Scale
					local view = { w = screen[1] / scale, h = screen[2] / scale }
					local garage = VehicleUiState.openButtonRect(Ui, view)
					local rect = BuildUiState.openButtonRect(Ui.BuildMenu, garage)
					local button = openButton(world)
					expect(button.Position.XOffset).toBeNear(rect.x, 1e-9)
					expect(button.Position.YOffset).toBeNear(rect.y, 1e-9)
					expect(button.Size.XOffset).toBe(rect.w)
					expect(button.Size.YOffset).toBe(rect.h)
					expect(rect.y).toBeNear(garage.y + garage.h + Ui.BuildMenu.OpenButtonGap, 1e-9)
					expect(rect.h >= 44).toBe(true)
				end
			end
		)
	end)

	t.describe("화면 구성", function()
		t.test(
			"ScreenGui 둘: ResetOnSpawn=false·표시 순서는 Config·창은 처음에 닫혀 있고 캐릭터가 다시 태어나도 남는다",
			function()
				local world = buildWorld()
				local gui, openGui = world.gui(GUI), world.gui(OPEN_GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(Ui.BuildMenu.DisplayOrder)
				expect(openGui.ResetOnSpawn).toBe(false)
				expect(openGui.DisplayOrder).toBe(Ui.BuildMenu.OpenButtonDisplayOrder)
				expect(backdrop(world).Visible).toBe(false)
				world.addLocalHuman({ faction = "Civilian" })
				expect(world.gui(GUI) == gui).toBe(true)
				expect(world.gui(OPEN_GUI) == openGui).toBe(true)
				expect(world.isDestroyed(gui)).toBe(false)
			end
		)

		t.test("UIScale = Config.Platform: PC 배율·모바일(터치만) 배율", function()
			expect(buildWorld().gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
			local mobile = buildWorld({ touchOnly = true, screen = { 844, 390 } })
			expect(mobile.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(mobile.gui(OPEN_GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
		end)

		t.test(
			"PlayerGui 가 늦게 생기면 Start 가 기다렸다가 만든다(Init 은 대기하지 않는다)",
			function()
				local world = buildWorld({ noPlayerGui = true, human = false })
				expect(world.playerGui:FindFirstChild(GUI)).toBeNil()
				world.playerGui.Parent = world.player
				world.step(0.5)
				expect(world.gui(GUI)).never.toBeNil()
				expect(world.gui(OPEN_GUI)).never.toBeNil()
				expect(world.gui("BuildToast")).never.toBeNil()
			end
		)
	end)

	t.describe("창 열기·닫기와 F 키", function()
		t.test(
			"열기 버튼 → 창이 열리고 Build.GetState 를 한 번 조회한다. 닫기 버튼·막(바깥)을 누르면 닫힌다",
			function()
				local world = buildWorld()
				expect(getStateCount(world)).toBe(0) -- 열기 전에는 서버에 묻지 않는다
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				expect(getStateCount(world)).toBe(1)
				expect(world.get(GUI, "Title").Text).toBe(TEXT.MenuTitle)
				expect(world.get(GUI, "Close").Text).toBe(TEXT.CloseButton)
				world.click(world.get(GUI, "Close"))
				expect(backdrop(world).Visible).toBe(false)
				open(world)
				world.click(backdrop(world))
				expect(backdrop(world).Visible).toBe(false)
				noProblems(world)
			end
		)

		t.test("Config.Build.Client.OpenKey(F)로 열고 한 번 더 누르면 닫는다", function()
			expect(Build.Client.OpenKey).toBe("F")
			local world = buildWorld()
			world.key(Build.Client.OpenKey)
			expect(backdrop(world).Visible).toBe(true)
			world.key(Build.Client.OpenKey)
			expect(backdrop(world).Visible).toBe(false)
		end)

		t.test("처리된 입력(gameProcessed)·글자 입력 중·다른 키(V·G)는 무시한다", function()
			local world = buildWorld()
			world.key("F", true)
			expect(backdrop(world).Visible).toBe(false)
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.key("F")
			expect(backdrop(world).Visible).toBe(false)
			world.input.focusTextBox(nil)
			world.key("V")
			world.key("G")
			expect(backdrop(world).Visible).toBe(false)
			expect(getStateCount(world)).toBe(0)
		end)

		t.test("열기 버튼이 안 보이는 상태(군인·죽음)에서는 F 키도 열지 않는다", function()
			local world = buildWorld({ faction = "Military" })
			world.key("F")
			expect(backdrop(world).Visible).toBe(false)
			world.setFaction("Civilian")
			world.setPhase("Dead")
			world.key("F")
			expect(backdrop(world).Visible).toBe(false)
			expect(getStateCount(world)).toBe(0)
		end)

		t.test("진영이 바뀌거나 죽으면 열린 창이 닫히고 조회와 Heartbeat 를 멈춘다", function()
			for _, change in
				{
					function(world)
						world.setFaction("Military")
					end,
					function(world)
						world.setPhase("Dead")
					end,
				}
			do
				local world = buildWorld()
				open(world)
				expect(world.heartbeatCount()).toBe(1)
				change(world)
				expect(backdrop(world).Visible).toBe(false)
				expect(openButton(world).Visible).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
				local calls = getStateCount(world)
				world.step(POLL * 3)
				expect(getStateCount(world)).toBe(calls)
			end
		end)
	end)

	t.describe("스냅샷 조회와 종류 줄", function()
		t.test(
			"창이 열린 동안 SnapshotPollSeconds 마다 다시 조회하고, 닫으면 조회와 Heartbeat 가 멈춘다",
			function()
				local world = buildWorld()
				open(world)
				expect(getStateCount(world)).toBe(1)
				world.step(POLL + 0.3)
				expect(getStateCount(world)).toBe(2)
				world.step(POLL)
				expect(getStateCount(world)).toBe(3)
				world.click(world.get(GUI, "Close"))
				expect(world.heartbeatCount()).toBe(0)
				world.step(POLL * 2)
				expect(getStateCount(world)).toBe(3)
			end
		)

		t.test("종류 줄: 이름·설명·개수/상한 글자가 서버 스냅샷 대로 나온다", function()
			local world = buildWorld()
			world.setBuildSnapshot(world.buildSnapshot({ Seq = 5, Counts = { Wall = 4, Tripwire = 1 } }))
			open(world)
			for _, kind in { "Wall", "PressurePlate", "Tripwire" } do
				local row = "Row_" .. kind
				expect(world.get(GUI, row .. ".Name").Text).toBe(TEXT.Kinds[kind].Name)
				expect(world.get(GUI, row .. ".Desc").Text).toBe(TEXT.Kinds[kind].Desc)
			end
			expect(world.get(GUI, "Row_Wall.Select").Text).toBe(
				string.format(TEXT.Count, 4, Build.Limits.PerPlayerKind.Wall)
			)
			expect(world.get(GUI, "Row_PressurePlate.Select").Text).toBe(
				string.format(TEXT.Count, 0, Build.Limits.PerPlayerKind.PressurePlate)
			)
			expect(world.get(GUI, "Row_Tripwire.Select").Text).toBe(
				string.format(TEXT.Count, 1, Build.Limits.PerPlayerKind.Tripwire)
			)
			noProblems(world)
		end)

		-- D-409: 정제소 건설비(20,000P)가 건설 목록에 안 보이던 버그(긴 설명 끝에 붙여 줄임표에 잘렸다). 건설비는 별도 줄이고 Config 에서 읽는다.
		t.test(
			"종류 줄마다 건설비 줄이 있고 정제소는 실제 Config 건설비가 보인다(나머지는 건설비 없음)",
			function()
				local world = buildWorld()
				world.setBuildSnapshot(world.buildSnapshot({ Seq = 5, Counts = {} }))
				open(world)
				local cost = world.config.Refinery.Build.Cost
				expect(cost).toBe(20000)
				expect(world.get(GUI, "Row_Refinery.Cost").Text).toBe("건설비 20,000P")
				expect(world.get(GUI, "Row_Refinery.Cost").Visible).toBe(true)
				expect(string.find(world.get(GUI, "Row_Refinery.Desc").Text, "20,000", 1, true)).toBeNil()
				for _, kind in { "Wall", "PressurePlate", "Tripwire" } do
					expect(world.get(GUI, "Row_" .. kind .. ".Cost").Text).toBe(TEXT.CostFree)
				end
				-- 건설비 줄은 이름·설명 아래에서 줄 안에 들어가고, 선택 버튼 칸을 침범하지 않는다
				local row, label = world.get(GUI, "Row_Refinery"), world.get(GUI, "Row_Refinery.Cost")
				expect(label.Position.YOffset + label.Size.YOffset <= row.Size.YOffset).toBe(true)
				expect(
					label.Position.YOffset
						>= world.get(GUI, "Row_Refinery.Desc").Position.YOffset
							+ world.get(GUI, "Row_Refinery.Desc").Size.YOffset
				).toBe(true)
				noProblems(world)
			end
		)

		t.test("낡은 Seq·형식 불량 스냅샷은 채택하지 않는다", function()
			local world = buildWorld()
			world.setBuildSnapshot(world.buildSnapshot({ Seq = 10, Counts = { Wall = 2 } }))
			open(world)
			local wallText = string.format(TEXT.Count, 2, Build.Limits.PerPlayerKind.Wall)
			expect(world.get(GUI, "Row_Wall.Select").Text).toBe(wallText)
			world.setBuildSnapshot(world.buildSnapshot({ Seq = 9, Counts = { Wall = 7 } })) -- 낡은 번호
			world.step(POLL + 0.2)
			expect(world.get(GUI, "Row_Wall.Select").Text).toBe(wallText)
			world.setBuildSnapshot({ Seq = 20, CooldownEndsAt = 0, Counts = { Wall = -1 } }) -- 형식 불량
			world.step(POLL + 0.2)
			expect(world.get(GUI, "Row_Wall.Select").Text).toBe(wallText)
			world.setBuildSnapshot(world.buildSnapshot({ Seq = 21, Counts = { Wall = 3 } })) -- 새 번호
			world.step(POLL + 0.2)
			expect(world.get(GUI, "Row_Wall.Select").Text).toBe(
				string.format(TEXT.Count, 3, Build.Limits.PerPlayerKind.Wall)
			)
		end)

		t.test(
			"서버가 응답하지 않아도(nil) 오류 없이 넘어가고 다음 폴링이 다시 묻는다",
			function()
				local world = buildWorld()
				world.setBuildSnapshot(false) -- 호출 제한·민간인 아님: nil 응답
				open(world)
				world.step(POLL + 0.2)
				expect(getStateCount(world)).toBe(2)
				noProblems(world)
			end
		)
	end)

	t.describe("종류 선택 → 건설 모드", function()
		t.test(
			"종류 줄의 선택 버튼 → 창이 닫히고 건설 모드(막대 4버튼)로 들어간다",
			function()
				local world = buildWorld()
				expect(barVisible(world)).toEqual({})
				open(world)
				world.click(world.get(GUI, "Row_Wall.Select"))
				expect(backdrop(world).Visible).toBe(false)
				expect(controller(world).getState().Selected).toBe("Wall")
				expect(barVisible(world)).toEqual({ "Rotate", "Place", "Demolish", "Cancel" })
				expect(world.get(OPEN_GUI, "Mode_Place").Text).toBe(TEXT.PlaceButton)
				expect(world.get(OPEN_GUI, "Mode_Rotate").Text).toBe(TEXT.RotateButton)
				expect(world.get(OPEN_GUI, "Mode_Demolish").Text).toBe(TEXT.DemolishButton)
				expect(world.get(OPEN_GUI, "Mode_Cancel").Text).toBe(TEXT.CancelButton)
				noProblems(world)
			end
		)

		t.test("선택한 종류의 줄이 강조된다(다시 열면 Selected 색)", function()
			local world = buildWorld()
			open(world)
			local normal = world.get(GUI, "Row_Wall").BackgroundColor3
			world.click(world.get(GUI, "Row_Wall.Select"))
			controller(world).getMenuView():SetOpen(true)
			world.flush()
			expect(world.get(GUI, "Row_Wall").BackgroundColor3 == normal).toBe(false)
			expect(world.get(GUI, "Row_PressurePlate").BackgroundColor3 == normal).toBe(true)
		end)

		t.test(
			"개수가 상한에 찬 종류는 선택해도 아무 일도 없다(건설 모드로 들어가지 않는다)",
			function()
				local world = buildWorld()
				world.setBuildSnapshot(
					world.buildSnapshot({ Counts = { PressurePlate = Build.Limits.PerPlayerKind.PressurePlate } })
				)
				open(world)
				world.click(world.get(GUI, "Row_PressurePlate.Select"))
				expect(controller(world).getState().Selected).toBeNil()
				expect(backdrop(world).Visible).toBe(true)
				expect(barVisible(world)).toEqual({})
				world.click(world.get(GUI, "Row_Wall.Select"))
				expect(controller(world).getState().Selected).toBe("Wall")
			end
		)

		t.test(
			"F 키: 건설 모드에서는 메뉴를 다시 열지 않고 건설 모드를 끝낸다. 취소 버튼도 같다",
			function()
				local world = buildWorld()
				open(world)
				world.click(world.get(GUI, "Row_Wall.Select"))
				world.key("F")
				expect(controller(world).getState().Selected).toBeNil()
				expect(backdrop(world).Visible).toBe(false)
				expect(barVisible(world)).toEqual({})
				expect(world.heartbeatCount()).toBe(0)
				open(world)
				world.click(world.get(GUI, "Row_Wall.Select"))
				world.click(world.get(OPEN_GUI, "Mode_Cancel"))
				expect(controller(world).getState().Selected).toBeNil()
				expect(barVisible(world)).toEqual({})
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test(
			"건설 모드에서 진영이 바뀌거나 죽으면 모드·막대·조회가 모두 끝난다",
			function()
				for _, change in
					{
						function(world)
							world.setFaction("Military")
						end,
						function(world)
							world.setPhase("Dead")
						end,
					}
				do
					local world = buildWorld()
					open(world)
					world.click(world.get(GUI, "Row_Wall.Select"))
					expect(world.heartbeatCount()).toBe(1)
					change(world)
					expect(controller(world).getState().Selected).toBeNil()
					expect(barVisible(world)).toEqual({})
					expect(world.heartbeatCount()).toBe(0)
					local ghost = controller(world).getGhostView()
					expect(ghost:IsVisible()).toBe(false)
				end
			end
		)

		t.test(
			"건설 모드에서도 스냅샷을 SnapshotPollSeconds 마다 조회한다(개수·쿨다운 갱신)",
			function()
				local world = buildWorld()
				open(world)
				world.click(world.get(GUI, "Row_Wall.Select"))
				local before = getStateCount(world)
				world.step(POLL + 0.3)
				expect(getStateCount(world) > before).toBe(true)
			end
		)
	end)

	t.describe("안내 문구: PC 키 / 터치", function()
		t.test("PC: 키 이름이 Config 의 키(C·T·Y·F)로 채워진다", function()
			local world = buildWorld()
			open(world)
			expect(world.get(GUI, "Hint").Text).toBe(
				string.format(TEXT.HintPc, TEXT.KeyNames.C, TEXT.KeyNames.T, TEXT.KeyNames.Y, TEXT.KeyNames.F)
			)
		end)

		t.test("터치: 키 없는 안내 문구", function()
			local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
			open(world)
			expect(world.get(GUI, "Hint").Text).toBe(TEXT.HintTouch)
		end)
	end)

	t.describe("패널 자리", function()
		t.test(
			"창 자리는 BuildUiState.panelRect 와 같고 화면 안이며, 닫기 버튼은 터치 최소 높이 44px 이상",
			function()
				for _, case in { { 1280, 720, false }, { 360, 640, true }, { 667, 375, true } } do
					local world = buildWorld({ screen = { case[1], case[2] }, touchOnly = case[3] })
					open(world)
					local scale = world.gui(GUI):FindFirstChild("UIScale").Scale
					local view = { w = case[1] / scale, h = case[2] / scale }
					local expected = BuildUiState.panelRect(Ui.BuildMenu, view, #BuildKinds.List)
					local panel = world.get(GUI, "Panel")
					expect(panel.Position.XOffset).toBeNear(expected.x, 1e-6)
					expect(panel.Position.YOffset).toBeNear(expected.y, 1e-6)
					expect(panel.Size.XOffset).toBeNear(expected.w, 1e-6)
					expect(panel.Size.YOffset).toBeNear(expected.h, 1e-6)
					expect(expected.x >= 0 and expected.y >= 0 and expected.x + expected.w <= view.w).toBe(true)
					expect(world.get(GUI, "Close").Size.YOffset >= 44).toBe(true)
					expect(world.get(GUI, "Row_Wall.Select").Size.YOffset >= 44).toBe(true)
				end
			end
		)
	end)
end
