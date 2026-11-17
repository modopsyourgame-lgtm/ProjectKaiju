--!nonstrict
-- D-374 좌석·충돌 상자 정합 검사(Logic/VehicleSeatAudit + 실제 탈것 자료). 서버 탑승 검사는 좌석이 아니라 충돌 표면까지의 거리를 재므로(Config.Vehicle.Board.MaxDistance),
-- 좌석이 충돌 상자에서 멀리 떠 있으면(B-52·Tu-95 는 약 20 studs) 탑승이 거부된다. 외형 경계 상자가 기준이다.
-- 사양 문장 → 시험: 모든 탈것의 좌석은 충돌 상자 안이거나 표면 1 stud 이내 · 충돌 상자는 외형 경계를 축마다 90% 이상 덮고 중심이 10% 이상 어긋나지 않는다 ·
--   어긋난 채 두는 탈것(Audit.Pending)은 이유와 함께 목록에 있고 목록에 없는 탈것은 모두 통과 · 고쳐진 탈것이 목록에 남아 있으면 지우라고 실패 · 상자 수는 상한 이하.
local ServiceWorld = require("../../support/ServiceWorld")
local Collect = require("../../support/VehicleAuditData")

return function(t)
	local expect = t.expect
	local Audit = t.load("shared/Logic/VehicleSeatAudit")
	local config = t.load("shared/Config/EquipmentCollision")
	local limits = config.Audit

	local function vehicle(boxes, seats, visual)
		return {
			Id = "T",
			Size = { 10, 10, 10 },
			Visual = visual,
			Boxes = boxes,
			Seats = seats or { { Name = "SeatDriver", Offset = { 0, 0, 0 } } },
		}
	end
	local WHOLE = { Lo = { -5, -5, -5 }, Hi = { 5, 5, 5 } }

	t.describe("측정 규칙(순수)", function()
		t.test("좌석이 상자 안이면 거리 0, 밖이면 표면까지 유클리드 거리", function()
			expect(Audit.pointToBox({ 0, 0, 0 }, WHOLE)).toBe(0)
			expect(Audit.pointToBox({ 8, 0, 0 }, WHOLE)).toBe(3)
			expect(Audit.pointToBox({ 8, 9, 0 }, WHOLE)).toBeNear(5, 1e-12)
			expect(Audit.pointToBoxes({ 0, 8, 0 }, { WHOLE, { Lo = { -1, 5, -1 }, Hi = { 1, 6, 1 } } })).toBe(2)
			expect(Audit.pointToBoxes({ 0, 0, 0 }, {})).toBe(math.huge)
		end)

		t.test("가장 먼 좌석이 최악 좌석이고, 한도 1 stud 를 넘으면 어긋남이다", function()
			local near = Audit.measure(vehicle({ WHOLE }, { { Name = "A", Offset = { 0, 5.5, 0 } } }), limits)
			expect(near.SeatDistance).toBe(0.5)
			expect(near.Ok).toBe(true)
			local far = Audit.measure(
				vehicle({ WHOLE }, { { Name = "A", Offset = { 0, 0, 0 } }, { Name = "B", Offset = { 0, 7, 0 } } }),
				limits
			)
			expect(far.WorstSeat).toBe("B")
			expect(far.SeatDistance).toBe(2)
			expect(far.Ok).toBe(false)
			expect(string.find(far.Problems[1], "B", 1, true) ~= nil).toBe(true)
		end)

		t.test("충돌 상자가 외형 경계를 덮는 비율과 중심 어긋남을 축별로 잰다", function()
			local half = Audit.measure(vehicle({ { Lo = { -5, -5, -5 }, Hi = { 0, 5, 5 } } }), limits)
			expect(half.Coverage[1]).toBeNear(0.5, 1e-12)
			expect(half.Offset[1]).toBeNear(-0.25, 1e-12)
			expect(half.Coverage[2]).toBeNear(1, 1e-12)
			expect(half.Ok).toBe(false)
			-- 외형 밖으로 튀어나온 부분은 덮임으로 세지 않는다
			local over = Audit.measure(vehicle({ { Lo = { -9, -5, -5 }, Hi = { 5, 5, 5 } } }), limits)
			expect(over.Coverage[1]).toBe(1)
			expect(over.Extent[1]).toBeNear(1.4, 1e-12)
			expect(over.Ok).toBe(false) -- 중심이 -20% 어긋났다
			-- 외형 경계 상자를 따로 주면(바닥 맞춤 등) 그 상자가 기준이다
			local box = { Lo = { -5, 0, -5 }, Hi = { 5, 4, 5 } }
			local lifted = Audit.measure(vehicle({ box }, nil, box), limits)
			expect(lifted.Coverage).toEqual({ 1, 1, 1 })
			expect(lifted.Offset).toEqual({ 0, 0, 0 })
		end)

		t.test(
			"경계값은 부동소수점 오차로 어긋남이 되지 않고, 상자가 없으면 어긋남이다",
			function()
				local edge = Audit.measure(vehicle({ { Lo = { -4.5, -5, -5 }, Hi = { 4.5, 5, 5 } } }), limits)
				expect(edge.Ok).toBe(true) -- 정확히 90%
				local none = Audit.measure(vehicle({}), limits)
				expect(none.Ok).toBe(false)
				expect(none.SeatDistance).toBe(math.huge)
			end
		)

		t.test("기준 설정이 없으면 오류", function()
			expect(function()
				Audit.measure(vehicle({ WHOLE }), { SeatMaxDistance = 1 })
			end).toThrow("MinAxisCoverage")
		end)
	end)

	t.describe("모든 탈것(지상·항공·헬기·함선)", function()
		-- 시험 세계는 기본으로 실물 제원을 끄므로, 게임과 같은 최종 크기를 쓰려고 설정을 그대로 둔다
		local world =
			ServiceWorld.new({ services = {}, vehicle = true, config = { EquipmentDimensions = function() end } })
		local vehicles = Collect.vehicles(world)
		local ids = {}
		for _, item in vehicles do
			ids[item.Id] = true
		end

		t.test("탈것 자료를 모두 모았다(기본 차량과 장비)", function()
			expect(#vehicles >= 100).toBe(true)
			for _, item in vehicles do
				expect(#item.Seats >= 1).toBe(true)
				expect(#item.Boxes >= 1).toBe(true)
			end
		end)

		t.test("어긋난 채 두는 탈것(Pending)은 실제 탈것이고 이유가 적혀 있다", function()
			for id, reason in limits.Pending do
				expect(ids[id]).toBe(true)
				expect(type(reason) == "string" and #reason > 10).toBe(true)
			end
		end)

		t.test(
			"Pending 이 아닌 모든 탈것은 좌석이 충돌 표면 1 stud 이내이고 충돌 상자가 외형 경계를 90% 이상 덮는다",
			function()
				local failures = {}
				for _, item in vehicles do
					local result = Audit.measure(item, limits)
					if not result.Ok and limits.Pending[item.Id] == nil then
						table.insert(failures, item.Id .. ": " .. table.concat(result.Problems, "; "))
					end
				end
				expect(table.concat(failures, "\n")).toBe("")
			end
		)

		t.test(
			"Pending 에 있는 탈것이 고쳐졌으면 목록에서 지운다(오래된 항목 방지)",
			function()
				for _, item in vehicles do
					if limits.Pending[item.Id] ~= nil then
						expect(Audit.measure(item, limits).Ok).toBe(false)
					end
				end
			end
		)

		t.test("충돌 근사 상자 수는 상한 이하다(차량 파트 예산)", function()
			for _, item in vehicles do
				if item.SourceModel then
					expect(#item.SourceModel.Boxes <= config.MaxBoxes).toBe(true)
				end
			end
		end)

		t.test(
			"서버 탑승 거리 한도에 가까운 좌석은 Pending 에만 있다(B-52·Tu-95 처럼 탑승이 거부되는 일 방지)",
			function()
				local boardLimit = t.load("shared/Config/Vehicle").Board.MaxDistance
				for _, item in vehicles do
					local worst = Audit.measure(item, limits).SeatDistance
					if worst > boardLimit - 4 and limits.Pending[item.Id] == nil then
						error(item.Id .. " 좌석이 충돌 표면에서 " .. worst .. " studs")
					end
				end
			end
		)
	end)
end
