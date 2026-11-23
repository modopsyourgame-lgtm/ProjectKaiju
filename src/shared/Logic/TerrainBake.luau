--!strict
-- [순수] 구운 지형 열쇠(D-407)와 지형 계산에 넘기는 kit 도우미. 서버(Roblox)와 검사 도구(Lune)가 같은 값을 만들어야 해서 순수 함수로 둔다(의존성은 인자로 주입, require 없음).
--
-- 열쇠 = PlanHash.of({ Plan = 계획 Hash, Terrain = Config.MapBuild.Terrain, DeepSeaX = 심해 시작 월드 x }):
--   · 계획(Plan.Hash)이 바뀌면(해안·강·높이·시드 …) 열쇠가 바뀐다.
--   · 지형 설정(눈선·재질·타일 크기·심해 바닥 …)이 바뀌어도 계획 Hash 는 그대로라서, 설정 표를 같이 섞어 열쇠가 바뀌게 한다.
--   · 심해 시작 x(Config.Map.Coast.DeepSea.X)는 지형(심해 바닥, D-408)에만 쓰이고 계획 Hash 에는 안 들어가므로 따로 섞는다.
-- 장소 파일에 저장된 열쇠(Workspace Attr.TerrainBakeKey)가 이번 열쇠와 같을 때만 서버가 지형 생성을 건너뛴다(src/server/Map/TerrainPhase).
-- 지형 규칙 코드(TerrainPlan.chunkData 등)가 바뀐 것은 열쇠로 알 수 없어서, 검사 단계(tests/unit/map/terrain_bake.spec)가 복셀 전체의 요약(VoxelDigest)을 따로 비교한다.

local TerrainBake = {}

-- 심해 시작 월드 x(없으면 nil). mapConfig = Config.Map.
function TerrainBake.deepSeaX(mapConfig: any): number?
	local coast = mapConfig.Coast
	if type(coast) ~= "table" or type(coast.DeepSea) ~= "table" then
		return nil
	end
	return coast.DeepSea.X * mapConfig.Size - mapConfig.Size / 2
end

-- TerrainPlan.build / chunkData 에 넘기는 kit: 기본 kit({ Coast, River, MapHeight }) + 심해 시작 x. 기본 kit 은 바꾸지 않고 복사본을 돌려준다.
function TerrainBake.kit(baseKit: any, mapConfig: any): any
	local kit = table.clone(baseKit)
	kit.DeepSeaX = TerrainBake.deepSeaX(mapConfig)
	return kit
end

-- planHashModule: Logic/PlanHash 와 같은 모양({ of: (value) -> string }). planHash: 계획의 Hash. terrainConfig: Config.MapBuild.Terrain. deepSeaX: TerrainBake.deepSeaX(Config.Map).
function TerrainBake.key(planHashModule: any, planHash: string, terrainConfig: any, deepSeaX: number?): string
	return planHashModule.of({ Plan = planHash, Terrain = terrainConfig, DeepSeaX = deepSeaX })
end

return TerrainBake
