--!nonstrict
-- 맵 새 배치(v3, D-405) 전용 시험. 두 가지를 본다:
--   ① 일반화한 규칙 — 마을은 서쪽 산맥(Regions 의 TownSites = false)에 두지 않는다 · 괴수 스폰 지역 이름표(Regions.MonsterLand = "이름")와 심해(Coast.DeepSea) · 남쪽 해안선이 없는 해안(맵 남쪽 가장자리에 바다 띠 없음).
--   ② 새 배치의 모양 — 기지 5곳·마을 25곳·섬 12개·큰 강 3개·눈 덮인 봉우리·심해가 지금 배포 설정(Config.Map)과 계획에서 그대로 보인다.
-- 변이 시험: 핵심 줄을 망가뜨린 TownLayout·SpawnPlan 사본이 점검에 "잡히는지" 확인한다(원본은 통과).
-- 옛 배치(v2)의 손으로 적은 좌표 시험은 tests/support/MapReferenceConfig(MapTestConfig.default)로 그대로 남아 있다.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local MapPlan = t.load("shared/Logic/MapPlan")
	local Habitats = t.load("shared/Data/Habitats")
	local cfg = TestConfig.shipped()
	local half = cfg.Size / 2
	local plan = MapPlan.build(cfg, { Kit = Kit })

	local function worldOf(nx, nz)
		return (nx - 0.5) * cfg.Size, (nz - 0.5) * cfg.Size
	end
	local function worldX(nx)
		return (nx - 0.5) * cfg.Size
	end
	local function worldZ(nz)
		return (nz - 0.5) * cfg.Size
	end

	local function distToRect(rect, x, z)
		local dx = math.max(rect.x0 - x, 0, x - rect.x1)
		local dz = math.max(rect.z0 - z, 0, z - rect.z1)
		return math.sqrt(dx * dx + dz * dz)
	end

	-- Regions 중 조건을 만족하는 것의 (이름, 중심 x, 중심 z, 반지름) 목록
	local function regionsWhere(predicate)
		local list = {}
		for name, region in cfg.Regions do
			if predicate(region, name) then
				local x, z = worldOf(region.X, region.Z)
				table.insert(list, { Name = name, X = x, Z = z, Radius = region.Radius })
			end
		end
		return list
	end

	local function insideAny(list, x, z, fraction)
		for _, region in list do
			local dx, dz = x - region.X, z - region.Z
			if math.sqrt(dx * dx + dz * dz) <= region.Radius * fraction then
				return true
			end
		end
		return false
	end

	-- 스폰 계획을 (변이 모듈로) 다시 만든다: 같은 계획 조각·같은 난수
	local function spawnWith(module)
		local ctx = {
			Cfg = cfg,
			Kit = Kit,
			Streams = Kit.MapStreams.new(Kit.Rng, cfg.Seed),
			Coast = plan.Terrain.Coast,
			Rivers = plan.Terrain.Rivers,
			Water = plan.Terrain.Water,
			Step = function() end,
		}
		return module.build(ctx, {
			Zones = plan.Zones,
			Bases = plan.Bases,
			Towns = plan.Towns,
			Buildings = plan.Buildings,
			Roads = { Segments = plan.Roads.Segments, Bridges = plan.Roads.Bridges },
		})
	end

	local function monstersOf(spawn)
		local land, sea, air = {}, {}, {}
		for _, point in spawn.Monster do
			if point.Surface == "Sea" then
				table.insert(sea, point)
			elseif point.Region == "Edge" then
				table.insert(air, point)
			else
				table.insert(land, point)
			end
		end
		return land, sea, air
	end

	-- 스폰 점검: 오류 문구 목록(비어 있으면 통과)
	local function spawnProblems(spawn)
		local problems = {}
		local land, sea = monstersOf(spawn)
		local west = regionsWhere(function(region)
			return region.MonsterLand ~= nil
		end)
		local deepX = (cfg.Coast.DeepSea.X - 0.5) * cfg.Size
		for _, point in land do
			if point.Region ~= "WestMountains" then
				table.insert(problems, "육지형 이름표 " .. tostring(point.Region))
			end
			if not insideAny(west, point.x, point.z, 1) then
				table.insert(problems, "육지형이 서쪽 산맥 원 밖 " .. point.Id)
			end
		end
		for _, point in sea do
			if point.x < deepX then
				table.insert(problems, "바다형이 심해 밖 " .. point.Id)
			end
		end
		return problems
	end

	t.describe(
		"괴수 스폰(D-405): 육지형 = 서쪽 산맥 가장자리, 바다형 = 심해, 항공형 = 맵 가장자리",
		function()
			local spawn = plan.Spawn
			local land, sea, air = monstersOf(spawn)
			local sp = cfg.Spawn

			t.test(
				'육지형은 모두 서쪽 산맥(WestRange 원) 가장자리 띠에 있고 이름표가 "WestMountains"(서식지 표의 이름)다',
				function()
					expect(#land).toBe(sp.MonsterLandPoints)
					local west = regionsWhere(function(region)
						return region.MonsterLand ~= nil
					end)
					expect(#west).toBe(10)
					for _, point in land do
						expect(point.Surface).toBe("Land")
						expect(point.Region).toBe("WestMountains")
						-- 어느 한 산맥 원의 가장자리 띠(중심에서 MonsterRegionInner × 반지름 이상, 반지름 이하)에 있다
						local inBand = false
						for _, region in west do
							local d = math.sqrt((point.x - region.X) ^ 2 + (point.z - region.Z) ^ 2)
							inBand = inBand
								or (d >= sp.MonsterRegionInner * region.Radius - 0.1 and d <= region.Radius + 0.1)
						end
						expect({ point.Id, inBand }).toEqual({ point.Id, true })
						-- 산맥은 맵 서쪽이다(x 0.18 안쪽)
						expect(point.x <= worldX(0.18) + 1).toBe(true)
					end
					expect(table.find(Habitats.Info.Land.SpawnRegions, "WestMountains") ~= nil).toBe(true)
				end
			)

			t.test(
				"바다형은 모두 심해(x >= Coast.DeepSea.X)의 바깥 바다이고 해안·섬에서 MonsterSeaShoreDistance 이상 떨어져 있다",
				function()
					expect(#sea).toBe(sp.MonsterSeaPoints)
					local deepX = (cfg.Coast.DeepSea.X - 0.5) * cfg.Size
					for _, point in sea do
						expect(point.Region).toBe("OuterSea")
						expect({ point.Id, point.x >= deepX }).toEqual({ point.Id, true })
						expect(
							Kit.Coast.distanceToShore(plan.Terrain.Coast, point.x, point.z)
								>= sp.MonsterSeaShoreDistance
						).toBe(true)
						expect(Kit.NavMask.isNavigableIn(plan.Terrain.Water, point.x, point.z)).toBe(true)
					end
				end
			)

			t.test(
				"항공형은 맵 가장자리(MonsterEdgeBand 안) 육지이고, 모든 괴수 점은 기지에서 MonsterBaseDistance 이상 떨어져 있다",
				function()
					expect(#air).toBe(sp.MonsterAirPoints)
					for _, point in air do
						local onEdge = point.x <= -half + sp.MonsterEdgeBand + 1
							or point.z <= -half + sp.MonsterEdgeBand + 1
						expect({ point.Id, onEdge }).toEqual({ point.Id, true })
					end
					for _, point in spawn.Monster do
						for _, base in plan.Bases do
							local rect = Kit.MapGeom.rectFromCenter(
								base.Center.x,
								base.Center.z,
								base.Footprint.w,
								base.Footprint.d,
								base.Yaw
							)
							expect(distToRect(rect, point.x, point.z) >= sp.MonsterBaseDistance - 0.1).toBe(true)
						end
					end
				end
			)

			t.test(
				"원본 SpawnPlan 은 점검을 통과하고, 변이(심해 제한 없음·산맥 이름표 없음)는 점검에 걸린다",
				function()
					local SpawnPlan = require("../../../src/shared/Logic/SpawnPlan")
					expect(spawnProblems(spawnWith(SpawnPlan))).toEqual({})
					local noDeep = Mutate.load(
						"src/shared/Logic/SpawnPlan.luau",
						"and (deepMinX == nil or x >= deepMinX)",
						"and true"
					)
					expect(#spawnProblems(spawnWith(noDeep)) > 0).toBe(true)
					local noLabel =
						Mutate.load("src/shared/Logic/SpawnPlan.luau", 'type(region.MonsterLand) == "string"', "false")
					expect(#spawnProblems(spawnWith(noLabel)) > 0).toBe(true)
					local anyRegion = Mutate.load(
						"src/shared/Logic/SpawnPlan.luau",
						"			if region.MonsterLand ~= nil then\n				table.insert(landRegions, name)",
						"			if true then\n				table.insert(landRegions, name)"
					)
					expect(#spawnProblems(spawnWith(anyRegion)) > 0).toBe(true) -- 산록·북쪽 구릉 원도 쓰면 산맥 밖 점이 생긴다
				end
			)
		end
	)

	t.describe(
		"마을(D-405): 25곳 — 해안·강가 6 · 섬 3 · 산록 4, 서쪽 산맥 안에는 없다",
		function()
			local mountains = regionsWhere(function(region)
				return region.TownSites == false
			end)

			t.test("마을 수·지역 몫·집 수가 설정과 맞고 경고가 없다", function()
				expect(#plan.Towns).toBe(cfg.Towns.Count)
				expect(plan.Warnings).toEqual({})
				local byRegion = {}
				for _, town in plan.Towns do
					byRegion[town.Region] = (byRegion[town.Region] or 0) + 1
					expect(#town.HouseIds >= cfg.Towns.HousesMin and #town.HouseIds <= cfg.Towns.HousesMax).toBe(true)
				end
				for region, minimum in cfg.Towns.MinByRegion do
					expect({ region, (byRegion[region] or 0) >= minimum }).toEqual({ region, true })
				end
			end)

			t.test(
				"서쪽 산맥(TownSites = false 원 안쪽 NoTownFraction)에는 마을이 없고, 산록 마을은 산록·북쪽 구릉 원 안에 있다",
				function()
					expect(#mountains).toBe(15) -- WestRange 10 + WestSummit 5
					for _, town in plan.Towns do
						expect({ town.Id, insideAny(mountains, town.Center.x, town.Center.z, cfg.Towns.NoTownFraction) }).toEqual({
							town.Id,
							false,
						})
					end
					local foothills = regionsWhere(function(region)
						return region.TownSites ~= false
					end)
					local highland = 0
					for _, town in plan.Towns do
						if town.Region == "Highland" then
							highland += 1
							expect(insideAny(foothills, town.Center.x, town.Center.z, cfg.Towns.HighlandFraction)).toBe(
								true
							)
						end
					end
					expect(highland >= cfg.Towns.MinByRegion.Highland).toBe(true)
				end
			)

			t.test(
				"섬 마을은 섬 안에 있고 도로 노드가 없다(섬은 다리로 잇지 않는다)",
				function()
					local nodeOf = {}
					for _, node in plan.Roads.Nodes do
						nodeOf[node.Id] = true
					end
					local islandTowns = 0
					for _, town in plan.Towns do
						if town.Island then
							islandTowns += 1
							expect(Kit.Coast.islandAt(plan.Terrain.Coast, town.Center.x, town.Center.z) ~= nil).toBe(
								true
							)
							expect(nodeOf["Town:" .. town.Id]).toBeNil()
						end
					end
					expect(islandTowns >= cfg.Towns.MinByRegion.Island).toBe(true)
				end
			)

			t.test(
				"변이: 서쪽 산맥 제외 규칙(inNoTownRegion)을 끄면 산맥 안에 마을 자리가 생긴다(원본은 없다)",
				function()
					local function sitesWith(module)
						local ctx = {
							Cfg = cfg,
							Kit = Kit,
							Streams = Kit.MapStreams.new(Kit.Rng, cfg.Seed),
							Coast = plan.Terrain.Coast,
							Rivers = plan.Terrain.Rivers,
							Water = plan.Terrain.Water,
							Step = function() end,
						}
						return module.sites(ctx, plan.Zones, plan.Bases)
					end
					local function inMountains(sites)
						local n = 0
						for _, site in sites do
							if insideAny(mountains, site.Center.x, site.Center.z, cfg.Towns.NoTownFraction) then
								n += 1
							end
						end
						return n
					end
					local TownLayout = require("../../../src/shared/Logic/TownLayout")
					expect(inMountains(sitesWith(TownLayout))).toBe(0)
					local off = Mutate.load(
						"src/shared/Logic/TownLayout.luau",
						"		if inNoTownRegion(cx, cz) then\n			return false\n		end\n",
						""
					)
					expect(inMountains(sitesWith(off)) > 0).toBe(true)
				end
			)
		end
	)

	t.describe("새 배치의 모양(D-405)", function()
		t.test(
			"기지 5곳은 육지 위에 있고 해군기지 둘의 부두는 해안에 닿아 함선 소환 지점이 항행 가능한 바다다",
			function()
				expect(#plan.Bases).toBe(5)
				for _, base in plan.Bases do
					expect(Kit.NavMask.classAt(plan.Terrain.Water, base.Center.x, base.Center.z)).toBe(0)
					if base.Kind == "Naval" then
						expect(#base.ShipSpawns).toBe(3)
						for _, ship in base.ShipSpawns do
							expect(Kit.NavMask.isNavigableIn(plan.Terrain.Water, ship.Center.x, ship.Center.z)).toBe(
								true
							)
							-- 함선은 바다로 나갈 수 있다: 소환 지점이 항행 가능한 바다(class 1)다
							expect(Kit.Coast.isSea(plan.Terrain.Coast, ship.Center.x, ship.Center.z)).toBe(true)
						end
					end
				end
				-- 동쪽 만 해군기지는 맵 동쪽(x 0.62 둘레), 남쪽 만 해군기지는 맵 남쪽(z 0.90 둘레)
				local east, south
				for _, base in plan.Bases do
					if base.Id == "BaseNaval" then
						east = base
					elseif base.Id == "BaseSouthwest" then
						south = base
					end
				end
				expect(east.Center.x > worldX(0.6) and east.Center.z < worldZ(0.55)).toBe(true)
				expect(south.Center.z > worldZ(0.85)).toBe(true)
			end
		)

		t.test(
			"섬 12개·큰 강 3개·눈 덮인 봉우리: 계획에 모두 있고 봉우리 높이가 산맥 범위 위(280 이상)다",
			function()
				expect(#plan.Terrain.Coast.Islands).toBe(12)
				local mainRivers = 0
				for _, river in plan.Terrain.Rivers do
					if river.Kind == "Main" then
						mainRivers += 1
					end
				end
				expect(mainRivers).toBe(3)
				local grid = plan.Terrain.Height
				local summit = cfg.Regions.WestSummit3
				local x, z = worldOf(summit.X, summit.Z)
				local height = Kit.MapHeight.at(grid, x, z)
				expect(height >= cfg.Heights.Ranges.Peak.Min).toBe(true)
				expect(height <= cfg.Heights.Ranges.Peak.Max).toBe(true)
				expect(grid.Max >= cfg.Heights.Ranges.Peak.Min).toBe(true)
			end
		)

		t.test(
			"눈선(MapBuild.Terrain.SnowLine) 위 육지는 서쪽 산맥(x 0.20 안쪽)에만 있고 눈 덮인 봉우리가 실제로 눈선을 넘는다",
			function()
				local MapBuild = t.load("shared/Config/MapBuild")
				local snowLine = MapBuild.Terrain.SnowLine
				local grid = plan.Terrain.Height
				local over, outside = 0, 0
				for row = 0, grid.Rows - 1, 2 do
					for col = 0, grid.Cols - 1, 2 do
						if Kit.MapHeight.cell(grid, col, row) >= snowLine then
							over += 1
							local nx = (grid.OriginX + (col + 0.5) * grid.CellSize) / cfg.Size + 0.5
							if nx > 0.2 then
								outside += 1
							end
						end
					end
				end
				expect(over).toBeGreaterThan(200) -- 봉우리 5개의 눈 덮인 면적
				expect(outside).toBe(0)
				expect(snowLine).toBeGreaterThan(cfg.Forest.MaxHeight) -- 눈선은 수목한계선(나무가 서는 최고 높이) 위다
				expect(snowLine).toBeLessThan(grid.Max) -- 가장 높은 봉우리가 눈선보다 높다
			end
		)

		t.test(
			"남쪽 해안선이 없는 해안: 맵 남쪽 가장자리(서쪽 절반)에 바다 띠가 없고 남쪽 만은 x 0.42 부근까지만 들어온다",
			function()
				local coast = plan.Terrain.Coast
				local southEdgeZ = half - 5
				-- 만 머리 서쪽(x 0.40 이하)의 남쪽 가장자리는 육지다
				for nx = 0.02, 0.4, 0.02 do
					local x = worldX(nx)
					expect({ nx, Kit.Coast.isSea(coast, x, southEdgeZ) }).toEqual({ nx, false })
				end
				-- 남쪽 만 머리 (0.42, 0.925) 바로 동쪽은 바다다
				local hx, hz = worldOf(0.46, 0.925)
				expect(Kit.Coast.isSea(coast, hx, hz)).toBe(true)
				-- 가장 서쪽 해안점(지터 전 제어점)은 x 0.42 다
				local westmost = math.huge
				for _, p in coast.Control.East do
					westmost = math.min(westmost, p.x)
				end
				expect(math.abs(westmost - worldX(0.42))).toBeLessThan(0.01)
			end
		)

		t.test(
			"변이: 남쪽 해안선이 없을 때 폴백 직선을 흔들면 맵 남쪽 가장자리에 바다 띠가 생긴다(원본은 흔들지 않는다)",
			function()
				local Coast = require("../../../src/shared/Logic/Coast")
				local jitterOn = Mutate.load("src/shared/Logic/Coast.luau", "not hasSouth", "false")
				local function stripCount(module)
					local data = module.build(cfg)
					local n = 0
					for nx = 0.02, 0.4, 0.02 do
						if module.isSea(data, worldX(nx), half - 5) then
							n += 1
						end
					end
					return n
				end
				expect(stripCount(Coast)).toBe(0)
				expect(stripCount(jitterOn) > 0).toBe(true)
			end
		)
	end)

	-- D-405 3단계: 간선도로 단면이 마을 평탄지를 눌러 집이 비탈에 앉는 마을은 계획에서 빼고 예비 후보로 바꾼다(Config.Map.Heights.HouseTolerance)
	t.describe("마을 집 비탈(HouseTolerance)", function()
		local function houseSpans(thePlan, tolerancePlan)
			local worst, houses = 0, 0
			for _, building in thePlan.Buildings do
				if building.Kind == "House" then
					houses += 1
					local hw, hd = building.Size.w / 2, building.Size.d / 2
					if building.Yaw % 180 == 90 then
						hw, hd = hd, hw
					end
					local lo, hi = math.huge, -math.huge
					for _, sx in { -1, 0, 1 } do
						for _, sz in { -1, 0, 1 } do
							local h = Kit.MapHeight.at(
								tolerancePlan.Terrain.Height,
								building.Center.x + sx * hw,
								building.Center.z + sz * hd
							)
							lo, hi = math.min(lo, h), math.max(hi, h)
						end
					end
					worst = math.max(worst, hi - lo)
				end
			end
			return worst, houses
		end

		t.test(
			"배포 설정에 허용치가 있고 배포 시드의 모든 마을 집 부지가 허용치 이내다",
			function()
				expect(type(cfg.Heights.HouseTolerance)).toBe("number")
				expect(cfg.Heights.HouseTolerance > 0).toBe(true)
				local worst, houses = houseSpans(plan, plan)
				expect(houses > 100).toBe(true)
				expect(worst <= cfg.Heights.HouseTolerance + 1e-6).toBe(true)
				expect(#plan.Towns).toBe(cfg.Towns.Count)
			end
		)

		t.test(
			"변이: 비탈 마을 걸러내기(steepTowns)를 끈 MapPlan 은 시드 8 에서 비탈진 집을 남기고 validate 가 잡는다(원본 MapPlan 은 위반 0)",
			function()
				local seedCfg = TestConfig.withSeed(cfg, 8)
				local off = Mutate.load(
					"src/shared/Logic/MapPlan.luau",
					"local tolerance = cfg.Heights.HouseTolerance",
					"local tolerance = nil"
				)
				local mutantPlan = off.build(seedCfg, { Kit = Kit })
				local worst = houseSpans(mutantPlan, mutantPlan)
				expect(worst > cfg.Heights.HouseTolerance).toBe(true)
				local violations = MapPlan.validate(mutantPlan, seedCfg, Kit)
				expect(#violations > 0).toBe(true)
				expect(string.find(table.concat(violations, "\n"), "마을 집 부지 평탄", 1, true) ~= nil).toBe(
					true
				)
				-- 원본은 같은 시드에서 비탈 마을을 빼고 예비 후보로 채운다
				local original = MapPlan.build(seedCfg, { Kit = Kit })
				expect(MapPlan.validate(original, seedCfg, Kit)).toEqual({})
				local worstOriginal = houseSpans(original, original)
				expect(worstOriginal <= cfg.Heights.HouseTolerance + 1e-6).toBe(true)
				expect(#original.Towns).toBe(cfg.Towns.Count)
			end
		)
	end)
end
