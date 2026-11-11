--!nonstrict
-- 12-다 QualityUiState 스펙(설정 UI 모델·패널 배치). 사양: "PC 와 모바일을 모두 지원한다(터치 버튼 크기)" / "모바일 품질 설정".
-- 확인하는 것: compute(문구·줄 순서·선택 표시·패널 보임) · panelRect(너비 = min(PanelWidth, 화면 − 2×여백), 가운데, 높이 상한) · rowRects(줄 간격·닫기 가운데·낮은 화면에서 줄이 줄어든다) ·
--   Config.Hud.Screens 4화면(배율 적용) 모두에서 패널이 화면 안, 줄·닫기가 패널 안, 서로 겹치지 않고 터치 요소는 Hud.MinButtonPx 이상. 계약: docs/stages/stage-12-13.md §3.4.
return function(t)
	local expect = t.expect
	local QualityUiState = t.load("shared/Logic/QualityUiState")
	local Quality = t.load("shared/Config/Quality")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local Hud = t.load("shared/Config/Hud")
	local SQ = Strings.Quality
	local ROWS = #Platform.Quality.Order

	local function overlap(a, b)
		local w = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local h = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		return w > 1e-6 and h > 1e-6
	end

	local function inside(inner, outer)
		return inner.x >= outer.x - 1e-6
			and inner.y >= outer.y - 1e-6
			and inner.x + inner.w <= outer.x + outer.w + 1e-6
			and inner.y + inner.h <= outer.y + outer.h + 1e-6
	end

	t.describe("compute", function()
		local function vm(level, open)
			return QualityUiState.compute(Quality, SQ, Platform.Quality, { Level = level, Open = open, Mobile = true })
		end

		t.test("줄은 Order 순서이고 지금 레벨만 Selected", function()
			local model = vm("Medium", true)
			expect(#model.Rows).toBe(ROWS)
			for index, level in Platform.Quality.Order do
				local row = model.Rows[index]
				expect(row.Level).toBe(level)
				expect(row.Text).toBe(SQ.Levels[level])
				expect(row.Hint).toBe(SQ.LevelHints[level])
				expect(row.Selected).toBe(level == "Medium")
			end
		end)

		t.test("문구는 Config.Strings.Quality 에서, 현재 줄은 레벨 이름을 넣는다", function()
			local model = vm("Low", false)
			expect(model.ButtonText).toBe(SQ.ButtonText)
			expect(model.Title).toBe(SQ.Title)
			expect(model.CloseText).toBe(SQ.Close)
			expect(model.NoteText).toBe(SQ.Note)
			expect(model.CurrentText).toBe(string.format(SQ.Current, SQ.Levels.Low))
		end)

		t.test("패널 보임은 Open 을 따른다", function()
			expect(vm("High", true).PanelVisible).toBe(true)
			expect(vm("High", false).PanelVisible).toBe(false)
		end)

		t.test(
			"오류: 모르는 레벨 이름은 그대로 표시되고, Level 이 문자열이 아니면 오류",
			function()
				expect(vm("Ultra", true).CurrentText).toBe(string.format(SQ.Current, "Ultra"))
				expect(function()
					QualityUiState.compute(Quality, SQ, Platform.Quality, { Level = 5, Open = true, Mobile = true })
				end).toThrow("Level")
			end
		)
	end)

	t.describe("panelRect", function()
		t.test("넓은 화면: 너비 PanelWidth·가운데·내용 높이", function()
			local rect = QualityUiState.panelRect(Quality, { w = 1280, h = 720 }, ROWS)
			local content = 2 * Quality.Padding
				+ Quality.TitleHeight
				+ ROWS * (Quality.RowHeight + Quality.RowGap)
				+ Quality.HintHeight
				+ Quality.CloseButtonSize[2]
			expect(rect.w).toBe(Quality.PanelWidth)
			expect(rect.h).toBe(content)
			expect(rect.x).toBeNear((1280 - rect.w) / 2, 1e-9)
			expect(rect.y).toBeNear((720 - rect.h) / 2, 1e-9)
		end)

		t.test("좁은 화면: 너비 = 화면 너비 − 2×여백", function()
			local rect = QualityUiState.panelRect(Quality, { w = 300, h = 720 }, ROWS)
			expect(rect.w).toBe(300 - 2 * Quality.Padding)
			expect(rect.x).toBe(Quality.Padding)
		end)

		t.test("낮은 화면: 높이 = 화면 높이 − 2×여백(화면을 넘지 않는다)", function()
			local rect = QualityUiState.panelRect(Quality, { w = 600, h = 300 }, ROWS)
			expect(rect.h).toBe(300 - 2 * Quality.Padding)
			expect(rect.y).toBe(Quality.Padding)
		end)

		t.test("경계: 화면이 여백보다 작아도 음수 크기는 없다", function()
			local rect = QualityUiState.panelRect(Quality, { w = 10, h = 10 }, ROWS)
			expect(rect.w).toBe(0)
			expect(rect.h).toBe(0)
		end)

		t.test("줄 수가 정수가 아니거나 음수면 오류", function()
			expect(function()
				QualityUiState.panelRect(Quality, { w = 600, h = 600 }, 1.5)
			end).toThrow("rowCount")
			expect(function()
				QualityUiState.panelRect(Quality, { w = 600, h = 600 }, -1)
			end).toThrow("rowCount")
		end)
	end)

	t.describe("rowRects", function()
		t.test(
			"충분히 큰 화면: 줄은 RowHeight 높이로 (RowHeight + RowGap) 간격, 닫기는 아래 가운데",
			function()
				local panel = QualityUiState.panelRect(Quality, { w = 1280, h = 720 }, ROWS)
				local rects = QualityUiState.rowRects(Quality, panel, ROWS)
				expect(#rects.Rows).toBe(ROWS)
				for index, row in rects.Rows do
					expect(row.h).toBe(Quality.RowHeight)
					expect(row.x).toBe(panel.x + Quality.Padding)
					expect(row.w).toBe(panel.w - 2 * Quality.Padding)
					local expectedY = panel.y
						+ Quality.Padding
						+ Quality.TitleHeight
						+ (index - 1) * (Quality.RowHeight + Quality.RowGap)
					expect(row.y).toBeNear(expectedY, 1e-9)
				end
				expect(rects.Close.w).toBe(Quality.CloseButtonSize[1])
				expect(rects.Close.h).toBe(Quality.CloseButtonSize[2])
				expect(rects.Close.x + rects.Close.w / 2).toBeNear(panel.x + panel.w / 2, 1e-9)
				expect(rects.Close.y + rects.Close.h).toBeNear(panel.y + panel.h - Quality.Padding, 1e-9)
			end
		)

		t.test("패널이 낮으면 터치 높이를 확보하도록 줄과 간격을 줄인다", function()
			local panel = QualityUiState.panelRect(Quality, { w = 600, h = 300 }, ROWS)
			local rects = QualityUiState.rowRects(Quality, panel, ROWS)
			expect(rects.Rows[1].h).toBeLessThan(Quality.RowHeight)
			expect(rects.Rows[1].h).toBeGreaterThan(0)
			expect(rects.Rows[1].h).toBeGreaterThanOrEqual(Hud.MinButtonPx)
			expect(overlap(rects.Rows[ROWS], rects.Close)).toBe(false)
			expect(rects.Rows[ROWS].y + rects.Rows[ROWS].h).toBeLessThanOrEqual(rects.Close.y + 1e-6)
		end)

		t.test("경계: 줄이 0개여도 닫기는 있다", function()
			local panel = QualityUiState.panelRect(Quality, { w = 600, h = 600 }, 0)
			local rects = QualityUiState.rowRects(Quality, panel, 0)
			expect(#rects.Rows).toBe(0)
			expect(rects.Close.w).toBe(Quality.CloseButtonSize[1])
		end)
	end)

	t.describe("지원 화면(Config.Hud.Screens)", function()
		for _, screen in Hud.Screens do
			t.test(
				screen.Id
					.. ": 패널은 화면 안, 줄·닫기는 패널 안에서 겹치지 않고 터치 크기 이상",
				function()
					local scale = if screen.Touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
					local logical = { w = screen.W / scale, h = screen.H / scale }
					local panel = QualityUiState.panelRect(Quality, logical, ROWS)
					expect(inside(panel, { x = 0, y = 0, w = logical.w, h = logical.h })).toBe(true)
					local rects = QualityUiState.rowRects(Quality, panel, ROWS)
					local all = { Close = rects.Close }
					for index, row in rects.Rows do
						all["Row" .. index] = row
					end
					local names = {}
					for name in all do
						table.insert(names, name)
					end
					table.sort(names)
					for _, name in names do
						local rect = all[name]
						expect(inside(rect, panel)).toBe(true)
						expect(math.min(rect.w, rect.h) * scale).toBeGreaterThanOrEqual(Hud.MinButtonPx)
					end
					for i = 1, #names do
						for j = i + 1, #names do
							if overlap(all[names[i]], all[names[j]]) then
								error(names[i] .. " 와 " .. names[j] .. " 가 겹친다", 0)
							end
						end
					end
				end
			)
		end
	end)
end
