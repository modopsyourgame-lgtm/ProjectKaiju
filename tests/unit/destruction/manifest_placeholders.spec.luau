--!nonstrict
-- 9a destruct-logic: 플레이스홀더 건물·구조물이 모두 같은 manifest 형식(generateBox → validate → index)으로 만들어지는지 확인한다. 계약: docs/stages/stage-9a.md §9.2.
-- 사양 문장: "지금은 플레이스홀더 건물을 박스 조각 격자로 만들되, 같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체되게 한다."
-- 이 스펙만 실제 Config(Map·Destruction)를 쓴다: 3a 계획이 만들 수 있는 모든 크기 범위가 대상이라 Config 를 조정해도 계속 맞아야 한다.
return function(t)
	local expect = t.expect
	local M = t.load("shared/Logic/BuildingManifest")
	local Support = t.load("shared/Logic/Support")
	local DestructionCfg = t.load("shared/Config/Destruction")
	local MapCfg = t.load("shared/Config/Map")

	local GRID = DestructionCfg.Grid
	local MANIFEST = DestructionCfg.Manifest

	-- spec 하나를 끝까지 확인한다: 조각 수 공식·검증·색인·부피 합·접지·붕괴 가능성. 어긋나면 오류 문구를 돌려준다(통과면 nil).
	local function problem(spec)
		local manifest = M.generateBox(GRID, spec)
		local ok, errors = M.validate(MANIFEST, manifest)
		if not ok then
			return "validate: " .. tostring(errors[1])
		end
		local count = #manifest.Pieces
		if count ~= M.pieceCount(GRID, spec) then
			return "pieceCount 불일치"
		end
		if count > MANIFEST.MaxPieces then
			return "조각 수 " .. count .. " > MaxPieces"
		end
		local idx = M.index(manifest)
		local expected = spec.Width * spec.Depth * spec.Floors * spec.FloorHeight
		if math.abs(idx.TotalVolume - expected) > expected * 1e-9 then
			return "Volume 합 불일치"
		end
		if manifest.Size.y ~= spec.Floors * spec.FloorHeight then
			return "Size.y 불일치"
		end
		if #idx.Grounded * spec.Floors ~= count then
			return "접지 조각 수가 층당 조각 수와 다르다"
		end
		-- 아무것도 안 떼었을 때 불안정한 조각이 없고, 바닥 층을 다 떼면 전부 무너진다
		local alive = Support.newAlive(idx)
		if #Support.unsupported(idx, alive) ~= 0 then
			return "온전한 건물에 지지 없는 조각"
		end
		if spec.Floors > 1 then
			local collapsed = Support.remove(idx, alive, idx.Grounded)
			if #collapsed ~= count - #idx.Grounded or Support.aliveCount(alive) ~= 0 then
				return "바닥 층 제거 시 전체 붕괴가 아니다"
			end
		end
		return nil
	end

	local function expectAll(specs)
		local failures = {}
		for _, spec in specs do
			local why = problem(spec)
			if why ~= nil then
				table.insert(
					failures,
					string.format("%s %.2fx%.2fx%d: %s", spec.Name, spec.Width, spec.Depth, spec.Floors, why)
				)
				if #failures >= 5 then
					break
				end
			end
		end
		expect(failures).toEqual({})
	end

	-- lo..hi 를 step 간격으로(끝값 포함)
	local function sweep(lo, hi, step)
		local values = {}
		local v = lo
		while v < hi do
			table.insert(values, v)
			v += step
		end
		table.insert(values, hi)
		return values
	end

	t.describe("도시 건물(Cities.Kinds): 한 변·층수 범위의 모든 조합", function()
		for kind, k in MapCfg.Cities.Kinds do
			t.test(kind .. ": 한 변을 정수 간격으로 훑는다(1·2층)", function()
				local specs = {}
				for _, w in sweep(k.SideMin, k.SideMax, 1) do
					for _, d in sweep(k.SideMin, k.SideMax, 1) do
						for _, floors in { 1, 2 } do
							table.insert(specs, {
								Name = kind,
								Width = w,
								Depth = d,
								Floors = floors,
								FloorHeight = MapCfg.Cities.FloorHeight,
							})
						end
					end
				end
				expectAll(specs)
			end)

			t.test(kind .. ": 소수 한 변·모든 층수 끝값과 중간값", function()
				local specs = {}
				for _, w in sweep(k.SideMin, k.SideMax, 3.7) do
					for _, d in sweep(k.SideMin, k.SideMax, 5.3) do
						for _, floors in { k.FloorsMin, math.floor((k.FloorsMin + k.FloorsMax) / 2), k.FloorsMax } do
							table.insert(specs, {
								Name = kind,
								Width = w,
								Depth = d,
								Floors = floors,
								FloorHeight = MapCfg.Cities.FloorHeight,
							})
						end
					end
				end
				expectAll(specs)
			end)
		end

		t.test(
			"가장 큰 건물(한 변 최대·층수 최대)도 조각 수가 MaxPieces 이하이고 상한 안에 든다",
			function()
				local worst = 0
				for kind, k in MapCfg.Cities.Kinds do
					local spec = {
						Name = kind,
						Width = k.SideMax,
						Depth = k.SideMax,
						Floors = k.FloorsMax,
						FloorHeight = MapCfg.Cities.FloorHeight,
					}
					worst = math.max(worst, M.pieceCount(GRID, spec))
					expect(problem(spec)).toBeNil()
				end
				expect(worst <= MANIFEST.MaxPieces).toBe(true)
				expect(worst <= DestructionCfg.Fracture.MaxLivePieces).toBe(true)
			end
		)
	end)

	t.describe("마을 집(Towns.House*)", function()
		t.test("한 변 10~16(0.5 간격)·1~2층", function()
			local towns = MapCfg.Towns
			local specs = {}
			for _, w in sweep(towns.HouseSideMin, towns.HouseSideMax, 0.5) do
				for _, d in sweep(towns.HouseSideMin, towns.HouseSideMax, 0.5) do
					for floors = towns.HouseFloorsMin, towns.HouseFloorsMax do
						table.insert(specs, {
							Name = "House",
							Width = w,
							Depth = d,
							Floors = floors,
							FloorHeight = towns.HouseFloorHeight,
						})
					end
				end
			end
			expectAll(specs)
		end)
	end)

	t.describe("기지 구조물(BaseKinds)", function()
		t.test("모든 구조물이 specOfStructure → generateBox → validate → index 통과", function()
			local specs = {}
			for _, kind in MapCfg.BaseKinds do
				for _, s in kind.Structures do
					table.insert(
						specs,
						M.specOfStructure(GRID, { Kind = s.Kind, Size = { w = s.W, d = s.D, h = s.H } })
					)
				end
			end
			expect(#specs > 10).toBe(true)
			expectAll(specs)
		end)

		t.test(
			"부두(해안까지 계산해서 놓는 긴 박스)와 활주로 같은 긴 구조물도 통과",
			function()
				local specs = {}
				for _, length in { 20, 150, 400, 1000, 1200, 2000 } do
					table.insert(
						specs,
						M.specOfStructure(GRID, { Kind = "Pier", Size = { w = length, d = 28, h = 2 } })
					)
					table.insert(
						specs,
						M.specOfStructure(GRID, { Kind = "Runway", Size = { w = length, d = 60, h = 2 } })
					)
				end
				expectAll(specs)
			end
		)

		t.test(
			"구조물 높이가 층 기준 높이 경계에서도(12 정확히·12.01) 층 수와 층 높이가 맞는다",
			function()
				local exact =
					M.specOfStructure(GRID, { Kind = "Hq", Size = { w = 40, d = 40, h = GRID.StructureFloorHeight } })
				expect({ exact.Floors, exact.FloorHeight }).toEqual({ 1, GRID.StructureFloorHeight })
				local over = M.specOfStructure(
					GRID,
					{ Kind = "Hq", Size = { w = 40, d = 40, h = GRID.StructureFloorHeight + 0.01 } }
				)
				expect(over.Floors).toBe(2)
				expectAll({ exact, over })
			end
		)
	end)
end
