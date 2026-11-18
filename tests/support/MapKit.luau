--!nonstrict
-- 맵 계획 모듈 묶음(Lune 용). Roblox 용은 src/shared/MapKit.luau(키가 같아야 한다).
-- 사용: local Kit = require("../../support/MapKit")  →  MapPlan.build(cfg, { Kit = Kit })
-- 스텁(미구현) 모듈도 불러지므로(호출할 때만 오류) 구현 순서와 상관없이 쓸 수 있다.

local function load(path)
	return require("../../src/shared/" .. path)
end

return {
	Rng = load("Util/Rng"),
	MapSpace = load("Logic/MapSpace"),
	MapGeom = load("Logic/MapGeom"),
	MapStreams = load("Logic/MapStreams"),
	Coast = load("Logic/Coast"),
	River = load("Logic/River"),
	NavMask = load("Logic/NavMask"),
	MapHeight = load("Logic/MapHeight"),
	BridgePiers = load("Logic/BridgePiers"),
	CityLayout = load("Logic/CityLayout"),
	TownLayout = load("Logic/TownLayout"),
	ForestLayout = load("Logic/ForestLayout"),
	RoadNetwork = load("Logic/RoadNetwork"),
	BaseLayout = load("Logic/BaseLayout"),
	SpawnPlan = load("Logic/SpawnPlan"),
	PlanHash = load("Logic/PlanHash"),
}
