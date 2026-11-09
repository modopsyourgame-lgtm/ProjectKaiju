--!nonstrict
-- 3b단계 terrain-logic: 지형 연산을 VoxelSim 에 재생해서 계획(Plan)의 바다·강·육지와 맞는지 확인한다. 계약: docs/stages/stage-3b.md §3.1, §9.
-- 사양: "동쪽 바다, 큰 강, 지류 … 지형과 물은 Terrain API 로 만든다". 정답 = 이 파일이 직접 계산하는 해석식(Coast.depthAt·River.depthAt, 모듈과 따로).
--  · 재생 결과가 열 중심의 해석식과 정확히 같다(열 분류·수면·육지 윗면·바닥 높이).
--  · 20 studs 항행 격자(계획의 물 분류)와는 해상도가 달라서 불일치율 상한으로 비교한다(해안 램프·강둑 마른 바닥 띠와 격자 경계 띠는 제외).
--  · 균일 타일(Block) 안의 무작위 열이 전부 균일하다(강 폭 테이퍼 포함 — 안전 여유 판정의 정확성 증명).
--  · 연산 순서: 정방향·역방향 재생이 같고(겹치지 않는다), 가상으로 겹치게 하면 "뒤의 연산이 이긴다".
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")
local VoxelSim = require("../../support/VoxelSim")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Rng = t.load("shared/Util/Rng")
	local expect = t.expect
	local tcfg = MapBuild.Terrain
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
			Top = plan.GroundY,
			Downsample = downsample,
		})
		sim:replay(ops or result.Ops, chunk)
		return sim
	end

	local function getSim()
		return cached("terrainplan_sim8", function()
			return fullSim(8)
		end)
	end

	-- 점 (x, z) 가 속한 복셀 열 하나만 정확히(D = 1) 재생해서 읽는다(성긴 표본 시뮬레이터로는 좁은 강을 못 본다)
	local function exactColumn(x, z)
		local plan, result = getPlan(), getResult()
		local gx, gz = math.floor(x / V) * V, math.floor(z / V) * V
		local extent = { MinX = gx, MaxX = gx + V, MinZ = gz, MaxZ = gz + V }
		local sim = VoxelSim.new({ Extent = extent, Bottom = result.Bottom, Top = plan.GroundY, Downsample = 1 })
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
						if info.SurfaceY ~= plan.GroundY then
							table.insert(mismatches, "육지 윗면 ≠ GroundY: " .. cx .. "," .. cz)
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

		t.test("수면 = WaterY, 육지 윗면 = GroundY(전체에서 분류별 윗면 높이가 하나뿐)", function()
			local plan, sim = getPlan(), getSim()
			local waterTops, landTops = {}, {}
			sim:forEachColumn(function(cx, cz)
				local info = sim:column(cx, cz)
				if info.Class == "Water" then
					waterTops[info.SurfaceY] = true
				elseif info.Class == "Land" then
					landTops[info.SurfaceY] = true
				end
			end)
			expect(waterTops).toEqual({ [plan.WaterY] = true })
			expect(landTops).toEqual({ [plan.GroundY] = true })
		end)

		t.test(
			"바다 동쪽은 물: 해안에서 30 studs 넘게 동쪽(바다)이면 전부 Water, 깊은 바다 바닥 = GroundY - SeaDepth",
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

		t.test("강 중심선 위 열은 물이다(큰 강·지류의 모든 중심선 점)", function()
			local plan = getPlan()
			local checked = 0
			for _, river in plan.Terrain.Rivers do
				for i = 1, #river.Points - 1 do
					local a, b = river.Points[i], river.Points[i + 1]
					for step = 0, 10 do
						local u = step / 10
						local x, z = a.x + (b.x - a.x) * u, a.z + (b.z - a.z) * u
						local info = exactColumn(x, z)
						if info ~= nil then
							checked += 1
							expect(info.Class).toBe("Water")
						end
					end
				end
			end
			expect(checked).toBeGreaterThan(80)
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

			t.test(
				"전부 육지 타일 상자: 표본 열의 물 깊이가 전부 0(해안·강 폭 테이퍼 포함)",
				function()
					local result = getResult()
					local rng = Rng.new(7)
					local tiles, columns = 0, 0
					for _, op in result.Ops do
						if op.Kind == "Block" and op.Phase == "Surface" and op.Role == ROLE.Land then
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
							end
						end
					end
					expect(tiles).toBeGreaterThan(100)
					expect(columns).toBeGreaterThan(10000)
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

			t.test(
				"강 하구·합류점 근처 창(D=1 재생)에서 모든 열이 정답과 같다(균일 타일 판정이 강 가까이에서도 맞다)",
				function()
					local plan, result = getPlan(), getResult()
					-- 본류 하구(동쪽 끝) ~ 지류 합류점을 포함하는 창
					local window = { MinX = 1400, MaxX = 3000, MinZ = -1300, MaxZ = -100 }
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
					local sim =
						VoxelSim.new({ Extent = window, Bottom = result.Bottom, Top = plan.GroundY, Downsample = 1 })
					sim:replay(ops, chunk)
					local mismatches, water = 0, 0
					sim:forEachColumn(function(cx, cz)
						local info = sim:column(cx, cz)
						local want = expectedClass(oracleDepth(cx, cz))
						if want == "Water" then
							water += 1
						end
						if info.Class ~= want then
							mismatches += 1
						end
					end)
					expect(mismatches).toBe(0)
					expect(water).toBeGreaterThan(10000)
				end
			)
		end
	)

	t.describe("연산 순서: 파낸 뒤 채움 — 뒤의 연산이 앞의 연산을 이긴다", function()
		t.test(
			"연산은 서로 겹치지 않으므로 정방향 재생과 역방향 재생이 열마다 같다",
			function()
				local result = getResult()
				local reversed = {}
				for i = #result.Ops, 1, -1 do
					table.insert(reversed, result.Ops[i])
				end
				local forward = fullSim(16)
				local backward = fullSim(16, reversed)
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
			"가상 입력: 계획 연산 뒤에 Air 상자(파냄)를 붙이면 그 자리가 비고, 앞에 두면 계획이 이긴다",
			function()
				local plan, result = getPlan(), getResult()
				-- 서쪽 육지 한가운데(강·해안과 멀리)의 160 × 160 구덩이
				local dig = {
					Kind = "Block",
					Phase = "Edge",
					Role = ROLE.Air,
					Min = { x = -4000, y = result.SurfaceBottom, z = 4000 },
					Max = { x = -3840, y = plan.GroundY, z = 4160 },
				}
				local digLast = table.clone(result.Ops)
				table.insert(digLast, dig)
				local digFirst = { dig }
				for _, op in result.Ops do
					table.insert(digFirst, op)
				end
				local last = fullSim(8, digLast)
				local first = fullSim(8, digFirst)
				local reference = fullSim(8)
				-- 구덩이(SurfaceBottom ~ GroundY)를 뒤에 파면 바닥 슬래브 윗면만 남고, 앞에 파면 계획 연산이 다시 채워 윗면이 GroundY 다
				expect(last:column(-3900, 4100).SurfaceY).toBe(result.SurfaceBottom)
				expect(first:column(-3900, 4100).SurfaceY).toBe(plan.GroundY)
				expect(reference:column(-3900, 4100).SurfaceY).toBe(plan.GroundY)
				-- 구덩이 밖은 그대로
				expect(last:column(-3000, 4100).Class).toBe("Land")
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
					Min = { x = -4000, y = result.SurfaceBottom, z = 4000 },
					Max = { x = -3840, y = plan.GroundY, z = 4160 },
				}
				local water = {
					Kind = "Block",
					Phase = "Surface",
					Role = ROLE.Water,
					Min = { x = -4000, y = plan.WaterY - V, z = 4000 },
					Max = { x = -3840, y = plan.WaterY, z = 4160 },
				}
				local dig = table.clone(land)
				dig.Role = ROLE.Air
				-- 파냄(Air) → 채움(Water) 순서면 물이 남는다. 순서를 뒤집으면(채움 → 파냄) 비어 있다.
				expect(fullSim(8, { dig, water }):column(-3900, 4100).Class).toBe("Water")
				expect(fullSim(8, { water, dig }):column(-3900, 4100).Class).toBe("Empty")
			end
		)
	end)
end
