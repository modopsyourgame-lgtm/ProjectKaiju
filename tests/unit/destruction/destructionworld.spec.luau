--!nonstrict
-- 9a 시험 지원 DestructionWorld 의 세계와 무관한 부분 스펙: 기본 건물 4채(3a CityLayout.Building 모양·크기·층수·서로 멀리)·건물 레코드 계산(Height·EstParts)·
-- 잔해 페이로드 도우미(계약 §6 모양)·옵션 변환·상수 일치·MapWorld 의 CFrame.fromAxisAngle.
-- 서버·클라이언트 시험이 이 기준값으로 기대값을 계산하므로 가짜 건물이 실제 계획 모양과 따로 맞는지 확인한다.
-- (계약: docs/stages/stage-9a.md §9.1. 세계에 설치되는 부분은 serviceworld_destruction·clientworld_destruction 스펙.)
-- 이 스펙은 DestructionService·BuildingManifest 구현에 기대지 않는다.
return function(t)
	local DestructionWorld = require("../../support/DestructionWorld")
	local MapWorld = require("../../support/MapWorld")
	local expect = t.expect
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

	local Names = t.load("shared/Names")
	local MapCfg = t.load("shared/Config/Map")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local MapKinds = t.load("shared/Data/MapKinds")
	local Config = { Map = MapCfg }

	local BUILDING_KEYS = {
		"Center",
		"EstParts",
		"FloorHeight",
		"Floors",
		"Height",
		"Id",
		"Kind",
		"Size",
		"Yaw",
		"Zone",
	}

	local function keysOf(record)
		local keys = {}
		for key in record do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function distance(a, b)
		return math.sqrt((a.Center.x - b.Center.x) ^ 2 + (a.Center.z - b.Center.z) ^ 2)
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-9)
		expect(vector.Y).toBeNear(y, 1e-9)
		expect(vector.Z).toBeNear(z, 1e-9)
	end

	t.describe("기본 건물 4채: 3a CityLayout.Building 모양", function()
		local buildings = DestructionWorld.defaultBuildings(Config)

		t.test(
			"집 13x15·2층, 중층 40x40·6층, 고층 52x52·20층, 일반 24x24·3층(종류·크기·층수)",
			function()
				local expected = {
					{ DestructionWorld.IDS.House, "House", 13, 15, 2 },
					{ DestructionWorld.IDS.Mid, "CityMid", 40, 40, 6 },
					{ DestructionWorld.IDS.High, "CityHigh", 52, 52, 20 },
					{ DestructionWorld.IDS.Low, "CityLow", 24, 24, 3 },
				}
				expect(#buildings).toBe(#expected)
				for index, row in expected do
					local building = buildings[index]
					expect(building.Id).toBe(row[1])
					expect(building.Kind).toBe(row[2])
					expect(building.Size.w).toBe(row[3])
					expect(building.Size.d).toBe(row[4])
					expect(building.Floors).toBe(row[5])
				end
			end
		)

		t.test("레코드 필드는 CityLayout.Building 과 같고 얼려 있다", function()
			for _, building in buildings do
				expect(keysOf(building)).toEqual(BUILDING_KEYS)
				expect(table.isfrozen(building)).toBe(true)
				expect(table.isfrozen(building.Center)).toBe(true)
				expect(table.isfrozen(building.Size)).toBe(true)
			end
		end)

		t.test(
			"Height = 층수 × 층 높이(도시 건물 = Cities.FloorHeight, 집 = Towns.HouseFloorHeight)",
			function()
				for _, building in buildings do
					expect(building.Height).toBe(building.Floors * building.FloorHeight)
					local expectedFloorHeight = building.Kind == "House" and MapCfg.Towns.HouseFloorHeight
						or MapCfg.Cities.FloorHeight
					expect(building.FloorHeight).toBe(expectedFloorHeight)
				end
			end
		)

		t.test("EstParts = 층수 × (ceil(2(w+d) / PieceWidth) + 1)(3a 예상 파트 수 공식)", function()
			for _, building in buildings do
				local ring = math.ceil(2 * (building.Size.w + building.Size.d) / MapCfg.Budget.PieceWidth)
				expect(building.EstParts).toBe(building.Floors * (ring + 1))
			end
		end)

		t.test(
			"종류는 Data/MapKinds.BuildingKinds 에 있고 Yaw 는 90 의 배수(0 과 90 이 섞인다)",
			function()
				local yaws = {}
				for _, building in buildings do
					expect(MapKinds.BuildingKinds[building.Kind]).never.toBeNil()
					expect(building.Yaw % 90).toBe(0)
					yaws[building.Yaw] = true
				end
				expect(yaws[0]).toBe(true)
				expect(yaws[90]).toBe(true)
			end
		)

		t.test(
			"건물끼리 서로 멀리 떨어져 있고(최소 400) 시험 기지 셋(8단계)과도 멀다(최소 400)",
			function()
				local BaseWorld = require("../../support/BaseWorld")
				for first = 1, #buildings do
					for second = first + 1, #buildings do
						expect(distance(buildings[first], buildings[second])).toBeGreaterThan(400)
					end
					for _, base in BaseWorld.defaultBases() do
						expect(distance(buildings[first], base)).toBeGreaterThan(400)
					end
				end
			end
		)

		t.test("Id 는 서로 다르고 Zone 은 같다(프록시 폴더 하나)", function()
			local ids = {}
			for _, building in buildings do
				expect(ids[building.Id]).toBeNil()
				ids[building.Id] = true
				expect(building.Zone).toBe(buildings[1].Zone)
			end
		end)

		t.test("호출할 때마다 새 목록이다(시험이 바꿔도 다른 세계에 영향이 없다)", function()
			local first = DestructionWorld.defaultBuildings(Config)
			local second = DestructionWorld.defaultBuildings(Config)
			expect(first).never.toBe(second)
			expect(keysOf(first[1])).toEqual(keysOf(second[1]))
		end)
	end)

	t.describe("DestructionWorld.building: 레코드 계산", function()
		t.test("Zone 을 안 주면 기본 구역, 주면 그대로", function()
			local base = { Id = "X", Kind = "CityLow", X = 1, Z = 2, W = 10, D = 20, Floors = 3, FloorHeight = 4 }
			expect(DestructionWorld.building(base, 8).Zone).never.toBeNil()
			local custom = table.clone(base)
			custom.Zone = "Z9"
			expect(DestructionWorld.building(custom, 8).Zone).toBe("Z9")
		end)

		t.test("Yaw 를 안 주면 0, Center = { x, z }, Height = 층수 × 층 높이", function()
			local record = DestructionWorld.building({
				Id = "X",
				Kind = "House",
				X = 5,
				Z = -7,
				W = 10,
				D = 20,
				Floors = 3,
				FloorHeight = 4,
			}, 8)
			expect(record.Yaw).toBe(0)
			expect(record.Center.x).toBe(5)
			expect(record.Center.z).toBe(-7)
			expect(record.Height).toBe(12)
		end)

		t.test(
			"EstParts 경계: 둘레가 PieceWidth 로 딱 나눠지면 올림하지 않고 아니면 올림한다",
			function()
				local exact = DestructionWorld.building(
					{ Id = "A", Kind = "House", X = 0, Z = 0, W = 8, D = 8, Floors = 1, FloorHeight = 1 },
					8
				)
				expect(exact.EstParts).toBe(1 * (math.ceil(32 / 8) + 1)) -- 4 + 1
				local over = DestructionWorld.building(
					{ Id = "B", Kind = "House", X = 0, Z = 0, W = 8.5, D = 8, Floors = 1, FloorHeight = 1 },
					8
				)
				expect(over.EstParts).toBe(1 * (math.ceil(33 / 8) + 1)) -- 5 + 1
			end
		)
	end)

	t.describe("DestructionWorld.payload: Destruction.Debris 페이로드(계약 §6)", function()
		t.test(
			"기본: Seq·Yaw·GroundY·Color{r,g,b}·Dir{x,y,z}·Total·Pieces(6개씩 평평한 배열)",
			function()
				local payload = DestructionWorld.payload()
				expect(keysOf(payload)).toEqual({ "Color", "Dir", "GroundY", "Pieces", "Seq", "Total", "Yaw" })
				expect(#payload.Color).toBe(3) -- 배열 [1]~[3], 0~255(서버 DebrisPlan.payload 와 같은 형식)
				expect(keysOf(payload.Dir)).toEqual({ "x", "y", "z" })
				expect(#payload.Pieces % 6).toBe(0)
				expect(payload.Total).toBe(#payload.Pieces // 6)
				expect(payload.Total).toBeGreaterThan(0)
			end
		)

		t.test(
			"count: 조각 수만큼 6개씩(크기는 양수), pieces 를 주면 count 를 무시하고 그 값 그대로",
			function()
				local payload = DestructionWorld.payload({ count = 5 })
				expect(#payload.Pieces).toBe(30)
				expect(payload.Total).toBe(5)
				for index = 1, 5 do
					expect(payload.Pieces[(index - 1) * 6 + 4]).toBeGreaterThan(0)
					expect(payload.Pieces[(index - 1) * 6 + 5]).toBeGreaterThan(0)
					expect(payload.Pieces[(index - 1) * 6 + 6]).toBeGreaterThan(0)
				end
				local given =
					DestructionWorld.payload({ count = 9, pieces = { { 1, 2, 3, 4, 5, 6 }, { 7, 8, 9, 10, 11, 12 } } })
				expect(given.Pieces).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 })
				expect(given.Total).toBe(2)
			end
		)

		t.test("Total 은 덮어쓸 수 있다(Pieces 가 솎여서 Total 이 더 큰 경우)", function()
			expect(DestructionWorld.payload({ count = 2, Total = 40 }).Total).toBe(40)
		end)

		t.test("색·방향은 { r, g, b } / { x, y, z } 표와 배열 모두 받는다", function()
			local fromArray = DestructionWorld.payload({ Color = { 10, 20, 30 }, Dir = { 0, 0, 1 } })
			expect(fromArray.Color).toEqual({ 10, 20, 30 })
			expect(fromArray.Dir.z).toBe(1)
			local fromTable =
				DestructionWorld.payload({ Color = { r = 255, g = 0, b = 0 }, Dir = { x = 0, y = 1, z = 0 } })
			expect(fromTable.Color).toEqual({ 255, 0, 0 })
			expect(fromTable.Dir.y).toBe(1)
		end)

		t.test("Seq·Yaw·GroundY 는 옵션 그대로", function()
			local payload = DestructionWorld.payload({ Seq = 7, Yaw = 90, GroundY = 33 })
			expect(payload.Seq).toBe(7)
			expect(payload.Yaw).toBe(90)
			expect(payload.GroundY).toBe(33)
		end)

		t.test("호출마다 새 표다(시험이 고쳐도 다음 호출에 영향이 없다)", function()
			local first = DestructionWorld.payload()
			first.Pieces[1] = -1
			expect(DestructionWorld.payload().Pieces[1]).never.toBe(-1)
		end)
	end)

	t.describe("옵션 변환·상수", function()
		t.test("baseOptions: destruction.base 표가 있으면 그것, 없으면 true", function()
			local custom = { bases = {} }
			expect(DestructionWorld.baseOptions({ base = custom })).toBe(custom)
			expect(DestructionWorld.baseOptions({})).toBe(true)
			expect(DestructionWorld.baseOptions({ base = true })).toBe(true)
		end)

		t.test("REMOTE_DEBRIS 는 Names.Remote.DestructionDebris", function()
			expect(DestructionWorld.REMOTE_DEBRIS).toBe(Names.Remote.DestructionDebris)
		end)

		t.test(
			"world.explode 기본 무기는 Config.VehicleWeapons 의 중화기(Kind Heavy, 폭발 반경이 있다)",
			function()
				local found = false
				for id, weapon in VehicleWeapons do
					if id == "VWpn_TankCannon_T1" then
						found = true
						expect(weapon.Kind).toBe("Heavy")
						expect(weapon.Projectile.ExplosionRadius).toBeGreaterThan(0)
					end
				end
				expect(found).toBe(true)
			end
		)
	end)

	t.describe("MapWorld.CFrame.fromAxisAngle(9a 클라이언트 잔해 회전용 가짜)", function()
		t.test("Y 축 90도는 CFrame.Angles(0, 90도, 0) 과 같다(X → -Z)", function()
			local rotation = CFrame.fromAxisAngle(Vector3.new(0, 1, 0), math.pi / 2)
			expect(rotation:FuzzyEq(CFrame.Angles(0, math.pi / 2, 0), 1e-9)).toBe(true)
			near(rotation:VectorToWorldSpace(Vector3.new(1, 0, 0)), 0, 0, -1)
		end)

		t.test("X 축·Z 축 90도도 Angles 와 같다(오른손 규칙)", function()
			expect(
				CFrame.fromAxisAngle(Vector3.new(1, 0, 0), math.pi / 2):FuzzyEq(CFrame.Angles(math.pi / 2, 0, 0), 1e-9)
			).toBe(true)
			expect(
				CFrame.fromAxisAngle(Vector3.new(0, 0, 1), math.pi / 2):FuzzyEq(CFrame.Angles(0, 0, math.pi / 2), 1e-9)
			).toBe(true)
		end)

		t.test("축 길이는 무시한다(정규화)", function()
			local unit = CFrame.fromAxisAngle(Vector3.new(0, 1, 0), 1)
			local long = CFrame.fromAxisAngle(Vector3.new(0, 7, 0), 1)
			expect(unit:FuzzyEq(long, 1e-9)).toBe(true)
		end)

		t.test("각도 0 이거나 축이 0 이면 항등 회전, 위치는 항상 원점", function()
			expect(CFrame.fromAxisAngle(Vector3.new(1, 2, 3), 0):FuzzyEq(CFrame.identity, 1e-9)).toBe(true)
			expect(CFrame.fromAxisAngle(Vector3.new(0, 0, 0), 2):FuzzyEq(CFrame.identity, 1e-9)).toBe(true)
			near(CFrame.fromAxisAngle(Vector3.new(1, 1, 0), 1).Position, 0, 0, 0)
		end)

		t.test("임의 축 회전은 길이를 보존하고 축 위의 점은 움직이지 않는다", function()
			local axis = Vector3.new(1, 2, 2)
			local rotation = CFrame.fromAxisAngle(axis, 1.2)
			local moved = rotation:VectorToWorldSpace(axis)
			near(moved, 1, 2, 2)
			local other = rotation:VectorToWorldSpace(Vector3.new(0, 0, 1))
			expect(other.Magnitude).toBeNear(1, 1e-9)
		end)

		t.test("반대 각도는 역회전이다", function()
			local axis = Vector3.new(0.3, 1, -0.5)
			local product = CFrame.fromAxisAngle(axis, 0.9) * CFrame.fromAxisAngle(axis, -0.9)
			expect(product:FuzzyEq(CFrame.identity, 1e-9)).toBe(true)
		end)
	end)
end
