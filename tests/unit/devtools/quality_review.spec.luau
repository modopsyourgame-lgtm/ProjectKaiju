--!nonstrict
return function(t)
	local review = t.load("shared/DevTools/QualityReview")
	local cfg = t.load("shared/Config/EquipmentQuality")
	t.test("회색 단색 저상세 기본 도형과 텍스처 있는 단일 메시를 구분한다", function()
		t.expect(review.reasons({ Gray = true, Primitives = 4, Visible = 4, Triangles = 48 }, cfg))
			.toEqual({ "무색", "블록 위주", "디테일 부족" })
		t.expect(review.reasons({ Gray = true, Texture = true, Primitives = 0, Visible = 1, Triangles = 9000 }, cfg))
			.toEqual({})
		t.expect(review.reasons({ Gray = false, Primitives = 0, Visible = 1 }, cfg)).toEqual({})
	end)
	t.test("실제 검토 순서는 고유 외형만 한 번씩 의심 모델부터 표시한다", function()
		local roster = t.load("shared/Data/EquipmentRoster")
		local models = t.load("shared/Data/EquipmentModels")
		local flags = t.load("shared/DevTools/EquipmentQualityFlags")
		local rules = t.load("shared/Logic/Equipment")
		local appearances, seen = {}, {}
		for _, item in roster do
			local model = rules.appearance(roster, item, function(candidate)
				return models[candidate.Id]
			end)
			appearances[item.Id] = model and model.Id
		end
		local ordinary = false
		for _, row in review.queue(roster, appearances, flags) do
			t.expect(seen[row.Model.Id]).toBeNil()
			t.expect(ordinary and #row.Reasons > 0).toBe(false)
			ordinary = ordinary or #row.Reasons == 0
			seen[row.Model.Id] = true
		end
		for id in models do
			t.expect(seen[id]).toBe(true)
		end
	end)
	t.test("시험 기록과 잘못된 모델·결정을 건너뛰고 최신 결정을 선택한다", function()
		local selected = {}
		local function line(ms, message)
			return string.format("2026-11-14T01:01:01.%03dZ,1,2,6,Info [FLog::CreatorOutput] %s\n", ms, message)
		end
		review.collect(
			line(1, "[REVIEW] Eq_Ship_15 Keep")
				.. line(2, "[REVIEW-FIXTURE] begin")
				.. line(3, "[REVIEW] Eq_Ship_15 Delete")
				.. line(4, "[REVIEW-FIXTURE] end")
				.. line(5, "[REVIEW] Eq_Ship_15 Replace")
				.. line(6, "[REVIEW] Eq_Ship_15 Invalid")
				.. line(7, "[REVIEW] Eq_Invalid_01 Keep"),
			{ Eq_Ship_15 = true },
			selected,
			"a"
		)
		review.collect(line(3, "[REVIEW] Eq_Ship_15 Delete"), { Eq_Ship_15 = true }, selected, "b")
		t.expect(selected.Eq_Ship_15.Decision).toBe("Replace")
		t.expect(selected.Eq_Invalid_01).toBeNil()
		t.expect(review.record("Eq_Ship_15", "Delete")).toBe("[REVIEW] Eq_Ship_15 Delete")
	end)
end
