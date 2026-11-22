--!nonstrict
-- D-403 건설 메뉴: 정제소 줄이 메뉴에 나오고 설명 끝에 건설비가 붙는다(다른 종류는 그대로). 새 결과 문구가 전부 있다.
return function(t)
	local expect = t.expect
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local BuildKinds = t.load("shared/Data/BuildKinds")
	local BuildCfg = t.load("shared/Config/Build")
	local Cfg = t.load("shared/Config/Refinery")
	local Strings = t.load("shared/Config/Strings")
	local BuildPlacement = t.load("shared/Logic/BuildPlacement")

	local function menu(costs)
		return BuildUiState.menuCompute({
			Faction = "Civilian",
			CivilianFaction = "Civilian",
			Phase = "Alive",
			AlivePhase = "Alive",
			Registry = BuildKinds,
			Cfg = BuildCfg,
			Strings = Strings,
			Costs = costs,
			Demolish = false,
			Now = 10,
			ResultClearSeconds = 3,
			IsTouch = false,
			Keys = { Open = "F", Place = "C", Rotate = "T", Demolish = "Y" },
		})
	end

	t.test("메뉴에 정제소 줄이 있고 건설비가 설명 끝에 붙는다(40,000P 형식)", function()
		local view = menu({ Refinery = Cfg.Build.Cost })
		expect(#view.Rows).toBe(#BuildKinds.List)
		local row = view.Rows[#view.Rows]
		expect(row.Kind).toBe("Refinery")
		expect(row.Name).toBe("정제소")
		expect(string.find(row.Desc, "건설비 40,000P", 1, true) ~= nil).toBe(true)
		expect(row.CountText).toBe(string.format(Strings.Build.Count, 0, BuildCfg.Limits.PerPlayerKind.Refinery))
		local wall = view.Rows[1]
		expect(string.find(wall.Desc, "건설비", 1, true)).toBeNil() -- 포인트가 안 드는 종류는 그대로
	end)

	t.test("건설비 정보가 없거나 올바르지 않으면 붙이지 않는다", function()
		for _, costs in { {}, { Refinery = 0 }, { Refinery = -5 }, { Refinery = "x" }, { Refinery = 0 / 0 } } do
			local row = menu(costs).Rows[4]
			expect(string.find(row.Desc, " · 건설비", 1, true)).toBeNil()
		end
		expect(string.find(menu(nil).Rows[4].Desc, " · 건설비", 1, true)).toBeNil()
	end)

	t.test("건설비 큰 수는 천 단위로 나뉜다", function()
		expect(string.find(menu({ Refinery = 1234567 }).Rows[4].Desc, "1,234,567P", 1, true) ~= nil).toBe(true)
		expect(string.find(menu({ Refinery = 999 }).Rows[4].Desc, "건설비 999P", 1, true) ~= nil).toBe(true)
	end)

	t.test("새 코드(정제소 전용)의 안내 문구가 모두 있다", function()
		local results = Strings.Build.Results
		for _, code in { "RefineryLimit", "NotEnoughPoints", "TooCloseBase", "TooCloseRefinery", "NotFlat" } do
			expect({ code, type(results[code]) }).toEqual({ code, "string" })
			expect(BuildPlacement.Code[code]).toBe(code)
		end
		expect(type(results.Protected)).toBe("string")
		expect(BuildPlacement.RemoveCode.Protected).toBe("Protected")
	end)
end
