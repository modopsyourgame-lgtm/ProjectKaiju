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

	local function buildingRect(b)
		return Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw)
	end

	t.describe("사양 좌표(정규화 × 10000 - 5000, 직접 적은 값)", function()
		t.test(
			"동쪽 바다: 해안선 x≈0.77, 남쪽(z>0.85)에서 해안이 동쪽으로 휘어 x≈0.98까지",
			function()
				local coast = getPlan().Terrain.Coast
				expect(Kit.Coast.shoreX(coast, -5000)).toBeNear(2700, 1e-6) -- 북쪽 끝 x=0.77
				expect(Kit.Coast.shoreX(coast, 3500)).toBeNear(2700, 1e-6) -- z=0.85
				expect(Kit.Coast.shoreX(coast, 5000)).toBeNear(4800, 1e-6) -- 남쪽 끝 x=0.98
				local last = Kit.Coast.shoreX(coast, 3500)
				for z = 3600, 4300, 100 do -- z=0.93(4300) 에서 x=0.98 에 닿는다
					expect(Kit.Coast.shoreX(coast, z)).toBeGreaterThan(last) -- z>0.85 에서 계속 동쪽으로
					last = Kit.Coast.shoreX(coast, z)
				end
			end
		)

		t.test(
			"큰 강: 북서 (0.02,0.08)에서 남동쪽 (0.37,0.39)까지, 거기서 동쪽으로 바다(0.77, z 0.39~0.50)로 흐른다",
			function()
				local main = getPlan().Terrain.Rivers[1]
				expect(main.Id).toBe("Main")
				expect(main.Points[1].x).toBe(-4800)
				expect(main.Points[1].z).toBe(-4200)
				local found = false
				for _, p in main.Points do
					if p.x == -1300 and p.z == -1100 then
						found = true
					end
				end
				expect(found).toBe(true)
				local mouth = main.Points[#main.Points]
				expect(mouth.x).toBe(2700) -- 바다(해안 x=0.77)에 닿는다
				expect(mouth.z - mouth.w / 2).toBeNear(-1100, 1) -- z 0.39
				expect(mouth.z + mouth.w / 2).toBeNear(0, 1) -- z 0.50
			end
		)

		t.test("하류(동쪽)가 가장 넓고 상류로 갈수록 좁아진다", function()
			local main = getPlan().Terrain.Rivers[1]
			for i = 2, #main.Points do
				expect(main.Points[i].w).toBeGreaterThanOrEqual(main.Points[i - 1].w)
			end
			expect(main.Points[#main.Points].w).toBeGreaterThan(main.Points[1].w * 10)
		end)

		t.test("(0.35,0.45) 근처에서 남쪽 지류가 (0.38,0.70)까지 이어지고, 지류는 좁다", function()
			local plan = getPlan()
			local tributary = plan.Terrain.Rivers[2]
			expect(tributary.Id).toBe("Tributary")
			local last = tributary.Points[#tributary.Points]
			expect(last.x).toBe(-1200) -- 0.38
			expect(last.z).toBe(2000) -- 0.70
			local nearest = math.huge
			for _, p in tributary.Points do
				nearest = math.min(nearest, math.sqrt((p.x + 1500) ^ 2 + (p.z + 500) ^ 2)) -- (0.35, 0.45)
				expect(p.w).toBeLessThan(plan.Nav.MinWidth)
			end
			expect(nearest).toBeLessThan(150)
		end)

		t.test(
			"대도시1(강을 둘러쌈) 강 북쪽·강 남쪽·지류 서쪽, 대도시2: 사양 사각형 4개",
			function()
				local expected = {
					City1North = { -2700, -2900, 2700, -1100 },
					City1South = { -1300, 0, 2700, 1300 },
					City1West = { -3200, -1700, -2300, 1000 },
					City2 = { -4600, 2300, -1800, 4700 },
				}
				local plan = getPlan()
				expect(#plan.Zones).toBe(4)
				for _, zone in plan.Zones do
					local want = expected[zone.Id]
					expect(want ~= nil).toBe(true)
					expect({ zone.Rect.x0, zone.Rect.z0, zone.Rect.x1, zone.Rect.z1 }).toEqual(want)
				end
			end
		)

		t.test(
			"군사기지 5곳: 북부 / 북서 / 남서 / 남부 공군기지 / 해군기지(해안 부두)",
			function()
				local expected = {
					BaseNorth = { 500, -4300, "Ground" },
					BaseNorthwest = { -4200, -500, "Ground" },
					BaseSouthwest = { -800, 3000, "Ground" },
					BaseAir = { 1000, 4300, "Air" },
					BaseNaval = { 2400, 2200, "Naval" },
				}
				local plan = getPlan()
				expect(#plan.Bases).toBe(5)
				for _, base in plan.Bases do
					local want = expected[base.Id]
					expect(want ~= nil).toBe(true)
					expect({ base.Center.x, base.Center.z, base.Kind }).toEqual(want)
					expect(classAt(plan, base.Center.x, base.Center.z)).toBe(0) -- 육지 위
				end
			end
		)

		t.test(
			"항행 가능 구간을 데이터 마스크로: 바다 가능·하류 가능·상류 불가·지류 불가·육지 불가",
			function()
				local plan = getPlan()
				expect(Kit.NavMask.isNavigable(plan, 4000, 0)).toBe(true) -- 바다
				expect(Kit.NavMask.isNavigable(plan, 2000, -550)).toBe(true) -- 하류(폭 800 이상)
				expect(Kit.NavMask.isNavigable(plan, -4800, -4200)).toBe(false) -- 상류 시작(폭 40)
				expect(Kit.NavMask.isNavigable(plan, -1500, -500)).toBe(false) -- 지류(폭 50)
				expect(classAt(plan, -1500, -500)).toBe(3)
				expect(Kit.NavMask.isNavigable(plan, -3000, 3500)).toBe(false) -- 육지
				expect(#plan.Nav.Reaches).toBeGreaterThan(0)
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
				for i, b in plan.Buildings do
					if i > 1 then
						expect(plan.Buildings[i - 1].Id < b.Id).toBe(true)
					end
					if b.Kind == "House" then
						expect(string.find(b.Id, "^T%d%d%-H%d%d$") ~= nil).toBe(true)
					else
						expect(string.find(b.Id, "^City%w+%-%d%d%d%d$") ~= nil).toBe(true)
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
				for _, town in plan.Towns do
					expect(nodes["Town:" .. town.Id] ~= nil).toBe(true)
				end
				expect(Kit.RoadNetwork.isConnected(plan.Roads)).toBe(true)
			end
		)

		t.test(
			"마을 입구 노드는 계획의 마을과 일대일이다(집이 모자라 빠진 마을의 막다른 길 없음)",
			function()
				local plan = getPlan()
				local townIds = {}
				for _, town in plan.Towns do
					townIds[town.Id] = true
				end
				local nodeCount = 0
				for _, node in plan.Roads.Nodes do
					if node.Kind == "Town" then
						nodeCount += 1
						expect(townIds[string.sub(node.Id, #"Town:" + 1)]).toBe(true)
					end
				end
				expect(nodeCount).toBe(#plan.Towns)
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
					local naval
					for _, base in plan.Bases do
						if base.Kind == "Naval" then
							naval = base
						end
					end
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
					expect(classAt(plan, r.x1 - 1, zMid)).toBe(1) -- 바다 쪽 끝
					expect(#naval.ShipSpawns).toBeGreaterThan(0)
					for _, ship in naval.ShipSpawns do
						expect(Kit.NavMask.isNavigable(plan, ship.Center.x, ship.Center.z)).toBe(true)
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
