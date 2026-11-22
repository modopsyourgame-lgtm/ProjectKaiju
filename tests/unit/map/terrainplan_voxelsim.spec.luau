--!nonstrict
-- 3b단계 terrain-logic: 지형 연산을 VoxelSim 에 재생해서 계획(Plan)의 바다·강·육지와 맞는지 확인한다. 계약: docs/stages/stage-3b.md §3.1, §9.
-- 사양: "동쪽 바다, 큰 강, 지류 … 지형과 물은 Terrain API 로 만든다"(D-377 새 맵: 동·남쪽 바다, 내해(만), 섬, 큰 강·호수·수로·지류). 정답 = 이 파일이 직접 계산하는 해석식(Coast.depthAt·River.depthAt, 모듈과 따로).
--  · 재생 결과가 열 중심의 해석식과 정확히 같다(열 분류·수면·육지 윗면·바닥 높이).
--  · 20 studs 항행 격자(계획의 물 분류)와는 해상도가 달라서 불일치율 상한으로 비교한다(해안 램프·강둑 마른 바닥 띠와 격자 경계 띠는 제외).
--  · 균일 타일(Block) 안의 무작위 열이 전부 균일하다(강 폭 테이퍼 포함 — 안전 여유 판정의 정확성 증명).
--  · 연산 순서: 정방향·역방향 재생이 같고(겹치지 않는다), 가상으로 겹치게 하면 "뒤의 연산이 이긴다".
-- 높이 지형(D-377 2단계): 육지 열 윗면 = GroundY + 높이 격자(쌍선형. 이 파일이 격자 바이트에서 직접 계산한다), 물 바닥 아래 BedThickness 만 Bed 이고 그 아래는 Land 고체.
-- 그래서 재생 시뮬레이터의 층 범위 위쪽(Top)은 지형 최고 윗면까지 올리고(표본 간격도 넓힌다), 육지 윗면·평탄 타일·밴드 Voxels 를 해석식과 비교한다.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")
local VoxelSim = require("../../support/VoxelSim")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Rng = t.load("shared/Util/Rng")
	local expect = t.expect
	-- D-405: 눈선(SnowLine)이 없는 설정으로 본다 — 이 시험들은 Land 상자·칸 구조를 검사하고 눈 규칙은 terrain_snow.spec 이 따로 본다(옛 배치의 높은 산이 눈선 260 을 넘어 상자가 둘로 나뉘는 것을 피한다).
	local tcfg = table.clone(MapBuild.Terrain)
	tcfg.SnowLine = nil
	local cfg = TestConfig.default()
	local V = tcfg.VoxelSize
	local ROLE = TerrainPlan.Role

	-- selene: allow(global_usage)
	local function cached(name, make)
		local store = _G.__ProjectKaijuMapPlanSpecCache
		if store == nil then
			store = {}
			_G.__ProjectKaijuMapPlanSpecCache = store
		end
		if store[name] == nil then
			store[name] = make()
		end
		return store[name]
	end

	local function getPlan()
		return cached("full", function()
			local startedAt = os.clock()
			local plan = MapPlan.build(cfg, { Kit = Kit })
			return { Plan = plan, Seconds = os.clock() - startedAt }
		end).Plan
	end

	local function getResult()
		local plan = getPlan()
		return cached("terrainplan_result", function()
			return TerrainPlan.build(tcfg, plan, Kit)
		end)
	end

	local function ceilTo(value, unit)
		return math.ceil(value / unit - 1e-9) * unit
	end

	-- 격자 쌍선형(GroundY 기준 높이): uint16 바이트를 직접 읽는다(모듈의 MapHeight.at 을 쓰지 않는다)
	local function gridCell(grid, col, row)
		col, row = math.clamp(col, 0, grid.Cols - 1), math.clamp(row, 0, grid.Rows - 1)
		local at = (row * grid.Cols + col) * 2 + 1
		return (string.byte(grid.Data, at) + string.byte(grid.Data, at + 1) * 256) * grid.Unit
	end

	local function gridHeight(grid, x, z)
		local fx = (x - grid.OriginX) / grid.CellSize - 0.5
		local fz = (z - grid.OriginZ) / grid.CellSize - 0.5
		local c0, r0 = math.floor(fx), math.floor(fz)
		local tx, tz = fx - c0, fz - r0
		local top = gridCell(grid, c0, r0) * (1 - tx) + gridCell(grid, c0 + 1, r0) * tx
		local bottom = gridCell(grid, c0, r0 + 1) * (1 - tx) + gridCell(grid, c0 + 1, r0 + 1) * tx
		return top * (1 - tz) + bottom * tz
	end

	-- 열 (x, z) 의 육지 윗면 y(정답): GroundY + 높이 격자 쌍선형
	local function oracleTop(x, z)
		local plan = getPlan()
		return plan.GroundY + gridHeight(plan.Terrain.Height, x, z)
	end

	-- 재생 시뮬레이터의 층 범위 위쪽: 지형 최고 윗면(GroundY + 최대 높이)을 복셀 배수로 올린 값
	local function simTop()
		local plan = getPlan()
		return ceilTo(plan.GroundY + plan.Terrain.Height.Max, V)
	end

	-- chunkData 는 같은 연산 표(getResult().Ops 의 항목)에 대해 한 번만 계산한다(재생 시뮬레이터를 여러 개 만들므로)
	local chunkMemo = {}
	local function chunk(op)
		local data = chunkMemo[op]
		if data == nil then
			data = TerrainPlan.chunkData(tcfg, getPlan(), Kit, op)
			chunkMemo[op] = data
		end
		return data
	end

	-- 전체 지도를 Downsample 만큼 성기게 재생한 시뮬레이터(비싸서 한 번만)
	local function fullSim(downsample, ops)
		local plan, result = getPlan(), getResult()
		local sim = VoxelSim.new({
			Size = plan.Size,
			Bottom = result.Bottom,
			Top = simTop(),
			Downsample = downsample,
		})
		sim:replay(ops or result.Ops, chunk)
		return sim
	end

	-- 높이 지형은 층이 114 개(바닥 -60 ~ 최고 396)라 표본 간격을 8 에서 16 으로 넓혔다(메모리 약 90 MB). 정확한 열 단위 비교는 아래 D = 1 창 재생이 맡는다.
	local function getSim()
		return cached("terrainplan_sim16", function()
			return fullSim(16)
		end)
	end

	-- 점 (x, z) 가 속한 복셀 열 하나만 정확히(D = 1) 재생해서 읽는다(성긴 표본 시뮬레이터로는 좁은 강을 못 본다)
	local function exactColumn(x, z)
		local result = getResult()
		local gx, gz = math.floor(x / V) * V, math.floor(z / V) * V
		local extent = { MinX = gx, MaxX = gx + V, MinZ = gz, MaxZ = gz + V }
		local sim = VoxelSim.new({ Extent = extent, Bottom = result.Bottom, Top = simTop(), Downsample = 1 })
		for _, op in result.Ops do
			local box = if op.Kind == "Block"
				then op
				else { Min = op.Min, Max = { x = op.Min.x + op.Dims.nx * V, z = op.Min.z + op.Dims.nz * V } }
			if
				box.Min.x < extent.MaxX
				and box.Max.x > extent.MinX
				and box.Min.z < extent.MaxZ
				and box.Max.z > extent.MinZ
			then
				sim:apply(op, chunk)
			end
		end
		return sim:column(x, z)
	end

	-- 정답(해석식): 이 파일이 Kit 으로 직접 계산한다(TerrainPlan.columnDepth 를 쓰지 않는다)
	local function oracleDepth(x, z)
		local plan = getPlan()
		local coast = Kit.Coast.depthAt(plan.Terrain.Coast, x, z)
		local river = Kit.River.depthAt(plan.Terrain.Rivers, x, z, plan.Terrain.Water.BedStep)
		return math.max(coast, river)
	end

	local function waterDrop()
		local plan = getPlan()
		return plan.GroundY - plan.WaterY
	end

	-- 깊이 → 기대 분류. 육지 d = 0, 마른 바닥 0 < d <= WaterDrop, 물 d > WaterDrop (TerrainPlan 머리말)
	local function expectedClass(depth)
		if depth == 0 then
			return "Land"
		elseif depth <= waterDrop() then
			return "Bed"
		end
		return "Water"
	end

	t.describe("연산 재생(VoxelSim)이 열 중심의 해석식과 정확히 같다", function()
		t.test(
			"모든 표본 열의 분류가 Coast·River 해석식에서 나온 정답과 같다(불일치 0)",
			function()
				local plan, sim = getPlan(), getSim()
				local counts = { Land = 0, Bed = 0, Water = 0 }
				local mismatches = {}
				sim:forEachColumn(function(cx, cz)
					local info = sim:column(cx, cz)
					local depth = oracleDepth(cx, cz)
					local want = expectedClass(depth)
					counts[want] += 1
					if info.Class ~= want and #mismatches < 5 then
						table.insert(
							mismatches,
							string.format("(%.0f, %.0f) %s ≠ %s (깊이 %.2f)", cx, cz, info.Class, want, depth)
						)
					end
					local bedTop = plan.GroundY - depth
					if want == "Land" then
						-- 육지 윗면 = GroundY + 높이 격자 값(점유 1/255 오차 ±0.02)
						if info.Class == "Land" and math.abs(info.SurfaceY - oracleTop(cx, cz)) > 0.02 then
							table.insert(mismatches, "육지 윗면 ≠ GroundY + 높이: " .. cx .. "," .. cz)
						end
					elseif want == "Bed" then
						-- 마른 바닥: 윗면 = 바닥 높이(점유 1/255 오차)
						if info.Class == "Bed" and math.abs(info.SurfaceY - bedTop) > 0.02 then
							table.insert(mismatches, "마른 바닥 높이 ≠ 계산: " .. cx .. "," .. cz)
						end
					else
						if info.WaterY ~= plan.WaterY then
							table.insert(mismatches, "수면 ≠ WaterY: " .. cx .. "," .. cz)
						end
						-- 바닥은 계산 높이 또는 한 층 아래(수면 바로 아래 층이 물로 쓰이는 경우)
						if info.BedY == nil or info.BedY > bedTop + 0.02 or info.BedY < bedTop - V - 0.02 then
							table.insert(mismatches, "물 열 바닥 높이 이상: " .. cx .. "," .. cz)
						end
					end
				end)
				expect(mismatches).toEqual({})
				-- 세 분류가 모두 충분히 있다(시험이 한쪽으로 치우치지 않았다)
				expect(counts.Land).toBeGreaterThan(250)
				expect(counts.Bed).toBeGreaterThan(25)
				expect(counts.Water).toBeGreaterThan(250)
			end
		)

		t.test(
			"수면 = WaterY(전체에서 수면 높이가 하나뿐), 육지 윗면 = GroundY + 높이 격자 값(범위 [GroundY, GroundY + 최대 높이]이고 산에서는 GroundY 보다 훨씬 높다)",
			function()
				local plan, sim = getPlan(), getSim()
				local waterTops = {}
				local lowest, highest, lands = math.huge, -math.huge, 0
				sim:forEachColumn(function(cx, cz)
					local info = sim:column(cx, cz)
					if info.Class == "Water" then
						waterTops[info.SurfaceY] = true
					elseif info.Class == "Land" then
						lands += 1
						lowest = math.min(lowest, info.SurfaceY)
						highest = math.max(highest, info.SurfaceY)
						expect(math.abs(info.SurfaceY - oracleTop(cx, cz)) <= 0.02).toBe(true)
					end
				end)
				expect(waterTops).toEqual({ [plan.WaterY] = true })
				expect(lands).toBeGreaterThan(1000)
				expect(lowest >= plan.GroundY - 0.02).toBe(true) -- 육지는 GroundY 아래로 내려가지 않는다(높이 0 이상)
				expect(highest <= plan.GroundY + plan.Terrain.Height.Max + 0.02).toBe(true)
				expect(highest).toBeGreaterThan(plan.GroundY + 150) -- 산지·봉우리가 표본에 있다
			end
		)

		t.test(
			"바다는 물: 해안에서 30 studs 넘게 바다 쪽(동·남쪽 바다·내해)이면 전부 Water, 깊은 바다 바닥 = GroundY - SeaDepth",
			function()
				local plan, sim = getPlan(), getSim()
				local coast = plan.Terrain.Coast
				local checked, deep = 0, 0
				sim:forEachColumn(function(cx, cz)
					local signed = Kit.Coast.signedDistance(coast, cx, cz)
					if signed >= 30 then
						checked += 1
						local info = sim:column(cx, cz)
						expect(info.Class).toBe("Water")
						if signed >= cfg.Coast.ShoreRampWidth + V then
							deep += 1
							expect(info.BedY).toBe(plan.GroundY - cfg.Coast.SeaDepth)
						end
					end
				end)
				expect(checked).toBeGreaterThan(2500)
				expect(deep).toBeGreaterThan(1200)
			end
		)

		-- 강 중심선의 한 점이 "자기 강 것"인가: 여러 물길이 겹치면 폭이 가장 넓은 물길의 깊이를 쓴다(River.search). 호수 안에 들어간 큰 강·수로·지류의 입구와
		-- 큰 강 둑에 닿은 지류 끝은 넓은 쪽(호수·큰 강)의 둑 쪽 얕은 깊이를 받는다(아래 "겹침 구간").
		-- D-380: 호수는 본체(폭 1100~1300) + 작은 만 셋(폭 400~700)이고 만의 중심선은 거의 본체 폭 안에 든다. 만 ↔ 본체 겹침은 같은 호수 안이라 따로 센다.
		t.test(
			"강 중심선 위 열은 물이다(큰 강·호수·수로·지류의 모든 중심선 점; 겹침 구간은 넓은 물길의 깊이 규칙을 따른다)",
			function()
				local plan = getPlan()
				local owned, overlapped, lakeInternal = 0, 0, 0
				local kindOf = {}
				for _, river in plan.Terrain.Rivers do
					kindOf[river.Id] = river.Kind
				end
				for _, river in plan.Terrain.Rivers do
					for i = 1, #river.Points - 1 do
						local a, b = river.Points[i], river.Points[i + 1]
						for step = 0, 10 do
							local u = step / 10
							local x, z = a.x + (b.x - a.x) * u, a.z + (b.z - a.z) * u
							local info = exactColumn(x, z)
							if info ~= nil then
								local hit = Kit.River.query(plan.Terrain.Rivers, info.X, info.Z)
								if hit ~= nil and hit.RiverId == river.Id then
									owned += 1
									expect(info.Class).toBe("Water")
								else
									-- 겹침 구간: 열 분류는 정답(해석식)과 같고 육지는 아니다(물길 안이니 깊이 >= BedStep). 겹친 쪽(호수·큰 강)이 더 넓다.
									if river.Kind == "Lake" and hit ~= nil and kindOf[hit.RiverId] == "Lake" then
										lakeInternal += 1 -- 호수 만이 호수 본체 폭 안에 든다
									else
										overlapped += 1
									end
									expect(info.Class).toBe(expectedClass(oracleDepth(info.X, info.Z)))
									expect(info.Class ~= "Land").toBe(true)
									local here = Kit.River.query(plan.Terrain.Rivers, x, z)
									expect(here.Width).toBeGreaterThan(a.w + (b.w - a.w) * u - 1e-6)
								end
							end
						end
					end
				end
				expect(owned).toBeGreaterThan(200)
				expect(overlapped).toBeLessThan(owned / 10) -- 호수 밖 물길의 겹침 구간은 호수 둘레·지류 끝 몇 점뿐이다
				expect(lakeInternal).toBeGreaterThan(0) -- 호수 만(겹쳐 놓은 물길)은 실제로 본체와 겹친다(이 시험이 그 겹침도 검사한다)
			end
		)

		t.test("새 맵: 남쪽 바다와 내해(만)는 물, 세 섬 안은 육지(재생 결과)", function()
			local plan, sim = getPlan(), getSim()
			local function at(nx, nz)
				return sim:column((nx - 0.5) * plan.Size, (nz - 0.5) * plan.Size)
			end
			expect(at(0.3, 0.95).Class).toBe("Water") -- 남쪽 바다
			expect(at(0.7, 0.98).Class).toBe("Water") -- 남쪽 바다(동쪽)
			expect(at(0.52, 0.65).Class).toBe("Water") -- 내해(만) 한가운데
			expect(at(0.52, 0.86).Class).toBe("Water") -- 내해 남쪽(만 입구 쪽)
			for _, island in cfg.Coast.Islands do
				local info = at(island.X, island.Z)
				expect(info.Class).toBe("Land")
				expect(math.abs(info.SurfaceY - oracleTop(info.X, info.Z)) <= 0.02).toBe(true) -- 섬 안 윗면 = GroundY + 그 자리의 높이
				expect(info.SurfaceY >= plan.GroundY - 0.02).toBe(true)
			end
		end)

		t.test("항행 가능 강 셀(중심선 가까이)은 전부 물, 지류의 중심선도 물", function()
			local plan, sim = getPlan(), getSim()
			local checked = 0
			sim:forEachColumn(function(cx, cz)
				local hit = Kit.River.query(plan.Terrain.Rivers, cx, cz)
				if
					hit ~= nil
					and hit.Inside
					and hit.Width >= plan.Nav.MinWidth
					and hit.Distance <= 0.8 * hit.Width / 2
				then
					checked += 1
					expect(sim:column(cx, cz).Class).toBe("Water")
				end
			end)
			expect(checked).toBeGreaterThan(250)
			-- 계획의 항행 격자가 "항행 가능 강"이라고 한 셀(중심선 가까이)도 물이다
			local grid, navigable = plan.Terrain.Water, 0
			sim:forEachColumn(function(cx, cz)
				if Kit.NavMask.classAt(grid, cx, cz) == 2 then
					local hit = Kit.River.query(plan.Terrain.Rivers, cx, cz)
					if hit ~= nil and hit.Distance <= 0.8 * hit.Width / 2 then
						navigable += 1
						expect(sim:column(cx, cz).Class).toBe("Water")
					end
				end
			end)
			expect(navigable).toBeGreaterThan(250)
		end)
	end)

	t.describe("계획(20 studs 항행 격자)과의 불일치율 상한", function()
		t.test(
			"표본 열 분류 불일치율 ≤ 0.1%(해안 램프·강둑 마른 바닥 띠와 격자 경계 띠 제외)",
			function()
				local plan, sim = getPlan(), getSim()
				local grid = plan.Terrain.Water
				local rng = Rng.new(20240607)
				local half = plan.Size / 2 - 8
				local drop = waterDrop()
				local function analyticWater(x, z)
					return Kit.Coast.isSea(plan.Terrain.Coast, x, z) or Kit.River.isRiver(plan.Terrain.Rivers, x, z)
				end
				-- 격자 셀 중심 표본 한 개의 양자화 오차(셀 반대각선 절반 ≈ 14.2)보다 넉넉한 반경 안에서 물/육지가 바뀌면 "경계 띠"
				local reach = grid.CellSize
				local function nearBoundary(x, z)
					local here = analyticWater(x, z)
					for _, offset in
						{ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }
					do
						if analyticWater(x + offset[1] * reach, z + offset[2] * reach) ~= here then
							return true
						end
					end
					return false
				end
				local total, mismatched, rawMismatched = 0, 0, 0
				for _ = 1, 30000 do
					local x, z = rng:range(-half, half), rng:range(-half, half)
					local cx, cz = sim:snap(x, z)
					total += 1
					local planWater = Kit.NavMask.isWater(grid, cx, cz)
					local simWater = sim:classAt(cx, cz) == "Water"
					if planWater ~= simWater then
						rawMismatched += 1
						local depth = oracleDepth(cx, cz)
						local dryBand = planWater and depth > 0 and depth <= drop
						if not (dryBand or nearBoundary(cx, cz)) then
							mismatched += 1
						end
					end
				end
				expect(mismatched / total).toBeLessThanOrEqual(0.001)
				-- 제외 띠도 좁다(전체 표본의 5% 이하): 띠를 너무 넓게 잡아 시험이 무뎌진 것이 아니다
				expect(rawMismatched / total).toBeLessThanOrEqual(0.05)
			end
		)
	end)

	t.describe(
		"균일 타일 안의 무작위 열이 전부 균일하다(안전 여유·강 폭 테이퍼 판정의 증명)",
		function()
			-- 상자 하나의 열 표본: 네 모서리 + 가장자리 + 무작위 안쪽 열(복셀 열 중심)
			local function sampleColumns(op, rng, count)
				local points = {}
				local x0, x1 = op.Min.x + V / 2, op.Max.x - V / 2
				local z0, z1 = op.Min.z + V / 2, op.Max.z - V / 2
				for _, x in { x0, x1 } do
					for _, z in { z0, z1 } do
						table.insert(points, { x, z })
					end
				end
				for _ = 1, count do
					local ix = rng:int(0, (x1 - x0) / V)
					local iz = rng:int(0, (z1 - z0) / V)
					table.insert(points, { x0 + ix * V, z0 + iz * V })
					-- 가장자리 열도 무작위로
					table.insert(points, { x0 + ix * V, if rng:float() < 0.5 then z0 else z1 })
					table.insert(points, { if rng:float() < 0.5 then x0 else x1, z0 + iz * V })
				end
				return points
			end

			-- 위에 같은 평면 범위의 Voxels 가 이어지는 Land 상자는 "밴드 타일 아래를 메우는 상자"(물 열이 섞여 있을 수 있다). 그것을 뺀 나머지가 평탄 육지 타일이다.
			local function flatLandTiles(result)
				local voxelKeys = {}
				for _, op in result.Ops do
					if op.Kind == "Voxels" then
						voxelKeys[string.format(
							"%d,%d,%d,%d,%d",
							op.Min.x,
							op.Min.z,
							op.Min.x + op.Dims.nx * V,
							op.Min.z + op.Dims.nz * V,
							op.Min.y
						)] =
							true
					end
				end
				local tiles = {}
				for _, op in result.Ops do
					if
						op.Kind == "Block"
						and op.Phase == "Surface"
						and op.Role == ROLE.Land
						and not voxelKeys[string.format(
							"%d,%d,%d,%d,%d",
							op.Min.x,
							op.Min.z,
							op.Max.x,
							op.Max.z,
							op.Max.y
						)]
					then
						table.insert(tiles, op)
					end
				end
				return tiles
			end

			t.test(
				"평탄 육지 타일 상자: 표본 열의 물 깊이가 전부 0(해안·강 폭 테이퍼 포함)이고 윗면이 전부 상자 윗면과 같다(평탄지 높이)",
				function()
					local result = getResult()
					local rng = Rng.new(7)
					local tiles, columns = 0, 0
					for _, op in flatLandTiles(result) do
						tiles += 1
						for _, point in sampleColumns(op, rng, 40) do
							columns += 1
							if oracleDepth(point[1], point[2]) ~= 0 then
								error(
									string.format(
										"육지 타일 [%d,%d] 안의 열 (%.0f, %.0f) 에 물이 있다",
										op.Min.x,
										op.Min.z,
										point[1],
										point[2]
									)
								)
							end
							if math.abs(oracleTop(point[1], point[2]) - op.Max.y) > 1e-9 then
								error(
									string.format(
										"평탄 타일 [%d,%d] 안의 열 (%.0f, %.0f) 윗면 %.3f 가 상자 윗면 %d 와 다르다",
										op.Min.x,
										op.Min.z,
										point[1],
										point[2],
										oracleTop(point[1], point[2]),
										op.Max.y
									)
								)
							end
						end
					end
					expect(tiles).toBeGreaterThan(50)
					expect(columns).toBeGreaterThan(6000)
				end
			)

			t.test("전부 깊은 바다 타일 상자: 표본 열의 깊이가 전부 SeaDepth(최대)", function()
				local result = getResult()
				local rng = Rng.new(11)
				local tiles = 0
				for _, op in result.Ops do
					if op.Kind == "Block" and op.Phase == "Surface" and op.Role == ROLE.Bed then
						tiles += 1
						for _, point in sampleColumns(op, rng, 40) do
							if oracleDepth(point[1], point[2]) ~= cfg.Coast.SeaDepth then
								error(
									string.format(
										"바다 타일 [%d,%d] 안의 열 (%.0f, %.0f) 깊이가 최대가 아니다",
										op.Min.x,
										op.Min.z,
										point[1],
										point[2]
									)
								)
							end
						end
					end
				end
				expect(tiles).toBeGreaterThan(50)
			end)

			-- 창(D=1 재생) 하나: 안의 모든 열을 정답과 비교한다
			local function replayWindow(window)
				local plan, result = getPlan(), getResult()
				local ops = {}
				for _, op in result.Ops do
					local box = if op.Kind == "Block"
						then op
						else {
							Min = op.Min,
							Max = { x = op.Min.x + op.Dims.nx * V, z = op.Min.z + op.Dims.nz * V },
						}
					if
						box.Min.x < window.MaxX
						and box.Max.x > window.MinX
						and box.Min.z < window.MaxZ
						and box.Max.z > window.MinZ
					then
						table.insert(ops, op)
					end
				end
				local sim = VoxelSim.new({ Extent = window, Bottom = result.Bottom, Top = simTop(), Downsample = 1 })
				sim:replay(ops, chunk)
				local mismatches, water, land = 0, 0, 0
				sim:forEachColumn(function(cx, cz)
					local info = sim:column(cx, cz)
					local depth = oracleDepth(cx, cz)
					local want = expectedClass(depth)
					if want == "Water" then
						water += 1
					elseif want == "Land" then
						land += 1
					end
					local wrong = info.Class ~= want
					if not wrong and want == "Land" then
						wrong = math.abs(info.SurfaceY - oracleTop(cx, cz)) > 0.02 -- 육지 윗면 = GroundY + 높이(점유 소수 포함 ±0.02)
					elseif not wrong and want == "Water" then
						wrong = info.WaterY ~= plan.WaterY
					elseif not wrong and want == "Bed" then
						wrong = math.abs(info.SurfaceY - (plan.GroundY - depth)) > 0.02
					end
					if wrong then
						mismatches += 1
					end
				end)
				return mismatches, water, land
			end

			-- 창 목록(월드 studs). 균일 타일 판정이 물길·해안에 가까운 곳에서도 맞는지 본다. 모든 창에 물과 육지가 같이 있다.
			local windows = {
				-- 큰 강 하구: 하구 폭 600 의 큰 강이 동쪽 바다(해안 x ≈ 3000)로 들어간다
				{ Name = "큰 강 하구", Window = { MinX = 2300, MaxX = 3500, MinZ = -2400, MaxZ = -1400 } },
				-- 북쪽 지류(폭 50)가 큰 강(폭 약 400) 북쪽 둑에 합류하는 곳
				{ Name = "지류 합류점", Window = { MinX = 300, MaxX = 1200, MinZ = -2700, MaxZ = -1500 } },
				-- 북서 호수(반지름 800, 중심 (-2800, -2500)) 둘레: 큰 강이 호수에서 나가고 수로가 호수 남쪽 끝에서 시작한다
				{ Name = "호수 둘레", Window = { MinX = -3200, MaxX = -1700, MinZ = -2700, MaxZ = -1400 } },
				-- 내해 만 머리(200, 0): 수로가 만 머리에 합류한다
				{
					Name = "만 머리·수로 합류점",
					Window = { MinX = -600, MaxX = 900, MinZ = -500, MaxZ = 700 },
				},
			}
			for _, entry in windows do
				t.test(
					"창(D=1 재생) · "
						.. entry.Name
						.. ": 모든 열이 정답과 같다(균일 타일 판정이 물길·해안 가까이에서도 맞다)",
					function()
						local mismatches, water, land = replayWindow(entry.Window)
						expect(mismatches).toBe(0)
						expect(water).toBeGreaterThan(10000)
						expect(land).toBeGreaterThan(10000)
					end
				)
			end

			-- 산 정상: 높이 격자 최고점(약 375) 둘레 600 × 600. 육지 윗면이 높고 기복이 심해 밴드 Voxels 가 층층이 쓰인다
			t.test(
				"창(D=1 재생) · 산 정상(높이 격자 최고점 둘레): 모든 열의 윗면이 GroundY + 높이와 같다(밴드 Voxels·점유 소수 포함)",
				function()
					local plan = getPlan()
					local grid = plan.Terrain.Height
					local bestValue, bestX, bestZ = -1, 0, 0
					for row = 0, grid.Rows - 1 do
						for col = 0, grid.Cols - 1 do
							local value = gridCell(grid, col, row)
							if value > bestValue then
								bestValue = value
								bestX = grid.OriginX + (col + 0.5) * grid.CellSize
								bestZ = grid.OriginZ + (row + 0.5) * grid.CellSize
							end
						end
					end
					expect(bestValue).toBe(grid.Max)
					expect(bestValue).toBeGreaterThan(300)
					local window = {
						MinX = ceilTo(bestX - 300, V),
						MaxX = ceilTo(bestX + 300, V),
						MinZ = ceilTo(bestZ - 300, V),
						MaxZ = ceilTo(bestZ + 300, V),
					}
					local mismatches, water, land = replayWindow(window)
					expect(mismatches).toBe(0)
					expect(land).toBeGreaterThan(20000)
					expect(water).toBe(0)
				end
			)

			-- 평탄지 단지: 윗면이 가장 높은 평탄 육지 타일(Block 1개) 하나의 자리. 모든 열이 정확히 그 높이다
			t.test(
				"창(D=1 재생) · 가장 높은 평탄 타일(Block 1개): 모든 열이 육지이고 윗면이 상자 윗면과 같다",
				function()
					local plan, result = getPlan(), getResult()
					local best = nil
					for _, op in flatLandTiles(result) do
						if best == nil or op.Max.y > best.Max.y then
							best = op
						end
					end
					expect(best).never.toBeNil()
					expect(best.Max.y).toBeGreaterThan(plan.GroundY + 100) -- 산지 고지의 기지 단지(높이 176 등)
					local window = { MinX = best.Min.x, MaxX = best.Max.x, MinZ = best.Min.z, MaxZ = best.Max.z }
					local mismatches, water, land = replayWindow(window)
					expect(mismatches).toBe(0)
					expect(water).toBe(0)
					expect(land).toBe(((window.MaxX - window.MinX) / V) * ((window.MaxZ - window.MinZ) / V))
					local sim =
						VoxelSim.new({ Extent = window, Bottom = result.Bottom, Top = simTop(), Downsample = 1 })
					for _, op in result.Ops do
						if op.Kind == "Block" and op.Min.x == best.Min.x and op.Min.z == best.Min.z then
							sim:apply(op, chunk)
						end
					end
					expect(sim:column(window.MinX + 2, window.MinZ + 2).SurfaceY).toBe(best.Max.y) -- 상자 윗면 = 정확히 평탄지 높이(점유 1)
				end
			)
		end
	)

	t.describe("연산 순서: 파낸 뒤 채움 — 뒤의 연산이 앞의 연산을 이긴다", function()
		-- 구덩이 자리(160 × 160 의 서쪽·북쪽 모서리 월드 studs): 서쪽 육지 한가운데 정규화 (0.10, 0.70) 둘레. 강·해안·내해와 멀리 떨어진 육지다(높이 약 5: 서쪽 저지대)
		local PIT_X, PIT_Z = -4000, 2000
		-- 구덩이 둘레 창(D = 1 재생): 전체 지도를 층 114 개로 재생하면 메모리가 커서, 구덩이와 구덩이 밖 한 점(PIT_X + 1000)을 담는 창만 쓴다
		local WINDOW = { MinX = PIT_X - 80, MaxX = PIT_X + 1200, MinZ = PIT_Z - 80, MaxZ = PIT_Z + 240 }

		-- 평면 창에 닿는 계획 연산
		local function opsInWindow(window)
			local list = {}
			for _, op in getResult().Ops do
				local box = if op.Kind == "Block"
					then op
					else { Min = op.Min, Max = { x = op.Min.x + op.Dims.nx * V, z = op.Min.z + op.Dims.nz * V } }
				if
					box.Min.x < window.MaxX
					and box.Max.x > window.MinX
					and box.Min.z < window.MaxZ
					and box.Max.z > window.MinZ
				then
					table.insert(list, op)
				end
			end
			return list
		end

		local function windowSim(window, ops, top)
			local result = getResult()
			local sim = VoxelSim.new({ Extent = window, Bottom = result.Bottom, Top = top or simTop(), Downsample = 1 })
			sim:replay(ops, chunk)
			return sim
		end

		t.test(
			"연산은 서로 겹치지 않으므로 정방향 재생과 역방향 재생이 열마다 같다",
			function()
				local result = getResult()
				local reversed = {}
				for i = #result.Ops, 1, -1 do
					table.insert(reversed, result.Ops[i])
				end
				-- 층이 114 개라 표본 간격 20(250 × 250 열)로 성기게 재생한다
				local forward = fullSim(20)
				local backward = fullSim(20, reversed)
				local differing = 0
				forward:forEachColumn(function(cx, cz)
					local a, b = forward:column(cx, cz), backward:column(cx, cz)
					if a.Class ~= b.Class or a.SurfaceY ~= b.SurfaceY or a.BedY ~= b.BedY then
						differing += 1
					end
				end)
				expect(differing).toBe(0)
				expect(forward:summary()).toEqual(backward:summary())
			end
		)

		t.test(
			"창 안에서도(D = 1) 정방향·역방향 재생이 열마다 같다: 밴드 Voxels·Block 이 서로 겹치지 않는다",
			function()
				local ops = opsInWindow(WINDOW)
				local reversed = {}
				for i = #ops, 1, -1 do
					table.insert(reversed, ops[i])
				end
				local forward, backward = windowSim(WINDOW, ops), windowSim(WINDOW, reversed)
				local differing, columns = 0, 0
				forward:forEachColumn(function(cx, cz)
					columns += 1
					local a, b = forward:column(cx, cz), backward:column(cx, cz)
					if a.Class ~= b.Class or a.SurfaceY ~= b.SurfaceY or a.BedY ~= b.BedY then
						differing += 1
					end
				end)
				expect(columns).toBeGreaterThan(20000)
				expect(differing).toBe(0)
			end
		)

		t.test(
			"가상 입력: 계획 연산 뒤에 Air 상자(파냄)를 붙이면 그 자리가 비고, 앞에 두면 계획이 이긴다",
			function()
				local plan, result = getPlan(), getResult()
				-- 서쪽 육지 한가운데의 160 × 160 구덩이: 바닥 슬래브 윗면(SurfaceBottom)부터 지형 최고 윗면 위까지 판다
				local dig = {
					Kind = "Block",
					Phase = "Edge",
					Role = ROLE.Air,
					Min = { x = PIT_X, y = result.SurfaceBottom, z = PIT_Z },
					Max = { x = PIT_X + 160, y = simTop(), z = PIT_Z + 160 },
				}
				local base = opsInWindow(WINDOW)
				local digLast = table.clone(base)
				table.insert(digLast, dig)
				local digFirst = { dig }
				for _, op in base do
					table.insert(digFirst, op)
				end
				local last = windowSim(WINDOW, digLast)
				local first = windowSim(WINDOW, digFirst)
				local reference = windowSim(WINDOW, base)
				local inside = last:column(PIT_X + 100, PIT_Z + 100)
				-- 구덩이를 뒤에 파면 바닥 슬래브 윗면만 남고, 앞에 파면 계획 연산이 다시 채워 윗면이 GroundY + 그 자리의 높이다(점유 소수 ±0.02)
				expect(inside.SurfaceY).toBe(result.SurfaceBottom)
				local restored = first:column(PIT_X + 100, PIT_Z + 100)
				local untouched = reference:column(PIT_X + 100, PIT_Z + 100)
				expect(math.abs(restored.SurfaceY - oracleTop(restored.X, restored.Z)) <= 0.02).toBe(true)
				expect(restored.SurfaceY).toBe(untouched.SurfaceY)
				expect(restored.SurfaceY).toBeGreaterThan(plan.GroundY)
				-- 구덩이 밖은 그대로
				local outside = last:column(PIT_X + 1000, PIT_Z + 100)
				expect(outside.Class).toBe("Land")
				expect(outside.SurfaceY).toBe(reference:column(PIT_X + 1000, PIT_Z + 100).SurfaceY)
			end
		)

		t.test(
			"재생 순서가 바뀌어도 의미가 같은 입력(가상): Land 를 채운 뒤 Water 상자를 덮으면 물, 반대면 육지",
			function()
				local plan, result = getPlan(), getResult()
				local land = {
					Kind = "Block",
					Phase = "Surface",
					Role = ROLE.Land,
					Min = { x = PIT_X, y = result.SurfaceBottom, z = PIT_Z },
					Max = { x = PIT_X + 160, y = plan.GroundY, z = PIT_Z + 160 },
				}
				local water = {
					Kind = "Block",
					Phase = "Surface",
					Role = ROLE.Water,
					Min = { x = PIT_X, y = plan.WaterY - V, z = PIT_Z },
					Max = { x = PIT_X + 160, y = plan.WaterY, z = PIT_Z + 160 },
				}
				local dig = table.clone(land)
				dig.Role = ROLE.Air
				local box = { MinX = PIT_X, MaxX = PIT_X + 160, MinZ = PIT_Z, MaxZ = PIT_Z + 160 }
				-- 파냄(Air) → 채움(Water) 순서면 물이 남는다. 순서를 뒤집으면(채움 → 파냄) 비어 있다.
				expect(windowSim(box, { dig, water }, plan.GroundY):column(PIT_X + 100, PIT_Z + 100).Class).toBe(
					"Water"
				)
				expect(windowSim(box, { water, dig }, plan.GroundY):column(PIT_X + 100, PIT_Z + 100).Class).toBe(
					"Empty"
				)
			end
		)
	end)
end
