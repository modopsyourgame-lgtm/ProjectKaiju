--!strict
-- [Roblox] 맵 계획 모듈 묶음(MapKit). 순수 모듈은 서로 require 하지 않으므로(D-003) 이 묶음을 MapPlan.build(cfg, { Kit = MapKit }) 에 넘긴다.
-- Lune 용 같은 묶음: tests/support/MapKit.luau. 두 파일의 키는 같아야 한다(tests/unit/map/map_config.spec 가 검사).
-- 모듈을 추가하면 두 파일에 같이 추가한다. 이 파일을 require 하는 것은 3b 서버 서비스뿐이다.

local Shared = script.Parent
local Logic = Shared:WaitForChild("Logic")

return {
	Rng = require(Shared:WaitForChild("Util"):WaitForChild("Rng")),
	MapSpace = require(Logic:WaitForChild("MapSpace")),
	MapGeom = require(Logic:WaitForChild("MapGeom")),
	MapStreams = require(Logic:WaitForChild("MapStreams")),
	Coast = require(Logic:WaitForChild("Coast")),
	River = require(Logic:WaitForChild("River")),
	NavMask = require(Logic:WaitForChild("NavMask")),
	MapHeight = require(Logic:WaitForChild("MapHeight")),
	BridgePiers = require(Logic:WaitForChild("BridgePiers")),
	CityLayout = require(Logic:WaitForChild("CityLayout")),
	TownLayout = require(Logic:WaitForChild("TownLayout")),
	ForestLayout = require(Logic:WaitForChild("ForestLayout")),
	RoadNetwork = require(Logic:WaitForChild("RoadNetwork")),
	BaseLayout = require(Logic:WaitForChild("BaseLayout")),
	SpawnPlan = require(Logic:WaitForChild("SpawnPlan")),
	PlanHash = require(Logic:WaitForChild("PlanHash")),
}
