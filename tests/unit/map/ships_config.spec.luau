--!nonstrict
-- D-381: Config.Map.Ships(가장 큰 함선 폭·길이·높이)가 장비 데이터의 실제 최대 함선 선체 크기와 맞는다.
-- 값 = 장비 데이터(EquipmentHulls 의 함선 선체 Size, studs)의 최댓값 × Ships.SizeMargin(여유). 함선이 늘어나 더 큰 선체가 생기면 이 시험이 실패해서
-- 항행 폭·회항 구역·다리 높이(전부 이 값에서 나온다)를 다시 정하게 한다. 선체 Size 가 없는 함선은 제원 길이(EquipmentDimensions)로도 길이를 비교한다.
return function(t)
	local Map = t.load("shared/Config/Map")
	local Hulls = t.load("shared/Config/EquipmentHulls")
	local Dimensions = t.load("shared/Config/EquipmentDimensions")
	local Roster = t.load("shared/Data/EquipmentRoster")
	local expect = t.expect
	local ships = Map.Ships

	local function round(value)
		return math.floor(value + 0.5)
	end

	-- 장비 명부의 함선(Group == "Ship")마다 선체 크기. 선체 Size 가 없으면 nil.
	local function hullOf(entry)
		local shape = Hulls.Shapes[(Hulls.Sources and Hulls.Sources[entry.Id]) or entry.Id]
		if shape ~= nil and shape.Size ~= nil then
			return shape.Size
		end
		return nil
	end

	local function actualMax()
		local width, height, length, counted = 0, 0, 0, 0
		for _, entry in Roster do
			if entry.Group == "Ship" then
				local size = hullOf(entry)
				if size ~= nil then
					counted += 1
					width, height, length =
						math.max(width, size[1]), math.max(height, size[2]), math.max(length, size[3])
				end
			end
		end
		return width, height, length, counted
	end

	t.describe("Config.Map.Ships = 장비 데이터 최대 함선 × 여유", function()
		t.test(
			"장비 명부에 선체 크기가 있는 함선이 여럿 있다(시험이 헛돌지 않는다)",
			function()
				local _, _, _, counted = actualMax()
				expect(counted >= 5).toBe(true)
			end
		)

		t.test(
			"MaxWidth·MaxHeight·MaxLength 가 선체 최댓값 × SizeMargin 을 반올림한 값이다",
			function()
				local width, height, length = actualMax()
				expect(ships.SizeMargin >= 1).toBe(true)
				expect(ships.MaxWidth).toBe(round(width * ships.SizeMargin))
				expect(ships.MaxHeight).toBe(round(height * ships.SizeMargin))
				expect(ships.MaxLength).toBe(round(length * ships.SizeMargin))
			end
		)

		t.test("가장 큰 함선은 USS Nimitz 급 항모(Eq_Ship_15)다", function()
			local best, bestLength = nil, 0
			for _, entry in Roster do
				if entry.Group == "Ship" then
					local size = hullOf(entry)
					if size ~= nil and size[3] > bestLength then
						best, bestLength = entry.Id, size[3]
					end
				end
			end
			expect(best).toBe("Eq_Ship_15")
		end)

		t.test(
			"선체 Size 가 없는 함선도 제원 길이로 환산한 길이가 MaxLength 안이다(ShipScale·기준 키로 환산)",
			function()
				local scale = Dimensions.ShipScale / Dimensions.ReferenceHeightMeters * Dimensions.ReferenceHeightStuds
				local checked = 0
				for _, entry in Roster do
					if entry.Group == "Ship" then
						local meters = Dimensions.Length[entry.Id]
						if type(meters) == "number" then
							checked += 1
							expect(meters * scale <= ships.MaxLength).toBe(true)
						end
					end
				end
				expect(checked >= 5).toBe(true)
			end
		)

		t.test("항행 최소 폭과 회항 구역이 가장 큰 함선 기준이다", function()
			expect(Map.NavMinWidth >= ships.MaxWidth * ships.ClearanceFactor).toBe(true)
			expect(ships.TurnBasinDiameter >= ships.MaxLength).toBe(true)
		end)
	end)
end
