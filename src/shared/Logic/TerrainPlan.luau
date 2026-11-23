--!strict
-- [순수] 지형 연산 계획(3b단계 terrain-logic, 2단계 D-377 높이 지형). 계약: docs/stages/stage-3b.md §3.1, 결정 D-071.
--
-- 입력: 3a 계획(Plan.Terrain.Coast·Rivers·Water·Height, GroundY, WaterY, Size)과 Config.MapBuild.Terrain. 출력: Roblox Terrain 에 그대로 적용할 "연산 목록".
-- 사양 좌표를 다시 계산하지 않는다: 바다·강 깊이는 계획에 담긴 해석 공식(kit.Coast.depthAt, kit.River.depthAt)을, 육지 높이는 계획의 높이 격자(kit.MapHeight.at)를
-- 복셀 열 중심에서 직접 평가한다(4 studs 정밀도). 20 studs 항행 격자(Plan.Terrain.Water)는 항행 마스크 용도라서 여기서는 "정답 비교"(VoxelSim 스펙)에만 쓴다(BedStep 값만 읽는다).
-- Plan.Terrain.Height 가 없으면(옛 계획·합성 입력) 모든 육지 높이를 0(평지, 윗면 = GroundY)으로 본다.
--
-- 좌표계: 월드 studs, 복셀 격자는 월드 원점에 정렬된 VoxelSize(4) 배수 경계. Min/Max 는 항상 VoxelSize 의 배수(= FillBlock·WriteVoxels 가 부분 점유를 만들지 않는다).
-- 층(y): Bottom = GroundY - LandThickness. SurfaceBottom = GroundY - (바다 최대 깊이와 강 최대 깊이 중 큰 값) - BedThickness 를 VoxelSize 배수로 내린 값.
--   Bottom ~ SurfaceBottom = 언제나 전부 고체(Base). SurfaceBottom 위 = 지표층. 수면은 WaterY(= GroundY - WaterDrop).
--
-- 열(x, z) 중심의 정답(chunkData·VoxelSim 이 같은 식)
--   d = 물 깊이(0 = 육지 열) = max(kit.Coast.depthAt(coast, x, z), kit.River.depthAt(rivers, x, z, minDepth)).
--   육지 열(d = 0): 윗면 top = GroundY + 높이(x, z)(높이 격자 쌍선형, 2단계). 층 [y0, y0 + VoxelSize): y0 + V <= top 이면 Land(점유 1), y0 < top 이면 Land(점유 (top - y0) / V), 위는 Air.
--   물 열(d > 0): bedTop = GroundY - d. 층 윗면 <= bedTop - BedThickness 는 Land(깊은 고체), <= bedTop 는 Bed(점유 1), bedTop 을 가로지르면 Bed(점유 (bedTop - y0) / V),
--     WaterY 까지는 Water(점유 1), 위는 Air. 예외(구현 보충): bedTop 을 가로지르는 층이 수면 바로 아래 층(윗면 = WaterY)이면 그 층을 Water(점유 1)로 쓴다
--     (물이 사라지지 않게. 바닥이 최대 VoxelSize 만큼 내려간 것으로 보인다 — 4 studs 정밀도 안). 열 분류는 d = 0 → Land, 0 < d <= WaterDrop → 마른 Bed, d > WaterDrop → Water.
--   바이트 인코딩: Mat = 칸마다 역할 코드 1바이트(Role 값 0~3), Occ = 칸마다 round(점유 × 255) 1바이트. 칸 순서 = x 바깥 → y → z 안쪽
--   (인덱스 = ((ix - 1) * ny + (iy - 1)) * nz + iz, 1-기반 — Roblox WriteVoxels 의 [x][y][z] 배열 순서와 같다). 점유가 0 으로 반올림되는 칸은 Role Air.
--
-- 분할(쿼드트리, 결정적): 지도(-Size/2 ~ +Size/2)를 BlockTile 정사각 타일로 나눈다(맨 끝 타일은 작을 수 있다). 타일마다 판정(타일 중심 c, 여유 slack = 타일 반대각선 절반 + ClassifyMargin):
--   · 해안 부호 거리 sd(c) 가 육지 쪽으로 -sd > slack 이고 강이 닿지 않으면 "전부 육지", 바다 쪽으로 sd - slack >= ShoreRampWidth 이고 강이 닿지 않으면(또는 강 최대 깊이가 바다 이하) "전부 깊은 바다",
--     그 밖은 "경계"(안전 쪽: 의심스러우면 경계). 거리 함수는 1-Lipschitz 라서 타일 안 모든 열 중심은 c 에서 slack 이내다.
--   · 강: 강마다 중심선까지 거리 D 와 "c 에서 D + 2 × slack 반경 안에 있는 중심선 부분의 최대 폭" Wmax 를 구해 D - slack > Wmax / 2 이면 타일 어디도 그 강 안이 아니다.
--   전부 육지 타일: 높이 격자의 타일 안(보간에 쓰이는 칸 포함) 최저·최고 윗면 [topLo, topHi] 를 구한다.
--     · topLo == topHi 이고 VoxelSize 의 배수(평탄지) → Block 1개(Phase "Surface", Role Land, SurfaceBottom ~ topLo).
--     · 아니면 "띠" 타일: Block(SurfaceBottom ~ floor4(topLo)) + Voxels 1개(밴드 floor4(topLo) ~ ceil4(topHi)). 밴드 칸 수가 MaxBandCells 를 넘거나 연산 칸 수가 MaxOpCells 를 넘으면
--       타일을 4등분해 다시 판정한다(한 변이 ChunkColumns 열 이하가 되면 그대로 낸다).
--   전부 깊은 바다 타일: Block(Role Bed: SurfaceBottom ~ GroundY - SeaDepth) + Block(Role Water: ~ WaterY).
--   경계 타일: 4등분해 다시 판정하고, 한 변이 ChunkColumns 열 이하가 되면 Voxels 연산 1개로 낸다. 연산 앞에 깔리는 Block(Land)이 SurfaceBottom ~ 밴드 바닥을 메우고,
--     Voxels 는 밴드 바닥(= 타일 안 가능한 가장 낮은 고체 윗면 = min(땅 최저 윗면, GroundY - 최대 깊이 상한 - BedThickness)을 4 배수로 내림) ~ 밴드 위(= max(땅 최고 윗면, 물 가능하면 WaterY)를 올림)다.
--     깊이 상한은 해안 거리와 강 최대 깊이로 안전 쪽으로 잡아서(모르면 SurfaceBottom 까지) 밴드 아래는 언제나 Land 고체임이 증명된다.
--   Base(Bottom ~ SurfaceBottom)는 지도 전체를 MaxBlockSize 이하 상자(Role Land, Phase "Base")로 덮는다. 상자는 MaxBlockSize 로 나눈다(Block 한 변 ≤ MaxBlockSize).
-- 연산은 서로 겹치지 않는다(Base / 지표 Block / Voxels 밴드의 y 범위가 다르다). 그래서 적용 순서에 의존하지 않지만, 출력은 항상 Phase 순서
--   Base → Surface → Edge 이고 같은 Phase 안에서는 (z 오름차순, x 오름차순, y 오름차순) 이다. 적용 쪽(MapBuilder·VoxelSim)은 목록 순서대로 적용하고
--   겹침이 있다면(변이 시험·가상 입력) "뒤의 연산이 앞의 연산을 덮어쓴다"는 규칙을 쓴다(FillBlock Air = 파냄).
-- Voxels 연산의 복셀 내용은 연산 목록에 담지 않는다(메모리: 수천만 칸). TerrainPlan.chunkData 가 연산 하나의 내용을 결정적으로 계산한다(적용 직전·시험에서 호출).
--
-- 입력 검증(error, 메시지에 Config 키 이름): GroundY·WaterY 가 VoxelSize 의 배수가 아님, Coast.SeaDepth 가 VoxelSize 의 배수가 아님,
--   LandThickness < 최대 깊이 + BedThickness + 2 × VoxelSize, MaxBlockSize > BlockTile 또는 VoxelSize 의 배수가 아님, BedThickness 가 VoxelSize 의 배수가 아님, HeightFn.Kind 가 "Flat" 이 아님.
-- 상한(error): 연산 수 > Config.MapBuild.Terrain.MaxOps, Voxels 칸 수 합계 > MaxVoxelCells.

