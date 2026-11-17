--!nonstrict
-- 3b단계 terrain-logic: TerrainPlan(지형 연산 목록·복셀 내용). 계약: docs/stages/stage-3b.md §3.1, 결정 D-071.
-- 사양: "지형과 물은 Terrain API로 생성하는 스크립트로 만들고, 시드를 고정해 다시 실행해도 같은 결과가 나오게 한다."
-- 여기서는 연산 목록의 구조(Block + Voxels, 복셀 정렬, 비겹침, 순서, 상한, 결정성)와 입력 검증, 복셀 바이트 인코딩을 확인한다.
-- 연산을 실제로 재생해서 Plan 의 바다·강·육지와 맞는지는 terrainplan_voxelsim.spec, 핵심 줄을 망가뜨리면 잡히는지는 terrain_mutation.spec.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local PlanHash = t.load("shared/Logic/PlanHash")
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")
	local MapBuild = t.load("shared/Config/MapBuild")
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

	-- 기본 설정 계획의 지형 결과(이 파일 안에서 한 번만 만든다)
	local function getResult()
		local plan = getPlan()
		return cached("terrainplan_result", function()
			return TerrainPlan.build(tcfg, plan, Kit)
		end)
	end

	local function with(source, changes)
		local copy = table.clone(source)
		for key, value in changes do
			copy[key] = value
		end
		return copy
	end

	-- 손으로 계산할 수 있는 작은 세계: 해안선 x = 0(동쪽이 바다), 강 없음, 해안 램프 16, 바다 깊이 16 → 깊이 = 해안까지 거리(최대 16)
	local function miniPlan(size)
		local mapCfg = {
			Size = size,
			Coast = { Points = { { X = 0.5, Z = 0 }, { X = 0.5, Z = 1 } }, SeaDepth = 16, ShoreRampWidth = 16 },
		}
		return {
			Hash = "0123456789abcdef",
			Size = size,
			GroundY = 20,
			WaterY = 16,
			Terrain = {
				HeightFn = { Kind = "Flat", Y = 20 },
				Coast = Kit.Coast.build(mapCfg),
				Rivers = {},
				Water = { BedStep = 0.5 },
			},
		}
	end

	-- chunkData 의 (ix, iy, iz) 칸(1-기반): 역할, 점유 바이트
	local function cellAt(data, dims, ix, iy, iz)
		local index = ((ix - 1) * dims.ny + (iy - 1)) * dims.nz + iz
		return string.byte(data.Mat, index), string.byte(data.Occ, index)
	end

	local function overlaps(a, b)
		local amin, amax, bmin, bmax = a.Min, a.Max, b.Min, b.Max
		return amin.x < bmax.x
			and bmin.x < amax.x
			and amin.y < bmax.y
			and bmin.y < amax.y
			and amin.z < bmax.z
			and bmin.z < amax.z
	end

	-- Voxels 연산의 Max(= Min + Dims × 복셀 크기)
	local function boxOf(op)
		if op.Kind == "Block" then
			return op
		end
		return {
			Min = op.Min,
			Max = {
				x = op.Min.x + op.Dims.nx * V,
				y = op.Min.y + op.Dims.ny * V,
				z = op.Min.z + op.Dims.nz * V,
			},
		}
	end

	t.describe("지형과 물은 Terrain API 연산(Block + Voxels)으로 만든다", function()
		t.test("기본 설정 계획에서 연산은 Block 과 Voxels 두 종류뿐이고 둘 다 있다", function()
			local result = getResult()
			local blocks, voxels = 0, 0
			for _, op in result.Ops do
				if op.Kind == "Block" then
					blocks += 1
					expect(op.Role == ROLE.Land or op.Role == ROLE.Bed or op.Role == ROLE.Water).toBe(true)
				else
					expect(op.Kind).toBe("Voxels")
					voxels += 1
				end
			end
			expect(blocks).toBeGreaterThan(0)
			expect(voxels).toBeGreaterThan(0)
			expect(result.Stats.Blocks).toBe(blocks)
			expect(result.Stats.VoxelChunks).toBe(voxels)
			expect(result.Stats.Ops).toBe(#result.Ops)
		end)

		t.test(
			"결과 머리: 계획 해시·복셀 크기·바닥·지표층 바닥(최대 깊이 아래 한 층 더)",
			function()
				local plan, result = getPlan(), getResult()
				expect(result.PlanHash).toBe(plan.Hash)
				expect(result.VoxelSize).toBe(4)
				expect(result.Bottom).toBe(plan.GroundY - tcfg.LandThickness)
				-- 바다·강 최대 깊이 = 60 → 바닥 높이 -40 → 복셀 배수로 내린 값 - 한 층 = -44
				local maxDepth = cfg.Coast.SeaDepth
				expect(maxDepth).toBe(60)
				expect(result.SurfaceBottom).toBe(plan.GroundY - maxDepth - V)
				expect(result.SurfaceBottom % V).toBe(0)
				expect(result.SurfaceBottom).toBeGreaterThanOrEqual(result.Bottom)
			end
		)

		t.test(
			"Stats: Phase 별 개수 합 = 전체, 균일 타일(육지·바다)과 경계 타일이 모두 있다",
			function()
				local stats = getResult().Stats
				expect(stats.ByPhase.Base + stats.ByPhase.Surface + stats.ByPhase.Edge).toBe(stats.Ops)
				expect(stats.ByPhase.Edge).toBe(stats.VoxelChunks)
				expect(stats.EdgeTiles).toBe(stats.VoxelChunks)
				expect(stats.UniformLandTiles).toBeGreaterThan(0)
				expect(stats.UniformSeaTiles).toBeGreaterThan(0)
				expect(stats.EdgeTiles).toBeGreaterThan(0)
			end
		)

		t.test(
			"바다 균일 타일은 Bed 상자(바닥 쪽)와 Water 상자(수면 WaterY 까지) 한 쌍이다",
			function()
				local plan, result = getPlan(), getResult()
				local beds, waters = 0, 0
				for _, op in result.Ops do
					if op.Kind == "Block" and op.Role == ROLE.Bed then
						beds += 1
						expect(op.Min.y).toBe(result.SurfaceBottom)
						expect(op.Max.y).toBe(plan.GroundY - cfg.Coast.SeaDepth)
					elseif op.Kind == "Block" and op.Role == ROLE.Water then
						waters += 1
						expect(op.Min.y).toBe(plan.GroundY - cfg.Coast.SeaDepth)
						expect(op.Max.y).toBe(plan.WaterY)
					end
				end
				expect(beds).toBeGreaterThan(0)
				expect(waters).toBe(beds)
			end
		)

		t.test(
			"육지 균일 타일 상자의 윗면 = GroundY, 바닥 슬래브는 Land 이고 SurfaceBottom 에서 끝난다",
			function()
				local plan, result = getPlan(), getResult()
				local lands, bases = 0, 0
				for _, op in result.Ops do
					if op.Kind == "Block" and op.Phase == "Surface" and op.Role == ROLE.Land then
						lands += 1
						expect(op.Max.y).toBe(plan.GroundY)
						expect(op.Min.y).toBe(result.SurfaceBottom)
					elseif op.Phase == "Base" then
						bases += 1
						expect(op.Kind).toBe("Block")
						expect(op.Role).toBe(ROLE.Land)
						expect(op.Min.y >= result.Bottom and op.Max.y <= result.SurfaceBottom).toBe(true)
					end
				end
				expect(lands).toBeGreaterThan(0)
				expect(bases).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("시드를 고정해 다시 실행해도 같은 결과(결정성)", function()
		t.test("같은 계획·설정 → 같은 연산 배열(순서까지)과 같은 Stats", function()
			local plan = getPlan()
			local again = TerrainPlan.build(tcfg, plan, Kit)
			expect(again).toEqual(getResult())
		end)

		t.test("입력(계획)을 바꾸지 않는다: 만든 뒤에도 계획 해시가 그대로다", function()
			local plan = getPlan()
			TerrainPlan.build(tcfg, plan, Kit)
			expect(PlanHash.of(plan)).toBe(plan.Hash)
		end)

		t.test("step 콜백은 여러 번 불리고(시간 분할용) 결과를 바꾸지 않는다", function()
			local count = 0
			local result = TerrainPlan.build(tcfg, getPlan(), Kit, function()
				count += 1
			end)
			expect(count).toBeGreaterThan(100)
			expect(result).toEqual(getResult())
		end)

		t.test(
			"같은 시드(같은 해시) → 같은 연산, 다른 시드 → 해시가 달라 결과의 PlanHash 도 다르고 연산도 다르다(해안 흔들림이 시드로 정해진다)",
			function()
				local fast = TestConfig.fast()
				local a = MapPlan.build(fast, { Kit = Kit })
				local a2 = MapPlan.build(TestConfig.withSeed(fast, fast.Seed), { Kit = Kit })
				local b = MapPlan.build(TestConfig.withSeed(fast, fast.Seed + 1), { Kit = Kit })
				local resultA = TerrainPlan.build(tcfg, a, Kit)
				local resultA2 = TerrainPlan.build(tcfg, a2, Kit)
				local resultB = TerrainPlan.build(tcfg, b, Kit)
				-- 같은 시드: 계획 해시도 연산 배열(순서까지)도 같다
				expect(resultA2.PlanHash).toBe(resultA.PlanHash)
				expect(resultA2.Ops).toEqual(resultA.Ops)
				-- D-377: 해안선(동·남쪽 해안·내해·섬)이 불규칙해서(Config.Map.Coast.Jitter) 모양이 시드로 정해진다. 다른 시드 = 다른 해안 = 다른 연산
				-- (옛 맵은 해안·강이 사양 좌표라 시드와 무관해 연산 배열이 같았다)
				expect(resultA.PlanHash).never.toBe(resultB.PlanHash)
				expect(resultA.Ops).never.toEqual(resultB.Ops)
			end
		)

		t.test("해안선이 달라지면(다른 계획) 연산도 달라진다", function()
			local plan = getPlan()
			local points = {}
			for _, point in plan.Terrain.Coast.Points do
				table.insert(points, { x = point.x - 400, z = point.z })
			end
			local moved = with(plan, {
				Terrain = with(plan.Terrain, { Coast = with(plan.Terrain.Coast, { Points = points }) }),
			})
			expect(TerrainPlan.build(tcfg, moved, Kit).Ops).never.toEqual(getResult().Ops)
		end)
	end)

	t.describe("연산 수·칸 수 상한과 복셀 정렬", function()
		t.test(
			"연산 수 ≤ MaxOps, Voxels 칸 수 합계 ≤ MaxVoxelCells(Stats 와 실제 합이 같다)",
			function()
				local result = getResult()
				expect(#result.Ops).toBeLessThanOrEqual(tcfg.MaxOps)
				local cells = 0
				for _, op in result.Ops do
					if op.Kind == "Voxels" then
						cells += op.Dims.nx * op.Dims.ny * op.Dims.nz
					end
				end
				expect(cells).toBe(result.Stats.VoxelCells)
				expect(cells).toBeLessThanOrEqual(tcfg.MaxVoxelCells)
			end
		)

		t.test(
			"모든 경계가 복셀(4) 정렬, 상자는 비어 있지 않고 한 변 ≤ MaxBlockSize, Voxels 한 변 ≤ ChunkColumns",
			function()
				local plan, result = getPlan(), getResult()
				local half = plan.Size / 2
				for _, op in result.Ops do
					local box = boxOf(op)
					for _, axis in { "x", "y", "z" } do
						expect(box.Min[axis] % V).toBe(0)
						expect(box.Max[axis] % V).toBe(0)
						expect(box.Max[axis] > box.Min[axis]).toBe(true)
						if op.Kind == "Block" then
							expect(box.Max[axis] - box.Min[axis]).toBeLessThanOrEqual(tcfg.MaxBlockSize)
						end
					end
					expect(box.Min.x >= -half and box.Max.x <= half).toBe(true)
					expect(box.Min.z >= -half and box.Max.z <= half).toBe(true)
					expect(box.Min.y >= result.Bottom and box.Max.y <= plan.GroundY).toBe(true)
					if op.Kind == "Voxels" then
						expect(op.Dims.nx).toBeLessThanOrEqual(tcfg.ChunkColumns)
						expect(op.Dims.nz).toBeLessThanOrEqual(tcfg.ChunkColumns)
						expect(op.Min.y).toBe(result.SurfaceBottom)
						expect(op.Min.y + op.Dims.ny * V).toBe(plan.GroundY)
					end
				end
			end
		)

		t.test(
			"연산끼리 겹치지 않고(두 곳에 쓰지 않는다) 지도 전체와 바닥 슬래브를 빈틈없이 덮는다",
			function()
				local plan, result = getPlan(), getResult()
				local boxes = {}
				for _, op in result.Ops do
					table.insert(boxes, boxOf(op))
				end
				for i = 1, #boxes do
					for j = i + 1, #boxes do
						if overlaps(boxes[i], boxes[j]) then
							error("연산 " .. i .. " 과 " .. j .. " 가 겹친다")
						end
					end
				end
				-- 바닥 슬래브와 지표층(바닥 = SurfaceBottom 에서 시작하는 상자) 의 평면 넓이 합 = 지도 넓이
				local base, surface = 0, 0
				for _, op in result.Ops do
					local box = boxOf(op)
					local area = (box.Max.x - box.Min.x) * (box.Max.z - box.Min.z)
					if op.Phase == "Base" then
						base += area
					elseif box.Min.y == result.SurfaceBottom then
						surface += area
					end
				end
				expect(base).toBe(plan.Size * plan.Size)
				expect(surface).toBe(plan.Size * plan.Size)
			end
		)

		t.test(
			"출력 순서: Phase(Base → Surface → Edge) → z → x → y 로 엄격히 증가한다",
			function()
				local rank = { Base = 1, Surface = 2, Edge = 3 }
				local ops = getResult().Ops
				for i = 2, #ops do
					local a, b = ops[i - 1], ops[i]
					expect(rank[a.Phase] <= rank[b.Phase]).toBe(true)
					if a.Phase == b.Phase then
						local ka = { a.Min.z, a.Min.x, a.Min.y }
						local kb = { b.Min.z, b.Min.x, b.Min.y }
						local less = false
						for k = 1, 3 do
							if ka[k] ~= kb[k] then
								less = ka[k] < kb[k]
								break
							end
						end
						expect(less).toBe(true)
					end
				end
			end
		)
	end)

	t.describe("입력 검증 오류(메시지에 고칠 Config 키)", function()
		local function buildWith(plan, config)
			return function()
				TerrainPlan.build(config or tcfg, plan or getPlan(), Kit)
			end
		end

		t.test("GroundY 가 복셀 크기의 배수가 아니면 오류(Config.Map.GroundY)", function()
			expect(buildWith(with(getPlan(), { GroundY = 21 }))).toThrow("Config.Map.GroundY")
		end)

		t.test("WaterY 가 복셀 크기의 배수가 아니면 오류(Config.Map.WaterDrop)", function()
			expect(buildWith(with(getPlan(), { WaterY = 17 }))).toThrow("Config.Map.WaterDrop")
		end)

		t.test("WaterY 가 GroundY 보다 높으면 오류", function()
			expect(buildWith(with(getPlan(), { WaterY = 24 }))).toThrow("WaterDrop")
		end)

		t.test("Coast.SeaDepth 가 복셀 크기의 배수가 아니면 오류(Config.Map.Coast.SeaDepth)", function()
			local plan = getPlan()
			local terrain = with(plan.Terrain, { Coast = with(plan.Terrain.Coast, { SeaDepth = 61 }) })
			expect(buildWith(with(plan, { Terrain = terrain }))).toThrow("Config.Map.Coast.SeaDepth")
		end)

		t.test("LandThickness 가 최대 깊이 + 2 × 복셀 크기보다 작으면 오류(LandThickness)", function()
			expect(buildWith(nil, with(tcfg, { LandThickness = 64 }))).toThrow("LandThickness")
			-- 경계값: 정확히 최대 깊이 + 2 × 복셀 크기(68)는 통과
			expect(buildWith(nil, with(tcfg, { LandThickness = 68 }))).never.toThrow()
		end)

		t.test(
			"MaxBlockSize 가 BlockTile 보다 크거나 복셀 크기의 배수가 아니면 오류(MaxBlockSize)",
			function()
				expect(buildWith(nil, with(tcfg, { MaxBlockSize = tcfg.BlockTile + V }))).toThrow("MaxBlockSize")
				expect(buildWith(nil, with(tcfg, { MaxBlockSize = 510 }))).toThrow("MaxBlockSize")
			end
		)

		t.test("BlockTile·ChunkColumns·ClassifyMargin·VoxelSize 가 잘못되면 오류", function()
			expect(buildWith(nil, with(tcfg, { BlockTile = 510 }))).toThrow("BlockTile")
			expect(buildWith(nil, with(tcfg, { ChunkColumns = 0 }))).toThrow("ChunkColumns")
			expect(buildWith(nil, with(tcfg, { ClassifyMargin = -1 }))).toThrow("ClassifyMargin")
			expect(buildWith(nil, with(tcfg, { VoxelSize = 3 }))).toThrow("VoxelSize")
		end)

		t.test("HeightFn 이 Flat 이 아니면 오류(기복은 아직 없다)", function()
			local plan = getPlan()
			local terrain = with(plan.Terrain, { HeightFn = { Kind = "Hills", Y = plan.GroundY } })
			expect(buildWith(with(plan, { Terrain = terrain }))).toThrow("HeightFn")
		end)

		t.test(
			"연산 수가 MaxOps 를 넘으면 오류, 칸 수가 MaxVoxelCells 를 넘으면 오류(경계값 포함)",
			function()
				local result = getResult()
				expect(buildWith(nil, with(tcfg, { MaxOps = #result.Ops - 1 }))).toThrow("MaxOps")
				expect(buildWith(nil, with(tcfg, { MaxOps = #result.Ops }))).never.toThrow()
				expect(buildWith(nil, with(tcfg, { MaxVoxelCells = result.Stats.VoxelCells - 1 }))).toThrow(
					"MaxVoxelCells"
				)
				expect(buildWith(nil, with(tcfg, { MaxVoxelCells = result.Stats.VoxelCells }))).never.toThrow()
			end
		)

		t.test("chunkData 는 Voxels 연산이 아니면 오류다", function()
			local block = getResult().Ops[1]
			expect(function()
				TerrainPlan.chunkData(tcfg, getPlan(), Kit, block)
			end).toThrow("Voxels")
		end)
	end)

	t.describe("복셀 내용(chunkData): 열 중심에서 해석식을 직접 평가", function()
		-- 해안선 x = 0, 깊이 = 해안 거리(최대 16), GroundY 20, WaterY 16 → SurfaceBottom = 0, 층 5개(y 0~20)
		local plan = miniPlan(1024)
		local dims = { nx = 4, ny = 5, nz = 4 }
		local function chunkAt(minX)
			return TerrainPlan.chunkData(
				tcfg,
				plan,
				Kit,
				{ Kind = "Voxels", Phase = "Edge", Min = { x = minX, y = 0, z = -8 }, Dims = dims }
			)
		end
		local AIR, LAND, BED, WATER = ROLE.Air, ROLE.Land, ROLE.Bed, ROLE.Water

		-- 열 하나(iz = 1)의 층별 (역할, 점유 바이트)
		local function columnOf(data, ix)
			local column = {}
			for iy = 1, dims.ny do
				local role, byte = cellAt(data, dims, ix, iy, 1)
				table.insert(column, { role, byte })
			end
			return column
		end

		t.test(
			"바이트 길이 = 칸 수, 칸 순서는 x 바깥 → y → z 안쪽(1-기반 ((ix-1)·ny+(iy-1))·nz+iz)",
			function()
				local data = chunkAt(-8)
				expect(#data.Mat).toBe(dims.nx * dims.ny * dims.nz)
				expect(#data.Occ).toBe(#data.Mat)
				-- 열 x = -6, -2 는 육지(해안 x = 0 의 서쪽), 2, 6 은 바다 → x 가 바뀔 때만 역할이 달라진다(z 방향은 같다)
				for iz = 1, dims.nz do
					expect(cellAt(data, dims, 1, 1, iz)).toBe(LAND)
					expect(cellAt(data, dims, 4, 1, iz)).toBe(BED)
				end
			end
		)

		t.test("육지 열: 윗면 GroundY(20)까지 Land 점유 1, 전부 불투명", function()
			local data = chunkAt(-8)
			for ix = 1, 2 do
				for _, cell in columnOf(data, ix) do
					expect(cell).toEqual({ LAND, 255 })
				end
			end
		end)

		t.test(
			"해안 바로 옆(깊이 2): 바닥 높이 18 → 윗층이 Bed 점유 0.5(128), 수면(16) 위에 물이 없는 마른 바닥",
			function()
				local column = columnOf(chunkAt(-8), 3) -- x = 2, 깊이 2
				expect(column).toEqual({ { BED, 255 }, { BED, 255 }, { BED, 255 }, { BED, 255 }, { BED, 128 } })
			end
		)

		t.test(
			"깊이 6(WaterDrop 4 보다 깊다): 바닥 14, 수면 바로 아래 층이 물(그 위에 물 층이 없으니 층 전체가 물), 위는 Air",
			function()
				local column = columnOf(chunkAt(-8), 4) -- x = 6, 깊이 6
				expect(column).toEqual({ { BED, 255 }, { BED, 255 }, { BED, 255 }, { WATER, 255 }, { AIR, 0 } })
			end
		)

		t.test(
			"깊이 10·14·16: 바닥을 가로지르는 층은 Bed 부분 점유, 그 위는 WaterY(16)까지 Water, 위는 Air",
			function()
				local data = chunkAt(8) -- x = 10, 14, 18, 22 → 깊이 10, 14, 16, 16
				expect(columnOf(data, 1)).toEqual({
					{ BED, 255 },
					{ BED, 255 },
					{ BED, 128 },
					{ WATER, 255 },
					{ AIR, 0 },
				})
				expect(columnOf(data, 2)).toEqual({
					{ BED, 255 },
					{ BED, 128 },
					{ WATER, 255 },
					{ WATER, 255 },
					{ AIR, 0 },
				})
				expect(columnOf(data, 3)).toEqual({
					{ BED, 255 },
					{ WATER, 255 },
					{ WATER, 255 },
					{ WATER, 255 },
					{ AIR, 0 },
				})
				expect(columnOf(data, 4)).toEqual(columnOf(data, 3)) -- 바다 최대 깊이 16 이상은 같다
			end
		)

		t.test("같은 입력 → 같은 바이트(결정적), 입력 연산을 바꾸지 않는다", function()
			local op =
				{ Kind = "Voxels", Phase = "Edge", Min = { x = -8, y = 0, z = -8 }, Dims = { nx = 4, ny = 5, nz = 4 } }
			local a = TerrainPlan.chunkData(tcfg, plan, Kit, op)
			local b = TerrainPlan.chunkData(tcfg, plan, Kit, op)
			expect(a.Mat).toBe(b.Mat)
			expect(a.Occ).toBe(b.Occ)
			expect(op.Min).toEqual({ x = -8, y = 0, z = -8 })
			expect(op.Dims).toEqual({ nx = 4, ny = 5, nz = 4 })
		end)

		t.test("정렬되지 않은 Min 이나 0 이하 Dims 는 오류", function()
			expect(function()
				TerrainPlan.chunkData(
					tcfg,
					plan,
					Kit,
					{ Kind = "Voxels", Phase = "Edge", Min = { x = -7, y = 0, z = -8 }, Dims = dims }
				)
			end).toThrow("Min.x")
			expect(function()
				TerrainPlan.chunkData(tcfg, plan, Kit, {
					Kind = "Voxels",
					Phase = "Edge",
					Min = { x = -8, y = 0, z = -8 },
					Dims = { nx = 0, ny = 5, nz = 4 },
				})
			end).toThrow("Dims.nx")
		end)

		t.test(
			"작은 세계 전체를 만들면 균일 육지·바다 타일과 해안 경계 Voxels 가 모두 생긴다",
			function()
				local result = TerrainPlan.build(tcfg, plan, Kit)
				expect(result.SurfaceBottom).toBe(0)
				expect(result.Bottom).toBe(-60)
				expect(result.Stats.UniformLandTiles).toBeGreaterThan(0)
				expect(result.Stats.UniformSeaTiles).toBeGreaterThan(0)
				expect(result.Stats.EdgeTiles).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("columnDepth: 열의 물 깊이(0 = 육지) 정답 질의", function()
		-- 해안이 불규칙해서(Config.Map.Coast.Jitter) 해안선은 비스듬하다: x 를 해안 x 에서 일정하게 띄우면 "해안까지 거리"가 달라진다.
		-- 그래서 z 를 고정하고 동쪽 해안에서 바다 쪽으로 이분 탐색해 부호 거리가 sd 인 열을 찾는다.
		local function eastColumnAt(coast, z, sd)
			local shore = Kit.Coast.shoreX(coast, z)
			local lo, hi = shore - 50, shore + 600 -- lo 는 육지(부호 거리 < sd), hi 는 바다(부호 거리 > sd)
			for _ = 1, 60 do
				local mid = (lo + hi) / 2
				if Kit.Coast.signedDistance(coast, mid, z) < sd then
					lo = mid
				else
					hi = mid
				end
			end
			return (lo + hi) / 2
		end

		t.test("육지 열 0, 해안 램프는 거리에 비례, 바다 최대 깊이에서 멈춘다", function()
			local plan = getPlan()
			local coast = plan.Terrain.Coast
			-- z = 0 의 동쪽 해안(강·섬·만과 멀다)
			local z = 0
			local shore = Kit.Coast.shoreX(coast, z)
			expect(TerrainPlan.columnDepth(plan, Kit, shore - 50, z)).toBe(0)
			local ramp = cfg.Coast.ShoreRampWidth
			local sea = cfg.Coast.SeaDepth
			expect(TerrainPlan.columnDepth(plan, Kit, eastColumnAt(coast, z, ramp / 2), z)).toBeNear(sea / 2, 1e-6)
			expect(TerrainPlan.columnDepth(plan, Kit, eastColumnAt(coast, z, ramp / 4), z)).toBeNear(sea / 4, 1e-6)
			expect(TerrainPlan.columnDepth(plan, Kit, eastColumnAt(coast, z, ramp * 2), z)).toBe(sea)
		end)

		t.test(
			"새 맵(D-377): 남쪽 바다·내해(만)는 바다 깊이, 섬 안은 육지(0), 섬 둘레는 바다 쪽으로 깊어진다",
			function()
				local plan = getPlan()
				local coast = plan.Terrain.Coast
				local sea = cfg.Coast.SeaDepth
				local function world(nx, nz)
					return (nx - 0.5) * cfg.Size, (nz - 0.5) * cfg.Size
				end
				-- 남쪽 바다 한가운데(해안 z 0.88 에서 700 studs, 램프 200 보다 멀다)
				local sx, sz = world(0.3, 0.95)
				expect(Kit.Coast.isSea(coast, sx, sz)).toBe(true)
				expect(TerrainPlan.columnDepth(plan, Kit, sx, sz)).toBe(sea)
				-- 내해(만) 안쪽: 만 머리(0.52, 0.50) 남쪽 1500 studs, 양쪽 둑에서 600 studs 넘게 떨어진 곳
				local bx, bz = world(0.52, 0.65)
				expect(Kit.Coast.seaRegion(coast, bx, bz)).toBe("Bay")
				expect(TerrainPlan.columnDepth(plan, Kit, bx, bz)).toBe(sea)
				-- 섬 안(중형 섬 IslandE 의 중심)은 육지: 깊이 0
				local ix, iz = world(0.92, 0.62)
				expect(Kit.Coast.islandAt(coast, ix, iz)).toBe("IslandE")
				expect(TerrainPlan.columnDepth(plan, Kit, ix, iz)).toBe(0)
				-- 섬 둘레: 섬 중심에서 북쪽(탁 트인 바다 쪽)으로 가면서 처음 바다가 되는 곳 바로 밖은 얕고(램프), 램프 폭의 두 배를 나가면 최대 깊이
				local edgeZ = iz
				while Kit.Coast.islandAt(coast, ix, edgeZ) ~= nil do
					edgeZ -= 1
				end
				local shallow = TerrainPlan.columnDepth(plan, Kit, ix, edgeZ - 4)
				expect(shallow).toBeGreaterThan(0)
				expect(shallow).toBeLessThan(sea / 2)
				expect(TerrainPlan.columnDepth(plan, Kit, ix, edgeZ - 4 - cfg.Coast.ShoreRampWidth * 2)).toBe(sea)
			end
		)

		t.test("강 안은 Coast 가 육지여도 깊이 > 0(최소 BedStep), 강 밖은 0", function()
			local plan = getPlan()
			local main = plan.Terrain.Rivers[1]
			local mid = main.Points[4]
			local depth = TerrainPlan.columnDepth(plan, Kit, mid.x, mid.z)
			expect(depth).toBeGreaterThanOrEqual(plan.Terrain.Water.BedStep)
			expect(depth).toBeNear(
				Kit.River.depthAt(plan.Terrain.Rivers, mid.x, mid.z, plan.Terrain.Water.BedStep),
				1e-9
			)
			expect(TerrainPlan.columnDepth(plan, Kit, mid.x, mid.z + 2000)).toBe(0)
		end)
	end)

	t.describe("성능 목표(Lune, 기본 설정)", function()
		t.test("build ≤ 5 초, chunkData 한 개 ≤ 100 ms", function()
			local plan, result = getPlan(), getResult()
			local startedAt = os.clock()
			TerrainPlan.build(tcfg, plan, Kit)
			expect(os.clock() - startedAt).toBeLessThan(5)
			local worst = 0
			for _, op in result.Ops do
				if op.Kind == "Voxels" then
					local chunkStart = os.clock()
					TerrainPlan.chunkData(tcfg, plan, Kit, op)
					worst = math.max(worst, os.clock() - chunkStart)
				end
			end
			expect(worst).toBeLessThan(0.1)
		end)
	end)
end
