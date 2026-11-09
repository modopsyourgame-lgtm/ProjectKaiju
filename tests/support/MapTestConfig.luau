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

-- Config.Map 섹션 원본(읽기 전용으로 취급)
function TestConfig.default()
	return require("../../src/shared/Config/Map")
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
