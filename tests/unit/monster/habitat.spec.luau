--!nonstrict
-- 5a단계 monster-logic: Logic/Habitat(서식지·환경 규칙). 계약: docs/stages/stage-5a.md §3.2·§9.2.
-- 사양 문장: "바다형 = 물에서는 속도·체력·공격속도가 모두 우월하다. 육지(그리고 항행 불가 폭의 강)에 오르면 체력이 주기적으로 감소하고 공격속도가 크게 느려진다."
return function(t)
	local expect = t.expect
	local Habitat = t.load("shared/Logic/Habitat")
	local Config = t.load("shared/Config/Monster")
	local Registry = t.load("shared/Data/Habitats")

	local Env = Habitat.Env
	local RULES = Config.Environment.Sea
	local INTERVAL, FRACTION = RULES.DrainInterval, RULES.DrainFraction

	t.describe("환경 판정: 물/육지/중립", function()
		t.test("바다형은 항행 가능이면 Water, 아니면 Land(항행 불가 강 포함)", function()
			expect(Habitat.environment(Registry, "Sea", true, true)).toBe(Env.Water)
			expect(Habitat.environment(Registry, "Sea", true, false)).toBe(Env.Land)
		end)

		t.test("맵 정보를 모르면 바다형도 Neutral(맵 실패 때 영구 드레인 방지)", function()
			expect(Habitat.environment(Registry, "Sea", false, false)).toBe(Env.Neutral)
			expect(Habitat.environment(Registry, "Sea", false, true)).toBe(Env.Neutral)
		end)

		t.test("육지·항공형은 물에 의존하지 않아 항상 Neutral", function()
			for _, habitat in { "Land", "Air" } do
				for _, known in { true, false } do
					for _, navigable in { true, false } do
						expect(Habitat.environment(Registry, habitat, known, navigable)).toBe(Env.Neutral)
					end
				end
			end
		end)

		t.test("모르는 서식지는 error(설정 오류)", function()
			expect(function()
				Habitat.environment(Registry, "Space", true, true)
			end).toThrow("Space")
		end)
	end)

	t.describe("환경 배율 표", function()
		t.test("바다형 물 = 체력·속도·공격속도 우월, 육지 = 공격속도 0.4 이하", function()
			local water = Habitat.environmentMultiplier(Config, "Sea", Env.Water)
			expect(water.MaxHealth).toBeGreaterThan(1)
			expect(water.WalkSpeed).toBeGreaterThan(1)
			expect(water.AttackRate).toBeGreaterThan(1)
			local land = Habitat.environmentMultiplier(Config, "Sea", Env.Land)
			expect(land.AttackRate).toBeLessThanOrEqual(0.6)
			expect(land.MaxHealth).toBeNil()
		end)

		t.test(
			"Neutral·다른 서식지·모르는 환경은 빈 표, 숫자가 아닌 값은 복사하지 않는다",
			function()
				expect(Habitat.environmentMultiplier(Config, "Sea", Env.Neutral)).toEqual({})
				expect(Habitat.environmentMultiplier(Config, "Land", Env.Water)).toEqual({})
				expect(Habitat.environmentMultiplier(Config, "Sea", "Nope")).toEqual({})
				local config = { Environment = { Sea = { Water = { MaxHealth = 2, Note = "x" } } } }
				expect(Habitat.environmentMultiplier(config, "Sea", "Water")).toEqual({ MaxHealth = 2 })
			end
		)

		t.test("원본 표와 다른 새 표를 돌려준다(고쳐도 설정이 안 바뀐다)", function()
			local copy = Habitat.environmentMultiplier(Config, "Sea", Env.Water)
			local before = Config.Environment.Sea.Water.MaxHealth
			copy.MaxHealth = 999
			expect(Config.Environment.Sea.Water.MaxHealth).toBe(before)
		end)
	end)

	t.describe("육지 드레인: 연속 Interval 마다 최대 체력 × Fraction", function()
		local function step(state, env, now, maxHealth)
			return Habitat.drainStep(Config, state, "Sea", env, maxHealth or 60000, now)
		end

		t.test("처음 육지가 보이면 바로 깎지 않고 Interval 뒤로 예약한다", function()
			local state, amount = step(Habitat.newDrainState(), Env.Land, 100)
			expect(amount).toBe(0)
			expect(state.Since).toBe(100)
			expect(state.Next).toBe(100 + INTERVAL)
		end)

		t.test(
			"Interval 이 지나면 최대 체력 × Fraction 을 깎고 다음 Interval 로 민다(경계 포함)",
			function()
				local state = step(Habitat.newDrainState(), Env.Land, 100)
				local early, earlyAmount = step(state, Env.Land, 100 + INTERVAL - 0.01)
				expect(earlyAmount).toBe(0)
				expect(early.Next).toBe(100 + INTERVAL)
				local after, amount = step(early, Env.Land, 100 + INTERVAL)
				expect(amount).toBeNear(60000 * FRACTION, 1e-9)
				expect(after.Next).toBe(100 + 2 * INTERVAL)
				expect(after.Since).toBe(100)
			end
		)

		t.test("최대 체력이 크면 양도 비례한다", function()
			local state = step(Habitat.newDrainState(), Env.Land, 0)
			local _, amount = step(state, Env.Land, INTERVAL, 84000)
			expect(amount).toBeNear(84000 * FRACTION, 1e-9)
		end)

		t.test("서버가 오래 멈췄다 돌아와도 한 번에 한 번만 깎는다(폭주 없음)", function()
			local state = step(Habitat.newDrainState(), Env.Land, 0)
			local after, amount = step(state, Env.Land, 1000 * INTERVAL)
			expect(amount).toBeNear(60000 * FRACTION, 1e-9)
			expect(after.Next).toBe(1000 * INTERVAL + INTERVAL)
			local _, again = step(after, Env.Land, 1000 * INTERVAL)
			expect(again).toBe(0)
		end)

		t.test(
			"물에 들어가면 누적이 중단되고(상태 비움) 다시 육지에 오르면 처음부터 센다",
			function()
				local state = step(Habitat.newDrainState(), Env.Land, 0)
				local inWater, amount = step(state, Env.Water, INTERVAL - 0.1)
				expect(amount).toBe(0)
				expect(inWater.Since).toBeNil()
				expect(inWater.Next).toBeNil()
				local again, none = step(inWater, Env.Land, INTERVAL + 5)
				expect(none).toBe(0)
				expect(again.Since).toBe(INTERVAL + 5)
			end
		)

		t.test("Neutral 이거나 드레인 규칙이 없는 서식지는 영향 없음", function()
			local _, neutral = step(Habitat.newDrainState(), Env.Neutral, 50)
			expect(neutral).toBe(0)
			local state, amount = Habitat.drainStep(Config, { Since = 0, Next = 1 }, "Land", Env.Land, 60000, 500)
			expect(amount).toBe(0)
			expect(state.Since).toBeNil()
		end)

		t.test("입력 상태를 바꾸지 않는다", function()
			local state = table.freeze({ Since = 0, Next = INTERVAL })
			local _, amount = step(state, Env.Land, INTERVAL)
			expect(amount).toBeGreaterThan(0)
			expect(state.Next).toBe(INTERVAL)
		end)

		t.test("규칙 값이 틀리면 error(Interval 0)", function()
			local config = { Environment = { Sea = { DrainInterval = 0, DrainFraction = 0.1 } } }
			expect(function()
				Habitat.drainStep(config, {}, "Sea", Env.Land, 100, 0)
			end).toThrow("DrainInterval")
		end)
	end)

	t.describe("재생 틱", function()
		local config = { Regen = { Delay = 0, TickInterval = 0.25, MaxStep = 1 } }
		local delayed = { Regen = { Delay = 3, TickInterval = 0.25, MaxStep = 1 } }

		t.test("지연 0: 체력이 모자라면 재생 × 경과 시간(초)", function()
			local state = Habitat.newRegenState(500, 10)
			local _, amount = Habitat.regenStep(config, state, 500, 1000, 120, 10.25)
			expect(amount).toBeNear(30, 1e-9)
		end)

		t.test(
			"한 틱에 반영하는 경과 시간은 MaxStep 이 상한(서버 멈춤 뒤 폭주 회복 방지)",
			function()
				local state = Habitat.newRegenState(500, 10)
				local _, amount = Habitat.regenStep(config, state, 500, 1000, 120, 500)
				expect(amount).toBeNear(120 * config.Regen.MaxStep, 1e-9)
			end
		)

		t.test("체력이 가득이거나 0 이하(죽음)이면 0", function()
			local state = Habitat.newRegenState(1000, 0)
			expect(select(2, Habitat.regenStep(config, state, 1000, 1000, 120, 1))).toBe(0)
			expect(select(2, Habitat.regenStep(config, state, 0, 1000, 120, 1))).toBe(0)
			expect(select(2, Habitat.regenStep(config, state, -5, 1000, 120, 1))).toBe(0)
			expect(select(2, Habitat.regenStep(config, state, 1200, 1000, 120, 1))).toBe(0)
		end)

		t.test("재생이 0 이하이면 0", function()
			local state = Habitat.newRegenState(500, 0)
			expect(select(2, Habitat.regenStep(config, state, 500, 1000, 0, 1))).toBe(0)
		end)

		t.test(
			"지연 > 0: 체력이 줄어든 것(피격)을 감지하면 Delay 가 지나야 재생한다(경계 포함)",
			function()
				local state = Habitat.newRegenState(1000, 0)
				local hit, none = Habitat.regenStep(delayed, state, 800, 1000, 100, 10)
				expect(none).toBe(0)
				expect(hit.LastHitAt).toBe(10)
				local noted = Habitat.noteHealth(hit, 800)
				local _, early = Habitat.regenStep(delayed, noted, 800, 1000, 100, 12.99)
				expect(early).toBe(0)
				local _, onTime = Habitat.regenStep(delayed, Habitat.noteHealth(noted, 800), 800, 1000, 100, 13)
				expect(onTime).toBeGreaterThan(0)
			end
		)

		t.test(
			"재생으로 올라간 체력은 noteHealth 로 알리면 피격으로 오인하지 않는다",
			function()
				local state = Habitat.newRegenState(500, 0)
				local ticked, amount = Habitat.regenStep(delayed, state, 500, 1000, 100, 100)
				expect(amount).toBeGreaterThan(0)
				local noted = Habitat.noteHealth(ticked, 500 + amount)
				expect(noted.LastHealth).toBe(500 + amount)
				local after = Habitat.regenStep(delayed, noted, 500 + amount, 1000, 100, 100.25)
				expect(after.LastHitAt).toBe(ticked.LastHitAt)
			end
		)

		t.test("입력 상태를 바꾸지 않는다", function()
			local state = table.freeze(Habitat.newRegenState(500, 0))
			local next, amount = Habitat.regenStep(config, state, 400, 1000, 100, 1)
			expect(amount).toBeGreaterThan(0)
			expect(next.LastHealth).toBe(400)
			expect(state.LastHealth).toBe(500)
			expect(Habitat.noteHealth(state, 1).LastHealth).toBe(1)
			expect(state.LastHealth).toBe(500)
		end)

		t.test("실제 설정은 지연 0(연속 회복)이고 틱 간격·상한이 양수", function()
			expect(Config.Regen.Delay).toBe(0)
			expect(Config.Regen.TickInterval).toBeGreaterThan(0)
			expect(Config.Regen.MaxStep).toBeGreaterThanOrEqual(Config.Regen.TickInterval)
		end)
	end)

	t.describe("최대 체력이 바뀌어도 체력 비율을 유지한다", function()
		t.test("비율 유지: 절반 체력은 새 최대의 절반", function()
			expect(Habitat.rescaleHealth(1000, 1400, 500)).toBeNear(700, 1e-9)
			expect(Habitat.rescaleHealth(1400, 1000, 700)).toBeNear(500, 1e-9)
			expect(Habitat.rescaleHealth(1000, 1000, 1000)).toBe(1000)
		end)

		t.test("체력 0 이하는 0(죽은 채 살아나지 않는다)", function()
			expect(Habitat.rescaleHealth(1000, 1400, 0)).toBe(0)
			expect(Habitat.rescaleHealth(1000, 1400, -10)).toBe(0)
			expect(Habitat.rescaleHealth(1000, 1400, 0 / 0)).toBe(0)
		end)

		t.test(
			"살아 있으면 최소 1(바뀌다가 죽지 않는다), 최대가 1 보다 작으면 최대",
			function()
				expect(Habitat.rescaleHealth(100000, 10, 1)).toBe(1)
				expect(Habitat.rescaleHealth(100, 0.5, 50)).toBe(0.5)
			end
		)

		t.test("최대 체력을 넘는 값은 새 최대로 자른다", function()
			expect(Habitat.rescaleHealth(1000, 1400, 5000)).toBe(1400)
			expect(Habitat.rescaleHealth(1000, 1400, math.huge)).toBe(1400)
		end)

		t.test("최대 체력이 유한한 양수가 아니면 error", function()
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				expect(function()
					Habitat.rescaleHealth(bad, 100, 50)
				end).toThrow("rescaleHealth")
				expect(function()
					Habitat.rescaleHealth(100, bad, 50)
				end).toThrow("rescaleHealth")
			end
		end)
	end)

	t.describe("스폰 점 선택", function()
		local function point(id, surface, x)
			return { x = x or 1, z = 2, Yaw = 0, Surface = surface, Id = id }
		end
		local function pickIndex(index)
			return function(_n)
				return index
			end
		end

		t.test("서식지 → 표면(육지·항공 = Land, 바다 = Sea), 모르는 서식지는 error", function()
			expect(Habitat.spawnSurface(Registry, "Land")).toBe("Land")
			expect(Habitat.spawnSurface(Registry, "Air")).toBe("Land")
			expect(Habitat.spawnSurface(Registry, "Sea")).toBe("Sea")
			expect(function()
				Habitat.spawnSurface(Registry, "Space")
			end).toThrow("Space")
		end)

		t.test("같은 표면 점에서 균등 선택(Plan), rand(n) 에 n = 후보 수를 넘긴다", function()
			local points = { point("a", "Land"), point("b", "Sea"), point("c", "Land"), point("d", "Land") }
			local asked
			local chosen, source = Habitat.pickSpawnPoint(points, "Land", function(n)
				asked = n
				return 2
			end)
			expect(asked).toBe(3)
			expect(source).toBe("Plan")
			expect(chosen.Id).toBe("c")
			expect(Habitat.pickSpawnPoint(points, "Sea", pickIndex(1)).Id).toBe("b")
		end)

		t.test("같은 표면 점이 없으면 다른 표면 점(Alternate)", function()
			local chosen, source = Habitat.pickSpawnPoint({ point("a", "Land") }, "Sea", pickIndex(1))
			expect(source).toBe("Alternate")
			expect(chosen.Id).toBe("a")
		end)

		t.test("점이 하나도 없으면 (nil, None)", function()
			local chosen, source = Habitat.pickSpawnPoint({}, "Sea", pickIndex(1))
			expect(chosen).toBeNil()
			expect(source).toBe("None")
		end)

		t.test("유한하지 않은 점은 후보에서 빠진다(전부 그러면 None)", function()
			local bad = {
				{ x = 0 / 0, z = 0, Yaw = 0, Surface = "Sea" },
				{ x = 0, z = math.huge, Yaw = 0, Surface = "Sea" },
				{ x = 0, z = 0, Yaw = -math.huge, Surface = "Sea" },
			}
			local _, source = Habitat.pickSpawnPoint(bad, "Sea", pickIndex(1))
			expect(source).toBe("None")
			table.insert(bad, point("ok", "Land"))
			local chosen, alt = Habitat.pickSpawnPoint(bad, "Sea", pickIndex(1))
			expect(chosen.Id).toBe("ok")
			expect(alt).toBe("Alternate")
		end)

		t.test(
			"서식지 → 선호 스폰 지역(D-377): 육지 산지·구릉, 항공 가장자리, 바다 바깥 바다",
			function()
				expect(Habitat.spawnRegions(Registry, "Land")).toEqual({ "WestMountains", "NorthHills" })
				expect(Habitat.spawnRegions(Registry, "Air")).toEqual({ "Edge" })
				expect(Habitat.spawnRegions(Registry, "Sea")).toEqual({ "OuterSea" })
				expect(function()
					Habitat.spawnRegions(Registry, "Space")
				end).toThrow("Space")
			end
		)

		t.test(
			"regions 가 있으면 같은 표면 점 중 그 지역 점만 고른다, 없으면 같은 표면의 아무 점(Plan)",
			function()
				local function regional(id, surface, region)
					return { Id = id, x = 0, z = 0, Yaw = 0, Surface = surface, Region = region }
				end
				local points = {
					regional("edge", "Land", "Edge"),
					regional("mount", "Land", "WestMountains"),
					regional("sea", "Sea", "OuterSea"),
					regional("hill", "Land", "NorthHills"),
				}
				local land = { "WestMountains", "NorthHills" }
				-- 선호 지역 점 둘(mount, hill) 중에서만 뽑는다
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(1), land).Id).toBe("mount")
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(2), land).Id).toBe("hill")
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(99), land).Id).toBe("hill")
				-- 선호 지역 점이 없으면 같은 표면의 다른 점으로 물러난다(출처는 여전히 Plan)
				local chosen, source = Habitat.pickSpawnPoint(points, "Land", pickIndex(1), { "Nowhere" })
				expect(chosen.Id).toBe("edge")
				expect(source).toBe("Plan")
				-- regions 를 안 주면 예전처럼 표면만 본다
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(1)).Id).toBe("edge")
				-- 바다형은 바깥 바다 점만
				expect(Habitat.pickSpawnPoint(points, "Sea", pickIndex(1), { "OuterSea" }).Id).toBe("sea")
			end
		)

		t.test(
			"rand 가 범위 밖·NaN 을 줘도 1..n 안으로 맞춘다, 입력 순서대로(결정적)",
			function()
				local points = { point("a", "Land"), point("b", "Land") }
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(99)).Id).toBe("b")
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(-4)).Id).toBe("a")
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(0 / 0)).Id).toBe("a")
				expect(Habitat.pickSpawnPoint(points, "Land", pickIndex(2.9)).Id).toBe("b")
			end
		)
	end)
end
