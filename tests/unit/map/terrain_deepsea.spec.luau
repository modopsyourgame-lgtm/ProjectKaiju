--!nonstrict
-- 심해 바닥(D-408) 시험. 배포 맵(Config.Map)의 심해(x >= Coast.DeepSea.X)에서 최대 깊이 바다 바닥 층이 어두운 암석(DeepBed 역할)이고,
-- 심해 앞쪽 섞는 띠(DeepSeaBlendWidth)에서 DeepBed 비율이 0 → 100% 로 올라가며, 얕은 바다 바닥·육지는 그대로임을 연산 목록으로 확인한다.
--  · 정답은 이 파일이 따로 계산한다(규칙 구현을 보지 않는다): x < 띠 시작 → Bed, x >= 심해 시작 → DeepBed, 그 사이는 열 번호 해시 < 선형 비율.
--  · 연산(Block 의 역할 / Voxels 의 chunkData 바이트)에서 표본 칸의 역할을 읽어 정답과 비교한다. 위(물)·아래(육지 고체)와 얕은 바다 칸도 그대로인지 본다.
--  · 변이 시험: 핵심 줄(비율·부등호·Block 역할·칸 역할·심해 쪽 Block)을 망가뜨린 TerrainPlan 사본이 점검에 걸린다(원본은 통과).
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")
local Mutate = require("../../support/Mutate")

local PATH = "src/shared/Logic/TerrainPlan.luau"
local BED, DEEP, WATER, LAND = 2, 5, 3, 1

