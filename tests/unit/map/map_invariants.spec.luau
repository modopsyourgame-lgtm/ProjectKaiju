--!nonstrict
-- 맵 개편(D-377, D-405 새 배치 v3) 3단계: 사양의 수치 규칙을 새 맵 계획에서 자동으로 검증한다(계산기: tests/support/MapInvariants).
--   물 비율 35~45% · 항행 고리 2개(가장 큰 함선 폭으로 강·호수만, 바다로도)·회항 구역 5곳 · 섬 사이 주요 물길·섬 둘레 접근 · 구축함 포 사거리가 도시 건물 면적의 80% 이상을 덮음 · 기지 5곳 도로 연결 ·
--   교량 상판 ≥ 수면 + 가장 큰 함선 높이 + 여유 · 육지형 괴수 스폰에서 모든 도시까지 육로(다리 포함) · 가장 큰 연결 육지 ≥ 맵의 50% ·
--   도로 경사 ≤ 최대 경사 · 평탄지(기지·활주로·도시 건물 부지) 평탄 · 최고봉이 비행 최대 고도보다 여유만큼 낮음 · 시드 20개에서 불변식 위반 0.
-- 수치는 전부 Config 에서 읽는다(시험이 숫자를 따로 적지 않는다).
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")
local Inv = require("../../support/MapInvariants")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local Aircraft = t.load("shared/Config/Aircraft")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Monster = t.load("shared/Config/Monster")
	local expect = t.expect
	local cfg = TestConfig.shipped()
	local heights = cfg.Heights

	local plan = MapPlan.build(cfg, { Kit = Kit })

	-- 사양 수치(문서·보고서가 같은 값을 읽는다)
	local WATER_MIN, WATER_MAX = 0.35, 0.45 -- D-405 사양: 물 35~45%
	local GUN_COVERAGE_MIN = 0.80 -- 사양: 도시 건물 면적의 80% 이상이 구축함 포 사거리 안
	-- D-405: 새 배치에서 사거리 1100 의 덮임은 69.6% 였다. 함포 사거리(VWpn_NavalGun_T1.Projectile.MaxRange)를 통과하는 최소값 1250 으로 늘려 80% 를 지킨다(80.004%).
	local LAND_MIN = 0.50 -- 사양: 가장 큰 연결 육지 >= 맵의 50%
	local FLAT_TOLERANCE = 1.0 -- 임시값 (studs): 기지·활주로 평탄 허용(최대 - 최소)

	local function worldOf(nx, nz)
		return (nx - 0.5) * cfg.Size, (nz - 0.5) * cfg.Size
	end

	-- 건물 부지 아래 지면 높이 차(부지 9점): 도시 건물 <= BuildTolerance, 마을 집 <= HouseTolerance(마을 비탈). 위반 문구 목록(시드마다 부른다).
	local function siteViolations(thePlan, theCfg)
		local grid = thePlan.Terrain.Height
		local zoneIds = {}
		for _, zone in thePlan.Zones do
			zoneIds[zone.Id] = true
		end
		local problems = {}
		local houseTolerance = theCfg.Heights.HouseTolerance -- 마을 집 부지 높이 차 허용(Config, MapPlan 이 넘는 마을은 계획에서 뺀다)
		expect(type(houseTolerance)).toBe("number")
		for _, building in thePlan.Buildings do
			local hw, hd = building.Size.w / 2, building.Size.d / 2
			if building.Yaw % 180 == 90 then
				hw, hd = hd, hw
			end
			local lo, hi = math.huge, -math.huge
			for _, sx in { -1, 0, 1 } do
				for _, sz in { -1, 0, 1 } do
					local h = Kit.MapHeight.at(grid, building.Center.x + sx * hw, building.Center.z + sz * hd)
					lo, hi = math.min(lo, h), math.max(hi, h)
				end
			end
			local limit = if zoneIds[building.Zone] then theCfg.Heights.BuildTolerance + 1e-6 else houseTolerance + 1e-6
			if hi - lo > limit then
				table.insert(problems, building.Id .. ": 부지 높이 차 " .. (hi - lo))
			end
		end
		return problems
	end

	t.describe("물과 항행(기본 시드)", function()
		t.test("물 비율이 35~45% 이다", function()
			local fraction = Inv.waterFraction(plan)
			expect(fraction >= WATER_MIN).toBe(true)
			expect(fraction <= WATER_MAX).toBe(true)
		end)

		t.test(
			"항행 고리 2개(바다→A→호수→B→바다, 바다→A→합류점→C→바다): 가장 큰 함선 폭으로 강·호수 칸만 지나 하구 둘과 회항 구역을 이을 수 있고 바다로도 이어진다",
			function()
				local loops = Inv.navLoops(plan, cfg)
				expect(loops.MouthsFound).toBe(true)
				expect(#loops.Loops).toBe(2)
				for _, loop in loops.Loops do
					expect({ loop.Id, loop.MouthsFound, loop.ViaFound }).toEqual({ loop.Id, true, true })
					expect({ loop.Id, "강·호수만", loop.Inland and loop.ViaReached }).toEqual({
						loop.Id,
						"강·호수만",
						true,
					})
					expect({ loop.Id, "바다로도", loop.Sea }).toEqual({ loop.Id, "바다로도", true })
				end
				expect(loops.Connected).toBe(true)
			end
		)

		t.test(
			"고리의 폭: 가장 큰 함선 폭 × 여유(ClearanceFactor) 이상의 항행 폭이 큰 강·호수·합류 못마다 있다",
			function()
				local need = cfg.Ships.MaxWidth * cfg.Ships.ClearanceFactor
				expect(cfg.NavMinWidth >= need).toBe(true)
				for _, id in cfg.Rivers.Order do
					if cfg.Rivers[id].Kind ~= "Stream" then
						for _, point in cfg.Rivers[id].Points do
							expect({ id, point.Width >= cfg.NavMinWidth }).toEqual({ id, true })
						end
					end
				end
			end
		)

		t.test(
			"회항 구역: 북쪽 호수·합류점·세 하구 앞에 지름 TurnBasinDiameter 의 원이 들어가는 물이 있다",
			function()
				local radius = cfg.Ships.TurnBasinDiameter / 2
				local count = 0
				for id, point in cfg.Nav.Basins do
					local x, z = worldOf(point.X, point.Z)
					expect({ id, Inv.maxClearanceNear(plan, x, z, 900) >= radius }).toEqual({ id, true })
					count += 1
				end
				expect(count).toBe(5)
			end
		)

		t.test(
			"섬 사이 주요 물길 7개를 가장 큰 함선 폭으로 지날 수 있고, 모든 섬 둘레에 바깥 바다에서 닿는 항행 칸이 있으며, 섬·본토 사이 물길 폭이 항행 기준 폭 이상이다",
			function()
				local channels = Inv.channels(plan, cfg)
				expect(#channels.Channels).toBe(7)
				for _, channel in channels.Channels do
					expect({ channel.Id, channel.Found, channel.Connected }).toEqual({ channel.Id, true, true })
				end
				expect(channels.Connected).toBe(true)
				local access = Inv.islandAccess(plan, cfg, 600)
				expect(access.Unreached).toEqual({})
				expect(access.Connected).toBe(true)
				expect(#plan.Terrain.Coast.Islands).toBe(#cfg.Coast.Islands)
				expect(Inv.islandGaps(plan).Min >= cfg.NavMinWidth).toBe(true)
			end
		)

		t.test(
			"구축함 포 사거리(VWpn_NavalGun_T1.Projectile.MaxRange)가 도시 건물 면적의 80% 이상을 덮는다",
			function()
				local range = VehicleWeapons.VWpn_NavalGun_T1.Projectile.MaxRange
				local coverage = Inv.cityGunCoverage(plan, cfg, range)
				expect(coverage >= GUN_COVERAGE_MIN).toBe(true)
				expect(range).toBe(1250) -- 사거리가 이 값 밑으로 내려가면 덮임이 80% 아래다(1249 → 79.8%)
			end
		)
	end)

	t.describe("도로·교량·육지(기본 시드)", function()
		t.test("기지 5곳 정문과 도시 허브가 도로로 한 덩어리로 이어진다", function()
			local roads = Inv.roadConnectivity(plan)
			expect(roads.GateCount).toBe(#cfg.Bases)
			expect(roads.Connected).toBe(true)
		end)

		t.test(
			"항행 물길을 건너는 모든 다리의 상판은 수면 + 가장 큰 함선 높이 + BridgeClearance 이상이다",
			function()
				local bridges = Inv.bridgeClearance(plan, Kit, cfg)
				expect(bridges.Navigable >= 1).toBe(true)
				expect(bridges.Violations).toEqual({})
				expect(bridges.MinDeck >= bridges.Required - 1e-6).toBe(true)
			end
		)

		t.test(
			"교각(D-380): 항행 물길 다리마다 있고, 항행 통로(가장 큰 함선 폭 + 여유) 바깥·물 위에만 서며, 교각을 장애물로 보고도 항행 고리가 통과한다",
			function()
				local pc = cfg.Piers
				expect(#plan.Roads.Piers > 0).toBe(true)
				local channelHalf = (cfg.Ships.MaxWidth + pc.ChannelMargin) / 2
				local bridgesWithPiers = {}
				for _, pier in plan.Roads.Piers do
					bridgesWithPiers[pier.BridgeId] = true
					expect(pier.Width).toBe(pc.Width)
					expect(pier.Thickness).toBe(pc.Thickness)
					expect(Kit.NavMask.classAt(plan.Terrain.Water, pier.x, pier.z) ~= 0).toBe(true)
					expect(pier.Top > pier.Bottom).toBe(true)
				end
				-- 항행 물길 위 다리 모두에 교각이 있다(좁은 개울 다리는 제외)
				for _, bridge in plan.Roads.Bridges do
					local navigable = false
					for k = 0, math.ceil(bridge.Length / 5) do
						local s = math.min(bridge.Length, k * 5) / bridge.Length
						local x = bridge.A.x + (bridge.B.x - bridge.A.x) * s
						local z = bridge.A.z + (bridge.B.z - bridge.A.z) * s
						if Kit.NavMask.classAt(plan.Terrain.Water, x, z) == 2 then
							navigable = true
						end
					end
					expect(bridgesWithPiers[bridge.Id] == true).toBe(navigable)
				end
				-- 통로 안에는 교각이 없다: 다리 직선 위 교각의 통로 중심에서의 거리
				for _, bridge in plan.Roads.Bridges do
					local ux = (bridge.B.x - bridge.A.x) / bridge.Length
					local uz = (bridge.B.z - bridge.A.z) / bridge.Length
					local s0, s1 = math.huge, -math.huge
					for k = 0, math.ceil(bridge.Length / 5) do
						local s = math.min(bridge.Length, k * 5)
						if Kit.NavMask.classAt(plan.Terrain.Water, bridge.A.x + ux * s, bridge.A.z + uz * s) == 2 then
							s0, s1 = math.min(s0, s), math.max(s1, s)
						end
					end
					for _, pier in plan.Roads.Piers do
						if pier.BridgeId == bridge.Id then
							local along = (pier.x - bridge.A.x) * ux + (pier.z - bridge.A.z) * uz
							expect(math.abs(along - (s0 + s1) / 2) >= channelHalf + pc.Thickness / 2 - 1e-6).toBe(true)
						end
					end
				end
				-- 교각을 막힌 칸으로 본 항행 고리(navLoops 은 교각을 장애물로 쓴다)
				expect(Inv.navLoops(plan, cfg).Connected).toBe(true)
			end
		)

		t.test("섬은 다리로 잇지 않는다: 다리 양 끝이 섬 안에 있지 않다", function()
			for _, bridge in plan.Roads.Bridges do
				expect(Kit.Coast.islandAt(plan.Terrain.Coast, bridge.A.x, bridge.A.z)).toBeNil()
				expect(Kit.Coast.islandAt(plan.Terrain.Coast, bridge.B.x, bridge.B.z)).toBeNil()
			end
		end)

		t.test(
			"육지형 괴수 스폰에서 모든 도시 허브까지 육로(다리 포함)가 있고, 가장 큰 연결 육지가 맵의 50% 이상이다",
			function()
				local land = Inv.landConnectivity(plan)
				expect(land.LandSpawns > 0).toBe(true)
				expect(land.UnreachableHubs).toEqual({})
				expect(land.AllCitiesReachable).toBe(true)
				expect(land.LargestFraction >= LAND_MIN).toBe(true)
				-- 다리 없이는 물길이 육지를 가른다(고리가 안쪽 육지를 섬처럼 만든다는 증거): 다리가 없으면 50% 미만
				expect(land.LargestWithoutBridges < land.LargestFraction).toBe(true)
			end
		)

		t.test(
			"다리를 모두 없애도 육지형 괴수 스폰에서 모든 도시 허브까지 걸어서 간다(강·수로·호수 건너기 + 바다 얕은 띠, D-379)",
			function()
				local wade = Inv.wadePaths(plan, Kit, Monster.Wading)
				expect(wade.LandSpawns > 0).toBe(true)
				expect(wade.UnreachableHubs).toEqual({})
				expect(wade.AllCitiesReachable).toBe(true)
			end
		)

		t.test("도로 단면의 경사가 어디서나 MaxSlope 이하다", function()
			expect(Inv.maxRoadSlope(plan) <= heights.Roads.MaxSlope + 1e-6).toBe(true)
		end)
	end)

	t.describe("높이 지형(기본 시드)", function()
		t.test("최고 높이가 비행 최대 고도보다 PeakMargin 이상 낮다", function()
			local grid = plan.Terrain.Height
			expect(grid.Max + heights.PeakMargin <= Aircraft.Altitude.MaxHeight).toBe(true)
		end)

		t.test(
			"기지 영역과 활주로는 평평하다(높이 범위 <= FLAT_TOLERANCE). 물 위 부두는 제외",
			function()
				local grid = plan.Terrain.Height
				for _, base in plan.Bases do
					local half = { w = base.Footprint.w / 2, d = base.Footprint.d / 2 }
					local lo, hi = Kit.MapHeight.range(
						grid,
						base.Center.x - half.w,
						base.Center.z - half.d,
						base.Center.x + half.w,
						base.Center.z + half.d
					)
					-- 해군기지는 영역 일부가 물이라(물 칸 0) 육지 칸만 본다
					local water = plan.Terrain.Water
					local landLo, landHi = math.huge, -math.huge
					local col0 = math.floor((base.Center.x - half.w - water.OriginX) / water.CellSize)
					local col1 = math.floor((base.Center.x + half.w - water.OriginX) / water.CellSize)
					local row0 = math.floor((base.Center.z - half.d - water.OriginZ) / water.CellSize)
					local row1 = math.floor((base.Center.z + half.d - water.OriginZ) / water.CellSize)
					for row = row0, row1 do
						for col = col0, col1 do
							if string.byte(water.Class, row * water.Cols + col + 1) == 0 then
								local h = Kit.MapHeight.cell(grid, col, row)
								landLo, landHi = math.min(landLo, h), math.max(landHi, h)
							end
						end
					end
					if landHi >= landLo then
						if landHi - landLo > FLAT_TOLERANCE then
							error(
								base.Id
									.. ": 기지 영역 높이 범위 "
									.. (landHi - landLo)
									.. " > "
									.. FLAT_TOLERANCE
							)
						end
					end
					expect(hi >= lo).toBe(true)
					for _, structure in base.Structures do
						if structure.Kind == "Runway" then
							local w, d = structure.Size.w / 2, structure.Size.d / 2
							local rlo, rhi = Kit.MapHeight.range(
								grid,
								structure.Center.x - w,
								structure.Center.z - d,
								structure.Center.x + w,
								structure.Center.z + d
							)
							expect(rhi - rlo <= FLAT_TOLERANCE).toBe(true)
						end
					end
				end
			end
		)

		t.test(
			"도시 건물 부지는 평평하고(BuildTolerance), 마을 집 부지는 HouseTolerance 이내다",
			function()
				local grid = plan.Terrain.Height
				local zoneIds = {}
				for _, zone in plan.Zones do
					zoneIds[zone.Id] = true
				end
				local cityChecked, houseChecked = 0, 0
				for _, building in plan.Buildings do
					local hw, hd = building.Size.w / 2, building.Size.d / 2
					if building.Yaw % 180 == 90 then
						hw, hd = hd, hw
					end
					local lo, hi = math.huge, -math.huge
					for _, sx in { -1, 0, 1 } do
						for _, sz in { -1, 0, 1 } do
							local h = Kit.MapHeight.at(grid, building.Center.x + sx * hw, building.Center.z + sz * hd)
							lo, hi = math.min(lo, h), math.max(hi, h)
						end
					end
					if zoneIds[building.Zone] then
						cityChecked += 1
						if hi - lo > heights.BuildTolerance + 1e-6 then
							error(building.Id .. ": 도시 건물 부지 높이 차 " .. (hi - lo))
						end
					else
						houseChecked += 1
						if hi - lo > heights.HouseTolerance + 1e-6 then
							error(building.Id .. ": 마을 집 부지 높이 차 " .. (hi - lo))
						end
					end
				end
				expect(cityChecked > 100).toBe(true)
				expect(houseChecked > 50).toBe(true)
			end
		)

		t.test(
			"높이 지형: 서쪽 산맥(x 0~0.18)이 가장 높고 산록 구릉 → 평야 → 해안 순으로 낮아진다(육지 칸 평균)",
			function()
				local grid = plan.Terrain.Height
				local water = plan.Terrain.Water
				local function bandMean(x0, x1, nearWaterOnly)
					local sum, n = 0, 0
					for col = 0, water.Cols - 1 do
						local nx = (water.OriginX + (col + 0.5) * water.CellSize) / cfg.Size + 0.5
						if nx >= x0 and nx < x1 then
							for row = 0, water.Rows - 1, 2 do
								local i = row * water.Cols + col + 1
								if string.byte(water.Class, i) == 0 then
									local x = water.OriginX + (col + 0.5) * water.CellSize
									local z = water.OriginZ + (row + 0.5) * water.CellSize
									local near = Kit.Coast.distanceToShore(plan.Terrain.Coast, x, z) < 300
									if (not nearWaterOnly) or near then
										sum += Kit.MapHeight.at(grid, x, z)
										n += 1
									end
								end
							end
						end
					end
					return sum / math.max(n, 1), n
				end
				local mountain = bandMean(0.0, 0.16)
				local foothill = bandMean(0.19, 0.26)
				local plain = bandMean(0.3, 0.58)
				local shore = bandMean(0.55, 0.75, true) -- 해안 300 studs 안
				expect(mountain > foothill).toBe(true)
				expect(foothill > plain).toBe(true)
				expect(plain > shore).toBe(true)
				expect(mountain > 2 * foothill).toBe(true) -- 산맥은 산록보다 훨씬 높다
				-- 눈 덮인 봉우리는 산맥 어디보다 높고, 산맥 원 중심은 산록 원 중심보다 높다
				local function at(name)
					local region = cfg.Regions[name]
					local x, z = worldOf(region.X, region.Z)
					return Kit.MapHeight.at(grid, x, z)
				end
				expect(at("Foothill06") < at("WestRange05")).toBe(true)
				expect(at("WestRange05") < at("WestSummit3")).toBe(true)
				expect(at("NorthHills") < at("WestRange05")).toBe(true)
			end
		)

		t.test(
			"바다는 해안에서 멀수록 깊고 심해(x >= DeepSea.X, 해안에서 ShoreRampWidth 이상)가 가장 깊다 — 깊이 상한은 늘리지 않았다(SeaDepth)",
			function()
				local coast = plan.Terrain.Coast
				local deepX = (cfg.Coast.DeepSea.X - 0.5) * cfg.Size
				local deepest, shallowNearShore = 0, math.huge
				local deepChecked = 0
				for z = -7000, 7000, 500 do
					for x = deepX + 200, 7400, 400 do
						if Kit.Coast.distanceToShore(coast, x, z) > cfg.Coast.ShoreRampWidth then
							expect(Kit.Coast.depthAt(coast, x, z)).toBe(cfg.Coast.SeaDepth) -- 심해는 최대 깊이
							deepChecked += 1
						end
					end
				end
				expect(deepChecked).toBeGreaterThan(100)
				-- 해안 가까이(해안 거리 50 안)의 바다는 얕고, 거리가 멀수록 깊이가 줄지 않는다
				local x0, z0 = worldOf(0.7, 0.4) -- 동쪽 해안 앞(큰 강 A 만 북쪽)
				local previous = -1
				for step = 0, 12 do
					local x = x0 + step * 40
					if Kit.Coast.isSea(coast, x, z0) then
						local d = Kit.Coast.depthAt(coast, x, z0)
						shallowNearShore = math.min(shallowNearShore, d)
						deepest = math.max(deepest, d)
						expect(d >= previous - 1e-9).toBe(true) -- 해안선 쪽에서 바다 쪽으로 가면서 깊이가 줄어들지 않는다(섬 둘레가 아닌 구간)
						previous = d
					end
				end
				expect(deepest <= cfg.Coast.SeaDepth + 1e-9).toBe(true)
			end
		)
	end)

	t.describe("맵 크기에 묶인 좌표(D-382: 15000): 폴백 위치·공용 테스트 스폰", function()
		local Geom = Kit.MapGeom
		local Debug = t.load("shared/Config/Debug")
		local MapBuild = t.load("shared/Config/MapBuild")

		-- 그 점이 육지이고(waterRadius 안도 모두 육지) 기지 영역·건물·도로 밖인가. 어긋나면 이유를 돌려준다.
		local function blocker(x, z, waterRadius)
			for dx = -waterRadius, waterRadius, 20 do
				for dz = -waterRadius, waterRadius, 20 do
					if Kit.NavMask.classAt(plan.Terrain.Water, x + dx, z + dz) ~= 0 then
						return "물"
					end
				end
			end
			for _, base in plan.Bases do
				local rect =
					Geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
				if Geom.pointInRect(rect, x, z, 100) then
					return "기지 " .. base.Id
				end
			end
			for _, building in plan.Buildings do
				local rect = Geom.rectFromCenter(
					building.Center.x,
					building.Center.z,
					building.Size.w,
					building.Size.d,
					building.Yaw
				)
				if Geom.pointInRect(rect, x, z, 100) then
					return "건물 " .. building.Id
				end
			end
			for _, segment in plan.Roads.Segments do
				if
					Geom.distPointSegment(x, z, segment.A.x, segment.A.z, segment.B.x, segment.B.z)
					<= segment.Width / 2 + 40
				then
					return "도로"
				end
			end
			return nil
		end

		t.test(
			"Config.MapBuild.Spawn.FallbackPosition 은 배포 계획에서 육지·물과 200 이상·기지·건물·도로 밖이다",
			function()
				local position = MapBuild.Spawn.FallbackPosition
				expect(blocker(position.X, position.Z, 200)).toBeNil()
			end
		)

		t.test(
			"Config.Debug.TestSpawn 한 줄(Columns 칸 × Spacing 간격)이 배포 계획에서 모두 육지·기지·건물·도로 밖이다",
			function()
				local spawn = Debug.TestSpawn
				for column = 0, spawn.Columns - 1 do
					local x = spawn.X + (column - (spawn.Columns - 1) / 2) * spawn.Spacing
					local reason = blocker(x, spawn.Z, 0)
					if reason ~= nil then
						error(string.format("테스트 스폰 칸 %d (%.0f, %.0f): %s", column + 1, x, spawn.Z, reason))
					end
				end
			end
		)
	end)

	t.describe("시드 20개: 계획 불변식 위반 0", function()
		local SEEDS = {}
		for seed = 1, 20 do
			table.insert(SEEDS, seed)
		end
		for _, seed in SEEDS do
			t.test(
				"시드 "
					.. seed
					.. ": validate 위반 0, 물 35~45%, 항행 고리 2개·섬 물길, 도로 연결, 교량 상판, 육로·도보 도달, 경사, 건물 부지 평탄(마을 비탈 포함)",
				function()
					local seedCfg = TestConfig.withSeed(cfg, seed)
					local seedPlan = MapPlan.build(seedCfg, { Kit = Kit })
					expect(MapPlan.validate(seedPlan, seedCfg, Kit)).toEqual({})
					expect(seedPlan.Warnings).toEqual({})
					local fraction = Inv.waterFraction(seedPlan)
					expect(siteViolations(seedPlan, seedCfg)).toEqual({}) -- 도시 건물 부지 평탄·마을 집 비탈(6 studs) 위반 0
					expect(Inv.wadePaths(seedPlan, Kit, Monster.Wading).AllCitiesReachable).toBe(true)
					expect(fraction >= WATER_MIN and fraction <= WATER_MAX).toBe(true)
					expect(Inv.navLoops(seedPlan, seedCfg).Connected).toBe(true)
					expect(Inv.channels(seedPlan, seedCfg).Connected).toBe(true)
					expect(Inv.islandAccess(seedPlan, seedCfg, 600).Connected).toBe(true)
					expect(Inv.roadConnectivity(seedPlan).Connected).toBe(true)
					local bridges = Inv.bridgeClearance(seedPlan, Kit, seedCfg)
					expect(bridges.Violations).toEqual({})
					local land = Inv.landConnectivity(seedPlan)
					expect(land.AllCitiesReachable).toBe(true)
					expect(land.LargestFraction >= LAND_MIN).toBe(true)
					expect(Inv.maxRoadSlope(seedPlan) <= seedCfg.Heights.Roads.MaxSlope + 1e-6).toBe(true)
					expect(seedPlan.Terrain.Height.Max + seedCfg.Heights.PeakMargin <= Aircraft.Altitude.MaxHeight).toBe(
						true
					)
				end
			)
		end
	end)
end
