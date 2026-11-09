--!strict
-- [순수] 지형 연산 계획(3b단계 terrain-logic). 계약: docs/stages/stage-3b.md §3.1, 결정 D-071.
--
-- 입력: 3a 계획(Plan.Terrain.Coast·Rivers·Water, GroundY, WaterY, Size)과 Config.MapBuild.Terrain. 출력: Roblox Terrain 에 그대로 적용할 "연산 목록".
-- 사양 좌표를 다시 계산하지 않는다: 바다·강 깊이는 계획에 담긴 해석 공식(kit.Coast.depthAt, kit.River.depthAt)을 복셀 열 중심에서 직접 평가한다(4 studs 정밀도).
-- 20 studs 항행 격자(Plan.Terrain.Water)는 항행 마스크 용도라서 여기서는 "정답 비교"(VoxelSim 스펙)에만 쓴다(BedStep 값만 읽는다).
--
-- 좌표계: 월드 studs, 복셀 격자는 월드 원점에 정렬된 VoxelSize(4) 배수 경계. Min/Max 는 항상 VoxelSize 의 배수(= FillBlock·WriteVoxels 가 부분 점유를 만들지 않는다).
-- 층(y): Bottom = GroundY - LandThickness. SurfaceBottom = GroundY - (바다 최대 깊이와 강 최대 깊이 중 큰 값) 를 VoxelSize 배수로 내린 값 - VoxelSize.
--   Bottom ~ SurfaceBottom = 언제나 전부 고체(Base). SurfaceBottom ~ GroundY = 지표층(육지 / 바닥+물 / 경계). 수면은 WaterY(= GroundY - WaterDrop).
--
-- 분할(쿼드트리, 결정적): 지도(-Size/2 ~ +Size/2)를 BlockTile 정사각 타일로 나눈다(맨 끝 타일은 작을 수 있다). 타일마다
--   · 전부 육지(어떤 열도 물이 아니고 ClassifyMargin 안전 여유 포함) → Block(Phase "Surface", Role Land) 1개(윗면 = GroundY).
--   · 전부 깊은 바다(해안 램프 끝보다 멀고 강과 떨어짐) → Block(Role Bed: SurfaceBottom ~ GroundY - SeaDepth) + Block(Role Water: ~ WaterY).
--   · 그 밖(경계) → 4등분해 다시 판정하고, 한 변이 ChunkColumns 열(= ChunkColumns × VoxelSize studs) 이하가 되면 균일하지 않아도 더 쪼개지 않고 Voxels 연산(Phase "Edge") 1개.
--   Base(Bottom ~ SurfaceBottom)는 지도 전체를 MaxBlockSize 이하 상자(Role Land, Phase "Base")로 덮는다. 상자는 MaxBlockSize 로 나눈다(Block 한 변 ≤ MaxBlockSize).
--   판정이 의심스러우면 항상 "경계"로 간주한다(안전 쪽). 균일 판정의 정확성은 VoxelSim 스펙이 무작위 열 표본으로 확인한다.
-- 균일 판정(타일 중심 c, 여유 slack = 타일 반대각선 절반 + ClassifyMargin): 타일 안 모든 열 중심은 c 에서 slack 이내이고 거리 함수는 1-Lipschitz 라서
--   · 해안: 부호 거리 sd(c) 가 육지 쪽으로 -sd > slack 이면 전부 육지, 바다 쪽으로 sd - slack >= ShoreRampWidth 이면 전부 최대 깊이 바다.
--   · 강: 강마다 중심선까지 거리 D 와 "c 에서 D + 2 × slack 반경 안에 있는 중심선 부분의 최대 폭" Wmax 를 구해 D - slack > Wmax / 2 이면 타일 어디도 그 강 안이 아니다.
--     (폭은 호 길이 선형 보간이라 최근점 폭만으로는 부족하다 — 타일 안의 점마다 최근점이 달라질 수 있으므로 반경 안의 중심선 조각의 폭 최댓값을 쓴다. 조각은 선분과 원의 교차 구간을 풀어서 정확히 구한다.)
--     강의 최대 깊이가 바다 최대 깊이 이하면 "깊은 바다" 판정에서는 강을 보지 않는다(max 를 취해도 바다 깊이 그대로).
-- 연산은 서로 겹치지 않는다(Base 와 Surface/Edge 는 y 범위가 다르다). 그래서 적용 순서에 의존하지 않지만, 출력은 항상 Phase 순서
--   Base → Surface → Edge 이고 같은 Phase 안에서는 (z 오름차순, x 오름차순, y 오름차순) 이다. 적용 쪽(MapBuilder·VoxelSim)은 목록 순서대로 적용하고
--   겹침이 있다면(변이 시험·가상 입력) "뒤의 연산이 앞의 연산을 덮어쓴다"는 규칙을 쓴다(FillBlock Air = 파냄).
--
-- Voxels 연산의 복셀 내용은 연산 목록에 담지 않는다(메모리: 수천만 칸). TerrainPlan.chunkData 가 연산 하나의 내용을 결정적으로 계산한다(적용 직전·시험에서 호출).
--   열(x, z) 중심에서 d = 물 깊이(0 = 육지 열) = max(kit.Coast.depthAt(coast, x, z), kit.River.depthAt(rivers, x, z, minDepth)), 바닥 높이 bedTop = GroundY - d.
--   층 [y0, y0 + VoxelSize): 육지 열은 윗면 GroundY 까지 Land(점유 1) · 그 위 Air. 물 열은 y0 + VoxelSize <= bedTop 이면 Bed(점유 1),
--   층이 bedTop 을 가로지르면 Bed(점유 (bedTop - y0) / VoxelSize), WaterY 까지는 Water(점유 1), 그 위 Air(점유 0).
--   예외(구현 보충): bedTop 을 가로지르는 층이 수면 바로 아래 층(윗면 = WaterY)이면 그 위에 Water 층이 없어서 물이 사라지므로, 그 층을 Water(점유 1)로 쓴다
--   (바닥 높이가 최대 VoxelSize 만큼 내려간 것으로 보인다 — 4 studs 정밀도 안). 그래서 열 분류는 정확히 d = 0 → Land, 0 < d <= WaterDrop → Bed(마른 바닥), d > WaterDrop → Water 다.
--   점유가 바닥 위 얕은 물(d < WaterDrop)은 수면 아래로 내려가지 못해 마른 Bed(모래)다: 해안 약 13 studs, 강둑 가장자리 띠는 계획 Class 와 다르게 "마른 바닥"이 된다(허용, D-071).
--   바이트 인코딩: Mat = 칸마다 역할 코드 1바이트(Role 값 0~3), Occ = 칸마다 round(점유 × 255) 1바이트. 칸 순서 = x 바깥 → y → z 안쪽
--   (인덱스 = ((ix - 1) * ny + (iy - 1)) * nz + iz, 1-기반 — Roblox WriteVoxels 의 [x][y][z] 배열 순서와 같다). 점유가 0 으로 반올림되는 칸은 Role Air.
--
-- 입력 검증(error, 메시지에 Config 키 이름): GroundY·WaterY 가 VoxelSize 의 배수가 아님, Coast.SeaDepth 가 VoxelSize 의 배수가 아님,
--   LandThickness < 최대 깊이 + 2 × VoxelSize, MaxBlockSize > BlockTile 또는 VoxelSize 의 배수가 아님, HeightFn.Kind ~= "Flat"(기복은 아직 없다).
-- 상한(error): 연산 수 > Config.MapBuild.Terrain.MaxOps, Voxels 칸 수 합계 > MaxVoxelCells.

