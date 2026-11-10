--!nonstrict
-- 6b단계 projectile-logic: Logic/Projectile 폭발 거리 감쇠·boxDistance·pickTargets. 사양: "괴수 접촉과 중화기(전차/미사일/함포/항공 무장) 피격" — 폭발은 반경 안 대상에게 거리 감쇠 피해를 주고,
-- 같은 대상(여러 파트를 가진 캐릭터·차량·큰 괴수)은 한 번만 맞는다. 폭발 설정은 Config.VehicleWeapons 에서 읽고, 경계 계산은 시험용 숫자를 쓴다. 계약: docs/stages/stage-6b.md §3.1·§9.2.
return function(t)
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local TableUtil = t.load("shared/Util/TableUtil")

	-- 시험용 폭발: 전량 반경 5, 반경 16, 가장자리 25%
	local E = { Radius = 16, FullRadius = 5, EdgeRatio = 0.25 }

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-9)
	end

	t.describe("explosionFactor: 전량 반경 안 1 → 반경 가장자리 EdgeRatio → 밖 0", function()
		t.test("전량 반경 안(0 과 경계 FullRadius 포함)은 1 이다", function()
			expect(Projectile.explosionFactor(E, 0)).toBe(1)
			expect(Projectile.explosionFactor(E, 2.5)).toBe(1)
			expect(Projectile.explosionFactor(E, E.FullRadius)).toBe(1)
		end)

		t.test("전량 반경을 조금만 넘어도 1 보다 작아진다", function()
			local factor = Projectile.explosionFactor(E, E.FullRadius + 0.01)
			expect(factor < 1).toBe(true)
			expect(factor > E.EdgeRatio).toBe(true)
		end)

		t.test(
			"전량 반경과 반경 사이는 1 에서 EdgeRatio 로 선형으로 줄어든다(가운데 = 중간값)",
			function()
				local middle = (E.FullRadius + E.Radius) / 2
				expect(near(Projectile.explosionFactor(E, middle), (1 + E.EdgeRatio) / 2)).toBe(true)
				expect(near(Projectile.explosionFactor(E, E.FullRadius + 2.2), 1 - (1 - E.EdgeRatio) * 2.2 / 11)).toBe(
					true
				)
			end
		)

		t.test("반경 가장자리(경계 포함)에서는 EdgeRatio 이고, 반경 밖은 0 이다", function()
			expect(near(Projectile.explosionFactor(E, E.Radius), E.EdgeRatio)).toBe(true)
			expect(Projectile.explosionFactor(E, E.Radius + 1e-6)).toBe(0)
			expect(Projectile.explosionFactor(E, E.Radius * 10)).toBe(0)
		end)

		t.test("거리가 늘면 비율은 줄거나 같다(단조 감소)", function()
			local previous = 2
			for step = 0, 400 do
				local factor = Projectile.explosionFactor(E, step * 0.05)
				expect(factor <= previous + 1e-12).toBe(true)
				expect(factor >= 0 and factor <= 1).toBe(true)
				previous = factor
			end
		end)

		t.test("음수 거리는 0 으로 보고(= 1), NaN·무한대는 0 이다", function()
			expect(Projectile.explosionFactor(E, -3)).toBe(1)
			expect(Projectile.explosionFactor(E, 0 / 0)).toBe(0)
			expect(Projectile.explosionFactor(E, math.huge)).toBe(0)
			expect(Projectile.explosionFactor(E, -math.huge)).toBe(0)
		end)

		t.test(
			"FullRadius = Radius 이면 반경 안은 1·밖은 0 이고 EdgeRatio 0 이면 가장자리에서 0 이 된다",
			function()
				local flat = { Radius = 10, FullRadius = 10, EdgeRatio = 0.5 }
				expect(Projectile.explosionFactor(flat, 10)).toBe(1)
				expect(Projectile.explosionFactor(flat, 10.001)).toBe(0)
				local toZero = { Radius = 10, FullRadius = 2, EdgeRatio = 0 }
				expect(near(Projectile.explosionFactor(toZero, 10), 0)).toBe(true)
				expect(Projectile.explosionFactor({ Radius = 10, FullRadius = 2, EdgeRatio = 1 }, 10)).toBe(1)
			end
		)

		t.test("설정 실수(FullRadius > Radius·EdgeRatio 가 0~1 밖·비유한)는 error", function()
			for _, bad in
				{
					{ Radius = 5, FullRadius = 6, EdgeRatio = 0.5 },
					{ Radius = 5, FullRadius = 1, EdgeRatio = 1.5 },
					{ Radius = 5, FullRadius = 1, EdgeRatio = -0.1 },
					{ Radius = 5, FullRadius = 1, EdgeRatio = 0 / 0 },
					{ Radius = math.huge, FullRadius = 1, EdgeRatio = 0.5 },
				}
			do
				expect(function()
					Projectile.explosionFactor(bad, 1)
				end).toThrow()
			end
		end)

		t.test(
			"실제 두 무기의 설정은 오류 없이 계산되고 전량 반경에서 1·가장자리에서 EdgeRatio 이다",
			function()
				for _, cfg in VehicleWeapons do
					local p = {
						Radius = cfg.Projectile.ExplosionRadius,
						FullRadius = cfg.Projectile.ExplosionFullRadius,
						EdgeRatio = cfg.Projectile.ExplosionEdgeRatio,
					}
					expect(Projectile.explosionFactor(p, p.FullRadius)).toBe(1)
					expect(near(Projectile.explosionFactor(p, p.Radius), p.EdgeRatio)).toBe(true)
					expect(Projectile.explosionFactor(p, p.Radius + 0.5)).toBe(0)
				end
			end
		)
	end)

	t.describe("explosionDamage = 피해 × 감쇠 비율", function()
		t.test("전량·중간·가장자리·밖에서 피해가 비율대로 나온다", function()
			expect(Projectile.explosionDamage(E, 1000, 0)).toBe(1000)
			expect(near(Projectile.explosionDamage(E, 1000, 10.5), 625)).toBe(true)
			expect(near(Projectile.explosionDamage(E, 1000, 16), 250)).toBe(true)
			expect(Projectile.explosionDamage(E, 1000, 16.5)).toBe(0)
			expect(Projectile.explosionDamage(E, 0, 3)).toBe(0)
		end)
	end)

	t.describe("boxDistance: 파트 로컬 점 → 축 정렬 상자 최단 거리", function()
		local HALF = { x = 2, y = 1, z = 4 }

		t.test("점이 상자 안(중심·면 위·모서리 위)이면 0", function()
			expect(Projectile.boxDistance({ x = 0, y = 0, z = 0 }, HALF)).toBe(0)
			expect(Projectile.boxDistance({ x = 1, y = -0.5, z = 3 }, HALF)).toBe(0)
			expect(Projectile.boxDistance({ x = 2, y = 0, z = 0 }, HALF)).toBe(0) -- 면 위
			expect(Projectile.boxDistance({ x = -2, y = 1, z = 4 }, HALF)).toBe(0) -- 모서리 위
		end)

		t.test("면 바깥은 그 축의 거리(양·음 방향 대칭)", function()
			expect(near(Projectile.boxDistance({ x = 5, y = 0, z = 0 }, HALF), 3)).toBe(true)
			expect(near(Projectile.boxDistance({ x = -5, y = 0, z = 0 }, HALF), 3)).toBe(true)
			expect(near(Projectile.boxDistance({ x = 0, y = -1.5, z = 0 }, HALF), 0.5)).toBe(true)
			expect(near(Projectile.boxDistance({ x = 0, y = 0, z = 9 }, HALF), 5)).toBe(true)
		end)

		t.test("모서리 바깥은 두 축·세 축의 직선 거리다(3-4-5·2-3-6-7)", function()
			expect(near(Projectile.boxDistance({ x = 5, y = 5, z = 0 }, HALF), 5)).toBe(true) -- (3, 4)
			expect(near(Projectile.boxDistance({ x = 4, y = 4, z = 10 }, HALF), 7)).toBe(true) -- (2, 3, 6)
			expect(near(Projectile.boxDistance({ x = -4, y = -4, z = -10 }, HALF), 7)).toBe(true)
		end)

		t.test(
			"큰 파트의 가장자리에서 폭발하면 중심 거리가 아니라 면까지의 거리다(큰 괴수 몸)",
			function()
				local bigHalf = { x = 30, y = 20, z = 30 }
				local point = { x = 33, y = 0, z = 0 }
				expect(near(Projectile.boxDistance(point, bigHalf), 3)).toBe(true)
				local centerDistance = math.sqrt(33 * 33)
				expect(Projectile.boxDistance(point, bigHalf) < centerDistance).toBe(true)
			end
		)

		t.test("비유한 입력은 math.huge(pickTargets 가 걸러낸다)", function()
			expect(Projectile.boxDistance({ x = 0 / 0, y = 0, z = 0 }, HALF)).toBe(math.huge)
			expect(Projectile.boxDistance({ x = 0, y = 0, z = 0 }, { x = math.huge, y = 1, z = 1 })).toBe(math.huge)
		end)
	end)

	t.describe("pickTargets: 중복 제거·거리순·상한·반경 밖 제외", function()
		local function keysOf(list)
			local keys = {}
			for _, entry in list do
				table.insert(keys, entry.Key)
			end
			return keys
		end

		t.test("같은 대상(Key)의 여러 파트는 가장 가까운 거리 하나로 합친다", function()
			local picked = Projectile.pickTargets({
				{ Key = "A", Distance = 8 },
				{ Key = "A", Distance = 3 },
				{ Key = "A", Distance = 12 },
				{ Key = "B", Distance = 5 },
			}, 16, 10)
			expect(picked).toEqual({ { Key = "A", Distance = 3 }, { Key = "B", Distance = 5 } })
		end)

		t.test("Distance 오름차순, 같은 거리면 먼저 나온 Key 가 앞이다", function()
			local picked = Projectile.pickTargets({
				{ Key = "far", Distance = 9 },
				{ Key = "tieA", Distance = 4 },
				{ Key = "near", Distance = 1 },
				{ Key = "tieB", Distance = 4 },
			}, 16, 10)
			expect(keysOf(picked)).toEqual({ "near", "tieA", "tieB", "far" })
			-- 순서는 처음 나온 Key 기준이다(뒤에 더 가까운 파트가 나와도 처음 나온 순서가 유지된다)
			local reordered = Projectile.pickTargets({
				{ Key = "X", Distance = 6 },
				{ Key = "Y", Distance = 4 },
				{ Key = "X", Distance = 4 },
			}, 16, 10)
			expect(keysOf(reordered)).toEqual({ "X", "Y" })
		end)

		t.test(
			"반경 안만 포함한다(반경과 같은 거리는 포함, 넘으면 제외, 0 도 포함)",
			function()
				local picked = Projectile.pickTargets({
					{ Key = "center", Distance = 0 },
					{ Key = "edge", Distance = 16 },
					{ Key = "out", Distance = 16.0001 },
				}, 16, 10)
				expect(keysOf(picked)).toEqual({ "center", "edge" })
			end
		)

		t.test("maxTargets 개까지만 가까운 순으로 돌려준다(경계 maxTargets = 개수)", function()
			local candidates = {}
			for index = 1, 6 do
				table.insert(candidates, { Key = "K" .. index, Distance = index })
			end
			expect(keysOf(Projectile.pickTargets(candidates, 16, 3))).toEqual({ "K1", "K2", "K3" })
			expect(#Projectile.pickTargets(candidates, 16, 6)).toBe(6)
			expect(#Projectile.pickTargets(candidates, 16, 7)).toBe(6)
			expect(keysOf(Projectile.pickTargets(candidates, 16, 1))).toEqual({ "K1" })
		end)

		t.test(
			"상한은 중복 제거 뒤의 대상 수에 적용한다(파트가 많아도 대상 수로 센다)",
			function()
				local candidates = {}
				for part = 1, 10 do
					table.insert(candidates, { Key = "monster", Distance = part })
				end
				table.insert(candidates, { Key = "tank", Distance = 12 })
				expect(keysOf(Projectile.pickTargets(candidates, 16, 2))).toEqual({ "monster", "tank" })
			end
		)

		t.test("maxTargets 가 1 미만·NaN·무한대이면 빈 목록, 소수는 내림이다", function()
			local candidates = { { Key = "A", Distance = 1 }, { Key = "B", Distance = 2 }, { Key = "C", Distance = 3 } }
			for _, bad in { 0, -1, 0.9, 0 / 0, math.huge } do
				expect(Projectile.pickTargets(candidates, 16, bad)).toEqual({})
			end
			expect(#Projectile.pickTargets(candidates, 16, 2.9)).toBe(2)
		end)

		t.test("비유한·음수 거리, 비정상 반경, 빈 목록은 빈 결과(오류 없음)", function()
			expect(Projectile.pickTargets({}, 16, 5)).toEqual({})
			expect(Projectile.pickTargets({
				{ Key = "nan", Distance = 0 / 0 },
				{ Key = "inf", Distance = math.huge },
				{ Key = "neg", Distance = -1 },
			}, 16, 5)).toEqual({})
			expect(Projectile.pickTargets({ { Key = "A", Distance = 1 } }, 0 / 0, 5)).toEqual({})
			expect(Projectile.pickTargets({ { Key = "A", Distance = 1 } }, math.huge, 5)).toEqual({})
		end)

		t.test("Key 는 표(Model)여도 되고 입력 목록·항목을 바꾸지 않는다", function()
			local modelA, modelB = { name = "A" }, { name = "B" }
			local candidates = {
				{ Key = modelA, Distance = 7 },
				{ Key = modelB, Distance = 2 },
				{ Key = modelA, Distance = 1 },
			}
			local before = TableUtil.deepCopy(candidates)
			local picked = Projectile.pickTargets(candidates, 16, 5)
			expect(#picked).toBe(2)
			expect(picked[1].Key).toBe(modelA)
			expect(picked[1].Distance).toBe(1)
			expect(picked[2].Key).toBe(modelB)
			expect(candidates[1].Distance).toBe(before[1].Distance)
			expect(#candidates).toBe(3)
			picked[1].Distance = 99
			expect(candidates[3].Distance).toBe(1)
		end)
	end)
end