local TerrainPlan = {}

export type Vec3 = { x: number, y: number, z: number }

-- 역할 코드(Mat 바이트 값). 재질 이름은 Config.MapBuild.Terrain(LandMaterial·BedMaterial·SnowMaterial)과 "Air"/"Water" 로 MapService 가 Enum.Material 로 바꾼다.
-- D-405: Snow = 눈선(Config.MapBuild.Terrain.SnowLine) 위의 육지 고체. 눈선 설정이 없으면 쓰이지 않는다.
-- D-408: DeepBed = 심해(x >= 심해 시작 x)의 바다 바닥 층(어두운 암석 재질, Config.MapBuild.Terrain.DeepSeaBedMaterial). kit.DeepSeaX 와 그 설정이 없으면 쓰이지 않는다.
TerrainPlan.Role = { Air = 0, Land = 1, Bed = 2, Water = 3, Snow = 4, DeepBed = 5 }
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
	UniformLandTiles: number, -- 평탄한 육지 타일(Block 1개)
	UniformSeaTiles: number,
	BandTiles: number, -- 기복이 있는 육지 타일(Block + 밴드 Voxels)
	BandCells: number, -- 그 Voxels 칸 수 합계
	EdgeCells: number, -- 경계(물가) 타일 Voxels 칸 수 합계
	EdgeTiles: number, -- 경계(Voxels 연산)로 끝난 타일 수
	DeepBlendCells: number, -- D-408: 심해 바닥 섞는 띠 Voxels 칸 수 합계(VoxelCells 에 포함)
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
	BedThick: number, -- 물 바닥 아래 Bed 층 두께(그 아래는 Land)
	SnowY: number?, -- D-405: 눈선 y(= GroundY + Config.MapBuild.Terrain.SnowLine, 복셀 배수). 칸 아랫면이 이 값 이상인 육지 고체는 Snow 다. nil = 눈 없음
	DeepX: number?, -- D-408: 심해 시작 x(월드, 복셀 배수로 내림). 이 x 이상의 최대 깊이 바다 바닥은 DeepBed 다. nil = 심해 바닥 없음
	DeepBandStart: number?, -- D-408: DeepBed 가 섞이기 시작하는 x(= DeepX - DeepSeaBlendWidth). 이 x 에서 DeepX 까지 DeepBed 비율이 0 에서 1 로 올라간다
	Height: any?, -- Plan.Terrain.Height(MapHeight 격자). nil 이면 평지
	MapHeight: any?, -- kit.MapHeight(Height 가 있을 때만)
	MinX: number, -- 지도 범위(복셀 격자에 맞춰 바깥으로 올림)
	MaxX: number,
	MinZ: number,
	MaxZ: number,
	BlockTile: number,
	MaxBlock: number,
	ChunkColumns: number,
	MaxBandCells: number,
	MaxOpCells: number,
	OpOverheadCells: number, -- 연산 하나의 비용을 칸 수로 환산한 값(타일을 쪼갤지 정하는 기준)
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

