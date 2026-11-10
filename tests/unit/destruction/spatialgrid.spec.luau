--!nonstrict
-- 9a destruct-logic: Logic/SpatialGrid — XZ 격자 색인(반경·상자 질의, Id 오름차순). 계약: docs/stages/stage-9a.md §3.3·§9.2, 결정 D-220.
-- 사양 문장: "괴수 접촉과 중화기 피격 시 조각이 떨어져 나간다"(후보 건물을 빠르게 찾는 색인). 시험 칸 크기 10.
return function(t)
	local expect = t.expect
	local G = t.load("shared/Logic/SpatialGrid")

	local function grid()
		return G.new(10)
	end

	t.describe("new·insert·remove·has·count·boundsOf·clear", function()
		t.test("잘못된 칸 크기는 error", function()
			for _, bad in { 0, -5, math.huge, 0 / 0 } do
				expect(function()
					G.new(bad)
				end).toThrow()
			end
		end)

		t.test("잘못된 경계(비유한·Min > Max)는 error 이고 상태는 그대로", function()
			local g = grid()
			G.insert(g, "a", 0, 0, 5, 5)
			for _, bad in { { 0, 0, 0 / 0, 1 }, { 0, 0, math.huge, 1 }, { 5, 0, 4, 1 }, { 0, 5, 1, 4 } } do
				expect(function()
					G.insert(g, "b", bad[1], bad[2], bad[3], bad[4])
				end).toThrow()
			end
			expect(G.count(g)).toBe(1)
			expect(G.has(g, "b")).toBe(false)
		end)

		t.test("삽입·삭제·재삽입: 같은 Id 를 다시 넣으면 옛 위치에서는 사라진다", function()
			local g = grid()
			G.insert(g, "a", 0, 0, 5, 5)
			expect({ G.count(g), G.has(g, "a") }).toEqual({ 1, true })
			expect(G.boundsOf(g, "a")).toEqual({ MinX = 0, MinZ = 0, MaxX = 5, MaxZ = 5 })
			G.insert(g, "a", 100, 100, 105, 105)
			expect(G.count(g)).toBe(1)
			expect(G.queryCircle(g, 2, 2, 3)).toEqual({})
			expect(G.queryCircle(g, 102, 102, 1)).toEqual({ "a" })
			expect(G.remove(g, "a")).toBe(true)
			expect(G.remove(g, "a")).toBe(false)
			expect({ G.count(g), G.has(g, "a"), G.boundsOf(g, "a") }).toEqual({ 0, false, nil })
			expect(G.queryCircle(g, 102, 102, 50)).toEqual({})
			G.insert(g, "a", 0, 0, 5, 5)
			expect(G.queryCircle(g, 2, 2, 1)).toEqual({ "a" })
		end)

		t.test("clear: 전부 지운다", function()
			local g = grid()
			G.insert(g, "a", 0, 0, 5, 5)
			G.insert(g, "b", 50, 50, 55, 55)
			G.clear(g)
			expect(G.count(g)).toBe(0)
			expect(G.queryBox(g, -1000, -1000, 1000, 1000)).toEqual({})
		end)

		t.test("boundsOf 는 복사본(바꿔도 색인에 영향 없음)", function()
			local g = grid()
			G.insert(g, "a", 0, 0, 5, 5)
			local b = G.boundsOf(g, "a")
			b.MaxX = 999
			expect(G.boundsOf(g, "a").MaxX).toBe(5)
		end)
	end)

	t.describe("queryCircle: 상자까지 거리 <= 반경(경계 포함)", function()
		t.test("경계: 거리 5 인 상자는 반경 5 에 걸리고 4.99 에는 안 걸린다", function()
			local g = grid()
			G.insert(g, "a", 10, 0, 20, 10)
			expect(G.queryCircle(g, 5, 5, 5)).toEqual({ "a" })
			expect(G.queryCircle(g, 5, 5, 4.99)).toEqual({})
			expect(G.queryCircle(g, 15, 5, 0)).toEqual({ "a" }) -- 안쪽 점·반경 0
		end)

		t.test("모서리는 대각 거리: (13, 14) 에서 모서리 (10, 10) 까지 5", function()
			local g = grid()
			G.insert(g, "a", 0, 0, 10, 10)
			expect(G.queryCircle(g, 13, 14, 5)).toEqual({ "a" })
			expect(G.queryCircle(g, 13, 14, 4.9)).toEqual({})
		end)

		t.test("음수 좌표·칸 경계에 걸친 상자", function()
			local g = grid()
			G.insert(g, "neg", -25, -35, -5, -15)
			G.insert(g, "cross", -5, -5, 5, 5)
			expect(G.queryCircle(g, -15, -25, 1)).toEqual({ "neg" })
			expect(G.queryCircle(g, 0, 0, 1)).toEqual({ "cross" })
			expect(G.queryCircle(g, -5, -10, 5)).toEqual({ "cross", "neg" })
			expect(G.queryCircle(g, -10, 0, 5)).toEqual({ "cross" })
		end)

		t.test("긴 상자(활주로 1200): 먼 칸에서도 걸린다", function()
			local g = grid()
			G.insert(g, "runway", -600, 90, 600, 150)
			expect(G.queryCircle(g, 500, 80, 15)).toEqual({ "runway" })
			expect(G.queryCircle(g, -590, 120, 1)).toEqual({ "runway" })
			expect(G.queryCircle(g, 700, 120, 100)).toEqual({ "runway" }) -- 끝(600)에서 정확히 100
			expect(G.queryCircle(g, 700, 120, 99.9)).toEqual({})
			expect(G.queryCircle(g, 700, 120, 50)).toEqual({})
		end)

		t.test("결과는 Id 오름차순이고 같은 Id 는 한 번만(여러 칸에 걸친 항목)", function()
			local g = grid()
			for _, id in { "c", "a", "b10", "b2", "B" } do
				G.insert(g, id, 0, 0, 35, 35) -- 16 칸에 걸침
			end
			expect(G.queryCircle(g, 17, 17, 100)).toEqual({ "B", "a", "b10", "b2", "c" })
			expect(G.queryBox(g, -5, -5, 40, 40)).toEqual({ "B", "a", "b10", "b2", "c" })
		end)

		t.test("비정상 입력(비유한·음수 반경)은 빈 목록", function()
			local g = grid()
			G.insert(g, "a", 0, 0, 5, 5)
			expect(G.queryCircle(g, 0 / 0, 0, 5)).toEqual({})
			expect(G.queryCircle(g, 0, math.huge, 5)).toEqual({})
			expect(G.queryCircle(g, 0, 0, -1)).toEqual({})
			expect(G.queryCircle(g, 0, 0, 0 / 0)).toEqual({})
			expect(G.queryCircle(g, 0, 0, math.huge)).toEqual({})
		end)

		t.test(
			"아주 큰 반경도 끝나고 전부 돌려준다(칸 수가 항목 수보다 많으면 항목 훑기)",
			function()
				local g = grid()
				G.insert(g, "a", 0, 0, 5, 5)
				G.insert(g, "b", 1e5, -1e5, 1e5 + 5, -1e5 + 5)
				expect(G.queryCircle(g, 0, 0, 1e9)).toEqual({ "a", "b" })
			end
		)
	end)

	t.describe("queryBox: 겹치거나 닿으면(경계 포함)", function()
		t.test("변이 닿기만 해도 걸리고 1e-3 떨어지면 안 걸린다", function()
			local g = grid()
			G.insert(g, "a", 10, 10, 20, 20)
			expect(G.queryBox(g, 20, 20, 30, 30)).toEqual({ "a" }) -- 모서리 접촉
			expect(G.queryBox(g, 0, 0, 10, 10)).toEqual({ "a" })
			expect(G.queryBox(g, 20.001, 0, 30, 30)).toEqual({})
			expect(G.queryBox(g, 12, 12, 13, 13)).toEqual({ "a" }) -- 안에 든 작은 상자
			expect(G.queryBox(g, 0, 0, 100, 100)).toEqual({ "a" }) -- 항목을 감싸는 큰 상자
		end)

		t.test("비정상 입력은 빈 목록", function()
			local g = grid()
			G.insert(g, "a", 0, 0, 5, 5)
			expect(G.queryBox(g, 5, 0, 0, 5)).toEqual({})
			expect(G.queryBox(g, 0, 0, 0 / 0, 5)).toEqual({})
			expect(G.queryBox(g, -math.huge, 0, 5, 5)).toEqual({})
		end)

		t.test("많은 항목에서 원 질의와 상자 질의가 전수 비교와 같다", function()
			local g = grid()
			local items = {}
			for i = 1, 200 do
				local x = ((i * 37) % 400) - 200
				local z = ((i * 91) % 400) - 200
				local w, d = (i % 7) * 3, (i % 5) * 4
				local id = string.format("i%03d", i)
				items[id] = { x, z, x + w, z + d }
				G.insert(g, id, x, z, x + w, z + d)
			end
			for _, q in { { 0, 0, 30 }, { -150, 120, 55 }, { 199, -199, 12 }, { 50, 50, 0 } } do
				local expected = {}
				for id, b in items do
					local dx = math.max(b[1] - q[1], 0, q[1] - b[3])
					local dz = math.max(b[2] - q[2], 0, q[2] - b[4])
					if dx * dx + dz * dz <= q[3] * q[3] then
						table.insert(expected, id)
					end
				end
				table.sort(expected)
				expect({ q[1], q[2], G.queryCircle(g, q[1], q[2], q[3]) }).toEqual({ q[1], q[2], expected })
			end
			local expectedBox = {}
			for id, b in items do
				if b[1] <= 60 and b[3] >= -40 and b[2] <= 90 and b[4] >= 10 then
					table.insert(expectedBox, id)
				end
			end
			table.sort(expectedBox)
			expect(G.queryBox(g, -40, 10, 60, 90)).toEqual(expectedBox)
		end)
	end)
end
