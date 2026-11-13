--!nonstrict
return function(t)
	local rules = t.load("shared/Logic/Equipment")
	local dimensions = t.load("shared/Config/EquipmentDimensions")
	local roster = t.load("shared/Data/EquipmentRoster")
	t.test("미세 회전 크기는 0도와 90도 경계에서도 연속적이다", function()
		local source = { Size = { 2, 4, 20 }, Center = { 0, 0, 0 }, Scale = { 1, 1, 1 } }
		for _, angle in { 0, 90, 180, 270, 360 } do
			local center = rules.scaleHull(source, source.Size, 30, { Yaw = angle })
			for _, delta in { -0.001, 0.001 } do
				local nearby = rules.scaleHull(source, source.Size, 30, { Yaw = angle + delta })
				for axis = 1, 3 do
					t.expect(math.abs(nearby.Size[axis] / center.Size[axis] - 1) < 0.001).toBe(true)
				end
			end
		end
		local one = rules.scaleHull(source, source.Size, 30, { Yaw = 1 })
		t.expect(one.Size[2] < 6.1).toBe(true)
		t.expect(one.Size[3]).toBeNear(30)
		local diagonal = rules.orientedSize(source.Size, 45)
		t.expect(diagonal[3]).toBeNear(22 / math.sqrt(2))
	end)
	t.test("장비 길이와 캐릭터 키의 비율은 실제 비율의 5% 이내다", function()
		for _, entry in roster do
			local real = dimensions.Length[entry.Id]
			if type(real) == "number" then
				local expected = real
					/ dimensions.ReferenceHeightMeters
					* (entry.Group == "Ship" and dimensions.ShipScale or 1)
				local actual = rules.lengthStuds(dimensions, entry) / dimensions.ReferenceHeightStuds
				t.expect(math.abs(actual / expected - 1) <= 0.05).toBe(true)
			end
		end
	end)
	t.test("기준 캐릭터 키를 바꾸면 차체와 부속 위치도 같은 비율로 바뀐다", function()
		local entry = roster[1]
		local cfg = table.clone(dimensions)
		cfg.ReferenceHeightStuds *= 0.8
		local hull = {
			Size = { 2, 4, 10 },
			Center = { 0, 0, 0 },
			Scale = { 1, 1, 1 },
			Seats = { Driver = { 0, 2, 3 } },
			Windows = { { Offset = { 1, 2, 3 }, Size = { 0.1, 2, 3 } } },
		}
		local a = rules.scaleHull(hull, hull.Size, rules.lengthStuds(dimensions, entry))
		local b = rules.scaleHull(hull, hull.Size, rules.lengthStuds(cfg, entry))
		for axis = 1, 3 do
			t.expect(b.Size[axis]).toBeNear(a.Size[axis] * 0.8)
			t.expect(b.Seats.Driver[axis]).toBeNear(a.Seats.Driver[axis] * 0.8)
			t.expect(b.Windows[1].Offset[axis]).toBeNear(a.Windows[1].Offset[axis] * 0.8)
			t.expect(rules.hullPoint(b, { 1, 2, 3 })[axis]).toBeNear(rules.hullPoint(a, { 1, 2, 3 })[axis] * 0.8)
		end
	end)
end
