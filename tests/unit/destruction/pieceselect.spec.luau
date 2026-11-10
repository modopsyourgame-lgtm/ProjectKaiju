--!nonstrict
-- 9a destruct-logic: Logic/PieceSelect — 폭발·접촉 상자·근접 부채꼴 → 조각, 기지 구조물 HP 비율 → 조각. 계약: docs/stages/stage-9a.md §3.4·§9.2, 결정 D-221·D-224.
-- 사양 문장: "괴수 접촉과 중화기 피격 시 조각이 떨어져 나간다." 시험 건물 = 16x16 3층(층 높이 12), 층당 조각 7개(둘레 1~6 + 코어 7), 층 f 의 번호 = 7f + 구간.
--   바닥 층 상자: 1 = x[-8,0] z[-8,-4], 2 = x[0,8] z[-8,-4], 3 = x[4,8] z[-4,4], 4 = x[0,8] z[4,8], 5 = x[-8,0] z[4,8], 6 = x[-8,-4] z[-4,4], 7(코어) = x[-4,4] z[-4,4]. 둘레 조각 부피 384, 코어 768, 전체 9216.
return function(t)
	local expect = t.expect
	local M = t.load("shared/Logic/BuildingManifest")
	local S = t.load("shared/Logic/Support")
	local P = t.load("shared/Logic/PieceSelect")

	local function build(spread)
		local cfg = { PieceWidth = 8, WallThickness = 4, SupportSpread = spread }
		return M.index(M.generateBox(cfg, { Name = "T", Width = 16, Depth = 16, Floors = 3, FloorHeight = 12 }))
	end

	local function indices(hits)
		local list = {}
		for _, hit in hits do
			table.insert(list, hit.Index)
		end
		return list
	end

	local function near(a, b)
		return math.abs(a - b) < 1e-9
	end

	local idx = build(1)
	local MELEE = { RangePadding = 2 }

	t.describe("boxDistance", function()
		t.test("조각 상자까지 최단 거리(안 0, 비정상 huge)", function()
			expect(P.boxDistance(idx, 1, { x = -4, y = 6, z = -6 })).toBe(0)
			expect(P.boxDistance(idx, 1, { x = 0, y = 6, z = -12 })).toBe(4)
			expect(P.boxDistance(idx, 3, { x = 0, y = 6, z = -12 }) > 8.9).toBe(true)
			expect(P.boxDistance(idx, 1, { x = 0 / 0, y = 0, z = 0 })).toBe(math.huge)
			expect(P.boxDistance(idx, 99, { x = 0, y = 0, z = 0 })).toBe(math.huge)
		end)
	end)

	t.describe("byBlast: 폭발 중심에서 조각 상자까지 거리 <= 반경(경계 포함)", function()
		local center = { x = 0, y = 6, z = -12 } -- 조각 1·2 까지 거리 4

		t.test("반경 경계: 정확히 4 는 선택, 3.999 는 제외", function()
			expect(indices(P.byBlast(idx, nil, center, 4, 100))).toEqual({ 1, 2 })
			expect(indices(P.byBlast(idx, nil, center, 3.999, 100))).toEqual({})
		end)

		t.test("안/밖과 정렬: 가까운 순(같으면 번호 순), Distance = 상자까지 거리", function()
			local hits = P.byBlast(idx, nil, center, 9, 100)
			expect(indices(hits)).toEqual({ 1, 2, 8, 9, 7, 3, 6 }) -- 4, 4, 2층 벽 7.21 ×2, 코어 8, 3·6 은 8.94
			expect(hits[1].Distance).toBe(4)
			expect(near(hits[3].Distance, math.sqrt(52))).toBe(true)
			expect(#P.byBlast(idx, nil, { x = 0, y = 6, z = 0 }, 1000, 100)).toBe(21)
		end)

		t.test("상한은 가까운 순 앞에서 자른다", function()
			expect(indices(P.byBlast(idx, nil, center, 9, 3))).toEqual({ 1, 2, 8 })
			expect(indices(P.byBlast(idx, nil, center, 9, 1))).toEqual({ 1 })
		end)

		t.test("alive 마스크: 죽은 조각은 건너뛴다(nil 은 전부 서 있음)", function()
			local alive = S.newAlive(idx)
			alive[1] = false
			expect(indices(P.byBlast(idx, alive, center, 4, 100))).toEqual({ 2 })
			expect(indices(P.byBlast(idx, nil, center, 4, 100))).toEqual({ 1, 2 })
		end)

		t.test("비정상 입력은 빈 목록(음수·비유한 반경, 상한 0, 비유한 중심)", function()
			expect(P.byBlast(idx, nil, center, -1, 100)).toEqual({})
			expect(P.byBlast(idx, nil, center, 0 / 0, 100)).toEqual({})
			expect(P.byBlast(idx, nil, center, math.huge, 100)).toEqual({})
			expect(P.byBlast(idx, nil, center, 100, 0)).toEqual({})
			expect(P.byBlast(idx, nil, { x = 0 / 0, y = 0, z = 0 }, 100, 5)).toEqual({})
		end)

		t.test("입력(index·alive)은 바뀌지 않는다", function()
			local alive = S.newAlive(idx)
			local volume = idx.TotalVolume
			P.byBlast(idx, alive, center, 100, 100)
			expect(S.aliveCount(alive)).toBe(21)
			expect(idx.TotalVolume).toBe(volume)
		end)
	end)

	t.describe("byBox: 괴수 몸체 상자 + padding 과 겹치거나 닿으면(경계 포함)", function()
		local function box(z)
			return { Center = { x = 0, y = 6, z = z }, Size = { x = 2, y = 2, z = 2 } }
		end

		t.test("변이 닿으면 선택, 떨어지면 제외, padding 이 그 차이를 메운다", function()
			expect(indices(P.byBox(idx, nil, box(-9), 0, 100))).toEqual({ 1, 2 }) -- 상자 z[-10,-8], 조각 z[-8,-4]: 접촉
			expect(indices(P.byBox(idx, nil, box(-9.1), 0, 100))).toEqual({})
			expect(indices(P.byBox(idx, nil, box(-9.1), 0.1, 100))).toEqual({ 1, 2 })
		end)

		t.test("Distance = 상자 중심에서 조각까지, 정렬·상한·alive", function()
			local big = { Center = { x = 0, y = 6, z = 0 }, Size = { x = 6, y = 6, z = 6 } }
			local hits = P.byBox(idx, nil, big, 0, 100)
			expect(indices(hits)).toEqual({ 7 }) -- 상자 x[-3,3] z[-3,3]: 코어만 겹친다(E·W 는 x 4 에서 시작)
			local padded = P.byBox(idx, nil, big, 1, 100)
			expect(indices(padded)).toEqual({ 7, 1, 2, 3, 4, 5, 6 }) -- 코어(거리 0) 먼저, 나머지 거리 4 는 번호 순
			expect(padded[1].Distance).toBe(0)
			expect(padded[2].Distance).toBe(4)
			expect(indices(P.byBox(idx, nil, big, 1, 2))).toEqual({ 7, 1 })
			local alive = S.newAlive(idx)
			alive[7] = false
			expect(indices(P.byBox(idx, alive, big, 0, 100))).toEqual({})
		end)

		t.test("비정상 입력은 빈 목록", function()
			expect(P.byBox(idx, nil, { Center = { x = 0 / 0, y = 0, z = 0 }, Size = { x = 1, y = 1, z = 1 } }, 0, 5)).toEqual({})
			expect(P.byBox(idx, nil, box(-9), 0 / 0, 5)).toEqual({})
			expect(P.byBox(idx, nil, box(-9), 0, 0)).toEqual({})
		end)
	end)

	t.describe("byFan: 수직·사거리·부채꼴(StructureMelee 와 같은 근사)", function()
		-- 북쪽 벽 앞(z = -14)에서 +Z 방향(건물 쪽)으로 친다. 사거리 6 + 여유 2 = 8, 부채꼴 90 도, 수직 도달 3
		local function attack(extra)
			local value = {
				Origin = { x = 0, y = 6, z = -14 },
				Direction = { x = 0, y = 0, z = 1 },
				Range = 6,
				AngleDegrees = 90,
				VerticalReach = 3,
			}
			for key, v in extra or {} do
				value[key] = v
			end
			return value
		end

		t.test(
			"앞쪽 벽 조각만 맞는다(안쪽 조각은 사거리 밖), Distance = 수평 최단 거리",
			function()
				local hits = P.byFan(idx, nil, attack(), MELEE, 100)
				expect(indices(hits)).toEqual({ 1, 2 })
				expect(hits[1].Distance).toBe(6)
			end
		)

		t.test("② 사거리: Range + RangePadding 경계 포함(6 = 4 + 2 포함, 3.99 + 2 는 제외)", function()
			expect(indices(P.byFan(idx, nil, attack({ Range = 4 }), MELEE, 100))).toEqual({ 1, 2 })
			expect(indices(P.byFan(idx, nil, attack({ Range = 3.99 }), MELEE, 100))).toEqual({})
		end)

		t.test("① 수직: 층 밖은 VerticalReach 이하일 때만(경계 포함)", function()
			expect(indices(P.byFan(idx, nil, attack({ VerticalReach = 6 }), MELEE, 100))).toEqual({ 1, 2, 8, 9 }) -- 2층 벽까지 높이 차 6
			expect(indices(P.byFan(idx, nil, attack({ VerticalReach = 5.99 }), MELEE, 100))).toEqual({ 1, 2 })
			expect(indices(P.byFan(idx, nil, attack({ Origin = { x = 0, y = -3, z = -14 } }), MELEE, 100))).toEqual({
				1,
				2,
			})
			expect(indices(P.byFan(idx, nil, attack({ Origin = { x = 0, y = -3.01, z = -14 } }), MELEE, 100))).toEqual({})
		end)

		t.test("③ 방향: 반대쪽을 보면 맞지 않고, 각도 360 이면 방향과 무관", function()
			local away = { Direction = { x = 0, y = 0, z = -1 } }
			expect(P.byFan(idx, nil, attack(away), MELEE, 100)).toEqual({})
			local all = { Direction = { x = 0, y = 0, z = -1 }, AngleDegrees = 360 }
			expect(indices(P.byFan(idx, nil, attack(all), MELEE, 100))).toEqual({ 1, 2 })
		end)

		t.test(
			"③ (c)(d): 최근접점은 각도 밖이어도 사거리 안의 모서리가 부채꼴 안이면 맞는다",
			function()
				-- 동쪽(+X)을 보는 공격, 원점 (-1, -12): 조각 2(x[0,8], z[-8,-4])의 최근접점 (0,-8)은 76도, 먼 모서리 (8,-8)은 24도
				local east = {
					Origin = { x = -1, y = 6, z = -12 },
					Direction = { x = 1, y = 0, z = 0 },
					Range = 8, -- 사거리 10: 모서리 거리 9.85 안
				}
				expect(indices(P.byFan(idx, nil, attack(east), MELEE, 100))).toEqual({ 2 })
				east.Range = 7.5 -- 사거리 9.5: 모서리가 밖, 중심(4,-6)은 50도라 각도 밖
				expect(P.byFan(idx, nil, attack(east), MELEE, 100)).toEqual({})
			end
		)

		t.test(
			"③ (a) 원점이 조각 안이면 방향 0 벡터도 맞는다(방향이 0 이면 (a) 만 가능)",
			function()
				local inside = { Origin = { x = -4, y = 6, z = -6 }, Direction = { x = 0, y = 0, z = 0 } }
				expect(indices(P.byFan(idx, nil, attack(inside), MELEE, 100))).toEqual({ 1 })
				local outside = { Direction = { x = 0, y = 0, z = 0 } }
				expect(P.byFan(idx, nil, attack(outside), MELEE, 100)).toEqual({})
			end
		)

		t.test("방향의 y 는 무시하고 정규화한다(길이가 달라도 같은 결과)", function()
			local a = P.byFan(idx, nil, attack({ Direction = { x = 0, y = 5, z = 0.2 } }), MELEE, 100)
			expect(indices(a)).toEqual({ 1, 2 })
		end)

		t.test("상한·alive·비정상 입력", function()
			expect(indices(P.byFan(idx, nil, attack(), MELEE, 1))).toEqual({ 1 })
			local alive = S.newAlive(idx)
			alive[1] = false
			expect(indices(P.byFan(idx, alive, attack(), MELEE, 100))).toEqual({ 2 })
			expect(P.byFan(idx, nil, attack({ Range = 0 / 0 }), MELEE, 100)).toEqual({})
			expect(P.byFan(idx, nil, attack(), MELEE, 0)).toEqual({})
			expect(function()
				P.byFan(idx, nil, attack(), {}, 100)
			end).toThrow("RangePadding")
		end)
	end)

	t.describe("forHpRatio: 남은 부피가 hpRatio × 전체 부피에 가장 가깝게", function()
		local deps = { remove = S.remove }

		local function volumeOf(selection)
			return selection.RemainingVolume
		end

		t.test(
			"온전한 건물에서 100%·초과는 아무것도 안 떼고, 99.9%·99% 도 반올림으로 그대로",
			function()
				local alive = S.newAlive(idx)
				for _, ratio in { 1, 1.5, 0.999, 0.99 } do
					local selection = P.forHpRatio(idx, alive, ratio, nil, deps, 96)
					expect({ ratio, selection.Removed, selection.Collapsed, selection.More }).toEqual({
						ratio,
						{},
						{},
						false,
					})
					expect(volumeOf(selection)).toBe(9216)
				end
			end
		)

		t.test(
			"반올림 규칙: remaining - 다음 조각 부피/2 <= 목표 이면 멈춘다(97% 는 위층 조각 1개)",
			function()
				local alive = S.newAlive(idx)
				local selection = P.forHpRatio(idx, alive, 0.97, nil, deps, 96)
				expect(selection.Removed).toEqual({ 15 }) -- 위층부터, 번호 오름차순
				expect(selection.RemainingVolume).toBe(8832) -- |8832 - 8939.5| < |9216 - 8939.5|
				-- 목표가 "전체 - 조각 절반(192)" 바로 위면 멈추고 바로 아래면 1개를 뗀다
				expect(P.forHpRatio(idx, alive, (9216 - 192) / 9216 + 1e-6, nil, deps, 96).Removed).toEqual({})
				expect(P.forHpRatio(idx, alive, (9216 - 192) / 9216 - 1e-6, nil, deps, 96).Removed).toEqual({ 15 })
			end
		)

		t.test(
			"위층부터(충격 없음): 많이 줄일수록 위층 → 아래층 순서, 오차는 조각 절반 이내",
			function()
				local alive = S.newAlive(idx)
				for step = 0, 20 do
					local ratio = step / 20
					local selection = P.forHpRatio(idx, alive, ratio, nil, deps, 96)
					local target = ratio * idx.TotalVolume
					expect({ ratio, selection.RemainingVolume - target <= 768 / 2 + 1e-9 }).toEqual({ ratio, true })
					expect({ ratio, selection.More }).toEqual({ ratio, false })
					local previous = nil
					for _, i in selection.Removed do
						local floor = idx.Floors[i]
						expect({ ratio, previous == nil or floor <= previous }).toEqual({ ratio, true })
						previous = floor
					end
				end
			end
		)

		t.test("0% 는 전부(붕괴 포함 21개 모두 사라짐), 음수는 0% 로 본다", function()
			local alive = S.newAlive(idx)
			local selection = P.forHpRatio(idx, alive, 0, nil, deps, 96)
			expect(#selection.Removed + #selection.Collapsed).toBe(21)
			expect(selection.RemainingVolume).toBe(0)
			expect(P.forHpRatio(idx, alive, -3, nil, deps, 96).RemainingVolume).toBe(0)
		end)

		t.test(
			"충격에 가까운 조각 우선 + 지지 붕괴 포함(SupportSpread 0: 조각 1 → 8·15 도 붕괴)",
			function()
				local thin = build(0)
				local alive = S.newAlive(thin)
				local selection = P.forHpRatio(thin, alive, 0.9, { x = -4, y = 6, z = -6 }, deps, 96)
				expect(selection.Removed).toEqual({ 1 })
				expect(selection.Collapsed).toEqual({ 8, 15 })
				expect(selection.RemainingVolume).toBe(8064) -- 9216 - 3 × 384
				-- 같은 충격이라도 SupportSpread 1 이면 붕괴 없이 1개만
				local spread = P.forHpRatio(idx, S.newAlive(idx), 0.95, { x = 6, y = 6, z = 0 }, deps, 96)
				expect(spread.Removed).toEqual({ 3 })
				expect(spread.Collapsed).toEqual({})
			end
		)

		t.test("입력 alive 는 바뀌지 않고 deps.remove 는 복사본에만 적용된다", function()
			local alive = S.newAlive(idx)
			local calls = 0
			local spy = {
				remove = function(index, copy, removed)
					calls += 1
					expect(copy ~= alive).toBe(true)
					return S.remove(index, copy, removed)
				end,
			}
			local selection = P.forHpRatio(idx, alive, 0.5, nil, spy, 96)
			expect(calls).toBe(#selection.Removed)
			expect(S.aliveCount(alive)).toBe(21)
		end)

		t.test(
			"이미 일부가 사라진 건물에서 이어서 계산(죽은 조각은 후보가 아니다)",
			function()
				local alive = S.newAlive(idx)
				S.remove(idx, alive, { 15, 16, 17 })
				local selection = P.forHpRatio(idx, alive, 0.97, nil, deps, 96)
				expect(selection.Removed).toEqual({})
				expect(selection.RemainingVolume).toBe(9216 - 3 * 384)
				local more = P.forHpRatio(idx, alive, 0.8, nil, deps, 96)
				expect(more.Removed[1]).toBe(18)
			end
		)

		t.test(
			"More: maxRemove 에 걸렸는데 아직 멈출 때가 아니면 true, 딱 맞게 끝나면 false",
			function()
				local alive = S.newAlive(idx)
				local capped = P.forHpRatio(idx, alive, 0, nil, deps, 3)
				expect({ #capped.Removed, capped.More }).toEqual({ 3, true })
				local exact = P.forHpRatio(idx, alive, 0.97, nil, deps, 1)
				expect({ exact.Removed, exact.More }).toEqual({ { 15 }, false })
				local none = P.forHpRatio(idx, alive, 0.5, nil, deps, 0)
				expect({ #none.Removed, none.More }).toEqual({ 0, true })
			end
		)

		t.test("비유한 비율은 빈 선택", function()
			local selection = P.forHpRatio(idx, S.newAlive(idx), 0 / 0, nil, deps, 96)
			expect({ selection.Removed, selection.Collapsed, selection.More }).toEqual({ {}, {}, false })
		end)
	end)
end
