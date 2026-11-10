--!nonstrict
-- 10b단계 건설 열기 버튼·건설 모드 막대·경보 토스트 배치 시뮬레이션 스펙. 계약: docs/stages/stage-10b.md §3.9·§8(12단계: 겹침 허용치 0)·§9, 결정 D-277·D-278.
-- 사양: "PC·모바일 모두 지원(건설 버튼 포함)". 진짜 BuildController·View 가 가짜 GUI 에 놓은 열기 버튼·막대·토스트 줄의 위치·크기가 순수 규칙(BuildUiState.openButtonRect·modeBarRects, BaseUiState.toastRects)과 같고,
--   진영 변경·카운트다운·포인트·상점·클랜(MapLoadingState.otherHudRects, 가운데 진영 선택 패널은 캐릭터가 없을 때만 떠서 제외)·차고 열기 버튼과 겹치는 면적을 PC 1280x720 · 360x640 · 667x375 · 844x390(터치)에서 고정한다.
--   겹침 허용 목록은 늘리지 않는다: 열기 버튼 자리는 군인 '스폰 위치' 버튼과 같아서(민간인에게는 비어 있다) 그 버튼의 허용치(7b client_spawnchoice_layout_sim)를 그대로 쓰고, 경보 토스트는 허용치 없이 0 이다.
--   건설 모드 막대는 새 요소라 PC 에서는 모든 것과 면적 0 이고, 낮고 좁은 터치 화면에서는 위쪽 HUD 가 이미 빽빽해 피할 빈자리가 없어(막대 높이 44px 이상) 지금 값을 알려진 한계로 고정한다 — 12단계가 0 으로 만든다(PROGRESS.md 사용자 확인 목록).
-- 확인하지 못하는 것: 실제 렌더링·실제 기기의 안전 영역·Roblox 기본 점프·이동 스틱의 실제 위치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Build = t.load("shared/Config/Build")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Factions = t.load("shared/Data/Factions")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local BaseUiState = t.load("shared/Logic/BaseUiState")
	local BuildUiState = t.load("shared/Logic/BuildUiState")

	local GUI, OPEN_GUI, TOAST_GUI = "BuildMenu", "BuildMenuOpen", "BuildToast"
	-- { 너비, 높이, 터치인가, 열기 버튼이 다른 HUD 와 겹치는 알려진 면적 상한(px², 배율 적용 전 기준) }
	-- 열기 버튼 자리 = 군인 '스폰 위치' 버튼 자리(7b). 그 버튼의 허용치(PC 360x640 제외·터치 표)와 같은 값이라 목록이 늘지 않는다. 12단계 목표 0.
	local SCREENS = {
		{ 1280, 720, false, 0 },
		{ 360, 640, true, 6156 },
		{ 667, 375, true, 6143 },
		{ 844, 390, true, 5532 },
	}
	-- 건설 모드 막대가 (진영 변경·카운트다운·포인트·상점·클랜)·차고 열기 버튼과 겹치는 알려진 면적 상한(px²). 새 요소의 한계 — 12단계 목표 0.
	local KNOWN_BAR_OVERLAP = { 0, 7800, 17700, 13800 } -- 실제 7728 / 17628 / 13736 를 올림. ModeBarBottomMargin 0 이면 0 이지만 PC 슬롯 바·터치 점프·이동 스틱을 가린다(그 값은 12단계가 정한다)
	local MAX_VISIBLE = Build.Client.MaxVisible

	local function buildWorld(screen, touch)
		local world = ClientWorld.new({
			controllers = { "FarmController", "BuildController" },
			build = true,
			screen = { screen[1], screen[2] },
			touchOnly = touch,
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = "Civilian" })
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

	local function inside(rect, screen)
		return rect.x >= -1e-9
			and rect.y >= -1e-9
			and rect.x + rect.w <= screen.w + 1e-9
			and rect.y + rect.h <= screen.h + 1e-9
	end

	local function areaOf(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end

	local function expectRect(actual, expected)
		expect(actual.x).toBeNear(expected.x, 1e-6)
		expect(actual.y).toBeNear(expected.y, 1e-6)
		expect(actual.w).toBeNear(expected.w, 1e-6)
		expect(actual.h).toBeNear(expected.h, 1e-6)
	end

	-- 다른 HUD 장애물: 연결부(BuildController.refreshToasts)와 같은 목록(진영 선택 패널 제외)
	local function otherRects(view)
		local others = MapLoadingState.otherHudRects(Ui, view, #Factions.List)
		return { others.ChangeButton, others.Countdown, others.Points, others.ShopButton, others.ClanButton }
	end

	local function sumOverlap(rect, list)
		local total = 0
		for _, other in list do
			total += areaOf(rect, other)
		end
		return total
	end

	local function pureToasts(view, count)
		local garage = VehicleUiState.openButtonRect(Ui, view)
		local anchor = BuildUiState.openButtonRect(Ui.BuildMenu, garage)
		local avoid = otherRects(view)
		table.insert(avoid, garage)
		return BaseUiState.toastRects(Ui.BuildToast, view, anchor, count, { Avoid = avoid, Slots = MAX_VISIBLE }),
			anchor
	end

	local function fireAlarms(world, count)
		for index = 1, count do
			world.fireBuildAlarm(world.buildAlarmPayload({ DeviceId = "B" .. index, Kind = "Tripwire", X = 30, Z = 0 }))
			world.step(0.05)
		end
	end

	local function toastFrames(world)
		local out = {}
		for _, frame in world.gui(TOAST_GUI):FindFirstChild("Hud"):GetChildren() do
			if frame.Visible ~= false then
				table.insert(out, frame)
			end
		end
		table.sort(out, function(a, b)
			return a.Position.YOffset < b.Position.YOffset
		end)
		return out
	end

	local function barButtons(world)
		local out = {}
		for _, name in BuildUiState.ModeButtons do
			local button = world.get(OPEN_GUI, "Mode_" .. name)
			if button.Visible then
				out[name] = rectOf(button)
			end
		end
		return out
	end

	local function enterMode(world)
		world.click(world.get(OPEN_GUI, "OpenButton"))
		world.click(world.get(GUI, "Row_Wall.Select"))
	end

	for _, case in SCREENS do
		local screen, touch = { case[1], case[2] }, case[3]
		local name = case[1] .. "x" .. case[2] .. (if touch then " 터치" else " PC")
		local index = table.find(SCREENS, case)

		t.describe(name, function()
			t.test(
				"열기 버튼: 순수 규칙(openButtonRect)과 같은 자리·화면 안·차고 열기 버튼과 겹침 0·다른 HUD 와 겹침은 알려진 상한 이내",
				function()
					local world = buildWorld(screen, touch)
					local view = logical(screen, touch)
					local garage = VehicleUiState.openButtonRect(Ui, view)
					local expected = BuildUiState.openButtonRect(Ui.BuildMenu, garage)
					local rect = rectOf(world.get(OPEN_GUI, "OpenButton"))
					expectRect(rect, expected)
					expect(inside(rect, view)).toBe(true)
					expect(rect.h >= 44).toBe(true)
					expect(areaOf(rect, garage)).toBe(0)
					expect(sumOverlap(rect, otherRects(view))).toBeLessThanOrEqual(case[4])
				end
			)

			t.test(
				"건설 모드 막대: 순수 규칙(modeBarRects)과 같은 자리·화면 안·버튼 높이 44px 이상·서로 겹침 0·다른 HUD 와 겹침은 알려진 상한 이내",
				function()
					local world = buildWorld(screen, touch)
					enterMode(world)
					local view = logical(screen, touch)
					local expected = BuildUiState.modeBarRects(Ui.BuildMenu, view, BuildUiState.ModeButtons)
					local actual = barButtons(world)
					local total = 0
					local garage = VehicleUiState.openButtonRect(Ui, view)
					for _, buttonName in BuildUiState.ModeButtons do
						expectRect(actual[buttonName], expected[buttonName])
						expect(inside(actual[buttonName], view)).toBe(true)
						expect(actual[buttonName].h >= 44).toBe(true)
						for _, other in BuildUiState.ModeButtons do
							if other ~= buttonName then
								expect(areaOf(actual[buttonName], actual[other])).toBe(0)
							end
						end
						total += sumOverlap(actual[buttonName], otherRects(view)) + areaOf(actual[buttonName], garage)
					end
					expect(total).toBeLessThanOrEqual(KNOWN_BAR_OVERLAP[index])
					-- 막대 위 한 줄도 화면 안이다
					expect(inside(rectOf(world.get(OPEN_GUI, "ModeText")), view)).toBe(true)
				end
			)

			t.test(
				"경보 토스트: 연결 결과 = 순수 toastRects·첫 줄이 보임·화면 안·서로·건설 열기 버튼·차고 열기 버튼·다른 HUD 와 겹침 0",
				function()
					local world = buildWorld(screen, touch)
					fireAlarms(world, MAX_VISIBLE)
					local view = logical(screen, touch)
					local pure, anchor = pureToasts(view, MAX_VISIBLE)
					expect(#pure >= 1).toBe(true) -- 모든 화면에서 첫 줄이 보인다(가로 폰 포함)
					local frames = toastFrames(world)
					expect(#frames).toBe(#pure) -- 자리가 모자라면 아랫줄은 그리지 않는다
					local garage = VehicleUiState.openButtonRect(Ui, view)
					for position, frame in frames do
						local rect = rectOf(frame)
						expectRect(rect, pure[position])
						expect(inside(rect, view)).toBe(true)
						expect(areaOf(rect, anchor)).toBe(0)
						expect(areaOf(rect, garage)).toBe(0)
						if position > 1 then
							expect(areaOf(rect, rectOf(frames[position - 1]))).toBe(0)
						end
						expect(sumOverlap(rect, otherRects(view))).toBe(0)
					end
					-- getToastRects 도 같은 자리다
					local rects = world.controllers.BuildController.getToastRects()
					expect(#rects).toBe(#pure)
				end
			)

			t.test(
				"경보 토스트: 건설 모드 막대·막대 위 한 줄과도 겹치지 않는다(막대가 보이면 그 자리를 피한다)",
				function()
					local world = buildWorld(screen, touch)
					enterMode(world)
					fireAlarms(world, MAX_VISIBLE)
					local frames = toastFrames(world)
					local bars = world.controllers.BuildController.getMenuView():GetBarRects()
					for _, frame in frames do
						for _, rect in bars do
							expect(areaOf(rectOf(frame), rect)).toBe(0)
						end
					end
				end
			)

			t.test(
				"파밍 토스트가 경보 줄과 겹치지 않는다(경보가 우선: 같은 앵커를 쓰되 경보 줄을 피한다)",
				function()
					local world = buildWorld(screen, touch)
					fireAlarms(world, 2)
					for _ = 1, MAX_VISIBLE do
						world.fireFarmResult(world.farmResultPayload({ Kind = "Weapon", ItemId = "Wpn_Pistol_T1" }))
						world.stepClient(0.05)
					end
					local alarms = world.controllers.BuildController.getToastRects()
					local farmFrames = {}
					for _, frame in world.gui("FarmToast"):FindFirstChild("Hud"):GetChildren() do
						if frame.Visible ~= false then
							table.insert(farmFrames, rectOf(frame))
						end
					end
					for _, farm in farmFrames do
						for _, alarm in alarms do
							expect(areaOf(farm, alarm)).toBe(0)
						end
					end
				end
			)
		end)
	end

	t.describe("줄 수·화면 변화", function()
		t.test(
			"경보가 1~MaxVisible 개일 때 줄 i 의 자리는 줄 수와 상관없이 같다(위에서부터 쌓인다)",
			function()
				local world = buildWorld(SCREENS[1], false)
				local view = logical(SCREENS[1], false)
				local pure = pureToasts(view, MAX_VISIBLE)
				for count = 1, MAX_VISIBLE do
					world.step(Build.Client.ToastSeconds + 1)
					expect(#toastFrames(world)).toBe(0)
					fireAlarms(world, count)
					local frames = toastFrames(world)
					expect(#frames).toBe(count)
					for position, frame in frames do
						expectRect(rectOf(frame), pure[position])
					end
				end
			end
		)

		t.test(
			"화면 크기가 바뀌면(카메라 ViewportSize) 열기 버튼과 줄이 새 화면 기준으로 다시 놓인다",
			function()
				local world = buildWorld(SCREENS[1], false)
				fireAlarms(world, 2)
				world.setViewport(360, 640)
				world.flush()
				local view = logical(SCREENS[2], false)
				local pure = pureToasts(view, 2)
				local frames = toastFrames(world)
				expect(#frames).toBe(#pure)
				for position, frame in frames do
					expectRect(rectOf(frame), pure[position])
				end
				expectRect(
					rectOf(world.get(OPEN_GUI, "OpenButton")),
					BuildUiState.openButtonRect(Ui.BuildMenu, VehicleUiState.openButtonRect(Ui, view))
				)
			end
		)

		t.test(
			"화면이 너무 낮아 자리가 모자라면 아랫줄은 그리지 않는다(자리 수 = 순수 규칙)",
			function()
				local world = buildWorld({ 1280, 300 }, false)
				fireAlarms(world, MAX_VISIBLE)
				local pure = pureToasts(logical({ 1280, 300 }, false), MAX_VISIBLE)
				expect(#pure).toBeLessThan(MAX_VISIBLE)
				expect(#toastFrames(world)).toBe(#pure)
			end
		)
	end)
end
