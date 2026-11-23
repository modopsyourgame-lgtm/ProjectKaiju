--!nonstrict
-- [도구 라이브러리, Lune] 지금 소스가 만들 지형의 "지문"을 계산한다(D-407). 굽기 명령(scripts/bake_map)이 baked/terrain.manifest.json 에 적고,
-- 검사(tests/unit/map/terrain_bake.spec)가 같은 계산을 다시 해서 구운 지형이 지금 소스와 같은지 비교한다.
--
--   PlanHash    배포 설정(Config.Map)으로 만든 맵 계획의 Hash
--   BakeKey     Logic/TerrainBake.key(계획 Hash + 지형 설정) — 서버가 장소 파일의 Attr.TerrainBakeKey 와 비교하는 열쇠
--   VoxelDigest 지형 연산 목록(Block 의 역할·범위, Voxels 의 범위·칸 수)과 Voxels 칸의 모든 바이트(재질·점유)의 SHA-256 요약.
--               지형 규칙 코드(TerrainPlan.build/chunkData)가 바뀌면 설정이 같아도 달라진다.
--   Ops / Blocks / VoxelChunks / VoxelCells  규모(정보)
-- 계산 시간은 계획 생성(약 20초) + 연산 목록 + chunkData 전체(약 40초)다.

local serde = require("@lune/serde")
local MapPlan = require("../../../src/shared/Logic/MapPlan")
local TerrainPlan = require("../../../src/shared/Logic/TerrainPlan")
local TerrainBake = require("../../../src/shared/Logic/TerrainBake")
local PlanHash = require("../../../src/shared/Logic/PlanHash")
local Kit = require("../../../tests/support/MapKit")
local TestConfig = require("../../../tests/support/MapTestConfig")
local MapBuild = require("../../../src/shared/Config/MapBuild")

local TerrainBakeData = {}

local function hex(algorithm: string, text: string): string
	return serde.hash(algorithm, text)
end

-- cfg: 맵 설정(기본 = 배포 Config.Map). 반환: 위 표의 필드를 가진 표.
function TerrainBakeData.compute(cfg: any?): any
	local mapConfig = cfg or TestConfig.shipped()
	local plan = MapPlan.build(mapConfig, { Kit = Kit })
	local kit = TerrainBake.kit({ Coast = Kit.Coast, River = Kit.River, MapHeight = Kit.MapHeight }, mapConfig)
	local tcfg = MapBuild.Terrain
	local result = TerrainPlan.build(tcfg, plan, kit)

	local parts = table.create(#result.Ops)
	for index, op in result.Ops do
		local min = op.Min
		if op.Kind == "Block" then
			parts[index] =
				string.format("B%d:%s:%s:%s:%s:%s:%s", op.Role, min.x, min.y, min.z, op.Max.x, op.Max.y, op.Max.z)
		else
			local data = TerrainPlan.chunkData(tcfg, plan, kit, op)
			parts[index] = string.format(
				"V%s:%s:%s:%d:%d:%d:%s:%s",
				min.x,
				min.y,
				min.z,
				op.Dims.nx,
				op.Dims.ny,
				op.Dims.nz,
				hex("sha256", data.Mat),
				hex("sha256", data.Occ)
			)
		end
	end

	return {
		PlanHash = plan.Hash,
		BakeKey = TerrainBake.key(PlanHash, plan.Hash, tcfg, TerrainBake.deepSeaX(mapConfig)),
		VoxelDigest = hex("sha256", table.concat(parts, "\n")),
		Ops = result.Stats.Ops,
		Blocks = result.Stats.Blocks,
		VoxelChunks = result.Stats.VoxelChunks,
		VoxelCells = result.Stats.VoxelCells,
	}
end

-- 구운 지형 manifest(baked/terrain.manifest.json 을 읽은 표)와 지금 소스의 지문(compute 결과)을 비교한다. 다른 항목마다 한 줄씩 설명을 돌려준다(맞으면 빈 목록).
function TerrainBakeData.diff(manifest: any, current: any): { string }
	local problems = {}
	local labels = {
		PlanHash = "맵 계획 해시(배치·시드·높이가 바뀜)",
		BakeKey = "지형 열쇠(계획 또는 Config.MapBuild.Terrain 설정이 바뀜)",
		VoxelDigest = "복셀 전체 요약(지형 규칙 코드나 연산이 바뀜)",
		Ops = "연산 수",
		VoxelCells = "복셀 칸 수",
	}
	for _, key in { "PlanHash", "BakeKey", "VoxelDigest", "Ops", "VoxelCells" } do
		if manifest[key] ~= current[key] then
			table.insert(
				problems,
				string.format(
					"%s: 구운 값 %s ≠ 지금 소스 %s",
					labels[key],
					tostring(manifest[key]),
					tostring(current[key])
				)
			)
		end
	end
	return problems
end

return TerrainBakeData
