--!nonstrict
-- [도구] 지형 생성 규모·시간 측정(Lune). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run tools/map/terrainstats
--
-- 계획 생성 시간, TerrainPlan.build 시간·연산 수·Voxels 칸 수, chunkData 표본 속도와 전체 예상 시간을 출력한다.
-- Studio 의 실제 WriteVoxels 시간은 별도다(Studio 에서 `[Kaiju][Map]` 로그로 잰다). 이 숫자는 순수 계산(Lune) 몫만 보여 준다.
local MapPlan = require("../../src/shared/Logic/MapPlan")
local TerrainPlan = require("../../src/shared/Logic/TerrainPlan")
local Kit = require("../../tests/support/MapKit")
local TestConfig = require("../../tests/support/MapTestConfig")
local MapBuild = require("../../src/shared/Config/MapBuild")
local datetime = require("@lune/datetime")

local function now(): number
	return datetime.now().unixTimestampMillis / 1000
end

local cfg = TestConfig.shipped()
local t0 = now()
local plan = MapPlan.build(cfg, { Kit = Kit })
local planSeconds = now() - t0

local TerrainBake = require("../../src/shared/Logic/TerrainBake")
local kit = TerrainBake.kit({ Coast = Kit.Coast, River = Kit.River, MapHeight = Kit.MapHeight }, cfg)
local tcfg = table.clone(MapBuild.Terrain)
tcfg.MaxVoxelCells = 1e12 -- 측정이라 상한에 걸리지 않게(실제 상한과의 비교는 아래에 출력)
tcfg.MaxOps = 1e9

local t1 = now()
local result = TerrainPlan.build(tcfg, plan, kit)
local buildSeconds = now() - t1
local stats = result.Stats

local samples = {}
for _, op in result.Ops do
	if op.Kind == "Voxels" then
		table.insert(samples, op)
	end
end
local sampleCount = math.min(60, #samples)
local t2 = now()
local sampleCells = 0
for i = 1, sampleCount do
	local op = samples[math.max(1, math.floor(i * #samples / sampleCount))]
	TerrainPlan.chunkData(tcfg, plan, kit, op)
	sampleCells += op.Dims.nx * op.Dims.ny * op.Dims.nz
end
local sampleSeconds = now() - t2
local rate = sampleCells / math.max(sampleSeconds, 1e-9)

print(
	string.format(
		"계획 생성 %.2f 초(건물 %d · 나무 %d · 도로 선분 %d · 다리 %d)",
		planSeconds,
		#plan.Buildings,
		#plan.Trees,
		#plan.Roads.Segments,
		#plan.Roads.Bridges
	)
)
print(
	string.format(
		"TerrainPlan.build %.3f 초: 연산 %d(Block %d + Voxels %d) / 한도 %d",
		buildSeconds,
		stats.Ops,
		stats.Blocks,
		stats.VoxelChunks,
		MapBuild.Terrain.MaxOps
	)
)
print(
	string.format(
		"Voxels 칸 수 %d / 한도 %d (밴드 육지 %d · 경계 %d)",
		stats.VoxelCells,
		MapBuild.Terrain.MaxVoxelCells,
		stats.BandCells or 0,
		stats.EdgeCells or 0
	)
)
print(
	string.format(
		"타일: 평탄 육지 %d · 바다 %d · 기복 육지(밴드) %d · 경계 %d",
		stats.UniformLandTiles,
		stats.UniformSeaTiles,
		stats.BandTiles or 0,
		stats.EdgeTiles
	)
)
print(
	string.format(
		"chunkData 표본 %d개 %.3f 초 = 초당 %.1f 백만 칸 → 전체 예상 %.1f 초",
		sampleCount,
		sampleSeconds,
		rate / 1e6,
		stats.VoxelCells / rate
	)
)
print("계획 해시", plan.Hash)
