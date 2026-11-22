--!nonstrict
-- 맵 계획 시험용 설정 도우미(Lune). 스펙이 전체 설정(수 초) 대신 빠르게 돌릴 때 쓴다.
--   local TestConfig = require("../../support/MapTestConfig")
--   local cfg = TestConfig.fast()           -- Config.Map 의 깊은 복사본 + 축소 값(아래). 원본 Config 는 건드리지 않는다.
--   local cfg2 = TestConfig.withSeed(cfg, 99)
-- fast() 가 줄이는 것: 래스터·경로 격자·도시 블록을 굵게, 숲 군집 수를 작게. 사양 좌표·하구 폭 같은 기하는 그대로라서 불변식(해안·강·도시·기지 위치)은 같다.
-- 지름길: 폭이 좁은 지류(40~60 studs)는 굵은 래스터(셀 100)에서 끊길 수 있으므로 "강 연속성·항행 마스크 일관성" 스펙은 fast() 가 아니라 기본 래스터(20)로 geo 만 만든다.

local TestConfig = {}

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value do
		copy[k] = deepCopy(v)
	end
	return copy
end

-- 지금 게임이 쓰는 Config.Map 섹션 원본(읽기 전용으로 취급). 사양 불변식·성능·미리보기 도구가 이것을 쓴다(D-382: 한 변 15000).
function TestConfig.shipped()
	return require("../../src/shared/Config/Map")
end

-- 기하·알고리즘 단위 시험의 기준 설정: 옛 맵 배치(v2, tests/support/MapReferenceConfig = D-405 직전의 Config.Map 사본)에서 맵 한 변이 10000 이던 때(D-377~D-381)의 값. 해안선·강·도시·기지 시험이 손으로 적은 월드 좌표(정규화 × 10000 - 5000)와
-- 열 수(500 x 500)를 쓰기 때문에, 배포 크기가 바뀌어도 이 시험들이 흔들리지 않도록 크기만 되돌린 복사본이다(좌표·폭·반지름은 같다 — 크기에 묶인 숲 밀도 두 값만 되돌린다).
-- 배포 설정(shipped)의 맵이 사양을 지키는지는 map_invariants·mapplan_budget 시험과 tools/map 이 shipped 로 따로 검사한다.
local REFERENCE_SIZE = 10000
local REFERENCE_FOREST = { ClusterCount = 440, MaxTrees = 8000 }
local REFERENCE_SEED = 7340517 -- D-382 전의 기본 시드(배포 시드는 6 으로 바뀌었다)
local REFERENCE_TOWN_SPARES = { SpareCandidates = 4, QuotaSpare = 3 } -- D-382 전의 예비 마을 후보 수

function TestConfig.default()
	-- D-405: 배포 맵이 새 배치(v3)로 바뀌어서 기준 설정은 옛 배치(v2)를 얼린 사본(MapReferenceConfig)을 쓴다. 손으로 적은 옛 좌표 시험은 이 설정으로 그대로 통과한다.
	local cfg = deepCopy(require("./MapReferenceConfig"))
	cfg.Size = REFERENCE_SIZE
	cfg.Forest.ClusterCount = REFERENCE_FOREST.ClusterCount
	cfg.Forest.MaxTrees = REFERENCE_FOREST.MaxTrees
	cfg.Seed = REFERENCE_SEED
	cfg.Towns.SpareCandidates = REFERENCE_TOWN_SPARES.SpareCandidates
	cfg.Towns.QuotaSpare = REFERENCE_TOWN_SPARES.QuotaSpare
	return cfg
end

function TestConfig.fast()
	local cfg = deepCopy(TestConfig.default())
	cfg.Raster.CellSize = 100 -- 임시값(시험용)
	cfg.Roads.CellSize = 200 -- 임시값(시험용)
	cfg.Cities.BlockSize = 400 -- 임시값(시험용)
	cfg.Forest.ClusterCount = 40 -- 임시값(시험용)
	return cfg
end

function TestConfig.withSeed(cfg, seed)
	local copy = deepCopy(cfg)
	copy.Seed = seed
	return copy
end

return TestConfig
