--!nonstrict
-- 3b단계 terrain-logic: TerrainPlan(지형 연산 목록·복셀 내용). 계약: docs/stages/stage-3b.md §3.1, 결정 D-071, 2단계 높이 지형 D-377.
-- 사양: "지형과 물은 Terrain API로 생성하는 스크립트로 만들고, 시드를 고정해 다시 실행해도 같은 결과가 나오게 한다."
-- 여기서는 연산 목록의 구조(Block + Voxels, 복셀 정렬, 비겹침·열마다 빈틈없는 쌓임, 순서, 상한, 결정성)와 입력 검증, 복셀 바이트 인코딩을 확인한다.
-- 높이 지형(D-377 2단계): 육지 열 윗면 = GroundY + 높이 격자(쌍선형), 물 바닥 아래 BedThickness 만 Bed 이고 그 아래는 Land 고체, 평탄(4 배수) 타일은 Block 1개 /
-- 기복 타일은 Block + 밴드 Voxels. 이 파일은 정답(격자 쌍선형 보간·깊이 해석식)을 모듈과 따로 계산해서 비교한다.
-- 연산을 실제로 재생해서 Plan 의 바다·강·육지와 맞는지는 terrainplan_voxelsim.spec, 핵심 줄을 망가뜨리면 잡히는지는 terrain_mutation.spec.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")
local VoxelSim = require("../../support/VoxelSim")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local PlanHash = t.load("shared/Logic/PlanHash")
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")
	local MapHeight = t.load("shared/Logic/MapHeight")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Rng = t.load("shared/Util/Rng")
	local expect = t.expect
	-- D-405: 눈선(SnowLine)이 없는 설정으로 본다 — 이 시험들은 Land 상자·칸 구조를 검사하고 눈 규칙은 terrain_snow.spec 이 따로 본다(옛 배치의 높은 산이 눈선 260 을 넘어 상자가 둘로 나뉘는 것을 피한다).
	local tcfg = table.clone(MapBuild.Terrain)
	tcfg.SnowLine = nil
	local cfg = TestConfig.default()
	local V = tcfg.VoxelSize
	local BED_THICK = tcfg.BedThickness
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

	----------------------------------------------------------------------
	-- 정답 계산(모듈과 별개): 격자 쌍선형, 물 깊이 해석식
	----------------------------------------------------------------------
	local function gridCell(grid, col, row)
		col, row = math.clamp(col, 0, grid.Cols - 1), math.clamp(row, 0, grid.Rows - 1)
		local at = (row * grid.Cols + col) * 2 + 1
		return (string.byte(grid.Data, at) + string.byte(grid.Data, at + 1) * 256) * grid.Unit
	end

	-- 점 (x, z) 의 지면 높이(GroundY 기준): 칸 중심 사이 쌍선형 보간을 uint16 바이트에서 직접 읽어 계산한다
	local function gridHeight(grid, x, z)
		local fx = (x - grid.OriginX) / grid.CellSize - 0.5
		local fz = (z - grid.OriginZ) / grid.CellSize - 0.5
		local c0, r0 = math.floor(fx), math.floor(fz)
		local tx, tz = fx - c0, fz - r0
		local top = gridCell(grid, c0, r0) * (1 - tx) + gridCell(grid, c0 + 1, r0) * tx
		local bottom = gridCell(grid, c0, r0 + 1) * (1 - tx) + gridCell(grid, c0 + 1, r0 + 1) * tx
		return top * (1 - tz) + bottom * tz
	end

	-- 열 (x, z) 의 육지 윗면 y(물 열에서는 "그 자리가 육지였다면"의 값)
	local function landTopOf(plan, x, z)
		local grid = plan.Terrain.Height
		if grid == nil then
			return plan.GroundY
		end
		return plan.GroundY + gridHeight(grid, x, z)
	end

	-- 열 (x, z) 의 물 깊이(0 = 육지): Coast·River 해석식(모듈의 columnDepth 를 쓰지 않는다)
	local function depthOf(plan, x, z)
		local coast = Kit.Coast.depthAt(plan.Terrain.Coast, x, z)
		local water = plan.Terrain.Water
		local river =
			Kit.River.depthAt(plan.Terrain.Rivers, x, z, if type(water) == "table" then water.BedStep else nil)
		return math.max(coast, river)
	end

	-- 열의 "가장 높은 것"의 y: 육지면 윗면, 물이면 수면(마른 바닥이면 바닥 윗면)
	local function surfaceOf(plan, x, z)
		local depth = depthOf(plan, x, z)
		if depth == 0 then
			return landTopOf(plan, x, z)
		end
		return math.max(plan.GroundY - depth, plan.WaterY)
	end

	local function ceilTo(value, unit)
		return math.ceil(value / unit - 1e-9) * unit
	end

	local function centerOf(value)
		return math.floor(value / V) * V + V / 2
	end

	-- 해안선 x = 0(동쪽이 바다), 강 없음, 해안 램프 16, 바다 깊이 16 → 깊이 = 해안까지 거리(최대 16). 높이 격자는 선택(heightGrid).
	local function miniPlan(size, heightGrid)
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
				Height = heightGrid,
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

	-- 같은 평면 범위(x·z)에서 y 가 딱 이어지는 Voxels 연산이 있는가를 찾는 색인: "minX,minZ,maxX,maxZ,minY" → 연산
	local function voxelsIndex(ops)
		local index = {}
		for _, op in ops do
			if op.Kind == "Voxels" then
				local box = boxOf(op)
				index[string.format("%d,%d,%d,%d,%d", box.Min.x, box.Min.z, box.Max.x, box.Max.z, box.Min.y)] = op
			end
		end
		return index
	end

	-- Land 상자 위에 같은 평면 범위의 Voxels 연산이 이어져 있으면 "밴드 타일 아래를 메우는 상자"
	local function voxelsAbove(index, block)
		return index[string.format("%d,%d,%d,%d,%d", block.Min.x, block.Min.z, block.Max.x, block.Max.z, block.Max.y)]
	end

	-- 칸 하나의 기대값(육지 열: 윗면 top): 점유 소수까지(바이트 인코딩은 round(점유 × 255))
	local function landCell(top, y0)
		if y0 + V <= top then
			return ROLE.Land, 255
		elseif y0 < top then
			local byte = math.floor((top - y0) / V * 255 + 0.5)
			if byte > 0 then
				return ROLE.Land, byte
			end
		end
		return ROLE.Air, 0
	end

	-- 칸 하나의 기대값(물 열: 깊이 depth): TerrainPlan 머리말의 규칙을 그대로 옮김
	local function waterCell(plan, depth, y0)
		local bedTop = plan.GroundY - depth
		if y0 + V <= bedTop - BED_THICK then
			return ROLE.Land, 255 -- 바닥 아래 깊은 고체
		elseif y0 + V <= bedTop then
			return ROLE.Bed, 255
		elseif y0 < bedTop then
			if y0 + V == plan.WaterY then
				return ROLE.Water, 255 -- 수면 바로 아래 층이 바닥을 가로지르면 물(머리말 예외)
			end
			local byte = math.floor((bedTop - y0) / V * 255 + 0.5)
			if byte > 0 then
				return ROLE.Bed, byte
			end
			return ROLE.Air, 0
		elseif y0 + V <= plan.WaterY then
			return ROLE.Water, 255
		end
		return ROLE.Air, 0
	end

	-- 열 (x, z) 의 y0 층 기대 칸(육지·물 공통)
	local function expectedCell(plan, x, z, y0)
		local depth = depthOf(plan, x, z)
		if depth == 0 then
			return landCell(landTopOf(plan, x, z), y0)
		end
		return waterCell(plan, depth, y0)
	end

	-- 밴드 증명: 각 Voxels 연산이 쓰는 열마다 ① 밴드 바닥 아래는 전부 Land 고체(육지 열은 윗면이 밴드 바닥 이상, 물 열은 "바닥 - BedThickness" 가 밴드 바닥 이상)
	-- ② 밴드 위는 전부 Air(그 열의 가장 높은 것(윗면·수면·마른 바닥)이 밴드 윗면 이하)임을 해석식으로 확인한다. 어긴 열을 문자열 목록으로 돌려준다(최대 8개).
	local function bandViolations(plan, ops, columnsOf)
		local problems = {}
		for _, op in ops do
			if op.Kind == "Voxels" then
				local bottom = op.Min.y
				local top = op.Min.y + op.Dims.ny * V
				for _, column in columnsOf(op) do
					local x, z = column[1], column[2]
					local depth = depthOf(plan, x, z)
					local solid = if depth == 0 then landTopOf(plan, x, z) else plan.GroundY - depth - BED_THICK
					local highest = surfaceOf(plan, x, z)
					if solid < bottom - 1e-9 and #problems < 8 then
						table.insert(
							problems,
							string.format(
								"(%.0f, %.0f) 고체가 밴드 바닥(%d)보다 낮다: %.2f (깊이 %.2f)",
								x,
								z,
								bottom,
								solid,
								depth
							)
						)
					end
					if highest > top + 1e-9 and #problems < 8 then
						table.insert(
							problems,
							string.format(
								"(%.0f, %.0f) 윗면 %.2f 가 밴드 윗면(%d)보다 높다",
								x,
								z,
								highest,
								top
							)
						)
					end
				end
			end
		end
		return problems
	end

	-- 연산 하나가 쓰는 열 중심 표본: 네 모서리 + 중심 + 무작위 몇 개
	local function sampleColumnsOf(rng, extra)
		return function(op)
			local x0, z0 = op.Min.x + V / 2, op.Min.z + V / 2
			local x1, z1 = op.Min.x + (op.Dims.nx - 0.5) * V, op.Min.z + (op.Dims.nz - 0.5) * V
			local points = { { x0, z0 }, { x0, z1 }, { x1, z0 }, { x1, z1 }, { (x0 + x1) / 2, (z0 + z1) / 2 } }
			for _ = 1, extra do
				table.insert(points, {
					x0 + rng:int(0, op.Dims.nx - 1) * V,
					z0 + rng:int(0, op.Dims.nz - 1) * V,
				})
			end
			return points
		end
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
			"결과 머리: 계획 해시·복셀 크기·바닥·지표층 바닥(가장 깊은 바닥 - BedThickness 를 복셀 배수로 내린 값)",
			function()
				local plan, result = getPlan(), getResult()
				expect(result.PlanHash).toBe(plan.Hash)
				expect(result.VoxelSize).toBe(4)
				expect(result.Bottom).toBe(plan.GroundY - tcfg.LandThickness)
				-- 바다·강 최대 깊이(Config, D-381: 40) → 가장 깊은 바닥 y = GroundY - 깊이, 그 아래 Bed 두께 8 → 복셀 배수. 옛 설계는 한 층 더 내렸다
				local maxDepth = cfg.Coast.SeaDepth
				expect(maxDepth).toBe(cfg.Rivers.MaxDepth) -- 바다·강 최대 깊이가 같다(40)
				expect(BED_THICK).toBe(8)
				expect(result.SurfaceBottom).toBe(plan.GroundY - maxDepth - BED_THICK)
				expect(result.SurfaceBottom).toBe(math.floor((plan.GroundY - maxDepth - BED_THICK) / V) * V)
				expect(result.SurfaceBottom % V).toBe(0)
				expect(result.SurfaceBottom).toBeGreaterThanOrEqual(result.Bottom)
			end
		)

		t.test(
			"Stats: Phase 별 개수 합 = 전체, 경계(EdgeTiles) + 밴드(BandTiles) = Voxels 연산 수, 칸 수도 합이 맞고, 평탄·바다·밴드·경계 타일이 모두 있다",
			function()
				local result = getResult()
				local stats = result.Stats
				expect(stats.ByPhase.Base + stats.ByPhase.Surface + stats.ByPhase.Edge).toBe(stats.Ops)
				expect(stats.ByPhase.Edge).toBe(stats.VoxelChunks)
				expect(stats.EdgeTiles + stats.BandTiles).toBe(stats.VoxelChunks)
				expect(stats.EdgeCells + stats.BandCells).toBe(stats.VoxelCells)
				expect(stats.UniformLandTiles).toBeGreaterThan(0)
				expect(stats.UniformSeaTiles).toBeGreaterThan(0)
				expect(stats.BandTiles).toBeGreaterThan(0)
				expect(stats.EdgeTiles).toBeGreaterThan(0)
				-- 타일 종류별 개수는 연산 목록에서 센 값과 같다: 바다 타일 = Bed 상자 수, 평탄 육지 타일 = 위에 Voxels 가 이어지지 않는 Land 지표 상자 수
				local index = voxelsIndex(result.Ops)
				local beds, flat = 0, 0
				for _, op in result.Ops do
					if op.Kind == "Block" and op.Role == ROLE.Bed then
						beds += 1
					elseif
						op.Kind == "Block"
						and op.Phase == "Surface"
						and op.Role == ROLE.Land
						and voxelsAbove(index, op) == nil
					then
						flat += 1
					end
				end
				expect(stats.UniformSeaTiles).toBe(beds)
				expect(stats.UniformLandTiles).toBe(flat)
			end
		)

		t.test(
			"바다 균일 타일은 Bed 상자(바닥 아래 BedThickness 만큼)와 Water 상자(수면 WaterY 까지) 한 쌍이다",
			function()
				local plan, result = getPlan(), getResult()
				local beds, waters = 0, 0
				for _, op in result.Ops do
					if op.Kind == "Block" and op.Role == ROLE.Bed then
						beds += 1
						expect(op.Min.y).toBe(plan.GroundY - cfg.Coast.SeaDepth - BED_THICK)
						expect(op.Max.y).toBe(plan.GroundY - cfg.Coast.SeaDepth)
						expect(op.Min.y).toBe(result.SurfaceBottom) -- 최대 깊이가 바다 깊이라서 Bed 바닥이 지표층 바닥이다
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
			"평탄(4 배수) 육지 타일은 Block 1개(윗면 = 그 평탄지 높이): 윗면이 해석식과 정확히 같고 SurfaceBottom 에서 시작하며, 바닥 슬래브는 Land 이고 SurfaceBottom 에서 끝난다",
			function()
				local plan, result = getPlan(), getResult()
				local index = voxelsIndex(result.Ops)
				local rng = Rng.new(31)
				local flat, bases, flatColumns = 0, 0, 0
				local tops = {}
				for _, op in result.Ops do
					if op.Kind == "Block" and op.Phase == "Surface" and op.Role == ROLE.Land then
						if voxelsAbove(index, op) == nil then
							flat += 1
							expect(op.Min.y).toBe(result.SurfaceBottom)
							expect(op.Max.y % V).toBe(0)
							tops[op.Max.y] = true
							-- 타일 안 모든 열의 윗면이 이 높이(평탄: 격자 보간 칸까지 같은 값)
							for _ = 1, 25 do
								local x = op.Min.x + V / 2 + rng:int(0, (op.Max.x - op.Min.x) / V - 1) * V
								local z = op.Min.z + V / 2 + rng:int(0, (op.Max.z - op.Min.z) / V - 1) * V
								flatColumns += 1
								expect(landTopOf(plan, x, z)).toBeNear(op.Max.y, 1e-9)
								expect(depthOf(plan, x, z)).toBe(0)
							end
						end
					elseif op.Phase == "Base" then
						bases += 1
						expect(op.Kind).toBe("Block")
						expect(op.Role).toBe(ROLE.Land)
						expect(op.Min.y >= result.Bottom and op.Max.y <= result.SurfaceBottom).toBe(true)
					end
				end
				expect(flat).toBeGreaterThan(0)
				expect(bases).toBeGreaterThan(0)
				expect(flatColumns).toBeGreaterThan(2000)
				-- 평탄지는 높이가 하나가 아니다(도시 48·40·88, 기지 8~176 …): 윗면이 GroundY 하나뿐이던 옛 평지 가정이 아니다
				local distinct = 0
				for _ in tops do
					distinct += 1
				end
				expect(distinct).toBeGreaterThan(3)
			end
		)

		t.test(
			"기복 타일은 Block(SurfaceBottom ~ 밴드 바닥) + 밴드 Voxels: 밴드 아래를 메우는 Land 상자가 밴드 바닥에서 딱 끝난다",
			function()
				local result = getResult()
				-- 지표 Land 상자(SurfaceBottom 에서 시작)를 평면 범위 + 윗면 y 로 색인
				local landBlocks = {}
				for _, op in result.Ops do
					if
						op.Kind == "Block"
						and op.Phase == "Surface"
						and op.Role == ROLE.Land
						and op.Min.y == result.SurfaceBottom
					then
						landBlocks[string.format("%d,%d,%d,%d,%d", op.Min.x, op.Min.z, op.Max.x, op.Max.z, op.Max.y)] =
							true
					end
				end
				local underlays, flush = 0, 0
				for _, op in result.Ops do
					if op.Kind == "Voxels" then
						if op.Min.y == result.SurfaceBottom then
							flush += 1 -- 밴드 바닥이 지표층 바닥이면 메울 것이 없다
						else
							-- 이 연산의 아래를 메우는 상자: 같은 평면 범위, SurfaceBottom ~ op.Min.y, Land
							local key = string.format(
								"%d,%d,%d,%d,%d",
								op.Min.x,
								op.Min.z,
								op.Min.x + op.Dims.nx * V,
								op.Min.z + op.Dims.nz * V,
								op.Min.y
							)
							if not landBlocks[key] then
								error(
									string.format(
										"Voxels 연산 (%d, %d, y %d) 아래를 메우는 Land 상자가 없다",
										op.Min.x,
										op.Min.z,
										op.Min.y
									)
								)
							end
							underlays += 1
						end
					end
				end
				expect(underlays).toBeGreaterThan(100)
				expect(underlays + flush).toBe(result.Stats.VoxelChunks)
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

		t.test("높이 격자가 달라지면(지형 기복이 바뀌면) 연산도 달라진다", function()
			local plan = getPlan()
			local grid = plan.Terrain.Height
			local raised = table.clone(grid)
			-- 모든 칸을 8 studs(= 32 단위) 올린 격자: 같은 계획 해시라도 지형 연산은 달라야 한다(해시와 별개로 격자가 연산을 정한다)
			local data = buffer.fromstring(grid.Data)
			for i = 0, grid.Cols * grid.Rows - 1 do
				buffer.writeu16(data, i * 2, math.min(65535, buffer.readu16(data, i * 2) + 32))
			end
			raised.Data = buffer.tostring(data)
			local other = with(plan, { Terrain = with(plan.Terrain, { Height = raised }) })
			local result = TerrainPlan.build(tcfg, other, Kit)
			expect(result.Ops).never.toEqual(getResult().Ops)
		end)
	end)

	t.describe("연산 수·칸 수 상한과 복셀 정렬", function()
		t.test(
			"연산 수 ≤ MaxOps, Voxels 칸 수 합계 ≤ MaxVoxelCells(Stats 와 실제 합이 같다), 모든 연산이 [Bottom, 지형 최고 윗면] 안이다",
			function()
				local plan, result = getPlan(), getResult()
				expect(#result.Ops).toBeLessThanOrEqual(tcfg.MaxOps)
				local cells = 0
				local ceiling = ceilTo(plan.GroundY + plan.Terrain.Height.Max, V)
				for _, op in result.Ops do
					local box = boxOf(op)
					if op.Kind == "Voxels" then
						cells += op.Dims.nx * op.Dims.ny * op.Dims.nz
						expect(op.Min.y >= result.SurfaceBottom).toBe(true) -- 밴드 바닥은 지표층 바닥 이상
					end
					expect(box.Min.y >= result.Bottom).toBe(true)
					expect(box.Max.y <= ceiling).toBe(true)
					if op.Phase == "Base" then
						expect(box.Max.y <= result.SurfaceBottom).toBe(true) -- 바닥 슬래브는 지표층 바닥 이하
					else
						expect(box.Min.y >= result.SurfaceBottom).toBe(true)
					end
				end
				expect(cells).toBe(result.Stats.VoxelCells)
				expect(cells).toBeLessThanOrEqual(tcfg.MaxVoxelCells)
			end
		)

		t.test(
			"모든 경계가 복셀(4) 정렬, 상자는 비어 있지 않고 한 변 ≤ MaxBlockSize, Voxels 는 쪼갠 끝 단위(ChunkColumns) 또는 세로 MaxBandCells·칸 수 MaxOpCells 이하",
			function()
				local plan, result = getPlan(), getResult()
				local half = plan.Size / 2
				local wide = 0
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
					if op.Kind == "Voxels" then
						local dims = op.Dims
						local chunkSized = dims.nx <= tcfg.ChunkColumns and dims.nz <= tcfg.ChunkColumns
						if not chunkSized then
							wide += 1
							-- 기복 육지 밴드 타일(물이 없는 곳): 세로 칸 수와 칸 수 상한을 지킨다
							expect(dims.ny).toBeLessThanOrEqual(tcfg.MaxBandCells)
							expect(dims.nx * dims.ny * dims.nz).toBeLessThanOrEqual(tcfg.MaxOpCells)
						end
					end
				end
				expect(wide).toBeGreaterThan(0) -- 가장 작은 단위보다 큰 밴드 Voxels 도 실제로 쓰인다(비용 비교가 크게 낸 타일)
			end
		)

		t.test(
			"연산끼리 겹치지 않고 지도 전체와 바닥 슬래브를 빈틈없이 덮는다(평면 넓이)",
			function()
				local plan, result = getPlan(), getResult()
				local boxes = {}
				for _, op in result.Ops do
					table.insert(boxes, boxOf(op))
				end
				-- 평면 512 격자 칸마다 그 칸에 닿는 상자를 모아 같은 칸 안에서만 쌍을 비교한다(상자 한 변 ≤ 512 라 모든 겹침 쌍은 어떤 칸에서 만난다)
				local buckets = {}
				for i, box in boxes do
					local col0, col1 = math.floor(box.Min.x / 512), math.floor((box.Max.x - 1) / 512)
					local row0, row1 = math.floor(box.Min.z / 512), math.floor((box.Max.z - 1) / 512)
					for col = col0, col1 do
						for row = row0, row1 do
							local key = col * 100000 + row
							buckets[key] = buckets[key] or {}
							table.insert(buckets[key], i)
						end
					end
				end
				for _, list in buckets do
					for a = 1, #list do
						for b = a + 1, #list do
							if overlaps(boxes[list[a]], boxes[list[b]]) then
								error("연산 " .. list[a] .. " 과 " .. list[b] .. " 가 겹친다")
							end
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
			"열마다 연산이 Bottom 에서 위로 빈틈없이 이어진다(겹침·구멍 없음)이고 꼭대기는 그 열의 윗면·수면 이상 ~ 지형 최고 윗면 이하다",
			function()
				local plan, result = getPlan(), getResult()
				local boxes = {}
				for _, op in result.Ops do
					table.insert(boxes, boxOf(op))
				end
				local ceiling = ceilTo(plan.GroundY + plan.Terrain.Height.Max, V)
				local half = plan.Size / 2 - V
				local rng = Rng.new(2024)
				local points = {}
				for _ = 1, 500 do
					table.insert(points, { centerOf(rng:range(-half, half)), centerOf(rng:range(-half, half)) })
				end
				-- 해안·강 가까이도 넣는다(경계 타일): 동쪽 해안(z 무작위)과 큰 강 중심선
				for _ = 1, 100 do
					local z = centerOf(rng:range(-half, half))
					table.insert(points, { centerOf(Kit.Coast.shoreX(plan.Terrain.Coast, z) + rng:range(-60, 60)), z })
				end
				for _, river in plan.Terrain.Rivers do
					for i = 1, #river.Points - 1 do
						local a, b = river.Points[i], river.Points[i + 1]
						table.insert(points, { centerOf((a.x + b.x) / 2), centerOf((a.z + b.z) / 2) })
					end
				end
				for _, point in points do
					local x, z = point[1], point[2]
					local stack = {}
					for _, box in boxes do
						if x >= box.Min.x and x < box.Max.x and z >= box.Min.z and z < box.Max.z then
							table.insert(stack, box)
						end
					end
					table.sort(stack, function(a, b)
						return a.Min.y < b.Min.y
					end)
					expect(#stack).toBeGreaterThan(0)
					expect(stack[1].Min.y).toBe(result.Bottom)
					for k = 2, #stack do
						if stack[k].Min.y ~= stack[k - 1].Max.y then
							error(
								string.format(
									"열 (%.0f, %.0f): 연산 %d 의 바닥 %d 가 아래 연산의 윗면 %d 와 이어지지 않는다(겹침 또는 구멍)",
									x,
									z,
									k,
									stack[k].Min.y,
									stack[k - 1].Max.y
								)
							)
						end
					end
					local top = stack[#stack].Max.y
					expect(top >= surfaceOf(plan, x, z) - 1e-9).toBe(true)
					expect(top <= ceiling).toBe(true)
				end
			end
		)

		t.test(
			"밴드 증명(기본 계획 표본): 밴드 바닥 아래는 전부 Land 고체, 밴드 위는 전부 Air — 모든 Voxels 연산의 모서리·중심·무작위 열, 큰 강 중심선 열",
			function()
				local plan, result = getPlan(), getResult()
				local rng = Rng.new(5150)
				local problems = bandViolations(plan, result.Ops, sampleColumnsOf(rng, 3))
				expect(problems).toEqual({})
				-- 강 중심선(깊이가 가장 깊은 열: riverMayReach 의 깊이 상한이 실제 열 깊이 이상이어야 한다): 중심선 점이 속한 Voxels 연산마다 같은 증명
				local checked = 0
				local riverOps = {}
				for _, river in plan.Terrain.Rivers do
					for i = 1, #river.Points - 1 do
						local a, b = river.Points[i], river.Points[i + 1]
						for _, u in { 0, 0.25, 0.5, 0.75 } do
							local x, z = centerOf(a.x + (b.x - a.x) * u), centerOf(a.z + (b.z - a.z) * u)
							for _, op in result.Ops do
								if
									op.Kind == "Voxels"
									and x >= op.Min.x
									and x < op.Min.x + op.Dims.nx * V
									and z >= op.Min.z
									and z < op.Min.z + op.Dims.nz * V
								then
									riverOps[op] = riverOps[op] or {}
									table.insert(riverOps[op], { x, z })
									checked += 1
								end
							end
						end
					end
				end
				local riverList = {}
				for op in riverOps do
					table.insert(riverList, op)
				end
				table.sort(riverList, function(a, b)
					if a.Min.z ~= b.Min.z then
						return a.Min.z < b.Min.z
					end
					return a.Min.x < b.Min.x
				end)
				local riverProblems = bandViolations(plan, riverList, function(op)
					return riverOps[op]
				end)
				expect(riverProblems).toEqual({})
				expect(checked).toBeGreaterThan(100)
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

		t.test(
			"LandThickness 가 최대 깊이 + BedThickness + 2 × 복셀 크기보다 작으면 오류(LandThickness)",
			function()
				expect(buildWith(nil, with(tcfg, { LandThickness = tcfg.LandThickness - 40 }))).toThrow("LandThickness")
				-- 경계값: 정확히 최대 깊이 + BedThickness 8 + 2 × 복셀 크기 8 = 56(깊이 40)은 통과, 한 칸 아래(52)는 오류
				expect(buildWith(nil, with(tcfg, { LandThickness = 52 }))).toThrow("BedThickness")
				expect(buildWith(nil, with(tcfg, { LandThickness = 48 }))).toThrow("LandThickness")
				expect(buildWith(nil, with(tcfg, { LandThickness = 56 }))).never.toThrow()
			end
		)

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

		t.test(
			"높이 지형 설정(BedThickness·MaxBandCells·MaxOpCells·OpOverheadCells)이 잘못되면 오류",
			function()
				expect(buildWith(nil, with(tcfg, { BedThickness = 6 }))).toThrow("BedThickness") -- 복셀 배수 아님
				expect(buildWith(nil, with(tcfg, { MaxBandCells = 0 }))).toThrow("MaxBandCells")
				expect(buildWith(nil, with(tcfg, { MaxBandCells = 2.5 }))).toThrow("MaxBandCells")
				expect(buildWith(nil, with(tcfg, { MaxOpCells = 0 }))).toThrow("MaxOpCells")
				expect(buildWith(nil, with(tcfg, { OpOverheadCells = -1 }))).toThrow("OpOverheadCells")
			end
		)

		t.test(
			"HeightFn 이 Flat 이 아니면 오류(기복은 HeightFn 이 아니라 Plan.Terrain.Height 격자가 담는다)",
			function()
				local plan = getPlan()
				local terrain = with(plan.Terrain, { HeightFn = { Kind = "Hills", Y = plan.GroundY } })
				expect(buildWith(with(plan, { Terrain = terrain }))).toThrow("HeightFn")
			end
		)

		t.test(
			"높이 격자(Plan.Terrain.Height)가 있는데 kit.MapHeight 가 없으면 오류(MapHeight)",
			function()
				expect(function()
					TerrainPlan.build(tcfg, getPlan(), { Coast = Kit.Coast, River = Kit.River })
				end).toThrow("MapHeight")
				-- 격자가 없는 계획(합성 입력)은 kit.MapHeight 없이도 평지로 만든다
				expect(function()
					TerrainPlan.build(tcfg, miniPlan(1024), { Coast = Kit.Coast, River = Kit.River })
				end).never.toThrow()
			end
		)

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
		-- 해안선 x = 0, 깊이 = 해안 거리(최대 16), GroundY 20, WaterY 16, 높이 격자 없음(평지) → 층 5개(y 0~20)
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
				-- 바닥 칸(y 0~4): 육지는 Land, 바다 열 x = 6(깊이 6, 바닥 14)은 바닥 - BedThickness(8) = 6 이 칸 윗면(4) 이상이라 깊은 고체 Land, 두 번째 칸은 Bed
				for iz = 1, dims.nz do
					expect(cellAt(data, dims, 1, 1, iz)).toBe(LAND)
					expect(cellAt(data, dims, 4, 1, iz)).toBe(LAND)
					expect(cellAt(data, dims, 4, 2, iz)).toBe(BED)
					expect(cellAt(data, dims, 3, 3, iz)).toBe(BED) -- 깊이 2 열(x = 2)의 y 8~12 는 Bed
				end
			end
		)

		t.test("육지 열(평지): 윗면 GroundY(20)까지 Land 점유 1, 전부 불투명", function()
			local data = chunkAt(-8)
			for ix = 1, 2 do
				for _, cell in columnOf(data, ix) do
					expect(cell).toEqual({ LAND, 255 })
				end
			end
		end)

		t.test(
			"해안 바로 옆(깊이 2): 바닥 높이 18 → 아래 두 칸(바닥 - BedThickness 10 이하)은 깊은 고체 Land, 그 위 Bed, 윗층 Bed 점유 0.5(128), 수면(16) 위에 물이 없는 마른 바닥",
			function()
				local column = columnOf(chunkAt(-8), 3) -- x = 2, 깊이 2
				expect(column).toEqual({ { LAND, 255 }, { LAND, 255 }, { BED, 255 }, { BED, 255 }, { BED, 128 } })
			end
		)

		t.test(
			"깊이 6(WaterDrop 4 보다 깊다): 바닥 14 → 아래 칸 Land(바닥 - 8 = 6 이하), 위 Bed 두 칸, 수면 바로 아래 층이 물(그 위에 물 층이 없으니 층 전체가 물), 위는 Air",
			function()
				local column = columnOf(chunkAt(-8), 4) -- x = 6, 깊이 6
				expect(column).toEqual({ { LAND, 255 }, { BED, 255 }, { BED, 255 }, { WATER, 255 }, { AIR, 0 } })
			end
		)

		t.test(
			"깊이 10·14·16: 바닥을 가로지르는 층은 Bed 부분 점유, 그 위는 WaterY(16)까지 Water, 위는 Air(이 바닥들은 BedThickness 안이라 Land 층이 없다)",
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
				expect(result.SurfaceBottom).toBe(-4) -- 최대 깊이 16 + BedThickness 8 → 20 - 24 = -4
				expect(result.Bottom).toBe(-60)
				expect(result.Stats.UniformLandTiles).toBeGreaterThan(0)
				expect(result.Stats.UniformSeaTiles).toBeGreaterThan(0)
				expect(result.Stats.EdgeTiles).toBeGreaterThan(0)
				expect(result.Stats.BandTiles).toBe(0) -- 높이 격자가 없는 평지라 기복 밴드 타일이 없다
			end
		)
	end)

	----------------------------------------------------------------------
	-- 높이 지형: 합성 높이 격자(작은 세계)
	----------------------------------------------------------------------
	t.describe(
		"높이 지형(합성 높이 격자, 작은 세계): 육지 윗면 = 격자 쌍선형 값, 평탄(4 배수) 타일 = Block 1개, 기복 타일 = 밴드 Voxels",
		function()
			-- 구역: z ≤ -236 칸은 높이 12(평탄, 윗면 32 = 4 의 배수), -10 ≤ z < 275 칸은 높이 10.5(평탄, 윗면 30.5 = 4 의 배수 아님), 그 사이·위는 5 ~ 35 의 들쭉날쭉한 기복.
			-- 높이 격자 칸 중심은 -510 + 20 × 번호(원점 -520, 칸 20, 52 × 52). 쌍선형 보간이 이웃 칸까지 보므로 구역 경계에는 완충 칸이 있다.
			local SIZE = 1024
			local function heightAtCell(x, z)
				if z <= -236 then
					return 12
				end
				if z >= -10 and z < 275 then
					return 10.5
				end
				local ix, iz = math.floor((x + 510) / 20 + 0.5), math.floor((z + 510) / 20 + 0.5)
				return 5 + ((ix * 7 + iz * 13) % 11) * 3
			end

			local function makeGrid()
				local cols = 52
				local values, water = {}, {}
				for row = 0, cols - 1 do
					for col = 0, cols - 1 do
						values[row * cols + col + 1] = heightAtCell(-510 + 20 * col, -510 + 20 * row)
						water[row * cols + col + 1] = false
					end
				end
				return MapHeight.pack({
					OriginX = -520,
					OriginZ = -520,
					CellSize = 20,
					Cols = cols,
					Rows = cols,
					H = values,
					Water = water,
					Dist = {},
				}, 0.25)
			end

			local synthetic = nil
			local function getSynthetic()
				if synthetic == nil then
					local plan = miniPlan(SIZE, makeGrid())
					synthetic = { Plan = plan, Result = TerrainPlan.build(tcfg, plan, Kit) }
				end
				return synthetic
			end

			-- 작은 세계의 연산을 D = 1 로 전부 재생한 시뮬레이터(256 × 256 열)
			local simulated = nil
			local function getSim()
				if simulated == nil then
					local plan, result = getSynthetic().Plan, getSynthetic().Result
					local sim = VoxelSim.new({
						Size = SIZE,
						Bottom = result.Bottom,
						Top = ceilTo(plan.GroundY + plan.Terrain.Height.Max, V),
						Downsample = 1,
					})
					sim:replay(result.Ops, function(op)
						return TerrainPlan.chunkData(tcfg, plan, Kit, op)
					end)
					simulated = sim
				end
				return simulated
			end

			-- 지역 상자(평면 [x0, x1] × [z0, z1]) 안에 닿는 지표 연산(Base 제외)
			local function surfaceOpsIn(x0, z0, x1, z1)
				local list = {}
				for _, op in getSynthetic().Result.Ops do
					local box = boxOf(op)
					if
						op.Phase ~= "Base"
						and box.Min.x < x1
						and box.Max.x > x0
						and box.Min.z < z1
						and box.Max.z > z0
					then
						table.insert(list, op)
					end
				end
				return list
			end

			t.test(
				"전제: 격자는 평탄 12 · 평탄 10.5 · 기복 구역을 갖고 최고 높이 35 다",
				function()
					local grid = getSynthetic().Plan.Terrain.Height
					expect(grid.Max).toBe(35)
					expect(grid.Min).toBe(5)
					expect(gridHeight(grid, -400, -400)).toBeNear(12, 1e-9)
					expect(gridHeight(grid, -400, 100)).toBeNear(10.5, 1e-9)
				end
			)

			t.test(
				"모든 육지 열의 윗면 = GroundY + 격자 쌍선형 값(점유 소수 포함 ±0.02), 물 열은 깊이 해석식대로(재생 결과를 전 열 비교)",
				function()
					local plan = getSynthetic().Plan
					local sim = getSim()
					local land, wet, dry, mismatches = 0, 0, 0, {}
					local fractional = 0
					sim:forEachColumn(function(x, z)
						local info = sim:column(x, z)
						local depth = depthOf(plan, x, z)
						local bedTop = plan.GroundY - depth
						if depth == 0 then
							land += 1
							local top = landTopOf(plan, x, z)
							if top % V > 0.05 and top % V < V - 0.05 then
								fractional += 1
							end
							if info.Class ~= "Land" or math.abs(info.SurfaceY - top) > 0.02 then
								if #mismatches < 5 then
									table.insert(
										mismatches,
										string.format(
											"(%.0f, %.0f) %s %.3f ≠ 육지 윗면 %.3f",
											x,
											z,
											info.Class,
											info.SurfaceY or -1,
											top
										)
									)
								end
							end
						elseif depth <= plan.GroundY - plan.WaterY then
							dry += 1
							if info.Class ~= "Bed" or math.abs(info.SurfaceY - bedTop) > 0.02 then
								if #mismatches < 5 then
									table.insert(
										mismatches,
										string.format("(%.0f, %.0f) 마른 바닥 %s", x, z, info.Class)
									)
								end
							end
						else
							wet += 1
							if
								info.Class ~= "Water"
								or info.WaterY ~= plan.WaterY
								or info.BedY == nil
								or info.BedY > bedTop + 0.02
								or info.BedY < bedTop - V - 0.02
							then
								if #mismatches < 5 then
									table.insert(mismatches, string.format("(%.0f, %.0f) 물 열 %s", x, z, info.Class))
								end
							end
						end
					end)
					expect(mismatches).toEqual({})
					expect(land).toBeGreaterThan(20000)
					expect(wet).toBeGreaterThan(5000)
					expect(dry).toBeGreaterThan(100)
					expect(fractional).toBeGreaterThan(5000) -- 윗면이 4 의 배수가 아닌(점유 소수) 열이 대부분이다
				end
			)

			t.test(
				"평탄(4 배수) 타일 = Block 1개: 높이 12(윗면 32)인 구역은 SurfaceBottom 에서 32 까지 Land 상자 하나이고 Voxels 가 없다",
				function()
					local result = getSynthetic().Result
					local ops = surfaceOpsIn(-512, -512, -256, -256) -- 구역 A: 높이 12 평탄
					expect(#ops).toBe(1)
					expect(ops[1].Kind).toBe("Block")
					expect(ops[1].Role).toBe(ROLE.Land)
					expect(ops[1].Phase).toBe("Surface")
					expect(ops[1].Min.y).toBe(result.SurfaceBottom)
					expect(ops[1].Max.y).toBe(32)
					expect(result.Stats.UniformLandTiles).toBeGreaterThanOrEqual(1)
				end
			)

			t.test(
				"평탄하지만 4 배수가 아닌 높이(10.5, 윗면 30.5) 타일은 Block(SurfaceBottom ~ 28) + 한 층짜리 밴드 Voxels(28 ~ 32, 점유 0.625 = 159)",
				function()
					local plan, result = getSynthetic().Plan, getSynthetic().Result
					local ops = surfaceOpsIn(-512, 0, -256, 256) -- 구역 B: 높이 10.5 평탄
					expect(#ops).toBe(2)
					local block, voxels = ops[1], ops[2]
					if block.Kind == "Voxels" then
						block, voxels = voxels, block
					end
					expect(block.Kind).toBe("Block")
					expect(block.Role).toBe(ROLE.Land)
					expect(block.Min.y).toBe(result.SurfaceBottom)
					expect(block.Max.y).toBe(28)
					expect(voxels.Kind).toBe("Voxels")
					expect(voxels.Min.y).toBe(28)
					expect(voxels.Dims.ny).toBe(1)
					local data = TerrainPlan.chunkData(tcfg, plan, Kit, voxels)
					-- 칸 순서 x 바깥 → y → z 안쪽: 칸 수 = nx × 1 × nz, 전부 Land 점유 159(= round(0.625 × 255))
					expect(#data.Mat).toBe(voxels.Dims.nx * voxels.Dims.nz)
					for _, ix in { 1, voxels.Dims.nx // 2, voxels.Dims.nx } do
						for _, iz in { 1, voxels.Dims.nz // 2, voxels.Dims.nz } do
							local role, byte = cellAt(data, voxels.Dims, ix, 1, iz)
							expect(role).toBe(ROLE.Land)
							expect(byte).toBe(159)
						end
					end
				end
			)

			t.test(
				"기복 타일(높이 5~35 들쭉날쭉)은 위에 Voxels 가 이어지는 Land 상자 + 밴드 Voxels 로 나가고 평탄 Block 은 없다",
				function()
					local result = getSynthetic().Result
					local index = voxelsIndex(result.Ops)
					for _, window in { { -512, -236 + 8, -300, -20 }, { -512, 290, -300, 500 } } do
						local ops = surfaceOpsIn(window[1], window[2], window[3], window[4])
						local voxels = 0
						for _, op in ops do
							if op.Kind == "Voxels" then
								voxels += 1
							elseif op.Role == ROLE.Land then
								expect(voxelsAbove(index, op) ~= nil).toBe(true) -- 밴드 아래를 메우는 상자뿐(평탄 단독 Block 이 아니다)
							end
						end
						expect(voxels).toBeGreaterThan(0)
					end
					expect(result.Stats.BandTiles).toBeGreaterThanOrEqual(3)
				end
			)

			t.test(
				"밴드 증명(작은 세계 전 열): 모든 Voxels 연산에서 밴드 바닥 아래는 전부 Land 고체, 밴드 위는 전부 Air",
				function()
					local plan, result = getSynthetic().Plan, getSynthetic().Result
					local problems = bandViolations(plan, result.Ops, function(op)
						local columns = {}
						for ix = 0, op.Dims.nx - 1 do
							for iz = 0, op.Dims.nz - 1 do
								table.insert(columns, { op.Min.x + (ix + 0.5) * V, op.Min.z + (iz + 0.5) * V })
							end
						end
						return columns
					end)
					expect(problems).toEqual({})
				end
			)

			t.test(
				"모든 연산이 MaxOps·MaxVoxelCells 안이고 지표층 바닥 이상·바닥 이상이다",
				function()
					local plan, result = getSynthetic().Plan, getSynthetic().Result
					expect(#result.Ops).toBeLessThanOrEqual(tcfg.MaxOps)
					expect(result.Stats.VoxelCells).toBeLessThanOrEqual(tcfg.MaxVoxelCells)
					local ceiling = ceilTo(plan.GroundY + plan.Terrain.Height.Max, V)
					for _, op in result.Ops do
						local box = boxOf(op)
						expect(box.Min.y >= result.Bottom).toBe(true)
						expect(box.Max.y <= ceiling).toBe(true)
						if op.Phase ~= "Base" then
							expect(box.Min.y >= result.SurfaceBottom).toBe(true)
						end
					end
				end
			)

			t.test(
				"chunkData: 기복 구역의 칸 하나하나가 해석식과 같다(Land 점유 소수 포함: 윗면을 가로지르는 층은 round(점유 × 255))",
				function()
					local plan = getSynthetic().Plan
					local x0, z0 = -400, -200 -- 기복 구역(-236 < z < -10) 안쪽의 8 × 8 열
					local data = TerrainPlan.chunkData(tcfg, plan, Kit, {
						Kind = "Voxels",
						Phase = "Edge",
						Min = { x = x0, y = 0, z = z0 },
						Dims = { nx = 8, ny = 12, nz = 8 },
					})
					local dims = { nx = 8, ny = 12, nz = 8 }
					local partial = 0
					for ix = 1, 8 do
						for iz = 1, 8 do
							local x, z = x0 + (ix - 0.5) * V, z0 + (iz - 0.5) * V
							for iy = 1, 12 do
								local wantRole, wantByte = expectedCell(plan, x, z, (iy - 1) * V)
								local role, byte = cellAt(data, dims, ix, iy, iz)
								if role ~= wantRole or byte ~= wantByte then
									error(
										string.format(
											"칸 (%d, %d, %d): (%d, %d) ≠ 기대 (%d, %d)",
											ix,
											iy,
											iz,
											role,
											byte,
											wantRole,
											wantByte
										)
									)
								end
								if byte > 0 and byte < 255 then
									partial += 1
								end
							end
						end
					end
					expect(partial).toBeGreaterThan(20)
				end
			)

			t.test(
				"columnTop: 열의 육지 윗면 정답 질의 = GroundY + 격자 쌍선형 값(격자가 없으면 GroundY)",
				function()
					local plan = getSynthetic().Plan
					local rng = Rng.new(9)
					for _ = 1, 200 do
						local x, z = rng:range(-500, 500), rng:range(-500, 500)
						expect(TerrainPlan.columnTop(plan, Kit, x, z)).toBeNear(
							plan.GroundY + gridHeight(plan.Terrain.Height, x, z),
							1e-9
						)
					end
					expect(TerrainPlan.columnTop(miniPlan(1024), Kit, 10, 10)).toBe(20)
				end
			)
		end
	)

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

		t.test(
			"columnTop(기본 계획): 육지 열 윗면 = GroundY + 격자 쌍선형 값이고 산에서는 GroundY 보다 훨씬 높다",
			function()
				local plan = getPlan()
				local rng = Rng.new(77)
				local highest = 0
				for _ = 1, 300 do
					local x, z = rng:range(-4900, 4900), rng:range(-4900, 4900)
					local top = TerrainPlan.columnTop(plan, Kit, x, z)
					expect(top).toBeNear(plan.GroundY + gridHeight(plan.Terrain.Height, x, z), 1e-9)
					highest = math.max(highest, top)
				end
				expect(highest).toBeGreaterThan(plan.GroundY + 50) -- 구릉·산지가 표본에 들어 있다
				local peak = plan.Terrain.Height.Max
				expect(peak).toBeGreaterThan(300)
			end
		)
	end)

	-- 벽시계 시간 기준은 기기 부하에 흔들려 게이트에서 뺐다(시간은 `lune run tools/map/terrainstats` 가 잰다). 여기서는 결정적인 칸 수 상한만 본다.
	t.describe("성능 목표(Lune, 기본 설정)", function()
		t.test(
			"build 와 chunkData 표본이 오류 없이 끝나고, 표본 Voxels 한 개는 최대 MaxOpCells 칸",
			function()
				local plan, result = getPlan(), getResult()
				TerrainPlan.build(tcfg, plan, Kit)
				-- 가장 비싼 연산은 열 수(nx × nz: 열마다 물 깊이 해석식)와 칸 수가 가장 큰 것들이다: 그 상위 40 개와 나머지 중 15 개마다 하나를 잰다(전체를 재면 수십 초)
				local voxels = {}
				for _, op in result.Ops do
					if op.Kind == "Voxels" then
						table.insert(voxels, op)
					end
				end
				local function columnsOf(op)
					return op.Dims.nx * op.Dims.nz
				end
				table.sort(voxels, function(a, b)
					if columnsOf(a) ~= columnsOf(b) then
						return columnsOf(a) > columnsOf(b)
					end
					if a.Min.z ~= b.Min.z then
						return a.Min.z < b.Min.z
					end
					return a.Min.x < b.Min.x
				end)
				local measured = 0
				for i, op in voxels do
					if i <= 40 or i % 15 == 0 then
						TerrainPlan.chunkData(tcfg, plan, Kit, op)
						expect(op.Dims.nx * op.Dims.ny * op.Dims.nz).toBeLessThanOrEqual(tcfg.MaxOpCells)
						measured += 1
					end
				end
				expect(measured).toBeGreaterThan(100)
			end
		)
	end)
end
