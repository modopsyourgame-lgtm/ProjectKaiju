--!nonstrict
return function(t)
	local cfg = t.load("shared/Config/EquipmentOrientation")
	local orientation = t.load("shared/Logic/EquipmentOrientation")
	local function box(x0, x1, z0, z1, y0, y1, clue)
		local result = { Lo = { x0, y0, z0 }, Hi = { x1, y1, z1 } }
		if clue then
			result[clue] = true
		end
		return result
	end
	t.test("전차의 포신, 함선의 좁은 뱃머리, 트럭의 유리 방향을 쓴다", function()
		local hull = box(-2, 2, -4, 4, 0, 2)
		local barrel = box(-0.15, 0.15, 1, 10, 2, 3, "Barrel")
		t.expect(orientation.infer("Tank", { hull, barrel }, cfg)).toBe(180)
		local ship = { box(-3, 3, -3, 10, 0, 2), box(-1, 1, -10, -3, 0, 2) }
		t.expect(orientation.infer("Ship", ship, cfg)).toBe(0)
		local truck = { box(-10, 10, -3, 3, 0, 2), box(5, 7, -1, 1, 2, 3, "Glass") }
		truck[2].Driver = true
		t.expect(orientation.infer("Launcher", truck, cfg)).toBe(90)
	end)
	t.test("뒤 유리나 투명 장식 하나만으로 앞을 확정하지 않는다", function()
		local hull = box(-3, 3, -10, 10, 0, 3)
		local glass = box(-1, 1, -7, -5, 3, 4, "Glass")
		t.expect(orientation.infer("Apc", { hull, glass }, cfg)).toBeNil()
		local front = box(-1, 1, 5, 7, 3, 4, "Driver")
		t.expect(orientation.infer("Apc", { hull, glass, front }, cfg)).toBeNil()
		glass.Driver = true
		t.expect(orientation.infer("Apc", { hull, glass }, cfg)).toBe(0)
	end)
	t.test("직각 보정이면 차체 가로와 세로를 교환해 길이를 맞춘다", function()
		local equipment = t.load("shared/Logic/Equipment")
		local source = { Size = { 20, 4, 10 }, Center = { 0, 0, 0 }, Scale = { 1, 1, 1 } }
		local fitted = equipment.scaleHull(source, source.Size, 30, nil, 90)
		t.expect(fitted.Size).toEqual({ 15, 6, 30 })
		local manual = equipment.scaleHull(source, source.Size, 30, { Yaw = 0 }, 90)
		t.expect(manual.Size).toEqual({ 60, 12, 30 })
	end)

	t.test("항공기는 유리와 기수가 일치할 때만 자동 적용한다", function()
		local body = box(-3, 3, -3, 10, 0, 1)
		local nose = box(-0.5, 0.5, -10, -3, 0, 1)
		local glass = box(-1, 1, -5, -3, 1, 2, "Glass")
		local tail = box(-1, 1, 4, 5, 1, 2, "Glass")
		t.expect(orientation.infer("Fighter", { body, nose, glass }, cfg)).toBe(0)
		t.expect(orientation.infer("Fighter", { body, nose, tail }, cfg)).toBeNil()
		t.expect(orientation.infer("Fighter", { body }, cfg)).toBeNil()
	end)
end
