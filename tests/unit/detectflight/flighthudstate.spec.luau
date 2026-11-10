--!nonstrict
-- 5b단계 detect-flight-logic: Logic/FlightHudState(비행 HUD 표시 규칙·문자열·터치 버튼/알약 배치). 계약: docs/stages/stage-5b.md §3.4·§9.2.
return function(t)
	local expect = t.expect
	local Hud = t.load("shared/Logic/FlightHudState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local MonsterHudState = t.load("shared/Logic/MonsterHudState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local MonsterSelectState = t.load("shared/Logic/MonsterSelectState")
	local Factions = t.load("shared/Data/Factions")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Monster = t.load("shared/Config/Monster")
	local TableUtil = t.load("shared/Util/TableUtil")

	local MONSTER, ALIVE = "Monster", "Alive"
	local FLIGHT = Monster.Flight
	local H = Ui.FlightHud

	t.describe("HUD 상태 compute", function()
		local function input(extra)
			local result = {
				Faction = MONSTER,
				MonsterFaction = MONSTER,
				Phase = ALIVE,
				AlivePhase = ALIVE,
				HasMonsterBody = true,
				CanFly = true,
				FlightEnabled = true,
				Flying = false,
				Altitude = nil,
				IsTouch = false,
				Now = 100,
				LastToggleAt = nil,
				Cooldown = 0.75,
				Keys = { Toggle = "F", Ascend = "Space", Descend = "LeftShift" },
				Strings = Strings,
			}
			for key, value in extra or {} do
				result[key] = if value == "<nil>" then nil else value
			end
			return result
		end

		t.test(
			"보이는 조건: 괴수 진영 + 살아 있음 + 몸 + 항공 서식지 + 비행 켜짐(하나라도 빠지면 숨김)",
			function()
				expect(Hud.compute(input()).Visible).toBe(true)
				local hidden = {
					{ Faction = "Military" },
					{ Faction = "<nil>" },
					{ Phase = "Dead" },
					{ Phase = "<nil>" },
					{ HasMonsterBody = false },
					{ CanFly = false },
					{ FlightEnabled = false },
				}
				for _, extra in hidden do
					expect(Hud.compute(input(extra)).Visible).toBe(false)
				end
			end
		)

		t.test(
			"숨겨져 있으면 전환·버튼·알약·안내가 모두 꺼진다(비행 중 값이 남아 있어도)",
			function()
				for _, touch in { false, true } do
					local vm = Hud.compute(input({ CanFly = false, Flying = true, IsTouch = touch, Altitude = 30 }))
					expect(vm.Flying).toBe(false)
					expect(vm.ToggleEnabled).toBe(false)
					expect(vm.TouchToggleVisible).toBe(false)
					expect(vm.UpDownVisible).toBe(false)
					expect(vm.StatusVisible).toBe(false)
					expect(vm.HintVisible).toBe(false)
				end
			end
		)

		t.test("전환 버튼 문구: 지상 = 비행(이륙), 비행 중 = 착륙", function()
			expect(Hud.compute(input()).ToggleText).toBe(Strings.Flight.ToggleTakeoff)
			expect(Hud.compute(input({ Flying = true })).ToggleText).toBe(Strings.Flight.ToggleLand)
			expect(Hud.compute(input({ Flying = "yes" })).Flying).toBe(false)
		end)

		t.test(
			"터치: 전환 버튼은 보이면 항상, 상승·하강 버튼은 비행 중에만, PC 에서는 터치 버튼 없음",
			function()
				local grounded = Hud.compute(input({ IsTouch = true }))
				expect(grounded.TouchToggleVisible).toBe(true)
				expect(grounded.UpDownVisible).toBe(false)
				local flying = Hud.compute(input({ IsTouch = true, Flying = true }))
				expect(flying.TouchToggleVisible).toBe(true)
				expect(flying.UpDownVisible).toBe(true)
				local pc = Hud.compute(input({ Flying = true }))
				expect(pc.TouchToggleVisible).toBe(false)
				expect(pc.UpDownVisible).toBe(false)
			end
		)

		t.test(
			"상태 알약은 비행 중 PC·모바일 모두, PC 안내는 보이는 동안 PC 에서만(비행 중에도)",
			function()
				expect(Hud.compute(input()).StatusVisible).toBe(false)
				expect(Hud.compute(input({ Flying = true })).StatusVisible).toBe(true)
				expect(Hud.compute(input({ Flying = true, IsTouch = true })).StatusVisible).toBe(true)
				expect(Hud.compute(input()).HintVisible).toBe(true)
				expect(Hud.compute(input({ Flying = true })).HintVisible).toBe(true)
				expect(Hud.compute(input({ IsTouch = true })).HintVisible).toBe(false)
			end
		)

		t.test("알약 문구: 고도를 알면 반올림한 정수, 모르면 '고도 없음' 문구", function()
			expect(Hud.compute(input({ Flying = true, Altitude = 123.4 })).StatusText).toBe(
				string.format(Strings.Flight.Status, 123)
			)
			expect(Hud.compute(input({ Flying = true, Altitude = 123.5 })).StatusText).toBe(
				string.format(Strings.Flight.Status, 124)
			)
			expect(Hud.compute(input({ Flying = true, Altitude = -0.4 })).StatusText).toBe(
				string.format(Strings.Flight.Status, 0)
			)
			expect(Hud.compute(input({ Flying = true })).StatusText).toBe(Strings.Flight.StatusNoAltitude)
			for _, bad in { 0 / 0, math.huge, -math.huge, "12" } do
				expect(Hud.compute(input({ Flying = true, Altitude = bad })).StatusText).toBe(
					Strings.Flight.StatusNoAltitude
				)
			end
		end)

		t.test("아주 큰 고도도 오류 없이 표시용 한도로 자른다", function()
			local text = Hud.compute(input({ Flying = true, Altitude = 1e30 })).StatusText
			expect(type(text)).toBe("string")
			expect(string.find(text, "1e", 1, true)).toBeNil()
		end)

		t.test("PC 안내: Config.Monster.Flight.Keys 의 표시 이름(KeyNames, 없으면 KeyCode 이름)", function()
			local vm = Hud.compute(input({ Keys = FLIGHT.Keys }))
			local names = Strings.Flight.KeyNames
			local function label(key)
				return names[key] or key
			end
			expect(vm.HintText).toBe(
				string.format(
					Strings.Flight.HintPc,
					label(FLIGHT.Keys.Toggle),
					label(FLIGHT.Keys.Ascend),
					label(FLIGHT.Keys.Descend)
				)
			)
			local custom = Hud.compute(input({ Keys = { Toggle = "G", Ascend = "LeftShift", Descend = "Q" } }))
			expect(custom.HintText).toBe(string.format(Strings.Flight.HintPc, "G", names.LeftShift, "Q"))
			expect(function()
				Hud.compute(input({ Keys = { Toggle = 5, Ascend = "Space", Descend = "Q" } }))
			end).toThrow("Keys")
		end)

		t.test("상승·하강 문구는 Strings.Flight 에서 온다", function()
			local vm = Hud.compute(input())
			expect(vm.AscendText).toBe(Strings.Flight.Ascend)
			expect(vm.DescendText).toBe(Strings.Flight.Descend)
		end)

		t.test(
			"전환 버튼 쿨다운: 보내지 않았으면 가능, 간격 미만이면 잠깐 비활성, 경계(>=)부터 가능",
			function()
				expect(Hud.compute(input()).ToggleEnabled).toBe(true)
				expect(Hud.compute(input({ LastToggleAt = 99.5 })).ToggleEnabled).toBe(false)
				expect(Hud.compute(input({ LastToggleAt = 99.25 })).ToggleEnabled).toBe(true)
				expect(Hud.compute(input({ LastToggleAt = 99.26 })).ToggleEnabled).toBe(false)
			end
		)

		t.test("외부 값이 유한하지 않으면 없는 것으로 본다(LastToggleAt·Cooldown)", function()
			expect(Hud.compute(input({ LastToggleAt = 0 / 0 })).ToggleEnabled).toBe(true)
			expect(Hud.compute(input({ LastToggleAt = 99.99, Cooldown = 0 / 0 })).ToggleEnabled).toBe(true)
		end)

		t.test("Strings.Flight 의 키가 빠졌으면 error(설정 오류)", function()
			for _, key in { "ToggleTakeoff", "ToggleLand", "Ascend", "Descend", "Status", "StatusNoAltitude", "HintPc" } do
				local broken = TableUtil.deepCopy(Strings)
				broken.Flight[key] = nil
				expect(function()
					Hud.compute(input({ Strings = broken }))
				end).toThrow(key)
			end
			local noNames = TableUtil.deepCopy(Strings)
			noNames.Flight.KeyNames = nil
			expect(function()
				Hud.compute(input({ Strings = noNames }))
			end).toThrow("KeyNames")
			expect(function()
				Hud.compute(input({ Strings = {} }))
			end).toThrow("Strings.Flight")
		end)

		t.test("입력 표는 바뀌지 않는다", function()
			local data = input({ Flying = true, Altitude = 12.5, IsTouch = true })
			local snapshot = TableUtil.deepCopy(data)
			Hud.compute(data)
			expect(data).toEqual(snapshot)
		end)
	end)

	t.describe("터치 버튼·상태 알약 배치 layout", function()
		local SCREENS = {
			{ w = 360, h = 640 },
			{ w = 667, h = 375 },
			{ w = 844, h = 390 },
			{ w = 932, h = 430 },
			{ w = 1280, h = 720 },
			{ w = 1920, h = 1080 },
		}
		-- 알려진 겹침 허용치(px², 다른 HUD 와의 겹친 면적 합의 상한). 좁은 폰 화면은 한 줄에 다 넣을 수 없다 — 12단계 목표 0.
		local KNOWN_OVERLAP = {
			["360x640"] = 9600,
			["667x375"] = 8000,
			["844x390"] = 1100,
			["932x430"] = 0,
			["1280x720"] = 0,
			["1920x1080"] = 0,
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
		local function rectsOf(layout)
			return { layout.Toggle, layout.Up, layout.Down, layout.Status }
		end
		local function reserveRects(screen)
			local reserved = CombatUiState.reservedRects(Ui.Combat, screen)
			return { reserved.Jump, reserved.Thumbstick }
		end

		-- FlightController 가 모으는 avoid 와 같은 구성: 5a 공격 버튼·쿨다운 막대·otherHudRects(왼쪽 가운데·위쪽 가운데)·괴수 선택 버튼·경고 알약
		local function avoidFor(screen)
			local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
			local selectButton = MonsterSelectState.openButtonRect(Ui, screen)
			local monsterUi = Ui.MonsterHud
			local barW, barH = monsterUi.CooldownBarSize[1], monsterUi.CooldownBarSize[2]
			local bar = {
				x = (screen.w - barW) / 2,
				y = screen.h / 2 + monsterUi.CooldownBarOffsetY - barH / 2,
				w = barW,
				h = barH,
			}
			local warning =
				MonsterHudState.warningRect(monsterUi, screen, { others.ChangeButton, others.Countdown, selectButton })
			local list = {
				others.Points,
				others.ShopButton,
				others.ClanButton,
				others.ChangeButton,
				others.Countdown,
				selectButton,
				bar,
				warning,
			}
			local attack = MonsterHudState.attackButtonRect(monsterUi, screen, Ui.Combat.JumpReserve, list)
			table.insert(list, attack)
			return list
		end

		for _, screen in SCREENS do
			local name = screen.w .. "x" .. screen.h

			t.test(
				name
					.. ": 화면 안·서로 겹치지 않음·점프/이동 스틱 영역과 겹치지 않음(다른 HUD 를 avoid 로 줘도)",
				function()
					local layout = Hud.layout(H, screen, RESERVES, avoidFor(screen))
					local rects = rectsOf(layout)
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

			t.test(
				name
					.. ": 터치 버튼은 100px 이상, 크기는 Config 그대로(상태 알약만 너비를 화면에 맞춘다)",
				function()
					local layout = Hud.layout(H, screen, RESERVES, avoidFor(screen))
					for _, rect in { layout.Toggle, layout.Up, layout.Down } do
						expect(rect.w).toBeGreaterThanOrEqual(100)
						expect(rect.h).toBeGreaterThanOrEqual(100)
					end
					expect(layout.Toggle.w).toBe(H.ToggleButtonSize[1])
					expect(layout.Up.w).toBe(H.UpDownButtonSize[1])
					expect(layout.Down.h).toBe(H.UpDownButtonSize[2])
					expect(layout.Status.h).toBe(H.StatusSize[2])
					expect(layout.Status.w).toBe(math.min(H.StatusSize[1], screen.w - 2 * H.TouchMargin))
				end
			)

			t.test(
				name .. ": 다른 HUD 와의 겹침은 알려진 허용치 이하로 고정(12단계 목표 0)",
				function()
					local avoid = avoidFor(screen)
					local layout = Hud.layout(H, screen, RESERVES, avoid)
					local total = 0
					for _, rect in rectsOf(layout) do
						for _, blocker in avoid do
							total += areaOf(rect, blocker)
						end
					end
					expect(total).toBeLessThanOrEqual(KNOWN_OVERLAP[name])
				end
			)

			t.test(name .. ": avoid 가 없으면 점프·스틱·서로와 겹치지 않는다", function()
				local layout = Hud.layout(H, screen, RESERVES, nil)
				local rects = rectsOf(layout)
				for index, rect in rects do
					expect(inside(rect, screen)).toBe(true)
					for other = index + 1, #rects do
						expect(areaOf(rect, rects[other])).toBe(0)
					end
					for _, reserved in reserveRects(screen) do
						expect(CombatUiState.overlaps(rect, reserved)).toBe(false)
					end
				end
			end)
		end

		t.test(
			"넓은 화면(1280x720)·avoid 없음: 하강 = 오른쪽 가장자리 점프 영역 바로 위, 상승 = 그 위, 전환 = 왼쪽 가운데 맞춤",
			function()
				local screen = { w = 1280, h = 720 }
				local layout = Hud.layout(H, screen, RESERVES, nil)
				local udW, udH = H.UpDownButtonSize[1], H.UpDownButtonSize[2]
				expect(layout.Down.x).toBeNear(screen.w - H.TouchMargin - udW, 1e-9)
				expect(layout.Down.y).toBeNear(screen.h - RESERVES.Jump[2] - H.TouchGap - udH, 1e-9)
				expect(layout.Up.x).toBeNear(layout.Down.x, 1e-9)
				expect(layout.Up.y).toBeNear(layout.Down.y - H.TouchGap - udH, 1e-9)
				expect(layout.Toggle.x).toBeNear(layout.Down.x - H.TouchGap - H.ToggleButtonSize[1], 1e-9)
				expect(layout.Toggle.y + layout.Toggle.h / 2).toBeNear(layout.Down.y + udH / 2, 1e-9)
			end
		)

		t.test(
			"넓은 화면: 상태 알약은 가로 가운데, 세로 중심 = 화면 높이 / 2 + StatusOffsetY",
			function()
				local screen = { w = 1280, h = 720 }
				local status = Hud.layout(H, screen, RESERVES, nil).Status
				expect(status.w).toBe(H.StatusSize[1])
				expect(status.x).toBeNear((screen.w - status.w) / 2, 1e-9)
				expect(status.y + status.h / 2).toBeNear(screen.h / 2 + H.StatusOffsetY, 1e-9)
			end
		)

		t.test(
			"낮은 가로 화면(667x375)·avoid 없음: 세로로 못 쌓으면 상승이 하강의 왼쪽에 나란히, 전환은 그 왼쪽",
			function()
				local screen = { w = 667, h = 375 }
				local layout = Hud.layout(H, screen, RESERVES, nil)
				expect(layout.Up.y).toBeNear(layout.Down.y, 1e-9)
				expect(layout.Up.x).toBeNear(layout.Down.x - H.TouchGap - H.UpDownButtonSize[1], 1e-9)
				expect(layout.Toggle.x).toBeNear(layout.Up.x - H.TouchGap - H.ToggleButtonSize[1], 1e-9)
				expect(inside(layout.Up, screen)).toBe(true)
			end
		)

		t.test(
			"좁은 화면에서는 상태 알약 너비를 화면 너비 - 2 × TouchMargin 으로 줄인다",
			function()
				local screen = { w = 320, h = 640 }
				local status = Hud.layout(H, screen, RESERVES, nil).Status
				expect(status.w).toBe(screen.w - 2 * H.TouchMargin)
				expect(status.x).toBeNear(H.TouchMargin, 1e-9)
			end
		)

		t.test(
			"선호 자리가 avoid 와 겹치면 비어 있는 곳으로 옮긴다(옮긴 뒤 겹침 없음, 다른 요소와 reserves 는 여전히 피한다)",
			function()
				local screen = { w = 1280, h = 720 }
				local clean = Hud.layout(H, screen, RESERVES, nil)
				local blocker =
					{ x = clean.Toggle.x - 5, y = clean.Toggle.y - 5, w = clean.Toggle.w + 10, h = clean.Toggle.h + 10 }
				local moved = Hud.layout(H, screen, RESERVES, { blocker })
				expect(areaOf(moved.Toggle, blocker)).toBe(0)
				expect(moved.Up).toEqual(clean.Up)
				expect(moved.Down).toEqual(clean.Down)
				expect(moved.Status).toEqual(clean.Status)
				for _, reserved in reserveRects(screen) do
					expect(CombatUiState.overlaps(moved.Toggle, reserved)).toBe(false)
				end
				-- 겹치지 않는 avoid 면 선호 자리 그대로
				expect(Hud.layout(H, screen, RESERVES, { { x = 0, y = 0, w = 10, h = 10 } })).toEqual(clean)
			end
		)

		t.test(
			"피할 자리가 없으면 가장 덜 겹치는 자리(화면 안, reserves·서로와는 겹치지 않음)",
			function()
				local screen = { w = 1280, h = 720 }
				local layout = Hud.layout(H, screen, RESERVES, { { x = 0, y = 0, w = screen.w, h = screen.h } })
				local rects = rectsOf(layout)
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

		t.test(
			"화면이 너무 작아도 오류 없이 끝나고 요소는 화면 안으로 밀린다(들어갈 수 있는 크기면)",
			function()
				local layout = Hud.layout(H, { w = 300, h = 300 }, RESERVES, nil)
				for _, rect in { layout.Toggle, layout.Up, layout.Down } do
					expect(rect.x).toBeGreaterThanOrEqual(0)
					expect(rect.y).toBeGreaterThanOrEqual(0)
				end
				local tiny = Hud.layout(H, { w = 100, h = 90 }, RESERVES, nil)
				expect(tiny.Status.w).toBeGreaterThanOrEqual(0)
			end
		)

		t.test("결정적이고 입력을 바꾸지 않는다", function()
			local screen = { w = 844, h = 390 }
			local avoid = avoidFor(screen)
			local snapshot = TableUtil.deepCopy(avoid)
			local first = Hud.layout(H, screen, RESERVES, avoid)
			expect(Hud.layout(H, screen, RESERVES, avoid)).toEqual(first)
			expect(avoid).toEqual(snapshot)
			expect(RESERVES.Jump).toEqual(Ui.Combat.JumpReserve)
		end)

		t.test("설정이 틀리면 error(어느 키인지 알린다)", function()
			expect(function()
				Hud.layout({}, { w = 800, h = 400 }, RESERVES, nil)
			end).toThrow("ToggleButtonSize")
			local noMargin = TableUtil.deepCopy(H)
			noMargin.TouchMargin = nil
			expect(function()
				Hud.layout(noMargin, { w = 800, h = 400 }, RESERVES, nil)
			end).toThrow("TouchMargin")
			expect(function()
				Hud.layout(H, { w = 800, h = 400 }, { Jump = { 130, 130 } }, nil)
			end).toThrow("Thumbstick")
		end)
	end)
end
