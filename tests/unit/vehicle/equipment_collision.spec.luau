--!nonstrict
return function(t)
	local rules = t.load("shared/Logic/EquipmentCollision")
	local config = t.load("shared/Config/EquipmentCollision")
	local models = t.load("shared/Config/EquipmentCollisionModels")
	t.test("장비 근사 상자는 상한 이하이며 각 축의 외형 경계와 10% 이내다", function()
		for id, source in models do
			assert(#source.Boxes > 0 and #source.Boxes <= config.MaxBoxes, id)
			local bounds = rules.bounds(source.Boxes)
			for axis = 1, 3 do
				assert(
					math.abs((bounds.Hi[axis] - bounds.Lo[axis]) / source.SourceSize[axis] - 1)
						<= config.MaxAxisError + 1e-5,
					id .. " axis " .. axis
				)
			end
		end
	end)
	t.test("떨어진 큰 부품 사이의 빈 공간을 하나의 차체로 막지 않는다", function()
		local items = { { Lo = { -5, 0, -1 }, Hi = { -3, 4, 1 } }, { Lo = { 3, 0, -1 }, Hi = { 5, 4, 1 } } }
		local boxes = rules.partition(items, config)
		t.expect(#boxes).toBe(2)
		for _, box in boxes do
			t.expect(box.Lo[1] > 0 or box.Hi[1] < 0).toBe(true)
		end
	end)
	t.test("UH-1H 로터 아래의 옆 빈 공간은 충돌 상자에서 제외된다", function()
		local boxes = models.Eq_Helicopter_05.Boxes
		local bounds = rules.bounds(boxes)
		local point = { bounds.Hi[1] * 0.95, bounds.Lo[2] + (bounds.Hi[2] - bounds.Lo[2]) * 0.35, 0 }
		local inside = false
		for _, box in boxes do
			local hit = true
			for axis = 1, 3 do
				hit = hit and point[axis] >= box.Lo[axis] and point[axis] <= box.Hi[axis]
			end
			inside = inside or hit
		end
		t.expect(inside).toBe(false)
	end)
	t.test("회전·배율 보정을 충돌과 창문 표면에도 적용한다", function()
		local box = { Lo = { -1, -2, -3 }, Hi = { 1, 2, 3 } }
		local result = rules.transform(box, 90, 2)
		t.expect(result.Hi[1]).toBeNear(6)
		t.expect(result.Hi[3]).toBeNear(2)
		local point = rules.nearestFace({ result }, { 0, 0, -3 }, 3)
		t.expect(point[1]).toBeNear(0)
		t.expect(point[2]).toBeNear(0)
		t.expect(point[3]).toBeNear(-2)
	end)
end
