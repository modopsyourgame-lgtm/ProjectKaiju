--!nonstrict
-- 7a단계 ship-logic: Logic/ShipHudState(함선 HUD 표시 규칙·문자열·터치 전환 버튼/PC 안내 배치). 계약: docs/stages/stage-7a.md §3.4·§9.2, 결정 D-184.
-- 사양 문장 "PC·모바일 모두 지원(함선 조종)": 함선 운전석에서만 보이고, PC 는 키 안내 한 줄, 터치는 100px 이상 무기 전환 버튼(슬롯 2개 이상일 때)이 점프·이동 스틱·메뉴 자리와 안 겹친다.
return function(t)
	local expect = t.expect
	local Hud = t.load("shared/Logic/ShipHudState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local VehicleWeaponHudState = t.load("shared/Logic/VehicleWeaponHudState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Factions = t.load("shared/Data/Factions")
	local VehicleData = t.load("shared/Data/Vehicles")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Ship = t.load("shared/Config/Ship")
	local TableUtil = t.load("shared/Util/TableUtil")

	local S = Strings.Ship
	local H = Ui.ShipHud
	local KEYS = Ship.Client.Keys

	t.describe("HUD 상태 compute", function()
		local function input(extra)
			local result =
				{ Role = "Driver", IsShip = true, SlotCount = 2, IsTouch = false, Cfg = Ship, Strings = Strings }
			for key, value in extra or {} do
				result[key] = if value == "<nil>" then nil else value
			end
			return result
		end

		t.test(
			"보이는 조건: 운전석 + 함선. 승객·좌석 없음·함선이 아닌 차량(지상·항공)은 숨김",
			function()
				expect(Hud.compute(input()).Visible).toBe(true)
				for _, extra in { { Role = "Passenger" }, { Role = "<nil>" }, { IsShip = false }, { Role = "Pilot" } } do
					local vm = Hud.compute(input(extra))
					expect(vm.Visible).toBe(false)
					expect(vm.SwitchVisible).toBe(false)
					expect(vm.HintVisible).toBe(false)
				end
				for _, touch in { true, false } do
					expect(Hud.compute(input({ Role = "Passenger", IsTouch = touch })).Visible).toBe(false)
				end
			end
		)

		t.test(
			"무기 전환 버튼 = 보임 ∧ 터치 ∧ 슬롯 2개 이상(구축함·전함은 2, 항모는 무기 없음 = 0)",
			function()
				expect(Hud.compute(input({ IsTouch = true, SlotCount = 2 })).SwitchVisible).toBe(true)
				expect(Hud.compute(input({ IsTouch = true, SlotCount = 3 })).SwitchVisible).toBe(true)
				for _, count in { 1, 0, -1, "<nil>", 0 / 0 } do
					expect(Hud.compute(input({ IsTouch = true, SlotCount = count })).SwitchVisible).toBe(false)
				end
				expect(Hud.compute(input({ IsTouch = false, SlotCount = 2 })).SwitchVisible).toBe(false)
				expect(Hud.compute(input({ IsTouch = true, SlotCount = 2 })).SwitchText).toBe(S.SwitchButton)
			end
		)

		t.test(
			"실제 함선 3종의 슬롯 수로: 구축함·전함은 전환 버튼이 보이고 항모는 안 보인다",
			function()
				for id, expected in { Mil_Destroyer_T1 = true, Mil_Battleship_T1 = true, Mil_Carrier_T1 = false } do
					local info = VehicleData.Info[id]
					local count = if info.Weapons then #info.Weapons else 0
					expect(Hud.compute(input({ IsTouch = true, SlotCount = count })).SwitchVisible).toBe(expected)
				end
			end
		)

		t.test(
			"PC 안내 = 보임 ∧ not 터치. 문구는 HintPc 에 슬롯 1·2 키와 순환 키의 표시 이름",
			function()
				local pc = Hud.compute(input({ IsTouch = false }))
				expect(pc.HintVisible).toBe(true)
				expect(pc.HintText).toBe(
					string.format(
						S.HintPc,
						S.KeyNames[KEYS.Slot[1]],
						S.KeyNames[KEYS.Slot[2]],
						S.KeyNames[KEYS.CycleSlot]
					)
				)
				expect(Hud.compute(input({ IsTouch = true })).HintVisible).toBe(false)
				expect(Hud.compute(input({ IsTouch = false, Role = "Passenger" })).HintVisible).toBe(false)
			end
		)

		t.test(
			"키 표시 이름: KeyNames 에 없으면 키 이름 그대로, Cfg 의 키를 바꾸면 안내도 바뀐다",
			function()
				local strings = TableUtil.deepCopy(Strings)
				strings.Ship.KeyNames = {}
				local raw = Hud.compute(input({ Strings = strings }))
				expect(raw.HintText).toBe(string.format(S.HintPc, KEYS.Slot[1], KEYS.Slot[2], KEYS.CycleSlot))
				local cfg = TableUtil.deepCopy(Ship)
				cfg.Client.Keys = { Slot = { "Three", "Four" }, CycleSlot = "E" }
				expect(Hud.compute(input({ Cfg = cfg })).HintText).toBe(string.format(S.HintPc, "Three", "Four", "E"))
			end
		)

		t.test(
			"설정 오류는 error: Strings.Ship 표·문자열 키·KeyNames, Cfg.Client.Keys.Slot 2개 미만·CycleSlot",
			function()
				local function compute(extra)
					return function()
						Hud.compute(input(extra))
					end
				end
				local noShip = TableUtil.deepCopy(Strings)
				noShip.Ship = nil
				expect(compute({ Strings = noShip })).toThrow("Ship")
				for _, key in { "SwitchButton", "HintPc" } do
					local broken = TableUtil.deepCopy(Strings)
					broken.Ship[key] = nil
					expect(compute({ Strings = broken })).toThrow(key)
				end
				local noNames = TableUtil.deepCopy(Strings)
				noNames.Ship.KeyNames = nil
				expect(compute({ Strings = noNames })).toThrow("KeyNames")
				local oneSlot = TableUtil.deepCopy(Ship)
				oneSlot.Client.Keys.Slot = { "One" }
				expect(compute({ Cfg = oneSlot })).toThrow("Slot")
				local noCycle = TableUtil.deepCopy(Ship)
				noCycle.Client.Keys.CycleSlot = nil
				expect(compute({ Cfg = noCycle })).toThrow("CycleSlot")
				expect(compute({ Cfg = {} })).toThrow("Client")
			end
		)

		t.test("입력을 바꾸지 않고 결정적이다", function()
			local data = input({ IsTouch = true })
			local snapshot = TableUtil.deepCopy(data)
			local first = Hud.compute(data)
			expect(data).toEqual(snapshot)
			expect(Hud.compute(data)).toEqual(first)
		end)
	end)

	t.describe("전환 버튼·안내 알약 배치 layout", function()
		local SCREENS = {
			{ w = 360, h = 640 },
			{ w = 667, h = 375 },
			{ w = 844, h = 390 },
			{ w = 932, h = 430 },
			{ w = 1280, h = 720 },
			{ w = 1920, h = 1080 },
		}
		-- 알려진 겹침 허용치(px², 6a 운전 HUD·6b 무기 HUD·otherHudRects·열기 버튼과 겹친 면적 합의 상한). 좁은 폰 화면은 한 줄에 다 넣을 수 없다 — 12단계 목표 0.
		local KNOWN_OVERLAP_TOUCH = {
			["360x640"] = 3336,
			["667x375"] = 2496,
			["844x390"] = 1776,
			["932x430"] = 0,
			["1280x720"] = 0,
			["1920x1080"] = 0,
		}
		local KNOWN_OVERLAP_PC = {
			["360x640"] = 2380,
			["667x375"] = 5840,
			["844x390"] = 864,
			["932x430"] = 480,
			["1280x720"] = 0,
			["1920x1080"] = 0,
		}
		local RESERVES = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }
		local ZERO = { x = 0, y = 0, w = 0, h = 0 }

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
		local function reserveRects(screen)
			local reserved = CombatUiState.reservedRects(Ui.Combat, screen)
			return { reserved.Jump, reserved.Thumbstick }
		end
		local function menuRect()
			return { x = 0, y = 0, w = H.MenuReserve[1], h = H.MenuReserve[2] }
		end

		-- ShipController 가 모으는 avoid 와 같은 구성: 6a 운전 HUD(Status·Exit)·6b 무기 HUD 결과 영역·otherHudRects·'차량 소환' 열기 버튼
		local function avoidFor(screen, isTouch)
			local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
			local list = {
				others.Points,
				others.ShopButton,
				others.ClanButton,
				others.ChangeButton,
				others.Countdown,
				VehicleUiState.openButtonRect(Ui, screen),
			}
			local vehicleHud = VehicleUiState.hudLayout(Ui, screen, RESERVES, list)
			local base = table.clone(list)
			table.insert(list, vehicleHud.Status)
			if isTouch then
				table.insert(list, vehicleHud.Exit)
			end
			local weapon = VehicleWeaponHudState.layout(Ui, screen, isTouch, base)
			for _, key in { "Ammo", "ReloadBar", "Crosshair", "LimitLabel" } do
				table.insert(list, weapon[key])
			end
			if isTouch then
				table.insert(list, weapon.Fire)
				table.insert(list, weapon.Reload)
			else
				table.insert(list, weapon.Hint)
			end
			return list
		end

		for _, screen in SCREENS do
			local name = screen.w .. "x" .. screen.h

			t.test(
				name
					.. " 터치: 화면 안·100px 이상·점프/이동 스틱/메뉴 자리와 안 겹침(다른 HUD 를 avoid 로 줘도), 안내는 0 크기",
				function()
					local layout = Hud.layout(Ui, screen, true, RESERVES, avoidFor(screen, true))
					expect(inside(layout.Switch, screen)).toBe(true)
					expect(layout.Switch.w).toBe(math.max(H.SwitchButtonSize[1], 100))
					expect(layout.Switch.h).toBe(math.max(H.SwitchButtonSize[2], 100))
					expect(layout.Switch.w).toBeGreaterThanOrEqual(100)
					expect(layout.Switch.h).toBeGreaterThanOrEqual(100)
					for _, reserved in reserveRects(screen) do
						expect(areaOf(layout.Switch, reserved)).toBe(0)
						expect(CombatUiState.overlaps(layout.Switch, reserved)).toBe(false)
					end
					expect(areaOf(layout.Switch, menuRect())).toBe(0)
					expect(layout.Hint).toEqual(ZERO)
				end
			)

			t.test(name .. " 터치: 다른 HUD(avoid)와의 겹침이 알려진 허용치 이하", function()
				local avoid = avoidFor(screen, true)
				local layout = Hud.layout(Ui, screen, true, RESERVES, avoid)
				local total = 0
				for _, other in avoid do
					total += areaOf(layout.Switch, other)
				end
				expect(total).toBeLessThanOrEqual(KNOWN_OVERLAP_TOUCH[name])
			end)

			t.test(
				name .. " PC: 전환 버튼은 0 크기, 안내 알약은 화면 안·가운데·허용치 이하",
				function()
					local avoid = avoidFor(screen, false)
					local layout = Hud.layout(Ui, screen, false, RESERVES, avoid)
					expect(layout.Switch).toEqual(ZERO)
					expect(inside(layout.Hint, screen)).toBe(true)
					expect(layout.Hint.w).toBe(math.min(H.HintSize[1], screen.w - 2 * H.TouchMargin))
					expect(layout.Hint.h).toBe(H.HintSize[2])
					local total = 0
					for _, other in avoid do
						total += areaOf(layout.Hint, other)
					end
					expect(total).toBeLessThanOrEqual(KNOWN_OVERLAP_PC[name])
				end
			)
		end

		t.test(
			"avoid 가 없을 때 선호 자리: 전환 버튼 = 오른쪽 가장자리·점프 영역 바로 위, 안내 = 가로 가운데·윗면 HintOffsetY",
			function()
				local screen = { w = 1280, h = 720 }
				local touch = Hud.layout(Ui, screen, true, RESERVES, nil)
				expect(touch.Switch.x).toBeNear(screen.w - H.TouchMargin - H.SwitchButtonSize[1], 1e-9)
				expect(touch.Switch.y).toBeNear(screen.h - RESERVES.Jump[2] - H.TouchGap - H.SwitchButtonSize[2], 1e-9)
				local pc = Hud.layout(Ui, screen, false, RESERVES, nil)
				expect(pc.Hint.x + pc.Hint.w / 2).toBeNear(screen.w / 2, 1e-9)
				expect(pc.Hint.y).toBe(H.HintOffsetY)
				expect(pc.Hint.w).toBe(H.HintSize[1])
			end
		)

		t.test(
			"버튼 크기가 100px 미만으로 설정돼 있으면 100 으로 키우고 Config 값이 더 크면 그대로",
			function()
				local small = TableUtil.deepCopy(Ui)
				small.ShipHud.SwitchButtonSize = { 60, 40 }
				local layout = Hud.layout(small, { w = 1280, h = 720 }, true, RESERVES, nil)
				expect(layout.Switch.w).toBe(100)
				expect(layout.Switch.h).toBe(100)
				local large = TableUtil.deepCopy(Ui)
				large.ShipHud.SwitchButtonSize = { 140, 130 }
				local big = Hud.layout(large, { w = 1280, h = 720 }, true, RESERVES, nil)
				expect(big.Switch.w).toBe(140)
				expect(big.Switch.h).toBe(130)
			end
		)

		t.test(
			"avoid 가 선호 자리를 덮으면 옮기되 점프/스틱/메뉴 자리는 여전히 피하고 avoid 와 안 겹치는 자리를 찾는다",
			function()
				for _, screen in SCREENS do
					local plain = Hud.layout(Ui, screen, true, RESERVES, nil)
					local blocker = {
						x = plain.Switch.x - 4,
						y = plain.Switch.y - 4,
						w = plain.Switch.w + 8,
						h = plain.Switch.h + 8,
					}
					local moved = Hud.layout(Ui, screen, true, RESERVES, { blocker })
					expect(inside(moved.Switch, screen)).toBe(true)
					for _, reserved in reserveRects(screen) do
						expect(areaOf(moved.Switch, reserved)).toBe(0)
					end
					expect(areaOf(moved.Switch, menuRect())).toBe(0)
					if screen.w >= 667 then
						expect(areaOf(moved.Switch, blocker)).toBe(0) -- 자리가 있는 화면에서는 avoid 를 피한다
						expect(moved.Switch).never.toEqual(plain.Switch)
					end
				end
			end
		)

		t.test(
			"PC 안내: 좁은 화면에서는 너비가 화면에 맞춰지고(화면 너비 - 2 × TouchMargin), 앞에 avoid 가 있으면 가급적 피한다",
			function()
				local narrow = { w = 360, h = 640 }
				local layout = Hud.layout(Ui, narrow, false, RESERVES, nil)
				expect(layout.Hint.w).toBe(narrow.w - 2 * H.TouchMargin)
				local screen = { w = 1280, h = 720 }
				local top = Hud.layout(Ui, screen, false, RESERVES, nil).Hint
				local blocker = { x = top.x, y = top.y, w = top.w, h = top.h }
				local moved = Hud.layout(Ui, screen, false, RESERVES, { blocker }).Hint
				expect(areaOf(moved, blocker)).toBe(0)
				expect(inside(moved, screen)).toBe(true)
			end
		)

		t.test("입력(avoid·reserves)을 바꾸지 않고 같은 입력은 같은 결과", function()
			local screen = { w = 667, h = 375 }
			local avoid = avoidFor(screen, true)
			local before = TableUtil.deepCopy({ avoid, RESERVES, Ui.ShipHud })
			local first = Hud.layout(Ui, screen, true, RESERVES, avoid)
			expect(TableUtil.deepCopy({ avoid, RESERVES, Ui.ShipHud })).toEqual(before)
			expect(Hud.layout(Ui, screen, true, RESERVES, avoid)).toEqual(first)
		end)

		t.test("설정·reserves 오류는 error(표 없음·{너비, 높이} 아님·숫자 아님)", function()
			local screen = { w = 1280, h = 720 }
			expect(function()
				Hud.layout({}, screen, true, RESERVES, nil)
			end).toThrow("ShipHud")
			expect(function()
				Hud.layout(Ui, screen, true, { Jump = { 1 }, Thumbstick = { 1, 1 } }, nil)
			end).toThrow("Jump")
			expect(function()
				Hud.layout(Ui, screen, true, { Jump = { 1, 1 } }, nil)
			end).toThrow("Thumbstick")
			local broken = TableUtil.deepCopy(Ui)
			broken.ShipHud.TouchGap = "x"
			expect(function()
				Hud.layout(broken, screen, true, RESERVES, nil)
			end).toThrow("TouchGap")
			local noMenu = TableUtil.deepCopy(Ui)
			noMenu.ShipHud.MenuReserve = nil
			expect(function()
				Hud.layout(noMenu, screen, true, RESERVES, nil)
			end).toThrow("MenuReserve")
		end)
	end)
end
