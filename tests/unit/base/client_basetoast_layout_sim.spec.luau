--!nonstrict
-- 8단계 기지 알림 토스트 배치 시뮬레이션 스펙. 계약: docs/stages/stage-8.md §3.10·§8(12단계: 겹침 허용치 0)·§9.2, 결정 D-207.
-- 사양: "PC·모바일 모두 지원". 실제 연결 결과(진짜 BaseController·View 가 가짜 GUI 에 놓은 줄의 위치·크기) = 순수 BaseUiState.toastRects 이고,
--   같은 세계의 진짜 스폰 위치 열기 버튼·차량 소환 열기 버튼, 그리고 진영 변경·카운트다운·포인트·상점·클랜(MapLoadingState.otherHudRects)과 겹치는 면적이 0 임을 6개 화면에서 고정한다(PC·터치).
-- 확인하지 못하는 것: 실제 렌더링·실제 기기의 안전 영역 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local BaseConfig = t.load("shared/Config/Base")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Factions = t.load("shared/Data/Factions")
	local SpawnChoiceUiState = t.load("shared/Logic/SpawnChoiceUiState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local BaseUiState = t.load("shared/Logic/BaseUiState")

	local GUI, OPEN_GUI, VEHICLE_OPEN_GUI = "BaseToast", "SpawnChoiceOpen", "VehicleSummonOpen"
	local SCREENS = {
		{ 360, 640 },
		{ 667, 375 },
		{ 844, 390 },
		{ 932, 430 },
		{ 1280, 720 },
		{ 1920, 1080 },
	}
	local MAX_VISIBLE = BaseConfig.Client.MaxVisible

	local function buildWorld(screen, touch, config)
		local world = ClientWorld.new({
			controllers = { "VehicleController", "SpawnChoiceController", "BaseController" },
			carrier = true,
			base = true,
			screen = screen,
			touchOnly = touch,
			config = config,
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

	local function fireHalves(world, count)
		for index = 1, count do
			local now = world.serverTime()
			world.fireBaseStatus({
				BaseId = "Base" .. index,
				Event = Names.BaseEvent.HalfDestroyed,
				RebuildAt = now + BaseConfig.RebuildSeconds,
				ServerTime = now,
			})
			world.stepClient(0.05)
		end
	end

	local function logical(screen, touch)
		local scale = if touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
		return { w = screen[1] / scale, h = screen[2] / scale }
	end

	-- 위치 = 가로 비율 × 화면 너비 + 오프셋 − 기준점 × 너비(차량 소환 버튼은 가운데 기준 비율 위치, 나머지는 오프셋)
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

	-- 연결부(BaseController.refreshView)가 순수 규칙에 넘기는 것과 같은 장애물: 위쪽 가운데 두 열기 버튼·진영 변경·카운트다운·왼쪽 가운데 포인트·상점·클랜 버튼
	local function hudRects(view)
		local vehicleRect = VehicleUiState.openButtonRect(Ui, view)
		local spawnRect = SpawnChoiceUiState.buttonRect(Ui.SpawnChoice, view, vehicleRect)
		local others = MapLoadingState.otherHudRects(Ui, view, #Factions.List)
		return vehicleRect,
			spawnRect,
			{
				vehicleRect,
				spawnRect,
				others.ChangeButton,
				others.Countdown,
				others.Points,
				others.ShopButton,
				others.ClanButton,
			}
	end

	local function pureRects(view, count)
		local vehicleRect, spawnRect, avoid = hudRects(view)
		return BaseUiState.toastRects(Ui.BaseToast, view, spawnRect, count, { Avoid = avoid, Slots = MAX_VISIBLE }),
			spawnRect,
			vehicleRect,
			avoid
	end

	t.describe(
		"토스트 줄 자리 = 순수 toastRects(기본: 스폰 위치 열기 버튼 아래, 모자라면 빈자리)",
		function()
			for _, touch in { false, true } do
				for _, screen in SCREENS do
					local name = screen[1] .. "x" .. screen[2] .. (if touch then " 터치" else " PC")
					t.test(
						name
							.. ": 연결 결과 = 순수 규칙·첫 줄이 보임·화면 안·서로 겹침 0·스폰 위치/차량 소환 버튼과 겹침 0",
						function()
							local world = buildWorld(screen, touch)
							fireHalves(world, MAX_VISIBLE)
							local view = logical(screen, touch)
							local pure, spawnRect, vehicleRect = pureRects(view, MAX_VISIBLE)
							expect(#pure >= 1).toBe(true) -- 계약: 모든 화면에서 첫 줄이 보인다(가로 폰 포함)

							local rows = world.toastRows()
							expect(#rows).toBe(#pure) -- 자리가 모자라면 아랫줄은 그리지 않는다
							for index, row in rows do
								local rect = rectOf(row.Frame)
								expectRect(rect, pure[index])
								expect(inside(rect, view)).toBe(true)
								expect(
									rect.w
										>= math.min(Ui.BaseToast.MinWidth, view.w - 2 * Ui.BaseToast.ScreenMargin)
											- 1e-6
								).toBe(true)
								expect(areaOf(rect, spawnRect)).toBe(0)
								expect(areaOf(rect, vehicleRect)).toBe(0)
								if index > 1 then
									expect(areaOf(rect, rectOf(rows[index - 1].Frame))).toBe(0)
								end
							end

							-- 같은 세계에 있는 진짜 열기 버튼 둘과도 겹치지 않는다(실제 인스턴스 기준)
							local spawnButton = rectOf(world.get(OPEN_GUI, "OpenButton"))
							local vehicleButton = rectOf(world.get(VEHICLE_OPEN_GUI, "OpenButton"), view.w)
							expectRect(spawnButton, spawnRect)
							for _, row in rows do
								local rect = rectOf(row.Frame)
								expect(areaOf(rect, spawnButton)).toBe(0)
								expect(areaOf(rect, vehicleButton)).toBe(0)
							end
						end
					)

					t.test(
						name
							.. ": 다른 HUD(진영 변경·카운트다운·포인트·상점·클랜)와 겹친 면적 0(허용치 0)",
						function()
							local view = logical(screen, touch)
							local pure, _, _, avoid = pureRects(view, MAX_VISIBLE)
							local total = 0
							for _, hud in avoid do
								for _, rect in pure do
									total += areaOf(rect, hud)
								end
							end
							expect(total).toBe(0)
						end
					)
				end
			end
		end
	)

	t.describe("줄 수·화면 변화", function()
		t.test(
			"토스트가 1~MaxVisible 개일 때 줄 i 의 자리는 줄 수와 상관없이 같다(위에서부터 쌓인다)",
			function()
				local world = buildWorld({ 1280, 720 }, false)
				local view = logical({ 1280, 720 }, false)
				local pure = pureRects(view, MAX_VISIBLE)
				for count = 1, MAX_VISIBLE do
					world.stepClient(BaseConfig.Client.ToastSeconds + 1)
					expect(#world.toastRows()).toBe(0)
					fireHalves(world, count)
					local rows = world.toastRows()
					expect(#rows).toBe(count)
					for index, row in rows do
						expectRect(rectOf(row.Frame), pure[index])
					end
				end
			end
		)

		t.test(
			"화면 크기가 바뀌면(카메라 ViewportSize) 줄이 새 화면 기준으로 다시 놓인다",
			function()
				local world = buildWorld({ 1280, 720 }, false)
				fireHalves(world, 2)
				world.setViewport(360, 640)
				world.flush()
				local view = logical({ 360, 640 }, false)
				local pure = pureRects(view, 2)
				local rows = world.toastRows()
				expect(#rows).toBe(#pure)
				for index, row in rows do
					expectRect(rectOf(row.Frame), pure[index])
				end
			end
		)

		t.test(
			"화면이 너무 낮아 자리가 모자라면 아랫줄은 그리지 않는다(자리 수 = 순수 규칙)",
			function()
				local world = buildWorld({ 1280, 300 }, false)
				fireHalves(world, MAX_VISIBLE)
				local pure = pureRects(logical({ 1280, 300 }, false), MAX_VISIBLE)
				expect(#pure).toBeLessThan(MAX_VISIBLE)
				expect(#world.toastRows()).toBe(#pure)
			end
		)

		t.test(
			"터치는 PC 보다 글자가 크게 보이게 배율이 적용된다(UIScale = Platform.Mobile)",
			function()
				local world = buildWorld({ 1280, 720 }, true)
				fireHalves(world, 1)
				expect(world.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
				expect(Platform.Mobile.UiScale >= Platform.Pc.UiScale).toBe(true)
				expect(world.toastRows()[1].Label.TextSize).toBe(Ui.BaseToast.TextSize)
			end
		)
	end)
end
