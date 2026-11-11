--!nonstrict
-- 3b단계 순수 규칙 Logic/MapLoadingState 스펙(계약 docs/stages/stage-3b.md §3.9, D-074): 맵 생성 중 문구의 표시 상태와 배치.
-- 사양 문장: 진행률·완료·실패 표시 상태 / 서버 정보가 없으면 숨김 / 퍼센트는 줄지 않고 완료 전에는 99 를 넘지 않는다 /
--           알약은 아래 가운데이고 여러 화면 크기에서 다른 HUD(진영 변경·카운트다운·포인트·상점·클랜)와 겹치지 않는다.
return function(t)
	local expect = t.expect
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Ui = t.load("shared/Config/Ui")
	local Strings = t.load("shared/Config/Strings")
	local TableUtil = t.load("shared/Util/TableUtil")

	local ui = Ui.MapLoading
	local strings = Strings.MapLoading
	local FACTION_COUNT = #t.load("shared/Data/Factions").List -- 진영 선택 패널의 진영 버튼 수

	local function compute(input, shown, uiOverride)
		return MapLoadingState.compute(uiOverride or ui, strings, input, shown)
	end

	-- 시험용 설정: 완료 문구를 2초 보이게(기본값은 0 이라 바로 숨는다)
	local delayedUi = TableUtil.deepCopy(ui)
	delayedUi.ReadyHideDelay = 2
	delayedUi.FailedShowSeconds = 6

	t.describe("표시 상태: 진행 중", function()
		t.test(
			"서버 정보(Progress·Ready·Failed)가 하나도 없으면 숨긴다(영원히 걸려 있지 않게)",
			function()
				local vm = compute({})
				expect(vm.Visible).toBe(false)
				expect(vm.IsFailure).toBe(false)
			end
		)

		t.test("숫자가 아닌 Progress 나 불리언이 아닌 Ready 는 정보 없음으로 본다", function()
			expect(compute({ Progress = "0.5" }).Visible).toBe(false)
			expect(compute({ Ready = "yes" }).Visible).toBe(false)
			expect(compute({ Failed = 3 }).Visible).toBe(false)
		end)

		t.test(
			"진행률이 있으면 보이고 문구는 Strings.MapLoading.Loading 에 퍼센트를 넣은 것이다",
			function()
				local vm = compute({ Progress = 0.42 })
				expect(vm.Visible).toBe(true)
				expect(vm.Percent).toBe(42)
				expect(vm.Text).toBe(string.format(strings.Loading, 42))
				expect(vm.IsFailure).toBe(false)
			end
		)

		t.test("Ready == false 만 있어도(게이트가 닫혀 있다) 0% 로 보인다", function()
			local vm = compute({ Ready = false })
			expect(vm.Visible).toBe(true)
			expect(vm.Percent).toBe(0)
		end)

		-- 경계값: 입력 진행률 → 퍼센트(완료 전에는 99 상한, 0 하한, NaN 은 0)
		for _, case in
			{
				{ "0 은 0%", 0, 0 },
				{ "0.009 는 내림해서 0%", 0.009, 0 },
				{ "0.01 은 1%", 0.01, 1 },
				{ "0.999 는 99%", 0.999, 99 },
				{ "1(아직 준비 완료 아님)도 99%", 1, 99 },
				{ "1 보다 크면 99%", 7, 99 },
				{ "음수는 0%", -0.5, 0 },
				{ "NaN 은 0%", 0 / 0, 0 },
				{ "무한대는 99%", math.huge, 99 },
				{ "-무한대는 0%", -math.huge, 0 },
			}
		do
			t.test("진행률 경계: " .. case[1], function()
				local vm = compute({ Progress = case[2] })
				expect(vm.Percent).toBe(case[3])
				expect(vm.Visible).toBe(true)
			end)
		end

		t.test("퍼센트는 줄어들지 않는다: 이미 보인 값(shownPercent)과 max 를 취한다", function()
			expect(compute({ Progress = 0.3 }, 60).Percent).toBe(60)
			expect(compute({ Progress = 0.7 }, 60).Percent).toBe(70)
			expect(compute({ Progress = 0.6 }, 60).Percent).toBe(60)
		end)

		t.test("shownPercent 가 이상해도 안전하다(nil·음수·NaN 은 0, 100 이상은 99)", function()
			expect(compute({ Progress = 0.1 }, nil).Percent).toBe(10)
			expect(compute({ Progress = 0.1 }, -5).Percent).toBe(10)
			expect(compute({ Progress = 0.1 }, 0 / 0).Percent).toBe(10)
			expect(compute({ Progress = 0.1 }, 100).Percent).toBe(99)
			expect(compute({ Progress = 0.1 }, 250).Percent).toBe(99)
			expect(compute({ Progress = 0.1 }, "60").Percent).toBe(10)
		end)

		t.test("진행 중 퍼센트는 정수다", function()
			for _, progress in { 0.123, 0.5551, 0.9, 1 / 3 } do
				local percent = compute({ Progress = progress }).Percent
				expect(percent).toBe(math.floor(percent))
			end
		end)

		t.test("입력 표를 바꾸지 않는다", function()
			local input = { Progress = 0.5, Ready = false, Failed = nil, SinceDone = 1 }
			local before = TableUtil.deepCopy(input)
			compute(input, 10)
			expect(input).toEqual(before)
		end)
	end)

	t.describe("표시 상태: 준비 완료", function()
		t.test("완료(Ready == true)는 100% 이고 ReadyHideDelay 동안만 보인다(경계 포함)", function()
			local vm = compute({ Ready = true, SinceDone = 0 }, 50, delayedUi)
			expect(vm.Visible).toBe(true)
			expect(vm.Percent).toBe(100)
			expect(vm.Text).toBe(string.format(strings.Loading, 100))
			expect(vm.IsFailure).toBe(false)
			expect(compute({ Ready = true, SinceDone = 1.999 }, 50, delayedUi).Visible).toBe(true)
			expect(compute({ Ready = true, SinceDone = 2 }, 50, delayedUi).Visible).toBe(false)
			expect(compute({ Ready = true, SinceDone = 99 }, 50, delayedUi).Visible).toBe(false)
		end)

		t.test("지연이 0 이면 완료를 본 순간 바로 숨긴다(기본 설정)", function()
			expect(ui.ReadyHideDelay).toBe(0)
			expect(compute({ Ready = true, SinceDone = 0 }).Visible).toBe(false)
			expect(compute({ Ready = true }).Visible).toBe(false)
		end)

		t.test("완료가 오면 진행률 값과 상관없이 100% 다(완료 전에만 99 상한)", function()
			expect(compute({ Ready = true, Progress = 0.2, SinceDone = 0 }, 0, delayedUi).Percent).toBe(100)
			expect(compute({ Ready = true, Progress = 1, SinceDone = 0 }, 99, delayedUi).Percent).toBe(100)
		end)

		t.test(
			"SinceDone 이 없거나 음수·NaN·숫자가 아니면 0(방금 본 것)으로 취급한다",
			function()
				for _, bad in { "x", -5, 0 / 0 } do
					expect(compute({ Ready = true, SinceDone = bad }, 0, delayedUi).Visible).toBe(true)
				end
				expect(compute({ Ready = true }, 0, delayedUi).Visible).toBe(true)
			end
		)
	end)

	t.describe("표시 상태: 실패", function()
		t.test(
			"실패는 FailedShowSeconds 동안 안내 문구로 보이고 그 뒤 숨는다(경계 포함)",
			function()
				local vm = compute({ Failed = "Terrain", SinceDone = 0 }, 37, delayedUi)
				expect(vm.Visible).toBe(true)
				expect(vm.IsFailure).toBe(true)
				expect(vm.Text).toBe(strings.Failed)
				expect(vm.Percent).toBe(37) -- 실패 때는 지금까지 보인 값을 그대로 둔다
				expect(compute({ Failed = "Terrain", SinceDone = 5.999 }, 0, delayedUi).Visible).toBe(true)
				expect(compute({ Failed = "Terrain", SinceDone = 6 }, 0, delayedUi).Visible).toBe(false)
			end
		)

		t.test("실패는 완료보다 우선한다(둘 다 와도 실패 안내)", function()
			local vm = compute({ Failed = "Timeout", Ready = true, SinceDone = 1 }, 10, delayedUi)
			expect(vm.IsFailure).toBe(true)
			expect(vm.Text).toBe(strings.Failed)
			expect(vm.Visible).toBe(true)
		end)

		t.test("실패 안내는 ReadyHideDelay 와 무관하다(기본 설정에서도 보인다)", function()
			expect(compute({ Failed = "Plan", SinceDone = 0 }).Visible).toBe(true)
		end)

		t.test("빈 문자열 Failed 는 실패가 아니다", function()
			local vm = compute({ Failed = "", Progress = 0.5 })
			expect(vm.IsFailure).toBe(false)
			expect(vm.Percent).toBe(50)
		end)
	end)

	t.describe("설정 오류는 메시지에 키가 들어간다", function()
		t.test("FailedShowSeconds·ReadyHideDelay 가 숫자가 아니거나 음수면 오류", function()
			for _, key in { "FailedShowSeconds", "ReadyHideDelay" } do
				local broken = TableUtil.deepCopy(ui)
				broken[key] = "3"
				expect(function()
					compute({ Progress = 0.1 }, 0, broken)
				end).toThrow(key)
				broken[key] = -1
				expect(function()
					compute({ Progress = 0.1 }, 0, broken)
				end).toThrow(key)
			end
		end)

		t.test("문구 표에 Loading·Failed 문자열이 없으면 오류", function()
			expect(function()
				MapLoadingState.compute(ui, { Failed = "x" }, { Progress = 0.1 }, 0)
			end).toThrow("Loading")
			expect(function()
				MapLoadingState.compute(ui, { Loading = "%d%%" }, { Progress = 0.1 }, 0)
			end).toThrow("Failed")
		end)
	end)

	----------------------------------------------------------------------
	-- 배치
	----------------------------------------------------------------------
	t.describe("배치: 아래 가운데 알약", function()
		local base = { PillSize = { 300, 40 }, AnchorY = 0.8, TouchSideFraction = 0.2 }

		t.test(
			"폭 = min(PillSize[1], 화면 너비 × (1 - 2 × TouchSideFraction)), 가운데 정렬, 세로 중심 = 높이 × AnchorY",
			function()
				-- 넓은 화면: 폭은 PillSize[1]
				local wide = MapLoadingState.layout(base, { w = 1000, h = 500 })
				expect(wide).toEqual({ x = 350, y = 380, w = 300, h = 40 })
				-- 좁은 화면(300): 300 × 0.6 = 180
				local narrow = MapLoadingState.layout(base, { w = 300, h = 500 })
				expect(narrow.w).toBeNear(180, 1e-9)
				expect(narrow.x).toBeNear(60, 1e-9)
				-- 경계: 화면 너비 × 0.6 == 300(= 500) 이면 둘이 같다
				expect(MapLoadingState.layout(base, { w = 500, h = 500 }).w).toBeNear(300, 1e-9)
				expect(MapLoadingState.layout(base, { w = 499, h = 500 }).w).toBeLessThan(300)
			end
		)

		t.test(
			"TouchSideFraction 이 클수록 양쪽을 더 비운다(좌우 여백 >= 화면 너비 × 비율)",
			function()
				for _, fraction in { 0, 0.1, 0.2, 0.3, 0.49 } do
					local config = { PillSize = { 300, 40 }, AnchorY = 0.8, TouchSideFraction = fraction }
					local rect = MapLoadingState.layout(config, { w = 400, h = 500 })
					expect(rect.x >= 400 * fraction - 1e-9).toBe(true)
					expect(rect.x + rect.w <= 400 * (1 - fraction) + 1e-9).toBe(true)
				end
			end
		)

		t.test(
			"화면 밖으로 나가면 안쪽으로 민다(아래로 넘침·위로 넘침·알약이 화면보다 큼)",
			function()
				local low = { PillSize = { 300, 40 }, AnchorY = 1, TouchSideFraction = 0.2 }
				local rect = MapLoadingState.layout(low, { w = 1000, h = 500 })
				expect(rect.y + rect.h).toBe(500) -- 세로 중심이 맨 아래여도 아래 끝이 화면 높이
				local high = { PillSize = { 300, 40 }, AnchorY = 0, TouchSideFraction = 0.2 }
				expect(MapLoadingState.layout(high, { w = 1000, h = 500 }).y).toBe(0)
				local tiny = MapLoadingState.layout(base, { w = 1000, h = 30 })
				expect(tiny.y).toBe(0) -- 화면(30)보다 알약(40)이 크면 위쪽에 붙인다
			end
		)

		t.test("항상 화면 안에 들어간다(여러 크기·세로 위치 표본)", function()
			for _, anchorY in { 0, 0.5, 0.84, 0.89, 1, 1.5 } do
				for _, size in { { 200, 150 }, { 360, 533 }, { 556, 312 }, { 1280, 720 }, { 1920, 1080 } } do
					local config = { PillSize = { 300, 40 }, AnchorY = anchorY, TouchSideFraction = 0.2 }
					local rect = MapLoadingState.layout(config, { w = size[1], h = size[2] })
					expect(rect.x >= 0).toBe(true)
					expect(rect.x + rect.w <= size[1] + 1e-9).toBe(true)
					expect(rect.y >= 0).toBe(true)
					expect(rect.y + rect.h <= size[2] + 1e-9).toBe(true)
				end
			end
		end)

		t.test("설정 오류: PillSize 형식·TouchSideFraction 0.5 이상은 오류(메시지에 키)", function()
			expect(function()
				MapLoadingState.layout({ PillSize = { 300 }, AnchorY = 0.5, TouchSideFraction = 0.2 }, { w = 1, h = 1 })
			end).toThrow("PillSize")
			expect(function()
				MapLoadingState.layout(
					{ PillSize = { 300, 40 }, AnchorY = 0.5, TouchSideFraction = 0.5 },
					{ w = 1, h = 1 }
				)
			end).toThrow("TouchSideFraction")
			expect(function()
				MapLoadingState.layout({ PillSize = { 300, 40 }, TouchSideFraction = 0.2 }, { w = 1, h = 1 })
			end).toThrow("AnchorY")
		end)
	end)

	t.describe("배치: 다른 HUD 영역 계산(otherHudRects)", function()
		t.test(
			"1280x720: 각 View 머리말의 식과 같은 자리를 돌려준다(12단계: 진영 변경·포인트·상점·클랜·설정은 왼쪽 아래 열, 카운트다운은 열기 버튼 줄 아래)",
			function()
				local screen = { w = 1280, h = 720 }
				local rects = MapLoadingState.otherHudRects(Ui, screen, FACTION_COUNT)
				local faction, points, shop, clan = Ui.FactionSelect, Ui.PointsHud, Ui.Shop, Ui.Clan
				local stack = MapLoadingState.coreStack(Ui)
				local top = points.AnchorY * (screen.h - stack.Height - points.Margin)
				expect(rects.ChangeButton).toEqual({
					x = points.Margin,
					y = top,
					w = faction.ChangeButtonSize[1],
					h = faction.ChangeButtonSize[2],
				})
				local pointsY = top + faction.ChangeButtonSize[2] + faction.ChangeButtonGap
				expect(rects.Points).toEqual({ x = points.Margin, y = pointsY, w = points.Size[1], h = points.Size[2] })
				local shopY = pointsY + points.Size[2] + shop.OpenButtonGap
				expect(rects.ShopButton).toEqual({
					x = points.Margin,
					y = shopY,
					w = shop.OpenButtonSize[1],
					h = shop.OpenButtonSize[2],
				})
				local clanY = shopY + shop.OpenButtonSize[2] + clan.OpenButtonGap
				expect(rects.ClanButton).toEqual({
					x = points.Margin,
					y = clanY,
					w = clan.OpenButtonSize[1],
					h = clan.OpenButtonSize[2],
				})
				expect(rects.SettingsButton).toEqual({
					x = points.Margin,
					y = clanY + clan.OpenButtonSize[2] + Ui.Settings.OpenButtonGap,
					w = Ui.Settings.OpenButtonSize[1],
					h = Ui.Settings.OpenButtonSize[2],
				})
				-- 카운트다운: 위쪽 가운데, 열기 버튼 줄 아래. 폭은 CountdownMaxWidth 와 화면 너비 - 2 × 여백 중 작은 쪽
				expect(rects.Countdown.w).toBe(
					math.min(faction.CountdownMaxWidth, 1280 - 2 * faction.ChangeButtonMargin)
				)
				expect(rects.Countdown.x + rects.Countdown.w / 2).toBeNear(640, 1e-9)
				expect(rects.Countdown.y).toBe(MapLoadingState.countdownTop(Ui))
				expect(rects.Countdown.h).toBe(
					faction.CountdownLines * faction.CountdownTextSize + 2 * faction.ButtonSpacing
				)
			end
		)

		t.test(
			"왼쪽 아래 열(coreStack): AnchorY 1 이면 아래 여백(Margin)에 붙어 화면 높이와 상관없이 같은 오프셋으로 쌓이고, 낮은 화면에서도 화면 안에 다 들어간다",
			function()
				for _, size in { { 300, 533 }, { 556, 312.5 }, { 1280, 720 } } do
					local rects = MapLoadingState.otherHudRects(Ui, { w = size[1], h = size[2] }, FACTION_COUNT)
					local bottom = rects.SettingsButton.y + rects.SettingsButton.h
					expect(bottom).toBeNear(size[2] - Ui.PointsHud.Margin, 1e-9)
					expect(rects.ChangeButton.y >= 0).toBe(true)
					-- 위에서 아래로: 진영 변경 → 포인트 → 상점 → 클랜 → 설정, 서로 겹치지 않는다
					local order =
						{ rects.ChangeButton, rects.Points, rects.ShopButton, rects.ClanButton, rects.SettingsButton }
					for index = 2, #order do
						expect(order[index].y >= order[index - 1].y + order[index - 1].h).toBe(true)
						expect(order[index].x).toBe(Ui.PointsHud.Margin)
					end
				end
				expect(MapLoadingState.coreStack(Ui).Height).toBeGreaterThan(0)
			end
		)

		t.test("AnchorY 0 이면 열이 위쪽에 붙는다(0 ~ 1 사이 비례, 1 보다 크면 오류)", function()
			local top = table.clone(Ui)
			top.PointsHud = table.clone(Ui.PointsHud)
			top.PointsHud.AnchorY = 0
			expect(MapLoadingState.otherHudRects(top, { w = 556, h = 312 }, FACTION_COUNT).ChangeButton.y).toBe(0)
			top.PointsHud.AnchorY = 1.5
			expect(function()
				MapLoadingState.coreStack(top)
			end).toThrow("AnchorY")
		end)

		t.test(
			"Settings 구역이 없으면(시험용 설정) 설정 칸·무전 자리 없이 클랜 버튼까지만 쌓는다",
			function()
				local noSettings = table.clone(Ui)
				noSettings.Settings = nil
				local rects = MapLoadingState.otherHudRects(noSettings, { w = 556, h = 312 }, FACTION_COUNT)
				expect(rects.SettingsButton).toBeNil()
				expect(rects.RadioSlot).toBeNil()
				expect(rects.ClanButton.y + rects.ClanButton.h).toBeNear(312 - Ui.PointsHud.Margin, 1e-9)
			end
		)

		t.test("터치 무전 버튼 자리(RadioSlot): 설정 버튼 오른쪽 같은 줄", function()
			local rects = MapLoadingState.otherHudRects(Ui, { w = 300, h = 533 }, FACTION_COUNT)
			local slot, settings = rects.RadioSlot, rects.SettingsButton
			expect(slot.x).toBe(settings.x + settings.w + Ui.Settings.OpenButtonGap)
			expect(slot.y + slot.h / 2).toBeNear(settings.y + settings.h / 2, 1e-9)
			expect(slot.w).toBe(Ui.Radio.TouchButtonSize[1])
		end)

		t.test("Config.Ui 에 필요한 구역이 없으면 오류", function()
			expect(function()
				MapLoadingState.otherHudRects({ PointsHud = Ui.PointsHud }, { w = 1280, h = 720 }, FACTION_COUNT)
			end).toThrow("Config.Ui")
			expect(function()
				MapLoadingState.otherHudRects(Ui, { w = 1280, h = 720 }, 0)
			end).toThrow("factionCount")
		end)

		t.test(
			"진영 선택 패널(FactionPanel): FactionSelectView.relayout 과 같은 크기·가운데 정렬",
			function()
				local faction = Ui.FactionSelect
				-- 내용 높이 = 위아래 안쪽 여백 + 제목 + 진영 버튼들 + 결과 메시지 + 항목 사이 간격
				local content = 2 * faction.ButtonSpacing
					+ faction.TitleHeight
					+ FACTION_COUNT * faction.ButtonHeight
					+ faction.MessageHeight
					+ (FACTION_COUNT + 1) * faction.ButtonSpacing
				-- 넉넉한 화면: 폭은 PanelWidth, 높이는 내용 높이, 가운데
				local roomy = MapLoadingState.otherHudRects(Ui, { w = 1280, h = 720 }, FACTION_COUNT).FactionPanel
				expect(roomy).toEqual({
					x = (1280 - faction.PanelWidth) / 2,
					y = (720 - content) / 2,
					w = faction.PanelWidth,
					h = content,
				})
				-- 낮은 화면(휴대폰 가로 논리 크기): 높이는 화면 높이 - 2 × 여백, 폭은 화면 너비 - 2 × 여백 이하
				local low = MapLoadingState.otherHudRects(Ui, { w = 556, h = 312.5 }, FACTION_COUNT).FactionPanel
				expect(low.h).toBeNear(312.5 - 2 * faction.ChangeButtonMargin, 1e-9)
				expect(low.y).toBeNear(faction.ChangeButtonMargin, 1e-9)
				expect(low.w).toBeNear(556 - 2 * faction.ChangeButtonMargin, 1e-9) -- 화면 너비 - 2 × 여백 < PanelWidth 이므로 좁아진다
			end
		)
	end)

	-- 겹침 없음: 실제 기기 화면 크기(실제 px)를 UIScale(모바일 1.2 · PC 1)로 나눈 "배율 적용 전 px" 에서 검사한다
	local MIN_GAP = 4 -- 알약과 다른 버튼 사이에 남기는 최소 간격(px)
	local SCREENS = {
		{ name = "휴대폰 세로 360x640", size = { 360, 640 }, mobile = true },
		{ name = "휴대폰 세로 390x844", size = { 390, 844 }, mobile = true },
		{ name = "휴대폰 가로 667x375", size = { 667, 375 }, mobile = true },
		{ name = "휴대폰 가로 844x390", size = { 844, 390 }, mobile = true },
		{ name = "휴대폰 가로 932x430", size = { 932, 430 }, mobile = true },
		{ name = "태블릿 1024x768", size = { 1024, 768 }, mobile = false },
		{ name = "PC 800x600", size = { 800, 600 }, mobile = false },
		{ name = "PC 1280x720", size = { 1280, 720 }, mobile = false },
		{ name = "PC 1920x1080", size = { 1920, 1080 }, mobile = false },
	}
	local Platform = t.load("shared/Config/Platform")

	local function overlaps(a, b, gap)
		return a.x < b.x + b.w + gap and b.x < a.x + a.w + gap and a.y < b.y + b.h + gap and b.y < a.y + a.h + gap
	end

	t.describe(
		"겹침 없음(여러 화면 크기): 알약은 다른 HUD 와 겹치지 않고 화면 안에 있다",
		function()
			for _, screen in SCREENS do
				t.test(screen.name, function()
					local scale = if screen.mobile then Platform.Mobile.UiScale else Platform.Pc.UiScale
					local logical = { w = screen.size[1] / scale, h = screen.size[2] / scale }
					local pill = MapLoadingState.layout(ui, logical)
					-- 화면 안
					expect(pill.x >= 0 and pill.x + pill.w <= logical.w).toBe(true)
					expect(pill.y >= 0 and pill.y + pill.h <= logical.h).toBe(true)
					-- 아래 가운데: 가로 가운데 정렬, 세로 중심이 화면 아래쪽 절반
					expect(pill.x + pill.w / 2).toBeNear(logical.w / 2, 1e-6)
					expect(pill.y + pill.h / 2 > logical.h / 2).toBe(true)
					-- 다른 HUD
					for name, rect in MapLoadingState.otherHudRects(Ui, logical, FACTION_COUNT) do
						-- 가운데 진영 선택 패널은 아래의 별도 시험이 본다(낮은 화면에서는 패널이 알약 자리까지 내려온다).
						-- 12단계: 맵 생성 중은 진영을 고르기 전이라 포인트·상점·클랜·진영 변경 버튼은 아직 보이지 않는다(각 View 가 숨긴다). 설정 버튼과 카운트다운 자리만 비운다.
						if name ~= "SettingsButton" and name ~= "Countdown" then
							continue
						end
						if overlaps(pill, rect, MIN_GAP) then
							error(
								string.format(
									"%s: 알약(x %.1f y %.1f w %.1f h %.1f)이 %s(x %.1f y %.1f w %.1f h %.1f)와 겹친다",
									screen.name,
									pill.x,
									pill.y,
									pill.w,
									pill.h,
									name,
									rect.x,
									rect.y,
									rect.w,
									rect.h
								)
							)
						end
					end
				end)
			end

			-- 진영 선택 패널(가운데, 높이 = min(내용, 화면 높이 - 2 × 여백))은 낮은 화면에서 알약 자리까지 내려온다.
			-- 알약은 입력을 막지 않고(Active=false) 맵 생성 중에만 보이는 짧은 문구라 지금은 허용하되(D-074, 12단계에서 확정),
			-- 어느 화면 크기에서 겹치는지를 여기에 못 박아 둔다 — 배치가 바뀌어 겹침이 생기거나 사라지면 이 시험이 알려 준다.
			local PANEL_OVERLAP_SCREENS = {
				["휴대폰 세로 360x640"] = true,
				["휴대폰 가로 667x375"] = true,
				["휴대폰 가로 844x390"] = true,
				["휴대폰 가로 932x430"] = true,
				["PC 800x600"] = true,
			}
			t.test(
				"진영 선택 패널과 겹치는 화면 크기는 PANEL_OVERLAP_SCREENS 와 정확히 같다(그 밖의 화면에서는 겹치지 않는다)",
				function()
					for _, screen in SCREENS do
						local scale = if screen.mobile then Platform.Mobile.UiScale else Platform.Pc.UiScale
						local logical = { w = screen.size[1] / scale, h = screen.size[2] / scale }
						local pill = MapLoadingState.layout(ui, logical)
						local panel = MapLoadingState.otherHudRects(Ui, logical, FACTION_COUNT).FactionPanel
						local expected = PANEL_OVERLAP_SCREENS[screen.name] == true
						if overlaps(pill, panel, 0) ~= expected then
							error(
								string.format(
									"%s: 알약(y %.1f~%.1f)과 진영 패널(y %.1f~%.1f)의 겹침은 %s 여야 하는데 반대다",
									screen.name,
									pill.y,
									pill.y + pill.h,
									panel.y,
									panel.y + panel.h,
									tostring(expected)
								)
							)
						end
					end
				end
			)

			t.test(
				"모바일은 양쪽 TouchSideFraction 만큼 비운다(이동 스틱·점프 버튼 자리)",
				function()
					for _, screen in SCREENS do
						if screen.mobile then
							local logical = {
								w = screen.size[1] / Platform.Mobile.UiScale,
								h = screen.size[2] / Platform.Mobile.UiScale,
							}
							local pill = MapLoadingState.layout(ui, logical)
							expect(pill.x >= logical.w * ui.TouchSideFraction - 1e-9).toBe(true)
							expect(logical.w - (pill.x + pill.w) >= logical.w * ui.TouchSideFraction - 1e-9).toBe(true)
						end
					end
				end
			)
		end
	)

	t.describe("설정 정합(Ui.MapLoading)", function()
		t.test(
			"DisplayOrder 는 진영 선택 화면보다 크고, 완료 지연·실패 시간은 0 이상이다",
			function()
				expect(ui.DisplayOrder).toBeGreaterThan(Ui.FactionSelect.DisplayOrder)
				expect(ui.ReadyHideDelay).toBeGreaterThanOrEqual(0)
				expect(ui.FailedShowSeconds).toBeGreaterThan(0)
			end
		)
	end)
end
