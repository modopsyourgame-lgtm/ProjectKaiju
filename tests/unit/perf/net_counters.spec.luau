--!nonstrict
-- 13단계 Net.getCallCounts 스펙(진짜 Net 소스 + 가짜 리모트, D-020). 계약: docs/stages/stage-12-13.md §6.
-- 계약 문장: "Net.getCallCounts() → { [리모트이름]: { Calls, Limited, Invalid } }(서버 전용, 호출 수·레이트 리밋으로 버려진 수·검증 실패로 버려진 수.
--   증가는 onServerEvent/onServerInvoke 안에서 표 필드 +1 뿐. 읽으면 복사본)" · "증가는 Config.Debug.Perf.ServerLog 와 무관하게 항상 한다" ·
--   "limitExempt 호출은 제한을 받지 않는다(기존 규칙 불변)".
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect

	local function newWorld()
		local world = ServiceWorld.new({
			services = {},
			config = {
				Net = function(section)
					section.RateLimitOverrides["Count.Limited"] = { PerSecond = 1, Burst = 2 } -- 시험용 낮은 한도
				end,
			},
		})
		return world, world.load("Shared/Net")
	end

	local function fire(world, name, player, ...)
		world.remote(name).OnServerEvent:Fire(player, ...)
	end

	t.describe("이벤트 카운터", function()
		t.test(
			"호출마다 Calls 가 1 늘고 Limited·Invalid 는 0 이다(Debug.Perf 와 무관하게 센다)",
			function()
				local world, Net = newWorld()
				local handled = 0
				Net.onServerEvent("Count.Plain", function()
					handled += 1
				end)
				local player = world.addPlayer("A")
				for _ = 1, 5 do
					fire(world, "Count.Plain", player)
				end
				expect(handled).toBe(5)
				expect(Net.getCallCounts()["Count.Plain"]).toEqual({ Calls = 5, Limited = 0, Invalid = 0 })
			end
		)

		t.test(
			"레이트 리밋으로 버려진 호출은 Calls 와 Limited 에 함께 센다(핸들러는 안 불린다)",
			function()
				local world, Net = newWorld()
				local handled = 0
				Net.onServerEvent("Count.Limited", function()
					handled += 1
				end)
				local player = world.addPlayer("A")
				for _ = 1, 5 do
					fire(world, "Count.Limited", player) -- Burst 2 → 처음 2번만 통과
				end
				expect(handled).toBe(2)
				expect(Net.getCallCounts()["Count.Limited"]).toEqual({ Calls = 5, Limited = 3, Invalid = 0 })
			end
		)

		t.test("검증 실패로 버려진 호출은 Invalid 에 센다", function()
			local world, Net = newWorld()
			local handled = 0
			Net.onServerEvent("Count.Invalid", function()
				handled += 1
			end, function(value)
				return type(value) == "number"
			end)
			local player = world.addPlayer("A")
			fire(world, "Count.Invalid", player, 1)
			fire(world, "Count.Invalid", player, "나쁨")
			fire(world, "Count.Invalid", player, nil)
			expect(handled).toBe(1)
			expect(Net.getCallCounts()["Count.Invalid"]).toEqual({ Calls = 3, Limited = 0, Invalid = 2 })
		end)

		t.test("limitExempt 호출은 제한에 걸리지 않으므로 Limited 에 세지 않는다", function()
			local world, Net = newWorld()
			Net.onServerEvent("Count.Limited", function() end, nil, function()
				return true
			end)
			local player = world.addPlayer("A")
			for _ = 1, 6 do
				fire(world, "Count.Limited", player)
			end
			expect(Net.getCallCounts()["Count.Limited"]).toEqual({ Calls = 6, Limited = 0, Invalid = 0 })
		end)

		t.test("핸들러가 오류를 던져도 Calls 는 센다", function()
			local world, Net = newWorld()
			Net.onServerEvent("Count.Plain", function()
				error("일부러")
			end)
			local player = world.addPlayer("A")
			fire(world, "Count.Plain", player)
			expect(Net.getCallCounts()["Count.Plain"].Calls).toBe(1)
		end)
	end)

	t.describe("함수 카운터", function()
		t.test("onServerInvoke: Calls 와 Limited(제한으로 nil 을 돌려준 수)", function()
			local world, Net = newWorld()
			Net.onServerInvoke("Count.Limited", function()
				return "ok"
			end)
			local player = world.addPlayer("A")
			local results = {}
			for _ = 1, 4 do
				table.insert(results, world.invoke(player, "Count.Limited") or "nil")
			end
			expect(results).toEqual({ "ok", "ok", "nil", "nil" })
			expect(Net.getCallCounts()["Count.Limited"]).toEqual({ Calls = 4, Limited = 2, Invalid = 0 })
		end)
	end)

	t.describe("getCallCounts", function()
		t.test(
			"등록한 리모트는 호출이 없어도 0 으로 나타나고, 등록하지 않은 이름은 없다",
			function()
				local _, Net = newWorld()
				Net.onServerEvent("Count.Plain", function() end)
				local counts = Net.getCallCounts()
				expect(counts["Count.Plain"]).toEqual({ Calls = 0, Limited = 0, Invalid = 0 })
				expect(counts["Count.Missing"]).toBeNil()
			end
		)

		t.test("읽으면 복사본이다: 돌려받은 표를 고쳐도 원본 카운터는 그대로", function()
			local world, Net = newWorld()
			Net.onServerEvent("Count.Plain", function() end)
			local player = world.addPlayer("A")
			fire(world, "Count.Plain", player)
			local copy = Net.getCallCounts()
			copy["Count.Plain"].Calls = 999
			copy["Count.Other"] = { Calls = 1, Limited = 0, Invalid = 0 }
			expect(Net.getCallCounts()["Count.Plain"].Calls).toBe(1)
			expect(Net.getCallCounts()["Count.Other"]).toBeNil()
		end)

		t.test("같은 이름을 다시 등록해도 카운터가 이어진다(리셋되지 않는다)", function()
			local world, Net = newWorld()
			Net.onServerEvent("Count.Plain", function() end)
			local player = world.addPlayer("A")
			fire(world, "Count.Plain", player)
			Net.onServerEvent("Count.Plain", function() end)
			fire(world, "Count.Plain", player)
			expect(Net.getCallCounts()["Count.Plain"].Calls).toBeGreaterThan(1)
		end)
	end)
end
