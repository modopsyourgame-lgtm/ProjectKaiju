--!nonstrict
-- 8단계 base-logic: Logic/BaseUiState 반파·재건 알림(토스트) 상태·문구·배치. 계약: docs/stages/stage-8.md §3.5·§9.2, 결정 D-207.
-- 사양 문장: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다"(알림) · "PC·모바일 모두 지원"(배치 겹침 0).
-- 문구·시간 규칙은 이 파일의 고정 설정으로 시험하고, 배치는 실제 Config.Ui 로 6개 화면을 본다.
return function(t)
	local expect = t.expect
	local State = t.load("shared/Logic/BaseUiState")
	local SpawnChoiceUiState = t.load("shared/Logic/SpawnChoiceUiState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Factions = t.load("shared/Data/Factions")
	local Platform = t.load("shared/Config/Platform")
	local Ui = t.load("shared/Config/Ui")

	local CLIENT = { ToastSeconds = 6, MaxVisible = 3, MaxIdLength = 64 }
	local UI = { FadeSeconds = 0.4 }
	local STRINGS = {
		Base = {
			HalfDestroyed = "%s 반파 — %d분 뒤 재건",
			Rebuilt = "%s 재건 완료",
			UnknownName = "기지",
			Names = { BaseNorth = "북부 기지" },
		},
	}

	local function payload(extra)
		local value = { BaseId = "BaseNorth", Event = "HalfDestroyed", RebuildAt = 2000, ServerTime = 200 }
		for key, v in extra or {} do
			value[key] = if v == "<nil>" then nil else v
		end
		return value
	end

	local function halfEvent(baseId, rebuildAt)
		return { BaseId = baseId, Event = "HalfDestroyed", RebuildAt = rebuildAt, ServerTime = 0 }
	end

	t.describe("parseEvent: 서버 이벤트 검증", function()
		t.test("올바른 반파 이벤트는 새 표로 돌려주고 남는 필드는 버린다", function()
			local input = payload({ Extra = "x" })
			local event = State.parseEvent(CLIENT, input)
			expect(event).toEqual({ BaseId = "BaseNorth", Event = "HalfDestroyed", RebuildAt = 2000, ServerTime = 200 })
			expect(event).never.toBe(input)
		end)

		t.test("재건 이벤트의 RebuildAt 은 0 으로 본다(어떤 값이 와도)", function()
			expect(State.parseEvent(CLIENT, payload({ Event = "Rebuilt", RebuildAt = 0 })).RebuildAt).toBe(0)
			expect(State.parseEvent(CLIENT, payload({ Event = "Rebuilt", RebuildAt = "<nil>" })).RebuildAt).toBe(0)
			expect(State.parseEvent(CLIENT, payload({ Event = "Rebuilt", RebuildAt = 555 })).RebuildAt).toBe(0)
		end)

		t.test(
			"형식이 어긋나면 nil: 비표·BaseId 길이·Event 종류·ServerTime·반파의 RebuildAt",
			function()
				local bad = {
					"text",
					5,
					payload({ BaseId = "" }),
					payload({ BaseId = string.rep("x", 65) }),
					payload({ BaseId = 5 }),
					payload({ BaseId = "<nil>" }),
					payload({ Event = "Exploded" }),
					payload({ Event = 1 }),
					payload({ ServerTime = 0 / 0 }),
					payload({ ServerTime = "1" }),
					payload({ ServerTime = math.huge }),
					payload({ RebuildAt = 0 }),
					payload({ RebuildAt = -5 }),
					payload({ RebuildAt = 0 / 0 }),
					payload({ RebuildAt = "<nil>" }),
					payload({ RebuildAt = math.huge }),
				}
				for index, value in bad do
					expect({ index, State.parseEvent(CLIENT, value) }).toEqual({ index, nil })
				end
				expect(State.parseEvent(CLIENT, nil)).toBeNil()
			end
		)

		t.test("BaseId 길이 경계: 1 글자·MaxIdLength 글자는 통과", function()
			expect(State.parseEvent(CLIENT, payload({ BaseId = "x" }))).never.toBeNil()
			expect(State.parseEvent(CLIENT, payload({ BaseId = string.rep("x", 64) }))).never.toBeNil()
		end)
	end)

	t.describe("dedupKey · accept: 같은 반파·재건은 한 번만", function()
		t.test("키 = BaseId|Event|floor(RebuildAt)", function()
			expect(State.dedupKey(halfEvent("B", 2000.9))).toBe("B|HalfDestroyed|2000")
			expect(State.dedupKey({ BaseId = "B", Event = "Rebuilt", RebuildAt = 0, ServerTime = 5 })).toBe(
				"B|Rebuilt|0"
			)
		end)

		t.test(
			"처음은 true 로 표시하고 같은 키는 false, 다른 RebuildAt·기지·종류는 새로 받는다",
			function()
				local seen = {}
				expect(State.accept(seen, halfEvent("B", 2000))).toBe(true)
				expect(State.accept(seen, halfEvent("B", 2000.4))).toBe(false) -- 이벤트와 접속 동기화가 같은 반파를 보낸 경우
				expect(State.accept(seen, halfEvent("B", 3800))).toBe(true) -- 재건 뒤 새 반파
				expect(State.accept(seen, halfEvent("C", 2000))).toBe(true)
				expect(State.accept(seen, { BaseId = "B", Event = "Rebuilt", RebuildAt = 0, ServerTime = 1 })).toBe(
					true
				)
				expect(State.accept(seen, { BaseId = "B", Event = "Rebuilt", RebuildAt = 0, ServerTime = 9 })).toBe(
					false
				)
			end
		)
	end)

	t.describe("minutesLeft: 올림, 최소 1", function()
		t.test("초 → 분 올림", function()
			expect(State.minutesLeft(1800)).toBe(30)
			expect(State.minutesLeft(1799.9)).toBe(30)
			expect(State.minutesLeft(1801)).toBe(31)
			expect(State.minutesLeft(60)).toBe(1)
			expect(State.minutesLeft(61)).toBe(2)
			expect(State.minutesLeft(0.1)).toBe(1)
		end)

		t.test("0 이하·비유한은 1", function()
			for _, value in { 0, -30, 0 / 0, math.huge, -math.huge } do
				expect({ value ~= value and "nan" or value, State.minutesLeft(value) }).toEqual({
					value ~= value and "nan" or value,
					1,
				})
			end
		end)
	end)

	t.describe("baseName · message: 문구", function()
		t.test("알려진 기지는 이름, 모르는 기지는 UnknownName", function()
			expect(State.baseName(STRINGS, "BaseNorth")).toBe("북부 기지")
			expect(State.baseName(STRINGS, "BaseMystery")).toBe("기지")
		end)

		t.test(
			"반파: '<기지> 반파 — N분 뒤 재건'(남은 분 = 올림(RebuildAt - 서버 시각))",
			function()
				expect(State.message(STRINGS, halfEvent("BaseNorth", 2000), 200)).toBe(
					"북부 기지 반파 — 30분 뒤 재건"
				)
				expect(State.message(STRINGS, halfEvent("BaseNorth", 2000), 1000.5)).toBe(
					"북부 기지 반파 — 17분 뒤 재건"
				)
				expect(State.message(STRINGS, halfEvent("BaseNorth", 2000), 1999)).toBe(
					"북부 기지 반파 — 1분 뒤 재건"
				)
				expect(State.message(STRINGS, halfEvent("BaseMystery", 2000), 5000)).toBe(
					"기지 반파 — 1분 뒤 재건"
				)
			end
		)

		t.test("재건: '<기지> 재건 완료'", function()
			expect(
				State.message(STRINGS, { BaseId = "BaseNorth", Event = "Rebuilt", RebuildAt = 0, ServerTime = 1 }, 1)
			).toBe("북부 기지 재건 완료")
		end)

		t.test("모르는 Event 는 error, Strings.Base 가 없어도 error", function()
			expect(pcall(State.message, STRINGS, { BaseId = "B", Event = "Boom", RebuildAt = 0, ServerTime = 0 }, 0)).toBe(
				false
			)
			expect(pcall(State.baseName, {}, "B")).toBe(false)
		end)
	end)

	t.describe("eventsFromAttributes: 접속 동기화는 반파·남은 시간 있는 기지만", function()
		t.test(
			"HalfDestroyed 이고 RebuildAt > 서버 시각인 기지만 이벤트로, 입력 순서를 지킨다",
			function()
				local events = State.eventsFromAttributes({
					{ BaseId = "A", State = "HalfDestroyed", RebuildAt = 3000 },
					{ BaseId = "B", State = "Intact", RebuildAt = 0 },
					{ BaseId = "C", State = "HalfDestroyed", RebuildAt = 2500 },
				}, 1000)
				expect(events).toEqual({
					{ BaseId = "A", Event = "HalfDestroyed", RebuildAt = 3000, ServerTime = 1000 },
					{ BaseId = "C", Event = "HalfDestroyed", RebuildAt = 2500, ServerTime = 1000 },
				})
			end
		)

		t.test(
			"이미 지난·정확히 같은 재건 시각, 잘못된 값, 모르는 상태는 알림 없음",
			function()
				local events = State.eventsFromAttributes({
					{ BaseId = "past", State = "HalfDestroyed", RebuildAt = 900 },
					{ BaseId = "same", State = "HalfDestroyed", RebuildAt = 1000 },
					{ BaseId = "nan", State = "HalfDestroyed", RebuildAt = 0 / 0 },
					{ BaseId = "str", State = "HalfDestroyed", RebuildAt = "9999" },
					{ BaseId = "nil", State = "HalfDestroyed" },
					{ BaseId = "weird", State = "Boom", RebuildAt = 9999 },
					{ BaseId = "lower", State = "halfdestroyed", RebuildAt = 9999 },
				}, 1000)
				expect(events).toEqual({})
				expect(
					State.eventsFromAttributes({ { BaseId = "A", State = "HalfDestroyed", RebuildAt = 3000 } }, 0 / 0)
				).toEqual({})
			end
		)
	end)

	t.describe("compute: 최근 N개·만료·페이드", function()
		local function toast(baseId, at, event)
			local ev = event or halfEvent(baseId, 2000)
			return { Key = State.dedupKey(ev), Event = ev, At = at }
		end
		local function compute(toasts, now)
			return State.compute({
				Toasts = toasts,
				Now = now,
				ServerNow = 200,
				CfgClient = CLIENT,
				UiCfg = UI,
				Strings = STRINGS,
			})
		end
		local function keys(view)
			local list = {}
			for _, row in view.Rows do
				table.insert(list, row.Key)
			end
			return list
		end

		t.test(
			"표시 대상 = 0 <= Now - At < ToastSeconds(만료·미래 At 제외, 경계: 6 초에 만료)",
			function()
				local toasts = { toast("A", 10), toast("B", 14), toast("C", 15) }
				expect(#compute(toasts, 15.99).Rows).toBe(3) -- A 는 5.99 초째
				expect(#compute(toasts, 16).Rows).toBe(2) -- A 정확히 6 초 → 만료
				expect(#compute(toasts, 13).Rows).toBe(1) -- B·C(미래 At)는 제외
				expect(#compute(toasts, 100).Rows).toBe(0)
				expect(#compute(toasts, 0 / 0).Rows).toBe(0)
			end
		)

		t.test("최신이 위(At 내림차순), At 이 같으면 입력 뒤쪽이 위", function()
			local view = compute({ toast("A", 10), toast("B", 12), toast("C", 11), toast("D", 12) }, 13)
			expect(keys(view)).toEqual({
				State.dedupKey(halfEvent("D", 2000)),
				State.dedupKey(halfEvent("B", 2000)),
				State.dedupKey(halfEvent("C", 2000)),
			})
		end)

		t.test("가장 최근 MaxVisible(3) 개만: 넘치면 가장 오래된 것부터 빠진다", function()
			local view = compute({ toast("A", 10), toast("B", 11), toast("C", 12), toast("D", 13) }, 14)
			expect(#view.Rows).toBe(3)
			expect(view.Rows[3].Key).toBe(State.dedupKey(halfEvent("B", 2000)))
		end)

		t.test("행 = Key·Text(message)·Kind(Event 종류)·Alpha", function()
			local rebuilt = { BaseId = "BaseNorth", Event = "Rebuilt", RebuildAt = 0, ServerTime = 1 }
			local view =
				compute({ toast("BaseNorth", 10, halfEvent("BaseNorth", 2000)), toast("BaseNorth", 11, rebuilt) }, 12)
			expect(view.Rows[1].Kind).toBe("Rebuilt")
			expect(view.Rows[1].Text).toBe("북부 기지 재건 완료")
			expect(view.Rows[2].Kind).toBe("HalfDestroyed")
			expect(view.Rows[2].Text).toBe("북부 기지 반파 — 30분 뒤 재건")
		end)

		t.test("Alpha: 남은 시간이 FadeSeconds 이상이면 1, 아니면 남은 시간 / FadeSeconds", function()
			local function alphaAt(now)
				return compute({ toast("A", 10) }, now).Rows[1].Alpha
			end
			expect(alphaAt(10)).toBe(1)
			expect(alphaAt(15.6)).toBe(1) -- 남은 0.4 = FadeSeconds 경계
			expect(alphaAt(15.8)).toBeNear(0.5, 1e-9)
			expect(alphaAt(15.99)).toBeNear(0.025, 1e-6)
		end)

		t.test("입력 표를 바꾸지 않는다", function()
			local toasts = { toast("B", 12), toast("A", 10) }
			compute(toasts, 13)
			expect(toasts[1].Key).toBe(State.dedupKey(halfEvent("B", 2000)))
			expect(#toasts).toBe(2)
		end)
	end)

	t.describe("toastRects: 위쪽 가운데 세로 열", function()
		local UIR = { Size = { 420, 52 }, AnchorGap = 10, Gap = 6, ScreenMargin = 8 }
		local ANCHOR = { x = 100, y = 60, w = 160, h = 44 }

		t.test("가운데 정렬·첫 y = 앵커 아랫면 + AnchorGap·다음 y = 이전 + 높이 + Gap", function()
			local rects = State.toastRects(UIR, { w = 1000, h = 600 }, ANCHOR, 3)
			expect(rects).toEqual({
				{ x = 290, y = 114, w = 420, h = 52 },
				{ x = 290, y = 172, w = 420, h = 52 },
				{ x = 290, y = 230, w = 420, h = 52 },
			})
		end)

		t.test(
			"좁은 화면은 너비를 화면 - 2 × ScreenMargin 으로 줄이고 0 아래로 안 내려간다",
			function()
				expect(State.toastRects(UIR, { w = 360, h = 640 }, ANCHOR, 1)[1]).toEqual({
					x = 8,
					y = 114,
					w = 344,
					h = 52,
				})
				local tiny = State.toastRects(UIR, { w = 10, h = 640 }, ANCHOR, 1)[1]
				expect({ tiny.x, tiny.w }).toEqual({ 5, 0 })
			end
		)

		t.test(
			"아랫면이 화면을 넘는 줄부터는 만들지 않는다(앞에서부터 들어가는 만큼만)",
			function()
				-- 첫 줄 아랫면 166, 둘째 224: 화면 높이 224 면 둘, 223 이면 하나
				expect(#State.toastRects(UIR, { w = 1000, h = 224 }, ANCHOR, 5)).toBe(2)
				expect(#State.toastRects(UIR, { w = 1000, h = 223 }, ANCHOR, 5)).toBe(1)
				expect(#State.toastRects(UIR, { w = 1000, h = 100 }, ANCHOR, 5)).toBe(0)
				expect(#State.toastRects(UIR, { w = 1000, h = 600 }, ANCHOR, 0)).toBe(0)
				expect(#State.toastRects(UIR, { w = 1000, h = 600 }, ANCHOR, 0 / 0)).toBe(0)
			end
		)
	end)

	t.describe("toastRects: Avoid(다른 HUD 피하기)·폴백", function()
		local UIR = { Size = { 100, 20 }, AnchorGap = 4, Gap = 2, ScreenMargin = 5, MinWidth = 60 }
		local SCREEN = { w = 400, h = 300 }
		local ANCHOR = { x = 150, y = 10, w = 100, h = 20 }
		local function area(a, b)
			local w = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
			local h = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
			if w <= 0 or h <= 0 then
				return 0
			end
			return w * h
		end

		t.test("Avoid 와 겹치지 않으면 기본 자리(앵커 아래 가운데)를 그대로 쓴다", function()
			local far = { x = 0, y = 200, w = 50, h = 50 }
			local rects = State.toastRects(UIR, SCREEN, ANCHOR, 3, { Avoid = { far }, Slots = 3 })
			expect(rects).toEqual({
				{ x = 150, y = 34, w = 100, h = 20 },
				{ x = 150, y = 56, w = 100, h = 20 },
				{ x = 150, y = 78, w = 100, h = 20 },
			})
		end)

		t.test(
			"기본 자리가 Avoid 와 겹치면 빈자리로 옮기고 겹침 0·화면 안·MinWidth 이상",
			function()
				local block = { x = 100, y = 30, w = 200, h = 40 } -- 앵커 바로 아래를 막는다
				local rects = State.toastRects(UIR, SCREEN, ANCHOR, 3, { Avoid = { block }, Slots = 3 })
				expect(#rects).toBe(3)
				for index, rect in rects do
					expect({ index, area(rect, block), area(rect, ANCHOR) }).toEqual({ index, 0, 0 })
					local inside = rect.x >= 0
						and rect.y >= 0
						and rect.x + rect.w <= SCREEN.w
						and rect.y + rect.h <= SCREEN.h
					expect({ index, inside }).toEqual({ index, true })
					expect(rect.w >= UIR.MinWidth).toBe(true)
					if index > 1 then
						expect(rects[index].y).toBe(rects[index - 1].y + 22)
					end
				end
			end
		)

		t.test(
			"기본 자리가 일부만 들어가고 폴백도 더 못 찾으면 기본 자리를 유지한다(최소 1줄)",
			function()
				-- 화면 높이 100: 기본 자리는 y=34, 56 두 줄(78 + 20 = 98 은 Avoid 가 막는다). 위쪽 빈자리는 앵커·Avoid 때문에 2줄 이상 못 만든다
				local screen = { w = 400, h = 100 }
				local block = { x = 0, y = 70, w = 400, h = 30 }
				local rects = State.toastRects(UIR, screen, ANCHOR, 3, { Avoid = { block }, Slots = 3 })
				expect(#rects >= 1).toBe(true)
				for _, rect in rects do
					expect(area(rect, block)).toBe(0)
				end
			end
		)

		t.test("Slots 가 있으면 count 가 달라도 줄 i 의 자리는 같다(폴백 포함)", function()
			local block = { x = 100, y = 30, w = 200, h = 40 }
			local full = State.toastRects(UIR, SCREEN, ANCHOR, 3, { Avoid = { block }, Slots = 3 })
			for count = 1, 3 do
				local part = State.toastRects(UIR, SCREEN, ANCHOR, count, { Avoid = { block }, Slots = 3 })
				expect(#part).toBe(count)
				for index = 1, count do
					expect(part[index]).toEqual(full[index])
				end
			end
		end)

		t.test("빈자리 너비가 MinWidth 보다 좁으면 옮기지 않는다(줄 0개)", function()
			local wall = { x = 0, y = 0, w = 400, h = 300 } -- 화면 전체가 막혀 있다
			expect(#State.toastRects(UIR, SCREEN, ANCHOR, 3, { Avoid = { wall }, Slots = 3 })).toBe(0)
			local almost = { x = 0, y = 0, w = 345, h = 300 } -- 오른쪽 50px 만 비어 있다(MinWidth 60 미만)
			expect(#State.toastRects(UIR, SCREEN, ANCHOR, 3, { Avoid = { almost }, Slots = 3 })).toBe(0)
		end)

		t.test(
			"너비가 줄어든 빈자리: 가장 넓은 빈 구간을 쓰고 장애물과 겹치지 않는다",
			function()
				local middle = { x = 100, y = 0, w = 200, h = 300 }
				local rects = State.toastRects(UIR, SCREEN, ANCHOR, 1, { Avoid = { middle }, Slots = 1 })
				expect(#rects).toBe(1)
				expect(rects[1].w).toBeNear(93, 1e-6) -- 5 ~ (100 - Gap 2) = 93px (오른쪽 구간 305~395 는 90px)
				expect(area(rects[1], middle)).toBe(0)
			end
		)

		t.test("Avoid 가 없으면 폴백을 하지 않는다(기존 규칙 그대로)", function()
			expect(#State.toastRects(UIR, { w = 400, h = 40 }, ANCHOR, 3)).toBe(0)
			expect(#State.toastRects(UIR, { w = 400, h = 40 }, ANCHOR, 3, {})).toBe(0)
		end)
	end)

	t.describe(
		"toastRects: 실제 Config.Ui 로 6개 화면·PC/터치, 첫 줄이 보이고 화면 안·모든 HUD 와 겹침 0(허용치 0)",
		function()
			local SCREENS = {
				{ w = 360, h = 640 },
				{ w = 667, h = 375 },
				{ w = 844, h = 390 },
				{ w = 932, h = 430 },
				{ w = 1280, h = 720 },
				{ w = 1920, h = 1080 },
			}

			local function overlaps(a, b)
				return a.x < b.x + b.w - 1e-6
					and b.x < a.x + a.w - 1e-6
					and a.y < b.y + b.h - 1e-6
					and b.y < a.y + a.h - 1e-6
			end

			for _, touch in { false, true } do
				local scale = if touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
				for _, real in SCREENS do
					local screen = { w = real.w / scale, h = real.h / scale }
					local name = real.w .. "x" .. real.h .. (if touch then " 터치" else " PC")
					t.test(name .. ": 첫 줄 이상·화면 안·모든 HUD 와 겹침 0", function()
						local vehicleRect = VehicleUiState.openButtonRect(Ui, screen)
						local spawnRect = SpawnChoiceUiState.buttonRect(Ui.SpawnChoice, screen, vehicleRect)
						local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
						local avoid = {
							vehicleRect,
							spawnRect,
							others.ChangeButton,
							others.Countdown,
							others.Points,
							others.ShopButton,
							others.ClanButton,
						}
						local rects = State.toastRects(Ui.BaseToast, screen, spawnRect, 3, { Avoid = avoid, Slots = 3 })
						expect(#rects >= 1).toBe(true)
						for index, rect in rects do
							local inside = rect.x >= 0
								and rect.y >= 0
								and rect.x + rect.w <= screen.w
								and rect.y + rect.h <= screen.h
							expect({ index, inside }).toEqual({ index, true })
							for hudIndex, hud in avoid do
								expect({ index, hudIndex, overlaps(rect, hud) }).toEqual({ index, hudIndex, false })
							end
						end
						for index = 2, #rects do
							expect(overlaps(rects[index], rects[index - 1])).toBe(false)
						end
					end)
				end
			end

			t.test(
				"Avoid 없이 기본 규칙만 쓰면 6개 화면에서 첫 줄이 만들어지고 두 버튼과 겹치지 않는다",
				function()
					for _, screen in SCREENS do
						local vehicleRect = VehicleUiState.openButtonRect(Ui, screen)
						local spawnRect = SpawnChoiceUiState.buttonRect(Ui.SpawnChoice, screen, vehicleRect)
						local maxCount = #State.toastRects(Ui.BaseToast, screen, spawnRect, 99)
						expect({ screen.w, screen.h, maxCount >= 1 }).toEqual({ screen.w, screen.h, true })
						local rects = State.toastRects(Ui.BaseToast, screen, spawnRect, 3)
						for index, rect in rects do
							expect({ screen.w, index, overlaps(rect, spawnRect) }).toEqual({ screen.w, index, false })
							expect({ screen.w, index, overlaps(rect, vehicleRect) }).toEqual({ screen.w, index, false })
						end
					end
				end
			)
		end
	)
end
