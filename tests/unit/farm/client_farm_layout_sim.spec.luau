--!nonstrict
-- 10a단계 파밍 토스트·차고 열기 버튼·차고 창 배치 시뮬레이션 스펙. 계약: docs/stages/stage-10a.md §3.8·§8(12단계: 겹침 허용치 0)·§9, 결정 D-255.
-- 사양: "PC·모바일 모두 지원". 진짜 FarmController·View 가 가짜 GUI 에 놓은 열기 버튼·토스트 줄의 위치·크기가 순수 규칙(VehicleUiState.openButtonRect·BaseUiState.toastRects)과 같고,
--   진영 변경·카운트다운·포인트·상점·클랜(MapLoadingState.otherHudRects, 가운데 진영 선택 패널은 캐릭터가 없을 때만 떠서 제외)과 겹치는 면적이 0 임을 PC 1280x720 · 360x640 · 667x375 · 844x390(터치)에서 고정한다.
--   겹침 허용 목록은 늘리지 않는다(이 스펙은 허용치 없이 면적 0 만 본다).
-- 확인하지 못하는 것: 실제 렌더링·실제 기기의 안전 영역 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local HudCtx = require("../hud/hudctx")

return function(t)
	local expect = t.expect
	local Farm = t.load("shared/Config/Farm")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Factions = t.load("shared/Data/Factions")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local FarmUiState = t.load("shared/Logic/FarmUiState")
	local BuildUiState = t.load("shared/Logic/BuildUiState") -- 10b: 파밍 토스트의 앵커는 건설 열기 버튼 영역

	local GUI, OPEN_GUI, TOAST_GUI = "FarmGarage", "FarmGarageOpen", "FarmToast"
	-- { 너비, 높이, 터치인가 }. 열기 버튼 자리는 계약상 군인 '차량 소환' 버튼(VehicleUiState.openButtonRect)과 같다. 12단계: 허용 표 없음 — 모든 화면에서 겹침 0.
	local SCREENS = {
		{ 1280, 720, false },
		{ 360, 640, true },
		{ 667, 375, true },
		{ 844, 390, true },
	}
	local MAX_VISIBLE = Farm.Client.MaxVisible
	local CAR1 = "Civ_Vehicle_1"

	local function buildWorld(screen, touch)
		local world = ClientWorld.new({
			controllers = { "FarmController" },
			farm = true,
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

	local function rectOf(instance, viewWidth)
		local position, size = instance.Position, instance.Size
		return {
			x = position.XScale * (viewWidth or 0) + position.XOffset - (if instance.AnchorPoint ~= nil
				then instance.AnchorPoint.X
				else 0) * size.XOffset,
			y = position.YOffset,
			w = size.XOffset,
			h = size.YOffset,
		}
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

	-- 다른 HUD(안전 영역 좌표): 왼쪽 아래 열(진영 변경·포인트·상점·클랜·설정). 카운트다운은 사망 중에만 보여 살아 있는 장면에는 없다.
	local function otherRects(view)
		local others = MapLoadingState.otherHudRects(Ui, view, #Factions.List)
		return { others.ChangeButton, others.Points, others.ShopButton, others.ClanButton, others.SettingsButton }
	end

	-- 연결부(FarmController.refreshToasts)와 같은 계산: HudLayout.toastRows(살아 있는 걷는 민간인, 건설 모드 아님). 이 시험의 세계에는 BuildController 가 없어 경보 줄이 없다.
	local hudCtx, HudLayout = HudCtx.new(t)
	local function pureToasts(view, count, touch)
		local scale = if touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
		local state = { Alive = true, Seated = false, VehicleClass = nil, BuildMode = false }
		local garage = VehicleUiState.openButtonRect(Ui, view)
		local anchor = BuildUiState.openButtonRect(Ui.BuildMenu, garage)
		return HudLayout.toastRows(hudCtx, "FarmToast", view, touch, scale, state, count, MAX_VISIBLE, nil), anchor
	end

	local function fireResults(world, count)
		for _ = 1, count do
			world.fireFarmResult(world.farmResultPayload({ Kind = "Weapon", ItemId = "Wpn_Pistol_T1" }))
			world.stepClient(0.05)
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

	for _, case in SCREENS do
		local screen, touch = { case[1], case[2] }, case[3]
		local name = case[1] .. "x" .. case[2] .. (if touch then " 터치" else " PC")

		t.describe(name, function()
			t.test(
				"열기 버튼: 순수 규칙(openButtonRect)과 같은 자리·화면 안·다른 HUD 와 겹침 0(12단계: 허용 표 삭제)",
				function()
					local world = buildWorld(screen, touch)
					local view = logical(screen, touch)
					local expected = VehicleUiState.openButtonRect(Ui, view)
					local rect = rectOf(world.get(OPEN_GUI, "OpenButton"), view.w)
					expectRect(rect, expected)
					expect(inside(rect, view)).toBe(true)
					local total = 0
					for _, other in otherRects(view) do
						total += areaOf(rect, other)
					end
					expect(total).toBe(0)
				end
			)

			t.test(
				"토스트: 연결 결과 = 순수 toastRects·첫 줄이 보임·화면 안·서로·열기 버튼·다른 HUD 와 겹침 0",
				function()
					local world = buildWorld(screen, touch)
					fireResults(world, MAX_VISIBLE)
					local view = logical(screen, touch)
					local pure, anchor = pureToasts(view, MAX_VISIBLE, touch)
					expect(#pure >= 1).toBe(true) -- 모든 화면에서 첫 줄이 보인다(가로 폰 포함)
					local frames = toastFrames(world)
					expect(#frames).toBe(#pure) -- 자리가 모자라면 아랫줄은 그리지 않는다
					local total = 0
					for index, frame in frames do
						local rect = rectOf(frame)
						expectRect(rect, pure[index])
						expect(inside(rect, view)).toBe(true)
						expect(areaOf(rect, anchor)).toBe(0)
						if index > 1 then
							expect(areaOf(rect, rectOf(frames[index - 1]))).toBe(0)
						end
						for _, other in otherRects(view) do
							total += areaOf(rect, other)
						end
					end
					expect(total).toBe(0)
				end
			)

			t.test(
				"차고 창: 순수 panelRect 자리·화면 안, 꺼내기·닫기 버튼은 터치 최소 높이 44px 이상",
				function()
					local world = buildWorld(screen, touch)
					world.click(world.get(OPEN_GUI, "OpenButton"))
					local view = logical(screen, touch)
					-- 10b: 차고 탭의 창 높이 = 10a 규칙의 높이 + 탭 줄(탭 높이 + 항목 사이 간격), 화면 높이 비율 상한은 합친 값에 적용
					local base = FarmUiState.panelRect(Ui.FarmGarage, { w = view.w, h = math.huge }, 2, 0)
					local height = math.min(
						base.h + Ui.ModTab.TabHeight + Ui.FarmGarage.Padding,
						view.h * Ui.FarmGarage.PanelMaxHeightScale
					)
					local expected = { x = base.x, y = (view.h - height) / 2, w = base.w, h = height }
					local rect = rectOf(world.get(GUI, "Panel"))
					expectRect(rect, expected)
					expect(inside(rect, view)).toBe(true)
					expect(world.get(GUI, "Close").Size.YOffset >= 44).toBe(true)
					expect(world.get(GUI, "Row_" .. CAR1 .. ".Summon").Size.YOffset >= 44).toBe(true)
				end
			)
		end)
	end

	t.describe("줄 수·화면 변화", function()
		t.test(
			"토스트가 1~MaxVisible 개일 때 줄 i 의 자리는 줄 수와 상관없이 같다(위에서부터 쌓인다)",
			function()
				local world = buildWorld(SCREENS[1], false)
				local view = logical(SCREENS[1], false)
				local pure = pureToasts(view, MAX_VISIBLE, false)
				for count = 1, MAX_VISIBLE do
					world.stepClient(Farm.Client.ToastSeconds + 1)
					expect(#toastFrames(world)).toBe(0)
					fireResults(world, count)
					local frames = toastFrames(world)
					expect(#frames).toBe(count)
					for index, frame in frames do
						expectRect(rectOf(frame), pure[index])
					end
				end
			end
		)

		t.test(
			"화면 크기가 바뀌면(카메라 ViewportSize) 열기 버튼과 줄이 새 화면 기준으로 다시 놓인다",
			function()
				local world = buildWorld(SCREENS[1], false)
				fireResults(world, 2)
				world.setViewport(360, 640)
				world.flush()
				local view = logical(SCREENS[2], false)
				local pure = pureToasts(view, 2, false)
				local frames = toastFrames(world)
				expect(#frames).toBe(#pure)
				for index, frame in frames do
					expectRect(rectOf(frame), pure[index])
				end
				expectRect(rectOf(world.get(OPEN_GUI, "OpenButton"), view.w), VehicleUiState.openButtonRect(Ui, view))
			end
		)

		t.test(
			"화면이 너무 낮아 자리가 모자라면 아랫줄은 그리지 않는다(자리 수 = 순수 규칙)",
			function()
				local world = buildWorld({ 1280, 180 }, false)
				fireResults(world, MAX_VISIBLE)
				local pure = pureToasts(logical({ 1280, 180 }, false), MAX_VISIBLE, false)
				expect(#pure).toBeLessThan(MAX_VISIBLE)
				expect(#toastFrames(world)).toBe(#pure)
			end
		)
	end)
end
