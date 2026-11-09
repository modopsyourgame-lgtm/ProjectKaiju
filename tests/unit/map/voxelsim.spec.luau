--!nonstrict
-- 시험 지원 VoxelSim(tests/support/VoxelSim.luau) 스펙: 지형 연산(Block / Voxels)을 다운샘플 복셀 열에 재생하고 열을 질의하는 도구가 맞게 동작하는지.
-- 핵심은 "뒤의 연산이 앞의 연산을 이긴다"(파낸 뒤 채움 순서), 바이트 칸 순서(x → y → z), 표본 열 규칙, 경계 잘라내기·오류다.
-- (계약: docs/stages/stage-3b.md §3.1, §9. 실제 TerrainPlan 연산과의 비교는 terrainplan_voxelsim.spec 이 한다.)
return function(t)
	local VoxelSim = require("../../support/VoxelSim")
	local FakeTerrain = require("../../support/FakeTerrain")
	local MapWorld = require("../../support/MapWorld")
	local TerrainPlan = t.load("shared/Logic/TerrainPlan")

	local AIR, LAND, BED, WATER = 0, 1, 2, 3

	-- 64×64 studs(복셀 16×16), 층 y -8 ~ 8(4층)인 작은 세계
	local function smallSim(extra)
		local opts = { Size = 64, Bottom = -8, Top = 8 }
		for key, value in extra or {} do
			opts[key] = value
		end
		return VoxelSim.new(opts)
	end

	local function block(min, max, role)
		return {
			Kind = "Block",
			Phase = "Surface",
			Role = role,
			Min = { x = min[1], y = min[2], z = min[3] },
			Max = { x = max[1], y = max[2], z = max[3] },
		}
	end

	t.describe("역할 코드", function()
		t.test(
			"VoxelSim.Role 은 TerrainPlan.Role 과 같다(두 곳이 어긋나면 모든 재생이 틀린다)",
			function()
				t.expect(VoxelSim.Role).toEqual(TerrainPlan.Role)
			end
		)
	end)

	t.describe("만들기·입력 검증", function()
		t.test("Size 또는 Extent, Bottom/Top 이 없으면 오류다", function()
			t.expect(function()
				VoxelSim.new({ Bottom = 0, Top = 8 })
			end).toThrow("Size 또는 Extent")
			t.expect(function()
				VoxelSim.new({ Size = 64 })
			end).toThrow("Bottom")
		end)

		t.test("Top 이 Bottom 보다 커야 하고 둘 다 복셀 크기의 배수여야 한다", function()
			t.expect(function()
				VoxelSim.new({ Size = 64, Bottom = 8, Top = 8 })
			end).toThrow("Top")
			t.expect(function()
				VoxelSim.new({ Size = 64, Bottom = -6, Top = 8 })
			end).toThrow("Bottom")
		end)

		t.test("Downsample 은 1 이상의 정수여야 한다", function()
			t.expect(function()
				smallSim({ Downsample = 0 })
			end).toThrow("Downsample")
			t.expect(function()
				smallSim({ Downsample = 1.5 })
			end).toThrow("Downsample")
		end)

		t.test("메모리 한도를 넘으면 권장 Downsample 을 알려 주며 오류를 낸다", function()
			-- 복셀 열 2500×2500 × 20 층 × 2 바이트 = 250 MB 라서 한도를 1 MB 로 줄여 넘기게 한다
			t.expect(function()
				VoxelSim.new({ Size = 10000, Bottom = -60, Top = 20, MaxBytes = 1024 * 1024 })
			end).toThrow("Downsample")
		end)

		t.test(
			"표본 열 수·층 수·바이트 수가 맞다(10000 studs, Downsample 8 → 313×313 열 × 20 층 × 2 버퍼)",
			function()
				local sim = VoxelSim.new({ Size = 10000, Bottom = -60, Top = 20, Downsample = 8 })
				t.expect(sim.NX).toBe(313) -- 복셀 2500 열 / 8 = 312.5 → 올림
				t.expect(sim.NZ).toBe(313)
				t.expect(sim.Layers).toBe(20)
				t.expect(sim.Stats.Bytes).toBe(313 * 313 * 20 * 2)
			end
		)
	end)

	t.describe("Block 재생과 열 질의", function()
		t.test("처음엔 모든 열이 Empty 다", function()
			local sim = smallSim()
			t.expect(sim:column(0, 0).Class).toBe("Empty")
			t.expect(sim:summary()).toEqual({ Empty = 256, Land = 0, Bed = 0, Water = 0, Columns = 256 })
		end)

		t.test("육지 블록: 열은 Land 이고 윗면 = 블록 윗면, 블록 밖 열은 그대로다", function()
			local sim = smallSim()
			sim:apply(block({ -32, -8, -32 }, { 0, 4, 32 }, LAND))
			local inside = sim:column(-10, 10)
			t.expect(inside.Class).toBe("Land")
			t.expect(inside.SurfaceY).toBe(4)
			t.expect(inside.LandY).toBe(4)
			t.expect(inside.WaterY).toBeNil()
			t.expect(sim:classAt(10, 10)).toBe("Empty")
			t.expect(sim:summary().Land).toBe(8 * 16)
		end)

		t.test("블록 경계는 [Min, Max) 라서 Max 복셀은 포함하지 않는다", function()
			local sim = smallSim()
			sim:apply(block({ -32, -8, -32 }, { 0, 8, 32 }, LAND))
			t.expect(sim:classAt(-0.5, 0)).toBe("Land") -- 마지막 복셀 열(x -4~0)
			t.expect(sim:classAt(0.5, 0)).toBe("Empty") -- Max 바로 밖
			sim:apply(block({ -32, -8, -32 }, { 32, 0, 32 }, BED))
			t.expect(sim:cell(-10, -0.5, 0)).toBe(BED)
			t.expect(sim:cell(-10, 0.5, 0)).toBe(LAND) -- y 0 층은 [-8,0) 의 위라 이 블록이 건드리지 않았다
		end)

		t.test(
			"물 열: 위에서 첫 비어 있지 않은 칸이 Water 이면 WaterY, 그 아래 첫 Bed 윗면이 BedY 다",
			function()
				local sim = smallSim()
				sim:apply(block({ -32, -8, -32 }, { 32, -4, 32 }, BED)) -- 바닥 윗면 -4
				sim:apply(block({ -32, -4, -32 }, { 32, 4, 32 }, WATER)) -- 수면 4
				local info = sim:column(0, 0)
				t.expect(info.Class).toBe("Water")
				t.expect(info.WaterY).toBe(4)
				t.expect(info.BedY).toBe(-4)
				t.expect(info.SurfaceY).toBe(4)
				t.expect(sim:cell(0, 0, 0)).toBe(WATER)
			end
		)

		t.test("마른 바닥: 맨 위가 Bed 면 Class 가 Bed 이고 BedY = 윗면이다", function()
			local sim = smallSim()
			sim:apply(block({ -32, -8, -32 }, { 32, 4, 32 }, BED))
			local info = sim:column(5, 5)
			t.expect(info.Class).toBe("Bed")
			t.expect(info.BedY).toBe(4)
			t.expect(info.WaterY).toBeNil()
		end)

		t.test("Air 칸은 점유가 있어도 비어 있는 것으로 본다", function()
			local sim = smallSim()
			sim:apply(
				{ Kind = "Voxels", Phase = "Edge", Min = { x = 0, y = 0, z = 0 }, Dims = { nx = 1, ny = 1, nz = 1 } },
				function()
					return { Mat = string.char(AIR), Occ = string.char(255) }
				end
			)
			t.expect(sim:classAt(2, 2)).toBe("Empty")
		end)
	end)

	t.describe("뒤의 연산이 이긴다(연산 순서)", function()
		local function carve(order)
			local sim = smallSim()
			local fillOp = block({ -16, -8, -16 }, { 16, 4, 16 }, LAND)
			local airOp = block({ -4, -8, -4 }, { 4, 8, 4 }, AIR) -- 가운데 구멍
			sim:replay(order == "dig-then-fill" and { airOp, fillOp } or { fillOp, airOp })
			return sim
		end

		t.test("채운 뒤 파내면(Air 블록이 뒤) 구멍이 남는다", function()
			local sim = carve("fill-then-dig")
			t.expect(sim:classAt(0, 0)).toBe("Empty")
			t.expect(sim:classAt(10, 10)).toBe("Land")
		end)

		t.test(
			"파낸 뒤 채우면(채움이 뒤) 구멍이 메워진다 — 순서가 결과를 바꾼다",
			function()
				local sim = carve("dig-then-fill")
				t.expect(sim:classAt(0, 0)).toBe("Land")
				t.expect(sim:classAt(10, 10)).toBe("Land")
			end
		)

		t.test("겹치는 Voxels 연산도 뒤가 앞을 칸 통째로 덮어쓴다(역할·점유 모두)", function()
			local sim = smallSim()
			local function voxelOp()
				return {
					Kind = "Voxels",
					Phase = "Edge",
					Min = { x = 0, y = 0, z = 0 },
					Dims = { nx = 2, ny = 1, nz = 1 },
				}
			end
			local first = { Mat = string.char(WATER, WATER), Occ = string.char(255, 255) }
			local second = { Mat = string.char(BED), Occ = string.char(128) }
			sim:applyBytes(voxelOp(), first)
			sim:applyBytes({ Min = { x = 0, y = 0, z = 0 }, Dims = { nx = 1, ny = 1, nz = 1 } }, second)
			local role, occupancy = sim:cell(2, 2, 2)
			t.expect(role).toBe(BED)
			t.expect(math.abs(occupancy - 128 / 255) < 1e-9).toBe(true)
			t.expect((sim:cell(6, 2, 2))).toBe(WATER) -- 겹치지 않은 칸은 앞 연산 그대로
		end)

		t.test("Clear 는 모든 칸을 비운다", function()
			local sim = smallSim()
			sim:apply(block({ -32, -8, -32 }, { 32, 8, 32 }, LAND))
			sim:clear()
			t.expect(sim:summary().Empty).toBe(256)
			t.expect(sim.Stats.Clears).toBe(1)
		end)
	end)

	t.describe("Voxels 바이트 해석", function()
		t.test("칸 순서는 x 바깥 → y → z 안쪽(1-기반 ((ix-1)·ny + (iy-1))·nz + iz)이다", function()
			local sim = smallSim()
			local nx, ny, nz = 2, 2, 3
			-- 칸마다 서로 다른 값(역할 1~3 을 돌리고, 점유는 인덱스로 구별)
			local mat, occ = {}, {}
			for ix = 1, nx do
				for iy = 1, ny do
					for iz = 1, nz do
						local index = ((ix - 1) * ny + (iy - 1)) * nz + iz
						table.insert(mat, string.char(index % 3 + 1))
						table.insert(occ, string.char(index * 10))
					end
				end
			end
			-- Min (0,-8,0): x 복셀 0~1, 층 -8 + 0~1(= 층 0~1), z 복셀 0~2
			sim:applyBytes(
				{ Min = { x = 0, y = -8, z = 0 }, Dims = { nx = nx, ny = ny, nz = nz } },
				{ Mat = table.concat(mat), Occ = table.concat(occ) }
			)
			for ix = 1, nx do
				for iy = 1, ny do
					for iz = 1, nz do
						local index = ((ix - 1) * ny + (iy - 1)) * nz + iz
						local role, occupancy = sim:cell((ix - 1) * 4 + 1, -8 + (iy - 1) * 4 + 1, (iz - 1) * 4 + 1)
						t.expect(role).toBe(index % 3 + 1)
						t.expect(math.abs(occupancy - (index * 10) / 255) < 1e-9).toBe(true)
					end
				end
			end
		end)

		t.test("부분 점유 칸: 윗면 = 칸 아랫면 + 칸 크기 × 점유", function()
			local sim = smallSim()
			sim:applyBytes(
				{ Min = { x = 0, y = -8, z = 0 }, Dims = { nx = 1, ny = 2, nz = 1 } },
				{ Mat = string.char(BED, BED), Occ = string.char(255, 128) }
			)
			local info = sim:column(2, 2)
			t.expect(info.Class).toBe("Bed")
			t.expect(math.abs(info.BedY - (-4 + 4 * 128 / 255)) < 1e-9).toBe(true)
		end)

		t.test("바이트 길이가 Dims 와 다르면 오류다", function()
			local sim = smallSim()
			t.expect(function()
				sim:applyBytes(
					{ Min = { x = 0, y = 0, z = 0 }, Dims = { nx = 2, ny = 1, nz = 1 } },
					{ Mat = string.char(LAND), Occ = string.char(255) }
				)
			end).toThrow("바이트 길이")
		end)

		t.test("Voxels 연산에 chunkData 함수가 없거나 알 수 없는 연산 종류면 오류다", function()
			local sim = smallSim()
			t.expect(function()
				sim:apply({ Kind = "Voxels", Min = { x = 0, y = 0, z = 0 }, Dims = { nx = 1, ny = 1, nz = 1 } })
			end).toThrow("chunkData")
			t.expect(function()
				sim:apply({ Kind = "Sphere" })
			end).toThrow("알 수 없는 연산")
		end)
	end)

	t.describe("격자 정렬·잘라내기", function()
		t.test("복셀 격자에 맞지 않는 상자는 오류다", function()
			local sim = smallSim()
			t.expect(function()
				sim:apply(block({ -32, -8, -30 }, { 32, 8, 32 }, LAND))
			end).toThrow("Min.z")
			t.expect(function()
				sim:apply(block({ -32, -8, -32 }, { 32, 9, 32 }, LAND))
			end).toThrow("Max.y")
			t.expect(function()
				sim:apply(block({ 0, 0, 0 }, { 0, 4, 4 }, LAND))
			end).toThrow("비어")
		end)

		t.test("맵·층 범위 밖은 조용히 잘라 내고 Clipped 로 센다", function()
			local sim = smallSim()
			-- 완전히 밖(맵 동쪽 바깥, 층 위쪽)
			sim:apply(block({ 64, -8, 0 }, { 80, 8, 16 }, LAND))
			sim:apply(block({ 0, 8, 0 }, { 16, 24, 16 }, LAND))
			t.expect(sim.Stats.Clipped).toBe(2)
			t.expect(sim:summary().Land).toBe(0)
			-- 걸친 것: 맵 가장자리와 층 위로 삐져나온 상자는 안쪽만 반영된다
			sim:apply(block({ 16, -16, 16 }, { 48, 24, 48 }, LAND))
			t.expect(sim:column(20, 20).SurfaceY).toBe(8) -- 층 맨 위(Top)에서 잘림
			t.expect(sim:summary().Land).toBe(4 * 4) -- x 16~32, z 16~32 = 복셀 4×4
		end)

		t.test("맵 밖 질의는 nil 이다", function()
			local sim = smallSim()
			t.expect(sim:column(100, 0)).toBeNil()
			t.expect(sim:classAt(0, -33)).toBeNil()
			t.expect((sim:cell(0, 100, 0))).toBeNil() -- 층 밖
		end)

		t.test("Extent 로 중심이 원점이 아닌 직사각 지도도 만들 수 있다", function()
			local sim = VoxelSim.new({ Extent = { MinX = 0, MaxX = 32, MinZ = -16, MaxZ = 16 }, Bottom = 0, Top = 8 })
			t.expect(sim.NX).toBe(8)
			t.expect(sim.NZ).toBe(8)
			sim:apply(block({ 0, 0, -16 }, { 32, 4, 16 }, LAND))
			t.expect(sim:summary().Land).toBe(64)
			t.expect(sim:classAt(-1, 0)).toBeNil()
		end)
	end)

	t.describe("다운샘플", function()
		t.test(
			"표본 열은 D×D 복셀 묶음의 처음 열이고 snap 은 그 열의 중심을 돌려준다",
			function()
				local sim = smallSim({ Downsample = 2 })
				t.expect(sim.NX).toBe(8)
				-- 복셀 x 0 은 표본 번호 4 의 열(복셀 번호 -8 + 4×2 = 0), 중심 x = 2
				local cx, cz = sim:snap(5, 5) -- 복셀 1 → 같은 묶음의 처음 열 = 복셀 0
				t.expect(cx).toBe(2)
				t.expect(cz).toBe(2)
				local kx, kz = sim:sampleIndex(5, 5)
				t.expect(kx).toBe(4)
				t.expect(kz).toBe(4)
				t.expect(sim:columnCenter(kx, kz)).toBe(2)
			end
		)

		t.test("표본이 아닌 열에 쓴 칸은 보이지 않고, 표본 열에 쓴 칸만 보인다", function()
			local sim = smallSim({ Downsample = 2 })
			sim:apply(block({ 4, -8, 4 }, { 8, 8, 8 }, LAND)) -- 복셀 (1,1): 표본이 아니다(복셀 번호가 짝수가 아님)
			t.expect(sim:summary().Land).toBe(0)
			sim:apply(block({ 0, -8, 0 }, { 4, 8, 4 }, LAND)) -- 복셀 (0,0): 표본이다
			t.expect(sim:summary().Land).toBe(1)
			t.expect(sim:classAt(5, 5)).toBe("Land") -- 같은 묶음 안의 점은 그 표본 열을 본다
		end)

		t.test("Voxels 연산은 표본 열만 읽어 가고 바이트 위치(op 안 번호)가 맞다", function()
			local sim = smallSim({ Downsample = 2 })
			-- 4×1×4 복셀 영역(복셀 x 0~3, z 0~3, 층 0): 칸마다 다른 역할을 넣고 표본(짝수 x, z)만 읽히는지 본다
			local mat, occ = {}, {}
			for ix = 0, 3 do
				for iz = 0, 3 do
					table.insert(mat, string.char(1 + (ix * 4 + iz) % 3))
					table.insert(occ, string.char(255))
				end
			end
			sim:applyBytes(
				{ Min = { x = 0, y = -8, z = 0 }, Dims = { nx = 4, ny = 1, nz = 4 } },
				{ Mat = table.concat(mat), Occ = table.concat(occ) }
			)
			for _, point in { { 0, 0 }, { 0, 2 }, { 2, 0 }, { 2, 2 } } do
				local expected = 1 + (point[1] * 4 + point[2]) % 3
				local role = sim:cell(point[1] * 4 + 1, -7, point[2] * 4 + 1)
				t.expect(role).toBe(expected)
			end
		end)

		t.test("forEachColumn 은 모든 표본 열을 한 번씩 돈다", function()
			local sim = smallSim({ Downsample = 4 })
			local count = 0
			sim:forEachColumn(function(cx, cz)
				count += 1
				t.expect(sim:snap(cx, cz)).toBe(cx)
			end)
			t.expect(count).toBe(sim.NX * sim.NZ)
			t.expect(count).toBe(16)
		end)
	end)

	t.describe("FakeTerrain 호출 재생", function()
		local Material = MapWorld.Enum.Material
		local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

		t.test(
			"FillBlock · WriteVoxels · Clear 호출이 연산과 같은 규칙으로 재생된다(뒤가 이긴다)",
			function()
				local sim = smallSim()
				local terrain = FakeTerrain.new()
				VoxelSim.attach(terrain, sim)
				terrain:FillBlock(CFrame.new(0, -2, 0), Vector3.new(64, 12, 64), Material.Sand) -- y -8 ~ 4 바닥
				terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(16, 8, 16), Material.Water) -- 가운데 y -4 ~ 4 물
				t.expect(sim:column(0, 0).Class).toBe("Water")
				t.expect(sim:column(20, 20).Class).toBe("Bed")
				-- WriteVoxels: 복셀 하나를 육지로
				local materials = { { { Material.Grass } } }
				local occupancy = { { { 0.5 } } }
				terrain:WriteVoxels(
					MapWorld.Region3.new(Vector3.new(20, 0, 20), Vector3.new(24, 4, 24)),
					4,
					materials,
					occupancy
				)
				local role, occ = sim:cell(21, 1, 21)
				t.expect(role).toBe(LAND)
				t.expect(math.abs(occ - 0.5) < 1 / 255).toBe(true)
				terrain:Clear()
				t.expect(sim:summary().Empty).toBe(256)
			end
		)

		t.test("알 수 없는 재질이면 오류다(역할 표를 넘기면 그 표를 쓴다)", function()
			local sim = smallSim()
			local terrain = FakeTerrain.new()
			VoxelSim.attach(terrain, sim)
			t.expect(function()
				terrain:FillBlock(CFrame.new(0, 0, 0), Vector3.new(8, 8, 8), Material.Mud)
			end).toThrow("Mud")
			local sim2 = smallSim()
			local terrain2 = FakeTerrain.new()
			VoxelSim.attach(terrain2, sim2, { Mud = BED })
			terrain2:FillBlock(CFrame.new(-2, -2, -2), Vector3.new(4, 4, 4), Material.Mud)
			t.expect(sim2:classAt(-1, -1)).toBe("Bed")
		end)

		t.test("attach 는 이미 걸린 OnCall 도 부르고, 돌려준 함수로 풀 수 있다", function()
			local sim = smallSim()
			local seen = 0
			local terrain = FakeTerrain.new({
				OnCall = function()
					seen += 1
				end,
			})
			local detach = VoxelSim.attach(terrain, sim)
			terrain:FillBlock(CFrame.new(-2, -2, -2), Vector3.new(4, 4, 4), Material.Grass)
			t.expect(seen).toBe(1)
			t.expect(sim.Stats.Blocks).toBe(1)
			detach()
			terrain:FillBlock(CFrame.new(-2, -2, -2), Vector3.new(4, 4, 4), Material.Grass)
			t.expect(seen).toBe(2)
			t.expect(sim.Stats.Blocks).toBe(1) -- 풀린 뒤엔 재생하지 않는다
		end)
	end)

	t.describe("통계", function()
		t.test("Stats 는 연산 종류별 개수를 센다", function()
			local sim = smallSim()
			sim:apply(block({ 0, 0, 0 }, { 4, 4, 4 }, LAND))
			sim:apply(block({ 4, 0, 0 }, { 8, 4, 4 }, LAND))
			sim:applyBytes(
				{ Min = { x = 0, y = 0, z = 0 }, Dims = { nx = 1, ny = 1, nz = 1 } },
				{ Mat = string.char(LAND), Occ = string.char(255) }
			)
			t.expect(sim.Stats.Ops).toBe(3)
			t.expect(sim.Stats.Blocks).toBe(2)
			t.expect(sim.Stats.Voxels).toBe(1)
		end)
	end)
end
