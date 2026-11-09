--!strict
-- [Roblox · 서버 도우미] TerrainWriter: 순수 지형 연산 목록(Logic/TerrainPlan.Result)을 Roblox Terrain 에 적용한다. 계약: docs/stages/stage-3b.md §3.8, 결정 D-071.
-- 서비스가 아니라 MapService 가 require 하는 도우미 모듈이다. 규칙(어디를 어떤 재질로 채울지)은 TerrainPlan 이 정하고, 여기서는 그 결과를 호출로 옮기기만 한다.
--
-- 적용 규칙
--   · Block  → terrain:FillBlock(CFrame.new((Min + Max) / 2), Max - Min, 재질)
--   · Voxels → env.ChunkData(op) 의 바이트(Mat 역할 코드, Occ 점유 × 255)를 materials[x][y][z](Enum.Material)·occupancy[x][y][z](0~1)로 펼쳐
--              terrain:WriteVoxels(Region3.new(Min, Min + Dims × VoxelSize), VoxelSize, materials, occupancy)
--   · 처음에 terrain:Clear()(Config.MapBuild.Terrain.ClearBeforeBuild).
--   · Terrain 메서드가 yield 하는지·한계가 어떤지는 공식 문서에 없다(D-070 위험) → 호출 전후 상태에 의존하지 않는다. 연산마다 pcall 로 감싸고 os.clock 으로 시간을 재서
--     로그·경고(VoxelChunkTimeWarnSeconds)로 남긴다. 연산이 실패하면 어느 연산인지 붙여 error 한다(MapService 가 "Terrain" 단계 실패로 처리).
--   · 시간 분할: 연산 하나마다 env.Slicer:step(비용). 비용 = Block 1, Voxels 칸 수 / VoxelCostCells. 진행률: env.Progress(누적 비용, 전체 비용).
--
-- env(시험이 주입한다): {
--   workspace: Workspace (Terrain 자식),
--   Config: Config 집계(MapBuild.Terrain 을 읽는다), Log: 로거, Slicer: TimeSlicer(step), Progress: (done, total) -> (),
--   RoleMaterials: { [역할 코드] = Enum.Material 항목 이름 } (TerrainPlan.Role → 재질 이름. MapService 가 Config.MapBuild.Terrain 으로 만든다),
--   ChunkData: (op: VoxelsOp) -> { Mat: string, Occ: string } (TerrainPlan.chunkData 를 plan·kit 에 묶은 함수),
--   Verbose: boolean? (연산마다 Debug 로그, Config.Debug.MapLogVerbose),
-- }

local TerrainWriter = {}

export type Stats = {
	Seconds: number, -- apply 전체(Clear 포함) 소요
	Ops: number,
	Blocks: number,
	VoxelChunks: number,
	VoxelCells: number,
	SlowestSeconds: number, -- 가장 오래 걸린 연산 하나
}

local OCCUPANCY_MAX = 255 -- Occ 바이트 인코딩의 최댓값(TerrainPlan.chunkData 규약: round(점유 × 255))

local function materialOf(env: any, role: number): any
	local name = env.RoleMaterials[role]
	if name == nil then
		error(
			string.format(
				"TerrainWriter: 역할 코드 %s 의 재질 이름이 RoleMaterials 에 없다",
				tostring(role)
			),
			0
		)
	end
	return Enum.Material:FromName(name)
end

-- Terrain 이 비어 있는가(MaxExtents 가 0 크기). SkipTerrainIfHashMatches 가 "구워 둔 지형이 있는가"를 볼 때 쓴다.
function TerrainWriter.isEmpty(env: any): boolean
	local extents = env.workspace.Terrain.MaxExtents
	return extents.Min == extents.Max
end

-- Terrain:Clear(). 실패하면 error.
function TerrainWriter.clear(env: any)
	local ok, err = pcall(function()
		env.workspace.Terrain:Clear()
	end)
	if not ok then
		error("Terrain:Clear 실패: " .. tostring(err), 0)
	end
end

local function applyBlock(terrain: any, env: any, op: any)
	local min, max = op.Min, op.Max
	local center = Vector3.new((min.x + max.x) / 2, (min.y + max.y) / 2, (min.z + max.z) / 2)
	local size = Vector3.new(max.x - min.x, max.y - min.y, max.z - min.z)
	terrain:FillBlock(CFrame.new(center), size, materialOf(env, op.Role))
end

