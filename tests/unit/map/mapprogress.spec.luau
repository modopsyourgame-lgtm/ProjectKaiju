--!nonstrict
-- 3b단계 build-logic: MapProgress(단계 가중 진행률·게시 간격). 계약: docs/stages/stage-3b.md §3.4, 설정 Config.MapBuild.Progress.
-- 사양: "맵 생성 중… n%" — 진행률은 0~1 로 단조 증가하고, 4단계가 모두 끝나면 정확히 1, 게시는 간격마다만(완료는 반드시 한 번).
return function(t)
	local MapProgress = t.load("shared/Logic/MapProgress")
	local MapBuild = t.load("shared/Config/MapBuild")
	local expect = t.expect

	local WEIGHTS = MapBuild.Progress.Weights
	local INTERVAL = MapBuild.Run.ProgressPublishInterval

	local function newTracker()
		return MapProgress.new(WEIGHTS)
	end

	t.describe("가중치 검증", function()
		t.test("단계 순서는 Plan, Terrain, Instances, Finish 이고 설정 가중치와 키가 같다", function()
			expect(MapProgress.Phases).toEqual({ "Plan", "Terrain", "Instances", "Finish" })
			for _, phase in MapProgress.Phases do
				expect(type(WEIGHTS[phase])).toBe("number")
			end
		end)

		t.test("가중치 합계가 1 이 아니면 error(메시지에 Config.MapBuild.Progress.Weights)", function()
			expect(function()
				MapProgress.new({ Plan = 0.5, Terrain = 0.5, Instances = 0.5, Finish = 0 })
			end).toThrow("Config.MapBuild.Progress.Weights")
		end)

		t.test("키가 빠지거나 음수·NaN 이면 error", function()
			expect(function()
				MapProgress.new({ Plan = 0.5, Terrain = 0.5, Instances = 0 })
			end).toThrow("Finish")
			expect(function()
				MapProgress.new({ Plan = 1.5, Terrain = -0.5, Instances = 0, Finish = 0 })
			end).toThrow("Terrain")
			expect(function()
				MapProgress.new({ Plan = 0 / 0, Terrain = 0.5, Instances = 0.5, Finish = 0 })
			end).toThrow("Plan")
		end)

		t.test("합계 오차 1e-6 이내는 허용한다", function()
			MapProgress.new({ Plan = 0.2, Terrain = 0.45, Instances = 0.3, Finish = 0.05 + 5e-7 })
		end)

		t.test("가중치 표를 복사해 둔다(원본을 바꿔도 트래커는 그대로)", function()
			local weights = { Plan = 0.25, Terrain = 0.25, Instances = 0.25, Finish = 0.25 }
			local tracker = MapProgress.new(weights)
			weights.Plan = 99
			expect(tracker.Weights.Plan).toBe(0.25)
		end)
	end)

	t.describe("전체 진행률", function()
		t.test("처음은 0 이다", function()
			expect(MapProgress.value(newTracker())).toBe(0)
		end)

		t.test("단계 안 진행은 done/total 비율에 가중치를 곱한 만큼 전체에 더해진다", function()
			local tracker = newTracker()
			MapProgress.set(tracker, "Terrain", 1, 4)
			expect(MapProgress.value(tracker)).toBeNear(WEIGHTS.Terrain * 0.25, 1e-9)
			MapProgress.finish(tracker, "Plan")
			expect(MapProgress.value(tracker)).toBeNear(WEIGHTS.Plan + WEIGHTS.Terrain * 0.25, 1e-9)
		end)

		t.test("4개 단계가 모두 끝나면 정확히 1 이다(부동소수점 합이 아니라)", function()
			local tracker = newTracker()
			for _, phase in MapProgress.Phases do
				MapProgress.finish(tracker, phase)
			end
			expect(MapProgress.value(tracker)).toBe(1)
		end)

		t.test("한 단계라도 남았으면 1 미만이다(가중치 0 단계가 있어도)", function()
			local tracker = MapProgress.new({ Plan = 0.5, Terrain = 0.25, Instances = 0.25, Finish = 0 })
			MapProgress.finish(tracker, "Plan")
			MapProgress.finish(tracker, "Terrain")
			MapProgress.finish(tracker, "Instances")
			expect(MapProgress.value(tracker)).toBeLessThan(1)
			MapProgress.finish(tracker, "Finish")
			expect(MapProgress.value(tracker)).toBe(1)
		end)

		t.test("진행률은 항상 0~1 이고 단조 증가한다(무작위에 가까운 입력 열)", function()
			local tracker = newTracker()
			local previous = 0
			local inputs = {
				{ "Plan", 5, 10 },
				{ "Plan", 2, 10 },
				{ "Terrain", 9, 3 },
				{ "Terrain", -4, 3 },
				{ "Instances", 1, 0 },
				{ "Plan", 10, 10 },
			}
			for _, input in inputs do
				MapProgress.set(tracker, input[1], input[2], input[3])
				local value = MapProgress.value(tracker)
				expect(value).toBeGreaterThanOrEqual(previous)
				expect(value).toBeGreaterThanOrEqual(0)
				expect(value).toBeLessThanOrEqual(1)
				previous = value
			end
		end)

		t.test("같은 단계에서 done 이 줄어도 비율은 줄지 않는다", function()
			local tracker = newTracker()
			MapProgress.set(tracker, "Instances", 8, 10)
			local high = MapProgress.value(tracker)
			MapProgress.set(tracker, "Instances", 3, 10)
			expect(tracker.Fractions.Instances).toBe(0.8)
			expect(MapProgress.value(tracker)).toBe(high)
		end)

		t.test("비율은 0~1 로 자른다(done > total, done < 0, NaN)", function()
			local tracker = newTracker()
			MapProgress.set(tracker, "Plan", 50, 10)
			expect(tracker.Fractions.Plan).toBe(1)
			MapProgress.set(tracker, "Terrain", -5, 10)
			expect(tracker.Fractions.Terrain).toBe(0)
			MapProgress.set(tracker, "Terrain", 0 / 0, 10)
			expect(tracker.Fractions.Terrain).toBe(0)
		end)

		t.test("total 이 0 이하이면 그 단계를 끝난 것(1)으로 본다", function()
			local tracker = newTracker()
			MapProgress.set(tracker, "Terrain", 0, 0)
			expect(tracker.Fractions.Terrain).toBe(1)
			MapProgress.set(tracker, "Instances", 0, -3)
			expect(tracker.Fractions.Instances).toBe(1)
		end)

		t.test("모르는 단계는 error", function()
			local tracker = newTracker()
			expect(function()
				MapProgress.set(tracker, "Nope", 1, 2)
			end).toThrow("Nope")
			expect(function()
				MapProgress.finish(tracker, "Nope")
			end).toThrow("Nope")
		end)
	end)

	t.describe("게시 간격", function()
		t.test("아직 게시한 적 없으면 첫 호출은 true 다(값이 0 이어도)", function()
			expect(MapProgress.shouldPublish(newTracker(), 0, INTERVAL)).toBe(true)
		end)

		t.test("값이 안 바뀌었으면 간격이 지나도 false 다", function()
			local tracker = newTracker()
			MapProgress.markPublished(tracker, 0)
			expect(MapProgress.shouldPublish(tracker, INTERVAL * 100, INTERVAL)).toBe(false)
		end)

		t.test("값이 바뀌었어도 간격 전이면 false, 간격에 닿으면(>=) true", function()
			local tracker = newTracker()
			MapProgress.markPublished(tracker, 10)
			MapProgress.set(tracker, "Plan", 1, 2)
			expect(MapProgress.shouldPublish(tracker, 10 + INTERVAL - 0.01, INTERVAL)).toBe(false)
			expect(MapProgress.shouldPublish(tracker, 10 + INTERVAL, INTERVAL)).toBe(true)
		end)

		t.test("markPublished 는 마지막 게시 값·시각을 기록하고 간격을 다시 센다", function()
			local tracker = newTracker()
			MapProgress.set(tracker, "Plan", 1, 2)
			MapProgress.markPublished(tracker, 5)
			expect(tracker.LastPublished).toBe(MapProgress.value(tracker))
			expect(tracker.LastPublishedAt).toBe(5)
			MapProgress.set(tracker, "Plan", 2, 2)
			expect(MapProgress.shouldPublish(tracker, 5 + INTERVAL / 2, INTERVAL)).toBe(false)
		end)

		t.test("완료(1)는 간격과 무관하게 한 번 반드시 게시한다", function()
			local tracker = newTracker()
			MapProgress.markPublished(tracker, 100)
			for _, phase in MapProgress.Phases do
				MapProgress.finish(tracker, phase)
			end
			expect(MapProgress.shouldPublish(tracker, 100, INTERVAL)).toBe(true) -- 같은 시각이어도
			MapProgress.markPublished(tracker, 100)
			expect(tracker.LastPublished).toBe(1)
			expect(MapProgress.shouldPublish(tracker, 1000, INTERVAL)).toBe(false) -- 이미 1 을 게시했다
		end)

		t.test("게시 시퀀스: 0.1 초마다 진행해도 간격(0.5)마다만 게시된다", function()
			local tracker = newTracker()
			local published = 0
			for i = 0, 20 do
				local now = i * 0.1
				MapProgress.set(tracker, "Terrain", i, 20)
				if MapProgress.shouldPublish(tracker, now, INTERVAL) then
					published += 1
					MapProgress.markPublished(tracker, now)
				end
			end
			expect(published).toBeGreaterThanOrEqual(2)
			expect(published).toBeLessThanOrEqual(6) -- 첫 게시 + 약 2 초 / 0.5
		end)
	end)
end