return function(t)
	local expect = t.expect
	local MapPlan = t.load("shared/Logic/MapPlan")
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")
	local TerrainBake = t.load("shared/Logic/TerrainBake")
	local MapBuild = t.load("shared/Config/MapBuild")

	local cfg = TestConfig.shipped()
	local plan = MapPlan.build(cfg, { Kit = Kit })
	local tcfg = MapBuild.Terrain
	local V = tcfg.VoxelSize
	local baseKit = { Coast = Kit.Coast, River = Kit.River, MapHeight = Kit.MapHeight }
	local kit = TerrainBake.kit(baseKit, cfg)
	local deepX = math.floor(TerrainBake.deepSeaX(cfg) / V) * V
	local bandStart = deepX - tcfg.DeepSeaBlendWidth
	local bedTop = plan.GroundY - cfg.Coast.SeaDepth -- 최대 깊이 바다 바닥 윗면
	local bedBottom = bedTop - tcfg.BedThickness

	-- 정답(규칙 구현과 따로): 칸 열 번호 해시 < 선형 비율
	local function expectedBedRole(x, z)
		if x < bandStart then
			return BED
		end
		if x >= deepX then
			return DEEP
		end
		local fraction = (x - bandStart) / (deepX - bandStart)
		local ix, iz = math.floor(x / V), math.floor(z / V)
		local hash = bit32.band(bit32.bxor(ix * 73856093, iz * 19349663), 65535) / 65536
		return if hash < fraction then DEEP else BED
	end

	-- 점 (x, y, z) 칸의 역할: 연산 목록에서 그 칸을 덮는 연산을 찾는다(Block 은 역할 그대로, Voxels 는 chunkData 바이트).
	local function roleAt(module, result, x, y, z)
		for _, op in result.Ops do
			if op.Kind == "Block" then
				local min, max = op.Min, op.Max
				if x >= min.x and x < max.x and y >= min.y and y < max.y and z >= min.z and z < max.z then
					return op.Role
				end
			else
				local min, dims = op.Min, op.Dims
				if
					x >= min.x
					and x < min.x + dims.nx * V
					and y >= min.y
					and y < min.y + dims.ny * V
					and z >= min.z
					and z < min.z + dims.nz * V
				then
					local data = module.chunkData(tcfg, plan, kit, op)
					local ix = math.floor((x - min.x) / V)
					local iy = math.floor((y - min.y) / V)
					local iz = math.floor((z - min.z) / V)
					return string.byte(data.Mat, (ix * dims.ny + iy) * dims.nz + iz + 1)
				end
			end
		end
		return nil
	end

	local SAMPLE_X = {
		bandStart - 300,
		bandStart - 60,
		bandStart + 20,
		bandStart + 100,
		bandStart + 180,
		bandStart + 260,
		bandStart + 340,
		deepX - 12,
		deepX + 4,
		deepX + 300,
		deepX + 1200,
	}
	local SAMPLE_Z = { -6700, -3101, -902, 0, 1503, 3100, 6600 }

	-- 모듈(원본 또는 변이체)이 낸 연산에서 어긋난 점들을 모은다(없으면 빈 목록).
	local function problemsOf(module)
		local result = module.build(tcfg, plan, kit)
		local problems = {}
		local function note(text)
			if #problems < 6 then
				table.insert(problems, text)
			end
		end
		local evaluated = 0
		for _, sx in SAMPLE_X do
			for _, sz in SAMPLE_Z do
				local x = math.floor(sx / V) * V + V / 2
				local z = math.floor(sz / V) * V + V / 2
				-- 섬·해안 가까이는 최대 깊이가 아니다(그곳의 바닥은 얕은 바다 규칙이라 따로 본다): 최대 깊이 바다 열이 나올 때까지 z 를 옮긴다
				local tries = 0
				while TerrainPlan.columnDepth(plan, kit, x, z) < cfg.Coast.SeaDepth and tries < 60 do
					z += 40
					tries += 1
				end
				if TerrainPlan.columnDepth(plan, kit, x, z) < cfg.Coast.SeaDepth then
					continue
				end
				evaluated += 1
				local want = expectedBedRole(x, z)
				local got = roleAt(module, result, x, bedTop - V / 2, z)
				if got ~= want then
					note(string.format("바닥 층 (%g, %g): 역할 %s ≠ %s", x, z, tostring(got), tostring(want)))
				end
				local below = roleAt(module, result, x, bedBottom - V / 2, z)
				if below ~= LAND then
					note(string.format("바닥 아래 (%g, %g): 역할 %s ≠ Land", x, z, tostring(below)))
				end
				local above = roleAt(module, result, x, bedTop + V / 2, z)
				if above ~= WATER then
					note(string.format("바닥 위 (%g, %g): 역할 %s ≠ Water", x, z, tostring(above)))
				end
			end
		end
		if evaluated < 60 then
			note("점검한 최대 깊이 바다 표본이 너무 적다: " .. evaluated)
		end
		return problems, result
	end

	t.describe("배포 맵의 심해 바닥", function()
		t.test("심해 시작 x·섞는 띠가 설정과 맞고 모두 복셀 배수다", function()
			expect(deepX).toBe(5700) -- 0.88 × 15000 - 7500
			expect(bandStart).toBe(5300)
			expect(deepX % V).toBe(0)
			expect(bandStart % V).toBe(0)
		end)

		t.test(
			"표본 칸: 띠 앞은 모래 바닥, 띠 안은 섞임, 심해는 암석 바닥 — 위는 물·아래는 육지 고체",
			function()
				local problems = problemsOf(TerrainPlan)
				expect(problems).toEqual({})
			end
		)

		t.test(
			"섞는 띠에서 DeepBed 비율이 x 와 함께 늘어난다(4구간 비율이 단조 증가, 마지막 구간 > 첫 구간의 3배)",
			function()
				local counts = { 0, 0, 0, 0 }
				local total = 0
				for quarter = 1, 4 do
					local x0 = bandStart + (quarter - 1) * (deepX - bandStart) / 4
					local deep, all = 0, 0
					for ix = 0, 24 do
						for iz = 0, 39 do
							local x = x0 + ix * V + V / 2
							local z = -3000 + iz * V + V / 2
							local role = TerrainPlan.bedRoleAt(tcfg, plan, kit, x, z)
							all += 1
							if role == DEEP then
								deep += 1
							end
						end
					end
					counts[quarter] = deep / all
					total += all
				end
				for quarter = 2, 4 do
					expect(counts[quarter]).toBeGreaterThan(counts[quarter - 1])
				end
				expect(counts[4]).toBeGreaterThan(counts[1] * 3)
				expect(counts[1]).toBeGreaterThan(0)
				expect(counts[4]).toBeLessThan(1)
				expect(total).toBe(4000)
			end
		)

		t.test("얕은 바다·육지 칸(띠 앞쪽 Voxels 연산)에는 DeepBed 가 없다", function()
			local result = TerrainPlan.build(tcfg, plan, kit)
			local checked = 0
			for index, op in result.Ops do
				if op.Kind == "Voxels" and op.Min.x + op.Dims.nx * V <= bandStart and index % 40 == 0 then
					local data = TerrainPlan.chunkData(tcfg, plan, kit, op)
					expect(string.find(data.Mat, string.char(DEEP), 1, true)).toBeNil()
					checked += 1
				end
			end
			expect(checked).toBeGreaterThan(40)
		end)

		t.test(
			"통계: 섞는 띠 Voxels 칸 수(DeepBlendCells)가 연산에서 센 값과 같고 칸 수 한도 안이다",
			function()
				local result = TerrainPlan.build(tcfg, plan, kit)
				local counted = 0
				for _, op in result.Ops do
					if
						op.Kind == "Voxels"
						and op.Min.y == bedBottom
						and op.Dims.ny == tcfg.BedThickness / V
						and op.Min.x >= bandStart
					then
						counted += op.Dims.nx * op.Dims.ny * op.Dims.nz
					end
				end
				expect(result.Stats.DeepBlendCells).toBe(counted)
				expect(counted).toBeGreaterThan(0)
				-- 띠 전체 바닥 층 = 폭 400 × 맵 한 변 15000 × 층 두께 8 ÷ 복셀 부피 64. 균일 바다 타일만 이 띠 연산을 쓴다(섬·해안 가까운 경계 타일은 칸 연산이 같은 규칙으로 직접 채운다)
				expect(counted).toBeLessThanOrEqual(400 * 15000 * 8 / 64)
				expect(result.Stats.VoxelCells).toBeLessThanOrEqual(tcfg.MaxVoxelCells)
				expect(result.Stats.Ops).toBeLessThanOrEqual(tcfg.MaxOps)
			end
		)

		t.test(
			"심해 바닥을 끄면(kit.DeepSeaX 없음 / 재질 설정 없음) DeepBed 가 하나도 없고 연산이 예전과 같다",
			function()
				local plain = TerrainPlan.build(tcfg, plan, baseKit)
				local noMaterial = table.clone(tcfg)
				noMaterial.DeepSeaBedMaterial = nil
				local plain2 = TerrainPlan.build(noMaterial, plan, kit)
				for _, result in { plain, plain2 } do
					expect(result.Stats.DeepBlendCells).toBe(0)
					for _, op in result.Ops do
						if op.Kind == "Block" then
							expect(op.Role ~= DEEP).toBe(true)
						end
					end
				end
				expect(plain.Stats.Ops).toBe(plain2.Stats.Ops)
			end
		)
	end)

	t.describe("변이 시험: 핵심 줄을 망가뜨리면 점검이 잡는다(원본은 통과)", function()
		t.test("원본은 점검을 통과한다", function()
			expect(problemsOf(Mutate.original(PATH))).toEqual({})
		end)

		local CASES = {
			{
				"섞는 비율 계산을 상수로",
				"local fraction = (x - bandStart) / (deepX - bandStart)",
				"local fraction = 0.5",
			},
			{
				"흩뿌리기 부등호 뒤집기",
				"return if hash < fraction then ROLE.DeepBed else ROLE.Bed",
				"return if hash > fraction then ROLE.DeepBed else ROLE.Bed",
			},
			{
				"섞는 띠 시작을 안쪽으로 밀기",
				"depth < s.SeaDepth or x < bandStart then",
				"depth < s.SeaDepth or x < bandStart + 260 then",
			},
			{
				"심해 타일 Block 역할을 Bed 로",
				"emitBlock(PHASE.Surface, ROLE.DeepBed, minX, deepTop, minZ, maxX, bedTop, maxZ)",
				"emitBlock(PHASE.Surface, ROLE.Bed, minX, deepTop, minZ, maxX, bedTop, maxZ)",
			},
			{ "걸친 타일의 심해 쪽 Block 빼기", "if maxX > deepX then", "if maxX > deepX + 100000 then" },
			{
				"칸 내용에서 바닥 역할을 Bed 로",
				"role, byte = bedRole, OCC_FULL",
				"role, byte = ROLE.Bed, OCC_FULL",
			},
		}
		for _, case in CASES do
			t.test("변이: " .. case[1], function()
				local mutant = Mutate.load(PATH, case[2], case[3])
				expect(#problemsOf(mutant) > 0).toBe(true)
			end)
		end
	end)
end