local TerrainPlan = {}

export type Vec3 = { x: number, y: number, z: number }

-- 역할 코드(Mat 바이트 값). 재질 이름은 Config.MapBuild.Terrain(LandMaterial·BedMaterial)과 "Air"/"Water" 로 MapBuilder 가 Enum.Material 로 바꾼다.
TerrainPlan.Role = { Air = 0, Land = 1, Bed = 2, Water = 3 }
TerrainPlan.Phase = { Base = "Base", Surface = "Surface", Edge = "Edge" }

-- FillBlock 한 번. 영역 = [Min, Max) 축 정렬 상자(Max > Min, 전부 VoxelSize 배수). CFrame 중심 = (Min + Max) / 2, 크기 = Max - Min.
export type BlockOp = { Kind: "Block", Phase: string, Role: number, Min: Vec3, Max: Vec3 }
-- WriteVoxels 한 번. 영역 = [Min, Min + Dims × VoxelSize). 내용은 TerrainPlan.chunkData(op) 로 얻는다.
export type VoxelsOp = { Kind: "Voxels", Phase: string, Min: Vec3, Dims: { nx: number, ny: number, nz: number } }
export type Op = BlockOp | VoxelsOp

export type Stats = {
	Ops: number,
	Blocks: number,
	VoxelChunks: number,
	VoxelCells: number, -- Voxels 연산 칸 수 합계
	ByPhase: { Base: number, Surface: number, Edge: number },
	UniformLandTiles: number,
	UniformSeaTiles: number,
	EdgeTiles: number, -- 경계(Voxels 연산)로 끝난 타일 수
}
export type Result = {
	PlanHash: string, -- 입력 계획의 Hash(같은 계획 → 같은 연산)
	VoxelSize: number,
	Bottom: number, -- 지형 바닥 y
	SurfaceBottom: number, -- 지표층 바닥 y
	Ops: { Op },
	Stats: Stats,
}
export type ChunkData = { Mat: string, Occ: string }

