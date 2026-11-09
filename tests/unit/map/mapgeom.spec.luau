--!nonstrict
-- 3a단계 geo: MapGeom(거리·사각형·꺾은선·공간 색인). 계약: docs/stages/stage-3a.md §3.1.
return function(t)
	local MapGeom = t.load("shared/Logic/MapGeom")
	local Rng = t.load("shared/Util/Rng")
	local expect = t.expect

	local function rect(x0, z0, x1, z1)
		return { x0 = x0, z0 = z0, x1 = x1, z1 = z1 }
	end

	t.describe("distPointSegment: 점에서 선분까지 최단 거리와 위치 t", function()
		t.test("선분 안쪽으로 내린 수선 / 양 끝 밖은 끝점까지(t 는 0~1 로 제한)", function()
			local cases = {
				-- px, pz, ax, az, bx, bz, 기대 거리, 기대 t
				{ 5, 3, 0, 0, 10, 0, 3, 0.5 },
				{ -4, 3, 0, 0, 10, 0, 5, 0 },
				{ 14, -3, 0, 0, 10, 0, 5, 1 },
				{ 0, 0, 0, 0, 10, 0, 0, 0 },
				{ 3, 4, 0, 0, 0, 0, 5, 0 }, -- A == B: 점까지 거리, t = 0
				{ 5, 5, 0, 0, 10, 10, 0, 0.5 }, -- 대각선 위
			}
			for _, c in cases do
				local d, u = MapGeom.distPointSegment(c[1], c[2], c[3], c[4], c[5], c[6])
				expect(d).toBeNear(c[7], 1e-9)
				expect(u).toBeNear(c[8], 1e-9)
			end
		end)
	end)

	t.describe("rectFromCenter: 중심·크기·Yaw → AABB", function()
		t.test("Yaw 0/180 은 그대로, 90/270 은 w 와 d 를 맞바꾼다", function()
			expect(MapGeom.rectFromCenter(100, 50, 40, 20, 0)).toEqual(rect(80, 40, 120, 60))
			expect(MapGeom.rectFromCenter(100, 50, 40, 20, 180)).toEqual(rect(80, 40, 120, 60))
			expect(MapGeom.rectFromCenter(100, 50, 40, 20, 90)).toEqual(rect(90, 30, 110, 70))
			expect(MapGeom.rectFromCenter(100, 50, 40, 20, 270)).toEqual(rect(90, 30, 110, 70))
			expect(MapGeom.rectFromCenter(100, 50, 40, 20, -90)).toEqual(rect(90, 30, 110, 70))
		end)

		t.test("Yaw 45 는 회전한 모서리 4개의 외접 AABB", function()
			local r = MapGeom.rectFromCenter(0, 0, 20, 20, 45)
			local half = 10 * math.sqrt(2)
			expect(r.x0).toBeNear(-half, 1e-9)
			expect(r.x1).toBeNear(half, 1e-9)
			expect(r.z0).toBeNear(-half, 1e-9)
			expect(r.z1).toBeNear(half, 1e-9)
		end)
	end)

	t.describe("pointInRect / rectsOverlap: 경계 규칙", function()
		local box = rect(0, 0, 10, 10)

		t.test("pointInRect 는 경계를 포함하고 margin 만큼 키워서 본다", function()
			expect(MapGeom.pointInRect(box, 0, 0)).toBe(true)
			expect(MapGeom.pointInRect(box, 10, 10)).toBe(true)
			expect(MapGeom.pointInRect(box, 10.001, 5)).toBe(false)
			expect(MapGeom.pointInRect(box, -2, 5, 2)).toBe(true)
			expect(MapGeom.pointInRect(box, -2.001, 5, 2)).toBe(false)
		end)

		t.test("rectsOverlap: 맞닿기만 하면 겹침 아님, 파고들면 겹침", function()
			expect(MapGeom.rectsOverlap(box, rect(10, 0, 20, 10))).toBe(false)
			expect(MapGeom.rectsOverlap(box, rect(9.999, 0, 20, 10))).toBe(true)
			expect(MapGeom.rectsOverlap(box, rect(2, 2, 3, 3))).toBe(true) -- 포함
			expect(MapGeom.rectsOverlap(box, rect(0, 10, 10, 20))).toBe(false)
			expect(MapGeom.rectsOverlap(box, rect(11, 11, 20, 20))).toBe(false)
		end)

		t.test(
			"rectsOverlap gap: 서로 gap 이상 떨어져 있어야 겹치지 않음(정확히 gap 만큼은 허용)",
			function()
				local other = rect(15, 0, 25, 10) -- 간격 5
				expect(MapGeom.rectsOverlap(box, other, 5)).toBe(false)
				expect(MapGeom.rectsOverlap(box, other, 5.001)).toBe(true)
				expect(MapGeom.rectsOverlap(other, box, 5.001)).toBe(true) -- 대칭
				expect(MapGeom.rectsOverlap(box, rect(15, 15, 25, 25), 5)).toBe(false) -- 대각선은 축별로 본다
				expect(MapGeom.rectsOverlap(box, rect(14, 14, 25, 25), 5)).toBe(true)
			end
		)
	end)

	t.describe("segmentTouchesRect: 선분과 (키운) 사각형의 교차", function()
		local box = rect(0, 0, 10, 10)

		t.test("관통·내부·한쪽 끝만 안·빗나감", function()
			local cases = {
				{ -5, 5, 15, 5, true }, -- 관통
				{ 2, 2, 8, 8, true }, -- 완전히 안
				{ -5, 5, 5, 5, true }, -- 한 끝만 안
				{ -5, -5, 5, -5, false }, -- 위쪽으로 빗나감
				{ 11, 0, 11, 10, false }, -- 오른쪽 옆을 나란히
				{ -5, 5, -1, 5, false }, -- 닿기 전에 끝남
				{ -5, 12, 12, -5, true }, -- 대각 관통(모서리 부근)
				{ -5, 30, 30, -5, false }, -- 대각선이 모서리(10,10) 밖으로 지나감
			}
			for _, c in cases do
				expect(MapGeom.segmentTouchesRect(c[1], c[2], c[3], c[4], box)).toBe(c[5])
			end
		end)

		t.test("경계에 닿기만 해도 true, 길이 0 선분은 점 판정", function()
			expect(MapGeom.segmentTouchesRect(10, -5, 10, 5, box)).toBe(true) -- 오른쪽 변 위를 지남
			expect(MapGeom.segmentTouchesRect(-5, 10, 5, 10, box)).toBe(true)
			expect(MapGeom.segmentTouchesRect(10, 10, 10, 10, box)).toBe(true)
			expect(MapGeom.segmentTouchesRect(10.5, 10, 10.5, 10, box)).toBe(false)
		end)

		t.test("inflate 만큼 키워서 본다(도로 가장자리와 건물 사이 간격 검사용)", function()
			expect(MapGeom.segmentTouchesRect(15, -5, 15, 15, box)).toBe(false)
			expect(MapGeom.segmentTouchesRect(15, -5, 15, 15, box, 5)).toBe(true)
			expect(MapGeom.segmentTouchesRect(15, -5, 15, 15, box, 4.99)).toBe(false)
		end)
	end)

	t.describe("polylineLength / polylineAt", function()
		local line = { { x = 0, z = 0 }, { x = 30, z = 0 }, { x = 30, z = 40 } }

		t.test("총 길이는 선분 길이의 합", function()
			expect(MapGeom.polylineLength(line)).toBe(70)
			expect(MapGeom.polylineLength({ { x = 1, z = 1 } })).toBe(0)
			expect(MapGeom.polylineLength({})).toBe(0)
		end)

		t.test("polylineAt: 시작·꺾임·끝과 그 선분의 진행 방향, 범위 밖은 제한", function()
			local p, dx, dz = MapGeom.polylineAt(line, 0)
			expect(p).toEqual({ x = 0, z = 0 })
			expect(dx).toBe(1)
			expect(dz).toBe(0)
			p, dx, dz = MapGeom.polylineAt(line, 15)
			expect(p).toEqual({ x = 15, z = 0 })
			p, dx, dz = MapGeom.polylineAt(line, 50)
			expect(p).toEqual({ x = 30, z = 20 })
			expect(dx).toBe(0)
			expect(dz).toBe(1)
			p = MapGeom.polylineAt(line, 999)
			expect(p).toEqual({ x = 30, z = 40 })
			p = MapGeom.polylineAt(line, -5)
			expect(p).toEqual({ x = 0, z = 0 })
		end)

		t.test("길이 0 선분은 건너뛰고, 빈 꺾은선은 오류", function()
			local p, dx, dz = MapGeom.polylineAt({ { x = 0, z = 0 }, { x = 0, z = 0 }, { x = 0, z = 10 } }, 4)
			expect(p).toEqual({ x = 0, z = 4 })
			expect(dx).toBe(0)
			expect(dz).toBe(1)
			p, dx, dz = MapGeom.polylineAt({ { x = 7, z = 8 } }, 3)
			expect(p).toEqual({ x = 7, z = 8 })
			expect(dx).toBe(0)
			expect(dz).toBe(0)
			expect(function()
				MapGeom.polylineAt({}, 1)
			end).toThrow("점이 없다")
		end)
	end)

	t.describe("공간 색인: 질의 결과는 id 오름차순·중복 없음", function()
		t.test("여러 셀에 걸친 사각형도 한 번만, id 오름차순으로 나온다", function()
			local index = MapGeom.newIndex(10)
			MapGeom.indexInsert(index, 7, rect(0, 0, 100, 5)) -- 셀 11개에 걸침
			MapGeom.indexInsert(index, 2, rect(40, 0, 50, 10))
			MapGeom.indexInsert(index, 5, rect(200, 200, 210, 210))
			expect(MapGeom.indexQuery(index, rect(35, 0, 60, 8))).toEqual({ 2, 7 })
			expect(MapGeom.indexQuery(index, rect(-1000, -1000, 1000, 1000))).toEqual({ 2, 5, 7 })
			expect(MapGeom.indexQuery(index, rect(300, 300, 310, 310))).toEqual({})
		end)

		t.test(
			"셀 후보가 아니라 실제 AABB 겹침으로 걸러서 돌려준다(같은 셀이어도 안 겹치면 제외, 맞닿음도 제외)",
			function()
				local index = MapGeom.newIndex(100)
				MapGeom.indexInsert(index, 1, rect(0, 0, 10, 10))
				expect(MapGeom.indexQuery(index, rect(50, 50, 60, 60))).toEqual({})
				expect(MapGeom.indexQuery(index, rect(10, 0, 20, 10))).toEqual({})
				expect(MapGeom.indexQuery(index, rect(9, 0, 20, 10))).toEqual({ 1 })
			end
		)

		t.test("inflate 는 질의 영역을 키운다(셀 경계를 넘어서도 이웃을 찾는다)", function()
			local index = MapGeom.newIndex(10)
			MapGeom.indexInsert(index, 1, rect(0, 0, 8, 8))
			local query = rect(25, 0, 30, 8) -- 간격 17, 셀 3칸 떨어짐
			expect(MapGeom.indexQuery(index, query, 10)).toEqual({})
			expect(MapGeom.indexQuery(index, query, 17)).toEqual({}) -- 정확히 간격만큼은 겹침 아님(rectsOverlap 과 같은 규칙)
			expect(MapGeom.indexQuery(index, query, 17.5)).toEqual({ 1 })
		end)

		t.test(
			"음수 좌표도 동작하고, 무작위 사각형 300개에서 전수 비교와 항상 같다",
			function()
				local rng = Rng.new(2024)
				local index = MapGeom.newIndex(64)
				local all = {}
				for id = 1, 300 do
					local x, z = rng:range(-1000, 1000), rng:range(-1000, 1000)
					local r = rect(x, z, x + rng:range(1, 150), z + rng:range(1, 150))
					all[id] = r
					MapGeom.indexInsert(index, id, r)
				end
				for _ = 1, 60 do
					local x, z = rng:range(-1000, 1000), rng:range(-1000, 1000)
					local q = rect(x, z, x + rng:range(1, 200), z + rng:range(1, 200))
					local gap = rng:chance(0.5) and rng:range(0, 40) or 0
					local expected = {}
					for id = 1, 300 do
						if MapGeom.rectsOverlap(q, all[id], gap) then
							table.insert(expected, id)
						end
					end
					expect(MapGeom.indexQuery(index, q, gap)).toEqual(expected)
				end
			end
		)

		t.test(
			"같은 id 를 두 번 넣거나 양의 정수가 아닌 id 는 오류, 입력 사각형은 바뀌지 않는다",
			function()
				local index = MapGeom.newIndex(10)
				local r = rect(0, 0, 5, 5)
				MapGeom.indexInsert(index, 1, r)
				r.x1 = 999 -- 넣은 뒤 원본을 고쳐도 색인은 영향 없음
				expect(MapGeom.indexQuery(index, rect(100, 0, 110, 5))).toEqual({})
				expect(function()
					MapGeom.indexInsert(index, 1, rect(0, 0, 1, 1))
				end).toThrow("이미 있다")
				for _, bad in { 0, -3, 1.5 } do
					expect(function()
						MapGeom.indexInsert(index, bad, rect(0, 0, 1, 1))
					end).toThrow("양의 정수")
				end
				expect(function()
					MapGeom.newIndex(0)
				end).toThrow("cellSize")
			end
		)
	end)
end
