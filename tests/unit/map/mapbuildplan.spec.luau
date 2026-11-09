--!nonstrict
-- 3b단계 build-logic: MapBuildPlan(계획 → 파트 레코드). 계약: docs/stages/stage-3b.md §3.2, 결정 D-072.
-- 사양: "3D 모델 디자인은 전부 회색 박스/원기둥 플레이스홀더에 이름표를 단다(건물·도로·나무는 수가 많아 끈다)" / "도로가 도시·마을·기지를 잇는다".
-- ① 손으로 만든 작은 계획으로 규칙의 정확한 값을, ② 기본 설정 전체 계획으로 불변식(개수·유일성·높이·폴더)을 검사한다.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapBuildPlan = t.load("shared/Logic/MapBuildPlan")
	local MapPlan = t.load("shared/Logic/MapPlan")
	local PlanHash = t.load("shared/Logic/PlanHash")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Kinds = t.load("shared/Data/MapKinds")
	local Assets = t.load("shared/Assets/Map")
	local Names = t.load("shared/Names")
	local expect = t.expect

	local DEPS = { Kinds = Kinds, Assets = Assets, Names = Names }
	local PARTS = MapBuild.Parts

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

	-- 기본 설정 전체 계획은 다른 plan 스펙과 한 번만 만들어 공유한다(Plan, Seconds, Marks, FinishedAt)
	-- selene: allow(global_usage)
	local function getFull()
		local store = _G.__ProjectKaijuMapPlanSpecCache
		if store == nil then
			store = {}
			_G.__ProjectKaijuMapPlanSpecCache = store
		end
		if store.full == nil then
			local startedAt = os.clock()
			local marks = {}
			local plan = MapPlan.build(TestConfig.default(), {
				Kit = Kit,
				Progress = function(phase)
					table.insert(marks, { Phase = phase, At = os.clock() })
				end,
			})
			local finishedAt = os.clock()
			store.full = { Plan = plan, Seconds = finishedAt - startedAt, Marks = marks, FinishedAt = finishedAt }
		end
		return store.full.Plan
	end

	-- 손으로 만든 작은 계획(지면 20, 수면 16, 한 변 1000)
	local function miniPlan()
		return {
			Hash = "TESTHASH",
			Size = 1000,
			GroundY = 20,
			WaterY = 16,
			Buildings = {
				{
					Id = "CD1-0001",
					Kind = "CityMid",
					Center = { x = 100, z = -50 },
					Yaw = 90,
					Size = { w = 40, d = 30 },
					Height = 90,
					Zone = "CD1",
				},
				{
					Id = "T01-H01",
					Kind = "House",
					Center = { x = -200, z = 70 },
					Yaw = 0,
					Size = { w = 13, d = 13 },
					Height = 15,
					Zone = "T01",
				},
			},
			Roads = {
				Segments = {
					{ Id = "RA00001", Kind = "Arterial", A = { x = 0, z = 0 }, B = { x = 0, z = -100 }, Width = 20 },
					{ Id = "RA00002", Kind = "Arterial", A = { x = 0, z = 0 }, B = { x = 100, z = 0 }, Width = 20 },
					{
						Id = "CS:CD1-0001",
						Kind = "CityStreet",
						A = { x = 10, z = 10 },
						B = { x = 10, z = 60 },
						Width = 12,
					},
					{ Id = "TS:T01", Kind = "TownStreet", A = { x = -300, z = 0 }, B = { x = -250, z = 0 }, Width = 8 },
				},
				Bridges = {
					{
						Id = "BR001",
						A = { x = 0, z = -100 },
						B = { x = 0, z = -200 },
						Width = 20,
						Length = 100,
						RiverId = "R1",
						EdgeId = "RE001",
					},
				},
			},
			Trees = { { x = -400, z = 0, h = 20, d = 4 }, { x = 499, z = 499, h = 12, d = 3 } },
			Bases = {
				{
					Id = "B01",
					Structures = {
						{
							Id = "B01/Hq",
							Kind = "Hq",
							Center = { x = 300, z = 300 },
							Yaw = 180,
							Size = { w = 40, d = 40, h = 16 },
							MaxHp = 1,
						},
					},
					SpawnPads = {
						{
							Id = "B01/SP01",
							Kind = "Soldier",
							Center = { x = 310, z = 310 },
							Yaw = 90,
							Size = { w = 20, d = 20 },
						},
					},
					SummonPads = {
						{
							Id = "B01/SM01",
							Kind = "Air",
							Center = { x = 340, z = 310 },
							Yaw = 0,
							Size = { w = 40, d = 40 },
						},
					},
					ShipSpawns = { { Id = "B01/SH01", Center = { x = 600, z = 300 }, Yaw = 270 } },
					AntiAirSlots = { { Id = "B01/AA01", Center = { x = 280, z = 280 }, Yaw = 0 } },
				},
			},
		}
	end

	local function build(plan, cfg, deps, step)
		return MapBuildPlan.build(cfg or MapBuild, plan or miniPlan(), deps or DEPS, step)
	end

	local function byId(result)
		local map = {}
		for _, record in result.Records do
			map[record.Id] = record
		end
		return map
	end

	-- 도로 선분(또는 Length 를 준 다리)이 MaxPartLength 때문에 몇 조각이 되는가(구현과 같은 식 — 늘린 길이 / 상한 올림)
	local function pieceCount(item, fixedLength)
		local total = fixedLength
		if total == nil then
			local length = math.sqrt((item.B.x - item.A.x) ^ 2 + (item.B.z - item.A.z) ^ 2)
			total = length + item.Width * PARTS.RoadEndExtend * 2
		end
		return math.max(1, math.ceil(total / PARTS.MaxPartLength))
	end

	-- 한 개체의 레코드(조각이 하나면 Id 그대로, 여럿이면 "<Id>#1" ~ "<Id>#n"; 진행 방향 순)
	local function piecesOf(rec, id, count)
		if count == 1 then
			return { rec[id] }
		end
		local list = {}
		for n = 1, count do
			table.insert(list, rec[string.format("%s#%d", id, n)])
		end
		return list
	end

	t.describe("작은 계획: 정확한 값", function()
		local result = build()
		local rec = byId(result)

		t.test(
			"레코드 수 = 계획 개체 수(건물 2 + 선분 4 + 다리 1 + 나무 2 + 구조물 1 + 패드·방공·표식 4)",
			function()
				expect(#result.Records).toBe(14)
				expect(result.Stats.Parts).toBe(14)
				expect(result.PlanHash).toBe("TESTHASH")
			end
		)

		t.test("건물 중심 y = GroundY + 높이 / 2, 크기 (w, 높이, d), Yaw·위치 그대로", function()
			local b = rec["CD1-0001"]
			expect(b.Pos).toEqual({ x = 100, y = 20 + 45, z = -50 })
			expect(b.Size).toEqual({ x = 40, y = 90, z = 30 })
			expect(b.Yaw).toBe(90)
			expect(b.Asset).toBe(Kinds.BuildingKinds.CityMid.Asset)
			expect(rec["T01-H01"].Pos.y).toBe(20 + 7.5)
		end)

		t.test(
			"건물·집: 폴더 Buildings/<구역·마을>, 이름 = 계획 Id, 속성 BuildingId, 태그 MapBuilding, 이름표 없음",
			function()
				local b = rec["CD1-0001"]
				expect(b.Folder).toBe("Buildings/CD1")
				expect(rec["T01-H01"].Folder).toBe("Buildings/T01")
				expect(b.Name).toBe("CD1-0001")
				expect(b.Attrs).toEqual({ [Names.Attr.BuildingId] = "CD1-0001" })
				expect(b.Tags).toEqual({ Names.Tag.MapBuilding })
				expect(b.Label).toBeNil()
				expect(b.CanCollide).toBe(true)
				expect(b.CastShadow).toBe(PARTS.CastShadowBuildings)
			end
		)

		t.test("도로 윗면 = GroundY + RoadTopOffset (중심 y = 윗면 - 두께 / 2)", function()
			local thickness = Assets.MapRoad_Segment.Size[2]
			for _, id in { "RA00001", "RA00002", "CS:CD1-0001", "TS:T01" } do
				local r = rec[id]
				expect(r.Size.y).toBe(thickness)
				expect(r.Pos.y + r.Size.y / 2).toBeNear(20 + PARTS.RoadTopOffset, 1e-9)
			end
		end)

		t.test("도로 선분: 길이에 폭 × RoadEndExtend × 2 를 더하고 중점·진행 방향 Yaw", function()
			local north = rec["RA00001"] -- (0,0) → (0,-100): 북쪽, Yaw 0
			expect(north.Pos.x).toBe(0)
			expect(north.Pos.z).toBe(-50)
			expect(north.Size.x).toBe(20)
			expect(north.Size.z).toBeNear(100 + 20 * PARTS.RoadEndExtend * 2, 1e-9)
			expect(north.Yaw).toBe(0)
			local east = rec["RA00002"] -- (0,0) → (100,0): 동쪽, Yaw 270
			expect(east.Pos.x).toBe(50)
			expect(east.Yaw).toBe(270)
			expect(rec["CS:CD1-0001"].Yaw).toBe(180) -- (10,10) → (10,60): 남쪽
			expect(rec["TS:T01"].Yaw).toBe(270)
			expect(rec["CS:CD1-0001"].Size.z).toBeNear(50 + 12 * PARTS.RoadEndExtend * 2, 1e-9)
		end)

		t.test(
			"도로 폴더는 종류별(Roads/Arterial·CityStreet·TownStreet), 속성·태그 없음, 그림자 설정을 따른다",
			function()
				expect(rec["RA00001"].Folder).toBe("Roads/Arterial")
				expect(rec["CS:CD1-0001"].Folder).toBe("Roads/CityStreet")
				expect(rec["TS:T01"].Folder).toBe("Roads/TownStreet")
				for _, id in { "RA00001", "CS:CD1-0001", "BR001" } do
					expect(rec[id].Attrs).toBeNil()
					expect(rec[id].Tags).toBeNil()
					expect(rec[id].Label).toBeNil()
					expect(rec[id].CastShadow).toBe(PARTS.CastShadowRoads)
				end
			end
		)

		t.test(
			"다리: 윗면 = GroundY + BridgeTopOffset(도로보다 높다), 길이는 늘리지 않는다, 폴더 Roads/Bridges",
			function()
				local bridge = rec["BR001"]
				expect(bridge.Folder).toBe("Roads/Bridges")
				expect(bridge.Pos.y + bridge.Size.y / 2).toBeNear(20 + PARTS.BridgeTopOffset, 1e-9)
				expect(bridge.Size.z).toBe(100)
				expect(bridge.Size.x).toBe(20)
				expect(bridge.Pos.z).toBe(-150)
				expect(bridge.Yaw).toBe(0)
				expect(bridge.Pos.y + bridge.Size.y / 2).toBeGreaterThan(
					rec["RA00001"].Pos.y + rec["RA00001"].Size.y / 2
				)
			end
		)

		t.test(
			"나무: 중심 y = GroundY + 높이 / 2, 크기 (지름, 높이, 지름), 이름 Tree%05d, 위치 격자 폴더",
			function()
				local a, b = rec["Tree00001"], rec["Tree00002"]
				expect(a.Pos).toEqual({ x = -400, y = 30, z = 0 })
				expect(a.Size).toEqual({ x = 4, y = 20, z = 4 })
				expect(a.Name).toBe("Tree00001")
				expect(a.Asset).toBe(Kinds.TreeAsset)
				expect(a.Folder).toBe("Trees/G0_1") -- 열 floor((-400 + 500) / 500) = 0, 행 floor(500 / 500) = 1
				expect(b.Folder).toBe("Trees/G1_1") -- 499 + 500 = 999 → 1
				expect(b.Pos.y).toBe(26)
				expect(a.Label).toBeNil()
				expect(a.CastShadow).toBe(PARTS.CastShadowTrees)
			end
		)

		t.test(
			"기지 구조물: 폴더 Bases/<BaseId>, 이름은 접두를 뗀 이름, 속성 BaseId·StructureId, 태그, 이름표 = 구조물 Id",
			function()
				local hq = rec["B01/Hq"]
				expect(hq.Folder).toBe("Bases/B01")
				expect(hq.Name).toBe("Hq")
				expect(hq.Pos).toEqual({ x = 300, y = 20 + 8, z = 300 })
				expect(hq.Size).toEqual({ x = 40, y = 16, z = 40 })
				expect(hq.Yaw).toBe(180)
				expect(hq.Attrs).toEqual({ [Names.Attr.BaseId] = "B01", [Names.Attr.StructureId] = "B01/Hq" })
				expect(hq.Tags).toEqual({ Names.Tag.BaseStructure })
				expect(hq.Label).toBe("B01/Hq")
				expect(hq.CanCollide).toBe(true)
				expect(hq.CastShadow).toBe(true)
			end
		)

		t.test(
			"패드: 크기 = 패드 (가로, 세로) × 에셋 높이, 중심 y = GroundY + 높이 / 2, 속성 BaseId·PadId, 태그 BasePad, 이름표 = 패드 Id",
			function()
				local soldier, summon = rec["B01/SP01"], rec["B01/SM01"]
				expect(soldier.Name).toBe("SP01")
				expect(soldier.Size).toEqual({ x = 20, y = Assets.MapPad_Soldier.Size[2], z = 20 })
				expect(soldier.Pos.y).toBe(20 + Assets.MapPad_Soldier.Size[2] / 2)
				expect(summon.Size.x).toBe(40)
				expect(summon.Asset).toBe(Kinds.PadKinds.Air.Asset)
				expect(soldier.Attrs).toEqual({ [Names.Attr.BaseId] = "B01", [Names.Attr.PadId] = "B01/SP01" })
				expect(soldier.Tags).toEqual({ Names.Tag.BasePad })
				expect(soldier.Label).toBe("B01/SP01")
				expect(soldier.CanCollide).toBe(PARTS.CollidePads)
			end
		)

		t.test(
			"방공 자리: 에셋 크기, 지면 위 / 함선 표식: 수면 + ShipMarkerRaise 위, 충돌 = CollideShipMarkers",
			function()
				local aa, ship = rec["B01/AA01"], rec["B01/SH01"]
				expect(aa.Size).toEqual({ x = 8, y = 2, z = 8 })
				expect(aa.Pos.y).toBe(21)
				expect(aa.Asset).toBe(Kinds.PadKinds.AntiAir.Asset)
				expect(aa.CanCollide).toBe(PARTS.CollidePads)
				local shipHeight = Assets.MapPad_Ship.Size[2]
				expect(ship.Asset).toBe(Kinds.PadKinds.Ship.Asset)
				expect(ship.Pos.y).toBeNear(16 + PARTS.ShipMarkerRaise + shipHeight / 2, 1e-9)
				expect(ship.Pos.y - shipHeight / 2).toBeNear(16 + PARTS.ShipMarkerRaise, 1e-9) -- 밑면
				expect(ship.CanCollide).toBe(PARTS.CollideShipMarkers)
				expect(ship.Tags).toEqual({ Names.Tag.BasePad })
				expect(ship.Attrs[Names.Attr.PadId]).toBe("B01/SH01")
			end
		)
	end)

	t.describe("설정을 따른다(코드에 값을 박지 않는다)", function()
		t.test("Parts 오프셋·충돌·그림자 값을 바꾸면 결과가 바뀐다", function()
			local cfg = deepCopy(MapBuild)
			cfg.Parts.RoadTopOffset = 1.5
			cfg.Parts.BridgeTopOffset = 2.5
			cfg.Parts.RoadEndExtend = 0
			cfg.Parts.ShipMarkerRaise = 1
			cfg.Parts.CollidePads = false
			cfg.Parts.CollideShipMarkers = true
			cfg.Parts.CastShadowRoads = true
			cfg.Parts.CastShadowBuildings = false
			cfg.Parts.CastShadowTrees = false
			cfg.Parts.TreeGroupSize = 250
			local rec = byId(build(nil, cfg))
			expect(rec["RA00001"].Pos.y + rec["RA00001"].Size.y / 2).toBeNear(21.5, 1e-9)
			expect(rec["BR001"].Pos.y + rec["BR001"].Size.y / 2).toBeNear(22.5, 1e-9)
			expect(rec["RA00001"].Size.z).toBe(100)
			expect(rec["B01/SH01"].Pos.y - Assets.MapPad_Ship.Size[2] / 2).toBeNear(17, 1e-9)
			expect(rec["B01/SH01"].CanCollide).toBe(true)
			expect(rec["B01/SP01"].CanCollide).toBe(false)
			expect(rec["B01/AA01"].CanCollide).toBe(false)
			expect(rec["RA00001"].CastShadow).toBe(true)
			expect(rec["CD1-0001"].CastShadow).toBe(false)
			expect(rec["Tree00001"].CastShadow).toBe(false)
			expect(rec["Tree00001"].Folder).toBe("Trees/G0_2") -- (-400 + 500) / 250 = 0.4 → 0, 500 / 250 = 2
		end)
	end)

	t.describe("긴 도로·다리는 MaxPartLength 이하 조각으로 나뉜다(Part.Size 2048 한계)", function()
		local MAX = PARTS.MaxPartLength
		local function longPlan()
			local plan = miniPlan()
			-- 동쪽으로 5000: (-2500, 100) → (2500, 100), 폭 20 → 늘린 길이 5000 + 20 = 5020
			table.insert(
				plan.Roads.Segments,
				{ Id = "LONG", Kind = "Arterial", A = { x = -2500, z = 100 }, B = { x = 2500, z = 100 }, Width = 20 }
			)
			-- 남쪽으로 4500 짜리 다리
			table.insert(plan.Roads.Bridges, {
				Id = "BRLONG",
				A = { x = 50, z = 0 },
				B = { x = 50, z = 4500 },
				Width = 20,
				Length = 4500,
				RiverId = "R1",
				EdgeId = "RE002",
			})
			return plan
		end
		local result = build(longPlan())
		local rec = byId(result)

		t.test("선분: 조각 수 = ceil(늘린 길이 / MaxPartLength), Id·이름 <Id>#n, 한 폴더", function()
			local count = math.ceil(5020 / MAX)
			expect(count).toBeGreaterThan(1)
			expect(rec["LONG"]).toBeNil()
			for n = 1, count do
				local r = rec["LONG#" .. n]
				expect(r ~= nil).toBe(true)
				expect(r.Name).toBe("LONG#" .. n)
				expect(r.Folder).toBe("Roads/Arterial")
				expect(r.Yaw).toBe(270)
				expect(r.Size.x).toBe(20)
				expect(r.Size.z).toBeNear(5020 / count, 1e-9)
				expect(r.Size.z <= MAX).toBe(true)
			end
			expect(rec["LONG#" .. (count + 1)]).toBeNil()
			expect(result.Stats.ByGroup.Roads).toBe(4 + count)
		end)

		t.test("선분: 조각이 끊김 없이 이어 붙고 양 끝 연장은 맨 끝 조각에만 있다", function()
			local count = math.ceil(5020 / MAX)
			local first, last = rec["LONG#1"], rec["LONG#" .. count]
			local pieceLength = 5020 / count
			-- 첫 조각의 시작 = A.x - 연장(10), 마지막 조각의 끝 = B.x + 연장(10)
			expect(first.Pos.x - first.Size.z / 2).toBeNear(-2500 - 10, 1e-6)
			expect(last.Pos.x + last.Size.z / 2).toBeNear(2500 + 10, 1e-6)
			for n = 2, count do
				local previous, current = rec["LONG#" .. (n - 1)], rec["LONG#" .. n]
				expect(current.Pos.x - current.Size.z / 2).toBeNear(previous.Pos.x + previous.Size.z / 2, 1e-6)
				expect(current.Pos.y).toBe(previous.Pos.y)
				expect(current.Pos.z).toBeNear(100, 1e-9)
			end
			expect(first.Size.z).toBeNear(pieceLength, 1e-9)
		end)

		t.test(
			"다리: 같은 식으로 나뉘고 길이 합 = Length(연장 없음), 윗면·폴더는 그대로",
			function()
				local count = math.ceil(4500 / MAX)
				expect(count).toBeGreaterThan(1)
				expect(rec["BRLONG"]).toBeNil()
				local sum = 0
				for n = 1, count do
					local r = rec["BRLONG#" .. n]
					expect(r.Folder).toBe("Roads/Bridges")
					expect(r.Yaw).toBe(180) -- 남쪽
					expect(r.Pos.y + r.Size.y / 2).toBeNear(20 + PARTS.BridgeTopOffset, 1e-9)
					expect(r.Size.z <= MAX).toBe(true)
					sum += r.Size.z
				end
				expect(sum).toBeNear(4500, 1e-6)
				expect(rec["BRLONG#1"].Pos.z - rec["BRLONG#1"].Size.z / 2).toBeNear(0, 1e-6)
				expect(rec["BRLONG#" .. count].Pos.z + rec["BRLONG#" .. count].Size.z / 2).toBeNear(4500, 1e-6)
			end
		)

		t.test("MAX 이하인 선분·다리는 Id 그대로 한 레코드(분할 없음)", function()
			for _, id in { "RA00001", "RA00002", "CS:CD1-0001", "TS:T01", "BR001" } do
				expect(rec[id] ~= nil).toBe(true)
				expect(rec[id .. "#1"]).toBeNil()
			end
		end)

		t.test("모든 레코드의 Size 축이 MaxPartLength 이하다", function()
			for _, r in result.Records do
				expect(r.Size.x <= MAX and r.Size.y <= MAX and r.Size.z <= MAX).toBe(true)
			end
		end)

		t.test("MaxPartLength 를 바꾸면 분할이 따라 바뀐다(코드에 값을 박지 않는다)", function()
			local cfg = deepCopy(MapBuild)
			cfg.Parts.MaxPartLength = 50 -- RA00001: 늘린 길이 120 → 3 조각
			local small = byId(build(nil, cfg))
			expect(small["RA00001"]).toBeNil()
			for n = 1, 3 do
				expect(small["RA00001#" .. n].Size.z).toBeNear(40, 1e-9)
			end
			expect(small["RA00001#2"].Pos.z).toBeNear(-50, 1e-9) -- 가운데 조각 중심 = 선분 중점
			expect(small["RA00001#1"].Pos.z).toBeNear(-50 + 40, 1e-9) -- 북쪽(-Z)으로 가므로 시작 조각은 +Z 쪽
		end)

		t.test("분할해도 입력 계획의 순서가 달라도 결과가 같다(결정적)", function()
			local a, b = longPlan(), longPlan()
			b.Roads.Segments = {
				b.Roads.Segments[5],
				b.Roads.Segments[1],
				b.Roads.Segments[3],
				b.Roads.Segments[2],
				b.Roads.Segments[4],
			}
			expect(PlanHash.of(build(a))).toBe(PlanHash.of(build(b)))
		end)
	end)

	t.describe("이름표는 ShowLabel 켜진 에셋만", function()
		t.test("ShowLabel = false 인 에셋(구조물·패드)은 Label 이 없고, 켜진 것은 있다", function()
			local assets = deepCopy(Assets)
			assets.MapBase_Hq.ShowLabel = false
			assets.MapPad_Soldier.ShowLabel = false
			assets.MapPad_Ship.ShowLabel = true
			local rec = byId(build(nil, nil, { Kinds = Kinds, Assets = assets, Names = Names }))
			expect(rec["B01/Hq"].Label).toBeNil()
			expect(rec["B01/SP01"].Label).toBeNil()
			expect(rec["B01/SM01"].Label).toBe("B01/SM01")
			expect(rec["B01/SH01"].Label).toBe("B01/SH01")
			expect(rec["B01/AA01"].Label).toBe("B01/AA01")
		end)

		t.test("ShowLabel 을 생략한 에셋은 켜진 것으로 본다(기본값 true)", function()
			local assets = deepCopy(Assets)
			assets.MapBase_Hq.ShowLabel = nil
			expect(byId(build(nil, nil, { Kinds = Kinds, Assets = assets, Names = Names }))["B01/Hq"].Label).toBe(
				"B01/Hq"
			)
		end)
	end)

	t.describe("폴더와 순서", function()
		local result = build()

		t.test(
			"폴더: 루트 4개는 항상, 부모가 먼저, 같은 부모 안에서 이름 오름차순(깊이 우선)",
			function()
				expect(result.Folders).toEqual({
					"Bases",
					"Bases/B01",
					"Buildings",
					"Buildings/CD1",
					"Buildings/T01",
					"Roads",
					"Roads/Arterial",
					"Roads/Bridges",
					"Roads/CityStreet",
					"Roads/TownStreet",
					"Trees",
					"Trees/G0_1",
					"Trees/G1_1",
				})
				expect(result.Stats.Folders).toBe(13)
			end
		)

		t.test("레코드: 폴더 순서 → 폴더 안에서 Id 오름차순", function()
			local folderIndex = {}
			for i, folder in result.Folders do
				folderIndex[folder] = i
			end
			for i = 2, #result.Records do
				local a, b = result.Records[i - 1], result.Records[i]
				if a.Folder == b.Folder then
					expect(a.Id < b.Id).toBe(true)
				else
					expect(folderIndex[a.Folder] < folderIndex[b.Folder]).toBe(true)
				end
			end
		end)

		t.test("빈 계획이어도 루트 폴더 4개만 있고 레코드는 없다", function()
			local empty = build({
				Hash = "E",
				Size = 1000,
				GroundY = 20,
				WaterY = 16,
				Buildings = {},
				Roads = { Segments = {}, Bridges = {} },
				Trees = {},
				Bases = {},
			})
			expect(empty.Folders).toEqual({ "Bases", "Buildings", "Roads", "Trees" })
			expect(#empty.Records).toBe(0)
			expect(empty.Stats.MaxPerFolder).toBe(0)
		end)

		t.test("입력 계획의 순서가 달라도(건물 목록 뒤집기) 결과는 같다", function()
			local plan = miniPlan()
			local reversed = miniPlan()
			reversed.Buildings = { plan.Buildings[2], plan.Buildings[1] }
			reversed.Roads.Segments =
				{ plan.Roads.Segments[4], plan.Roads.Segments[3], plan.Roads.Segments[2], plan.Roads.Segments[1] }
			expect(PlanHash.of(build(reversed))).toBe(PlanHash.of(build(plan)))
		end)

		t.test("입력 계획을 고치지 않는다", function()
			local plan = miniPlan()
			local before = PlanHash.of(plan)
			build(plan)
			expect(PlanHash.of(plan)).toBe(before)
		end)

		t.test("step 은 레코드마다 한 번 불린다(시간 분할 연결)", function()
			local calls = 0
			build(nil, nil, nil, function()
				calls += 1
			end)
			expect(calls).toBe(14)
		end)
	end)

	t.describe("계획 불변식 위반은 error", function()
		t.test("에셋 ID 가 Assets 에 없으면 error(종류·Id 가 메시지에)", function()
			local assets = deepCopy(Assets)
			assets.MapBuilding_CityMid = nil
			expect(function()
				build(nil, nil, { Kinds = Kinds, Assets = assets, Names = Names })
			end).toThrow("CD1-0001")
			local assets2 = deepCopy(Assets)
			assets2.MapPad_Ship = nil
			expect(function()
				build(nil, nil, { Kinds = Kinds, Assets = assets2, Names = Names })
			end).toThrow("B01/SH01")
		end)

		t.test("모르는 건물·도로 종류면 error", function()
			local plan = miniPlan()
			plan.Buildings[1].Kind = "Castle"
			expect(function()
				build(plan)
			end).toThrow("Castle")
			local plan2 = miniPlan()
			plan2.Roads.Segments[1].Kind = "Highway"
			expect(function()
				build(plan2)
			end).toThrow("Highway")
		end)

		t.test("길이 0 인 도로 선분·다리는 error", function()
			local plan = miniPlan()
			plan.Roads.Segments[1].B = { x = 0, z = 0 }
			expect(function()
				build(plan)
			end).toThrow("RA00001")
			local plan2 = miniPlan()
			plan2.Roads.Bridges[1].Length = 0
			expect(function()
				build(plan2)
			end).toThrow("BR001")
		end)

		t.test("같은 Id 가 두 번 나오면 error", function()
			local plan = miniPlan()
			plan.Buildings[2].Id = plan.Buildings[1].Id
			expect(function()
				build(plan)
			end).toThrow("중복")
		end)

		t.test(
			"같은 폴더 안에서 이름이 겹치면 error(접두를 뗀 이름이 같은 기지 구조물)",
			function()
				local plan = miniPlan()
				local twin = deepCopy(plan.Bases[1].Structures[1])
				twin.Id = "Hq" -- 접두가 없어서 이름이 그대로 "Hq" → "B01/Hq" 의 이름과 같다
				table.insert(plan.Bases[1].Structures, twin)
				expect(function()
					build(plan)
				end).toThrow("이름")
			end
		)
	end)

	t.describe("기본 설정 전체 계획", function()
		local plan = getFull()
		local result = MapBuildPlan.build(MapBuild, plan, DEPS)

		t.test(
			"레코드 수 = Plan 개체 수(건물 + 도로 선분 + 다리 + 나무 + 구조물 + 패드·방공·표식)",
			function()
				local want = #plan.Buildings + #plan.Roads.Bridges + #plan.Trees
				for _, seg in plan.Roads.Segments do
					want += pieceCount(seg, nil) -- 긴 선분은 조각으로 나뉜다
				end
				for _, base in plan.Bases do
					want += #base.Structures + #base.SpawnPads + #base.SummonPads + #base.AntiAirSlots + #base.ShipSpawns
				end
				expect(#result.Records).toBe(want)
				expect(result.PlanHash).toBe(plan.Hash)
			end
		)

		t.test("Id 는 계획 전체에서 유일하고 이름은 폴더 안에서 유일하다", function()
			local ids, names = {}, {}
			for _, r in result.Records do
				expect(ids[r.Id]).toBeNil()
				ids[r.Id] = true
				local key = r.Folder .. "\0" .. r.Name
				expect(names[key]).toBeNil()
				names[key] = true
			end
		end)

		t.test(
			"위치는 맵 안이고 파트 밑면은 지면 위다(도로·다리·함선 표식 제외 — 밑면 = 지면 또는 그 위)",
			function()
				local half = plan.Size / 2
				for _, r in result.Records do
					expect(math.abs(r.Pos.x) <= half and math.abs(r.Pos.z) <= half).toBe(true)
					local bottom = r.Pos.y - r.Size.y / 2
					if string.sub(r.Folder, 1, 5) ~= "Roads" and r.Asset ~= "MapPad_Ship" then
						expect(math.abs(bottom - plan.GroundY) < 1e-6).toBe(true)
					else
						expect(bottom >= plan.WaterY).toBe(true)
					end
				end
			end
		)

		t.test(
			"건물·집: 계획과 같은 위치·크기·Yaw, 중심 y = GroundY + 높이 / 2, 속성·태그",
			function()
				local rec = byId(result)
				for _, b in plan.Buildings do
					local r = rec[b.Id]
					expect(r.Pos.x).toBe(b.Center.x)
					expect(r.Pos.z).toBe(b.Center.z)
					expect(r.Pos.y).toBe(plan.GroundY + b.Height / 2)
					expect(r.Size.y).toBe(b.Height)
					expect(r.Size.x).toBe(b.Size.w)
					expect(r.Size.z).toBe(b.Size.d)
					expect(r.Yaw).toBe(b.Yaw)
					expect(r.Folder).toBe("Buildings/" .. b.Zone)
					expect(r.Attrs[Names.Attr.BuildingId]).toBe(b.Id)
					expect(r.Tags[1]).toBe(Names.Tag.MapBuilding)
					expect(r.Label).toBeNil()
				end
			end
		)

		t.test(
			"도로·다리: 윗면 규칙과 끝 연장(선분만), 긴 선분은 조각 길이 합 = 늘린 길이",
			function()
				local rec = byId(result)
				for _, seg in plan.Roads.Segments do
					local length = math.sqrt((seg.B.x - seg.A.x) ^ 2 + (seg.B.z - seg.A.z) ^ 2)
					local sum = 0
					for _, r in piecesOf(rec, seg.Id, pieceCount(seg, nil)) do
						expect(math.abs(r.Pos.y + r.Size.y / 2 - (plan.GroundY + PARTS.RoadTopOffset)) < 1e-9).toBe(
							true
						)
						expect(r.Yaw >= 0 and r.Yaw < 360).toBe(true)
						sum += r.Size.z
					end
					expect(math.abs(sum - (length + seg.Width * PARTS.RoadEndExtend * 2)) < 1e-6).toBe(true)
				end
				for _, bridge in plan.Roads.Bridges do
					local sum = 0
					for _, r in piecesOf(rec, bridge.Id, pieceCount(bridge, bridge.Length)) do
						expect(math.abs(r.Pos.y + r.Size.y / 2 - (plan.GroundY + PARTS.BridgeTopOffset)) < 1e-9).toBe(
							true
						)
						expect(r.Folder).toBe("Roads/Bridges")
						sum += r.Size.z
					end
					expect(math.abs(sum - bridge.Length) < 1e-6).toBe(true)
				end
			end
		)

		t.test("모든 레코드의 Size 축이 MaxPartLength(= Part.Size 한계 2048 이하) 이하다", function()
			expect(PARTS.MaxPartLength).toBeLessThanOrEqual(2048)
			for _, r in result.Records do
				for _, axis in { r.Size.x, r.Size.y, r.Size.z } do
					expect(axis <= PARTS.MaxPartLength).toBe(true)
				end
			end
		end)

		t.test(
			"분할된 도로 조각은 끊김 없이 이어지고 같은 Yaw·폭이다(양 끝 = 선분 끝 + 연장)",
			function()
				local rec = byId(result)
				local checked = 0
				for _, seg in plan.Roads.Segments do
					local count = pieceCount(seg, nil)
					if count > 1 then
						checked += 1
						local dx, dz = seg.B.x - seg.A.x, seg.B.z - seg.A.z
						local length = math.sqrt(dx * dx + dz * dz)
						local ux, uz = dx / length, dz / length
						local extend = seg.Width * PARTS.RoadEndExtend
						local pieces = piecesOf(rec, seg.Id, count)
						-- 진행 방향 좌표 s(A 가 0)로 본 조각의 구간 [lo, hi]
						local previousHi = -extend
						for _, r in pieces do
							expect(r.Yaw).toBe(pieces[1].Yaw)
							expect(r.Size.x).toBe(seg.Width)
							local s = (r.Pos.x - seg.A.x) * ux + (r.Pos.z - seg.A.z) * uz
							expect(math.abs(s - r.Size.z / 2 - previousHi) < 1e-6).toBe(true) -- 이전 조각 끝에 딱 붙는다
							previousHi = s + r.Size.z / 2
						end
						expect(math.abs(previousHi - (length + extend)) < 1e-6).toBe(true)
					end
				end
				expect(checked > 0).toBe(true) -- 기본 계획에는 긴 도로가 있다
			end
		)

		t.test(
			"나무: 세워져 있고(밑면 = 지면) 이름은 Plan.Trees 순서 번호, 폴더는 위치 격자와 일치",
			function()
				local rec = byId(result)
				local group = PARTS.TreeGroupSize
				for i, tree in plan.Trees do
					local r = rec[string.format("Tree%05d", i)]
					expect(r.Pos.y).toBe(plan.GroundY + tree.h / 2)
					expect(r.Size.y).toBe(tree.h)
					expect(r.Size.x).toBe(tree.d)
					local col = math.floor((tree.x + plan.Size / 2) / group)
					local row = math.floor((tree.z + plan.Size / 2) / group)
					expect(r.Folder).toBe(string.format("Trees/G%d_%d", col, row))
				end
			end
		)

		t.test(
			"이름표는 ShowLabel ~= false 인 에셋의 레코드에만 있고, 건물·도로·나무에는 없다",
			function()
				local labeled = 0
				for _, r in result.Records do
					local showLabel = Assets[r.Asset].ShowLabel ~= false
					local isBaseRecord = string.sub(r.Folder, 1, 5) == "Bases"
					expect(r.Label ~= nil).toBe(showLabel and isBaseRecord)
					if r.Label ~= nil then
						labeled += 1
						expect(r.Label).toBe(r.Id)
					end
				end
				expect(labeled).toBeGreaterThan(0)
			end
		)

		t.test("기지 구조물·패드: 폴더 Bases/<BaseId>, 속성에 BaseId, 태그 부여", function()
			local rec = byId(result)
			for _, base in plan.Bases do
				for _, s in base.Structures do
					local r = rec[s.Id]
					expect(r.Folder).toBe("Bases/" .. base.Id)
					expect(r.Attrs[Names.Attr.BaseId]).toBe(base.Id)
					expect(r.Attrs[Names.Attr.StructureId]).toBe(s.Id)
					expect(r.Tags[1]).toBe(Names.Tag.BaseStructure)
					expect(r.Pos.y).toBe(plan.GroundY + s.Size.h / 2)
				end
				for _, list in { base.SpawnPads, base.SummonPads, base.AntiAirSlots, base.ShipSpawns } do
					for _, pad in list do
						local r = rec[pad.Id]
						expect(r.Folder).toBe("Bases/" .. base.Id)
						expect(r.Attrs[Names.Attr.PadId]).toBe(pad.Id)
						expect(r.Tags[1]).toBe(Names.Tag.BasePad)
					end
				end
			end
		end)

		t.test("같은 계획을 두 번 만들면 결과가 같다(결정적)", function()
			local again = MapBuildPlan.build(MapBuild, plan, DEPS)
			expect(PlanHash.of(again)).toBe(PlanHash.of(result))
		end)

		t.test("build 는 입력 계획을 바꾸지 않는다", function()
			expect(PlanHash.of(plan)).toBe(plan.Hash)
		end)
	end)
end