local ROLE = TerrainPlan.Role
local PHASE = TerrainPlan.Phase
local PHASE_RANK: { [string]: number } = { Base = 1, Surface = 2, Edge = 3 }
local OCC_FULL = 255 -- 점유 1 의 바이트 값(고정값: 1바이트 인코딩)
local ENGINE_VOXEL_SIZE = 4 -- 고정값(엔진): Terrain 복셀 한 변
local ALIGN_EPSILON = 1e-6

-- 계획에서 읽은 것 + 설정에서 유도한 값(한 번 계산해서 build / chunkData 가 같이 쓴다)
type Settings = {
	V: number,
	GroundY: number,
	WaterY: number,
	Bottom: number,
	SurfaceBottom: number,
	SeaDepth: number,
	RampWidth: number,
	RiverMaxDepth: number,
	BedStep: number?,
	MinX: number, -- 지도 범위(복셀 격자에 맞춰 바깥으로 올림)
	MaxX: number,
	MinZ: number,
	MaxZ: number,
	BlockTile: number,
	MaxBlock: number,
	ChunkColumns: number,
	Margin: number,
}

local function isMultiple(value: number, unit: number): boolean
	local cells = value / unit
	return math.abs(cells - math.floor(cells + 0.5)) <= ALIGN_EPSILON
end

local function requireMultiple(value: any, unit: number, name: string)
	if type(value) ~= "number" or value ~= value or not isMultiple(value, unit) then
		error(name .. " (" .. tostring(value) .. ") 는 VoxelSize(" .. unit .. ")의 배수여야 한다", 0)
	end
end

local function requirePositiveInteger(value: any, name: string)
	if type(value) ~= "number" or value ~= value or value < 1 or math.floor(value) ~= value then
		error(name .. " (" .. tostring(value) .. ") 는 1 이상의 정수여야 한다", 0)
	end
end

