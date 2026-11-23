--!nonstrict
-- D-403 건설 메뉴: 정제소 줄이 메뉴에 나오고 건설비가 별도 줄(CostText)로 보인다(D-409: Config 에서 자동으로 읽음. 다른 종류는 '건설비 없음'). 새 결과 문구가 전부 있다.
return function(t)
	local expect = t.expect
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local BuildKinds = t.load("shared/Data/BuildKinds")
	local BuildCfg = t.load("shared/Config/Build")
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

	local RefineryCfg = t.load("shared/Config/Refinery")

	t.test(
		"메뉴에 정제소 줄이 있고 건설비가 별도 줄(CostText)에 나온다(천 단위 쉼표)",
		function()
			local view = menu({ Refinery = 40000 }) -- 형식 시험용 값(실제 건설비와 무관)
			expect(#view.Rows).toBe(#BuildKinds.List)
			local row = view.Rows[#view.Rows]
			expect(row.Kind).toBe("Refinery")
			expect(row.Name).toBe("정제소")
			expect(row.CostText).toBe("건설비 40,000P")
			expect(string.find(row.Desc, "40,000", 1, true)).toBeNil() -- D-409: 긴 설명 끝에 붙이면 줄임표에 잘려 안 보였다 → 설명에는 건설비를 섞지 않는다
			expect(row.CountText).toBe(string.format(Strings.Build.Count, 0, BuildCfg.Limits.PerPlayerKind.Refinery))
			local wall = view.Rows[1]
			expect(wall.CostText).toBe(Strings.Build.CostFree) -- 포인트가 안 드는 종류는 "건설비 없음"
		end
	)

	t.test("건설비 정보가 없거나 올바르지 않으면 '건설비 없음' 이다", function()
		for _, costs in { {}, { Refinery = 0 }, { Refinery = -5 }, { Refinery = "x" }, { Refinery = 0 / 0 } } do
			expect(menu(costs).Rows[4].CostText).toBe(Strings.Build.CostFree)
		end
		expect(menu(nil).Rows[4].CostText).toBe(Strings.Build.CostFree)
	end)

	t.test("건설비 큰 수는 천 단위로 나뉜다", function()
		expect(menu({ Refinery = 1234567 }).Rows[4].CostText).toBe("건설비 1,234,567P")
		expect(menu({ Refinery = 999 }).Rows[4].CostText).toBe("건설비 999P")
	end)

	-- D-409: 건설비는 Config 에서 자동으로 읽는다(화면 코드에 정제소 값을 박지 않는다).
	t.test(
		"건설비 원본(Config.Build.CostSource)에서 실제 정제소 건설비 20,000P 를 읽고, 서버가 차감하는 값과 같다",
		function()
			local config = { Build = BuildCfg, Refinery = RefineryCfg }
			local costs = BuildUiState.costsFromConfig(config)
			expect(costs.Refinery).toBe(RefineryCfg.Build.Cost) -- 서버 RefineryService 가 차감하는 자리(Config.Refinery.Build.Cost)
			expect(costs.Wall).toBeNil()
			-- 종류마다 건설비 줄이 있다: 원본에 있는 종류는 값, 없는 종류는 '없음'
			local view = menu(costs)
			for _, row in view.Rows do
				local cost = costs[row.Kind]
				local expected = if cost ~= nil and cost > 0
					then string.format(
						Strings.Build.Cost,
						tostring(cost):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
					)
					else Strings.Build.CostFree
				expect({ row.Kind, row.CostText }).toEqual({ row.Kind, expected })
			end
			expect(view.Rows[#view.Rows].CostText).toBe("건설비 20,000P")
		end
	)

	t.test("원본의 값을 바꾸면 화면 값도 따라 바뀐다(코드에 박혀 있지 않다)", function()
		local config = { Build = BuildCfg, Refinery = { Build = { Cost = 31337 } } }
		expect(BuildUiState.costsFromConfig(config).Refinery).toBe(31337)
		expect(menu(BuildUiState.costsFromConfig(config)).Rows[4].CostText).toBe("건설비 31,337P")
		-- 새 종류의 원본을 가리키면 그 종류도 나온다
		local custom = {
			Build = { CostSource = { Wall = { "Extra", "WallCost" } } },
			Extra = { WallCost = 500 },
		}
		expect(BuildUiState.costsFromConfig(custom).Wall).toBe(500)
		expect(menu(BuildUiState.costsFromConfig(custom)).Rows[1].CostText).toBe("건설비 500P")
	end)

	t.test("건설비 원본이 없거나 경로가 끊기면 그 종류는 뺀다(오류 없이)", function()
		expect(BuildUiState.costsFromConfig(nil)).toEqual({})
		expect(BuildUiState.costsFromConfig({})).toEqual({})
		expect(BuildUiState.costsFromConfig({ Build = {} })).toEqual({})
		expect(BuildUiState.costsFromConfig({ Build = { CostSource = { Refinery = { "A", "B" } } }, A = {} })).toEqual({})
		expect(BuildUiState.costsFromConfig({ Build = { CostSource = { Refinery = "A" } } })).toEqual({})
		expect(BuildUiState.costsFromConfig({ Build = { CostSource = { Refinery = { "A" } } }, A = "x" })).toEqual({})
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
