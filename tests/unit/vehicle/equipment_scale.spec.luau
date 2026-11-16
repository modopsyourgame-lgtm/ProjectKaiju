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

	t.test(
		"모든 차량의 보정된 차체와 탑승·피격·갑판 기준점에 확대율을 함께 적용한다",
		function()
			local specs = table.clone(t.load("shared/Assets/Vehicles"))
			for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
				specs[id] = spec
			end
			specs.Wpn_Rifle_T1 = t.load("shared/Assets/Combat").Wpn_Rifle_T1
			local vehicles = t.load("shared/Data/Vehicles")
			local windows = t.load("shared/Config/Vehicle").Windows.Placeholder
			local function registry(settings)
				return rules.registries(
					roster,
					vehicles,
					t.load("shared/Data/Weapons"),
					t.load("shared/Data/VehicleWeapons"),
					t.load("shared/Config/EquipmentHulls"),
					settings,
					specs,
					t.load("shared/Data/EquipmentModels"),
					t.load("shared/Data/EquipmentAutoYaw"),
					t.load("shared/Config/EquipmentCorrections"),
					windows
				)
			end
			local stock = table.clone(dimensions)
			stock.VehicleScale = 1
			local before, after = registry(stock), registry(dimensions)
			local factor = dimensions.VehicleScale
			t.expect(factor > 1 and factor <= 1.1).toBe(true)
			for _, id in after.Vehicles.List do
				local entry = after.ById[id]
				local spec = specs[if entry then entry.Base else id]
				local previous = rules.resizeSpec(spec, before.Geometry[id])
				local current = rules.resizeSpec(spec, after.Geometry[id])
				for axis = 1, 3 do
					t.expect(current.Size[axis]).toBeNear(previous.Size[axis] * factor)
					for index, part in current.Parts do
						t.expect(part.Offset[axis]).toBeNear(previous.Parts[index].Offset[axis] * factor)
					end
				end
				local previousDeck, deck = before.Vehicles.Info[id].Deck, after.Vehicles.Info[id].Deck
				if deck then
					t.expect(deck.TopY).toBeNear(previousDeck.TopY * factor)
					t.expect(deck.Pads[1].Offset[3]).toBeNear(previousDeck.Pads[1].Offset[3] * factor)
				end
				for index, window in windows[id] or {} do
					local scaled = after.Geometry[id].Windows[index]
					t.expect(scaled.Size[3]).toBeNear(window.Size[3] * factor)
					t.expect(scaled.Offset[3]).toBeNear(window.Offset[3] * factor)
				end
			end
			t.expect(after.Geometry.Eq_Rifle_12.Size[3]).toBeNear(before.Geometry.Eq_Rifle_12.Size[3])
		end
	)

	t.test("항모 모형의 갑판 표식과 실제 소환 위치에 확대율을 한 번만 적용한다", function()
		local ServiceWorld = require("../../support/ServiceWorld")
		local world = ServiceWorld.new({
			services = {},
			vehicle = true,
			config = {
				EquipmentDimensions = function(cfg)
					cfg.VehicleScale = dimensions.VehicleScale
				end,
			},
		})
		local assets = world.load("Shared/Assets")
		local pad = world.load("Shared/EquipmentData").Vehicles.Info.Eq_Ship_11.Deck.Pads[1]
		for _, part in assets.get("Eq_Ship_11").Parts do
			if part.Name == pad.Id then
				t.expect(part.Offset[1]).toBeNear(pad.Offset[1])
				t.expect(part.Offset[3]).toBeNear(pad.Offset[3])
				return
			end
		end
		error("항모 갑판 표식 누락")
	end)
end