-- 설정·계획 검증 + 유도 값. 위반이면 어느 Config 키를 고칠지 메시지에 적어 error.
local function derive(tcfg: any, plan: any): Settings
	if type(tcfg) ~= "table" then
		error("TerrainPlan: tcfg(Config.MapBuild.Terrain)가 표가 아니다", 0)
	end
	local v = tcfg.VoxelSize
	if v ~= ENGINE_VOXEL_SIZE then
		error(
			"Config.MapBuild.Terrain.VoxelSize ("
				.. tostring(v)
				.. ") 는 "
				.. ENGINE_VOXEL_SIZE
				.. " 여야 한다(엔진 고정값)",
			0
		)
	end
	local terrain = plan.Terrain
	if type(terrain) ~= "table" or type(terrain.HeightFn) ~= "table" or terrain.HeightFn.Kind ~= "Flat" then
		error(
			'Plan.Terrain.HeightFn.Kind 는 "Flat" 이어야 한다(지형 기복은 아직 지원하지 않는다)',
			0
		)
	end
	local groundY, waterY = plan.GroundY, plan.WaterY
	requireMultiple(groundY, v, "Config.Map.GroundY")
	requireMultiple(
		waterY,
		v,
		"Plan.WaterY(Config.Map.GroundY - Config.Map.WaterDrop; Config.Map.WaterDrop 을 조정)"
	)
	if waterY > groundY then
		error(
			"Plan.WaterY ("
				.. waterY
				.. ") 가 GroundY ("
				.. groundY
				.. ") 보다 높다(Config.Map.WaterDrop 은 0 이상이어야 한다)",
			0
		)
	end
	if terrain.HeightFn.Y ~= groundY then
		error("Plan.Terrain.HeightFn.Y (" .. tostring(terrain.HeightFn.Y) .. ") 가 GroundY 와 다르다", 0)
	end
	local seaDepth = terrain.Coast.SeaDepth
	requireMultiple(seaDepth, v, "Config.Map.Coast.SeaDepth")
	local riverMax = 0
	for _, river in terrain.Rivers do
		for _, point in river.Points do
			riverMax = math.max(riverMax, point.depth)
		end
	end
	local water = terrain.Water
	local bedStep: number? = if type(water) == "table" then water.BedStep else nil
	riverMax = math.max(riverMax, bedStep or 0)
	local maxDepth = math.max(seaDepth, riverMax)
	local thickness = tcfg.LandThickness
	requireMultiple(thickness, v, "Config.MapBuild.Terrain.LandThickness")
	if thickness < maxDepth + 2 * v then
		error(
			"Config.MapBuild.Terrain.LandThickness ("
				.. thickness
				.. ") 는 최대 깊이(Config.Map.Coast.SeaDepth·Config.Map.Rivers.MaxDepth 중 큰 값) "
				.. maxDepth
				.. " + 2 × VoxelSize 이상이어야 한다",
			0
		)
	end
	local blockTile, maxBlock = tcfg.BlockTile, tcfg.MaxBlockSize
	requireMultiple(blockTile, v, "Config.MapBuild.Terrain.BlockTile")
	requireMultiple(maxBlock, v, "Config.MapBuild.Terrain.MaxBlockSize")
	if not (blockTile > 0) or not (maxBlock > 0) then
		error("Config.MapBuild.Terrain.BlockTile·MaxBlockSize 는 0 보다 커야 한다", 0)
	end
	if maxBlock > blockTile then
		error(
			"Config.MapBuild.Terrain.MaxBlockSize ("
				.. maxBlock
				.. ") 는 BlockTile ("
				.. blockTile
				.. ") 이하여야 한다",
			0
		)
	end
	requirePositiveInteger(tcfg.ChunkColumns, "Config.MapBuild.Terrain.ChunkColumns")
	if type(tcfg.ClassifyMargin) ~= "number" or not (tcfg.ClassifyMargin >= 0) then
		error(
			"Config.MapBuild.Terrain.ClassifyMargin ("
				.. tostring(tcfg.ClassifyMargin)
				.. ") 는 0 이상이어야 한다",
			0
		)
	end
	local half = plan.Size / 2
	-- 표면 바닥: 최대 깊이 바닥 높이를 복셀 배수로 내리고 한 층 더 내린다
	local surfaceBottom = math.floor((groundY - maxDepth) / v + ALIGN_EPSILON) * v - v
	return {
		V = v,
		GroundY = groundY,
		WaterY = waterY,
		Bottom = groundY - thickness,
		SurfaceBottom = surfaceBottom,
		SeaDepth = seaDepth,
		RampWidth = terrain.Coast.ShoreRampWidth,
		RiverMaxDepth = riverMax,
		BedStep = bedStep,
		MinX = math.floor(-half / v + ALIGN_EPSILON) * v,
		MaxX = math.ceil(half / v - ALIGN_EPSILON) * v,
		MinZ = math.floor(-half / v + ALIGN_EPSILON) * v,
		MaxZ = math.ceil(half / v - ALIGN_EPSILON) * v,
		BlockTile = blockTile,
		MaxBlock = maxBlock,
		ChunkColumns = tcfg.ChunkColumns,
		Margin = tcfg.ClassifyMargin,
	}
end

-- 열 (x, z) 의 물 깊이(0 = 육지). 바다와 강 중 깊은 쪽.
local function depthAtColumn(plan: any, kit: any, bedStep: number?, x: number, z: number): number
	local terrain = plan.Terrain
	local coastDepth: number = kit.Coast.depthAt(terrain.Coast, x, z)
	local riverDepth: number = kit.River.depthAt(terrain.Rivers, x, z, bedStep)
	return math.max(coastDepth, riverDepth)
