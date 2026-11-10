--!nonstrict
-- 8단계 base-logic: Logic/StructureMelee 괴수 근접 → 구조물 선택·피해량. 계약: docs/stages/stage-8.md §3.3·§9.2, 결정 D-204.
-- 사양 문장: "괴수: 근접 공격을 하고, 지나가는 건물을 파괴한다."
-- 시험이 쓰는 설정은 이 파일 안의 고정값이다. Yaw 규약: 로컬 X 의 월드 방향 = (cos θ, -sin θ).
return function(t)
	local expect = t.expect
	local Melee = t.load("shared/Logic/StructureMelee")

	local CFG = { DamageMultiplier = 1.5, MaxStructuresPerAttack = 3, RangePadding = 2 }

	local function box(id, x, z, w, d, extra)
		local value = { Id = id, X = x, Z = z, Yaw = 0, W = w, D = d, MinY = 0, MaxY = 10 }
		for key, v in extra or {} do
			value[key] = v
		end
		return value
	end

	-- 북(-Z)을 보는 공격. 기본 사거리 10, 부채꼴 90 도, 수직 도달 8
	local function attack(x, z, extra)
		local value = {
			Origin = { x = x, y = 1, z = z },
			Direction = { x = 0, y = 0, z = -1 },
			Range = 10,
			AngleDegrees = 90,
			VerticalReach = 8,
		}
		for key, v in extra or {} do
			value[key] = v
		end
		return value
	end

	local function ids(hits)
		local list = {}
		for _, hit in hits do
			table.insert(list, hit.Id)
		end
		return list
	end

	t.describe("boxOf: 3a 구조물 + 지면 높이", function()
		t.test("중심 수평·회전·크기·높이 구간(지면 ~ 지면 + h)을 옮긴다", function()
			local structure = { Id = "B/s", Center = { x = 30, z = -40 }, Yaw = 25, Size = { w = 8, d = 12, h = 6 } }
			expect(Melee.boxOf(structure, 3)).toEqual({
				Id = "B/s",
				X = 30,
				Z = -40,
				Yaw = 25,
				W = 8,
				D = 12,
				MinY = 3,
				MaxY = 9,
			})
		end)
	end)

	t.describe(
		"거리: 회전된 직사각형까지 최단 수평 거리 <= Range + RangePadding(경계 포함)",
		function()
			t.test("Yaw 0: 정면 앞 거리와 사거리 경계(Range + RangePadding = 12)", function()
				-- 상자 z 범위 [-14, -4]·원점 z = 0 → 앞 모서리까지 4
				local hits = Melee.select(CFG, attack(0, 0), { box("S", 0, -9, 10, 10) })
				expect(hits).toEqual({ { Id = "S", Distance = 4 } })
				-- 거리 정확히 12 = 맞음, 12.01 = 안 맞음
				expect(#Melee.select(CFG, attack(0, 0), { box("S", 0, -17, 10, 10) })).toBe(1) -- 앞 면 z = -12
				expect(#Melee.select(CFG, attack(0, 0), { box("S", 0, -17.02, 10, 10) })).toBe(0)
			end)

			t.test("Yaw 90·180·임의에서도 같은 거리(로컬 길이 W·D 가 회전을 따른다)", function()
				-- 길이 40(W) × 폭 4(D) 의 긴 상자. Yaw 90 이면 월드에서는 Z 방향으로 길다(로컬 X = (cos90, -sin90) = (0, -1)).
				local long = box("L", 0, -20, 40, 4, { Yaw = 90 })
				-- 원점 (0, 0): 상자 z 범위 [-40, 0], x 범위 [-2, 2] → 원점이 안쪽(경계) → 거리 0
				expect(Melee.select(CFG, attack(0, 0), { long })).toEqual({ { Id = "L", Distance = 0 } })
				-- 옆으로 6 떨어진 곳: 거리 4
				expect(
					Melee.select(CFG, attack(-6, -20, { Direction = { x = 1, y = 0, z = 0 } }), { long })[1].Distance
				).toBe(4)
				-- Yaw 180 은 Yaw 0 과 같은 직사각형(대칭)
				local a = Melee.select(CFG, attack(0, 0), { box("S", 3, -9, 10, 6, { Yaw = 180 }) })
				local b = Melee.select(CFG, attack(0, 0), { box("S", 3, -9, 10, 6, { Yaw = 0 }) })
				expect(a).toEqual(b)
				-- 임의 각(30 도): 회전하지 않은 같은 상자와 거리가 다르다 = 회전을 쓰고 있다
				local rotated = Melee.select(CFG, attack(0, 0), { box("S", 0, -12, 20, 2, { Yaw = 30 }) })
				local plain = Melee.select(CFG, attack(0, 0), { box("S", 0, -12, 20, 2, { Yaw = 0 }) })
				expect(rotated[1].Distance).toBeLessThan(plain[1].Distance)
			end)

			t.test("원점이 직사각형 안이면 거리 0 이고 방향과 무관하게 맞는다(a)", function()
				local hits = Melee.select(
					CFG,
					attack(0, -9, { Direction = { x = 0, y = 0, z = 1 } }),
					{ box("S", 0, -9, 10, 10) }
				)
				expect(hits).toEqual({ { Id = "S", Distance = 0 } })
			end)
		end
	)

	t.describe(
		"수직 도달: 높이 구간 밖이면 가까운 면까지 높이 차 <= VerticalReach(경계 포함)",
		function()
			t.test("위·아래·경계", function()
				local boxes = { box("S", 0, -9, 10, 10) } -- 높이 [0, 10]
				local function at(y)
					return #Melee.select(CFG, attack(0, 0, { Origin = { x = 0, y = y, z = 0 } }), boxes)
				end
				expect(at(5)).toBe(1) -- 구간 안
				expect(at(18)).toBe(1) -- 위로 8 = 경계
				expect(at(18.01)).toBe(0)
				expect(at(-8)).toBe(1) -- 아래로 8 = 경계
				expect(at(-8.01)).toBe(0)
			end)
		end
	)

	t.describe("부채꼴 (a)~(d)(느슨한 근사)", function()
		-- 공격: 원점 (0,0) 북을 봄, 사거리 10 + 2, 90 도(±45)
		t.test(
			"(b) 최근접점이 방향 ±AngleDegrees/2 안: 정면·비스듬한(23도) 상자는 맞고 80도 옆은 아니다",
			function()
				expect(#Melee.select(CFG, attack(0, 0), { box("S", 0, -9, 4, 4) })).toBe(1) -- 정면
				expect(#Melee.select(CFG, attack(0, 0), { box("S", 5, -9, 4, 4) })).toBe(1) -- 최근접점 (3,-7): 약 23도
				-- 최근접점 (6,-1) 은 약 80도 밖이고, 45도 경계선(5,-5)·(6,-6)도 상자(z -5~-1, x 6~10)를 비껴간다
				expect(#Melee.select(CFG, attack(0, 0), { box("S", 8, -3, 4, 4) })).toBe(0)
			end
		)

		t.test("뒤쪽·정반대 방향의 구조물은 사거리 안이어도 맞지 않는다", function()
			expect(#Melee.select(CFG, attack(0, 0), { box("S", 0, 9, 4, 4) })).toBe(0) -- 정반대
			expect(#Melee.select(CFG, attack(0, 0), { box("S", 9, 0, 4, 4) })).toBe(0) -- 정옆(90도 > 45도)
		end)

		t.test("각도 경계(±45 도)는 포함: 정확히 45 도 방향의 점 상자", function()
			-- 원점 (0,0), 점에 가까운 아주 작은 상자(W = D = 0): 방향 (-5, -5) 는 정확히 45 도
			expect(#Melee.select(CFG, attack(0, 0), { box("S", 5, -5, 0, 0) })).toBe(1)
			expect(#Melee.select(CFG, attack(0, 0), { box("S", -5, -5, 0, 0) })).toBe(1)
			expect(#Melee.select(CFG, attack(0, 0), { box("S", 5.2, -5, 0, 0) })).toBe(0) -- 45 도 밖
		end)

		t.test(
			"(c) 큰 구조물을 나란히 쳐도 앞에 있으면 맞는다: 중심선이 직사각형을 사거리 안에서 가른다",
			function()
				-- 길이 1200 의 활주로형 상자가 원점 오른쪽 6 떨어져 Z 방향으로 누워 있다. 최근접점은 정옆(90 도)이라 (b) 는 거짓이지만
				-- 부채꼴 경계선(45 도)이 직사각형과 만난다.
				local runway = box("R", 9, -300, 6, 1200)
				expect(#Melee.select(CFG, attack(0, 0), { runway })).toBe(1)
				-- 반대편(왼쪽)도 같다
				expect(#Melee.select(CFG, attack(0, 0), { box("R", -9, -300, 6, 1200) })).toBe(1)
			end
		)

		t.test(
			"(c)(d) 긴 상자의 먼 모서리만 부채꼴(±15도) 안이어도 맞는다. 사거리 밖이면 아니다",
			function()
				local narrow = attack(0, 0, { AngleDegrees = 30 })
				-- x 3~4, z -11.5~-1: 최근접점 (3,-1) 은 71도 밖이지만 모서리 (3,-11.5) 는 14.6도 안
				expect(#Melee.select(CFG, narrow, { box("S", 3.5, -6.25, 1, 10.5) })).toBe(1)
				-- x 5~6: 모서리 (5,-11.5) 는 23도 밖이고 15도 경계선은 사거리(12) 안에서 상자에 닿지 않는다
				expect(#Melee.select(CFG, narrow, { box("S", 5.5, -6.25, 1, 10.5) })).toBe(0)
			end
		)

		t.test("수평 방향이 0 벡터면 원점이 상자 안일 때만 맞는다", function()
			local zero = attack(0, 0, { Direction = { x = 0, y = 0, z = 0 } })
			expect(#Melee.select(CFG, zero, { box("S", 0, -9, 4, 4) })).toBe(0)
			expect(#Melee.select(CFG, zero, { box("S", 0, 0, 4, 4) })).toBe(1)
		end)

		t.test("AngleDegrees 가 360 이면 사방", function()
			local all = attack(0, 0, { AngleDegrees = 360 })
			expect(#Melee.select(CFG, all, { box("S", 0, 9, 4, 4) })).toBe(1)
			expect(#Melee.select(CFG, all, { box("S", 9, 0, 4, 4) })).toBe(1)
		end)
	end)

	t.describe("결과: 가까운 순·상한·Alive·중복", function()
		t.test("Distance 오름차순, 같으면 Id 오름차순", function()
			local boxes = {
				box("C", 0, -9, 4, 4), -- 거리 7
				box("B", -3, -5, 2, 2), -- 거리 4
				box("A", 3, -5, 2, 2), -- 거리 4
			}
			expect(ids(Melee.select(CFG, attack(0, 0), boxes))).toEqual({ "A", "B", "C" })
		end)

		t.test("MaxStructuresPerAttack 개만(가까운 것부터), 0 이하면 빈 목록", function()
			local boxes = {}
			for index = 1, 6 do
				table.insert(boxes, box("S" .. index, 0, -(2 + index * 1.5), 2, 1))
			end
			expect(ids(Melee.select(CFG, attack(0, 0), boxes))).toEqual({ "S1", "S2", "S3" })
			expect(
				#Melee.select(
					{ DamageMultiplier = 1, MaxStructuresPerAttack = 0, RangePadding = 2 },
					attack(0, 0),
					boxes
				)
			).toBe(0)
			expect(
				#Melee.select(
					{ DamageMultiplier = 1, MaxStructuresPerAttack = 1, RangePadding = 2 },
					attack(0, 0),
					boxes
				)
			).toBe(1)
		end)

		t.test("Alive = false 인 구조물은 제외(nil·true 는 후보)", function()
			local boxes = {
				box("D", 0, -5, 2, 2, { Alive = false }),
				box("N", 0, -7, 2, 2),
				box("T", 0, -9, 2, 2, { Alive = true }),
			}
			expect(ids(Melee.select(CFG, attack(0, 0), boxes))).toEqual({ "N", "T" })
		end)

		t.test("같은 Id 는 한 번만, 비유한 상자는 건너뛴다", function()
			local boxes = {
				box("S", 0, -5, 2, 2),
				box("S", 0, -6, 2, 2),
				box("X", 0 / 0, -5, 2, 2),
				box("Y", 0, -5, math.huge, 2),
			}
			expect(ids(Melee.select(CFG, attack(0, 0), boxes))).toEqual({ "S" })
		end)

		t.test("입력 상자·공격을 바꾸지 않는다, 비정상 공격은 빈 목록", function()
			local boxes = { box("S", 0, -5, 2, 2) }
			local before = table.clone(boxes[1])
			Melee.select(CFG, attack(0, 0), boxes)
			expect(boxes[1]).toEqual(before)
			expect(#Melee.select(CFG, attack(0 / 0, 0), boxes)).toBe(0)
			expect(#Melee.select(CFG, attack(0, 0, { Range = math.huge }), boxes)).toBe(0)
		end)

		t.test("설정 오류(비유한 RangePadding)는 error", function()
			expect(pcall(Melee.select, { MaxStructuresPerAttack = 3, RangePadding = 0 / 0 }, attack(0, 0), {})).toBe(
				false
			)
		end)
	end)

	t.describe("damageFor: 피해 = 공격력 × DamageMultiplier", function()
		t.test("배율 적용, 유한한 양수가 아니면 0", function()
			expect(Melee.damageFor(CFG, 90)).toBe(135)
			expect(Melee.damageFor(CFG, 0)).toBe(0)
			expect(Melee.damageFor(CFG, -5)).toBe(0)
			expect(Melee.damageFor(CFG, 0 / 0)).toBe(0)
			expect(Melee.damageFor(CFG, math.huge)).toBe(0)
			expect(pcall(Melee.damageFor, { DamageMultiplier = 0 / 0 }, 5)).toBe(false)
		end)
	end)
end
