--!nonstrict
-- 9a destruct-logic: Logic/Support — 지지 붕괴(OR 접지 규칙·선형 시간 연쇄 붕괴). 계약: docs/stages/stage-9a.md §3.2·§9.2, 결정 D-221.
-- 사양 문장: "아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다."
-- 시험 건물은 이 파일 안의 고정 설정으로 생성한다(16x16 = 층당 7조각: 둘레 1~6 + 코어 7, 3층 = 21조각; 조각 번호 = (층 × 7 + 구간)).
return function(t)
	local expect = t.expect
	local M = t.load("shared/Logic/BuildingManifest")
	local S = t.load("shared/Logic/Support")

	local function build(spread, w, d, floors)
		local cfg = { PieceWidth = 8, WallThickness = 4, SupportSpread = spread }
		local m =
			M.generateBox(cfg, { Name = "T", Width = w or 16, Depth = d or 16, Floors = floors or 3, FloorHeight = 12 })
		return M.index(m)
	end

	local function alivesOf(alive, count)
		local list = {}
		for i = 1, count do
			if alive[i] == true then
				table.insert(list, i)
			end
		end
		return list
	end

	t.describe("newAlive·aliveCount·aliveVolume·standingRatio", function()
		t.test("처음엔 전부 서 있고 부피 비율은 1", function()
			local idx = build(1)
			local alive = S.newAlive(idx)
			expect(S.aliveCount(alive)).toBe(21)
			expect(S.aliveVolume(idx, alive)).toBe(idx.TotalVolume)
			expect(S.standingRatio(idx, alive)).toBe(1)
			expect(S.unsupported(idx, alive)).toEqual({})
		end)

		t.test("standingRatio = 서 있는 부피 / 전체 부피(코어 하나 + 위층 코어 붕괴)", function()
			local idx = build(1)
			local alive = S.newAlive(idx)
			S.remove(idx, alive, { 7 }) -- 바닥 코어 → 위층 코어 14·21 도 무너진다
			local lost = idx.Volumes[7] + idx.Volumes[14] + idx.Volumes[21]
			expect(math.abs(S.standingRatio(idx, alive) - (idx.TotalVolume - lost) / idx.TotalVolume) < 1e-9).toBe(true)
			expect(S.aliveCount(alive)).toBe(18)
		end)
	end)

	t.describe("remove: OR 접지 규칙", function()
		t.test(
			"바닥 둘레 조각 하나가 사라져도 SupportSpread 1 이면 위층은 좌우 받침으로 선다",
			function()
				local idx = build(1)
				local alive = S.newAlive(idx)
				expect(S.remove(idx, alive, { 1 })).toEqual({})
				expect(alive[1]).toBe(false)
				expect(S.aliveCount(alive)).toBe(20)
			end
		)

		t.test("받침 셋(좌·바로 아래·우)이 모두 사라지면 그 위 조각만 무너진다", function()
			local idx = build(1)
			local alive = S.newAlive(idx)
			local collapsed = S.remove(idx, alive, { 1, 2, 6 }) -- (1층, 구간 1) = 8 은 1·2·6 이 받침
			expect(collapsed).toEqual({ 8 })
			expect(alive[8]).toBe(false)
			expect(alive[9]).toBe(true) -- 구간 2 는 3 이 받친다
			expect(alive[15]).toBe(true) -- 2층 구간 1 은 1층 구간 2·6 이 받친다
		end)

		t.test("SupportedBy 가 바로 아래뿐이면(SupportSpread 0) 연쇄로 위층까지 무너진다", function()
			local idx = build(0)
			local alive = S.newAlive(idx)
			expect(S.remove(idx, alive, { 1 })).toEqual({ 8, 15 })
			expect(S.aliveCount(alive)).toBe(18)
		end)

		t.test(
			"코어는 아래 코어만 받침: 바닥 코어를 떼면 위층 코어가 모두 붕괴(둘레는 그대로)",
			function()
				local idx = build(1)
				local alive = S.newAlive(idx)
				expect(S.remove(idx, alive, { 7 })).toEqual({ 14, 21 })
				expect(alive[1] and alive[8] and alive[15]).toBe(true)
			end
		)

		t.test(
			"바닥 층을 전부 떼면 건물 전체가 무너진다(반환 = 직접 제거 제외 나머지)",
			function()
				local idx = build(1)
				local alive = S.newAlive(idx)
				local collapsed = S.remove(idx, alive, { 1, 2, 3, 4, 5, 6, 7 })
				expect(#collapsed).toBe(14)
				expect(collapsed[1]).toBe(8)
				expect(collapsed[14]).toBe(21)
				expect(S.aliveCount(alive)).toBe(0)
				expect(S.standingRatio(idx, alive)).toBe(0)
			end
		)

		t.test(
			"직접 제거한 조각은 붕괴 목록에 없고, 위층을 직접 떼도 아래는 그대로",
			function()
				local idx = build(0)
				local alive = S.newAlive(idx)
				expect(S.remove(idx, alive, { 1, 8 })).toEqual({ 15 }) -- 8 은 직접, 15 만 붕괴
				local top = S.newAlive(idx)
				expect(S.remove(idx, top, { 15, 16 })).toEqual({})
				expect(S.aliveCount(top)).toBe(19)
			end
		)

		t.test("범위 밖·소수·이미 죽은·중복 번호는 무시하고 상태는 그대로", function()
			local idx = build(1)
			local alive = S.newAlive(idx)
			S.remove(idx, alive, { 1 })
			local before = alivesOf(alive, 21)
			expect(S.remove(idx, alive, { 1, 0, -3, 22, 99, 2.5 })).toEqual({})
			expect(alivesOf(alive, 21)).toEqual(before)
			expect(S.remove(idx, alive, {})).toEqual({})
			local fresh = S.newAlive(idx)
			expect(S.remove(idx, fresh, { 5, 5, 5 })).toEqual({})
			expect(S.aliveCount(fresh)).toBe(20)
		end)

		t.test("붕괴한 조각은 한 번만 센다(두 받침이 동시에 사라져도 중복 없음)", function()
			local idx = build(0)
			local alive = S.newAlive(idx)
			local collapsed = S.remove(idx, alive, { 1, 2, 3, 4, 5, 6 })
			local seen = {}
			for _, i in collapsed do
				expect({ i, seen[i] }).toEqual({ i, nil })
				seen[i] = true
			end
			expect(collapsed).toEqual({ 8, 9, 10, 11, 12, 13, 15, 16, 17, 18, 19, 20 })
		end)

		t.test(
			"다른 연쇄: 이미 한 번 무너진 건물에서 다시 떼어도 일관(제거 순서 무관)",
			function()
				local idx = build(1)
				local a = S.newAlive(idx)
				S.remove(idx, a, { 1 })
				S.remove(idx, a, { 2 })
				S.remove(idx, a, { 6 })
				local b = S.newAlive(idx)
				S.remove(idx, b, { 6, 2, 1 })
				expect(alivesOf(a, 21)).toEqual(alivesOf(b, 21))
				expect(a[8]).toBe(false) -- 구간 1 위 조각은 받침 1·2·6 이 모두 사라져 무너졌다
			end
		)
	end)

	t.describe("unsupported: 입력 불변 점검", function()
		t.test(
			"alive 만 고쳐 놓은 상태에서 접지와 끊긴 서 있는 조각을 오름차순으로 알려 준다",
			function()
				local idx = build(0)
				local alive = S.newAlive(idx)
				alive[1] = false
				local snapshot = alivesOf(alive, 21)
				expect(S.unsupported(idx, alive)).toEqual({ 8, 15 })
				expect(alivesOf(alive, 21)).toEqual(snapshot) -- 변경 없음
			end
		)

		t.test("nil(없는 조각)도 죽은 것과 같다", function()
			local idx = build(0)
			local alive = S.newAlive(idx)
			alive[1] = nil
			expect(S.unsupported(idx, alive)).toEqual({ 8, 15 })
			expect(S.aliveCount(alive)).toBe(20)
		end)
	end)

	t.describe("대형 건물(조각 1천+): 한 번의 탐색, 시간은 조각 수에 선형", function()
		local function countingIndex(idx)
			local reads = 0
			local real = idx.Supports
			local proxy = setmetatable({}, {
				__index = function(_, key)
					reads += 1
					return real[key]
				end,
			})
			local clone = table.clone(idx)
			clone.Supports = proxy
			return clone, function()
				return reads
			end
		end

		t.test(
			"70x70 30층: 조각 1천 개 이상, 바닥 한 조각 제거는 조각당 한 번만 훑는다",
			function()
				local idx = build(1, 70, 70, 30)
				expect(idx.Count >= 1000).toBe(true)
				local counted, reads = countingIndex(idx)
				local alive = S.newAlive(counted)
				expect(S.remove(counted, alive, { 1 })).toEqual({})
				expect(reads() <= idx.Count).toBe(true)
			end
		)

		t.test("바닥 층 전체를 떼면 전체 붕괴도 조각 수 이내 탐색", function()
			local idx = build(1, 70, 70, 30)
			local perFloor = #idx.Grounded
			local counted, reads = countingIndex(idx)
			local alive = S.newAlive(counted)
			local removed = {}
			for i = 1, perFloor do
				table.insert(removed, i)
			end
			local collapsed = S.remove(counted, alive, removed)
			expect(#collapsed).toBe(idx.Count - perFloor)
			expect(S.aliveCount(alive)).toBe(0)
			expect(reads() <= idx.Count).toBe(true)
		end)

		t.test("높이 가운데 한 층 둘레를 전부 떼면 위층 전부 붕괴, 아래는 그대로", function()
			local idx = build(1, 70, 70, 30)
			local perFloor = #idx.Grounded -- 층당 35
			local alive = S.newAlive(idx)
			local removed = {}
			for slot = 1, perFloor do
				table.insert(removed, 10 * perFloor + slot) -- 층 10 전부(코어 포함)
			end
			local collapsed = S.remove(idx, alive, removed)
			expect(#collapsed).toBe(idx.Count - 11 * perFloor)
			expect(S.aliveCount(alive)).toBe(10 * perFloor)
		end)
	end)
end