end

-- 열 (x, z) 의 물 깊이(0 = 육지 열). 정답 질의(VoxelSim 스펙이 쓴다)
function TerrainPlan.columnDepth(plan: any, kit: any, x: number, z: number): number
	local water = plan.Terrain.Water
	local bedStep: number? = if type(water) == "table" then water.BedStep else nil
	return depthAtColumn(plan, kit, bedStep, x, z)
end

----------------------------------------------------------------------
-- 균일 판정
----------------------------------------------------------------------

-- 점 (px, pz) 에서 선분 (a → b) 까지 거리
local function distToSegment(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	local u = 0
	if len2 > 0 then
		u = math.clamp(((px - ax) * dx + (pz - az) * dz) / len2, 0, 1)
	end
	local qx, qz = ax + dx * u, az + dz * u
	return math.sqrt((px - qx) * (px - qx) + (pz - qz) * (pz - qz))
end

-- 타일(중심 c, 여유 slack) 안의 어떤 점이 이 강 안일 수 있는가(안전 쪽: 모르면 true).
-- 위 머리말 "균일 판정" 의 강 규칙: D - slack > Wmax / 2 이면 안전.
local function riverMayReach(points: { any }, cx: number, cz: number, slack: number): boolean
	local nearest = math.huge
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		nearest = math.min(nearest, distToSegment(cx, cz, a.x, a.z, b.x, b.z))
	end
	if nearest - slack <= 0 then
		return true
	end
	local radius = nearest + 2 * slack
	local widest = 0
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local dx, dz = b.x - a.x, b.z - a.z
		local fx, fz = a.x - cx, a.z - cz
		local qa = dx * dx + dz * dz
		local qb = 2 * (fx * dx + fz * dz)
		local qc = fx * fx + fz * fz - radius * radius
		if qa <= 0 then
			if qc <= 0 then
				widest = math.max(widest, a.w)
			end
		else
			local disc = qb * qb - 4 * qa * qc
			if disc >= 0 then
				local root = math.sqrt(disc)
				local lo = math.max(0, (-qb - root) / (2 * qa))
				local hi = math.min(1, (-qb + root) / (2 * qa))
				if lo <= hi then
					widest = math.max(widest, a.w + (b.w - a.w) * lo, a.w + (b.w - a.w) * hi)
				end
			end
		end
	end
	return nearest - slack <= widest / 2
end

local function anyRiverMayReach(rivers: { any }, cx: number, cz: number, slack: number): boolean
	for _, river in rivers do
		if riverMayReach(river.Points, cx, cz, slack) then
			return true
		end
	end
	return false
end

-- 타일 [minX, maxX) × [minZ, maxZ) 의 종류: "Land"(전부 육지) | "Sea"(전부 최대 깊이 바다) | "Edge"(그 밖·의심)
local function classifyTile(
	s: Settings,
	plan: any,
	kit: any,
	minX: number,
	minZ: number,
	maxX: number,
	maxZ: number
): string
	local cx, cz = (minX + maxX) / 2, (minZ + maxZ) / 2
	local width, depth = maxX - minX, maxZ - minZ
	local halfDiagonal = math.sqrt(width * width + depth * depth) / 2
	local slack = halfDiagonal + s.Margin
	local terrain = plan.Terrain
	local signed: number = kit.Coast.signedDistance(terrain.Coast, cx, cz)
	if signed < 0 and -signed > slack then
		if anyRiverMayReach(terrain.Rivers, cx, cz, slack) then
			return "Edge"
		end
		return "Land"
	elseif signed > 0 and signed - slack >= s.RampWidth then
		if s.RiverMaxDepth > s.SeaDepth and anyRiverMayReach(terrain.Rivers, cx, cz, slack) then
			return "Edge"
		end
		return "Sea"
	end
	return "Edge"
end

----------------------------------------------------------------------
-- 연산 만들기
----------------------------------------------------------------------

local function precedes(a: any, b: any): boolean
	local rankA, rankB = PHASE_RANK[a.Phase], PHASE_RANK[b.Phase]
	if rankA ~= rankB then
		return rankA < rankB
	end
	if a.Min.z ~= b.Min.z then
		return a.Min.z < b.Min.z
	end
	if a.Min.x ~= b.Min.x then
		return a.Min.x < b.Min.x
	end
	return a.Min.y < b.Min.y
end

-- [a, b) 를 limit 이하 조각으로 나눈 경계 목록(a 에서 시작, 끝 조각은 짧을 수 있다)
local function pieces(a: number, b: number, limit: number): { { number } }
	local result = {}
	local start = a
	while start < b do
		local stop = math.min(b, start + limit)
		table.insert(result, { start, stop })
		start = stop
	end
	return result
end

function TerrainPlan.build(tcfg: any, plan: any, kit: any, step: (() -> ())?): Result
	local s = derive(tcfg, plan)
	local v = s.V
	local ops: { Op } = {}
	local stats: Stats = {
		Ops = 0,
		Blocks = 0,
		VoxelChunks = 0,
		VoxelCells = 0,
		ByPhase = { Base = 0, Surface = 0, Edge = 0 },
		UniformLandTiles = 0,
		UniformSeaTiles = 0,
		EdgeTiles = 0,
	}
	local layers = (s.GroundY - s.SurfaceBottom) / v

	-- 상자 하나를 MaxBlockSize 이하 조각으로 나눠 낸다
	local function emitBlock(
		phase: string,
		role: number,
		minX: number,
		minY: number,
		minZ: number,
		maxX: number,
		maxY: number,
		maxZ: number
	)
		for _, py in pieces(minY, maxY, s.MaxBlock) do
			for _, pz in pieces(minZ, maxZ, s.MaxBlock) do
				for _, px in pieces(minX, maxX, s.MaxBlock) do
					table.insert(ops, {
						Kind = "Block",
						Phase = phase,
						Role = role,
						Min = { x = px[1], y = py[1], z = pz[1] },
						Max = { x = px[2], y = py[2], z = pz[2] },
					})
				end
			end
		end
	end

	-- Base: 지도 전체 바닥 슬래브
	if s.SurfaceBottom > s.Bottom then
		emitBlock(PHASE.Base, ROLE.Land, s.MinX, s.Bottom, s.MinZ, s.MaxX, s.SurfaceBottom, s.MaxZ)
	end

	-- 지표층: 쿼드트리
	local function visit(minX: number, minZ: number, maxX: number, maxZ: number)
		if step ~= nil then
			step()
		end
		local kind = classifyTile(s, plan, kit, minX, minZ, maxX, maxZ)
		if kind == "Land" then
			stats.UniformLandTiles += 1
			emitBlock(PHASE.Surface, ROLE.Land, minX, s.SurfaceBottom, minZ, maxX, s.GroundY, maxZ)
			return
		elseif kind == "Sea" then
			stats.UniformSeaTiles += 1
			local bedTop = s.GroundY - s.SeaDepth
			emitBlock(PHASE.Surface, ROLE.Bed, minX, s.SurfaceBottom, minZ, maxX, bedTop, maxZ)
			emitBlock(PHASE.Surface, ROLE.Water, minX, bedTop, minZ, maxX, s.WaterY, maxZ)
			return
		end
		local nx, nz = (maxX - minX) / v, (maxZ - minZ) / v
		if nx <= s.ChunkColumns and nz <= s.ChunkColumns then
			stats.EdgeTiles += 1
			stats.VoxelChunks += 1
			stats.VoxelCells += nx * layers * nz
			table.insert(ops, {
				Kind = "Voxels",
				Phase = PHASE.Edge,
				Min = { x = minX, y = s.SurfaceBottom, z = minZ },
				Dims = { nx = nx, ny = layers, nz = nz },
			})
			return
		end
		local xs = { minX, maxX }
		if nx > s.ChunkColumns then
			xs = { minX, minX + (nx // 2) * v, maxX }
		end
		local zs = { minZ, maxZ }
		if nz > s.ChunkColumns then
			zs = { minZ, minZ + (nz // 2) * v, maxZ }
		end
		for zi = 1, #zs - 1 do
			for xi = 1, #xs - 1 do
				visit(xs[xi], zs[zi], xs[xi + 1], zs[zi + 1])
			end
		end
	end

	for _, pz in pieces(s.MinZ, s.MaxZ, s.BlockTile) do
		for _, px in pieces(s.MinX, s.MaxX, s.BlockTile) do
			visit(px[1], pz[1], px[2], pz[2])
		end
	end

	table.sort(ops, precedes)
	for _, op in ops do
		stats.Ops += 1
		if op.Kind == "Block" then
			stats.Blocks += 1
		end
		local phase = op.Phase
		stats.ByPhase[phase :: "Base" | "Surface" | "Edge"] += 1
	end

	if stats.Ops > tcfg.MaxOps then
		error(
			"지형 연산 수 "
				.. stats.Ops
				.. " 가 Config.MapBuild.Terrain.MaxOps ("
				.. tcfg.MaxOps
				.. ") 를 넘는다(BlockTile·ChunkColumns 조정)",
			0
		)
	end
	if stats.VoxelCells > tcfg.MaxVoxelCells then
		error(
			"Voxels 칸 수 "
				.. stats.VoxelCells
				.. " 가 Config.MapBuild.Terrain.MaxVoxelCells ("
				.. tcfg.MaxVoxelCells
				.. ") 를 넘는다(ClassifyMargin·ChunkColumns 조정)",
			0
		)
	end

	return {
		PlanHash = plan.Hash,
		VoxelSize = v,
		Bottom = s.Bottom,
		SurfaceBottom = s.SurfaceBottom,
		Ops = ops,
		Stats = stats,
	}
end

----------------------------------------------------------------------
-- 복셀 내용
----------------------------------------------------------------------

-- 점유(0~1)를 바이트로(0 으로 반올림되면 비어 있는 칸)
local function occupancyByte(occupancy: number): number
	return math.floor(math.clamp(occupancy, 0, 1) * OCC_FULL + 0.5)
end

function TerrainPlan.chunkData(tcfg: any, plan: any, kit: any, op: any): ChunkData
	if type(op) ~= "table" or op.Kind ~= "Voxels" then
		error(
			"TerrainPlan.chunkData: Voxels 연산이 아니다(Kind = "
				.. tostring(type(op) == "table" and op.Kind or op)
				.. ")",
			0
		)
	end
	local s = derive(tcfg, plan)
	local v = s.V
	local dims = op.Dims
	requirePositiveInteger(dims.nx, "TerrainPlan.chunkData: Dims.nx")
	requirePositiveInteger(dims.ny, "TerrainPlan.chunkData: Dims.ny")
	requirePositiveInteger(dims.nz, "TerrainPlan.chunkData: Dims.nz")
	requireMultiple(op.Min.x, v, "TerrainPlan.chunkData: Min.x")
	requireMultiple(op.Min.y, v, "TerrainPlan.chunkData: Min.y")
	requireMultiple(op.Min.z, v, "TerrainPlan.chunkData: Min.z")
	local nx, ny, nz = dims.nx, dims.ny, dims.nz
	local cells = nx * ny * nz
	local mat = buffer.create(cells)
	local occ = buffer.create(cells)
	local groundY, waterY = s.GroundY, s.WaterY
	for ix = 0, nx - 1 do
		local x = op.Min.x + (ix + 0.5) * v
		for iz = 0, nz - 1 do
			local z = op.Min.z + (iz + 0.5) * v
			local depth = depthAtColumn(plan, kit, s.BedStep, x, z)
			local bedTop = groundY - depth
			for iy = 0, ny - 1 do
				local y0 = op.Min.y + iy * v
				local role, byte = ROLE.Air, 0
				if depth <= 0 then
					if y0 + v <= groundY then
						role, byte = ROLE.Land, OCC_FULL
					end
				elseif y0 + v <= bedTop then
					role, byte = ROLE.Bed, OCC_FULL
				elseif y0 < bedTop then
					if y0 + v == waterY then
						-- 수면 바로 아래 층이 바닥을 가로지른다: 위에 물 층이 없으니 이 층이 물(머리말 예외)
						role, byte = ROLE.Water, OCC_FULL
					else
						byte = occupancyByte((bedTop - y0) / v)
						if byte > 0 then
							role = ROLE.Bed
						end
					end
				elseif y0 + v <= waterY then
					role, byte = ROLE.Water, OCC_FULL
				end
				local index = (ix * ny + iy) * nz + iz
				buffer.writeu8(mat, index, role)
				buffer.writeu8(occ, index, byte)
			end
		end
	end
	return { Mat = buffer.tostring(mat), Occ = buffer.tostring(occ) }
end

return TerrainPlan
