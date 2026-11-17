--!strict
-- [순수] 이름 붙인 난수 스트림(3a단계 geo). 계약: docs/stages/stage-3a.md §3.2, 결정 D-055.
--
-- 맵 계획의 모든 무작위는 Config.Map.Seed 하나에서 나온다. 생성 단계(마을 위치, 건물 크기, 나무 …)마다 "이름"이 다른 스트림을 쓰고,
-- 스트림은 Util/Rng.fork(salt = 이름의 32비트 해시)로 파생한다. 그래서 단계를 추가해도 앞 단계 결과가 변하지 않는다.
-- 규칙: get(name) 은 매번 "처음 상태의 새 생성기"를 돌려준다(호출 순서·횟수와 무관). 같은 이름 = 같은 수열, 다른 이름 = 다른 수열.
-- 사용자 쪽(layout/roads) 규칙: 스트림 이름은 반드시 아래 Names 상수(+ key 로 만든 하위 이름)로만 만든다. math.random·Random.new·os.time 금지.
-- Rng 모듈은 주입한다(순수 모듈은 require 금지): MapStreams.new(rngModule, seed).

local MapStreams = {}

-- 스트림 이름 상수. 한 곳에서만 쓴다(같은 이름을 두 곳이 쓰면 두 곳의 난수가 똑같아진다 → 스펙이 이름 유일성을 검사).
MapStreams.Names = {
	CityLots = "Cities.Lots", -- 구역별: key(CityLots, zoneId) — 부지 개수·건물 종류·크기·층수
	CityHubs = "Cities.Hubs", -- 허브 탐색 동률 처리
	TownSites = "Towns.Sites", -- 포아송 원판 후보 점
	TownHouses = "Towns.Houses", -- 마을별: key(TownHouses, townId) — 집 크기·층수·거리 방향
	ForestClusters = "Forest.Clusters", -- 군집 중심 후보
	ForestTrees = "Forest.Trees", -- 군집별: key(ForestTrees, 군집번호) — 나무 위치·크기
	RoadTiebreak = "Roads.Tiebreak", -- 경로 탐색 동률 처리
	SpawnCivilian = "Spawn.Civilian", -- 민간인 안전 지점 선택
	SpawnMonsterLand = "Spawn.MonsterLand", -- 괴수 육지 지점 후보
	SpawnMonsterSea = "Spawn.MonsterSea", -- 괴수 바다 지점 후보
	SpawnMonsterAir = "Spawn.MonsterAir", -- 항공형 괴수 맵 가장자리 지점 후보(D-377)
	SpawnVehicles = "Spawn.Vehicles", -- 차량 기본 스폰 지점 선택
}

export type Streams = {
	Seed: number,
	Rng: any, -- 주입된 Util/Rng 모듈
}

local TWO32 = 4294967296
local FNV_OFFSET = 2166136261 -- 0x811C9DC5
-- FNV 소수 16777619 = 2^24 + 403. hash * 소수 를 32비트로 줄일 때 중간값이 2^53 을 넘지 않도록 쪼갠다.
local FNV_PRIME_LOW = 403
local TWO24 = 16777216

-- 이름의 32비트 해시(FNV-1a, 0 ~ 2^32-1 의 정수). 모든 중간값이 2^53 미만이라 Roblox·Lune 에서 같다.
function MapStreams.salt(name: string): number
	local hash = FNV_OFFSET
	for i = 1, #name do
		hash = bit32.bxor(hash, string.byte(name, i))
		hash = ((hash % 256) * TWO24 + hash * FNV_PRIME_LOW) % TWO32
	end
	return hash
end

-- "이름/하위키" 형식의 이름을 만든다. 하위키는 문자열 또는 숫자.
function MapStreams.key(name: string, sub: string | number): string
	if type(sub) ~= "string" and type(sub) ~= "number" then
		error("MapStreams.key: 하위키는 문자열 또는 숫자여야 한다: " .. typeof(sub))
	end
	return name .. "/" .. tostring(sub)
end

function MapStreams.new(rngModule: any, seed: number): Streams
	if type(rngModule) ~= "table" or type(rngModule.new) ~= "function" or type(rngModule.fork) ~= "function" then
		error("MapStreams.new: rngModule 은 new/fork 를 가진 Util/Rng 모듈이어야 한다")
	end
	if type(seed) ~= "number" or seed ~= seed then
		error("MapStreams.new: seed 는 숫자여야 한다: " .. tostring(seed))
	end
	return { Seed = seed, Rng = rngModule }
end

-- 이름 붙은 새 생성기(Util/Rng 객체). 호출할 때마다 처음 상태로 새로 만든다. 빈 문자열 이름은 오류.
function MapStreams.get(streams: Streams, name: string): any
	if type(name) ~= "string" or name == "" then
		error("MapStreams.get: 스트림 이름은 비어 있지 않은 문자열이어야 한다")
	end
	local root = streams.Rng.new(streams.Seed)
	return streams.Rng.fork(root, MapStreams.salt(name))
end

return MapStreams
