--!nonstrict
-- D-405 눈 덮인 봉우리: 지형 계획(TerrainPlan)이 눈선(Config.MapBuild.Terrain.SnowLine, GroundY 위 studs) 위의 육지 고체를 Snow 역할로 낸다.
-- 규칙: 육지 열의 칸 아랫면이 눈선(GroundY + SnowLine, 복셀 배수) 이상이면 Snow, 아니면 Land. Block 은 눈선에 걸치면 둘로 나뉜다(Land 아래·Snow 위).
--   눈선 설정(SnowLine)이 없으면 눈이 없다. 물 열(바다·강)과 물 바닥은 눈과 무관하다.
-- 합성 작은 세계(1024 x 1024, 해안선 x = 0)에서 연산 목록·칸 내용(chunkData)·재생 결과(VoxelSim)를 모두 검사하고, 핵심 줄을 망가뜨린 사본이 점검에 걸리는지(변이)도 본다.
-- 실제 Studio 에서 눈 재질이 어떻게 보이는지는 사람이 확인한다(PROGRESS.md 사용자 확인 목록).
local Kit = require("../../support/MapKit")
local VoxelSim = require("../../support/VoxelSim")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")
	local MapHeight = t.load("shared/Logic/MapHeight")
	local MapBuild = t.load("shared/Config/MapBuild")
	local tcfg = MapBuild.Terrain
	local V = tcfg.VoxelSize
	local ROLE = TerrainPlan.Role
	local SIZE = 1024

	local function with(source, changes)
		local copy = table.clone(source)
		for key, value in changes do
			copy[key] = value
		end
		return copy
	end

	-- 높이 격자(52 x 52, 칸 20, 원점 -520): 북쪽 평지(12) · 서쪽 평탄 고원(252: 윗면 GroundY + 252 = 272, 눈선 260 위 — 4 배수라 고원 안의 타일은 균일 평탄 Block 이다) · 동쪽 기복(220~300, 눈선을 가로지름) · 그 밖 40
	local function heightAtCell(x, z)
		if z <= -236 then
			return 12
		end
		if x <= -260 and z >= -250 and z <= 250 then
			return 252
		end
		if x >= -200 and z >= 0 and z < 270 then
			local ix, iz = math.floor((x + 510) / 20 + 0.5), math.floor((z + 510) / 20 + 0.5)
			return 220 + ((ix * 7 + iz * 13) % 11) * 8
		end
		return 40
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

	-- 해안선 x = 0(동쪽이 바다), 강 없음, 해안 램프 16, 바다 깊이 16(terrainplan.spec 의 miniPlan 과 같다)
	local function miniPlan(heightGrid)
		local mapCfg = {
			Size = SIZE,
			Coast = { Points = { { X = 0.5, Z = 0 }, { X = 0.5, Z = 1 } }, SeaDepth = 16, ShoreRampWidth = 16 },
		}
		return {
			Hash = "0123456789abcdef",
			Size = SIZE,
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

	local plan = miniPlan(makeGrid())
	local snowY = plan.GroundY + tcfg.SnowLine
	local result = TerrainPlan.build(tcfg, plan, Kit)

	-- 한 연산 목록의 눈 규칙 위반 문구들(비어 있으면 통과). module = TerrainPlan 또는 변이 사본.
	local function problemsOf(module, config)
		local problems = {}
		local planResult = module.build(config, plan, Kit)
		local snowBlocks, snowCells = 0, 0
		for _, op in planResult.Ops do
			if op.Kind == "Block" then
				if op.Role == ROLE.Land and op.Max.y > snowY then
					table.insert(problems, "Land Block 이 눈선 위로 올라간다")
				elseif op.Role == ROLE.Snow then
					snowBlocks += 1
					if op.Min.y < snowY then
						table.insert(problems, "Snow Block 이 눈선 아래로 내려간다")
					end
				end
			else
				local data = module.chunkData(config, plan, Kit, op)
				local dims = op.Dims
				for ix = 1, dims.nx do
					for iy = 1, dims.ny do
						local y0 = op.Min.y + (iy - 1) * V
						for iz = 1, dims.nz do
							local index = ((ix - 1) * dims.ny + (iy - 1)) * dims.nz + iz
							local role, occupied = string.byte(data.Mat, index), string.byte(data.Occ, index) > 0
							if role == ROLE.Snow then
								snowCells += 1
								if y0 < snowY then
									table.insert(problems, "눈선 아래 칸이 Snow")
								end
							elseif role == ROLE.Land and occupied and y0 >= snowY then
								table.insert(problems, "눈선 위 육지 칸이 Land")
							end
						end
					end
				end
			end
			if #problems > 20 then
				break
			end
		end
		if snowBlocks == 0 then
			table.insert(problems, "Snow Block 이 하나도 없다(평탄 고원)")
		end
		if snowCells == 0 then
			table.insert(problems, "Snow 칸이 하나도 없다(기복 구역)")
		end
		return problems
	end

	t.describe("눈선 위 육지 고체는 Snow 이고 그 아래는 Land 다", function()
		t.test("눈선은 GroundY + SnowLine 이고 복셀 배수다(설정 SnowLine 240 → 260)", function()
			expect(tcfg.SnowLine).toBe(240)
			expect(tcfg.SnowMaterial).toBe("Snow")
			expect(snowY).toBe(260)
			expect(snowY % V).toBe(0)
			expect(ROLE.Snow).toBe(4)
		end)

		t.test(
			"연산 목록·칸 내용이 규칙을 지킨다: Land Block 은 눈선 위로 가지 않고, Snow Block 은 눈선 아래로 가지 않고, 칸 역할이 눈선으로 갈린다",
			function()
				expect(problemsOf(TerrainPlan, tcfg)).toEqual({})
			end
		)

		t.test(
			"평탄 고원(윗면 272)은 Land Block(눈선까지) + Snow Block(눈선 ~ 윗면) 둘로 나뉘고, 모든 Block 은 서로 겹치지 않는다",
			function()
				local plateauX, plateauZ = -450, -60
				local land, snow = nil, nil
				for _, op in result.Ops do
					if
						op.Kind == "Block"
						and op.Phase == "Surface"
						and op.Min.x <= plateauX
						and op.Max.x > plateauX
						and op.Min.z <= plateauZ
						and op.Max.z > plateauZ
					then
						if op.Role == ROLE.Snow then
							snow = op
						elseif op.Role == ROLE.Land then
							land = op
						end
					end
				end
				expect(land ~= nil and snow ~= nil).toBe(true)
				expect(land.Max.y).toBe(snowY)
				expect(snow.Min.y).toBe(snowY)
				expect(snow.Max.y).toBe(272)
			end
		)

		t.test(
			"연산을 재생하면(VoxelSim) 눈선 위 육지 고체는 모두 Snow 이고 열의 맨 위가 눈선 위면 눈 열이다",
			function()
				local sim = VoxelSim.new({
					Size = SIZE,
					Bottom = result.Bottom,
					Top = math.ceil((plan.GroundY + plan.Terrain.Height.Max) / V) * V,
					Downsample = 1,
				})
				sim:replay(result.Ops, function(op)
					return TerrainPlan.chunkData(tcfg, plan, Kit, op)
				end)
				local snowColumns, landColumns, wrong = 0, 0, {}
				sim:forEachColumn(function(x, z)
					local info = sim:column(x, z)
					if info.Class == "Land" then
						if info.SurfaceY > snowY then
							snowColumns += 1
							if info.Snow ~= true and #wrong < 5 then
								table.insert(
									wrong,
									string.format(
										"(%.0f, %.0f) 윗면 %.1f 인데 눈이 아니다",
										x,
										z,
										info.SurfaceY
									)
								)
							end
						else
							landColumns += 1
							if info.Snow == true and #wrong < 5 then
								table.insert(
									wrong,
									string.format("(%.0f, %.0f) 윗면 %.1f 인데 눈이다", x, z, info.SurfaceY)
								)
							end
						end
					end
				end)
				expect(wrong).toEqual({})
				expect(snowColumns).toBeGreaterThan(1000) -- 고원 + 기복 구역
				expect(landColumns).toBeGreaterThan(1000) -- 남쪽 평지 등
				-- 눈선 바로 아래·위 칸의 역할(고원 한가운데)
				local role = sim:cell(-450, snowY - 2, -60)
				expect(role).toBe(ROLE.Land)
				role = sim:cell(-450, snowY + 2, -60)
				expect(role).toBe(ROLE.Snow)
			end
		)

		t.test(
			"물 열(바다·강)과 눈선 아래 평지에는 눈이 없다: 해안 동쪽(바다) 칸·남쪽 평지 칸에 Snow 가 없다",
			function()
				for _, op in result.Ops do
					if op.Kind == "Voxels" and op.Min.x >= 0 then
						local data = TerrainPlan.chunkData(tcfg, plan, Kit, op)
						expect(string.find(data.Mat, string.char(ROLE.Snow), 1, true)).toBeNil()
					end
				end
			end
		)
	end)

	t.describe("눈선 설정과 입력 검증", function()
		t.test(
			"SnowLine 이 없으면 눈이 없다(옛 설정·합성 입력): Snow Block·Snow 칸이 하나도 없다",
			function()
				local noSnow = table.clone(tcfg)
				noSnow.SnowLine = nil
				local plain = TerrainPlan.build(noSnow, plan, Kit)
				for _, op in plain.Ops do
					if op.Kind == "Block" then
						expect(op.Role).never.toBe(ROLE.Snow)
					else
						local data = TerrainPlan.chunkData(noSnow, plan, Kit, op)
						expect(string.find(data.Mat, string.char(ROLE.Snow), 1, true)).toBeNil()
					end
				end
			end
		)

		t.test(
			"SnowLine 이 복셀 배수가 아니거나 0 이하면 어느 Config 키를 고칠지 알려 주는 오류다",
			function()
				for _, bad in { 242, 0, -8 } do
					expect(function()
						TerrainPlan.build(with(tcfg, { SnowLine = bad }), plan, Kit)
					end).toThrow("Config.MapBuild.Terrain.SnowLine")
				end
			end
		)

		t.test("눈선을 올리면 Snow 가 줄고 내리면 늘어난다(같은 입력, 칸 수 비교)", function()
			local function snowCellCount(line)
				local config = with(tcfg, { SnowLine = line })
				local count = 0
				for _, op in TerrainPlan.build(config, plan, Kit).Ops do
					if op.Kind == "Voxels" then
						local data = TerrainPlan.chunkData(config, plan, Kit, op)
						for index = 1, #data.Mat do
							if string.byte(data.Mat, index) == ROLE.Snow then
								count += 1
							end
						end
					end
				end
				return count
			end
			local low, normal, high = snowCellCount(200), snowCellCount(240), snowCellCount(280)
			expect(low > normal).toBe(true)
			expect(normal > high).toBe(true)
		end)
	end)

	t.describe("변이: 핵심 줄을 망가뜨린 TerrainPlan 사본이 점검에 걸린다", function()
		local PATH = "src/shared/Logic/TerrainPlan.luau"

		t.test("원본은 점검을 통과한다", function()
			expect(problemsOf(Mutate.original(PATH), tcfg)).toEqual({})
		end)

		for _, case in
			{
				{
					"칸 아랫면이 눈선과 같을 때 눈이 아니다(경계 >= → >)",
					"y0 >= snowY then ROLE.Snow else ROLE.Land",
					"y0 > snowY then ROLE.Snow else ROLE.Land",
				},
				{
					"칸 내용이 눈을 만들지 않는다(항상 Land)",
					"local solid = if snowY ~= nil and y0 >= snowY then ROLE.Snow else ROLE.Land",
					"local solid = ROLE.Land",
				},
				{
					"Block 을 눈선에서 나누지 않는다(항상 Land)",
					"if snowY == nil or maxY <= snowY then",
					"if true then",
				},
				{
					"눈선에 걸친 Block 의 Land 쪽이 눈선 위까지 올라간다",
					"emitBlock(phase, ROLE.Land, minX, minY, minZ, maxX, snowY, maxZ)",
					"emitBlock(phase, ROLE.Land, minX, minY, minZ, maxX, maxY, maxZ)",
				},
			}
		do
			t.test(case[1], function()
				local mutant = Mutate.load(PATH, case[2], case[3])
				expect(#problemsOf(mutant, tcfg) > 0).toBe(true)
			end)
		end
	end)
end
