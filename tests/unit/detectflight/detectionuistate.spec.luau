--!nonstrict
-- 5b단계 detect-flight-logic: Logic/DetectionUiState(진영 활성·낡은 Seq 버리기·페이로드 정규화·가까운 순 선택·표시 집합 계획·스타일·한도). 계약: docs/stages/stage-5b.md §3.2·§9.2.
return function(t)
	local expect = t.expect
	local Ui = t.load("shared/Logic/DetectionUiState")
	local Config = t.load("shared/Config/Detection")
	local TableUtil = t.load("shared/Util/TableUtil")

	local MONSTER = "Monster"

	local function pos(x, y, z)
		return { x = x, y = y or 0, z = z or 0 }
	end
	local function cand(id, x, instance, y, z)
		return { Id = id, Instance = instance or {}, Position = pos(x, y, z) }
	end
	local function ids(list)
		local result = {}
		for _, entry in list do
			table.insert(result, entry.Id)
		end
		return result
	end

	t.describe("활성 조건 enabled(인간 화면에는 보이지 않는다)", function()
		t.test("괴수 진영일 때만 true, 인간 진영·진영 없음은 false", function()
			expect(Ui.enabled("Monster", MONSTER)).toBe(true)
			expect(Ui.enabled("Military", MONSTER)).toBe(false)
			expect(Ui.enabled("Civilian", MONSTER)).toBe(false)
			expect(Ui.enabled(nil, MONSTER)).toBe(false)
		end)
	end)

	t.describe("낡은 메시지 버리기 accept", function()
		t.test("처음(lastSeq == nil)에는 유한한 정수면 받는다", function()
			expect(Ui.accept(nil, 1)).toBe(true)
			expect(Ui.accept(nil, 0)).toBe(true)
		end)

		t.test("lastSeq 보다 커야 받는다(같거나 작으면 낡은 메시지)", function()
			expect(Ui.accept(5, 6)).toBe(true)
			expect(Ui.accept(5, 5)).toBe(false)
			expect(Ui.accept(5, 4)).toBe(false)
			expect(Ui.accept(5, 1000)).toBe(true)
		end)

		t.test("정수가 아니거나 유한하지 않거나 숫자가 아니면 버린다", function()
			for _, bad in { 1.5, 0 / 0, math.huge, -math.huge, "7", true, {} } do
				expect(Ui.accept(nil, bad)).toBe(false)
				expect(Ui.accept(1, bad)).toBe(false)
			end
			expect(Ui.accept(nil, nil)).toBe(false)
		end)
	end)

	t.describe("수신 페이로드 정규화 normalize(외부 값 방어)", function()
		local inst1, inst2 = {}, {}

		t.test("표가 아니거나 Seq·Targets 가 잘못이면 nil", function()
			for _, bad in { "x", 5, true, {}, { Seq = "1", Targets = {} }, { Seq = 0 / 0, Targets = {} } } do
				expect(Ui.normalize(bad)).toBeNil()
			end
			expect(Ui.normalize(nil)).toBeNil()
			expect(Ui.normalize({ Seq = 1 })).toBeNil()
			expect(Ui.normalize({ Seq = 1, Targets = "x" })).toBeNil()
			expect(Ui.normalize({ Seq = math.huge, Targets = {} })).toBeNil()
		end)

		t.test(
			"정상 페이로드는 Seq·Targets 를 그대로 돌려준다(IsVehicle 은 true 일 때만 true)",
			function()
				local result = Ui.normalize({
					Seq = 7,
					Targets = {
						{ Id = "V1", Instance = inst1, IsVehicle = true },
						{ Id = "P1", Instance = inst2, IsVehicle = "yes" },
						{ Id = "P2", Instance = inst2 },
					},
				})
				expect(result.Seq).toBe(7)
				expect(#result.Targets).toBe(3)
				expect(result.Targets[1]).toEqual({ Id = "V1", Instance = inst1, IsVehicle = true })
				expect(result.Targets[2].IsVehicle).toBe(false)
				expect(result.Targets[3].IsVehicle).toBe(false)
			end
		)

		t.test(
			"Instance 가 nil 인 대상(그 클라이언트에 스트리밍되지 않음)·잘못된 원소는 건너뛴다",
			function()
				local result = Ui.normalize({
					Seq = 1,
					Targets = {
						{ Id = "a", Instance = nil, IsVehicle = false },
						"junk",
						{ Id = "", Instance = inst1 },
						{ Id = 5, Instance = inst1 },
						{ Instance = inst1 },
						{ Id = "ok", Instance = inst1 },
					},
				})
				expect(ids(result.Targets)).toEqual({ "ok" })
			end
		)

		t.test("같은 Id 가 두 번 오면 먼저 온 것만 둔다", function()
			local result = Ui.normalize({
				Seq = 1,
				Targets = { { Id = "a", Instance = inst1 }, { Id = "a", Instance = inst2 } },
			})
			expect(#result.Targets).toBe(1)
			expect(result.Targets[1].Instance).toBe(inst1)
		end)

		t.test("입력은 바꾸지 않는다", function()
			local payload = { Seq = 3, Targets = { { Id = "a", Instance = inst1, IsVehicle = true } } }
			local snapshot = { Seq = 3, Targets = { { Id = "a", Instance = inst1, IsVehicle = true } } }
			Ui.normalize(payload)
			expect(payload).toEqual(snapshot)
		end)
	end)

	t.describe(
		"가까운 순 선택 rank(사양: 한도를 넘으면 각 괴수 기준 가까운 순으로 우선 표시)",
		function()
			local origin = pos(0, 0, 0)

			t.test("거리 제곱 오름차순으로 최대 max 개", function()
				local list = { cand("far", 100), cand("near", 10), cand("mid", 50), cand("mid2", -60) }
				expect(ids(Ui.rank(origin, list, 3))).toEqual({ "near", "mid", "mid2" })
				expect(ids(Ui.rank(origin, list, 10))).toEqual({ "near", "mid", "mid2", "far" })
			end)

			t.test("높이(y)·앞뒤(z)도 거리에 들어간다", function()
				local list = { cand("high", 0, nil, 90, 0), cand("deep", 0, nil, 0, 80), cand("side", 70) }
				expect(ids(Ui.rank(origin, list, 5))).toEqual({ "side", "deep", "high" })
			end)

			t.test("거리가 같으면 Id 사전순(결정적)", function()
				local list = { cand("b", 10), cand("a", -10), cand("c", 0, nil, 10, 0), cand("closer", 1) }
				expect(ids(Ui.rank(origin, list, 10))).toEqual({ "closer", "a", "b", "c" })
				local reversed = { list[4], list[3], list[2], list[1] }
				expect(ids(Ui.rank(origin, reversed, 10))).toEqual({ "closer", "a", "b", "c" })
			end)

			t.test("기준점이 달라지면 순서가 달라진다(각 괴수 기준)", function()
				local list = { cand("left", -100), cand("right", 100) }
				expect(ids(Ui.rank(pos(-90, 0, 0), list, 1))).toEqual({ "left" })
				expect(ids(Ui.rank(pos(90, 0, 0), list, 1))).toEqual({ "right" })
			end)

			t.test("위치가 유한하지 않은 후보는 뺀다", function()
				local list = { cand("nan", 0 / 0), cand("inf", math.huge), cand("ok", 5), cand("y", 0, nil, 0 / 0, 0) }
				expect(ids(Ui.rank(origin, list, 10))).toEqual({ "ok" })
				expect(ids(Ui.rank(pos(0 / 0, 0, 0), list, 10))).toEqual({})
			end)

			t.test(
				"max == 0 이면 빈 목록, 후보가 없어도 빈 목록, 입력은 바뀌지 않는다",
				function()
					local list = { cand("b", 20), cand("a", 10) }
					local snapshot = TableUtil.deepCopy(list)
					expect(Ui.rank(origin, list, 0)).toEqual({})
					expect(Ui.rank(origin, {}, 5)).toEqual({})
					Ui.rank(origin, list, 1)
					expect(list).toEqual(snapshot)
				end
			)

			t.test("max 는 0 이상의 정수여야 한다(아니면 error)", function()
				for _, bad in { -1, 1.5, 0 / 0, math.huge, "3" } do
					expect(function()
						Ui.rank(origin, {}, bad)
					end).toThrow("max")
				end
			end)

			t.test("31개 한도: 후보가 40개면 가까운 31개만 남는다", function()
				local list = {}
				for index = 1, 40 do
					table.insert(list, cand(string.format("t%02d", index), index * 10))
				end
				local limit = Ui.limit({ MaxHighlights = 31, HardLimit = 31 })
				local result = Ui.rank(origin, list, limit)
				expect(#result).toBe(31)
				expect(result[31].Id).toBe("t31")
			end)
		end
	)

	t.describe("표시 집합 계획 plan", function()
		local a, b, c = {}, {}, {}

		t.test(
			"shown 에만 있으면 Destroy, wanted 에만 있으면 Create(wanted 순서), 같으면 Keep",
			function()
				local shown = { x = a, y = b, z = c }
				local wanted = { cand("w2", 2, {}), cand("y", 1, b), cand("w1", 3, {}) }
				local plan = Ui.plan(shown, wanted)
				expect(plan.Destroy).toEqual({ "x", "z" })
				expect(ids(plan.Create)).toEqual({ "w2", "w1" })
				expect(plan.Keep).toEqual({ "y" })
			end
		)

		t.test("Instance 가 바뀌면(리스폰으로 새 Model) 교체: Destroy 와 Create 둘 다", function()
			local old, new = {}, {}
			local plan = Ui.plan({ p = old }, { cand("p", 1, new) })
			expect(plan.Destroy).toEqual({ "p" })
			expect(#plan.Create).toBe(1)
			expect(plan.Create[1].Instance).toBe(new)
			expect(plan.Keep).toEqual({})
		end)

		t.test("Destroy·Keep 는 사전순", function()
			local plan = Ui.plan({ d = a, b = a, c = b, a = c }, { cand("c", 1, b), cand("a", 2, c) })
			expect(plan.Destroy).toEqual({ "b", "d" })
			expect(plan.Keep).toEqual({ "a", "c" })
		end)

		t.test("비어 있는 쪽 처리: 전부 지우기·전부 만들기·둘 다 비어 있음", function()
			expect(Ui.plan({ a = a, b = b }, {})).toEqual({ Create = {}, Destroy = { "a", "b" }, Keep = {} })
			expect(ids(Ui.plan({}, { cand("a", 1) }).Create)).toEqual({ "a" })
			expect(Ui.plan({}, {})).toEqual({ Create = {}, Destroy = {}, Keep = {} })
		end)

		t.test("wanted 에 같은 Id 가 두 번 있어도 한 번만 만든다", function()
			local plan = Ui.plan({}, { cand("a", 1, a), cand("a", 2, b) })
			expect(#plan.Create).toBe(1)
		end)

		t.test(
			"같은 입력을 두 번 적용하면 두 번째는 할 일이 없다(Create·Destroy 비어 있음)",
			function()
				local wanted = { cand("a", 1, a), cand("b", 2, b) }
				local first = Ui.plan({}, wanted)
				local shown = {}
				for _, candidate in first.Create do
					shown[candidate.Id] = candidate.Instance
				end
				local second = Ui.plan(shown, wanted)
				expect(second.Create).toEqual({})
				expect(second.Destroy).toEqual({})
				expect(second.Keep).toEqual({ "a", "b" })
			end
		)
	end)

	t.describe("스타일 style(사양: 벽 너머로도 보인다(Config 토글))", function()
		local base = {
			SeeThroughWalls = true,
			Highlight = {
				FillColor = { 1, 2, 3 },
				OutlineColor = { 4, 5, 6 },
				FillTransparency = 0.25,
				OutlineTransparency = 0.5,
			},
		}

		t.test("SeeThroughWalls true = AlwaysOnTop, false = Occluded", function()
			expect(Ui.style(base).DepthMode).toBe("AlwaysOnTop")
			local off = TableUtil.deepCopy(base)
			off.SeeThroughWalls = false
			expect(Ui.style(off).DepthMode).toBe("Occluded")
		end)

		t.test("색·투명도는 Highlight 값의 복사본이다(원본을 바꿔도 영향 없음)", function()
			local style = Ui.style(base)
			expect(style.FillColor).toEqual({ 1, 2, 3 })
			expect(style.OutlineColor).toEqual({ 4, 5, 6 })
			expect(style.FillTransparency).toBe(0.25)
			expect(style.OutlineTransparency).toBe(0.5)
			style.FillColor[1] = 99
			expect(base.Highlight.FillColor[1]).toBe(1)
		end)

		t.test("Highlight 표가 없으면 error, 실제 Config 는 빨간 계열 값을 만든다", function()
			expect(function()
				Ui.style({ SeeThroughWalls = true })
			end).toThrow("Highlight")
			local style = Ui.style(Config)
			expect(style.FillColor[1] > style.FillColor[2] and style.FillColor[1] > style.FillColor[3]).toBe(true)
			expect(style.OutlineColor[1] > style.OutlineColor[2]).toBe(true)
			expect(style.DepthMode).toBe(if Config.SeeThroughWalls then "AlwaysOnTop" else "Occluded")
		end)
	end)

	t.describe("한도 limit(Roblox 동시 Highlight 약 31개)", function()
		t.test("min(MaxHighlights, HardLimit), 0 이상 정수", function()
			expect(Ui.limit({ MaxHighlights = 50, HardLimit = 31 })).toBe(31)
			expect(Ui.limit({ MaxHighlights = 10, HardLimit = 31 })).toBe(10)
			expect(Ui.limit({ MaxHighlights = 12.9, HardLimit = 31 })).toBe(12)
			expect(Ui.limit({ MaxHighlights = -4, HardLimit = 31 })).toBe(0)
		end)

		t.test("값이 유한한 숫자가 아니면 error", function()
			for _, bad in { "5", 0 / 0, math.huge } do
				expect(function()
					Ui.limit({ MaxHighlights = bad, HardLimit = 31 })
				end).toThrow("MaxHighlights")
				expect(function()
					Ui.limit({ MaxHighlights = 5, HardLimit = bad })
				end).toThrow("HardLimit")
			end
			expect(function()
				Ui.limit({})
			end).toThrow("MaxHighlights")
		end)

		t.test("실제 Config 의 한도는 31 을 넘지 않는다", function()
			expect(Ui.limit(Config)).toBeLessThanOrEqual(31)
			expect(Ui.limit(Config)).toBeGreaterThan(0)
		end)
	end)
end