-- chunkData 의 바이트를 [x][y][z] 배열로 펼친다. 칸 순서 = x 바깥 → y → z 안쪽, 1-기반 인덱스 ((ix - 1) * ny + (iy - 1)) * nz + iz.
local function expandChunk(env: any, op: any, data: any): (any, any)
	local nx, ny, nz = op.Dims.nx, op.Dims.ny, op.Dims.nz
	if #data.Mat ~= nx * ny * nz or #data.Occ ~= nx * ny * nz then
		error(
			string.format(
				"TerrainWriter: chunkData 길이(Mat %d, Occ %d)가 칸 수 %d×%d×%d 와 다르다",
				#data.Mat,
				#data.Occ,
				nx,
				ny,
				nz
			),
			0
		)
	end
	local materialByCode: { [number]: any } = {}
	for code in env.RoleMaterials do
		materialByCode[code] = materialOf(env, code)
	end

	local materials = table.create(nx)
	local occupancy = table.create(nx)
	for ix = 1, nx do
		local materialPlane = table.create(ny)
		local occupancyPlane = table.create(ny)
		for iy = 1, ny do
			local first = ((ix - 1) * ny + (iy - 1)) * nz + 1
			local codes = { string.byte(data.Mat, first, first + nz - 1) }
			local occupied = { string.byte(data.Occ, first, first + nz - 1) }
			local materialRow = table.create(nz)
			local occupancyRow = table.create(nz)
			for iz = 1, nz do
				local material = materialByCode[codes[iz]]
				if material == nil then
					error(
						string.format(
							"TerrainWriter: 알 수 없는 역할 코드 %d (칸 %d,%d,%d)",
							codes[iz],
							ix,
							iy,
							iz
						),
						0
					)
				end
				materialRow[iz] = material
				occupancyRow[iz] = occupied[iz] / OCCUPANCY_MAX
			end
			materialPlane[iy] = materialRow
			occupancyPlane[iy] = occupancyRow
		end
		materials[ix] = materialPlane
		occupancy[ix] = occupancyPlane
	end
	return materials, occupancy
end

local function applyVoxels(terrain: any, env: any, op: any)
	local tcfg = env.Config.MapBuild.Terrain
	local voxel = tcfg.VoxelSize
	local data = env.ChunkData(op)
	local materials, occupancy = expandChunk(env, op, data)
	local min = op.Min
	local region = Region3.new(
		Vector3.new(min.x, min.y, min.z),
		Vector3.new(min.x + op.Dims.nx * voxel, min.y + op.Dims.ny * voxel, min.z + op.Dims.nz * voxel)
	)
	terrain:WriteVoxels(region, voxel, materials, occupancy)
end

-- 연산 하나의 비용(시간 분할·진행률의 단위): Block = 1, Voxels = 칸 수 / VoxelCostCells.
local function costOf(tcfg: any, op: any): number
	if op.Kind == "Voxels" then
		return op.Dims.nx * op.Dims.ny * op.Dims.nz / tcfg.VoxelCostCells
	end
	return 1
end

local function describe(index: number, total: number, op: any): string
	local min = op.Min
	return string.format(
		"연산 %d/%d (%s %s, 최소점 %g,%g,%g)",
		index,
		total,
		op.Kind,
		tostring(op.Phase),
		min.x,
		min.y,
		min.z
	)
end

-- 연산 목록을 순서대로 적용한다. 돌려주는 값은 통계(MapService 의 getReport 입력). 실패하면 error.
function TerrainWriter.apply(env: any, result: any): Stats
	local tcfg = env.Config.MapBuild.Terrain
	local terrain = env.workspace.Terrain
	local log = env.Log
	local startedAt = os.clock()

	if tcfg.ClearBeforeBuild then
		TerrainWriter.clear(env)
	end

	local ops = result.Ops
	local total = 0
	for _, op in ops do
		total += costOf(tcfg, op)
	end

	local stats: Stats = { Seconds = 0, Ops = 0, Blocks = 0, VoxelChunks = 0, VoxelCells = 0, SlowestSeconds = 0 }
	local done = 0
	for index, op in ops do
		local opStarted = os.clock()
		local ok, err = pcall(function()
			if op.Kind == "Block" then
				applyBlock(terrain, env, op)
			elseif op.Kind == "Voxels" then
				applyVoxels(terrain, env, op)
			else
				error("알 수 없는 연산 종류 " .. tostring(op.Kind), 0)
			end
		end)
		local elapsed = os.clock() - opStarted
		if not ok then
			error(string.format("Terrain %s 실패: %s", describe(index, #ops, op), tostring(err)), 0)
		end

		stats.Ops += 1
		if op.Kind == "Voxels" then
			stats.VoxelChunks += 1
			stats.VoxelCells += op.Dims.nx * op.Dims.ny * op.Dims.nz
			if elapsed > tcfg.VoxelChunkTimeWarnSeconds then
				log.warn(
					"Map",
					"WriteVoxels 가 오래 걸렸다: %.2f초 (%s, 경고 기준 %g초)",
					elapsed,
					describe(index, #ops, op),
					tcfg.VoxelChunkTimeWarnSeconds
				)
			end
		else
			stats.Blocks += 1
		end
		stats.SlowestSeconds = math.max(stats.SlowestSeconds, elapsed)
		if env.Verbose then
			log.debug("Map", "%s %.3f초", describe(index, #ops, op), elapsed)
		end

		local cost = costOf(tcfg, op)
		done += cost
		env.Progress(done, total)
		env.Slicer:step(cost)
	end

	stats.Seconds = os.clock() - startedAt
	return stats
end

return TerrainWriter