local function floorTo(value: number, unit: number): number
	return math.floor(value / unit + ALIGN_EPSILON) * unit
end

local function ceilTo(value: number, unit: number): number
	return math.ceil(value / unit - ALIGN_EPSILON) * unit
end

-- 설정·계획 검증 + 유도 값. 위반이면 어느 Config 키를 고칠지 메시지에 적어 error.
local function derive(tcfg: any, plan: any, kit: any?): Settings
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
			'Plan.Terrain.HeightFn.Kind 는 "Flat" 이어야 한다(기복은 Plan.Terrain.Height 격자가 따로 담는다)',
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
	local height: any? = terrain.Height
	local mapHeight: any? = nil
	if height ~= nil then
		mapHeight = if kit ~= nil then kit.MapHeight else nil
		if mapHeight == nil then
			error(
				"TerrainPlan: Plan.Terrain.Height 가 있으면 kit.MapHeight 가 필요하다(MapKit 에 MapHeight 추가)",
				0
			)
		end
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
	local bedThick = tcfg.BedThickness
	requireMultiple(bedThick, v, "Config.MapBuild.Terrain.BedThickness")
	-- D-405 눈선: SnowLine(GroundY 위 studs, 복셀 배수, 0 보다 큼). 없으면 눈이 없다.
	local snowLine: any = tcfg.SnowLine
	local snowY: number? = nil
	if snowLine ~= nil then
		requireMultiple(snowLine, v, "Config.MapBuild.Terrain.SnowLine")
		if not (snowLine > 0) then
			error("Config.MapBuild.Terrain.SnowLine (" .. tostring(snowLine) .. ") 는 0 보다 커야 한다", 0)
		end
		snowY = groundY + snowLine
	end
	-- D-408 심해 바닥: kit.DeepSeaX(심해 시작 월드 x, Config.Map.Coast.DeepSea.X 에서 유도)와 DeepSeaBedMaterial 이 둘 다 있으면 켜진다. 섞는 띠 폭은 DeepSeaBlendWidth(복셀 배수, 0 보다 큼).
	local deepX: number? = nil
	local deepBandStart: number? = nil
	local kitDeepX: any = if kit ~= nil then kit.DeepSeaX else nil
	if kitDeepX ~= nil and tcfg.DeepSeaBedMaterial ~= nil then
		local blend: any = tcfg.DeepSeaBlendWidth
		requireMultiple(blend, v, "Config.MapBuild.Terrain.DeepSeaBlendWidth")
		if not (blend > 0) then
			error("Config.MapBuild.Terrain.DeepSeaBlendWidth (" .. tostring(blend) .. ") 는 0 보다 커야 한다", 0)
		end
		deepX = floorTo(kitDeepX, v)
		deepBandStart = deepX - blend
	end
	local thickness = tcfg.LandThickness
	requireMultiple(thickness, v, "Config.MapBuild.Terrain.LandThickness")
	if thickness < maxDepth + bedThick + 2 * v then
		error(
			"Config.MapBuild.Terrain.LandThickness ("
				.. thickness
				.. ") 는 최대 깊이(Config.Map.Coast.SeaDepth·Config.Map.Rivers.MaxDepth 중 큰 값) "
				.. maxDepth
				.. " + BedThickness ("
				.. bedThick
				.. ") + 2 × VoxelSize 이상이어야 한다",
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
	requirePositiveInteger(tcfg.MaxBandCells, "Config.MapBuild.Terrain.MaxBandCells")
	requirePositiveInteger(tcfg.MaxOpCells, "Config.MapBuild.Terrain.MaxOpCells")
	if type(tcfg.OpOverheadCells) ~= "number" or not (tcfg.OpOverheadCells >= 0) then
		error(
			"Config.MapBuild.Terrain.OpOverheadCells ("
				.. tostring(tcfg.OpOverheadCells)
				.. ") 는 0 이상이어야 한다",
			0
		)
	end
	if type(tcfg.ClassifyMargin) ~= "number" or not (tcfg.ClassifyMargin >= 0) then
		error(
			"Config.MapBuild.Terrain.ClassifyMargin ("
				.. tostring(tcfg.ClassifyMargin)
				.. ") 는 0 이상이어야 한다",
			0
		)
	end
	local half = plan.Size / 2
	-- 표면 바닥: 가장 깊은 바닥 아래 Bed 층 바닥을 복셀 배수로 내린 값(그 아래는 전부 Land 고체)
	local surfaceBottom = math.floor((groundY - maxDepth - bedThick) / v + ALIGN_EPSILON) * v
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
		BedThick = bedThick,
		SnowY = snowY,
		DeepX = deepX,
		DeepBandStart = deepBandStart,
		Height = height,
		MapHeight = mapHeight,
		MinX = math.floor(-half / v + ALIGN_EPSILON) * v,
		MaxX = math.ceil(half / v - ALIGN_EPSILON) * v,
		MinZ = math.floor(-half / v + ALIGN_EPSILON) * v,
		MaxZ = math.ceil(half / v - ALIGN_EPSILON) * v,
		BlockTile = blockTile,
		MaxBlock = maxBlock,
		ChunkColumns = tcfg.ChunkColumns,
		MaxBandCells = tcfg.MaxBandCells,
		MaxOpCells = tcfg.MaxOpCells,
		OpOverheadCells = tcfg.OpOverheadCells,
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

-- 열 (x, z) 의 육지 윗면 y(GroundY + 높이 격자 값. 격자가 없으면 GroundY)
local function landTop(s: Settings, x: number, z: number): number
	if s.Height == nil then
		return s.GroundY
	end
	return s.GroundY + (s.MapHeight :: any).at(s.Height, x, z)
end

-- D-408: 열 (x, z) 의 물 바닥(Bed) 층 역할. 최대 깊이(해안 램프를 지난) 바다 열만 대상이다(얕은 바다·강 바닥은 그대로 Bed).
--   x < 섞는 띠 시작 → Bed · x >= 심해 시작 → DeepBed · 그 사이는 DeepBed 비율이 x 에 따라 0 → 1 로 선형으로 올라가는 "흩뿌리기"(열마다 고정된 정수 해시 < 비율).
--   복셀 칸 열 번호로만 정해지므로 어떤 연산이 이 열을 쓰든 같은 결과다(Block 과 Voxels, Lune 과 Roblox 모두).
local function bedRoleAt(s: Settings, depth: number, x: number, z: number): number
	local deepX, bandStart = s.DeepX, s.DeepBandStart
	if deepX == nil or bandStart == nil or depth < s.SeaDepth or x < bandStart then
		return ROLE.Bed
	end
	if x >= deepX then
		return ROLE.DeepBed
	end
	local fraction = (x - bandStart) / (deepX - bandStart)
	local ix, iz = math.floor(x / s.V), math.floor(z / s.V)
	local hash = bit32.band(bit32.bxor(ix * 73856093, iz * 19349663), 65535) / 65536
	return if hash < fraction then ROLE.DeepBed else ROLE.Bed
end

-- D-408: 최대 깊이 바다 열 (x, z) 의 바닥 층 역할(정답 질의 — 테스트가 쓴다). 심해 바닥이 꺼져 있으면(kit.DeepSeaX·재질 설정 없음) 늘 Bed.
function TerrainPlan.bedRoleAt(tcfg: any, plan: any, kit: any, x: number, z: number): number
	local s = derive(tcfg, plan, kit)
	return bedRoleAt(s, s.SeaDepth, x, z)
end

-- 열 (x, z) 의 물 깊이(0 = 육지 열). 정답 질의(VoxelSim 스펙이 쓴다)
function TerrainPlan.columnDepth(plan: any, kit: any, x: number, z: number): number
	local water = plan.Terrain.Water
	local bedStep: number? = if type(water) == "table" then water.BedStep else nil
	return depthAtColumn(plan, kit, bedStep, x, z)
end

-- 열 (x, z) 의 육지 윗면 y(정답 질의). 물 열에서도 "그 자리가 육지였다면"의 값을 돌려준다(물 판정은 columnDepth).
function TerrainPlan.columnTop(plan: any, kit: any, x: number, z: number): number
	local terrain = plan.Terrain
	if terrain.Height == nil then
		return plan.GroundY
	end
	return plan.GroundY + kit.MapHeight.at(terrain.Height, x, z)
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
-- 위 머리말 "분할" 의 강 규칙: D - slack > Wmax / 2 이면 안전.
local function riverMayReach(points: { any }, cx: number, cz: number, slack: number): (boolean, number)
	local nearest = math.huge
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		nearest = math.min(nearest, distToSegment(cx, cz, a.x, a.z, b.x, b.z))
	end
	local radius = nearest + 2 * slack
	local widest = 0
	local deepest = 0 -- 닿을 수 있는 중심선 부분의 최대 바닥 깊이(깊이는 폭처럼 호 길이 선형 보간이다)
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
				deepest = math.max(deepest, a.depth)
			end
		else
			local disc = qb * qb - 4 * qa * qc
			if disc >= 0 then
				local root = math.sqrt(disc)
				local lo = math.max(0, (-qb - root) / (2 * qa))
				local hi = math.min(1, (-qb + root) / (2 * qa))
				if lo <= hi then
					widest = math.max(widest, a.w + (b.w - a.w) * lo, a.w + (b.w - a.w) * hi)
					deepest = math.max(deepest, a.depth + (b.depth - a.depth) * lo, a.depth + (b.depth - a.depth) * hi)
				end
			end
		end
	end
	local may = nearest - slack <= 0 or nearest - slack <= widest / 2
	return may, if may then deepest else 0
end

-- 어느 강이든 닿을 수 있는가 + 닿을 수 있는 강들의 최대 바닥 깊이(상한)
local function anyRiverMayReach(rivers: { any }, cx: number, cz: number, slack: number): (boolean, number)
	local any, deepest = false, 0
	for _, river in rivers do
		local may, depth = riverMayReach(river.Points, cx, cz, slack)
		if may then
			any = true
			deepest = math.max(deepest, depth)
		end
	end
	return any, deepest
end

-- 타일 판정 결과. Kind "Land"(전부 육지: TopLo~TopHi = 윗면 범위) | "Sea"(전부 최대 깊이 바다) | "Edge"(그 밖·의심: BandBottom~BandTop = 칸을 써야 하는 y 범위)
type TileInfo = { Kind: string, TopLo: number, TopHi: number, BandBottom: number, BandTop: number }

local function analyzeTile(
	s: Settings,
	plan: any,
	kit: any,
	minX: number,
	minZ: number,
	maxX: number,
	maxZ: number
): TileInfo
	local cx, cz = (minX + maxX) / 2, (minZ + maxZ) / 2
	local width, depth = maxX - minX, maxZ - minZ
	local halfDiagonal = math.sqrt(width * width + depth * depth) / 2
	local slack = halfDiagonal + s.Margin
	local terrain = plan.Terrain
	local signed: number = kit.Coast.signedDistance(terrain.Coast, cx, cz)
	local landLo, landHi = s.GroundY, s.GroundY
	if s.Height ~= nil then
		local lo, hi = (s.MapHeight :: any).range(s.Height, minX, minZ, maxX, maxZ)
		landLo, landHi = s.GroundY + lo, s.GroundY + hi
	end
	local riverMay: boolean? = nil
	local riverDepth = 0
	local function rivers(): boolean
		if riverMay == nil then
			riverMay, riverDepth = anyRiverMayReach(terrain.Rivers, cx, cz, slack)
		end
		return riverMay :: boolean
	end
	if signed < 0 and -signed > slack then
		if not rivers() then
			return { Kind = "Land", TopLo = landLo, TopHi = landHi, BandBottom = 0, BandTop = 0 }
		end
	elseif signed > 0 and signed - slack >= s.RampWidth then
		if not (s.RiverMaxDepth > s.SeaDepth and rivers()) then
			return { Kind = "Sea", TopLo = 0, TopHi = 0, BandBottom = 0, BandTop = 0 }
		end
	end
	-- 경계: 칸을 써야 하는 y 범위를 안전 쪽으로 구한다
	local seaPossible = signed + slack > 0
	local landPossible = signed - slack < 0
	local waterPossible = seaPossible or rivers()
	local maxDepth = 0
	if seaPossible then
		maxDepth = s.SeaDepth * math.clamp((signed + slack) / s.RampWidth, 0, 1)
	end
	if rivers() then
		maxDepth = math.max(maxDepth, riverDepth, s.BedStep or 0)
	end
	local solidMin = math.huge
	local top = -math.huge
	if landPossible then
		solidMin = landLo
		top = landHi
	end
	if waterPossible then
		solidMin = math.min(solidMin, s.GroundY - maxDepth - s.BedThick)
		top = math.max(top, s.WaterY)
		-- 얕은 물(깊이 <= WaterDrop)은 바닥이 수면 위로 나온다: 윗면이 GroundY 까지 올라올 수 있다
		local waterDrop = s.GroundY - s.WaterY
		if rivers() or (seaPossible and signed - slack < s.RampWidth * waterDrop / s.SeaDepth) then
			top = math.max(top, s.GroundY)
		end
	end
	local bandBottom = math.max(s.SurfaceBottom, floorTo(solidMin, s.V))
	local bandTop = ceilTo(top, s.V)
	if bandTop <= bandBottom then
		bandTop = bandBottom + s.V
	end
	return { Kind = "Edge", TopLo = landLo, TopHi = landHi, BandBottom = bandBottom, BandTop = bandTop }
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
	local s = derive(tcfg, plan, kit)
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
		BandTiles = 0,
		BandCells = 0,
		EdgeCells = 0,
		EdgeTiles = 0,
		DeepBlendCells = 0,
	}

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

	-- D-405: 육지 고체 상자. 눈선(s.SnowY) 위는 Snow 역할이라(칸 내용 chunkData 와 같은 규칙: 칸 아랫면 >= 눈선이면 Snow) 눈선에 걸친 상자는 둘로 나눠 낸다.
	local function emitLand(
		phase: string,
		minX: number,
		minY: number,
		minZ: number,
		maxX: number,
		maxY: number,
		maxZ: number
	)
		local snowY = s.SnowY
		if snowY == nil or maxY <= snowY then
			emitBlock(phase, ROLE.Land, minX, minY, minZ, maxX, maxY, maxZ)
		elseif minY >= snowY then
			emitBlock(phase, ROLE.Snow, minX, minY, minZ, maxX, maxY, maxZ)
		else
			emitBlock(phase, ROLE.Land, minX, minY, minZ, maxX, snowY, maxZ)
			emitBlock(phase, ROLE.Snow, minX, snowY, minZ, maxX, maxY, maxZ)
		end
	end

	-- 밴드 Voxels 연산 하나(+ 그 아래를 메우는 Land Block)
	local function emitBand(
		minX: number,
		minZ: number,
		maxX: number,
		maxZ: number,
		bandBottom: number,
		bandTop: number,
		isEdge: boolean
	)
		if bandBottom > s.SurfaceBottom then
			emitLand(PHASE.Surface, minX, s.SurfaceBottom, minZ, maxX, bandBottom, maxZ)
		end
		local nx, nz = (maxX - minX) / v, (maxZ - minZ) / v
		local ny = (bandTop - bandBottom) / v
		stats.VoxelChunks += 1
		stats.VoxelCells += nx * ny * nz
		if isEdge then
			stats.EdgeCells += nx * ny * nz
		else
			stats.BandCells += nx * ny * nz
		end
		table.insert(ops, {
			Kind = "Voxels",
			Phase = PHASE.Edge,
			Min = { x = minX, y = bandBottom, z = minZ },
			Dims = { nx = nx, ny = ny, nz = nz },
		})
	end

	-- D-408: 균일 바다 타일의 바닥(Bed) 층 한 장. 심해 바닥이 꺼져 있거나 타일이 섞는 띠 앞이면 Bed Block 하나,
	--   타일이 심해 안이면 DeepBed Block 하나, 띠·경계에 걸치면 [Bed Block] + 띠 안은 칸 단위(Voxels, 열마다 Bed/DeepBed 흩뿌리기) + [DeepBed Block] 으로 낸다.
	--   Voxels 는 바닥 층(deepTop ~ bedTop) 한 장이고 위(물)·아래(육지 고체)는 다른 Block 이라 서로 겹치지 않는다. 칸 내용은 chunkData 의 같은 규칙(bedRoleAt)이다.
	local function emitSeaBed(minX: number, minZ: number, maxX: number, maxZ: number, deepTop: number, bedTop: number)
		local deepX, bandStart = s.DeepX, s.DeepBandStart
		if deepX == nil or bandStart == nil or maxX <= bandStart then
			emitBlock(PHASE.Surface, ROLE.Bed, minX, deepTop, minZ, maxX, bedTop, maxZ)
			return
		end
		if minX >= deepX then
			emitBlock(PHASE.Surface, ROLE.DeepBed, minX, deepTop, minZ, maxX, bedTop, maxZ)
			return
		end
		if minX < bandStart then
			emitBlock(PHASE.Surface, ROLE.Bed, minX, deepTop, minZ, bandStart, bedTop, maxZ)
		end
		local blendMinX, blendMaxX = math.max(minX, bandStart), math.min(maxX, deepX)
		local chunk = s.ChunkColumns * v
		for _, pz in pieces(minZ, maxZ, chunk) do
			for _, px in pieces(blendMinX, blendMaxX, chunk) do
				local nx, nz = (px[2] - px[1]) / v, (pz[2] - pz[1]) / v
				local ny = (bedTop - deepTop) / v
				stats.VoxelChunks += 1
				stats.VoxelCells += nx * ny * nz
				stats.DeepBlendCells += nx * ny * nz
				table.insert(ops, {
					Kind = "Voxels",
					Phase = PHASE.Surface,
					Min = { x = px[1], y = deepTop, z = pz[1] },
					Dims = { nx = nx, ny = ny, nz = nz },
				})
			end
		end
		if maxX > deepX then
			emitBlock(PHASE.Surface, ROLE.DeepBed, deepX, deepTop, minZ, maxX, bedTop, maxZ)
		end
	end

	-- Base: 지도 전체 바닥 슬래브
	if s.SurfaceBottom > s.Bottom then
		emitBlock(PHASE.Base, ROLE.Land, s.MinX, s.Bottom, s.MinZ, s.MaxX, s.SurfaceBottom, s.MaxZ)
	end

	-- 지표층: 쿼드트리. 타일마다 "한 번에 낸다"와 "4등분해서 각각 낸다" 중 비용(Voxels 칸 수 + 연산 하나당 OpOverheadCells)이 낮은 쪽을 고른다(경계 타일은 칠 수 있는 만큼 쪼갠다).
	-- best 는 (비용, 실제로 내는 함수)를 돌려준다. 내는 함수는 선택이 끝난 뒤에만 부른다(통계·연산 목록은 그때 바뀐다).
	local overhead: number = s.OpOverheadCells
	local function best(minX: number, minZ: number, maxX: number, maxZ: number): (number, () -> ())
		if step ~= nil then
			step()
		end
		local info = analyzeTile(s, plan, kit, minX, minZ, maxX, maxZ)
		local nx, nz = (maxX - minX) / v, (maxZ - minZ) / v
		local chunkSized = nx <= s.ChunkColumns and nz <= s.ChunkColumns

		-- 4등분(또는 2등분) 비용과 내는 함수
		local function split(): (number, () -> ())
			local xs = { minX, maxX }
			if nx > s.ChunkColumns then
				xs = { minX, minX + (nx // 2) * v, maxX }
			end
			local zs = { minZ, maxZ }
			if nz > s.ChunkColumns then
				zs = { minZ, minZ + (nz // 2) * v, maxZ }
			end
			local total = 0
			local emits: { () -> () } = {}
			for zi = 1, #zs - 1 do
				for xi = 1, #xs - 1 do
					local cost, emit = best(xs[xi], zs[zi], xs[xi + 1], zs[zi + 1])
					total += cost
					table.insert(emits, emit)
				end
			end
			return total, function()
				for _, emit in emits do
					emit()
				end
			end
		end

		if info.Kind == "Sea" then
			return 3 * overhead,
				function()
					stats.UniformSeaTiles += 1
					local bedTop = s.GroundY - s.SeaDepth
					local deepTop = bedTop - s.BedThick
					if deepTop > s.SurfaceBottom then
						emitBlock(PHASE.Surface, ROLE.Land, minX, s.SurfaceBottom, minZ, maxX, deepTop, maxZ)
					end
					emitSeaBed(minX, minZ, maxX, maxZ, deepTop, bedTop)
					emitBlock(PHASE.Surface, ROLE.Water, minX, bedTop, minZ, maxX, s.WaterY, maxZ)
				end
		elseif info.Kind == "Land" then
			if info.TopLo == info.TopHi and isMultiple(info.TopLo, v) then
				return overhead,
					function()
						stats.UniformLandTiles += 1
						emitLand(PHASE.Surface, minX, s.SurfaceBottom, minZ, maxX, info.TopLo, maxZ)
					end
			end
			local bandBottom = floorTo(info.TopLo, v)
			local bandTop = ceilTo(info.TopHi, v)
			if bandTop <= bandBottom then
				bandTop = bandBottom + v
			end
			local ny = (bandTop - bandBottom) / v
			local allowed = chunkSized or (ny <= s.MaxBandCells and nx * nz * ny <= s.MaxOpCells)
			local whole = nx * nz * ny + 2 * overhead
			local function emitWhole()
				stats.BandTiles += 1
				emitBand(minX, minZ, maxX, maxZ, bandBottom, bandTop, false)
			end
			if chunkSized then
				return whole, emitWhole
			end
			local splitCost, splitEmit = split()
			if allowed and whole <= splitCost then
				return whole, emitWhole
			end
			return splitCost, splitEmit
		end
		-- 경계
		if chunkSized then
			local cells = nx * nz * ((info.BandTop - info.BandBottom) / v)
			return cells + 2 * overhead,
				function()
					stats.EdgeTiles += 1
					emitBand(minX, minZ, maxX, maxZ, info.BandBottom, info.BandTop, true)
				end
		end
		return split()
	end

	for _, pz in pieces(s.MinZ, s.MaxZ, s.BlockTile) do
		for _, px in pieces(s.MinX, s.MaxX, s.BlockTile) do
			local _, emit = best(px[1], pz[1], px[2], pz[2])
			emit()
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
				.. ") 를 넘는다(BlockTile·ChunkColumns·MaxBandCells 조정)",
			0
		)
	end
	if stats.VoxelCells > tcfg.MaxVoxelCells then
		error(
			"Voxels 칸 수 "
				.. stats.VoxelCells
				.. " 가 Config.MapBuild.Terrain.MaxVoxelCells ("
				.. tcfg.MaxVoxelCells
				.. ") 를 넘는다(ClassifyMargin·ChunkColumns·MaxBandCells 조정, 지형 기복을 줄인다)",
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
	local s = derive(tcfg, plan, kit)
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
	local groundY, waterY, bedThick = s.GroundY, s.WaterY, s.BedThick
	local snowY = s.SnowY -- D-405: 눈선(nil = 눈 없음)
	-- 빠른 길(D-378): 물 격자(20 studs 칸, 칸 중심에서 해안·강 해석식으로 분류)에서 열이 든 칸 둘레 5×5 칸이 전부 육지면 그 열은 물이 아니다
	--   (가장 좁은 물길 폭 40 은 칸 간격 20 의 두 배라 어떤 물도 이 창 안의 칸 중심을 하나 이상 덮는다). 그런 열은 해안·강 깊이 계산(열마다 약 1.7µs)을 건너뛴다.
	local water = plan.Terrain.Water
	local useRaster = type(water) == "table" and type(water.Class) == "string" and type(water.CellSize) == "number"
	local waterFreeCache: { [number]: boolean } = {}
	local function waterFree(x: number, z: number): boolean
		if not useRaster then
			return false
		end
		local col = math.floor((x - water.OriginX) / water.CellSize)
		local row = math.floor((z - water.OriginZ) / water.CellSize)
		local key = row * 4096 + col
		local cached = waterFreeCache[key]
		if cached ~= nil then
			return cached
		end
		local free = true
		for r = row - 2, row + 2 do
			for c = col - 2, col + 2 do
				if
					r >= 0
					and r < water.Rows
					and c >= 0
					and c < water.Cols
					and string.byte(water.Class, r * water.Cols + c + 1) ~= 0
				then
					free = false
				end
			end
		end
		waterFreeCache[key] = free
		return free
	end
	for ix = 0, nx - 1 do
		local x = op.Min.x + (ix + 0.5) * v
		for iz = 0, nz - 1 do
			local z = op.Min.z + (iz + 0.5) * v
			local depth = if waterFree(x, z) then 0 else depthAtColumn(plan, kit, s.BedStep, x, z)
			local bedTop = groundY - depth
			local top = if depth <= 0 then landTop(s, x, z) else 0
			local bedRole = if depth > 0 then bedRoleAt(s, depth, x, z) else ROLE.Bed -- D-408: 심해의 최대 깊이 바다 열은 DeepBed
			for iy = 0, ny - 1 do
				local y0 = op.Min.y + iy * v
				local role, byte = ROLE.Air, 0
				if depth <= 0 then
					-- 육지 고체의 역할: 칸 아랫면이 눈선 이상이면 Snow, 아니면 Land
					local solid = if snowY ~= nil and y0 >= snowY then ROLE.Snow else ROLE.Land
					if y0 + v <= top then
						role, byte = solid, OCC_FULL
					elseif y0 < top then
						byte = occupancyByte((top - y0) / v)
						if byte > 0 then
							role = solid
						end
					end
				elseif y0 + v <= bedTop - bedThick then
					role, byte = ROLE.Land, OCC_FULL
				elseif y0 + v <= bedTop then
					role, byte = bedRole, OCC_FULL
				elseif y0 < bedTop then
					if y0 + v == waterY then
						-- 수면 바로 아래 층이 바닥을 가로지른다: 위에 물 층이 없으니 이 층이 물(머리말 예외)
						role, byte = ROLE.Water, OCC_FULL
					else
						byte = occupancyByte((bedTop - y0) / v)
						if byte > 0 then
							role = bedRole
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
