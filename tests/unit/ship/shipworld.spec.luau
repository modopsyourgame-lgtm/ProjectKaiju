--!nonstrict
-- 7a 시험 지원 ShipWorld 의 세계와 무관한 부분 스펙: 가짜 계획(해군기지 ShipSpawns 3곳·좌표 상수 ↔ Config 맞춤)·옵션 변환·항행 판정 source·가짜 WaterGrid·기준 인코더(base64·비트맵).
-- 함선 서버·클라이언트 시험(vehicleservice_ship_*·client_ship_*)이 이 부품을 믿고 쓰므로 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-7a.md §9.1. 세계에 설치되는 부분은 serviceworld_ship·clientworld_ship 스펙.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ShipWorld = require("../../support/ShipWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local expect = t.expect
	local VehicleCfg = t.load("shared/Config/Vehicle")
	local MapCfg = t.load("shared/Config/Map")
	local Names = t.load("shared/Names")
	local AssetsVehicles = t.load("shared/Assets/Vehicles")

	local NAVAL = MapCfg.BaseKinds.Naval
	local GRID = ShipWorld.GRID

	local function distance(stand, point)
		return math.sqrt((stand.x - point.Center.x) ^ 2 + (stand.z - point.Center.z) ^ 2)
	end

	local function baseById(bases)
		local out = {}
		for _, base in bases do
			out[base.Id] = base
		end
		return out
	end

	-- 격자 셀 중심 좌표
	local function cellCenter(col, row)
		return GRID.OriginX + (col + 0.5) * GRID.CellSize, GRID.OriginZ + (row + 0.5) * GRID.CellSize
	end

	local function classAt(grid, col, row)
		return string.byte(grid.Class, row * grid.Cols + col + 1)
	end

	t.describe("가짜 계획: 해군기지 함선 지점 3곳 + 지상 패드, 지상 기지", function()
		local bases = ShipWorld.defaultBases()
		local byId = baseById(bases)
		local naval = byId.BaseNaval

		t.test("기본 기지는 GroundBase 와 BaseNaval 둘이고 얼어 있다", function()
			expect(#bases).toBe(2)
			expect(bases[1].Id).toBe("GroundBase")
			expect(naval.Kind).toBe("Naval")
			expect(table.isfrozen(naval)).toBe(true)
			expect(table.isfrozen(naval.ShipSpawns)).toBe(true)
			expect(table.isfrozen(naval.ShipSpawns[1])).toBe(true)
		end)

		t.test(
			"해군기지에는 함선 지점이 정확히 3곳(SH01~SH03, Yaw 270 = 동쪽)이고 지상 기지에는 없다",
			function()
				expect(#naval.ShipSpawns).toBe(#NAVAL.ShipSpawnOffsets)
				expect(#naval.ShipSpawns).toBe(3)
				for index, spawn in naval.ShipSpawns do
					expect(spawn.Id).toBe(string.format("BaseNaval/SH%02d", index))
					expect(spawn.Yaw).toBe((naval.Yaw + 270) % 360) -- BaseLayout 의 함선 지점 방향 식
				end
				expect(#byId.GroundBase.ShipSpawns).toBe(0)
			end
		)

		t.test(
			"해군기지의 소환 패드는 지상 패드뿐이다(함선은 ShipSpawns 에서만 소환한다)",
			function()
				expect(#naval.SummonPads).toBe(#NAVAL.SummonPads)
				for _, pad in naval.SummonPads do
					expect(pad.Kind).toBe("Ground")
					expect(string.match(pad.Id, "^BaseNaval/SM%d%d$")).never.toBeNil()
				end
			end
		)

		t.test("지점·패드 Id 는 전체에서 겹치지 않는다", function()
			local seen = {}
			for _, base in bases do
				for _, entry in { table.unpack(base.SummonPads) } do
					expect(seen[entry.Id]).toBeNil()
					seen[entry.Id] = true
				end
				for _, entry in base.ShipSpawns do
					expect(seen[entry.Id]).toBeNil()
					seen[entry.Id] = true
				end
			end
		end)
	end)

	t.describe(
		"좌표 상수 ↔ Config.Map·Config.Vehicle 맞춤(Config 가 바뀌면 여기서 걸린다)",
		function()
			local naval = ShipWorld.navalBase()
			local center = ShipWorld.NAVAL_CENTER

			t.test(
				"함선 지점 = 부두 끝 + Config.Map.BaseKinds.Naval.ShipSpawnOffsets, 부두 끝 = 해안 + Pier.Overshoot",
				function()
					expect(ShipWorld.PIER_END_X - ShipWorld.SEA_MIN_X).toBe(NAVAL.Pier.Overshoot)
					for index, offset in NAVAL.ShipSpawnOffsets do
						expect(ShipWorld.SHIP_SPAWN_OFFSETS[index].X).toBe(offset.X)
						expect(ShipWorld.SHIP_SPAWN_OFFSETS[index].Z).toBe(offset.Z)
						expect(naval.ShipSpawns[index].Center.x).toBe(ShipWorld.PIER_END_X + offset.X)
						expect(naval.ShipSpawns[index].Center.z).toBe(center.z + offset.Z)
					end
				end
			)

			t.test("기지 지상 패드·군인 패드 위치가 Config 의 로컬 좌표와 같다", function()
				for index, pad in NAVAL.SummonPads do
					expect(naval.SummonPads[index].Center.x).toBe(center.x + pad.X)
					expect(naval.SummonPads[index].Center.z).toBe(center.z + pad.Z)
				end
				local soldier = NAVAL.SoldierPads[1]
				expect(ShipWorld.SOLDIER_STAND.x).toBe(center.x + soldier.X)
				expect(ShipWorld.SOLDIER_STAND.z).toBe(center.z + soldier.Z)
				expect(ShipWorld.PIER_STAND.x).toBe(ShipWorld.PIER_END_X)
				expect(ShipWorld.PIER_STAND.z).toBe(center.z)
			end)

			t.test(
				"부두 끝에서는 함선 지점 셋이 모두 종류별 범위 안이고 기본 범위로는 하나도 안 닿는다",
				function()
					local range, base = VehicleCfg.Summon.RangeByKind.Ship, VehicleCfg.Summon.Range
					for _, spawn in naval.ShipSpawns do
						local d = distance(ShipWorld.PIER_STAND, spawn)
						expect(d <= range).toBe(true)
						expect(d > base).toBe(true)
					end
				end
			)

			t.test("기지 군인 패드·지상 기지 패드 곁에서는 함선 지점에 안 닿는다", function()
				local range = VehicleCfg.Summon.RangeByKind.Ship
				for _, stand in { ShipWorld.SOLDIER_STAND, ShipWorld.GROUND_STAND } do
					for _, spawn in naval.ShipSpawns do
						expect(distance(stand, spawn) > range).toBe(true)
					end
				end
			end)

			t.test(
				"지점은 기본 항행 가능 바다 위이고 항모 선체가 부두·지점끼리 겹치지 않으며 SEA_STAND 와도 떨어져 있다",
				function()
					local fn = ShipWorld.navigableFn(nil)
					local carrier = AssetsVehicles.Mil_Carrier_T1.Size -- 폭, 높이, 길이
					for index, spawn in naval.ShipSpawns do
						expect(fn(spawn.Center.x, spawn.Center.z)).toBe(true)
						expect(spawn.Center.x - carrier[3] / 2 > ShipWorld.PIER_END_X).toBe(true) -- 동쪽을 보는 선체의 선미가 부두 끝 밖
						if index > 1 then
							local gap = math.abs(spawn.Center.z - naval.ShipSpawns[index - 1].Center.z)
							expect(gap >= carrier[1]).toBe(true)
						end
						expect(distance(ShipWorld.SEA_STAND, spawn) > VehicleCfg.Summon.PadOccupyRadius).toBe(true)
					end
					expect(fn(ShipWorld.SEA_STAND.x, ShipWorld.SEA_STAND.z)).toBe(true)
					expect(fn(ShipWorld.SOLDIER_STAND.x, ShipWorld.SOLDIER_STAND.z)).toBe(false) -- 기지는 육지
				end
			)
		end
	)

	t.describe("옵션 변환(projectileOptions)", function()
		local function ids(options)
			local out = {}
			for _, base in options.vehicle.bases do
				table.insert(out, base.Id)
			end
			return out
		end

		t.test(
			"기본 기지는 지상 기지 + 해군기지이고, 함께 켠 aircraft 가 있으면 공군기지가 사이에 들어간다",
			function()
				expect(ids(ShipWorld.projectileOptions({}))).toEqual({ "GroundBase", "BaseNaval" })
				expect(ids(ShipWorld.projectileOptions({}, {}))).toEqual({ "GroundBase", "AirBase", "BaseNaval" })
			end
		)

		t.test("ship.vehicle.bases 는 그대로 두고, plan = false 면 기지를 채우지 않는다", function()
			local own = { VehicleWorld.base("Own", "Ground", 0, 0, 0, {}) }
			expect(ShipWorld.projectileOptions({ vehicle = { bases = own } }).vehicle.bases).toBe(own)
			expect(ShipWorld.projectileOptions({ vehicle = { plan = false } }).vehicle.bases).toBeNil()
		end)

		t.test(
			"다른 옵션(fakes·randomSequence 등)은 그대로 넘기고 입력 표는 건드리지 않는다",
			function()
				local input = { randomSequence = { 0.5 }, diedMode = "x", vehicle = { strictNetworkOwner = false } }
				local out = ShipWorld.projectileOptions(input)
				expect(out.randomSequence).toBe(input.randomSequence)
				expect(out.diedMode).toBe("x")
				expect(out.vehicle.strictNetworkOwner).toBe(false)
				expect(input.vehicle.bases).toBeNil()
				expect(out.vehicle).never.toBe(input.vehicle)
			end
		)

		t.test("aircraft 의 vehicle 옵션도 ship 이 안 줬으면 이어받는다", function()
			local out = ShipWorld.projectileOptions({}, { vehicle = { sitMovesCharacter = false } })
			expect(out.vehicle.sitMovesCharacter).toBe(false)
		end)
	end)

	t.describe("VehicleWorld.base·shipSpawn(7a 추가: 기존 호출은 그대로)", function()
		t.test("shipSpawns 를 안 주면 ShipSpawns 는 빈 얼린 목록(6a·6c 와 같다)", function()
			local base = VehicleWorld.base("B", "Ground", 1, 2, 3, {})
			expect(#base.ShipSpawns).toBe(0)
			expect(table.isfrozen(base.ShipSpawns)).toBe(true)
		end)

		t.test("shipSpawns 를 주면 복사해서 얼려 넣는다", function()
			local spawn = VehicleWorld.shipSpawn("B/SH01", 10, 20, 270)
			local list = { spawn }
			local base = VehicleWorld.base("B", "Naval", 0, 0, 0, {}, list)
			expect(base.ShipSpawns[1]).toBe(spawn)
			expect(base.ShipSpawns).never.toBe(list)
			expect(spawn.Center.x).toBe(10)
			expect(spawn.Center.z).toBe(20)
			expect(spawn.Yaw).toBe(270)
			expect(VehicleWorld.shipSpawn("B/SH02", 0, 0).Yaw).toBe(0)
		end)
	end)

	t.describe("항행 판정 source(navigableFn)", function()
		t.test("nil = 기본 바다: 해안선(SEA_MIN_X) 동쪽(경계 포함)만 항행 가능", function()
			local fn = ShipWorld.navigableFn(nil)
			expect(fn(ShipWorld.SEA_MIN_X, 0)).toBe(true)
			expect(fn(ShipWorld.SEA_MIN_X - 0.001, 0)).toBe(false)
			expect(fn(1000, 1000)).toBe(true)
			expect(fn(0, 0)).toBe(false)
		end)

		t.test("불리언은 전부 그 값, 함수는 true 일 때만 true(truthy 는 아님)", function()
			expect(ShipWorld.navigableFn(true)(1, 2)).toBe(true)
			expect(ShipWorld.navigableFn(false)(1, 2)).toBe(false)
			local fn = ShipWorld.navigableFn(function(x)
				return x > 0 and "yes" or false
			end)
			expect(fn(5, 0)).toBe(false) -- "yes" 는 true 가 아니다
			expect(fn(-5, 0)).toBe(false)
			expect(ShipWorld.navigableFn(function()
				return true
			end)(0, 0)).toBe(true)
		end)

		t.test("사각형·사각형 목록은 경계 포함이고 하나라도 안이면 true", function()
			local rect = { minX = 0, maxX = 10, minZ = 0, maxZ = 10 }
			local fn = ShipWorld.navigableFn(rect)
			expect(fn(0, 0)).toBe(true)
			expect(fn(10, 10)).toBe(true)
			expect(fn(10.001, 5)).toBe(false)
			expect(fn(5, -0.001)).toBe(false)
			local list = ShipWorld.navigableFn({ rect, { minX = 20, maxX = 30, minZ = 0, maxZ = 10 } })
			expect(list(25, 5)).toBe(true)
			expect(list(15, 5)).toBe(false)
			expect(ShipWorld.navigableFn({})(0, 0)).toBe(false) -- 빈 목록 = 전부 육지
		end)

		t.test("잘못된 입력은 오류다(숫자·문자열·모자란 사각형·비유한 값)", function()
			expect(function()
				ShipWorld.navigableFn(5)
			end).toThrow("받는다")
			expect(function()
				ShipWorld.navigableFn("sea")
			end).toThrow("받는다")
			expect(function()
				ShipWorld.navigableFn({ { minX = 0, maxX = 1, minZ = 0 } })
			end).toThrow("maxZ")
			expect(function()
				ShipWorld.navigableFn({ minX = 0, maxX = 0 / 0, minZ = 0, maxZ = 1 })
			end).toThrow("maxX")
			expect(function()
				ShipWorld.navigableFn({ 5 })
			end).toThrow("사각형")
		end)
	end)

	t.describe("가짜 WaterGrid(waterGrid)", function()
		t.test("격자 모양은 GRID 와 같고 Class 길이 = Cols × Rows", function()
			local grid = ShipWorld.waterGrid(nil)
			expect(grid.OriginX).toBe(GRID.OriginX)
			expect(grid.OriginZ).toBe(GRID.OriginZ)
			expect(grid.CellSize).toBe(GRID.CellSize)
			expect(grid.Cols).toBe(GRID.Cols)
			expect(grid.Rows).toBe(GRID.Rows)
			expect(#grid.Class).toBe(GRID.Cols * GRID.Rows)
		end)

		t.test(
			"셀 중심이 항행 가능이면 1(Sea), 아니면 0(Land) — 기본은 해안선 경계 셀까지 정확하다",
			function()
				local grid = ShipWorld.waterGrid(nil)
				local shoreCol = (ShipWorld.SEA_MIN_X - GRID.OriginX) / GRID.CellSize
				expect(shoreCol).toBe(math.floor(shoreCol)) -- 해안선이 셀 경계에 있어야 격자 = 판정이 모든 점에서 같다
				for _, row in { 0, 17, GRID.Rows - 1 } do
					expect(classAt(grid, shoreCol - 1, row)).toBe(0)
					expect(classAt(grid, shoreCol, row)).toBe(1)
					expect(classAt(grid, 0, row)).toBe(0)
					expect(classAt(grid, GRID.Cols - 1, row)).toBe(1)
				end
			end
		)

		t.test(
			"격자의 모든 셀 중심이 같은 source 의 판정과 일치한다(사각형·함수·불리언)",
			function()
				local sources = {
					{ minX = 100, maxX = 300, minZ = 0, maxZ = 200 },
					function(x, z)
						return (x + z) % 100 < 50
					end,
					true,
					false,
				}
				for _, source in sources do
					local grid = ShipWorld.waterGrid(source)
					local fn = ShipWorld.navigableFn(source)
					for row = 0, GRID.Rows - 1, 3 do
						for col = 0, GRID.Cols - 1, 2 do
							local x, z = cellCenter(col, row)
							expect(classAt(grid, col, row)).toBe(fn(x, z) and 1 or 0)
						end
					end
				end
			end
		)

		t.test("행은 z(북→남), 열은 x(서→동) 순서다", function()
			local grid = ShipWorld.waterGrid({ minX = 0, maxX = 19.9, minZ = 40, maxZ = 59.9 }) -- 셀 하나(열 10, 행 12)
			local col = (10 - GRID.OriginX) / GRID.CellSize - 0.5 -- x = 10 이 든 셀의 열
			local row = (50 - GRID.OriginZ) / GRID.CellSize - 0.5
			local count = 0
			for index = 1, #grid.Class do
				count += string.byte(grid.Class, index)
			end
			expect(count).toBe(1)
			expect(classAt(grid, math.floor(col), math.floor(row))).toBe(1)
		end)
	end)

	t.describe("기준 인코더: base64 · 비트맵(packGrid)", function()
		t.test("base64 는 RFC 4648 시험 벡터와 같다(패딩 포함)", function()
			local vectors = {
				{ "", "" },
				{ "f", "Zg==" },
				{ "fo", "Zm8=" },
				{ "foo", "Zm9v" },
				{ "foob", "Zm9vYg==" },
				{ "fooba", "Zm9vYmE=" },
				{ "foobar", "Zm9vYmFy" },
				{ "\255\1", "/wE=" },
				{ "\251\255\254", "+//+" }, -- + 와 / 가 나오는 값
			}
			for _, vector in vectors do
				expect(ShipWorld.base64(vector[1])).toBe(vector[2])
			end
		end)

		local function smallGrid(cols, rows, bytes)
			return {
				OriginX = -10,
				OriginZ = 5,
				CellSize = 7,
				Cols = cols,
				Rows = rows,
				Class = string.char(table.unpack(bytes)),
			}
		end

		t.test(
			"셀 n = row × Cols + col 이 바이트 n // 8 의 비트 n % 8(최하위 먼저)에 들어간다",
			function()
				-- 셀 0·2·3·7 = 1 → 0b10001101 = 141 → 한 바이트(141) = "jQ=="
				local packed = ShipWorld.packGrid(smallGrid(4, 2, { 1, 0, 1, 1, 0, 0, 0, 1 }), { 1, 2 })
				expect(packed.Data).toBe("jQ==")
				-- 9 셀 전부 1 → 바이트 255, 1(마지막 바이트의 남는 비트는 0)
				local nine = ShipWorld.packGrid(smallGrid(3, 3, { 1, 1, 1, 1, 1, 1, 1, 1, 1 }), { 1 })
				expect(nine.Data).toBe("/wE=")
				-- 행 우선: 두 번째 행 첫 칸(셀 4 of 4×2 = 바이트 0 의 비트 4) = 16 → "EA=="
				local rowFirst = ShipWorld.packGrid(smallGrid(4, 2, { 0, 0, 0, 0, 1, 0, 0, 0 }), { 1 })
				expect(rowFirst.Data).toBe("EA==")
			end
		)

		t.test(
			"항행 클래스 목록에 든 값만 1 이다(Sea 1·RiverNavigable 2 만, Land 0·RiverNarrow 3 은 0)",
			function()
				local grid = smallGrid(4, 1, { 0, 1, 2, 3 })
				expect(ShipWorld.packGrid(grid, { 1, 2 }).Data).toBe("Bg==") -- 셀 1·2 → 0b0110 = 6
				expect(ShipWorld.packGrid(grid, { 1 }).Data).toBe("Ag==") -- 셀 1 → 2
				expect(ShipWorld.packGrid(grid, {}).Data).toBe("AA==")
			end
		)

		t.test("Packed 필드는 계약 형식이고 격자 모양을 그대로 옮긴다", function()
			local packed = ShipWorld.packGrid(smallGrid(4, 2, { 1, 1, 1, 1, 1, 1, 1, 1 }), { 1 })
			expect(packed).toEqual({
				Version = 1,
				OriginX = -10,
				OriginZ = 5,
				CellSize = 7,
				Cols = 4,
				Rows = 2,
				Data = "/w==",
			})
		end)

		t.test(
			"Class 길이가 Cols × Rows 와 다르면 오류, 결과는 결정적이고 입력은 안 바뀐다",
			function()
				expect(function()
					ShipWorld.packGrid(smallGrid(4, 2, { 1, 1, 1 }), { 1 })
				end).toThrow("Cols × Rows")
				local grid = ShipWorld.waterGrid(nil)
				local classes = { 1, 2 }
				local first = ShipWorld.packGrid(grid, classes)
				local second = ShipWorld.packGrid(grid, classes)
				expect(first.Data).toBe(second.Data)
				expect(classes).toEqual({ 1, 2 })
				expect(#grid.Class).toBe(GRID.Cols * GRID.Rows)
			end
		)

		t.test(
			"기본 격자의 바이트 수는 ceil(셀 / 8) 이고 base64 길이는 4 × ceil(바이트 / 3) 이다",
			function()
				local packed = ShipWorld.packGrid(ShipWorld.waterGrid(nil), { 1, 2 })
				local bytes = math.ceil(GRID.Cols * GRID.Rows / 8)
				expect(#packed.Data).toBe(4 * math.ceil(bytes / 3))
				expect(string.match(packed.Data, "^[A-Za-z0-9+/]*=?=?$")).never.toBeNil()
			end
		)
	end)

	t.describe("계약 이름", function()
		t.test(
			"클라이언트 가짜 응답이 쓰는 리모트 이름이 Names.Remote.ShipGetNavMask 와 같다",
			function()
				expect(Names.Remote.ShipGetNavMask).toBe("Ship.GetNavMask")
			end
		)

		t.test("RAISE 표지는 얼어 있다", function()
			expect(table.isfrozen(ShipWorld.RAISE)).toBe(true)
		end)
	end)
end
