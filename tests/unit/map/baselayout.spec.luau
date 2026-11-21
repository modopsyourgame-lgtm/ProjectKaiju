--!nonstrict
-- 3a단계 layout: BaseLayout(군사기지 5곳). 계약: docs/stages/stage-3a.md §3.5, 결정 D-062.
-- 사양(D-377): "군사기지 5곳: 1 북부 육군 (0.50,0.07) / 2 서부 산악 육군 (0.10,0.50) / 3 공군 (0.20,0.78) / 4 내해 해군 (0.36,0.78) / 5 동해안 해군·육군 (0.76,0.62)"(Id 는 옛 이름 유지). 옛 사양: (0.74,0.72, 해안 부두)."
--       "군대는 기지에서 스폰한다. 기지마다 기본 방공시설(자동 포탑)", "구조물 HP 합계가 50% 이하가 되면 반파".
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local Kit = require("../../support/MapKit")
	local Map = TestConfig.default() -- 기하 시험의 기준 설정(한 변 10000, MapTestConfig): 손으로 적은 월드 좌표가 이 크기를 가정한다(배포 크기 15000 은 map_invariants 가 검사한다)
	local MapKinds = t.load("shared/Data/MapKinds")
	local expect = t.expect
	local Geom = Kit.MapGeom
	local BaseLayout = Kit.BaseLayout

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
	local water = Kit.NavMask.build(Map, coast, rivers, nil, Kit.Coast)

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
	local bases = BaseLayout.build(ctx)
	local byId = {}
	for _, b in bases do
		byId[b.Id] = b
	end

	local function isWaterExact(x, z)
		return Kit.Coast.isSea(coast, x, z) or Kit.River.isRiver(rivers, x, z) or Kit.NavMask.classAt(water, x, z) ~= 0
	end

	local function structureRect(s)
		return Geom.rectFromCenter(s.Center.x, s.Center.z, s.Size.w, s.Size.d, s.Yaw)
	end

	local function footprintRect(b)
		return Geom.rectFromCenter(b.Center.x, b.Center.z, b.Footprint.w, b.Footprint.d, b.Yaw)
	end

	local function onLand(rect)
		for i = 0, 6 do
			for j = 0, 6 do
				if isWaterExact(rect.x0 + (rect.x1 - rect.x0) * i / 6, rect.z0 + (rect.z1 - rect.z0) * j / 6) then
					return false
				end
			end
		end
		return true
	end

	local function contains(outer, inner)
		return inner.x0 >= outer.x0 - 0.01
			and inner.x1 <= outer.x1 + 0.01
			and inner.z0 >= outer.z0 - 0.01
			and inner.z1 <= outer.z1 + 0.01
	end

	t.describe("기지 5곳: 사양 좌표", function()
		local expected = {
			{ "BaseNorth", "Ground", 0, -4300 },
			{ "BaseNorthwest", "Ground", -4000, 0 },
			{ "BaseAir", "Air", -3000, 2800 },
			{ "BaseSouthwest", "Naval", -1400, 2800 },
			{ "BaseNaval", "Naval", 2600, 1200 },
		}
		t.test(
			"북부 육군 (0.50,0.07) / 서부 산악 육군 (0.10,0.50) / 공군 (0.20,0.78) / 내해 해군 (0.36,0.78) / 동해안 해군 (0.76,0.62) 가 Config 순서로 나온다",
			function()
				expect(#bases).toBe(5)
				for i, e in expected do
					expect(bases[i].Id).toBe(e[1])
					expect(bases[i].Kind).toBe(e[2])
					expect(bases[i].Center).toEqual({ x = e[3], z = e[4] })
				end
			end
		)

		t.test("기지 영역·구조물은 전부 육지 위에 있다(부두만 바다로 뻗는다)", function()
			for _, b in bases do
				expect(isWaterExact(b.Center.x, b.Center.z)).toBe(false)
				expect(onLand(footprintRect(b))).toBe(true)
				for _, s in b.Structures do
					if s.Kind ~= "Pier" then
						expect(onLand(structureRect(s))).toBe(true)
					end
				end
				for _, pad in b.SpawnPads do
					expect(isWaterExact(pad.Center.x, pad.Center.z)).toBe(false)
				end
			end
		end)

		t.test("구조물·패드·방공 자리가 기지 영역 안에 있다(부두 제외)", function()
			for _, b in bases do
				local area = footprintRect(b)
				for _, s in b.Structures do
					if s.Kind ~= "Pier" then
						expect(contains(area, structureRect(s))).toBe(true)
					end
				end
				for _, list in { b.SpawnPads, b.SummonPads } do
					for _, p in list do
						expect(contains(area, Geom.rectFromCenter(p.Center.x, p.Center.z, p.Size.w, p.Size.d, p.Yaw))).toBe(
							true
						)
					end
				end
				for _, slot in b.AntiAirSlots do
					expect(Geom.pointInRect(area, slot.Center.x, slot.Center.z)).toBe(true)
				end
			end
		end)

		t.test("기지끼리 영역이 겹치지 않는다", function()
			for i = 1, #bases do
				for j = i + 1, #bases do
					expect(Geom.rectsOverlap(footprintRect(bases[i]), footprintRect(bases[j]))).toBe(false)
				end
			end
		end)
	end)

	t.describe("구조물·패드·정문", function()
		t.test(
			'Id 규칙: 구조물 "<BaseId>/<이름>", 패드 SP/SM/AA/SH + 2자리 번호, 계획 전체에서 유일',
			function()
				local seen = {}
				local function claim(id)
					expect(seen[id]).toBeNil()
					seen[id] = true
				end
				for _, b in bases do
					for _, s in b.Structures do
						expect(string.sub(s.Id, 1, #b.Id + 1)).toBe(b.Id .. "/")
						claim(s.Id)
					end
					for n, p in b.SpawnPads do
						expect(p.Id).toBe(string.format("%s/SP%02d", b.Id, n))
						expect(p.Kind).toBe("Soldier")
						claim(p.Id)
					end
					for n, p in b.SummonPads do
						expect(p.Id).toBe(string.format("%s/SM%02d", b.Id, n))
						expect(p.Kind == "Ground" or p.Kind == "Air").toBe(true)
						claim(p.Id)
					end
					for n, p in b.AntiAirSlots do
						expect(p.Id).toBe(string.format("%s/AA%02d", b.Id, n))
						claim(p.Id)
					end
					for n, p in b.ShipSpawns do
						expect(p.Id).toBe(string.format("%s/SH%02d", b.Id, n))
						claim(p.Id)
					end
				end
			end
		)

		t.test(
			"기지마다 군인 스폰 패드·기본 방공 자리가 있고 종류가 Data/MapKinds 에 있다",
			function()
				for _, b in bases do
					expect(#b.SpawnPads).toBeGreaterThan(0)
					expect(#b.AntiAirSlots).toBeGreaterThan(0)
					for _, s in b.Structures do
						expect(MapKinds.StructureKinds[s.Kind] ~= nil).toBe(true)
						expect(s.MaxHp).toBeGreaterThan(0)
					end
					for _, list in { b.SpawnPads, b.SummonPads } do
						for _, p in list do
							expect(MapKinds.PadKinds[p.Kind] ~= nil).toBe(true)
						end
					end
					expect(MapKinds.BaseKinds).toContain(b.Kind)
				end
			end
		)

		t.test("TotalMaxHp = 구조물 MaxHp 합(8단계 반파 판정의 분모)", function()
			for _, b in bases do
				local sum = 0
				for _, s in b.Structures do
					sum += s.MaxHp
				end
				expect(b.TotalMaxHp).toBe(sum)
			end
			-- 해군기지 합계에는 부두 HP 가 들어간다
			expect(byId.BaseNaval.TotalMaxHp).toBe(12800)
			expect(byId.BaseSouthwest.TotalMaxHp).toBe(12800)
		end)

		t.test("정문 점: GateSide 변 중점에서 GateOutset 만큼 바깥, Yaw 는 바깥 방향", function()
			-- BaseNorth(S 변), BaseNorthwest(E 변), BaseSouthwest/Air/Naval(N 변)
			local gate = byId.BaseNorth.Gate
			expect(gate).toEqual({ x = 0, z = -4300 + 180 + 20, Yaw = 180 })
			gate = byId.BaseNorthwest.Gate
			expect(gate).toEqual({ x = -4000 + 210 + 20, z = 0, Yaw = 270 })
			gate = byId.BaseAir.Gate
			expect(gate).toEqual({ x = -3000, z = 2800 - 210 - 20, Yaw = 0 })
			expect(byId.BaseSouthwest.Gate).toEqual({ x = -1400, z = 2800 - 180 - 20, Yaw = 0 })
			expect(byId.BaseNaval.Gate).toEqual({ x = 2600, z = 1200 - 180 - 20, Yaw = 0 })
		end)

		t.test(
			"기지 Yaw 90: 로컬 (110, -80) 구조물이 월드에서 (-80, -110) 만큼 움직이고 정문 Yaw 도 같이 돈다",
			function()
				local cfg = variant(function(c)
					c.Bases[1].Yaw = 90
				end)
				local rotated = BaseLayout.build(ctxFor(cfg))[1]
				local barracks
				for _, s in rotated.Structures do
					if s.Id == "BaseNorth/BarracksB" then
						barracks = s
					end
				end
				expect(barracks.Center).toEqual({ x = 0 - 80, z = -4300 - 110 })
				expect(barracks.Yaw).toBe(90)
				expect(rotated.Gate.Yaw).toBe((180 + 90) % 360)
			end
		)
	end)

	t.describe("공군기지: 활주로", function()
		t.test('공군기지에는 Kind "Runway" 긴 박스(Config 크기)가 육지 위에 있다', function()
			local runway
			for _, s in byId.BaseAir.Structures do
				if s.Kind == "Runway" then
					runway = s
				end
			end
			expect(runway.Id).toBe("BaseAir/Runway")
			expect(runway.Size.w).toBe(1200)
			expect(runway.Size.d).toBe(60)
			expect(runway.Size.w).toBeGreaterThan(runway.Size.d * 10)
			expect(onLand(structureRect(runway))).toBe(true)
			for _, id in { "BaseNorth", "BaseNorthwest", "BaseSouthwest", "BaseNaval" } do
				for _, s in byId[id].Structures do
					expect(s.Kind).never.toBe("Runway")
				end
			end
		end)

		t.test("공군기지 소환 패드에 항공기(Air) 패드가 있다", function()
			local air = 0
			for _, p in byId.BaseAir.SummonPads do
				if p.Kind == "Air" then
					air += 1
				end
			end
			expect(air).toBeGreaterThan(0)
		end)
	end)

	t.describe("해군기지: 부두를 해안까지 계산한다", function()
		local function pierOf(base)
			for _, s in base.Structures do
				if s.Kind == "Pier" then
					return s
				end
			end
			return nil
		end

		t.test("부두 길이 = (기지 중심에서 해안까지 거리 + Overshoot) - StartX", function()
			local base = byId.BaseNaval
			local pier = pierOf(base)
			local cfgPier = Map.BaseKinds.Naval.Pier
			local shore = Kit.Coast.shoreX(coast, base.Center.z) - base.Center.x
			expect(pier.Id).toBe("BaseNaval/Pier")
			expect(math.abs(pier.Size.w - (shore + cfgPier.Overshoot - cfgPier.StartX))).toBeLessThan(0.01)
			expect(pier.Size.d).toBe(cfgPier.Width)
			expect(pier.Size.h).toBe(cfgPier.Height)
			expect(pier.MaxHp).toBe(cfgPier.Hp)
			expect(pier.Center.z).toBe(base.Center.z)
			expect(math.abs(pier.Center.x - (base.Center.x + cfgPier.StartX + pier.Size.w / 2))).toBeLessThan(0.01)
			expect(pierOf(byId.BaseAir)).toBeNil()
		end)

		t.test(
			"부두 사각형은 육지와 바다를 모두 덮는다(시작은 육지, 끝은 바다, 중간에 해안선)",
			function()
				local pier = pierOf(byId.BaseNaval)
				local r = structureRect(pier)
				expect(Kit.Coast.isSea(coast, r.x0, pier.Center.z)).toBe(false)
				expect(isWaterExact(r.x0, pier.Center.z)).toBe(false)
				expect(Kit.Coast.isSea(coast, r.x1, pier.Center.z)).toBe(true)
				local shoreX = Kit.Coast.shoreX(coast, pier.Center.z)
				expect(r.x0).toBeLessThan(shoreX)
				expect(r.x1).toBeGreaterThan(shoreX)
				expect(r.x1 - shoreX).toBeGreaterThanOrEqual(Map.BaseKinds.Naval.Pier.Overshoot - 0.01)
			end
		)

		t.test(
			"부두 길이는 해안 거리를 따른다: 기지를 서쪽으로 400 studs 옮기면 400 늘고, 동쪽으로 100 옮기면 100 준다",
			function()
				local function lengthWith(dx)
					local cfg = variant(function(c)
						c.Bases[5].X = Map.Bases[5].X + dx / Map.Size
					end)
					return pierOf(BaseLayout.build(ctxFor(cfg))[5]).Size.w
				end
				local base = pierOf(byId.BaseNaval).Size.w
				expect(math.abs(lengthWith(-400) - (base + 400))).toBeLessThan(0.05)
				expect(math.abs(lengthWith(100) - (base - 100))).toBeLessThan(0.05)
			end
		)

		t.test(
			"함선 소환 지점은 부두 끝 앞 바다 위(항행 가능)이고 개수는 ShipSpawnOffsets 와 같다",
			function()
				local base = byId.BaseNaval
				local pier = pierOf(base)
				local pierEnd = structureRect(pier).x1
				expect(#base.ShipSpawns).toBe(#Map.BaseKinds.Naval.ShipSpawnOffsets)
				for n, s in base.ShipSpawns do
					expect(Kit.Coast.isSea(coast, s.Center.x, s.Center.z)).toBe(true)
					expect(Kit.NavMask.isNavigableIn(water, s.Center.x, s.Center.z)).toBe(true)
					expect(s.Center.x).toBeGreaterThan(pierEnd)
					expect(s.Center.z).toBe(base.Center.z + Map.BaseKinds.Naval.ShipSpawnOffsets[n].Z)
				end
				for _, b in bases do
					if b.Kind ~= "Naval" then
						expect(b.ShipSpawns).toEqual({})
					end
				end
			end
		)

		t.test(
			"부두 방향에 해안이 없으면(기지 Yaw 가 서쪽을 향함) 설정 오류로 중단한다",
			function()
				local cfg = variant(function(c)
					-- 서쪽으로 광선을 쏘면 만(내해)·바다가 없는 곳: 육지 한가운데 (0.30, 0.70)
					c.Bases[5].X = 0.3
					c.Bases[5].Z = 0.7
					c.Bases[5].Yaw = 180
				end)
				expect(function()
					BaseLayout.build(ctxFor(cfg))
				end).toThrow("해안")
			end
		)

		t.test("기지 중심이 바다면 중단한다(자동으로 옮기지 않는다)", function()
			local cfg = variant(function(c)
				c.Bases[5].X = 0.9 -- 동쪽 바다(섬 둘레 밖)
				c.Bases[5].Z = 0.8
			end)
			expect(function()
				BaseLayout.build(ctxFor(cfg))
			end).toThrow("바다")
		end)

		t.test(
			"Pier.StartX 가 해안 거리 이상이면(부두가 육지에서 시작하지 않음) 중단한다",
			function()
				local cfg = variant(function(c)
					c.BaseKinds.Naval.Pier.StartX = 400
				end)
				expect(function()
					BaseLayout.build(ctxFor(cfg))
				end).toThrow("StartX")
			end
		)
	end)

	t.describe("설정 오류·결정성", function()
		t.test("알 수 없는 기지 종류·GateSide 는 중단한다", function()
			local badKind = variant(function(c)
				c.Bases[1].Kind = "Space"
			end)
			expect(function()
				BaseLayout.build(ctxFor(badKind))
			end).toThrow("Space")
			local badGate = variant(function(c)
				c.Bases[1].GateSide = "Q"
			end)
			expect(function()
				BaseLayout.build(ctxFor(badGate))
			end).toThrow("GateSide")
		end)

		t.test("난수를 쓰지 않아 시드와 무관하고, 같은 입력 → 같은 결과", function()
			expect(BaseLayout.build(ctx)).toEqual(bases)
			local other = BaseLayout.build(ctxFor(variant(function(c)
				c.Seed = Map.Seed + 1
			end)))
			expect(other).toEqual(bases)
		end)
	end)
end
