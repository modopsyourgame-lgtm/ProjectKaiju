--!nonstrict
-- 7b단계 스폰 위치 선택 화면 배치 시뮬레이션 스펙. 계약: docs/stages/stage-7b.md §3.7·§9.2, 결정 D-195(겹침 허용치는 12단계에서 0).
-- 사양: "PC·모바일 모두 지원". 실제 연결 결과(진짜 View 가 가짜 GUI 에 놓은 위치·크기) = 순수 SpawnChoiceUiState.buttonRect/panelRect 와 같고,
--   차량 소환 열기 버튼(진짜 VehicleController 가 같은 세계에 만든 것)·진영 변경 버튼·카운트다운·포인트·상점·클랜(MapLoadingState.otherHudRects)과 겹치는 면적이 알려진 허용치 이내임을 6개 화면에서 고정한다.
-- 확인하지 못하는 것: 실제 렌더링·실제 기기의 안전 영역 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Factions = t.load("shared/Data/Factions")
	local SpawnChoiceUiState = t.load("shared/Logic/SpawnChoiceUiState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")

	local GUI, OPEN_GUI = "SpawnChoice", "SpawnChoiceOpen"
	local VEHICLE_OPEN_GUI = "VehicleSummonOpen"
	local UI = Ui.SpawnChoice
	local TOUCH_MIN = 44

	local SCREENS = {
		{ 360, 640 },
		{ 667, 375 },
		{ 844, 390 },
		{ 932, 430 },
		{ 1280, 720 },
		{ 1920, 1080 },
	}
	-- 알려진 겹침 허용치(px², 배율 적용 전 화면 기준 다른 HUD 와 겹친 면적 합의 상한). 순수 spawnchoiceuistate.spec 의 PC 표와 같다 — 12단계 목표 0.
	-- 360x640 은 왼쪽 가운데 포인트 표시와 조금 겹친다(7b 계약 §10 위험 ⑨). 모바일(터치)은 같은 화면이 배율로 작게 보이므로 따로 고정한다.
	local KNOWN_OVERLAP = {
		pc = {
			["360x640"] = 4911,
			["667x375"] = 0,
			["844x390"] = 0,
			["932x430"] = 0,
			["1280x720"] = 0,
			["1920x1080"] = 0,
		},
		touch = {
			-- 배율 1.2 로 화면이 좁고 낮아져(예 667x375 → 556x312) 가운데 왼쪽의 상점·클랜 버튼(MapLoadingState.otherHudRects)·포인트 표시와 가로로 조금 겹친다.
			-- 실제 면적을 올림해 고정했다(12단계에서 0 으로 — 7b 계약 §10 위험 ⑨, 사용자 직접 확인 목록).
			["360x640"] = 6156,
			["667x375"] = 6143,
			["844x390"] = 5532,
			["932x430"] = 5937,
			["1280x720"] = 0,
			["1920x1080"] = 0,
		},
	}

	local function buildWorld(screen, touch)
		local world = ClientWorld.new({
			controllers = { "VehicleController", "SpawnChoiceController" },
			carrier = true,
			screen = screen,
			touchOnly = touch,
		})
		local Signal = world.loadShared("Util/Signal")
		world.controllers.DataController = {
			getProfile = function()
				return { Unlocked = {} }
			end,
			ProfileChanged = Signal.new(),
		}
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = "Military" })
		return world
	end

	local function logical(screen, touch)
		local scale = if touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
		return { w = screen[1] / scale, h = screen[2] / scale }
	end

	-- 위치 = 가로 비율 × 화면 너비(view.w) + 오프셋 − 기준점 × 너비. 차량 소환 버튼은 가운데 기준(0.5, 0.5), 스폰 선택 버튼은 왼쪽 위 오프셋이다.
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

	t.describe("열기 버튼 자리 = 순수 buttonRect(차량 소환 열기 버튼 바로 아래)", function()
		for _, touch in { false, true } do
			for _, screen in SCREENS do
				local name = screen[1] .. "x" .. screen[2] .. (if touch then " 터치" else " PC")
				t.test(
					name
						.. ": 연결 결과 = 순수 규칙·화면 안·터치 44px 이상·차량 소환 버튼과 안 겹침",
					function()
						local world = buildWorld(screen, touch)
						local view = logical(screen, touch)
						local vehicleRect = VehicleUiState.openButtonRect(Ui, view)
						local pure = SpawnChoiceUiState.buttonRect(UI, view, vehicleRect)

						local button = world.get(OPEN_GUI, "OpenButton")
						expect(button.Visible).toBe(true)
						expectRect(rectOf(button), pure)
						expect(inside(pure, view)).toBe(true)
						expect(pure.w >= TOUCH_MIN and pure.h >= TOUCH_MIN).toBe(true)
						expect(pure.x + pure.w / 2).toBeNear(view.w / 2, 1e-6) -- 가운데 정렬

						-- 같은 세계에 있는 진짜 차량 소환 열기 버튼
						local vehicleButton = world.get(VEHICLE_OPEN_GUI, "OpenButton")
						expect(vehicleButton.Visible).toBe(true)
						local actualVehicle = rectOf(vehicleButton, view.w)
						expectRect(actualVehicle, vehicleRect)
						expect(areaOf(rectOf(button), actualVehicle)).toBe(0)
						expect(button.Position.YOffset >= actualVehicle.y + actualVehicle.h).toBe(true) -- 바로 아래

						-- 다른 HUD(진영 변경·카운트다운·포인트·상점·클랜)와 겹친 면적 합이 알려진 허용치 이내
						local others = MapLoadingState.otherHudRects(Ui, view, #Factions.List)
						local overlap = 0
						for _, hud in
							{
								others.ChangeButton,
								others.Countdown,
								others.Points,
								others.ShopButton,
								others.ClanButton,
							}
						do
							overlap += areaOf(pure, hud)
						end
						expect(overlap).toBeLessThanOrEqual(
							KNOWN_OVERLAP[if touch then "touch" else "pc"][screen[1] .. "x" .. screen[2]]
						)
					end
				)
			end
		end

		t.test(
			"화면 크기가 바뀌면(카메라 ViewportSize) 버튼 자리가 새 화면 기준으로 다시 놓인다",
			function()
				local world = buildWorld({ 1280, 720 }, false)
				world.setViewport(360, 640)
				world.flush()
				local view = logical({ 360, 640 }, false)
				expectRect(
					rectOf(world.get(OPEN_GUI, "OpenButton")),
					SpawnChoiceUiState.buttonRect(UI, view, VehicleUiState.openButtonRect(Ui, view))
				)
			end
		)

		t.test(
			"사망 중에도 자리는 그대로다(차량 소환 버튼이 숨어도 옮겨 다니지 않는다)",
			function()
				local world = buildWorld({ 1280, 720 }, false)
				local before = rectOf(world.get(OPEN_GUI, "OpenButton"))
				world.setPhase("Dead")
				expect(world.get(VEHICLE_OPEN_GUI, "OpenButton").Visible).toBe(false)
				expect(world.get(OPEN_GUI, "OpenButton").Visible).toBe(true)
				expectRect(rectOf(world.get(OPEN_GUI, "OpenButton")), before)
			end
		)
	end)

	t.describe("선택 창 자리 = 순수 panelRect", function()
		for _, touch in { false, true } do
			for _, screen in SCREENS do
				local name = screen[1] .. "x" .. screen[2] .. (if touch then " 터치" else " PC")
				t.test(
					name
						.. ": 줄 수(기지 + 항모들, 항모가 없으면 안내 한 줄 더)별 패널 = 순수 규칙·화면 안",
					function()
						local world = buildWorld(screen, touch)
						local view = logical(screen, touch)
						local function expectPanel(rowCount)
							local panel = world.get(GUI, "Panel")
							local pure = SpawnChoiceUiState.panelRect(UI, view, rowCount)
							expectRect(rectOf(panel), pure)
							expect(inside(pure, view)).toBe(true)
							local scroll = world.get(GUI, "Scroll")
							expect(scroll.Size.YOffset >= 0).toBe(true)
							expect(scroll.Size.YOffset <= pure.h).toBe(true)
						end

						world.click(world.get(OPEN_GUI, "OpenButton")) -- 항모 없음: 기지 줄 1 + 안내 1
						expectPanel(2)
						for count = 1, 4 do
							local carriers = {}
							for index = 1, count do
								table.insert(
									carriers,
									world.choiceEntry({ Id = "C" .. index, OwnerName = "P" .. index })
								)
							end
							world.setChoicesResponse(world.choicesSnapshot({ Carriers = carriers }))
							world.step(2.1)
							expectPanel(1 + count)
						end
						-- 막은 화면 전체(배율 보정), 닫기 버튼 높이는 터치 최소 이상
						expect(world.get(GUI, "Backdrop").Size.XScale).toBeNear(
							1 / (if touch then Platform.Mobile.UiScale else Platform.Pc.UiScale),
							1e-9
						)
						expect(world.get(GUI, "Close").Size.YOffset >= TOUCH_MIN).toBe(true)
					end
				)
			end
		end

		t.test(
			"줄이 많아 화면 높이를 넘으면 패널이 최대 높이로 잘리고 안쪽이 스크롤한다",
			function()
				local world = buildWorld({ 667, 375 }, false)
				local carriers = {}
				for index = 1, 8 do
					table.insert(carriers, world.choiceEntry({ Id = "C" .. index }))
				end
				world.setChoicesResponse(world.choicesSnapshot({ Carriers = carriers }))
				world.click(world.get(OPEN_GUI, "OpenButton"))
				local panel = world.get(GUI, "Panel")
				expect(panel.Size.YOffset).toBeNear(375 * UI.PanelMaxHeightScale, 1e-6)
				local scroll = world.get(GUI, "Scroll")
				expect(scroll.ScrollingDirection).toBe("ScrollingDirection.Y")
				expect(scroll.AutomaticCanvasSize).toBe("AutomaticSize.Y")
			end
		)

		t.test("창은 화면 가운데, 막이 닫혀 있으면 보이지 않는다", function()
			local world = buildWorld({ 1280, 720 }, false)
			expect(world.get(GUI, "Backdrop").Visible).toBe(false)
			world.click(world.get(OPEN_GUI, "OpenButton"))
			local panel = rectOf(world.get(GUI, "Panel"))
			expect(panel.x + panel.w / 2).toBeNear(640, 1e-6)
			expect(panel.y + panel.h / 2).toBeNear(360, 1e-6)
			expect(Names.Remote.SpawnGetChoices).toBe("Spawn.GetChoices")
		end)
	end)
end
