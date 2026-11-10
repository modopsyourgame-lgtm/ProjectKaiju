--!nonstrict
-- 11단계 무전 버튼·패널 배치 시뮬레이션 스펙. 계약: docs/stages/stage-11.md §3.8·§8·§9.2(12단계는 서 있을 때 HUD 겹침 0 을 유지), 결정 D-300.
-- 사양: "PC 와 모바일 모두 지원(무전 송신 버튼 포함)". 진짜 RadioController·RadioButtonView·RadioPanelView 가 가짜 GUI 에 놓은 버튼·패널의 위치·크기가 순수 규칙(RadioUiState.buttonRect·panelRect)과 같고,
--   서 있을 때의 모든 HUD(진영 변경·카운트다운·포인트·상점·클랜 버튼 = MapLoadingState.otherHudRects, 차고 열기·건설 열기 버튼, 터치는 전투 버튼 3개와 점프·이동 스틱 예약 영역)와 겹치는 면적이 0 임을
--   PC 1280x720 · 터치 360x640 · 667x375 · 844x390 에서 고정한다. 새 겹침 허용치는 만들지 않는다(허용 목록 없음).
-- 확인하지 못하는 것: 실제 렌더링·실제 기기의 안전 영역·Roblox 기본 점프·이동 스틱의 실제 위치 → PROGRESS.md 의 사용자 직접 확인 목록. 탑승 중 HUD 와의 겹침은 12단계.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Radio = t.load("shared/Config/Radio")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Factions = t.load("shared/Data/Factions")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local RadioUiState = t.load("shared/Logic/RadioUiState")

	local BUTTON_GUI, PANEL_GUI = "RadioButton", "RadioPanel"
	local SCREENS = {
		{ 1280, 720, false },
		{ 360, 640, true },
		{ 667, 375, true },
		{ 844, 390, true },
	}

	local function newWorld(screen, touch, snapshotFields)
		local world = ClientWorld.new({
			controllers = { "RadioController" },
			radio = true,
			projectile = true,
			screen = { screen[1], screen[2] },
			touchOnly = touch,
		})
		world.player.UserId = 7
		world.setRadioFaction("Civilian")
		world.setRadioPhase("Alive")
		local fields = { Frequency = 300, FrequencyCount = 2, Target = "Frequency" }
		for key, value in snapshotFields or {} do
			fields[key] = value
		end
		world.setRadioSnapshot(world.radioSnapshot(fields))
		world.boot()
		return world
	end

	local function logical(screen, touch)
		local scale = if touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
		return { w = screen[1] / scale, h = screen[2] / scale }
	end

	local function rectOf(instance)
		local position, size = instance.Position, instance.Size
		return { x = position.XOffset, y = position.YOffset, w = size.XOffset, h = size.YOffset }
	end

	local function inside(rect, view)
		return rect.x >= -1e-9
			and rect.y >= -1e-9
			and rect.x + rect.w <= view.w + 1e-9
			and rect.y + rect.h <= view.h + 1e-9
	end

	local function areaOf(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end

	-- 서 있을 때 화면에 있는 다른 HUD 전부(컨트롤러와 따로, 순수 모듈로 직접 계산한다). 진영 선택 패널은 캐릭터가 없을 때만 떠서 제외.
	local function hudRects(view, touch)
		local garage = VehicleUiState.openButtonRect(Ui, view)
		local others = MapLoadingState.otherHudRects(Ui, view, #Factions.List)
		local list = {
			garage,
			BuildUiState.openButtonRect(Ui.BuildMenu, garage),
			others.ChangeButton,
			others.Countdown,
			others.Points,
			others.ShopButton,
			others.ClanButton,
		}
		if touch then
			-- 전투 터치 버튼 3개: 컨트롤러와 같게 다른 HUD 만 피하도록 계산한다(점프·이동 스틱 예약 영역은 buttonRect 의 reserves 로 따로 간다)
			local buttons = CombatUiState.touchLayout(Ui.Combat, view, table.clone(list))
			table.insert(list, buttons.Fire)
			table.insert(list, buttons.Reload)
			table.insert(list, buttons.Switch)
		end
		local reserved = CombatUiState.reservedRects(Ui.Combat, view)
		table.insert(list, reserved.Jump)
		table.insert(list, reserved.Thumbstick)
		return list
	end

	for _, case in SCREENS do
		local screen, touch = { case[1], case[2] }, case[3]
		local name = case[1] .. "x" .. case[2] .. (if touch then " 터치" else " PC")

		t.describe(name, function()
			t.test(
				"무전 버튼: 순수 규칙(buttonRect)과 같은 자리·화면 안·터치 최소 크기·모든 HUD 와 겹침 0",
				function()
					local world = newWorld(screen, touch)
					local view = logical(screen, touch)
					local rect = rectOf(world.get(BUTTON_GUI, "Button"))
					local list = hudRects(view, touch)
					local reserved = CombatUiState.reservedRects(Ui.Combat, view)
					local expected, free = RadioUiState.buttonRect(Ui.Radio, view, touch, list, {
						Jump = reserved.Jump,
						Thumbstick = reserved.Thumbstick,
					})
					expect(free).toBe(true)
					expect(rect.x).toBeNear(expected.x, 1e-6)
					expect(rect.y).toBeNear(expected.y, 1e-6)
					expect(rect.w).toBeNear(expected.w, 1e-6)
					expect(rect.h).toBeNear(expected.h, 1e-6)
					expect(inside(rect, view)).toBe(true)
					expect(rect.w >= 44 and rect.h >= 44).toBe(true)
					for index, other in list do
						expect(areaOf(rect, other)).toBe(0)
						expect(index > 0).toBe(true)
					end
				end
			)

			t.test("버튼 크기 = Config.Ui.Radio(터치 TouchButtonSize·PC PcButtonSize)", function()
				local world = newWorld(screen, touch)
				local rect = rectOf(world.get(BUTTON_GUI, "Button"))
				local size = if touch then Ui.Radio.TouchButtonSize else Ui.Radio.PcButtonSize
				expect(rect.w).toBe(size[1])
				expect(rect.h).toBe(size[2])
			end)

			t.test(
				"패널: 순수 규칙(panelRect)과 같은 폭·가운데 정렬·화면 안, 높이는 화면 한도 이내",
				function()
					local world = newWorld(screen, touch)
					world.input.tap(Radio.Client.PanelKey)
					if touch then
						local button = world.get(BUTTON_GUI, "Button")
						world.releaseButton(button, world.pressButton(button))
					end
					local view = logical(screen, touch)
					local rect = rectOf(world.get(PANEL_GUI, "Panel"))
					expect(inside(rect, view)).toBe(true)
					local expected = RadioUiState.panelRect(Ui.Radio, view, rect.h) -- 높이는 내용에 따라 달라 내용 높이 = 자기 높이로 역산
					expect(rect.w).toBeNear(expected.w, 1e-6)
					expect(rect.x).toBeNear((view.w - rect.w) / 2, 1e-6)
					expect(rect.y).toBeNear((view.h - rect.h) / 2, 1e-6)
					expect(rect.h <= view.h * Ui.Radio.PanelMaxHeightScale + 1e-6).toBe(true)
					-- 닫기 버튼과 스크롤 영역도 패널 안
					local scroll = world.get(PANEL_GUI, "Scroll")
					expect(scroll.Size.YOffset >= 0).toBe(true)
					expect(scroll.Size.YOffset <= rect.h).toBe(true)
					expect(world.get(PANEL_GUI, "Close").Size.YOffset >= 44).toBe(true)
				end
			)
		end)
	end

	t.describe("화면 변화·진영·정리", function()
		t.test(
			"화면 크기가 바뀌면(카메라 ViewportSize) 버튼이 새 화면 기준 자리로 다시 놓인다",
			function()
				local world = newWorld(SCREENS[1], false)
				world.setViewport(360, 640)
				world.flush()
				local view = logical(SCREENS[2], false)
				local list = hudRects(view, false)
				local reserved = CombatUiState.reservedRects(Ui.Combat, view)
				local expected = RadioUiState.buttonRect(
					Ui.Radio,
					view,
					false,
					list,
					{ Jump = reserved.Jump, Thumbstick = reserved.Thumbstick }
				)
				local rect = rectOf(world.get(BUTTON_GUI, "Button"))
				expect(rect.x).toBeNear(expected.x, 1e-6)
				expect(rect.y).toBeNear(expected.y, 1e-6)
			end
		)

		t.test(
			"군인(고정 주파수)·클랜 채널이 있는 패널도 화면 안에 들어가고 스크롤로 모두 닿는다",
			function()
				local world = newWorld(SCREENS[3], true, {
					Faction = "Civilian",
					HasClan = true,
					ClanChannels = {
						{ Id = "Ch1", Name = "본부" },
						{ Id = "Ch2", Name = "정찰" },
						{ Id = "Ch3", Name = "보급" },
					},
					ClanChannelId = "Ch1",
					ClanCount = 3,
					Target = "Clan",
				})
				local button = world.get(BUTTON_GUI, "Button")
				world.releaseButton(button, world.pressButton(button))
				local view = logical(SCREENS[3], true)
				local rect = rectOf(world.get(PANEL_GUI, "Panel"))
				expect(inside(rect, view)).toBe(true)
				local scroll = world.get(PANEL_GUI, "Scroll")
				expect(scroll.CanvasSize.YOffset > scroll.Size.YOffset).toBe(true) -- 낮은 화면은 안쪽이 스크롤된다
				expect(scroll.CanvasSize.YOffset).toBe(world.get(PANEL_GUI, "Body").Size.YOffset)
			end
		)

		t.test("모든 ScreenGui 는 ResetOnSpawn = false", function()
			local world = newWorld(SCREENS[1], false)
			for _, guiName in { BUTTON_GUI, PANEL_GUI } do
				expect(world.gui(guiName).ResetOnSpawn).toBe(false)
			end
		end)

		t.test(
			"진영이 바뀌어도(서 있을 때) 버튼 자리는 HUD 와 겹치지 않는다: 같은 화면의 같은 자리",
			function()
				local world = newWorld(SCREENS[2], true)
				local before = rectOf(world.get(BUTTON_GUI, "Button"))
				world.setRadioFaction("Military")
				world.fireRadioState(world.radioSnapshot({
					Faction = "Military",
					Frequency = Radio.Frequency.Military,
					FrequencyCount = 3,
					Target = "Frequency",
				}))
				local after = rectOf(world.get(BUTTON_GUI, "Button"))
				expect(after.x).toBe(before.x)
				expect(after.y).toBe(before.y)
			end
		)
	end)
end
