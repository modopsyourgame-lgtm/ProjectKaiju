--!nonstrict
-- 3a단계 plan: 완성된 계획(기본 설정 전체)의 불변식. 사양 문장을 그대로 이름으로 옮겼다. 계약: docs/stages/stage-3a.md §9.
-- 사양 좌표는 Config 를 읽지 않고 이 파일에 직접 적은 월드 좌표(정규화 × 10000 - 5000)와 비교한다.
-- (MapPlan.validate 가 같은 항목을 이미 검사하지만, 여기서는 검사기와 독립된 코드로 다시 확인한다. validate 가 위반을 잡는지는 plan_mutation.spec.)
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local PlanHash = t.load("shared/Logic/PlanHash")
	local expect = t.expect
	local cfg = TestConfig.default()
	local Geom = Kit.MapGeom

	-- selene: allow(global_usage)
	local function cached(name, make)
		local store = _G.__ProjectKaijuMapPlanSpecCache
		if store == nil then
			store = {}
			_G.__ProjectKaijuMapPlanSpecCache = store
		end
		if store[name] == nil then
			store[name] = make()
		end
		return store[name]
	end

	local function getPlan()
		return cached("full", function()
			local startedAt = os.clock()
			local plan = MapPlan.build(cfg, { Kit = Kit })
			return { Plan = plan, Seconds = os.clock() - startedAt }
		end).Plan
	end

	local function classAt(plan, x, z)
		return Kit.NavMask.classAt(plan.Terrain.Water, x, z)
	end

	-- 계획의 물길(Terrain.Rivers)을 Id 로 찾는다(Order 위치에 기대지 않는다)
	local function riverById(plan, id)
		for _, river in plan.Terrain.Rivers do
			if river.Id == id then
				return river
			end
		end
		error("물길 없음: " .. id, 0)
	end

	local function buildingRect(b)
		return Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw)
	end

	t.describe("사양 좌표(정규화 × 10000 - 5000, 직접 적은 값)", function()
		t.test(
			"바다: 동쪽 x ≥ 0.80(≈3000)·남쪽 z ≥ 0.88(≈3800), 모서리에서 만나고 해안은 육지 쪽으로만 흔들린다",
			function()
				local coast = getPlan().Terrain.Coast
				local amplitude = cfg.Coast.Jitter.Amplitude
				-- 끝점·모서리는 흔들림이 줄어 사양 값 그대로
				expect(Kit.Coast.shoreX(coast, -5000)).toBeNear(3000, 1e-6) -- 북쪽 끝 x=0.80
				expect(Kit.Coast.shoreX(coast, 3800)).toBeNear(3000, 1e-6) -- 모서리 (0.80, 0.88)
				expect(Kit.Coast.shoreZ(coast, -5000)).toBeNear(3800, 1e-6) -- 서쪽 끝 z=0.88
				expect(Kit.Coast.shoreZ(coast, 3000)).toBeNear(3800, 1e-6) -- 모서리
				local wiggled = false
				for z = -5000, 3800, 100 do
					local x = Kit.Coast.shoreX(coast, z)
					expect(x).toBeLessThanOrEqual(3000 + 1e-6) -- 바다는 언제나 x ≥ 0.80 을 덮는다
					expect(x).toBeGreaterThanOrEqual(3000 - amplitude - 1e-6)
					wiggled = wiggled or math.abs(x - 3000) > 1
				end
				expect(wiggled).toBe(true) -- 불규칙한 해안선(곧은 선이 아니다)
				for x = -5000, 3000, 100 do
					local z = Kit.Coast.shoreZ(coast, x)
					expect(z).toBeLessThanOrEqual(3800 + 1e-6) -- 바다는 언제나 z ≥ 0.88 을 덮는다
					expect(z).toBeGreaterThanOrEqual(3800 - amplitude - 1e-6)
				end
				expect(Kit.Coast.isSea(coast, 3000.5, 0)).toBe(true) -- 동쪽 바다
				expect(Kit.Coast.isSea(coast, -3000, 3800.5)).toBe(true) -- 남쪽 바다
				expect(Kit.Coast.isSea(coast, 2700, 0)).toBe(false) -- 해안 안쪽 육지
				expect(Kit.Coast.isSea(coast, -3000, 3000)).toBe(false)
				expect(Kit.Coast.seaRegion(coast, 4000, 0)).toBe("Outer")
				expect(Kit.Coast.seaRegion(coast, -3000, 4300)).toBe("Outer")
			end
		)

		t.test(
			"내해(만): 남쪽 바다에서 x 0.42~0.62(-800 ~ 1200)로 들어와 머리 (0.52, 0.50) = (200, 0) 까지 뻗는다",
			function()
				local coast = getPlan().Terrain.Coast
				local control = coast.Control.Bay
				expect(control[1].x).toBe(-800) -- 서쪽 입구 x=0.42
				expect(control[#control].x).toBe(1200) -- 동쪽 입구 x=0.62
				local head = nil
				for _, p in control do
					expect(p.z).toBeGreaterThanOrEqual(0) -- 머리(z=0.50)가 가장 북쪽
					if p.x == 200 and p.z == 0 then
						head = p
					end
				end
				expect(head ~= nil).toBe(true)
				expect(Kit.Coast.seaRegion(coast, 200, 2500)).toBe("Bay") -- 만 안쪽은 내해
				expect(Kit.Coast.seaRegion(coast, 200, 300)).toBe("Bay") -- 머리 바로 아래
				expect(Kit.Coast.isSea(coast, 200, -100)).toBe(false) -- 머리 너머 북쪽은 육지
				expect(Kit.Coast.isSea(coast, -2000, 2500)).toBe(false) -- 만 서쪽 육지
				expect(Kit.Coast.isSea(coast, 2000, 2500)).toBe(false) -- 만 동쪽 육지
				expect(Kit.Coast.seaRegion(coast, 200, 3900)).toBe("Outer") -- 입구 아래는 남쪽 바다
			end
		)

		t.test(
			"섬 3개: 소형 (0.90, 0.20)·중형 (0.92, 0.62)·소형 (0.85, 0.95) 이 바다 안의 육지다",
			function()
				local coast = getPlan().Terrain.Coast
				local expected = {
					IslandNE = { 4000, -3000 },
					IslandE = { 4200, 1200 },
					IslandSE = { 3500, 4500 },
				}
				expect(#coast.Islands).toBe(3)
				for id, center in expected do
					expect(Kit.Coast.islandAt(coast, center[1], center[2])).toBe(id)
					expect(Kit.Coast.isSea(coast, center[1], center[2])).toBe(false) -- 섬은 육지
					expect(classAt(getPlan(), center[1], center[2])).toBe(0)
				end
				expect(Kit.Coast.isSea(coast, 4000, -2500)).toBe(true) -- 섬 바로 밖은 바다
				expect(Kit.Coast.isSea(coast, 4200, 300)).toBe(true)
				expect(Kit.Coast.isSea(coast, 3500, 3900)).toBe(true)
				expect(Kit.Coast.islandAt(coast, 0, 0)).toBeNil()
			end
		)

		t.test(
			"큰 강: 북서 호수 쪽 (0.27, 0.26)에서 시작해 (0.45, 0.30) 을 지나 동쪽 바다 하구(0.80, z 0.28~0.34)로 흐른다",
			function()
				local main = riverById(getPlan(), "Main")
				expect(main.Id).toBe("Main")
				expect(main.Points[1].x).toBe(-2300)
				expect(main.Points[1].z).toBe(-2400)
				local found, estuary = false, nil
				for _, p in main.Points do
					if p.x == -500 and p.z == -2000 then
						found = true -- (0.45, 0.30)
					end
					if p.x == 2800 then
						estuary = p -- 하구 제어점 x 0.78(해안 x 0.80 바로 안쪽)
					end
				end
				expect(found).toBe(true)
				expect(estuary ~= nil).toBe(true)
				expect(estuary.z - estuary.w / 2).toBeNear(-2200, 1) -- z 0.28
				expect(estuary.z + estuary.w / 2).toBeNear(-1600, 1) -- z 0.34
				local mouth = main.Points[#main.Points]
				expect(Kit.Coast.isSea(getPlan().Terrain.Coast, mouth.x, mouth.z)).toBe(true) -- 끝은 바다 안(하구가 바다와 이어진다)
			end
		)

		t.test("하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다", function()
			local main = riverById(getPlan(), "Main")
			for i = 2, #main.Points do
				expect(main.Points[i].w).toBeGreaterThanOrEqual(main.Points[i - 1].w)
			end
			expect(main.Points[#main.Points].w).toBeGreaterThanOrEqual(main.Points[1].w * 2)
		end)

		t.test(
			"호수·운하: 북서 호수(중심 (0.22, 0.25) 둘레의 불규칙한 호안선 = 본체 + 만 셋), 운하는 호수 남쪽 (0.22, 0.33) 에서 (0.30, 0.55) 를 지나 내해 머리 (0.52, 0.50) 에 닿는다",
			function()
				local plan = getPlan()
				local lake = riverById(plan, "Lake")
				-- 본체: (0.18, 0.245)·(0.20, 0.252)·(0.222, 0.256)·(0.235, 0.25) = 월드 (-3200,-2550)·(-3000,-2480)·(-2780,-2440)·(-2650,-2500), 폭 1100~1300
				local bodyWant = {
					{ -3200, -2550, 1100 },
					{ -3000, -2480, 1300 },
					{ -2780, -2440, 1200 },
					{ -2650, -2500, 1150 },
				}
				expect(#lake.Points).toBe(#bodyWant)
				for i, want in bodyWant do
					expect(lake.Points[i].x).toBeNear(want[1], 0.01)
					expect(lake.Points[i].z).toBeNear(want[2], 0.01)
					expect(lake.Points[i].w).toBe(want[3])
				end
				-- 만 셋: 북쪽 (0.19,0.205)→(0.215,0.21) 폭 600·500, 남쪽 (0.205,0.29)→(0.222,0.315) 폭 700·500, 서쪽 (0.15,0.255)→(0.155,0.275) 폭 600·400
				local lobesWant = {
					LakeNorth = { { -3100, -2950, 600 }, { -2850, -2900, 500 } },
					LakeSouth = { { -2950, -2100, 700 }, { -2780, -1850, 500 } },
					LakeWest = { { -3500, -2450, 600 }, { -3450, -2250, 400 } },
				}
				local lakeRivers = { lake }
				for id, want in lobesWant do
					local lobe = riverById(plan, id)
					expect(lobe.Kind).toBe("Lake")
					expect(#lobe.Points).toBe(2)
					for i, w in want do
						expect(lobe.Points[i].x).toBeNear(w[1], 0.01)
						expect(lobe.Points[i].z).toBeNear(w[2], 0.01)
						expect(lobe.Points[i].w).toBe(w[3])
					end
					table.insert(lakeRivers, lobe)
				end
				-- 사양 호수 중심 (0.22, 0.25) = (-2800, -2500) 은 호수 안이고, 큰 강 시작·운하 시작도 호수 안이다
				expect(Kit.River.query(lakeRivers, -2800, -2500).Inside).toBe(true)
				local canal = riverById(plan, "Canal")
				expect(canal.Id).toBe("Canal")
				expect(Kit.River.query(lakeRivers, canal.Points[1].x, canal.Points[1].z).Inside).toBe(true)
				local mainStart = riverById(plan, "Main").Points[1]
				expect(Kit.River.query(lakeRivers, mainStart.x, mainStart.z).Inside).toBe(true)
				local south, passes = false, false
				for _, p in canal.Points do
					south = south or (p.x == -2800 and p.z == -1700) -- (0.22, 0.33)
					passes = passes or (p.x == -2000 and p.z == 500) -- (0.30, 0.55)
					expect(p.w).toBeGreaterThanOrEqual(plan.Nav.MinWidth)
				end
				expect(south).toBe(true)
				expect(passes).toBe(true)
				local last = canal.Points[#canal.Points]
				expect(last.x).toBe(200) -- 만 머리 (0.52, 0.50)
				expect(last.z).toBe(0)
			end
		)

		t.test(
			"좁은 지류 둘(서쪽 산지 → 호수, 북쪽 구릉 → 큰 강)은 항행 기준 미만이고 각각 호수·큰 강에 닿는다",
			function()
				local plan = getPlan()
				local west, north = riverById(plan, "StreamWest"), riverById(plan, "StreamNorth")
				for _, stream in { west, north } do
					expect(stream.Kind).toBe("Stream")
					for _, p in stream.Points do
						expect(p.w).toBeLessThan(plan.Nav.MinWidth)
					end
				end
				-- (0.16, 0.26): 호수(본체·만 어디든) 안. 호수 물길 = Kind 가 "Lake" 인 모든 물길
				local westEnd = west.Points[#west.Points]
				local lakeRivers = {}
				for _, river in plan.Terrain.Rivers do
					if river.Kind == "Lake" then
						table.insert(lakeRivers, river)
					end
				end
				local westHit = Kit.River.query(lakeRivers, westEnd.x, westEnd.z)
				expect(westHit ~= nil and westHit.Inside).toBe(true)
				local northEnd = north.Points[#north.Points] -- (0.57, 0.30): 큰 강 안
				local hit = Kit.River.query(plan.Terrain.Rivers, northEnd.x, northEnd.z)
				expect(hit ~= nil and hit.Inside).toBe(true)
			end
		)

		t.test(
			"대도시 3곳(항구·내해·호수) 구역 6개: 사양 사각형을 둑마다 나눈 월드 사각형",
			function()
				local expected = {
					HarborNorth = { "Harbor", 1200, -3400, 3000, -2250 },
					HarborSouth = { "Harbor", 1200, -1550, 3000, -1000 },
					InnerNorth = { "Inner", -1200, -600, 1600, -50 },
					InnerEast = { "Inner", 1050, 50, 1600, 1600 },
					InnerWest = { "Inner", -1200, 900, -500, 1600 },
					LakeCity = { "Lake", -2200, -3500, -1000, -1800 },
				}
				local plan = getPlan()
				expect(#plan.Zones).toBe(6)
				for _, zone in plan.Zones do
					local want = expected[zone.Id]
					expect(want ~= nil).toBe(true)
					expect(zone.City).toBe(want[1])
					expect({ zone.Rect.x0, zone.Rect.z0, zone.Rect.x1, zone.Rect.z1 }).toEqual({
						want[2],
						want[3],
						want[4],
						want[5],
					})
				end
			end
		)

		t.test("군사기지 5곳: 북부 / 북서 / 공군 / 내해 해군 / 동해안 해군(부두)", function()
			local expected = {
				BaseNorth = { 0, -4300, "Ground" },
				BaseNorthwest = { -4000, 0, "Ground" },
				BaseAir = { -3000, 2800, "Air" },
				BaseSouthwest = { -1400, 2800, "Naval" },
				BaseNaval = { 2600, 1200, "Naval" },
			}
			local plan = getPlan()
			expect(#plan.Bases).toBe(5)
			local order = {}
			for _, base in plan.Bases do
				table.insert(order, base.Id)
				local want = expected[base.Id]
				expect(want ~= nil).toBe(true)
				expect({ base.Center.x, base.Center.z, base.Kind }).toEqual(want)
				expect(classAt(plan, base.Center.x, base.Center.z)).toBe(0) -- 육지 위
			end
			expect(order).toEqual({ "BaseNorth", "BaseNorthwest", "BaseAir", "BaseSouthwest", "BaseNaval" }) -- Config 순서
		end)

		t.test(
			"항행 가능 구간을 데이터 마스크로: 바다·내해·하구·큰 강·호수·운하 가능, 지류·육지·섬 불가",
			function()
				local plan = getPlan()
				local nav = function(x, z)
					return Kit.NavMask.isNavigable(plan, x, z)
				end
				expect(nav(4000, 0)).toBe(true) -- 동쪽 바다
				expect(classAt(plan, 4000, 0)).toBe(1)
				expect(nav(-3000, 4300)).toBe(true) -- 남쪽 바다
				expect(nav(200, 2500)).toBe(true) -- 내해
				expect(nav(2800, -1900)).toBe(true) -- 하구(폭 600)
				expect(nav(-500, -2000)).toBe(true) -- 큰 강 (0.45, 0.30), 폭 320 ≥ 250
				expect(classAt(plan, -500, -2000)).toBe(2)
				expect(nav(-2800, -2500)).toBe(true) -- 호수 중심
				expect(nav(-2000, 500)).toBe(true) -- 운하 (0.30, 0.55), 폭 260 ≥ 250
				expect(nav(-4700, -1000)).toBe(false) -- 서쪽 지류 시작(폭 40)
				expect(classAt(plan, -4700, -1000)).toBe(3)
				expect(nav(800, -3000)).toBe(false) -- 북쪽 지류 (0.58, 0.20, 폭 50)
				expect(classAt(plan, 800, -3000)).toBe(3)
				expect(nav(0, -4000)).toBe(false) -- 육지
				expect(classAt(plan, 0, -4000)).toBe(0)
				expect(nav(4000, -3000)).toBe(false) -- 섬(육지)
				expect(nav(-3100, -2950)).toBe(true) -- 북쪽 만 시작 (0.19, 0.205)
				expect(nav(-2950, -2100)).toBe(true) -- 남쪽 만 시작 (0.205, 0.29)
				expect(nav(-3500, -2450)).toBe(true) -- 서쪽 만 시작 (0.15, 0.255)
				-- 항행 구간(Reaches)은 큰 강·운하·호수(본체 + 북·남·서 만)뿐이다(지류는 없다)
				local reachIds = {}
				for _, reach in plan.Nav.Reaches do
					table.insert(reachIds, reach.RiverId)
				end
				table.sort(reachIds)
				expect(reachIds).toEqual({ "Canal", "Lake", "LakeNorth", "LakeSouth", "LakeWest", "Main" })
			end
		)
	end)

	t.describe("건물", function()
		t.test("건물 데이터에 크기·층수(Yaw 는 90 의 배수, Height = Floors × FloorHeight)", function()
			local ids = {}
			for _, b in getPlan().Buildings do
				expect(b.Yaw % 90).toBe(0)
				expect(b.Floors).toBeGreaterThanOrEqual(1)
				expect(b.Size.w).toBeGreaterThan(0)
				expect(b.Size.d).toBeGreaterThan(0)
				expect(b.Height).toBeNear(b.Floors * b.FloorHeight, 0.01)
				expect(b.Kind == "CityLow" or b.Kind == "CityMid" or b.Kind == "CityHigh" or b.Kind == "House").toBe(
					true
				)
				expect(ids[b.Id]).toBeNil()
				ids[b.Id] = true
			end
		end)

		t.test("물 위 건물 없음: 건물 네 모서리와 중심이 모두 육지 셀이다", function()
			local plan = getPlan()
			local bad = {}
			for _, b in plan.Buildings do
				local r = buildingRect(b)
				for _, p in
					{ { r.x0, r.z0 }, { r.x1, r.z0 }, { r.x0, r.z1 }, { r.x1, r.z1 }, { b.Center.x, b.Center.z } }
				do
					-- 경계에 정확히 닿은 모서리는 안쪽으로 살짝 당겨 본다
					local x = p[1] + (if p[1] == r.x1 then -0.01 else 0.01)
					local z = p[2] + (if p[2] == r.z1 then -0.01 else 0.01)
					if classAt(plan, x, z) ~= 0 then
						table.insert(bad, b.Id)
					end
				end
			end
			expect(bad).toEqual({})
		end)

		t.test(
			"도로 위 건물 없음: 모든 도로 선분·다리와 건물 사각형이 겹치지 않는다",
			function()
				local plan = getPlan()
				local roads = {}
				for _, s in plan.Roads.Segments do
					table.insert(roads, s)
				end
				for _, s in plan.Roads.Bridges do
					table.insert(roads, s)
				end
				local bad = {}
				for _, b in plan.Buildings do
					local r = buildingRect(b)
					for _, road in roads do
						if
							Geom.segmentTouchesRect(road.A.x, road.A.z, road.B.x, road.B.z, r, road.Width / 2 - 0.01)
						then
							table.insert(bad, b.Id .. "↔" .. road.Id)
						end
					end
				end
				expect(bad).toEqual({})
			end
		)

		t.test("건물끼리 겹침 없음(x0 순으로 훑는 독립 검사)", function()
			local rects = {}
			for _, b in getPlan().Buildings do
				local r = buildingRect(b)
				table.insert(rects, { r = r, id = b.Id })
			end
			table.sort(rects, function(a, b)
				return a.r.x0 < b.r.x0
			end)
			local bad = {}
			for i = 1, #rects do
				local a = rects[i]
				local j = i + 1
				while j <= #rects and rects[j].r.x0 < a.r.x1 do
					local b = rects[j]
					if a.r.z0 < b.r.z1 and b.r.z0 < a.r.z1 then
						table.insert(bad, a.id .. "×" .. b.id)
					end
					j += 1
				end
			end
			expect(bad).toEqual({})
		end)

		t.test(
			"건물 Id 는 오름차순이고 도시 건물은 '<구역ID>-<4자리>', 집은 '<마을ID>-H<2자리>' 형식이다",
			function()
				local plan = getPlan()
				local zoneIds = {}
				for _, zone in plan.Zones do
					zoneIds[zone.Id] = true
				end
				for i, b in plan.Buildings do
					if i > 1 then
						expect(plan.Buildings[i - 1].Id < b.Id).toBe(true)
					end
					if b.Kind == "House" then
						expect(string.find(b.Id, "^T%d%d%-H%d%d$") ~= nil).toBe(true)
					else
						-- 구역 ID 는 HarborNorth 처럼 영문자·숫자 이름이다. 접두가 실제 구역이고 건물의 Zone 과 같아야 한다
						local prefix = string.match(b.Id, "^(%w+)%-%d%d%d%d$")
						expect(prefix ~= nil).toBe(true)
						expect(zoneIds[prefix]).toBe(true)
						expect(b.Zone).toBe(prefix)
					end
				end
			end
		)
	end)

	t.describe("나머지는 숲이고, 작은 마을(집 5~15채) 15곳 안팎을 흩어 둔다", function()
		t.test("마을 13~17곳, 마을마다 집 5~15채, 집은 Buildings 안에 있다", function()
			local plan = getPlan()
			expect(#plan.Towns).toBeGreaterThanOrEqual(13)
			expect(#plan.Towns).toBeLessThanOrEqual(17)
			local houseByTown = {}
			for _, b in plan.Buildings do
				if b.Kind == "House" then
					houseByTown[b.Zone] = (houseByTown[b.Zone] or 0) + 1
				end
			end
			for _, town in plan.Towns do
				expect(#town.HouseIds).toBeGreaterThanOrEqual(5)
				expect(#town.HouseIds).toBeLessThanOrEqual(15)
				expect(houseByTown[town.Id]).toBe(#town.HouseIds)
			end
		end)

		t.test("마을 사이 간격 ≥ MinSpacing, 도시 구역·기지와 겹치지 않는다", function()
			local plan = getPlan()
			for i = 1, #plan.Towns do
				for j = i + 1, #plan.Towns do
					local a, b = plan.Towns[i], plan.Towns[j]
					local d = math.sqrt((a.Center.x - b.Center.x) ^ 2 + (a.Center.z - b.Center.z) ^ 2)
					expect(d).toBeGreaterThanOrEqual(cfg.Towns.MinSpacing - 0.01)
				end
				for _, zone in plan.Zones do
					expect(
						Geom.pointInRect(
							zone.Rect,
							plan.Towns[i].Center.x,
							plan.Towns[i].Center.z,
							plan.Towns[i].Radius
						)
					).toBe(false)
				end
			end
		end)

		t.test("숲 = 도시·마을·기지·도로·물 밖, 총수 ≤ MaxTrees", function()
			local plan = getPlan()
			expect(#plan.Trees).toBeGreaterThan(0)
			expect(#plan.Trees).toBeLessThanOrEqual(cfg.Forest.MaxTrees)
			local bad = {}
			for i, tree in plan.Trees do
				local reason = nil
				if classAt(plan, tree.x, tree.z) ~= 0 then
					reason = "물"
				end
				for _, zone in plan.Zones do
					if Geom.pointInRect(zone.Rect, tree.x, tree.z) then
						reason = "도시 구역"
					end
				end
				for _, town in plan.Towns do
					if math.sqrt((tree.x - town.Center.x) ^ 2 + (tree.z - town.Center.z) ^ 2) <= town.Radius then
						reason = "마을"
					end
				end
				for _, base in plan.Bases do
					if
						Geom.pointInRect(
							Geom.rectFromCenter(
								base.Center.x,
								base.Center.z,
								base.Footprint.w,
								base.Footprint.d,
								base.Yaw
							),
							tree.x,
							tree.z
						)
					then
						reason = "기지"
					end
				end
				for _, s in plan.Roads.Segments do
					if Geom.distPointSegment(tree.x, tree.z, s.A.x, s.A.z, s.B.x, s.B.z) <= s.Width / 2 then
						reason = "도로"
					end
				end
				if reason ~= nil then
					table.insert(bad, i .. ":" .. reason)
				end
			end
			expect(bad).toEqual({})
		end)
	end)

	t.describe("도로가 도시·마을·기지를 잇는다", function()
		t.test(
			"도로 그래프 연결: 허브(구역마다)·마을 입구·기지 정문 노드가 모두 있고 한 덩어리다",
			function()
				local plan = getPlan()
				local nodes = {}
				for _, node in plan.Roads.Nodes do
					nodes[node.Id] = node
				end
				for _, zone in plan.Zones do
					expect(nodes["Hub:" .. zone.Id] ~= nil).toBe(true)
				end
				for _, base in plan.Bases do
					expect(nodes["Gate:" .. base.Id] ~= nil).toBe(true)
				end
				local islandTowns = 0
				for _, town in plan.Towns do
					if town.Island then
						-- 섬은 다리로 잇지 않으므로 섬 마을은 도로 노드가 없다
						islandTowns += 1
						expect(nodes["Town:" .. town.Id] == nil).toBe(true)
					else
						expect(nodes["Town:" .. town.Id] ~= nil).toBe(true)
					end
				end
				expect(islandTowns).toBeGreaterThanOrEqual(cfg.Towns.MinByRegion.Island)
				expect(Kit.RoadNetwork.isConnected(plan.Roads)).toBe(true)
			end
		)

		t.test(
			"마을 입구 노드는 육지 마을과 일대일이다(섬 마을은 노드 없음, 집이 모자라 빠진 마을의 막다른 길 없음)",
			function()
				local plan = getPlan()
				local landTownIds = {}
				local islandTownCount = 0
				for _, town in plan.Towns do
					if town.Island then
						islandTownCount += 1
					else
						landTownIds[town.Id] = true
					end
				end
				local nodeCount = 0
				for _, node in plan.Roads.Nodes do
					if node.Kind == "Town" then
						nodeCount += 1
						-- 노드는 육지 마을 것이어야 한다(섬 마을이거나 계획에 없는 마을이면 실패)
						expect(landTownIds[string.sub(node.Id, #"Town:" + 1)]).toBe(true)
					end
				end
				expect(nodeCount + islandTownCount).toBe(#plan.Towns)
			end
		)

		t.test("바다 위 도로 없음: 모든 선분·다리의 표본이 바다가 아니다", function()
			local plan = getPlan()
			local bad = {}
			local function sample(road)
				for i = 0, 20 do
					local u = i / 20
					local x, z = road.A.x + (road.B.x - road.A.x) * u, road.A.z + (road.B.z - road.A.z) * u
					if classAt(plan, x, z) == 1 then
						table.insert(bad, road.Id)
						return
					end
				end
			end
			for _, road in plan.Roads.Segments do
				sample(road)
			end
			for _, road in plan.Roads.Bridges do
				sample(road)
			end
			expect(bad).toEqual({})
		end)

		t.test(
			"다리는 강 위에서만, 길이 ≤ MaxBridgeLength, 하류 폭 큰 강은 건너지 않는다",
			function()
				local plan = getPlan()
				expect(#plan.Roads.Bridges).toBeGreaterThan(0)
				for _, bridge in plan.Roads.Bridges do
					expect(bridge.Length).toBeLessThanOrEqual(cfg.MaxBridgeLength)
					expect(classAt(plan, bridge.A.x, bridge.A.z)).toBe(0) -- 끝은 육지
					expect(classAt(plan, bridge.B.x, bridge.B.z)).toBe(0)
					local mx, mz = (bridge.A.x + bridge.B.x) / 2, (bridge.A.z + bridge.B.z) / 2
					local hit = Kit.River.query(plan.Terrain.Rivers, mx, mz)
					expect(hit ~= nil and hit.Inside).toBe(true) -- 가운데는 강 위
					expect(hit.Width).toBeLessThan(cfg.Roads.WideRiverWidth)
					expect(classAt(plan, mx, mz) == 2 or classAt(plan, mx, mz) == 3).toBe(true)
				end
			end
		)
	end)

	t.describe(
		"군사기지: 구조물이 육지·해군기지 부두가 해안에 닿음·공군기지 활주로·기지마다 방공 자리",
		function()
			t.test(
				"부두는 육지와 바다를 모두 덮고, 함선 소환 지점은 항행 가능한 바다다",
				function()
					local plan = getPlan()
					-- 해군기지 두 곳(내해 BaseSouthwest · 동해안 BaseNaval)이 모두 부두를 갖는다
					local navals = {}
					for _, base in plan.Bases do
						if base.Kind == "Naval" then
							table.insert(navals, base)
						end
					end
					expect(#navals).toBe(2)
					for _, naval in navals do
						local pier
						for _, s in naval.Structures do
							if s.Kind == "Pier" then
								pier = s
							end
						end
						expect(pier ~= nil).toBe(true)
						local r = Geom.rectFromCenter(pier.Center.x, pier.Center.z, pier.Size.w, pier.Size.d, pier.Yaw)
						local zMid = (r.z0 + r.z1) / 2
						expect(classAt(plan, r.x0 + 1, zMid)).toBe(0) -- 육지 쪽 끝
						expect(classAt(plan, r.x1 - 1, zMid)).toBe(1) -- 바다(내해 또는 동쪽 바다) 쪽 끝
						expect(#naval.ShipSpawns).toBeGreaterThan(0)
						for _, ship in naval.ShipSpawns do
							expect(Kit.NavMask.isNavigable(plan, ship.Center.x, ship.Center.z)).toBe(true)
						end
					end
				end
			)

			t.test(
				"그 밖의 구조물은 모두 육지 위, 공군기지에 활주로가 있고 기지마다 방공 자리·군인 스폰 패드가 있다",
				function()
					local plan = getPlan()
					for _, base in plan.Bases do
						expect(#base.AntiAirSlots).toBeGreaterThan(0)
						expect(#base.SpawnPads).toBeGreaterThan(0)
						expect(base.TotalMaxHp).toBeGreaterThan(0)
						local hp, runway = 0, false
						for _, s in base.Structures do
							hp += s.MaxHp
							runway = runway or s.Kind == "Runway"
							if s.Kind ~= "Pier" then
								local r = Geom.rectFromCenter(s.Center.x, s.Center.z, s.Size.w, s.Size.d, s.Yaw)
								for _, p in
									{
										{ r.x0 + 0.01, r.z0 + 0.01 },
										{ r.x1 - 0.01, r.z1 - 0.01 },
										{ s.Center.x, s.Center.z },
									}
								do
									expect(classAt(plan, p[1], p[2])).toBe(0)
								end
							end
						end
						expect(base.TotalMaxHp).toBe(hp)
						expect(runway).toBe(base.Kind == "Air")
					end
				end
			)
		end
	)

	t.describe("도로는 기지 영역·구조물을 지나지 않는다(검사기와 독립된 확인)", function()
		-- 간선·다리 중심선을 1 stud 간격으로 훑어, 도로 폭/2 - 0.5 만큼 키운 기지 영역·구조물 사각형 안에 드는 표본이 없어야 한다
		t.test("간선도로·다리의 어느 표본도 기지 Footprint·구조물 안에 없다", function()
			local plan = getPlan()
			local rects = {}
			for _, base in plan.Bases do
				table.insert(rects, {
					Id = base.Id,
					Rect = Geom.rectFromCenter(
						base.Center.x,
						base.Center.z,
						base.Footprint.w,
						base.Footprint.d,
						base.Yaw
					),
				})
				for _, s in base.Structures do
					table.insert(rects, {
						Id = s.Id,
						Rect = Geom.rectFromCenter(s.Center.x, s.Center.z, s.Size.w, s.Size.d, s.Yaw),
					})
				end
			end
			local hits = {}
			local function visit(id, a, b, width)
				local dx, dz = b.x - a.x, b.z - a.z
				local m = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz)))
				local reach = width / 2 - 0.5
				for k = 0, m do
					local x, z = a.x + dx * k / m, a.z + dz * k / m
					for _, r in rects do
						local rc = r.Rect
						if x >= rc.x0 - reach and x <= rc.x1 + reach and z >= rc.z0 - reach and z <= rc.z1 + reach then
							hits[id .. "→" .. r.Id] = true
						end
					end
				end
			end
			for _, s in plan.Roads.Segments do
				if s.Kind == "Arterial" then
					visit(s.Id, s.A, s.B, s.Width)
				end
			end
			for _, b in plan.Roads.Bridges do
				visit(b.Id, b.A, b.B, b.Width)
			end
			local list = {}
			for key in hits do
				table.insert(list, key)
			end
			table.sort(list)
			expect(list).toEqual({})
		end)

		t.test(
			"그래도 모든 기지 정문은 도로망에 이어져 있다(간선이 정문까지 온다)",
			function()
				local plan = getPlan()
				local linked = {}
				for _, edge in plan.Roads.Edges do
					linked[edge.A] = true
					linked[edge.B] = true
				end
				for _, base in plan.Bases do
					expect(linked["Gate:" .. base.Id]).toBe(true)
				end
			end
		)
	end)

	t.describe("전체 불변식(MapPlan.validate)과 형식", function()
		t.test("완성된 계획은 validate 를 위반 없이 통과한다", function()
			local plan = getPlan()
			expect(MapPlan.validate(plan, cfg, Kit)).toEqual({})
		end)

		t.test("validate 는 계획을 고치지 않는다(해시 그대로)", function()
			local plan = getPlan()
			local before = PlanHash.of(plan)
			MapPlan.validate(plan, cfg, Kit)
			expect(PlanHash.of(plan)).toBe(before)
			expect(plan.Hash).toBe(before)
		end)

		t.test("계획 머리말: Version·Seed·Size·GroundY·WaterY·HeightFn·Hash 필드", function()
			local plan = getPlan()
			expect(plan.Version).toBe(cfg.Version)
			expect(plan.Seed).toBe(cfg.Seed)
			expect(plan.Size).toBe(10000)
			expect(plan.WaterY).toBe(plan.GroundY - cfg.WaterDrop)
			expect(plan.Terrain.HeightFn).toEqual({ Kind = "Flat", Y = plan.GroundY })
			expect(#plan.Hash).toBe(16)
			expect(PlanHash.of(plan)).toBe(plan.Hash)
		end)

		t.test("Stats 는 계획에서 다시 계산한 값과 같다", function()
			local plan = getPlan()
			expect(MapPlan.computeStats(plan, cfg, Kit)).toEqual(plan.Stats)
		end)

		t.test("Warnings 는 문자열 배열이다", function()
			for _, warning in getPlan().Warnings do
				expect(type(warning)).toBe("string")
			end
		end)
	end)
end
