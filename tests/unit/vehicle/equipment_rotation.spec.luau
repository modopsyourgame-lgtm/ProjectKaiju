--!nonstrict
return function(t)
	local r = t.load("shared/Logic/EquipmentRotation")

	t.test("세 축 크기 계산은 실제 회전된 모서리 경계와 같다", function()
		local e = t.load("shared/Logic/Equipment")
		for _, yaw in { 0, 5, 45, 90, 359 } do
			for _, roll in { 0, 5, 90, 180 } do
				for _, pitch in { 0, 5, 90, 270 } do
					local size = e.orientedSize({ 2, 4, 20 }, yaw, roll, pitch)
					local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
					for _, x in { -1, 1 } do
						for _, y in { -2, 2 } do
							for _, z in { -10, 10 } do
								local p = r.point({ x, y, z }, yaw, roll, pitch)
								for axis = 1, 3 do
									lo[axis] = math.min(lo[axis], p[axis])
									hi[axis] = math.max(hi[axis], p[axis])
								end
							end
						end
					end
					for axis = 1, 3 do
						t.expect(size[axis]).toBeNear(hi[axis] - lo[axis], 1e-8)
					end
				end
			end
		end
	end)

	t.test("미세 회전은 5도·1도 증감과 정수 순환을 지원한다", function()
		t.expect(r.advance(0, -5)).toBe(355)
		t.expect(r.advance(359, 1)).toBe(0)
		t.expect(r.advance(90, -1)).toBe(89)
	end)
	t.test("대각선 긴 축과 정사각형의 불확실성을 구별한다", function()
		local angle, confidence = r.horizontalAxis({ { -2, 0, -2 }, { 2, 0, 2 } })
		assert(math.abs(angle + 45) < 1e-8 and confidence > 0.99, "diagonal principal axis")
		local square = r.horizontalAxis({ { -1, 0, -1 }, { -1, 0, 1 }, { 1, 0, -1 }, { 1, 0, 1 } })
		t.expect(square).toBeNil()
		local correction = r.horizontalAxis({ { 0, 0, -3 }, { 0, 0, 3 } })
		assert(math.abs(correction) < 1e-8, "already longitudinal")
	end)
	local function near(a, b)
		for i = 1, 3 do
			assert(math.abs(a[i] - b[i]) < 1e-8, "axis " .. i)
		end
	end
	t.test("롤은 앞뒤 Z 축, 피치는 좌우 X 축으로 회전한다", function()
		near(r.point({ 0, 1, 0 }, 0, 90, 0), { -1, 0, 0 })
		near(r.point({ 0, 1, 0 }, 0, 0, 90), { 0, 0, 1 })
		near(r.point({ 0, 0, -1 }, 90, 0, 0), { -1, 0, 0 })
	end)
	t.test("세 축 조합과 네 번 회전은 고정 순서로 재현된다", function()
		near(r.point({ 1, 2, 3 }, 90, 90, 90), { 1, -3, 2 })
		near(r.point({ 1, 2, 3 }, 360, 360, 360), { 1, 2, 3 })
	end)
	t.test("비대칭 외형도 회전과 배율 뒤 최저점이 차체 바닥에 닿는다", function()
		local corners = {}
		for _, x in { -2, 4 } do
			for _, y in { -1, 3 } do
				for _, z in { -5, 2 } do
					table.insert(corners, { x, y, z })
				end
			end
		end
		for _, yaw in { 0, 90, 180, 270 } do
			for _, roll in { 0, 90, 180, 270 } do
				for _, pitch in { 0, 90, 180, 270 } do
					local lift = r.floorOffset(corners, yaw, roll, pitch, 2, -3)
					local lowest = math.huge
					for _, c in corners do
						lowest = math.min(lowest, r.point(c, yaw, roll, pitch)[2] * 2 + lift)
					end
					assert(math.abs(lowest + 3) < 1e-8, "floor mismatch")
				end
			end
		end
	end)
end
