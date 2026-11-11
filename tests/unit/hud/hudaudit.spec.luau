--!nonstrict
-- 12-가 통합 HUD 배치 검사 Logic/HudAudit 스펙. 계약: docs/stages/stage-12-13.md §3.1, 결정 D-304.
-- 사양 문장: "화면 안·겹침 0·버튼 44px 이상" — 한 장면·한 화면의 요소 목록에서 (1) 화면 밖 (2) 서로 겹침(부모-자식·허용 종류 쌍 제외) (3) 버튼 크기 미달(× 배율)
--   (4) 잘못된 영역(NaN·0 이하 크기)·중복 ID 를 찾고, 같은 입력은 같은 순서로 돌려준다. Reserved(Roblox 기본 UI 추정 영역)는 화면 밖 검사만 면제하고 겹침은 센다.
return function(t)
	local expect = t.expect
	local HudAudit = t.load("shared/Logic/HudAudit")

	local SCREEN = { w = 300, h = 200 }
	local OPTS = { Scale = 1, MinButtonPx = 44, Tolerance = 0, ExemptKindPairs = { "Bar|Marker", "Marker|Marker" } }

	local function el(id, x, y, w, h, kind, extra)
		local element = { Id = id, Rect = { x = x, y = y, w = w, h = h }, Kind = kind or "Panel", Group = "G" }
		for key, value in extra or {} do
			element[key] = value
		end
		return element
	end

	local function codes(violations)
		local list = {}
		for _, violation in violations do
			table.insert(list, violation.Code)
		end
		return list
	end

	local function withOpts(changes)
		local copy = table.clone(OPTS)
		for key, value in changes do
			copy[key] = value
		end
		return copy
	end

	t.describe("virtualScreen·overlapArea", function()
		t.test("가상 화면 = 원본 ÷ 배율. 배율이 0 이하·NaN·무한대면 오류", function()
			local virtual = HudAudit.virtualScreen({ w = 360, h = 640 }, 1.2)
			expect(virtual.w).toBeNear(300, 1e-9)
			expect(virtual.h).toBeNear(533.3333333, 1e-6)
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				expect(function()
					HudAudit.virtualScreen({ w = 1, h = 1 }, bad)
				end).toThrow()
			end
		end)

		t.test("겹친 면적: 부분 겹침·포함·맞닿음(0)·너비 0 이하(0)", function()
			local a = { x = 0, y = 0, w = 10, h = 10 }
			expect(HudAudit.overlapArea(a, { x = 5, y = 5, w = 10, h = 10 })).toBe(25)
			expect(HudAudit.overlapArea(a, { x = 2, y = 2, w = 3, h = 3 })).toBe(9)
			expect(HudAudit.overlapArea(a, { x = 10, y = 0, w = 5, h = 5 })).toBe(0)
			expect(HudAudit.overlapArea(a, { x = 20, y = 20, w = 5, h = 5 })).toBe(0)
			expect(HudAudit.overlapArea(a, { x = 0, y = 0, w = 0, h = 5 })).toBe(0)
			expect(HudAudit.overlapArea(a, { x = 0, y = 0, w = 5, h = -1 })).toBe(0)
		end)
	end)

	t.describe("화면 안(OutOfBounds)", function()
		t.test(
			"네 방향 모두: 가장자리에 정확히 맞닿으면 통과, 1px 라도 나가면 위반",
			function()
				local inside = {
					el("A", 0, 0, 300, 200),
				}
				expect(#HudAudit.check(inside, SCREEN, OPTS)).toBe(0)
				local cases = {
					el("Left", -1, 10, 50, 50),
					el("Top", 10, -1, 50, 50),
					el("Right", 251, 10, 50, 50),
					el("Bottom", 10, 151, 50, 50),
				}
				for _, element in cases do
					local violations = HudAudit.check({ element }, SCREEN, OPTS)
					expect(codes(violations)).toEqual({ "OutOfBounds" })
					expect(violations[1].A).toBe(element.Id)
					expect(violations[1].Area).toBeGreaterThan(0)
				end
			end
		)

		t.test("Reserved 는 화면 밖 검사에서 제외된다(추정 영역이라)", function()
			expect(#HudAudit.check({ el("R", 250, 150, 130, 130, "Reserved") }, SCREEN, OPTS)).toBe(0)
		end)
	end)

	t.describe("겹침(Overlap)", function()
		t.test(
			"겹친 면적이 허용치보다 크면 위반(A < B 순으로 한 번만), 맞닿으면 통과",
			function()
				local violations = HudAudit.check({ el("B", 0, 0, 50, 50), el("A", 40, 40, 50, 50) }, SCREEN, OPTS)
				expect(codes(violations)).toEqual({ "Overlap" })
				expect(violations[1].A).toBe("A")
				expect(violations[1].B).toBe("B")
				expect(violations[1].Area).toBe(100)
				expect(#HudAudit.check({ el("A", 0, 0, 50, 50), el("B", 50, 0, 50, 50) }, SCREEN, OPTS)).toBe(0)
			end
		)

		t.test("허용 면적(Tolerance): 같으면 통과, 1px² 라도 크면 위반", function()
			local pair = { el("A", 0, 0, 50, 50), el("B", 40, 40, 50, 50) }
			expect(#HudAudit.check(pair, SCREEN, withOpts({ Tolerance = 100 }))).toBe(0)
			expect(#HudAudit.check(pair, SCREEN, withOpts({ Tolerance = 99 }))).toBe(1)
		end)

		t.test("부모-자식은 겹쳐도 된다(양방향), 부모가 아닌 다른 요소와는 센다", function()
			local parent = el("P", 0, 0, 100, 100)
			local child = el("C", 10, 10, 30, 30, "Panel", { Parent = "P" })
			expect(#HudAudit.check({ parent, child }, SCREEN, OPTS)).toBe(0)
			expect(#HudAudit.check({ child, parent }, SCREEN, OPTS)).toBe(0)
			local other = el("O", 20, 20, 30, 30)
			expect(#HudAudit.check({ parent, child, other }, SCREEN, OPTS)).toBe(2)
		end)

		t.test("허용 종류 쌍(사전순 'Bar|Marker')은 겹쳐도 되고, 다른 종류 쌍은 센다", function()
			local bar, marker = el("Bar1", 0, 0, 50, 10, "Bar"), el("Mark", 10, 0, 20, 20, "Marker")
			expect(#HudAudit.check({ bar, marker }, SCREEN, OPTS)).toBe(0)
			expect(#HudAudit.check({ marker, bar }, SCREEN, OPTS)).toBe(0)
			expect(#HudAudit.check({ el("L", 10, 0, 20, 20, "Label"), bar }, SCREEN, OPTS)).toBe(1)
			expect(#HudAudit.check({ bar, marker }, SCREEN, withOpts({ ExemptKindPairs = {} }))).toBe(1)
		end)

		t.test("Reserved 와의 겹침은 센다(화면 밖 면제와 별개)", function()
			local violations = HudAudit.check(
				{ el("Btn", 0, 0, 60, 60, "Button"), el("Jump", 30, 30, 60, 60, "Reserved") },
				SCREEN,
				OPTS
			)
			expect(codes(violations)).toEqual({ "Overlap" })
		end)
	end)

	t.describe("버튼 크기(TooSmall)", function()
		t.test(
			"짧은 변 × 배율 ≥ MinButtonPx 이면 통과(경계 44 포함), 미만이면 위반. 버튼이 아닌 요소는 검사하지 않는다",
			function()
				expect(#HudAudit.check({ el("B44", 0, 0, 44, 80, "Button") }, SCREEN, OPTS)).toBe(0)
				expect(codes(HudAudit.check({ el("B43", 0, 0, 43.9, 80, "Button") }, SCREEN, OPTS))).toEqual({
					"TooSmall",
				})
				expect(#HudAudit.check({ el("Label", 0, 0, 10, 10, "Label") }, SCREEN, OPTS)).toBe(0)
			end
		)

		t.test(
			"배율을 곱한다: 배율 1.2 면 가상 37px 도 실제 44.4px 라 통과, 배율 1 이면 위반",
			function()
				local small = { el("B37", 0, 0, 37, 80, "Button") }
				expect(#HudAudit.check(small, SCREEN, withOpts({ Scale = 1.2 }))).toBe(0)
				expect(#HudAudit.check(small, SCREEN, OPTS)).toBe(1)
				expect(#HudAudit.check({ el("B36", 0, 0, 36, 80, "Button") }, SCREEN, withOpts({ Scale = 1.2 }))).toBe(
					1
				)
			end
		)
	end)

	t.describe("잘못된 입력(BadRect·DuplicateId)", function()
		t.test("NaN·무한대·0 이하 크기는 BadRect 이고 다른 검사 대상에서 빠진다", function()
			local bad = {
				el("NanX", 0 / 0, 0, 10, 10),
				el("Inf", 0, 0, math.huge, 10),
				el("ZeroW", 0, 0, 0, 10),
				el("NegH", 0, 0, 10, -5),
			}
			local violations = HudAudit.check(bad, SCREEN, OPTS)
			expect(codes(violations)).toEqual({ "BadRect", "BadRect", "BadRect", "BadRect" })
			expect(violations[1].A).toBe("Inf")
		end)

		t.test("같은 ID 가 두 번 나오면 DuplicateId", function()
			local violations = HudAudit.check({ el("A", 0, 0, 10, 10), el("A", 100, 100, 10, 10) }, SCREEN, OPTS)
			expect(codes(violations)).toEqual({ "DuplicateId" })
			expect(violations[1].A).toBe("A")
		end)
	end)

	t.describe("정렬·설명", function()
		t.test("위반은 Code → A → B 사전순이고 같은 입력은 같은 출력이다", function()
			local elements = {
				el("Z", 280, 0, 50, 50),
				el("M", 0, 0, 50, 50, "Button"),
				el("N", 10, 10, 20, 50, "Button"),
				el("Y", -5, 0, 10, 10),
			}
			local first = HudAudit.check(elements, SCREEN, OPTS)
			local second = HudAudit.check(elements, SCREEN, OPTS)
			expect(first).toEqual(second)
			local order = codes(first)
			expect(order[1]).toBe("OutOfBounds")
			local sortedOk = true
			for index = 2, #first do
				local a, b = first[index - 1], first[index]
				if a.Code == b.Code and (a.A > b.A or (a.A == b.A and (a.B or "") > (b.B or ""))) then
					sortedOk = false
				end
			end
			expect(sortedOk).toBe(true)
		end)

		t.test("describe: 위반이 없으면 빈 문자열, 있으면 줄마다 [코드] 설명", function()
			expect(HudAudit.describe({})).toBe("")
			local text = HudAudit.describe(HudAudit.check({ el("B", 0, 0, 10, 10, "Button") }, SCREEN, OPTS))
			expect(string.sub(text, 1, 11)).toBe("[TooSmall] ")
			expect(string.find(text, "B", 1, true) ~= nil).toBe(true)
			expect(string.find(text, "\n", 1, true)).toBeNil()
			local two = HudAudit.describe(
				HudAudit.check({ el("B", 0, 0, 10, 10, "Button"), el("C", 0, 0, 10, 10, "Button") }, SCREEN, OPTS)
			)
			expect(#string.split(two, "\n") >= 3).toBe(true)
		end)
	end)
end
