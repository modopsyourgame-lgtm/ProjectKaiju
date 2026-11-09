--!nonstrict
-- 3a단계 layout: TownLayout(마을 위치 sites → 집·거리 build). 계약: docs/stages/stage-3a.md §3.4, 결정 D-059.
-- 사양: "나머지는 숲이고, 작은 마을(집 5~15채) 15곳 안팎을 흩어 둔다." 마을 13~17곳·집 5~15채·간격(도시·기지·물·마을).
-- 도로는 작은 고정 입력(roads)으로 시험한다. 지형은 기본 래스터(20 studs) geo 를 쓴다.
return function(t)
	local Kit = require("../../support/MapKit")
	local Map = t.load("shared/Config/Map")
	local expect = t.expect
	local Geom = Kit.MapGeom
	local TownLayout = Kit.TownLayout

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

	local coast = Kit.Coast.build(Map)
	local rivers = Kit.River.build(Map)
	local water = Kit.NavMask.build(Map, coast, rivers)

	local function ctxFor(cfg)
		return {
			Cfg = cfg,
			Kit = Kit,
			Streams = Kit.MapStreams.new(Kit.Rng, cfg.Seed),
			Coast = coast,
			Rivers = rivers,
			Water = water,
			Step = function() end,
		}
	end
	local function variant(edit)
		local cfg = deepCopy(Map)
		edit(cfg)
		return cfg
	end

	local ctx = ctxFor(Map)
	local zones = Kit.CityLayout.zones(Map)
	local bases = Kit.BaseLayout.build(ctx)
	local sites = TownLayout.sites(ctx, zones, bases)
	local noRoads = { Segments = {}, Bridges = {} }
	local sitesBefore = deepCopy(sites)
	local built = TownLayout.build(ctx, sites, noRoads)
	local towns = Map.Towns
	local half = Map.Size / 2

	local function distToRect(r, x, z)
		local dx = math.max(r.x0 - x, 0, x - r.x1)
		local dz = math.max(r.z0 - z, 0, z - r.z1)
		return math.sqrt(dx * dx + dz * dz)
	end

	local function streetEnds(site)
		local c, l = site.Center, site.Length
		if site.Yaw == 0 then
			return { x = c.x - l / 2, z = c.z }, { x = c.x + l / 2, z = c.z }
		end
		return { x = c.x, z = c.z - l / 2 }, { x = c.x, z = c.z + l / 2 }
	end

	t.describe("sites: 포아송 원판 위치", function()
		t.test("마을 13~17곳(기본 15곳)이고 Id 는 T01… 채택 순서다", function()
			expect(#sites).toBeGreaterThanOrEqual(towns.CountMin)
			expect(#sites).toBeLessThanOrEqual(towns.CountMax)
			expect(#sites).toBe(towns.Count)
			for i, s in sites do
				expect(s.Id).toBe(string.format("T%02d", i))
			end
		end)

		t.test(
			"집 5~15채, 방향 0|90, 거리 길이·반경이 공식과 같고 마을 전체를 덮는다",
			function()
				for _, s in sites do
					expect(s.HouseCount).toBeGreaterThanOrEqual(towns.HousesMin)
					expect(s.HouseCount).toBeLessThanOrEqual(towns.HousesMax)
					expect(s.Yaw == 0 or s.Yaw == 90).toBe(true)
					expect(s.Length).toBe(math.ceil(s.HouseCount / 2) * towns.HouseSpacing + 2 * towns.StreetPad)
					local reach = math.sqrt((s.Length / 2) ^ 2 + (towns.HouseOffset + towns.HouseSideMax / 2) ^ 2)
					expect(s.Radius).toBeGreaterThanOrEqual(reach)
					expect(s.Radius).toBeLessThan(reach + 0.02)
				end
			end
		)

		t.test("마을 중심 사이 간격 ≥ MinSpacing", function()
			for i = 1, #sites do
				for j = i + 1, #sites do
					local dx = sites[i].Center.x - sites[j].Center.x
					local dz = sites[i].Center.z - sites[j].Center.z
					expect(math.sqrt(dx * dx + dz * dz)).toBeGreaterThanOrEqual(towns.MinSpacing)
				end
			end
		end)

		t.test(
			"도시 구역과는 CityBuffer, 기지와는 BaseBuffer 이상 떨어진다(마을 반경 포함)",
			function()
				for _, s in sites do
					for _, z in zones do
						expect(distToRect(z.Rect, s.Center.x, s.Center.z) - s.Radius).toBeGreaterThanOrEqual(
							towns.CityBuffer
						)
					end
					for _, b in bases do
						local r = Geom.rectFromCenter(b.Center.x, b.Center.z, b.Footprint.w, b.Footprint.d, b.Yaw)
						expect(distToRect(r, s.Center.x, s.Center.z) - s.Radius).toBeGreaterThanOrEqual(
							towns.BaseBuffer
						)
					end
				end
			end
		)

		t.test(
			"바다·강과 WaterBuffer 이상 떨어진다: 반경+버퍼 원 둘레·안쪽 표본이 모두 육지",
			function()
				for _, s in sites do
					local reach = s.Radius + towns.WaterBuffer
					expect(Kit.Coast.distanceToShore(coast, s.Center.x, s.Center.z) - s.Radius).toBeGreaterThanOrEqual(
						towns.WaterBuffer
					)
					for ring = 1, 4 do
						for k = 0, 15 do
							local angle = k / 16 * 2 * math.pi
							local x = s.Center.x + reach * ring / 4 * math.cos(angle)
							local z = s.Center.z + reach * ring / 4 * math.sin(angle)
							expect(Kit.NavMask.classAt(water, x, z)).toBe(0)
							expect(Kit.River.isRiver(rivers, x, z)).toBe(false)
						end
					end
				end
			end
		)

		t.test("맵 가장자리와 EdgeMargin 이상 떨어진다", function()
			for _, s in sites do
				expect(math.abs(s.Center.x) + s.Radius).toBeLessThanOrEqual(half - towns.EdgeMargin)
				expect(math.abs(s.Center.z) + s.Radius).toBeLessThanOrEqual(half - towns.EdgeMargin)
			end
		end)

		t.test("Entry 는 거리의 한쪽 끝 중 맵 중심에 가까운 쪽이다", function()
			for _, s in sites do
				local a, b = streetEnds(s)
				local da, db = math.sqrt(a.x ^ 2 + a.z ^ 2), math.sqrt(b.x ^ 2 + b.z ^ 2)
				local near = if da <= db then a else b
				expect(math.abs(s.Entry.x - near.x)).toBeLessThan(0.01)
				expect(math.abs(s.Entry.z - near.z)).toBeLessThan(0.01)
			end
		end)

		t.test(
			"입력(zones·bases)을 고치지 않고 같은 시드 → 같은 위치, 다른 시드 → 다른 위치",
			function()
				local zonesCopy, basesCopy = deepCopy(zones), deepCopy(bases)
				expect(TownLayout.sites(ctx, zones, bases)).toEqual(sites)
				expect(zones).toEqual(zonesCopy)
				expect(bases).toEqual(basesCopy)
				local other = TownLayout.sites(
					ctxFor(variant(function(c)
						c.Seed = Map.Seed + 1
					end)),
					zones,
					bases
				)
				expect(other).never.toEqual(sites)
			end
		)

		t.test("자리가 없으면 Count 보다 적게 놓인다(MinSpacing 이 맵보다 크면 1곳)", function()
			local cfg = variant(function(c)
				c.Towns.MinSpacing = 100000
			end)
			expect(#TownLayout.sites(ctxFor(cfg), zones, bases)).toBe(1)
		end)

		t.test("Count 0 이면 마을이 없다(경계값)", function()
			local cfg = variant(function(c)
				c.Towns.Count = 0
			end)
			expect(TownLayout.sites(ctxFor(cfg), zones, bases)).toEqual({})
		end)
	end)

	t.describe("build: 거리 한 줄 + 양옆 집", function()
		local function houseRect(b)
			return Geom.rectFromCenter(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw)
		end

		t.test(
			'도로가 없으면 모든 마을에 집이 5~15채, Id "<마을ID>-H<2자리>", Kind House, Zone = 마을 ID',
			function()
				expect(#built.Towns).toBe(#sites)
				local seen = {}
				for _, town in built.Towns do
					expect(#town.HouseIds).toBeGreaterThanOrEqual(towns.HousesMin)
					expect(#town.HouseIds).toBeLessThanOrEqual(towns.HousesMax)
					for n, id in town.HouseIds do
						expect(id).toBe(string.format("%s-H%02d", town.Id, n))
						expect(seen[id]).toBeNil()
						seen[id] = true
					end
				end
				local total = 0
				for _, b in built.Buildings do
					total += 1
					expect(b.Kind).toBe("House")
					expect(seen[b.Id]).toBe(true)
					expect(string.sub(b.Id, 1, #b.Zone + 2)).toBe(b.Zone .. "-H")
				end
				local sum = 0
				for _, town in built.Towns do
					sum += #town.HouseIds
				end
				expect(total).toBe(sum)
			end
		)

		t.test(
			"집 데이터: 크기·층수·높이·예상 파트 수·Yaw 90 배수가 Config 범위·공식과 같다",
			function()
				for _, b in built.Buildings do
					expect(b.Size.w).toBeGreaterThanOrEqual(towns.HouseSideMin)
					expect(b.Size.w).toBeLessThanOrEqual(towns.HouseSideMax)
					expect(b.Size.d).toBeGreaterThanOrEqual(towns.HouseSideMin)
					expect(b.Size.d).toBeLessThanOrEqual(towns.HouseSideMax)
					expect(b.Floors).toBeGreaterThanOrEqual(towns.HouseFloorsMin)
					expect(b.Floors).toBeLessThanOrEqual(towns.HouseFloorsMax)
					expect(b.FloorHeight).toBe(towns.HouseFloorHeight)
					expect(b.Height).toBe(b.Floors * towns.HouseFloorHeight)
					expect(b.Yaw % 90).toBe(0)
					local parts = b.Floors * (math.ceil(2 * (b.Size.w + b.Size.d) / Map.Budget.PieceWidth) + 1)
					expect(b.EstParts).toBe(parts)
				end
			end
		)

		t.test(
			"거리는 중심을 지나는 축 정렬 선분이고 양옆 두 줄에 집이 선다(중심선에서 HouseOffset)",
			function()
				local byId = {}
				for _, s in sites do
					byId[s.Id] = s
				end
				for _, town in built.Towns do
					local site = byId[town.Id]
					local street
					for _, s in built.Streets do
						if s.Id == town.StreetId then
							street = s
						end
					end
					expect(town.StreetId).toBe("TS:" .. town.Id)
					expect(street.Kind).toBe("TownStreet")
					expect(street.Width).toBe(towns.StreetWidth)
					local a, b = streetEnds(site)
					expect(math.abs(street.A.x - a.x)).toBeLessThan(0.01)
					expect(math.abs(street.B.z - b.z)).toBeLessThan(0.01)
					local sides = { [-1] = 0, [1] = 0 }
					for _, houseId in town.HouseIds do
						for _, b2 in built.Buildings do
							if b2.Id == houseId then
								local across = if site.Yaw == 0
									then b2.Center.z - site.Center.z
									else b2.Center.x - site.Center.x
								expect(math.abs(math.abs(across) - towns.HouseOffset)).toBeLessThan(0.01)
								sides[across < 0 and -1 or 1] += 1
								local dx, dz = b2.Center.x - site.Center.x, b2.Center.z - site.Center.z
								expect(math.sqrt(dx * dx + dz * dz)).toBeLessThanOrEqual(site.Radius)
							end
						end
					end
					expect(math.abs(sides[-1] - sides[1])).toBeLessThanOrEqual(1)
				end
			end
		)

		t.test("집은 육지 위에 있고 서로 겹치지 않는다", function()
			local index = Geom.newIndex(100)
			for i, b in built.Buildings do
				Geom.indexInsert(index, i, houseRect(b))
			end
			for i, b in built.Buildings do
				local r = houseRect(b)
				expect(#Geom.indexQuery(index, r, 0)).toBe(1)
				for gx = 0, 2 do
					for gz = 0, 2 do
						local x, z = r.x0 + (r.x1 - r.x0) * gx / 2, r.z0 + (r.z1 - r.z0) * gz / 2
						expect(Kit.NavMask.classAt(water, x, z)).toBe(0)
					end
				end
				expect(i >= 1).toBe(true)
			end
		end)

		t.test(
			"집이 도로에 걸리면 그 집만 건너뛴다: 거리 중간을 가로지르는 좁은 도로",
			function()
				local site = sites[1]
				local cross
				if site.Yaw == 0 then
					cross = {
						A = { x = site.Center.x, z = site.Center.z - 200 },
						B = { x = site.Center.x, z = site.Center.z + 200 },
					}
				else
					cross = {
						A = { x = site.Center.x - 200, z = site.Center.z },
						B = { x = site.Center.x + 200, z = site.Center.z },
					}
				end
				local roads = {
					Segments = { { Id = "RA00001", Kind = "Arterial", A = cross.A, B = cross.B, Width = 20 } },
					Bridges = {},
				}
				local result = TownLayout.build(ctx, { site }, roads)
				local free = TownLayout.build(ctx, { site }, noRoads)
				local fewer = #result.Buildings < #free.Buildings or #result.Towns == 0
				expect(fewer).toBe(true)
				for _, b in result.Buildings do
					expect(Geom.segmentTouchesRect(cross.A.x, cross.A.z, cross.B.x, cross.B.z, houseRect(b), 10)).toBe(
						false
					)
				end
			end
		)

		t.test(
			"집이 HousesMin 미만이 되면 그 마을은 계획에서 뺀다(마을 전체를 덮는 넓은 도로)",
			function()
				local site = sites[1]
				local roads = {
					Segments = {
						{
							Id = "RA00001",
							Kind = "Arterial",
							A = { x = site.Center.x - 500, z = site.Center.z },
							B = { x = site.Center.x + 500, z = site.Center.z },
							Width = 600,
						},
					},
					Bridges = {},
				}
				local result = TownLayout.build(ctx, { site, sites[2] }, roads)
				for _, town in result.Towns do
					expect(town.Id).never.toBe(site.Id)
				end
				for _, s in result.Streets do
					expect(s.Id).never.toBe("TS:" .. site.Id)
				end
				for _, b in result.Buildings do
					expect(b.Zone).never.toBe(site.Id)
				end
			end
		)

		t.test(
			"집 간격: HouseSpacing 이 집보다 좁으면 겹치는 집은 건너뛰고(집 수가 줄거나 마을이 빠지고) 남은 집은 겹치지 않는다",
			function()
				local cfg = variant(function(c)
					c.Towns.HouseSpacing = 8
					c.Towns.HousesMin = 2
				end)
				local narrowCtx = ctxFor(cfg)
				local narrowSites = TownLayout.sites(narrowCtx, zones, bases)
				local result = TownLayout.build(narrowCtx, narrowSites, noRoads)
				local planned, placed = 0, #result.Buildings
				for _, s in narrowSites do
					planned += s.HouseCount
				end
				expect(placed).toBeLessThan(planned)
				local index = Geom.newIndex(100)
				for i, b in result.Buildings do
					Geom.indexInsert(index, i, houseRect(b))
				end
				for _, b in result.Buildings do
					expect(#Geom.indexQuery(index, houseRect(b), 0)).toBe(1)
				end
			end
		)

		t.test("다리도 집이 비켜야 하는 도로다", function()
			local site = sites[1]
			local roads = {
				Segments = {},
				Bridges = {
					{
						Id = "BR001",
						A = { x = site.Center.x - 500, z = site.Center.z },
						B = { x = site.Center.x + 500, z = site.Center.z },
						Width = 600,
						Length = 1000,
						RiverId = "Main",
						EdgeId = "RE001",
					},
				},
			}
			expect(#TownLayout.build(ctx, { site }, roads).Towns).toBe(0)
		end)

		t.test("입력 sites 를 고치지 않고 같은 시드 → 같은 결과", function()
			expect(sites).toEqual(sitesBefore)
			expect(TownLayout.build(ctx, sites, noRoads)).toEqual(built)
		end)
	end)
end
