--!nonstrict
-- 시험 지원 FakeTerrain(tests/support/FakeTerrain.luau) 스펙: 가짜 Terrain 이 FillBlock / WriteVoxels / Clear 호출을 기록하고,
-- 호출 수 한도·지연·실패·최대 블록 크기를 주입받아 거절·지연·실패시키는지 확인한다. (계약: docs/stages/stage-3b.md §3.8, §9)
return function(t)
	local FakeTerrain = require("../../support/FakeTerrain")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame, Enum = MapWorld.Vector3, MapWorld.CFrame, MapWorld.Enum
	local Material = Enum.Material

	local function fill(terrain, cx, cy, cz, sx, sy, sz, material)
		return terrain:FillBlock(CFrame.new(cx, cy, cz), Vector3.new(sx, sy, sz), material or Material.Grass)
	end

	-- [x][y][z] 3차원 배열(재질, 점유)
	local function arrays(nx, ny, nz, material, occupancy)
		local materials, occ = {}, {}
		for ix = 1, nx do
			materials[ix], occ[ix] = {}, {}
			for iy = 1, ny do
				materials[ix][iy], occ[ix][iy] = {}, {}
				for iz = 1, nz do
					materials[ix][iy][iz] = material
					occ[ix][iy][iz] = occupancy
				end
			end
		end
		return materials, occ
	end

	local function write(terrain, minX, minY, minZ, nx, ny, nz, material, occupancy)
		local materials, occ = arrays(nx, ny, nz, material or Material.Sand, occupancy or 1)
		local min = Vector3.new(minX, minY, minZ)
		return terrain:WriteVoxels(
			MapWorld.Region3.new(min, min + Vector3.new(nx * 4, ny * 4, nz * 4)),
			4,
			materials,
			occ
		)
	end

	t.describe("호출 기록", function()
		t.test("FillBlock 은 중심·크기·재질·상자 경계를 기록하고 성공 호출로 센다", function()
			local terrain = FakeTerrain.new()
			fill(terrain, 8, -20, 16, 32, 8, 64, Material.Sand)
			t.expect(#terrain.Calls).toBe(1)
			local call = terrain.Calls[1]
			t.expect(call.Kind).toBe("FillBlock")
			t.expect(call.Index).toBe(1)
			t.expect(call.Status).toBe("Ok")
			t.expect(call.Material).toBe(Material.Sand)
			t.expect(call.Center).toEqual(Vector3.new(8, -20, 16))
			t.expect(call.Size).toEqual(Vector3.new(32, 8, 64))
			t.expect(call.Min).toEqual({ x = -8, y = -24, z = -16 })
			t.expect(call.Max).toEqual({ x = 24, y = -16, z = 48 })
			t.expect(terrain:Count("FillBlock")).toBe(1)
			t.expect(terrain:Count()).toBe(1)
		end)

		t.test(
			"호출 번호는 종류와 상관없이 순서대로 늘고 Count 는 종류·상태별로 센다",
			function()
				local terrain = FakeTerrain.new({ MaxBlockSize = 16 })
				terrain:Clear()
				fill(terrain, 0, 0, 0, 8, 8, 8)
				t.expect(function()
					fill(terrain, 0, 0, 0, 20, 8, 8)
				end).toThrow("MaxBlockSize")
				write(terrain, 0, 0, 0, 2, 2, 2)
				local kinds = {}
				for _, call in terrain.Calls do
					table.insert(kinds, call.Index .. call.Kind .. call.Status)
				end
				t.expect(kinds).toEqual({ "1ClearOk", "2FillBlockOk", "3FillBlockRejected", "4WriteVoxelsOk" })
				t.expect(terrain:Count("FillBlock")).toBe(1)
				t.expect(terrain:Count("FillBlock", "Rejected")).toBe(1)
				t.expect(terrain:Count("Clear")).toBe(1)
				t.expect(terrain:Count()).toBe(3)
			end
		)

		t.test("잘못된 인자 형식(재질을 문자열로, Vector3 대신 숫자)은 즉시 오류다", function()
			local terrain = FakeTerrain.new()
			t.expect(function()
				terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(4, 4, 4), "Grass")
			end).toThrow("Enum.Material")
			t.expect(function()
				terrain:FillBlock(CFrame.new(0, 0, 0), 4, Material.Grass)
			end).toThrow("Vector3")
			t.expect(function()
				terrain:FillBlock(Vector3.new(0, 0, 0), Vector3.new(4, 4, 4), Material.Grass)
			end).toThrow("CFrame")
			t.expect(#terrain.Calls).toBe(0)
		end)

		t.test("크기가 0 이하이거나 NaN 인 FillBlock 은 거절한다", function()
			local terrain = FakeTerrain.new()
			t.expect(function()
				fill(terrain, 0, 0, 0, 0, 8, 8)
			end).toThrow("0 이하")
			t.expect(function()
				fill(terrain, 0, 0, 0, 8, 8, 0 / 0)
			end).toThrow("NaN")
			t.expect(terrain:Count("FillBlock", "Rejected")).toBe(2)
		end)
	end)

	t.describe("최대 블록 크기·호출 수 한도", function()
		t.test(
			"FillBlock 한 변이 MaxBlockSize 를 넘으면 거절하고, 같으면 통과한다(경계값)",
			function()
				local terrain = FakeTerrain.new({ MaxBlockSize = 512 })
				fill(terrain, 0, 0, 0, 512, 512, 512)
				t.expect(terrain:Count("FillBlock")).toBe(1)
				for axis = 1, 3 do
					local size = { 512, 512, 512 }
					size[axis] = 516
					t.expect(function()
						fill(terrain, 0, 0, 0, size[1], size[2], size[3])
					end).toThrow("MaxBlockSize")
				end
				t.expect(terrain:Count("FillBlock")).toBe(1)
				t.expect(terrain:Count("FillBlock", "Rejected")).toBe(3)
				t.expect(terrain.Calls[2].Error).toContain("512")
			end
		)

		t.test("MaxBlockSize 를 도중에 바꿔도(terrain.Options) 다음 호출부터 적용된다", function()
			local terrain = FakeTerrain.new()
			fill(terrain, 0, 0, 0, 1000, 8, 8)
			terrain.Options.MaxBlockSize = 100
			t.expect(function()
				fill(terrain, 0, 0, 0, 1000, 8, 8)
			end).toThrow("MaxBlockSize")
		end)

		t.test("MaxCalls 를 넘는 호출부터 거절한다(성공·거절을 합쳐 센다)", function()
			local terrain = FakeTerrain.new({ MaxCalls = 2 })
			fill(terrain, 0, 0, 0, 4, 4, 4)
			terrain:Clear()
			t.expect(function()
				fill(terrain, 0, 0, 0, 4, 4, 4)
			end).toThrow("MaxCalls")
			t.expect(terrain.Calls[3].Status).toBe("Rejected")
		end)

		t.test("WriteVoxels 도 한 변 칸 수(MaxVoxelDim)를 넘으면 거절한다", function()
			local terrain = FakeTerrain.new({ MaxVoxelDim = 4 })
			write(terrain, 0, 0, 0, 4, 4, 4)
			t.expect(function()
				write(terrain, 0, 0, 0, 5, 1, 1)
			end).toThrow("MaxVoxelDim")
			t.expect(terrain:Count("WriteVoxels")).toBe(1)
		end)
	end)

	t.describe("지연 주입", function()
		t.test("기본 지연 모드(Shift)는 양보 없이 시계를 흘리고 지연 합계를 센다", function()
			local shifted = {}
			local terrain = FakeTerrain.new({
				Delay = 0.5,
				Shift = function(seconds)
					table.insert(shifted, seconds)
				end,
			})
			fill(terrain, 0, 0, 0, 4, 4, 4)
			terrain:Clear()
			t.expect(shifted).toEqual({ 0.5, 0.5 })
			t.expect(terrain.DelayTotal).toBe(1)
		end)

		t.test(
			"Delay 는 종류·번호로 정하는 함수일 수 있고 0 이면 시계를 건드리지 않는다",
			function()
				local shifted = {}
				local terrain = FakeTerrain.new({
					Delay = function(kind, index)
						if kind == "WriteVoxels" then
							return 2
						elseif index == 2 then
							return 0.25
						end
						return 0
					end,
					Shift = function(seconds)
						table.insert(shifted, seconds)
					end,
				})
				fill(terrain, 0, 0, 0, 4, 4, 4)
				fill(terrain, 0, 0, 0, 4, 4, 4)
				write(terrain, 0, 0, 0, 1, 1, 1)
				t.expect(shifted).toEqual({ 0.25, 2 })
			end
		)

		t.test("Yield 모드는 Wait 로 호출 스레드를 멈추게 한다", function()
			local waits = {}
			local terrain = FakeTerrain.new({
				Delay = 1.5,
				DelayMode = "Yield",
				Wait = function(seconds)
					table.insert(waits, seconds)
					coroutine.yield()
				end,
			})
			local thread = coroutine.create(function()
				fill(terrain, 0, 0, 0, 4, 4, 4)
			end)
			coroutine.resume(thread)
			t.expect(coroutine.status(thread)).toBe("suspended")
			t.expect(waits).toEqual({ 1.5 })
			t.expect(terrain:Count("FillBlock")).toBe(0) -- 지연 중에는 아직 성공으로 끝나지 않았다
			coroutine.resume(thread)
			t.expect(coroutine.status(thread)).toBe("dead")
			t.expect(terrain:Count("FillBlock")).toBe(1)
		end)

		t.test(
			"지연을 쓰는데 지연 구현(Shift/Wait)이 없으면 조용히 넘어가지 않고 오류를 낸다",
			function()
				t.expect(function()
					fill(FakeTerrain.new({ Delay = 1 }), 0, 0, 0, 4, 4, 4)
				end).toThrow("Shift")
				t.expect(function()
					fill(FakeTerrain.new({ Delay = 1, DelayMode = "Yield" }), 0, 0, 0, 4, 4, 4)
				end).toThrow("Wait")
			end
		)
	end)

	t.describe("실패 주입", function()
		t.test(
			"Fail 표는 호출 번호로 실패시키고 그 호출만 Failed 로 남긴다(다음 호출은 정상)",
			function()
				local terrain = FakeTerrain.new({ Fail = { [2] = "테스트 실패" } })
				fill(terrain, 0, 0, 0, 4, 4, 4)
				t.expect(function()
					fill(terrain, 0, 0, 0, 4, 4, 4)
				end).toThrow("테스트 실패")
				fill(terrain, 0, 0, 0, 4, 4, 4)
				t.expect(terrain.Calls[2].Status).toBe("Failed")
				t.expect(terrain.Calls[2].Error).toBe("테스트 실패")
				t.expect(terrain:Count("FillBlock")).toBe(2)
				t.expect(terrain:Count("FillBlock", "Failed")).toBe(1)
			end
		)

		t.test(
			"Fail 함수는 종류로 고르고, 실패한 호출은 내용·OnCall 에 반영되지 않는다",
			function()
				local seen = {}
				local terrain = FakeTerrain.new({
					Fail = function(kind)
						if kind == "WriteVoxels" then
							return "복셀 쓰기 실패"
						end
						return nil
					end,
					OnCall = function(record)
						table.insert(seen, record.Kind)
					end,
				})
				t.expect(function()
					write(terrain, 0, 0, 0, 1, 1, 1)
				end).toThrow("복셀 쓰기 실패")
				t.expect(terrain.HasContent).toBe(false)
				fill(terrain, 0, 0, 0, 4, 4, 4)
				t.expect(seen).toEqual({ "FillBlock" })
				t.expect(terrain.HasContent).toBe(true)
			end
		)

		t.test("지연이 지난 뒤에 실패한다(시간은 쓰이고 지형은 바뀌지 않는다)", function()
			local clock = 0
			local terrain = FakeTerrain.new({
				Delay = 3,
				Shift = function(seconds)
					clock += seconds
				end,
				Fail = { [1] = "느린 실패" },
			})
			t.expect(function()
				fill(terrain, 0, 0, 0, 4, 4, 4)
			end).toThrow("느린 실패")
			t.expect(clock).toBe(3)
		end)
	end)

	t.describe("WriteVoxels", function()
		t.test(
			"영역·칸 수·점유 칸 수를 기록하고 기본으로는 배열을 붙잡지 않는다",
			function()
				local terrain = FakeTerrain.new()
				local materials, occ = arrays(2, 3, 4, Material.Water, 1)
				occ[1][1][1] = 0
				terrain:WriteVoxels(
					MapWorld.Region3.new(Vector3.new(8, -12, 0), Vector3.new(16, 0, 16)),
					4,
					materials,
					occ
				)
				local call = terrain.Calls[1]
				t.expect(call.Min).toEqual({ x = 8, y = -12, z = 0 })
				t.expect(call.Max).toEqual({ x = 16, y = 0, z = 16 })
				t.expect(call.Dims).toEqual({ nx = 2, ny = 3, nz = 4 })
				t.expect(call.Cells).toBe(24)
				t.expect(call.NonEmptyCells).toBe(23)
				t.expect(call.Materials).toBeNil()
				terrain.Options.KeepVoxelData = true
				terrain:WriteVoxels(
					MapWorld.Region3.new(Vector3.new(8, -12, 0), Vector3.new(16, 0, 16)),
					4,
					materials,
					occ
				)
				t.expect(terrain.Calls[2].Materials).toBe(materials)
			end
		)

		t.test("OnCall 은 성공한 WriteVoxels 의 배열을 받는다", function()
			local received
			local terrain = FakeTerrain.new({
				OnCall = function(record, args)
					received = { kind = record.Kind, material = args.Materials[1][1][1], occ = args.Occupancy[1][1][1] }
				end,
			})
			write(terrain, 0, 0, 0, 1, 1, 1, Material.Water, 0.5)
			t.expect(received.kind).toBe("WriteVoxels")
			t.expect(received.material).toBe(Material.Water)
			t.expect(received.occ).toBe(0.5)
		end)

		t.test(
			"해상도가 4 가 아니거나 영역이 격자에 안 맞거나 배열 크기가 다르면 거절한다",
			function()
				local terrain = FakeTerrain.new()
				local materials, occ = arrays(2, 2, 2, Material.Sand, 1)
				local region = MapWorld.Region3.new(Vector3.new(0, 0, 0), Vector3.new(8, 8, 8))
				t.expect(function()
					terrain:WriteVoxels(region, 2, materials, occ)
				end).toThrow("Resolution")
				t.expect(function()
					terrain:WriteVoxels(
						MapWorld.Region3.new(Vector3.new(1, 0, 0), Vector3.new(9, 8, 8)),
						4,
						materials,
						occ
					)
				end).toThrow("격자")
				t.expect(function()
					terrain:WriteVoxels(
						MapWorld.Region3.new(Vector3.new(0, 0, 0), Vector3.new(12, 8, 8)),
						4,
						materials,
						occ
					)
				end).toThrow("배열 크기")
				materials[2][2][2] = nil
				t.expect(function()
					terrain:WriteVoxels(region, 4, materials, occ)
				end).toThrow("z 크기")
				t.expect(terrain:Count("WriteVoxels", "Rejected")).toBe(4)
				t.expect(terrain.HasContent).toBe(false)
			end
		)

		t.test(
			"RequireAligned = false 면 격자·배열 크기 검사를 건너뛴다(다른 거절은 그대로)",
			function()
				local terrain = FakeTerrain.new({ RequireAligned = false })
				local materials, occ = arrays(1, 1, 1, Material.Sand, 1)
				terrain:WriteVoxels(
					MapWorld.Region3.new(Vector3.new(1, 0, 0), Vector3.new(21, 8, 8)),
					4,
					materials,
					occ
				)
				t.expect(terrain:Count("WriteVoxels")).toBe(1)
				t.expect(function()
					terrain:WriteVoxels(
						MapWorld.Region3.new(Vector3.new(0, 0, 0), Vector3.new(4, 4, 4)),
						2,
						materials,
						occ
					)
				end).toThrow("Resolution")
			end
		)
	end)

	t.describe("Clear · 지형 내용 상태", function()
		t.test("처음엔 비어 있고 MaxExtents 는 0 이다", function()
			local terrain = FakeTerrain.new()
			t.expect(terrain.HasContent).toBe(false)
			t.expect(terrain.MaxExtents.Min).toEqual(MapWorld.Vector3int16.new(0, 0, 0))
			t.expect(terrain.MaxExtents.Max).toEqual(MapWorld.Vector3int16.new(0, 0, 0))
			t.expect(terrain:CountCells()).toBe(0)
		end)

		t.test(
			"비어 있지 않은 FillBlock 은 내용이 생기고 Air FillBlock 은 내용이 아니다",
			function()
				local terrain = FakeTerrain.new()
				fill(terrain, 0, 0, 0, 8, 8, 8, Material.Air)
				t.expect(terrain.HasContent).toBe(false)
				fill(terrain, 0, 0, 0, 8, 8, 8, Material.Grass)
				t.expect(terrain.HasContent).toBe(true)
				t.expect(terrain:CountCells()).toBe(8)
			end
		)

		t.test("MaxExtents 는 지금까지 쓴 상자·복셀을 감싸는 복셀 격자 좌표 상자다", function()
			local terrain = FakeTerrain.new()
			fill(terrain, 0, 0, 0, 8, 8, 8) -- 복셀 -1~1
			write(terrain, 16, -12, 4, 2, 3, 1) -- 복셀 x 4~6, y -3~0, z 1~2
			local extents = terrain.MaxExtents
			t.expect(extents.Min).toEqual(MapWorld.Vector3int16.new(-1, -3, -1))
			t.expect(extents.Max).toEqual(MapWorld.Vector3int16.new(6, 1, 2))
		end)

		t.test("점유가 전부 0 인 WriteVoxels 는 내용을 만들지 않는다", function()
			local terrain = FakeTerrain.new()
			write(terrain, 0, 0, 0, 2, 2, 2, Material.Air, 0)
			t.expect(terrain.HasContent).toBe(false)
			t.expect(terrain:Count("WriteVoxels")).toBe(1)
		end)

		t.test("Clear 는 내용·범위를 비우고 횟수를 센다. resetLog 는 기록만 비운다", function()
			local terrain = FakeTerrain.new()
			fill(terrain, 0, 0, 0, 8, 8, 8)
			terrain:resetLog()
			t.expect(#terrain.Calls).toBe(0)
			t.expect(terrain.HasContent).toBe(true) -- "미리 지형이 들어 있는 장소 파일" 흉내
			fill(terrain, 0, 0, 0, 8, 8, 8)
			t.expect(terrain.Calls[1].Index).toBe(1) -- 번호도 처음부터
			terrain:Clear()
			t.expect(terrain.ClearCount).toBe(1)
			t.expect(terrain.HasContent).toBe(false)
			t.expect(terrain.MaxExtents.Max).toEqual(MapWorld.Vector3int16.new(0, 0, 0))
			t.expect(terrain:CountCells()).toBe(0)
		end)
	end)
end
