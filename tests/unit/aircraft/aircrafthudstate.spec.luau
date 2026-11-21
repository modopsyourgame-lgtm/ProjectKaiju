--!nonstrict
-- 6c단계 air-logic: Logic/AircraftHudState(항공 HUD 표시 규칙·문자열·터치 버튼/알약 배치). 계약: docs/stages/stage-6c.md §3.4·§9.2, 결정 D-167.
-- 사양 문장 "PC·모바일 모두 지원": 항공기 운전석에서만 보이고, PC 는 키 안내(기종별), 터치는 100px 이상 버튼(상승·하강·무기 전환 — 슬롯 2개 이상일 때)이 점프·이동 스틱과 겹치지 않는다.
local HudCtx = require("../hud/hudctx")

return function(t)
	local HudConfig = t.load("shared/Config/Hud")
	local expect = t.expect
	local Hud = t.load("shared/Logic/AircraftHudState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Aircraft = t.load("shared/Config/Aircraft")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local TableUtil = t.load("shared/Util/TableUtil")

	local S = Strings.Aircraft
	local H = Ui.AircraftHud
	local KEYS = Aircraft.Client.Keys

	t.describe("HUD 상태 compute", function()
		local function input(extra)
			local result = {
				Role = "Driver",
				FlightModel = "FixedWing",
				Speed = 100,
				Altitude = 150,
				Grounded = false,
				IsTouch = false,
				SlotCount = 2,
				SpeedDisplayScale = VehicleConfig.Client.SpeedDisplayScale,
				Cfg = Aircraft,
				Strings = Strings,
			}
			for key, value in extra or {} do
				result[key] = if value == "<nil>" then nil else value
			end
			return result
		end

		t.test(
			"보이는 조건: 운전석 + 항공기(FixedWing·Rotary). 승객·좌석 없음·지상 차량·함선은 숨김",
			function()
				expect(Hud.compute(input()).Visible).toBe(true)
				expect(Hud.compute(input({ FlightModel = "Rotary" })).Visible).toBe(true)
				local hidden = {
					{ Role = "Passenger" },
					{ Role = "<nil>" },
					{ FlightModel = "<nil>" },
					{ FlightModel = "Ship" },
				}
				for _, extra in hidden do
					local vm = Hud.compute(input(extra))
					expect(vm.Visible).toBe(false)
					expect(vm.UpDownVisible).toBe(false)
					expect(vm.SwitchVisible).toBe(false)
					expect(vm.HintVisible).toBe(false)
					expect(vm.CeilingWarn).toBe(false)
				end
				-- 숨겨져 있어도 터치·고도 경고 조건이 참이어도 아무것도 안 켜진다
				local vm = Hud.compute(input({ Role = "Passenger", IsTouch = true, Altitude = 10000 }))
				expect(vm.UpDownVisible).toBe(false)
				expect(vm.CeilingWarn).toBe(false)
			end
		)

		t.test(
			"StatusText = 고도·대기 속도(반올림, 속도는 SpeedDisplayScale 곱), nil·비유한은 0",
			function()
				expect(Hud.compute(input({ Altitude = 150.4, Speed = 99.5 })).StatusText).toBe(
					string.format(S.Status, 150, 100)
				)
				expect(Hud.compute(input({ Altitude = 150.5, Speed = 99.4 })).StatusText).toBe(
					string.format(S.Status, 151, 99)
				)
				expect(Hud.compute(input({ Altitude = -3.2, Speed = 0 })).StatusText).toBe(
					string.format(S.Status, -3, 0)
				)
				expect(Hud.compute(input({ Altitude = "<nil>", Speed = "<nil>" })).StatusText).toBe(
					string.format(S.Status, 0, 0)
				)
				expect(Hud.compute(input({ Altitude = 0 / 0, Speed = math.huge })).StatusText).toBe(
					string.format(S.Status, 0, 0)
				)
				expect(Hud.compute(input({ Altitude = 1e12, Speed = -1e12 })).StatusText).toBe(
					string.format(S.Status, 999999, -999999)
				)
				expect(Hud.compute(input({ Speed = 50, SpeedDisplayScale = 3.6 })).StatusText).toBe(
					string.format(S.Status, 150, 180)
				)
				expect(Hud.compute(input({ Speed = 50, SpeedDisplayScale = 0 / 0 })).StatusText).toBe(
					string.format(S.Status, 150, 50)
				)
			end
		)

		t.test("StateText: Grounded 가 true 일 때만 '지상', 그 밖(false·nil)은 '비행 중'", function()
			expect(Hud.compute(input({ Grounded = true })).StateText).toBe(S.StateGround)
			expect(Hud.compute(input({ Grounded = false })).StateText).toBe(S.StateAir)
			expect(Hud.compute(input({ Grounded = "<nil>" })).StateText).toBe(S.StateAir)
		end)

		t.test(
			"고도 경고: 고도 >= MaxHeight - WarnMargin(경계 포함)일 때만, 고도를 모르면 없음",
			function()
				local threshold = Aircraft.Altitude.MaxHeight - Aircraft.Altitude.WarnMargin
				expect(Hud.compute(input({ Altitude = threshold })).CeilingWarn).toBe(true)
				expect(Hud.compute(input({ Altitude = threshold - 0.01 })).CeilingWarn).toBe(false)
				expect(Hud.compute(input({ Altitude = Aircraft.Altitude.MaxHeight + 10 })).CeilingWarn).toBe(true)
				expect(Hud.compute(input({ Altitude = "<nil>" })).CeilingWarn).toBe(false)
				expect(Hud.compute(input({ Altitude = 0 / 0 })).CeilingWarn).toBe(false)
				expect(Hud.compute(input()).CeilingText).toBe(S.CeilingWarning)
			end
		)

		t.test(
			"터치: 상승/하강 버튼(기종별 문구)은 터치에서만, 무기 전환은 터치 + 슬롯 2개 이상에서만",
			function()
				local fixed = Hud.compute(input({ IsTouch = true }))
				expect(fixed.UpDownVisible).toBe(true)
				expect(fixed.UpText).toBe(S.UpFixedWing)
				expect(fixed.DownText).toBe(S.DownFixedWing)
				expect(fixed.SwitchVisible).toBe(true)
				expect(fixed.SwitchText).toBe(S.SwitchButton)
				local rotary = Hud.compute(input({ IsTouch = true, FlightModel = "Rotary" }))
				expect(rotary.UpText).toBe(S.UpRotary)
				expect(rotary.DownText).toBe(S.DownRotary)
				for slots, expected in { [0] = false, [1] = false, [2] = true, [3] = true } do
					expect(Hud.compute(input({ IsTouch = true, SlotCount = slots })).SwitchVisible).toBe(expected)
				end
				expect(Hud.compute(input({ IsTouch = false })).UpDownVisible).toBe(false)
				expect(Hud.compute(input({ IsTouch = false })).SwitchVisible).toBe(false)
				expect(Hud.compute(input({ IsTouch = true, SlotCount = "<nil>" })).SwitchVisible).toBe(false)
			end
		)

		t.test("PC: 안내는 PC 에서만 보이고 기종별 문구에 키 표시 이름이 들어간다", function()
			local fixed = Hud.compute(input())
			expect(fixed.HintVisible).toBe(true)
			expect(fixed.HintText).toBe(string.format(S.HintFixedWing, "Space", "Ctrl", "X", "1", "2"))
			local rotary = Hud.compute(input({ FlightModel = "Rotary" }))
			expect(rotary.HintText).toBe(string.format(S.HintRotary, "Shift", "Ctrl", "X", "1", "2"))
			expect(fixed.HintText ~= rotary.HintText).toBe(true)
			expect(Hud.compute(input({ IsTouch = true })).HintVisible).toBe(false)
		end)

		t.test(
			"PC 전투기 키: 폭격기는 폭격기 안내(기울여 선회·놓으면 수평), 전투기는 연속 롤 안내. 기수 키는 Fighter.Keys",
			function()
				local keys = Aircraft.Fighter.Keys
				local function label(key)
					return S.KeyNames[key] or key
				end
				local args = { label(keys.NoseUp[1]), label(keys.NoseDown[1]), "X", "1", "2" }
				local fighter = Hud.compute(input({ FighterKeys = true }))
				expect(fighter.HintText).toBe(string.format(S.HintFighterKeyboard, table.unpack(args)))
				local bomber = Hud.compute(input({ FighterKeys = true, Bomber = true }))
				expect(bomber.HintText).toBe(string.format(S.HintBomberKeyboard, table.unpack(args)))
				expect(bomber.HintText ~= fighter.HintText).toBe(true)
				expect(string.find(bomber.HintText, "연속 롤", 1, true)).toBeNil()
				-- 전투기 키가 꺼져 있으면(설정) 폭격기도 기존 고정익 안내
				local plain = Hud.compute(input({ Bomber = true }))
				expect(plain.HintText).toBe(string.format(S.HintFixedWing, "Space", "Ctrl", "X", "1", "2"))
			end
		)

		t.test(
			"키 표시 이름: KeyNames 에 없으면 키 이름 그대로, 설정 키를 바꾸면 안내도 따라간다",
			function()
				local cfg = TableUtil.deepCopy(Aircraft)
				cfg.Client.Keys.Ascend = "F5"
				cfg.Client.Keys.Exit = "E"
				cfg.Client.Keys.Slot = { "Four", "LeftShift" } -- Four 는 KeyNames 에 없는 이름(그대로 표시), LeftShift 는 있는 이름
				local vm = Hud.compute(input({ Cfg = cfg }))
				expect(vm.HintText).toBe(string.format(S.HintFixedWing, "F5", "Ctrl", "E", "Four", "Shift"))
				expect(vm.ExitKey).toBe("E")
			end
		)

		t.test("ExitKey = Config.Aircraft.Client.Keys.Exit(숨겨져 있어도 같다)", function()
			expect(Hud.compute(input()).ExitKey).toBe(KEYS.Exit)
			expect(Hud.compute(input({ Role = "<nil>" })).ExitKey).toBe(KEYS.Exit)
		end)

		t.test(
			"설정 오류(Strings 키 누락·슬롯 키 2개 미만·Keys 누락)는 오류, 입력은 바뀌지 않는다",
			function()
				local strings = TableUtil.deepCopy(Strings)
				strings.Aircraft.HintRotary = nil
				expect(function()
					Hud.compute(input({ Strings = strings }))
				end).toThrow("HintRotary")
				local missing = TableUtil.deepCopy(Strings)
				missing.Aircraft = nil
				expect(function()
					Hud.compute(input({ Strings = missing }))
				end).toThrow("Aircraft")
				local cfg = TableUtil.deepCopy(Aircraft)
				cfg.Client.Keys.Slot = { "One" }
				expect(function()
					Hud.compute(input({ Cfg = cfg }))
				end).toThrow("Slot")
				local noExit = TableUtil.deepCopy(Aircraft)
				noExit.Client.Keys.Exit = nil
				expect(function()
					Hud.compute(input({ Cfg = noExit }))
				end).toThrow("Exit")
				local original = input()
				Hud.compute(original)
				expect(original.Altitude).toBe(150)
			end
		)
	end)

	t.describe("VehicleUiState.hudCompute 의 ExitKey(6a 운전 HUD 의 PC 하차 안내)", function()
		local function hud(exitKey)
			return VehicleUiState.hudCompute({
				Role = "Driver",
				SpeedStuds = 10,
				Health = 50,
				MaxHealth = 100,
				IsTouch = false,
				Cfg = VehicleConfig,
				Ui = Ui.VehicleHud,
				Strings = Strings,
				ExitKey = exitKey,
			})
		end

		t.test("ExitKey 가 없으면 6a 와 같게 Space, 있으면 그 키(표시 이름)로 안내한다", function()
			expect(hud(nil).HintText).toBe(
				string.format(Strings.Vehicle.HintPc, Strings.Vehicle.KeyNames.Space or "Space")
			)
			expect(hud("X").HintText).toBe(string.format(Strings.Vehicle.HintPc, Strings.Vehicle.KeyNames.X or "X"))
			expect(hud("F11").HintText).toBe(string.format(Strings.Vehicle.HintPc, "F11")) -- 표시 이름이 없으면 키 이름 그대로
			expect(hud("").HintText).toBe(hud(nil).HintText) -- 빈 문자열은 없는 것으로
		end)
	end)

	t.describe("터치 버튼·알약 배치 layout", function()
		local SCREENS = {
			{ w = 360, h = 640 },
			{ w = 667, h = 375 },
			{ w = 844, h = 390 },
			{ w = 932, h = 430 },
			{ w = 1280, h = 720 },
			{ w = 1920, h = 1080 },
		}
		local RESERVES = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }

		local function inside(rect, screen)
			return rect.x >= 0
				and rect.y >= 0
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
		-- 두 사각형 사이 거리(맨해튼식: 가로 틈 + 세로 틈, 겹치면 0). 한 변을 맞대고 틈이 g 이면 g
		local function separation(a, b)
			local dx = math.max(0, math.max(a.x, b.x) - math.min(a.x + a.w, b.x + b.w))
			local dy = math.max(0, math.max(a.y, b.y) - math.min(a.y + a.h, b.y + b.h))
			return dx + dy
		end
		local function reserveRects(screen)
			local reserved = CombatUiState.reservedRects(Ui.Combat, screen)
			return { reserved.Jump, reserved.Thumbstick }
		end

		-- AircraftHudView 가 쓰는 avoid 와 같은 것(12단계): HudLayout.vehicleStack 의 UpperAvoid = 고정 HUD(왼쪽 아래 열·열기 버튼 줄·무전·위쪽 모서리) + 6a 운전 HUD + 6b 무기 HUD 결과 영역.
		-- 안전 영역 보정 없이(noInset) View 가 그리는 좌표 그대로 비교한다.
		local ctx, HudLayout = HudCtx.new(t, { noInset = true })
		local function avoidFor(screen, isTouch)
			return HudLayout.vehicleStack(ctx, screen, isTouch, 1).UpperAvoid
		end

		local function visibleRects(layout, isTouch)
			if isTouch then
				return { layout.Up, layout.Down, layout.Switch, layout.Status, layout.State }
			end
			return { layout.Status, layout.State, layout.Hint }
		end

		for _, screen in SCREENS do
			local name = screen.w .. "x" .. screen.h

			t.test(
				name
					.. " 터치: 화면 안·서로 겹치지 않음·점프/이동 스틱 영역과 겹치지 않음(다른 HUD 를 avoid 로 줘도), PC 안내는 0 크기",
				function()
					local layout = Hud.layout(Ui, screen, true, RESERVES, avoidFor(screen, true))
					local rects = visibleRects(layout, true)
					for index, rect in rects do
						expect(inside(rect, screen)).toBe(true)
						for other = index + 1, #rects do
							expect(areaOf(rect, rects[other])).toBe(0)
						end
					end
					for _, rect in { layout.Up, layout.Down, layout.Switch } do
						for _, reserved in reserveRects(screen) do
							expect(CombatUiState.overlaps(rect, reserved)).toBe(false)
						end
					end
					expect(layout.Hint).toEqual({ x = 0, y = 0, w = 0, h = 0 })
				end
			)

			t.test(
				name
					.. " 터치: 버튼은 MinButtonPx(44) 이상, 크기는 Config 그대로(알약만 너비를 화면에 맞춘다)",
				function()
					local layout = Hud.layout(Ui, screen, true, RESERVES, avoidFor(screen, true))
					for _, rect in { layout.Up, layout.Down, layout.Switch } do
						expect(rect.w).toBeGreaterThanOrEqual(HudConfig.MinButtonPx)
						expect(rect.h).toBeGreaterThanOrEqual(HudConfig.MinButtonPx)
					end
					expect(layout.Up.w).toBe(H.UpDownButtonSize[1])
					expect(layout.Down.h).toBe(H.UpDownButtonSize[2])
					expect(layout.Switch.w).toBe(H.SwitchButtonSize[1])
					expect(layout.Status.w).toBe(math.min(H.StatusSize[1], screen.w - 2 * H.TouchMargin))
					expect(layout.Status.h).toBe(H.StatusSize[2])
					expect(layout.State.h).toBe(H.StateSize[2])
				end
			)

			t.test(
				name
					.. " 터치: 상승·하강·전환은 한 덩어리(서로 TouchGap 이내로 붙음)이고 왼쪽 위 Roblox 메뉴 자리를 피한다",
				function()
					local layout = Hud.layout(Ui, screen, true, RESERVES, avoidFor(screen, true))
					-- 상승↔하강: 한 변을 맞대고 간격이 TouchGap 이내(번갈아 눌러야 하는 두 버튼)
					expect(separation(layout.Up, layout.Down)).toBeLessThanOrEqual(H.TouchGap + 1e-9)
					-- 전환은 상승 또는 하강 가까이(흩어지지 않게)
					expect(math.min(separation(layout.Switch, layout.Up), separation(layout.Switch, layout.Down))).toBeLessThanOrEqual(
						H.TouchGap + 1e-9
					)
					local menu = { x = 0, y = 0, w = H.MenuReserve[1], h = H.MenuReserve[2] }
					for _, rect in { layout.Up, layout.Down, layout.Switch } do
						expect(areaOf(rect, menu)).toBe(0)
					end
				end
			)

			t.test(name .. " 터치: 다른 HUD(avoid)와의 겹침 0(12단계: 허용 표 삭제)", function()
				local avoid = avoidFor(screen, true)
				local layout = Hud.layout(Ui, screen, true, RESERVES, avoid)
				local total = 0
				for _, rect in visibleRects(layout, true) do
					for _, other in avoid do
						total += areaOf(rect, other)
					end
				end
				expect(total).toBe(0)
			end)

			t.test(
				name
					.. " PC: 터치 버튼은 0 크기, 알약·안내는 화면 안에서 서로 겹치지 않고 다른 HUD 와도 겹침 0(너비 1000 이상 PC 창)",
				function()
					local avoid = avoidFor(screen, false)
					local layout = Hud.layout(Ui, screen, false, RESERVES, avoid)
					for _, rect in { layout.Up, layout.Down, layout.Switch } do
						expect(rect).toEqual({ x = 0, y = 0, w = 0, h = 0 })
					end
					local rects = visibleRects(layout, false)
					local total = 0
					for index, rect in rects do
						expect(inside(rect, screen)).toBe(true)
						for other = index + 1, #rects do
							expect(areaOf(rect, rects[other])).toBe(0)
						end
						for _, other in avoid do
							total += areaOf(rect, other)
						end
					end
					expect(layout.Hint.w).toBe(math.min(H.HintSize[1], screen.w - 2 * H.TouchMargin))
					expect(layout.Hint.h).toBe(H.HintSize[2])
					-- PC 는 데스크톱 창 크기(너비 1000 이상)에서만 겹침 0 을 요구한다(휴대폰 크기의 PC 창은 현실에 없는 조합이라 장면 점검(hud_scenes)도 하지 않는다)
					if screen.w >= 1000 then
						expect(total).toBe(0)
					end
				end
			)
		end

		t.test(
			"실제 모바일 배율(1.2)로 줄어든 폰 화면: 상승·하강은 붙어 있고 메뉴 자리·점프/스틱·서로 안 겹침(전환은 흩어질 수 있다)",
			function()
				local menu = { x = 0, y = 0, w = H.MenuReserve[1], h = H.MenuReserve[2] }
				for _, size in { { 360, 640 }, { 667, 375 }, { 844, 390 }, { 932, 430 } } do
					local screen = { w = size[1] / 1.2, h = size[2] / 1.2 }
					local layout = Hud.layout(Ui, screen, true, RESERVES, avoidFor(screen, true))
					expect(separation(layout.Up, layout.Down)).toBeLessThanOrEqual(H.TouchGap + 1e-9)
					local rects = { layout.Up, layout.Down, layout.Switch }
					for index, rect in rects do
						expect(inside(rect, screen)).toBe(true)
						expect(areaOf(rect, menu)).toBe(0)
						for other = index + 1, #rects do
							expect(areaOf(rect, rects[other])).toBe(0)
						end
						for _, reserved in reserveRects(screen) do
							expect(CombatUiState.overlaps(rect, reserved)).toBe(false)
						end
					end
				end
			end
		)

		t.test(
			"넓은 화면(1920x1080)에서는 선호 자리 그대로: 하강 = 점프 영역 위·오른쪽 여백, 상승 = 그 위, 전환 = 왼쪽",
			function()
				local screen = { w = 1920, h = 1080 }
				local layout = Hud.layout(Ui, screen, true, RESERVES, nil)
				local udW, udH = H.UpDownButtonSize[1], H.UpDownButtonSize[2]
				expect(layout.Down.x).toBeNear(screen.w - H.TouchMargin - udW, 1e-9)
				expect(layout.Down.y).toBeNear(screen.h - RESERVES.Jump[2] - H.TouchGap - udH, 1e-9)
				expect(layout.Up.x).toBeNear(layout.Down.x, 1e-9)
				expect(layout.Up.y).toBeNear(layout.Down.y - H.TouchGap - udH, 1e-9)
				expect(layout.Switch.x).toBeNear(layout.Down.x - H.TouchGap - H.SwitchButtonSize[1], 1e-9)
				expect(layout.Switch.y + layout.Switch.h / 2).toBeNear(layout.Down.y + udH / 2, 1e-9)
				-- 알약: 가로 가운데, 상태 알약 중심 = 화면 높이 / 2 + StatusOffsetY, 상태는 그 바로 아래(TouchGap 의 절반 간격)
				expect(layout.Status.x + layout.Status.w / 2).toBeNear(screen.w / 2, 1e-9)
				expect(layout.Status.y + layout.Status.h / 2).toBeNear(screen.h / 2 + H.StatusOffsetY, 1e-9)
				expect(layout.State.y).toBeNear(layout.Status.y + layout.Status.h + H.TouchGap / 2, 1e-9)
				expect(layout.State.x + layout.State.w / 2).toBeNear(screen.w / 2, 1e-9)
				local pc = Hud.layout(Ui, screen, false, RESERVES, nil)
				expect(pc.Hint.y).toBeNear(H.HintOffsetY, 1e-9)
				expect(pc.Hint.x + pc.Hint.w / 2).toBeNear(screen.w / 2, 1e-9)
			end
		)

		t.test(
			"높이가 모자라 Up 이 위로 못 쌓이면 Down 왼쪽에 나란히, 전환은 그 왼쪽(세 버튼 모두 화면 안·안 겹침)",
			function()
				local screen = { w = 667, h = 260 }
				local layout = Hud.layout(Ui, screen, true, RESERVES, nil)
				local rects = { layout.Up, layout.Down, layout.Switch }
				for index, rect in rects do
					expect(inside(rect, screen)).toBe(true)
					for other = index + 1, #rects do
						expect(areaOf(rect, rects[other])).toBe(0)
					end
					for _, reserved in reserveRects(screen) do
						expect(CombatUiState.overlaps(rect, reserved)).toBe(false)
					end
				end
			end
		)

		t.test("버튼 크기가 MinButtonPx(44) 미만으로 설정돼 있으면 44 로 키운다", function()
			local ui = TableUtil.deepCopy(Ui)
			ui.AircraftHud.UpDownButtonSize = { 20, 30 }
			ui.AircraftHud.SwitchButtonSize = { 40, 10 }
			local layout = Hud.layout(ui, { w = 1280, h = 720 }, true, RESERVES, nil)
			for _, rect in { layout.Up, layout.Down, layout.Switch } do
				expect(rect.w).toBeGreaterThanOrEqual(HudConfig.MinButtonPx)
				expect(rect.h).toBeGreaterThanOrEqual(HudConfig.MinButtonPx)
			end
			expect(layout.Up.w).toBe(HudConfig.MinButtonPx)
			expect(layout.Switch.h).toBe(HudConfig.MinButtonPx)
		end)

		t.test(
			"avoid 를 선호 자리 위에 두면 그 자리를 피해 다른 곳에 놓는다(점프·스틱 영역은 여전히 피함)",
			function()
				local screen = { w = 1280, h = 720 }
				local plain = Hud.layout(Ui, screen, true, RESERVES, nil)
				local blocker =
					{ x = plain.Down.x - 4, y = plain.Down.y - 4, w = plain.Down.w + 8, h = plain.Down.h + 8 }
				local moved = Hud.layout(Ui, screen, true, RESERVES, { blocker })
				expect(areaOf(moved.Down, blocker)).toBe(0)
				for _, reserved in reserveRects(screen) do
					expect(CombatUiState.overlaps(moved.Down, reserved)).toBe(false)
				end
			end
		)

		t.test("입력(reserves·avoid 표)을 바꾸지 않고, reserves·Ui 가 잘못되면 오류", function()
			local avoid = { { x = 1, y = 2, w = 3, h = 4 } }
			Hud.layout(Ui, { w = 1280, h = 720 }, true, RESERVES, avoid)
			expect(avoid).toEqual({ { x = 1, y = 2, w = 3, h = 4 } })
			expect(function()
				Hud.layout(Ui, { w = 1280, h = 720 }, true, { Jump = { 1 }, Thumbstick = { 1, 1 } }, nil)
			end).toThrow("Jump")
			expect(function()
				Hud.layout({}, { w = 1280, h = 720 }, true, RESERVES, nil)
			end).toThrow("AircraftHud")
		end)
	end)
end
